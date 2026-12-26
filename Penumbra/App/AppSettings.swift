import Foundation
import Observation

/// Preferences, kept per device.
@MainActor @Observable
final class AppSettings {
    private struct Stored: Codable {
        var export: ExportSettings?
        var savedLooks: [Look]?
    }

    var export: ExportSettings { didSet { save() } }
    private(set) var savedLooks: [Look]
    /// Last copied edit, for pasting onto other photos.
    var clipboard: Recipe?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private static let key = "settings"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
        export = stored?.export ?? ExportSettings()
        savedLooks = stored?.savedLooks ?? []
    }

    func addLook(_ look: Look) {
        savedLooks.insert(look, at: 0)
        save()
    }

    func removeLook(_ id: String) {
        savedLooks.removeAll { $0.id == id }
        save()
    }

    private func save() {
        let stored = Stored(export: export, savedLooks: savedLooks)
        defaults.set(try? JSONEncoder().encode(stored), forKey: Self.key)
    }
}
