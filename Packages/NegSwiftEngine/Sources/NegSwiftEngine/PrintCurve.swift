import Foundation

/// Asymmetric H&D print curve (toe-linear-shoulder). Mirrors NegPy `exposure/logic.py`.
public enum PrintCurve: Sendable {
    public static func defaultGradeRange() -> Double {
        ExposureConstants.autoGradeTarget
            * ExposureConstants.autoGradeNominalRatio
            * ExposureConstants.autoGradeNominalRange
    }

    public static func gradeToSlope(_ grade: Double, densityRange: Double?) -> Double {
        let rngIn = densityRange ?? defaultGradeRange()
        let er = min(max(grade, ExposureConstants.isoRMin), ExposureConstants.isoRMax) / 100
        let rng = min(max(abs(rngIn), 0.3), 3.5)
        let k = ExposureConstants.gradeContrastScale * rng / er
        return min(max(k, ExposureConstants.slopeMin), ExposureConstants.slopeMax)
    }

    public static func slopeToGrade(_ slope: Double, densityRange: Double?) -> Double {
        let rngIn = densityRange ?? defaultGradeRange()
        let rng = min(max(abs(rngIn), 0.3), 3.5)
        if slope <= 0 {
            return ExposureConstants.isoRMax
        }
        let er = ExposureConstants.gradeContrastScale * rng / slope
        return min(max(er * 100, ExposureConstants.isoRMin), ExposureConstants.isoRMax)
    }

    public static func invSoftplus(_ y: Double) -> Double {
        if y > 20 { return y }
        return log(expm1(max(y, 1e-12)))
    }

    @_optimize(speed)
    public static func softplus(_ x: Double) -> Double {
        if x > 0 {
            return x + log1p(exp(-x))
        }
        return log1p(exp(x))
    }

    @_optimize(speed)
    public static func fastSigmoid(_ x: Double) -> Double {
        if x >= 0 {
            let z = exp(-x)
            return 1 / (1 + z)
        }
        let z = exp(x)
        return z / (1 + z)
    }

    public static func referenceLinearValue(dMin: Double = 0, target: Double? = nil) -> Double {
        let t = target ?? ExposureConstants.referencePrintDensity
        let dMax = ExposureConstants.dMax
        let aHL = ExposureConstants.shoulderSharpnessBase
        let aSH = ExposureConstants.toeSharpnessBase
        let v1 = dMax - invSoftplus(aSH * (dMax - t)) / aSH
        return dMin + invSoftplus(aHL * (v1 - dMin)) / aHL
    }

    /// Straight-line value `v` after the variable midtone gamma, as the kernels apply it.
    public static func throughMidtone(
        _ v: Double,
        dMin: Double = 0,
        midtoneGamma: Double = ExposureConstants.paperMidtoneGamma
    ) -> Double {
        let w = ExposureConstants.paperGammaWidth
        let vStar = referenceLinearValue(dMin: dMin)
        return v + midtoneGamma * w * tanh((v - vStar) / w)
    }

    /// The value the midtone gamma about `vStar` maps onto `u` (bisection; the term is monotone).
    public static func beforeMidtone(_ u: Double, mg: Double, w: Double, vStar: Double) -> Double {
        var lo = u - abs(mg) * w
        var hi = u + abs(mg) * w
        for _ in 0..<60 {
            let mid = 0.5 * (lo + hi)
            if mid + mg * w * tanh((mid - vStar) / w) < u {
                lo = mid
            } else {
                hi = mid
            }
        }
        return 0.5 * (lo + hi)
    }

    /// Straight-line value that prints `target` through the midtone gamma and the bounds.
    public static func straightLineTarget(
        dMin: Double = 0,
        target: Double? = nil,
        midtoneGamma: Double = ExposureConstants.paperMidtoneGamma
    ) -> Double {
        let u = referenceLinearValue(dMin: dMin, target: target)
        return beforeMidtone(
            u,
            mg: midtoneGamma,
            w: ExposureConstants.paperGammaWidth,
            vStar: referenceLinearValue(dMin: dMin)
        )
    }

    /// A metered anchor lands on `anchorTargetDensity` through the midtone gamma, an unmetered one on v*.
    public static func anchorLinearValue(
        dMin: Double = 0,
        metered: Bool = false,
        midtoneGamma: Double = ExposureConstants.paperMidtoneGamma
    ) -> Double {
        if !metered {
            return referenceLinearValue(dMin: dMin)
        }
        return straightLineTarget(
            dMin: dMin,
            target: ExposureConstants.anchorTargetDensity,
            midtoneGamma: midtoneGamma
        )
    }

    public static func computePivot(
        slope: Double,
        density: Double,
        dMin: Double = 0,
        anchor: Double? = nil,
        midtoneGamma: Double = ExposureConstants.paperMidtoneGamma
    ) -> Double {
        let ref = anchor ?? ExposureConstants.assumedAnchor
        let v = anchorLinearValue(dMin: dMin, metered: anchor != nil, midtoneGamma: midtoneGamma)
        let base = ref - v / slope
        return base + (1 - density) * ExposureConstants.densityMultiplier
    }

    public static func effectiveGradeRange(
        autoNormalizeContrast: Bool,
        floorCeilRange: Double?,
        texturalRange: Double?
    ) -> Double? {
        if !autoNormalizeContrast {
            return floorCeilRange
        }
        guard let texturalRange, let floorCeilRange else {
            return defaultGradeRange()
        }
        let measured = abs(texturalRange)
        if measured < 1e-6 {
            return 3.5
        }
        let k = ExposureConstants.autoGradeTarget
        let q = ExposureConstants.autoGradeNominalRange / measured
        let strength = ExposureConstants.autoGradeStrength
        let factor = min(
            (1 - strength) + strength * q,
            q * ExposureConstants.autoGradeMaxOverfill
        )
        return k * abs(floorCeilRange) * factor
    }

    public static func shadowReachSlope(
        slope: Double,
        anchor: Double,
        shadowPoint: Double,
        dMin: Double = 0,
        midtoneGamma: Double = ExposureConstants.paperMidtoneGamma,
        metered: Bool = false
    ) -> Double {
        let span = shadowPoint - anchor
        if span <= 1e-6 {
            return slope
        }
        let vBlack = straightLineTarget(
            dMin: dMin,
            target: ExposureConstants.shadowReachDensity,
            midtoneGamma: midtoneGamma
        )
        let needed = (vBlack - anchorLinearValue(dMin: dMin, metered: metered, midtoneGamma: midtoneGamma)) / span
        return min(max(slope, needed), ExposureConstants.slopeMax)
    }

    /// Shared straight-line slope: Grade on the effective range, raised to Shadow Reach's floor.
    /// A grade softer than neutral scales the floored meter slope by its ISO R ratio.
    public static func autoBaseSlope(
        grade: Double,
        autoNormalizeContrast: Bool,
        lumRange: Double?,
        texturalRange: Double?,
        shadowPoint: Double?,
        anchor: Double?,
        dMin: Double = 0,
        midtoneGamma: Double = ExposureConstants.paperMidtoneGamma
    ) -> Double {
        let gradeRange = effectiveGradeRange(
            autoNormalizeContrast: autoNormalizeContrast,
            floorCeilRange: lumRange,
            texturalRange: texturalRange
        )
        let slope = gradeToSlope(grade, densityRange: gradeRange)
        guard autoNormalizeContrast, let shadowPoint else {
            return slope
        }
        let ref = anchor ?? ExposureConstants.assumedAnchor
        func reach(_ k: Double) -> Double {
            shadowReachSlope(
                slope: k,
                anchor: ref,
                shadowPoint: shadowPoint,
                dMin: dMin,
                midtoneGamma: midtoneGamma,
                metered: anchor != nil
            )
        }
        let neutral = ExposureConstants.neutralGrade
        if grade <= neutral {
            return reach(slope)
        }
        let metered = gradeToSlope(neutral, densityRange: gradeRange)
        let floored = reach(metered)
        if floored > metered {
            let k = floored * gradeTrimMult(grade: neutral, trim: grade - neutral)
            return min(max(k, ExposureConstants.slopeMin), ExposureConstants.slopeMax)
        }
        return slope
    }

    public static func highlightHoldOffset(
        slope: Double,
        pivot: Double,
        highlightPoint: Double,
        dMin: Double = 0,
        midtoneGamma: Double = ExposureConstants.paperMidtoneGamma
    ) -> Double {
        let target = ExposureConstants.highlightHoldDensity
        if target <= 0 {
            return 0
        }
        let v = throughMidtone(slope * (highlightPoint - pivot), dMin: dMin, midtoneGamma: midtoneGamma)
        let vHold = referenceLinearValue(dMin: dMin, target: target)
        if v >= vHold {
            return 0
        }
        let zHi = ExposureConstants.referencePrintDensity + ExposureConstants.zoneDensityHighlightOffset
        let w = 1 - fastSigmoid(ExposureConstants.zoneDensitySharpness * (v - zHi))
        return min((vHold - v) / max(w, 1e-6), ExposureConstants.highlightHoldMax)
    }

    /// Auto Grade's partial shadow lift (a negative shadow density) on the dark tail past Shadow
    /// Reach's line. Never burns.
    public static func shadowHoldOffset(
        slope: Double,
        pivot: Double,
        shadowPoint: Double,
        dMin: Double = 0,
        midtoneGamma: Double = ExposureConstants.paperMidtoneGamma
    ) -> Double {
        let strength = ExposureConstants.shadowHoldStrength
        if strength <= 0 {
            return 0
        }
        let v = throughMidtone(slope * (shadowPoint - pivot), dMin: dMin, midtoneGamma: midtoneGamma)
        let vStart = referenceLinearValue(dMin: dMin, target: ExposureConstants.shadowReachDensity)
            + ExposureConstants.shadowHoldOvershoot
        if v <= vStart {
            return 0
        }
        return -min(strength * (v - vStart), ExposureConstants.shadowHoldMax)
    }

    /// `quadratic_core`: k (u - pivot) + curv u², held at its vertex where it would fold back.
    @inline(__always)
    public static func quadraticCore(k: Double, pivot: Double, curv: Double, u: Double) -> Double {
        var x = u
        if curv != 0 {
            let vertex = -k / (2 * curv)
            if (curv > 0 && x < vertex) || (curv < 0 && x > vertex) {
                x = vertex
            }
        }
        return k * (x - pivot) + curv * x * x
    }

    public static func gradeCoupledShape(slopeG: Double, toe: Double, shoulder: Double) -> (Double, Double) {
        var slopeNorm = (slopeG - ExposureConstants.slopeMin)
            / (ExposureConstants.slopeMax - ExposureConstants.slopeMin)
        slopeNorm = min(max(slopeNorm, 0), 1)
        let toeEff = toe + ExposureConstants.toeGradeStrength * slopeNorm
        let shoulderEff = shoulder + ExposureConstants.shoulderGradeStrength * slopeNorm
        return (toeEff, shoulderEff)
    }

    /// NegPy `print_knees`: grade-coupled **heights** (sliders ignored) + Toe/Shoulder **stretches**.
    public static func printKnees(
        slopeG: Double,
        toe: Double,
        shoulder: Double
    ) -> (toeHeight: Double, shoulderHeight: Double, toeStretch: Double, shoulderStretch: Double) {
        let (toeBase, shBase) = gradeCoupledShape(slopeG: slopeG, toe: 0, shoulder: 0)
        let toeClamped = min(max(toe, -1), 1)
        let shClamped = min(max(shoulder, -1), 1)
        return (
            toeBase,
            shBase,
            pow(ExposureConstants.kneeSpanToe, toeClamped),
            pow(ExposureConstants.kneeSpanShoulder, shClamped)
        )
    }

    /// NegPy `knee_warp`: stretch the straight-line density about `vStar` per side.
    public static func kneeWarp(
        _ v: Double,
        vStar: Double,
        dMinEff: Double,
        dMaxEff: Double,
        toeStretch: Double,
        shoulderStretch: Double
    ) -> Double {
        let x = v - vStar
        let highlightSide = x < 0
        let reach = ExposureConstants.kneeReach
        let r = highlightSide
            ? max(reach * (vStar - dMinEff), 1e-6)
            : max(reach * (dMaxEff - vStar), 1e-6)
        let inv = highlightSide ? (1.0 / shoulderStretch) : (1.0 / toeStretch)
        let u = x / r
        return vStar + x * (inv + (1.0 - inv) / sqrt(1.0 + u * u))
    }

    public static func gradeTrimMult(grade: Double, trim: Double) -> Double {
        let r0 = min(max(grade, ExposureConstants.isoRMin), ExposureConstants.isoRMax)
        let r1 = min(max(r0 + trim, ExposureConstants.isoRMin), ExposureConstants.isoRMax)
        return r0 / r1
    }

    public static func splitGradeDeltas(
        grade: Double,
        shadowGrade: Double,
        highlightGrade: Double
    ) -> ((Double, Double, Double), (Double, Double, Double)) {
        func triple(_ g: Double) -> (Double, Double, Double) {
            let m = gradeTrimMult(grade: grade, trim: g) - 1
            return (m, m, m)
        }
        return (triple(shadowGrade), triple(highlightGrade))
    }

    /// WB sliders as normalized-space offsets. Slider · `cmy_max_density` is an
    /// absolute density (1.0 = 20cc), divided by each channel's stretch range.
    /// `abs(range)` keeps C-41 and E-6 slider direction the same. Unit range when
    /// `bounds` is nil. Mirrors NegPy `filtration_offsets`.
    public static func filtrationOffsets(
        cyan: Double,
        magenta: Double,
        yellow: Double,
        bounds: LogNegativeBounds?
    ) -> (Double, Double, Double) {
        let sliders = [cyan, magenta, yellow]
        var out = [0.0, 0.0, 0.0]
        for ch in 0..<3 {
            var d = sliders[ch] * ExposureConstants.cmyMaxDensity
            if let bounds {
                d /= max(abs(bounds.ceil(ch) - bounds.floor(ch)), 1e-6)
            }
            out[ch] = d
        }
        return (out[0], out[1], out[2])
    }

    public static func luminanceDensityRange(_ bounds: LogNegativeBounds) -> Double {
        let rr = abs(bounds.ceils.0 - bounds.floors.0)
        let rg = abs(bounds.ceils.1 - bounds.floors.1)
        let rb = abs(bounds.ceils.2 - bounds.floors.2)
        return ExposureConstants.lumaR * rr + ExposureConstants.lumaG * rg + ExposureConstants.lumaB * rb
    }

    /// Scene-linear reflectance after the H&D curve. OETF is applied by the caller.
    @_optimize(speed)
    public static func apply(
        _ image: LinearRGBBuffer,
        pivots: (Double, Double, Double),
        slopes: (Double, Double, Double),
        curvatures: (Double, Double, Double) = (0, 0, 0),
        toe: Double = 0,
        shoulder: Double = 0,
        toeStretch: Double = 1,
        shoulderStretch: Double = 1,
        dMin: Double = 0,
        midtoneGamma: Double = ExposureConstants.paperMidtoneGamma,
        bpc: Bool = false,
        shadowDensity: Double = 0,
        highlightDensity: Double = 0,
        shadowGradeDeltas: (Double, Double, Double) = (0, 0, 0),
        highlightGradeDeltas: (Double, Double, Double) = (0, 0, 0),
        cmyOffsets: (Double, Double, Double) = (0, 0, 0)
    ) -> LinearRGBBuffer {
        let ts = ExposureConstants.toeShoulderStrength
        let toe3 = (toe * ts, toe * ts, toe * ts)
        let sh3 = (shoulder * ts, shoulder * ts, shoulder * ts)
        return applyKernel(
            image,
            pivots: pivots,
            slopes: slopes,
            curvatures: curvatures,
            toe: toe3,
            shoulder: sh3,
            toeStretch: (toeStretch, toeStretch, toeStretch),
            shoulderStretch: (shoulderStretch, shoulderStretch, shoulderStretch),
            dMinRGB: (dMin, dMin, dMin),
            midtoneGamma: (midtoneGamma, midtoneGamma, midtoneGamma),
            bpc: bpc,
            shadowDensity: shadowDensity,
            highlightDensity: highlightDensity,
            shadowGrade: shadowGradeDeltas,
            highlightGrade: highlightGradeDeltas,
            cmyOffsets: cmyOffsets
        )
    }

    /// The kernel prologue: per-channel paper limits; BPC references the physical d_max.
    static func kernelBounds(
        toe: (Double, Double, Double),
        shoulder: (Double, Double, Double),
        dMinRGB: (Double, Double, Double)
    ) -> (dMinEff: [Double], dMaxEff: [Double], bpcBlack: Double) {
        let dMax = ExposureConstants.dMax
        let toeA = [toe.0, toe.1, toe.2]
        let shA = [shoulder.0, shoulder.1, shoulder.2]
        let dMinA = [dMinRGB.0, dMinRGB.1, dMinRGB.2]
        var dMinEff = [0.0, 0.0, 0.0]
        var dMaxEff = [0.0, 0.0, 0.0]
        for ch in 0..<3 {
            let dMaxBase = dMax - toeA[ch] * ExposureConstants.toeHeight
            let dmn = max(dMinA[ch] + shA[ch] * ExposureConstants.shoulderHeight, 0)
            dMinEff[ch] = dmn
            dMaxEff[ch] = dMaxBase < dmn + 0.1 ? dmn + 0.1 : dMaxBase
        }
        return (dMinEff, dMaxEff, pow(10, -dMax))
    }

    @_optimize(speed)
    static func applyKernel(
        _ image: LinearRGBBuffer,
        pivots: (Double, Double, Double),
        slopes: (Double, Double, Double),
        curvatures: (Double, Double, Double),
        toe: (Double, Double, Double),
        shoulder: (Double, Double, Double),
        toeStretch: (Double, Double, Double) = (1, 1, 1),
        shoulderStretch: (Double, Double, Double) = (1, 1, 1),
        dMinRGB: (Double, Double, Double),
        midtoneGamma: (Double, Double, Double),
        bpc: Bool,
        shadowDensity: Double,
        highlightDensity: Double,
        shadowGrade: (Double, Double, Double),
        highlightGrade: (Double, Double, Double),
        cmyOffsets: (Double, Double, Double)
    ) -> LinearRGBBuffer {
        let aHL = ExposureConstants.shoulderSharpnessBase
        let aSH = ExposureConstants.toeSharpnessBase
        let zoneCenter = ExposureConstants.referencePrintDensity
        let zoneShCenter = zoneCenter + ExposureConstants.zoneDensityShadowOffset
        let zoneHiCenter = zoneCenter + ExposureConstants.zoneDensityHighlightOffset
        let zoneK = ExposureConstants.zoneDensitySharpness
        let vStar = referenceLinearValue(dMin: dMinRGB.0)
        let gammaWidth = ExposureConstants.paperGammaWidth

        let pivotA = [pivots.0, pivots.1, pivots.2]
        let slopeA = [slopes.0, slopes.1, slopes.2]
        let curvA = [curvatures.0, curvatures.1, curvatures.2]
        let gammaA = [midtoneGamma.0, midtoneGamma.1, midtoneGamma.2]
        let sgA = [shadowGrade.0, shadowGrade.1, shadowGrade.2]
        let hgA = [highlightGrade.0, highlightGrade.1, highlightGrade.2]
        let cmyA = [cmyOffsets.0, cmyOffsets.1, cmyOffsets.2]
        let toeStretchA = [toeStretch.0, toeStretch.1, toeStretch.2]
        let shStretchA = [shoulderStretch.0, shoulderStretch.1, shoulderStretch.2]

        let b = kernelBounds(toe: toe, shoulder: shoulder, dMinRGB: dMinRGB)
        let dMinEff = b.dMinEff
        let dMaxEff = b.dMaxEff
        let bpcBlack = b.bpcBlack

        let useSplit = sgA.contains(where: { $0 != 0 }) || hgA.contains(where: { $0 != 0 })
        let useZone = shadowDensity != 0 || highlightDensity != 0
        let useKnee = toeStretchA.contains(where: { $0 != 1 }) || shStretchA.contains(where: { $0 != 1 })

        var out = image.pixels
        let n = image.width * image.height
        let src = image.pixels
        for i in 0..<n {
            let base = i * 3
            for ch in 0..<3 {
                let val = Double(src[base + ch]) + cmyA[ch]
                var v = quadraticCore(k: slopeA[ch], pivot: pivotA[ch], curv: curvA[ch], u: val)
                if gammaA[ch] != 0 {
                    v += gammaA[ch] * gammaWidth * tanh((v - vStar) / gammaWidth)
                }
                if useSplit {
                    let wGsh = fastSigmoid(zoneK * (v - zoneShCenter))
                    let wGhi = 1 - fastSigmoid(zoneK * (v - zoneHiCenter))
                    v += sgA[ch] * wGsh * (v - zoneShCenter) + hgA[ch] * wGhi * (v - zoneHiCenter)
                }
                if useZone {
                    let wZsh = fastSigmoid(zoneK * (v - zoneShCenter))
                    let wZhi = 1 - fastSigmoid(zoneK * (v - zoneHiCenter))
                    v += shadowDensity * wZsh + highlightDensity * wZhi
                }
                if useKnee {
                    v = kneeWarp(
                        v,
                        vStar: vStar,
                        dMinEff: dMinEff[ch],
                        dMaxEff: dMaxEff[ch],
                        toeStretch: toeStretchA[ch],
                        shoulderStretch: shStretchA[ch]
                    )
                }
                let v1 = dMinEff[ch] + softplus(aHL * (v - dMinEff[ch])) / aHL
                let dens = dMaxEff[ch] - softplus(aSH * (dMaxEff[ch] - v1)) / aSH
                var t = pow(10, -dens)
                if bpc {
                    t = (t - bpcBlack) / (1 - bpcBlack)
                }
                if t < 0 { t = 0 }
                if t > 1 { t = 1 }
                out[base + ch] = Float(t)
            }
        }
        return LinearRGBBuffer(width: image.width, height: image.height, pixels: out)
    }
}
