import Foundation

struct LensBlur: Codable, Equatable {
    var isEnabled = false
    /// 0-100.
    var amount = 50.0
    /// Depth that stays sharp, 0 far to 1 near.
    var focus = 0.8
    /// How deep the sharp zone is, 0-1.
    var range = 0.2
}

struct TextItem: Codable, Equatable, Identifiable {
    var id = UUID()
    var text: String
    /// Centre, 0-1 across the cropped photo.
    var position = Point(0.5, 0.5)
    /// Cap height as a fraction of the photo's long side.
    var size = 0.06
    var isSerif = false
    var isBold = true
    /// sRGB, 0-1.
    var color = SIMD3<Double>(1, 1, 1)
}

/// Text and pencil marks, drawn on top of the finished photo.
struct Markup: Codable, Equatable {
    var texts: [TextItem] = []
    /// PencilKit's own data format, plus the canvas width it was drawn at.
    var drawing: Data?
    var drawingWidth = 0.0
    var isEmpty: Bool { texts.isEmpty && drawing == nil }
}

struct AppliedLook: Codable, Equatable {
    var id: String
    /// 0-1.
    var amount = 1.0
    var adjustments: Adjustments
    /// Set when the look was made from a written request.
    var request: LookRequest?
}

/// Where a look made from words came from, and what else in the edit belongs to it.
struct LookRequest: Codable, Equatable {
    static let lookID = "request"

    /// What was asked, oldest first. Starts with the name of the look it was built on, if there was one.
    var words: [String]
    var name: String
    var maskIDs: [UUID] = []
    /// What the last request brought, so its step can be made again on another look.
    var latest: LookAddition?
}

/// What one written request adds to the look in use.
struct LookAddition: Codable, Equatable {
    var words: String
    var name: String
    var adjustments: Adjustments
    var maskIDs: [UUID] = []
    /// What the look it was first added to is called.
    var baseName: String?
}

/// Every edit made to one photo. The original file is never modified; this is what gets saved.
struct Recipe: Codable, Equatable {
    static let currentVersion = 1

    var version = currentVersion
    var look: AppliedLook?
    var global = Adjustments()
    var heals: [HealStroke] = []
    var fixesRedEye = false
    var masks: [Mask] = []
    var blur = LensBlur()
    var geometry = GeometryEdit()
    var markup = Markup()
    var details = DetailsEdit()

    var isUnedited: Bool { self == Recipe() }

    /// Sliders and look combined, ready to render.
    var effectiveGlobal: Adjustments {
        guard let look else { return global }
        return look.adjustments.scaled(by: look.amount).adding(global)
    }

    /// Swaps the look. Masks that came with a written request leave with it.
    mutating func setLook(_ new: AppliedLook?) {
        if let old = look?.request {
            masks.removeAll { old.maskIDs.contains($0.id) && new?.request?.maskIDs.contains($0.id) != true }
        }
        look = new
    }

    /// Fades the look, along with the masks that belong to it.
    mutating func setLookAmount(_ amount: Double) {
        look?.amount = amount
        guard let ids = look?.request?.maskIDs else { return }
        for index in masks.indices where ids.contains(masks[index].id) { masks[index].amount = amount }
    }

    /// Files this recipe needs alongside it.
    var referencedFiles: Set<String> {
        (heals.map(\.referencedFiles) + masks.map(\.referencedFiles)).reduce([]) { $0.union($1) }
    }

    /// Copies the look of another edit without the parts tied to that photo's content, or to when and where it was taken.
    mutating func paste(_ other: Recipe, includingGeometry: Bool = false) {
        look = other.look
        // Its masks were found in the other photo.
        look?.request?.maskIDs = []
        global = other.global
        blur = other.blur
        // Gradients and ranges mean something on any photo. Brushwork and detected areas do not.
        let portable = other.masks.compactMap { mask -> Mask? in
            guard mask.components.allSatisfy(\.source.isPortable) else { return nil }
            var copy = mask
            copy.id = UUID()
            return copy
        }
        masks.append(contentsOf: portable)
        if includingGeometry { geometry = other.geometry }
    }
}

extension MaskSource {
    var isPortable: Bool {
        switch self {
        case .linear, .radial, .color, .luminance, .depth: return true
        case .detected, .brush: return false
        }
    }

    var referencedFiles: Set<String> { if case .detected(let detected) = self { return [detected.rasterID] } else { return [] } }
}

extension Mask {
    var referencedFiles: Set<String> { components.reduce([]) { $0.union($1.source.referencedFiles) } }
}

extension HealStroke {
    var referencedFiles: Set<String> { Set([patchID, areaID].compactMap { $0 }) }
}

extension Recipe {
    private enum Key: String, CodingKey { case version, look, global, heals, fixesRedEye, masks, blur, geometry, markup, details }

    /// Missing sections fall back to "no edit" so older files keep opening as the format grows.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        guard version <= Self.currentVersion else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: c,
                debugDescription: "Saved by a newer version of Penumbra")
        }
        look = try c.decodeIfPresent(AppliedLook.self, forKey: .look)
        global = try c.decodeIfPresent(Adjustments.self, forKey: .global) ?? Adjustments()
        heals = try c.decodeIfPresent([HealStroke].self, forKey: .heals) ?? []
        fixesRedEye = try c.decodeIfPresent(Bool.self, forKey: .fixesRedEye) ?? false
        masks = try c.decodeIfPresent([Mask].self, forKey: .masks) ?? []
        blur = try c.decodeIfPresent(LensBlur.self, forKey: .blur) ?? LensBlur()
        geometry = try c.decodeIfPresent(GeometryEdit.self, forKey: .geometry) ?? GeometryEdit()
        markup = try c.decodeIfPresent(Markup.self, forKey: .markup) ?? Markup()
        details = try c.decodeIfPresent(DetailsEdit.self, forKey: .details) ?? DetailsEdit()
    }
}

/// What is written to `project.json` in each photo's folder.
struct Project: Codable, Equatable, Identifiable {
    struct Snapshot: Codable, Equatable, Identifiable {
        var id = UUID()
        var name: String
        var created = Date()
        var recipe: Recipe
        var stack: EditStack?

        var referencedFiles: Set<String> { recipe.referencedFiles.union(stack?.referencedFiles ?? []) }
    }

    var id = UUID()
    var name: String
    /// File name of the untouched original inside the project folder.
    var original: String
    var created = Date()
    var modified = Date()
    /// The finished edit, with every step in it.
    var recipe = Recipe()
    /// The steps that lead to the recipe. Missing in projects that were saved before there were any.
    var stack: EditStack?
    var snapshots: [Snapshot] = []
    /// The photo in the device's library this was copied from, when that is known.
    var assetID: String?
    /// When it was marked as a favorite. Optional, so projects saved before this existed still open.
    var favorited: Date?

    var isFavorite: Bool { favorited != nil }
    /// A photo reverted to its original still counts while it has saved versions.
    var isEdited: Bool { !recipe.isUnedited || !snapshots.isEmpty }

    var referencedFiles: Set<String> {
        snapshots.reduce(recipe.referencedFiles.union(stack?.referencedFiles ?? [])) { $0.union($1.referencedFiles) }
    }
}
