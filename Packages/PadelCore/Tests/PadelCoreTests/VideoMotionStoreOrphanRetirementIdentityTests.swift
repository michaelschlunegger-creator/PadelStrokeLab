import Foundation
import Testing
@testable import PadelCore

@Suite(.serialized) struct VideoMotionStoreOrphanRetirementIdentityTests {
    @Test(arguments: ["owner", "phone", "watch"])
    func orphanReservationCreditCannotOverrideExistingPracticeGroup(changed: String) throws {
        let root = try RecordingDirectoryFixture(), donor = try RecordingDirectoryFixture()
        let liveAuthority = try ownerTestIdentity(), live = try videoTestBinding(practiceID: UUID())
        let orphanAuthority = try OwnerPracticeIdentity.enrolled(
            ownerID: changed == "owner" ? UUID() : ownerTestSubject,
            phoneInstallationEpoch: changed == "phone" ? UUID() : ownerTestPhone,
            watchInstallationEpoch: changed == "watch" ? UUID() : ownerTestWatch,
            attestsWatchAccountOwner: true, acceptsMotionStudy: true, includesHeartRate: true,
            decisionID: UUID(), confirmedAtUnixSeconds: 1_800_000_000, policyDigest: OwnerPracticePolicy.digest)
        let draft = try PracticeSetupDraft(originInstallationEpoch: orphanAuthority.phoneInstallationEpoch,
            preparationID: UUID(), revision: 1,
            preferences: .init(currentRacketArm: .right, usualHand: .right, intendedDrill: .otherUnclassified,
                               captureMode: .videoMotionMixedReferenceV1))
        let orphan = try VideoMotionBinding(sessionID: UUID(), recordingID: UUID(),
            preparation: OwnerPreparation(authority: orphanAuthority, practiceID: live.practiceID, draft: draft),
            createdAtUnixSeconds: 1_800_000_000, appBuild: "synthetic-8")
        let store = try VideoMotionStore(base: root.root)
        defer { store.close() }
        let original = try store.create(live, authority: liveAuthority)
        let donorStore = try VideoMotionStore(base: donor.root)
        _ = try donorStore.create(orphan, authority: orphanAuthority)
        let reservationName = "recording-" + orphan.recordingID.uuidString.lowercased()
        let reservation = donorStore.directoryURL.appendingPathComponent(reservationName)
        let reservationBytes = try Data(contentsOf: reservation)
        donorStore.close()
        // Keep only the actual first reservation artifact in the target namespace.
        // This is the canonical interrupted-create shape; no second live binding
        // exists there for rootAdmission's live-group collision check to discover.
        try FileManager.default.moveItem(at: reservation,
            to: store.directoryURL.appendingPathComponent(reservationName))
        let before = try orphanRetirementSnapshot(store.directoryURL)
        let names = try FileManager.default.contentsOfDirectory(atPath: store.directoryURL.path)
        #expect(throws: VideoMotionError.integrity) {
            try store.retirePractice(orphan, authority: orphanAuthority, operationID: UUID())
        }
        let after = try orphanRetirementSnapshot(store.directoryURL)
        let afterNames = try FileManager.default.contentsOfDirectory(atPath: store.directoryURL.path)
        #expect(after == before && Set(afterNames) == Set(names))
        #expect(after[reservationName] == reservationBytes)
        let retained = try store.read(live)
        #expect(retained == original)
    }
}

private func orphanRetirementSnapshot(_ root: URL) throws -> [String: Data] {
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
