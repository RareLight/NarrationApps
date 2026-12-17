import AppPresentation
import Foundation
import NarrationCore
import NativeSpeech
import Pronunciation

public enum SettingsApplication: String, Codable, Sendable {
    case libro = "Libro", voiceRelay = "VoiceRelay"
}

/// The app supplies an explicit allowlist. Never serialize a defaults domain.
public protocol BackupPreferences: Codable, Sendable {
    static var application: SettingsApplication { get }
    var textSizePercent: Int { get }
    var speech: SpeechSettings { get }
    var validAppOptions: Bool { get }
    var importDetails: String { get }
}

enum SettingsBackupError: LocalizedError {
    case invalidFile, unsupportedVersion, invalidSettings, editing, protectedFile, busy, unreadableDictionary

    var errorDescription: String? {
        switch self {
        case .invalidFile: "Choose a Libro or VoiceRelay settings backup in JSON format, up to 2 MiB."
        case .unsupportedVersion: "This backup version is unsupported. Try a newer version of the app."
        case .invalidSettings: "The backup contains unsupported settings. Check the voice, speed and other preferences."
        case .editing: "Save your pronunciation edits or reload the dictionary before continuing."
        case .protectedFile: "Choose a location outside the shared pronunciation folder."
        case .unreadableDictionary: "The saved pronunciation dictionary could not be read. It must be readable before replacing shared pronunciations."
        case .busy: "Wait for processing, model setup or maintenance to finish before importing."
        }
    }
}

struct SettingsBackup<Preferences: BackupPreferences>: Codable, Sendable {
    private static var maximumBytes: Int { 2 * 1_048_576 }
    private let version: Int
    let application: SettingsApplication
    let preferences: Preferences?
    let pronunciations: [PronunciationEntry]

    init(preferences: Preferences, snapshot: PronunciationSnapshot) throws {
        version = 1
        application = Preferences.application
        self.preferences = preferences
        pronunciations = snapshot.dictionary.entries
        try Self.validate(preferences)
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(Int.self, forKey: .version)
        guard version == 1 else { throw SettingsBackupError.unsupportedVersion }
        application = try values.decode(SettingsApplication.self, forKey: .application)
        // Only the owning app can interpret its preferences.
        if application == Preferences.application {
            let settings = try values.decode(Preferences.self, forKey: .preferences)
            try Self.validate(settings)
            preferences = settings
        } else {
            _ = try values.nestedContainer(keyedBy: CodingKeys.self, forKey: .preferences)
            preferences = nil
        }
        let entries = try values.decode([PronunciationEntry].self, forKey: .pronunciations)
        pronunciations = try PronunciationDictionary(entries: entries).entries
    }

    private static func validate(_ preferences: Preferences) throws {
        func supported(_ selection: SpeechSettings) -> Bool {
            (Preferences.application == .libro || selection.model != .soprano)
                && NativePrimaryCatalog.validates(selection)
                && SpeechSpeedPolicy.contains(Double(selection.speed))
        }
        guard preferences.validAppOptions,
              AppTextSize(percent: preferences.textSizePercent).percent == preferences.textSizePercent,
              supported(preferences.speech) else { throw SettingsBackupError.invalidSettings }
        for (key, choice) in preferences.speech.savedChoices ?? [:] {
            guard let model = SpeechModel(rawValue: key),
                  supported(.init(model: model, voice: choice.voice, speed: choice.speed,
                                  language: choice.language, styleInstruction: choice.style))
            else { throw SettingsBackupError.invalidSettings }
        }
    }

    static func read(from url: URL) throws -> Self {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        else { throw SettingsBackupError.invalidFile }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: maximumBytes + 1), data.count <= maximumBytes
        else { throw SettingsBackupError.invalidFile }
        do { return try JSONDecoder().decode(Self.self, from: data) }
        catch is DecodingError { throw SettingsBackupError.invalidFile }
    }

    static func export(_ preferences: Preferences, store: PronunciationStore, to url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard url.deletingLastPathComponent().resolvingSymlinksInPath().path !=
                store.file.deletingLastPathComponent().resolvingSymlinksInPath().path
        else { throw SettingsBackupError.protectedFile }
        let backup = try Self(preferences: preferences, snapshot: store.load())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(backup)
        guard data.count <= maximumBytes else { throw SettingsBackupError.invalidFile }
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

/// Keep the reviewed bytes and the revision the user agreed to replace.
struct SettingsImport<Preferences: BackupPreferences>: Identifiable, Sendable {
    let id = UUID()
    let backup: SettingsBackup<Preferences>
    let previous: PronunciationSnapshot?

    init(from url: URL, store: PronunciationStore) throws {
        backup = try SettingsBackup.read(from: url)
        // A missing file loads as an empty snapshot with a nil revision.
        // A failed read must never authorize a replacement, even if the file disappears.
        previous = try? store.load()
        if previous == nil && backup.preferences == nil { throw SettingsBackupError.unreadableDictionary }
    }

    @MainActor
    func restore(settings: Bool, pronunciations: Bool, editor: PronunciationEditor,
                 apply: (Preferences) -> Void) async throws {
        // Complete the fallible, revision-checked write before changing app defaults.
        guard !editor.dirty, !editor.saving else { throw SettingsBackupError.editing }
        if pronunciations {
            guard let previous else { throw SettingsBackupError.unreadableDictionary }
            try await editor.replace(with: backup.pronunciations, expectedRevision: previous.revision)
        }
        if settings, let preferences = backup.preferences { apply(preferences) }
    }
}
