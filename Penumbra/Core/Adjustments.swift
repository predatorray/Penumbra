import Foundation

typealias Point = SIMD2<Double>

/// A complete set of tonal and colour changes. The whole photo has one and so does every mask.
/// Only values that differ from neutral are stored, which keeps presets sparse and files small.
struct Adjustments: Codable, Equatable {
    private var values: [String: Double] = [:]
    var curves = ToneCurves()
    var mixer = ColorMixer()
    var grading = ColorGrading()
    var isMonochrome = false

    init(_ values: [Param: Double] = [:]) {
        for (param, value) in values { self[param] = value }
    }

    subscript(param: Param) -> Double {
        get { values[param.rawValue] ?? param.spec.neutral }
        set {
            let spec = param.spec
            let clamped = min(max(newValue, spec.range.lowerBound), spec.range.upperBound)
            values[param.rawValue] = clamped == spec.neutral ? nil : clamped
        }
    }

    var isNeutral: Bool { self == Adjustments() }

    func isModified(_ param: Param) -> Bool { values[param.rawValue] != nil }

    var modifiedParams: Set<Param> { Set(values.keys.compactMap(Param.init(rawValue:))) }

    mutating func reset(_ params: [Param]) {
        for param in params { values[param.rawValue] = nil }
    }

    /// Moves every setting toward neutral. 1 leaves it unchanged, 0 removes it, up to 2 exaggerates.
    /// Below 0 it does the opposite, as far as there is one: grain, for example, only goes away.
    func scaled(by amount: Double) -> Adjustments {
        guard amount != 1 else { return self }
        var result = self
        for param in modifiedParams where param.spec.parent == nil {
            let neutral = param.spec.neutral
            result[param] = neutral + (self[param] - neutral) * amount
        }
        result.curves = curves.scaled(by: amount)
        result.mixer = mixer.scaled(by: amount)
        result.grading = grading.scaled(by: amount)
        result.isMonochrome = isMonochrome && amount > 0
        return result
    }

    /// Layers `other` on top: sliders add up, the more specific shape controls win.
    func adding(_ other: Adjustments) -> Adjustments {
        var result = self
        for param in other.modifiedParams {
            if param.spec.parent != nil {
                result[param] = other[param]
            } else {
                result[param] = self[param] + other[param] - param.spec.neutral
            }
        }
        result.curves = curves.isIdentity ? other.curves : curves.composed(with: other.curves)
        result.mixer = mixer.adding(other.mixer)
        result.grading = other.grading.isNeutral ? grading : other.grading
        result.isMonochrome = isMonochrome || other.isMonochrome
        return result
    }
}

// MARK: - Colour mixer

enum HueBand: Int, Codable, CaseIterable {
    case red, orange, yellow, green, aqua, blue, purple, magenta

    var title: String { String(describing: self).capitalized }

    /// Centre of the band in OKLCh degrees. The shader uses the same table.
    var hueAngle: Double { [25, 55, 105, 145, 195, 260, 300, 345][rawValue] }
}

struct BandShift: Codable, Equatable {
    var hue = 0.0
    var saturation = 0.0
    var luminance = 0.0
}

struct ColorMixer: Codable, Equatable {
    private(set) var bands: [BandShift] = Array(repeating: BandShift(), count: HueBand.allCases.count)

    subscript(band: HueBand) -> BandShift {
        get { bands[band.rawValue] }
        set { bands[band.rawValue] = newValue }
    }

    var isNeutral: Bool { bands.allSatisfy { $0 == BandShift() } }

    func scaled(by k: Double) -> ColorMixer { map { $0 * k } }

    func adding(_ other: ColorMixer) -> ColorMixer {
        var result = self
        for band in HueBand.allCases {
            result[band].hue = clampPercent(self[band].hue + other[band].hue)
            result[band].saturation = clampPercent(self[band].saturation + other[band].saturation)
            result[band].luminance = clampPercent(self[band].luminance + other[band].luminance)
        }
        return result
    }

    private func map(_ transform: (Double) -> Double) -> ColorMixer {
        var result = self
        for band in HueBand.allCases {
            result[band].hue = clampPercent(transform(self[band].hue))
            result[band].saturation = clampPercent(transform(self[band].saturation))
            result[band].luminance = clampPercent(transform(self[band].luminance))
        }
        return result
    }
}

private func clampPercent(_ value: Double) -> Double { min(max(value, -100), 100) }

// MARK: - Colour grading

struct GradeWheel: Codable, Equatable {
    /// Degrees around the colour wheel, 0-360.
    var hue = 0.0
    /// Distance from the centre, 0-100.
    var saturation = 0.0
    /// -100 to 100.
    var luminance = 0.0

    var isNeutral: Bool { saturation == 0 && luminance == 0 }
}

enum GradeZone: String, Codable, CaseIterable {
    case shadows, midtones, highlights, global
    var title: String { rawValue.capitalized }
}

struct ColorGrading: Codable, Equatable {
    var shadows = GradeWheel()
    var midtones = GradeWheel()
    var highlights = GradeWheel()
    var global = GradeWheel()
    /// How far the zones overlap, 0-100.
    var blending = 50.0
    /// Negative favours the shadow tint, positive the highlight tint.
    var balance = 0.0

    var isNeutral: Bool {
        shadows.isNeutral && midtones.isNeutral && highlights.isNeutral && global.isNeutral
    }

    subscript(zone: GradeZone) -> GradeWheel {
        get {
            switch zone {
            case .shadows: return shadows
            case .midtones: return midtones
            case .highlights: return highlights
            case .global: return global
            }
        }
        set {
            switch zone {
            case .shadows: shadows = newValue
            case .midtones: midtones = newValue
            case .highlights: highlights = newValue
            case .global: global = newValue
            }
        }
    }

    func scaled(by k: Double) -> ColorGrading {
        var result = self
        for zone in GradeZone.allCases {
            result[zone].saturation = min(self[zone].saturation * k, 100)
            result[zone].luminance = clampPercent(self[zone].luminance * k)
        }
        return result
    }
}
