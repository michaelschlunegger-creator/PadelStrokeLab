import Foundation
import Testing
@testable import PadelCore

@Suite(.serialized) struct VideoMotionStoreUnattributedRetirementTests {
    @Test(arguments: [false, true], [false, true])
    func unrelatedRetirementCannotSpendOwedMarkerHeadroom(identityOnly: Bool, oneSpare: Bool) throws {
        let temporary = try RecordingDirectoryFixture()
        let store = try VideoMotionStore(base: temporary.root)
        defer { store.close() }
        let authority = try ownerTestIdentity()
        let live = try (0..<2).map { _ in try videoTestBinding(practiceID: UUID()) }
        for binding in live { _ = try store.create(binding, authority: authority) }
        if oneSpare {
            let alreadyRetired = try videoTestBinding(practiceID: UUID())
            try store.retirePractice(alreadyRetired, authority: authority, operationID: UUID())
        }
        let orphans = try (0..<(oneSpare ? 1016 : 1017)).map { _ in
            try videoTestBinding(practiceID: UUID())
        }
        for binding in orphans {
            let reservation = store.directoryURL.appendingPathComponent(
                "recording-" + binding.recordingID.uuidString.lowercased())
            try Data(binding.digest.utf8).write(to: reservation)
        }
        let fresh = try videoTestBinding(practiceID: UUID())
        _ = try store.create(fresh, authority: authority)
        let before = try unattributedRetirementSnapshot(store.directoryURL)
        let names = try FileManager.default.contentsOfDirectory(atPath: store.directoryURL.path)
        #expect(names.count == 1027)
        let unrelated = try videoTestBinding(practiceID: UUID())
        func retireUnattributed(_ binding: VideoMotionBinding) throws {
            if identityOnly {
                try store.retireForDeletion(practiceID: binding.practiceID,
                    authority: authority, operationID: UUID())
            } else {
                try store.retirePractice(binding, authority: authority, operationID: UUID())
            }
        }
        if oneSpare {
            try retireUnattributed(unrelated)
            let admitted = try unattributedRetirementSnapshot(store.directoryURL)
            let admittedNames = try FileManager.default.contentsOfDirectory(atPath: store.directoryURL.path)
            #expect(admitted.count == before.count + 1)
            for (name, bytes) in before { #expect(admitted[name] == bytes) }
            let another = try videoTestBinding(practiceID: UUID())
            #expect(throws: VideoMotionError.capacity) { try retireUnattributed(another) }
            let rejected = try unattributedRetirementSnapshot(store.directoryURL)
            let rejectedNames = try FileManager.default.contentsOfDirectory(atPath: store.directoryURL.path)
            #expect(rejected == admitted && Set(rejectedNames) == Set(admittedNames))
        } else {
            #expect(throws: VideoMotionError.capacity) { try retireUnattributed(unrelated) }
            let rejected = try unattributedRetirementSnapshot(store.directoryURL)
            let rejectedNames = try FileManager.default.contentsOfDirectory(atPath: store.directoryURL.path)
            #expect(rejected == before && Set(rejectedNames) == Set(names))
        }
        // The rejection cannot poison ownership or consume any owed marker slot.
        // Public bindings prove the orphan digest relationship at each real write.
        for binding in live + orphans + [fresh] {
            try store.retirePractice(binding, authority: authority, operationID: UUID())
        }
        let finalNames = try FileManager.default.contentsOfDirectory(atPath: store.directoryURL.path)
        let finalBytes = try unattributedRetirementSnapshot(store.directoryURL)
        #expect(finalNames.count == 2047)
        store.close()
        let reopened = try VideoMotionStore(base: temporary.root)
        defer { reopened.close() }
        try reopened.retirePractice(fresh, authority: authority, operationID: UUID())
        let replayed = try unattributedRetirementSnapshot(reopened.directoryURL)
        #expect(replayed == finalBytes)
        #expect(throws: VideoMotionError.retired) { _ = try reopened.read(fresh) }
    }
}

private func unattributedRetirementSnapshot(_ root: URL) throws -> [String: Data] {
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
