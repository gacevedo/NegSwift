//
//  ContentView.swift
//  NegSwift
//

import AppKit
import SwiftUI

struct ContentView: View {
    @Bindable var engineSession: EngineSession
    @Binding var showAbout: Bool
    @Bindable var commandBridge: MainWindowCommandBridge
    @State private var showExportSheet = false
    @State private var showResetDialog = false
    @State private var showCopySheet = false
    @State private var previewZoom = PreviewCanvasZoom.fit
    @State private var zoomToggleNonce = 0

    @AppStorage("negSwift.inspector.visible") private var showInspector = true
    @State private var isImportDropTargeted = false

    var body: some View {
        splitView
            .onAppear {
                wireCommandBridge()
            }
            .onChange(of: engineSession.selectedFrameID) { _, _ in
                guard !(UITestSupport.isActive && UITestSupport.canvasZoomToMaxDisplayScale) else {
                    syncCommandBridgeState()
                    return
                }
                previewZoom = .fit
                syncCommandBridgeState()
            }
            .onChange(of: commandBridgeInputs) { _, _ in syncCommandBridgeState() }
            .overlay {
                if UITestSupport.isActive {
                    ZStack {
                        CanvasZoomUITestReporterView()
                        ScratchCursorUITestReporterView()
                    }
                }
            }
    }

    /// Everything ``syncCommandBridgeState()`` reads. One `onChange` on this keeps `body`
    /// small enough for the CI compiler to type-check in time.
    private struct CommandBridgeInputs: Equatable {
        let engineReady: Bool
        let frameCount: Int
        let isExporting: Bool
        let isCropToolActive: Bool
        let isScratchToolActive: Bool
        let scratchHealRevision: Int
        let previewImage: NSImage?
        let exportSelectionCount: Int
        let adjustmentClipboard: AdjustmentClipboard?
        let canUndoPasteAdjustments: Bool
        let selectedFrameIDs: Set<UUID>
        let showExportSheet: Bool
        let showAbout: Bool
        let showResetDialog: Bool
        let showCopySheet: Bool
    }

    private var commandBridgeInputs: CommandBridgeInputs {
        CommandBridgeInputs(
            engineReady: engineSession.engineReady,
            frameCount: engineSession.frames.count,
            isExporting: engineSession.isExporting,
            isCropToolActive: engineSession.isCropToolActive,
            isScratchToolActive: engineSession.isScratchToolActive,
            scratchHealRevision: engineSession.scratchHealRevision,
            previewImage: engineSession.previewImage,
            exportSelectionCount: engineSession.exportSelectionCount,
            adjustmentClipboard: engineSession.adjustmentClipboard,
            canUndoPasteAdjustments: engineSession.canUndoPasteAdjustments,
            selectedFrameIDs: engineSession.selectedFrameIDs,
            showExportSheet: showExportSheet,
            showAbout: showAbout,
            showResetDialog: showResetDialog,
            showCopySheet: showCopySheet
        )
    }

    private var splitView: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 360)
        } detail: {
            previewPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(windowTitle)
                .navigationSubtitle(windowSubtitle)
                .toolbar {
                    MainToolbar(
                        session: engineSession,
                        isAtFit: previewZoom.isAtFit(),
                        showInspector: $showInspector,
                        onToggleZoom: { zoomToggleNonce &+= 1 },
                        onShowExportSheet: { showExportSheet = true }
                    )
                }
                .inspector(isPresented: $showInspector) {
                    InspectorView(
                        session: engineSession,
                        onResetAdjustments: { showResetDialog = true }
                    )
                    .inspectorColumnWidth(min: 280, ideal: 300, max: 420)
                }
        }
        .sheet(isPresented: $showExportSheet) {
            ExportSheetView(session: engineSession)
        }
        .sheet(isPresented: $showAbout) {
            AboutView()
        }
        .sheet(isPresented: $showCopySheet) {
            CopyAdjustmentsSheet(session: engineSession)
        }
        .confirmationDialog(
            "Reset adjustments?",
            isPresented: $showResetDialog,
            titleVisibility: .visible
        ) {
            Button("Reset This Image", role: .destructive) {
                Task { await engineSession.resetFrameEdits(applyToAll: false) }
            }
            .accessibilityIdentifier("negSwift.resetConfirm")
            if resetAllCount > 1 {
                Button("Reset All \(resetAllCount) Modified Images", role: .destructive) {
                    Task { await engineSession.resetFrameEdits(applyToAll: true) }
                }
                .accessibilityIdentifier("negSwift.resetApplyToAll")
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Returns to default settings and removes the saved .negpy sidecar. This cannot be undone.")
        }
        .navigationSplitViewStyle(.balanced)
    }

    private var sidebar: some View {
        FilmStripView(
            frames: engineSession.frames.map(FilmStripItem.init),
            selectedIDs: filmStripSelection,
            onSelectionChange: { ids in
                Task { await engineSession.selectFrames(ids) }
            }
        )
        .toolbar {
            ToolbarItem {
                Menu {
                    Button("Open Folder…") { Task { await openFolder() } }
                    Button("Open File…") { Task { await openFile() } }
                        .disabled(engineSession.isRenderingPreview)
                } label: {
                    Label("Open", systemImage: "plus")
                }
                .menuIndicator(.hidden)
                .help("Open a folder or scan file (⌘O)")
                .disabled(!engineSession.engineReady)
                .accessibilityIdentifier("negSwift.open")
            }
        }
    }

    private func openFolder() async {
        guard let url = await FolderPicker.chooseFolder(
            prompt: "Open Folder",
            recentKind: .importFolder
        ) else { return }
        await engineSession.importFolder(at: url)
    }

    private func openFile() async {
        guard !engineSession.isRenderingPreview else { return }
        guard let url = await FolderPicker.chooseScanFile() else { return }
        await engineSession.importFileFromPicker(url)
    }

    private var filmStripSelection: Set<UUID> {
        if !engineSession.selectedFrameIDs.isEmpty {
            return engineSession.selectedFrameIDs
        }
        return engineSession.selectedFrameID.map { [$0] } ?? []
    }

    private var selectedFrame: ScanFrame? {
        guard let id = engineSession.selectedFrameID else { return nil }
        return engineSession.frames.first { $0.id == id }
    }

    private var windowTitle: String {
        selectedFrame?.name ?? "NegSwift"
    }

    private var windowSubtitle: String {
        guard let frame = selectedFrame,
              let index = engineSession.frames.firstIndex(where: { $0.id == frame.id })
        else { return "" }
        var parts = ["\(index + 1) of \(engineSession.frames.count)", engineSession.currentEdit.processMode.label]
        let selectionCount = filmStripSelection.count
        if selectionCount > 1 {
            parts.append("\(selectionCount) selected")
        }
        return parts.joined(separator: " · ")
    }

    private func wireCommandBridge() {
        commandBridge.openImport = {
            Task { await performOpenImport() }
        }
        commandBridge.openExport = {
            showExportSheet = true
        }
        commandBridge.toggleCanvasZoom = {
            zoomToggleNonce &+= 1
        }
        commandBridge.toggleCropTool = {
            Task { @MainActor in
                await Task.yield()
                engineSession.setCropToolActive(!engineSession.isCropToolActive)
            }
        }
        commandBridge.toggleScratchTool = {
            Task { @MainActor in
                await Task.yield()
                engineSession.setScratchToolActive(!engineSession.isScratchToolActive)
            }
        }
        commandBridge.undoLastHeal = {
            Task {
                await engineSession.undoLastHeal()
            }
        }
        commandBridge.resetAdjustments = {
            showResetDialog = true
        }
        commandBridge.undoPasteAdjustments = {
            Task { await engineSession.undoPasteAdjustments() }
        }
        commandBridge.copyAdjustments = {
            showCopySheet = true
        }
        commandBridge.copyAdjustmentsWithLastChoice = {
            engineSession.copyAdjustments(groups: AdjustmentGroup.lastChoice(in: AppPreferencesStorage.defaults))
        }
        commandBridge.pasteAdjustments = {
            Task { await engineSession.pasteAdjustments() }
        }
        syncCommandBridgeState()
    }

    private func syncCommandBridgeState() {
        let modalOpen = showExportSheet || showAbout || showResetDialog || showCopySheet
        commandBridge.canOpenImport = engineSession.engineReady
        commandBridge.canOpenExport = engineSession.engineReady
            && !engineSession.frames.isEmpty
            && !engineSession.isExporting
        commandBridge.canToggleCanvasZoom = engineSession.previewImage != nil
            && !modalOpen
        commandBridge.canToggleCropTool = engineSession.engineReady
            && engineSession.selectedFrameID != nil
            && !modalOpen
        commandBridge.canToggleScratchTool = engineSession.engineReady
            && engineSession.selectedFrameID != nil
            && engineSession.previewImage != nil
            && !modalOpen
        commandBridge.canUndoLastHeal = engineSession.isScratchToolActive
            && engineSession.currentEdit.hasHealStrokes
            && !modalOpen
        commandBridge.canResetAdjustments = engineSession.engineReady
            && engineSession.selectedFrameID != nil
            && !engineSession.isExporting
            && !modalOpen
        commandBridge.canCopyAdjustments = engineSession.engineReady
            && engineSession.selectedFrameID != nil
            && !modalOpen
        commandBridge.canPasteAdjustments = engineSession.canPasteAdjustments
            && !modalOpen
        commandBridge.pasteGroupsSummary = engineSession.adjustmentClipboard?.groupsSummary ?? ""
        commandBridge.canUndoPasteAdjustments = engineSession.canUndoPasteAdjustments
            && !modalOpen
    }

    /// Modified frames a reset-all would touch (offered only with more than one).
    private var resetAllCount: Int {
        guard engineSession.frames.count > 1 else { return 0 }
        return engineSession.framePathsWithAdjustments().count
    }

    private func performOpenImport() async {
        guard engineSession.engineReady else { return }
        guard let urls = await FolderPicker.chooseImport() else { return }
        await engineSession.importDroppedURLs(urls)
    }

    @ViewBuilder
    private var previewPane: some View {
        ZStack {
            if let image = engineSession.canvasImage {
                PreviewCanvasView(
                    session: engineSession,
                    zoom: $previewZoom,
                    zoomToggleNonce: zoomToggleNonce,
                    image: image
                )
            } else if !engineSession.isPreviewStale, engineSession.frames.isEmpty {
                emptyState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .importDropTarget(session: engineSession, isTargeted: $isImportDropTargeted)
        .background {
            CompareKeyMonitorView(
                onBegin: { engineSession.beginCompare() },
                onEnd: { engineSession.endCompare() }
            )
        }
        .overlay(alignment: .top) {
            if engineSession.isComparing {
                compareBadge
            }
        }
        .overlay {
            if engineSession.isPreviewStale {
                previewLoadingOverlay
            }
        }
        .overlay {
            if engineSession.isExporting {
                ExportProgressView(
                    statusText: engineSession.exportProgressStatusText,
                    onCancel: { engineSession.cancelExport() }
                )
            }
        }
        .overlay(alignment: .bottom) {
            GlassEffectContainer(spacing: 8) {
                VStack(spacing: 8) {
                    if let error = engineSession.exportError {
                        ErrorNotice(message: error, accessibilityID: "negSwift.exportError") {
                            engineSession.clearExportError()
                        }
                    }
                    if let error = engineSession.previewError {
                        ErrorNotice(message: error, accessibilityID: "negSwift.previewError") {
                            engineSession.clearPreviewError()
                        }
                    }
                    if let notice = engineSession.adjustmentNotice {
                        Text(notice)
                            .font(.callout)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .glassEffect(in: .capsule)
                            .allowsHitTesting(false)
                            .accessibilityIdentifier("negSwift.adjustmentNotice")
                            .task(id: notice) {
                                try? await Task.sleep(for: .seconds(4))
                                if engineSession.adjustmentNotice == notice {
                                    engineSession.clearAdjustmentNotice()
                                }
                            }
                    }
                    if let hint = toolHint {
                        Text(hint)
                            .font(.callout)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .glassEffect(in: .capsule)
                            .allowsHitTesting(false)
                            .accessibilityIdentifier("negSwift.toolHint")
                    }
                }
            }
            .padding()
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        switch engineSession.state {
        case let .failed(message):
            ContentUnavailableView {
                Label("Engine Unavailable", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Retry") {
                    Task { await engineSession.restart() }
                }
                .buttonStyle(.glassProminent)
            }
        case .ready:
            ContentUnavailableView {
                Label("No Scans Open", systemImage: "photo.on.rectangle.angled")
            } description: {
                Text("Open a folder of negative scans or a single file — or drop them here.")
            } actions: {
                HStack(spacing: 12) {
                    Button("Open Folder…") { Task { await openFolder() } }
                        .buttonStyle(.glassProminent)
                        .accessibilityIdentifier("negSwift.openFolder")
                    Button("Open File…") { Task { await openFile() } }
                        .buttonStyle(.glass)
                        .accessibilityIdentifier("negSwift.openFile")
                }
                .controlSize(.large)
            }
        case .idle, .starting, .previewUnavailable:
            ProgressView("Starting engine…")
        }
    }

    /// One-line instructions for the active canvas tool.
    private var toolHint: String? {
        guard engineSession.previewImage != nil, !engineSession.isExporting else { return nil }
        if engineSession.isScratchToolActive {
            return engineSession.scratchInProgressPoints.isEmpty
                ? "Click points along a scratch or hair — click, don't drag"
                : "Return to apply · Esc to clear points"
        }
        if engineSession.isCropToolActive {
            return "Drag the box to crop · Return or click outside to apply"
        }
        return nil
    }

    /// Hold to compare (M21): says the canvas shows default settings, not the edit.
    private var compareBadge: some View {
        HStack(spacing: 6) {
            if engineSession.isLoadingCompare {
                ProgressView()
                    .controlSize(.small)
            }
            Text("Before · Default Settings")
                .font(.callout.weight(.medium))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .glassEffect(in: .capsule)
        .padding(.top, 12)
        .allowsHitTesting(false)
        .accessibilityIdentifier("negSwift.compareBadge")
    }

    private var previewLoadingOverlay: some View {
        ZStack {
            if engineSession.previewImage != nil {
                Color.black.opacity(0.25)
            }
            ProgressView(engineSession.previewLoadingMessage ?? "Loading image…")
                .fixedSize()
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .glassEffect(in: .rect(cornerRadius: 8))
                .accessibilityIdentifier("negSwift.previewLoading")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview {
    ContentView(
        engineSession: .preview,
        showAbout: .constant(false),
        commandBridge: MainWindowCommandBridge()
    )
}
