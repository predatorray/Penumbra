import Foundation

/// How deep into the toolset someone has to go before a control appears by default.
enum Tier: Int, Codable, CaseIterable, Comparable {
    case essential, advanced, pro

    static func < (a: Tier, b: Tier) -> Bool { a.rawValue < b.rawValue }

    var title: String {
        switch self {
        case .essential: return "Essential"
        case .advanced: return "Advanced"
        case .pro: return "Pro"
        }
    }
}

/// Every slider in the app. The raw value is the on-disk key, so cases may be added but not renamed.
enum Param: String, Codable, CaseIterable, Hashable {
    // Light
    case exposure, brilliance, highlights, shadows, contrast, brightness, blackPoint, whites, blacks
    // Color
    case temperature, tint, vibrance, saturation, hue
    // Effects
    case clarity, texture, dehaze, drama, glow
    case vignette, vignetteMidpoint, vignetteRoundness, vignetteFeather
    case grain, grainSize, grainRoughness
    // Detail
    case sharpness, sharpenRadius, sharpenMasking, noiseReduction, colorNoise
    // Optics
    case defringe, lensVignette
}

struct ParamSpec {
    let title: String
    let symbol: String
    let tier: Tier
    let range: ClosedRange<Double>
    let neutral: Double
    /// Whether the control makes sense inside a mask.
    let maskable: Bool
    /// A control that only shapes another one, so it is pointless until that one is in use.
    let parent: Param?

    var isBipolar: Bool { range.lowerBound < neutral }
}

extension Param {
    var spec: ParamSpec { Param.specs[self]! }

    private static let bipolar = -100.0...100.0
    private static let positive = 0.0...100.0

    private static func make(_ title: String, _ symbol: String, _ tier: Tier,
                             _ range: ClosedRange<Double> = bipolar, neutral: Double = 0,
                             mask: Bool = true, parent: Param? = nil) -> ParamSpec {
        ParamSpec(title: title, symbol: symbol, tier: tier, range: range, neutral: neutral,
                  maskable: mask, parent: parent)
    }

    private static let specs: [Param: ParamSpec] = [
        .exposure: make("Exposure", "plusminus.circle", .essential, -5...5),
        .brilliance: make("Brilliance", "circle.lefthalf.filled", .essential),
        .highlights: make("Highlights", "circle.tophalf.filled", .essential),
        .shadows: make("Shadows", "circle.bottomhalf.filled", .essential),
        .contrast: make("Contrast", "circle.righthalf.filled", .essential),
        .brightness: make("Brightness", "sun.max", .essential),
        .blackPoint: make("Black Point", "smallcircle.filled.circle", .essential),
        .whites: make("Whites", "circle", .advanced),
        .blacks: make("Blacks", "circle.fill", .advanced),

        .temperature: make("Warmth", "thermometer.medium", .essential),
        .tint: make("Tint", "drop.halffull", .essential),
        .vibrance: make("Vibrance", "sparkles", .essential),
        .saturation: make("Saturation", "drop.fill", .essential),
        .hue: make("Hue", "circle.hexagongrid", .pro, -180...180),

        .clarity: make("Definition", "triangle.righthalf.filled", .essential),
        .texture: make("Texture", "square.grid.3x3.fill", .advanced),
        .dehaze: make("Dehaze", "cloud.fog", .advanced),
        .drama: make("Drama", "bolt.fill", .advanced, positive),
        .glow: make("Glow", "sun.haze", .advanced, positive),
        .vignette: make("Vignette", "circle.dashed", .essential, mask: false),
        .vignetteMidpoint: make("Midpoint", "circle.circle", .pro, positive, neutral: 50, mask: false, parent: .vignette),
        .vignetteRoundness: make("Roundness", "oval", .pro, neutral: 0, mask: false, parent: .vignette),
        .vignetteFeather: make("Feather", "circle.dotted", .pro, positive, neutral: 50, mask: false, parent: .vignette),
        .grain: make("Grain", "circle.grid.3x3.fill", .advanced, positive, mask: false),
        .grainSize: make("Grain Size", "circle.grid.2x2.fill", .pro, positive, neutral: 25, mask: false, parent: .grain),
        .grainRoughness: make("Roughness", "waveform.path", .pro, positive, neutral: 50, mask: false, parent: .grain),

        .sharpness: make("Sharpness", "triangle", .essential, positive),
        .sharpenRadius: make("Radius", "scope", .pro, positive, neutral: 25, mask: false, parent: .sharpness),
        .sharpenMasking: make("Edge Masking", "square.dashed", .pro, positive, mask: false, parent: .sharpness),
        .noiseReduction: make("Noise Reduction", "wand.and.rays", .essential, positive),
        .colorNoise: make("Color Noise", "camera.filters", .advanced, positive, mask: false),

        .defringe: make("Defringe", "circle.and.line.horizontal", .advanced, positive, mask: false),
        .lensVignette: make("Lens Falloff", "camera.aperture", .pro, mask: false),
    ]

    /// Text shown beside the slider. Exposure reads in stops; everything else is unitless.
    func format(_ value: Double) -> String {
        if self == .exposure {
            return abs(value) < 0.005 ? "0" : String(format: "%+.2f", value)
        }
        let rounded = Int(value.rounded())
        return spec.isBipolar && rounded > 0 ? "+\(rounded)" : "\(rounded)"
    }
}
