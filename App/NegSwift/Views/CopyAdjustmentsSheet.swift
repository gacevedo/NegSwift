//
//  CopyAdjustmentsSheet.swift
//  NegSwift
//

import SwiftUI

/// Copy Adjustments (M20): choose which groups Paste Adjustments will apply.
struct CopyAdjustmentsSheet: View {
    @Bindable var session: EngineSession
    @Environment(\.dismiss) private var dismiss

    @AppStorage(AdjustmentGroup.storageKey) private var storedGroups =
        AdjustmentGroup.storageString(AdjustmentGroup.defaultSelection)

    private var groups: Set<AdjustmentGroup> {
        AdjustmentGroup.fromStorageString(storedGroups)
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Copy Adjustments")
                    .font(.title3.weight(.semibold))
                Text("From \(session.selectedFrameName ?? "—")")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 18)

            Form {
                Section {
                    ForEach(AdjustmentGroup.allCases) { group in
                        Toggle(isOn: binding(for: group)) {
                            Text(group.title)
                            Text(group.detail)
                        }
                        .accessibilityIdentifier("negSwift.copy.\(group.rawValue)")
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Text("Paste with ⇧⌘V.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Copy") {
                    session.copyAdjustments(groups: groups)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(groups.isEmpty)
                .accessibilityIdentifier("negSwift.copy.confirm")
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 18)
        }
        .frame(width: 480, height: 520)
    }

    private func binding(for group: AdjustmentGroup) -> Binding<Bool> {
        Binding(
            get: { groups.contains(group) },
            set: { isOn in
                var next = groups
                if isOn { next.insert(group) } else { next.remove(group) }
                storedGroups = AdjustmentGroup.storageString(next)
            }
        )
    }
}

#Preview {
    CopyAdjustmentsSheet(session: .preview)
}
