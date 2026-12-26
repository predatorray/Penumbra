import SwiftUI
import UIKit

/// Used for one photo from the editor and for many from the library.
struct ExportSheet: View {
    let title: String
    @Bindable var settings: AppSettings
    /// Renders the files. Runs once per tap, with whatever is chosen at the time.
    let render: (ExportSettings) async throws -> [URL]

    @State private var isWorking = false
    @State private var showsMore = false
    @State private var shared: SharedFiles?
    @State private var status: String?
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    private struct SharedFiles: Identifiable {
        let id = UUID()
        let urls: [URL]
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Format", selection: $settings.export.format) {
                        ForEach(formats, id: \.self) { Text($0.title).tag($0) }
                    }
                    Picker("Size", selection: $settings.export.size) {
                        ForEach(ExportSettings.Size.presets, id: \.self) { Text($0.title).tag($0) }
                    }
                    if settings.export.format.hasQuality {
                        LabeledContent("Quality") {
                            HStack {
                                Slider(value: $settings.export.quality, in: 0.4...1).tint(Theme.accent)
                                Text("\(Int((settings.export.quality * 100).rounded()))").monospacedDigit().foregroundStyle(Theme.dim).frame(width: 34, alignment: .trailing)
                            }
                            .frame(maxWidth: 220)
                        }
                    }
                }
                if showsMore {
                    Section {
                        Picker("Color profile", selection: $settings.export.profile) {
                            ForEach(ExportSettings.ColorProfile.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        Toggle("Include location", isOn: $settings.export.includesLocation).tint(Theme.accent)
                    }
                } else {
                    MoreButton(isExpanded: $showsMore).listRowBackground(Color.clear)
                }
                Section {
                    Button { run { try await save($0) } } label: { action("Save to Photos", "square.and.arrow.down") }
                    Button { run { shared = SharedFiles(urls: $0) } } label: { action("Share or Save to Files", "square.and.arrow.up") }
                } footer: {
                    if let failure { Text(failure).foregroundStyle(Theme.danger) } else if let status { Text(status) }
                }
                .disabled(isWorking)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.panel)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .cancellationAction) { if isWorking { ProgressView() } }
            }
        }
        .presentationDetents([.medium, .large])
        .sheet(item: $shared) { ShareSheet(urls: $0.urls) }
        .interactiveDismissDisabled(isWorking)
    }

    private var formats: [ExportSettings.Format] {
        ExportSettings.Format.allCases.filter { $0.tier <= settings.depth || showsMore || $0 == settings.export.format }
    }

    private func action(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol).foregroundStyle(isWorking ? Theme.faint : Theme.accent)
    }

    private func save(_ urls: [URL]) async throws {
        for url in urls { try await Exporter.saveToPhotos(url) }
        status = urls.count == 1 ? "Saved to Photos." : "Saved \(urls.count) photos."
    }

    private func run(_ finish: @escaping ([URL]) async throws -> Void) {
        isWorking = true
        status = nil
        failure = nil
        Task {
            defer { isWorking = false }
            do {
                try await finish(try await render(settings.export))
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let urls: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: urls, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
