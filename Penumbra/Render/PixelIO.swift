import CoreImage
import CoreImage.CIFilterBuiltins
import CoreVideo
import ImageIO
import UniformTypeIdentifiers

enum ColorSpaces {
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    static let displayP3 = CGColorSpace(name: CGColorSpace.displayP3)!
    static let working = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    /// What the canvas is handed: half-float, so nothing is clipped before the display does it.
    static let canvas = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
}

enum PenumbraError: LocalizedError {
    case unreadablePhoto, renderFailed, modelMissing(String), nothingFound(String), saveFailed

    var errorDescription: String? {
        switch self {
        case .unreadablePhoto: return "This photo couldn't be opened."
        case .renderFailed: return "The photo couldn't be rendered. Try closing other apps to free up memory."
        case .modelMissing(let name): return "\(name) isn't included in this build. Run Scripts/fetch-models.sh and build again."
        case .nothingFound(let what): return "No \(what) found in this photo."
        case .saveFailed: return "The edit couldn't be saved. Check that there is free space."
        }
    }
}

/// Moves pixels between Core Image and memory.
struct PixelIO: @unchecked Sendable {
    let context: CIContext

    static func makeBuffer(width: Int, height: Int, format: OSType) -> CVPixelBuffer? {
        let attributes: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferMetalCompatibilityKey: true,
        ]
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, format, attributes as CFDictionary, &buffer)
        return buffer
    }

    /// Renders the image's extent into a new buffer of the given size, stretching if needed.
    func buffer(_ image: CIImage, width: Int, height: Int, format: OSType = kCVPixelFormatType_32BGRA,
                colorSpace: CGColorSpace? = ColorSpaces.sRGB) throws -> CVPixelBuffer {
        guard let buffer = Self.makeBuffer(width: width, height: height, format: format) else { throw PenumbraError.renderFailed }
        let size = CGSize(width: width, height: height)
        context.render(image.stretched(to: size), to: buffer, bounds: CGRect(origin: .zero, size: size), colorSpace: colorSpace)
        return buffer
    }

    /// A mask as bytes. Values are taken as they are, with no colour management.
    func gray(_ image: CIImage, width: Int, height: Int) -> GrayRaster {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let size = CGSize(width: width, height: height)
        context.render(image.stretched(to: size), toBitmap: &pixels, rowBytes: width * 4,
                       bounds: CGRect(origin: .zero, size: size), format: .RGBA8, colorSpace: nil)
        return GrayRaster(width: width, height: height, pixels: stride(from: 0, to: pixels.count, by: 4).map { pixels[$0] })
    }

    /// Display-referred colour as floats.
    func rgb(_ image: CIImage, width: Int, height: Int, colorSpace: CGColorSpace = ColorSpaces.sRGB) -> RGBRaster {
        var pixels = [Float](repeating: 0, count: width * height * 4)
        let size = CGSize(width: width, height: height)
        context.render(image.stretched(to: size), toBitmap: &pixels, rowBytes: width * 16,
                       bounds: CGRect(origin: .zero, size: size), format: .RGBAf, colorSpace: colorSpace)
        var out = [Float](repeating: 0, count: width * height * 3)
        for i in 0..<(width * height) {
            out[i * 3] = pixels[i * 4]
            out[i * 3 + 1] = pixels[i * 4 + 1]
            out[i * 3 + 2] = pixels[i * 4 + 2]
        }
        return RGBRaster(width: width, height: height, pixels: out)
    }

    /// One channel as floats, untouched by colour management.
    func values(_ image: CIImage, width: Int, height: Int) -> [Float] {
        var pixels = [Float](repeating: 0, count: width * height * 4)
        let size = CGSize(width: width, height: height)
        context.render(image.stretched(to: size), toBitmap: &pixels, rowBytes: width * 16,
                       bounds: CGRect(origin: .zero, size: size), format: .RGBAf, colorSpace: nil)
        return stride(from: 0, to: pixels.count, by: 4).map { pixels[$0] }
    }

    /// A small image with adjustments applied, as a picture for the interface. The left half can get others.
    func preview(_ a: Adjustments, left: Adjustments? = nil, on still: CIImage) -> CGImage? {
        func edited(_ a: Adjustments) -> CIImage { RenderPipeline.finish(RenderPipeline.apply(a, to: still), a, markup: nil) }
        var image = edited(a)
        if let left {
            var half = still.extent
            half.size.width = (half.width / 2).rounded()
            image = edited(left).cropped(to: half).composited(over: image)
        }
        return context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: ColorSpaces.displayP3)
    }

    /// An ordinary picture, for models that take one.
    func picture(_ image: CIImage) -> CGImage? {
        context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: ColorSpaces.sRGB)
    }

    func histogram(_ image: CIImage) -> ImageHistogram {
        let longest = 256.0 / Double(image.longSide)
        let raster = rgb(image, width: max(Int(image.extent.width * longest), 1), height: max(Int(image.extent.height * longest), 1))
        var bins = [[Double]](repeating: [Double](repeating: 0, count: 256), count: 4)
        for i in 0..<(raster.width * raster.height) {
            let r = raster.pixels[i * 3], g = raster.pixels[i * 3 + 1], b = raster.pixels[i * 3 + 2]
            for (channel, value) in [r, g, b, r * 0.2126 + g * 0.7152 + b * 0.0722].enumerated() {
                bins[channel][Int(min(max(value, 0), 1) * 255)] += 1
            }
        }
        return ImageHistogram(red: bins[0], green: bins[1], blue: bins[2], luma: bins[3])
    }
}

extension GrayRaster {
    var ciImage: CIImage {
        CIImage(bitmapData: Data(pixels), bytesPerRow: width, size: CGSize(width: width, height: height),
                format: .L8, colorSpace: nil)
    }

    func writePNG(to url: URL) throws {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw PenumbraError.saveFailed }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw PenumbraError.saveFailed }
    }

    /// Reads a stored mask without letting colour management touch its values.
    static func image(at url: URL) -> CIImage? { CIImage(contentsOf: url, options: [.colorSpace: NSNull()]) }
}

extension RGBRaster {
    /// The raster as an image that fades out where the mask does.
    func ciImage(alpha: GrayRaster, colorSpace: CGColorSpace = ColorSpaces.sRGB) -> CIImage {
        var rgba = [Float](repeating: 1, count: width * height * 4)
        for i in 0..<(width * height) { for c in 0..<3 { rgba[i * 4 + c] = pixels[i * 3 + c] } }
        let data = rgba.withUnsafeBufferPointer { Data(buffer: $0) }
        let opaque = CIImage(bitmapData: data, bytesPerRow: width * 16, size: CGSize(width: width, height: height),
                             format: .RGBAf, colorSpace: colorSpace)
        // Transparency goes on after colour conversion, so soft edges keep their hue.
        let filter = CIFilter.blendWithRedMask()
        filter.inputImage = opaque
        filter.backgroundImage = CIImage.empty()
        filter.maskImage = alpha.ciImage
        return filter.outputImage ?? opaque
    }
}
