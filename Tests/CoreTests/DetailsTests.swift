import XCTest
@testable import PenumbraCore

final class DetailsTests: XCTestCase {
    private let taken = CameraClock.date("2024:05:01 18:30:00")!
    private let paris = GeoPoint(latitude: 48.8584, longitude: 2.2945)!

    private var original: PhotoDetails {
        PhotoDetails([.taken: .date(taken), .make: .text("Apple"), .aperture: .number(1.7799999713897705),
                      .shutter: .number(0.016666666666666666), .iso: .number(64), .focalLength35: .number(26), .place: .place(paris)])
    }

    private func draft(_ edit: DetailsEdit = DetailsEdit(), _ change: (inout DetailsDraft) -> Void) -> DetailsDraft {
        var draft = DetailsDraft(original: original, edit: edit)
        change(&draft)
        return draft
    }

    func testCameraClock() {
        XCTAssertEqual(CameraClock.text(taken), "2024:05:01 18:30:00")
        for bad in ["0000:00:00 00:00:00", "2024:04:31 10:00:00", "2024:05:01", "", "    :  :     :  :  "] {
            XCTAssertNil(CameraClock.date(bad), bad)
        }
        let tokyo = CameraClock.now(Date(timeIntervalSince1970: 0.7), in: TimeZone(secondsFromGMT: 9 * 3600)!)
        XCTAssertEqual(CameraClock.text(tokyo), "1970:01:01 09:00:00")
    }

    func testReadingCoordinates() {
        for text in ["48.8584, 2.2945", "48.8584 2.2945", "48.8584° N, 2.2945° E", " 48.8584n,2.2945e "] {
            XCTAssertEqual(GeoPoint(text), paris, text)
        }
        XCTAssertEqual(GeoPoint("33.5 S, 70.25 W"), GeoPoint(latitude: -33.5, longitude: -70.25))
        XCTAssertEqual(GeoPoint("-33.5, -70.25"), GeoPoint("33.5 S, 70.25 W"))
        for bad in ["", ",", "Paris", "Paris, France", "91, 0", "0, 181", "nan, nan", "-3 S, 4", "1, 2, 3", "48.8584"] {
            XCTAssertNil(GeoPoint(bad), bad)
        }
        XCTAssertEqual(GeoPoint(latitude: -33.5, longitude: 0.000004)!.text, "33.50000° S, 0.00000° E")
        XCTAssertEqual(GeoPoint(paris.text), paris, "what is shown can be typed back in")
    }

    func testNumbersReadLikeOnACamera() {
        XCTAssertEqual(original.summary, "ƒ/1.78  1/60  ISO 64  26 mm")
        XCTAssertEqual(DetailField.shutter.text(.number(0.5)), "1/2")
        XCTAssertEqual(DetailField.shutter.text(.number(0.4)), "0.4")
        XCTAssertEqual(PhotoDetails([.shutter: .number(30)]).summary, "30s")
        XCTAssertEqual(DetailField.shutter.value("1/250"), .number(1.0 / 250))
        XCTAssertEqual(DetailField.aperture.value(" 1,8 "), .number(1.8))
        for (field, bad) in [(DetailField.shutter, "1/0"), (.shutter, "1/"), (.shutter, "-1"), (.aperture, "1/2"), (.aperture, "0"),
                             (.iso, "100.5"), (.iso, "70000"), (.iso, "auto"), (.aperture, "nan"), (.focalLength, "inf")] {
            XCTAssertNil(field.value(bad), "\(field) \(bad)")
        }
    }

    func testLookingChangesNothing() {
        XCTAssertTrue(draft { _ in }.edit.isEmpty)
        // Typing a value and then the old one again counts as nothing, even though the file had more digits.
        let edited = draft { $0[.aperture] = "2.8"; $0[.make] = "Leica" }.edit
        XCTAssertEqual(edited.fields, [.aperture, .make])
        XCTAssertTrue(draft(edited) { $0[.aperture] = "1.78"; $0[.make] = "Apple" }.edit.isEmpty)
        XCTAssertTrue(draft(edited) { $0.reset() }.edit.isEmpty)
    }

    func testReopeningKeepsEveryDigitTyped() {
        let edited = draft { $0[.focalLength] = "6.76543" }.edit
        XCTAssertEqual(draft(edited) { _ in }.edit, edited)
        XCTAssertEqual(edited.value(.focalLength, in: original), .number(6.76543))
    }

    func testClearingRemoves() {
        let edit = draft { $0[.make] = "  "; $0[.lens] = " "; $0.place = nil; $0.taken = nil }.edit
        XCTAssertEqual(edit.fields, [.make, .place, .taken], "there was no lens to remove")
        let result = edit.applied(to: original)
        XCTAssertNil(result[.make])
        XCTAssertNil(result.place)
        XCTAssertNil(result.taken)
        XCTAssertEqual(result[.iso], .number(64))
    }

    func testNonsenseIsPointedOutAndNeverKept() {
        let draft = draft { $0[.iso] = "fast" }
        XCTAssertFalse(draft.isValid(.iso))
        XCTAssertFalse(draft.isValid)
        XCTAssertTrue(draft.edit.isEmpty)
    }

    func testDetailsArePartOfTheEditButStayWithTheirPhoto() throws {
        var recipe = Recipe(), other = Recipe()
        recipe.details = draft { $0[.make] = ""; $0[.iso] = "400"; $0.taken = self.taken + 60; $0.place = GeoPoint("1, 2") }.edit
        XCTAssertFalse(recipe.isUnedited)
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(Recipe.self, from: encoder.encode(recipe)), recipe)
        other.paste(recipe, includingGeometry: true)
        XCTAssertTrue(other.details.isEmpty)
    }
}
