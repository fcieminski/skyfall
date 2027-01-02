import Foundation
import SkyfallL10n
import SkyfallSession
import Testing
@testable import SkyfallApp

@Suite struct LaunchNoticeTests {
    private func scratch() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: NSTemporaryDirectory() + "skyfall.launch.\(UUID().uuidString)"))
    }

    @Test("The notice is off until the person turns it on")
    func offByDefault() throws {
        let defaults = try scratch()
        #expect(!LaunchNotice.isOn(defaults))
        defaults.set(true, forKey: LaunchNotice.key)
        #expect(LaunchNotice.isOn(defaults))
        defaults.set(false, forKey: LaunchNotice.key)
        #expect(!LaunchNotice.isOn(defaults))
    }

    @Test("It says about the microphone what is set: off, always on, after the phrase, or while a key is held")
    func microphone() throws {
        let voice = VoiceSettings(defaults: try scratch())
        // Voice is on and hears everything until someone chooses otherwise.
        #expect(LaunchNotice.microphoneKey(voice) == "launch.mic.handsFree")
        voice.activation = .wakePhrase
        #expect(LaunchNotice.microphoneKey(voice) == "launch.mic.wakePhrase")
        voice.activation = .holdToTalk
        #expect(LaunchNotice.microphoneKey(voice) == "launch.mic.holdToTalk")
        // Off wins over how it would be woken.
        voice.voiceInput = false
        #expect(LaunchNotice.microphoneKey(voice) == "launch.mic.off")
    }

    @Test("The notice names the screen and the apps, the microphone, and that nothing has begun", arguments: UILanguage.available)
    func text(language: UILanguage) throws {
        let l10n = L10n(language: language)
        let voice = VoiceSettings(defaults: try scratch())
        voice.activation = .holdToTalk
        let parts = LaunchNotice.text(l10n: l10n, voice: voice).components(separatedBy: "\n\n")
        #expect(parts == [
            l10n.string("launch.uses", table: .app),
            l10n.string("launch.mic.holdToTalk", table: .app),
            l10n.string("launch.waits", table: .app),
        ])
        // Every line is written in this language: a missing one comes back as its key.
        for key in ["launch.title", "launch.start", "launch.uses", "launch.waits", "launch.mic.off",
                    "launch.mic.handsFree", "launch.mic.wakePhrase", "launch.mic.holdToTalk"] {
            let line = l10n.string(key, table: .app)
            #expect(!line.isEmpty && line != key)
        }
        for key in ["startup.ask", "startup.ask.detail"] {
            let line = l10n.string(key, table: .settings)
            #expect(!line.isEmpty && line != key)
        }
    }
}
