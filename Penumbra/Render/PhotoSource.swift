import CoreImage
import CoreVideo
import ImageIO
import UniformTypeIdentifiers

/// The untouched original, plus a working copy small enough to edit in real time.
struct PhotoSource: @unchecked Sendable {
    let url: URL
    let isRAW: Bool
    /// Full resolution, upright, starting at zero. Decoded on demand.
    let full: CIImage
    /// Reduced copy held in memory.
    let proxy: CIImage
    let metadata: [CFString: Any]

    var size: Point { Point(full.extent.width, full.extent.height) }
    var proxyScale: CGFloat { proxy.extent.width / full.extent.width }

    init(url: URL, proxyLongSide: Int, io: PixelIO) throws {
        self.url = url
        let type = UTType(filenameExtension: url.pathExtension)
        isRAW = type?.conforms(to: .rawImage) ?? false

        var image: CIImage?
        if isRAW, let raw = CIRAWFilter(imageURL: url) {
            // Keep highlights the sensor recorded above white. The Highlights slider can reach them.
            raw.extendedDynamicRangeAmount = 1
            if raw.isLensCorrectionSupported { raw.isLensCorrectionEnabled = true }
            image = raw.outputImage
        }
        image = image ?? CIImage(contentsOf: url, options: [.applyOrientationProperty: true])
        guard let image, !image.extent.isInfinite, image.extent.width >= 1, image.extent.height >= 1 else {
            throw PenumbraError.unreadablePhoto
        }
        full = image.atOrigin

        let scale = min(CGFloat(proxyLongSide) / full.longSide, 1)
        let width = max(Int((full.extent.width * scale).rounded()), 1)
        let height = max(Int((full.extent.height * scale).rounded()), 1)
        let buffer = try io.buffer(full, width: width, height: height, format: kCVPixelFormatType_64RGBAHalf,
                                   colorSpace: ColorSpaces.working)
        proxy = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: ColorSpaces.working])

        let source = CGImageSourceCreateWithURL(url as CFURL, nil)
        metadata = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] } ?? [:]
    }

    /// "ƒ/1.8  1/250  ISO 100  26 mm", from whatever the file recorded.
    var captureSummary: String {
        let exif = metadata[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        var parts: [String] = []
        if let f = exif[kCGImagePropertyExifFNumber] as? Double { parts.append(String(format: "ƒ/%.1f", f)) }
        if let t = exif[kCGImagePropertyExifExposureTime] as? Double, t > 0 {
            parts.append(t < 0.4 ? "1/\(Int((1 / t).rounded()))" : String(format: "%.1fs", t))
        }
        if let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first { parts.append("ISO \(iso)") }
        if let mm = exif[kCGImagePropertyExifFocalLenIn35mmFilm] as? Int { parts.append("\(mm) mm") }
        return parts.joined(separator: "  ")
    }
}
