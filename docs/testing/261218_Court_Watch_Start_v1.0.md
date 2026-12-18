# Watch Start from tap through motion admission

**18 December 2026 · Padel Master 1.0 (8) · [Draft PR 5](https://github.com/michaelschlunegger-creator/PadelStrokeLab/pull/5) · [Live verification record](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/docs/project-records-261216/docs/history/261216/261216_Verification_Log_v1.0.md)**

## Decision and scope

The [previous build](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50041314038/attempts/5) passed all seven
hosted checks. The independent review of `68c6ffc` nevertheless found
two more ways the Watch could act on an expired request. Both were
reproduced before the production fix. The [previous report](261217_Court_Watch_Deadline_v1.0.md)
records the storage case and iPhone playback recovery. Its short description
of a 12-second limit needs the following distinction.

The Watch has 12 seconds from the player's tap to send Start and admit
the phone's proof of capture. A renewable 15-second readiness lease cannot
extend this time. After a timely phone proof, a separate local acquisition
window bounds the Watch sensor startup. The phone also applies its own
local acquisition deadline. These are device-local deadlines. The protocol
does not promise simultaneous first samples or a shared wall clock.

An approved local recording can continue if the other device becomes
unreachable. Retain original data and show uncertainty. Never replay an
expired Start or count down until the existing acquisition and clock
requirements hold. No new collection, sharing, permission or storage policy
is part of this correction.

## Tests before implementation

- Authorization advanced the Watch clock by exactly 12 seconds while the
  phone's readiness still had two seconds left. The original implementation
  transmitted Start and did not retire the session. The existing test for
  12 seconds spent publishing the intent continued to pass.
- A valid phone proof arrived at 11.875 seconds. A 250 ms write crossed the
  boundary. The original Watch accepted the reply and failed to retire.
  These two tests reported five issues and Xcode exit 65. The test clock
  controls elapsed time while the app uses its real coordinator and store.
- The native permission test holds the motion callback without a timer
  or refresh. A grant 11.875 seconds after phone proof must start exactly
  once. At 12 seconds the original code still initiated sensors and failed
  three assertions. Xcode exited 65. Both earlier regressions passed on
  this run. The correction must check the original local window at sensor
  handoff even if a scheduled refresh has not yet run.

## What changed

The coordinator samples the player action before scheduling asynchronous
work and binds it to the current generation. Authorization and publication
consume this same time budget. At phone proof, it checks the previous
waiting state again after the write, before allowing Watch acquisition.
The recorder must pass a final check for the current binding and local
acquisition deadline immediately before source startup. Existing successful
captures, motion-only practice and the finite capture caps remain unchanged.

## Verification

The [192 inputs](261218_Court_Watch_Start_Inputs_v1.0.sha256) have SHA-256
`3b6afed3dcc2cba7cf46e74ea3b1638f84aa13a02f2db537279cd97c7b5b4b60`. Four files differ
from the previous inventory. They are the Watch coordinator, recorder,
coordinator tests and the workflow's four inventory references. No test
filter, job time limit, SDK, device target or build number changed.

On Xcode 27.0 (27A266a) with both OS 27.0 SDKs, the isolated watchOS 27.0
simulator ran 162 app tests across 13 suites and nine executions of eight
UI cases. All passed. The three new or expanded tests passed in 3.294,
2.588 and 9.162 seconds respectively. The result bundle confirmed 170
distinct tests, no failures or skips. The post-test diagnostics collector
reported its previous simctl lookup error after testing.

The iPhone and Watch Release builds passed on both simulator and device
destinations. Signed Debug products verified as Padel Master 1.0 (8).
The signing scopes, entitlements, embedded companion link and provisioning
for both devices matched. The embedded and separate Watch binaries matched.
Seven local invocations matched the final inventory before and after
execution. Reproduce with the [local procedure](261217_Court_Recovery_v1.0.md#reproduction-and-next-action),
the new inventory and the full isolated Watch app and UI targets.

The iPhone and shared code and tests are unchanged. The previous local
results belong to their original inventories. Check the hosted suites
and independent review for this exact submission in the
[verification log](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/docs/project-records-261216/docs/history/261216/261216_Verification_Log_v1.0.md). The phone's physical file-protection test,
paired transfer, real sound, motion, timing and interruption behavior
still require the [indoor rehearsal](../261215_Court_Test_Readiness_v1.0.md).
No recording or private device information belongs in the public repo.
