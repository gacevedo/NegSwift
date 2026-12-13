import Foundation
import Testing
@testable import NegSwiftEngine

/// Port of NegPy `tests/test_bounds_orientation.py` (NegPy 0.71.0, BOUNDS_VERSION 9): a frame whose size does not
/// fill whole analysis blocks meters the same bounds after a quarter turn or a flip.
struct BoundsOrientationTests {
    @Test(arguments: [(1059, 1600), (1060, 1601), (1059, 1601), (1600, 1059), (2050, 3000), (2051, 3001)])
    func boundsDoNotDependOnOrientation(shape: (Int, Int)) {
        let img = frame(height: shape.0, width: shape.1)
        var results: [[Double]] = []
        for turns in 0..<4 {
            for flip in [false, true] {
                let view = img.oriented(rotation: turns, flipHorizontal: flip, flipVertical: false)
                let b = LogNormalization.analyzeBounds(linear: view, analysisBuffer: 0.05)
                results.append([b.floors.0, b.floors.1, b.floors.2, b.ceils.0, b.ceils.1, b.ceils.2])
            }
        }
        for row in results {
            for i in 0..<6 {
                #expect(abs(row[i] - results[0][i]) <= 1e-6)
            }
        }
    }

    @Test func symmetricTrimKeepsWholeBlocksAndMirrors() {
        for b in 2...5 {
            for n in b...(b * 6 + 3) {
                let kept = LogNormalization.symmetricTrimIndices(length: n, block: b)
                #expect(kept.count % b == 0)
                #expect(kept.count >= b)
                // An odd trim of an even length with no room for one more block cannot mirror; NegPy falls back too.
                let unmirrorable = n % 2 == 0 && (n - kept.count) % 2 == 1
                if !unmirrorable {
                    #expect(Set(kept.map { n - 1 - $0 }) == Set(kept))
                }
            }
        }
    }

    /// NegPy `_frame`: uniform noise, bright stripes on columns 1::7, rows ::5 darkened.
    private func frame(height h: Int, width w: Int) -> LinearRGBBuffer {
        var state: UInt64 = 7
        var px = [Float](repeating: 0, count: h * w * 3)
        for y in 0..<h {
            for x in 0..<w {
                for c in 0..<3 {
                    state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                    var v = 0.05 + 0.85 * Float(state >> 40) / Float(1 << 24)
                    if x % 7 == 1 { v = 0.95 }
                    if y % 5 == 0 { v *= 0.2 }
                    px[(y * w + x) * 3 + c] = v
                }
            }
        }
        return LinearRGBBuffer(width: w, height: h, pixels: px)
    }
}
