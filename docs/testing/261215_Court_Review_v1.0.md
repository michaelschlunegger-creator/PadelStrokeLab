# Two-set capture and iPhone review

**16 December 2026 · Local simulator checks passed · Hold court testing**

[Latest verification](#local-verification-after-audio-recovery) · [Historical document checksums](#historical-document-checksums)

[Checklist](../261215_Court_Test_Readiness_v1.0.md) · [Development direction](../261214_Development_Direction_v1.0.md) · [Earlier evidence](261215_Interrupted_Import_and_Files_v1.0.md)

## Test contract

Work on `feature/watch-video-motion`, published baseline `6861c30`, stacked on
`feature/guided-padel-setup` at `2e6e4df`. Preserve the existing staged patch,
working files and earlier failures. No automatic cloud upload, new permission,
guest flow, paid model, inferred contact grade or hardware activation in the
development checks below. Use synthetic records on a disposable simulator.
Keep recordings, diagnostics, device identifiers and signing details private.

| Package | Owner-visible outcome | Failure that must prevent acceptance |
| --- | --- | --- |
| F4, F4b | Two independently readable sets under the same practice | Reused identity, incomplete streams, changed original, lost precision, failed publication or missing private export |
| H1 | Estimated alignment from measured native clock observations | Conflicting or missing epochs, discontinuities, unsupported extrapolation or hidden gaps |
| H2 | Verified reader and owner edits | Wrong receipt or authority, linked labels outside sample coverage, stale edits, player surviving deletion or withdrawal |
| H3, H4 | Video and original audio, charts, seek, frame steps, manual attempts and corrections | Incorrect timestamp, hidden uncertainty, fabricated labels, unreadable controls or loss of edit history on reopen |
| H5 | Reopen and label each of two actual writer outputs after transfer | Missing coverage, cross-set contamination or revised original bytes |
| F5 | Preserve measured timing through Stop within the current limits | Maximum-length timing history crowds out Stop or finalization |

Use Xcode 27.0 (27A266a), Swift and both OS 27 SDKs. Use the Xcode Developer
directory explicitly. Run Core serially with two build jobs and external
scratch. Build the iPhone scheme for testing, then run the selected tests
without rebuilding, parallel testing disabled. A copied test runner sets
`--motion-statistics-fixture=unavailable` on the phone unit host. The UI test
launches the app independently with `--owner-practice-review-fixture=replay`.
A simulator proves the interaction and file paths using synthetic samples.
It cannot establish real sensor readings, timing accuracy or physical readiness.

## Execution history

- [F4](261215_Court_F4_v1.0.sha256) compiled. The first run of
  `PhoneVideoMotionCoordinatorTests/twoCompleteCourtSetsRetainPlayableMediaAndVerifiedMotion()`
  failed with an integrity error after 180.208 seconds. Both movies and raw
  sets existed. The sender had persisted telemetry but had no outgoing bundle.
  A private Core reproduction isolated an untyped JSON conversion in
  `OwnerBundleEvidence.project` that changed the decimal representation of
  fractional times. The strict canonical decoder correctly rejected the result.
- F4b reproduced failures with and without heart rate and in the event
  projection. A whole-second control passed. The typed projection now excludes
  heart-rate samples, derived provenance and observations, retains permitted
  events and recomputes counts through the same canonical encoder. The decoder
  and limits are unchanged. Seven focused executions passed on a separate
  Core copy, including read-back of both historical variants and transfer
  of the failed two-set synthetic data. Private reproductions stay outside Git.
- H1 tests first failed to compile on the baseline missing the replay type.
  The first implementation ran 14 tests across three suites with one
  integrity error in the historical erasure fixture. Re-encoding the exact
  historical shape avoids an untyped JSON round trip. The erasure check
  remains. The next 14 passed, including unknown gaps and frozen host time.
- [Review 01](261215_Court_Review01_v1.0.sha256) built. On iOS 27,
  `OwnerPracticeReviewUITests/testReplaySeeksAndReopensCorrectedOwnerAttempt`
  passed in 734.902 seconds. The generated clip exercised play, pause, seek,
  linked charts, adding forehand/clean, changing to backhand/unsure and
  reopening the same set with exactly one corrected attempt. An idle
  notification timed out during UI automation. Separate post-run diagnostic
  collection failed to resolve simctl. Device performance remains unknown.
- [Review 02](261215_Court_Review02_v1.0.sha256) failed at compile time in
  the new playback test. A nonisolated assertion captured the player's
  main-actor error property. The test now takes an isolated snapshot.
- [Review 03](261215_Court_Review03_v1.0.sha256) built. The F4 test and the
  VideoMotionReviewTests and VideoMotionReviewPlaybackTests suites passed
  11 tests across three suites in 151.604 seconds. The two complete sets each
  checked 138 video buffers, 138 audio buffers, no drops and 222 samples per
  Watch stream. The review cases exercised real AVPlayer audio/video tracks,
  seek, closing during playback, permission changes, stale edits, label and
  offset history, deletion, replay gaps and independent archive inspection.
  Earlier partial recording under load remains a historical unresolved result.
- A separate local review of Review 03 flagged host-clock discontinuity,
  conflicting final digests, edit timing around gaps and the space required by
  cumulative Watch mappings. The review does not substitute for a fresh
  review of an exact committed candidate. H1c tests produced 11 failing
  assertions on the earlier implementation before conversion checks were added.
- [Review 04](261215_Court_Review04_v1.0.sha256) built. The revised F4/H5
  two-set test and review reader tests passed 10 tests in 200.994 seconds.
  Each set opened through the production permission check. An interior frame
  matched measured wrist samples. A forehand and a backhand were labelled,
  corrected and reopened. Independent inspection of each new archive verified
  all original entries and exactly two added session revisions. Tests reject
  both a conflicting phone digest and a valid replacement raw bundle with
  altered Watch measurements. Late or absent final controls remain distinct
  from contradictory claims.
- F5 reproduced Watch overflow at 32 realistic fractional-time observations
  on the historical representation. The Watch needed 431,993 bytes and the
  phone needed 200,842. The limit is 262,144 bytes per evidence record.
  Compact local references share the exact prefix of retained exchanges.
  The control envelope is reconstructed and its original digest rechecked.
  No observation is discarded. Transport, deadlines and limits are unchanged.
  An additional test first reproduced a mapping ID referring to two different
  valid prefixes. The correction rejects this ambiguity in the new format.
  Twelve focused tests passed in 23.410 seconds on an isolated copy.
  The same Watch payload now occupies 66,409 bytes and the phone payload
  54,924 bytes. Those figures describe the test input only.
- [Review 05](261215_Court_Review05_v1.0.sha256) built. Fourteen player and
  reader tests passed in 35.583 seconds, including decoded-picture timestamps,
  seeking between frames, old labels, unavailable frames and gaps. The
  simulator UI replay test passed in 170.669 seconds. The post-run diagnostic
  collector again could not resolve simctl. The separate local reviewer
  confirmed the four preceding corrections. A connected long wait before
  Start could still consume all clock probes except Stop. Require measured
  post-start coverage before Go.

## Build 8

The version is 1.0 (8) for phone and Watch. The build number distinguishes
this work from the earlier baseline. Bundle identifiers, profiles, permissions,
target OS and packaging stay unchanged. The phone now shares the setup and
foreground routes on both destinations. The hardware policy refuses simulators,
previews and synthetic launches before building a capture pipeline. Access on
a real device still requires an accepted owner setup, an available camera and
explicit preparation. A simulator can inspect the choice and return to motion
only. No physical installation is part of this record.

- F6 reproduced a failure after 165 simulated seconds before Start. The phone
  spent 31 observations, then could not establish countdown. Reserve timing
  checks across the 132-second window and Stop. Wait for confirmed arm
  calibration, cap idle attempts, preserve heartbeats and check coverage
  again after acquisition.
- [Build 8.01 inputs](261215_Court_Build8_01_v1.0.sha256) built for testing.
  The long wait reached Go but did not verify a complete movie. The 18-test
  phone selection reported one failure. The initial source sent eight
  unpaced buffers per track and then advanced the clock more than nine
  seconds. The manifest state was partial without enough retained diagnostic
  detail to establish the cause. Keep this failure. The duration, native
  pressure policy, Stop tests and required complete result are unchanged.
- The first full Core run on the preceding snapshot failed one of 660
  tests across 72 suites in 2,857.252 seconds. A mixed selection on the new
  format failed the same case in 136 tests across 22 suites. The original
  deletion fixture put a loose file directly in the raw directory and called
  it a legacy recording. Both historical and current stores use UUID
  directories. Six isolation probes showed the valid recording could be
  safely deleted while an anonymous sibling blocks acknowledgment. The
  valid case now checks an unrelated finalized recording byte for byte.
  A separate regression retains the original loose file and verifies that
  two deletion attempts leave all session bytes and completion flags intact.
  Ten focused deletion tests passed on an isolated copy. No production
  deletion check changed.
- [Build 8.02 inputs](261215_Court_Build8_02_v1.0.sha256) added precise
  failure reporting and the paced long-arm test. The phone ran the delayed
  start with 276 audio and 276 video buffers, two verified segments and zero
  drops. Both the labelled two-set workflow and delayed-reply controls passed.
  Four test declarations ran in 408.119 seconds with no failures. The offline
  setup UI passed in 44.169 seconds, including right racket hand, left wrist,
  unavailable camera and restoring backhand in motion-only mode.
- The first Watch selection failed in the offline queue test with and without
  optional heart rate. The exact stage of the two timeouts was unknown.
  A damaged journal also failed a worker test. Admission now reads the journal
  before the worker. An early rejection prevented the worker from observing
  the damage. The test now separates early admission from a prepared operation
  reaching the live worker. Restoring bytes must leave a damaged worker
  blocked. Queue checks now identify the stage on failure.
- [Build 8.03 inputs](261215_Court_Build8_03_v1.0.sha256) passed all six Watch
  transfer tests in 13.654 seconds. The wider Watch run passed the transfer
  tests but reported three failures in 154 tests across 13 suites. They
  involved readiness after writing both wrist streams, a delayed Start reply,
  and Stop with a delayed motion receipt. The nine Watch UI tests passed
  with no failures. These are separate findings.
- Release simulator builds of both targets succeeded. The Release generic
  iOS build with embedded Watch app also compiled with signing disabled.
  Product checks identified Padel Master 1.0 (8), minimum OS 27.0.
  Existing warnings include Watch actor isolation, legacy AVFoundation
  interfaces and redundant assertions. Some post-run simulator diagnostic
  collection attempts failed to resolve simctl despite successful boot and
  test execution. These checks do not prove physical pairing or operation.
- F7 tests reproduced three failures on the earlier reducer. Very long waits
  could spend the remaining control slots before Stop. The updated reducer
  reserves half the existing 512-operation budget for the set and protects
  eight terminal operations. Nine protocol tests passed in 10.799 seconds,
  including both devices, missed traffic, replay, terminal headroom and a
  full set at the admission boundary. The armed budget counts messages, so
  the player should follow the displayed readiness state rather than a timer.

## Lost replies, readiness and recording cutoffs

- The follow-up full Watch run and all nine Watch UI cases used the
  [03 inventory](261215_Court_Build8_03_v1.0.sha256). The wider unit run still
  reported three timing-related failures. A sustained test feed now checks
  both actual two-second chunk boundaries and the exact retained prefix.
  The original three tests passed with that input. A separate missing-Start
  reply test still failed as retired with both input streams just 224 ms old.
- F9 isolated a second failure in Core. An actual later receipt for motion
  could contradict the assumed phone phase when the earlier Start reply
  never arrived. The narrow recovery requires the same Watch Start, measured
  phone proof and matching Watch motion command with source clock bridges.
  Retain the real later receipt only. Reject foreign, changed, reversed and
  terminal evidence. The old validator rejected the valid case. With the
  change, 22 protocol and evidence tests passed in 46.820 seconds.
- F8 first reproduced three cases with a dropped countdown trigger following
  a stale peer. Both coordinators now check measurement coverage and recent
  peer contact on refresh and across delayed messages. Interrupted countdowns
  require three fresh seconds. Only the display timer restarts. Preserve
  one durable countdown, one Go marker and one acquisition. An outgoing
  maintenance message crossing a finite cutoff must initiate local shutdown.
- [Build 8.04](261215_Court_Build8_04_v1.0.sha256) passed the four selected
  iPhone tests in 422.924 seconds including the labelled two sets, delayed
  start, peer recovery and capture cutoff. On Watch, the missing receipt,
  interruption during countdown, startup cutoff and held Stop checks passed.
  Two checks still failed in a six-test selection. The readiness-only case
  lost peer freshness. The held Start test took 7.110 seconds to release a
  reply on a channel with a five-second limit. Preserve those failures.
- [Build 8.05](261215_Court_Build8_05_v1.0.sha256) additionally checks the
  phase after an early Watch Stop and rechecks eligibility after a slow
  countdown or Go write. The app must never display Go based on stale
  evidence. The hardware path and cue timing still require a physical run.

## Follow-up verification · 16 December

- The corrected full Core run on the 03 snapshot passed 663 tests in 72
  suites, 2,817.550 seconds. This was before F7–F9 and is historical evidence.
  The duration exceeds the current GitHub Core step time budget. Do not
  assume the remote runner will finish, or shorten tests to fit.
- The first Watch slow-save check on 05 passed in 40.785 seconds. Both
  platforms recheck current recording state and timing after a durable cue
  write. If the link expired, require a new uninterrupted three-second
  display countdown while preserving the original written marker.
- [Build 8.06](261215_Court_Build8_06_v1.0.sha256) differs from 05 only in
  the Watch test fixture. It now freezes the test's protocol clock after the
  genuine durable chunk boundary for the manifest check. Separate expiry
  cases still drive the clock past the six-second peer timeout. In the
  delayed Start case, the test releases the earlier reply immediately after
  receipt of the later motion acknowledgment. Extending the mapping follows
  the ordering check. A separate lost-reply test holds the real transport
  until it times out. Deadlines and production sampling are unchanged.
- The 06 Watch selection passed 30 tests in three suites in 456.896 seconds.
  It includes WatchVideoMotionCoordinatorTests, WholePracticeActiveMixedWatchDeletionTests
  and OwnerPracticeTransferTests. This covers native callback simulation,
  delayed and lost replies, peer loss, truthful countdown, stopping while
  a control is pending, deletion and transfer. It is not physical evidence.
- [Inventory](261215_Court_Candidate_v1.0.sha256) covers the workflow,
  source, tests, schemes, assets, configuration and tooling. Run
  `python3 tools/court_candidate.py | cmp - docs/testing/261215_Court_Candidate_v1.0.sha256`
  and verify every listed SHA-256. Both workflow jobs use this check. The
  stacked base has been added to the pull-request trigger. This change is
  local until published. Do not treat a missing check as a pass.

## Release and signing preflight · 16 December

All production inputs for the [06 candidate](261215_Court_Build8_06_v1.0.sha256)
match the [191-input inventory](261215_Court_Candidate_v1.0.sha256). Only
the Watch test fixture changed between 05 and 06. The phone runner from
05 exercised the identical phone app, embedded Watch app and phone tests.
All six selected phone tests passed in 503.462 seconds. They exercised two
complete sets, Watch Stop before the next phone poll, an extended walk-on,
heartbeat loss and recovery, a delayed Go write, and a held probe crossing
the phone cutoff. The Watch selection passed as recorded above.

- Xcode 27.0, `PadelStrokeLab.xcodeproj`, separate schemes `PadelStrokeLab`
  and `PadelStrokeLab Watch App`. Release builds passed for generic iOS
  Simulator, watchOS Simulator, iOS and watchOS with signing disabled.
- A separate Debug build of the iPhone scheme for generic iOS with normal
  development signing succeeded. Both the iPhone product and embedded
  Watch app passed strict code signature checks. Checked the profile
  expiry, application and signing team match, development entitlement,
  companion relationship, camera and microphone descriptions, Watch
  HealthKit entitlement and motion and health usage strings. Both products
  identify as **Padel Master 1.0 (8)** with minimum OS **27.0**.
- Signed artifacts, detailed logs and identifiers remain private. No
  provisioning changes, install or physical acceptance are implied.

## Verification 06 and offline deletion test contract · 16 December

The macOS Core run on 06 passed 667 tests across 72 suites in 2,051.723
seconds, with redundant `try` warnings in test sources. Core ran serially.
The longest groups covered whole-practice deletion (712.677 s) and retirement
of unmatched reservations (463.213 s). This exceeds the existing CI Core
step allowance of 15 minutes on this Mac. Retain the deadlines and assertions.
The speed of a clean CI worker is unknown.

The full iPhone UI run on 06 failed
`OwnerPracticeReviewUITests/testWholePracticeDeleteRequiresExplicitScopeAndShowsPeerPending`
at line 240. The status existed but failed the pending-Watch assertion.
The simulator fixture retained its two-set bundle without local deletion
records. The review fixture disabled activation and supplied no transport
owner. Local deletion requires a bound transport owner even with the Watch
offline. No real recording was used.

Scope for 07 is the iOS Debug simulator UI fixture only. Keep native sessions
out of the test. Use the same production store, deletion, scope, confirmation
and pending status paths. After confirmation require the local row to disappear
and pending peer cleanup to remain visible. Missing ownership must still fail
closed in the existing app-host test. Preserve the original warning, cancel,
scope and peer-status assertions, limits and all failed evidence. No change
to device behavior, cross-device messaging, receipts or permissions.

The 06 iPhone run also failed the largest-text landscape setup test at the
Forehand button. The driver scrolled from optional consent past the entire
wrist guide in 24 drags. The first 23 reached the movement limit and the last
requested 112.2 points. It never checked the final position. Follow the actual
screen order, inspecting consent, wrist choices, all three guidance texts,
both modes, drills and preparation. Preserve full visibility for controls,
the 24-drag bound, audit categories, user font size and both orientations.
No change to app layout or user text.

## Build 8 simulator fixture correction · 16 December

The 06 phone UI log counted 33 executions, including four launch configurations.
Xcode's result summary counted 27 passed tests, three failed tests and none
skipped. In addition to the two earlier failures, the portrait setup test
reported a system gesture synthesis timeout at line 465. The interruption
during that action was not diagnosed as an app defect or dismissed as a pass.
The simulator log collection helper separately reported it could not find
`simctl` after execution. Direct Xcode 27 simulator commands succeeded.

[07](261215_Court_Build8_07_v1.0.sha256) changed four inputs. In the iPhone
Debug simulator app, the synthetic included practice with the explicit
offline peer argument creates an owner for the local transfer queues with
no native session. It does not activate the connection, send data, invent a
peer acknowledgment or override a deletion result. The UI test requires the
original row to disappear and the empty state to appear. The largest-text
test follows page order and includes the new mode controls.

The first 07 phone test build failed during initialization. Reading an
observed property before all properties had been initialized was invalid.
[08](261215_Court_Build8_08_v1.0.sha256) uses the resolved local fixture
input instead. This was the only 07 to 08 change and does not touch
PadelCore. The 07 Core test inputs therefore match 08 byte for byte.
The 08 candidate inventory contains 191 inputs and has SHA-256
`cb87ebfe56d8c694146dd57e73cb9de97749f33d7f83ab0f5eea8288c2891f3b`.

Both simulator test builds and four Release builds passed on 08 using
the same schemes and generic destinations as above. The signed generic
Debug build passed. Strict signatures, companion pairing, development
profiles and usage descriptions were verified again for both products.
These products remain on the Mac.

## On-screen instructions and test interruption · 16 December

The 07 Core run matching 08 passed all 667 tests in 72 suites in
1,495.419 seconds. Command for this check was `xcrun swift test --package-path
Packages/PadelCore --scratch-path <private-derived-data> --no-parallel --jobs 2`.
Xcode reported 29 passed iPhone UI cases, one failure and no skips for 08.
Both largest-text setup checks, offline deletion, Files cancellation and
review with a corrected label passed. Inspected simulator screenshots showing
the paired plot and movie, reopened Backhand / Unsure revision 2, local removal
with Watch cleanup pending, and the large-text setup in both orientations.

The portrait review case passed its initial contrast audit and saved its
attachment, then failed on a scroll. The test began at 01:44:19 local time.
After 17.78 seconds the Mac entered maintenance sleep at 01:44:37 and woke
at 01:52:19. The next event at 479.01 seconds was the timeout. Similarly
06's portrait setup ran from 00:51:59 with a 131.32 to 1,098.39 second
gap across the 00:54:10 to 01:10:18 sleep interval. Preserve both failures.
Use a bounded system sleep assertion during active testing. Retain existing
screen lock policy, gesture budgets and test assertions.

09 test contract covers iPhone copy only. The Sessions screenshot recommends
one attempt per set for all recordings. The guide uses an old Watch button
name and does not distinguish motion-only pause from combined recording.
Keep the motion-only advice and warnings. Check guidance for both modes,
spoken observations, local review and Watch control labels on the standard
and two large-text layouts. Rerun the full iPhone UI suite with the sleep
issue addressed. Do not change storage, capture, privacy or Watch behavior.

## Watch results, phone playback and guide changes · 16 December

- The 08 full iPhone host suite reported 169 tests in 16 suites and one
  failure in 694.498 seconds. The two-set media and motion test passed in
  103.284 seconds. The native player test at VideoMotionReviewTests.swift
  line 134 exceeded its 20-second limit. The simulator logged two audio
  service startup failures after system sleep, one in a UI sound client
  earlier in the run and one for the player. The latter reported a 15-second
  queue startup timeout. Keep the time limit and both tracks. Perform a
  separate controlled run after shutting down the simulator and booting it
  with the system awake. Real playback and audible speech remain unverified.
- Both Watch suites passed on the same 08 inputs, including all 158 host
  tests in 13 suites (226.756 seconds) and nine UI executions (160.304
  seconds). A subsequent simulator diagnostics helper reported a missing
  simctl executable. Both test processes returned success. Retain the
  diagnostics issue separately from test outcomes.
- [09 inputs](261215_Court_Build8_09_v1.0.sha256) differ from 08 in
  iPhone ContentView, RecordingLibraryView and PadelStrokeLabUITests only.
  The 191-input [inventory](261215_Court_Candidate_v1.0.sha256) now hashes to
  `5d065a7c29495b05d580c223748e7694473852bee9acad8adecbfaf4d924c002`.
  No Watch, Core, permission or recording changes. Rebuilt the iPhone
  test products, Release simulator and generic iPhone Release builds.
  All three passed. The signed Debug build and signature, profile and
  companion checks for both Padel Master 1.0 (8) products passed again.
  The simulator guide tests now require both recording modes, the camera
  instruction, spoken labels, the Watch stop control and the review link.

## 09 full runs and targeted diagnosis · 16 December

On the original dedicated iPhone 15 Pro simulator with iOS 27 the full app
suite had 167 passes, one hardware-only skip and one playback failure. Two complete sets passed in 113.684 seconds.
The native player deadline failed again after a clean boot. Simulator logs
show a system UI sound startup timeout before the player test and an
audio queue startup timeout during the test. A separate fresh simulator
will probe the same native test with no code or time limit changes.

The 09 UI suite passed both previously interrupted scrolling checks, the
offline deletion case and the standard and large-text guides. The added
empty Sessions check failed at line 133. Xcode reported the expected text
on screen but inherited the enclosing card identifier on all three children.
Use a unique label query within that card, retaining the exact mode and
multiple-stroke assertions. 10 is a UI test correction only. Preserve
all earlier failures and verify a full suite on the corrected test runner.

## 10 candidate and audio isolation · 16 December

The [10 source list](261215_Court_Build8_10_v1.0.sha256) differs from 09 only
in `PadelStrokeLabUITests/PadelStrokeLabUITests.swift`. The new inventory
has SHA-256 `2d7da94a71e8fac44f8d0c9af7e3c76c7d3cfb46441a1b88abcea80faf44ca64`.
The empty-state check passed on a new iPhone 15 Pro simulator running iOS 27
in 12.024 seconds. The runner checks both the parent identifier and the
specific visible opening sentence. It still checks both pieces of guidance.

The same native player test failed alone on the new simulator and again
after all simulators were shut down and the idle simulator-only audio
helper was restarted. The two timeouts affected the system UI sound and
the native playback audio queue. No test limit, track or playback condition
changed. A separate macOS command-line experiment outside the app using a
silent AVAudioPlayerNode terminated with “player did not see an IO cycle.”
A second, player-free probe started an AVAudioEngine with a silent mixer.
Its default 48 kHz output node reported sample time 0 at both 350 and 700 ms.
The console reported locked. This establishes a host audio problem during
the test window. It does not prove that the lock was its cause or that
Padel Master will pass when output is restored.

Before continuing, check that the Mac output sample time advances. Then
run the full unchanged iPhone app suite and verify the native AVPlayer
test, including both tracks, decoded position, increasing playback time
and release. Never omit audio to clear the gate. Confirm actual spoken
labels on the physical phone before field use.

## Earlier verdict · 16 December, 04:09 Dubai

Use the [10 inventory](261215_Court_Candidate_v1.0.sha256) and compare the
affected paths to each earlier source list. The app products are Padel Master
1.0 (8). The filename suffix identifies the verification revision only.

| Check | Source and destination | Result |
| --- | --- | --- |
| Shared logic | 07, unchanged through 10, macOS with Xcode 27 | 667 passed in 72 suites |
| Watch host and interface | 08, unchanged through 10, watchOS 27 simulator | 158 host and 8 UI cases passed. Nine UI executions include a launch configuration. |
| iPhone host | 09, unchanged through 10, iPhone 15 Pro iOS 27 simulator | 167 passed, one failed, one hardware-only skip. Playback blocked. |
| iPhone interface | 10, clean iPhone 15 Pro iOS 27 simulator | 30 cases passed with zero failures or skips. Xcode logged 33 executions in 2,367.551 seconds including repeated launch configurations. |
| Signing and Release | 09, app inputs unchanged through 10 | Signed development build verified. The 08 Watch and 09 phone Release checks passed on the corresponding simulator and generic device destinations. |
| GitHub and physical validation | Published branch still at 6861c30, draft PR 5 | No candidate CI or final independent review. No installation of this candidate. Physical data quality unknown. |

Both 08 and 09 phone host result bundles report the same hardware-only skip.
`VideoMotionCopyTests/temporaryArchiveRequiresCompleteProtectionOnDevice()`
requires a physical iPhone. Keep the temporary export protection check in
the bench protocol. Simulator metadata cannot certify file protection.
The 10 UI run passed the guide and Sessions assertions. Its post-run diagnostics
helper separately logged the earlier simctl lookup error. The result bundle
and xcodebuild process both confirm successful UI execution.

The Mac reported its lid closed and screen locked at the checkpoint.
The iPhone was available and the Watch unavailable. Check again before
installing. The source inventory and working tree whitespace checks passed.
The independent review, installation and court experiment remain open.

## Local verification after audio recovery

16 December, 10:51 Dubai. The revision 10 [inventory](261215_Court_Candidate_v1.0.sha256)
matched all 191 inputs before and after the run. No app, test, timeout or build
setting changed during the investigation. Local verification covers the code
now at [dc06e3e](https://github.com/michaelschlunegger-creator/PadelStrokeLab/commit/dc06e3e030f652d3e885dd3e7fb22c05906a3518).
The index matched all 191 tested inputs. The submitted PR revision requires
separate automated checks and independent review.

With the lid open and the console active, two isolated silent 48 kHz
AVAudioEngine checks each advanced 16,896 samples in about 350 ms. Earlier
measurements stayed at zero. This observed recovery does not establish the
specific cause of the earlier audio failure.

Both runs used Xcode 27.0 and the same prebuilt iPhone 15 Pro iOS 27 simulator
test products, with an isolated host and parallel execution disabled. The
reproduction command uses private paths and the selected simulator identifier
provided by the operator. Use a different output directory for each run.

```sh
xcodebuild test-without-building -xctestrun "$PHONE_RUNNER" \
  -destination "id=$PHONE_ID" -resultBundlePath "$RESULT_PATH" \
  -parallel-testing-enabled NO -only-testing:PadelStrokeLabTests
```

| Case | Initial run after unlock | Same inputs after load settled |
| --- | --- | --- |
| Native player, seek, advance and release | Passed in 1.574 s | Passed in 1.609 s |
| Two complete sets, media and verified motion | Passed in 103.576 s | Passed in 102.922 s |
| Whole-practice deletion and peer acknowledgment | Drain assertion failed, case took 11.326 s | Passed in 1.758 s |
| iPhone app suite | 167 passed, 1 failed, 1 skipped | 168 passed, 0 failed, 1 skipped in 649.624 s |

The initial failure was the two-second background-drain assertion at
`OwnerPracticeDeletionTests.swift:241`. Subsequent checks for local and peer
completion, recording scope and removal passed. The Mac was under heavy load
during the run. A separate run after load settled passed with the same two-second
limit. The time correlation does not prove a cause. Keep this failure visible
in CI and independent review. A repeated timeout requires investigation.
The post-run simctl diagnostic warning recurred. The final xcodebuild exit
status was zero and the result bundle reported zero failures.

The only skip was `temporaryArchiveRequiresCompleteProtectionOnDevice()`.
Check it on the physical iPhone. The earlier 667 shared tests, 158 Watch
app tests, eight Watch UI cases and 30 iPhone UI cases have unchanged inputs.
These results cover 1,031 passing checks across the applicable runs.

Xcode listed both physical devices as available at the checkpoint. Each
reported OS 27.2.1. The signed 1.0 (8) products passed strict signature,
expiry, development entitlement, device inclusion and companion checks.
An initial script required a literal profile identifier match. The phone
profile is a wildcard, so the corrected check verified its allowed prefix
and team. The Watch profile matched exactly. No credentials or device
identifiers are included. Nothing was installed.

The owner approved the scoped Git publication. Verify clean CI for
the submitted commit and obtain an independent review. The current 15-minute
CI Core step is shorter than the measured local runs. Retain the limit
and report any actual CI failure. Verify both installed versions before
the [indoor protocol](../261215_Court_Test_Readiness_v1.0.md).

## Historical document checksums

The public copies below replace one absolute developer checkout path per
document with the repository name. Earlier reviews refer to the original
hashes. The private originals were saved before this change. This table
preserves that distinction. No product requirement or code input changed.

| Document | Original SHA-256 | Public copy SHA-256 |
| --- | --- | --- |
| [261025_Video_Motion_Completion_Plan_v1.0.md](../261025_Video_Motion_Completion_Plan_v1.0.md) | `660017452cb41a4f42e0d68d406a91cb8fd87bece1cd63b7c217e70c24248c0c` | `001df0a2d5d3766afab405f7157c19c68d9f13390fe1481a69d6a78a16b40eaf` |
| [261025_Deletion_Capacity_Contract_v0.1.txt](../architecture/261025_Deletion_Capacity_Contract_v0.1.txt) | `d429df98e3c8f1fdf0343e71651831f124c6c7e716c7716a941ae90808d42529` | `a5099c68bb7cd409fb8e6d6953c9bc84524c36df257ccdf7ccdc703dd5718f33` |
| [261025_Phone_Duplex_Correction_v1.0.md](../architecture/261025_Phone_Duplex_Correction_v1.0.md) | `18c5200e1423bc5c0c0bcd24f1b1d8bc71aae66eca8cf4d8b2539963a094e3bc` | `91e1b5d537328dfc1272153534490c042825bde128001c1924c43ddf283c5f7f` |
| [261110_Step2_Export_Ownership_Contract_v0.1.txt](../architecture/261110_Step2_Export_Ownership_Contract_v0.1.txt) | `e8013273bd67345020c9c2432d15e3501239e225c94cf5019340664f585f1f01` | `ab0a8cc740b4f67ef3b172589f8b8dd03d4a459aa45ec783dc9f809151a8e2c3` |
| [261110_Step2_Legacy_Lock_Contract_v0.1.txt](../architecture/261110_Step2_Legacy_Lock_Contract_v0.1.txt) | `b31a0ead6fca394fe5f4427c5986dcceb06af5856dbfc8495ca1b374238965d6` | `106004ec76e35629eb9dd316dfb91621ac41b2c25c51fae5b7fc45460713a306` |
| [261110_Step2_Legacy_Lock_Implementation_v0.1.txt](261110_Step2_Legacy_Lock_Implementation_v0.1.txt) | `5d3a2573d5d7ed2802582db37be53568f8991580376c5799d0a953fdf4881759` | `0f487ca55f470b5a963e4ba6872a36d135e0216affd908108b811992042749c7` |
