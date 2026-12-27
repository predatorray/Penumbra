import SwiftUI

/// iPad and Mac: tools on the edge, an inspector that opens section by section, and a canvas that
/// takes whatever is left.
struct PadEditor: View {
    @Bindable var model: EditorModel
    @Binding var sheet: EditorSheet?
    /// The list of steps fits next to the photo. Otherwise it goes underneath.
    let isRoomy: Bool
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            topBar
            HStack(spacing: 0) {
                if model.showsSteps, isRoomy {
                    StepList(model: model)
                        .frame(width: 232)
                        .background(Theme.panel)
                        .transition(.move(edge: .leading))
                }
                VStack(spacing: 0) {
                    CanvasStage(model: model)
                    if model.showsSteps, !isRoomy { StepStrip(model: model).transition(.opacity) }
                }
                if model.tool != nil {
                    PadInspector(model: model)
                        .frame(width: 304)
                        .background(Theme.panel)
                        // Slides under the rail when hidden.
                        .frame(width: model.showsControls ? 304 : 0, alignment: .leading)
                        .putAway(!model.showsControls)
                        .transition(.move(edge: .trailing))
                }
                rail
            }
            .disabled(!model.isReady)
        }
        .background(EditorShortcuts(model: model, sheet: $sheet, close: close))
    }

    private var topBar: some View {
        HStack(spacing: 2) {
            IconButton(symbol: "chevron.left", label: "Library", action: close)
            Text(model.project.name).font(Theme.label).foregroundStyle(Theme.dim).lineLimit(1).padding(.leading, 4)
            Spacer()
            Group {
                IconButton(symbol: "arrow.uturn.backward", label: model.undoLabel.map { "Undo \($0)" } ?? "Undo") { model.undo() }
                    .disabled(!model.history.canUndo)
                IconButton(symbol: "arrow.uturn.forward", label: model.redoLabel.map { "Redo \($0)" } ?? "Redo") { model.redo() }
                    .disabled(!model.history.canRedo)
                HistoryButton(model: model)
                CompareButton(model: model)
                EditorMenu(model: model, sheet: $sheet)
                Button { sheet = .export } label: {
                    Text("Export").font(Theme.heading).foregroundStyle(Theme.accent).frame(minWidth: 60, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(QuietButtonStyle())
                .padding(.trailing, 8)
            }
            .disabled(!model.isReady)
        }
        .padding(.horizontal, 6)
    }

    private var rail: some View {
        VStack(spacing: 6) {
            ForEach(Tool.allCases) { tool in
                let isOn = tool == model.tool
                Button {
                    withAnimation(.snappy) { if isOn { model.showsControls.toggle() } else { model.tool = tool } }
                } label: {
                    Image(systemName: tool.symbol)
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(isOn ? Theme.accent : Theme.dim)
                        .frame(width: 46, height: 46)
                        .background(isOn && model.showsControls ? Theme.raised : .clear, in: RoundedRectangle(cornerRadius: 11))
                        .contentShape(Rectangle())
                }
                .buttonStyle(QuietButtonStyle())
                .hoverEffect(.highlight)
                .help(tool.title)
                .accessibilityLabel(tool.title)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
            Spacer()
        }
        .padding(.top, 8)
        .frame(width: 62)
        .background(Theme.panel)
        .overlay(alignment: .leading) { Theme.line.frame(width: 1) }
    }
}

private struct PadInspector: View {
    @Bindable var model: EditorModel
    @State private var open: Set<Panel> = [.light]
    @State private var openInMask: Set<Panel> = [.light]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch model.tool {
                    case .looks: block { LooksPanel(model: model) }
                    case .adjust: adjust
                    case .crop: block { CropPanel(model: model) }
                    case .heal: block { HealPanel(model: model) }
                    case .mask: mask
                    case .markup: block { MarkupPanel(model: model) }
                    case nil: EmptyView()
                    }
                }
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: model.revealed, initial: true) { _, revealed in
                guard let panel = revealed?.panel else { return }
                withAnimation(.snappy) {
                    if model.isEditingMask { openInMask.insert(panel) } else { open.insert(panel) }
                    proxy.scrollTo(panel)
                }
            }
        }
    }

    private func block<Content: View>(@ViewBuilder _ content: () -> Content) -> some View { content().padding(18) }

    @ViewBuilder private var adjust: some View {
        HistogramView(model: model).padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 6)
        HStack(spacing: 8) {
            Chip(title: "Auto", symbol: "wand.and.stars") { Task { await model.autoEnhance() } }
            Chip(title: "Neutral", symbol: "eyedropper", isOn: model.pick == .pickWhite) {
                if model.pick == .pickWhite { model.cancelPick() } else { model.beginPick(.pickWhite) }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        ForEach(Panel.allCases) { panel in
            section(panel, isModified: panel.isModified(in: model.recipe), isOpen: open.contains(panel), inMask: false)
        }
    }

    @ViewBuilder private var mask: some View {
        block { MaskPanel(model: model) }
        if let selected = model.selectedMask {
            HStack {
                Text("Selection").font(Theme.small).foregroundStyle(Theme.faint)
                Spacer()
                Menu {
                    Toggle("Show Selection", isOn: $model.showsOverlay)
                    Picker("Style", selection: $model.overlayStyle) {
                        ForEach(MaskOverlay.Style.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                } label: {
                    Image(systemName: "circle.dotted.circle").font(.system(size: 15)).foregroundStyle(model.showsOverlay ? Theme.accent : Theme.dim)
                        .frame(width: 44, height: 36).contentShape(Rectangle())
                } primaryAction: { model.showsOverlay.toggle() }
                    .accessibilityLabel("Show selection")
            }
            .padding(.leading, 18).padding(.trailing, 8)
            MaskDetail(model: model, mask: selected).padding(.horizontal, 18).padding(.bottom, 10)
            ForEach(Panel.maskable) { panel in
                section(panel, isModified: panel.isModified(selected.adjustments), isOpen: openInMask.contains(panel), inMask: true)
            }
        }
    }

    private func section(_ panel: Panel, isModified: Bool, isOpen: Bool, inMask: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.snappy) { toggle(panel, inMask: inMask) }
            } label: {
                HStack(spacing: 7) {
                    Text(panel.title).font(Theme.heading).foregroundStyle(isOpen ? Theme.text : Theme.dim)
                    if isModified { Circle().fill(Theme.accent).frame(width: 5, height: 5) }
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.faint)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(QuietButtonStyle())
            .accessibilityAddTraits(isOpen ? [.isHeader, .isSelected] : .isHeader)
            if isOpen { PanelRows(model: model, panel: panel, inMask: inMask).padding(.bottom, 14) }
        }
        .id(panel)
        .padding(.horizontal, 18)
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }

    private func toggle(_ panel: Panel, inMask: Bool) {
        var set = inMask ? openInMask : open
        if set.contains(panel) { set.remove(panel) } else { set.insert(panel) }
        if inMask { openInMask = set } else { open = set }
    }
}
