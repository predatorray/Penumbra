import CoreImage
import CoreML
import CoreVideo
import Vision

/// Finds things in the photo and returns them as selections.
actor Detector {
    struct Scene {
        let classes: [Int32]
        let width: Int
        let height: Int
        let labels: [String]
        var areas: [LandscapeClass] { LandscapeClass.present(in: classes, labels: labels) }
    }

    struct Prompt: Equatable {
        var point: Point
        var isIncluded = true
    }

    private let io: PixelIO
    private var scene: Scene?
    private var people: [GrayRaster]?
    private var objectFeatures: MLFeatureProvider?

    init(io: PixelIO) { self.io = io }

    /// Call when the pixels being analysed change, for example after healing.
    func forgetPhoto() {
        scene = nil
        people = nil
        objectFeatures = nil
    }

    private func maskSize(_ photo: CIImage) -> (width: Int, height: Int) {
        let scale = min(1536 / photo.longSide, 1)
        return (max(Int(photo.extent.width * scale), 1), max(Int(photo.extent.height * scale), 1))
    }

    // MARK: Subject and people (Vision, part of iOS)

    func subject(in photo: CIImage) throws -> GrayRaster {
        let handler = VNImageRequestHandler(ciImage: photo.atOrigin, options: [:])
        let request = VNGenerateForegroundInstanceMaskRequest()
        try? handler.perform([request])
        if let result = request.results?.first, !result.allInstances.isEmpty {
            return raster(try result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler), like: photo)
        }
        // Falls back to what draws the eye when there is no clear cut-out.
        let saliency = VNGenerateObjectnessBasedSaliencyImageRequest()
        try handler.perform([saliency])
        guard let map = saliency.results?.first?.pixelBuffer else { throw PenumbraError.nothingFound("subject") }
        let mask = raster(map, like: photo)
        guard mask.coverage > 0.01 else { throw PenumbraError.nothingFound("subject") }
        return mask
    }

    func people(in photo: CIImage) throws -> [GrayRaster] {
        if let people { return people }
        let handler = VNImageRequestHandler(ciImage: photo.atOrigin, options: [:])
        let request = VNGeneratePersonInstanceMaskRequest()
        try handler.perform([request])
        guard let result = request.results?.first, !result.allInstances.isEmpty else { throw PenumbraError.nothingFound("people") }
        let found = try result.allInstances.map {
            raster(try result.generateScaledMaskForImage(forInstances: IndexSet(integer: $0), from: handler), like: photo)
        }
        people = found
        return found
    }

    /// Degrees to turn the photo clockwise so the horizon is level.
    func horizon(in photo: CIImage) throws -> Double {
        let request = VNDetectHorizonRequest()
        try VNImageRequestHandler(ciImage: photo.atOrigin, options: [:]).perform([request])
        guard let angle = request.results?.first?.angle else { throw PenumbraError.nothingFound("horizon") }
        // Vision reports how far the photo leans, so turning it level goes the other way.
        return -Double(angle) * 180 / .pi
    }

    /// Plain words for what is in the photo, surest first.
    func labels(in photo: CIImage) throws -> [String] {
        let request = VNClassifyImageRequest()
        try VNImageRequestHandler(ciImage: photo.atOrigin, options: [:]).perform([request])
        return (request.results ?? []).filter { $0.confidence > 0.5 }.sorted { $0.confidence > $1.confidence }
            .map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
    }

    private func raster(_ buffer: CVPixelBuffer, like photo: CIImage) -> GrayRaster {
        let size = maskSize(photo)
        return io.gray(CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()]), width: size.width, height: size.height)
    }

    // MARK: Sky and landscape (DETR)

    func scene(in photo: CIImage) async throws -> Scene {
        if let scene { return scene }
        let model = try await ModelLibrary.shared.model(.scene)
        let input = try io.buffer(photo, width: 448, height: 448)
        let output = try await model.run(["image": MLFeatureValue(pixelBuffer: input)])
        guard let map = output.featureValue(for: "semanticPredictions")?.multiArrayValue, map.shape.count == 2 else {
            throw PenumbraError.nothingFound("landscape")
        }
        let height = map.shape[0].intValue, width = map.shape[1].intValue
        let result = Scene(classes: MLShapedArray<Int32>(converting: map).scalars, width: width, height: height,
                           labels: Self.labels(of: model))
        scene = result
        return result
    }

    private static func labels(of model: MLModel) -> [String] {
        struct Preview: Decodable { let labels: [String] }
        let custom = model.modelDescription.metadata[.creatorDefinedKey] as? [String: String]
        guard let json = custom?["com.apple.coreml.model.preview.params"],
              let preview = try? JSONDecoder().decode(Preview.self, from: Data(json.utf8)) else { return [] }
        return preview.labels
    }

    func area(_ area: LandscapeClass, in photo: CIImage) async throws -> GrayRaster {
        let scene = try await scene(in: photo)
        let mask = area.raster(from: scene.classes, width: scene.width, height: scene.height, labels: scene.labels)
        guard mask.coverage > 0.002 else { throw PenumbraError.nothingFound(area.title.lowercased()) }
        return mask
    }

    /// Everything a language model should know about what is where. Anything that can't be found is left out.
    func brief(of photo: CIImage) async -> PhotoBrief {
        var brief = PhotoBrief(isLandscape: photo.extent.width >= photo.extent.height)
        brief.labels = (try? labels(in: photo)) ?? []
        brief.people = (try? people(in: photo).count) ?? 0
        if let share = try? subject(in: photo).coverage, (0.02...0.9).contains(share) { brief.areas = [.subject, .background] }
        let landscape = (try? await scene(in: photo))?.areas ?? []
        brief.areas += landscape.compactMap { EditArea(rawValue: $0.rawValue) }
        return brief
    }

    // MARK: Any object (SAM 2.1)

    /// Selects whatever is under the prompts, or inside the box.
    func object(in photo: CIImage, prompts: [Prompt], box: (min: Point, max: Point)? = nil) async throws -> GrayRaster {
        guard ModelLibrary.canSelectObjects else {
            return try similarArea(in: photo, prompts: prompts, box: box)
        }
        let features = try await encodedPhoto(photo)

        // Labels: 1 include, 0 exclude, 2 and 3 the corners of a box. Coordinates are 0-1024.
        var points = prompts.suffix(12).map { (point: $0.point, label: $0.isIncluded ? 1.0 : 0.0) }
        if let box { points += [(box.min, 2), (box.max, 3)] }
        guard !points.isEmpty else { throw PenumbraError.nothingFound("object") }
        let count = NSNumber(value: points.count)
        let coordinates = try MLMultiArray(shape: [1, count, 2], dataType: .float16)
        let labels = try MLMultiArray(shape: [1, count], dataType: .float16)
        for (i, item) in points.enumerated() {
            coordinates[[0, NSNumber(value: i), 0]] = NSNumber(value: item.point.x * 1024)
            coordinates[[0, NSNumber(value: i), 1]] = NSNumber(value: item.point.y * 1024)
            labels[[0, NSNumber(value: i)]] = NSNumber(value: item.label)
        }
        let prompt = try await ModelLibrary.shared.model(.objectPrompt)
            .run(["points": MLFeatureValue(multiArray: coordinates), "labels": MLFeatureValue(multiArray: labels)])

        // The prompt encoder's outputs are plural and the decoder's inputs are not.
        var inputs: [String: MLFeatureValue] = [:]
        inputs["sparse_embedding"] = prompt.featureValue(for: "sparse_embeddings")
        inputs["dense_embedding"] = prompt.featureValue(for: "dense_embeddings")
        for name in ["image_embedding", "feats_s0", "feats_s1"] { inputs[name] = features.featureValue(for: name) }
        let output = try await ModelLibrary.shared.model(.objectDecoder).run(inputs)
        guard let masks = output.featureValue(for: "low_res_masks")?.multiArrayValue,
              let scores = output.featureValue(for: "scores")?.multiArrayValue else { throw PenumbraError.nothingFound("object") }

        let best = (0..<scores.count).max { scores[$0].floatValue < scores[$1].floatValue } ?? 0
        let side = masks.shape[2].intValue, area = side * side
        let logits = MLShapedArray<Float>(converting: masks).scalars[(best * area)..<((best + 1) * area)]
        // A blank answer means the model failed on this hardware. It would read as a half-selected photo.
        guard let low = logits.min(), let high = logits.max(), high - low > 1e-3 else {
            return try similarArea(in: photo, prompts: prompts, box: box)
        }
        let mask = GrayRaster(width: side, height: side, pixels: logits.map { UInt8(255 / (1 + exp(-min(max($0, -30), 30)))) })
        guard mask.coverage > 0.0002 else { throw PenumbraError.nothingFound("object") }
        // Smooth enlargement first, so the stored outline has no steps for the edge refinement to follow.
        let size = maskSize(photo)
        return io.gray(mask.ciImage, width: size.width, height: size.height)
    }

    /// Selects by similar colour, for when the model can't be used.
    private func similarArea(in photo: CIImage, prompts: [Prompt], box: (min: Point, max: Point)?) throws -> GrayRaster {
        guard let seed = prompts.last(where: \.isIncluded)?.point ?? box.map({ ($0.min + $0.max) / 2 }) else {
            throw PenumbraError.nothingFound("object")
        }
        let size = maskSize(photo)
        return RegionGrow.select(in: io.rgb(photo, width: size.width / 2, height: size.height / 2), seed: seed)
    }

    /// The slow half of object selection. Runs once per photo; every tap after that is quick.
    private func encodedPhoto(_ photo: CIImage) async throws -> MLFeatureProvider {
        if let objectFeatures { return objectFeatures }
        let input = try io.buffer(photo, width: 1024, height: 1024)
        let features = try await ModelLibrary.shared.model(.objectEncoder).run(["image": MLFeatureValue(pixelBuffer: input)])
        objectFeatures = features
        return features
    }

    // MARK: Depth (Depth Anything V2)

    /// 0 far, 255 near.
    func depth(in photo: CIImage) async throws -> GrayRaster {
        let width = 518, height = 392
        let input = try io.buffer(photo, width: width, height: height)
        let output = try await ModelLibrary.shared.model(.depth).run(["image": MLFeatureValue(pixelBuffer: input)])
        guard let map = output.featureValue(for: "depth")?.imageBufferValue else { throw PenumbraError.nothingFound("depth") }
        let values = io.values(CIImage(cvPixelBuffer: map, options: [.colorSpace: NSNull()]), width: width, height: height)
        let sorted = values.sorted()
        let low = sorted[sorted.count / 100], high = sorted[sorted.count * 99 / 100]
        let range = max(high - low, 1e-5)
        return GrayRaster(width: width, height: height,
                          pixels: values.map { UInt8(min(max(($0 - low) / range, 0), 1) * 255) })
    }
}
