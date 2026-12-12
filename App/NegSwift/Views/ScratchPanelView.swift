//
//  ScratchPanelView.swift
//  NegSwift
//

import SwiftUI

/// Scratch tool options — shown in the inspector while the scratch tool is on.
struct ScratchPanelView: View {
    @Bindable var session: EngineSession

    var body: some View {
        Section("Repair") {
            VStack(alignment: .leading, spacing: 12) {
                brushSizeRow

                if !session.scratchInProgressPoints.isEmpty {
                    HStack(spacing: 8) {
                        Text("\(session.scratchInProgressPoints.count) point\(session.scratchInProgressPoints.count == 1 ? "" : "s")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("negSwift.scratchPointCount")

                        Spacer(minLength: 0)

                        Button("Clear") {
                            session.clearScratchInProgressPoints()
                        }
                        .accessibilityIdentifier("negSwift.scratchClear")

                        Button("Finish") {
                            Task { await session.finishScratchInProgress() }
                        }
                        .accessibilityIdentifier("negSwift.scratchFinish")
                    }
                    .controlSize(.small)
                }

                if session.currentEdit.hasHealStrokes {
                    Button("Undo Last Heal") {
                        Task { await session.undoLastHeal() }
                    }
                    .controlSize(.small)
                    .accessibilityIdentifier("negSwift.scratchUndoHeal")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .disabled(session.selectedFrameID == nil || session.previewImage == nil)
    }

    private var brushSizeRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Brush Size")
                    .font(.caption)
                Spacer(minLength: 8)
                Text("\(session.currentEdit.manualDustSize) px")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(
                value: Binding(
                    get: { Double(session.currentEdit.manualDustSize) },
                    set: { session.setManualDustSize(Int($0.rounded())) }
                ),
                in: EditControlRanges.manualDustSize,
                step: 1
            )
            .accessibilityIdentifier("negSwift.scratchBrushSize")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview {
    Form {
        ScratchPanelView(session: .preview)
    }
    .formStyle(.grouped)
    .frame(width: 300)
}
