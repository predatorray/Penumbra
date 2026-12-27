import SwiftUI

struct MarkupPanel: View {
    @Bindable var model: EditorModel
    @FocusState private var isTyping: Bool
    @Environment(\.isCompactEditor) private var isCompact

    private static let colors: [SIMD3<Double>] = [
        SIMD3(1, 1, 1), SIMD3(0, 0, 0), SIMD3(0.98, 0.76, 0.47), SIMD3(0.93, 0.34, 0.3), SIMD3(0.36, 0.66, 0.95), SIMD3(0.45, 0.78, 0.5),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Chip(title: "Add Text", symbol: "textformat") {
                    model.isDrawing = false
                    model.addText("Text")
                    isTyping = true
                }
                Chip(title: model.isDrawing ? "Done" : "Draw", symbol: model.isDrawing ? "checkmark" : "pencil.tip", isOn: model.isDrawing) {
                    model.selectedTextID = nil
                    model.isDrawing.toggle()
                }
                if model.recipe.markup.drawing != nil && !model.isDrawing {
                    Spacer(minLength: 0)
                    IconButton(symbol: "eraser", label: "Remove drawing") { model.setDrawing(nil, width: 0) }
                }
            }
            if let item = model.recipe.markup.texts.first(where: { $0.id == model.selectedTextID }) { controls(item) }
        }
        .padding(isCompact ? EdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20) : EdgeInsets())
    }

    private func controls(_ item: TextItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Text", text: Binding(get: { item.text }, set: { text in model.updateText(item.id) { $0.text = text } }), axis: .vertical)
                .focused($isTyping)
                .font(.body)
                .padding(10)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 8))
                .onChange(of: isTyping) { _, typing in if typing { model.begin("Edit Text") } else { model.commit() } }
            EditRow(model: model, title: "Size", step: "Text Size", value: item.size, range: 0.01...0.3, neutral: 0.06) { v in
                model.updateText(item.id) { $0.size = v }
            }
            HStack(spacing: 12) {
                ForEach(Self.colors.indices, id: \.self) { i in
                    let color = Self.colors[i]
                    Button { style(item) { $0.color = color } } label: {
                        Circle().fill(Color(color)).frame(width: 22, height: 22)
                            .overlay(Circle().stroke(item.color == color ? Theme.accent : Color.white.opacity(0.25), lineWidth: item.color == color ? 2.5 : 1))
                            .frame(width: 28, height: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(QuietButtonStyle())
                    .accessibilityLabel(["White", "Black", "Amber", "Red", "Blue", "Green"][i])
                }
            }
            HStack(spacing: 8) {
                Chip(title: "Bold", isOn: item.isBold) { style(item) { $0.isBold.toggle() } }
                Chip(title: "Serif", isOn: item.isSerif) { style(item) { $0.isSerif.toggle() } }
                Spacer(minLength: 0)
                IconButton(symbol: "trash", label: "Delete text") { model.deleteText(item.id) }
            }
        }
    }

    private func style(_ item: TextItem, _ change: (inout TextItem) -> Void) {
        model.begin("Text Style")
        model.updateText(item.id, change)
        model.commit()
    }
}
