import Foundation

/// NegPy `features/geometry/skew.py` (Square First), rotation only: the Fine Rotation that levels
/// the film and gate edges, never the picture. Lite has no keystone, so Tilt and Swing are not fitted.
/// Edge sampling and the RANSAC fit mirror `negpy_core/src/skew.rs`.
public enum FrameSkew: Sendable {
    /// Holder skew beyond this is a frame put in sideways or a picture edge, not a tilt.
    static let maxSkewDegrees = 10.0
    /// A line that disagrees with the rest by more than this after the solve is not the frame.
    static let maxLineResidual = 0.15
    /// Opposite edges this close together cannot pin the frame.
    static let minPairSeparation = 0.3
    static let trustedConfidence = 0.5
    static let fineRotationLimit = 45.0

    /// NegPy draws starts from LSD segment angles. Here the fit starts square and again from the angle
    /// it finds; these starts are only tried when that finds no trusted frame.
    static let sweepStarts: [Double] = [2.5, -2.5, 5, -5, 7.5, -7.5, 10, -10]
    /// A sweep fit must land on itself when fitted again from its own angle; picture lines do not.
    static let sweepAgreement = 0.25

    public struct Measurement: Sendable, Equatable {
        /// Adds to any rotation already in the measured image.
        public var fineRotation: Double
        public var confidence: Double
        public var residual: Double
        public var lineCount: Int
        public var fromFilmBox: Bool
        public var hasOppositePair: Bool
    }

    struct EdgeLine: Equatable {
        var p1: (Double, Double)
        var p2: (Double, Double)
        var horizontal: Bool
        var inlierFraction: Double
        var rms: Double
        /// A fit of the same side from the other box, used if the residual check drops this one.
        var alternates: [EdgeLine] = []

        var length: Double { hypot(p2.0 - p1.0, p2.1 - p1.1) }

        static func == (lhs: EdgeLine, rhs: EdgeLine) -> Bool {
            lhs.p1 == rhs.p1 && lhs.p2 == rhs.p2 && lhs.horizontal == rhs.horizontal
        }
    }

    /// NegPy `squared_geometry`: the absolute Fine Rotation read off the frame with its fine rotation
    /// zeroed (quarter turns and flips kept), or nil when the edges are not trusted.
    public static func squaredFineRotation(_ source: LinearRGBBuffer, config: PrintConfig) -> Float? {
        let (small, _) = Autocrop.normalizeDetectionInput(source, detectRes: Autocrop.detectResolution)
        let base = small.oriented(
            rotation: config.rotation,
            flipHorizontal: config.flipHorizontal,
            flipVertical: config.flipVertical,
            fineRotation: 0
        )
        guard let skew = trustedFrameSkew(base) else { return nil }
        return Float(min(max(skew.fineRotation, -fineRotationLimit), fineRotationLimit))
    }

    /// NegPy `trusted_frame_skew`: a lone edge or a fit with no film box can level picture content.
    public static func trustedFrameSkew(_ image: LinearRGBBuffer) -> Measurement? {
        guard let skew = measureFrameSkew(image), isTrusted(skew) else { return nil }
        return skew
    }

    /// NegPy `measure_frame_skew`: the best fit over the start angles, by confidence (every fit here is boxed).
    public static func measureFrameSkew(_ image: LinearRGBBuffer) -> Measurement? {
        let (det, _) = Autocrop.normalizeDetectionInput(image, detectRes: Autocrop.detectResolution)
        if det.width < 16 || det.height < 16 { return nil }
        func better(_ a: Measurement?, _ b: Measurement?) -> Measurement? {
            guard let b else { return a }
            guard let a else { return b }
            return b.confidence > a.confidence ? b : a
        }
        func refit(_ found: Measurement?) -> Measurement? {
            guard let found, abs(found.fineRotation) > 0.5 else { return nil }
            return measure(det, coarse: found.fineRotation)
        }

        let square = measure(det, coarse: 0)
        let best = better(square, refit(square))
        if let best, isTrusted(best) { return best }
        // An opposite pair near square is a level frame the gate rejected; turning further would fit picture.
        if let best, best.hasOppositePair { return best }

        var accepted: Measurement?
        for start in sweepStarts {
            guard let found = measure(det, coarse: start), isTrusted(found) else { continue }
            guard let again = measure(det, coarse: found.fineRotation),
                  isTrusted(again),
                  abs(again.fineRotation - found.fineRotation) <= sweepAgreement
            else { continue }
            accepted = better(accepted, again)
            if again.confidence >= 0.8 { break }
        }
        return accepted ?? best
    }

    static func isTrusted(_ skew: Measurement) -> Bool {
        skew.hasOppositePair && skew.fromFilmBox && skew.confidence >= trustedConfidence
    }

    /// NegPy `_measure_from`, film-box branch: fit on the image turned by `coarse`, solve unturned.
    static func measure(_ det: LinearRGBBuffer, coarse: Double) -> Measurement? {
        let w = det.width
        let h = det.height
        let rotated = abs(coarse) > 1e-4 ? det.fineRotated(degrees: Float(coarse)) : det
        let rotLum = Autocrop.detectionLuma(rotated)
        let found = frameLines(lum: rotLum, image: rotated)
        if found.isEmpty { return nil }
        var lines = found.map { line in
            var out = unrotate(line, angle: coarse, width: w, height: h)
            out.alternates = line.alternates.map { unrotate($0, angle: coarse, width: w, height: h) }
            return out
        }

        var angle = 0.0
        var residual: [Double] = []
        while true {
            (angle, residual) = solveRotation(lines, width: w, height: h)
            guard let worst = residual.indices.max(by: { abs(residual[$0]) < abs(residual[$1]) }) else { return nil }
            if abs(residual[worst]) <= maxLineResidual { break }
            if !lines[worst].alternates.isEmpty {
                var next = lines[worst].alternates.removeFirst()
                next.alternates = lines[worst].alternates
                lines[worst] = next
                continue
            }
            if lines.count <= 2 { break }
            lines.remove(at: worst)
        }
        if abs(angle) > maxSkewDegrees { return nil }
        let rms = (residual.reduce(0) { $0 + $1 * $1 } / Double(residual.count)).squareRoot()
        let support = min(1.0, lines.reduce(0) { $0 + $1.length } / (2.0 * Double(w + h)))
        let agreement = min(max(1.0 - rms / maxLineResidual, 0), 1)
        let count = min(1.0, Double(lines.count) / 4.0)
        let confidence = min(max(0.45 * support + 0.35 * agreement + 0.20 * count, 0), 1)
        let opposite = pairSpread(lines, horizontal: true, extent: h) >= minPairSeparation
            || pairSpread(lines, horizontal: false, extent: w) >= minPairSeparation
        return Measurement(
            fineRotation: angle,
            confidence: confidence,
            residual: rms,
            lineCount: lines.count,
            fromFilmBox: true,
            hasOppositePair: opposite
        )
    }

    /// NegPy `_frame_lines`: film-edge and gate-edge lines on an image already turned near square.
    static func frameLines(lum: [Float], image: LinearRGBBuffer) -> [EdgeLine] {
        let h = image.height
        let w = image.width
        var boxes: [(film: Bool, roi: PixelROI)] = []
        let film = filmBox(lum: lum, image: image)
        if let film { boxes.append((true, film)) }
        let outer = film ?? PixelROI(y1: 0, y2: h, x1: 0, x2: w)
        let gate = Autocrop.refineROIToImage(image, filmROI: outer, lum: lum).roi
        if gate != outer { boxes.append((false, gate)) }

        var lines: [EdgeLine] = []
        var seen: [(Bool, Double)] = []
        for box in boxes {
            let r = box.roi
            // A film side on the canvas border is a strip running past the capture.
            let rows = !box.film || offBorder(r.y1, r.y2, extent: h)
            let cols = !box.film || offBorder(r.x1, r.x2, extent: w)
            let sides: [(Bool, Int, Int, Int, Int, Bool)] = [
                (true, r.y1, r.x1, r.x2, -1, rows),
                (true, r.y2, r.x1, r.x2, 1, rows),
                (false, r.x1, r.y1, r.y2, -1, cols),
                (false, r.x2, r.y1, r.y2, 1, cols),
            ]
            for (horizontal, at, start, stop, outward, fit) in sides {
                if !fit { continue }
                let claimed = seen.firstIndex { $0.0 == horizontal && abs($0.1 - Double(at)) < 4 }
                guard let line = fitSide(
                    lum: lum,
                    width: w,
                    height: h,
                    horizontal: horizontal,
                    at: Double(at),
                    start: Double(start),
                    stop: Double(stop),
                    outward: outward
                ) else { continue }
                let placed = linePosition(line)
                // A film and a gate side can land on the same edge; count it once, keep the other fit as a fallback.
                if let index = claimed ?? seen.firstIndex(where: { $0.0 == horizontal && abs($0.1 - placed) < 4 }) {
                    lines[index].alternates.append(line)
                    continue
                }
                lines.append(line)
                seen.append((horizontal, placed))
            }
        }
        return lines
    }

    /// The outer film box. NegPy's consensus detector finds boxes the lite detector misses, so a miss
    /// falls back to the threshold box autocrop uses (trimmed of opaque holder), when that box is real.
    static func filmBox(lum: [Float], image: LinearRGBBuffer) -> PixelROI? {
        if let found = Autocrop.detectFilmBounds(image, lum: lum) { return found }
        let w = image.width
        let h = image.height
        let threshold = Autocrop.thresholdAutocropCoords(image)
        let trimmed = Autocrop.trimOpaqueBorder(lum: lum, width: w, height: h, roi: threshold)
        if trimmed == PixelROI(y1: 0, y2: h, x1: 0, x2: w) { return nil }
        return Autocrop.filmBoxCoversEnough(width: w, height: h, roi: trimmed) ? trimmed : nil
    }

    static func offBorder(_ lo: Int, _ hi: Int, extent: Int) -> Bool {
        lo >= 2 && hi <= extent - 3
    }

    static func linePosition(_ line: EdgeLine) -> Double {
        line.horizontal ? 0.5 * (line.p1.1 + line.p2.1) : 0.5 * (line.p1.0 + line.p2.0)
    }

    static func pairSpread(_ lines: [EdgeLine], horizontal: Bool, extent: Int) -> Double {
        let pos = lines.filter { $0.horizontal == horizontal }.map(linePosition)
        guard pos.count >= 2, let lo = pos.min(), let hi = pos.max() else { return 0 }
        return (hi - lo) / Double(extent)
    }

    // MARK: - Rotation

    /// cv2 `getRotationMatrix2D(center, angle, 1)` applied to a point (forward map).
    static func rotate(_ p: (Double, Double), angle: Double, width: Int, height: Int) -> (Double, Double) {
        let theta = angle * Double.pi / 180
        let a = cos(theta)
        let b = sin(theta)
        let cx = Double(width) / 2
        let cy = Double(height) / 2
        return (
            a * p.0 + b * p.1 + (1 - a) * cx - b * cy,
            -b * p.0 + a * p.1 + b * cx + (1 - a) * cy
        )
    }

    static func unrotate(_ line: EdgeLine, angle: Double, width: Int, height: Int) -> EdgeLine {
        var out = line
        out.p1 = rotate(line.p1, angle: -angle, width: width, height: height)
        out.p2 = rotate(line.p2, angle: -angle, width: width, height: height)
        return out
    }

    /// Each line's angle off its axis after a fine rotation of `angle` degrees.
    static func lineAngles(_ lines: [EdgeLine], angle: Double, width: Int, height: Int) -> [Double] {
        lines.map { line in
            let a = rotate(line.p1, angle: angle, width: width, height: height)
            let b = rotate(line.p2, angle: angle, width: width, height: height)
            let dx = b.0 - a.0
            let dy = b.1 - a.1
            let radians = line.horizontal ? atan2(dy, dx) : -atan2(dx, dy)
            return radians * 180 / Double.pi
        }
    }

    /// NegPy `_solve` with keystone off: weighted Gauss-Newton on the rotation alone.
    static func solveRotation(_ lines: [EdgeLine], width: Int, height: Int) -> (Double, [Double]) {
        let weights = lines.map { ($0.length * $0.inlierFraction).squareRoot() }
        var param = 0.0
        for _ in 0..<12 {
            let r = zip(lineAngles(lines, angle: param, width: width, height: height), weights).map(*)
            let stepped = zip(lineAngles(lines, angle: param + 1e-3, width: width, height: height), weights).map(*)
            let jac = zip(stepped, r).map { ($0 - $1) / 1e-3 }
            let jj = jac.reduce(0) { $0 + $1 * $1 }
            let delta = jj > 0 ? -zip(jac, r).reduce(0) { $0 + $1.0 * $1.1 } / jj : 0
            param = min(max(param + delta, -fineRotationLimit), fineRotationLimit)
            if abs(delta) < 1e-6 { break }
        }
        return (param, lineAngles(lines, angle: param, width: width, height: height))
    }

    // MARK: - Edge sampling (negpy_core skew.rs)

    static let boxTolerance = 0.02
    static let boxTolerancePx = 16.0
    static let minLineSpan = 0.25
    /// Admits the bow a scanning lens or film curl puts on a frame edge; its chord stays level.
    static let maxLineRMS = 2.0
    static let minInlierFraction = 0.5

    /// `fit_side`: the edge running along one axis near `at`, between `start` and `stop`.
    /// `outward` is the sign of the box's outside across the axis, or 0 when `at` is the edge itself.
    static func fitSide(
        lum: [Float],
        width imageW: Int,
        height imageH: Int,
        horizontal: Bool,
        at: Double,
        start: Double,
        stop: Double,
        outward: Int
    ) -> EdgeLine? {
        let (h, w) = horizontal ? (imageH, imageW) : (imageW, imageH)
        let length = stop - start
        if length < minLineSpan * Double(w) || !(at >= 2 && at <= Double(h) - 3) { return nil }
        let num = Int(min(240, max(24, length / 4)))
        let first = start + 0.1 * length
        let last = stop - 0.1 * length
        let step = (last - first) / Double(num - 1)
        var stations = (0..<num).map { Double($0) * step + first }
        stations[num - 1] = last

        let inside = max(10, 0.035 * Double(max(h, w)))
        let outside = outward == 0 ? inside : max(boxTolerancePx, boxTolerance * Double(h))
        let center = at + 0.5 * Double(outward) * (outside - inside)
        let half = 0.5 * (inside + outside)
        let coarse = sample(
            lum, width: imageW, height: imageH, horizontal: horizontal,
            stations: stations, centers: [Double](repeating: center, count: num), half: half, nearest: false
        )
        guard var (slope, intercept) = ransacLine(coarse.xs, coarse.ys, expected: at, half: half, span: length) else {
            return nil
        }
        let centers = stations.map { slope * $0 + intercept }
        let (xs, ys) = sample(
            lum, width: imageW, height: imageH, horizontal: horizontal,
            stations: stations, centers: centers, half: max(6, 0.3 * inside), nearest: true
        )
        if xs.count < 12 { return nil }
        var keep = [Bool](repeating: true, count: xs.count)
        for _ in 0..<8 {
            let kept = xs.indices.filter { keep[$0] }
            (slope, intercept) = polyfit1(kept.map { xs[$0] }, kept.map { ys[$0] })
            let res = xs.indices.map { ys[$0] - (slope * xs[$0] + intercept) }
            let keptRes = kept.map { res[$0] }
            let med = medianF64(keptRes)
            let mad = 1.4826 * medianF64(keptRes.map { abs($0 - med) })
            let bar = max(1, 2.5 * mad)
            let next = res.map { abs($0) <= bar }
            if next.filter({ $0 }).count < 12 || next == keep { break }
            keep = next
        }
        let kept = xs.indices.filter { keep[$0] }
        let inliers = Double(kept.count) / Double(num)
        let sq = kept.reduce(0.0) { acc, i in
            let e = ys[i] - (slope * xs[i] + intercept)
            return acc + e * e
        }
        let rms = (sq / Double(kept.count)).squareRoot()
        if inliers < minInlierFraction || rms > maxLineRMS { return nil }
        let x1 = kept.map { xs[$0] }.min() ?? 0
        let x2 = kept.map { xs[$0] }.max() ?? 0
        if x2 - x1 < minLineSpan * Double(w) { return nil }
        let y1 = slope * x1 + intercept
        let y2 = slope * x2 + intercept
        return EdgeLine(
            p1: horizontal ? (x1, y1) : (y1, x1),
            p2: horizontal ? (x2, y2) : (y2, x2),
            horizontal: horizontal,
            inlierFraction: inliers,
            rms: rms
        )
    }

    /// `sample`: per station, the peaks of the 3-wide mean profile within `half` of its center,
    /// or only the one nearest the center.
    static func sample(
        _ img: [Float],
        width: Int,
        height: Int,
        horizontal: Bool,
        stations: [Double],
        centers: [Double],
        half: Double,
        nearest: Bool
    ) -> (xs: [Double], ys: [Double]) {
        let (vh, vw) = horizontal ? (height, width) : (width, height)
        func at(_ r: Int, _ c: Int) -> Float {
            horizontal ? img[r * width + c] : img[c * width + r]
        }
        var xs: [Double] = []
        var ys: [Double] = []
        for (x, c) in zip(stations, centers) {
            let x0 = Int(x.rounded(.toNearestOrEven))
            let lo = max(Int((c - half).rounded(.down)), 0)
            let hi = min(Int((c + half).rounded(.up)) + 1, vh)
            if hi - lo < 5 || x0 < 1 || x0 > vw - 2 { continue }
            let profile: [Float] = (lo..<hi).map { r in
                (at(r, x0 - 1) + at(r, x0) + at(r, x0 + 1)) / 3
            }
            var peaks = profilePeaks(profile)
            if nearest, !peaks.isEmpty {
                let want = c - Double(lo)
                var bi = 0
                var bd = Double.infinity
                for (i, p) in peaks.enumerated() where abs(p - want) < bd {
                    bi = i
                    bd = abs(p - want)
                }
                peaks = [peaks[bi]]
            }
            for p in peaks {
                xs.append(x)
                ys.append(Double(lo) + p)
            }
        }
        return (xs, ys)
    }

    /// `_profile_peaks`: subpixel positions of the strong gradient steps after a sigma-1 Gaussian
    /// (reflect-101) and `np.gradient`.
    static func profilePeaks(_ profile: [Float]) -> [Double] {
        let n = profile.count
        if n < 5 { return [] }
        let kernel = gaussianKernel9
        var blur = [Float](repeating: 0, count: n)
        for i in 0..<n {
            var acc: Float = 0
            for k in 0..<9 {
                acc += kernel[k] * profile[reflect101(i + k - 4, n)]
            }
            blur[i] = acc
        }
        var grad = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let g: Float = i == 0 ? blur[1] - blur[0]
                : i == n - 1 ? blur[n - 1] - blur[n - 2]
                : (blur[i + 1] - blur[i - 1]) / 2
            grad[i] = abs(g)
        }
        let peak = Double(grad.max() ?? 0)
        let sorted = grad.sorted()
        let median = n % 2 == 1 ? sorted[n / 2] : (sorted[n / 2 - 1] + sorted[n / 2]) / 2
        if peak <= 3.0 * Double(median) + 1e-6 { return [] }
        let bar = Float(0.4 * peak)
        let tiny = Float(1e-9)
        var out: [Double] = []
        for i in 1..<(n - 1) where grad[i] >= grad[i - 1] && grad[i] > grad[i + 1] && grad[i] >= bar {
            let a = grad[i - 1]
            let b = grad[i]
            let c = grad[i + 1]
            let denom = a - 2 * b + c
            let frac: Float = abs(denom) > tiny ? 0.5 * (a - c) / denom : 0
            out.append(Double(i) + Double(frac))
        }
        return out
    }

    /// cv2 `getGaussianKernel(9, 1.0)`.
    static let gaussianKernel9: [Float] = {
        let raw = (0..<9).map { exp(-Double(($0 - 4) * ($0 - 4)) / 2) }
        let sum = raw.reduce(0, +)
        return raw.map { Float($0 / sum) }
    }()

    static func reflect101(_ i: Int, _ n: Int) -> Int {
        if n == 1 { return 0 }
        var j = i
        while j < 0 || j >= n {
            j = j < 0 ? -j : 2 * n - 2 - j
        }
        return j
    }

    /// `_ransac_line`: the straight run of peaks with the most distinct stations, preferring one near `expected`.
    static func ransacLine(_ xs: [Double], _ ys: [Double], expected: Double, half: Double, span: Double) -> (Double, Double)? {
        let n = xs.count
        if n < 12 { return nil }
        var rng = PCG64()
        let draws = (0..<600).map { _ in Int(rng.below(UInt32(n))) }
        let maxSlope = tan(4.0 * Double.pi / 180)
        let midX = 0.5 * ((xs.min() ?? 0) + (xs.max() ?? 0))
        var best: (score: Double, inlier: [Bool], stations: Int)?
        for k in 0..<300 {
            let a = draws[k]
            let b = draws[300 + k]
            if abs(xs[a] - xs[b]) < 0.3 * span { continue }
            let slope = (ys[b] - ys[a]) / (xs[b] - xs[a])
            if abs(slope) > maxSlope { continue }
            let intercept = ys[a] - slope * xs[a]
            let inlier = (0..<n).map { abs(ys[$0] - (slope * xs[$0] + intercept)) <= 1.5 }
            let stations = Set((0..<n).filter { inlier[$0] }.map { xs[$0] }).count
            let mid = slope * midX + intercept
            let score = Double(stations) * (1 - 0.5 * min(abs(mid - expected) / half, 1))
            if best == nil || score > best!.score {
                best = (score, inlier, stations)
            }
        }
        guard let best, best.stations >= 12 else { return nil }
        let picked = (0..<n).filter { best.inlier[$0] }
        return polyfit1(picked.map { xs[$0] }, picked.map { ys[$0] })
    }

    /// `y = slope * x + intercept` by centered sums.
    static func polyfit1(_ xs: [Double], _ ys: [Double]) -> (Double, Double) {
        let n = Double(xs.count)
        let mx = xs.reduce(0, +) / n
        let my = ys.reduce(0, +) / n
        var sxy = 0.0
        var sxx = 0.0
        for (x, y) in zip(xs, ys) {
            sxy += (x - mx) * (y - my)
            sxx += (x - mx) * (x - mx)
        }
        let slope = sxy / sxx
        return (slope, my - slope * mx)
    }

    static func medianF64(_ values: [Double]) -> Double {
        if values.isEmpty { return .nan }
        let s = values.sorted()
        let n = s.count
        return n % 2 == 1 ? s[n / 2] : 0.5 * (s[n / 2 - 1] + s[n / 2])
    }
}

/// NumPy PCG64 as `np.random.default_rng(0)` seeds it; `below(n)` is `integers(0, n)` for n < 2^32
/// (Lemire's bounded draw on the 32-bit halves of each 64-bit output).
struct PCG64 {
    private var stateHi: UInt64 = 0x1AA1_B534_5996_452D
    private var stateLo: UInt64 = 0x0958_5EB7_A695_61E3
    private let incHi: UInt64 = 0x418D_DADB_3AF7_1A82
    private let incLo: UInt64 = 0x5881_33BC_4478_73A9
    private static let multHi: UInt64 = 2_549_297_995_355_413_924
    private static let multLo: UInt64 = 4_865_540_595_714_422_341
    private var half: UInt32?

    mutating func nextU64() -> UInt64 {
        let product = stateLo.multipliedFullWidth(by: Self.multLo)
        var hi = product.high &+ stateLo &* Self.multHi &+ stateHi &* Self.multLo
        var lo = product.low
        let (sumLo, carry) = lo.addingReportingOverflow(incLo)
        lo = sumLo
        hi = hi &+ incHi &+ (carry ? 1 : 0)
        stateHi = hi
        stateLo = lo
        let value = hi ^ lo
        let rot = hi >> 58
        return rot == 0 ? value : (value >> rot) | (value << (64 - rot))
    }

    mutating func nextU32() -> UInt32 {
        if let v = half {
            half = nil
            return v
        }
        let v = nextU64()
        half = UInt32(truncatingIfNeeded: v >> 32)
        return UInt32(truncatingIfNeeded: v)
    }

    mutating func below(_ n: UInt32) -> UInt32 {
        let rng = n &- 1
        if rng == 0 { return 0 }
        if rng == UInt32.max { return nextU32() }
        let excl = UInt64(rng) + 1
        var m = UInt64(nextU32()) * excl
        var left = UInt32(truncatingIfNeeded: m)
        if UInt64(left) < excl {
            let threshold = UInt32((UInt64(UInt32.max - rng)) % excl)
            while left < threshold {
                m = UInt64(nextU32()) * excl
                left = UInt32(truncatingIfNeeded: m)
            }
        }
        return UInt32(truncatingIfNeeded: m >> 32)
    }
}
