# Step 2 native drain evidence

10 November 2026. Branch `feature/watch-video-motion`, published HEAD `d240f02`;
candidate changes remain local. This package is separate from Core C1 execution.
No new video build is installed or court-ready.

## Contract and scope

Astra Extra High authored the bounded [native drain contract](../architecture/261110_Step2_Native_Drain_Contract_v0.1.txt)
and additive tests. Independent non-Astra review cleared the proposed contract
and three phone/five Watch test declarations. Allowed production: phone and Watch
video/motion coordinators, plus a narrow Watch recorder helper awaiting its existing
drain task and native closure witnesses. Hard 2,500 total changed lines, two risk
domains. No permanent coordinator/capture closure, replacement connectivity owner,
Core changes, app deletion activation or UI changes.

Caller practice fencing and subsequent Core exclusive ownership remain required.
Native drain is a local closure fact, not authority to delete or a promise that an
unrelated recording cannot acquire the store afterward. Stale Watch callbacks
must not reopen the released store before failing their generation/permission check.

## Compilation RED 1 — fixture correction required

Root reverified Xcode 27.0 (27A266a), iOS/watchOS 27 device and simulator SDKs.
Both commands used `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`,
`xcodebuild build-for-testing`, project `PadelStrokeLab.xcodeproj`,
`-parallel-testing-enabled NO`, and `CODE_SIGNING_ALLOWED=NO`.

| Target | Scheme / selection | Result |
|---|---|---|
| iOS 27 Simulator, iPhone 15 Pro | `PadelStrokeLab`; `PadelStrokeLabTests/PhoneVideoMotionCoordinatorTests` | Exit 65, compile failure; no runtime tests |
| watchOS 27 Simulator, Watch Ultra 2 | `PadelStrokeLab Watch App`; `PadelStrokeLab Watch AppTests/WatchVideoMotionCoordinatorTests` | Exit 65, compile failure; no runtime tests |

Private logs/result bundles: `/tmp/padel-step2-native-261110/phone-red-1.*`,
`/tmp/padel-step2-native-261110/watch-red-1.*`.
Phone DerivedData: `/tmp/padel-step1-261109/DerivedData`; Watch DerivedData:
`/tmp/padel-step2-native-261110/WatchDerivedData`.

Frozen phone-test SHA256 `52307a0ed956a3fc7ec33ce8751c01d74bb63c02bce655226afccca240f5faf1`;
Watch-test SHA256 `edd47acacd0f224ebc91f07062939c125de32fe4eb2fa473ee4e71d9ad5db863`.
All 86 [source/test/config inputs](261110_Step2_Native_Drain_RED_Source_v1.0.sha256)
matched after both builds. Production remains unchanged.

Besides the expected absent `drainForDeletion` API, the new tests incorrectly
referenced `RecordingPaths.base`, which does not exist. The phone's `.closed`
inference error accompanies that invalid expression. Correct the fixture using
the existing canonical raw-root parent derivation; do not add a production API
to accommodate a faulty test. This run is not clean missing-API RED. Implementation
remains held until the corrected compilation result is recorded.

## Corrected compilation RED 2 and bounded implementation release

Root verified the exact test-only replacement: canonical base is derived from
`paths.rawRoot.deletingLastPathComponent().deletingLastPathComponent()`; no
assertion or product API changed. Corrected phone-test SHA256
`362a36e1d181841ebfe18260008b0fc773420ef1fb5b69340478022a9d2f695e`;
Watch-test SHA256 `23ae3c28365875ea5eb8dd8fcf520d8aaca897dfa51fdd6f56afdf0e90da3dce`.
Corrected contract SHA256
`c9172a59e7b3613d3fb210e79ae377688843e8121fbe51dfae19d79b1b49c113`.

Both same build-for-testing commands, with `phone-red-2` / `watch-red-2` log and
result-bundle names, exited 65 solely because their respective coordinator has
no `drainForDeletion` method yet. No runtime tests executed. All 86
[v1.1 inputs](261110_Step2_Native_Drain_RED_Source_v1.1.sha256) matched afterward.
This is the approved missing-new-API RED; production behavior is not yet verified.

Director ratifies the corrected contract and releases only the three production
files to Astra Extra High against these frozen tests. The independent review's
specific risk remains mandatory: stale Watch work must fail generation/permission
checks before it can lazily reacquire the global store after drain. Native/app
deletion wiring and physical evidence remain separate; no installation occurred.


## Native candidate source challenge — 10 November 2026

Independent read-only review cleared the three-file off-tree native-drain candidate with no blocking source findings. Candidate hashes: phone coordinator `a93c159b18b176f45af5392139b7367facdf63d759bb20aea738e59812318885`; Watch coordinator `e57c707af0783302f271f7356c35b469945fdb1febd2aefd2de9591747a32056`; recorder `bb91ff361beeec64a1943503881d2e285f973c1ec799ab75004892433b32361c`. Production remains unpromoted pending C1-R corrections. This is bounded source review only, not runtime, committed-HEAD, or physical proof.


## Native runtime verification — corrected Core source

The three reviewed native production candidates were promoted without other native changes. Combined frozen inputs: `261110_Step2_Native_Drain_GREEN_Source_v1.0.sha256` (134 files, including current C1-R/Core tests and both app/test sources/project settings).

`watch-green-1` built and launched but failed its test-host preconditions: 38 declarations in four suites, 62 issues, 0.040 seconds, exit 65. Parent used direct `xcodebuild test` without the repository's UUID-isolated Watch app-host argument. This was a verification-launch error, not a valid behavior verdict. The failure is retained at `/tmp/padel-step2-native-261110/watch-green-1.log` and matching xcresult.

Corrective action follows `.github/workflows/foundation.yml`: build-for-testing succeeded (exit 0), copy generated xctestrun and set Watch `--owner-watch-fixture=<UUID>` before app launch, retain existing test selection and all assertions. Runner identity/arguments are stored locally in `/tmp/padel-step2-native-261110/watch-isolation.json`. No production/test source changed. Corrected isolated `watch-green-2` and phone GREEN1 are running; results pending.


### Final native focused runtime result

Phone GREEN1 passed **21 declarations / 30 executions**, one suite, 252.892 seconds, exit 0. Watch isolated GREEN2 passed **38 declarations / 63 executions**, four suites, 95.863 seconds, exit 0. The Watch selection includes full WatchVideoMotionCoordinatorTests, WatchMotionClosureTests, OwnerPracticeDeletionPrerequisiteTests and two held-startup mutation tests from OwnerActualRecorderPathTests. All 134 frozen combined inputs matched after both runs. Logs and xcresults remain at `/tmp/padel-step2-native-261110/phone-green-1.*` and `watch-green-2.*`. The failed unisolated Watch GREEN1 remains historical evidence above.

This closes scoped local runtime verification for the independently reviewed native drain APIs with corrected C1-R Core. It does not wire the app deletion flow, prove physical closure or connectivity, or supply CI/committed-HEAD/merge readiness. No physical device installation occurred.
