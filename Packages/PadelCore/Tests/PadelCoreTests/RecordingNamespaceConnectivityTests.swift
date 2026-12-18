import Foundation
import Testing
@testable import PadelCore

@Suite(.serialized) struct RecordingNamespaceConnectivityTests {
    @Test func rawReceiptSurvivesConcurrentNamespaceOwnerAtLimit() throws {
        let (source, paths, timeline, bundle) = try archiveFixture()
        defer { withExtendedLifetime(source) {} }
        let receipt = try RecordingArchive.write(recordingID: recordingTestID, rawRoot: paths.rawRoot,
            timeline: timeline, destination: bundle)
        let f = try NSBFixture()
        try nsbFill(f.paths.rawRoot, to: 4_094)
        var independent: NSBDirectoryLock?
        defer { independent?.release() }
        let imported = try RecordingArchive.importBundle(from: bundle, rawRoot: f.paths.rawRoot,
            notesRoot: f.paths.notesRoot, beforeReceipt: { independent = try NSBDirectoryLock(f.paths.rawRoot) })
        independent?.release()
        let names = try nsbNames(f.paths.rawRoot)
        #expect(imported == receipt && names.count == 4_095 && !names.contains { $0.hasPrefix(".incoming-") })
        let retry = try RecordingArchive.importBundle(from: bundle, rawRoot: f.paths.rawRoot, notesRoot: f.paths.notesRoot)
        #expect(retry == receipt)
    }

    @Test(arguments: ["beforeInstall", "beforeReceipt", "duplicate"])
    func rawByteChangesNeverReceiveAFalseConfirmation(phase: String) throws {
        let (source, paths, timeline, bundle) = try archiveFixture()
        defer { withExtendedLifetime(source) {} }
        let receipt = try RecordingArchive.write(recordingID: recordingTestID, rawRoot: paths.rawRoot,
            timeline: timeline, destination: bundle)
        let f = try NSBFixture(), raw = f.paths.rawRoot, notes = f.paths.notesRoot
        if phase == "duplicate" { _ = try RecordingArchive.importBundle(from: bundle, rawRoot: raw, notesRoot: notes) }
        var changed: URL?
        func tamper(stage: Bool) throws {
            var parent = raw
            if stage {
                let names = try nsbNames(raw)
                let name = try #require(names.first { $0.hasPrefix(".incoming-") })
                parent = raw.appendingPathComponent(name)
            }
            let target = parent.appendingPathComponent(recordingTestID.uuidString).appendingPathComponent("metadata.json")
            let handle = try FileHandle(forWritingTo: target)
            try handle.write(contentsOf: Data([0])); try handle.close()
            changed = target
        }
        let result = Result {
            try RecordingArchive.importBundle(from: bundle, rawRoot: raw, notesRoot: notes, beforeAnnotations: {
                if phase == "beforeInstall" { try tamper(stage: true) }
            }, beforeReceipt: {
                if phase != "beforeInstall" { try tamper(stage: phase == "duplicate") }
            })
        }
        let url = try #require(changed)
        let retained = try SessionAnnotationsStore(root: notes).loadReceipt(recordingID: recordingTestID)
        #expect(nsbFailed(result) && FileManager.default.fileExists(atPath: url.path))
        #expect(retained == (phase == "duplicate" ? receipt : nil))
    }

    @Test func verifiedPracticeReplayAtCapacityDoesNotFailOrRestage() async throws {
        let f = try NSBFixture(), source = try O8Fixture(f.root.appendingPathComponent("replay"), heartRate: false)
        let (bundle, receipt) = try source.write(), outbox = source.paths.outboxRoot
        let connection = nsbConnection(source.paths), events = NSBPracticeEvents(outbox: outbox)
        connection.onPracticeChange = { events.record($0) }
        connection.queuePractice(from: bundle)
        try await nsbDrain(connection, retaining: f)
        connection.receiveUserInfo(["kind": "PSLOwnerPracticeReceipt1", "payload": try receipt.encoded()])
        let first = await nsbPracticeStatus(connection, receipt)
        try #require(first?.state == .verified)
        try nsbFill(outbox, to: 4_096)
        let before = try nsbTree(outbox)
        connection.queuePractice(from: bundle)
        try await nsbDrain(connection, retaining: f)
        let after = try nsbTree(outbox), final = await nsbPracticeStatus(connection, receipt)
        #expect(!events.failed && after == before && final?.state == .verified)
    }

    @Test(arguments: [4_094, 4_095])
    func recoverInterruptedPracticeAfterFinalRenameWithoutLedger(initial: Int) async throws {
        let f = try NSBFixture(), source = try O8Fixture(f.root.appendingPathComponent("interrupted"), heartRate: false)
        let (bundle, receipt) = try source.write(), outbox = source.paths.outboxRoot
        let key = OwnerBundleIO.digest(Data("\(receipt.practiceID.uuidString):\(receipt.revision):\(receipt.bundleSHA256)".utf8))
        let final = outbox.appendingPathComponent(key + ".pslpractice")
        try FileManager.default.copyItem(at: bundle, to: final)
        let original = try Data(contentsOf: final)
        try nsbFill(outbox, to: initial)
        let before = try nsbTree(outbox)
        let connection = nsbConnection(source.paths)
        connection.queuePractice(from: bundle)
        try await nsbDrain(connection, retaining: f)
        let status = await nsbPracticeStatus(connection, receipt), after = try nsbTree(outbox)
        let bytes = try Data(contentsOf: final)
        #expect(bytes == original)
        if initial == 4_094 {
            #expect(status?.state == .queued && after.count == 4_095 && after[key + ".practice.json"] != nil)
        } else {
            #expect(status == nil && after == before)
        }
    }

    @Test(arguments: [false, true])
    func matchingFinalPreservesStageOnLateGrowthOrTamper(tamper: Bool) async throws {
        let f = try NSBFixture(), source = try O8Fixture(f.root.appendingPathComponent("recovery"), heartRate: false)
        let (bundle, receipt) = try source.write(), outbox = source.paths.outboxRoot
        let key = OwnerBundleIO.digest(Data("\(receipt.practiceID.uuidString):\(receipt.revision):\(receipt.bundleSHA256)".utf8))
        let final = outbox.appendingPathComponent(key + ".pslpractice")
        try FileManager.default.copyItem(at: bundle, to: final)
        let original = try Data(contentsOf: final), observed = NSBObservedCount()
        try nsbFill(outbox, to: 4_093)
        let connection = RecordingConnectivity(paths: source.paths,
            backgroundStateProvider: { .init(activated: true, hasContentPending: false) }, backgroundTimeout: 5,
            afterPracticeQueueInspection: {
                let names = try nsbNames(outbox)
                guard let name = names.first(where: { $0.hasSuffix(".practice-staging") }) else { throw NSBFailure.invariant }
                if tamper {
                    let handle = try FileHandle(forWritingTo: outbox.appendingPathComponent(name))
                    try handle.write(contentsOf: Data([0])); try handle.close()
                } else { try nsbFill(outbox, to: 4_096) }
                observed.set(try nsbNames(outbox).count)
            })
        connection.queuePractice(from: bundle); try await nsbDrain(connection, retaining: f)
        let status = await nsbPracticeStatus(connection, receipt), names = try nsbNames(outbox)
        let bytes = try Data(contentsOf: final)
        #expect(observed.value == (tamper ? 4_094 : 4_096) && status == nil && original == bytes)
        #expect(names.contains { $0.hasSuffix(".practice-staging") })
    }

    @Test func successfulReceiveReleasesInboxSlotEvenDuringIndependentGrowthLock() async throws {
        let f = try NSBFixture(), source = try O8Fixture(f.root.appendingPathComponent("receive"), heartRate: false)
        let (bundle, receipt) = try source.write(), receiver = nsbConnection(f.paths)
        let hold = NSBInboxHold()
        defer { hold.release() }
        try nsbFill(f.paths.inboxRoot, to: 4_095)
        receiver.onOwnerPracticePublication = { prepared in
            try prepared.renameForPublication()
            let confirmed = try prepared.confirmPublication()
            try hold.acquire(f.paths.inboxRoot)
            return confirmed
        }
        let received = try await nsbReceive(receiver, bundle, receipt)
        try await nsbDrain(receiver, retaining: f)
        let count = try nsbNames(f.paths.inboxRoot).count
        #expect(received == receipt && count == 4_095)
    }

    @Test(arguments: [false, true])
    func realRawQueueBorrowsCaptureAndOutboxOwnershipAt4093(twoOwners: Bool) async throws {
        let f = try NSBFixture(), source = try O8Fixture(f.root.appendingPathComponent("source"), heartRate: false)
        let paths = source.paths, events = NSBTransferEvents(outbox: paths.outboxRoot, probeLocks: !twoOwners)
        try nsbFill(paths.outboxRoot, to: 4_093)
        let before = try nsbTree(paths.outboxRoot), raw = try nsbTree(paths.rawRoot)
        let first = nsbConnection(paths), second = nsbConnection(paths), gate = NSBStartGate()
        first.onChange = { events.record($0) }; second.onChange = { events.record($0) }
        #expect(first.submit(id: nil) { gate.hold() })
        if twoOwners { #expect(second.submit(id: nil) { gate.hold() }) }
        defer { gate.release() }
        try await nsbEventually { gate.entered == (twoOwners ? 2 : 1) }
        first.queue(recordingID: source.contexts[0].recordingID, timeline: source.timelines[0])
        if twoOwners { second.queue(recordingID: source.contexts[1].recordingID, timeline: source.timelines[1]) }
        gate.release(); try await nsbDrain(first, retaining: f); try await nsbDrain(second, retaining: f)
        let ledger = try RecordingTransferLedger(root: paths.outboxRoot), records = try ledger.all()
        #expect(records.count == 1 && records.first?.state == .queued)
        let count = try nsbNames(paths.outboxRoot).count; #expect(count == 4_095)
        #expect(events.allCallbacksUnlocked && events.maximumCount <= 4_096)
        if twoOwners { #expect(events.failedIDs.count == 1) } else { #expect(events.failedIDs.isEmpty) }
        let winner = try #require(records.first)
        let bytes = try Data(contentsOf: paths.outboxRoot.appendingPathComponent(winner.fileName))
        #expect(RecordingChunkCodec.digest(bytes) == winner.receipt.bundleSHA256)
        try nsbPreserved(before, under: paths.outboxRoot)
        try nsbPreserved(raw, under: paths.rawRoot) // Capture locks may be created; raw evidence must not change.
        try nsbAssertUnlocked(paths.outboxRoot); try nsbAssertUnlocked(paths.rawRoot)
    }

    @Test(arguments: [4_093, 4_094])
    func realPracticeQueueCountsStageFinalLedgerAndFutureScratch(initial: Int) async throws {
        let f = try NSBFixture(), source = try O8Fixture(f.root.appendingPathComponent("source"), heartRate: false)
        let (bundle, receipt) = try source.write(), original = try Data(contentsOf: bundle)
        let events = NSBPracticeEvents(outbox: source.paths.outboxRoot), connection = nsbConnection(source.paths)
        connection.onPracticeChange = { events.record($0) }
        try nsbFill(source.paths.outboxRoot, to: initial)
        let before = try nsbTree(source.paths.outboxRoot)
        connection.queuePractice(from: bundle); try await nsbDrain(connection, retaining: f)
        let status = await nsbPracticeStatus(connection, receipt)
        if initial == 4_093 {
            #expect(status?.state == .queued)
            let names = try nsbNames(source.paths.outboxRoot)
            #expect(names.count == 4_095 && names.filter { $0.hasSuffix(".pslpractice") }.count == 1)
            #expect(names.filter { $0.hasSuffix(".practice.json") }.count == 1)
            #expect(!names.contains { $0.hasSuffix(".practice-staging") })
        } else {
            #expect(status == nil && events.failed)
            let after = try nsbTree(source.paths.outboxRoot); #expect(after == before)
        }
        let afterSource = try Data(contentsOf: bundle); #expect(afterSource == original)
        #expect(events.allCallbacksUnlocked && events.maximumCount <= 4_096)
        try nsbPreserved(before, under: source.paths.outboxRoot)
    }

    @Test func practiceQueueRecountsAfterRealInspectionAndAnotherLedgerConsumesHeadroom() async throws {
        let f = try NSBFixture(), source = try O8Fixture(f.root.appendingPathComponent("source"), heartRate: false)
        let (bundle, receipt) = try source.write(), paths = source.paths
        let (rawSource, rawPaths, timeline, rawBundle) = try archiveFixture()
        defer { withExtendedLifetime(rawSource) {} }
        let rawReceipt = try RecordingArchive.write(recordingID: recordingTestID, rawRoot: rawPaths.rawRoot,
            timeline: timeline, destination: rawBundle)
        let events = NSBPracticeEvents(outbox: paths.outboxRoot), observed = NSBObservedCount()
        try nsbFill(paths.outboxRoot, to: 4_093); let before = try nsbTree(paths.outboxRoot)
        // Proposed observer-only seam: after actual receipt inspection/cancel, outside
        // namespace ownership, before the later real stage/final/ledger publication.
        let connection = RecordingConnectivity(paths: paths,
            backgroundStateProvider: { .init(activated: true, hasContentPending: false) }, backgroundTimeout: 5,
            practiceTransportAdapter: NSBPracticeLink(outbox: paths.outboxRoot).adapter,
            afterPracticeQueueInspection: {
                try nsbAssertUnlocked(paths.outboxRoot)
                observed.set(try nsbNames(paths.outboxRoot).count)
                try RecordingTransferLedger(root: paths.outboxRoot).save(nsbRecord(rawReceipt))
            })
        connection.onPracticeChange = { events.record($0) }
        connection.queuePractice(from: bundle); try await nsbDrain(connection, retaining: f)
        #expect(observed.value == 4_094, "The actual retained stage is already included in currentN")
        let status = await nsbPracticeStatus(connection, receipt); #expect(status == nil && events.failed)
        let names = try nsbNames(paths.outboxRoot), ledger = try RecordingTransferLedger(root: paths.outboxRoot).load(recordingTestID)
        #expect(names.count == 4_095 && ledger?.receipt == rawReceipt)
        #expect(names.filter { $0.hasSuffix(".practice-staging") }.count == 1)
        #expect(!names.contains { $0.hasSuffix(".pslpractice") || $0.hasSuffix(".practice.json") })
        try nsbPreserved(before, under: paths.outboxRoot)
        #expect(events.allCallbacksUnlocked && events.maximumCount <= 4_096)
    }

    @Test(arguments: [(4_094, false, true), (4_095, false, false), (4_095, true, true), (4_096, true, false)])
    func receivedPracticeAcknowledgmentUsesRealNewAndReplacementHeadroom(initial: Int, replacement: Bool, allowed: Bool) async throws {
        let f = try NSBFixture(), source = try O8Fixture(f.root.appendingPathComponent("source"), heartRate: false)
        let (bundle, receipt) = try source.write(), original = try Data(contentsOf: bundle)
        let link = NSBPracticeLink(outbox: f.paths.outboxRoot), receiver = nsbConnection(f.paths, link: link)
        receiver.onOwnerPracticePublication = { prepared in
            try nsbAssertUnlocked(f.paths.inboxRoot); try nsbAssertUnlocked(f.paths.outboxRoot)
            try prepared.renameForPublication(); return try prepared.confirmPublication()
        }
        if replacement { let first = try await nsbReceive(receiver, bundle, receipt); #expect(first == receipt); link.clearReceipts() }
        try nsbFill(f.paths.outboxRoot, to: initial); let before = try nsbTree(f.paths.outboxRoot)
        var result: Result<OwnerPracticeReceipt, any Error>
        do { result = .success(try await nsbReceive(receiver, bundle, receipt)) } catch { result = .failure(error) }
        if allowed {
            let value = try result.get(); #expect(value == receipt && link.receipts == 1)
            let count = try nsbNames(f.paths.outboxRoot).count; #expect(count == initial + (replacement ? 0 : 1))
        } else {
            #expect(nsbFailed(result) && link.receipts == 0)
            let after = try nsbTree(f.paths.outboxRoot); #expect(after == before)
            try nsbRemoveOneFiller(f.paths.outboxRoot)
            let retried = try await nsbReceive(receiver, bundle, receipt); #expect(retried == receipt && link.receipts == 1)
        }
        let retained = try OwnerPracticeReceiptStore(base: f.root).receipt(practiceID: receipt.practiceID, revision: receipt.revision)
        #expect(retained == receipt && link.callbacksUnlocked)
        let afterSource = try Data(contentsOf: bundle); #expect(afterSource == original)
        // Existing checked receive-copy cleanup is permitted; retained receipt/source is not lost.
        let incoming = try nsbNames(f.paths.inboxRoot); #expect(incoming.isEmpty)
    }

    @Test(arguments: [4_095, 4_096])
    func receivePracticeOwnsEphemeralInputWithinInboxLimitAndReleasesBeforePublisher(initial: Int) async throws {
        let f = try NSBFixture(), source = try O8Fixture(f.root.appendingPathComponent("source"), heartRate: false)
        let (bundle, receipt) = try source.write(), original = try Data(contentsOf: bundle)
        let link = NSBPracticeLink(outbox: f.paths.outboxRoot), receiver = nsbConnection(f.paths, link: link)
        let published = NSBObservedCount()
        receiver.onOwnerPracticePublication = { prepared in
            try nsbAssertUnlocked(f.paths.inboxRoot); try nsbAssertUnlocked(f.paths.outboxRoot)
            published.set(try nsbNames(f.paths.inboxRoot).count)
            try prepared.renameForPublication(); return try prepared.confirmPublication()
        }
        try nsbFill(f.paths.inboxRoot, to: initial); let before = try nsbTree(f.paths.inboxRoot)
        do {
            let value = try await nsbReceive(receiver, bundle, receipt)
            #expect(initial == 4_095 && value == receipt && published.value == 4_096)
        } catch { #expect(initial == 4_096 && published.value == nil && link.receipts == 0) }
        let after = try nsbTree(f.paths.inboxRoot); #expect(after == before)
        let afterSource = try Data(contentsOf: bundle); #expect(afterSource == original)
    }
}

private func nsbConnection(_ paths: RecordingPaths, link: NSBPracticeLink? = nil) -> RecordingConnectivity {
    let transport = link ?? NSBPracticeLink(outbox: paths.outboxRoot, available: false)
    return RecordingConnectivity(paths: paths, backgroundStateProvider: { .init(activated: true, hasContentPending: false) },
        backgroundTimeout: 5, practiceTransportAdapter: transport.adapter)
}
private func nsbDrain(_ connection: RecordingConnectivity, retaining fixture: NSBFixture) async throws {
    let flag = NSBObservedCount()
    let accepted = connection.submit(id: nil) { withExtendedLifetime(fixture) {}; flag.set(1) }
    try #require(accepted); try await nsbEventually { flag.value == 1 }
}
private func nsbEventually(_ predicate: () -> Bool) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while ContinuousClock.now < deadline { if predicate() { return }; try await Task.sleep(for: .milliseconds(10)) }
    throw NSBFailure.timeout
}
private func nsbPracticeStatus(_ connection: RecordingConnectivity, _ receipt: OwnerPracticeReceipt) async -> OwnerPracticeTransferSnapshot? {
    await withCheckedContinuation { continuation in
        connection.practiceStatus(practiceID: receipt.practiceID, revision: receipt.revision,
            bundleSHA256: receipt.bundleSHA256) { continuation.resume(returning: $0) }
    }
}
private func nsbReceive(_ connection: RecordingConnectivity, _ bundle: URL, _ receipt: OwnerPracticeReceipt) async throws -> OwnerPracticeReceipt {
    try await withCheckedThrowingContinuation { continuation in
        connection.receivePracticeFile(from: bundle, metadata: ["kind": "PSLOwnerPractice1",
            "practiceID": receipt.practiceID.uuidString, "revision": String(receipt.revision), "sha256": receipt.bundleSHA256]) {
            continuation.resume(with: $0)
        }
    }
}
private final class NSBObservedCount: @unchecked Sendable {
    private let lock = NSLock(); private var count: Int?
    var value: Int? { lock.withLock { count } }; func set(_ value: Int) { lock.withLock { count = value } }
}
private final class NSBStartGate: @unchecked Sendable {
    private let lock = NSLock(), semaphore = DispatchSemaphore(value: 0); private var count = 0
    var entered: Int { lock.withLock { count } }
    func hold() { lock.withLock { count += 1 }; _ = semaphore.wait(timeout: .now() + 5) }
    func release() { semaphore.signal(); semaphore.signal() }
}
private final class NSBTransferEvents: @unchecked Sendable {
    private let lock = NSLock(); private let outbox: URL, probeLocks: Bool
    private var failures: Set<UUID> = [], unlocked = true, peak = 0
    init(outbox: URL, probeLocks: Bool) { self.outbox = outbox; self.probeLocks = probeLocks }
    var failedIDs: Set<UUID> { lock.withLock { failures } }
    var allCallbacksUnlocked: Bool { lock.withLock { unlocked } }
    var maximumCount: Int { lock.withLock { peak } }
    func record(_ value: RecordingTransferSnapshot) {
        // With two owners, another owner's legitimate lock may overlap this callback.
        // The single-owner variant independently proves callback release ordering.
        do { if probeLocks { try nsbAssertUnlocked(outbox) }; let count = try nsbNames(outbox).count
            lock.withLock { peak = max(peak, count); if value.state == .failed { failures.insert(value.recordingID) } }
        } catch { lock.withLock { unlocked = false } }
    }
}
private final class NSBPracticeEvents: @unchecked Sendable {
    private let lock = NSLock(); private let outbox: URL
    private var failure = false, unlocked = true, peak = 0
    init(outbox: URL) { self.outbox = outbox }
    var failed: Bool { lock.withLock { failure } }; var allCallbacksUnlocked: Bool { lock.withLock { unlocked } }
    var maximumCount: Int { lock.withLock { peak } }
    func record(_ value: OwnerPracticeTransferSnapshot) {
        do { try nsbAssertUnlocked(outbox); let count = try nsbNames(outbox).count
            lock.withLock { peak = max(peak, count); if value.state == .failed { failure = true } }
        } catch { lock.withLock { unlocked = false } }
    }
}
private final class NSBPracticeLink: @unchecked Sendable {
    private let lock = NSLock(), outbox: URL; private let available: Bool
    private var count = 0, unlocked = true
    init(outbox: URL, available: Bool = true) { self.outbox = outbox; self.available = available }
    var receipts: Int { lock.withLock { count } }; var callbacksUnlocked: Bool { lock.withLock { unlocked } }
    func clearReceipts() { lock.withLock { count = 0 } }
    var adapter: OwnerPracticeTransportAdapter {
        .init(available: { [self] in available }, transferFile: { [self] _, _, completion in
            do { try nsbAssertUnlocked(outbox); completion(.success(())) }
            catch { lock.withLock { unlocked = false }; completion(.failure(.handlerFailure)) }
        }, transferReceipt: { [self] _ in
            do { try nsbAssertUnlocked(outbox); lock.withLock { count += 1 } }
            catch { lock.withLock { unlocked = false } }
        })
    }
}

private final class NSBInboxHold: @unchecked Sendable {
    private let lock = NSLock()
    private var held: NSBDirectoryLock?
    func acquire(_ root: URL) throws { try lock.withLock { held = try NSBDirectoryLock(root) } }
    func release() { lock.withLock { held?.release(); held = nil } }
}
