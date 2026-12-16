# Padel Master project records

**16 December 2026 · Build 8 · Owner trial**

Start with the [owner requests and decisions](../261216_Project_Correspondence_v1.0.md).
Use the [current authority](../PRODUCT_AUTHORITY.md) to resolve conflicts and
the [verification log](261216/261216_Verification_Log_v1.0.md) for results
for the [submitted build](https://github.com/michaelschlunegger-creator/PadelStrokeLab/commit/e6efc50f57aa51eb7e236440afc3b1de37ac91c3).
The archive starts at `68aa325`. Follow the [current gate](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/e6efc50f57aa51eb7e236440afc3b1de37ac91c3/GATE_CARD.md)
and [new Watch CI decision](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/e6efc50f57aa51eb7e236440afc3b1de37ac91c3/docs/testing/261216_Watch_27_2_CI_v1.0.md)
on the implementation branch. This archive leaves the code under test unchanged.

## Current work

| Question | Record |
| --- | --- |
| What are we building? | [Specifications v1.1 and scope of works](../product/261016_App_Specifications_PSL-SPEC-001_v1.1.txt) · [Product](../PRODUCT.md) |
| What comes first? | [Development direction](../261214_Development_Direction_v1.0.md) · [Plan](../PLAN.md) |
| How is recording protected? | [Architecture](../ARCHITECTURE.md) · [Completion plan](../261025_Video_Motion_Completion_Plan_v1.0.md) |
| What has passed? | [Earlier Gate Card](../../GATE_CARD.md) · [Tests](../TESTING.md) · [Watch runtime investigation](../testing/261216_Watch_CI_Runtime_v1.0.md) |
| What is needed before court use? | [Indoor rehearsal](../261215_Court_Test_Readiness_v1.0.md) · [Handover](../HANDOVER.md) · [Release status](../RELEASE.md) |

## GitHub correspondence

The snapshots include the public text of all five pre-archive threads and all ten
discussion comments visible during the check. There were no submitted GitHub
pull request reviews or inline review comments. Independent Codex reports
are recorded separately in the test evidence and discussion. Follow the
live links for edits after the snapshot.

| Topic | Snapshot in Git | Live record | Comments |
| --- | --- | --- | ---: |
| iPhone and Watch foundation | [PR 1](261216/261216_PR_1_v1.0.txt) | [GitHub](https://github.com/michaelschlunegger-creator/PadelStrokeLab/pull/1) | 0 |
| Training logger | [PR 2](261216/261216_PR_2_v1.0.txt) | [GitHub](https://github.com/michaelschlunegger-creator/PadelStrokeLab/pull/2) | 0 |
| Forehand and backhand, wrist setup and earlier installations | [PR 3](261216/261216_PR_3_v1.0.txt) | [GitHub](https://github.com/michaelschlunegger-creator/PadelStrokeLab/pull/3) | 9 |
| Local camera, motion review and future analysis | [Issue 4](261216/261216_Issue_4_v1.0.txt) | [GitHub](https://github.com/michaelschlunegger-creator/PadelStrokeLab/issues/4) | 1 |
| Watch control, iPhone video and motion replay | [PR 5](261216/261216_PR_5_v1.0.txt) | [GitHub](https://github.com/michaelschlunegger-creator/PadelStrokeLab/pull/5) | 0 |

## October originals

The following plain-text copies preserve the historical instructions and
reports as they stood on 16 October. Later decisions supersede parts of
these records. The installations mentioned in PR 3 concern an older build.

- [Project instructions v1.1](261016/261016_Project_Instructions_v1.1.txt)
- [Specifications and scope v1.0](261016/261016_App_Specifications_PSL-SPEC-001_v1.0.txt)
- [Development readiness and first build plan](261016/261016_Development_Readiness_and_First_Build_Plan_v1.0.txt)
- [Foundation handover v0.1](261016/261016_Foundation_Handover_v0.1.txt)
- [Earlier design reference](../product/Padel_Performance_App_Product_Requirements_Design_Bible_v2.0_REDTEAM.pdf)

On 16 December the Google Docs and Word texts matched in both versions
after removing the byte-order mark, trimming each paragraph, omitting blank
lines and joining with line feeds. Version 1.0 has 502 paragraphs. All 507
paragraphs of v1.1 match the existing Git file, SHA-256
`1a6d24e7bd33a823b90a77adef0c4f1787b1c8f054e4ce0cc61ec0e7f5890a8e`.
There were no visible comment threads in the five native Google Docs.
Formatting, revision history and embedded metadata remain in the originals.

## Privacy and custody

The project repository is public. The owner's private correspondence is
summarized by decision. New historical text copies omit private links,
local user paths and references to another project's device pair. Source
archives, evidence bundles, recordings, health data and private logs stay
outside Git. The [two published checksum references](261016/261016_Drive_Archive_References.sha256)
match the October handover. They identify the Drive archives without
republishing their contents. The older pre-foundation working copy also
remains in Drive. No checksum was supplied beside that archive.

For each later decision, record the request, resulting action, evidence,
outstanding risk and next check. Include the exact source commit with
each test result. Keep failure records when a later attempt succeeds.
