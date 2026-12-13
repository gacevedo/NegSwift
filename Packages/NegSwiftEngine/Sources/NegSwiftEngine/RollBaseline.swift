import Foundation

/// A roll/scene neutral axis in raw log (NegPy `pool_neutral_axis` shape): three bands of absolute
/// R/G/B log density, the pool's confidence, and the offset weight `blend_neutral_axis` gives a
/// frame's own midtone offset.
public struct PooledNeutralAxis: Sendable, Equatable {
    public var midtone: [Double]
    public var shadow: [Double]
    public var highlight: [Double]?
    public var confidence: Double
    public var weight: Double

    public init(midtone: [Double], shadow: [Double], highlight: [Double]?, confidence: Double, weight: Double) {
        self.midtone = midtone
        self.shadow = shadow
        self.highlight = highlight
        self.confidence = confidence
        self.weight = weight
    }

    /// NegPy `neutral_axis_tuple`: `[mid, shadow, highlight|null, confidence, weight?]`.
    static func parse(_ value: Any?) -> PooledNeutralAxis? {
        guard let items = value as? [Any], items.count >= 4,
              let mid = RollBaselineConfig.triple(items[0]),
              let shadow = RollBaselineConfig.triple(items[1]),
              let confidence = PrintConfig.doubleValue(items[3])
        else { return nil }
        let weight = items.count > 4 ? PrintConfig.doubleValue(items[4]) ?? 0 : 0
        return PooledNeutralAxis(
            midtone: mid,
            shadow: shadow,
            highlight: RollBaselineConfig.triple(items[2]),
            confidence: confidence,
            weight: weight
        )
    }

    var refs: NeutralAxisRefs {
        NeutralAxisRefs(
            midtone: (midtone[0], midtone[1], midtone[2]),
            shadow: (shadow[0], shadow[1], shadow[2]),
            highlight: highlight.map { ($0[0], $0[1], $0[2]) },
            confidence: confidence
        )
    }

    var cacheKey: String {
        let hl = highlight.map { "\($0)" } ?? "-"
        return "\(midtone)\(shadow)\(hl)\(confidence),\(weight)"
    }
}

/// Bounds keys a NegPy desktop sidecar carries for Roll Analysis and manual D-min/D-max
/// (`ProcessConfig`). NegSwift applies them; it does not compute a roll baseline.
public struct RollBaselineConfig: Sendable, Equatable {
    public var useLumaAverage = false
    public var useColorAverage = false
    public var lockedFloors: [Double] = [0, 0, 0]
    public var lockedCeils: [Double] = [0, 0, 0]
    public var useCastAverage = false
    public var lockedNeutralAxis: PooledNeutralAxis?
    /// Per-channel floors override (`manual_dmax`).
    public var manualDmax: [Double]?
    /// Per-channel ceils override (`manual_dmin`).
    public var manualDmin: [Double]?

    public init(
        useLumaAverage: Bool = false,
        useColorAverage: Bool = false,
        lockedFloors: [Double] = [0, 0, 0],
        lockedCeils: [Double] = [0, 0, 0],
        useCastAverage: Bool = false
    ) {
        self.useLumaAverage = useLumaAverage
        self.useColorAverage = useColorAverage
        self.lockedFloors = lockedFloors
        self.lockedCeils = lockedCeils
        self.useCastAverage = useCastAverage
    }

    /// NegPy `is_locked_initialized`.
    public var isLockedInitialized: Bool { lockedFloors.contains { $0 != 0 } }

    var lockedBounds: LogNegativeBounds {
        LogNegativeBounds(
            floors: (lockedFloors[0], lockedFloors[1], lockedFloors[2]),
            ceils: (lockedCeils[0], lockedCeils[1], lockedCeils[2])
        )
    }

    /// NegPy `pooled_neutral_axis`: Cast average is Color Negative only.
    public func pooledNeutralAxis(for mode: FilmProcessMode) -> PooledNeutralAxis? {
        guard useCastAverage, mode == .colorNegative else { return nil }
        return lockedNeutralAxis
    }

    public static func fromFlat(_ flat: [String: Any]) -> RollBaselineConfig {
        var roll = RollBaselineConfig()
        roll.merge(flat)
        return roll
    }

    mutating func merge(_ flat: [String: Any]) {
        if let v = PrintConfig.boolValue(flat["use_luma_average"]) { useLumaAverage = v }
        if let v = PrintConfig.boolValue(flat["use_color_average"]) { useColorAverage = v }
        if let v = Self.triple(flat["locked_floors"]) { lockedFloors = v }
        if let v = Self.triple(flat["locked_ceils"]) { lockedCeils = v }
        if let v = PrintConfig.boolValue(flat["use_cast_average"]) { useCastAverage = v }
        if flat.keys.contains("locked_neutral_axis") { lockedNeutralAxis = PooledNeutralAxis.parse(flat["locked_neutral_axis"]) }
        if flat.keys.contains("manual_dmax") { manualDmax = Self.triple(flat["manual_dmax"]) }
        if flat.keys.contains("manual_dmin") { manualDmin = Self.triple(flat["manual_dmin"]) }
    }

    static func triple(_ value: Any?) -> [Double]? {
        guard let items = value as? [Any], items.count == 3 else { return nil }
        let nums = items.compactMap { PrintConfig.doubleValue($0) }
        return nums.count == 3 ? nums : nil
    }

    var cacheKey: String {
        [
            useLumaAverage ? "1" : "0",
            useColorAverage ? "1" : "0",
            "\(lockedFloors)",
            "\(lockedCeils)",
            useCastAverage ? "1" : "0",
            lockedNeutralAxis?.cacheKey ?? "-",
            manualDmax.map { "\($0)" } ?? "-",
            manualDmin.map { "\($0)" } ?? "-",
        ].joined(separator: ",")
    }
}

/// `final` renders and meters the neutral axis and luma range; `anchor` is what the anchor,
/// shadow and highlight meters read (NegPy `luma_source_bounds`).
public struct ResolvedBounds: Sendable {
    public var final: LogNegativeBounds
    public var anchor: LogNegativeBounds
}

/// Bounds selection and Cast average from NegPy `normalization.py` (M18). Selection only:
/// Roll Analysis and pooling stay in NegPy desktop.
public enum RollBaseline: Sendable {
    /// NegPy `resolve_bounds_detailed` + `luma_source_bounds`. `analyze` runs only when needed.
    public static func resolveBounds(
        _ roll: RollBaselineConfig,
        analyze: () -> LogNegativeBounds
    ) -> ResolvedBounds {
        let rollLuma = roll.useLumaAverage && roll.isLockedInitialized
        let rollColor = roll.useColorAverage && roll.isLockedInitialized
        let locked = roll.lockedBounds
        if rollLuma && rollColor {
            return ResolvedBounds(final: locked, anchor: locked)
        }
        var base = analyze()
        if let dmax = roll.manualDmax { base.floors = (dmax[0], dmax[1], dmax[2]) }
        if let dmin = roll.manualDmin { base.ceils = (dmin[0], dmin[1], dmin[2]) }
        let lumaSource = rollLuma ? locked : base
        let final = mixLumaColor(luma: lumaSource, color: rollColor ? locked : base)
        return ResolvedBounds(final: final, anchor: lumaSource)
    }

    /// Per-frame analysis on `config`'s meter region, then ``resolveBounds(_:analyze:)``.
    /// `config` is already metering-remapped.
    public static func resolveBounds(
        linear: LinearRGBBuffer,
        processMode: FilmProcessMode,
        config: PrintConfig
    ) -> ResolvedBounds {
        resolveBounds(config.roll) {
            let region = config.resolvedAnalysisRegion()
            return LogNormalization.analyzeBounds(
                linear: linear,
                processMode: processMode,
                analysisBuffer: region.buffer,
                analysisRect: region.rect,
                cropOffsetPx: region.cropOffsetPx
            )
        }
    }

    /// NegPy `mix_luma_color_bounds`: the color source's per-channel shape, shifted so its
    /// luma-weighted centre and range match the luma source.
    public static func mixLumaColor(luma: LogNegativeBounds, color: LogNegativeBounds) -> LogNegativeBounds {
        let w = (ExposureConstants.lumaR, ExposureConstants.lumaG, ExposureConstants.lumaB)
        func centre(_ b: LogNegativeBounds) -> Double {
            w.0 * (b.floors.0 + b.ceils.0) / 2 + w.1 * (b.floors.1 + b.ceils.1) / 2 + w.2 * (b.floors.2 + b.ceils.2) / 2
        }
        func range(_ b: LogNegativeBounds) -> Double {
            w.0 * (b.ceils.0 - b.floors.0) + w.1 * (b.ceils.1 - b.floors.1) + w.2 * (b.ceils.2 - b.floors.2)
        }
        let dC = centre(luma) - centre(color)
        let dR = range(luma) - range(color)
        let df = dC - dR / 2
        let dc = dC + dR / 2
        return LogNegativeBounds(
            floors: (color.floors.0 + df, color.floors.1 + df, color.floors.2 + df),
            ceils: (color.ceils.0 + dc, color.ceils.1 + dc, color.ceils.2 + dc)
        )
    }

    public struct CurveResiduals: Sendable {
        public var mid: (r: Double, b: Double)
        public var shadow: (r: Double, b: Double)
    }

    /// NegPy `_axis_curve_residuals`: (mid, shadow) × (R, B) distance of `axis` from the pooled
    /// R/B-vs-G curve (exact polynomial through its 2–3 bands), read at the axis's own green.
    public static func axisCurveResiduals(_ axis: NeutralAxisRefs, pooled: PooledNeutralAxis) -> CurveResiduals {
        let bands = [pooled.midtone, pooled.shadow, pooled.highlight].compactMap { $0 }
        let g = bands.map { $0[1] }
        let spread = (g.max() ?? 0) - (g.min() ?? 0)
        func fit(_ ch: Int, at x: Double) -> Double {
            guard spread > 1e-6 else { return bands[0][ch] - bands[0][1] + x }
            // np.polyfit at degree n-1 through n points is the interpolating polynomial.
            var sum = 0.0
            for i in bands.indices {
                var term = bands[i][ch]
                for j in bands.indices where j != i {
                    term *= (x - g[j]) / (g[i] - g[j])
                }
                sum += term
            }
            return sum
        }
        func row(_ refs: (Double, Double, Double)) -> (r: Double, b: Double) {
            (refs.0 - fit(0, at: refs.1), refs.2 - fit(2, at: refs.1))
        }
        return CurveResiduals(mid: row(axis.midtone), shadow: row(axis.shadow))
    }

    static let castHueDegrees: [Double] = [-180, -120, -90, -30, 0, 30, 100, 140, 180]
    static let castHueStrengths: [Double] = [0.3, 0.3, 0.6, 0.6, 0.0, 0.0, 1.0, 1.0, 0.3]

    /// NegPy `_cast_hue_strength` (Frontier cast-hue table), piecewise linear in hue.
    public static func castHueStrength(dr: Double, db: Double) -> Double {
        let hue = atan2(0.5 * dr - db, -0.5 * 3.0.squareRoot() * dr) * 180 / .pi
        let xs = castHueDegrees
        let ys = castHueStrengths
        if hue <= xs[0] { return ys[0] }
        for i in 1..<xs.count where hue <= xs[i] {
            let t = (hue - xs[i - 1]) / (xs[i] - xs[i - 1])
            return ys[i - 1] + t * (ys[i] - ys[i - 1])
        }
        return ys[ys.count - 1]
    }

    /// NegPy `blend_neutral_axis`: the pooled axis shifted by this frame's own midtone offset,
    /// scaled by the pool weight, the frame's confidence and the offset's cast-hue strength.
    public static func blend(own: NeutralAxisRefs?, pooled: PooledNeutralAxis) -> NeutralAxisRefs {
        let base = pooled.refs
        guard let own else { return base }
        var k = pooled.weight * own.confidence
        guard k > 0 else { return base }
        let off = axisCurveResiduals(own, pooled: pooled).mid
        k *= castHueStrength(dr: off.r, db: off.b)
        func shift(_ b: (Double, Double, Double)) -> (Double, Double, Double) {
            (b.0 + k * off.r, b.1, b.2 + k * off.b)
        }
        return NeutralAxisRefs(
            midtone: shift(base.midtone),
            shadow: shift(base.shadow),
            highlight: base.highlight.map(shift),
            confidence: base.confidence
        )
    }
}
