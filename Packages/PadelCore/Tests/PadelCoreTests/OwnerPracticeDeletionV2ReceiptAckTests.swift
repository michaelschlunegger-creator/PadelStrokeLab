import Foundation
import Testing
@testable import PadelCore

private func c1AckImport(_ f: VideoMotionG1Fixture) throws -> RecordingArchiveReceipt {
    _ = try f.addRaw()
    let store = try SessionAnnotationsStore(root: f.watchPaths.notesRoot)
    let observed = try store.loadTimeline(recordingID: f.binding.recordingID)
    let timeline = try #require(observed), archive = f.temporary.root.appendingPathComponent("raw-with-ack.pslrecording")
    _ = try RecordingArchive.write(recordingID: f.binding.recordingID, rawRoot: f.watchPaths.rawRoot,
        timeline: timeline, destination: archive)
    return try RecordingArchive.importBundle(from: archive, rawRoot: f.phonePaths.rawRoot, notesRoot: f.phonePaths.notesRoot)
}

@Suite(.serialized) struct OwnerPracticeDeletionV2ReceiptAckTests {
    @Test(arguments: [false, true])
    func validPendingAndDeliveredRawReceiptAcknowledgmentsAreOwnedNotes(delivered: Bool) throws {
        let f = try VideoMotionG1Fixture(), receipt = try c1AckImport(f)
        let notes = try SessionAnnotationsStore(root: f.phonePaths.notesRoot)
        // The exact model/path written by enqueueAcknowledgment and user-info
        // completion. This host test makes no native transport-delivery claim.
        let ack = RecordingReceiptAcknowledgment(recordingID: receipt.recordingID,
            digest: receipt.bundleSHA256, delivered: delivered)
        try notes.save(RecordingJSON.encode(ack, limit: 4096), name: "receipt-ack.json", id: receipt.recordingID)
        let command = try OwnerPracticeDeletion.makeWholePracticeCommand(base: f.phoneBase, authority: f.authority,
            practiceID: o6Practice, requester: .phone)
        let connection = RecordingConnectivity(paths: f.phonePaths, backgroundStateProvider: nil, backgroundTimeout: 5)
        _ = try OwnerPracticeDeletion.performWholePractice(command: command, base: f.phoneBase, device: .phone,
            channel: f.phone, connectivity: connection)
        #expect(!FileManager.default.fileExists(atPath: f.phonePaths.notesRoot.appendingPathComponent(receipt.recordingID.uuidString).path))
        #expect(!FileManager.default.fileExists(atPath: f.phonePaths.rawRoot.appendingPathComponent(receipt.recordingID.uuidString).path))
        #expect(FileManager.default.fileExists(atPath: f.phonePaths.notesRoot.appendingPathComponent(".transactions")
            .appendingPathComponent(receipt.recordingID.uuidString + ".deleted.json").path))
        #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: o6Practice)?.localComplete == true)
    }

    @Test(arguments: ["malformed", "wrongID", "wrongDigest", "missingReceipt", "unknownFile"])
    func untrustedReceiptAcknowledgmentNeverAuthorizesPartialRemoval(mutation: String) throws {
        let f = try VideoMotionG1Fixture(), receipt = try c1AckImport(f)
        let notes = try SessionAnnotationsStore(root: f.phonePaths.notesRoot)
        let wrongDigest = String(repeating: "a", count: 64)
        #expect(wrongDigest != receipt.bundleSHA256)
        let ack = RecordingReceiptAcknowledgment(recordingID: mutation == "wrongID" ? o6ID(989_001) : receipt.recordingID,
            digest: mutation == "wrongDigest" ? wrongDigest : receipt.bundleSHA256, delivered: false)
        let bytes: Data
        if mutation == "malformed" { bytes = Data("{".utf8) }
        else { bytes = try RecordingJSON.encode(ack, limit: 4096) }
        try notes.save(bytes, name: "receipt-ack.json", id: receipt.recordingID)
        let directory = f.phonePaths.notesRoot.appendingPathComponent(receipt.recordingID.uuidString)
        if mutation == "missingReceipt" { try FileManager.default.removeItem(at: directory.appendingPathComponent("receipt.json")) }
        if mutation == "unknownFile" { try Data("{}".utf8).write(to: directory.appendingPathComponent("unknown.json")) }
        let command = try OwnerPracticeDeletion.makeWholePracticeCommand(base: f.phoneBase, authority: f.authority,
            practiceID: o6Practice, requester: .phone)
        let rawBefore = try f.files(f.phonePaths.rawRoot), notesBefore = try f.files(f.phonePaths.notesRoot)
        let videoBefore = try f.files(f.session())
        let receiptDirectory = f.phoneBase.appendingPathComponent(OwnerPracticeReceiptStore.directoryName)
        let receiptsBefore = try f.files(receiptDirectory)
        let connection = RecordingConnectivity(paths: f.phonePaths, backgroundStateProvider: nil, backgroundTimeout: 5)
        #expect(throws: (any Error).self) {
            _ = try OwnerPracticeDeletion.performWholePractice(command: command, base: f.phoneBase, device: .phone,
                channel: f.phone, connectivity: connection)
        }
        #expect(try f.files(f.phonePaths.rawRoot) == rawBefore && f.files(f.phonePaths.notesRoot) == notesBefore)
        #expect(try f.files(f.session()) == videoBefore && f.files(receiptDirectory) == receiptsBefore)
        #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: o6Practice) == nil)
        #expect(!FileManager.default.fileExists(atPath: f.phonePaths.notesRoot.appendingPathComponent(".transactions")
            .appendingPathComponent(receipt.recordingID.uuidString + ".deleted.json").path))
    }
}
