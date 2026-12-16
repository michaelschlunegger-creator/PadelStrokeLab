import Foundation
import Testing
@testable import PadelCore

private func c1RootWitnessFiles(_ root: URL) throws -> [String: Data] {
    guard FileManager.default.fileExists(atPath: root.path) else { return [:] }
    let enumeration = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
    let items = try #require(enumeration)
    var result: [String: Data] = [:]
    for case let url as URL in items where try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
        result[String(url.path.dropFirst(root.path.count + 1))] = try Data(contentsOf: url)
    }
    return result
}

@Suite(.serialized) struct OwnerPracticeDeletionV2RootWitnessTests {
    @Test func replacedBaseCannotBorrowOriginalPayloadNodesToAuthorizeDestruction() throws {
        let temporary = try RecordingDirectoryFixture(), authority = try o6Authority()
        let base = try o8Directory(temporary.root, "phone"), paths = try RecordingPaths(base: base)
        let phone = try PracticeSetupChannel(base: base, localInstallationEpoch: o6Phone, device: .phone, intent: .createNew)
        let watch = try PracticeSetupChannel(base: o8Directory(temporary.root, "sequencer"),
            localInstallationEpoch: o6Watch, device: .watch, intent: .createNew)
        try phone.request(.enrollment(authority))
        let enrollment = try watch.sequence(phone.dispatchPending())
        try watch.acknowledge(phone.mirror(enrollment))
        let source = try O8Fixture(o8Directory(temporary.root, "source"), count: 1)
        let (archive, _) = try source.write()
        _ = try o8Publish(archive, to: base)
        let id = source.contexts[0].recordingID
        let rawArchive = temporary.root.appendingPathComponent("raw.pslrecording")
        _ = try RecordingArchive.write(recordingID: id, rawRoot: source.paths.rawRoot,
            timeline: source.timelines[0], destination: rawArchive, labels: source.labels[0])
        _ = try RecordingArchive.importBundle(from: rawArchive, rawRoot: paths.rawRoot, notesRoot: paths.notesRoot)
        // This case deliberately has no video or live telemetry owner whose
        // independent root check could conceal the deletion executor's gap.
        #expect(!FileManager.default.fileExists(atPath: base.appendingPathComponent(VideoMotionStore.directoryName).path))
        #expect(!FileManager.default.fileExists(atPath: base.appendingPathComponent(OwnerTelemetryStore.directoryName).path))
        let command = try OwnerPracticeDeletion.makeWholePracticeCommand(base: base, authority: authority,
            practiceID: o6Practice, requester: .phone)
        #expect(command.recordingIDs == [id])
        let connection = RecordingConnectivity(paths: paths, backgroundStateProvider: nil, backgroundTimeout: 5)
        let moved = temporary.root.appendingPathComponent("original-phone")
        let areas = ["Recordings", OwnerPracticeReceiptStore.directoryName, OwnerPracticeStore.directoryName]
        var before: [String: [String: Data]] = [:]
        for area in areas { before[area] = try c1RootWitnessFiles(base.appendingPathComponent(area)) }
        var replaced = false
        #expect(throws: (any Error).self) {
            _ = try OwnerPracticeDeletion.performWholePractice(command: command, base: base, device: .phone,
                channel: phone, connectivity: connection, fault: { stage in
                    if stage == .intentPersisted {
                        try FileManager.default.moveItem(at: base, to: moved)
                        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
                        for area in areas {
                            // Moving, rather than copying, preserves every target
                            // and transaction-directory inode beneath the new base.
                            try FileManager.default.moveItem(at: moved.appendingPathComponent(area),
                                to: base.appendingPathComponent(area))
                        }
                        replaced = true
                    }
                })
        }
        #expect(replaced)
        for area in areas { #expect(try c1RootWitnessFiles(base.appendingPathComponent(area)) == before[area]) }
        let tombstone = paths.notesRoot.appendingPathComponent(".transactions").appendingPathComponent(id.uuidString + ".deleted.json")
        #expect(!FileManager.default.fileExists(atPath: tombstone.path))
        #expect(FileManager.default.fileExists(atPath: paths.rawRoot.appendingPathComponent(id.uuidString).path))
        #expect(FileManager.default.fileExists(atPath: moved.appendingPathComponent("OwnerPracticeDeletionOperations-v2")
            .appendingPathComponent(o6Practice.uuidString.lowercased() + ".json").path))
    }
}
