//
//  FrameEditState.swift
//  NegSwift
//

import Foundation
import NegSwiftEngine

enum ProcessMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case c41 = "Color Negative"
    case bw = "B&W Negative"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .c41: "C-41"
        case .bw: "B&W"
        }
    }

    static func fromFlatValue(_ value: Any?) -> ProcessMode {
        guard let raw = value as? String else { return .c41 }
        if let mode = ProcessMode(rawValue: raw) { return mode }
        switch raw {
        case "C41": return .c41
        case "B&W": return .bw
        default: return .c41
        }
    }
}

/// Lite-shell edit state — flat ``WorkspaceConfig`` keys exposed in NegSwift.
struct FrameEditState: Equatable, Codable, Sendable {
    var processMode: ProcessMode = .c41
    var density: Double = 1.0
    var grade: Double = 100.0
    /// NegPy ``shadow_density`` — zone ΔD weighted to deep shadows.
    var shadowDensity: Double = 0
    /// NegPy ``highlight_density`` — zone ΔD weighted to highlights.
    var highlightDensity: Double = 0
    /// NegPy ``shadow_grade`` — split grade in shadow zone (ISO-R points).
    var shadowGrade: Double = 0
    /// NegPy ``highlight_grade`` — split grade in highlight zone (ISO-R points).
    var highlightGrade: Double = 0
    var saturation: Double = 1.0
    var wbCyan: Double = 0
    var wbMagenta: Double = 0
    var wbYellow: Double = 0
    var autoExposure: Bool = true
    var autoNormalizeContrast: Bool = true
    /// Symmetric border inset (0–0.25) for Auto Density metering (`analysis_buffer`).
    var analysisBuffer: Double = EditControlDefaults.analysisBuffer
    /// When set and a crop exists, Auto Density meters inside ``manualCropRect`` (NegPy ``active_roi``).
    var autoDensityUsesCrop: Bool = true
    /// NegPy ``auto_crop_enabled`` — detect and crop film borders when no manual crop is set.
    var autoCropEnabled: Bool = true
    /// NegPy ``dust_remove`` — optical (visible-scan) dust detection and repair.
    var dustRemove: Bool = false
    /// NegPy ``dust_threshold`` — local-contrast sensitivity (lower catches more specks).
    var dustThreshold: Double = EditControlDefaults.dustThreshold
    /// NegPy ``dust_size`` — maximum dust spot radius in pixels (3–8).
    var dustSize: Int = EditControlDefaults.dustSize
    var rotation: Int = 0
    var fineRotation: Double = 0
    var flipHorizontal: Bool = false
    var flipVertical: Bool = false
    var autocropRatio: String = "Free"
    var manualCropRect: NormalizedRect?
    /// NegPy ``crop_from_auto`` — frozen auto-detected crop (paired with ``manualCropRect``).
    var cropFromAuto: Bool = false
    /// NegPy ``crop_detect_key`` — detection identity for the stored auto crop.
    var cropDetectKey: String = ""
    /// NegPy ``autocrop_square`` (Square First) — a newly armed auto crop levels the frame to its film edges first.
    var autocropSquare: Bool = true
    /// NegPy ``autocrop_squared`` — Square First has run for this arm.
    var autocropSquared: Bool = false
    /// NegSwift ``negswift_auto_orient`` — turn people upright (face roll) the first time the scan opens.
    var autoOrient: Bool = true
    /// NegSwift ``negswift_auto_orient_checked`` — the check has run; it never runs again on this frame.
    var autoOrientChecked: Bool = false
    /// NegPy ``manual_heal_strokes`` — scratch/hair polylines in source-normalized space.
    var manualHealStrokes: [HealStroke] = []
    /// NegPy ``manual_dust_size`` — heal brush diameter at HEAL_SIZE_REF scale.
    var manualDustSize: Int = EditControlDefaults.manualDustSize
    /// Roll baseline, roll Cast average and manual D-min/D-max from a NegPy desktop sidecar (M18).
    /// Read-only in the lite shell: not encoded, so a save keeps the stored keys unchanged.
    var roll = RollBaselineConfig()

    var hasCrop: Bool { manualCropRect != nil }

    /// Auto-orient only turns a frame nobody has framed yet: no rotation, flip, crop or Fine Rotation.
    var needsAutoOrientCheck: Bool {
        autoOrient && !autoOrientChecked && rotation == 0 && !flipHorizontal && !flipVertical
            && manualCropRect == nil && fineRotation == 0
    }
    var hasHealStrokes: Bool { !manualHealStrokes.isEmpty }

    enum CodingKeys: String, CodingKey {
        case processMode = "process_mode"
        case density
        case grade
        case shadowDensity = "shadow_density"
        case highlightDensity = "highlight_density"
        case shadowGrade = "shadow_grade"
        case highlightGrade = "highlight_grade"
        case saturation
        case wbCyan = "wb_cyan"
        case wbMagenta = "wb_magenta"
        case wbYellow = "wb_yellow"
        case autoExposure = "auto_exposure"
        case autoNormalizeContrast = "auto_normalize_contrast"
        case analysisBuffer = "analysis_buffer"
        case autoDensityUsesCrop = "auto_density_uses_crop"
        case autoCropEnabled = "auto_crop_enabled"
        case dustRemove = "dust_remove"
        case dustThreshold = "dust_threshold"
        case dustSize = "dust_size"
        case rotation
        case fineRotation = "fine_rotation"
        case flipHorizontal = "flip_horizontal"
        case flipVertical = "flip_vertical"
        case autocropRatio = "autocrop_ratio"
        case manualCropRect = "manual_crop_rect"
        case cropRect = "crop_rect"
        case cropFromAuto = "crop_from_auto"
        case cropDetectKey = "crop_detect_key"
        case autocropSquare = "autocrop_square"
        case autocropSquared = "autocrop_squared"
        case autoOrient = "negswift_auto_orient"
        case autoOrientChecked = "negswift_auto_orient_checked"
        case manualHealStrokes = "manual_heal_strokes"
        case manualDustSize = "manual_dust_size"
    }

    init() {}

    init(
        processMode: ProcessMode = .c41,
        density: Double = 1.0,
        grade: Double = 100.0,
        shadowDensity: Double = 0,
        highlightDensity: Double = 0,
        shadowGrade: Double = 0,
        highlightGrade: Double = 0,
        saturation: Double = 1.0,
        wbCyan: Double = 0,
        wbMagenta: Double = 0,
        wbYellow: Double = 0,
        autoExposure: Bool = true,
        autoNormalizeContrast: Bool = true,
        analysisBuffer: Double = EditControlDefaults.analysisBuffer,
        autoDensityUsesCrop: Bool = true,
        autoCropEnabled: Bool = true,
        dustRemove: Bool = false,
        dustThreshold: Double = EditControlDefaults.dustThreshold,
        dustSize: Int = EditControlDefaults.dustSize,
        rotation: Int = 0,
        fineRotation: Double = 0,
        flipHorizontal: Bool = false,
        flipVertical: Bool = false,
        autocropRatio: String = "Free",
        manualCropRect: NormalizedRect? = nil,
        cropFromAuto: Bool = false,
        cropDetectKey: String = "",
        autocropSquare: Bool = true,
        autocropSquared: Bool = false,
        autoOrient: Bool = true,
        autoOrientChecked: Bool = false,
        manualHealStrokes: [HealStroke] = [],
        manualDustSize: Int = EditControlDefaults.manualDustSize,
        roll: RollBaselineConfig = RollBaselineConfig()
    ) {
        self.processMode = processMode
        self.density = density
        self.grade = grade
        self.shadowDensity = shadowDensity
        self.highlightDensity = highlightDensity
        self.shadowGrade = shadowGrade
        self.highlightGrade = highlightGrade
        self.saturation = saturation
        self.wbCyan = wbCyan
        self.wbMagenta = wbMagenta
        self.wbYellow = wbYellow
        self.autoExposure = autoExposure
        self.autoNormalizeContrast = autoNormalizeContrast
        self.analysisBuffer = analysisBuffer
        self.autoDensityUsesCrop = autoDensityUsesCrop
        self.autoCropEnabled = autoCropEnabled
        self.dustRemove = dustRemove
        self.dustThreshold = dustThreshold
        self.dustSize = dustSize
        self.rotation = rotation
        self.fineRotation = fineRotation
        self.flipHorizontal = flipHorizontal
        self.flipVertical = flipVertical
        self.autocropRatio = autocropRatio
        self.manualCropRect = manualCropRect
        self.cropFromAuto = cropFromAuto
        self.cropDetectKey = cropDetectKey
        self.autocropSquare = autocropSquare
        self.autocropSquared = autocropSquared
        self.autoOrient = autoOrient
        self.autoOrientChecked = autoOrientChecked
        self.manualHealStrokes = manualHealStrokes
        self.manualDustSize = manualDustSize
        self.roll = roll
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        processMode = try container.decodeIfPresent(ProcessMode.self, forKey: .processMode) ?? .c41
        density = try container.decodeIfPresent(Double.self, forKey: .density) ?? 1.0
        grade = try container.decodeIfPresent(Double.self, forKey: .grade) ?? 100.0
        shadowDensity = try container.decodeIfPresent(Double.self, forKey: .shadowDensity) ?? 0
        highlightDensity = try container.decodeIfPresent(Double.self, forKey: .highlightDensity) ?? 0
        shadowGrade = try container.decodeIfPresent(Double.self, forKey: .shadowGrade) ?? 0
        highlightGrade = try container.decodeIfPresent(Double.self, forKey: .highlightGrade) ?? 0
        saturation = try container.decodeIfPresent(Double.self, forKey: .saturation) ?? 1.0
        wbCyan = try container.decodeIfPresent(Double.self, forKey: .wbCyan) ?? 0
        wbMagenta = try container.decodeIfPresent(Double.self, forKey: .wbMagenta) ?? 0
        wbYellow = try container.decodeIfPresent(Double.self, forKey: .wbYellow) ?? 0
        autoExposure = try container.decodeIfPresent(Bool.self, forKey: .autoExposure) ?? true
        autoNormalizeContrast = try container.decodeIfPresent(Bool.self, forKey: .autoNormalizeContrast) ?? true
        analysisBuffer = try container.decodeIfPresent(Double.self, forKey: .analysisBuffer)
            ?? EditControlDefaults.analysisBuffer
        autoDensityUsesCrop = try container.decodeIfPresent(Bool.self, forKey: .autoDensityUsesCrop) ?? true
        autoCropEnabled = try container.decodeIfPresent(Bool.self, forKey: .autoCropEnabled) ?? true
        dustRemove = try container.decodeIfPresent(Bool.self, forKey: .dustRemove) ?? false
        dustThreshold = try container.decodeIfPresent(Double.self, forKey: .dustThreshold)
            ?? EditControlDefaults.dustThreshold
        dustSize = try container.decodeIfPresent(Int.self, forKey: .dustSize) ?? EditControlDefaults.dustSize
        rotation = try container.decodeIfPresent(Int.self, forKey: .rotation) ?? 0
        fineRotation = try container.decodeIfPresent(Double.self, forKey: .fineRotation) ?? 0
        flipHorizontal = try container.decodeIfPresent(Bool.self, forKey: .flipHorizontal) ?? false
        flipVertical = try container.decodeIfPresent(Bool.self, forKey: .flipVertical) ?? false
        autocropRatio = try container.decodeIfPresent(String.self, forKey: .autocropRatio) ?? "Free"
        cropFromAuto = try container.decodeIfPresent(Bool.self, forKey: .cropFromAuto) ?? false
        cropDetectKey = try container.decodeIfPresent(String.self, forKey: .cropDetectKey) ?? ""
        autocropSquare = try container.decodeIfPresent(Bool.self, forKey: .autocropSquare) ?? false
        autocropSquared = try container.decodeIfPresent(Bool.self, forKey: .autocropSquared) ?? false
        autoOrient = try container.decodeIfPresent(Bool.self, forKey: .autoOrient) ?? false
        autoOrientChecked = try container.decodeIfPresent(Bool.self, forKey: .autoOrientChecked) ?? false
        if let parts = try container.decodeIfPresent([Double].self, forKey: .cropRect), parts.count == 4 {
            manualCropRect = NormalizedRect(x1: parts[0], y1: parts[1], x2: parts[2], y2: parts[3])
        } else if let parts = try container.decodeIfPresent([Double].self, forKey: .manualCropRect), parts.count == 4 {
            manualCropRect = NormalizedRect(x1: parts[0], y1: parts[1], x2: parts[2], y2: parts[3])
        } else {
            manualCropRect = nil
        }
        if manualCropRect != nil {
            autoCropEnabled = false
        } else if try container.decodeIfPresent(Bool.self, forKey: .autoCropEnabled) == nil,
                  let armed = try container.decodeIfPresent(Bool.self, forKey: .cropFromAuto)
        {
            autoCropEnabled = armed
        }
        if manualCropRect == nil {
            cropFromAuto = false
        }
        manualHealStrokes = try container.decodeIfPresent([HealStroke].self, forKey: .manualHealStrokes) ?? []
        manualDustSize = try container.decodeIfPresent(Int.self, forKey: .manualDustSize)
            ?? EditControlDefaults.manualDustSize
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(processMode, forKey: .processMode)
        try container.encode(density, forKey: .density)
        try container.encode(grade, forKey: .grade)
        if shadowDensity != 0 {
            try container.encode(shadowDensity, forKey: .shadowDensity)
        }
        if highlightDensity != 0 {
            try container.encode(highlightDensity, forKey: .highlightDensity)
        }
        if shadowGrade != 0 {
            try container.encode(shadowGrade, forKey: .shadowGrade)
        }
        if highlightGrade != 0 {
            try container.encode(highlightGrade, forKey: .highlightGrade)
        }
        try container.encode(saturation, forKey: .saturation)
        try container.encode(wbCyan, forKey: .wbCyan)
        try container.encode(wbMagenta, forKey: .wbMagenta)
        try container.encode(wbYellow, forKey: .wbYellow)
        try container.encode(autoExposure, forKey: .autoExposure)
        try container.encode(autoNormalizeContrast, forKey: .autoNormalizeContrast)
        try container.encode(analysisBuffer, forKey: .analysisBuffer)
        try container.encode(autoDensityUsesCrop, forKey: .autoDensityUsesCrop)
        try container.encode(dustRemove, forKey: .dustRemove)
        try container.encode(dustThreshold, forKey: .dustThreshold)
        try container.encode(dustSize, forKey: .dustSize)
        try container.encode(rotation, forKey: .rotation)
        try container.encode(fineRotation, forKey: .fineRotation)
        try container.encode(flipHorizontal, forKey: .flipHorizontal)
        try container.encode(flipVertical, forKey: .flipVertical)
        try container.encode(autocropRatio, forKey: .autocropRatio)
        try container.encode(autocropSquare, forKey: .autocropSquare)
        try container.encode(autocropSquared, forKey: .autocropSquared)
        try container.encode(autoOrient, forKey: .autoOrient)
        try container.encode(autoOrientChecked, forKey: .autoOrientChecked)
        // Every save states the whole crop: the sidecar save merges onto the stored file and keeps
        // keys left out. `auto_crop_enabled` migrates onto `crop_from_auto`, so it is written only
        // when there is no rect, where the two mean the same thing.
        if let manualCropRect {
            if cropFromAuto {
                try container.encode(manualCropRect.arrayValue(), forKey: .cropRect)
                try container.encode(true, forKey: .cropFromAuto)
                try container.encode(cropDetectKey, forKey: .cropDetectKey)
            } else {
                try container.encode(manualCropRect.arrayValue(), forKey: .manualCropRect)
                try container.encode(false, forKey: .cropFromAuto)
                try container.encode("", forKey: .cropDetectKey)
            }
        } else {
            try container.encodeNil(forKey: .cropRect)
            try container.encode(autoCropEnabled, forKey: .autoCropEnabled)
            try container.encode(autoCropEnabled, forKey: .cropFromAuto)
            try container.encode("", forKey: .cropDetectKey)
        }
        // Always state the strokes, also when empty: heal append/undo and save merge onto the
        // sidecar, so a left-out key brings back strokes that undo removed.
        try container.encode(manualHealStrokes, forKey: .manualHealStrokes)
        if manualDustSize != EditControlDefaults.manualDustSize {
            try container.encode(manualDustSize, forKey: .manualDustSize)
        }
    }

    static func fromFlatConfig(_ config: [String: Any]) -> FrameEditState {
        let cropRect = NormalizedRect.fromFlatValue(config["crop_rect"])
            ?? NormalizedRect.fromFlatValue(config["manual_crop_rect"])
        let cropFromAuto = bool(config["crop_from_auto"], default: false)
        let cropDetectKey = string(config["crop_detect_key"], default: "")
        let legacyAutoCrop = bool(config["auto_crop_enabled"], default: false)
        let autoCrop: Bool
        if cropRect == nil {
            if config["crop_from_auto"] != nil || config["auto_crop_enabled"] != nil {
                autoCrop = cropFromAuto || legacyAutoCrop
            } else {
                autoCrop = true
            }
        } else {
            autoCrop = false
        }
        return FrameEditState(
            processMode: ProcessMode.fromFlatValue(config["process_mode"]),
            density: double(config["density"], default: 1.0),
            grade: double(config["grade"], default: 100.0),
            shadowDensity: double(config["shadow_density"], default: 0),
            highlightDensity: double(config["highlight_density"], default: 0),
            shadowGrade: double(config["shadow_grade"], default: 0),
            highlightGrade: double(config["highlight_grade"], default: 0),
            saturation: double(config["saturation"], default: 1.0),
            wbCyan: double(config["wb_cyan"], default: 0),
            wbMagenta: double(config["wb_magenta"], default: 0),
            wbYellow: double(config["wb_yellow"], default: 0),
            autoExposure: bool(config["auto_exposure"], default: true),
            autoNormalizeContrast: bool(config["auto_normalize_contrast"], default: true),
            analysisBuffer: double(config["analysis_buffer"], default: EditControlDefaults.analysisBuffer),
            autoDensityUsesCrop: bool(config["auto_density_uses_crop"], default: true),
            autoCropEnabled: autoCrop,
            dustRemove: bool(config["dust_remove"], default: false),
            dustThreshold: double(config["dust_threshold"], default: EditControlDefaults.dustThreshold),
            dustSize: int(config["dust_size"], default: EditControlDefaults.dustSize),
            rotation: int(config["rotation"], default: 0),
            fineRotation: double(config["fine_rotation"], default: 0),
            flipHorizontal: bool(config["flip_horizontal"], default: false),
            flipVertical: bool(config["flip_vertical"], default: false),
            autocropRatio: string(config["autocrop_ratio"], default: "Free"),
            manualCropRect: cropRect,
            cropFromAuto: cropFromAuto && cropRect != nil,
            cropDetectKey: cropDetectKey,
            autocropSquare: bool(config["autocrop_square"], default: false),
            autocropSquared: bool(config["autocrop_squared"], default: false),
            autoOrient: bool(config["negswift_auto_orient"], default: false),
            autoOrientChecked: bool(config["negswift_auto_orient_checked"], default: false),
            manualHealStrokes: HealStroke.fromFlatValue(config["manual_heal_strokes"]),
            manualDustSize: int(config["manual_dust_size"], default: EditControlDefaults.manualDustSize),
            roll: RollBaselineConfig.fromFlat(config)
        )
    }

    private static func double(_ value: Any?, default defaultValue: Double) -> Double {
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        if let value = value as? NSNumber { return value.doubleValue }
        return defaultValue
    }

    private static func int(_ value: Any?, default defaultValue: Int) -> Int {
        if let value = value as? Int { return value }
        if let value = value as? NSNumber { return value.intValue }
        return defaultValue
    }

    private static func string(_ value: Any?, default defaultValue: String) -> String {
        value as? String ?? defaultValue
    }

    private static func bool(_ value: Any?, default defaultValue: Bool) -> Bool {
        if let value = value as? Bool { return value }
        if let value = value as? NSNumber { return value.boolValue }
        return defaultValue
    }
}

enum EditControlRanges {
    static let density = 0.0 ... 2.0
    static let grade = 50.0 ... 180.0
    static let shadowDensity = -0.9 ... 0.9
    static let highlightDensity = -0.5 ... 0.5
    static let zoneGrade = -50.0 ... 50.0
    static let saturation = 0.0 ... 2.0
    static let whiteBalance = -1.0 ... 1.0
    static let analysisBuffer = 0.0 ... 0.25
    static let dustThreshold = 0.01 ... 1.0
    static let dustSize = 3.0 ... 8.0
    static let fineRotation = -45.0 ... 45.0
    static let manualDustSize = 2.0 ... 16.0
}

enum EditControlDefaults {
    static let density = 1.0
    static let grade = 100.0
    static let shadowDensity = 0.0
    static let highlightDensity = 0.0
    static let shadowGrade = 0.0
    static let highlightGrade = 0.0
    static let saturation = 1.0
    static let whiteBalance = 0.0
    static let analysisBuffer = 0.05
    static let dustThreshold = 0.66
    static let dustSize = 4
    static let fineRotation = 0.0
    static let manualDustSize = 6
}
