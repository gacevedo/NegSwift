//
//  InspectorSection.swift
//  NegSwift
//

import SwiftUI

/// Collapsible inspector section — place inside the inspector's grouped `Form`.
struct InspectorSection<Content: View>: View {
    let title: String
    @Binding var isExpanded: Bool
    @ViewBuilder var content: () -> Content

    var body: some View {
        Section(isExpanded: $isExpanded) {
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        } header: {
            Text(title)
        }
    }
}
