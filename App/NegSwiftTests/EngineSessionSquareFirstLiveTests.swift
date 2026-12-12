//
//  EngineSessionSquareFirstLiveTests.swift
//  NegSwiftTests
//
//  Live session on the native backend: a tilted scan with no sidecar opens straightened.
//

import AppKit
import Foundation
import Testing
@testable import NegSwift
import NegSwiftEngine

@Suite(.serialized)
struct EngineSessionSquareFirstLiveTests {
    @Test @MainActor func tiltedScanImportFreezesSquaredFineRotation() async throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let scan = folder.appendingPathComponent("tilted.tif")
        try Self.writeTiltedHolder(to: scan, tilt: 2.5)

        let session = Self.makeSession(straighten: true)
        await session.start()
        await session.importFile(at: scan)
        try await Self.waitForSquared(session)

        #expect(session.currentEdit.autocropSquared)
        #expect(abs(session.currentEdit.fineRotation + 2.5) < 0.2)
        #expect(session.currentEdit.cropFromAuto)
        #expect(session.currentEdit.cropDetectKey.hasSuffix("|square"))
        #expect(session.previewImage != nil)
        await session.stop()
    }

    @Test @MainActor func straightenOffKeepsTheTilt() async throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let scan = folder.appendingPathComponent("tilted.tif")
        try Self.writeTiltedHolder(to: scan, tilt: 2.5)

        let session = Self.makeSession(straighten: false)
        await session.start()
        await session.importFile(at: scan)

        #expect(session.currentEdit.fineRotation == 0)
        #expect(!session.currentEdit.autocropSquared)
        #expect(session.currentEdit.manualCropRect != nil)
        await session.stop()
    }

    /// Camera-scan RAF (`NEGSWIFT_S14_RAF`), copied so no sidecar is written next to the original.
    @Test(.enabled(if: RawDecode.isAvailable && Self.localRAF() != nil))
    @MainActor func cameraScanRAFImportIsStraightened() async throws {
        let source = try #require(Self.localRAF())
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let scan = folder.appendingPathComponent(source.lastPathComponent)
        try FileManager.default.copyItem(at: source, to: scan)

        let session = Self.makeSession(straighten: true)
        await session.start()
        await session.importFile(at: scan)
        try await Self.waitForSquared(session)

        #expect(session.currentEdit.autocropSquared)
        #expect(session.currentEdit.manualCropRect != nil)
        await session.stop()
    }

    @MainActor
    private static func makeSession(straighten: Bool) -> EngineSession {
        let preferences = AppPreferences()
        preferences.autoCropEnabled = true
        preferences.autoStraightenEnabled = straighten
        preferences.autodetectProcessMode = false
        preferences.preferGPU = false
        return EngineSession(preferences: preferences)
    }

    @MainActor
    private static func waitForSquared(_ session: EngineSession) async throws {
        for _ in 0 ..< 200 where !session.currentEdit.autocropSquared {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private static func tempFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("negswift-square-live-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func localRAF() -> URL? {
        guard let path = ProcessInfo.processInfo.environment["NEGSWIFT_S14_RAF"], !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private static func writeTiltedHolder(to url: URL, tilt: Float) throws {
        let width = 900, height = 600
        var px = [Float](repeating: 0.95, count: width * height * 3)
        let fy1 = Int(0.12 * Double(height)), fy2 = Int(0.88 * Double(height))
        let fx1 = Int(0.10 * Double(width)), fx2 = Int(0.90 * Double(width))
        let iy1 = fy1 + 30, iy2 = fy2 - 30, ix1 = fx1 + 36, ix2 = fx2 - 36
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
        try UncompressedTIFF.writeRGB16(width: width, height: height, samples: samples, to: url)
    }
}
