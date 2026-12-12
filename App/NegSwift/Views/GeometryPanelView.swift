//
//  GeometryPanelView.swift
//  NegSwift
//

import SwiftUI

/// Crop tool options — shown in the inspector while the crop tool is on.
struct GeometryPanelView: View {
    @Bindable var session: EngineSession

    var body: some View {
        Section("Crop & Rotate") {
            Picker("Ratio", selection: aspectRatioBinding) {
                ForEach(CropAspectRatio.allCases) { ratio in
                    Text(ratio.pickerLabel).tag(ratio)
                }
            }
            .pickerStyle(.menu)

            fineRotationRow

            if session.currentEdit.autoExposure {
                Toggle("Apply Auto Density while cropping", isOn: autoDensityUsesCropBinding)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .font(.caption)
            }

            Button("Reset Crop Box") {
                session.resetCrop()
            }
            .controlSize(.small)
        }
        .disabled(session.selectedFrameID == nil)
    }

    private var fineRotationRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Fine Rotation")
                    .font(.caption)
                Spacer()
                Text(String(format: "%.1f°", -session.currentEdit.fineRotation))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            GradientSlider(
                value: Binding(
                    get: { -session.currentEdit.fineRotation },
                    set: { session.setFineRotation(-$0) }
                ),
                style: .fineRotation,
                range: EditControlRanges.fineRotation,
                defaultValue: EditControlDefaults.fineRotation,
                onEditingChanged: { active in
                    if active {
                        session.beginFineRotationInteraction()
                    } else {
                        session.endFineRotationInteraction()
                    }
                }
            )
        }
    }

    private var aspectRatioBinding: Binding<CropAspectRatio> {
        Binding(
            get: { CropAspectRatio.canonical(session.currentEdit.autocropRatio) },
            set: { session.setAutocropRatio($0.rawValue) }
        )
    }

    private var autoDensityUsesCropBinding: Binding<Bool> {
        Binding(
            get: { session.currentEdit.autoDensityUsesCrop },
            set: { session.setAutoDensityUsesCrop($0) }
        )
    }
}

#Preview {
    Form {
        GeometryPanelView(session: .preview)
    }
    .formStyle(.grouped)
    .frame(width: 300)
}
