import Darwin
import Foundation
import Testing
@testable import PadelCore

// G1 tests-first, off-tree draft. Native writer shutdown belongs to G2; these
// tests exercise its real exclusive Store lease and persistent deletion boundary.
enum G1Stop: Error { case boundary }

final class VideoMotionG1Fixture {
    let temporary: RecordingDirectoryFixture
    let phoneBase: URL, watchBase: URL
    let phonePaths: RecordingPaths, watchPaths: RecordingPaths
    let authority: OwnerPracticeIdentity, binding: VideoMotionBinding
    var phone: PracticeSetupChannel, watch: PracticeSetupChannel

    init() throws {
        temporary = try RecordingDirectoryFixture()
        phoneBase = try o8Directory(temporary.root, "phone")
        watchBase = try o8Directory(temporary.root, "watch")
        phonePaths = try RecordingPaths(base: phoneBase)
        watchPaths = try RecordingPaths(base: watchBase)
        authority = try o6Authority(heartRate: true)
        phone = try PracticeSetupChannel(base: phoneBase, localInstallationEpoch: o6Phone, device: .phone, intent: .createNew)
        watch = try PracticeSetupChannel(base: watchBase, localInstallationEpoch: o6Watch, device: .watch, intent: .createNew)
        try phone.request(.enrollment(authority))
        let enrollment = try watch.sequence(phone.dispatchPending())
        try watch.acknowledge(phone.mirror(enrollment))
        let draft = try PracticeSetupDraft(originInstallationEpoch: o6Phone, preparationID: o6ID(200_010), revision: 1,
            preferences: .init(currentRacketArm: .right, usualHand: .right, intendedDrill: .otherUnclassified,
                               captureMode: .videoMotionMixedReferenceV1))
        binding = try VideoMotionBinding(sessionID: o6ID(800_010), recordingID: o6ID(10),
            preparation: OwnerPreparation(authority: authority, practiceID: o6Practice, draft: draft),
            createdAtUnixSeconds: o6Wall + 10, appBuild: "synthetic-G1")
        for base in [phoneBase, watchBase] {
            let store = try VideoMotionStore(base: base)
            _ = try store.create(binding, authority: authority)
            store.close()
        }
    }

    func command(_ device: OwnerPracticeDevice = .phone) throws -> OwnerPracticeDeletionCommand {
        try OwnerPracticeDeletion.makeCommand(base: device == .phone ? phoneBase : watchBase,
            authority: authority, practiceID: binding.practiceID, requester: device)
    }

    func delete(_ command: OwnerPracticeDeletionCommand, on device: OwnerPracticeDevice = .phone,
                fault: ((OwnerPracticeDeletionStage) throws -> Void)? = nil) throws -> OwnerPracticeDeletionAcknowledgment {
        try OwnerPracticeDeletion.perform(command: command, base: device == .phone ? phoneBase : watchBase,
            device: device, channel: device == .phone ? phone : watch, fault: fault)
    }

    func session(_ base: URL? = nil) -> URL {
        (base ?? phoneBase).appendingPathComponent(VideoMotionStore.directoryName)
            .appendingPathComponent(binding.sessionID.uuidString.lowercased())
    }

    func terminalMedia(partial: Bool = true) throws {
        let store = try VideoMotionStore(base: phoneBase); defer { store.close() }
        let initial = try store.read(binding)
        let media = try store.beginMedia(binding, authority: authority, configuration: .init(), generation: UUID())
        let pending = try store.mediaOutputURL(binding, sequence: 0)
        // Opaque synthetic bytes test archive retention/hash claims only, never playability.
        try Data("synthetic-original-video-and-audio".utf8).write(to: pending)
        var next: VideoMotionMediaManifest
        if partial {
            next = try media.next(state: .partial, gaps: [.init(reason: "Generated incomplete fixture")],
                                  unverified: [pending.lastPathComponent])
        } else {
            let point = try VideoMotionMediaTimestamp(value: 100, timescale: 1, epoch: 0)
            let duration = try VideoMotionMediaTimestamp(value: 1, timescale: 30, epoch: 0)
            let zero = try VideoMotionMediaTimestamp(value: 0, timescale: 30, epoch: 0)
            let time = try VideoMotionMediaSampleTime(pts: point, hostTime: point, duration: duration,
                clockEpoch: UUID(), hostLower: 100, hostUpper: 100, uptimeLower: 100, uptimeUpper: 100)
            let track = try VideoMotionMediaTrackReceipt(first: time, last: time, sampleBuffers: 1)
            let receipt = try VideoMotionMediaReceipt(sequence: 0, sourceStart: point, video: track, audio: track)
            try store.publishMediaReceipt(receipt, binding: binding)
            let inspected = try store.inspectMediaFile(binding, sequence: 0)
            let sealed = try store.sealMediaFile(binding, sequence: 0, verifiedIdentity: inspected)
            let segment = try VideoMotionMediaSegment(receipt: receipt, fileName: sealed.fileName,
                sha256: sealed.sha256, byteCount: sealed.byteCount, playerVideoStart: zero,
                playerVideoDuration: duration, playerAudioStart: zero, playerAudioDuration: duration,
                playerVideoTrackStart: zero, playerVideoTrackDuration: duration,
                playerAudioTrackStart: zero, playerAudioTrackDuration: duration)
            next = try media.next(state: .complete, segments: [segment])
        }
        try store.publishMedia(next, binding: binding, expectedDigest: media.digest)
        let terminal = try initial.next(retention: partial ? .partial : .closed,
            interruptionReason: partial ? "Generated incomplete fixture" : nil)
        try store.publish(terminal, expectedDigest: initial.digest, authority: authority)
        let label = try VideoMotionAnnotation(binding: binding, stroke: .forehand, contact: .unsure,
            changedAtUnixSeconds: o6Wall + 30)
        try store.publish(terminal.next(annotations: [label]), expectedDigest: terminal.digest, authority: authority)
    }

    @discardableResult func addRaw(publishToPhone: Bool = true,
                                   heartRate: OwnerPracticeHeartRateSelection = .excludedByOwner) throws -> OwnerPracticeBundleSnapshot? {
        let metadata = try RecordingMetadata(recordingID: binding.recordingID,
            clock: RecordingClock(domainID: o6ID(100_010), monotonicAnchorSeconds: 100, wallAnchorUnixSeconds: o6Wall + 10),
            appBuild: "synthetic-G1", protocolVersion: RecordingCaptureMode.videoMotionMixedReferenceV1.protocolVersion,
            deviceModel: "synthetic-watch", operatingSystem: "watchOS 27", handedness: .right, playingArm: .right,
            watchWrist: .right, watchOrientation: "Crown left", playingArmConfirmed: true,
            drill: RecordingDrill.otherUnclassified.rawValue, capabilityReport: "synthetic supported",
            streams: RecordingStream.allCases.map { try .init(stream: $0, supported: true, requestedRateHz: nil, knownSensorLimit: nil) })
        let context = try OwnerRecordingContext.bind(rawMetadataBytes: RecordingChunkCodec.encodeMetadata(metadata),
            authority: authority, practiceID: binding.practiceID, acceptedSetup: binding.preparation.draft,
            generations: .init(runtimeGeneration: o6Runtime, preparationGeneration: o6ID(300_010)))
        _ = try watch.publish(context, expectedRevision: authority.revision)
        let raw = try RecordingStore.create(root: watchPaths.rawRoot, metadata: metadata)
        for stream in RecordingStream.allCases {
            try raw.append(RecordingChunk(recordingID: binding.recordingID, clockDomainID: metadata.clock.domainID,
                stream: stream, sequence: 0, samples: [100.5, 101].map {
                    RecordingSample(timestamp: $0, values: Array(repeating: 0.25, count: stream.componentCount))
                }))
        }
        try raw.finalize(stopRequestTimestamp: 102, reason: .userStopped)
        let notes = try SessionAnnotationsStore(root: watchPaths.notesRoot)
        try notes.saveTimeline(.init(recordingID: binding.recordingID, clockDomainID: metadata.clock.domainID,
            events: [try .init(kind: .start, timestamp: 100), try .init(kind: .stopped, timestamp: 102)]))
        try notes.saveLabels([], recordingID: binding.recordingID)
        var telemetry = try o6Telemetry()
        try telemetry.admitSet(context: context.context, mapping: o6Mapping(context.context, header: telemetry.header),
            consentSegmentID: o6Consent, rawStartSeconds: 100, at: o6Instant(10))
        try telemetry.stopSet(recordingID: binding.recordingID, rawStopSeconds: 102, at: o6Instant(12))
        _ = try o6Append([o6Sample(900_010, end: 11, bpm: 111)], to: &telemetry)
        try telemetry.finalize(status: .ended, at: o6Instant(20), absenceReasons: [])
        let retained = try OwnerTelemetryStore.create(base: watchBase, telemetry: telemetry); retained.close()
        guard publishToPhone else { return nil }
        let bundle = temporary.root.appendingPathComponent("source.pslpractice")
        _ = try OwnerPracticeBundle.write(telemetry: telemetry, rawRoot: watchPaths.rawRoot, notesRoot: watchPaths.notesRoot,
            revision: 1, heartRate: heartRate, destination: bundle)
        let receipt = try o8Publish(bundle, to: phoneBase)
        return try OwnerPracticeReceiptStore(base: phoneBase).open(practiceID: receipt.practiceID, revision: receipt.revision)
    }

    func files(_ root: URL) throws -> [String: Data] {
        guard FileManager.default.fileExists(atPath: root.path) else { return [:] }
        let items = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]))
        var result: [String: Data] = [:]
        for case let url as URL in items {
            if try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                result[String(url.path.dropFirst(root.path.count + 1))] = try Data(contentsOf: url)
            }
        }
        return result
    }
}

@Suite(.serialized) struct VideoMotionDeletionTests {
    @Test(arguments: [false, true])
    func sharedReservationGivesExactIDsBeforeAnyRawTransfer(watchHasRaw: Bool) throws {
        let f = try VideoMotionG1Fixture()
        if watchHasRaw { try f.addRaw(publishToPhone: false) }
        try f.terminalMedia()
        let phoneCommand = try f.command(), watchCommand = try f.command(.watch)
        #expect(phoneCommand.recordingIDs == [f.binding.recordingID])
        #expect(watchCommand.recordingIDs == phoneCommand.recordingIDs)
        #expect(!FileManager.default.fileExists(atPath: f.phonePaths.rawRoot.appendingPathComponent(f.binding.recordingID.uuidString).path))
        let local = try f.delete(phoneCommand)
        #expect(local.command == phoneCommand)
        #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: f.binding.practiceID)?.peerComplete == false)
        let peer = try f.delete(phoneCommand, on: .watch)
        try OwnerPracticeDeletion.acknowledge(peer, base: f.phoneBase, device: .phone)
        #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: f.binding.practiceID)?.peerComplete == true)
    }

    @Test(arguments: ["omitted", "extra"])
    func checkedReservationDoesNotWeakenExactCommandEquality(mode: String) throws {
        let f = try VideoMotionG1Fixture(), before = try f.files(f.session())
        let ids = mode == "omitted" ? [] : [f.binding.recordingID, UUID()]
        let command = try OwnerPracticeDeletionCommand(operationID: UUID(), authority: f.authority,
            practiceID: f.binding.practiceID, recordingIDs: ids, revisions: [], requester: .phone)
        #expect(throws: (any Error).self) { _ = try f.delete(command) }
        #expect(try f.files(f.session()) == before)
        #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: f.binding.practiceID)?.localComplete != true)
    }

    @Test func mediaOnlyCleanupIncludesEveryOwnedPayloadButPreservesReservationsAndOtherPractice() throws {
        let f = try VideoMotionG1Fixture(); try f.terminalMedia()
        let staging = f.session().appendingPathComponent("staging")
        for name in ["previews", "exports"] {
            let directory = try o8Directory(staging, name)
            try Data("synthetic private content".utf8).write(to: directory.appendingPathComponent("unfinished"))
        }
        let store = try VideoMotionStore(base: f.phoneBase)
        let other = try VideoMotionBinding(sessionID: UUID(), recordingID: UUID(),
            preparation: OwnerPreparation(authority: f.authority, practiceID: UUID(), draft: f.binding.preparation.draft),
            createdAtUnixSeconds: o6Wall + 10, appBuild: "synthetic-G1")
        _ = try store.create(other, authority: f.authority)
        let otherURL = try store.sessionDirectoryURL(other); store.close()
        let otherBefore = try f.files(otherURL)
        let namespace = f.session().deletingLastPathComponent()
        let marker = namespace.appendingPathComponent(".used-" + f.binding.sessionID.uuidString.lowercased())
        let used = try Data(contentsOf: marker)
        let recordingMarker = namespace.appendingPathComponent("recording-" + f.binding.recordingID.uuidString.lowercased())
        let recording = try Data(contentsOf: recordingMarker)
        // Legacy recordings also live under their own UUID, with no owner context.
        let metadata = try recordingMetadata()
        let raw = try RecordingStore.create(root: f.phonePaths.rawRoot, metadata: metadata)
        try raw.append(recordingChunk())
        try raw.finalize(stopRequestTimestamp: 11, reason: .userStopped)
        let legacy = f.phonePaths.rawRoot.appendingPathComponent(metadata.recordingID.uuidString)
        let legacyBefore = try f.files(legacy)
        try #require(!legacyBefore.isEmpty)
        let command = try f.command()
        #expect(command.recordingIDs == [f.binding.recordingID])
        let acknowledgment = try f.delete(command)
        #expect(acknowledgment.command == command)
        #expect(!FileManager.default.fileExists(atPath: f.session().path))
        #expect(try Data(contentsOf: marker) == used)
        #expect(try Data(contentsOf: recordingMarker) == recording)
        #expect(try f.files(legacy) == legacyBefore)
        #expect(try RecordingStore.inspect(root: f.phonePaths.rawRoot, recordingID: metadata.recordingID).status == .finalized)
        #expect(try f.files(otherURL) == otherBefore)
    }

    @Test func unknownLooseRawFileBlocksMediaCleanupAndAcknowledgmentOnRetry() throws {
        let f = try VideoMotionG1Fixture(); try f.terminalMedia()
        let loose = f.phonePaths.rawRoot.appendingPathComponent("unrelated-legacy")
        try Data("legacy raw".utf8).write(to: loose)
        let namespace = f.session().deletingLastPathComponent()
        let before = try f.files(namespace)
        let command = try f.command()
        for _ in 0..<2 {
            #expect(throws: OwnerTelemetryError.integrity) { _ = try f.delete(command) }
            let pending = try #require(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: f.binding.practiceID))
            #expect(!pending.localComplete && !pending.peerComplete)
            #expect(try Data(contentsOf: loose) == Data("legacy raw".utf8))
            #expect(try f.files(namespace) == before)
        }
    }

    @Test func liveWriterStoreLeasePreventsIntentAndRemovalUntilActuallyReleased() throws {
        let f = try VideoMotionG1Fixture(), command = try f.command()
        let store = try VideoMotionStore(base: f.phoneBase)
        let before = try f.files(f.session())
        #expect(throws: (any Error).self) { _ = try f.delete(command) }
        #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: f.binding.practiceID) == nil)
        #expect(try f.files(f.session()) == before)
        store.close()
        _ = try f.delete(command)
        #expect(!FileManager.default.fileExists(atPath: f.session().path))
    }

    @Test(arguments: [OwnerPracticeDeletionStage.intentPersisted, .videoRetired, .videoRemoved, .beforeCompletion])
    func interruptedVideoCleanupKeepsPendingProofAndResumesAfterReopen(stage: OwnerPracticeDeletionStage) throws {
        let f = try VideoMotionG1Fixture(); try f.terminalMedia()
        let command = try f.command()
        #expect(throws: G1Stop.boundary) { _ = try f.delete(command) { if $0 == stage { throw G1Stop.boundary } } }
        let pending = try #require(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: f.binding.practiceID))
        #expect(!pending.localComplete && !pending.peerComplete)
        #expect(try f.command() == command)
        _ = try f.delete(command)
        #expect(!FileManager.default.fileExists(atPath: f.session().path))
        let store = try VideoMotionStore(base: f.phoneBase); defer { store.close() }
        #expect(throws: (any Error).self) { _ = try store.create(f.binding, authority: f.authority) }
        #expect(throws: (any Error).self) { _ = try store.read(f.binding) }
        #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: f.binding.practiceID)?.localComplete == true)
    }

    @Test func tombstonedInventoryRemainsDeletionOnlyAndCannotRestoreAccess() throws {
        let f = try VideoMotionG1Fixture(); try f.terminalMedia()
        var store = try VideoMotionStore(base: f.phoneBase)
        let retained = try store.read(f.binding)
        try store.retirePractice(f.binding, authority: f.authority, operationID: UUID())
        store.close(); store = try VideoMotionStore(base: f.phoneBase); defer { store.close() }
        #expect(try store.deletionInventory(practiceID: f.binding.practiceID, authority: f.authority) == [f.binding])
        #expect(throws: (any Error).self) { _ = try store.read(f.binding) }
        #expect(throws: (any Error).self) { _ = try store.readMedia(f.binding, current: f.phone.readSnapshot()) }
        #expect(throws: (any Error).self) { try store.publish(retained.next(), expectedDigest: retained.digest, authority: f.authority) }
        #expect(throws: (any Error).self) { _ = try store.mediaOutputURL(f.binding, sequence: 1) }
    }

    @Test(arguments: ["history", "witness", "symlink", "hardlink"])
    func corruptOrSubstitutedSessionCannotProduceDeletionCompletion(mode: String) throws {
        let f = try VideoMotionG1Fixture(), command = try f.command()
        let revision = f.session().appendingPathComponent("revision-000001.json")
        let outside = f.temporary.root.appendingPathComponent("outside")
        let original = try Data(contentsOf: revision); try original.write(to: outside)
        switch mode {
        case "history": try Data("corrupt".utf8).write(to: revision)
        case "witness":
            try Data("corrupt".utf8).write(to: f.session().deletingLastPathComponent()
                .appendingPathComponent(".used-" + f.binding.sessionID.uuidString.lowercased()))
        case "symlink":
            try FileManager.default.removeItem(at: revision)
            try FileManager.default.createSymbolicLink(at: revision, withDestinationURL: outside)
        default:
            try FileManager.default.removeItem(at: revision)
            #expect(link(outside.path, revision.path) == 0)
        }
        #expect(throws: (any Error).self) { _ = try f.delete(command) }
        #expect(try Data(contentsOf: outside) == original)
        #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: f.binding.practiceID)?.localComplete != true)
    }

    @Test func checkedReservationWithForeignOwnerCannotBeAttributedByPracticeUUIDAlone() throws {
        let f = try VideoMotionG1Fixture()
        let foreign = try OwnerPracticeIdentity.enrolled(ownerID: o6ID(800_099),
            phoneInstallationEpoch: o6Phone, watchInstallationEpoch: o6Watch,
            attestsWatchAccountOwner: true, acceptsMotionStudy: true, includesHeartRate: true,
            decisionID: ownerTestDecision, confirmedAtUnixSeconds: o6Wall, policyDigest: OwnerPracticePolicy.digest)
        #expect(foreign.ownerID != f.authority.ownerID)
        let draft = try PracticeSetupDraft(originInstallationEpoch: foreign.phoneInstallationEpoch,
            preparationID: UUID(), revision: 1, preferences: f.binding.preparation.draft.preferences)
        let binding = try VideoMotionBinding(sessionID: UUID(), recordingID: UUID(),
            preparation: OwnerPreparation(authority: foreign, practiceID: f.binding.practiceID, draft: draft),
            createdAtUnixSeconds: o6Wall, appBuild: "synthetic-foreign")
        // Historical create allowed these two identities to share a practice UUID.
        // Current create correctly rejects that new state. Retain a real donor's
        // canonical artifacts/inodes to exercise the historical rejection path.
        let donor = try VideoMotionStore(base: o8Directory(f.temporary.root, "foreign-donor"))
        let foreignOriginal = try donor.create(binding, authority: foreign)
        let donorDirectory = donor.directoryURL; donor.close()
        let namespace = f.session().deletingLastPathComponent()
        for name in [binding.sessionID.uuidString.lowercased(),
                     ".used-" + binding.sessionID.uuidString.lowercased(),
                     "recording-" + binding.recordingID.uuidString.lowercased()] {
            try FileManager.default.moveItem(at: donorDirectory.appendingPathComponent(name),
                                            to: namespace.appendingPathComponent(name))
        }
        let checked = try VideoMotionStore(base: f.phoneBase)
        let originalReadback = try checked.read(f.binding), foreignReadback = try checked.read(binding)
        checked.close()
        #expect(originalReadback.binding == f.binding && foreignReadback == foreignOriginal)
        let foreignDirectory = namespace.appendingPathComponent(binding.sessionID.uuidString.lowercased())
        let foreignBefore = try f.files(foreignDirectory)
        let before = try f.files(f.session())
        #expect(throws: (any Error).self) { _ = try f.command() }
        #expect(try f.files(f.session()) == before)
        let foreignAfter = try f.files(foreignDirectory)
        #expect(foreignAfter == foreignBefore)
    }

    @Test func replacedSessionAfterDurableIntentCannotBeRemovedOrAcknowledged() throws {
        let f = try VideoMotionG1Fixture(), command = try f.command()
        let original = f.temporary.root.appendingPathComponent("detached-original")
        #expect(throws: (any Error).self) {
            _ = try f.delete(command) { stage in
                if stage == .intentPersisted {
                    try FileManager.default.moveItem(at: f.session(), to: original)
                    try FileManager.default.createDirectory(at: f.session(), withIntermediateDirectories: false)
                    try Data("replacement must survive".utf8).write(to: f.session().appendingPathComponent("private"))
                }
            }
        }
        #expect(try Data(contentsOf: f.session().appendingPathComponent("private")) == Data("replacement must survive".utf8))
        #expect(FileManager.default.fileExists(atPath: original.path))
        #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: f.binding.practiceID)?.localComplete != true)
    }
}
