import Foundation

/// A plan as slider values, still without the detected masks it needs.
struct PlannedEdit: Equatable {
    struct AreaEdit: Equatable {
        var area: EditArea
        var adjustments: Adjustments
    }

    var name = ""
    var global = Adjustments()
    var areas: [AreaEdit] = []
    /// Strength of the lens blur, when one was asked for.
    var blur: Double?
    var straightens = false
    var fixesRedEye = false
    var aspect: (ratio: AspectRatio, landscape: Bool?)?

    static func == (a: Self, b: Self) -> Bool {
        a.name == b.name && a.global == b.global && a.areas == b.areas && a.blur == b.blur && a.straightens == b.straightens
            && a.fixesRedEye == b.fixesRedEye && a.aspect?.ratio == b.aspect?.ratio && a.aspect?.landscape == b.aspect?.landscape
    }

    var isEmpty: Bool {
        global.isNeutral && areas.allSatisfy(\.adjustments.isNeutral) && blur == nil && !straightens && !fixesRedEye && aspect == nil
    }

    /// - Parameter hues: the colors in the photo, from its `PhotoMeasure`.
    init(_ plan: EditPlan, extras: [EditReading.Extra] = [], hues: [HueBand: Double] = [:]) {
        name = plan.name.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        if let look = LookLibrary.builtIn.first(where: { $0.name == plan.look }) { global = look.adjustments }

        for step in plan.steps {
            let area = step.area ?? .photo, change = step.control.adjustments(level: step.amount.level)
            if area == .photo {
                global = global.adding(change)
            } else if let index = areas.firstIndex(where: { $0.area == area }) {
                areas[index].adjustments = areas[index].adjustments.adding(change)
            } else {
                areas.append(AreaEdit(area: area, adjustments: change))
            }
        }
        for index in areas.indices { areas[index].adjustments.reset(Param.allCases.filter { !$0.spec.maskable }) }

        for step in plan.colors ?? [] {
            let band = step.color.band.present(in: hues)
            global.mixer[band] = global.mixer[band].applying(step.change, in: band)
        }
        for tint in plan.tints ?? [] {
            global.grading[tint.tones] = GradeWheel(hue: tint.color.band.hueAngle, saturation: 22, luminance: global.grading[tint.tones].luminance)
        }
        for extra in extras {
            switch extra {
            case .blackAndWhite: global.isMonochrome = true
            case .blur: blur = 55
            case .straighten: straightens = true
            case .redEye: fixesRedEye = true
            case .square: aspect = (.square, nil)
            case .portrait: aspect = (.fourFive, false)
            case .tall: aspect = (.nineSixteen, false)
            case .wide: aspect = (.nineSixteen, true)
            }
        }
    }
}

extension EditPlan.Control {
    /// The slider behind each word and how far it goes at "more". Picked so that one step is plain to see
    /// and three at full strength still look like a photo.
    private var slider: (param: Param, amount: Double)? {
        switch self {
        case .brightness: return (.exposure, 0.55)
        case .contrast: return (.contrast, 22)
        case .highlights: return (.highlights, 35)
        case .shadows: return (.shadows, 32)
        case .whites: return (.whites, 22)
        case .blacks: return (.blacks, 22)
        case .warmth: return (.temperature, 20)
        case .pink: return (.tint, 16)
        case .vibrance: return (.vibrance, 28)
        case .saturation: return (.saturation, 22)
        case .clarity: return (.clarity, 22)
        case .texture: return (.texture, 26)
        // To a small model "dehaze" and "noise reduction" say the opposite of what they do, so it is told
        // about the haze and the noise instead.
        case .haze: return (.dehaze, -26)
        case .drama: return (.drama, 40)
        case .glow: return (.glow, 24)
        case .vignette: return (.vignette, -26)
        case .grain: return (.grain, 26)
        case .sharpness: return (.sharpness, 40)
        case .noise: return (.noiseReduction, -45)
        case .fade: return nil
        }
    }

    /// - Parameter level: -3 to 3.
    func adjustments(level: Double) -> Adjustments {
        if self == .noise, level > 0 { return Self.grain.adjustments(level: level) }
        var result = Adjustments()
        // Steps feel even when each is a bit under twice the last.
        let share = [0, 0.5, 1, 1.8][Int(min(abs(level), 3))] * (level < 0 ? -1 : 1)
        if let slider {
            result[slider.param] = slider.amount * share
        } else if share > 0 {
            result.curves.luma = ToneCurve([Point(0, 0.07 * share), Point(0.3, 0.3 + 0.02 * share), Point(0.75, 0.755), Point(1, 1 - 0.04 * share)])
        }
        if self == .noise { result[.colorNoise] = result[.noiseReduction] }
        return result
    }
}

extension BandShift {
    func applying(_ change: EditPlan.ColorChange, in band: HueBand) -> BandShift {
        var result = self
        switch change {
        case .vivid: result.saturation += 35
        case .muted: result.saturation -= 45
        case .brighter: result.luminance += 30
        case .darker: result.luminance -= 30
        case .red, .orange, .yellow, .green, .teal, .blue, .purple, .pink:
            let target = ColorName(rawValue: change.rawValue.replacingOccurrences(of: "toward ", with: ""))!.band
            // The mixer turns a band by 32 degrees at most.
            result.hue += min(max(HueBand.turn(from: band.hueAngle, to: target.hueAngle) / 32 * 100, -80), 80)
        }
        result.hue = min(max(result.hue, -100), 100)
        result.saturation = min(max(result.saturation, -100), 100)
        result.luminance = min(max(result.luminance, -100), 100)
        return result
    }
}

extension Recipe {
    /// Turns the look's current strength into its full strength, ready for more to go on top.
    mutating func settleLookAmount() {
        guard let old = look, old.amount != 1 else { return }
        look?.adjustments = old.adjustments.scaled(by: old.amount)
        look?.amount = 1
        for index in masks.indices where old.request?.maskIDs.contains(masks[index].id) == true {
            masks[index].adjustments = masks[index].effective
            masks[index].amount = 1
        }
    }

    /// Puts what a request asked for on top of the look in use.
    mutating func addToLook(_ addition: LookAddition) {
        settleLookAmount()
        var request = look?.request ?? LookRequest(words: [], name: "")
        if let look, look.request == nil {
            request.words = [LookLibrary.builtIn.first { $0.id == look.id }?.name ?? addition.baseName ?? "Look"]
        }
        request.words.append(addition.words)
        request.name = addition.name
        request.maskIDs += addition.maskIDs
        request.latest = addition
        look = AppliedLook(id: LookRequest.lookID, adjustments: (look?.adjustments ?? Adjustments()).adding(addition.adjustments), request: request)
    }

    /// Makes a planned edit on top of the look in use. Light and color go into the look slot. Cropping, blur and
    /// red eyes are edits of their own, which leave the look alone and stay when it goes.
    /// - Parameters:
    ///   - lookName: what the look in use is called.
    ///   - startingOver: drops the look in use first.
    ///   - found: the planned areas that were found in the photo, ready to use.
    ///   - angle: degrees that level the horizon, when that was asked for and there is one.
    mutating func add(_ planned: PlannedEdit, words: String, to lookName: String? = nil, startingOver: Bool = false, found: [Mask] = [],
                      angle: Double? = nil, canBlur: Bool = false, source size: Point) {
        if startingOver { setLook(nil) }
        if !planned.global.isNeutral || !found.isEmpty {
            addToLook(LookAddition(words: words, name: planned.name.isEmpty ? words : planned.name, adjustments: planned.global,
                                   maskIDs: found.map(\.id), baseName: look == nil ? nil : lookName))
            masks += found
        }
        if let strength = planned.blur, canBlur, !blur.isEnabled { blur = LensBlur(isEnabled: true, amount: strength) }
        if planned.fixesRedEye { fixesRedEye = true }
        if let angle { geometry.straighten = min(max(geometry.isFlipped ? -angle : angle, -45), 45) }
        if let aspect = planned.aspect {
            let oriented = geometry.orientedSize(size)
            geometry.aspect = aspect.ratio
            if let ratio = aspect.ratio.ratio(for: oriented, landscape: aspect.landscape ?? (oriented.x >= oriented.y)) {
                geometry.crop = geometry.largestCrop(source: size, ratio: ratio)
            }
        }
    }
}
