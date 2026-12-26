import Foundation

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
    let range: ClosedRange<Double>
    let neutral: Double
    /// Whether the control makes sense inside a mask.
    let maskable: Bool
    /// A control that only shapes another one, so it does nothing until that one is in use.
    let parent: Param?

    var isBipolar: Bool { range.lowerBound < neutral }
}

extension Param {
    var spec: ParamSpec { Param.specs[self]! }

    private static let bipolar = -100.0...100.0
    private static let positive = 0.0...100.0

    private static func make(_ title: String, _ symbol: String,
                             _ range: ClosedRange<Double> = bipolar, neutral: Double = 0,
                             mask: Bool = true, parent: Param? = nil) -> ParamSpec {
        ParamSpec(title: title, symbol: symbol, range: range, neutral: neutral,
                  maskable: mask, parent: parent)
    }

    private static let specs: [Param: ParamSpec] = [
        .exposure: make("Exposure", "plusminus.circle", -5...5),
        .brilliance: make("Brilliance", "circle.lefthalf.filled"),
        .highlights: make("Highlights", "circle.tophalf.filled"),
        .shadows: make("Shadows", "circle.bottomhalf.filled"),
        .contrast: make("Contrast", "circle.righthalf.filled"),
        .brightness: make("Brightness", "sun.max"),
        .blackPoint: make("Black Point", "smallcircle.filled.circle"),
        .whites: make("Whites", "circle"),
        .blacks: make("Blacks", "circle.fill"),

        .temperature: make("Warmth", "thermometer.medium"),
        .tint: make("Tint", "drop.halffull"),
        .vibrance: make("Vibrance", "sparkles"),
        .saturation: make("Saturation", "drop.fill"),
        .hue: make("Hue", "circle.hexagongrid", -180...180),

        .clarity: make("Definition", "triangle.righthalf.filled"),
        .texture: make("Texture", "square.grid.3x3.fill"),
        .dehaze: make("Dehaze", "cloud.fog"),
        .drama: make("Drama", "bolt.fill", positive),
        .glow: make("Glow", "sun.haze", positive),
        .vignette: make("Vignette", "circle.dashed", mask: false),
        .vignetteMidpoint: make("Vignette Midpoint", "circle.circle", positive, neutral: 50, mask: false, parent: .vignette),
        .vignetteRoundness: make("Vignette Roundness", "oval", neutral: 0, mask: false, parent: .vignette),
        .vignetteFeather: make("Vignette Feather", "circle.dotted", positive, neutral: 50, mask: false, parent: .vignette),
        .grain: make("Grain", "circle.grid.3x3.fill", positive, mask: false),
        .grainSize: make("Grain Size", "circle.grid.2x2.fill", positive, neutral: 25, mask: false, parent: .grain),
        .grainRoughness: make("Grain Roughness", "waveform.path", positive, neutral: 50, mask: false, parent: .grain),

        .sharpness: make("Sharpness", "triangle", positive),
        .sharpenRadius: make("Sharpen Radius", "scope", positive, neutral: 25, mask: false, parent: .sharpness),
        .sharpenMasking: make("Sharpen Masking", "square.dashed", positive, mask: false, parent: .sharpness),
        .noiseReduction: make("Noise Reduction", "wand.and.rays", positive),
        .colorNoise: make("Color Noise", "camera.filters", positive, mask: false),

        .defringe: make("Defringe", "circle.and.line.horizontal", positive, mask: false),
        .lensVignette: make("Lens Falloff", "camera.aperture", mask: false),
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
