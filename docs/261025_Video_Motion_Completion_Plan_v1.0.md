# Padel Master — video and motion completion plan v1.0

25 October 2026, Asia/Dubai. Status: completion plan; implementation,
installation and court gates remain open.
This is a completion plan for the already approved local recording/review
increment, not an implementation, installation or readiness claim. No product
source changes are authorized merely by writing this document.

## 1. Finish line

The owner can set up on iPhone, put the Watch on the racket arm, position the
phone, start/stop from Watch, and review the original video/audio alongside
measured wrist signals on iPhone. Forehand/backhand and clean/mishit/unsure
labels are editable human reference labels. A verified export is available;
interruption, delayed transfer and deletion behave truthfully.

Software delivery completion means both apps are installed from the identified
candidate, the relevant paired-device bench checks pass, and the first
10-forehand/10-backhand court recording has a clear runbook. It does not mean
automatic stroke recognition or validated contact-quality scoring.
First-experiment closure follows the owner's court recording and verified
review/export; that owner action remains explicitly pending until observed.

Keep the approved owner-only scope, phone-primary setup, Watch controls,
black/turquoise/white theme, local storage, optional owner heart-rate policy,
normal motion-only workflow and 120-active-second Watch set limit. Phone video
has its existing finite 132-second limit. Combined mode has no Pause/Resume;
Stop and start another set. Multiple sets in one practice remain in scope.

No new GPS/statistics expansion, guests, TestFlight distribution, cloud upload,
transcription, professional-player imports, automatic AI assessment, redesign,
full-match capture, paid services or merge/release is part of finishing this
increment. Existing future roadmap requests remain recorded separately.

## 2. Verified starting point

Repository: `PadelStrokeLab`.
Branch: `feature/watch-video-motion`; local/upstream/live remote HEAD
`d240f02cf73b15031c8512252329ba1e21216c96`, ahead/behind 0/0.
[Draft PR #5](https://github.com/michaelschlunegger-creator/PadelStrokeLab/pull/5)
is open into `feature/guided-padel-setup`; the approved stacked baseline remains
`2e6e4df46040c48dd2aaae0e19c3bdfbbad7dde8`. Main remains the initial commit;
do not merge/rebase the stack as part of this plan.

There are substantial staged, unstaged and untracked local changes. The
uncommitted candidate is newer than GitHub HEAD. PR #5 currently reports no
attached checks and the feature branch has no workflow runs. The current
workflow's pull-request base filter excludes `feature/guided-padel-setup`, and
its preflight still checks the older owner-first source manifest. Both must be
updated narrowly for this candidate; absence of checks is not a pass. Xcode
27.0 (27A266a) and the iOS/watchOS 27 SDKs were reverified. Use explicit
`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` for Apple tools.

| Area | What exists | What remains |
|---|---|---|
| Capture/storage/timing | Core sidecars, mixed-mode admission, bounded media writer, native camera/audio adapter, timing/control protocol and transport are implemented with scoped evidence | Final integrated verification and physical behavior |
| Watch control | Combined coordinator and minimal Watch controls; prior full Watch app-host selection passed 137 tests / 11 suites | Revalidate affected behavior after shared-code changes; paired-device proof |
| Phone control | Corrected coordinator builds; its first full run executed 18 declarations and failed two shutdown/rearm checks | Diagnose the actual wait and correct the cause; no deadline relaxation merely to pass |
| Deletion/export | Provisional G1 selection passed 101 tests / 13 suites; canonical-path ingress fix passed 37 tests / 6 suites | Capacity contract, use of the fence in production orchestration, writer/player shutdown, and complete combined export/delete workflow |
| Phone camera workflow | Preview component and coordinator construction exist | No reachable, complete mixed-video setup/camera flow in app navigation |
| Review | Core annotation/timing structures exist | `VideoMotionReviewModel.swift` and `VideoMotionReviewView.swift` do not exist; synchronized player/charts/editor are not implemented |
| Delivery | Existing draft PR and historical logger installations | New candidate publication/CI/review, signed installation and physical validation |

Passing counts are scoped historical results, not a passing integrated suite
for the latest working tree. The new diagnostic build passed; its targeted
two declarations / five cases reproduced the same two failures in 23.444
seconds, exit 65. Simulated native capture had stopped at the roughly 2.2-second
guards. In one case the writer was complete by the 2.77-second diagnostic read;
the other still had one pending finalizer. Stop returned after 4.37 / 5.81
seconds, after the existing failure cleanup released the old replies.
This locates local finalization work but does not establish whether an old
reply delays completion. No new video build is installed or court-ready.

Current frozen phone source SHA256:
`23411f131b2675e267f324ea2afcc1b29c66d7633d1906d33b19542943464d2b`.
Diagnostic test SHA256:
`cf8cd5cecaf0139410afea2b4572b3aeaa53b4adc4941a05d2a9ce076aa6e15f`.
Deletion ingress source SHA256:
`bbd0252efe5dee23fe6f6822e37caf119acd802b6355789b8bf45d6f3eb3e83d`.

Authority: [product authority](PRODUCT_AUTHORITY.md), immutable
PSL-SPEC-001 v1.1 §§7–8 and latest owner video amendments; execution boundaries:
[approved architecture](architecture/261025_Watch_Controlled_Video_Motion_Plan_v1.0.md),
[Gate Card](../GATE_CARD.md), and
[actual test evidence](testing/261025_Video_Motion_Implementation_Evidence_v1.0.md).
This plan supersedes stale next-action summaries, not the underlying contracts.

## 3. Ordered work and exit checks

### 1 — Resolve the two phone failures

The targeted diagnostic run is complete and remains failed evidence. Next,
separate local writer/store finalization from held old-peer-response dependency
using a focused state-gated check; keep the old response held through the
observed local completion. Preserve existing timeouts, assertions and failure
evidence until any contract correction is independently justified.
Identify whether finalization waits on a peer callback, native media work,
local storage publication or another concrete operation. Both current failures
report a missed two-second completion guard; the complete cause remains open.

Apply only a reproduced correction in the phone coordinator or demonstrated
faulty fixture, with the relevant test contract reviewed first. Separate
immediate native recording cutoff from durable finalization. Do not label
unfinished media Saved or permit rearm over a live writer. A test-contract
change requires measured justification and explicit independent challenge;
raising a timeout to conceal the failure is not a fix.

Exit: both failing paths pass while the old responses remain held, late
callbacks cannot mutate a replacement set, local Stop remains immediate, and
affected phone regressions pass. Record exact source identities.

### 2 — Complete data lifecycle safety

Finish the existing G1/G2 work, rather than opening a separate storage project:

- Resolve the bounded deletion-capacity proposal against actual app-created
  inventories. Preserve v1 canonical bytes/limits; any necessary new command,
  acknowledgment or local-Intent representation needs its own strict version,
  maximum-width tests and reviewed compatibility contract before code.
  Prove actual multi-set command/ACK/Intent limits first and choose the smallest
  sufficient correction; the larger proposal is not the default work item.
- The app must not create a state it promises to delete but cannot remove.
  Demonstrate supported limits at admission/publication, or handle the legal
  inventory fully. Preserve historical/unknown data with an explicit blocked
  result; never truncate IDs, receipts, files or provenance to fit a codec.
- Integrate the now-tested exact command-ID ingress fence into the actual
  serialized owner/deletion path on both devices. Use canonical RecordingPaths
  bases and the same connectivity owner as capture/import/publication.
- Fence admission first; await matching native writers/finalizers, then create
  the checked command and retain the fence through durable Intent, tombstones,
  cleanup and paired acknowledgment. Keep offline deletion visibly pending.
- Complete owner-authorized combined export, independent read-back, active/
  partial handling, prepared-export invalidation and cleanup of video, raw
  motion, labels, mappings, caches and private staging. Do not upload data.
- Define reader/player lease and close ownership for step 4. Its actual player
  release/race proof is completed in step 5; this avoids a circular dependency.

Exit: failure/recovery, late-arrival and actual capacity boundaries pass on
production paths; live writer and prepared-export races are covered; originals
and historical formats remain intact. The larger-capacity proposal is not
automatically released just because it exists. A one-recording-per-practice
shortcut was considered but is not selected: it changes the multi-set workflow
and still requires durable mode/reservation/crash and metadata-limit work.

### 3 — Connect the complete phone/Watch camera workflow

Finish F3 using the existing theme and long-lived coordinator/capture instance.
Provide phone-first mode selection, existing racket-hand/current-wrist guidance,
camera framing/preview, microphone/storage facts and Ready for Watch. Watch
performs only its fresh brief wrist/fit confirmation and local Start/Stop.

Drive status from actual acquisition/finalization facts: waiting for camera,
waiting for durable motion, local recording with unknown peer, saving, partial,
motion pending and ready to review. Countdown requires both acquisitions and
usable timing evidence. Camera denial retains a useful normal motion-only path.
Navigation, scene changes, Stop and Close must go through the coordinator;
leaving a view must not permanently retire a reusable capture object by accident.

Exit: the entire first-to-subsequent-set flow is reachable and tested; missing
Watch/camera/audio and link loss show truthful states; no stale auto-restart;
normal-mode pause/resume is unchanged. Do not enable real collection until the
data-lifecycle and integrated review/resource checks are cleared.

### 4 — Implement useful phone replay and labels

Finish H in bounded model then presentation packages. Build an authorized
retained-session reader/player and link it from the existing session detail.
Include original audio, play/pause/seek/frame stepping, shared video/chart
playhead where mapping is defensible, wrist acceleration and rotation with
units, coverage/gaps and selected-window measured summaries.

Expose alignment uncertainty and versioned manual offset correction. With
missing/invalid timing evidence, use clearly separate playback/charts and
unmatched labels; do not fabricate synchronization. Retain exact raw values
while using bounded display decimation. Player/reader release must be awaitable
by deletion and owner withdrawal.

Let the owner select an attempt and edit forehand/backhand/unclassified plus
clean/mishit/unsure, with provenance and revision history. New attempts begin
unclassified/unsure. Counts mean manually labelled attempts; original audio,
raw motion and old annotation revisions stay unchanged. Automatic speech
recognition or AI quality scoring is not a dependency.

Exit: actual generated playable media plus real store/reader paths demonstrate
mapping, gaps, edits, relaunch and resource release; annotations survive export
and independent archive read-back without invented labels or lost history.
Implementing a new combined archive importer is outside this increment.

### 5 — Verify one integrated candidate

Exercise the full setup → Watch Start → acquired/Go → Stop → save → motion
transfer → phone replay → two labelled attempts → export → delete path.
Include another set in the same practice. Simulator/demo input is clearly
synthetic and isolated from owner data. Close the actual player/deletion and
withdrawal races deferred from step 2.

Verify denied permissions, disconnected peer, stale callbacks, interruption,
foreground/lock handling, relaunch recovery, missing/corrupt tracks, timing
uncertainty, incomplete motion and offline deletion. Check ordinary motion-only
and historical recordings. Use the shared black/turquoise/white theme on all
new pages, large targets, VoiceOver, large text, orientation, Reduce Motion and
Reduce Transparency. Show both simulator devices for the walkthrough.

Exit: required Core, phone/Watch app-host/UI suites and both Release builds
pass for the frozen candidate, with exact inputs and failure/skip accounting.
No automatic retries; rerun a passing check only for a relevant code change,
failure or unresolved concern. Build success alone does not clear this step.

### 6 — Publish and independently review the frozen candidate

Reconcile existing publication authority, branch, scope and staged/untracked
files. Commit/push the complete intended code/tests/evidence/docs to the
existing feature PR under the user's applicable authorization; obtain any
genuinely missing Git approval only after the result is concrete and reviewable.
No main edits, merge, release, raw recordings or sensitive logs.

As a bounded CI preparation change, include this stacked PR's base in the
workflow trigger and replace the old candidate-manifest check with the complete
frozen video/motion source/test/config inventory. Preserve existing full check
coverage and deadlines. Validate the workflow and manifest locally before push;
do not hide new files or point checks at an older passing source state.

Run required clean CI at exact pushed HEAD. A separate Codex reviewer receives
Review only. Do not modify files., exact base/HEAD, allowed paths, acceptance
checks, failures and risk focus. Fix blocking findings and rerun affected
checks/review. Keep source findings distinct from missing physical evidence:
the overall merge verdict may remain BLOCKED solely on G7 while a source-clean
candidate proceeds to authorized bench installation. Do not require a
physical-dependent SAFE TO MERGE verdict before installation.

Verify generic signed products and provisioning/capability identities before
the installation exit; sensitive signing details stay private.

Exit for installation: complete software behavior, passing required automation/
CI, no unresolved blocking software finding, verified signed identities, and
documented physical checks still pending. Merge remains separately unauthorized.

### 7 — Install, bench-check, then start court testing

Recheck current device availability, signing and permissions immediately before
installation; request
one necessary device action at a time. Install iPhone and Watch separately,
verify the same version/build/source identity, and observe launch on both.

First perform a short non-stroke desk/indoor cycle: set up, position camera,
press Watch Start, speak a cue/make a visible tap, Stop, wait for finalization,
verify both raw streams and original video/audio on phone, inspect alignment
and label two attempts, export/read back, then delete and reconcile both sides.
Verify the relevant real-device interruption, local-continuation, recovery and
resource-closure cases from the approved architecture before a court GO.

Exit for court GO: paired-device evidence proves the required capture,
transfer/replay, recovery/export/deletion behavior on the installed candidate;
remaining measurement uncertainty is visible and not presented as a validated
classifier. Provide the concise first test: owner only, Watch on racket arm,
10 forehands and 10 backhands in suitable short sets, spoken clean/mishit/unsure
observations, then manual phone review. No per-stroke phone tapping during play.
After court GO, the owner performs the first 10 forehands and 10 backhands.
Account for all expected attempts as retained/matched, retained/unmatched or
missing, and report actual coverage/interruptions. Do not force a clean/mishit
mix or require favourable signals/classifier accuracy for experiment success.
Review the retained evidence and produce an independently verified export with
matching identities, actual sample/media coverage and annotation history.
Missing acquisition or unrecoverable data is a recorded defect requiring the
relevant fix/check, rather than an invented complete experiment.

Close out the Gate Card, testing evidence, HANDOVER and existing feature PR
under applicable publication authority with sanitized device model/OS/build,
source identity and pass/fail/unknown outcomes. Reference privately retained
evidence without publishing raw video, audio, health readings, device identifiers
or sensitive logs. Record owner-dependent court work as pending until observed.

## 4. Execution controls and reporting

- Use Astra Extra High for foundational implementation/test code and critical
  architecture; use non-Astra verification/documentation and a separate
  independent reviewer. Record actual model assignments, not agent-name guesses.
- Before each production package, record tests, allowed paths, non-goals,
  failure cases and exit checks. Retain the existing maximum eight production
  paths, 2,500 changed lines and two Risk Level 3 domains; split before exceeding
  them. This plan is not a blanket permission to edit every listed area at once.
- One active critical-path correction at a time. Independent off-tree test/UI
  preparation may proceed only without live-source conflicts. Verification
  owns builds and freezes; authors do not duplicate the same checks.
- Use one current status table and next action. Do not repeatedly prepend
  contradictory current checkpoints. Preserve old failures as evidence/history.
- Report implemented behavior, exact check result, blocker and next action.
  Avoid almost ready, invented percentages, credit totals or unsupported dates.
- No automatic scope expansion or new generic approval stops between already
  authorized technical packages. Major product/privacy changes return to the
  owner; simulator review still precedes physical installation.

The immediate action is to isolate writer/store completion from the held reply
in the two reproduced phone failures. A defensible fixed
completion time or credit estimate is unavailable while its cause and the
remaining data-lifecycle work are unresolved. Update the work forecast after
steps 1–2; do not describe steps 3–4 as mere final verification.

## 5. Independent review and planning-session evidence

The [separate technical review](reviews/261025_Video_Motion_Completion_Plan_Review_v1.0.md)
records the exact reviewed plan hash, configured Astra Extra High reviewer and
planning verdict. It is not a committed-code G6 review or merge clearance.
Root's diagnostic build passed and the targeted two declarations / five cases
reproduced two guard failures, 23.444 seconds, exit 65. Logs/result bundles:
`/tmp/padel-video-motion-f1b-diagnostic-build-1.*` and
`/tmp/padel-video-motion-f1b-diagnostic-1.*`. All 78 diagnostic source/test/config
inputs remained unchanged; manifest SHA256
`6587791a017b0c8757f31d990636b9922fe89931c109000df7dbab6311b53113`.
This planning session changes documentation only; the existing diagnostic test
patch was authored earlier. No new production changes or installation occur.
