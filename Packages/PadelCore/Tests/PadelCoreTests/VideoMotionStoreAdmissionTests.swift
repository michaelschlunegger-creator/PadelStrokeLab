import Foundation
import Testing
@testable import PadelCore

@Suite(.serialized) struct VideoMotionStoreAdmissionTests {
    @Test(arguments: [159, 160, 161, 188], ["manifest", "receipt"])
    func mediaIndexCountsPendingAtTheActualProducer(retained: Int, producer: String) throws {
        let f = try StoreIndexAdmissionFixture(count: retained)
        defer { f.store.close() }
        let before = try f.value.files(f.value.session())
        let original = try f.store.readMedia(f.value.binding, current: f.value.phone.readSnapshot())
        if retained == 159 {
            try f.produce(producer)
            let names = try FileManager.default.contentsOfDirectory(atPath: f.index.path)
            #expect(names.count == 160)
            f.store.close()
            let prepared = try f.prepare()
            let report = try VideoMotionArchive.inspect(prepared.url)
            let committed = Set(names.filter { !$0.hasPrefix(".pending-") }.map { "media-index/" + $0 })
            let exported = Set(report.entries.filter { $0.name.hasPrefix("media-index/") }.map(\.name))
            #expect(exported == committed && report.isPartial && !report.mediaOmitted)
            try VideoMotionArchive.discard(prepared, base: f.value.phoneBase)
        } else {
            #expect(throws: VideoMotionError.capacity) { try f.produce(producer) }
            let after = try f.value.files(f.value.session())
            let stillReadable = try f.store.readMedia(f.value.binding, current: f.value.phone.readSnapshot())
            #expect(after == before && stillReadable == original)
            f.store.close()
            if retained > 160 {
                #expect(throws: (any Error).self) { _ = try f.prepare() }
                let afterExportRejection = try f.value.files(f.value.session())
                #expect(afterExportRejection == before)
            }
        }
    }

    @Test func interruptedIndexPublicationConsumesTheLastNameWithoutPermittingAnother() throws {
        let f = try StoreIndexAdmissionFixture(count: 159)
        defer { f.store.close() }
        f.store.failureInjector = { if $0 == .temporarySynced { throw StoreAdmissionStop.injected } }
        #expect(throws: StoreAdmissionStop.injected) { try f.produce("manifest") }
        f.store.failureInjector = nil
        let names = try FileManager.default.contentsOfDirectory(atPath: f.index.path)
        #expect(names.count == 160)
        let beforeRetry = try f.value.files(f.value.session())
        #expect(throws: VideoMotionError.capacity) { try f.produce("manifest") }
        let afterRetry = try f.value.files(f.value.session())
        #expect(afterRetry == beforeRetry)
        f.store.close()
        let reopened = try VideoMotionStore(base: f.value.phoneBase)
        let recovered = try reopened.readMedia(f.value.binding, current: f.value.phone.readSnapshot())
        reopened.close()
        #expect(recovered == f.initial)
        let prepared = try f.prepare()
        let report = try VideoMotionArchive.inspect(prepared.url)
        #expect(report.binding == f.value.binding && report.isPartial)
        try VideoMotionArchive.discard(prepared, base: f.value.phoneBase)
    }

    @Test(arguments: [1017, 1018])
    func rootAdmissionBudgetsCreateAndEveryRemainingRetirement(orphanCount: Int) throws {
        let f = try StoreRootAdmissionFixture(orphanCount: orphanCount)
        defer { f.store.close() }
        let before = try f.files(), fresh = try f.freshBinding()
        if orphanCount == 1018 {
            #expect(throws: VideoMotionError.capacity) { _ = try f.store.create(fresh, authority: ownerTestIdentity()) }
            let after = try f.files(), retained = try f.store.read(f.live[0])
            #expect(after == before && retained.binding == f.live[0])
            return
        }
        let created = try f.store.create(fresh, authority: ownerTestIdentity())
        let createdReadback = try f.store.read(fresh)
        #expect(createdReadback == created)
        // Every orphan is a real canonical reservation for a distinct known fixture practice.
        // Exercise the actual retirement producer for all of them, not an estimated count.
        for binding in f.live + f.orphans + [fresh] {
            try f.store.retirePractice(binding, authority: ownerTestIdentity(), operationID: UUID())
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: f.store.directoryURL.path)
        #expect(names.count == 2047)
        let retiredBytes = try f.files()
        try f.store.retirePractice(fresh, authority: ownerTestIdentity(), operationID: UUID())
        let afterReplay = try f.files()
        #expect(afterReplay == retiredBytes)
        f.store.close()
        let reopened = try VideoMotionStore(base: f.temporary.root)
        defer { reopened.close() }
        #expect(throws: VideoMotionError.retired) { _ = try reopened.read(fresh) }
        let finalBytes = try f.files()
        #expect(finalBytes == retiredBytes)
    }

    @Test(arguments: [false, true])
    func existingUnretiredPracticeNeedsOnlyItsOneRetirementMarker(samePractice: Bool) throws {
        let f = try StoreRootAdmissionFixture(orphanCount: 1017, extraRetired: true)
        defer { f.store.close() }
        let fresh = try f.freshBinding(practiceID: samePractice ? f.live[0].practiceID : nil)
        let before = try f.files()
        if samePractice {
            let created = try f.store.create(fresh, authority: ownerTestIdentity())
            let readback = try f.store.read(fresh)
            #expect(readback == created)
        } else {
            #expect(throws: VideoMotionError.capacity) { _ = try f.store.create(fresh, authority: ownerTestIdentity()) }
            let after = try f.files()
            #expect(after == before)
        }
    }

    @Test func unpairedUsedMarkerRemainsAConservativeRetirementObligation() throws {
        let f = try StoreRootAdmissionFixture(orphanCount: 1017)
        defer { f.store.close() }
        let pending = f.store.directoryURL.appendingPathComponent(".used-" + f.orphans[0].sessionID.uuidString.lowercased())
        try Data("pending\n".utf8).write(to: pending)
        let before = try f.files(), fresh = try f.freshBinding()
        #expect(throws: VideoMotionError.capacity) { _ = try f.store.create(fresh, authority: ownerTestIdentity()) }
        let after = try f.files()
        #expect(after == before)
    }

    @Test(arguments: [2047, 2048])
    func historicalFullNamespaceRejectsNewRetirementButPermitsVerifiedReplay(count: Int) throws {
        let f = try StoreRootAdmissionFixture(orphanCount: count - 8, extraRetired: true)
        defer { f.store.close() }
        let before = try f.files()
        let fresh = try f.freshBinding()
        #expect(throws: VideoMotionError.capacity) {
            try f.store.retirePractice(fresh, authority: ownerTestIdentity(), operationID: UUID())
        }
        let afterRejection = try f.files()
        #expect(afterRejection == before)
        let observed = f.alreadyRetired
        let retired = try #require(observed)
        try f.store.retirePractice(retired, authority: ownerTestIdentity(), operationID: UUID())
        let afterReplay = try f.files()
        #expect(afterReplay == before)
        f.store.close()
        let reopened = try VideoMotionStore(base: f.temporary.root)
        let retained = try reopened.read(f.live[0]); reopened.close()
        #expect(retained.binding == f.live[0])
    }
}

private enum StoreAdmissionStop: Error, Equatable { case injected }

private final class StoreIndexAdmissionFixture {
    let value: VideoMotionG1Fixture, store: VideoMotionStore, initial: VideoMotionMediaManifest
    let index: URL
    init(count: Int) throws {
        let f = try VideoMotionG1Fixture(); try f.terminalMedia()
        value = f; store = try VideoMotionStore(base: f.phoneBase)
        initial = try store.readMedia(f.binding, current: f.phone.readSnapshot())
        index = f.session().appendingPathComponent("staging/media-index")
        let existing = try FileManager.default.contentsOfDirectory(atPath: index.path)
        let bytes = try initial.next().encoded()
        // Exact encoded crash-shaped files, never an injected/fabricated capacity counter.
        for _ in existing.count..<count {
            try bytes.write(to: index.appendingPathComponent(".pending-" + UUID().uuidString))
        }
    }
    func produce(_ kind: String) throws {
        if kind == "manifest" {
            let previous = try store.readMedia(value.binding, current: value.phone.readSnapshot())
            try store.publishMedia(previous.next(), binding: value.binding, expectedDigest: previous.digest)
        } else {
            let point = try VideoMotionMediaTimestamp(value: 100, timescale: 1, epoch: 0)
            let time = try VideoMotionMediaSampleTime(pts: point, hostTime: point, duration: nil,
                clockEpoch: UUID(), hostLower: 100, hostUpper: 100, uptimeLower: 100, uptimeUpper: 100)
            let track = try VideoMotionMediaTrackReceipt(first: time, last: time, sampleBuffers: 1)
            let receipt = try VideoMotionMediaReceipt(sequence: 0, sourceStart: point, video: track, audio: nil)
            try store.publishMediaReceipt(receipt, binding: value.binding)
        }
    }
    func prepare() throws -> VideoMotionPreparedArchive {
        try VideoMotionArchive.prepare(base: value.phoneBase, binding: value.binding, raw: nil,
            includeMedia: true, allowPartial: true, current: { try value.phone.readSnapshot() })
    }
}

private final class StoreRootAdmissionFixture {
    let temporary: RecordingDirectoryFixture, store: VideoMotionStore
    let live: [VideoMotionBinding], orphans: [VideoMotionBinding]
    let alreadyRetired: VideoMotionBinding?
    init(orphanCount: Int, extraRetired: Bool = false) throws {
        let temporary = try RecordingDirectoryFixture(), store = try VideoMotionStore(base: temporary.root)
        let live = try (0..<2).map { try videoTestBinding(practiceID: o6ID(970_000 + $0)) }
        let alreadyRetired: VideoMotionBinding?
        for binding in live { _ = try store.create(binding, authority: ownerTestIdentity()) }
        if extraRetired {
            let binding = try videoTestBinding(practiceID: o6ID(970_002))
            try store.retirePractice(binding, authority: ownerTestIdentity(), operationID: UUID())
            alreadyRetired = binding
        } else { alreadyRetired = nil }
        let orphans = try (0..<orphanCount).map { try videoTestBinding(practiceID: o6ID(980_000 + $0)) }
        for binding in orphans {
            let name = "recording-" + binding.recordingID.uuidString.lowercased()
            try Data(binding.digest.utf8).write(to: store.directoryURL.appendingPathComponent(name))
        }
        self.temporary = temporary; self.store = store; self.live = live
        self.orphans = orphans; self.alreadyRetired = alreadyRetired
    }
    func freshBinding(practiceID: UUID? = nil) throws -> VideoMotionBinding {
        try videoTestBinding(practiceID: practiceID ?? o6ID(990_000))
    }
    func files() throws -> [String: Data] {
        let root = store.directoryURL
        let observed = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
        let files = try #require(observed)
        var result: [String: Data] = [:]
        for case let url as URL in files {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey])
            if values.isRegularFile == true { result[String(url.path.dropFirst(root.path.count + 1))] = try Data(contentsOf: url) }
        }
        return result
    }
}
