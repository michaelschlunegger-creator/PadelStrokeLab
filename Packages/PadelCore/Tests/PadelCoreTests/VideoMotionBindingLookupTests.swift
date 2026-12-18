import Foundation
import Testing
@testable import PadelCore

@Suite(.serialized) struct VideoMotionBindingLookupTests {
    @Test func exactSetInMultiSetPracticeWithoutBootstrappingOrMutatingFiles() throws {
        let f = try VideoMotionG1Fixture(), current = try f.phone.readSnapshot()
        let empty = try RecordingDirectoryFixture()
        let absent = try VideoMotionStore.retainedBinding(base: empty.root, recordingID: UUID(), current: current)
        let names = try nsbNames(empty.root)
        #expect(absent == nil && names.isEmpty)
        let second = try VideoMotionBinding(sessionID: UUID(), recordingID: UUID(), preparation: f.binding.preparation,
            createdAtUnixSeconds: o6Wall + 99, appBuild: "lookup")
        let store = try VideoMotionStore(base: f.phoneBase)
        _ = try store.create(second, authority: f.authority)
        store.close()
        let before = try nsbTree(f.phoneBase)
        for binding in [second, f.binding] {
            let value = try VideoMotionStore.retainedBinding(base: f.phoneBase, recordingID: binding.recordingID, current: current)
            #expect(value == binding)
        }
        let unknown = try VideoMotionStore.retainedBinding(base: f.phoneBase, recordingID: UUID(), current: current)
        let after = try nsbTree(f.phoneBase)
        #expect(unknown == nil && after == before)
    }

    @Test(arguments: ["held", "damaged", "reserved", "retired", "deleted", "withdrawal", "foreign", "intent"])
    func inaccessibleOrAmbiguousIsNeverAUsableBinding(mode: String) throws {
        let f = try VideoMotionG1Fixture()
        var current = try f.phone.readSnapshot()
        var retained: VideoMotionStore?
        defer { retained?.close() }
        switch mode {
        case "held": retained = try VideoMotionStore(base: f.phoneBase)
        case "damaged": try Data([1]).write(to: f.session().appendingPathComponent("revision-000001.json"))
        case "reserved": try FileManager.default.removeItem(at: f.session())
        case "retired":
            let store = try VideoMotionStore(base: f.phoneBase)
            try store.retirePractice(f.binding, authority: f.authority, operationID: UUID())
            store.close()
        case "deleted": _ = try f.delete(f.command())
        case "intent":
            let command = try f.command()
            #expect(throws: G1Stop.boundary) {
                _ = try f.delete(command, fault: { if $0 == .intentPersisted { throw G1Stop.boundary } })
            }
        case "withdrawal":
            try f.phone.request(.withdraw(from: f.authority, decisionID: UUID(), confirmedAtUnixSeconds: o6Wall + 50))
            current = try f.phone.readSnapshot()
        default:
            let donor = try ExportLifecycleFixture()
            let other = try OwnerPracticeIdentity.enrolled(ownerID: UUID(), phoneInstallationEpoch: o6Phone,
                watchInstallationEpoch: o6Watch, attestsWatchAccountOwner: true, acceptsMotionStudy: true,
                includesHeartRate: true, decisionID: UUID(), confirmedAtUnixSeconds: o6Wall,
                policyDigest: OwnerPracticePolicy.digest)
            try #require(other.ownerID != f.authority.ownerID)
            current = donor.snapshot(other)
        }
        let before = try nsbTree(f.phoneBase)
        #expect(throws: (any Error).self) {
            _ = try VideoMotionStore.retainedBinding(base: f.phoneBase, recordingID: f.binding.recordingID, current: current)
        }
        let after = try nsbTree(f.phoneBase)
        #expect(after == before)
    }
}
