# Phone Start and segment receipt checks

**17 December 2026 · Padel Master 1.0 (8) · [Draft PR 5](https://github.com/michaelschlunegger-creator/PadelStrokeLab/pull/5) · [Verification log](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/docs/project-records-261216/docs/history/261216/261216_Verification_Log_v1.0.md)**

## Decision

The [previous correction](261217_Court_Recovery_v1.0.md) passed all seven
[hosted checks](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49939785986) at `5f6a2bc`. The hosted iPhone ran 180
app tests successfully and skipped the hardware-only check. Playback
passed in 2.054 seconds. Local playback had failed while the Mac audio
clock was stationary. The fresh independent review blocked installation
for two additional, reproducible risks. No changes to sensor limits, storage
limits, permissions, model scoring, distribution or deployment targets.

## Expiry while saving Start

An incoming Watch request could pass the phone's admission check, spend
the last part of its remaining time saving the intent, then start native
capture after expiry. The correction checks confirmed timing, preview,
scene and the original arm again at the point of use. The proposed Start
must also remain within its own acquisition budget. A rejected Start
never launches the camera and microphone. The retained receipt records
the original intent. It is not evidence of a recording.

The first test advanced the phone clock from 14.999 to 15.001 seconds
only after storage committed. Xcode reported five failed expectations
before the change. The original deadline test, the separate 12-second
startup test, the unconfirmed timing case and the existing calibration
test passed after correction. A Core-only test fixture changed during
the first targeted build. That result served as a diagnostic and a
separate frozen build was used for the full suites.

## Interrupted segment publication

The original store created a final receipt before finishing its write.
A partial receipt could then stop the library from opening a previously
sealed segment. The corrected store stages and syncs the complete record
in the same directory, publishes with an exclusive rename, then syncs
the directory. A duplicate cannot replace a receipt. Existing invalid
committed metadata and unknown files still block access.

All three interruption cases failed before the change and passed afterward.
The tests verify the earlier sealed segment on reopen, a partially written
temporary file, complete receipts after publication, duplicate and competing
publication, and rejection of malformed evidence. The wider selection of
42 Core tests across six suites passed. It includes media index capacity,
retained access, replay, deletion and archive checks.

## Source inventory

The [192 inputs](261217_Court_Deadline_Inputs_v1.0.sha256) have SHA-256
`a68104f3a9805196c83da96211c2caf0d10a14593bc5535ec5695f9148eab86c`.
The five changes from `5f6a2bc` are the iPhone coordinator and test,
the shared media store and test, and four inventory references in the
workflow. No test filter, deadline, minimum platform or build command
changed. Use the [local commands](261217_Court_Recovery_v1.0.md#reproduction-and-next-action)
with a new result directory and the isolated hosts from the workflow.

## Local results on the same inputs

The 11 build and test invocations matched the inventory above. Xcode 27.0
build 27A266a and OS 27.0 simulator runtimes were used. Private result
bundles and logs remain on the development Mac.

| Suite or build | Outcome |
| --- | --- |
| Shared package | 667 tests passed across 72 suites in 1,105.603 seconds |
| Watch simulator | 159 app tests and eight UI cases passed. The UI suite ran nine executions. |
| iPhone 15 Pro simulator | 181 app tests passed, one failed and one was skipped. All 30 UI cases passed in 33 executions. |
| Release | Both apps built for generic OS and simulator destinations, four successes. |
| Debug | Signed iPhone and companion builds verified as Padel Master 1.0 (8) including provisioning, identifiers and companion settings. No installation. |

Xcode's result reader verified the suite totals. A post-test diagnostics
helper still reported a simctl lookup failure after the simulator suites.
The native iPhone playback test timed out again at its existing 20-second
assertion. The audio queue logged a failed start. The Mac reported its
lid closed and its screen locked. The earlier host audio probe had no
render progress. This remains unresolved. The one skipped test checks
complete file protection and requires a physical iPhone.

## Delivery

The code and supporting documents are retained in the existing draft PR
as a development checkpoint. The owner wants correspondence and decisions
kept in Git. A separate [archive](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/docs/project-records-261216/docs/history/README.md)
keeps the later job results and review outcome tied to the exact submitted
commit. No approval to merge, release or bypass verification is implied.

Open and unlock the Mac and verify that the silent output clock advances.
Repeat the full phone app suite with the original native player assertions.
Require local clearance, exact-source hosted checks and a fresh independent
review before paired installation. Both devices must be reachable.
Use the [indoor protocol](../261215_Court_Test_Readiness_v1.0.md) before
collecting any court evidence.
