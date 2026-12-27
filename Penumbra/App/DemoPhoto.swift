#if DEBUG
import UIKit

/// A drawn landscape, so the simulator and the tests have a photo to work on. Launch with `-demo`.
enum DemoPhoto {
    @MainActor
    static func addIfAsked(to store: ProjectStore) {
        guard ProcessInfo.processInfo.arguments.contains("-demo") else { return }
        PlanningModels.stand = DemoModel()
        guard store.projects.isEmpty, let url = try? write() else { return }
        // With a look on it, so it shows up among the edited photos.
        _ = try? store.add(url, name: "Demo") { project in
            project.recipe.look = LookLibrary.starters.first.map { AppliedLook(id: $0.id, adjustments: $0.adjustments) }
        }
        try? FileManager.default.removeItem(at: url)
    }

    static func write(width: Int = 2400, height: Int = 1600) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        try draw(CGSize(width: width, height: height)).pngData()?.write(to: url)
        return url
    }

    private static func draw(_ size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext, w = size.width, h = size.height
            func gradient(_ top: UIColor, _ bottom: UIColor, from y0: CGFloat, to y1: CGFloat) {
                let ramp = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [top.cgColor, bottom.cgColor] as CFArray, locations: [0, 1])!
                context.drawLinearGradient(ramp, start: CGPoint(x: 0, y: y0), end: CGPoint(x: 0, y: y1), options: [])
            }
            gradient(UIColor(red: 0.24, green: 0.42, blue: 0.68, alpha: 1), UIColor(red: 0.98, green: 0.78, blue: 0.6, alpha: 1), from: 0, to: h * 0.62)
            UIColor(red: 1, green: 0.95, blue: 0.82, alpha: 1).setFill()
            context.fillEllipse(in: CGRect(x: w * 0.68, y: h * 0.36, width: h * 0.09, height: h * 0.09))
            // Ridges, farthest and palest first.
            for ridge in 0..<3 {
                let depth = CGFloat(ridge), base = h * (0.5 + depth * 0.05)
                UIColor(red: 0.5 - depth * 0.16, green: 0.52 - depth * 0.14, blue: 0.62 - depth * 0.17, alpha: 1).setFill()
                context.beginPath()
                context.move(to: CGPoint(x: 0, y: h * 0.66))
                for x in stride(from: CGFloat(0), through: w, by: 8) {
                    let t = x / w * .pi * 2
                    let peak = sin(t * (1.3 + depth) + depth * 2) * 0.05 + sin(t * (4.1 + depth) + depth) * 0.018 + sin(t * 13) * 0.006
                    context.addLine(to: CGPoint(x: x, y: base - h * peak))
                }
                context.addLine(to: CGPoint(x: w, y: h * 0.66))
                context.closePath()
                context.fillPath()
            }
            context.saveGState()
            context.clip(to: CGRect(x: 0, y: h * 0.64, width: w, height: h * 0.36))
            gradient(UIColor(red: 0.72, green: 0.62, blue: 0.58, alpha: 1), UIColor(red: 0.1, green: 0.18, blue: 0.27, alpha: 1), from: h * 0.64, to: h)
            context.restoreGState()
            // A small boat, for something to erase.
            UIColor(red: 0.55, green: 0.13, blue: 0.1, alpha: 1).setFill()
            context.fillEllipse(in: CGRect(x: w * 0.3, y: h * 0.77, width: w * 0.07, height: h * 0.025))
            UIColor(white: 0.93, alpha: 1).setFill()
            context.fill(CGRect(x: w * 0.332, y: h * 0.7, width: w * 0.014, height: h * 0.075))
        }
    }
}

/// Answers every request the same way. Simulators have no language model of their own.
struct DemoModel: PlanningModel {
    func fill(_ form: PlanSchema, as role: PlanningRole, prompt: String) async throws -> Data {
        Data((role == .reader ? #"{"wish":"dark and quiet","kind":"style","areas":[],"colors":[],"extras":[],"cannot":[]}"# : """
        {"look":"Dusk","steps":[{"control":"brightness","amount":"less"},{"control":"vignette","amount":"more"}],"tints":[],"name":"Quiet Evening"}
        """).utf8)
    }
}
#endif
