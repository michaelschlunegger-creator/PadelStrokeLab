import Foundation
import Testing
@testable import PadelCore

@Suite(.serialized) struct RecordingRawOperationCompletionTests {
    @Test(arguments: ["phone", "watch"])
    func cleanupRetryHonorsOnlyItsOwnDeletionMarker(device: String) throws {
        let (fixture, paths, _, _) = try archiveFixture()
        defer { withExtendedLifetime(fixture) {} }
        let id = recordingTestID
        let raw = paths.rawRoot.appendingPathComponent(id.uuidString)
        let obstruction = raw.appendingPathComponent("z-unexpected-directory")
        try FileManager.default.createDirectory(at: obstruction, withIntermediateDirectories: false)
        func remove(_ local: String) throws {
            if local == "phone" {
                try RecordingLocalCopies.deleteLegacyPhoneCopy(recordingID: id, paths: paths, connectivity: nil)
            } else {
                try RecordingLocalCopies.deleteWatchCopy(recordingID: id, paths: paths, cancelTransfers: {})
            }
        }
        #expect(throws: (any Error).self) { try remove(device) }
        let marker = paths.notesRoot.appendingPathComponent(".transactions/" + id.uuidString + ".deleted.json")
        let before = try Data(contentsOf: marker)
        #expect(throws: (any Error).self) { try remove(device == "watch" ? "phone" : "watch") }
        #expect(throws: (any Error).self) {
            try RecordingLocalCopies.withLegacyRecording(recordingID: id, paths: paths, connectivity: nil) {}
        }
        try FileManager.default.removeItem(at: obstruction)
        try remove(device)
        #expect(!FileManager.default.fileExists(atPath: raw.path))
        #expect(try Data(contentsOf: marker) == before)
    }

    @Test(arguments: ["directory", "file"])
    func detachedTransactionCannotPublishTombstone(kind: String) throws {
        let (fixture, paths, _, _) = try archiveFixture()
        defer { withExtendedLifetime(fixture) {} }
        let id = recordingTestID, transaction = try RecordingLocalTransaction(recordingID: id, notesRoot: paths.notesRoot)
        let ledger = paths.notesRoot.appendingPathComponent(".transactions")
        let moved = kind == "file" ? ledger.appendingPathComponent(id.uuidString + ".lock") : ledger
        try FileManager.default.moveItem(at: moved, to: fixture.root.appendingPathComponent("detached"))
        let replacement = try RecordingLocalTransaction(recordingID: id, notesRoot: paths.notesRoot)
        defer { withExtendedLifetime(replacement) {} }
        #expect(throws: (any Error).self) { try transaction.requireAvailable() }
        #expect(throws: (any Error).self) { try transaction.markDeleted(device: "phone") }
        try replacement.requireAvailable()
    }

    @Test(arguments: ["allowed", "ingress", "lastGate", "detached", "newOwner"])
    func activationRevalidatesBeforeTransportCommit(mode: String) throws {
        let (fixture, paths, timeline, _) = try archiveFixture()
        defer { withExtendedLifetime(fixture) {} }
        let id = recordingTestID
        let connection = RecordingConnectivity(paths: paths, backgroundStateProvider: nil, backgroundTimeout: 5)
        let completion = RawCompletionProbe(keeping: fixture)
        connection.queueLegacy(recordingID: id, timeline: timeline) { completion.finish() }
        try #require(completion.terminal.wait(timeout: .now() + 5) == .success)
        let command = try OwnerPracticeDeletionCommand.wholePractice(operationID: UUID(), authority: ownerTestIdentity(),
            practiceID: UUID(), recordingIDs: [], requester: .watch)
        let bytes = try command.encoded()
        connection.onPracticeDeletion = { _ in throw OwnerPracticeBundleError.unavailable }
        let ledger = try RecordingTransferLedger(root: paths.outboxRoot)
        let initial = try ledger.load(id)
        try #require(initial?.state == .queued)
        if mode == "newOwner" {
            let store = try VideoMotionStore(base: fixture.root)
            _ = try store.create(videoTestBinding(recordingID: id), authority: ownerTestIdentity())
            store.close()
        }
        var prepared = 0, sent = 0
        let previous = try Data(contentsOf: paths.outboxRoot.appendingPathComponent(id.uuidString + ".transfer.json"))
        var observedTransition = false
        connection.resumeRawTransfers(afterTransition: {
            if mode == "lastGate" {
                observedTransition = (try? ledger.load(id)?.state) == .transferring
                connection.receiveUserInfo(["kind": "PSLOwnerPracticeDelete2", "payload": bytes])
            }
        }) { _ in
            prepared += 1
            if mode == "ingress" {
                connection.receiveUserInfo(["kind": "PSLOwnerPracticeDelete2", "payload": bytes])
            } else if mode == "detached" {
                let old = paths.notesRoot.appendingPathComponent(".transactions")
                try FileManager.default.moveItem(at: old, to: fixture.root.appendingPathComponent("detached"))
            }
            return { sent += 1 }
        }
        #expect(prepared == (mode == "newOwner" ? 0 : 1))
        #expect(sent == (mode == "allowed" ? 1 : 0))
        if mode == "lastGate" {
            #expect(observedTransition)
            #expect(try Data(contentsOf: paths.outboxRoot.appendingPathComponent(id.uuidString + ".transfer.json")) == previous)
        }
        let retained = try ledger.load(id)
        #expect(retained?.state == (mode == "allowed" ? .transferring : .queued))
    }

    @Test func deniedOfflineRequeuePreservesLedgerAndArchive() throws {
        let (fixture, paths, timeline, _) = try archiveFixture()
        let connection = RecordingConnectivity(paths: paths, backgroundStateProvider: nil, backgroundTimeout: 5)
        func enqueue() throws {
            let completion = RawCompletionProbe(keeping: fixture)
            connection.queueLegacy(recordingID: recordingTestID, timeline: timeline) { completion.finish() }
            try #require(completion.terminal.wait(timeout: .now() + 5) == .success)
        }
        try enqueue()
        let stored = try RecordingTransferLedger(root: paths.outboxRoot).load(recordingTestID)
        let record = try #require(stored)
        try #require(record.state == .queued)
        let files = try nsbTree(paths.outboxRoot)
        let store = try VideoMotionStore(base: fixture.root)
        _ = try store.create(videoTestBinding(recordingID: recordingTestID), authority: ownerTestIdentity())
        store.close()
        try enqueue()
        let after = try nsbTree(paths.outboxRoot)
        #expect(after == files)
        var sent = false
        #expect(throws: (any Error).self) {
            try RecordingLocalCopies.withLegacyRecording(recordingID: recordingTestID, paths: paths, connectivity: connection) {
                sent = true
            }
        }
        #expect(!sent)
    }

    @Test(arguments: ["queue", "delete"])
    func delayedOperationCannotUseAbsenceBeforePublication(kind: String) throws {
        let (fixture, paths, timeline, _) = try archiveFixture()
        let connection = RecordingConnectivity(paths: paths, backgroundStateProvider: nil, backgroundTimeout: 5)
        let completion = RawCompletionProbe(keeping: fixture), gate = RawCompletionGate()
        defer { gate.release() }
        let id = recordingTestID
        let metadata = paths.rawRoot.appendingPathComponent(id.uuidString).appendingPathComponent("metadata.json")
        let before = try Data(contentsOf: metadata)
        try #require(connection.submit(id: nil) { gate.hold() })
        try #require(gate.entered.wait(timeout: .now() + 5) == .success)
        if kind == "queue" {
            connection.queueLegacy(recordingID: id, timeline: timeline) { completion.finish() }
        } else {
            connection.deleteWatchCopy(recordingID: id) { result in
                if case .success = result { Issue.record("Combined data was deleted") }
                completion.finish()
            }
        }
        let store = try VideoMotionStore(base: fixture.root)
        _ = try store.create(videoTestBinding(recordingID: id), authority: ownerTestIdentity())
        store.close()
        gate.release()
        try #require(completion.terminal.wait(timeout: .now() + 5) == .success)
        #expect(completion.count == 1 && !gate.timedOut)
        #expect(try Data(contentsOf: metadata) == before)
        #expect(try RecordingTransferLedger(root: paths.outboxRoot).load(id) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: paths.outboxRoot.path).isEmpty)
        try RecordingLocalTransaction(recordingID: id, notesRoot: paths.notesRoot).requireAvailable()
    }

    @Test func lateVideoAndPreparedReceiptCannotResurrectDeletedRecording() throws {
        let f = try VideoMotionG1Fixture()
        let source = try O8Fixture(o8Directory(f.temporary.root, "receipt-source"))
        let (bundle, receipt) = try source.write()
        let id = try #require(receipt.recordingIDs.first { $0 != f.binding.recordingID })
        let pending = try OwnerPracticeBundle.prepareImport(from: bundle, destinationBase: f.phoneBase)
        #expect(throws: (any Error).self) {
            try RecordingLocalCopies.deleteLegacyPhoneCopy(recordingID: id, paths: f.phonePaths, connectivity: nil)
        }
        pending.cancel()
        try RecordingLocalCopies.deleteLegacyPhoneCopy(recordingID: id, paths: f.phonePaths, connectivity: nil)
        #expect(throws: (any Error).self) {
            let delayed = try OwnerPracticeBundle.prepareImport(from: bundle, destinationBase: f.phoneBase)
            defer { delayed.cancel() }
            try delayed.renameForPublication()
        }
        let store = try VideoMotionStore(base: f.phoneBase)
        defer { store.close() }
        let binding = try videoTestBinding(recordingID: id)
        #expect(throws: (any Error).self) { try store.create(binding, authority: ownerTestIdentity()) }
        #expect(!FileManager.default.fileExists(atPath: store.directoryURL.appendingPathComponent("recording-" + id.uuidString.lowercased()).path))
    }

    @Test(arguments: ["success", "verified", "archiveFailure", "capacity"])
    func completionBelongsToActualLocalOperationExactlyOnce(mode: String) throws {
        let (fixture, paths, originalTimeline, bundle) = try archiveFixture()
        defer { withExtendedLifetime(fixture) {} }
        let connection = RecordingConnectivity(paths: paths,
            backgroundStateProvider: { .init(activated: true, hasContentPending: false) }, backgroundTimeout: 5)
        let completion = RawCompletionProbe(keeping: fixture), gate = RawCompletionGate()
        defer { gate.release() }
        let metadataURL = paths.rawRoot.appendingPathComponent(recordingTestID.uuidString).appendingPathComponent("metadata.json")
        let before = try Data(contentsOf: metadataURL)
        if mode == "verified" {
            let receipt = try RecordingArchive.write(recordingID: recordingTestID, rawRoot: paths.rawRoot,
                timeline: originalTimeline, destination: bundle)
            let record = RecordingTransferRecord(schemaVersion: 1, receipt: receipt,
                fileName: bundle.lastPathComponent, state: .verified)
            try RecordingTransferLedger(root: paths.outboxRoot).save(record)
        }
        try #require(connection.submit(id: nil) { gate.hold() })
        try #require(gate.entered.wait(timeout: .now() + 5) == .success)
        if mode == "capacity" { for _ in 0..<15 { try #require(connection.submit(id: nil) {}) } }
        let timeline: CaptureTimeline
        if mode == "archiveFailure" {
            timeline = try CaptureTimeline(recordingID: UUID(), clockDomainID: originalTimeline.clockDomainID,
                events: originalTimeline.events)
        } else { timeline = originalTimeline }
        connection.queue(recordingID: recordingTestID, timeline: timeline, completion: { completion.finish() })
        if mode == "capacity" {
            #expect(completion.count == 1, "Rejected submission has one terminal ownership callback")
        } else {
            #expect(completion.count == 0, "Enqueue is not actual local completion")
            #expect(completion.terminal.wait(timeout: .now()) == .timedOut)
        }
        gate.release()
        try #require(completion.terminal.wait(timeout: .now() + 5) == .success)
        let drain = RawDrainProbe(keeping: fixture)
        _ = connection.drainForBackground { drain.finish($0) }
        try #require(drain.terminal.wait(timeout: .now() + 5) == .success)
        #expect(drain.value == true && completion.count == 1 && !gate.timedOut)
        let after = try Data(contentsOf: metadataURL)
        #expect(after == before)
        let record = try RecordingTransferLedger(root: paths.outboxRoot).load(recordingTestID)
        let archives = try FileManager.default.contentsOfDirectory(at: paths.outboxRoot, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "pslrecording" }
        if mode == "success" || mode == "verified" {
            #expect(record != nil && archives.count == 1)
            if mode == "verified" { #expect(record?.state == .verified) }
        } else {
            #expect(record == nil && archives.isEmpty)
        }
    }
}

private final class RawCompletionProbe: @unchecked Sendable {
    private let fixture: RecordingDirectoryFixture
    init(keeping fixture: RecordingDirectoryFixture) { self.fixture = fixture }
    private let lock = NSLock()
    private var total = 0
    let terminal = DispatchSemaphore(value: 0)
    var count: Int { lock.withLock { total } }
    func finish() { lock.withLock { total += 1 }; terminal.signal() }
}
private final class RawCompletionGate: @unchecked Sendable {
    private let lock = NSLock(), permit = DispatchSemaphore(value: 0)
    private var expired = false, released = false
    let entered = DispatchSemaphore(value: 0)
    var timedOut: Bool { lock.withLock { expired } }
    func hold() {
        entered.signal()
        let result = permit.wait(timeout: .now() + 10)
        lock.withLock { expired = result == .timedOut }
    }
    func release() {
        let signal = lock.withLock { if released { return false }; released = true; return true }
        if signal { permit.signal() }
    }
}

private final class RawDrainProbe: @unchecked Sendable {
    private let fixture: RecordingDirectoryFixture
    init(keeping fixture: RecordingDirectoryFixture) { self.fixture = fixture }
    private let lock = NSLock()
    private var result: Bool?
    let terminal = DispatchSemaphore(value: 0)
    var value: Bool? { lock.withLock { result } }
    func finish(_ value: Bool) { lock.withLock { result = value }; terminal.signal() }
}
