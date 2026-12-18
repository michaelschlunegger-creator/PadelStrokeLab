## 18 December · Owner trial after mode switch correction

[Local builds and signing](testing/261218_Court_Mode_Switch_v1.0.md) passed. Check the [commit-specific record](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/docs/project-records-261216/docs/history/261216/261216_Verification_Log_v1.0.md)
for installation and physical evidence. No merge, TestFlight or release.

## 18 December · Verification update

A [test navigation change](testing/261218_Court_Watch_UI_v1.0.md) leaves signed product inputs unchanged.
The [verification record](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/docs/project-records-261216/docs/history/261216/261216_Verification_Log_v1.0.md) tracks installation clearance.
Court testing still requires physical evidence.

## 18 December · Owner trial

[Watch admission changes](testing/261218_Court_Watch_Start_v1.0.md) passed local verification. Follow
the [commit-specific release decision](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/docs/project-records-261216/docs/history/261216/261216_Verification_Log_v1.0.md) for installation status.
No court clearance, merge, TestFlight upload or App Store release.

## 17 December · Private owner test only

[Local builds and signing](testing/261217_Court_Watch_Deadline_v1.0.md) passed for both apps.
The [post-push record](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/docs/project-records-261216/docs/history/261216/261216_Verification_Log_v1.0.md) governs whether the source is cleared
for indoor installation. Court collection requires paired physical evidence.
No merge, TestFlight upload or App Store release.

## Prior decisions

## 17 December · Additional fixes, installation still on hold

Both signed development products passed verification. The [latest results](testing/261217_Court_Deadline_and_Receipts_v1.0.md)
include an open local playback failure. No paired installation or release.

## 17 December 2026 · Installation on hold

The [revised build](testing/261217_Court_Recovery_v1.0.md) passed four
Release builds and both development signing checks. Native playback
remains unverified after a timeout. No installation, merge, TestFlight
distribution or court clearance. The earlier code failed independent review.

## 16 December 2026 · Court trial

Both 1.0 (8) development products are signed. Local playback passed. CI
and independent review are open. See the [evidence](testing/261215_Court_Review_v1.0.md).

**Hold installation and court collection.** Version 1.0, build 8 is a local development candidate. Confirm the exact source, CI, independent review, signatures and both installed versions before the [indoor checks](261215_Court_Test_Readiness_v1.0.md). No public release or TestFlight distribution is planned for this milestone.

## Earlier records

Current deadline correction and phone fixture isolation are verified locally and source-reviewed in [build7 evidence](testing/261023_Practice_Deadline_Correction_v1.0.md). Full exact-head CI/committed review and separate installations remain pending. Earlier checkpoints below are historical.

Current CI-only execution mitigation and retained cancellation evidence are documented in [verification](testing/261023_CI_Worker_Diagnostics_v1.0.md). Exact-head CI, final review and device gates remain pending their actual outcomes.

Current UI-driver-only correction and measured CI budget are documented in [verification](testing/261023_UI_Scroll_Driver_Correction_v1.0.md). Exact-head CI, final review and both installations remain pending.

# Development installation and release gates

The three software findings on the original published `7d5dc2a` candidate are addressed by the [bounded privacy corrections](testing/261022_Privacy_Readiness_Corrections_Verification_v1.0.md). The current 115-input portable manifest SHA256 is `913511f978b91aaccedc8e98c088df545ead81b8fdd9f4ad71d413ea47aa17ec`. Live exact-commit CI, independent review and separate installation observations belong in [PR #3](https://github.com/michaelschlunegger-creator/PadelStrokeLab/pull/3) and its linked evidence; a locally passing suite does not establish those later gates. This keeps observations attached to the tested source without changing it merely to record subsequent device outcomes.

This is a development candidate for owner forehand/backhand recording, not a TestFlight or App Store release. The bundle identifiers and companion relationship remain unchanged; display name is Padel Master.

## Candidate

- Branch: `feature/guided-padel-setup`, stacked on `feature/watch-recording-storage` (`bc5e73d473dfbcd33fbb8196c1cafc5436ed9f3e`).
- iPhone and embedded Watch products: version1.0, build7. Both Release and fresh signed products/signatures/profile coverage pass; see [current verification](testing/261023_Practice_Deadline_Correction_v1.0.md). Portable inputs remain in the [manifest](testing/261022_Owner_First_Final_Code_State.sha256).
- [Local verification](testing/261022_Owner_First_Final_Local_Verification_v1.0.md) and [independent local source review](reviews/261022_Owner_First_Final_Local_Review_v1.0.md) distinguish source acceptance from physical evidence.
- Signed generic-device build, deep/strict signature verification, current provisioning and coverage of the baseline devices are verified locally. Provisioning identifiers and personal device details are retained privately.

## Before installation/testing

Verify the published source, exact-head CI and independent committed-source review; resolve software blockers. Confirm Xcode has a live paired iPhone/Watch development connection. Install and verify each device separately, then use the [physical runbook](testing/261021_Owner_Forehand_Backhand_Physical_Runbook_v1.0.md). Install/launch success alone is not a passed recording test. The current PR/checks and Gate Card carry changing CI and device observations.

Start with a controlled dry run and a verified phone export before collecting forehand/backhand contacts. Confirm fresh playing-arm placement and owner consent. Preserve originals and interrupted evidence; do not delete data to conceal a failed test. Retain the previous source/build for diagnosis; do not automatically migrate, erase or overwrite recordings as a recovery shortcut.

Merge requires separate owner approval and all applicable gates. App Store/TestFlight distribution, generalized recognition/quality claims and guest collection remain separate decisions. Never submit or release merely because this development candidate installs.

[Core fixture portability and CI budgeting](testing/261023_Core_CI_Portability_v1.0.md) records the subsequent test-only/environment correction and preserved first CI failure. App production and signed products retain identical inputs.
