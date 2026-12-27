import SwiftUI

/// Greys here have no tint at all. Coloured chrome changes how the eye judges the photo beside it,
/// so the one accent is saved for the thing being changed.
enum Theme {
    static let background = Color(white: 0.045)
    static let panel = Color(white: 0.078)
    static let raised = Color(white: 0.135)
    static let line = Color.white.opacity(0.075)
    static let text = Color.white.opacity(0.92)
    static let dim = Color.white.opacity(0.58)
    static let faint = Color.white.opacity(0.32)
    /// The warm rim where light meets shadow.
    static let accent = Color(red: 0.98, green: 0.76, blue: 0.47)
    static let danger = Color(red: 0.95, green: 0.42, blue: 0.36)

    static let label = Font.footnote.weight(.medium)
    static let value = Font.footnote.monospacedDigit()
    static let small = Font.caption2.weight(.medium)
    static let heading = Font.subheadline.weight(.semibold)
    /// For titles in the library, to go with the name on the Home tab. The editor doesn't use it.
    static func serif(_ style: Font.TextStyle) -> Font { .system(style, design: .serif) }
}

extension Color {
    init(_ rgb: SIMD3<Double>) { self.init(.sRGB, red: rgb.x, green: rgb.y, blue: rgb.z, opacity: 1) }
}

extension CGPoint {
    init(_ p: Point) { self.init(x: p.x, y: p.y) }
}

extension SIMD2 where Scalar == Double {
    init(_ p: CGPoint) { self.init(Double(p.x), Double(p.y)) }
    init(_ s: CGSize) { self.init(Double(s.width), Double(s.height)) }
}

/// Icon-only button with a full-size touch target.
struct IconButton: View {
    let symbol: String
    let label: String
    var isOn = false
    var size: CGFloat = 17
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(isOn ? Theme.accent : Theme.text)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(QuietButtonStyle())
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .help(label)
        .hoverEffect(.highlight)
    }
}

/// Dims while pressed or disabled. No other decoration.
struct QuietButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(!isEnabled ? 0.28 : configuration.isPressed ? 0.5 : 1)
    }
}

/// A short text choice.
struct Chip: View {
    let title: String
    var symbol: String?
    var isOn = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.system(size: 13, weight: .medium)) }
                Text(title).font(Theme.label).lineLimit(1)
            }
            .foregroundStyle(isOn ? Color.black : Theme.text)
            .padding(.horizontal, 13)
            .frame(minHeight: 34)
            .background(isOn ? Theme.accent : Theme.raised, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(QuietButtonStyle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Text tabs with no box around them.
struct TextTabs<Item: Hashable>: View {
    let items: [Item]
    let title: (Item) -> String
    var isMarked: (Item) -> Bool = { _ in false }
    @Binding var selection: Item

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 22) {
                    ForEach(items, id: \.self) { item in
                        Button { selection = item } label: {
                            HStack(spacing: 5) {
                                Text(title(item)).font(Theme.label)
                                if isMarked(item) { Circle().fill(Theme.accent).frame(width: 4, height: 4) }
                            }
                            .foregroundStyle(item == selection ? Theme.text : Theme.faint)
                            .frame(minHeight: 36)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(QuietButtonStyle())
                        .accessibilityAddTraits(item == selection ? .isSelected : [])
                        .id(item)
                    }
                }
                .padding(.horizontal, 20)
            }
            .onChange(of: selection, initial: true) { _, new in withAnimation(.snappy) { proxy.scrollTo(new, anchor: .center) } }
        }
    }
}
