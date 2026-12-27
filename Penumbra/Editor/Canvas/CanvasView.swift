import CoreImage
import MetalKit
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Shows the rendered photo and turns touches, Pencil, trackpad and mouse into edits.
struct CanvasView: UIViewRepresentable {
    let model: EditorModel
    // Passed in so SwiftUI knows to redraw when they change.
    let frame: RenderedFrame?
    let detail: RenderedFrame?
    let viewport: Viewport
    let interaction: CanvasInteraction

    func makeUIView(context: Context) -> CanvasUIView { CanvasUIView(model: model) }

    func updateUIView(_ view: CanvasUIView, context: Context) {
        view.base = frame
        view.detail = detail
        view.viewport = viewport
        view.interactionChanged(interaction)
        view.setNeedsDisplay()
    }
}

final class CanvasUIView: MTKView, MTKViewDelegate, UIGestureRecognizerDelegate {
    var base: RenderedFrame?
    var detail: RenderedFrame?
    var viewport = Viewport()

    private let model: EditorModel
    private let queue: MTLCommandQueue?
    private let ciContext: CIContext?
    private let stroke = StrokeRecognizer()
    private let onePan = UIPanGestureRecognizer()
    private var hasStroke = false

    init(model: EditorModel) {
        self.model = model
        let device = MTLCreateSystemDefaultDevice()
        queue = device?.makeCommandQueue()
        ciContext = queue.map {
            CIContext(mtlCommandQueue: $0, options: [.workingColorSpace: ColorSpaces.working, .workingFormat: CIFormat.RGBAh,
                                                     .cacheIntermediates: false, .name: "Penumbra canvas"])
        }
        super.init(frame: .zero, device: device)
        framebufferOnly = false
        isPaused = true
        enableSetNeedsDisplay = true
        colorPixelFormat = .bgra8Unorm
        (layer as? CAMetalLayer)?.colorspace = ColorSpaces.displayP3
        backgroundColor = UIColor(white: 0.045, alpha: 1)
        delegate = self
        isMultipleTouchEnabled = true
        isAccessibilityElement = true
        accessibilityLabel = "Photo"
        accessibilityIdentifier = "canvas"
        addGestures()
    }

    required init(coder: NSCoder) { fatalError("CanvasUIView is created in code") }

    // MARK: Drawing

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = Point(bounds.size), scale = Double(contentScaleFactor)
        guard size.x > 1, size.y > 1, model.viewport.view != size || model.displayScale != scale else { return }
        // Changing observed state during layout is not allowed, so do it right after.
        DispatchQueue.main.async { [model] in
            model.displayScale = scale
            model.viewport.view = size
            model.viewport.settle()
            model.refreshDetail()
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { setNeedsDisplay() }

    func draw(in view: MTKView) {
        guard let ciContext, let commands = queue?.makeCommandBuffer(), let drawable = currentDrawable else { return }
        let bounds = CGRect(origin: .zero, size: drawableSize)
        var image = CIImage(color: CIColor(red: 0.0035, green: 0.0035, blue: 0.0035, colorSpace: ColorSpaces.working)!).cropped(to: bounds)
        for case let layer? in [base, detail] where layer.contentSize == viewport.content {
            image = place(layer).composited(over: image)
        }
        let destination = CIRenderDestination(width: Int(bounds.width), height: Int(bounds.height), pixelFormat: colorPixelFormat,
                                              commandBuffer: commands) { drawable.texture }
        destination.colorSpace = ColorSpaces.displayP3
        do {
            try ciContext.startTask(toRender: image.cropped(to: bounds), from: bounds, to: destination, at: .zero)
        } catch {
            return
        }
        commands.present(drawable)
        commands.commit()
    }

    private func place(_ layer: RenderedFrame) -> CIImage {
        let scale = Double(contentScaleFactor)
        let low = viewport.toView(layer.region.min) * scale, high = viewport.toView(layer.region.max) * scale
        let sx = (high.x - low.x) / Double(layer.image.extent.width), sy = (high.y - low.y) / Double(layer.image.extent.height)
        // Past 3x, show real pixels and not a blur of them.
        let image = sx > 3 ? layer.image.samplingNearest() : layer.image
        return image.transformed(by: CGAffineTransform(a: sx, b: 0, c: 0, d: sy, tx: low.x, ty: Double(drawableSize.height) - high.y))
    }

    // MARK: Gestures

    private func addGestures() {
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        let twoPan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        twoPan.minimumNumberOfTouches = 2
        // Two-finger scrolling on a trackpad, or a mouse wheel.
        twoPan.allowedScrollTypesMask = .all
        onePan.addTarget(self, action: #selector(panned(_:)))
        onePan.maximumNumberOfTouches = 1
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        // Otherwise zooming in would hide the controls and show them again.
        tap.require(toFail: doubleTap)
        let press = UILongPressGestureRecognizer(target: self, action: #selector(pressed(_:)))
        press.minimumPressDuration = 0.25
        press.allowableMovement = 8
        stroke.addTarget(self, action: #selector(stroked(_:)))
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:)))
        for gesture in [pinch, twoPan, onePan, doubleTap, tap, press, stroke, hover] as [UIGestureRecognizer] {
            gesture.delegate = self
            addGestureRecognizer(gesture)
        }
    }

    func interactionChanged(_ interaction: CanvasInteraction) {
        stroke.isEnabled = interaction != .none
        // Dragging a value needs no taps. They hide the controls, or zoom.
        stroke.recognizesTaps = interaction != .scrub
        onePan.isEnabled = interaction == .none
    }

    func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool {
        // Pinch and two-finger pan work as one movement.
        a is UIPinchGestureRecognizer || b is UIPinchGestureRecognizer
    }

    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        if let tap = gesture as? UITapGestureRecognizer, tap.numberOfTapsRequired == 2 { return !model.interaction.usesBrush }
        // Holding to compare and tapping to hide the controls would get in the way of painting and picking.
        if gesture is UILongPressGestureRecognizer || gesture is UITapGestureRecognizer {
            return model.interaction == .none || model.interaction == .scrub
        }
        return true
    }

    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        if g.state == .changed {
            model.viewport.zoom(by: Double(g.scale), around: Point(g.location(in: self)))
            g.scale = 1
        } else if g.state == .ended { model.refreshDetail() }
    }

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        if g.state == .changed {
            model.viewport.pan(by: Point(g.translation(in: self)))
            g.setTranslation(.zero, in: self)
        } else if g.state == .ended { model.refreshDetail() }
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        // Next to a drawing, a tap is more likely a stray touch, and Done is among the controls.
        guard !model.isDrawing else { return }
        withAnimation(.snappy) { model.showsControls.toggle() }
    }

    @objc private func doubleTapped(_ g: UITapGestureRecognizer) {
        model.viewport.toggleActualSize(around: Point(g.location(in: self)), displayScale: model.displayScale)
        model.refreshDetail()
    }

    @objc private func pressed(_ g: UILongPressGestureRecognizer) {
        if g.state == .began { model.isComparing = true }
        if g.state == .ended || g.state == .cancelled { model.isComparing = false }
    }

    @objc private func hovered(_ g: UIHoverGestureRecognizer) {
        model.hover = g.state == .began || g.state == .changed ? Point(g.location(in: self)) : nil
    }

    @objc private func stroked(_ g: StrokeRecognizer) {
        let points = g.takePoints().map { viewport.toContent(Point($0)) }
        switch g.state {
        case .began:
            hasStroke = true
            if let first = points.first { model.strokeBegan(at: first) }
            if points.count > 1 { model.strokeMoved(to: Array(points.dropFirst()), travel: g.travel(in: self)) }
        case .changed:
            model.hover = Point(g.location(in: self))
            model.strokeMoved(to: points, travel: g.travel(in: self))
        case .ended:
            if !hasStroke, let first = points.first { model.strokeBegan(at: first) }
            hasStroke = false
            if g.isTap, let p = points.last ?? g.origin.map({ viewport.toContent(Point($0)) }) { model.tapped(at: p) }
            model.strokeEnded(isTap: g.isTap)
            model.hover = nil
        case .cancelled:
            hasStroke = false
            model.strokeCancelled()
            model.hover = nil
        default:
            break
        }
    }
}

/// Follows one finger or the Pencil at full sample rate, and gives way as soon as a second finger lands.
final class StrokeRecognizer: UIGestureRecognizer {
    private var points: [CGPoint] = []
    private(set) var origin: CGPoint?
    private var farthest: CGFloat = 0
    private weak var tracked: UITouch?

    var recognizesTaps = true
    var isTap: Bool { farthest < 8 }

    /// Points collected since the last call.
    func takePoints() -> [CGPoint] {
        defer { points = [] }
        return points
    }

    func travel(in view: UIView) -> Double {
        guard let origin, view.bounds.width > 0 else { return 0 }
        return Double((location(in: view).x - origin.x) / view.bounds.width)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard tracked == nil, touches.count == 1, let touch = touches.first else {
            state = state == .possible ? .failed : .cancelled
            return
        }
        tracked = touch
        origin = touch.location(in: view)
        points = [origin!]
        // The Pencil never pinches, so it can start at once. A finger waits to see if another follows.
        if touch.type == .pencil { state = .began }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = tracked, touches.contains(touch), let origin else { return }
        for sample in event.coalescedTouches(for: touch) ?? [touch] { points.append(sample.location(in: view)) }
        let now = touch.location(in: view)
        farthest = max(farthest, hypot(now.x - origin.x, now.y - origin.y))
        if state == .possible { if farthest > 4 { state = .began } } else { state = .changed }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = tracked, touches.contains(touch) else { return }
        // A tap goes straight from possible to ended, without ever passing through began.
        state = state == .possible && !recognizesTaps ? .failed : .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .cancelled }

    override func reset() {
        points = []
        origin = nil
        tracked = nil
        farthest = 0
    }
}
