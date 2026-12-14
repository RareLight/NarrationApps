import NarrationUI
import NarrationCore
import VoiceRelayCore
import Foundation
import NativeSpeech
import ProcessingPipeline
import AppKit

@MainActor
extension AppModel {
    var speechSetupValidation: SpeechSetupValidation {
        if let existing = speechSetupValidationStorage { return existing }
        let created = SpeechSetupValidation(inspect: { [weak self] target in
                if let installed = self?.runtimeInstalledOverride { return installed(target.root) }
                return try await SpeechSetupValidation.defaultInspect(target)
            }, check: { [weak self] target in
                let perform = self?.runtimeSetupOverride
                let workCoordinator = self?.speechWorkCoordinator
                let worker = Task.detached(priority: .utility) {
                    if let perform { try perform(false, target.root, target.settings, { _ in }) }
                    else { try NativeSpeechSetup.check(at: target.root, settings: target.settings, workCoordinator: workCoordinator) }
                }
                do {
                    try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    throw RelayError.setup(Self.runtimeFailureMessage(error, installing: false))
                }
            })
        speechSetupValidationStorage = created
        return created
    }
    var speechSetupStatus: SpeechSetupStatus {
        switch runtimeTestResult {
        case .untested: speechRuntimeInstalled ? .notChecked : .notInstalled
        case .success: .ready
        case .cancelled: .cancelled
        case .failure(let message): .failure(message)
        }
    }
    var pronunciationUnavailableReason: String? {
        guard pronunciationConfiguration == nil else { return nil }
        if running || runtimeBusy || stopping { return NarrationSettingsHelp.previewBusy }
        if runtimeVerificationFailed { return NarrationSettingsHelp.previewCheckNeeded }
        return speechRuntimeAvailable ? NarrationSettingsHelp.previewBusy : NarrationSettingsHelp.previewModelMissing
    }

    var speechRuntimeInstalled: Bool {
        if let runtimeInstalledOverride { return runtimeInstalledOverride(runtimeProject) }
        return storageOverride != nil || backendOverride != nil || NativeSpeechSetup.isInstalled(at: runtimeProject, settings: preferences.modelSelection)
    }
    var speechRuntimeAvailable: Bool {
        if speechValidationStarted { return speechSetupValidation.result == .ready }
        return !runtimeVerificationFailed && speechRuntimeInstalled
    }
    var speechSetupValidating: Bool { speechValidationStarted && speechSetupValidation.hasOwnedWork }
    var speechSetupHeaderPresented: Bool {
        !preview && (runtimeBusy || (speechValidationStarted ? speechSetupValidation.result == .notInstalled : !speechRuntimeAvailable))
    }
    var speechSetupFailureDetail: String? {
        guard !runtimeBusy, case .failure(let message) = runtimeTestResult else { return nil }
        return message
    }
    var canManageLibrary: Bool {
        !modelStorage.isBusy && !syncBusy && !sourcePruningBusy && !preview && !stopping && !running && !runtimeBusy && !libraryMaintenanceBusy && pendingAdds.isEmpty
            && !queueMutationBusy && !audioMutationBusy && !deliveryBusy && !deliveryTesting
            && !deliveryCredentialBusy && !sourceReview.busy && !sourceReview.maintenanceSuspended && libraryTask == nil
    }
    /// Speech setup is independent of server operations and short library metadata writes.
    private var modelFolderDisabledReason: String? {
        if preview || (storageOverride != nil && runtimeSetupOverride == nil) { return "Unavailable in this isolated model." }
        if modelStorage.isBusy { return "Deleting a model." }
        if stopping { return "VoiceRelay is quitting." }
        if runtimeBusy { return "Speech setup is in progress." }
        if running || processingSpeech || cancelling { return "Stop audio generation before checking speech setup or installing a model." }
        if libraryMaintenanceBusy { return "Wait for library maintenance to finish." }
        return nil
    }
    var runtimeControlDisabledReason: String? {
        if let reason = modelFolderDisabledReason { return reason }
        if speechValidationStarted && speechSetupValidation.hasOwnedWork { return "Speech setup validation is running." }
        return nil
    }
    var canManageSpeechRuntime: Bool { runtimeControlDisabledReason == nil }
    var canChooseModelStorage: Bool { modelFolderDisabledReason == nil }

    nonisolated private static func runtimeFailureMessage(_ error: any Error, installing: Bool) -> String {
        if let failure = error as? SpeechFailure { return failure.localizedDescription }
        if let failure = error as? RelayError { return failure.localizedDescription }
        if let failure = error as? ModelStorageError { return failure.localizedDescription }
        if installing {
            return "Model preparation or its offline check did not finish. Check the selected folder’s access and available storage, then retry."
        }
        return "Offline model validation did not finish. Check the selected model folder, then retry."
    }
    func startSpeechSetupValidation() {
        guard !preview, !stopping else { return }
        speechValidationStarted = true
        if speechSetupActivationObserver == nil {
            speechSetupActivationObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.speechSetupDidBecomeActive() }
            }
        }
        applySpeechSetupObservation()
    }
    func checkSpeechRuntime() {
        guard !preview else { return }
        if !speechValidationStarted { startSpeechSetupValidation(); return }
        if case .ready = speechSetupValidation.result {} else { speechCheckEpoch += 1 }
        applySpeechSetupObservation()
    }
    private func speechSetupTarget() -> SpeechSetupValidation.Target? {
        .init(root: runtimeProject, settings: preferences.modelSelection,
              revision: modelStorageRevision + modelStorage.revision + speechCheckEpoch)
    }
    private func speechSetupPermitted() -> Bool {
        !preview && !stopping && !runtimeBusy && !running && !processingSpeech && !cancelling
            && !pronunciationPreview.hasOwnedWork && !libraryMaintenanceBusy && !modelStorage.isBusy
    }
    func speechSetupDidBecomeActive() {
        guard !preview, !stopping else { return }
        if !speechValidationStarted { startSpeechSetupValidation(); return }
        if !speechSetupValidation.hasOwnedWork { speechCheckEpoch += 1 }
        applySpeechSetupObservation()
    }
    func applySpeechSetupObservation() {
        guard speechValidationStarted, !stopping else { return }
        speechSetupObserverGeneration += 1
        let generation = speechSetupObserverGeneration
        var target: SpeechSetupValidation.Target?
        var permitted = false
        withObservationTracking {
            target = self.speechSetupTarget()
            permitted = self.speechSetupPermitted()
            _ = (self.speechSetupValidation.result, self.speechSetupValidation.target,
                 self.speechSetupValidation.hasOwnedWork)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.speechSetupObserverGeneration == generation else { return }
                self.applySpeechSetupObservation()
            }
        }
        speechSetupValidation.update(target: target, permitted: permitted)
        propagateSpeechSetupResult()
    }
    private func propagateSpeechSetupResult() {
        guard !runtimeBusy else { return }
        switch speechSetupValidation.result {
        case .ready:
            runtimeTestResult = .success; runtimeVerificationFailed = false
            maybeAutoProcess()
        case .failure(let message):
            runtimeTestResult = .failure(message); runtimeVerificationFailed = true
        case .notInstalled, .idle, .checking:
            runtimeTestResult = .untested; runtimeVerificationFailed = false
        }
    }
    func installSpeechRuntime() {
        beginRuntimeSetup(install: true)
    }
    private func beginRuntimeSetup(install: Bool) {
        guard canManageSpeechRuntime else { return }
        let root = runtimeProject
        pronunciationPreview.stop()
        runtimeBusy = true; runtimeInstalling = install; runtimeTestResult = .untested
        runtimeSetupProgress = nil
        let token = UUID(); runtimeSetupOperation = token
        let operation: DeliveryDebugLog.Event.RuntimeOperation = install ? .installation : .check
        deliveryDebugLog.record(.speechRuntime(operation, .started))
        let selected = preferences.modelSelection
        let perform = runtimeSetupOverride
        let workCoordinator = speechWorkCoordinator
        runtimeTask = Task { [weak self] in
            guard let self else { return }
            var outcome: SpeechSetupValidation.Result?
            defer {
                runtimeTask = nil; runtimeBusy = false
                runtimeSetupProgress = nil; runtimeSetupOperation = UUID()
                modelStorageRevision += 1
                if let outcome, let target = self.speechSetupTarget() {
                    speechSetupValidation.update(target: target, permitted: false)
                    speechSetupValidation.record(outcome, for: target)
                }
                applySpeechSetupObservation()
                maybeAutoProcess()
            }
            await pronunciationPreview.stopAndWait()
            speechSetupValidation.update(target: nil, permitted: false)
            await speechSetupValidation.waitForIdle()
            let report: @Sendable (ModelPreparationProgress) -> Void = { [weak self] value in
                Task { @MainActor [weak self] in
                    guard let self, self.runtimeBusy, self.runtimeInstalling,
                          self.runtimeSetupOperation == token else { return }
                    self.runtimeSetupProgress = value
                }
            }
            let worker = Task.detached {
                if let perform { try perform(install, root, selected, report) }
                else { try NativeSpeechSetup.install(at: root, settings: selected, workCoordinator: workCoordinator, progress: report) }
            }
            let stampCurrent = { [weak self] in
                guard let self, self.runtimeSetupOperation == token else { return false }
                return self.preferences.modelSelection.model == selected.model
                    && self.preferences.modelSelection.voice == selected.voice
                    && self.preferences.modelSelection.effectiveLanguage == selected.effectiveLanguage
                    && self.runtimeProject.standardizedFileURL == root.standardizedFileURL
            }
            do {
                try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                guard !stopping, stampCurrent() else { return }
                if install {
                    if root.resolvingSymlinksInPath().path == NativeModelStorage.defaultRoot.path { defaults.removeObject(forKey: "runtimeProject") }
                    else { defaults.set(root.path, forKey: "runtimeProject") }
                }
                runtimeVerificationFailed = false
                runtimeTestResult = .success
                deliveryDebugLog.record(.speechRuntime(operation, .verified))
                outcome = .ready
            } catch is CancellationError {
                guard !stopping else { return }
                runtimeTestResult = .cancelled
                deliveryDebugLog.record(.speechRuntime(operation, .cancelled))
            } catch {
                guard !stopping, stampCurrent() else { return }
                runtimeVerificationFailed = true
                let message = Self.runtimeFailureMessage(error, installing: install)
                runtimeTestResult = .failure(message)
                deliveryDebugLog.record(.speechRuntime(operation, .failed))
                outcome = .failure(message)
            }
        }
    }
    func chooseModelStorage(_ result: Result<URL, any Error>) {
        let url: URL
        switch result {
        case .success(let folder): url = folder
        case .failure(let error):
            if (error as? CocoaError)?.code != .userCancelled && !(error is CancellationError) {
                modelFolderError = "The folder picker could not read the selected location. Try choosing the folder again."
            }
            return
        }
        if let reason = modelFolderDisabledReason {
            modelFolderError = reason
            return
        }
        modelFolderError = nil
        runtimeBusy = true
        runtimeInstalling = false
        pronunciationPreview.stop()
        applySpeechSetupObservation()
        runtimeTask = Task { [weak self] in
            guard let self else { return }
            defer {
                runtimeTask = nil
                runtimeBusy = false
                applySpeechSetupObservation()
            }
            await pronunciationPreview.stopAndWait()
            await speechSetupValidation.waitForIdle()
            let prepare = Task.detached(priority: .utility) {
                try Task.checkCancellation()
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                try NativeModelStorage.prepareRoot(url)
            }
            do {
                try await withTaskCancellationHandler { try await prepare.value } onCancel: { prepare.cancel() }
                try Task.checkCancellation()
                guard !stopping else { return }
                setModelStorage(url)
            } catch is CancellationError {
                return
            } catch let error as ModelStorageError {
                modelFolderError = error.localizedDescription
            } catch {
                modelFolderError = "VoiceRelay couldn’t prepare that folder. Choose a writable folder for model downloads."
            }
        }
    }
    private func setModelStorage(_ url: URL) {
        runtimeProject = url
        if url.resolvingSymlinksInPath().path == NativeModelStorage.defaultRoot.path {
            defaults.removeObject(forKey: "runtimeProject")
        } else {
            defaults.set(url.path, forKey: "runtimeProject")
        }
        runtimeVerificationFailed = false
        runtimeTestResult = .untested
        modelFolderError = nil
        modelStorageRevision += 1
    }
    func useDefaultModelStorage() {
        guard canChooseModelStorage else { return }
        setModelStorage(NativeModelStorage.defaultRoot)
        applySpeechSetupObservation()
    }
    func cancelRuntimeSetup() { runtimeTask?.cancel() }
}
