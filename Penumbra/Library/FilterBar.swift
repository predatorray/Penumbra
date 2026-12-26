import SwiftUI

/// The row of filters above a grid. Kinds are one tap away; date, shape and order are in the menu.
struct FilterBar: View {
    let kinds: [PhotoFilter.Kind]
    /// Name for no kind at all.
    let all: String
    @Binding var filter: PhotoFilter

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                menu
                Chip(title: all, isOn: filter.kind == nil) { filter.kind = nil }
                ForEach(kinds) { kind in
                    Chip(title: kind.title, isOn: filter.kind == kind) { filter.kind = filter.kind == kind ? nil : kind }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
    }

    private var menu: some View {
        Menu {
            choice("Date", "calendar", $filter.period, \.title)
            choice("Shape", "aspectratio", $filter.shape, \.title)
            choice("Order", "arrow.up.arrow.down", $filter.order, \.title)
            if filter != PhotoFilter() {
                Button("Clear Filters", systemImage: "xmark") { filter = PhotoFilter() }
            }
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(filter.hasOptions ? Theme.accent : Theme.text)
                .frame(width: 44, height: 34)
                .background(Theme.raised, in: Capsule())
                .contentShape(Capsule())
        }
        .accessibilityLabel("Date, shape and order")
        .accessibilityValue(summary)
    }

    private func choice<Value: Hashable & CaseIterable>(_ title: String, _ symbol: String, _ value: Binding<Value>,
                                                        _ name: KeyPath<Value, String>) -> some View {
        Picker(selection: value) {
            ForEach(Array(Value.allCases), id: \.self) { Text($0[keyPath: name]).tag($0) }
        } label: {
            Label(title, systemImage: symbol)
        }
        .pickerStyle(.menu)
    }

    private var summary: String {
        [filter.period.title, filter.shape.title, filter.order.title].joined(separator: ", ")
    }
}

/// Said in place of a grid that has nothing in it.
struct LibraryNote<Actions: View>: View {
    let title: String
    var text: String?
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(spacing: 14) {
            Text(title).font(Theme.serif(.title2)).foregroundStyle(Theme.text)
            if let text { Text(text).font(.subheadline).foregroundStyle(Theme.dim).frame(maxWidth: 320) }
            HStack(spacing: 10) { actions() }.padding(.top, 8)
        }
        .multilineTextAlignment(.center)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A tab's name, with room beside it for buttons.
struct LibraryHeader<Trailing: View>: View {
    let title: String
    /// How many photos are showing, when that is known.
    var count: Int?
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.serif(.largeTitle)).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                if let count { Text(count == 1 ? "1 photo" : "\(count.formatted()) photos").font(Theme.value).foregroundStyle(Theme.dim) }
            }
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.leading, 20)
        .padding(.trailing, 8)
        .padding(.top, 12)
        .frame(minHeight: 72)
    }
}
