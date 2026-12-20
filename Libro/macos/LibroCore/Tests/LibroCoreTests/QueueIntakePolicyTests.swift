import XCTest
@testable import LibroCore

final class QueueIntakePolicyTests: XCTestCase {
    func testResumeAfterReimportKeepsCapturedIdentityAcrossRescans() throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = ["first.txt", "book.txt", "last.txt", "recovered.txt", "later.txt"].map { root.appendingPathComponent($0) }
        for file in files { try Data("Synthetic prose".utf8).write(to: file) }
        var restored = try InputCollector.collect([files[1], files[3]]).documents
        restored[0].textEncoding = .utf8
        var roots = Array(files.prefix(3))
        let live = try InputCollector.collect(roots).documents
        var documents = [live[1], live[0], live[2]]
        var removed: Set<String> = [files[3].path, "unrelated"]
        let replacements = QueueIntakePolicy.mergeRecovery(restored, into: &documents, roots: &roots, removed: &removed)
        XCTAssertEqual(replacements, [live[0].id: restored[0].id])
        XCTAssertEqual(documents, [live[1], restored[0], live[2], restored[1]])
        XCTAssertEqual(removed, ["unrelated"])
        XCTAssertTrue(QueueIntakePolicy.mergeRecovery(restored, into: &documents, roots: &roots, removed: &removed).isEmpty)
        XCTAssertEqual(roots.count, 4)
        XCTAssertEqual(Set(documents.map(\.source.path)).count, 4)
        let rescanned = try InputCollector.collect(roots + [files[4]]).documents
        XCTAssertEqual(Set(rescanned.map(\.source)), Set(files))
    }

    func testLimitAppliesAfterSkippingAndIndexPreservesOrder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("keep".utf8).write(to: root.appendingPathComponent("0.wav"))
        let inputs = (0...1000).map { index in
            InputDocument(source: root.appendingPathComponent("\(index).txt"), kind: .text, relativePath: "\(index).txt")
        }
        let plans = try BatchPlanner.plan(inputs, output: root, format: .wav)
        let skip = try XCTUnwrap(QueueProcessingSelection(plans: plans, choice: .skip))
        XCTAssertEqual(skip.documents.count, 1000)
        XCTAssertNoThrow(try skip.validateSize())
        XCTAssertNoThrow(try QueueProcessingSelection(plans: Array(plans.prefix(999)), choice: .overwrite)?.validateSize())
        XCTAssertThrowsError(try QueueProcessingSelection(plans: plans, choice: .overwrite)?.validateSize())
        for size in [100, 500, 1000] {
            let jobs = Array(skip.documents.prefix(size))
            let active = ActiveDocumentIndex(jobs)
            let order = jobs.reversed().map(\.id)
            XCTAssertEqual(active.displayed(order: order, documents: inputs).map(\.id),
                           order + [inputs[0].id] + inputs.dropFirst(size + 1).map(\.id))
            XCTAssertEqual(active.ids.count, size)
        }
    }

    func testProcessingChoicesKeepExistingFilesUntilExplicitOverwrite() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let inputs = ["Existing.txt", "New.txt"].map {
            InputDocument(source: root.appendingPathComponent($0), kind: .text, relativePath: $0)
        }
        let destination = root.appendingPathComponent("Existing.wav")
        let original = Data("keep this completed audio".utf8)
        try original.write(to: destination)
        let plans = try BatchPlanner.plan(inputs, output: root)
        let skip = try XCTUnwrap(QueueProcessingSelection(plans: plans, choice: .skip))
        XCTAssertEqual(skip.documents.map(\.id), [inputs[1].id])
        XCTAssertEqual(skip.skipped, [inputs[0].id])
        XCTAssertFalse(skip.replaceExisting)
        let replace = try XCTUnwrap(QueueProcessingSelection(plans: plans, choice: .overwrite))
        let request = BatchRequest(documents: replace.documents, outputDirectory: root, workspace: root,
            settings: .init(), replaceExisting: replace.replaceExisting)
        XCTAssertEqual(request.approvedReplacements, [inputs[0].id])
        XCTAssertEqual(replace.documents.map(\.id), inputs.map(\.id))
        XCTAssertNil(QueueProcessingSelection(plans: plans, choice: .cancel))
        XCTAssertEqual(try Data(contentsOf: destination), original)
        XCTAssertTrue(try XCTUnwrap(QueueProcessingSelection(plans: [plans[0]], choice: .skip)).documents.isEmpty)
        // Files created after queue planning appear in the fresh batch-start plan.
        try Data("late audio".utf8).write(to: root.appendingPathComponent("New.wav"))
        let refreshed = try BatchPlanner.plan(inputs, output: root)
        XCTAssertTrue(try XCTUnwrap(QueueProcessingSelection(plans: refreshed, choice: .skip)).documents.isEmpty)
        XCTAssertFalse(request.approvedReplacements.contains(inputs[1].id))
    }

    func testExplicitReadditionDoesNotRequeueUnrelatedOrActiveSources() {
        let root = URL(fileURLWithPath: "/private/tmp/queue-policy")
        let documents = ["old.txt", "book.epub", "folder/chapter.md", "folder-other.txt"].map {
            InputDocument(source: root.appendingPathComponent($0), kind: DocumentKind.identify(root.appendingPathComponent($0))!, relativePath: $0)
        }
        XCTAssertEqual(QueueIntakePolicy.requeuedIDs(documents: documents, selected: [documents[1].source], active: []), [documents[1].id])
        XCTAssertEqual(QueueIntakePolicy.requeuedIDs(documents: documents, selected: [root.appendingPathComponent("folder")], active: []), [documents[2].id])
        XCTAssertEqual(QueueIntakePolicy.requeuedIDs(documents: documents, selected: [root], active: [documents[0].id]), Set(documents.dropFirst().map(\.id)))
    }
}
