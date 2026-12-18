# Recovering from a rejected video start

**18 December 2026 · Padel Master 1.0 (8) · [Draft PR 5](https://github.com/michaelschlunegger-creator/PadelStrokeLab/pull/5) · [Live results](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/docs/project-records-261216/docs/history/261216/261216_Verification_Log_v1.0.md)**

[All seven checks on 97f4d4a](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50182326352/attempts/2)
passed. Independent review cleared the [Watch deadlines](261218_Court_Watch_Start_v1.0.md)
and [UI navigation](261218_Court_Watch_UI_v1.0.md) and found an untested
transition between modes.

## Failure and contract

The Watch saved the proposed video session identity before refreshing
storage and orientation. Rejection while the recorder was still ready
could leave this identity in place. An ordinary set uses a new recording
identifier, so the next motion-only start could be rejected as stale.

The test `rejectedMixedStartDoesNotBlockFreshMotionOnlySet` supplies
a storage problem at the moment the phone confirms its video start.
The Watch must remain ready, with no metadata or active motion. After
the combined session retires and storage returns, accept a fresh ordinary
preparation in the same practice and process. Confirm the physical setup,
start once, observe a different recording ID, inject paired synthetic
samples and require the recording state. There must be no further video
Start, ready signal or countdown. The original code failed at the check
for one running motion source, with Xcode exit 65. The test uses the
existing storage check through a fixture parameter whose default is
unchanged. It never touches player data.

## Correction

Revalidate after refreshing preparation. Assign the optional video scope
only when the recorder consumes the preparation and enters startup.
An ordinary set receives no video scope. Keep the original deadlines,
identity checks, offline continuation and storage protections intact.

## Local verification

The [192 inputs](261218_Court_Mode_Switch_Inputs_v1.0.sha256) have
SHA-256 `d942e159b4b45c9997ac399f3e19cf505d2adf9a8ec7167192c6149617d9ff77`.
Only WatchRecorderModel, the lifecycle test fixture, the Watch coordinator
test and four inventory references in the workflow differ from the
[previous submission](261218_Court_Watch_UI_Inputs_v1.0.sha256).

Use the [local commands](261217_Court_Recovery_v1.0.md#reproduction-and-next-action)
with Xcode 27.0 (27A266a), OS 27.0 SDKs, the isolated Watch test host
and the new inventory. Run the complete Watch app and UI targets on
watchOS 27.0. The new regression passed in 2.705 seconds. All 163 app
tests in 13 suites and nine UI executions passed. Xcode reported 171
distinct passing tests with zero failures or skips. The diagnostics
helper still logged an unsuccessful simctl lookup after test execution.

All four Release builds passed. The signed iPhone, standalone Watch and
embedded Watch products verified as Padel Master 1.0 (8) with matching
provisioning, entitlements and companion settings. Both Watch executables
matched. Seven local invocations matched this inventory. The iPhone and
shared code and tests are unchanged. See the [live record](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/docs/project-records-261216/docs/history/261216/261216_Verification_Log_v1.0.md)
for hosted verification, review, paired-device status and any outstanding
physical checks. A simulator cannot verify physical acquisition or file
protection. Follow the [indoor procedure](../261215_Court_Test_Readiness_v1.0.md)
before court testing.
