import XCTest
@testable import Penumbra

@MainActor
final class RequestTests: XCTestCase {
    /// Gives the same answers to every request, however it is worded.
    private struct Script: PlanningModel {
        var reading: String
        var plan = #"{"steps":[],"name":""}"#
        func fill(_ form: PlanSchema, as role: PlanningRole, prompt: String) async throws -> Data {
            Data((role == .reader ? reading : plan).utf8)
        }
    }

    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    override func tearDown() async throws {
        PlanningModels.stand = nil
        try? FileManager.default.removeItem(at: root)
    }

    private func openEditor() async throws -> EditorModel {
        let store = ProjectStore(root: root)
        let project = try store.add(try DemoPhoto.write(width: 1200, height: 800), name: "Test")
        let editor = EditorModel(project: project, store: store, settings: AppSettings(defaults: UserDefaults(suiteName: UUID().uuidString)!))
        await editor.open(proxyLongSide: 800)
        return editor
    }

    private func ask(_ words: String, _ editor: EditorModel, startingOver: Bool = false) async {
        editor.writeLook(words, startingOver: startingOver)
        while editor.isWritingLook { try? await Task.sleep(for: .milliseconds(50)) }
    }

    func testAWrittenLookIsOneStepInTheLookSlot() async throws {
        let editor = try await openEditor()
        PlanningModels.stand = Script(reading: #"{"wish":"dark","kind":"style","areas":[],"colors":[],"extras":["crop square"],"cannot":[]}"#,
                                      plan: #"{"look":"Dusk","steps":[{"control":"brightness","amount":"less"}],"tints":[],"name":"Quiet Evening"}"#)
        XCTAssertTrue(PlanningModels.isAvailable)
        await ask("moody and square", editor)
        XCTAssertEqual(editor.recipe.look?.id, LookRequest.lookID)
        XCTAssertEqual(editor.lookRequest?.words, ["moody and square"])
        XCTAssertEqual(editor.lookRequest?.name, "Quiet Evening")
        XCTAssertLessThan(try XCTUnwrap(editor.recipe.look?.adjustments[.exposure]), -0.2)
        XCTAssertEqual(editor.crop.size.x * 1200, editor.crop.size.y * 800, accuracy: 2)
        XCTAssertEqual(editor.requestDraft, "")
        XCTAssertNil(editor.message)
        XCTAssertNil(editor.activity)

        editor.undo()
        XCTAssertTrue(editor.recipe.isUnedited)
        XCTAssertFalse(editor.history.canUndo)
    }

    func testASecondRequestBuildsOnTheFirst() async throws {
        let editor = try await openEditor()
        let reading = #"{"wish":"","kind":"adjust","areas":[],"colors":[],"extras":[],"cannot":[]}"#
        PlanningModels.stand = Script(reading: reading, plan: #"{"steps":[{"control":"grain","amount":"more"}],"name":"Grainy"}"#)
        await ask("grain", editor)
        PlanningModels.stand = Script(reading: reading, plan: #"{"steps":[{"control":"clarity","amount":"more"}],"name":"Crisp"}"#)
        await ask("crisper", editor)
        XCTAssertEqual(editor.lookRequest?.words, ["grain", "crisper"])
        XCTAssertEqual(editor.recipe.look?.adjustments.modifiedParams, [.grain, .clarity])
        await ask("just crisp", editor, startingOver: true)
        XCTAssertEqual(editor.lookRequest?.words, ["just crisp"])
        XCTAssertEqual(editor.recipe.look?.adjustments.modifiedParams, [.clarity])
    }

    func testAnImpossibleRequestSaysSoAndChangesNothing() async throws {
        let editor = try await openEditor()
        PlanningModels.stand = Script(reading: #"{"wish":"no boat","kind":"impossible","areas":[],"colors":[],"extras":[],"cannot":["remove an object"]}"#)
        await ask("remove the boat", editor)
        XCTAssertTrue(editor.recipe.isUnedited)
        XCTAssertEqual(editor.message, EditReading.Limit.removing.advice)
        XCTAssertEqual(editor.requestDraft, "remove the boat", "the words are still there to change")
    }

    func testAnAreaBecomesAMaskThatLeavesWithTheLook() async throws {
        guard ModelLibrary.Model.scene.isBundled else { throw XCTSkip("The scene model is not in this build") }
        let editor = try await openEditor()
        PlanningModels.stand = Script(reading: #"{"wish":"a darker sky","kind":"adjust","areas":["sky"],"colors":[],"extras":[],"cannot":[]}"#,
                                      plan: #"{"steps":[{"area":"sky","control":"brightness","amount":"less"}],"name":"Low Sky"}"#)
        await ask("darker sky", editor)
        XCTAssertEqual(editor.recipe.masks.count, 1)
        XCTAssertEqual(editor.lookRequest?.maskIDs, editor.recipe.masks.map(\.id))
        editor.apply(nil as Look?)
        XCTAssertTrue(editor.recipe.masks.isEmpty)
    }

    /// The real model, on a device or a Mac that has one: `xcodebuild test -only-testing:PenumbraTests/RequestTests`.
    /// Run this after changing anything in `EditPrompt`. The log shows what became of each request.
    func testAppleModelUnderstandsRequests() async throws {
        guard PlanningModels.isAvailable else { throw XCTSkip("No Apple Intelligence here") }
        typealias Check = (LookWriter.Result, _ moved: (EditCheck.Axis) -> Double) -> Bool
        let requests: [(String, Check)] = [
            ("brighten it a bit", { $1(.brightness) > 0.4 && $0.plan.look == nil }),
            ("make it a lot darker", { $1(.brightness) < -1.5 }),
            ("warmer", { $1(.warmth) > 0.4 && $0.plan.look == nil }),
            ("too yellow", { $1(.warmth) < -0.4 }),
            ("cooler and a little darker", { $1(.warmth) < -0.4 && $1(.brightness) < -0.3 }),
            ("slightly less saturated", { $1(.color) < -0.3 && abs($1(.brightness)) < 1 }),
            ("less contrast, more matte", { $1(.contrast) < -0.4 }),
            ("make the colors pop", { $1(.color) > 0.4 }),
            ("black and white", { result, _ in result.edit.global.isMonochrome }),
            ("noir", { result, _ in result.edit.global.isMonochrome }),
            ("moody", { $1(.brightness) < -0.4 && $0.plan.look != nil }),
            ("golden hour", { $1(.warmth) > 0.4 }),
            ("cinematic", { result, _ in result.plan.look != nil }),
            ("old film photo", { result, _ in result.edit.global[.grain] > 0 }),
            ("a cold winter morning", { $1(.warmth) < -0.4 }),
            ("make the sky darker", { result, _ in result.edit.areas.contains { $0.area == .sky && $0.adjustments[.exposure] < 0 } }),
            ("crop it to a square", { result, _ in result.edit.aspect?.ratio == .square && result.edit.global.isNeutral }),
            ("straighten it", { result, _ in result.edit.straightens && result.edit.global.isNeutral }),
            ("remove the boat", { result, _ in result.reading.cannot == [.removing] && result.edit.isEmpty }),
            ("add a rainbow", { result, _ in result.reading.cannot == [.adding] && result.edit.isEmpty }),
        ]
        let renderer = try PhotoRenderer(url: try DemoPhoto.write(), folder: FileManager.default.temporaryDirectory, proxyLongSide: 1200)
        let rendered = await renderer.still(Recipe(), longSide: 512)
        let still = try XCTUnwrap(rendered)
        let model = try XCTUnwrap(PlanningModels.model(for: renderer.io.picture(still)))
        var brief = PhotoBrief(areas: [.sky, .mountains, .water])
        brief.measure = await renderer.measure(Adjustments(), on: still)

        var failed: [String] = []
        for (words, isRight) in requests {
            let result = try await LookWriter(model: model) { settings, _ in await renderer.measure(settings, on: still) }.write(words, brief: brief)
            let after = await renderer.measure(result.edit.global, on: still)
            let right = isRight(result) { EditCheck(result.plan, before: brief.measure).change($0, to: after) }
            print(right ? "ok  " : "FAIL", words, "|", result.reading, "|", result.plan)
            if !right { failed.append(words) }
        }
        XCTAssertLessThanOrEqual(failed.count, requests.count / 5, "Misunderstood: \(failed)")
    }
}
