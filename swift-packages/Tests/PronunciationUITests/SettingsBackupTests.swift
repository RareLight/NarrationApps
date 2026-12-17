import Foundation
import NarrationCore
import Pronunciation
import Testing
@testable import PronunciationUI

private struct Preferences: BackupPreferences, Equatable {
    static let application = SettingsApplication.libro
    var textSizePercent = 130
    var speech = SpeechSettings(model: .qwen3, voice: "Ryan", styleInstruction: "Read slowly.").switching(to: .kokoro)
    var validAppOptions = true
    var importDetails: String { "" }
}

private struct OtherPreferences: BackupPreferences {
    static let application = SettingsApplication.voiceRelay
    let speech: SpeechSettings
    let textSizePercent: Int
    let publishTranscripts: Bool
    var validAppOptions: Bool { true }
    var importDetails: String { "" }
}

struct SettingsBackupTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var store: PronunciationStore { .init(file: root.appendingPathComponent("shared/overrides.json")) }
    private var url: URL { root.appendingPathComponent("settings.json") }
    private let entries = [PronunciationEntry(word: "Mina", spelling: "mee nah", language: "en-GB",
                                              documentTitle: "The station", model: "kokoro", phonemes: "mˈiːnə")]

    private func export() throws {
        _ = try store.save(entries: entries, expectedRevision: nil)
        try SettingsBackup.export(Preferences(), store: store, to: url)
    }

    @Test @MainActor func restoresReviewedValuesAndRefreshesEditor() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try export()
        let editor = PronunciationEditor(store: store)
        _ = try store.save(entries: [], expectedRevision: store.load().revision)
        await editor.reload()
        let review = try SettingsImport<Preferences>(from: url, store: store)
        #expect(review.previous?.dictionary.entries.isEmpty == true)
        try Data("changed".utf8).write(to: url)
        var applied: Preferences?
        try await review.restore(settings: true, pronunciations: true, editor: editor) { applied = $0 }
        #expect(applied == Preferences())
        #expect(editor.entries == entries)
        #expect(try store.load().dictionary.entries == entries)
        #expect(!editor.dirty && !editor.saving)
    }

    @Test @MainActor func selectiveAndCrossAppRestore() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try export()
        let editor = PronunciationEditor(store: store)
        _ = try store.save(entries: [], expectedRevision: store.load().revision)
        let review = try SettingsImport<Preferences>(from: url, store: store)
        var applied: Preferences?
        try await review.restore(settings: true, pronunciations: false, editor: editor) { applied = $0 }
        #expect(applied == Preferences())
        #expect(try store.load().dictionary.entries.isEmpty)
        let other = try SettingsImport<OtherPreferences>(from: url, store: store)
        #expect(other.backup.preferences == nil)
        try await other.restore(settings: true, pronunciations: true, editor: editor) { _ in Issue.record("Foreign settings applied") }
        #expect(try store.load().dictionary.entries == entries)
    }

    @Test @MainActor func rejectsStaleImportAndUnfinishedEditsBeforeApplyingSettings() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try export()
        let editor = PronunciationEditor(store: store)
        let review = try SettingsImport<Preferences>(from: url, store: store)
        _ = try store.save(entries: [], expectedRevision: try #require(review.previous).revision)
        await #expect(throws: PronunciationError.conflict) {
            try await review.restore(settings: true, pronunciations: true, editor: editor) { _ in Issue.record("Applied on conflict") }
        }
        await editor.reload()
        let next = try SettingsImport<Preferences>(from: url, store: store)
        _ = editor.add(word: "Unfinished")
        await #expect(throws: SettingsBackupError.self) {
            try await next.restore(settings: true, pronunciations: true, editor: editor) { _ in Issue.record("Overwrote draft") }
        }
        #expect(editor.dirty && editor.entries.first?.word == "Unfinished")
        #expect(try store.load().dictionary.entries.isEmpty)
        await editor.reload(discardChanges: true)
    }

    @Test @MainActor func damagedLocalDictionaryAllowsOnlySameAppSettings() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try export()
        let editor = PronunciationEditor(store: store)
        for damaged in [Data("broken".utf8), Data(#"{"version":99,"entries":[]}"#.utf8), Data(repeating: 32, count: 1_048_577)] {
            try damaged.write(to: store.file)
            let review = try SettingsImport<Preferences>(from: url, store: store)
            var applied: Preferences?
            await #expect(throws: SettingsBackupError.self) {
                try await review.restore(settings: true, pronunciations: true, editor: editor) { _ in Issue.record("Unsafe restore") }
            }
            try await review.restore(settings: true, pronunciations: false, editor: editor) { applied = $0 }
            #expect(applied == Preferences())
            #expect(throws: SettingsBackupError.self) { try SettingsImport<OtherPreferences>(from: url, store: store) }
            #expect(try Data(contentsOf: store.file) == damaged)
        }
        try FileManager.default.removeItem(at: store.file)
        let missing = try SettingsImport<OtherPreferences>(from: url, store: store)
        try await missing.restore(settings: false, pronunciations: true, editor: editor) { _ in Issue.record("Cross-app settings") }
        #expect(try store.load().dictionary.entries == entries)
    }

    @Test func rejectsInvalidBackupsWithoutTouchingStore() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try export()
        let data = try Data(contentsOf: url)
        let file = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let settings = try #require(file["preferences"] as? [String: Any])
        var speech = try #require(settings["speech"] as? [String: Any])
        speech["savedChoices"] = ["kokoro": ["voice": "unavailable", "speed": 1]]
        let rows = try #require(file["pronunciations"] as? [Any])
        let invalid: [[String: Any]] = [
            ["version": 99], ["application": "unknown"], ["pronunciations": rows + rows],
            ["preferences": settings.merging(["textSizePercent": 79]) { _, new in new }],
            ["preferences": settings.merging(["speech": speech]) { _, new in new }],
            ["preferences": settings.merging(["validAppOptions": false]) { _, new in new }]
        ]
        for change in invalid {
            try JSONSerialization.data(withJSONObject: file.merging(change) { _, new in new }).write(to: url)
            #expect(throws: (any Error).self) { try SettingsImport<Preferences>(from: url, store: store) }
        }
        for bytes in [Data("broken".utf8), data + Data(repeating: 32, count: 2_097_152)] {
            try bytes.write(to: url)
            #expect(throws: SettingsBackupError.self) { try SettingsImport<Preferences>(from: url, store: store) }
        }
        #expect(throws: SettingsBackupError.self) { try SettingsBackup.export(Preferences(), store: store, to: store.file) }
        #expect(try store.load().dictionary.entries == entries)
    }

    @Test func rejectsLibroOnlyVoiceInVoiceRelay() throws {
        let settings = OtherPreferences(speech: .init(model: .soprano, voice: "soprano"),
                                        textSizePercent: 100, publishTranscripts: true)
        #expect(throws: SettingsBackupError.self) { try SettingsBackup(preferences: settings, snapshot: store.load()) }
    }
}
