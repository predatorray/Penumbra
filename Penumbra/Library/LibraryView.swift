import ImageIO
import PhotosUI
import SwiftUI

struct LibraryView: View {
    @Bindable var store: ProjectStore
    @Bindable var settings: AppSettings

    @State private var path: [UUID] = []
    @State private var picked: [PhotosPickerItem] = []
    @State private var showsPhotos = false
    @State private var showsFiles = false
    @State private var isImporting = false
    @State private var isSelecting = false
    @State private var selection: Set<UUID> = []
    @State private var asksToDelete: Set<UUID> = []
    @State private var renaming: Project?
    @State private var name = ""
    @State private var showsExport = false
    @State private var message: String?
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if store.projects.isEmpty { empty } else { grid }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(isSelecting ? "\(selection.count) selected" : "Penumbra")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .toolbarBackground(Theme.background, for: .navigationBar)
            .navigationDestination(for: UUID.self) { id in
                if let project = store.projects.first(where: { $0.id == id }) {
                    EditorView(project: project, store: store, settings: settings)
                }
            }
        }
        .photosPicker(isPresented: $showsPhotos, selection: $picked, matching: .images, preferredItemEncoding: .current)
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            Task { await load(items) }
        }
        .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.image, .rawImage], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): add(urls.map { ($0, nil) })
            case .failure(let error): message = error.localizedDescription
            }
        }
        .dropDestination(for: ImportedPhoto.self) { photos, _ in
            add(photos.map { ($0.url, $0.name) })
            photos.forEach { $0.discard() }
            return !photos.isEmpty
        }
        .onOpenURL { add([($0, nil)]) }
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
            Button("Rename") { if let renaming { attempt { try store.rename(renaming, to: name) } } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Something went wrong", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") {}
        } message: {
            Text(message ?? "")
        }
        .sheet(isPresented: $showsExport) {
            ExportSheet(title: "Export \(selection.count) Photos", settings: settings) { try await export($0) }
        }
        .onAppear { if let error = store.loadError { message = error } }
    }

    // MARK: Pieces

    private var empty: some View {
        VStack(spacing: 26) {
            PenumbraMark().frame(width: 76, height: 76)
            Text("Start with a photo").font(.title3.weight(.medium)).foregroundStyle(Theme.text)
            HStack(spacing: 10) {
                Chip(title: "Photos", symbol: "photo.on.rectangle", isOn: true) { showsPhotos = true }
                Chip(title: "Files", symbol: "folder") { showsFiles = true }
            }
        }
        .overlay { if isImporting { ProgressView().offset(y: 130) } }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: sizeClass == .compact ? 108 : 180), spacing: 3)], spacing: 3) {
                ForEach(store.projects) { project in
                    ProjectTile(url: store.thumbnailURL(project), original: store.originalURL(project), name: project.name,
                                version: store.thumbnailVersion[project.id] ?? 0,
                                isSelected: isSelecting ? selection.contains(project.id) : nil) { tapped(project) }
                        .contextMenu { if !isSelecting { actions(project) } }
                }
            }
        }
    }

    private func tapped(_ project: Project) {
        guard isSelecting else { return path = [project.id] }
        if selection.contains(project.id) { selection.remove(project.id) } else { selection.insert(project.id) }
    }

    @ViewBuilder private func actions(_ project: Project) -> some View {
        Button("Rename", systemImage: "pencil") {
            name = project.name
            renaming = project
        }
        Button("Duplicate", systemImage: "plus.square.on.square") { attempt { try store.duplicate(project) } }
        Button("Copy Edits", systemImage: "doc.on.doc") { settings.clipboard = project.recipe }.disabled(project.recipe.isUnedited)
        Button("Paste Edits", systemImage: "doc.on.clipboard") { Task { await paste(to: [project.id]) } }.disabled(settings.clipboard == nil)
        Button("Delete", systemImage: "trash", role: .destructive) { asksToDelete = [project.id] }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if isSelecting {
            ToolbarItem(placement: .topBarLeading) { Button("Done", action: endSelecting) }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Paste Edits", systemImage: "doc.on.clipboard") { Task { await paste(to: selection) } }
                    .disabled(selection.isEmpty || settings.clipboard == nil)
                Button("Export", systemImage: "square.and.arrow.up") { showsExport = true }.disabled(selection.isEmpty)
                Button("Delete", systemImage: "trash") { asksToDelete = selection }.disabled(selection.isEmpty)
            }
        } else if !store.projects.isEmpty {
            ToolbarItem(placement: .topBarLeading) { Button("Select") { isSelecting = true } }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if isImporting { ProgressView() }
                Menu {
                    Button("Photos", systemImage: "photo.on.rectangle") { showsPhotos = true }
                    Button("Files", systemImage: "folder") { showsFiles = true }
                } label: {
                    Label("Add photos", systemImage: "plus")
                } primaryAction: {
                    showsPhotos = true
                }
            }
        }
    }

    // MARK: Actions

    private func attempt(_ body: () throws -> Void) {
        do { try body() } catch { message = error.localizedDescription }
    }

    private func endSelecting() {
        isSelecting = false
        selection = []
    }

    private func load(_ items: [PhotosPickerItem]) async {
        isImporting = true
        defer { isImporting = false }
        var photos: [ImportedPhoto] = []
        for item in items {
            do {
                if let photo = try await item.loadTransferable(type: ImportedPhoto.self) { photos.append(photo) }
            } catch {
                message = "A photo could not be loaded. \(error.localizedDescription)"
            }
        }
        add(photos.map { ($0.url, $0.name) })
        photos.forEach { $0.discard() }
    }

    /// Adds photos, and goes straight into the editor when there is only one.
    private func add(_ files: [(url: URL, name: String?)]) {
        var added: [Project] = []
        for file in files { attempt { added.append(try store.add(file.url, name: file.name)) } }
        if added.count == 1 { path = [added[0].id] }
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
            message = error.localizedDescription
        }
        endSelecting()
    }

    private func export(_ choice: ExportSettings) async throws -> [URL] {
        var urls: [URL] = []
        try await withEditors(selection) { editor in urls.append(try await editor.export(choice, numbered: urls.count)) }
        return urls
    }
}

private struct ProjectTile: View {
    let url: URL
    let original: URL
    let name: String
    let version: Int
    /// Nil when not selecting.
    let isSelected: Bool?
    let action: () -> Void
    @State private var image: CGImage?

    var body: some View {
        Button(action: action) {
            Theme.panel
                .aspectRatio(1, contentMode: .fit)
                .overlay { if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() } }
                .clipped()
                .overlay(alignment: .bottomTrailing) {
                    if let isSelected {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle").font(.title3)
                            .foregroundStyle(isSelected ? Theme.accent : Theme.text).shadow(radius: 3).padding(8)
                    }
                }
                .opacity(isSelected == false ? 0.6 : 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(QuietButtonStyle())
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected == true ? .isSelected : [])
        .task(id: version) {
            let url = url, original = original
            image = await Task.detached(priority: .userInitiated) { Self.thumbnail(url) ?? Self.thumbnail(original) }.value
        }
    }

    nonisolated private static func thumbnail(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 540]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// The app's mark: a disc passing from light through its soft edge into shadow.
struct PenumbraMark: View {
    /// 0 is all in shadow, 1 is the finished mark.
    var light: Double = 1

    var body: some View {
        GeometryReader { geo in
            let s = geo.size.width
            // At this distance the whole disc is just past the gradient's last stop.
            let shift = (1 - light) * 0.75
            Circle()
                .fill(LinearGradient(stops: [
                    .init(color: Color(red: 1, green: 0.95, blue: 0.86), location: 0.12),
                    .init(color: Theme.accent, location: 0.4),
                    .init(color: Color(red: 0.42, green: 0.25, blue: 0.16), location: 0.62),
                    .init(color: Color(white: 0.1), location: 0.86),
                ], startPoint: UnitPoint(x: -shift, y: -shift), endPoint: UnitPoint(x: 1 - shift, y: 1 - shift)))
                .shadow(color: Theme.accent.opacity(0.35 * light), radius: s * 0.22, x: -s * 0.07, y: -s * 0.07)
        }
        .accessibilityHidden(true)
    }
}
