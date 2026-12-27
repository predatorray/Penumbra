import Foundation

struct Homography: Equatable {
    /// Row-major 3x3.
    var m: [Double]

    static let identity = Homography(m: [1, 0, 0, 0, 1, 0, 0, 0, 1])

    static func translation(_ t: Point) -> Homography { Homography(m: [1, 0, t.x, 0, 1, t.y, 0, 0, 1]) }
    static func scale(_ s: Point) -> Homography { Homography(m: [s.x, 0, 0, 0, s.y, 0, 0, 0, 1]) }
    /// Clockwise on screen, since y points down.
    static func rotation(degrees: Double) -> Homography {
        let r = degrees * .pi / 180
        return Homography(m: [cos(r), -sin(r), 0, sin(r), cos(r), 0, 0, 0, 1])
    }

    func apply(_ p: Point) -> Point {
        let w = m[6] * p.x + m[7] * p.y + m[8]
        return Point((m[0] * p.x + m[1] * p.y + m[2]) / w, (m[3] * p.x + m[4] * p.y + m[5]) / w)
    }

    /// `self` first, then `next`.
    func then(_ next: Homography) -> Homography {
        var out = [Double](repeating: 0, count: 9)
        for r in 0..<3 { for c in 0..<3 { for k in 0..<3 { out[r * 3 + c] += next.m[r * 3 + k] * m[k * 3 + c] } } }
        return Homography(m: out)
    }

    var inverse: Homography {
        let a = m
        let c0 = a[4] * a[8] - a[5] * a[7], c1 = a[5] * a[6] - a[3] * a[8], c2 = a[3] * a[7] - a[4] * a[6]
        let det = a[0] * c0 + a[1] * c1 + a[2] * c2
        let d = abs(det) < 1e-12 ? 1e-12 : det
        return Homography(m: [
            c0 / d, (a[2] * a[7] - a[1] * a[8]) / d, (a[1] * a[5] - a[2] * a[4]) / d,
            c1 / d, (a[0] * a[8] - a[2] * a[6]) / d, (a[2] * a[3] - a[0] * a[5]) / d,
            c2 / d, (a[1] * a[6] - a[0] * a[7]) / d, (a[0] * a[4] - a[1] * a[3]) / d,
        ])
    }

    var isAffine: Bool { abs(m[6]) < 1e-12 && abs(m[7]) < 1e-12 }
}

enum AspectRatio: String, Codable, CaseIterable {
    case free, original, square, fourFive, fiveSeven, threeFour, twoThree, nineSixteen, twoOne

    var title: String {
        switch self {
        case .free: return "Free"
        case .original: return "Original"
        case .square: return "Square"
        case .fourFive: return "4:5"
        case .fiveSeven: return "5:7"
        case .threeFour: return "3:4"
        case .twoThree: return "2:3"
        case .nineSixteen: return "9:16"
        case .twoOne: return "2:1"
        }
    }

    /// Short side over long side. Nil when there is no fixed ratio.
    private var short: Double? {
        switch self {
        case .free, .original: return nil
        case .square: return 1
        case .fourFive: return 4.0 / 5
        case .fiveSeven: return 5.0 / 7
        case .threeFour: return 3.0 / 4
        case .twoThree: return 2.0 / 3
        case .nineSixteen: return 9.0 / 16
        case .twoOne: return 1.0 / 2
        }
    }

    /// Width over height, following the orientation asked for.
    func ratio(for size: Point, landscape: Bool) -> Double? {
        if self == .original { return size.x / size.y }
        return short.map { landscape ? 1 / $0 : $0 }
    }
}

/// An upright rectangle in the straightened view. `center` is in photo space, so changing the
/// angle turns the photo around whatever the crop is centred on.
struct CropBox: Codable, Equatable {
    /// 0-1 across the oriented photo.
    var center = Point(0.5, 0.5)
    /// Width and height as fractions of the oriented photo.
    var size = Point(1, 1)
}

/// Everything that moves pixels. Applied after all tonal work, as one transform and one resample.
struct GeometryEdit: Codable, Equatable {
    /// Clockwise quarter turns, 0-3.
    private(set) var quarterTurns = 0
    var isFlipped = false
    /// Degrees clockwise, -45...45.
    var straighten = 0.0
    /// Keystone correction, -100...100.
    var vertical = 0.0
    var horizontal = 0.0
    var aspect = AspectRatio.original
    /// Nil keeps as much of the photo as the angle and perspective allow.
    var crop: CropBox?

    var isIdentity: Bool { self == GeometryEdit(aspect: aspect) }

    init(aspect: AspectRatio = .original) { self.aspect = aspect }

    // MARK: Spaces

    /// Photo size after quarter turns.
    func orientedSize(_ source: Point) -> Point { quarterTurns % 2 == 0 ? source : Point(source.y, source.x) }

    /// Source pixels to oriented pixels (flip, then quarter turns).
    private func orientation(_ source: Point) -> Homography {
        let size = orientedSize(source)
        return Homography.translation(-source / 2)
            .then(.scale(Point(isFlipped ? -1 : 1, 1)))
            .then(.rotation(degrees: Double(quarterTurns) * 90))
            .then(.translation(size / 2))
    }

    /// Keystone, in oriented pixels. The photo centre stays put.
    private func perspective(_ size: Point) -> Homography {
        let half = max(size.x, size.y) / 2
        let kx = horizontal / 100 * 0.35, ky = vertical / 100 * 0.35
        return Homography.translation(-size / 2)
            .then(.scale(Point(1 / half, 1 / half)))
            .then(Homography(m: [1, 0, 0, 0, 1, 0, kx, ky, 1]))
            .then(.scale(Point(half, half)))
            .then(.translation(size / 2))
    }

    /// Corners of the photo after perspective, clockwise from the top left.
    private func photoQuad(_ size: Point) -> [Point] {
        let h = perspective(size)
        return [Point(0, 0), Point(size.x, 0), size, Point(0, size.y)].map(h.apply)
    }

    // MARK: Crop

    /// The crop actually used: the requested one, shrunk about its centre until no empty corner shows.
    func effectiveCrop(source: Point) -> CropBox {
        let size = orientedSize(source)
        guard let crop else { return largestCrop(source: source, ratio: size.x / size.y) }
        return shrunkToFit(crop, size: size, cap: 1)
    }

    /// The biggest centred crop of a given shape.
    func largestCrop(source: Point, ratio: Double) -> CropBox {
        let size = orientedSize(source)
        let fitted = ratio > size.x / size.y ? Point(size.x, size.x / ratio) : Point(size.y * ratio, size.y)
        return shrunkToFit(CropBox(size: fitted / size), size: size, cap: .infinity)
    }

    private func shrunkToFit(_ box: CropBox, size: Point, cap: Double) -> CropBox {
        let quad = photoQuad(size)
        var box = box
        var center = box.center * size
        if !Self.edges(quad).allSatisfy({ $0.distance(center) > 0 }) {
            center = quad.reduce(Point(0, 0), +) / 4
            box.center = center / size
        }
        var k = cap
        for corner in cornerOffsets(box.size * size) {
            for edge in Self.edges(quad) {
                let approach = -(edge.normal.x * corner.x + edge.normal.y * corner.y)
                if approach > 1e-9 { k = min(k, edge.distance(center) / approach) }
            }
        }
        // A hair of slack avoids shrinking an exact fit because of rounding.
        if k.isFinite && abs(k - 1) > 1e-9 { box.size *= k }
        return box
    }

    /// Crop corners relative to the crop centre, turned back into photo space.
    private func cornerOffsets(_ cropSize: Point) -> [Point] {
        let back = Homography.rotation(degrees: -straighten), h = cropSize / 2
        return [Point(-h.x, -h.y), Point(h.x, -h.y), h, Point(-h.x, h.y)].map(back.apply)
    }

    private struct Edge {
        let origin: Point
        /// Points inward.
        let normal: Point
        func distance(_ p: Point) -> Double { (p.x - origin.x) * normal.x + (p.y - origin.y) * normal.y }
    }

    private static func edges(_ quad: [Point]) -> [Edge] {
        let area = zip(quad, quad.dropFirst() + quad.prefix(1)).reduce(0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }
        let sign = area >= 0 ? 1.0 : -1.0
        return zip(quad, quad.dropFirst() + quad.prefix(1)).map { a, b in
            let d = b - a, length = max((d.x * d.x + d.y * d.y).squareRoot(), 1e-12)
            return Edge(origin: a, normal: Point(-d.y, d.x) * sign / length)
        }
    }

    func contains(_ box: CropBox, source: Point) -> Bool {
        let size = orientedSize(source), center = box.center * size
        let edges = Self.edges(photoQuad(size)), slack = -1e-6 * max(size.x, size.y)
        return cornerOffsets(box.size * size).allSatisfy { corner in
            edges.allSatisfy { $0.distance(center + corner) >= slack }
        }
    }

    /// Goes from one valid crop toward another and stops at the photo's edge.
    /// Valid crops form a convex set, so bisecting the straight path is exact.
    func limited(from old: CropBox, to new: CropBox, source: Point) -> CropBox {
        if contains(new, source: source) { return new }
        var low = 0.0, high = 1.0
        for _ in 0..<24 {
            let t = (low + high) / 2
            let candidate = CropBox(center: old.center + (new.center - old.center) * t,
                                    size: old.size + (new.size - old.size) * t)
            if contains(candidate, source: source) { low = t } else { high = t }
        }
        return CropBox(center: old.center + (new.center - old.center) * low,
                       size: old.size + (new.size - old.size) * low)
    }

    /// Moves crop edges by on-screen amounts, in fractions of the oriented photo's pixels.
    /// `edges` are pixel offsets for left, top, right, bottom in the straightened view.
    func resized(_ box: CropBox, left: Double = 0, top: Double = 0, right: Double = 0, bottom: Double = 0,
                 ratio: Double? = nil, source: Point) -> CropBox {
        let size = orientedSize(source)
        let minimum = max(size.x, size.y) * 0.04
        var pixels = box.size * size
        let old = pixels
        pixels.x = max(pixels.x + right - left, minimum)
        pixels.y = max(pixels.y + bottom - top, minimum)
        if let ratio {
            // Follow whichever side was dragged further.
            let dx = abs(pixels.x - old.x) / old.x, dy = abs(pixels.y - old.y) / old.y
            if dx >= dy { pixels.y = pixels.x / ratio } else { pixels.x = pixels.y * ratio }
        }
        // The edge that was not dragged stays where it is.
        let grow = pixels - old
        let sx: Double = left != 0 ? -1 : (right != 0 ? 1 : 0), sy: Double = top != 0 ? -1 : (bottom != 0 ? 1 : 0)
        let shift = Homography.rotation(degrees: -straighten).apply(Point(grow.x * sx / 2, grow.y * sy / 2))
        let new = CropBox(center: box.center + shift / size, size: pixels / size)
        return limited(from: box, to: new, source: source)
    }

    // MARK: Transform

    /// Source pixels to output pixels for the given frame. Pass a bigger frame than the crop to see
    /// what lies outside it, as the crop tool does.
    func transform(source: Point, frame: CropBox) -> Homography {
        let size = orientedSize(source)
        return orientation(source)
            .then(perspective(size))
            .then(.translation(-(frame.center * size)))
            .then(.rotation(degrees: straighten))
            .then(.translation(frame.size * size / 2))
    }

    func transform(source: Point) -> Homography { transform(source: source, frame: effectiveCrop(source: source)) }

    func outputSize(source: Point) -> Point { effectiveCrop(source: source).size * orientedSize(source) }

    /// The smallest frame around the crop centre that shows the whole photo.
    func fullFrame(source: Point) -> CropBox {
        let size = orientedSize(source), crop = effectiveCrop(source: source)
        let turn = Homography.rotation(degrees: straighten), center = crop.center * size
        var half = Point(0, 0)
        for corner in photoQuad(size) {
            let p = turn.apply(corner - center)
            half = Point(max(half.x, abs(p.x)), max(half.y, abs(p.y)))
        }
        return CropBox(center: crop.center, size: half * 2 / size)
    }

    /// Where a crop sits inside a frame, 0-1 from the frame's top left. Both share the current angle.
    func placement(of box: CropBox, in frame: CropBox, source: Point) -> (min: Point, max: Point) {
        let size = orientedSize(source), frameSize = frame.size * size
        let shift = Homography.rotation(degrees: straighten).apply((box.center - frame.center) * size)
        let center = shift / frameSize + 0.5, half = box.size / frame.size / 2
        return (center - half, center + half)
    }

    /// Slides a crop by an on-screen amount in photo pixels, stopping at the photo's edge.
    func moved(_ box: CropBox, by delta: Point, source: Point) -> CropBox {
        let shift = Homography.rotation(degrees: -straighten).apply(delta) / orientedSize(source)
        return limited(from: box, to: CropBox(center: box.center + shift, size: box.size), source: source)
    }

    // MARK: Actions

    mutating func turn(quarters: Int, flips: Bool) {
        if flips { flip() }
        for _ in 0..<quarters { rotateClockwise() }
    }

    /// The turn that leaves the photo standing the way it does in `other`.
    func turn(toMatch other: GeometryEdit) -> (quarters: Int, flips: Bool) {
        turn(toQuarters: other.quarterTurns, isFlipped: other.isFlipped)
    }

    private func turn(toQuarters quarters: Int, isFlipped: Bool) -> (quarters: Int, flips: Bool) {
        var turned = self
        let flips = self.isFlipped != isFlipped
        if flips { turned.flip() }
        return ((quarters - turned.quarterTurns + 4) % 4, flips)
    }

    /// Turns the photo to a given position, makes a change there and turns it back.
    mutating func whileTurned(quarters: Int, isFlipped: Bool, _ change: (inout GeometryEdit) -> Void) {
        let there = turn(toQuarters: quarters, isFlipped: isFlipped)
        turn(quarters: there.quarters, flips: there.flips)
        change(&self)
        for _ in 0..<(4 - there.quarters) % 4 { rotateClockwise() }
        if there.flips { flip() }
    }

    /// Quarter turn clockwise. The crop turns with the photo.
    mutating func rotateClockwise() {
        quarterTurns = (quarterTurns + 1) % 4
        if var box = crop {
            box.center = Point(1 - box.center.y, box.center.x)
            box.size = Point(box.size.y, box.size.x)
            crop = box
        }
        (vertical, horizontal) = (horizontal, -vertical)
    }

    /// Mirrors what is on screen, whichever way the photo has been turned.
    mutating func flip() {
        isFlipped.toggle()
        if quarterTurns % 2 == 1 { quarterTurns = (quarterTurns + 2) % 4 }
        straighten = -straighten
        horizontal = -horizontal
        if var box = crop {
            box.center.x = 1 - box.center.x
            crop = box
        }
    }
}
