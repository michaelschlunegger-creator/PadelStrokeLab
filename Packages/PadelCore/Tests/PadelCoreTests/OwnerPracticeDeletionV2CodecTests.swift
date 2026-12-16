import CryptoKit
import Foundation
import Testing
@testable import PadelCore

// Step2A tests-first. Wire fixtures are independently assembled; old production
// APIs compile unchanged and reject supported-v2 cases until implementation.
// Literal v1 bytes were frozen from the root's unchanged-source capture (9 November2026).
private let deletionV1GoldenCommand = "eyJib2R5Ijp7Im9wZXJhdGlvbklEIjoiQTAwMDAwMDAtMDAwMC0wMDAwLTAwMDAtMDAwMDAwMEVDRDExIiwib3duZXJJRCI6IjExMTExMTExLTExMTEtMTExMS0xMTExLTExMTExMTExMTExMSIsInBob25lSW5zdGFsbGF0aW9uRXBvY2giOiIyMjIyMjIyMi0yMjIyLTIyMjItMjIyMi0yMjIyMjIyMjIyMjIiLCJwcmFjdGljZUlEIjoiNTU1NTU1NTUtNTU1NS01NTU1LTU1NTUtNTU1NTU1NTU1NTU1IiwicmVjb3JkaW5nSURzIjpbIkEwMDAwMDAwLTAwMDAtMDAwMC0wMDAwLTAwMDAwMDBFQ0QxMiJdLCJyZXF1ZXN0ZXIiOiJwaG9uZSIsInJldmlzaW9uQnl0ZXMiOltdLCJzY2hlbWFWZXJzaW9uIjoxLCJ3YXRjaEluc3RhbGxhdGlvbkVwb2NoIjoiMzMzMzMzMzMtMzMzMy0zMzMzLTMzMzMtMzMzMzMzMzMzMzMzIn0sInNoYTI1NiI6ImUyNjkxNGNlNzBiNWRjMWMzYjAwMjIxZDJhYTA0MmI2NWFhODRjZGM0OGY4NWJkODAxYzljNTBjZGQyNGFiZWUifQ=="
private let deletionV1GoldenAcknowledgment = "eyJib2R5Ijp7ImNvbW1hbmRCeXRlcyI6ImV5SmliMlI1SWpwN0ltOXdaWEpoZEdsdmJrbEVJam9pUVRBd01EQXdNREF0TURBd01DMHdNREF3TFRBd01EQXRNREF3TURBd01FVkRSREV4SWl3aWIzZHVaWEpKUkNJNklqRXhNVEV4TVRFeExURXhNVEV0TVRFeE1TMHhNVEV4TFRFeE1URXhNVEV4TVRFeE1TSXNJbkJvYjI1bFNXNXpkR0ZzYkdGMGFXOXVSWEJ2WTJnaU9pSXlNakl5TWpJeU1pMHlNakl5TFRJeU1qSXRNakl5TWkweU1qSXlNakl5TWpJeU1qSWlMQ0p3Y21GamRHbGpaVWxFSWpvaU5UVTFOVFUxTlRVdE5UVTFOUzAxTlRVMUxUVTFOVFV0TlRVMU5UVTFOVFUxTlRVMUlpd2ljbVZqYjNKa2FXNW5TVVJ6SWpwYklrRXdNREF3TURBd0xUQXdNREF0TURBd01DMHdNREF3TFRBd01EQXdNREJGUTBReE1pSmRMQ0p5WlhGMVpYTjBaWElpT2lKd2FHOXVaU0lzSW5KbGRtbHphVzl1UW5sMFpYTWlPbHRkTENKelkyaGxiV0ZXWlhKemFXOXVJam94TENKM1lYUmphRWx1YzNSaGJHeGhkR2x2YmtWd2IyTm9Jam9pTXpNek16TXpNek10TXpNek15MHpNek16TFRNek16TXRNek16TXpNek16TXpNek16SW4wc0luTm9ZVEkxTmlJNkltVXlOamt4TkdObE56QmlOV1JqTVdNellqQXdNakl4WkRKaFlUQTBNbUkyTldGaE9EUmpaR00wT0dZNE5XSmtPREF4WXpsak5UQmpaR1F5TkdGaVpXVWlmUT09IiwiZGV2aWNlIjoid2F0Y2giLCJzY2hlbWFWZXJzaW9uIjoxfSwic2hhMjU2IjoiNWQxOTE2MzE0NmUwZTQzNThhNjBlOGY1N2UyMGZkNDIxMDNkY2M2ZGI0MTRlNjFjMDQyMjBjMTlmYmI2NGQxMCJ9"

@Suite(.serialized) struct OwnerPracticeDeletionV2CodecTests {
    private let commandDomain = "PSLOwnerPracticeDelete2"
    private let acknowledgmentDomain = "PSLOwnerPracticeDeleteAck2"
    private let operation = o6ID(971_000)

    private func canonical(_ object: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    }
    private func envelope(_ body: [String: Any], domain: String) throws -> Data {
        let payload = try canonical(body)
        let digest = SHA256.hash(data: Data((domain + "\n").utf8) + payload)
            .map { String(format: "%02x", $0) }.joined()
        return try canonical(["body": body, "sha256": digest])
    }
    private func unpackedBody(_ bytes: Data) throws -> [String: Any] {
        let envelope = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        return try #require(envelope["body"] as? [String: Any])
    }
    private func sorted(_ ids: [UUID]) -> [UUID] { ids.sorted { $0.uuidString < $1.uuidString } }
    private func packed(_ ids: [UUID]) -> Data {
        // Deliberately independent of uuid_t/native integer endianness.
        Data(ids.flatMap { id -> [UInt8] in
            let hex = Array(id.uuidString.replacingOccurrences(of: "-", with: ""))
            return stride(from: 0, to: hex.count, by: 2).map {
                UInt8(String(hex[$0...($0 + 1)]), radix: 16)!
            }
        })
    }
    private func highOctetIDs(_ count: Int) -> [UUID] {
        (0..<count).map { UUID(uuidString: String(format: "FFFFFFFF-FFFF-FFFF-FFFF-%012X", $0))! }
    }
    private func commandBody(_ ids: [UUID], operation: UUID? = nil) -> [String: Any] {
        ["schemaVersion": 2, "operationID": (operation ?? self.operation).uuidString,
         "ownerID": o6Owner.uuidString, "phoneInstallationEpoch": o6Phone.uuidString,
         "watchInstallationEpoch": o6Watch.uuidString, "practiceID": o6Practice.uuidString,
         "recordingIDBytes": packed(sorted(ids)).base64EncodedString(), "requester": "phone"]
    }
    private func commandBytes(_ ids: [UUID], operation: UUID? = nil) throws -> Data {
        try envelope(commandBody(ids, operation: operation), domain: commandDomain)
    }
    private func acknowledgmentBody(_ command: Data, extras: [UUID]) -> [String: Any] {
        ["schemaVersion": 2, "commandBytes": command.base64EncodedString(), "device": "watch",
         "additionalRecordingIDBytes": packed(sorted(extras)).base64EncodedString()]
    }
    private func acknowledgmentBytes(_ command: Data, extras: [UUID]) throws -> Data {
        try envelope(acknowledgmentBody(command, extras: extras), domain: acknowledgmentDomain)
    }

    @Test func frozenV1CommandAndAcknowledgmentBytesRemainExact() throws {
        let commandBytes = try #require(Data(base64Encoded: deletionV1GoldenCommand))
        let acknowledgmentBytes = try #require(Data(base64Encoded: deletionV1GoldenAcknowledgment))
        let command = try OwnerPracticeDeletionCommand(operationID: o6ID(970_001), authority: o6Authority(),
            practiceID: o6Practice, recordingIDs: [o6ID(970_002)], revisions: [], requester: .phone)
        let acknowledgment = try OwnerPracticeDeletionAcknowledgment(command: command, device: .watch)
        #expect(try command.encoded() == commandBytes)
        #expect(try acknowledgment.encoded() == acknowledgmentBytes)
        #expect(try OwnerPracticeDeletionCommand.decode(commandBytes) == command)
        #expect(try OwnerPracticeDeletionAcknowledgment.decode(acknowledgmentBytes) == acknowledgment)
    }

    @Test func v1TwentyIDAndNestedAcknowledgmentCapacityRemainUnchanged() throws {
        let owner = try o6Authority(), ids = highOctetIDs(21)
        let twenty = try OwnerPracticeDeletionCommand(operationID: operation, authority: owner,
            practiceID: o6Practice, recordingIDs: Array(ids.prefix(20)), revisions: [], requester: .phone)
        #expect(twenty.recordingIDs.count == 20)
        #expect(throws: (any Error).self) {
            _ = try OwnerPracticeDeletionCommand(operationID: operation, authority: owner,
                practiceID: o6Practice, recordingIDs: ids, revisions: [], requester: .phone)
        }
        let temporary = try RecordingDirectoryFixture()
        let source = try O8Fixture(o8Directory(temporary.root, "source"), count: 20,
            heartRate: false, samples: false, withLabels: false)
        var receipts: [OwnerPracticeReceipt] = []
        for revision in 1...13 {
            receipts.append(try source.write("r\(revision).pslpractice", revision: Int64(revision),
                heartRate: .excludedByOwner).1)
        }
        let twelve = try OwnerPracticeDeletionCommand(operationID: operation, authority: owner,
            practiceID: o6Practice, recordingIDs: source.contexts.map(\.recordingID),
            revisions: Array(receipts.prefix(12)), requester: .phone)
        #expect(try OwnerPracticeDeletionAcknowledgment(command: twelve, device: .watch).encoded().count <= 32_768)
        #expect(throws: (any Error).self) {
            _ = try OwnerPracticeDeletionCommand(operationID: operation, authority: owner,
                practiceID: o6Practice, recordingIDs: source.contexts.map(\.recordingID),
                revisions: receipts, requester: .phone)
        }
    }

    @Test func knownRFC4122VectorHasExactNetworkByteOrder() throws {
        let id = UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF")!
        let known = Data([0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77,
                          0x88, 0x99, 0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0xff])
        #expect(packed([id]) == known)
        var body = commandBody([])
        body["recordingIDBytes"] = known.base64EncodedString()
        let bytes = try envelope(body, domain: commandDomain)
        let decoded = try OwnerPracticeDeletionCommand.decode(bytes)
        #expect(decoded.recordingIDs == [id])
        #expect(try decoded.encoded() == bytes)
    }

    @Test(arguments: [0, 1, 21, 768])
    func wholePracticeV2CanonicalSeedsRoundTripWithoutReceipts(count: Int) throws {
        let ids = highOctetIDs(count), bytes = try commandBytes(ids)
        print("STEP2A-V2-COMMAND ids=\(count) bytes=\(bytes.count)")
        #expect(bytes.count <= 32_768)
        let decoded = try OwnerPracticeDeletionCommand.decode(bytes)
        #expect(decoded.operationID == operation && decoded.ownerID == o6Owner)
        #expect(decoded.phoneInstallationEpoch == o6Phone && decoded.watchInstallationEpoch == o6Watch)
        #expect(decoded.practiceID == o6Practice && decoded.requester == .phone)
        #expect(decoded.recordingIDs == sorted(ids))
        #expect(try decoded.encoded() == bytes)
        try decoded.requireOwner(o6Authority())
        #expect(throws: (any Error).self) { _ = try decoded.revisions }
        let body = try unpackedBody(decoded.encoded())
        #expect(body["revisionBytes"] == nil && body["receiptReferences"] == nil)
    }

    @Test(arguments: [0, 1, 384, 767, 768])
    func maximumUnionAcknowledgmentSplitsRetainExactCommandWithinWireCap(senderCount: Int) throws {
        let all = highOctetIDs(768), sender = Array(all.prefix(senderCount)), extras = Array(all.dropFirst(senderCount))
        let bytes = try commandBytes(sender), ackBytes = try acknowledgmentBytes(bytes, extras: extras)
        print("STEP2A-V2-SPLIT sender=\(senderCount) additional=\(extras.count) command=\(bytes.count) ack=\(ackBytes.count)")
        #expect(bytes.count <= 32_768 && ackBytes.count <= 32_768)
        let acknowledgment = try OwnerPracticeDeletionAcknowledgment.decode(ackBytes)
        #expect(acknowledgment.device == .watch && acknowledgment.command.recordingIDs == sorted(sender))
        #expect(try acknowledgment.command.encoded() == bytes)
        #expect(try acknowledgment.encoded() == ackBytes)
        let body = try unpackedBody(acknowledgment.encoded())
        #expect(body["commandBytes"] as? String == bytes.base64EncodedString())
        #expect(body["additionalRecordingIDBytes"] as? String == packed(sorted(extras)).base64EncodedString())
    }

    @Test func emptyWholePracticeAcknowledgmentIsCanonical() throws {
        let command = try commandBytes([]), bytes = try acknowledgmentBytes(command, extras: [])
        let decoded = try OwnerPracticeDeletionAcknowledgment.decode(bytes)
        #expect(decoded.command.recordingIDs.isEmpty && decoded.device == .watch)
        #expect(try decoded.encoded() == bytes)
    }

    @Test(arguments: ["769", "duplicate", "unsorted", "oneByte", "fifteenBytes", "seventeenBytes",
                      "unknownVersion", "wrongDomain", "sameEpoch", "requester", "extraField", "badHash", "trailing", "duplicateKey"])
    func unsupportedOrMalformedCommandsFailClosed(mode: String) throws {
        let ids = highOctetIDs(2)
        var body = commandBody(ids), domain = commandDomain
        switch mode {
        case "769": body["recordingIDBytes"] = packed(highOctetIDs(769)).base64EncodedString()
        case "duplicate": body["recordingIDBytes"] = packed([ids[0], ids[0]]).base64EncodedString()
        case "unsorted": body["recordingIDBytes"] = packed(Array(ids.reversed())).base64EncodedString()
        case "oneByte": body["recordingIDBytes"] = Data([1]).base64EncodedString()
        case "fifteenBytes": body["recordingIDBytes"] = Data(repeating: 1, count: 15).base64EncodedString()
        case "seventeenBytes": body["recordingIDBytes"] = Data(repeating: 1, count: 17).base64EncodedString()
        case "unknownVersion": body["schemaVersion"] = 3
        case "wrongDomain": domain = "PSLOwnerPracticeDelete1"
        case "sameEpoch": body["watchInstallationEpoch"] = o6Phone.uuidString
        case "requester": body["requester"] = "other"
        case "extraField": body["revisionBytes"] = [] as [String]
        default: break
        }
        var bytes = try envelope(body, domain: domain)
        if mode == "trailing" { bytes.append(0) }
        if mode == "duplicateKey" {
            bytes = Data(String(decoding: bytes, as: UTF8.self)
                .replacingOccurrences(of: "\"schemaVersion\":2", with: "\"schemaVersion\":2,\"schemaVersion\":2").utf8)
        }
        if mode == "badHash" {
            bytes = try canonical(["body": body, "sha256": String(repeating: "0", count: 64)])
        }
        #expect(throws: (any Error).self) { _ = try OwnerPracticeDeletionCommand.decode(bytes) }
    }

    @Test(arguments: ["union769", "overlap", "duplicate", "unsorted", "truncated", "extraField",
                      "unknownVersion", "wrongDomain", "wrongDevice", "v2ContainsV1", "v1ContainsV2"])
    func malformedAcknowledgmentsAndCrossVersionNestingFailClosed(mode: String) throws {
        let ids = highOctetIDs(769)
        var command = try commandBytes([ids[0]])
        if mode == "v2ContainsV1" { command = try #require(Data(base64Encoded: deletionV1GoldenCommand)) }
        var body = acknowledgmentBody(command, extras: [ids[1], ids[2]]), domain = acknowledgmentDomain
        switch mode {
        case "union769": body["additionalRecordingIDBytes"] = packed(Array(ids.dropFirst())).base64EncodedString()
        case "overlap": body["additionalRecordingIDBytes"] = packed([ids[0]]).base64EncodedString()
        case "duplicate": body["additionalRecordingIDBytes"] = packed([ids[1], ids[1]]).base64EncodedString()
        case "unsorted": body["additionalRecordingIDBytes"] = packed([ids[2], ids[1]]).base64EncodedString()
        case "truncated": body["additionalRecordingIDBytes"] = Data([1]).base64EncodedString()
        case "extraField": body["recordingIDs"] = [] as [String]
        case "unknownVersion": body["schemaVersion"] = 3
        case "wrongDomain": domain = "PSLOwnerPracticeDeleteAck1"
        case "wrongDevice": body["device"] = "other"
        case "v1ContainsV2":
            body = ["schemaVersion": 1, "commandBytes": command.base64EncodedString(), "device": "watch"]
            domain = "PSLOwnerPracticeDeleteAck1"
        default: break
        }
        let bytes = try envelope(body, domain: domain)
        #expect(throws: (any Error).self) { _ = try OwnerPracticeDeletionAcknowledgment.decode(bytes) }
    }

    @Test(arguments: ["ownerID", "phoneInstallationEpoch", "watchInstallationEpoch"])
    func decodedV2ScopeCannotClaimAnotherCurrentOwner(field: String) throws {
        var body = commandBody([]); body[field] = o6ID(972_000).uuidString
        let decoded = try OwnerPracticeDeletionCommand.decode(envelope(body, domain: commandDomain))
        #expect(throws: (any Error).self) { try decoded.requireOwner(o6Authority()) }
    }

    @Test func v2CannotEnterLegacyPerformBeforeAnyFaultOrStorageMutation() throws {
        let f = try VideoMotionG1Fixture()
        let command = try OwnerPracticeDeletionCommand.decode(commandBytes([f.binding.recordingID]))
        let before = try f.files(f.phoneBase)
        var enteredLegacyBoundary = false
        #expect(throws: (any Error).self) {
            _ = try OwnerPracticeDeletion.perform(command: command, base: f.phoneBase, device: .phone,
                channel: f.phone, fault: { _ in enteredLegacyBoundary = true })
        }
        #expect(!enteredLegacyBoundary)
        #expect(try f.files(f.phoneBase) == before)
        #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: f.binding.practiceID) == nil)
    }

    @Test func v2CannotAcknowledgeOrResumeThroughAV1Intent() throws {
        let f = try VideoMotionG1Fixture(), original = try f.command()
        _ = try f.delete(original)
        let v2 = try commandBytes(original.recordingIDs, operation: original.operationID)
        let acknowledgment = try OwnerPracticeDeletionAcknowledgment.decode(acknowledgmentBytes(v2, extras: []))
        let before = try f.files(f.phoneBase)
        #expect(throws: (any Error).self) {
            try OwnerPracticeDeletion.acknowledge(acknowledgment, base: f.phoneBase, device: .phone)
        }
        #expect(try f.files(f.phoneBase) == before)
        #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: original.practiceID)?.peerComplete == false)
        let path = f.phoneBase.appendingPathComponent(OwnerPracticeDeletion.directoryName)
            .appendingPathComponent(original.practiceID.uuidString.lowercased() + ".json")
        var body = try unpackedBody(Data(contentsOf: path))
        body["commandBytes"] = v2.base64EncodedString()
        let forbidden = try envelope(body, domain: "PSLOwnerDeletionIntent1")
        try forbidden.write(to: path)
        #expect(throws: (any Error).self) { _ = try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: original.practiceID) }
        #expect(throws: (any Error).self) { _ = try OwnerPracticeDeletion.pending(base: f.phoneBase) }
        #expect(try Data(contentsOf: path) == forbidden)
    }

    @Test(arguments: [0, 1, 21, 768])
    func publicWholePracticeFactoryMatchesIndependentWireAndAccessors(count: Int) throws {
        let ids = count == 1 ? [UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF")!] : highOctetIDs(count)
        let command = try OwnerPracticeDeletionCommand.wholePractice(operationID: operation, authority: o6Authority(),
            practiceID: o6Practice, recordingIDs: Array(ids.reversed()), requester: .phone)
        #expect(OwnerPracticeDeletionCommand.maximumWholePracticeRecordingIDs == 768)
        #expect(command.schemaVersion == 2 && command.recordingIDs == sorted(ids))
        #expect(try command.encoded() == commandBytes(ids))
        #expect(try OwnerPracticeDeletionCommand.decode(command.encoded()) == command)
        #expect(throws: (any Error).self) { _ = try command.revisions }
    }

    @Test(arguments: [0, 1, 384, 767, 768])
    func publicAcknowledgmentFactoryMatchesIndependentDeltasAndEffectiveIDs(senderCount: Int) throws {
        let all = highOctetIDs(768), sender = Array(all.prefix(senderCount)), extras = Array(all.dropFirst(senderCount))
        let command = try OwnerPracticeDeletionCommand.wholePractice(operationID: operation, authority: o6Authority(),
            practiceID: o6Practice, recordingIDs: sender, requester: .phone)
        let acknowledgment = try OwnerPracticeDeletionAcknowledgment(command: command, device: .watch,
            additionalRecordingIDs: Array(extras.reversed()))
        #expect(acknowledgment.additionalRecordingIDs == sorted(extras))
        #expect(acknowledgment.effectiveRecordingIDs == sorted(all))
        #expect(try acknowledgment.encoded() == acknowledgmentBytes(commandBytes(sender), extras: extras))
        #expect(try OwnerPracticeDeletionAcknowledgment.decode(acknowledgment.encoded()) == acknowledgment)
    }

    @Test func publicFactoriesRejectCapacityOverlapDuplicatesAndV1Extras() throws {
        let all = highOctetIDs(769), owner = try o6Authority()
        for ids in [all, [all[0], all[0]]] {
            #expect(throws: (any Error).self) {
                _ = try OwnerPracticeDeletionCommand.wholePractice(operationID: operation, authority: owner,
                    practiceID: o6Practice, recordingIDs: ids, requester: .phone)
            }
        }
        let command = try OwnerPracticeDeletionCommand.wholePractice(operationID: operation, authority: owner,
            practiceID: o6Practice, recordingIDs: [all[0]], requester: .phone)
        for extras in [[all[0]], [all[1], all[1]], Array(all.dropFirst())] {
            #expect(throws: (any Error).self) {
                _ = try OwnerPracticeDeletionAcknowledgment(command: command, device: .watch, additionalRecordingIDs: extras)
            }
        }
        let legacy = try OwnerPracticeDeletionCommand(operationID: operation, authority: owner,
            practiceID: o6Practice, recordingIDs: [all[0]], revisions: [], requester: .phone)
        let legacyAck = try OwnerPracticeDeletionAcknowledgment(command: legacy, device: .watch)
        #expect(legacy.schemaVersion == 1 && legacyAck.additionalRecordingIDs.isEmpty)
        #expect(legacyAck.effectiveRecordingIDs == legacy.recordingIDs)
        #expect(throws: (any Error).self) {
            _ = try OwnerPracticeDeletionAcknowledgment(command: legacy, device: .watch, additionalRecordingIDs: [all[1]])
        }
    }
}
