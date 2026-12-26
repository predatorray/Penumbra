import XCTest
@testable import PenumbraCore

final class PixelTests: XCTestCase {
    // MARK: Brush

    private func stroke(_ points: [SIMD2<Float>], _ change: (inout BrushStroke) -> Void = { _ in }) -> BrushStroke {
        var s = BrushStroke(points: points, radius: 0.1, feather: 0.3, flow: 1, density: 1)
        change(&s)
        return s
    }

    func testIncrementalPaintingMatchesPaintingAtOnce() {
        let points = (0..<40).map { SIMD2<Float>(0.1 + Float($0) * 0.02, 0.5 + sin(Float($0) / 4) * 0.2) }
        var line = stroke([]) { $0.flow = 0.4 }
        let live = BrushCanvas(width: 200, height: 150)
        for p in points { line.points.append(p); live.update(to: [line]) }
        let once = BrushCanvas(width: 200, height: 150)
        once.update(to: [line])
        XCTAssertEqual(live.raster, once.raster)
        XCTAssertFalse(live.update(to: [line]))
    }

    func testUndoingAStrokeRepaints() {
        let a = stroke([SIMD2(0.2, 0.5)]), b = stroke([SIMD2(0.8, 0.5)])
        let canvas = BrushCanvas(width: 100, height: 100)
        canvas.update(to: [a])
        let before = canvas.raster
        canvas.update(to: [a, b])
        XCTAssertNotEqual(canvas.raster, before)
        canvas.update(to: [a])
        XCTAssertEqual(canvas.raster, before)
    }

    func testDensityCapsAndEraserClears() {
        let canvas = BrushCanvas(width: 100, height: 100)
        let soft = stroke([SIMD2(0.5, 0.5), SIMD2(0.5, 0.5), SIMD2(0.52, 0.5)]) { $0.density = 0.5 }
        canvas.update(to: [soft])
        XCTAssertEqual(Double(canvas.raster[50, 50]), 127.5, accuracy: 1)
        canvas.update(to: [soft, stroke([SIMD2(0.5, 0.5)]) { $0.isEraser = true }])
        XCTAssertEqual(canvas.raster[50, 50], 0)
    }

    func testEdgeAwareBrushStaysOnItsSideOfAnEdge() {
        var guide = RGBRaster(width: 100, height: 100)
        for y in 0..<100 { for x in 50..<100 { guide[x, y] = SIMD3(1, 1, 1) } }
        let canvas = BrushCanvas(width: 100, height: 100, guide: guide)
        canvas.update(to: [stroke([SIMD2(0.46, 0.5)]) { $0.isEdgeAware = true }])
        XCTAssertEqual(canvas.raster[46, 50], 255)
        XCTAssertEqual(canvas.raster[52, 50], 0)
    }

    func testRegionGrowStopsAtEdges() {
        var image = RGBRaster(width: 60, height: 40)
        for y in 0..<40 { for x in 0..<30 { image[x, y] = SIMD3(0.2, 0.4 + Float(x) * 0.001, 0.8) } }
        for y in 0..<40 { for x in 30..<60 { image[x, y] = SIMD3(0.7, 0.4, 0.2) } }
        XCTAssertEqual(RegionGrow.select(in: image, seed: Point(0.1, 0.5)).coverage, 0.5, accuracy: 0.001)
    }

    // MARK: Scene regions

    func testLandscapeClassesComeFromLabelNames() {
        let labels = ["--", "person", "sky (other)", "mountain", "rock", "sea"]
        let classes: [Int32] = [2, 2, 2, 3, 4, 0, 5, 1]
        XCTAssertEqual(LandscapeClass.present(in: classes, labels: labels, minimum: 0.2), [.sky, .mountains])
        let raster = LandscapeClass.mountains.raster(from: classes, width: 4, height: 2, labels: labels)
        XCTAssertEqual(raster.pixels, [0, 0, 0, 255, 255, 0, 0, 0])
    }

    // MARK: Inpainting plan

    private func hole(_ w: Int, _ h: Int, _ rects: [PixelRect]) -> GrayRaster {
        var m = GrayRaster(width: w, height: h)
        for r in rects { for y in r.y..<r.maxY { for x in r.x..<r.maxX { m[x, y] = 255 } } }
        return m
    }

    private func assertCovered(_ mask: GrayRaster, _ tiles: [PixelRect], scale: Double, line: UInt = #line) {
        for y in 0..<mask.height {
            for x in 0..<mask.width where mask[x, y] > 0 {
                let px = Int(Double(x) * scale), py = Int(Double(y) * scale)
                XCTAssertTrue(tiles.contains { px >= $0.x && px < $0.maxX && py >= $0.y && py < $0.maxY },
                              "(\(px),\(py)) not covered", line: line)
            }
        }
    }

    func testSmallSpotUsesOneCropWithContext() {
        let mask = hole(1000, 750, [PixelRect(x: 500, y: 300, width: 40, height: 40)])
        let tiles = InpaintPlanner.tiles(hole: mask, scale: 4, photo: (4000, 3000))
        XCTAssertEqual(tiles.count, 1)
        XCTAssertEqual(tiles[0].width, 512)
        assertCovered(mask, tiles, scale: 4)
    }

    func testPowerLineIsWalkedNotShrunk() {
        let mask = hole(1000, 750, [PixelRect(x: 0, y: 300, width: 1000, height: 3)])
        let tiles = InpaintPlanner.tiles(hole: mask, scale: 4, photo: (4000, 3000))
        XCTAssertGreaterThan(tiles.count, 5)
        XCTAssertTrue(tiles.allSatisfy { $0.width == 512 })
        assertCovered(mask, tiles, scale: 4)
    }

    func testTilesStayInsideThePhoto() {
        let photo = PixelRect(x: 0, y: 0, width: 4000, height: 3000)
        for r in [PixelRect(x: 0, y: 0, width: 20, height: 20), PixelRect(x: 900, y: 700, width: 100, height: 50),
                  PixelRect(x: 100, y: 50, width: 800, height: 650)] {
            let mask = hole(1000, 750, [r])
            let tiles = InpaintPlanner.tiles(hole: mask, scale: 4, photo: (4000, 3000))
            XCTAssertFalse(tiles.isEmpty)
            for t in tiles { XCTAssertTrue(photo.contains(t), "\(t)"); XCTAssertEqual(t.width, t.height) }
            assertCovered(mask, tiles, scale: 4)
        }
        XCTAssertTrue(InpaintPlanner.tiles(hole: hole(10, 10, []), scale: 1, photo: (10, 10)).isEmpty)
    }

    // MARK: Healing

    func testHealMatchesToneAcrossTheSeam() {
        let w = 80, h = 60
        var destination = RGBRaster(width: w, height: h), source = destination
        for y in 0..<h {
            for x in 0..<w {
                let texture: Float = (x + y) % 2 == 0 ? 0.01 : -0.01
                let ramp = 0.3 + Float(x) / Float(w) * 0.4
                destination[x, y] = SIMD3(repeating: ramp)
                source[x, y] = SIMD3(repeating: 0.1 + texture)
            }
        }
        let mask = hole(w, h, [PixelRect(x: 20, y: 15, width: 40, height: 30)])
        let out = SeamlessClone.heal(destination: destination, source: source, mask: mask)
        XCTAssertEqual(out[5, 5], destination[5, 5])
        for (x, y) in [(20, 30), (40, 30), (59, 30), (40, 15)] {
            XCTAssertEqual(out[x, y].x, destination[x, y].x, accuracy: 0.025, "tone follows the ramp at \(x),\(y)")
        }
        XCTAssertGreaterThan(abs(out[40, 30].x - out[41, 30].x), 0.01, "texture survives")
    }

    func testBestOffsetFindsMatchingTexture() {
        // Vertical bands: a good source is directly above or below, or a whole period to the side.
        let w = 120, h = 120
        var image = RGBRaster(width: w, height: h)
        for y in 0..<h { for x in 0..<w { image[x, y] = SIMD3(repeating: (x / 20) % 2 == 0 ? 0.2 : 0.8) } }
        let mask = hole(w, h, [PixelRect(x: 55, y: 55, width: 12, height: 12)])
        let offset = SeamlessClone.bestOffset(in: image, mask: mask)
        XCTAssertNotNil(offset)
        XCTAssertTrue(offset!.x % 40 == 0, "\(offset!)")
        XCTAssertTrue(abs(offset!.x) > 12 || abs(offset!.y) > 12)
    }

    func testGrainMatchAddsOnlyWhatIsMissing() {
        let w = 96, h = 96
        var noisy = RGBRaster(width: w, height: h)
        var state: UInt64 = 99
        let mask = hole(w, h, [PixelRect(x: 30, y: 30, width: 36, height: 36)])
        for y in 0..<h {
            for x in 0..<w {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                let n = Float(state >> 40) / Float(1 << 24) - 0.5
                noisy[x, y] = SIMD3(repeating: 0.5 + (mask[x, y] > 0 ? 0 : n * 0.08))
            }
        }
        let target = GrainMatch.noiseLevel(noisy, mask: mask, inside: false)
        let out = GrainMatch.apply(to: noisy, mask: mask)
        XCTAssertEqual(GrainMatch.noiseLevel(out, mask: mask, inside: true), target, accuracy: target * 0.25)
        XCTAssertEqual(out[2, 2], noisy[2, 2])
        let clean = RGBRaster(width: w, height: h, pixels: [Float](repeating: 0.5, count: w * h * 3))
        XCTAssertEqual(GrainMatch.apply(to: clean, mask: mask), clean)
    }
}
