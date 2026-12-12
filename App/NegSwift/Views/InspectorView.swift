//
//  InspectorView.swift
//  NegSwift
//

import SwiftUI

/// Trailing inspector — per-frame adjustments in a grouped form.
struct InspectorView: View {
    @Bindable var session: EngineSession
    var onResetAdjustments: () -> Void
    var onShowEngine: () -> Void

    // New keys (not negSwift.sidebar.*) so sections collapsed in the old shared sidebar start expanded.
    @AppStorage("negSwift.inspector.tone") private var toneExpanded = true
    @AppStorage("negSwift.inspector.color") private var colorExpanded = true

    var body: some View {
        Form {
            Section("Process Mode") {
                ProcessModePickerView(session: session)
            }

            if session.isCropToolActive {
                GeometryPanelView(session: session)
            }

            if session.isScratchToolActive {
                ScratchPanelView(session: session)
            }

            ControlsPanelView(
                session: session,
                toneExpanded: $toneExpanded,
                colorExpanded: $colorExpanded
            )
        }
        .formStyle(.grouped)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            footer
        }
        .accessibilityIdentifier("negSwift.inspector")
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button("Reset Adjustments…", action: onResetAdjustments)
                .disabled(!session.engineReady || session.selectedFrameID == nil || session.isExporting)

            Spacer(minLength: 0)

            Button("Engine", action: onShowEngine)
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

#Preview {
    InspectorView(session: .preview, onResetAdjustments: {}, onShowEngine: {})
        .frame(width: 300, height: 700)
}
