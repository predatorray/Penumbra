import Foundation

/// A group of related controls. Everything is always on screen, so order does the sorting: everyday
/// work first, specialist tools last. The same goes for the controls inside each panel.
enum Panel: String, Codable, CaseIterable, Identifiable {
    case light, color, effects, detail, curve, mixer, blur, grading, optics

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

    var isMaskable: Bool {
        switch self {
        case .blur, .optics: return false
        default: return true
        }
    }

    static let maskable = allCases.filter(\.isMaskable)

    var params: [Param] {
        switch self {
        case .light:
            return [.exposure, .brilliance, .highlights, .shadows, .contrast, .brightness, .blackPoint, .whites, .blacks]
        case .color:
            return [.temperature, .tint, .vibrance, .saturation, .hue]
        case .effects:
            return [.clarity, .vignette, .texture, .dehaze, .drama, .glow, .grain,
                    .vignetteMidpoint, .vignetteRoundness, .vignetteFeather, .grainSize, .grainRoughness]
        case .detail:
            return [.sharpness, .noiseReduction, .colorNoise, .sharpenRadius, .sharpenMasking]
        case .optics:
            return [.defringe, .lensVignette]
        case .curve, .mixer, .grading, .blur:
            return []
        }
    }

    /// The controls to list, leaving out those that make no sense inside a mask.
    func params(inMask: Bool) -> [Param] { inMask ? params.filter(\.spec.maskable) : params }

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
