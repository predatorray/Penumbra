import CoreImage
import Observation
import SwiftUI
import UIKit

enum Tool: String, CaseIterable, Identifiable {
    case looks, adjust, crop, heal, mask, markup

    var id: String { rawValue }
    var title: String { self == .markup ? "Text & Draw" : rawValue.capitalized }

    var symbol: String {
        switch self {
        case .looks: return "camera.filters"
        case .adjust: return "slider.horizontal.3"
        case .crop: return "crop.rotate"
        case .heal: return "bandage"
        case .mask: return "circle.dashed.inset.filled"
        case .markup: return "pencil.tip"
        }
    }
}

/// A selection the user can ask for.
enum SelectionKind: Hashable {
    case subject, background, sky, object
    case person(Int)
    case area(LandscapeClass)
    case brush, linear, radial, color, luminance, depth
}

extension EditArea {
    var selection: SelectionKind {
        switch self {
        case .photo, .subject: return .subject
        case .background: return .background
        default: return LandscapeClass(rawValue: rawValue).map { $0 == .sky ? .sky : .area($0) } ?? .subject
        }
    }
}

extension EditReading.Limit {
    /// Where to go instead.
    var advice: String {
        switch self {
        case .removing: return "Looks can't take things out. Use Heal to erase something."
        case .adding: return "Looks can't add things to a photo."
        case .reshaping: return "Looks can't change faces or bodies."
        case .replacing: return "Looks can't swap the background."
        case .writing: return "Use Text & Draw to put words on a photo."
        }
    }
}

/// What a touch on the photo does right now.
enum CanvasInteraction: Equatable {
    case none, scrub, paintMask, paintHeal, pickObject, eraseObject, pickColor, pickWhite
    var usesBrush: Bool { self == .paintMask || self == .paintHeal }
}

@MainActor @Observable
final class EditorModel {
    // MARK: State

    private(set) var project: Project
    /// The edit on screen: the steps up to the current one, and whatever is being changed right now.
    private(set) var recipe: Recipe
    private(set) var stack: EditStack
    private(set) var history = History<EditStack>()
    private(set) var isReady = false
    /// Why the photo could not be opened, when it could not.
    private(set) var openError: String?

    var tool: Tool? = .adjust {
        didSet {
            // Asking for a tool, even the one that is open, is asking for its controls.
            showsControls = true
            if tool != oldValue { toolChanged(from: oldValue) }
        }
    }
    /// Off while the controls of the open tool are hidden to leave more room for the photo.
    var showsControls = true
    /// Panel and slider in focus on iPhone.
    var panel = Panel.light
    var param = Param.exposure

    /// The list of steps is open.
    var showsSteps = false
    /// Counted, so the same panel can be asked for twice.
    struct Reveal: Equatable { var panel: Panel, count = 0 }
    /// Panel to open in the iPad inspector.
    private(set) var revealed: Reveal?

    var selectedMaskID: UUID? { didSet { if selectedMaskID != oldValue { requestRender() } } }
    var selectedComponentID: UUID?
    var showsOverlay = false { didSet { requestRender() } }
    var overlayStyle = MaskOverlay.Style.color { didSet { requestRender() } }

    /// Brush settings. `radius` is ignored; `brushSize` is in points so zooming in paints finer.
    var brush = BrushStroke()
    var brushSize = 32.0
    var healMode = HealStroke.Mode.erase
    var selectedHealID: UUID?
    /// Stroke being processed, drawn as a tint until its repair is ready.
    private(set) var pendingHeal: BrushStroke?

    /// Waiting for a tap on the photo.
    private(set) var pick: CanvasInteraction?
    private var pickTarget: (op: MaskOp, maskID: UUID?)?

    var viewport = Viewport()
    var displayScale = 2.0
    /// Pointer or finger position in the canvas, for the brush outline.
    var hover: Point?
    private(set) var frame: RenderedFrame?
    private(set) var detail: RenderedFrame?
    private(set) var histogram: ImageHistogram?
    private(set) var cropFrame: CropBox?

    var isComparing = false { didSet { if isComparing != oldValue { requestRender() } } }
    var showsClipping = false { didSet { requestRender() } }

    /// Work in progress, in words. Shown over the photo.
    private(set) var activity: String?
    var message: String?
    private(set) var landscapeAreas: [LandscapeClass]?
    private(set) var peopleCount: Int?
    private(set) var lookPreviews: [String: CGImage] = [:]
    /// The dialog for describing a look is open.
    var isDescribing = false
    /// The request being typed, kept until it has worked.
    var requestDraft = ""
    private var writing: Task<Void, Never>?

    @ObservationIgnored let store: ProjectStore
    @ObservationIgnored let settings: AppSettings
    @ObservationIgnored private(set) var renderer: PhotoRenderer?
    @ObservationIgnored private var detector: Detector?
    @ObservationIgnored private var retoucher: Retoucher?
    @ObservationIgnored private var isRendering = false
    @ObservationIgnored private var needsRender = false
    @ObservationIgnored private var detailTask: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var strokeStart = 0.0
    /// What the change in progress is called, or else the last one.
    @ObservationIgnored private var gesture = "Edit"
    @ObservationIgnored private var repairing: Task<Void, Never>?
    @ObservationIgnored private var jobs = 0
    /// Counts the looks that were picked, so one that takes a while to find its area can't replace a later one.
    @ObservationIgnored private var lookPicks = 0
    @ObservationIgnored private var markupImage: CIImage?
    @ObservationIgnored private var markupKey: (Markup, Point)?

    init(project: Project, store: ProjectStore, settings: AppSettings) {
        self.project = project
        self.store = store
        self.settings = settings
        let stack = EditStack(project.stack, for: project.recipe, lookName: Self.name(of: project.recipe.look, saved: settings.savedLooks))
        self.stack = stack
        recipe = stack.recipe
    }

    var photoSize: Point { renderer?.source.size ?? Point(1, 1) }
    /// What the file says about how the photo was taken, before any corrections.
    var originalDetails: PhotoDetails { renderer?.source.details ?? PhotoDetails() }
    var captureSummary: String { recipe.details.applied(to: originalDetails).summary }

    // MARK: Opening and closing

    func open(proxyLongSide: Int) async {
        guard renderer == nil else { return }
        let url = store.originalURL(project), folder = store.folder(for: project.id)
        do {
            let renderer = try await Task.detached(priority: .userInitiated) {
                try PhotoRenderer(url: url, folder: folder, proxyLongSide: proxyLongSide)
            }.value
            self.renderer = renderer
            detector = Detector(io: renderer.io)
            retoucher = Retoucher(io: renderer.io)
            stack.recordMissingBases(photo: photoSize)
            recipe = stack.recipe
            isReady = true
            redoRepairs()
            if renderer.source.usesEmbeddedPreview {
                message = "This device can't decode this RAW format yet. You're editing the JPEG the camera saved inside it."
            }
            requestRender()
        } catch {
            openError = error.localizedDescription
        }
    }

    /// Writes everything out. Call when leaving the editor or when the app goes to the background.
    func saveNow() async {
        saveTask?.cancel()
        isDrawing = false
        settle()
        updateProject()
        do {
            try store.save(project)
        } catch {
            message = PenumbraError.saveFailed.localizedDescription
        }
        let finished = project.recipe
        let markup = MarkupRenderer.image(finished.markup, outputSize: finished.geometry.outputSize(source: photoSize))
        if let data = await renderer?.thumbnail(finished, markup: markup) { store.saveThumbnail(data, for: project) }
    }

    /// Whichever step is on screen, what gets saved is the finished edit.
    private func updateProject() {
        var stack = stack
        stack.record(recipe, as: gesture)
        project.stack = stack
        project.recipe = stack.finished
    }

    func close() async {
        stopWriting()
        // Goes on when the photo is opened again.
        repairing?.cancel()
        await saveNow()
        if store.discardIfTentative(project) { return }
        store.sort()
        // Undo can no longer reach old bitmaps once the editor is gone.
        await renderer?.discard(keeping: project.referencedFiles)
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self else { return }
            self.updateProject()
            do { try self.store.save(self.project) } catch { self.message = PenumbraError.saveFailed.localizedDescription }
        }
    }

    // MARK: Editing

    /// One complete change, as a single undo step.
    /// - Parameter isAbsolute: sliders were set to a value of their own, whatever they were before.
    func edit(_ label: String, isAbsolute: Bool = false, _ change: (inout Recipe) -> Void) {
        begin(label)
        update(change)
        commit(isAbsolute: isAbsolute)
    }

    /// For drags: `begin` once, `update` as often as needed, `commit` when the finger lifts.
    func begin(_ label: String) {
        if label != gesture { settle() }
        gesture = label
        history.begin(label, from: stack)
    }

    func update(_ change: (inout Recipe) -> Void) {
        change(&recipe)
        recipeChanged()
    }

    func commit(isAbsolute: Bool = false) {
        settle(isAbsolute: isAbsolute)
        scheduleSave()
        redoRepairs()
    }

    /// Puts what was changed on screen into the stack.
    private func settle(isAbsolute: Bool = false) {
        // Going to the background ends a gesture early. What comes after that still has to count.
        history.begin(gesture, from: stack)
        stack.record(recipe, as: gesture, isAbsolute: isAbsolute)
        recipe = stack.recipe
        history.commit(to: stack)
    }

    private func recipeChanged() {
        detail = nil
        requestRender()
        scheduleSave()
    }

    var undoLabel: String? { history.undoStack.last?.label }
    var redoLabel: String? { history.redoStack.last?.label }

    func undo() {
        settle()
        if let previous = history.undo(from: stack) { restore(previous) }
    }

    func redo() {
        settle()
        if let next = history.redo(from: stack) { restore(next) }
    }

    private func restore(_ other: EditStack) {
        var other = other
        // Whoever is looking at the finished photo goes on doing so, even if the change was made further back.
        if stack.isLatest { other.goToLatest() }
        show(other)
        scheduleSave()
        redoRepairs()
    }

    // MARK: Steps

    /// Which part of the edit is on screen, when it isn't all of it.
    var stepLabel: String { stack.position == 0 ? "Original" : "Step \(stack.position) of \(stack.steps.count)" }

    /// Shows the photo as it was right after a step, with the controls of that step at hand. Nil shows the original.
    func go(to id: UUID?) {
        settle()
        var other = stack
        other.go(to: (other.steps.firstIndex { $0.id == id } ?? -1) + 1)
        pick = nil
        show(other)
        if let step = stack.current { reveal(step) }
    }

    func goToLatest() {
        settle()
        var other = stack
        other.goToLatest()
        show(other)
    }

    func removeStep(_ id: UUID) {
        guard let step = stack.steps.first(where: { $0.id == id }) else { return }
        editStack("Remove \(step.label)") { $0.remove(id) }
    }

    /// A change to the steps themselves, as a single undo step.
    private func editStack(_ label: String, _ change: (inout EditStack) -> Void) {
        settle()
        history.begin(label, from: stack)
        var other = stack
        change(&other)
        show(other)
        history.commit(to: stack)
        scheduleSave()
        redoRepairs()
    }

    private func show(_ other: EditStack) {
        let before = recipe
        stack = other
        recipe = other.recipe
        if let id = selectedMaskID, !recipe.masks.contains(where: { $0.id == id }) { selectedMaskID = nil }
        if recipe.heals != before.heals { photoContentChanged() }
        if recipe.look?.request != before.look?.request { Task { await loadRequestPreview() } }
        if tool == .crop { refreshCropFrame() }
        detail = nil
        requestRender()
    }

    /// Opens the controls a step was made with. The crop tool stays closed, since it doesn't show the photo as cropped.
    private func reveal(_ step: EditStep) {
        switch step.edits.first {
        case .look, .lookAmount, .describe: tool = .looks
        case .tone(let edit, let mask):
            if let mask { revealMask(mask) } else { tool = .adjust }
            if let param = edit.param { self.param = param }
            if let panel = edit.panel { reveal(panel) }
        case .blur:
            tool = .adjust
            reveal(.blur)
        case .addMask(let mask): revealMask(mask.id)
        case .mask(let id, _): revealMask(id)
        case .removeMask: tool = .mask
        case .addHeal(let heal), .replaceHeal(let heal):
            tool = .heal
            selectedHealID = heal.mode == .erase ? nil : heal.id
        case .removeHeal, .redEye: tool = .heal
        case .addText(let item):
            tool = .markup
            selectedTextID = item.id
        case .text(let id, _):
            tool = .markup
            selectedTextID = id
        case .removeText, .drawing: tool = .markup
        case .turn, .frame, .detail, nil: break
        }
    }

    private func reveal(_ panel: Panel) {
        self.panel = panel
        revealed = Reveal(panel: panel, count: (revealed?.count ?? 0) + 1)
    }

    private func revealMask(_ id: UUID) {
        tool = .mask
        if recipe.masks.contains(where: { $0.id == id }) { selectMask(id) }
    }

    // MARK: Versions

    func revert() {
        editStack("Revert") { $0 = EditStack() }
        selectedMaskID = nil
    }

    func saveSnapshot(named name: String) {
        settle()
        project.snapshots.insert(Project.Snapshot(name: name, recipe: recipe, stack: stack.shown), at: 0)
        scheduleSave()
    }

    func apply(_ snapshot: Project.Snapshot) {
        let look = Self.name(of: snapshot.recipe.look, saved: settings.savedLooks)
        editStack("Version: \(snapshot.name)") {
            $0 = EditStack(snapshot.stack, for: snapshot.recipe, lookName: look)
            $0.recordMissingBases(photo: photoSize)
        }
    }

    func deleteSnapshot(_ id: UUID) {
        project.snapshots.removeAll { $0.id == id }
        scheduleSave()
    }

    func copyEdits() { settings.clipboard = recipe }

    func pasteEdits() {
        guard let copied = settings.clipboard else { return }
        edit("Paste Edits", isAbsolute: true) { $0.paste(copied) }
    }

    // MARK: Sliders

    var isEditingMask: Bool { tool == .mask && selectedMask != nil }

    /// Whichever set of adjustments the sliders control: the selected mask's, or the photo's.
    var adjustments: Adjustments { isEditingMask ? selectedMask!.adjustments : recipe.global }

    func updateAdjustments(_ change: (inout Adjustments) -> Void) {
        if isEditingMask, let index = maskIndex(selectedMaskID) {
            if showsOverlay { showsOverlay = false }
            update { change(&$0.masks[index].adjustments) }
        } else {
            update { change(&$0.global) }
        }
    }

    func editAdjustments(_ label: String, isAbsolute: Bool = false, _ change: (inout Adjustments) -> Void) {
        begin(label)
        updateAdjustments(change)
        commit(isAbsolute: isAbsolute)
    }

    func set(_ param: Param, to value: Double) { updateAdjustments { $0[param] = value } }

    func reset(_ param: Param) { editAdjustments("Reset \(param.spec.title)") { $0.reset([param]) } }

    func autoEnhance() async {
        guard let histogram = await renderer?.sourceHistogram() else { return }
        let suggestion = AutoTone.suggest(histogram)
        let isOn = AutoTone.params.allSatisfy { recipe.global[$0] == (suggestion[$0] ?? $0.spec.neutral) }
        edit("Auto", isAbsolute: true) { recipe in
            for param in AutoTone.params { recipe.global[param] = isOn ? param.spec.neutral : suggestion[param] ?? param.spec.neutral }
        }
    }

    // MARK: Looks

    func apply(_ look: Look?) {
        lookPicks += 1
        pickLook(look?.name ?? "No Look") { $0.setLook(look.map { AppliedLook(id: $0.id, adjustments: $0.adjustments) }) }
    }

    func apply(_ look: AdaptiveLook) async {
        let kind: SelectionKind
        switch look.target {
        case .background: kind = .background
        case .sky: kind = .sky
        case .landscape(let area): kind = .area(area)
        default: kind = .subject
        }
        lookPicks += 1
        let pick = lookPicks
        await working("Finding the \(look.target == .sky ? "sky" : "right area")") {
            let source = try await self.detect(kind)
            guard pick == self.lookPicks else { return }
            self.pickLook(look.name) { $0.masks.append(look.mask(source)) }
        }
    }

    private func pickLook(_ label: String, _ change: (inout Recipe) -> Void) {
        editStack(label) { $0.pickLook(label, change) }
    }

    /// The smart look that was just picked, if nothing else was done since.
    var smartLook: AdaptiveLook? { stack.current?.smartLook }

    /// What was asked for so far, when the look in use was written.
    var lookRequest: LookRequest? { recipe.look?.request }
    var lookName: String? { Self.name(of: recipe.look, saved: settings.savedLooks) }

    private static func name(of look: AppliedLook?, saved: [Look]) -> String? {
        look.map { look in look.request?.name ?? (saved + LookLibrary.builtIn).first { $0.id == look.id }?.name ?? "Look" }
    }

    var isWritingLook: Bool { writing != nil }

    /// Edits the photo as described. The result builds on the look in use and takes its place.
    func writeLook(_ words: String, startingOver: Bool = false) {
        guard writing == nil else { return }
        requestDraft = words
        writing = Task {
            defer { writing = nil }
            await working("Looking at the photo") {
                var areas: [EditArea: DetectedMask] = [:]
                let result = try await self.plan(words, startingOver: startingOver, areas: &areas)
                let worked = try await self.apply(result.edit, areas: areas, words: words, startingOver: startingOver)
                if worked { self.requestDraft = "" }
                self.message = result.reading.cannot.first?.advice ?? (worked ? nil : PlanningError.unclear.localizedDescription)
            }
        }
    }

    func stopWriting() { writing?.cancel() }

    /// - Parameter areas: filled with the masks that were needed to try the edit out.
    private func plan(_ words: String, startingOver: Bool, areas: inout [EditArea: DetectedMask]) async throws -> LookWriter.Result {
        var base = recipe
        if startingOver { base.setLook(nil) }
        var flat = base
        flat.geometry = GeometryEdit()
        guard let renderer, let detector, let still = await renderer.still(base, longSide: 512),
              let whole = await renderer.still(flat, longSide: 512),
              let model = PlanningModels.model(for: renderer.io.picture(still)) else { throw PenumbraError.renderFailed }
        var brief = await detector.brief(of: await renderer.analysisPhoto(base))
        brief.isLandscape = still.extent.width >= still.extent.height
        brief.measure = await renderer.measure(Adjustments(), on: still)
        try Task.checkCancellation()

        activity = "Planning the edit"
        var found: [EditArea: DetectedMask] = [:]
        defer { areas = found }
        return try await LookWriter(model: model) { settings, area in
            try Task.checkCancellation()
            if area == .photo { return await renderer.measure(settings, on: still) }
            if found[area] == nil, case .detected(let mask) = try? await self.detect(area.selection) { found[area] = mask }
            guard let mask = found[area] else { return nil }
            return await renderer.measure(settings, on: whole, within: mask)
        }.write(words, brief: brief, earlier: base.look.map { $0.request?.words ?? [lookName ?? ""] } ?? [])
    }

    /// Makes the change as one step. False when nothing came of it.
    private func apply(_ planned: PlannedEdit, areas: [EditArea: DetectedMask], words: String, startingOver: Bool) async throws -> Bool {
        let masks = planned.areas.compactMap { part in
            areas[part.area].map { found -> Mask in
                let source = MaskSource.detected(found)
                return Mask(name: "\(source.title), \(planned.name)", components: [MaskComponent(source: source)], adjustments: part.adjustments)
            }
        }
        var angle: Double?
        if planned.straightens, let renderer, let detector { angle = try? await detector.horizon(in: await renderer.analysisPhoto(recipe)) }
        var canBlur = false
        if planned.blur != nil {
            activity = "Measuring depth"
            try? await prepareDepth()
            canBlur = await renderer?.hasDepth ?? false
        }
        try Task.checkCancellation()
        guard !planned.global.isNeutral || !masks.isEmpty || angle != nil || canBlur || planned.fixesRedEye || planned.aspect != nil else { return false }
        let size = photoSize, base = lookName
        edit(planned.name.isEmpty ? "Describe" : planned.name) {
            $0.add(planned, words: words, to: base, startingOver: startingOver, found: masks, angle: angle, canBlur: canBlur, source: size)
        }
        if tool == .crop { refreshCropFrame() }
        await loadRequestPreview()
        return true
    }

    private func loadRequestPreview() async {
        guard let renderer, let look = recipe.look, let request = look.request else { return }
        let tile = Look(id: look.id, name: request.name, group: .saved, adjustments: look.adjustments)
        lookPreviews.merge(await renderer.lookPreviews([tile], recipe: recipe, longSide: 180)) { $1 }
    }

    func saveLook(named name: String) {
        settings.addLook(Look(id: UUID().uuidString, name: name, group: .saved, adjustments: recipe.effectiveGlobal))
    }

    func loadLookPreviews() async {
        await loadRequestPreview()
        let none = Look(id: "none", name: "None", group: .natural, adjustments: Adjustments())
        let looks = [none] + settings.savedLooks + LookLibrary.builtIn
        guard let renderer else { return }
        // A few at a time, so the first ones show at once and edits can render in between.
        for start in stride(from: 0, to: looks.count, by: 4) {
            let some = Array(looks[start..<min(start + 4, looks.count)])
            let images = await renderer.lookPreviews(some, recipe: recipe, longSide: 180)
            if Task.isCancelled { return }
            lookPreviews.merge(images) { $1 }
        }
    }

    // MARK: Masks

    private func maskIndex(_ id: UUID?) -> Int? { recipe.masks.firstIndex { $0.id == id } }
    var selectedMask: Mask? { recipe.masks.first { $0.id == selectedMaskID } }
    var selectedComponent: MaskComponent? {
        selectedMask?.components.first { $0.id == selectedComponentID } ?? selectedMask?.components.last
    }

    func selectMask(_ id: UUID?) {
        selectedMaskID = id
        selectedComponentID = nil
        showsOverlay = id != nil && selectedMask?.adjustments.isNeutral == true
        pick = nil
    }

    /// Starts a new mask, or adds to one when `maskID` is given.
    func add(_ kind: SelectionKind, op: MaskOp = .add, to maskID: UUID? = nil) async {
        switch kind {
        case .object:
            pickTarget = (op, maskID)
            pick = .pickObject
            return
        case .color:
            insert(.color(ColorRangeMask(samples: [])), op: op, into: maskID)
            pick = .pickColor
            return
        default:
            break
        }
        await working(progressText(kind)) {
            self.insert(try await self.detect(kind), op: op, into: maskID)
        }
    }

    private func progressText(_ kind: SelectionKind) -> String {
        switch kind {
        case .subject, .background: return "Finding the subject"
        case .sky: return "Finding the sky"
        case .person: return "Finding people"
        case .area(let area): return "Finding \(area.title.lowercased())"
        case .depth: return "Measuring depth"
        default: return "Working"
        }
    }

    private func insert(_ source: MaskSource, op: MaskOp, into maskID: UUID?) {
        let component = MaskComponent(op: op, source: source)
        if let index = maskIndex(maskID) {
            edit("\(op.title) \(source.title)") { $0.masks[index].components.append(component) }
        } else {
            let twins = recipe.masks.filter { $0.name.hasPrefix(source.title) }.count
            let mask = Mask(name: twins == 0 ? source.title : "\(source.title) \(twins + 1)", components: [component])
            edit("Mask \(source.title)") { $0.masks.append(mask) }
            selectedMaskID = mask.id
        }
        selectedComponentID = component.id
        showsOverlay = true
    }

    /// Runs whichever detector a selection needs and stores the result.
    private func detect(_ kind: SelectionKind) async throws -> MaskSource {
        guard let renderer, let detector else { throw PenumbraError.renderFailed }
        func stored(_ raster: GrayRaster, _ kind: DetectedMask.Kind) async throws -> MaskSource {
            .detected(DetectedMask(kind: kind, rasterID: try await renderer.store(raster)))
        }
        let photo = await renderer.analysisPhoto(recipe)
        switch kind {
        case .subject: return try await stored(try await detector.subject(in: photo), .subject)
        case .background:
            var raster = try await detector.subject(in: photo)
            raster.pixels = raster.pixels.map { 255 - $0 }
            return try await stored(raster, .background)
        case .sky: return try await stored(try await detector.area(.sky, in: photo), .sky)
        case .area(let area): return try await stored(try await detector.area(area, in: photo), .landscape(area))
        case .person(let index):
            let people = try await detector.people(in: photo)
            guard people.indices.contains(index) else { throw PenumbraError.nothingFound("person") }
            return try await stored(people[index], .person(index))
        case .depth:
            try await prepareDepth()
            return .depth(DepthRangeMask(low: 0.55, high: 1))
        case .brush: return .brush([])
        case .linear:
            // Starts as a graduated filter over the upper part of what is on screen.
            return .linear(LinearGradientMask(start: photoPoint(Point(0.5, 0.12)), end: photoPoint(Point(0.5, 0.5))))
        case .radial:
            let long = max(photoSize.x, photoSize.y), shown = min(viewport.content.x, viewport.content.y) / long
            return .radial(RadialGradientMask(center: photoPoint(Point(0.5, 0.5)), radiusX: shown * 0.3, radiusY: shown * 0.3))
        case .luminance: return .luminance(LumaRangeMask())
        case .color, .object: throw PenumbraError.renderFailed
        }
    }

    func prepareDepth() async throws {
        guard let renderer, let detector, await !renderer.hasDepth else { return }
        try await renderer.setDepth(try await detector.depth(in: await renderer.analysisPhoto(recipe)))
    }

    /// Fills the "People" and "Landscape" menus. Quiet on failure: no entries simply means none found.
    func scanForMenu() async {
        guard let renderer, let detector, landscapeAreas == nil else { return }
        let photo = await renderer.analysisPhoto(recipe)
        peopleCount = (try? await detector.people(in: photo).count) ?? 0
        landscapeAreas = (try? await detector.scene(in: photo).areas) ?? []
    }

    func updateComponent(_ change: (inout MaskSource) -> Void) {
        guard let m = maskIndex(selectedMaskID), let id = selectedComponent?.id,
              let c = recipe.masks[m].components.firstIndex(where: { $0.id == id }) else { return }
        update { change(&$0.masks[m].components[c].source) }
    }

    func removeComponent(_ id: UUID) {
        guard let index = maskIndex(selectedMaskID) else { return }
        if recipe.masks[index].components.count == 1 { return deleteMask(recipe.masks[index].id) }
        edit("Remove Selection") { $0.masks[index].components.removeAll { $0.id == id } }
        selectedComponentID = nil
    }

    func editMask(_ id: UUID, _ label: String, _ change: (inout Mask) -> Void) {
        guard let index = maskIndex(id) else { return }
        edit(label) { change(&$0.masks[index]) }
    }

    func deleteMask(_ id: UUID) {
        edit("Delete Mask") { $0.masks.removeAll { $0.id == id } }
        if selectedMaskID == id { selectMask(nil) }
    }

    func duplicateMask(_ id: UUID) {
        guard let mask = recipe.masks.first(where: { $0.id == id }) else { return }
        var copy = mask
        copy.id = UUID()
        copy.name += " copy"
        copy.components = copy.components.map { var c = $0; c.id = UUID(); return c }
        edit("Duplicate Mask") { $0.masks.append(copy) }
        selectMask(copy.id)
    }

    // MARK: Healing

    func heal(_ stroke: BrushStroke, areaID: String? = nil) async {
        pendingHeal = stroke
        defer { pendingHeal = nil }
        await bake(HealStroke(mode: areaID == nil ? healMode : .erase, stroke: stroke, areaID: areaID), replacing: nil)
    }

    /// Recomputes a heal or clone after its source was moved.
    func moveHealSource(_ id: UUID, to offset: Point) async {
        guard var heal = recipe.heals.first(where: { $0.id == id }) else { return }
        heal.sourceOffset = offset
        await bake(heal, replacing: id)
    }

    private func bake(_ heal: HealStroke, replacing id: UUID?) async {
        await working(heal.mode == .erase ? "Erasing" : "Healing") {
            // Later repairs were made on top of earlier ones, so rebuild from the ones before it.
            let done = try await self.repaired(heal, over: Array(self.recipe.heals.prefix { $0.id != id }))
            self.edit(done.mode.title) { recipe in
                if let index = recipe.heals.firstIndex(where: { $0.id == id }) { recipe.heals[index] = done } else { recipe.heals.append(done) }
            }
            self.selectedHealID = done.mode == .erase ? nil : done.id
            self.photoContentChanged()
        }
    }

    /// Works out the pixels of a repair on top of the ones below it.
    private func repaired(_ heal: HealStroke, over below: [HealStroke]) async throws -> HealStroke {
        guard let renderer, let retoucher else { throw PenumbraError.renderFailed }
        var before = Recipe()
        before.heals = below
        let photo = await renderer.fullPhoto(before)
        let area = heal.areaID.flatMap { GrayRaster.image(at: renderer.folder.appendingPathComponent($0)) }
        let patch = try await retoucher.repair(heal, in: photo, area: area)
        var done = heal
        done.mode = patch.mode
        done.sourceOffset = patch.sourceOffset
        done.patchRect = patch.rect
        done.patchID = try await renderer.store(patch: patch.image)
        done.basis = done.basis(in: below, photo: photoSize)
        return done
    }

    /// A repair holds pixels made from the photo below it. When a step before it changes, they are made again.
    private func redoRepairs() {
        guard renderer != nil, repairing == nil, stack.staleRepair(photo: photoSize) != nil else { return }
        repairing = Task {
            defer { repairing = nil }
            await working("Updating repairs") {
                while let stale = self.stack.staleRepair(photo: self.photoSize) {
                    let done = try await self.repaired(stale.heal, over: stale.below)
                    try Task.checkCancellation()
                    // Changes made in the meantime can ask for something else.
                    guard self.stack.staleRepair(photo: self.photoSize) == stale else { continue }
                    self.stack.update(stale.heal, to: done)
                    self.recipe.heals = self.recipe.heals.map { $0 == stale.heal ? done : $0 }
                    self.photoContentChanged()
                    self.recipeChanged()
                }
            }
        }
    }

    /// Takes out the steps that made a repair, so later ones are made again without it.
    func deleteHeal(_ id: UUID) {
        editStack("Remove Repair") { stack in
            for step in stack.steps where step.edits.allSatisfy({ $0.heal?.id == id }) { stack.remove(step.id) }
        }
        if selectedHealID == id { selectedHealID = nil }
    }

    /// The pixels the detectors look at are different now, so earlier findings no longer hold.
    private func photoContentChanged() {
        landscapeAreas = nil
        peopleCount = nil
        Task { await detector?.forgetPhoto() }
    }

    // MARK: Lens blur

    func setLensBlur(_ isOn: Bool) async {
        guard isOn else { return edit("Lens Blur Off") { $0.blur.isEnabled = false } }
        await working("Measuring depth") {
            try await self.prepareDepth()
            self.edit("Lens Blur") { $0.blur.isEnabled = true }
        }
    }

    // MARK: Text and drawing

    var selectedTextID: UUID?
    /// While drawing, PencilKit shows the marks itself, so they are left out of the rendered photo.
    var isDrawing = false {
        didSet {
            guard isDrawing != oldValue else { return }
            if isDrawing { viewport.fit() }
            requestRender()
        }
    }

    func addText(_ text: String) {
        let item = TextItem(text: text)
        edit("Add Text") { $0.markup.texts.append(item) }
        selectedTextID = item.id
    }

    func updateText(_ id: UUID, _ change: (inout TextItem) -> Void) {
        guard let index = recipe.markup.texts.firstIndex(where: { $0.id == id }) else { return }
        update { change(&$0.markup.texts[index]) }
    }

    func deleteText(_ id: UUID) {
        edit("Delete Text") { $0.markup.texts.removeAll { $0.id == id } }
        if selectedTextID == id { selectedTextID = nil }
    }

    func setDrawing(_ data: Data?, width: Double) {
        edit("Draw") {
            $0.markup.drawing = data
            $0.markup.drawingWidth = data == nil ? 0 : width
        }
    }

    // MARK: Crop

    var crop: CropBox { recipe.geometry.effectiveCrop(source: photoSize) }

    func refreshCropFrame() {
        cropFrame = tool == .crop ? recipe.geometry.fullFrame(source: photoSize) : nil
        requestRender()
    }

    func editGeometry(_ label: String, _ change: (inout GeometryEdit) -> Void) {
        edit(label) { change(&$0.geometry) }
        refreshCropFrame()
    }

    func setAspect(_ aspect: AspectRatio, landscape: Bool) {
        let size = photoSize
        editGeometry("Aspect \(aspect.title)") { g in
            g.aspect = aspect
            if let ratio = aspect.ratio(for: g.orientedSize(size), landscape: landscape) {
                g.crop = g.largestCrop(source: size, ratio: ratio)
            }
        }
    }

    func levelHorizon() async {
        guard let renderer, let detector else { return }
        await working("Finding the horizon") {
            let angle = try await detector.horizon(in: await renderer.analysisPhoto(self.recipe))
            self.editGeometry("Straighten") { $0.straighten = min(max($0.isFlipped ? -angle : angle, -45), 45) }
        }
    }

    // MARK: Touches on the photo

    var interaction: CanvasInteraction {
        if let pick { return pick }
        switch tool {
        case .heal: return .paintHeal
        case .mask:
            if case .brush = selectedComponent?.source { return .paintMask }
            return .none
        case .adjust: return viewport.isFitted && UIDevice.current.userInterfaceIdiom == .phone ? .scrub : .none
        default: return .none
        }
    }

    func beginPick(_ kind: CanvasInteraction) { pick = kind }
    func cancelPick() { pick = nil }

    /// Position in the cropped view (0-1) to position in the original photo (0-1).
    func photoPoint(_ p: Point) -> Point { recipe.geometry.photoPoint(fromOutput: p, source: photoSize) }
    func outputPoint(_ p: Point) -> Point { recipe.geometry.outputPoint(fromPhoto: p, source: photoSize) }

    /// Brush radius as a fraction of the photo's long side at the current zoom.
    private var brushRadius: Double { brushSize / 2 / max(viewport.scale, 1e-6) / max(photoSize.x, photoSize.y) }

    private(set) var activeStroke: BrushStroke?
    /// A finger is dragging the current control's value directly on the photo.
    private(set) var isScrubbing = false

    func strokeBegan(at p: Point) {
        switch interaction {
        case .paintMask:
            begin(brush.isEraser ? "Erase Brush" : "Brush")
            activeStroke = newStroke(at: p)
            showsOverlay = true
            updateComponent { if case .brush(let strokes) = $0 { $0 = .brush(strokes + [self.activeStroke!]) } }
        case .paintHeal, .pickObject, .eraseObject:
            // One repair at a time: each builds on the one before.
            guard pendingHeal == nil else { return }
            activeStroke = newStroke(at: p)
        case .scrub:
            begin(param.spec.title)
            strokeStart = adjustments[param]
            isScrubbing = true
        default:
            break
        }
    }

    private func newStroke(at p: Point) -> BrushStroke {
        var stroke = brush
        stroke.id = UUID()
        stroke.radius = brushRadius
        stroke.points = [SIMD2<Float>(photoPoint(p))]
        if tool == .heal { stroke.isEraser = false; stroke.feather = 0.2 }
        return stroke
    }

    /// - Parameter travel: horizontal distance since the touch began, as a share of the view's width.
    func strokeMoved(to points: [Point], travel: Double) {
        if interaction == .scrub {
            let range = param.spec.range
            let raw = strokeStart + travel * (range.upperBound - range.lowerBound) * (param == .exposure ? 0.35 : 0.75)
            set(param, to: raw)
            return
        }
        guard activeStroke != nil else { return }
        activeStroke!.points += points.map { SIMD2<Float>(photoPoint($0)) }
        if interaction == .paintMask, let stroke = activeStroke {
            updateComponent { if case .brush(let strokes) = $0 { $0 = .brush(strokes.dropLast() + [stroke]) } }
        }
    }

    func strokeEnded(isTap: Bool) {
        let stroke = activeStroke
        activeStroke = nil
        isScrubbing = false
        switch interaction {
        case .scrub, .paintMask: commit()
        case .paintHeal: if let stroke { Task { await heal(stroke) } }
        case .pickObject, .eraseObject:
            guard let stroke, let first = stroke.points.first else { return }
            Task { await pickedObject(stroke, first: Point(first), isTap: isTap) }
        case .pickColor:
            break
        default: break
        }
    }

    func strokeCancelled() {
        activeStroke = nil
        isScrubbing = false
        if interaction == .paintMask {
            updateComponent { if case .brush(let strokes) = $0 { $0 = .brush(strokes.dropLast()) } }
        }
        commit()
    }

    func tapped(at p: Point) {
        guard interaction == .pickColor || interaction == .pickWhite else { return }
        Task { await pickedColor(at: photoPoint(p)) }
    }

    private func pickedColor(at p: Point) async {
        guard let renderer else { return }
        let sample = await renderer.sample(at: p, recipe: recipe)
        if pick == .pickWhite {
            pick = nil
            guard let wb = WhiteBalance.neutralising(sample.linear) else { return }
            editAdjustments("White Balance", isAbsolute: true) {
                $0[.temperature] = wb.temperature * 100
                $0[.tint] = wb.tint * 100
            }
        } else if case .color = selectedComponent?.source {
            begin("Color Range")
            updateComponent {
                guard case .color(var range) = $0 else { return }
                range.samples = Array((range.samples + [sample.display]).suffix(ColorRangeMask.maxSamples))
                $0 = .color(range)
            }
            commit()
            showsOverlay = true
        }
    }

    private func pickedObject(_ stroke: BrushStroke, first: Point, isTap: Bool) async {
        guard let renderer, let detector else { return }
        let erases = interaction == .eraseObject, target = pickTarget
        pick = nil
        await working("Selecting") {
            let photo = await renderer.analysisPhoto(self.recipe)
            let raster: GrayRaster
            if isTap {
                raster = try await detector.object(in: photo, prompts: [.init(point: first)])
            } else {
                // Circling or scribbling over something selects what is inside.
                let xs = stroke.points.map { Double($0.x) }, ys = stroke.points.map { Double($0.y) }
                raster = try await detector.object(in: photo, prompts: [],
                                                   box: (Point(xs.min()!, ys.min()!), Point(xs.max()!, ys.max()!)))
            }
            let id = try await renderer.store(raster)
            if erases {
                await self.heal(stroke, areaID: id)
            } else {
                self.insert(.detected(DetectedMask(kind: .object, rasterID: id)), op: target?.op ?? .add, into: target?.maskID)
            }
        }
    }

    // MARK: Rendering

    private func makeJob() -> RenderJob {
        var job = RenderJob(recipe: recipe, markup: markupImage, showsOriginal: isComparing, showsClipping: showsClipping)
        if tool == .mask, showsOverlay, let id = selectedMaskID { job.overlay = MaskOverlay(maskID: id, style: overlayStyle) }
        if let cropFrame { job.framing = .frame(cropFrame) }
        return job
    }

    func requestRender() {
        needsRender = true
        pump()
    }

    /// Always draws the newest state and skips anything it could not keep up with.
    private func pump() {
        guard needsRender, !isRendering, let renderer else { return }
        needsRender = false
        isRendering = true
        updateMarkup()
        let job = makeJob()
        Task {
            let result = await renderer.render(job)
            isRendering = false
            if let result {
                frame = result
                if let new = result.histogram, !job.showsOriginal { histogram = new }
                if viewport.content != result.contentSize {
                    viewport.content = result.contentSize
                    viewport.settle()
                }
            }
            if needsRender { pump() } else { refreshDetail() }
        }
    }

    /// Sharpens the visible part once things settle, when zoomed in past the working copy.
    func refreshDetail() {
        detailTask?.cancel()
        guard let renderer, viewport.scale * displayScale > renderer.source.proxyScale * 1.05,
              renderer.source.proxyScale < 1 else {
            detail = nil
            return
        }
        let job = makeJob(), region = viewport.visible
        let pixels = viewport.view * displayScale
        detailTask = Task {
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            let result = await renderer.renderDetail(job, region: region, maxPixels: pixels)
            if !Task.isCancelled { detail = result }
        }
    }

    private func updateMarkup() {
        let size = recipe.geometry.outputSize(source: photoSize)
        var visible = recipe.markup
        if isDrawing { visible.drawing = nil }
        if let key = markupKey, key.0 == visible, key.1 == size { return }
        markupKey = (visible, size)
        markupImage = MarkupRenderer.image(visible, outputSize: size)
    }

    // MARK: Export

    /// - Parameter position: place in a batch, so photos that share a name get separate files.
    func export(_ settings: ExportSettings, numbered position: Int = 0) async throws -> URL {
        guard let renderer else { throw PenumbraError.renderFailed }
        updateMarkup()
        let markup = MarkupRenderer.image(recipe.markup, outputSize: recipe.geometry.outputSize(source: photoSize), longSide: 6000)
        return try await renderer.export(recipe, markup: markup, settings: settings,
                                         name: position == 0 ? project.name : "\(project.name) \(position + 1)")
    }

    // MARK: Helpers

    private func working(_ text: String, _ body: @escaping () async throws -> Void) async {
        let outer = activity
        activity = text
        jobs += 1
        defer {
            jobs -= 1
            // They can overlap and end in any order. The last one leaves nothing behind.
            activity = jobs == 0 ? nil : outer ?? activity
        }
        do {
            try await body()
        } catch is CancellationError {
            // Nothing to say: the user moved on.
        } catch {
            message = error.localizedDescription
        }
    }

    private func toolChanged(from old: Tool?) {
        pick = nil
        activeStroke = nil
        selectedHealID = nil
        selectedTextID = nil
        isDrawing = false
        settle()
        if tool != .mask { showsOverlay = false }
        if tool == .crop || old == .crop {
            // Room for the crop handles, which would otherwise sit under the screen edge.
            viewport.margin = tool == .crop ? 30 : 12
            viewport.fit()
            refreshCropFrame()
        }
        if tool == .mask { Task { await scanForMenu() } }
        requestRender()
    }
}

extension SIMD2 where Scalar == Float {
    init(_ p: Point) { self.init(Float(p.x), Float(p.y)) }
}

extension SIMD2 where Scalar == Double {
    init(_ p: SIMD2<Float>) { self.init(Double(p.x), Double(p.y)) }
}
