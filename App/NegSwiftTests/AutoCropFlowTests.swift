//
//  AutoCropFlowTests.swift
//  NegSwiftTests
//
//  Auto crop end to end: open suggestion, render freeze, and geometry edits on a frozen crop.
//

import AppKit
import Foundation
import Testing
@testable import NegSwift
import NegSwiftEngine

/// Native backend with the edit states the session sends at each step.
@Suite(.serialized)
struct AutoCropBackendFlowTests {
    @Test func defaultEditRenderResolvesAndCrops() async throws {
        let url = try writeHolderTIFF(width: 300, height: 200)
        defer { try? FileManager.default.removeItem(at: url) }
        NativePipeline.resetWorkingSets()
        let backend = NativeEngineBackend()

        let result = try await render(backend, url: url, edit: FrameEditState())
        let rect = try #require(result.metrics?.autocropResolvedRect)
        #expect(rect.count == 4)
        #expect(result.metrics?.autocropResolvedKey?.isEmpty == false)
        #expect(result.width < 300)
        #expect(result.height < 200)
    }

    @Test func frozenAutoCropRendersCroppedWithoutRedetect() async throws {
        let url = try writeHolderTIFF(width: 300, height: 200)
        defer { try? FileManager.default.removeItem(at: url) }
        NativePipeline.resetWorkingSets()
        let backend = NativeEngineBackend()

        let first = try await render(backend, url: url, edit: FrameEditState())
        let frozen = try frozenEdit(from: first)
        let second = try await render(backend, url: url, edit: frozen)
        #expect(second.metrics?.autocropResolvedRect == nil)
        #expect(second.width == first.width)
        #expect(second.height == first.height)
    }

    /// The session keeps `crop_from_auto` and rotates the stored rect; the stored key is stale,
    /// so the engine must re-detect on the rotated frame (NegPy `_resolve_armed_autocrop`).
    @Test func rotatingFrozenAutoCropRedetectsUnderNewKey() async throws {
        let url = try writeHolderTIFF(width: 300, height: 200)
        defer { try? FileManager.default.removeItem(at: url) }
        NativePipeline.resetWorkingSets()
        let backend = NativeEngineBackend()

        let first = try await render(backend, url: url, edit: FrameEditState())
        var rotated = try frozenEdit(from: first)
        rotated.rotation = 1
        rotated.manualCropRect = rotated.manualCropRect?.rotated(quarterTurnsCCW: 1)

        let result = try await render(backend, url: url, edit: rotated)
        #expect(result.width < result.height)
        let key = try #require(result.metrics?.autocropResolvedKey)
        #expect(key != first.metrics?.autocropResolvedKey)
        #expect(key.hasPrefix("1|"))
    }

    @Test func fineRotationOnFrozenAutoCropRedetects() async throws {
        let url = try writeHolderTIFF(width: 300, height: 200)
        defer { try? FileManager.default.removeItem(at: url) }
        NativePipeline.resetWorkingSets()
        let backend = NativeEngineBackend()

        let first = try await render(backend, url: url, edit: FrameEditState())
        var tilted = try frozenEdit(from: first)
        tilted.fineRotation = 2

        let result = try await render(backend, url: url, edit: tilted)
        #expect(result.metrics?.autocropResolvedRect != nil)
    }

    @Test func cropToolPreviewKeepsFrozenRectWhileRotating() async throws {
        let url = try writeHolderTIFF(width: 300, height: 200)
        defer { try? FileManager.default.removeItem(at: url) }
        NativePipeline.resetWorkingSets()
        let backend = NativeEngineBackend()

        let first = try await render(backend, url: url, edit: FrameEditState())
        var tilted = try frozenEdit(from: first)
        tilted.fineRotation = 2
        let result = try await backend.render(
            path: url.path,
            longEdgePx: 300,
            preferGPU: false,
            config: tilted,
            cropPreviewFull: true,
            stripThumbnail: false,
            previewFormat: .jpeg,
            jpegQuality: 90
        )
        #expect(result.metrics?.autocropResolvedRect == nil)
    }

    @Test func tiltedScanRenderSquaresAndReportsTheAngle() async throws {
        let url = try writeHolderTIFF(width: 600, height: 400, tilt: 3)
        defer { try? FileManager.default.removeItem(at: url) }
        NativePipeline.resetWorkingSets()
        let backend = NativeEngineBackend()

        let result = try await render(backend, url: url, edit: FrameEditState())
        #expect(result.metrics?.autocropSquared == true)
        let angle = try #require(result.metrics?.autocropResolvedFineRotation)
        #expect(abs(angle + 3) < 0.2)

        let frozen = try frozenEdit(from: result)
        let again = try await render(backend, url: url, edit: frozen)
        #expect(again.metrics?.autocropResolvedRect == nil)
        #expect(again.width == result.width)
    }

    @Test func openSuggestsTheSquaredAngle() async throws {
        let url = try writeHolderTIFF(width: 600, height: 400, tilt: -2)
        defer { try? FileManager.default.removeItem(at: url) }
        NativePipeline.resetWorkingSets()
        let backend = NativeEngineBackend()

        let result = try await backend.open(path: url.path, includeSplash: true, config: FrameEditState())
        #expect(result.autocropSquared == true)
        let angle = try #require(result.suggestedFineRotation)
        #expect(abs(angle - 2) < 0.2)
        #expect(result.cropDetectKey?.hasSuffix("|square") == true)
    }

    @Test func straightenOffLeavesTiltedScanAlone() async throws {
        let url = try writeHolderTIFF(width: 600, height: 400, tilt: 3)
        defer { try? FileManager.default.removeItem(at: url) }
        NativePipeline.resetWorkingSets()
        let backend = NativeEngineBackend()

        var edit = FrameEditState()
        edit.autocropSquare = false
        let result = try await render(backend, url: url, edit: edit)
        #expect(result.metrics?.autocropResolvedRect != nil)
        #expect(result.metrics?.autocropSquared == nil)
        #expect(result.metrics?.autocropResolvedFineRotation == nil)
    }

    @Test func manualCropIsNeverRedetected() async throws {
        let url = try writeHolderTIFF(width: 300, height: 200)
        defer { try? FileManager.default.removeItem(at: url) }
        NativePipeline.resetWorkingSets()
        let backend = NativeEngineBackend()

        var manual = FrameEditState()
        manual.autoCropEnabled = false
        manual.manualCropRect = NormalizedRect(x1: 0.3, y1: 0.3, x2: 0.7, y2: 0.7)
        manual.rotation = 1
        let result = try await render(backend, url: url, edit: manual)
        #expect(result.metrics?.autocropResolvedRect == nil)
    }

    private func frozenEdit(from result: RenderResult) throws -> FrameEditState {
        let parts = try #require(result.metrics?.autocropResolvedRect)
        var edit = FrameEditState()
        edit.manualCropRect = NormalizedRect(x1: parts[0], y1: parts[1], x2: parts[2], y2: parts[3])
        edit.cropFromAuto = true
        edit.cropDetectKey = result.metrics?.autocropResolvedKey ?? ""
        edit.autoCropEnabled = false
        edit.fineRotation = result.metrics?.autocropResolvedFineRotation ?? 0
        edit.autocropSquared = result.metrics?.autocropSquared == true
        return edit
    }

    private func render(_ backend: NativeEngineBackend, url: URL, edit: FrameEditState) async throws -> RenderResult {
        try await backend.render(
            path: url.path,
            longEdgePx: 300,
            preferGPU: false,
            config: edit,
            cropPreviewFull: false,
            stripThumbnail: false,
            previewFormat: .jpeg,
            jpegQuality: 90
        )
    }
}

/// Sidecar save/load through the native backend: the crop state survives a round trip.
@Suite(.serialized)
struct AutoCropSidecarTests {
    private func roundTrip(_ edit: FrameEditState, over prior: FrameEditState? = nil) async throws -> (FrameEditState, [String: Any]) {
        let url = try writeHolderTIFF(width: 120, height: 80)
        defer {
            try? FileManager.default.removeItem(at: url)
            _ = try? SidecarStore.delete(forScanPath: url.path)
        }
        let backend = NativeEngineBackend()
        if let prior {
            _ = try await backend.saveConfig(path: url.path, config: prior)
        }
        _ = try await backend.saveConfig(path: url.path, config: edit)
        let raw = try #require(try SidecarStore.readRaw(forScanPath: url.path))
        let loaded = try await backend.loadConfig(path: url.path)
        return (FrameEditState.fromFlatConfig(loaded.config.mapValues(\.anyValue)), raw)
    }

    @Test func frozenAutoCropStaysAutoAfterSave() async throws {
        var edit = FrameEditState()
        edit.manualCropRect = NormalizedRect(x1: 0.1, y1: 0.1, x2: 0.9, y2: 0.9)
        edit.cropFromAuto = true
        edit.cropDetectKey = "0|0|0|0.2|0.0|0.0|Free|image|1.0|square"
        edit.autoCropEnabled = false
        edit.fineRotation = 0.2
        edit.autocropSquared = true

        let (loaded, raw) = try await roundTrip(edit)
        #expect(raw["crop_from_auto"] as? Bool == true)
        #expect(raw["auto_crop_enabled"] == nil)
        #expect(loaded.cropFromAuto)
        #expect(loaded.cropDetectKey == edit.cropDetectKey)
        #expect(loaded.manualCropRect == edit.manualCropRect)
        #expect(loaded.fineRotation == 0.2)
        #expect(loaded.autocropSquared)
    }

    @Test func autoOrientFlagsSurviveTheSidecar() async throws {
        var edit = FrameEditState()
        edit.rotation = 3
        edit.autoOrient = true
        edit.autoOrientChecked = true
        let (loaded, raw) = try await roundTrip(edit)
        #expect(raw["negswift_auto_orient_checked"] as? Bool == true)
        #expect(loaded.autoOrient && loaded.autoOrientChecked)
        #expect(loaded.rotation == 3)
        #expect(!loaded.needsAutoOrientCheck)
    }

    @Test func manualCropOverAnAutoSidecarIsManual() async throws {
        var auto = FrameEditState()
        auto.manualCropRect = NormalizedRect(x1: 0.1, y1: 0.1, x2: 0.9, y2: 0.9)
        auto.cropFromAuto = true
        auto.cropDetectKey = "0|0|0|0.0|0.0|0.0|Free|image|1.0"
        var manual = FrameEditState()
        manual.manualCropRect = NormalizedRect(x1: 0.2, y1: 0.2, x2: 0.7, y2: 0.7)
        manual.autoCropEnabled = false

        let (loaded, raw) = try await roundTrip(manual, over: auto)
        #expect(raw["crop_from_auto"] as? Bool == false)
        #expect(raw["crop_detect_key"] as? String == "")
        #expect(!loaded.cropFromAuto)
        #expect(loaded.manualCropRect == manual.manualCropRect)
    }

    @Test func resetCropClearsTheStoredRect() async throws {
        var auto = FrameEditState()
        auto.manualCropRect = NormalizedRect(x1: 0.1, y1: 0.1, x2: 0.9, y2: 0.9)
        auto.cropFromAuto = true
        auto.cropDetectKey = "0|0|0|0.0|0.0|0.0|Free|image|1.0"
        let armed = FrameEditState()

        let (loaded, raw) = try await roundTrip(armed, over: auto)
        #expect(raw["crop_rect"] is NSNull)
        #expect(raw["crop_from_auto"] as? Bool == true)
        #expect(loaded.manualCropRect == nil)
        #expect(loaded.autoCropEnabled)
    }
}

/// Session wiring: freezing a resolved rect from render metrics into the edit.
@Suite(.serialized)
struct AutoCropSessionFlowTests {
    private static let tinyPNGBase64 =
        "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAEklEQVR42mP8z8BQz0AEYBxVSF+FABJ0" +
        "Afin5QAAAABJRU5ErkJggg=="

    @MainActor
    private func makeSession(
        edit: FrameEditState = FrameEditState(),
        metrics: @escaping @Sendable (EngineRenderCallRecord) -> RenderMetrics?
    ) -> EngineSession {
        let session = EngineSession.preview
        let thumb = NSImage(size: NSSize(width: 56, height: 42))
        let frames = session.frames.map { frame in
            ScanFrame(id: frame.id, url: frame.url, path: frame.path, name: frame.name, thumbnail: thumb)
        }
        session.setFramesForTests(frames)
        session.setFilmStripSelectionForTests(primary: frames[0].id, ids: [frames[0].id])
        session.setFrameEditForTests(path: frames[0].path, edit: edit)
        session.setCurrentPathForTests(frames[0].path)
        session.setPreviewSettledForTests(true)
        session.setProgressiveFirstPaintForTests(false)
        session.setRenderTestHandlerForTests { record in
            RenderResult(
                width: 150,
                height: 100,
                previewFormat: PreviewTransportFormat.png.rawValue,
                pngBase64: Self.tinyPNGBase64,
                jpegBase64: nil,
                metrics: metrics(record)
            )
        }
        return session
    }

    @Test @MainActor func renderFreezesResolvedAutoCrop() async {
        let session = makeSession { _ in
            RenderMetrics(
                detectedCropRect: nil,
                autocropResolvedRect: [0.1, 0.1, 0.9, 0.9],
                autocropResolvedKey: "0|0|0|0.0|0.0|0.0|Free|image|1.0"
            )
        }
        let path = session.frames[0].path
        await session.refreshPreviewNowForTests()

        let edit = session.frameEdits[path]
        #expect(edit?.manualCropRect == NormalizedRect(x1: 0.1, y1: 0.1, x2: 0.9, y2: 0.9))
        #expect(edit?.cropFromAuto == true)
        #expect(edit?.cropDetectKey == "0|0|0|0.0|0.0|0.0|Free|image|1.0")
    }

    /// A re-detect after rotating a frozen auto crop replaces the stored rect and key,
    /// like NegPy `_freeze_resolved_auto_crop`, so the next render does not detect again.
    @Test @MainActor func redetectAfterRotationFreezesTheNewRect() async {
        var frozen = FrameEditState()
        frozen.manualCropRect = NormalizedRect(x1: 0.1, y1: 0.1, x2: 0.9, y2: 0.9)
        frozen.cropFromAuto = true
        frozen.cropDetectKey = "0|0|0|0.0|0.0|0.0|Free|image|1.0"
        frozen.autoCropEnabled = false
        let session = makeSession(edit: frozen) { record in
            guard record.config.rotation == 3 else { return nil }
            return RenderMetrics(
                detectedCropRect: nil,
                autocropResolvedRect: [0.2, 0.15, 0.8, 0.85],
                autocropResolvedKey: "3|0|0|0.0|0.0|0.0|Free|image|1.0"
            )
        }
        let path = session.frames[0].path

        session.rotateClockwise()
        await session.refreshPreviewNowForTests()

        let edit = session.frameEdits[path]
        #expect(edit?.rotation == 3)
        #expect(edit?.manualCropRect == NormalizedRect(x1: 0.2, y1: 0.15, x2: 0.8, y2: 0.85))
        #expect(edit?.cropDetectKey == "3|0|0|0.0|0.0|0.0|Free|image|1.0")
        #expect(edit?.cropFromAuto == true)
    }

    /// A resolve that lands after the geometry changed mid-render is dropped (NegPy key guard).
    @Test @MainActor func resolveForSupersededGeometryIsNotFrozen() async {
        var frozen = FrameEditState()
        frozen.manualCropRect = NormalizedRect(x1: 0.1, y1: 0.1, x2: 0.9, y2: 0.9)
        frozen.cropFromAuto = true
        frozen.cropDetectKey = "0|0|0|0.0|0.0|0.0|Free|image|1.0"
        frozen.autoCropEnabled = false
        let session = makeSession(edit: frozen) { _ in nil }
        let path = session.frames[0].path
        session.setRenderTestHandlerForTests { [weak session] _ in
            await MainActor.run {
                guard let session, var edit = session.frameEdits[path] else { return }
                edit.fineRotation = 1.5
                session.setFrameEditForTests(path: path, edit: edit)
            }
            return RenderResult(
                width: 150,
                height: 100,
                previewFormat: PreviewTransportFormat.png.rawValue,
                pngBase64: Self.tinyPNGBase64,
                jpegBase64: nil,
                metrics: RenderMetrics(
                    detectedCropRect: nil,
                    autocropResolvedRect: [0.3, 0.3, 0.7, 0.7],
                    autocropResolvedKey: "3|0|0|0.0|0.0|0.0|Free|image|1.0"
                )
            )
        }

        session.rotateClockwise()
        await session.refreshPreviewNowForTests()

        #expect(session.frameEdits[path]?.manualCropRect != NormalizedRect(x1: 0.3, y1: 0.3, x2: 0.7, y2: 0.7))
        #expect(session.frameEdits[path]?.cropDetectKey == "0|0|0|0.0|0.0|0.0|Free|image|1.0")
    }

    @Test @MainActor func renderFreezesSquaredFineRotation() async {
        let session = makeSession { _ in
            RenderMetrics(
                detectedCropRect: nil,
                autocropResolvedRect: [0.1, 0.1, 0.9, 0.9],
                autocropResolvedKey: "0|0|0|-2.75|0.0|0.0|Free|image|1.0|square",
                autocropResolvedFineRotation: -2.75,
                autocropSquared: true
            )
        }
        let path = session.frames[0].path
        await session.refreshPreviewNowForTests()

        let edit = session.frameEdits[path]
        #expect(edit?.fineRotation == -2.75)
        #expect(edit?.autocropSquared == true)
        #expect(edit?.cropFromAuto == true)
        #expect(edit?.cropDetectKey == "0|0|0|-2.75|0.0|0.0|Free|image|1.0|square")
    }

    @Test @MainActor func squaredResultIsDroppedWhenStraightenIsOff() async {
        var edit = FrameEditState()
        edit.autocropSquare = false
        let session = makeSession(edit: edit) { _ in
            RenderMetrics(
                detectedCropRect: nil,
                autocropResolvedRect: [0.1, 0.1, 0.9, 0.9],
                autocropResolvedKey: "0|0|0|-2.75|0.0|0.0|Free|image|1.0|square",
                autocropResolvedFineRotation: -2.75,
                autocropSquared: true
            )
        }
        let path = session.frames[0].path
        await session.refreshPreviewNowForTests()

        #expect(session.frameEdits[path]?.fineRotation == 0)
        #expect(session.frameEdits[path]?.manualCropRect == nil)
    }

    @Test @MainActor func resetCropRearmsSquareFirst() {
        var squared = FrameEditState()
        squared.manualCropRect = NormalizedRect(x1: 0.1, y1: 0.1, x2: 0.9, y2: 0.9)
        squared.cropFromAuto = true
        squared.autocropSquared = true
        squared.autoCropEnabled = false
        let session = makeSession(edit: squared) { _ in nil }
        let path = session.frames[0].path
        session.resetCrop()
        #expect(session.frameEdits[path]?.autocropSquared == false)
        #expect(session.frameEdits[path]?.manualCropRect == nil)
    }

    @Test @MainActor func manualCropIgnoresResolvedMetrics() async {
        var manual = FrameEditState()
        manual.manualCropRect = NormalizedRect(x1: 0.2, y1: 0.2, x2: 0.6, y2: 0.6)
        manual.autoCropEnabled = false
        let session = makeSession(edit: manual) { _ in
            RenderMetrics(
                detectedCropRect: nil,
                autocropResolvedRect: [0.1, 0.1, 0.9, 0.9],
                autocropResolvedKey: "0|0|0|0.0|0.0|0.0|Free|image|1.0"
            )
        }
        let path = session.frames[0].path
        await session.refreshPreviewNowForTests()

        #expect(session.frameEdits[path]?.manualCropRect == NormalizedRect(x1: 0.2, y1: 0.2, x2: 0.6, y2: 0.6))
        #expect(session.frameEdits[path]?.cropFromAuto == false)
    }
}

struct AutoCropAspectTests {
    /// Open suggestions label the ratio from the oriented frame, so a 3:2 rect reads as 3:2.
    @Test func orientedAspectFollowsQuarterTurns() {
        #expect(EngineSession.orientedAspect(width: 300, height: 200, rotation: 0) == 1.5)
        #expect(EngineSession.orientedAspect(width: 300, height: 200, rotation: 1) == 200.0 / 300.0)
        #expect(EngineSession.orientedAspect(width: 300, height: 200, rotation: 2) == 1.5)
        let rect = NormalizedRect(x1: 0.1, y1: 0.1, x2: 0.9, y2: 0.9)
        let aspect = EngineSession.orientedAspect(width: 300, height: 200, rotation: 0)
        #expect(rect.closestFilmAspectRatioLabel(imageAspect: aspect) == "3:2")
    }
}

/// Bright bed with a dark film frame inset on every side, turned by `tilt` degrees (cv2 sense).
private func writeHolderTIFF(width: Int, height: Int, tilt: Float) throws -> URL {
    var px = [Float](repeating: 0.95, count: width * height * 3)
    let fy1 = Int(0.12 * Double(height)), fy2 = Int(0.88 * Double(height))
    let fx1 = Int(0.10 * Double(width)), fx2 = Int(0.90 * Double(width))
    let iy1 = fy1 + Int(0.05 * Double(height)), iy2 = fy2 - Int(0.05 * Double(height))
    let ix1 = fx1 + Int(0.04 * Double(width)), ix2 = fx2 - Int(0.04 * Double(width))
    for y in fy1 ..< fy2 {
        for x in fx1 ..< fx2 {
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
    let image = LinearRGBBuffer(width: width, height: height, pixels: px).fineRotated(degrees: tilt)
    let samples = image.pixels.map { UInt16(min(max($0, 0), 1) * 65535) }
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("negswift-autocrop-tilt-\(UUID().uuidString).tif")
    try UncompressedTIFF.writeRGB16(width: width, height: height, samples: samples, to: url)
    return url
}

/// Bright bed with a dark film frame inset on every side.
private func writeHolderTIFF(width: Int, height: Int) throws -> URL {
    var samples = [UInt16](repeating: 65535, count: width * height * 3)
    let y1 = Int((0.12 * Double(height)).rounded())
    let y2 = Int((0.88 * Double(height)).rounded())
    let x1 = Int((0.10 * Double(width)).rounded())
    let x2 = Int((0.90 * Double(width)).rounded())
    for y in y1 ..< y2 {
        for x in x1 ..< x2 {
            let i = (y * width + x) * 3
            let shade = UInt16(2000 + (x * 7 + y * 3) % 4000)
            samples[i] = shade
            samples[i + 1] = shade
            samples[i + 2] = shade
        }
    }
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("negswift-autocrop-flow-\(UUID().uuidString).tif")
    try UncompressedTIFF.writeRGB16(width: width, height: height, samples: samples, to: url)
    return url
}
