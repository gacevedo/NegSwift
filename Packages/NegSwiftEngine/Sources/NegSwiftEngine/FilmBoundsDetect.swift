import Foundation

/// NegPy `detect_film_bounds_with_confidence` (`negpy_core/src/detect.rs`): the outer film box by
/// agreement across adaptive thresholds, corroborated by structural masks that cannot win alone.
enum FilmBoundsDetect {
    typealias P = DetectPrimitives

    static let adaptiveThresholdCount = 7.0
    static let maxUnsupportedInset = 0.05
    static let partEdgeTolerance = 0.035
    static let opaqueHolderLuma: Float = 0.02
    static let darkPictureLuma: Float = 0.10
    static let fineRotationLimit = 45.0

    /// Sides in NegPy `SIDE_NAMES` order: top, right, bottom, left.
    static let sideEdge = [0, 3, 1, 2]
    static let cornerSides = [[0, 3], [0, 1], [2, 1], [2, 3]]

    struct Candidate {
        var roi: PixelROI
        var correctionAngle: Double
        var source: String
        var thresholdIndex: Int?
        var polarity: String
        var boundaryScore: Double
        var geometryScore: Double
        var sides: [Bool]
        var corners: [Bool]

        var isAdaptive: Bool { source.hasPrefix("adaptive-") }
        var weight: Double { max(0.05, boundaryScore * geometryScore) }
        func beats(_ o: Candidate) -> Bool {
            (boundaryScore, geometryScore) > (o.boundaryScore, o.geometryScore)
        }
    }

    struct Consensus {
        var roi: PixelROI
        var correctionAngle: Double
        var confidence: Double
        var geometryScore: Double
    }

    struct Scene {
        let lum: [Float]
        let h: Int
        let w: Int
        let ringMedian: Double
        let span: Double
    }

    /// The snapped outer film box, or nil when no consensus passes the gates.
    static func detect(_ image: LinearRGBBuffer, lum: [Float]) -> PixelROI? {
        let h = image.height
        let w = image.width
        if h < 2 || w < 2 { return nil }
        let lohi = Autocrop.percentiles(lum, [2, 98])
        let lo = Double(lohi[0]), hi = Double(lohi[1])
        let span = hi - lo
        if span < 0.04 || span.isNaN { return nil }
        let ringMedian = Double(Autocrop.median(Autocrop.outerRingValues(lum, width: w, height: h)))
        let polarities = thresholdPolarities(lum: lum, h: h, w: w, span: span, ringMedian: ringMedian)
        let blur = oddKernelSize(0.004 * Double(min(h, w)), 3, 9)
        let blurred = P.gaussianBlur(lum, width: w, height: h, ksize: blur)
        let scene = Scene(lum: lum, h: h, w: w, ringMedian: ringMedian, span: span)

        struct Trial { let source: String; let index: Int; let polarity: String; let threshold: Double }
        var trials: [Trial] = []
        for p in polarities {
            let fractions: [Double] = p == "dark"
                ? [0.35, 0.50, 0.62, 0.72, 0.80, 0.87, 0.93]
                : [0.07, 0.13, 0.20, 0.28, 0.38, 0.50, 0.65]
            let source = p == "dark" ? "adaptive-dark" : "adaptive-bright"
            for (i, f) in fractions.enumerated() {
                trials.append(Trial(source: source, index: i, polarity: p, threshold: lo + f * (hi - lo)))
            }
        }
        let trialList = trials
        let structuralSources = ["inverse-threshold", "blackhat", "edges"]
        // Phase one builds the structural gray beside the adaptive trialList; phase two uses it.
        var grayBox = [[UInt8]](repeating: [], count: 1)
        var results = [[Candidate]](repeating: [], count: trialList.count + structuralSources.count)
        results.withUnsafeMutableBufferPointer { resultsBuf in
            let out = Shared(resultsBuf)
            grayBox.withUnsafeMutableBufferPointer { grayBuf in
                let grayOut = Shared(grayBuf)
                DispatchQueue.concurrentPerform(iterations: trialList.count + 1) { j in
                    if j == trialList.count {
                        grayOut[0] = structuralGray(image)
                        return
                    }
                    let t = trialList[j]
                    let mask = adaptiveThresholdMask(blurred, h: h, w: w, threshold: t.threshold, dark: t.polarity == "dark")
                    out[j] = candidatesFromMask(mask, scene, source: t.source, thresholdIndex: t.index, polarity: t.polarity)
                }
            }
            let gray = grayBox[0]
            DispatchQueue.concurrentPerform(iterations: structuralSources.count) { j in
                let source = structuralSources[j]
                let mask: [UInt8]
                switch source {
                case "inverse-threshold": mask = maskFromInverseThreshold(gray, h: h, w: w)
                case "blackhat": mask = maskFromBlackhat(gray, h: h, w: w)
                default: mask = maskFromEdges(gray, h: h, w: w)
                }
                out[trialList.count + j] = candidatesFromMask(mask, scene, source: source, thresholdIndex: nil, polarity: nil)
            }
        }
        let candidates = results.flatMap { $0 }
        guard let consensus = selectConsensus(candidates, h: h, w: w) else { return nil }
        guard Autocrop.filmBoxCoversEnough(width: w, height: h, roi: consensus.roi),
              Autocrop.filmSurroundIsPlausible(lum: lum, width: w, height: h, roi: consensus.roi)
        else { return nil }
        return snapFilmBounds(consensus.roi, lum: lum, h: h, w: w)
    }

    // MARK: - Inputs and masks

    static func oddKernelSize(_ value: Double, _ lower: Int, _ upper: Int) -> Int {
        var size = min(max(P.pyRound(value), lower), upper)
        if size % 2 == 0 { size = size < upper ? size + 1 : size - 1 }
        return max(size, 1)
    }

    static func thresholdPolarities(lum: [Float], h: Int, w: Int, span: Double, ringMedian: Double) -> [String] {
        let y1 = P.pyRound(0.2 * Double(h)), x1 = P.pyRound(0.2 * Double(w))
        let y2 = min(max(P.pyRound(0.8 * Double(h)), y1 + 1), h)
        let x2 = min(max(P.pyRound(0.8 * Double(w)), x1 + 1), w)
        var center: [Float] = []
        center.reserveCapacity(max(0, (y2 - y1) * (x2 - x1)))
        for y in min(y1, h)..<y2 {
            for x in min(x1, w)..<x2 { center.append(lum[y * w + x]) }
        }
        let centerMedian = Double(Autocrop.median(center))
        let gate = max(0.025, 0.05 * span)
        if ringMedian - centerMedian > gate { return ["dark"] }
        if centerMedian - ringMedian > gate { return ["bright"] }
        return ["dark", "bright"]
    }

    static func structuralGray(_ image: LinearRGBBuffer) -> [UInt8] {
        let preview = P.normalizeToUInt8(image.pixels)
        return P.bgrToGray(preview, count: image.width * image.height)
    }

    static func adaptiveThresholdMask(_ blurred: [Float], h: Int, w: Int, threshold: Double, dark: Bool) -> [UInt8] {
        let t = Float(threshold)
        let mask: [UInt8] = blurred.map { v in ((dark && v <= t) || (!dark && v >= t)) ? 255 : 0 }
        let m = Double(min(h, w))
        let c = oddKernelSize(0.010 * m, 3, 21)
        let o = oddKernelSize(0.003 * m, 3, 9)
        let closed = P.morphology(mask, width: w, height: h, op: .close, ksize: c, iterations: 1)
        return P.morphology(closed, width: w, height: h, op: .open, ksize: o, iterations: 1)
    }

    static func maskFromInverseThreshold(_ gray: [UInt8], h: Int, w: Int) -> [UInt8] {
        let blurred = P.gaussianBlurU8(gray, width: w, height: h, ksize: 7)
        let thresh = P.thresholdBinary(blurred, thresh: P.otsuThreshold(blurred), invert: true)
        let closed = P.morphology(thresh, width: w, height: h, op: .close, ksize: 17, iterations: 2)
        return P.morphology(closed, width: w, height: h, op: .open, ksize: 5, iterations: 1)
    }

    static func maskFromBlackhat(_ gray: [UInt8], h: Int, w: Int) -> [UInt8] {
        let bh = P.morphology(gray, width: w, height: h, op: .blackHat, ksize: 31, iterations: 1)
        let blurred = P.gaussianBlurU8(bh, width: w, height: h, ksize: 5)
        let thresh = P.thresholdBinary(blurred, thresh: P.otsuThreshold(blurred), invert: false)
        return P.morphology(thresh, width: w, height: h, op: .close, ksize: 21, iterations: 2)
    }

    static func maskFromEdges(_ gray: [UInt8], h: Int, w: Int) -> [UInt8] {
        let blurred = P.gaussianBlurU8(gray, width: w, height: h, ksize: 5)
        let edges = P.canny(blurred, width: w, height: h, low: 40, high: 160)
        let dilated = P.morphology(edges, width: w, height: h, op: .dilate, ksize: 7, iterations: 2)
        return P.morphology(dilated, width: w, height: h, op: .close, ksize: 15, iterations: 2)
    }

    // MARK: - Candidates

    @inline(__always)
    static func norm2(_ x: Float, _ y: Float) -> Float { (x * x + y * y).squareRoot() }

    static func orderQuad(_ q: [P.PointF]) -> [P.PointF] {
        let sums = q.map { $0.x + $0.y }
        let diffs = q.map { $0.y - $0.x }
        func argmin(_ v: [Float]) -> Int { v.indices.reduce(0) { v[$1] < v[$0] ? $1 : $0 } }
        func argmax(_ v: [Float]) -> Int { v.indices.reduce(0) { v[$1] > v[$0] ? $1 : $0 } }
        return [q[argmin(sums)], q[argmin(diffs)], q[argmax(sums)], q[argmax(diffs)]]
    }

    static func polygonValues(_ lum: [Float], h: Int, w: Int, _ poly: [P.PointF]) -> [Float] {
        let minx = poly.map(\.x).min()!, maxx = poly.map(\.x).max()!
        let miny = poly.map(\.y).min()!, maxy = poly.map(\.y).max()!
        let left = max(0, Int(Double(minx).rounded(.down)))
        let right = min(Int(Double(maxx).rounded(.up)) + 1, w)
        let top = max(0, Int(Double(miny).rounded(.down)))
        let bottom = min(Int(Double(maxy).rounded(.up)) + 1, h)
        if right <= left || bottom <= top { return [] }
        let mw = right - left, mh = bottom - top
        let local: [P.Point] = poly.map {
            (Int(($0.x - Float(left)).rounded(.toNearestOrEven)), Int(($0.y - Float(top)).rounded(.toNearestOrEven)))
        }
        var mask = [UInt8](repeating: 0, count: mw * mh)
        P.fillConvexPoly(&mask, width: mw, height: mh, local)
        var out: [Float] = []
        for y in 0..<mh {
            for x in 0..<mw where mask[y * mw + x] != 0 {
                let v = lum[(top + y) * w + left + x]
                if v.isFinite { out.append(v) }
            }
        }
        return out
    }

    static func orientedBoundaryEvidence(
        _ s: Scene, quad: [P.PointF], dark: Bool
    ) -> (Double, [Bool], [Bool]) {
        let ordered = orderQuad(quad)
        var minEdge = Float.infinity
        for i in 0..<4 {
            minEdge = min(minEdge, norm2(ordered[(i + 1) % 4].x - ordered[i].x, ordered[(i + 1) % 4].y - ordered[i].y))
        }
        let band = Double(min(max(P.pyRound(0.012 * max(1.0, Double(minEdge))), 2), 24))
        let contrastGate = max(0.02, 0.04 * s.span)
        let contrastScale = max(0.06, 0.20 * s.span)
        let ringTolerance = max(0.06, 0.16 * s.span)
        var supported = [false, false, false, false]
        var scores: [Double] = []
        for i in 0..<4 {
            let start = ordered[i], end = ordered[(i + 1) % 4]
            let vector = (end.x - start.x, end.y - start.y)
            let length = Double(norm2(vector.0, vector.1))
            if length < 4 { continue }
            let k: Float = 0.08
            let innerStart: P.PointF = (start.x + k * vector.0, start.y + k * vector.1)
            let innerEnd: P.PointF = (end.x - k * vector.0, end.y - k * vector.1)
            let l32 = Float(length)
            let inward = (-vector.1 / l32, vector.0 / l32)
            let b32 = Float(band)
            let off = (inward.0 * b32, inward.1 * b32)
            let insidePoly: [P.PointF] = [
                innerStart, innerEnd,
                (innerEnd.x + off.0, innerEnd.y + off.1), (innerStart.x + off.0, innerStart.y + off.1),
            ]
            let outsidePoly: [P.PointF] = [
                innerStart, innerEnd,
                (innerEnd.x - off.0, innerEnd.y - off.1), (innerStart.x - off.0, innerStart.y - off.1),
            ]
            let inside = polygonValues(s.lum, h: s.h, w: s.w, insidePoly)
            let outside = polygonValues(s.lum, h: s.h, w: s.w, outsidePoly)
            let expected = max(8.0, 0.20 * 0.84 * length * band)
            if Double(inside.count) < expected || Double(outside.count) < expected { continue }
            let im = Double(Autocrop.median(inside)), om = Double(Autocrop.median(outside))
            let contrast = dark ? om - im : im - om
            let ringDelta = abs(om - s.ringMedian)
            if contrast < contrastGate || ringDelta > ringTolerance || contrast.isNaN || ringDelta.isNaN { continue }
            let cs = min(max(contrast / contrastScale, 0), 1)
            let rs = min(max(1 - ringDelta / ringTolerance, 0), 1)
            supported[i] = true
            scores.append(0.75 * cs + 0.25 * rs)
        }
        let corners = cornerSides.map { supported[$0[0]] && supported[$0[1]] }
        return (scores.reduce(0, +) / 4, supported, corners)
    }

    static func correctionAngleFromQuad(_ quad: [P.PointF], aspect: Double) -> Double {
        if aspect < 1.12 { return 0 }
        let edges = (0..<4).map { (quad[($0 + 1) % 4].x - quad[$0].x, quad[($0 + 1) % 4].y - quad[$0].y) }
        let norms = edges.map { norm2($0.0, $0.1) }
        let k = norms.indices.reduce(0) { norms[$1] > norms[$0] ? $1 : $0 }
        var angle = atan2(Double(edges[k].1), Double(edges[k].0)) * (180.0 / Double.pi)
        while angle >= 90 { angle -= 180 }
        while angle < -90 { angle += 180 }
        if angle > 45 { angle -= 90 } else if angle < -45 { angle += 90 }
        return min(max(angle, -fineRotationLimit), fineRotationLimit)
    }

    static func candidateFromContour(
        _ contour: [P.Point], _ s: Scene, source: String, thresholdIndex: Int?, polarity: String?
    ) -> Candidate? {
        let h = s.h, w = s.w
        let imageArea = Double(h * w)
        let rect = P.minAreaRect(contour)
        let rw = Double(rect.size.0), rh = Double(rect.size.1)
        let rectArea = rw * rh
        if rectArea <= 0 { return nil }
        let area = P.contourArea(contour)
        let areaRatio = rectArea / max(imageArea, 1)
        let short = min(rw, rh), long = max(rw, rh)
        let aspect = long / max(short, 1)
        let rectangularity = area / rectArea
        if !(0.08...1.02).contains(areaRatio) { return nil }
        if short < max(8.0, 0.04 * Double(min(h, w))) || aspect > 8 || rectangularity < 0.30 { return nil }
        let quad = P.boxPoints(rect)
        let (x, y, bw, bh) = P.boundingRectF32(quad)
        let roi = PixelROI(y1: max(y, 0), y2: min(y + bh, h), x1: max(x, 0), x2: min(x + bw, w))
        if roi.y2 <= roi.y1 || roi.x2 <= roi.x1 { return nil }
        let polarities = polarity.map { [$0] } ?? ["dark", "bright"]
        var best: Candidate?
        for p in polarities {
            let (boundary, sides, corners) = orientedBoundaryEvidence(s, quad: quad, dark: p == "dark")
            let nSides = sides.filter { $0 }.count
            if nSides < 2 { continue }
            let rs = min(max((rectangularity - 0.30) / 0.65, 0), 1)
            let geometry = 0.70 * rs + 0.30 * (Double(nSides) / 4)
            let c = Candidate(
                roi: roi,
                correctionAngle: correctionAngleFromQuad(quad, aspect: aspect),
                source: source,
                thresholdIndex: thresholdIndex,
                polarity: p,
                boundaryScore: boundary,
                geometryScore: min(max(geometry, 0), 1),
                sides: sides,
                corners: corners
            )
            if best == nil || c.beats(best!) { best = c }
        }
        return best
    }

    /// The twelve largest contours (stable by area, largest first), scored.
    static func candidatesFromMask(
        _ mask: [UInt8], _ s: Scene, source: String, thresholdIndex: Int?, polarity: String?
    ) -> [Candidate] {
        let contours = P.findExternalContours(mask, width: s.w, height: s.h)
        let areas = contours.map(P.contourArea)
        let order = contours.indices.sorted { areas[$0] != areas[$1] ? areas[$0] > areas[$1] : $0 < $1 }
        return order.prefix(12).compactMap {
            candidateFromContour(contours[$0], s, source: source, thresholdIndex: thresholdIndex, polarity: polarity)
        }
    }

    // MARK: - Consensus

    @inline(__always)
    static func edge(_ r: PixelROI, _ e: Int) -> Double {
        Double([r.y1, r.y2, r.x1, r.x2][e])
    }

    static func roiIoU(_ a: PixelROI, _ b: PixelROI) -> Double {
        let y1 = max(a.y1, b.y1), y2 = min(a.y2, b.y2), x1 = max(a.x1, b.x1), x2 = min(a.x2, b.x2)
        let inter = max(y2 - y1, 0) * max(x2 - x1, 0)
        func area(_ r: PixelROI) -> Int { max(r.y2 - r.y1, 0) * max(r.x2 - r.x1, 0) }
        return Double(inter) / max(Double(area(a) + area(b) - inter), 1)
    }

    static func edgeScales(h: Int, w: Int) -> [Double] {
        [Double(max(h, 1)), Double(max(h, 1)), Double(max(w, 1)), Double(max(w, 1))]
    }

    static func normalizedEdgeDistance(_ a: PixelROI, _ b: PixelROI, h: Int, w: Int) -> Double {
        let scales = edgeScales(h: h, w: w)
        return (0..<4).map { abs(edge(a, $0) - edge(b, $0)) / scales[$0] }.max()!
    }

    /// Union-find on overlapping boxes, groups in first-seen order.
    static func clusterCandidates(_ c: [Candidate], h: Int, w: Int) -> [[Int]] {
        let n = c.count
        var parents = Array(0..<n)
        func find(_ i: Int) -> Int {
            var i = i
            while parents[i] != i {
                parents[i] = parents[parents[i]]
                i = parents[i]
            }
            return i
        }
        for a in 0..<n {
            for b in (a + 1)..<max(n, a + 1) {
                if roiIoU(c[a].roi, c[b].roi) < 0.78 { continue }
                if normalizedEdgeDistance(c[a].roi, c[b].roi, h: h, w: w) <= 0.035 {
                    let ra = find(a), rb = find(b)
                    if ra != rb { parents[rb] = ra }
                }
            }
        }
        var roots: [Int] = []
        var groups: [[Int]] = []
        for i in 0..<n {
            let r = find(i)
            if let g = roots.firstIndex(of: r) {
                groups[g].append(i)
            } else {
                roots.append(r)
                groups.append([i])
            }
        }
        return groups
    }

    /// Values sorted (ties by position); the first whose cumulative weight reaches half the total.
    static func weightedMedian(_ values: [Double], _ weights: [Double]) -> Double {
        let order = values.indices.sorted { values[$0] != values[$1] ? values[$0] < values[$1] : $0 < $1 }
        let ow = order.map { weights[$0] }
        let cutoff = 0.5 * ow.reduce(0, +)
        var cum = 0.0
        var index = ow.count
        for (i, v) in ow.enumerated() {
            cum += v
            if cum >= cutoff {
                index = i
                break
            }
        }
        return values[order[min(index, order.count - 1)]]
    }

    static func sideInsets(_ roi: PixelROI, h: Int, w: Int) -> [Double] {
        let fh = Double(h), fw = Double(w)
        return [Double(roi.y1) / fh, (fw - Double(roi.x2)) / fw, (fh - Double(roi.y2)) / fh, Double(roi.x1) / fw]
    }

    /// One member per trial: the best candidate per (source, threshold, polarity), first-seen order.
    static func dedupeCluster(_ cands: [Candidate], _ raw: [Int]) -> [Candidate] {
        var keys: [String] = []
        var cluster: [Candidate] = []
        for i in raw {
            let c = cands[i]
            let key = "\(c.source)|\(c.thresholdIndex.map(String.init) ?? "-")|\(c.polarity)"
            if let k = keys.firstIndex(of: key) {
                if c.beats(cluster[k]) { cluster[k] = c }
            } else {
                keys.append(key)
                cluster.append(c)
            }
        }
        return cluster
    }

    static func votes(_ members: [Candidate]) -> (adaptive: Int, structural: Int) {
        var adaptive: [String] = []
        var structural: [String] = []
        for c in members {
            if c.isAdaptive {
                if let t = c.thresholdIndex {
                    let key = "\(c.polarity)|\(t)"
                    if !adaptive.contains(key) { adaptive.append(key) }
                }
            } else if !structural.contains(c.source) {
                structural.append(c.source)
            }
        }
        return (adaptive.count, structural.count)
    }

    typealias EdgeVotes = [(values: [Double], weights: [Double])]

    static func edgeVotes(_ members: [Candidate], _ speaks: [[Bool]]) -> EdgeVotes {
        let weights = members.map(\.weight)
        return (0..<4).map { e in
            let side = sideEdge.firstIndex(of: e) ?? 0
            let picked = members.indices.filter { speaks[$0][side] }
            return (picked.map { edge(members[$0].roi, e) }, picked.map { weights[$0] })
        }
    }

    static func medianBox(_ members: [Candidate], _ speaks: [[Bool]]) -> (PixelROI, [Bool], EdgeVotes)? {
        let ev = edgeVotes(members, speaks)
        if ev.contains(where: { $0.values.isEmpty }) { return nil }
        let r = (0..<4).map { P.pyRound(weightedMedian(ev[$0].values, ev[$0].weights)) }
        let supported: [Bool] = (0..<4).map { i in
            let speakers = members.indices.filter { speaks[$0][i] }
            let needed = max(Int((0.5 * Double(speakers.count)).rounded(.up)), 1)
            return speakers.filter { members[$0].sides[i] }.count >= needed
        }
        return (PixelROI(y1: r[0], y2: r[1], x1: r[2], x2: r[3]), supported, ev)
    }

    struct Scored {
        var members: [Candidate]
        var roi: PixelROI
        var supported: [Bool]
        var insets: [Double]

        func stopsShort(_ i: Int) -> Bool { !supported[i] && insets[i] > FilmBoundsDetect.maxUnsupportedInset }

        /// Two boxes are parts of one picture: they match at every side but where one stops short,
        /// and there the other has an edge further out that is supported or reaches the frame.
        func completes(_ other: Scored, h: Int, w: Int) -> Bool {
            let scales = FilmBoundsDetect.edgeScales(h: h, w: w)
            let tol = FilmBoundsDetect.partEdgeTolerance
            var short = false
            for (i, e) in FilmBoundsDetect.sideEdge.enumerated() {
                let a = stopsShort(i), b = other.stopsShort(i)
                let ok: Bool
                switch (a, b) {
                case (true, true): ok = false
                case (true, false): ok = other.insets[i] < insets[i] - tol
                case (false, true): ok = insets[i] < other.insets[i] - tol
                case (false, false):
                    ok = abs(FilmBoundsDetect.edge(roi, e) - FilmBoundsDetect.edge(other.roi, e)) / scales[e] <= tol
                }
                if !ok { return false }
                short = short || a || b
            }
            return short
        }
    }

    static func evaluate(_ members: [Candidate], _ speaks: [[Bool]], h: Int, w: Int) -> Consensus? {
        let (adaptive, structural) = votes(members)
        if adaptive < 3 && !(adaptive >= 2 && structural >= 2) { return nil }
        guard let (roi, supported, ev) = medianBox(members, speaks) else { return nil }
        if roi.y2 <= roi.y1 || roi.x2 <= roi.x1 { return nil }
        let weights = members.map(\.weight)
        let scales = edgeScales(h: h, w: w)
        let mads: [Double] = (0..<4).map { e in
            let center = weightedMedian(ev[e].values, ev[e].weights)
            return weightedMedian(ev[e].values.map { abs($0 - center) / scales[e] }, ev[e].weights)
        }
        let dispersion = mads.max()!
        let stability = min(max(1 - dispersion / 0.03, 0), 1)
        let angles = members.map(\.correctionAngle)
        let correctionAngle = weightedMedian(angles, weights)
        let angleStability = min(max(1 - weightedMedian(angles.map { abs($0 - correctionAngle) }, weights) / 3, 0), 1)
        let geometryScore = min(max(
            0.55 * weightedMedian(members.map(\.geometryScore), weights) + 0.25 * stability + 0.20 * angleStability,
            0), 1)
        let boundary = weightedMedian(members.map(\.boundaryScore), weights)
        let support = min(1.0, Double(adaptive) / adaptiveThresholdCount)
        let corroboration = min(1.0, Double(structural) / 3)
        let confidence = min(max(
            0.40 * support + 0.25 * stability + 0.20 * boundary + 0.10 * geometryScore + 0.05 * corroboration,
            0), 1)
        if confidence < 0.55 { return nil }
        let insets = sideInsets(roi, h: h, w: w)
        let supportedCount = supported.filter { $0 }.count
        if supportedCount < 3 && (0..<4).contains(where: { !supported[$0] && insets[$0] > maxUnsupportedInset }) {
            return nil
        }
        return Consensus(roi: roi, correctionAngle: correctionAngle, confidence: confidence, geometryScore: geometryScore)
    }

    /// NegPy `_select_consensus_cluster`.
    static func selectConsensus(_ cands: [Candidate], h: Int, w: Int) -> Consensus? {
        let scored: [Scored] = clusterCandidates(cands, h: h, w: w).compactMap { raw in
            let members = dedupeCluster(cands, raw)
            let all = [[Bool]](repeating: [true, true, true, true], count: members.count)
            guard let (roi, supported, _) = medianBox(members, all) else { return nil }
            return Scored(members: members, roi: roi, supported: supported, insets: sideInsets(roi, h: h, w: w))
        }
        var accepted: [([Int], Consensus)] = []
        for (t, s) in scored.enumerated() {
            let all = [[Bool]](repeating: [true, true, true, true], count: s.members.count)
            if let c = evaluate(s.members, all, h: h, w: w) { accepted.append(([t], c)) }
        }
        // A member speaks for a side it supports or that reaches the frame.
        for a in 0..<scored.count {
            for b in (a + 1)..<max(scored.count, a + 1) where scored[a].completes(scored[b], h: h, w: w) {
                let members = scored[a].members + scored[b].members
                let speaks: [[Bool]] = members.map { c in
                    let insets = sideInsets(c.roi, h: h, w: w)
                    return (0..<4).map { c.sides[$0] || insets[$0] <= maxUnsupportedInset }
                }
                if let c = evaluate(members, speaks, h: h, w: w) { accepted.append(([a, b], c)) }
            }
        }
        let merged = Set(accepted.filter { $0.0.count > 1 }.flatMap(\.0))
        func area(_ c: Consensus) -> Int { (c.roi.y2 - c.roi.y1) * (c.roi.x2 - c.roi.x1) }
        var best: Consensus?
        for (parts, c) in accepted {
            if parts.count == 1 && merged.contains(parts[0]) { continue }
            if let b = best, !((c.confidence, area(c)) > (b.confidence, area(b))) { continue }
            best = c
        }
        return best
    }

    // MARK: - Snap

    /// NegPy `_snap_film_bounds_to_bed_gradient`.
    static func snapFilmBounds(_ roi: PixelROI, lum: [Float], h: Int, w: Int) -> PixelROI {
        let yu1 = max(roi.y1, 0), yu2 = min(max(roi.y2, 0), h)
        let xu1 = max(roi.x1, 0), xu2 = min(max(roi.x2, 0), w)
        guard yu2 > yu1, xu2 > xu1 else { return roi }
        var col = [Float](repeating: 0, count: w)
        for y in yu1..<yu2 {
            for c in 0..<w { col[c] += lum[y * w + c] }
        }
        let rows = Float(yu2 - yu1)
        for c in 0..<w { col[c] /= rows }
        let cols = Float(xu2 - xu1)
        let row: [Float] = (0..<h).map { y in
            var s: Float = 0
            for x in xu1..<xu2 { s += lum[y * w + x] }
            return s / cols
        }
        let nx1 = snapEdgeToGradient(col, roi.x1, isStart: true)
        let nx2 = snapEdgeToGradient(col, roi.x2, isStart: false)
        let ny1 = snapEdgeToGradient(row, roi.y1, isStart: true)
        let ny2 = snapEdgeToGradient(row, roi.y2, isStart: false)
        if ny2 - ny1 <= 0 || nx2 - nx1 <= 0 { return roi }
        // Keep the bed-to-film rows inside the box: the refinement after this needs them.
        return PixelROI(y1: max(ny1 - 2, 0), y2: min(ny2 + 2, h), x1: max(nx1 - 2, 0), x2: min(nx2 + 2, w))
    }

    static func smoothSignal(_ signal: [Float], window: Int) -> [Float]? {
        let n = signal.count
        if window <= 1 || n == 0 { return signal }
        if window > 31 || window > n { return nil }
        let k: Float = 1 / Float(window)
        let left = window / 2
        return (0..<n).map { o in
            let lo = max(left - o, 0)
            let hi = min(window, n + left - o)
            var s = 0.0
            for j in lo..<hi { s += Double(signal[o + j - left] * k) }
            return Float(s)
        }
    }

    /// NegPy `_snap_edge_to_gradient` with the film-bounds windows (2% each way, 16 px floor, 3x dominance).
    static func snapEdgeToGradient(_ profile: [Float], _ idx: Int, isStart: Bool) -> Int {
        let n = profile.count
        if n < 8 { return idx }
        guard let sm = smoothSignal(profile, window: max(P.pyRound(0.01 * Double(n)), 3)) else { return idx }
        let grad: [Float] = (0..<(n - 1)).map { abs(sm[$0 + 1] - sm[$0]) }
        let outPx = max(P.pyRound(0.02 * Double(n)), 16)
        let inPx = max(P.pyRound(0.02 * Double(n)), 16)
        let lo = isStart ? max(idx - outPx, 0) : max(idx - inPx, 0)
        let hi = isStart ? min(idx + inPx, n - 1) : min(idx + outPx, n - 1)
        if hi <= lo { return idx }
        let window = Array(grad[lo..<hi])
        let peak = window.max()!
        let median = Autocrop.median(window)
        if Double(peak) < 3.0 * Double(median) + 1e-6 || peak.isNaN || median.isNaN { return idx }
        let tol = Float(1e-7 + 1e-5 * Double(abs(peak)))
        var best: (Int, Int)?
        for (i, v) in window.enumerated() where abs(v - peak) <= tol || v == peak {
            let t = lo + i + 1
            let d = abs(t - idx)
            if best == nil || d < best!.1 { best = (t, d) }
        }
        return best?.0 ?? idx
    }
}
