import SwiftUI

/// Every photo edited in Penumbra, with the actions that work on several at once.
struct StudioTab: View {
    let model: LibraryModel

    @State private var filter = PhotoFilter()
    @State private var isSelecting = false
    @State private var selection: Set<UUID> = []
    @State private var asksToDelete: Set<UUID> = []
    @State private var renaming: Project?
    @State private var name = ""
    @State private var showsExport = false
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var store: ProjectStore { model.store }
    private var settings: AppSettings { model.settings }

    var body: some View {
        let projects = filter.apply(to: store.projects, facts: store.facts)
        VStack(spacing: 0) {
            header(projects)
            if store.projects.isEmpty {
                LibraryNote(title: "Nothing here yet", text: "Every photo you edit is kept here, with its original and all of its edits.") {
                    Chip(title: "Choose a Photo", symbol: "photo.on.rectangle", isOn: true) { model.choosePhotos() }
                }
            } else {
                FilterBar(kinds: kinds, all: "All Edits", filter: $filter)
                if projects.isEmpty { nothing } else { grid(projects) }
            }
        }
        // Shape and RAW come from the files themselves.
        .task(id: store.projects.count) { await store.readFacts() }
        // What can't be seen shouldn't be exported or deleted.
        .onChange(of: filter) { selection = [] }
        .confirmationDialog(asksToDelete.count == 1 ? "Delete this photo and its edits?" : "Delete \(asksToDelete.count) photos and their edits?",
                            isPresented: Binding(get: { !asksToDelete.isEmpty }, set: { if !$0 { asksToDelete = [] } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                store.delete(asksToDelete)
                endSelecting()
            }
        } message: {
            Text("Copies in Photos or Files are not affected.")
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $name)
            Button("Rename") { if let renaming { model.attempt { try store.rename(renaming, to: name) } } }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showsExport) {
            ExportSheet(title: "Export \(selection.count) Photos", settings: settings) { try await export($0) }
        }
    }

    // MARK: Pieces

    /// "Not Edited" is only offered when there are such photos, or while it is chosen.
    private var kinds: [PhotoFilter.Kind] {
        let hasUnedited = filter.kind == .unedited || store.projects.contains { !$0.isEdited }
        return PhotoFilter.Kind.studio.filter { $0 != .unedited || hasUnedited }
    }

    @ViewBuilder private func header(_ projects: [Project]) -> some View {
        if isSelecting {
            LibraryHeader(title: "\(selection.count) selected") {
                IconButton(symbol: "doc.on.clipboard", label: "Paste Edits") { Task { await paste(to: selection) } }
                    .disabled(selection.isEmpty || settings.clipboard == nil)
                IconButton(symbol: "square.and.arrow.up", label: "Export") { showsExport = true }.disabled(selection.isEmpty)
                IconButton(symbol: "trash", label: "Delete") { asksToDelete = selection }.disabled(selection.isEmpty)
                textButton("Done", action: endSelecting)
            }
        } else {
            LibraryHeader(title: LibraryTab.studio.title, count: store.projects.isEmpty ? nil : projects.count) {
                if !store.projects.isEmpty {
                    textButton("Select") { isSelecting = true }.disabled(projects.isEmpty)
                    Menu {
                        Button("Photos", systemImage: "photo.on.rectangle") { model.choosePhotos() }
                        Button("Files", systemImage: "folder") { model.showsFiles = true }
                    } label: {
                        Image(systemName: "plus").font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.text)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    } primaryAction: {
                        model.choosePhotos()
                    }
                    .accessibilityLabel("Add photos")
                }
            }
        }
    }

    private func textButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Theme.heading).foregroundStyle(Theme.accent).frame(minWidth: 44, minHeight: 44)
                .padding(.horizontal, 6).contentShape(Rectangle())
        }
        .buttonStyle(QuietButtonStyle())
    }

    private func grid(_ projects: [Project]) -> some View {
        ScrollView {
            LazyVGrid(columns: PhotoGrid.columns(isCompact: sizeClass == .compact), spacing: PhotoGrid.spacing) {
                ForEach(projects) { project in
                    ProjectTile(project: project, store: store, isSelected: isSelecting ? selection.contains(project.id) : nil) { tapped(project) }
                        .contextMenu { if !isSelecting { actions(project) } }
                }
            }
        }
        .id(filter)
    }

    @ViewBuilder private var nothing: some View {
        if filter.isNarrowed {
            LibraryNote(title: "No photos match") {
                Chip(title: "Clear Filters") { filter = PhotoFilter() }
            }
        } else {
            LibraryNote(title: "No edits yet", text: "The photos you added are waiting under Not Edited.") {
                Chip(title: "Show Them", isOn: true) { filter.kind = .unedited }
            }
        }
    }

    private func tapped(_ project: Project) {
        guard isSelecting else { return model.open(project) }
        if selection.contains(project.id) { selection.remove(project.id) } else { selection.insert(project.id) }
    }

    @ViewBuilder private func actions(_ project: Project) -> some View {
        Button(project.isFavorite ? "Remove from Favorites" : "Favorite", systemImage: project.isFavorite ? "heart.slash" : "heart") {
            model.attempt { try store.setFavorite(project, !project.isFavorite) }
        }
        Button("Rename", systemImage: "pencil") {
            name = project.name
            renaming = project
        }
        Button("Duplicate", systemImage: "plus.square.on.square") { model.attempt { try store.duplicate(project) } }
        Button("Copy Edits", systemImage: "doc.on.doc") { settings.clipboard = project.recipe }.disabled(project.recipe.isUnedited)
        Button("Paste Edits", systemImage: "doc.on.clipboard") { Task { await paste(to: [project.id]) } }.disabled(settings.clipboard == nil)
        Button("Delete", systemImage: "trash", role: .destructive) { asksToDelete = [project.id] }
    }

    // MARK: Actions

    private func endSelecting() {
        isSelecting = false
        selection = []
    }

    /// Reuses the editor without showing it, so a batch gives exactly what the canvas would.
    private func withEditors(_ ids: Set<UUID>, _ body: (EditorModel) async throws -> Void) async throws {
        for project in store.projects.filter({ ids.contains($0.id) }) {
            let editor = EditorModel(project: project, store: store, settings: settings)
            await editor.open(proxyLongSide: 1280)
            guard editor.isReady else { throw PenumbraError.unreadablePhoto }
            try await body(editor)
        }
    }

    private func paste(to ids: Set<UUID>) async {
        do {
            try await withEditors(ids) { editor in
                editor.pasteEdits()
                await editor.saveNow()
            }
        } catch {
            model.message = error.localizedDescription
        }
        endSelecting()
    }

    private func export(_ choice: ExportSettings) async throws -> [URL] {
        var urls: [URL] = []
        try await withEditors(selection) { editor in urls.append(try await editor.export(choice, numbered: urls.count)) }
        return urls
    }
}
