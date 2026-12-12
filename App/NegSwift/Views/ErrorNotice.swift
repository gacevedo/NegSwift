//
//  ErrorNotice.swift
//  NegSwift
//

import SwiftUI

/// Dismissible glass notice for preview / export errors, shown over the canvas.
struct ErrorNotice: View {
    let message: String
    var accessibilityID: String?
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            Text(message)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityIdentifier(accessibilityID ?? "")
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderless)
            .help("Dismiss")
            .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxWidth: 520)
        .glassEffect(in: .rect(cornerRadius: 12))
    }
}

#Preview {
    ErrorNotice(message: "No supported scans found in this folder.", onDismiss: {})
        .padding()
}
