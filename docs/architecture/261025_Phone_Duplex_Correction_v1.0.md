# F1b phone duplex correction — off-tree prerequisite draft

25 October 2026. Scope is limited to the symmetric PhoneVideoMotionCoordinator
network-wait blocker. This is a test/correction proposal for root's independent
review, not permission to modify the frozen production source.

## Source authority and frozen inputs

- Checkout: `PadelStrokeLab`.
- Branch: `feature/watch-video-motion`.
- HEAD: `d240f02cf73b15031c8512252329ba1e21216c96`.
- Production input: `PadelStrokeLab/PhoneVideoMotionCoordinator.swift`, 409 lines,
  SHA256 `fe3c9212d6549824f208a1958eb76852a18d545507d91565dacd58a6ba5786e5`.
- Existing tests: `PadelStrokeLabTests/PhoneVideoMotionCoordinatorTests.swift`,
  462 lines, SHA256
  `3ed85bd1e923cdd8c2dde7534f098c282aadb04d02d5301a69c05413ea182bb4`.
- Accepted F2 pattern: UUID-owned short local transactions, transport waits
  outside the local slot, fresh authority and retained-evidence append after
  replies, and a bounded ordered durable-receipt lane. F2 itself remains frozen.
- No native build/test, Git publication, live source change, UI navigation,
  exposure/readiness claim, Core validation change or privacy clearance is
  included here. Root owns promotion, RED/GREEN and source freeze/release.

## Reproduced source-level defect

The phone's shared `handling` Boolean remains true across `phoneStarted` ACK,
raw clock probe, clock-mapping ACK and heartbeat ACK waits. Valid same-scope Watch
motion readiness is refused as busy. During shutdown, `closing` also refuses
same-scope peer finalization while the phone waits for its Stop ACK.

Simply removing these guards is unsafe: `retain` builds an evidence successor
from cached state before awaiting storage, so interleaving writes may conflict
or lose a newer fact. Cached reducer candidates or old operation defers can also
overwrite a newer operation. These are the only production concerns released by
this proposed package.

## Allowed change and invariants

Production: `PadelStrokeLab/PhoneVideoMotionCoordinator.swift` only.
Tests: the existing phone coordinator test file only. Keep all existing tests and
the F1a preview-before-arm fix intact. Total additions/deletions must stay below
2,500 lines across these two paths; split before exceeding that bound.

1. Replace the unowned Boolean with UUID-owned short local transactions. A defer
   may release only its own token. Serialize reducer/native admission/store
   transitions, but release the slot before every outbound network wait.
2. Incoming work waits for the local slot with a finite bound, cancellation and
   generation checks. It must never be rejected just because an outbound reply
   is pending. Existing idempotence and single-start guarantees remain binding.
3. After a network reply, reacquire local ownership and fresh current owner
   authority. Append to freshly read retained evidence within the writer's serial
   store worker. Do not publish cached evidence, reuse stale reducer state or
   bypass the single-use `OwnerPreparationWork.commit` fence.
4. Keep durable local controls before dispatch. Preserve original remote
   receipts, sequences and acceptance times. A bounded lane appends completed
   receipts in outgoing sequence order; do not fabricate timestamps or regress
   phase by applying an old ACK. Superseding Stop/rearm retires old-generation
   pending receipts rather than applying them to the new scope.
5. Permit only one raw clock probe in flight per generation. Each callback owns
   its reservation, so stale callbacks cannot clear a replacement reservation.
   Retained raw observations and mappings preserve their original append prefix.
   Unsuccessful or stale probes cannot replace a newer mapping.
6. Stop/Cancel must still close native ingress before waiting for local storage
   or the peer. Initial incoming Stop keeps its immediate safety path. Once
   closing is established, subsequent terminal controls serialize with local
   finalization; they cannot overwrite a pending local reducer/store update.
7. Accept valid current-scope peer Finalized while shutdown awaits a Stop ACK;
   retain it with fresh owner authority and never reopen capture. Opening
   controls stay refused while closing. No new Start or automatic restart follows
   a late callback, withdrawal, foreground loss or a replacement arm.
8. Keep the long-lived coordinator and capture object, F1a fresh permission/
   hardware/owner revalidation, current finite limits, transport behavior and
   existing Core validators unchanged. No clock bridge or physical success is
   inferred from the synthetic Watch peer used by the tests.

## Off-tree tests for root to promote and run RED

`/tmp/PhoneVideoMotionCoordinatorTests-F1b.swift` is 789 lines, only additive
against all 462 baseline lines (327 added lines). SHA256:
`57dae66dbd0316b9e31f155929dd69c9df294f47066e40e3f141dbfab839c06b`.

Five added test declarations, ten executions:

1. `heldPhoneStartedReplyAcceptsMotionReadyAndKeepsFreshEvidence`: actual phone
   sample buffers append through the real writer. Hold its original encoded
   phoneStarted ACK, accept Watch motionReady, complete a newer probe/mapping/
   heartbeat while the old ACK remains held, then release it. Check unchanged
   native capture, no false countdown/Go and retained incoming readiness plus
   the original unmodified peer receipt.
2. `heldMaintenanceReplyAllowsCurrentMotionReady`: three parameters hold raw
   probe, mapping ACK or heartbeat ACK. Accept current Watch readiness during
   each. A second poll during a held probe may not issue an overlapping probe.
   Confirm retained readiness, ordered raw observations and continuing capture.
3. `heldPhoneStartedReplyCannotDelayNativeStopOrMutateReplacement`: Stop,
   foreground loss, owner withdrawal and rearm. Check native cutoff before old
   ACK release. Rearm must finish shutdown and establish a new scope while the
   old callback remains held; its release cannot mutate the replacement evidence,
   phase, error state or native acquisition.
4. `heldShutdownStopReplyAllowsPeerFinalizationWithoutReopeningCapture`: hold
   shutdown Stop ACK, accept same-scope Watch Finalized, then complete shutdown.
   Check retained peer and phone finalizations and no native reopening.
5. `oldProbeReplyCannotClearReplacementProbeReservation`: hold an old scope's
   raw probe, finish Stop while retaining that callback, then hold the replacement
   arm's raw probe separately. Release only the old request ID. Check unchanged
   old/replacement stored session digests, control/probe counts, armed phase,
   current scope, error state and native cutoff. Advance beyond the probe cadence
   and poll while the new callback remains held; there must still be just one
   replacement probe. Release its exact request ID and require its single raw
   observation and matching mapping prefix, with no old observation or restart.
   The transport seam can stop holding new replies without releasing old ones,
   inspect held immutable request identities and release one exact callback.

The synthetic transport-only seam captures reply bytes at generation time and
delays only delivery. It does not alter production transport, native writer/store
semantics, Core validation, old assertions or old fixture behavior when unheld.
Waits are bounded and cleanup releases held replies on failure. Synthetic Watch
readiness deliberately has no source-clock bridge, so these tests cannot prove
combined Go or physical acquisition. Existing production-path tests remain the
regression contract.

## Required next gates

Root independently reviews this contract and the test diff; if accepted, root
promotes the tests, records a genuine failing RED against the frozen F1a source,
then explicitly releases this one production file for correction. Author changes
no tests after RED without reporting the exact reason and obtaining root review.
Root runs Xcode 27 / iOS 27 native checks and the selected F1b and existing phone
coordinator regressions, preserving failures and exact source identities. Root's
independent prerequisite review accepted the bounded correction contract and
required the fifth focused probe-generation regression before production release;
that requested coverage is now included in this off-tree draft. G2 privacy/deletion and F3 exposure remain separate
blocking packages; passing F1b alone permits no physical/readiness claim.
