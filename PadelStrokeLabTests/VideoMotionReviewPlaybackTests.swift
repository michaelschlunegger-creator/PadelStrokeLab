import AVFoundation
import Foundation
import Testing
@testable import PadelStrokeLab

@Suite(.serialized) @MainActor struct VideoMotionReviewPlaybackTests {
    @Test func anImageCannotAuthorizeLabelsAcrossDropsOrPastItsSegment() {
        let segment = 0.0..<0.6, gaps = [0.11...0.125, 0.4...0.41]
        @MainActor func valid(_ request: Double, _ image: Double?) -> Bool {
            VideoMotionReviewPlayback.canUseFrame(requested: request, displayed: image,
                                                 segment: segment, gaps: gaps)
        }
        #expect(valid(0.109, 0.1))
        #expect(!valid(0.1, nil))
        #expect(!valid(0.1, .nan))
        #expect(!valid(.infinity, 0.1))
        #expect(!valid(0.11, 0.1))
        #expect(!valid(0.12, 0.1))
        #expect(!valid(0.125, 0.125))
        #expect(!valid(0.13, 0.1))
        #expect(!valid(0.42, 0.4))
        #expect(!valid(0.6, 0.566))
        #expect(!valid(0.59, 0.6))
        #expect(!valid(0, -0.01))
        #expect(!valid(0.1, 0.13))
    }

    @Test func labelsDescribeCountAndOriginalAlignment() {
        let original = UUID(), adjustment = UUID()
        #expect(ReviewLabelText.count(1) == "1 manually labelled attempt")
        #expect(ReviewLabelText.count(2) == "2 manually labelled attempts")
        #expect(ReviewLabelText.link(saved: original, current: original) == "Motion linked")
        #expect(ReviewLabelText.link(saved: original, current: adjustment) == "Linked at an earlier alignment")
        #expect(ReviewLabelText.link(saved: adjustment, current: nil) == "Saved match unavailable")
        #expect(ReviewLabelText.link(saved: nil, current: adjustment) == "Unmatched")
    }

    @Test func playerCleanupIsImmediateIdempotentAndCannotResume() async {
        let playback = VideoMotionReviewPlayback()
        playback.player.replaceCurrentItem(with: AVPlayerItem(asset: AVMutableComposition()))
        playback.stop()
        #expect(playback.player.currentItem == nil)
        #expect(playback.player.rate == 0 && !playback.ready && !playback.playing)
        playback.toggle()
        playback.seek(to: 2.5)
        playback.step(1)
        playback.stop()
        await playback.waitForRelease()
        #expect(playback.player.currentItem == nil && playback.player.rate == 0)
        #expect(!playback.ready && !playback.playing && playback.seconds == 0)
    }

    @Test func compositionPreservesMediaOffsetAfterEmptyEditAndTrimsOverlap() throws {
        // The local video starts at 0.1 s. Audio begins 0.05 s earlier and
        // would overlap the previous verified segment's final 0.02 s.
        let clip = try #require(VideoMotionReviewPlayback.clip(sourceStart: 0.05, duration: 2,
            destinationStart: 4.95, previousEnd: 4.97))
        #expect(abs(clip.sourceStart - 0.07) < 0.000_001)
        #expect(abs(clip.start - 4.97) < 0.000_001)
        #expect(abs(clip.duration - 1.98) < 0.000_001)
        let later = try #require(VideoMotionReviewPlayback.clip(sourceStart: 0.1, duration: 1,
            destinationStart: 8.5, previousEnd: 6))
        #expect(later.start == 8.5 && later.sourceStart == 0.1)
        #expect(VideoMotionReviewPlayback.clip(sourceStart: 0, duration: 1, destinationStart: 2, previousEnd: 3) == nil)
        #expect(VideoMotionReviewPlayback.clip(sourceStart: 0, duration: .nan, destinationStart: 2, previousEnd: 0) == nil)
    }
}
