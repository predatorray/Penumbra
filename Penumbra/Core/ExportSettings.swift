import Foundation

struct ExportSettings: Codable, Equatable {
    enum Format: String, Codable, CaseIterable {
        case jpeg, heic, png, tiff16

        var title: String {
            switch self {
            case .jpeg: return "JPEG"
            case .heic: return "HEIF"
            case .png: return "PNG"
            case .tiff16: return "TIFF 16-bit"
            }
        }

        var fileExtension: String {
            switch self {
            case .jpeg: return "jpg"
            case .heic: return "heic"
            case .png: return "png"
            case .tiff16: return "tif"
            }
        }

        var hasQuality: Bool { self == .jpeg || self == .heic }
        var tier: Tier { self == .tiff16 || self == .png ? .advanced : .essential }
    }

    enum Size: Codable, Equatable, Hashable {
        case full
        case longEdge(Int)

        static let presets: [Size] = [.full, .longEdge(4096), .longEdge(2048), .longEdge(1080)]

        var title: String {
            switch self {
            case .full: return "Full size"
            case .longEdge(let px): return "\(px) px"
            }
        }
    }

    enum ColorProfile: String, Codable, CaseIterable {
        case displayP3, sRGB
        var title: String { self == .sRGB ? "sRGB" : "Display P3" }
    }

    var format = Format.jpeg
    var quality = 0.92
    var size = Size.full
    var profile = ColorProfile.displayP3
    var includesLocation = false

    /// Scale to apply to a photo of the given pixel size. Never enlarges.
    func scale(for output: Point) -> Double {
        guard case .longEdge(let edge) = size else { return 1 }
        return min(Double(edge) / max(output.x, output.y), 1)
    }
}
