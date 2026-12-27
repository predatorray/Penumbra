import CoreGraphics
import Foundation
import FoundationModels
import Vision

@main struct Probe {
    static func main() async {
        let model = SystemLanguageModel.default
        print("availability:", model.availability)
        print("contextSize:", model.contextSize)
        if #available(macOS 27, *) { print("variant:", model.variant.displayName, "vision:", model.capabilities.contains(.vision)) }
        do {
            let start = Date()
            let answer = try await LanguageModelSession().respond(to: "Name three warm colors.")
            print("answer:", answer.content, Date().timeIntervalSince(start))
        } catch { print("respond failed:", error) }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: 640, height: 480, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.9, green: 0.5, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 640, height: 300))
        let image = context.makeImage()!
        do {
            let score = try await CalculateImageAestheticsScoresRequest().perform(on: image)
            print("aesthetics:", score.overallScore, score.isUtility)
        } catch { print("aesthetics failed:", error) }
    }
}
