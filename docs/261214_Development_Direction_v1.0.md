# Padel Master development direction

**14 December 2026 · v1.0 · Owner-approved direction · Physical testing on hold**

The next delivery is a short, private practice that one player can record and review without touching the phone between strokes. The first experiment asks whether playing-arm motion can help distinguish the owner's perceived clean contacts and mishits, with video and spoken observations as supporting evidence. A negative or inconclusive result is useful.

This document sets delivery priorities for [issue #4](https://github.com/michaelschlunegger-creator/PadelStrokeLab/issues/4) and [draft PR #5](https://github.com/michaelschlunegger-creator/PadelStrokeLab/pull/5). It preserves the [product authority](PRODUCT_AUTHORITY.md), [approved architecture](architecture/261025_Watch_Controlled_Video_Motion_Plan_v1.0.md) and existing safety and review requirements. The milestone numbers below follow the December direction. The October plan's phone Stop and rearm fix already passed its focused local checks.

## Baseline and immediate risk

At the direction change, the feature branch on GitHub was at `d240f02`, based on `feature/guided-padel-setup`. The Mac contained 154 additional changed or untracked files, including 56 Swift files. The draft had no automated check results. A fresh Xcode 27 build of the Core tests failed at the missing practice-queue inspection hook. Earlier passing suites cover particular snapshots only.

The highest risk is losing part of a practice. Phone tests on a development copy reproduced a path where a missing final receipt allowed motion deletion while related data remained. Temporary development folders from November were no longer present. Recover from verified files and preserve prior failure evidence. The new combined workflow has no verified installation or court result.

## Delivery order

| Milestone | What the player gets | Evidence required to advance |
| --- | --- | --- |
| 1. Stabilize | A recoverable, buildable starting point | Preserve local work and staging separately. Reconcile GitHub, restore test compilation, exercise the failing storage paths and record remaining failures. |
| 2. Protect recordings | Safe saving, recovery, export and deletion across both devices | Enforce existing storage limits, including 512 retained practice deletion histories, without eviction. Prove near-full storage, overlapping writes, interrupted saves, restart, late transfers, pending deletion, blocked ambiguous ownership and safe closure of active writers and exports. Verify exported bytes independently. |
| 3. Connect the camera | Phone-led setup and framing, Watch Start and Stop | Show the correct wrist guidance, request permissions only when needed and preserve motion-only recording. Both devices must confirm acquisition before showing combined readiness. Test a second set, denial, interruptions, stale messages and loss of connection. |
| 4. Review on iPhone | Replay with original audio, wrist acceleration and rotation, and editable stroke labels | Demonstrate seek, alignment uncertainty, gaps, manual corrections and retained revisions. When alignment cannot be established, show separate timelines. Verify release of the reader during deletion. |
| 5. Test the complete workflow | A simulator walkthrough on both screens | Exercise setup through two sets, replay, labels, export, independent read-back and deletion. Include recovery, offline operation, accessibility, normal motion-only mode, historical recordings and both Release builds. |
| 6. Verify and install | The same identified development build on both physical devices | Publish the scoped candidate with evidence under applicable Git authorization. Correct the workflow base and file inventory, run clean checks and obtain an independent review of that commit. Verify signing, installation and launch on each device. Pass the indoor test below before court use. |
| 7. Run the first court experiment | Ten forehands and ten backhands against a wall | Account for all 20 attempts, including unmatched or missing strokes. Check actual coverage, retained audio and motion, alignment, editable labels and independently readable export. Review a separate practice day before drawing conclusions. |

## First practice

1. On iPhone, choose **Let's Play**, confirm the racket hand and current Watch wrist, and follow move instructions only if they differ. Wear the Watch snugly on the racket arm.
2. Choose **Video + Motion**. Frame the player in landscape and keep the iPhone unlocked with the app in front. Confirm the camera and microphone status.
3. On Watch, confirm fit and press **Start**. Wait for both recordings to be confirmed. Use one visible and audible cue to check timing.
4. Play a short set and say **clean**, **mishit** or **unsure** after each contact. Press **Stop** on Watch. Start a new set for the other stroke. Respect the existing 120 active seconds on Watch and 132 seconds of phone video. Combined sets use Stop and a fresh Start.
5. Review on iPhone. Check transfer status, replay the original audio, mark forehand, backhand or unclassified, and correct contact labels. Retain uncertain examples. Spoken labels reflect the player's impression and require review.

First perform this sequence indoors with two simulated strokes. Check a temporary disconnect, a relaunch, a second set, export read-back, then deletion of the disposable test practice on both devices. An offline deletion stays visibly pending until reconciled. Keep independent exported copies under the owner's control. If any recording is lost, mislabeled as saved, or silently mismatched, suspend court collection and fix that path.

## Execution and scope

The project director owns priorities and the go/no-go decision. Use Astra for foundational implementation, keep verification focused on changed behavior and preserve failed results. Keep each change reviewable, record branch, source identity, test outcomes and gaps, and obtain independent review before merge. The owner approves merges and release. Never publish personal recordings, voice, health data, device identifiers or signing material.

Keep the black, turquoise and white design, iPhone as the main terminal, Watch as the sensor and control, optional owner heart rate and local-only storage with verified paired transfer. Defer automatic scoring, AI coaching, guests, GPS expansion, community, commercial features and TestFlight. No coach or paid study is needed for this experiment. Twenty strokes demonstrate the workflow and signal quality only. Reliable classification requires separate-session evaluation.

**Next checkpoint:** a reproducible Core test build, results for the storage and transfer boundary tests, and a precise list of any remaining data-loss risks.
