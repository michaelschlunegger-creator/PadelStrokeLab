import Foundation
import Testing
@testable import PadelCore

// Proposed narrow API: acquirePublication(prepared,base,current), lease.url/close(),
// discard(prepared,base). Missing APIs are deliberate until contract review/release.
@Suite(.serialized) struct VideoMotionExportLeaseTests {
    @Test func publicationOwnsTheRealStoreUntilExplicitCloseThenDeletionCanProceed() throws {
        let f = try ExportLifecycleFixture(), prepared = try f.prepare()
        let command = try f.value.command(), originals = try f.originals()
        let lease = try VideoMotionArchive.acquirePublication(prepared, base: f.value.phoneBase,
            current: { f.snapshot(f.value.authority) })
        #expect(lease.url == prepared.url)
        let report = try VideoMotionArchive.inspect(lease.url)
        #expect(report.binding == f.value.binding)
        #expect(throws: VideoMotionError.busy) { _ = try f.value.delete(command) }
        let statusBeforeClose = try OwnerPracticeDeletion.status(base: f.value.phoneBase, practiceID: command.practiceID)
        let originalsAfterRejection = try f.originals()
        #expect(statusBeforeClose == nil)
        #expect(originalsAfterRejection == originals)
        #expect(FileManager.default.fileExists(atPath: lease.url.path))
        try lease.close(); try lease.close()
        #expect(!FileManager.default.fileExists(atPath: prepared.url.path))
        _ = try f.value.delete(command)
        let completed = try OwnerPracticeDeletion.status(base: f.value.phoneBase, practiceID: command.practiceID)
        #expect(completed?.localComplete == true)
    }

    @Test func withdrawalDeniesNewPublicationButCannotPreventOwnedCleanup() throws {
        let f = try ExportLifecycleFixture(), prepared = try f.prepare(), originals = try f.originals()
        let activePrepared = try f.prepare()
        var currentAuthority = f.value.authority
        let active = try VideoMotionArchive.acquirePublication(activePrepared, base: f.value.phoneBase,
            current: { f.snapshot(currentAuthority) })
        currentAuthority = try OwnerAuthorityMutation.withdraw(from: f.value.authority, decisionID: UUID(),
            confirmedAtUnixSeconds: o6Wall + 40).resolve(from: f.value.authority)
        try active.close()
        #expect(!FileManager.default.fileExists(atPath: activePrepared.url.path))
        #expect(throws: (any Error).self) {
            _ = try VideoMotionArchive.acquirePublication(prepared, base: f.value.phoneBase,
                current: { f.snapshot(currentAuthority) })
        }
        try VideoMotionArchive.discard(prepared, base: f.value.phoneBase)
        try VideoMotionArchive.discard(prepared, base: f.value.phoneBase)
        #expect(!FileManager.default.fileExists(atPath: prepared.url.path))
        let originalsAfter = try f.originals()
        #expect(originalsAfter == originals)
        let reopened = try VideoMotionStore(base: f.value.phoneBase); reopened.close()
    }

    @Test(arguments: ["symlink", "replacement", "hardlink"], [false, true])
    func cleanupNeverRemovesASubstitutedFileAndAlwaysReleasesOwnership(substitution: String, activeLease: Bool) throws {
        let f = try ExportLifecycleFixture(), prepared = try f.prepare()
        let lease: VideoMotionExportLease?
        if activeLease {
            lease = try VideoMotionArchive.acquirePublication(prepared, base: f.value.phoneBase,
                current: { f.snapshot(f.value.authority) })
        } else { lease = nil }
        let external = f.value.temporary.root.appendingPathComponent("external-copy.pslvideo")
        try FileManager.default.copyItem(at: prepared.url, to: external)
        try FileManager.default.removeItem(at: prepared.url)
        switch substitution {
        case "symlink": try FileManager.default.createSymbolicLink(at: prepared.url, withDestinationURL: external)
        case "hardlink": try FileManager.default.linkItem(at: external, to: prepared.url)
        default: try FileManager.default.copyItem(at: external, to: prepared.url)
        }
        let unknown = f.exports.appendingPathComponent("unowned.bin")
        try Data("unowned".utf8).write(to: unknown)
        let bytes = try Data(contentsOf: external)
        if let lease {
            #expect(throws: (any Error).self) { try lease.close() }
            #expect(throws: (any Error).self) { try lease.close() }
        } else {
            #expect(throws: (any Error).self) { try VideoMotionArchive.discard(prepared, base: f.value.phoneBase) }
        }
        #expect(FileManager.default.fileExists(atPath: prepared.url.path))
        let externalAfter = try Data(contentsOf: external), unknownAfter = try Data(contentsOf: unknown)
        #expect(externalAfter == bytes)
        #expect(unknownAfter == Data("unowned".utf8))
        let reopened = try VideoMotionStore(base: f.value.phoneBase); reopened.close()
    }

    @Test func closingOnePreparedExportPreservesOtherPreparedAndUnknownFiles() throws {
        let f = try ExportLifecycleFixture(), first = try f.prepare(), second = try f.prepare()
        let secondBytes = try Data(contentsOf: second.url), originals = try f.originals()
        let unknown = f.exports.appendingPathComponent("unknown.bin")
        try Data("unknown".utf8).write(to: unknown)
        let lease = try VideoMotionArchive.acquirePublication(first, base: f.value.phoneBase,
            current: { f.snapshot(f.value.authority) })
        try lease.close()
        #expect(!FileManager.default.fileExists(atPath: first.url.path))
        let secondAfter = try Data(contentsOf: second.url), unknownAfter = try Data(contentsOf: unknown)
        let originalsAfter = try f.originals()
        #expect(secondAfter == secondBytes)
        #expect(unknownAfter == Data("unknown".utf8))
        #expect(originalsAfter == originals)
        try VideoMotionArchive.discard(second, base: f.value.phoneBase)
    }
}
