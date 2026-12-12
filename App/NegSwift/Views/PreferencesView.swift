//
//  PreferencesView.swift
//  NegSwift
//

import SwiftUI

struct PreferencesView: View {
    @Bindable var preferences: AppPreferences
    @Bindable var session: EngineSession

    var body: some View {
        Form {
            Section {
                Picker("Preview quality", selection: $preferences.previewQuality) {
                    ForEach(PreviewQuality.allCases) { quality in
                        Text(quality.label).tag(quality)
                    }
                }
                .accessibilityIdentifier("negSwift.prefs.previewQuality")

                Toggle("Use GPU for preview and export", isOn: $preferences.preferGPU)
                    .toggleStyle(.switch)
                    .accessibilityIdentifier("negSwift.prefs.useGPU")

                Toggle("Auto-detect C-41 / B&W on new scans", isOn: $preferences.autodetectProcessMode)
                    .toggleStyle(.switch)
                    .accessibilityIdentifier("negSwift.prefs.autodetectProcessMode")

                Toggle("Auto crop film borders", isOn: $preferences.autoCropEnabled)
                    .toggleStyle(.switch)
                    .accessibilityIdentifier("negSwift.prefs.autoCropEnabled")

                Toggle("Straighten to film edges", isOn: $preferences.autoStraightenEnabled)
                    .toggleStyle(.switch)
                    .disabled(!preferences.autoCropEnabled)
                    .accessibilityIdentifier("negSwift.prefs.autoStraightenEnabled")

                Toggle("Turn people and pets upright", isOn: $preferences.autoOrientEnabled)
                    .toggleStyle(.switch)
                    .accessibilityIdentifier("negSwift.prefs.autoOrientEnabled")
            } header: {
                Text("Rendering")
            } footer: {
                Text(
                    "Lower preview quality renders faster. GPU falls back to CPU when unavailable. "
                        + "Auto-detect runs only on scans without a saved .negpy sidecar. "
                        + "Auto crop trims scanner bed borders on new scans; turn off to keep the full frame. "
                        + "Straighten turns a tilted frame level with its film edges before it is cropped. "
                        + "Turn upright rotates a sideways or upside-down photo of people or pets a quarter turn; "
                        + "other photos stay as scanned."
                )
            }

            Section {
                Toggle("Optical dust removal", isOn: $preferences.opticalDustRemovalEnabled)
                    .toggleStyle(.switch)
                    .accessibilityIdentifier("negSwift.prefs.opticalDustRemoval")

                if preferences.opticalDustRemovalEnabled {
                    LabeledContent("Threshold") {
                        HStack(spacing: 8) {
                            Slider(
                                value: $preferences.opticalDustThreshold,
                                in: EditControlRanges.dustThreshold
                            )
                            .accessibilityIdentifier("negSwift.prefs.opticalDustThreshold")
                            Text(String(format: "%.2f", preferences.opticalDustThreshold))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 36, alignment: .trailing)
                        }
                    }

                    LabeledContent("Size") {
                        HStack(spacing: 8) {
                            Slider(
                                value: Binding(
                                    get: { Double(preferences.opticalDustSize) },
                                    set: { preferences.opticalDustSize = Int($0.rounded()) }
                                ),
                                in: EditControlRanges.dustSize,
                                step: 1
                            )
                            .accessibilityIdentifier("negSwift.prefs.opticalDustSize")
                            Text("\(preferences.opticalDustSize) px")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                }
            } header: {
                Text("Retouch")
            } footer: {
                Text(
                    "Finds and removes small dust specks on the visible scan by local contrast — "
                        + "no infrared channel needed. Lower threshold catches more specks; size is the maximum spot radius."
                )
            }

            Section {
                Picker(BuiltInEngineBackend.userDataPickerLabel, selection: $preferences.userDataLocation) {
                    ForEach(BuiltInEngineBackend.selectableUserDataLocations) { location in
                        Text(location.label).tag(location)
                    }
                }
                .accessibilityIdentifier("negSwift.prefs.dataLocation")

                if preferences.userDataLocation == .custom {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Folder")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(customFolderLabel)
                                .lineLimit(2)
                                .font(.body)
                        }
                        Spacer()
                        Button("Choose…") {
                            Task { await chooseCustomDataFolder() }
                        }
                    }
                }

                LabeledContent("Active path") {
                    Text(preferences.resolvedUserDataDirectory.path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 260, alignment: .trailing)
                }
            } header: {
                Text(BuiltInEngineBackend.userDataSectionTitle)
            } footer: {
                Text(BuiltInEngineBackend.userDataSectionFooter)
            }
        }
        .formStyle(.grouped)
        .padding(20)
        .frame(width: 480)
        .accessibilityIdentifier("negSwift.settings")
        .disabled(session.isRestartingEngine)
        .overlay {
            if session.isRestartingEngine {
                ProgressView("Restarting engine…")
                    .padding(16)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .onChange(of: preferences.userDataLocation) { _, location in
            if location == .custom, preferences.customUserDataPath == nil {
                Task { await chooseCustomDataFolder() }
            }
        }
    }

    private var customFolderLabel: String {
        if let path = preferences.customUserDataPath {
            return (path as NSString).lastPathComponent
        }
        return "Not chosen"
    }

    private func chooseCustomDataFolder() async {
        guard let url = await FolderPicker.chooseFolder(
            prompt: "Engine Data Folder",
            recentKind: nil
        ) else { return }
        preferences.updateCustomUserDataPath(url.path)
    }
}

#Preview {
    PreferencesView(preferences: AppPreferences(), session: .preview)
}
