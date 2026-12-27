import Foundation

struct Look: Codable, Equatable, Identifiable {
    enum Group: String, Codable, CaseIterable {
        case natural, film, cinema, mono, bold, saved
        var title: String { self == .saved ? "Yours" : rawValue.capitalized }
    }

    var id: String
    var name: String
    var group: Group
    var adjustments: Adjustments
}

/// A look that first finds something in the photo, then edits only that.
struct AdaptiveLook: Identifiable {
    let id: String
    let name: String
    let target: DetectedMask.Kind
    let adjustments: Adjustments

    func mask(_ source: MaskSource) -> Mask {
        Mask(name: name, components: [MaskComponent(source: source)], adjustments: adjustments)
    }

    /// Whether this look made a mask and nothing about it was changed since.
    func isUntouched(in mask: Mask) -> Bool {
        guard mask.components.count == 1, case .detected(let found) = mask.components[0].source, found.kind == target else { return false }
        var made = self.mask(mask.components[0].source)
        made.id = mask.id
        made.components[0].id = mask.components[0].id
        return made == mask
    }
}

enum LookLibrary {
    private static func make(_ id: String, _ name: String, _ group: Look.Group, _ values: [Param: Double],
                             curve: [(Double, Double)] = [], mono: Bool = false,
                             grade: ((inout ColorGrading) -> Void)? = nil,
                             mixer: ((inout ColorMixer) -> Void)? = nil) -> Look {
        var a = Adjustments(values)
        if !curve.isEmpty { a.curves.luma = ToneCurve(curve.map { Point($0.0, $0.1) }) }
        a.isMonochrome = mono
        grade?(&a.grading)
        mixer?(&a.mixer)
        return Look(id: id, name: name, group: group, adjustments: a)
    }

    static let builtIn: [Look] = [
        make("clear", "Clear", .natural, [.brilliance: 18, .contrast: 8, .vibrance: 14, .clarity: 8, .dehaze: 6]),
        make("daylight", "Daylight", .natural, [.exposure: 0.15, .temperature: 10, .vibrance: 18, .shadows: 14, .highlights: -16]),
        make("soft", "Soft", .natural, [.contrast: -12, .highlights: -20, .shadows: 22, .clarity: -14, .vibrance: 6, .glow: 14]),
        make("forest", "Forest", .natural, [.contrast: 10, .highlights: -22, .temperature: -4],
             mixer: { $0[.green] = BandShift(hue: 18, saturation: -22, luminance: -14)
                      $0[.yellow] = BandShift(hue: 10, saturation: -16, luminance: 0) }),

        make("portra", "Warm Negative", .film, [.contrast: -6, .highlights: -14, .temperature: 9, .saturation: -8, .grain: 14],
             curve: [(0, 0.035), (0.25, 0.25), (0.75, 0.785), (1, 0.975)],
             grade: { $0.shadows = GradeWheel(hue: 205, saturation: 7); $0.highlights = GradeWheel(hue: 70, saturation: 9) }),
        make("cool-negative", "Cool Negative", .film, [.contrast: 4, .temperature: -7, .tint: -5, .saturation: -10, .grain: 16],
             curve: [(0, 0.03), (0.3, 0.29), (0.7, 0.74), (1, 0.97)],
             grade: { $0.shadows = GradeWheel(hue: 190, saturation: 12) }),
        make("slide", "Slide", .film, [.contrast: 22, .saturation: 12, .vibrance: 10, .blackPoint: 12, .grain: 8]),
        make("faded", "Faded", .film, [.contrast: -14, .saturation: -18, .grain: 18],
             curve: [(0, 0.11), (0.3, 0.32), (0.75, 0.76), (1, 0.93)]),
        make("expired", "Expired", .film, [.saturation: -14, .grain: 34, .grainSize: 45, .vignette: -22],
             curve: [(0, 0.07), (0.35, 0.38), (1, 0.94)],
             grade: { $0.shadows = GradeWheel(hue: 285, saturation: 14); $0.highlights = GradeWheel(hue: 95, saturation: 16) }),

        make("teal-amber", "Teal & Amber", .cinema, [.contrast: 14, .highlights: -18, .saturation: -6],
             grade: { $0.shadows = GradeWheel(hue: 200, saturation: 26); $0.highlights = GradeWheel(hue: 65, saturation: 20) }),
        make("night", "Night Drive", .cinema, [.exposure: -0.3, .contrast: 18, .temperature: -14, .glow: 22, .blackPoint: 8],
             grade: { $0.shadows = GradeWheel(hue: 255, saturation: 24); $0.midtones = GradeWheel(hue: 215, saturation: 8) }),
        make("bleach", "Bleach Bypass", .cinema, [.contrast: 32, .saturation: -45, .clarity: 24, .highlights: -10]),
        make("dusk", "Dusk", .cinema, [.exposure: -0.15, .contrast: 8, .temperature: 12],
             grade: { $0.shadows = GradeWheel(hue: 290, saturation: 18); $0.highlights = GradeWheel(hue: 50, saturation: 18) }),

        make("mono", "Mono", .mono, [.contrast: 10], mono: true),
        make("silver", "Silver", .mono, [.brilliance: 16, .contrast: 6, .clarity: 14, .grain: 12], mono: true),
        make("noir", "Noir", .mono, [.contrast: 42, .blackPoint: 18, .highlights: -8, .vignette: -34, .grain: 20], mono: true),
        make("red-filter", "Red Filter", .mono, [.contrast: 18], mono: true,
             mixer: { $0[.blue].luminance = -60; $0[.aqua].luminance = -45; $0[.red].luminance = 30; $0[.orange].luminance = 25 }),

        make("drama", "Drama", .bold, [.drama: 62, .contrast: 8, .saturation: -10, .vignette: -14]),
        make("hdr", "HDR Scape", .bold, [.drama: 38, .shadows: 42, .highlights: -46, .vibrance: 26, .clarity: 18]),
        make("grit", "Grit", .bold, [.texture: 42, .clarity: 36, .contrast: 16, .saturation: -26, .grain: 22]),
        make("punch", "Punch", .bold, [.contrast: 22, .vibrance: 34, .clarity: 16, .blackPoint: 10]),
    ]

    /// A varied handful to begin with, shown on the Home tab.
    static let starters: [Look] = ["daylight", "portra", "teal-amber", "noir", "dusk", "forest", "faded", "punch"]
        .compactMap { id in builtIn.first { $0.id == id } }

    static let adaptive: [AdaptiveLook] = [
        AdaptiveLook(id: "subject-pop", name: "Subject Pop", target: .subject,
                     adjustments: Adjustments([.exposure: 0.35, .shadows: 16, .clarity: 14, .vibrance: 12])),
        AdaptiveLook(id: "quiet-background", name: "Quiet Background", target: .background,
                     adjustments: Adjustments([.exposure: -0.55, .saturation: -24, .clarity: -16])),
        AdaptiveLook(id: "deep-sky", name: "Deep Sky", target: .sky,
                     adjustments: Adjustments([.exposure: -0.4, .highlights: -36, .dehaze: 22, .saturation: 16, .temperature: -8])),
        AdaptiveLook(id: "golden-sky", name: "Golden Sky", target: .sky,
                     adjustments: Adjustments([.temperature: 42, .tint: 10, .vibrance: 22, .highlights: -18])),
        AdaptiveLook(id: "lush", name: "Lush Greens", target: .landscape(.vegetation),
                     adjustments: Adjustments([.shadows: 18, .vibrance: 26, .texture: 12])),
        AdaptiveLook(id: "crisp-peaks", name: "Crisp Peaks", target: .landscape(.mountains),
                     adjustments: Adjustments([.dehaze: 26, .clarity: 24, .contrast: 10])),
    ]
}
