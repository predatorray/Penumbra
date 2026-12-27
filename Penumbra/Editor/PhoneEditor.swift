import SwiftUI

/// iPhone: the photo, one tray, one row of tools. Quick work with a thumb.
struct PhoneEditor: View {
    @Bindable var model: EditorModel
    @Binding var sheet: EditorSheet?
    let close: () -> Void

    private var tools: [Tool] { Tool.allCases.filter { $0 != .markup || model.tool == .markup } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                IconButton(symbol: "chevron.left", label: "Library", action: close)
                // Everything but the way out waits for the photo.
                Group {
                    IconButton(symbol: "arrow.uturn.backward", label: "Undo", size: 15) { model.undo() }.disabled(!model.history.canUndo)
                    IconButton(symbol: "arrow.uturn.forward", label: "Redo", size: 15) { model.redo() }.disabled(!model.history.canRedo)
                    Spacer()
                    HistoryButton(model: model)
                    EditorMenu(model: model, sheet: $sheet, showsMarkup: true)
                    Button { sheet = .export } label: {
                        Text("Export").font(Theme.heading).foregroundStyle(Theme.accent).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(QuietButtonStyle())
                    .padding(.trailing, 14)
                }
                .disabled(!model.isReady)
            }
            .padding(.leading, 4)
            CanvasStage(model: model)
            Group {
                if model.showsSteps { StepStrip(model: model).transition(.opacity) }
                tray
                dock
            }
            .disabled(!model.isReady)
        }
        .background(EditorShortcuts(model: model, sheet: $sheet, close: close))
    }

    @ViewBuilder private var tray: some View {
        Group {
            switch model.tool {
            case .looks: LooksPanel(model: model)
            case .adjust: PhoneAdjust(model: model)
            case .crop: CropPanel(model: model)
            case .heal: HealPanel(model: model)
            case .mask: MaskPanel(model: model)
            case .markup: MarkupPanel(model: model)
            case nil: EmptyView()
            }
        }
        .frame(maxWidth: .infinity)
        // Keeps its own height while it takes up none, so nothing in it is squeezed.
        .fixedSize(horizontal: false, vertical: !model.showsControls)
        .frame(height: model.showsControls ? nil : 0, alignment: .bottom)
        .putAway(!model.showsControls)
        .transition(.opacity)
    }

    private var dock: some View {
        HStack(spacing: 0) {
            ForEach(tools) { tool in
                Button {
                    // Tapping the open tool closes its tray, leaving just the photo. If the tray is hidden, it comes back.
                    withAnimation(.snappy) { model.tool = model.tool == tool && model.showsControls ? nil : tool }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tool.symbol).font(.system(size: 18, weight: .medium)).frame(height: 22)
                        Text(tool == .markup ? "Markup" : tool.title).font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(tool == model.tool ? Theme.text : Theme.faint)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(QuietButtonStyle())
                .accessibilityLabel(tool.title)
                .accessibilityAddTraits(tool == model.tool ? .isSelected : [])
            }
        }
        .padding(.horizontal, 8)
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }
}
