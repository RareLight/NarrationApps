import AppKit
import AppPresentation
import Pronunciation
import SwiftUI
import UniformTypeIdentifiers

public struct SettingsBackupSection<Preferences: BackupPreferences>: View {
    private let preferences: Preferences
    private let editor: PronunciationEditor
    private let canImport: () -> Bool
    private let apply: (Preferences) -> Void
    @State private var choosingFile = false
    @State private var review: SettingsImport<Preferences>?
    @State private var working = false
    @State private var status: String?
    @State private var failure: String?

    public init(preferences: Preferences, editor: PronunciationEditor,
                canImport: @escaping () -> Bool, apply: @escaping (Preferences) -> Void) {
        self.preferences = preferences
        self.editor = editor
        self.canImport = canImport
        self.apply = apply
    }

    public var body: some View {
        Section {
            ViewThatFits(in: .horizontal) {
                HStack { actions }.fixedSize()
                VStack(alignment: .leading) { actions }
            }
            .disabled(working || editor.store == nil || editor.dirty || editor.saving)
            if working { ProgressView().controlSize(.small).accessibilityLabel("Transferring settings") }
            if editor.dirty && !editor.saving {
                Text("Finish or reload pending edits in Pronunciation first.").foregroundStyle(.secondary)
            }
            if let status { Text(status).foregroundStyle(.secondary) }
            if let failure { Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
        } header: {
            SettingsSectionHeader(title: "Backup & Restore Settings",
                explanation: "Export this app’s preferences and the saved dictionary shared by both apps. Keep the JSON private. It may include names, document titles and voice instructions. Folders, models, recordings, credentials, Publishing, VoiceServer and login settings stay on this Mac.")
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.json]) { result in
            transfer { store in
                let url = try result.get()
                review = try await Task.detached { try SettingsImport<Preferences>(from: url, store: store) }.value
            }
        }
        .sheet(item: $review) { item in
            SettingsImportReview(item: item, canImport: canImport()) { settings, pronunciations in
                review = nil
                transfer { _ in
                    guard canImport() else { throw SettingsBackupError.busy }
                    try await item.restore(settings: settings, pronunciations: pronunciations, editor: editor, apply: apply)
                    status = settings && pronunciations ? "Imported settings and shared pronunciations."
                        : settings ? "Imported settings." : "Imported shared pronunciations."
                }
            }
        }
    }

    @ViewBuilder private var actions: some View {
        Button("Export JSON…", action: chooseDestination)
        Button("Import JSON…") { choosingFile = true }
            .disabled(!canImport())
            .help(canImport() ? "Review a settings backup before importing." : SettingsBackupError.busy.localizedDescription)
    }

    private func chooseDestination() {
        guard let window = NSApp.keyWindow else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.directoryURL = .downloadsDirectory
        panel.nameFieldStringValue = "\(Preferences.application.rawValue) Settings.json"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            transfer { store in
                let settings = preferences
                try await Task.detached { try SettingsBackup.export(settings, store: store, to: url) }.value
                status = "Exported settings and shared pronunciations."
            }
        }
    }

    private func transfer(_ operation: @escaping @MainActor (PronunciationStore) async throws -> Void) {
        guard let store = editor.store, !working else { return }
        working = true
        status = nil
        failure = nil
        Task {
            defer { working = false }
            do { try await operation(store) }
            catch CocoaError.userCancelled { }
            catch { failure = error.localizedDescription }
        }
    }
}

private struct SettingsImportReview<Preferences: BackupPreferences>: View {
    let item: SettingsImport<Preferences>
    let canImport: Bool
    let confirm: (Bool, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var settings = true
    @State private var pronunciations = true

    private var includesPronunciations: Bool { pronunciations && item.previous != nil }
    private var includesSettings: Bool { settings && item.backup.preferences != nil }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let preferences = item.backup.preferences {
                Toggle("Replace \(Preferences.application.rawValue) settings", isOn: $settings)
                Text(preferences.importDetails).foregroundStyle(.secondary)
                if preferences.speech.retainReview == true {
                    Text("Audio chunks will be kept for narration review.")
                }
                if preferences.speech.voice.hasPrefix("reference:") {
                    Text("The selected reference recording must already be on this Mac.")
                }
            } else {
                Text("Only the shared pronunciations can be imported from the other app.")
            }
            if let previous = item.previous {
                Toggle("Replace shared pronunciations", isOn: $pronunciations)
                Text("Both apps share this dictionary. Importing replaces all \(previous.dictionary.entries.count) saved entries with \(item.backup.pronunciations.count) entries from the file.")
                    .foregroundStyle(.secondary)
            } else {
                Toggle("Replace shared pronunciations", isOn: .constant(false)).disabled(true)
                Text("The saved dictionary could not be read. You can import settings and leave shared pronunciations untouched.")
                    .foregroundStyle(.secondary)
            }
            if !canImport { Text(SettingsBackupError.busy.localizedDescription) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Import from \(item.backup.application.rawValue)").appFont(.headline)
            ViewThatFits(in: .vertical) {
                choices
                ScrollView { choices }.frame(height: 400)
            }
            .frame(maxHeight: 400)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Import", role: .destructive) { confirm(includesSettings, includesPronunciations) }
                    .disabled(!canImport || (!includesPronunciations && !includesSettings))
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}
