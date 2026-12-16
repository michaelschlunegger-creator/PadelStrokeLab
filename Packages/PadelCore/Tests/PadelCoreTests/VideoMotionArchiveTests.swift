import CryptoKit
import Darwin
import Foundation
import Testing
@testable import PadelCore

// G1 proposed API: prepare(base:binding:raw:includeMedia:allowPartial:current:),
// inspect(URL), publicationURL(prepared,base:current:). Prepared has url/sha256/
// byteCount; inspection has binding/isPartial/mediaOmitted/rawOmitted/
// unverifiedMedia/includesHeartRate/entries; entries have name/byteCount/sha256.
// Every output/scratch file is owned by this checked session's staging directory.
// Wire contract: PSLVID01 + UInt32 LE canonical JSON header length + header +
// ordered entry bytes + SHA256(prefix). Header has bindingBytes, isPartial,
// mediaOmitted, rawOmitted and entries [{name,byteCount,sha256}].
// The archive reader verifies bytes/facts; it makes no native playback claim.
@Suite(.serialized) struct VideoMotionArchiveTests {
    private func sha(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    private func current(_ authority: OwnerPracticeIdentity?, motionBlocked: Bool = false,
                         heartRateBlocked: Bool = false) -> OwnerChannelSnapshot {
        .init(storeInstanceID: UUID(), authority: authority, acknowledged: nil, latest: nil,
            retainedTransitionCount: 0, journalByteCount: 0, pending: nil, phonePractice: nil,
            unqueuedRestriction: .none, admissionBlocked: true,
            motionAccessBlocked: motionBlocked, heartRateAccessBlocked: heartRateBlocked)
    }

    @Test func archiveRetainsCheckedRawOriginalHistoryAndMediaBytesAndReadsBackIndependently() throws {
        let f = try VideoMotionG1Fixture(); try f.terminalMedia(partial: false)
        let raw = try #require(try f.addRaw()), sourceBefore = try f.files(raw.directoryURL)
        let videoBefore = try f.files(f.session())
        #expect(!FileManager.default.fileExists(atPath: f.phonePaths.rawRoot.appendingPathComponent(f.binding.recordingID.uuidString).path))

        let prepared = try VideoMotionArchive.prepare(base: f.phoneBase, binding: f.binding, raw: raw,
            includeMedia: true, allowPartial: false, current: { try f.phone.readSnapshot() })
        let report = try VideoMotionArchive.inspect(prepared.url)
        #expect(report.binding == f.binding && !report.isPartial && !report.rawOmitted && !report.mediaOmitted)
        #expect(!report.includesHeartRate && report.unverifiedMedia.isEmpty)
        #expect(prepared.url.path.hasPrefix(f.session().appendingPathComponent("staging").path + "/"))
        #expect(prepared.sha256 == sha(try Data(contentsOf: prepared.url)))
        #expect(prepared.byteCount == (try Data(contentsOf: prepared.url)).count)
        let rawName = "components/" + OwnerPracticeBundle.rawName(f.binding.recordingID)
        let rawBytes = try #require(sourceBefore[rawName])
        let rawEntry = try #require(report.entries.first { $0.name == "raw.pslrecording" })
        #expect(rawEntry.byteCount == rawBytes.count && rawEntry.sha256 == sha(rawBytes))
        for (name, bytes) in videoBefore where name.hasPrefix("revision-") || name.hasPrefix("staging/media") {
            if name == "staging/.media-witness" { continue }
            let archiveName = name.hasPrefix("revision-") ? "session/" + name : String(name.dropFirst(8))
            let entry = try #require(report.entries.first { $0.name == archiveName })
            #expect(entry.byteCount == bytes.count && entry.sha256 == sha(bytes))
        }
        #expect(try f.files(raw.directoryURL) == sourceBefore)
        #expect(try VideoMotionArchive.publicationURL(prepared, base: f.phoneBase, current: { try f.phone.readSnapshot() }) == prepared.url)
    }

    @Test func terminalPartialAndMediaOmissionRequireExplicitChoiceAndKeepUnverifiedFacts() throws {
        let f = try VideoMotionG1Fixture(); try f.terminalMedia()
        #expect(throws: (any Error).self) {
            _ = try VideoMotionArchive.prepare(base: f.phoneBase, binding: f.binding, raw: nil,
                includeMedia: true, allowPartial: false, current: { try f.phone.readSnapshot() })
        }
        for includeMedia in [true, false] {
            let prepared = try VideoMotionArchive.prepare(base: f.phoneBase, binding: f.binding, raw: nil,
                includeMedia: includeMedia, allowPartial: true, current: { try f.phone.readSnapshot() })
            let report = try VideoMotionArchive.inspect(prepared.url)
            #expect(report.isPartial && report.rawOmitted && report.mediaOmitted == !includeMedia)
            #expect(report.unverifiedMedia == ["segment-0000.pending.mov"])
            #expect(report.entries.contains { $0.name == "media/segment-0000.pending.mov" } == includeMedia)
            #expect(report.entries.contains { $0.name == "media-index/revision-000002.json" })
            #expect(!report.entries.contains { $0.name.contains("exports/") })
        }
    }

    @Test(arguments: ["reserved", "recording", "writerLease", "rawLease"])
    func activeOrLeasedCaptureCannotPrepareAnArchive(mode: String) throws {
        let f = try VideoMotionG1Fixture()
        var writer: VideoMotionStore?, rawLease: RecordingCaptureLease?
        var source: OwnerPracticeBundleSnapshot?
        if mode == "recording" {
            let store = try VideoMotionStore(base: f.phoneBase)
            let initial = try store.read(f.binding)
            _ = try store.beginMedia(f.binding, authority: f.authority, configuration: .init(), generation: UUID())
            try store.publish(initial.next(retention: .closed), expectedDigest: initial.digest, authority: f.authority)
            store.close()
        } else if mode != "reserved" {
            try f.terminalMedia(partial: false); source = try f.addRaw()
            if mode == "writerLease" { writer = try VideoMotionStore(base: f.phoneBase) }
            else { rawLease = try RecordingCaptureLease(recordingID: f.binding.recordingID, rawRoot: #require(source).rawRoot) }
        }
        defer { writer?.close(); withExtendedLifetime(rawLease) {} }
        #expect(throws: (any Error).self) {
            _ = try VideoMotionArchive.prepare(base: f.phoneBase, binding: f.binding, raw: source,
                includeMedia: true, allowPartial: true, current: { try f.phone.readSnapshot() })
        }
    }

    @Test func preparedArchiveSurvivesNormalEndAndHeartRateOnlyRestrictionsWithoutExportingHealth() throws {
        let f = try VideoMotionG1Fixture(); try f.terminalMedia(partial: false)
        let raw = try #require(try f.addRaw(heartRate: .asRecorded))
        let prepared = try VideoMotionArchive.prepare(base: f.phoneBase, binding: f.binding, raw: raw,
            includeMedia: true, allowPartial: false, current: { try f.phone.readSnapshot() })
        let end = try OwnerAuthorityMutation.retirePractice(from: f.authority, practiceID: f.binding.practiceID,
            mutationID: UUID()).resolve(from: f.authority)
        let noHR = try OwnerAuthorityMutation.heartRate(from: f.authority, allowed: false, decisionID: UUID(),
            confirmedAtUnixSeconds: o6Wall + 40).resolve(from: f.authority)
        for owner in [end, noHR] {
            #expect(try VideoMotionArchive.publicationURL(prepared, base: f.phoneBase,
                current: { current(owner, heartRateBlocked: true) }) == prepared.url)
        }
        let report = try VideoMotionArchive.inspect(prepared.url)
        #expect(!report.includesHeartRate)
        #expect(!report.entries.contains { $0.name.contains("telemetry") || $0.name.contains("health") })
    }

    @Test(arguments: ["withdrawn", "reconsented", "foreign", "motionFence", "tombstone"])
    func permissionIsRecheckedForPreparedArchiveAndCannotBeRevived(mode: String) throws {
        let f = try VideoMotionG1Fixture(); try f.terminalMedia()
        let prepared = try VideoMotionArchive.prepare(base: f.phoneBase, binding: f.binding, raw: nil,
            includeMedia: true, allowPartial: true, current: { try f.phone.readSnapshot() })
        let withdrawn = try OwnerAuthorityMutation.withdraw(from: f.authority, decisionID: UUID(),
            confirmedAtUnixSeconds: o6Wall + 40).resolve(from: f.authority)
        var owner = f.authority
        switch mode {
        case "withdrawn": owner = withdrawn
        case "reconsented":
            owner = try OwnerAuthorityMutation.reconsent(from: withdrawn, includesHeartRate: false,
                acknowledgesWithdrawal: true, decisionID: UUID(), confirmedAtUnixSeconds: o6Wall + 50).resolve(from: withdrawn)
        case "foreign":
            owner = try OwnerPracticeIdentity.enrolled(ownerID: o6ID(800_099),
                phoneInstallationEpoch: o6Phone, watchInstallationEpoch: o6Watch,
                attestsWatchAccountOwner: true, acceptsMotionStudy: true, includesHeartRate: true,
                decisionID: ownerTestDecision, confirmedAtUnixSeconds: o6Wall, policyDigest: OwnerPracticePolicy.digest)
            #expect(owner.ownerID != f.authority.ownerID)
        case "tombstone":
            let store = try VideoMotionStore(base: f.phoneBase)
            try store.retirePractice(f.binding, authority: f.authority, operationID: UUID()); store.close()
        default: break
        }
        let denied = current(owner, motionBlocked: mode == "motionFence")
        #expect(throws: (any Error).self) {
            _ = try VideoMotionArchive.publicationURL(prepared, base: f.phoneBase, current: { denied })
        }
        #expect(throws: (any Error).self) {
            _ = try VideoMotionArchive.prepare(base: f.phoneBase, binding: f.binding, raw: nil,
                includeMedia: true, allowPartial: true, current: { denied })
        }
    }

    @Test func authorityChangeAfterStagingPreventsSuccessfulPreparation() throws {
        let f = try VideoMotionG1Fixture(); try f.terminalMedia()
        let withdrawn = try OwnerAuthorityMutation.withdraw(from: f.authority, decisionID: UUID(),
            confirmedAtUnixSeconds: o6Wall + 40).resolve(from: f.authority)
        var reads = 0
        #expect(throws: (any Error).self) {
            _ = try VideoMotionArchive.prepare(base: f.phoneBase, binding: f.binding, raw: nil,
                includeMedia: true, allowPartial: true, current: {
                    reads += 1
                    return current(reads == 1 ? f.authority : withdrawn)
                })
        }
        #expect(reads >= 2)
        _ = try f.delete(f.command())
        #expect(!FileManager.default.fileExists(atPath: f.session().path))
    }

    @Test(arguments: ["corrupt", "truncated", "trailing", "path", "duplicate", "identity", "falseComplete", "oversized"])
    func independentReadbackAndPublicationRejectCorruptOrUnboundedArchives(mode: String) throws {
        let f = try VideoMotionG1Fixture(); try f.terminalMedia()
        let prepared = try VideoMotionArchive.prepare(base: f.phoneBase, binding: f.binding, raw: nil,
            includeMedia: true, allowPartial: true, current: { try f.phone.readSnapshot() })
        var bytes = try Data(contentsOf: prepared.url)
        switch mode {
        case "corrupt": bytes[bytes.count - 40] ^= 1
        case "truncated": bytes.removeLast()
        case "trailing": bytes.append(0)
        case "path", "duplicate":
            bytes = try changedHeader(bytes) { header in
                var entries = try #require(header["entries"] as? [[String: Any]])
                entries[0]["name"] = mode == "path" ? "../outside" : entries[1]["name"]
                header["entries"] = entries
            }
        case "identity":
            let foreign = try VideoMotionBinding(sessionID: UUID(), recordingID: f.binding.recordingID,
                preparation: f.binding.preparation, createdAtUnixSeconds: f.binding.createdAtUnixSeconds,
                appBuild: f.binding.appBuild)
            bytes = try changedHeader(bytes) { $0["bindingBytes"] = try foreign.encoded().base64EncodedString() }
        case "falseComplete": bytes = try changedHeader(bytes) { $0["isPartial"] = false }
        default: break
        }
        try bytes.write(to: prepared.url)
        if mode == "oversized" {
            let handle = try FileHandle(forWritingTo: prepared.url); defer { try? handle.close() }
            try handle.truncate(atOffset: UInt64(VideoMotionArchive.maximumBytes) + 1)
        }
        #expect(throws: (any Error).self) { _ = try VideoMotionArchive.inspect(prepared.url) }
        #expect(throws: (any Error).self) {
            _ = try VideoMotionArchive.publicationURL(prepared, base: f.phoneBase, current: { try f.phone.readSnapshot() })
        }
    }

    @Test func checkedSnapshotAndPreparedPathsCannotBeSubstituted() throws {
        let f = try VideoMotionG1Fixture(); try f.terminalMedia(partial: false)
        let raw = try #require(try f.addRaw())
        let forged = OwnerPracticeBundleSnapshot(receipt: raw.receipt, scope: raw.scope, status: raw.status,
            heartRate: raw.heartRate, absenceReasons: raw.absenceReasons, sets: raw.sets, telemetry: raw.telemetry,
            directoryURL: raw.directoryURL, rawRoot: f.phonePaths.rawRoot, notesRoot: raw.notesRoot)
        #expect(throws: (any Error).self) {
            _ = try VideoMotionArchive.prepare(base: f.phoneBase, binding: f.binding, raw: forged,
                includeMedia: true, allowPartial: false, current: { try f.phone.readSnapshot() })
        }
        let prepared = try VideoMotionArchive.prepare(base: f.phoneBase, binding: f.binding, raw: raw,
            includeMedia: true, allowPartial: false, current: { try f.phone.readSnapshot() })
        let outside = f.temporary.root.appendingPathComponent("independent-copy")
        try FileManager.default.copyItem(at: prepared.url, to: outside)
        try FileManager.default.removeItem(at: prepared.url)
        try FileManager.default.createSymbolicLink(at: prepared.url, withDestinationURL: outside)
        #expect(throws: (any Error).self) {
            _ = try VideoMotionArchive.publicationURL(prepared, base: f.phoneBase, current: { try f.phone.readSnapshot() })
        }
    }

    @Test func completedDeletionRemovesPreparedExportsAndBlocksLatePublication() throws {
        let f = try VideoMotionG1Fixture(); try f.terminalMedia()
        let prepared = try VideoMotionArchive.prepare(base: f.phoneBase, binding: f.binding, raw: nil,
            includeMedia: true, allowPartial: true, current: { try f.phone.readSnapshot() })
        _ = try f.delete(f.command())
        #expect(!FileManager.default.fileExists(atPath: prepared.url.path))
        #expect(throws: (any Error).self) {
            _ = try VideoMotionArchive.publicationURL(prepared, base: f.phoneBase, current: { try f.phone.readSnapshot() })
        }
    }

    private func changedHeader(_ data: Data, mutate: (inout [String: Any]) throws -> Void) throws -> Data {
        #expect(data.prefix(8) == Data("PSLVID01".utf8))
        let length = data[8..<12].enumerated().reduce(0) { $0 | (Int($1.element) << ($1.offset * 8)) }
        var header = try #require(JSONSerialization.jsonObject(with: data[12..<(12 + length)]) as? [String: Any])
        try mutate(&header)
        let encoded = try JSONSerialization.data(withJSONObject: header, options: [.sortedKeys, .withoutEscapingSlashes])
        var result = Data("PSLVID01".utf8), size = UInt32(encoded.count).littleEndian
        withUnsafeBytes(of: &size) { result.append(contentsOf: $0) }
        result.append(encoded); result.append(data[(12 + length)..<(data.count - 32)])
        result.append(contentsOf: SHA256.hash(data: result))
        return result
    }
}
