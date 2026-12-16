import CryptoKit
import Foundation
import Testing
@testable import PadelCore

struct RecordingInspectionEvidenceTests {
    @Test(arguments: [false, true])
    func verifiedDigestIdentifiesExactInspectedManifestWithoutMutatingFiles(finalized: Bool) throws {
        let fixture = try RecordingDirectoryFixture()
        let store = try makeStore(fixture)
        if finalized { try store.finalize(stopRequestTimestamp: 12, reason: .userStopped) }
        let before = try fixture.snapshot()
        let expected = sha256(try #require(before["manifest.json"]))

        let report = try fixture.inspect()

        #expect(report.status == (finalized ? .finalized : .interrupted))
        #expect(report.issues.isEmpty)
        #expect(report.chunks.count == 2)
        #expect(report.verifiedManifestDigest == expected)
        #expect(try fixture.snapshot() == before)
    }

    @Test func noncanonicalWhitespaceEncodingIsRejectedWithoutVerifiedDigest() throws {
        let fixture = try RecordingDirectoryFixture()
        let store = try makeStore(fixture)
        try store.finalize(stopRequestTimestamp: 12, reason: .userStopped)
        let manifest = fixture.session.appendingPathComponent("manifest.json")
        let original = try Data(contentsOf: manifest)
        let originalReport = try fixture.inspect()
        let differentlyEncoded = Data(" \n\t".utf8) + original + Data("\n ".utf8)
        #expect(differentlyEncoded != original)
        try differentlyEncoded.write(to: manifest)
        let before = try fixture.snapshot()

        let report = try fixture.inspect()

        #expect(report.status == .corrupt)
        #expect(report.issues.contains { $0.kind == .corrupt && $0.fileName == "manifest.json" })
        #expect(report.metadata == originalReport.metadata)
        #expect(report.chunks == originalReport.chunks)
        #expect(report.finalization == nil)
        #expect(report.verifiedManifestDigest == nil)
        #expect(sha256(differentlyEncoded) != sha256(original))
        #expect(originalReport.verifiedManifestDigest == sha256(original))
        #expect(try fixture.snapshot() == before)
    }

    @Test func acceptedCanonicalManifestTransitionProducesDigestOfNewExactBytes() throws {
        let fixture = try RecordingDirectoryFixture()
        let store = try makeStore(fixture)
        let manifest = fixture.session.appendingPathComponent("manifest.json")
        let original = try Data(contentsOf: manifest)
        let originalReport = try fixture.inspect()
        try store.finalize(stopRequestTimestamp: 12, reason: .userStopped)
        let finalized = try Data(contentsOf: manifest)
        let before = try fixture.snapshot()

        let report = try fixture.inspect()

        #expect(finalized != original)
        #expect(originalReport.status == .interrupted)
        #expect(originalReport.finalization == nil)
        #expect(report.status == .finalized)
        #expect(report.finalization != nil)
        #expect(report.issues.isEmpty)
        #expect(report.metadata == originalReport.metadata)
        #expect(report.chunks == originalReport.chunks)
        #expect(report.verifiedManifestDigest == sha256(finalized))
        #expect(report.verifiedManifestDigest != originalReport.verifiedManifestDigest)
        #expect(originalReport.verifiedManifestDigest == sha256(original))
        #expect(try fixture.snapshot() == before)
    }

    @Test(arguments: [
        "manifestMissing", "manifestMalformed", "manifestIdentity", "manifestMetadata",
        "manifestDescriptor", "metadataMissing", "metadataMalformed", "metadataChanged",
        "chunkCorrupt", "chunkMissing", "partial", "orphan", "unexpected"
    ])
    func incompleteOrInconsistentInspectionNeverProvidesVerifiedDigest(mode: String) throws {
        let fixture = try RecordingDirectoryFixture()
        let store = try makeStore(fixture)
        try store.finalize(stopRequestTimestamp: 12, reason: .userStopped)
        let manifest = fixture.session.appendingPathComponent("manifest.json")
        let metadata = fixture.session.appendingPathComponent("metadata.json")
        let chunk = fixture.session.appendingPathComponent("chunk-1-0.bin")
        switch mode {
        case "manifestMissing": try FileManager.default.removeItem(at: manifest)
        case "manifestMalformed": try Data("{".utf8).write(to: manifest)
        case "manifestIdentity":
            try changeManifest(manifest) { $0["recordingID"] = UUID().uuidString }
        case "manifestMetadata":
            try changeManifest(manifest) { $0["metadataSHA256"] = String(repeating: "0", count: 64) }
        case "manifestDescriptor":
            try changeManifest(manifest) { object in
                var chunks = try #require(object["chunks"] as? [[String: Any]])
                chunks[0]["sampleCount"] = 3
                object["chunks"] = chunks
            }
        case "metadataMissing": try FileManager.default.removeItem(at: metadata)
        case "metadataMalformed": try Data("{".utf8).write(to: metadata)
        case "metadataChanged":
            try RecordingChunkCodec.encodeMetadata(recordingMetadata(appBuild: "changed-build")).write(to: metadata)
        case "chunkCorrupt":
            var bytes = try Data(contentsOf: chunk)
            bytes[75] ^= 1
            try bytes.write(to: chunk)
        case "chunkMissing": try FileManager.default.removeItem(at: chunk)
        case "partial": try Data([1]).write(to: fixture.session.appendingPathComponent(".pending-evidence"))
        case "orphan":
            let bytes = try RecordingChunkCodec.encode(recordingChunk(sequence: 1, times: [11]))
            try bytes.write(to: fixture.session.appendingPathComponent("chunk-1-1.bin"))
        default: try Data([1]).write(to: fixture.session.appendingPathComponent("unexpected"))
        }
        let before = try fixture.snapshot()

        let report = try fixture.inspect()

        #expect(!report.issues.isEmpty)
        #expect(report.status != .finalized)
        #expect(report.verifiedManifestDigest == nil)
        #expect(try fixture.snapshot() == before)
    }

    @Test(arguments: ["bytes", "entries"])
    func inspectionLimitsNeverProvideVerifiedDigest(limit: String) throws {
        let fixture = try RecordingDirectoryFixture()
        let store = try makeStore(fixture)
        try store.finalize(stopRequestTimestamp: 12, reason: .userStopped)
        let before = try fixture.snapshot()
        let budget = try limit == "bytes"
            ? RecordingInspectionBudget(maximumBytes: before.values.reduce(0) { $0 + $1.count } - 1)
            : RecordingInspectionBudget(maximumEntries: before.count - 1)

        let report = try fixture.inspect(budget: budget)

        #expect(report.status == .limited)
        #expect(report.issues.contains { $0.kind == .limit })
        #expect(report.verifiedManifestDigest == nil)
        #expect(try fixture.snapshot() == before)
    }

    @Test func verifiedManifestIdentityAloneDoesNotProveAnyCapturedSamples() throws {
        let fixture = try RecordingDirectoryFixture()
        _ = try RecordingStore.create(root: fixture.root, metadata: recordingMetadata())
        let before = try fixture.snapshot()

        let report = try fixture.inspect()

        #expect(report.status == .interrupted)
        #expect(report.chunks.isEmpty)
        #expect(report.issues.isEmpty)
        #expect(report.verifiedManifestDigest == sha256(try #require(before["manifest.json"])))
    }

    private func makeStore(_ fixture: RecordingDirectoryFixture) throws -> RecordingStore {
        let store = try RecordingStore.create(root: fixture.root, metadata: recordingMetadata())
        try store.append(recordingChunk())
        try store.append(recordingChunk(stream: .deviceMotion, times: [10.15, 10.3]))
        return store
    }

    private func changeManifest(_ url: URL, _ mutate: (inout [String: Any]) throws -> Void) throws {
        var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        try mutate(&object)
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]).write(to: url)
    }

    private func sha256(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
}
