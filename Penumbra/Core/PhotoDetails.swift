import Foundation

/// A place on the map, in degrees. South and west are negative.
struct GeoPoint: Codable, Hashable {
    var latitude: Double
    var longitude: Double

    /// Nil when there is no such place.
    init?(latitude: Double, longitude: Double) {
        guard abs(latitude) <= 90, abs(longitude) <= 180 else { return nil }
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Reads "48.8584, 2.2945", with or without degree signs and compass letters. Nil for anything else.
    init?(_ text: String) {
        var parts = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.count == 1 { parts = parts[0].split(whereSeparator: \.isWhitespace).map(String.init) }
        guard parts.count == 2 else { return nil }
        func degrees(_ part: String, _ positive: Character, _ negative: Character) -> Double? {
            var digits = part.uppercased().filter { $0 != "°" && !$0.isWhitespace }
            var sign = 1.0
            if let letter = digits.last, letter == positive || letter == negative {
                digits.removeLast()
                // "-33 S" says south twice, and can't be trusted.
                guard !digits.hasPrefix("-") else { return nil }
                if letter == negative { sign = -1 }
            }
            return Double(digits).map { $0 * sign }
        }
        guard let latitude = degrees(parts[0], "N", "S"), let longitude = degrees(parts[1], "E", "W") else { return nil }
        self.init(latitude: latitude, longitude: longitude)
    }

    /// "48.85840° N, 2.29450° E", which is precise to about a metre.
    var text: String {
        String(format: "%.5f° %@, %.5f° %@", abs(latitude), latitude < 0 ? "S" : "N", abs(longitude), longitude < 0 ? "W" : "E")
    }
}

/// The date as EXIF has it: what the camera's clock showed, with no time zone. Kept as that same clock
/// reading in UTC, so it never shifts with the device's own zone.
enum CameraClock {
    static let zone = TimeZone(secondsFromGMT: 0)!

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }()

    /// Reads "2024:05:01 18:30:00". Cameras whose clock was never set write zeros, which give nil.
    static func date(_ text: String) -> Date? {
        let n = text.split(whereSeparator: { $0 == ":" || $0 == " " }).map { Int($0) ?? -1 }
        guard n.count == 6, (1...9999).contains(n[0]) else { return nil }
        let parts = DateComponents(year: n[0], month: n[1], day: n[2], hour: n[3], minute: n[4], second: n[5])
        // The calendar turns the 31st of April into the 1st of May. A made-up date is no date.
        guard let date = calendar.date(from: parts), self.text(date) == text else { return nil }
        return date
    }

    static func text(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "%04d:%02d:%02d %02d:%02d:%02d", c.year!, c.month!, c.day!, c.hour!, c.minute!, c.second!)
    }

    /// What a clock on the wall says right now.
    static func now(_ date: Date = Date(), in zone: TimeZone = .current) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: date))).rounded(.down))
    }
}

/// Something a photo's file says about how it was taken, and that can be corrected.
enum DetailField: String, Codable, CaseIterable, Identifiable {
    case taken, make, model, lens, aperture, shutter, iso, focalLength, focalLength35, caption, artist, copyright, place

    var id: String { rawValue }

    static let camera: [DetailField] = [.make, .model, .lens]
    static let exposure: [DetailField] = [.aperture, .shutter, .iso, .focalLength, .focalLength35]
    static let credits: [DetailField] = [.caption, .artist, .copyright]
    /// Edited as text. The date and the place have controls of their own.
    static let typed = camera + exposure + credits

    var title: String {
        switch self {
        case .taken: return "Date Taken"
        case .shutter: return "Shutter speed"
        case .iso: return "ISO"
        case .focalLength: return "Focal length"
        case .focalLength35: return "35 mm equivalent"
        case .place: return "Location"
        default: return rawValue.capitalized
        }
    }

    var unit: String? {
        switch self {
        case .shutter: return "s"
        case .focalLength, .focalLength35: return "mm"
        default: return nil
        }
    }

    /// What EXIF can hold for the ones that are numbers.
    var range: ClosedRange<Double>? {
        switch self {
        case .aperture: return 0.1...1000
        case .shutter: return 0.000_01...100_000
        case .iso: return 1...65_535
        case .focalLength: return 0.1...100_000
        case .focalLength35: return 1...65_535
        default: return nil
        }
    }

    private var isWhole: Bool { self == .iso || self == .focalLength35 }

    /// How a value reads in a text field: "1.8", "1/250", "Canon". Without the unit.
    func text(_ value: DetailValue?) -> String {
        switch value {
        case .text(let text): return text
        case .number(let number):
            if self == .shutter, number <= 0.5 {
                let fraction = (1 / number).rounded()
                // Files hold 0.0166667 for 1/60. Something that is no simple fraction stays a decimal.
                if abs(1 / number - fraction) < fraction * 0.02 { return "1/\(Int(fraction))" }
            }
            let short = (number * 1000).rounded() / 1000
            return short == short.rounded() ? String(Int(short)) : String(short)
        case .date(let date): return CameraClock.text(date)
        case .place(let place): return place.text
        case nil: return ""
        }
    }

    /// Reads what was typed. Nil when it makes no sense for this field.
    func value(_ text: String) -> DetailValue? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        guard let range else { return .text(text) }
        // Many keyboards have a comma where others have the point.
        let parts = text.replacingOccurrences(of: ",", with: ".").split(separator: "/", omittingEmptySubsequences: false)
            .map { Double($0.trimmingCharacters(in: .whitespaces)) }
        let number: Double
        if parts.count == 1, let whole = parts[0] {
            number = whole
        } else if self == .shutter, parts.count == 2, let top = parts[0], let bottom = parts[1], bottom != 0 {
            number = top / bottom
        } else {
            return nil
        }
        guard range.contains(number), !isWhole || number == number.rounded() else { return nil }
        return .number(number)
    }
}

enum DetailValue: Codable, Equatable {
    case text(String)
    case number(Double)
    /// See `CameraClock`.
    case date(Date)
    case place(GeoPoint)
}

/// What is known about how a photo was taken.
struct PhotoDetails: Equatable {
    private var values: [DetailField: DetailValue] = [:]

    init(_ values: [DetailField: DetailValue] = [:]) { self.values = values }

    subscript(field: DetailField) -> DetailValue? {
        get { values[field] }
        set { values[field] = newValue }
    }

    func text(_ field: DetailField) -> String { field.text(self[field]) }

    var taken: Date? { if case .date(let date) = self[.taken] { return date } else { return nil } }
    var place: GeoPoint? { if case .place(let place) = self[.place] { return place } else { return nil } }

    /// "ƒ/1.8  1/250  ISO 100  26 mm", from whatever is known.
    var summary: String {
        var parts: [String] = []
        if self[.aperture] != nil { parts.append("ƒ/\(text(.aperture))") }
        if self[.shutter] != nil {
            let shutter = text(.shutter)
            parts.append(shutter.contains("/") ? shutter : "\(shutter)s")
        }
        if self[.iso] != nil { parts.append("ISO \(text(.iso))") }
        if self[.focalLength35] != nil { parts.append("\(text(.focalLength35)) mm") }
        return parts.joined(separator: "  ")
    }
}

/// One correction, or taking one back.
enum DetailChange: Codable, Equatable {
    case set(DetailField, DetailValue)
    /// Leaves out something the file has.
    case remove(DetailField)
    /// Goes back to what the file says.
    case restore(DetailField)
}

/// Corrections to a photo's details. Only what differs from the file is kept, so everything else is
/// exported exactly as the camera wrote it.
struct DetailsEdit: Codable, Equatable {
    /// Nil inside means the file has a value and it should go.
    private var changes: [String: DetailValue?] = [:]

    var isEmpty: Bool { changes.isEmpty }
    var fields: Set<DetailField> { Set(changes.keys.compactMap(DetailField.init(rawValue:))) }

    func value(_ field: DetailField, in original: PhotoDetails) -> DetailValue? {
        changes[field.rawValue] ?? original[field]
    }

    mutating func set(_ field: DetailField, to value: DetailValue?, original: PhotoDetails) {
        if value == original[field] {
            changes.removeValue(forKey: field.rawValue)
        } else {
            changes.updateValue(value, forKey: field.rawValue)
        }
    }

    /// What was corrected or taken back since `old`.
    func changes(since old: DetailsEdit) -> [DetailChange] {
        DetailField.allCases.compactMap { field in
            let new = changes[field.rawValue]
            guard new != old.changes[field.rawValue] else { return nil }
            guard let new else { return .restore(field) }
            return new.map { .set(field, $0) } ?? .remove(field)
        }
    }

    mutating func apply(_ change: DetailChange) {
        switch change {
        case .set(let field, let value): changes.updateValue(value, forKey: field.rawValue)
        case .remove(let field): changes.updateValue(nil, forKey: field.rawValue)
        case .restore(let field): changes.removeValue(forKey: field.rawValue)
        }
    }

    func applied(to original: PhotoDetails) -> PhotoDetails {
        PhotoDetails(DetailField.allCases.reduce(into: [:]) { $0[$1] = value($1, in: original) })
    }
}

/// The details while they are being typed. Text may be half finished here; it only counts once `edit` is taken.
struct DetailsDraft: Equatable {
    let original: PhotoDetails
    private let start: DetailsEdit
    private let startTexts: [DetailField: String]
    private var texts: [DetailField: String]
    var taken: Date?
    var place: GeoPoint?

    init(original: PhotoDetails, edit: DetailsEdit) {
        let details = edit.applied(to: original)
        self.original = original
        start = edit
        startTexts = Dictionary(uniqueKeysWithValues: DetailField.typed.map { ($0, details.text($0)) })
        texts = startTexts
        taken = details.taken
        place = details.place
    }

    subscript(field: DetailField) -> String {
        get { texts[field] ?? "" }
        set { texts[field] = newValue }
    }

    func isValid(_ field: DetailField) -> Bool {
        self[field] == startTexts[field] || isBlank(field) || field.value(self[field]) != nil
    }

    var isValid: Bool { DetailField.typed.allSatisfy(isValid) }

    private func isBlank(_ field: DetailField) -> Bool { self[field].allSatisfy(\.isWhitespace) }

    /// Fields that make no sense are left as they were.
    var edit: DetailsEdit {
        var edit = start
        for field in DetailField.typed where self[field] != startTexts[field] && isValid(field) {
            // The text shows fewer digits than the file has, so the original text means the original value.
            let isOriginal = self[field] == original.text(field)
            edit.set(field, to: isOriginal ? original[field] : field.value(self[field]), original: original)
        }
        edit.set(.taken, to: taken.map(DetailValue.date), original: original)
        edit.set(.place, to: place.map(DetailValue.place), original: original)
        return edit
    }

    /// Back to what the file says.
    mutating func reset() {
        for field in DetailField.typed { self[field] = original.text(field) }
        taken = original.taken
        place = original.place
    }
}
