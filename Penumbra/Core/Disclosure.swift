import Foundation

/// A group of related controls. Order here is the order on screen: everyday work first.
enum Panel: String, Codable, CaseIterable, Identifiable {
    case light, color, effects, detail, curve, mixer, grading, blur, optics

    var id: String { rawValue }

    var title: String {
        switch self {
        case .light: return "Light"
        case .color: return "Color"
        case .effects: return "Effects"
        case .detail: return "Detail"
        case .curve: return "Curve"
        case .mixer: return "Color Mixer"
        case .grading: return "Grading"
        case .blur: return "Lens Blur"
        case .optics: return "Optics"
        }
    }

    var symbol: String {
        switch self {
        case .light: return "sun.max"
        case .color: return "drop"
        case .effects: return "sparkles"
        case .detail: return "triangle"
        case .curve: return "point.topleft.down.to.point.bottomright.curvepath"
        case .mixer: return "slider.horizontal.3"
        case .grading: return "circle.hexagongrid"
        case .blur: return "camera.aperture"
        case .optics: return "camera.metering.center.weighted"
        }
    }

    var tier: Tier {
        switch self {
        case .light, .color, .effects, .detail: return .essential
        case .curve, .mixer, .blur: return .advanced
        case .grading, .optics: return .pro
        }
    }

    var isMaskable: Bool {
        switch self {
        case .blur, .optics: return false
        default: return true
        }
    }

    var params: [Param] {
        switch self {
        case .light:
            return [.exposure, .brilliance, .highlights, .shadows, .contrast, .brightness, .blackPoint, .whites, .blacks]
        case .color:
            return [.temperature, .tint, .vibrance, .saturation, .hue]
        case .effects:
            return [.clarity, .vignette, .vignetteMidpoint, .vignetteRoundness, .vignetteFeather,
                    .texture, .dehaze, .drama, .glow, .grain, .grainSize, .grainRoughness]
        case .detail:
            return [.sharpness, .sharpenRadius, .sharpenMasking, .noiseReduction, .colorNoise]
        case .optics:
            return [.defringe, .lensVignette]
        case .curve, .mixer, .grading, .blur:
            return []
        }
    }

    func isModified(in recipe: Recipe) -> Bool {
        isModified(recipe.global) || (self == .blur && recipe.blur.isEnabled)
    }

    func isModified(_ a: Adjustments) -> Bool {
        switch self {
        case .curve: return !a.curves.isIdentity
        case .mixer: return !a.mixer.isNeutral || a.isMonochrome
        case .grading: return !a.grading.isNeutral
        case .blur: return false
        default: return params.contains(where: a.isModified)
        }
    }
}

/// Remembers which advanced controls someone actually reaches for. Scores halve every two weeks,
/// so a control used for one project drifts back out of the way afterwards.
struct UsageLog: Codable, Equatable {
    private struct Entry: Codable, Equatable {
        var score: Double
        var updated: Date
    }

    private var entries: [String: Entry] = [:]
    static let halfLife: TimeInterval = 14 * 24 * 3600
    static let promotionScore = 3.0

    mutating func record(_ key: String, at now: Date = Date()) {
        entries[key] = Entry(score: score(key, at: now) + 1, updated: now)
    }

    func score(_ key: String, at now: Date = Date()) -> Double {
        guard let entry = entries[key] else { return 0 }
        return entry.score * pow(0.5, max(now.timeIntervalSince(entry.updated), 0) / Self.halfLife)
    }

    func isPromoted(_ key: String, at now: Date = Date()) -> Bool {
        score(key, at: now) >= Self.promotionScore
    }
}

/// Decides what is on screen. Four rules, in order:
///  1. Controls up to the chosen depth are shown.
///  2. A control that is changing the photo is always shown, whatever its tier.
///  3. A control used often gets promoted.
///  4. Shape controls (feather, radius...) wait until the thing they shape is in use.
/// Positions never change, only presence, so muscle memory survives a promotion.
struct Disclosure {
    var depth: Tier
    var usage = UsageLog()
    var now = Date()

    func isVisible(_ param: Param, in a: Adjustments, expanded: Bool = false, inMask: Bool = false) -> Bool {
        let spec = param.spec
        if inMask && !spec.maskable { return false }
        if a.isModified(param) { return true }
        if let parent = spec.parent, !a.isModified(parent) { return false }
        // "More" reveals exactly one further level.
        let reach = expanded ? depth.rawValue + 1 : depth.rawValue
        return spec.tier.rawValue <= reach || usage.isPromoted(param.rawValue, at: now)
    }

    func params(for panel: Panel, in a: Adjustments, expanded: Bool = false, inMask: Bool = false) -> [Param] {
        panel.params.filter { isVisible($0, in: a, expanded: expanded, inMask: inMask) }
    }

    /// Whether a "More" button would reveal anything.
    func hasMore(_ panel: Panel, in a: Adjustments, inMask: Bool = false) -> Bool {
        params(for: panel, in: a, expanded: true, inMask: inMask).count
            > params(for: panel, in: a, inMask: inMask).count
    }

    func panels(in recipe: Recipe, expanded: Bool = false) -> [Panel] {
        let reach = expanded ? Tier.pro.rawValue : depth.rawValue
        return Panel.allCases.filter {
            $0.tier.rawValue <= reach || $0.isModified(in: recipe) || usage.isPromoted("panel." + $0.rawValue, at: now)
        }
    }

    func maskPanels(in a: Adjustments) -> [Panel] {
        Panel.allCases.filter { $0.isMaskable && ($0.tier <= depth || $0.isModified(a)) }
    }
}
