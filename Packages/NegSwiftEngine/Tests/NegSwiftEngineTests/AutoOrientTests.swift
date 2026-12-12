import CoreGraphics
import Foundation
import Testing
import Vision
@testable import NegSwiftEngine

/// NegSwift auto-orient (people upright by face roll). Not a NegPy port.
@Suite struct AutoOrientTests {
    @Test func rollMapsToTheTurnThatStandsTheHeadUp() {
        func face(_ roll: Double) -> [AutoOrient.Face] { [AutoOrient.Face(roll: roll, confidence: 0.9, area: 0.02)] }
        #expect(AutoOrient.decide(face(3)) == 0)
        #expect(AutoOrient.decide(face(14)) == 0)
        #expect(AutoOrient.decide(face(89)) == 3)
        #expect(AutoOrient.decide(face(-92)) == 1)
        #expect(AutoOrient.decide(face(178)) == 2)
        #expect(AutoOrient.decide(face(-179)) == 2)
    }

    @Test func ambiguousOrWeakFacesLeaveTheFrameAlone() {
        #expect(AutoOrient.decide([]) == nil)
        #expect(AutoOrient.decide([.init(roll: 45, confidence: 0.9, area: 0.02)]) == nil)
        #expect(AutoOrient.decide([.init(roll: 90, confidence: 0.3, area: 0.02)]) == nil)
        let split = [AutoOrient.Face(roll: 90, confidence: 0.9, area: 0.02), .init(roll: 0, confidence: 0.9, area: 0.02)]
        #expect(AutoOrient.decide(split) == nil)
    }

    @Test func largerFacesOutvoteABackgroundFace() {
        let faces = [AutoOrient.Face(roll: 90, confidence: 0.85, area: 0.05), .init(roll: 0, confidence: 0.8, area: 0.004)]
        #expect(AutoOrient.decide(faces) == 3)
    }

    /// Scores are ordered up, right, down, left; right shows a figure lying head-left upright (rotation 3).
    @Test func poseNeedsAClearWinner() {
        #expect(AutoOrient.decidePose([0.58, 0.16, 0, 0.15]) == 0)
        #expect(AutoOrient.decidePose([0, 0.69, 0, 0]) == 3)
        #expect(AutoOrient.decidePose([0, 0, 0.6, 0]) == 2)
        #expect(AutoOrient.decidePose([0, 0, 0, 0.5]) == 1)
        #expect(AutoOrient.decidePose([0.06, 0.44, 0.17, 0]) == 3)
        #expect(AutoOrient.decidePose([0, 0.3, 0, 0]) == nil)
        #expect(AutoOrient.decidePose([0.5, 0.6, 0, 0]) == nil)
        #expect(AutoOrient.decidePose([0, 0, 0, 0]) == nil)
        #expect(AutoOrient.decidePose([0.9]) == nil)
    }

    /// With every face hidden, body pose alone still stands the sideways portrait up.
    @Test(.enabled(if: RawDecode.isAvailable && localPortrait() != nil))
    func bodyPoseTurnsAPortraitWithItsFaceHidden() throws {
        let url = try #require(localPortrait())
        let preview = try NativePipeline().decode(path: url.path, maxLongEdge: Autocrop.detectResolution, analysisOversample: true)
        let image = try #require(AutoOrient.quickPositive(preview, invert: true))
        let hidden = try blankFaces(image)
        #expect(try AutoOrient.detectFaces(hidden).isEmpty)
        #expect(AutoOrient.quarterTurns(hidden) == 3)
    }

    /// Joint positions read off `pet.TIF` (lying dog) at a correct and at a 90°-off orientation.
    @Test func animalMustLieAcrossTheFrameHeadUp() {
        let wide = CGSize(width: 1800, height: 800)
        let tall = CGSize(width: 800, height: 1800)
        let upright = AutoOrient.animalScore(
            neck: CGPoint(x: 0.42, y: 0.55), neckConfidence: 0.4,
            tail: CGPoint(x: 0.71, y: 0.39), tailConfidence: 0.5,
            noseConfidence: 0.9, eyeConfidence: 0.9, orientedSize: wide
        )
        #expect(abs(upright - 0.9) < 1e-6)
        // Quarter turn off: the detector still finds the dog head-up, but its body runs up the frame.
        #expect(AutoOrient.animalScore(
            neck: CGPoint(x: 0.56, y: 0.60), neckConfidence: 0.3,
            tail: CGPoint(x: 0.41, y: 0.25), tailConfidence: 0.6,
            noseConfidence: 0.8, eyeConfidence: 0.8, orientedSize: tall
        ) == 0)
        // Upside down: lying across, tail end above the head end.
        #expect(AutoOrient.animalScore(
            neck: CGPoint(x: 0.58, y: 0.46), neckConfidence: 0.3,
            tail: CGPoint(x: 0.24, y: 0.59), tailConfidence: 0.5,
            noseConfidence: 0.5, eyeConfidence: 0.2, orientedSize: wide
        ) == 0)
        // Weak joints never count.
        #expect(AutoOrient.animalScore(
            neck: CGPoint(x: 0.42, y: 0.55), neckConfidence: 0.1,
            tail: CGPoint(x: 0.71, y: 0.39), tailConfidence: 0.5,
            noseConfidence: 0.9, eyeConfidence: 0.9, orientedSize: wide
        ) == 0)
    }

    /// Positive scan of a lying dog (`NEGSWIFT_AUTO_ORIENT_PET`, e.g. `pet.TIF`), upright as scanned.
    /// Each quarter turn of the frame must be undone, and the people checks must not claim it.
    @Test(.enabled(if: localPet() != nil))
    func petIsTurnedUprightFromEveryQuarterTurn() throws {
        let url = try #require(localPet())
        let preview = try NativePipeline().decode(path: url.path, maxLongEdge: Autocrop.detectResolution, analysisOversample: true)
        for k in 0..<4 {
            let turned = preview.rotatedQuarterTurnsCCW(k)
            #expect(AutoOrient.quarterTurns(turned, processMode: .transparency) == (4 - k) % 4)
        }
    }

    @Test func faceFreeScanIsNotTurned() {
        let flat = LinearRGBBuffer(width: 300, height: 200, pixels: [Float](repeating: 0.4, count: 300 * 200 * 3))
        #expect(AutoOrient.quarterTurns(flat, processMode: .colorNegative) == nil)
    }

    @Test func onlyAnUntouchedFrameIsChecked() {
        let on: [String: Any] = [AutoOrient.enabledKey: true]
        #expect(AutoOrient.needsCheck(on, config: PrintConfig()))
        #expect(!AutoOrient.needsCheck([:], config: PrintConfig()))
        #expect(!AutoOrient.needsCheck(on.merging([AutoOrient.checkedKey: true]) { $1 }, config: PrintConfig()))
        var turned = PrintConfig()
        turned.rotation = 1
        #expect(!AutoOrient.needsCheck(on, config: turned))
        var cropped = PrintConfig()
        cropped.cropRect = NormalizedCropRect(x1: 0.1, y1: 0.1, x2: 0.9, y2: 0.9)
        #expect(!AutoOrient.needsCheck(on, config: cropped))
    }

    /// Camera-scan RAF of a sideways portrait (`NEGSWIFT_AUTO_ORIENT_RAF`, e.g. `_DSF9238.RAF`).
    /// Turning the frame by k quarter turns must change the answer by k: the sign convention holds both ways.
    @Test(.enabled(if: RawDecode.isAvailable && localPortrait() != nil))
    func sidewaysPortraitAnswerFollowsTheFrame() throws {
        let url = try #require(localPortrait())
        let preview = try NativePipeline().decode(path: url.path, maxLongEdge: Autocrop.detectResolution, analysisOversample: true)
        let base = try #require(AutoOrient.quarterTurns(preview, processMode: .colorNegative))
        #expect(base != 0)
        for k in 1...3 {
            let turned = preview.rotatedQuarterTurnsCCW(k)
            #expect(AutoOrient.quarterTurns(turned, processMode: .colorNegative) == ((base - k) % 4 + 4) % 4)
        }
    }

    @Test(.enabled(if: RawDecode.isAvailable && localPortrait() != nil))
    func stdioOpenTurnsBeforeAutoCrop() throws {
        let source = try #require(localPortrait())
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("negswift-orient-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let scan = dir.appendingPathComponent(source.lastPathComponent)
        try FileManager.default.copyItem(at: source, to: scan)
        let msg = ProtocolServer().handleMessage(
            """
            {"id":"o","method":"open","params":{"path":"\(scan.path)","config":{"crop_from_auto":true,"negswift_auto_orient":true}}}
            """
        )
        let result = try #require(msg["result"] as? [String: Any])
        let turns = try #require((result["suggested_rotation"] as? NSNumber)?.intValue)
        #expect(turns != 0)
        #expect(result[AutoOrient.checkedKey] as? Bool == true)
        #expect((result["crop_detect_key"] as? String)?.hasPrefix("\(turns)|") == true)
    }
}

/// Paints over every detected face (with margin) in mid gray.
private func blankFaces(_ image: CGImage) throws -> CGImage {
    let request = VNDetectFaceRectanglesRequest()
    try VNImageRequestHandler(cgImage: image, orientation: .up).perform([request])
    let w = image.width, h = image.height
    let ctx = try #require(CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ))
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    ctx.setFillColor(gray: 0.5, alpha: 1)
    for face in request.results ?? [] {
        let b = face.boundingBox.insetBy(dx: -face.boundingBox.width * 0.35, dy: -face.boundingBox.height * 0.35)
        ctx.fill(CGRect(x: b.minX * CGFloat(w), y: b.minY * CGFloat(h), width: b.width * CGFloat(w), height: b.height * CGFloat(h)))
    }
    return try #require(ctx.makeImage())
}

private func localPet() -> URL? {
    guard let path = ProcessInfo.processInfo.environment["NEGSWIFT_AUTO_ORIENT_PET"], !path.isEmpty else { return nil }
    let url = URL(fileURLWithPath: path)
    return FileManager.default.fileExists(atPath: url.path) ? url : nil
}

private func localPortrait() -> URL? {
    guard let path = ProcessInfo.processInfo.environment["NEGSWIFT_AUTO_ORIENT_RAF"], !path.isEmpty else { return nil }
    let url = URL(fileURLWithPath: path)
    return FileManager.default.fileExists(atPath: url.path) ? url : nil
}
