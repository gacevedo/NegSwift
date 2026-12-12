import Foundation
import Testing
@testable import NegSwiftEngine

/// Square First (NegPy `skew.py`), rotation only.
@Suite struct FrameSkewTests {
    @Test func pcg64MatchesNumPyDefaultRngZero() {
        func draws(_ n: UInt32, _ count: Int) -> [UInt32] {
            var rng = PCG64()
            return (0..<count).map { _ in rng.below(n) }
        }
        #expect(draws(17, 12) == [14, 10, 8, 4, 5, 0, 1, 0, 2, 13, 11, 15])
        #expect(draws(1_000_003, 6) == [850_626, 636_963, 511_138, 269_787, 307_830, 40973])
        #expect(draws(2, 8) == [1, 1, 1, 0, 0, 0, 0, 0])
    }

    @Test(arguments: [0.8, 2.0, -3.0, 4.5, -7.0])
    func tiltedHolderFitUndoesTheTilt(tilt: Double) throws {
        let image = holderScan(width: 900, height: 600).fineRotated(degrees: Float(tilt))
        let angle = try #require(FrameSkew.squaredFineRotation(image, config: PrintConfig()))
        #expect(abs(Double(angle) + tilt) < 0.15)
    }

    @Test func squareHolderNeedsNoTurn() throws {
        let angle = try #require(FrameSkew.squaredFineRotation(holderScan(width: 900, height: 600), config: PrintConfig()))
        #expect(abs(angle) < 0.1)
    }

    @Test func flatFieldIsNotTrusted() {
        let flat = LinearRGBBuffer(width: 300, height: 200, pixels: [Float](repeating: 0.5, count: 300 * 200 * 3))
        #expect(FrameSkew.squaredFineRotation(flat, config: PrintConfig()) == nil)
    }

    @Test func resolveArmedSquaresOnceAndKeysTheAngle() throws {
        let image = holderScan(width: 900, height: 600).fineRotated(degrees: 3)
        var config = PrintConfig()
        config.autoCropEnabled = true
        config.autocropSquare = true
        let first = Autocrop.resolveArmed(image, config: config)
        let resolved = try #require(first.resolved)
        #expect(resolved.squared)
        let angle = try #require(resolved.fineRotation)
        #expect(abs(Double(angle) + 3) < 0.15)
        #expect(first.config.fineRotation == angle)
        #expect(first.config.autocropSquared)
        #expect(resolved.key == Autocrop.detectionKey(first.config))
        #expect(resolved.key.hasSuffix("|square"))
        #expect(Autocrop.resolveArmed(image, config: first.config).resolved == nil)
    }

    @Test func squareFirstLeavesOwnSkewAlone() throws {
        let image = holderScan(width: 900, height: 600).fineRotated(degrees: 3)
        var config = PrintConfig()
        config.autoCropEnabled = true
        config.autocropSquare = true
        config.fineRotation = 1
        let resolved = try #require(Autocrop.resolveArmed(image, config: config).resolved)
        #expect(!resolved.squared)
        #expect(resolved.fineRotation == nil)
    }

    @Test func squareFirstOffNeverTurns() throws {
        let image = holderScan(width: 900, height: 600).fineRotated(degrees: 3)
        var config = PrintConfig()
        config.autoCropEnabled = true
        let out = Autocrop.resolveArmed(image, config: config)
        let resolved = try #require(out.resolved)
        #expect(!resolved.squared)
        #expect(out.config.fineRotation == 0)
        #expect(!resolved.key.hasSuffix("|square"))
    }

    @Test func squaredRenderOrientsWithTheFittedAngle() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("negswift-skew-\(UUID().uuidString).tif")
        defer { try? FileManager.default.removeItem(at: url) }
        let image = holderScan(width: 900, height: 600).fineRotated(degrees: -2.5)
        let samples = image.pixels.map { UInt16(min(max($0, 0), 1) * 65535) }
        try UncompressedTIFF.writeRGB16(width: image.width, height: image.height, samples: samples, to: url)
        NativePipeline.resetWorkingSets()

        var config = PrintConfig.s8Pin
        config.autoCropEnabled = true
        config.autocropSquare = true
        let result = try NativePipeline(pixelBackend: .cpu).renderPrintDetailed(
            path: url.path,
            longEdgePx: 900,
            config: config
        )
        let angle = try #require(result.resolvedAutocrop?.fineRotation)
        #expect(abs(Double(angle) - 2.5) < 0.2)
    }

    @Test func stdioOpenReportsTheSquaredAngle() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("negswift-skew-open-\(UUID().uuidString).tif")
        defer { try? FileManager.default.removeItem(at: url) }
        let image = holderScan(width: 900, height: 600).fineRotated(degrees: 2)
        let samples = image.pixels.map { UInt16(min(max($0, 0), 1) * 65535) }
        try UncompressedTIFF.writeRGB16(width: image.width, height: image.height, samples: samples, to: url)

        let msg = ProtocolServer().handleMessage(
            """
            {"id":"open-sq","method":"open","params":{"path":"\(url.path)","config":{"crop_from_auto":true,"autocrop_square":true}}}
            """
        )
        let result = try #require(msg["result"] as? [String: Any])
        #expect(result["autocrop_squared"] as? Bool == true)
        let angle = try #require((result["suggested_fine_rotation"] as? NSNumber)?.doubleValue)
        #expect(abs(angle + 2) < 0.15)
        #expect((result["crop_detect_key"] as? String)?.hasSuffix("|square") == true)
    }

    /// Bright bed, dark film frame with a lighter picture area and some picture detail inside.
    private func holderScan(width: Int, height: Int) -> LinearRGBBuffer {
        var px = [Float](repeating: 0.95, count: width * height * 3)
        let fy1 = Int(0.12 * Double(height)), fy2 = Int(0.88 * Double(height))
        let fx1 = Int(0.10 * Double(width)), fx2 = Int(0.90 * Double(width))
        let iy1 = fy1 + Int(0.05 * Double(height)), iy2 = fy2 - Int(0.05 * Double(height))
        let ix1 = fx1 + Int(0.04 * Double(width)), ix2 = fx2 - Int(0.04 * Double(width))
        for y in fy1..<fy2 {
            for x in fx1..<fx2 {
                var v: Float = 0.08
                if y >= iy1, y < iy2, x >= ix1, x < ix2 {
                    v = 0.25 + 0.15 * Float(sin(Double(x) * 0.05) * cos(Double(y) * 0.03))
                }
                let i = (y * width + x) * 3
                px[i] = v
                px[i + 1] = v
                px[i + 2] = v
            }
        }
        return LinearRGBBuffer(width: width, height: height, pixels: px)
    }
}
