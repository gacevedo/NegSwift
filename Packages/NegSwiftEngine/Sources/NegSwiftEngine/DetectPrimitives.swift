import Foundation

/// OpenCV primitives behind NegPy's film-bounds detector (`negpy_core` `contours.rs`, `shapes.rs`,
/// `morph.rs`, `gray.rs`, `filter.rs`). Ports keep OpenCV's integer and float32 arithmetic.
enum DetectPrimitives {
    typealias Point = (x: Int, y: Int)
    typealias PointF = (x: Float, y: Float)

    @inline(__always)
    static func pyRound(_ v: Double) -> Int {
        Int(v.rounded(.toNearestOrEven))
    }

    /// OpenCV `borderInterpolate` for `BORDER_REFLECT_101`.
    @inline(__always)
    static func reflect101(_ p: Int, _ n: Int) -> Int {
        if n == 1 { return 0 }
        var p = p
        while p < 0 || p >= n {
            p = p < 0 ? -p : 2 * n - 2 - p
        }
        return p
    }

    // MARK: - Gaussian blur (fixed-table kernels, sigma 0)

    /// `getGaussianKernelBitExact` for sigma <= 0 and an odd size up to 9.
    static func fixedGaussianKernel(_ n: Int) -> [Double] {
        switch n {
        case 1: return [1]
        case 3: return [0.25, 0.5, 0.25]
        case 5: return [0.0625, 0.25, 0.375, 0.25, 0.0625]
        case 7: return [0.03125, 0.109375, 0.21875, 0.28125, 0.21875, 0.109375, 0.03125]
        default:
            return [4, 13, 30, 51, 60, 51, 30, 13, 4].map { $0 / 256.0 }
        }
    }

    /// `cv2.GaussianBlur` of a float32 plane, square `ksize` from the fixed table, reflect-101 border.
    static func gaussianBlur(_ src: [Float], width w: Int, height h: Int, ksize: Int) -> [Float] {
        if ksize <= 1 || w == 0 || h == 0 { return src }
        let k = fixedGaussianKernel(ksize).map(Float.init)
        let r = ksize / 2
        var rows = [Float](repeating: 0, count: w * h)
        var out = [Float](repeating: 0, count: w * h)
        let xmap = (0..<(w + 2 * r)).map { reflect101($0 - r, w) }
        src.withUnsafeBufferPointer { sb in
            rows.withUnsafeMutableBufferPointer { db in
                let s = Shared(sb), d = Shared(db)
                DispatchQueue.concurrentPerform(iterations: h) { y in
                    let base = y * w
                    for x in 0..<w {
                        var acc: Float = 0
                        for j in 0..<ksize { acc += s[base + xmap[x + j]] * k[j] }
                        d[base + x] = acc
                    }
                }
            }
        }
        rows.withUnsafeBufferPointer { sb in
            out.withUnsafeMutableBufferPointer { db in
                let s = Shared(sb), d = Shared(db)
                DispatchQueue.concurrentPerform(iterations: h) { y in
                    var src = [Int](repeating: 0, count: ksize)
                    for j in 0..<ksize { src[j] = reflect101(y + j - r, h) * w }
                    for x in 0..<w {
                        var acc: Float = 0
                        for j in 0..<ksize { acc += s[src[j] + x] * k[j] }
                        d[y * w + x] = acc
                    }
                }
            }
        }
        return out
    }

    /// `getGaussianKernelFixedPoint_ED`: 8 fractional bits, centre tap makes the sum exactly 256.
    static func gaussianKernelU8(_ n: Int) -> [UInt32] {
        let k = fixedGaussianKernel(n)
        var out = [UInt32](repeating: 0, count: n)
        var err = 0.0
        var sum = 0
        for i in 0..<(n / 2) {
            let adj = k[i] * 256 + err
            let v = Int(adj.rounded(.toNearestOrEven))
            err = adj - Double(v)
            out[i] = UInt32(v)
            out[n - 1 - i] = UInt32(v)
            sum += v
        }
        out[n / 2] = UInt32(256 - 2 * sum)
        return out
    }

    /// `cv2.GaussianBlur` for uint8 (`GaussianBlurFixedPoint`), square fixed-table kernel, reflect-101.
    static func gaussianBlurU8(_ src: [UInt8], width w: Int, height h: Int, ksize: Int) -> [UInt8] {
        let k = gaussianKernelU8(ksize)
        let r = ksize / 2
        let xmap = (0..<(w + 2 * r)).map { reflect101($0 - r, w) }
        var rows = [UInt32](repeating: 0, count: w * h)
        var out = [UInt8](repeating: 0, count: w * h)
        src.withUnsafeBufferPointer { sb in
            rows.withUnsafeMutableBufferPointer { db in
                let s = Shared(sb), d = Shared(db)
                DispatchQueue.concurrentPerform(iterations: h) { y in
                    let base = y * w
                    for x in 0..<w {
                        var acc: UInt32 = 0
                        for j in 0..<ksize { acc += UInt32(s[base + xmap[x + j]]) * k[j] }
                        d[base + x] = acc
                    }
                }
            }
        }
        rows.withUnsafeBufferPointer { sb in
            out.withUnsafeMutableBufferPointer { db in
                let s = Shared(sb), d = Shared(db)
                DispatchQueue.concurrentPerform(iterations: h) { y in
                    var src = [Int](repeating: 0, count: ksize)
                    for j in 0..<ksize { src[j] = reflect101(y + j - r, h) * w }
                    for x in 0..<w {
                        var acc: UInt32 = 0
                        for j in 0..<ksize { acc += s[src[j] + x] * k[j] }
                        d[y * w + x] = UInt8(min((acc + (1 << 15)) >> 16, 255))
                    }
                }
            }
        }
        return out
    }

    // MARK: - Gray, threshold, Otsu

    /// `_normalize_to_uint8`: the 1st and 99th percentiles of all values stretched to 0...255, truncated.
    static func normalizeToUInt8(_ img: [Float]) -> [UInt8] {
        let finite = img.allSatisfy(\.isFinite) ? img : img.filter(\.isFinite)
        guard !finite.isEmpty else { return [UInt8](repeating: 0, count: img.count) }
        var p: [Float] = [0, 0]
        p.withUnsafeMutableBufferPointer { pb in
            let out = Shared(pb)
            DispatchQueue.concurrentPerform(iterations: 2) { i in
                out[i] = Autocrop.percentile(finite, i == 0 ? 1 : 99)
            }
        }
        let low = Double(p[0])
        var high = Double(p[1])
        if high <= low { high = low + 1 }
        let low32 = Float(low)
        let scale32 = Float(255.0 / (high - low))
        var out = [UInt8](repeating: 0, count: img.count)
        img.withUnsafeBufferPointer { s in
            out.withUnsafeMutableBufferPointer { d in
                for i in 0..<s.count where s[i].isFinite {
                    d[i] = UInt8(min(max((s[i] - low32) * scale32, 0), 255))
                }
            }
        }
        return out
    }

    /// `cv2.cvtColor(..., COLOR_BGR2GRAY)` of interleaved 3-channel uint8, channel order as given.
    static func bgrToGray(_ src: [UInt8], count n: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: n)
        for i in 0..<n {
            let v = UInt32(src[i * 3]) * 3735 + UInt32(src[i * 3 + 1]) * 19235 + UInt32(src[i * 3 + 2]) * 9798
            out[i] = UInt8((v + (1 << 14)) >> 15)
        }
        return out
    }

    /// `getThreshVal_Otsu` for uint8.
    static func otsuThreshold(_ src: [UInt8]) -> Double {
        var hist = [Int](repeating: 0, count: 256)
        for v in src { hist[Int(v)] += 1 }
        let scale = 1.0 / Double(src.count)
        var mu = 0.0
        for i in 0..<256 { mu += Double(i) * Double(hist[i]) }
        mu *= scale
        var mu1 = 0.0, q1 = 0.0, maxSigma = 0.0, maxVal = 0.0
        let eps = Double(Float.ulpOfOne)
        for i in 0..<256 {
            let p = Double(hist[i]) * scale
            mu1 *= q1
            q1 += p
            let q2 = 1 - q1
            if min(q1, q2) < eps || max(q1, q2) > 1 - eps { continue }
            mu1 = (mu1 + Double(i) * p) / q1
            let mu2 = (mu - q1 * mu1) / q2
            let sigma = q1 * q2 * (mu1 - mu2) * (mu1 - mu2)
            if sigma > maxSigma {
                maxSigma = sigma
                maxVal = Double(i)
            }
        }
        return maxVal
    }

    /// `cv2.threshold` THRESH_BINARY (or _INV) on uint8 against floor(thresh).
    static func thresholdBinary(_ src: [UInt8], thresh: Double, invert: Bool) -> [UInt8] {
        let t = Int(min(max(thresh.rounded(.down), -1), 255))
        return src.map { (Int($0) > t) != invert ? 255 : 0 }
    }

    // MARK: - Canny

    /// `cv2.Canny(src, low, high)`, aperture 3, L1 gradient.
    static func canny(_ src: [UInt8], width w: Int, height h: Int, low lowIn: Double, high highIn: Double) -> [UInt8] {
        let (lo, hi) = lowIn > highIn ? (highIn, lowIn) : (lowIn, highIn)
        let low = Int(lo.rounded(.down))
        let high = Int(hi.rounded(.down))
        let pw = w + 2
        var pad = [Int16](repeating: 0, count: (h + 2) * pw)
        for py in 0..<(h + 2) {
            let sy = min(max(py - 1, 0), h - 1)
            for px in 0..<pw {
                pad[py * pw + px] = Int16(src[sy * w + min(max(px - 1, 0), w - 1)])
            }
        }
        var dx = [Int16](repeating: 0, count: h * w)
        var dy = [Int16](repeating: 0, count: h * w)
        var mag = [Int16](repeating: 0, count: (h + 2) * pw)
        for y in 0..<h {
            let a = y * pw, b = (y + 1) * pw, c = (y + 2) * pw
            for x in 0..<w {
                let gx = (pad[a + x + 2] + 2 * pad[b + x + 2] + pad[c + x + 2]) - (pad[a + x] + 2 * pad[b + x] + pad[c + x])
                let gy = (pad[c + x] + 2 * pad[c + x + 1] + pad[c + x + 2]) - (pad[a + x] + 2 * pad[a + x + 1] + pad[a + x + 2])
                dx[y * w + x] = gx
                dy[y * w + x] = gy
                mag[(y + 1) * pw + x + 1] = abs(gx) + abs(gy)
            }
        }
        let tg22: Int = 13573
        var map = [UInt8](repeating: 1, count: (h + 2) * pw)
        for my in 1...h {
            let y = my - 1
            let up = (my - 1) * pw, mid = my * pw, down = (my + 1) * pw
            for x in 0..<w {
                let px = x + 1
                let m = Int(mag[mid + px])
                var v: UInt8 = 1
                if m > low {
                    let i = y * w + x
                    let xs = dx[i], ys = dy[i]
                    let ax = Int(abs(xs))
                    let ay = Int(abs(ys)) << 15
                    let tg22x = ax * tg22
                    let m16 = Int16(m)
                    let peak: Bool
                    if ay < tg22x {
                        peak = m16 > mag[mid + px - 1] && m16 >= mag[mid + px + 1]
                    } else if ay > tg22x + (ax << 16) {
                        peak = m16 > mag[up + px] && m16 >= mag[down + px]
                    } else if (xs ^ ys) < 0 {
                        peak = m16 > mag[up + px + 1] && m16 > mag[down + px - 1]
                    } else {
                        peak = m16 > mag[up + px - 1] && m16 > mag[down + px + 1]
                    }
                    if peak { v = m > high ? 2 : 0 }
                }
                map[mid + px] = v
            }
        }
        var stack: [Int] = []
        for i in 0..<map.count where map[i] == 2 { stack.append(i) }
        while let i = stack.popLast() {
            for o in [i - pw - 1, i - pw, i - pw + 1, i - 1, i + 1, i + pw - 1, i + pw, i + pw + 1] where map[o] == 0 {
                map[o] = 2
                stack.append(o)
            }
        }
        var out = [UInt8](repeating: 0, count: h * w)
        for y in 0..<h {
            for x in 0..<w where map[(y + 1) * pw + x + 1] == 2 { out[y * w + x] = 255 }
        }
        return out
    }

    // MARK: - Morphology (full rectangle, constant border)

    enum MorphOp { case erode, dilate, open, close, blackHat }

    /// `cv2.morphologyEx` with `ones((k, k))`, `iterations` and BORDER_CONSTANT (the border never wins).
    static func morphology(_ src: [UInt8], width w: Int, height h: Int, op: MorphOp, ksize: Int, iterations: Int) -> [UInt8] {
        switch op {
        case .erode: return erodeDilate(src, w, h, ksize, iterations, erode: true)
        case .dilate: return erodeDilate(src, w, h, ksize, iterations, erode: false)
        case .open:
            return erodeDilate(erodeDilate(src, w, h, ksize, iterations, erode: true), w, h, ksize, iterations, erode: false)
        case .close:
            return erodeDilate(erodeDilate(src, w, h, ksize, iterations, erode: false), w, h, ksize, iterations, erode: true)
        case .blackHat:
            let closed = erodeDilate(erodeDilate(src, w, h, ksize, iterations, erode: false), w, h, ksize, iterations, erode: true)
            var out = closed
            for i in 0..<out.count { out[i] = closed[i] &- min(src[i], closed[i]) }
            return out
        }
    }

    /// Iterations of a rectangle become one larger rectangle, as in OpenCV.
    private static func erodeDilate(_ src: [UInt8], _ w: Int, _ h: Int, _ ksize: Int, _ iterations: Int, erode: Bool) -> [UInt8] {
        if iterations == 0 || ksize == 1 { return src }
        let r = (ksize / 2) * iterations
        var tmp = [UInt8](repeating: 0, count: w * h)
        var out = [UInt8](repeating: 0, count: w * h)
        src.withUnsafeBufferPointer { sb in
            tmp.withUnsafeMutableBufferPointer { db in
                let s = Shared(sb), d = Shared(db)
                DispatchQueue.concurrentPerform(iterations: h) { y in
                    slidingExtreme(s.base + y * w, step: 1, count: w, radius: r, erode: erode,
                                   out: d.base + y * w, outStride: 1)
                }
            }
        }
        tmp.withUnsafeBufferPointer { s in
            out.withUnsafeMutableBufferPointer { d in
                columnExtreme(s.baseAddress!, width: w, height: h, radius: r, erode: erode, out: d.baseAddress!)
            }
        }
        return out
    }

    /// The van Herk pass down columns, whole rows at a time so the inner loop runs along memory.
    private static func columnExtreme(
        _ src: UnsafePointer<UInt8>, width w: Int, height h: Int, radius r: Int, erode: Bool,
        out: UnsafeMutablePointer<UInt8>
    ) {
        let identity: UInt8 = erode ? 255 : 0
        let k = 2 * r + 1
        let m = h + 2 * r
        let g = Shared(UnsafeMutablePointer<UInt8>.allocate(capacity: m * w))
        let hs = Shared(UnsafeMutablePointer<UInt8>.allocate(capacity: m * w))
        defer {
            g.base.deallocate()
            hs.base.deallocate()
        }
        let source = Shared(src), dest = Shared(out)
        @Sendable func row(_ i: Int) -> UnsafePointer<UInt8>? {
            let y = i - r
            return y >= 0 && y < h ? UnsafePointer(source.base + y * w) : nil
        }
        @Sendable func combine(_ o: UnsafeMutablePointer<UInt8>, _ a: UnsafePointer<UInt8>, _ b: UnsafePointer<UInt8>) {
            if erode { for x in 0..<w { o[x] = min(a[x], b[x]) } } else { for x in 0..<w { o[x] = max(a[x], b[x]) } }
        }
        DispatchQueue.concurrentPerform(iterations: (m + k - 1) / k) { blk in
            let lo = blk * k, hi = min(lo + k, m)
            for i in lo..<hi {
                let gi = g.base + i * w
                if i == lo {
                    if let p = row(i) { gi.update(from: p, count: w) } else { gi.update(repeating: identity, count: w) }
                } else if let p = row(i) {
                    combine(gi, g.base + (i - 1) * w, p)
                } else {
                    gi.update(from: g.base + (i - 1) * w, count: w)
                }
            }
            var i = hi - 1
            while i >= lo {
                let hi_ = hs.base + i * w
                if i == hi - 1 {
                    if let p = row(i) { hi_.update(from: p, count: w) } else { hi_.update(repeating: identity, count: w) }
                } else if let p = row(i) {
                    combine(hi_, hs.base + (i + 1) * w, p)
                } else {
                    hi_.update(from: hs.base + (i + 1) * w, count: w)
                }
                i -= 1
            }
        }
        DispatchQueue.concurrentPerform(iterations: h) { y in
            combine(dest.base + y * w, hs.base + y * w, g.base + (y + 2 * r) * w)
        }
    }

    /// van Herk / Gil-Werman min or max over `[i - radius, i + radius]`, out-of-range taps ignored.
    private static func slidingExtreme(
        _ src: UnsafePointer<UInt8>, step: Int, count n: Int, radius r: Int, erode: Bool,
        out: UnsafeMutablePointer<UInt8>, outStride: Int
    ) {
        let identity: UInt8 = erode ? 255 : 0
        let k = 2 * r + 1
        let m = n + 2 * r
        withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 3 * m) { tmp in
            let padded = tmp.baseAddress!
            let g = padded + m
            let hs = g + m
            for i in 0..<r { padded[i] = identity; padded[m - 1 - i] = identity }
            for i in 0..<n { padded[r + i] = src[i * step] }
            if erode {
                for i in 0..<m { g[i] = i % k == 0 ? padded[i] : min(g[i - 1], padded[i]) }
                var i = m - 1
                while i >= 0 {
                    hs[i] = (i == m - 1 || (i + 1) % k == 0) ? padded[i] : min(hs[i + 1], padded[i])
                    i -= 1
                }
                for x in 0..<n { out[x * outStride] = min(hs[x], g[x + 2 * r]) }
            } else {
                for i in 0..<m { g[i] = i % k == 0 ? padded[i] : max(g[i - 1], padded[i]) }
                var i = m - 1
                while i >= 0 {
                    hs[i] = (i == m - 1 || (i + 1) % k == 0) ? padded[i] : max(hs[i + 1], padded[i])
                    i -= 1
                }
                for x in 0..<n { out[x * outStride] = max(hs[x], g[x + 2 * r]) }
            }
        }
    }

    // MARK: - Contours (`findContours`, RETR_EXTERNAL, CHAIN_APPROX_SIMPLE)

    private static let deltas: [(Int, Int)] = [(1, 0), (1, -1), (0, -1), (-1, -1), (-1, 0), (-1, 1), (0, 1), (1, 1)]
    private static let right: Int8 = -128
    private static let new: Int8 = 2
    private static let flags: Int8 = -2

    static func findExternalContours(_ src: [UInt8], width w: Int, height h: Int) -> [[Point]] {
        let pw = w + 2, ph = h + 2
        var img = [Int8](repeating: 0, count: pw * ph)
        for y in 0..<h {
            for x in 0..<w where src[y * w + x] > 0 { img[(y + 1) * pw + x + 1] = 1 }
        }
        var found: [[Point]] = []
        let width = pw - 1, height = ph - 1
        var lastPos = (x: 0, y: 1)
        img.withUnsafeMutableBufferPointer { img in
            for y in 1..<height {
                var prev: Int8 = 0
                var x = 1
                while x < width {
                    let row = y * pw
                    var q = x
                    while q < width && img[row + q] == prev { q += 1 }
                    if q >= width { break }
                    x = q
                    let p = img[row + x]
                    var start = false
                    if prev == 0 && p == 1 {
                        start = img[lastPos.y * pw + lastPos.x] <= 0
                    } else if p == 0 && prev >= 1 && prev & flags != 0 {
                        lastPos.x = x - 1
                    }
                    if start {
                        lastPos.x = x
                        found.append(trace(img, start: row + x, origin: (x - 1, y - 1), sEndOuter: 4, pw: pw))
                    } else {
                        prev = p
                        if prev & flags != 0 { lastPos.x = x }
                    }
                    x += 1
                    if start { prev = img[row + x - 1] }
                }
                lastPos = (0, y + 1)
            }
        }
        found.reverse()
        return found
    }

    private static func trace(_ img: UnsafeMutableBufferPointer<Int8>, start i0: Int, origin: Point, sEndOuter: Int, pw: Int) -> [Point] {
        @inline(__always) func delta(_ s: Int) -> Int {
            let d = deltas[s % 8]
            return d.0 + d.1 * pw
        }
        var pts: [Point] = []
        var pt = origin
        var s = sEndOuter
        var i1 = 0
        repeat {
            s = (s + 7) & 7
            i1 = i0 + delta(s)
        } while !(img[i1] != 0 || s == sEndOuter)
        if s == sEndOuter {
            img[i0] = new | right
            pts.append(pt)
            return pts
        }
        var i3 = i0
        var prevS = s ^ 4
        while true {
            let sEnd = s
            var i4 = i3
            s = min(s, 15)
            while s < 15 {
                s += 1
                i4 = i3 + delta(s)
                if img[i4] != 0 { break }
            }
            s &= 7
            if s >= 1 && s - 1 < sEnd {
                img[i3] = new | right
            } else if img[i3] == 1 {
                img[i3] = new
            }
            if s != prevS { pts.append(pt) }
            prevS = s
            pt = (pt.x + deltas[s].0, pt.y + deltas[s].1)
            if i4 == i0 && i3 == i1 { break }
            i3 = i4
            s = (s + 4) & 7
        }
        return pts
    }

    /// `cv2.contourArea` (shoelace, float32 points summed in float64).
    static func contourArea(_ pts: [Point]) -> Double {
        guard let last = pts.last else { return 0 }
        var prev = (Double(Float(last.x)), Double(Float(last.y)))
        var a = 0.0
        for p in pts {
            let q = (Double(Float(p.x)), Double(Float(p.y)))
            a += prev.0 * q.1 - prev.1 * q.0
            prev = q
        }
        return abs(a * 0.5)
    }

    // MARK: - Convex hull, minAreaRect, boxPoints

    /// `convexHull(points, clockwise=false)` (Sklansky), OpenCV's point order.
    static func convexHull(_ points: [Point]) -> [Point] {
        let total = points.count
        if total == 0 { return [] }
        let order = (0..<total).sorted { a, b in
            let pa = points[a], pb = points[b]
            if pa.x != pb.x { return pa.x < pb.x }
            if pa.y != pb.y { return pa.y < pb.y }
            return a < b
        }
        let pt: (Int) -> Point = { points[order[$0]] }
        var miny = 0, maxy = 0
        for i in 1..<total {
            let y = pt(i).y
            if pt(miny).y > y { miny = i }
            if pt(maxy).y < y { maxy = i }
        }
        var hull: [Int] = []
        if pt(0) == pt(total - 1) {
            hull.append(0)
        } else {
            var stack = [Int](repeating: 0, count: total + 2)
            let tlCount = sklansky(pt, 0, maxy, &stack, -1, 1)
            let tl0 = Array(stack[..<tlCount])
            let trCount = sklansky(pt, total - 1, maxy, &stack, -1, -1)
            let tr0 = Array(stack[..<trCount])
            let tl = tr0, tr = tl0
            for i in tl.dropLast() { hull.append(i) }
            if tr.count > 1 { for i in stride(from: tr.count - 1, through: 1, by: -1) { hull.append(tr[i]) } }
            let stopIdx: Int = tr.count > 2 ? tr[1] : (tl.count > 2 ? tl[tl.count - 2] : -1)
            let blCount = sklansky(pt, 0, miny, &stack, 1, -1)
            let bl = Array(stack[..<blCount])
            let brCount = sklansky(pt, total - 1, miny, &stack, 1, 1)
            let br = Array(stack[..<brCount])
            var blc = bl.count, brc = br.count
            if stopIdx >= 0 {
                let checkIdx: Int = blc > 2 ? bl[1] : (blc + brc > 2 ? br[2 - blc] : -1)
                if checkIdx == stopIdx || (checkIdx >= 0 && pt(checkIdx) == pt(stopIdx)) {
                    blc = min(blc, 2)
                    brc = min(brc, 2)
                }
            }
            for i in bl.prefix(max(blc - 1, 0)) { hull.append(i) }
            if brc > 1 { for i in stride(from: brc - 1, through: 1, by: -1) { hull.append(br[i]) } }
        }
        var idx = hull.map { order[$0] }
        let nout = idx.count
        if nout >= 3 {
            var minIdx = 0, maxIdx = 0, lt = 0
            for i in 1..<nout {
                let v = idx[i]
                lt += idx[i - 1] < v ? 1 : 0
                if lt > 1 && lt + 2 <= i { break }
                if v < idx[minIdx] { minIdx = i }
                if v > idx[maxIdx] { maxIdx = i }
            }
            let mmdist = abs(maxIdx - minIdx)
            if (mmdist == 1 || mmdist == nout - 1) && (lt <= 1 || lt + 2 >= nout) {
                let ascending = (maxIdx + 1) % nout == minIdx
                let i0 = ascending ? minIdx : maxIdx
                if i0 > 0 {
                    var out: [Int] = []
                    var j = i0
                    var complete = true
                    for i in 0..<nout {
                        let curr = idx[j]
                        out.append(curr)
                        let nextJ = j + 1 < nout ? j + 1 : 0
                        if i < nout - 1 && (ascending != (curr < idx[nextJ])) {
                            complete = false
                            break
                        }
                        j = nextJ
                    }
                    if complete { idx = out }
                }
            }
        }
        return idx.map { points[$0] }
    }

    private static func sklansky(_ pt: (Int) -> Point, _ start: Int, _ endIn: Int, _ stack: inout [Int], _ nsign: Int, _ sign2: Int) -> Int {
        let incr = endIn > start ? 1 : -1
        var pprev = start, pcur = start + incr
        var pnext = pcur + incr
        var size = 3
        if start == endIn || pt(start) == pt(endIn) {
            stack[0] = start
            return 1
        }
        stack[0] = pprev
        stack[1] = pcur
        stack[2] = pnext
        let end = endIn + incr
        while pnext != end {
            let cury = pt(pcur).y, nexty = pt(pnext).y
            let by = nexty - cury
            if by.signum() != nsign {
                let a = (pt(pcur).x - pt(pprev).x, cury - pt(pprev).y)
                let b = (pt(pnext).x - pt(pcur).x, by)
                let convexity = a.1 * b.0 - a.0 * b.1
                if convexity.signum() == sign2 && (a.0 != 0 || a.1 != 0) {
                    pprev = pcur
                    pcur = pnext
                    pnext += incr
                    stack[size] = pnext
                    size += 1
                } else if pprev == start {
                    pcur = pnext
                    stack[1] = pcur
                    pnext += incr
                    stack[2] = pnext
                } else {
                    stack[size - 2] = pnext
                    pcur = pprev
                    pprev = stack[size - 4]
                    size -= 1
                }
            } else {
                pnext += incr
                stack[size - 1] = pnext
            }
        }
        return size - 1
    }

    struct RotatedRect {
        var center: PointF
        var size: (Float, Float)
        var angle: Float
    }

    /// `cv2.minAreaRect` of integer points.
    static func minAreaRect(_ points: [Point]) -> RotatedRect {
        let hull: [PointF] = convexHull(points).map { (Float($0.x), Float($0.y)) }
        let n = hull.count
        var angle = -Double.pi / 2
        var rect = RotatedRect(center: (0, 0), size: (0, 0), angle: 0)
        if n > 2 {
            let out = rotatingCalipers(hull)
            rect.center = (out[0].x + (out[1].x + out[2].x) * 0.5, out[0].y + (out[1].y + out[2].y) * 0.5)
            rect.size.0 = Float((Double(out[2].x) * Double(out[2].x) + Double(out[2].y) * Double(out[2].y)).squareRoot())
            rect.size.1 = Float((Double(out[1].x) * Double(out[1].x) + Double(out[1].y) * Double(out[1].y)).squareRoot())
            if out[1].x == 0 && out[1].y > 0 {
                rect.size = (rect.size.1, rect.size.0)
            } else {
                angle = -atan2(Double(out[1].x), Double(out[1].y))
            }
        } else if n == 2 {
            rect.center = ((hull[0].x + hull[1].x) * 0.5, (hull[0].y + hull[1].y) * 0.5)
            let dx = Double(hull[0].x) - Double(hull[1].x)
            let dy = Double(hull[0].y) - Double(hull[1].y)
            rect.size = (0, Float((dx * dx + dy * dy).squareRoot()))
            if dx == 0 {
                rect.size = (rect.size.1, rect.size.0)
            } else if dy < 0 {
                angle = atan2(dy, dx)
                rect.size = (rect.size.1, rect.size.0)
            } else if dy > 0 {
                angle = -atan2(dx, dy)
            }
        } else if n == 1 {
            rect.center = hull[0]
        }
        rect.angle = Float(angle * 180 / Double.pi)
        return rect
    }

    private static func rightOf(_ v1: PointF, _ v2: PointF) -> Bool {
        v1.y * v2.x + (-v1.x) * v2.y < 0
    }

    private static func rotatingCalipers(_ points: [PointF]) -> [PointF] {
        let n = points.count
        var vect = [PointF](repeating: (0, 0), count: n)
        var invLen = [Float](repeating: 0, count: n)
        var left = 0, bottom = 0, right = 0, top = 0
        var pt0 = points[0]
        var leftX = pt0.x, rightX = pt0.x, topY = pt0.y, bottomY = pt0.y
        for i in 0..<n {
            if pt0.x < leftX { leftX = pt0.x; left = i }
            if pt0.x > rightX { rightX = pt0.x; right = i }
            if pt0.y > topY { topY = pt0.y; top = i }
            if pt0.y < bottomY { bottomY = pt0.y; bottom = i }
            let pt = points[i + 1 < n ? i + 1 : 0]
            let dx = Double(pt.x) - Double(pt0.x)
            let dy = Double(pt.y) - Double(pt0.y)
            vect[i] = (Float(dx), Float(dy))
            invLen[i] = Float(1.0 / (dx * dx + dy * dy).squareRoot())
            pt0 = pt
        }
        var seq = [bottom, right, top, left]
        var minarea = Float.greatestFiniteMagnitude
        var bestLeft = 0, bestBottom = 0
        var ba: Float = 0, bw: Float = 0, bb: Float = 0, bh: Float = 0
        for _ in 0..<n {
            let rot: [PointF] = [
                vect[seq[0]],
                (vect[seq[1]].y, -vect[seq[1]].x),
                (-vect[seq[2]].x, -vect[seq[2]].y),
                (-vect[seq[3]].y, vect[seq[3]].x),
            ]
            var main = 0
            for i in 1..<4 where rightOf(rot[i], rot[main]) { main = i }
            let pindex = seq[main]
            let leadX = vect[pindex].x * invLen[pindex]
            let leadY = vect[pindex].y * invLen[pindex]
            let baseA: Float, baseB: Float
            switch main {
            case 0: (baseA, baseB) = (leadX, leadY)
            case 1: (baseA, baseB) = (leadY, -leadX)
            case 2: (baseA, baseB) = (-leadX, -leadY)
            default: (baseA, baseB) = (-leadY, leadX)
            }
            seq[main] = seq[main] + 1 == n ? 0 : seq[main] + 1
            var dx = points[seq[1]].x - points[seq[3]].x
            var dy = points[seq[1]].y - points[seq[3]].y
            let width = dx * baseA + dy * baseB
            dx = points[seq[2]].x - points[seq[0]].x
            dy = points[seq[2]].y - points[seq[0]].y
            let height = -dx * baseB + dy * baseA
            let area = width * height
            if area <= minarea {
                minarea = area
                bestLeft = seq[3]
                ba = baseA
                bw = width
                bb = baseB
                bh = height
                bestBottom = seq[0]
            }
        }
        let a1 = ba, b1 = bb
        let a2 = -bb, b2 = ba
        let c1 = a1 * points[bestLeft].x + points[bestLeft].y * b1
        let c2 = a2 * points[bestBottom].x + points[bestBottom].y * b2
        let idet: Float = 1 / (a1 * b2 - a2 * b1)
        let px = (c1 * b2 - c2 * b1) * idet
        let py = (a1 * c2 - a2 * c1) * idet
        return [(px, py), (a1 * bw, b1 * bw), (a2 * bh, b2 * bh)]
    }

    /// `cv2.boxPoints(rect)`.
    static func boxPoints(_ r: RotatedRect) -> [PointF] {
        let aRad = Double(r.angle) * Double.pi / 180
        let b = Float(cos(aRad)) * 0.5
        let a = Float(sin(aRad)) * 0.5
        let (cx, cy) = r.center
        let (w, h) = r.size
        let p0: PointF = (cx - a * h - b * w, cy + b * h - a * w)
        let p1: PointF = (cx + a * h - b * w, cy - b * h - a * w)
        let p2: PointF = (2 * cx - p0.x, 2 * cy - p0.y)
        let p3: PointF = (2 * cx - p1.x, 2 * cy - p1.y)
        return [p0, p1, p2, p3]
    }

    /// `cv2.boundingRect` of float points: (x, y, width, height) from floored extremes.
    static func boundingRectF32(_ pts: [PointF]) -> (Int, Int, Int, Int) {
        guard let first = pts.first else { return (0, 0, 0, 0) }
        var x0 = Int(first.x.rounded(.down)), y0 = Int(first.y.rounded(.down))
        var x1 = x0, y1 = y0
        for p in pts {
            let fx = Int(p.x.rounded(.down)), fy = Int(p.y.rounded(.down))
            x0 = min(x0, fx); y0 = min(y0, fy)
            x1 = max(x1, fx); y1 = max(y1, fy)
        }
        return (x0, y0, x1 - x0 + 1, y1 - y0 + 1)
    }

    // MARK: - fillConvexPoly (shift 0, 8-connected outline)

    private static let xyShift = 16
    private static let xyOne = 1 << 16

    private static func clipLine(_ w: Int, _ h: Int, _ p1: inout Point, _ p2: inout Point) -> Bool {
        let right = w - 1, bottom = h - 1
        if w <= 0 || h <= 0 { return false }
        func code(_ p: Point) -> Int {
            (p.x < 0 ? 1 : 0) + (p.x > right ? 2 : 0) + (p.y < 0 ? 4 : 0) + (p.y > bottom ? 8 : 0)
        }
        var c1 = code(p1), c2 = code(p2)
        if (c1 & c2) == 0 && (c1 | c2) != 0 {
            if c1 & 12 != 0 {
                let a = c1 < 8 ? 0 : bottom
                p1.x += Int(Double(a - p1.y) * Double(p2.x - p1.x) / Double(p2.y - p1.y))
                p1.y = a
                c1 = (p1.x < 0 ? 1 : 0) + (p1.x > right ? 2 : 0)
            }
            if c2 & 12 != 0 {
                let a = c2 < 8 ? 0 : bottom
                p2.x += Int(Double(a - p2.y) * Double(p2.x - p1.x) / Double(p2.y - p1.y))
                p2.y = a
                c2 = (p2.x < 0 ? 1 : 0) + (p2.x > right ? 2 : 0)
            }
            if (c1 & c2) == 0 && (c1 | c2) != 0 {
                if c1 != 0 {
                    let a = c1 == 1 ? 0 : right
                    p1.y += Int(Double(a - p1.x) * Double(p2.y - p1.y) / Double(p2.x - p1.x))
                    p1.x = a
                    c1 = 0
                }
                if c2 != 0 {
                    let a = c2 == 1 ? 0 : right
                    p2.y += Int(Double(a - p2.x) * Double(p2.y - p1.y) / Double(p2.x - p1.x))
                    p2.x = a
                    c2 = 0
                }
            }
        }
        return (c1 | c2) == 0
    }

    private static func drawLine(_ mask: inout [UInt8], _ w: Int, _ h: Int, _ pt1: Point, _ pt2: Point) {
        var p1 = pt1, p2 = pt2
        func outside(_ p: Point) -> Bool { p.x < 0 || p.x >= w || p.y < 0 || p.y >= h }
        if (outside(p1) || outside(p2)) && !clipLine(w, h, &p1, &p2) { return }
        var dx = p2.x - p1.x, dy = p2.y - p1.y
        var deltaX = 1, deltaY = 1
        if dx < 0 {
            dx = -dx
            dy = -dy
            p1 = p2
        }
        if dy < 0 {
            dy = -dy
            deltaY = -1
        }
        let vert = dy > dx
        if vert {
            swap(&dx, &dy)
            swap(&deltaX, &deltaY)
        }
        var err = dx - (dy + dy)
        let plusDelta = dx + dx
        let minusDelta = -(dy + dy)
        let (minus, plus) = vert ? ((0, deltaX), (deltaY, 0)) : ((deltaX, 0), (0, deltaY))
        var x = p1.x, y = p1.y
        for _ in 0...dx {
            if x >= 0 && y >= 0 && x < w && y < h { mask[y * w + x] = 1 }
            let m = err < 0
            err += minusDelta + (m ? plusDelta : 0)
            x += minus.0 + (m ? plus.0 : 0)
            y += minus.1 + (m ? plus.1 : 0)
        }
    }

    /// `cv2.fillConvexPoly(mask, pts, 1)` on a w x h mask.
    static func fillConvexPoly(_ mask: inout [UInt8], width w: Int, height h: Int, _ v: [Point]) {
        let npts = v.count
        if npts == 0 { return }
        let delta1 = xyOne >> 1, delta2 = xyOne >> 1
        var p0 = (x: v[npts - 1].x << xyShift, y: v[npts - 1].y << xyShift)
        var xmin = v[0].x, xmax = v[0].x, ymin = v[0].y, ymax = v[0].y
        var imin = 0
        for (i, q) in v.enumerated() {
            if q.y < ymin {
                ymin = q.y
                imin = i
            }
            ymax = max(ymax, q.y)
            xmax = max(xmax, q.x)
            xmin = min(xmin, q.x)
            let p = (x: q.x << xyShift, y: q.y << xyShift)
            drawLine(&mask, w, h, (p0.x >> xyShift, p0.y >> xyShift), (p.x >> xyShift, p.y >> xyShift))
            p0 = p
        }
        if npts < 3 || xmax < 0 || ymax < 0 || xmin >= w || ymin >= h { return }
        ymax = min(ymax, h - 1)
        struct Edge { var idx: Int; var di: Int; var x: Int; var dx: Int; var ye: Int }
        var edge = [
            Edge(idx: imin, di: 1, x: -xyOne, dx: 0, ye: ymin),
            Edge(idx: imin, di: npts - 1, x: -xyOne, dx: 0, ye: ymin),
        ]
        var edges = npts
        var y = ymin
        while true {
            for e in 0..<2 where y >= edge[e].ye {
                var idx0 = edge[e].idx
                var idx = (idx0 + edge[e].di) % npts
                while true {
                    let go = edges > 0
                    edges -= 1
                    if !go { break }
                    let ty = v[idx].y
                    if ty > y {
                        let xs = v[idx0].x << xyShift
                        let xe = v[idx].x << xyShift
                        edge[e].ye = ty
                        edge[e].dx = ((xe - xs) * 2 + (ty - y)) / (2 * (ty - y))
                        edge[e].x = xs
                        edge[e].idx = idx
                        break
                    }
                    idx0 = idx
                    idx = (idx + edge[e].di) % npts
                }
            }
            if edges < 0 { break }
            if y >= 0 {
                let (l, r) = edge[0].x > edge[1].x ? (1, 0) : (0, 1)
                var xx1 = (edge[l].x + delta1) >> xyShift
                var xx2 = (edge[r].x + delta2) >> xyShift
                if xx2 >= 0 && xx1 < w {
                    xx1 = max(xx1, 0)
                    xx2 = min(xx2, w - 1)
                    if xx1 <= xx2 {
                        let row = y * w
                        for i in (row + xx1)...(row + xx2) { mask[i] = 1 }
                    }
                }
            }
            edge[0].x += edge[0].dx
            edge[1].x += edge[1].dx
            y += 1
            if y > ymax { break }
        }
    }
}

/// A buffer that `concurrentPerform` iterations share; each iteration touches only its own indices.
struct Shared<T>: @unchecked Sendable {
    let base: UnsafeMutablePointer<T>

    init(_ base: UnsafeMutablePointer<T>) { self.base = base }
    init(_ base: UnsafePointer<T>) { self.base = UnsafeMutablePointer(mutating: base) }
    init(_ buf: UnsafeMutableBufferPointer<T>) { base = buf.baseAddress! }
    init(_ buf: UnsafeBufferPointer<T>) { base = UnsafeMutablePointer(mutating: buf.baseAddress!) }

    subscript(i: Int) -> T {
        get { base[i] }
        nonmutating set { base[i] = newValue }
    }
}
