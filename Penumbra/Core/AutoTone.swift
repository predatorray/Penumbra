import Foundation

/// 256-bin histograms of display-referred values, normalised to sum to 1.
struct ImageHistogram: Equatable {
    var red: [Double]
    var green: [Double]
    var blue: [Double]
    var luma: [Double]

    init(red: [Double], green: [Double], blue: [Double], luma: [Double]) {
        func normalised(_ bins: [Double]) -> [Double] {
            let total = bins.reduce(0, +)
            return total > 0 ? bins.map { $0 / total } : bins
        }
        self.red = normalised(red)
        self.green = normalised(green)
        self.blue = normalised(blue)
        self.luma = normalised(luma)
    }

    static func percentile(_ bins: [Double], _ p: Double) -> Double {
        var sum = 0.0
        for (i, value) in bins.enumerated() {
            sum += value
            if sum >= p { return Double(i) / Double(bins.count - 1) }
        }
        return 1
    }

    static func mean(_ bins: [Double]) -> Double {
        bins.enumerated().reduce(0) { $0 + Double($1.offset) * $1.element } / Double(bins.count - 1)
    }

    var clippedShadows: Bool { luma.first ?? 0 > 0.005 }
    var clippedHighlights: Bool { luma.last ?? 0 > 0.005 }
}

/// One-tap correction. Deliberately restrained: it fixes exposure and range and leaves style alone.
enum AutoTone {
    static let params: [Param] = [.exposure, .brilliance, .highlights, .shadows, .contrast, .blackPoint, .whites,
                                  .vibrance, .temperature, .tint]

    static func suggest(_ h: ImageHistogram) -> [Param: Double] {
        let low = ImageHistogram.percentile(h.luma, 0.01), high = ImageHistogram.percentile(h.luma, 0.99)
        let median = ImageHistogram.percentile(h.luma, 0.5)
        var out: [Param: Double] = [:]

        // Low-key and high-key photos are usually meant to be, so only go part of the way.
        let target = 0.46 + (median - 0.46) * 0.45
        let stops = 2.2 * log2(max(target, 0.02) / max(median, 0.02))
        let headroom = high >= 0.995 ? 0.35 : 1.2
        let exposure = min(max(stops, -1.2), headroom)
        out[.exposure] = (exposure * 100).rounded() / 100

        let brightShare = h.luma[230...].reduce(0, +), darkShare = h.luma[..<26].reduce(0, +)
        out[.highlights] = -(min(brightShare * 260, 55)).rounded()
        out[.shadows] = min(darkShare * 160, 45).rounded()
        out[.brilliance] = min(max((0.42 - median) * 60, 0), 20).rounded()
        out[.blackPoint] = min(max((low - 0.02) * 180, 0), 30).rounded()
        out[.whites] = min(max((0.96 - high) * 90, 0), 30).rounded()
        out[.contrast] = min(max((0.75 - (high - low)) * 60, 0), 25).rounded()

        let r = ImageHistogram.mean(h.red), g = ImageHistogram.mean(h.green), b = ImageHistogram.mean(h.blue)
        let spread = max(r, g, b) - min(r, g, b)
        out[.vibrance] = min(max((0.16 - spread) * 110, 4), 16).rounded()
        // Grey-world, applied at a third of full strength so sunsets stay warm.
        let grey = (r + g + b) / 3
        if grey > 0.08 && grey < 0.92 {
            out[.temperature] = min(max((b - r) / grey * 100 / 3, -20), 20).rounded()
            out[.tint] = min(max((g - (r + b) / 2) / grey * 100 / 3, -12), 12).rounded()
        }
        return out.filter { $0.value != 0 }
    }
}
