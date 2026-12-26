import Foundation

/// A tone curve through user-placed points. Interpolation is monotone cubic (Fritsch-Carlson), so
/// dragging one point never makes the curve overshoot somewhere else.
struct ToneCurve: Codable, Equatable {
    /// Always sorted by x, always at least two points, all within 0...1.
    private(set) var points: [Point]

    static let identity = ToneCurve([Point(0, 0), Point(1, 1)])
    static let maxPoints = 12
    private static let minGap = 0.02

    init(_ points: [Point]) {
        let sorted = points.map(Self.clamp).sorted { $0.x < $1.x }
        self.points = sorted.count >= 2 ? sorted : [Point(0, 0), Point(1, 1)]
    }

    var isIdentity: Bool { points.allSatisfy { abs($0.x - $0.y) < 1e-6 } && points[0].x == 0 && points.last!.x == 1 }

    private static func clamp(_ p: Point) -> Point {
        Point(min(max(p.x, 0), 1), min(max(p.y, 0), 1))
    }

    /// Adds a point and returns its index, or nil when it would crowd an existing one.
    mutating func insert(_ p: Point) -> Int? {
        let p = Self.clamp(p)
        guard points.count < Self.maxPoints,
              points.allSatisfy({ abs($0.x - p.x) >= Self.minGap }) else { return nil }
        let index = points.firstIndex { $0.x > p.x } ?? points.count
        points.insert(p, at: index)
        return index
    }

    /// Moves a point, keeping it between its neighbours.
    mutating func move(_ index: Int, to p: Point) {
        guard points.indices.contains(index) else { return }
        let low = index > 0 ? points[index - 1].x + Self.minGap : 0
        let high = index < points.count - 1 ? points[index + 1].x - Self.minGap : 1
        points[index] = Self.clamp(Point(min(max(p.x, low), high), p.y))
    }

    /// Removes an interior point. The two ends always stay.
    mutating func remove(_ index: Int) {
        guard index > 0, index < points.count - 1 else { return }
        points.remove(at: index)
    }

    func value(at x: Double) -> Double { sampler()(x) }

    func table(_ count: Int) -> [Double] {
        let sample = sampler()
        return (0..<count).map { sample(Double($0) / Double(count - 1)) }
    }

    func scaled(by k: Double) -> ToneCurve {
        ToneCurve(points.map { Point($0.x, $0.x + ($0.y - $0.x) * k) })
    }

    private func sampler() -> (Double) -> Double {
        let p = points, n = p.count
        var slope = [Double](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) { slope[i] = (p[i + 1].y - p[i].y) / max(p[i + 1].x - p[i].x, 1e-9) }
        var tangent = [Double](repeating: 0, count: n)
        tangent[0] = slope[0]
        tangent[n - 1] = slope[n - 2]
        for i in 1..<max(n - 1, 1) where n > 2 {
            tangent[i] = slope[i - 1] * slope[i] <= 0 ? 0 : (slope[i - 1] + slope[i]) / 2
        }
        for i in 0..<(n - 1) {
            if slope[i] == 0 {
                tangent[i] = 0
                tangent[i + 1] = 0
                continue
            }
            let a = tangent[i] / slope[i], b = tangent[i + 1] / slope[i]
            let r = a * a + b * b
            if r > 9 {
                let t = 3 / r.squareRoot()
                tangent[i] = t * a * slope[i]
                tangent[i + 1] = t * b * slope[i]
            }
        }
        return { x in
            if x <= p[0].x { return p[0].y }
            if x >= p[n - 1].x { return p[n - 1].y }
            let i = p.lastIndex { $0.x <= x }!
            let h = p[i + 1].x - p[i].x
            let t = (x - p[i].x) / h, t2 = t * t, t3 = t2 * t
            let y = (2 * t3 - 3 * t2 + 1) * p[i].y + (t3 - 2 * t2 + t) * h * tangent[i]
                + (-2 * t3 + 3 * t2) * p[i + 1].y + (t3 - t2) * h * tangent[i + 1]
            return min(max(y, 0), 1)
        }
    }
}

enum CurveChannel: String, Codable, CaseIterable {
    case luma, red, green, blue
    var title: String { self == .luma ? "All" : rawValue.capitalized }
}

struct ToneCurves: Codable, Equatable {
    var luma = ToneCurve.identity
    var red = ToneCurve.identity
    var green = ToneCurve.identity
    var blue = ToneCurve.identity
    /// Curves of a look that sits underneath these ones. Evaluated first.
    private var base: [ToneCurves] = []

    var isIdentity: Bool {
        luma.isIdentity && red.isIdentity && green.isIdentity && blue.isIdentity && base.allSatisfy(\.isIdentity)
    }

    subscript(channel: CurveChannel) -> ToneCurve {
        get {
            switch channel {
            case .luma: return luma
            case .red: return red
            case .green: return green
            case .blue: return blue
            }
        }
        set {
            switch channel {
            case .luma: luma = newValue
            case .red: red = newValue
            case .green: green = newValue
            case .blue: blue = newValue
            }
        }
    }

    func scaled(by k: Double) -> ToneCurves {
        var result = self
        for channel in CurveChannel.allCases { result[channel] = self[channel].scaled(by: k) }
        result.base = base.map { $0.scaled(by: k) }
        return result
    }

    /// `other` applied to the output of `self`.
    func composed(with other: ToneCurves) -> ToneCurves {
        if other.isIdentity { return self }
        var result = other
        result.base = [self] + other.base
        return result
    }

    /// Interleaved RGB lookup table: `count` entries of three floats.
    func table(_ count: Int = 256) -> [Float] {
        var rgb = (0..<count).map { i -> SIMD3<Double> in SIMD3(repeating: Double(i) / Double(count - 1)) }
        for curves in base + [self] {
            let l = curves.luma.table(1024), r = curves.red.table(1024)
            let g = curves.green.table(1024), b = curves.blue.table(1024)
            for i in 0..<count {
                rgb[i].x = lookup(l, lookup(r, rgb[i].x))
                rgb[i].y = lookup(l, lookup(g, rgb[i].y))
                rgb[i].z = lookup(l, lookup(b, rgb[i].z))
            }
        }
        return rgb.flatMap { [Float($0.x), Float($0.y), Float($0.z)] }
    }

    private func lookup(_ table: [Double], _ x: Double) -> Double {
        let position = min(max(x, 0), 1) * Double(table.count - 1)
        let i = min(Int(position), table.count - 2)
        return table[i] + (table[i + 1] - table[i]) * (position - Double(i))
    }
}
