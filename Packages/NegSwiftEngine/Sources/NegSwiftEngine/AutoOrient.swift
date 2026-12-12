import CoreGraphics
import Foundation
import Vision

/// NegSwift-only (not in NegPy): the quarter turn that stands people upright, read off face roll.
/// Runs on a quick positive of the open-time detection buffer, before auto crop, so the crop and
/// Square First are found on the turned frame. Frames with no confident faces are left alone.
public enum AutoOrient: Sendable {
    /// Long edge of the image Vision reads; faces stay findable and the check stays cheap.
    public static let workingEdge = 512
    static let minFaceConfidence: Float = 0.6
    /// A roll further than this from a quarter turn is a tilted head, not an orientation.
    static let rollTolerance = 30.0
    /// Share of the face weight the winning turn must hold.
    static let minAgreement = 2.0 / 3.0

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
        guard let faces = try? detectFaces(image) else { return nil }
        return decide(faces)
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
        }
    }
}
