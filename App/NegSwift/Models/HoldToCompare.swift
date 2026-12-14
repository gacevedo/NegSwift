//
//  HoldToCompare.swift
//  NegSwift
//

import AppKit
import Foundation

extension FrameEditState {
    /// Hold to compare (M21): `defaults` (autos on, sliders neutral, no heal strokes) with this
    /// frame's process mode and framing, so the before and after line up on the canvas.
    func compareBaseline(defaults: FrameEditState) -> FrameEditState {
        var out = defaults
        out.processMode = processMode
        out.rotation = rotation
        out.fineRotation = fineRotation
        out.flipHorizontal = flipHorizontal
        out.flipVertical = flipVertical
        out.autocropRatio = autocropRatio
        out.manualCropRect = manualCropRect
        out.cropFromAuto = cropFromAuto
        out.cropDetectKey = cropDetectKey
        out.autoCropEnabled = autoCropEnabled
        out.autocropSquare = autocropSquare
        out.autocropSquared = autocropSquared
        // The turn is already in `rotation`; the baseline must not run auto-orient again.
        out.autoOrient = autoOrient
        out.autoOrientChecked = autoOrientChecked
        return out
    }
}

enum CompareKeyHandling {
    /// `\` with no Command, Option or Control (Shift is ignored, so `|` on US layouts does not match).
    static func isCompareKey(characters: String?, modifierFlags: NSEvent.ModifierFlags) -> Bool {
        let blocking: NSEvent.ModifierFlags = [.command, .option, .control]
        guard modifierFlags.intersection(blocking).isEmpty else { return false }
        return characters == "\\"
    }
}
