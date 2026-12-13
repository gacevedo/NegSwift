//
//  MainWindowCommandBridge.swift
//  NegSwift
//

import AppKit
import Foundation
import Observation

@Observable
@MainActor
final class MainWindowCommandBridge {
    var canOpenImport = false
    var canOpenExport = false
    var canToggleCanvasZoom = false
    var canToggleCropTool = false
    var canToggleScratchTool = false
    var canUndoLastHeal = false
    var canUndoPasteAdjustments = false
    var canResetAdjustments = false
    var canCopyAdjustments = false
    var canPasteAdjustments = false
    /// Groups in the clipboard ("Tone, Color"); empty before the first copy.
    var pasteGroupsSummary = ""

    var openImport: (() -> Void)?
    var openExport: (() -> Void)?
    var toggleCanvasZoom: (() -> Void)?
    var toggleCropTool: (() -> Void)?
    var toggleScratchTool: (() -> Void)?
    var undoLastHeal: (() -> Void)?
    var undoPasteAdjustments: (() -> Void)?
    var resetAdjustments: (() -> Void)?
    var copyAdjustments: (() -> Void)?
    var copyAdjustmentsWithLastChoice: (() -> Void)?
    var pasteAdjustments: (() -> Void)?

    func performOpenImport() {
        openImport?()
    }

    func performOpenExport() {
        openExport?()
    }

    func performToggleCanvasZoom() {
        toggleCanvasZoom?()
    }

    func performToggleCropTool() {
        toggleCropTool?()
    }

    func performToggleScratchTool() {
        toggleScratchTool?()
    }

    /// A text field is being edited (export long edge, …). Its own undo owns ⌘Z then.
    var isEditingText = false
    /// True when the key window's first responder is a text editor (the field editor).
    var textInputIsFirstResponder: () -> Bool = { NSApp.keyWindow?.firstResponder is NSTextView }
    /// Sends `undo:` / `redo:` down the responder chain to the text editor.
    var sendTextUndoAction: (Selector) -> Void = { NSApp.sendAction($0, to: nil, from: nil) }

    private var textEditingObservers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        let begin = center.addObserver(forName: NSControl.textDidBeginEditingNotification, object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.isEditingText = true }
        }
        let end = center.addObserver(forName: NSControl.textDidEndEditingNotification, object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.isEditingText = false }
        }
        textEditingObservers = [begin, end]
    }

    /// Heal undo first: it is only on while the scratch tool is, and paste undo is off then.
    var canUndoAction: Bool {
        canUndoLastHeal || canUndoPasteAdjustments
    }

    var undoActionTitle: String {
        if canUndoLastHeal { return "Undo Last Heal" }
        if canUndoPasteAdjustments { return "Undo Paste Adjustments" }
        return "Undo Edit"
    }

    /// Edit ▸ Undo replaces the standard item: AppKit gives ⌘Z to the first matching menu item,
    /// even a disabled one, so a second ⌘Z item never fires.
    var undoMenuTitle: String {
        isEditingText ? "Undo" : undoActionTitle
    }

    var canUndoMenu: Bool {
        isEditingText || canUndoAction
    }

    func performUndoMenu() {
        if textInputIsFirstResponder() {
            sendTextUndoAction(Selector(("undo:")))
        } else {
            performUndoAction()
        }
    }

    func performRedoMenu() {
        if textInputIsFirstResponder() {
            sendTextUndoAction(Selector(("redo:")))
        }
    }

    func performUndoAction() {
        if canUndoLastHeal {
            undoLastHeal?()
        } else if canUndoPasteAdjustments {
            undoPasteAdjustments?()
        }
    }

    func performUndoLastHeal() {
        undoLastHeal?()
    }

    func performResetAdjustments() {
        resetAdjustments?()
    }

    func performCopyAdjustments() {
        copyAdjustments?()
    }

    var pasteAdjustmentsTitle: String {
        pasteGroupsSummary.isEmpty ? "Paste Adjustments" : "Paste Adjustments (\(pasteGroupsSummary))"
    }

    func performCopyAdjustmentsWithLastChoice() {
        copyAdjustmentsWithLastChoice?()
    }

    func performPasteAdjustments() {
        pasteAdjustments?()
    }
}
