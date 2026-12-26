import SwiftUI
import UIKit

/// Everything in the device's photo library, once the user allows it.
struct DeviceTab: View {
    let model: LibraryModel
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openURL) private var openURL

    var body: some View {
        @Bindable var library = model.device
        VStack(spacing: 0) {
            LibraryHeader(title: LibraryTab.device.title, count: library.canRead && !library.isFiltering ? library.photos.count : nil) {
                if library.access == .limited {
                    Button("Allow More") { library.chooseSharedPhotos() }
                        .font(Theme.label).foregroundStyle(Theme.accent).buttonStyle(QuietButtonStyle())
                        .padding(.trailing, 12)
                        .accessibilityHint("Penumbra can only see the photos you share with it")
                }
            }
            if library.canRead {
                FilterBar(kinds: PhotoFilter.Kind.device, all: "All", filter: $library.filter)
                if library.photos.count > 0 { grid } else if library.isFiltering { waiting } else { nothing }
            } else {
                permission
            }
        }
    }

    private var grid: some View {
        let library = model.device
        return ScrollView {
            LazyVGrid(columns: PhotoGrid.columns(isCompact: sizeClass == .compact), spacing: PhotoGrid.spacing) {
                // By position, so a library of any size opens at once.
                ForEach(0..<library.photos.count, id: \.self) { position in
                    let asset = library.photos[position]
                    AssetTile(asset: asset, isInStudio: asset.map { library.inStudio.contains($0.localIdentifier) } ?? false) {
                        if let asset { model.open(asset) }
                    }
                }
            }
        }
        // Another filter starts from the top again.
        .id(library.filter)
    }

    private var waiting: some View {
        ProgressView().tint(Theme.dim).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var nothing: some View {
        if model.device.filter.isNarrowed {
            LibraryNote(title: "No photos match") {
                Chip(title: "Clear Filters") { model.device.filter = PhotoFilter() }
            }
        } else {
            LibraryNote(title: "No photos here yet", text: "Photos you take or save on this device show up here.") {}
        }
    }

    @ViewBuilder private var permission: some View {
        switch model.device.access {
        case .notDetermined:
            LibraryNote(title: "Your photos, right here", text: "Allow access to open any photo on this device. They are not sent anywhere, and the originals are never changed.") {
                Chip(title: "Allow Access", isOn: true) { Task { await model.device.requestAccess() } }
            }
        case .restricted:
            LibraryNote(title: "Photos are off limits", text: "This device doesn't let apps see its photos. You can still open them from Files.") {
                Chip(title: "Files", symbol: "folder") { model.showsFiles = true }
            }
        default:
            LibraryNote(title: "Penumbra can't see your photos", text: "You can allow it in Settings, or choose single photos without giving access.") {
                Chip(title: "Open Settings", isOn: true) { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
                Chip(title: "Choose a Photo") { model.choosePhotos() }
            }
        }
    }
}
