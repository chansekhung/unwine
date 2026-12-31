import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Unwine

/// Quit does not close a game's page first, so the page saves typed launch options itself. The real
/// editor runs in a window that never shows. The test saves Unwine's state, so it runs only with a
/// home folder made for it (CFFIXED_USER_HOME), never on your own Unwine.
@Test(.enabled(if: ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil))
@MainActor func typedLaunchOptionsAreSavedAtQuit() async throws {
    _ = NSApplication.shared
    let folder = FileManager.default.temporaryDirectory
    let game = SteamGame(id: 424242, name: "Test", installDir: folder, steamapps: folder, sizeOnDisk: 0,
                         state: .installed, lastPlayed: nil, isWindowsBuild: true)
    let model = AppModel()
    model.games = [game]
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 900), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: LaunchOptionsEditor(game: game, followed: nil).environment(model))
    window.contentView?.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(300))

    func textView(in view: NSView) -> NSTextView? {
        (view as? NSTextView) ?? view.subviews.lazy.compactMap { textView(in: $0) }.first
    }
    let box = try #require(window.contentView.flatMap { textView(in: $0) })
    box.insertText("UNWINE_TEST=1", replacementRange: NSRange(location: 0, length: 0))
    try await Task.sleep(for: .milliseconds(200))
    #expect(model.launchOptions(for: game.id).extraSettings.isEmpty)        // typed text waits for Save

    NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: NSApp)
    #expect(model.launchOptions(for: game.id).extraSettings == "UNWINE_TEST=1")
}
