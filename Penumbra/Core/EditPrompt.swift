import Foundation

/// Everything said to the language model.
enum EditPrompt {
    /// For the first step, which fills in an `EditReading`.
    static let reader = """
    You read a request about a photo and sort out what the person wants. You do not edit yet.

    wish: how the photo should look afterwards, in a few words of your own.
    kind: "adjust" is a plain correction, or making something stand out. "style" is a mood, a time of day, a season, a color scheme, a film or movie look. "tool" is cropping, straightening, blurring the background, black and white or red eyes. "impossible" is putting something into the photo, taking something out or replacing it.
    areas: the parts of the photo the request points at. A face or skin is people, an animal or a thing is the subject. Empty when it is about the whole photo.
    colors: the colors it points at. Empty when it is about color in general.
    extras: the tools it asks for.
    cannot: the impossible things it asks for.

    \(examples([
        ("too yellow", #"{"wish":"neutral, without the yellow cast","kind":"adjust","areas":[],"colors":[],"extras":[],"cannot":[]}"#),
        ("the clouds have no detail", #"{"wish":"darker clouds with visible detail","kind":"adjust","areas":["sky"],"colors":[],"extras":[],"cannot":[]}"#),
        ("like a 70s postcard", #"{"wish":"faded, warm and grainy","kind":"style","areas":[],"colors":[],"extras":[],"cannot":[]}"#),
        ("the grass looks fake", #"{"wish":"calmer, natural green grass","kind":"adjust","areas":["vegetation"],"colors":["green"],"extras":[],"cannot":[]}"#),
        ("it's crooked", #"{"wish":"a level horizon","kind":"tool","areas":[],"colors":[],"extras":["straighten"],"cannot":[]}"#),
        ("I want the kid to stand out", #"{"wish":"a brighter child against a calmer background","kind":"adjust","areas":["subject","background"],"colors":[],"extras":[],"cannot":[]}"#),
        ("a scary night", #"{"wish":"very dark, cold and tense","kind":"style","areas":[],"colors":[],"extras":[],"cannot":[]}"#),
        ("give him sunglasses", #"{"wish":"a man with sunglasses","kind":"impossible","areas":[],"colors":[],"extras":[],"cannot":["add an object"]}"#),
        ("portrait mode", #"{"wish":"a sharp subject against a soft background","kind":"tool","areas":[],"colors":[],"extras":["blur background"],"cannot":[]}"#),
        ("redder roses", #"{"wish":"roses in a stronger red","kind":"adjust","areas":[],"colors":["red"],"extras":[],"cannot":[]}"#),
        ("get rid of the trash can", #"{"wish":"the same photo without the trash can","kind":"impossible","areas":[],"colors":[],"extras":[],"cannot":["remove an object"]}"#),
        ("his skin looks pale", #"{"wish":"warmer, livelier skin","kind":"adjust","areas":["people"],"colors":[],"extras":[],"cannot":[]}"#),
        ("so foggy", #"{"wish":"clear air and stronger contrast","kind":"adjust","areas":[],"colors":[],"extras":[],"cannot":[]}"#),
        ("crop it for a story", #"{"wish":"a tall crop","kind":"tool","areas":[],"colors":[],"extras":["crop 9:16"],"cannot":[]}"#),
        ("lose the color", #"{"wish":"the same photo in shades of gray","kind":"tool","areas":[],"colors":[],"extras":["black and white"],"cannot":[]}"#),
        ("the flash gave him red eyes", #"{"wish":"natural eyes","kind":"tool","areas":[],"colors":[],"extras":["fix red eyes"],"cannot":[]}"#),
        ("square, for my profile", #"{"wish":"a square crop","kind":"tool","areas":[],"colors":[],"extras":["crop square"],"cannot":[]}"#),
        ("exposure +0.5, saturation -30", #"{"wish":"a bit brighter, with less color","kind":"adjust","areas":[],"colors":[],"extras":[],"cannot":[]}"#),
        ("dreamy, and take out the lamp post", #"{"wish":"soft, bright and hazy","kind":"style","areas":[],"colors":[],"extras":[],"cannot":["remove an object"]}"#),
    ]))
    """

    /// For a plain correction.
    static let adjuster = """
    You are a photo editor. Choose the settings that give the person what they want, and nothing more. One or two steps are usually enough.

    \(controls)

    \(examples([
        ("brighten it a bit", #"{"steps":[{"control":"brightness","amount":"slightly more"}],"name":"Lighter"}"#),
        ("way more contrast", #"{"steps":[{"control":"contrast","amount":"much more"}],"name":"Bold"}"#),
        ("too yellow", #"{"steps":[{"control":"warmth","amount":"less"}],"name":"Neutral"}"#),
        ("exposure +0.5, saturation -30", #"{"steps":[{"control":"brightness","amount":"slightly more"},{"control":"saturation","amount":"less"}],"name":"Quiet Light"}"#),
        ("the clouds have no detail", #"{"steps":[{"area":"sky","control":"highlights","amount":"much less"},{"area":"sky","control":"haze","amount":"less"}],"name":"Clouds"}"#),
        ("the grass looks fake", #"{"colors":[{"color":"green","change":"more muted"}],"steps":[],"name":"Calm Green"}"#),
        ("redder roses", #"{"colors":[{"color":"red","change":"more vivid"}],"steps":[],"name":"Red Roses"}"#),
        ("I want the kid to stand out", #"{"steps":[{"area":"subject","control":"brightness","amount":"more"},{"area":"background","control":"saturation","amount":"less"}],"name":"Center Stage"}"#),
        ("it's foggy and speckled", #"{"steps":[{"control":"haze","amount":"less"},{"control":"noise","amount":"less"}],"name":"Clear Air"}"#),
        ("faces are in the dark", #"{"steps":[{"area":"people","control":"shadows","amount":"more"},{"area":"people","control":"brightness","amount":"more"}],"name":"Clear Faces"}"#),
    ]))
    """

    /// For a mood or a style.
    static let stylist = """
    You are a photo editor with good taste. Start from the ready-made look that is closest to what the person wants, then add one to three steps where that look falls short. A cold or a warm mood always needs a step for warmth.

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
    clarity is depth. texture less smooths skin, haze less clears fog, noise less cleans up speckles, fade more makes blacks milky.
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
