import CoreImage
import CoreVideo
import Foundation

struct MaskOverlay: Equatable {
    enum Style: Int, CaseIterable {
        case color, grayscale, onBlack
        var title: String {
            switch self {
            case .color: return "Color overlay"
            case .grayscale: return "Black & white"
            case .onBlack: return "Photo on black"
            }
        }
    }

    var maskID: UUID
    var style = Style.color
}

/// One picture to draw. Everything it needs is copied in, so the UI can move on immediately.
struct RenderJob: @unchecked Sendable {
    /// The crop tool shows a wider frame than the crop itself.
    enum Framing { case cropped, frame(CropBox) }

    var recipe: Recipe
    var markup: CIImage?
    var showsOriginal = false
    var showsClipping = false
    var overlay: MaskOverlay?
    var framing = Framing.cropped
}

struct RenderedFrame: @unchecked Sendable {
    let image: CIImage
    /// Size of the full-resolution result this shows, in pixels.
    let contentSize: Point
    /// Part of the result covered, 0-1, y down.
    let region: (min: Point, max: Point)
    let histogram: ImageHistogram?
}

/// Owns the photo and does all pixel work off the main thread.
actor PhotoRenderer {
    nonisolated let source: PhotoSource
    nonisolated let folder: URL
    nonisolated let io: PixelIO

    private var rasters: [String: CIImage] = [:]
    private var patches: [String: CIImage] = [:]
    private var brushes: [UUID: (canvas: BrushCanvas, image: CIImage)] = [:]
    private var brushGuide: RGBRaster?
    private var depth: CIImage?
    private var redEyeFixed: [Bool: CIImage] = [:]

    static let depthFile = "depth.png"

    static func makeContext() -> CIContext {
        CIContext(options: [
            .workingColorSpace: ColorSpaces.working,
            .workingFormat: CIFormat.RGBAh,
            .cacheIntermediates: true,
            .highQualityDownsample: true,
            .name: "Penumbra",
        ])
    }

    init(url: URL, folder: URL, proxyLongSide: Int) throws {
        io = PixelIO(context: Self.makeContext())
        source = try PhotoSource(url: url, proxyLongSide: proxyLongSide, io: io)
        self.folder = folder
        let saved = folder.appendingPathComponent(Self.depthFile)
        depth = FileManager.default.fileExists(atPath: saved.path) ? GrayRaster.image(at: saved) : nil
    }

    // MARK: Drawing

    func render(_ job: RenderJob) -> RenderedFrame? {
        let photo = basePhoto(job.recipe, full: false)
        let image = picture(job, photo: photo, scale: source.proxyScale)
        guard let frame = rasterize(image) else { return nil }
        let content = contentSize(job)
        return RenderedFrame(image: frame, contentSize: content, region: (Point(0, 0), Point(1, 1)),
                             histogram: job.overlay == nil && !job.showsClipping ? io.histogram(frame) : nil)
    }

    /// A sharp version of what is on screen, for when the canvas is zoomed past the working copy.
    func renderDetail(_ job: RenderJob, region: (min: Point, max: Point), maxPixels: Point) -> RenderedFrame? {
        let content = contentSize(job)
        let size = (region.max - region.min) * content
        guard size.x > 1, size.y > 1 else { return nil }
        let full = picture(job, photo: basePhoto(job.recipe, full: true), scale: 1)
        let rect = CGRect(x: region.min.x * content.x, y: (1 - region.max.y) * content.y, width: size.x, height: size.y)
            .integral.intersection(full.extent)
        let scale = min(maxPixels.x / size.x, maxPixels.y / size.y, 1)
        guard !rect.isEmpty, let frame = rasterize(full.cropped(to: rect).atOrigin.scaled(by: scale)) else { return nil }
        let low = Point(rect.minX / content.x, 1 - rect.maxY / content.y)
        let high = Point(rect.maxX / content.x, 1 - rect.minY / content.y)
        return RenderedFrame(image: frame, contentSize: content, region: (low, high), histogram: nil)
    }

    private func contentSize(_ job: RenderJob) -> Point {
        let geometry = job.recipe.geometry
        if case .frame(let box) = job.framing { return box.size * geometry.orientedSize(source.size) }
        return geometry.outputSize(source: source.size)
    }

    private func picture(_ job: RenderJob, photo: CIImage, scale: CGFloat) -> CIImage {
        let geometry = job.recipe.geometry
        var frame: CropBox?
        if case .frame(let box) = job.framing { frame = box }
        let assets = assets(for: job.recipe, scale: scale, markup: frame == nil ? job.markup : nil)
        if job.showsOriginal {
            // Keep the crop so only the look changes when comparing.
            return RenderPipeline.applyGeometry(photo, geometry, frame: frame)
        }
        var image = RenderPipeline.develop(photo, recipe: job.recipe, assets: assets)
        if let overlay = job.overlay, let mask = job.recipe.masks.first(where: { $0.id == overlay.maskID }) {
            let selection = MaskBuilder.selection(mask, photo: RenderPipeline.heal(photo, job.recipe.heals, assets: assets), assets: assets)
            image = Kernel.maskOverlay(image, selection, extent: photo.extent, args: [
                CIVector(x: 0.9, y: 0.06, z: 0.04), 0.62, Double(overlay.style.rawValue),
            ])
        }
        image = RenderPipeline.applyGeometry(image, geometry, frame: frame)
        if frame == nil { image = RenderPipeline.finish(image, job.recipe.effectiveGlobal, markup: assets.markup) }
        return job.showsClipping ? Kernel.clipping(image) : image
    }

    private func rasterize(_ image: CIImage) -> CIImage? {
        let width = Int(image.extent.width.rounded(.up)), height = Int(image.extent.height.rounded(.up))
        guard width > 0, height > 0,
              let buffer = try? io.buffer(image, width: width, height: height, format: kCVPixelFormatType_64RGBAHalf,
                                          colorSpace: ColorSpaces.canvas) else { return nil }
        return CIImage(cvPixelBuffer: buffer, options: [.colorSpace: ColorSpaces.canvas])
    }

    // MARK: Inputs

    private func basePhoto(_ recipe: Recipe, full: Bool) -> CIImage {
        let photo = full ? source.full : source.proxy
        guard recipe.fixesRedEye else { return photo }
        if let fixed = redEyeFixed[full] { return fixed }
        var fixed = photo
        for filter in photo.autoAdjustmentFilters(options: [.enhance: false, .redEye: true]) {
            filter.setValue(fixed, forKey: kCIInputImageKey)
            fixed = filter.outputImage ?? fixed
        }
        redEyeFixed[full] = fixed.cropped(to: photo.extent)
        return redEyeFixed[full]!
    }

    private func assets(for recipe: Recipe, scale: CGFloat, markup: CIImage?) -> RenderAssets {
        var assets = RenderAssets(depth: depth, markup: markup)
        for heal in recipe.heals {
            guard let id = heal.patchID, let rect = heal.patchRect, let patch = patch(id) else { continue }
            let y = source.full.extent.height - CGFloat(rect.maxY)
            assets.patches[id] = patch.stretched(to: CGSize(width: rect.width, height: rect.height)).transformed(by: CGAffineTransform(translationX: CGFloat(rect.x), y: y)).scaled(by: scale)
        }
        for mask in recipe.masks {
            for component in mask.components {
                switch component.source {
                case .detected(let detected): assets.masks[detected.rasterID] = raster(detected.rasterID)
                case .brush(let strokes): assets.masks[component.id.uuidString] = brushImage(component.id, strokes)
                default: break
                }
            }
        }
        return assets
    }

    private func raster(_ id: String) -> CIImage? {
        if let cached = rasters[id] { return cached }
        let image = GrayRaster.image(at: folder.appendingPathComponent(id))
        rasters[id] = image
        return image
    }

    private func patch(_ id: String) -> CIImage? {
        if let cached = patches[id] { return cached }
        let image = CIImage(contentsOf: folder.appendingPathComponent(id))
        patches[id] = image
        return image
    }

    /// Size for painted masks: enough for clean edges, small enough to update while painting.
    nonisolated var brushSize: (width: Int, height: Int) {
        let scale = min(1600 / max(source.size.x, source.size.y), 1)
        return (max(Int(source.size.x * scale), 1), max(Int(source.size.y * scale), 1))
    }

    private func brushImage(_ id: UUID, _ strokes: [BrushStroke]) -> CIImage {
        let needsGuide = strokes.contains(where: \.isEdgeAware)
        if needsGuide && brushGuide == nil {
            brushGuide = io.rgb(source.proxy, width: brushSize.width, height: brushSize.height)
        }
        if let entry = brushes[id] {
            if needsGuide && entry.canvas.guide == nil { entry.canvas.guide = brushGuide }
            if !entry.canvas.update(to: strokes) { return entry.image }
            brushes[id]?.image = entry.canvas.raster.ciImage
        } else {
            let canvas = BrushCanvas(width: brushSize.width, height: brushSize.height, guide: brushGuide)
            canvas.update(to: strokes)
            brushes[id] = (canvas, canvas.raster.ciImage)
        }
        return brushes[id]!.image
    }

    // MARK: For the detectors

    /// The healed photo without tonal edits, which is what the models should look at.
    func analysisPhoto(_ recipe: Recipe) -> CIImage {
        RenderPipeline.heal(source.proxy, recipe.heals, assets: assets(for: recipe, scale: source.proxyScale, markup: nil))
    }

    /// Healed photo at full size, for the eraser.
    func fullPhoto(_ recipe: Recipe) -> CIImage {
        RenderPipeline.heal(source.full, recipe.heals, assets: assets(for: recipe, scale: 1, markup: nil))
    }

    var hasDepth: Bool { depth != nil }

    func setDepth(_ raster: GrayRaster) throws {
        try raster.writePNG(to: folder.appendingPathComponent(Self.depthFile))
        depth = raster.ciImage
    }

    /// Stores a mask bitmap and returns the name it can be referred to by.
    func store(_ raster: GrayRaster) throws -> String {
        let name = "mask-\(UUID().uuidString).png"
        try raster.writePNG(to: folder.appendingPathComponent(name))
        rasters[name] = raster.ciImage
        return name
    }

    func store(patch: CIImage) throws -> String {
        let name = "patch-\(UUID().uuidString).png"
        try io.context.writePNGRepresentation(of: patch, to: folder.appendingPathComponent(name),
                                              format: .RGBA16, colorSpace: ColorSpaces.displayP3, options: [:])
        return name
    }

    /// Average colour of a small area, before tonal edits. Linear and display-referred.
    func sample(at p: Point, recipe: Recipe) -> (linear: SIMD3<Double>, display: SIMD3<Double>) {
        let photo = analysisPhoto(recipe), radius = max(photo.longSide * 0.004, 2)
        let center = CGPoint(x: p.x * photo.extent.width, y: (1 - p.y) * photo.extent.height)
        let area = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            .intersection(photo.extent)
        guard !area.isEmpty else { return (SIMD3(repeating: 0.5), SIMD3(repeating: 0.5)) }
        func mean(_ space: CGColorSpace) -> SIMD3<Double> {
            let raster = io.rgb(photo.cropped(to: area), width: 8, height: 8, colorSpace: space)
            var sum = SIMD3<Double>(repeating: 0)
            for y in 0..<8 { for x in 0..<8 { let c = raster[x, y]; sum += SIMD3(Double(c.x), Double(c.y), Double(c.z)) } }
            return sum / 64
        }
        return (mean(ColorSpaces.working), mean(ColorSpaces.sRGB))
    }

    func sourceHistogram() -> ImageHistogram { io.histogram(source.proxy) }

    /// Forgets bitmaps no longer used by any version of the edit, and deletes their files.
    func discard(keeping ids: Set<String>) {
        rasters = rasters.filter { ids.contains($0.key) }
        patches = patches.filter { ids.contains($0.key) }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for file in files where (file.hasPrefix("mask-") || file.hasPrefix("patch-")) && !ids.contains(file) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(file))
        }
    }

    // MARK: Output

    func thumbnail(_ recipe: Recipe, markup: CIImage?, longSide: CGFloat = 720) -> Data? {
        let image = picture(RenderJob(recipe: recipe, markup: markup), photo: basePhoto(recipe, full: false), scale: source.proxyScale)
        return io.context.jpegRepresentation(of: image.scaled(by: min(longSide / image.longSide, 1)).integral,
                                             colorSpace: ColorSpaces.displayP3,
                                             options: [.lossyQuality: 0.82])
    }

    /// A small finished picture to try settings on.
    func still(_ recipe: Recipe, longSide: CGFloat) -> CIImage? {
        let image = picture(RenderJob(recipe: recipe), photo: basePhoto(recipe, full: false), scale: source.proxyScale)
        return rasterize(image.scaled(by: min(longSide / image.longSide, 1)).integral)
    }

    /// Light and color of a still after some settings are applied to it.
    /// - Parameter area: a stored mask, to measure only what it selects. The still has to be uncropped then.
    func measure(_ adjustments: Adjustments, on still: CIImage, within area: DetectedMask? = nil) -> PhotoMeasure {
        let image = RenderPipeline.finish(RenderPipeline.apply(adjustments, to: still), adjustments, markup: nil)
        let scale = min(160 / image.longSide, 1)
        let width = max(Int(image.extent.width * scale), 1), height = max(Int(image.extent.height * scale), 1)
        let mask = area.flatMap { raster($0.rasterID) }.map { io.gray($0, width: width, height: height) }
        return PhotoMeasure(io.rgb(image, width: width, height: height), within: mask)
    }

    /// Small previews of each look, for the strip.
    func lookPreviews(_ looks: [Look], recipe: Recipe, longSide: CGFloat) -> [String: CGImage] {
        var base = recipe
        base.look = nil
        base.masks = []
        base.blur.isEnabled = false
        let small = RenderPipeline.applyGeometry(analysisPhoto(base), base.geometry)
        let photo = small.scaled(by: min(longSide / small.longSide, 1)).integral
        guard let still = rasterize(photo) else { return [:] }
        var out: [String: CGImage] = [:]
        for look in looks {
            out[look.id] = io.preview(look.adjustments.adding(base.global), on: still)
        }
        return out
    }

    func export(_ recipe: Recipe, markup: CIImage?, settings: ExportSettings, name: String) throws -> URL {
        var image = picture(RenderJob(recipe: recipe, markup: markup), photo: basePhoto(recipe, full: true), scale: 1)
        let scale = settings.scale(for: Point(image.extent.width, image.extent.height))
        if scale < 1 {
            image = image.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1.0])
        }
        image = image.integral.settingProperties(Exporter.metadata(source.metadata, edit: recipe.details, size: image.extent.size,
                                                                   includesLocation: settings.includesLocation))
        return try Exporter.write(image, settings: settings, name: name, context: io.context)
    }
}

extension CIImage {
    /// Trims fractional edges left over from scaling, which would otherwise export as a thin border.
    var integral: CIImage {
        let e = extent
        let whole = CGRect(x: e.minX.rounded(.up), y: e.minY.rounded(.up),
                           width: max(e.width.rounded(.down), 1), height: max(e.height.rounded(.down), 1))
        return cropped(to: whole.intersection(e)).atOrigin
    }
}
