import Foundation
import Testing
import NarrationCore
import NarrationUI
import ProcessingPipeline
@testable import VoiceRelayCore
@testable import VoiceRelayApp

private final class RuntimeCheckProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var calls: Int { lock.withLock { count } }
    func next() -> Int { lock.withLock { count += 1; return count } }
}

@Test @MainActor func automaticWaitingPreservesProgressAndRejectsLateScopeAndRunEvents() async throws {
    let model = AppModel(preview: true)
    model.running = true
    model.progress = PipelineProgress(stage: .synthesizing, completedChunks: 2, totalChunks: 5)
    model.batchProgress = QueueBatchProgress(stage: .synthesizing, completedChunks: 2, totalChunks: 5,
        completedArticles: 0, totalArticles: 1, currentArticleIndex: 1)
    let originalProgress = model.batchProgress, fraction = model.processingFraction
    let source = UUID(), other = UUID(), token = model.progressID
    model.recordWorkStatus(article: "article", event: .init(source: source, sequence: 1, reason: .api), token: token)
    #expect(model.speechWaitingLabel == "Waiting for VoiceServer" && model.processingStatusLine == "Waiting for VoiceServer")
    #expect(model.batchProgress == originalProgress && model.processingFraction == fraction)
    #expect(model.error == nil && !model.cancelling)
    model.recordWorkStatus(article: "article", event: .init(source: other, sequence: 1, reason: nil), token: token)
    #expect(model.speechWaitingLabel == "Waiting for VoiceServer")
    model.recordWorkStatus(article: "article", event: .init(source: source, sequence: 3, reason: nil), token: token)
    model.recordWorkStatus(article: "article", event: .init(source: source, sequence: 2, reason: .api), token: token)
    #expect(model.speechWaitingLabel == nil && model.batchProgress == originalProgress)
    model.recordWorkStatus(article: "article", event: .init(source: source, sequence: 4, reason: .api), token: UUID())
    #expect(model.speechWaitingLabel == nil)
    let complete = model.queueHandler
    complete(.init(id: "article", title: "Synthetic", state: .completed, attempts: 1))
    #expect(await awaitCondition { model.completedQueueIDs.contains("article") })
    model.recordWorkStatus(article: "article", event: .init(source: source, sequence: 5, reason: .api), token: token)
    #expect(model.workStatusStates["article"] == nil && model.speechWaitingLabel == nil)
    await model.shutdown()
}

@Test @MainActor func coordinatedAppQuitJoinsPlatformLeaseAndClosesWorkerOwner() async throws {
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("relay-host-quit-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    let owner = try SpeechWorkCoordinator(owner: .voiceRelay,
        configuration: .init(executable: URL(fileURLWithPath: "/synthetic/unused-worker"), inferenceLeaseFile: root.appendingPathComponent("inference.lock")),
        root: root.appendingPathComponent("admission"))
    let model = AppModel(preview: true, speechWorkCoordinator: owner)
    #expect(model.speechWorkCoordinator === owner)
    var lease: InferenceLease? = try await owner.hostAdmission.withContext { try await InferenceLease.acquire() }
    var finished = false
    let quit = Task { await model.shutdown(); finished = true }
    #expect(await awaitCondition { model.stopping })
    #expect(!finished)
    lease = nil; withExtendedLifetime(lease) {}
    await quit.value
    #expect(finished)
    do {
        _ = try await owner.hostAdmission.withContext { try await InferenceLease.acquire() }
        Issue.record("Quit accepted new host work")
    } catch is CancellationError {}
    do {
        _ = try await owner.openJob(identity: .init(batch: UUID(), job: UUID()), settings: .init(), workspace: root, rank: .api)
        Issue.record("Quit accepted new speech work")
    } catch {}
}

@Test @MainActor func safariSourceDefaultsWithoutOverridingChosenOrIsolatedSources() async throws {
    let suite = "voicerelay-source-default-\(UUID())", defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let probe = RuntimeCheckProbe()
    let fresh = SourceReviewModel(defaults: defaults, snapshotReader: { _ in
        _ = probe.next(); throw RelayError.storage("No source read was expected.")
    })
    #expect(fresh.plist == FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Safari/Bookmarks.plist"))
    let chosen = URL(fileURLWithPath: "/synthetic/Alternate.plist")
    defaults.set(chosen.path, forKey: "readingListSource")
    let saved = SourceReviewModel(defaults: defaults, snapshotReader: { _ in
        _ = probe.next(); throw RelayError.storage("No source read was expected.")
    })
    #expect(saved.plist == chosen)
    #expect(SourceReviewModel(preview: true, defaults: defaults).plist == nil)
    #expect(SourceReviewModel(stateRoot: URL(fileURLWithPath: "/synthetic/state"), defaults: defaults).plist == nil)
    #expect(SourceReviewModel.preferredPlist(savedPath: " ", home: URL(fileURLWithPath: "/synthetic/home")).path == "/synthetic/home/Library/Safari/Bookmarks.plist")
    #expect(probe.calls == 0)
    await fresh.stop(); await saved.stop()
}

@Test @MainActor func readingListPickerStartsAtSafariOrTheSelectedSourceWithoutOpeningAWindow() {
    let model = SourceReviewModel(preview: true)
    let expected = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Safari/Bookmarks.plist")
    #expect(model.sourcePickerURL == expected)
    #expect(model.sourcePickerURL.deletingLastPathComponent().path.hasSuffix("/Library/Safari"))
    #expect(model.sourcePickerURL.lastPathComponent == "Bookmarks.plist")
    let selected = URL(fileURLWithPath: "/synthetic/ReadingLists/Alternate.plist")
    model.plist = selected
    #expect(model.sourcePickerURL == selected)
    model.selectPlist() // Inert models never present a panel or read the file.
    #expect(model.plist == selected && !model.busy)
}

@Test @MainActor func runtimeControlsIgnoreBackgroundPublishingAndMetadataButBlockOwnedSpeech() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("voicerelay-runtime-controls-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "voicerelay-runtime-controls-\(UUID())", defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let probe = RuntimeCheckProbe()
    let model = AppModel(storage: betaAppStorage(root, "state"), defaults: defaults,
        runtimeSetup: { _, _, _, _ in _ = probe.next() }, runtimeInstalled: { _ in true })
    model.debugLoggingEnabled = true
    #expect(model.runtimeTestResult == .untested && model.canManageSpeechRuntime)
    model.deliveryBusy = true; model.deliveryTesting = true; model.deliveryCredentialBusy = true
    model.sourceReview.busy = true
    model.pendingAdds = ["one": "Preparing"]
    model.queueMutationBusy = true; model.audioMutationBusy = true
    #expect(!model.canManageLibrary && model.canManageSpeechRuntime)
    model.startSpeechSetupValidation()
    #expect(model.speechSetupValidation.hasOwnedWork && !model.canManageSpeechRuntime)
    model.checkSpeechRuntime() // A repeat request revalidates through the same lifecycle.
    await model.waitForRuntimeSetup()
    #expect(probe.calls == 1 && model.runtimeTestResult == .success && !model.runtimeBusy)
    #expect(model.canManageSpeechRuntime)
    #expect(!model.deliveryDebugLog.text.contains(root.path))
    model.running = true; model.processingSpeech = true
    #expect(!model.canManageSpeechRuntime && model.runtimeControlDisabledReason?.contains("Stop audio") == true)
    model.installSpeechRuntime(); model.checkSpeechRuntime()
    #expect(probe.calls == 1)
    model.running = false; model.processingSpeech = false; model.cancelling = true
    #expect(!model.canManageSpeechRuntime)
    model.cancelling = false; model.libraryMaintenanceBusy = true
    #expect(!model.canManageSpeechRuntime)
    model.libraryMaintenanceBusy = false
    model.deliveryBusy = false; model.deliveryTesting = false; model.deliveryCredentialBusy = false
    model.sourceReview.busy = false
    model.pendingAdds = [:]; model.queueMutationBusy = false; model.audioMutationBusy = false
    await model.shutdown()
    #expect(!model.canManageSpeechRuntime && !FileManager.default.fileExists(atPath: root.path))
}

@Test @MainActor func runtimeVerificationFailureRetriesAndCancellationPreservesAvailability() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("voicerelay-runtime-result-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "voicerelay-runtime-result-\(UUID())", defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let probe = RuntimeCheckProbe()
    let model = AppModel(storage: betaAppStorage(root, "state"), defaults: defaults, runtimeSetup: { _, _, _, _ in
        if probe.next() == 1 { throw RelayError.setup("Synthetic verification failure") }
    }, runtimeInstalled: { _ in true })
    model.startSpeechSetupValidation()
    model.checkSpeechRuntime(); await model.waitForRuntimeSetup()
    #expect(model.runtimeTestResult == .failure("Synthetic verification failure"))
    #expect(probe.calls == 1)
    #expect(!model.speechRuntimeAvailable && model.canManageSpeechRuntime)
    _ = SpeechModelSettingsHeader(status: model.speechSetupStatus, validating: model.speechSetupValidating,
        canRepair: model.canManageSpeechRuntime, repair: model.installSpeechRuntime, explanation: "Synthetic.").body
    model.checkSpeechRuntime(); await model.waitForRuntimeSetup()
    #expect(model.runtimeTestResult == .success && model.speechRuntimeAvailable)
    #expect(probe.calls == 2) // An explicit retry performs exactly one new verification.
    let cancelledProbe = RuntimeCheckProbe()
    let cancelled = AppModel(storage: betaAppStorage(root, "other"), defaults: defaults, runtimeSetup: { _, _, _, _ in
        _ = cancelledProbe.next(); throw CancellationError()
    }, runtimeInstalled: { _ in true })
    cancelled.startSpeechSetupValidation()
    cancelled.checkSpeechRuntime(); await cancelled.waitForRuntimeSetup()
    #expect(cancelled.runtimeTestResult == .untested && !cancelled.speechRuntimeAvailable && cancelled.canManageSpeechRuntime)
    #expect(cancelledProbe.calls == 1)
    _ = SpeechModelSettingsHeader(status: cancelled.speechSetupStatus, validating: false,
        canRepair: true, repair: {}, explanation: "Synthetic.").body
    await model.shutdown(); await cancelled.shutdown()
    #expect(!FileManager.default.fileExists(atPath: root.path))
}

@Test @MainActor func automaticValidationFollowsSelectionAndDefersBehindSpeech() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("voicerelay-autoval-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "voicerelay-autoval-\(UUID())", defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let probe = SetupProgressProbe()
    let model = AppModel(storage: betaAppStorage(root, "state"), defaults: defaults,
        runtimeSetup: probe.run, runtimeInstalled: { _ in true })
    model.startSpeechSetupValidation()
    probe.finish()
    #expect(await awaitCondition { model.speechSetupValidation.result == .ready })
    #expect(probe.calls == 1 && model.runtimeTestResult == .success && model.speechRuntimeAvailable)
    model.preferences.modelSelection.voice = "reference:synthetic"
    probe.finish()
    #expect(await awaitCondition { model.speechSetupValidation.result == .ready && probe.calls == 2 })
    #expect(probe.captured.last?.settings.voice == "reference:synthetic")
    model.running = true
    model.preferences.modelSelection.language = "German"
    try await Task.sleep(for: .milliseconds(50))
    #expect(probe.calls == 2)
    model.running = false
    probe.finish()
    #expect(await awaitCondition { probe.calls == 3 && model.speechSetupValidation.result == .ready })
    #expect(probe.captured.last?.settings.effectiveLanguage == "German")
    await model.shutdown()
    try await Task.sleep(for: .milliseconds(50))
    #expect(probe.calls == 3)
}

@Test @MainActor func speechSetupActivationRevalidatesReadyAndRepairFinishesOnce() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("voicerelay-activate-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "voicerelay-activate-\(UUID())", defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let probe = SetupProgressProbe()
    let model = AppModel(storage: betaAppStorage(root, "state"), defaults: defaults,
        runtimeSetup: probe.run, runtimeInstalled: { _ in true })
    model.startSpeechSetupValidation()
    probe.finish()
    #expect(await awaitCondition { model.speechSetupValidation.result == .ready })
    #expect(probe.calls == 1)
    model.speechSetupDidBecomeActive()
    probe.finish()
    #expect(await awaitCondition { probe.calls == 2 && model.speechSetupValidation.result == .ready })
    let calls = probe.calls
    model.installSpeechRuntime()
    probe.finish()
    #expect(await awaitCondition { model.runtimeTestResult == .success })
    #expect(await awaitCondition { probe.calls == calls + 1 })
    try await Task.sleep(for: .milliseconds(50))
    #expect(probe.calls == calls + 1 && model.speechSetupValidation.result == .ready)
    await model.shutdown()
}

@Test @MainActor func heldValidationBlocksGenerationPreviewAndStorageControl() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("voicerelay-heldval-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "voicerelay-heldval-\(UUID())", defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let probe = SetupProgressProbe()
    let model = AppModel(storage: betaAppStorage(root, "state"), defaults: defaults,
        runtimeSetup: probe.run, runtimeInstalled: { _ in true })
    model.startSpeechSetupValidation()
    #expect(await awaitCondition { model.speechSetupValidation.hasOwnedWork })
    #expect(model.speechSetupValidating && !model.canGenerateAudio && model.pronunciationConfiguration == nil)
    #expect(model.runtimeControlDisabledReason != nil)
    probe.finish()
    #expect(await awaitCondition { !model.speechSetupValidation.hasOwnedWork && model.speechSetupValidation.result == .ready })
    #expect(!model.speechSetupValidating && model.canManageSpeechRuntime && model.speechRuntimeAvailable)
    await model.shutdown()
}

@Test @MainActor func staleInstallOutcomeNeverStampsASwitchedSelection() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("voicerelay-staleinstall-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "voicerelay-staleinstall-\(UUID())", defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let probe = SetupProgressProbe()
    let model = AppModel(storage: betaAppStorage(root, "state"), defaults: defaults,
        runtimeSetup: probe.run, runtimeInstalled: { _ in true })
    model.startSpeechSetupValidation()
    probe.finish()
    #expect(await awaitCondition { model.speechSetupValidation.result == .ready })
    let firstRoot = model.runtimeProject
    model.installSpeechRuntime()
    #expect(await awaitCondition { probe.calls == 2 })
    let second = root.appendingPathComponent("other-root")
    model.runtimeProject = second
    model.preferences.modelSelection = .init(model: .chatterbox, voice: "reference:other")
    probe.finish()
    #expect(await awaitCondition { !model.runtimeBusy })
    #expect(model.runtimeProject == second)
    #expect(model.runtimeTestResult != .success || model.speechSetupValidation.target?.settings.model == .chatterbox)
    probe.finish()
    #expect(await awaitCondition { model.speechSetupValidation.result == .ready })
    #expect(model.speechSetupValidation.target?.settings.model == .chatterbox)
    #expect(probe.captured.contains { !$0.install && $0.settings.model == .chatterbox && $0.root == second })
    await model.shutdown()
    #expect(model.runtimeProject != firstRoot || probe.captured.count > 2)
}

private final class SetupProgressProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var installed = false
    private var requests: [(install: Bool, root: URL, settings: SpeechSettings, report: @Sendable (ModelPreparationProgress) -> Void)] = []
    private var outcome: (any Error)?
    private let gate = DispatchSemaphore(value: 0)
    var available: Bool { lock.withLock { installed } }
    var calls: Int { lock.withLock { requests.count } }
    var captured: [(install: Bool, root: URL, settings: SpeechSettings)] {
        lock.withLock { requests.map { ($0.install, $0.root, $0.settings) } }
    }
    func setOutcome(_ error: (any Error)?) { lock.withLock { outcome = error } }
    func markUnavailable() { lock.withLock { installed = false } }
    func reporter(_ index: Int) -> (@Sendable (ModelPreparationProgress) -> Void)? {
        lock.withLock { requests.count > index ? requests[index].report : nil }
    }
    func run(install: Bool, root: URL, settings: SpeechSettings,
             report: @escaping @Sendable (ModelPreparationProgress) -> Void) throws {
        lock.withLock { requests.append((install, root, settings, report)) }
        gate.wait()
        if let outcome = lock.withLock({ outcome }) { throw outcome }
    }
    func emit(_ index: Int, _ value: ModelPreparationProgress) {
        lock.withLock { requests.count > index ? requests[index].report : nil }?(value)
    }
    func finish(installed: Bool = true) { lock.withLock { self.installed = installed }; gate.signal() }
}

@MainActor private func awaitCondition(_ timeout: TimeInterval = 10, _ condition: @MainActor () -> Bool) async -> Bool {
    let deadline = Date() + timeout
    while !condition() {
        if Date() > deadline { return false }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}

@Test @MainActor func modelFolderSelectionSupersedesAnOfflineCheck() async throws {
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        .appendingPathComponent("voicerelay-folder-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "voicerelay-folder-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let probe = SetupProgressProbe()
    let model = AppModel(storage: betaAppStorage(root, "state"), defaults: defaults,
        runtimeSetup: probe.run, runtimeInstalled: { _ in true })
    model.startSpeechSetupValidation()
    #expect(await awaitCondition { probe.calls == 1 })
    #expect(!model.canManageSpeechRuntime)
    #expect(model.canChooseModelStorage)
    let chosen = root.appendingPathComponent("Models")
    model.chooseModelStorage(.success(chosen))
    #expect(model.runtimeBusy)
    #expect(probe.calls == 1)
    probe.finish()
    #expect(await awaitCondition { probe.calls == 2 && !model.runtimeBusy })
    #expect(model.runtimeProject.path == chosen.path)
    #expect(defaults.string(forKey: "runtimeProject") == chosen.path)
    #expect(probe.captured.last?.root.path == chosen.path)
    #expect(FileManager.default.fileExists(atPath: chosen.appendingPathComponent(".narration-hub-cache-v1").path))
    probe.finish()
    await model.waitForRuntimeSetup()
    #expect(model.speechRuntimeAvailable && model.modelFolderError == nil)

    model.chooseModelStorage(.success(URL(fileURLWithPath: "/")))
    await model.waitForRuntimeSetup()
    #expect(model.modelFolderError != nil)
    #expect(model.runtimeProject.path == chosen.path && model.speechRuntimeAvailable)
    await model.shutdown()
}

@Test @MainActor func repairAndOfflineValidationKeepTypedSpeechErrorsVisible() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("voicerelay-setup-diagnostics-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "voicerelay-setup-diagnostics-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let offlineFailure = SpeechFailure(.workerExited, operation: .initialize)
    let repairFailure = SpeechFailure(.memoryLimit, operation: .initialize)
    let model = AppModel(storage: betaAppStorage(root, "state"), defaults: defaults, runtimeSetup: { install, _, _, _ in
        throw install ? repairFailure : offlineFailure
    }, runtimeInstalled: { _ in true })
    model.startSpeechSetupValidation()
    await model.waitForRuntimeSetup()
    #expect(model.speechSetupFailureDetail == offlineFailure.localizedDescription)
    #expect(model.canChooseModelStorage)
    model.installSpeechRuntime()
    await model.waitForRuntimeSetup()
    #expect(model.speechSetupFailureDetail == repairFailure.localizedDescription)
    #expect(model.canChooseModelStorage)
    await model.shutdown()
}

@Test @MainActor func setupProgressCapturesSelectedModelRootAndClearsAfterSetup() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("voicerelay-setup-progress-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "voicerelay-setup-progress-\(UUID())", defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let probe = SetupProgressProbe()
    defer { probe.finish() }
    let model = AppModel(storage: betaAppStorage(root, "state"), defaults: defaults,
        runtimeSetup: { install, root, settings, report in try probe.run(install: install, root: root, settings: settings, report: report) },
        runtimeInstalled: { _ in probe.available })
    defer { Task { await model.shutdown() } }
    let selected = URL(fileURLWithPath: "/synthetic/voicerelay-progress-models")
    model.runtimeProject = selected
    model.preferences.modelSelection = .init(model: .qwen3, voice: "Ryan")
    _ = SpeechSetupRequiredHeader(model: model.preferences.modelSelection.model,
        isPresented: model.speechSetupHeaderPresented, activity: nil, progress: model.runtimeSetupProgress,
        canDownload: model.canManageSpeechRuntime, download: { Issue.record("Header body must not download") },
        cancel: { Issue.record("Header body must not cancel") }).body
    _ = VoiceModelSettingsView(model: model).body
    _ = WorkspaceReadinessView(model: model).body
    #expect(probe.calls == 0 && model.speechSetupHeaderPresented)
    model.installSpeechRuntime(); model.installSpeechRuntime()
    #expect(await awaitCondition { probe.calls == 1 && model.runtimeBusy })
    let request = try #require(probe.captured.first)
    #expect(request.install && request.root == selected && request.settings.model == .qwen3 && request.settings.voice == "Ryan")
    probe.emit(0, .init(scope: .primary, phase: .downloading, completedBytes: 1_024, totalBytes: 2_048))
    #expect(await awaitCondition { model.runtimeSetupProgress?.phase == .downloading })
    #expect(model.runtimeSetupProgress?.completedBytes == 1_024 && model.runtimeSetupProgress?.scope == .primary)
    #expect(model.speechSetupHeaderPresented)
    probe.emit(0, .init(scope: .primary, phase: .checking, completedBytes: 0, totalBytes: 0))
    #expect(await awaitCondition { model.runtimeSetupProgress?.phase == .checking })
    probe.finish()
    await model.waitForRuntimeSetup()
    #expect(model.runtimeSetupProgress == nil && !model.runtimeBusy)
    #expect(!model.speechSetupHeaderPresented && model.speechRuntimeAvailable && model.runtimeTestResult == .success)
    probe.markUnavailable()
    model.installSpeechRuntime()
    #expect(await awaitCondition { probe.calls == 2 && model.runtimeSetupProgress == nil })
    probe.emit(0, .init(scope: .g2p, phase: .downloading, completedBytes: 9, totalBytes: 9))
    try? await Task.sleep(for: .milliseconds(50))
    #expect(model.runtimeSetupProgress == nil)
    probe.emit(1, .init(scope: .primary, phase: .validating, completedBytes: 0, totalBytes: 0))
    #expect(await awaitCondition { model.runtimeSetupProgress?.phase == .validating })
    probe.finish(installed: false)
    await model.waitForRuntimeSetup()
    #expect(model.runtimeSetupProgress == nil)
    model.preferences.modelSelection = .init(model: .orpheus, voice: "leah")
    #expect(model.speechSetupHeaderPresented && model.runtimeTestResult == .untested)
    await model.shutdown()
}

@Test @MainActor func setupProgressStaysNilOnFailureAndCancelAndNeverRevivesHeader() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("voicerelay-setup-failure-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "voicerelay-setup-failure-\(UUID())", defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let probe = SetupProgressProbe()
    defer { probe.finish(installed: false) }
    probe.setOutcome(RelayError.setup("Synthetic install failure"))
    let model = AppModel(storage: betaAppStorage(root, "state"), defaults: defaults,
        runtimeSetup: { install, root, settings, report in
            try probe.run(install: install, root: root, settings: settings, report: report)
        },
        runtimeInstalled: { _ in probe.available })
    defer { Task { await model.shutdown() } }
    model.installSpeechRuntime()
    #expect(await awaitCondition { probe.calls == 1 })
    probe.emit(0, .init(scope: .primary, phase: .downloading, completedBytes: 7, totalBytes: 70))
    #expect(await awaitCondition { model.runtimeSetupProgress?.phase == .downloading })
    probe.finish(installed: false)
    await model.waitForRuntimeSetup()
    #expect(model.runtimeSetupProgress == nil && !model.speechRuntimeAvailable && model.speechSetupHeaderPresented)
    #expect(model.speechSetupFailureDetail == "Synthetic install failure")
    probe.setOutcome(CancellationError())
    model.installSpeechRuntime()
    #expect(await awaitCondition { probe.calls == 2 })
    probe.finish(installed: false)
    await model.waitForRuntimeSetup()
    #expect(model.runtimeSetupProgress == nil && model.runtimeTestResult == .cancelled && model.speechSetupHeaderPresented)
    #expect(model.speechSetupFailureDetail == nil && model.canManageSpeechRuntime)
    await model.shutdown()
}

private func betaAppStorage(_ root: URL, _ tag: String) -> ManagedSpeechStorage {
    ManagedSpeechStorage(audioDirectory: root.appendingPathComponent("\(tag)-audio"),
        stateRoot: root.appendingPathComponent(tag), temporaryRoot: root.appendingPathComponent("\(tag)-scratch"), temporaryAudio: true)
}

@Test @MainActor func libraryBackupUIRoundTripDisablesAutomationAndPreservesPreferences() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("voicerelay-beta-app-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "voicerelay-beta-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let source = betaAppStorage(root, "source"), target = betaAppStorage(root, "target")
    let coordinator = FixtureCoordinator()
    let url = URL(string: "https://articles.example/one")!
    let html = String(decoding: try FixtureResource.html(), as: UTF8.self)
    _ = try await coordinator.reconcile(ReadingListSnapshot(entries: [ReadingListEntry(id: "one", safariID: nil,
        url: url, title: "Synthetic", addedAt: nil)], skippedEntries: 0), stateRoot: source.stateRoot)
    let item = try await coordinator.enqueueReadingList("one", storage: source, preferences: SpeechPreferences(), fetch: { _ in
        FetchedPage(originalURL: url, finalURL: url, bytes: Data(html.utf8), html: html, contentType: "text/html", encoding: "utf-8", fetchedAt: Date())
    })
    let model = AppModel(storage: source, defaults: defaults)
    let backup = root.appendingPathComponent("library.voicerelaybackup")
    model.backUpLibrary(to: backup)
    #expect(model.libraryMaintenanceBusy && !model.canGenerateAudio && !model.canManageLibrary)
    await model.waitForLibraryMaintenance()
    #expect(model.libraryBackupError == nil && model.libraryBackupStatus?.contains("1 articles") == true)
    _ = try await coordinator.reconcile(ReadingListSnapshot(entries: [ReadingListEntry(id: "old", safariID: nil,
        url: URL(string: "https://articles.example/old")!, title: "Old catalog", addedAt: nil)], skippedEntries: 0), stateRoot: target.stateRoot)
    let reader = RestoreReaderProbe()
    let restored = AppModel(storage: target, defaults: defaults, readingListReader: { _ in
        await reader.start()
        try await Task.sleep(for: .seconds(30))
        return ReadingListSnapshot(entries: [], skippedEntries: 0)
    })
    restored.sourceReview.loadCatalog()
    while restored.sourceReview.busy { await Task.yield() }
    #expect(restored.sourceReview.catalog.entries.map(\.id) == ["old"])
    restored.preferences = SpeechPreferences(voice: .bella)
    restored.autoAdmitEnabled = true; restored.autoProcessEnabled = true
    defaults.set(true, forKey: "autoAdmitArticles"); defaults.set(true, forKey: "autoProcessArticles")
    let chosen = URL(fileURLWithPath: "/synthetic/restore-reading-list.plist")
    restored.sourceReview.setSource(chosen)
    while !(await reader.entered) { await Task.yield() }
    restored.restoreLibrary(from: backup)
    await restored.waitForLibraryMaintenance(); await restored.waitForLibraryRefresh()
    #expect(restored.libraryBackupError == nil)
    #expect(restored.sourceReview.catalog.entries.map(\.id) == ["one"] && !restored.sourceReview.maintenanceSuspended)
    #expect(restored.sourceReview.plist == chosen && restored.sourceReview.lastSyncedAt == nil)
    #expect(restored.libraryReviewRequired && !restored.canGenerateAudio)
    #expect(!restored.autoAdmitEnabled && !restored.autoProcessEnabled && restored.autoHalted && !restored.deliverySettings.enabled)
    #expect(defaults.bool(forKey: "autoAdmitArticles") == false && defaults.bool(forKey: "autoProcessArticles") == false)
    #expect(restored.preferences.voice == .bella && restored.queueItems.map(\.id) == [item.id])
    await model.shutdown(); await restored.shutdown()
}

@Test @MainActor func restoredLibraryReviewSurvivesRelaunchAndBlocksOwnedLocalCleanup() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("voicerelay-beta-review-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "voicerelay-beta-review-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let storage = betaAppStorage(root, "state")
    let database = try ManagedSpeechStorage.prepareLibrary(stateRoot: storage.stateRoot)
    try Files.directory(storage.audioDirectory)
    var episode: Episode
    do {
        let store = try NativeStore(url: database)
        var profile = storage.profile; profile.backendSelector = "reviewed-article-speech"
        episode = try store.episode(sourceKey: "synthetic-cleanup", settings: profile)
        episode.stage = .expired; episode.manualAudioDeletionRequested = true
        episode.info = AudioInfo(duration: 1, byteLength: 4, sampleRate: 24_000, channels: 1, codec: "aac")
        episode.audioHash = Files.hash(Data("keep".utf8))
        try store.save(episode)
    }
    // Owned byte fixture for cleanup behavior; this is not speech or codec evidence.
    let audio = storage.audioDirectory.appendingPathComponent(episode.id + ".m4a")
    try Files.write(Data("keep".utf8), to: audio)
    let first = AppModel(storage: storage, defaults: defaults)
    first.libraryReviewRequired = true
    await first.shutdown()
    let relaunched = AppModel(storage: storage, defaults: defaults)
    #expect(relaunched.libraryReviewRequired)
    relaunched.refreshLibrary(); await relaunched.waitForLibraryRefresh()
    #expect(FileManager.default.fileExists(atPath: audio.path) && relaunched.audioCleanupError == nil)
    #expect(!relaunched.canDeleteSavedAudio && !relaunched.canGenerateAudio)
    relaunched.finishLibraryReview(); await relaunched.waitForLibraryRefresh()
    #expect(!relaunched.libraryReviewRequired && !defaults.bool(forKey: "libraryReviewRequired"))
    #expect(!relaunched.autoProcessEnabled && !relaunched.deliverySettings.enabled)
    #expect(!FileManager.default.fileExists(atPath: audio.path))
    await relaunched.shutdown()
}

@Test @MainActor func backupAndRuntimeControlsAreInertInPreviewsAndInjectedRuntimeModels() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("voicerelay-beta-inert-\(UUID().uuidString)")
    let model = AppModel(preview: true, storage: betaAppStorage(root, "state"))
    model.backUpLibrary(to: root.appendingPathComponent("backup")); model.restoreLibrary(from: root.appendingPathComponent("backup"))
    model.installSpeechRuntime(); model.checkSpeechRuntime()
    #expect(!model.libraryMaintenanceBusy && !model.runtimeBusy && !FileManager.default.fileExists(atPath: root.path))
    let injected = AppModel(storage: betaAppStorage(root, "state"))
    injected.installSpeechRuntime(); injected.checkSpeechRuntime()
    #expect(!injected.runtimeBusy && !FileManager.default.fileExists(atPath: root.path))
    await injected.shutdown()
}

@Test @MainActor func libraryMaintenanceBlocksMutationControlsAndInvalidRestoreKeepsState() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("voicerelay-beta-blocked-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "voicerelay-beta-blocked-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = AppModel(storage: betaAppStorage(root, "state"), defaults: defaults)
    model.queueItems = [SpeechQueueItem(id: UUID().uuidString, title: "Synthetic")]
    model.queueSelection = [.episode(model.queueItems[0].id)]
    model.libraryMaintenanceBusy = true
    #expect(!model.canGenerateAudio && !model.canResetQueue && !model.canRemoveQueueSelection && !model.canDeleteSavedAudio)
    model.removeSelectedQueueItems()
    #expect(model.queueItems.count == 1 && !model.queueMutationBusy)
    model.libraryMaintenanceBusy = false
    model.restoreLibrary(from: root.appendingPathComponent("missing"))
    await model.waitForLibraryMaintenance()
    #expect(model.libraryBackupError != nil && !FileManager.default.fileExists(atPath: root.path))
    await model.shutdown()
}

private actor RestoreReaderProbe {
    private(set) var entered = false
    func start() { entered = true }
}

private final class RuntimeInstallationProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var installed = false
    private var count = 0
    var available: Bool { lock.withLock { installed } }
    var calls: Int { lock.withLock { count } }
    func install() throws {
        let attempt = lock.withLock { count += 1; return count }
        if attempt == 1 { throw CancellationError() }
        if attempt == 2 { throw RelayError.setup("Synthetic installation failure") }
        lock.withLock { installed = true }
    }
}

@Test @MainActor func runtimeOnboardingOffersExplicitInstallAndSupportsCancellationAndRetry() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("voicerelay-onboarding-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "voicerelay-onboarding-\(UUID())", defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let probe = RuntimeInstallationProbe()
    let model = AppModel(storage: betaAppStorage(root, "state"), defaults: defaults,
        runtimeSetup: { install, _, _, _ in #expect(install); try probe.install() },
        runtimeInstalled: { _ in probe.available })
    model.runtimeProject = root.appendingPathComponent("custom-models")
    let selectedStorage = model.runtimeProject
    model.sourceReview.plist = URL(fileURLWithPath: "/synthetic/Bookmarks.plist")
    #expect(model.runtimeSetupNeededAtLaunch && !model.speechRuntimeAvailable)
    #expect(model.appHealth == .needsSetup("Set up speech", .voiceModel))
    #expect(model.appHealth.symbol == "arrow.down.circle" && model.appHealth.settingsSection == .voiceModel)
    #expect(!model.canGenerateAudio && probe.calls == 0 && !model.runtimeBusy)
    // Rendering and declining the window do not install; the main Download action remains available.
    _ = SpeechRuntimeOnboardingView(model: model).body
    _ = VoiceModelSettingsView(model: model).body
    #expect(probe.calls == 0 && model.canManageSpeechRuntime)
    model.installSpeechRuntime(); model.installSpeechRuntime()
    await model.waitForRuntimeSetup()
    #expect(probe.calls == 1 && model.runtimeTestResult == .cancelled && !model.speechRuntimeAvailable)
    model.installSpeechRuntime(); await model.waitForRuntimeSetup()
    #expect(probe.calls == 2 && model.runtimeTestResult == .failure("Synthetic installation failure"))
    #expect(model.canManageSpeechRuntime && !model.speechRuntimeAvailable)
    model.installSpeechRuntime(); await model.waitForRuntimeSetup()
    #expect(probe.calls == 3 && model.runtimeTestResult == .success && model.speechRuntimeAvailable)
    #expect(model.runtimeProject == selectedStorage)
    #expect(defaults.string(forKey: "runtimeProject") == selectedStorage.path)
    let installed = AppModel(storage: betaAppStorage(root, "installed"), defaults: defaults,
        runtimeSetup: { _, _, _, _ in Issue.record("Installed startup must not download") },
        runtimeInstalled: { _ in probe.available })
    #expect(!installed.runtimeSetupNeededAtLaunch && installed.speechRuntimeAvailable)
    await model.shutdown(); await installed.shutdown()
    #expect(!FileManager.default.fileExists(atPath: root.path))
}

@Test @MainActor func runtimeOnboardingIsInertForPreviewsAndOrdinaryInjectedModels() async {
    let preview = AppModel(preview: true, runtimeInstalled: { _ in Issue.record("Preview probed the host"); return false })
    let root = URL(fileURLWithPath: "/synthetic/VoiceRelay-onboarding")
    let isolated = AppModel(storage: betaAppStorage(root, "state"))
    #expect(!preview.runtimeSetupNeededAtLaunch && !isolated.runtimeSetupNeededAtLaunch)
    #expect(preview.runtimeTestResult == .untested && isolated.runtimeTestResult == .untested)
    await preview.shutdown(); await isolated.shutdown()
}

@Test @MainActor func voiceSamplesCoverRegionalChoicesAndInertPlaybackNeverStarts() throws {
    for voice in SpeechVoice.allCases {
        let sample = try #require(VoiceSamples.sample(model: .kokoro, voice: voice.rawValue))
        #expect(sample.url != nil)
        #expect(sample.name == String(voice.rawValue.dropFirst(3)).capitalized)
    }
    let model = AppModel(preview: true)
    model.voiceSamplePlayer.toggle(url: nil, id: "missing")
    model.playVoiceSample()
    #expect(model.voiceSamplePlayer.error != nil && model.voiceSamplePlayer.playingID == nil)
    model.preferences.voice = .bella
    #expect(model.voiceSamplePlayer.error == nil)
}


@Test @MainActor func offlineSetupFailureAndInstallationExplainLocalRecovery() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("voicerelay-setup-guidance-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "voicerelay-setup-guidance-\(UUID())", defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = AppModel(storage: betaAppStorage(root, "state"), defaults: defaults,
        runtimeSetup: { _, _, _, _ in throw CocoaError(.fileNoSuchFile) }, runtimeInstalled: { _ in true })
    model.startSpeechSetupValidation()
    model.checkSpeechRuntime(); await model.waitForRuntimeSetup()
    guard case .failure(let offline) = model.runtimeTestResult else { Issue.record("Check should fail"); return }
    #expect(offline.localizedCaseInsensitiveContains("offline") && !offline.localizedCaseInsensitiveContains("connection"))
    #expect(offline.contains("model folder"))
    model.installSpeechRuntime(); await model.waitForRuntimeSetup()
    guard case .failure(let installation) = model.runtimeTestResult else { Issue.record("Install should fail"); return }
    #expect(installation.contains("folder") && installation.contains("storage"))
    #expect(installation.contains("retry") && !installation.contains("internet connection"))
    #expect(!FileManager.default.fileExists(atPath: root.path))
    await model.shutdown()
}

@Test @MainActor func modelInstallationKeepsDefaultCacheImplicitAndCustomOverrideExplicit() async throws {
    let suite = "voicerelay-cache-choice-\(UUID())", defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let root = URL(fileURLWithPath: "/synthetic/cache-choice")
    let model = AppModel(storage: betaAppStorage(root, "state"), defaults: defaults,
        runtimeSetup: { _, _, _, _ in }, runtimeInstalled: { _ in true })
    model.runtimeProject = NativeSpeechSetup.managedRoot
    model.installSpeechRuntime(); await model.waitForRuntimeSetup()
    #expect(model.runtimeTestResult == .success)
    #expect(defaults.string(forKey: "runtimeProject") == nil)
    model.runtimeProject = root
    model.installSpeechRuntime(); await model.waitForRuntimeSetup()
    #expect(defaults.string(forKey: "runtimeProject") == root.path)
    await model.shutdown()
}
