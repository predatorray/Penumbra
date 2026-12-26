import Observation
import Photos
import PhotosUI
import SwiftUI

enum LibraryTab: Hashable {
    case home, device, studio

    var title: String {
        switch self {
        case .home: return "Home"
        case .device: return "Device"
        case .studio: return "Studio"
        }
    }

    var symbol: String {
        switch self {
        case .home: return "house"
        case .device: return "photo.on.rectangle"
        case .studio: return "circle.lefthalf.filled"
        }
    }
}

/// Opening a photo in the editor. Holds the project itself, so the editor stays put while it slides
/// away even if its project has just been thrown out.
struct EditorRoute: Hashable {
    let project: Project
    var tool = Tool.adjust

    static func == (a: EditorRoute, b: EditorRoute) -> Bool { a.project.id == b.project.id }
    func hash(into hasher: inout Hasher) { hasher.combine(project.id) }
}

/// What the three tabs share: getting photos in, and opening them.
@MainActor @Observable
final class LibraryModel {
    let store: ProjectStore
    let settings: AppSettings
    let device = DeviceLibrary()

    var tab = LibraryTab.home
    var path: [EditorRoute] = []
    var showsPhotos = false
    var showsFiles = false
    var message: String?
    /// What is being waited for, in words.
    private(set) var activity: String?
    /// The look chosen for the photo about to be picked.
    private(set) var look: Look?

    @ObservationIgnored private var waiting: Task<Void, Never>?

    init(store: ProjectStore, settings: AppSettings) {
        self.store = store
        self.settings = settings
    }

    /// Library identifiers of the photos that have a project.
    var linkedAssets: Set<String> { Set(store.projects.compactMap(\.assetID)) }

    func attempt(_ body: () throws -> Void) {
        do { try body() } catch { message = error.localizedDescription }
    }

    // MARK: Opening

    func open(_ project: Project, tool: Tool = .adjust) {
        // A photo still on its way must not take over from the one just opened.
        cancel()
        // The editor last used for this photo may still be saving, and must not clear it away now.
        store.keep(project.id)
        path = [EditorRoute(project: project, tool: tool)]
    }

    /// Opens a photo from the device: the edit already made of it if there is one, or a fresh copy,
    /// which is only kept if it gets edited.
    func open(_ asset: PHAsset) {
        if let project = store.projects.first(where: { $0.assetID == asset.localIdentifier }) { return open(project) }
        work("Getting the photo") {
            let photo = try await DeviceLibrary.copy(asset)
            defer { photo.discard() }
            try Task.checkCancellation()
            let project = try self.store.add(photo.url, name: photo.name) { $0.assetID = photo.assetID }
            self.open(project)
            self.store.keepOnlyIfEdited(project.id)
        }
    }

    /// Gives up on photos that are taking too long, say from iCloud.
    func cancel() {
        waiting?.cancel()
        waiting = nil
        activity = nil
    }

    /// One wait at a time. Starting another gives up on the first.
    private func work(_ title: String, _ body: @escaping () async throws -> Void) {
        cancel()
        activity = title
        waiting = Task {
            do {
                try await body()
            } catch {
                if !Task.isCancelled { message = "A photo could not be loaded. \(error.localizedDescription)" }
            }
            // Whoever cancelled this has already moved on to something else.
            if !Task.isCancelled { cancel() }
        }
    }

    // MARK: Adding

    /// Shows the photo picker, which needs no permission. With a look, one photo is picked and opens wearing it.
    func choosePhotos(for look: Look? = nil) {
        self.look = look
        showsPhotos = true
    }

    func load(_ items: [PhotosPickerItem]) {
        let look = look
        work(items.count == 1 ? "Getting the photo" : "Adding \(items.count) photos") {
            var photos: [ImportedPhoto] = []
            for item in items where !Task.isCancelled {
                do {
                    guard var photo = try await item.loadTransferable(type: ImportedPhoto.self) else { continue }
                    photo.assetID = item.itemIdentifier
                    photos.append(photo)
                } catch {
                    self.message = "A photo could not be loaded. \(error.localizedDescription)"
                }
            }
            if Task.isCancelled { return photos.forEach { $0.discard() } }
            self.add(photos, look: look)
        }
    }

    /// Takes in photos that were copied for us, and clears the copies away.
    func add(_ photos: [ImportedPhoto], look: Look? = nil) {
        var added: [Project] = []
        for photo in photos {
            attempt {
                added.append(try store.add(photo.url, name: photo.name) { project in
                    project.assetID = photo.assetID
                    project.recipe.look = look.map { AppliedLook(id: $0.id, adjustments: $0.adjustments) }
                })
            }
            photo.discard()
        }
        if added.count == 1 { open(added[0], tool: look == nil ? .adjust : .looks) }
    }

    /// Takes in the user's own files, which are left where they are.
    func add(files: [URL]) {
        var added: [Project] = []
        for url in files { attempt { added.append(try store.add(url)) } }
        if added.count == 1 { open(added[0]) }
    }
}
