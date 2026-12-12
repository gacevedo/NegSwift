//
//  AppPreferencesTests.swift
//  NegSwiftTests
//

import Foundation
import Testing
@testable import NegSwift

@Suite(.serialized)
struct AppPreferencesTests {
    @Test func previewQualityFallbackWhenUnset() {
        #expect(PreviewQuality(rawValue: 0) == nil)
        #expect(PreviewQuality(rawValue: 0) ?? .standard == .standard)
    }

    @Test func previewQualityStorageRoundTrip() {
        let suite = "NegSwiftTests.previewQuality.\(UUID().uuidString)"
        setenv("NEGSWIFT_UI_TEST_DEFAULTS_SUITE", suite, 1)
        defer { unsetenv("NEGSWIFT_UI_TEST_DEFAULTS_SUITE") }

        AppPreferencesStorage.setPreviewQuality(.fast)
        #expect(AppPreferencesStorage.previewQuality() == .fast)
    }

    @Test func preferGPUDefaultsToOnWhenUnset() {
        let suite = "NegSwiftTests.preferGPU.\(UUID().uuidString)"
        setenv("NEGSWIFT_UI_TEST_DEFAULTS_SUITE", suite, 1)
        defer { unsetenv("NEGSWIFT_UI_TEST_DEFAULTS_SUITE") }

        #expect(AppPreferencesStorage.preferGPU() == true)
    }

    @Test func autoCropDefaultsToOnWhenUnset() {
        let suite = "NegSwiftTests.autoCrop.\(UUID().uuidString)"
        setenv("NEGSWIFT_UI_TEST_DEFAULTS_SUITE", suite, 1)
        defer { unsetenv("NEGSWIFT_UI_TEST_DEFAULTS_SUITE") }

        #expect(AppPreferencesStorage.autoCropEnabled() == true)
    }

    @Test func autoStraightenDefaultsToOnWhenUnset() {
        let suite = "NegSwiftTests.autoStraighten.\(UUID().uuidString)"
        setenv("NEGSWIFT_UI_TEST_DEFAULTS_SUITE", suite, 1)
        defer { unsetenv("NEGSWIFT_UI_TEST_DEFAULTS_SUITE") }

        #expect(AppPreferencesStorage.autoStraightenEnabled() == true)
        AppPreferencesStorage.setAutoStraightenEnabled(false)
        #expect(AppPreferencesStorage.autoStraightenEnabled() == false)
    }

    @Test func autoOrientDefaultsToOnWhenUnset() {
        let suite = "NegSwiftTests.autoOrient.\(UUID().uuidString)"
        setenv("NEGSWIFT_UI_TEST_DEFAULTS_SUITE", suite, 1)
        defer { unsetenv("NEGSWIFT_UI_TEST_DEFAULTS_SUITE") }

        #expect(AppPreferencesStorage.autoOrientEnabled() == true)
    }

    /// Unit tests set preferences freely; none of it may reach the user's saved defaults.
    @Test func unitTestHostNeverWritesStandardDefaults() {
        #expect(AppPreferencesStorage.defaults !== UserDefaults.standard)
    }

    @Test func opticalDustRemovalDefaultsToOffWhenUnset() {
        let suite = "NegSwiftTests.opticalDust.\(UUID().uuidString)"
        setenv("NEGSWIFT_UI_TEST_DEFAULTS_SUITE", suite, 1)
        defer { unsetenv("NEGSWIFT_UI_TEST_DEFAULTS_SUITE") }

        #expect(AppPreferencesStorage.opticalDustRemovalEnabled() == false)
        #expect(AppPreferencesStorage.opticalDustThreshold() == EditControlDefaults.dustThreshold)
        #expect(AppPreferencesStorage.opticalDustSize() == EditControlDefaults.dustSize)
    }

    @Test func opticalDustPreferencesStorageRoundTrip() {
        let suite = "NegSwiftTests.opticalDustRoundTrip.\(UUID().uuidString)"
        setenv("NEGSWIFT_UI_TEST_DEFAULTS_SUITE", suite, 1)
        defer { unsetenv("NEGSWIFT_UI_TEST_DEFAULTS_SUITE") }

        AppPreferencesStorage.setOpticalDustRemovalEnabled(true)
        AppPreferencesStorage.setOpticalDustThreshold(0.42)
        AppPreferencesStorage.setOpticalDustSize(7)
        #expect(AppPreferencesStorage.opticalDustRemovalEnabled() == true)
        #expect(AppPreferencesStorage.opticalDustThreshold() == 0.42)
        #expect(AppPreferencesStorage.opticalDustSize() == 7)
    }

    @Test func resolvedNegSwiftUserDirectory() {
        let url = AppPreferencesStorage.resolvedNegPyUserDirectoryURL(
            location: .negSwift,
            customPath: nil
        )
        #expect(url.path.contains("Application Support"))
        #expect(url.lastPathComponent == "NegSwift")
    }

    @Test func resolvedNegPyDesktopUserDirectory() {
        let url = AppPreferencesStorage.resolvedNegPyUserDirectoryURL(
            location: .negPyDesktop,
            customPath: nil
        )
        #expect(url.path.hasSuffix("Documents/NegPy"))
    }

    @Test func resolvedCustomUserDirectory() {
        let url = AppPreferencesStorage.resolvedNegPyUserDirectoryURL(
            location: .custom,
            customPath: "/tmp/negswift-custom-data"
        )
        #expect(url.path == "/tmp/negswift-custom-data")
    }

    @Test func previewQualityLongEdgeValues() {
        #expect(PreviewQuality.fast.longEdgePx == 1200)
        #expect(PreviewQuality.standard.longEdgePx == 1600)
        #expect(PreviewQuality.high.longEdgePx == 2400)
    }

    @Test @MainActor func previewRenderSettingsFollowPreferences() {
        let suite = "NegSwiftTests.previewRender.\(UUID().uuidString)"
        setenv("NEGSWIFT_UI_TEST_DEFAULTS_SUITE", suite, 1)
        defer { unsetenv("NEGSWIFT_UI_TEST_DEFAULTS_SUITE") }

        let prefs = AppPreferences()
        prefs.previewQuality = .high
        prefs.preferGPU = false
        let settings = PreviewRenderSettings(preferences: prefs)
        #expect(settings.longEdgePx == 2400)
        #expect(settings.preferGPU == false)
    }

    @Test @MainActor func previewQualityChangeNotifiesListener() {
        let suite = "NegSwiftTests.notify.\(UUID().uuidString)"
        setenv("NEGSWIFT_UI_TEST_DEFAULTS_SUITE", suite, 1)
        defer { unsetenv("NEGSWIFT_UI_TEST_DEFAULTS_SUITE") }

        let prefs = AppPreferences()
        var notifications = 0
        prefs.onPreviewSettingsChanged = { notifications += 1 }
        prefs.previewQuality = .high
        prefs.preferGPU = !prefs.preferGPU
        #expect(notifications >= 1)
    }
}
