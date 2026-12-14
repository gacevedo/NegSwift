//
//  EngineSession.swift
//  NegSwift
//

import AppKit
import Foundation
import NegSwiftEngine
import Observation
import SwiftUI

@Observable
@MainActor
final class EngineSession {
    enum State: Equatable {
        case idle
        case starting
        case ready(EngineInfo)
        case failed(String)
        case previewUnavailable
    }

    private(set) var state: State = .idle
    private(set) var previewImage: NSImage?
    private(set) var isRenderingPreview = false
    private(set) var isDetectingProcessMode = false
    private(set) var previewError: String?
    private(set) var currentPath: String?
    private(set) var frames: [ScanFrame] = []
    private(set) var selectedFrameID: UUID?
    private(set) var selectedFrameIDs: Set<UUID> = []
    private var selectionAnchorID: UUID?
    private(set) var frameEdits: [String: FrameEditState] = [:]
    /// Edit stored by Copy Adjustments (M20); kept across folders until the next copy.
    private(set) var adjustmentClipboard: AdjustmentClipboard?
    /// Short canvas notice after a paste or its undo; the view clears it after a few seconds.
    private(set) var adjustmentNotice: String?
    /// Edits from before the last paste, for Undo Paste Adjustments.
    private var pasteUndo: PasteUndoRecord?
    private(set) var isCropToolActive = false
    private(set) var isCropOverlayReady = false
    private(set) var isScratchToolActive = false
    private(set) var scratchHealRevision = 0
    var scratchInProgressPoints: [CGPoint] = []
    private(set) var scratchInteractionRevision = 0
    private(set) var previewPixelSize: CGSize?
    private(set) var sourcePixelSizes: [String: CGSize] = [:]
    /// When set, the canvas shows a loading overlay with this message (e.g. during reset).
    private(set) var previewLoadingMessage: String?

    /// True when ``previewImage`` is the settled canvas print for ``currentPath``,
    /// not a strip thumbnail or embedded-splash placeholder.
    private(set) var isPreviewSettled = false

    /// True when ``previewImage`` is the S13g processed draft (512) for ``currentPath``.
    /// The refine pass is still in flight; the canvas is already a real print.
    private(set) var isPreviewDraft = false

    /// Tone snapshot when crop mode opens. Crop drags can re-meter live when
    /// ``autoDensityUsesCrop`` is on (via a wire ``analysis_rect`` that busts the engine cache).
    private var cropPreviewBaseline: FrameEditState?

    /// Set when crop mode closes; thumbnail refresh waits for the post-close preview render.
    private var pendingThumbnailRefreshAfterCropClose = false

    /// Waiting for a crop-preview render to seed ``manualCropRect`` from auto-crop bounds.
    private var pendingAutoCropSeed = false

    /// Fine-rotation drag: skip re-analyze until release; anchor is the angle at drag start.
    private(set) var isFineRotationInteracting = false
    private var fineRotationMeteringAnchor: Double = 0
    private var fineRotationPreviewTask: Task<Void, Never>?
    private var fineRotationPreviewDirty = false

    /// Screen-axis leveling grid shown while adjusting fine rotation (NegPy parity).
    private(set) var showRotationGuide = false
    private var rotationGuideHideTask: Task<Void, Never>?
    private var rotationGuideLingerDuration: Duration = .seconds(1)

    private var backend: SelectedEngineBackend
    private let preferences: AppPreferences
    private let previewDebounce = DebounceScheduler(interval: DebounceScheduler.previewInterval)
    private let saveDebounce = DebounceScheduler(interval: DebounceScheduler.saveInterval)
    private let thumbnailDebounce = DebounceScheduler(interval: DebounceScheduler.previewInterval)
    private var dirtyPaths: Set<String> = []
    private var scopedFolderURL: URL?
    private var scopedFileURLs: [String: URL] = [:]
    private var stripGeneration = 0
    private var previewGeneration = 0
    private var thumbnailGeneration = 0
    private var prefetchGeneration = 0
    private var pathsWithSidecar: Set<String> = []
    private var isThumbnailLoadRunning = false
    private var thumbnailReloadPending = false
    private var thumbnailReloadPasses = 0
    private static let thumbnailLoadConcurrency = 3
    private static let maxThumbnailReloadPasses = 3
    private(set) var isExporting = false
    private(set) var isRestartingEngine = false
    private(set) var activeExportSettings: ExportSettings?
    private(set) var batchExportProgress: BatchExportProgress?
    private(set) var exportError: String?

    private var exportTask: Task<[ExportResult], Error>?
    private var previewMemo = PreviewRenderMemo()
    /// Hold to compare (M21): default-edit prints per path. The fingerprint holds only process
    /// mode and framing, so tone and color edits keep the entry valid.
    private var compareMemo = PreviewRenderMemo()
    /// True while the compare key is held.
    private(set) var isComparing = false
    /// The default-edit print for ``compareImagePath``; nil until its render lands.
    private(set) var compareImage: NSImage?
    private var compareImagePath: String?
    private var compareGeneration = 0
    /// Tests pin progressive first paint so UserDefaults backend does not change call counts.
    private var progressiveFirstPaintOverride: Bool?

    #if DEBUG
    private var exportTestRecords: [EngineExportCallRecord] = []
    private var exportTestHandler: (@Sendable (EngineExportCallRecord) async throws -> ExportResult)?
    private var renderTestRecords: [EngineRenderCallRecord] = []
    private var renderTestHandler: (@Sendable (EngineRenderCallRecord) async throws -> RenderResult)?
    #endif

    var engineReady: Bool {
        if case .ready = state { return true }
        return false
    }

    var activeEngineBackendLabel: String {
        BuiltInEngineBackend.label
    }

    init(preferences: AppPreferences) {
        self.preferences = preferences
        self.backend = SelectedEngineBackend()
        preferences.onPreviewSettingsChanged = { [weak self] in
            Task { @MainActor in
                self?.applyAutoCropPreferenceToLoadedEdits()
                self?.applyOpticalDustPreferenceToLoadedEdits()
                self?.refreshPreviewNow()
            }
        }
        preferences.onUserDataLocationChanged = { [weak self] in
            Task { @MainActor in
                await self?.restartEnginePreservingWorkspace()
            }
        }
    }

    /// The image the canvas shows: the default-edit print while compare is held and ready, else the edit.
    var canvasImage: NSImage? {
        if isShowingCompare, let compareImage { return compareImage }
        return previewImage
    }

    /// Compare is held and its print for the selected frame is on the canvas.
    var isShowingCompare: Bool {
        isComparing && compareImage != nil && compareImagePath == selectedFramePath
    }

    /// Compare is held but its print is still rendering.
    var isLoadingCompare: Bool {
        isComparing && !isShowingCompare
    }

    var canCompare: Bool {
        engineReady && previewImage != nil && selectedFramePath != nil
            && !isCropToolActive && !isScratchToolActive && !isExporting
    }

    var currentEdit: FrameEditState {
        guard let path = selectedFramePath else { return FrameEditState() }
        return frameEdits[path] ?? FrameEditState()
    }

    var selectedFrameName: String? {
        guard let id = selectedFrameID else { return nil }
        return frames.first(where: { $0.id == id })?.name
    }

    var selectedFramePath: String? {
        guard let id = selectedFrameID else { return nil }
        return frames.first(where: { $0.id == id })?.path
    }

    /// Film-strip paths with a saved ``.negpy`` sidecar or unsaved in-memory edits.
    func framePathsWithAdjustments() -> [String] {
        frames.map(\.path).filter { path in
            dirtyPaths.contains(path) || SidecarLocator.exists(forScanPath: path)
        }
    }

    /// True while the canvas does not yet have a settled or draft preview for the selected frame.
    /// Strip thumbs and splash stay visible underneath the overlay until a processed print lands.
    var isPreviewStale: Bool {
        guard let selected = selectedFramePath else { return false }
        if previewLoadingMessage != nil { return true }
        if currentPath == selected, isPreviewSettled { return false }
        if currentPath == selected, isPreviewDraft { return false }
        if isRenderingPreview { return true }
        if previewError != nil { return false }
        return true
    }

    /// S13g two-pass first paint on the Swift backend (512 draft, then 1600/2400 refine).
    private var usesProgressiveFirstPaint: Bool {
        if let progressiveFirstPaintOverride { return progressiveFirstPaintOverride }
        return BuiltInEngineBackend.usesProgressiveFirstPaint
    }

    func clearExportError() {
        exportError = nil
    }

    func clearPreviewError() {
        previewError = nil
    }

    func noteExportError(_ message: String) {
        exportError = message
    }

    var exportProgressStatusText: String {
        batchExportProgress?.statusText ?? activeExportSettings?.progressStatusText ?? "Exporting…"
    }

    func frames(for scope: ExportScope) -> [ScanFrame] {
        frames.resolvingExportScope(
            scope,
            selectedFrameID: selectedFrameID,
            selectedFrameIDs: exportSelectedFrameIDs
        )
    }

    var exportSelectedFrameIDs: Set<UUID> {
        selectedFrameIDs
    }

    var exportSelectionCount: Int {
        frames(for: .selected).count
    }

    var hasMultiExportSelection: Bool {
        selectedFrameIDs.count >= 2
    }

    var defaultExportScope: ExportScope {
        if exportSelectionCount >= 2 { return .selected }
        return .current
    }

    func cancelExport() {
        exportTask?.cancel()
    }

    func quickExport() async {
        guard let destination = UITestSupport.exportDestinationURL ?? RecentPathsStore.quickExportDestinationURL() else {
            exportError = "No export folder available. Use Export… to choose a destination."
            return
        }
        clearExportError()
        let gotAccess = destination.startAccessingSecurityScopedResource()
        defer {
            if gotAccess {
                destination.stopAccessingSecurityScopedResource()
            }
        }
        do {
            if let path = selectedFramePath {
                await ensureEditLoaded(for: path)
            }
            let settings = ExportSettings.quickExport(
                for: currentEdit,
                sourceSize: selectedFramePath.flatMap { sourcePixelSizes[$0] }
            )
            _ = try await exportCurrentFrame(to: destination, settings: settings)
            RecentPathsStore.remember(destination, for: .exportFolder)
        } catch is CancellationError {
            return
        } catch {
            return
        }
    }

    func exportCurrentFrame(to destination: URL, settings: ExportSettings) async throws -> ExportResult {
        let results = try await exportBatch(scope: .current, to: destination, settings: settings)
        guard let result = results.first else {
            throw EngineClientError.notRunning
        }
        return result
    }

    @discardableResult
    func exportBatch(
        scope: ExportScope,
        to destination: URL,
        settings: ExportSettings
    ) async throws -> [ExportResult] {
        guard engineReady else {
            throw EngineClientError.notRunning
        }
        let targets = frames(for: scope)
        guard !targets.isEmpty else {
            throw EngineClientError.notRunning
        }

        exportTask?.cancel()
        await flushPendingSaves()

        let preferGPU = PreviewRenderSettings(preferences: preferences).preferGPU
        let destPath = destination.path
        let task = Task { @MainActor () throws -> [ExportResult] in
            var results: [ExportResult] = []
            let total = targets.count
            for (index, frame) in targets.enumerated() {
                try Task.checkCancellation()
                batchExportProgress = BatchExportProgress(
                    scope: scope,
                    settings: settings,
                    completed: index,
                    total: total,
                    currentName: frame.name
                )
                await ensureEditLoaded(for: frame.path)
                let path = frame.path
                let config = pipelineConfig(for: frameEdits[path] ?? defaultEditState())
                let gotAccess = beginFileAccess(for: frame.url)
                defer {
                    if gotAccess {
                        endFileAccess(for: frame.url)
                    }
                }
                let result: ExportResult
                #if DEBUG
                if let exportTestHandler {
                    let record = EngineExportCallRecord(
                        path: path,
                        config: config,
                        settings: settings
                    )
                    exportTestRecords.append(record)
                    result = try await exportTestHandler(record)
                } else {
                    result = try await backend.export(
                        path: path,
                        destDir: destPath,
                        config: config,
                        export: settings,
                        preferGPU: preferGPU
                    )
                }
                #else
                result = try await backend.export(
                    path: path,
                    destDir: destPath,
                    config: config,
                    export: settings,
                    preferGPU: preferGPU
                )
                #endif
                previewMemo.invalidate(path: path)
                results.append(result)
            }
            return results
        }
        exportTask = task
        isExporting = true
        activeExportSettings = settings
        exportError = nil
        batchExportProgress = BatchExportProgress(
            scope: scope,
            settings: settings,
            completed: 0,
            total: targets.count,
            currentName: targets[0].name
        )
        defer {
            isExporting = false
            activeExportSettings = nil
            batchExportProgress = nil
            exportTask = nil
        }
        do {
            return try await task.value
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            exportError = error.localizedDescription
            throw error
        }
    }

    func setProcessMode(_ value: ProcessMode) { updateEdit { $0.processMode = value } }

    func autodetectProcessModeForSelectedFrame() async {
        guard let path = selectedFramePath else { return }
        isDetectingProcessMode = true
        defer { isDetectingProcessMode = false }
        previewError = nil
        guard let detected = await detectProcessMode(path: path, force: true, reportError: true) else { return }
        guard currentEdit.processMode != detected else { return }
        updateEdit { $0.processMode = detected }
        thumbnailGeneration += 1
        await refreshThumbnail(for: path, generation: thumbnailGeneration)
    }

    func setDensity(_ value: Double) { updateEdit { $0.density = value } }
    func setGrade(_ value: Double) { updateEdit { $0.grade = value } }
    func setShadowDensity(_ value: Double) { updateEdit { $0.shadowDensity = value } }
    func setHighlightDensity(_ value: Double) { updateEdit { $0.highlightDensity = value } }
    func setShadowGrade(_ value: Double) { updateEdit { $0.shadowGrade = value } }
    func setHighlightGrade(_ value: Double) { updateEdit { $0.highlightGrade = value } }
    func setSaturation(_ value: Double) { updateEdit { $0.saturation = value } }
    func setWBCyan(_ value: Double) { updateEdit { $0.wbCyan = value } }
    func setWBMagenta(_ value: Double) { updateEdit { $0.wbMagenta = value } }
    func setWBYellow(_ value: Double) { updateEdit { $0.wbYellow = value } }
    func setAutoExposure(_ value: Bool) { updateEdit { $0.autoExposure = value } }
    func setAutoNormalizeContrast(_ value: Bool) { updateEdit { $0.autoNormalizeContrast = value } }
    func setAnalysisBuffer(_ value: Double) { updateEdit { $0.analysisBuffer = value } }
    func setAutoDensityUsesCrop(_ value: Bool) { updateEdit { $0.autoDensityUsesCrop = value } }

    func resetCurrentFrameEdits() async {
        await resetFrameEdits(applyToAll: false)
    }

    func resetFrameEdits(applyToAll: Bool) async {
        let targetPaths: [String]
        if applyToAll {
            targetPaths = framePathsWithAdjustments()
            guard !targetPaths.isEmpty else { return }
        } else {
            guard let path = selectedFramePath else { return }
            targetPaths = [path]
        }

        let selectedPath = selectedFramePath
        let resetsSelected = selectedPath.map { targetPaths.contains($0) } ?? false
        endCompare()

        previewDebounce.cancel()
        saveDebounce.cancel()
        thumbnailDebounce.cancel()
        isCropToolActive = false
        isCropOverlayReady = false
        isScratchToolActive = false
        scratchInProgressPoints = []
        cropPreviewBaseline = nil
        pendingThumbnailRefreshAfterCropClose = false
        pendingAutoCropSeed = false

        if resetsSelected {
            previewLoadingMessage = "Resetting adjustments…"
            previewError = nil
        }

        for path in targetPaths {
            guard let frame = frames.first(where: { $0.path == path }) else { continue }

            previewMemo.invalidate(path: path)
            frameEdits[path] = defaultEditState()
            dirtyPaths.remove(path)
            pathsWithSidecar.remove(path)

            let gotAccess = beginFileAccess(for: frame.url)
            defer {
                if gotAccess {
                    endFileAccess(for: frame.url)
                }
            }

            do {
                _ = try await backend.resetConfig(path: path)
            } catch {
                previewError = "Could not reset edits: \(error.localizedDescription)"
                previewLoadingMessage = nil
                return
            }

            if preferences.autodetectProcessMode,
               let detected = await detectProcessMode(path: path, force: false)
            {
                frameEdits[path]?.processMode = detected
            }
            if var edit = frameEdits[path] {
                edit.autoCropEnabled = preferences.autoCropEnabled
                edit.autocropSquare = preferences.autoStraightenEnabled
                edit.autoOrient = preferences.autoOrientEnabled
                applyOpticalDustPreferences(to: &edit)
                frameEdits[path] = edit
            }

            if let index = frames.firstIndex(where: { $0.path == path }) {
                updateFrame(at: index) { $0.thumbnail = nil }
            }
        }

        if resetsSelected,
           let selectedPath,
           let frame = frames.first(where: { $0.path == selectedPath })
        {
            previewLoadingMessage = "Loading preview…"
            previewGeneration += 1
            let generation = previewGeneration
            await renderPreview(at: frame.url, generation: generation)
            previewLoadingMessage = nil
        } else {
            previewLoadingMessage = nil
        }

        let thumbPaths = targetPaths.filter { $0 != selectedPath }
        guard !thumbPaths.isEmpty else { return }
        Task { @MainActor in
            for path in thumbPaths {
                await refreshThumbnail(for: path)
            }
        }
    }

    // MARK: - Hold to compare (M21)

    /// Show the frame at default edit state (same framing) until ``endCompare()``.
    func beginCompare() {
        guard !isComparing, canCompare,
              let path = selectedFramePath,
              let frame = frames.first(where: { $0.path == path })
        else { return }
        isComparing = true
        let config = compareConfig(for: path)
        let settings = PreviewRenderSettings(preferences: preferences)
        let fingerprint = PreviewMemoFingerprint.make(pipelineConfig: config, settings: settings, cropPreviewFull: false)
        if let entry = compareMemo.get(path: path, fingerprint: fingerprint) {
            compareImage = entry.image
            compareImagePath = path
            return
        }
        compareImage = nil
        compareImagePath = nil
        compareGeneration += 1
        let generation = compareGeneration
        Task {
            await renderCompare(
                frame: frame,
                config: config,
                settings: settings,
                fingerprint: fingerprint,
                generation: generation
            )
        }
    }

    /// Back to the edit. A compare render still in flight lands in the memo for the next hold.
    func endCompare() {
        isComparing = false
    }

    private func compareConfig(for path: String) -> FrameEditState {
        let edit = frameEdits[path] ?? defaultEditState()
        return pipelineConfig(for: edit.compareBaseline(defaults: defaultEditState()))
    }

    private func renderCompare(
        frame: ScanFrame,
        config: FrameEditState,
        settings: PreviewRenderSettings,
        fingerprint: String,
        generation: Int
    ) async {
        let gotAccess = beginFileAccess(for: frame.url)
        defer {
            if gotAccess {
                endFileAccess(for: frame.url)
            }
        }
        let result: RenderResult
        do {
            result = try await engineRender(
                path: frame.path,
                longEdgePx: settings.longEdgePx,
                preferGPU: settings.preferGPU,
                config: config,
                cropPreviewFull: false
            )
        } catch {
            return
        }
        let image: NSImage?
        if let native = result.nativePreview {
            image = Self.nsImage(from: native)
        } else if let base64 = result.imageBase64 {
            image = await decodePreviewImage(base64: base64, format: result.previewFormat)
        } else {
            image = nil
        }
        guard let image else { return }
        compareMemo.store(
            path: frame.path,
            fingerprint: fingerprint,
            image: image,
            pixelSize: CGSize(width: result.width, height: result.height)
        )
        guard generation == compareGeneration else { return }
        compareImage = image
        compareImagePath = frame.path
    }

    // MARK: - Copy / paste adjustments (M20)

    /// Store the selected frame's edit and the `groups` that Paste Adjustments will apply.
    func copyAdjustments(groups: Set<AdjustmentGroup>) {
        guard !groups.isEmpty, let path = selectedFramePath, let name = selectedFrameName else { return }
        adjustmentClipboard = AdjustmentClipboard(sourcePath: path, sourceName: name, edit: currentEdit, groups: groups)
    }

    func clearAdjustmentNotice() {
        adjustmentNotice = nil
    }

    /// Film-strip selection (or the current frame), less the frame the adjustments came from.
    var pasteTargetFrames: [ScanFrame] {
        guard let clipboard = adjustmentClipboard else { return [] }
        return frames(for: .selected).filter { $0.path != clipboard.sourcePath }
    }

    var canPasteAdjustments: Bool {
        engineReady && !isExporting && !isCropToolActive && !isScratchToolActive
            && adjustmentClipboard?.groups.isEmpty == false && !pasteTargetFrames.isEmpty
    }

    /// Apply the copied groups to every paste target and save each sidecar.
    func pasteAdjustments() async {
        guard canPasteAdjustments, let clipboard = adjustmentClipboard else { return }
        let groups = clipboard.groups
        let targets = pasteTargetFrames
        await flushPendingSaves()

        let selectedPath = selectedFramePath
        var changedPaths: [String] = []
        var undoEntries: [PasteUndoEntry] = []
        for frame in targets {
            let path = frame.path
            await ensureEditLoaded(for: path, scheduleAutodetect: false)
            if !groups.contains(.processAndAuto),
               preferences.autodetectProcessMode,
               !pathsWithSidecar.contains(path),
               let detected = await detectProcessMode(path: path, force: false)
            {
                frameEdits[path]?.processMode = detected
            }
            let before = frameEdits[path] ?? defaultEditState()
            let after = before.pasting(groups, from: clipboard.edit)
            guard after != before || !pathsWithSidecar.contains(path) else { continue }

            let hadSidecar = pathsWithSidecar.contains(path) || SidecarLocator.exists(forScanPath: path)
            previewMemo.invalidate(path: path)
            frameEdits[path] = after
            dirtyPaths.insert(path)
            await persistEdit(for: path)
            changedPaths.append(path)
            undoEntries.append(PasteUndoEntry(path: path, before: before, after: after, hadSidecar: hadSidecar))
        }
        if !undoEntries.isEmpty {
            pasteUndo = PasteUndoRecord(entries: undoEntries)
        }
        let count = targets.count
        adjustmentNotice = "Pasted \(clipboard.groupsSummary) to \(count == 1 ? targets[0].name : "\(count) images") · ⌘Z to undo"

        refreshAfterEditChange(paths: changedPaths, selectedPath: selectedPath)
    }

    /// The last paste can be undone while every target still holds what the paste wrote.
    /// Any later edit of a target (slider, crop, heal, reset) makes it unavailable.
    var canUndoPasteAdjustments: Bool {
        guard engineReady, !isExporting, !isCropToolActive, !isScratchToolActive,
              let record = pasteUndo
        else { return false }
        return record.entries.allSatisfy { entry in
            frames.contains(where: { $0.path == entry.path }) && frameEdits[entry.path] == entry.after
        }
    }

    /// Put back each target's edit from before the last paste. A target that had no sidecar
    /// before the paste has its sidecar removed again, as Reset does.
    func undoPasteAdjustments() async {
        guard canUndoPasteAdjustments, let record = pasteUndo else { return }
        pasteUndo = nil
        let count = record.entries.count
        adjustmentNotice = "Undid paste on \(count == 1 ? "1 image" : "\(count) images")"
        await flushPendingSaves()

        let selectedPath = selectedFramePath
        var changedPaths: [String] = []
        for entry in record.entries {
            let path = entry.path
            guard let frame = frames.first(where: { $0.path == path }) else { continue }
            previewMemo.invalidate(path: path)
            frameEdits[path] = entry.before
            if entry.hadSidecar {
                dirtyPaths.insert(path)
                await persistEdit(for: path)
            } else {
                dirtyPaths.remove(path)
                let gotAccess = beginFileAccess(for: frame.url)
                defer {
                    if gotAccess {
                        endFileAccess(for: frame.url)
                    }
                }
                do {
                    _ = try await backend.resetConfig(path: path)
                    pathsWithSidecar.remove(path)
                } catch {
                    previewError = "Could not undo paste: \(error.localizedDescription)"
                }
            }
            changedPaths.append(path)
        }
        refreshAfterEditChange(paths: changedPaths, selectedPath: selectedPath)
    }

    private func refreshAfterEditChange(paths changedPaths: [String], selectedPath: String?) {
        if let selectedPath, changedPaths.contains(selectedPath) {
            refreshPreviewNow()
        }
        let thumbPaths = changedPaths.filter { $0 != selectedPath }
        guard !thumbPaths.isEmpty else { return }
        Task { @MainActor in
            for path in thumbPaths {
                await refreshThumbnail(for: path)
            }
        }
    }

    var isLoadingCropPreview: Bool {
        isCropToolActive && !isCropOverlayReady
    }

    func setCropToolActive(_ active: Bool) {
        guard isCropToolActive != active else { return }
        endCompare()
        clearFineRotationInteraction()
        if active {
            if isScratchToolActive {
                isScratchToolActive = false
                scratchInProgressPoints = []
                ScratchCursor.reset()
            }
            let edit = currentEdit
            pendingAutoCropSeed = edit.manualCropRect == nil && edit.autoCropEnabled
            if !pendingAutoCropSeed {
                initializeCropRectIfNeeded()
            }
            if let path = selectedFramePath {
                cropPreviewBaseline = frameEdits[path] ?? FrameEditState()
            }
            isCropOverlayReady = false
            isCropToolActive = true
        } else {
            isCropToolActive = false
            isCropOverlayReady = false
            cropPreviewBaseline = nil
            pendingAutoCropSeed = false
            pendingThumbnailRefreshAfterCropClose = true
            thumbnailDebounce.cancel()
        }
        refreshPreviewNow()
    }

    func setScratchToolActive(_ active: Bool) {
        guard isScratchToolActive != active else { return }
        endCompare()
        if active {
            if isCropToolActive {
                setCropToolActive(false)
            }
            isScratchToolActive = true
            applyScratchSeedFromUITestIfNeeded()
        } else {
            isScratchToolActive = false
            scratchInProgressPoints = []
            ScratchCursor.reset()
        }
    }

    func appendScratchInProgressPoint(_ point: CGPoint) {
        scratchInProgressPoints.append(point)
        scratchInteractionRevision += 1
    }

    func removeLastScratchInProgressPoint() {
        guard !scratchInProgressPoints.isEmpty else { return }
        scratchInProgressPoints.removeLast()
        scratchInteractionRevision += 1
    }

    func clearScratchInProgressPoints() {
        guard !scratchInProgressPoints.isEmpty else { return }
        scratchInProgressPoints = []
        scratchInteractionRevision += 1
    }

    func finishScratchInProgress() async {
        let points = scratchInProgressPoints
        scratchInProgressPoints = []
        guard !points.isEmpty else { return }
        await commitScratchStroke(points: points)
    }

    func handleScratchEscape() {
        if !scratchInProgressPoints.isEmpty {
            clearScratchInProgressPoints()
        } else {
            setScratchToolActive(false)
        }
    }

    private func applyScratchSeedFromUITestIfNeeded() {
        guard UITestSupport.isActive,
              scratchInProgressPoints.isEmpty,
              let seed = UITestSupport.scratchSeedPoints
        else { return }
        scratchInProgressPoints = seed
        scratchInteractionRevision += 1
    }

    func setManualDustSize(_ value: Int) {
        let clamped = min(max(value, Int(EditControlRanges.manualDustSize.lowerBound)), Int(EditControlRanges.manualDustSize.upperBound))
        updateEdit(refreshPreview: false) { $0.manualDustSize = clamped }
    }

    func commitScratchStroke(points: [CGPoint]) async {
        guard isScratchToolActive,
              let path = selectedFramePath,
              let frame = frames.first(where: { $0.path == path }),
              !points.isEmpty
        else { return }

        let wirePoints = points.map { [Double($0.x), Double($0.y)] }
        let config = pipelineConfig(for: currentEdit)

        let gotAccess = beginFileAccess(for: frame.url)
        defer {
            if gotAccess {
                endFileAccess(for: frame.url)
            }
        }

        do {
            let result = try await backend.appendHealStroke(
                path: path,
                points: wirePoints,
                brushSize: config.manualDustSize,
                config: config
            )
            previewMemo.invalidate(path: path)
            var edit = frameEdits[path] ?? defaultEditState()
            edit.manualHealStrokes = result.manualHealStrokes
            frameEdits[path] = edit
            dirtyPaths.insert(path)
            scratchHealRevision += 1
            scheduleDebouncedSave(for: path)
            scheduleDebouncedPreview(for: frame)
        } catch {
            previewError = "Could not apply heal stroke: \(error.localizedDescription)"
        }
    }

    func undoLastHeal() async {
        guard isScratchToolActive,
              currentEdit.hasHealStrokes,
              let path = selectedFramePath,
              let frame = frames.first(where: { $0.path == path })
        else { return }

        let config = pipelineConfig(for: currentEdit)
        let gotAccess = beginFileAccess(for: frame.url)
        defer {
            if gotAccess {
                endFileAccess(for: frame.url)
            }
        }

        do {
            let result = try await backend.undoLastHeal(path: path, config: config)
            guard result.removed != nil else { return }
            previewMemo.invalidate(path: path)
            var edit = frameEdits[path] ?? defaultEditState()
            edit.manualHealStrokes = result.manualHealStrokes
            frameEdits[path] = edit
            dirtyPaths.insert(path)
            scratchHealRevision += 1
            scheduleDebouncedSave(for: path)
            scheduleDebouncedPreview(for: frame)
        } catch {
            previewError = "Could not undo heal: \(error.localizedDescription)"
        }
    }

    func setFineRotation(_ value: Double) {
        guard let path = selectedFramePath,
              let frame = frames.first(where: { $0.path == path })
        else { return }
        previewMemo.invalidate(path: path)
        var edit = frameEdits[path] ?? defaultEditState()
        edit.fineRotation = value
        frameEdits[path] = edit
        dirtyPaths.insert(path)
        scheduleDebouncedSave(for: path)
        syncCropPreviewBaselineGeometry(from: edit)
        if isFineRotationInteracting {
            pulseRotationGuide()
            scheduleFineRotationInteractionPreview()
        } else {
            scheduleDebouncedPreview(for: frame)
        }
    }

    func beginFineRotationInteraction() {
        guard !isFineRotationInteracting else { return }
        isFineRotationInteracting = true
        fineRotationMeteringAnchor = currentEdit.fineRotation
        previewDebounce.cancel()
        pulseRotationGuide()
    }

    func pulseRotationGuide() {
        showRotationGuide = true
        rotationGuideHideTask?.cancel()
        rotationGuideHideTask = Task {
            try? await Task.sleep(for: rotationGuideLingerDuration)
            guard !Task.isCancelled else { return }
            showRotationGuide = false
        }
    }

    func endFineRotationInteraction() {
        guard isFineRotationInteracting else { return }
        isFineRotationInteracting = false
        cancelFineRotationPreviewDrain()
        refreshPreviewNow()
    }

    private func clearFineRotationInteraction() {
        isFineRotationInteracting = false
        cancelFineRotationPreviewDrain()
    }

    private func cancelFineRotationPreviewDrain() {
        fineRotationPreviewTask?.cancel()
        fineRotationPreviewTask = nil
        fineRotationPreviewDirty = false
    }

    /// Serial drain: each preview finishes before the next starts so generation bumps do not
    /// cancel in-flight renders during a continuous drag.
    private func scheduleFineRotationInteractionPreview() {
        fineRotationPreviewDirty = true
        guard fineRotationPreviewTask == nil else { return }
        fineRotationPreviewTask = Task { @MainActor in
            while !Task.isCancelled {
                guard fineRotationPreviewDirty else { break }
                fineRotationPreviewDirty = false
                guard isFineRotationInteracting,
                      let path = selectedFramePath,
                      let frame = frames.first(where: { $0.path == path })
                else { break }
                previewDebounce.cancel()
                previewGeneration += 1
                let generation = previewGeneration
                await renderPreview(at: frame.url, generation: generation)
                if !fineRotationPreviewDirty { break }
            }
            fineRotationPreviewTask = nil
        }
    }

    private var meteringAnchorForPreview: Float? {
        isFineRotationInteracting ? Float(fineRotationMeteringAnchor) : nil
    }

    func setAutocropRatio(_ value: String) {
        guard isCropToolActive else { return }
        updateEdit(refreshPreview: false) { edit in
            edit.autocropRatio = value
            if let size = previewPixelSize {
                edit.manualCropRect = NormalizedRect.centered(
                    ratioLabel: value,
                    imageAspect: size.width / max(size.height, 1)
                )
                edit.cropFromAuto = false
                edit.cropDetectKey = ""
            }
        }
    }

    func setManualCropRect(_ rect: NormalizedRect) {
        updateEdit(refreshPreview: false) {
            $0.manualCropRect = rect
            $0.cropFromAuto = false
            $0.cropDetectKey = ""
            $0.autoCropEnabled = false
        }
        guard isCropToolActive,
              currentEdit.autoExposure,
              currentEdit.autoDensityUsesCrop,
              let path = selectedFramePath,
              let frame = frames.first(where: { $0.path == path })
        else { return }
        scheduleDebouncedPreview(for: frame)
    }

    func resetCrop() {
        updateEdit(refreshPreview: !isCropToolActive) { edit in
            edit.manualCropRect = nil
            edit.cropFromAuto = false
            edit.cropDetectKey = ""
            edit.autoCropEnabled = preferences.autoCropEnabled
            edit.autocropSquared = false
            if isCropToolActive, let size = previewPixelSize {
                edit.manualCropRect = NormalizedRect.centered(
                    ratioLabel: edit.autocropRatio,
                    imageAspect: size.width / max(size.height, 1)
                )
                edit.autoCropEnabled = false
            }
        }
    }

    func rotateClockwise() { applyRotation(direction: -1) }

    func rotateCounterClockwise() { applyRotation(direction: 1) }

    func toggleFlipHorizontal() { applyFlip(horizontal: true) }

    func toggleFlipVertical() { applyFlip(horizontal: false) }

    private func applyFlip(horizontal: Bool) {
        updateEdit(refreshPreview: false) { edit in
            if horizontal {
                edit.flipHorizontal.toggle()
            } else {
                edit.flipVertical.toggle()
            }
            if edit.fineRotation != 0 {
                edit.fineRotation = -edit.fineRotation
            }
            if let rect = edit.manualCropRect {
                edit.manualCropRect = rect.mirrored(horizontal: horizontal)
            }
        }
        syncCropPreviewBaselineGeometry(from: currentEdit)
        invalidateCropOverlayForGeometryPreview()
        refreshPreviewNow()
    }

    private func applyRotation(direction: Int) {
        updateEdit(refreshPreview: false) { edit in
            edit.rotation = (edit.rotation + direction + 4) % 4
            if let rect = edit.manualCropRect {
                edit.manualCropRect = rect.rotated(quarterTurnsCCW: direction)
            }
        }
        syncCropPreviewBaselineGeometry(from: currentEdit)
        invalidateCropOverlayForGeometryPreview()
        refreshPreviewNow()
    }

    /// Hide the crop overlay until the crop-preview render catches up with geometry edits.
    private func invalidateCropOverlayForGeometryPreview() {
        guard isCropToolActive else { return }
        isCropOverlayReady = false
    }

    private func initializeCropRectIfNeeded() {
        guard let path = selectedFramePath else { return }
        var edit = frameEdits[path] ?? defaultEditState()
        guard edit.manualCropRect == nil else { return }
        guard !edit.autoCropEnabled else { return }
        let aspect = previewPixelSize.map { $0.width / max($0.height, 1) } ?? 1.5
        edit.manualCropRect = NormalizedRect.centered(ratioLabel: edit.autocropRatio, imageAspect: aspect)
        edit.cropFromAuto = false
        edit.cropDetectKey = ""
        edit.autoCropEnabled = false
        frameEdits[path] = edit
        dirtyPaths.insert(path)
    }

    private func applyDetectedCropRect(
        _ rect: NormalizedRect,
        for path: String,
        imageAspect: Double,
        fromAuto: Bool = true,
        detectKey: String = "",
        replacingAutoCrop: Bool = false,
        squaredFineRotation: Double? = nil,
        squared: Bool = false
    ) {
        var edit = frameEdits[path] ?? defaultEditState()
        guard edit.manualCropRect == nil || (replacingAutoCrop && edit.cropFromAuto) else { return }
        if let squaredFineRotation {
            edit.fineRotation = squaredFineRotation
        }
        if squared {
            edit.autocropSquared = true
        }
        edit.manualCropRect = rect
        edit.autocropRatio = rect.closestFilmAspectRatioLabel(imageAspect: imageAspect)
        edit.cropFromAuto = fromAuto
        edit.cropDetectKey = detectKey
        edit.autoCropEnabled = false
        frameEdits[path] = edit
        dirtyPaths.insert(path)
        if var baseline = cropPreviewBaseline {
            baseline.manualCropRect = rect
            baseline.autocropRatio = edit.autocropRatio
            baseline.cropFromAuto = fromAuto
            baseline.cropDetectKey = detectKey
            baseline.autoCropEnabled = false
            baseline.fineRotation = edit.fineRotation
            baseline.autocropSquared = edit.autocropSquared
            cropPreviewBaseline = baseline
        }
    }

    private func applySuggestedCrop(from result: OpenResult, for path: String) {
        applySuggestedOrientation(from: result, for: path)
        guard let parts = result.suggestedCropRect, parts.count == 4 else { return }
        guard let edit = frameEdits[path] else { return }
        guard edit.manualCropRect == nil, edit.autoCropEnabled else { return }
        applyDetectedCropRect(
            NormalizedRect(x1: parts[0], y1: parts[1], x2: parts[2], y2: parts[3]),
            for: path,
            imageAspect: Self.orientedAspect(width: result.width, height: result.height, rotation: edit.rotation),
            fromAuto: true,
            detectKey: result.cropDetectKey ?? "",
            squaredFineRotation: Self.squaredFineRotationToFreeze(
                edit: edit,
                fineRotation: result.suggestedFineRotation,
                squared: result.autocropSquared == true
            ),
            squared: result.autocropSquared == true && Self.squaresOnArm(edit)
        )
        previewMemo.invalidate(path: path)
    }

    /// Auto-orient result from `open`. The suggested crop was found on the turned frame, so the turn
    /// lands first. A frame framed by hand while `open` ran keeps its own geometry.
    private func applySuggestedOrientation(from result: OpenResult, for path: String) {
        guard result.autoOrientChecked == true, var edit = frameEdits[path], edit.needsAutoOrientCheck else { return }
        edit.autoOrientChecked = true
        if let turns = result.suggestedRotation, turns != 0 {
            edit.rotation = turns
        }
        frameEdits[path] = edit
        dirtyPaths.insert(path)
        if var baseline = cropPreviewBaseline {
            baseline.rotation = edit.rotation
            baseline.autoOrientChecked = true
            cropPreviewBaseline = baseline
        }
        previewMemo.invalidate(path: path)
    }

    /// Store the rect a render detected (NegPy `_freeze_resolved_auto_crop`). Covers the first
    /// detect and a re-detect after a geometry edit on a frozen auto crop. A result rendered
    /// under other geometry than the current edit is dropped; the queued render re-detects.
    @discardableResult
    private func freezeResolvedAutoCropIfNeeded(
        from result: RenderResult,
        for path: String,
        renderedConfig: FrameEditState
    ) -> Bool {
        let edit = frameEdits[path] ?? defaultEditState()
        let armed = edit.manualCropRect == nil ? edit.autoCropEnabled : edit.cropFromAuto
        guard armed else { return false }
        guard Self.sameDetectionGeometry(edit, renderedConfig) else { return false }
        guard let parts = result.metrics?.autocropResolvedRect, parts.count == 4 else { return false }
        let rect = NormalizedRect(x1: parts[0], y1: parts[1], x2: parts[2], y2: parts[3])
        let key = result.metrics?.autocropResolvedKey ?? ""
        let squared = result.metrics?.autocropSquared == true
        // Square First was turned off, or the frame got its own angle, while this render ran.
        if squared, !Self.squaresOnArm(edit) { return false }
        if edit.manualCropRect == rect, edit.cropDetectKey == key, !squared { return false }
        let imageAspect = Double(result.width) / max(Double(result.height), 1)
        applyDetectedCropRect(
            rect,
            for: path,
            imageAspect: imageAspect,
            fromAuto: true,
            detectKey: key,
            replacingAutoCrop: true,
            squaredFineRotation: Self.squaredFineRotationToFreeze(
                edit: edit,
                fineRotation: result.metrics?.autocropResolvedFineRotation,
                squared: squared
            ),
            squared: squared
        )
        previewMemo.invalidate(path: path)
        return true
    }

    /// NegPy `squares_on_arm`: Square First on, not yet run for this arm, and no skew of the frame's own.
    nonisolated static func squaresOnArm(_ edit: FrameEditState) -> Bool {
        edit.autocropSquare && !edit.autocropSquared && edit.fineRotation == 0
    }

    nonisolated static func squaredFineRotationToFreeze(
        edit: FrameEditState,
        fineRotation: Double?,
        squared: Bool
    ) -> Double? {
        guard squared, squaresOnArm(edit) else { return nil }
        return fineRotation
    }

    nonisolated static func sameDetectionGeometry(_ lhs: FrameEditState, _ rhs: FrameEditState) -> Bool {
        lhs.rotation == rhs.rotation
            && lhs.flipHorizontal == rhs.flipHorizontal
            && lhs.flipVertical == rhs.flipVertical
            && lhs.fineRotation == rhs.fineRotation
    }

    /// Width over height of the source after quarter turns; normalized crop rects live in that space.
    nonisolated static func orientedAspect(width: Int, height: Int, rotation: Int) -> Double {
        let w = Double(max(width, 1))
        let h = Double(max(height, 1))
        return rotation % 2 == 0 ? w / h : h / w
    }

    private func finishCropPreviewOverlay(for path: String, result: RenderResult) {
        if pendingAutoCropSeed {
            pendingAutoCropSeed = false
            let imageAspect = Double(result.width) / max(Double(result.height), 1)
            if let parts = result.metrics?.detectedCropRect, parts.count == 4 {
                applyDetectedCropRect(
                    NormalizedRect(x1: parts[0], y1: parts[1], x2: parts[2], y2: parts[3]),
                    for: path,
                    imageAspect: imageAspect
                )
            } else {
                initializeCropRectIfNeeded()
            }
        }
        isCropOverlayReady = true
    }

    private func defaultEditState() -> FrameEditState {
        var edit = FrameEditState()
        edit.autoCropEnabled = preferences.autoCropEnabled
        edit.autocropSquare = preferences.autoStraightenEnabled
        edit.autoOrient = preferences.autoOrientEnabled
        applyOpticalDustPreferences(to: &edit)
        return edit
    }

    private func applyOpticalDustPreferences(to edit: inout FrameEditState) {
        edit.dustRemove = preferences.opticalDustRemovalEnabled
        edit.dustThreshold = preferences.opticalDustThreshold
        edit.dustSize = preferences.opticalDustSize
    }

    private func applyOpticalDustPreferenceToLoadedEdits() {
        let enabled = preferences.opticalDustRemovalEnabled
        let threshold = preferences.opticalDustThreshold
        let size = preferences.opticalDustSize
        var changed = false
        for path in frameEdits.keys {
            guard var edit = frameEdits[path] else { continue }
            if edit.dustRemove != enabled || edit.dustThreshold != threshold || edit.dustSize != size {
                edit.dustRemove = enabled
                edit.dustThreshold = threshold
                edit.dustSize = size
                frameEdits[path] = edit
                changed = true
            }
        }
        guard changed else { return }
        thumbnailGeneration += 1
        let generation = thumbnailGeneration
        Task {
            for frame in frames {
                await refreshThumbnail(for: frame.path, generation: generation)
            }
        }
    }

    private func applyAutoCropPreferenceToLoadedEdits() {
        let enabled = preferences.autoCropEnabled
        let straighten = preferences.autoStraightenEnabled
        var changed = false
        for path in frameEdits.keys {
            guard frameEdits[path]?.manualCropRect == nil else { continue }
            if frameEdits[path]?.autoCropEnabled != enabled {
                frameEdits[path]?.autoCropEnabled = enabled
                changed = true
            }
            if frameEdits[path]?.autocropSquared == false, frameEdits[path]?.autocropSquare != straighten {
                frameEdits[path]?.autocropSquare = straighten
                changed = true
            }
            if frameEdits[path]?.autoOrientChecked == false,
               frameEdits[path]?.autoOrient != preferences.autoOrientEnabled
            {
                frameEdits[path]?.autoOrient = preferences.autoOrientEnabled
                changed = true
            }
        }
        guard changed else { return }
        thumbnailGeneration += 1
        let generation = thumbnailGeneration
        Task {
            for frame in frames {
                await refreshThumbnail(for: frame.path, generation: generation)
            }
        }
    }

    /// Map UI edit state to NegPy pipeline config (auto crop, crop-tool preview metering).
    private func pipelineConfig(for config: FrameEditState) -> FrameEditState {
        var out = effectivePreviewConfig(config)
        if out.manualCropRect != nil, !out.cropFromAuto {
            out.autoCropEnabled = false
            return out
        }
        if out.manualCropRect != nil {
            return out
        }
        if out.autoCropEnabled {
            out.autocropRatio = "Free"
        }
        return out
    }

    private func effectivePreviewConfig(_ config: FrameEditState) -> FrameEditState {
        guard isCropToolActive, let baseline = cropPreviewBaseline else { return config }
        if config.autoDensityUsesCrop {
            return config
        }
        var preview = baseline
        preview.rotation = config.rotation
        preview.fineRotation = config.fineRotation
        preview.flipHorizontal = config.flipHorizontal
        preview.flipVertical = config.flipVertical
        preview.manualCropRect = config.manualCropRect
        preview.analysisBuffer = config.analysisBuffer
        preview.autoDensityUsesCrop = config.autoDensityUsesCrop
        return preview
    }

    private func syncCropPreviewBaselineGeometry(from config: FrameEditState) {
        guard isCropToolActive, var baseline = cropPreviewBaseline else { return }
        baseline.rotation = config.rotation
        baseline.fineRotation = config.fineRotation
        baseline.flipHorizontal = config.flipHorizontal
        baseline.flipVertical = config.flipVertical
        baseline.manualCropRect = config.manualCropRect
        cropPreviewBaseline = baseline
    }

    private func refreshPreviewNow() {
        guard let path = selectedFramePath,
              let frame = frames.first(where: { $0.path == path })
        else { return }
        previewDebounce.cancel()
        previewGeneration += 1
        let generation = previewGeneration
        Task {
            await renderPreview(at: frame.url, generation: generation)
        }
    }

    private func updateEdit(refreshPreview: Bool = true, _ transform: (inout FrameEditState) -> Void) {
        guard let path = selectedFramePath,
              let frame = frames.first(where: { $0.path == path })
        else { return }
        previewMemo.invalidate(path: path)
        var edit = frameEdits[path] ?? defaultEditState()
        transform(&edit)
        frameEdits[path] = edit
        dirtyPaths.insert(path)
        scheduleDebouncedSave(for: path)
        if refreshPreview {
            scheduleDebouncedPreview(for: frame)
        }
    }

    private func scheduleDebouncedSave(for path: String) {
        saveDebounce.schedule { [weak self] in
            guard let self else { return }
            await self.persistEdit(for: path)
        }
    }

    func flushPendingSaves() async {
        saveDebounce.cancel()
        let paths = dirtyPaths
        for path in paths {
            await persistEdit(for: path)
        }
    }

    private func persistPendingEditsForSettledPreview(path: String, frozeAutoCrop: Bool = false) async {
        let needsInitialSidecar = !SidecarLocator.exists(forScanPath: path)
        guard dirtyPaths.contains(path) || needsInitialSidecar || frozeAutoCrop else { return }
        if needsInitialSidecar || frozeAutoCrop {
            dirtyPaths.insert(path)
        }
        saveDebounce.cancel()
        await persistEdit(for: path)
    }

    /// First settle writes disk cache before auto-crop freeze; re-render once so the
    /// on-disk preview key matches the frozen sidecar.
    private func refreshDiskPreviewCache(
        path: String,
        generation: Int,
        effectiveConfig: FrameEditState,
        settings: PreviewRenderSettings
    ) async {
        guard generation == previewGeneration else { return }
        let config = pipelineConfig(for: frameEdits[path] ?? effectiveConfig)
        _ = try? await engineRender(
            path: path,
            longEdgePx: settings.longEdgePx,
            preferGPU: settings.preferGPU,
            config: config,
            cropPreviewFull: false,
            draftPreview: false
        )
    }

    private func persistEdit(for path: String) async {
        guard dirtyPaths.contains(path), let edit = frameEdits[path] else { return }
        guard let frame = frames.first(where: { $0.path == path }) else { return }

        let gotAccess = beginFileAccess(for: frame.url)
        defer {
            if gotAccess {
                endFileAccess(for: frame.url)
            }
        }

        do {
            _ = try await backend.saveConfig(path: path, config: pipelineConfig(for: edit))
            dirtyPaths.remove(path)
            pathsWithSidecar.insert(path)
            previewMemo.invalidate(path: path)
        } catch {
            previewError = "Could not save edits: \(error.localizedDescription)"
        }
    }

    private func scheduleDebouncedPreview(for frame: ScanFrame) {
        previewDebounce.schedule { [weak self] in
            guard let self else { return }
            self.previewGeneration += 1
            let generation = self.previewGeneration
            await self.renderPreview(
                at: frame.url,
                generation: generation
            )
        }
    }

    func start() async {
        if ProcessInfoPreview.isRunningForPreviews {
            state = .previewUnavailable
            return
        }
        guard case .idle = state else { return }
        state = .starting
        do {
            try await backend.start()
            let info = try await backend.info()
            state = .ready(info)
            if preferences.autoOrientEnabled {
                // Vision loads its face model on first use; do that before the first frame opens.
                Task.detached(priority: .utility) { AutoOrient.prewarm() }
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func restart() async {
        await restartEnginePreservingWorkspace(clearWorkspace: true)
    }

    func restartEnginePreservingWorkspace(clearWorkspace: Bool = false) async {
        isRestartingEngine = true
        previewGeneration += 1
        thumbnailGeneration += 1
        defer { isRestartingEngine = false }

        await flushPendingSaves()

        let savedFrames = frames
        let savedSelected = selectedFrameID
        let savedSelectedIDs = selectedFrameIDs
        let savedSelectionAnchor = selectionAnchorID
        let savedEdits = frameEdits
        let savedFolder = scopedFolderURL
        let savedFiles = scopedFileURLs

        previewDebounce.cancel()
        thumbnailDebounce.cancel()
        saveDebounce.cancel()

        await backend.stop()
        backend = SelectedEngineBackend()
        state = .idle
        previewImage = nil
        previewError = nil
        currentPath = nil
        isRenderingPreview = false
        isPreviewSettled = false
        isPreviewDraft = false
        previewMemo.clear()
        compareMemo.clear()

        if clearWorkspace {
            clearFilmStrip()
            stopFolderAccess()
            stopFileAccess()
        } else {
            frames = savedFrames
            selectedFrameID = savedSelected
            selectedFrameIDs = savedSelectedIDs
            selectionAnchorID = savedSelectionAnchor
            frameEdits = savedEdits
            scopedFolderURL = savedFolder
            scopedFileURLs = savedFiles
        }

        await start()

        guard !clearWorkspace,
              let id = selectedFrameID,
              let frame = frames.first(where: { $0.id == id })
        else { return }

        // Overlay clears when this function returns. Do not wait for a 45 MP
        // preview or the film-strip — that looked like the switch never finished.
        let generation = previewGeneration
        Task { @MainActor [weak self] in
            guard let self else { return }
            let settings = PreviewRenderSettings(preferences: self.preferences)
            let frameConfig = self.pipelineConfig(for: self.frameEdits[frame.path] ?? self.defaultEditState())
            let diskCacheReady = await self.backend.hasSettledPreviewDiskCache(
                path: frame.path,
                config: frameConfig,
                previewLongEdgePx: settings.longEdgePx
            )
            await self.renderPreview(at: frame.url, generation: generation, progressive: !diskCacheReady)
            await self.loadMissingThumbnails()
        }
    }

    /// Re-render after preview quality or GPU preference changes (no engine restart).
    func refreshAfterPreferenceChange() async {
        guard engineReady, let path = selectedFramePath,
              let frame = frames.first(where: { $0.path == path })
        else { return }

        previewDebounce.cancel()
        thumbnailDebounce.cancel()
        previewGeneration += 1
        let previewGen = previewGeneration
        stripGeneration += 1
        previewMemo.clear()
        compareMemo.clear()

        for index in frames.indices {
            updateFrame(at: index) {
                $0.thumbnail = nil
                $0.hasProcessedThumbnail = false
            }
        }

        await renderPreview(at: frame.url, generation: previewGen)
        thumbnailReloadPasses = 0
        await loadMissingThumbnails()
    }

    func stop() async {
        await flushPendingSaves()
        await backend.stop()
        clearFilmStrip()
        state = .idle
        previewImage = nil
        previewError = nil
        currentPath = nil
        isPreviewSettled = false
        isPreviewDraft = false
    }

    func noteImportError(_ message: String) {
        previewError = message
    }

    func sourcePixelSize(for path: String) -> CGSize? {
        sourcePixelSizes[path]
    }

    func exportLongEdgePx(for path: String, settings: ExportSettings) -> Int? {
        guard let source = sourcePixelSizes[path] else { return nil }
        let edit = frameEdits[path] ?? defaultEditState()
        return ExportDimensionEstimate.exportLongEdgePx(
            sourceSize: source,
            edit: edit,
            settings: settings
        )
    }

    func ensureSourceSizes(for frames: [ScanFrame]) async {
        guard engineReady else { return }
        for frame in frames where sourcePixelSizes[frame.path] == nil {
            let gotAccess = beginFileAccess(for: frame.url)
            defer {
                if gotAccess {
                    endFileAccess(for: frame.url)
                }
            }
            guard let result = try? await backend.open(
                path: frame.path,
                includeSplash: false,
                config: nil
            ) else { continue }
            recordSourceSize(path: frame.path, width: result.width, height: result.height)
        }
    }

    private func recordSourceSize(path: String, width: Int, height: Int) {
        guard width > 0, height > 0 else { return }
        var sizes = sourcePixelSizes
        sizes[path] = CGSize(width: width, height: height)
        sourcePixelSizes = sizes
    }

    func importFolder(at url: URL) async {
        guard engineReady else { return }
        stopFolderAccess()
        if url.startAccessingSecurityScopedResource() {
            scopedFolderURL = url
        }
        stripGeneration += 1
        previewError = nil
        sourcePixelSizes = [:]
        do {
            let discovered = try await backend.discover(paths: [url.path])
            frames = discovered.assets.map { asset in
                ScanFrame(
                    id: UUID(),
                    url: URL(fileURLWithPath: asset.path),
                    path: asset.path,
                    name: asset.name
                )
            }
            if let first = frames.first {
                await selectFrame(first.id)
            } else {
                previewError = "No supported scans found in this folder."
            }
        } catch {
            previewError = error.localizedDescription
        }
    }

    func importFile(at url: URL) async {
        guard engineReady else { return }
        stripGeneration += 1
        let frame = ScanFrame(
            id: UUID(),
            url: url,
            path: url.path,
            name: url.lastPathComponent
        )
        frames = [frame]
        sourcePixelSizes = [:]
        await selectFrame(frame.id)
    }

    func importFileFromPicker(_ url: URL) async {
        if url.startAccessingSecurityScopedResource() {
            scopedFileURLs[url.path] = url
        }
        await importFile(at: url)
    }

    func importDroppedURLs(_ urls: [URL]) async {
        guard engineReady else { return }
        previewError = nil

        switch ImportDropResolver.action(for: urls) {
        case let .folder(url):
            await importFolder(at: url)
        case let .singleFile(url):
            await importFileFromPicker(url)
        case let .multipleFiles(urls):
            await importDroppedFiles(urls)
        case let .unsupported(message):
            previewError = message
        }
    }

    private func importDroppedFiles(_ urls: [URL]) async {
        stopFolderAccess()
        stopFileAccess()
        for url in urls {
            if url.startAccessingSecurityScopedResource() {
                scopedFileURLs[url.path] = url
            }
        }
        if let first = urls.first {
            RecentPathsStore.remember(first.deletingLastPathComponent(), for: .openFileDirectory)
        }
        stripGeneration += 1
        previewError = nil
        sourcePixelSizes = [:]
        do {
            let discovered = try await backend.discover(paths: urls.map(\.path))
            frames = discovered.assets.map { asset in
                ScanFrame(
                    id: UUID(),
                    url: URL(fileURLWithPath: asset.path),
                    path: asset.path,
                    name: asset.name
                )
            }
            if let first = frames.first {
                await selectFrame(first.id)
            } else {
                previewError = "No supported scans in the dropped files."
            }
        } catch {
            previewError = error.localizedDescription
        }
    }

    func selectFrame(_ id: UUID, modifiers: FilmStripSelectionModifiers = .plain) async {
        guard !isExporting else { return }
        guard frames.contains(where: { $0.id == id }) else { return }

        if modifiers == .plain, id == selectedFrameID, selectedFrameIDs == [id] {
            return
        }

        let previousPath = selectedFramePath
        let primaryChanged = applyFilmStripSelection(id: id, modifiers: modifiers)
        guard let primaryID = selectedFrameID else {
            if primaryChanged {
                clearPreviewForEmptySelection()
            }
            return
        }
        guard primaryChanged else { return }

        await activatePrimaryFrame(
            primaryID,
            previousPath: previousPath,
            selectStart: CFAbsoluteTimeGetCurrent()
        )
    }

    /// Film strip selection as a whole set (native `List` selection: click, ⌘/⇧-click, arrow keys).
    /// The current primary frame stays primary while it is still selected; otherwise the first
    /// newly added frame (strip order) becomes primary. An empty set is ignored.
    func selectFrames(_ ids: Set<UUID>) async {
        guard !isExporting else { return }
        let valid = ids.filter { id in frames.contains(where: { $0.id == id }) }
        guard !valid.isEmpty else { return }
        if valid.count == 1, let id = valid.first {
            await selectFrame(id)
            return
        }

        let previousIDs = selectedFrameIDs.isEmpty ? Set(selectedFrameID.map { [$0] } ?? []) : selectedFrameIDs
        let previousPath = selectedFramePath
        let newPrimary: UUID?
        if let current = selectedFrameID, valid.contains(current) {
            newPrimary = current
        } else {
            let added = valid.subtracting(previousIDs)
            let pool = added.isEmpty ? valid : added
            newPrimary = frames.first(where: { pool.contains($0.id) })?.id
        }
        selectedFrameIDs = valid
        guard let primaryID = newPrimary, primaryID != selectedFrameID else { return }
        selectionAnchorID = primaryID
        selectedFrameID = primaryID
        await activatePrimaryFrame(
            primaryID,
            previousPath: previousPath,
            selectStart: CFAbsoluteTimeGetCurrent()
        )
    }

    private func applyFilmStripSelection(id: UUID, modifiers: FilmStripSelectionModifiers) -> Bool {
        if modifiers.shift {
            let anchor = selectionAnchorID ?? selectedFrameID ?? id
            let rangeIDs = frameIDsInRange(from: anchor, to: id)
            selectedFrameIDs = rangeIDs
            let primaryID = frames.first(where: { rangeIDs.contains($0.id) })?.id
            let changed = primaryID != selectedFrameID
            selectedFrameID = primaryID
            return changed
        }

        if modifiers.command {
            if selectedFrameIDs.contains(id) {
                selectedFrameIDs.remove(id)
                if selectedFrameID == id {
                    selectedFrameID = promotePrimarySelection(excluding: id)
                    return true
                }
                return false
            }
            if selectedFrameIDs.isEmpty, let primary = selectedFrameID {
                selectedFrameIDs = [primary]
            }
            selectedFrameIDs.insert(id)
            return false
        }

        selectionAnchorID = id
        selectedFrameIDs = [id]
        let changed = selectedFrameID != id
        selectedFrameID = id
        return changed
    }

    private func frameIDsInRange(from anchorID: UUID, to endID: UUID) -> Set<UUID> {
        guard let startIndex = frames.firstIndex(where: { $0.id == anchorID }),
              let endIndex = frames.firstIndex(where: { $0.id == endID })
        else {
            return [endID]
        }
        let lower = min(startIndex, endIndex)
        let upper = max(startIndex, endIndex)
        return Set(frames[lower ... upper].map(\.id))
    }

    private func promotePrimarySelection(excluding excludedID: UUID) -> UUID? {
        let remaining = selectedFrameIDs
        guard !remaining.isEmpty else { return nil }
        let indices = frames.enumerated()
            .filter { remaining.contains($0.element.id) }
            .map(\.offset)
            .sorted()
        guard !indices.isEmpty else { return nil }
        if let excludedIndex = frames.firstIndex(where: { $0.id == excludedID }) {
            let nearest = indices.min { lhs, rhs in
                abs(lhs - excludedIndex) < abs(rhs - excludedIndex)
            }!
            return frames[nearest].id
        }
        return frames[indices[0]].id
    }

    private func clearPreviewForEmptySelection() {
        endCompare()
        isCropToolActive = false
        isCropOverlayReady = false
        isScratchToolActive = false
        scratchInProgressPoints = []
        cropPreviewBaseline = nil
        pendingThumbnailRefreshAfterCropClose = false
        pendingAutoCropSeed = false
        previewImage = nil
        previewPixelSize = nil
        currentPath = nil
        previewError = nil
        isRenderingPreview = false
        isPreviewSettled = false
        isPreviewDraft = false
    }

    private func activatePrimaryFrame(
        _ id: UUID,
        previousPath: String?,
        selectStart: CFAbsoluteTime
    ) async {
        clearFineRotationInteraction()
        endCompare()
        isCropToolActive = false
        isCropOverlayReady = false
        isScratchToolActive = false
        scratchInProgressPoints = []
        cropPreviewBaseline = nil
        pendingThumbnailRefreshAfterCropClose = false
        pendingAutoCropSeed = false
        thumbnailGeneration += 1
        prefetchGeneration += 1
        let neighborPrefetchGeneration = prefetchGeneration
        guard let frame = frames.first(where: { $0.id == id }) else { return }
        await backend.cancelQueuedStripJobs()
        if let previousPath, previousPath != frame.path {
            saveDebounce.cancel()
            await persistEdit(for: previousPath)
            Task { await refreshThumbnail(for: previousPath) }
        }
        async let editReady: Void = ensureEditLoaded(for: frame.path, scheduleAutodetect: false)
        await editReady
        await autodetectProcessModeIfNeeded(for: frame.path)
        previewDebounce.cancel()

        let path = frame.path
        let memoFingerprint = previewMemoFingerprint(for: path, cropPreviewFull: false)
        if let memo = previewMemo.get(path: path, fingerprint: memoFingerprint) {
            applyPreviewMemo(memo, path: path)
            prefetchNeighbors(around: id, generation: neighborPrefetchGeneration)
            scheduleLoadMissingThumbnails()
            if PerformanceLogger.isEnabled {
                let ms = (CFAbsoluteTimeGetCurrent() - selectStart) * 1000
                PerformanceLogger.event("frame_switch_total", milliseconds: ms)
                PerformanceLogger.event("frame_switch_memo_hit", milliseconds: ms)
            }
            return
        }

        isPreviewSettled = false
        isPreviewDraft = false
        let settings = PreviewRenderSettings(preferences: preferences)
        let frameConfig = pipelineConfig(for: frameEdits[path] ?? defaultEditState())
        let diskCacheReady = await backend.hasSettledPreviewDiskCache(
            path: path,
            config: frameConfig,
            previewLongEdgePx: settings.longEdgePx
        )
        if !diskCacheReady {
            applyThumbnailInterimPreview(for: frame)
        } else {
            previewImage = nil
            previewPixelSize = nil
            currentPath = path
            previewError = nil
        }
        // A pending orientation check must run in `open`, before the first render.
        let orientPending = frameEdits[path]?.needsAutoOrientCheck == true
        await warmOpenAsset(for: frame, skipSplash: diskCacheReady && !orientPending)
        scheduleLoadMissingThumbnails()
        prefetchRasterNeighbors(around: id, generation: neighborPrefetchGeneration)

        previewGeneration += 1
        let generation = previewGeneration
        await renderPreview(at: frame.url, generation: generation, progressive: !diskCacheReady)
        prefetchRawNeighbors(around: id, generation: neighborPrefetchGeneration)
        if PerformanceLogger.isEnabled {
            let ms = (CFAbsoluteTimeGetCurrent() - selectStart) * 1000
            PerformanceLogger.event("frame_switch_total", milliseconds: ms)
        }
    }

    private func ensureEditLoaded(for path: String, scheduleAutodetect: Bool = true) async {
        if frameEdits[path] != nil { return }
        let edit = await loadConfigOnly(for: path)
        frameEdits[path] = edit
        if scheduleAutodetect {
            scheduleAutodetectIfNeeded(for: path)
        }
    }

    /// Apply process-mode autodetect before the first preview render so we do not queue a
    /// superseding B&W render that strip thumbnails can cancel on the engine worker.
    private func autodetectProcessModeIfNeeded(for path: String) async {
        guard preferences.autodetectProcessMode else { return }
        guard !pathsWithSidecar.contains(path) else { return }
        guard let detected = await detectProcessMode(path: path, force: false) else { return }
        guard var edit = frameEdits[path], edit.processMode != detected else { return }
        previewMemo.invalidate(path: path)
        edit.processMode = detected
        frameEdits[path] = edit
    }

    private func loadConfigOnly(for path: String) async -> FrameEditState {
        do {
            let loaded = try await backend.loadConfig(path: path)
            let flat = loaded.config.mapValues(\.anyValue)
            var edit = FrameEditState.fromFlatConfig(flat)
            if flat["crop_from_auto"] == nil, flat["auto_crop_enabled"] == nil {
                edit.autoCropEnabled = preferences.autoCropEnabled
            }
            if !loaded.hasSidecar || flat["autocrop_square"] == nil {
                edit.autocropSquare = preferences.autoStraightenEnabled
            }
            if !loaded.hasSidecar || flat["negswift_auto_orient"] == nil {
                edit.autoOrient = preferences.autoOrientEnabled
            }
            if flat["dust_remove"] == nil {
                applyOpticalDustPreferences(to: &edit)
            }
            if edit.manualCropRect != nil {
                edit.autoCropEnabled = false
            }
            if loaded.hasSidecar {
                pathsWithSidecar.insert(path)
            }
            return edit
        } catch {
            return defaultEditState()
        }
    }

    private func scheduleAutodetectIfNeeded(for path: String) {
        guard preferences.autodetectProcessMode else { return }
        guard !pathsWithSidecar.contains(path) else { return }
        Task {
            guard let detected = await detectProcessMode(path: path, force: false) else { return }
            guard var edit = frameEdits[path], edit.processMode != detected else { return }
            previewMemo.invalidate(path: path)
            edit.processMode = detected
            frameEdits[path] = edit
            if path == selectedFramePath {
                refreshPreviewNow()
            } else {
                await refreshThumbnail(for: path)
            }
        }
    }

    private func detectProcessMode(path: String, force: Bool, reportError: Bool = false) async -> ProcessMode? {
        guard preferences.autodetectProcessMode || force else { return nil }
        guard engineReady,
              let frame = frames.first(where: { $0.path == path })
        else { return nil }

        let gotAccess = beginFileAccess(for: frame.url)
        defer {
            if gotAccess {
                endFileAccess(for: frame.url)
            }
        }

        do {
            let result = try await backend.detectProcessMode(path: path, force: force)
            guard !result.skipped, let mode = result.processMode else { return nil }
            return ProcessMode.fromFlatValue(mode)
        } catch {
            if reportError {
                previewError = "Could not detect process mode: \(error.localizedDescription)"
            }
            return nil
        }
    }

    private func engineRender(
        path: String,
        longEdgePx: Int?,
        preferGPU: Bool,
        config: FrameEditState?,
        cropPreviewFull: Bool,
        stripThumbnail: Bool = false,
        draftPreview: Bool = false,
        previewFormat: PreviewTransportFormat = .jpeg,
        jpegQuality: Int = PreviewRenderSettings.previewJPEGQuality,
        previewLongEdgePx: Int? = nil,
        meteringAnchorFineRotation: Float? = nil
    ) async throws -> RenderResult {
        #if DEBUG
        if let renderTestHandler {
            let record = EngineRenderCallRecord(
                path: path,
                longEdgePx: longEdgePx,
                preferGPU: preferGPU,
                config: config ?? FrameEditState(),
                cropPreviewFull: cropPreviewFull,
                stripThumbnail: stripThumbnail,
                draftPreview: draftPreview,
                meteringAnchorFineRotation: meteringAnchorFineRotation
            )
            renderTestRecords.append(record)
            return try await renderTestHandler(record)
        }
        #endif
        return try await backend.render(
            path: path,
            longEdgePx: longEdgePx,
            preferGPU: preferGPU,
            config: config,
            cropPreviewFull: cropPreviewFull,
            stripThumbnail: stripThumbnail,
            draftPreview: draftPreview,
            previewFormat: previewFormat,
            jpegQuality: jpegQuality,
            previewLongEdgePx: previewLongEdgePx,
            meteringAnchorFineRotation: meteringAnchorFineRotation
        )
    }

    private func renderPreview(
        at url: URL,
        generation: Int,
        config: FrameEditState? = nil,
        progressive: Bool = false
    ) async {
        guard engineReady else { return }

        let gotAccess = beginFileAccess(for: url)
        defer {
            if gotAccess {
                endFileAccess(for: url)
            }
        }

        isRenderingPreview = true
        defer {
            isRenderingPreview = false
        }
        previewError = nil

        let path = url.path
        let baseConfig = frameEdits[path] ?? config ?? defaultEditState()
        let effectiveConfig = pipelineConfig(for: baseConfig)
        let refreshThumbnailAfterClose = pendingThumbnailRefreshAfterCropClose && path == selectedFramePath
        let settings = PreviewRenderSettings(preferences: preferences)
        let useProgressive = usesProgressiveFirstPaint
            && progressive
            && !isCropToolActive
            && settings.longEdgePx > PreviewPass.draftLongEdge

        if useProgressive {
            _ = await performCanvasRender(
                path: path,
                generation: generation,
                effectiveConfig: effectiveConfig,
                settings: settings,
                longEdgePx: PreviewPass.draftLongEdge,
                draftPreview: true,
                settle: false,
                refreshThumbnailAfterClose: false,
                perfLabel: "native_first_paint"
            )
            guard generation == previewGeneration else { return }
        }

        let settleLabel = useProgressive ? "native_full_preview" : "render_ipc"
        _ = await performCanvasRender(
            path: path,
            generation: generation,
            effectiveConfig: effectiveConfig,
            settings: settings,
            longEdgePx: settings.longEdgePx,
            draftPreview: false,
            settle: true,
            refreshThumbnailAfterClose: refreshThumbnailAfterClose,
            perfLabel: settleLabel
        )
    }

    @discardableResult
    private func performCanvasRender(
        path: String,
        generation: Int,
        effectiveConfig: FrameEditState,
        settings: PreviewRenderSettings,
        longEdgePx: Int,
        draftPreview: Bool,
        settle: Bool,
        refreshThumbnailAfterClose: Bool,
        perfLabel: String
    ) async -> Bool {
        do {
            let result = try await PerformanceLogger.measure(perfLabel) {
                try await engineRender(
                    path: path,
                    longEdgePx: longEdgePx,
                    preferGPU: settings.preferGPU,
                    config: effectiveConfig,
                    cropPreviewFull: isCropToolActive,
                    draftPreview: draftPreview,
                    meteringAnchorFineRotation: meteringAnchorForPreview
                )
            }
            guard generation == previewGeneration else { return false }
            let image: NSImage?
            if let native = result.nativePreview {
                image = Self.nsImage(from: native)
            } else if let base64 = result.imageBase64 {
                image = await decodePreviewImage(base64: base64, format: result.previewFormat)
            } else {
                image = nil
            }
            guard let image else {
                if settle {
                    previewError = "Engine returned no preview image."
                    await finishCropCloseThumbnailRefresh(
                        for: path,
                        generation: generation,
                        refreshAfterClose: refreshThumbnailAfterClose
                    )
                }
                return false
            }
            previewImage = image
            previewPixelSize = CGSize(width: result.width, height: result.height)
            currentPath = path
            isPreviewDraft = !settle
            isPreviewSettled = settle
            if settle, isCropToolActive {
                storePreviewMemo(
                    path: path,
                    image: image,
                    pixelSize: CGSize(width: result.width, height: result.height),
                    cropPreviewFull: true
                )
                finishCropPreviewOverlay(for: path, result: result)
            }
            let applySettleSideEffects = settle && !isFineRotationInteracting && !isCropToolActive
            if applySettleSideEffects {
                let frozeAutoCrop = freezeResolvedAutoCropIfNeeded(
                    from: result,
                    for: path,
                    renderedConfig: effectiveConfig
                )
                await persistPendingEditsForSettledPreview(path: path, frozeAutoCrop: frozeAutoCrop)
                if frozeAutoCrop {
                    await refreshDiskPreviewCache(
                        path: path,
                        generation: generation,
                        effectiveConfig: effectiveConfig,
                        settings: settings
                    )
                }
                storePreviewMemo(
                    path: path,
                    image: image,
                    pixelSize: CGSize(width: result.width, height: result.height),
                    cropPreviewFull: false
                )
                applyPreviewToSelectedThumbnail()
            }
            if settle {
                await finishCropCloseThumbnailRefresh(
                    for: path,
                    generation: generation,
                    refreshAfterClose: refreshThumbnailAfterClose
                )
            }
            return true
        } catch is CancellationError {
            return false
        } catch {
            if settle {
                guard generation == previewGeneration else { return false }
                previewError = error.localizedDescription
                await finishCropCloseThumbnailRefresh(
                    for: path,
                    generation: generation,
                    refreshAfterClose: refreshThumbnailAfterClose
                )
            }
            return false
        }
    }

    private func finishCropCloseThumbnailRefresh(
        for path: String,
        generation: Int,
        refreshAfterClose: Bool
    ) async {
        guard generation == previewGeneration else { return }
        if refreshAfterClose {
            pendingThumbnailRefreshAfterCropClose = false
            if !applyPreviewToSelectedThumbnail(for: path) {
                await refreshThumbnail(for: path)
            }
        } else {
            scheduleDebouncedThumbnailRefresh(for: path)
        }
    }

    private func scheduleDebouncedThumbnailRefresh(for path: String) {
        if isCropToolActive, path == selectedFramePath { return }
        if applyPreviewToSelectedThumbnail(for: path) { return }
        thumbnailGeneration += 1
        let generation = thumbnailGeneration
        thumbnailDebounce.schedule { [weak self] in
            guard let self else { return }
            guard generation == self.thumbnailGeneration else { return }
            await self.refreshThumbnail(for: path, generation: generation)
        }
    }

    private func refreshThumbnail(for path: String, generation: Int? = nil) async {
        guard engineReady,
              let index = frames.firstIndex(where: { $0.path == path })
        else { return }
        if let generation, generation != thumbnailGeneration { return }
        if defersThumbnailLoadToPreview(for: path) { return }
        if applyPreviewToSelectedThumbnail(for: path) { return }
        if applyMemoToThumbnail(for: path) { return }
        // Cheap strip thumbs are a first-fill placeholder. Do not replace a processed cell.
        if frames[index].thumbnail != nil && frames[index].hasProcessedThumbnail { return }

        let frame = frames[index]
        let gotAccess = beginFileAccess(for: frame.url)
        defer {
            if gotAccess {
                endFileAccess(for: frame.url)
            }
        }

        let config = pipelineConfig(for: frameEdits[path] ?? defaultEditState())
        let stripGen = stripGeneration
        let showSpinner = frame.thumbnail == nil
        updateFrame(at: index) { $0.isLoadingThumbnail = showSpinner }
        defer { updateFrame(at: index) { $0.isLoadingThumbnail = false } }

        do {
            let preferGPU = PreviewRenderSettings(preferences: preferences).preferGPU
            let previewEdge = PreviewRenderSettings(preferences: preferences).longEdgePx
            let result = try await engineRender(
                path: path,
                longEdgePx: FilmStripLayout.thumbnailLongEdge,
                preferGPU: preferGPU,
                config: config,
                cropPreviewFull: false,
                stripThumbnail: true,
                previewLongEdgePx: previewEdge
            )
            if let generation, generation != thumbnailGeneration { return }
            guard stripGen == stripGeneration else { return }
            guard let frameIndex = frames.firstIndex(where: { $0.path == path }) else { return }
            if let image = Self.nsImage(from: result) {
                setThumbnail(at: frameIndex, image: image, processed: result.reusedDiskCache)
            }
        } catch is CancellationError {
            return
        } catch {
            // Thumbnail failure is non-fatal; full preview may still work.
        }
    }

    private func updateFrame(at index: Int, _ transform: (inout ScanFrame) -> Void) {
        guard frames.indices.contains(index) else { return }
        var frame = frames[index]
        transform(&frame)
        frames[index] = frame
    }

    private func scheduleLoadMissingThumbnails() {
        Task { await loadMissingThumbnails() }
    }

    private func loadMissingThumbnails() async {
        resetStuckThumbnailSpinners()
        guard frames.contains(where: { $0.thumbnail == nil }) else {
            thumbnailReloadPending = false
            thumbnailReloadPasses = 0
            return
        }
        if isThumbnailLoadRunning {
            thumbnailReloadPending = true
            return
        }
        isThumbnailLoadRunning = true
        defer {
            isThumbnailLoadRunning = false
            if thumbnailReloadPending {
                thumbnailReloadPending = false
                scheduleLoadMissingThumbnails()
            }
        }
        let aborted = await loadThumbnails(generation: stripGeneration)
        guard frames.contains(where: { $0.thumbnail == nil }) else {
            thumbnailReloadPasses = 0
            return
        }
        if aborted {
            thumbnailReloadPending = true
            return
        }
        thumbnailReloadPasses += 1
        if thumbnailReloadPasses < Self.maxThumbnailReloadPasses {
            thumbnailReloadPending = true
        }
    }

    private func resetStuckThumbnailSpinners() {
        for index in frames.indices where frames[index].thumbnail == nil && frames[index].isLoadingThumbnail {
            updateFrame(at: index) { $0.isLoadingThumbnail = false }
        }
    }

    private func loadThumbnails(generation: Int) async -> Bool {
        // Preview completion schedules a debounced thumb for the selected frame;
        // cancel it so that job does not pre-empt the next strip thumbnail.
        thumbnailDebounce.cancel()
        thumbnailGeneration += 1
        let thumbGen = thumbnailGeneration
        let indices = thumbnailLoadOrder().filter { index in
            let path = frames[index].path
            return frames[index].thumbnail == nil
                && !applyPreviewToSelectedThumbnail(for: path)
                && !applyMemoToThumbnail(for: path)
                && !defersThumbnailLoadToPreview(for: path)
        }
        guard !indices.isEmpty else { return true }

        var aborted = false
        await withTaskGroup(of: Void.self) { group in
            var iterator = indices.makeIterator()
            for _ in 0 ..< min(Self.thumbnailLoadConcurrency, indices.count) {
                guard let index = iterator.next() else { break }
                group.addTask { @MainActor in
                    await self.loadThumbnailAt(
                        index: index,
                        generation: generation,
                        thumbGen: thumbGen
                    )
                }
            }
            while await group.next() != nil {
                guard generation == stripGeneration, thumbGen == thumbnailGeneration else {
                    group.cancelAll()
                    resetStuckThumbnailSpinners()
                    aborted = true
                    return
                }
                guard let index = iterator.next() else { continue }
                group.addTask { @MainActor in
                    await self.loadThumbnailAt(
                        index: index,
                        generation: generation,
                        thumbGen: thumbGen
                    )
                }
            }
        }
        if aborted {
            return false
        }
        guard generation == stripGeneration, thumbGen == thumbnailGeneration else {
            resetStuckThumbnailSpinners()
            return false
        }
        return true
    }

    /// Selected frame first, then outward — keeps near-selection thumbs ahead of distant ones.
    private func thumbnailLoadOrder() -> [Int] {
        guard let selectedID = selectedFrameID,
              let selectedIndex = frames.firstIndex(where: { $0.id == selectedID })
        else { return Array(frames.indices) }

        var order: [Int] = [selectedIndex]
        var offset = 1
        while order.count < frames.count {
            let before = selectedIndex - offset
            let after = selectedIndex + offset
            if before >= 0 { order.append(before) }
            if after < frames.count { order.append(after) }
            offset += 1
        }
        return order
    }

    private func loadThumbnailAt(index: Int, generation: Int, thumbGen: Int) async {
        guard generation == stripGeneration, thumbGen == thumbnailGeneration else { return }
        guard frames.indices.contains(index) else { return }
        guard frames[index].thumbnail == nil else { return }
        let path = frames[index].path
        if defersThumbnailLoadToPreview(for: path) { return }
        if applyPreviewToSelectedThumbnail(for: path) { return }
        if applyMemoToThumbnail(for: path) { return }

        updateFrame(at: index) { $0.isLoadingThumbnail = true }
        defer { updateFrame(at: index) { $0.isLoadingThumbnail = false } }

        let config = pipelineConfig(for: await thumbnailEditState(for: path))
        guard generation == stripGeneration, thumbGen == thumbnailGeneration else { return }

        let preferGPU = PreviewRenderSettings(preferences: preferences).preferGPU
        let previewEdge = PreviewRenderSettings(preferences: preferences).longEdgePx
        let frame = frames[index]
        let gotAccess = beginFileAccess(for: frame.url)
        defer {
            if gotAccess {
                endFileAccess(for: frame.url)
            }
        }

        do {
            let result = try await engineRender(
                path: path,
                longEdgePx: FilmStripLayout.thumbnailLongEdge,
                preferGPU: preferGPU,
                config: config,
                cropPreviewFull: false,
                stripThumbnail: true,
                previewLongEdgePx: previewEdge
            )
            guard generation == stripGeneration, thumbGen == thumbnailGeneration else { return }
            guard let frameIndex = frames.firstIndex(where: { $0.path == path }) else { return }
            if let image = Self.nsImage(from: result) {
                setThumbnail(at: frameIndex, image: image, processed: result.reusedDiskCache)
            }
        } catch is CancellationError {
            return
        } catch {
            // Thumbnail failure is non-fatal; full preview may still work.
        }
    }

    /// Low-res strip thumb while the full preview render runs — avoids flashing the raw
    /// open splash (unprocessed scan) when switching between already-imported frames.
    private func applyThumbnailInterimPreview(for frame: ScanFrame) {
        guard let thumbnail = frame.thumbnail else { return }
        previewImage = thumbnail
        previewPixelSize = nil
        currentPath = frame.path
        isPreviewSettled = false
        isPreviewDraft = false
        previewError = nil
    }

    private func warmOpenAsset(for frame: ScanFrame, skipSplash: Bool = false) async {
        guard engineReady else { return }
        guard !skipSplash else { return }

        let gotAccess = beginFileAccess(for: frame.url)
        defer {
            if gotAccess {
                endFileAccess(for: frame.url)
            }
        }

        let path = frame.path
        let config = pipelineConfig(for: frameEdits[path] ?? defaultEditState())
        guard let result = try? await backend.open(path: path, includeSplash: true, config: config) else { return }
        recordSourceSize(path: path, width: result.width, height: result.height)
        applySuggestedCrop(from: result, for: path)
        dirtyPaths.insert(path)
        scheduleDebouncedSave(for: path)
        // Splash is for first paint on a cold open only; keep the prior frame or strip
        // thumbnail visible while switching so users do not see an unprocessed scan flash.
        guard previewImage == nil else { return }
        guard let base64 = result.splashJPEGBase64 else { return }
        guard let image = await decodePreviewImage(
            base64: base64,
            format: PreviewTransportFormat.jpeg.rawValue
        ) else { return }
        previewImage = image
        if let width = result.splashWidth, let height = result.splashHeight {
            previewPixelSize = CGSize(width: width, height: height)
        }
        currentPath = path
        isPreviewSettled = false
        isPreviewDraft = false
        previewError = nil
    }

    private func prefetchLinear(at url: URL, generation: Int, raw: Bool) {
        let isRaw = ScanFormat.isCameraRaw(url.path)
        guard isRaw == raw else { return }
        Task {
            guard generation == prefetchGeneration else { return }
            let gotAccess = beginFileAccess(for: url)
            defer {
                if gotAccess {
                    endFileAccess(for: url)
                }
            }
            guard generation == prefetchGeneration else { return }
            let edge = PreviewRenderSettings(preferences: preferences).longEdgePx
            let oversample = PreviewPass.settled.shouldOversample(longEdgePx: edge)
            _ = try? await backend.prefetchLinear(
                path: url.path,
                maxLongEdge: edge,
                analysisOversample: oversample
            )
        }
    }

    private func neighborFrames(around id: UUID) -> [ScanFrame] {
        guard let center = frames.firstIndex(where: { $0.id == id }) else { return [] }
        var neighbors: [ScanFrame] = []
        if center > 0 {
            neighbors.append(frames[center - 1])
        }
        if center + 1 < frames.count {
            neighbors.append(frames[center + 1])
        }
        return neighbors
    }

    private func prefetchRasterNeighbors(around id: UUID, generation: Int) {
        for frame in neighborFrames(around: id) {
            prefetchLinear(at: frame.url, generation: generation, raw: false)
        }
    }

    private func prefetchRawNeighbors(around id: UUID, generation: Int) {
        for frame in neighborFrames(around: id) {
            prefetchLinear(at: frame.url, generation: generation, raw: true)
        }
    }

    private func prefetchNeighbors(around id: UUID, generation: Int) {
        prefetchRasterNeighbors(around: id, generation: generation)
        prefetchRawNeighbors(around: id, generation: generation)
    }

    /// Sidecar / default config for strip thumbs. Autodetect stays on selectFrame —
    /// a background detect is canvas-priority on the Swift worker and cancels queued thumbs.
    private func thumbnailEditState(for path: String) async -> FrameEditState {
        if let cached = frameEdits[path] {
            return cached
        }
        let edit = await loadConfigOnly(for: path)
        frameEdits[path] = edit
        return edit
    }

    private func clearFilmStrip() {
        stripGeneration += 1
        previewGeneration += 1
        prefetchGeneration += 1
        previewDebounce.cancel()
        saveDebounce.cancel()
        thumbnailDebounce.cancel()
        stopFolderAccess()
        stopFileAccess()
        frames = []
        selectedFrameID = nil
        selectedFrameIDs = []
        selectionAnchorID = nil
        frameEdits = [:]
        dirtyPaths = []
        pathsWithSidecar = []
        thumbnailReloadPending = false
        thumbnailReloadPasses = 0
        isCropToolActive = false
        isCropOverlayReady = false
        isScratchToolActive = false
        scratchInProgressPoints = []
        cropPreviewBaseline = nil
        pendingThumbnailRefreshAfterCropClose = false
        pendingAutoCropSeed = false
        previewPixelSize = nil
        isPreviewSettled = false
        isPreviewDraft = false
        previewMemo.clear()
        compareMemo.clear()
    }

    private func previewMemoFingerprint(for path: String, cropPreviewFull: Bool) -> String {
        let base = frameEdits[path] ?? defaultEditState()
        let config = pipelineConfig(for: base)
        let settings = PreviewRenderSettings(preferences: preferences)
        return PreviewMemoFingerprint.make(
            pipelineConfig: config,
            settings: settings,
            cropPreviewFull: cropPreviewFull
        )
    }

    private func applyPreviewMemo(_ entry: PreviewRenderMemo.Entry, path: String) {
        previewImage = entry.image
        previewPixelSize = entry.pixelSize
        currentPath = path
        isRenderingPreview = false
        isPreviewSettled = true
        isPreviewDraft = false
        previewError = nil
        if !isCropToolActive {
            applyPreviewToSelectedThumbnail()
        }
    }

    private func storePreviewMemo(path: String, image: NSImage, pixelSize: CGSize, cropPreviewFull: Bool) {
        let fingerprint = previewMemoFingerprint(for: path, cropPreviewFull: cropPreviewFull)
        previewMemo.store(
            path: path,
            fingerprint: fingerprint,
            image: image,
            pixelSize: pixelSize
        )
    }

    private func beginFileAccess(for url: URL) -> Bool {
        if let folder = scopedFolderURL, url.path.hasPrefix(folder.path) {
            return false
        }
        if scopedFileURLs[url.path] != nil {
            return false
        }
        return url.startAccessingSecurityScopedResource()
    }

    private func endFileAccess(for url: URL) {
        if let folder = scopedFolderURL, url.path.hasPrefix(folder.path) {
            return
        }
        if scopedFileURLs[url.path] != nil {
            return
        }
        url.stopAccessingSecurityScopedResource()
    }

    private func stopFileAccess() {
        for url in scopedFileURLs.values {
            url.stopAccessingSecurityScopedResource()
        }
        scopedFileURLs = [:]
    }

    private func stopFolderAccess() {
        scopedFolderURL?.stopAccessingSecurityScopedResource()
        scopedFolderURL = nil
    }

    private func decodePreviewImage(base64: String, format: String?) async -> NSImage? {
        if PerformanceLogger.isEnabled {
            let start = CFAbsoluteTimeGetCurrent()
            guard let cgImage = await Self.decodePreviewCGImageOffMain(base64: base64) else { return nil }
            let image = NSImage(
                cgImage: cgImage,
                size: NSSize(width: cgImage.width, height: cgImage.height)
            )
            let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
            if format == PreviewTransportFormat.jpeg.rawValue {
                PerformanceLogger.event("render_decode_jpeg", milliseconds: ms)
            } else {
                PerformanceLogger.event("render_decode_png", milliseconds: ms)
            }
            PerformanceLogger.event("render_decode", milliseconds: ms)
            return image
        }
        guard let cgImage = await Self.decodePreviewCGImageOffMain(base64: base64) else { return nil }
        return NSImage(
            cgImage: cgImage,
            size: NSSize(width: cgImage.width, height: cgImage.height)
        )
    }

    /// Base64 + ImageIO decode off the main thread; ``NSImage`` is built on the main actor (AppKit is not thread-safe).
    nonisolated private static func decodePreviewCGImageOffMain(base64: String) async -> CGImage? {
        await Task.detached(priority: .userInitiated) {
            guard let data = Data(base64Encoded: base64) else { return nil as CGImage? }
            guard
                let source = CGImageSourceCreateWithData(data as CFData, nil),
                let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else { return nil }
            return image
        }.value
    }

    #if DEBUG
    func decodePreviewImageForTesting(base64: String) async -> NSImage? {
        await decodePreviewImage(base64: base64, format: nil)
    }

    func decodePreviewPNGForTesting(base64: String) async -> NSImage? {
        await decodePreviewImage(base64: base64, format: PreviewTransportFormat.png.rawValue)
    }

    func setPreviewLoadingMessageForTests(_ message: String?) {
        previewLoadingMessage = message
    }

    func defersThumbnailLoadToPreviewForTests(path: String) -> Bool {
        defersThumbnailLoadToPreview(for: path)
    }

    func runThumbnailLoadingForTests() async {
        await loadMissingThumbnails()
    }

    func refreshThumbnailForTests(path: String) async {
        await refreshThumbnail(for: path)
    }

    func setCurrentPathForTests(_ path: String?) {
        currentPath = path
    }

    func setPreviewSettledForTests(_ settled: Bool) {
        isPreviewSettled = settled
        if settled { isPreviewDraft = false }
    }

    func setPreviewDraftForTests(_ draft: Bool) {
        isPreviewDraft = draft
        if draft { isPreviewSettled = false }
    }

    func setProgressiveFirstPaintForTests(_ enabled: Bool) {
        progressiveFirstPaintOverride = enabled
    }

    func refreshPreviewNowForTests() async {
        guard let path = selectedFramePath,
              let frame = frames.first(where: { $0.path == path })
        else { return }
        previewDebounce.cancel()
        previewGeneration += 1
        let generation = previewGeneration
        await renderPreview(at: frame.url, generation: generation)
    }

    var previewSettingsForTests: PreviewRenderSettings {
        PreviewRenderSettings(preferences: preferences)
    }

    func applyThumbnailInterimPreviewForTests(for frame: ScanFrame) {
        applyThumbnailInterimPreview(for: frame)
    }

    func setDirtyPathsForTests(_ paths: [String]) {
        dirtyPaths = Set(paths)
    }

    func setFramesForTests(_ frames: [ScanFrame]) {
        self.frames = frames
    }

    func setFilmStripSelectionForTests(primary: UUID?, ids: Set<UUID>) {
        selectedFrameID = primary
        selectedFrameIDs = ids
    }

    func setFrameEditForTests(path: String, edit: FrameEditState) {
        frameEdits[path] = edit
    }

    func setHasSidecarForTests(path: String) {
        pathsWithSidecar.insert(path)
    }

    func setExportTestHandlerForTests(
        _ handler: @escaping @Sendable (EngineExportCallRecord) async throws -> ExportResult
    ) {
        exportTestRecords = []
        exportTestHandler = handler
    }

    func clearExportTestHandlerForTests() {
        exportTestHandler = nil
        exportTestRecords = []
    }

    func setRenderTestHandlerForTests(
        _ handler: @escaping @Sendable (EngineRenderCallRecord) async throws -> RenderResult
    ) {
        renderTestRecords = []
        renderTestHandler = handler
    }

    func clearRenderTestHandlerForTests() {
        renderTestHandler = nil
        renderTestRecords = []
    }

    var renderTestRecordsForTests: [EngineRenderCallRecord] {
        renderTestRecords
    }

    var canvasRenderTestRecordsForTests: [EngineRenderCallRecord] {
        renderTestRecords.filter { !$0.stripThumbnail }
    }

    var exportTestRecordsForTests: [EngineExportCallRecord] {
        exportTestRecords
    }

    func setPreviewImageForTests(_ image: NSImage?) {
        previewImage = image
    }

    func compareConfigForTests(path: String) -> FrameEditState {
        compareConfig(for: path)
    }

    func storePreviewMemoForTests(path: String, image: NSImage, pixelSize: CGSize) {
        storePreviewMemo(path: path, image: image, pixelSize: pixelSize, cropPreviewFull: false)
    }

    func previewMemoHitForTests(path: String) -> Bool {
        let fingerprint = previewMemoFingerprint(for: path, cropPreviewFull: false)
        return previewMemo.get(path: path, fingerprint: fingerprint) != nil
    }

    func setRotationGuideLingerDurationForTests(_ duration: Duration) {
        rotationGuideLingerDuration = duration
    }
    #endif

    /// Reuse a settled canvas preview as the strip cell (S13f/S13k). Works for a
    /// frame that is no longer selected, so leaving it does not fall back to a cheap
    /// uncropped invert.
    @discardableResult
    private func applyMemoToThumbnail(for path: String) -> Bool {
        let fingerprint = previewMemoFingerprint(for: path, cropPreviewFull: false)
        guard let memo = previewMemo.get(path: path, fingerprint: fingerprint),
              let index = frames.firstIndex(where: { $0.path == path }),
              let thumbnail = Self.makeStripThumbnail(from: memo.image)
        else { return false }
        setThumbnail(at: index, image: thumbnail, processed: true)
        return true
    }

    private func setThumbnail(at index: Int, image: NSImage, processed: Bool) {
        updateFrame(at: index) {
            $0.thumbnail = image
            $0.hasProcessedThumbnail = processed
        }
    }

    /// Selected-frame strip thumbs come from the canvas preview; do not issue a competing
    /// engine render while that preview is still in flight (same-path supersession).
    private func defersThumbnailLoadToPreview(for path: String) -> Bool {
        guard path == selectedFramePath else { return false }
        return isPreviewStale
    }

    @discardableResult
    private func applyPreviewToSelectedThumbnail(for path: String? = nil) -> Bool {
        let targetPath = path ?? selectedFramePath
        guard let targetPath,
              targetPath == selectedFramePath,
              targetPath == currentPath,
              isPreviewSettled,
              !isCropToolActive,
              let preview = previewImage,
              let index = frames.firstIndex(where: { $0.path == targetPath }),
              let thumbnail = Self.makeStripThumbnail(from: preview)
        else { return false }
        setThumbnail(at: index, image: thumbnail, processed: true)
        return true
    }

    /// GPU present keeps a `CIImage` (IOSurface / MTLTexture). ColorSync happens at draw.
    nonisolated private static func nsImage(from native: NativePreview) -> NSImage {
        if let ciImage = native.ciImage {
            let extent = ciImage.extent
            let size = NSSize(width: extent.width, height: extent.height)
            let image = NSImage(size: size)
            image.addRepresentation(NSCIImageRep(ciImage: ciImage))
            return image
        }
        return NSImage(
            cgImage: native.cgImage,
            size: NSSize(width: native.cgImage.width, height: native.cgImage.height)
        )
    }

    /// In-process Swift renders return ``RenderResult/nativePreview``; Python returns encoded bytes.
    nonisolated private static func nsImage(from result: RenderResult) -> NSImage? {
        if let native = result.nativePreview {
            return nsImage(from: native)
        }
        if let data = result.imageData {
            return NSImage(data: data)
        }
        return nil
    }

    nonisolated private static func makeStripThumbnail(from preview: NSImage) -> NSImage? {
        let longEdge = CGFloat(FilmStripLayout.thumbnailLongEdge)
        let sourceSize = preview.size
        guard sourceSize.width > 0, sourceSize.height > 0 else { return nil }

        let scale = longEdge / max(sourceSize.width, sourceSize.height)
        let targetSize = NSSize(
            width: max(1, sourceSize.width * scale),
            height: max(1, sourceSize.height * scale)
        )

        let thumbnail = NSImage(size: targetSize)
        thumbnail.lockFocus()
        preview.draw(
            in: NSRect(origin: .zero, size: targetSize),
            from: NSRect(origin: .zero, size: sourceSize),
            operation: .copy,
            fraction: 1.0
        )
        thumbnail.unlockFocus()
        return thumbnail
    }

    static var preview: EngineSession {
        let session = EngineSession(preferences: AppPreferences())
        session.state = .ready(
            EngineInfo(
                protocolVersion: "0.1",
                negswiftVersion: "0.1.0",
                negpyVersion: "preview",
                python: "—",
                gpuAvailable: false,
                gpuBackend: nil
            )
        )
        session.frames = [
            ScanFrame(id: UUID(), url: URL(fileURLWithPath: "/preview/a.tif"), path: "/preview/a.tif", name: "a.tif"),
            ScanFrame(id: UUID(), url: URL(fileURLWithPath: "/preview/b.tif"), path: "/preview/b.tif", name: "b.tif"),
        ]
        session.selectedFrameID = session.frames.first?.id
        session.selectedFrameIDs = Set(session.frames.prefix(1).map(\.id))
        session.frameEdits["/preview/a.tif"] = FrameEditState()
        return session
    }
}

#if DEBUG
/// Recorded arguments for a mocked batch export call (unit tests only).
struct EngineExportCallRecord: Sendable {
    let path: String
    let config: FrameEditState
    let settings: ExportSettings
}

/// Recorded arguments for a mocked engine `render` call (unit tests only).
struct EngineRenderCallRecord: Sendable {
    let path: String
    let longEdgePx: Int?
    let preferGPU: Bool
    let config: FrameEditState
    let cropPreviewFull: Bool
    let stripThumbnail: Bool
    let draftPreview: Bool
    let meteringAnchorFineRotation: Float?
}
#endif
