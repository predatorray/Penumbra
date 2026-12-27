import Foundation

/// One entry in the stack: what was done, apart from everything before it.
struct EditStep: Codable, Equatable, Identifiable {
    var id = UUID()
    var label: String
    var edits: [Edit]

    /// The smart look this step stands for, as long as its mask was left alone.
    var smartLook: AdaptiveLook? {
        guard edits.count == 1, case .addMask(let mask) = edits[0] else { return nil }
        return LookLibrary.adaptive.first { $0.isUntouched(in: mask) }
    }

    /// A look, or None, was picked here and nothing was done to it since.
    fileprivate var isPickedLook: Bool {
        guard edits.count == 1, case .look(let look) = edits[0] else { return smartLook != nil }
        return look.map { $0.amount == 1 && $0.request == nil } ?? true
    }

    /// Whether a change is about nothing but what this step already changes. Written requests build on each other
    /// and always make a step of their own.
    fileprivate func takesIn(_ change: [Edit]) -> Bool {
        change.allSatisfy { edit in
            if case .describe = edit { return false }
            return edits.contains { $0.settles(edit) }
        }
    }

    /// Works a later change into this step.
    /// - Parameters:
    ///   - change: what is different now.
    ///   - before: the photo without this step.
    ///   - after: the photo with this step and the change.
    fileprivate mutating func take(in change: [Edit], from before: Recipe, to after: Recipe, isAbsolute: Bool, label: String) {
        let whole = Edit.list(from: before, to: after, isAbsolute: isAbsolute)
        func isTouched(_ edit: Edit) -> Bool { change.contains { Edit.covers($0.key, edit.key) || Edit.covers(edit.key, $0.key) } }
        // What was left alone stays as it was recorded. A slider pushed against its end shows less than how far it was moved.
        var kept = edits.filter { !isTouched($0) }, done: Set<String> = [], result: [Edit] = []
        for edit in whole where !done.contains(edit.key) {
            let same = isTouched(edit) ? [] : kept.filter { $0.key == edit.key }
            result += same.isEmpty ? [edit] : same
            if same.isEmpty { continue }
            kept.removeAll { $0.key == edit.key }
            done.insert(edit.key)
        }
        result += kept
        // A look has a say over the masks that came with it, so now and then more changes than was touched.
        edits = Edit.list(from: before.with(result), to: after).isEmpty ? result : whole
        if edits.allSatisfy({ edit in change.contains { Edit.covers($0.key, edit.key) } }) { self.label = label }
    }
}

private extension Recipe {
    func with(_ edits: [Edit]) -> Recipe { edits.reduce(into: self) { $1.apply(to: &$0) } }
}

/// Every edit to a photo in the order it was made. The photo can be shown as it was after any step, a step can be
/// adjusted or taken out, and the steps after it are then made again on top.
///
/// The steps are replayed into a `Recipe`, which is what gets rendered. Its order of operations is fixed, so a crop
/// still never moves a mask, whichever came first.
struct EditStack: Equatable {
    private(set) var steps: [EditStep] = []
    /// How many steps are applied to the photo on screen. 0 shows the original.
    private(set) var position = 0

    var isLatest: Bool { position == steps.count }
    /// The step whose result is on screen.
    var current: EditStep? { position > 0 ? steps[position - 1] : nil }

    /// The edit up to the current step.
    var recipe: Recipe { recipe(after: position) }
    /// The edit with every step in it.
    var finished: Recipe { recipe(after: steps.count) }

    func recipe(after count: Int) -> Recipe {
        steps.prefix(count).reduce(Recipe()) { $0.with($1.edits) }
    }

    /// Only the steps up to the current one.
    var shown: EditStack {
        var stack = self
        stack.steps.removeLast(steps.count - position)
        return stack
    }

    // MARK: Changing it

    mutating func go(to count: Int) { position = min(max(count, 0), steps.count) }
    mutating func goToLatest() { position = steps.count }

    /// Takes in a change to the photo on screen. More of what the current step does goes into that step. Anything
    /// else becomes a new step right after it, below the ones that follow.
    /// - Parameter isAbsolute: the sliders were set, not moved. See `Shift`.
    mutating func record(_ new: Recipe, as label: String, isAbsolute: Bool = false) {
        let change = Edit.list(from: recipe, to: new, isAbsolute: isAbsolute)
        guard !change.isEmpty else { return }
        guard let current, current.takesIn(change) else { return insert(change, as: label) }
        steps[position - 1].take(in: change, from: recipe(after: position - 1), to: new, isAbsolute: isAbsolute, label: label)
        // Back where it started, so there is nothing left to list.
        if steps[position - 1].edits.isEmpty { remove(current.id) }
    }

    /// Takes in a look picked from the list. It replaces one that was only just picked, so looks can be tried out one
    /// after another. A look that was adjusted since stays, and the new one becomes a step right after it.
    mutating func pickLook(_ label: String, _ change: (inout Recipe) -> Void) {
        let replaced = current.flatMap { $0.isPickedLook ? $0 : nil }
        let before = replaced == nil ? recipe : recipe(after: position - 1)
        var new = before
        change(&new)
        let edits = Edit.list(from: before, to: new)
        if let replaced {
            if edits.isEmpty { remove(replaced.id) } else { steps[position - 1] = EditStep(id: replaced.id, label: label, edits: edits) }
        } else if edits.contains(where: { if case .look(_?) = $0 { return true } else { return false } }) {
            insert(edits, as: label)
        } else {
            record(new, as: label)
        }
    }

    private mutating func insert(_ edits: [Edit], as label: String) {
        steps.insert(EditStep(label: label, edits: edits), at: position)
        position += 1
    }

    mutating func remove(_ id: UUID) {
        guard let index = steps.firstIndex(where: { $0.id == id }) else { return }
        steps.remove(at: index)
        if position > index { position -= 1 }
    }

    // MARK: Repairs

    /// A repair and the ones below it.
    struct Repair: Equatable {
        var heal: HealStroke
        var below: [HealStroke]
    }

    /// The first repair made over an earlier one that has since changed or gone. Its pixels have to be worked out again.
    func staleRepair(photo: Point) -> Repair? {
        repairs().first { $0.heal.basis != nil && $0.heal.basis != $0.heal.basis(in: $0.below, photo: photo) }
    }

    /// Swaps in the new pixels of a repair.
    mutating func update(_ old: HealStroke, to new: HealStroke) {
        for step in steps.indices {
            for index in steps[step].edits.indices {
                switch steps[step].edits[index] {
                case .addHeal(old): steps[step].edits[index] = .addHeal(new)
                case .replaceHeal(old): steps[step].edits[index] = .replaceHeal(new)
                default: break
                }
            }
        }
    }

    /// Takes repairs saved before this was recorded to be right as they are.
    mutating func recordMissingBases(photo: Point) {
        for repair in repairs() where repair.heal.basis == nil {
            var heal = repair.heal
            heal.basis = heal.basis(in: repair.below, photo: photo)
            update(repair.heal, to: heal)
        }
    }

    private func repairs() -> [Repair] {
        guard steps.contains(where: { $0.edits.contains { $0.heal != nil } }) else { return [] }
        var recipe = Recipe(), found: [Repair] = []
        for edit in steps.flatMap(\.edits) {
            edit.apply(to: &recipe)
            guard let heal = edit.heal, let index = recipe.heals.firstIndex(where: { $0.id == heal.id }) else { continue }
            found.append(Repair(heal: heal, below: Array(recipe.heals[..<index])))
        }
        return found
    }

    var referencedFiles: Set<String> { steps.reduce([]) { $1.edits.reduce($0) { $0.union($1.referencedFiles) } } }
}

// MARK: - Saving

extension EditStack: Codable {
    /// The recipe saved next to it has the finished edit, so steps that can't be read must not cost anyone a photo.
    init(from decoder: Decoder) throws {
        steps = (try? decoder.singleValueContainer().decode([EditStep].self)) ?? []
        position = steps.count
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(steps)
    }

    /// The saved stack, as long as it leads to the saved recipe. The recipe is what counts: edits made without steps,
    /// such as those from before there were any, are divided into one for each group of controls.
    /// - Parameter lookName: what the look in the recipe is called.
    init(_ saved: EditStack?, for recipe: Recipe, lookName: String? = nil) {
        if let saved, saved.finished == recipe {
            self = saved
            goToLatest()
            return
        }
        var groups: [String: Int] = [:]
        for edit in Edit.list(from: Recipe(), to: recipe) {
            let label = edit.group ?? lookName ?? "Look"
            switch edit {
            case .addMask, .addHeal, .addText:
                steps.append(EditStep(label: label, edits: [edit]))
            default:
                if let index = groups[label] { steps[index].edits.append(edit) } else {
                    groups[label] = steps.count
                    steps.append(EditStep(label: label, edits: [edit]))
                }
            }
        }
        goToLatest()
    }
}

private extension Edit {
    /// The group of controls an edit belongs to. Nil for the look.
    var group: String? {
        switch self {
        case .look, .lookAmount, .describe: return nil
        case .addMask(let mask): return mask.name
        case .removeMask, .mask: return "Mask"
        case .tone(let edit, _): return edit.panel?.title
        case .addHeal(let heal), .replaceHeal(let heal): return heal.mode.title
        case .removeHeal: return "Heal"
        case .redEye: return "Red Eye"
        case .blur: return Panel.blur.title
        case .turn, .frame: return "Crop"
        case .addText, .removeText, .text: return "Text"
        case .drawing: return "Draw"
        case .detail: return "Photo Info"
        }
    }
}

// MARK: - Showing it

extension ToneEdit {
    var param: Param? { if case .slider(let param, _) = self { return param } else { return nil } }

    var panel: Panel? {
        switch self {
        case .slider(let param, _): return Panel.allCases.first { $0.params.contains(param) }
        case .curve, .curves: return .curve
        case .band, .monochrome: return .mixer
        case .tint, .tintLuminance, .tintBlending, .tintBalance: return .grading
        }
    }
}

extension EditStep {
    var symbol: String {
        guard let first = edits.first else { return "slider.horizontal.3" }
        switch first {
        case .look, .lookAmount: return "camera.filters"
        case .describe: return "character.cursor.ibeam"
        case .tone(let edit, _):
            if edits.count > 1 { return "slider.horizontal.3" }
            return edit.param?.spec.symbol ?? edit.panel?.symbol ?? "slider.horizontal.3"
        case .addMask(let mask): return mask.components.first?.source.symbol ?? "circle.dashed.inset.filled"
        case .removeMask, .mask: return "circle.dashed.inset.filled"
        case .addHeal(let heal), .replaceHeal(let heal): return heal.mode.symbol
        case .removeHeal: return "bandage"
        case .redEye: return "eye"
        case .blur: return Panel.blur.symbol
        case .turn, .frame: return "crop.rotate"
        case .addText, .removeText, .text: return "textformat"
        case .drawing: return "pencil.tip"
        case .detail: return "info.circle"
        }
    }

    /// Where the control stands after this step, for steps that are about a single one.
    fileprivate func value(in recipe: Recipe) -> String? {
        func text(_ value: Double) -> String {
            let whole = Int(value.rounded())
            return whole > 0 ? "+\(whole)" : "\(whole)"
        }
        guard edits.count == 1 else { return nil }
        switch edits[0] {
        case .look(let look?) where look.amount != 1: return "\(Int((look.amount * 100).rounded()))"
        case .lookAmount(let amount): return "\(Int((amount * 100).rounded()))"
        case .tone(let edit, let id):
            guard let a = id == nil ? recipe.global : recipe.masks.first(where: { $0.id == id })?.adjustments else { return nil }
            switch edit {
            case .slider(let param, _): return param.format(a[param])
            case .band(let band, let part, _): return text(a.mixer[band][keyPath: part.path])
            case .tintLuminance(let zone, _): return text(a.grading[zone].luminance)
            default: return nil
            }
        case .blur(.amount(let amount)): return "\(Int(amount.rounded()))"
        case .frame(.straighten(let angle), _, _): return String(format: "%.1f°", angle)
        default: return nil
        }
    }
}

extension EditStack {
    /// A step as it is listed.
    struct Row: Equatable, Identifiable {
        let id: UUID
        /// Its place in the stack, from 1. Going there applies this step and the ones before it.
        let number: Int
        let title: String
        let symbol: String
        let value: String?
        /// The mask it works in.
        let mask: String?
        /// False when there is nothing left for it to change, such as after its mask was taken out.
        let hasEffect: Bool

        /// What the steps stand on. Not a step itself.
        static let original = Row(id: UUID(), number: 0, title: "Original", symbol: "photo", value: nil, mask: nil, hasEffect: true)
    }

    var rows: [Row] {
        var recipe = Recipe()
        return steps.enumerated().map { index, step in
            let before = recipe
            recipe = recipe.with(step.edits)
            let maskID = step.edits.first?.maskID
            return Row(id: step.id, number: index + 1, title: step.label, symbol: step.symbol, value: step.value(in: recipe),
                       mask: recipe.masks.first { $0.id == maskID }?.name, hasEffect: recipe != before)
        }
    }
}
