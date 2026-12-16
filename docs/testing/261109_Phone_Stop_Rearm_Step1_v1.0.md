# Step 1 — phone stop/rearm verification

**Current result: Step 1 locally complete.** The final full phone coordinator
selection passed 18 declarations / 27 executions, zero failures/skips, in
248.695 seconds, exit 0. Independent source challenge cleared the exact corrected
diff; all 78 frozen inputs matched after execution. Next is completion-plan
Step 2, data-lifecycle integration. No CI, G6, installation or court readiness
is established by this bounded result.

9 November 2026. Branch `feature/watch-video-motion`, HEAD/upstream/live remote
`d240f02cf73b15031c8512252329ba1e21216c96`; draft PR #5 is open against
`feature/guided-padel-setup`, without attached checks. Existing local candidate
changes are preserved. This document records local working-source evidence,
not committed-HEAD CI, installation, merge or court readiness.

## Scope and assignments

The owner authorized completion-plan Step 1. Production allowance is only
`PadelStrokeLab/PhoneVideoMotionCoordinator.swift`; test allowance is only
`PadelStrokeLabTests/PhoneVideoMotionCoordinatorTests.swift`. No changes to
Core, native writer/capture, Watch, UI, permissions or transport semantics.
Author: explicitly configured `gpt-6-astra`, `xhigh`. Independent contract and
source challenger: `gpt-6.1-sol`, `high`, review only. Root owns test execution
and documentation. No Git publication or device installation in this step.

Xcode 27.0 (27A266a), iOS/watchOS 27 SDKs were reverified. Every Apple command
uses `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. Phone tests use
scheme `PadelStrokeLab`, simulator `2CE85F58-306B-49ED-8AC2-CA9D78A45F2A`,
parallel testing disabled and code signing disabled. Derived data, logs and
result bundles are private under `/tmp/padel-step1-261109/`.

## Preserved failed evidence and diagnosis

All 78 prior diagnostic inputs initially matched. Historical October temporary
logs are no longer present; their recorded outcomes remain in the implementation
evidence. They were not rerun or relabelled as passing.

1. `diagnostic-1`: build failed, exit 65, no tests executed. New diagnostic
   interpolation accessed throwing `stored.digest` without `try`.
2. `diagnostic-2`: that logging defect corrected; two declarations/five cases
   executed in 48.051 seconds, exit 65, two original two-second guard failures.
   Both sessions eventually completed while reply bytes stayed held: rearm
   8.636 seconds; old probe 11.820 seconds. These runs do not prove a live
   outstanding request because the real transport deadline remained five seconds.
3. `diagnostic-3`: internal coordinator reply-timeout injection defaults to the
   unchanged five seconds. Only these fixtures use 60 seconds, within the
   existing transport bound. The tests additionally observe the original
   refresh task's completion. Two declarations/five cases ran in 34.193 seconds,
   exit 65, retaining both original two-second failures. All 78 frozen inputs
   matched after execution.

Diagnostic 3 established:

| Path | Stop completed | Original refresh at completion | Retained result |
|---|---:|---|---|
| Held phoneStarted / rearm | 5.936 s | Unfinished, age 6.202 s < 60 s; exact reply still held | Media complete, one verified segment, zero pending finalizers, no error; session closed |
| Held old probe | 8.266 s | Unfinished, age 8.278 s < 60 s; exact reply still held | Media complete, one verified segment, zero pending finalizers, no error; session closed |

Original refresh tasks returned only after explicit reply release, at 6.814 and
8.950 seconds respectively. Immediate native-cutoff assertions passed. This
disproves old-reply dependence in these observed paths. The failed two-second
check conflated immediate capture cutoff with complete local media finalization
and durable publication. These measurements do not isolate all elapsed time to
the native media verifier, establish a product latency guarantee, or prove
physical behavior.

Diagnostic 3 coordinator SHA256:
`18fbcb0f984830a38002450b8dfd0a7c7271d7192b0053885deee71487c10000`.
Test SHA256: `9345c2bdf0f08d3710fdc011f0861dc2aaa7f08e21aa06bda042c555a9983ac3`.

## Independently challenged replacement test contract

The separate reviewer cleared this bounded contract based on the above measured
isolation; the director ratified it. This is test-contract clearance, not G6.

- Preserve the existing immediate native-cutoff guard and real writer/store path.
- Await actual completed Stop under a finite 30-second ContinuousClock test-hang
  watchdog. This is not a new user-facing save-time promise.
- Require complete nonempty verified media, no pending finalizer/failure,
  terminal finalized evidence and a durably closed session before normal rearm.
- Keep the exact old reply held and its original refresh task genuinely unfinished
  within the 60-second test deadline before and after replacement arm.
- Preserve existing stale callback, scope, digest, native-start, Go and replacement
  probe reservation assertions.
- Hold the existing native `beforeVerification` test seam: rearm must throw exact
  `busy`, with no writer/scope/session mutation. Release verification, then prove
  durable completion and successful rearm.
- Release verification/reply holds before bounded cleanup; do not delete a live
  writer's storage after a watchdog failure. Permission-withdrawal outcomes are
  not required to be complete/closed.

## Final verification

The corrected tests use the unchanged native cutoff checks, real writer/store,
explicit live old tasks through replacement, exact busy rejection during held
native verification, and bounded cleanup that preserves live storage on failure.
The only production change exposes the existing communication timeout as an
internal initializer parameter defaulting to the unchanged five seconds.

The first independent bounded source challenge returned **CLEARED**, but that
conclusion was withdrawn after execution exposed a missed test-observation
ownership conflict. This was a local Step 1 source review, not G6 or merge
clearance. A corrected diff requires fresh review and execution.

Production SHA256:
`18fbcb0f984830a38002450b8dfd0a7c7271d7192b0053885deee71487c10000`.
First full-run test SHA256:
`8134dbebf1d3510228a8d2184d35dd10bcf151ff51a31ce19790bc4e7f658d35`.
The [78-input source manifest](261109_Phone_Stop_Rearm_Step1_Source_v1.0.sha256)
has SHA256 `668db294f62fccbe7c5c47c42bc803f56a64ec8d956e42efbd0b18a8901c4d83`.

`coordinator-final-1.log` / `.xcresult`: **FAILED**, exit 65, 18 declarations in
319.837 seconds, three issues. All earlier checks including the full finite-run
test passed. Both new gated paths threw `busy`; the existing shutdown-Stop-reply
test missed its two-second pending-reply wait. An Xcode diagnostic-collection
`simctl` lookup warning also occurred; the Swift Testing failures are explicit.

Root and reviewer independently located the `busy` cause: `savedSession` opens
a second `VideoMotionStore` while the real writer holds its exclusive namespace
lease. The newly added finalizer-state checks reach this conflict before the
expected busy-arm assertion; existing replacement-state reads would conflict
too. The correction must use the active writer's existing serialized store
access, preserving strict validation and all comparisons. Closed-session checks
still independently reopen storage after writer closure. Lease enforcement and
production lifecycle remain unchanged. The earlier source clearance missed
this conflict and is not carried forward.

At this failed checkpoint, corrected active-store observations, shutdown
diagnostics and fresh results/review were still pending. The subsequent sections
record their resolution; this failed run remains failed evidence.

### Corrected live-store observations and shutdown contract

`targeted-2.log` / `.xcresult`: **PASSED**, exit 0, three declarations/six cases,
39.424 seconds. Test SHA256:
`9790f661076c5104cddd88b618e76f7d2363318e4d0ca0cd89ce7801caaccc3d`.
Production remained unchanged. All 78 frozen inputs matched after execution.
The reviewer independently confirmed active reads use the existing writer's
serialized store with a current authority snapshot; no lease bypass/fallback.

The four held-phoneStarted cases passed in 20.173 seconds; old-probe replacement
passed in 10.571 seconds. The shutdown case passed in 8.673 seconds: actual Stop
dispatch was observed at 1.602 seconds and the incoming peer Finalized completed
at 2.194 seconds. Both observations had native capture off, the same exact held
Stop request and an unfinished Stop task under the 60-second test request limit.
The prior full-run two-second failure remains failed evidence; this later pass
does not establish its precise cause or erase it as a retry.

The separate reviewer cleared a bounded semantic correction to the shutdown
test, ratified by the director: preserve immediate native cutoff, await the exact
scope/Stop request under a 30-second ContinuousClock test watchdog, prove the
Stop task is live and its exact reply held before/after incoming Finalized,
release that request explicitly, and require bounded closure plus independently
reopened persisted final evidence. The old two-second outbound-message discovery
bound was not a product SLA; it also includes preceding local publication.
Normal app request timeout remains five seconds. A new full-suite run on the
final frozen candidate is still required.

### Final corrected candidate

The independent reviewer re-inspected the corrected full bounded diff and
verified its hashes. Verdict: **CLEARED for Step 1 source/contract**, with no
remaining blocking finding in this patch. Active reads respect the writer's
exclusive ownership; closed reads independently reopen persisted state. All
three affected paths keep native cutoff, live-reply checks and bounded cleanup.
This supersedes the withdrawn earlier source clearance for this exact candidate
only. It is not G6, merge, installation or physical clearance.

Coordinator SHA256 remains
`18fbcb0f984830a38002450b8dfd0a7c7271d7192b0053885deee71487c10000`.
Final test SHA256:
`51b3b169d54c05d0f10af1a415dc9ee41390c317714d23ee37d5dfe35455250d`.
The [final 78-input manifest](261109_Phone_Stop_Rearm_Step1_Source_v1.1.sha256)
has SHA256 `a5cb8ee9d21a6f101495f807857820a341be5aefb7cc4ef2bc52881519e90914`.
`coordinator-final-2.log` / `.xcresult`: **PASSED**, exit 0, 18 declarations in
248.695 seconds. `xcresulttool get test-results summary` independently reports
18 tests, 27 device executions, zero failures, zero expected failures and zero
skips. All 78 source/test/config inputs matched after execution. The same full
selection and command below were used, substituting `coordinator-final-2` for
the result name. No automatic retry was used; every later run followed a
documented diagnostic or corrected source/test change.

The final full run includes the complete finite-recording capacity check
(138.106 seconds), four held-phoneStarted paths (19.394 seconds), old-probe
replacement (10.987 seconds), and peer Finalized during held Stop ACK
(8.945 seconds). The earlier 15 otherwise-passing declarations were rerun
alongside the three corrected declarations for one frozen complete selection.
`git diff --check` passed. Only the coordinator and its tests differ from the
starting 78-input code/config snapshot; other candidate work was preserved.

**Step 1 exit met locally.** No production lifecycle repair was required by
this diagnosis. The only production change is the explicit timeout injection
with unchanged default behavior. Publication/CI/committed review and all physical
claims remain deferred to their completion-plan gates. No commit, push, merge,
release or device installation occurred in this step.

Reproduction command (output redirected to the above private log):

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test \
  -project PadelStrokeLab.xcodeproj -scheme PadelStrokeLab \
  -destination 'platform=iOS Simulator,id=2CE85F58-306B-49ED-8AC2-CA9D78A45F2A' \
  -derivedDataPath /tmp/padel-step1-261109/DerivedData \
  -resultBundlePath /tmp/padel-step1-261109/coordinator-final-1.xcresult \
  -parallel-testing-enabled NO \
  -only-testing:PadelStrokeLabTests/PhoneVideoMotionCoordinatorTests \
  CODE_SIGNING_ALLOWED=NO
```
