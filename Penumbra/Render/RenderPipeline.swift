import CoreImage
import CoreImage.CIFilterBuiltins

/// Pixels a recipe refers to but does not contain.
struct RenderAssets {
    /// Detected masks and brushwork, by raster or component id. Any size, grey, unmanaged.
    var masks: [String: CIImage] = [:]
    /// Healed areas, by patch id. Positioned in photo pixels.
    var patches: [String: CIImage] = [:]
    /// 0 far, 1 near. Any size.
    var depth: CIImage?
    /// Text and pencil layer, sized to the output.
    var markup: CIImage?
}

/// Builds the Core Image graph for a recipe. Nothing here renders; it only describes.
///
/// Every radius is a fraction of the photo's long side, so a small preview and a full-size export
/// of the same recipe look the same.
enum RenderPipeline {
    // MARK: Whole photo

    /// All edits, cropped and finished.
    static func finished(_ photo: CIImage, recipe: Recipe, assets: RenderAssets) -> CIImage {
        let developed = develop(photo, recipe: recipe, assets: assets)
        let framed = applyGeometry(developed, recipe.geometry)
        return finish(framed, recipe.effectiveGlobal, markup: assets.markup)
    }

    /// Everything that happens in the photo's own coordinates, before cropping.
    static func develop(_ photo: CIImage, recipe: Recipe, assets: RenderAssets) -> CIImage {
        let healed = heal(photo, recipe.heals, assets: assets)
        var image = apply(recipe.effectiveGlobal, to: healed)
        for mask in recipe.masks where mask.isActive {
            let selection = MaskBuilder.selection(mask, photo: healed, assets: assets)
            image = Kernel.blend(image, apply(mask.effective, to: image), selection, extent: healed.extent)
        }
        if recipe.blur.isEnabled, recipe.blur.amount > 0, let depth = assets.depth {
            image = lensBlur(image, recipe.blur, depth: depth)
        }
        return image
    }

    // MARK: Adjustments

    static func apply(_ a: Adjustments, to input: CIImage) -> CIImage {
        guard !a.isNeutral else { return input }
        var image = input
        func percent(_ param: Param) -> Double { a[param] / 100 }

        if a[.lensVignette] != 0 {
            let e = image.extent
            image = Kernel.lensFalloff(image, args: [CIVector(x: e.midX, y: e.midY), hypot(e.width, e.height) / 2, percent(.lensVignette)])
        }
        if a[.noiseReduction] > 0 || a[.colorNoise] > 0 {
            let n = percent(.noiseReduction)
            let smooth = guided(.toneStats, image, radius: 0.0018, epsilon: 0.0004 + 0.006 * n * n)
            image = Kernel.denoise(image, smooth, image.blurred(0.004 * image.longSide), args: [n, percent(.colorNoise)])
        }
        if a[.defringe] > 0 {
            image = Kernel.defringe(image, guided(.toneStats, image, radius: 0.0022, epsilon: 0.004), args: [percent(.defringe)])
        }
        if a[.dehaze] != 0 {
            image = Kernel.dehaze(image, guided(.veilStats, image, radius: 0.03, epsilon: 0.004), args: [percent(.dehaze)])
        }

        let lightParams: [Param] = [.exposure, .contrast, .highlights, .shadows, .whites, .blacks, .brightness,
                                    .blackPoint, .brilliance, .drama, .temperature, .tint]
        if lightParams.contains(where: a.isModified) {
            let gains = WhiteBalance.gains(temperature: percent(.temperature), tint: percent(.tint))
            image = Kernel.light(image, guided(.toneStats, image, radius: 0.02, epsilon: 0.012), args: [
                CIVector(gains),
                CIVector(x: a[.exposure], y: percent(.contrast), z: percent(.highlights), w: percent(.shadows)),
                CIVector(x: percent(.whites), y: percent(.blacks), z: percent(.brightness), w: percent(.blackPoint)),
                CIVector(x: percent(.brilliance), y: percent(.drama)),
            ])
        }
        if a[.clarity] != 0 || a[.texture] != 0 || a[.drama] != 0 {
            image = Kernel.localContrast(image, guided(.toneStats, image, radius: 0.02, epsilon: 0.012),
                                         guided(.toneStats, image, radius: 0.0022, epsilon: 0.004),
                                         args: [percent(.clarity), percent(.texture), percent(.drama)])
        }

        if !a.curves.isIdentity { image = curves(image, a.curves) }
        if a[.vibrance] != 0 || a[.saturation] != 0 || a[.hue] != 0 {
            image = Kernel.colorize(image, args: [CIVector(x: percent(.vibrance), y: percent(.saturation), z: a[.hue])])
        }
        if !a.mixer.isNeutral || a.isMonochrome { image = mixer(image, a.mixer, mono: a.isMonochrome) }
        if !a.grading.isNeutral { image = grading(image, a.grading) }

        if a[.sharpness] > 0 {
            let radius = 0.0003 + 0.0012 * percent(.sharpenRadius)
            image = Kernel.sharpen(image, image.blurred(radius * image.longSide),
                                   guided(.toneStats, image, radius: 0.0022, epsilon: 0.004),
                                   args: [percent(.sharpness), percent(.sharpenMasking)])
        }
        if a[.glow] > 0 {
            image = Kernel.glow(image, image.blurred(0.02 * image.longSide), args: [percent(.glow)])
        }
        return image.cropped(to: input.extent)
    }

    /// Slope and offset of an edge-preserving base layer. Computed on a reduced copy: the result is
    /// smooth by construction, so nothing is lost and wide radii stay cheap.
    static func guided(_ stats: Kernel, _ images: CIImage..., radius: CGFloat, epsilon: Double) -> CIImage {
        let image = images[0], sigma = radius * image.longSide
        let reduction = max(sigma / 4, 1)
        let size = CGSize(width: max((image.extent.width / reduction).rounded(), 1),
                          height: max((image.extent.height / reduction).rounded(), 1))
        let small = images.map { $0.stretched(to: size) }
        let raw = small.count > 1 ? stats(small[0], small[1]) : stats(small[0])
        let coefficients = Kernel.guidedCoefficients(raw.blurred(sigma / reduction), args: [epsilon])
        return coefficients.blurred(sigma / reduction).stretched(to: image.extent.size)
            .transformed(by: CGAffineTransform(translationX: image.extent.minX, y: image.extent.minY))
    }

    private static func curves(_ image: CIImage, _ curves: ToneCurves) -> CIImage {
        let filter = CIFilter.colorCurves()
        filter.inputImage = image
        filter.curvesData = curves.table(256).withUnsafeBufferPointer { Data(buffer: $0) }
        filter.curvesDomain = CIVector(x: 0, y: 1)
        filter.colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        return filter.outputImage ?? image
    }

    private static func mixer(_ image: CIImage, _ mixer: ColorMixer, mono: Bool) -> CIImage {
        func pack(_ key: KeyPath<BandShift, Double>) -> [CIVector] {
            let v = mixer.bands.map { CGFloat($0[keyPath: key] / 100) }
            return [CIVector(x: v[0], y: v[1], z: v[2], w: v[3]), CIVector(x: v[4], y: v[5], z: v[6], w: v[7])]
        }
        return Kernel.mixer(image, args: pack(\.hue) + pack(\.saturation) + pack(\.luminance) + [mono ? 1.0 : 0.0])
    }

    private static func grading(_ image: CIImage, _ g: ColorGrading) -> CIImage {
        func wheel(_ w: GradeWheel) -> CIVector {
            let angle = w.hue * .pi / 180, reach = w.saturation / 100 * 0.13
            return CIVector(x: cos(angle) * reach, y: sin(angle) * reach, z: w.luminance / 100 * 0.25)
        }
        return Kernel.grade(image, args: [wheel(g.shadows), wheel(g.midtones), wheel(g.highlights), wheel(g.global),
                                          g.blending / 100, g.balance / 100])
    }

    // MARK: Healing

    static func heal(_ photo: CIImage, _ heals: [HealStroke], assets: RenderAssets) -> CIImage {
        var image = photo
        for heal in heals where heal.opacity > 0 {
            guard let id = heal.patchID, let patch = assets.patches[id] else { continue }
            let faded = heal.opacity >= 1 ? patch : patch.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: heal.opacity, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: heal.opacity, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: heal.opacity, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: heal.opacity),
            ])
            image = faded.composited(over: image).cropped(to: photo.extent)
        }
        return image
    }

    // MARK: Lens blur

    private static func lensBlur(_ image: CIImage, _ blur: LensBlur, depth: CIImage) -> CIImage {
        let fitted = depth.stretched(to: image.extent.size)
        // Line the depth map up with the photo's edges, or hair and shoulders get a halo.
        let refined = Kernel.guidedMask(image, guided(.maskStats, image, fitted, radius: 0.006, epsilon: 0.001))
        let amount = Kernel.defocus(refined, args: [blur.focus, blur.range])
        let filter = CIFilter.maskedVariableBlur()
        filter.inputImage = Kernel.highlightLift(image).clampedToExtent()
        filter.mask = amount.clampedToExtent()
        filter.radius = Float(blur.amount / 100 * 0.022 * image.longSide)
        guard let blurred = filter.outputImage?.cropped(to: image.extent) else { return image }
        return Kernel.blend(image, Kernel.highlightRestore(blurred), amount)
    }

    // MARK: Geometry

    /// Turns, straightens, corrects perspective and crops in a single resample.
    static func applyGeometry(_ image: CIImage, _ geometry: GeometryEdit, frame: CropBox? = nil) -> CIImage {
        if geometry.isIdentity && frame == nil { return image.atOrigin }
        let source = Point(image.extent.width, image.extent.height)
        let box = frame ?? geometry.effectiveCrop(source: source)
        let transform = geometry.transform(source: source, frame: box)
        let size = box.size * geometry.orientedSize(source)
        // Core geometry has y pointing down, Core Image has it pointing up.
        func corner(_ x: Double, _ y: Double) -> CGPoint {
            let p = transform.apply(Point(x, y))
            return CGPoint(x: p.x, y: size.y - p.y)
        }
        let topLeft = corner(0, 0), topRight = corner(source.x, 0)
        let bottomLeft = corner(0, source.y), bottomRight = corner(source.x, source.y)
        let output = CGRect(x: 0, y: 0, width: size.x.rounded(), height: size.y.rounded())
        let upright = image.atOrigin

        let moved: CIImage
        if transform.isAffine {
            let w = source.x, h = source.y
            moved = upright.transformed(by: CGAffineTransform(
                a: (bottomRight.x - bottomLeft.x) / w, b: (bottomRight.y - bottomLeft.y) / w,
                c: (topLeft.x - bottomLeft.x) / h, d: (topLeft.y - bottomLeft.y) / h,
                tx: bottomLeft.x, ty: bottomLeft.y))
        } else {
            let filter = CIFilter.perspectiveTransform()
            filter.inputImage = upright
            filter.topLeft = topLeft
            filter.topRight = topRight
            filter.bottomLeft = bottomLeft
            filter.bottomRight = bottomRight
            moved = filter.outputImage ?? upright
        }
        return moved.cropped(to: output)
    }

    // MARK: Finish

    /// Effects that belong to the frame and not the scene: vignette, grain, text.
    static func finish(_ input: CIImage, _ a: Adjustments, markup: CIImage?) -> CIImage {
        var image = input
        let e = image.extent
        if a[.vignette] != 0 {
            image = Kernel.vignette(image, args: [
                CIVector(x: e.midX, y: e.midY), CIVector(x: e.width / 2, y: e.height / 2),
                CIVector(x: a[.vignette] / 100, y: a[.vignetteMidpoint] / 100,
                         z: a[.vignetteRoundness] / 100, w: a[.vignetteFeather] / 100),
            ])
        }
        if a[.grain] > 0 {
            let cell = image.longSide * (0.0006 + 0.0022 * a[.grainSize] / 100)
            image = Kernel.grain(image, args: [CIVector(x: e.minX, y: e.minY), cell, a[.grain] / 100, a[.grainRoughness] / 100])
        }
        if let markup {
            image = markup.stretched(to: e.size).composited(over: image).cropped(to: e)
        }
        return image
    }
}

/// Builds selections. All of them are grey images the size of the photo.
enum MaskBuilder {
    static func selection(_ mask: Mask, photo: CIImage, assets: RenderAssets) -> CIImage {
        var result: CIImage?
        for component in mask.components {
            var part = self.component(component, photo: photo, assets: assets)
            if component.isInverted { part = Kernel.invertMask(part) }
            guard let current = result else {
                result = part
                continue
            }
            let op: Double
            switch component.op {
            case .add: op = 0
            case .subtract: op = 1
            case .intersect: op = 2
            }
            result = Kernel.combineMask(current, part, extent: photo.extent, args: [op])
        }
        let empty = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: photo.extent)
        let combined = result ?? empty
        return mask.isInverted ? Kernel.invertMask(combined) : combined
    }

    private static func component(_ component: MaskComponent, photo: CIImage, assets: RenderAssets) -> CIImage {
        let extent = photo.extent, long = Double(photo.longSide)
        /// Photo fractions, y down, to Core Image pixels, y up.
        func position(_ p: Point) -> CIVector {
            CIVector(x: extent.minX + p.x * extent.width, y: extent.maxY - p.y * extent.height)
        }
        let nothing = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: extent)

        switch component.source {
        case .detected(let detected):
            guard let raster = assets.masks[detected.rasterID] else { return nothing }
            // The scene model works at 448 pixels, so its outlines need a longer reach.
            let radius: CGFloat
            switch detected.kind {
            case .sky, .landscape: radius = 0.012
            default: radius = 0.004
            }
            let fitted = raster.stretched(to: extent.size)
            return Kernel.guidedMask(photo, RenderPipeline.guided(.maskStats, photo, fitted, radius: radius, epsilon: 0.0015))
        case .brush:
            return assets.masks[component.id.uuidString]?.stretched(to: extent.size) ?? nothing
        case .linear(let g):
            return Kernel.linearMask.generate(extent: extent, args: [position(g.start), position(g.end)])
        case .radial(let g):
            // Clockwise on screen is a negative angle when y points up.
            let angle = -g.angle * .pi / 180
            return Kernel.radialMask.generate(extent: extent, args: [
                position(g.center), CIVector(x: g.radiusX * long, y: g.radiusY * long),
                CIVector(x: cos(angle), y: sin(angle)), g.feather,
            ])
        case .color(let range):
            guard !range.samples.isEmpty else { return nothing }
            var samples = range.samples.prefix(ColorRangeMask.maxSamples).map { CIVector($0.linearised) }
            let count = Double(samples.count)
            while samples.count < ColorRangeMask.maxSamples { samples.append(samples[0]) }
            // A slight blur first keeps noise from punching holes in the selection.
            return Kernel.colorMask(photo.blurred(0.0008 * photo.longSide), args: samples + [count, range.tolerance])
        case .luminance(let range):
            return Kernel.toneRangeMask(photo, args: [range.low, range.high, range.softness])
        case .depth(let range):
            guard let depth = assets.depth else { return nothing }
            let fitted = depth.stretched(to: extent.size)
            let refined = Kernel.guidedMask(photo, RenderPipeline.guided(.maskStats, photo, fitted, radius: 0.006, epsilon: 0.001))
            return Kernel.depthRangeMask(refined, args: [range.low, range.high, range.softness])
        }
    }
}

extension SIMD3 where Scalar == Double {
    /// sRGB-encoded to linear.
    var linearised: SIMD3<Double> {
        func decode(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return SIMD3(decode(x), decode(y), decode(z))
    }
}
