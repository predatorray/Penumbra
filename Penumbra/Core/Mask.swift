import Foundation

// Mask geometry is stored in source-photo coordinates: x and y run 0-1 across the uncropped,
// unrotated photo with the origin at the top left. Lengths are fractions of the long side.
// Cropping or straightening later therefore never moves a mask off its subject.

enum MaskOp: String, Codable, CaseIterable {
    case add, subtract, intersect

    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .add: return "plus.circle"
        case .subtract: return "minus.circle"
        case .intersect: return "circle.lefthalf.filled.righthalf.striped.horizontal"
        }
    }
}

struct LinearGradientMask: Codable, Equatable {
    /// Full effect at and behind `start`, none at and beyond `end`.
    var start: Point
    var end: Point
}

struct RadialGradientMask: Codable, Equatable {
    var center: Point
    var radiusX: Double
    var radiusY: Double
    /// Degrees, clockwise on screen.
    var angle = 0.0
    /// 0 is a hard edge, 1 fades from the very centre.
    var feather = 0.5
}

struct ColorRangeMask: Codable, Equatable {
    /// Display-referred sRGB samples, up to `maxSamples`.
    var samples: [SIMD3<Double>]
    /// 0-1. How far from a sample still counts.
    var tolerance = 0.35
    static let maxSamples = 4
}

struct LumaRangeMask: Codable, Equatable {
    /// Display-referred brightness, 0-1.
    var low = 0.6
    var high = 1.0
    var softness = 0.15
}

struct DepthRangeMask: Codable, Equatable {
    /// 0 is the farthest thing in the photo, 1 the nearest.
    var low = 0.0
    var high = 0.4
    var softness = 0.1
}

struct BrushStroke: Codable, Equatable, Identifiable {
    var id = UUID()
    var points: [SIMD2<Float>] = []
    var radius = 0.04
    var feather = 0.6
    var flow = 0.8
    var density = 1.0
    var isEraser = false
    /// Keeps paint on surfaces that match the colour under the brush centre.
    var isEdgeAware = false
}

/// What was detected. The pixels live in a PNG next to the project file, named by `rasterID`.
struct DetectedMask: Codable, Equatable {
    enum Kind: Codable, Equatable {
        case subject, background, sky
        case person(Int)
        case landscape(LandscapeClass)
        case object
    }

    var kind: Kind
    var rasterID: String
}

enum MaskSource: Codable, Equatable {
    case detected(DetectedMask)
    case brush([BrushStroke])
    case linear(LinearGradientMask)
    case radial(RadialGradientMask)
    case color(ColorRangeMask)
    case luminance(LumaRangeMask)
    case depth(DepthRangeMask)

    var title: String {
        switch self {
        case .detected(let d):
            switch d.kind {
            case .subject: return "Subject"
            case .background: return "Background"
            case .sky: return "Sky"
            case .person(let index): return "Person \(index + 1)"
            case .landscape(let area): return area.title
            case .object: return "Object"
            }
        case .brush: return "Brush"
        case .linear: return "Linear Gradient"
        case .radial: return "Radial Gradient"
        case .color: return "Color Range"
        case .luminance: return "Luminance Range"
        case .depth: return "Depth Range"
        }
    }

    var symbol: String {
        switch self {
        case .detected(let d):
            switch d.kind {
            case .subject: return "person.crop.rectangle"
            case .background: return "person.and.background.dotted"
            case .sky: return "cloud.sun"
            case .person: return "person"
            case .landscape(let area): return area.symbol
            case .object: return "viewfinder"
            }
        case .brush: return "paintbrush.pointed"
        case .linear: return "square.tophalf.filled"
        case .radial: return "circle.circle"
        case .color: return "eyedropper"
        case .luminance: return "sun.max.circle"
        case .depth: return "square.3.layers.3d"
        }
    }
}

struct MaskComponent: Codable, Equatable, Identifiable {
    var id = UUID()
    var op = MaskOp.add
    var source: MaskSource
    var isInverted = false
}

struct Mask: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    /// Evaluated in order. The first one always starts the selection, whatever its `op`.
    var components: [MaskComponent]
    var isInverted = false
    var isEnabled = true
    /// Scales every adjustment, 0-2.
    var amount = 1.0
    var adjustments = Adjustments()

    var effective: Adjustments { adjustments.scaled(by: amount) }
    var isActive: Bool { isEnabled && !components.isEmpty && !effective.isNeutral }
}

/// Photo regions recognised by the scene model, grouped the way a photographer thinks of them.
enum LandscapeClass: String, Codable, CaseIterable {
    case sky, mountains, vegetation, water, ground, architecture, people

    var title: String { rawValue.capitalized }

    var symbol: String {
        switch self {
        case .sky: return "cloud.sun"
        case .mountains: return "mountain.2"
        case .vegetation: return "leaf"
        case .water: return "water.waves"
        case .ground: return "road.lanes"
        case .architecture: return "building.2"
        case .people: return "person.2"
        }
    }

    /// Label names as they appear in the model's own metadata.
    private var labels: Set<String> {
        switch self {
        case .sky: return ["sky (other)"]
        case .mountains: return ["mountain", "rock"]
        case .vegetation: return ["tree", "grass", "flower", "potted plant"]
        case .water: return ["sea", "river", "water (other)"]
        case .ground: return ["sand", "dirt", "gravel", "road", "pavement", "snow", "playingfield", "platform",
                              "railroad", "floor (wood)", "floor (other)"]
        case .architecture: return ["house", "building (other)", "bridge", "roof", "wall (brick)", "wall (stone)",
                                    "wall (tile)", "wall (wood)", "wall (other)", "window (other)", "stairs", "fence",
                                    "door", "tent"]
        case .people: return ["person"]
        }
    }

    /// Maps the model's label list to region indices, so nothing depends on hard-coded class numbers.
    static func indexTable(labels names: [String]) -> [Int: LandscapeClass] {
        var table: [Int: LandscapeClass] = [:]
        for (index, name) in names.enumerated() {
            if let match = allCases.first(where: { $0.labels.contains(name) }) { table[index] = match }
        }
        return table
    }

    /// Regions covering at least `minimum` of the photo, largest first.
    static func present(in classes: [Int32], labels: [String], minimum: Double = 0.01) -> [LandscapeClass] {
        let table = indexTable(labels: labels)
        var counts: [LandscapeClass: Int] = [:]
        for value in classes { if let c = table[Int(value)] { counts[c, default: 0] += 1 } }
        return counts.filter { Double($0.value) >= minimum * Double(classes.count) }
            .sorted { $0.value > $1.value }.map(\.key)
    }

    func raster(from classes: [Int32], width: Int, height: Int, labels: [String]) -> GrayRaster {
        let table = Self.indexTable(labels: labels)
        return GrayRaster(width: width, height: height,
                          pixels: classes.map { table[Int($0)] == self ? 255 : 0 })
    }
}
