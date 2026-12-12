import Foundation
import Testing
@testable import NegSwiftEngine

/// NegPy `detect.rs` port: primitives against the `negpy_core` unit tests, and the consensus box.
struct FilmBoundsDetectTests {
    @Test func externalContourOfASquareIsItsFourCorners() {
        let (h, w) = (6, 7)
        var img = [UInt8](repeating: 0, count: h * w)
        for y in 1..<4 { for x in 2..<6 { img[y * w + x] = 255 } }
        let c = DetectPrimitives.findExternalContours(img, width: w, height: h)
        #expect(c.count == 1)
        #expect(c[0].map { [$0.x, $0.y] } == [[2, 1], [2, 3], [5, 3], [5, 1]])
    }

    @Test func externalContoursSkipHoles() {
        let (h, w) = (9, 9)
        var img = [UInt8](repeating: 0, count: h * w)
        img[w + 1] = 1
        for y in 3..<8 { for x in 3..<8 { img[y * w + x] = 1 } }
        img[5 * w + 5] = 0
        let c = DetectPrimitives.findExternalContours(img, width: w, height: h)
        #expect(c.count == 2)
        #expect(c[1].map { [$0.x, $0.y] } == [[1, 1]])
    }

    @Test func minAreaRectOfAnAxisAlignedRect() {
        let r = DetectPrimitives.minAreaRect([(2, 3), (12, 3), (12, 8), (2, 8)])
        #expect(r.center == (7.0, 5.5))
        #expect([r.size.0, r.size.1].sorted() == [5, 10])
    }

    @Test func fillConvexPolyCoversTheSquare() {
        var mask = [UInt8](repeating: 0, count: 100)
        DetectPrimitives.fillConvexPoly(&mask, width: 10, height: 10, [(2, 2), (6, 2), (6, 6), (2, 6)])
        #expect(mask.filter { $0 == 1 }.count == 25)
    }

    @Test func fixedPointKernelSumsTo256() {
        #expect(DetectPrimitives.gaussianKernelU8(5) == [16, 64, 96, 64, 16])
        #expect(DetectPrimitives.gaussianKernelU8(7).reduce(0, +) == 256)
    }

    @Test func otsuSplitsTwoLevels() {
        let img = [UInt8](repeating: 20, count: 500) + [UInt8](repeating: 200, count: 500)
        let t = DetectPrimitives.otsuThreshold(img)
        #expect(t >= 20 && t < 200)
    }

    @Test func morphologyIgnoresTheBorder() {
        var img = [UInt8](repeating: 255, count: 25)
        img[12] = 0
        let eroded = DetectPrimitives.morphology(img, width: 5, height: 5, op: .erode, ksize: 3, iterations: 1)
        #expect(eroded[0] == 255)
        #expect(eroded[6] == 0)
        #expect(eroded.filter { $0 == 0 }.count == 9)
    }

    /// A camera-scan holder whose far edge leaks a thin vertical line of light. The line is not film:
    /// the box ends at the film edge, so the holder stays out of the crop and the meter.
    @Test func holderSeamStaysOutOfTheFilmBox() {
        let (w, h) = (1500, 1000)
        let film = PixelROI(y1: 80, y2: 920, x1: 100, x2: 1150)
        var px = [Float](repeating: 0.004, count: w * h * 3)
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 3
                if y >= film.y1 && y < film.y2 && x >= film.x1 && x < film.x2 {
                    let shade: Float = ((x / 90 + y / 70) % 3 == 0) ? 0.55 : 1
                    px[i] = 0.62 * shade
                    px[i + 1] = 0.34 * shade
                    px[i + 2] = 0.16 * shade
                } else if x >= 1400 && x < 1403 && y >= 100 && y < 900 {
                    px[i] = 0.8
                    px[i + 1] = 0.8
                    px[i + 2] = 0.8
                }
            }
        }
        let image = LinearRGBBuffer(width: w, height: h, pixels: px)
        let box = Autocrop.detectFilmBounds(image)
        #expect(box != nil)
        guard let box else { return }
        #expect(abs(box.x2 - film.x2) <= 12)
        #expect(abs(box.x1 - film.x1) <= 12)
        let roi = Autocrop.autocropCoords(image, targetRatio: "Free")
        #expect(roi.x2 <= film.x2)
    }

    /// Square First on a Fuji camera scan with a holder seam: the squared crop stops at the film edge.
    /// Skip if the local file is missing.
    @Test func squaredCropOnHolderSeamScanExcludesTheHolder() throws {
        let path = "/Users/gacevedo/Downloads/sample-raw-scans/_DSF9229.RAF"
        try #require(FileManager.default.fileExists(atPath: path))
        let preview = try NativePipeline().decode(path: path, maxLongEdge: Autocrop.detectResolution, analysisOversample: true)
        var config = PrintConfig.s8Pin
        config.autoCropEnabled = true
        config.autocropSquare = true
        let resolved = Autocrop.resolveArmed(preview, config: config).resolved
        #expect(resolved != nil)
        guard let resolved else { return }
        #expect(resolved.squared)
        #expect(abs(Double(resolved.fineRotation ?? 0) - 1.057) < 0.05)
        // The opaque holder starts near x = 0.78 of the scan.
        #expect(resolved.rect.x2 < 0.78)
        #expect(resolved.rect.x2 > 0.72)
    }
}
