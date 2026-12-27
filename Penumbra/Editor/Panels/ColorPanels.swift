import SwiftUI

// MARK: - Curve

struct CurvePanel: View {
    let model: EditorModel
    @State private var channel = CurveChannel.luma
    @State private var active: Int?
    @Environment(\.isCompactEditor) private var isCompact

    /// What the step is called.
    private var step: String { channel == .luma ? "Curve" : "\(channel.title) Curve" }

    var body: some View {
        let curve = model.adjustments.curves[channel]
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                ForEach(CurveChannel.allCases, id: \.self) { c in
                    Button { channel = c } label: {
                        Circle().fill(color(c)).frame(width: 14, height: 14)
                            .padding(5)
                            .overlay(Circle().stroke(c == channel ? Theme.text : .clear, lineWidth: 1.5))
                            .overlay(alignment: .bottom) {
                                if !model.adjustments.curves[c].isIdentity { Circle().fill(Theme.accent).frame(width: 4, height: 4).offset(y: 7) }
                            }
                            .frame(width: 32, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(QuietButtonStyle())
                    .accessibilityLabel("\(c.title) curve")
                    .accessibilityAddTraits(c == channel ? .isSelected : [])
                }
                Spacer()
                if !curve.isIdentity {
                    Button("Reset") { model.editAdjustments("Reset \(step)") { $0.curves[channel] = .identity } }
                        .font(Theme.small).foregroundStyle(Theme.dim).buttonStyle(QuietButtonStyle())
                }
            }
            GeometryReader { geo in editor(curve, size: geo.size) }
                .aspectRatio(isCompact ? 2 : 1, contentMode: .fit)
        }
    }

    private func color(_ c: CurveChannel) -> Color {
        switch c {
        case .luma: return .white
        case .red: return Color(red: 0.93, green: 0.36, blue: 0.34)
        case .green: return Color(red: 0.42, green: 0.8, blue: 0.45)
        case .blue: return Color(red: 0.4, green: 0.6, blue: 0.98)
        }
    }

    private func editor(_ curve: ToneCurve, size: CGSize) -> some View {
        func place(_ p: Point) -> CGPoint { CGPoint(x: p.x * size.width, y: (1 - p.y) * size.height) }
        let table = curve.table(96)
        return ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.35))
            if let histogram = model.histogram { HistogramShape(bins: histogram.luma).fill(Color.white.opacity(0.09)) }
            Path { p in
                for i in 1...3 {
                    let t = CGFloat(i) / 4
                    p.move(to: CGPoint(x: size.width * t, y: 0)); p.addLine(to: CGPoint(x: size.width * t, y: size.height))
                    p.move(to: CGPoint(x: 0, y: size.height * t)); p.addLine(to: CGPoint(x: size.width, y: size.height * t))
                }
                p.move(to: CGPoint(x: 0, y: size.height)); p.addLine(to: CGPoint(x: size.width, y: 0))
            }
            .stroke(Theme.line, lineWidth: 1)
            Path { p in
                p.addLines(table.enumerated().map { place(Point(Double($0.offset) / 95, $0.element)) })
            }
            .stroke(color(channel), lineWidth: 1.75)
            ForEach(curve.points.indices, id: \.self) { i in
                Circle().fill(i == active ? Theme.accent : Color.white)
                    .frame(width: i == active ? 14 : 9, height: i == active ? 14 : 9)
                    .position(place(curve.points[i]))
            }
        }
        .contentShape(Rectangle())
        .gesture(drag(size))
        .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { tap in
            if let i = nearest(to: tap.location, size: size) { model.editAdjustments(step) { $0.curves[channel].remove(i) } }
        })
        .accessibilityElement()
        .accessibilityLabel("\(channel.title) tone curve")
        .accessibilityHint("Drag to add or move points. Double-tap a point to remove it.")
    }

    private func drag(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                func unit(_ p: CGPoint) -> Point { Point(Double(p.x / size.width), 1 - Double(p.y / size.height)) }
                if active == nil {
                    model.begin(step)
                    active = nearest(to: value.startLocation, size: size)
                    if active == nil {
                        // Start on the curve itself, so adding a point changes nothing until it moves.
                        var inserted: Int?
                        model.updateAdjustments {
                            let x = unit(value.startLocation).x
                            inserted = $0.curves[channel].insert(Point(x, $0.curves[channel].value(at: x)))
                        }
                        active = inserted
                    }
                }
                guard let active else { return }
                model.updateAdjustments { $0.curves[channel].move(active, to: unit(value.location)) }
            }
            .onEnded { _ in
                active = nil
                model.commit()
            }
    }

    private func nearest(to p: CGPoint, size: CGSize) -> Int? {
        let points = model.adjustments.curves[channel].points
        let distances = points.map { hypot($0.x * size.width - p.x, (1 - $0.y) * size.height - p.y) }
        guard let best = distances.indices.min(by: { distances[$0] < distances[$1] }), distances[best] < 28 else { return nil }
        return best
    }
}

// MARK: - Colour mixer

struct MixerPanel: View {
    let model: EditorModel
    @State private var band = HueBand.red

    var body: some View {
        let mixer = model.adjustments.mixer, isMono = model.adjustments.isMonochrome, h = band.hueAngle
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                ForEach(HueBand.allCases, id: \.self) { b in
                    Button { withAnimation(.snappy) { band = b } } label: {
                        Circle().fill(swatch(b.hueAngle))
                            .frame(width: b == band ? 24 : 18, height: b == band ? 24 : 18)
                            .overlay(Circle().stroke(Color.white.opacity(b == band ? 0.95 : 0), lineWidth: 2))
                            .overlay(alignment: .bottom) {
                                if mixer[b] != BandShift() { Circle().fill(Theme.accent).frame(width: 4, height: 4).offset(y: 8) }
                            }
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(QuietButtonStyle())
                    .accessibilityLabel(b.title)
                    .accessibilityAddTraits(b == band ? .isSelected : [])
                }
            }
            if !isMono {
                row("Hue", \.hue, ramp([swatch(h - 30), swatch(h), swatch(h + 30)]))
                row("Saturation", \.saturation, ramp([Color(white: 0.5), swatch(h)]))
            }
            row("Luminance", \.luminance, ramp([swatch(h, l: 0.35), swatch(h, l: 0.68), swatch(h, l: 0.92)]))
            Chip(title: "Black & White", symbol: "circle.lefthalf.filled", isOn: isMono) {
                model.editAdjustments("Black & White") { $0.isMonochrome.toggle() }
            }
        }
    }

    private func swatch(_ hue: Double, l: Double = 0.7) -> Color { Color(PerceptualColor.srgb(lightness: l, chroma: 0.15, hue: hue)) }

    private func row(_ title: String, _ path: WritableKeyPath<BandShift, Double>, _ tint: LinearGradient) -> some View {
        EditRow(model: model, title: title, step: "\(band.title) \(title)", value: model.adjustments.mixer[band][keyPath: path],
                range: -100...100, tint: tint) { v in
            model.updateAdjustments { $0.mixer[band][keyPath: path] = v }
        }
    }
}

// MARK: - Grading

struct GradingPanel: View {
    let model: EditorModel
    @State private var zone = GradeZone.shadows
    @Environment(\.isCompactEditor) private var isCompact

    var body: some View {
        let grading = model.adjustments.grading
        VStack(spacing: 8) {
            TextTabs(items: GradeZone.allCases, title: \.title, isMarked: { !grading[$0].isNeutral }, selection: $zone)
                .padding(.horizontal, -20)
            if isCompact {
                HStack(spacing: 20) {
                    wheel.frame(width: 132, height: 132)
                    rows(grading)
                }
            } else {
                wheel.frame(maxWidth: 190).padding(.vertical, 6)
                rows(grading)
            }
        }
    }

    private var wheel: some View {
        GradeWheelView(wheel: model.adjustments.grading[zone], label: "\(zone.title) color",
                       onBegan: { model.begin("\(zone.title) Color") }, onChange: { hue, saturation in
                           model.updateAdjustments {
                               $0.grading[zone].hue = hue
                               $0.grading[zone].saturation = saturation
                           }
                       }, onEnded: { model.commit() })
    }

    @ViewBuilder private func rows(_ grading: ColorGrading) -> some View {
        VStack(spacing: 6) {
            EditRow(model: model, title: "Luminance", step: "\(zone.title) Luminance", value: grading[zone].luminance, range: -100...100) { v in
                model.updateAdjustments { $0.grading[zone].luminance = v }
            }
            if !grading.isNeutral {
                EditRow(model: model, title: "Blending", step: "Grading Blending", value: grading.blending, neutral: 50) { v in
                    model.updateAdjustments { $0.grading.blending = v }
                }
                EditRow(model: model, title: "Balance", step: "Grading Balance", value: grading.balance, range: -100...100) { v in
                    model.updateAdjustments { $0.grading.balance = v }
                }
            }
        }
    }
}

private struct GradeWheelView: View {
    let wheel: GradeWheel
    let label: String
    let onBegan: () -> Void
    let onChange: (_ hue: Double, _ saturation: Double) -> Void
    let onEnded: () -> Void
    @State private var isDragging = false

    var body: some View {
        GeometryReader { geo in
            let radius = min(geo.size.width, geo.size.height) / 2
            let angle = wheel.hue * .pi / 180, reach = wheel.saturation / 100 * radius
            ZStack {
                Circle().fill(AngularGradient(colors: stride(from: 0.0, through: 360, by: 15).map {
                    Color(PerceptualColor.srgb(lightness: 0.7, chroma: 0.14, hue: $0))
                }, center: .center))
                Circle().fill(RadialGradient(colors: [Color(white: 0.3), Color(white: 0.3).opacity(0)], center: .center, startRadius: 0, endRadius: radius))
                Circle().fill(Color(PerceptualColor.srgb(lightness: 0.7, chroma: 0.14 * wheel.saturation / 100, hue: wheel.hue)))
                    .overlay(Circle().stroke(Color.white, lineWidth: 2))
                    .frame(width: isDragging ? 26 : 20, height: isDragging ? 26 : 20)
                    .shadow(color: .black.opacity(0.5), radius: 3)
                    .offset(x: cos(angle) * reach, y: sin(angle) * reach)
            }
            .frame(width: radius * 2, height: radius * 2)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if !isDragging {
                        isDragging = true
                        onBegan()
                    }
                    let dx = value.location.x - radius, dy = value.location.y - radius
                    let turn = atan2(dy, dx) * 180 / .pi
                    let saturation = min(hypot(dx, dy) / radius * 100, 100)
                    // A dead spot in the middle makes "no tint" easy to land on.
                    onChange(turn < 0 ? turn + 360 : turn, saturation < 4 ? 0 : saturation)
                }
                .onEnded { _ in
                    isDragging = false
                    onEnded()
                })
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue("Hue \(Int(wheel.hue)), amount \(Int(wheel.saturation))")
    }
}

// MARK: - Lens blur

struct BlurPanel: View {
    let model: EditorModel

    var body: some View {
        let blur = model.recipe.blur
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { blur.isEnabled }, set: { isOn in Task { await model.setLensBlur(isOn) } })) {
                Text("Blur by distance").font(Theme.label).foregroundStyle(Theme.dim)
            }
            .tint(Theme.accent)
            if blur.isEnabled {
                EditRow(model: model, title: "Amount", step: "Blur Amount", value: blur.amount, neutral: 50) { v in model.update { $0.blur.amount = v } }
                EditRow(model: model, title: "Focus", step: "Blur Focus", value: blur.focus, range: 0...1, neutral: 0.8,
                        format: { $0 > 0.66 ? "Near" : $0 > 0.33 ? "Middle" : "Far" }) { v in model.update { $0.blur.focus = v } }
                EditRow(model: model, title: "Sharp Range", step: "Blur Range", value: blur.range, range: 0...1, neutral: 0.2) { v in
                    model.update { $0.blur.range = v }
                }
            }
        }
    }
}

// MARK: - Histogram

struct HistogramShape: Shape {
    let bins: [Double]

    func path(in rect: CGRect) -> Path {
        // The ends often hold spikes that would flatten everything else.
        let peak = max(bins.dropFirst(2).dropLast(2).max() ?? 1, 1e-6)
        return Path { p in
            p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            for (i, value) in bins.enumerated() {
                p.addLine(to: CGPoint(x: rect.minX + rect.width * CGFloat(i) / CGFloat(max(bins.count - 1, 1)),
                                      y: rect.maxY - rect.height * CGFloat(min(value / peak, 1).squareRoot())))
            }
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            p.closeSubpath()
        }
    }
}

/// Tapping it marks clipped highlights and shadows on the photo.
struct HistogramView: View {
    @Bindable var model: EditorModel

    var body: some View {
        Button { model.showsClipping.toggle() } label: {
            ZStack(alignment: .topTrailing) {
                if let h = model.histogram {
                    ZStack {
                        HistogramShape(bins: h.red).fill(Color(red: 0.9, green: 0.25, blue: 0.25)).blendMode(.screen)
                        HistogramShape(bins: h.green).fill(Color(red: 0.25, green: 0.8, blue: 0.35)).blendMode(.screen)
                        HistogramShape(bins: h.blue).fill(Color(red: 0.25, green: 0.45, blue: 0.95)).blendMode(.screen)
                    }
                    .compositingGroup()
                    .opacity(0.75)
                }
                if model.showsClipping {
                    Text("Clipping").font(Theme.small).foregroundStyle(Theme.accent).padding(6)
                }
            }
            .frame(height: 64)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Histogram")
        .accessibilityHint("Shows clipped highlights and shadows")
        .accessibilityAddTraits(model.showsClipping ? .isSelected : [])
    }
}
