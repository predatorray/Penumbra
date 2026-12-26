import Foundation

/// OKLCh to sRGB, for drawing colour wheels and swatches that match what the shaders do.
enum PerceptualColor {
    static func srgb(lightness l: Double, chroma c: Double, hue: Double) -> SIMD3<Double> {
        let h = hue * .pi / 180, a = cos(h) * c, b = sin(h) * c
        let x = pow(l + 0.3963377774 * a + 0.2158037573 * b, 3)
        let y = pow(l - 0.1055613458 * a - 0.0638541728 * b, 3)
        let z = pow(l - 0.0894841775 * a - 1.2914855480 * b, 3)
        func encode(_ v: Double) -> Double {
            let v = min(max(v, 0), 1)
            return v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055
        }
        return SIMD3(encode(4.0767416621 * x - 3.3077115913 * y + 0.2309699292 * z),
                     encode(-1.2684380046 * x + 2.6097574011 * y - 0.3413193965 * z),
                     encode(-0.0041960863 * x - 0.7034186147 * y + 1.7076147010 * z))
    }
}
