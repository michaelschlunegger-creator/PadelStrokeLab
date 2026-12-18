import CryptoKit
import Darwin
import Foundation
import Testing
@testable import PadelCore

// Separate heavyweight integration selection: sparse source files, bounded read buffers,
// and up to one 1-GiB output per serialized case. Root schedules this after disk review.
// These are opaque zero-byte synthetic media, never native playability evidence.
@Suite(.serialized) struct VideoMotionArchiveSelectedByteBoundaryTests {
    @Test(arguments: [-1, 0, 1])
    func exactExistingSelectedArchiveByteBoundaryReadsBackOrRejectsBeforeOutput(delta: Int) throws {
        let f = try VideoMotionG1Fixture(); try f.terminalMedia()
        let store = try VideoMotionStore(base: f.phoneBase)
        defer { store.close() }
        let initial = try store.readMedia(f.binding, current: f.phone.readSnapshot())
        let observedName = initial.unverifiedFileNames.first
        let firstName = try #require(observedName)
        let first = try store.mediaDirectoryURL(f.binding).appendingPathComponent(firstName)
        let second = try store.mediaOutputURL(f.binding, sequence: 1)
        try Data([0]).write(to: first); try Data([0]).write(to: second)
        let manifest = try initial.next(unverified: [first.lastPathComponent, second.lastPathComponent])
        try store.publishMedia(manifest, binding: f.binding, expectedDigest: initial.digest)
        store.close()
        let small = try prepare(f)
        let smallReport = try VideoMotionArchive.inspect(small.url)
        let smallMedia = smallReport.entries.filter { $0.name.hasPrefix("media/") }
        try #require(smallMedia.count == 2)
        // Only the two decimal byte-count widths change in the canonical header:
        // names, bindings, metadata and 64-character digest widths remain fixed.
        let oldWidths = smallMedia.reduce(0) { $0 + String($1.byteCount).count }
        let overhead = small.byteCount - smallMedia.reduce(0) { $0 + $1.byteCount } + 18 - oldWidths
        try VideoMotionArchive.discard(small, base: f.phoneBase)
        let firstBytes = 536_870_912
        let secondBytes = VideoMotionArchive.maximumBytes + delta - overhead - firstBytes
        try #require((100_000_000...536_870_912).contains(secondBytes))
        try extend(first, bytes: firstBytes); try extend(second, bytes: secondBytes)
        let witnesses = try [SparseExportWitness(first), SparseExportWitness(second)]
        if delta == 1 {
            #expect(throws: VideoMotionError.capacity) { _ = try prepare(f) }
        } else {
            let prepared = try prepare(f)
            #expect(prepared.byteCount == VideoMotionArchive.maximumBytes + delta)
            let report = try VideoMotionArchive.inspect(prepared.url)
            #expect(report.binding == f.binding && report.isPartial && report.rawOmitted && !report.mediaOmitted)
            let firstEntry = report.entries.first { $0.name == "media/" + first.lastPathComponent }
            let secondEntry = report.entries.first { $0.name == "media/" + second.lastPathComponent }
            let firstDigest = zeroDigest(bytes: firstBytes), secondDigest = zeroDigest(bytes: secondBytes)
            #expect(firstEntry?.byteCount == firstBytes && secondEntry?.byteCount == secondBytes)
            #expect(firstEntry?.sha256 == firstDigest)
            #expect(secondEntry?.sha256 == secondDigest)
            try VideoMotionArchive.discard(prepared, base: f.phoneBase)
        }
        let after = try [SparseExportWitness(first), SparseExportWitness(second)]
        let outputs = try FileManager.default.contentsOfDirectory(atPath: f.session().appendingPathComponent("staging/exports").path)
        #expect(after == witnesses && outputs.isEmpty)
    }

    private func prepare(_ f: VideoMotionG1Fixture) throws -> VideoMotionPreparedArchive {
        try VideoMotionArchive.prepare(base: f.phoneBase, binding: f.binding, raw: nil,
            includeMedia: true, allowPartial: true, current: { try f.phone.readSnapshot() })
    }
    private func extend(_ url: URL, bytes: Int) throws {
        let handle = try FileHandle(forWritingTo: url); defer { try? handle.close() }
        try handle.truncate(atOffset: UInt64(bytes))
    }
    private func zeroDigest(bytes: Int) -> String {
        let zeros = Data(repeating: 0, count: 65_536)
        var hash = SHA256(), remaining = bytes
        while remaining > 0 {
            let count = min(remaining, zeros.count)
            hash.update(data: zeros.prefix(count)); remaining -= count
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

private struct SparseExportWitness: Equatable {
    let device: Int64, inode: UInt64, bytes: Int64
    let modifiedSeconds: Int64, modifiedNanos: Int64, changedSeconds: Int64, changedNanos: Int64
    init(_ url: URL) throws {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw AnnotationFiles.error("open synthetic boundary source") }
        defer { close(fd) }
        var value = stat()
        guard fstat(fd, &value) == 0, value.st_mode & S_IFMT == S_IFREG, value.st_nlink == 1 else {
            throw VideoMotionError.integrity
        }
        device = Int64(value.st_dev); inode = UInt64(value.st_ino); bytes = Int64(value.st_size)
        modifiedSeconds = Int64(value.st_mtimespec.tv_sec); modifiedNanos = Int64(value.st_mtimespec.tv_nsec)
        changedSeconds = Int64(value.st_ctimespec.tv_sec); changedNanos = Int64(value.st_ctimespec.tv_nsec)
    }
}
