import CoreGraphics
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

enum PlanningError: LocalizedError {
    case declined, language, busy, unclear

    var errorDescription: String? {
        switch self {
        case .declined: return "Apple Intelligence turned that request down. Try other words."
        case .language: return "Apple Intelligence doesn't understand that language yet."
        case .busy: return "Apple Intelligence is busy. Try again in a moment."
        case .unclear: return "That didn't turn into an edit. Try describing the light, the colors or the mood."
        }
    }
}

@MainActor
enum PlanningModels {
    #if DEBUG
    /// Stands in for Apple's model in tests and on simulators, which have none.
    static var stand: PlanningModel?
    #endif

    /// Whether this device can turn words into edits. False when it has no language model, when Apple
    /// Intelligence is off and while the model is still downloading. A view that reads this follows along.
    static var isAvailable: Bool {
        #if DEBUG
        if stand != nil { return true }
        #endif
        return hasAppleModel
    }

    /// Never in the simulator: some say they have the model and then refuse to run it.
    private static var hasAppleModel: Bool {
        #if canImport(FoundationModels) && !targetEnvironment(simulator)
        if #available(iOS 26.0, *) { return SystemLanguageModel.default.isAvailable }
        #endif
        return false
    }

    /// Loads the model ahead of time, so the first answer starts sooner.
    static func prepare() {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), hasAppleModel { AppleModel.prepare() }
        #endif
    }

    /// - Parameter photo: the photo as it is now, for models that can look at one.
    static func model(for photo: CGImage?) -> PlanningModel? {
        #if DEBUG
        if let stand { return stand }
        #endif
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), hasAppleModel { return AppleModel(photo: photo) }
        #endif
        return nil
    }
}

#if canImport(FoundationModels)
/// The language model that is part of iOS. Nothing leaves the device.
@available(iOS 26.0, *)
struct AppleModel: PlanningModel {
    let photo: CGImage?
    @MainActor private static var ready: LanguageModelSession?

    @MainActor static func prepare() {
        guard ready == nil else { return }
        ready = LanguageModelSession(instructions: PlanningRole.reader.instructions)
        ready?.prewarm()
    }

    /// Every step gets a clean session. What came before is part of the prompt, in far fewer words.
    @MainActor private static func session(for role: PlanningRole) -> LanguageModelSession {
        if role == .reader, let ready {
            self.ready = nil
            return ready
        }
        return LanguageModelSession(instructions: role.instructions)
    }

    func fill(_ form: PlanSchema, as role: PlanningRole, prompt: String) async throws -> Data {
        let session = await Self.session(for: role)
        // The likeliest answer every time, so the same words on the same photo give the same edit.
        let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: 400)
        do {
            let schema = try GenerationSchema(root: form.dynamic(named: "Answer"), dependencies: [])
            let answer = try await session.respond(schema: schema, options: options) {
                #if compiler(>=6.4)
                // Not for the reader, which takes everything it is given for part of the request.
                if #available(iOS 27.0, *), role != .reader, let photo, SystemLanguageModel.default.capabilities.contains(.vision) {
                    Attachment(photo)
                }
                #endif
                prompt
            }
            return Data(answer.content.jsonString.utf8)
        } catch {
            throw Self.explained(error)
        }
    }

    private static func explained(_ error: Error) -> Error {
        #if compiler(>=6.4)
        if #available(iOS 27.0, *), let error = error as? LanguageModelError {
            switch error {
            case .guardrailViolation, .refusal: return PlanningError.declined
            case .unsupportedLanguageOrLocale: return PlanningError.language
            case .rateLimited, .timeout: return PlanningError.busy
            default: return PlanningError.unclear
            }
        }
        #endif
        guard let error = error as? LanguageModelSession.GenerationError else { return error }
        switch error {
        case .guardrailViolation, .refusal: return PlanningError.declined
        case .unsupportedLanguageOrLocale: return PlanningError.language
        case .rateLimited, .concurrentRequests, .assetsUnavailable: return PlanningError.busy
        default: return PlanningError.unclear
        }
    }
}

@available(iOS 26.0, *)
private extension PlanSchema {
    /// - Parameter name: every choice and object needs a name of its own.
    func dynamic(named name: String) -> DynamicGenerationSchema {
        switch self {
        case .text: return DynamicGenerationSchema(type: String.self)
        case .choice(let options): return DynamicGenerationSchema(name: name, anyOf: options)
        case .list(let element, let most): return DynamicGenerationSchema(arrayOf: element.dynamic(named: name + "Item"), maximumElements: most)
        case .object(let fields):
            return DynamicGenerationSchema(name: name, properties: fields.map { field in
                .init(name: field.name, description: field.note.isEmpty ? nil : field.note,
                      schema: field.schema.dynamic(named: name + field.name.capitalized))
            })
        }
    }
}
#endif
