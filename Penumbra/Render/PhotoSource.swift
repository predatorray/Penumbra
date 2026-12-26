import CoreImage
import CoreVideo
import ImageIO
import UniformTypeIdentifiers

/// The untouched original, plus a working copy small enough to edit in real time.
struct PhotoSource: @unchecked Sendable {
    let url: URL
    let isRAW: Bool
    /// The RAW data couldn't be decoded, so this is the JPEG the camera stored next to it.
    let usesEmbeddedPreview: Bool
    /// Full resolution, upright, starting at zero. Decoded on demand.
    let full: CIImage
    /// Reduced copy held in memory.
    let proxy: CIImage
    let metadata: [CFString: Any]
    /// What the file says about how the photo was taken.
    let details: PhotoDetails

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
            // Nil, and not an error, for a camera or compression mode this system can't decode.
            image = raw.outputImage.flatMap(Self.usable)
        }
        let preview = isRAW && image == nil ? Self.embeddedPreview(url) : nil
        usesEmbeddedPreview = preview != nil
        image = image ?? preview ?? CIImage(contentsOf: url, options: [.applyOrientationProperty: true]).flatMap(Self.usable)
        guard let image else { throw PenumbraError.unreadablePhoto }
        full = image.atOrigin

        let scale = min(CGFloat(proxyLongSide) / full.longSide, 1)
        let width = max(Int((full.extent.width * scale).rounded()), 1)
        let height = max(Int((full.extent.height * scale).rounded()), 1)
        let buffer = try io.buffer(full, width: width, height: height, format: kCVPixelFormatType_64RGBAHalf,
                                   colorSpace: ColorSpaces.working)
        proxy = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: ColorSpaces.working])

        let source = CGImageSourceCreateWithURL(url as CFURL, nil)
        metadata = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] } ?? [:]
        details = PhotoDetails(metadata: metadata)
    }

    private static func usable(_ image: CIImage) -> CIImage? {
        let extent = image.extent
        return !extent.isInfinite && extent.width >= 1 && extent.height >= 1 ? image : nil
    }

    private static func embeddedPreview(_ url: URL) -> CIImage? {
        guard let file = try? Data(contentsOf: url, options: .mappedIfSafe),
              let preview = EmbeddedPreview.largest(in: file) else { return nil }
        // The RAW file's orientation is the one to trust, so any in the JPEG is left alone.
        return CIImage(data: file.subdata(in: preview.range), options: [.applyOrientationProperty: false])
            .flatMap { usable($0.oriented(forExifOrientation: Int32(preview.orientation))) }
    }
}
