import CryptoKit
import Darwin
import Foundation
import Testing
@testable import PadelCore

// Step2B tests-first. The new inspector is a production read-only API, not a
// test-only validator. Missing API is the expected initial compilation RED.
@Suite(.serialized) struct OwnerPracticeArchiveOwnershipTests {
    private struct Tree: Equatable {
        var directories: Set<String> = []
        var files: [String: Data] = [:]
    }
    private func tree(_ root: URL) throws -> Tree {
        let enumerator = try #require(FileManager.default.enumerator(at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey]))
        var result = Tree()
        for case let url as URL in enumerator {
            let name = String(url.path.dropFirst(root.path.count + 1))
            let facts = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
            if facts.isDirectory == true { result.directories.insert(name) }
            else if facts.isRegularFile == true { result.files[name] = try Data(contentsOf: url) }
            else { Issue.record("Unexpected nonregular synthetic fixture entry: \(name)") }
        }
        return result
    }
    private func inspect(_ url: URL, root: URL, authority: OwnerPracticeIdentity? = nil,
                         practiceID: UUID = o6Practice, sizeDelta: Int = 0,
                         suppliedSize: Int? = nil) throws -> OwnerPracticeBundle.Parsed {
        let before = try tree(root), bytes = try Data(contentsOf: url)
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw AnnotationFiles.error("open ownership test archive") }
        defer { Darwin.close(fd) }
        var initial = stat(); #expect(fstat(fd, &initial) == 0)
        defer {
            var after = stat()
            #expect(fcntl(fd, F_GETFD) >= 0 && fstat(fd, &after) == 0, "Inspector must retain the caller's descriptor")
            #expect(initial.st_dev == after.st_dev && initial.st_ino == after.st_ino && initial.st_size == after.st_size)
            #expect((try? tree(root)) == before, "Read-only inspection changed source bytes or created a directory/file")
        }
        return try OwnerPracticeBundle.inspectOwnedArchive(fd, size: suppliedSize ?? (bytes.count + sizeDelta),
            authority: authority ?? o6Authority(), practiceID: practiceID)
    }
    private func parseOnly(_ url: URL) throws -> OwnerPracticeBundle.Parsed {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw AnnotationFiles.error("open shallow ownership fixture") }
        defer { Darwin.close(fd) }
        return try OwnerPracticeBundle.parse(fd, size: Data(contentsOf: url).count)
    }
    private func authority(owner: UUID = o6Owner, phone: UUID = o6Phone,
                           watch: UUID = o6Watch) throws -> OwnerPracticeIdentity {
        try .enrolled(ownerID: owner, phoneInstallationEpoch: phone, watchInstallationEpoch: watch,
            attestsWatchAccountOwner: true, acceptsMotionStudy: true, includesHeartRate: true,
            decisionID: o6ID(980_001), confirmedAtUnixSeconds: o6Wall, policyDigest: OwnerPracticePolicy.digest)
    }
    private func rewriteEnvelope(_ original: Data, domain: String,
                                 body transform: (inout [String: Any]) throws -> Void) throws -> Data {
        var envelope = try o6JSON(original), body = try #require(envelope["body"] as? [String: Any])
        try transform(&body)
        envelope["body"] = body
        envelope["sha256"] = try o6SHA(Data((domain + "\n").utf8) + o6CanonicalJSON(body))
        return try o6CanonicalJSON(envelope)
    }
    // Independent bounded synthetic mutator: never used on real user archives.
    private func rewriteRaw(_ original: Data, refreshMemberHashes: Bool = true,
                            mutate: (inout [String: Any], inout [String: Data]) throws -> Void) throws -> Data {
        #expect(original.prefix(8) == Data("PSLBND01".utf8))
        let length = original[8..<12].enumerated().reduce(0) { $0 | (Int($1.element) << (8 * $1.offset)) }
        var header = try o6JSON(original.subdata(in: 12..<(12 + length)))
        let entries = try #require(header["entries"] as? [[String: Any]])
        var offset = 12 + length, parts: [String: Data] = [:]
        for entry in entries {
            let name = try #require(entry["name"] as? String), count = try #require(entry["byteCount"] as? Int)
            parts[name] = original.subdata(in: offset..<(offset + count)); offset += count
        }
        #expect(offset == original.count - 32)
        try mutate(&header, &parts)
        var updated = try #require(header["entries"] as? [[String: Any]])
        for index in updated.indices {
            let name = try #require(updated[index]["name"] as? String), data = try #require(parts[name])
            updated[index]["byteCount"] = data.count
            if refreshMemberHashes { updated[index]["sha256"] = o6SHA(data) }
        }
        header["entries"] = updated
        let encoded = try o6CanonicalJSON(header)
        var encodedLength = UInt32(encoded.count).littleEndian, result = Data("PSLBND01".utf8)
        withUnsafeBytes(of: &encodedLength) { result.append(contentsOf: $0) }
        result.append(encoded)
        for entry in updated {
            let name = try #require(entry["name"] as? String)
            let bytes = try #require(parts[name])
            result.append(bytes)
        }
        result.append(contentsOf: SHA256.hash(data: result))
        return result
    }

    @Test(arguments: [1, 20], [false, true])
    func actualOwnerArchivesRetainExactReceiptsWithoutExtraction(count: Int, includeHeartRate: Bool) throws {
        let temporary = try RecordingDirectoryFixture()
        let source = try O8Fixture(o8Directory(temporary.root, "source"), count: count)
        let (bundle, receipt) = try source.write(heartRate: includeHeartRate ? .asRecorded : .excludedByOwner)
        let result = try inspect(bundle, root: temporary.root)
        #expect(result.receipt == receipt && result.manifest.recordingIDs == source.contexts.map(\.recordingID))
        #expect(result.manifest.heartRate == (includeHeartRate ? .included : .excluded))
    }

    @Test func absentHeartRateAndWithdrawnMatchingAuthorityRemainOwnershipEvidence() throws {
        let temporary = try RecordingDirectoryFixture()
        let source = try O8Fixture(o8Directory(temporary.root, "source"), count: 1, samples: false)
        let (bundle, receipt) = try source.write()
        let owner = try o6Authority()
        let withdrawn = try OwnerAuthorityMutation.withdraw(from: owner, decisionID: o6ID(980_002),
            confirmedAtUnixSeconds: o6Wall + 100).resolve(from: owner)
        #expect(!withdrawn.isCollectionAllowed)
        let result = try inspect(bundle, root: temporary.root, authority: withdrawn)
        #expect(result.receipt == receipt && result.manifest.heartRate == .absent)
    }

    @Test func actualMixedModeArchiveRetainsSchemaTwoContextOwnership() throws {
        let f = try VideoMotionG1Fixture(), snapshot = try #require(try f.addRaw())
        let bundle = f.temporary.root.appendingPathComponent("source.pslpractice")
        let result = try inspect(bundle, root: f.temporary.root, authority: f.authority)
        #expect(result.receipt == snapshot.receipt && result.manifest.recordingIDs == [f.binding.recordingID])
        #expect(snapshot.sets.first?.context.captureMode == .videoMotionMixedReferenceV1)
    }

    @Test func actualInterruptedWriterArchiveWithOpaquePendingMemberIsOwned() throws {
        let temporary = try RecordingDirectoryFixture()
        let source = try O8Fixture(o8Directory(temporary.root, "source"), count: 1, interrupted: true)
        let pending = source.paths.rawRoot.appendingPathComponent(source.contexts[0].recordingID.uuidString)
            .appendingPathComponent(".pending-" + o6ID(980_003).uuidString)
        try Data("opaque interrupted writer bytes; not valid samples".utf8).write(to: pending)
        let (bundle, receipt) = try source.write()
        let result = try inspect(bundle, root: temporary.root)
        #expect(result.receipt == receipt && result.manifest.status == .interrupted)
        let parts = try o8Wire(Data(contentsOf: bundle)).components
        let raw = try #require(parts[OwnerPracticeBundle.rawName(source.contexts[0].recordingID)])
        #expect(String(decoding: raw, as: UTF8.self).contains(".pending-" + o6ID(980_003).uuidString))
    }

    @Test(arguments: ["ownerID", "practiceID", "phoneInstallationEpoch", "watchInstallationEpoch"])
    func rehashedOuterScopeCannotRelabelHistoricalEvidence(field: String) throws {
        let temporary = try RecordingDirectoryFixture()
        let source = try O8Fixture(o8Directory(temporary.root, "source"), count: 1)
        let (bundle, _) = try source.write(), replacement = o6ID(981_000)
        let changed = try o8Rewrite(Data(contentsOf: bundle)) { body, _ in
            body[field] = replacement.uuidString
            if field == "practiceID" {
                var entries = try #require(body["components"] as? [[String: Any]])
                for index in entries.indices where ["PSLOwnerPracticeEvidence1", "PSLOwnerPracticeTelemetry1"].contains(entries[index]["schema"] as? String ?? "") {
                    entries[index]["identity"] = replacement.uuidString
                }
                body["components"] = entries
            }
        }
        let altered = temporary.root.appendingPathComponent("outer-\(field).pslpractice"); try changed.write(to: altered)
        _ = try parseOnly(altered) // Proves this is beyond the old outer checksum reader.
        let expected = try authority(owner: field == "ownerID" ? replacement : o6Owner,
            phone: field == "phoneInstallationEpoch" ? replacement : o6Phone,
            watch: field == "watchInstallationEpoch" ? replacement : o6Watch)
        #expect(throws: (any Error).self) {
            _ = try inspect(altered, root: temporary.root, authority: expected,
                practiceID: field == "practiceID" ? replacement : o6Practice)
        }
    }

    @Test(arguments: ["otherSetContext", "foreignContext", "evidenceContext"])
    func independentlyRehashedInnerContextAndEvidenceDisagreementRejects(mode: String) throws {
        let temporary = try RecordingDirectoryFixture()
        let source = try O8Fixture(o8Directory(temporary.root, "source"), count: 2)
        let (bundle, _) = try source.write(), originalContext = source.contexts[0]
        let foreign = try OwnerRecordingContext.bind(rawMetadataBytes: RecordingChunkCodec.encodeMetadata(originalContext.metadata),
            authority: authority(owner: o6ID(982_000)), practiceID: o6Practice,
            acceptedSetup: originalContext.acceptedSetup, generations: originalContext.generations).context
        let changed = try o8Rewrite(Data(contentsOf: bundle)) { body, parts in
            if mode == "evidenceContext" {
                try o8ChangeComponent(&body, &parts, schema: "PSLOwnerPracticeEvidence1") { evidence in
                    try rewriteEnvelope(evidence, domain: "PSLOwnerPracticeEvidence1") { evidenceBody in
                        let projectionText = try #require(evidenceBody["projection"] as? String)
                        let projection = try #require(Data(base64Encoded: projectionText))
                        evidenceBody["projection"] = try rewriteEnvelope(projection, domain: "PSLOwnerPracticeTelemetry1") { projectionBody in
                            var sets = try #require(projectionBody["sets"] as? [[String: Any]])
                            sets[0]["context"] = try foreign.encoded().base64EncodedString(); projectionBody["sets"] = sets
                        }.base64EncodedString()
                    }
                }
            } else {
                try o8ChangeComponent(&body, &parts, schema: "PSLOwnerContext1") { _ in
                    try (mode == "foreignContext" ? foreign : source.contexts[1]).encoded()
                }
            }
        }
        let altered = temporary.root.appendingPathComponent("context-\(mode).pslpractice"); try changed.write(to: altered)
        _ = try parseOnly(altered)
        #expect(throws: (any Error).self) { _ = try inspect(altered, root: temporary.root) }
    }

    @Test(arguments: ["metadataID", "metadataDigest", "rawHeaderID", "innerFooter", "innerMemberHash", "duplicateMember", "unsafeMember", "missingOwnerLabels"])
    func nestedRawIdentityAndStructureRemainCheckedAfterBothEnvelopesAreRehashed(mode: String) throws {
        let temporary = try RecordingDirectoryFixture()
        let source = try O8Fixture(o8Directory(temporary.root, "source"), count: 1)
        let (bundle, _) = try source.write()
        let changed = try o8Rewrite(Data(contentsOf: bundle)) { body, parts in
            try o8ChangeComponent(&body, &parts, schema: "PSLBND01") { raw in
                if mode == "missingOwnerLabels" { return try o8RawWithoutLabels(raw) }
                if mode == "innerFooter" { var broken = raw; broken[broken.count - 1] ^= 1; return broken }
                if mode == "innerMemberHash" {
                    return try rewriteRaw(raw, refreshMemberHashes: false) { _, members in
                        let name = try #require(members.keys.sorted().first { $0.hasPrefix("raw/chunk-") })
                        var changed = try #require(members[name]); changed[0] ^= 1; members[name] = changed
                    }
                }
                return try rewriteRaw(raw) { header, members in
                    switch mode {
                    case "metadataID", "metadataDigest":
                        var metadata = try o6JSON(#require(members["raw/metadata.json"]))
                        if mode == "metadataID" { metadata["recordingID"] = o6ID(983_000).uuidString }
                        else { metadata["deviceModel"] = "different canonical synthetic model" }
                        let encoded = try o6CanonicalJSON(metadata); members["raw/metadata.json"] = encoded
                        var manifest = try o6JSON(#require(members["raw/manifest.json"]))
                        manifest["metadataSHA256"] = o6SHA(encoded)
                        if mode == "metadataID" { manifest["recordingID"] = o6ID(983_000).uuidString }
                        members["raw/manifest.json"] = try o6CanonicalJSON(manifest)
                    case "rawHeaderID": header["recordingID"] = o6ID(983_001).uuidString
                    case "duplicateMember":
                        var entries = try #require(header["entries"] as? [[String: Any]])
                        entries.insert(entries[0], at: 0); header["entries"] = entries
                    case "unsafeMember":
                        var entries = try #require(header["entries"] as? [[String: Any]])
                        let index = try #require(entries.firstIndex { ($0["name"] as? String)?.hasPrefix("raw/chunk-") == true })
                        let old = try #require(entries[index]["name"] as? String)
                        members["raw/../outside"] = members.removeValue(forKey: old)
                        entries[index]["name"] = "raw/../outside"; header["entries"] = entries
                    default: break
                    }
                }
            }
        }
        let altered = temporary.root.appendingPathComponent("raw-\(mode).pslpractice"); try changed.write(to: altered)
        _ = try parseOnly(altered)
        #expect(throws: (any Error).self) { _ = try inspect(altered, root: temporary.root) }
    }

    @Test(arguments: ["truncated", "trailing", "outerFooter", "unsupportedVersion"])
    func malformedOuterArchiveNeverReturnsOwnership(mode: String) throws {
        let temporary = try RecordingDirectoryFixture()
        let source = try O8Fixture(o8Directory(temporary.root, "source"), count: 1)
        let (bundle, _) = try source.write(); var bytes = try Data(contentsOf: bundle)
        switch mode {
        case "truncated": bytes.removeLast()
        case "trailing": bytes.append(0)
        case "outerFooter": bytes[bytes.count - 1] ^= 1
        default: bytes = try o8Rewrite(bytes) { body, _ in body["schemaVersion"] = 2 }
        }
        let altered = temporary.root.appendingPathComponent("outer-\(mode).pslpractice"); try bytes.write(to: altered)
        #expect(throws: (any Error).self) { _ = try inspect(altered, root: temporary.root) }
    }

    @Test(arguments: [-1, 1, Int.max])
    func actualRegularFileSizeMustEqualBoundedSuppliedSize(difference: Int) throws {
        let temporary = try RecordingDirectoryFixture()
        let source = try O8Fixture(o8Directory(temporary.root, "source"), count: 1)
        let (bundle, _) = try source.write()
        #expect(throws: (any Error).self) {
            _ = try inspect(bundle, root: temporary.root, sizeDelta: difference == Int.max ? 0 : difference,
                suppliedSize: difference == Int.max ? Int.max : nil)
        }
    }

    @Test func nonRegularDescriptorRejectsWithoutConsumingOrClosingCallerOwnership() throws {
        let temporary = try RecordingDirectoryFixture(), before = try tree(temporary.root)
        let fd = Darwin.open(temporary.root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw AnnotationFiles.error("open directory ownership fixture") }
        defer { Darwin.close(fd) }
        #expect(throws: (any Error).self) {
            _ = try OwnerPracticeBundle.inspectOwnedArchive(fd, size: 44, authority: o6Authority(), practiceID: o6Practice)
        }
        #expect(fcntl(fd, F_GETFD) >= 0)
        #expect(try tree(temporary.root) == before)
    }
}
