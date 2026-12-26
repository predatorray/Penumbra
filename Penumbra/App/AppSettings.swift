import Foundation
import Observation
import UIKit

/// Preferences and habits, kept per device. A phone and an iPad belonging to the same person start
/// at different depths on purpose.
@MainActor @Observable
final class AppSettings {
    private struct Stored: Codable {
        var depth: Tier?
        var usage: UsageLog?
        var export: ExportSettings?
        var savedLooks: [Look]?
    }

    var depth: Tier { didSet { save() } }
    private(set) var usage: UsageLog
    var export: ExportSettings { didSet { save() } }
    private(set) var savedLooks: [Look]
    /// Last copied edit, for pasting onto other photos.
    var clipboard: Recipe?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private static let key = "settings"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
        depth = stored?.depth ?? (UIDevice.current.userInterfaceIdiom == .phone ? .essential : .advanced)
        usage = stored?.usage ?? UsageLog()
        export = stored?.export ?? ExportSettings()
        savedLooks = stored?.savedLooks ?? []
    }

    var disclosure: Disclosure { Disclosure(depth: depth, usage: usage) }

    func recordUse(of param: Param) {
        usage.record(param.rawValue)
        save()
    }

    func recordUse(of panel: Panel) {
        usage.record("panel." + panel.rawValue)
        save()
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
        let stored = Stored(depth: depth, usage: usage, export: export, savedLooks: savedLooks)
        defaults.set(try? JSONEncoder().encode(stored), forKey: Self.key)
    }
}
