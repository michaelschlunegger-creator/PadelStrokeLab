import Darwin
import Foundation
import Testing
@testable import PadelCore

// B tests-first candidate. Real namespace names, files, writers and kernel flocks.
// No production edit or execution is implied by this off-tree file.
@Suite(.serialized) struct RecordingNamespaceAdmissionTests {
    @Test(arguments: [4_094, 4_095])
    func immutableArchiveReservesItsActualLinkUnlinkPeak(initial: Int) throws {
        let (source, paths, timeline, bundle) = try archiveFixture()
        defer { withExtendedLifetime(source) {} }
        try nsbPrimeCapture(paths)
        try nsbFill(paths.outboxRoot, to: initial)
        let before = try nsbTree(paths.outboxRoot), raw = try nsbTree(paths.rawRoot)
        let result = Result { try RecordingArchive.write(recordingID: recordingTestID,
            rawRoot: paths.rawRoot, timeline: timeline, destination: bundle) }
        if initial == 4_094 {
            let receipt = try result.get(), bytes = try Data(contentsOf: bundle)
            #expect(receipt.bundleSHA256 == RecordingChunkCodec.digest(bytes))
            let count = try nsbNames(paths.outboxRoot).count; #expect(count == 4_095)
        } else {
            #expect(nsbFailed(result)); let after = try nsbTree(paths.outboxRoot); #expect(after == before)
        }
        try nsbPreserved(before, under: paths.outboxRoot)
        let rawAfter = try nsbTree(paths.rawRoot); #expect(rawAfter == raw)
        try nsbAssertUnlocked(paths.outboxRoot)
    }

    @Test(arguments: [(4_094, false, true), (4_095, false, false), (4_095, true, true), (4_096, true, false)])
    func ledgerCountsNewDurableNameAndFutureReplacementScratch(initial: Int, replacement: Bool, allowed: Bool) throws {
        let (source, paths, timeline, bundle) = try archiveFixture()
        defer { withExtendedLifetime(source) {} }
        let receipt = try RecordingArchive.write(recordingID: recordingTestID, rawRoot: paths.rawRoot,
            timeline: timeline, destination: bundle)
        let ledger = try RecordingTransferLedger(root: paths.outboxRoot)
        var record = nsbRecord(receipt, fileName: bundle.lastPathComponent)
        if replacement { try ledger.save(record); record.state = .failed; record.detail = "test replacement" }
        try nsbFill(paths.outboxRoot, to: initial)
        let before = try nsbTree(paths.outboxRoot)
        let result = Result { try ledger.save(record) }
        if allowed {
            try result.get(); let loaded = try ledger.load(recordingTestID)
            #expect(loaded == record)
            let count = try nsbNames(paths.outboxRoot).count; #expect(count == initial + (replacement ? 0 : 1))
        } else {
            #expect(nsbFailed(result)); let after = try nsbTree(paths.outboxRoot); #expect(after == before)
            try nsbRemoveOneFiller(paths.outboxRoot)
            try ledger.save(record) // Explicit retry only after removing test-owned filler.
            let loaded = try ledger.load(recordingTestID); #expect(loaded == record)
        }
        let readable = try ledger.all(); #expect(readable.count == 1)
        try nsbAssertUnlocked(paths.outboxRoot)
    }

    @Test(arguments: ["create", "newCapture", "existingCapture"], [4_095, 4_096])
    func rawAdmissionCountsOnlyNewRootNames(kind: String, initial: Int) throws {
        let f = try NSBFixture()
        if kind == "existingCapture" { try nsbPrimeCapture(f.paths) }
        try nsbFill(f.paths.rawRoot, to: initial)
        let before = try nsbTree(f.paths.rawRoot)
        let result = Result {
            if kind == "create" { _ = try RecordingStore.create(root: f.paths.rawRoot, metadata: recordingMetadata()) }
            else { _ = try RecordingCaptureLease(recordingID: recordingTestID, rawRoot: f.paths.rawRoot) }
        }
        let allowed = kind == "existingCapture" || initial == 4_095
        if allowed {
            try result.get(); let count = try nsbNames(f.paths.rawRoot).count
            #expect(count == initial + (kind == "existingCapture" ? 0 : 1))
        } else { #expect(nsbFailed(result)); let after = try nsbTree(f.paths.rawRoot); #expect(after == before) }
        try nsbPreserved(before, under: f.paths.rawRoot); try nsbAssertUnlocked(f.paths.rawRoot)
    }

    @Test(arguments: [4_094, 4_095])
    func rawImportAccountsForStageAndFinalAndExistingReplay(initial: Int) throws {
        let (source, paths, timeline, bundle) = try archiveFixture()
        defer { withExtendedLifetime(source) {} }
        let receipt = try RecordingArchive.write(recordingID: recordingTestID, rawRoot: paths.rawRoot,
            timeline: timeline, destination: bundle)
        let original = try Data(contentsOf: bundle), f = try NSBFixture()
        try nsbFill(f.paths.rawRoot, to: initial)
        let before = try nsbTree(f.paths.rawRoot)
        let result = Result { try RecordingArchive.importBundle(from: bundle, rawRoot: f.paths.rawRoot, notesRoot: f.paths.notesRoot) }
        if initial == 4_094 {
            let imported = try result.get(); #expect(imported == receipt)
            let count = try nsbNames(f.paths.rawRoot).count; #expect(count == 4_095)
            let retained = try nsbTree(f.paths.rawRoot)
            let replay = try RecordingArchive.importBundle(from: bundle, rawRoot: f.paths.rawRoot, notesRoot: f.paths.notesRoot)
            let afterReplay = try nsbTree(f.paths.rawRoot)
            #expect(replay == receipt && afterReplay == retained)
        } else {
            #expect(nsbFailed(result)); let after = try nsbTree(f.paths.rawRoot); #expect(after == before)
            let saved = try SessionAnnotationsStore(root: f.paths.notesRoot).loadReceipt(recordingID: recordingTestID)
            #expect(saved == nil)
        }
        let sourceAfter = try Data(contentsOf: bundle); #expect(sourceAfter == original)
        try nsbPreserved(before, under: f.paths.rawRoot); try nsbAssertUnlocked(f.paths.rawRoot)
    }

    @Test(arguments: ["throw", "grow", "raw", "ancestor", "symlink"])
    func importReleasesGuardAtCallbackAndRechecksActualLaterNamespace(change: String) throws {
        let (source, paths, timeline, bundle) = try archiveFixture()
        defer { withExtendedLifetime(source) {} }
        _ = try RecordingArchive.write(recordingID: recordingTestID, rawRoot: paths.rawRoot, timeline: timeline, destination: bundle)
        let f = try NSBFixture(), originalSource = try Data(contentsOf: bundle)
        if change == "grow" { try nsbFill(f.paths.rawRoot, to: 4_094) }
        var observedRoot = f.paths.rawRoot, staged: [String: Data] = [:], entered = false
        let result = Result { try RecordingArchive.importBundle(from: bundle, rawRoot: f.paths.rawRoot,
            notesRoot: f.paths.notesRoot, beforeAnnotations: {
                entered = true; try nsbAssertUnlocked(f.paths.rawRoot)
                if change == "grow" {
                    // A different REAL producer consumes the remaining name after staging.
                    _ = try RecordingCaptureLease(recordingID: UUID(), rawRoot: f.paths.rawRoot)
                } else if change == "raw" || change == "symlink" {
                    observedRoot = f.root.appendingPathComponent("moved-raw")
                    try FileManager.default.moveItem(at: f.paths.rawRoot, to: observedRoot)
                    let replacement = change == "symlink" ? f.root.appendingPathComponent("foreign-raw") : f.paths.rawRoot
                    try FileManager.default.createDirectory(at: replacement, withIntermediateDirectories: false)
                    try Data("replacement".utf8).write(to: replacement.appendingPathComponent("untouched"))
                    if change == "symlink" { try FileManager.default.createSymbolicLink(at: f.paths.rawRoot, withDestinationURL: replacement) }
                } else if change == "ancestor" {
                    let moved = f.root.appendingPathComponent("moved-recordings")
                    try FileManager.default.moveItem(at: f.paths.rawRoot.deletingLastPathComponent(), to: moved)
                    observedRoot = moved.appendingPathComponent("raw")
                    _ = try RecordingPaths(base: f.root)
                    try Data("replacement".utf8).write(to: f.paths.rawRoot.appendingPathComponent("untouched"))
                }
                staged = try nsbTree(observedRoot)
                if change == "throw" { throw NSBFailure.injected }
            }, beforeReceipt: {}) }
        #expect(entered && nsbFailed(result))
        let after = try nsbTree(observedRoot); #expect(after == staged, "Failed import retains its diagnostic stage")
        let stored = try SessionAnnotationsStore(root: f.paths.notesRoot).loadReceipt(recordingID: recordingTestID)
        #expect(stored == nil)
        if change == "raw" || change == "ancestor" || change == "symlink" {
            let replacement = change == "symlink" ? f.root.appendingPathComponent("foreign-raw") : f.paths.rawRoot
            let replacementBytes = try nsbTree(replacement)
            #expect(replacementBytes == ["untouched": Data("replacement".utf8)])
        }
        let sourceAfter = try Data(contentsOf: bundle); #expect(sourceAfter == originalSource)
        try nsbAssertUnlocked(observedRoot)
    }

    @Test(arguments: [false, true], [4_095, 4_096])
    func incomingCopyCountsRootAndExistingPerRecordingChildSeparately(existingChild: Bool, initial: Int) throws {
        let f = try NSBFixture(), source = f.root.appendingPathComponent("ephemeral.pslrecording")
        let bytes = Data("ephemeral private bytes".utf8); try bytes.write(to: source)
        let child = f.paths.inboxRoot.appendingPathComponent(recordingTestID.uuidString)
        if existingChild { try FileManager.default.createDirectory(at: child, withIntermediateDirectories: false) }
        let counted = existingChild ? child : f.paths.inboxRoot
        try nsbFill(counted, to: initial); let before = try nsbTree(counted)
        let result = Result { try RecordingLocalCopies.copyIncoming(source, recordingID: recordingTestID, paths: f.paths) }
        if initial == 4_095 {
            let copy = try result.get(), actual = try Data(contentsOf: copy)
            #expect(actual == bytes); let count = try nsbNames(counted).count; #expect(count == 4_096)
        } else { #expect(nsbFailed(result)); let after = try nsbTree(counted); #expect(after == before) }
        try nsbPreserved(before, under: counted); try nsbAssertUnlocked(counted)
    }

    @Test(arguments: ["archive", "ledger", "create", "capture", "import", "inboxRoot", "inboxChild"])
    func independentlyHeldDirectoryFlockRejectsPromptlyAndExplicitRetryProgresses(producer: String) throws {
        let (source, paths, timeline, bundle) = try archiveFixture()
        defer { withExtendedLifetime(source) {} }
        let receipt = try RecordingArchive.write(recordingID: recordingTestID, rawRoot: paths.rawRoot,
            timeline: timeline, destination: bundle)
        let f = try NSBFixture()
        let child = f.paths.inboxRoot.appendingPathComponent(recordingTestID.uuidString)
        if producer == "inboxChild" { try FileManager.default.createDirectory(at: child, withIntermediateDirectories: false) }
        let counted = producer == "archive" || producer == "ledger" ? f.paths.outboxRoot :
            producer == "inboxRoot" ? f.paths.inboxRoot : producer == "inboxChild" ? child : f.paths.rawRoot
        let destination = f.paths.outboxRoot.appendingPathComponent("blocked.pslrecording")
        let sourceLifetime = NSBSourceLifetime(source)
        let operation: @Sendable () throws -> Void = {
            withExtendedLifetime((f, sourceLifetime)) {}
            switch producer {
            case "archive": _ = try RecordingArchive.write(recordingID: recordingTestID, rawRoot: paths.rawRoot, timeline: timeline, destination: destination)
            case "ledger": try RecordingTransferLedger(root: f.paths.outboxRoot).save(nsbRecord(receipt))
            case "create": _ = try RecordingStore.create(root: f.paths.rawRoot, metadata: recordingMetadata())
            case "capture": _ = try RecordingCaptureLease(recordingID: recordingTestID, rawRoot: f.paths.rawRoot)
            case "import": _ = try RecordingArchive.importBundle(from: bundle, rawRoot: f.paths.rawRoot, notesRoot: f.paths.notesRoot)
            default: _ = try RecordingLocalCopies.copyIncoming(bundle, recordingID: recordingTestID, paths: f.paths)
            }
        }
        let owner = try NSBDirectoryLock(counted), before = try nsbTree(counted), work = NSBWork(operation)
        defer { owner.release(); _ = work.wait(seconds: 5) }
        let prompt = work.wait(seconds: 1)
        let during = try nsbTree(counted)
        #expect(prompt && work.failed && during == before)
        owner.release()
        let joined = work.wait(seconds: 5); try #require(joined && prompt && work.failed)
        try operation() // No automatic retry: explicitly repeat only after the independent owner exits.
        try nsbAssertUnlocked(counted)
    }

    @Test func actualNotesContentionNeverOwnsRawNamespace() throws {
        let (source, paths, timeline, bundle) = try archiveFixture()
        let sourceLifetime = NSBSourceLifetime(source), f = try NSBFixture()
        _ = try RecordingArchive.write(recordingID: recordingTestID, rawRoot: paths.rawRoot, timeline: timeline, destination: bundle)
        let notesOwner = try NSBDirectoryLock(f.paths.notesRoot)
        let work = NSBWork {
            withExtendedLifetime((f, sourceLifetime)) {}
            _ = try RecordingArchive.importBundle(from: bundle, rawRoot: f.paths.rawRoot, notesRoot: f.paths.notesRoot)
        }
        defer { notesOwner.release(); _ = work.wait(seconds: 5) }
        let installed = f.paths.rawRoot.appendingPathComponent(recordingTestID.uuidString)
        let deadline = Date().addingTimeInterval(3)
        while !FileManager.default.fileExists(atPath: installed.path), Date() < deadline { usleep(10_000) }
        try #require(FileManager.default.fileExists(atPath: installed.path))
        #expect(!work.wait(seconds: 0), "Actual timeline publication is held by the independent notes owner")
        try nsbAssertUnlocked(f.paths.rawRoot)
        notesOwner.release(); let joined = work.wait(seconds: 5); try #require(joined && !work.failed)
        let receipt = try SessionAnnotationsStore(root: f.paths.notesRoot).loadReceipt(recordingID: recordingTestID)
        #expect(receipt != nil)
    }

    @Test(arguments: [false, true])
    func blockingPerRecordingTransactionPrecedesNamespaceOwnership(incoming: Bool) throws {
        let (source, paths, timeline, bundle) = try archiveFixture()
        let sourceLifetime = NSBSourceLifetime(source), f = try NSBFixture()
        _ = try RecordingArchive.write(recordingID: recordingTestID, rawRoot: paths.rawRoot, timeline: timeline, destination: bundle)
        var transaction: RecordingLocalTransaction? = try RecordingLocalTransaction(recordingID: recordingTestID, notesRoot: f.paths.notesRoot)
        let probe = NSBContentionProbe(root: incoming ? f.paths.inboxRoot : f.paths.rawRoot)
        let work = NSBWork {
            withExtendedLifetime((f, sourceLifetime)) {}
            if incoming {
                _ = try RecordingLocalCopies.copyIncoming(bundle, recordingID: recordingTestID, paths: f.paths,
                    onContention: { probe.observe() })
            } else {
                _ = try RecordingArchive.importBundle(from: bundle, rawRoot: f.paths.rawRoot, notesRoot: f.paths.notesRoot,
                    onContention: { probe.observe() }, beforeReceipt: {})
            }
        }
        defer { transaction = nil; _ = work.wait(seconds: 5) }
        let entered = probe.wait(); #expect(entered && probe.namespaceWasFree && !work.wait(seconds: 0))
        withExtendedLifetime(transaction) {}; transaction = nil
        let joined = work.wait(seconds: 5); try #require(joined && !work.failed)
    }

    @Test func failedRawCreationRetainsItsUUIDAndReleasesNamespaceOwnership() throws {
        let f = try NSBFixture(); var io = RecordingFileOperations()
        io.event = { event, _ in if event == .beforeDirectorySync { throw NSBFailure.injected } }
        let result = Result { try RecordingStore.create(root: f.paths.rawRoot, metadata: recordingMetadata(), operations: io) }
        #expect(nsbFailed(result)); try nsbAssertUnlocked(f.paths.rawRoot)
        let before = try nsbTree(f.paths.rawRoot)
        #expect(before.keys.contains(recordingTestID.uuidString + "/"))
        let retry = Result { try RecordingStore.create(root: f.paths.rawRoot, metadata: recordingMetadata()) }
        #expect(nsbFailed(retry)); let after = try nsbTree(f.paths.rawRoot); #expect(after == before)
    }
}

enum NSBFailure: Error { case injected, timeout, lock, invariant }
final class NSBFixture: @unchecked Sendable {
    private let directory: RecordingDirectoryFixture
    let root: URL, paths: RecordingPaths
    init() throws { let value = try RecordingDirectoryFixture(); directory = value; root = value.root; paths = try RecordingPaths(base: value.root) }
}
private final class NSBSourceLifetime: @unchecked Sendable {
    let source: RecordingDirectoryFixture
    init(_ source: RecordingDirectoryFixture) { self.source = source }
}
private final class NSBContentionProbe: @unchecked Sendable {
    private let root: URL, semaphore = DispatchSemaphore(value: 0), lock = NSLock()
    private var free = false
    init(root: URL) { self.root = root }
    var namespaceWasFree: Bool { lock.withLock { free } }
    func observe() {
        do { try nsbAssertUnlocked(root); lock.withLock { free = true } } catch { }
        semaphore.signal()
    }
    func wait() -> Bool { semaphore.wait(timeout: .now() + 1) == .success }
}
func nsbFailed<T>(_ result: Result<T, any Error>) -> Bool { if case .failure = result { return true }; return false }
func nsbRecord(_ receipt: RecordingArchiveReceipt, fileName: String = "original.pslrecording") -> RecordingTransferRecord {
    RecordingTransferRecord(schemaVersion: 1, receipt: receipt, fileName: fileName, state: .queued)
}
func nsbPrimeCapture(_ paths: RecordingPaths) throws { _ = try RecordingCaptureLease(recordingID: recordingTestID, rawRoot: paths.rawRoot) }
func nsbNames(_ root: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() }
func nsbFill(_ root: URL, to total: Int) throws {
    let existing = try nsbNames(root).count
    guard existing <= total else { throw NSBFailure.invariant }
    for index in existing..<total {
        // Unknown retained names and syntactically valid pending names both consume quota.
        let name = index.isMultiple(of: 2) ? "nsb-filler-\(index)" : ".pending-auto-\(UUID().uuidString)-\(UUID().uuidString)"
        let fd = open(root.appendingPathComponent(name).path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw NSBFailure.invariant }; close(fd)
    }
}
func nsbRemoveOneFiller(_ root: URL) throws {
    let names = try nsbNames(root), name = try #require(names.first { $0.hasPrefix("nsb-filler-") })
    try FileManager.default.removeItem(at: root.appendingPathComponent(name))
}
func nsbTree(_ root: URL) throws -> [String: Data] {
    var values: [String: Data] = [:]
    func walk(_ directory: URL, prefix: String) throws {
        for name in try nsbNames(directory) {
            let url = directory.appendingPathComponent(name), key = prefix + name
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            if attributes[.type] as? FileAttributeType == .typeDirectory { values[key + "/"] = Data(); try walk(url, prefix: key + "/") }
            else if attributes[.type] as? FileAttributeType == .typeSymbolicLink {
                values[key] = Data(try FileManager.default.destinationOfSymbolicLink(atPath: url.path).utf8)
            } else { values[key] = try Data(contentsOf: url) }
        }
    }
    try walk(root, prefix: ""); return values
}
func nsbPreserved(_ before: [String: Data], under root: URL) throws {
    let after = try nsbTree(root)
    for (name, bytes) in before { #expect(after[name] == bytes) }
}
final class NSBDirectoryLock {
    private var fd: Int32
    init(_ root: URL) throws {
        fd = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw NSBFailure.lock }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); fd = -1; throw NSBFailure.lock }
    }
    func release() { if fd >= 0 { flock(fd, LOCK_UN); close(fd); fd = -1 } }
    deinit { release() }
}
func nsbAssertUnlocked(_ root: URL) throws { let held = try NSBDirectoryLock(root); held.release() }
final class NSBWork: @unchecked Sendable {
    private let group = DispatchGroup(), lock = NSLock()
    private var failure = false
    var failed: Bool { lock.withLock { failure } }
    init(_ operation: @escaping @Sendable () throws -> Void) {
        group.enter()
        DispatchQueue.global().async { [self] in
            do { try operation() } catch { lock.withLock { failure = true } }
            group.leave()
        }
    }
    func wait(seconds: Double) -> Bool { group.wait(timeout: .now() + seconds) == .success }
}
