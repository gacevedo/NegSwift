//
//  HoldToCompareTests.swift
//  NegSwiftTests
//

import AppKit
import Testing
@testable import NegSwift

struct HoldToCompareTests {
    private static let tinyPNGBase64 =
        "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAEklEQVR42mP8z8BQz0AEYBxVSF+FABJ0" +
        "Afin5QAAAABJRU5ErkJggg=="

    private static let editedFrame = FrameEditState(
        processMode: .bw,
        density: 1.4,
        grade: 80,
        shadowDensity: 0.2,
        saturation: 1.3,
        wbCyan: 5,
        autoExposure: false,
        autoNormalizeContrast: false,
        rotation: 90,
        fineRotation: 0.5,
        flipHorizontal: true,
        autocropRatio: "3:2",
        manualCropRect: NormalizedRect(x1: 0.1, y1: 0.1, x2: 0.9, y2: 0.9),
        autoOrientChecked: true,
        manualHealStrokes: [HealStroke(points: [HealStrokePoint(x: 0.2, y: 0.2), HealStrokePoint(x: 0.3, y: 0.3)], size: 6)]
    )

    @MainActor
    private func makeSession(edit: FrameEditState = editedFrame) -> EngineSession {
        let session = EngineSession.preview
        let frame = session.frames[0]
        session.setFilmStripSelectionForTests(primary: frame.id, ids: [frame.id])
        session.setFrameEditForTests(path: frame.path, edit: edit)
        session.setPreviewImageForTests(NSImage(size: NSSize(width: 100, height: 80)))
        session.setProgressiveFirstPaintForTests(false)
        session.clearRenderTestHandlerForTests()
        session.setRenderTestHandlerForTests { _ in
            RenderResult(
                width: 100,
                height: 80,
                previewFormat: PreviewTransportFormat.png.rawValue,
                pngBase64: Self.tinyPNGBase64,
                jpegBase64: nil,
                metrics: nil
            )
        }
        return session
    }

    @MainActor
    private func waitForCompare(_ session: EngineSession) async {
        for _ in 0..<200 where !session.isShowingCompare {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func baselineKeepsFramingAndResetsTone() {
        let baseline = Self.editedFrame.compareBaseline(defaults: FrameEditState())
        #expect(baseline.processMode == .bw)
        #expect(baseline.rotation == 90)
        #expect(baseline.fineRotation == 0.5)
        #expect(baseline.flipHorizontal)
        #expect(baseline.autocropRatio == "3:2")
        #expect(baseline.manualCropRect == Self.editedFrame.manualCropRect)
        #expect(baseline.autoOrientChecked)
        #expect(baseline.density == 1.0)
        #expect(baseline.grade == 100)
        #expect(baseline.shadowDensity == 0)
        #expect(baseline.saturation == 1.0)
        #expect(baseline.wbCyan == 0)
        #expect(baseline.autoExposure)
        #expect(baseline.autoNormalizeContrast)
        #expect(baseline.manualHealStrokes.isEmpty)
    }

    @Test func compareKeyIsPlainBackslash() {
        #expect(CompareKeyHandling.isCompareKey(characters: "\\", modifierFlags: []))
        #expect(CompareKeyHandling.isCompareKey(characters: "\\", modifierFlags: [.shift]))
        #expect(!CompareKeyHandling.isCompareKey(characters: "\\", modifierFlags: [.command]))
        #expect(!CompareKeyHandling.isCompareKey(characters: "\\", modifierFlags: [.option]))
        #expect(!CompareKeyHandling.isCompareKey(characters: "a", modifierFlags: []))
        #expect(!CompareKeyHandling.isCompareKey(characters: nil, modifierFlags: []))
    }

    @Test @MainActor func holdRendersDefaultsOnceThenReusesThem() async {
        let session = makeSession()
        let edited = session.canvasImage

        session.beginCompare()
        #expect(session.isLoadingCompare)
        await waitForCompare(session)
        #expect(session.isShowingCompare)
        #expect(session.canvasImage !== edited)
        let records = session.canvasRenderTestRecordsForTests
        #expect(records.count == 1)
        #expect(records.first?.config.density == 1.0)
        #expect(records.first?.config.rotation == 90)
        #expect(records.first?.config.manualHealStrokes.isEmpty == true)

        session.endCompare()
        #expect(!session.isComparing)
        #expect(session.canvasImage === edited)

        // A tone edit leaves the default print valid: the next hold shows it at once.
        session.setDensity(1.6)
        session.beginCompare()
        #expect(session.isShowingCompare)
        #expect(session.canvasRenderTestRecordsForTests.count == 1)
        session.endCompare()
    }

    @Test @MainActor func framingChangeRendersDefaultsAgain() async {
        let session = makeSession()
        session.beginCompare()
        await waitForCompare(session)
        session.endCompare()

        session.setFrameEditForTests(path: session.frames[0].path, edit: {
            var edit = Self.editedFrame
            edit.rotation = 180
            return edit
        }())
        session.beginCompare()
        #expect(session.isLoadingCompare)
        await waitForCompare(session)
        let rotations = session.canvasRenderTestRecordsForTests.map(\.config.rotation)
        #expect(rotations == [90, 180])
    }

    @Test @MainActor func toolsBlockCompare() {
        let session = makeSession()
        session.setScratchToolActive(true)
        session.beginCompare()
        #expect(!session.isComparing)
        #expect(session.canvasRenderTestRecordsForTests.isEmpty)
    }

    @Test @MainActor func openingAToolEndsCompare() async {
        let session = makeSession()
        session.beginCompare()
        await waitForCompare(session)
        session.setScratchToolActive(true)
        #expect(!session.isComparing)
        #expect(!session.isShowingCompare)
    }
}
