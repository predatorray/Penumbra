import SwiftUI

struct HealPanel: View {
    @Bindable var model: EditorModel
    @Environment(\.isCompactEditor) private var isCompact

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ForEach(HealStroke.Mode.allCases, id: \.self) { mode in
                    Chip(title: mode.title, symbol: isCompact ? nil : mode.symbol, isOn: model.healMode == mode) {
                        model.cancelPick()
                        model.healMode = mode
                    }
                }
            }
            Text(hint).font(.footnote).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true)
            BrushSizeRow(model: model)
            HStack(spacing: 8) {
                Chip(title: "Remove Object", symbol: "viewfinder", isOn: model.pick == .eraseObject) {
                    if model.pick == .eraseObject { model.cancelPick() } else { model.beginPick(.eraseObject) }
                }
                Chip(title: "Red Eye", symbol: "eye", isOn: model.recipe.fixesRedEye) {
                    model.edit("Red Eye") { $0.fixesRedEye.toggle() }
                }
                if let id = model.selectedHealID {
                    Spacer(minLength: 0)
                    IconButton(symbol: "trash", label: "Remove this repair") { model.deleteHeal(id) }
                }
            }
        }
        .padding(isCompact ? EdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20) : EdgeInsets())
    }

    private var hint: String {
        switch model.healMode {
        case .erase: return "Brush over anything you want gone. The space is filled in on this device."
        case .heal: return "Brush over a blemish. Texture comes from nearby and blends with its surroundings."
        case .clone: return "Brush over an area to cover it. Then drag the ring to choose what is copied."
        }
    }
}

struct BrushSizeRow: View {
    @Bindable var model: EditorModel

    var body: some View {
        RowSlider(title: "Size", value: model.brushSize, range: 6...160, neutral: 6, onBegan: {}, onChange: { model.brushSize = $0 }, onEnded: {})
    }
}
