import Foundation
import Testing
@testable import PadelCore

@Suite(.serialized) struct VideoMotionRecordingEvidenceTests {
    @Test func neverBootstrapsAndChecksBusyOrInconsistentStorage() throws {
        let empty = try RecordingDirectoryFixture()
        let id = UUID()
        let initial = try nsbNames(empty.root)
        #expect(VideoMotionStore.retainedRecordingEvidence(base: empty.root, recordingID: id) == .absent)
        let after = try nsbNames(empty.root)
        #expect(initial == after)
        let f = try VideoMotionG1Fixture()
        let store = try VideoMotionStore(base: f.phoneBase)
        #expect(VideoMotionStore.retainedRecordingEvidence(base: f.phoneBase, recordingID: id) == .indeterminate)
        store.close()
        #expect(VideoMotionStore.retainedRecordingEvidence(base: f.phoneBase, recordingID: id) == .absent)
        #expect(VideoMotionStore.retainedRecordingEvidence(base: f.phoneBase, recordingID: f.binding.recordingID) == .present)
        try FileManager.default.removeItem(at: f.phoneBase.appendingPathComponent(".VideoMotion-v1"))
        let before = try nsbTree(f.phoneBase)
        #expect(VideoMotionStore.retainedRecordingEvidence(base: f.phoneBase, recordingID: id) == .indeterminate)
        let final = try nsbTree(f.phoneBase)
        #expect(before == final)
    }

    @Test(arguments: ["pending", "used", "reserved", "missing", "corrupt"])
    func retainedEvidenceNeverConfusesUnresolvedWitnessWithAbsence(kind: String) throws {
        let f = try VideoMotionG1Fixture(), base = f.phoneBase, id = f.binding.recordingID
        let root = base.appendingPathComponent(VideoMotionStore.directoryName)
        let witness = root.appendingPathComponent(".used-" + f.binding.sessionID.uuidString.lowercased())
        if kind == "corrupt" {
            try Data([0]).write(to: f.session().appendingPathComponent("revision-000001.json"))
        } else {
            if kind != "missing" { try FileManager.default.removeItem(at: f.session()) }
            if kind != "reserved" {
                try FileManager.default.removeItem(at: root.appendingPathComponent("recording-" + id.uuidString.lowercased()))
            }
            if kind == "pending" { try Data("pending\n".utf8).write(to: witness) }
        }
        let before = try nsbTree(base)
        let result = VideoMotionStore.retainedRecordingEvidence(base: base, recordingID: id)
        #expect(result == (kind == "reserved" ? .present : .indeterminate))
        #expect(VideoMotionStore.retainedRecordingEvidence(base: base, recordingID: UUID()) == .indeterminate)
        let after = try nsbTree(base)
        #expect(before == after)
    }

    @Test func renamedReservationCannotHideOneMemberOfADeletedPractice() throws {
        let f = try VideoMotionG1Fixture(), base = f.phoneBase, other = UUID()
        let command = try OwnerPracticeDeletionCommand.wholePractice(operationID: UUID(), authority: f.authority,
            practiceID: f.binding.practiceID, recordingIDs: [other], requester: .watch)
        let connection = RecordingConnectivity(paths: f.phonePaths, backgroundStateProvider: nil, backgroundTimeout: 5)
        let ack = try OwnerPracticeDeletion.performWholePractice(command: command, base: base, device: .phone,
            channel: f.phone, connectivity: connection)
        try #require(Set(ack.effectiveRecordingIDs) == Set([other, f.binding.recordingID]))
        let folder = base.appendingPathComponent(VideoMotionStore.directoryName)
        try FileManager.default.moveItem(at: folder.appendingPathComponent("recording-" + f.binding.recordingID.uuidString.lowercased()),
            to: folder.appendingPathComponent("recording-" + other.uuidString.lowercased()))
        let before = try nsbTree(base)
        #expect(VideoMotionStore.retainedRecordingEvidence(base: base, recordingID: f.binding.recordingID) == .indeterminate)
        let after = try nsbTree(base)
        #expect(before == after)
    }

    @Test func missingBothRetiredNamesDoesNotEraseHistoricalOwnership() throws {
        let f = try VideoMotionG1Fixture()
        _ = try f.delete(f.command())
        let root = f.phoneBase.appendingPathComponent(VideoMotionStore.directoryName)
        try FileManager.default.removeItem(at: root.appendingPathComponent(".used-" + f.binding.sessionID.uuidString.lowercased()))
        try FileManager.default.removeItem(at: root.appendingPathComponent("recording-" + f.binding.recordingID.uuidString.lowercased()))
        let before = try nsbTree(f.phoneBase)
        #expect(VideoMotionStore.retainedRecordingEvidence(base: f.phoneBase, recordingID: f.binding.recordingID) == .indeterminate)
        let after = try nsbTree(f.phoneBase)
        #expect(before == after)
        try FileManager.default.moveItem(at: f.phoneBase.appendingPathComponent(OwnerPracticeDeletion.directoryName),
            to: f.temporary.root.appendingPathComponent("missing-ledger"))
        let remaining = try nsbTree(f.phoneBase)
        #expect(VideoMotionStore.retainedRecordingEvidence(base: f.phoneBase, recordingID: f.binding.recordingID) == .indeterminate)
        let reread = try nsbTree(f.phoneBase)
        #expect(remaining == reread)
    }

    @Test(arguments: [1, 2])
    func completedDeletionCanExplainAnUnrelatedReservationOnlyWhileProven(version: Int) throws {
        let f = try VideoMotionG1Fixture(), base = f.phoneBase, other = UUID()
        if version == 1 { _ = try f.delete(f.command()) }
        else {
            let command = try OwnerPracticeDeletion.makeWholePracticeCommand(base: base, authority: f.authority,
                practiceID: f.binding.practiceID, requester: .phone)
            let connection = RecordingConnectivity(paths: f.phonePaths, backgroundStateProvider: nil, backgroundTimeout: 5)
            _ = try OwnerPracticeDeletion.performWholePractice(command: command, base: base, device: .phone,
                channel: f.phone, connectivity: connection)
        }
        let before = try nsbTree(base)
        #expect(VideoMotionStore.retainedRecordingEvidence(base: base, recordingID: f.binding.recordingID) == .present)
        #expect(VideoMotionStore.retainedRecordingEvidence(base: base, recordingID: other) == .absent)
        let after = try nsbTree(base)
        #expect(after == before)
        let ledger = base.appendingPathComponent("OwnerPracticeDeletionOperations-v" + String(version))
        let moved = f.temporary.root.appendingPathComponent("private-ledger")
        try FileManager.default.moveItem(at: ledger, to: moved)
        let snapshot = try nsbTree(base)
        #expect(VideoMotionStore.retainedRecordingEvidence(base: base, recordingID: other) == .indeterminate)
        let final = try nsbTree(base)
        #expect(snapshot == final && !FileManager.default.fileExists(atPath: ledger.path))
    }
}
