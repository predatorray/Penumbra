import CoreImage
import ImageIO
import Metal
import XCTest
@testable import Penumbra

/// What only a real Apple toolchain can check: the Metal kernels, Core Image's conventions, and
/// that a preview and an export agree.
final class RenderTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func renderer(proxy: Int = 600, width: Int = 1200, height: Int = 800) throws -> PhotoRenderer {
        try PhotoRenderer(url: try DemoPhoto.write(width: width, height: height), folder: folder, proxyLongSide: proxy)
    }

    private func pixels(_ recipe: Recipe, _ renderer: PhotoRenderer) async throws -> RGBRaster {
        let frame = await renderer.render(RenderJob(recipe: recipe))
        return renderer.io.rgb(try XCTUnwrap(frame).image, width: 60, height: 40)
    }

    private func luma(_ c: SIMD3<Float>) -> Float { c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722 }

    private func mean(_ r: RGBRaster, rows: Range<Int>, columns: Range<Int>? = nil) -> Float {
        let columns = columns ?? 0..<r.width
        return rows.flatMap { y in columns.map { self.luma(r[$0, y]) } }.reduce(0, +) / Float(rows.count * columns.count)
    }

    func testEveryKernelLoads() {
        XCTAssertEqual(Kernel.missing.map(\.rawValue), [])
    }

    func testNoEditChangesNothingAndTopStaysOnTop() async throws {
        let renderer = try renderer()
        let result = try await pixels(Recipe(), renderer)
        let copy = renderer.io.rgb(renderer.source.proxy, width: 60, height: 40)
        for i in result.pixels.indices { XCTAssertEqual(result.pixels[i], copy.pixels[i], accuracy: 0.01) }
        // Against the full photo only the average can match closely: edges depend on how each was shrunk.
        let original = renderer.io.rgb(renderer.source.full, width: 60, height: 40)
        let error = zip(result.pixels, original.pixels).map { abs($0 - $1) }.reduce(0, +) / Float(result.pixels.count)
        XCTAssertLessThan(error, 0.01)
        // The demo photo has blue sky at the top and dark water at the bottom.
        XCTAssertGreaterThan(result[30, 1].z, result[30, 38].z + 0.2)
    }

    func testSlidersMoveTheRightWay() async throws {
        let renderer = try renderer()
        let base = try await pixels(Recipe(), renderer)
        func with(_ param: Param, _ value: Double) async throws -> RGBRaster {
            var recipe = Recipe()
            recipe.global[param] = value
            return try await pixels(recipe, renderer)
        }
        let all = 0..<40, before = mean(base, rows: all)
        for (param, value) in [(Param.exposure, 1.0), (.shadows, 80), (.brightness, 50), (.highlights, 60)] {
            let after = mean(try await with(param, value), rows: all)
            XCTAssertGreaterThan(after, before, param.rawValue)
        }
        let grey = try await with(.saturation, -100)
        for x in stride(from: 0, to: 60, by: 9) { XCTAssertEqual(grey[x, 5].x, grey[x, 5].z, accuracy: 0.03) }
        let warm = try await with(.temperature, 60)
        XCTAssertGreaterThan(warm[30, 5].x - warm[30, 5].z, base[30, 5].x - base[30, 5].z)
    }

    func testEveryControlRendersCleanly() async throws {
        let renderer = try renderer()
        for param in Param.allCases {
            var recipe = Recipe()
            if let parent = param.spec.parent { recipe.global[parent] = parent.spec.range.upperBound }
            recipe.global[param] = param.spec.range.upperBound * 0.8
            let result = try await pixels(recipe, renderer)
            XCTAssertTrue(result.pixels.allSatisfy(\.isFinite), param.rawValue)
            XCTAssertGreaterThan(mean(result, rows: 0..<40), 0.02, "\(param.rawValue) turned the photo black")
        }
    }

    func testGradientMaskDarkensOnlyTheTop() async throws {
        let renderer = try renderer()
        var recipe = Recipe()
        recipe.masks = [Mask(name: "Top", components: [MaskComponent(source: .linear(LinearGradientMask(start: Point(0.5, 0.2), end: Point(0.5, 0.4))))],
                             adjustments: Adjustments([.exposure: -2]))]
        let base = try await pixels(Recipe(), renderer), result = try await pixels(recipe, renderer)
        XCTAssertLessThan(mean(result, rows: 0..<6), mean(base, rows: 0..<6) * 0.75)
        XCTAssertEqual(mean(result, rows: 30..<40), mean(base, rows: 30..<40), accuracy: 0.01)
    }

    func testBrushPaintsWhereItWasDrawn() async throws {
        let renderer = try renderer()
        var recipe = Recipe()
        let stroke = BrushStroke(points: [SIMD2(0.8, 0.25)], radius: 0.06, feather: 0.2, flow: 1)
        recipe.masks = [Mask(name: "Dab", components: [MaskComponent(source: .brush([stroke]))], adjustments: Adjustments([.exposure: -3]))]
        let base = try await pixels(Recipe(), renderer), result = try await pixels(recipe, renderer)
        XCTAssertLessThan(luma(result[48, 10]), luma(base[48, 10]) * 0.7)
        XCTAssertEqual(luma(result[12, 10]), luma(base[12, 10]), accuracy: 0.01)
        XCTAssertEqual(luma(result[48, 30]), luma(base[48, 30]), accuracy: 0.01)
    }

    func testEveryLookHasAPreview() async throws {
        let renderer = try renderer()
        let previews = await renderer.lookPreviews(LookLibrary.builtIn, recipe: Recipe(), longSide: 180)
        XCTAssertEqual(Set(previews.keys), Set(LookLibrary.builtIn.map(\.id)))
    }

    func testRotationTurnsClockwise() async throws {
        let renderer = try renderer()
        var recipe = Recipe()
        recipe.geometry.rotateClockwise()
        let frame = await renderer.render(RenderJob(recipe: recipe))
        let image = try XCTUnwrap(frame).image
        XCTAssertGreaterThan(image.extent.height, image.extent.width)
        // The sky was on top, so after a clockwise turn it is on the right.
        let turned = renderer.io.rgb(image, width: 40, height: 60)
        XCTAssertGreaterThan(turned[38, 30].z, turned[1, 30].z + 0.2)
    }

    func testExportMatchesPreview() async throws {
        let renderer = try renderer()
        var recipe = Recipe()
        recipe.global = Adjustments([.exposure: 0.4, .shadows: 40, .highlights: -30, .clarity: 35, .dehaze: 20, .vignette: -30])
        recipe.geometry.straighten = 4
        let preview = try await pixels(recipe, renderer)
        for format in ExportSettings.Format.allCases {
            var settings = ExportSettings()
            settings.format = format
            let url = try await renderer.export(recipe, markup: nil, settings: settings, name: "export")
            let file = renderer.io.rgb(try XCTUnwrap(CIImage(contentsOf: url)), width: 60, height: 40)
            let error = zip(file.pixels, preview.pixels).map { abs($0 - $1) }.reduce(0, +) / Float(file.pixels.count)
            XCTAssertLessThan(error, 0.02, format.title)
        }
    }

    /// Corrected details have to come back out of a real file, in every format.
    func testExportWritesTheCorrectedDetails() async throws {
        let renderer = try renderer()
        let place = try XCTUnwrap(GeoPoint(latitude: -33.8568, longitude: 151.2153))
        let taken = try XCTUnwrap(CameraClock.date("1998:07:04 09:05:00"))
        var recipe = Recipe()
        let wanted: [DetailField: DetailValue] = [
            .taken: .date(taken), .make: .text("Leica"), .model: .text("M6"), .lens: .text("Summicron 35"), .aperture: .number(5.6),
            .shutter: .number(1.0 / 250), .iso: .number(400), .focalLength: .number(35), .caption: .text("Harbour"),
            .artist: .text("Somebody"), .copyright: .text("Theirs"), .place: .place(place),
        ]
        for (field, value) in wanted { recipe.details.set(field, to: value, original: renderer.source.details) }
        func details(_ settings: ExportSettings) async throws -> PhotoDetails {
            let url = try await renderer.export(recipe, markup: nil, settings: settings, name: "details")
            let file = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            return PhotoDetails(metadata: try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(file, 0, nil) as? [CFString: Any]))
        }
        for format in ExportSettings.Format.allCases {
            var settings = ExportSettings()
            settings.format = format
            settings.size = .longEdge(400)
            let without = try await details(settings)
            XCTAssertNil(without.place, "\(format.title) gave the location away")
            settings.includesLocation = true
            let with = try await details(settings)
            for field in wanted.keys where field != .place {
                XCTAssertEqual(with.text(field), PhotoDetails(wanted).text(field), "\(format.title) \(field.rawValue)")
            }
            let found = try XCTUnwrap(with.place, format.title)
            XCTAssertEqual(found.latitude, place.latitude, accuracy: 0.0001)
            XCTAssertEqual(found.longitude, place.longitude, accuracy: 0.0001)
        }
    }

    func testCorrectionsLeaveTheRestOfTheMetadataAlone() throws {
        let file: [CFString: Any] = [
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: "2024:05:01 18:30:00", kCGImagePropertyExifSubsecTimeOriginal: "123",
                kCGImagePropertyExifOffsetTimeOriginal: "+02:00", kCGImagePropertyExifFNumber: 1.7799999713897705,
                kCGImagePropertyExifISOSpeedRatings: [64], kCGImagePropertyExifFlash: 16,
            ] as [CFString: Any],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Apple", kCGImagePropertyTIFFSoftware: "17.4"] as [CFString: Any],
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 33.8568, kCGImagePropertyGPSLatitudeRef: "S", kCGImagePropertyGPSLongitude: 151.2153,
                kCGImagePropertyGPSLongitudeRef: "E", kCGImagePropertyGPSAltitude: 12.0, kCGImagePropertyGPSTimeStamp: "16:30:00",
            ] as [CFString: Any],
        ]
        let original = PhotoDetails(metadata: file)
        XCTAssertEqual(original.place, GeoPoint(latitude: -33.8568, longitude: 151.2153))
        XCTAssertEqual(original.summary, "ƒ/1.78  ISO 64")

        func section(_ metadata: [CFString: Any], _ key: CFString) -> [CFString: Any] { metadata[key] as? [CFString: Any] ?? [:] }
        var edit = DetailsEdit()
        edit.set(.taken, to: .date(try XCTUnwrap(CameraClock.date("2024:05:02 08:00:00"))), original: original)
        edit.set(.make, to: nil, original: original)
        var result = edit.applied(to: file)
        let exif = section(result, kCGImagePropertyExifDictionary)
        XCTAssertEqual(exif[kCGImagePropertyExifDateTimeOriginal] as? String, "2024:05:02 08:00:00")
        XCTAssertNil(exif[kCGImagePropertyExifSubsecTimeOriginal])
        XCTAssertEqual(exif[kCGImagePropertyExifOffsetTimeOriginal] as? String, "+02:00")
        XCTAssertEqual(exif[kCGImagePropertyExifFNumber] as? Double, 1.7799999713897705)
        XCTAssertEqual(exif[kCGImagePropertyExifFlash] as? Int, 16)
        XCTAssertNil(section(result, kCGImagePropertyTIFFDictionary)[kCGImagePropertyTIFFMake])
        XCTAssertEqual(section(result, kCGImagePropertyTIFFDictionary)[kCGImagePropertyTIFFSoftware] as? String, "17.4")
        XCTAssertNil(section(result, kCGImagePropertyGPSDictionary)[kCGImagePropertyGPSTimeStamp])
        XCTAssertEqual(section(result, kCGImagePropertyGPSDictionary)[kCGImagePropertyGPSAltitude] as? Double, 12)

        // The height above the sea was that of the old place.
        edit.set(.place, to: GeoPoint(latitude: 48.8584, longitude: -2.2945).map(DetailValue.place), original: original)
        result = edit.applied(to: file)
        XCTAssertNil(section(result, kCGImagePropertyGPSDictionary)[kCGImagePropertyGPSAltitude])
        XCTAssertEqual(section(result, kCGImagePropertyGPSDictionary)[kCGImagePropertyGPSLongitudeRef] as? String, "W")
        XCTAssertEqual(PhotoDetails(metadata: result), edit.applied(to: original))
        edit.set(.place, to: nil, original: original)
        XCTAssertNil(edit.applied(to: file)[kCGImagePropertyGPSDictionary])
    }

    /// A RAW file no decoder knows still opens, from the JPEG inside it and the right way up.
    func testUndecodableRAWOpensItsEmbeddedJPEG() throws {
        let photo = try XCTUnwrap(CIImage(contentsOf: try DemoPhoto.write(width: 600, height: 400)))
        let jpeg = try XCTUnwrap(PhotoRenderer.makeContext().jpegRepresentation(of: photo, colorSpace: ColorSpaces.sRGB))
        func bytes(_ value: Int, _ size: Int) -> [UInt8] { (0..<size).map { UInt8(value >> (8 * $0) & 255) } }
        let tags = [(0x112, 6), (0x201, 50), (0x202, jpeg.count)]
        var file = Data([0x49, 0x49] + bytes(42, 2) + bytes(8, 4) + bytes(tags.count, 2))
        for (tag, value) in tags { file.append(contentsOf: bytes(tag, 2) + bytes(4, 2) + bytes(1, 4) + bytes(value, 4)) }
        file.append(contentsOf: bytes(0, 4))
        XCTAssertEqual(file.count, 50)
        file.append(jpeg)
        let url = folder.appendingPathComponent("photo.arw")
        try file.write(to: url)
        let source = try PhotoSource(url: url, proxyLongSide: 300, io: PixelIO(context: PhotoRenderer.makeContext()))
        XCTAssertTrue(source.usesEmbeddedPreview)
        XCTAssertEqual(source.size, Point(400, 600))
    }

    /// The canvas draws through a render destination, which has its own idea of which way is up.
    func testCanvasDestinationIsUpright() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw XCTSkip("No Metal device") }
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 8, height: 8, mipmapped: false)
        description.usage = [.shaderRead, .shaderWrite, .renderTarget]
        description.storageMode = .shared
        let texture = try XCTUnwrap(device.makeTexture(descriptor: description))
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 4, width: 8, height: 4))
        let image = red.composited(over: CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8)))
        let commands = try XCTUnwrap(queue.makeCommandBuffer())
        let destination = CIRenderDestination(width: 8, height: 8, pixelFormat: .bgra8Unorm, commandBuffer: commands) { texture }
        let context = CIContext(mtlCommandQueue: queue)
        try context.startTask(toRender: image, from: image.extent, to: destination, at: .zero)
        commands.commit()
        commands.waitUntilCompleted()
        var row = [UInt8](repeating: 0, count: 32)
        texture.getBytes(&row, bytesPerRow: 32, from: MTLRegionMake2D(0, 0, 8, 1), mipmapLevel: 0)
        XCTAssertGreaterThan(row[2], 200, "The first row of the drawable should be the top of the photo")
    }
}
