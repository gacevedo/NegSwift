//
//  MainToolbar.swift
//  NegSwift
//

import SwiftUI

/// Canvas toolbar: tools · rotate/flip · zoom · export · inspector.
struct MainToolbar: ToolbarContent {
    @Bindable var session: EngineSession
    let isAtFit: Bool
    @Binding var showInspector: Bool
    var onToggleZoom: () -> Void
    var onShowExportSheet: () -> Void

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Toggle(isOn: cropToolBinding) {
                Label("Crop", systemImage: "crop")
            }
            .help("Crop and straighten (⇧C)")
            .disabled(!canEditFrame)
            .accessibilityIdentifier("negSwift.cropToolToggle")

            Toggle(isOn: scratchToolBinding) {
                Label("Scratch Tool", systemImage: "bandage")
            }
            .help("Heal scratches and hairs (⇧S)")
            .disabled(!canEditFrame || session.previewImage == nil)
            .accessibilityIdentifier("negSwift.scratchToolToggle")
        }

        ToolbarSpacer(.fixed, placement: .primaryAction)

        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                session.rotateCounterClockwise()
            } label: {
                Label("Rotate Left", systemImage: "rotate.left")
            }
            .help("Rotate 90° counter-clockwise")
            .disabled(!canEditFrame)

            Button {
                session.rotateClockwise()
            } label: {
                Label("Rotate Right", systemImage: "rotate.right")
            }
            .help("Rotate 90° clockwise")
            .disabled(!canEditFrame)

            Menu {
                Button("Flip Horizontal") { session.toggleFlipHorizontal() }
                Button("Flip Vertical") { session.toggleFlipVertical() }
            } label: {
                Label("Flip", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right")
            }
            .help("Flip horizontal or vertical")
            .disabled(!canEditFrame)
        }

        ToolbarSpacer(.fixed, placement: .primaryAction)

        ToolbarItem(placement: .primaryAction) {
            Button(action: onToggleZoom) {
                if isAtFit {
                    Label("Actual Size", systemImage: "plus.magnifyingglass")
                } else {
                    Label("Zoom to Fit", systemImage: "arrow.down.right.and.arrow.up.left")
                }
            }
            .help(isAtFit ? "Actual size — 1:1 (Space)" : "Zoom to fit (Space)")
            .disabled(session.previewImage == nil)
            .accessibilityIdentifier("negSwift.zoomToggle")
        }

        ToolbarSpacer(.fixed, placement: .primaryAction)

        ToolbarItem(placement: .primaryAction) {
            ControlGroup {
                Button("Quick Export") {
                    Task { await session.quickExport() }
                }
                .help("Export a JPEG sized for sharing to your Downloads folder")
                .accessibilityIdentifier("negSwift.quickExport")

                Button("Export…", action: onShowExportSheet)
                    .help("Choose format, size and destination (⌘E)")
                    .accessibilityIdentifier("negSwift.exportSheet")
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .disabled(!canExport)
        }

        ToolbarItem(placement: .primaryAction) {
            Button {
                showInspector.toggle()
            } label: {
                Label("Inspector", systemImage: "sidebar.trailing")
            }
            .help(showInspector ? "Hide Inspector (⌃⌘I)" : "Show Inspector (⌃⌘I)")
            .accessibilityIdentifier("negSwift.inspectorToggle")
        }
    }

    private var canEditFrame: Bool {
        session.engineReady && session.selectedFrameID != nil && !session.isExporting
    }

    private var canExport: Bool {
        session.engineReady && session.selectedFrameID != nil && !session.isExporting
    }

    private var cropToolBinding: Binding<Bool> {
        Binding(
            get: { session.isCropToolActive },
            set: { newValue in
                guard newValue != session.isCropToolActive else { return }
                Task { @MainActor in
                    await Task.yield()
                    session.setCropToolActive(newValue)
                }
            }
        )
    }

    private var scratchToolBinding: Binding<Bool> {
        Binding(
            get: { session.isScratchToolActive },
            set: { newValue in
                guard newValue != session.isScratchToolActive else { return }
                Task { @MainActor in
                    await Task.yield()
                    session.setScratchToolActive(newValue)
                }
            }
        )
    }
}
