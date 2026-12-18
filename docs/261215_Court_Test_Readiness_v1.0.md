# Padel Master · First court test

**Updated 16 December 2026 · v1.0 · Owner only · Hold court collection**

This checklist implements the [approved direction](261214_Development_Direction_v1.0.md)
and its [completion criteria](261025_Video_Motion_Completion_Plan_v1.0.md).
[Current status](../GATE_CARD.md) tracks the exact candidate. Results on a different
build remain historical evidence. Report a failure as soon as it occurs and keep
the original recording for diagnosis.

## What must work before the player leaves home

| Stage | Required result | Current verification |
| --- | --- | --- |
| Protect recordings | Preserve the original when storage fills, the peer disconnects, a receipt disappears or a save is interrupted. Keep unknown files. Verify independent read-back of exported copies and paired deletion. | Focused evidence exists. Native file saving and physical protection still need proof. |
| Two sets | Prepare once. Start and stop twice from Watch. Each set has a distinct identity. Reopening the first after the second must recover the same video, audio and motion. | Two simulated sets passed with distinct identities, original bytes and readable exports. Repeat on the paired devices. |
| Review | Play the original audio and video. Step or seek. Review wrist acceleration and rotation with units. Show clock uncertainty and gaps. Separate timelines if a match is unsafe. Retain earlier manual offsets. | Synthetic playback, seeking, wrist charts, clock gaps and corrections have focused coverage. Check an audible and visible cue against real Watch samples indoors. |
| Labels | Mark, correct and reopen a forehand and a backhand. Check the original and revised labels and their source in the exported data. Preserve unmatched and unsure attempts. | Simulator checks recovered edited labels and verified the two additional revisions in the export. Repeat after an actual device relaunch. |
| Candidate | Run Core, phone and Watch tests, accessibility checks and both Release builds. Preserve all failures. Verify safe hardware access before publishing a fixed source inventory. Require clean CI, fresh independent review and signing checks. | Signatures, Release builds, both UI suites and local app tests passed. Check temporary archive protection on iPhone. Publication, CI and independent review are pending. |
| Bench | Verify the same build on both devices. Follow the indoor run below. Confirm recordings are recoverable after interruption. | Physical observations required. |

## Indoor run on the approved candidate

Use two disposable sets in a clear space. The first check needs no ball or racket.
Allow space around your playing arm. Keep other people out of the recording.

1. **iPhone** · Open **Let’s Play**. Review owner and motion consent. Heart rate is optional. Enter your racket hand and the wrist wearing the Watch now. Switch wrists only when they differ.
2. **iPhone** · Choose **Video + Motion**, then **Review choices and prepare**. Wait for the Watch to accept the setup. If it is unavailable, keep both apps open and use **Check Watch / retry pending request**. Stay in setup until it accepts.
3. **iPhone** · Tap **Frame camera** and **Prepare camera**. Allow camera and microphone access. Secure the phone in landscape with the rear camera framing your full swing. Tap **Ready for Watch**. Keep Padel Master visible and the phone unlocked.
4. **Watch** · Tap **Begin practice** if offered, then **Check Watch**. Confirm the Watch is on the racket arm, check wrist and crown settings and confirm a snug fit. Tap **Start set**. Wait for the countdown to finish and **Recording video + motion** to appear. If the phone status is unknown, stop and check the set before repeating.
5. **First set** · Clap once in view to give the replay a visible and audible time marker. Make one slow shadow forehand. Say “unsure”. Tap **Stop and save**. A saved Watch recording alone says nothing about iPhone video or transfer.
6. **Second set** · Wait for saving to finish. On the phone use **Frame another set**, check the preview and tap **Ready for Watch** again. On Watch use **Prepare new set** when offered, repeat the brief check and start a new set. Repeat the cue and make a shadow backhand. Say “unsure”, stop and save, then **End practice**. Keep both apps available for transfer.
7. **iPhone** · Open **Sessions** and **Review video and motion** for each set. Verify the clap, spoken word, wrist readings, gaps and timing uncertainty. Pause at the swing and use **Add attempt**. Verify forehand and backhand separately. Edit one test entry, restore the intended value and reopen after a relaunch. An uncertain time match must remain visible.
8. **Local copy** · Include video, original audio and Watch motion. Leave partial copying off. Tap **Check copy** and **Save Copy…**. Choose **On My iPhone**. Verify each copy separately against the originals, including label history. Verify complete file protection on the temporary archive using a disposable practice on the physical iPhone. Exports stay under your control after app deletion.
9. **Recovery** · Use separate disposable recordings to check interruption, offline transfer, reconnection and paired deletion. Confirm pending operations stay visible until both devices agree. Stop on any false success, silent mismatch, lost data or unexplained incomplete set.

### Private evidence to keep

Record the commit, version, build, iOS and watchOS versions, permissions, wrist,
storage and battery before and after the test. Use the following rows for both
sets. Leave unknown results open. Share only sanitized outcomes in GitHub.

| Set | Countdown and capture | Picture and voice | Wrist coverage and timing | Label after reopening | Copy verified |
| --- | --- | --- | --- | --- | --- |
| Shadow forehand | Pending | Pending | Pending | Pending | Pending |
| Shadow backhand | Pending | Pending | Pending | Pending | Pending |

Record the interruption, offline, reconnection and paired deletion outcomes
separately. Keep any failed set for diagnosis. An indoor pass requires both
sets and the recovery checks on the same approved build.

## First court run after a successful bench check

Play **10 forehands** against a wall and then **10 backhands** in another set.
Stay within 120 active seconds per Watch set and 132 seconds of phone video.
Start a fresh set if needed. Say **clean** for solid contact, **mishit** for
clearly poor contact or **unsure** after each attempt. Judge the contact feel
separately from where the ball went. No phone taps between strokes.

Account for all 20 attempts in review, including missing or unclear examples.
Keep gaps and mismatches visible. Compare against a separate practice day before
assessing repeatability. This trial establishes recording quality. Automatic
stroke recognition, quality prediction, AI coaching, additional players, GPS
and public distribution remain later milestones.
