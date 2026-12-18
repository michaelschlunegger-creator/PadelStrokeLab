# Padel Master project correspondence and decisions

**18 December 2026 · Build 8 · Owner trial · [Issue 4](https://github.com/michaelschlunegger-creator/PadelStrokeLab/issues/4) · [Draft PR 5](https://github.com/michaelschlunegger-creator/PadelStrokeLab/pull/5)**

This record summarizes the product owner's requests, the team's responses and the evidence behind each delivery decision. It is a public project record. Personal messages, recordings, voices, health samples, signing material, device identifiers and raw diagnostic logs stay private.

## Current decision

The owner approved committing and pushing the court candidate to the existing draft PR. The owner wants routine Git work to proceed without repeated approval prompts and wants correspondence and project documents kept in Git. Maintain this record alongside the requirements, test evidence and release notes. Document each material decision, the reason, the result and the next action. Publication does not release the app or certify a court test.

| Record | Source |
| --- | --- |
| Published starting point | [6861c30](https://github.com/michaelschlunegger-creator/PadelStrokeLab/commit/6861c309e12df803d1cca9550bd765d3ce175ddd) on `feature/watch-video-motion`, stacked on `feature/guided-padel-setup` at `2e6e4df` |
| Original staged changes | [deaf3fe](https://github.com/michaelschlunegger-creator/PadelStrokeLab/commit/deaf3fe0857331d5ca960c778ec01a81324c56dc) preserves the original 14-file media writer checkpoint |
| Tested code | [dc06e3e](https://github.com/michaelschlunegger-creator/PadelStrokeLab/commit/dc06e3e030f652d3e885dd3e7fb22c05906a3518) · [191 input checksums](testing/261215_Court_Candidate_v1.0.sha256) · [local results](testing/261215_Court_Review_v1.0.md#local-verification-after-audio-recovery) |
| Readiness | [Latest checkpoint](../GATE_CARD.md) · [installation and court protocol](261215_Court_Test_Readiness_v1.0.md) · [handover](HANDOVER.md) |

## Decisions in order

| Period | Owner request or concern | Response and limits |
| --- | --- | --- |
| 16 October | Build a personal padel companion with a later community. Avoid the cost of routine coaching. | Use owner-led practice and repeat labels on separate days. Use a coach only to resolve a specific question with an approved budget. See [App Specifications v1.1](product/261016_App_Specifications_PSL-SPEC-001_v1.1.txt) and [amendments](PRODUCT_AUTHORITY.md). |
| October | Use Codex, Xcode, GitHub and both Apple devices from the start. Preview the interface before installing. | Use Swift and SwiftUI with iOS and watchOS 27. Xcode checks the apps and GitHub keeps the source and decisions. Simulator evidence and physical acceptance are separate. |
| 20–23 October | Call the app Padel Master. Use black, turquoise and white. Let the phone handle setup and detailed results. | [Phone setup](architecture/261020_Phone_Led_Setup_Plan_v1.1.md) asks for racket hand and current Watch wrist. Guide a move only when needed. The Watch confirms placement, crown and fit for each set. |
| 20–21 October | Explore motion, heart rate, recovery, distance, GPS and more. Separate borrowed-Watch players and a future small TestFlight group. | Prioritize wrist acceleration and rotation. Report optional owner heart-rate observations with coverage. [Sensor study](architecture/261021_Sensor_Feasibility_and_Implementation_Study_v1.0.md) and [guest study](architecture/261020_Guest_Motion_Feasibility_v1.0.md) explain the limits. Keep guests, additional sensors and the trial group outside this first owner test. |
| 21–25 October | Compare forehands and backhands without tapping a phone after every shot. Use a wall and speak the contact assessment. | Film a short mixed or single-stroke set. Say clean, mishit or unsure. Manually review each attempt, including missing or uncertain examples. The label records how contact felt. It cannot establish technique quality or ball placement. |
| 25 October | Start and stop iPhone video, original audio and Watch motion from the Watch. Keep everything on the devices. | [Capture design](architecture/261025_Watch_Controlled_Video_Motion_Plan_v1.0.md) requires an unlocked, foreground iPhone, both recording confirmations and timing checks before play. Show gaps and allow corrections. Use explicit local export only. |
| 10 November | Finish storage safety without redesigning history for the first trial. | Respect the 512-practice history bound. Block unsafe admission and preserve earlier recordings. [Lifecycle evidence](testing/261109_Step2_Data_Lifecycle_Evidence_v1.0.md) covers receipt loss, interrupted operations, export and paired deletion. |
| 14–15 December | Prioritize the court experiment. Use Astra Extra High for critical work and keep a visible plan. | [Development direction](261214_Development_Direction_v1.0.md) sets the seven delivery steps. [Development plan](PLAN.md) lists later features. The requested model and actual review settings must be distinguished. |
| 16 December | Resolve the playback blocker and proceed to testing. | Mac audio output advanced after the lid was opened and the console unlocked. Native playback then passed twice. A separate deletion timing failure passed on an unchanged full run after load settled. Keep both failures and the hardware-only file protection check visible. |
| 16 December | Proceed with Git publication and document the correspondence. | Preserve signed products and private evidence locally. Publish source, tests, plans, verification history and sanitized decisions to the existing feature branch. Keep the draft open for automated checks and an independent review. |

## GitHub verification follow-up · 16 December

The owner asked to continue routine Git work and preserve the project
correspondence. Publishing the three commits through [ecadca3](https://github.com/michaelschlunegger-creator/PadelStrokeLab/commit/ecadca347bb9701c4e5419ef66a874fb0b480ead)
preserved the earlier staged work. The remote file inventory matched the
local tree. GitHub could not assign the first hosted runner. The second
attempt reached the shared test time limit. The [CI evidence](testing/261216_Core_CI_Coverage_v1.0.md)
records both failures, the four required groups and the isolated child-process
reporting fix. The signed app inputs did not change.

All four Core groups and the iPhone job passed on `5b56d58`. Two different
Watch workers lost the selected 27.0 simulator after a successful Release build.
The [runtime evidence](testing/261216_Watch_CI_Runtime_v1.0.md) preserves both
failures and the controlled checks of the new Watch boot order. The phone
boot order stays unchanged. Check the PR for the next verified result.

A fresh run on `68aa325` passed Core and iPhone. The hosted Watch simulator
did not start within the two-hour job budget. The [next test environment](testing/261216_Watch_27_2_CI_v1.0.md)
keeps the app and both deployment targets intact. The Watch job uses a
verified 27.2 pair with limited startup time. Retain the missing hosted
27.0 Watch coverage as a limitation. [Project records](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/docs/project-records-261216/docs/history/README.md)
include historical documents, public correspondence and the running evidence log.

## 17 December · Review before installation

The owner wants a complete, traceable record and a working court trial.
The project director kept installation on hold after the independent
review found three software risks on the passing `e6efc50` revision.
The [review record](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/docs/project-records-261216/docs/history/261216/261216_Verification_Log_v1.0.md)
and [corrective work](testing/261217_Court_Recovery_v1.0.md) describe
the risks, tests and outcomes. The fixes address stale Watch readiness,
video left by a force-quit and practices without Watch data. The iPhone
simulator playback check is open. The Mac reported its lid closed.
Device eligibility was checked separately from actual connectivity.
Record only sanitized status and decisions in this public repository.

The next review of `5f6a2bc` found an iPhone Start crossing the setup
deadline and a possible interrupted segment receipt. Both were reproduced.
The [correction and test report](testing/261217_Court_Deadline_and_Receipts_v1.0.md)
records the fixes. The local audio check still needs an open, unlocked Mac.
Both devices remain unverified. The owner has been asked to reconnect the phone.

## 17 December · Watch deadline and local playback

After [seven hosted checks](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49971706559)
passed on `fef937d`, independent review confirmed the prior fixes and
identified a delayed Watch Start. The project director accepted the
finding and kept installation on hold. The [test record](testing/261217_Court_Watch_Deadline_v1.0.md)
covers the new failure, the Watch correction, two test synchronization
issues and the local playback pass with the Mac open. The owner requested
a complete record in Git. The [archive](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/docs/project-records-261216/docs/history/README.md)
links the earlier specifications, plans, public correspondence and
[commit-by-commit outcomes](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/docs/project-records-261216/docs/history/261216/261216_Verification_Log_v1.0.md).

## 18 December · Start timing after review

The previous source passed all seven hosted jobs. The independent review
of `68c6ffc` blocked installation on two waits that could consume the
original Start budget. The team reproduced both and found a related
motion permission delay. The [report](testing/261218_Court_Watch_Start_v1.0.md) documents each
test before the correction and the final Watch suite. Review and
[hosted results](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/docs/project-records-261216/docs/history/261216/261216_Verification_Log_v1.0.md) must follow the new revision.

## 18 December · Interface checks

The hosted run on `9c224fe` passed both app suites but failed two interface
checks. The team reviewed the artifacts, corrected Watch test navigation
and kept the iPhone check unchanged. See the [local results](testing/261218_Court_Watch_UI_v1.0.md)
and [verification log](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/docs/project-records-261216/docs/history/261216/261216_Verification_Log_v1.0.md). No product workflow changed.

## 18 December · Video to motion-only recovery

Independent review of `97f4d4a` found that a fresh motion-only set could
inherit a rejected video's identity. The team reproduced the failure
and [verified the fix](testing/261218_Court_Mode_Switch_v1.0.md) on the same Watch session. The
[archive](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/docs/project-records-261216/docs/history/261216/261216_Verification_Log_v1.0.md) records earlier PR descriptions and hosted outcomes.

## Next acceptance decision

1. Check the exact submitted revision on GitHub. Record any failed or missing job and the independent review verdict against the same revision.
2. After software clearance, verify both installed app versions and run the [indoor rehearsal](261215_Court_Test_Readiness_v1.0.md). Check speech, replay timing, file protection, transfer recovery and deletion before leaving home.
3. Record ten forehands and ten backhands. Compare against another day before making a recognition claim. A negative or uncertain finding is useful.

Automatic scoring, transcription of spoken labels, general-player claims, Apple Intelligence coaching, professional video comparison and community features remain future work. The [product scope](PRODUCT.md), [architecture](ARCHITECTURE.md), [change history](CHANGELOG.md), [testing](TESTING.md) and [release status](RELEASE.md) remain the detailed records.
