# Build 8 verification log

**16 December 2026 · Padel Master 1.0 (8)**

[Project records](../README.md) · [Draft PR 5](https://github.com/michaelschlunegger-creator/PadelStrokeLab/pull/5) · [Current workflow](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49801652084)

The owner requested continued work without repeated routine Git prompts
and asked for correspondence and documents in Git. The team kept code
and tests on `feature/watch-video-motion` and moved subsequent evidence to
`docs/project-records-261216` so that updates to this log leave CI inputs unchanged.

| Item | Observation |
| --- | --- |
| Submitted candidate | `68aa325c82a5ead9d4cd61d9f40f081ce57391f6` on `feature/watch-video-motion`. PR 5 is open as a draft against `feature/guided-padel-setup` at `2e6e4df46040c48dd2aaae0e19c3bdfbbad7dde8`. |
| Remote comparison | 604 GitHub files matched local Git objects and modes, including 407 files under docs before this archive. The local branch and its upstream agreed. |
| Local checks | The [192 input hashes](../../testing/261216_Court_Watch_CI_Inputs_v1.0.sha256) verified. The workflow was the only changed input since `5b56d58`. Both platform orders, 16 controlled boot checks, 20 shell steps, six unchanged build and test invocations and the aggregate requirements passed inspection. |
| Previous failure | Two hosted Watch jobs lost the watchOS 27.0 runtime after Release. [Investigation](../../testing/261216_Watch_CI_Runtime_v1.0.md). This revision starts the selected Watch simulator before the builds. |
| Signed applications | Both Padel Master 1.0 (8) apps passed signature, profile, identifier, companion and device eligibility checks. These are build checks only. |

## GitHub verification

The first two Core workers started verification. The other two were queued
at the initial check. All four groups, the iPhone and Watch jobs and the
aggregate verdict must pass on the same source. A fresh independent review
must clear any software blockers before installation.

No Build 8 installation, physical observation, court clearance, merge or
distribution is recorded at this checkpoint.

### Attempt 1

[Remaining suites](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49801652084/job/153435079612) and
[deletion](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49801652084/job/153435079722) were cancelled after
15 minutes 17 seconds. Both GitHub annotations reported that no hosted
runner was acquired. Each executed zero steps. Admission and retirement
started normally. Preserve this attempt and request only the missing
jobs and their dependants once GitHub closes the run.

Admission and retirement passed. The aggregate correctly failed and
the platform checks did not run.

### Attempts 2 and 3

[Attempt 2](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49801652084/attempts/2) retained the two successful
checks. GitHub again assigned no runner to either missing job. The jobs
executed zero steps. [Attempt 3](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49801652084/attempts/3) requested
deletion on its own. No runner started it within 15 minutes. The remaining
group kept its previous cancelled status. Both aggregate checks failed.

The [hosted image list](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md)
still identified Xcode 27.0 build 27A266a and the required simulator runtimes.
The repository had no configured private runners. The general Actions status
page showed operational. None of these checks proves capacity in this pool.
Request the two unexecuted groups on the same revision and keep both
successful jobs. No tests or timing requirements were changed.

### Attempt 4 and fresh dispatch

[Attempt 4](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49801652084/attempts/4) could not obtain either worker.
The job annotations and zero executed steps confirmed that nothing in
the test suites ran. The platform checks were skipped and the aggregate
failed. Requesting one worker in isolation had also failed.

GitHub [lists the required runner](https://github.com/actions/runner-images/issues/15397).
Its [watchOS image investigation](https://github.com/actions/runner-images/issues/14946)
describes a similar loss of the 24R362 runtime after simulator startup.
That report is a possible explanation for the earlier simulator failures.
The missing worker assignments happened before a simulator could start.

A [fresh workflow dispatch](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49815295872) on the same SHA
requested the complete suite with new jobs. All four workers started.
Preserve both runs independently. Accept a full passing run only after
checking the exact SHA and every required job.

### Shared tests on the dispatched run

All four groups and their coverage checks passed on `68aa325`. The job logs
reported 667 test declarations in 72 suites. The times below are test execution
times and exclude compilation.

| Group | Tests | Suites | Seconds |
| --- | ---: | ---: | ---: |
| [Admission](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49815295872/job/153482849546) | 65 | 3 | 663.707 |
| [Remaining suites](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49815295872/job/153482850554) | 583 | 67 | 428.248 |
| [Deletion](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49815295872/job/153482850566) | 18 | 1 | 273.538 |
| [Retirement](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49815295872/job/153482851344) | 1 | 1 | 604.852 |

Both platform workers started. The iPhone job passed Release, built the
Debug tests and entered the simulator suite. The Watch job reached the
new pre-build boot check. Neither platform has a final verdict at this point.

### Result at 68aa325

The [iPhone job](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49815295872/job/153493336717) passed Release,
Debug, 33 UI executions and the app suite with one physical-only skip.
The [Watch job](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49815295872/job/153493336860) ran out of time
during startup. The job annotation confirms the two-hour limit. No Watch
tests ran. A temporary network timeout while querying status was resolved
by reading the completed job. The aggregate check failed.

The three retained Watch inventories all contained two registrations of
watchOS 27.0 build 24R362. One was Ready and one Unusable. The latest
preboot check still showed valid paths. Both simulators were shut down
after cancellation. The underlying cause remains unconfirmed.

An independent design review supports pinning the Watch worker to one
known compatible 27.2 pair and limiting the two boot commands separately.
Keep the phone worker on 27.0. Keep the Xcode and SDK versions, deployment
targets and app unchanged. The next candidate must repeat full verification.

## Revised candidate e6efc50

The new [workflow and evidence](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/e6efc50f57aa51eb7e236440afc3b1de37ac91c3/docs/testing/261216_Watch_27_2_CI_v1.0.md)
are on `feature/watch-video-motion` at `e6efc50f57aa51eb7e236440afc3b1de37ac91c3`.
GitHub matched all 606 files including 409 under docs. The verified manifest
changed only in the workflow. App code, tests, Xcode 27.0, deployment
targets, SDKs and the iPhone job's simulator versions remain unchanged.
The Watch worker uses the pinned 27.2 pair. The hosted 27.0 Watch test
remains a coverage gap.

| [GitHub run](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49848106982) | Newly executed work | Worker assignment |
| --- | --- | --- |
| [Attempt 1](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49848106982/attempts/1) | [65 admission tests](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49848106982/job/153599548294) passed | Three other Core jobs had no runner, zero steps. The aggregate failed. |
| [Attempt 2](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49848106982/attempts/2) | [18 deletion tests](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49848106982/job/153616781094) passed | Two other Core jobs had no runner, zero steps. The aggregate failed. |
| [Attempt 3](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49848106982/attempts/3) | [583 remaining tests](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49848106982/job/153632227816) and [one retirement test](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49848106982/job/153632228523) passed | GitHub retained the earlier successful jobs. All four groups passed their coverage checks. Both platform workers started. |

The [Watch job](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49848106982/job/153647527369) started the simulator in 105 seconds.
The [phone job](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49848106982/job/153647527297) entered its simulator suite.
A boot or build result alone cannot prove recording on the physical devices.

### Platform results and Files investigation

[Watch](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49848106982/job/153647527369) passed Release, Debug,
158 app tests in 13 suites and nine UI executions. The [iPhone job](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49848106982/job/153647527297)
built both configurations and passed the app suite with 168 passes and
one hardware-only skip. One of 33 UI executions failed at
`OwnerPracticeReviewUITests.swift:121`. Xcode exited 65. The aggregate
failed. Keep this failed attempt.

Inspection of the synthetic test result showed a tap on Save Copy at
67.70 seconds and a 15-second wait beginning at 68.67. XCTest still
could not see the system Save control at 83.95 seconds. The failure
screenshot showed the local On My iPhone location, More and Save.
The subsequent accessibility snapshot, retained at about 96 seconds,
contained the expected document browser, Browse back control,
`DOCPicker.actionButton` labelled Save and the app's pending Files
message. No destination was selected. The evidence confirms delayed
visibility to the test. It does not prove that cancellation, a native
save or file cleanup completed in that failed run.

A fresh phone-only run was requested to check reproducibility. The same
app and UI test had passed on the previous commit. No source, deadline,
assertion or test selection changed. The test still must identify the real
system picker, cancel safely and allow a new preview. Keep physical native
save, readback and file protection as separate acceptance checks.

## 17 December 2026 · Complete software run

[Attempt 4](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49848106982/attempts/4) retained the passing Core and
Watch jobs. The [new iPhone worker](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49848106982/job/153737743339)
passed both builds, the app suite with 168 passes and one hardware-only
skip, and all 33 UI executions. The complete Files test passed in 121.505
seconds with the original assertions and 15-second picker wait. Review
the earlier timing failure alongside this pass.

The [aggregate job](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49848106982/job/153816754933) and all six
required jobs passed. The draft PR checks, local Git, upstream, published
branch and [192 inputs](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/e6efc50f57aa51eb7e236440afc3b1de37ac91c3/docs/testing/261216_Watch_27_2_Inputs_v1.0.sha256)
were reconciled at `e6efc50f57aa51eb7e236440afc3b1de37ac91c3`.
A fresh independent GPT-6.3 Astra Extra High review was requested for
the committed code after the successful run.

Signing and provisioning checks passed again for iPhone 15 Pro and Apple
Watch Ultra 2 on OS 27.2.1. Both products are Padel Master 1.0 (8).
Device eligibility does not establish connectivity. The phone query
timed out, Watch was unavailable and Xcode marked both unavailable.
The Mac did not detect the phone over USB. The owner was asked to
reconnect it. No installation or device test was claimed.

### Independent review of e6efc50 · BLOCKED

The independent review verified PR 5, the exact base and head, all 192
inputs and all seven latest GitHub checks. The review was assigned to a
separate Codex session with GPT-6.3 Astra and Extra High reasoning selected.
A model setting is not independent proof of the running service. The
reviewer examined the committed revision only. The Files and deletion
timing failures remain evidence and were not classified as separate
reproducible product defects.

Three software findings prevent supervised installation.

1. **Stale readiness.** Local heartbeats could renew a device's own
   15-second preparation indefinitely within the operation budget. A
   lost first reply could leave Watch showing Ready and prevent another
   setup. Require timely peer confirmation for readiness and Start.
   Expire the reservation on both devices without interrupting a real
   recording after link loss. See [protocol](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/e6efc50f57aa51eb7e236440afc3b1de37ac91c3/Packages/PadelCore/Sources/PadelCore/VideoMotionProtocol.swift#L277-L289).
2. **Interrupted video.** The production library did not invoke writer
   recovery. A valid sealed segment could remain inaccessible to replay
   and partial copy after an abrupt exit. Recover only with the matching
   owner, exclusive access and a valid publication check. Preserve unknown
   tails and partial status. See [writer](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/e6efc50f57aa51eb7e236440afc3b1de37ac91c3/PadelStrokeLab/PhoneVideoWriter.swift#L471-L490).
3. **Phone-only deletion.** A lost reply could leave video without a
   Watch recording or receipt. Sessions listed raw files and transferred
   receipts, so a practice with just phone media could lack a delete
   action. Show the owner a separate incomplete practice and use the
   confirmed paired deletion flow. See [library listing](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/e6efc50f57aa51eb7e236440afc3b1de37ac91c3/PadelStrokeLab/RecordingLibraryModel.swift#L118-L140).

The project director accepted the findings under the approved recording
and deletion plan. Correct each in a bounded package with regression
coverage. Revalidate the combined revision locally and on GitHub, then
obtain a fresh independent review before physical installation. The
existing signed products and successful CI apply only to the older code.

## 17 December · Corrected build 5f6a2bc

**Hold installation.** [Submitted source](https://github.com/michaelschlunegger-creator/PadelStrokeLab/commit/5f6a2bc4b9285bbb5b091dbe895b837e1074b8f7) · [Local evidence](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/5f6a2bc4b9285bbb5b091dbe895b837e1074b8f7/docs/testing/261217_Court_Recovery_v1.0.md) · [192 verified inputs](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/5f6a2bc4b9285bbb5b091dbe895b837e1074b8f7/docs/testing/261217_Court_Recovery_Inputs_v1.0.sha256)

The owner asked for all project correspondence, decisions and documentation
in Git. The three scoped changes were committed together with the results
of their combined tests. The new draft revision preserves all three
earlier findings, including the independent BLOCKED verdict on e6efc50.

| Correction | Regression evidence |
| --- | --- |
| [Readiness 0ca7324](https://github.com/michaelschlunegger-creator/PadelStrokeLab/commit/0ca7324bc51d37d9573732facb76b753f3c2976d) | Only accepted peer heartbeats renew pre-start readiness. The Watch checks Start again after suspended work. The stale readiness test passed in the hosted Watch suite. |
| [Media recovery b821756](https://github.com/michaelschlunegger-creator/PadelStrokeLab/commit/b821756ada01afe32dc907f0a5980aa47a4edf33) | The library can recover sealed segments of an authorized interrupted set. Both empty and nonempty abandoned tails passed their tests. |
| [Owner deletion 65a02f3](https://github.com/michaelschlunegger-creator/PadelStrokeLab/commit/65a02f34cebf25685b7346a073efeb9d86b708cf) | Sessions lists incomplete practices without granting media access. The incomplete-practice suite passed on the new phone worker. |

The [first GitHub attempt](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49939785986/attempts/1)
passed all seven jobs on `5f6a2bc4b9285bbb5b091dbe895b837e1074b8f7`.

- All four Core groups passed. The local serial run passed 667 tests in 72 suites.
- [Watch](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49939785986/job/153931284134) passed 159 app tests and
  nine UI executions. The hosted worker used the pinned 27.2 simulator pair.
- [iPhone](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49939785986/job/153931284195) passed 180 of 181 app tests
  and all 33 UI executions. It skipped only the file protection check that
  requires a real phone. The native video playback test passed in 2.054
  seconds. The Files cancellation and second preview passed in 112.901 seconds.
- The [aggregate result](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49939785986/job/153984446854) succeeded.
  The local and published heads agreed. All 608 files and all 192 inputs
  were verified. There were 411 files under docs on the source branch.

The local Mac still had a closed lid and locked console. Its independent
silent audio check showed no clock progress, and local native playback had
timed out. Keep the full local result of 179 passes, one failure and one
hardware-only skip alongside the hosted success. The owner was asked to
open the Mac and reconnect the iPhone. On recheck there was no USB iPhone,
the network connection was inactive and the physical Watch was unavailable.
No Build 8 installation was attempted. Both development signatures and all
four Release builds passed on this source. A fresh review was requested
after CI completed. No merge or public distribution was requested.

### Independent review of 5f6a2bc · BLOCKED

The reviewer confirmed the frozen source and its 192 checksums. Two
software risks remained despite a full GitHub pass.

1. A Start can reach the [phone coordinator](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/5f6a2bc4b9285bbb5b091dbe895b837e1074b8f7/PadelStrokeLab/PhoneVideoMotionCoordinator.swift#L320-L356)
   just before preparation expires and finish saving after expiry. Check
   the original lease again at the point where capture would start.
2. A crash while writing a [segment receipt](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/5f6a2bc4b9285bbb5b091dbe895b837e1074b8f7/Packages/PadelCore/Sources/PadelCore/VideoMotionStore.swift#L536-L541)
   can leave a truncated record that prevents reading earlier segments.
   Write and sync the temporary record before a no-overwrite rename.
   Preserve strict validation for existing corrupt records.

The reviewer reported no further finding on incomplete-practice deletion
or post-start offline continuation. Both corrections require tests at the
identified boundaries, a new input inventory and renewed verification.
The outstanding local playback and paired-device checks remain separate.

## 17 December · Recording safeguards at fef937d

[Implementation and tests](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/fef937d2acc3932b458eef47324af9923a088e65/docs/testing/261217_Court_Deadline_and_Receipts_v1.0.md) · [Input inventory](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/fef937d2acc3932b458eef47324af9923a088e65/docs/testing/261217_Court_Deadline_Inputs_v1.0.sha256) · [GitHub run](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49971706559/attempts/1)

The director accepted the two findings from the prior review. The phone
now checks preparation and acquisition time again after saving Start. The
shared store publishes each synced receipt with a no-overwrite rename.
No permissions or product scope changed.

| Check | Verified result |
| --- | --- |
| Local reproduction | A delayed Start produced five failed expectations. The original receipt code failed all three interruption cases. |
| Targeted regressions | Four phone tests and 42 shared tests passed after correction, including interruptions before and after receipt publication. |
| Combined local verification | 667 Core, 159 Watch app tests, eight Watch UI cases and 30 iPhone UI cases passed. The phone app suite passed 181, failed native playback and skipped hardware protection. |
| Local builds | Four Release builds passed. Both development signatures and provisioning checks passed for Padel Master 1.0 (8). All 11 combined build and test commands matched the 192 current inputs. |
| [GitHub Watch](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49971706559/job/154036947740) | 159 app tests and nine UI executions passed. Expired readiness across authorization and publication passed. The hosted Watch simulator used 27.2. |
| [GitHub iPhone](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49971706559/job/154036947771) | 182 of 183 app tests passed and all 33 UI executions passed. The physical file protection check was skipped. Both new deadline cases passed. Native playback passed in 2.196 seconds. The Files test passed in 105.230 seconds. |
| [Aggregate](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49971706559/job/154081522076) | All seven required jobs passed on attempt 1. |

The checked source is `fef937d2acc3932b458eef47324af9923a088e65`. The local branch and remote
matched. All 610 submitted files including 413 under docs matched their
GitHub objects. The archive is separate from those totals.

The Mac remained closed and locked at the last preflight, the iPhone was
absent from USB and the Watch was unavailable. The earlier independent
audio probe showed no local clock progress. The hosted result does not
explain the local failure. No Build 8 installation, physical recording,
merge or distribution occurred.

### Review of fef937d and action taken

**Independent Codex verdict — BLOCKED.** The reviewer checked the iPhone
deadline and segment receipt fixes and found no remaining issue in those
two paths. The Watch still had a separate timing problem. Storage could
take the entire 12-second startup period while a renewed 15-second
readiness lease remained live. The Watch could then send a stale Start.
The [affected code](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/fef937d2acc3932b458eef47324af9923a088e65/PadelStrokeLab%20Watch%20App/WatchVideoMotionCoordinator.swift#L299-L325)
had checked only the longer period after saving.

The new Watch regression failed on the original implementation with three
issues and exit 65. The intent was sent, no stale error was raised and
the session did not retire as required. The correction rechecks both
deadlines on a single clock reading before any send. The original test
and its failure are retained in the local evidence.

After the development app restarted, the team checked the worktrees,
test result and remote heads before resuming. The Mac lid was open and
a silent host audio probe advanced from 512 to 27,120 samples. Both
paired devices appeared in Xcode. This allowed the same native iPhone
playback check to run again. Discovery alone does not verify an install.
The owner requested a complete Git record. Public entries summarize
decisions and outcomes while personal exchanges, recordings, credentials,
device identifiers and raw diagnostics remain private.

## 17 December · Watch deadline and playback at 68c6ffc

[Source](https://github.com/michaelschlunegger-creator/PadelStrokeLab/commit/68c6ffce52f0f2ace6df2c15a65913bc3f96a7cc) · [Local results](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/68c6ffce52f0f2ace6df2c15a65913bc3f96a7cc/docs/testing/261217_Court_Watch_Deadline_v1.0.md) · [Input manifest](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/68c6ffce52f0f2ace6df2c15a65913bc3f96a7cc/docs/testing/261217_Court_Watch_Deadline_Inputs_v1.0.sha256) · [Hosted checks](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50041314038)

The team reproduced the Watch failure before implementation. It then
rechecked both deadlines after persistence and refused to transmit a
late Start. A fresh local test run showed the automatic shutdown had
occurred, but the test requested a new scope while cleanup was still
finishing. The test now joins the existing close and requires the precise
stale error for the old scope. It does not repeat the replacement request.

The iPhone interface test initially failed before the Files picker opened.
The test immediately read the partial-copy switch as off. The synthetic
screen recording ended before the tap. It did not prove the cause. The
test now requires one enabled native switch and observes both its value
and the accessible row after a single tap. Both must change. No additional
tap, automatic retry, product change or picker exception was introduced.

| Local check | Verified result |
| --- | --- |
| iPhone app | Native playback passed in 1.742 seconds, with the original assertion. Two sets passed. The app suite passed 182 and skipped one physical protection test. |
| Revised Watch suites | 160 app tests and nine UI executions passed. Stale Start was rejected, no motion launched and one fresh setup was accepted. |
| Revised phone interface | 33 executions passed including Files cancellation and another preview in 126.970 seconds. |
| Build and signatures | All four Release destinations passed. Both signed development apps verified as Padel Master 1.0 (8). The embedded Watch executable matched the separately signed executable. |
| Source integrity | The two revised test files were the only changes to the first local inventory after build verification. All 192 final inputs matched. The unchanged shared package last passed 667 tests locally on the earlier inventory. |
| GitHub | `feature/watch-video-motion` and GitHub matched at `68c6ffce52f0f2ace6df2c15a65913bc3f96a7cc`. Checked all 612 file objects and modes including 415 under docs. Draft PR 5 still targets `feature/guided-padel-setup` at `2e6e4df`. |

The public GitHub discussion count remained ten comments across the
original five threads and the archive PR. No new inline comments were
found. The prior PR descriptions are retained separately. Hosted results
and independent review apply only to their named commits. The physical
rehearsal remains a separate requirement.

### Hosted checks on 68c6ffc

[Attempt 1](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50041314038/attempts/1) failed.
The admission and remaining Core groups passed. GitHub cancelled
[retirement](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50041314038/job/154263909882)
and [deletion](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50041314038/job/154263910306)
with zero steps executed because no hosted runner acquired either job.
The platform matrix was skipped and the aggregate correctly failed.
Only the unsuccessful jobs and their dependents were requested again
on the same commit. No failed test was retried.

A private Xcode inventory check found Padel Master 1.0 (7) on the iPhone
and Watch. The new signed products are 1.0 (8). Paired discovery fluctuated
during the tests. Recheck access immediately before deployment.

[Attempt 2](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50041314038/attempts/2) cleared the four
shared groups. The [Watch job](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50041314038/job/154279847487)
passed 160 app tests and nine UI executions. The new deadline regression
passed in 3.721 seconds. The [iPhone job](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50041314038/job/154279845857)
passed all 33 UI executions including the Files test in 102.094 seconds.
Xcode exited 65 because the separate app runner never established a
connection. The aggregate failed.

The downloaded evidence archive matched GitHub's SHA-256
`2cf9c3f6115f2790e84792dfbcc74b16aa239c13a3cd3f28b1a7241766b3eec5`.
The result bundle reported 30 passing UI cases and a test-runner error.
The session log recorded a 120-second XCTest control-session timeout
and no app test start. There was no failed app assertion to retest.
The team requested a fresh hosted worker for the failed iPhone job and
its dependent aggregate on the same revision. The two phone suites
share one job. Both must run in full. The prior failures remain visible.

[Attempt 3](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50041314038/attempts/3) reached the two-hour job
limit during iPhone UI execution. The [phone job](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50041314038/job/154355226078)
completed the app suite with 182 passes and the single hardware skip.
Playback passed in 4.192 seconds. Twenty-one UI executions passed,
including the Files cancellation case. The next test had just started
when the worker reached its limit. No failed assertion was observed.

The log has a 1,975-second interval between the consent test announcement
and the first parameter case. All three cases then passed. The same
test took 0.094 seconds locally. The cause of the gap is unknown. The team
requested the incomplete iPhone job again, retaining the same two-hour
limit, both full suites and every assertion. Partial results from separate
attempts cannot establish a complete phone pass.

[Attempt 4](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50041314038/attempts/4) did not start a phone
test. The [worker](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50041314038/job/154446218485) reported a
booted iOS 27 simulator, then Xcode could no longer resolve the specified
destination. The final simulator inventory timed out and the job was
cancelled at its limit. The direct job log endpoint returned 404.
The retained artifact `foundation-PHONE-50041314038-4` supplied the
boot log, test invocation, destination error and diagnostic timeout.
No app or test assertion failed. A replacement worker was requested
for that job and its dependent aggregate on the same commit.

[Attempt 5](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50041314038/attempts/5) completed successfully on
`68c6ffce52f0f2ace6df2c15a65913bc3f96a7cc`. The [aggregate](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50041314038/job/154611467954)
reported all seven jobs successful. No test was removed or deadline relaxed.

| Area | Final result |
| --- | --- |
| Shared package | 667 tests passed across four groups. [Admission](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50041314038/job/154263910326) 65, [deletion](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50041314038/job/154273988585) 18, [retirement](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50041314038/job/154273989148) 1 and [remaining](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50041314038/job/154263910335) 583. |
| [Watch](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50041314038/job/154279847487) | The successful watchOS 27.2 results from attempt 2 were retained. All 160 app tests and nine UI executions passed. |
| [iPhone](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50041314038/job/154539493134) | One full iOS 27.0 job passed 182 app tests and all 33 UI executions, with one physical-only skip. Native playback took 2.547 seconds, two-set capture 157.038 seconds and the Files cancellation check 112.928 seconds. The earlier consent case completed in 0.145 seconds. |

Local code and GitHub still matched. The four submission failures above
are part of the record. Hosted success is evidence of software behavior
on simulators. Paired hardware and actual audio, motion and timing still
require observation.

### Independent review of 68c6ffc

**BLOCKED for installation and merge.** The independent reviewer
confirmed the delayed Watch write was addressed, then found two other
places where the original Start could expire. Authorization could take
12 seconds before the coordinator started counting. The phone's reply
could also arrive just before expiry and be saved just after it. The
Watch could then begin motion from an out-of-date request.

The project director accepted both findings for regression tests on
the same 12-second user action. The correction must preserve existing
offline continuation after real acquisition. No change to the owner's
recordings, consent, limits, court protocol or distribution scope.
The setup remains a local development experiment.

## 18 December · Watch admission at 9c224fe

[Source](https://github.com/michaelschlunegger-creator/PadelStrokeLab/commit/9c224fefd9cefca76dbaaa682462829f2e90c3f6) · [Local results](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/9c224fefd9cefca76dbaaa682462829f2e90c3f6/docs/testing/261218_Court_Watch_Start_v1.0.md) · [Source inventory](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/9c224fefd9cefca76dbaaa682462829f2e90c3f6/docs/testing/261218_Court_Watch_Start_Inputs_v1.0.sha256) · [GitHub run](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50153525992)

The Watch tests reproduced both review findings. The delayed authorization
and phone proof cases failed with five issues. After those corrections
the same two tests passed, while a separate held-permission test failed
three assertions. The recorder now checks the exact scope and the local
acquisition cutoff immediately before starting motion. A grant immediately
before expiry started once. A grant at expiry did not start motion.

The final local Watch run passed 162 app tests and nine UI executions.
Both Release destinations for each app passed and the signed phone and
Watch products matched the provisioned devices. All seven local invocations
matched the new inventory. The phone and Core source and tests did not
change. The complete results on `68c6ffc` belong to the prior revision.

GitHub and the development checkout matched at `9c224fefd9cefca76dbaaa682462829f2e90c3f6`.
All 614 files including 417 under docs were verified against remote Git
object IDs and modes. Two earlier public descriptions were captured in
[PR 5](../261218/261218_PR_5_v1.0.txt) and [PR 6](../261218/261218_PR_6_v1.0.txt).
The code and archive remain separate drafts.

### Hosted checks on 9c224fe

[Attempt 1](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50153525992/attempts/1) passed the retirement
and admission groups. GitHub reported that no hosted workers acquired
[remaining](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50153525992/job/154657221041) or
[deletion](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50153525992/job/154657221192). Both recorded zero
steps. The platform jobs were skipped and the aggregate failed.
The team requested only the unfinished jobs and dependents on the same
source.

[Attempt 2](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50153525992/attempts/2) again failed to acquire
[remaining](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50153525992/job/154669455956) and
[deletion](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50153525992/job/154669456271) runners. Both jobs had
zero steps. Replacement workers completed both on
[attempt 3](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50153525992/attempts/3).

**Attempt 3 failed two interface checks.** The [Watch job](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50153525992/job/154686976290)
passed 162 app tests including all new timing regressions. Eight of nine
UI executions passed. The cancellation test could not reveal the fit
button. Geometry evidence showed that its top edge remained under the
navigation bar through 13 observations. A separate [iPhone job](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50153525992/job/154686976335)
passed 182 app tests with one device-only skip. Thirty-two of 33 UI
executions passed. The accessibility service reported no main window
while the test waited for Home, before any deletion interaction.
Both jobs reported exit 65 and the aggregate failed. The team kept both
failures and the original checks. No app change is inferred from the
failed test gestures alone.

The private archives matched both published SHA-256 digests. The iPhone
recording ended on a blank startup screen, and the automation log reported
a missing accessibility server. A diagnostic process sample timed out.
No app crash report was found. The underlying cause was unconfirmed.
The [code discussion](../261218/261218_PR_5_v1.1.txt) and
[archive discussion](../261218/261218_PR_6_v1.1.txt) preserve the prior
submission. The test failure record above supersedes their pending status.

## 18 December · Interface checks at 97f4d4a

[Code](https://github.com/michaelschlunegger-creator/PadelStrokeLab/commit/97f4d4a8b1f0f729fb46cb08a1ba1d100672a555) · [Report](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/97f4d4a8b1f0f729fb46cb08a1ba1d100672a555/docs/testing/261218_Court_Watch_UI_v1.0.md) · [192 inputs](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/97f4d4a8b1f0f729fb46cb08a1ba1d100672a555/docs/testing/261218_Court_Watch_UI_Inputs_v1.0.sha256) · [Hosted run](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50182326352)

The Watch test now detects a stationary row after a measured drag, uses
a native swipe and rechecks the geometry before any tap. All visibility
and interaction checks remain, with the original 14-step navigation
budget. No product code or iPhone test changed. All 162 Watch app tests
and nine UI executions passed locally. The targeted iPhone case passed
with the original checks in 65.605 seconds. This local result does not
prove a cause for the hosted launch problem.

GitHub and the checkout matched at `97f4d4a8b1f0f729fb46cb08a1ba1d100672a555`, including
all 616 file objects and modes and 419 under docs.

### Hosted checks on 97f4d4a

[Attempt 1](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50182326352/attempts/1) passed all four shared
groups. GitHub cancelled the [Watch](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50182326352/job/154766451320)
and [phone](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50182326352/job/154766451345) jobs without assigning
a worker. Both had zero steps. The aggregate correctly failed.
Only unfinished jobs and the aggregate were requested again.

[Attempt 2](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50182326352/attempts/2) passed all seven jobs at
`97f4d4a8b1f0f729fb46cb08a1ba1d100672a555`. Both interface failures from the previous
submission were exercised in full.

| Job | Verified result |
| --- | --- |
| Shared | 667 tests passed in four groups, 65 admission, 18 deletion, 1 retirement and 583 remaining. |
| [Watch](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50182326352/job/154775150791) | 162 app tests and nine UI executions passed. The cancellation test passed in 41.031 seconds. |
| [iPhone](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50182326352/job/154775150342) | 182 app tests passed. Physical file protection was skipped. All 33 UI executions passed. Startup and deletion passed in 98.872 seconds. Native playback passed in 2.273 seconds. |
| [Aggregate](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50182326352/job/154830896045) | The full required matrix succeeded. |

Before deployment, the project director reconfirmed the product source
and Xcode project were unchanged from `9c224fe`. Both signed products
and the embedded companion were checked again. Xcode reported both
physical devices paired on OS 27.2.1, with Padel Master 1.0 (7) installed.
Neither app was running. Device discovery does not establish usable
camera, microphone, Health or motion permissions.

### Independent review of 97f4d4a

**BLOCKED for installation and merge.** The reviewer confirmed the
deadline fixes, the exact 192 inputs and the successful hosted run.
A separate fallback issue remained. A video request installed its
recording identity before the recorder refreshed storage and Watch
settings. Rejection while still ready could leave the old identity
attached to the recorder. A subsequent valid motion-only set could
then fail its identity check in the same Watch process.

The team accepted this finding for a focused test. Require the new
motion-only set to start with a fresh identifier without restarting
the app. Preserve all scope and deadline checks for admitted video.
No loss of existing recordings was observed.

## 18 December · Motion-only recovery at 64f28a5

[Source](https://github.com/michaelschlunegger-creator/PadelStrokeLab/commit/64f28a5226e68201842a1733024d7ab032658ac5) · [Local report](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/64f28a5226e68201842a1733024d7ab032658ac5/docs/testing/261218_Court_Mode_Switch_v1.0.md) · [192 inputs](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/64f28a5226e68201842a1733024d7ab032658ac5/docs/testing/261218_Court_Mode_Switch_Inputs_v1.0.sha256) · [Hosted checks](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50207445718)

The team reproduced the independent review finding on the same Watch
recorder without a relaunch. The ordinary set received a fresh ID but
did not start motion. Xcode exited 65. The corrected recorder installs
the session identity only after the current preparation succeeds.
The new regression passed in 2.705 seconds. All 163 Watch app tests,
nine interface executions and four Release builds passed. The signed
development products verified as Padel Master 1.0 (8).

GitHub matched the local revision `64f28a5226e68201842a1733024d7ab032658ac5` including
all 618 files and modes, 421 under docs. The public [code record](../261218/261218_PR_5_v1.2.txt)
and [archive record](../261218/261218_PR_6_v1.2.txt) retain the preceding
review decision. No user recording, private conversation, signing data
or raw diagnostic archive was uploaded.

### Hosted checks on 64f28a5

[Run 50207445718](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50207445718/attempts/1) passed all seven
required jobs on the first attempt. The development checkout, remote
branch, PR head and run identified `64f28a5226e68201842a1733024d7ab032658ac5`.
The base remained `feature/guided-padel-setup` at `2e6e4df`.

| Job | Verified result |
| --- | --- |
| Shared | 667 tests passed. [Admission](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50207445718/job/154843340339) 65, [deletion](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50207445718/job/154843340258) 18, [retirement](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50207445718/job/154843340064) 1 and [remaining](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50207445718/job/154843340547) 583. |
| [Watch](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50207445718/job/154848665396) | 163 app tests and nine UI executions passed. The new fallback case passed in 5.562 seconds. The cancellation check passed in 36.900 seconds. |
| [iPhone](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50207445718/job/154848665327) | 182 app tests and all 33 UI executions passed. Two complete simulated sets passed in 112.845 seconds and playback passed in 1.621 seconds. The sole skip was physical file protection. |
| [Aggregate](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50207445718/job/154886916785) | All four Core groups and both platforms succeeded. |

Before any deployment the owner had authorized routine Git handling and
private installation after software clearance. Both app signatures and
provisioning checks were repeated on matching sources. The iPhone 15 Pro
and Apple Watch Ultra 2 each reported OS 27.2.1, developer mode enabled
and Padel Master 1.0 (7). Neither app process was running. Passcodes
were required on both devices. The app cannot attest to actual wrist fit,
permission prompts or device Focus state from the Mac.

### Paired installation of Build 8

**18 December 2026 · Private indoor trial only · Court collection on hold**

The independent Codex reviewer found no remaining software blocker to
installing [64f28a5](https://github.com/michaelschlunegger-creator/PadelStrokeLab/commit/64f28a5226e68201842a1733024d7ab032658ac5) for the
owner's indoor checks. The reviewer verified all 192 inputs, both PR refs
and [seven passing checks](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50207445718).
The review confirmed that motion-only preparation starts with a fresh
identity after a rejected video request. The prior deadlines, owner
checks and receipt protections remain in place.

**Merge verdict — BLOCKED solely on required physical evidence.**
The owner authorized private installation. No merge, TestFlight upload,
App Store release, automatic scoring or court clearance follows from it.

| Physical device | Before | Installation and read-back | Launch |
| --- | --- | --- | --- |
| iPhone 15 Pro · iOS 27.2.1 | Padel Master 1.0 (7) | Xcode installation receipt matched the phone target. A separate inventory query confirmed Padel Master 1.0 (8). | Pending unlock |
| Apple Watch Ultra 2 · watchOS 27.2.1 | Padel Master 1.0 (7) | Xcode installation receipt matched the companion target. A separate inventory query confirmed Padel Master 1.0 (8). | Pending unlock |

An interruption occurred after iPhone installation. The next read
confirmed Build 8 on iPhone and Build 7 on Watch, so only Watch needed
installation. The standalone Watch executable matched the embedded
companion. Both devices reported passcodes required after the update.
No app process was running then. The project director requested an
unlock to verify launch. Raw receipts and identifiers stay private.

**Next physical step** — unlock the paired devices, verify both launches
and follow the [indoor rehearsal](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/64f28a5226e68201842a1733024d7ab032658ac5/docs/261215_Court_Test_Readiness_v1.0.md).
Keep video and health data local. Use a shadow forehand and backhand
before any court trial. Verify real permission prompts, the spoken cue,
timestamp alignment, motion continuity, interruption and offline
recovery, temporary file protection, export read-back and paired deletion.
The planned ten forehands and ten backhands remain on hold until those
checks succeed.

### Build 8 indoor test instructions

18 December 2026. The owner requested the exact English controls for both
devices in the order a player will encounter them. The [printable guide](../261218/261218_Build_8_Indoor_Test_Guide_v1.0.pdf)
and [text version](../261218/261218_Build_8_Indoor_Test_Guide_v1.0.md) cover setup, wrist changes,
camera positioning, two shadow strokes, Watch Start and Stop, transfer,
replay, manual labels, local copies and a result sheet. Phone and Watch
labels were checked against the views at `64f28a5`, including the separate
video label editor and the two different export paths. Apple permission
prompts, dynamic times and physical results can vary.

The guide uses a right-handed player wearing the Watch on the left as an
example and includes the alternative placements. Both dry swings use
**Unsure** because there is no ball contact. The steps describe expected
behavior. They add no physical pass, release authorization or code change.
Retain the original recordings privately for the remaining checks.
