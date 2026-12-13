//
//  NegSwiftUITestCase.swift
//  NegSwiftUITests
//

import CoreGraphics
import XCTest

/// Shared launch configuration for functional UI tests.
///
/// Default builds use the in-process Swift engine (no Python venv required).
/// Quit any manually launched NegSwift instance before running UI tests — XCTest spawns its own copy.
class NegSwiftUITestCase: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        configureLaunchEnvironment()
        app.launchArguments.append(UITestLaunch.launchArgument)
        app.launch()
    }

    func configureLaunchEnvironment() {
        app.launchEnvironment["NEGSWIFT_UI_TEST_DEFAULTS_SUITE"] = "uitest.\(UUID().uuidString)"
        app.launchArguments = []
    }

    func relaunch(
        importPath: String? = nil,
        importDirectory: String? = nil,
        dropPaths: [String] = [],
        exportDir: String? = nil,
        batchExportAll: Bool = false,
        scratchSeedPoints: [CGPoint] = [],
        canvasZoomToMax: Bool = false
    ) {
        app.terminate()
        configureLaunchEnvironment()
        if let importPath {
            app.launchEnvironment["NEGSWIFT_UI_TEST_IMPORT"] = importPath
        }
        if let importDirectory {
            app.launchEnvironment["NEGSWIFT_UI_TEST_IMPORT_DIR"] = importDirectory
        }
        if !dropPaths.isEmpty {
            app.launchEnvironment["NEGSWIFT_UI_TEST_DROP_PATHS"] = dropPaths.joined(separator: ",")
        }
        if let exportDir {
            app.launchEnvironment["NEGSWIFT_UI_TEST_EXPORT_DIR"] = exportDir
        }
        if batchExportAll {
            app.launchEnvironment["NEGSWIFT_UI_TEST_BATCH_EXPORT_ALL"] = "1"
        }
        if !scratchSeedPoints.isEmpty {
            app.launchEnvironment["NEGSWIFT_UI_TEST_SCRATCH_SEED_POINTS"] = scratchSeedPoints
                .map { "\($0.x),\($0.y)" }
                .joined(separator: "|")
        }
        if canvasZoomToMax {
            app.launchEnvironment["NEGSWIFT_UI_TEST_CANVAS_ZOOM_MAX"] = "1"
        }
        app.launchArguments.append(UITestLaunch.launchArgument)
        app.launch()
    }

    func waitForEngineReady(timeout: TimeInterval = 90) throws {
        let open = openControl()
        XCTAssertTrue(open.waitForExistence(timeout: timeout), "Open toolbar menu missing")
        try waitUntilEnabled(open, timeout: timeout, message: "Engine did not become ready")
    }

    /// Toolbar "+" menu (Open Folder… / Open File…).
    func openControl() -> XCUIElement {
        app.descendants(matching: .any)
            .matching(identifier: AccessibilityID.open)
            .firstMatch
    }

    func quickExportControl() -> XCUIElement {
        app.descendants(matching: .any)
            .matching(identifier: AccessibilityID.quickExport)
            .firstMatch
    }

    func waitForImportComplete(timeout: TimeInterval = 120) throws {
        let quickExport = quickExportControl()
        XCTAssertTrue(quickExport.waitForExistence(timeout: timeout), "Quick Export control missing")
        try waitUntilEnabled(quickExport, timeout: timeout, message: "Import or preview did not finish")
    }

    func scratchToolToggle() -> XCUIElement {
        app.descendants(matching: .any)
            .matching(identifier: AccessibilityID.scratchToolToggle)
            .firstMatch
    }

    func scratchBrushSize() -> XCUIElement {
        app.descendants(matching: .any)
            .matching(identifier: AccessibilityID.scratchBrushSize)
            .firstMatch
    }

    /// The inspector Repair section (brush size) exists only while the scratch tool is on.
    func setScratchToolActive(_ active: Bool, timeout: TimeInterval = 10) throws {
        let toggle = scratchToolToggle()
        XCTAssertTrue(toggle.waitForExistence(timeout: timeout), "Scratch tool toggle missing")
        if scratchBrushSize().exists != active {
            toggle.click()
        }
        if active {
            XCTAssertTrue(scratchBrushSize().waitForExistence(timeout: timeout), "Scratch tool controls did not appear")
        } else {
            try waitForScratchControlsHidden(timeout: timeout)
        }
    }

    func waitForScratchControlsHidden(timeout: TimeInterval = 10) throws {
        let gone = NSPredicate(format: "exists == false")
        let expectation = XCTNSPredicateExpectation(predicate: gone, object: scratchBrushSize())
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation], timeout: timeout),
            .completed,
            "Scratch tool controls did not hide"
        )
    }

    func previewCanvas(timeout: TimeInterval = 30) throws -> XCUIElement {
        let canvas = app.descendants(matching: .any)
            .matching(identifier: AccessibilityID.previewCanvas)
            .firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: timeout), "Preview canvas missing")
        return canvas
    }

    func waitForScratchPointCount(_ count: Int, timeout: TimeInterval = 10) throws {
        let label = app.staticTexts[AccessibilityID.scratchPointCount]
        XCTAssertTrue(label.waitForExistence(timeout: timeout), "Scratch point count label missing")
        let deadline = Date().addingTimeInterval(timeout)
        let expected = "\(count) point\(count == 1 ? "" : "s")"
        while Date() < deadline {
            if label.value as? String == expected || label.label == expected {
                return
            }
            usleep(100_000)
        }
        XCTFail("Expected scratch point count \"\(expected)\", got \"\(label.label)\"")
    }

    func waitForScratchUndoHeal(timeout: TimeInterval = 60) throws {
        let undo = app.buttons[AccessibilityID.scratchUndoHeal]
        XCTAssertTrue(undo.waitForExistence(timeout: timeout), "Undo Last Heal did not appear after commit")
    }

    func waitForCanvasZoomApplied(timeout: TimeInterval = 30) throws {
        let zoomLabel = app.descendants(matching: .any)
            .matching(identifier: AccessibilityID.canvasZoomLabel)
            .firstMatch
        XCTAssertTrue(zoomLabel.waitForExistence(timeout: timeout), "Canvas zoom label missing")
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if zoomLabel.label != "Fit" {
                return
            }
            usleep(100_000)
        }
        XCTFail("Expected canvas to leave Fit zoom, got \"\(zoomLabel.label)\"")
    }

    func waitForScratchSystemCursor(hidden: Bool, timeout: TimeInterval = 10) throws {
        let reporter = app.descendants(matching: .any)
            .matching(identifier: AccessibilityID.scratchSystemCursor)
            .firstMatch
        XCTAssertTrue(reporter.waitForExistence(timeout: timeout), "Scratch cursor reporter missing")
        let expected = hidden ? "hidden" : "visible"
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if reporter.label == expected {
                return
            }
            usleep(100_000)
        }
        XCTFail("Expected scratch system cursor \"\(expected)\", got \"\(reporter.label)\"")
    }

    func waitForPreviewError(timeout: TimeInterval = 30) throws {
        let error = app.staticTexts[AccessibilityID.previewError]
        XCTAssertTrue(error.waitForExistence(timeout: timeout), "Expected preview error message")
    }

    func openSettings() throws {
        let appMenu = app.menuBars.menuBarItems["NegSwift"]
        XCTAssertTrue(appMenu.waitForExistence(timeout: 5), "App menu missing")
        appMenu.click()
        let settingsItem = app.menuBars.menuItems["Settings…"]
        XCTAssertTrue(settingsItem.waitForExistence(timeout: 5), "Settings menu item missing")
        settingsItem.click()

        let settings = app.descendants(matching: .any)
            .matching(identifier: AccessibilityID.settings)
            .firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "Settings window did not open")
    }

    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // NegSwiftUITests
            .deletingLastPathComponent() // App
            .deletingLastPathComponent() // repo root
    }

    /// Read-only source scan. Never pass it to the app: the app writes a `.negpy` sidecar next to
    /// any scan it opens. Open `makeTemporaryScanCopy()` instead.
    static var fixtureScanURL: URL {
        let repoFixture = repoRoot.appendingPathComponent("App/NegSwiftUITests/Fixtures/sample.tif")
        if FileManager.default.fileExists(atPath: repoFixture.path) {
            return repoFixture
        }
        if let bundled = Bundle(for: NegSwiftUITestCase.self).url(
            forResource: "sample",
            withExtension: "tif",
            subdirectory: "Fixtures"
        ), FileManager.default.fileExists(atPath: bundled.path) {
            return bundled
        }
        preconditionFailure("Fixtures/sample.tif missing — expected at \(repoFixture.path)")
    }

    /// A fresh copy of the fixture scan in its own temporary folder, so each test starts with no sidecar.
    static func makeTemporaryScanCopy() throws -> URL {
        let destination = try makeTemporaryFolder(name: "scan").appendingPathComponent("sample.tif")
        try FileManager.default.copyItem(at: fixtureScanURL, to: destination)
        return destination
    }

    static func makeTemporaryScanFolder(fileCount: Int) throws -> URL {
        let folder = try makeTemporaryFolder(name: "scans")
        for index in 0 ..< fileCount {
            let destination = folder.appendingPathComponent("scan_\(index).tif")
            try FileManager.default.copyItem(at: fixtureScanURL, to: destination)
        }
        return folder
    }

    static func makeTemporaryExportDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("NegSwiftUITests-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func makeTemporaryFolder(name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("NegSwiftUITests-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func waitUntilEnabled(
        _ element: XCUIElement,
        timeout: TimeInterval,
        message: String
    ) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.isEnabled {
                return
            }
            usleep(200_000)
        }
        XCTFail(message)
    }
}

enum UITestLaunch {
    static let launchArgument = "-UITesting"
}

enum AccessibilityID {
    static let open = "negSwift.open"
    static let openFolder = "negSwift.openFolder"
    static let openFile = "negSwift.openFile"
    static let quickExport = "negSwift.quickExport"
    static let exportSheet = "negSwift.exportSheet"
    static let previewError = "negSwift.previewError"
    static let settings = "negSwift.settings"
    static let prefsPreviewQuality = "negSwift.prefs.previewQuality"
    static let prefsUseGPU = "negSwift.prefs.useGPU"
    static let prefsDataLocation = "negSwift.prefs.dataLocation"
    static let previewCanvas = "negSwift.previewCanvas"
    static let scratchToolToggle = "negSwift.scratchToolToggle"
    static let scratchBrushSize = "negSwift.scratchBrushSize"
    static let scratchPointCount = "negSwift.scratchPointCount"
    static let scratchFinish = "negSwift.scratchFinish"
    static let scratchClear = "negSwift.scratchClear"
    static let scratchUndoHeal = "negSwift.scratchUndoHeal"
    static let scratchSystemCursor = "negSwift.scratchSystemCursor"
    static let canvasZoomLabel = "negSwift.canvasZoomLabel"
}
