import SwiftUI

/// Everything a selection can be made from, grouped so the everyday ones come first.
struct SelectionMenu<Label: View>: View {
    let model: EditorModel
    let title: String
    var op = MaskOp.add
    var maskID: UUID?
    @ViewBuilder let label: () -> Label

    var body: some View {
        Menu {
            Section {
                item(.subject, "Subject", "person.crop.rectangle")
                item(.sky, "Sky", "cloud.sun")
                item(.background, "Background", "person.and.background.dotted")
                item(.object, "Object", "viewfinder")
            }
            if let people = model.peopleCount, people > 0 {
                Section("People") {
                    ForEach(0..<people, id: \.self) { i in item(.person(i), people == 1 ? "Person" : "Person \(i + 1)", "person") }
                }
            }
            let areas = (model.landscapeAreas ?? []).filter { $0 != .sky && $0 != .people }
            if !areas.isEmpty {
                Section("In This Photo") { ForEach(areas, id: \.self) { item(.area($0), $0.title, $0.symbol) } }
            }
            Section {
                item(.brush, "Brush", "paintbrush.pointed")
                item(.linear, "Linear Gradient", "square.tophalf.filled")
                item(.radial, "Radial Gradient", "circle.circle")
            }
            Section {
                item(.color, "Color Range", "eyedropper")
                item(.luminance, "Luminance Range", "sun.max.circle")
                item(.depth, "Depth Range", "square.3.layers.3d")
            }
        } label: { label() }
            .menuOrder(.fixed)
            .accessibilityLabel(title)
    }

    private func item(_ kind: SelectionKind, _ title: String, _ symbol: String) -> some View {
        Button(title, systemImage: symbol) { Task { await model.add(kind, op: op, to: maskID) } }
    }
}

struct MaskPanel: View {
    @Bindable var model: EditorModel
    @State private var renaming: UUID?
    @State private var name = ""
    @Environment(\.isCompactEditor) private var isCompact

    var body: some View {
        Group {
            if isCompact { phone } else { pad }
        }
        .onChange(of: model.selectedMaskID) { showsSliders = startsWithSliders }
        .alert("Rename Mask", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $name)
            Button("Rename") { if let id = renaming, !name.isEmpty { model.editMask(id, "Rename Mask") { $0.name = name } } }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: Phone

    @State private var showsSliders = false

    @ViewBuilder private var phone: some View {
        if let mask = model.selectedMask {
            VStack(spacing: 4) {
                HStack(spacing: 0) {
                    IconButton(symbol: "chevron.left", label: "All masks", size: 14) { withAnimation(.snappy) { model.selectMask(nil) } }
                    Text(mask.name).font(Theme.heading).foregroundStyle(Theme.text).lineLimit(1)
                    Spacer()
                    IconButton(symbol: "circle.dotted.circle", label: "Show selection", isOn: model.showsOverlay) { model.showsOverlay.toggle() }
                    Picker("", selection: $showsSliders.animation(.snappy)) {
                        Text("Selection").tag(false)
                        Text("Edit").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 160)
                    .padding(.trailing, 12)
                }
                if showsSliders {
                    PhoneAdjust(model: model, inMask: true)
                } else {
                    ScrollView { MaskDetail(model: model, mask: mask).padding(.horizontal, 20).padding(.bottom, 10) }
                        .frame(maxHeight: 220)
                }
            }
        } else if model.recipe.masks.isEmpty {
            starter.padding(.horizontal, 20).padding(.vertical, 12)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(model.recipe.masks) { mask in
                        Chip(title: mask.name, symbol: mask.components.first?.source.symbol) { withAnimation(.snappy) { select(mask) } }
                            .opacity(mask.isEnabled ? 1 : 0.4)
                            .contextMenu { actions(mask) }
                    }
                    SelectionMenu(model: model, title: "New mask") { MenuChip(title: "New", symbol: "plus") }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
        }
    }

    // MARK: iPad

    @ViewBuilder private var pad: some View {
        VStack(alignment: .leading, spacing: 4) {
            if model.recipe.masks.isEmpty {
                starter
            } else {
                ForEach(model.recipe.masks) { row($0) }
                SelectionMenu(model: model, title: "New mask") { MenuChip(title: "New Mask", symbol: "plus") }.padding(.top, 8)
            }
        }
    }

    private func row(_ mask: Mask) -> some View {
        let isSelected = mask.id == model.selectedMaskID
        return HStack(spacing: 0) {
            Button { withAnimation(.snappy) { if isSelected { model.selectMask(nil) } else { select(mask) } } } label: {
                HStack(spacing: 10) {
                    Image(systemName: mask.components.first?.source.symbol ?? "circle.dashed").frame(width: 22)
                        .foregroundStyle(isSelected ? Theme.accent : Theme.dim)
                    Text(mask.name).font(Theme.label).foregroundStyle(Theme.text).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(QuietButtonStyle())
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            IconButton(symbol: mask.isEnabled ? "eye" : "eye.slash", label: mask.isEnabled ? "Hide mask" : "Show mask", size: 13) {
                model.editMask(mask.id, "Toggle Mask") { $0.isEnabled.toggle() }
            }
            Menu { actions(mask) } label: {
                Image(systemName: "ellipsis").font(.system(size: 13)).foregroundStyle(Theme.dim).frame(width: 32, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Mask options")
        }
        .padding(.leading, 10)
        .background(isSelected ? Theme.raised : .clear, in: RoundedRectangle(cornerRadius: 10))
        .contextMenu { actions(mask) }
    }

    // MARK: Shared

    /// With no masks yet there is nothing to list, so the common choices are one tap away.
    private var starter: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Edit one part of the photo").font(.footnote).foregroundStyle(Theme.faint)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: isCompact ? 4 : 2), spacing: 8) {
                quick(.subject, "Subject", "person.crop.rectangle")
                quick(.sky, "Sky", "cloud.sun")
                quick(.object, "Object", "viewfinder")
                SelectionMenu(model: model, title: "More selections") { tile("More", "ellipsis") }
            }
        }
    }

    private func quick(_ kind: SelectionKind, _ title: String, _ symbol: String) -> some View {
        Button { Task { await model.add(kind) } } label: { tile(title, symbol) }.buttonStyle(QuietButtonStyle())
    }

    private func tile(_ title: String, _ symbol: String) -> some View {
        VStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 18, weight: .medium)).frame(height: 22)
            Text(title).font(Theme.small)
        }
        .foregroundStyle(Theme.text)
        .frame(maxWidth: .infinity, minHeight: 66)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
    }

    private func select(_ mask: Mask) { model.selectMask(mask.id) }

    /// A finished selection is ready to edit. One that still needs painting or picking is not.
    private var startsWithSliders: Bool {
        guard let mask = model.selectedMask else { return false }
        if !mask.adjustments.isNeutral { return true }
        switch mask.components.last?.source {
        case .detected, .linear, .radial: return true
        default: return false
        }
    }

    @ViewBuilder private func actions(_ mask: Mask) -> some View {
        Button("Rename", systemImage: "pencil") {
            name = mask.name
            renaming = mask.id
        }
        Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicateMask(mask.id) }
        Button("Invert", systemImage: "circle.righthalf.filled") { model.editMask(mask.id, "Invert Mask") { $0.isInverted.toggle() } }
        Button(mask.isEnabled ? "Hide" : "Show", systemImage: mask.isEnabled ? "eye.slash" : "eye") {
            model.editMask(mask.id, "Toggle Mask") { $0.isEnabled.toggle() }
        }
        Button("Delete", systemImage: "trash", role: .destructive) { model.deleteMask(mask.id) }
    }
}

struct MenuChip: View {
    let title: String
    let symbol: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium))
            Text(title).font(Theme.label)
        }
        .foregroundStyle(Theme.text)
        .padding(.horizontal, 13)
        .frame(minHeight: 34)
        .background(Theme.raised, in: Capsule())
    }
}

/// How the selected mask is built: its parts, how they combine, and the controls of the current part.
struct MaskDetail: View {
    @Bindable var model: EditorModel
    let mask: Mask

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(mask.components.enumerated()), id: \.element.id) { index, component in row(component, isFirst: index == 0) }
            HStack(spacing: 8) {
                ForEach(MaskOp.allCases, id: \.self) { op in
                    SelectionMenu(model: model, title: op.title, op: op, maskID: mask.id) { MenuChip(title: op.title, symbol: op.symbol) }
                }
            }
            if let component = model.selectedComponent { controls(component) }
            if !mask.adjustments.isNeutral {
                EditRow(model: model, title: "Mask Amount", value: mask.amount, range: 0...2, neutral: 1) { v in
                    model.update { recipe in
                        if let i = recipe.masks.firstIndex(where: { $0.id == mask.id }) { recipe.masks[i].amount = v }
                    }
                }
            }
        }
    }

    private func row(_ component: MaskComponent, isFirst: Bool) -> some View {
        let isSelected = component.id == model.selectedComponent?.id
        return HStack(spacing: 0) {
            Button { model.selectedComponentID = component.id } label: {
                HStack(spacing: 8) {
                    Image(systemName: isFirst ? component.source.symbol : component.op.symbol).frame(width: 20)
                        .foregroundStyle(isSelected ? Theme.accent : Theme.dim)
                    Text(component.source.title).font(Theme.label).foregroundStyle(isSelected ? Theme.text : Theme.dim)
                    if component.isInverted { Text("inverted").font(Theme.small).foregroundStyle(Theme.faint) }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 38)
                .contentShape(Rectangle())
            }
            .buttonStyle(QuietButtonStyle())
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            Menu {
                if !isFirst {
                    Picker("Combine", selection: Binding(get: { component.op }, set: { op in change(component.id, "Combine") { $0.op = op } })) {
                        ForEach(MaskOp.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) }
                    }
                }
                Button("Invert", systemImage: "circle.righthalf.filled") { change(component.id, "Invert Selection") { $0.isInverted.toggle() } }
                Button("Remove", systemImage: "trash", role: .destructive) { model.removeComponent(component.id) }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 13)).foregroundStyle(Theme.dim).frame(width: 40, height: 38).contentShape(Rectangle())
            }
            .accessibilityLabel("Selection options")
        }
    }

    private func change(_ id: UUID, _ label: String, _ body: (inout MaskComponent) -> Void) {
        model.editMask(mask.id, label) { mask in
            if let i = mask.components.firstIndex(where: { $0.id == id }) { body(&mask.components[i]) }
        }
    }

    // MARK: Controls for one part

    @ViewBuilder private func controls(_ component: MaskComponent) -> some View {
        switch component.source {
        case .brush: BrushControls(model: model)
        case .radial(let g):
            EditRow(model: model, title: "Feather", value: g.feather, range: 0...1, neutral: 0.5) { v in
                model.updateComponent { if case .radial(var g) = $0 { g.feather = v; $0 = .radial(g) } }
            }
        case .color(let range):
            HStack(spacing: 10) {
                ForEach(range.samples.indices, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 5).fill(Color(range.samples[i])).frame(width: 26, height: 26)
                }
                Chip(title: range.samples.isEmpty ? "Pick a color" : "Add", symbol: "eyedropper", isOn: model.pick == .pickColor) {
                    if model.pick == .pickColor { model.cancelPick() } else { model.beginPick(.pickColor) }
                }
            }
            EditRow(model: model, title: "Range", step: component.source.title, value: range.tolerance, range: 0...1, neutral: 0.35) { v in
                model.updateComponent { if case .color(var r) = $0 { r.tolerance = v; $0 = .color(r) } }
            }
        case .luminance(let r):
            RangeRow(model: model, title: "Brightness", step: component.source.title, low: r.low, high: r.high, softness: r.softness,
                     colors: [.black, .white]) { low, high, softness in
                model.updateComponent { $0 = .luminance(LumaRangeMask(low: low, high: high, softness: softness)) }
            }
        case .depth(let r):
            RangeRow(model: model, title: "Far to near", step: component.source.title, low: r.low, high: r.high, softness: r.softness,
                     colors: [Color(red: 0.2, green: 0.3, blue: 0.5), Color(red: 0.95, green: 0.8, blue: 0.55)]) { low, high, softness in
                model.updateComponent { $0 = .depth(DepthRangeMask(low: low, high: high, softness: softness)) }
            }
        case .linear, .detected: EmptyView()
        }
    }
}

private struct BrushControls: View {
    @Bindable var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Chip(title: "Paint", symbol: "paintbrush.pointed", isOn: !model.brush.isEraser) { model.brush.isEraser = false }
                Chip(title: "Erase", symbol: "eraser", isOn: model.brush.isEraser) { model.brush.isEraser = true }
                Chip(title: "Edges", symbol: "wand.and.rays", isOn: model.brush.isEdgeAware) { model.brush.isEdgeAware.toggle() }
                    .accessibilityHint("Keeps paint inside matching areas")
            }
            BrushSizeRow(model: model)
            setting("Feather", \.feather)
            setting("Flow", \.flow)
            setting("Density", \.density)
        }
    }

    private func setting(_ title: String, _ path: WritableKeyPath<BrushStroke, Double>) -> some View {
        RowSlider(title: title, value: model.brush[keyPath: path] * 100, range: 0...100, onBegan: {},
                  onChange: { model.brush[keyPath: path] = $0 / 100 }, onEnded: {})
    }
}

/// Two handles over a ramp, with soft shoulders.
private struct RangeRow: View {
    let model: EditorModel
    let title: String
    /// What the step is called.
    let step: String
    let low: Double
    let high: Double
    let softness: Double
    let colors: [Color]
    let change: (_ low: Double, _ high: Double, _ softness: Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Theme.label).foregroundStyle(Theme.dim)
            GeometryReader { geo in
                let w = Double(geo.size.width)
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 5).fill(ramp(colors)).frame(height: 14).opacity(0.45)
                    RoundedRectangle(cornerRadius: 3).stroke(Theme.accent, lineWidth: 2)
                        .frame(width: max((high - low) * w, 4), height: 18).offset(x: low * w)
                    handle("Lower limit", at: low, width: w) { change(min($0, high - 0.02), high, softness) }
                    handle("Upper limit", at: high, width: w) { change(low, max($0, low + 0.02), softness) }
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 30)
            .coordinateSpace(.named("range"))
            EditRow(model: model, title: "Softness", step: step, value: softness, range: 0...0.5, neutral: 0.1) { change(low, high, $0) }
        }
    }

    private func handle(_ label: String, at value: Double, width: Double, _ set: @escaping (Double) -> Void) -> some View {
        Capsule().fill(Color.white).frame(width: 6, height: 26)
            .frame(width: 32, height: 34)
            .contentShape(Rectangle())
            .offset(x: value * width - 16)
            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("range"))
                .onChanged {
                    model.begin(step)
                    set(min(max(Double($0.location.x) / max(width, 1), 0), 1))
                }
                .onEnded { _ in model.commit() })
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue("\(Int(value * 100)) percent")
            .accessibilityAdjustableAction { direction in
                model.begin(step)
                set(min(max(value + (direction == .increment ? 0.05 : -0.05), 0), 1))
                model.commit()
            }
    }
}
