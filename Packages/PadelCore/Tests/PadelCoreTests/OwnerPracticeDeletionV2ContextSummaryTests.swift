import Darwin
import Foundation
import Testing
@testable import PadelCore

@Suite(.serialized) struct OwnerPracticeDeletionV2ContextSummaryTests {
    @Test func receiptDenialReleasesStageAndDeletionStillCleansInterruptedRename() throws {
        let f = try VideoMotionG1Fixture(); _ = try f.addRaw()
        let command = try OwnerPracticeDeletion.makeWholePracticeCommand(base: f.phoneBase, authority: f.authority,
            practiceID: o6Practice, requester: .phone)
        let connection = RecordingConnectivity(paths: f.phonePaths, backgroundStateProvider: nil, backgroundTimeout: 5)
        let notes = try SessionAnnotationsStore(root: f.watchPaths.notesRoot)
        let observed = try notes.loadTimeline(recordingID: f.binding.recordingID)
        let timeline = try #require(observed), rawBundle = f.temporary.root.appendingPathComponent("denied.pslrecording")
        _ = try RecordingArchive.write(recordingID: f.binding.recordingID, rawRoot: f.watchPaths.rawRoot,
            timeline: timeline, destination: rawBundle)
        #expect(throws: (any Error).self) {
            _ = try RecordingArchive.importBundle(from: rawBundle, rawRoot: f.phonePaths.rawRoot, notesRoot: f.phonePaths.notesRoot,
                beforeWrite: { try connection.requireRecordingNotDeleted(f.binding.recordingID) }, beforeReceipt: {
                    _ = try connection.beginWholePracticeDeletion(command, effectiveRecordingIDs: command.recordingIDs)
                    try connection.requireRecordingNotDeleted(f.binding.recordingID)
                })
        }
        // The current importer releases its slot before the receipt boundary.
        // Verify this separately from the crash window just after raw rename.
        let root = f.phonePaths.rawRoot
        let retained = try FileManager.default.contentsOfDirectory(atPath: root.path)
        try #require(retained.contains(f.binding.recordingID.uuidString))
        #expect(!retained.contains { $0.hasPrefix(".incoming-") })
        #expect(!FileManager.default.fileExists(atPath: f.phonePaths.notesRoot
            .appendingPathComponent(f.binding.recordingID.uuidString).appendingPathComponent("receipt.json").path))
        #expect(throws: (any Error).self) { try connection.requireRecordingNotDeleted(f.binding.recordingID) }
        let interrupted = ".incoming-" + f.binding.recordingID.uuidString + "-" + UUID().uuidString
        try FileManager.default.createDirectory(at: root.appendingPathComponent(interrupted), withIntermediateDirectories: false)
        let stages = try FileManager.default.contentsOfDirectory(atPath: f.phonePaths.rawRoot.path).filter { $0.hasPrefix(".incoming-") }
        try #require(stages.count == 1)
        let stage = f.phonePaths.rawRoot.appendingPathComponent(stages[0])
        #expect(try FileManager.default.contentsOfDirectory(atPath: stage.path).isEmpty)
        _ = try OwnerPracticeDeletion.performWholePractice(command: command, base: f.phoneBase, device: .phone,
            channel: f.phone, connectivity: connection)
        #expect(!FileManager.default.fileExists(atPath: stage.path))
        #expect(!FileManager.default.fileExists(atPath: f.phonePaths.rawRoot.appendingPathComponent(f.binding.recordingID.uuidString).path))
        #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: o6Practice)?.localComplete == true)
    }

    @Test func originatingCommandCannotOmitNewLocalIDsAndFreshFactoryRetryCoversThem() throws {
        let f = try VideoMotionG1Fixture()
        let command = try OwnerPracticeDeletion.makeWholePracticeCommand(base: f.phoneBase, authority: f.authority,
            practiceID: o6Practice, requester: .phone)
        let extra = try VideoMotionBinding(sessionID: o6ID(988_010), recordingID: o6ID(988_011),
            preparation: f.binding.preparation, createdAtUnixSeconds: o6Wall + 20, appBuild: "C1-origin")
        let store = try VideoMotionStore(base: f.phoneBase)
        _ = try store.create(extra, authority: f.authority); store.close()
        let root = f.phoneBase.appendingPathComponent(VideoMotionStore.directoryName), before = try f.files(root)
        let connection = RecordingConnectivity(paths: f.phonePaths, backgroundStateProvider: nil, backgroundTimeout: 5)
        #expect(throws: (any Error).self) {
            _ = try OwnerPracticeDeletion.performWholePractice(command: command, base: f.phoneBase, device: .phone,
                channel: f.phone, connectivity: connection)
        }
        #expect(try f.files(root) == before)
        #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: o6Practice) == nil)
        for id in [f.binding.recordingID, extra.recordingID] {
            #expect(!FileManager.default.fileExists(atPath: f.phonePaths.notesRoot.appendingPathComponent(".transactions")
                .appendingPathComponent(id.uuidString + ".deleted.json").path))
        }
        let fresh = try OwnerPracticeDeletion.makeWholePracticeCommand(base: f.phoneBase, authority: f.authority,
            practiceID: o6Practice, requester: .phone)
        #expect(Set(fresh.recordingIDs) == [f.binding.recordingID, extra.recordingID])
        let ack = try OwnerPracticeDeletion.performWholePractice(command: fresh, base: f.phoneBase, device: .phone,
            channel: f.phone, connectivity: connection)
        #expect(ack.additionalRecordingIDs.isEmpty && ack.effectiveRecordingIDs == fresh.recordingIDs)
    }

    @Test func samePassSummaryRetainsExactCheckedContextsAndRejectsConflictingVideoSetup() throws {
        let f = try VideoMotionG1Fixture()
        let source = try O8Fixture(o8Directory(f.temporary.root, "normal-context"), count: 1)
        let (url, _) = try source.write()
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw AnnotationFiles.error("open context summary") }
        defer { Darwin.close(fd) }
        let facts = try OwnerPracticeBundle.inspectOwnedArchiveFacts(fd, size: Data(contentsOf: url).count,
            authority: f.authority, practiceID: o6Practice)
        #expect(facts.contexts == source.contexts)
        #expect(facts.contexts[0].recordingID == f.binding.recordingID)
        #expect(facts.contexts[0].acceptedSetup != f.binding.preparation.draft)
        let copied = f.phonePaths.outboxRoot.appendingPathComponent("conflicting.pslpractice")
        try FileManager.default.copyItem(at: url, to: copied)
        let before = try Data(contentsOf: copied), session = try f.files(f.session())
        #expect(throws: (any Error).self) {
            _ = try OwnerPracticeDeletion.makeWholePracticeCommand(base: f.phoneBase, authority: f.authority,
                practiceID: o6Practice, requester: .phone)
        }
        #expect(try Data(contentsOf: copied) == before && f.files(f.session()) == session)
        #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: o6Practice) == nil)
    }
}
