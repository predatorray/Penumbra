import Foundation
import Observation
import UniformTypeIdentifiers

/// Photos being edited. Each has a folder holding the untouched original, `project.json`, a
/// thumbnail, and any mask or repair bitmaps.
@MainActor @Observable
final class ProjectStore {
    private(set) var projects: [Project] = []
    private(set) var loadError: String?
    /// Bumped when a thumbnail is rewritten, so the grid reloads it.
    private(set) var thumbnailVersion: [UUID: Int] = [:]

    let root: URL

    init(root: URL = URL.documentsDirectory.appendingPathComponent("Projects", isDirectory: true)) {
        self.root = root
        load()
    }

    func folder(for id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    func originalURL(_ project: Project) -> URL { folder(for: project.id).appendingPathComponent(project.original) }
    func thumbnailURL(_ project: Project) -> URL { folder(for: project.id).appendingPathComponent("thumbnail.jpg") }

    private func load() {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let folders = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            projects = folders.compactMap { folder in
                guard let data = try? Data(contentsOf: folder.appendingPathComponent("project.json")) else { return nil }
                return try? Self.decoder.decode(Project.self, from: data)
            }.sorted { $0.modified > $1.modified }
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// Copies a photo in and starts a project for it.
    func add(_ url: URL, name: String? = nil) throws -> Project {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let ext = url.pathExtension.isEmpty ? "jpg" : url.pathExtension.lowercased()
        let project = Project(name: name ?? url.deletingPathExtension().lastPathComponent, original: "original.\(ext)")
        let folder = folder(for: project.id)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: folder.appendingPathComponent(project.original))
            try write(project)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        projects.insert(project, at: 0)
        return project
    }

    func save(_ project: Project) throws {
        var project = project
        project.modified = Date()
        try write(project)
        if let index = projects.firstIndex(where: { $0.id == project.id }) { projects[index] = project }
    }

    func saveThumbnail(_ data: Data, for project: Project) {
        try? data.write(to: thumbnailURL(project), options: .atomic)
        thumbnailVersion[project.id, default: 0] += 1
    }

    func duplicate(_ project: Project) throws {
        var copy = project
        copy.id = UUID()
        copy.name += " copy"
        copy.modified = Date()
        try FileManager.default.copyItem(at: folder(for: project.id), to: folder(for: copy.id))
        try write(copy)
        projects.insert(copy, at: 0)
    }

    func rename(_ project: Project, to name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var current = projects.first(where: { $0.id == project.id }) else { return }
        current.name = trimmed
        try save(current)
    }

    func delete(_ ids: Set<UUID>) {
        for id in ids { try? FileManager.default.removeItem(at: folder(for: id)) }
        projects.removeAll { ids.contains($0.id) }
    }

    func sort() { projects.sort { $0.modified > $1.modified } }

    private func write(_ project: Project) throws {
        try Self.encoder.encode(project).write(to: folder(for: project.id).appendingPathComponent("project.json"), options: .atomic)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
