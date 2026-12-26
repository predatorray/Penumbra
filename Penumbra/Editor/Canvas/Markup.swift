import CoreImage
import PencilKit
import SwiftUI
import UIKit

/// Draws text and pencil marks into one transparent layer.
@MainActor
enum MarkupRenderer {
    static func image(_ markup: Markup, outputSize: Point, longSide: Double = 2560) -> CIImage? {
        guard !markup.isEmpty, outputSize.x > 0, outputSize.y > 0 else { return nil }
        let scale = min(longSide / max(outputSize.x, outputSize.y), 1)
        let size = CGSize(width: (outputSize.x * scale).rounded(), height: (outputSize.y * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .extended
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            if let data = markup.drawing, let drawing = try? PKDrawing(data: data), markup.drawingWidth > 0 {
                let canvas = CGRect(x: 0, y: 0, width: markup.drawingWidth, height: markup.drawingWidth * size.height / size.width)
                // PencilKit swaps black and white ink in dark mode, which must not reach the photo.
                UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                    drawing.image(from: canvas, scale: size.width / canvas.width).draw(in: CGRect(origin: .zero, size: size))
                }
            }
            for item in markup.texts { draw(item, in: size) }
        }
        return image.cgImage.map { CIImage(cgImage: $0) }
    }

    private static func draw(_ item: TextItem, in size: CGSize) {
        let height = item.size * max(size.width, size.height)
        let base = UIFont.systemFont(ofSize: height * 1.4, weight: item.isBold ? .bold : .regular)
        let descriptor = item.isSerif ? base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor : base.fontDescriptor
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let string = NSAttributedString(string: item.text, attributes: [
            .font: UIFont(descriptor: descriptor, size: height * 1.4),
            .foregroundColor: UIColor(red: item.color.x, green: item.color.y, blue: item.color.z, alpha: 1),
            .paragraphStyle: paragraph,
        ])
        let bounds = string.size()
        string.draw(in: CGRect(x: item.position.x * size.width - bounds.width / 2, y: item.position.y * size.height - bounds.height / 2,
                               width: bounds.width, height: bounds.height))
    }
}

/// Apple's own drawing tools, laid exactly over the photo.
struct DrawingCanvas: UIViewRepresentable {
    let model: EditorModel
    /// What the recipe holds. Differs from what is on the canvas after an undo or redo.
    let saved: Data?

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> PKCanvasView {
        let view = PKCanvasView()
        view.overrideUserInterfaceStyle = .light
        view.backgroundColor = .clear
        view.isOpaque = false
        view.drawingPolicy = .anyInput
        view.isScrollEnabled = false
        context.coordinator.load(into: view)
        view.delegate = context.coordinator
        context.coordinator.picker.setVisible(true, forFirstResponder: view)
        context.coordinator.picker.addObserver(view)
        DispatchQueue.main.async { view.becomeFirstResponder() }
        return view
    }

    func updateUIView(_ view: PKCanvasView, context: Context) {
        if saved != context.coordinator.saved { context.coordinator.load(into: view) }
    }

    static func dismantleUIView(_ view: PKCanvasView, coordinator: Coordinator) {
        coordinator.picker.setVisible(false, forFirstResponder: view)
        view.resignFirstResponder()
    }

    @MainActor
    final class Coordinator: NSObject, PKCanvasViewDelegate {
        let model: EditorModel
        let picker = PKToolPicker()
        private(set) var saved: Data?
        private var shown = PKDrawing()

        init(model: EditorModel) { self.model = model }

        func load(into view: PKCanvasView) {
            let markup = model.recipe.markup
            saved = markup.drawing
            shown = PKDrawing()
            if let data = markup.drawing, let drawing = try? PKDrawing(data: data), markup.drawingWidth > 0 {
                let scale = model.viewport.size.x / markup.drawingWidth
                shown = drawing.transformed(using: CGAffineTransform(scaleX: scale, y: scale))
            }
            view.drawing = shown
        }

        func canvasViewDrawingDidChange(_ view: PKCanvasView) {
            // Also called for the drawing loaded above, which is not an edit.
            guard view.drawing != shown else { return }
            shown = view.drawing
            saved = shown.bounds.isEmpty ? nil : shown.dataRepresentation()
            model.setDrawing(saved, width: Double(view.bounds.width))
        }
    }
}
