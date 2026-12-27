import Foundation

/// 8-bit single-channel bitmap, top row first. Masks are stored and passed around in this form.
struct GrayRaster: Equatable {
    let width: Int
    let height: Int
    var pixels: [UInt8]

    init(width: Int, height: Int, fill: UInt8 = 0) {
        self.init(width: width, height: height, pixels: [UInt8](repeating: fill, count: width * height))
    }

    init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(width > 0 && height > 0 && pixels.count == width * height)
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    subscript(x: Int, y: Int) -> UInt8 {
        get { pixels[y * width + x] }
        set { pixels[y * width + x] = newValue }
    }

    /// Share of the image that is selected, 0-1.
    var coverage: Double {
        Double(pixels.reduce(0) { $0 + Int($1) }) / Double(255 * pixels.count)
    }
}

/// Interleaved float RGB, top row first, display-referred 0-1.
struct RGBRaster: Equatable {
    let width: Int
    let height: Int
    var pixels: [Float]

    init(width: Int, height: Int, pixels: [Float]? = nil) {
        precondition(width > 0 && height > 0)
        self.width = width
        self.height = height
        self.pixels = pixels ?? [Float](repeating: 0, count: width * height * 3)
        precondition(self.pixels.count == width * height * 3)
    }

    subscript(x: Int, y: Int) -> SIMD3<Float> {
        get {
            let i = (y * width + x) * 3
            return SIMD3(pixels[i], pixels[i + 1], pixels[i + 2])
        }
        set {
            let i = (y * width + x) * 3
            pixels[i] = newValue.x
            pixels[i + 1] = newValue.y
            pixels[i + 2] = newValue.z
        }
    }
}

struct PixelRect: Codable, Equatable {
    var x: Int
    var y: Int
    var width: Int
    var height: Int

    var maxX: Int { x + width }
    var maxY: Int { y + height }

    func contains(_ other: PixelRect) -> Bool {
        other.x >= x && other.y >= y && other.maxX <= maxX && other.maxY <= maxY
    }

    func intersects(_ other: PixelRect) -> Bool {
        x < other.maxX && other.x < maxX && y < other.maxY && other.y < maxY
    }
}

func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
    if a == b { return x < a ? 0 : 1 }
    let t = min(max((x - a) / (b - a), 0), 1)
    return t * t * (3 - 2 * t)
}

/// Selects the connected area around a tap whose colour stays close to the colour tapped.
/// Used for object selection when the segmentation model is not bundled.
enum RegionGrow {
    static func select(in image: RGBRaster, seed: Point, tolerance: Float = 0.14) -> GrayRaster {
        let w = image.width, h = image.height
        var out = GrayRaster(width: w, height: h)
        let sx = min(max(Int(seed.x * Double(w)), 0), w - 1)
        let sy = min(max(Int(seed.y * Double(h)), 0), h - 1)
        var mean = image[sx, sy]
        var count: Float = 1
        var stack = [(sx, sy)]
        out[sx, sy] = 255
        while let (x, y) = stack.popLast() {
            let here = image[x, y]
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let nx = x + dx, ny = y + dy
                guard nx >= 0, ny >= 0, nx < w, ny < h, out[nx, ny] == 0 else { continue }
                let c = image[nx, ny]
                // Close to the region overall, and no hard edge on the way there.
                guard distance(c, mean) < tolerance, distance(c, here) < tolerance * 0.6 else { continue }
                out[nx, ny] = 255
                if count < 4096 {
                    mean = (mean * count + c) / (count + 1)
                    count += 1
                }
                stack.append((nx, ny))
            }
        }
        return out
    }

    static func distance(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        let d = a - b
        return (d.x * d.x * 0.3 + d.y * d.y * 0.59 + d.z * d.z * 0.11).squareRoot()
    }
}
