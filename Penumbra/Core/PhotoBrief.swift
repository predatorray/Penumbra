import Foundation

/// What is known about a photo before a language model reads the request. A small model is good with words
/// and poor with numbers, so everything is said in words.
struct PhotoBrief: Equatable {
    var measure = PhotoMeasure()
    var isLandscape = true
    /// Places a change can be limited to, beyond the whole photo.
    var areas: [EditArea] = []
    var people = 0
    /// What the system's classifier sees, such as "beach" or "sunset".
    var labels: [String] = []

    var selectable: [EditArea] { [.photo] + areas }

    var summary: String {
        var lines = ["Photo: \(isLandscape ? "wide" : "tall")" + (labels.isEmpty ? "" : ", shows " + labels.prefix(5).joined(separator: ", "))
            + (people == 0 ? "" : people == 1 ? ", one person" : ", \(people) people")]
        let m = measure
        var light = [Self.word(m.brightness, [0.37, 0.47, 0.64, 0.74], ["very dark", "dark", "normal brightness", "bright", "very bright"]),
                     Self.word(m.contrast, [0.145, 0.24], ["low contrast", "normal contrast", "high contrast"])]
        if m.blown > 0.02 { light.append("some pure white areas") }
        if m.crushed > 0.03 { light.append("some pure black areas") }
        lines.append("Light: " + light.joined(separator: ", "))

        var color = [Self.word(m.colorfulness, [0.006, 0.022, 0.055], ["no color", "muted", "normal color", "vivid"])]
        if m.colorfulness >= 0.006 {
            color.append(Self.word(m.warmth, [-0.018, 0.03], ["cool", "neutral", "warm"]))
            if m.pinkness < -0.02 { color.append("green cast") }
            if m.pinkness > 0.02 { color.append("pink cast") }
            let main = m.hues.filter { $0.value > 0.18 }.sorted { $0.value > $1.value }.prefix(3).map { hue in
                ColorName.allCases.first { $0.band == hue.key }!.rawValue
            }
            if !main.isEmpty { color.append("mostly " + main.joined(separator: " and ")) }
        }
        lines.append("Color: " + color.joined(separator: ", "))
        return lines.joined(separator: "\n")
    }

    private static func word(_ value: Double, _ limits: [Double], _ words: [String]) -> String {
        words[limits.filter { value >= $0 }.count]
    }
}
