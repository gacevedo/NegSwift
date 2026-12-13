//
//  MainWindowCommandBridgeTests.swift
//  NegSwiftTests
//

import AppKit
import Testing
@testable import NegSwift

struct MainWindowCommandBridgeTests {
    @Test @MainActor func undoItemPrefersHealThenPaste() {
        let bridge = MainWindowCommandBridge()
        var ran: [String] = []
        bridge.undoLastHeal = { ran.append("heal") }
        bridge.undoPasteAdjustments = { ran.append("paste") }

        #expect(!bridge.canUndoAction)
        bridge.performUndoAction()
        #expect(ran.isEmpty)

        bridge.canUndoPasteAdjustments = true
        #expect(bridge.undoActionTitle == "Undo Paste Adjustments")
        bridge.performUndoAction()

        bridge.canUndoLastHeal = true
        #expect(bridge.undoActionTitle == "Undo Last Heal")
        bridge.performUndoAction()

        #expect(ran == ["paste", "heal"])
    }

    @Test @MainActor func undoMenuGoesToTheTextFieldWhileEditing() {
        let bridge = MainWindowCommandBridge()
        var sent: [String] = []
        var pasteUndos = 0
        var textFocused = true
        bridge.textInputIsFirstResponder = { textFocused }
        bridge.sendTextUndoAction = { sent.append(NSStringFromSelector($0)) }
        bridge.undoPasteAdjustments = { pasteUndos += 1 }
        bridge.canUndoPasteAdjustments = true

        bridge.isEditingText = true
        #expect(bridge.undoMenuTitle == "Undo")
        bridge.performUndoMenu()
        bridge.performRedoMenu()
        #expect(sent == ["undo:", "redo:"])
        #expect(pasteUndos == 0)

        bridge.isEditingText = false
        textFocused = false
        #expect(bridge.undoMenuTitle == "Undo Paste Adjustments")
        #expect(bridge.canUndoMenu)
        bridge.performUndoMenu()
        bridge.performRedoMenu()
        #expect(pasteUndos == 1)
        #expect(sent == ["undo:", "redo:"])
    }

    @Test @MainActor func pasteTitleNamesTheCopiedGroups() {
        let bridge = MainWindowCommandBridge()
        #expect(bridge.pasteAdjustmentsTitle == "Paste Adjustments")
        bridge.pasteGroupsSummary = "Tone, Color"
        #expect(bridge.pasteAdjustmentsTitle == "Paste Adjustments (Tone, Color)")
    }
}
