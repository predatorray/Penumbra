import XCTest
@testable import PenumbraCore

final class LookWriterTests: XCTestCase {
    // MARK: Measuring

    func testMeasuresFollowTheEye() {
        let grey = measure(.init(0.5, 0.5, 0.5)), bright = measure(.init(0.8, 0.8, 0.8))
        XCTAssertGreaterThan(bright.brightness, grey.brightness + 0.1)
        XCTAssertEqual(grey.colorfulness, 0, accuracy: 0.001)
        XCTAssertEqual(grey.contrast, 0, accuracy: 0.001)
        XCTAssertTrue(grey.hues.isEmpty)
        XCTAssertGreaterThan(measure(.init(0.7, 0.5, 0.3)).warmth, 0.03)
        XCTAssertLessThan(measure(.init(0.3, 0.5, 0.7)).warmth, -0.03)
        XCTAssertGreaterThan(measure(.init(0.8, 0.4, 0.7)).pinkness, 0.03)
        XCTAssertEqual(measure(.init(1, 1, 1)).blown, 1, accuracy: 0.001)
        XCTAssertEqual(measure(.init(0, 0, 0)).crushed, 1, accuracy: 0.001)
        XCTAssertEqual(measure(.init(0.2, 0.7, 0.2)).hues[.green] ?? 0, 1, accuracy: 0.001)
    }

    func testMeasuringPartOfAPhoto() {
        let halves = RGBRaster(width: 2, height: 1, pixels: [0, 0, 0, 1, 1, 1])
        XCTAssertEqual(PhotoMeasure(halves, within: GrayRaster(width: 2, height: 1, pixels: [0, 255])).brightness, 1, accuracy: 0.001)
        XCTAssertEqual(PhotoMeasure(halves, within: GrayRaster(width: 2, height: 1, pixels: [255, 0])).brightness, 0, accuracy: 0.001)
        XCTAssertEqual(PhotoMeasure(halves).brightness, 0.5, accuracy: 0.001)
    }

    func testMeasuringUndoesTheColorWheel() {
        let lab = PerceptualColor.oklab(srgb: PerceptualColor.srgb(lightness: 0.6, chroma: 0.08, hue: 145))
        XCTAssertEqual(lab.x, 0.6, accuracy: 0.001)
        XCTAssertEqual(hypot(lab.y, lab.z), 0.08, accuracy: 0.001)
        XCTAssertEqual(HueBand(hue: atan2(lab.z, lab.y) * 180 / .pi), .green)
    }

    func testTheNearestBandIsFoundAcrossZero() {
        XCTAssertEqual(HueBand(hue: 358), .magenta)
        XCTAssertEqual(HueBand(hue: 12), .red)
        XCTAssertEqual(HueBand(hue: -60), .purple)
        XCTAssertEqual(HueBand.turn(from: 350, to: 10), 20)
    }

    private func measure(_ c: SIMD3<Float>) -> PhotoMeasure {
        PhotoMeasure(RGBRaster(width: 4, height: 4, pixels: (0..<16).flatMap { _ in [c.x, c.y, c.z] }))
    }

    func testThePhotoIsDescribedInWords() {
        var brief = PhotoBrief()
        brief.measure.brightness = 0.3
        brief.measure.contrast = 0.2
        brief.measure.warmth = 0.05
        brief.measure.colorfulness = 0.04
        brief.measure.hues = [.orange: 0.6, .blue: 0.3, .red: 0.1]
        brief.labels = ["beach", "sunset"]
        brief.people = 2
        XCTAssertEqual(brief.summary, """
        Photo: wide, shows beach, sunset, 2 people
        Light: very dark, normal contrast
        Color: normal color, warm, mostly orange and blue
        """)
    }

    // MARK: Plans

    func testEveryWordTheModelCanSayMeansSomething() {
        for control in EditPlan.Control.allCases {
            let more = control.adjustments(level: 2)
            XCTAssertFalse(more.isNeutral, control.rawValue)
            XCTAssertNotEqual(more, control.adjustments(level: 1), control.rawValue)
            XCTAssertNotEqual(more, control.adjustments(level: -2), control.rawValue)
        }
        for change in EditPlan.ColorChange.allCases where change != .green {
            XCTAssertNotEqual(BandShift().applying(change, in: .green), BandShift(), change.rawValue)
        }
        for extra in EditReading.Extra.allCases {
            XCTAssertFalse(PlannedEdit(EditPlan(), extras: [extra]).isEmpty, extra.rawValue)
        }
        for look in LookLibrary.builtIn {
            XCTAssertEqual(PlannedEdit(EditPlan(look: look.name)).global, look.adjustments)
        }
        XCTAssertTrue(PlannedEdit(EditPlan()).isEmpty)
        XCTAssertEqual(ColorName.allCases.map(\.band), HueBand.allCases)
    }

    func testColorsTurnTheShortWay() {
        XCTAssertGreaterThan(BandShift().applying(.teal, in: .green).hue, 0)
        XCTAssertLessThan(BandShift().applying(.orange, in: .yellow).hue, 0)
        XCTAssertGreaterThan(BandShift().applying(.red, in: .magenta).hue, 0)
    }

    func testColorsArePeoplesNamesForWhatIsThere() {
        XCTAssertEqual(HueBand.purple.present(in: [.magenta: 0.05, .yellow: 0.9]), .magenta)
        XCTAssertEqual(HueBand.purple.present(in: [.purple: 0.03, .magenta: 0.4]), .purple)
        XCTAssertEqual(HueBand.red.present(in: [.magenta: 0.1, .orange: 0.2]), .orange)
        XCTAssertEqual(HueBand.red.present(in: [.blue: 1]), .red)
        let edit = PlannedEdit(EditPlan(colors: [.init(color: .purple, change: .vivid)]), hues: [.magenta: 0.05])
        XCTAssertGreaterThan(edit.global.mixer[.magenta].saturation, 0)
        XCTAssertEqual(edit.global.mixer[.purple], BandShift())
    }

    func testStepsForOneAreaShareAMask() {
        var plan = EditPlan()
        plan.steps = [.init(area: .sky, control: .brightness, amount: .less), .init(area: .photo, control: .contrast, amount: .more),
                      .init(area: .sky, control: .haze, amount: .less), .init(area: .sky, control: .vignette, amount: .more)]
        let edit = PlannedEdit(plan)
        XCTAssertEqual(edit.areas.map(\.area), [.sky])
        XCTAssertEqual(edit.areas[0].adjustments.modifiedParams, [.exposure, .dehaze], "a vignette makes no sense inside a mask")
        XCTAssertEqual(edit.global.modifiedParams, [.contrast])
    }

    func testTheFormOffersOnlyWhatApplies() {
        func names(_ reading: EditReading) -> [String] {
            guard case .object(let fields) = EditPlan.form(for: reading) else { return [] }
            return fields.map(\.name)
        }
        XCTAssertEqual(names(EditReading()), ["steps", "name"])
        XCTAssertEqual(names(EditReading(colors: [.green])), ["colors", "steps", "name"])
        XCTAssertEqual(names(EditReading(kind: .style)), ["look", "steps", "tints", "name"])
        guard case .object(let fields) = EditReading.form(areas: [.sky]), case .list(.choice(let areas), _) = fields[2].schema else { return XCTFail() }
        XCTAssertEqual(areas, ["sky"], "nothing that is not in the photo")
        guard case .object(let bare) = EditReading.form(areas: []), case .list(.choice(let none), _) = bare[2].schema else { return XCTFail() }
        XCTAssertFalse(none.isEmpty, "Apple's model does not take a choice of nothing")
    }

    /// The examples are what the model imitates, so they have to be answers the app can use.
    func testExamplesInThePromptsAreValidAnswers() throws {
        func answers(_ role: PlanningRole) -> [Data] {
            role.instructions.split(separator: "\n").filter { $0.hasPrefix("{") }.map { Data($0.utf8) }
        }
        XCTAssertGreaterThan(answers(.reader).count, 5)
        for json in answers(.reader) { _ = try JSONDecoder().decode(EditReading.self, from: json) }
        for role in [PlanningRole.adjuster, .stylist] {
            XCTAssertGreaterThan(answers(role).count, 3)
            for json in answers(role) {
                let plan = try JSONDecoder().decode(EditPlan.self, from: json)
                XCTAssertFalse(PlannedEdit(plan).isEmpty)
                XCTAssertFalse(plan.name.isEmpty)
                if let look = plan.look { XCTAssertTrue(LookLibrary.builtIn.contains { $0.name == look }, look) }
            }
        }
        // The smallest context Apple's model comes with is 4096 tokens, and the form and the answer need room too.
        for role in PlanningRole.allCases { XCTAssertLessThan(role.instructions.count, 5200, "\(role)") }
    }

    func testAForgottenBoxIsTickedFromTheWish() {
        var gray = EditReading(wish: "A Monochrome photo", kind: .tool)
        gray.tickWhatItWished()
        XCTAssertEqual(gray.extras, [.blackAndWhite])
        XCTAssertFalse(gray.needsSettings)
        var square = EditReading(wish: "a square crop", kind: .tool, extras: [.tall])
        square.tickWhatItWished()
        XCTAssertEqual(square.extras, [.square])
        var town = EditReading(wish: "a warmer town square")
        town.tickWhatItWished()
        XCTAssertEqual(town.extras, [])
    }

    // MARK: Checking

    func testAnEditThatFallsShortIsPushedFurther() async {
        var before = PhotoMeasure()
        before.brightness = 0.5
        var plan = EditPlan()
        plan.steps = [.init(control: .brightness, amount: .more)]
        // A photo that barely reacts: a stop moves it a third as far as usual.
        let settled = await EditCheck(plan, before: before).settle(PlannedEdit(plan).global) { settings in
            var after = before
            after.brightness += settings[.exposure] * 0.04
            return after
        }
        XCTAssertGreaterThan(settled[.exposure], 0.8)
        XCTAssertLessThan(settled[.exposure], 2)
    }

    func testAStyleCannotTurnBrighterIntoDarker() async {
        var plan = EditPlan(look: "Dusk")
        plan.steps = [.init(control: .brightness, amount: .slightlyMore)]
        let before = PhotoMeasure()
        let settled = await EditCheck(plan, before: before).settle(PlannedEdit(plan).global) { settings in
            var after = before
            after.brightness = settings[.exposure] * 0.12 - 0.05
            return after
        }
        XCTAssertGreaterThan(settled[.exposure] * 0.12 - 0.05, 0)
    }

    func testBlownHighlightsArePulledBack() {
        var after = PhotoMeasure()
        after.blown = 0.2
        let check = EditCheck(EditPlan(steps: [.init(control: .contrast, amount: .more)]), before: PhotoMeasure())
        after.contrast = 0.02
        XCTAssertLessThan(check.correction(after: after)?[.highlights] ?? 0, 0)
        after.blown = 0
        XCTAssertNil(check.correction(after: after))
    }

    func testABrightSkyIsPulledDownOnlyUntilItsDetailIsBack() async {
        let settled = await EditCheck(EditPlan(), before: PhotoMeasure()).settle(Adjustments()) { settings in
            var after = PhotoMeasure()
            after.blown = settings[.highlights] <= -10 ? 0 : 0.37
            return after
        }
        XCTAssertEqual(settled[.highlights], -10)
    }

    func testDarkeningIsNotMistakenForLessContrast() {
        var before = PhotoMeasure(), after = PhotoMeasure()
        (before.brightness, before.contrast) = (0.6, 0.2)
        (after.brightness, after.contrast) = (0.48, 0.17)
        let check = EditCheck(EditPlan(steps: [.init(control: .contrast, amount: .more)]), before: before)
        XCTAssertGreaterThan(check.change(.contrast, to: after), 1)
    }

    func testAGoodEditIsLeftAlone() async {
        let plan = EditPlan(steps: [.init(control: .texture, amount: .more)])
        let global = PlannedEdit(plan).global
        let settled = await EditCheck(plan, before: PhotoMeasure()).settle(global) { _ in PhotoMeasure() }
        XCTAssertEqual(settled, global)
    }

    // MARK: From words to a recipe

    private struct Script: PlanningModel {
        let answers: [PlanningRole: String]
        func fill(_ form: PlanSchema, as role: PlanningRole, prompt: String) async throws -> Data {
            guard let answer = answers[role] else { throw CancellationError() }
            return Data(answer.utf8)
        }
    }

    func testPlainCorrectionsAndMoodsGoToDifferentRoles() async throws {
        let style = Script(answers: [.reader: #"{"wish":"dark","kind":"style","areas":[],"colors":[],"extras":["black and white"],"cannot":[]}"#,
                                     .stylist: #"{"look":"Dusk","steps":[],"tints":[{"tones":"shadows","color":"teal"}],"name":" Quiet. "}"#])
        let written = try await LookWriter(model: style) { _, _ in PhotoMeasure() }.write("moody", brief: PhotoBrief())
        XCTAssertEqual(written.edit.name, "Quiet")
        XCTAssertTrue(written.edit.global.isMonochrome)
        XCTAssertEqual(written.edit.global.grading.shadows.hue, HueBand.aqua.hueAngle)

        let tool = Script(answers: [.reader: #"{"wish":"square","kind":"tool","areas":[],"colors":[],"extras":["crop square"],"cannot":["add an object"]}"#])
        let cropped = try await LookWriter(model: tool) { _, _ in PhotoMeasure() }.write("square, with a cat", brief: PhotoBrief())
        XCTAssertEqual(cropped.edit.aspect?.ratio, .square)
        XCTAssertTrue(cropped.edit.global.isNeutral)
        XCTAssertEqual(cropped.reading.cannot, [.adding])
    }

    func testOnlyAreasThatAreFoundAreEditedAndEachIsChecked() async throws {
        let script = Script(answers: [.reader: #"{"wish":"","kind":"adjust","areas":["subject","sky"],"colors":[],"extras":[],"cannot":[]}"#,
                                      .adjuster: #"{"steps":[{"area":"subject","control":"brightness","amount":"more"},{"area":"sky","control":"brightness","amount":"less"}],"name":"Dog"}"#])
        let written = try await LookWriter(model: script) { settings, area in
            guard area != .sky else { return nil }
            var measure = PhotoMeasure()
            // Nearly black, so light changes it very little.
            measure.brightness = area == .subject ? 0.15 * pow(2, settings[.exposure] / 3) : 0.5
            return measure
        }.write("I can't see the dog", brief: PhotoBrief(areas: [.subject, .sky]))
        XCTAssertEqual(written.edit.areas.map(\.area), [.subject])
        XCTAssertGreaterThan(written.edit.areas[0].adjustments[.exposure], 0.9)
        XCTAssertTrue(written.edit.global.isNeutral)
    }

    private func planned(_ json: String, extras: [EditReading.Extra] = []) throws -> PlannedEdit {
        PlannedEdit(try JSONDecoder().decode(EditPlan.self, from: Data(json.utf8)), extras: extras)
    }

    func testAWrittenLookBuildsOnTheLookInUseAndTakesItsMasksWithIt() throws {
        let dusk = try XCTUnwrap(LookLibrary.builtIn.first { $0.name == "Dusk" })
        var recipe = Recipe()
        recipe.look = AppliedLook(id: dusk.id, adjustments: dusk.adjustments)
        let mine = Mask(name: "Mine", components: [])
        recipe.masks = [mine]
        let edit = try planned(#"{"steps":[{"control":"contrast","amount":"more"}],"name":"Bold"}"#)
        let sky = Mask(name: "Sky", components: [], adjustments: Adjustments([.exposure: -1]))
        recipe.add(edit, words: "bold", to: "Dusk", found: [sky], source: Point(4000, 3000))
        XCTAssertEqual(recipe.effectiveGlobal, dusk.adjustments.adding(edit.global))
        XCTAssertEqual(recipe.look?.request?.words, ["Dusk", "bold"])
        XCTAssertEqual(recipe.masks.map(\.name), ["Mine", "Sky"])

        recipe.setLookAmount(0.5)
        XCTAssertEqual(recipe.masks.map(\.amount), [1, 0.5])
        recipe.setLook(nil)
        XCTAssertEqual(recipe.masks, [mine])
        XCTAssertTrue(recipe.effectiveGlobal.isNeutral)
    }

    func testCropsAndBlurLeaveTheLookAlone() throws {
        var recipe = Recipe()
        let noir = AppliedLook(id: "noir", amount: 0.7, adjustments: Adjustments([.contrast: 30]))
        recipe.look = noir
        recipe.add(PlannedEdit(EditPlan(), extras: [.blur, .wide, .straighten]), words: "wide and level", angle: 2, canBlur: true, source: Point(4000, 3000))
        XCTAssertEqual(recipe.look, noir)
        XCTAssertTrue(recipe.blur.isEnabled)
        XCTAssertEqual(recipe.geometry.straighten, 2)
        let shape = recipe.geometry.outputSize(source: Point(4000, 3000))
        XCTAssertEqual(shape.x / shape.y, 16.0 / 9, accuracy: 0.01)
    }

    func testALookWithoutANameIsCalledWhatWasAsked() {
        var recipe = Recipe()
        recipe.add(PlannedEdit(EditPlan(), extras: [.blackAndWhite]), words: "black and white", source: Point(3, 2))
        XCTAssertEqual(recipe.look?.request?.name, "black and white")
    }

    func testBuildingOnAFadedLookKeepsWhatIsOnScreen() throws {
        var recipe = Recipe()
        let first = try planned(#"{"steps":[{"control":"contrast","amount":"more"}],"name":"One"}"#)
        let sky = Mask(name: "Sky", components: [], adjustments: Adjustments([.exposure: -1]))
        recipe.add(first, words: "one", found: [sky], source: Point(3, 2))
        recipe.setLookAmount(0.5)
        recipe.add(try planned(#"{"steps":[{"control":"warmth","amount":"more"}],"name":"Two"}"#), words: "two", source: Point(3, 2))
        XCTAssertEqual(recipe.look?.amount, 1)
        XCTAssertEqual(recipe.look?.adjustments[.contrast], first.global[.contrast] / 2)
        XCTAssertGreaterThan(recipe.look?.adjustments[.temperature] ?? 0, 0)
        XCTAssertEqual(recipe.masks[0].effective[.exposure], -0.5)
        XCTAssertEqual(recipe.look?.request?.words, ["one", "two"])
        XCTAssertEqual(recipe.look?.request?.name, "Two")

        recipe.add(first, words: "again", startingOver: true, source: Point(3, 2))
        XCTAssertEqual(recipe.look?.request?.words, ["again"])
        XCTAssertTrue(recipe.masks.isEmpty)
    }

    func testAWrittenLookIsSavedAndPastedWithoutForeignMasks() throws {
        var recipe = Recipe()
        let sky = Mask(name: "Sky", components: [MaskComponent(source: .detected(DetectedMask(kind: .sky, rasterID: "a.png")))])
        recipe.add(try planned(#"{"look":"Dusk","steps":[],"name":"Late"}"#), words: "late", found: [sky], source: Point(3, 2))
        let saved = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(recipe))
        XCTAssertEqual(saved, recipe)

        var other = Recipe()
        other.paste(recipe)
        XCTAssertEqual(other.look?.request?.name, "Late")
        XCTAssertEqual(other.look?.request?.maskIDs, [])
        XCTAssertTrue(other.masks.isEmpty)
    }
}
