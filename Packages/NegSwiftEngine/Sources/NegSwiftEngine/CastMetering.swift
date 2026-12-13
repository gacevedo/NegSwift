import Foundation

public struct NeutralAxisRefs: Sendable {
    public var midtone: (Double, Double, Double)
    public var shadow: (Double, Double, Double)
    public var highlight: (Double, Double, Double)?
    public var confidence: Double
}

/// Cast-removal meters from NegPy `normalization.py` (neutral axis).
public enum CastMetering: Sendable {
    public static func analysisGrid(
        linear: LinearRGBBuffer,
        analysisBuffer: Float,
        analysisRect: NormalizedCropRect? = nil,
        cropOffsetPx: Int = 0
    ) -> LinearRGBBuffer {
        var imgLog = LogNormalization.toLogDensity(linear)
        imgLog = imgLog.applyingAnalysis(buffer: analysisBuffer, rect: analysisRect, cropOffsetPx: cropOffsetPx)
        return LogNormalization.blockMedianGrid(imgLog)
    }

    public static func normalizeRefs(
        _ refs: (Double, Double, Double),
        bounds: LogNegativeBounds
    ) -> (Double, Double, Double) {
        func ch(_ r: Double, _ f: Double, _ c: Double) -> Double {
            var denom = c - f
            if abs(denom) < 1e-6 {
                denom = denom >= 0 ? 1e-6 : -1e-6
            }
            return (r - f) / denom
        }
        return (
            ch(refs.0, bounds.floors.0, bounds.ceils.0),
            ch(refs.1, bounds.floors.1, bounds.ceils.1),
            ch(refs.2, bounds.floors.2, bounds.ceils.2)
        )
    }

    /// Per-channel neutral axis (`meter.rs` `neutral_axis`): foliage/sky cells are dropped, then each
    /// band's lowest-chroma set gives green's median log plus the median R-G / B-G offsets.
    public static func measureNeutralAxis(
        grid: LinearRGBBuffer,
        bounds: LogNegativeBounds,
        excludeSubjects: Bool = true
    ) -> NeutralAxisRefs? {
        let normAll = LogNormalization.normalizeLogImage(grid, bounds: bounds)
        let total = grid.width * grid.height
        var nr: [Double] = []
        var ng: [Double] = []
        var nb: [Double] = []
        var logR: [Double] = []
        var logG: [Double] = []
        var logB: [Double] = []
        nr.reserveCapacity(total)
        ng.reserveCapacity(total)
        nb.reserveCapacity(total)
        logR.reserveCapacity(total)
        logG.reserveCapacity(total)
        logB.reserveCapacity(total)
        for i in 0..<total {
            let r = normAll.pixels[i * 3]
            let g = normAll.pixels[i * 3 + 1]
            let b = normAll.pixels[i * 3 + 2]
            if excludeSubjects, isSubject(r, g, b) {
                continue
            }
            nr.append(Double(r))
            ng.append(Double(g))
            nb.append(Double(b))
            logR.append(Double(grid.pixels[i * 3]))
            logG.append(Double(grid.pixels[i * 3 + 1]))
            logB.append(Double(grid.pixels[i * 3 + 2]))
        }
        let n = nr.count
        var luma = [Double](repeating: 0, count: n)
        var chroma = [Double](repeating: 0, count: n)
        for i in 0..<n {
            luma[i] = ExposureConstants.lumaR * nr[i] + ExposureConstants.lumaG * ng[i] + ExposureConstants.lumaB * nb[i]
            chroma[i] = rmsChroma(nr[i], ng[i], nb[i])
        }

        struct Band {
            var refs: (Double, Double, Double)
            var chroma: Double
            var count: Int
            var width: Double
        }

        func bandRefs(lo: Double, hi: Double, chromaVals: [Double], cap: Double) -> Band? {
            var bandIdx: [Int] = []
            for i in 0..<n where luma[i] >= lo && luma[i] <= hi {
                bandIdx.append(i)
            }
            if bandIdx.count < ExposureConstants.neutralAxisMinPixels {
                return nil
            }
            let bandChroma = bandIdx.map { chromaVals[$0] }
            let thr = LogNormalization.percentileFromSorted(bandChroma.sorted(), q: ExposureConstants.neutralAxisChromaQuantile * 100)
            var keep: [Int] = []
            var keptChroma: [Double] = []
            for (j, idx) in bandIdx.enumerated() where bandChroma[j] <= thr {
                keep.append(idx)
                keptChroma.append(bandChroma[j])
            }
            let near = keptChroma.isEmpty ? cap : median(keptChroma)
            if keep.count < ExposureConstants.neutralAxisMinPixels || near > cap {
                return nil
            }
            let green = median(keep.map { logG[$0] })
            let refs = (
                green + median(keep.map { logR[$0] - logG[$0] }),
                green,
                green + median(keep.map { logB[$0] - logG[$0] })
            )
            func widthOf(_ chan: [Double]) -> Double {
                let off = keep.map { chan[$0] - ng[$0] }.sorted()
                return LogNormalization.percentileFromSorted(off, q: 90)
                    - LogNormalization.percentileFromSorted(off, q: 10)
            }
            return Band(refs: refs, chroma: near, count: keep.count, width: max(widthOf(nr), widthOf(nb)))
        }

        let mb = ExposureConstants.neutralAxisMidBand
        let sb = ExposureConstants.neutralAxisShadowBand
        let hb = ExposureConstants.neutralAxisHighlightBand
        guard let mid1 = bandRefs(lo: mb.0, hi: mb.1, chromaVals: chroma, cap: ExposureConstants.neutralAxisFirstPassCap),
              let sh1 = bandRefs(lo: sb.0, hi: sb.1, chromaVals: chroma, cap: ExposureConstants.neutralAxisFirstPassCap)
        else {
            return nil
        }

        let nm = normalizeRefs(mid1.refs, bounds: bounds)
        let ns = normalizeRefs(sh1.refs, bounds: bounds)
        var gains: [(Double, Double)] = [(1, 0), (1, 0), (1, 0)]
        for ch in [0, 2] {
            let uM = ch == 0 ? nm.0 : nm.2
            let uS = ch == 0 ? ns.0 : ns.2
            let du = uM - uS
            if abs(du) < 1e-6 {
                gains[ch] = (1, nm.1 - uM)
            } else {
                let a = (nm.1 - ns.1) / du
                gains[ch] = (a, nm.1 - a * uM)
            }
        }
        var chroma2 = [Double](repeating: 0, count: n)
        for i in 0..<n {
            chroma2[i] = rmsChroma(gains[0].0 * nr[i] + gains[0].1, ng[i], gains[2].0 * nb[i] + gains[2].1)
        }

        let cap = ExposureConstants.neutralAxisChromaCap
        guard let mid = bandRefs(lo: mb.0, hi: mb.1, chromaVals: chroma2, cap: cap),
              let shadow = bandRefs(lo: sb.0, hi: sb.1, chromaVals: chroma2, cap: cap)
        else {
            return nil
        }
        let highlight = bandRefs(lo: hb.0, hi: hb.1, chromaVals: chroma2, cap: cap)

        let tight = min(max(1 - max(mid.chroma, shadow.chroma) / cap, 0), 1)
        let sizeTerm = Double(mid.count) / (Double(mid.count) + ExposureConstants.neutralAxisConfidenceN0)
        let dm = normalizeRefs(mid.refs, bounds: bounds)
        let ds = normalizeRefs(shadow.refs, bounds: bounds)
        let spread = max(abs((dm.0 - dm.1) - (ds.0 - ds.1)), abs((dm.2 - dm.1) - (ds.2 - ds.1)))
        let agree = 1 - min(max(spread - ExposureConstants.neutralAxisAgreementDeadzone, 0) / ExposureConstants.neutralAxisAgreementScale, 1)
        let width = max(mid.width, shadow.width)
        let single = 1 - min(max(width - ExposureConstants.neutralAxisWidthDeadzone, 0) / ExposureConstants.neutralAxisWidthScale, 1)
        let confidence = min(max(tight * sizeTerm * agree * single, 0), 1)
        return NeutralAxisRefs(
            midtone: mid.refs,
            shadow: shadow.refs,
            highlight: highlight?.refs,
            confidence: confidence
        )
    }

    /// Foliage or sky by hue and chroma of the offsets from green (`_subject_cells`).
    static func isSubject(_ r: Float, _ g: Float, _ b: Float) -> Bool {
        let dr = r - g
        let db = b - g
        let t = (dr + db) / 2
        let s = (dr - db) / 2
        let chroma = Float((Double(t) * Double(t) + Double(s) * Double(s)).squareRoot())
        let subjects: [(Float, Float, Float)] = [
            (
                Float(ExposureConstants.neutralAxisFoliageChroma),
                Float(ExposureConstants.neutralAxisFoliageHue.0),
                Float(ExposureConstants.neutralAxisFoliageHue.1)
            ),
            (
                Float(ExposureConstants.neutralAxisSkyChroma),
                Float(ExposureConstants.neutralAxisSkyHue.0),
                Float(ExposureConstants.neutralAxisSkyHue.1)
            ),
        ]
        if !subjects.contains(where: { chroma > $0.0 }) {
            return false
        }
        let hue = atan2(-s, t) * (180 / Float.pi)
        return subjects.contains { chroma > $0.0 && hue > $0.1 && hue < $0.2 }
    }

    public static func effectiveStrength(_ slider: Double, confidence: Double?) -> Double {
        if let confidence {
            return confidence * slider
        }
        return slider
    }

    private static func rmsChroma(_ r: Double, _ g: Double, _ b: Double) -> Double {
        sqrt(((r - g) * (r - g) + (g - b) * (g - b) + (r - b) * (r - b)) / 3)
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        let n = sorted.count
        guard n > 0 else { return 0 }
        if n % 2 == 1 {
            return sorted[n / 2]
        }
        return 0.5 * (sorted[n / 2 - 1] + sorted[n / 2])
    }
}
