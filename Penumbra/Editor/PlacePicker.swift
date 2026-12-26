import MapKit
import SwiftUI

/// Picks a place by tapping the map, searching, or typing coordinates.
struct PlacePicker: View {
    @Binding var place: GeoPoint?
    @State private var camera: MapCameraPosition
    @State private var query = ""
    @State private var results: [Found] = []
    @State private var note: String?
    @State private var search: Task<Void, Never>?

    private struct Found: Identifiable {
        let id = UUID()
        let name: String
        let address: String
        let place: GeoPoint
    }

    init(place: Binding<GeoPoint?>) {
        _place = place
        _camera = State(initialValue: place.wrappedValue.map { Self.closeUp(of: $0) } ?? .region(MKCoordinateRegion(.world)))
    }

    private static func closeUp(of place: GeoPoint) -> MapCameraPosition {
        .region(MKCoordinateRegion(center: CLLocationCoordinate2D(place), latitudinalMeters: 2000, longitudinalMeters: 2000))
    }

    var body: some View {
        VStack(spacing: 0) {
            field
            if let note { Text(note).font(Theme.label).foregroundStyle(Theme.dim).padding(.bottom, 10) }
            if results.isEmpty { map } else { list }
        }
        .background(Theme.panel)
        .navigationTitle("Location")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { search?.cancel() }
    }

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.faint)
            TextField("Place, address or coordinates", text: $query)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit(find)
            if search != nil {
                ProgressView().controlSize(.small)
            } else if !query.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") {
                    query = ""
                    results = []
                    note = nil
                }
                .labelStyle(.iconOnly)
                .foregroundStyle(Theme.faint)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(Theme.raised, in: Capsule())
        .padding(12)
    }

    private var map: some View {
        MapReader { proxy in
            Map(position: $camera) {
                if let place { Marker("Photo", coordinate: CLLocationCoordinate2D(place)).tint(Theme.accent) }
            }
            .onTapGesture { point in
                guard let coordinate = proxy.convert(point, from: .local) else { return }
                place = GeoPoint(coordinate)
            }
        }
        .overlay(alignment: .bottom) {
            Pill { Text(place?.text ?? "Tap where the photo was taken").monospacedDigit() }
                .padding(.bottom, 30)
                .allowsHitTesting(false)
        }
    }

    private var list: some View {
        List(results) { found in
            Button { choose(found.place) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(found.name).foregroundStyle(Theme.text)
                    if !found.address.isEmpty { Text(found.address).font(.footnote).foregroundStyle(Theme.dim) }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func choose(_ chosen: GeoPoint) {
        place = chosen
        camera = Self.closeUp(of: chosen)
        results = []
        note = nil
    }

    private func find() {
        search?.cancel()
        search = nil
        note = nil
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return results = [] }
        // Coordinates need no search, so they also work offline.
        if let typed = GeoPoint(text) { return choose(typed) }
        search = Task {
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = text
            var found: [Found] = [], problem: String?
            do {
                found = try await MKLocalSearch(request: request).start().mapItems.compactMap { item in
                    guard let place = GeoPoint(item.placemark.coordinate) else { return nil }
                    return Found(name: item.name ?? place.text, address: item.placemark.title ?? "", place: place)
                }
                if found.isEmpty { problem = "Nothing found." }
            } catch {
                problem = (error as? MKError)?.code == .placemarkNotFound ? "Nothing found." : "The search didn't work. Check your connection."
            }
            // Whoever cancelled this has already started another.
            guard !Task.isCancelled else { return }
            results = found
            note = problem
            search = nil
        }
    }
}
