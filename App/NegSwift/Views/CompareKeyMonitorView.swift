//
//  CompareKeyMonitorView.swift
//  NegSwift
//

import AppKit
import SwiftUI

/// Hold to compare (M21): `\` down shows the default-edit print, `\` up returns to the edit.
/// A local monitor sees the key whichever view has focus; text fields keep the key.
struct CompareKeyMonitorView: NSViewRepresentable {
    var onBegin: () -> Void
    var onEnd: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> CompareKeyMonitorNSView {
        let view = CompareKeyMonitorNSView()
        view.coordinator = context.coordinator
        return view
    }

    func updateNSView(_ nsView: CompareKeyMonitorNSView, context: Context) {
        context.coordinator.onBegin = onBegin
        context.coordinator.onEnd = onEnd
        nsView.coordinator = context.coordinator
    }

    final class Coordinator {
        var onBegin: (() -> Void)?
        var onEnd: (() -> Void)?
    }
}

final class CompareKeyMonitorNSView: NSView {
    weak var coordinator: CompareKeyMonitorView.Coordinator?
    private var keyMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var isHeld = false

    override var acceptsFirstResponder: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    deinit {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeObservers()
        guard let window else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self else { return event }
            return self.handle(event) ? nil : event
        }
        // The key-up goes to another window when focus leaves mid-hold; end the compare then.
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.release() }
        }
    }

    private func removeObservers() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
            self.resignObserver = nil
        }
        release()
    }

    /// True when the event was the compare key and is consumed.
    private func handle(_ event: NSEvent) -> Bool {
        guard event.window === window, window?.isKeyWindow == true else { return false }
        guard CompareKeyHandling.isCompareKey(
            characters: event.charactersIgnoringModifiers,
            modifierFlags: event.modifierFlags
        ) else { return false }
        if event.type == .keyUp {
            guard isHeld else { return false }
            release()
            return true
        }
        if window?.firstResponder is NSTextView {
            return false
        }
        if !isHeld {
            isHeld = true
            coordinator?.onBegin?()
        }
        // Swallow auto-repeat so it does not beep.
        return true
    }

    private func release() {
        guard isHeld else { return }
        isHeld = false
        coordinator?.onEnd?()
    }
}
