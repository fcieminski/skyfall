import AppKit
import SkyfallL10n
import SkyfallSession

// ---------------------------------------------------------------------------
// LaunchNotice — say what Skyfall will use, and wait for Start, before it runs
//
// Skyfall reads the screen and acts in other apps. Someone who wants to be
// sure that this happens only when they meant to start it turns the notice on
// (Settings › General › Startup). Then every start, by the person, at login,
// when macOS reopens the apps after a restart, or by another program, first
// says what Skyfall is about to use and does nothing until Start is chosen:
// nothing watches the keyboard and the mouse, nothing listens, nothing reads
// the screen. Quit ends it.
//
// Start takes a click. Return does not choose it: the notice can come up
// under the hands of someone who is typing somewhere else.
// ---------------------------------------------------------------------------

enum LaunchNotice {
    static let key = "skyfall.asksAtLaunch"

    /// Off until the person turns it on.
    static func isOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key)
    }

    /// What the notice says about the microphone, as it is set right now.
    static func microphoneKey(_ voice: VoiceSettings = VoiceSettings()) -> String {
        guard voice.voiceInput else { return "launch.mic.off" }
        switch voice.activation {
        case .handsFree: return "launch.mic.handsFree"
        case .wakePhrase: return "launch.mic.wakePhrase"
        case .holdToTalk: return "launch.mic.holdToTalk"
        }
    }

    /// The screen and the apps, then the microphone, then that nothing has
    /// begun yet.
    static func text(l10n: L10n, voice: VoiceSettings = VoiceSettings()) -> String {
        ["launch.uses", microphoneKey(voice), "launch.waits"]
            .map { l10n.string($0, table: .app) }
            .joined(separator: "\n\n")
    }

    /// true for Start. Nothing of Skyfall runs while this waits.
    @MainActor
    static func confirms(l10n: L10n) -> Bool {
        let alert = NSAlert()
        alert.messageText = l10n.string("launch.title", table: .app)
        alert.informativeText = text(l10n: l10n)
        let start = alert.addButton(withTitle: l10n.string("launch.start", table: .app))
        start.keyEquivalent = ""
        let quit = alert.addButton(withTitle: l10n.string("menu.quit", table: .app))
        quit.keyEquivalent = "\u{1b}"
        // A menu-bar app has no window the notice would come up in front of.
        NSApp.activate(ignoringOtherApps: true)
        alert.window.level = .floating
        return alert.runModal() == .alertFirstButtonReturn
    }
}
