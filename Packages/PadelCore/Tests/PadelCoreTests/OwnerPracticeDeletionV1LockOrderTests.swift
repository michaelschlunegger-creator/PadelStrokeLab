import Darwin
import Foundation
import Testing
@testable import PadelCore

@Suite(.serialized) struct OwnerPracticeDeletionV1LockOrderTests {
    @Test func waitingDeletionLeavesNotesAvailableForTheRealImporter() throws {
        let f = try V1LockOrderFixture(), paths = f.value.phonePaths
        let id = f.value.binding.recordingID, state = V1LockOrderResults()
        let raw = paths.rawRoot.appendingPathComponent(id.uuidString)
        let notes = paths.notesRoot.appendingPathComponent(id.uuidString)
        let rawBefore = try f.value.files(raw), notesBefore = try f.value.files(notes)
        let atAnnotations = DispatchSemaphore(value: 0), releaseImport = DispatchSemaphore(value: 0)
        let contended = DispatchSemaphore(value: 0), workers = DispatchGroup()
        defer {
            releaseImport.signal()
            #expect(workers.wait(timeout: .now() + 10) == .success, "Workers must leave all real locks")
        }
        workers.enter()
        let importer = Thread {
            defer { workers.leave() }
            do {
                _ = try RecordingArchive.importBundle(from: f.archive, rawRoot: paths.rawRoot,
                    notesRoot: paths.notesRoot, beforeAnnotations: {
                        atAnnotations.signal()
                        guard releaseImport.wait(timeout: .now() + 10) == .success else { throw V1LockOrderStop.timeout }
                        // On the inverted baseline, abort before entering its deadlock.
                        guard state.notesAvailable == true else { throw V1LockOrderStop.invertedOrder }
                    }, beforeReceipt: {})
                state.finishImport(nil)
            } catch { state.finishImport(error) }
        }
        importer.start()
        let staged = atAnnotations.wait(timeout: .now() + 10) == .success
        #expect(staged)
        guard staged else { return }
        workers.enter()
        let deletion = Thread {
            defer { workers.leave() }
            do {
                _ = try OwnerPracticeDeletion.perform(command: f.command, base: f.value.phoneBase,
                    device: .phone, channel: f.value.phone, onLeaseContention: {
                        let fd = open(paths.notesRoot.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                        let available = fd >= 0 && flock(fd, LOCK_EX | LOCK_NB) == 0
                        if available { flock(fd, LOCK_UN) }
                        if fd >= 0 { close(fd) }
                        state.recordNotes(available)
                        contended.signal()
                    })
                state.finishDeletion(nil)
            } catch { state.finishDeletion(error) }
        }
        deletion.start()
        defer { withExtendedLifetime((importer, deletion)) {} }
        #expect(contended.wait(timeout: .now() + 10) == .success)
        #expect(state.notesAvailable == true, "Deletion must not hold notes while waiting for the import transaction")
        #expect(try f.value.files(raw) == rawBefore)
        #expect(try f.value.files(notes) == notesBefore)
        #expect(try OwnerPracticeDeletion.status(base: f.value.phoneBase, practiceID: f.command.practiceID) == nil)
        releaseImport.signal()
        let finished = workers.wait(timeout: .now() + 10) == .success
        #expect(finished)
        guard finished else { return }
        #expect(state.importSucceeded, "The real importer must publish its notes and receipt before deletion")
        #expect(state.deletionSucceeded, "The waiting v1 deletion must finish after import releases ownership")
        #expect(state.errors.isEmpty)
        try f.assertDeleted()
    }

    @Test(arguments: [false, true])
    func busyNotesOrPublicationReleasesTransactionsWithoutDeletion(publicationBusy: Bool) throws {
        let f = try V1LockOrderFixture(), paths = f.value.phonePaths
        let before = try f.payload()
        let notes = try AnnotationFiles.root(paths.notesRoot)
        defer { flock(notes, LOCK_UN); close(notes) }
        var publication: OwnerPracticePublicationLease?
        if publicationBusy {
            publication = try OwnerPracticeReceiptStore(base: f.value.phoneBase).acquirePublicationLease()
        } else {
            #expect(flock(notes, LOCK_EX | LOCK_NB) == 0)
        }
        defer { withExtendedLifetime(publication) {} }
        var persisted = false
        let attempt = {
            _ = try f.value.delete(f.command, fault: { if $0 == .intentPersisted { persisted = true } })
        }
        if publicationBusy { #expect(throws: OwnerPracticeBundleError.unavailable, performing: attempt) }
        else { #expect(throws: OwnerTelemetryError.unavailable, performing: attempt) }
        #expect(!persisted)
        #expect(try OwnerPracticeDeletion.status(base: f.value.phoneBase, practiceID: f.command.practiceID) == nil)
        #expect(try f.payload() == before)
        for id in f.command.recordingIDs {
            let transaction = try RecordingLocalTransaction(recordingID: id, notesRoot: paths.notesRoot, nonblocking: true)
            try transaction.requireAvailable()
            withExtendedLifetime(transaction) {}
        }
        flock(notes, LOCK_UN)
        withExtendedLifetime(publication) {}; publication = nil
        _ = try f.value.delete(f.command)
        try f.assertDeleted()
    }
}

private enum V1LockOrderStop: Error { case timeout, invertedOrder }

// Initialized fully before either worker starts; no fixture/channel mutation is concurrent.
private final class V1LockOrderFixture: @unchecked Sendable {
    let value: VideoMotionG1Fixture
    let archive: URL
    let command: OwnerPracticeDeletionCommand
    init() throws {
        let f = try VideoMotionG1Fixture()
        try f.addRaw(); try f.terminalMedia()
        let id = f.binding.recordingID
        let notes = try SessionAnnotationsStore(root: f.watchPaths.notesRoot)
        let observedTimeline = try notes.loadTimeline(recordingID: id)
        let timeline = try #require(observedTimeline)
        archive = f.temporary.root.appendingPathComponent("legacy-order.pslrecording")
        _ = try RecordingArchive.write(recordingID: id, rawRoot: f.watchPaths.rawRoot,
            timeline: timeline, destination: archive)
        _ = try RecordingArchive.importBundle(from: archive, rawRoot: f.phonePaths.rawRoot, notesRoot: f.phonePaths.notesRoot)
        command = try f.command(); value = f
    }
    func payload() throws -> [String: Data] {
        try value.files(value.phoneBase).filter { !$0.key.hasSuffix(".lock") }
    }
    func assertDeleted() throws {
        let observedStatus = try OwnerPracticeDeletion.status(base: value.phoneBase, practiceID: command.practiceID)
        let status = try #require(observedStatus)
        #expect(status.command == command && status.localComplete && !status.peerComplete)
        for id in command.recordingIDs {
            #expect(!FileManager.default.fileExists(atPath: value.phonePaths.rawRoot.appendingPathComponent(id.uuidString).path))
            #expect(!FileManager.default.fileExists(atPath: value.phonePaths.notesRoot.appendingPathComponent(id.uuidString).path))
            let transaction = try RecordingLocalTransaction(recordingID: id, notesRoot: value.phonePaths.notesRoot, nonblocking: true)
            #expect(throws: RecordingLocalCopyError.deletedOnPhone) { try transaction.requireAvailable() }
        }
    }
}

private final class V1LockOrderResults: @unchecked Sendable {
    private let lock = NSLock()
    private var available: Bool?, imported = false, deleted = false, failures: [String] = []
    var notesAvailable: Bool? { lock.withLock { available } }
    var importSucceeded: Bool { lock.withLock { imported } }
    var deletionSucceeded: Bool { lock.withLock { deleted } }
    var errors: [String] { lock.withLock { failures } }
    func recordNotes(_ value: Bool) { lock.withLock { available = value } }
    func finishImport(_ error: (any Error)?) {
        lock.withLock { imported = error == nil; if let error { failures.append("import: \(error)") } }
    }
    func finishDeletion(_ error: (any Error)?) {
        lock.withLock { deleted = error == nil; if let error { failures.append("deletion: \(error)") } }
    }
}
