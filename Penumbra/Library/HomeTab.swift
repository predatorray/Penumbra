import SwiftUI

/// The front page: the name, what was worked on last, looks to start from, and the newest photos.
struct HomeTab: View {
    let model: LibraryModel
    @State private var samples = LookSamples()
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var isCompact: Bool { sizeClass == .compact }
    private var looks: [LookSample] { LookSample.row(saved: model.settings.savedLooks) }

    var body: some View {
        let edits = PhotoFilter().apply(to: model.store.projects, facts: [:]).prefix(10)
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                BrandHeader(isCompact: isCompact) {
                    Chip(title: "Choose a Photo", symbol: "photo.on.rectangle", isOn: true) { model.choosePhotos() }
                    Chip(title: "Files", symbol: "folder") { model.showsFiles = true }
                }
                // Someone with work under way wants that first. Someone new has nothing there to see.
                if !edits.isEmpty { recent(Array(edits)) }
                starters
                device
            }
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        // Photos scroll behind the clock, so it needs something dark behind it.
        .overlay(alignment: .top) {
            LinearGradient(colors: [Theme.background.opacity(0.85), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 56)
                .allowsHitTesting(false)
        }
        .ignoresSafeArea(edges: .top)
        .task(id: looks.map(\.id)) { await samples.load(looks) }
    }

    private func recent(_ projects: [Project]) -> some View {
        let size = isCompact ? CGSize(width: 200, height: 250) : CGSize(width: 260, height: 325)
        return HomeRow(title: "Recent edits", seeAll: { model.tab = .studio }) {
            ForEach(projects) { project in
                ProjectCard(project: project, store: model.store, size: size) { model.open(project) }
            }
        }
    }

    private var starters: some View {
        // All the same height, and as wide as their photos are.
        let height: CGFloat = isCompact ? 176 : 240
        return HomeRow(title: "Get started", text: "Open a photo, or pick a look to try on one.") {
            OpenPhotoCard(size: CGSize(width: height * 3 / 4, height: height)) { model.choosePhotos() }
            ForEach(looks) { sample in
                Button { model.choosePhotos(for: sample.look) } label: {
                    PhotoCard(image: samples.images[sample.id].map { Image(decorative: $0, scale: 1) }, title: sample.look.name,
                              size: CGSize(width: height * sample.photo.aspect, height: height), isSplit: true)
                }
                .buttonStyle(QuietButtonStyle())
                .accessibilityLabel(sample.look.name)
                .accessibilityHint("Choose a photo to open with this look")
            }
        }
    }

    @ViewBuilder private var device: some View {
        let library = model.device, side: CGFloat = isCompact ? 104 : 150
        if library.recent.count > 0 {
            HomeRow(title: "On this device", seeAll: { model.tab = .device }) {
                ForEach(0..<library.recent.count, id: \.self) { position in
                    let asset = library.recent[position]
                    AssetTile(asset: asset, isInStudio: asset.map { library.inStudio.contains($0.localIdentifier) } ?? false) {
                        if let asset { model.open(asset) }
                    }
                    .frame(width: side)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        } else if library.access == .notDetermined {
            Button { model.tab = .device } label: {
                HStack(spacing: 14) {
                    Image(systemName: LibraryTab.device.symbol).font(.title3).foregroundStyle(Theme.accent).frame(width: 30)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Browse the photos on this device").font(Theme.heading).foregroundStyle(Theme.text)
                        Text("Allow access to see them here").font(.footnote).foregroundStyle(Theme.dim)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
                }
                .multilineTextAlignment(.leading)
                .padding(16)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(QuietButtonStyle())
            .padding(.horizontal, 20)
        }
    }
}

/// The mark half in shadow, and the name going the same way. This is the one place where colour is
/// used for its own sake: no photo is being judged next to it.
private struct BrandHeader<Actions: View>: View {
    let isCompact: Bool
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        let disc: CGFloat = isCompact ? 200 : 300
        VStack(alignment: .leading, spacing: 0) {
            Text("Penumbra")
                .font(.system(size: isCompact ? 58 : 88, weight: .regular, design: .serif))
                .tracking(-0.5)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(LinearGradient(stops: [
                    .init(color: Color(red: 1, green: 0.95, blue: 0.86), location: 0.05),
                    .init(color: Theme.accent, location: 0.5),
                    .init(color: Color(red: 0.68, green: 0.44, blue: 0.29), location: 1),
                ], startPoint: .leading, endPoint: .trailing))
                .accessibilityAddTraits(.isHeader)
            Text("The soft edge between light and shadow.").font(.subheadline).foregroundStyle(Theme.dim)
            HStack(spacing: 10) { actions() }.padding(.top, 20)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, minHeight: isCompact ? 392 : 520, alignment: .bottomLeading)
        .background(alignment: .topTrailing) {
            PenumbraMark()
                .frame(width: disc, height: disc)
                // Partly off the edge, and below the status bar so its icons stay readable.
                .offset(x: isCompact ? 39 : -60, y: isCompact ? 60 : 90)
        }
        .background {
            // Fades out before the bottom edge, where a cut would show as a line.
            RadialGradient(colors: [Theme.accent.opacity(0.18), .clear], center: UnitPoint(x: 0.8, y: 0.38),
                           startRadius: 0, endRadius: disc * 1.15)
        }
        .clipped()
    }
}

/// A titled row that scrolls sideways.
private struct HomeRow<Content: View>: View {
    let title: String
    var text: String?
    var seeAll: (() -> Void)?
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(Theme.serif(.title2)).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if let seeAll {
                        Button("See All", action: seeAll).font(Theme.label).foregroundStyle(Theme.accent).buttonStyle(QuietButtonStyle())
                            .accessibilityLabel("See all, \(title)")
                    }
                }
                if let text { Text(text).font(.footnote).foregroundStyle(Theme.dim) }
            }
            .padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) { content() }.padding(.horizontal, 20)
            }
        }
    }
}
