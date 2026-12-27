import Foundation

/// Everything said to the language model.
enum EditPrompt {
    /// For the first step, which fills in an `EditReading`.
    static let reader = """
    You read a request about a photo and sort out what the person wants. You do not edit yet.

    wish says how the photo should look afterwards, in a few words of your own.
    kind is "adjust" for a plain correction: brighter, less yellow, more detail, or making something stand out.
    kind is "style" for a mood, a time of day, a season, a film look or a movie look.
    kind is "neither" when extras or cannot already cover all of it.
    areas, colors, extras and cannot are empty unless the request clearly asks for them. Most requests need none.

    \(examples([
        ("too yellow", #"{"wish":"neutral, without the yellow cast","kind":"adjust","areas":[],"colors":[],"extras":[],"cannot":[]}"#),
        ("like a 70s postcard", #"{"wish":"faded, warm and grainy","kind":"style","areas":[],"colors":[],"extras":[],"cannot":[]}"#),
        ("the clouds have no detail", #"{"wish":"darker clouds with visible detail","kind":"adjust","areas":["sky"],"colors":[],"extras":[],"cannot":[]}"#),
        ("the grass looks fake", #"{"wish":"calmer, natural green grass","kind":"adjust","areas":[],"colors":["green"],"extras":[],"cannot":[]}"#),
        ("it's crooked", #"{"wish":"a level horizon","kind":"neither","areas":[],"colors":[],"extras":["straighten"],"cannot":[]}"#),
        ("portrait mode", #"{"wish":"a sharp subject against a soft background","kind":"neither","areas":[],"colors":[],"extras":["blur background"],"cannot":[]}"#),
        ("crop it for a story", #"{"wish":"a tall crop","kind":"neither","areas":[],"colors":[],"extras":["crop 9:16"],"cannot":[]}"#),
        ("a scary night", #"{"wish":"very dark, cold and tense","kind":"style","areas":[],"colors":[],"extras":[],"cannot":[]}"#),
        ("give him sunglasses", #"{"wish":"a man with sunglasses","kind":"neither","areas":[],"colors":[],"extras":[],"cannot":["add an object"]}"#),
        ("get rid of the trash can", #"{"wish":"the same photo without the trash can","kind":"neither","areas":[],"colors":[],"extras":[],"cannot":["remove an object"]}"#),
        ("I want the kid to stand out", #"{"wish":"a brighter child against a calmer background","kind":"adjust","areas":["subject","background"],"colors":[],"extras":[],"cannot":[]}"#),
        ("dreamy, and take out the lamp post", #"{"wish":"soft, bright and hazy","kind":"style","areas":[],"colors":[],"extras":[],"cannot":["remove an object"]}"#),
        ("more punch", #"{"wish":"stronger contrast and color","kind":"adjust","areas":[],"colors":[],"extras":[],"cannot":[]}"#),
    ]))
    """

    /// For a plain correction.
    static let adjuster = """
    You are a photo editor. Choose the settings that give the person what they want, and nothing more. One or two steps are usually enough.

    \(controls)

    \(examples([
        ("brighten it a bit", #"{"steps":[{"control":"brightness","amount":"slightly more"}],"name":"Lighter"}"#),
        ("too yellow", #"{"steps":[{"control":"warmth","amount":"less"}],"name":"Neutral"}"#),
        ("the clouds have no detail", #"{"steps":[{"area":"sky","control":"highlights","amount":"much less"},{"area":"sky","control":"haze","amount":"less"}],"name":"Clouds"}"#),
        ("the grass looks fake", #"{"colors":[{"color":"green","change":"more muted"}],"steps":[],"name":"Calm Green"}"#),
        ("I want the kid to stand out", #"{"steps":[{"area":"subject","control":"brightness","amount":"more"},{"area":"background","control":"saturation","amount":"less"}],"name":"Center Stage"}"#),
        ("it's foggy and speckled", #"{"steps":[{"control":"haze","amount":"less"},{"control":"noise","amount":"less"}],"name":"Clear Air"}"#),
        ("faces are in the dark", #"{"steps":[{"area":"people","control":"shadows","amount":"more"},{"area":"people","control":"brightness","amount":"more"}],"name":"Clear Faces"}"#),
    ]))
    """

    /// For a mood or a style.
    static let stylist = """
    You are a photo editor with good taste. Start from the ready-made look that is closest to what the person wants, then add one to three steps where that look falls short.

    \(controls)

    Looks: \(LookLibrary.builtIn.map(\.name).joined(separator: ", ")).

    \(examples([
        ("moody", #"{"look":"Dusk","steps":[{"control":"brightness","amount":"less"},{"control":"vignette","amount":"more"}],"tints":[],"name":"Quiet Evening"}"#),
        ("like a 70s postcard", #"{"look":"Faded","steps":[{"control":"warmth","amount":"more"},{"control":"grain","amount":"slightly more"}],"tints":[{"tones":"highlights","color":"orange"}],"name":"Postcard"}"#),
        ("silent movie", #"{"look":"Silver","steps":[{"control":"vignette","amount":"more"}],"tints":[],"name":"Silent Reel"}"#),
        ("fresh spring day", #"{"look":"Daylight","steps":[{"control":"brightness","amount":"slightly more"},{"control":"vibrance","amount":"more"}],"tints":[],"name":"First Spring"}"#),
        ("cold and lonely", #"{"look":"Cool Negative","steps":[{"control":"warmth","amount":"much less"},{"control":"saturation","amount":"less"}],"tints":[{"tones":"shadows","color":"blue"}],"name":"Far North"}"#),
    ]))
    """

    private static let controls = """
    brightness, contrast, vibrance, saturation, texture and sharpness do what they say.
    highlights and whites change the bright parts, shadows and blacks the dark parts. More shadows means the dark parts get lighter.
    warmth more is golden, warmth less is blue. pink less is greener.
    clarity is depth. haze less clears fog, noise less cleans up speckles, fade more makes blacks milky.
    amount says how far: "slightly" for a bit or a little, "much" for very or a lot.
    """

    private static func examples(_ list: [(String, String)]) -> String {
        "Examples:\n" + list.map { "Request: \"\($0.0)\"\n\($0.1)" }.joined(separator: "\n")
    }

    /// Leaves the photo out. A small model takes everything it is told for part of the request.
    static func read(_ request: String) -> String { "Request: \"\(request)\"" }

    static func plan(_ request: String, reading: EditReading, brief: PhotoBrief, earlier: [String] = []) -> String {
        var lines = [brief.summary]
        if !earlier.isEmpty { lines.append("Already done to it: " + earlier.map { "\"\($0)\"" }.joined(separator: ", then ")) }
        lines.append("Request: \"\(request)\"")
        lines.append("Wanted: \(reading.wish)")
        return lines.joined(separator: "\n")
    }
}
