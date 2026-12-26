import UIKit
import XCTest
@testable import Penumbra

@MainActor
final class LibraryModelTests: XCTestCase {
    private var root: URL!
    private var store: ProjectStore!
    private var settings: AppSettings!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        store = ProjectStore(root: root)
        settings = AppSettings(defaults: UserDefaults(suiteName: UUID().uuidString)!)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    /// A photo as the picker hands it over: alone in a folder of its own.
    private func photo(_ name: String) throws -> ImportedPhoto {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("\(name).png")
        try FileManager.default.moveItem(at: try DemoPhoto.write(width: 300, height: 200), to: url)
        return ImportedPhoto(url: url, name: name, assetID: "asset/\(name)")
    }

    private func edit(_ project: Project, _ change: (EditorModel) -> Void) async {
        let editor = EditorModel(project: project, store: store, settings: settings)
        await editor.open(proxyLongSide: 300)
        change(editor)
        await editor.close()
    }

    func testAPhotoPickedForALookOpensWearingIt() throws {
        let model = LibraryModel(store: store, settings: settings), look = try XCTUnwrap(LookLibrary.starters.first)
        let photo = try photo("One")
        model.add([photo], look: look)
        XCTAssertEqual(model.path.first?.tool, .looks)
        let saved = try XCTUnwrap(ProjectStore(root: root).projects.first)
        XCTAssertEqual(saved.id, model.path.first?.project.id)
        XCTAssertEqual(saved.recipe.look?.id, look.id)
        XCTAssertEqual(model.linkedAssets, ["asset/One"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: photo.url.path), "the handed-over copy is cleared away")
        XCTAssertEqual(PhotoFilter().apply(to: store.projects, facts: [:]).count, 1)
    }

    func testSeveralPhotosAreAddedWithoutOpeningOne() throws {
        let model = LibraryModel(store: store, settings: settings)
        model.add([try photo("One"), try photo("Two")])
        XCTAssertTrue(model.path.isEmpty)
        XCTAssertEqual(store.projects.count, 2)
    }

    func testTheUsersOwnFilesAreLeftAlone() throws {
        let model = LibraryModel(store: store, settings: settings), file = try DemoPhoto.write(width: 300, height: 200)
        defer { try? FileManager.default.removeItem(at: file) }
        model.add(files: [file])
        XCTAssertEqual(model.path.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testLookingAtADevicePhotoLeavesNothingBehind() async throws {
        let project = try store.add(try DemoPhoto.write(width: 300, height: 200))
        store.keepOnlyIfEdited(project.id)
        await edit(project) { _ in }
        XCTAssertTrue(store.projects.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.folder(for: project.id).path))
    }

    func testAnEditedDevicePhotoIsKeptEvenAfterReverting() async throws {
        let project = try store.add(try DemoPhoto.write(width: 300, height: 200))
        store.keepOnlyIfEdited(project.id)
        await edit(project) { $0.editAdjustments("Exposure") { $0[.exposure] = 1 } }
        let edited = try XCTUnwrap(store.projects.first)
        XCTAssertTrue(edited.isEdited)
        await edit(edited) { $0.revert() }
        XCTAssertEqual(store.projects.map(\.id), [project.id], "only the first visit is tentative")
    }

    func testReopeningWhileTheLastEditorStillSavesKeepsThePhoto() async throws {
        let model = LibraryModel(store: store, settings: settings)
        let project = try store.add(try DemoPhoto.write(width: 300, height: 200))
        store.keepOnlyIfEdited(project.id)
        let editor = EditorModel(project: project, store: store, settings: settings)
        await editor.open(proxyLongSide: 300)
        model.open(project)
        await editor.close()
        XCTAssertEqual(store.projects.map(\.id), [project.id])
    }

    func testFavoritesKeepTheirPlace() throws {
        let project = try store.add(try DemoPhoto.write(width: 300, height: 200))
        try store.setFavorite(project, true)
        let saved = try XCTUnwrap(ProjectStore(root: root).projects.first)
        XCTAssertTrue(saved.isFavorite)
        XCTAssertEqual(saved.modified.timeIntervalSince1970, project.modified.timeIntervalSince1970, accuracy: 1)
        try store.setFavorite(project, false)
        XCTAssertEqual(store.projects.first?.isFavorite, false)
    }

    func testFactsComeFromTheFile() async throws {
        let project = try store.add(try DemoPhoto.write(width: 300, height: 200))
        await store.readFacts()
        XCTAssertEqual(store.facts[project.id], PhotoFacts(size: Point(300, 200), isRAW: false))
    }

    /// The Home tab would show blank or identical cards if a look failed to render.
    func testEveryStarterLookHasItsOwnPicture() async throws {
        let samples = LookSamples()
        await samples.load(LookLibrary.starters)
        let pictures = LookLibrary.starters.compactMap { samples.images[$0.id]?.dataProvider?.data as Data? }
        XCTAssertEqual(pictures.count, LookLibrary.starters.count)
        XCTAssertEqual(Set(pictures).count, pictures.count)
    }

    func testTabSymbolsExist() {
        for tab in [LibraryTab.home, .device, .studio] { XCTAssertNotNil(UIImage(systemName: tab.symbol), tab.symbol) }
    }
}
