import Foundation

/// One use of the healing brush. The repaired pixels are baked into a patch image when the stroke
/// ends; the photo itself is never touched, and deleting the entry brings the original back.
struct HealStroke: Codable, Equatable, Identifiable {
    enum Mode: String, Codable, CaseIterable {
        /// Generates new content with the inpainting model.
        case erase
        /// Borrows texture from elsewhere and matches tone at the seam.
        case heal
        /// Copies another area exactly.
        case clone

        var title: String {
            switch self {
            case .erase: return "Smart Erase"
            case .heal: return "Heal"
            case .clone: return "Clone"
            }
        }

        var symbol: String {
            switch self {
            case .erase: return "wand.and.stars"
            case .heal: return "bandage"
            case .clone: return "square.on.square"
            }
        }
    }

    var id = UUID()
    var mode = Mode.erase
    var stroke: BrushStroke
    /// A detected object to remove, used in place of the stroke. Names a mask bitmap.
    var areaID: String?
    /// Where heal and clone read from, relative to the stroke, in photo fractions.
    var sourceOffset: Point?
    var opacity = 1.0
    /// Name of the baked patch image and the photo pixels it covers.
    var patchID: String?
    var patchRect: PixelRect?
    /// The patches of earlier repairs that this one was made over. Nil when that was not recorded.
    var basis: [String]?

    /// Which of the repairs below reach into the pixels this one was made from.
    /// - Parameter photo: size of the photo in pixels.
    func basis(in below: [HealStroke], photo: Point) -> [String] {
        guard let patchRect else { return [] }
        var area = patchRect
        var sources = [patchRect]
        if mode == .erase {
            // The model fills the hole from what surrounds it.
            let side = max(InpaintPlanner.modelSize, max(area.width, area.height) * 2)
            area.x += (area.width - side) / 2
            area.y += (area.height - side) / 2
            area.width = side
            area.height = side
            sources = [area]
        } else if let offset = sourceOffset {
            area.x += Int((offset.x * photo.x).rounded())
            area.y += Int((offset.y * photo.y).rounded())
            sources.append(area)
        }
        return below.filter { heal in heal.patchRect.map { rect in sources.contains { $0.intersects(rect) } } ?? false }.compactMap(\.patchID)
    }
}

/// Chooses which squares of the photo to send through the 512-pixel inpainting model.
enum InpaintPlanner {
    static let modelSize = 512

    /// - Parameters:
    ///   - hole: pixels to replace, at full photo size or a reduced size with `scale` full pixels per hole pixel.
    /// - Returns: square crops in full-photo pixels, to be run in order so later ones see earlier results.
    static func tiles(hole: GrayRaster, scale: Double, photo: (width: Int, height: Int)) -> [PixelRect] {
        guard let box = bounds(of: hole) else { return [] }
        let full = (x: Double(box.x) * scale, y: Double(box.y) * scale,
                    w: Double(box.width) * scale, h: Double(box.height) * scale)
        let limit = Double(min(photo.width, photo.height))
        let single = min(max(Double(modelSize), max(full.w, full.h) * 2), limit)

        // A long thin hole (a power line) would be shrunk to nothing in one crop. Walk along it.
        let thickness = Double(Self.thickness(of: hole)) * scale
        let walking = min(max(Double(modelSize), thickness * 5), limit)
        let fitsInOne = max(full.w, full.h) <= limit * 0.98
        if fitsInOne && single <= walking * 1.6 {
            return [square(centerX: full.x + full.w / 2, centerY: full.y + full.h / 2, side: single, photo: photo)]
        }

        let side = fitsInOne ? min(walking, single) : (thickness * 2 > limit ? limit : walking)
        let step = side * 0.5
        let columns = max(Int((full.w / step).rounded(.up)), 1), rows = max(Int((full.h / step).rounded(.up)), 1)
        var tiles: [PixelRect] = []
        for row in 0..<rows {
            for column in 0..<columns {
                let cell = PixelRect(x: Int((full.x + Double(column) * full.w / Double(columns)) / scale),
                                     y: Int((full.y + Double(row) * full.h / Double(rows)) / scale),
                                     width: Int((full.w / Double(columns) / scale).rounded(.up)) + 1,
                                     height: Int((full.h / Double(rows) / scale).rounded(.up)) + 1)
                guard touches(hole, cell) else { continue }
                tiles.append(square(centerX: (Double(cell.x) + Double(cell.width) / 2) * scale,
                                    centerY: (Double(cell.y) + Double(cell.height) / 2) * scale,
                                    side: side, photo: photo))
            }
        }
        return tiles
    }

    static func bounds(of mask: GrayRaster) -> PixelRect? {
        var x0 = Int.max, y0 = Int.max, x1 = -1, y1 = -1
        for y in 0..<mask.height {
            for x in 0..<mask.width where mask.pixels[y * mask.width + x] > 8 {
                x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
            }
        }
        return x1 < 0 ? nil : PixelRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
    }

    /// Side of the largest square that fits inside the hole.
    static func thickness(of mask: GrayRaster) -> Int {
        var above = [Int](repeating: 0, count: mask.width + 1), best = 0
        for y in 0..<mask.height {
            var row = [Int](repeating: 0, count: mask.width + 1)
            for x in 0..<mask.width where mask.pixels[y * mask.width + x] > 8 {
                row[x + 1] = 1 + min(row[x], above[x + 1], above[x])
                best = max(best, row[x + 1])
            }
            above = row
        }
        return best
    }

    private static func touches(_ mask: GrayRaster, _ r: PixelRect) -> Bool {
        for y in max(r.y, 0)..<min(r.maxY, mask.height) {
            for x in max(r.x, 0)..<min(r.maxX, mask.width) where mask.pixels[y * mask.width + x] > 8 { return true }
        }
        return false
    }

    private static func square(centerX: Double, centerY: Double, side: Double,
                               photo: (width: Int, height: Int)) -> PixelRect {
        let s = min(Int(side.rounded()), min(photo.width, photo.height))
        return PixelRect(x: min(max(Int(centerX) - s / 2, 0), photo.width - s),
                         y: min(max(Int(centerY) - s / 2, 0), photo.height - s), width: s, height: s)
    }
}

enum SeamlessClone {
    /// Lays `source` over `destination` inside the mask and bends its tone so the seam disappears.
    /// This is Poisson image editing: the correction added to the source is the smoothest field that
    /// equals (destination - source) on the rim.
    static func heal(destination: RGBRaster, source: RGBRaster, mask: GrayRaster) -> RGBRaster {
        precondition(destination.width == source.width && destination.height == source.height
                     && mask.width == source.width && mask.height == source.height)
        let w = mask.width, h = mask.height
        var fixed = [Bool](repeating: true, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let onBorder = x == 0 || y == 0 || x == w - 1 || y == h - 1
                fixed[y * w + x] = onBorder || mask.pixels[y * w + x] <= 8
            }
        }
        var difference = [Float](repeating: 0, count: w * h * 3)
        for i in 0..<(w * h) where fixed[i] {
            for c in 0..<3 { difference[i * 3 + c] = destination.pixels[i * 3 + c] - source.pixels[i * 3 + c] }
        }
        let field = solveMembrane(difference, fixed: fixed, width: w, height: h)
        var out = destination
        for i in 0..<(w * h) {
            let a = Float(mask.pixels[i]) / 255
            guard a > 0 else { continue }
            for c in 0..<3 {
                let healed = source.pixels[i * 3 + c] + field[i * 3 + c]
                out.pixels[i * 3 + c] += (healed - out.pixels[i * 3 + c]) * a
            }
        }
        return out
    }

    /// Solves Laplace's equation over the free pixels, coarse to fine.
    private static func solveMembrane(_ values: [Float], fixed: [Bool], width w: Int, height h: Int) -> [Float] {
        var field = values
        if w > 8 && h > 8 {
            // Average the known pixels down, solve there, and use that as the starting point.
            let cw = (w + 1) / 2, ch = (h + 1) / 2
            var coarse = [Float](repeating: 0, count: cw * ch * 3)
            var coarseFixed = [Bool](repeating: false, count: cw * ch)
            for y in 0..<ch {
                for x in 0..<cw {
                    var sum = SIMD3<Float>(repeating: 0), n: Float = 0
                    for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
                        let fx = x * 2 + dx, fy = y * 2 + dy
                        guard fx < w, fy < h, fixed[fy * w + fx] else { continue }
                        let i = (fy * w + fx) * 3
                        sum += SIMD3(values[i], values[i + 1], values[i + 2])
                        n += 1
                    }
                    guard n > 0 else { continue }
                    coarseFixed[y * cw + x] = true
                    for c in 0..<3 { coarse[(y * cw + x) * 3 + c] = sum[c] / n }
                }
            }
            let solved = solveMembrane(coarse, fixed: coarseFixed, width: cw, height: ch)
            for y in 0..<h {
                for x in 0..<w where !fixed[y * w + x] {
                    for c in 0..<3 { field[(y * w + x) * 3 + c] = solved[(y / 2 * cw + x / 2) * 3 + c] }
                }
            }
        }
        let sweeps = w <= 8 || h <= 8 ? 60 : 16
        let relaxation: Float = w <= 8 || h <= 8 ? 1.2 : 1.5
        field.withUnsafeMutableBufferPointer { f in
            fixed.withUnsafeBufferPointer { fixed in
                for sweep in 0..<(sweeps * 2) {
                    for y in 0..<h {
                        for x in stride(from: (y + sweep) % 2, to: w, by: 2) where !fixed[y * w + x] {
                            let i = (y * w + x) * 3
                            var n: Float = 0
                            var s0: Float = 0, s1: Float = 0, s2: Float = 0
                            if x > 0 { n += 1; s0 += f[i - 3]; s1 += f[i - 2]; s2 += f[i - 1] }
                            if x < w - 1 { n += 1; s0 += f[i + 3]; s1 += f[i + 4]; s2 += f[i + 5] }
                            if y > 0 { let j = i - w * 3; n += 1; s0 += f[j]; s1 += f[j + 1]; s2 += f[j + 2] }
                            if y < h - 1 { let j = i + w * 3; n += 1; s0 += f[j]; s1 += f[j + 1]; s2 += f[j + 2] }
                            f[i] += (s0 / n - f[i]) * relaxation
                            f[i + 1] += (s1 / n - f[i + 1]) * relaxation
                            f[i + 2] += (s2 / n - f[i + 2]) * relaxation
                        }
                    }
                }
            }
        }
        return field
    }

    /// Finds a nearby area whose surroundings look most like the surroundings of the hole.
    /// Returns an offset in pixels, or nil when nothing nearby fits.
    static func bestOffset(in image: RGBRaster, mask: GrayRaster) -> SIMD2<Int>? {
        guard let box = InpaintPlanner.bounds(of: mask) else { return nil }
        let w = image.width, h = image.height
        let pad = max(3, max(box.width, box.height) / 6)
        // Compare along the rim only: that is where a mismatch would be visible.
        var rim: [SIMD2<Int>] = []
        let stepSize = max(1, max(box.width, box.height) / 24)
        for y in stride(from: max(box.y - pad, 0), to: min(box.maxY + pad, h), by: stepSize) {
            for x in stride(from: max(box.x - pad, 0), to: min(box.maxX + pad, w), by: stepSize)
            where mask[x, y] <= 8 { rim.append(SIMD2(x, y)) }
        }
        guard !rim.isEmpty else { return nil }
        let reach = max(box.width, box.height) * 3 + pad
        let coarse = max(2, max(box.width, box.height) / 8)
        func cost(_ ox: Int, _ oy: Int) -> Float? {
            guard box.x + ox >= 0, box.y + oy >= 0, box.maxX + ox <= w, box.maxY + oy <= h else { return nil }
            // The area we copy from must not contain what we are removing.
            guard abs(ox) >= box.width + 1 || abs(oy) >= box.height + 1 else { return nil }
            var sum: Float = 0, n: Float = 0
            for p in rim {
                let q = SIMD2(p.x + ox, p.y + oy)
                guard q.x >= 0, q.y >= 0, q.x < w, q.y < h else { continue }
                let d = image[p.x, p.y] - image[q.x, q.y]
                sum += d.x * d.x + d.y * d.y + d.z * d.z
                n += 1
            }
            guard n >= Float(rim.count) * 0.6 else { return nil }
            return sum / n + Float(ox * ox + oy * oy).squareRoot() / Float(reach) * 0.002
        }
        var best: (cost: Float, offset: SIMD2<Int>)?
        func consider(_ ox: Int, _ oy: Int) {
            if let c = cost(ox, oy), c < best?.cost ?? .infinity { best = (c, SIMD2(ox, oy)) }
        }
        for oy in stride(from: -reach, through: reach, by: coarse) {
            for ox in stride(from: -reach, through: reach, by: coarse) { consider(ox, oy) }
        }
        // Line up to the pixel, or bricks and railings break at the seam.
        if let rough = best?.offset {
            for oy in (rough.y - coarse)...(rough.y + coarse) {
                for ox in (rough.x - coarse)...(rough.x + coarse) { consider(ox, oy) }
            }
        }
        return best?.offset
    }
}

enum GrainMatch {
    /// A generated fill is smoother than the photo around it, which gives it away at 100%.
    /// Measures the fine noise outside the hole and adds what is missing inside. Repeatable.
    static func apply(to image: RGBRaster, mask: GrayRaster, seed: UInt64 = 1) -> RGBRaster {
        let outside = noiseLevel(image, mask: mask, inside: false)
        let inside = noiseLevel(image, mask: mask, inside: true)
        let missing = max(outside * outside - inside * inside, 0).squareRoot()
        guard missing > 0.0015 else { return image }
        var out = image
        var state = seed &* 0x9E3779B97F4A7C15 | 1
        func uniform() -> Float {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Float(state >> 40) / Float(1 << 24)
        }
        for i in 0..<mask.pixels.count where mask.pixels[i] > 0 {
            // Three uniforms are close enough to a bell curve here. Their variance is 1/4.
            let noise = (uniform() + uniform() + uniform() - 1.5) * 2 * min(missing, 0.06)
            let a = Float(mask.pixels[i]) / 255
            for c in 0..<3 { out.pixels[i * 3 + c] = min(max(out.pixels[i * 3 + c] + noise * a, 0), 1) }
        }
        return out
    }

    /// Robust noise estimate: the median absolute response to a Laplacian, which edges barely move.
    static func noiseLevel(_ image: RGBRaster, mask: GrayRaster, inside: Bool) -> Float {
        let w = image.width, h = image.height
        guard w > 2, h > 2 else { return 0 }
        var responses: [Float] = []
        func luma(_ i: Int) -> Float {
            image.pixels[i * 3] * 0.2126 + image.pixels[i * 3 + 1] * 0.7152 + image.pixels[i * 3 + 2] * 0.0722
        }
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let i = y * w + x
                guard (mask.pixels[i] > 128) == inside, inside || mask.pixels[i] == 0 else { continue }
                responses.append(abs(luma(i) * 4 - luma(i - 1) - luma(i + 1) - luma(i - w) - luma(i + w)))
            }
        }
        guard responses.count > 16 else { return 0 }
        responses.sort()
        // 0.6745 turns a median into a standard deviation; sqrt(20) is the Laplacian's own gain.
        return responses[responses.count / 2] / 0.6745 / 4.4721
    }
}
