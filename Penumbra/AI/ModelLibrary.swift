import CoreML
import Foundation

/// The bundled Core ML models. Each loads the first time it is used and stays loaded until the
/// system asks for memory back. Everything runs on the device.
actor ModelLibrary {
    enum Model: String, CaseIterable {
        case eraser = "MIGAN512"
        case scene = "DETRResnet50SemanticSegmentationF16P8"
        case depth = "DepthAnythingV2SmallF16P6"
        case objectEncoder = "SAM2_1TinyImageEncoderFLOAT16"
        case objectPrompt = "SAM2_1TinyPromptEncoderFLOAT16"
        case objectDecoder = "SAM2_1TinyMaskDecoderFLOAT16"

        var title: String {
            switch self {
            case .eraser: return "Smart Erase"
            case .scene: return "Scene selection"
            case .depth: return "Depth"
            case .objectEncoder, .objectPrompt, .objectDecoder: return "Object selection"
            }
        }

        fileprivate var url: URL? { Bundle.main.url(forResource: rawValue, withExtension: "mlmodelc") }
        var isBundled: Bool { url != nil }
    }

    static let shared = ModelLibrary()
    static var canSelectObjects: Bool {
        [Model.objectEncoder, .objectPrompt, .objectDecoder].allSatisfy(\.isBundled)
    }

    private var loaded: [Model: MLModel] = [:]

    func model(_ model: Model) async throws -> MLModel {
        if let ready = loaded[model] { return ready }
        guard let url = model.url else { throw PenumbraError.modelMissing(model.title) }
        let configuration = MLModelConfiguration()
        #if targetEnvironment(simulator)
        // The simulator's graphics path returns blank results for some models.
        configuration.computeUnits = .cpuOnly
        #else
        configuration.computeUnits = .all
        #endif
        let ready = try await MLModel.load(contentsOf: url, configuration: configuration)
        loaded[model] = ready
        return ready
    }

    func unloadAll() { loaded = [:] }
}

/// Dictionary-style prediction, so no generated model classes are needed.
extension MLModel {
    func run(_ inputs: [String: MLFeatureValue]) async throws -> MLFeatureProvider {
        try await prediction(from: MLDictionaryFeatureProvider(dictionary: inputs))
    }
}
