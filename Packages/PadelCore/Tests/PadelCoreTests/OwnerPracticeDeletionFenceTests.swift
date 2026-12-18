import Darwin
import Foundation
import Testing
@testable import PadelCore

// G2-FENCE tests first. Native shutdown remains G2's separate integration gate.
// Registration uses the real ingress; no boolean or arbitrary capability seam.
private final class FenceResult<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Result<Value, any Error>?
    let ready = DispatchSemaphore(value: 0)
    func put(_ result: Result<Value, any Error>) { lock.withLock { stored = result }; ready.signal() }
    var value: Result<Value, any Error>? { lock.withLock { stored } }
}

private final class FenceDeletionFixture: @unchecked Sendable {
    let value: VideoMotionG1Fixture
    init() throws { value = try VideoMotionG1Fixture() }
}

private func fenceCommand(operation: UUID = o6ID(910_000), authority: OwnerPracticeIdentity? = nil,
    practice: UUID = o6Practice, ids: [UUID] = [recordingTestID],
    requester: OwnerPracticeDevice = .phone) throws -> OwnerPracticeDeletionCommand {
    try .init(operationID: operation, authority: authority ?? o6Authority(), practiceID: practice,
              recordingIDs: ids, revisions: [], requester: requester)
}

private func fenceConnection(_ paths: RecordingPaths,
    deletion: OwnerPracticeDeletionTransportAdapter? = nil) -> RecordingConnectivity {
    RecordingConnectivity(paths: paths, backgroundStateProvider: nil, backgroundTimeout: 5,
                          practiceDeletionTransportAdapter: deletion)
}

private func fenceStatus(_ connection: RecordingConnectivity, id: UUID = recordingTestID) async -> RecordingTransferSnapshot? {
    await withCheckedContinuation { continuation in
        connection.status(recordingID: id) { continuation.resume(returning: $0) }
    }
}

private func fenceWait(_ semaphore: DispatchSemaphore, timeout: DispatchTime) async -> DispatchTimeoutResult {
    await withCheckedContinuation { continuation in
        DispatchQueue.global().async { continuation.resume(returning: semaphore.wait(timeout: timeout)) }
    }
}

private func fenceScope(_ command: OwnerPracticeDeletionCommand) -> OwnerPracticePublicationScope {
    .init(ownerID: command.ownerID, phoneInstallationEpoch: command.phoneInstallationEpoch,
          watchInstallationEpoch: command.watchInstallationEpoch, practiceID: command.practiceID,
          revision: 1, inventorySHA256: String(repeating: "a", count: 64),
          policyDigest: OwnerPracticePolicy.digest, includesHeartRate: false)
}

@Suite(.serialized) struct OwnerPracticeDeletionFenceTests {
    @Test(arguments: ["none", "sameID", "unrelatedID"])
    func realRawQueueChecksCommandIDsWithoutReceiptOrDurableIntent(mode: String) async throws {
        let (fixture, paths, timeline, _) = try archiveFixture()
        defer { withExtendedLifetime(fixture) {} }
        let connection = fenceConnection(paths)
        #expect(try OwnerPracticeTransferInventory.snapshots(base: fixture.root).isEmpty)
        #expect(try OwnerPracticeDeletion.status(base: fixture.root, practiceID: o6Practice) == nil)
        if mode != "none" {
            let prefix = (1...19).map { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012X", $0))! }
            let command = try fenceCommand(ids: mode == "sameID" ? prefix + [recordingTestID] : [o6ID(910_001)])
            if mode == "sameID" { #expect(command.recordingIDs.count == 20 && command.recordingIDs.last == recordingTestID) }
            let fence = try connection.beginPracticeDeletion(command)
            try fence.require(command, base: fixture.root)
        } // Dropping the capability must not lift the installed fence.
        connection.queue(recordingID: recordingTestID, timeline: timeline)
        let status = await fenceStatus(connection)
        let record = try RecordingTransferLedger(root: paths.outboxRoot).load(recordingTestID)
        if mode == "sameID" {
            #expect(status == nil && record == nil)
            #expect(try FileManager.default.contentsOfDirectory(atPath: paths.outboxRoot.path).isEmpty)
        } else {
            #expect(status?.state == .queued && record?.state == .queued)
        }
        #expect(try RecordingStore.inspect(root: paths.rawRoot, recordingID: recordingTestID).status == .finalized)
        #expect(try OwnerPracticeDeletion.status(base: fixture.root, practiceID: o6Practice) == nil)
    }

    @Test func registrationIsSynchronousWhileOwnerQueueIsBusyAndBlocksPostProbeAdmission() async throws {
        let (fixture, paths, timeline, _) = try archiveFixture()
        defer { withExtendedLifetime(fixture) {} }
        let connection = fenceConnection(paths), command = try fenceCommand()
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        #expect(connection.submit(id: nil) { entered.signal(); _ = release.wait(timeout: .now() + 5) })
        #expect(await fenceWait(entered, timeout: .now() + 3) == .success)
        let result = FenceResult<OwnerPracticeDeletionFence>()
        DispatchQueue.global().async { result.put(Result { try connection.beginPracticeDeletion(command) }) }
        #expect(await fenceWait(result.ready, timeout: .now() + 3) == .success)
        let retained = try #require(result.value), fence = try retained.get()
        try fence.require(command, base: fixture.root)
        // A real lease probe ends here. It is not the resource excluding new work.
        do {
            let probe = try RecordingCaptureLease(recordingID: recordingTestID, rawRoot: paths.rawRoot)
            withExtendedLifetime(probe) {}
        }
        connection.queue(recordingID: recordingTestID, timeline: timeline)
        #expect(!connection.practiceDeletionIngress.allows(try o6Authority(), practiceID: o6Practice))
        var admitted = false
        #expect(throws: (any Error).self) {
            try connection.practiceDeletionIngress.withAllowed(try o6Authority(), practiceID: o6Practice) {
                admitted = true
            }
        }
        #expect(!admitted)
        release.signal()
        #expect(await fenceStatus(connection) == nil)
        #expect(try RecordingTransferLedger(root: paths.outboxRoot).load(recordingTestID) == nil)
        #expect(try OwnerPracticeDeletion.status(base: fixture.root, practiceID: o6Practice) == nil)
    }

    @Test func realPreparedPublicationCannotCommitWhileUnrelatedOwnerScopeRemainsAllowed() throws {
        let temporary = try RecordingDirectoryFixture()
        let source = try O8Fixture(o8Directory(temporary.root, "source"))
        let (bundle, receipt) = try source.write()
        let base = try o8Directory(temporary.root, "target"), paths = try RecordingPaths(base: base)
        let connection = fenceConnection(paths)
        let prepared = try OwnerPracticeBundle.prepareImport(from: bundle, destinationBase: base)
        defer { prepared.cancel() }
        let command = try fenceCommand(practice: receipt.practiceID, ids: receipt.recordingIDs)
        let fence = try connection.beginPracticeDeletion(command)
        try fence.require(command, base: base)
        #expect(throws: (any Error).self) {
            try connection.practiceDeletionIngress.withAllowed(prepared.receipt.scope) {
                try prepared.renameForPublication()
            }
        }
        #expect(try OwnerPracticeReceiptStore(base: base).receipt(practiceID: receipt.practiceID, revision: receipt.revision) == nil)
        let unrelated = try fenceCommand(operation: o6ID(910_002), practice: o6ID(910_003), ids: [o6ID(910_004)])
        var published = false
        try connection.practiceDeletionIngress.withAllowed(fenceScope(unrelated)) { published = true }
        #expect(published)
        #expect(connection.practiceDeletionIngress.allows(try o6Authority(), practiceID: unrelated.practiceID))
        let foreign = try OwnerPracticeIdentity.enrolled(ownerID: o6ID(910_005),
            phoneInstallationEpoch: o6Phone, watchInstallationEpoch: o6Watch,
            attestsWatchAccountOwner: true, acceptsMotionStudy: true, includesHeartRate: true,
            decisionID: ownerTestDecision, confirmedAtUnixSeconds: o6Wall, policyDigest: OwnerPracticePolicy.digest)
        #expect(connection.practiceDeletionIngress.allows(foreign, practiceID: command.practiceID))
    }

    @Test func receivedCommandBlocksReceiptlessRawAdmissionBeforeHandlerPersistsIntent() async throws {
        let (fixture, paths, timeline, _) = try archiveFixture()
        defer { withExtendedLifetime(fixture) {} }
        let connection = fenceConnection(paths), command = try fenceCommand(requester: .watch)
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        connection.onPracticeDeletion = { _ in
            entered.signal(); _ = await fenceWait(release, timeout: .now() + 5)
            throw OwnerTransportFailure.handlerFailure
        }
        connection.receiveUserInfo(["kind": "PSLOwnerPracticeDelete1", "payload": try command.encoded()])
        #expect(await fenceWait(entered, timeout: .now() + 3) == .success)
        #expect(try OwnerPracticeDeletion.status(base: fixture.root, practiceID: command.practiceID) == nil)
        connection.queue(recordingID: recordingTestID, timeline: timeline)
        #expect(await fenceStatus(connection) == nil)
        #expect(try RecordingTransferLedger(root: paths.outboxRoot).load(recordingTestID) == nil)
        #expect(!connection.practiceDeletionIngress.allows(try o6Authority(), practiceID: command.practiceID))
    }

    @Test(arguments: ["operation", "owner", "phone", "watch", "practice", "recording", "requester"])
    func capabilityRejectsAnyDifferentCommandAndConflictingOperationCannotReplaceFence(change: String) throws {
        let fixture = try RecordingDirectoryFixture(), paths = try RecordingPaths(base: fixture.root)
        let connection = fenceConnection(paths), original = try fenceCommand()
        let fence = try connection.beginPracticeDeletion(original)
        let owner = try OwnerPracticeIdentity.enrolled(ownerID: change == "owner" ? o6ID(910_006) : o6Owner,
            phoneInstallationEpoch: change == "phone" ? o6ID(910_007) : o6Phone,
            watchInstallationEpoch: change == "watch" ? o6ID(910_008) : o6Watch,
            attestsWatchAccountOwner: true, acceptsMotionStudy: true, includesHeartRate: true,
            decisionID: ownerTestDecision, confirmedAtUnixSeconds: o6Wall, policyDigest: OwnerPracticePolicy.digest)
        let different = try fenceCommand(operation: change == "operation" ? o6ID(910_009) : original.operationID,
            authority: owner, practice: change == "practice" ? o6ID(910_010) : original.practiceID,
            ids: change == "recording" ? [o6ID(910_011)] : original.recordingIDs,
            requester: change == "requester" ? .watch : .phone)
        #expect(different != original)
        #expect(throws: (any Error).self) { try fence.require(different, base: fixture.root) }
        if change != "operation" {
            #expect(throws: (any Error).self) { _ = try connection.beginPracticeDeletion(different) }
        }
        try fence.require(original, base: fixture.root)
        #expect(!connection.practiceDeletionIngress.allows(try o6Authority(), practiceID: original.practiceID))
    }

    @Test(arguments: ["otherBase", "replacement", "symlink"])
    func capabilityCannotAuthorizeAnotherContainerOrReplacementBase(mode: String) throws {
        let temporary = try RecordingDirectoryFixture()
        let base = try o8Directory(temporary.root, "original"), paths = try RecordingPaths(base: base)
        let other = try o8Directory(temporary.root, "other"), otherPaths = try RecordingPaths(base: other)
        let connection = fenceConnection(paths), unrelatedConnection = fenceConnection(otherPaths)
        let command = try fenceCommand(), fence = try connection.beginPracticeDeletion(command)
        try fence.require(command, base: base)
        if mode == "otherBase" {
            #expect(throws: (any Error).self) { try fence.require(command, base: other) }
            #expect(unrelatedConnection.practiceDeletionIngress.allows(try o6Authority(), practiceID: command.practiceID))
        } else {
            let displaced = temporary.root.appendingPathComponent("displaced")
            try FileManager.default.moveItem(at: base, to: displaced)
            if mode == "replacement" { try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false) }
            else { try FileManager.default.createSymbolicLink(at: base, withDestinationURL: displaced) }
            #expect(throws: (any Error).self) { try fence.require(command, base: base) }
            #expect(throws: (any Error).self) { try fence.require(command, base: displaced) }
        }
    }

    @Test(arguments: [false, true])
    func actualIncomingTokenCleanupNeverRemovesAnIndependentLocalFence(local: Bool) throws {
        let fixture = try FenceDeletionFixture(), f = fixture.value
        let command = try f.command(.watch), sent = FenceResult<Data>()
        let adapter = OwnerPracticeDeletionTransportAdapter(available: { true }, transferCommand: { _ in },
            transferAcknowledgment: { sent.put(.success($0)) })
        let connection = fenceConnection(f.phonePaths, deletion: adapter)
        var fence: OwnerPracticeDeletionFence?
        if local { fence = try connection.beginPracticeDeletion(command) }
        connection.onPracticeDeletion = { command in try fixture.value.delete(command) }
        connection.receiveUserInfo(["kind": "PSLOwnerPracticeDelete1", "payload": try command.encoded()])
        #expect(sent.ready.wait(timeout: .now() + 5) == .success)
        let received = try #require(sent.value), ack = try OwnerPracticeDeletionAcknowledgment.decode(received.get())
        #expect(ack.command == command && ack.device == .phone)
        #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: command.practiceID)?.localComplete == true)
        #expect(connection.practiceDeletionIngress.allows(f.authority, practiceID: command.practiceID) == !local)
        if let fence { try fence.require(command, base: f.phoneBase) }
        fence = nil
        #expect(connection.practiceDeletionIngress.allows(f.authority, practiceID: command.practiceID) == !local)
    }

    @Test func repeatedRegistrationIsIdempotentAndOverflowBlocksEvenUnregisteredRawIDs() async throws {
        let (fixture, paths, timeline, _) = try archiveFixture()
        defer { withExtendedLifetime(fixture) {} }
        let connection = fenceConnection(paths)
        let command = try fenceCommand(ids: [o6ID(910_012)])
        for _ in 0..<512 {
            let fence = try connection.beginPracticeDeletion(command)
            try fence.require(command, base: fixture.root)
        }
        for index in 1..<512 {
            _ = try connection.beginPracticeDeletion(fenceCommand(operation: o6ID(920_000 + index),
                practice: o6ID(930_000 + index), ids: [o6ID(940_000 + index)]))
        }
        let unrelated = o6ID(950_000)
        #expect(connection.practiceDeletionIngress.allows(try o6Authority(), practiceID: unrelated))
        #expect(throws: (any Error).self) {
            _ = try connection.beginPracticeDeletion(fenceCommand(operation: o6ID(950_001),
                practice: unrelated, ids: [o6ID(950_002)]))
        }
        #expect(!connection.practiceDeletionIngress.allows(try o6Authority(), practiceID: unrelated))
        #expect(throws: (any Error).self) {
            try connection.practiceDeletionIngress.withAllowed(fenceScope(fenceCommand(practice: unrelated))) {}
        }
        connection.queue(recordingID: recordingTestID, timeline: timeline)
        #expect(await fenceStatus(connection) == nil)
        #expect(try RecordingTransferLedger(root: paths.outboxRoot).load(recordingTestID) == nil)
        #expect(try RecordingStore.inspect(root: paths.rawRoot, recordingID: recordingTestID).status == .finalized)
    }
}
