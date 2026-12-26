import SwiftUI

/// When, where and with what the photo was taken. Everything here is applied as one step on Done.
struct DetailsSheet: View {
    let model: EditorModel
    @State private var draft: DetailsDraft
    @State private var includesLocation: Bool
    @Environment(\.dismiss) private var dismiss

    init(model: EditorModel) {
        self.model = model
        _draft = State(initialValue: DetailsDraft(original: model.originalDetails, edit: model.recipe.details))
        _includesLocation = State(initialValue: model.settings.export.includesLocation)
    }

    private var hasChanges: Bool {
        draft.edit != model.recipe.details || !draft.isValid || includesLocation != model.settings.export.includesLocation
    }

    var body: some View {
        NavigationStack {
            Form {
                taken
                location
                Section("Camera") { ForEach(DetailField.camera) { row($0) } }
                Section("Exposure") { ForEach(DetailField.exposure) { row($0) } }
                Section {
                    ForEach(DetailField.credits) { row($0) }
                } header: {
                    Text("Description")
                } footer: {
                    Text("Changes are written into the photos you export. The original stays as it is.")
                }
                Section {
                    Button("Restore Original Info") { draft.reset() }
                        .foregroundStyle(draft.edit.isEmpty && draft.isValid ? Theme.faint : Theme.accent)
                        .disabled(draft.edit.isEmpty && draft.isValid)
                }
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.panel)
            .navigationTitle("Photo Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: apply).disabled(!draft.isValid) }
            }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(hasChanges)
    }

    private var taken: some View {
        Section {
            if let date = draft.taken {
                // The camera's own clock reading, so the picker has to work in that same zone.
                DatePicker("Taken", selection: Binding(get: { date }, set: { draft.taken = $0 }))
                    .environment(\.timeZone, CameraClock.zone)
                Button("Remove Date", role: .destructive) { draft.taken = nil }.foregroundStyle(Theme.danger)
            } else {
                Button("Add Date") { draft.taken = CameraClock.now() }.foregroundStyle(Theme.accent)
            }
        } header: {
            Text("Date")
        }
    }

    private var location: some View {
        Section {
            NavigationLink {
                PlacePicker(place: $draft.place)
            } label: {
                if let place = draft.place {
                    Text(place.text).monospacedDigit()
                } else {
                    Text("Add Location").foregroundStyle(Theme.accent)
                }
            }
            if draft.place != nil {
                Toggle("Include location in exports", isOn: $includesLocation).tint(Theme.accent)
                Button("Remove Location", role: .destructive) { draft.place = nil }.foregroundStyle(Theme.danger)
            }
        } header: {
            Text("Location")
        } footer: {
            if draft.place != nil, !includesLocation { Text("Exported photos won't say where they were taken.") }
        }
    }

    private func row(_ field: DetailField) -> some View {
        LabeledContent(field.title) {
            HStack(spacing: 4) {
                if field == .aperture, !draft[field].isEmpty { Text("ƒ/").foregroundStyle(Theme.dim) }
                TextField("None", text: $draft[field], axis: field == .caption ? .vertical : .horizontal)
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(draft.isValid(field) ? Theme.text : Theme.danger)
                    // Shutter speeds need the slash, which number pads don't have.
                    .keyboardType(field.range == nil ? .default : field == .shutter ? .numbersAndPunctuation : .decimalPad)
                    .autocorrectionDisabled(field != .caption)
                    .accessibilityLabel(field.title)
                    .accessibilityHint(draft.isValid(field) ? "" : "This value isn't possible")
                if let unit = field.unit, !draft[field].isEmpty { Text(unit).foregroundStyle(Theme.dim) }
            }
        }
    }

    private func apply() {
        let edit = draft.edit
        if edit != model.recipe.details { model.edit("Photo Info") { $0.details = edit } }
        if includesLocation != model.settings.export.includesLocation { model.settings.export.includesLocation = includesLocation }
        dismiss()
    }
}
