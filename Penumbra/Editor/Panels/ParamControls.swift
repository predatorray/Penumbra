import SwiftUI

private struct CompactEditorKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// True in the phone layout, where panels sit in a shallow tray under the photo.
    var isCompactEditor: Bool {
        get { self[CompactEditorKey.self] }
        set { self[CompactEditorKey.self] = newValue }
    }
}

/// A row slider wired to the undo history: one drag is one step.
struct EditRow: View {
    let model: EditorModel
    let title: String
    let value: Double
    var range = 0.0...100.0
    var neutral = 0.0
    var format: ((Double) -> String)?
    var tint: LinearGradient?
    let change: (Double) -> Void

    var body: some View {
        RowSlider(title: title, value: value, range: range, neutral: neutral, format: format ?? text, tint: tint,
                  onBegan: { model.begin(title) }, onChange: change, onEnded: { model.commit() })
    }

    private func text(_ v: Double) -> String {
        let shown = range.upperBound <= 2 ? Int((v * 100).rounded()) : Int(v.rounded())
        return range.lowerBound < neutral && shown > 0 ? "+\(shown)" : "\(shown)"
    }
}

/// One adjustment as a row.
struct ParamRow: View {
    let model: EditorModel
    let param: Param

    var body: some View {
        let spec = param.spec
        RowSlider(title: spec.title, value: model.adjustments[param], range: spec.range, neutral: spec.neutral,
                  format: param.format, tint: tint,
                  onBegan: { model.begin(spec.title) }, onChange: { model.set(param, to: $0) },
                  onEnded: { model.finishedAdjusting(param) })
    }

    private var tint: LinearGradient? {
        switch param {
        case .temperature: return ramp([Color(red: 0.32, green: 0.55, blue: 0.92), Color(white: 0.55), Color(red: 0.95, green: 0.72, blue: 0.3)])
        case .tint: return ramp([Color(red: 0.36, green: 0.75, blue: 0.42), Color(white: 0.55), Color(red: 0.86, green: 0.42, blue: 0.8)])
        default: return nil
        }
    }
}

func ramp(_ colors: [Color]) -> LinearGradient { LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing) }

/// Everything in one panel, as rows. Further controls stay behind "More" until wanted.
struct PanelRows: View {
    let model: EditorModel
    let panel: Panel
    var inMask = false
    @State private var isExpanded = false

    var body: some View {
        let disclosure = model.settings.disclosure, a = model.adjustments
        VStack(alignment: .leading, spacing: 6) {
            switch panel {
            case .curve: CurvePanel(model: model)
            case .mixer: MixerPanel(model: model)
            case .grading: GradingPanel(model: model)
            case .blur: BlurPanel(model: model)
            case .light, .color, .effects, .detail, .optics:
                ForEach(disclosure.params(for: panel, in: a, expanded: isExpanded, inMask: inMask), id: \.self) { param in
                    ParamRow(model: model, param: param).transition(.opacity)
                }
                if isExpanded || disclosure.hasMore(panel, in: a, inMask: inMask) {
                    MoreButton(isExpanded: $isExpanded)
                }
            }
        }
    }
}

struct MoreButton: View {
    @Binding var isExpanded: Bool
    var title = "More"

    var body: some View {
        Button { withAnimation(.snappy) { isExpanded.toggle() } } label: {
            HStack(spacing: 5) {
                Text(isExpanded ? "Less" : title)
                Image(systemName: "chevron.down").rotationEffect(.degrees(isExpanded ? 180 : 0)).imageScale(.small)
            }
            .font(Theme.small)
            .foregroundStyle(Theme.faint)
            .frame(minHeight: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(QuietButtonStyle())
    }
}

// MARK: - Phone

/// One slider at a time: pick a group, pick a control, turn the dial. The photo itself also
/// works as the slider for whatever is picked here.
struct PhoneAdjust: View {
    @Bindable var model: EditorModel
    var inMask = false
    @State private var showsAllPanels = false
    @State private var expanded: Set<Panel> = []

    private var disclosure: Disclosure { model.settings.disclosure }
    private var panels: [Panel] {
        inMask ? disclosure.maskPanels(in: model.adjustments) : disclosure.panels(in: model.recipe, expanded: showsAllPanels)
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                TextTabs(items: panels, title: \.title, isMarked: { inMask ? $0.isModified(model.adjustments) : $0.isModified(in: model.recipe) },
                         selection: Binding(get: { model.panel }, set: select))
                if !inMask, showsAllPanels || disclosure.panels(in: model.recipe, expanded: true).count > panels.count {
                    IconButton(symbol: showsAllPanels ? "chevron.left" : "ellipsis", label: showsAllPanels ? "Fewer tools" : "More tools", size: 14) {
                        withAnimation(.snappy) { showsAllPanels.toggle() }
                    }
                }
            }
            if model.panel.params.isEmpty {
                PanelRows(model: model, panel: model.panel, inMask: inMask).padding(.horizontal, 20).padding(.bottom, 8)
            } else {
                strip
                RulerDial(value: model.adjustments[model.param], range: model.param.spec.range, neutral: model.param.spec.neutral,
                          format: model.param.format, label: model.param.spec.title,
                          onBegan: { model.begin(model.param.spec.title) }, onChange: { model.set(model.param, to: $0) },
                          onEnded: { model.finishedAdjusting(model.param) })
                    .padding(.bottom, 6)
            }
        }
        .onAppear { settle(on: model.panel) }
        .onChange(of: panels) { settle(on: model.panel) }
    }

    private func select(_ panel: Panel) {
        if panel.tier > .essential { model.settings.recordUse(of: panel) }
        withAnimation(.snappy) { settle(on: panel) }
    }

    /// Makes sure the panel and the control in focus are ones that can be seen here.
    private func settle(on wanted: Panel) {
        let panel = panels.contains(wanted) ? wanted : .light
        if model.panel != panel { model.panel = panel }
        let shown = disclosure.params(for: panel, in: model.adjustments, expanded: expanded.contains(panel), inMask: inMask)
        if !shown.contains(model.param), let first = shown.first { model.param = first }
    }

    private var strip: some View {
        let panel = model.panel, isOpen = expanded.contains(panel)
        let params = disclosure.params(for: panel, in: model.adjustments, expanded: isOpen, inMask: inMask)
        return VStack(spacing: 6) {
            Text(model.param.spec.title).font(Theme.small).foregroundStyle(Theme.dim)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        if panel == .light && !inMask {
                            RoundButton(symbol: "wand.and.stars", label: "Auto") { Task { await model.autoEnhance() } }
                        }
                        if panel == .color && !inMask {
                            RoundButton(symbol: "eyedropper", label: "Pick a neutral grey") { model.beginPick(.pickWhite) }
                        }
                        ForEach(params, id: \.self) { param in
                            ParamDot(param: param, value: model.adjustments[param], isSelected: param == model.param) {
                                withAnimation(.snappy) { model.param = param }
                            }
                            .id(param)
                        }
                        if isOpen || disclosure.hasMore(panel, in: model.adjustments, inMask: inMask) {
                            RoundButton(symbol: isOpen ? "minus" : "plus", label: isOpen ? "Fewer controls" : "More controls") {
                                withAnimation(.snappy) { if isOpen { expanded.remove(panel) } else { expanded.insert(panel) } }
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .onChange(of: model.param) { _, new in withAnimation(.snappy) { proxy.scrollTo(new, anchor: .center) } }
            }
        }
    }
}

private struct RoundButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.dim)
                .frame(width: 46, height: 46)
                .background(Theme.panel, in: Circle())
        }
        .buttonStyle(QuietButtonStyle())
        .accessibilityLabel(label)
    }
}

/// A control as a dial face: the ring shows how far it has been turned.
private struct ParamDot: View {
    let param: Param
    let value: Double
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let spec = param.spec
        let reach = value >= spec.neutral ? spec.range.upperBound - spec.neutral : spec.neutral - spec.range.lowerBound
        let turn = reach > 0 ? (value - spec.neutral) / reach : 0
        Button(action: action) {
            Image(systemName: spec.symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(isSelected ? Theme.text : Theme.dim)
                .frame(width: 46, height: 46)
                .background(isSelected ? Theme.raised : .clear, in: Circle())
                .overlay {
                    Circle().stroke(Color.white.opacity(isSelected ? 0.22 : 0.12), lineWidth: 1.5)
                    Circle().trim(from: 0, to: abs(turn))
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .scaleEffect(x: turn < 0 ? -1 : 1)
                }
                .contentShape(Circle())
        }
        .buttonStyle(QuietButtonStyle())
        .accessibilityLabel(spec.title)
        .accessibilityValue(param.format(value))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
