import Foundation
import Testing
@testable import PadelCore

/// Direct owner exports share the same namespace as transport. Count the
/// scratch directory and the new archive before creating either of them.
@Suite(.serialized) struct OwnerPracticeExportAdmissionTests {
    @Test(arguments: [4_094, 4_095, 4_096])
    func actualManagedExportReservesStageAndFinalName(initial: Int) throws {
        let root = try RecordingDirectoryFixture()
        defer { withExtendedLifetime(root) {} }
        let source = try O8Fixture(root.root, count: 1)
        let outbox = source.paths.outboxRoot
        let destination = outbox.appendingPathComponent(UUID().uuidString + ".pslpractice")
        try nsbFill(outbox, to: initial)
        let original = try nsbNames(outbox)
        let result = Result {
            try OwnerPracticeBundle.write(telemetry: source.telemetry, rawRoot: source.paths.rawRoot,
                notesRoot: source.paths.notesRoot, revision: 1, heartRate: .asRecorded, destination: destination)
        }
        let retained = try nsbNames(outbox)
        if initial == 4_094 {
            let receipt = try result.get()
            let target = try o8Directory(root.root, "independent")
            let checked = try o8Publish(destination, to: target)
            #expect(checked == receipt)
            #expect(retained == (original + [destination.lastPathComponent]).sorted())
        } else {
            #expect(nsbFailed(result))
            #expect(retained == original)
        }
        try nsbAssertUnlocked(outbox)
        try nsbAssertUnlocked(root.root)
    }

    @Test(arguments: ["inbox", "outbox"])
    func actualTransportLockBlocksDirectPracticeExportUntilExplicitRetry(area: String) throws {
        let root = try RecordingDirectoryFixture()
        defer { withExtendedLifetime(root) {} }
        let source = try O8Fixture(root.root, count: 1)
        let directory = area == "inbox" ? source.paths.inboxRoot : source.paths.outboxRoot
        let destination = directory.appendingPathComponent(UUID().uuidString + ".pslpractice")
        func write() throws -> OwnerPracticeReceipt {
            try OwnerPracticeBundle.write(telemetry: source.telemetry, rawRoot: source.paths.rawRoot,
                notesRoot: source.paths.notesRoot, revision: 1, heartRate: .asRecorded, destination: destination)
        }
        let before = try nsbNames(directory)
        let busy = try NSBDirectoryLock(directory)
        defer { busy.release() }
        #expect(throws: (any Error).self) { try write() }
        let after = try nsbNames(directory)
        #expect(after == before)
        try nsbAssertUnlocked(root.root)
        busy.release()
        let receipt = try write()
        let target = try o8Directory(root.root, "independent")
        let checked = try o8Publish(destination, to: target)
        #expect(checked == receipt)
        try nsbAssertUnlocked(directory)
        try nsbAssertUnlocked(root.root)
    }
}
