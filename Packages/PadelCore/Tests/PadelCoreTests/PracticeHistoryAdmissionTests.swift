import Darwin
import Foundation
import Testing
@testable import PadelCore

// Real bounded v1 and v2 ledger files. Seed canonical completed records in
// bulk, then use production code for every boundary operation and read-back.
private final class LifetimeFixture {
    let root: RecordingDirectoryFixture
    let base: URL, paths: RecordingPaths
    let owner: OwnerPracticeIdentity
    var phone: PracticeSetupChannel?
    let connection: RecordingConnectivity
    private struct Legacy: Codable {
        let schemaVersion: Int, commandBytes: Data, device: OwnerPracticeDevice
        let targets: [OwnerPracticeDeletion.Target], telemetry: Bool, localComplete: Bool, peerComplete: Bool
    }
    private struct Identity: Codable {
        let schemaVersion: Int, base: OwnerBundleNode, directory: OwnerBundleNode
    }
    init(old: Int = 0, current: Int) throws {
        root = try RecordingDirectoryFixture()
        base = try o8Directory(root.root, "sender")
        paths = try RecordingPaths(base: base)
        connection = RecordingConnectivity(paths: paths, backgroundStateProvider: nil, backgroundTimeout: 5)
        owner = try o6Authority()
        let channel = try PracticeSetupChannel(base: base, localInstallationEpoch: o6Phone, device: .phone, intent: .createNew)
        let peer = try PracticeSetupChannel(base: o8Directory(root.root, "watch"), localInstallationEpoch: o6Watch,
                                            device: .watch, intent: .createNew)
        try channel.request(.enrollment(owner))
        let transition = try peer.sequence(channel.dispatchPending())
        try peer.acknowledge(channel.mirror(transition))
        phone = channel
        for (version, count) in [(1, old), (2, current)] where count > 0 {
            let dir = try o8Directory(base, "OwnerPracticeDeletionOperations-v" + String(version))
            let parent = try OwnerBundleAnchor(base), child = try OwnerBundleAnchor(dir)
            let identity = try Identity(schemaVersion: version, base: OwnerBundleNode(fd: parent.fd, directory: true),
                                        directory: OwnerBundleNode(fd: child.fd, directory: true))
            try OwnerCanonical.encode(identity, domain: "PSLOwnerDeletionLedger" + String(version), limit: 4096)
                .write(to: dir.appendingPathComponent("identity.json"))
            for i in 0..<count {
                let id = o6ID(5000000 + version * 1000 + i)
                let bytes: Data
                if version == 1 {
                    let command = try legacy(id)
                    let record = Legacy(schemaVersion: 1, commandBytes: try command.encoded(), device: .phone,
                        targets: [], telemetry: false, localComplete: true, peerComplete: false)
                    bytes = try OwnerCanonical.encode(record, domain: "PSLOwnerDeletionIntent1", limit: 32768)
                } else {
                    let command = try whole(id)
                    bytes = try OwnerPracticeDeletion.WholePracticeIntent(schemaVersion: 2, commandBytes: command.encoded(),
                        device: .phone, effectiveRecordingIDs: [], rawMetadataProofs: [], targets: [], telemetry: false,
                        telemetryProofBytes: nil, localComplete: true, peerComplete: false).encoded()
                }
                try bytes.write(to: dir.appendingPathComponent(id.uuidString.lowercased() + ".json"))
            }
        }
        let records = try OwnerPracticeDeletion.pending(base: base)
        try #require(records.count == old + current)
    }
    func reopen() throws {
        phone = nil
        phone = try PracticeSetupChannel(base: base, localInstallationEpoch: o6Phone, device: .phone, intent: .openExisting)
    }
    func legacy(_ id: UUID) throws -> OwnerPracticeDeletionCommand {
        try .init(operationID: UUID(), authority: owner, practiceID: id, recordingIDs: [], revisions: [], requester: .phone)
    }
    func whole(_ id: UUID) throws -> OwnerPracticeDeletionCommand {
        try .wholePractice(operationID: UUID(), authority: owner, practiceID: id, recordingIDs: [], requester: .phone)
    }
    func binding(_ id: UUID, recordingID: UUID = UUID()) throws -> VideoMotionBinding {
        try .init(sessionID: UUID(), recordingID: recordingID, preparation: OwnerPreparation(authority: owner, practiceID: id,
            draft: PracticeSetupDraft(originInstallationEpoch: o6Phone, preparationID: UUID(), revision: 1,
                preferences: .init(currentRacketArm: .right, usualHand: .right, intendedDrill: .otherUnclassified,
                                   captureMode: .videoMotionMixedReferenceV1))),
            createdAtUnixSeconds: o6Wall + 1, appBuild: "lifetime")
    }
    func record(_ id: UUID) throws {
        let store = try VideoMotionStore(base: base)
        defer { store.close() }
        _ = try store.create(binding(id), authority: owner)
    }
    func remove(_ id: UUID, fault: ((OwnerPracticeDeletionStage) throws -> Void)? = nil) throws {
        let command = try OwnerPracticeDeletion.makeWholePracticeCommand(base: base, authority: owner,
                                                                         practiceID: id, requester: .phone)
        let channel = try #require(phone)
        _ = try OwnerPracticeDeletion.performWholePractice(command: command, base: base, device: .phone,
                                                            channel: channel, connectivity: connection, fault: fault)
    }
    func deletePractice(_ id: UUID, legacy: Bool, fault: ((OwnerPracticeDeletionStage) throws -> Void)? = nil) throws {
        guard legacy else { return try remove(id, fault: fault) }
        let command = try OwnerPracticeDeletion.makeCommand(base: base, authority: owner, practiceID: id, requester: .phone)
        _ = try OwnerPracticeDeletion.perform(command: command, base: base, device: .phone,
                                              channel: #require(phone), fault: fault)
    }

    // Move the real private directory before throwing so normal cancellation
    // cannot clean the pinned path. No regenerated files or source on retry.
    func interruptRawImport(after count: Int, heartRate: OwnerPracticeHeartRateSelection = .asRecorded)
        throws -> (stage: URL, receipt: OwnerPracticeReceipt, telemetry: OwnerPracticeTelemetry) {
        let donor = try O8Fixture(o8Directory(root.root, "donor"))
        let (url, receipt) = try donor.write(heartRate: heartRate)
        let namespace = base.appendingPathComponent(OwnerPracticeReceiptStore.directoryName)
        let stage = namespace.appendingPathComponent(".stage-" + UUID().uuidString)
        var imported = 0
        do {
            let pending = try OwnerPracticeBundle.prepareImport(from: url, destinationBase: base) { point in
                guard point == .rawImported else { return }
                imported += 1
                guard imported == count else { return }
                let name = try #require(try nsbNames(namespace).first { $0.hasPrefix(".stage-") })
                try FileManager.default.moveItem(at: namespace.appendingPathComponent(name), to: stage)
                throw O8Injected.stop
            }
            pending.cancel()
            Issue.record("Import completed before the requested interruption")
        } catch O8Injected.stop {}
        try FileManager.default.removeItem(at: url)
        try #require(!FileManager.default.fileExists(atPath: url.path))
        try #require(imported == count && receipt.recordingIDs.count == 2)
        try #require(try nsbNames(stage) == ["Recordings", "bundle.pslpractice", "components", "manifest.json"])
        let raw = try nsbNames(stage.appendingPathComponent("Recordings/raw"))
        try #require(raw == receipt.recordingIDs.prefix(count).map(\.uuidString).sorted())
        try reopen()
        return (stage, receipt, donor.telemetry)
    }
}

@Suite(.serialized) struct PracticeHistoryAdmissionTests {
    @Test(arguments: [0, 256])
    func lastAvailablePracticeCanRecordTwoSetsAndFinishInterruptedDeletion(legacy: Int) throws {
        let f = try LifetimeFixture(old: legacy, current: legacy == 0 ? 510 : 255)
        let id = UUID()
        try f.record(id)
        try f.reopen()
        try f.record(id)
        let before = try nsbTree(f.base)
        #expect(throws: VideoMotionError.capacity) { try f.record(UUID()) }
        let after = try nsbTree(f.base)
        #expect(after == before)
        #expect(throws: G1Stop.boundary) {
            try f.remove(id) { stage in if stage == .intentPersisted { throw G1Stop.boundary } }
        }
        let first = try OwnerPracticeDeletion.status(base: f.base, practiceID: id)
        try #require(first?.localComplete == false && first?.effectiveRecordingIDs.count == 2)
        try f.reopen()
        try f.remove(id)
        let final = try OwnerPracticeDeletion.pending(base: f.base)
        #expect(final.count == (legacy == 0 ? 511 : 512))
        #expect(final.contains { $0.command == first?.command && $0.localComplete })
        #expect(throws: VideoMotionError.capacity) { try f.record(UUID()) }
    }

    @Test(arguments: [1, 2])
    func existingFullLedgerStillReplaysWithoutEviction(version: Int) throws {
        let f = try LifetimeFixture(old: version == 1 ? 512 : 0, current: version == 2 ? 512 : 0)
        let before = try nsbTree(f.base)
        let entries = try OwnerPracticeDeletion.pending(base: f.base)
        let existing = try #require(entries.first)
        let channel = try #require(f.phone)
        let replay = try OwnerPracticeDeletionRequest.local(existing.command.practiceID).execute(
            base: f.base, device: .phone, channel: channel, connectivity: f.connection)
        #expect(replay.acknowledgment.command == existing.command)
        #expect(throws: OwnerChannelError.capacity) {
            try channel.beginPhonePractice(practiceID: UUID(), preparationID: UUID(), owner: f.owner)
        }
        let after = try nsbTree(f.base)
        #expect(after == before)
    }

    @Test func journalReservesOneSlotUntilDeletionAndNoOtherIntentCanConsumeIt() throws {
        let f = try LifetimeFixture(old: 256, current: 255)
        let id = UUID()
        try f.phone?.beginPhonePractice(practiceID: id, preparationID: UUID(), owner: f.owner)
        try f.reopen()
        #expect(throws: VideoMotionError.capacity) { try f.record(UUID()) }
        let channel = try #require(f.phone)
        let other = try f.legacy(UUID())
        #expect(throws: OwnerTelemetryError.capacity) {
            _ = try OwnerPracticeDeletion.perform(command: other, base: f.base, device: .phone, channel: channel)
        }
        try f.record(id)
        try f.remove(id)
        let final = try OwnerPracticeDeletion.pending(base: f.base)
        #expect(final.count == 512 && !final.contains { $0.command.operationID == other.operationID })
    }

    @Test func heldReceiptAndCrashBeforeManifestRemainRecoverable() throws {
        let f = try LifetimeFixture(current: 510)
        let source = try O8Fixture(o8Directory(f.root.root, "donor"))
        let (archive, receipt) = try source.write()
        let stage = try OwnerPracticeBundle.prepareImport(from: archive, destinationBase: f.base)
        defer { stage.cancel() }
        #expect(throws: VideoMotionError.capacity) { try f.record(UUID()) }
        try f.record(receipt.practiceID)
        stage.cancel()
        let directory = f.base.appendingPathComponent(OwnerPracticeReceiptStore.directoryName)
        let abandoned = try o8Directory(directory, ".stage-" + UUID().uuidString)
        try f.reopen()
        let recovered = try o8Publish(archive, to: f.base)
        #expect(recovered == receipt)
        #expect(!FileManager.default.fileExists(atPath: abandoned.path))
        #expect(throws: VideoMotionError.capacity) { try f.record(UUID()) }
        try f.remove(receipt.practiceID)
        #expect(try OwnerPracticeDeletion.status(base: f.base, practiceID: receipt.practiceID)?.localComplete == true)
    }

    @Test(arguments: ["manifest", "components", "unknown", "invalid"])
    func recoverOnlyCheckedEmptyReceiptReservations(kind: String) throws {
        let f = try LifetimeFixture(current: 509)
        let (archive, receipt) = try O8Fixture(o8Directory(f.root.root, "donor")).write()
        let held = try OwnerPracticeBundle.prepareImport(from: archive, destinationBase: f.base)
        let store = try OwnerPracticeReceiptStore(base: f.base)
        let stageName = try #require(try nsbNames(store.directoryURL).first { $0.hasPrefix(".stage-") })
        let stage = store.directoryURL.appendingPathComponent(stageName)
        let original = try Data(contentsOf: stage.appendingPathComponent("manifest.json"))
        try #require(OwnerBundleIO.digest(original) == receipt.inventorySHA256)
        held.cancel()
        _ = try o8Directory(store.directoryURL, stageName)
        try (kind == "invalid" ? Data(original.dropLast()) : original).write(to: stage.appendingPathComponent("manifest.json"))
        if kind == "components" { _ = try o8Directory(stage, "components") }
        if kind == "unknown" { try Data("retain".utf8).write(to: stage.appendingPathComponent("other.bin")) }
        try f.reopen()
        let other = UUID()
        try f.record(other)
        if kind == "unknown" || kind == "invalid" {
            let before = try nsbTree(stage)
            #expect(throws: (any Error).self) { try f.remove(other) }
            let after = try nsbTree(stage)
            #expect(before == after)
            #expect(try OwnerPracticeDeletion.status(base: f.base, practiceID: other) == nil)
        } else {
            try f.remove(other)
            #expect(!FileManager.default.fileExists(atPath: stage.path))
            #expect(try o8Publish(archive, to: f.base) == receipt)
            try f.remove(receipt.practiceID)
        }
    }

    @Test(arguments: [true, false])
    func telemetryBootstrapCannotHideBytesOrBlockOtherPractices(empty: Bool) throws {
        let f = try LifetimeFixture(current: 510)
        let dir = try o8Directory(f.base, OwnerTelemetryStore.directoryName)
        let marker = f.base.appendingPathComponent("." + OwnerTelemetryStore.directoryName)
        let pending = Data("pending\n".utf8)
        try pending.write(to: marker)
        let other = UUID()
        if empty {
            try f.record(other)
            try f.remove(other)
            #expect(try Data(contentsOf: marker) == pending)
            #expect(try nsbNames(dir).isEmpty)
        } else {
            try Data("unattributed".utf8).write(to: dir.appendingPathComponent("unknown"))
            let before = try nsbTree(dir)
            #expect(throws: (any Error).self) { try f.record(other) }
            let after = try nsbTree(dir)
            #expect(before == after)
        }
    }

    @Test(arguments: [false, true])
    func exactBootstrapCanFinishOnlyOnNewTelemetryCreation(hasDirectory: Bool) throws {
        let f = try LifetimeFixture(current: 0)
        let marker = f.base.appendingPathComponent("." + OwnerTelemetryStore.directoryName)
        try Data("pending\n".utf8).write(to: marker)
        if hasDirectory { _ = try o8Directory(f.base, OwnerTelemetryStore.directoryName) }
        let value = try o6Telemetry()
        #expect(throws: (any Error).self) {
            try OwnerTelemetryStore.open(base: f.base, practiceID: o6Practice, expectedHeader: value.header)
        }
        let store = try OwnerTelemetryStore.create(base: f.base, telemetry: value)
        store.close()
        let reopened = try OwnerTelemetryStore.open(base: f.base, practiceID: o6Practice, expectedHeader: value.header)
        defer { reopened.close() }
        // An unfinalized practice must acquire the durable interruption flag on reopening.
        var expected = value
        expected.markReopenedPartial()
        #expect(reopened.snapshot.incompleteReasons.contains(.reopenedPartial))
        #expect(try reopened.snapshot.encoded() == expected.encoded())
    }

    @Test(arguments: ["empty", "header", "component", "damaged", "extra"])
    func interruptedImportResumesOnlyWithExactSource(kind: String) throws {
        let f = try LifetimeFixture(current: 0)
        let source = try O8Fixture(o8Directory(f.root.root, "donor"))
        let (url, receipt) = try source.write()
        let original = try Data(contentsOf: url)
        let prepared = try OwnerPracticeBundle.prepareImport(from: url, destinationBase: f.base)
        let ns = f.base.appendingPathComponent(OwnerPracticeReceiptStore.directoryName)
        let name = try #require(try nsbNames(ns).first { $0.hasPrefix(".stage-") })
        let stage = ns.appendingPathComponent(name)
        let manifest = try Data(contentsOf: stage.appendingPathComponent("manifest.json"))
        let parts = stage.appendingPathComponent("components")
        let part = try #require(try nsbNames(parts).first)
        let first = try Data(contentsOf: parts.appendingPathComponent(part))
        prepared.cancel()
        _ = try o8Directory(ns, name)
        _ = try o8Directory(stage, "components")
        try manifest.write(to: stage.appendingPathComponent("manifest.json"))
        var prefix = Data(original.prefix(kind == "empty" ? 0 : 12 + manifest.count + 10))
        if kind == "damaged" { prefix[0] ^= 0x01 }
        try prefix.write(to: stage.appendingPathComponent("bundle.pslpractice"))
        if kind == "component" { try first.prefix(10).write(to: parts.appendingPathComponent(part)) }
        if kind == "extra" { try first.write(to: parts.appendingPathComponent("unknown")) }
        let before = try nsbTree(stage)
        try f.reopen()
        let imported = try o8Publish(url, to: f.base)
        #expect(imported == receipt)
        if kind == "damaged" || kind == "extra" {
            let after = try nsbTree(stage)
            #expect(before == after)
            #expect(throws: (any Error).self) { try f.remove(receipt.practiceID) }
        } else {
            #expect(!FileManager.default.fileExists(atPath: stage.path))
            try f.remove(receipt.practiceID)
            #expect(try OwnerPracticeDeletion.status(base: f.base, practiceID: receipt.practiceID)?.localComplete == true)
        }
        #expect(try Data(contentsOf: url) == original)
    }

    @Test(arguments: ["first", "all", "telemetry", "excluded"])
    func interruptedRawImportIsPrivateAndDeletableWithoutDonor(kind: String) throws {
        let f = try LifetimeFixture(current: 0)
        let other = UUID()
        try f.record(other)
        let (stage, receipt, telemetry) = try f.interruptRawImport(after: kind == "first" ? 1 : 2,
            heartRate: kind == "excluded" ? .excludedByOwner : .asRecorded)
        if kind == "telemetry" { try OwnerTelemetryStore.create(base: stage, telemetry: telemetry).close() }
        let before = try nsbTree(stage)
        let store = try OwnerPracticeReceiptStore(base: f.base)
        #expect(try OwnerPracticeTransferInventory.snapshots(base: f.base).isEmpty)
        #expect(try store.receipt(practiceID: receipt.practiceID, revision: receipt.revision) == nil)
        try f.remove(other)
        #expect(try OwnerPracticeDeletion.status(base: f.base, practiceID: other)?.localComplete == true)
        #expect(try OwnerPracticeDeletion.status(base: f.base, practiceID: receipt.practiceID) == nil)
        #expect(try nsbTree(stage) == before)
        #expect(try OwnerPracticeTransferInventory.snapshots(base: f.base).isEmpty)
        #expect(try store.receipt(practiceID: receipt.practiceID, revision: receipt.revision) == nil)
        #expect(throws: G1Stop.boundary) {
            try f.remove(receipt.practiceID) { if $0 == .intentPersisted { throw G1Stop.boundary } }
        }
        let intent = try #require(try OwnerPracticeDeletion.status(base: f.base, practiceID: receipt.practiceID))
        #expect(!intent.localComplete && intent.effectiveRecordingIDs == receipt.recordingIDs)
        #expect(try nsbTree(stage) == before)
        try f.reopen()
        try f.remove(receipt.practiceID)
        let finished = try #require(try OwnerPracticeDeletion.status(base: f.base, practiceID: receipt.practiceID))
        #expect(finished.localComplete && !finished.peerComplete && finished.command == intent.command)
        #expect(!FileManager.default.fileExists(atPath: stage.path))
        #expect(try OwnerPracticeTransferInventory.snapshots(base: f.base).isEmpty)
        for id in receipt.recordingIDs {
            let marker = f.paths.notesRoot.appendingPathComponent(".transactions/\(id.uuidString).deleted.json")
            #expect(FileManager.default.fileExists(atPath: marker.path))
        }
    }

    @Test(arguments: ["mirror", "component", "raw", "labels", "rawReceipt", "lock", "gap", "unknown",
                      "badReceipt", "earlyTelemetry", "extraTelemetry", "badTelemetry", "noncanonical"])
    func interruptedRawImportRejectsInconsistentBytes(kind: String) throws {
        let f = try LifetimeFixture(current: 0)
        let (stage, receipt, telemetry) = try f.interruptRawImport(after: kind == "earlyTelemetry" ? 1 : 2)
        let id = receipt.recordingIDs[0].uuidString
        let corrupt = Data("unattributed".utf8)
        var retained = stage
        switch kind {
        case "mirror": try corrupt.write(to: stage.appendingPathComponent("bundle.pslpractice"))
        case "component": try corrupt.write(to: stage.appendingPathComponent("components/evidence.json"))
        case "raw": try corrupt.write(to: stage.appendingPathComponent("Recordings/raw/\(id)/metadata.json"))
        case "labels": try corrupt.write(to: stage.appendingPathComponent("Recordings/notes/\(id)/labels.json"))
        case "rawReceipt": try corrupt.write(to: stage.appendingPathComponent("Recordings/notes/\(id)/receipt.json"))
        case "lock": try corrupt.write(to: stage.appendingPathComponent("Recordings/notes/.transactions/\(id).lock"))
        case "gap":
            for path in ["raw/\(id)", "notes/\(id)", "notes/.transactions/\(id).lock"] {
                try FileManager.default.removeItem(at: stage.appendingPathComponent("Recordings/" + path))
            }
        case "unknown": try corrupt.write(to: stage.appendingPathComponent("Recordings/inbox/other"))
        case "badReceipt": try corrupt.write(to: stage.appendingPathComponent("receipt.json"))
        case "earlyTelemetry", "extraTelemetry", "badTelemetry":
            try OwnerTelemetryStore.create(base: stage, telemetry: telemetry).close()
            let namespace = stage.appendingPathComponent(OwnerTelemetryStore.directoryName)
            if kind == "extraTelemetry" { try corrupt.write(to: namespace.appendingPathComponent("other")) }
            if kind == "badTelemetry" {
                try corrupt.write(to: namespace.appendingPathComponent(receipt.practiceID.uuidString.lowercased() + "/telemetry.json"))
            }
        default:
            retained = stage.deletingLastPathComponent().appendingPathComponent(".stage-invalid")
            try FileManager.default.moveItem(at: stage, to: retained)
        }
        let before = try nsbTree(retained)
        #expect(throws: (any Error).self) { try f.remove(receipt.practiceID) }
        #expect(throws: (any Error).self) {
            _ = try OwnerPracticeDeletion.makeCommand(base: f.base, authority: f.owner,
                practiceID: receipt.practiceID, requester: .phone)
        }
        #expect(try OwnerPracticeDeletion.status(base: f.base, practiceID: receipt.practiceID) == nil)
        #expect(try nsbTree(retained) == before)
    }

    @Test(arguments: ["legacy", "changed", "replaced", "renamed", "legacyRenamed"])
    func interruptedRawImportChecksPinnedStageAgainAfterIntent(kind: String) throws {
        let f = try LifetimeFixture(current: 0)
        let (stage, receipt, _) = try f.interruptRawImport(after: 1)
        func remove(_ fault: ((OwnerPracticeDeletionStage) throws -> Void)? = nil) throws {
            if kind.hasPrefix("legacy") {
                let command = try OwnerPracticeDeletion.makeCommand(base: f.base, authority: f.owner,
                    practiceID: receipt.practiceID, requester: .phone)
                try #require(command.recordingIDs == receipt.recordingIDs)
                _ = try OwnerPracticeDeletion.perform(command: command, base: f.base, device: .phone,
                                                      channel: #require(f.phone), fault: fault)
            } else { try f.remove(receipt.practiceID, fault: fault) }
        }
        #expect(throws: G1Stop.boundary) {
            try remove { if $0 == .intentPersisted { throw G1Stop.boundary } }
        }
        let first = try #require(try OwnerPracticeDeletion.status(base: f.base, practiceID: receipt.practiceID))
        try #require(!first.localComplete && first.effectiveRecordingIDs == receipt.recordingIDs)
        var retained = stage
        if kind == "renamed" || kind == "legacyRenamed" {
            retained = stage.deletingLastPathComponent().appendingPathComponent(".stage-" + UUID().uuidString)
            try FileManager.default.moveItem(at: stage, to: retained)
        } else if kind == "replaced" {
            let previous = f.root.root.appendingPathComponent("prior")
            try FileManager.default.moveItem(at: stage, to: previous)
            try FileManager.default.copyItem(at: previous, to: stage)
        } else {
            let id = receipt.recordingIDs[0].uuidString
            try Data("changed".utf8).write(to: stage.appendingPathComponent("Recordings/notes/\(id)/labels.json"))
        }
        let before = try nsbTree(retained)
        try f.reopen()
        #expect(throws: (any Error).self) { try remove() }
        let retry = try #require(try OwnerPracticeDeletion.status(base: f.base, practiceID: receipt.practiceID))
        #expect(!retry.localComplete && retry.command == first.command)
        #expect(try nsbTree(retained) == before)
    }

    @Test(arguments: [false, true], ["movedFinal", "clonedFinal", "clonedStage", "lateClone", "lateFinal",
                                     "overlap", "unrelated", "unknown"])
    func interruptedRawImportRechecksEveryNamespaceEntry(legacy: Bool, kind: String) throws {
        let f = try LifetimeFixture(current: 0)
        let store = try OwnerPracticeReceiptStore(base: f.base)
        let source: URL, target: UUID
        let displaced = f.root.root.appendingPathComponent("displaced")
        if ["movedFinal", "clonedFinal", "lateFinal"].contains(kind) {
            let (archive, receipt) = try O8Fixture(o8Directory(f.root.root, "donor")).write(heartRate: .excludedByOwner)
            _ = try o8Publish(archive, to: f.base)
            target = receipt.practiceID
            source = try store.open(practiceID: target, revision: receipt.revision).directoryURL
        } else {
            let (stage, receipt, _) = try f.interruptRawImport(after: 1)
            if ["overlap", "unrelated", "unknown"].contains(kind) {
                target = UUID()
                try FileManager.default.moveItem(at: stage, to: displaced)
                source = displaced
                let video = try VideoMotionStore(base: f.base)
                _ = try video.create(f.binding(target, recordingID: kind == "overlap" ? receipt.recordingIDs[1] : UUID()),
                                     authority: f.owner)
                video.close()
            } else { source = stage; target = receipt.practiceID }
        }
        let destination = store.directoryURL.appendingPathComponent(kind == "lateFinal"
            ? OwnerPracticeReceiptStore.name(target, 1) : ".stage-" + UUID().uuidString)
        if kind == "lateClone" || kind == "lateFinal" {
            try FileManager.default.copyItem(at: source, to: displaced)
            #expect(throws: (any Error).self) {
                try f.deletePractice(target, legacy: legacy) { point in
                    if point == .beforeCompletion { try FileManager.default.moveItem(at: displaced, to: destination) }
                }
            }
            #expect(FileManager.default.fileExists(atPath: destination.path))
            #expect(try OwnerPracticeDeletion.status(base: f.base, practiceID: target)?.localComplete == false)
            return
        }
        #expect(throws: G1Stop.boundary) {
            try f.deletePractice(target, legacy: legacy) { if $0 == .intentPersisted { throw G1Stop.boundary } }
        }
        let first = try #require(try OwnerPracticeDeletion.status(base: f.base, practiceID: target))
        try #require(!first.localComplete)
        if kind == "clonedStage" || kind == "clonedFinal" {
            try FileManager.default.copyItem(at: source, to: destination)
            try FileManager.default.moveItem(at: source, to: displaced)
        } else { try FileManager.default.moveItem(at: source, to: destination) }
        if kind == "unknown" { try Data("retain".utf8).write(to: destination.appendingPathComponent("unknown.bin")) }
        let before = try nsbTree(destination)
        try f.reopen()
        if kind == "unrelated" {
            try f.deletePractice(target, legacy: legacy)
        } else {
            #expect(throws: (any Error).self) { try f.deletePractice(target, legacy: legacy) }
        }
        let after = try #require(try OwnerPracticeDeletion.status(base: f.base, practiceID: target))
        #expect(after.command == first.command && after.localComplete == (kind == "unrelated"))
        #expect(try nsbTree(destination) == before)
    }

    @Test(arguments: [false, true])
    func interruptedRawImportRechecksOtherVideoIDsBeforeRetry(legacy: Bool) throws {
        let f = try LifetimeFixture(current: 0)
        let (stage, receipt, _) = try f.interruptRawImport(after: 1)
        let target = receipt.practiceID
        #expect(throws: G1Stop.boundary) {
            try f.deletePractice(target, legacy: legacy) { if $0 == .intentPersisted { throw G1Stop.boundary } }
        }
        let first = try #require(try OwnerPracticeDeletion.status(base: f.base, practiceID: target))
        try #require(!first.localComplete && first.effectiveRecordingIDs == receipt.recordingIDs)
        let other = UUID()
        let video = try VideoMotionStore(base: f.base)
        _ = try video.create(f.binding(other, recordingID: receipt.recordingIDs[1]), authority: f.owner)
        video.close()
        let videoBefore = try nsbTree(video.directoryURL), stageBefore = try nsbTree(stage)
        try f.reopen()
        #expect(throws: (any Error).self) { try f.deletePractice(target, legacy: legacy) }
        let retry = try #require(try OwnerPracticeDeletion.status(base: f.base, practiceID: target))
        #expect(retry.command == first.command && !retry.localComplete)
        #expect(try OwnerPracticeDeletion.status(base: f.base, practiceID: other) == nil)
        for id in receipt.recordingIDs {
            let marker = f.paths.notesRoot.appendingPathComponent(".transactions/\(id.uuidString).deleted.json")
            #expect(!FileManager.default.fileExists(atPath: marker.path))
        }
        #expect(try nsbTree(video.directoryURL) == videoBefore)
        #expect(try nsbTree(stage) == stageBefore)
    }

    @Test(arguments: [false, true], ["differentMetadata", "unknownOnly", "extra", "matching"])
    func interruptedRawImportLegacyChecksUnextractedLiveRaw(retrying: Bool, kind: String) throws {
        let f = try LifetimeFixture(current: 0)
        let (stage, receipt, _) = try f.interruptRawImport(after: 1)
        let id = receipt.recordingIDs[1], target = receipt.practiceID
        let unrelated = try o8Directory(f.paths.rawRoot, UUID().uuidString)
        try Data("unrelated".utf8).write(to: unrelated.appendingPathComponent("preserve.bin"))
        let original = try nsbTree(unrelated)
        if retrying {
            #expect(throws: G1Stop.boundary) {
                try f.deletePractice(target, legacy: true) { if $0 == .intentPersisted { throw G1Stop.boundary } }
            }
            try f.reopen()
        }
        let live = f.paths.rawRoot.appendingPathComponent(id.uuidString)
        switch kind {
        case "differentMetadata":
            let different = try o6Context(11)
            try #require(different.recordingID == id)
            _ = try RecordingStore.create(root: f.paths.rawRoot, metadata: different.metadata)
        case "unknownOnly":
            _ = try o8Directory(f.paths.rawRoot, id.uuidString)
        default:
            let donor = f.root.root.appendingPathComponent("donor/Recordings/raw/" + id.uuidString)
            try FileManager.default.copyItem(at: donor, to: live)
        }
        if kind == "unknownOnly" || kind == "extra" {
            try Data("retained".utf8).write(to: live.appendingPathComponent("preserve.bin"))
        }
        let rawBefore = try nsbTree(live), stageBefore = try nsbTree(stage)
        if kind == "matching" {
            try f.deletePractice(target, legacy: true)
            #expect(try OwnerPracticeDeletion.status(base: f.base, practiceID: target)?.localComplete == true)
            #expect(!FileManager.default.fileExists(atPath: live.path))
        } else {
            #expect(throws: (any Error).self) { try f.deletePractice(target, legacy: true) }
            #expect(try OwnerPracticeDeletion.status(base: f.base, practiceID: target)?.localComplete != true)
            for recordingID in receipt.recordingIDs {
                let marker = f.paths.notesRoot.appendingPathComponent(".transactions/\(recordingID.uuidString).deleted.json")
                #expect(!FileManager.default.fileExists(atPath: marker.path))
            }
            #expect(try nsbTree(live) == rawBefore)
            #expect(try nsbTree(stage) == stageBefore)
        }
        #expect(try nsbTree(unrelated) == original)
    }

    @Test(arguments: [false, true], ["current", "old", "inbox", "notes", "matchingCurrent", "matchingInbox", "matchingNotes"])
    func interruptedRawImportPrivateCopiesLegacyWithoutOrdinaryRaw(retrying: Bool, kind: String) throws {
        let f = try LifetimeFixture(current: 0)
        let (stage, receipt, _) = try f.interruptRawImport(after: 1)
        let id = receipt.recordingIDs[1], target = receipt.practiceID
        if retrying {
            #expect(throws: G1Stop.boundary) {
                try f.deletePractice(target, legacy: true) { if $0 == .intentPersisted { throw G1Stop.boundary } }
            }
            try f.reopen()
        }
        let different = try o6Context(11)
        try #require(different.recordingID == id)
        let donor = f.root.root.appendingPathComponent("donor/Recordings")
        let payload: URL
        switch kind {
        case "notes", "matchingNotes":
            payload = f.paths.notesRoot.appendingPathComponent(id.uuidString)
            try FileManager.default.copyItem(at: donor.appendingPathComponent("notes/" + id.uuidString), to: payload)
            if kind == "notes" { try Data("unknown".utf8).write(to: payload.appendingPathComponent("preserve.bin")) }
        case "inbox", "matchingInbox":
            payload = try o8Directory(f.paths.inboxRoot, id.uuidString)
            let archive = payload.appendingPathComponent(UUID().uuidString + ".pslrecording")
            if kind == "matchingInbox" {
                try FileManager.default.copyItem(at: stage.appendingPathComponent("components/" + OwnerPracticeBundle.rawName(id)),
                                                 to: archive)
            } else {
                let foreign = try RecordingPaths(base: o8Directory(f.root.root, "other-source"))
                let raw = try RecordingStore.create(root: foreign.rawRoot, metadata: different.metadata)
                let clock = different.metadata.clock.domainID
                for stream in RecordingStream.allCases {
                    try raw.append(RecordingChunk(recordingID: id, clockDomainID: clock, stream: stream, sequence: 0,
                        samples: [RecordingSample(timestamp: 10.5, values: Array(repeating: 0.5, count: stream.componentCount))]))
                }
                try raw.finalize(stopRequestTimestamp: 12, reason: .userStopped)
                let timeline = try CaptureTimeline(recordingID: id, clockDomainID: clock,
                    events: [.init(kind: .start, timestamp: 10), .init(kind: .stopped, timestamp: 12)])
                _ = try RecordingArchive.write(recordingID: id, rawRoot: foreign.rawRoot, timeline: timeline, destination: archive)
            }
        default:
            let prefix = kind == "old" ? ".incoming-" : ".incoming-" + id.uuidString + "-"
            let incoming = try o8Directory(f.paths.rawRoot, prefix + UUID().uuidString)
            payload = incoming.appendingPathComponent(id.uuidString)
            if kind == "matchingCurrent" {
                try FileManager.default.copyItem(at: donor.appendingPathComponent("raw/" + id.uuidString), to: payload)
            } else { _ = try RecordingStore.create(root: incoming, metadata: different.metadata) }
        }
        try #require(!FileManager.default.fileExists(atPath: f.paths.rawRoot.appendingPathComponent(id.uuidString).path))
        let original = try nsbTree(payload), owner = try nsbTree(stage)
        if kind.hasPrefix("matching") {
            try f.deletePractice(target, legacy: true)
            #expect(try OwnerPracticeDeletion.status(base: f.base, practiceID: target)?.localComplete == true)
            #expect(!FileManager.default.fileExists(atPath: payload.path))
        } else {
            #expect(throws: (any Error).self) { try f.deletePractice(target, legacy: true) }
            #expect(try OwnerPracticeDeletion.status(base: f.base, practiceID: target)?.localComplete != true)
            for recordingID in receipt.recordingIDs {
                let marker = f.paths.notesRoot.appendingPathComponent(".transactions/\(recordingID.uuidString).deleted.json")
                #expect(!FileManager.default.fileExists(atPath: marker.path))
            }
            #expect(try nsbTree(payload) == original)
            #expect(try nsbTree(stage) == owner)
        }
    }

    @Test(arguments: [false, true], ["ordinary", "current", "old"])
    func interruptedRawImportPrivateCopiesWholeRejectsUnknownRaw(extra: Bool, kind: String) throws {
        let f = try LifetimeFixture(current: 0)
        let (stage, receipt, _) = try f.interruptRawImport(after: 1)
        let id = receipt.recordingIDs[1], target = receipt.practiceID
        let prefix = kind == "old" ? ".incoming-" : ".incoming-" + id.uuidString + "-"
        let root = try kind == "ordinary" ? f.paths.rawRoot : o8Directory(f.paths.rawRoot, prefix + UUID().uuidString)
        let payload = root.appendingPathComponent(id.uuidString)
        let donor = f.root.root.appendingPathComponent("donor/Recordings/raw/" + id.uuidString)
        try FileManager.default.copyItem(at: donor, to: payload)
        if extra {
            try Data("unknown".utf8).write(to: payload.appendingPathComponent("preserve.bin"))
            let original = try nsbTree(payload), owner = try nsbTree(stage)
            #expect(throws: (any Error).self) { try f.remove(target) }
            #expect(try OwnerPracticeDeletion.status(base: f.base, practiceID: target) == nil)
            #expect(try nsbTree(payload) == original)
            #expect(try nsbTree(stage) == owner)
        } else {
            try f.remove(target)
            #expect(try OwnerPracticeDeletion.status(base: f.base, practiceID: target)?.localComplete == true)
            #expect(!FileManager.default.fileExists(atPath: payload.path))
        }
    }

    @Test func interruptedRawImportLegacyEmptyParentRetriesAfterRawRemoval() throws {
        let f = try LifetimeFixture(current: 0)
        let (stage, receipt, _) = try f.interruptRawImport(after: 1)
        let id = receipt.recordingIDs[1], target = receipt.practiceID
        let live = f.paths.rawRoot.appendingPathComponent(id.uuidString)
        let donor = f.root.root.appendingPathComponent("donor/Recordings/raw/" + id.uuidString)
        try FileManager.default.copyItem(at: donor, to: live)
        let empty = try o8Directory(f.paths.rawRoot, ".incoming-" + id.uuidString + "-" + UUID().uuidString)
        let original = try nsbTree(stage)
        #expect(throws: G1Stop.boundary) {
            try f.deletePractice(target, legacy: true) { if $0 == .rawRemoved { throw G1Stop.boundary } }
        }
        let first = try #require(try OwnerPracticeDeletion.status(base: f.base, practiceID: target))
        try #require(!first.localComplete)
        #expect(!FileManager.default.fileExists(atPath: live.path))
        #expect(!FileManager.default.fileExists(atPath: empty.path))
        #expect(try nsbTree(stage) == original)
        try f.reopen()
        try f.deletePractice(target, legacy: true)
        let finished = try #require(try OwnerPracticeDeletion.status(base: f.base, practiceID: target))
        #expect(finished.localComplete && finished.command == first.command)
        #expect(!FileManager.default.fileExists(atPath: empty.path))
        #expect(!FileManager.default.fileExists(atPath: stage.path))
    }

    @Test(arguments: ["missing", "corrupt"])
    func interruptedRawImportRuleNeverAppliesToPublishedReceipt(kind: String) throws {
        let f = try LifetimeFixture(current: 0)
        let (url, receipt) = try O8Fixture(o8Directory(f.root.root, "donor")).write()
        _ = try o8Publish(url, to: f.base)
        let store = try OwnerPracticeReceiptStore(base: f.base)
        let final = try store.open(practiceID: receipt.practiceID, revision: receipt.revision).directoryURL
        let file = final.appendingPathComponent("receipt.json")
        if kind == "missing" { try FileManager.default.removeItem(at: file) }
        else { try Data("damaged".utf8).write(to: file) }
        let before = try nsbTree(final)
        #expect(throws: (any Error).self) { try f.remove(receipt.practiceID) }
        #expect(throws: (any Error).self) { _ = try store.open(practiceID: receipt.practiceID, revision: receipt.revision) }
        #expect(try OwnerPracticeDeletion.status(base: f.base, practiceID: receipt.practiceID) == nil)
        #expect(try nsbTree(final) == before)
    }

    @Test func interruptedRawImportRejectsWrongOwnerAndUnextractedIDCollision() throws {
        let f = try LifetimeFixture(current: 0)
        let (stage, receipt, _) = try f.interruptRawImport(after: 1)
        let before = try nsbTree(stage)
        let foreign = try OwnerPracticeIdentity.enrolled(ownerID: UUID(), phoneInstallationEpoch: o6Phone,
            watchInstallationEpoch: o6Watch, attestsWatchAccountOwner: true, acceptsMotionStudy: true,
            includesHeartRate: true, decisionID: UUID(), confirmedAtUnixSeconds: o6Wall, policyDigest: OwnerPracticePolicy.digest)
        #expect(throws: (any Error).self) {
            _ = try OwnerPracticeDeletion.makeWholePracticeCommand(base: f.base, authority: foreign,
                practiceID: receipt.practiceID, requester: .phone)
        }
        let other = UUID()
        let store = try VideoMotionStore(base: f.base)
        _ = try store.create(f.binding(other, recordingID: receipt.recordingIDs[1]), authority: f.owner)
        store.close()
        for id in [other, receipt.practiceID] {
            #expect(throws: (any Error).self) { try f.remove(id) }
            #expect(throws: (any Error).self) {
                _ = try OwnerPracticeDeletion.makeCommand(base: f.base, authority: f.owner, practiceID: id, requester: .phone)
            }
            #expect(try OwnerPracticeDeletion.status(base: f.base, practiceID: id) == nil)
        }
        #expect(try nsbTree(stage) == before)
    }

    @Test(arguments: [0, 8, 4096, -1])
    func exactPendingCopyCanResumeAtLastSlot(prefix: Int) async throws {
        let f = try LifetimeFixture(current: 510)
        let (url, receipt) = try O8Fixture(o8Directory(f.root.root, "donor")).write()
        let bytes = try Data(contentsOf: url)
        let stage = f.paths.inboxRoot.appendingPathComponent(".copy-" + receipt.bundleSHA256 + ".practice-staging")
        let partial = prefix < 0 ? Data("PSLOWN01corrupt".utf8) : Data(bytes.prefix(prefix))
        try partial.write(to: stage)
        try f.reopen()
        #expect(throws: VideoMotionError.capacity) { try f.record(UUID()) }
        f.connection.onOwnerPracticePublication = { publication in
            try publication.renameForPublication()
            return try publication.confirmPublication()
        }
        let result = await withCheckedContinuation { continuation in
            f.connection.receivePracticeFile(from: url, metadata: ["kind": "PSLOwnerPractice1",
                "practiceID": receipt.practiceID.uuidString, "revision": String(receipt.revision),
                "sha256": receipt.bundleSHA256]) { continuation.resume(returning: $0) }
        }
        if prefix < 0 {
            if case .success = result { Issue.record("Unmatched partial acknowledged") }
            #expect(try Data(contentsOf: stage) == partial)
        } else {
            let received = try result.get()
            #expect(received == receipt)
            #expect(!FileManager.default.fileExists(atPath: stage.path))
            let saved = try OwnerPracticeReceiptStore(base: f.base).open(practiceID: receipt.practiceID, revision: receipt.revision)
            #expect(try Data(contentsOf: saved.directoryURL.appendingPathComponent("bundle.pslpractice")) == bytes)
            try f.remove(receipt.practiceID)
        }
        #expect(try Data(contentsOf: url) == bytes)
    }

    @Test func rejectedTelemetryImportAndCopyDoNotLeaveAReservation() throws {
        let f = try LifetimeFixture(current: 511), source = try O8Fixture(o8Directory(f.root.root, "source"))
        let (url, _) = try source.write()
        let before = try nsbTree(f.base)
        #expect(throws: OwnerTelemetryError.capacity) { _ = try OwnerTelemetryStore.create(base: f.base, telemetry: o6Telemetry()) }
        #expect(throws: OwnerPracticeBundleError.capacity) {
            _ = try OwnerPracticeBundle.prepareImport(from: url, destinationBase: f.base)
        }
        let after = try nsbTree(f.base)
        #expect(before == after)
    }

    @Test(arguments: ["stage", "transport", "telemetry"])
    func unknownInterruptedArtifactsArePreservedAndCharged(kind: String) throws {
        let f = try LifetimeFixture(current: 508)
        let original: URL
        switch kind {
        case "stage":
            let receipts = try OwnerPracticeReceiptStore(base: f.base)
            let stage = try o8Directory(receipts.directoryURL, ".stage-" + UUID().uuidString)
            original = stage.appendingPathComponent("unknown.bin")
        case "transport":
            original = f.paths.inboxRoot.appendingPathComponent(UUID().uuidString + ".pslpractice")
        default:
            let telemetry = try OwnerTelemetryStore.create(base: f.base, telemetry: o6Telemetry())
            telemetry.close()
            original = f.base.appendingPathComponent(OwnerTelemetryStore.directoryName)
                .appendingPathComponent(".pending-" + UUID().uuidString)
        }
        let marker = Data("PSLOWN01truncated".utf8)
        try marker.write(to: original)
        try f.reopen()
        try f.record(o6Practice)
        try f.record(UUID())
        #expect(throws: VideoMotionError.capacity) { try f.record(UUID()) }
        let after = try Data(contentsOf: original)
        #expect(after == marker)
    }

    @Test func oneArchiveOnlyPracticeUsesTheLastSlotBeforeReceiptAndCanBeDeleted() throws {
        let f = try LifetimeFixture(current: 510)
        let source = try O8Fixture(o8Directory(f.root.root, "source"))
        let (url, receipt) = try source.write()
        let destination = f.paths.inboxRoot.appendingPathComponent(UUID().uuidString + ".pslpractice")
        try FileManager.default.copyItem(at: url, to: destination)
        try f.reopen()
        #expect(throws: VideoMotionError.capacity) { try f.record(UUID()) }
        try f.remove(receipt.practiceID)
        #expect(!FileManager.default.fileExists(atPath: destination.path))
        let status = try OwnerPracticeDeletion.status(base: f.base, practiceID: receipt.practiceID)
        #expect(status?.localComplete == true)
    }

    @Test func contextAndTelemetryOfSamePracticeReserveOneSlot() throws {
        let f = try LifetimeFixture(current: 510)
        let context = try o6Context()
        let value = try OwnerRecordingContext.bind(rawMetadataBytes: RecordingChunkCodec.encodeMetadata(context.metadata),
            authority: f.owner, practiceID: o6Practice, acceptedSetup: context.acceptedSetup, generations: context.generations)
        let base = try o8Directory(f.root.root, "contexts")
        let store = try OwnerPracticeStore(base: base, localInstallationEpoch: o6Watch, device: .watch, intent: .createNew)
        try store.enroll(f.owner)
        let ledger = f.base.appendingPathComponent("OwnerPracticeDeletionOperations-v2")
        let target = base.appendingPathComponent("OwnerPracticeDeletionOperations-v2")
        try FileManager.default.copyItem(at: ledger, to: target)
        let parent = try OwnerBundleAnchor(base), child = try OwnerBundleAnchor(target)
        struct Root: Codable { let schemaVersion: Int, base: OwnerBundleNode, directory: OwnerBundleNode }
        let identity = try Root(schemaVersion: 2, base: OwnerBundleNode(fd: parent.fd, directory: true),
                                directory: OwnerBundleNode(fd: child.fd, directory: true))
        try OwnerCanonical.encode(identity, domain: "PSLOwnerDeletionLedger2", limit: 4096)
            .write(to: target.appendingPathComponent("identity.json"))
        _ = try store.publish(value, expectedRevision: f.owner.revision)
        let telemetry = try OwnerTelemetryStore.create(base: base, telemetry: o6Telemetry())
        telemetry.close()
        let other = try o6Context(21, practiceID: UUID())
        let late = try OwnerRecordingContext.bind(rawMetadataBytes: RecordingChunkCodec.encodeMetadata(other.metadata),
            authority: f.owner, practiceID: other.practiceID, acceptedSetup: other.acceptedSetup, generations: other.generations)
        #expect(throws: OwnerPracticeStorageError.capacity) { _ = try store.publish(late, expectedRevision: f.owner.revision) }
        let stored = try store.inspectContext(recordingID: other.recordingID)
        #expect(stored == .missing)
    }

    @Test func twoIndependentProducersCannotBothTakeTheLastSlot() throws {
        let f = try LifetimeFixture(current: 510)
        let base = f.base, binding = try f.binding(UUID()), owner = f.owner
        let result = AdmissionRace()
        let start = DispatchSemaphore(value: 0), group = DispatchGroup()
        for video in [true, false] {
            group.enter()
            DispatchQueue.global().async {
                defer { group.leave() }
                start.wait()
                do {
                    if video {
                        let store = try VideoMotionStore(base: base)
                        defer { store.close() }
                        _ = try store.create(binding, authority: owner)
                    } else {
                        let telemetry = try OwnerTelemetryStore.create(base: base, telemetry: o6Telemetry())
                        telemetry.close()
                    }
                    result.record(accepted: true)
                } catch OwnerTelemetryError.unavailable, OwnerTelemetryError.capacity, VideoMotionError.capacity {
                    result.record(accepted: false)
                } catch { Issue.record("Unexpected race error: \(error)") }
            }
        }
        start.signal(); start.signal()
        group.wait()
        let outcome = result.outcome
        #expect(outcome.0 == 1 && outcome.1 == 1)
        try f.reopen()
        #expect(throws: VideoMotionError.capacity) { try f.record(UUID()) }
    }

    @Test func incomingTransferCannotRetainPrivateCopyAtCapacity() async throws {
        let f = try LifetimeFixture(current: 511)
        let source = try O8Fixture(o8Directory(f.root.root, "donor"))
        let (url, receipt) = try source.write()
        let original = try Data(contentsOf: url)
        f.connection.onOwnerPracticePublication = { _ in
            Issue.record("A denied transfer must not reach publication")
            throw OwnerPracticeBundleError.capacity
        }
        let result = await withCheckedContinuation { continuation in
            f.connection.receivePracticeFile(from: url, metadata: ["kind": "PSLOwnerPractice1",
                "practiceID": receipt.practiceID.uuidString, "revision": String(receipt.revision),
                "sha256": receipt.bundleSHA256]) { continuation.resume(returning: $0) }
        }
        if case .success = result { Issue.record("Denied transfer was acknowledged") }
        let inbox = try nsbNames(f.paths.inboxRoot), outbox = try nsbNames(f.paths.outboxRoot)
        let after = try Data(contentsOf: url)
        #expect(inbox.isEmpty && outbox.isEmpty && after == original)
        #expect(!FileManager.default.fileExists(atPath: f.base.appendingPathComponent(OwnerPracticeReceiptStore.directoryName).path))
    }

    @Test func busyAdmissionAndDamagedHistoryPreserveOriginals() throws {
        let f = try LifetimeFixture(current: 1)
        let id = UUID()
        let lock = try NSBDirectoryLock(f.base)
        defer { lock.release() }
        #expect(throws: OwnerTelemetryError.unavailable) {
            try f.phone?.beginPhonePractice(practiceID: id, preparationID: UUID(), owner: f.owner)
        }
        lock.release()
        let pending = f.base.appendingPathComponent("OwnerPracticeDeletionOperations-v2/.pending-" + UUID().uuidString)
        try Data("interrupted".utf8).write(to: pending)
        try f.reopen()
        let before = try nsbTree(f.base)
        #expect(throws: (any Error).self) { _ = try OwnerTelemetryStore.create(base: f.base, telemetry: o6Telemetry()) }
        let after = try nsbTree(f.base)
        #expect(before == after)
    }
}

private final class AdmissionRace: @unchecked Sendable {
    private let lock = NSLock()
    private var wins = 0, rejections = 0
    var outcome: (Int, Int) { lock.withLock { (wins, rejections) } }
    func record(accepted: Bool) { lock.withLock { if accepted { wins += 1 } else { rejections += 1 } } }
}
