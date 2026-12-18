# Watch navigation and iPhone startup verification

**18 December 2026 · Padel Master 1.0 (8) · [Draft PR 5](https://github.com/michaelschlunegger-creator/PadelStrokeLab/pull/5) · [Hosted results](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/docs/project-records-261216/docs/history/261216/261216_Verification_Log_v1.0.md)**

## Evidence from the previous submission

[Run 50153525992](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50153525992/attempts/3) on `9c224fe`
passed all four shared groups and both app test suites. The aggregate
failed after two interface errors. Both result archives were verified
against the SHA-256 digests supplied by GitHub.

- [Watch](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50153525992/job/154686976290) passed 162 app tests and eight
  of nine UI executions. Before cancellation, the test could not reveal
  the snug-fit row. The screenshot and accessibility trace showed the
  row at y = 37.5, height 56, with the usable viewport starting at 62.
  Its top 24.5 points remained outside the viewport. Observations 1
  through 13 were identical despite the measured drags.
- [iPhone](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/50153525992/job/154686976335) passed 182 app tests,
  skipped hardware protection and passed 32 of 33 UI executions.
  The first UI test launched a synthetic fixture. XCTest could not
  monitor animations or the event loop. Snapshot lookup for Home
  returned `kAXErrorServerNotFound` at line 148 of MotionStatisticsUITests.
  The screen recording showed a blank launch screen. The test had not
  reached deletion. A diagnostic request for a process sample timed out.
  No app crash report was found. The underlying cause remains uncertain.

## Change and checks

Only the Watch UI test navigation helper and four inventory references
in the workflow changed among the [192 inputs](261218_Court_Watch_UI_Inputs_v1.0.sha256).
Inventory SHA-256 is `df60d7b146fa51634026c8923cab08cbafc240eb24f22c454f43c12efdc38ba1`.
If a measured drag leaves the row at the same midpoint, use a slow
native swipe, measure again and reverse the search if it overshoots.
The original 14-step limit, visibility, enabled and hit checks remain.
The test never taps a hidden target. There were no product, iPhone test,
timeout, signing or sensor changes.

Use the [isolated local commands](261217_Court_Recovery_v1.0.md#reproduction-and-next-action)
with the new manifest, Xcode 27.0 (27A266a) and OS 27.0 simulators.
Rebuild both test hosts. Run the full Watch app and UI suite, then
`PadelStrokeLabUITests/MotionStatisticsUITests/testDeletionSheetCancelSwipeRetainAndConfirmDeletesOnlyFixture`
on the iPhone 15 Pro simulator. Only synthetic records may be used.

The Watch passed 162 app tests and nine UI executions. The cancellation
case passed in 22.751 seconds. The iPhone test passed unchanged in
65.605 seconds. Four local commands matched the inventory. Xcode
result summaries confirmed no failures in either selection. The Watch
post-test diagnostic helper again reported a missing simctl lookup.
The local run cannot confirm that the same geometry or launch failure
will recur on GitHub. Keep both failed results and require full hosted
checks on the submitted commit.

The [application changes and signed builds](261218_Court_Watch_Start_v1.0.md)
are from the previous inventory. Recheck the signed products before any
installation. The [live log](https://github.com/michaelschlunegger-creator/PadelStrokeLab/blob/docs/project-records-261216/docs/history/261216/261216_Verification_Log_v1.0.md) records the current source, independent
review and physical status. Actual camera, audio, sensor, file protection
and recovery checks still require the [indoor trial](../261215_Court_Test_Readiness_v1.0.md).
