import XCTest
@testable import PenumbraCore

final class GeometryTests: XCTestCase {
    private let photo = Point(4000, 3000)

    private func assertEqual(_ a: Point, _ b: Point, accuracy: Double = 1e-6, _ message: String = "", line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: accuracy, message, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: accuracy, message, line: line)
    }

    private func samples() -> [GeometryEdit] {
        var out: [GeometryEdit] = []
        for turns in 0..<4 {
            for flipped in [false, true] {
                for angle in [-45.0, -12, 0, 3, 30] {
                    for (v, h) in [(0.0, 0.0), (60, 0), (-40, 70), (100, -100)] {
                        var g = GeometryEdit()
                        for _ in 0..<turns { g.rotateClockwise() }
                        if flipped { g.flip() }
                        g.straighten = angle
                        g.vertical = v
                        g.horizontal = h
                        out.append(g)
                        g.crop = CropBox(center: Point(0.3, 0.6), size: Point(0.9, 0.5))
                        out.append(g)
                    }
                }
            }
        }
        return out
    }

    func testUntouchedGeometryIsExactlyTheIdentity() {
        let g = GeometryEdit()
        XCTAssertTrue(g.isIdentity)
        assertEqual(g.outputSize(source: photo), photo)
        for p in [Point(0, 0), Point(4000, 3000), Point(123, 456)] { assertEqual(g.transform(source: photo).apply(p), p) }
    }

    func testNoEmptyCornersEver() {
        for g in samples() {
            let toSource = g.transform(source: photo).inverse, size = g.outputSize(source: photo)
            XCTAssertGreaterThan(size.x, 50); XCTAssertGreaterThan(size.y, 50)
            for corner in [Point(0, 0), Point(size.x, 0), size, Point(0, size.y)] {
                let p = toSource.apply(corner)
                XCTAssertTrue(p.x > -0.01 && p.y > -0.01 && p.x < photo.x + 0.01 && p.y < photo.y + 0.01, "\(g) -> \(p)")
            }
        }
    }

    func testTouchesMapBackToTheSamePhotoPixel() {
        for g in samples() {
            let t = g.transform(source: photo)
            for p in [Point(10, 20), Point(2000, 1500), Point(3900, 100)] {
                assertEqual(t.inverse.apply(t.apply(p)), p, accuracy: 1e-4)
            }
        }
    }

    func testQuarterTurnGoesClockwise() {
        var g = GeometryEdit()
        g.rotateClockwise()
        assertEqual(g.outputSize(source: photo), Point(3000, 4000))
        // The photo's top-left corner ends up top right.
        assertEqual(g.transform(source: photo).apply(Point(0, 0)), Point(3000, 0))
        for _ in 0..<3 { g.rotateClockwise() }
        XCTAssertTrue(g.isIdentity)
    }

    func testFlipMirrorsTheScreenAtAnyRotation() {
        for before in samples() {
            var after = before
            after.flip()
            let size = before.outputSize(source: photo)
            assertEqual(after.outputSize(source: photo), size, accuracy: 1e-3)
            for p in [Point(100, 200), Point(3000, 2500)] {
                let a = before.transform(source: photo).apply(p), b = after.transform(source: photo).apply(p)
                assertEqual(b, Point(size.x - a.x, a.y), accuracy: 1e-3, "\(before)")
            }
        }
    }

    func testRotatingTheScreenKeepsTheCroppedArea() {
        for before in samples() where before.crop != nil {
            var after = before
            after.rotateClockwise()
            let size = before.outputSize(source: photo)
            let p = Point(1700, 1300)
            let a = before.transform(source: photo).apply(p), b = after.transform(source: photo).apply(p)
            assertEqual(b, Point(size.y - a.y, a.x), accuracy: 1e-3, "\(before)")
        }
    }

    func testCropDragStopsAtTheEdge() {
        var g = GeometryEdit()
        g.straighten = 10
        let start = g.effectiveCrop(source: photo)
        let wide = g.resized(start, right: 5000, source: photo)
        XCTAssertTrue(g.contains(wide, source: photo))
        let smaller = g.resized(start, left: 400, source: photo)
        XCTAssertLessThan(smaller.size.x, start.size.x)
        // Dragging the left edge leaves the right edge alone.
        func rightEdge(_ box: CropBox) -> Double {
            Homography.rotation(degrees: 10).apply(box.center * photo).x + box.size.x * photo.x / 2
        }
        XCTAssertEqual(rightEdge(smaller), rightEdge(start), accuracy: 1e-6)
    }

    func testLockedRatioHolds() {
        let g = GeometryEdit()
        let start = g.largestCrop(source: photo, ratio: 1)
        XCTAssertEqual(start.size.x * photo.x, start.size.y * photo.y, accuracy: 1e-6)
        let next = g.resized(start, right: -600, ratio: 1, source: photo)
        XCTAssertEqual(next.size.x * photo.x, next.size.y * photo.y, accuracy: 1e-6)
        XCTAssertEqual(AspectRatio.threeFour.ratio(for: photo, landscape: true)!, 4.0 / 3, accuracy: 1e-9)
        XCTAssertNil(AspectRatio.free.ratio(for: photo, landscape: true))
    }

    func testFullFrameShowsTheWholePhoto() {
        for g in samples() {
            let frame = g.fullFrame(source: photo), t = g.transform(source: photo, frame: frame)
            let size = frame.size * g.orientedSize(photo)
            for corner in [Point(0, 0), Point(4000, 0), photo, Point(0, 3000)] {
                let p = t.apply(corner)
                XCTAssertTrue(p.x > -0.5 && p.y > -0.5 && p.x < size.x + 0.5 && p.y < size.y + 0.5)
            }
        }
    }
}
