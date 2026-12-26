import CoreImage
import CoreImage.CIFilterBuiltins

/// The app's Core Image kernels, loaded once from the compiled Metal library.
enum Kernel: String, CaseIterable {
    case toneStats = "pnToneStats", veilStats = "pnVeilStats", maskStats = "pnMaskStats"
    case guidedCoefficients = "pnGuidedCoefficients", guidedMask = "pnGuidedMask"
    case light = "pnLight", localContrast = "pnLocalContrast", dehaze = "pnDehaze"
    case colorize = "pnColorize", mixer = "pnMixer", grade = "pnGrade"
    case sharpen = "pnSharpen", denoise = "pnDenoise", defringe = "pnDefringe"
    case glow = "pnGlow", vignette = "pnVignette", grain = "pnGrain", lensFalloff = "pnLensFalloff"
    case linearMask = "pnLinearMask", radialMask = "pnRadialMask", colorMask = "pnColorMask"
    case toneRangeMask = "pnToneRangeMask", depthRangeMask = "pnDepthRangeMask"
    case combineMask = "pnCombineMask", invertMask = "pnInvertMask", blend = "pnBlend"
    case maskOverlay = "pnMaskOverlay", clipping = "pnClipping"
    case defocus = "pnDefocus", highlightLift = "pnHighlightLift", highlightRestore = "pnHighlightRestore"

    private static let library: [Kernel: CIColorKernel] = {
        guard let url = Bundle.main.url(forResource: "default", withExtension: "metallib"),
              let data = try? Data(contentsOf: url) else {
            assertionFailure("default.metallib is missing from the app bundle")
            return [:]
        }
        var kernels: [Kernel: CIColorKernel] = [:]
        for kernel in allCases {
            do {
                kernels[kernel] = try CIColorKernel(functionName: kernel.rawValue, fromMetalLibraryData: data)
            } catch {
                assertionFailure("\(kernel.rawValue): \(error)")
            }
        }
        return kernels
    }()

    static var missing: [Kernel] { allCases.filter { library[$0] == nil } }

    /// Runs the kernel. If it could not be loaded the first image comes back untouched, so a broken
    /// kernel costs one effect and not the photo.
    func callAsFunction(_ images: CIImage..., extent: CGRect? = nil, args: [Any] = []) -> CIImage {
        let area = extent ?? images[0].extent
        return Self.library[self]?.apply(extent: area, arguments: images as [Any] + args) ?? images[0]
    }

    /// For kernels that draw from nothing, such as gradients.
    func generate(extent: CGRect, args: [Any]) -> CIImage {
        Self.library[self]?.apply(extent: extent, arguments: args) ?? CIImage(color: .black).cropped(to: extent)
    }
}

extension CIVector {
    convenience init(_ v: SIMD3<Double>) { self.init(x: v.x, y: v.y, z: v.z) }
}

extension CIImage {
    var longSide: CGFloat { max(extent.width, extent.height) }

    /// Moves the bottom-left corner to zero.
    var atOrigin: CIImage {
        extent.origin == .zero ? self : transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
    }

    func scaled(by s: CGFloat) -> CIImage {
        s == 1 ? self : transformed(by: CGAffineTransform(scaleX: s, y: s))
    }

    /// Stretches to exactly fill a rectangle that starts at zero.
    func stretched(to size: CGSize) -> CIImage {
        let image = atOrigin
        guard image.extent.size != size else { return image }
        return image.clampedToExtent()
            .transformed(by: CGAffineTransform(scaleX: size.width / image.extent.width, y: size.height / image.extent.height))
            .cropped(to: CGRect(origin: .zero, size: size))
    }

    func blurred(_ sigma: CGFloat) -> CIImage {
        guard sigma > 0.05 else { return self }
        return clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: extent)
    }
}
