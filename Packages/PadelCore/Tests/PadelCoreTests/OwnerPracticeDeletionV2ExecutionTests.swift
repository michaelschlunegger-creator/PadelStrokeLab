import Darwin
import Foundation
import Testing
@testable import PadelCore

// C1 tests first. Core ownership/fencing evidence only; native drains are a
// separate app gate. Existing G1/O8 fixtures retain the real stores and bytes.
private enum C1Stop: Error { case boundary }
private final class C1Result<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Result<Value, any Error>?
    let ready = DispatchSemaphore(value: 0)
    func put(_ result: Result<Value, any Error>) { lock.withLock { stored = result }; ready.signal() }
    var value: Result<Value, any Error>? { lock.withLock { stored } }
}
private final class C1FixtureBox: @unchecked Sendable {
    let value: VideoMotionG1Fixture
    init() throws { value = try VideoMotionG1Fixture() }
}
private func c1Connection(_ paths: RecordingPaths) -> RecordingConnectivity {
    RecordingConnectivity(paths: paths, backgroundStateProvider: nil, backgroundTimeout: 5)
}
private func c1Command(_ f: VideoMotionG1Fixture, device: OwnerPracticeDevice = .phone) throws -> OwnerPracticeDeletionCommand {
    try OwnerPracticeDeletion.makeWholePracticeCommand(base: device == .phone ? f.phoneBase : f.watchBase,
        authority: f.authority, practiceID: f.binding.practiceID, requester: device)
}
private func c1Delete(_ f: VideoMotionG1Fixture, _ command: OwnerPracticeDeletionCommand,
    connection: RecordingConnectivity, device: OwnerPracticeDevice = .phone,
    fault: ((OwnerPracticeDeletionStage) throws -> Void)? = nil) throws -> OwnerPracticeDeletionAcknowledgment {
    try OwnerPracticeDeletion.performWholePractice(command: command,
        base: device == .phone ? f.phoneBase : f.watchBase, device: device,
        channel: device == .phone ? f.phone : f.watch, connectivity: connection, fault: fault)
}
private func c1Tombstone(_ paths: RecordingPaths, _ id: UUID) -> URL {
    paths.notesRoot.appendingPathComponent(".transactions").appendingPathComponent(id.uuidString + ".deleted.json")
}
private func c1Intent(_ base: URL, _ id: UUID = o6Practice) -> URL {
    base.appendingPathComponent("OwnerPracticeDeletionOperations-v2")
        .appendingPathComponent(id.uuidString.lowercased() + ".json")
}
private func c1Payload(_ f: VideoMotionG1Fixture, _ paths: RecordingPaths) throws -> [String: Data] {
    var value: [String: Data] = [:]
    for (area, root) in [("raw", paths.rawRoot), ("notes", paths.notesRoot), ("inbox", paths.inboxRoot), ("outbox", paths.outboxRoot)] {
        for (name, bytes) in try f.files(root) {
            let prefix = area == "notes" ? ".transactions/" : ".capture-"
            if (area == "notes" || area == "raw"), name.hasPrefix(prefix), name.hasSuffix(".lock"),
               let id = UUID(uuidString: String(name.dropFirst(prefix.count).dropLast(5))),
               name == prefix + id.uuidString + ".lock" { continue }
            value[area + "/" + name] = bytes
        }
    }
    return value
}
private func c1RawBundle(_ f: VideoMotionG1Fixture) throws -> URL {
    let notes = try SessionAnnotationsStore(root: f.watchPaths.notesRoot)
    let observed = try notes.loadTimeline(recordingID: f.binding.recordingID)
    let timeline = try #require(observed)
    let url = f.temporary.root.appendingPathComponent("standalone.pslrecording")
    _ = try RecordingArchive.write(recordingID: f.binding.recordingID, rawRoot: f.watchPaths.rawRoot,
        timeline: timeline, destination: url)
    return url
}
private func c1PublishContext(_ f: VideoMotionG1Fixture, _ context: OwnerRecordingContext) throws {
    let binding = try OwnerRecordingContext.bind(rawMetadataBytes: RecordingChunkCodec.encodeMetadata(context.metadata),
        authority: f.authority, practiceID: context.practiceID, acceptedSetup: context.acceptedSetup,
        generations: context.generations)
    _ = try f.watch.publish(binding, expectedRevision: f.authority.revision)
}
private func c1RewriteIntent(_ url: URL, mutate: (inout [String: Any]) throws -> Void) throws {
    var envelope = try o6JSON(Data(contentsOf: url))
    var body = try #require(envelope["body"] as? [String: Any])
    try mutate(&body); envelope["body"] = body
    envelope["sha256"] = try o6SHA(Data("PSLOwnerDeletionIntent2\n".utf8) + o6CanonicalJSON(body))
    try o6CanonicalJSON(envelope).write(to: url)
}

@Suite(.serialized) struct OwnerPracticeDeletionV2ExecutionTests {
    @Test(arguments: ["tinyOther", "tinyMagic", "ambiguous", "managedName", "staging", "hash", "inbox"])
    func unknownOutboxSiblingCannotBecomePracticeDataOrHideBrokenArchives(kind: String) throws {
        let f = try VideoMotionG1Fixture()
        let paths = f.phonePaths
        let stem = kind == "hash" ? String(repeating: "f", count: 64) : UUID().uuidString
        let name = (kind == "managedName" ? "export-" : "") + stem +
            (kind == "staging" ? ".practice-staging" : ".pslpractice")
        let url = (kind == "inbox" ? paths.inboxRoot : paths.outboxRoot).appendingPathComponent(name)
        let bytes = Data((kind == "tinyMagic" ? "PSLOWN01broken" : kind == "ambiguous"
            ? String(repeating: "a", count: 44) : "unrelated unknown payload").utf8)
        try bytes.write(to: url)
        if kind == "tinyOther" {
            let command = try c1Command(f)
            _ = try c1Delete(f, command, connection: c1Connection(paths))
            #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: command.practiceID)?.localComplete == true)
        } else {
            #expect(throws: (any Error).self) { try c1Command(f) }
        }
        #expect(try Data(contentsOf: url) == bytes)
    }

    @Test(arguments: [21, 256])
    func allPhoneArmsCanBeDeletedWithoutV1WireLimit(count: Int) throws {
        let f = try VideoMotionG1Fixture(), connection = c1Connection(f.phonePaths)
        var ids: Set<UUID> = [f.binding.recordingID]
        let store = try VideoMotionStore(base: f.phoneBase)
        do {
            for ordinal in 1..<count {
                let binding = try VideoMotionBinding(sessionID: o6ID(930_000 + ordinal),
                    recordingID: o6ID(940_000 + ordinal), preparation: f.binding.preparation,
                    createdAtUnixSeconds: o6Wall + Double(ordinal + 10), appBuild: "C1")
                _ = try store.create(binding, authority: f.authority); ids.insert(binding.recordingID)
            }
            store.close()
        } catch { store.close(); throw error }
        let command = try c1Command(f), ack = try c1Delete(f, command, connection: connection)
        #expect(command.schemaVersion == 2 && Set(command.recordingIDs) == ids)
        #expect(ack.effectiveRecordingIDs == command.recordingIDs && ack.additionalRecordingIDs.isEmpty)
        for id in ids { #expect(FileManager.default.fileExists(atPath: c1Tombstone(f.phonePaths, id).path)) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: f.phonePaths.rawRoot.path).isEmpty)
        #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: o6Practice)?.localComplete == true)
    }

    @Test(arguments: [13, 20])
    func everyTwentySetReceiptRevisionParticipatesWithoutWireReceiptReferences(revisions: Int) throws {
        let temporary = try RecordingDirectoryFixture(), authority = try o6Authority()
        let base = try o8Directory(temporary.root, "receipt-only-phone"), paths = try RecordingPaths(base: base)
        let phone = try PracticeSetupChannel(base: base, localInstallationEpoch: o6Phone, device: .phone, intent: .createNew)
        let watch = try PracticeSetupChannel(base: o8Directory(temporary.root, "sequencer"),
            localInstallationEpoch: o6Watch, device: .watch, intent: .createNew)
        try phone.request(.enrollment(authority))
        let enrollment = try watch.sequence(phone.dispatchPending())
        try watch.acknowledge(phone.mirror(enrollment))
        let source = try O8Fixture(o8Directory(temporary.root, "many-revisions"), count: 20)
        for revision in 1...revisions {
            let (url, _) = try source.write("r\(revision).pslpractice", revision: Int64(revision))
            _ = try o8Publish(url, to: base)
        }
        let command = try OwnerPracticeDeletion.makeWholePracticeCommand(base: base, authority: authority,
            practiceID: o6Practice, requester: .phone)
        #expect(command.recordingIDs == source.contexts.map(\.recordingID).sorted { $0.uuidString < $1.uuidString })
        #expect(throws: (any Error).self) { _ = try command.revisions }
        let ack = try OwnerPracticeDeletion.performWholePractice(command: command, base: base,
            device: .phone, channel: phone, connectivity: c1Connection(paths))
        #expect(ack.effectiveRecordingIDs == command.recordingIDs)
        #expect(try OwnerPracticeTransferInventory.snapshots(base: base).isEmpty)
    }

    @Test func oneHundredNinetyTwoOwnedCopiesDeleteAndOtherCurrentOwnerPracticeSurvives() throws {
        let f = try VideoMotionG1Fixture(), connection = c1Connection(f.phonePaths)
        _ = try f.addRaw()
        let source = f.temporary.root.appendingPathComponent("source.pslpractice")
        for ordinal in 0..<192 {
            try FileManager.default.copyItem(at: source, to: f.phonePaths.outboxRoot.appendingPathComponent("copy-\(ordinal).pslpractice"))
        }
        let other = try RecordingPaths(base: o8Directory(f.temporary.root, "unrelated"))
        let context = try o6Context(985_002, authority: f.authority, practiceID: o6ID(985_001))
        let header = try OwnerTelemetryHeader(authority: f.authority, practiceID: context.practiceID,
            clock: o6Telemetry().header.clock, runtimeGeneration: o6Runtime, clockUncertaintySeconds: 0)
        var telemetry = try OwnerPracticeTelemetry(header: header, authority: f.authority,
            initialConsentSegmentID: o6Consent, initialQueryGeneration: o6Query)
        try telemetry.admitSet(context: context, mapping: o6Mapping(context, header: header),
            consentSegmentID: o6Consent, rawStartSeconds: 10, at: o6Instant(0))
        try telemetry.stopSet(recordingID: context.recordingID, rawStopSeconds: 12, at: o6Instant(2))
        try telemetry.finalize(status: .ended, at: o6Instant(5), absenceReasons: [.noAccessibleHeartRateData])
        let raw = try RecordingStore.create(root: other.rawRoot, metadata: context.metadata)
        for stream in RecordingStream.allCases {
            try raw.append(RecordingChunk(recordingID: context.recordingID, clockDomainID: context.metadata.clock.domainID,
                stream: stream, sequence: 0, samples: [.init(timestamp: 10.5, values: Array(repeating: 0, count: stream.componentCount))]))
        }
        try raw.finalize(stopRequestTimestamp: 12, reason: .userStopped)
        let notes = try SessionAnnotationsStore(root: other.notesRoot)
        try notes.saveTimeline(.init(recordingID: context.recordingID, clockDomainID: context.metadata.clock.domainID,
            events: [try .init(kind: .start, timestamp: 10), try .init(kind: .stopped, timestamp: 12)]))
        try notes.saveLabels([], recordingID: context.recordingID)
        let unrelated = f.phonePaths.outboxRoot.appendingPathComponent("other-practice.pslpractice")
        _ = try OwnerPracticeBundle.write(telemetry: telemetry, rawRoot: other.rawRoot, notesRoot: other.notesRoot,
            revision: 1, heartRate: .asRecorded, destination: unrelated)
        let original = try Data(contentsOf: unrelated)
        _ = try c1Delete(f, c1Command(f), connection: connection)
        #expect(try Data(contentsOf: unrelated) == original)
        #expect(try FileManager.default.contentsOfDirectory(atPath: f.phonePaths.outboxRoot.path) == [unrelated.lastPathComponent])
    }

    @Test func receiverDiscoversFailedWatchContextAndPhoneOnlySeedRemainsValid() throws {
        let f = try VideoMotionG1Fixture(), context = try o6Context(985_010, authority: f.authority)
        try c1PublishContext(f, context)
        let phoneOnly = o6ID(985_011)
        let command = try OwnerPracticeDeletionCommand.wholePractice(operationID: o6ID(985_012), authority: f.authority,
            practiceID: o6Practice, recordingIDs: [f.binding.recordingID, phoneOnly], requester: .phone)
        let ack = try c1Delete(f, command, connection: c1Connection(f.watchPaths), device: .watch)
        #expect(ack.additionalRecordingIDs == [context.recordingID])
        #expect(Set(ack.effectiveRecordingIDs) == [f.binding.recordingID, phoneOnly, context.recordingID])
        let observed = try OwnerPracticeDeletion.status(base: f.watchBase, practiceID: o6Practice)
        let status = try #require(observed)
        #expect(status.effectiveRecordingIDs == ack.effectiveRecordingIDs && status.localComplete && !status.peerComplete)
        #expect(FileManager.default.fileExists(atPath: c1Tombstone(f.watchPaths, phoneOnly).path))
        #expect(try f.watch.hasReplayGuard(scope: .practice, id: o6Practice))
    }

    @Test(arguments: [false, true])
    func unscopedOrOtherPracticeRawAtRemoteSeedIsPreservedBeforeIntent(foreignPractice: Bool) throws {
        let f = try VideoMotionG1Fixture()
        let context = try o6Context(985_020, authority: f.authority,
            practiceID: foreignPractice ? o6ID(985_021) : o6Practice)
        if foreignPractice { try c1PublishContext(f, context) }
        let raw = try RecordingStore.create(root: f.watchPaths.rawRoot, metadata: context.metadata)
        try raw.finalize(stopRequestTimestamp: 12, reason: .userStopped)
        let before = try c1Payload(f, f.watchPaths)
        let command = try OwnerPracticeDeletionCommand.wholePractice(operationID: UUID(), authority: f.authority,
            practiceID: o6Practice, recordingIDs: [context.recordingID], requester: .phone)
        #expect(throws: (any Error).self) { _ = try c1Delete(f, command, connection: c1Connection(f.watchPaths), device: .watch) }
        #expect(try c1Payload(f, f.watchPaths) == before)
        #expect(try OwnerPracticeDeletion.status(base: f.watchBase, practiceID: o6Practice) == nil)
        #expect(!FileManager.default.fileExists(atPath: c1Tombstone(f.watchPaths, context.recordingID).path))
    }

    @Test(arguments: [false, true])
    func archiveOnlyMetadataProofAcceptsExactLiveRawAndRejectsConflictingBytes(conflict: Bool) throws {
        let f = try VideoMotionG1Fixture(); _ = try f.addRaw()
        let archive = f.phonePaths.outboxRoot.appendingPathComponent("only-ownership.pslpractice")
        try FileManager.default.copyItem(at: f.temporary.root.appendingPathComponent("source.pslpractice"), to: archive)
        try FileManager.default.removeItem(at: f.phoneBase.appendingPathComponent(OwnerPracticeReceiptStore.directoryName))
        let destination = f.phonePaths.rawRoot.appendingPathComponent(f.binding.recordingID.uuidString)
        try FileManager.default.copyItem(at: f.watchPaths.rawRoot.appendingPathComponent(f.binding.recordingID.uuidString), to: destination)
        if conflict {
            let alternate = try o6Context(10, authority: f.authority, rawAnchor: 777)
            try RecordingChunkCodec.encodeMetadata(alternate.metadata).write(to: destination.appendingPathComponent("metadata.json"))
        }
        let before = try c1Payload(f, f.phonePaths), connection = c1Connection(f.phonePaths)
        if conflict {
            #expect(throws: (any Error).self) { _ = try c1Delete(f, c1Command(f), connection: connection) }
            #expect(try c1Payload(f, f.phonePaths) == before)
            #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: o6Practice) == nil)
        } else {
            _ = try c1Delete(f, c1Command(f), connection: connection)
            #expect(!FileManager.default.fileExists(atPath: archive.path) && !FileManager.default.fileExists(atPath: destination.path))
        }
    }

    @Test func semanticArchiveFactsExposeOnlyExactCheckedMetadataDigests() throws {
        let temporary = try RecordingDirectoryFixture(), source = try O8Fixture(o8Directory(temporary.root, "source"))
        let (url, receipt) = try source.write()
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw AnnotationFiles.error("open C1 archive") }; defer { Darwin.close(fd) }
        let value = try OwnerPracticeBundle.inspectOwnedArchiveFacts(fd, size: Data(contentsOf: url).count,
            authority: o6Authority(), practiceID: o6Practice)
        #expect(value.parsed.receipt == receipt)
        #expect(value.rawMetadataSHA256 == Dictionary(uniqueKeysWithValues: source.contexts.map { ($0.recordingID, $0.rawMetadataDigest) }))
        let old = try OwnerPracticeBundle.inspectOwnedArchive(fd, size: Data(contentsOf: url).count,
            authority: o6Authority(), practiceID: o6Practice)
        #expect(old.receipt == value.parsed.receipt && old.bytes == value.parsed.bytes)
    }

    @Test func shallowHashValidArchiveWithMissingOwnerLabelsCannotBeErased() throws {
        let f = try VideoMotionG1Fixture(); _ = try f.addRaw()
        let changed = try o8Rewrite(Data(contentsOf: f.temporary.root.appendingPathComponent("source.pslpractice"))) { body, parts in
            try o8ChangeComponent(&body, &parts, schema: "PSLBND01", transform: o8RawWithoutLabels)
        }
        let archive = f.phonePaths.outboxRoot.appendingPathComponent("ambiguous.pslpractice")
        try changed.write(to: archive)
        let fd = Darwin.open(archive.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw AnnotationFiles.error("open C1 shallow fixture") }; defer { Darwin.close(fd) }
        _ = try OwnerPracticeBundle.parse(fd, size: changed.count)
        let before = try c1Payload(f, f.phonePaths)
        #expect(throws: (any Error).self) { _ = try c1Delete(f, c1Command(f), connection: c1Connection(f.phonePaths)) }
        #expect(try c1Payload(f, f.phonePaths) == before)
        #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: o6Practice) == nil)
    }

    @Test func originalStageParentMustMatchEvenWhenOriginalChildWasMovedIntoReplacement() throws {
        let f = try VideoMotionG1Fixture(); _ = try f.addRaw()
        let id = f.binding.recordingID, connection = c1Connection(f.phonePaths)
        let stage = f.phonePaths.rawRoot.appendingPathComponent(".incoming-" + id.uuidString + "-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
        try FileManager.default.copyItem(at: f.watchPaths.rawRoot.appendingPathComponent(id.uuidString),
            to: stage.appendingPathComponent(id.uuidString))
        let saved = f.temporary.root.appendingPathComponent("original-stage")
        let before = try f.files(stage), command = try c1Command(f)
        #expect(throws: (any Error).self) {
            _ = try c1Delete(f, command, connection: connection) { reached in
                if reached == .intentPersisted {
                    try FileManager.default.moveItem(at: stage, to: saved)
                    try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
                    try FileManager.default.moveItem(at: saved.appendingPathComponent(id.uuidString), to: stage.appendingPathComponent(id.uuidString))
                }
            }
        }
        #expect(try f.files(stage) == before)
        #expect(!FileManager.default.fileExists(atPath: c1Tombstone(f.phonePaths, id).path))
        #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: o6Practice)?.localComplete == false)
        try FileManager.default.moveItem(at: stage.appendingPathComponent(id.uuidString), to: saved.appendingPathComponent(id.uuidString))
        try FileManager.default.removeItem(at: stage); try FileManager.default.moveItem(at: saved, to: stage)
        _ = try c1Delete(f, command, connection: connection)
        #expect(!FileManager.default.fileExists(atPath: stage.path))
    }

    @Test(arguments: [OwnerPracticeDeletionStage.beforeIntent, .intentPersisted, .telemetryPrepared,
        .videoRetired, .rawRemoved, .contextsRemoved, .videoRemoved, .beforeCompletion])
    func exactOperationResumesAcrossAllDurableBoundariesWithIntentProof(stage: OwnerPracticeDeletionStage) throws {
        let f = try VideoMotionG1Fixture(); try f.addRaw(publishToPhone: false)
        let command = try c1Command(f, device: .watch), connection = c1Connection(f.watchPaths)
        #expect(throws: C1Stop.boundary) {
            _ = try c1Delete(f, command, connection: connection, device: .watch) { if $0 == stage { throw C1Stop.boundary } }
        }
        #expect(!FileManager.default.fileExists(atPath: f.watchBase.appendingPathComponent(".OwnerPracticeDeletion-v1").path))
        #expect(!FileManager.default.fileExists(atPath: f.watchBase.appendingPathComponent(OwnerPracticeDeletionProof.directoryName).path))
        let observed = try OwnerPracticeDeletion.status(base: f.watchBase, practiceID: o6Practice)
        if stage == .beforeIntent { #expect(observed == nil) }
        else {
            let status = try #require(observed)
            #expect(status.command == command && !status.localComplete && !status.peerComplete)
            #expect(try c1Command(f, device: .watch) == command)
        }
        let retry = stage == .beforeIntent ? try c1Command(f, device: .watch) : command
        _ = try c1Delete(f, retry, connection: c1Connection(f.watchPaths), device: .watch)
        #expect(try OwnerPracticeDeletion.status(base: f.watchBase, practiceID: o6Practice)?.localComplete == true)
        #expect(!FileManager.default.fileExists(atPath: f.watchPaths.rawRoot.appendingPathComponent(f.binding.recordingID.uuidString).path))
        #expect(try OwnerPracticeDeletionProof.isCompleted(base: f.watchBase, practiceID: o6Practice))
        #expect(!FileManager.default.fileExists(atPath: f.watchBase.appendingPathComponent(OwnerPracticeDeletionProof.directoryName).path))
    }

    @Test func intentBeforeProofCrashNeverReconstructsAuthorityFromReplacementTelemetry() throws {
        let f = try VideoMotionG1Fixture(); try f.addRaw(publishToPhone: false)
        let command = try c1Command(f, device: .watch), connection = c1Connection(f.watchPaths)
        #expect(throws: C1Stop.boundary) {
            _ = try c1Delete(f, command, connection: connection, device: .watch) { if $0 == .intentPersisted { throw C1Stop.boundary } }
        }
        let envelope = try o6JSON(Data(contentsOf: c1Intent(f.watchBase)))
        let body = try #require(envelope["body"] as? [String: Any])
        #expect(body["telemetryProofBytes"] as? String != nil)
        #expect(try !OwnerPracticeDeletionProof.isCompleted(base: f.watchBase, practiceID: o6Practice))
        let original = f.watchBase.appendingPathComponent(OwnerTelemetryStore.directoryName)
            .appendingPathComponent(o6Practice.uuidString.lowercased())
        let replacement = f.temporary.root.appendingPathComponent("replacement-telemetry")
        let saved = f.temporary.root.appendingPathComponent("original-telemetry")
        try FileManager.default.copyItem(at: original, to: replacement)
        try FileManager.default.moveItem(at: original, to: saved)
        try FileManager.default.moveItem(at: replacement, to: original)
        let before = try f.files(original)
        #expect(throws: (any Error).self) { _ = try c1Delete(f, command, connection: c1Connection(f.watchPaths), device: .watch) }
        #expect(try f.files(original) == before)
        #expect(!FileManager.default.fileExists(atPath: c1Tombstone(f.watchPaths, f.binding.recordingID).path))
        try FileManager.default.removeItem(at: original); try FileManager.default.moveItem(at: saved, to: original)
        _ = try c1Delete(f, command, connection: c1Connection(f.watchPaths), device: .watch)
        #expect(try OwnerPracticeDeletionProof.isCompleted(base: f.watchBase, practiceID: o6Practice))
    }

    @Test(arguments: ["unknown", "schema", "duplicateID", "missingSeed", "traversal"])
    func corruptDurableIntentNeverShrinksOrRebuildsItsPlan(mutation: String) throws {
        let f = try VideoMotionG1Fixture(), command = try c1Command(f), connection = c1Connection(f.phonePaths)
        #expect(throws: C1Stop.boundary) { _ = try c1Delete(f, command, connection: connection) { if $0 == .intentPersisted { throw C1Stop.boundary } } }
        let before = try f.files(f.session())
        try c1RewriteIntent(c1Intent(f.phoneBase)) { body in
            switch mutation {
            case "unknown": body["unrecognized"] = true
            case "schema": body["schemaVersion"] = 3
            case "duplicateID": body["effectiveRecordingIDs"] = [f.binding.recordingID.uuidString, f.binding.recordingID.uuidString]
            case "missingSeed": body["effectiveRecordingIDs"] = []
            default:
                var targets = try #require(body["targets"] as? [[String: Any]])
                targets[0]["path"] = ["..", "escaped"]; body["targets"] = targets
            }
        }
        #expect(throws: (any Error).self) { _ = try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: o6Practice) }
        #expect(throws: (any Error).self) { _ = try c1Delete(f, command, connection: c1Connection(f.phonePaths)) }
        #expect(try f.files(f.session()) == before)
    }

    @Test(arguments: [false, true])
    func maximumRemoteSeedSetUsesBoundedLeasesAndDoesNotInventCaptureMarkers(lastActive: Bool) throws {
        let f = try VideoMotionG1Fixture(), connection = c1Connection(f.phonePaths)
        let ids = [f.binding.recordingID] + (0..<767).map { o6ID(986_000 + $0) }
        let command = try OwnerPracticeDeletionCommand.wholePractice(operationID: UUID(), authority: f.authority,
            practiceID: o6Practice, recordingIDs: ids, requester: .watch)
        let last = command.recordingIDs.last!
        var active: RecordingCaptureLease? = lastActive ? try RecordingCaptureLease(recordingID: last, rawRoot: f.phonePaths.rawRoot) : nil
        defer { withExtendedLifetime(active) {} }
        let baseline = (0..<4096).filter { fcntl(Int32($0), F_GETFD) >= 0 }.count
        let before = try f.files(f.session())
        if lastActive {
            #expect(throws: (any Error).self) { _ = try c1Delete(f, command, connection: connection) }
            #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: o6Practice) == nil)
            #expect(try f.files(f.session()) == before)
            #expect(!ids.contains { FileManager.default.fileExists(atPath: c1Tombstone(f.phonePaths, $0).path) })
            active = nil
        }
        var checkpoints = 0
        _ = try c1Delete(f, command, connection: connection) { reached in
            if reached == .intentPersisted || reached == .rawRemoved {
                checkpoints += 1
                let openCount = (0..<4096).filter { fcntl(Int32($0), F_GETFD) >= 0 }.count
                #expect(openCount <= baseline + 40, "C1 must not retain descriptor arrays proportional to768 IDs")
            }
        }
        #expect(checkpoints >= 2)
        let names = try FileManager.default.contentsOfDirectory(atPath: f.phonePaths.rawRoot.path)
        #expect(names.isEmpty || (lastActive && names == [".capture-" + last.uuidString + ".lock"]))
        #expect(ids.allSatisfy { FileManager.default.fileExists(atPath: c1Tombstone(f.phonePaths, $0).path) })
    }

    @Test func wholePracticeCapabilityCannotTransferConnectionsBasesOrEffectiveSets() throws {
        let f = try VideoMotionG1Fixture(), a = c1Connection(f.phonePaths), b = c1Connection(f.phonePaths)
        let command = try c1Command(f), extra = o6ID(987_001)
        let ids = (command.recordingIDs + [extra]).sorted { $0.uuidString < $1.uuidString }
        let fence = try a.beginWholePracticeDeletion(command, effectiveRecordingIDs: ids)
        try fence.requireWholePractice(command, base: f.phoneBase, connectivity: a, effectiveRecordingIDs: ids)
        #expect(throws: (any Error).self) { try fence.requireWholePractice(command, base: f.phoneBase, connectivity: b, effectiveRecordingIDs: ids) }
        #expect(throws: (any Error).self) { try fence.requireWholePractice(command, base: f.watchBase, connectivity: a, effectiveRecordingIDs: ids) }
        #expect(throws: (any Error).self) { try fence.requireWholePractice(command, base: f.phoneBase, connectivity: a, effectiveRecordingIDs: command.recordingIDs) }
        #expect(throws: (any Error).self) { try a.requireRecordingNotDeleted(extra) }
        try b.requireRecordingNotDeleted(extra)
        #expect(!a.practiceDeletionIngress.allows(f.authority, practiceID: o6Practice))
    }

    @Test func reopenedConnectionBlocksDurableLocalOnlyIDBeforeAnyTombstone() throws {
        let f = try VideoMotionG1Fixture(), local = try o6Context(987_010, authority: f.authority)
        try c1PublishContext(f, local)
        let command = try OwnerPracticeDeletionCommand.wholePractice(operationID: UUID(), authority: f.authority,
            practiceID: o6Practice, recordingIDs: [], requester: .phone)
        #expect(throws: C1Stop.boundary) {
            _ = try c1Delete(f, command, connection: c1Connection(f.watchPaths), device: .watch) { if $0 == .intentPersisted { throw C1Stop.boundary } }
        }
        #expect(!FileManager.default.fileExists(atPath: c1Tombstone(f.watchPaths, local.recordingID).path))
        let restarted = c1Connection(f.watchPaths)
        #expect(throws: (any Error).self) { try restarted.requireRecordingNotDeleted(local.recordingID) }
        #expect(throws: OwnerPracticeBundleError.unavailable) { try restarted.requireRecordingNotDeleted(o6ID(987_011)) }
        let pending = try OwnerPracticeDeletion.pending(base: f.watchBase)
        #expect(pending.count == 1 && pending[0].effectiveRecordingIDs.contains(local.recordingID))
        _ = try c1Delete(f, command, connection: restarted, device: .watch)
        let retained = try OwnerPracticeDeletion.status(base: f.watchBase, practiceID: command.practiceID)
        let completed = try #require(retained)
        #expect(completed.localComplete && !completed.peerComplete)
        try restarted.requireRecordingNotDeleted(o6ID(987_011))
        #expect(throws: OwnerPracticeBundleError.unavailable) { try restarted.requireRecordingNotDeleted(local.recordingID) }
        #expect(FileManager.default.fileExists(atPath: c1Tombstone(f.watchPaths, local.recordingID).path))
    }

    @Test func inFlightRealImportAtNotesBoundaryCannotDeadlockDeletion() throws {
        let box = try C1FixtureBox(), f = box.value; _ = try f.addRaw()
        let bundle = try c1RawBundle(f), command = try c1Command(f), connection = c1Connection(f.phonePaths)
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let imported = C1Result<RecordingArchiveReceipt>()
        DispatchQueue.global().async {
            imported.put(Result {
                try RecordingArchive.importBundle(from: bundle, rawRoot: box.value.phonePaths.rawRoot,
                    notesRoot: box.value.phonePaths.notesRoot, beforeAnnotations: {
                        entered.signal(); guard release.wait(timeout: .now() + 5) == .success else { throw C1Stop.boundary }
                    }, beforeReceipt: {})
            })
        }
        try #require(entered.wait(timeout: .now() + 3) == .success)
        let deleted = C1Result<OwnerPracticeDeletionAcknowledgment>()
        DispatchQueue.global().async { deleted.put(Result { try c1Delete(box.value, command, connection: connection) }) }
        try #require(deleted.ready.wait(timeout: .now() + 2) == .success, "Nonblocking deletion must release notes instead of waiting for import's transaction")
        let deleteResult = try #require(deleted.value)
        #expect(throws: (any Error).self) { _ = try deleteResult.get() }
        #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: o6Practice) == nil)
        #expect(!FileManager.default.fileExists(atPath: c1Tombstone(f.phonePaths, f.binding.recordingID).path))
        release.signal(); try #require(imported.ready.wait(timeout: .now() + 3) == .success)
        let importResult = try #require(imported.value); _ = try importResult.get()
        _ = try c1Delete(f, command, connection: connection)
        #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: o6Practice)?.localComplete == true)
    }

    @Test(arguments: [false, true])
    func workDelayedAfterOuterCheckRechecksFenceInsideRealTransaction(importing: Bool) throws {
        let (fixture, sourcePaths, timeline, bundle) = try archiveFixture()
        defer { withExtendedLifetime(fixture) {} }
        _ = try RecordingArchive.write(recordingID: recordingTestID, rawRoot: sourcePaths.rawRoot, timeline: timeline, destination: bundle)
        let target = try RecordingDirectoryFixture(), paths = try RecordingPaths(base: target.root), connection = c1Connection(paths)
        var held: RecordingLocalTransaction? = try RecordingLocalTransaction(recordingID: recordingTestID, notesRoot: paths.notesRoot)
        defer { withExtendedLifetime(held) {} }
        try connection.requireRecordingNotDeleted(recordingTestID) // actual outer admission
        let contended = DispatchSemaphore(value: 0), result = C1Result<Void>()
        DispatchQueue.global().async {
            result.put(Result {
                if importing {
                    _ = try RecordingArchive.importBundle(from: bundle, rawRoot: paths.rawRoot, notesRoot: paths.notesRoot,
                        beforeWrite: { try connection.requireRecordingNotDeleted(recordingTestID) },
                        onContention: { contended.signal() }, beforeReceipt: { try connection.requireRecordingNotDeleted(recordingTestID) })
                } else {
                    _ = try RecordingLocalCopies.copyIncoming(bundle, recordingID: recordingTestID, paths: paths,
                        beforeWrite: { try connection.requireRecordingNotDeleted(recordingTestID) }, onContention: { contended.signal() })
                }
            })
        }
        try #require(contended.wait(timeout: .now() + 3) == .success)
        let command = try OwnerPracticeDeletionCommand.wholePractice(operationID: UUID(), authority: o6Authority(),
            practiceID: o6Practice, recordingIDs: [recordingTestID], requester: .phone)
        _ = try connection.beginWholePracticeDeletion(command, effectiveRecordingIDs: command.recordingIDs)
        held = nil
        try #require(result.ready.wait(timeout: .now() + 3) == .success)
        let completed = try #require(result.value)
        #expect(throws: (any Error).self) { try completed.get() }
        #expect(try FileManager.default.contentsOfDirectory(atPath: paths.rawRoot.path).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: paths.inboxRoot.path).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: paths.notesRoot.appendingPathComponent(recordingTestID.uuidString).path))
    }
}
