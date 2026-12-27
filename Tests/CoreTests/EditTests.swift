import XCTest
@testable import PenumbraCore

final class EditTests: XCTestCase {
    // MARK: Parameters

    func testEveryParamHasASpecAndAPanel() {
        for param in Param.allCases {
            XCTAssertTrue(param.spec.range.contains(param.spec.neutral), "\(param)")
            XCTAssertEqual(Panel.allCases.filter { $0.params.contains(param) }.count, 1, "\(param)")
        }
    }

    func testEverydayControlsLeadTheirPanel() {
        // Everything in the Photos app's Adjust tab comes before the controls it does not have.
        let basics: Set<Param> = [.exposure, .brilliance, .highlights, .shadows, .contrast, .brightness, .blackPoint,
                                  .saturation, .vibrance, .temperature, .tint, .sharpness, .clarity, .noiseReduction, .vignette]
        for panel in [Panel.light, .color, .effects, .detail] {
            let count = panel.params.filter(basics.contains).count
            XCTAssertTrue(panel.params.prefix(count).allSatisfy(basics.contains), "\(panel)")
        }
    }

    func testValuesClampAndNeutralIsNotStored() {
        var a = Adjustments()
        a[.exposure] = 99
        XCTAssertEqual(a[.exposure], 5)
        a[.exposure] = 0
        XCTAssertTrue(a.isNeutral)
        a[.grainSize] = 25
        XCTAssertTrue(a.isNeutral, "a shape control at its default is not an edit")
    }

    func testScalingLeavesShapeControlsAlone() {
        let a = Adjustments([.vignette: -40, .vignetteFeather: 80, .exposure: 1])
        let half = a.scaled(by: 0.5)
        XCTAssertEqual(half[.vignette], -20)
        XCTAssertEqual(half[.exposure], 0.5)
        XCTAssertEqual(half[.vignetteFeather], 80)
        XCTAssertTrue(Adjustments([.contrast: 30]).scaled(by: 0).isNeutral)
    }

    func testScalingBelowZeroDoesTheOpposite() {
        var a = Adjustments([.contrast: 40, .grain: 20])
        a.isMonochrome = true
        a.mixer[.green].hue = 10
        a.grading.shadows = GradeWheel(hue: 200, saturation: 30)
        a.curves.luma = ToneCurve([Point(0, 0.1), Point(0.5, 0.6), Point(1, 1)])
        let opposite = a.scaled(by: -1.5)
        XCTAssertEqual(opposite[.contrast], -60)
        XCTAssertEqual(opposite[.grain], 0, "there is no less than none")
        XCTAssertFalse(opposite.isMonochrome)
        XCTAssertEqual(opposite.mixer[.green].hue, -15)
        XCTAssertEqual(opposite.grading.shadows, GradeWheel(hue: 200, saturation: -45), "the same distance the other way")
        XCTAssertEqual(opposite.curves.luma.points[1].y, 0.35, accuracy: 1e-9)
        XCTAssertEqual(opposite.curves.luma.points[0].y, 0)
    }

    func testLookPlusSlidersAddUp() {
        var recipe = Recipe()
        recipe.look = AppliedLook(id: "x", amount: 0.5, adjustments: Adjustments([.contrast: 40]))
        recipe.global[.contrast] = 10
        XCTAssertEqual(recipe.effectiveGlobal[.contrast], 30)
        XCTAssertEqual(recipe.global[.contrast], 10, "the slider keeps showing what the user set")
    }

    func testBuiltInLooksAreUniqueAndDoSomething() {
        XCTAssertEqual(Set(LookLibrary.builtIn.map(\.id)).count, LookLibrary.builtIn.count)
        for look in LookLibrary.builtIn { XCTAssertFalse(look.adjustments.isNeutral, look.id) }
        for look in LookLibrary.adaptive {
            for param in look.adjustments.modifiedParams { XCTAssertTrue(param.spec.maskable, "\(look.id) \(param)") }
        }
    }

    // MARK: Curves

    func testCurveIsMonotoneAndHitsItsPoints() {
        let curve = ToneCurve([Point(0, 0), Point(0.2, 0.5), Point(0.25, 0.52), Point(0.8, 0.55), Point(1, 1)])
        for p in curve.points { XCTAssertEqual(curve.value(at: p.x), p.y, accuracy: 1e-9) }
        let table = curve.table(500)
        for (a, b) in zip(table, table.dropFirst()) { XCTAssertGreaterThanOrEqual(b, a - 1e-9) }
    }

    func testCurveEditingKeepsOrder() {
        var curve = ToneCurve.identity
        XCTAssertEqual(curve.insert(Point(0.5, 0.6)), 1)
        XCTAssertNil(curve.insert(Point(0.505, 0.2)), "too close to the last one")
        curve.move(1, to: Point(5, 0.7))
        XCTAssertLessThan(curve.points[1].x, 1)
        curve.remove(0)
        XCTAssertEqual(curve.points.count, 3, "ends stay")
        curve.remove(1)
        XCTAssertTrue(curve.isIdentity)
    }

    func testComposedCurvesApplyLookFirst() {
        var look = ToneCurves(), user = ToneCurves()
        look.luma = ToneCurve([Point(0, 0.2), Point(1, 1)])
        user.luma = ToneCurve([Point(0, 0), Point(1, 0.5)])
        let table = look.composed(with: user).table(256)
        XCTAssertEqual(table[0], 0.1, accuracy: 0.002)
        XCTAssertEqual(table[255 * 3], 0.5, accuracy: 0.002)
        XCTAssertEqual(ToneCurves().table(16).count, 48)
    }

    // MARK: Panels

    func testEverydayToolsComeBeforeSpecialistOnes() {
        XCTAssertEqual(Panel.allCases, [.light, .color, .effects, .detail, .curve, .mixer, .blur, .grading, .optics])
        XCTAssertEqual(Panel.light.params.suffix(2), [.whites, .blacks])
        XCTAssertEqual(Panel.color.params.last, .hue)
    }

    func testShapeControlsComeAfterWhatTheyShape() throws {
        for panel in Panel.allCases {
            for (i, param) in panel.params.enumerated() {
                guard let parent = param.spec.parent else { continue }
                XCTAssertLessThan(try XCTUnwrap(panel.params.firstIndex(of: parent), "\(param)"), i, "\(param)")
            }
        }
    }

    func testMasksListOnlyWhatWorksInsideThem() {
        XCTAssertEqual(Panel.maskable, [.light, .color, .effects, .detail, .curve, .mixer, .grading])
        XCTAssertEqual(Panel.effects.params(inMask: true), [.clarity, .texture, .dehaze, .drama, .glow])
        XCTAssertEqual(Panel.effects.params(inMask: false), Panel.effects.params)
    }

    // MARK: History

    func testOneDragIsOneUndoStep() {
        var history = History<Int>()
        var value = 0
        for next in 1...50 { history.begin("Exposure", from: value); value = next }
        history.commit(to: value)
        XCTAssertEqual(history.undoStack.count, 1)
        XCTAssertEqual(history.undo(from: value), 0)
        XCTAssertEqual(history.redo(from: 0), 50)
        history.begin("No change", from: 50)
        history.commit(to: 50)
        XCTAssertEqual(history.undoStack.count, 1)
    }

    func testNewEditClearsRedoAndLimitHolds() {
        var history = History<Int>(limit: 3)
        for i in 0..<10 { history.begin("e", from: i); history.commit(to: i + 1) }
        XCTAssertEqual(history.undoStack.count, 3)
        _ = history.undo(from: 10)
        history.begin("e", from: 9)
        history.commit(to: 42)
        XCTAssertFalse(history.canRedo)
    }

    // MARK: Saving

    func testRecipeSurvivesSaving() throws {
        var recipe = Recipe()
        recipe.look = AppliedLook(id: "noir", amount: 0.7, adjustments: LookLibrary.builtIn[3].adjustments)
        recipe.global[.exposure] = 0.7
        recipe.global.curves.red = ToneCurve([Point(0, 0), Point(0.4, 0.5), Point(1, 1)])
        recipe.geometry.rotateClockwise()
        recipe.geometry.crop = CropBox(center: Point(0.4, 0.5), size: Point(0.3, 0.3))
        recipe.heals = [HealStroke(stroke: BrushStroke(points: [SIMD2(0.1, 0.2)]), patchID: "p1",
                                   patchRect: PixelRect(x: 1, y: 2, width: 3, height: 4))]
        let sources: [MaskSource] = [
            .detected(DetectedMask(kind: .landscape(.water), rasterID: "w")), .detected(DetectedMask(kind: .person(1), rasterID: "q")),
            .brush([BrushStroke()]), .linear(LinearGradientMask(start: Point(0, 0), end: Point(0, 1))),
            .radial(RadialGradientMask(center: Point(0.5, 0.5), radiusX: 0.2, radiusY: 0.1)),
            .color(ColorRangeMask(samples: [SIMD3(1, 0, 0)])), .luminance(LumaRangeMask()), .depth(DepthRangeMask()),
        ]
        recipe.masks = [Mask(name: "All", components: sources.map { MaskComponent(op: .intersect, source: $0) },
                             adjustments: Adjustments([.dehaze: 20]))]
        let project = Project(name: "Test", original: "a.dng", recipe: recipe)
        let copy = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(copy.recipe, recipe)
        XCTAssertEqual(copy.referencedFiles, ["p1", "w", "q"])
    }

    func testPartialAndFutureFiles() throws {
        let old = try JSONDecoder().decode(Recipe.self, from: Data(#"{"version":1}"#.utf8))
        XCTAssertTrue(old.isUnedited)
        XCTAssertThrowsError(try JSONDecoder().decode(Recipe.self, from: Data(#"{"version":999}"#.utf8)))
    }

    func testPasteLeavesPhotoSpecificPartsBehind() {
        var source = Recipe(), target = Recipe()
        source.global[.contrast] = 20
        source.heals = [HealStroke(stroke: BrushStroke())]
        source.geometry.straighten = 5
        source.masks = [
            Mask(name: "Sky", components: [MaskComponent(source: .detected(DetectedMask(kind: .sky, rasterID: "s")))]),
            Mask(name: "Top", components: [MaskComponent(source: .linear(LinearGradientMask(start: Point(0, 0), end: Point(0, 1))))]),
        ]
        target.paste(source)
        XCTAssertEqual(target.global[.contrast], 20)
        XCTAssertTrue(target.heals.isEmpty)
        XCTAssertEqual(target.masks.map(\.name), ["Top"])
        XCTAssertEqual(target.geometry.straighten, 0)
    }

    // MARK: Auto

    private func histogram(center: Double, width: Double) -> ImageHistogram {
        let bins = (0..<256).map { exp(-pow((Double($0) / 255 - center) / width, 2)) }
        return ImageHistogram(red: bins, green: bins, blue: bins, luma: bins)
    }

    func testAutoToneMovesTheRightWay() {
        XCTAssertGreaterThan(AutoTone.suggest(histogram(center: 0.2, width: 0.08))[.exposure] ?? 0, 0.3)
        XCTAssertLessThan(AutoTone.suggest(histogram(center: 0.8, width: 0.08))[.exposure] ?? 0, -0.2)
        let good = AutoTone.suggest(histogram(center: 0.46, width: 0.3))
        XCTAssertEqual(good[.exposure] ?? 0, 0, accuracy: 0.05)
        XCTAssertNil(good[.temperature], "a neutral photo gets no colour cast")
    }

    func testAutoWhiteBalanceCoolsAWarmPhoto() {
        let warm = (0..<256).map { exp(-pow((Double($0) / 255 - 0.6) / 0.1, 2)) }
        let cool = (0..<256).map { exp(-pow((Double($0) / 255 - 0.4) / 0.1, 2)) }
        let mid = (0..<256).map { exp(-pow((Double($0) / 255 - 0.5) / 0.1, 2)) }
        let h = ImageHistogram(red: warm, green: mid, blue: cool, luma: mid)
        XCTAssertLessThan(AutoTone.suggest(h)[.temperature] ?? 0, 0)
    }

    // MARK: Export

    func testExportNeverEnlarges() {
        var settings = ExportSettings()
        XCTAssertEqual(settings.scale(for: Point(4000, 3000)), 1)
        settings.size = .longEdge(2000)
        XCTAssertEqual(settings.scale(for: Point(4000, 3000)), 0.5)
        XCTAssertEqual(settings.scale(for: Point(800, 600)), 1)
    }
}
