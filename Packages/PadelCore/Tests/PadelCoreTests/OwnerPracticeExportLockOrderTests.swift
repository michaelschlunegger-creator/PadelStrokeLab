import Darwin
import Foundation
import Testing
@testable import PadelCore

// Proposed internal write overload forwards onTransactionContention to the existing
// RecordingLocalTransaction observer; public production calls retain nil/default.
@Suite(.serialized) struct OwnerPracticeExportLockOrderTests {
    @Test func bundleExportDoesNotOwnNotesWhileWaitingForRealRawImport() throws {
        let f = try ExportOrderFixture(), state = ExportOrderResults()
        let ready = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        let contended = DispatchSemaphore(value: 0), workers = DispatchGroup()
        defer { release.signal(); #expect(workers.wait(timeout: .now() + 10) == .success) }
        workers.enter()
        let importer = Thread {
            defer { workers.leave() }
            do {
                _ = try RecordingArchive.importBundle(from: f.archive, rawRoot: f.source.paths.rawRoot,
                    notesRoot: f.source.paths.notesRoot, beforeAnnotations: {
                        ready.signal()
                        guard release.wait(timeout: .now() + 10) == .success,
                              state.notesAvailable == true else { throw ExportOrderStop.invertedOrTimedOut }
                    }, beforeReceipt: {})
                state.finishImport(nil)
            } catch { state.finishImport(error) }
        }
        importer.start()
        let staged = ready.wait(timeout: .now() + 10) == .success
        #expect(staged); guard staged else { return }
        workers.enter()
        let exporter = Thread {
            defer { workers.leave() }
            do {
                _ = try OwnerPracticeBundle.write(telemetry: f.source.telemetry, rawRoot: f.source.paths.rawRoot,
                    notesRoot: f.source.paths.notesRoot, revision: 1, heartRate: .excludedByOwner,
                    destination: f.export, onTransactionContention: {
                        let fd = open(f.source.paths.notesRoot.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                        let available = fd >= 0 && flock(fd, LOCK_EX | LOCK_NB) == 0
                        if available { flock(fd, LOCK_UN) }
                        if fd >= 0 { close(fd) }
                        state.recordNotes(available); contended.signal()
                    })
                state.finishExport(nil)
            } catch { state.finishExport(error) }
        }
        exporter.start()
        defer { withExtendedLifetime((importer, exporter)) {} }
        #expect(contended.wait(timeout: .now() + 10) == .success)
        #expect(state.notesAvailable == true)
        #expect(!FileManager.default.fileExists(atPath: f.export.path))
        release.signal()
        let finished = workers.wait(timeout: .now() + 10) == .success
        #expect(finished); guard finished else { return }
        #expect(state.importSucceeded && state.exportSucceeded)
        #expect(state.errors.isEmpty)
        let target = try o8Directory(f.temporary.root, "verified-target")
        let receipt = try o8Publish(f.export, to: target)
        #expect(receipt.recordingIDs == f.source.contexts.map(\.recordingID))
        let notes = try SessionAnnotationsStore(root: f.source.paths.notesRoot)
        let timeline = try notes.loadTimeline(recordingID: f.source.contexts[0].recordingID)
        let labels = try notes.loadLabels(recordingID: f.source.contexts[0].recordingID)
        #expect(timeline == f.source.timelines[0])
        #expect(labels == f.source.labels[0])
    }

    @Test func externalNotesConflictReleasesExportTransactionsAndAllowsRetry() throws {
        let f = try ExportOrderFixture(), paths = f.source.paths
        let originalsBefore = try f.originalPayload()
        let notes = try AnnotationFiles.root(paths.notesRoot)
        defer { flock(notes, LOCK_UN); close(notes) }
        #expect(flock(notes, LOCK_EX | LOCK_NB) == 0)
        #expect(throws: OwnerPracticeBundleError.unavailable) { _ = try f.write() }
        #expect(!FileManager.default.fileExists(atPath: f.export.path))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: f.source.base.path)
        #expect(!leftovers.contains { $0.hasPrefix(".owner-export-") })
        let originalsAfter = try f.originalPayload()
        #expect(originalsAfter == originalsBefore, "Notes contention must preserve all original raw/notes bytes")
        for context in f.source.contexts {
            let transaction = try RecordingLocalTransaction(recordingID: context.recordingID,
                notesRoot: paths.notesRoot, nonblocking: true)
            try transaction.requireAvailable(); withExtendedLifetime(transaction) {}
        }
        flock(notes, LOCK_UN)
        _ = try f.write()
        let target = try o8Directory(f.temporary.root, "retry-target")
        let receipt = try o8Publish(f.export, to: target)
        #expect(receipt.recordingIDs == f.source.contexts.map(\.recordingID))
    }
}

private enum ExportOrderStop: Error { case invertedOrTimedOut }
private final class ExportOrderFixture: @unchecked Sendable {
    let temporary: RecordingDirectoryFixture, source: O8Fixture
    let archive: URL, export: URL
    init() throws {
        let temporary = try RecordingDirectoryFixture()
        source = try O8Fixture(o8Directory(temporary.root, "source"), count: 1, heartRate: false)
        archive = temporary.root.appendingPathComponent("source.pslrecording")
        export = source.base.appendingPathComponent("concurrent.pslpractice")
        _ = try RecordingArchive.write(recordingID: source.contexts[0].recordingID, rawRoot: source.paths.rawRoot,
            timeline: source.timelines[0], destination: archive, labels: source.labels[0])
        self.temporary = temporary
    }
    func write() throws -> OwnerPracticeReceipt {
        try OwnerPracticeBundle.write(telemetry: source.telemetry, rawRoot: source.paths.rawRoot,
            notesRoot: source.paths.notesRoot, revision: 1, heartRate: .excludedByOwner, destination: export)
    }
    func originalPayload() throws -> [String: Data] {
        let coordinationLocks = Set(source.contexts.flatMap { context in
            ["raw/.capture-\(context.recordingID.uuidString).lock",
             "notes/.transactions/\(context.recordingID.uuidString).lock"]
        })
        var result: [String: Data] = [:]
        for (prefix, root) in [("raw", source.paths.rawRoot), ("notes", source.paths.notesRoot)] {
            let observed = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
            let files = try #require(observed)
            for case let file as URL in files {
                let attributes = try file.resourceValues(forKeys: [.isRegularFileKey])
                guard attributes.isRegularFile == true else { continue }
                let key = prefix + "/" + String(file.path.dropFirst(root.path.count + 1))
                if !coordinationLocks.contains(key) { result[key] = try Data(contentsOf: file) }
            }
        }
        return result
    }
}
private final class ExportOrderResults: @unchecked Sendable {
    private let lock = NSLock()
    private var available: Bool?, imported = false, exported = false, failures: [String] = []
    var notesAvailable: Bool? { lock.withLock { available } }
    var importSucceeded: Bool { lock.withLock { imported } }
    var exportSucceeded: Bool { lock.withLock { exported } }
    var errors: [String] { lock.withLock { failures } }
    func recordNotes(_ value: Bool) { lock.withLock { available = value } }
    func finishImport(_ error: (any Error)?) {
        lock.withLock { imported = error == nil; if let error { failures.append("import: \(error)") } }
    }
    func finishExport(_ error: (any Error)?) {
        lock.withLock { exported = error == nil; if let error { failures.append("export: \(error)") } }
    }
}
