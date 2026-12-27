import CoreImage
import Observation

/// The photos that come with the app to show looks on. Each is named after the starter look that
/// changes it the most visibly, and has much the same on both sides of its middle, where the
/// original meets the look. See THIRD_PARTY.md for who took them.
enum LookPhoto: String, CaseIterable {
    case daylight, portra, tealAmber = "teal-amber", noir, dusk, forest, faded, punch

    /// Width over height.
    var aspect: CGFloat {
        switch self {
        case .daylight, .tealAmber, .noir, .forest: return 3 / 4
        case .portra, .dusk, .faded, .punch: return 4 / 3
        }
    }

    var url: URL? { Bundle.main.url(forResource: "look-\(rawValue)", withExtension: "jpg") }
}

/// A look and the photo it is shown on.
struct LookSample: Identifiable {
    let look: Look
    let photo: LookPhoto
    var id: String { "\(look.id) \(photo.rawValue)" }

    /// The looks on the Home tab. Your own come first, but leave room for the built-in ones.
    static func row(saved: [Look]) -> [LookSample] {
        let photos = LookPhoto.allCases
        let own = saved.prefix(4).enumerated().map { position, look in
            // Counted from the oldest, so saving another look leaves these on the photos they had.
            LookSample(look: look, photo: photos[(saved.count - 1 - position) % photos.count])
        }
        return own + LookLibrary.starters.map { LookSample(look: $0, photo: LookPhoto(rawValue: $0.id) ?? .daylight) }
    }
}

/// Pictures of looks for the Home tab, half with the look and half without. The photos go through
/// the same pipeline as any other, so they show what the look really does.
@MainActor @Observable
final class LookSamples {
    private(set) var images: [LookSample.ID: CGImage] = [:]

    func load(_ samples: [LookSample]) async {
        let missing = samples.filter { images[$0.id] == nil }
        guard !missing.isEmpty else { return }
        let painter = Painter()
        for sample in missing {
            let image = await painter.paint(sample.look.adjustments, on: sample.photo)
            if Task.isCancelled { return }
            images[sample.id] = image
        }
    }

    private actor Painter {
        private let io = PixelIO(context: PhotoRenderer.makeContext())

        func paint(_ adjustments: Adjustments, on photo: LookPhoto) -> CGImage? {
            photo.url.flatMap { CIImage(contentsOf: $0) }.flatMap { io.preview(adjustments, on: $0, isSplit: true) }
        }
    }
}
