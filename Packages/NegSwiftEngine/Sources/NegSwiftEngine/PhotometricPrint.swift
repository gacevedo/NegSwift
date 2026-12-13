import Foundation

/// Photometric print: H&D + density/grade + zone + CMY + cast + BPC (scene-linear).
/// Auto Density / Auto Grade run when ``PrintConfig`` flags are on (S5 / app default).
/// ``PrintConfig.s4aPin`` leaves them off; ``s5Pin`` turns them on. Lab + OETF run after this.
public enum PhotometricPrint: Sendable {
    public struct CurveParams: Sendable {
        public var slopes: (Double, Double, Double)
        public var pivots: (Double, Double, Double)
        public var curvatures: (Double, Double, Double)
    }

    /// Image-dependent meters. Slider keys (density / grade / CMY / zone) apply after this.
    public struct MeteringAnalysis: Sendable {
        public var lumRange: Double?
        public var strength: Double
        public var axis: NeutralAxisRefs?
        public var meteredAnchor: Double?
        public var texturalRange: Double?
        public var shadowPoint: Double?
        public var highlightPoint: Double?

        public init(
            lumRange: Double? = nil,
            strength: Double = 0,
            axis: NeutralAxisRefs? = nil,
            meteredAnchor: Double? = nil,
            texturalRange: Double? = nil,
            shadowPoint: Double? = nil,
            highlightPoint: Double? = nil
        ) {
            self.lumRange = lumRange
            self.strength = strength
            self.axis = axis
            self.meteredAnchor = meteredAnchor
            self.texturalRange = texturalRange
            self.shadowPoint = shadowPoint
            self.highlightPoint = highlightPoint
        }
    }

    /// Per-pixel print-curve inputs. Analysis stays on CPU; S12 Metal applies these.
    public struct PixelParams: Sendable {
        public var processMode: FilmProcessMode
        public var pivots: (Double, Double, Double)
        public var slopes: (Double, Double, Double)
        public var curvatures: (Double, Double, Double)
        public var toe: Double
        public var shoulder: Double
        /// NegPy knee_warp stretch (`2.5^toe`); 1 is identity.
        public var toeStretch: Double
        /// NegPy knee_warp stretch (`1.9^shoulder`); 1 is identity.
        public var shoulderStretch: Double
        public var dMin: Double
        public var bpc: Bool
        public var shadowDensity: Double
        public var highlightDensity: Double
        public var shadowGradeDeltas: (Double, Double, Double)
        public var highlightGradeDeltas: (Double, Double, Double)
        public var cmyOffsets: (Double, Double, Double)
    }

    public static func process(
        linear: LinearRGBBuffer,
        processMode: FilmProcessMode,
        config: PrintConfig = .s4aPin
    ) -> LinearRGBBuffer {
        let resolved = config.applyingMeteringRemap()
        let region = resolved.resolvedAnalysisRegion()
        let picked = RollBaseline.resolveBounds(linear: linear, processMode: processMode, config: resolved)
        let normalized = LogNormalization.process(
            linear: linear,
            processMode: processMode,
            analysisBuffer: region.buffer,
            analysisRect: region.rect,
            bounds: picked.final
        )
        return apply(normalized: normalized, params: resolvePixelParams(
            linear: linear,
            bounds: picked.final,
            processMode: processMode,
            config: resolved,
            anchorBounds: picked.anchor
        ))
    }

    /// `bounds` is the final mix (luma range, neutral axis); `anchorBounds` is the luma source the
    /// anchor, shadow and highlight meters read (NegPy `luma_source_bounds`), `bounds` when nil.
    public static func analyzeMetering(
        linear: LinearRGBBuffer,
        bounds: LogNegativeBounds,
        anchorBounds: LogNegativeBounds? = nil,
        processMode: FilmProcessMode,
        config: PrintConfig
    ) -> MeteringAnalysis {
        let meterBounds = anchorBounds ?? bounds
        let region = config.resolvedAnalysisRegion()
        let grid = CastMetering.analysisGrid(
            linear: linear,
            analysisBuffer: region.buffer,
            analysisRect: region.rect,
            cropOffsetPx: region.cropOffsetPx
        )
        var strength = Double(config.castRemovalStrength)
        var axis: NeutralAxisRefs?
        if processMode != .bwNegative, strength > 0 {
            axis = CastMetering.measureNeutralAxis(grid: grid, bounds: bounds)
            if let pooled = config.roll.pooledNeutralAxis(for: processMode) {
                axis = RollBaseline.blend(own: axis, pooled: pooled)
            }
            strength = CastMetering.effectiveStrength(strength, confidence: axis?.confidence)
        }
        if processMode == .bwNegative {
            strength = 0
            axis = nil
        }
        return MeteringAnalysis(
            lumRange: PrintCurve.luminanceDensityRange(bounds),
            strength: strength,
            axis: axis,
            meteredAnchor: config.autoExposure
                ? ExposureMetering.measureAnchorFromLog(grid, bounds: meterBounds)
                : nil,
            texturalRange: config.autoNormalizeContrast
                ? ExposureMetering.measureTexturalRangeFromLog(grid)
                : nil,
            shadowPoint: config.autoNormalizeContrast
                ? ExposureMetering.measureShadowPointFromLog(grid, bounds: meterBounds)
                : nil,
            highlightPoint: config.autoNormalizeContrast
                ? ExposureMetering.measureHighlightPointFromLog(grid, bounds: meterBounds)
                : nil
        )
    }

    public static func resolvePixelParams(
        linear: LinearRGBBuffer,
        bounds: LogNegativeBounds,
        processMode: FilmProcessMode,
        config: PrintConfig,
        analysis: MeteringAnalysis? = nil,
        anchorBounds: LogNegativeBounds? = nil
    ) -> PixelParams {
        let meters = analysis ?? analyzeMetering(
            linear: linear,
            bounds: bounds,
            anchorBounds: anchorBounds,
            processMode: processMode,
            config: config
        )
        let params = perChannelCurveParams(
            grade: Double(config.grade),
            density: Double(config.density),
            lumRange: meters.lumRange,
            strength: meters.strength,
            axis: meters.axis,
            bounds: bounds,
            dMin: config.dMin,
            autoNormalizeContrast: config.autoNormalizeContrast,
            texturalRange: meters.texturalRange,
            anchor: meters.meteredAnchor,
            shadowPoint: meters.shadowPoint
        )
        let knees = PrintCurve.printKnees(
            slopeG: params.slopes.1,
            toe: Double(config.toe),
            shoulder: Double(config.shoulder)
        )
        let (sg, hg) = PrintCurve.splitGradeDeltas(
            grade: Double(config.grade),
            shadowGrade: Double(config.shadowGrade),
            highlightGrade: Double(config.highlightGrade)
        )
        var highlightHold = 0.0
        var shadowHold = 0.0
        if config.autoNormalizeContrast, let highlightPoint = meters.highlightPoint {
            highlightHold = PrintCurve.highlightHoldOffset(
                slope: params.slopes.1,
                pivot: params.pivots.1,
                highlightPoint: highlightPoint,
                dMin: config.dMin
            )
        }
        if config.autoNormalizeContrast, let shadowPoint = meters.shadowPoint {
            shadowHold = PrintCurve.shadowHoldOffset(
                slope: params.slopes.1,
                pivot: params.pivots.1,
                shadowPoint: shadowPoint,
                dMin: config.dMin
            )
        }
        return PixelParams(
            processMode: processMode,
            pivots: params.pivots,
            slopes: params.slopes,
            curvatures: params.curvatures,
            toe: knees.toeHeight,
            shoulder: knees.shoulderHeight,
            toeStretch: knees.toeStretch,
            shoulderStretch: knees.shoulderStretch,
            dMin: config.dMin,
            bpc: config.bpc,
            shadowDensity: Double(config.shadowDensity) + shadowHold,
            highlightDensity: Double(config.highlightDensity) + highlightHold,
            shadowGradeDeltas: sg,
            highlightGradeDeltas: hg,
            cmyOffsets: PrintCurve.filtrationOffsets(
                cyan: Double(config.wbCyan),
                magenta: Double(config.wbMagenta),
                yellow: Double(config.wbYellow),
                bounds: bounds
            )
        )
    }

    public static func applyPrint(
        normalized: LinearRGBBuffer,
        linear: LinearRGBBuffer,
        bounds: LogNegativeBounds,
        processMode: FilmProcessMode,
        config: PrintConfig
    ) -> LinearRGBBuffer {
        apply(normalized: normalized, params: resolvePixelParams(
            linear: linear,
            bounds: bounds,
            processMode: processMode,
            config: config
        ))
    }

    public static func apply(normalized: LinearRGBBuffer, params: PixelParams) -> LinearRGBBuffer {
        var image = normalized
        if params.processMode == .bwNegative {
            image = collapse(image, weights: ExposureConstants.bwCollapseWeights)
        }
        var printed = PrintCurve.apply(
            image,
            pivots: params.pivots,
            slopes: params.slopes,
            curvatures: params.curvatures,
            toe: params.toe,
            shoulder: params.shoulder,
            toeStretch: params.toeStretch,
            shoulderStretch: params.shoulderStretch,
            dMin: params.dMin,
            midtoneGamma: ExposureConstants.paperMidtoneGamma,
            bpc: params.bpc,
            shadowDensity: params.shadowDensity,
            highlightDensity: params.highlightDensity,
            shadowGradeDeltas: params.shadowGradeDeltas,
            highlightGradeDeltas: params.highlightGradeDeltas,
            cmyOffsets: params.cmyOffsets
        )
        if params.processMode == .bwNegative {
            printed = collapse(
                printed,
                weights: (ExposureConstants.lumaR, ExposureConstants.lumaG, ExposureConstants.lumaB)
            )
        }
        return printed
    }

    public static func perChannelCurveParams(
        grade: Double,
        density: Double,
        lumRange: Double?,
        strength: Double,
        axis: NeutralAxisRefs?,
        bounds: LogNegativeBounds,
        dMin: Double,
        autoNormalizeContrast: Bool = false,
        texturalRange: Double? = nil,
        anchor: Double? = nil,
        shadowPoint: Double? = nil
    ) -> CurveParams {
        let baseSlope = PrintCurve.autoBaseSlope(
            grade: grade,
            autoNormalizeContrast: autoNormalizeContrast,
            lumRange: lumRange,
            texturalRange: texturalRange,
            shadowPoint: shadowPoint,
            anchor: anchor,
            dMin: dMin
        )
        if strength > 0, let axis {
            return solveNeutralAxis(
                axis: axis,
                bounds: bounds,
                baseSlope: baseSlope,
                density: density,
                dMin: dMin,
                strength: strength,
                anchor: anchor
            )
        }
        let s0 = min(max(baseSlope, ExposureConstants.slopeMin), ExposureConstants.slopeMax)
        let p = PrintCurve.computePivot(slope: s0, density: density, dMin: dMin, anchor: anchor)
        return CurveParams(slopes: (s0, s0, s0), pivots: (p, p, p), curvatures: (0, 0, 0))
    }

    private static func solveNeutralAxis(
        axis: NeutralAxisRefs,
        bounds: LogNegativeBounds,
        baseSlope: Double,
        density: Double,
        dMin: Double,
        strength: Double,
        anchor: Double?
    ) -> CurveParams {
        let midNorm = CastMetering.normalizeRefs(axis.midtone, bounds: bounds)
        let shNorm = CastMetering.normalizeRefs(axis.shadow, bounds: bounds)
        let hlNorm = axis.highlight.map { CastMetering.normalizeRefs($0, bounds: bounds) }
        let limit = ExposureConstants.midtoneCastMaxOffset
        let curvLim = ExposureConstants.neutralAxisCurvMaxRatio
        let slopeMin = ExposureConstants.slopeMin
        let slopeMax = ExposureConstants.slopeMax
        let eps = 1e-6
        let mid = [midNorm.0, midNorm.1, midNorm.2]
        let sh = [shNorm.0, shNorm.1, shNorm.2]
        let hl = hlNorm.map { [$0.0, $0.1, $0.2] }
        let slopeG = min(max(baseSlope, slopeMin), slopeMax)
        let pivotG = PrintCurve.computePivot(slope: slopeG, density: density, dMin: dMin, anchor: anchor)
        func target(_ g: Double) -> Double { slopeG * (g - pivotG) }
        let tM = target(mid[1])
        let tS = target(sh[1])
        let hG = hl?[1]

        func clampDev(_ g: Double, _ v: Double) -> Double {
            g + min(max(strength * (v - g), -limit), limit)
        }

        var slopes = [0.0, 0.0, 0.0]
        var pivots = [0.0, 0.0, 0.0]
        var curvs = [0.0, 0.0, 0.0]
        for ch in 0..<3 {
            if ch == 1 {
                slopes[ch] = slopeG
                pivots[ch] = pivotG
                curvs[ch] = 0
                continue
            }
            let uM = clampDev(mid[1], mid[ch])
            let uS = clampDev(sh[1], sh[ch])
            var curv = 0.0
            if let hG, let hl {
                let uH = clampDev(hG, hl[ch])
                curv = solveC2(u: [uH, uM, uS], v: [target(hG), tM, tS]) ?? 0
                curv = min(max(curv, -curvLim * slopeG), curvLim * slopeG)
            }
            let du = uM - uS
            var slopeCh = abs(du) < eps ? slopeG : ((tM - tS) - curv * (uM * uM - uS * uS)) / du
            slopeCh = min(max(slopeCh, slopeMin), slopeMax)
            let pivotCh = abs(slopeCh) > eps ? uM - (tM - curv * uM * uM) / slopeCh : pivotG
            slopes[ch] = slopeCh
            pivots[ch] = pivotCh
            curvs[ch] = curv
        }
        return CurveParams(
            slopes: (slopes[0], slopes[1], slopes[2]),
            pivots: (pivots[0], pivots[1], pivots[2]),
            curvatures: (curvs[0], curvs[1], curvs[2])
        )
    }

    private static func solveC2(u: [Double], v: [Double]) -> Double? {
        // Replace last column with v in the 3x3 [1, u, u²] and divide by det.
        func det(_ a: [[Double]]) -> Double {
            a[0][0] * (a[1][1] * a[2][2] - a[1][2] * a[2][1])
                - a[0][1] * (a[1][0] * a[2][2] - a[1][2] * a[2][0])
                + a[0][2] * (a[1][0] * a[2][1] - a[1][1] * a[2][0])
        }
        let a = [
            [1.0, u[0], u[0] * u[0]],
            [1.0, u[1], u[1] * u[1]],
            [1.0, u[2], u[2] * u[2]],
        ]
        let d = det(a)
        if abs(d) < 1e-12 { return nil }
        let a2 = [
            [1.0, u[0], v[0]],
            [1.0, u[1], v[1]],
            [1.0, u[2], v[2]],
        ]
        return det(a2) / d
    }

    private static func collapse(_ image: LinearRGBBuffer, weights: (Double, Double, Double)) -> LinearRGBBuffer {
        var pixels = image.pixels
        let n = image.width * image.height
        let (wr, wg, wb) = (Float(weights.0), Float(weights.1), Float(weights.2))
        for i in 0..<n {
            let y = wr * pixels[i * 3] + wg * pixels[i * 3 + 1] + wb * pixels[i * 3 + 2]
            pixels[i * 3] = y
            pixels[i * 3 + 1] = y
            pixels[i * 3 + 2] = y
        }
        return LinearRGBBuffer(width: image.width, height: image.height, pixels: pixels)
    }
}
