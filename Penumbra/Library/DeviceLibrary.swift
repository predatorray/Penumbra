import Observation
import Photos
import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// Photos fetched from the device's library, looked up one at a time as they scroll into view.
struct DevicePhotos {
    fileprivate var result: PHFetchResult<PHAsset>?
    /// Which of the results to show, when the library can't do all of the filtering itself.
    fileprivate var indexes: [Int]?

    var count: Int { indexes?.count ?? result?.count ?? 0 }

    /// Nil past the end, which a tile can ask for just after photos have been removed.
    subscript(position: Int) -> PHAsset? {
        guard let result, position < count else { return nil }
        return result.object(at: indexes?[position] ?? position)
    }
}

/// The photos already on this device. Nothing is read before the user allows it, and nothing is
/// copied until a photo is opened.
@MainActor @Observable
final class DeviceLibrary: NSObject {
    private(set) var access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    private(set) var photos = DevicePhotos()
    /// The newest few, whatever the filter says. For the Home tab.
    private(set) var recent = DevicePhotos()
    private(set) var isFiltering = false

    var filter = PhotoFilter() { didSet { if filter != oldValue { fetchPhotos() } } }
    /// Photos that already have an edit in the Studio, by library identifier.
    var inStudio: Set<String> = [] {
        didSet { if inStudio != oldValue, filter.kind == .inStudio { fetchPhotos() } }
    }

    @ObservationIgnored private var isWatching = false
    @ObservationIgnored private var scan: Task<Void, Never>?

    var canRead: Bool { access == .authorized || access == .limited }

    deinit { if isWatching { PHPhotoLibrary.shared().unregisterChangeObserver(self) } }

    // MARK: Permission

    func requestAccess() async {
        access = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        refresh()
    }

    /// Call at launch and on coming back to the app, since access can be changed in Settings.
    /// Touching the library before it is allowed would bring up the system's question, so this doesn't.
    func refresh() {
        let before = access
        access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if canRead, !isWatching {
            PHPhotoLibrary.shared().register(self)
            isWatching = true
            fetchAll()
        } else if access != before {
            fetchAll()
        }
    }

    /// Lets the user change which photos are shared, when they chose to share only some.
    func chooseSharedPhotos() {
        let scene = UIApplication.shared.connectedScenes.first { $0.activationState == .foregroundActive } as? UIWindowScene
        guard let root = scene?.keyWindow?.rootViewController else { return }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: root)
    }

    // MARK: Finding photos

    private func fetchAll() {
        fetchPhotos()
        guard canRead else { return recent = DevicePhotos() }
        let options = Self.options(matching: [Self.predicate(without: .photoScreenshot)], order: .newest)
        options.fetchLimit = 12
        recent = DevicePhotos(result: PHAsset.fetchAssets(with: options))
    }

    private func fetchPhotos() {
        scan?.cancel()
        isFiltering = false
        guard canRead else { return photos = DevicePhotos() }
        let result = fetch(filter), shape = filter.shape
        guard shape != .any else { return photos = DevicePhotos(result: result) }
        // The library can't compare width with height, so every photo has to be looked at.
        isFiltering = true
        scan = Task {
            let indexes = await Task.detached(priority: .userInitiated) {
                var found: [Int] = []
                result.enumerateObjects { asset, index, _ in
                    if shape.contains(Point(Double(asset.pixelWidth), Double(asset.pixelHeight))) { found.append(index) }
                }
                return found
            }.value
            guard !Task.isCancelled else { return }
            photos = DevicePhotos(result: result, indexes: indexes)
            isFiltering = false
        }
    }

    private func fetch(_ filter: PhotoFilter) -> PHFetchResult<PHAsset> {
        var predicates: [NSPredicate] = []
        if let start = filter.period.start(now: Date()) {
            predicates.append(NSPredicate(format: "creationDate >= %@", start as NSDate))
        }
        var album: PHAssetCollectionSubtype?
        switch filter.kind {
        case .favorites: predicates.append(NSPredicate(format: "isFavorite == YES"))
        case .portraits: predicates.append(Self.predicate(with: .photoDepthEffect))
        case .live: predicates.append(Self.predicate(with: .photoLive))
        case .panoramas: predicates.append(Self.predicate(with: .photoPanorama))
        case .screenshots: predicates.append(Self.predicate(with: .photoScreenshot))
        case .raw: album = .smartAlbumRAW
        case .selfies: album = .smartAlbumSelfPortraits
        case .inStudio:
            return PHAsset.fetchAssets(withLocalIdentifiers: Array(inStudio), options: Self.options(matching: predicates, order: filter.order))
        // Only the Studio offers these.
        case nil, .looks, .mono, .retouched, .masked, .unedited: break
        }
        let options = Self.options(matching: predicates, order: filter.order)
        guard let album else { return PHAsset.fetchAssets(with: options) }
        guard let collection = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: album, options: nil).firstObject else {
            return PHFetchResult<PHAsset>()
        }
        return PHAsset.fetchAssets(in: collection, options: options)
    }

    private static func options(matching predicates: [NSPredicate], order: PhotoFilter.Order) -> PHFetchOptions {
        let options = PHFetchOptions()
        let isPhoto = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [isPhoto] + predicates)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: order == .oldest)]
        return options
    }

    private static func predicate(with subtype: PHAssetMediaSubtype) -> NSPredicate {
        NSPredicate(format: "(mediaSubtypes & %d) != 0", subtype.rawValue)
    }

    private static func predicate(without subtype: PHAssetMediaSubtype) -> NSPredicate {
        NSPredicate(format: "(mediaSubtypes & %d) == 0", subtype.rawValue)
    }

    // MARK: Reading photos

    /// A quick rough version first, then a sharp one. Stops when nobody is listening any more.
    nonisolated static func thumbnails(of asset: PHAsset, side: CGFloat) -> AsyncStream<UIImage> {
        AsyncStream { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true
            let request = PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                                                contentMode: .aspectFill, options: options) { image, info in
                if let image { continuation.yield(image) }
                if (info?[PHImageResultIsDegradedKey] as? Bool) != true { continuation.finish() }
            }
            continuation.onTermination = { _ in PHImageManager.default().cancelImageRequest(request) }
        }
    }

    /// Copies a photo out of the library, fetching it from iCloud if it isn't on the device.
    nonisolated static func copy(_ asset: PHAsset) async throws -> ImportedPhoto {
        let resources = PHAssetResource.assetResources(for: asset)
        func isRAW(_ resource: PHAssetResource) -> Bool {
            UTType(resource.uniformTypeIdentifier)?.conforms(to: .rawImage) ?? false
        }
        let original = resources.first { $0.type == .photo }
        // An edit made in Photos is what the tile showed, so it wins. Otherwise RAW beats the JPEG beside it.
        let chosen = resources.first { $0.type == .fullSizePhoto }
            ?? resources.first { ($0.type == .photo || $0.type == .alternatePhoto) && isRAW($0) }
            ?? original
        guard let chosen else { throw PenumbraError.unreadablePhoto }

        let name = URL(fileURLWithPath: (original ?? chosen).originalFilename).deletingPathExtension().lastPathComponent
        let ext = UTType(chosen.uniformTypeIdentifier)?.preferredFilenameExtension
            ?? URL(fileURLWithPath: chosen.originalFilename).pathExtension
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let photo = ImportedPhoto(url: folder.appendingPathComponent("photo").appendingPathExtension(ext), name: name,
                                  assetID: asset.localIdentifier)
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        do {
            try await PHAssetResourceManager.default().writeData(for: chosen, toFile: photo.url, options: options)
        } catch {
            photo.discard()
            throw error
        }
        return photo
    }
}

extension DeviceLibrary: PHPhotoLibraryChangeObserver {
    nonisolated func photoLibraryDidChange(_ change: PHChange) {
        Task { @MainActor in
            let shown = [photos.result, recent.result].compactMap { $0 }
            guard shown.contains(where: { change.changeDetails(for: $0) != nil }) else { return }
            fetchAll()
        }
    }
}
