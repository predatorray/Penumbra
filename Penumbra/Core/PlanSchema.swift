import Foundation

/// The shape of an answer a language model is allowed to give. Written once here and turned into whatever
/// the model at hand understands, so the wording can be tested without that model.
indirect enum PlanSchema: Equatable {
    case text
    case choice([String])
    case list(PlanSchema, upTo: Int)
    case object([Field])

    struct Field: Equatable {
        let name: String
        /// Tells the model what belongs here. Costs context on every request, so keep it short.
        let note: String
        let schema: PlanSchema

        init(_ name: String, _ note: String, _ schema: PlanSchema) {
            self.name = name
            self.note = note
            self.schema = schema
        }
    }
}
