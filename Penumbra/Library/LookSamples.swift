import CoreImage
import Observation
import UIKit

/// Pictures of looks for the Home tab. They all show one drawn scene, so they can be compared, and
/// go through the same pipeline as a photo, so they show what the look really does.
@MainActor @Observable
final class LookSamples {
    private(set) var images: [String: CGImage] = [:]

    func load(_ looks: [Look]) async {
        let missing = looks.filter { images[$0.id] == nil }
        guard !missing.isEmpty else { return }
        let painter = Painter()
        for look in missing {
            let image = await painter.paint(look.adjustments)
            if Task.isCancelled { return }
            images[look.id] = image
        }
    }

    private actor Painter {
        private let io = PixelIO(context: PhotoRenderer.makeContext())
        private lazy var scene = SampleScene.draw().cgImage.map { CIImage(cgImage: $0) }

        func paint(_ adjustments: Adjustments) -> CGImage? {
            scene.flatMap { io.preview(adjustments, on: $0) }
        }
    }
}

/// Hills at the end of the day: sky, greenery, one strong red, and both deep shadow and bright light,
/// so every look has something to work on.
enum SampleScene {
    static func draw(_ size: CGSize = CGSize(width: 420, height: 560)) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { Painter(context: $0.cgContext, w: size.width, h: size.height).draw() }
    }

    /// Positions are fractions of the picture, measured from the top left.
    private struct Painter {
        typealias RGB = (r: CGFloat, g: CGFloat, b: CGFloat)
        let context: CGContext
        let w: CGFloat
        let h: CGFloat

        func draw() {
            fill(CGPath(rect: CGRect(x: 0, y: 0, width: w, height: h), transform: nil), from: 0, to: 0.62,
                 [(0, (0.17, 0.30, 0.50)), (0.45, (0.48, 0.56, 0.66)), (0.8, (0.95, 0.74, 0.55)), (1, (0.99, 0.84, 0.64))])
            sun()
            // Farthest and palest first.
            hill(at: 0.50, height: 0.05, waves: 0.9, phase: 0.4, to: 0.66, (0.60, 0.60, 0.68), (0.78, 0.68, 0.62))
            hill(at: 0.56, height: 0.055, waves: 0.7, phase: 2.6, to: 0.72, (0.38, 0.44, 0.52), (0.60, 0.56, 0.52))
            hill(at: 0.64, height: 0.05, waves: 0.8, phase: 4.4, to: 0.86, (0.42, 0.50, 0.26), (0.20, 0.30, 0.16))
            hill(at: 0.74, height: 0.06, waves: 0.6, phase: 1.2, to: 1, (0.24, 0.36, 0.16), (0.07, 0.13, 0.08))
            path()
            barn()
        }

        private func sun() {
            let center = point(0.66, 0.4)
            let halo = [CGColor(srgbRed: 1, green: 0.93, blue: 0.77, alpha: 0.75), CGColor(srgbRed: 1, green: 0.84, blue: 0.59, alpha: 0.3),
                        CGColor(srgbRed: 1, green: 0.84, blue: 0.59, alpha: 0)]
            if let gradient = CGGradient(colorsSpace: ColorSpaces.sRGB, colors: halo as CFArray, locations: [0, 0.25, 1]) {
                context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: w * 0.5, options: [])
            }
            let radius = w * 0.075
            context.setFillColor(color((1, 0.97, 0.88)))
            context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }

        private func hill(at base: CGFloat, height: CGFloat, waves: CGFloat, phase: CGFloat, to end: CGFloat, _ top: RGB, _ bottom: RGB) {
            let outline = CGMutablePath()
            outline.move(to: point(0, 1))
            for step in 0...160 {
                let x = CGFloat(step) / 160, angle = x * .pi * 2 * waves
                let rise = sin(angle + phase) * 0.6 + sin(angle * 2.7 + phase * 2) * 0.25 + sin(angle * 6.1 + phase) * 0.08
                outline.addLine(to: point(x, base - height * rise))
            }
            outline.addLine(to: point(1, 1))
            outline.closeSubpath()
            fill(outline, from: base - height, to: end, [(0, top), (1, bottom)])
        }

        private func path() {
            let lane = CGMutablePath()
            lane.move(to: point(0.40, 1))
            lane.addCurve(to: point(0.47, 0.755), control1: point(0.62, 0.9), control2: point(0.30, 0.84))
            lane.addLine(to: point(0.49, 0.755))
            lane.addCurve(to: point(0.62, 1), control1: point(0.38, 0.84), control2: point(0.80, 0.9))
            lane.closeSubpath()
            fill(lane, from: 0.75, to: 1, [(0, (0.90, 0.72, 0.50)), (1, (0.62, 0.44, 0.30))])
        }

        private func barn() {
            context.setFillColor(color((0.70, 0.22, 0.15)))
            context.fill(CGRect(origin: point(0.19, 0.655), size: CGSize(width: w * 0.10, height: h * 0.05)))
            context.setFillColor(color((0.94, 0.90, 0.84)))
            context.addLines(between: [point(0.175, 0.657), point(0.24, 0.62), point(0.305, 0.657)])
            context.closePath()
            context.fillPath()
        }

        private func fill(_ shape: CGPath, from top: CGFloat, to bottom: CGFloat, _ stops: [(at: CGFloat, color: RGB)]) {
            guard let gradient = CGGradient(colorsSpace: ColorSpaces.sRGB, colors: stops.map { color($0.color) } as CFArray,
                                            locations: stops.map(\.at)) else { return }
            context.saveGState()
            context.addPath(shape)
            context.clip()
            context.drawLinearGradient(gradient, start: point(0, top), end: point(0, bottom),
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            context.restoreGState()
        }

        private func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * w, y: y * h) }
        private func color(_ c: RGB) -> CGColor { CGColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1) }
    }
}
