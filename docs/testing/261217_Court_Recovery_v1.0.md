# Recording reliability before court testing

**17 December 2026 · Padel Master 1.0 (8) · [PR 5](https://github.com/michaelschlunegger-creator/PadelStrokeLab/pull/5) · [Evidence and decision history](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/docs/project-records-261216/docs/history/261216/261216_Verification_Log_v1.0.md)**

## Review decision

**Hold installation.** The earlier candidate [e6efc50](https://github.com/michaelschlunegger-creator/PadelStrokeLab/commit/e6efc50f57aa51eb7e236440afc3b1de37ac91c3)
passed all seven [required jobs](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49848106982/attempts/4).
The independent review nevertheless found three ways to mislead a player
or strand private data. The review verdict was **BLOCKED**. The [archive](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/docs/project-records-261216/docs/history/README.md)
records the first three CI attempts, prior simulator problems, a late Files
picker and the identical phone suite that passed on attempt 4. Keep the
Watch 27.0 hosted coverage limitation in the [runtime decision](261216_Watch_27_2_CI_v1.0.md).

The project director accepted these corrections under the existing
[recovery and retention requirements](../architecture/261025_Watch_Controlled_Video_Motion_Plan_v1.0.md)
and [completion plan](../261025_Video_Motion_Completion_Plan_v1.0.md).
Three separate implementation assignments and a separate review session
were requested with GPT-6.3 Astra Extra High. The parent runtime is
unverified. These corrections do not change the owner-only scope,
recording limits, scoring claims, public distribution or storage capacity.

## 1. Readiness before Start

An outgoing heartbeat was being counted as evidence that the other
device remained present. On failure this could leave a stale Ready state
and block another setup. Only a new, accepted peer heartbeat can renew
the 15-second preparation. A replay cannot extend the lease. Check
the clock when presenting readiness, at admission and after writing
the Watch Start intent. An expired arm cannot start a recorder. Keep
local acquisition active within its existing deadline after link loss.

Exercise both reducers, a dropped reply, replacement generation, a
suspended Start request, peer renewal, duplicate delivery and offline
continuation. Eight expectations failed on the old reducer. The corrected
reducer passed the focused tests and a 32-test protocol, evidence and
transport run. The number of Core test declarations is unchanged.

## 2. Video recovery when opening a transferred set

Normal shutdown already closed both the writer and session. A force-quit
between writes could leave a sealed segment behind a reserved session.
On opening a verified owner recording, check access and obtain the exclusive
lease before inspecting interrupted video. Recheck publication authority
on each file transition. Preserve prior receipts and playable bytes. Record
a partial session with unknown ending when completion is unconfirmed.
The operation cannot start a recorder or make a missing motion receipt valid.

Check the real five-second segment boundary, interrupted writes, live
writer contention, repeated opening, revocation, deletion, completed
media with a reserved session, verified playback and partial export.
An empty last pending file remains on disk. It can be omitted from a
partial archive only when its identity, size and matching gap have been
checked again. With all 128 gap slots occupied the app preserves the
existing information and refuses a copy that cannot describe the omission.

## 3. A deletion route for practices without a Watch transfer

A missed acquisition reply can leave an iPhone reservation or private
video without Watch samples. Sessions previously needed a recording or
receipt row. A separate incomplete practice card now lets the matching
owner request deletion of the whole practice. Show minimal identity
information, confirm the scope and recheck the current inventory and
deletion state. Use the same paired deletion mechanism as a received
practice. A missing receipt gives no permission to read media.

Check an interrupted recording, a cancelled reservation, a mixed practice,
wrong owner or installation, consent withdrawal, an active writer,
stale confirmation, incoming deletion, restart and acknowledgment.
Keep cleanup pending until the other device confirms. If deletion stops
after the in-memory lock but before a durable request, the card explains
how to reopen Sessions without bypassing the lock.

## Local verification

Xcode 27.0 build 27A266a, iOS and watchOS 27.0 SDKs. Use the isolated
test hosts from the workflow. Keep generated files and raw logs outside
the repository. Run only on project-owned simulators.

- The first two development test builds reached the new deletion tests
  before the model API existed and failed to compile. Selecting Watch
  tests did not exclude the companion test compilation. Two intermediate
  builds succeeded while edits continued. Exclude all four as final
  evidence. The later frozen Debug build passed for each scheme.
- A focused Core run passed 72 tests in ten suites. The Watch simulator
  ran 159 app tests including expiry across authorization and publication,
  plus eight UI cases in nine executions. Both result bundles passed.
  A post-test diagnostics process could not locate simctl on the Watch
  unit run. The completed result bundle remained readable.
- The first phone selection passed 68 of 69 tests. The incomplete practice,
  writer, readiness and new relaunch cases passed. Native playback reached
  its unchanged 20-second wait. The audio queue reported startup failure.
  The Mac reported its lid closed and its console locked. The earlier
  [audio investigation](261215_Court_Review_v1.0.md#local-verification-after-audio-recovery)
  documents similar symptoms. A post-test diagnostics helper also reported
  a simctl lookup failure. The playback result remains a failure.

## Verification of the combined code

[Readiness 0ca7324](https://github.com/michaelschlunegger-creator/PadelStrokeLab/commit/0ca7324bc51d37d9573732facb76b753f3c2976d) · [Interrupted media b821756](https://github.com/michaelschlunegger-creator/PadelStrokeLab/commit/b821756ada01afe32dc907f0a5980aa47a4edf33) · [Incomplete practice deletion 65a02f3](https://github.com/michaelschlunegger-creator/PadelStrokeLab/commit/65a02f34cebf25685b7346a073efeb9d86b708cf)

The [192 input manifest](261217_Court_Recovery_Inputs_v1.0.sha256)
has SHA-256 `56a9038cfdc2630379691b2dcf5a36a592a397ab6f7b975a8824b19c1dbb4f14`.
The only automation change is the manifest reference. All 191 other
entries match the two frozen simulator builds. The local full Core,
phone app, Release and signing checks used all 192 current inputs.
The three scoped commits were tested in combination.

| Xcode 27.0 check | Result |
| --- | --- |
| PadelCore · serial | 667 passed in 72 suites, 1,113.082 seconds |
| PadelStrokeLab Watch App · watchOS 27.0 | 159 app tests and 8 UI cases passed, 9 UI executions |
| PadelStrokeLab · iPhone 15 Pro simulator · iOS 27.0 | 179 app tests passed, 1 failed and 1 skipped out of 181. All 30 UI cases passed in 33 executions, including Files cancellation. |
| Release · generic iOS and watchOS | Both schemes built on simulator and device destinations, with signing disabled |
| Debug · generic iOS with companion | Both Padel Master 1.0 (8) signatures, development profiles, provisioning, identifiers and companion and permission keys verified. No installation. |

The four new phone test areas include interrupted playback, controlled
publication, the owner-only incomplete practice list and pre-start expiry.
All new regressions passed. The full iPhone app run reproduced the existing
`nativePlayerSeeksAndClosesDuringVerifiedPlayback()` timeout. The skipped
test was `temporaryArchiveRequiresCompleteProtectionOnDevice()`. A silent
AVAudioEngine probe outside the app reported a 48 kHz output and zero
sample advance across 500 ms. The lid and console were still closed and
locked. This evidence suggests a host audio dependency. It cannot rule
out an app issue. Keep the real video and audio test intact.

Xcode reported the simctl diagnostics error after the phone app and UI runs.
The result bundles were read independently with xcresulttool. The build logs
still contain existing AVFoundation deprecation and Watch isolation warnings.

## Reproduction and next action

Use the project-scoped Xcode selection and dedicated project simulators.
The build uses two jobs. The simulator suites use the same target arguments
as the isolation step in the [workflow](../../.github/workflows/foundation.yml).
Run the tests serially with a new result directory. Keep all media private.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcrun swift test --package-path Packages/PadelCore --scratch-path "$SCRATCH" -j 3 --no-parallel
xcodebuild build-for-testing -jobs 2 -project PadelStrokeLab.xcodeproj \
  -scheme "$SCHEME" -derivedDataPath "$DERIVED_DATA" -destination "id=$SIM_ID" \
  -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO
xcodebuild test-without-building -xctestrun "$ISOLATED_RUNNER" \
  -destination "id=$SIM_ID" -parallel-testing-enabled NO \
  "-only-testing:$TEST_TARGET" -resultBundlePath "$RESULT_PATH"
xcodebuild -project PadelStrokeLab.xcodeproj -scheme "$SCHEME" -configuration Release \
  -destination "generic/platform=$PLATFORM" -derivedDataPath "$DERIVED_DATA" \
  -jobs 2 CODE_SIGNING_ALLOWED=NO build
xcodebuild -project PadelStrokeLab.xcodeproj -scheme PadelStrokeLab -configuration Debug \
  -destination generic/platform=iOS -derivedDataPath "$SIGNED_OUTPUT" -jobs 2 build
```

Run each scheme against its app test and UI test targets separately.
Use iOS, iOS Simulator, watchOS and watchOS Simulator for the four Release
destinations. Do not run these commands against an existing owner library.

With the Mac open and unlocked, verify live audio output, then repeat the
iPhone app suite without changing the assertions. Preserve the original
failures. The draft holds a development checkpoint. Any CI triggered by
publication while this check is open is diagnostic. Require a verified
local result, clean exact-source CI, independent review, device eligibility
and the [indoor protocol](../261215_Court_Test_Readiness_v1.0.md) before
collecting real strokes. The physical phone and Watch were last unavailable.
