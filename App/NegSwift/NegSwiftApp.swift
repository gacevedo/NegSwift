//
//  NegSwiftApp.swift
//  NegSwift
//

import AppKit
import SwiftUI

@main
struct NegSwiftApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var preferences = AppPreferences()
    @State private var engineSession: EngineSession
    @State private var showAbout = false
    @State private var commandBridge = MainWindowCommandBridge()

    init() {
        AppPreferencesStorage.migrateLegacyPreferencesIfNeeded()
        let preferences = AppPreferences()
        _preferences = State(initialValue: preferences)
        _engineSession = State(initialValue: EngineSession(preferences: preferences))
    }

    var body: some Scene {
        WindowGroup {
            ContentView(
                engineSession: engineSession,
                showAbout: $showAbout,
                commandBridge: commandBridge
            )
                .frame(minWidth: 1000, minHeight: 640)
                .defaultAppStorage(AppPreferencesStorage.defaults)
                .task {
                    await engineSession.start()
                    await UITestSupport.runAutomation(session: engineSession)
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background || phase == .inactive {
                        Task { await engineSession.flushPendingSaves() }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    Task { await engineSession.flushPendingSaves() }
                }
        }
        .defaultSize(width: 1440, height: 900)
        .commands {
            InspectorCommands()

            CommandGroup(replacing: .appInfo) {
                Button("About NegSwift") {
                    showAbout = true
                }
            }

            CommandGroup(replacing: .newItem) {
                Button("Open…") {
                    commandBridge.performOpenImport()
                }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(!commandBridge.canOpenImport)
            }

            // Replaces the standard Undo/Redo: AppKit gives ⌘Z to the first matching item even
            // when it is disabled. Text fields get undo:/redo:; else Undo Last Heal (scratch
            // tool on) or Undo Paste Adjustments.
            CommandGroup(replacing: .undoRedo) {
                Button(commandBridge.undoMenuTitle) {
                    commandBridge.performUndoMenu()
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!commandBridge.canUndoMenu)

                Button("Redo") {
                    commandBridge.performRedoMenu()
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!commandBridge.isEditingText)
            }

            CommandGroup(after: .pasteboard) {
                Divider()
                Button("Copy Adjustments…") {
                    commandBridge.performCopyAdjustments()
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(!commandBridge.canCopyAdjustments)

                Button("Copy Adjustments (Last Choice)") {
                    commandBridge.performCopyAdjustmentsWithLastChoice()
                }
                .keyboardShortcut("c", modifiers: [.command, .shift, .option])
                .disabled(!commandBridge.canCopyAdjustments)

                Button(commandBridge.pasteAdjustmentsTitle) {
                    commandBridge.performPasteAdjustments()
                }
                .keyboardShortcut("v", modifiers: [.command, .shift])
                .disabled(!commandBridge.canPasteAdjustments)

                Divider()
                Button("Reset Adjustments…") {
                    commandBridge.performResetAdjustments()
                }
                .disabled(!commandBridge.canResetAdjustments)
            }

            CommandGroup(replacing: .saveItem) {
                Button("Export…") {
                    commandBridge.performOpenExport()
                }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(!commandBridge.canOpenExport)
            }

            CommandMenu("View") {
                Button("Toggle Fit / 1:1") {
                    commandBridge.performToggleCanvasZoom()
                }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(!commandBridge.canToggleCanvasZoom)

                Button("Toggle Crop Tool") {
                    commandBridge.performToggleCropTool()
                }
                .keyboardShortcut("c", modifiers: .shift)
                .disabled(!commandBridge.canToggleCropTool)

                Button("Toggle Scratch Tool") {
                    commandBridge.performToggleScratchTool()
                }
                .keyboardShortcut("s", modifiers: .shift)
                .disabled(!commandBridge.canToggleScratchTool)

            }
        }
        Settings {
            TabView {
                Tab("General", systemImage: "gearshape") {
                    PreferencesView(preferences: preferences, session: engineSession)
                }
                Tab("Engine", systemImage: "cpu") {
                    EngineSettingsView(session: engineSession)
                        .padding(20)
                        .frame(width: 480)
                }
            }
        }
    }
}
