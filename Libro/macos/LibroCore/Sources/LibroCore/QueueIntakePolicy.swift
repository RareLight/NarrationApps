import Foundation
import DocumentProcessing
import ProcessingPipeline

public enum ExistingOutputChoice: Sendable { case overwrite, skip, cancel }

/// Decide at batch start, after destinations have been checked again. Approval
/// covers only outputs present in that snapshot; late arrivals remain protected.
public struct QueueProcessingSelection: Sendable {
    public let documents: [PlannedDocument]
    public let skipped: Set<UUID>
    public let replaceExisting: Bool

    public func validateSize() throws {
        try LibroBatchRecovery.validateSize(documents.count)
    }

    public init?(plans: [PlannedDocument], choice: ExistingOutputChoice) {
        guard choice != .cancel else { return nil }
        replaceExisting = choice == .overwrite
        let skippedIDs = choice == .skip ? Set(plans.filter(\.replacesExisting).map(\.id)) : []
        skipped = skippedIDs
        documents = plans.filter { !skippedIDs.contains($0.id) }
    }
}

/// Immutable membership for the lifetime of a captured batch. Reordering
/// changes only the presentation order, never the captured inputs.
public struct ActiveDocumentIndex: Sendable {
    public let ids: Set<UUID>
    public let plans: [UUID: PlannedDocument]

    public init(_ documents: [PlannedDocument]) {
        plans = Dictionary(uniqueKeysWithValues: documents.map { ($0.id, $0) })
        ids = Set(plans.keys)
    }

    public func displayed(order: [UUID], documents: [InputDocument]) -> [InputDocument] {
        order.compactMap { plans[$0]?.input } + documents.filter { !ids.contains($0.id) }
    }
}

public enum QueueIntakePolicy {
    /// Intake canonicalizes source paths but assigns fresh IDs after relaunch.
    /// Keep the row's position and the journal's identity. Resume is also an
    /// explicit import, so a later scan must still discover these inputs.
    public static func mergeRecovery(_ restored: [InputDocument], into documents: inout [InputDocument],
                                     roots: inout [URL], removed: inout Set<String>) -> [UUID: UUID] {
        var positions = Dictionary(uniqueKeysWithValues: documents.indices.map { (documents[$0].source.path, $0) })
        var knownRoots = Set(roots.map(\.path))
        var replacements: [UUID: UUID] = [:]
        for input in restored {
            let path = input.source.path
            removed.remove(path)
            if knownRoots.insert(path).inserted { roots.append(input.source) }
            if let index = positions[path] {
                let previous = documents[index].id
                if previous != input.id { replacements[previous] = input.id }
                documents[index] = input
            } else {
                positions[path] = documents.count
                documents.append(input)
            }
        }
        return replacements
    }

    /// Re-adding a finished source queues it again without duplicating its row or
    /// changing an active batch. Re-scanning older roots must not requeue them.
    public static func requeuedIDs(documents: [InputDocument], selected: [URL], active: Set<UUID>) -> Set<UUID> {
        let paths = selected.map { source in
            let isAlias = (try? source.resourceValues(forKeys: [.isAliasFileKey]))?.isAliasFile == true
            let target = isAlias ? ((try? URL(resolvingAliasFileAt: source, options: [.withoutUI, .withoutMounting])) ?? source) : source
            return target.standardizedFileURL.resolvingSymlinksInPath().path
        }
        return Set(documents.filter { document in
            !active.contains(document.id) && paths.contains {
                document.source.path == $0 || document.source.path.hasPrefix($0 + "/")
            }
        }.map(\.id))
    }
}
