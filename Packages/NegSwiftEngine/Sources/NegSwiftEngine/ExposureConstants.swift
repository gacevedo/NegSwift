/// NegPy `EXPOSURE_CONSTANTS` used by the S4 print curve (Neutral paper).
public enum ExposureConstants: Sendable {
    public static let densityMultiplier: Double = 0.2
    public static let referencePrintDensity: Double = 0.75
    public static let anchorTargetDensity: Double = 0.75
    public static let assumedAnchor: Double = 0.46
    /// `ExposureConfig.grade` default; the print curve is an identity at this grade.
    public static let neutralGrade: Double = 115
    public static let isoRMin: Double = 50
    public static let isoRMax: Double = 180
    public static let slopeMin: Double = 2
    public static let slopeMax: Double = 10
    public static let dMax: Double = 2.3
    public static let dMin: Double = 0.06
    public static let toeShoulderStrength: Double = 0.85
    public static let toeSharpnessBase: Double = 6
    public static let shoulderSharpnessBase: Double = 3
    public static let toeHeight: Double = 0.90
    public static let shoulderHeight: Double = 0.35
    /// NegPy `KNEE_SPAN_TOE`: stretch past the toe at slider +1 (`2.5^toe`).
    public static let kneeSpanToe: Double = 2.5
    /// NegPy `KNEE_SPAN_SHOULDER`: stretch past the shoulder at slider +1 (`1.9^shoulder`).
    public static let kneeSpanShoulder: Double = 1.9
    /// NegPy `KNEE_REACH`: fraction of the distance from v* to the paper limit.
    public static let kneeReach: Double = 0.7
    public static let gradeContrastScale: Double = 2.9
    public static let zoneDensitySharpness: Double = 4
    public static let zoneDensityShadowOffset: Double = 0.75
    public static let zoneDensityHighlightOffset: Double = -0.40
    public static let midtoneCastMaxOffset: Double = 0.2
    public static let neutralAxisCurvMaxRatio: Double = 0.45
    public static let paperMidtoneGamma: Double = 0.05
    public static let paperGammaWidth: Double = 0.6
    public static let toeGradeStrength: Double = 0.15 * 0.35 / 0.90
    public static let shoulderGradeStrength: Double = 0.12
    public static let autoGradeTarget: Double = 0.85
    public static let autoGradeNominalRange: Double = 0.9
    public static let autoGradeNominalRatio: Double = 1.5
    public static let autoGradeStrength: Double = 0.4
    public static let autoGradeMaxOverfill: Double = 1.2
    public static let activityBlock: Int = 8
    public static let activityGateDensity: Double = 0.05
    public static let activityMinFraction: Double = 0.05
    public static let anchorTrimClip: Double = 5
    public static let anchorMeterBand: Double = 0.12
    public static let anchorMeterStrength: Double = 0.2
    public static let texturalRangeClip: Double = 10
    public static let shadowReachPercentile: Double = 99
    public static let shadowReachDensity: Double = 1.9
    public static let highlightHoldPercentile: Double = 2
    public static let highlightHoldDensity: Double = 0.10
    public static let highlightHoldMax: Double = 0.5
    public static let shadowHoldStrength: Double = 0.40
    public static let shadowHoldOvershoot: Double = 0.15
    public static let shadowHoldMax: Double = 0.3
    public static let cmyMaxDensity: Double = 0.2
    /// Adobe RGB (1998) luminance row.
    public static let lumaR: Double = 0.2974
    public static let lumaG: Double = 0.6273
    public static let lumaB: Double = 0.0753
    /// NegPy `BW_FILTER_WEIGHTS[NONE]`: pre-curve B&W collapse on normalized log channels.
    public static let bwCollapseWeights: (Double, Double, Double) = (0.31, 0.39, 0.30)
    public static let neutralAxisHighlightBand: (Double, Double) = (0.10, 0.30)
    public static let neutralAxisMidBand: (Double, Double) = (0.40, 0.60)
    public static let neutralAxisShadowBand: (Double, Double) = (0.72, 0.92)
    public static let neutralAxisChromaQuantile: Double = 0.30
    public static let neutralAxisChromaCap: Double = 0.29
    public static let neutralAxisFirstPassCap: Double = 0.55
    public static let neutralAxisMinPixels: Int = 64
    public static let neutralAxisConfidenceN0: Double = 256
    public static let neutralAxisAgreementDeadzone: Double = 0.10
    public static let neutralAxisAgreementScale: Double = 0.20
    public static let neutralAxisWidthDeadzone: Double = 0.15
    public static let neutralAxisWidthScale: Double = 0.30
    public static let neutralAxisFoliageChroma: Double = 0.03
    public static let neutralAxisFoliageHue: (Double, Double) = (-25.0, 80.0)
    public static let neutralAxisSkyChroma: Double = 0.06
    public static let neutralAxisSkyHue: (Double, Double) = (-150.0, -60.0)
}
