import CoreImage
import Observation

/// Pictures of looks for the Home tab. They all show one photo, so they can be compared, and it goes
/// through the same pipeline as any other, so they show what the look really does.
@MainActor @Observable
final class LookSamples {
    private(set) var images: [String: CGImage] = [:]

    func load(_ looks: [Look]) async {
        let missing = looks.filter { images[$0.id] == nil }
        guard !missing.isEmpty else { return }
        let painter = Painter()
        for look in missing {
            let image = await painter.paint(look.adjustments)
            if Task.isCancelled { return }
            images[look.id] = image
        }
    }

    private actor Painter {
        private let io = PixelIO(context: PhotoRenderer.makeContext())
        /// Howard R. Hollem's lathe operator, 1942. See THIRD_PARTY.md.
        private lazy var photo = Bundle.main.url(forResource: "LookSample", withExtension: "jpg").flatMap { CIImage(contentsOf: $0) }

        func paint(_ adjustments: Adjustments) -> CGImage? {
            photo.flatMap { io.preview(adjustments, on: $0) }
        }
    }
}
