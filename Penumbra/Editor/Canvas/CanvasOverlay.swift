import SwiftUI

/// Handles, outlines and markers drawn over the photo for whichever tool is active.
struct CanvasOverlay: View {
    @Bindable var model: EditorModel

    var body: some View {
        ZStack {
            if model.tool == .crop { CropOverlay(model: model) }
            if model.tool == .mask, let component = model.selectedComponent, model.pick == nil {
                switch component.source {
                case .linear(let gradient): LinearHandles(model: model, gradient: gradient)
                case .radial(let gradient): RadialHandles(model: model, gradient: gradient)
                default: EmptyView()
                }
            }
            if model.tool == .heal { HealMarkers(model: model) }
            if model.tool == .markup { TextHandles(model: model) }
            if model.interaction.usesBrush, let hover = model.hover { BrushCursor(size: model.brushSize, feather: model.brush.feather, at: hover) }
            if let stroke = model.activeStroke ?? model.pendingHeal, model.tool == .heal || model.pick != nil {
                StrokeTint(model: model, stroke: stroke)
            }
        }
        .clipped()
    }
}

extension EditorModel {
    /// Photo position (0-1) to a point in the canvas view.
    func viewPoint(_ photo: Point) -> CGPoint { CGPoint(viewport.toView(outputPoint(photo))) }
    func photoPoint(atView p: CGPoint) -> Point { photoPoint(viewport.toContent(Point(p))) }
}

private struct BrushCursor: View {
    let size: Double
    let feather: Double
    let at: Point

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.9), lineWidth: 1).frame(width: size, height: size)
            Circle().stroke(.white.opacity(0.35), lineWidth: 1).frame(width: size * (1 - feather), height: size * (1 - feather))
        }
        .shadow(color: .black.opacity(0.6), radius: 1)
        .position(CGPoint(at))
        .allowsHitTesting(false)
    }
}

private struct StrokeTint: View {
    let model: EditorModel
    let stroke: BrushStroke
    @State private var isPulsing = false

    var body: some View {
        let points = stroke.points.map { model.viewPoint(Point($0)) }
        let width = stroke.radius * 2 * max(model.photoSize.x, model.photoSize.y) * model.viewport.scale
        Path { path in
            guard let first = points.first else { return }
            path.move(to: first)
            for p in points.dropFirst() { path.addLine(to: p) }
            if points.count == 1 { path.addLine(to: CGPoint(x: first.x + 0.1, y: first.y)) }
        }
        .stroke(Theme.accent.opacity(isPulsing ? 0.3 : 0.55), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        .animation(model.pendingHeal == nil ? nil : .easeInOut(duration: 0.6).repeatForever(), value: isPulsing)
        .onAppear { isPulsing = model.pendingHeal != nil }
        .allowsHitTesting(false)
    }
}

/// A dot that is easy to see on any photo and easy to grab with a finger.
struct Handle: View {
    var size: CGFloat = 16
    var isFilled = true

    var body: some View {
        Circle()
            .fill(isFilled ? Color.white : Color.black.opacity(0.35))
            .overlay(Circle().stroke(Color.white, lineWidth: 2))
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.55), radius: 3)
            .frame(width: 44, height: 44)
            .contentShape(Circle())
    }
}

// MARK: - Gradients

private struct LinearHandles: View {
    let model: EditorModel
    let gradient: LinearGradientMask
    @State private var origin: LinearGradientMask?

    var body: some View {
        let start = model.viewPoint(gradient.start), end = model.viewPoint(gradient.end)
        ZStack {
            guide(at: gradient.start, opacity: 0.9)
            guide(at: (gradient.start + gradient.end) / 2, opacity: 0.45, dash: [5, 5])
            guide(at: gradient.end, opacity: 0.9)
            Handle().position(start).gesture(drag { $0.start = $1 })
            Handle(isFilled: false).position(end).gesture(drag { $0.end = $1 })
            Handle(size: 10).position(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2).gesture(move)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Linear gradient handles")
    }

    /// A line across the photo at right angles to the gradient, following any crop and perspective.
    private func guide(at p: Point, opacity: Double, dash: [CGFloat] = []) -> some View {
        let size = model.photoSize, direction = (gradient.end - gradient.start) * size
        let length = max((direction.x * direction.x + direction.y * direction.y).squareRoot(), 1)
        let across = Point(-direction.y, direction.x) / length * max(size.x, size.y) * 0.6 / size
        return Path { path in
            path.move(to: model.viewPoint(p - across))
            path.addLine(to: model.viewPoint(p + across))
        }
        .stroke(.white.opacity(opacity), style: StrokeStyle(lineWidth: 1.25, dash: dash))
        .shadow(color: .black.opacity(0.6), radius: 1.5)
        .allowsHitTesting(false)
    }

    private func drag(_ apply: @escaping (inout LinearGradientMask, Point) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("canvas"))
            .onChanged { value in
                model.begin("Linear Gradient")
                model.updateComponent {
                    guard case .linear(var g) = $0 else { return }
                    apply(&g, model.photoPoint(atView: value.location))
                    $0 = .linear(g)
                }
            }
            .onEnded { _ in model.commit() }
    }

    private var move: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("canvas"))
            .onChanged { value in
                if origin == nil { origin = gradient }
                guard let origin else { return }
                model.begin("Linear Gradient")
                let delta = model.photoPoint(atView: value.location) - model.photoPoint(atView: value.startLocation)
                model.updateComponent { $0 = .linear(LinearGradientMask(start: origin.start + delta, end: origin.end + delta)) }
            }
            .onEnded { _ in
                origin = nil
                model.commit()
            }
    }
}

private struct RadialHandles: View {
    let model: EditorModel
    let gradient: RadialGradientMask

    var body: some View {
        ZStack {
            ellipse(1).stroke(.white.opacity(0.9), lineWidth: 1.25).shadow(color: .black.opacity(0.6), radius: 1.5).allowsHitTesting(false)
            ellipse(1 - gradient.feather).stroke(.white.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [4, 5])).allowsHitTesting(false)
            Handle(size: 10).position(model.viewPoint(gradient.center)).gesture(drag { g, p in g.center = p })
            // This handle sets both the width and the angle.
            Handle().position(rim(0)).gesture(drag { g, p in
                let d = pixels(p - g.center)
                g.radiusX = max(length(d) / long, 0.01)
                g.angle = atan2(d.y, d.x) * 180 / .pi
            })
            Handle(isFilled: false).position(rim(90)).gesture(drag { g, p in
                g.radiusY = max(length(pixels(p - g.center)) / long, 0.01)
            })
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Radial gradient handles")
    }

    private var long: Double { max(model.photoSize.x, model.photoSize.y) }
    private func pixels(_ p: Point) -> Point { p * model.photoSize }
    private func length(_ p: Point) -> Double { (p.x * p.x + p.y * p.y).squareRoot() }

    private func rim(_ degrees: Double, scale: Double = 1) -> CGPoint {
        let t = degrees * .pi / 180, a = gradient.angle * .pi / 180
        let x = cos(t) * gradient.radiusX * scale, y = sin(t) * gradient.radiusY * scale
        let turned = Point(x * cos(a) - y * sin(a), x * sin(a) + y * cos(a)) * long
        return model.viewPoint(gradient.center + turned / model.photoSize)
    }

    private func ellipse(_ scale: Double) -> Path {
        Path { path in
            path.addLines(stride(from: 0.0, to: 360, by: 6).map { rim($0, scale: scale) })
            path.closeSubpath()
        }
    }

    private func drag(_ apply: @escaping (inout RadialGradientMask, Point) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("canvas"))
            .onChanged { value in
                model.begin("Radial Gradient")
                model.updateComponent {
                    guard case .radial(var g) = $0 else { return }
                    apply(&g, model.photoPoint(atView: value.location))
                    $0 = .radial(g)
                }
            }
            .onEnded { _ in model.commit() }
    }
}

// MARK: - Healing

/// Marks earlier repairs. Tapping one selects it; a selected heal or clone shows where it reads from.
private struct HealMarkers: View {
    let model: EditorModel
    @State private var source: CGPoint?

    var body: some View {
        ForEach(model.recipe.heals) { heal in
            if let center = center(of: heal) {
                let isSelected = heal.id == model.selectedHealID
                if isSelected, let offset = heal.sourceOffset {
                    let from = source ?? model.viewPoint(center + offset)
                    Path { path in
                        path.move(to: from)
                        path.addLine(to: model.viewPoint(center))
                    }
                    .stroke(.white.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    .allowsHitTesting(false)
                    Handle(isFilled: false).position(from).gesture(
                        DragGesture(minimumDistance: 2, coordinateSpace: .named("canvas"))
                            .onChanged { source = $0.location }
                            .onEnded { value in
                                let offset = model.photoPoint(atView: value.location) - center
                                Task {
                                    await model.moveHealSource(heal.id, to: offset)
                                    source = nil
                                }
                            })
                        .accessibilityLabel("Copy source")
                }
                Button { model.selectedHealID = isSelected ? nil : heal.id } label: {
                    Circle().fill(isSelected ? Theme.accent : Color.white.opacity(0.85))
                        .frame(width: 9, height: 9)
                        .shadow(color: .black.opacity(0.7), radius: 2)
                        .frame(width: 30, height: 30)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .position(model.viewPoint(center))
                .accessibilityLabel("\(heal.mode.title) repair")
            }
        }
    }

    private func center(of heal: HealStroke) -> Point? {
        guard let r = heal.patchRect else { return nil }
        return Point(Double(r.x) + Double(r.width) / 2, Double(r.y) + Double(r.height) / 2) / model.photoSize
    }
}

// MARK: - Crop

private struct CropOverlay: View {
    let model: EditorModel
    @State private var start: CropBox?

    private enum Grip: CaseIterable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
        var x: Double { [.topLeft, .left, .bottomLeft].contains(self) ? 0 : [.top, .bottom].contains(self) ? 0.5 : 1 }
        var y: Double { [.topLeft, .top, .topRight].contains(self) ? 0 : [.left, .right].contains(self) ? 0.5 : 1 }
        var isCorner: Bool { x != 0.5 && y != 0.5 }
    }

    var body: some View {
        if let frame = model.cropFrame {
            let place = model.recipe.geometry.placement(of: model.crop, in: frame, source: model.photoSize)
            let a = CGPoint(model.viewport.toView(place.min)), b = CGPoint(model.viewport.toView(place.max))
            let rect = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
            ZStack {
                Path { path in
                    path.addRect(CGRect(x: -4000, y: -4000, width: 12000, height: 12000))
                    path.addRect(rect)
                }
                .fill(Theme.background.opacity(start == nil ? 0.78 : 0.5), style: FillStyle(eoFill: true))
                .allowsHitTesting(false)
                thirds(in: rect).stroke(.white.opacity(start == nil ? 0.22 : 0.55), lineWidth: 0.75).allowsHitTesting(false)
                Rectangle().stroke(.white.opacity(0.9), lineWidth: 1).frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY).allowsHitTesting(false)
                Rectangle().fill(Color.white.opacity(0.001)).frame(width: max(rect.width - 44, 1), height: max(rect.height - 44, 1))
                    .position(x: rect.midX, y: rect.midY)
                    // This covers the photo, so taps don't reach the canvas.
                    .onTapGesture { withAnimation(.snappy) { model.showsControls.toggle() } }
                    .gesture(move)
                    .accessibilityLabel("Crop area")
                ForEach(Grip.allCases, id: \.self) { grip in
                    grabber(grip)
                        .position(x: rect.minX + rect.width * grip.x, y: rect.minY + rect.height * grip.y)
                        .gesture(resize(grip))
                }
            }
        }
    }

    private func grabber(_ grip: Grip) -> some View {
        Group {
            if grip.isCorner {
                CornerMark().stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .square))
                    .frame(width: 18, height: 18)
                    .rotationEffect(.degrees(grip == .topLeft ? 0 : grip == .topRight ? 90 : grip == .bottomRight ? 180 : 270))
                    .offset(x: grip.x == 0 ? 8 : -8, y: grip.y == 0 ? 8 : -8)
            } else {
                Capsule().fill(.white).frame(width: grip.x == 0.5 ? 22 : 3, height: grip.x == 0.5 ? 3 : 22)
            }
        }
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
        .accessibilityHidden(true)
    }

    private struct CornerMark: Shape {
        func path(in r: CGRect) -> Path {
            Path { p in
                p.move(to: CGPoint(x: r.minX, y: r.maxY))
                p.addLine(to: CGPoint(x: r.minX, y: r.minY))
                p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            }
        }
    }

    private func thirds(in r: CGRect) -> Path {
        Path { p in
            for i in 1...2 {
                let t = CGFloat(i) / 3
                p.move(to: CGPoint(x: r.minX + r.width * t, y: r.minY))
                p.addLine(to: CGPoint(x: r.minX + r.width * t, y: r.maxY))
                p.move(to: CGPoint(x: r.minX, y: r.minY + r.height * t))
                p.addLine(to: CGPoint(x: r.maxX, y: r.minY + r.height * t))
            }
        }
    }

    private func resize(_ grip: Grip) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas"))
            .onChanged { value in
                if start == nil {
                    start = model.crop
                    model.begin("Crop")
                }
                guard let start else { return }
                let dx = Double(value.translation.width) / model.viewport.scale, dy = Double(value.translation.height) / model.viewport.scale
                let g = model.recipe.geometry, size = model.photoSize
                let pixels = start.size * g.orientedSize(size)
                let box = g.resized(start, left: grip.x == 0 ? dx : 0, top: grip.y == 0 ? dy : 0,
                                    right: grip.x == 1 ? dx : 0, bottom: grip.y == 1 ? dy : 0,
                                    ratio: g.aspect == .free ? nil : pixels.x / pixels.y, source: size)
                model.update { $0.geometry.crop = box }
            }
            .onEnded { _ in finish() }
    }

    private var move: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas"))
            .onChanged { value in
                if start == nil {
                    start = model.crop
                    model.begin("Crop")
                }
                guard let start else { return }
                let delta = Point(value.translation) / model.viewport.scale
                model.update { $0.geometry.crop = $0.geometry.moved(start, by: delta, source: model.photoSize) }
            }
            .onEnded { _ in finish() }
    }

    private func finish() {
        start = nil
        model.commit()
        model.refreshCropFrame()
    }
}

// MARK: - Text

private struct TextHandles: View {
    @Bindable var model: EditorModel
    @State private var origin: Point?

    var body: some View {
        ForEach(model.recipe.markup.texts) { item in
            let isSelected = item.id == model.selectedTextID
            let height = item.size * max(model.viewport.size.x, model.viewport.size.y)
            Text(item.text)
                .font(.system(size: max(height * 1.4, 1), weight: item.isBold ? .bold : .regular, design: item.isSerif ? .serif : .default))
                .fixedSize()
                .opacity(0.001)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(isSelected ? 0.85 : 0), style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
                .contentShape(Rectangle())
                .position(CGPoint(model.viewport.toView(item.position)))
                .onTapGesture {
                    model.selectedTextID = item.id
                    withAnimation(.snappy) { model.showsControls = true }
                }
                .gesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .named("canvas"))
                        .onChanged { value in
                            if origin == nil {
                                origin = item.position
                                model.selectedTextID = item.id
                                model.begin("Move Text")
                            }
                            let moved = origin! + Point(value.translation) / model.viewport.size
                            model.updateText(item.id) { $0.position = Point(min(max(moved.x, 0), 1), min(max(moved.y, 0), 1)) }
                        }
                        .onEnded { _ in
                            origin = nil
                            model.commit()
                        })
                .accessibilityLabel("Text: \(item.text)")
        }
    }
}
