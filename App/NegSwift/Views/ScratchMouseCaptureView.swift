//
//  ScratchMouseCaptureView.swift
//  NegSwift
//

import AppKit
import SwiftUI

/// Native mouse + keyboard capture for the scratch tool — reliable cursor and Enter handling.
struct ScratchMouseCaptureView: NSViewRepresentable {
    let imagePixelSize: CGSize
    let imageRect: CGRect
    let interactionRect: CGRect
    let brushSize: Int
    var onAddPoint: (CGPoint) -> Void
    var onFinish: () -> Void
    var onBackspace: () -> Void
    var onEscape: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> ScratchCaptureNSView {
        let view = ScratchCaptureNSView()
        view.coordinator = context.coordinator
        return view
    }

    func updateNSView(_ nsView: ScratchCaptureNSView, context: Context) {
        context.coordinator.onAddPoint = onAddPoint
        context.coordinator.onFinish = onFinish
        context.coordinator.onBackspace = onBackspace
        context.coordinator.onEscape = onEscape

        nsView.imagePixelSize = imagePixelSize
        nsView.imageRect = imageRect
        nsView.interactionRect = interactionRect
        nsView.brushSize = brushSize
        nsView.coordinator = context.coordinator
        nsView.updateTrackingAreas()
        nsView.refreshAfterSwiftUIUpdate()
    }

    final class Coordinator {
        var onAddPoint: ((CGPoint) -> Void)?
        var onFinish: (() -> Void)?
        var onBackspace: (() -> Void)?
        var onEscape: (() -> Void)?
    }
}

final class ScratchCaptureNSView: NSView {
    var imagePixelSize: CGSize = .zero
    var imageRect: CGRect = .zero
    var interactionRect: CGRect = .zero
    var brushSize = EditControlDefaults.manualDustSize
    weak var coordinator: ScratchMouseCaptureView.Coordinator?

    private var mouseDownLocation: NSPoint?
    private var shouldHoldKeyboardFocus = false
    private var keyMonitor: Any?
    private var mouseMonitor: Any?
    private var windowObservers: [NSObjectProtocol] = []
    private var isBrushCursorHidden = false

    private let clickDragThreshold: CGFloat = 5

    override var isFlipped: Bool { true }

    override var acceptsFirstResponder: Bool { true }

    override var isOpaque: Bool { false }

    deinit {
        removeMonitors()
        removeWindowObservers()
        restoreCursor()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            window.acceptsMouseMovedEvents = true
            installKeyMonitorIfNeeded()
            installMouseMonitorIfNeeded()
            installWindowObservers(for: window)
            syncCursor()
        } else {
            removeMonitors()
            removeWindowObservers()
            restoreCursor()
        }
    }

    /// A sheet or alert over the canvas takes key: show the cursor and drop the brush ring at once.
    private func installWindowObservers(for window: NSWindow) {
        removeWindowObservers()
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            NSWindow.willBeginSheetNotification,
            NSWindow.didEndSheetNotification,
            NSWindow.didResignKeyNotification,
            NSWindow.didBecomeKeyNotification,
        ]
        windowObservers = names.map { name in
            center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.needsDisplay = true
                    self?.syncCursor()
                }
            }
        }
    }

    private func removeWindowObservers() {
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers = []
    }

    func refreshAfterSwiftUIUpdate() {
        if shouldHoldKeyboardFocus {
            window?.makeFirstResponder(self)
        }
        needsDisplay = true
        syncCursor()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        guard imageRect.width > 0, imageRect.height > 0 else { return }
        let area = NSTrackingArea(
            rect: imageRect,
            options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .enabledDuringMouseDrag, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard imageRect.contains(point) else { return nil }
        return super.hitTest(point)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard isMouseOverImageForCursor() else { return }
        let point = currentMouseLocation()
        let radius = ScratchToolOverlayGeometry.brushScreenRadius(
            brushSize: CGFloat(brushSize),
            imageRect: imageRect
        )
        guard radius > 0 else { return }

        let brushRect = CGRect(
            x: point.x - radius,
            y: point.y - radius,
            width: radius * 2,
            height: radius * 2
        )
        let fill = NSColor.controlAccentColor.withAlphaComponent(60 / 255)
        fill.setFill()
        NSBezierPath(ovalIn: brushRect).fill()

        NSColor.white.setStroke()
        let outline = NSBezierPath(ovalIn: brushRect)
        outline.lineWidth = 1
        outline.stroke()
    }

    override func mouseMoved(with event: NSEvent) {
        needsDisplay = true
        syncCursor()
    }

    override func mouseEntered(with event: NSEvent) {
        needsDisplay = true
        syncCursor()
    }

    override func mouseExited(with event: NSEvent) {
        needsDisplay = true
        restoreCursor()
    }

    override func mouseDown(with event: NSEvent) {
        shouldHoldKeyboardFocus = true
        window?.makeFirstResponder(self)
        mouseDownLocation = convert(event.locationInWindow, from: nil)
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let start = mouseDownLocation else { return }
        mouseDownLocation = nil

        let drag = hypot(point.x - start.x, point.y - start.y)
        guard drag < clickDragThreshold else { return }

        if event.clickCount >= 2 {
            coordinator?.onFinish?()
            syncCursor()
            return
        }

        guard let normalized = ScratchToolOverlayGeometry.normalizedPoint(point, imageRect: imageRect) else { return }
        coordinator?.onAddPoint?(normalized)
        syncCursor()
    }

    override func keyDown(with event: NSEvent) {
        if !handleScratchKey(event) {
            super.keyDown(with: event)
        }
    }

    private func installKeyMonitorIfNeeded() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.window?.isKeyWindow == true else { return event }
            guard self.shouldHoldKeyboardFocus || self.isMouseOverImageForCursor() else { return event }
            return self.handleScratchKey(event) ? nil : event
        }
    }

    private func installMouseMonitorIfNeeded() {
        guard mouseMonitor == nil else { return }
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            // Every window, not only ours: moving onto a sheet over the canvas must show the cursor again.
            guard let self else { return event }
            if self.syncCursor() {
                self.needsDisplay = true
            }
            return event
        }
    }

    private func removeMonitors() {
        removeKeyMonitor()
        removeMouseMonitor()
    }

    private func removeMouseMonitor() {
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
            self.mouseMonitor = nil
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    @discardableResult
    private func handleScratchKey(_ event: NSEvent) -> Bool {
        switch ScratchToolKeyHandling.action(forKeyCode: event.keyCode) {
        case .finish:
            coordinator?.onFinish?()
            return true
        case .backspace:
            coordinator?.onBackspace?()
            return true
        case .escape:
            coordinator?.onEscape?()
            return true
        case nil:
            return false
        }
    }

    private func currentMouseLocation() -> NSPoint {
        guard let window else { return .zero }
        return convert(window.mouseLocationOutsideOfEventStream, from: nil)
    }

    private func isMouseOverImageForCursor() -> Bool {
        guard let window, window.isKeyWindow, window.attachedSheet == nil, NSApp.modalWindow == nil,
              NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == window.windowNumber
        else { return false }
        let point = currentMouseLocation()
        guard imageRect.contains(point) else { return false }
        return cursorClipRect.contains(point)
    }

    /// Clip rect for cursor hiding when window mouse coords extend beyond the visible viewport.
    private var cursorClipRect: CGRect {
        guard !interactionRect.isNull, interactionRect.width > 0, interactionRect.height > 0 else {
            return imageRect
        }
        return interactionRect
    }

    /// Returns true when the cursor changed between hidden and shown.
    @discardableResult
    private func syncCursor() -> Bool {
        let hideCursor = isMouseOverImageForCursor()
        if hideCursor {
            guard !isBrushCursorHidden else { return false }
            isBrushCursorHidden = true
            NSCursor.hide()
        } else {
            guard isBrushCursorHidden else { return false }
            isBrushCursorHidden = false
            NSCursor.unhide()
            NSCursor.arrow.set()
        }
        UITestSupport.reportScratchSystemCursorHidden(isBrushCursorHidden)
        return true
    }

    private func restoreCursor() {
        guard isBrushCursorHidden else { return }
        isBrushCursorHidden = false
        NSCursor.unhide()
        NSCursor.arrow.set()
        UITestSupport.reportScratchSystemCursorHidden(false)
    }
}
