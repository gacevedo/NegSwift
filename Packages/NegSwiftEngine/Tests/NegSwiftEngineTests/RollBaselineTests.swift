import Foundation
import Testing
@testable import NegSwiftEngine

/// M18: roll baseline and manual D-min/D-max bounds selection, and the roll Cast average.
/// Goldens from NegPy 0.71.1 `resolve_bounds_detailed`, `luma_source_bounds`,
/// `mix_luma_color_bounds`, `blend_neutral_axis` and `_cast_hue_strength`.
struct RollBaselineTests {
    static let locked = LogNegativeBounds(floors: (-1.10, -0.95, -0.70), ceils: (-0.20, -0.15, -0.05))
    static let base = LogNegativeBounds(floors: (-1.30, -1.00, -0.80), ceils: (-0.10, -0.12, 0.02))

    static func expectBounds(
        _ actual: LogNegativeBounds,
        _ floors: (Double, Double, Double),
        _ ceils: (Double, Double, Double),
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let a = [actual.floors.0, actual.floors.1, actual.floors.2, actual.ceils.0, actual.ceils.1, actual.ceils.2]
        let e = [floors.0, floors.1, floors.2, ceils.0, ceils.1, ceils.2]
        for (x, y) in zip(a, e) {
            #expect(abs(x - y) < 1e-9, "got \(a), want \(e)", sourceLocation: sourceLocation)
        }
    }

    static func roll(luma: Bool, color: Bool) -> RollBaselineConfig {
        RollBaselineConfig(
            useLumaAverage: luma,
            useColorAverage: color,
            lockedFloors: [-1.10, -0.95, -0.70],
            lockedCeils: [-0.20, -0.15, -0.05]
        )
    }

    /// Resolves bounds and counts how often the per-frame analysis runs.
    static func resolve(_ roll: RollBaselineConfig) -> (ResolvedBounds, Int) {
        var calls = 0
        let resolved = RollBaseline.resolveBounds(roll) {
            calls += 1
            return base
        }
        return (resolved, calls)
    }

    @Test func mixKeepsColorShapeAtLumaCentreAndRange() {
        Self.expectBounds(
            RollBaseline.mixLumaColor(luma: Self.locked, color: Self.base),
            (-1.201625, -0.901625, -0.701625),
            (-0.15382999999999994, -0.17382999999999993, -0.03382999999999993)
        )
        Self.expectBounds(
            RollBaseline.mixLumaColor(luma: Self.base, color: Self.locked),
            (-1.198375, -1.048375, -0.798375),
            (-0.14617000000000008, -0.09617000000000006, 0.0038299999999999307)
        )
    }

    @Test func lumaOnlyMixesAndMetersAnchorOnLocked() {
        let (r, calls) = Self.resolve(Self.roll(luma: true, color: false))
        #expect(calls == 1)
        Self.expectBounds(
            r.final,
            (-1.201625, -0.901625, -0.701625),
            (-0.15382999999999994, -0.17382999999999993, -0.03382999999999993)
        )
        Self.expectBounds(r.anchor, (-1.1, -0.95, -0.7), (-0.2, -0.15, -0.05))
    }

    @Test func colorOnlyMixesAndMetersAnchorOnBase() {
        let (r, calls) = Self.resolve(Self.roll(luma: false, color: true))
        #expect(calls == 1)
        Self.expectBounds(
            r.final,
            (-1.198375, -1.048375, -0.798375),
            (-0.14617000000000008, -0.09617000000000006, 0.0038299999999999307)
        )
        Self.expectBounds(r.anchor, (-1.3, -1.0, -0.8), (-0.1, -0.12, 0.02))
    }

    @Test func bothOnUsesLockedAndSkipsAnalysis() {
        let (r, calls) = Self.resolve(Self.roll(luma: true, color: true))
        #expect(calls == 0)
        Self.expectBounds(r.final, (-1.1, -0.95, -0.7), (-0.2, -0.15, -0.05))
        Self.expectBounds(r.anchor, (-1.1, -0.95, -0.7), (-0.2, -0.15, -0.05))
    }

    @Test func flagsWithZeroLockedFloorsMeterTheFrame() {
        let roll = RollBaselineConfig(useLumaAverage: true, useColorAverage: true)
        let (r, calls) = Self.resolve(roll)
        #expect(calls == 1)
        Self.expectBounds(r.final, (-1.3, -1.0, -0.8), (-0.1, -0.12, 0.02))
        Self.expectBounds(r.anchor, (-1.3, -1.0, -0.8), (-0.1, -0.12, 0.02))
    }

    @Test func manualDminDmaxOverrideBase() {
        var roll = RollBaselineConfig()
        roll.manualDmax = [-1.5, -1.2, -0.9]
        roll.manualDmin = [-0.05, -0.04, 0.01]
        let (r, _) = Self.resolve(roll)
        Self.expectBounds(r.final, (-1.5, -1.2, -0.9), (-0.05, -0.04, 0.01))
        Self.expectBounds(r.anchor, (-1.5, -1.2, -0.9), (-0.05, -0.04, 0.01))

        var dminOnly = RollBaselineConfig()
        dminOnly.manualDmin = [-0.05, -0.04, 0.01]
        Self.expectBounds(Self.resolve(dminOnly).0.final, (-1.3, -1.0, -0.8), (-0.05, -0.04, 0.01))
    }

    @Test func manualDmaxFeedsColorAverageMix() {
        var roll = Self.roll(luma: false, color: true)
        roll.manualDmax = [-1.5, -1.2, -0.9]
        let (r, _) = Self.resolve(roll)
        Self.expectBounds(
            r.final,
            (-1.390845, -1.240845, -0.990845),
            (-0.14617000000000002, -0.09617, 0.003829999999999986)
        )
        Self.expectBounds(r.anchor, (-1.5, -1.2, -0.9), (-0.1, -0.12, 0.02))
    }

    @Test func parsesFlatKeysAndRoundTripsThroughMerge() {
        let flat: [String: Any] = [
            "use_luma_average": true,
            "use_color_average": false,
            "locked_floors": [-1.1, -0.95, -0.7],
            "locked_ceils": [-0.2, -0.15, -0.05],
            "use_cast_average": true,
            "locked_neutral_axis": [
                [-0.6, -0.55, -0.4], [-1.0, -0.92, -0.75], NSNull(), 0.8, 0.7,
            ] as [Any],
            "manual_dmin": NSNull(),
            "manual_dmax": [-1.5, -1.2, -0.9],
        ]
        let config = PrintConfig.s8Pin.merging(flat)
        #expect(config.roll.useLumaAverage)
        #expect(!config.roll.useColorAverage)
        #expect(config.roll.lockedFloors == [-1.1, -0.95, -0.7])
        #expect(config.roll.isLockedInitialized)
        #expect(config.roll.useCastAverage)
        #expect(config.roll.lockedNeutralAxis?.highlight == nil)
        #expect(config.roll.lockedNeutralAxis?.weight == 0.7)
        #expect(config.roll.manualDmin == nil)
        #expect(config.roll.manualDmax == [-1.5, -1.2, -0.9])
        #expect(config != PrintConfig.s8Pin)
    }

    @Test func rollKeysChangeAnalysisKey() {
        let a = PrintConfig.s8Pin
        var b = a
        b.roll = Self.roll(luma: true, color: false)
        var c = b
        c.roll.lockedCeils = [-0.21, -0.15, -0.05]
        let keys = [a, b, c].map { ReprintCache.analysisKey(bakeKey: "k", config: $0, processMode: .colorNegative) }
        #expect(Set(keys).count == 3)
    }

    @Test func rollKeysSurviveSave() {
        let flat: [String: Any] = [
            "use_luma_average": true,
            "locked_floors": [-1.1, -0.95, -0.7],
            "use_cast_average": true,
            "locked_neutral_axis": [[-0.6, -0.55, -0.4], [-1.0, -0.92, -0.75], NSNull(), 0.8] as [Any],
            "manual_dmax": [-1.5, -1.2, -0.9],
        ]
        let saved = MeteringRemap.flatForSave(flat)
        let pipeline = MeteringRemap.flatForPipeline(flat)
        for out in [saved, pipeline] {
            #expect(PrintConfig.boolValue(out["use_luma_average"]) == true)
            #expect(out["locked_floors"] as? [Double] == [-1.1, -0.95, -0.7])
            #expect(out["locked_neutral_axis"] != nil)
            #expect(out["manual_dmax"] as? [Double] == [-1.5, -1.2, -0.9])
        }
    }

    // MARK: Cast average

    static let pooled3 = PooledNeutralAxis(
        midtone: [-0.60, -0.55, -0.40], shadow: [-1.00, -0.92, -0.75], highlight: [-0.30, -0.28, -0.15],
        confidence: 0.8, weight: 0.7
    )
    static let pooled2 = PooledNeutralAxis(
        midtone: [-0.60, -0.55, -0.40], shadow: [-1.00, -0.92, -0.75], highlight: nil,
        confidence: 0.8, weight: 0.7
    )
    static let own = NeutralAxisRefs(
        midtone: (-0.55, -0.56, -0.45), shadow: (-0.97, -0.93, -0.78), highlight: (-0.25, -0.27, -0.12),
        confidence: 0.6
    )
    static let own2 = NeutralAxisRefs(
        midtone: (-0.62, -0.50, -0.30), shadow: (-0.98, -0.90, -0.70), highlight: nil, confidence: 0.9
    )

    static func expectAxis(
        _ a: NeutralAxisRefs,
        _ mid: (Double, Double, Double),
        _ shadow: (Double, Double, Double),
        _ highlight: (Double, Double, Double)?,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        func close(_ x: (Double, Double, Double), _ y: (Double, Double, Double)) -> Bool {
            abs(x.0 - y.0) < 1e-9 && abs(x.1 - y.1) < 1e-9 && abs(x.2 - y.2) < 1e-9
        }
        #expect(close(a.midtone, mid), "mid \(a.midtone)", sourceLocation: sourceLocation)
        #expect(close(a.shadow, shadow), "shadow \(a.shadow)", sourceLocation: sourceLocation)
        switch (a.highlight, highlight) {
        case (nil, nil): break
        case let (x?, y?): #expect(close(x, y), "highlight \(x)", sourceLocation: sourceLocation)
        default: Issue.record("highlight presence differs", sourceLocation: sourceLocation)
        }
        #expect(abs(a.confidence - 0.8) < 1e-12, sourceLocation: sourceLocation)
    }

    @Test func curveResidualsMatchPolyfit() {
        let q = RollBaseline.axisCurveResiduals(Self.own, pooled: Self.pooled3)
        #expect(abs(q.mid.r - 0.06097972972972965) < 1e-9)
        #expect(abs(q.mid.b - -0.04065315315315304) < 1e-9)
        #expect(abs(q.shadow.r - 0.04063250750750802) < 1e-9)
        #expect(abs(q.shadow.b - -0.020421671671671193) < 1e-9)
        let l = RollBaseline.axisCurveResiduals(Self.own, pooled: Self.pooled2)
        #expect(abs(l.mid.r - 0.06081081081081052) < 1e-9)
        #expect(abs(l.mid.b - -0.04054054054054068) < 1e-9)
        #expect(abs(l.shadow.r - 0.04081081081081073) < 1e-9)
        #expect(abs(l.shadow.b - -0.020540540540540775) < 1e-9)
    }

    @Test func castHueStrengthTable() {
        #expect(RollBaseline.castHueStrength(dr: 0.05, db: -0.03) == 1.0)
        #expect(abs(RollBaseline.castHueStrength(dr: -0.02, db: 0.04) - 0.6) < 1e-12)
        #expect(abs(RollBaseline.castHueStrength(dr: 0, db: 0) - 0.3) < 1e-12)
        #expect(abs(RollBaseline.castHueStrength(dr: 0.03, db: 0.03) - 0.3) < 1e-12)
        #expect(abs(RollBaseline.castHueStrength(dr: -0.01, db: -0.05) - 0.7015229335838443) < 1e-9)
    }

    @Test func blendShiftsPooledByOwnOffset() {
        Self.expectAxis(
            RollBaseline.blend(own: Self.own, pooled: Self.pooled3),
            (-0.5743885135135135, -0.55, -0.4170743243243243),
            (-0.9743885135135135, -0.92, -0.7670743243243243),
            (-0.27438851351351357, -0.28, -0.16707432432432429)
        )
        Self.expectAxis(
            RollBaseline.blend(own: Self.own, pooled: Self.pooled2),
            (-0.5744594594594595, -0.55, -0.4170270270270271),
            (-0.9744594594594596, -0.92, -0.7670270270270271),
            nil
        )
        Self.expectAxis(
            RollBaseline.blend(own: Self.own2, pooled: Self.pooled3),
            (-0.6283648986486486, -0.55, -0.37983006756756754),
            (-1.0283648986486487, -0.92, -0.7298300675675675),
            (-0.3283648986486487, -0.28, -0.12983006756756754)
        )
    }

    @Test func blendWithoutOwnAxisOrWeightIsPooled() {
        let pooledOnly = ((-0.6, -0.55, -0.4), (-1.0, -0.92, -0.75), (-0.3, -0.28, -0.15))
        Self.expectAxis(RollBaseline.blend(own: nil, pooled: Self.pooled3), pooledOnly.0, pooledOnly.1, pooledOnly.2)
        var noWeight = Self.pooled3
        noWeight.weight = 0
        Self.expectAxis(RollBaseline.blend(own: Self.own, pooled: noWeight), pooledOnly.0, pooledOnly.1, pooledOnly.2)
    }

    @Test func pooledAxisAppliesToColorNegativeOnly() {
        var roll = RollBaselineConfig(useCastAverage: true)
        roll.lockedNeutralAxis = Self.pooled3
        #expect(roll.pooledNeutralAxis(for: .colorNegative) != nil)
        #expect(roll.pooledNeutralAxis(for: .bwNegative) == nil)
        #expect(roll.pooledNeutralAxis(for: .transparency) == nil)
        roll.useCastAverage = false
        #expect(roll.pooledNeutralAxis(for: .colorNegative) == nil)
    }
}
