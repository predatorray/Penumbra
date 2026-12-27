import SwiftUI

/// Opens and closes the list of steps.
struct HistoryButton: View {
    let model: EditorModel

    var body: some View {
        IconButton(symbol: "square.stack", label: "Edit History", isOn: model.showsSteps) {
            withAnimation(.snappy) { model.showsSteps.toggle() }
        }
    }
}

/// Every edit, the newest on top and the original photo at the bottom. Tapping one shows the photo as it was right
/// after it. For windows with room beside the photo.
struct StepList: View {
    let model: EditorModel

    var body: some View {
        let stack = model.stack
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("History").font(Theme.heading).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                Spacer()
                RemoveStepButton(model: model)
            }
            .padding(.leading, 18)
            .padding(.trailing, 6)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) {
                        if stack.steps.isEmpty { StepHint().padding(.vertical, 10) }
                        ForEach(stack.entries.reversed()) { row in
                            StepButton(model: model, row: row) { label(row, isCurrent: row.number == stack.position) }
                                .opacity(row.number > stack.position ? 0.45 : 1)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 20)
                }
                .scrollIndicators(.hidden)
                .onChange(of: stack.currentEntry, initial: true) { _, id in withAnimation(.snappy) { proxy.scrollTo(id) } }
            }
        }
    }

    private func label(_ row: EditStack.Row, isCurrent: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: row.symbol).font(.system(size: 14, weight: .medium)).frame(width: 22)
                .foregroundStyle(isCurrent ? Theme.accent : Theme.dim)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(Theme.label).foregroundStyle(isCurrent ? Theme.text : Theme.dim)
                if let mask = row.mask, mask != row.title { Text(mask).font(Theme.small).foregroundStyle(Theme.faint) }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if let note = row.note { Text(note).font(Theme.value).foregroundStyle(isCurrent ? Theme.text : Theme.faint).lineLimit(1).layoutPriority(1) }
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 44)
        .background(isCurrent ? Theme.raised : .clear, in: RoundedRectangle(cornerRadius: 9))
        .contentShape(Rectangle())
    }
}

/// The same steps in a row under the photo, the newest last. For iPhone and narrow windows.
struct StepStrip: View {
    let model: EditorModel

    var body: some View {
        let stack = model.stack
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(stack.entries) { row in
                            StepButton(model: model, row: row) { label(row, isCurrent: row.number == stack.position) }
                                .opacity(row.number > stack.position ? 0.45 : 1)
                        }
                        if stack.steps.isEmpty { StepHint().padding(.leading, 6) }
                    }
                    .padding(.horizontal, 16)
                }
                .onChange(of: stack.currentEntry, initial: true) { _, id in withAnimation(.snappy) { proxy.scrollTo(id, anchor: .center) } }
            }
            RemoveStepButton(model: model).padding(.trailing, 6)
        }
        .frame(height: 48)
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }

    private func label(_ row: EditStack.Row, isCurrent: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: row.symbol).font(.system(size: 13, weight: .medium))
            Text(row.title).font(Theme.label)
            if let note = row.note { Text(note).font(Theme.value).opacity(0.6) }
        }
        .lineLimit(1)
        .foregroundStyle(isCurrent ? Color.black : Theme.text)
        .padding(.horizontal, 13)
        .frame(minHeight: 34)
        .background(isCurrent ? Theme.accent : Theme.raised, in: Capsule())
        .contentShape(Capsule())
    }
}

/// Goes to a step, and can take it out.
private struct StepButton<Label: View>: View {
    let model: EditorModel
    let row: EditStack.Row
    @ViewBuilder let label: () -> Label

    var body: some View {
        let isOriginal = row == .original
        Button { withAnimation(.snappy) { model.go(to: isOriginal ? nil : row.id) } } label: { label() }
            .buttonStyle(QuietButtonStyle())
            .hoverEffect(.highlight)
            .contextMenu {
                if !isOriginal {
                    Button("Remove", systemImage: "trash", role: .destructive) { withAnimation(.snappy) { model.removeStep(row.id) } }
                }
            }
            .accessibilityLabel([row.title, row.mask, row.note].compactMap { $0 }.joined(separator: ", "))
            .accessibilityAddTraits(row.number == model.stack.position ? .isSelected : [])
            .accessibilityHint(isOriginal ? "Shows the photo without edits" : "Shows the photo up to this step")
    }
}

/// Takes out the step that is selected. The ones after it are made again without it.
private struct RemoveStepButton: View {
    let model: EditorModel

    var body: some View {
        let step = model.stack.current
        IconButton(symbol: "trash", label: step.map { "Remove \($0.label)" } ?? "Remove Step", size: 15) {
            if let step { withAnimation(.snappy) { model.removeStep(step.id) } }
        }
        .disabled(step == nil)
    }
}

private struct StepHint: View {
    var body: some View { Text("Your edits will be listed here").font(Theme.small).foregroundStyle(Theme.faint) }
}

private extension EditStack {
    /// The original photo and the steps on top of it.
    var entries: [Row] { [.original] + rows }
    var currentEntry: UUID { current?.id ?? Row.original.id }
}

private extension EditStack.Row {
    var note: String? { hasEffect ? value : "No effect" }
}
