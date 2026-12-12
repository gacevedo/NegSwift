//
//  FilmStripView.swift
//  NegSwift
//

import SwiftUI

/// Film strip row data. Compares every field — `ScanFrame.==` compares only `id`, so passing
/// `[ScanFrame]` into a view hides thumbnail updates from SwiftUI and the strip never redraws.
struct FilmStripItem: Identifiable, Equatable {
    let id: UUID
    let name: String
    let thumbnail: NSImage?
    let isLoadingThumbnail: Bool

    init(_ frame: ScanFrame) {
        id = frame.id
        name = frame.name
        thumbnail = frame.thumbnail
        isLoadingThumbnail = frame.isLoadingThumbnail
    }
}

/// Sidebar film strip — native list selection (click, ⌘/⇧-click, arrow keys).
struct FilmStripView: View {
    let frames: [FilmStripItem]
    let selectedIDs: Set<UUID>
    let canOpen: Bool
    let onSelectionChange: (Set<UUID>) -> Void
    let onOpenFolder: () -> Void
    let onOpenFile: () -> Void

    var body: some View {
        if frames.isEmpty {
            ContentUnavailableView {
                Label("No Frames", systemImage: "film")
            } description: {
                Text("Open a folder or file to see frames.")
            } actions: {
                Button("Open Folder…", action: onOpenFolder)
                    .accessibilityIdentifier("negSwift.openFolder")
                Button("Open File…", action: onOpenFile)
                    .accessibilityIdentifier("negSwift.openFile")
            }
            .disabled(!canOpen)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(selection: selection) {
                ForEach(frames) { frame in
                    FilmStripRow(
                        name: frame.name,
                        thumbnail: frame.thumbnail,
                        isLoadingThumbnail: frame.isLoadingThumbnail
                    )
                    .tag(frame.id)
                }
            }
            .listStyle(.sidebar)
            .accessibilityIdentifier("negSwift.filmStrip")
        }
    }

    private var selection: Binding<Set<UUID>> {
        Binding(
            get: { selectedIDs },
            set: { newValue in
                guard newValue != selectedIDs, !newValue.isEmpty else { return }
                onSelectionChange(newValue)
            }
        )
    }
}

private struct FilmStripRow: View {
    let name: String
    let thumbnail: NSImage?
    let isLoadingThumbnail: Bool

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(.quaternary)
                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                } else if isLoadingThumbnail {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "photo")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 64, height: 64)

            Text(name)
                .font(.callout)
                .lineLimit(2)
                .truncationMode(.middle)
        }
        .padding(.vertical, 2)
    }
}
