import XCTest
@testable import PenumbraCore

final class StackTests: XCTestCase {
    private let photo = Point(4000, 3000)

    /// Makes an edit the way the editor does: on the photo as it is at the current step.
    private func edit(_ stack: inout EditStack, _ label: String, isAbsolute: Bool = false, _ change: (inout Recipe) -> Void) {
        var recipe = stack.recipe
        change(&recipe)
        stack.record(recipe, as: label, isAbsolute: isAbsolute)
        XCTAssertEqual(Edit.list(from: stack.recipe, to: recipe), [], "\(label) looks the same once it is in the stack")
    }

    private func labels(_ stack: EditStack) -> [String] { stack.steps.map(\.label) }

    private func sky() -> Mask {
        Mask(name: "Sky", components: [MaskComponent(source: .detected(DetectedMask(kind: .sky, rasterID: "sky")))])
    }

    // MARK: Going back

    func testGoingBackAppliesOnlyTheStepsUpToThere() {
        var stack = EditStack()
        edit(&stack, "Exposure") { $0.global[.exposure] = 1 }
        edit(&stack, "Contrast") { $0.global[.contrast] = 20 }
        edit(&stack, "Rotate") { $0.geometry.rotateClockwise() }
        XCTAssertTrue(stack.isLatest)
        stack.go(to: 1)
        XCTAssertEqual(stack.current?.label, "Exposure")
        XCTAssertEqual(stack.recipe.global, Adjustments([.exposure: 1]))
        XCTAssertTrue(stack.recipe.geometry.isIdentity)
        XCTAssertEqual(stack.finished.global[.contrast], 20, "the finished edit still has every step")
        stack.go(to: 0)
        XCTAssertTrue(stack.recipe.isUnedited)
        XCTAssertNil(stack.current)
        stack.goToLatest()
        XCTAssertEqual(stack.recipe.geometry.quarterTurns, 1)
    }

    func testAdjustingAnEarlierStepCarriesThrough() {
        var stack = EditStack()
        edit(&stack, "Exposure") { $0.global[.exposure] = 1 }
        edit(&stack, "Contrast") { $0.global[.contrast] = 20 }
        edit(&stack, "Exposure") { $0.global[.exposure] = 1.5 }
        XCTAssertEqual(stack.steps.count, 3)
        stack.go(to: 1)
        edit(&stack, "Exposure") { $0.global[.exposure] = 2 }
        XCTAssertEqual(stack.steps.count, 3, "it went into the step that was picked")
        XCTAssertEqual(stack.position, 1)
        stack.goToLatest()
        XCTAssertEqual(stack.recipe.global[.exposure], 2.5, "the later half a stop is still on top")
        XCTAssertEqual(stack.recipe.global[.contrast], 20)
    }

    func testRemovingAStepRecalculatesTheRest() throws {
        var stack = EditStack()
        edit(&stack, "Exposure") { $0.global[.exposure] = 1 }
        edit(&stack, "Contrast") { $0.global[.contrast] = 20 }
        edit(&stack, "Exposure") { $0.global[.exposure] = 1.5 }
        stack.remove(stack.steps[0].id)
        XCTAssertTrue(stack.isLatest)
        XCTAssertEqual(stack.recipe.global, Adjustments([.exposure: 0.5, .contrast: 20]))

        stack.go(to: 1)
        stack.remove(try XCTUnwrap(stack.steps.last).id)
        XCTAssertEqual(stack.position, 1, "taking out a later step doesn't move the photo")
        stack.remove(stack.steps[0].id)
        XCTAssertEqual(stack.position, 0)
        XCTAssertTrue(stack.finished.isUnedited)
    }

    func testAnotherControlBecomesAStepOfItsOwnRightAfter() {
        var stack = EditStack()
        edit(&stack, "Exposure") { $0.global[.exposure] = 1 }
        edit(&stack, "Contrast") { $0.global[.contrast] = 20 }
        stack.go(to: 1)
        edit(&stack, "Warmth") { $0.global[.temperature] = 10 }
        XCTAssertEqual(labels(stack), ["Exposure", "Warmth", "Contrast"])
        XCTAssertEqual(stack.position, 2)
        XCTAssertEqual(stack.recipe.global[.contrast], 0)
        XCTAssertEqual(stack.finished.global, Adjustments([.exposure: 1, .contrast: 20, .temperature: 10]))
    }

    func testRepeatedDragsAreOneStepAndUndoingThemRemovesIt() {
        var stack = EditStack()
        edit(&stack, "Exposure") { $0.global[.exposure] = 1 }
        edit(&stack, "Exposure") { $0.global[.exposure] = 0.4 }
        XCTAssertEqual(stack.steps.count, 1)
        edit(&stack, "Exposure") { $0.global[.exposure] = 0 }
        XCTAssertTrue(stack.steps.isEmpty)
        XCTAssertEqual(stack.position, 0)
    }

    // MARK: Values

    func testAResetStaysAResetAndAutoIgnoresWhatWasThere() {
        var stack = EditStack()
        edit(&stack, "Exposure") { $0.global[.exposure] = 1 }
        edit(&stack, "Contrast") { $0.global[.contrast] = 20 }
        edit(&stack, "Reset Exposure") { $0.global.reset([.exposure]) }
        edit(&stack, "Auto", isAbsolute: true) { $0.global[.contrast] = 12 }
        stack.go(to: 1)
        edit(&stack, "Exposure") { $0.global[.exposure] = 3 }
        stack.go(to: 2)
        edit(&stack, "Contrast") { $0.global[.contrast] = -50 }
        XCTAssertEqual(stack.finished.global, Adjustments([.contrast: 12]))
    }

    func testASliderAtItsEndRemembersHowFarItWasMoved() {
        var stack = EditStack()
        edit(&stack, "Contrast") { $0.global[.contrast] = 30 }
        edit(&stack, "Auto") {
            $0.global[.contrast] = 90
            $0.global[.shadows] = 10
        }
        stack.go(to: 1)
        edit(&stack, "Contrast") { $0.global[.contrast] = 100 }
        stack.goToLatest()
        XCTAssertEqual(stack.recipe.global[.contrast], 100)
        edit(&stack, "Shadows") { $0.global[.shadows] = 15 }
        XCTAssertEqual(stack.steps.count, 2)
        stack.go(to: 1)
        edit(&stack, "Contrast") { $0.global[.contrast] = 30 }
        XCTAssertEqual(stack.finished.global, Adjustments([.contrast: 90, .shadows: 15]))
    }

    func testColorToolsAddUpAndKeepApart() {
        var stack = EditStack()
        edit(&stack, "Red Hue") { $0.global.mixer[.red].hue = 20 }
        edit(&stack, "Shadows Color") {
            $0.global.grading.shadows.hue = 200
            $0.global.grading.shadows.saturation = 30
        }
        edit(&stack, "Red Hue") { $0.global.mixer[.red].hue = 35 }
        edit(&stack, "Shadows Luminance") { $0.global.grading.shadows.luminance = -10 }
        XCTAssertEqual(stack.steps.count, 4)
        stack.remove(stack.steps[1].id)
        stack.remove(stack.steps[0].id)
        XCTAssertEqual(stack.recipe.global.mixer[.red].hue, 15)
        XCTAssertEqual(stack.recipe.global.grading.shadows, GradeWheel(luminance: -10))
    }

    // MARK: Looks

    func testALookAndItsAmountAreOneStepUntilSomethingElseHappens() {
        var stack = EditStack()
        let noir = AppliedLook(id: "noir", adjustments: Adjustments([.contrast: 40]))
        let dusk = AppliedLook(id: "dusk", adjustments: Adjustments([.temperature: 12]))
        stack.pickLook("Noir") { $0.setLook(noir) }
        edit(&stack, "Noir") { $0.setLookAmount(0.5) }
        XCTAssertEqual(labels(stack), ["Noir"])
        stack.pickLook("Noir") { $0.setLook(noir) }
        XCTAssertEqual(labels(stack), ["Noir"], "picked again, it is back at full strength")
        XCTAssertEqual(stack.recipe.look, noir)
        edit(&stack, "Exposure") { $0.global[.exposure] = 1 }
        edit(&stack, "Noir") { $0.setLookAmount(0.8) }
        XCTAssertEqual(stack.steps.count, 3)
        stack.go(to: 1)
        stack.pickLook("Dusk") { $0.setLook(dusk) }
        XCTAssertEqual(labels(stack), ["Dusk", "Exposure", "Noir"])
        XCTAssertEqual(stack.finished.look, AppliedLook(id: "dusk", amount: 0.8, adjustments: dusk.adjustments))
        stack.remove(stack.steps[0].id)
        XCTAssertNil(stack.finished.look)
        XCTAssertEqual(stack.rows.map(\.hasEffect), [true, false], "there is no look left to fade")
    }

    private func pick(_ stack: inout EditStack, _ id: String) throws {
        if let look = LookLibrary.adaptive.first(where: { $0.id == id }) {
            stack.pickLook(look.name) { $0.masks.append(look.mask(.detected(DetectedMask(kind: look.target, rasterID: id)))) }
        } else {
            let look = try XCTUnwrap(LookLibrary.builtIn.first { $0.id == id })
            stack.pickLook(look.name) { $0.setLook(AppliedLook(id: look.id, adjustments: look.adjustments)) }
        }
    }

    func testLooksCanBeTriedOutOneAfterAnother() throws {
        var stack = EditStack()
        edit(&stack, "Exposure") { $0.global[.exposure] = 1 }
        let before = stack
        for id in ["noir", "dusk", "subject-pop", "subject-pop", "deep-sky", "noir", "golden-sky"] {
            try pick(&stack, id)
            XCTAssertEqual(stack.steps.count, 2, id)
            XCTAssertEqual(stack.position, 2, id)
            XCTAssertEqual(stack.recipe.masks.isEmpty, stack.recipe.look != nil, "only \(id) is left")
        }
        XCTAssertEqual(labels(stack), ["Exposure", "Golden Sky"])
        XCTAssertEqual(stack.recipe.masks.map(\.name), ["Golden Sky"])
        XCTAssertEqual(stack.current?.smartLook?.id, "golden-sky")
        stack.pickLook("No Look") { $0.setLook(nil) }
        XCTAssertEqual(stack, before)
    }

    func testTryingOutALookLeavesTheStepsAroundItAlone() throws {
        var stack = EditStack()
        try pick(&stack, "dusk")
        edit(&stack, "Exposure") { $0.global[.exposure] = 1 }
        try pick(&stack, "noir")
        edit(&stack, "Contrast") { $0.global[.contrast] = 20 }
        stack.go(to: 3)
        try pick(&stack, "subject-pop")
        XCTAssertEqual(labels(stack), ["Dusk", "Exposure", "Subject Pop", "Contrast"])
        XCTAssertEqual(stack.recipe.look?.id, "dusk", "the look from before is still under it")
        try pick(&stack, "dusk")
        XCTAssertEqual(labels(stack), ["Dusk", "Exposure", "Contrast"], "that look is already there")
        XCTAssertEqual(stack.position, 2)
    }

    func testAnAdjustedLookIsNotReplaced() throws {
        var stack = EditStack()
        try pick(&stack, "noir")
        edit(&stack, "Noir") { $0.setLookAmount(0.5) }
        try pick(&stack, "dusk")
        try pick(&stack, "faded")
        XCTAssertEqual(labels(stack), ["Noir", "Faded"])
        XCTAssertEqual(stack.recipe(after: 1).look?.amount, 0.5)
        XCTAssertEqual(stack.recipe.look?.id, "faded")

        stack = EditStack()
        try pick(&stack, "subject-pop")
        edit(&stack, "Exposure") { $0.masks[0].adjustments[.exposure] = 0.5 }
        XCTAssertNil(stack.current?.smartLook)
        try pick(&stack, "noir")
        try pick(&stack, "deep-sky")
        XCTAssertEqual(labels(stack), ["Subject Pop", "Deep Sky"])
        XCTAssertEqual(stack.recipe.masks.map(\.name), ["Subject Pop", "Deep Sky"])
        XCTAssertNil(stack.recipe.look)
    }

    func testAWrittenRequestIsNotReplacedByALook() throws {
        var stack = EditStack()
        try ask(&stack, "Grainy", "grain", area: true)
        try pick(&stack, "noir")
        try pick(&stack, "subject-pop")
        XCTAssertEqual(labels(stack), ["Grainy", "Subject Pop"])
        XCTAssertEqual(stack.recipe.look?.request?.words, ["grainy"])
        XCTAssertEqual(stack.recipe.masks.count, 2, "its mask is back as well")
    }

    func testALookCanStillBeReplacedAfterSaving() throws {
        for id in ["noir", "subject-pop"] {
            var stack = EditStack()
            try pick(&stack, id)
            stack = EditStack(try JSONDecoder().decode(EditStack.self, from: JSONEncoder().encode(stack)), for: stack.finished)
            try pick(&stack, "dusk")
            XCTAssertEqual(labels(stack), ["Dusk"])
        }
    }

    private func ask(_ stack: inout EditStack, _ name: String, _ control: String, area: Bool = false, startingOver: Bool = false) throws {
        let plan = PlannedEdit(try JSONDecoder().decode(EditPlan.self, from: Data(#"{"steps":[{"control":"\#(control)","amount":"more"}],"name":"\#(name)"}"#.utf8)))
        var mask = sky()
        mask.adjustments[.exposure] = -1
        edit(&stack, name) { $0.add(plan, words: name.lowercased(), startingOver: startingOver, found: area ? [mask] : [], source: self.photo) }
    }

    func testEachWrittenRequestCanBeTakenOutOnItsOwn() throws {
        var stack = EditStack()
        try ask(&stack, "Grainy", "grain", area: true)
        try ask(&stack, "Crisp", "clarity")
        XCTAssertEqual(labels(stack), ["Grainy", "Crisp"])
        XCTAssertEqual(stack.recipe.look?.adjustments.modifiedParams, [.grain, .clarity])
        XCTAssertEqual(stack.recipe.masks.count, 1)

        var other = stack
        other.remove(other.steps[0].id)
        XCTAssertEqual(other.recipe.look?.adjustments.modifiedParams, [.clarity])
        XCTAssertEqual(other.recipe.look?.request?.words, ["crisp"])
        XCTAssertTrue(other.recipe.masks.isEmpty, "the mask came with the other request")

        // Fading the first one is part of it, and the second builds on what is left.
        stack.go(to: 1)
        edit(&stack, "Grainy") { $0.setLookAmount(0.5) }
        XCTAssertEqual(stack.steps.count, 2)
        XCTAssertEqual(stack.finished.look?.adjustments[.grain], 13)
        XCTAssertEqual(stack.finished.masks[0].effective[.exposure], -0.5)

        stack.goToLatest()
        try ask(&stack, "Fresh", "warmth", startingOver: true)
        XCTAssertEqual(stack.recipe.look?.request?.words, ["fresh"])
        XCTAssertTrue(stack.recipe.masks.isEmpty)
    }

    // MARK: Masks

    func testSlidersInAMaskAreStepsOfTheirOwn() {
        var stack = EditStack()
        let mask = sky()
        edit(&stack, "Mask Sky") { $0.masks.append(mask) }
        edit(&stack, "Invert Mask") { $0.masks[0].isInverted = true }
        XCTAssertEqual(labels(stack), ["Mask Sky"], "still the same selection")
        edit(&stack, "Exposure") { $0.masks[0].adjustments[.exposure] = -1 }
        edit(&stack, "Contrast") { $0.global[.contrast] = 20 }
        edit(&stack, "Exposure") { $0.masks[0].adjustments[.exposure] = -1.5 }
        XCTAssertEqual(stack.rows.map(\.title), ["Mask Sky", "Exposure", "Contrast", "Exposure"])
        XCTAssertEqual(stack.rows.map(\.mask), [nil, "Sky", nil, "Sky"])
        XCTAssertEqual(stack.rows.last?.value, "-1.50")

        stack.go(to: 2)
        edit(&stack, "Exposure") { $0.masks[0].adjustments[.exposure] = -0.5 }
        XCTAssertEqual(stack.steps.count, 4)
        XCTAssertEqual(stack.finished.masks[0].adjustments[.exposure], -1)

        stack.remove(mask.id)
        XCTAssertEqual(stack.steps.count, 4, "that is no step")
        stack.remove(stack.steps[0].id)
        XCTAssertTrue(stack.finished.masks.isEmpty)
        XCTAssertEqual(stack.finished.global[.contrast], 20)
        XCTAssertEqual(stack.rows.map(\.hasEffect), [false, true, false])
    }

    func testAMaskThatCameWithSlidersIsAdjustedInItsOwnStep() {
        var stack = EditStack(), mask = sky()
        mask.adjustments[.exposure] = -0.5
        edit(&stack, "Moody Sky") { $0.masks.append(mask) }
        edit(&stack, "Exposure") { $0.masks[0].adjustments[.exposure] = -1 }
        XCTAssertEqual(labels(stack), ["Moody Sky"])
        edit(&stack, "Clarity") { $0.masks[0].adjustments[.clarity] = 30 }
        XCTAssertEqual(labels(stack), ["Moody Sky", "Clarity"])
        stack.remove(stack.steps[1].id)
        XCTAssertEqual(stack.finished.masks[0].adjustments.modifiedParams, [.exposure])
        XCTAssertEqual(stack.finished.masks[0].adjustments[.exposure], -1)
    }

    func testDeletingAMaskCanItselfBeTakenBack() {
        var stack = EditStack()
        let mask = sky()
        edit(&stack, "Mask Sky") { $0.masks.append(mask) }
        edit(&stack, "Contrast") { $0.global[.contrast] = 20 }
        edit(&stack, "Delete Mask") { $0.masks.removeAll { $0.id == mask.id } }
        XCTAssertEqual(stack.steps.count, 3)
        XCTAssertEqual(stack.referencedFiles, ["sky"], "going back still needs it")
        stack.remove(stack.steps[2].id)
        XCTAssertEqual(stack.recipe.masks, [mask])
    }

    func testBrushworkAndShapesKeepLaterChanges() {
        let brush = MaskComponent(source: .brush([])), radial = MaskComponent(source: .radial(RadialGradientMask(center: Point(0.5, 0.5), radiusX: 0.2, radiusY: 0.2)))
        func stroke(_ x: Float) -> BrushStroke { BrushStroke(points: [SIMD2(x, 0.5)]) }
        func strokes(_ recipe: Recipe) -> [Float] {
            guard case .brush(let strokes) = recipe.masks[0].components[0].source else { return [] }
            return strokes.map { $0.points[0].x }
        }
        func paint(_ x: Float) -> (inout Recipe) -> Void {
            { recipe in if case .brush(let old) = recipe.masks[0].components[0].source { recipe.masks[0].components[0].source = .brush(old + [stroke(x)]) } }
        }
        func shape(_ change: @escaping (inout RadialGradientMask) -> Void) -> (inout Recipe) -> Void {
            { recipe in
                guard case .radial(var g) = recipe.masks[0].components[1].source else { return }
                change(&g)
                recipe.masks[0].components[1].source = .radial(g)
            }
        }
        var stack = EditStack()
        edit(&stack, "Mask Brush") { $0.masks.append(Mask(name: "Brush", components: [brush, radial])) }
        edit(&stack, "Brush", paint(1))
        XCTAssertEqual(stack.steps.count, 1)
        edit(&stack, "Exposure") { $0.global[.exposure] = 1 }
        edit(&stack, "Brush", paint(2))
        edit(&stack, "Brush", paint(3))
        edit(&stack, "Feather", shape { $0.feather = 0.9 })
        XCTAssertEqual(labels(stack), ["Mask Brush", "Exposure", "Brush", "Feather"])
        stack.go(to: 1)
        edit(&stack, "Brush", paint(1.5))
        edit(&stack, "Radial Gradient", shape { $0.center = Point(0.1, 0.1) })
        XCTAssertEqual(strokes(stack.finished), [1, 1.5, 2, 3])
        guard case .radial(let g) = stack.finished.masks[0].components[1].source else { return XCTFail("no radial") }
        XCTAssertEqual(g.center, Point(0.1, 0.1))
        XCTAssertEqual(g.feather, 0.9)
    }

    // MARK: Crop

    func testTakingOutARotationKeepsLaterCropsOnTheirSubject() {
        var stack = EditStack()
        edit(&stack, "Rotate") { $0.geometry.rotateClockwise() }
        edit(&stack, "Exposure") { $0.global[.exposure] = 1 }
        edit(&stack, "Crop") { $0.geometry.crop = CropBox(center: Point(0.3, 0.6), size: Point(0.2, 0.4)) }
        edit(&stack, "Flip") { $0.geometry.flip() }
        edit(&stack, "Straighten") { $0.geometry.straighten = 3 }
        XCTAssertEqual(stack.steps.count, 5)
        func subject(_ recipe: Recipe) -> Point { recipe.geometry.photoPoint(fromOutput: Point(0.5, 0.5), source: photo) }
        let before = subject(stack.recipe)
        stack.remove(stack.steps[0].id)
        var after = subject(stack.recipe)
        XCTAssertEqual(after.x, before.x, accuracy: 1e-9)
        XCTAssertEqual(after.y, before.y, accuracy: 1e-9)
        XCTAssertEqual(stack.recipe.geometry.quarterTurns, 0)
        XCTAssertEqual(stack.recipe.geometry.straighten, 3)
        stack.remove(stack.steps[2].id)
        after = subject(stack.recipe)
        XCTAssertEqual(after.x, before.x, accuracy: 1e-9)
        XCTAssertFalse(stack.recipe.geometry.isFlipped)
        XCTAssertEqual(stack.recipe.geometry.straighten, -3, "mirrored, the horizon leans the other way")
    }

    func testRotatingAloneIsNoCrop() {
        var stack = EditStack()
        edit(&stack, "Crop") { $0.geometry.crop = CropBox(center: Point(0.3, 0.6), size: Point(0.1, 0.7)) }
        for _ in 0..<3 { edit(&stack, "Rotate") { $0.geometry.rotateClockwise() } }
        edit(&stack, "Flip") { $0.geometry.flip() }
        XCTAssertEqual(stack.steps.count, 2)
        XCTAssertEqual(stack.steps[1].edits.count, 1)
    }

    // MARK: Text and details

    func testWordingAndPlacingATextDontOverwriteEachOther() {
        var stack = EditStack()
        edit(&stack, "Add Text") { $0.markup.texts.append(TextItem(text: "Text")) }
        edit(&stack, "Edit Text") { $0.markup.texts[0].text = "Hello" }
        XCTAssertEqual(labels(stack), ["Add Text"])
        edit(&stack, "Exposure") { $0.global[.exposure] = 1 }
        edit(&stack, "Move Text") { $0.markup.texts[0].position = Point(0.2, 0.2) }
        stack.go(to: 1)
        edit(&stack, "Edit Text") { $0.markup.texts[0].text = "Bye" }
        XCTAssertEqual(stack.finished.markup.texts[0].text, "Bye")
        XCTAssertEqual(stack.finished.markup.texts[0].position, Point(0.2, 0.2))
    }

    func testDetailsAreKeptPerField() {
        let original = PhotoDetails([.make: .text("Canon"), .iso: .number(100)])
        var stack = EditStack()
        edit(&stack, "Photo Info") {
            $0.details.set(.make, to: nil, original: original)
            $0.details.set(.artist, to: .text("Ada"), original: original)
        }
        edit(&stack, "Exposure") { $0.global[.exposure] = 1 }
        edit(&stack, "Photo Info") {
            $0.details.set(.iso, to: .number(200), original: original)
            $0.details.set(.artist, to: nil, original: original)
        }
        XCTAssertEqual(stack.recipe.details.fields, [.make, .iso])
        stack.remove(stack.steps[0].id)
        XCTAssertEqual(stack.recipe.details.applied(to: original), PhotoDetails([.make: .text("Canon"), .iso: .number(200)]))
    }

    // MARK: Repairs

    func testRepairsAreRedoneOnlyWhenWhatIsUnderThemChanges() throws {
        func heal(_ patch: String, x: Int, over below: [HealStroke]) -> HealStroke {
            var heal = HealStroke(mode: .heal, stroke: BrushStroke(), sourceOffset: Point(0.05, 0))
            heal.patchID = patch
            heal.patchRect = PixelRect(x: x, y: 100, width: 100, height: 100)
            heal.basis = heal.basis(in: below, photo: photo)
            return heal
        }
        // The second reads from 200 pixels to the right, where the first is. The third is far from both.
        let a = heal("a", x: 300, over: []), b = heal("b", x: 100, over: [a]), c = heal("c", x: 2000, over: [a, b])
        XCTAssertEqual(b.basis, ["a"])
        XCTAssertEqual(c.basis, [])
        var stack = EditStack()
        for heal in [a, b, c] { edit(&stack, "Heal") { $0.heals.append(heal) } }
        XCTAssertNil(stack.staleRepair(photo: photo))

        stack.remove(stack.steps[0].id)
        let stale = try XCTUnwrap(stack.staleRepair(photo: photo))
        XCTAssertEqual(stale, EditStack.Repair(heal: b, below: []))
        var redone = stale.heal
        redone.patchID = "b2"
        redone.basis = redone.basis(in: stale.below, photo: photo)
        stack.update(stale.heal, to: redone)
        XCTAssertNil(stack.staleRepair(photo: photo))
        XCTAssertEqual(stack.recipe.heals.map(\.patchID), ["b2", "c"])
    }

    func testOldRepairsCountAsRightTheWayTheyAre() {
        var recipe = Recipe()
        for (i, x) in [100, 150].enumerated() {
            recipe.heals.append(HealStroke(stroke: BrushStroke(), patchID: "\(i)", patchRect: PixelRect(x: x, y: 0, width: 100, height: 100)))
        }
        var stack = EditStack(nil, for: recipe)
        XCTAssertNil(stack.staleRepair(photo: photo))
        stack.recordMissingBases(photo: photo)
        XCTAssertEqual(stack.recipe.heals.map(\.basis), [[], ["0"]])
        XCTAssertNil(stack.staleRepair(photo: photo))
        stack.remove(stack.steps[0].id)
        XCTAssertEqual(stack.staleRepair(photo: photo)?.heal.patchID, "1")
    }

    // MARK: Saving

    func testAnEditFromBeforeThereWereStepsIsDividedIntoSome() {
        var recipe = Recipe()
        recipe.look = AppliedLook(id: "noir", amount: 0.5, adjustments: Adjustments([.contrast: 40]))
        recipe.global = Adjustments([.exposure: 1, .contrast: 5, .temperature: 10])
        recipe.masks = [sky(), sky()]
        recipe.geometry.rotateClockwise()
        recipe.geometry.straighten = 2
        let stack = EditStack(nil, for: recipe, lookName: "Noir")
        XCTAssertEqual(labels(stack), ["Noir", "Light", "Color", "Sky", "Sky", "Crop"])
        XCTAssertEqual(stack.recipe, recipe)
        XCTAssertTrue(stack.isLatest)
        XCTAssertTrue(EditStack(nil, for: Recipe()).steps.isEmpty)
    }

    func testStepsSurviveSavingAndNeverOutrankTheRecipe() throws {
        var stack = EditStack()
        edit(&stack, "No Look") { $0.setLook(AppliedLook(id: "noir", adjustments: Adjustments([.contrast: 40]))) }
        edit(&stack, "Exposure") { $0.global[.exposure] = 0.1 }
        edit(&stack, "No Look") { $0.setLook(nil) }
        edit(&stack, "Exposure") { $0.global[.exposure] = 0.3 }
        edit(&stack, "Aspect Square") {
            $0.geometry.aspect = .square
            $0.geometry.crop = CropBox()
        }
        edit(&stack, "Contrast") { $0.global[.contrast] = 1 }
        edit(&stack, "Reset Crop") { $0.geometry = GeometryEdit() }
        var project = Project(name: "Test", original: "a.jpg", recipe: stack.finished, stack: stack)
        project.snapshots = [Project.Snapshot(name: "One", recipe: stack.finished, stack: stack)]
        let copy = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(copy, project)
        XCTAssertEqual(EditStack(copy.stack, for: copy.recipe), stack)

        // Something else changed the recipe, so the steps no longer say how it came about.
        var changed = copy.recipe
        changed.global[.contrast] = 50
        XCTAssertEqual(labels(EditStack(copy.stack, for: changed)), ["Light"])
        XCTAssertEqual(EditStack(copy.stack, for: changed).recipe, changed)

        // A step from a version that knows more than this one.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? [String: Any])
        json["stack"] = [["id": UUID().uuidString, "label": "Magic", "edits": [["magic": ["_0": 1]]]]]
        let newer = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(newer.recipe, project.recipe)
        XCTAssertEqual(EditStack(newer.stack, for: newer.recipe).recipe, project.recipe)
        json["stack"] = nil
        XCTAssertNil(try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: json)).stack)
    }

    // MARK: Everything at once

    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// Makes every kind of edit at any place in the stack. What was on screen has to stay on screen, and a stack that
    /// is saved and opened again has to lead to the very same photo.
    func testAnyMixOfEditsReplaysToWhatWasOnScreen() throws {
        for seed in 1...40 {
            var dice = Dice(state: UInt64(seed)), stack = EditStack()
            for _ in 0..<60 {
                switch Int.random(in: 0..<10, using: &dice) {
                case 0: stack.go(to: Int.random(in: 0...stack.steps.count, using: &dice))
                case 1: if let step = stack.steps.randomElement(using: &dice) { stack.remove(step.id) }
                case 2:
                    let below = stack.recipe(after: max(stack.position - 1, 0)), look = LookLibrary.builtIn.randomElement(using: &dice)!
                    if Bool.random(using: &dice) {
                        stack.pickLook(look.name) { $0.setLook(AppliedLook(id: look.id, adjustments: look.adjustments)) }
                        XCTAssertEqual(stack.recipe.look?.id, look.id, "seed \(seed)")
                    } else {
                        let smart = LookLibrary.adaptive.randomElement(using: &dice)!
                        stack.pickLook(smart.name) { $0.masks.append(smart.mask(.detected(DetectedMask(kind: smart.target, rasterID: "a")))) }
                        XCTAssertEqual(stack.current?.smartLook?.id, smart.id, "seed \(seed)")
                    }
                    XCTAssertTrue((0...stack.steps.count).contains { stack.recipe(after: $0) == below }, "seed \(seed)")
                default:
                    var recipe = stack.recipe
                    let isAbsolute = change(&recipe, &dice)
                    let below = stack.recipe(after: max(stack.position - 1, 0)), count = stack.steps.count
                    stack.record(recipe, as: "Edit", isAbsolute: isAbsolute)
                    XCTAssertEqual(Edit.list(from: stack.recipe, to: recipe), [], "seed \(seed)")
                    if stack.steps.count == count, stack.position > 0 {
                        XCTAssertEqual(stack.recipe(after: stack.position - 1), below, "earlier steps are left alone, seed \(seed)")
                    }
                }
            }
            XCTAssertEqual(EditStack(nil, for: stack.finished).recipe, stack.finished, "seed \(seed)")
            let project = Project(name: "Test", original: "a.jpg", recipe: stack.finished, stack: stack)
            let copy = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
            XCTAssertEqual(copy.stack?.steps, stack.steps, "seed \(seed)")
            XCTAssertEqual(copy.stack?.finished, copy.recipe, "seed \(seed)")
        }
    }

    /// Does one thing the editor can do. Returns whether it sets sliders outright.
    private func change(_ recipe: inout Recipe, _ dice: inout Dice) -> Bool {
        func number(_ range: ClosedRange<Double>) -> Double { Double.random(in: range, using: &dice) }
        func tone(_ a: inout Adjustments) {
            switch Int.random(in: 0..<6, using: &dice) {
            case 0: a.curves[CurveChannel.allCases.randomElement(using: &dice)!] = ToneCurve([Point(0, number(0...0.3)), Point(1, 1)])
            case 1: a.mixer[HueBand.allCases.randomElement(using: &dice)!].hue = number(-100...100)
            case 2: a.grading[GradeZone.allCases.randomElement(using: &dice)!] = GradeWheel(hue: number(0...360), saturation: number(0...100), luminance: number(-100...100))
            case 3: a.isMonochrome.toggle()
            default:
                let param = [Param.exposure, .contrast, .vignette, .vignetteFeather, .grain].randomElement(using: &dice)!
                a[param] = Bool.random(using: &dice) ? param.spec.neutral : number(param.spec.range)
            }
        }
        let mask = recipe.masks.indices.randomElement(using: &dice), text = recipe.markup.texts.indices.randomElement(using: &dice)
        switch Int.random(in: 0..<20, using: &dice) {
        case 0: recipe.setLook(LookLibrary.builtIn.randomElement(using: &dice).map { AppliedLook(id: $0.id, adjustments: $0.adjustments) })
        case 1: recipe.setLook(nil)
        case 2, 3: recipe.setLookAmount(number(0...1.5))
        case 4:
            var planned = PlannedEdit(EditPlan(), extras: [.square])
            tone(&planned.global)
            var found = sky()
            tone(&found.adjustments)
            recipe.add(planned, words: "words", to: recipe.look?.id, startingOver: Bool.random(using: &dice), found: [found], source: photo)
        case 5: recipe.masks.append(Mask(name: "Brush", components: [MaskComponent(source: .brush([]))]))
        case 6: if let mask { recipe.masks.remove(at: mask) }
        case 7, 8: if let mask { tone(&recipe.masks[mask].adjustments) }
        case 9:
            guard let mask else { break }
            recipe.masks[mask].components.append(MaskComponent(op: .subtract, source: .luminance(LumaRangeMask(low: number(0...0.5)))))
            if recipe.masks[mask].components.count > 3 { recipe.masks[mask].components.removeFirst() }
        case 10:
            guard let mask, let last = recipe.masks[mask].components.indices.last else { break }
            switch recipe.masks[mask].components[last].source {
            case .brush(let strokes): recipe.masks[mask].components[last].source = .brush(strokes + [BrushStroke(radius: number(0...1))])
            case .luminance(var range):
                range.high = number(0.5...1)
                recipe.masks[mask].components[last].source = .luminance(range)
            default: recipe.masks[mask].components[last].isInverted.toggle()
            }
        case 11:
            var heal = HealStroke(stroke: BrushStroke(), patchID: UUID().uuidString)
            heal.patchRect = PixelRect(x: Int(number(0...3000)), y: 0, width: 200, height: 200)
            recipe.heals.append(heal)
        case 12: if let heal = recipe.heals.indices.randomElement(using: &dice) { recipe.heals[heal].patchID = "moved" }
        case 13: recipe.geometry.rotateClockwise()
        case 14: recipe.geometry.flip()
        case 15:
            recipe.geometry.straighten = number(-45...45)
            recipe.geometry.crop = CropBox(center: Point(number(0...1), 0.5), size: Point(0.3, number(0...1)))
        case 16:
            recipe.blur = LensBlur(isEnabled: Bool.random(using: &dice), amount: number(0...100))
            recipe.fixesRedEye.toggle()
        case 17: recipe.markup.texts.append(TextItem(text: "Text"))
        case 18:
            guard let text else { break }
            if Bool.random(using: &dice) { recipe.markup.texts.remove(at: text) } else { recipe.markup.texts[text].position.x = number(0...1) }
        default:
            tone(&recipe.global)
            return Bool.random(using: &dice)
        }
        return false
    }
}
