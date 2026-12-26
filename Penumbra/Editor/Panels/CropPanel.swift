import SwiftUI

struct CropPanel: View {
    let model: EditorModel
    @State private var axis = Axis.straighten
    @Environment(\.isCompactEditor) private var isCompact

    private enum Axis: String, CaseIterable {
        case straighten, vertical, horizontal
        var title: String { rawValue.capitalized }
        var symbol: String {
            switch self {
            case .straighten: return "level"
            case .vertical: return "arrow.up.and.down"
            case .horizontal: return "arrow.left.and.right"
            }
        }
        var range: ClosedRange<Double> { self == .straighten ? -45...45 : -100...100 }
        func format(_ v: Double) -> String { self == .straighten ? String(format: "%.1f°", v) : "\(Int(v.rounded()))" }
    }

    private var geometry: GeometryEdit { model.recipe.geometry }

    private var isLandscape: Bool {
        let size = model.crop.size * geometry.orientedSize(model.photoSize)
        return size.x >= size.y
    }

    var body: some View {
        if isCompact { phone } else { pad }
    }

    private var phone: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                actions
                Spacer()
                Menu {
                    Picker("Aspect", selection: Binding(get: { geometry.aspect }, set: { model.setAspect($0, landscape: isLandscape) })) {
                        ForEach(AspectRatio.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Button("Swap Orientation", systemImage: "rectangle.portrait.rotate") { swapOrientation() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "aspectratio")
                        Text(geometry.aspect.title)
                    }
                    .font(Theme.label).foregroundStyle(Theme.text).frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 12)
            HStack(spacing: 14) {
                ForEach(Axis.allCases, id: \.self) { item in
                    Chip(title: item.title, symbol: item.symbol, isOn: item == axis) { withAnimation(.snappy) { axis = item } }
                }
            }
            RulerDial(value: value(axis), range: axis.range, format: axis.format, label: axis.title,
                      onBegan: { model.begin(axis.title) }, onChange: { set(axis, $0) }, onEnded: finish)
                .padding(.bottom, 6)
        }
    }

    private var pad: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 0) { actions }.padding(.horizontal, -10)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(AspectRatio.allCases, id: \.self) { aspect in
                    Button { model.setAspect(aspect, landscape: isLandscape) } label: {
                        Text(aspect.title).font(Theme.label)
                            .foregroundStyle(aspect == geometry.aspect ? Color.black : Theme.text)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(aspect == geometry.aspect ? Theme.accent : Theme.raised, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(QuietButtonStyle())
                    .accessibilityAddTraits(aspect == geometry.aspect ? .isSelected : [])
                }
            }
            ForEach(Axis.allCases, id: \.self) { item in
                RowSlider(title: item.title, value: value(item), range: item.range, format: item.format,
                          onBegan: { model.begin(item.title) }, onChange: { set(item, $0) }, onEnded: finish)
            }
        }
    }

    @ViewBuilder private var actions: some View {
        IconButton(symbol: "rotate.right", label: "Rotate") { model.editGeometry("Rotate") { $0.rotateClockwise() } }
        IconButton(symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", label: "Flip") { model.editGeometry("Flip") { $0.flip() } }
        IconButton(symbol: "wand.and.stars", label: "Level automatically") { Task { await model.levelHorizon() } }
        if !isCompact {
            IconButton(symbol: "rectangle.portrait.rotate", label: "Swap orientation") { swapOrientation() }
        }
        if !geometry.isIdentity {
            IconButton(symbol: "arrow.counterclockwise", label: "Reset crop") { model.editGeometry("Reset Crop") { $0 = GeometryEdit() } }
        }
    }

    private func swapOrientation() { model.setAspect(geometry.aspect, landscape: !isLandscape) }

    private func value(_ axis: Axis) -> Double {
        switch axis {
        case .straighten: return geometry.straighten
        case .vertical: return geometry.vertical
        case .horizontal: return geometry.horizontal
        }
    }

    private func set(_ axis: Axis, _ v: Double) {
        model.update {
            switch axis {
            case .straighten: $0.geometry.straighten = v
            case .vertical: $0.geometry.vertical = v
            case .horizontal: $0.geometry.horizontal = v
            }
        }
    }

    private func finish() {
        model.commit()
        withAnimation(.snappy) { model.refreshCropFrame() }
    }
}
