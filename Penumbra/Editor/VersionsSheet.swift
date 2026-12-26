import SwiftUI

/// Named versions of the edit, and the steps taken since the photo was opened.
struct VersionsSheet: View {
    let model: EditorModel
    @State private var name = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("Name this version", text: $name).onSubmit(save)
                        Button("Save", action: save).foregroundStyle(Theme.accent)
                    }
                }
                if !model.project.snapshots.isEmpty {
                    Section("Versions") {
                        ForEach(model.project.snapshots) { snapshot in
                            Button {
                                model.apply(snapshot)
                                dismiss()
                            } label: {
                                HStack {
                                    Text(snapshot.name).foregroundStyle(Theme.text)
                                    Spacer()
                                    Text(snapshot.created, format: .relative(presentation: .named)).font(.footnote).foregroundStyle(Theme.faint)
                                }
                            }
                            .swipeActions {
                                Button("Delete", systemImage: "trash", role: .destructive) { model.deleteSnapshot(snapshot.id) }
                            }
                        }
                    }
                }
                if model.history.canUndo {
                    Section("History") {
                        ForEach(Array(model.history.undoStack.enumerated().reversed()), id: \.offset) { index, entry in
                            Button {
                                model.stepBack(to: index)
                                dismiss()
                            } label: {
                                Text(entry.label).foregroundStyle(Theme.dim)
                            }
                            .accessibilityHint("Goes back to before this step")
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.panel)
            .navigationTitle("Versions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        model.saveSnapshot(named: trimmed.isEmpty ? "Version \(model.project.snapshots.count + 1)" : trimmed)
        name = ""
    }
}
