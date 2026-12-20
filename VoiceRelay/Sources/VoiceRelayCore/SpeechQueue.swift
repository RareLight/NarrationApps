import Foundation
import NarrationCore
import Darwin
import DocumentProcessing
import SwiftSoup

public enum SpeechQueueState: String, Codable, Sendable {
    case queued, running, paused, failed, completed
    /// Older builds retained completed rows. Reverify those rows before removing them.
    public var isReady: Bool { self == .queued || self == .completed }
    public var label: String {
        switch self {
        case .queued: "Ready"
        case .running: "Processing"
        case .paused: "Paused"
        case .failed: "Needs attention"
        case .completed: "Speech ready"
        }
    }
}

public struct SpeechQueueItem: Codable, Sendable, Identifiable, Equatable {
    /// The queue references the canonical episode, rather than owning a second identity.
    public let id: String
    public let title: String
    public let sourceEntryID: String?
    public var sourceHost: String?
    public var admissionID: UUID?
    public var state: SpeechQueueState
    public var attempts: Int
    public var lastError: String?
    public init(id: String, title: String, sourceEntryID: String? = nil, admissionID: UUID? = nil,
                state: SpeechQueueState = .queued, attempts: Int = 0, lastError: String? = nil, sourceHost: String? = nil) {
        self.id = id; self.title = title; self.sourceEntryID = sourceEntryID; self.admissionID = admissionID
        self.state = state; self.attempts = attempts; self.lastError = lastError; self.sourceHost = sourceHost
    }
}

/// Progress for the fixed waiting batch captured by an explicit Generate Audio command.
public struct QueueBatchProgress: Codable, Sendable, Equatable {
    public let stage: Stage
    public let completedChunks: Int
    public let totalChunks: Int
    public let completedArticles: Int
    public let totalArticles: Int
    public let currentArticleIndex: Int?
    public let pendingPreparations: Int
    public let countsAreFinal: Bool
    public let currentArticleFraction: Double?
    public init(stage: Stage, completedChunks: Int, totalChunks: Int, completedArticles: Int, totalArticles: Int,
                currentArticleIndex: Int? = nil, pendingPreparations: Int = 0, countsAreFinal: Bool = true, currentArticleFraction: Double? = nil) {
        self.stage = stage; self.completedChunks = completedChunks; self.totalChunks = totalChunks
        self.completedArticles = completedArticles; self.totalArticles = totalArticles
        self.currentArticleIndex = currentArticleIndex
        self.pendingPreparations = pendingPreparations
        self.countsAreFinal = countsAreFinal; self.currentArticleFraction = currentArticleFraction
    }
    private enum CodingKeys: String, CodingKey {
        case stage, completedChunks, totalChunks, completedArticles, totalArticles, currentArticleIndex, pendingPreparations, countsAreFinal, currentArticleFraction
    }
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        stage = try container.decode(Stage.self, forKey: .stage)
        completedChunks = try container.decode(Int.self, forKey: .completedChunks)
        totalChunks = try container.decode(Int.self, forKey: .totalChunks)
        completedArticles = try container.decode(Int.self, forKey: .completedArticles)
        totalArticles = try container.decode(Int.self, forKey: .totalArticles)
        currentArticleIndex = try container.decodeIfPresent(Int.self, forKey: .currentArticleIndex)
        pendingPreparations = try container.decodeIfPresent(Int.self, forKey: .pendingPreparations) ?? 0
        countsAreFinal = try container.decodeIfPresent(Bool.self, forKey: .countsAreFinal) ?? true
        currentArticleFraction = try container.decodeIfPresent(Double.self, forKey: .currentArticleFraction)
    }
    public var displayFraction: Double? { countsAreFinal ? fractionCompleted : currentArticleFraction }
    public var fractionCompleted: Double {
        let total = totalChunks + totalArticles
        return total > 0 ? Double(completedChunks + completedArticles) / Double(total) : 0
    }
}

public struct QueueBatchResult: Sendable {
    public let lastResult: FixtureResult?
    public let progress: QueueBatchProgress
    public let failedItems: [SpeechQueueItem]
    public init(lastResult: FixtureResult?, progress: QueueBatchProgress, failedItems: [SpeechQueueItem] = []) {
        self.lastResult = lastResult; self.progress = progress; self.failedItems = failedItems
    }
}

public final class QueueRunControl: @unchecked Sendable {
    private let lock = NSLock()
    private var stopRequested = false
    public init() {}
    public func requestStop() { lock.withLock { stopRequested = true } }
    public var discardInterruptedWork: Bool { lock.withLock { stopRequested } }
}

public final class QueueAdmissionControl: @unchecked Sendable {
    public let id = UUID()
    private let lock = NSLock()
    private var cancelled = false
    private var work: [UUID: @Sendable () -> Void] = [:]
    public init() {}
    public func cancel() {
        let pending = lock.withLock { cancelled = true; return Array(work.values) }
        for cancel in pending { cancel() }
    }
    public var isCancelled: Bool { lock.withLock { cancelled } }
    /// Removal cancels and joins actual preparation, including platform admission waits.
    func withWork<Value: Sendable>(_ operation: @escaping @Sendable () async throws -> Value) async throws -> Value {
        let id = UUID(), task = Task {
            try Task.checkCancellation()
            guard !self.isCancelled else { throw CancellationError() }
            return try await operation()
        }
        let stopped = lock.withLock { work[id] = { task.cancel() }; return cancelled }
        if stopped { task.cancel() }
        defer { _ = lock.withLock { work.removeValue(forKey: id) } }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }
    fileprivate func withCommit<Value>(_ operation: () throws -> Value) throws -> Value {
        try lock.withLock {
            guard !cancelled else { throw CancellationError() }
            return try operation()
        }
    }
}

extension FixtureCoordinator {
    nonisolated private static func metadataReader(_ root: URL) throws -> NativeStore? {
        guard root.isFileURL else { throw RelayError.setup("The private library must be local.") }
        let database = PrototypeProfile.fixture(at: root).database
        guard FileManager.default.fileExists(atPath: database.path) else { return nil }
        try ManagedSpeechStorage.validateLibrary(stateRoot: root)
        return try NativeStore(url: database, readOnly: true)
    }
    func metadataReader(_ root: URL) throws -> NativeStore? { try Self.metadataReader(root) }
    /// Writers are short-lived; a bounded wait lets interactive work (for example queue adds)
    /// proceed between commits while another coordinator briefly holds the lock.
    func metadataWriter(_ root: URL) throws -> NativeStore {
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        while true {
            do {
                return try NativeStore(url: ManagedSpeechStorage.prepareLibrary(stateRoot: root))
            } catch RelayError.writerBusy {
                try Task.checkCancellation()
                guard ProcessInfo.processInfo.systemUptime < deadline else { throw RelayError.writerBusy }
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
    }
    public func catalog(stateRoot: URL = AppStorage.managedLibrary) throws -> ReadingListCatalog {
        try metadataReader(stateRoot)?.catalog() ?? ReadingListCatalog()
    }
    public func reconcile(_ snapshot: ReadingListSnapshot, stateRoot: URL = AppStorage.managedLibrary) throws -> ReadingListCatalog {
        try Task.checkCancellation()
        for entry in snapshot.entries { try ArticleURL.validate(entry.url) }
        let store = try metadataWriter(stateRoot)
        var catalog = try store.catalog()
        let entriesBySource = Dictionary(snapshot.entries.map {
            ("reviewed-url-v1-" + Files.hash(Data($0.url.absoluteString.utf8)), $0)
        }, uniquingKeysWith: { first, _ in first })
        let currentSources = Set(entriesBySource.keys)
        // Safari can retain an entry's UUID when its address changes. Source
        // removal follows URLs so the old article cannot stay queued under that ID.
        let missingSources = Set(catalog.entries.map { "reviewed-url-v1-" + Files.hash(Data($0.url.absoluteString.utf8)) })
            .subtracting(currentSources)
        // Resolve legacy origins while the old inventory still exists, then persist cleanup intent.
        let episodes = try store.episodes(resolveSnapshots: false)
        let sourceByEpisode = Dictionary(uniqueKeysWithValues: episodes.compactMap { episode in
            episode.originalSourceIdentity.map { (episode.id, $0) }
        })
        let currentEntries = Dictionary(snapshot.entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let queue = try store.queue(resolveSnapshots: false)
        var currentEpisodes = Dictionary(uniqueKeysWithValues: episodes.map { ($0.id, $0) })
        catalog.reconcile(snapshot)
        // Legacy exclusions are still decodable but no longer honored; each save clears them.
        catalog.excludedIDs = []
        try store.execute("BEGIN IMMEDIATE")
        do {
            for var episode in episodes {
                guard let source = episode.originalSourceIdentity else { continue }
                if missingSources.contains(source) {
                    if episode.readingListRemoved != true { episode.articleCachePurged = false }
                    episode.readingListRemoved = true
                } else if currentSources.contains(source), episode.readingListRemoved == true {
                    episode.readingListRemoved = false
                } else { continue }
                try store.execute("UPDATE episodes SET record=? WHERE id=?", [String(decoding: try Files.json(episode), as: UTF8.self), episode.id])
                currentEpisodes[episode.id] = episode
            }
            // A duplicate URL may survive under another Safari ID. Keep its
            // existing job, but release a retargeted ID for its replacement URL.
            for item in queue {
                guard let oldID = item.sourceEntryID, let source = sourceByEpisode[item.id],
                      let entry = entriesBySource[source], oldID != entry.id else { continue }
                if let current = currentEntries[oldID],
                   "reviewed-url-v1-" + Files.hash(Data(current.url.absoluteString.utf8)) == source { continue }
                try store.saveQueueItem(.init(id: item.id, title: item.title, sourceEntryID: entry.id,
                    admissionID: item.admissionID, state: item.state, attempts: item.attempts,
                    lastError: item.lastError, sourceHost: item.sourceHost))
                if var episode = currentEpisodes[item.id] {
                    episode.readingListEntryID = entry.id
                    try store.execute("UPDATE episodes SET record=? WHERE id=?", [String(decoding: try Files.json(episode), as: UTF8.self), episode.id])
                }
            }
            try store.saveCatalog(catalog)
            try store.execute("COMMIT")
        } catch { try? store.execute("ROLLBACK"); throw error }
        return catalog
    }
    public func queue(stateRoot: URL = AppStorage.managedLibrary) async throws -> [SpeechQueueItem] {
        try await metadataWork { try Self.readQueue(stateRoot: stateRoot, resolveSnapshots: true) }
    }
    private func queueMetadata(stateRoot: URL) throws -> [SpeechQueueItem] { try Self.readQueue(stateRoot: stateRoot, resolveSnapshots: false) }
    nonisolated private static func readQueue(stateRoot: URL, resolveSnapshots: Bool) throws -> [SpeechQueueItem] {
        guard let store = try Self.metadataReader(stateRoot) else { return [] }
        let removed = Set(try store.episodes(resolveSnapshots: false).filter { $0.readingListRemoved == true }.map(\.id))
        let items = try store.queue(resolveSnapshots: resolveSnapshots).filter { !removed.contains($0.id) }
        guard items.allSatisfy({ UUID(uuidString: $0.id) != nil && $0.attempts >= 0 }) else {
            throw RelayError.setup("The saved speech queue is invalid.")
        }
        return items
    }
    public func removedReadingListWorkIsActive(stateRoot: URL) throws -> Bool {
        guard let store = try metadataReader(stateRoot) else { return false }
        let removed = Set(try store.episodes(resolveSnapshots: false).filter { $0.readingListRemoved == true }.map(\.id))
        return try store.queue(resolveSnapshots: false).contains { removed.contains($0.id) && $0.state == .running }
    }
    /// Local-only cache cleanup; no feed retirement, transport or final-audio unlink.
    public func purgeRemovedReadingListCaches(storage: ManagedSpeechStorage, debugLog: DeliveryDebugLog? = nil) throws {
        let episodes = try libraryMetadata(storage: storage).filter { $0.readingListRemoved == true && $0.articleCachePurged != true }
        guard !episodes.isEmpty else { return }
        let lease = try PipelineLease(database: storage.profile.database)
        defer { lease.release() }
        var failed = false
        for candidate in episodes {
            try Task.checkCancellation()
            do {
                let store = try metadataWriter(storage.stateRoot)
                guard let record = try store.query("SELECT record FROM episodes WHERE id=?", [candidate.id]).first?.first else { continue }
                var episode = try JSONDecoder().decode(Episode.self, from: Data(record.utf8))
                guard episode.readingListRemoved == true, episode.articleCachePurged != true else { continue }
                guard UUID(uuidString: episode.id) != nil else { throw RelayError.storage("Invalid cache identity.") }
                for workRoot in Set([episode.settings.work, storage.profile.work]) {
                    let owner = Files.contains(storage.temporaryRoot, workRoot) ? storage.temporaryRoot : storage.stateRoot
                    let directory = workRoot.appendingPathComponent(episode.id)
                    guard Files.contains(owner, workRoot), Files.contains(workRoot, directory),
                          !Files.hasSymlink(directory, below: owner) else { throw RelayError.storage("Invalid cache location.") }
                    var info = stat()
                    if lstat(directory.path, &info) == 0 {
                        guard (info.st_mode & S_IFMT) == S_IFDIR, info.st_uid == geteuid() else {
                            throw RelayError.storage("Invalid cache ownership.")
                        }
                        try FileManager.default.removeItem(at: directory)
                    } else if errno != ENOENT { throw RelayError.storage("Cache is inaccessible.") }
                }
                try store.execute("BEGIN IMMEDIATE")
                do {
                    for table in ["snapshots", "chunks", "speech_queue"] {
                        try store.execute("DELETE FROM \(table) WHERE article_id=?", [episode.id])
                    }
                    let finalAudio = episode.settings.audio.appendingPathComponent(episode.id + ".m4a")
                    if episode.stage != .published, episode.delivery == nil,
                       !FileManager.default.fileExists(atPath: finalAudio.path) {
                        try store.execute("DELETE FROM episodes WHERE id=?", [episode.id])
                    } else {
                        episode.articleCachePurged = true
                        try store.execute("UPDATE episodes SET record=? WHERE id=?", [String(decoding: try Files.json(episode), as: UTF8.self), episode.id])
                    }
                    try store.execute("COMMIT")
                } catch { try? store.execute("ROLLBACK"); throw error }
                debugLog?.record(.articleCacheRemoved)
            } catch is CancellationError { throw CancellationError() }
            catch { failed = true; debugLog?.record(.articleCacheRemovalFailed) }
        }
        if failed { throw RelayError.storage("Some removed-article caches could not be safely cleared. Other items were processed; cleanup will retry.") }
    }
    /// Explicit enqueue from Reading List prepares new text; previously saved text is reused offline.
    /// Fetch injection keeps this command independently testable without network or inference.
    public func enqueueReadingList(_ entryID: String, storage: ManagedSpeechStorage, preferences: SpeechPreferences,
                                   fetch: (@Sendable (URL) async throws -> FetchedPage)? = nil,
                                   useArchives: Bool = false, archiveFetch: ArticleSourceLoader.ArchiveFetch? = nil,
                                   debugLog: DeliveryDebugLog? = nil,
                                   describeImages: Bool = true,
                                   generateMissingTitles: Bool = false, titleGenerator: DocumentTitles.Generate? = nil,
                                   generateSummaries: Bool = false, summaryGenerator: DocumentSummaryGenerator.Generate? = nil,
                                   shouldCommit: @escaping @Sendable () async -> Bool = { true },
                                   admissionControl: QueueAdmissionControl? = nil,
                                   hostAdmission: SpeechHostAdmission? = nil, cpuExecutor: (any NarrationCPUExecutor)? = nil,
                                   reprocess: Bool = false, automatic: Bool = false,
                                   duplicateIndex: ReadingListDuplicateIndex = .init()) async throws -> SpeechQueueItem {
        let executor = cpuExecutor ?? NarrationPreparationWork.executor
        let operation: @Sendable () async throws -> SpeechQueueItem = {
            try await NarrationPreparationWork.$executor.withValue(executor) {
                try await self.enqueueReadingListSource(entryID, storage: storage, preferences: preferences, fetch: fetch,
                    useArchives: useArchives, archiveFetch: archiveFetch, debugLog: debugLog, describeImages: describeImages,
                    generateMissingTitles: generateMissingTitles, titleGenerator: titleGenerator,
                    generateSummaries: generateSummaries, summaryGenerator: summaryGenerator,
                    shouldCommit: shouldCommit, admissionControl: admissionControl, hostAdmission: hostAdmission,
                    reprocess: reprocess, automatic: automatic, duplicateIndex: duplicateIndex)
            }
        }
        if let admissionControl { return try await admissionControl.withWork(operation) }
        return try await operation()
    }
    private func enqueueReadingListSource(_ entryID: String, storage: ManagedSpeechStorage, preferences: SpeechPreferences,
        fetch: (@Sendable (URL) async throws -> FetchedPage)?, useArchives: Bool,
        archiveFetch: ArticleSourceLoader.ArchiveFetch?, debugLog: DeliveryDebugLog?, describeImages: Bool,
        generateMissingTitles: Bool, titleGenerator: DocumentTitles.Generate?,
        generateSummaries: Bool, summaryGenerator: DocumentSummaryGenerator.Generate?,
        shouldCommit: @Sendable () async -> Bool, admissionControl: QueueAdmissionControl?,
        hostAdmission: SpeechHostAdmission?, reprocess: Bool, automatic: Bool,
        duplicateIndex: ReadingListDuplicateIndex) async throws -> SpeechQueueItem {
        try Task.checkCancellation(); try preferences.validate(); try storage.validate()
        let savedCatalog = try catalog(stateRoot: storage.stateRoot)
        guard let entry = savedCatalog.entries.first(where: { $0.id == entryID }) else {
            throw RelayError.setup("Choose an available Reading List article before adding it to the queue.")
        }
        try ArticleURL.validate(entry.url)
        var evidence = savedCatalog.duplicateEvidence ?? [:]
        var reviews: [String: ReviewedSource] = [:]
        var evaluated = Set<String>()
        var group = reprocess ? [entry] : duplicateIndex.group(for: entry, entries: savedCatalog.entries, evidence: evidence)
        let limits = try FetchLimits(maximumBytes: storage.profile.maxArticleBytes,
                                     timeout: Double(storage.profile.httpTimeoutSeconds))
        while let candidate = group.first(where: { !evaluated.contains($0.id) }) {
            try Task.checkCancellation()
            let key = "reviewed-url-v1-" + Files.hash(Data(candidate.url.absoluteString.utf8))
            var review: ReviewedSource?
            if let store = try metadataReader(storage.stateRoot), let episode = try store.recordedEpisode(sourceKey: key),
               ((episode.readingListEntryID == candidate.id && episode.readingListSavedAt == candidate.addedAt) || (episode.readingListEntryID == nil
                    && (candidate.addedAt == nil || candidate.addedAt! <= (episode.readingListSavedAt ?? episode.publicationDate ?? .distantFuture)))) {
                // Prefer verified offline text. Only an explicit replacement may
                // fetch fresh text when the previous recording's snapshot is damaged.
                let canRefetch = reprocess && !automatic && (episode.stage == .published || episode.stage == .expired)
                do {
                    if let bytes = try store.snapshot(articleID: episode.id) {
                        review = try await NarrationPreparationWork.run {
                            try JSONDecoder().decode(StoredExtraction.self, from: bytes).review()
                        }
                    }
                } catch RelayError.artifact where canRefetch { review = nil }
                catch is DecodingError where canRefetch { review = nil }
            }
            if review == nil {
                try Task.checkCancellation()
                do {
                    review = try await ArticleSourceLoader(limits: limits, useArchives: useArchives, fetch: fetch,
                        archiveFetch: archiveFetch, debugLog: debugLog, describeImages: describeImages,
                        speechSettings: preferences.modelSelection, narrationOptions: preferences.effectiveNarrationOptions,
                        sourceTitle: candidate.title, generateMissingTitles: generateMissingTitles, titleGenerator: titleGenerator,
                        generateSummaries: generateSummaries, summaryGenerator: summaryGenerator,
                        hostAdmission: hostAdmission)
                        .load(candidate.url, savedAt: candidate.addedAt, chunkLimit: storage.profile.chunkMaxCharacters)
                } catch is CancellationError { throw CancellationError() }
                catch {
                    // A failed copy cannot displace a readable one. If none is readable,
                    // preserve the normal actionable failure and leave admissions unhandled.
                    if group.count == 1 { throw error }
                    review = nil
                }
            }
            if let review {
                guard review.page.originalURL == candidate.url, review.page.bytes.count <= storage.profile.maxArticleBytes else {
                    throw RelayError.setup("The fetched article does not match the selected Reading List entry or exceeds its size limit.")
                }
                reviews[candidate.id] = review
            }
            evidence[candidate.id] = ArticleDuplicateEvidence(entry: candidate, review: review)
            evaluated.insert(candidate.id)
            if !reprocess { group = duplicateIndex.group(for: entry, entries: savedCatalog.entries, evidence: evidence) }
        }
        guard let winner = ArticleDuplicates.winner(group, evidence: evidence), let review = reviews[winner.id] else {
            throw RelayError.setup((reviews[entry.id]?.issueMessage ?? "No readable duplicate was found.")
                + " Double-click the article in Articles to preview it.")
        }
        guard await shouldCommit() else { throw CancellationError() }
        try Task.checkCancellation()
        let prepared = try await prepareAdmission(review, storage: storage, reprocess: reprocess)
        let current = try catalog(stateRoot: storage.stateRoot)
        guard current.entries == savedCatalog.entries, current.currentIDs == savedCatalog.currentIDs,
              current.hasSameDuplicateEvidence(as: savedCatalog) else {
            throw CancellationError() // Never bind a comparison to a changed Reading List.
        }
        return try enqueueResolved(review, prepared: prepared, storage: storage, preferences: preferences, sourceEntryID: winner.id,
            admissionControl: admissionControl, duplicateEvidence: evidence.filter { evaluated.contains($0.key) },
            handledIDs: Set(group.map(\.id)), replacePublished: true, reprocess: reprocess, automatic: automatic, duplicateIndex: duplicateIndex)
    }
    /// Enqueue commits approved text, captured settings and episode identity together, without TTS or scratch files.
    public func enqueue(_ review: ReviewedSource, storage: ManagedSpeechStorage, preferences: SpeechPreferences,
                        sourceEntryID: String? = nil, admissionControl: QueueAdmissionControl? = nil,
                        cpuExecutor: (any NarrationCPUExecutor)? = nil) async throws -> SpeechQueueItem {
        let executor = cpuExecutor ?? NarrationPreparationWork.executor
        let operation: @Sendable () async throws -> SpeechQueueItem = {
            try await NarrationPreparationWork.$executor.withValue(executor) {
                let prepared = try await self.prepareAdmission(review, storage: storage)
                return try await self.enqueueResolved(review, prepared: prepared, storage: storage, preferences: preferences,
                    sourceEntryID: sourceEntryID, admissionControl: admissionControl)
            }
        }
        if let admissionControl { return try await admissionControl.withWork(operation) }
        return try await operation()
    }
    private struct PreparedAdmission: Sendable {
        struct Existing: Sendable { let id: String, bytes: Data; let sourceHash: String? }
        let sourceHash: String
        let snapshots: [Int: Data]
        let existing: Existing?
    }
    /// Prepare/hash/encode before opening a writer transaction. The final commit
    /// rechecks the exact stored bytes and captured chunk limit after actor reentry.
    private func prepareAdmission(_ review: ReviewedSource, storage: ManagedSpeechStorage,
                                  reprocess: Bool = false) async throws -> PreparedAdmission {
        try storage.validate()
        guard review.issue == nil, let plan = review.narration, !plan.chunks.isEmpty,
              review.page.bytes.count <= storage.profile.maxArticleBytes else { throw RelayError.setup("Select a readable article before adding speech.") }
        let key = "reviewed-url-v1-" + Files.hash(Data(review.page.originalURL.absoluteString.utf8))
        var reader = try metadataReader(storage.stateRoot)
        // Reprocessing always creates a new episode after the writer checks eligibility.
        // Only reuse needs the old snapshot and its captured chunk limit.
        let previous = reprocess ? nil : try reader?.recordedEpisode(sourceKey: key)
        let bytes = try previous.flatMap { try reader?.snapshot(articleID: $0.id) }
        let previousID = previous?.id
        reader = nil
        let limits = Set([storage.profile.chunkMaxCharacters, previous?.settings.chunkMaxCharacters].compactMap { $0 })
        return try await NarrationPreparationWork.run {
            var snapshots: [Int: Data] = [:]
            for limit in limits {
                try NarrationWorkCheckpoint.check()
                snapshots[limit] = try Files.json(StoredExtraction(review: review, chunkLimit: limit))
            }
            let existing: PreparedAdmission.Existing?
            if let bytes, let previousID {
                // A deliberately superseded recording need not have a readable
                // snapshot. Reuse still fails closed on that same damaged record.
                let saved = try? JSONDecoder().decode(StoredExtraction.self, from: bytes).review()
                existing = .init(id: previousID, bytes: bytes, sourceHash: saved.map { Files.hash($0.page.bytes) })
            } else { existing = nil }
            try NarrationWorkCheckpoint.check()
            return .init(sourceHash: Files.hash(review.page.bytes), snapshots: snapshots, existing: existing)
        }
    }
    private func enqueueResolved(_ review: ReviewedSource, prepared: PreparedAdmission, storage: ManagedSpeechStorage, preferences: SpeechPreferences,
        sourceEntryID: String?, admissionControl: QueueAdmissionControl?,
        duplicateEvidence: [String: ArticleDuplicateEvidence] = [:], handledIDs: Set<String> = [],
        replacePublished: Bool = false, reprocess: Bool = false, automatic: Bool = false,
        duplicateIndex: ReadingListDuplicateIndex = .init()) throws -> SpeechQueueItem {
        try Task.checkCancellation(); try preferences.validate(); try storage.validate()
        guard review.issue == nil, let document = review.document, let plan = review.narration, !plan.chunks.isEmpty,
              document.article.originalURL == review.page.originalURL, document.article.finalURL == review.page.finalURL,
              review.page.bytes.count <= storage.profile.maxArticleBytes else { throw RelayError.setup("Select a readable article before adding speech.") }
        try ArticleURL.validate(review.page.originalURL); try ArticleURL.validate(review.page.finalURL)
        let store = try metadataWriter(storage.stateRoot)
        var catalog = try store.catalog()
        let sourceEntry = catalog.entries.first { $0.id == sourceEntryID && $0.url == review.page.originalURL }
        if sourceEntryID != nil {
            guard sourceEntry != nil, sourceEntryID.map(catalog.currentIDs.contains) == true else {
                throw RelayError.setup("This Reading List article does not match the saved source.")
            }
        }
        var settings = storage.profile
        settings.backendSelector = "reviewed-article-speech"; settings.channelTitle = "VoiceRelay Articles"
        settings.channelDescription = "Private local speech; remote delivery disabled"
        var selected = preferences.modelSelection
        selected.savedChoices = nil
        settings.speechSelection = selected.model == .kokoro && preferences.selection == nil ? nil : selected
        settings.voice = selected.voice
        // Keep legacy decimal preferences exact; Float is the native engine's
        // input type, not the durable profile's storage representation.
        settings.backendSettings = ["speed": .number(preferences.selection == nil ? preferences.speed : Double(String(selected.speed))!)]
        settings.narrationOptions = preferences.narrationOptions
        settings.publishTranscripts = preferences.timedTranscriptsEnabled
        settings.language = selected.languageCode
        try settings.validate()
        if admissionControl?.isCancelled == true { throw CancellationError() }
        try store.execute("BEGIN IMMEDIATE")
        do {
            let key = Self.articleSourceKey(review.page.originalURL)
            // A recovered headline can connect a new URL to a completed copy
            // after discovery. Recheck the final group before mutating any row.
            if automatic, handledIDs.count > 1 {
                let completed = try Self.admissionHistory(store).completed
                if catalog.entries.contains(where: { handledIDs.contains($0.id) && completed.contains(Self.articleSourceKey($0.url)) }) {
                    throw CancellationError()
                }
            }
            if let previous = try store.existingEpisode(sourceKey: key, resolveSnapshots: false) {
                if automatic && Self.hasFinishedArticleAudio(previous) { throw CancellationError() }
                if reprocess {
                    let queued = try store.queue(resolveSnapshots: false).contains { $0.id == previous.id }
                    // A settled manual deletion (expired with its owned local removal
                    // finished) may be regenerated; pending removals and unfinished
                    // or queued generations still reject.
                    guard (previous.stage != .expired || previous.manualAudioDeletionRequested == false),
                          previous.audioFinalizationComplete != false, !queued else {
                        throw RelayError.setup("This article already has work in progress. Wait for it to finish or retry it from Articles.")
                    }
                }
            }
            let freshDuplicate = handledIDs.count > 1 && !handledIDs.subtracting(catalog.handledEntryIDs ?? []).isEmpty
            if replacePublished, let previous = try store.existingEpisode(sourceKey: key, resolveSnapshots: false),
               previous.stage == .published || previous.stage == .expired || freshDuplicate || reprocess {
                // Keep the old bytes, snapshot, original identity and delivery history.
                // The current URL key now belongs to a fresh generation with current settings.
                try store.execute("UPDATE episodes SET source_key=?,record=? WHERE id=?", ["superseded-episode-v1-" + previous.id,
                    String(decoding: try Files.json(previous), as: UTF8.self), previous.id])
                if let queued = try store.queue(resolveSnapshots: false).first(where: { $0.id == previous.id }), queued.state != .running {
                    try store.execute("DELETE FROM speech_queue WHERE article_id=?", [previous.id])
                }
            }
            var episode = try store.episode(sourceKey: key, settings: settings)
            if let bytes = try store.snapshot(articleID: episode.id) {
                guard let existing = prepared.existing, existing.id == episode.id, existing.bytes == bytes else {
                    throw RelayError.setup("Saved article text changed during preparation. Existing progress is preserved; retry the queue addition.")
                }
                guard existing.sourceHash == prepared.sourceHash else {
                    throw RelayError.setup("This article already has saved speech or queued text from another source revision. Existing progress is preserved.")
                }
            } else {
                guard episode.stage != .published else { throw RelayError.artifact("Published article text is missing. Existing audio is preserved.") }
                guard let snapshot = prepared.snapshots[episode.settings.chunkMaxCharacters] else { throw CancellationError() }
                try store.saveSnapshot(articleID: episode.id, data: snapshot)
                episode.title = document.article.title; episode.stage = .extracted
            }
            if let saved = sourceEntry?.addedAt { episode.readingListSavedAt = saved }
            episode.originalSourceHost = review.page.originalURL.host
            episode.sourceName = episode.sourceName ?? review.document?.article.sourceName
            episode.readingListEntryID = episode.readingListEntryID ?? sourceEntryID
            if replacePublished { episode.replacesDuplicateAudio = true }
            if reprocess { episode.reprocessesArticleAudio = true }
            try store.execute("UPDATE episodes SET record=? WHERE id=?", [String(decoding: try Files.json(episode), as: UTF8.self), episode.id])
            var item = try store.queue(resolveSnapshots: false).first(where: { $0.id == episode.id }) ?? SpeechQueueItem(
                id: episode.id, title: episode.title, sourceEntryID: sourceEntryID,
                admissionID: admissionControl?.id, state: .queued, sourceHost: review.page.originalURL.host)
            if item.sourceEntryID == nil, let sourceEntryID {
                item = SpeechQueueItem(id: item.id, title: item.title, sourceEntryID: sourceEntryID,
                                       admissionID: item.admissionID,
                                       state: item.state, attempts: item.attempts, lastError: item.lastError, sourceHost: item.sourceHost)
            }
            if item.sourceHost == nil { item.sourceHost = review.page.originalURL.host }
            try store.saveQueueItem(item)
            if let sourceEntryID {
                catalog.setResolvedTitle(episode.title, for: sourceEntryID)
                try store.saveCatalog(catalog)
            }
            if !handledIDs.isEmpty {
                catalog.duplicateEvidence = (catalog.duplicateEvidence ?? [:]).merging(duplicateEvidence) { _, new in new }
                catalog.handledEntryIDs = (catalog.handledEntryIDs ?? []).union(handledIDs)
                // Pending losers never reach speech. Running work retains its owned
                // lifetime and the replacement safely supersedes its eventual output.
                let inactive = duplicateIndex.statuses(for: catalog).inactive
                for queued in try store.queue(resolveSnapshots: false) where queued.state != .running
                    && queued.sourceEntryID.map(inactive.contains) == true {
                    try store.execute("DELETE FROM speech_queue WHERE article_id=?", [queued.id])
                }
                try store.saveCatalog(catalog)
            }
            beforeEnqueueCommit?()
            if let admissionControl { try admissionControl.withCommit { try store.execute("COMMIT") } }
            else { try store.execute("COMMIT") }
            return item
        } catch { try? store.execute("ROLLBACK"); throw error }
    }
    /// Explicit metadata correction before any speech attempt. Never rewrites audio or published feeds.
    public func renameQueuedArticle(_ id: String, title: String, stateRoot: URL = AppStorage.managedLibrary,
                                    cpuExecutor: (any NarrationCPUExecutor)? = nil) async throws -> SpeechQueueItem {
        try Task.checkCancellation()
        guard let title = DocumentTitles.clean(title) else { throw RelayError.setup("Enter a title of 1–240 characters.") }
        let captured = try { () throws -> (SpeechQueueItem, Episode, NativeStore.SnapshotRecord, String) in
            guard let store = try metadataReader(stateRoot) else { throw RelayError.setup("Saved article text is unavailable.") }
            guard let item = try store.queue(resolveSnapshots: false).first(where: { $0.id == id }), item.state == .queued, item.attempts == 0,
                  let record = try store.query("SELECT record FROM episodes WHERE id=?", [id]).first?.first,
                  let episode = try store.episodes(resolveSnapshots: false).first(where: { $0.id == id }), episode.stage == .extracted,
                  episode.info == nil, episode.delivery == nil, episode.audioHash == nil, episode.encodedHash == nil,
                  let snapshot = try store.snapshotRecord(articleID: id) else {
                throw RelayError.setup("Titles can be changed only before an article starts generating audio.")
            }
            return (item, episode, snapshot, record)
        }()
        let (item, episode, snapshot, record) = captured
        // No writer or transaction is held while CPU work waits for API demand.
        let prepared = try await NarrationPreparationWork.$executor.withValue(cpuExecutor ?? NarrationPreparationWork.executor) {
            try await NarrationPreparationWork.run { () throws -> (Data, Data) in
                let bytes = try snapshot.verifiedBytes()
                let saved = try JSONDecoder().decode(StoredExtraction.self, from: bytes).review()
                guard let document = saved.document else { throw RelayError.artifact("Saved article text is unavailable.") }
                var article = document.article
                article.title = title; article.titleOrigin = .user
                let html = try SwiftSoup.parse(document.cleanedHTML)
                try html.title(title)
                let review = ReviewedSource(page: saved.page, document: .init(article: article, cleanedHTML: try html.outerHtml()), narration: nil, issue: nil)
                let snapshot = try StoredExtraction(review: review, chunkLimit: episode.settings.chunkMaxCharacters)
                var renamed = episode; renamed.title = title
                return (try Files.json(snapshot), try Files.json(renamed))
            }
        }
        try Task.checkCancellation()
        let updated = SpeechQueueItem(id: item.id, title: title, sourceEntryID: item.sourceEntryID,
            admissionID: item.admissionID, state: item.state, attempts: item.attempts, lastError: item.lastError, sourceHost: item.sourceHost)
        let store = try metadataWriter(stateRoot)
        try store.execute("BEGIN IMMEDIATE")
        do {
            guard try store.queue(resolveSnapshots: false).first(where: { $0.id == id }) == item,
                  try store.snapshotRecord(articleID: id) == snapshot,
                  try store.query("SELECT record FROM episodes WHERE id=?", [id]).first?.first == record else {
                throw RelayError.setup("This queued article changed while its title was being prepared. Existing progress is preserved; retry the title change.")
            }
            var catalog = try store.catalog()
            if let sourceID = item.sourceEntryID { catalog.setResolvedTitle(title, for: sourceID) }
            try store.saveSnapshot(articleID: id, data: prepared.0)
            try store.execute("UPDATE episodes SET record=? WHERE id=?", [String(decoding: prepared.1, as: UTF8.self), episode.id])
            try store.saveQueueItem(updated); try store.saveCatalog(catalog)
            try store.execute("COMMIT")
        } catch { try? store.execute("ROLLBACK"); throw error }
        return updated
    }
    /// Temporary files can be evicted by macOS. Recover unconfirmed output from retained
    /// text, or recreate a released copy when the user changes the upload destination.
    /// Failed queue rows remain manual Retry; confirmed remote-only history stays intact.
    /// Returns episode IDs whose text is unavailable for this destination.
    @discardableResult
    public func recoverTemporaryAudio(storage: ManagedSpeechStorage, settings: DeliverySettings?) throws -> Set<String> {
        let database = storage.profile.database
        guard FileManager.default.fileExists(atPath: database.path) else { return [] }
        let store = try metadataWriter(storage.stateRoot)
        let settings = try settings?.normalized()
        var unavailable = Set<String>()
        try store.execute("BEGIN IMMEDIATE")
        do {
            let existing = Set(try store.queue(resolveSnapshots: false).map(\.id))
            let superseded = Set(try store.query("SELECT id FROM episodes WHERE source_key LIKE 'superseded-episode-v1-%'").compactMap(\.first))
            let inactive = try store.catalog().inactiveDuplicateIDs
            for episode in try store.published() where episode.settings.temporaryAudio == true || episode.localAudioReleased == true {
                guard episode.readingListRemoved != true, episode.localAudioDiscarded != true,
                      episode.readingListEntryID.map(inactive.contains) != true,
                      !superseded.contains(episode.id), !existing.contains(episode.id), temporaryAudioIsMissing(episode) else { continue }
                if let settings, DeliveryPublicationStatus.unconfirmed(episode, settings: settings) == .uploaded { continue }
                // Disabled delivery retains confirmed history, without repeatedly regenerating it.
                if settings == nil, episode.delivery?.status == .uploaded { continue }
                // A returning URL can make an old episode visible again without
                // restoring purged text. Only snapshot failures are local to a row.
                do {
                    guard episode.articleCachePurged != true, try store.snapshot(articleID: episode.id) != nil else {
                        unavailable.insert(episode.id)
                        continue
                    }
                } catch RelayError.artifact {
                    unavailable.insert(episode.id)
                    continue
                }
                try store.saveQueueItem(SpeechQueueItem(id: episode.id, title: episode.title,
                    sourceEntryID: nil, state: .queued, sourceHost: episode.originalSourceHost ?? episode.sourceHost))
            }
            try store.execute("COMMIT")
            return unavailable
        } catch { try? store.execute("ROLLBACK"); throw error }
    }
    public func resumeInterrupted(_ expected: SpeechQueueItem, stateRoot: URL) throws -> SpeechQueueItem? {
        try Task.checkCancellation()
        guard expected.state == .running, !activeDrainRoots.contains(stateRoot.resolvingSymlinksInPath().standardizedFileURL.path) else { return nil }
        let store = try metadataWriter(stateRoot)
        guard var item = try store.queueItem(expected.id), item.state == .running,
              item.attempts == expected.attempts, item.admissionID == expected.admissionID,
              item.sourceEntryID == expected.sourceEntryID,
              let episode = try store.queuedEpisode(expected.id), episode.readingListRemoved != true else { return nil }
        item.state = .queued
        item.lastError = nil
        try store.saveQueueItem(item)
        return item
    }
    public func retryQueued(_ id: String, stateRoot: URL = AppStorage.managedLibrary) throws -> SpeechQueueItem {
        try Task.checkCancellation()
        let store = try metadataWriter(stateRoot)
        guard var item = try store.queueItem(id) else { throw RelayError.setup("The queued article is unavailable.") }
        if item.state != .completed { item.state = .queued; item.lastError = nil; try store.saveQueueItem(item) }
        return item
    }
    public func removeFromQueue(_ id: String, stateRoot: URL = AppStorage.managedLibrary) throws {
        try removeFromQueue(ids: [id], stateRoot: stateRoot)
    }
    public func removeFromQueue(ids: [String], stateRoot: URL = AppStorage.managedLibrary) throws {
        try Task.checkCancellation()
        let store = try metadataWriter(stateRoot)
        let items = try store.queue(resolveSnapshots: false)
        let known = Set(items.map(\.id))
        let targets = ids.filter { known.contains($0) }
        guard !targets.isEmpty else { return }
        guard !items.contains(where: { targets.contains($0.id) && $0.state == .running }) else {
            throw RelayError.setup("Pause or retry the interrupted item before removing it from the queue.")
        }
        // Removing a queue entry preserves its episode, snapshots and any published audio.
        try store.execute("BEGIN IMMEDIATE")
        do {
            for id in targets { try store.execute("DELETE FROM speech_queue WHERE article_id=?", [id]) }
            try store.execute("COMMIT")
        } catch { try? store.execute("ROLLBACK"); throw error }
    }
    public func cancelAdmission(_ id: UUID, stateRoot: URL = AppStorage.managedLibrary) throws -> SpeechQueueItem? {
        try Task.checkCancellation()
        let store = try metadataWriter(stateRoot)
        guard let item = try store.queue(resolveSnapshots: false).first(where: { $0.admissionID == id }) else { return nil }
        guard item.state != .running else {
            throw RelayError.setup("During preparation completion this article began processing. Stop before removing it.")
        }
        try store.execute("BEGIN IMMEDIATE")
        do {
            try store.execute("DELETE FROM speech_queue WHERE article_id=?", [item.id])
            try store.execute("COMMIT")
        } catch { try? store.execute("ROLLBACK"); throw error }
        return item
    }
    public func resetQueue(stateRoot: URL = AppStorage.managedLibrary) throws {
        try Task.checkCancellation()
        let database = PrototypeProfile.fixture(at: stateRoot).database
        guard FileManager.default.fileExists(atPath: database.path) else { return }
        try ManagedSpeechStorage.validateLibrary(stateRoot: stateRoot)
        let store = try NativeStore(url: database)
        try Task.checkCancellation()
        try store.execute("DELETE FROM speech_queue")
    }
    private struct QueuePlan: Sendable {
        let item: SpeechQueueItem
        let chunks: Int
        let episodeHash: String
        let snapshotHash: String
        var id: String { item.id }
    }

    private func claimQueued(_ id: String, stateRoot: URL, plan: QueuePlan? = nil,
                             allowingRunning: Bool = false) throws -> Episode? {
        let store = try metadataWriter(stateRoot)
        if !allowingRunning, try store.queue(resolveSnapshots: false).contains(where: { $0.state == .running }) {
            throw RelayError.setup("A queue item was interrupted. Retry it explicitly before continuing.")
        }
        let current = try store.queueItem(id)
        if let plan {
            // The plan only predicts progress. resumeWork verifies the actual bytes
            // before using them, even when the stored hash has not changed.
            guard current == plan.item,
                  let record = try store.query("SELECT record FROM episodes WHERE id=?", [id]).first?.first,
                  Files.hash(Data(record.utf8)) == plan.episodeHash,
                  try store.query("SELECT hash FROM snapshots WHERE article_id=?", [id]).first?.first == plan.snapshotHash
            else { return nil }
        }
        guard var item = current, item.state.isReady, item.attempts < Int.max else { throw RelayError.setup("Retry this queue item before running it.") }
        guard let episode = try store.queuedEpisode(id), episode.readingListRemoved != true else { throw RelayError.setup("The queued episode is unavailable.") }
        item.state = .running; item.attempts += 1; item.lastError = nil; try store.saveQueueItem(item)
        return episode
    }
    private func finishQueued(_ id: String, state: SpeechQueueState, error: String?, stateRoot: URL) throws -> SpeechQueueItem {
        let store = try metadataWriter(stateRoot)
        guard var item = try store.queueItem(id) else { throw RelayError.setup("The queued article is unavailable.") }
        item.state = state; item.lastError = error
        if state == .completed {
            // Called only after resume returns: media hash/probe/decode and local feed commit succeeded.
            try store.execute("DELETE FROM speech_queue WHERE article_id=?", [id])
        } else { try store.saveQueueItem(item) }
        return item
    }
    private func refuseCompetingDrain(_ root: URL) throws {
        if activeDrainRoots.contains(root.resolvingSymlinksInPath().standardizedFileURL.path) {
            throw RelayError.setup("A queue drain is already processing this library.")
        }
    }
    public func runQueued(_ id: String, storage: ManagedSpeechStorage,
                          backend: @Sendable (Episode) throws -> any TTSBackend,
                          control: QueueRunControl? = nil,
                          delivery: DeliverySettings? = nil,
                          onQueueChange: @escaping @Sendable (SpeechQueueItem) -> Void = { _ in },
                          onProgress: @escaping @Sendable (PipelineProgress) -> Void = { _ in }) async throws -> FixtureResult {
        try Task.checkCancellation()
        try refuseCompetingDrain(storage.stateRoot)
        _ = try reconcileMissingAudio(storage: storage)
        guard let episode = try claimQueued(id, stateRoot: storage.stateRoot) else { throw CancellationError() }
        var provider: (any TTSBackend)?
        defer { provider?.cancel() }
        return try await runClaimed(episode, storage: storage, provider: {
            let made = try backend(episode); provider = made; return made
        }, control: control, delivery: delivery, onQueueChange: onQueueChange, onProgress: onProgress)
    }
    /// Claimed-item body shared by single-shot and batch runs; the caller owns the provider's lifetime.
    private func runClaimed(_ episode: Episode, storage: ManagedSpeechStorage,
                            provider makeProvider: () throws -> any TTSBackend,
                            control: QueueRunControl? = nil,
                            delivery: DeliverySettings? = nil, context: SpeechArticleContext? = nil,
                            onQueueChange: @escaping @Sendable (SpeechQueueItem) -> Void,
                            onProgress: @escaping @Sendable (PipelineProgress) -> Void) async throws -> FixtureResult {
        if let item = try metadataReader(storage.stateRoot)?.queueItem(episode.id) { onQueueChange(item) }
        do {
            let provider = try makeProvider()
            let result = try await resumeWork(storage: storage, articleID: episode.id, backend: provider,
                                          delivery: delivery, context: context, onProgress: onProgress)
            if context?.finishAfterStop == true && Task.isCancelled {
                let completion = Task { try self.finishQueued(episode.id, state: .completed, error: nil, stateRoot: storage.stateRoot) }
                onQueueChange(try await completion.value)
            } else { onQueueChange(try finishQueued(episode.id, state: .completed, error: nil, stateRoot: storage.stateRoot)) }
            return result
        } catch {
            let interrupted = error is CancellationError || error as? RelayError == .interrupted
            if control?.discardInterruptedWork == true, Task.isCancelled || interrupted {
                let cleanup = Task {
                    try self.abandonInterruptedWork(episodeID: episode.id, storage: storage, pipeline: context?.pipeline)
                    return try self.finishQueued(episode.id, state: .queued, error: nil, stateRoot: storage.stateRoot)
                }
                do {
                    onQueueChange(try await cleanup.value)
                } catch let cleanupError {
                    let message = (cleanupError as? RelayError)?.localizedDescription
                        ?? "Interrupted work could not be discarded. Retry or remove the queue item."
                    _ = try? finishQueued(episode.id, state: .failed, error: message, stateRoot: storage.stateRoot)
                    throw cleanupError
                }
                throw CancellationError()
            }
            let message = interrupted ? "Speech paused; saved progress is retained." : (error as? RelayError)?.localizedDescription ?? "Speech failed. Retry when ready."
            onQueueChange(try finishQueued(episode.id, state: interrupted ? .paused : .failed, error: message, stateRoot: storage.stateRoot))
            throw error
        }
    }
    public func runNextQueued(storage: ManagedSpeechStorage,
                              backend: @Sendable (Episode) throws -> any TTSBackend,
                              onQueueChange: @escaping @Sendable (SpeechQueueItem) -> Void = { _ in },
                              onProgress: @escaping @Sendable (PipelineProgress) -> Void = { _ in }) async throws -> FixtureResult? {
        try Task.checkCancellation()
        try refuseCompetingDrain(storage.stateRoot)
        let items = try queueMetadata(stateRoot: storage.stateRoot)
        guard !items.contains(where: { $0.state == .running }) else { throw RelayError.setup("A queue item was interrupted. Retry it explicitly before continuing.") }
        guard let first = items.first(where: { $0.state.isReady }) else { return nil }
        return try await runQueued(first.id, storage: storage, backend: backend, onQueueChange: onQueueChange, onProgress: onProgress)
    }
    /// A title edit keeps its original turn. A different admission or attempt
    /// must be picked up by normal queue discovery, never by a stale plan.
    private func currentTurn(_ expected: SpeechQueueItem, stateRoot: URL) throws -> SpeechQueueItem? {
        guard let store = try metadataReader(stateRoot),
              let row = try store.queueItem(expected.id), row.state.isReady,
              row.attempts == expected.attempts, row.admissionID == expected.admissionID,
              row.sourceEntryID == expected.sourceEntryID,
              let episode = try store.queuedEpisode(row.id), episode.readingListRemoved != true else { return nil }
        return row
    }

    private enum Claim {
        case started(Episode, Int)
        case failed(SpeechQueueItem)
        case skipped
    }

    private func claimPlan(_ original: QueuePlan, stateRoot: URL, allowingRunning: Bool,
                           cpuExecutor: (any NarrationCPUExecutor)?, onQueueChange: @Sendable (SpeechQueueItem) -> Void) async throws -> Claim {
        var plan = original
        while true {
            try Task.checkCancellation()
            if let episode = try claimQueued(plan.id, stateRoot: stateRoot, plan: plan, allowingRunning: allowingRunning) {
                return .started(episode, plan.chunks)
            }
            guard let current = try currentTurn(plan.item, stateRoot: stateRoot) else { return .skipped }
            let refreshed = try await waitingBatch(stateRoot: stateRoot, allowingRunning: true, single: current,
                                                   cpuExecutor: cpuExecutor, onQueueChange: onQueueChange)
            if let failure = refreshed.failed.first { return .failed(failure) }
            guard let ready = refreshed.ready.first else { return .skipped }
            plan = ready
        }
    }

    private func waitingBatch(stateRoot: URL, allowingRunning: Bool = false, previous: [String: QueuePlan] = [:],
                              single: SpeechQueueItem? = nil,
                              cpuExecutor: (any NarrationCPUExecutor)? = nil,
                              onQueueChange: @Sendable (SpeechQueueItem) -> Void = { _ in }) async throws
        -> (ready: [QueuePlan], failed: [SpeechQueueItem]) {
        let items = try single.map { [$0] } ?? queueMetadata(stateRoot: stateRoot)
        guard allowingRunning || !items.contains(where: { $0.state == .running }) else { throw RelayError.setup("A queue item was interrupted. Retry it explicitly before continuing.") }
        var ready: [QueuePlan] = [], failed: [SpeechQueueItem] = []
        var pending = Array(items.reversed())
        while let item = pending.popLast() {
            guard item.state.isReady else { continue }
            try Task.checkCancellation()
            if let cached = previous[item.id], cached.item == item {
                ready.append(cached)
                continue
            }
            let captured = try { () throws -> (NativeStore.SnapshotRecord?, String?) in
                guard let store = try metadataReader(stateRoot) else { return (nil, nil) }
                return (try store.snapshotRecord(articleID: item.id),
                        try store.query("SELECT record FROM episodes WHERE id=?", [item.id]).first?.first)
            }()
            let outcome: Result<Int, any Error>
            do {
                let chunks = try await NarrationPreparationWork.$executor.withValue(cpuExecutor ?? NarrationPreparationWork.executor) {
                    try await NarrationPreparationWork.run {
                        guard let data = try captured.0?.verifiedBytes() else { throw RelayError.artifact("Missing queued text.") }
                        let review = try JSONDecoder().decode(StoredExtraction.self, from: data).review()
                        guard var plan = review.narration, !plan.chunks.isEmpty, let record = captured.1 else {
                            throw RelayError.artifact("Unusable queued text.")
                        }
                        let episode = try JSONDecoder().decode(Episode.self, from: Data(record.utf8))
                        // Count the upgraded plan that resume will actually synthesize.
                        if episode.stage != .published, plan.version != Narration.version, let article = review.document?.article {
                            plan = try Narration.prepare(article, limit: episode.settings.chunkMaxCharacters, options: episode.settings.narrationOptions ?? .init())
                        }
                        return plan.chunks.count
                    }
                }
                outcome = .success(chunks)
            } catch is CancellationError { throw CancellationError() }
            catch { outcome = .failure(error) }
            try Task.checkCancellation()
            // Actor reentry may remove, retry, rename or start a row during admission.
            // Neither a stale count nor a stale verification failure may change it.
            let unchanged = try { () throws -> Bool in
                guard let store = try metadataReader(stateRoot) else { return false }
                return try store.queueItem(item.id) == item
                    && store.snapshotRecord(articleID: item.id) == captured.0
                    && store.query("SELECT record FROM episodes WHERE id=?", [item.id]).first?.first == captured.1
            }()
            guard unchanged else {
                // Recheck a renamed row in the same FIFO position. Other stale
                // results (including replaced corrupt bytes) are never applied.
                if let current = try currentTurn(item, stateRoot: stateRoot), current.title != item.title {
                    pending.append(current)
                }
                continue
            }
            do {
                let chunks = try outcome.get()
                guard let record = captured.1, let snapshot = captured.0 else { continue }
                ready.append(QueuePlan(item: item, chunks: chunks, episodeHash: Files.hash(Data(record.utf8)), snapshotHash: snapshot.hash))
            } catch is CancellationError { throw CancellationError() }
            catch {
                if let relay = error as? RelayError {
                    switch relay { case .storage, .writerBusy: throw relay; default: break }
                }
                let row = try finishQueued(item.id, state: .failed,
                    error: "Saved article text could not be verified. Remove this queue item or restore a library backup before retrying; other items continue.", stateRoot: stateRoot)
                failed.append(row); onQueueChange(row)
            }
        }
        return (ready, failed)
    }
    /// Fixed FIFO membership prevents totals from changing when more articles are added later.
    public func runQueuedBatch(storage: ManagedSpeechStorage,
                               backend: @Sendable (Episode) throws -> any TTSBackend,
                               cpuExecutor: (any NarrationCPUExecutor)? = nil,
                               onQueueChange: @escaping @Sendable (SpeechQueueItem) -> Void = { _ in },
                               onArticleComplete: @escaping @Sendable (FixtureResult) -> Void = { _ in },
                               onProgress: @escaping @Sendable (QueueBatchProgress) -> Void = { _ in }) async throws -> QueueBatchResult {
        try Task.checkCancellation()
        try refuseCompetingDrain(storage.stateRoot)
        let planned = try await waitingBatch(stateRoot: storage.stateRoot, cpuExecutor: cpuExecutor, onQueueChange: onQueueChange)
        let batch = planned.ready
        let plannedTotal = batch.reduce(0) { $0 + $1.chunks }
        onProgress(QueueBatchProgress(stage: .extracted, completedChunks: 0, totalChunks: plannedTotal,
                                      completedArticles: 0, totalArticles: batch.count))
        var completedChunks = 0, completedArticles = 0, remainingChunks = plannedTotal
        var failures = planned.failed
        var last: FixtureResult?
        // A backend with the same identity keeps its prepared helper session across batch items,
        // avoiding a model reload between articles. The active provider is cancelled exactly once.
        var active: (any TTSBackend)?
        defer { active?.cancel() }
        for (index, item) in batch.enumerated() {
            try Task.checkCancellation()
            remainingChunks -= item.chunks
            let offset = completedChunks, remaining = remainingChunks, completed = completedArticles
            _ = try reconcileMissingAudio(storage: storage)
            let episode: Episode, chunks: Int
            switch try await claimPlan(item, stateRoot: storage.stateRoot, allowingRunning: false,
                                       cpuExecutor: cpuExecutor, onQueueChange: onQueueChange) {
            case .started(let claimed, let count): episode = claimed; chunks = count
            case .failed(let row): failures.append(row); continue
            case .skipped: continue
            }
            onProgress(QueueBatchProgress(stage: .extracted, completedChunks: offset, totalChunks: offset + chunks + remaining,
                completedArticles: completed, totalArticles: batch.count, currentArticleIndex: index + 1))
            let result = try await runClaimed(episode, storage: storage, provider: {
                let candidate = try backend(episode)
                if let current = active, current.identity.id == candidate.identity.id { return current }
                active?.cancel(); active = candidate
                return candidate
            }, onQueueChange: onQueueChange) { update in
                let total = update.totalChunks > 0 ? update.totalChunks : chunks
                let done = min(total, max(0, update.completedChunks))
                // Encoding/publication is one additional unit per article; synthesized chunks alone never finish the bar.
                onProgress(QueueBatchProgress(stage: update.stage, completedChunks: offset + done,
                    totalChunks: offset + total + remaining, completedArticles: completed, totalArticles: batch.count,
                    currentArticleIndex: index + 1))
            }
            last = result; completedChunks += result.narration.chunks.count; completedArticles += 1
            onProgress(QueueBatchProgress(stage: .published, completedChunks: completedChunks,
                totalChunks: completedChunks + remaining, completedArticles: completedArticles, totalArticles: batch.count,
                currentArticleIndex: index + 1))
            onArticleComplete(result)
        }
        let final = QueueBatchProgress(stage: .published, completedChunks: completedChunks, totalChunks: completedChunks,
                                       completedArticles: completedArticles, totalArticles: completedArticles)
        onProgress(final)
        return QueueBatchResult(lastResult: last, progress: final, failedItems: failures)
    }
    public func drainQueue(storage: ManagedSpeechStorage,
                           backend: @escaping @Sendable (Episode) throws -> any TTSBackend,
                           control: QueueRunControl = QueueRunControl(),
                           cpuExecutor: (any NarrationCPUExecutor)? = nil,
                           delivery: DeliverySettings? = nil, debugLog: DeliveryDebugLog? = nil,
                           pendingPreparationCount: @escaping @Sendable () async -> Int = { 0 },
                           onQueueChange: @escaping @Sendable (SpeechQueueItem) -> Void = { _ in },
                           onArticleComplete: @escaping @Sendable (FixtureResult) -> Void = { _ in },
                           onProgress: @escaping @Sendable (QueueBatchProgress) -> Void = { _ in }) async throws -> QueueBatchResult {
        try Task.checkCancellation()
        let root = storage.stateRoot.resolvingSymlinksInPath().standardizedFileURL
        guard activeDrainRoots.insert(root.path).inserted else {
            throw RelayError.setup("A queue drain is already processing this library.")
        }
        defer { activeDrainRoots.remove(root.path) }
        // Refuse interrupted membership before allowing our own two in-flight stages.
        let initial = try await waitingBatch(stateRoot: storage.stateRoot, cpuExecutor: cpuExecutor, onQueueChange: onQueueChange)
        let pipeline = SingleWorkerSpeechPipeline(database: storage.profile.database, debugLog: debugLog, audioObserver: beforeAudioProcessing)
        activeSpeechPipelines[root.path] = pipeline
        let start = ProcessInfo.processInfo.systemUptime
        defer {
            activeSpeechPipelines.removeValue(forKey: root.path)
            pipeline.close(); pipeline.diagnostics.record(.queue, seconds: ProcessInfo.processInfo.systemUptime - start)
        }
        let progress = SpeechDrainProgress(callback: onProgress)
        var failed = initial.failed
        var plans = initial.ready
        var last: FixtureResult?
        var inFlight = Set<String>()
        var previous: SpeechTurn?
        var interrupted = false
        return try await withThrowingTaskGroup(of: SpeechArticleOutcome.self) { group in
            while true {
                if Task.isCancelled || interrupted { group.cancelAll() }
                if Task.isCancelled || interrupted { plans.removeAll() }
                let pending = Task.isCancelled || interrupted ? 0 : await pendingPreparationCount()
                progress.observe(plans.map { ($0.id, $0.chunks) }, pending: pending)
                if !Task.isCancelled && !interrupted {
                    for item in plans where !inFlight.contains(item.id) {
                        guard inFlight.count < 2 else { break }
                        let context = SpeechArticleContext(pipeline: pipeline, previous: previous, control: control)
                        previous = context.turn; inFlight.insert(item.id)
                        group.addTask {
                            await self.runPipelineArticle(item, storage: storage, backend: backend, context: context, cpuExecutor: cpuExecutor,
                                delivery: delivery, progress: progress, onQueueChange: onQueueChange)
                        }
                    }
                }
                var reusable = Dictionary(uniqueKeysWithValues: plans.map { ($0.id, $0) })
                if inFlight.isEmpty {
                    try Task.checkCancellation()
                    if interrupted { throw CancellationError() }
                    guard pending > 0 else { break }
                    progress.idle()
                    try await Task.sleep(for: .milliseconds(50))
                } else if let outcome = try await group.next() {
                    inFlight.remove(outcome.id)
                    reusable.removeValue(forKey: outcome.id)
                    if let result = outcome.result {
                        last = result
                        progress.complete(outcome.id, chunks: result.narration.chunks.count)
                        onArticleComplete(result)
                    }
                    if let failure = outcome.failure { failed.append(failure) }
                    if outcome.interrupted { interrupted = true; group.cancelAll() }
                }
                if !Task.isCancelled && !interrupted {
                    let next = try await waitingBatch(stateRoot: storage.stateRoot, allowingRunning: true, previous: reusable,
                                                      cpuExecutor: cpuExecutor, onQueueChange: onQueueChange)
                    failed += next.failed
                    plans = next.ready
                }
            }
            try Task.checkCancellation()
            if interrupted { throw CancellationError() }
            return QueueBatchResult(lastResult: last, progress: progress.finish(), failedItems: failed)
        }
    }
    private func runPipelineArticle(_ item: QueuePlan, storage: ManagedSpeechStorage,
                                    backend: @Sendable (Episode) throws -> any TTSBackend, context: SpeechArticleContext,
                                    cpuExecutor: (any NarrationCPUExecutor)?, delivery: DeliverySettings?, progress: SpeechDrainProgress,
                                    onQueueChange: @escaping @Sendable (SpeechQueueItem) -> Void) async -> SpeechArticleOutcome {
        defer { context.finishSpeech() }
        var claimed = false
        do {
            // Keep the next row removable/Ready until the current speech turn ends.
            if let previous = context.previous { try await previous.wait() }
            try Task.checkCancellation()
            _ = try reconcileMissingAudio(storage: storage)
            let episode: Episode
            switch try await claimPlan(item, stateRoot: storage.stateRoot, allowingRunning: true,
                                       cpuExecutor: cpuExecutor, onQueueChange: onQueueChange) {
            case .started(let current, let chunks):
                episode = current
                claimed = true
                progress.start(item.id, chunks: chunks)
            case .failed(let row): return SpeechArticleOutcome(id: item.id, failure: row)
            case .skipped: return SpeechArticleOutcome(id: item.id)
            }
            let result = try await runClaimed(episode, storage: storage,
                provider: { context.pipeline.provider(try backend(episode)) }, control: context.control,
                delivery: delivery, context: context, onQueueChange: onQueueChange) { progress.update(item.id, $0) }
            return SpeechArticleOutcome(id: item.id, result: result)
        } catch {
            let interrupted = error is CancellationError || error as? RelayError == .interrupted
            if !claimed && !interrupted,
               let row = try? finishQueued(item.id, state: .failed,
                    error: (error as? RelayError)?.localizedDescription ?? "The queued article could not be started.", stateRoot: storage.stateRoot) {
                progress.start(item.id, chunks: item.chunks); onQueueChange(row)
            }
            let failure = interrupted ? nil : try? queueMetadata(stateRoot: storage.stateRoot).first(where: { $0.id == item.id })
            return SpeechArticleOutcome(id: item.id, failure: failure, interrupted: interrupted)
        }
    }
    func abandonInterruptedWork(episodeID: String, storage: ManagedSpeechStorage, pipeline: SingleWorkerSpeechPipeline? = nil) throws {
        let root = storage.stateRoot
        try ManagedSpeechStorage.validateLibrary(stateRoot: root)
        guard UUID(uuidString: episodeID) != nil else { throw RelayError.setup("The interrupted episode is invalid.") }
        let p = storage.profile
        let lease: PipelineLease?
        if let pipeline { try pipeline.ensureLease(p.database); lease = nil }
        else { lease = try PipelineLease(database: p.database) }
        defer { lease?.release() }
        let store = try metadataWriter(root)
        guard let episode = try store.episodes(resolveSnapshots: false).first(where: { $0.id == episodeID }) else {
            throw RelayError.setup("The interrupted episode is unavailable.")
        }
        guard Files.samePath(episode.settings.database, p.database), Files.samePath(episode.settings.feed, p.feed),
              Files.samePath(episode.settings.work, p.work), episode.settings.backendSelector == "reviewed-article-speech",
              episode.settings.webdavURL == nil else {
            throw RelayError.setup("The interrupted work does not match this library.")
        }
        let directory = p.work.appendingPathComponent(episodeID)
        guard Files.contains(p.work, directory), Files.contains(storage.temporaryRoot, directory),
              !Files.hasSymlink(directory, below: storage.temporaryRoot) else {
            throw RelayError.setup("Interrupted work storage is invalid; nothing was removed.")
        }
        let destination = episode.settings.audio.appendingPathComponent(episodeID + ".m4a")
        guard episode.stage != .published, !FileManager.default.fileExists(atPath: destination.path) else { return }
        var info = stat()
        if lstat(directory.path, &info) == 0 {
            guard (info.st_mode & S_IFMT) == S_IFDIR, info.st_uid == geteuid() else {
                throw RelayError.setup("Interrupted work storage is invalid; nothing was removed.")
            }
            try FileManager.default.removeItem(at: directory)
        } else if errno != ENOENT {
            throw RelayError.setup("Unfinished working files are inaccessible. Restore temporary-storage access before discarding them; saved article text is preserved.")
        }
        var reset = episode
        reset.encodedHash = nil; reset.audioHash = nil; reset.info = nil
        reset.synthesisFingerprint = nil; reset.publicationDate = nil; reset.stage = .extracted
        try store.execute("BEGIN IMMEDIATE")
        do {
            try store.execute("DELETE FROM chunks WHERE article_id=?", [episodeID])
            try store.execute("UPDATE episodes SET record=? WHERE id=?", [String(decoding: try Files.json(reset), as: UTF8.self), episodeID])
            try store.execute("COMMIT")
        } catch { try? store.execute("ROLLBACK"); throw error }
    }
}

private final class ObservedChunks: @unchecked Sendable {
    private let lock = NSLock()
    private var chunks = 0
    func set(_ value: Int) { lock.withLock { chunks = value } }
    var value: Int { lock.withLock { chunks } }
}
