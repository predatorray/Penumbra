import Foundation

/// Light and colour as a few numbers that follow what the eye notices. Used to tell the language model about
/// the photo, and to check afterwards that an edit did what was asked.
struct PhotoMeasure: Equatable {
    /// Average perceived lightness, 0-1.
    var brightness = 0.0
    /// Spread of lightness. About 0.13 is flat and 0.25 is punchy.
    var contrast = 0.0
    /// Orange when positive, blue when negative.
    var warmth = 0.0
    /// Pink when positive, green when negative.
    var pinkness = 0.0
    /// Average distance from grey.
    var colorfulness = 0.0
    /// Shares of the photo that are pure white and pure black.
    var blown = 0.0
    var crushed = 0.0
    /// How much of the photo's colour falls in each band. Adds up to 1 unless there is none.
    var hues: [HueBand: Double] = [:]

    init() {}

    /// - Parameter area: a mask of the same size, to measure only what it selects.
    init(_ raster: RGBRaster, within area: GrayRaster? = nil) {
        precondition(area.map { $0.width == raster.width && $0.height == raster.height } ?? true)
        let count = max(area.map { $0.coverage * Double($0.pixels.count) } ?? Double(raster.width * raster.height), 1e-6)
        var sum = SIMD3<Double>(repeating: 0), squares = 0.0, chroma = 0.0
        var wheel = [Double](repeating: 0, count: 360)
        for y in 0..<raster.height {
            for x in 0..<raster.width {
                let weight = area.map { Double($0[x, y]) / 255 } ?? 1
                if weight == 0 { continue }
                let lab = PerceptualColor.oklab(srgb: SIMD3<Double>(raster[x, y])), c = hypot(lab.y, lab.z)
                sum += lab * weight
                squares += lab.x * lab.x * weight
                chroma += c * weight
                if lab.x > 0.985 { blown += weight / count }
                if lab.x < 0.12 { crushed += weight / count }
                // Near-greys have a hue only on paper.
                if c > 0.02 { wheel[(Int(atan2(lab.z, lab.y) * 180 / .pi) + 360) % 360] += c * weight }
            }
        }
        brightness = sum.x / count
        contrast = max(squares / count - brightness * brightness, 0).squareRoot()
        warmth = (0.34 * sum.y + 0.94 * sum.z) / count
        pinkness = (0.94 * sum.y - 0.34 * sum.z) / count
        colorfulness = chroma / count
        let total = wheel.reduce(0, +)
        for (degree, share) in wheel.enumerated() where share > 0 { hues[HueBand(hue: Double(degree)), default: 0] += share / total }
    }
}

extension HueBand {
    /// The band whose centre is nearest.
    init(hue: Double) {
        self = Self.allCases.min { abs(Self.turn(from: $0.hueAngle, to: hue)) < abs(Self.turn(from: $1.hueAngle, to: hue)) }!
    }

    /// The band to work on when someone names this color. People name colors loosely, and a purple onion is mostly
    /// magenta to the mixer. So a photo with hardly any of the color itself gets the neighbor it has more of.
    func present(in hues: [HueBand: Double]) -> HueBand {
        let all = Self.allCases, own = hues[self, default: 0]
        guard own < 0.02 else { return self }
        let closest = [1, all.count - 1].map { all[(rawValue + $0) % all.count] }.max { hues[$0, default: 0] < hues[$1, default: 0] }!
        return hues[closest, default: 0] > own ? closest : self
    }

    /// Signed degrees the short way round.
    static func turn(from a: Double, to b: Double) -> Double { (b - a).remainder(dividingBy: 360) }
}
