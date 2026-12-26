import PhotosUI
import SwiftUI

/// The app outside the editor: three tabs, and the ways photos get in from anywhere among them.
struct LibraryView: View {
    @State private var model: LibraryModel
    @State private var picked: [PhotosPickerItem] = []
    @Environment(\.scenePhase) private var scenePhase

    init(store: ProjectStore, settings: AppSettings) {
        _model = State(initialValue: LibraryModel(store: store, settings: settings))
    }

    var body: some View {
        // The tabs are inside the stack, so the editor covers the tab bar.
        NavigationStack(path: $model.path) {
            TabView(selection: $model.tab) {
                tab(.home) { HomeTab(model: model) }
                tab(.device) { DeviceTab(model: model) }
                tab(.studio) { StudioTab(model: model) }
            }
            .toolbar(.hidden, for: .navigationBar)
            .overlay(alignment: .bottom) { waiting }
            .navigationDestination(for: EditorRoute.self) { route in
                EditorView(project: route.project, store: model.store, settings: model.settings, tool: route.tool)
            }
        }
        .photosPicker(isPresented: $model.showsPhotos, selection: $picked, maxSelectionCount: model.look == nil ? nil : 1,
                      matching: .images, preferredItemEncoding: .current, photoLibrary: .shared())
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            model.load(items)
        }
        .fileImporter(isPresented: $model.showsFiles, allowedContentTypes: [.image, .rawImage], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): model.add(files: urls)
            case .failure(let error): model.message = error.localizedDescription
            }
        }
        .dropDestination(for: ImportedPhoto.self) { photos, _ in
            model.add(photos)
            return !photos.isEmpty
        }
        .onOpenURL { model.add(files: [$0]) }
        .alert("Something went wrong", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.message ?? "")
        }
        .onAppear { if let error = model.store.loadError { model.message = error } }
        .onChange(of: scenePhase, initial: true) { _, phase in if phase == .active { model.device.refresh() } }
        .onChange(of: model.linkedAssets, initial: true) { _, assets in model.device.inStudio = assets }
    }

    private func tab(_ tab: LibraryTab, @ViewBuilder content: () -> some View) -> some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background.ignoresSafeArea())
            .tabItem { Label(tab.title, systemImage: tab.symbol) }
            .tag(tab)
    }

    @ViewBuilder private var waiting: some View {
        if let activity = model.activity {
            Pill {
                ProgressView().controlSize(.small).tint(Theme.text)
                Text(activity)
                Button("Cancel") { model.cancel() }.foregroundStyle(Theme.accent)
            }
            // Clear of the tab bar.
            .padding(.bottom, 64)
        }
    }
}

/// The app's mark: a disc passing from light through its soft edge into shadow.
struct PenumbraMark: View {
    /// 0 is all in shadow, 1 is the finished mark.
    var light: Double = 1

    var body: some View {
        GeometryReader { geo in
            let s = geo.size.width
            // At this distance the whole disc is just past the gradient's last stop.
            let shift = (1 - light) * 0.75
            Circle()
                .fill(LinearGradient(stops: [
                    .init(color: Color(red: 1, green: 0.95, blue: 0.86), location: 0.12),
                    .init(color: Theme.accent, location: 0.4),
                    .init(color: Color(red: 0.42, green: 0.25, blue: 0.16), location: 0.62),
                    .init(color: Color(white: 0.1), location: 0.86),
                ], startPoint: UnitPoint(x: -shift, y: -shift), endPoint: UnitPoint(x: 1 - shift, y: 1 - shift)))
                .shadow(color: Theme.accent.opacity(0.35 * light), radius: s * 0.22, x: -s * 0.07, y: -s * 0.07)
        }
        .accessibilityHidden(true)
    }
}
