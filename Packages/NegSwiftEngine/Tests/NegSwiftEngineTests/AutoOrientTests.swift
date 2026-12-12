import Foundation
import Testing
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

private func localPortrait() -> URL? {
    guard let path = ProcessInfo.processInfo.environment["NEGSWIFT_AUTO_ORIENT_RAF"], !path.isEmpty else { return nil }
    let url = URL(fileURLWithPath: path)
    return FileManager.default.fileExists(atPath: url.path) ? url : nil
}
