import Foundation

/// Zoom and pan of the canvas. View positions are in points, content positions 0-1 across the photo
/// as cropped.
struct Viewport: Equatable {
    var view = Point(1, 1)
    /// Pixel size of what is being shown. Only the ratio and the 100% zoom level depend on it.
    var content = Point(1, 1)
    /// Space kept clear around the photo when it is fitted.
    var margin = 12.0
    private(set) var zoom = 1.0
    private(set) var offset = Point(0, 0)

    static let maxZoom = 16.0

    var fitScale: Double {
        let room = Point(max(view.x - margin * 2, 1), max(view.y - margin * 2, 1))
        return min(room.x / max(content.x, 1), room.y / max(content.y, 1))
    }

    /// Points per photo pixel.
    var scale: Double { fitScale * zoom }
    var isFitted: Bool { zoom <= 1.0001 }

    /// Where the photo sits in the view.
    var origin: Point { view / 2 + offset - content * scale / 2 }
    var size: Point { content * scale }

    func toView(_ p: Point) -> Point { origin + p * size }
    func toContent(_ p: Point) -> Point { (p - origin) / size }

    /// The part of the photo on screen, as normalised minimum and maximum corners.
    var visible: (min: Point, max: Point) {
        let a = toContent(Point(0, 0)), b = toContent(view)
        return (Point(max(a.x, 0), max(a.y, 0)), Point(min(b.x, 1), min(b.y, 1)))
    }

    /// Zooms while keeping whatever is under `anchor` in place.
    mutating func zoom(by factor: Double, around anchor: Point) {
        let held = toContent(anchor)
        zoom = min(max(zoom * factor, 1), Self.maxZoom)
        offset += anchor - toView(held)
        settle()
    }

    mutating func pan(by delta: Point) {
        offset += delta
        settle()
    }

    /// Fitted, or one photo pixel per screen pixel at `anchor`.
    mutating func toggleActualSize(around anchor: Point, displayScale: Double) {
        if isFitted {
            zoom(by: max(1 / (fitScale * displayScale), 2), around: anchor)
        } else {
            fit()
        }
    }

    mutating func fit() {
        zoom = 1
        offset = Point(0, 0)
    }

    /// Keeps the photo from being dragged off screen.
    mutating func settle() {
        let slack = Point(max(size.x - view.x, 0) / 2, max(size.y - view.y, 0) / 2)
        let extra = zoom > 1 ? margin * 2 : 0
        let limit = Point(slack.x > 0 ? slack.x + extra : 0, slack.y > 0 ? slack.y + extra : 0)
        offset = Point(min(max(offset.x, -limit.x), limit.x), min(max(offset.y, -limit.y), limit.y))
    }
}

/// Warmth and tint as gains on linear red, green and blue.
enum WhiteBalance {
    /// Inputs are -1 to 1. Overall brightness is preserved.
    static func gains(temperature t: Double, tint m: Double) -> SIMD3<Double> {
        let g = SIMD3(exp2(0.42 * t + 0.1 * m), exp2(-0.3 * m), exp2(-0.5 * t + 0.1 * m))
        return g / (g.x * 0.2126 + g.y * 0.7152 + g.z * 0.0722)
    }

    /// The settings that turn a sampled linear colour grey. Used by the eyedropper.
    static func neutralising(_ c: SIMD3<Double>) -> (temperature: Double, tint: Double)? {
        guard c.x > 0.002, c.y > 0.002, c.z > 0.002 else { return nil }
        let r = log2(c.x), g = log2(c.y), b = log2(c.z)
        let t = (b - r) / 0.92
        let m = (g - r - 0.42 * t) / 0.4
        return (min(max(t, -1), 1), min(max(m, -1), 1))
    }
}

extension GeometryEdit {
    /// Cropped-photo position (0-1) to original-photo position (0-1). Masks and heals are stored in the latter.
    func photoPoint(fromOutput p: Point, source: Point) -> Point {
        transform(source: source).inverse.apply(p * outputSize(source: source)) / source
    }

    func outputPoint(fromPhoto p: Point, source: Point) -> Point {
        transform(source: source).apply(p * source) / outputSize(source: source)
    }
}
