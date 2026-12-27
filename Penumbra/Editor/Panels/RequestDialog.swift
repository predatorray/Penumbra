import SwiftUI

/// A look described in words: one field and a button.
struct RequestDialog: View {
    let model: EditorModel
    /// A popover shrinks around its content, so it has to be told. Nil fills the sheet on an iPhone.
    let width: CGFloat?
    @State private var words = ""
    @State private var startsOver = false
    @State private var height: CGFloat = 80
    @FocusState private var isTyping: Bool
    @Environment(\.dismiss) private var dismiss

    private var request: String { words.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let last = model.lookRequest?.words.last ?? model.lookName, !startsOver {
                HStack(spacing: 12) {
                    Text("Adds to “\(last)”").foregroundStyle(Theme.dim).lineLimit(1)
                    Spacer(minLength: 0)
                    Button("Start Over") { startsOver = true }.foregroundStyle(Theme.accent).buttonStyle(QuietButtonStyle())
                }
                .font(Theme.label)
            }
            HStack(alignment: .bottom, spacing: 10) {
                TextField("Describe the edit", text: $words, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($isTyping)
                    .submitLabel(.go)
                    .tint(Theme.accent)
                    .foregroundStyle(Theme.text)
                    .padding(.vertical, 7)
                    .onChange(of: words) { old, new in
                        // A field that grows treats Return as a new line, so sending is done by hand.
                        if new.count == old.count + 1, new.last == "\n" { words = old; send() }
                    }
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
                        .frame(width: 34, height: 34).background(Theme.accent, in: Circle())
                }
                .buttonStyle(QuietButtonStyle())
                .disabled(request.isEmpty)
                .accessibilityLabel("Apply")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(width: width)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .presentationDetents([.height(height)])
        .presentationBackground(Theme.panel)
        .presentationCompactAdaptation(.sheet)
        .onAppear {
            words = model.requestDraft
            isTyping = true
            PlanningModels.prepare()
        }
        .onDisappear { model.requestDraft = model.isWritingLook ? model.requestDraft : words }
    }

    private func send() {
        guard !request.isEmpty else { return }
        model.writeLook(request, startingOver: startsOver)
        dismiss()
    }
}
