import Foundation
import Testing
@testable import PadelCore

private enum C1AckResumeStop: Error { case boundary }

@Suite(.serialized) struct OwnerPracticeDeletionV2ReceiptAckResumeTests {
    @Test func durableAcknowledgmentRemovalKeepsReceiptAndNotesValidForExactResume() throws {
        let f = try VideoMotionG1Fixture(); _ = try f.addRaw()
        let sourceNotes = try SessionAnnotationsStore(root: f.watchPaths.notesRoot)
        let observed = try sourceNotes.loadTimeline(recordingID: f.binding.recordingID)
        let timeline = try #require(observed), rawArchive = f.temporary.root.appendingPathComponent("ack-resume.pslrecording")
        _ = try RecordingArchive.write(recordingID: f.binding.recordingID, rawRoot: f.watchPaths.rawRoot,
            timeline: timeline, destination: rawArchive)
        let receipt = try RecordingArchive.importBundle(from: rawArchive, rawRoot: f.phonePaths.rawRoot, notesRoot: f.phonePaths.notesRoot)
        let notes = try SessionAnnotationsStore(root: f.phonePaths.notesRoot)
        let acknowledgment = RecordingReceiptAcknowledgment(recordingID: receipt.recordingID, digest: receipt.bundleSHA256, delivered: true)
        try notes.save(RecordingJSON.encode(acknowledgment, limit: 4096), name: "receipt-ack.json", id: receipt.recordingID)
        let directory = f.phonePaths.notesRoot.appendingPathComponent(receipt.recordingID.uuidString)
        var remaining = try f.files(directory); remaining.removeValue(forKey: "receipt-ack.json")
        let receipts = f.phoneBase.appendingPathComponent(OwnerPracticeReceiptStore.directoryName)
        let retainedReceipts = try f.files(receipts)
        let command = try OwnerPracticeDeletion.makeWholePracticeCommand(base: f.phoneBase, authority: f.authority,
            practiceID: o6Practice, requester: .phone)
        let connection = RecordingConnectivity(paths: f.phonePaths, backgroundStateProvider: nil, backgroundTimeout: 5)
        var reached = false
        #expect(throws: C1AckResumeStop.boundary) {
            _ = try OwnerPracticeDeletion.performWholePractice(command: command, base: f.phoneBase, device: .phone,
                channel: f.phone, connectivity: connection, fault: { stage in
                    if stage == .receiptAcknowledgmentRemoved {
                        reached = true
                        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("receipt-ack.json").path))
                        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("receipt.json").path))
                        #expect(try f.files(directory) == remaining)
                        throw C1AckResumeStop.boundary
                    }
                })
        }
        #expect(reached)
        #expect(try f.files(directory) == remaining && f.files(receipts) == retainedReceipts)
        let observedStatus = try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: o6Practice)
        let pending = try #require(observedStatus)
        #expect(pending.command == command && !pending.localComplete)
        let restarted = RecordingConnectivity(paths: f.phonePaths, backgroundStateProvider: nil, backgroundTimeout: 5)
        _ = try OwnerPracticeDeletion.performWholePractice(command: command, base: f.phoneBase, device: .phone,
            channel: f.phone, connectivity: restarted)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        #expect(!FileManager.default.fileExists(atPath: f.phonePaths.rawRoot.appendingPathComponent(receipt.recordingID.uuidString).path))
        #expect(try OwnerPracticeTransferInventory.snapshots(base: f.phoneBase).isEmpty)
        #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: o6Practice)?.localComplete == true)
    }
}
