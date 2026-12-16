import Foundation
import Testing
@testable import PadelCore

// A genuinely released/reopened primary channel, not a second shadow owner.
private final class C2ColdOwner {
    let temporary: RecordingDirectoryFixture
    let base: URL, paths: RecordingPaths, authority: OwnerPracticeIdentity, binding: VideoMotionBinding
    var channel: PracticeSetupChannel?
    var connection: RecordingConnectivity?
    init() throws {
        temporary = try RecordingDirectoryFixture()
        base = try o8Directory(temporary.root, "phone"); paths = try RecordingPaths(base: base)
        authority = try o6Authority(heartRate: true)
        let primary = try PracticeSetupChannel(base: base, localInstallationEpoch: o6Phone, device: .phone, intent: .createNew)
        let watch = try PracticeSetupChannel(base: o8Directory(temporary.root, "watch"),
            localInstallationEpoch: o6Watch, device: .watch, intent: .createNew)
        try primary.request(.enrollment(authority))
        let enrolled = try watch.sequence(primary.dispatchPending()); try watch.acknowledge(primary.mirror(enrolled))
        let draft = try PracticeSetupDraft(originInstallationEpoch: o6Phone, preparationID: o6ID(991_001), revision: 1,
            preferences: .init(currentRacketArm: .right, usualHand: .right, intendedDrill: .otherUnclassified,
                               captureMode: .videoMotionMixedReferenceV1))
        binding = try VideoMotionBinding(sessionID: o6ID(991_002), recordingID: o6ID(991_003),
            preparation: OwnerPreparation(authority: authority, practiceID: o6Practice, draft: draft),
            createdAtUnixSeconds: o6Wall, appBuild: "C2-cold")
        let store = try VideoMotionStore(base: base); _ = try store.create(binding, authority: authority); store.close()
        channel = primary; connection = makeConnection()
    }
    private func makeConnection() -> RecordingConnectivity {
        RecordingConnectivity(paths: paths, backgroundStateProvider: nil, backgroundTimeout: 5)
    }
    func restart() throws {
        connection = nil; channel = nil
        channel = try PracticeSetupChannel(base: base, localInstallationEpoch: o6Phone, device: .phone, intent: .openExisting)
        connection = makeConnection()
    }
    func prepare() throws -> OwnerPracticeDeletionCommand {
        let command = try OwnerPracticeDeletion.makeWholePracticeCommand(base: base, authority: authority,
            practiceID: o6Practice, requester: .phone)
        let primary = try #require(channel), transport = try #require(connection)
        _ = try OwnerPracticeDeletion.performWholePractice(command: command, base: base, device: .phone,
            channel: primary, connectivity: transport)
        return command
    }
    func acknowledge(_ ack: OwnerPracticeDeletionAcknowledgment, fault: ((OwnerPracticeDeletionStage) throws -> Void)? = nil) throws {
        let primary = try #require(channel), transport = try #require(connection)
        try OwnerPracticeDeletion.acknowledgeWholePractice(ack, base: base, device: .phone,
            channel: primary, connectivity: transport, fault: fault)
    }
    var intent: URL {
        base.appendingPathComponent("OwnerPracticeDeletionOperations-v2").appendingPathComponent(o6Practice.uuidString.lowercased() + ".json")
    }
    func files(_ root: URL) throws -> [String: Data] {
        var values: [String: Data] = [:]
        let items = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]))
        for case let url as URL in items {
            if try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                values[String(url.path.dropFirst(root.path.count))] = try Data(contentsOf: url)
            }
        }
        return values
    }
    func raw(at root: URL, context: OwnerRecordingContext) throws {
        let store = try RecordingStore.create(root: root, metadata: context.metadata)
        for stream in RecordingStream.allCases {
            try store.append(RecordingChunk(recordingID: context.recordingID, clockDomainID: context.metadata.clock.domainID,
                stream: stream, sequence: 0, samples: [10.5, 11.0].map {
                    RecordingSample(timestamp: $0, values: Array(repeating: 0.25, count: stream.componentCount))
                }))
        }
        try store.finalize(stopRequestTimestamp: 12, reason: .userStopped)
    }
    func introduceUnscopedPayload(_ location: String, context: OwnerRecordingContext) throws {
        switch location {
        case "raw": try raw(at: paths.rawRoot, context: context)
        case "currentStage", "legacyStage":
            let suffix = location == "currentStage" ? context.recordingID.uuidString + "-" + UUID().uuidString : UUID().uuidString
            let stage = paths.rawRoot.appendingPathComponent(".incoming-" + suffix)
            try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
            try raw(at: stage, context: context)
        case "inboxDirectory": try raw(at: paths.inboxRoot, context: context)
        case "notes":
            let notes = try SessionAnnotationsStore(root: paths.notesRoot)
            try notes.saveTimeline(CaptureTimeline(recordingID: context.recordingID, clockDomainID: context.metadata.clock.domainID,
                events: [.init(kind: .start, timestamp: 10), .init(kind: .stopped, timestamp: 12)]))
        case "inboxArchive", "outboxArchive":
            let source = try o8Directory(temporary.root, "raw-source"), sourcePaths = try RecordingPaths(base: source)
            try raw(at: sourcePaths.rawRoot, context: context)
            let timeline = try CaptureTimeline(recordingID: context.recordingID, clockDomainID: context.metadata.clock.domainID,
                events: [.init(kind: .start, timestamp: 10), .init(kind: .stopped, timestamp: 12)])
            let destination = (location == "inboxArchive" ? paths.inboxRoot : paths.outboxRoot)
                .appendingPathComponent(UUID().uuidString + ".pslrecording")
            _ = try RecordingArchive.write(recordingID: context.recordingID, rawRoot: sourcePaths.rawRoot,
                timeline: timeline, destination: destination)
        default: throw OwnerTelemetryError.integrity
        }
    }
    func introduceOwnedArchiveAndRaw(_ context: OwnerRecordingContext) throws -> URL {
        try raw(at: paths.rawRoot, context: context)
        let notes = try SessionAnnotationsStore(root: paths.notesRoot)
        try notes.saveTimeline(CaptureTimeline(recordingID: context.recordingID, clockDomainID: context.metadata.clock.domainID,
            events: [.init(kind: .start, timestamp: 10), .init(kind: .stopped, timestamp: 12)]))
        try notes.saveLabels([], recordingID: context.recordingID)
        var telemetry = try o6Telemetry()
        try telemetry.admitSet(context: context, mapping: o6Mapping(context, header: telemetry.header),
            consentSegmentID: o6Consent, rawStartSeconds: 10, at: o6Instant(0))
        try telemetry.stopSet(recordingID: context.recordingID, rawStopSeconds: 12, at: o6Instant(2))
        try telemetry.finalize(status: .ended, at: o6Instant(20), absenceReasons: [])
        let archive = paths.inboxRoot.appendingPathComponent(UUID().uuidString + ".pslpractice")
        // A managed writer cannot create new bytes for a deleted practice.
        #expect(throws: OwnerTelemetryError.integrity) {
            _ = try OwnerPracticeBundle.write(telemetry: telemetry, rawRoot: paths.rawRoot, notesRoot: paths.notesRoot,
                revision: 1, heartRate: .excludedByOwner, destination: archive)
        }
        try #require(!FileManager.default.fileExists(atPath: archive.path))
        // Model an older archive restored into the inbox outside the app.
        let restored = temporary.root.appendingPathComponent("restored.pslpractice")
        _ = try OwnerPracticeBundle.write(telemetry: telemetry, rawRoot: paths.rawRoot, notesRoot: paths.notesRoot,
            revision: 1, heartRate: .excludedByOwner, destination: restored)
        let original = try Data(contentsOf: restored)
        try FileManager.default.copyItem(at: restored, to: archive)
        try #require(try Data(contentsOf: archive) == original)
        return archive
    }
}

@Suite(.serialized) struct OwnerPracticeDeletionV2ColdRestartTests {
    @Test(arguments: [OwnerPracticeDeletionStage.intentPersisted, .rawRemoved])
    func scopedArchiveMetadataAndNewTargetsPersistBeforeExtraRawRemoval(boundary: OwnerPracticeDeletionStage) throws {
        let f = try C2ColdOwner(), command = try f.prepare()
        let originalEnvelope = try o6JSON(Data(contentsOf: f.intent))
        let original = try #require(originalEnvelope["body"] as? [String: Any])
        let context = try o6Context(991_020, authority: f.authority)
        let archive = try f.introduceOwnedArchiveAndRaw(context)
        let ack = try OwnerPracticeDeletionAcknowledgment(command: command, device: .watch,
            additionalRecordingIDs: [context.recordingID])
        #expect(throws: G1Stop.boundary) {
            try f.acknowledge(ack, fault: { if $0 == boundary { throw G1Stop.boundary } })
        }
        let expandedBytes = try Data(contentsOf: f.intent), expandedEnvelope = try o6JSON(expandedBytes)
        let expanded = try #require(expandedEnvelope["body"] as? [String: Any])
        #expect(expanded["schemaVersion"] as? Int == 3)
        #expect(expanded["commandBytes"] as? String == original["commandBytes"] as? String)
        let ackBase64 = try #require(expanded["peerAcknowledgmentBytes"] as? String)
        let retainedACK = try #require(Data(base64Encoded: ackBase64))
        let observedCondition1 = try (retainedACK == (try ack.encoded()))
        #expect(observedCondition1)
        let proofs = try #require(expanded["rawMetadataProofs"] as? [[String: Any]])
        #expect(proofs.contains { $0["recordingID"] as? String == context.recordingID.uuidString &&
            $0["metadataSHA256"] as? String == context.rawMetadataDigest })
        #expect((expanded["absentRawRecordingIDs"] as? [String]) == [])
        let beforeTargets = try #require(original["targets"] as? [[String: Any]])
        let afterTargets = try #require(expanded["targets"] as? [[String: Any]])
        let retained = Set(try afterTargets.map { try o6CanonicalJSON($0) })
        let observedCondition2 = try (beforeTargets.allSatisfy { retained.contains(try o6CanonicalJSON($0)) })
        #expect(observedCondition2)
        #expect(afterTargets.count > beforeTargets.count)
        let raw = f.paths.rawRoot.appendingPathComponent(context.recordingID.uuidString)
        let tombstone = f.paths.notesRoot.appendingPathComponent(".transactions")
            .appendingPathComponent(context.recordingID.uuidString + ".deleted.json")
        #expect(FileManager.default.fileExists(atPath: archive.path))
        if boundary == .intentPersisted {
            #expect(FileManager.default.fileExists(atPath: raw.path))
            #expect(!FileManager.default.fileExists(atPath: tombstone.path))
        } else {
            #expect(!FileManager.default.fileExists(atPath: raw.path))
            #expect(FileManager.default.fileExists(atPath: tombstone.path))
        }
        try f.restart()
        let observedCondition3 = try (Data(contentsOf: f.intent) == expandedBytes)
        #expect(observedCondition3)
        try f.acknowledge(ack)
        #expect(!FileManager.default.fileExists(atPath: raw.path) && !FileManager.default.fileExists(atPath: archive.path))
        #expect(FileManager.default.fileExists(atPath: tombstone.path))
        let observed = try OwnerPracticeDeletion.status(base: f.base, practiceID: o6Practice)
        let required = try #require(observed)
        #expect(required.peerComplete)
        let completedEnvelope = try o6JSON(Data(contentsOf: f.intent))
        let completed = try #require(completedEnvelope["body"] as? [String: Any])
        let completedTargets = try #require(completed["targets"]), completedProofs = try #require(completed["rawMetadataProofs"])
        let observedCondition4 = try (o6CanonicalJSON(completedTargets) == o6CanonicalJSON(afterTargets))
        #expect(observedCondition4)
        let observedCondition5 = try (o6CanonicalJSON(completedProofs) == o6CanonicalJSON(proofs))
        #expect(observedCondition5)
        #expect(completed["peerAcknowledgmentBytes"] as? String == ackBase64)
    }

    @Test(arguments: ["raw", "currentStage", "legacyStage", "inboxDirectory", "notes", "inboxArchive", "outboxArchive"])
    func postAbsenceArrivalRemainsUntouchedAfterActualOwnerRestart(location: String) throws {
        let f = try C2ColdOwner(), command = try f.prepare()
        let context = try o6Context(991_010, authority: f.authority)
        let ack = try OwnerPracticeDeletionAcknowledgment(command: command, device: .watch,
            additionalRecordingIDs: [context.recordingID])
        #expect(throws: G1Stop.boundary) {
            try f.acknowledge(ack, fault: { if $0 == .intentPersisted { throw G1Stop.boundary } })
        }
        let expanded = try Data(contentsOf: f.intent)
        try f.restart()
        let connection = try #require(f.connection)
        #expect(throws: (any Error).self) { try connection.requireRecordingNotDeleted(context.recordingID) }
        #expect(throws: (any Error).self) { try connection.requireRecordingNotDeleted(o6ID(991_011)) }
        try f.introduceUnscopedPayload(location, context: context)
        let raw = try f.files(f.paths.rawRoot), notes = try f.files(f.paths.notesRoot)
        let inbox = try f.files(f.paths.inboxRoot), outbox = try f.files(f.paths.outboxRoot)
        #expect(throws: (any Error).self) { try f.acknowledge(ack) }
        let observedCondition6 = try (f.files(f.paths.rawRoot) == raw && f.files(f.paths.notesRoot) == notes)
        #expect(observedCondition6)
        let observedCondition7 = try (f.files(f.paths.inboxRoot) == inbox && f.files(f.paths.outboxRoot) == outbox)
        #expect(observedCondition7)
        let observedCondition8 = try (Data(contentsOf: f.intent) == expanded)
        #expect(observedCondition8)
        let tombstone = f.paths.notesRoot.appendingPathComponent(".transactions")
            .appendingPathComponent(context.recordingID.uuidString + ".deleted.json")
        #expect(!FileManager.default.fileExists(atPath: tombstone.path))
        let observed = try OwnerPracticeDeletion.status(base: f.base, practiceID: o6Practice)
        let status = try #require(observed)
        #expect(!status.peerComplete && status.effectiveRecordingIDs == ack.effectiveRecordingIDs)
    }
}
