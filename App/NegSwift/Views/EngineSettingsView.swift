//
//  EngineSettingsView.swift
//  NegSwift
//

import SwiftUI

/// Settings ▸ Engine — status and restart.
struct EngineSettingsView: View {
    @Bindable var session: EngineSession

    var body: some View {
        Form {
            Section {
                engineStatusContent
            } footer: {
                if showsRestartAction {
                    HStack {
                        Spacer()
                        Button(restartLabel) {
                            Task { await session.restart() }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .accessibilityIdentifier("negSwift.settings.engine")
    }

    private var showsRestartAction: Bool {
        switch session.state {
        case .ready, .failed:
            return true
        case .idle, .starting, .previewUnavailable:
            return false
        }
    }

    private var restartLabel: String {
        if case .failed = session.state {
            return "Retry"
        }
        return "Restart Engine"
    }

    @ViewBuilder
    private var engineStatusContent: some View {
        switch session.state {
        case .idle:
            LabeledContent("Status") {
                ProgressView().controlSize(.small)
            }
        case .starting:
            LabeledContent("Status") {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(BuiltInEngineBackend.showsPythonRuntime ? "Starting negswift-engine…" : "Starting Swift engine…")
                }
            }
        case let .ready(info):
            statusRow("Backend", session.activeEngineBackendLabel)
            statusRow("NegSwift", info.negswiftVersion)
            if BuiltInEngineBackend.showsNegPyBranding {
                statusRow("NegPy", info.negpyVersion)
                statusRow("Python", info.python)
            }
            statusRow("GPU", info.gpuAvailable ? (info.gpuBackend ?? "Yes") : "CPU fallback")
            statusRow(
                BuiltInEngineBackend.engineDataStatusLabel,
                AppPreferencesStorage.resolvedNegPyUserDirectoryURL().path
            )
            statusRow("Frames", "\(session.frames.count)")
            if let path = session.currentPath {
                statusRow("File", (path as NSString).lastPathComponent)
            }
        case let .failed(message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        case .previewUnavailable:
            Text("Engine not started in SwiftUI Preview. Press ⌘R to run the app.")
                .foregroundStyle(.secondary)
        }
    }

    private func statusRow(_ title: String, _ value: String) -> some View {
        LabeledContent(title) {
            Text(value)
                .textSelection(.enabled)
                .lineLimit(2)
                .multilineTextAlignment(.trailing)
        }
    }
}

#Preview {
    EngineSettingsView(session: .preview)
        .frame(width: 480)
}
