import ImageIO
import Photos
import SwiftUI

/// Tiles sit edge to edge, on a phone three across.
enum PhotoGrid {
    static let spacing: CGFloat = 3
    static func columns(isCompact: Bool) -> [GridItem] {
        [GridItem(.adaptive(minimum: isCompact ? 108 : 180), spacing: spacing)]
    }
}

/// A square photo with an optional mark in the corner.
private struct SquarePhoto: View {
    let image: Image?

    var body: some View {
        Theme.panel
            .aspectRatio(1, contentMode: .fit)
            .overlay { image?.resizable().scaledToFill() }
            .clipped()
            .contentShape(Rectangle())
    }
}

private struct TileMark: View {
    let symbol: String
    var isOn = false

    var body: some View {
        Image(systemName: symbol)
            .foregroundStyle(isOn ? Theme.accent : Theme.text)
            .shadow(color: .black.opacity(0.6), radius: 3)
            .padding(8)
            .accessibilityHidden(true)
    }
}

/// One photo from the device's library.
struct AssetTile: View {
    let asset: PHAsset?
    /// It already has an edit, which is what opens.
    var isInStudio = false
    let action: () -> Void
    @State private var image: UIImage?

    var body: some View {
        Button(action: action) {
            SquarePhoto(image: image.map { Image(uiImage: $0) })
                .overlay(alignment: .bottomTrailing) {
                    if isInStudio { TileMark(symbol: LibraryTab.studio.symbol, isOn: true).font(.footnote) }
                }
        }
        .buttonStyle(QuietButtonStyle())
        .accessibilityLabel(label)
        .task(id: version) {
            guard let asset else { return }
            for await next in DeviceLibrary.thumbnails(of: asset, side: 400) { image = next }
        }
    }

    /// Changes when the tile is given another photo, or its photo is edited elsewhere.
    private var version: String {
        guard let asset else { return "" }
        return "\(asset.localIdentifier) \(asset.modificationDate?.timeIntervalSince1970 ?? 0)"
    }

    private var label: String {
        let date = asset?.creationDate.map { ", " + $0.formatted(date: .long, time: .shortened) } ?? ""
        return "Photo\(date)\(isInStudio ? ", in Studio" : "")"
    }
}

/// A project's latest thumbnail.
private struct ProjectThumbnail<Content: View>: View {
    let project: Project
    let store: ProjectStore
    @ViewBuilder let content: (Image?) -> Content
    @State private var image: CGImage?

    var body: some View {
        content(image.map { Image(decorative: $0, scale: 1) })
            .task(id: store.thumbnailVersion[project.id] ?? 0) {
                let url = store.thumbnailURL(project), original = store.originalURL(project)
                image = await Task.detached(priority: .userInitiated) { Self.read(url) ?? Self.read(original) }.value
            }
    }

    nonisolated private static func read(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 720]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// One photo in the Studio.
struct ProjectTile: View {
    let project: Project
    let store: ProjectStore
    /// Nil when not selecting.
    let isSelected: Bool?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ProjectThumbnail(project: project, store: store) { SquarePhoto(image: $0) }
                .overlay(alignment: .bottomTrailing) {
                    if let isSelected { TileMark(symbol: isSelected ? "checkmark.circle.fill" : "circle", isOn: isSelected).font(.title3) }
                }
                .overlay(alignment: .bottomLeading) {
                    if project.isFavorite { TileMark(symbol: "heart.fill").font(.footnote) }
                }
                .opacity(isSelected == false ? 0.6 : 1)
        }
        .buttonStyle(QuietButtonStyle())
        .accessibilityLabel(project.isFavorite ? "\(project.name), favorite" : project.name)
        .accessibilityAddTraits(isSelected == true ? .isSelected : [])
    }
}

/// A picture with its name on it, for the rows on the Home tab.
struct PhotoCard: View {
    let image: Image?
    let title: String
    var detail: String?
    let size: CGSize
    /// Draws a line down the middle, for a picture that is one thing on the left and another on the right.
    var isSplit = false

    var body: some View {
        Theme.panel
            .overlay { image?.resizable().scaledToFill() }
            .overlay { if isSplit, image != nil { divider } }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Theme.heading).foregroundStyle(.white)
                    if let detail { Text(detail).font(Theme.small).foregroundStyle(.white.opacity(0.75)) }
                }
                .lineLimit(1)
                .padding(12)
                .padding(.top, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom) }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// Fades out before it reaches the title.
    private var divider: some View {
        LinearGradient(stops: [.init(color: .white.opacity(0.95), location: 0.62), .init(color: .white.opacity(0), location: 0.82)],
                       startPoint: .top, endPoint: .bottom)
            .frame(width: 1.5)
            // Keeps it visible on white.
            .shadow(color: .black.opacity(0.5), radius: 1.5)
    }
}

/// An empty card in a row of photos, which asks for one.
struct OpenPhotoCard: View {
    let size: CGSize
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: "plus").font(.title2).foregroundStyle(Theme.accent)
                Text("Open a Photo").font(Theme.heading).foregroundStyle(Theme.text)
            }
            .multilineTextAlignment(.center)
            .padding(12)
            .frame(width: size.width, height: size.height)
            .background(Theme.panel, in: shape)
            .overlay { shape.strokeBorder(Theme.faint, style: StrokeStyle(lineWidth: 1, dash: [5, 4])) }
            .contentShape(shape)
        }
        .buttonStyle(QuietButtonStyle())
        .accessibilityLabel("Open a Photo")
    }
}

/// A recent edit on the Home tab.
struct ProjectCard: View {
    let project: Project
    let store: ProjectStore
    let size: CGSize
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ProjectThumbnail(project: project, store: store) { image in
                PhotoCard(image: image, title: project.name,
                          detail: project.modified.formatted(.relative(presentation: .named)).capitalizedSentence, size: size)
            }
        }
        .buttonStyle(QuietButtonStyle())
        .accessibilityLabel(project.name)
    }
}

private extension String {
    /// "yesterday" to "Yesterday", leaving the rest alone.
    var capitalizedSentence: String { prefix(1).uppercased() + dropFirst() }
}
