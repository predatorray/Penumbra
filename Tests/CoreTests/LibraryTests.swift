import XCTest
@testable import PenumbraCore

final class LibraryTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let landscape = PhotoFacts(size: Point(4000, 3000), isRAW: false)

    private func project(_ name: String, daysAgo: Double = 0, _ change: (inout Project) -> Void = { $0.recipe.global[.exposure] = 1 }) -> Project {
        var project = Project(name: name, original: "original.jpg")
        project.modified = now.addingTimeInterval(-daysAgo * 86_400)
        change(&project)
        return project
    }

    private func matches(_ kind: PhotoFilter.Kind?, _ project: Project, facts: PhotoFacts? = nil) -> Bool {
        PhotoFilter(kind: kind).matches(project, facts: facts, now: now)
    }

    func testStudioShowsEditedPhotosAndKeepsTheRestFindable() {
        let edited = project("edited"), untouched = project("untouched") { _ in }
        XCTAssertTrue(matches(nil, edited))
        XCTAssertFalse(matches(nil, untouched))
        XCTAssertTrue(matches(.unedited, untouched))
        XCTAssertFalse(matches(.unedited, edited))
        // Every photo is behind either no filter or "Not Edited", so none can get lost.
        for project in [edited, untouched] { XCTAssertNotEqual(matches(nil, project), matches(.unedited, project)) }
    }

    func testARevertedPhotoWithVersionsStillCountsAsEdited() {
        let kept = project("kept") { $0.snapshots = [.init(name: "Before", recipe: Recipe())] }
        XCTAssertTrue(matches(nil, kept))
    }

    func testStudioKinds() {
        let look = project("look") { $0.recipe.look = AppliedLook(id: "x", adjustments: Adjustments([.contrast: 10])) }
        let mono = project("mono") { $0.recipe.look = AppliedLook(id: "y", adjustments: { var a = Adjustments(); a.isMonochrome = true; return a }()) }
        let healed = project("healed") { $0.recipe.fixesRedEye = true }
        let masked = project("masked") { $0.recipe.masks = [Mask(name: "Sky", components: [], adjustments: Adjustments())] }
        let liked = project("liked") { $0.recipe.global[.contrast] = 5; $0.favorited = Date() }
        let all = [look, mono, healed, masked, liked]
        func names(_ kind: PhotoFilter.Kind) -> Set<String> { Set(all.filter { matches(kind, $0) }.map(\.name)) }
        XCTAssertEqual(names(.looks), ["look", "mono"])
        XCTAssertEqual(names(.mono), ["mono"], "a look can be what makes it black and white")
        XCTAssertEqual(names(.retouched), ["healed"])
        XCTAssertEqual(names(.masked), ["masked"])
        XCTAssertEqual(names(.favorites), ["liked"])
        XCTAssertTrue(matches(.raw, look, facts: PhotoFacts(size: Point(1, 1), isRAW: true)))
        XCTAssertFalse(matches(.raw, look, facts: landscape))
    }

    func testShapeFollowsTheCropAndNotTheOriginal() {
        var filter = PhotoFilter(shape: .tall)
        let turned = project("turned") { $0.recipe.geometry.rotateClockwise() }
        XCTAssertTrue(filter.matches(turned, facts: landscape, now: now))
        XCTAssertFalse(filter.matches(turned, facts: nil, now: now), "unknown until the file has been read")
        filter.shape = .wide
        XCTAssertFalse(filter.matches(turned, facts: landscape, now: now))
        XCTAssertTrue(PhotoFilter.Shape.square.contains(Point(1000, 1010)))
        XCTAssertFalse(PhotoFilter.Shape.wide.contains(Point(1010, 1000)))
        for shape in PhotoFilter.Shape.allCases where shape != .any { XCTAssertFalse(shape.contains(Point(0, 0))) }
    }

    func testPeriodAndOrder() {
        let photos = [3.0, 0, 20, 200, 800].map { project("\(Int($0))", daysAgo: $0) }
        func names(_ filter: PhotoFilter) -> [String] { filter.apply(to: photos, facts: [:], now: now).map(\.name) }
        XCTAssertEqual(names(PhotoFilter()), ["0", "3", "20", "200", "800"])
        XCTAssertEqual(names(PhotoFilter(period: .week)), ["0", "3"])
        XCTAssertEqual(names(PhotoFilter(period: .month, order: .oldest)), ["20", "3", "0"])
        XCTAssertEqual(names(PhotoFilter(period: .year)), ["0", "3", "20", "200"])
    }

    func testOrderAloneHidesNothing() {
        XCTAssertFalse(PhotoFilter(order: .oldest).isNarrowed)
        XCTAssertTrue(PhotoFilter(order: .oldest).hasOptions)
        XCTAssertTrue(PhotoFilter(kind: .raw).isNarrowed)
        XCTAssertFalse(PhotoFilter(kind: .raw).hasOptions)
    }

    func testProjectsSavedBeforeFavoritesStillOpen() throws {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        var saved = project("old")
        // Optional fields are left out of the file while they are empty, just as in older files.
        let old = try encoder.encode(saved)
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: old) as? [String: Any]).keys
        XCTAssertFalse(keys.contains("favorited") || keys.contains("assetID"))
        XCTAssertEqual(try decoder.decode(Project.self, from: old), saved)
        saved.assetID = "A/L0/001"
        saved.favorited = now
        XCTAssertEqual(try decoder.decode(Project.self, from: encoder.encode(saved)), saved)
    }

    func testEveryStarterLookExists() {
        XCTAssertEqual(LookLibrary.starters.count, 8)
        XCTAssertEqual(Set(LookLibrary.starters.map(\.id)).count, 8)
    }
}
