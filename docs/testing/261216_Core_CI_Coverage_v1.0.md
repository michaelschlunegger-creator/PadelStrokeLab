# Shared test coverage on Xcode 27

**16 December 2026 · Padel Master 1.0 (8) · [Draft PR 5](https://github.com/michaelschlunegger-creator/PadelStrokeLab/pull/5)**

## Why the earlier check failed

The [first submitted revision](https://github.com/michaelschlunegger-creator/PadelStrokeLab/commit/ecadca347bb9701c4e5419ef66a874fb0b480ead) contains the Build 8 code and documentation. The [first run](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49759419117/attempts/1) failed after GitHub could not assign the requested hosted worker. Core ran zero steps. The one disclosed infrastructure retry at the same commit started on an Xcode 27 worker.

[Attempt 2](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49759419117/attempts/2)
verified the source and Xcode 27.0. Its shared test step reached the 15-minute limit. Compilation took 103.53 seconds. The available log shows 328 completed test declarations, with no recorded assertion failure before the stop. The final log line is truncated. It cannot identify which case was executing at cancellation. Neither attempt reached the phone or Watch jobs. Preserve both outcomes as failures.

Two [local serial runs](261215_Court_Review_v1.0.md#local-verification-after-audio-recovery) completed all 667 tests in 2,051.723 and 1,495.419 seconds. Both exceeded 900 seconds even before compilation. The existing single worker cannot be assumed to finish in time. Those runs retain the evidence for running all suites in one process.

## Scope and test contract

The project director approved a CI-only change after an independent design challenge. Keep the hosted Xcode 27.0 image, exact commit checkout, full input verification, both simulator jobs, 120-minute job budget and 15-minute Core step per worker. Keep every existing test, assertion, hardware restriction and timeout. No changes to the app, test assertions, permissions, project settings or product behavior. The only Swift change is the subprocess argument isolation described below.

Run four independent groups. On each worker, build once, discover the entire shared suite, match the same sorted full-name inventory, select complete suites and run them serially. Include compilation, discovery, execution and the coverage check in the 15-minute step. Give every worker distinct artifact names. All groups must succeed before the platform jobs can run. A failure must remain visible even if other groups pass.

| Group | Suites | Test declarations | Parameterized invocations |
| --- | --- | ---: | ---: |
| deletion | OwnerPracticeDeletionV2ExecutionTests | 18 | 32 |
| retirement | VideoMotionStoreUnattributedRetirementTests | 1 | 4 |
| admission | PracticeSetupChannelTests, PracticeHistoryAdmissionTests, VideoMotionStoreAdmissionTests | 65 | 172 |
| remaining | All other discovered suites | 583 | 699 |
| Total | 72 suites | 667 | 907 |

The last column counts the cases of parameterized tests only. It is not an additional count of independent tests. The retirement group includes a full capacity exercise that took 354.939 seconds by itself in the faster serial run.

Two methods share the same bare name. One source file defines both PracticeSetupChannelTests and OwnerPhoneLifecycleChannelTests. Use full module, suite and method identities. Confirm a disjoint union equal to discovery and fail on duplicate, missing, skipped, extra or incomplete executions. Compare event counts to the two local serial runs. A test inventory change requires deliberate review of the frozen expectations.

## Acceptance checks

- Parse workflow and shell steps. Verify four distinct group names, unique artifacts, dependency order and identical deadlines.
- Exercise the real Swift event stream. Reject a changed inventory, duplicates, omissions, unrecognized groups, failed or skipped tests and an incomplete parameterized run.
- Match the unchanged application and test inputs to the previous manifest. Keep the previous CI manifest as historical evidence.
- Run fresh GitHub checks on the new revision. A green result still requires independent source review and paired physical proof before court collection.

## Test report isolation

The original workflow failed the new four-group structure check. The first
local execution of the new remaining group passed all 583 declarations in
227.566 seconds. The coverage checker correctly rejected its damaged report.
The file began with the abrupt child helper's discovery and contained
1,185,788 NUL bytes. An isolated two-function run reproduced the defect with
3,782 NUL bytes. Both functions passed, confirming that green console output
alone was insufficient.

RecordingStoreTests launches a separate process for each abrupt exit.
The child removed the parent's filter but inherited its report destination
and truncated the parent event stream. A separate design review accepted
removing that paired output argument only from child invocations. Keep the
original executable, bundle arguments, recursion guard, 71–74 exit checks,
recovery assertions and deadlines. Require an intact parent stream with
both functions and all four case completions before accepting the group.

## Local results

Xcode 27.0 (27A266a), macOS, Swift 6.4.0 testing library. The parsed workflow
had four mandatory groups, distinct preflight and final artifacts, both
platform jobs dependent on all four groups, and 19 shell bodies that passed
Bash syntax checks. Clean discovery and the earlier discovery agreed byte
for byte. Both contain the same 667 full test names with sorted SHA-256
`34311f932d0d6832c20a0f74eaa12c30450107e4733144318454e6efe4f866e2`.

The focused regression after isolating child arguments produced 19 valid
event records, zero NUL bytes and four matched parameterized starts and ends.
The corrected remaining group ran on a separate fresh build. The retirement
group had started before the test-only change in the other group. Its own
suite was unchanged. The first local batch still exited 1 because it includes
the damaged pre-fix report. Require a complete run on the new GitHub commit.

| Group | Successful declarations | Parameterized cases verified | Test duration |
| --- | ---: | ---: | ---: |
| deletion | 18 | 32 | 248.353 s |
| retirement | 1 | 4 | 326.371 s |
| admission | 65 | 172 | 350.720 s |
| remaining after isolation | 583 | 699 | 232.091 s |

The [checker](../../tools/core_groups.py) rejected four invalid discovery
lists, an unknown group and 12 corrupted streams per group. Faults included
missing and duplicate records, an unexpected identity, skip and failure events,
unbalanced case starts and ends, an omitted or extra case pair, a failed run
and events after completion. Per-function case counts match the two earlier
serial runs. The Swift stream does not expose stable argument identifiers,
so these checks cannot distinguish changed argument values at the same count.
The pinned source files and complete suite selection also matter.

The [new inventory](261216_Court_CI_Inputs_v1.0.sha256) contains 192 files.
Relative to [the original inventory](261215_Court_Candidate_v1.0.sha256),
189 inputs are identical. Only the workflow and the RecordingStoreTests
launcher changed. The group checker is new. No app source, entitlements,
permissions, deployment settings or device build changed. The [court
protocol](../261215_Court_Test_Readiness_v1.0.md) still requires real devices.
