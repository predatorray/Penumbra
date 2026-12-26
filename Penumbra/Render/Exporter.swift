import CoreImage
import ImageIO
import Photos

enum Exporter {
    static func write(_ image: CIImage, settings: ExportSettings, name: String, context: CIContext) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let safeName = name.components(separatedBy: CharacterSet(charactersIn: "/:")).joined(separator: "-")
        let url = folder.appendingPathComponent(safeName.isEmpty ? "Photo" : safeName).appendingPathExtension(settings.format.fileExtension)
        try? FileManager.default.removeItem(at: url)
        let space = settings.profile == .sRGB ? ColorSpaces.sRGB : ColorSpaces.displayP3
        let quality: [CIImageRepresentationOption: Any] = [.lossyQuality: settings.quality]
        switch settings.format {
        case .jpeg: try context.writeJPEGRepresentation(of: image, to: url, colorSpace: space, options: quality)
        case .heic:
            do {
                try context.writeHEIF10Representation(of: image, to: url, colorSpace: space, options: quality)
            } catch {
                // Older encoders only do 8-bit.
                try context.writeHEIFRepresentation(of: image, to: url, format: .RGBA8, colorSpace: space, options: quality)
            }
        case .png: try context.writePNGRepresentation(of: image, to: url, format: .RGBA16, colorSpace: space, options: [:])
        case .tiff16: try context.writeTIFFRepresentation(of: image, to: url, format: .RGBA16, colorSpace: space, options: [:])
        }
        return url
    }

    /// Camera data to carry over, with the user's corrections. The pixels are already upright, so
    /// orientation is reset, and location is left out unless asked for.
    static func metadata(_ file: [CFString: Any], edit: DetailsEdit = DetailsEdit(), size: CGSize, includesLocation: Bool) -> [AnyHashable: Any] {
        let original = edit.applied(to: file)
        var out: [AnyHashable: Any] = [:]
        for key in [kCGImagePropertyExifDictionary, kCGImagePropertyTIFFDictionary, kCGImagePropertyExifAuxDictionary] {
            if var section = original[key] as? [CFString: Any] {
                section[kCGImagePropertyExifPixelXDimension] = nil
                section[kCGImagePropertyExifPixelYDimension] = nil
                section[kCGImagePropertyTIFFOrientation] = nil
                out[key as String] = section
            }
        }
        if includesLocation, let gps = original[kCGImagePropertyGPSDictionary] { out[kCGImagePropertyGPSDictionary as String] = gps }
        out[kCGImagePropertyOrientation as String] = 1
        return out
    }

    /// Adds a finished file to the photo library. Only asks for permission to add, never to read.
    static func saveToPhotos(_ url: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw ExportError.photosDenied }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: url, options: nil)
        }
    }

    enum ExportError: LocalizedError {
        case photosDenied
        var errorDescription: String? {
            "Penumbra can't add to your photo library. Allow it in Settings, or save to Files instead."
        }
    }
}

extension CIImageRepresentationOption {
    /// Core Image takes ImageIO's quality key but has no name of its own for it.
    static let lossyQuality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
}
