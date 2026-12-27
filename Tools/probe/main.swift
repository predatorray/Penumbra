import CoreGraphics
import Foundation
import ImageIO
import Vision

@main struct Probe {
    static func main() async throws {
        let folder = URL(fileURLWithPath: "out/img")
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).sorted(by: { $0.path < $1.path }) {
            let source = CGImageSourceCreateWithURL(file as CFURL, nil)!, image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
            let score = try await CalculateImageAestheticsScoresRequest().perform(on: image)
            var line = "SCORE \(file.deletingPathExtension().lastPathComponent) \(score.overallScore) \(score.isUtility)"
            if file.lastPathComponent.contains("base") {
                let found = try await ClassifyImageRequest().perform(on: image).filter { $0.hasMinimumPrecision(0.1, forRecall: 0.8) }
                line += " " + found.prefix(8).map { "\($0.identifier):\(String(format: "%.2f", $0.confidence))" }.joined(separator: ",")
            }
            print(line)
        }
    }
}
