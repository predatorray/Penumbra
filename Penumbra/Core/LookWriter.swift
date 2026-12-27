import Foundation

/// The parts a language model plays, each with its own instructions.
enum PlanningRole: CaseIterable {
    /// Works out what is wanted.
    case reader
    /// Chooses settings for a plain correction, or for a mood.
    case adjuster, stylist

    var instructions: String {
        switch self {
        case .reader: return EditPrompt.reader
        case .adjuster: return EditPrompt.adjuster
        case .stylist: return EditPrompt.stylist
        }
    }
}

/// A language model that answers by filling in a form, as JSON. Apple's model on a device, a script in tests.
protocol PlanningModel: Sendable {
    func fill(_ form: PlanSchema, as role: PlanningRole, prompt: String) async throws -> Data
}

/// Turns a written request into an edit. The model reads the request and picks the settings, then plain
/// arithmetic tries them on the photo and corrects them until they do what the plan says.
struct LookWriter {
    struct Result {
        var reading: EditReading
        var plan: EditPlan
        var edit: PlannedEdit
    }

    let model: PlanningModel
    /// Applies settings to a small copy of the photo and measures the outcome.
    let measure: (Adjustments) async throws -> PhotoMeasure

    /// - Parameter earlier: requests this one builds on, oldest first.
    func write(_ request: String, brief: PhotoBrief, earlier: [String] = []) async throws -> Result {
        let reading: EditReading = try await fill(EditReading.form(areas: brief.areas), .reader, EditPrompt.read(request))
        try Task.checkCancellation()

        var plan = EditPlan()
        if reading.kind != .neither {
            plan = try await fill(EditPlan.form(for: reading), reading.kind == .style ? .stylist : .adjuster,
                                  EditPrompt.plan(request, reading: reading, brief: brief, earlier: earlier))
        }
        try Task.checkCancellation()

        var edit = PlannedEdit(plan, extras: reading.extras)
        edit.global = try await EditCheck(plan, isMonochrome: edit.global.isMonochrome, before: brief.measure)
            .settle(edit.global, measure: measure)
        return Result(reading: reading, plan: plan, edit: edit)
    }

    private func fill<Answer: Decodable>(_ form: PlanSchema, _ role: PlanningRole, _ prompt: String) async throws -> Answer {
        try JSONDecoder().decode(Answer.self, from: try await model.fill(form, as: role, prompt: prompt))
    }
}
