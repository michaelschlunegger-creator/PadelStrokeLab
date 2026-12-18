# Watch Start deadline and iPhone playback

**17 December 2026 · Padel Master 1.0 (8) · Owner trial · [Draft PR 5](https://github.com/michaelschlunegger-creator/PadelStrokeLab/pull/5) · [Verification log](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/docs/project-records-261216/docs/history/261216/261216_Verification_Log_v1.0.md)**

## Why the prior build stayed on hold

[All seven hosted checks](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49971706559) passed on `fef937d`.
The independent reviewer confirmed the [phone deadline and receipt corrections](261217_Court_Deadline_and_Receipts_v1.0.md)
and found one additional problem on Watch. A heartbeat can renew the
15-second window during which the phone is ready. After the player taps
Start, both devices still have only 12 seconds to start recording.
The Watch checked only the first deadline after saving its intent. A slow
write could cause it to send Start after the second deadline.

## Correction and test contract

The Watch now checks the original readiness window and the pending Start
on one monotonic clock reading after storage. It rejects a clock reversal
or an expired deadline, retires the attempt and requires a fresh setup.
Saving the intent alone never authorizes recording. No timeout, transfer
rule, storage limit, owner restriction or sensor setting changed.

The new Watch test `localStartRetainedAtStartupDeadlineCannotUseRenewedArm`
renews readiness and advances the test clock to exactly 12 seconds after
Start. On the original code it failed with three issues and Xcode exit 65.
The request went out, no stale error was raised and automatic retirement
did not occur. The test requires zero outgoing Starts, zero motion starts,
retirement and successful discovery of a different setup. The prior
readiness-expiry and normal start cases remain in the same suite.

## Reproduction

The [192 inputs](261217_Court_Watch_Deadline_Inputs_v1.0.sha256) have
SHA-256 `ad079c03705c7c2633d2565afd2135e66582e6857fe5d72568b01c3834703765`.
Only the Watch coordinator, its test, one iPhone UI test and four references in the
workflow differ from the [preceding inventory](261217_Court_Deadline_Inputs_v1.0.sha256).
Use Xcode 27.0 (27A266a), iOS and watchOS 27.0 SDKs and local 27.0
simulators. Follow the [local commands](261217_Court_Recovery_v1.0.md#reproduction-and-next-action)
with a new result directory. Generate isolated hosts from the workflow.
Run the iPhone app and UI targets separately, then the Watch app and UI
targets together. Compare the generated inventory before and after each
command. Keep Xcode result bundles and signing details private.

## Local verification

After the Mac reopened, an independent silent audio probe advanced by
26,608 samples in approximately 0.55 seconds. In the earlier closed-lid
check the audio clock did not move. This establishes a change in the
test environment. It does not establish why the earlier run failed.
The native playback assertion, timeout and sound settings are unchanged.

### First run

The first local inventory was `f2ac287134a8b308d3860057c1b3c269d88397b5a318f0991c1a447ccc6735d0`.
All ten build and test invocations matched that inventory, including
the following two failures. The application code did not change afterward.

| Check | Result |
| --- | --- |
| iPhone app | 182 passed and one physical file-protection test skipped out of 183. Native video seek and close passed in 1.742 seconds. The two-set media and motion test passed. |
| Watch app and interface | 159 of 160 app tests passed. Eight UI cases passed in nine executions. The new test saw the correct automatic terminal phase but attempted replacement before cleanup completed. The handler returned `.busy`. Xcode exited 65. |
| iPhone interface | 29 of 30 cases passed, or 32 of 33 executions. At line 95 of the original test, the partial-copy value was still off when queried just after the tap. Xcode exited 65 before Files opened. |
| Release | All four builds passed for the two device and two simulator destinations. |
| Signed Debug | The iPhone, standalone Watch and embedded Watch signatures, provisioning, application IDs, entitlements and companion link were verified. The two Watch executables matched. Both products display Padel Master 1.0 (8). |

The device-only test is `temporaryArchiveRequiresCompleteProtectionOnDevice`.
The [previous shared package run](261217_Court_Deadline_and_Receipts_v1.0.md)
passed 667 tests in 72 suites. There were no changes to the shared package.
The current GitHub run must check the shared suites on this revision.

### Test corrections

- **Watch.** A terminal phase is visible before the asynchronous close has
  flushed its receipts and released the reservation. The test waits for
  automatic termination first, joins that existing close, requires the
  specific stale error for the old scope and requests one replacement.
  It cannot accept a busy error as proof that an old scope is invalid.
- **iPhone.** The event log placed the tap inside the switch. The final
  video frame preceded the tap, so it cannot establish why the value
  remained off. The test now requires one enabled, hittable native switch
  and both initial values off. After one tap it observes both values for
  up to five seconds and checks both again. It keeps synthetic diagnostic
  attachments and all the original picker identification, cancellation and
  second-preview assertions. There is no second tap or automatic retry.

The post-test diagnostics process could not find `simctl` on the first run.
A separate console filter also had an invalid expression. Exit statuses,
full logs and Xcode result summaries were checked directly. The signature
check reads plist entitlements and verifies the signed app identifier
against the profile's allowed scope, including the iPhone development
profile's wildcard. No system developer setting or signature was changed.

### Verification after the two test changes

The final inventory differs from the first run only in the two test files.
Both test hosts were rebuilt. The full affected suites ran on that final
inventory without retries. The Watch suite passed 160 app tests in 13
suites and eight UI cases in nine executions. The deadline regression
passed in 2.621 seconds. All 30 iPhone UI cases passed in 33 executions.
Files cancellation and a second preview passed in 126.970 seconds. The
diagnostic helper still reported a missing simctl lookup after both
runs. Xcode exited zero and the result bundles confirmed the totals.

The iPhone app suite, Release and signing checks above were run before
the two test-only edits. The signed binaries are unchanged. The combined
hosted checks and independent review must verify the submitted commit.
Follow the [verification log](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/docs/project-records-261216/docs/history/261216/261216_Verification_Log_v1.0.md) for those results.
The [indoor protocol](../261215_Court_Test_Readiness_v1.0.md) remains
necessary before the first ten forehands and ten backhands. No physical
device installation or court result is asserted here.
