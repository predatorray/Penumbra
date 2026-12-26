import SwiftUI

struct LooksPanel: View {
    let model: EditorModel
    @State private var isNaming = false
    @State private var name = ""
    @Environment(\.isCompactEditor) private var isCompact

    private var groups: [(title: String, looks: [Look])] {
        Look.Group.allCases.sorted { $0 == .saved && $1 != .saved }.compactMap { group in
            let looks = group == .saved ? model.settings.savedLooks : LookLibrary.builtIn.filter { $0.group == group }
            return looks.isEmpty ? nil : (group.title, looks)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isCompact { strip } else { grid }
        }
        .task(id: model.isReady ? model.recipe.heals.count : -1) { await model.loadLookPreviews() }
        .alert("Save Look", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Save") { model.saveLook(named: name.isEmpty ? "My Look" : name) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saves the current sliders, curve and color settings for use on other photos.")
        }
    }

    // MARK: Phone

    private var strip: some View {
        VStack(spacing: 10) {
            if let look = model.recipe.look { amount(look).padding(.horizontal, 20) }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 8) {
                    none.frame(width: 68)
                    ForEach(LookLibrary.adaptive) { look in smart(look).frame(width: 68) }
                    ForEach(groups, id: \.title) { group in
                        Rectangle().fill(Theme.line).frame(width: 1, height: 68)
                        ForEach(group.looks) { look in tile(look).frame(width: 68) }
                    }
                    if canSave { saveTile.frame(width: 68) }
                }
                .padding(.horizontal, 20)
            }
        }
        .padding(.vertical, 8)
    }

    // MARK: iPad

    private var grid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)
        return VStack(alignment: .leading, spacing: 16) {
            if let look = model.recipe.look { amount(look) }
            section("Smart") {
                LazyVGrid(columns: columns, spacing: 12) { ForEach(LookLibrary.adaptive) { smart($0) } }
            }
            ForEach(groups, id: \.title) { group in
                section(group.title) {
                    LazyVGrid(columns: columns, spacing: 12) {
                        if group.title == groups.first?.title { none }
                        ForEach(group.looks) { tile($0) }
                    }
                }
            }
            if canSave { Chip(title: "Save Look", symbol: "plus") { startNaming() } }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Theme.small).foregroundStyle(Theme.faint)
            content()
        }
    }

    // MARK: Pieces

    private func amount(_ look: AppliedLook) -> some View {
        EditRow(model: model, title: name(of: look), value: look.amount, range: 0...1.5, neutral: 1) { v in
            model.update { $0.look?.amount = v }
        }
    }

    private func name(of look: AppliedLook) -> String {
        (model.settings.savedLooks + LookLibrary.builtIn).first { $0.id == look.id }?.name ?? "Look"
    }

    private var none: some View {
        tile(title: "None", isOn: model.recipe.look == nil, image: model.lookPreviews["none"], symbol: "circle.slash") { model.apply(nil as Look?) }
    }

    private func tile(_ look: Look) -> some View {
        tile(title: look.name, isOn: model.recipe.look?.id == look.id, image: model.lookPreviews[look.id], symbol: nil) { model.apply(look) }
            .contextMenu {
                if look.group == .saved {
                    Button("Delete Look", systemImage: "trash", role: .destructive) { model.settings.removeLook(look.id) }
                }
            }
    }

    private func smart(_ look: AdaptiveLook) -> some View {
        let source = MaskSource.detected(DetectedMask(kind: look.target, rasterID: ""))
        return tile(title: look.name, isOn: false, image: nil, symbol: source.symbol) { Task { await model.apply(look) } }
            .accessibilityHint("Finds the \(source.title.lowercased()) and adds a mask")
    }

    private var canSave: Bool { !model.recipe.global.isNeutral }
    private var saveTile: some View { tile(title: "Save", isOn: false, image: nil, symbol: "plus") { startNaming() } }

    private func startNaming() {
        name = ""
        isNaming = true
    }

    private func tile(title: String, isOn: Bool, image: CGImage?, symbol: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        if let image {
                            Image(decorative: image, scale: 1).resizable().scaledToFill()
                        } else {
                            Theme.raised
                            if let symbol { Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(Theme.dim) }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(isOn ? Theme.accent : .clear, lineWidth: 2))
                Text(title).font(Theme.small).foregroundStyle(isOn ? Theme.text : Theme.dim)
                    .lineLimit(2, reservesSpace: true).multilineTextAlignment(.center)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(QuietButtonStyle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
