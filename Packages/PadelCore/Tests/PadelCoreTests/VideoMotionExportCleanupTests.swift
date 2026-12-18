import Foundation
import Testing
@testable import PadelCore

// Existing API only: eligible for a runtime baseline before any new lease API.
@Suite(.serialized) struct VideoMotionExportCleanupTests {
    @Test(arguments: ["cancelled", "withdrawn"])
    func failedPreparationRemovesOnlyItsOwnScratch(reason: String) throws {
        let f = try ExportLifecycleFixture()
        try FileManager.default.createDirectory(at: f.exports, withIntermediateDirectories: true)
        let unknown = f.exports.appendingPathComponent("unknown-owner.bin")
        try Data("preserve unknown bytes".utf8).write(to: unknown)
        let before = try f.value.files(f.exports), originals = try f.originals()
        let withdrawn = try OwnerAuthorityMutation.withdraw(from: f.value.authority, decisionID: UUID(),
            confirmedAtUnixSeconds: o6Wall + 40).resolve(from: f.value.authority)
        var reads = 0
        #expect(throws: (any Error).self) {
            _ = try VideoMotionArchive.prepare(base: f.value.phoneBase, binding: f.value.binding, raw: f.raw,
                includeMedia: true, allowPartial: false, current: {
                    reads += 1
                    if reads > 1 && reason == "cancelled" { throw CancellationError() }
                    return f.snapshot(reads > 1 ? withdrawn : f.value.authority)
                })
        }
        #expect(reads >= 2, "Failure must occur after archive staging and independent readback")
        let after = try f.value.files(f.exports), originalsAfter = try f.originals()
        #expect(after == before, "No owned pending export may survive; unknown siblings stay")
        #expect(originalsAfter == originals)
        let retry = try f.prepare()
        let retryReport = try VideoMotionArchive.inspect(retry.url)
        #expect(retryReport.binding == f.value.binding)
    }

    @Test(arguments: [false, true])
    func cooperativeCancellationCannotPublishAPreparedArchive(afterReadback: Bool) async throws {
        let f = try ExportLifecycleFixture(), originals = try f.originals()
        let result = await Task.detached {
            var reads = 0
            return try VideoMotionArchive.prepare(base: f.value.phoneBase, binding: f.value.binding, raw: f.raw,
                includeMedia: true, allowPartial: false, current: {
                    reads += 1
                    if reads == (afterReadback ? 2 : 1) { withUnsafeCurrentTask { $0?.cancel() } }
                    return f.snapshot(f.value.authority)
                })
        }.result
        switch result {
        case .success: Issue.record("Cancelled production preparation returned a publication candidate")
        case .failure(let error): #expect(error is CancellationError)
        }
        let exportsAfter = try f.value.files(f.exports), originalsAfter = try f.originals()
        #expect(exportsAfter.isEmpty)
        #expect(originalsAfter == originals)
    }

    @Test func replacedExportNamespacePreservesBothOriginalAndReplacementBytes() throws {
        let f = try ExportLifecycleFixture()
        let moved = f.value.temporary.root.appendingPathComponent("moved-exports")
        var reads = 0, pinned: [String: Data] = [:]
        #expect(throws: (any Error).self) {
            _ = try VideoMotionArchive.prepare(base: f.value.phoneBase, binding: f.value.binding, raw: f.raw,
                includeMedia: true, allowPartial: false, current: {
                    reads += 1
                    if reads == 2 {
                        pinned = try f.value.files(f.exports)
                        try FileManager.default.moveItem(at: f.exports, to: moved)
                        try FileManager.default.createDirectory(at: f.exports, withIntermediateDirectories: false)
                        try Data("replacement".utf8).write(to: f.exports.appendingPathComponent("keep.bin"))
                    }
                    return f.snapshot(f.value.authority)
                })
        }
        #expect(reads >= 2 && !pinned.isEmpty)
        let movedAfter = try f.value.files(moved), replacementAfter = try f.value.files(f.exports)
        #expect(movedAfter == pinned)
        #expect(replacementAfter == ["keep.bin": Data("replacement".utf8)])
    }

    @Test(arguments: ["both", "rawOnly", "mediaOnly", "metadataOnly"])
    func existingSelectionFlagsPreserveExactFactsAndOriginals(selection: String) throws {
        let f = try ExportLifecycleFixture(), originals = try f.originals()
        let media = selection == "both" || selection == "mediaOnly"
        let raw = selection == "both" || selection == "rawOnly"
        if selection != "both" {
            #expect(throws: (any Error).self) {
                _ = try VideoMotionArchive.prepare(base: f.value.phoneBase, binding: f.value.binding,
                    raw: raw ? f.raw : nil, includeMedia: media, allowPartial: false,
                    current: { f.snapshot(f.value.authority) })
            }
            let filesAfterRejection = try f.value.files(f.exports)
            #expect(filesAfterRejection.isEmpty)
        }
        let prepared = try VideoMotionArchive.prepare(base: f.value.phoneBase, binding: f.value.binding,
            raw: raw ? f.raw : nil, includeMedia: media, allowPartial: selection != "both",
            current: { f.snapshot(f.value.authority) })
        let report = try VideoMotionArchive.inspect(prepared.url)
        #expect(report.binding == f.value.binding && report.isPartial == (selection != "both"))
        #expect(report.rawOmitted == !raw && report.mediaOmitted == !media && !report.includesHeartRate)
        #expect(report.entries.contains { $0.name == "raw.pslrecording" } == raw)
        #expect(report.entries.contains { $0.name == "context.json" } == raw)
        #expect(report.entries.contains { $0.name.hasPrefix("media/") } == media)
        #expect(report.entries.contains { $0.name.hasPrefix("session/") })
        #expect(report.entries.contains { $0.name.hasPrefix("media-index/") })
        let originalsAfter = try f.originals()
        #expect(originalsAfter == originals)
    }
}

// Fully initialized before worker transfer; the fixture has no concurrent mutation.
final class ExportLifecycleFixture: @unchecked Sendable {
    let value: VideoMotionG1Fixture
    let raw: OwnerPracticeBundleSnapshot
    var exports: URL { value.session().appendingPathComponent("staging/exports") }
    init() throws {
        let f = try VideoMotionG1Fixture()
        try f.terminalMedia(partial: false)
        let observed = try f.addRaw()
        raw = try #require(observed); value = f
    }
    func snapshot(_ authority: OwnerPracticeIdentity) -> OwnerChannelSnapshot {
        .init(storeInstanceID: UUID(), authority: authority, acknowledged: nil, latest: nil,
            retainedTransitionCount: 0, journalByteCount: 0, pending: nil, phonePractice: nil,
            unqueuedRestriction: .none, admissionBlocked: true,
            motionAccessBlocked: false, heartRateAccessBlocked: false)
    }
    func prepare() throws -> VideoMotionPreparedArchive {
        try VideoMotionArchive.prepare(base: value.phoneBase, binding: value.binding, raw: raw,
            includeMedia: true, allowPartial: false, current: { snapshot(value.authority) })
    }
    func originals() throws -> [String: Data] {
        try value.files(value.phoneBase).filter { !$0.key.contains("/staging/exports/") }
    }
}
