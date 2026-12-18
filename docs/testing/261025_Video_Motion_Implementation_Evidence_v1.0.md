# Local video/motion implementation evidence

25 October 2026. Branch `feature/watch-video-motion`. App source baseline
`2e6e4df46040c48dd2aaae0e19c3bdfbbad7dde8`; published planning checkpoint
`60c8af853154963b94bbe355c1b6aeab2cf8aefd` changes documentation only.
Xcode 27.0 (27A266a), iOS/watchOS27 SDKs verified; every Swift/Xcode invocation
uses `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

Foundational architecture/production/tests: requested Astra Extra High.
Ordinary verification/documentation: root. Independent architecture challenge:
separate non-author non-Astra High reviewer; see the linked architecture review.

## A0 — tests-first checkpoint

Before production changes, Astra added only
`Packages/PadelCore/Tests/PadelCoreTests/VideoMotionAdmissionTests.swift`, SHA-256
`1178d24236d234664ac3a3340230d1201cc5bbd67a35a5b3b76052b2d9019017`.
Root verified Git status showed that single new test file and no production diff.

Command:

```sh
env DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test \
  --package-path Packages/PadelCore --scratch-path /tmp/padel-video-motion-core \
  --filter VideoMotionAdmissionTests
```

Result: **expected RED, exit1 at compilation**, because the proposed
`RecordingCaptureMode` type and `captureMode` APIs do not exist in the baseline.
No test execution or passing assertion is claimed. Full local compiler output is
retained at `/tmp/padel-video-motion-a0-red.log`; its absence of those symbols is
the expected contract gap. This is not a simulator/device failure or an
unexpected regression. Implementation and GREEN verification follow separately.

## A0 — GREEN and compatibility regressions

Astra changed four allowed Core production files (50 additions, 12 deletions)
and retained the tests-first file unchanged. No phone/Watch UI, native capture,
Health, storage codec or transport implementation changed. Package total,
including the new tests: 262 added/deleted lines, within its six-file/2,500-line
budget. Root reviewed the diff and `git diff --check` passed.

Root ran the same toolchain/package/scratch-path command with filter:

```text
VideoMotionAdmissionTests|OwnerRecordingContextTests|OwnerPreparationMessagesTests|OwnerPreparationTransportTests|PracticeSetupChannelTests|PracticeSetupStoreTests
```

Result: **PASS, exit0, 117 tests in 7 suites, 94.628 seconds**. The new
`VideoMotionAdmissionTests` suite passed in 3.689 seconds, including exact legacy
canonical fingerprints and new mixed-mode admission. Local output:
`/tmp/padel-video-motion-a0-green.log`. The filter also selected existing lifecycle
channel coverage. Final complete Core verification will follow the integrated
feature with the CI's serialized `--no-parallel` setting.

A diagnostic termination command was issued just as the process finished; both
PIDs were already absent and no signal was delivered. The original test invocation
completed normally with exit0; no retry or repeated GREEN run occurred.

These are pure Core/local compatibility results, not camera/Watch behavior,
physical sync proof, full-suite CI or independent committed-HEAD clearance.

## A — local sidecar/annotation storage

Tests-first checkpoint contained only two new test files and no A production
paths. Root ran the same explicit toolchain/package/scratch-path with
`--no-parallel --filter 'VideoMotion(Store|Annotation)Tests'`.
Expected RED: compilation exit1 for missing `VideoMotionBinding` and
`VideoMotionStoreStage`; output `/tmp/padel-video-motion-a-red.log`.
Original test SHA-256 values:

- Store: `fba93acdb82cc938512969ebf9cec7500347af7fdb224c2557b35febc57526e4`.
- Annotations: `d6c701c6d26a3c0ca32e356dbfc2d72d3c6a6d0922bfd365c5ff0dbaaeff35b6`.

Astra implemented three allowed production files. One genuine fixture error was
corrected: independent bindings used the same fixed reserved recording ID, making
unrelated sessions collide. The helper now supplies distinct UUIDs; an explicit
duplicate-recording-ID rejection assertion was added. This strengthens the
reservation rule. The initial source passed **25 tests/3suites**, exit0,
0.304seconds, including A0, in `/tmp/padel-video-motion-a-green.log`.

Before source freeze, self-review identified a link/unlink publication crash
window that could leave a strict-reader-rejected hard link. Root authorized only
the same-file atomic exclusive-rename correction and one competing-revision
regression. No existing raw/filesystem helper was changed. Final source budget:
879lines across three production and two test files, one risk domain.

Root reran because those source/test inputs changed, using
`--no-parallel --filter 'VideoMotion(Store|Annotation|Admission)Tests'`.
Final result: **PASS, exit0, 26 tests in3suites, 0.326seconds**; output
`/tmp/padel-video-motion-a-final-green.log`. Root reviewed the session/store source,
including the existing sorted/no-follow file helpers. The retained first pass is
not substituted for this changed-source result. Source manifest:
`261025_Video_Motion_A_Source_v1.0.sha256`.

## B — timing and pure control protocol

Before production, only new `VideoMotionTimingTests.swift` and
`VideoMotionProtocolTests.swift` were present. Expected RED command used
`--no-parallel --filter 'VideoMotion(Timing|Protocol)Tests'`; exit1 for missing
`VideoMotionClockExchange`/`VideoMotionClockMapping`, retained in
`/tmp/padel-video-motion-b-red.log`. Original test SHA-256:

- Timing: `a807fcee390d1d730972c32d675fad5377b058d808dcdab68d13841cb5c8c688`.
- Protocol: `be046d1c427106b6ebf35b3fcc2162dc290cc8df258e33ed20144e3883b9b301`.

Astra added two production files, 732lines including unchanged tests; no A model
or canonical bytes changed. Root ran the same toolchain/package/scratch-path with
`--no-parallel --filter 'VideoMotion.*Tests'`: **PASS, exit0, 37 tests in5suites,
0.349seconds**, `/tmp/padel-video-motion-b-green.log`. Root reviewed the timing
and reducer source. Source manifest: `261025_Video_Motion_B_Source_v1.0.sha256`.

The protocol is pure; native adapters still must validate current authority,
persist receipts/facts and prove appended media/completed motion writes. Its
capturing phase alone is not combined readiness. Clock observations are bounded
to32; integration must reserve startup/stop observations and use a sufficiently
spaced periodic probe cadence rather than the2-second status heartbeat cadence.
Mapping requires3observations spanning at least5seconds and refuses extrapolation.
Run epochs differ from raw/native clock domains and require explicit conversion.
Manual alignment revisions remain H scope; no linked replay is implemented yet.

## C — tests-first native camera checkpoint

Only new `PadelStrokeLabTests/PhoneVideoCaptureTests.swift` was added for C;
SHA-256 `dad255509647624c0f634ce0aac2717b2091d84d44a88965f506ac72b205d115`.
It contains10tests. Root used Xcode27 `build-for-testing`, project
`PadelStrokeLab.xcodeproj`, scheme `PadelStrokeLab`, generic iOS Simulator,
DerivedData `/tmp/padel-video-motion-native`, only
`PadelStrokeLabTests/PhoneVideoCaptureTests`, signing disabled.

Result: **expected RED, exit65 at compilation** for missing
`PhoneVideoIdleTimer`, `PhoneVideoCaptureHardware`, `PhoneVideoFormat` and
`PhoneVideoSample`; output `/tmp/padel-video-motion-c-red.log`.
This is not test execution, native acquisition evidence or a simulator failure.
No C production changes existed at that checkpoint. B's shared library compiled
for the native build; full platform verification remains required later.

## E — sole-delegate control and clock routing

Tests-first SHA-256: `277f1a6e1129304d01bc5af08c2ab4650c6e9b2323f54c09bdaf015013e1203f`.
Root expected RED used `--no-parallel --filter VideoMotionTransportTests`:
compile exit1, missing transport Scope/Adapter/Request; local
`/tmp/padel-video-motion-e-red.log`. Astra then changed only new
`VideoMotionTransport.swift` and the existing `RecordingConnectivity.swift`,
753total changed lines including262unchanged test lines.

With C/E source frozen, root used
`--no-parallel --filter 'VideoMotion.*Tests|RecordingConnectivityTests|OwnerPreparationTransportTests'`:
**PASS, exit0, 72 tests in8suites, 5.014seconds**,
`/tmp/padel-video-motion-e-green.log`. Root inspected the distinct wire frames,
scoped identities and limits. Manifest: `261025_Video_Motion_E_Source_v1.0.sha256`.
This is Core routing/clock-boundary proof, not real Watch transport/camera proof.

## C — first implementation build retained as failed evidence

Root booted the existing iPhone15Pro simulator on iOS27 (both boot/status exit0),
then ran `xcodebuild test`, scheme `PadelStrokeLab`, only
`PadelStrokeLabTests/PhoneVideoCaptureTests`, signing disabled, parallel testing
disabled. DerivedData `/tmp/padel-video-motion-native`; results
`/tmp/padel-video-motion-c-green-1.xcresult`, log with the same stem.

Result: **FAIL, exit65 during compilation**; no camera tests executed.
Swift Observation requires a single mutable declaration per tracked property.
Three multi-binding declarations produced `_sceneActive/_closed`,
`_operation/_generation` and `_previousIdleTimer/_deadline` macro errors.
Initial source is frozen in `261025_Video_Motion_C_Compile1_Source_v1.0.sha256`.
Astra corrected only those three declarations into six individual lines, without
test/behavior changes. A new native result bundle/run is required after current
Core source edits quiesce; the failed run is not overwritten or relabelled.

## A1 — retained access correction tests-first

The independent foundation source review found normal authority advancement would
block completed-session edits; see the separate source review/correction contract.
Astra added only `VideoMotionRetainedAccessTests.swift`, five tests, SHA-256
`9bb1b61a63615bc946dbbe9a81ecb4f0c5c3531ae14dc770b13dd872ed4a786d`.
Root command `--no-parallel --filter VideoMotionRetainedAccessTests` produced
expected compile **RED, exit1** for missing `readRetained`/`publishRetained` APIs,
`/tmp/padel-video-motion-a1-red.log`. A1 production has not yet been changed at
that checkpoint. It preserves exact-live admission and adds separate retained
permissions; full withdrawal/deletion remains blocking.

## A1 — retained access verified

Root ran Xcode27 Swift Core tests with `--no-parallel` and filter
`VideoMotion.*Tests|RecordingConnectivityTests|OwnerPreparationTransportTests`:
**PASS, exit0,77tests in9suites,5.141seconds**, local
`/tmp/padel-video-motion-a1-green.log`. This includes five tests covering normal
End/HR changes, withdrawal/reconsent, foreign/stale authority, CAS/deletion and
real pending restrictions. Live admission stays exact-original; retained edits
use a fresh channel snapshot. Two production paths and one test add172lines.
Source manifest: `261025_Video_Motion_A1_Source_v1.0.sha256`.

## C — second implementation build retained as failed evidence

After the Observation correction, native camera check2 failed **exit65 at
compilation**, `/tmp/padel-video-motion-c-green-2.log` and matching `.xcresult`.
No tests executed. Swift27 rejected MainActor properties accessed from the
nonisolated deinitializer. Astra applied the compiler-recommended `isolated
deinit` modifier; cleanup and tests are unchanged. Native check3 uses a new
result path and remains pending at this checkpoint. Neither failure is hidden.

## C — foreground acquisition lifecycle verified locally

After the isolated-deinitializer correction, root ran Xcode27 `xcodebuild test`,
scheme `PadelStrokeLab`, iPhone15Pro/iOS27 simulator, camera tests only, signing
and parallel testing disabled. **PASS, exit0,10tests in1suite,0.026seconds**;
`/tmp/padel-video-motion-c-green-3.log` and matching `.xcresult`.
Native acquisition stays disabled for simulator/test/fixture launches; tests
exercise production lifecycle with hardware isolation and actual CoreMedia
buffers/clocks. This is not physical camera/microphone, writer or video evidence.
Production scope is602-line acquisition model,75-line preview and four usage
description lines; with263test lines the package is944lines. Manifest:
`261025_Video_Motion_C_Source_v1.0.sha256`. No navigation exposes capture yet.

## D / F0 — tests-first compilation evidence

D: new319-line `PhoneVideoWriterTests.swift`,8tests, SHA-256
`0b822b5cb9c85b27dea7b9aa4173eb9c30d3e299c52612a42e8d893131eb6743`.
Root Xcode27 `build-for-testing`, generic iOS Simulator, writer tests only,
signing disabled: **expected RED,exit65**, missing
`VideoMotionMediaConfiguration`/`PhoneVideoWriter`/`PhoneVideoWriterFaults`;
`/tmp/padel-video-motion-d-red.log`. Actual pixel/PCM fixtures will exercise the
real encoder/decoder without camera/microphone hardware after implementation.

F0: new126-line `VideoMotionEvidenceTests.swift`,6tests, SHA-256
`df8590c0dd28f6c0e927199bc1f78d67d887cd25444e3f1ac22e5a5d6c944de7`.
Root Xcode27 Swift Core test command, `--no-parallel --filter
VideoMotionEvidenceTests`: **expected RED,exit1**, missing evidence types and
Session evidence APIs; `/tmp/padel-video-motion-f0-red.log`.
No D/F0 production changes existed for those respective RED runs. Director
releases disjoint bounded D/F0 production afterwards; native verification waits
for both source freezes. These are compilation contracts, not test execution.

## D / F0 — independent test-contract challenge

Independent review required decoded frame/sample coverage against known fixture
inputs, initial per-track append failure/missing-track cases, a positive Go path,
invalid native bridge provenance and a frozen pre-evidence byte fixture.
D tests were expanded to382lines/10tests without weakening prior assertions;
SHA-256 `cf5f8bdf51718cede9899e7a423700550bfe862ab989e62f39e7ae4ceeca771b`.
The original RED/SHA remains retained. No D production file existed then.

A further native build-for-testing attempt failed **exit65** before reaching D
tests because concurrently written, unfinished F0 `VideoMotionEvidence.swift`
had a missing return in its clock-range getter. Log:
`/tmp/padel-video-motion-d-red-2.log`. This is an unrelated failed compile, not
D RED proof or a failed native test. Root will wait for both authors' explicit
source freezes before further shared native verification. The expanded D test
contract was defined before D implementation; the original missing-API RED is
unchanged. No absence-only retry is required.

## F0 — expanded contract and historical fixture

F0 expanded to241lines/10tests, SHA-256
`837c96b74de137695ecdea10e0aab909129c7e1949e0b3dea135fb6f999959b1`,
before the related semantic correction. New cases include successful Go,
nonzero source/runtime offsets, missing prerequisites, terminal protection and
a byte fixture generated from committed `ce9fde847bf158e0df3af219edf442c0780b0d77`.
The isolated old-source `HistoricalFixture` executable used Xcode27 Swift, its
own `/tmp` archive/scratch, and exited0. Log:
`/tmp/padel-video-motion-f0-historical-ce9fde8-build.log`. Old Session source SHA
`152819b7909f67e9569b99b407bd37cdd28ee8c1e99193ebcbc824be40bebd08`;
2216fixture bytes SHA `967a0c24892713490b39c551e3c1a40dbd88f8d4a4259bff8c508ab1ff752775`.
The fixed bytes/provenance are embedded in the test; no owner recording is used.

Root expanded F0 run2 exited1 at test compilation: throwing expressions combined
inside SwiftTesting expectations require precomputed values/simple assertions.
No semantic tests ran. Log `/tmp/padel-video-motion-f0-red-2.log` is retained.
The unrelated initial getter compiler defect had been corrected without changing
behavior. D Core media compiled in run2; root requested a test-only syntax fix
before exercising the new positive/nonzero-offset paths.

## F0 — semantic RED verified

After test-only SwiftTesting syntax corrections,243-line test SHA-256 is
`1a16fe94f7c22e68d294da832233b69829d1b8bdab3a89155c8f4953d5776351`.
Root run3 compiled and executed: **10tests,9passed/1expected semantic failure,
exit1,1.179seconds**, `/tmp/padel-video-motion-f0-red-3.log`.
The failing positive test is
`supportedGoConvertsMeasuredNonzeroSourceOffsetsBeforeMappingCoverage`:
the first Evidence implementation checked native source timestamps directly
against runtime mapping coverage instead of applying the retained source-clock
bridge. The positive zero-offset/missing-fact tests, terminal/identity tests and
frozen historical byte fixture passed. Director releases only the targeted
bridge-consumption correction; assertions remain unchanged.

## F0 — retained timing/control history verified

Astra corrected only the evidence coverage gate: intersect same-domain source
bridges and convert native times into outward-rounded runtime intervals; both
interval endpoints require supported cross-device coverage. No midpoint or
zero-offset substitution. Root repeated the VideoMotion/connectivity/preparation
regression command: **PASS,exit0,87tests in10suites,6.310seconds**,
`/tmp/padel-video-motion-f0-green.log`. Tests were unchanged after semantic RED.
Two production paths plus243test lines total approximately531changed lines.
Manifest: `261025_Video_Motion_F0_Source_v1.0.sha256`.

Integration finding: the older B live reducer needs the same bridge-aware gate.
Director ratifies separate B1 before orchestration/exposure, with optional
backwards-compatible native-fact bridge fields, mandatory supported bridge
evidence for live Go, and shared interval validation. F0 alone is not live
combined-start proof. D Core storage is released after this frozen-source pass.

## D — first native implementation compile and source review

First frozen D source: Writer384lines, Media200lines, Store182addedlines,
Capture22added/2removedlines and382tests:1172changedlines, four production paths.
Hashes reviewed independently:

- Writer `2443bac38a1a88f6705c1b8b48fa463ae957b7506b31134c79a6db6981bee3ba`.
- Capture `470db3fc084fda216eb02e4f0dd55030688978f409c86da92945e67d152bf20f`.
- Media `e07f74815a60e23ca9625214afb452458f2a3c95de2234c76952d34d1a1875ea`.
- Store `dd03735e4a93323b97e65c99b94f4347540a02db2104af8a04e6ed0bf088855d`.

Root Xcode27 native camera/writer check1: **FAIL,exit65 during compilation**, no
tests executed. App writer called internal Core binding validators. Correct via
narrow checked Store APIs within D's allowlist. Log/result:
`/tmp/padel-video-motion-d-green-1.log` and matching `.xcresult`.

Independent review-only challenge also found cross-track callback ordering must
not imply global PTS order, and native verification must remain bound to the
unchanged bytes later hashed/sealed. Director requires reversed delivery /
staggered rollover and publication-time replacement regressions before semantic
corrections. Author additionally identified explicit source-gap and earlier
segment recovery cases. No native media pass is claimed at this checkpoint.

## B1 — bridge-aware live gate tests-first

New169-line/7-test `VideoMotionBridgeProtocolTests.swift` SHA
`6dd5bfb338aa6c754bd41a8378b61342164e1394294e074b0fd0b36f7c6b420c`.
Existing Protocol success fixtures now supply explicit measured synthetic bridges;
Transport adds bridge wire round-trip. Existing assertions are preserved.
Old control-byte fixtures came from the isolated committed `ce9fde8` source,
build exit0, log `/tmp/padel-video-motion-b1-historical-ce9fde8-build.log`:
phone2688bytes SHA `aef417ad6e112bce47c382d83a5450043ac3c0eb8282d0ab46271825e38ffd04`,
Watch2749bytes SHA `305650d8355d69b56b12fc40748a13f0ac6507b3fe798ee3985656372aef8cf6`.
Root selected B1/Protocol/Transport Core test command: **expected RED,exit1**,
missing native-fact `clockBridge` API, `/tmp/padel-video-motion-b1-red.log`.
B1 production is released afterwards; no source/run overlap is used as proof.

## B1 — bridge-aware live evidence verified locally

Astra changed only Protocol/Evidence: native facts retain optional explicit
bridges; live readiness requires both, preserves source timestamps and reuses
the retained evidence interval gate. It reconciles matching embedded/standalone
bridges and checks entire mapped intervals. Offset subtraction and uncertainty
operations now round outward before intersection, covering the independent F0
review's cancellation regression. Nil legacy native-fact bytes remain exact.

Root VideoMotion/connectivity/preparation regression command:
**PASS,exit0,95tests in11suites,6.756seconds**,
`/tmp/padel-video-motion-b1-green.log`. Frozen tests remained unchanged after RED.
Two production paths/283total changedlines including new169-line test; source
manifest `261025_Video_Motion_B1_Source_v1.0.sha256`.
This clears local pure bridge/readiness tests, not physical alignment, native
recording/control or final G6. D's identified blockers remain pending.

## D — strengthened semantic contract frozen

Writer tests now497lines/16tests, SHA
`6a75d9bc082d3304f3b7a11fdc0f1f604e57119ee080e520efa2a6b0ea354e82`.
New cases cover both initial delivery orders, staggered rollover, publication
replacement, source gaps, earlier-segment salvage and buffered nonacceptance.
Director ratified an explicit `.buffered` result: it is not successful append.
Helpers may reconcile later actual append counts from snapshots; known150/66
frame, source/player cadence and decoded PCM coverage checks remain strict.
Original test hashes and all earlier results remain retained.

Compile-only corrections use checked public Store APIs instead of internal
binding validators and match the available-bytes closure signature. The enum /
snapshot API scaffolding compiles the new contract; related semantic fixes have
not been applied at freeze. Pre-correction source manifest:
`261025_Video_Motion_D_PreCorrection_Source_v1.0.sha256`.
Root native semantic check is running with fresh
`/tmp/padel-video-motion-d-red-3.log` / `.xcresult`; no pass claimed.

## D — native semantic RED executed

Root check3 compiled and executed **26tests in2suites,67.441seconds,
exit65,50issues**. Camera10tests passed;8of16writer tests failed. Frozen source
is the pre-correction manifest; the497-line contract remained unchanged.
Failures reproduced reversed initial delivery, staggered rollover, replacement
after native verification, small source gaps, earlier intact-segment recovery,
buffered nonacceptance and original known frame/audio coverage. The original
rollover's independent150/66sample and decoded-coverage assertions also failed;
they remain required. Log/result:
`/tmp/padel-video-motion-d-red-3.log` and matching `.xcresult`.
Director releases targeted semantic corrections afterwards; no assertions may
be relaxed to conceal data loss. This is genuine native generated-media evidence
of defects, not physical camera/Watch evidence or a successful media writer.

## D — correction run2 and focused native diagnosis

Astra's bounded corrections kept the497-line assertions unchanged and used
1363total changedlines across four production paths/tests. Root native check2
executed **26tests,25passed/1failed,exit65,64.752seconds**:
`/tmp/padel-video-motion-d-green-2.log` and `.xcresult`; exact manifest
`261025_Video_Motion_D_Green2_Source_v1.0.sha256`. Independent known150/66decoded
video/audio coverage, staggered cuts, byte replacement, gaps, earlier recovery
and buffering cases pass. Only reversed initial delivery failed (two issues).

Author added diagnostic-only messages, preserving assertions; test501lines SHA
`df9c96d477fbb8e2e0cc736bf08c0218c87f44ae4e20acfa47c154fbe5299427`.
Root focused check1 executed1test,exit65,0.808seconds:
`/tmp/padel-video-motion-d-focus-1.log` / `.xcresult`. Leading video: actual
append counts12/12, native reader returned13video entries and19200audio frames.
The writer correctly refused completion under its then-current count rule.
Director requests explicit empty-edit versus real-frame classification and true
first/last media PTS validation; known real-frame coverage cannot be relaxed.

## D — native edit proof and F1 first integrated compile

Focused checks2/3/4 each executed1test and failed two assertions; they remain
failed evidence at `/tmp/padel-video-motion-d-focus-{2,3,4}.log` and matching
results. Specific diagnostics showed a native marker with zero samples and no
EmptyMedia attachment, followed by decoder-generated leading time and legal
invalid decoded-image durations. Installed AVAssetReaderOutput documentation
explicitly permits zero-sample marker buffers. Offline inspection of the retained
generated movie (no personal media) proved one empty target0...2/30seconds and
actual video target2/30...14/30seconds containing exactly12frames; PCM contains
19200frames. Log `/tmp/padel-leading-edit-inspection.log`.

The corrected verifier uses native nonempty segment target ranges, separate
track readers, actual coded-packet timing/counts and decoded-image correspondence;
it does not fabricate durations from FPS. Track ranges and actual media anchors
remain separate. Test SHA before the next run:
`34b892545bed094be595337f46ad748d73946cd58e4181e65f8da53fe5b736df`.

F1's original364-line test SHA was preserved; a signature-only fixture correction
for D's zero-argument availableBytes closure gives
`b8120fdc20856f2cb3063c2c1521b7d17fac48d8a9dfc8d1e686d3c079b51547`.
Three promoted production paths total477changedlines plus364tests,841total.
Root first combined F1/reversed-writer/camera run failed **exit65 at compile**:
Observation multi-binding declarations, obsolete Store argument labels and a
required explicit CoreMedia import. No tests executed. Logs/results
`/tmp/padel-video-motion-f1-green-1.*`; source manifest
`261025_Video_Motion_D_F1_Compile1_Source_v1.0.sha256`. Targeted F1 corrections
are released within its allowlist; D remains frozen until shared sources settle.

## D — complete native local writer regression passes

Root final D check3 executed **26tests in2suites PASS,exit0,68.448seconds**,
`/tmp/padel-video-motion-d-green-3.log` and matching `.xcresult`.
All16writer and10camera lifecycle tests pass. This includes independently decoded
known real frame/audio coverage, native source/player timing, both initial track
orders, bounded startup/rollover, backpressure/gaps, append/finalize faults,
unchanged-byte verification, partial recovery, symlink/tombstone and local bounds.
Final D source manifest: `261025_Video_Motion_D_Source_v1.0.sha256`.
Related F1 sources existed in the app-host build and are separately tracked;
this is a bounded D source result, not exact-committed-whole-feature G4/G6 proof.
Later integrated verification must cover the final combined source state.

The final focused writer case passed1.223seconds in the combined F1 check2.
That combined check executed20tests/3suites in151.917seconds,exit65: D's focused
case and camera10passed; F1 had two failed tests/three issues. One fixture fed an
already submitted audio sample twice; the actual D monotonic guard correctly
rejected it. The other found an asynchronously scheduled deadline stop returning
before local capture stopped. F1 author corrected the fixture duplication and
awaits local stop before returning, keeping peer/finalization asynchronous.
The capacity case passed but took133.962seconds; its timing is being measured
before optimizing. No full F1 pass is claimed.

## Current implementation limits

### F1a frame-first preview contract

The first invocation used the Watch runner with an iOS destination and failed
destination eligibility before execution: `/tmp/padel-video-motion-f1a-red.log`,
exit70. Phone-scheme RED2 executed4declarations/8cases,3issues,2.810seconds,
exit65, `/tmp/padel-video-motion-f1a-red-2.*`: existing preview made arm busy,
prevented held revalidation and prevented navigation reuse. No assertions changed.
Astra changed only PhoneVideoMotionCoordinator.swift+8lines, SHA256
`fe3c9212d6549824f208a1958eb76852a18d545507d91565dacd58a6ba5786e5`.
Idle-only preview stop/reprepare preserves Close retirement and rechecks fresh
permission/availability/owner/generation across awaits. Separate Phone native
build-for-testing passed `/tmp/padel-video-motion-f1a-green-build.*`.
Phone-specific isolated runner selected those same8cases: **PASS**, exit0,
5.807seconds, `/tmp/padel-video-motion-f1a-green-1.*`. Runner identities/hashes:
`/tmp/padel-video-motion-f1a-runner.json`. Test SHA256
`3ed85bd1e923cdd8c2dde7534f098c282aadb04d02d5301a69c05413ea182bb4`.
These binaries were built before provisional G1 Core promotion; this is scoped
F1a logic proof, not current integrated feature or physical camera proof.

### F2 full-duplex tests-first RED

Check4 failed one canStart helper precondition, preserving eight passed methods;
check5 corrected that test order but failed actual UI Start with `.busy` while
Start awaited its ACK. Neither is a full F2 pass. Coordinator remains frozen
`0dd1ba195d435a2bea09ae82482503305f972a661a2d4999666b377c35f04fca` before fix.
The independent-review contract separates serialized durable transitions from
unlocked network waits, with fresh receipt retention and bounded ordered ACKs.
Strengthened473line test SHA256
`fe7d0e50190856068970d389e8c400e190f8ff021cd52cefc50813041a4da585`.
Root build-for-testing passed `/tmp/padel-video-motion-f2-duplex-red-build.*`.
Selected original UI Start plus4newdeclarations/7cases executed and failed4issues,
30.770seconds,exit65, `/tmp/padel-video-motion-f2-duplex-red.*`.
Held Start/motionReady/Stop reply cases reproduce the ordering defect; old-scope
retirement cases passed. Astra correction is released in the coordinator only.

### G1 provisional semantic verification

Exact frozen off-tree3production/2test inputs promoted after expected missing-API
RED, preserving the four explicit-inner-try fixture corrections. Source totals
approximately555production +539test changedlines. Focused Core invocation:
`VideoMotion.*Tests|OwnerPracticeDeletionTests|RecordingInspectionEvidenceTests`,
external scratch `/tmp/padel-video-motion-core`. GREEN1 executed101tests/13suites,
3issues in7.964seconds,exit1, `/tmp/padel-video-motion-g1-green-1.log`.
Foreign-owner rejection tests accidentally used two helpers with identical fixed
owner/epoch/decision values. Existing production checks already compare owners;
the ratified test correction uses a distinct fixed ownerID with the same epochs
and asserts that distinction, preserving all rejection assertions. Production
remains unchanged. The deletion20-ID capacity boundary remains OPEN; provisional
results cannot clear G1/G2, native collection, court testing or merge.

### F2 Watch coordination — first native checks

Frozen production:five Watch paths,519changed production lines plus332test lines,
851total. Tests-first missing-API RED is `/tmp/padel-video-motion-f2-red.log`
and matching `.xcresult`, Xcode27 build-for-testing exit65.
First native check compiled but all lifecycle fixtures rejected missing isolated
test-host UUID:9tests/1suite,10issues,0.017seconds,exit65,
`/tmp/padel-video-motion-f2-green-1.log` and matching `.xcresult`. No acquisition
behavior pass is inferred. Root corrected runner setup using the unchanged
existing CI contract, explicit `--owner-watch-fixture=<UUID>`; no source/test
assertion changed. Separate build-for-testing passed, log/result
`/tmp/padel-video-motion-f2-isolated-build.*`. Generated isolated runner and source
SHA/UUID report: `/tmp/padel-video-motion-f2-runner.json`.

Check2 used `test-without-building` with that runner and the same selected
OS27 Watch simulator `91757361-AEA2-41D8-9C4F-6DE5FF6365DA`, parallel testing off.
It executed9tests/1suite and failed10issues at setup with `conflictingRevision`,
0.539seconds,exit65. Log/result `/tmp/padel-video-motion-f2-green-2.*`.
The author is diagnosing reused owner-preparation fixture revision before any
production correction; canonical conflict defenses cannot be weakened.

### F1 correction verification, 25 October 2026

Root check3:9tests/1suite PASS, exit0,162.053seconds, no skips reported.
Selected Xcode27 `xcodebuild test`, scheme `PadelStrokeLab`, iOS Simulator
`2CE85F58-306B-49ED-8AC2-CA9D78A45F2A`, derived data
`/tmp/padel-video-motion-native`, parallel testing disabled,
`-only-testing:PadelStrokeLabTests/PhoneVideoMotionCoordinatorTests`, signing off.
Log/result: `/tmp/padel-video-motion-f1-green-3.log` and matching `.xcresult`.
The approved duplicate-audio fixture correction and awaited local cutoff pass;
all prior failed outcomes remain above. Full finite-run capacity/terminal proof
passes138.447seconds; stage timing shows88.575seconds before Stop and134.818
seconds through close. These are measured automation durations, not physical
capture latency proof or a relaxed bound. No paired-device pass is inferred.

### F2a tests-first RED

Core filter `RecordingInspectionEvidenceTests`: compilation exit1,
`/tmp/padel-video-motion-f2a-red.log`, missing report `verifiedManifestDigest`.
Frozen19case/5function contract SHA256
`3bade7c8216626ebc97457306c1425f6a94f8a9c8297ff0453bd2f7cd01ea08b`.
Production remained untouched until F1 verification completed. This seam is
read-only integrity evidence, never standalone acquisition readiness.

F2a first GREEN failed before execution: repository-local `.build` test-bundle
codesigning rejected Finder/resource attributes, retained
`/tmp/padel-video-motion-f2a-green.log`. Corrective invocation used the established
external scratch path `/tmp/padel-video-motion-core`; no source/signing rule
changed. GREEN2 executed124tests/13suites,123passed/1failed with4issues,
`/tmp/padel-video-motion-f2a-green-2.log`. Its whitespace-acceptance expectation
contradicted existing canonical-byte validation in `RecordingJSON.decode`.
The ratified test correction preserves rejection/nil-digest/read-only assertions
for noncanonical whitespace and adds a valid canonical active-to-finalized
transition proving exact-byte changed SHA while metadata/chunks stay unchanged.
Corrected test SHA256
`cd028fb958d2db84bb97d577b5abd245a04029d4723becbeddfdbedce51122bf`:
6functions/20cases. GREEN3 executed **125tests/13suites PASS**, exit0,
3.768seconds, `/tmp/padel-video-motion-f2a-green-3.log`. Production remains only
`RecordingModels.swift`+3lines, `RecordingStore.swift`+6/-2lines. Existing
VideoMotion/connectivity/preparation/storage matching suites are included;
unmatched filter names do not establish additional-suite execution.

### F1b phone duplex — tests-first RED

Root independently reviewed/ratified the single-file correction contract at
`docs/architecture/261025_Phone_Duplex_Correction_v1.0.md`, SHA256
`18c5200e1423bc5c0c0bcd24f1b1d8bc71aae66eca8cf4d8b2539963a094e3bc`.
Astra's additive tests, including the requested stale-probe/replacement-probe
regression, were promoted unchanged: 789 lines, 327 additions preserving all
462 baseline lines, SHA256
`57dae66dbd0316b9e31f155929dd69c9df294f47066e40e3f141dbfab839c06b`.
Phone production stayed frozen at
`fe3c9212d6549824f208a1958eb76852a18d545507d91565dacd58a6ba5786e5`.

Xcode 27 build-for-testing, phone scheme/destination
`2CE85F58-306B-49ED-8AC2-CA9D78A45F2A`, signing disabled: PASS, exit 0,
`/tmp/padel-video-motion-f1b-red-build-1.*`. Root copied the generated phone
runner to `F1b-RED-1.xctestrun` without changing test assertions or runtime
defaults, then selected the five new declarations / ten parameter cases.
RED executed 65.127 seconds, seven issues, exit 65;
`/tmp/padel-video-motion-f1b-red-1.*`. Genuine failures: readiness rejected as
busy during held phoneStarted/probe/mapping/heartbeat replies, blocked rearm
under old phoneStarted/probe replies, and peer Finalized rejected while Stop
ACK was held. Immediate native Stop assertions passed. Source/test hashes
were reverified after execution. Astra is released for the one production
path only; the frozen tests must pass before this correction is accepted.

### F1b first full coordinator GREEN attempt — failed

The single-file Astra correction was frozen at source SHA256
`23411f131b2675e267f324ea2afcc1b29c66d7633d1906d33b19542943464d2b`,
263 changed production lines; unchanged frozen tests add 327 lines (590 total).
Root reviewed the diff and native iOS 27 build-for-testing passed, exit 0,
`/tmp/padel-video-motion-f1b-green-build-1.*`. The complete phone coordinator
selection then executed 18 declarations in 229.928 seconds and failed two
issues, exit 65, `/tmp/padel-video-motion-f1b-green-1.*`: rearm under a held
phoneStarted response and replacement arm under an old held raw probe both
exceeded their unchanged two-second completion guards. Other assertions passed;
no success is inferred for these cases. Native export activity appears near
the failures, but the awaited stage is not yet established. Diagnostic-only
logging is authorized in those two tests; no timeout/assertion weakening or
further phone production change is released.

### G2-FENCE tests-first and canonical-container correction

Root independently reviewed and promoted the 249-line fence tests, SHA256
`e80329ba2e51baaf6f33c6bb4020d7a0647d46e49fdb325c3e22ec11fab9075e`.
RED1 failed compilation with both missing proposed APIs and Swift 6 async
semaphore-wait errors, exit 1, `/tmp/padel-video-motion-g2-fence-red-1.log`.
Astra's test-only bounded GCD/continuation correction preserves all deadlines
and assertions: 255 lines, SHA256
`692c8a902db26563600cda5a7238b6b2ba3903923bc143325a26bf681357c171`.
RED2 fails only for the missing proposed APIs, exit 1,
`/tmp/padel-video-motion-g2-fence-red-2.log`.

Root reviewed/promoted the single-file production draft SHA256
`7b41477118e8fb23431c367391292fde245a7ba886145fff12a46a34248c521c`;
326 total changed production/test lines. Focused G2 plus legacy selection
executed 37 declarations / 6 suites, 7.544 seconds, 16 issues, exit 1,
`/tmp/padel-video-motion-g2-fence-green-1.log`. New fence paths reject directory
opening with errno 20. Root reproduced the exact cause independently using
Foundation: standardizing a canonical `/private/var` URL produces `/var`,
which the existing no-follow ancestor guard correctly rejects.

Astra's minimal correction preserves RecordingPaths' existing C-realpath
canonical root and compares/anchors exact original paths; no-follow and node
checks remain unchanged. Source SHA256
`bbd0252efe5dee23fe6f6822e37caf119acd802b6355789b8bf45d6f3eb3e83d`.
Canonical caller requirements are documented. Tests remain frozen. Root's
focused GREEN2 passed **37 tests / 6 suites**, 7.509 seconds, exit 0,
`/tmp/padel-video-motion-g2-fence-green-2.log`, using Xcode 27 SwiftPM and the
external scratch path `/tmp/padel-video-motion-core`. Filter:
`OwnerPracticeDeletion|RecordingConnectivity|OwnerPracticeTransfer|RecordingArchive`.
Only executed suites constitute proof; unmatched filter terms do not establish
additional execution. Retained exact Core source/test inputs:
[G2 fence manifest](261025_Video_Motion_G2_Fence_Source_v1.0.sha256).
This clears the bounded local ingress prerequisite, not capacity, app/native
shutdown integration, full CI, committed independent review or physical gates.

### Planning audit — targeted phone shutdown diagnostics

The previously authorized diagnostic-only test patch is SHA256
`cf8cd5cecaf0139410afea2b4572b3aeaa53b4adc4941a05d2a9ce076aa6e15f`.
No assertion, deadline, hold or release condition changed. Phone production
remains `23411f131b2675e267f324ea2afcc1b29c66d7633d1906d33b19542943464d2b`;
shared ingress is `bbd0252efe5dee23fe6f6822e37caf119acd802b6355789b8bf45d6f3eb3e83d`.
Root's fresh Xcode 27 phone build-for-testing passed, exit 0,
`/tmp/padel-video-motion-f1b-diagnostic-build-1.*`. The generated phone runner
was copied without altered runtime arguments to `F1b-Diagnostic-1.xctestrun`.
Only the held-phoneStarted/rearm parameterized declaration and old-probe
replacement declaration were selected: two declarations / five cases,
23.444 seconds, same two issues, exit 65,
`/tmp/padel-video-motion-f1b-diagnostic-1.*`. This is failed evidence.

At the unchanged guard, phoneStarted/rearm reported roughly 2.25 seconds,
native capture false, no error, protocol phase terminal, Stop and Finalized
controls sent, and only the original phoneStarted reply held. The writer read
by 2.77 seconds was complete with one segment, no pending finalization or
failure. Stop returned at 4.37 seconds, after the existing cleanup released
the original reply. The old-probe case at 2.23 seconds had native capture
false, no error, phase stopping and only the original probe held; the writer
had no completed segment and one pending finalization. Stop returned at
5.81 seconds after cleanup, with complete media and no pending finalization.

These observations locate local finalization work at the failing boundary;
they do not prove whether the old callback delays completion, because the
existing failure cleanup releases it before Stop returns. A focused check
must retain the old reply through observed local completion before assigning
cause or proposing a timing-contract change. Do not infer saved state solely
from the protocol's terminal phase or raise timeouts just to pass.

All 78 diagnostic inputs matched before/after execution. Retained
[source/test/config manifest](261025_Video_Motion_F1b_Diagnostic_Source_v1.0.sha256)
SHA256 `6587791a017b0c8757f31d990636b9922fe89931c109000df7dbab6311b53113`.
No production source changed in this planning audit. PR #5 has no attached
checks and no feature-branch runs; the existing workflow excludes its base
branch and checks an older source manifest. The reviewed completion plan
records the narrow CI correction and all remaining implementation/device gates.

### Continuation verification — complete Watch app-host unit selection

Root reverified branch/upstream/live remote `feature/watch-video-motion` at
`d240f02cf73b15031c8512252329ba1e21216c96`, ahead/behind 0/0, draft PR #5
open. Runtime and test worktree changes remain uncommitted; this is local
working-source evidence, not exact-pushed-HEAD CI or independent final review.
Xcode 27.0 (27A266a), iOS 27 and watchOS 27 SDKs were verified explicitly.

Fresh `xcodebuild build-for-testing`, Watch scheme, destination
`91757361-AEA2-41D8-9C4F-6DE5FF6365DA`, derived data
`/tmp/padel-video-motion-f2-native`, signing disabled: **PASS**, exit 0.
Log/result: `/tmp/padel-video-motion-watch-broad-build-1.*`.
The retained [input manifest](261025_Video_Motion_F2_Broad_Source_v1.0.sha256) contains
127 source/configuration/test inputs; SHA256
`0decb5eb00d2ed466c44dddfb30e169d5cdb18c465a7772701a5225141415584`.
Every input matched both after build and after test execution.

Root generated a fresh UUID-isolated runner using the existing owner Watch
fixture contract; no production or test assertion changed. Runner/report:
`/tmp/padel-video-motion-f2-native/Build/Products/Watch-Broad-1.xctestrun`,
`/tmp/padel-video-motion-watch-broad-runner-1.json`; runner SHA256
`1595a3ea9a781c2b20df9a00f082df03722c4c70cae74a278d4266ac12513569`.
`test-without-building`, same destination, parallel testing disabled,
`-only-testing:PadelStrokeLab Watch AppTests`: **137 tests / 11 suites PASS**,
0 failures, 0 skips, 111.636 seconds of tests, exit 0. Log/result:
`/tmp/padel-video-motion-watch-broad-green-1.*`. Independent result-bundle
summary reports Passed, total 137, passed 137, failed 0, skipped 0,
empty testFailures. Xcode additionally logged a post-test diagnostic-collection
warning: its helper could not find `simctl` (error 72). The command and test
bundle still report success; diagnostic collection is not claimed successful.

Root also inspected `/tmp/padel-video-motion-g1-green-2.log`: corrected G1
provisional semantic selection passed **101 tests / 13 suites**, 12.797 seconds.
It does not close the existing deletion-capacity/ingress-fence gap. F1b,
privacy/deletion integration, feature navigation/replay and physical gates
remain open. No new video installation or court-readiness claim follows.

No physical camera capture, cross-device synchronisation/transport, integrated
review or export/deletion for this feature has passed yet. Generated native media
encoding/verification/recovery and local camera lifecycle tests passed. The baseline CI is
not feature evidence. Do not call this branch court-ready or merge-ready.


### Step 1 closure — 9 November 2026

The full phone coordinator selection now passes on the corrected local
candidate: **18 declarations / 27 executions, zero failures/skips**, 248.695
seconds, exit 0. All 78 frozen inputs matched after execution. A separate
reviewer cleared the final bounded source; no G6, CI or physical clearance
is implied. The [dated Step 1 evidence](261109_Phone_Stop_Rearm_Step1_v1.0.md)
records the retained diagnostic/build/full-suite failures, withdrawn early
review conclusion, live-held-reply measurements, exclusive-store test-read
correction, ratified state-based contracts and final exact source identities.
Normal production lifecycle and five-second peer timeout remain unchanged.
The only production addition is internal timeout injection for the tests.
This closes completion-plan Step 1 locally; data-lifecycle integration is next.
No new video build has been installed or physically verified.
