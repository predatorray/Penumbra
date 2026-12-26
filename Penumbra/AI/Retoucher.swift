import CoreImage
import CoreML
import CoreVideo

/// Produces the repaired pixels for a heal stroke.
actor Retoucher {
    struct Patch {
        let image: CIImage
        let rect: PixelRect
        /// Which way it was done: the eraser falls back to healing when its model is missing.
        let mode: HealStroke.Mode
        let sourceOffset: Point?
    }

    private let io: PixelIO

    init(io: PixelIO) { self.io = io }

    /// - Parameters:
    ///   - photo: full-resolution photo with earlier repairs already in place.
    ///   - area: bitmap of a detected object, when removing one of those.
    func repair(_ heal: HealStroke, in photo: CIImage, area: CIImage?) async throws -> Patch {
        let width = Int(photo.extent.width), height = Int(photo.extent.height)
        let reduction = max(Double(max(width, height)) / 2048, 1)
        let hole = hole(for: heal, area: area, width: max(Int(Double(width) / reduction), 1), height: max(Int(Double(height) / reduction), 1))
        guard let bounds = InpaintPlanner.bounds(of: hole) else { throw PenumbraError.nothingFound("area to repair") }

        let pad = max(Double(max(bounds.width, bounds.height)) * reduction * 0.06, 6)
        let x0 = max(Int(Double(bounds.x) * reduction - pad), 0), y0 = max(Int(Double(bounds.y) * reduction - pad), 0)
        let rect = PixelRect(x: x0, y: y0,
                             width: min(Int(Double(bounds.maxX) * reduction + pad), width) - x0,
                             height: min(Int(Double(bounds.maxY) * reduction + pad), height) - y0)
        let holeImage = hole.ciImage.stretched(to: photo.extent.size)

        if heal.mode == .erase, ModelLibrary.Model.eraser.isBundled {
            let tiles = InpaintPlanner.tiles(hole: hole, scale: reduction, photo: (width, height))
            let filled = try await erase(photo, hole: holeImage, tiles: tiles)
            return Patch(image: patch(from: filled, hole: holeImage, rect: rect, photo: photo, matchGrain: true),
                         rect: rect, mode: .erase, sourceOffset: nil)
        }

        let offset = heal.sourceOffset ?? automaticSource(photo, hole: holeImage, rect: rect) ?? Point(0.05, 0)
        let shift = CGAffineTransform(translationX: -offset.x * photo.extent.width, y: offset.y * photo.extent.height)
        let borrowed = photo.clampedToExtent().transformed(by: shift).cropped(to: photo.extent)
        if heal.mode == .clone {
            return Patch(image: patch(from: borrowed, hole: holeImage, rect: rect, photo: photo, matchGrain: false),
                         rect: rect, mode: .clone, sourceOffset: offset)
        }
        let size = workingSize(rect), area = cgRect(rect, in: photo)
        let mask = io.gray(holeImage.cropped(to: area), width: size.width, height: size.height)
        let healed = SeamlessClone.heal(
            destination: io.rgb(photo.cropped(to: area), width: size.width, height: size.height, colorSpace: ColorSpaces.displayP3),
            source: io.rgb(borrowed.cropped(to: area), width: size.width, height: size.height, colorSpace: ColorSpaces.displayP3),
            mask: mask)
        return Patch(image: healed.ciImage(alpha: mask, colorSpace: ColorSpaces.displayP3), rect: rect, mode: .heal, sourceOffset: offset)
    }

    // MARK: Smart Erase

    private func erase(_ photo: CIImage, hole: CIImage, tiles: [PixelRect]) async throws -> CIImage {
        let model = try await ModelLibrary.shared.model(.eraser)
        let side = InpaintPlanner.modelSize
        var current = photo
        for tile in tiles {
            try Task.checkCancellation()
            let area = cgRect(tile, in: photo), size = CGSize(width: side, height: side)
            // Grow the hole a little: a rim of the old object left behind gets copied into the fill.
            let grown = hole.cropped(to: area).stretched(to: size).clampedToExtent()
                .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 5]).cropped(to: CGRect(origin: .zero, size: size))
            let hard = Kernel.toneRangeMask(grown, args: [0.02, 1.0, 0.01])
            let output = try await model.run([
                "image": MLFeatureValue(pixelBuffer: try io.buffer(current.cropped(to: area), width: side, height: side)),
                "mask": MLFeatureValue(pixelBuffer: try io.buffer(hard, width: side, height: side,
                                                                  format: kCVPixelFormatType_OneComponent8, colorSpace: nil)),
            ])
            guard let result = output.featureValue(for: "result")?.imageBufferValue else { throw PenumbraError.renderFailed }
            func place(_ image: CIImage) -> CIImage {
                image.stretched(to: area.size).transformed(by: CGAffineTransform(translationX: area.minX, y: area.minY))
            }
            let filled = place(CIImage(cvPixelBuffer: result, options: [.colorSpace: ColorSpaces.sRGB]))
            let seam = place(hard.blurred(1.5))
            let blended = Kernel.blend(current.cropped(to: area), filled, seam)
            current = blended.composited(over: current)
        }
        return current
    }

    // MARK: Shared

    private func hole(for heal: HealStroke, area: CIImage?, width: Int, height: Int) -> GrayRaster {
        if let area {
            // Detected outlines stop right at the edge. Reach past it, and take the contact shadow too.
            let grown = area.clampedToExtent().applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: area.longSide * 0.008])
            return io.gray(grown.cropped(to: area.extent), width: width, height: height)
        }
        let canvas = BrushCanvas(width: width, height: height)
        var stroke = heal.stroke
        stroke.flow = 1
        stroke.density = 1
        stroke.isEdgeAware = false
        canvas.update(to: [stroke])
        return canvas.raster
    }

    private func patch(from image: CIImage, hole: CIImage, rect: PixelRect, photo: CIImage, matchGrain: Bool) -> CIImage {
        let area = cgRect(rect, in: photo), size = workingSize(rect)
        // Slightly wider than the hole so the blend happens on untouched pixels.
        let soft = hole.clampedToExtent().applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 3])
            .applyingGaussianBlur(sigma: 1.5).cropped(to: area)
        let mask = io.gray(soft, width: size.width, height: size.height)
        var raster = io.rgb(image.cropped(to: area), width: size.width, height: size.height, colorSpace: ColorSpaces.displayP3)
        if matchGrain { raster = GrainMatch.apply(to: raster, mask: mask) }
        return raster.ciImage(alpha: mask, colorSpace: ColorSpaces.displayP3)
    }

    /// Looks for matching texture on a small copy, where a wide search is cheap.
    private func automaticSource(_ photo: CIImage, hole: CIImage, rect: PixelRect) -> Point? {
        let reach = max(rect.width, rect.height) * 3
        let search = cgRect(rect, in: photo).insetBy(dx: -CGFloat(reach), dy: -CGFloat(reach)).intersection(photo.extent).integral
        let scale = min(48 / CGFloat(max(rect.width, rect.height)), 1)
        let width = max(Int(search.width * scale), 1), height = max(Int(search.height * scale), 1)
        guard let offset = SeamlessClone.bestOffset(in: io.rgb(photo.cropped(to: search), width: width, height: height),
                                                    mask: io.gray(hole.cropped(to: search), width: width, height: height))
        else { return nil }
        return Point(Double(offset.x) / Double(scale) / photo.extent.width, Double(offset.y) / Double(scale) / photo.extent.height)
    }

    /// Repairs are worked out at full resolution up to 6 megapixels, which covers all but huge areas.
    private func workingSize(_ rect: PixelRect) -> (width: Int, height: Int) {
        let scale = min((6_000_000 / Double(rect.width * rect.height)).squareRoot(), 1)
        return (max(Int(Double(rect.width) * scale), 1), max(Int(Double(rect.height) * scale), 1))
    }

    private func cgRect(_ rect: PixelRect, in photo: CIImage) -> CGRect {
        CGRect(x: photo.extent.minX + CGFloat(rect.x), y: photo.extent.maxY - CGFloat(rect.maxY),
               width: CGFloat(rect.width), height: CGFloat(rect.height))
    }
}
