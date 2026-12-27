import CoreImage
import UIKit
import XCTest
@testable import Penumbra

final class ServiceTests: XCTestCase {
    func testEverySymbolExists() {
        var names = Tool.allCases.map(\.symbol) + Panel.allCases.map(\.symbol) + Param.allCases.map(\.spec.symbol)
        names += MaskOp.allCases.map(\.symbol) + LandscapeClass.allCases.map(\.symbol) + HealStroke.Mode.allCases.map(\.symbol)
        names += ["character.cursor.ibeam", "square.stack", "photo", "trash", "eye", "textformat", "info.circle"]
        for name in names { XCTAssertNotNil(UIImage(systemName: name), name) }
    }

    /// The eraser ships with the repository, so this always runs. Core ML picks the hardware.
    func testSmartEraseRemovesTheBoat() async throws {
        let folder = FileManager.default.temporaryDirectory
        let renderer = try PhotoRenderer(url: try DemoPhoto.write(), folder: folder, proxyLongSide: 1200)
        let stroke = BrushStroke(points: [SIMD2(0.31, 0.78), SIMD2(0.34, 0.74), SIMD2(0.36, 0.78)], radius: 0.035)
        let photo = await renderer.fullPhoto(Recipe())
        let patch = try await Retoucher(io: renderer.io).repair(HealStroke(mode: .erase, stroke: stroke), in: photo, area: nil)
        XCTAssertEqual(patch.mode, .erase)
        var heal = HealStroke(mode: .erase, stroke: stroke)
        heal.patchID = try await renderer.store(patch: patch.image)
        heal.patchRect = patch.rect
        var recipe = Recipe()
        recipe.heals = [heal]
        let area = CGRect(x: 2400 * 0.31, y: 1600 * (1 - 0.79), width: 2400 * 0.05, height: 1600 * 0.02)
        let before = renderer.io.rgb(photo.cropped(to: area), width: 8, height: 4)
        let after = renderer.io.rgb(await renderer.fullPhoto(recipe).cropped(to: area), width: 8, height: 4)
        func redness(_ r: RGBRaster) -> Float { (0..<8).map { r[$0, 2].x - r[$0, 2].z }.reduce(0, +) / 8 }
        XCTAssertGreaterThan(redness(before), 0.2)
        XCTAssertLessThan(redness(after), redness(before) * 0.5)
    }

    func testOptionalModelsRunWhenBundled() async throws {
        let renderer = try PhotoRenderer(url: try DemoPhoto.write(), folder: FileManager.default.temporaryDirectory, proxyLongSide: 1200)
        let photo = await renderer.analysisPhoto(Recipe()), detector = Detector(io: renderer.io)
        if ModelLibrary.Model.scene.isBundled {
            let labels = try await detector.scene(in: photo).labels
            XCTAssertFalse(LandscapeClass.indexTable(labels: labels).isEmpty)
        }
        if ModelLibrary.Model.depth.isBundled {
            let depth = try await detector.depth(in: photo)
            XCTAssertGreaterThan(Int(depth.pixels.max()!) - Int(depth.pixels.min()!), 100)
        }
        if ModelLibrary.canSelectObjects {
            let boat = try await detector.object(in: photo, prompts: [.init(point: Point(0.335, 0.782))])
            XCTAssertLessThan(boat.coverage, 0.05)
            XCTAssertGreaterThan(boat[boat.width * 335 / 1000, boat.height * 782 / 1000], 128)
        }
    }

    /// Tilts a level photo and asks for the angle that would undo it.
    func testHorizonIsTurnedTheRightWay() async throws {
        let renderer = try PhotoRenderer(url: try DemoPhoto.write(), folder: FileManager.default.temporaryDirectory, proxyLongSide: 1200)
        var recipe = Recipe()
        recipe.geometry.straighten = 6
        let tilted = RenderPipeline.applyGeometry(await renderer.analysisPhoto(Recipe()), recipe.geometry)
        guard let angle = try? await Detector(io: renderer.io).horizon(in: tilted) else { throw XCTSkip("Vision found no horizon here") }
        XCTAssertEqual(angle, -6, accuracy: 3)
    }

    @MainActor
    func testEditsSurviveClosingAndReopening() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProjectStore(root: root)
        let project = try store.add(try DemoPhoto.write(), name: "Test")
        let settings = AppSettings(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let editor = EditorModel(project: project, store: store, settings: settings)
        await editor.open(proxyLongSide: 800)
        editor.editAdjustments("Exposure") { $0[.exposure] = 1 }
        editor.editGeometry("Rotate") { $0.rotateClockwise() }
        editor.undo()
        await editor.close()
        let reopened = try XCTUnwrap(ProjectStore(root: root).projects.first)
        XCTAssertEqual(reopened.recipe.global[.exposure], 1)
        XCTAssertTrue(reopened.recipe.geometry.isIdentity)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.thumbnailURL(reopened).path))
    }
}
