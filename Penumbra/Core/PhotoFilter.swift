import Foundation

/// What the Device and Studio tabs narrow their photos by: one kind, a time span and a shape. Both
/// use the same type, so a filter means the same thing in either place.
struct PhotoFilter: Hashable {
    enum Kind: String, CaseIterable, Identifiable {
        case favorites, raw
        case portraits, live, selfies, panoramas, screenshots, inStudio
        case looks, mono, retouched, masked, unedited

        var id: String { rawValue }

        static let device: [Kind] = [.favorites, .raw, .portraits, .live, .selfies, .panoramas, .screenshots, .inStudio]
        static let studio: [Kind] = [.favorites, .raw, .looks, .mono, .retouched, .masked, .unedited]

        var title: String {
            switch self {
            case .raw: return "RAW"
            case .live: return "Live"
            case .inStudio: return "In Studio"
            case .mono: return "Black & White"
            case .unedited: return "Not Edited"
            default: return rawValue.capitalized
            }
        }
    }

    enum Period: String, CaseIterable {
        case anytime, week, month, year

        var title: String {
            switch self {
            case .anytime: return "Any Time"
            case .week: return "Past 7 Days"
            case .month: return "Past Month"
            case .year: return "Past Year"
            }
        }

        /// The earliest date let through, or nil for no limit.
        func start(now: Date, calendar: Calendar = .current) -> Date? {
            switch self {
            case .anytime: return nil
            case .week: return calendar.date(byAdding: .day, value: -7, to: now)
            case .month: return calendar.date(byAdding: .month, value: -1, to: now)
            case .year: return calendar.date(byAdding: .year, value: -1, to: now)
            }
        }
    }

    enum Shape: String, CaseIterable {
        case any, wide, tall, square

        var title: String { self == .any ? "Any Shape" : rawValue.capitalized }

        func contains(_ size: Point) -> Bool {
            guard self != .any else { return true }
            guard size.x > 0, size.y > 0 else { return false }
            // A few pixels off a true square still looks like one.
            let ratio = size.x / size.y
            if max(ratio, 1 / ratio) < 1.03 { return self == .square }
            return self == (ratio > 1 ? .wide : .tall)
        }
    }

    enum Order: String, CaseIterable {
        case newest, oldest
        var title: String { "\(rawValue.capitalized) First" }
    }

    var kind: Kind?
    var period = Period.anytime
    var shape = Shape.any
    var order = Order.newest

    /// Whether anything is being left out. Order alone hides nothing.
    var isNarrowed: Bool { kind != nil || period != .anytime || shape != .any }
    /// Whether the choices behind the menu differ from their defaults.
    var hasOptions: Bool { period != .anytime || shape != .any || order != .newest }
}

/// What a project's original file says about itself. Read from the file, never saved.
struct PhotoFacts: Equatable {
    /// Upright size in pixels, before any crop.
    var size: Point
    var isRAW: Bool
}

extension PhotoFilter {
    /// The Studio holds edited photos. Ones that were added and never touched only show when asked for,
    /// so they stay findable without mixing in.
    func matches(_ project: Project, facts: PhotoFacts?, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard project.isEdited == (kind != .unedited) else { return false }
        if let start = period.start(now: now, calendar: calendar), project.modified < start { return false }
        if shape != .any {
            guard let facts, shape.contains(project.recipe.geometry.outputSize(source: facts.size)) else { return false }
        }
        let recipe = project.recipe
        switch kind {
        case nil, .unedited: return true
        case .favorites: return project.isFavorite
        case .raw: return facts?.isRAW == true
        case .looks: return recipe.look != nil
        case .mono: return recipe.effectiveGlobal.isMonochrome
        case .retouched: return !recipe.heals.isEmpty || recipe.fixesRedEye
        case .masked: return !recipe.masks.isEmpty
        // Only the photo library knows these.
        case .portraits, .live, .selfies, .panoramas, .screenshots, .inStudio: return false
        }
    }

    func apply(to projects: [Project], facts: [UUID: PhotoFacts], now: Date = Date(), calendar: Calendar = .current) -> [Project] {
        projects.filter { matches($0, facts: facts[$0.id], now: now, calendar: calendar) }
            .sorted { order == .newest ? $0.modified > $1.modified : $0.modified < $1.modified }
    }
}
