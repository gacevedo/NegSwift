//
//  AppMetadata.swift
//  NegSwift
//

import AppKit
import Foundation

enum AppMetadata {
    static let authorName = "Gabriel Acevedo"
    static let authorURL = URL(string: "https://gabrielacevedo.com")!
    static let negSwiftSourceURL = URL(string: "https://github.com/gacevedo/NegSwift")!
    static let negPySourceURL = URL(string: "https://github.com/marcinz606/NegPy")!
    static let libRawSourceURL = URL(string: "https://www.libraw.org/")!

    static var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
    }

    /// The system-rendered app icon (Liquid Glass, follows light/dark/tinted) from `AppIcon.icon`.
    /// Do not assign this to `NSApp.applicationIconImage`: that pins a static image in the Dock.
    static var appIcon: NSImage? {
        let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        return icon.isValid ? icon : NSApp?.applicationIconImage
    }

    static var copyrightLine: String {
        Bundle.main.infoDictionary?["NSHumanReadableCopyright"] as? String
            ?? "Copyright © 2026 Gabriel Acevedo."
    }

    static func legalFileURL(named name: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "Legal")
            ?? Bundle.main.url(forResource: name, withExtension: nil)
    }
}
