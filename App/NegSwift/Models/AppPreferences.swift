//
//  AppPreferences.swift
//  NegSwift
//

import Foundation
import Observation

enum PreviewQuality: Int, CaseIterable, Identifiable, Sendable {
    case fast = 1200
    case standard = 1600
    case high = 2400

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .fast: "Fast (1200 px)"
        case .standard: "Standard (1600 px)"
        case .high: "High (2400 px)"
        }
    }

    var longEdgePx: Int { rawValue }
}

/// Canvas preview parameters derived from app preferences.
struct PreviewRenderSettings: Equatable, Sendable {
    static let previewJPEGQuality = 90

    let longEdgePx: Int
    let preferGPU: Bool

    init(preferences: AppPreferences) {
        longEdgePx = preferences.previewQuality.longEdgePx
        preferGPU = preferences.preferGPU
    }

    init(longEdgePx: Int, preferGPU: Bool) {
        self.longEdgePx = longEdgePx
        self.preferGPU = preferGPU
    }
}

enum NegPyUserDataLocation: String, CaseIterable, Identifiable, Sendable {
    case negSwift
    case negPyDesktop
    case custom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .negSwift: "NegSwift"
        case .negPyDesktop: "NegPy desktop (shared)"
        case .custom: "Custom folder"
        }
    }
}

enum AppPreferencesStorage {
    private enum Key {
        static let previewQuality = "negSwift.preferences.previewQuality"
        static let preferGPU = "negSwift.preferences.preferGPU"
        static let autodetectProcessMode = "negSwift.preferences.autodetectProcessMode"
        static let autoCropEnabled = "negSwift.preferences.autoCropEnabled"
        static let autoStraightenEnabled = "negSwift.preferences.autoStraightenEnabled"
        static let autoOrientEnabled = "negSwift.preferences.autoOrientEnabled"
        static let opticalDustRemovalEnabled = "negSwift.preferences.opticalDustRemovalEnabled"
        static let opticalDustThreshold = "negSwift.preferences.opticalDustThreshold"
        static let opticalDustSize = "negSwift.preferences.opticalDustSize"
        static let userDataLocation = "negSwift.preferences.userDataLocation"
        static let customUserDataPath = "negSwift.preferences.customUserDataPath"
    }

    /// UI tests pass an isolated suite so saved prefs and sidebar state on the machine do not leak in.
    /// A unit-test host gets its own suite, so tests never write the user's preferences.
    static var defaults: UserDefaults {
        if let suite = ProcessInfo.processInfo.environment["NEGSWIFT_UI_TEST_DEFAULTS_SUITE"],
           !suite.isEmpty,
           let suiteDefaults = UserDefaults(suiteName: suite)
        {
            return suiteDefaults
        }
        if let unitTestDefaults {
            return unitTestDefaults
        }
        return UserDefaults.standard
    }

    private static let unitTestDefaults: UserDefaults? = {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil else { return nil }
        let name = "com.gabrielacevedo.NegSwift.unit-tests"
        let suite = UserDefaults(suiteName: name)
        suite?.removePersistentDomain(forName: name)
        return suite
    }()

    /// One-time migration from pre-merge `negSwift.prefs.*` keys (string quality, `useGPU`).
    static func migrateLegacyPreferencesIfNeeded() {
        let legacyQualityKey = "negSwift.prefs.previewQuality"
        if defaults.object(forKey: Key.previewQuality) == nil,
           let legacy = defaults.string(forKey: legacyQualityKey)
        {
            switch legacy {
            case "fast":
                setPreviewQuality(.fast)
            case "high":
                setPreviewQuality(.high)
            default:
                setPreviewQuality(.standard)
            }
            defaults.removeObject(forKey: legacyQualityKey)
        }

        let legacyGPUKey = "negSwift.prefs.useGPU"
        if defaults.object(forKey: Key.preferGPU) == nil,
           defaults.object(forKey: legacyGPUKey) != nil
        {
            setPreferGPU(defaults.bool(forKey: legacyGPUKey))
            defaults.removeObject(forKey: legacyGPUKey)
        }

        let legacyLocationKey = "negSwift.prefs.dataLocation"
        if defaults.object(forKey: Key.userDataLocation) == nil,
           let legacy = defaults.string(forKey: legacyLocationKey)
        {
            switch legacy {
            case "negPyDesktop":
                setUserDataLocation(.negPyDesktop)
            case "custom":
                setUserDataLocation(.custom)
            default:
                setUserDataLocation(.negSwift)
            }
            defaults.removeObject(forKey: legacyLocationKey)
        }

        let legacyCustomPathKey = "negSwift.prefs.customDataPath"
        if defaults.string(forKey: Key.customUserDataPath) == nil,
           let legacyPath = defaults.string(forKey: legacyCustomPathKey),
           !legacyPath.isEmpty
        {
            setCustomUserDataPath(legacyPath)
            defaults.removeObject(forKey: legacyCustomPathKey)
        }
    }

    static func previewQuality() -> PreviewQuality {
        let raw = defaults.integer(forKey: Key.previewQuality)
        return PreviewQuality(rawValue: raw) ?? .standard
    }

    static func setPreviewQuality(_ value: PreviewQuality) {
        defaults.set(value.rawValue, forKey: Key.previewQuality)
    }

    static func preferGPU() -> Bool {
        if defaults.object(forKey: Key.preferGPU) == nil {
            return true
        }
        return defaults.bool(forKey: Key.preferGPU)
    }

    static func setPreferGPU(_ value: Bool) {
        defaults.set(value, forKey: Key.preferGPU)
    }

    static func autodetectProcessMode() -> Bool {
        if defaults.object(forKey: Key.autodetectProcessMode) == nil {
            return true
        }
        return defaults.bool(forKey: Key.autodetectProcessMode)
    }

    static func setAutodetectProcessMode(_ value: Bool) {
        defaults.set(value, forKey: Key.autodetectProcessMode)
    }

    static func autoCropEnabled() -> Bool {
        if defaults.object(forKey: Key.autoCropEnabled) == nil {
            return true
        }
        return defaults.bool(forKey: Key.autoCropEnabled)
    }

    static func setAutoCropEnabled(_ value: Bool) {
        defaults.set(value, forKey: Key.autoCropEnabled)
    }

    static func autoStraightenEnabled() -> Bool {
        if defaults.object(forKey: Key.autoStraightenEnabled) == nil {
            return true
        }
        return defaults.bool(forKey: Key.autoStraightenEnabled)
    }

    static func setAutoStraightenEnabled(_ value: Bool) {
        defaults.set(value, forKey: Key.autoStraightenEnabled)
    }

    static func autoOrientEnabled() -> Bool {
        if defaults.object(forKey: Key.autoOrientEnabled) == nil {
            return true
        }
        return defaults.bool(forKey: Key.autoOrientEnabled)
    }

    static func setAutoOrientEnabled(_ value: Bool) {
        defaults.set(value, forKey: Key.autoOrientEnabled)
    }

    static func opticalDustRemovalEnabled() -> Bool {
        if defaults.object(forKey: Key.opticalDustRemovalEnabled) == nil {
            return false
        }
        return defaults.bool(forKey: Key.opticalDustRemovalEnabled)
    }

    static func setOpticalDustRemovalEnabled(_ value: Bool) {
        defaults.set(value, forKey: Key.opticalDustRemovalEnabled)
    }

    static func opticalDustThreshold() -> Double {
        let stored = defaults.double(forKey: Key.opticalDustThreshold)
        if defaults.object(forKey: Key.opticalDustThreshold) == nil {
            return EditControlDefaults.dustThreshold
        }
        return stored
    }

    static func setOpticalDustThreshold(_ value: Double) {
        defaults.set(value, forKey: Key.opticalDustThreshold)
    }

    static func opticalDustSize() -> Int {
        let stored = defaults.integer(forKey: Key.opticalDustSize)
        if defaults.object(forKey: Key.opticalDustSize) == nil {
            return EditControlDefaults.dustSize
        }
        return stored
    }

    static func setOpticalDustSize(_ value: Int) {
        defaults.set(value, forKey: Key.opticalDustSize)
    }

    static func userDataLocation() -> NegPyUserDataLocation {
        guard let raw = defaults.string(forKey: Key.userDataLocation),
              let location = NegPyUserDataLocation(rawValue: raw)
        else {
            return .negSwift
        }
        return location
    }

    static func setUserDataLocation(_ value: NegPyUserDataLocation) {
        defaults.set(value.rawValue, forKey: Key.userDataLocation)
    }

    static func customUserDataPath() -> String? {
        let path = defaults.string(forKey: Key.customUserDataPath)
        guard let path, !path.isEmpty else { return nil }
        return path
    }

    static func setCustomUserDataPath(_ value: String?) {
        if let value, !value.isEmpty {
            defaults.set(value, forKey: Key.customUserDataPath)
        } else {
            defaults.removeObject(forKey: Key.customUserDataPath)
        }
    }

    static func defaultNegSwiftUserDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("NegSwift", isDirectory: true)
    }

    static func negPyDesktopUserDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/NegPy", isDirectory: true)
    }

    static func resolvedNegPyUserDirectoryURL() -> URL {
        resolvedNegPyUserDirectoryURL(
            location: userDataLocation(),
            customPath: customUserDataPath()
        )
    }

    /// Swift builds no longer offer a NegPy-desktop shared folder; preserve the path as custom.
    static func migrateAwayFromNegPyDesktopFolderIfNeeded() {
        #if !NEGSWIFT_ENGINE_PYTHON
        guard userDataLocation() == .negPyDesktop else { return }
        setCustomUserDataPath(negPyDesktopUserDirectory().path)
        setUserDataLocation(.custom)
        #endif
    }

    static func resolvedNegPyUserDirectoryURL(
        location: NegPyUserDataLocation,
        customPath: String?
    ) -> URL {
        switch location {
        case .negSwift:
            return defaultNegSwiftUserDirectory()
        case .negPyDesktop:
            return negPyDesktopUserDirectory()
        case .custom:
            if let path = customPath {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
            return defaultNegSwiftUserDirectory()
        }
    }
}

@Observable
@MainActor
final class AppPreferences {
    var previewQuality: PreviewQuality {
        didSet {
            guard previewQuality != oldValue else { return }
            AppPreferencesStorage.setPreviewQuality(previewQuality)
            onPreviewSettingsChanged?()
        }
    }

    var preferGPU: Bool {
        didSet {
            guard preferGPU != oldValue else { return }
            AppPreferencesStorage.setPreferGPU(preferGPU)
            onPreviewSettingsChanged?()
        }
    }

    var autodetectProcessMode: Bool {
        didSet {
            guard autodetectProcessMode != oldValue else { return }
            AppPreferencesStorage.setAutodetectProcessMode(autodetectProcessMode)
        }
    }

    var autoCropEnabled: Bool {
        didSet {
            guard autoCropEnabled != oldValue else { return }
            AppPreferencesStorage.setAutoCropEnabled(autoCropEnabled)
            onPreviewSettingsChanged?()
        }
    }

    /// Turn people upright (face roll) on new scans, before auto crop.
    var autoOrientEnabled: Bool {
        didSet {
            guard autoOrientEnabled != oldValue else { return }
            AppPreferencesStorage.setAutoOrientEnabled(autoOrientEnabled)
            onPreviewSettingsChanged?()
        }
    }

    /// NegPy Square First on new scans: level the frame to its film edges before auto crop.
    var autoStraightenEnabled: Bool {
        didSet {
            guard autoStraightenEnabled != oldValue else { return }
            AppPreferencesStorage.setAutoStraightenEnabled(autoStraightenEnabled)
            onPreviewSettingsChanged?()
        }
    }

    var opticalDustRemovalEnabled: Bool {
        didSet {
            guard opticalDustRemovalEnabled != oldValue else { return }
            AppPreferencesStorage.setOpticalDustRemovalEnabled(opticalDustRemovalEnabled)
            onPreviewSettingsChanged?()
        }
    }

    var opticalDustThreshold: Double {
        didSet {
            guard opticalDustThreshold != oldValue else { return }
            AppPreferencesStorage.setOpticalDustThreshold(opticalDustThreshold)
            onPreviewSettingsChanged?()
        }
    }

    var opticalDustSize: Int {
        didSet {
            guard opticalDustSize != oldValue else { return }
            AppPreferencesStorage.setOpticalDustSize(opticalDustSize)
            onPreviewSettingsChanged?()
        }
    }

    var userDataLocation: NegPyUserDataLocation {
        didSet {
            guard userDataLocation != oldValue else { return }
            AppPreferencesStorage.setUserDataLocation(userDataLocation)
            if userDataLocation == .custom, customUserDataPath == nil {
                return
            }
            onUserDataLocationChanged?()
        }
    }

    var customUserDataPath: String?

    var resolvedUserDataDirectory: URL {
        AppPreferencesStorage.resolvedNegPyUserDirectoryURL()
    }

    var onPreviewSettingsChanged: (() -> Void)?
    var onUserDataLocationChanged: (() -> Void)?

    init() {
        AppPreferencesStorage.migrateAwayFromNegPyDesktopFolderIfNeeded()
        previewQuality = AppPreferencesStorage.previewQuality()
        preferGPU = AppPreferencesStorage.preferGPU()
        autodetectProcessMode = AppPreferencesStorage.autodetectProcessMode()
        autoCropEnabled = AppPreferencesStorage.autoCropEnabled()
        autoStraightenEnabled = AppPreferencesStorage.autoStraightenEnabled()
        autoOrientEnabled = AppPreferencesStorage.autoOrientEnabled()
        opticalDustRemovalEnabled = AppPreferencesStorage.opticalDustRemovalEnabled()
        opticalDustThreshold = AppPreferencesStorage.opticalDustThreshold()
        opticalDustSize = AppPreferencesStorage.opticalDustSize()
        userDataLocation = AppPreferencesStorage.userDataLocation()
        customUserDataPath = AppPreferencesStorage.customUserDataPath()
    }

    func updateCustomUserDataPath(_ path: String?) {
        let normalized = path?.trimmingCharacters(in: .whitespacesAndNewlines)
        let stored = normalized?.isEmpty == true ? nil : normalized
        guard stored != customUserDataPath else { return }
        customUserDataPath = stored
        AppPreferencesStorage.setCustomUserDataPath(stored)
        if userDataLocation == .custom {
            onUserDataLocationChanged?()
        }
    }
}
