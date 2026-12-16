import Foundation
import Testing
@testable import PadelCore

// C1 typed production contract. The independently assembled widest legal shape
// must round-trip through the exact codec used by the durable v2 ledger.
@Suite struct OwnerPracticeDeletionV2IntentContractTests {
    private struct Node: Codable { let device: Int64, inode: UInt64 }
    private struct Target: Codable {
        let path: [String], node: Node, directory: Bool, preserve: Bool
    }
    private struct MetadataProof: Codable { let recordingID: UUID, metadataSHA256: String }
    private struct TelemetryProof: Codable {
        let schemaVersion: Int
        let operationID: UUID, practiceID: UUID, ownerID: UUID
        let phoneInstallationEpoch: UUID, watchInstallationEpoch: UUID
        let base: Node, telemetryNamespace: Node, directory: Node, witness: Node
        let rootDigest: String, witnessDigest: String, headerDigest: String
        let completed: Bool
    }
    private struct Intent: Codable {
        let schemaVersion: Int, commandBytes: Data, device: OwnerPracticeDevice
        let effectiveRecordingIDs: [UUID], rawMetadataProofs: [MetadataProof], targets: [Target]
        let telemetry: Bool, telemetryProofBytes: Data?
        let localComplete: Bool, peerComplete: Bool
    }
    private let limit = 10 * 1024 * 1024
    private func id(_ ordinal: Int) -> UUID {
        UUID(uuidString: String(format: "FFFFFFFF-FFFF-FFFF-FFFF-%012X", ordinal))!
    }
    private func target(_ path: [String], directory: Bool = true, preserve: Bool = false) -> Target {
        Target(path: path, node: Node(device: .min, inode: .max), directory: directory, preserve: preserve)
    }

    @Test func fullProposedIntentUsesActualCanonicalEncoderWithEscapedNamesAndMaximumWitnesses() throws {
        let ids = (0..<768).map(id), practice = o6Practice.uuidString.lowercased()
        let command = try OwnerPracticeDeletionCommand.wholePractice(operationID: o6ID(984_000),
            authority: o6Authority(), practiceID: o6Practice, recordingIDs: ids, requester: .phone)
        var targets: [Target] = []
        for index in 0..<512 {
            targets.append(target([OwnerPracticeStore.directoryName, "contexts", ids[index].uuidString], preserve: true))
        }
        for index in 0..<256 {
            targets.append(target([VideoMotionStore.directoryName, id(1_000 + index).uuidString.lowercased()]))
            targets.append(target([OwnerPracticeReceiptStore.directoryName,
                practice + "-r" + String(Int64.max - Int64(index))]))
        }
        for index in 0..<4096 {
            let recording = ids[index % ids.count].uuidString
            let stage = ".incoming-" + recording + "-" + id(2_000 + index).uuidString
            // The parent is a separate persisted witness, checked again before
            // touching its child and removed only after verified empty.
            targets.append(target(["Recordings", "raw", stage]))
            targets.append(target(["Recordings", "raw", stage, recording]))
        }
        for recording in ids { targets.append(target(["Recordings", "notes", recording.uuidString])) }
        // Every byte requires six JSON bytes; three base16 digits give4096 names.
        // Short-escape controls (8,9,10,12,13) and NUL are excluded.
        let controls: [UInt8] = [1,2,3,4,5,6,7,11,14,15,16,17,18,19,20,21]
        for area in ["inbox", "outbox"] {
            for index in 0..<4096 {
                let suffix = [index / 256, (index / 16) % 16, index % 16]
                    .map { String(UnicodeScalar(controls[$0])) }.joined()
                let name = String(repeating: "\u{1}", count: 125) + suffix
                try AnnotationFiles.safeName(name)
                #expect(name.utf8.count == 128)
                let jsonName = try JSONEncoder().encode(name)
                #expect(jsonName.count == 2 + 128 * 6)
                targets.append(target(["Recordings", area, name], directory: false))
            }
        }
        targets.sort { $0.path.joined(separator: "/") < $1.path.joined(separator: "/") }
        #expect(targets.count == 18_176)
        #expect(Set(targets.map { $0.path.joined(separator: "/") }).count == targets.count)
        let witness = Node(device: .min, inode: .max), digest = String(repeating: "f", count: 64)
        let proof = TelemetryProof(schemaVersion: 1, operationID: command.operationID,
            practiceID: command.practiceID, ownerID: command.ownerID,
            phoneInstallationEpoch: command.phoneInstallationEpoch, watchInstallationEpoch: command.watchInstallationEpoch,
            base: witness, telemetryNamespace: witness, directory: witness, witness: witness,
            rootDigest: digest, witnessDigest: digest, headerDigest: digest, completed: false)
        let proofBytes = try OwnerCanonical.encode(proof, domain: "PSLOwnerPracticeDeletion1", limit: 4096)
        let value = Intent(schemaVersion: 2, commandBytes: try command.encoded(), device: .phone,
            effectiveRecordingIDs: ids, rawMetadataProofs: ids.map {
                MetadataProof(recordingID: $0, metadataSHA256: String(repeating: "f", count: 64))
            }, targets: targets, telemetry: true, telemetryProofBytes: proofBytes, localComplete: false, peerComplete: false)
        let encoded = try OwnerCanonical.encode(value, domain: "PSLOwnerDeletionIntent2", limit: limit)
        print("STEP2C1-INTENT maximumTargets=\(targets.count) effectiveIDs=\(ids.count) command=\(try command.encoded().count) proof=\(proofBytes.count) intent=\(encoded.count) cap=\(limit)")
        #expect(encoded.count <= limit)
        let decoded: Intent = try OwnerCanonical.decode(encoded, domain: "PSLOwnerDeletionIntent2", limit: limit)
        #expect(decoded.targets.count == 18_176 && decoded.effectiveRecordingIDs == ids)
        #expect(decoded.rawMetadataProofs.count == 768 && decoded.commandBytes == value.commandBytes)
        #expect(decoded.telemetryProofBytes == proofBytes)
        let production = try OwnerPracticeDeletion.WholePracticeIntent.decode(encoded)
        let reencoded = try production.encoded()
        #expect(reencoded == encoded)
        #expect(OwnerPracticeDeletion.WholePracticeIntent.maximumBytes == limit)
        let tooManyTargets = Intent(schemaVersion: 2, commandBytes: value.commandBytes, device: value.device,
            effectiveRecordingIDs: ids, rawMetadataProofs: value.rawMetadataProofs,
            targets: targets + [target(["Recordings", "outbox", "extra"], directory: false)],
            telemetry: true, telemetryProofBytes: proofBytes, localComplete: false, peerComplete: false)
        let excess = try OwnerCanonical.encode(tooManyTargets, domain: "PSLOwnerDeletionIntent2", limit: limit)
        #expect(throws: (any Error).self) { _ = try OwnerPracticeDeletion.WholePracticeIntent.decode(excess) }
        #expect(throws: (any Error).self) {
            _ = try OwnerPracticeDeletion.WholePracticeIntent.decode(Data(repeating: 0, count: limit + 1))
        }
    }
}
