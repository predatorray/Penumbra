import SwiftUI
import UIKit

/// Horizontal drags only, so a slider inside a scrolling panel never fights the scroll.
struct HorizontalDrag: UIViewRepresentable {
    var onBegan: () -> Void
    /// Distance since the drag began: x in points, y in points.
    var onChanged: (CGSize) -> Void
    var onEnded: () -> Void
    var onDoubleTap: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.panned(_:)))
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        tap.numberOfTapsRequired = 2
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.parent = self }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: HorizontalDrag
        init(_ parent: HorizontalDrag) { self.parent = parent }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y)
        }

        @objc func panned(_ pan: UIPanGestureRecognizer) {
            switch pan.state {
            case .began: parent.onBegan()
            case .changed:
                let t = pan.translation(in: pan.view)
                parent.onChanged(CGSize(width: t.x, height: t.y))
            case .ended, .cancelled, .failed: parent.onEnded()
            default: break
            }
        }

        @objc func tapped() { parent.onDoubleTap() }
    }
}

/// Label, value and a hairline track that fills from neutral. Used wherever there is room for rows.
/// Drag anywhere along the row; the value moves relative to where it was. Double-tap resets.
struct RowSlider: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    var neutral = 0.0
    var format: (Double) -> String = { "\(Int($0.rounded()))" }
    var tint: LinearGradient?
    let onBegan: () -> Void
    let onChange: (Double) -> Void
    let onEnded: () -> Void

    @State private var start = 0.0
    @State private var isDragging = false

    private var span: Double { range.upperBound - range.lowerBound }
    private func fraction(_ v: Double) -> Double { (v - range.lowerBound) / span }

    var body: some View {
        VStack(spacing: 7) {
            HStack {
                Text(title).foregroundStyle(isDragging ? Theme.text : Theme.dim)
                Spacer()
                Text(format(value)).font(Theme.value).foregroundStyle(value == neutral ? Theme.faint : Theme.text)
            }
            .font(Theme.label)
            GeometryReader { geo in
                let width = geo.size.width, x = fraction(value) * width, origin = fraction(neutral) * width
                ZStack(alignment: .leading) {
                    if let tint {
                        Capsule().fill(tint).frame(height: 3)
                    } else {
                        Capsule().fill(Color.white.opacity(0.13)).frame(height: 2)
                        Capsule().fill(Theme.accent).frame(width: abs(x - origin), height: 2).offset(x: min(x, origin))
                    }
                    if neutral > range.lowerBound {
                        Rectangle().fill(Color.white.opacity(0.28)).frame(width: 1, height: 7).offset(x: origin - 0.5)
                    }
                    Circle().fill(Color.white)
                        .frame(width: isDragging ? 17 : 13, height: isDragging ? 17 : 13)
                        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                        .offset(x: x - (isDragging ? 8.5 : 6.5))
                }
                .frame(height: 18)
                .frame(maxHeight: .infinity)
            }
            .frame(height: 18)
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .overlay {
            GeometryReader { geo in
                HorizontalDrag(onBegan: {
                    start = value
                    isDragging = true
                    onBegan()
                }, onChanged: { move in
                    // Sliding away from the row gives finer control, like scrubbing audio.
                    let fine = abs(move.height) > 70 ? 0.25 : 1
                    let next = start + Double(move.width / max(geo.size.width, 1)) * span * fine
                    onChange(snapped(next))
                }, onEnded: {
                    isDragging = false
                    onEnded()
                }, onDoubleTap: {
                    onBegan()
                    onChange(neutral)
                    onEnded()
                })
            }
        }
        .sensoryFeedback(.selection, trigger: isDragging && value == neutral)
        .animation(.snappy(duration: 0.18), value: isDragging)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(format(value))
        .accessibilityAdjustableAction { direction in
            let step = span / 40
            onBegan()
            onChange(min(max(value + (direction == .increment ? step : -step), range.lowerBound), range.upperBound))
            onEnded()
        }
    }

    /// A small detent at neutral, so "off" is easy to find without looking.
    private func snapped(_ v: Double) -> Double {
        let clamped = min(max(v, range.lowerBound), range.upperBound)
        return abs(clamped - neutral) < span * 0.008 ? neutral : clamped
    }
}

/// A ruler that slides under a fixed mark. One control at a time, sized for a thumb.
struct RulerDial: View {
    let value: Double
    let range: ClosedRange<Double>
    var neutral = 0.0
    let format: (Double) -> String
    let label: String
    let onBegan: () -> Void
    let onChange: (Double) -> Void
    let onEnded: () -> Void

    @State private var start = 0.0
    private let spacing: CGFloat = 9
    private let steps = 80.0

    private var span: Double { range.upperBound - range.lowerBound }
    private var step: Double { span / steps }

    var body: some View {
        VStack(spacing: 6) {
            Text(format(value))
                .font(.system(.title3, design: .rounded).weight(.medium).monospacedDigit())
                .foregroundStyle(value == neutral ? Theme.dim : Theme.accent)
                .contentTransition(.numericText(value: value))
            Canvas { context, size in
                let center = size.width / 2
                for i in 0...Int(steps) {
                    let tick = range.lowerBound + Double(i) * step
                    let x = center + CGFloat((tick - value) / step) * spacing
                    guard x > -2, x < size.width + 2 else { continue }
                    let isMajor = i % 10 == 0, isNeutral = abs(tick - neutral) < step / 2
                    let height: CGFloat = isNeutral ? 18 : isMajor ? 14 : 8
                    let fade = 1 - min(abs(x - center) / center, 1)
                    let between = (tick - neutral) * (tick - value) <= 0 && value != neutral
                    let color = between ? Theme.accent : Color.white.opacity(isMajor || isNeutral ? 0.7 : 0.35)
                    context.opacity = 0.15 + 0.85 * fade
                    context.fill(Path(CGRect(x: x - 0.75, y: (size.height - height) / 2, width: 1.5, height: height)), with: .color(color))
                }
                context.opacity = 1
                context.fill(Path(roundedRect: CGRect(x: center - 1.25, y: 0, width: 2.5, height: size.height), cornerRadius: 1.25),
                             with: .color(.white))
            }
            .frame(height: 28)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .overlay {
            HorizontalDrag(onBegan: {
                start = value
                onBegan()
            }, onChanged: { move in
                let next = start - Double(move.width / spacing) * step
                let clamped = min(max(next, range.lowerBound), range.upperBound)
                onChange(abs(clamped - neutral) < step * 0.6 ? neutral : clamped)
            }, onEnded: onEnded, onDoubleTap: {
                onBegan()
                onChange(neutral)
                onEnded()
            })
        }
        .sensoryFeedback(.selection, trigger: Int(((value - range.lowerBound) / step).rounded()))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(format(value))
        .accessibilityAdjustableAction { direction in
            onBegan()
            onChange(min(max(value + (direction == .increment ? 2 : -2) * step, range.lowerBound), range.upperBound))
            onEnded()
        }
    }
}
