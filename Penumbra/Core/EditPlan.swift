import Foundation

// A written request goes through a small language model twice: once to understand it, once to choose settings.
// Each step has its own short form to fill in, and the second form only offers what the first one found a use
// for. The fewer ways there are to go wrong, the better a small model does. Raw values are the exact words the
// model reads and writes; `PlannedEdit` turns them into slider values.

enum EditArea: String, Codable, CaseIterable {
    case photo = "whole photo", subject, background, sky, mountains, vegetation, water, ground, architecture, people
}

/// The bands of the color mixer, by the names people use.
enum ColorName: String, Codable, CaseIterable {
    case red, orange, yellow, green, teal, blue, purple, pink
    var band: HueBand { HueBand(rawValue: Self.allCases.firstIndex(of: self)!)! }
}

/// What a request asks for.
struct EditReading: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        /// The last two leave no settings to choose: all of it is in `extras` or in `cannot`.
        case adjust, style, tool, impossible
    }

    /// Changes that are a matter of yes or no.
    enum Extra: String, Codable, CaseIterable {
        case blackAndWhite = "black and white", blur = "blur background", straighten
        case redEye = "fix red eyes", square = "crop square", portrait = "crop 4:5", tall = "crop 9:16", wide = "crop 16:9"
    }

    /// Things people ask for that the sliders cannot do.
    enum Limit: String, Codable, CaseIterable {
        case removing = "remove an object", adding = "add an object", reshaping = "change a face or body"
        case replacing = "replace the background", writing = "write text"
    }

    /// Said first, so the choices after it follow from an understanding of the request.
    var wish = ""
    var kind = Kind.adjust
    var areas: [EditArea] = []
    var colors: [ColorName] = []
    var extras: [Extra] = []
    var cannot: [Limit] = []

    /// A small model sometimes writes down the right wish and then ticks no box for it, or the box next to it.
    /// It words the wish in English whatever the request was in, so a few phrases are enough to notice.
    mutating func tickWhatItWished() {
        let wish = wish.lowercased()
        func says(_ phrases: String...) -> Bool { phrases.contains(where: wish.contains) }
        if says("black and white", "black-and-white", "monochrome", "grayscale", "shades of gray") { tick(.blackAndWhite) }
        if says("blurred background", "blurry background") { tick(.blur) }
        if says("level horizon") { tick(.straighten) }
        if says("crop"), says("square") {
            extras.removeAll { [.portrait, .tall, .wide].contains($0) }
            tick(.square)
        }
    }

    private mutating func tick(_ extra: Extra) {
        if !extras.contains(extra) { extras.append(extra) }
    }

    /// Whether there is anything to set. A tool the model speaks of but doesn't name may well be a slider.
    var needsSettings: Bool {
        switch kind {
        case .adjust, .style: return true
        case .tool: return extras.isEmpty
        case .impossible: return false
        }
    }

    /// - Parameter areas: what this photo has, so the model cannot pick a sky that is not there. With nothing
    ///   found the whole photo is the one choice, because a choice needs at least one.
    static func form(areas: [EditArea]) -> PlanSchema {
        .object([
            .init("wish", "how the photo should look afterwards", .text),
            .init("kind", "", .choice(Kind.allCases.map(\.rawValue))),
            .init("areas", "parts of the photo it points at", .list(.choice((areas.isEmpty ? [.photo] : areas).map(\.rawValue)), upTo: 2)),
            .init("colors", "colors it points at", .list(.choice(ColorName.allCases.map(\.rawValue)), upTo: 2)),
            .init("extras", "tools it asks for", .list(.choice(Extra.allCases.map(\.rawValue)), upTo: 2)),
            .init("cannot", "impossible things it asks for", .list(.choice(Limit.allCases.map(\.rawValue)), upTo: 2)),
        ])
    }
}

/// The settings that answer a request.
struct EditPlan: Codable, Equatable {
    enum Control: String, Codable, CaseIterable {
        case brightness, contrast, highlights, shadows, whites, blacks
        case warmth, pink, vibrance, saturation
        case clarity, texture, haze, drama, glow, fade, vignette, grain, noise, sharpness
    }

    enum Amount: String, Codable, CaseIterable {
        case muchLess = "much less", less, slightlyLess = "slightly less"
        case slightlyMore = "slightly more", more, muchMore = "much more"

        /// -3 to 3.
        var level: Double { [-3, -2, -1, 1, 2, 3][Self.allCases.firstIndex(of: self)!] }
    }

    enum ColorChange: String, Codable, CaseIterable {
        case vivid = "more vivid", muted = "more muted", brighter, darker
        case red = "toward red", orange = "toward orange", yellow = "toward yellow", green = "toward green"
        case teal = "toward teal", blue = "toward blue", purple = "toward purple", pink = "toward pink"
    }

    struct Step: Codable, Equatable {
        var area: EditArea?
        var control: Control
        var amount: Amount
    }

    struct ColorStep: Codable, Equatable {
        var color: ColorName
        var change: ColorChange
    }

    struct Tint: Codable, Equatable {
        var tones: GradeZone
        var color: ColorName
    }

    /// Name of a built-in look to start from.
    var look: String?
    var steps: [Step] = []
    var colors: [ColorStep]?
    var tints: [Tint]?
    var name = ""

    /// Offers only what the reading found a use for.
    static func form(for reading: EditReading) -> PlanSchema {
        var step: [PlanSchema.Field] = [
            .init("control", "", .choice(Control.allCases.map(\.rawValue))),
            .init("amount", "", .choice(Amount.allCases.map(\.rawValue))),
        ]
        let areas = reading.areas.filter { $0 != .photo }
        if !areas.isEmpty { step.insert(.init("area", "", .choice(([.photo] + areas).map(\.rawValue))), at: 0) }
        let colors = PlanSchema.choice(ColorName.allCases.map(\.rawValue))

        var fields: [PlanSchema.Field] = []
        if reading.kind == .style { fields.append(.init("look", "closest ready-made look", .choice(LookLibrary.builtIn.map(\.name)))) }
        if !reading.colors.isEmpty {
            fields.append(.init("colors", "changes to one color only", .list(.object([
                .init("color", "", .choice(reading.colors.map(\.rawValue))),
                .init("change", "", .choice(ColorChange.allCases.map(\.rawValue))),
            ]), upTo: 3)))
        }
        fields.append(.init("steps", "settings to change", .list(.object(step), upTo: 3)))
        if reading.kind == .style {
            fields.append(.init("tints", "color washed over dark or bright parts", .list(.object([
                .init("tones", "", .choice([GradeZone.shadows, .midtones, .highlights].map(\.rawValue))),
                .init("color", "", colors),
            ]), upTo: 2)))
        }
        fields.append(.init("name", "a name for the result, one to three words", .text))
        return .object(fields)
    }
}
