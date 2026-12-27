import XCTest
@testable import Penumbra

/// The stack of steps as the editor uses it. How steps are replayed is covered by the core tests.
@MainActor
final class StepTests: XCTestCase {
    private var root: URL!
    private var store: ProjectStore!
    private let settings = AppSettings(defaults: UserDefaults(suiteName: UUID().uuidString)!)

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        store = ProjectStore(root: root)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    private func openEditor(_ project: Project? = nil) async throws -> EditorModel {
        let project = try project ?? store.add(try DemoPhoto.write(width: 600, height: 400), name: "Test")
        let editor = EditorModel(project: project, store: store, settings: settings)
        await editor.open(proxyLongSide: 600)
        return editor
    }

    /// Closes the photo and opens it again from what is on disk.
    private func reopen(_ editor: EditorModel) async throws -> EditorModel {
        await editor.close()
        store = ProjectStore(root: root)
        return try await openEditor(try XCTUnwrap(store.projects.first))
    }

    private func drag(_ param: Param, to value: Double, in editor: EditorModel) {
        editor.begin(param.spec.title)
        editor.set(param, to: value / 2)
        editor.set(param, to: value)
        editor.commit()
    }

    /// Exposure, contrast, then a rotation.
    private func edited() async throws -> EditorModel {
        let editor = try await openEditor()
        drag(.exposure, to: 1, in: editor)
        drag(.contrast, to: 30, in: editor)
        editor.editGeometry("Rotate") { $0.rotateClockwise() }
        XCTAssertEqual(editor.stack.steps.map(\.label), ["Exposure", "Contrast", "Rotate"])
        XCTAssertTrue(editor.stack.isLatest)
        return editor
    }

    func testGoingBackShowsOnlyWhatWasDoneUntilThen() async throws {
        let editor = try await edited()
        editor.go(to: editor.stack.steps[1].id)
        XCTAssertEqual(editor.stepLabel, "Step 2 of 3")
        XCTAssertEqual(editor.recipe.global[.contrast], 30)
        XCTAssertTrue(editor.recipe.geometry.isIdentity)
        editor.go(to: editor.stack.steps[0].id)
        XCTAssertEqual(editor.recipe.global.modifiedParams, [.exposure])
        editor.go(to: nil)
        XCTAssertTrue(editor.recipe.isUnedited)
        XCTAssertEqual(editor.stack.steps.count, 3)
        editor.goToLatest()
        XCTAssertEqual(editor.recipe.global.modifiedParams, [.exposure, .contrast])
        XCTAssertFalse(editor.recipe.geometry.isIdentity)
    }

    func testAnAdjustedStepCarriesThroughToTheLatest() async throws {
        let editor = try await edited()
        editor.go(to: editor.stack.steps[0].id)
        drag(.exposure, to: -0.5, in: editor)
        XCTAssertEqual(editor.stack.steps.map(\.label), ["Exposure", "Contrast", "Rotate"], "the step itself was changed")
        XCTAssertEqual(editor.stack.position, 1, "and is still the one on screen")
        editor.goToLatest()
        XCTAssertEqual(editor.recipe.global[.exposure], -0.5)
        XCTAssertEqual(editor.recipe.global[.contrast], 30)
        XCTAssertFalse(editor.recipe.geometry.isIdentity)
    }

    func testSomethingElseInBetweenBecomesAStepOfItsOwn() async throws {
        let editor = try await edited()
        editor.go(to: editor.stack.steps[0].id)
        drag(.vignette, to: -20, in: editor)
        XCTAssertEqual(editor.stack.steps.map(\.label), ["Exposure", Param.vignette.spec.title, "Contrast", "Rotate"])
        XCTAssertEqual(editor.stepLabel, "Step 2 of 4")
        editor.goToLatest()
        XCTAssertEqual(editor.recipe.global.modifiedParams, [.exposure, .contrast, .vignette])
    }

    func testARemovedStepIsGoneFromTheResultAndCanComeBack() async throws {
        let editor = try await edited()
        editor.removeStep(editor.stack.steps[0].id)
        XCTAssertTrue(editor.stack.isLatest)
        XCTAssertEqual(editor.recipe.global.modifiedParams, [.contrast])
        XCTAssertEqual(editor.undoLabel, "Remove Exposure")
        editor.undo()
        XCTAssertEqual(editor.stack.steps.count, 3)
        XCTAssertEqual(editor.recipe.global[.exposure], 1)
    }

    func testUndoingAnEarlierChangeKeepsTheLatestOnScreen() async throws {
        let editor = try await edited()
        editor.go(to: editor.stack.steps[0].id)
        drag(.exposure, to: 2, in: editor)
        editor.goToLatest()
        editor.undo()
        XCTAssertTrue(editor.stack.isLatest)
        XCTAssertEqual(editor.recipe.global[.exposure], 1)
        editor.redo()
        XCTAssertTrue(editor.stack.isLatest)
        XCTAssertEqual(editor.recipe.global[.exposure], 2)
    }

    func testLookingAtAStepIsNothingToUndo() async throws {
        let editor = try await edited()
        let entries = editor.history.undoStack.count
        for step in editor.stack.steps { editor.go(to: step.id) }
        editor.go(to: nil)
        editor.goToLatest()
        XCTAssertEqual(editor.history.undoStack.count, entries)
    }

    func testClosingOnAnEarlierStepStillSavesTheWholeEdit() async throws {
        let editor = try await edited()
        editor.go(to: editor.stack.steps[0].id)
        let reopened = try await reopen(editor)
        XCTAssertEqual(store.projects.first?.recipe.global.modifiedParams, [.exposure, .contrast])
        XCTAssertEqual(reopened.stack.steps.map(\.label), ["Exposure", "Contrast", "Rotate"])
        XCTAssertTrue(reopened.stack.isLatest)
        XCTAssertFalse(reopened.recipe.geometry.isIdentity)
        XCTAssertFalse(reopened.history.canUndo)
    }

    func testAPhotoEditedBeforeThereWereStepsGetsThem() async throws {
        let project = try store.add(try DemoPhoto.write(width: 600, height: 400)) {
            $0.recipe.global[.exposure] = 1
            $0.recipe.look = LookLibrary.starters.first.map { AppliedLook(id: $0.id, adjustments: $0.adjustments) }
        }
        let editor = try await openEditor(project)
        XCTAssertEqual(editor.recipe, project.recipe)
        XCTAssertEqual(Set(editor.stack.steps.map(\.label)), [try XCTUnwrap(LookLibrary.starters.first?.name), Panel.light.title])
    }

    func testTryingOutLooksIsOneStepAndUndoGoesBackThroughThem() async throws {
        let editor = try await openEditor()
        drag(.exposure, to: 1, in: editor)
        let looks = LookLibrary.starters.prefix(3)
        for look in looks { editor.apply(look) }
        XCTAssertEqual(editor.stack.steps.map(\.label), ["Exposure", looks[2].name])
        XCTAssertEqual(editor.recipe.look?.id, looks[2].id)
        XCTAssertEqual(editor.recipe.global[.exposure], 1)
        editor.undo()
        XCTAssertEqual(editor.recipe.look?.id, looks[1].id)
        editor.apply(nil as Look?)
        XCTAssertEqual(editor.stack.steps.map(\.label), ["Exposure"])
    }

    func testASmartLookTakesTurnsWithTheOthers() async throws {
        guard ModelLibrary.Model.scene.isBundled else { throw XCTSkip("The scene model is not in this build") }
        let editor = try await openEditor()
        let noir = try XCTUnwrap(LookLibrary.starters.first { $0.id == "noir" })
        editor.apply(noir)
        for look in LookLibrary.adaptive where look.target == .sky {
            await editor.apply(look)
            XCTAssertNil(editor.message)
            XCTAssertEqual(editor.stack.steps.map(\.label), [look.name])
            XCTAssertEqual(editor.recipe.masks.map(\.name), [look.name])
            XCTAssertNil(editor.recipe.look)
            XCTAssertEqual(editor.smartLook?.id, look.id)
        }
        // Another look is picked while the sky is still being looked for.
        let sky = try XCTUnwrap(LookLibrary.adaptive.first { $0.target == .sky })
        let search = Task { await editor.apply(sky) }
        for _ in 0..<1000 where editor.activity == nil { await Task.yield() }
        XCTAssertNotNil(editor.activity)
        editor.apply(noir)
        await search.value
        XCTAssertEqual(editor.stack.steps.map(\.label), [noir.name])
        XCTAssertTrue(editor.recipe.masks.isEmpty)
    }

    func testAStepOpensTheControlsItWasMadeWith() async throws {
        let editor = try await edited()
        editor.insertTestMask()
        drag(.clarity, to: 40, in: editor)
        let mask = try XCTUnwrap(editor.selectedMaskID)
        editor.tool = .looks
        editor.showsControls = false
        editor.go(to: editor.stack.steps[1].id)
        XCTAssertEqual(editor.tool, .adjust)
        XCTAssertTrue(editor.showsControls, "they were hidden")
        XCTAssertEqual(editor.param, .contrast)
        XCTAssertEqual(editor.revealed?.panel, .light)
        editor.go(to: editor.stack.steps.last?.id)
        XCTAssertEqual(editor.tool, .mask)
        XCTAssertEqual(editor.selectedMaskID, mask)
        XCTAssertEqual(editor.param, .clarity)
        drag(.clarity, to: 10, in: editor)
        XCTAssertEqual(editor.recipe.masks.first?.adjustments[.clarity], 10, "the sliders work on the mask again")
        editor.go(to: editor.stack.steps[0].id)
        XCTAssertNil(editor.selectedMaskID, "the mask isn't there yet")
    }

    func testAVersionComesBackWithItsSteps() async throws {
        let editor = try await edited()
        editor.go(to: editor.stack.steps[1].id)
        editor.saveSnapshot(named: "Before rotating")
        editor.revert()
        XCTAssertTrue(editor.stack.steps.isEmpty)
        XCTAssertTrue(editor.recipe.isUnedited)
        editor.apply(try XCTUnwrap(editor.project.snapshots.first))
        XCTAssertEqual(editor.stack.steps.map(\.label), ["Exposure", "Contrast"])
        XCTAssertTrue(editor.stack.isLatest)
    }

    /// The second repair was made over the first, so taking out the first has to change the pixels of the second.
    func testRepairsAreMadeAgainWithoutTheOneBelow() async throws {
        let editor = try await openEditor()
        editor.tool = .heal
        editor.healMode = .heal
        await editor.heal(BrushStroke(points: [SIMD2(0.5, 0.5)], radius: 0.03))
        await editor.heal(BrushStroke(points: [SIMD2(0.51, 0.5)], radius: 0.03))
        XCTAssertNil(editor.message)
        let first = editor.recipe.heals[0], second = editor.recipe.heals[1]
        XCTAssertEqual(editor.stack.steps.count, 2)
        editor.removeStep(editor.stack.steps[0].id)
        for _ in 0..<500 where editor.recipe.heals.first?.patchID == second.patchID { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(editor.recipe.heals.map(\.id), [second.id])
        XCTAssertNotEqual(editor.recipe.heals.first?.patchID, second.patchID)
        for _ in 0..<100 where editor.activity != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(editor.activity)

        editor.undo()
        XCTAssertEqual(editor.recipe.heals, [first, second], "the pixels from before still fit")
        await editor.close()
        XCTAssertNil(editor.message)
    }
}

private extension EditorModel {
    /// A gradient needs no detector.
    func insertTestMask() {
        tool = .mask
        let mask = Mask(name: "Gradient", components: [MaskComponent(source: .linear(LinearGradientMask(start: Point(0.5, 0.1), end: Point(0.5, 0.6))))])
        edit("Mask Gradient") { $0.masks.append(mask) }
        selectMask(mask.id)
    }
}
