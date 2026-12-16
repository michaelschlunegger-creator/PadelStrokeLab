# Interrupted imports and Files cancellation

15 December 2026 · Padel Master · Step 2 · Local development only

[Project direction](../261214_Development_Direction_v1.0.md) ·
[Prior evidence](261215_Recording_Recovery_and_Camera_v1.0.md) ·
[Issue 4](https://github.com/michaelschlunegger-creator/PadelStrokeLab/issues/4)

The published parent is `6861c30` on `feature/watch-video-motion`. The starting
working copy matches the [175-input checkpoint](261215_Practice_Restart_v1.0.sha256).
Use Xcode 27.0 (27A266a) and the 27 SDKs. The original index and local changes
must survive. All inputs are synthetic. No physical installation, network
upload, cloud destination, Git publication or version change is part of these tests.

## A. Interrupted import

**Player impact.** A crash during transfer of practice A must not prevent the
owner from removing an unrelated practice B when the retained data proves
their distinct identities. Preserve A byte for byte. A full local archive in
a private staging folder can establish ownership for deletion even if the
sender is gone. It cannot establish that the transfer completed.

**Boundary.** Limit changes to Core owner bundle inspection and deletion,
with regression coverage in PracticeHistoryAdmissionTests. Keep published
receipts strict. No change to the wire format, history budget, acceptance
of a transfer, current consent, or authority to publish. Every destructive
operation needs the original deletion authorization, publication lease,
verified identity and durable intent. The same checks apply on restart.

**Verification.** Simulate a process exit inside the real raw importer using
its injection boundary and retained private stage. Remove access to the
synthetic sender. Cover a single extracted set of a multi-set practice, the
last set, damage, unrelated payloads and a change after intent. Check actual
recording IDs against the verified mirror. No incomplete stage may become a
receipt, visible practice or successful transfer. Preserve an unknown or
conflicting file and block unsafe deletion. Exercise normal import, cold
restart, capacity, transfer, deletion and published receipt regressions.

## B. Native Files lifecycle

Use an isolated disposable iOS 27 simulator and synthetic app data. Exercise
the production Save Copy path. Require explicit owner action, real system
picker presentation, a genuine cancel callback, detachment and cleanup,
and a second successful preparation. Never save to an external provider.
A simulated presenter still tests ordering and missing callbacks separately.
Device file protection and third-party provider behavior need physical proof.

## Execution record

The [input manifest](261215_Interrupted_Import_v1.0.sha256) covers 175 paths.
The private checkpoint was compared byte for byte. The initial change from
the preceding checkpoint covered three Core paths (406 additions and 63
removals) and two iPhone test or fixture paths (87 additions and eight removals).
The fixture represents a real partial recording with motion retained and
video absent. No bytes are presented as a playable movie.

GPT-6.3 Astra Extra High was selected explicitly for the two implementation
agents and the separate local reviewer. The parent ran the builds and checked
the source, test results and repository state. The saved Codex reasoning
default was updated from High to Extra High during the work. This records
the saved preference separately from the current chat.

Run the Core tests with Xcode 27 selected, an external scratch path and
`swift test --package-path Packages/PadelCore --no-parallel --jobs 2 --filter interruptedRawImport`.
The methods in PracticeHistoryAdmissionTests share the prefix `interruptedRawImport`.

| Local run | Result |
| --- | --- |
| raw-red | Failed in 3.960 s with 23 issues. An interrupted private stage blocked unrelated deletion. The legacy path accepted altered or unidentified files and could finish deletion incorrectly. |
| raw-01 | Five tests, 23 cases passed in 15.104 s. |
| raw-move-red | Five issues in 14.356 s. Moving a retained directory could appear to be successful deletion. Legacy commands could include the same recording as a different video practice. |
| raw-02 | Five tests, 25 cases passed in 17.334 s after correcting those paths. |

The deletion-only check reads the verified full local mirror, including
unextracted sets. It checks the ordered prefix of sets, content hashes,
per-set receipts, transaction locks and optional final telemetry. It does
not publish or reconstruct an absent final receipt. The live publication
lease, practice scope, original directory identity and recording IDs remain
required. Private and published artifacts have different acceptance rules.

The wider Core selection uses this filter.

```text
PracticeHistoryAdmissionTests|OwnerPracticeBundleTests|OwnerPracticeReceiptTests|OwnerPracticeTransferTests|OwnerPracticeDeletionTests|OwnerPracticeDeletionPrerequisiteTests|OwnerPracticeDeletionV2ColdRestartTests|OwnerPracticeDeletionV2ContextSummaryTests|OwnerPracticeDeletionV2ReceiptAckTests|OwnerPracticeDeletionV2ReceiptAckResumeTests|OwnerPracticeArchiveOwnershipTests|OwnerPracticeExportAdmissionTests|OwnerPracticeDeletionV2RootWitnessTests|OwnerPracticeDeletionV2TransportTests|OwnerPracticeExportLockOrderTests
```

**First broad result.** raw-wide passed 97 tests with 235 cases across
15 suites in 453.769 s on the first input manifest. Subsequent inspection
exposed paths outside that selection. Do not count this as a pass for later edits.

**Independent local review.** The reviewer identified restored or moved
copies after intent, conflicting recording IDs created after intent and
unverified legacy raw data. additional-red reproduced 68 issues across the
26 new cases. The [retry snapshot](261215_Retry_and_Files_Red_v1.0.sha256)
passed all 51 focused cases in eight tests in 21.076 s. The reviewer then
confirmed those three scenarios were covered. The additional check of
incoming copies and unknown raw files is tracked separately.

**Native Files verification.** PadelStrokeLab Debug, isolated disposable
iOS 27 simulator, Xcode build-for-testing and test-without-building. Run
`PadelStrokeLabUITests/OwnerPracticeReviewUITests/testNativeFilesCancelReleasesCopyAndAllowsAnotherPreview`
with parallel testing disabled. This offline fixture uses a new temporary root and
the system Files picker. No action selects Save.

- native-cancel01 failed. The local folder had a Cancel accessibility proxy
  overlapping More. Its screenshot and accessibility tree also proved a
  simultaneous native Save action and a false app refusal message.
- native-cancel02 failed at the added early-release assertion. The production
  code checked for a UIKit presentation relationship synchronously. iOS could
  establish that relationship after the call returned. The app could release
  the export lease early, which made it unsafe to rely on the copy.
- The focused change is confined to VideoMotionCopyPanel.swift. Reject an
  unavailable host before invoking presentation. Once presentation has been
  requested, retain the lease until the matching delegate reports the result
  and the concrete picker has detached. Time and disappearance alone confer
  no permission to remove the file. A missed system result can still leave
  cleanup pending. Reviewers must keep that limitation visible.

**Native cancellation result.** native-cancel03 passed in 92.016 s. Xcode's
result bundle reports one pass, no skips or failures. The inputs were
the retry snapshot with only the presenter replaced by SHA-256
`19f647eca1881c025e69f2b27bac12ebcc78a220d340d7ca860ded79307fe18c`.
The test verified that the temporary copy was still active under the real
Files UI. It returned from the empty local folder to Browse, tapped the
system Cancel button, saw cancellation, prepared a fresh preview and
cancelled that preview inside Padel Master. It never tapped system Save.
The simulator uses synthetic data. No real recording was opened or shared.
Earlier diagnostic collection failures involving simctl are retained.

**Private copies.** The second review identified legacy incoming directories
and inboxes without an ordinary raw directory, plus unexpected files beside
matching metadata in the newer deletion path. private-red recorded 49 issues
in 20 new cases. The [private copy snapshot](261215_Private_Copy_Checks_v1.0.sha256)
checks recording content and staged and private copies before removal. It
keeps the existing transfer protocol, deletion limits and legacy outbox
format. private-green passed 15 tests across four suites in 19.891 s.
These later changes affect the shared Core code, so the native result above
remains evidence for the specific earlier build only.

**Review and restart.** private-green exercised 47 cases. private-wide passed
110 tests, 292 cases across 16 suites in 469.122 s on the private copy snapshot.
It used the wider Core filter above plus the following execution cases.

```text
unscopedOrOtherPracticeRawAtRemoteSeed|archiveOnlyMetadataProof|semanticArchiveFactsExposeOnly|shallowHashValidArchive|originalStageParentMust|inFlightRealImportAtNotesBoundary|workDelayedAfterOuterCheck|oneHundredNinetyTwoOwnedCopies
```

The reviewer confirmed the staged raw and inbox checks. A separate restart
test then exposed a legacy interruption after removal of the live recording.
In parent-red the verified empty incoming directory remained, so the next
deletion attempt could no longer prove ownership. One test reported two
issues in 0.425 s. A newly added test is a new input snapshot.

## Final recovery checkpoint

[Final 175 source and configuration inputs](261215_Import_Restart_v1.0.sha256).
The legacy path now collects the checked identity of any empty import parent.
After all relevant preflight checks it verifies the directory identity and
emptiness again under the existing transaction and removes only that empty
directory. The live raw recording still proves ownership at that point.
The reviewer rechecked this correction and found the targeted regression
addressed. This is independent local review of working files. It does not
replace the separate review of a future Git commit.

parent-green passed 55 tests with 165 cases in nine suites, no skips, in
128.812 s. It includes 72 interrupted-import cases. The new legacy
`interruptedRawImportLegacyEmptyParentRetriesAfterRawRemoval` case passed
in 0.830 s. The exact selection was as follows.

```text
interruptedRawImport|OwnerPracticeDeletionTests|OwnerPracticeDeletionPrerequisiteTests|OwnerPracticeDeletionV2ColdRestartTests|OwnerPracticeDeletionV2ContextSummaryTests|OwnerPracticeArchiveOwnershipTests|OwnerPracticeReceiptTests|OwnerPracticeTransferTests|originalStageParentMust|archiveOnlyMetadataProof|unscopedOrOtherPracticeRawAtRemoteSeed
```

**Changed paths compared with the prior checkpoint.** The first group is
two production files and one test file. The second group is the UIKit
presenter, a DEBUG fixture and one UI test file. Both packages are within
the agreed file and line limits.

| File | Work |
| --- | --- |
| Packages/PadelCore/Sources/PadelCore/OwnerPracticeBundle.swift | Strict, deletion-only ownership inspection of interrupted stages |
| Packages/PadelCore/Sources/PadelCore/OwnerPracticeDeletion.swift | Preflight and restart checks across both ledger versions |
| Packages/PadelCore/Tests/PadelCoreTests/PracticeHistoryAdmissionTests.swift | Crash, ownership, substitution and untrusted-data regression fixtures |
| PadelStrokeLab/RecordingLibraryModel.swift | Offline mixed-set fixture on simulator |
| PadelStrokeLab/VideoMotionCopyPanel.swift | Retain the temporary archive through delayed presentation |
| PadelStrokeLabUITests/OwnerPracticeReviewUITests.swift | Native picker and repeated preview cancellation test |

**Integration evidence for the [restart snapshot](261215_Import_Restart_v1.0.sha256).**
The legacy cleanup removes the verified empty parent under the real transaction
before the live raw file. Both Debug test builds compiled with remaining
warnings in the Watch workout and recording services. The combined iPhone
run final-phone failed. The native picker presented a blank system sheet
and never exposed the expected action in time. The accessibility snapshot
retained the app's active copy state. This differs from the original false
refusal. No Save action was attempted. One app-host test also failed at
`OwnerPracticeDeletionTests.swift:241` waiting for a background drain.
WholePracticeAppActivationPhoneTests, OwnerPracticeReviewTests, the camera
second-set test and the enabled VideoMotionCopyTests passed. A file protection
case was skipped by design. Preserve the failed combined run. The load on the
host was high, but there is no proof that load alone caused these failures.

## C. Camera initialization when capture is disabled

A process sample from the first deletion fixture placed its main thread
inside AVCaptureSession initialization during construction of the library.
An unavailable simulator camera does not need a capture session. This is
a separate scoped change to PhoneVideoCapture.swift and PhoneVideoCaptureTests.swift.
Use the production adapter under its disabled hardware policy. Test
`disabledNativeCameraNeverConstructsPipeline` before and after. Require no
pipeline on initial access, empty snapshots, denied preview or shutdown.
Keep the acquisition policy and existing deadlines unchanged. Recheck
the previously failing tests and use the isolated runner on the final build.

The simulator-only observation test failed four assertions with the eager
initializer. The [camera admission change](261215_Camera_Admission_v1.0.sha256)
allocates the pipeline only on allowed preview preparation. The permission
check, queue ownership, no-camera simulator policy and writer preconditions
are unchanged. The independent reviewer found no material regression in
those two files. The production caller must still verify preview readiness.

camera-admission-phone passed 41 cases, failed one and skipped the device-only
protection check. The entire camera capture suite, enabled copy suite and the
previously failing deletion-drain test passed. The two-set camera case did
not observe the held Stop reply within its existing wait and reported the
first set as partial instead of motion pending. This run failed. In a separate
UI run, camera-admission-files passed the native cancellation and second preview
in 97.802 s. Camera access was disabled. This does not establish saved-copy
behavior or real-device media quality.

The Watch test build compiled. The final-watch runner hung before establishing
a connection, so it supplied no evidence for current Watch behavior. The
simulator diagnostic collector also reported that it could not find simctl.
Run each simulator separately. The owner’s physical devices are out of scope.

**Diagnostics.** The [stop test snapshot](261215_Stop_Diagnostics_v1.0.sha256)
adds failure-only observations in PhoneVideoMotionCoordinatorTests.swift.
All initial predicates and deadlines remain. Inspect the capture state at the
existing deadline without reading the store under a held reply. After release,
report only synthetic counts, failure categories and retained media state.
No private paths, personal readings, camera files or credentials belong here.

stop-diagnostic failed one of two tests. At the original polling boundary
the local capture request and acquisition were off, the sink was detached,
the coordinator was saving and it had sent no Stop message yet. The test
cleared its simulated reply hold before dispatch. That run ended with
motion pending, one successful finalization, eight accepted video buffers,
eight accepted audio buffers and zero drops. The separate held-shutdown
test passed. This explains the missed hold. It cannot establish why the
earlier run produced partial media.

The [updated Stop test](261215_Stop_and_Rearm_v1.0.sha256) separates two
observations that the old test conflated. It uses the existing 100 × 10 ms
local capture check, then the shutdown suite's 30-second test watchdog for
the durable request in place of the generic 200 × 10 ms poll. It requires
the exact first-set Stop ID, held response, no early finalization, verified
publication, eight video and eight audio buffers, zero drops, distinct
second-set identity and no automatic restart. Production timeouts are
unchanged. This checks ordering and completeness, not a guarantee of
dispatch within two seconds.

stop-check passed both cases in 23.703 s. The first-set case passed in
14.243 s and the held shutdown case in 9.448 s. This is the corrected
test with better checks for which Stop was held, after a separate boot
of the disposable phone. The independent reviewer examined the changes
to the test. The local cutoff check uses polling. The earlier partial result
under load has no established cause. A later successful test cannot rule
out dropped frames, writer backpressure or a native verification issue.

**Watch preboot.** After the runner connection failure, start the disposable
Watch independently with simctl bootstatus, wait for terminal readiness
and use a new synthetic fixture UUID in the Watch runner. booted-watch passed
seven tests with eight cases and zero skips in 18.401 s. The results cover
first export, interrupted import, withdrawal, old readback, preserving
unknown bytes, local Start and local Stop. No live phone or Watch data was
used. Xcode result summaries confirm the Files, two Stop and Watch results.
Both disposable simulators were shut down at the end.

The Watch binary and Core run correspond to the restart snapshot. The final
snapshot differs from it only in PhoneVideoCapture.swift and the two iPhone
test files PhoneVideoCaptureTests.swift and PhoneVideoMotionCoordinatorTests.swift.
The camera admission and Stop snapshots have identical production code. The
last change concerns a test and its synthetic observations only. The app-host
and UI selections are separate and overlap in purpose. Do not add their counts
to the prior runs or present them as one end-to-end test.

## Evidence limits and next experiment

- Architecture and risk gates remain in force. A retained full mirror
  and a verified nonempty prefix of sets can establish deletion ownership.
  An incomplete archive without a sender, an unidentifiable component,
  a partially written export or a crash inside extraction can still require
  recovery. Neither a filename nor the time spent waiting grants permission
  to delete it.
- Confirm repeated two-set recording under load with playable generated
  audio/video. Preserve any partial result. Use the per-stage diagnostics
  to distinguish acquisition loss from disk verification or transport delay.
  Do not describe one successful two-set test as reliability evidence.
- A persisted user export, a missing native delegate result, hardware file
  protection, real camera and motion acquisition, radio pairing and
  synchronized replay are not verified. Keep new capture simulator-only.
  No public AI assessment, TestFlight distribution or physical test is cleared.
- Original source, staged patch, diagnostics and result bundles stay local.
  A release requires publication under the project Git approvals, clean CI,
  fresh independent review, Release checks and paired phone and Watch proof.
