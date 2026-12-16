import Foundation
import Testing
@testable import PadelCore

// C2 tests first. Native/application wiring is a later package. Each fixture
// retains its existing channels; transport callbacks never construct a channel.
private final class C2Box: @unchecked Sendable {
    let value: VideoMotionG1Fixture
    init() throws { value = try VideoMotionG1Fixture() }
}
private final class C2Signal<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Value] = []
    let ready = DispatchSemaphore(value: 0)
    func put(_ value: Value) { lock.withLock { values.append(value) }; ready.signal() }
    var all: [Value] { lock.withLock { values } }
}
private final class C2Wire: @unchecked Sendable {
    let commands = C2Signal<Data>(), acknowledgments = C2Signal<Data>()
    var adapter: OwnerPracticeDeletionTransportAdapter {
        .init(available: { true }, transferCommand: { [self] in commands.put($0) },
              transferAcknowledgment: { [self] in acknowledgments.put($0) })
    }
}
private func c2Connection(_ paths: RecordingPaths, wire: C2Wire? = nil) -> RecordingConnectivity {
    RecordingConnectivity(paths: paths,
        backgroundStateProvider: { .init(activated: true, hasContentPending: false) },
        backgroundTimeout: 5, practiceDeletionTransportAdapter: wire?.adapter)
}
private func c2Idle(_ connection: RecordingConnectivity) throws {
    let completion = C2Signal<Bool>()
    connection.drainForBackground { completion.put($0) }
    try #require(completion.ready.wait(timeout: .now() + 6) == .success)
    #expect(completion.all == [true])
}
private func c2Command(_ f: VideoMotionG1Fixture, requester: OwnerPracticeDevice = .phone) throws -> OwnerPracticeDeletionCommand {
    try OwnerPracticeDeletion.makeWholePracticeCommand(base: f.phoneBase, authority: f.authority,
        practiceID: f.binding.practiceID, requester: requester)
}
private func c2Delete(_ f: VideoMotionG1Fixture, _ command: OwnerPracticeDeletionCommand,
                      _ connection: RecordingConnectivity,
                      fault: ((OwnerPracticeDeletionStage) throws -> Void)? = nil) throws -> OwnerPracticeDeletionAcknowledgment {
    try OwnerPracticeDeletion.performWholePractice(command: command, base: f.phoneBase,
        device: .phone, channel: f.phone, connectivity: connection, fault: fault)
}
private func c2Acknowledge(_ f: VideoMotionG1Fixture, _ ack: OwnerPracticeDeletionAcknowledgment,
                         _ connection: RecordingConnectivity,
                         fault: ((OwnerPracticeDeletionStage) throws -> Void)? = nil) throws {
    try OwnerPracticeDeletion.acknowledgeWholePractice(ack, base: f.phoneBase, device: .phone,
        channel: f.phone, connectivity: connection, fault: fault)
}
private func c2IntentURL(_ f: VideoMotionG1Fixture, practice: UUID = o6Practice) -> URL {
    f.phoneBase.appendingPathComponent("OwnerPracticeDeletionOperations-v2")
        .appendingPathComponent(practice.uuidString.lowercased() + ".json")
}
private func c2IntentBody(_ f: VideoMotionG1Fixture) throws -> [String: Any] {
    let envelope = try o6JSON(Data(contentsOf: c2IntentURL(f)))
    return try #require(envelope["body"] as? [String: Any])
}
private func c2Tombstone(_ f: VideoMotionG1Fixture, _ id: UUID) -> URL {
    f.phonePaths.notesRoot.appendingPathComponent(".transactions").appendingPathComponent(id.uuidString + ".deleted.json")
}
private func c2ExtraBinding(_ f: VideoMotionG1Fixture, number: Int = 990_001) throws -> VideoMotionBinding {
    let binding = try VideoMotionBinding(sessionID: o6ID(number + 1), recordingID: o6ID(number),
        preparation: f.binding.preparation, createdAtUnixSeconds: o6Wall + 20, appBuild: "C2")
    let store = try VideoMotionStore(base: f.phoneBase); defer { store.close() }
    _ = try store.create(binding, authority: f.authority)
    return binding
}
private func c2Status(_ f: VideoMotionG1Fixture) throws -> OwnerPracticeDeletionStatus {
    let observed = try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: f.binding.practiceID)
    return try #require(observed)
}
private func c2RewriteV2Intent(_ f: VideoMotionG1Fixture, mutate: (inout [String: Any]) throws -> Void) throws {
    var envelope = try o6JSON(Data(contentsOf: c2IntentURL(f)))
    var body = try #require(envelope["body"] as? [String: Any])
    try mutate(&body); envelope["body"] = body
    envelope["sha256"] = try o6SHA(Data("PSLOwnerDeletionIntent2\n".utf8) + o6CanonicalJSON(body))
    try o6CanonicalJSON(envelope).write(to: c2IntentURL(f))
}

@Suite(.serialized) struct OwnerPracticeDeletionV2TransportTests {
    @Test(arguments: ["malformed", "oversized", "unsupportedSchema"])
    func invalidV2CommandCannotRegisterBeforeDecodeSucceeds(kind: String) throws {
        let f = try VideoMotionG1Fixture(), connection = c2Connection(f.phonePaths), called = C2Signal<Int>()
        let command = try c2Command(f, requester: .watch)
        let payload: Data
        switch kind {
        case "malformed": payload = Data([0, 255, 13, 10])
        case "oversized": payload = Data(repeating: 0, count: 32_769)
        case "unsupportedSchema":
            var envelope = try o6JSON(command.encoded())
            var body = try #require(envelope["body"] as? [String: Any])
            body["schemaVersion"] = 3; envelope["body"] = body
            envelope["sha256"] = try o6SHA(Data("PSLOwnerPracticeDelete3\n".utf8) + o6CanonicalJSON(body))
            payload = try o6CanonicalJSON(envelope)
        default: throw OwnerTelemetryError.integrity
        }
        connection.onPracticeDeletion = { value in
            called.put(value.schemaVersion); throw OwnerTransportFailure.handlerFailure
        }
        connection.receiveUserInfo(["kind": "PSLOwnerPracticeDelete2", "payload": payload])
        try c2Idle(connection)
        #expect(called.all.isEmpty)
        let observedCondition1 = try (OwnerPracticeDeletion.pending(base: f.phoneBase).isEmpty)
        #expect(observedCondition1)
        #expect(connection.practiceDeletionIngress.allows(f.authority, practiceID: command.practiceID))
        for id in command.recordingIDs {
            #expect(throws: Never.self) { try connection.requireRecordingNotDeleted(id) }
            #expect(!FileManager.default.fileExists(atPath: c2Tombstone(f, id).path))
        }
        #expect(throws: Never.self) { try connection.requireRecordingNotDeleted(o6ID(990_100)) }
    }

    @Test(arguments: ["1/1", "1/2", "2/1", "2/2", "unknown/2"])
    func commandKindMustMatchItsPayloadSchema(pair: String) throws {
        let box = try C2Box(), f = box.value, connection = c2Connection(f.phonePaths)
        let parts = pair.split(separator: "/"), version = Int(parts[1])!
        let command = try version == 1 ? f.command(.watch) : c2Command(f, requester: .watch)
        let called = C2Signal<Int>()
        connection.onPracticeDeletion = { value in
            called.put(value.schemaVersion); throw OwnerTransportFailure.handlerFailure
        }
        connection.receiveUserInfo(["kind": "PSLOwnerPracticeDelete" + String(parts[0]), "payload": try command.encoded()])
        try c2Idle(connection)
        #expect(called.all == (parts[0] == parts[1] ? [version] : []))
        let observedCondition2 = try (OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: o6Practice) == nil)
        #expect(observedCondition2)
        if parts[0] != parts[1] {
            #expect(throws: Never.self) { try connection.requireRecordingNotDeleted(o6ID(990_101)) }
            #expect(connection.practiceDeletionIngress.allows(f.authority, practiceID: o6Practice))
        }
    }

    @Test(arguments: ["PSLOwnerPracticeDeleteAck1", "PSLOwnerPracticeDeleteAck2", "PSLOwnerPracticeDelete2", "unknown"])
    func v2AcknowledgmentRequiresItsOwnExactKind(kind: String) throws {
        let box = try C2Box(), f = box.value, connection = c2Connection(f.phonePaths)
        let command = try c2Command(f); _ = try c2Delete(f, command, connection)
        let ack = try OwnerPracticeDeletionAcknowledgment(command: command, device: .watch)
        let called = C2Signal<OwnerPracticeDeletionAcknowledgment>()
        connection.onPracticeDeletionAcknowledgment = { value in called.put(value); throw OwnerTransportFailure.handlerFailure }
        connection.receiveUserInfo(["kind": kind, "payload": try ack.encoded()])
        try c2Idle(connection)
        #expect(called.all == (kind == "PSLOwnerPracticeDeleteAck2" ? [ack] : []))
        let observedCondition3 = try (!c2Status(f).peerComplete)
        #expect(observedCondition3)
    }

    @Test func heldFailedAndMissingOwnerCallbackCannotPretendAckReconciliation() throws {
        let box = try C2Box(), f = box.value, wire = C2Wire(), connection = c2Connection(f.phonePaths, wire: wire)
        defer { connection.onPracticeDeletionAcknowledgment = nil }
        let command = try c2Command(f); _ = try c2Delete(f, command, connection)
        let extra = o6ID(990_110), unrelated = o6ID(990_111)
        let ack = try OwnerPracticeDeletionAcknowledgment(command: command, device: .watch, additionalRecordingIDs: [extra])
        let bytes = try ack.encoded(), before = try Data(contentsOf: c2IntentURL(f))
        connection.receiveUserInfo(["kind": "PSLOwnerPracticeDeleteAck2", "payload": bytes])
        try c2Idle(connection)
        let observedCondition4 = try (Data(contentsOf: c2IntentURL(f)) == before)
        #expect(observedCondition4)
        connection.onPracticeDeletionAcknowledgment = { _ in }
        connection.receiveUserInfo(["kind": "PSLOwnerPracticeDeleteAck2", "payload": bytes])
        try c2Idle(connection)
        let observedCondition5 = try (Data(contentsOf: c2IntentURL(f)) == before)
        #expect(observedCondition5)
        #expect(throws: (any Error).self) { try connection.requireRecordingNotDeleted(unrelated) }
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        connection.onPracticeDeletionAcknowledgment = { _ in
            entered.signal()
            let deadline = DispatchTime.now() + 5
            _ = await withCheckedContinuation { continuation in
                DispatchQueue.global().async { continuation.resume(returning: release.wait(timeout: deadline)) }
            }
            throw OwnerTransportFailure.handlerFailure
        }
        connection.receiveUserInfo(["kind": "PSLOwnerPracticeDeleteAck2", "payload": bytes])
        try #require(entered.wait(timeout: .now() + 3) == .success)
        let observedCondition6 = try (!c2Status(f).peerComplete)
        #expect(observedCondition6)
        #expect(throws: (any Error).self) { try connection.requireRecordingNotDeleted(unrelated) }
        #expect(!FileManager.default.fileExists(atPath: c2Tombstone(f, extra).path))
        release.signal(); try c2Idle(connection)
        let observedCondition7 = try (Data(contentsOf: c2IntentURL(f)) == before)
        #expect(observedCondition7)
        connection.onPracticeDeletionAcknowledgment = { value in try c2Acknowledge(box.value, value, connection) }
        connection.receiveUserInfo(["kind": "PSLOwnerPracticeDeleteAck2", "payload": bytes])
        try c2Idle(connection)
        let observedCondition8 = try (c2Status(f).peerComplete && c2Status(f).localComplete)
        #expect(observedCondition8)
        #expect(FileManager.default.fileExists(atPath: c2Tombstone(f, extra).path))
        #expect(throws: Never.self) { try connection.requireRecordingNotDeleted(unrelated) }
        #expect(wire.commands.all.isEmpty && wire.acknowledgments.all.isEmpty, "ACK reconciliation must not create a third message")
    }

    @Test func legacyAckCannotBeSmuggledThroughV2Kind() throws {
        let f = try VideoMotionG1Fixture(), connection = c2Connection(f.phonePaths), called = C2Signal<Int>()
        let ack = try OwnerPracticeDeletionAcknowledgment(command: f.command(), device: .watch)
        connection.onPracticeDeletionAcknowledgment = { value in called.put(value.command.schemaVersion) }
        connection.receiveUserInfo(["kind": "PSLOwnerPracticeDeleteAck2", "payload": try ack.encoded()])
        try c2Idle(connection)
        let observedCondition9 = try (called.all.isEmpty && (try OwnerPracticeDeletion.pending(base: f.phoneBase)).isEmpty)
        #expect(observedCondition9)
        #expect(throws: Never.self) { try connection.requireRecordingNotDeleted(o6ID(990_119)) }
    }

    @Test func receiverExtrasReplayExactlyWhilePeerCompletionStaysUnknown() throws {
        let box = try C2Box(), f = box.value, wire = C2Wire(), connection = c2Connection(f.phonePaths, wire: wire)
        defer { connection.onPracticeDeletion = nil }
        let command = try c2Command(f, requester: .watch)
        let extra = try c2ExtraBinding(f)
        connection.onPracticeDeletion = { value in try c2Delete(box.value, value, connection) }
        connection.receiveUserInfo(["kind": "PSLOwnerPracticeDelete2", "payload": try command.encoded()])
        try c2Idle(connection)
        let firstBytes = try #require(wire.acknowledgments.all.first)
        let first = try OwnerPracticeDeletionAcknowledgment.decode(firstBytes)
        #expect(first.command == command && first.additionalRecordingIDs == [extra.recordingID])
        let observedCondition10 = try (c2Status(f).localComplete && !c2Status(f).peerComplete)
        #expect(observedCondition10)
        #expect(throws: Never.self) { try connection.requireRecordingNotDeleted(o6ID(990_120)) }
        #expect(throws: (any Error).self) { try connection.requireRecordingNotDeleted(extra.recordingID) }
        #expect(!connection.practiceDeletionIngress.allows(f.authority, practiceID: o6Practice))
        // Lost first ACK: replay from durable effective IDs, with no third-message wait.
        let replayWire = C2Wire(), reopened = c2Connection(f.phonePaths, wire: replayWire)
        reopened.resumePracticeDeletions(); try c2Idle(reopened)
        let replayBytes = try #require(replayWire.acknowledgments.all.first)
        let replay = try OwnerPracticeDeletionAcknowledgment.decode(replayBytes)
        let observedCondition11 = try (replay.encoded() == first.encoded())
        #expect(observedCondition11)
        let observedCondition12 = try (replayWire.commands.all.isEmpty && !c2Status(f).peerComplete)
        #expect(observedCondition12)
        #expect(throws: Never.self) { try reopened.requireRecordingNotDeleted(o6ID(990_120)) }
        #expect(throws: (any Error).self) { try reopened.requireRecordingNotDeleted(extra.recordingID) }
    }

    @Test func requesterSendsOnlyDurableCompleteSeedCoverage() throws {
        let f = try VideoMotionG1Fixture(), wire = C2Wire(), connection = c2Connection(f.phonePaths, wire: wire)
        let command = try c2Command(f)
        #expect(throws: G1Stop.boundary) {
            _ = try c2Delete(f, command, connection, fault: { if $0 == .intentPersisted { throw G1Stop.boundary } })
        }
        connection.resumePracticeDeletions(); try c2Idle(connection)
        #expect(wire.commands.all.isEmpty)
        _ = try c2Delete(f, command, connection)
        connection.resumePracticeDeletions(); try c2Idle(connection)
        let observedCondition13 = try (wire.commands.all == [try command.encoded()])
        #expect(observedCondition13)
        // A validly checksummed schema2 inventory inconsistent with originating
        // seed coverage must not be transmitted, even if localComplete is true.
        try c2RewriteV2Intent(f) { body in
            body["effectiveRecordingIDs"] = (command.recordingIDs + [o6ID(990_130)]).map(\.uuidString).sorted()
        }
        let status = try c2Status(f)
        #expect(status.localComplete && status.effectiveRecordingIDs.count == command.recordingIDs.count + 1)
        let secondWire = C2Wire(), reopened = c2Connection(f.phonePaths, wire: secondWire)
        reopened.resumePracticeDeletions(); try c2Idle(reopened)
        #expect(secondWire.commands.all.isEmpty && secondWire.acknowledgments.all.isEmpty)
    }

    @Test(arguments: [OwnerPracticeDeletionStage.intentPersisted, .rawRemoved, .beforeCompletion, .acknowledgmentLocalComplete])
    func durableAckExpansionRetainsOriginalProofAndResumesWithoutAnotherWireLeg(boundary: OwnerPracticeDeletionStage) throws {
        let box = try C2Box(), f = box.value, connection = c2Connection(f.phonePaths)
        try f.terminalMedia(); _ = try f.addRaw()
        let telemetryURL = f.watchBase.appendingPathComponent(OwnerTelemetryStore.directoryName)
            .appendingPathComponent(o6Practice.uuidString.lowercased()).appendingPathComponent("telemetry.json")
        let telemetry = try OwnerPracticeTelemetry.decode(Data(contentsOf: telemetryURL))
        let retainedTelemetry = try OwnerTelemetryStore.create(base: f.phoneBase, telemetry: telemetry)
        retainedTelemetry.close()
        let command = try c2Command(f); _ = try c2Delete(f, command, connection)
        let original = try c2IntentBody(f), extras = [o6ID(990_140), o6ID(990_141)]
        let ack = try OwnerPracticeDeletionAcknowledgment(command: command, device: .watch, additionalRecordingIDs: extras)
        #expect(throws: G1Stop.boundary) {
            try c2Acknowledge(f, ack, connection, fault: { if $0 == boundary { throw G1Stop.boundary } })
        }
        let expanded = try c2IntentBody(f), bytes = try Data(contentsOf: c2IntentURL(f))
        #expect(expanded["schemaVersion"] as? Int == 3)
        let ackBase64 = try #require(expanded["peerAcknowledgmentBytes"] as? String)
        let retainedACK = try #require(Data(base64Encoded: ackBase64))
        let observedCondition14 = try (retainedACK == (try ack.encoded()))
        #expect(observedCondition14)
        let expandedTargets = try #require(expanded["targets"]), originalTargets = try #require(original["targets"])
        let expandedProofs = try #require(expanded["rawMetadataProofs"]), originalProofs = try #require(original["rawMetadataProofs"])
        let observedCondition15 = try (o6CanonicalJSON(expandedTargets) == o6CanonicalJSON(originalTargets))
        #expect(observedCondition15)
        let observedCondition16 = try (o6CanonicalJSON(expandedProofs) == o6CanonicalJSON(originalProofs))
        #expect(observedCondition16)
        #expect(expanded["commandBytes"] as? String == original["commandBytes"] as? String)
        let telemetryProof = try #require(original["telemetryProofBytes"] as? String)
        #expect(expanded["telemetryProofBytes"] as? String == telemetryProof)
        let proofBytes = try #require(Data(base64Encoded: telemetryProof)), proofEnvelope = try o6JSON(proofBytes)
        let proofBody = try #require(proofEnvelope["body"] as? [String: Any])
        #expect(proofBody["completed"] as? Bool == true)
        let absentIDs = try #require(expanded["absentRawRecordingIDs"] as? [String])
        #expect(Set(absentIDs.compactMap(UUID.init(uuidString:))) == Set(extras))
        let observedCondition17 = try (c2Status(f).effectiveRecordingIDs == ack.effectiveRecordingIDs && !c2Status(f).peerComplete)
        #expect(observedCondition17)
        #expect(throws: (any Error).self) { try connection.requireRecordingNotDeleted(o6ID(990_142)) }
        if boundary == .intentPersisted {
            for id in extras { #expect(!FileManager.default.fileExists(atPath: c2Tombstone(f, id).path)) }
        }
        #expect(throws: (any Error).self) {
            let _: OwnerPracticeDeletion.WholePracticeIntent = try OwnerCanonical.decode(bytes,
                domain: "PSLOwnerDeletionIntent2", limit: 10 * 1024 * 1024)
        }
        // Transport restarts; the original owner/channel remains the retained
        // authority. Resume must dispatch its persisted ACK through that owner.
        let wire = C2Wire(), resumed = c2Connection(f.phonePaths, wire: wire), called = C2Signal<Data>()
        defer { resumed.onPracticeDeletionAcknowledgment = nil }
        resumed.onPracticeDeletionAcknowledgment = { value in
            called.put(try value.encoded()); try c2Acknowledge(box.value, value, resumed)
        }
        resumed.resumePracticeDeletions(); try c2Idle(resumed)
        let observedCondition18 = try (called.all == [try ack.encoded()])
        #expect(observedCondition18)
        let observedCondition19 = try (c2Status(f).peerComplete && c2Status(f).localComplete)
        #expect(observedCondition19)
        let observedCondition20 = try (c2Status(f).effectiveRecordingIDs == ack.effectiveRecordingIDs)
        #expect(observedCondition20)
        let observedCondition21 = try (c2IntentBody(f)["telemetryProofBytes"] as? String == telemetryProof)
        #expect(observedCondition21)
        for id in extras { #expect(FileManager.default.fileExists(atPath: c2Tombstone(f, id).path)) }
        #expect(wire.commands.all.isEmpty && wire.acknowledgments.all.isEmpty)
        #expect(throws: Never.self) { try resumed.requireRecordingNotDeleted(o6ID(990_142)) }
        #expect(throws: (any Error).self) { try resumed.requireRecordingNotDeleted(extras[0]) }
    }

    @Test func expandedIngressPrecedesMutableAckInspectionAndIntentWrite() throws {
        let f = try VideoMotionG1Fixture(), connection = c2Connection(f.phonePaths)
        let command = try c2Command(f); _ = try c2Delete(f, command, connection)
        let originalFence = try connection.beginWholePracticeDeletion(command, effectiveRecordingIDs: command.recordingIDs)
        let extra = o6ID(990_145)
        let ack = try OwnerPracticeDeletionAcknowledgment(command: command, device: .watch, additionalRecordingIDs: [extra])
        let before = try Data(contentsOf: c2IntentURL(f))
        var reached = false
        #expect(throws: G1Stop.boundary) {
            try c2Acknowledge(f, ack, connection, fault: { stage in
                if stage == .beforeIntent {
                    reached = true
                    // A stale seed-only capability must fail because the real
                    // ingress now retains the expanded union before any probe.
                    #expect(throws: (any Error).self) {
                        try originalFence.requireWholePractice(command, base: f.phoneBase,
                            connectivity: connection, effectiveRecordingIDs: command.recordingIDs)
                    }
                    throw G1Stop.boundary
                }
            })
        }
        let observedCondition22 = try (reached && (try Data(contentsOf: c2IntentURL(f))) == before)
        #expect(observedCondition22)
        #expect(!FileManager.default.fileExists(atPath: c2Tombstone(f, extra).path))
    }

    @Test(arguments: ["missingField", "missingAbsence", "seedInAbsence", "duplicateAbsence", "unsortedAbsence", "proofAndAbsence", "excessAbsence", "downgrade", "unknownSchema"])
    func strictIntent3RejectsAmbiguousOrDowngradedAbsenceProof(change: String) throws {
        let f = try VideoMotionG1Fixture(), connection = c2Connection(f.phonePaths)
        let command = try c2Command(f); _ = try c2Delete(f, command, connection)
        let extras = [o6ID(990_146), o6ID(990_147)]
        let ack = try OwnerPracticeDeletionAcknowledgment(command: command, device: .watch, additionalRecordingIDs: extras)
        #expect(throws: G1Stop.boundary) {
            try c2Acknowledge(f, ack, connection, fault: { if $0 == .intentPersisted { throw G1Stop.boundary } })
        }
        var envelope = try o6JSON(Data(contentsOf: c2IntentURL(f)))
        var body = try #require(envelope["body"] as? [String: Any]), domain = "PSLOwnerDeletionIntent3"
        switch change {
        case "missingField": body.removeValue(forKey: "absentRawRecordingIDs")
        case "missingAbsence": body["absentRawRecordingIDs"] = [extras[0].uuidString]
        case "seedInAbsence": body["absentRawRecordingIDs"] = (extras + command.recordingIDs).map(\.uuidString).sorted()
        case "duplicateAbsence": body["absentRawRecordingIDs"] = [extras[0], extras[0], extras[1]].map(\.uuidString)
        case "unsortedAbsence": body["absentRawRecordingIDs"] = extras.reversed().map(\.uuidString)
        case "proofAndAbsence":
            var proofs = try #require(body["rawMetadataProofs"] as? [[String: Any]])
            proofs.append(["recordingID": extras[0].uuidString, "metadataSHA256": String(repeating: "f", count: 64)])
            body["rawMetadataProofs"] = proofs.sorted { ($0["recordingID"] as! String) < ($1["recordingID"] as! String) }
        case "excessAbsence": body["absentRawRecordingIDs"] = (0..<769).map { o6ID(992_000 + $0).uuidString }.sorted()
        case "downgrade": body["schemaVersion"] = 2; domain = "PSLOwnerDeletionIntent2"
        case "unknownSchema": body["schemaVersion"] = 4; domain = "PSLOwnerDeletionIntent4"
        default: throw OwnerTelemetryError.integrity
        }
        envelope["body"] = body
        envelope["sha256"] = try o6SHA(Data((domain + "\n").utf8) + o6CanonicalJSON(body))
        let malformed = try o6CanonicalJSON(envelope)
        #expect(throws: (any Error).self) { _ = try OwnerPracticeDeletion.WholePracticeIntent.decode(malformed) }
    }

    @Test(arguments: ["operation", "owner", "phoneEpoch", "device", "practice"])
    func unrelatedAcknowledgmentsNeverExpandTheOriginIntent(change: String) throws {
        let f = try VideoMotionG1Fixture(), connection = c2Connection(f.phonePaths)
        let command = try c2Command(f); _ = try c2Delete(f, command, connection)
        let authority = try OwnerPracticeIdentity.enrolled(ownerID: change == "owner" ? o6ID(990_150) : f.authority.ownerID,
            phoneInstallationEpoch: change == "phoneEpoch" ? o6ID(990_151) : f.authority.phoneInstallationEpoch,
            watchInstallationEpoch: f.authority.watchInstallationEpoch, attestsWatchAccountOwner: true,
            acceptsMotionStudy: true, includesHeartRate: true, decisionID: ownerTestDecision,
            confirmedAtUnixSeconds: o6Wall, policyDigest: OwnerPracticePolicy.digest)
        let altered = try OwnerPracticeDeletionCommand.wholePractice(
            operationID: change == "operation" ? o6ID(990_152) : command.operationID, authority: authority,
            practiceID: change == "practice" ? o6ID(990_153) : command.practiceID,
            recordingIDs: command.recordingIDs, requester: .phone)
        let extra = o6ID(990_154)
        let ack = try OwnerPracticeDeletionAcknowledgment(command: altered, device: change == "device" ? .phone : .watch,
            additionalRecordingIDs: [extra])
        let before = try Data(contentsOf: c2IntentURL(f))
        #expect(throws: (any Error).self) { try c2Acknowledge(f, ack, connection) }
        let observedCondition23 = try (Data(contentsOf: c2IntentURL(f)) == before)
        #expect(observedCondition23)
        #expect(!FileManager.default.fileExists(atPath: c2Tombstone(f, extra).path))
        let observedCondition24 = try (!c2Status(f).peerComplete)
        #expect(observedCondition24)
    }

    @Test(arguments: [false, true])
    func ackIDsCannotDeleteUnscopedRawBeforeOrAfterDurableExpansion(arrivesAfterExpansion: Bool) throws {
        let f = try VideoMotionG1Fixture(), connection = c2Connection(f.phonePaths)
        let command = try c2Command(f); _ = try c2Delete(f, command, connection)
        let context = try o6Context(990_160, authority: f.authority)
        let ack = try OwnerPracticeDeletionAcknowledgment(command: command, device: .watch,
            additionalRecordingIDs: [context.recordingID])
        if arrivesAfterExpansion {
            #expect(throws: G1Stop.boundary) {
                try c2Acknowledge(f, ack, connection, fault: { if $0 == .intentPersisted { throw G1Stop.boundary } })
            }
        }
        let intent = try Data(contentsOf: c2IntentURL(f))
        let raw = try RecordingStore.create(root: f.phonePaths.rawRoot, metadata: context.metadata)
        try raw.finalize(stopRequestTimestamp: 12, reason: .userStopped)
        let before = try f.files(f.phonePaths.rawRoot)
        #expect(throws: (any Error).self) { try c2Acknowledge(f, ack, connection) }
        let observedCondition25 = try (f.files(f.phonePaths.rawRoot) == before)
        #expect(observedCondition25)
        let observedCondition26 = try (Data(contentsOf: c2IntentURL(f)) == intent)
        #expect(observedCondition26)
        #expect(!FileManager.default.fileExists(atPath: c2Tombstone(f, context.recordingID).path))
        let observedCondition27 = try (!c2Status(f).peerComplete)
        #expect(observedCondition27)
    }

    @Test func duplicateAckIsIdempotentAndConflictingUnionCannotReplaceIt() throws {
        let f = try VideoMotionG1Fixture(), connection = c2Connection(f.phonePaths)
        let command = try c2Command(f); _ = try c2Delete(f, command, connection)
        let extra = o6ID(990_170)
        let ack = try OwnerPracticeDeletionAcknowledgment(command: command, device: .watch, additionalRecordingIDs: [extra])
        try c2Acknowledge(f, ack, connection)
        let completed = try Data(contentsOf: c2IntentURL(f))
        try c2Acknowledge(f, ack, connection)
        let observedCondition28 = try (Data(contentsOf: c2IntentURL(f)) == completed)
        #expect(observedCondition28)
        let conflicting = try OwnerPracticeDeletionAcknowledgment(command: command, device: .watch,
            additionalRecordingIDs: [extra, o6ID(990_171)])
        #expect(throws: (any Error).self) { try c2Acknowledge(f, conflicting, connection) }
        let observedCondition29 = try (Data(contentsOf: c2IntentURL(f)) == completed)
        #expect(observedCondition29)
        let observedCondition30 = try (c2Status(f).effectiveRecordingIDs == ack.effectiveRecordingIDs && c2Status(f).peerComplete)
        #expect(observedCondition30)
        #expect(!FileManager.default.fileExists(atPath: c2Tombstone(f, o6ID(990_171)).path))
    }

    @Test(arguments: ["covered", "missingID", "otherScope"])
    func preIntentRegistrationResolvesOnlyAgainstCompletedSameScopeCoverage(mode: String) throws {
        let f = try VideoMotionG1Fixture(), connection = c2Connection(f.phonePaths)
        let ghost = o6ID(990_180)
        let old = try OwnerPracticeDeletionCommand.wholePractice(operationID: o6ID(990_181), authority: f.authority,
            practiceID: o6Practice, recordingIDs: [mode == "missingID" ? ghost : f.binding.recordingID], requester: .phone)
        _ = try c2ExtraBinding(f, number: 990_182)
        if mode == "missingID" {
            #expect(throws: G1Stop.boundary) {
                _ = try c2Delete(f, old, connection, fault: { if $0 == .beforeIntent { throw G1Stop.boundary } })
            }
        } else {
            // Actual stale factory race: newly created local reservation is absent
            // from old immutable seeds, so C1 fails before Intent and retains fence.
            #expect(throws: (any Error).self) { _ = try c2Delete(f, old, connection) }
        }
        let observedCondition31 = try (OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: o6Practice) == nil)
        #expect(observedCondition31)
        #expect(throws: (any Error).self) { try connection.requireRecordingNotDeleted(o6ID(990_183)) }
        let fresh: OwnerPracticeDeletionCommand
        if mode == "otherScope" {
            fresh = try OwnerPracticeDeletionCommand.wholePractice(operationID: UUID(), authority: f.authority,
                practiceID: o6ID(990_184), recordingIDs: [], requester: .phone)
        } else { fresh = try c2Command(f) }
        _ = try c2Delete(f, fresh, connection)
        try c2Acknowledge(f, OwnerPracticeDeletionAcknowledgment(command: fresh, device: .watch), connection)
        if mode == "covered" {
            #expect(throws: Never.self) { try connection.requireRecordingNotDeleted(o6ID(990_183)) }
        } else {
            #expect(throws: (any Error).self) { try connection.requireRecordingNotDeleted(o6ID(990_183)) }
        }
        #expect(!connection.practiceDeletionIngress.allows(f.authority, practiceID: o6Practice))
        #expect(throws: (any Error).self) { try connection.requireRecordingNotDeleted(old.recordingIDs[0]) }
    }

    @Test(arguments: [false, true])
    func onlyDefinitiveForeignRejectionRetiresItsTemporaryRawDeny(definitive: Bool) throws {
        let f = try VideoMotionG1Fixture(), connection = c2Connection(f.phonePaths)
        let foreign = try OwnerPracticeIdentity.enrolled(ownerID: o6ID(990_190),
            phoneInstallationEpoch: o6Phone, watchInstallationEpoch: o6Watch, attestsWatchAccountOwner: true,
            acceptsMotionStudy: true, includesHeartRate: true, decisionID: ownerTestDecision,
            confirmedAtUnixSeconds: o6Wall, policyDigest: OwnerPracticePolicy.digest)
        let command = try OwnerPracticeDeletionCommand.wholePractice(operationID: UUID(), authority: foreign,
            practiceID: o6ID(990_191), recordingIDs: [o6ID(990_192)], requester: .watch)
        connection.onPracticeDeletion = { _ in
            if definitive { throw OwnerPracticeDeletionRejection.foreignScope }
            throw OwnerTransportFailure.handlerFailure
        }
        connection.receiveUserInfo(["kind": "PSLOwnerPracticeDelete2", "payload": try command.encoded()])
        try c2Idle(connection)
        let observedCondition32 = try (OwnerPracticeDeletion.pending(base: f.phoneBase).isEmpty)
        #expect(observedCondition32)
        if definitive {
            #expect(throws: Never.self) { try connection.requireRecordingNotDeleted(o6ID(990_193)) }
            #expect(throws: Never.self) { try connection.requireRecordingNotDeleted(command.recordingIDs[0]) }
        } else {
            #expect(throws: (any Error).self) { try connection.requireRecordingNotDeleted(o6ID(990_193)) }
        }
    }
}
