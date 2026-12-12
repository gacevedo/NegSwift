//
//  ContentView.swift
//  NegSwift
//

import SwiftUI

struct ContentView: View {
    @Bindable var engineSession: EngineSession
    @Binding var showAbout: Bool
    @Bindable var commandBridge: MainWindowCommandBridge
    @State private var showExportSheet = false
    @State private var showEngineSheet = false
    @State private var showResetSheet = false
    @State private var previewZoom = PreviewCanvasZoom.fit
    @State private var zoomToggleNonce = 0

    @AppStorage("negSwift.inspector.visible") private var showInspector = true
    @State private var isImportDropTargeted = false

    var body: some View {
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
                        onResetAdjustments: { showResetSheet = true },
                        onShowEngine: { showEngineSheet = true }
                    )
                    .inspectorColumnWidth(min: 280, ideal: 300, max: 420)
                }
        }
        .sheet(isPresented: $showExportSheet) {
            ExportSheetView(session: engineSession)
        }
        .sheet(isPresented: $showEngineSheet) {
            EngineSheetView(session: engineSession)
        }
        .sheet(isPresented: $showAbout) {
            AboutView()
        }
        .sheet(isPresented: $showResetSheet) {
            ResetAdjustmentsSheet(session: engineSession)
        }
        .navigationSplitViewStyle(.balanced)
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
        .onChange(of: engineSession.engineReady) { _, _ in syncCommandBridgeState() }
        .onChange(of: engineSession.frames.count) { _, _ in syncCommandBridgeState() }
        .onChange(of: engineSession.isExporting) { _, _ in syncCommandBridgeState() }
        .onChange(of: engineSession.isCropToolActive) { _, _ in syncCommandBridgeState() }
        .onChange(of: engineSession.isScratchToolActive) { _, _ in syncCommandBridgeState() }
        .onChange(of: engineSession.scratchHealRevision) { _, _ in syncCommandBridgeState() }
        .onChange(of: engineSession.previewImage) { _, _ in syncCommandBridgeState() }
        .onChange(of: engineSession.exportSelectionCount) { _, _ in syncCommandBridgeState() }
        .onChange(of: showExportSheet) { _, _ in syncCommandBridgeState() }
        .onChange(of: showEngineSheet) { _, _ in syncCommandBridgeState() }
        .onChange(of: showAbout) { _, _ in syncCommandBridgeState() }
        .onChange(of: showResetSheet) { _, _ in syncCommandBridgeState() }
        .overlay {
            if UITestSupport.isActive {
                ZStack {
                    CanvasZoomUITestReporterView()
                    ScratchCursorUITestReporterView()
                }
            }
        }
    }

    private var sidebar: some View {
        FilmStripView(
            frames: engineSession.frames.map(FilmStripItem.init),
            selectedIDs: filmStripSelection,
            canOpen: engineSession.engineReady,
            onSelectionChange: { ids in
                Task { await engineSession.selectFrames(ids) }
            },
            onOpenFolder: { Task { await openFolder() } },
            onOpenFile: { Task { await openFile() } }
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
        syncCommandBridgeState()
    }

    private func syncCommandBridgeState() {
        let modalOpen = showExportSheet || showEngineSheet || showAbout || showResetSheet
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
    }

    private func performOpenImport() async {
        guard engineSession.engineReady else { return }
        guard let urls = await FolderPicker.chooseImport() else { return }
        await engineSession.importDroppedURLs(urls)
    }

    @ViewBuilder
    private var previewPane: some View {
        ZStack {
            if let image = engineSession.previewImage {
                PreviewCanvasView(
                    session: engineSession,
                    zoom: $previewZoom,
                    zoomToggleNonce: zoomToggleNonce,
                    image: image
                )
            } else if !engineSession.isPreviewStale {
                VStack(spacing: 16) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 48))
                        .foregroundStyle(.secondary)
                    Text("Open a folder, open a file, or drop files here")
                        .foregroundStyle(.secondary)
                    if !engineSession.engineReady {
                        switch engineSession.state {
                        case .starting:
                            Text("Waiting for engine…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        case let .failed(message):
                            Text(message)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal)
                        default:
                            Text("Waiting for engine…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .importDropTarget(session: engineSession, isTargeted: $isImportDropTargeted)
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
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .padding(8)
                            .glassEffect(in: .rect(cornerRadius: 8))
                    }
                    if let error = engineSession.previewError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .padding(8)
                            .glassEffect(in: .rect(cornerRadius: 8))
                            .accessibilityIdentifier("negSwift.previewError")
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
