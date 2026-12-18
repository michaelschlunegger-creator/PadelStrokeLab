# Padel Master recording recovery and camera checks

**15 December 2026 · Development build only · Hold physical use**

[Direction](../261214_Development_Direction_v1.0.md) · [Completion plan](../261025_Video_Motion_Completion_Plan_v1.0.md) · [Prior evidence](261109_Step2_Data_Lifecycle_Evidence_v1.0.md)

The work is local on `feature/watch-video-motion` at published parent
`6861c309e12df803d1cca9550bd765d3ce175ddd`. Draft [PR #5](https://github.com/michaelschlunegger-creator/PadelStrokeLab/pull/5)
targets `feature/guided-padel-setup` at `2e6e4df`. No current CI or committed code review.
Use Xcode 27.0 (27A266a), iOS 27 and watchOS 27. The simulator inputs are synthetic.
Do not include device identifiers, personal recordings or health data in Git.

## Work and acceptance criteria

| Scope | Required behavior | Failure condition |
| --- | --- | --- |
| Lifetime admission | Serialize the first reservation under the canonical base. Count legacy and current histories once, distinct outstanding practices and unidentified artifacts. Allow another set of the same practice. | A producer can spend someone else's reserved deletion slot or an unknown artifact is removed. |
| Import and transfer | Require a canonical manifest, source hash, pinned file identities and byte-for-byte matching prefixes before reusing scratch. Maintain original source and checked deletion after retry. | A filename alone proves ownership, a damaged or foreign partial is cleared or a deleted practice is recreated. |
| Watch export and discovery | Write in the managed outbox under the same capacity checks. Keep older nested readbacks readable. Recognize only a single verified duplicate of a permanent telemetry witness. | Outbox growth exceeds its limit or provisional or changed witnesses become trusted. |
| Save Copy | Check the selected set, scope, consent and incoming deletions. Independently inspect the archive. Keep the lease until the Files result and physical dismissal. | A stale handoff, unrelated lost deletion, false success or removal while the consumer may still be reading. |
| Simulator camera path | iPhone asks for racket hand and current wrist, then offers motion only or mixed forehand and backhand. Watch checks fit and starts or stops a set. Distinguish preview, real writer samples, durable Watch chunks, timing, saving, partial and transfer pending. | False readiness, persistent capture after Stop, stale restart, lost motion-only path or live personal capture. |

The retained history limit is 512 in total. A single ledger also needs room for
its identity and one atomic replacement within 513 names. This can stop new
admissions at 511 in a single ledger. Existing records stay intact. No eviction.
At full capacity an existing completed command remains replayable.

Use the local copy only on explicit request. A Files destination is the owner's
choice and can be outside the app. No automatic upload. The app cannot retract a
saved copy. An in-flight provider without a terminal delegate result stays pending.
New combined capture is simulator-gated. Real camera and microphone are unavailable
on the simulator. Writer tests use synthetic inputs. No automatic shot judgment.

## Preserved earlier results

| Run | Observation |
| --- | --- |
| lookup-red, lookup-01, lookup-02 | Missing lookup, partially integrated admission, then an invalid foreign-owner fixture. Corrected the test to use a distinct owner. |
| history-01, history-02 | A fixture retained the first channel across reopening. Releasing that test reference allowed 52 focused tests in eight suites to pass in 53.074 s. |
| phone-export-01, phone-copy-02 | Simulator protection metadata was absent. Compare against a control file and keep the physical protection test separate. Second run failed at the older review test's missing export URL before the deliberate persistence failure. Subsequent diagnostic run passed that suite. Underlying intermittent cause remains unconfirmed. |
| [Lifetime and copy](261215_Lifetime_And_Copy_v1.0.sha256), core-full-01 | Interrupted before completion. Two cold restart cases tried to use a newly fenced writer to create bytes after deletion. Now assert production rejection, then simulate external restoration from an independent archive and check the original bytes. |
| recovery-red, recovery-01 | Six failures reproduced in the empty telemetry root, pre-payload receipt stages and last-slot transport. The selection then passed four tests with 12 cases across two suites in 76.475 s. |
| [First build](261215_Recovery_Camera_v1.0.sha256), [host](261215_Recovery_Host_v1.0.sha256) | iPhone build failed on a missing actor hop in a diagnostic. Corrected it. The next Debug test build passed. The host run was interrupted. The disposable host lacked its mandatory synthetic launch argument and the camera set test did not observe the held Stop reply. Preserve both failures. |
| resume-red | A subsequent test reproduced two failures reopening a telemetry bootstrap and three failed recoveries during archive mirroring. Unknown and damaged bytes remained intact. |

## Verification procedure

Use `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` and external build
directories. Verify the snapshot with `shasum -a 256 -c` from the repository root.
Use `swift test --package-path Packages/PadelCore --no-parallel --jobs 2` with
the named suites. For app-host tests use `xcodebuild build-for-testing` and
`test-without-building` with parallel testing disabled. Use a copied runner
beside the built products. Require `--motion-statistics-fixture=unavailable`
for PadelStrokeLabTests and a fresh `--owner-watch-fixture=<UUID>` for the
Watch test host. UI tests launch their own offline wizard fixture.
Retain private command logs and result bundles outside the repository.

## Checked recovery snapshot

[Source manifest](261215_Checked_Recovery_v1.0.sha256) covers 175 inputs. The
[restart test correction](261215_Practice_Restart_v1.0.sha256) differs only in
`PracticeHistoryAdmissionTests.swift`. It makes the restart test expect the
required interrupted status and reopened-partial marker before comparing every
encoded byte. No implementation, app-host test or timing threshold changed.

**Core resume-01.** 61 tests in eight suites, two issues in 209.272 s.
Both bootstrap cases reopened successfully. A comparison to an unmodified
open practice failed because reopening an unfinalized practice intentionally
marks it interrupted. All five intermediate mirror cases passed, including
damaged and extra files preserved through retry. The other suites passed.

**iPhone isolated-phone.** PadelStrokeLab Debug on the disposable iOS 27
simulator, build and execution successful. The result bundle reports 18 passed
tests, 43 passed cases and one device-only skip across four suites in 34.589 s.
The synthetic host assertion passed. Tests covered current Watch acceptance,
queued setup, return to ordinary backhand, permission/authority denial,
leaving during asynchronous camera preparation, waiting for durable motion,
Stop and arming a distinct second set. All enabled VideoMotionCopyTests and
the three local-withdrawal scenarios in OwnerPracticeReviewTests passed.
Held presenter tests verify lease and command ordering. They do not prove
real Files provider behavior. Simulator AVFoundation diagnostics and compiler
warnings remain in the private logs. No test timeout was increased.

**Watch isolated-watch.** PadelStrokeLab Watch App Debug on the disposable
watchOS 27 simulator. Test build and execution successful. The result bundle
reports 11 tests, 19 passing cases and zero skips in two suites in 61.931 s.
OwnerPracticeDeletionTests covered actual lifetime contention, old nested
readback, eight witness scenarios, restart at first publication and unknown
staging bytes. WatchVideoMotionCoordinatorTests covered display readiness,
wrist and phone checks, both durable streams, mixed-mode pause restrictions,
missing phone evidence and local Stop before a peer reply. Each app was tested
in isolation. No paired radio or physical sensor evidence is implied.

**iPhone phone-wizard.** The offline UI test
`testOfflineMixedModePreservesWristGuidanceAndRestoresOrdinaryDrill`
passed in 33.241 s. One test in the result bundle, no failures or skips.
The script selected a right racket hand and a left Watch wrist, changed
Backhand to Video + Motion, checked wrist guidance and disabled camera access
while offline, then verified that motion only restored Backhand. The Xcode
debugger lookup diagnostic is retained. This was an offline route check.

**Core resume-02.** The corrected [175-input snapshot](261215_Practice_Restart_v1.0.sha256)
passed 61 tests, 144 cases, eight suites, zero skips in 88.358 s. The selection
used the following filter. All 175 inputs also matched the private checkpoint
copy. Keep the previous failed runs alongside this bounded result.

```text
PracticeHistoryAdmissionTests|OwnerPracticeDeletionV2ColdRestartTests|OwnerTelemetryStoreTests|OwnerPracticeExportAdmissionTests|OwnerPracticeExportLockOrderTests|OwnerPracticeBundleTests|OwnerPracticeTransferTests|VideoMotionBindingLookupTests
```

**Review scope.** The local read-only review flagged incomplete mirror recovery,
empty telemetry startup, earlier transfer and Watch staging gaps, and the order
of Files authorization. The implementation now claims the handoff before UIKit
receives the URL. The updated snapshot still needs fresh independent review.
Hardware proof, the full Core run and integrated release checks are outstanding.

## Remaining work and release decision

1. Finish safe recovery when the complete donor is unavailable or a crash
   leaves derived import files or a partially built owner export. The current
   exact-source retry handles a canonical manifest, partial mirror and matching
   component prefixes before raw import. Unknown, old or conflicting partials
   can block unrelated deletion. Preserve them. Never infer ownership.
2. Establish real Files cancellation, consent withdrawal and detachment
   behavior, including interrupted provider handoff. Recheck the older export
   failure and the camera Stop timing under controlled load. A passing isolated
   selection does not clear the interrupted broader run. Resolve the compiler
   warnings in the affected paths before release.
3. Show both screens together across two sets with actual paired transport,
   replay the original audio with wrist motion, verify timing uncertainty and
   editable labels, then verify deletion and independent read-back. Keep the
   physical collection switch off until the integrated checks pass.
4. Follow the development direction for the frozen commit, independent review,
   clean CI, Release builds, device-only protection checks, bench and court.
   The owner authorizes Git publication and merge separately.
