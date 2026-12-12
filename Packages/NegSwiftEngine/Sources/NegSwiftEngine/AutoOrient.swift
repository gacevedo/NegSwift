import CoreGraphics
import Foundation
import Vision

/// NegSwift-only (not in NegPy): the quarter turn that stands people and pets upright. Face roll
/// decides first; when no face settles it (backs of heads, small figures), human body pose does, then
/// animal body pose when Vision recognizes a cat or dog. Runs on a quick
/// positive of the open-time detection buffer, before auto crop, so the crop and Square First are
/// found on the turned frame. Frames where neither settles it are left alone.
public enum AutoOrient: Sendable {
    /// Long edge of the image Vision reads; faces stay findable and the check stays cheap.
    public static let workingEdge = 512
    static let minFaceConfidence: Float = 0.6
    /// A roll further than this from a quarter turn is a tilted head, not an orientation.
    static let rollTolerance = 30.0
    /// Share of the face weight the winning turn must hold.
    static let minAgreement = 2.0 / 3.0
    /// Pose score (mean neck and shoulder confidence) the winning orientation must reach.
    static let minPoseScore = 0.4
    /// The winning orientation must score this many times the runner-up.
    static let minPoseLead = 2.0
    /// Recognizer confidence that lets the animal pose check run; most frames have no animal.
    static let minAnimalConfidence: Float = 0.5
    /// Vision orientations tried for pose, and the `rotation` that shows each one upright.
    static let poseOrientations: [(CGImagePropertyOrientation, Int)] = [(.up, 0), (.right, 3), (.down, 2), (.left, 1)]

    /// NegSwift sidecar extras: the frame wants the check, and the check has run.
    public static let enabledKey = "negswift_auto_orient"
    public static let checkedKey = "negswift_auto_orient_checked"

    /// Only an untouched frame is turned: no rotation, flip, crop or Fine Rotation of its own.
    public static func needsCheck(_ flat: [String: Any], config: PrintConfig) -> Bool {
        guard PrintConfig.boolValue(flat[enabledKey]) == true,
              PrintConfig.boolValue(flat[checkedKey]) != true
        else { return false }
        return config.rotation == 0 && !config.flipHorizontal && !config.flipVertical
            && config.cropRect == nil && config.fineRotation == 0
    }

    public struct Face: Sendable, Equatable {
        /// Head roll in degrees as Vision reports it for the image as given.
        public var roll: Double
        public var confidence: Float
        /// Normalized box area.
        public var area: Double

        public init(roll: Double, confidence: Float, area: Double) {
            self.roll = roll
            self.confidence = confidence
            self.area = area
        }
    }

    /// `rotation` (quarter turns CCW, as `PrintConfig.rotation`) that makes the faces upright, or nil.
    public static func quarterTurns(_ linear: LinearRGBBuffer, processMode: FilmProcessMode?) -> Int? {
        guard let image = quickPositive(linear, invert: processMode != .transparency) else { return nil }
        return quarterTurns(image)
    }

    static func quarterTurns(_ image: CGImage) -> Int? {
        if let faces = try? detectFaces(image), let turns = decide(faces) {
            return turns
        }
        if let scores = try? poseScores(image), let turns = decidePose(scores) {
            return turns
        }
        guard (try? hasAnimal(image)) == true, let scores = try? animalScores(image) else { return nil }
        return decidePose(scores)
    }

    static func hasAnimal(_ image: CGImage) throws -> Bool {
        let request = VNRecognizeAnimalsRequest()
        try VNImageRequestHandler(cgImage: image, orientation: .up).perform([request])
        return (request.results ?? []).contains { $0.confidence >= minAnimalConfidence }
    }

    /// Animal pose is found at most orientations, so a turn counts only where the body lies across the
    /// frame (neck to tail closer to horizontal, in pixels) with the head end above the tail end.
    /// A sitting animal, upright along that axis, scores nothing and leaves the frame alone.
    static func animalScores(_ image: CGImage) throws -> [Double] {
        try poseOrientations.map { orientation, _ in
            let request = VNDetectAnimalBodyPoseRequest()
            try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
            let sideways = orientation == .right || orientation == .left
            let size = CGSize(
                width: sideways ? image.height : image.width,
                height: sideways ? image.width : image.height
            )
            var best = 0.0
            for body in request.results ?? [] {
                guard let neck = try? body.recognizedPoint(.neck),
                      let tail = try? body.recognizedPoint(.tailTop),
                      let nose = try? body.recognizedPoint(.nose)
                else { continue }
                let eye = max(
                    (try? body.recognizedPoint(.leftEye))?.confidence ?? 0,
                    (try? body.recognizedPoint(.rightEye))?.confidence ?? 0
                )
                best = max(best, animalScore(
                    neck: neck.location, neckConfidence: neck.confidence,
                    tail: tail.location, tailConfidence: tail.confidence,
                    noseConfidence: nose.confidence, eyeConfidence: eye,
                    orientedSize: size
                ))
            }
            return best
        }
    }

    /// Head confidence when the animal lies across the frame head-up, else 0. Points are Vision's
    /// normalized coordinates (origin bottom-left) in the oriented image of `orientedSize`.
    public static func animalScore(
        neck: CGPoint, neckConfidence: Float,
        tail: CGPoint, tailConfidence: Float,
        noseConfidence: Float, eyeConfidence: Float,
        orientedSize: CGSize
    ) -> Double {
        guard neckConfidence > 0.2, tailConfidence > 0.2, noseConfidence > 0.3 else { return 0 }
        let dx = Double((tail.x - neck.x) * orientedSize.width)
        let dy = Double((tail.y - neck.y) * orientedSize.height)
        guard abs(dx) > abs(dy), neck.y > tail.y else { return 0 }
        return Double(noseConfidence + eyeConfidence) / 2
    }

    /// Clear winner among the four pose scores (ordered as ``poseOrientations``), as a `rotation`.
    public static func decidePose(_ scores: [Double]) -> Int? {
        guard scores.count == poseOrientations.count,
              let best = scores.indices.max(by: { scores[$0] < scores[$1] })
        else { return nil }
        let runnerUp = scores.indices.filter { $0 != best }.map { scores[$0] }.max() ?? 0
        guard scores[best] >= minPoseScore, scores[best] >= minPoseLead * runnerUp else { return nil }
        return poseOrientations[best].1
    }

    /// The pose model only finds upright bodies, so each orientation is tried. A body counts where its
    /// nose, when seen, sits above its neck: an upside-down figure read as upright does not score.
    static func poseScores(_ image: CGImage) throws -> [Double] {
        try poseOrientations.map { orientation, _ in
            let request = VNDetectHumanBodyPoseRequest()
            try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
            var best = 0.0
            for body in request.results ?? [] {
                guard let neck = try? body.recognizedPoint(.neck),
                      let left = try? body.recognizedPoint(.leftShoulder),
                      let right = try? body.recognizedPoint(.rightShoulder)
                else { continue }
                if let nose = try? body.recognizedPoint(.nose), nose.confidence > 0.3, neck.confidence > 0.3,
                   nose.location.y < neck.location.y
                {
                    continue
                }
                best = max(best, Double(neck.confidence + left.confidence + right.confidence) / 3)
            }
            return best
        }
    }

    /// The turn most faces agree on. Roll +90° means the head points left, so a clockwise turn
    /// (rotation 3) stands it up; -90° needs a counter-clockwise turn (rotation 1).
    public static func decide(_ faces: [Face]) -> Int? {
        var weight = [Double](repeating: 0, count: 4)
        var total = 0.0
        for face in faces where face.confidence >= minFaceConfidence {
            let snapped = (face.roll / 90).rounded()
            guard abs(face.roll - snapped * 90) <= rollTolerance else { continue }
            let turns = ((Int(-snapped) % 4) + 4) % 4
            let w = Double(face.confidence) * max(face.area, 1e-4)
            weight[turns] += w
            total += w
        }
        guard total > 0, let best = weight.indices.max(by: { weight[$0] < weight[$1] }) else { return nil }
        return weight[best] / total >= minAgreement ? best : nil
    }

    static func detectFaces(_ image: CGImage) throws -> [Face] {
        let request = VNDetectFaceRectanglesRequest()
        try VNImageRequestHandler(cgImage: image, orientation: .up).perform([request])
        return (request.results ?? []).compactMap { face in
            guard let roll = face.roll?.doubleValue else { return nil }
            return Face(
                roll: roll * 180 / Double.pi,
                confidence: face.confidence,
                area: Double(face.boundingBox.width * face.boundingBox.height)
            )
        }
    }

    /// Small display-ready positive for detection only: per-channel 0.5–99.5 % stretch, inverted for
    /// negatives, display gamma. Not a render; the print pipeline never sees it.
    static func quickPositive(_ linear: LinearRGBBuffer, invert: Bool) -> CGImage? {
        let longest = max(linear.width, linear.height)
        guard longest >= 16 else { return nil }
        let scale = min(1, Double(workingEdge) / Double(longest))
        let small = scale < 1
            ? Autocrop.areaResized(
                linear,
                width: max(1, Int((Double(linear.width) * scale).rounded())),
                height: max(1, Int((Double(linear.height) * scale).rounded()))
            )
            : linear
        let n = small.width * small.height
        var lo = [Float](repeating: 0, count: 3)
        var span = [Float](repeating: 1, count: 3)
        for c in 0..<3 {
            var channel = [Float](repeating: 0, count: n)
            for i in 0..<n { channel[i] = small.pixels[i * 3 + c] }
            lo[c] = Autocrop.percentile(channel, 0.5)
            span[c] = max(Autocrop.percentile(channel, 99.5) - lo[c], 1e-6)
        }
        let gamma: [UInt8] = (0..<1024).map { UInt8((pow(Double($0) / 1023, 1 / 2.2) * 255).rounded()) }
        var bytes = [UInt8](repeating: 255, count: n * 4)
        for i in 0..<n {
            for c in 0..<3 {
                var v = (small.pixels[i * 3 + c] - lo[c]) / span[c]
                v = min(max(invert ? 1 - v : v, 0), 1)
                bytes[i * 4 + c] = gamma[Int(v * 1023)]
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(bytes) as CFData)
        else { return nil }
        return CGImage(
            width: small.width,
            height: small.height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: small.width * 4,
            space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    /// Load Vision's face model off the critical path, so the first frame does not wait for it.
    public static func prewarm() {
        let blank = LinearRGBBuffer(width: 32, height: 32, pixels: [Float](repeating: 0.5, count: 32 * 32 * 3))
        if let image = quickPositive(blank, invert: false) {
            _ = try? detectFaces(image)
            _ = try? poseScores(image)
            _ = try? hasAnimal(image)
            _ = try? animalScores(image)
        }
    }
}
