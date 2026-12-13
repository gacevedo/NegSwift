//
//  AdjustmentPasteTests.swift
//  NegSwiftTests
//

import Foundation
import Testing
@testable import NegSwift
import NegSwiftEngine

struct AdjustmentPasteTests {
    private static var source: FrameEditState {
        var edit = FrameEditState()
        edit.processMode = .bw
        edit.autoExposure = false
        edit.analysisBuffer = 0.1
        edit.density = 1.4
        edit.grade = 120
        edit.shadowDensity = 0.2
        edit.highlightGrade = -10
        edit.saturation = 0.8
        edit.wbCyan = 0.1
        edit.wbMagenta = -0.2
        edit.wbYellow = 0.3
        edit.dustRemove = true
        edit.dustThreshold = 0.4
        edit.dustSize = 6
        edit.rotation = 1
        edit.flipHorizontal = true
        edit.autocropRatio = "3:2"
        edit.manualCropRect = NormalizedRect(x1: 0.1, y1: 0.1, x2: 0.9, y2: 0.9)
        edit.autoCropEnabled = false
        edit.fineRotation = 1.5
        edit.manualHealStrokes = [HealStroke(points: [HealStrokePoint(x: 0.1, y: 0.1), HealStrokePoint(x: 0.2, y: 0.2)], size: 4)]
        edit.roll.useLumaAverage = true
        return edit
    }

    @Test func emptyGroupsChangeNothing() {
        let target = FrameEditState()
        #expect(target.pasting([], from: Self.source) == target)
    }

    @Test func defaultGroupsTakeToneColorProcessAndDustOnly() {
        var target = FrameEditState()
        target.rotation = 3
        target.manualCropRect = NormalizedRect(x1: 0.2, y1: 0.2, x2: 0.8, y2: 0.8)
        let out = target.pasting(AdjustmentGroup.defaultSelection, from: Self.source)

        #expect(out.processMode == .bw)
        #expect(!out.autoExposure)
        #expect(out.analysisBuffer == 0.1)
        #expect(out.density == 1.4)
        #expect(out.grade == 120)
        #expect(out.shadowDensity == 0.2)
        #expect(out.highlightGrade == -10)
        #expect(out.saturation == 0.8)
        #expect(out.wbCyan == 0.1 && out.wbMagenta == -0.2 && out.wbYellow == 0.3)
        #expect(out.dustRemove && out.dustThreshold == 0.4 && out.dustSize == 6)

        #expect(out.rotation == 3)
        #expect(out.manualCropRect == target.manualCropRect)
        #expect(out.manualHealStrokes.isEmpty)
        #expect(!out.roll.useLumaAverage)
    }

    @Test func toneOnlyLeavesColorAndProcessAlone() {
        let target = FrameEditState()
        let out = target.pasting([.tone], from: Self.source)
        #expect(out.density == 1.4)
        #expect(out.processMode == .c41)
        #expect(out.wbCyan == 0)
        #expect(out.autoExposure)
    }

    @Test func handCropPastesWithItsRectAndAngle() {
        let out = FrameEditState().pasting([.cropAndRotation], from: Self.source)
        #expect(out.rotation == 1)
        #expect(out.flipHorizontal)
        #expect(out.autocropRatio == "3:2")
        #expect(out.manualCropRect == Self.source.manualCropRect)
        #expect(!out.cropFromAuto)
        #expect(!out.autoCropEnabled)
        #expect(out.fineRotation == 1.5)
        #expect(out.autoOrientChecked)
        #expect(out.density == 1.0)
    }

    @Test func autoCropPastesAsArmedSoTheTargetFindsItsOwnBorders() {
        var source = FrameEditState()
        source.manualCropRect = NormalizedRect(x1: 0.05, y1: 0.05, x2: 0.95, y2: 0.95)
        source.cropFromAuto = true
        source.cropDetectKey = "abc|square"
        source.autoCropEnabled = false
        source.autocropSquare = true
        source.autocropSquared = true
        source.fineRotation = -2.3

        var target = FrameEditState()
        target.manualCropRect = NormalizedRect(x1: 0.2, y1: 0.2, x2: 0.8, y2: 0.8)
        target.fineRotation = 4

        let out = target.pasting([.cropAndRotation], from: source)
        #expect(out.manualCropRect == nil)
        #expect(out.autoCropEnabled)
        #expect(!out.cropFromAuto)
        #expect(out.cropDetectKey.isEmpty)
        #expect(out.autocropSquare)
        #expect(!out.autocropSquared)
        #expect(out.fineRotation == 0)
    }

    @Test func healStrokesReplaceTheTargetStrokes() {
        var target = FrameEditState()
        target.manualHealStrokes = [HealStroke(points: [HealStrokePoint(x: 0.5, y: 0.5), HealStrokePoint(x: 0.6, y: 0.6)], size: 2)]
        let out = target.pasting([.healStrokes], from: Self.source)
        #expect(out.manualHealStrokes == Self.source.manualHealStrokes)
    }

    @Test func clipboardSummaryFollowsSheetOrder() {
        let clipboard = AdjustmentClipboard(
            sourcePath: "/a.tif", sourceName: "a.tif", edit: FrameEditState(), groups: [.color, .tone]
        )
        #expect(clipboard.groupsSummary == "Tone, Color")
    }

    @Test func lastChoiceReadsTheSheetsStoredGroups() throws {
        let suite = "negswift-copy-groups-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(AdjustmentGroup.lastChoice(in: defaults) == AdjustmentGroup.defaultSelection)
        defaults.set(AdjustmentGroup.storageString([.color]), forKey: AdjustmentGroup.storageKey)
        #expect(AdjustmentGroup.lastChoice(in: defaults) == [.color])
    }

    @Test func storageStringRoundTrips() {
        let groups: Set<AdjustmentGroup> = [.tone, .healStrokes]
        #expect(AdjustmentGroup.fromStorageString(AdjustmentGroup.storageString(groups)) == groups)
        #expect(AdjustmentGroup.fromStorageString(nil) == AdjustmentGroup.defaultSelection)
        #expect(AdjustmentGroup.fromStorageString("").isEmpty)
    }
}
