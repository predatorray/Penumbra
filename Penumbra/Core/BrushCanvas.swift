import Foundation

/// Turns brush strokes into a mask bitmap. While a stroke is being drawn only the new stamps are
/// painted, so cost follows finger speed and not stroke length.
final class BrushCanvas {
    private(set) var raster: GrayRaster
    /// Photo at the same size as the raster. Needed for edge-aware strokes.
    var guide: RGBRaster?

    private var painted: [BrushStroke] = []
    /// Distance left over since the last stamp of the stroke in progress.
    private var carry: Float = 0

    init(width: Int, height: Int, guide: RGBRaster? = nil) {
        raster = GrayRaster(width: width, height: height)
        self.guide = guide.flatMap { $0.width == width && $0.height == height ? $0 : nil }
    }

    /// Brings the bitmap up to date. Returns false if nothing changed.
    @discardableResult
    func update(to strokes: [BrushStroke]) -> Bool {
        if strokes == painted { return false }
        if !extendsPainted(strokes) {
            raster = GrayRaster(width: raster.width, height: raster.height)
            painted = []
        }
        for (index, stroke) in strokes.enumerated() {
            if index < painted.count {
                let done = painted[index].points.count
                if done < stroke.points.count { paint(stroke, from: done) }
            } else {
                carry = 0
                paint(stroke, from: 0)
            }
        }
        painted = strokes
        return true
    }

    /// True when `strokes` is what we have plus more points on the last stroke and/or more strokes.
    private func extendsPainted(_ strokes: [BrushStroke]) -> Bool {
        guard strokes.count >= painted.count else { return false }
        for (index, old) in painted.enumerated() {
            var new = strokes[index]
            let isLast = index == painted.count - 1
            guard isLast ? new.points.count >= old.points.count : new.points.count == old.points.count else { return false }
            new.points = Array(new.points.prefix(old.points.count))
            if new != old { return false }
        }
        return true
    }

    private func paint(_ stroke: BrushStroke, from first: Int) {
        let size = SIMD2(Float(raster.width), Float(raster.height))
        let radius = max(Float(stroke.radius) * max(size.x, size.y), 0.75)
        let spacing = max(radius * 0.2, 0.5)
        for index in first..<stroke.points.count {
            let to = stroke.points[index] * size
            guard index > 0 else {
                stamp(stroke, at: to, radius: radius)
                continue
            }
            let from = stroke.points[index - 1] * size
            let delta = to - from
            let length = (delta.x * delta.x + delta.y * delta.y).squareRoot()
            guard length > 0 else { continue }
            var travelled = spacing - carry
            while travelled <= length {
                stamp(stroke, at: from + delta * (travelled / length), radius: radius)
                travelled += spacing
            }
            carry = length - (travelled - spacing)
        }
    }

    private func stamp(_ stroke: BrushStroke, at center: SIMD2<Float>, radius: Float) {
        let w = raster.width, h = raster.height
        let x0 = max(Int(center.x - radius), 0), x1 = min(Int(center.x + radius) + 1, w)
        let y0 = max(Int(center.y - radius), 0), y1 = min(Int(center.y + radius) + 1, h)
        guard x0 < x1, y0 < y1 else { return }
        let core = radius * Float(1 - min(max(stroke.feather, 0), 1))
        let flow = Float(stroke.flow), ceiling = Float(stroke.density) * 255
        let edgeGuide = stroke.isEdgeAware ? guide : nil
        let reference = edgeGuide.map { $0[min(max(Int(center.x), 0), w - 1), min(max(Int(center.y), 0), h - 1)] }

        raster.pixels.withUnsafeMutableBufferPointer { buffer in
            for y in y0..<y1 {
                let dy = Float(y) + 0.5 - center.y
                for x in x0..<x1 {
                    let dx = Float(x) + 0.5 - center.x
                    let d = (dx * dx + dy * dy).squareRoot()
                    guard d < radius else { continue }
                    var strength = (1 - smoothstep(core, radius, d)) * flow
                    if d <= core { strength = flow }
                    if let edgeGuide, let reference {
                        strength *= 1 - smoothstep(0.06, 0.16, RegionGrow.distance(edgeGuide[x, y], reference))
                    }
                    let i = y * w + x
                    let old = Float(buffer[i])
                    let new = stroke.isEraser ? old * (1 - strength)
                        : (old < ceiling ? old + (ceiling - old) * strength : old)
                    buffer[i] = UInt8(min(max(new.rounded(), 0), 255))
                }
            }
        }
    }
}
