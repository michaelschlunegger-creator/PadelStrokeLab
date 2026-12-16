import Foundation
import Testing
@testable import PadelCore

@Suite(.serialized) struct VideoMotionStoreRetirementInventoryTests {
    @Test(arguments: ["owner", "phone", "watch"])
    func checkedReservationCannotBypassHistoricalPracticeIdentityConflict(changed: String) throws {
        let root = try RecordingDirectoryFixture(), donor = try RecordingDirectoryFixture()
        let authority = try ownerTestIdentity(), first = try videoTestBinding(practiceID: UUID())
        let other = try OwnerPracticeIdentity.enrolled(ownerID: changed == "owner" ? UUID() : ownerTestSubject,
            phoneInstallationEpoch: changed == "phone" ? UUID() : ownerTestPhone,
            watchInstallationEpoch: changed == "watch" ? UUID() : ownerTestWatch,
            attestsWatchAccountOwner: true, acceptsMotionStudy: true, includesHeartRate: true,
            decisionID: UUID(), confirmedAtUnixSeconds: 1_800_000_000, policyDigest: OwnerPracticePolicy.digest)
        let draft = try PracticeSetupDraft(originInstallationEpoch: other.phoneInstallationEpoch,
            preparationID: UUID(), revision: 1,
            preferences: .init(currentRacketArm: .right, usualHand: .right, intendedDrill: .otherUnclassified,
                               captureMode: .videoMotionMixedReferenceV1))
        let second = try VideoMotionBinding(sessionID: UUID(), recordingID: UUID(),
            preparation: OwnerPreparation(authority: other, practiceID: first.practiceID, draft: draft),
            createdAtUnixSeconds: 1_800_000_000, appBuild: "synthetic-8")
        let store = try VideoMotionStore(base: root.root)
        defer { store.close() }
        _ = try store.create(first, authority: authority)
        // Old create checked each supplied authority independently and allowed both
        // groups in one root. New create must reject that operation. Reconstruct its
        // historical canonical state from a second actual public create, then move
        // its three artifacts unchanged: same-volume rename retains session inodes
        // and real witness bytes. No production admission or authority seam is added.
        let donorStore = try VideoMotionStore(base: donor.root)
        _ = try donorStore.create(second, authority: other)
        let donorRead = try donorStore.read(second)
        #expect(donorRead.binding == second)
        let donorDirectory = donorStore.directoryURL
        donorStore.close()
        for name in [second.sessionID.uuidString.lowercased(),
                     ".used-" + second.sessionID.uuidString.lowercased(),
                     "recording-" + second.recordingID.uuidString.lowercased()] {
            try FileManager.default.moveItem(at: donorDirectory.appendingPathComponent(name),
                to: store.directoryURL.appendingPathComponent(name))
        }
        let readFirst = try store.read(first), readSecond = try store.read(second)
        #expect(readFirst.binding == first && readSecond.binding == second)
        let before = try retirementInventorySnapshot(store.directoryURL)
        let names = try FileManager.default.contentsOfDirectory(atPath: store.directoryURL.path)
        #expect(throws: VideoMotionError.integrity) {
            try store.retirePractice(first, authority: authority, operationID: UUID())
        }
        let after = try retirementInventorySnapshot(store.directoryURL)
        let afterNames = try FileManager.default.contentsOfDirectory(atPath: store.directoryURL.path)
        #expect(after == before && Set(afterNames) == Set(names))
        let retainedFirst = try store.read(first), retainedSecond = try store.read(second)
        #expect(retainedFirst == readFirst && retainedSecond == readSecond)
    }

    @Test func checkedReservationCannotAdmitUnknownRootPendingGrammar() throws {
        let root = try RecordingDirectoryFixture(), binding = try videoTestBinding()
        let authority = try ownerTestIdentity(), store = try VideoMotionStore(base: root.root)
        defer { store.close() }
        _ = try store.create(binding, authority: authority)
        let used = store.directoryURL.appendingPathComponent(".used-" + binding.sessionID.uuidString.lowercased())
        let bytes = try Data(contentsOf: used)
        try bytes.write(to: store.directoryURL.appendingPathComponent(".pending-" + UUID().uuidString))
        let before = try retirementInventorySnapshot(store.directoryURL)
        #expect(throws: VideoMotionError.integrity) {
            try store.retirePractice(binding, authority: authority, operationID: UUID())
        }
        let after = try retirementInventorySnapshot(store.directoryURL)
        #expect(after == before)
    }
}

private func retirementInventorySnapshot(_ root: URL) throws -> [String: Data] {
    let observed = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
    let enumerator = try #require(observed)
    var result: [String: Data] = [:]
    for case let url as URL in enumerator {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey])
        if values.isRegularFile == true {
            result[String(url.path.dropFirst(root.path.count + 1))] = try Data(contentsOf: url)
        }
    }
    return result
}
