import SwiftUI
import UIKit

/// Opens one photo and picks the layout that fits the window. An iPad in a narrow split gets the
/// phone layout, and a Mac window follows its width.
struct EditorView: View {
    @State private var model: EditorModel
    @State private var sheet: EditorSheet?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    static let padWidth: CGFloat = 700
    static let roomyWidth: CGFloat = 1000

    init(project: Project, store: ProjectStore, settings: AppSettings, tool: Tool = .adjust) {
        let model = EditorModel(project: project, store: store, settings: settings)
        model.tool = tool
        _model = State(initialValue: model)
    }

    var body: some View {
        GeometryReader { geo in
            let isWide = geo.size.width >= Self.padWidth
            Group {
                if isWide {
                    PadEditor(model: model, sheet: $sheet, isRoomy: geo.size.width >= Self.roomyWidth, close: close)
                } else {
                    PhoneEditor(model: model, sheet: $sheet, close: close)
                }
            }
            .environment(\.isCompactEditor, !isWide)
        }
        .task { await model.open(proxyLongSide: UIDevice.current.userInterfaceIdiom == .phone ? 2048 : 2560) }
        .background(Theme.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .export:
                ExportSheet(title: model.stack.isLatest ? "Export" : "Export \(model.stepLabel)", settings: model.settings) { [try await model.export($0)] }
            case .versions: VersionsSheet(model: model)
            case .details: DetailsSheet(model: model)
            }
        }
        .onChange(of: scenePhase) { _, phase in if phase == .background { Task { await model.saveNow() } } }
    }

    private func close() {
        dismiss()
        Task { await model.close() }
    }
}

enum EditorSheet: String, Identifiable {
    case export, versions, details
    var id: String { rawValue }
}

/// The photo with its handles and notices. The same in both layouts.
struct CanvasStage: View {
    @Bindable var model: EditorModel

    var body: some View {
        ZStack {
            CanvasView(model: model, frame: model.frame, detail: model.detail, viewport: model.viewport, interaction: model.interaction)
            if model.isReady && !model.isComparing { CanvasOverlay(model: model) }
            if model.isDrawing {
                DrawingCanvas(model: model, saved: model.recipe.markup.drawing)
                    .frame(width: model.viewport.size.x, height: model.viewport.size.y)
                    // Marks are scaled when the canvas is made, so a new size needs a new canvas.
                    .id(model.viewport.size.x.rounded())
                    .position(CGPoint(model.viewport.origin + model.viewport.size / 2))
            }
            if let error = model.openError {
                Text(error).font(Theme.label).foregroundStyle(Theme.dim).multilineTextAlignment(.center).padding(40)
            } else if !model.isReady {
                ProgressView().tint(Theme.dim)
            }
        }
        .coordinateSpace(.named("canvas"))
        .clipped()
        .overlay(alignment: .top) { notice.padding(.top, 14) }
        .overlay(alignment: .bottom) {
            if let message = model.message {
                Pill { Text(message).multilineTextAlignment(.center) }
                    .onTapGesture { model.message = nil }
                    .task(id: message) {
                        try? await Task.sleep(for: .seconds(4))
                        if model.message == message { model.message = nil }
                    }
                    .padding(.bottom, 14)
            }
        }
        .animation(.snappy, value: model.message)
        .animation(.snappy, value: model.activity)
        .animation(.snappy, value: model.stack.isLatest)
    }

    @ViewBuilder private var notice: some View {
        if let activity = model.activity {
            Pill {
                ProgressView().controlSize(.small).tint(Theme.text)
                Text(activity)
                if model.isWritingLook { Button("Cancel") { model.stopWriting() }.foregroundStyle(Theme.accent) }
            }
        } else if let hint = pickHint {
            Pill {
                Text(hint)
                Button(model.pick == .pickColor ? "Done" : "Cancel") { model.cancelPick() }.foregroundStyle(Theme.accent)
            }
        } else if model.isComparing {
            Pill { Text("Original") }
        } else if model.interaction == .scrub, model.isScrubbing {
            Pill {
                Text(model.param.spec.title)
                Text(model.param.format(model.adjustments[model.param])).monospacedDigit().foregroundStyle(Theme.accent)
            }
        } else if model.isReady, !model.stack.isLatest {
            Pill {
                Text(model.stepLabel)
                Button("Show Latest") { model.goToLatest() }.foregroundStyle(Theme.accent)
            }
        }
    }

    private var pickHint: String? {
        switch model.pick {
        case .pickObject: return "Tap an object, or circle it"
        case .eraseObject: return "Tap what should go, or circle it"
        case .pickColor: return "Tap a color"
        case .pickWhite: return "Tap something that should be grey"
        default: return nil
        }
    }
}

extension View {
    /// Out of sight and out of reach, but not closed: a panel comes back with the same section open, in the same place.
    func putAway(_ isAway: Bool) -> some View {
        opacity(isAway ? 0 : 1).allowsHitTesting(!isAway).disabled(isAway).accessibilityHidden(isAway)
    }
}

struct Pill<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 10) { content() }
            .font(Theme.label)
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(.horizontal, 24)
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }
}

/// Less common actions, out of the way in one menu.
struct EditorMenu: View {
    @Bindable var model: EditorModel
    @Binding var sheet: EditorSheet?
    var showsMarkup = false
    @State private var confirmsRevert = false

    var body: some View {
        Menu {
            if !model.captureSummary.isEmpty { Section { Text(model.captureSummary) } }
            Section {
                if showsMarkup { Button("Text & Draw", systemImage: Tool.markup.symbol) { model.tool = .markup } }
                Button("Copy Edits", systemImage: "doc.on.doc") { model.copyEdits() }.disabled(model.recipe.isUnedited)
                Button("Paste Edits", systemImage: "doc.on.clipboard") { model.pasteEdits() }.disabled(model.settings.clipboard == nil)
                Button("Versions", systemImage: "clock.arrow.circlepath") { sheet = .versions }
            }
            Section {
                Button("Photo Info", systemImage: "info.circle") { sheet = .details }
                Toggle("Show Clipping", systemImage: "exclamationmark.triangle", isOn: $model.showsClipping)
            }
            Section {
                Button("Revert to Original", systemImage: "arrow.uturn.backward.circle", role: .destructive) { confirmsRevert = true }
                    .disabled(model.stack.steps.isEmpty)
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.text)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("More")
        .confirmationDialog("Revert to the original photo?", isPresented: $confirmsRevert, titleVisibility: .visible) {
            Button("Revert", role: .destructive) { model.revert() }
        } message: {
            Text("You can undo this until you close the photo.")
        }
    }
}

/// Shows the original for as long as it is held.
struct CompareButton: View {
    @Bindable var model: EditorModel

    var body: some View {
        Image(systemName: "square.split.2x1")
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(model.isComparing ? Theme.accent : Theme.text)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in model.isComparing = true }.onEnded { _ in model.isComparing = false })
            .accessibilityLabel("Compare with original")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.isComparing.toggle() }
            .help("Hold to compare (\\)")
    }
}

/// Keyboard control for iPad and Mac. Kept in one place so nothing is bound twice.
struct EditorShortcuts: View {
    @Bindable var model: EditorModel
    @Binding var sheet: EditorSheet?
    let close: () -> Void

    var body: some View {
        Group {
            key("Undo", "z") { model.undo() }
            key("Redo", "z", [.command, .shift]) { model.redo() }
            key("Export", "e") { sheet = .export }
            key("Copy Edits", "c", [.command, .shift]) { model.copyEdits() }
            key("Paste Edits", "v", [.command, .shift]) { model.pasteEdits() }
            key("Close", "w") { close() }
            key("Compare", "\\", []) { model.isComparing.toggle() }
            key("Fit", "0") { model.viewport.fit(); model.refreshDetail() }
            key("Zoom In", "=") { zoom(1.5) }
            key("Zoom Out", "-") { zoom(1 / 1.5) }
        }
        Group {
            key("Selection Overlay", "o", []) { if model.selectedMaskID != nil { model.showsOverlay.toggle() } }
            key("Smaller Brush", "[", []) { model.brushSize = max(model.brushSize / 1.2, 6) }
            key("Larger Brush", "]", []) { model.brushSize = min(model.brushSize * 1.2, 160) }
            key("History", "y") { withAnimation(.snappy) { model.showsSteps.toggle() } }
            key("Photo Info", "i") { if model.isReady { sheet = .details } }
            key("Clipping", "j", []) { model.showsClipping.toggle() }
            ForEach(Array(Tool.allCases.enumerated()), id: \.element) { i, tool in
                key(tool.title, KeyEquivalent(Character("\(i + 1)")), [.command]) { model.tool = tool }
            }
        }
    }

    private func zoom(_ factor: Double) {
        model.viewport.zoom(by: factor, around: model.viewport.view / 2)
        model.refreshDetail()
    }

    private func key(_ title: String, _ key: KeyEquivalent, _ modifiers: EventModifiers = .command, _ action: @escaping () -> Void) -> some View {
        // Plain letters must reach a text field that is being typed in.
        Button(title, action: action).keyboardShortcut(key, modifiers: modifiers)
            .disabled(modifiers.isEmpty && (model.selectedTextID != nil || model.isDescribing))
            .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }
}
