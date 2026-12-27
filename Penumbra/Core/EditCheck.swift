import Foundation

/// Compares a photo before and after a planned edit and works out what to change, so that "brighter" comes
/// out brighter whatever the style on top of it does, and nothing is blown out on the way.
struct EditCheck: Equatable {
    enum Axis: CaseIterable {
        case brightness, contrast, warmth, color
    }

    /// What the plan promises, -3 to 3. An axis that is missing was not mentioned.
    let aims: [Axis: Double]
    let before: PhotoMeasure

    init(_ plan: EditPlan, for area: EditArea = .photo, isMonochrome: Bool = false, before: PhotoMeasure) {
        var aims: [Axis: Double] = [:]
        for step in plan.steps where step.area ?? .photo == area {
            switch step.control {
            case .brightness: aims[.brightness, default: 0] += step.amount.level
            case .contrast: aims[.contrast, default: 0] += step.amount.level
            case .warmth: aims[.warmth, default: 0] += step.amount.level
            case .vibrance, .saturation: aims[.color, default: 0] += step.amount.level
            default: break
            }
        }
        // Without color there is no warmth or vividness to speak of.
        if isMonochrome {
            aims[.warmth] = nil
            aims[.color] = nil
        }
        self.aims = aims.mapValues { min(max($0, -3), 3) }.filter { $0.value != 0 }
        self.before = before
    }

    /// How far the photo moved along an axis, where 1 is just enough to notice.
    func change(_ axis: Axis, to after: PhotoMeasure) -> Double {
        switch axis {
        case .brightness: return (after.brightness - before.brightness) / 0.036
        // Tones move closer together when a photo gets darker, which nobody would call less contrast.
        case .contrast: return (after.contrast * max(before.brightness / max(after.brightness, 0.05), 1) - before.contrast) / 0.008
        case .warmth: return (after.warmth - before.warmth) / 0.0035
        // Relative, because the same step shows more on a photo with little color.
        case .color: return log((after.colorfulness + 0.004) / (before.colorfulness + 0.004)) / 0.13
        }
    }

    /// Settings to add on top, or nil when the edit is good as it is.
    /// - Parameter protects: whether to pull back lost highlights and shadows. Done over and over, that turns a
    ///   bright sky gray.
    func correction(after: PhotoMeasure, protects: Bool = true) -> Adjustments? {
        var fix = Adjustments()
        for (axis, aim) in aims {
            let got = change(axis, to: after) * (aim < 0 ? -1 : 1), low = abs(aim) * 0.7, high = abs(aim) * 1.8 + 0.5
            guard got < low || got > high else { continue }
            let missing = (min(max(got, low), high) - got) * (aim < 0 ? -1 : 1)
            switch axis {
            // The darker something is, the more light it takes to look any brighter.
            case .brightness: fix[.exposure] = missing * 0.15 / max(before.brightness, 0.1)
            case .contrast: fix[.contrast] = missing * 11
            case .warmth: fix[.temperature] = missing * 11
            case .color: fix[.saturation] = missing * 12
            }
        }
        if protects, after.blown > before.blown + 0.04, aims[.brightness] ?? 0 < 3 {
            fix[.highlights] = -30
            fix[.whites] = -20
        }
        if protects, after.crushed > before.crushed + 0.12, aims[.brightness] ?? 0 > -3 {
            fix[.blacks] = 20
            fix[.shadows] = 15
        }
        if after.colorfulness > max(0.11, before.colorfulness * 1.8), aims[.color] ?? 0 < 3 { fix[.saturation] = -15 }
        return fix.isNeutral ? nil : fix
    }

    /// Settles the settings for one area in a few tries.
    /// - Parameter measure: applies settings to a small copy of the photo and measures the result.
    func settle(_ settings: Adjustments, rounds: Int = 3, measure: (Adjustments) async throws -> PhotoMeasure) async rethrows -> Adjustments {
        var settings = settings
        for round in 0..<rounds {
            guard let fix = correction(after: try await measure(settings), protects: round == 0) else { break }
            settings = settings.adding(fix)
        }
        return settings
    }
}
