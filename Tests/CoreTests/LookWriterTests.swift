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
}
