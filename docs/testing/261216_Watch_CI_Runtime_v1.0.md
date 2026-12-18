# Watch simulator availability on GitHub

**16 December 2026 · Padel Master 1.0 (8) · [Draft PR 5](https://github.com/michaelschlunegger-creator/PadelStrokeLab/pull/5)**

## What happened

The [four-group CI revision](https://github.com/michaelschlunegger-creator/PadelStrokeLab/commit/5b56d58846da39f4df12a01d48f1923b22a7bbae) verified the same app sources as the [original Build 8 inventory](261215_Court_Candidate_v1.0.sha256). The [first attempt](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49770519955/attempts/1) could not acquire any of its four hosted workers. All four had zero test steps. A full infrastructure retry ran without changing the source.

In [attempt 2](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49770519955/attempts/2), the shared groups passed all 667 declarations and 907 parameterized invocations. The steps took 8m46s for deletion, 10m22s for retirement, 11m52s for admission and 8m27s for the remaining suites. The [phone job](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49770519955/job/153352549064) passed Release, the test build, 33 UI executions and the app suite. The device-only protection check remains for a real iPhone.

The [Watch job](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49770519955/job/153352549155) passed Release. The Debug test build exited 70 because the selected simulator was no longer available. GitHub declined an initial request for a Watch-only rerun while the phone job was active. After it finished, [another Watch worker](https://github.com/michaelschlunegger-creator/PadelStrokeLab/actions/runs/49770519955/job/153423467482) failed at the same stage. Neither job started the Watch tests. Both attempts failed the aggregate requirement.

Both workers' retained inventories showed six available watchOS 27.0 simulators at creation, then zero available at the final check. The original 24R362 runtime disappeared from the runtime list. The selected simulator reported a missing runtime profile. The iOS 27.0 and watchOS 27.2 entries remained available. The reason for the loss is unknown. Do not substitute another version or report a passed Watch job.

## Bounded change and verification contract

An independent review challenged the design before implementation. Test the hypothesis that starting the selected Watch while its validated runtime is available keeps that runtime in use throughout both builds. This is a Watch-specific ordering change to the [earlier platform design](261023_CI_Platform_Isolation_v1.0.md). Only the workflow, verification inventory and project records change.

- Preserve the check for all simulators shut down before mounting, exact Xcode and SDK requirements, runtime version, build identity and actual mounted paths.
- Create a shutdown pair. Validate both are still shut down before a single explicit boot. Start only the Watch on the Watch worker before Release. Keep the phone boot after both builds and runner isolation on the phone worker. Use plain bootstatus after boot so a stopped device cannot be started a second time by the wait command.
- Leave Release, Debug, isolated launch arguments, test targets, runtime selection, deadlines, diagnostics and required success checks intact. Do not install or delete runtimes or scan again after boot.
- Inspect both execution orders and exercise missing paths, changed builds, incorrect device states, boot failure and status failure with controlled inputs. Verify the six build and test commands match the previous revision. Check that all app and test files are unchanged. Require fresh GitHub results on the same new commit before moving on.

## Local verification

Both platform orders passed. All 20 Bash step bodies parsed, the six
xcodebuild invocations matched the preceding commit byte for byte and the
aggregate job was unchanged. The existing preboot Python body changed only
at the bootstatus argument. The initial local comparison script counted two
toolchain information calls as builds, then matched a new step name ending
in Release. Narrowing that comparison to actual build commands and build
steps resolved both validation-script failures without changing the workflow.

Sixteen controlled command checks passed, eight for each platform. The normal
case booted the selected device once and waited once. Changed build, missing
path, unavailable runtime, non-shutdown companion and non-shutdown selected
device all failed before boot. A boot command error stopped before waiting.
A status error stopped without issuing a second boot. These are controlled
simulator responses. They establish guard behavior only.

The [new inventory](261216_Court_Watch_CI_Inputs_v1.0.sha256) contains 192
files and has SHA-256 `4960586acf3b63b5c2e395ae9d87ac088c111e71220e1d50834edf722669167d`.
Only the workflow changed from the [four-group inventory](261216_Court_CI_Inputs_v1.0.sha256).
Use the [draft PR verification log](https://github.com/michaelschlunegger-creator/PadelStrokeLab/pull/5)
to check subsequent runs and the independent verdict for the same commit.
