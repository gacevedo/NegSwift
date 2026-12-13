//
//  AdjustmentGroup.swift
//  NegSwift
//

import Foundation

/// Groups of edit keys that Copy Adjustments (M20) takes from one frame for Paste Adjustments.
enum AdjustmentGroup: String, CaseIterable, Identifiable, Sendable {
    case processAndAuto = "process"
    case tone
    case color
    case dustRemoval = "dust"
    case cropAndRotation = "geometry"
    case healStrokes = "heal"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .processAndAuto: "Process & Auto"
        case .tone: "Tone"
        case .color: "Color"
        case .dustRemoval: "Dust Removal"
        case .cropAndRotation: "Crop & Rotation"
        case .healStrokes: "Heal Strokes"
        }
    }

    var detail: String {
        switch self {
        case .processAndAuto: "Process mode, Auto Density, Auto Grade and metering inset."
        case .tone: "Density, grade, zone tone and saturation."
        case .color: "Cyan, magenta and yellow."
        case .dustRemoval: "Optical dust removal and its settings."
        case .cropAndRotation: "Turn, flip, aspect ratio and hand crop. An auto crop finds each frame's own borders."
        case .healStrokes: "Replaces the strokes on each frame. Use for dust on the holder or sensor."
        }
    }

    /// Groups on the first time the sheet opens. Geometry and heal strokes belong to one frame.
    static let defaultSelection: Set<AdjustmentGroup> = [.processAndAuto, .tone, .color, .dustRemoval]

    /// Stored form for `@AppStorage`: raw values joined by commas.
    static func storageString(_ groups: Set<AdjustmentGroup>) -> String {
        allCases.filter(groups.contains).map(\.rawValue).joined(separator: ",")
    }

    /// `@AppStorage` key for the group choice in the Copy Adjustments sheet.
    static let storageKey = "negSwift.copyAdjustments.groups"

    /// The last choice made in the sheet (default groups before the first copy).
    static func lastChoice(in defaults: UserDefaults) -> Set<AdjustmentGroup> {
        fromStorageString(defaults.string(forKey: storageKey))
    }

    static func fromStorageString(_ value: String?) -> Set<AdjustmentGroup> {
        guard let value else { return defaultSelection }
        return Set(value.split(separator: ",").compactMap { AdjustmentGroup(rawValue: String($0)) })
    }
}

/// What Copy Adjustments stored: the source frame, its edit at copy time, and the groups to paste.
struct AdjustmentClipboard: Equatable, Sendable {
    let sourcePath: String
    let sourceName: String
    let edit: FrameEditState
    let groups: Set<AdjustmentGroup>

    /// "Tone, Color" in sheet order, for the menu and the paste notice.
    var groupsSummary: String {
        AdjustmentGroup.allCases.filter(groups.contains).map(\.title).joined(separator: ", ")
    }
}

/// One target of the last paste: its edit before and after, and whether it had a sidecar.
struct PasteUndoEntry: Equatable, Sendable {
    let path: String
    let before: FrameEditState
    let after: FrameEditState
    let hadSidecar: Bool
}

struct PasteUndoRecord: Equatable, Sendable {
    let entries: [PasteUndoEntry]
}

extension FrameEditState {
    /// This frame's edit with `groups` taken from `source`. Roll baseline keys are never pasted.
    func pasting(_ groups: Set<AdjustmentGroup>, from source: FrameEditState) -> FrameEditState {
        var out = self
        if groups.contains(.processAndAuto) {
            out.processMode = source.processMode
            out.autoExposure = source.autoExposure
            out.autoNormalizeContrast = source.autoNormalizeContrast
            out.analysisBuffer = source.analysisBuffer
            out.autoDensityUsesCrop = source.autoDensityUsesCrop
        }
        if groups.contains(.tone) {
            out.density = source.density
            out.grade = source.grade
            out.shadowDensity = source.shadowDensity
            out.highlightDensity = source.highlightDensity
            out.shadowGrade = source.shadowGrade
            out.highlightGrade = source.highlightGrade
            out.saturation = source.saturation
        }
        if groups.contains(.color) {
            out.wbCyan = source.wbCyan
            out.wbMagenta = source.wbMagenta
            out.wbYellow = source.wbYellow
        }
        if groups.contains(.dustRemoval) {
            out.dustRemove = source.dustRemove
            out.dustThreshold = source.dustThreshold
            out.dustSize = source.dustSize
        }
        if groups.contains(.cropAndRotation) {
            out.pasteGeometry(from: source)
        }
        if groups.contains(.healStrokes) {
            out.manualHealStrokes = source.manualHealStrokes
            out.manualDustSize = source.manualDustSize
        }
        return out
    }

    /// A hand crop pastes as is. An auto crop (and a Square First angle found on the source's
    /// film edges) pastes as "auto crop on", so the target detects its own borders and angle.
    private mutating func pasteGeometry(from source: FrameEditState) {
        rotation = source.rotation
        flipHorizontal = source.flipHorizontal
        flipVertical = source.flipVertical
        autocropRatio = source.autocropRatio
        autocropSquare = source.autocropSquare
        if let rect = source.manualCropRect, !source.cropFromAuto {
            manualCropRect = rect
            cropFromAuto = false
            cropDetectKey = ""
            autoCropEnabled = false
            fineRotation = source.fineRotation
            autocropSquared = source.autocropSquared
        } else {
            manualCropRect = nil
            cropFromAuto = false
            cropDetectKey = ""
            autoCropEnabled = source.autoCropEnabled || source.cropFromAuto
            fineRotation = source.autocropSquared ? 0 : source.fineRotation
            autocropSquared = false
        }
        // The turn is now set by hand; auto-orient must not turn this frame again.
        autoOrient = source.autoOrient
        autoOrientChecked = true
    }
}
