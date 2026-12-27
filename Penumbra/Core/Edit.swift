import Foundation

/// One thing a step changed. It can be made again after the edits before it have changed, so it keeps what it
/// did and not what the photo looked like. An edit to something that is no longer there does nothing.
///
/// Light and color sliders add up. Everything else is a choice, such as a crop or a curve, where the last one counts.
enum Edit: Codable, Equatable {
    case look(AppliedLook?)
    case lookAmount(Double)
    /// A written request, on top of whatever look is in use.
    case describe(LookAddition)
    /// Light and color, of the photo or of one mask.
    case tone(ToneEdit, mask: UUID?)
    case addMask(Mask)
    case removeMask(UUID)
    case mask(UUID, MaskPart)
    case addHeal(HealStroke)
    case removeHeal(UUID)
    case replaceHeal(HealStroke)
    case redEye(Bool)
    case blur(BlurPart)
    case turn(quarters: Int, flips: Bool)
    /// Cropping belongs to the way the photo was turned at the time, which is kept with it.
    case frame(FramePart, quarters: Int, isFlipped: Bool)
    case addText(TextItem)
    case removeText(UUID)
    case text(UUID, TextPart)
    case drawing(Data?, width: Double)
    case detail(DetailChange)
}

/// How far a slider moved. Without `from` it is put at `to` wherever it was, as Auto and a reset do.
struct Shift: Codable, Equatable {
    var from: Double?
    var to: Double

    func applied(to value: Double) -> Double {
        guard let from, from != value else { return to }
        return value + to - from
    }
}

enum ToneEdit: Codable, Equatable {
    enum BandPart: String, Codable, CaseIterable {
        case hue, saturation, luminance

        var path: WritableKeyPath<BandShift, Double> {
            switch self {
            case .hue: return \.hue
            case .saturation: return \.saturation
            case .luminance: return \.luminance
            }
        }
    }

    case slider(Param, Shift)
    case curve(CurveChannel, ToneCurve)
    case curves(ToneCurves)
    case band(HueBand, BandPart, Shift)
    case monochrome(Bool)
    case tint(GradeZone, hue: Double, saturation: Double)
    case tintLuminance(GradeZone, Shift)
    case tintBlending(Double)
    case tintBalance(Double)
}

enum MaskPart: Codable, Equatable {
    case name(String)
    case inverted(Bool)
    case enabled(Bool)
    case amount(Double)
    case add(MaskComponent)
    case remove(UUID)
    case combine(UUID, MaskOp)
    case invert(UUID, Bool)
    /// Painted on top of what was there.
    case paint(UUID, [BrushStroke])
    case source(UUID, from: MaskSource, to: MaskSource)
}

enum BlurPart: Codable, Equatable {
    case isEnabled(Bool), amount(Double), focus(Double), range(Double)
}

enum FramePart: Codable, Equatable {
    case straighten(Double), vertical(Double), horizontal(Double), aspect(AspectRatio), crop(CropBox?)
}

enum TextPart: Codable, Equatable {
    case words(String), position(Point), size(Double), serif(Bool), bold(Bool), color(SIMD3<Double>)
}

// MARK: - Making an edit again

extension Edit {
    func apply(to recipe: inout Recipe) {
        switch self {
        case .look(let look): recipe.setLook(look)
        case .lookAmount(let amount): recipe.setLookAmount(amount)
        case .describe(let addition): recipe.addToLook(addition)
        case .tone(let edit, mask: nil): edit.apply(to: &recipe.global)
        case .tone(let edit, mask: let id?): recipe.masks.change(id) { edit.apply(to: &$0.adjustments) }
        case .addMask(let mask): recipe.masks.append(mask)
        case .removeMask(let id): recipe.masks.removeAll { $0.id == id }
        case .mask(let id, let part): recipe.masks.change(id) { part.apply(to: &$0) }
        case .addHeal(let heal): recipe.heals.append(heal)
        case .removeHeal(let id): recipe.heals.removeAll { $0.id == id }
        case .replaceHeal(let heal): recipe.heals.change(heal.id) { $0 = heal }
        case .redEye(let isOn): recipe.fixesRedEye = isOn
        case .blur(let part):
            switch part {
            case .isEnabled(let isOn): recipe.blur.isEnabled = isOn
            case .amount(let v): recipe.blur.amount = v
            case .focus(let v): recipe.blur.focus = v
            case .range(let v): recipe.blur.range = v
            }
        case .turn(let quarters, let flips): recipe.geometry.turn(quarters: quarters, flips: flips)
        case .frame(let part, let quarters, let isFlipped):
            recipe.geometry.whileTurned(quarters: quarters, isFlipped: isFlipped) { geometry in
                switch part {
                case .straighten(let v): geometry.straighten = v
                case .vertical(let v): geometry.vertical = v
                case .horizontal(let v): geometry.horizontal = v
                case .aspect(let v): geometry.aspect = v
                case .crop(let v): geometry.crop = v
                }
            }
        case .addText(let item): recipe.markup.texts.append(item)
        case .removeText(let id): recipe.markup.texts.removeAll { $0.id == id }
        case .text(let id, let part):
            recipe.markup.texts.change(id) { item in
                switch part {
                case .words(let v): item.text = v
                case .position(let v): item.position = v
                case .size(let v): item.size = v
                case .serif(let v): item.isSerif = v
                case .bold(let v): item.isBold = v
                case .color(let v): item.color = v
                }
            }
        case .drawing(let data, let width):
            recipe.markup.drawing = data
            recipe.markup.drawingWidth = width
        case .detail(let change): recipe.details.apply(change)
        }
    }
}

extension ToneEdit {
    func apply(to a: inout Adjustments) {
        switch self {
        case .slider(let param, let shift): a[param] = shift.applied(to: a[param])
        case .curve(let channel, let curve): a.curves[channel] = curve
        case .curves(let curves): a.curves = curves
        case .band(let band, let part, let shift):
            a.mixer[band][keyPath: part.path] = min(max(shift.applied(to: a.mixer[band][keyPath: part.path]), -100), 100)
        case .monochrome(let isOn): a.isMonochrome = isOn
        case .tint(let zone, let hue, let saturation):
            a.grading[zone].hue = hue
            a.grading[zone].saturation = saturation
        case .tintLuminance(let zone, let shift):
            a.grading[zone].luminance = min(max(shift.applied(to: a.grading[zone].luminance), -100), 100)
        case .tintBlending(let v): a.grading.blending = v
        case .tintBalance(let v): a.grading.balance = v
        }
    }
}

extension MaskPart {
    func apply(to mask: inout Mask) {
        switch self {
        case .name(let v): mask.name = v
        case .inverted(let v): mask.isInverted = v
        case .enabled(let v): mask.isEnabled = v
        case .amount(let v): mask.amount = v
        case .add(let component): mask.components.append(component)
        case .remove(let id): mask.components.removeAll { $0.id == id }
        case .combine(let id, let op): mask.components.change(id) { $0.op = op }
        case .invert(let id, let v): mask.components.change(id) { $0.isInverted = v }
        case .paint(let id, let added):
            mask.components.change(id) { if case .brush(let strokes) = $0.source { $0.source = .brush(strokes + added) } }
        case .source(let id, let from, let to): mask.components.change(id) { $0.source.change(from: from, to: to) }
        }
    }
}

extension MaskSource {
    /// Takes over what differs between `from` and `to`, and leaves the rest the way it is here.
    mutating func change(from: MaskSource, to: MaskSource) {
        func carry<T, V: Equatable>(_ old: T, _ new: T, _ value: inout T, _ paths: [WritableKeyPath<T, V>]) {
            for path in paths where old[keyPath: path] != new[keyPath: path] { value[keyPath: path] = new[keyPath: path] }
        }
        switch (self, from, to) {
        case (.linear(var now), .linear(let a), .linear(let b)):
            carry(a, b, &now, [\.start, \.end])
            self = .linear(now)
        case (.radial(var now), .radial(let a), .radial(let b)):
            carry(a, b, &now, [\.center])
            carry(a, b, &now, [\.radiusX, \.radiusY, \.angle, \.feather])
            self = .radial(now)
        case (.color(var now), .color(let a), .color(let b)):
            carry(a, b, &now, [\.samples])
            carry(a, b, &now, [\.tolerance])
            self = .color(now)
        case (.luminance(var now), .luminance(let a), .luminance(let b)):
            carry(a, b, &now, [\.low, \.high, \.softness])
            self = .luminance(now)
        case (.depth(var now), .depth(let a), .depth(let b)):
            carry(a, b, &now, [\.low, \.high, \.softness])
            self = .depth(now)
        default:
            self = to
        }
    }
}

private extension Array where Element: Identifiable {
    mutating func change(_ id: Element.ID, _ body: (inout Element) -> Void) {
        if let index = firstIndex(where: { $0.id == id }) { body(&self[index]) }
    }
}

// MARK: - Finding out what changed

extension Edit {
    /// The edits that lead from one recipe to another.
    /// - Parameter isAbsolute: the sliders were set, not moved. See `Shift`.
    static func list(from old: Recipe, to new: Recipe, isAbsolute: Bool = false) -> [Edit] {
        guard old != new else { return [] }
        // Some edits have more than one effect, such as a look that takes its masks along. Making each one on a
        // copy as it is found leaves only what is still missing.
        var now = old, edits: [Edit] = []
        func add(_ edit: Edit) {
            edit.apply(to: &now)
            edits.append(edit)
        }

        if let look = new.look, look != now.look {
            if let addition = look.request?.latest, !isAbsolute {
                var trial = now
                trial.addToLook(addition)
                trial.look?.amount = look.amount
                if trial.look == look { add(.describe(addition)) }
            }
            var faded = now.look
            faded?.amount = look.amount
            if now.look != look, faded == look { add(.lookAmount(look.amount)) }
        }
        if now.look != new.look { add(.look(new.look)) }

        for edit in ToneEdit.list(from: now.global, to: new.global, isAbsolute: isAbsolute) { add(.tone(edit, mask: nil)) }

        for mask in now.masks where !new.masks.contains(where: { $0.id == mask.id }) { add(.removeMask(mask.id)) }
        for mask in new.masks {
            guard let before = now.masks.first(where: { $0.id == mask.id }) else {
                add(.addMask(mask))
                continue
            }
            for part in MaskPart.list(from: before, to: mask) { add(.mask(mask.id, part)) }
            for edit in ToneEdit.list(from: before.adjustments, to: mask.adjustments, isAbsolute: isAbsolute) { add(.tone(edit, mask: mask.id)) }
        }

        for heal in now.heals where !new.heals.contains(where: { $0.id == heal.id }) { add(.removeHeal(heal.id)) }
        for heal in new.heals {
            let before = now.heals.first { $0.id == heal.id }
            if before == nil { add(.addHeal(heal)) } else if before != heal { add(.replaceHeal(heal)) }
        }
        if now.fixesRedEye != new.fixesRedEye { add(.redEye(new.fixesRedEye)) }

        if now.blur.isEnabled != new.blur.isEnabled { add(.blur(.isEnabled(new.blur.isEnabled))) }
        if now.blur.amount != new.blur.amount { add(.blur(.amount(new.blur.amount))) }
        if now.blur.focus != new.blur.focus { add(.blur(.focus(new.blur.focus))) }
        if now.blur.range != new.blur.range { add(.blur(.range(new.blur.range))) }

        let turn = now.geometry.turn(toMatch: new.geometry)
        if turn.quarters != 0 || turn.flips { add(.turn(quarters: turn.quarters, flips: turn.flips)) }
        for part in FramePart.list(from: now.geometry, to: new.geometry) {
            add(.frame(part, quarters: new.geometry.quarterTurns, isFlipped: new.geometry.isFlipped))
        }

        for item in now.markup.texts where !new.markup.texts.contains(where: { $0.id == item.id }) { add(.removeText(item.id)) }
        for item in new.markup.texts {
            if let before = now.markup.texts.first(where: { $0.id == item.id }) {
                for part in TextPart.list(from: before, to: item) { add(.text(item.id, part)) }
            } else {
                add(.addText(item))
            }
        }
        if now.markup.drawing != new.markup.drawing || now.markup.drawingWidth != new.markup.drawingWidth {
            add(.drawing(new.markup.drawing, width: new.markup.drawingWidth))
        }
        for change in new.details.changes(since: now.details) { add(.detail(change)) }
        return edits
    }
}

extension ToneEdit {
    static func list(from old: Adjustments, to new: Adjustments, isAbsolute: Bool) -> [ToneEdit] {
        guard old != new else { return [] }
        // Turning something off means off, however far it was turned before.
        func shift(_ from: Double, _ to: Double, neutral: Double = 0) -> Shift { Shift(from: isAbsolute || to == neutral ? nil : from, to: to) }
        var edits: [ToneEdit] = []
        for param in Param.allCases where old[param] != new[param] {
            let spec = param.spec
            // The controls that shape another one don't add up between a look and the sliders, nor here.
            edits.append(.slider(param, spec.parent == nil ? shift(old[param], new[param], neutral: spec.neutral) : Shift(to: new[param])))
        }
        var curves = old.curves
        for channel in CurveChannel.allCases where curves[channel] != new.curves[channel] {
            curves[channel] = new.curves[channel]
            edits.append(.curve(channel, new.curves[channel]))
        }
        if curves != new.curves { edits.append(.curves(new.curves)) }
        for band in HueBand.allCases {
            for part in BandPart.allCases {
                let from = old.mixer[band][keyPath: part.path], to = new.mixer[band][keyPath: part.path]
                if from != to { edits.append(.band(band, part, shift(from, to))) }
            }
        }
        if old.isMonochrome != new.isMonochrome { edits.append(.monochrome(new.isMonochrome)) }
        for zone in GradeZone.allCases {
            let from = old.grading[zone], to = new.grading[zone]
            if from.hue != to.hue || from.saturation != to.saturation { edits.append(.tint(zone, hue: to.hue, saturation: to.saturation)) }
            if from.luminance != to.luminance { edits.append(.tintLuminance(zone, shift(from.luminance, to.luminance))) }
        }
        if old.grading.blending != new.grading.blending { edits.append(.tintBlending(new.grading.blending)) }
        if old.grading.balance != new.grading.balance { edits.append(.tintBalance(new.grading.balance)) }
        return edits
    }
}

private extension MaskPart {
    static func list(from old: Mask, to new: Mask) -> [MaskPart] {
        guard old != new else { return [] }
        var parts: [MaskPart] = []
        if old.name != new.name { parts.append(.name(new.name)) }
        if old.isInverted != new.isInverted { parts.append(.inverted(new.isInverted)) }
        if old.isEnabled != new.isEnabled { parts.append(.enabled(new.isEnabled)) }
        if old.amount != new.amount { parts.append(.amount(new.amount)) }
        for component in old.components where !new.components.contains(where: { $0.id == component.id }) { parts.append(.remove(component.id)) }
        for component in new.components {
            guard let before = old.components.first(where: { $0.id == component.id }) else {
                parts.append(.add(component))
                continue
            }
            if before.op != component.op { parts.append(.combine(component.id, component.op)) }
            if before.isInverted != component.isInverted { parts.append(.invert(component.id, component.isInverted)) }
            if before.source == component.source { continue }
            if case .brush(let a) = before.source, case .brush(let b) = component.source, b.starts(with: a) {
                parts.append(.paint(component.id, Array(b.dropFirst(a.count))))
            } else {
                parts.append(.source(component.id, from: before.source, to: component.source))
            }
        }
        return parts
    }
}

private extension FramePart {
    /// Both have to be turned the same way.
    static func list(from old: GeometryEdit, to new: GeometryEdit) -> [FramePart] {
        var parts: [FramePart] = []
        if old.straighten != new.straighten { parts.append(.straighten(new.straighten)) }
        if old.vertical != new.vertical { parts.append(.vertical(new.vertical)) }
        if old.horizontal != new.horizontal { parts.append(.horizontal(new.horizontal)) }
        if old.aspect != new.aspect { parts.append(.aspect(new.aspect)) }
        // Turning a crop there and back leaves rounding errors, which are no edit.
        let isSame: Bool
        if let a = old.crop, let b = new.crop {
            let d = a.center - b.center, e = a.size - b.size
            isSame = max(abs(d.x), abs(d.y), abs(e.x), abs(e.y)) < 1e-9
        } else {
            isSame = old.crop == new.crop
        }
        if !isSame { parts.append(.crop(new.crop)) }
        return parts
    }
}

private extension TextPart {
    static func list(from old: TextItem, to new: TextItem) -> [TextPart] {
        var parts: [TextPart] = []
        if old.text != new.text { parts.append(.words(new.text)) }
        if old.position != new.position { parts.append(.position(new.position)) }
        if old.size != new.size { parts.append(.size(new.size)) }
        if old.isSerif != new.isSerif { parts.append(.serif(new.isSerif)) }
        if old.isBold != new.isBold { parts.append(.bold(new.isBold)) }
        if old.color != new.color { parts.append(.color(new.color)) }
        return parts
    }
}

// MARK: - What an edit is about

extension Edit {
    /// The control behind an edit, from the general to the particular: "mask-1/exposure" is a slider inside
    /// "mask-1", which stands for all of that mask.
    var key: String {
        switch self {
        case .look, .describe: return "look"
        case .lookAmount: return "look/amount"
        case .tone(let edit, mask: nil): return edit.key
        case .tone(let edit, mask: let id?): return "mask-\(id)/\(edit.key)"
        case .addMask(let mask): return "mask-\(mask.id)"
        case .removeMask(let id): return "mask-\(id)"
        case .mask(let id, let part): return "mask-\(id)/\(part.key)"
        case .addHeal(let heal): return "heal-\(heal.id)"
        case .removeHeal(let id): return "heal-\(id)"
        case .replaceHeal(let heal): return "heal-\(heal.id)/source"
        case .redEye: return "red-eye"
        case .blur(.isEnabled): return "blur"
        case .blur(.amount): return "blur/amount"
        case .blur(.focus): return "blur/focus"
        case .blur(.range): return "blur/range"
        case .turn: return "turn"
        case .frame(.straighten, _, _): return "straighten"
        case .frame(.vertical, _, _): return "vertical"
        case .frame(.horizontal, _, _): return "horizontal"
        case .frame(.aspect, _, _), .frame(.crop, _, _): return "crop"
        case .addText(let item): return "text-\(item.id)"
        case .removeText(let id): return "text-\(id)"
        case .text(let id, let part): return "text-\(id)/\(part.key)"
        case .drawing: return "drawing"
        case .detail: return "details"
        }
    }

    /// Whether one key stands for the other or for something that includes it.
    static func covers(_ outer: String, _ inner: String) -> Bool { inner == outer || inner.hasPrefix(outer + "/") }

    /// Whether another edit only changes what this one already decided.
    func settles(_ other: Edit) -> Bool {
        // A new mask does nothing yet, so what it then does to the photo is news. Unless it came with that already set.
        if case .addMask(let mask) = self, case .tone(let edit, mask: mask.id) = other {
            return ToneEdit.list(from: Adjustments(), to: mask.adjustments, isAbsolute: true).contains { Edit.covers($0.key, edit.key) }
        }
        return Edit.covers(key, other.key)
    }

    /// The mask an edit works on, when it is one that was there before.
    var maskID: UUID? {
        switch self {
        case .tone(_, let id): return id
        case .mask(let id, _): return id
        default: return nil
        }
    }

    /// The repaired area an edit puts into the photo.
    var heal: HealStroke? {
        switch self {
        case .addHeal(let heal), .replaceHeal(let heal): return heal
        default: return nil
        }
    }

    /// Files this edit needs alongside it.
    var referencedFiles: Set<String> {
        switch self {
        case .addMask(let mask): return mask.referencedFiles
        case .mask(_, .add(let component)): return component.source.referencedFiles
        case .mask(_, .source(_, let from, let to)): return from.referencedFiles.union(to.referencedFiles)
        default: return heal?.referencedFiles ?? []
        }
    }
}

private extension ToneEdit {
    var key: String {
        switch self {
        case .slider(let param, _): return param.rawValue
        case .curve(let channel, _): return "curve/\(channel.rawValue)"
        case .curves: return "curve"
        case .band(let band, let part, _): return "mixer-\(band)-\(part.rawValue)"
        case .monochrome: return "monochrome"
        case .tint(let zone, _, _): return "grading-\(zone.rawValue)"
        case .tintLuminance(let zone, _): return "grading-\(zone.rawValue)-luminance"
        case .tintBlending: return "grading-blending"
        case .tintBalance: return "grading-balance"
        }
    }
}

private extension MaskPart {
    var key: String {
        switch self {
        case .name: return "name"
        case .inverted: return "inverted"
        case .enabled: return "enabled"
        case .amount: return "amount"
        case .add(let component): return "part-\(component.id)"
        case .remove(let id): return "part-\(id)"
        case .combine(let id, _): return "part-\(id)/combine"
        case .invert(let id, _): return "part-\(id)/invert"
        case .paint(let id, _), .source(let id, _, _): return "part-\(id)/source"
        }
    }
}

private extension TextPart {
    var key: String {
        switch self {
        case .words: return "words"
        case .position: return "position"
        case .size: return "size"
        case .serif, .bold, .color: return "style"
        }
    }
}
