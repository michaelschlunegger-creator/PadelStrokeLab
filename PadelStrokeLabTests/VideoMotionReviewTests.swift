import AVFoundation
import CoreMedia
import CryptoKit
import Foundation
import Testing
import UIKit
@testable import PadelCore
@testable import PadelStrokeLab

@Suite(.serialized) @MainActor struct VideoMotionReviewTests {
    @Test(arguments: [false, true])
    func libraryRecoversSealedVideoWithoutTreatingTheAbandonedTailAsPlayable(emptyTail: Bool) async throws {
        let f = try CopyFixture(partial: false, reserved: false, nativeReplay: true)
        defer { try? FileManager.default.removeItem(at: f.root) }
        let id = f.binding.recordingID
        let sealed = try await f.leaveRecordingAfterRollover()
        let segment = try #require(sealed.segments.first)
        let store = try VideoMotionStore(base: f.base)
        defer { store.close() }
        let session = try store.read(f.binding)
        let directory = try store.mediaDirectoryURL(f.binding)
        let original = directory.appendingPathComponent(segment.fileName)
        let bytes = try Data(contentsOf: original)
        // Model an abandoned native output, including the zero-byte case.
        // No receipt exists for this segment and the app must leave it intact.
        let pending = directory.appendingPathComponent(VideoMotionMediaSegment.name(1, pending: true))
        let fragment = emptyTail ? Data() : Data("interrupted native output".utf8)
        try fragment.write(to: pending)
        store.close()

        await f.library.open(id)
        try #require(f.library.selectedPractice?.snapshot.receipt == f.receipt)
        await f.library.openVideoReview(id)
        let review = f.library.videoReview
        let content = try #require(review.content, "\(review.message ?? "No recovered movie")")
        #expect(content.session.retention == .partial)
        #expect(content.session.previousDigest == (try session.digest))
        #expect(content.session.evidence == session.evidence)
        #expect(content.session.interruptionReason?.contains("unknown") == true)
        #expect(content.media.state == .partial && content.media.segments == sealed.segments)
        #expect(content.media.previousDigest == (try sealed.digest))
        #expect(content.replay.hasUnlocatedGaps && content.replay.segments.count == 1)
        #expect(content.replay.segment(at: 0.1) != nil && content.match(at: 0.1) == nil)
        #expect(!content.chart.points.isEmpty)
        let player = HeldReviewPlayer()
        let files = try #require(review.attach(player))
        #expect(files.count == 1)
        let url = try #require(files[0])
        let asset = AVURLAsset(url: url)
        #expect(try await asset.load(.isPlayable))
        #expect(try await asset.loadTracks(withMediaType: .video).count == 1)
        #expect(try await asset.loadTracks(withMediaType: .audio).count == 1)
        asset.cancelLoading()
        review.close()
        await review.waitForCleanup()

        await f.library.open(id)
        await f.library.prepareVideoCopy(id, options: .init())
        await f.copy.waitForCleanup()
        #expect(f.copy.preview == nil)
        await f.library.prepareVideoCopy(id, options: .init(allowPartial: true))
        let copy = try #require(f.copy.preview, "\(f.copy.message ?? "No partial copy")")
        let readback = try VideoMotionArchive.inspect(f.staged())
        #expect(readback.binding == f.binding && readback.isPartial)
        #expect(readback.entries == copy.report.entries)
        #expect(readback.entries.contains { $0.name == "raw.pslrecording" })
        #expect(readback.entries.contains { $0.name == "media/" + segment.fileName && $0.sha256 == segment.sha256 })
        #expect(readback.entries.contains { $0.name == "media/" + pending.lastPathComponent } == !emptyTail)
        #expect(readback.unverifiedMedia == (emptyTail ? [] : [pending.lastPathComponent]))
        if emptyTail { #expect(content.media.gaps.contains { $0.reason.contains(pending.lastPathComponent) }) }
        f.copy.cancel()
        await f.copy.waitForCleanup()
        let reopened = try VideoMotionStore(base: f.base)
        defer { reopened.close() }
        let current = try #require(f.library.practiceSetup?.channel)
        #expect(try reopened.read(f.binding) == content.session)
        #expect(try reopened.readMedia(f.binding, current: current) == content.media)
        #expect(try Data(contentsOf: original) == bytes)
        #expect(try Data(contentsOf: pending) == fragment)
        await f.library.practiceSetup?.closeForTesting()
    }

    @Test func libraryClosesAbandonedReservationWithoutChangingTheFinalizedMovieOrPeerFacts() async throws {
        let f = try CopyFixture(partial: false, reserved: false, nativeReplay: true)
        defer { try? FileManager.default.removeItem(at: f.root) }
        try await f.makeMovie(finalFacts: "both", leaveReserved: true)
        let setup = try #require(f.library.practiceSetup)
        await setup.load()
        let store = try VideoMotionStore(base: f.base)
        defer { store.close() }
        let before = try store.read(f.binding)
        let media = try store.readMedia(f.binding, current: #require(setup.channel))
        try #require(before.retention == .reserved && media.state == .complete)
        store.close()
        await f.library.open(f.binding.recordingID)
        await f.library.openVideoReview(f.binding.recordingID)
        let content = try #require(f.library.videoReview.content)
        #expect(content.media == media)
        #expect(content.session.retention == .partial && content.session.evidence == before.evidence)
        #expect(content.session.previousDigest == (try before.digest))
        f.library.videoReview.close()
        await f.library.videoReview.waitForCleanup()
        await f.library.prepareVideoCopy(f.binding.recordingID, options: .init(allowPartial: true))
        #expect(f.copy.preview?.report.isPartial == true)
        f.copy.cancel()
        await f.copy.waitForCleanup()
        await setup.closeForTesting()
    }

    @Test(arguments: ["withdrawal", "ingress", "retirement"])
    func libraryNeverRecoversRevokedOrDeletingMedia(reason: String) async throws {
        let f = try CopyFixture(partial: false, reserved: false, nativeReplay: true)
        defer { try? FileManager.default.removeItem(at: f.root) }
        try await f.makeMovie(finalFacts: "none", leaveReserved: true)
        let setup = try #require(f.library.practiceSetup)
        await setup.load()
        let store = try VideoMotionStore(base: f.base)
        defer { store.close() }
        let session = try store.sessionDirectoryURL(f.binding)
        let original = try FileManager.default.contentsOfDirectory(atPath: session.path).sorted()
        let owner = f.binding.preparation.authority
        if reason == "retirement" {
            try store.retirePractice(f.binding, authority: owner, operationID: UUID())
        }
        store.close()
        if reason == "withdrawal" {
            await setup.withdrawMotionConsent().value
        } else if reason == "ingress" {
            let command = try OwnerPracticeDeletionCommand.wholePractice(operationID: UUID(), authority: owner,
                practiceID: f.binding.practiceID, recordingIDs: [f.binding.recordingID], requester: .watch)
            _ = try f.link.beginWholePracticeDeletion(command, effectiveRecordingIDs: [f.binding.recordingID])
        }
        await f.library.open(f.binding.recordingID)
        await f.library.openVideoReview(f.binding.recordingID)
        #expect(f.library.videoReview.content == nil)
        await f.library.videoReview.waitForCleanup()
        #expect(try FileManager.default.contentsOfDirectory(atPath: session.path).sorted() == original)
        await setup.closeForTesting()
    }

    @Test func watchWithdrawalCommitsBeforeTheHeldPlayerFinishesDraining() async throws {
        try await withReviewFixture { fixture, review, player in
            let setup = try #require(fixture.library.practiceSetup)
            let owner = fixture.binding.preparation.authority
            let watch = try PracticeSetupChannel(base: fixture.root.appendingPathComponent("watch"),
                localInstallationEpoch: owner.watchInstallationEpoch, device: .watch, intent: .openExisting)
            let transition = try watch.sequence(.withdraw(from: owner, decisionID: UUID(),
                                                         confirmedAtUnixSeconds: 1_800_000_101))
            let bytes = try OwnerPreparationCodec.encode(.transition(transition))
            let url = try #require(review.attach(player)?[0])
            player.hold = true
            player.onStop = {
                // Synchronous ingress fence, before the durable channel can advance.
                #expect(!setup.allowsOwnerAnalysis && review.content == nil)
                #expect(setup.channel?.authority == owner)
            }
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                fixture.link.receiveOwnerData(bytes, delivery: .control) { result in
                    continuation.resume(with: result.map { _ in () }.mapError { $0 as any Error })
                }
            }
            // The real Watch control handler must finish before player release.
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while !player.waiting {
                try #require(ContinuousClock.now < deadline)
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(player.stopped && !player.released)
            #expect(setup.channel?.authority?.revision == transition.sequence)
            #expect(setup.channel?.motionAccessBlocked == true && setup.channel?.authority?.isCollectionAllowed == false)
            #expect(review.content == nil && fixture.library.selected?.motionStatistics == nil)
            try fixture.assertRetained(url)
            player.resume()
            await review.waitForCleanup()
            #expect(player.released)
            try VideoMotionStore(base: fixture.base).close()
        }
    }

    @Test func decodedFramesGateMarksAcrossSeekStepAndLocatedGaps() async throws {
        try await withReviewFixture(native: true) { _, review, _ in
            let native = try #require(review.content)
            let movie = native.media
            let gap = try VideoMotionMediaGap(reason: "Synthetic dropped span",
                first: .init(value: 100_310, timescale: 1_000, epoch: 0),
                last: .init(value: 100_355, timescale: 1_000, epoch: 0))
            let partial = try VideoMotionMediaManifest(binding: native.session.binding,
                generation: movie.generation, configuration: movie.configuration)
                .next(state: .partial, segments: movie.segments, gaps: [gap])
            let timeline = try VideoMotionReplay(session: native.session, media: partial,
                rawClockDomainID: native.match(at: 0.1)?.clockDomainID)
            let content = VideoMotionReviewContent(session: native.session, media: partial,
                                                   replay: timeline, chart: native.chart)
            let playback = VideoMotionReviewPlayback()
            let urls = try #require(review.attach(playback))
            playback.prepare(content, urls: urls)
            @MainActor func until(_ condition: @MainActor () -> Bool) async throws {
                let deadline = ContinuousClock.now.advanced(by: .seconds(20))
                while !condition() {
                    let issue = playback.issue
                    try #require(issue == nil, "\(issue ?? "Playback error")")
                    try #require(ContinuousClock.now < deadline, "Timed out waiting for a decoded frame.")
                    try await Task.sleep(for: .milliseconds(10))
                }
            }
            try await until { playback.ready }
            playback.seek(to: 0.115)
            #expect(playback.frameSeconds == nil && !playback.hasFrame)
            try await until { !playback.seeking && playback.hasFrame }
            let first = try #require(playback.frameSeconds)
            #expect(abs(first - 0.1) < 0.001 && abs(playback.seconds - 0.115) < 0.001)
            #expect(playback.canSaveFrame(first))
            #expect(await review.saveAttempt(at: first))
            let saved = try #require(review.content?.session.latestAnnotations.first)
            if playback.player.currentItem?.canStepForward == true {
                playback.step(1)
                #expect(!playback.canSaveFrame(first))
                try await until { (playback.frameSeconds ?? -1) > first }
            }
            playback.seek(to: 0.33)
            #expect(!playback.canSaveFrame(first))
            try await until { !playback.seeking }
            #expect(!playback.hasFrame && playback.frameSeconds == nil)
            #expect(!playback.canSelect(0.33))
            #expect(await playback.frameForEdit(at: 0.33) == nil)
            let editedFrame = await playback.frameForEdit(at: first)
            let verified = try #require(editedFrame)
            #expect(abs(verified - first) < 0.001 && playback.canSaveFrame(verified))
            let savedTime = try #require(saved.videoRange?.startSeconds)
            #expect(await review.saveAttempt(at: savedTime, editing: saved, stroke: .backhand))
            #expect(review.content?.session.latestAnnotations.first?.videoRange == saved.videoRange)
            // An older continuous-clock label falls inside this frame. A
            // category edit must preserve the earlier stored timestamp.
            #expect(await review.saveAttempt(at: 0.115))
            let historical = try #require(review.content?.session.latestAnnotations.last)
            let oldTime = try #require(historical.videoRange?.startSeconds)
            let oldFrame = await playback.frameForEdit(at: oldTime)
            let oldDisplay = try #require(oldFrame)
            #expect(abs(oldDisplay - 0.1) < 0.001 && playback.canSaveFrame(oldDisplay))
            #expect(await review.saveAttempt(at: oldTime, editing: historical, contact: .mishit))
            #expect(review.content?.session.latestAnnotations.last?.videoRange == historical.videoRange)
            playback.seek(to: timeline.durationSeconds)
            try await until { !playback.seeking }
            #expect(playback.frameSeconds == nil && !playback.canSelect(timeline.durationSeconds))
            review.close()
            await review.waitForCleanup()
            #expect(playback.player.currentItem == nil && !playback.canSaveFrame(verified))
        }
    }

    @Test func nativePlayerSeeksAndClosesDuringVerifiedPlayback() async throws {
        try await withReviewFixture(native: true) { fixture, review, _ in
            let playback = VideoMotionReviewPlayback()
            let content = try #require(review.content)
            let urls = try #require(review.attach(playback))
            let movie = try #require(urls[0])
            playback.prepare(content, urls: urls)

            @MainActor func until(_ condition: @MainActor () -> Bool) async throws {
                let deadline = ContinuousClock.now.advanced(by: .seconds(20))
                while !condition() {
                    let issue = playback.issue
                    try #require(issue == nil, "\(issue ?? "Playback error")")
                    try #require(ContinuousClock.now < deadline, "Native player did not reach its expected state.")
                    try await Task.sleep(for: .milliseconds(10))
                }
            }
            try await until { playback.ready }
            let composition = try #require(playback.player.currentItem?.asset)
            #expect(try await composition.loadTracks(withMediaType: .video).count == 1)
            #expect(try await composition.loadTracks(withMediaType: .audio).count == 1)
            #expect(!playback.player.isMuted && !playback.player.allowsExternalPlayback)
            // Suppress the synthetic test tone on this player only.
            playback.player.isMuted = true
            playback.seek(to: 0.1)
            try await until { !playback.seeking && playback.hasFrame }
            #expect(abs(playback.seconds - 0.1) < 0.001)
            let displayTime = try #require(playback.frameSeconds)
            #expect(abs(displayTime - 0.1) < 0.001 && playback.canSaveFrame(displayTime))
            let linked = try #require(content.match(at: playback.seconds))
            #expect(abs(linked.startTimestamp - 100.1) < 0.002)
            try fixture.assertRetained(movie)
            playback.toggle()
            try await until {
                playback.player.timeControlStatus == .playing && playback.player.currentTime().seconds > 0.15
            }
            review.close()
            #expect(review.content == nil && playback.player.currentItem == nil)
            await review.waitForCleanup()
            playback.toggle()
            playback.seek(to: 0.2)
            #expect(!playback.playing && !playback.ready && !playback.seeking && !playback.hasFrame)
            #expect(playback.player.currentItem == nil && playback.player.rate == 0)
            try VideoMotionStore(base: fixture.base).close()
        }
    }

    @Test func nativeMovieLinksOnlyMeasuredCoverageAndPreservesAllRevisions() async throws {
        try await withReviewFixture(native: true) { f, review, player in
            let initial = try #require(review.content, "\(review.message ?? "No retained content")")
            let urls = try #require(review.attach(player))
            #expect(review.attach(HeldReviewPlayer()) == nil)
            let url = try #require(urls[0])
            let movie = try Data(contentsOf: url)
            let asset = AVURLAsset(url: url)
            #expect(try await asset.load(.isPlayable))
            #expect(try await asset.loadTracks(withMediaType: .audio).count == 1)
            #expect(try await asset.loadTracks(withMediaType: .video).count == 1)
            asset.cancelLoading()
            #expect(initial.chart.points.count <= 1_024)
            #expect(initial.chart.points.contains { $0.acceleration == 9 })
            #expect(Set(initial.chart.points.map(\.segment)).count == 2)
            let summary = try #require(initial.chart.summary(in: 100.1...100.2))
            #expect(summary.count == 101 && summary.peakAcceleration == 9)
            #expect(abs(summary.meanAcceleration - (2 + 7.0 / 101)) < 1e-10)
            #expect(abs(summary.meanRotation - 180) < 1e-10)
            #expect(initial.chart.summary(in: 100.25...100.45) == nil)
            #expect(initial.replay.match(at: 0.35) != nil)
            #expect(initial.match(at: 0.35) == nil)
            let match = try #require(initial.match(at: 0.15))
            #expect(abs(match.startTimestamp - 100.15) < 0.001)
            #expect(await review.saveAttempt(at: 0.35))
            let unlinked = try #require(review.content?.session.latestAnnotations.first)
            #expect(unlinked.motionMatch == nil && unlinked.contact == .unsure && unlinked.stroke == .unclassified)
            #expect(await review.saveAttempt(at: 0.15, stroke: .forehand, contact: .clean, evidence: .audioAndVideo))
            let first = try #require(review.content?.session.latestAnnotations.last)
            #expect(first.attemptID != unlinked.attemptID && first.motionMatch == match)
            #expect(await review.correctAlignment(correctionSeconds: 0.025, reason: "Racket tap"))
            let revised = try #require(review.content?.match(at: 0.15))
            #expect(abs(revised.startTimestamp - match.startTimestamp - 0.025) < 1e-9)
            #expect(revised.mappingRevisionID != match.mappingRevisionID)
            #expect(await review.saveAttempt(at: 0.15, editing: first, stroke: .backhand, contact: .mishit, evidence: .video))
            #expect(await review.saveAttempt(at: 0.15, editing: first) == false)
            #expect(await review.saveAttempt(at: .nan) == false)
            let expected = try #require(review.content?.session)
            #expect(expected.latestAnnotations.count == 2 && expected.annotations.count == 3)
            #expect(expected.annotations[1] == first && expected.annotations[2].motionMatch == revised)
            #expect(expected.annotations[2].previousDigest == (try first.digest))
            #expect(expected.annotations[2].author == .ownerSelf && expected.annotations[2].revision == 2)
            #expect(expected.alignmentHistory.count == 1)
            review.close()
            await review.waitForCleanup()
            #expect(player.stopped && player.released)
            #expect(try Data(contentsOf: url) == movie)

            // Reopen both stores. The transfer receipt and raw inventory are unchanged.
            await f.library.open(f.binding.recordingID)
            #expect(f.library.selectedPractice?.snapshot.receipt == f.receipt)
            await f.library.openVideoReview(f.binding.recordingID)
            #expect(review.content?.session == expected)
            review.close()
            await review.waitForCleanup()
            let archive = try await f.prepare()
            let report = try VideoMotionArchive.inspect(archive)
            #expect(!report.rawOmitted && !report.mediaOmitted && !report.isPartial)
            let revisions = report.entries.filter { $0.name.hasPrefix("session/") }
            #expect(revisions.count == expected.revision)
            #expect(revisions.last?.sha256 == (try expected.digest))
            let original = SHA256.hash(data: movie).map { String(format: "%02x", $0) }.joined()
            #expect(report.entries.contains { $0.name.hasPrefix("media/") && $0.sha256 == original })
            f.copy.cancel()
            await f.copy.waitForCleanup()
        }
    }

    @Test(arguments: ["both", "missingWatch", "missingPhone", "stalePhone"])
    func finalManifestDigestsAgreeBeforeAllowingLinkedEdits(mode: String) async throws {
        try await withReviewFixture(native: true, finalFacts: mode) { fixture, review, player in
            if mode == "stalePhone" {
                #expect(review.content == nil && review.message != nil)
                #expect(review.attach(player) == nil)
                #expect(await review.saveAttempt(at: 0.15) == false)
                #expect(await review.correctAlignment(correctionSeconds: 0.025, reason: "Tap") == false)
                await review.waitForCleanup()
                let store = try VideoMotionStore(base: fixture.base)
                defer { store.close() }
                let session = try store.read(fixture.binding)
                #expect(session.annotations.isEmpty && session.alignmentHistory.isEmpty)
            } else {
                // Absence of final control delivery is not contradictory evidence.
                let content = try #require(review.content)
                let match = try #require(content.match(at: 0.15))
                #expect(await review.saveAttempt(at: 0.15))
                #expect(review.content?.session.latestAnnotations.first?.motionMatch == match)
            }
        }
    }

    @Test func validAlternateMotionPayloadCannotReplaceTheFinalizedWatchEvidence() async throws {
        try await withReviewFixture(native: true, finalFacts: "both") { fixture, review, player in
            let original = try #require(review.content)
            try #require(original.match(at: 0.15) != nil)
            let before = try #require(fixture.library.selectedPractice?.snapshot)
            let id = fixture.binding.recordingID
            let first = try RecordingStore.inspect(root: before.rawRoot, recordingID: id)
            let digest = try #require(first.verifiedManifestDigest)
            review.close()
            await review.waitForCleanup()

            // Generate a second valid bundle with the original metadata,
            // timestamps, setup and owner context, changing only a wrist value.
            let replacement = try fixture.publishAlteredWristSample(in: before, report: first)
            await fixture.library.open(id)
            let after = try #require(fixture.library.selectedPractice?.snapshot)
            try #require(after.receipt == replacement && after.sets == before.sets)
            let second = try RecordingStore.inspect(root: after.rawRoot, recordingID: id)
            let secondDigest = try #require(second.verifiedManifestDigest)
            try #require(second.metadata == first.metadata && second.issues.isEmpty && secondDigest != digest)
            await fixture.library.openVideoReview(id)
            #expect(review.content == nil && review.message != nil)
            #expect(review.attach(player) == nil)
            #expect(await review.saveAttempt(at: 0.15, stroke: .forehand, contact: .clean) == false)
            #expect(await review.correctAlignment(correctionSeconds: 0.01, reason: "Tap") == false)
            await review.waitForCleanup()
            let store = try VideoMotionStore(base: fixture.base)
            defer { store.close() }
            #expect(try store.read(fixture.binding) == original.session)
        }
    }

    @Test func missingClockStillAllowsMixedUnmatchedReferences() async throws {
        try await withReviewFixture { _, review, _ in
            let content = try #require(review.content)
            #expect(content.replay.mappingID == nil && content.match(at: 0) == nil)
            #expect(await review.correctAlignment(correctionSeconds: 0, reason: "No clock") == false)
            #expect(await review.saveAttempt(at: 0))
            let mark = try #require(review.content?.session.latestAnnotations.last)
            #expect(mark.motionMatch == nil && mark.stroke == .unclassified && mark.contact == .unsure)
            #expect(await review.saveAttempt(at: 0, editing: mark, stroke: .backhand, contact: .clean))
            let edited = try #require(review.content?.session.latestAnnotations.last)
            #expect(edited.attemptID == mark.attemptID && edited.revision == 2 && edited.motionMatch == nil)
        }
    }

    @Test(arguments: ["delete", "withdraw", "background", "exit"])
    func protectedReaderReleasesOnlyAfterPlayerDrain(trigger: String) async throws {
        try await withReviewFixture { f, review, player in
            let url = try #require(review.attach(player)?[0])
            player.hold = true
            let work: Task<Void, Never>?
            switch trigger {
            case "delete": work = f.library.deletePractice(f.binding.practiceID)
            case "withdraw": work = f.library.practiceSetup?.withdrawMotionConsent()
            case "background":
                NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
                work = nil
            default: f.library.closeDetail(); work = nil
            }
            #expect(review.content == nil && player.stopped)
            #expect(review.attach(HeldReviewPlayer()) == nil)
            #expect(await review.saveAttempt(at: 0) == false)
            let deadline = ContinuousClock.now.advanced(by: .seconds(10))
            while !player.waiting {
                try #require(ContinuousClock.now < deadline)
                try await Task.sleep(for: .milliseconds(10))
            }
            try f.assertRetained(url)
            #expect(!player.released)
            player.resume()
            await work?.value
            await review.waitForCleanup()
            #expect(player.released)
            #expect(FileManager.default.fileExists(atPath: url.path) == (trigger != "delete"))
            if trigger == "withdraw" {
                await f.library.openVideoReview(f.binding.recordingID)
                #expect(review.content == nil)
            }
            try VideoMotionStore(base: f.base).close()
        }
    }

    @Test(arguments: ["ingress", "replacement", "corruptBeforeOpening", "withdrawnBeforeOpening"])
    func failedRevalidationNeverHandsOutAnAsset(mode: String) async throws {
        try await withReviewFixture { f, review, player in
            let segment = try #require(review.content?.media.segments.first)
            let url = f.base.appendingPathComponent(VideoMotionStore.directoryName)
                .appendingPathComponent(f.binding.sessionID.uuidString.lowercased())
                .appendingPathComponent("staging/media").appendingPathComponent(segment.fileName)
            if mode == "ingress" {
                let command = try OwnerPracticeDeletionCommand.wholePractice(operationID: UUID(),
                    authority: f.binding.preparation.authority, practiceID: f.binding.practiceID,
                    recordingIDs: [f.binding.recordingID], requester: .watch)
                _ = try f.link.beginWholePracticeDeletion(command, effectiveRecordingIDs: [f.binding.recordingID])
            } else if mode == "replacement" {
                try Data(repeating: 0, count: segment.byteCount).write(to: url, options: .atomic)
            } else {
                review.close()
                await review.waitForCleanup()
                if mode == "withdrawnBeforeOpening" { await f.library.practiceSetup?.withdrawMotionConsent().value }
                else { try Data(repeating: 0, count: segment.byteCount).write(to: url) }
                await f.library.openVideoReview(f.binding.recordingID)
                #expect(review.content == nil)
            }
            #expect(review.attach(player) == nil)
            #expect(review.content == nil && !player.stopped)
        }
    }

    @Test(arguments: [true, false])
    func noPlayerForReservedOrUnverifiedMedia(reserved: Bool) async throws {
        let f = try CopyFixture(partial: !reserved, reserved: reserved)
        defer { try? FileManager.default.removeItem(at: f.root) }
        await f.library.open(f.binding.recordingID)
        await f.library.openVideoReview(f.binding.recordingID)
        let review = f.library.videoReview
        #expect(review.content == nil && review.message != nil)
        await review.waitForCleanup()
        await f.library.practiceSetup?.closeForTesting()
        try VideoMotionStore(base: f.base).close()
    }
}

@MainActor private final class HeldReviewPlayer: VideoMotionReviewPlayer {
    var stopped = false, hold = false, waiting = false, released = false
    private var waiter: CheckedContinuation<Void, Never>?
    var onStop: (() -> Void)?
    func stop() {
        stopped = true
        onStop?()
        onStop = nil
    }
    func waitForRelease() async {
        #expect(stopped)
        waiting = true
        if hold { await withCheckedContinuation { waiter = $0 } }
        released = true
    }
    func resume() { hold = false; waiter?.resume(); waiter = nil }
}

@MainActor private func withReviewFixture(native: Bool = false, finalFacts: String = "none",
    run: (CopyFixture, VideoMotionReviewModel, HeldReviewPlayer) async throws -> Void) async throws {
    let fixture = try CopyFixture(partial: false, reserved: false, nativeReplay: native)
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let library = fixture.library, player = HeldReviewPlayer()
    func cleanup() async {
        player.resume()
        library.videoReview.close()
        await library.videoReview.waitForCleanup()
        library.videoCopy.cancel()
        await library.videoCopy.waitForCleanup()
        await library.practiceSetup?.closeForTesting()
    }
    do {
        if native { try await fixture.makeMovie(finalFacts: finalFacts) }
        await library.open(fixture.binding.recordingID)
        try #require(library.selectedPractice?.snapshot.receipt == fixture.receipt)
        await library.openVideoReview(fixture.binding.recordingID)
        try await run(fixture, library.videoReview, player)
    } catch { await cleanup(); throw error }
    await cleanup()
}

extension CopyFixture {
    /// Simulate loss of the process lease without invoking the orderly Stop/abort path.
    fileprivate func leaveRecordingAfterRollover() async throws -> VideoMotionMediaManifest {
        let generation = UUID(), domain = UUID(), binding = self.binding
        let writer = try PhoneVideoWriter(base: base, binding: binding, authority: binding.preparation.authority,
            configuration: .init(width: 64, height: 64, framesPerSecond: 30, videoBitRate: 500_000, audioBitRate: 64_000),
            generation: generation)
        try await appendMovieFrames(151, to: writer, generation: generation, domain: domain)
        let deadline = ContinuousClock.now.advanced(by: .seconds(20))
        while await writer.snapshot().pendingFinalizations > 0 {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
        let sealed = await writer.snapshot().manifest
        try #require(sealed.state == .recording && sealed.segments.count == 1)
        try #require(sealed.segments[0].acceptedVideoSamples == 150)
        await library.open(binding.recordingID)
        #expect(library.selectedPractice?.snapshot.receipt == receipt)
        let reserved = try await writer.performStore { try $0.read(binding) }
        #expect(reserved.retention == .reserved)
        #expect(await writer.snapshot().manifest == sealed)
        return sealed
    }

    private func appendMovieFrames(_ count: Int, to writer: PhoneVideoWriter, generation: UUID, domain: UUID) async throws {
        for frame in 0..<count {
            let pts = CMTime(value: 4_800_000 + Int64(frame) * 1_600, timescale: 48_000)
            for track in [PhoneVideoTrack.video, .audio] {
                let buffer = try track == .video ? writerVideoBuffer(pts: pts, frame: frame) : writerAudioBuffer(pts: pts)
                let timing = PhoneVideoSampleTiming(presentationTime: pts, duration: CMSampleBufferGetDuration(buffer),
                    hostTime: pts, clockEpoch: domain, hostBracket: pts.seconds...pts.seconds,
                    uptimeBracket: pts.seconds...pts.seconds)
                _ = writer.append(.init(buffer: buffer, track: track, timing: timing, generation: generation))
            }
            try await Task.sleep(for: .milliseconds(34))
        }
    }

    /// Native encoded audio/video, with deterministic synthetic clock exchanges and Watch samples.
    fileprivate func makeMovie(finalFacts: String, leaveReserved: Bool = false) async throws {
        let generation = UUID(), domain = UUID()
        let writer = try PhoneVideoWriter(base: base, binding: binding, authority: binding.preparation.authority,
            configuration: .init(width: 64, height: 64, framesPerSecond: 30, videoBitRate: 500_000, audioBitRate: 64_000),
            generation: generation)
        do {
            try await appendMovieFrames(18, to: writer, generation: generation, domain: domain)
            let movie = try await writer.finish(reason: nil)
            try #require(movie.state == .complete)
            await writer.close()
            let snapshot = try #require(OwnerPracticeTransferInventory.snapshots(base: base).first)
            let raw = try #require(snapshot.sets.first?.context.metadata.clock.domainID)
            let segment = try #require(movie.segments.first)
            let report = try RecordingStore.inspect(root: snapshot.rawRoot, recordingID: binding.recordingID)
            let rawDigest = try #require(report.verifiedManifestDigest)
            let mediaDigest = try movie.digest
            let priorDigest = try #require(movie.previousDigest)
            try #require(priorDigest != mediaDigest)
            let evidence = try makeEvidence(domain: domain, raw: raw, generation: generation, segment: segment,
                watchFinal: ["none", "missingWatch"].contains(finalFacts) ? nil : rawDigest,
                phoneFinal: ["none", "missingPhone"].contains(finalFacts) ? nil :
                    (finalFacts == "stalePhone" ? priorDigest : mediaDigest))
            let store = try VideoMotionStore(base: base)
            defer { store.close() }
            let session = try store.read(binding)
            try store.publish(session.next(retention: leaveReserved ? .reserved : .closed, evidence: evidence),
                              expectedDigest: session.digest, authority: binding.preparation.authority)
        } catch { await writer.close(); throw error }
    }

    private func makeEvidence(domain: UUID, raw: UUID, generation: UUID,
                              segment: VideoMotionMediaSegment, watchFinal: String?,
                              phoneFinal: String?) throws -> VideoMotionEvidence {
        let scope = try VideoMotionTransportScope(binding: binding, armGeneration: UUID(),
            phoneEpoch: UUID(), watchEpoch: UUID())
        var evidence = try VideoMotionEvidence(scope: scope)
        func record(_ message: VideoMotionControlMessage, _ sender: VideoMotionDevice, _ sequence: Int,
                    _ phase: VideoMotionPhase, _ at: Double) throws {
            let command = try VideoMotionControlEnvelope(operationID: UUID(), binding: binding,
                armGeneration: scope.armGeneration, phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch,
                sender: sender, sequence: sequence, message: message)
            let receipt = VideoMotionControlReceipt(operationID: command.operationID,
                messageDigest: RecordingChunkCodec.digest(try command.encoded()), phase: phase, acceptedAt: at)
            evidence = try evidence.appending(.control(command, receipt, observer: .phone))
        }
        let phone = try VideoMotionClockBridge(device: .phone, sourceClockDomainID: domain,
            runtimeEpoch: scope.phoneEpoch, source: .coreMediaHost, sourceBeforeSeconds: 100,
            sourceAfterSeconds: 100, runtimeBeforeSeconds: 100, runtimeAfterSeconds: 100,
            roundingUncertaintySeconds: 1e-9)
        let watch = try VideoMotionClockBridge(device: .watch, sourceClockDomainID: raw,
            runtimeEpoch: scope.watchEpoch, source: .machAbsolute(ticks: 100_000_000_000, numerator: 1, denominator: 1),
            sourceBeforeSeconds: 100, sourceAfterSeconds: 100, runtimeBeforeSeconds: 100,
            runtimeAfterSeconds: 100, roundingUncertaintySeconds: 1e-9)
        try record(.start, .watch, 1, .starting, 99)
        try record(.phoneStarted(.init(writerGeneration: generation, clockDomainID: domain,
            firstVideoPTS: segment.sourceVideoStart, firstAudioPTS: segment.sourceAudioStart,
            firstHostTime: 100, clockBridge: phone)), .phone, 1, .starting, 100.1)
        try record(.motionReady(.init(captureGeneration: UUID(), clockDomainID: raw,
            firstTimestamp: 100, lastTimestamp: 102, accelerationChunks: 1, deviceMotionChunks: 1,
            completedChunkCount: 2, manifestDigest: String(repeating: "a", count: 64),
            clockBridge: watch)), .watch, 2, .capturing, 102.1)
        let exchanges = try [95.0, 100, 105].map {
            try VideoMotionClockExchange(phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch,
                phoneSent: $0 - 0.001, watchReceived: $0, watchSent: $0, phoneReceived: $0 + 0.001)
        }
        for exchange in exchanges { evidence = try evidence.appending(.clockExchange(exchange)) }
        evidence = try evidence.appending(.clockMapping(.init(exchanges: exchanges)))
        if let watchFinal {
            try record(.finalized(.init(manifestDigest: watchFinal, interrupted: false)), .watch, 3, .stopping, 105.1)
        }
        if let phoneFinal {
            try record(.finalized(.init(manifestDigest: phoneFinal, interrupted: false)), .phone, 2, .terminal, 105.2)
        }
        return evidence
    }

    fileprivate func publishAlteredWristSample(in original: OwnerPracticeBundleSnapshot,
                                               report: RecordingRecoveryReport) throws -> OwnerPracticeReceipt {
        let alternate = root.appendingPathComponent("alternate")
        try FileManager.default.createDirectory(at: alternate, withIntermediateDirectories: false)
        let paths = try RecordingPaths(base: alternate)
        let metadata = try #require(report.metadata)
        let id = metadata.recordingID
        let raw = try RecordingStore.create(root: paths.rawRoot, metadata: metadata)
        for descriptor in report.chunks {
            let file = original.rawRoot.appendingPathComponent(id.uuidString).appendingPathComponent(descriptor.fileName)
            let chunk = try RecordingChunkCodec.decode(Data(contentsOf: file))
            var samples = chunk.samples
            if chunk.stream == .deviceMotion {
                let index = try #require(samples.firstIndex(where: { $0.timestamp == 100.15 }))
                var values = samples[index].values
                values[6] += 1
                samples[index] = RecordingSample(timestamp: samples[index].timestamp, values: values)
            }
            try raw.append(.init(recordingID: id, clockDomainID: metadata.clock.domainID,
                                 stream: chunk.stream, sequence: chunk.sequence, samples: samples))
        }
        let finalization = try #require(report.finalization)
        try raw.finalize(stopRequestTimestamp: finalization.stopRequestTimestamp, reason: finalization.reason)
        let watchTelemetry = root.appendingPathComponent("watch").appendingPathComponent(OwnerTelemetryStore.directoryName)
            .appendingPathComponent(binding.practiceID.uuidString.lowercased()).appendingPathComponent("telemetry.json")
        let telemetry = try OwnerPracticeTelemetry.decode(Data(contentsOf: watchTelemetry))
        let url = alternate.appendingPathComponent("alternate.pslpractice")
        _ = try OwnerPracticeBundle.write(telemetry: telemetry, rawRoot: paths.rawRoot,
            notesRoot: original.notesRoot, revision: original.receipt.revision + 1,
            heartRate: .excludedByOwner, destination: url)
        let prepared = try OwnerPracticeBundle.prepareImport(from: url, destinationBase: base)
        defer { prepared.cancel() }
        try prepared.renameForPublication()
        return try prepared.confirmPublication()
    }
}
