//
//  EngineSessionPasteAdjustmentsTests.swift
//  NegSwiftTests
//
//  Live session on the native backend: Copy / Paste Adjustments (M20) writes target sidecars.
//

import Foundation
import Testing
@testable import NegSwift
import NegSwiftEngine

@Suite(.serialized)
struct EngineSessionPasteAdjustmentsTests {
    @Test @MainActor func pasteWritesTargetsAndKeepsTheirOtherEdits() async throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["a.tif", "b.tif", "c.tif"] {
            try Self.writeScan(to: folder.appendingPathComponent(name))
        }

        let session = Self.makeSession()
        await session.start()
        await session.importFolder(at: folder)
        #expect(session.frames.count == 3)
        let (a, b, c) = (session.frames[0], session.frames[1], session.frames[2])

        // c already has a color edit on disk; pasting Tone must keep it.
        await session.selectFrame(c.id)
        session.setWBCyan(0.25)
        await session.flushPendingSaves()

        await session.selectFrame(a.id)
        session.setDensity(1.35)
        session.setGrade(130)
        session.setWBMagenta(-0.4)
        session.copyAdjustments(groups: [.tone])
        #expect(!session.canPasteAdjustments, "the source alone is not a paste target")

        await session.selectFrames([a.id, b.id, c.id])
        #expect(session.pasteTargetFrames.map(\.path) == [b.path, c.path])
        #expect(session.canPasteAdjustments)

        await session.pasteAdjustments()
        #expect(session.adjustmentNotice == "Pasted Tone to 2 images · ⌘Z to undo")

        let bConfig = try SidecarStore.load(path: b.path)
        #expect(bConfig.hasSidecar)
        #expect(Self.double(bConfig.config["density"]) == 1.35)
        #expect(Self.double(bConfig.config["grade"]) == 130)
        #expect(Self.double(bConfig.config["wb_magenta"]) == 0)

        let cConfig = try SidecarStore.load(path: c.path)
        #expect(Self.double(cConfig.config["density"]) == 1.35)
        #expect(Self.double(cConfig.config["wb_cyan"]) == 0.25)

        #expect(session.frameEdits[a.path]?.wbMagenta == -0.4)
        #expect(session.frameEdits[b.path]?.density == 1.35)
        await session.stop()
    }

    @Test @MainActor func undoPastePutsBackEditsAndRemovesNewSidecars() async throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["a.tif", "b.tif", "c.tif"] {
            try Self.writeScan(to: folder.appendingPathComponent(name))
        }

        let session = Self.makeSession()
        await session.start()
        await session.importFolder(at: folder)
        let (a, b, c) = (session.frames[0], session.frames[1], session.frames[2])
        try? FileManager.default.removeItem(at: SidecarLocator.url(forScanPath: c.path))

        await session.selectFrame(b.id)
        session.setDensity(0.8)
        session.setShadowDensity(0)
        await session.flushPendingSaves()
        let bBefore = try #require(session.frameEdits[b.path])

        await session.selectFrame(a.id)
        session.setDensity(1.35)
        session.setShadowDensity(0.4)
        session.copyAdjustments(groups: [.tone])
        await session.selectFrames([a.id, b.id, c.id])
        #expect(!session.canUndoPasteAdjustments)

        await session.pasteAdjustments()
        #expect(session.canUndoPasteAdjustments)
        #expect(SidecarStore.exists(forScanPath: c.path))

        await session.undoPasteAdjustments()
        #expect(session.adjustmentNotice == "Undid paste on 2 images")
        #expect(!session.canUndoPasteAdjustments)
        #expect(session.frameEdits[b.path] == bBefore)
        let bStored = try SidecarStore.load(path: b.path).config
        #expect(Self.double(bStored["density"]) == 0.8)
        #expect(Self.double(bStored["shadow_density"]) == 0)
        #expect(!SidecarStore.exists(forScanPath: c.path))
        #expect(session.frameEdits[c.path]?.density == 1.0)
        #expect(session.frameEdits[a.path]?.density == 1.35)
        await session.stop()
    }

    /// App defaults (auto crop, Square First, auto-orient, autodetect on); the selected frame is a target.
    @Test @MainActor func undoStaysOnAfterTheSelectedTargetSettles() async throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["a.tif", "b.tif", "c.tif"] {
            try Self.writeScan(to: folder.appendingPathComponent(name))
        }

        let preferences = AppPreferences()
        preferences.autoCropEnabled = true
        preferences.autoStraightenEnabled = true
        preferences.autoOrientEnabled = true
        preferences.autodetectProcessMode = true
        preferences.preferGPU = false
        let session = EngineSession(preferences: preferences)
        await session.start()
        await session.importFolder(at: folder)
        await session.runThumbnailLoadingForTests()
        let (a, b, c) = (session.frames[0], session.frames[1], session.frames[2])

        session.setDensity(1.3)
        session.copyAdjustments(groups: AdjustmentGroup.defaultSelection)
        await session.selectFrame(b.id)
        await session.selectFrame(c.id, modifiers: FilmStripSelectionModifiers(command: true))
        #expect([b.path, c.path].contains(session.selectedFramePath ?? ""))

        await session.pasteAdjustments()
        #expect(session.canUndoPasteAdjustments)
        for _ in 0 ..< 100 {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(session.canUndoPasteAdjustments, "undo turned off while the selected target re-rendered")
        #expect(session.frameEdits[a.path]?.density == 1.3)
        await session.stop()
    }

    @Test @MainActor func editingATargetAfterPasteTurnsUndoOff() async throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["a.tif", "b.tif"] {
            try Self.writeScan(to: folder.appendingPathComponent(name))
        }

        let session = Self.makeSession()
        await session.start()
        await session.importFolder(at: folder)
        session.setDensity(1.2)
        session.copyAdjustments(groups: [.tone])
        await session.selectFrame(session.frames[1].id)
        await session.pasteAdjustments()
        #expect(session.canUndoPasteAdjustments)

        session.setGrade(140)
        #expect(!session.canUndoPasteAdjustments)
        await session.stop()
    }

    /// Saves merge onto the stored sidecar, so a key left out keeps its old value.
    @Test @MainActor func zoneToneBackToZeroReachesTheSidecar() async throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let scan = folder.appendingPathComponent("a.tif")
        try Self.writeScan(to: scan)

        let session = Self.makeSession()
        await session.start()
        await session.importFile(at: scan)
        session.setShadowDensity(0.3)
        session.setManualDustSize(10)
        await session.flushPendingSaves()
        session.setShadowDensity(0)
        session.setManualDustSize(EditControlDefaults.manualDustSize)
        await session.flushPendingSaves()

        let stored = try SidecarStore.load(path: scan.path).config
        #expect(Self.double(stored["shadow_density"]) == 0)
        #expect(Self.double(stored["manual_dust_size"]) == Double(EditControlDefaults.manualDustSize))
        await session.stop()
    }

    @Test @MainActor func pasteIsOffWhileTheCropToolIsOn() async throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["a.tif", "b.tif"] {
            try Self.writeScan(to: folder.appendingPathComponent(name))
        }

        let session = Self.makeSession()
        await session.start()
        await session.importFolder(at: folder)
        session.copyAdjustments(groups: [])
        #expect(session.adjustmentClipboard == nil, "copying no groups stores nothing")
        session.copyAdjustments(groups: AdjustmentGroup.defaultSelection)
        await session.selectFrame(session.frames[1].id)
        #expect(session.canPasteAdjustments)

        session.setCropToolActive(true)
        #expect(!session.canPasteAdjustments)
        await session.stop()
    }

    @MainActor
    private static func makeSession() -> EngineSession {
        let preferences = AppPreferences()
        preferences.autoCropEnabled = false
        preferences.autoOrientEnabled = false
        preferences.autoStraightenEnabled = false
        preferences.autodetectProcessMode = false
        preferences.preferGPU = false
        return EngineSession(preferences: preferences)
    }

    private static func double(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue ?? (value as? Double)
    }

    private static func tempFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("negswift-paste-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func writeScan(to url: URL) throws {
        let width = 96, height = 64
        var samples = [UInt16](repeating: 0, count: width * height * 3)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let v = 0.2 + 0.5 * Double(x) / Double(width)
                let i = (y * width + x) * 3
                samples[i] = UInt16(v * 65535)
                samples[i + 1] = UInt16(v * 0.8 * 65535)
                samples[i + 2] = UInt16(v * 0.6 * 65535)
            }
        }
        try UncompressedTIFF.writeRGB16(width: width, height: height, samples: samples, to: url)
    }
}
