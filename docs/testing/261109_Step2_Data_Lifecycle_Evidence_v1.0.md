# Step 2 — data lifecycle evidence

9 November 2026. **In progress; no Step 2 production clearance or court GO.**
The owner authorized Step 2 of the reviewed video/motion completion plan.
Branch `feature/watch-video-motion`, published HEAD/upstream/live remote
`d240f02cf73b15031c8512252329ba1e21216c96`, open draft PR #5 against
`feature/guided-padel-setup`. Existing uncommitted candidate work is preserved.
Step 1's passing frozen phone evidence remains a separate baseline.

Author is explicitly configured `gpt-6-astra`, `xhigh`; independent reviewer
`gpt-6.1-sol`, `high`, review only. Root owns test execution and evidence.
Xcode 27.0 (27A266a), iOS/watchOS 27 SDKs were reverified. Core execution uses
`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` and external scratch
directory `/tmp/padel-step2-261109/core`.

## First bounded package: characterize existing capacity

One additive Core test file, zero production changes. Independent review cleared
the corrected probe at SHA256
`53158779435a8475a943ea22808872b092555121255114e7b0107332c7d8a079`.
The [working contract](../architecture/261109_Step2_Capacity_And_Lifecycle_Contract_v0.1.txt)
is released for this characterization only. Larger deletion-format and lifecycle
changes require the next concrete reviewed contract; the old 788-ID/9,216-target
proposal is not implicitly approved.

Real `VideoMotionStore` reservations and existing bundle/receipt fixtures are
used. Failure checks compare private payloads, preserve transaction tombstones,
and verify no deletion Intent or video retirement. Only exact coordination lock
files and ledger coordination metadata are excluded from the payload comparison.
The receipt-width probe creates real bundle bytes but does not establish actual
app publication histories or maximum-width integer capacity; those remain required
pre-production tests. None of these tests establish native/physical capture.

### Baseline run 1 — failed as expected for unsupported legal inventories

Command:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test \
  --package-path Packages/PadelCore \
  --scratch-path /tmp/padel-step2-261109/core \
  --filter OwnerPracticeDeletionCapacityProbeTests
```

`/tmp/padel-step2-261109/capacity-probe-1.log`: exit 1, three declarations/five
executions, two issues, 21.937 seconds. All 79 inputs in the
[v1.0 manifest](261109_Step2_Capacity_Probe_Source_v1.0.sha256) matched afterward.

| Actual case | Observed result |
|---|---|
| 20 same-practice video reservations | Command 1,222 bytes, ACK 1,771 bytes, Intent 4,763 bytes; deletion passed |
| 21 same-practice video reservations | Store creation succeeded; `makeCommand` rejected `integrity`; private payloads preserved, no Intent/retirement |
| 20-set receipt, 1 revision | Command 3,052 bytes, ACK 4,211 bytes; accepted |
| 20-set receipts, 12 revisions | Command 23,193 bytes, ACK 31,063 bytes; accepted |
| 20-set receipts, 13–20 revisions | Command construction rejected `capacity` under existing nested 32-KiB wire limit |
| 1 owned export copy | Intent 2,446 bytes; deletion passed |
| 160 owned export copies | Intent 29,635 bytes; deletion passed |

The 160-copy case did not overflow; no overflow claim is based on that run.

### Baseline run 2 — added actual overflow case

Only the export-copy parameter list added 192, preserving the 1/160 controls.
Test SHA256 `a21fbd6c15931a85eec241f19f77dff6a1c95d37bf949d31d4cd388f78d63ba3`.
Same command, filter
`OwnerPracticeDeletionCapacityProbeTests.legalOwnedExportCopiesMeasureRealIntentCapacity`.
`/tmp/padel-step2-261109/capacity-probe-2.log`: exit 1, one declaration/three
executions, one issue, 2.862 seconds. All 79 inputs in the
[v1.1 manifest](261109_Step2_Capacity_Probe_Source_v1.1.sha256) matched afterward.

The 1/160 controls still passed. At 192 owned export copies, `perform` rejected
`capacity` **before Intent persistence**. Payload/tombstone preservation checks
passed; no local completion was claimed. This is a newly measured failing case,
not an automatic retry or weakened assertion.

## Concrete remaining work

- Fix separately demonstrated command-ID, nested-receipt and local-Intent limits
  with strict new representations where needed, preserving v1 bytes/readers/caps.
- Define whole-practice semantics for legitimately different phone/Watch retained
  inventories; no silent ID truncation or assumption of identical physical copies.
- Bind exact local IDs to the existing same-connection, canonical-base deletion
  capability before probes/Intent. Persist those IDs for restart and late arrivals.
- Await matching native writers/finalizers and release exclusive store ownership
  without permanently retiring reusable coordinators or stopping unrelated work.
- Complete owner-authorized combined export, independent read-back, prepared-file
  cleanup/invalidation and future reader/player close ownership.

The scanner's 4,096-entry limit is not an enforced producer bound: repeated export
creation currently has no matching admission/cleanup limit. The 20 raw-set cap
also does not bound failed video arms or all retained revisions. Subsequent limits
must be justified against real producers, including historical/ambiguous data
preservation and partial replication. No new protocol or blanket capacity claim
is authorized merely by documenting these findings.

## Step 2A — versioned wire prerequisite

Director ratified the independently reviewed
[Step 2A contract](../architecture/261109_Step2A_V2_Wire_Codec_Contract_v0.1.txt),
SHA256 `dd46a6cdd942f3927ade0a7fdf134983c0434f1e328343d199ee9dd49682f338`.
The only production allowance is `OwnerPracticeDeletion.swift`, hard 1,200
changed lines including tests/docs. This adds explicit whole-practice v2 command
and ACK codecs; it does not activate v2 execution or change v1 runtime defaults.
Independent producer review supports a current paired-producer upper bound of
768 IDs: 512 persistent Watch context memberships plus 256 phone arm identities.
Receipts and label revisions preserve those IDs. This does not guarantee admission
of 768 sets or cover arbitrary manually imported histories.

Root ran the author's baseline-only golden capture against unchanged production:
`step2a-v1-golden.log`, one test passed, 0.008 seconds, exit 0. Its literal command
and ACK bytes are frozen in the new test file. The temporary capture implementation
was replaced by the independently reviewed semantic RED tests on the same allowed
test path, not retained as an extra production/test component.

Semantic RED test SHA256:
`c0b8d5bcd8825bce2b68ce37687bc579c59bea9c30008dd4c98758d532bc8731`.
Production remained SHA256
`0851ebfd0acb02a4f4a592f9c5903404ff19a6642ddfd084722c1f649308e73f`.
Same Core command with filter `OwnerPracticeDeletionV2CodecTests`:
`step2a-red-1.log`, exit 1, 11 declarations/43 executions, 16 issues,
13.403 seconds. The old-format golden/ID/nested-size tests passed; supported v2
wire inputs failed decode on the unchanged implementation. All 80 frozen inputs
in the [RED manifest](261109_Step2A_V2_Codec_RED_Source_v1.0.sha256) matched afterward.

Independent canonical fixtures measured the proposed 768-ID command at 16,812
bytes. ACK sender/additional splits 0/768, 1/767, 384/384, 767/1 and 768/0 all
fit the unchanged 32,768-byte limit; observed maximum was 22,587 bytes. These
fixture sizes are format evidence, not successful production decoder evidence.

The director released only the one-file codec implementation after this genuine
RED. Existing assertions remain frozen; additive new factory/accessor parity
coverage is required before GREEN. Strict v1 execution/Intent/acknowledgment
rejection of v2 remains mandatory until the separate lifecycle package.

### Step 2A local GREEN and bounded source review

Production SHA256 `13db82b45b1dd8910b13dbe2fff029eb561a8c565416b846b129740e62e6aa9b`;
test SHA256 `c0783b7e9371dc7c9f657c3512ea8f9131c9971f91c6f9fb194acf3025cdf53a`.
Original RED assertions remain; additive factory/accessor parity checks were added.
Root ran under explicit Xcode 27:
`xcrun swift test --package-path Packages/PadelCore --scratch-path /tmp/padel-step2-261109/core --filter 'OwnerPracticeDeletionV2CodecTests|OwnerPracticeDeletionTests|VideoMotionDeletionTests|OwnerPracticeDeletionFenceTests|OwnerPracticeTransferTests|RecordingConnectivityTests'`.
Log `/tmp/padel-step2-261109/step2a-green-1.log`: exit 0, 53 test declarations
in six suites, 25.946 seconds, no failed tests. All 80 inputs in the
[GREEN manifest](261109_Step2A_V2_Codec_GREEN_Source_v1.0.sha256) matched afterward.
Separate non-Astra review cleared the bounded final source/test diff with no
blocking findings. This is local codec verification, not G6 committed review,
v2 deletion execution, full-suite clearance, device evidence or court readiness.
The capacity characterization failures remain unresolved for legacy execution;
they were deliberately outside this scoped GREEN selection.

## Step 2B — read-only archive ownership prerequisite

Director ratified the independently reviewed two-file
[contract](../architecture/261109_Step2B_ReadOnly_Archive_Ownership_Contract_v0.1.txt),
SHA256 `60aa9ffa0dd774599e6509c703da6ceb0cf40243d7e47a3388efd51a9084be32`.
New inspector must prove historical ownership using the same bounded bytes whose
hashes are checked, without extracting, mutating or claiming current permission.
Legacy and interrupted/pending archives stay supported. Production allowlist:
`OwnerPracticeBundle.swift`, `RecordingArchive.swift`; 2,000 total changed lines.

Independent review requested a stale inner-member hash case; the author added
it while preserving the original 29 cases. Reviewed test SHA256
`9efa61cd762bcaa0900fb9e9bca111cf88d97f0814ac7894880bb9a6695765a7`:
10 declarations / 30 planned executions. Root promoted and ran the same explicit
Xcode 27 Core command, filter `OwnerPracticeArchiveOwnershipTests`.
`/tmp/padel-step2-261109/step2b-red-1.log`: exit 1 during compilation, no runtime
tests. In addition to the expected missing new inspector API, two nested
`#require` expressions caused recursive macro-expansion errors. This is not a
clean missing-API RED; test-only syntax correction is required before release.
Production remained unchanged and all 81 inputs in the
[RED manifest](261109_Step2B_Archive_Ownership_RED_Source_v1.0.sha256) matched.

### Step 2B corrected compilation RED — 10 November checkpoint

Astra split the two nested macros into required locals without changing cases
or assertions. Root reviewed the five-line net addition and promoted test SHA256
`25ae3a5404f4e684a09c1b17df32f4f79644d1db60e6a85d7164a754c86726e5`.
`/tmp/padel-step2-261109/step2b-red-2.log`: exit 1, only the two expected
missing-`inspectOwnedArchive` API diagnostics; no runtime test executed.
All 81 [v1.1 frozen inputs](261109_Step2B_Archive_Ownership_RED_Source_v1.1.sha256)
matched. Production is still unchanged. This clears the approved new-API
compilation RED prerequisite, not the semantic/runtime acceptance tests.
Director released only the two-file Step 2B implementation to Astra Extra High;
the tests are frozen. No deletion execution, transport or app integration release.

### Step 2B local GREEN and independent source review

Promoted production SHA256s: `OwnerPracticeBundle.swift`
`61b79c3d12c91392b0495a0285db56cadf320e9db401118989fb94ee24693b48`;
`RecordingArchive.swift`
`2cbaee63ce38d4631404f5de1041655746841edcda431e766e1e90c8944aafad`.
Tests remained `25ae3a54…`. The two-file delta is +111/-6 lines.
Root ran the same explicit Xcode 27 Core command with filter
`OwnerPracticeArchiveOwnershipTests|OwnerPracticeBundleTests|RecordingArchiveTests|VideoMotionArchiveTests|OwnerPracticeDeletionTests|VideoMotionDeletionTests`.
`/tmp/padel-step2-261109/step2b-green-1.log`: exit 0, 52 declarations /
120 executions in six suites, zero failures, 11.833 seconds.
All 81 [GREEN inputs](261110_Step2B_Archive_Ownership_GREEN_Source_v1.0.sha256)
matched afterward. Independent non-Astra source review cleared both final diffs
with no blocking findings. The initial author turn reported a usage limit;
one resumed turn succeeded, and no coding-model substitution occurred.

This verifies a read-only ownership helper, including legacy and interrupted
archives, not whole-practice v2 execution or app integration. Step 2 still needs
durable effective-ID/Intent execution, asymmetric peer reconciliation, native
resource draining, and combined export/prepared-artifact cleanup. No new build
was installed; committed review, CI and physical gates remain open.

## Step 2C1 — local whole-practice execution, pre-implementation review

The proposed four-file package covers a strict v2 local Intent/executor, exact
effective-ID ingress capability and nonblocking per-record transactions. Wire
delivery/ACK reconciliation and native/app activation remain separate. No C1
production changes are released. Its first capacity characterization used the
existing production canonical encoder with a proposed JSON Intent shape, not a
new runtime executor.

Probe SHA256 `e02c7a9d57c94c67fda57399d4ad6d10f7ad58d60b32bcbd23778e5f36553b22`.
Root ran explicit Xcode 27 Core tests, filter
`OwnerPracticeDeletionV2IntentCapacityProbeTests`.
`/tmp/padel-step2-261109/step2c1-capacity-1.log`: exit 0, one test, 0.725 seconds;
14,080 targets, 768 IDs, 16,812-byte command, **8,794,004-byte proposed Intent**
under a proposed 9,437,184-byte cap. All 82
[frozen inputs](261110_Step2C1_Intent_Capacity_Source_v1.0.sha256) matched.

**This is not sufficient maximum-capacity proof.** Independent contract review
blocked ratification because the fixture pins staged children without original
parent witnesses, and the root-entry limit does not include both automatically.
It also uses four ASCII suffix bytes per filename, understating a fully escaped
unique 128-byte name by 20 encoded bytes (163,840 bytes across 8,192 names).
Revise the actual witness representation/count and fixture before selecting the
v2 cap; do not raise a limit merely to conceal an incomplete inventory proof.

The review also found a legacy lock-order hazard: raw import owns its per-record
transaction before waiting for notes; v1 deletion owns notes before waiting for
transactions. C1's proposed nonblocking acquisition avoids that inversion for
v2. Legacy pending-v1 recovery remains an unresolved readiness concern requiring
its own correction/proof; v2 verification will not clear it implicitly.

### Corrected proposed-shape capacity characterization

The author added separate staged-parent and child witnesses (18,176 targets)
and 128 fully six-escaped bytes per unique inbox/outbox basename. The fixture
checks each JSON name is 770 bytes. Test SHA256
`1a712969969d8cdcc0966b52a246cad6479e5f1f8d6c9b4ce9fa3d3cbc53c5f1`.
Same command/filter, `/tmp/padel-step2-261109/step2c1-capacity-2.log`: exit 0,
one test, 1.036 seconds. Proposed Intent **9,850,772 bytes**, command 16,812
bytes, 768 IDs, under the revised **10,485,760-byte (10 MiB)** cap.
All 82 [v1.1 inputs](261110_Step2C1_Intent_Capacity_Source_v1.1.sha256) matched.
This measures the corrected proposed JSON representation; the eventual production
Intent codec must match it and pass actual encoding/decoding/boundary tests.
It does not turn directory scanner limits into producer admission guarantees.

Root accepts a narrow fifth-file allowance, `OwnerPracticeBundle.swift`, for an
immutable ownership summary returning checked raw metadata digests from the same
streaming inspection pass. The existing inspector remains a compatibility wrapper.
This is necessary for archive-only provenance after original contexts disappear;
no extraction, permission grant, or additional storage framework is authorized.

### Final C1 contract and execution compilation RED

Review identified a proof-publication crash window in the old path. The final
new-v2 design stores the original content-free telemetry proof Record directly
in Intent2 before removing payloads, and persists verified completion there.
It never creates the legacy proof namespace. Original node/digest checks remain;
v1 behavior is unchanged, and its readiness concerns remain separately open.
Director ratified independently reviewed final contract SHA256
`fc95d5ac1102cfd0557c9a5ae51d972872c1f3cb05522d5c7da1582156385fd7`.

The final proposed-shape probe added that exact 943-byte proof Record.
Probe SHA256 `e164101d42ac7a6e15a1fb1d9bf082ee78a2877f54c767e2c90d29b3aa5a7063`;
`step2c1-capacity-3.log`: exit 0, one test, 0.710 seconds; 9,852,056-byte Intent
under 10 MiB. All 82 [v1.2 inputs](261110_Step2C1_Intent_Capacity_Source_v1.2.sha256)
matched. Final production encoding/decoding remains to be verified.

Independent review corrected four draft-test defects before promotion: v2's
`revisions` accessor must throw, unrelated bundles require a real set, O8 and G1
fixtures must not collide on incompatible provenance, and preservation snapshots
must include tombstones. Frozen execution-test SHA256:
`8166b5ff863f2fd178cb6025f0782086668117afd7e47467847da1ae80893b08`;
typed-Intent-test SHA256:
`179565060100dfd9bcdbae68fb98ae30c088f6aea18fc4471785884064f5dd60`.

Root ran explicit Xcode 27 Core tests, filter
`OwnerPracticeDeletionV2ExecutionTests|OwnerPracticeDeletionV2IntentContractTests`.
`/tmp/padel-step2-261109/step2c1-red-1.log`: exit 1 during compilation at the
expected absent `OwnerPracticeDeletion.WholePracticeIntent`; no runtime tests.
All 84 [RED inputs](261110_Step2C1_Execution_RED_Source_v1.0.sha256) matched.
This is the approved missing-new-API RED, not semantic runtime evidence.
The director released only the five-file C1 implementation; tests remain frozen.

### C1 first runtime verification — passing tests, open review finding

The five-file candidate and three additive regressions were promoted. Exact
85-input source identity is in the
[GREEN v1.0 manifest](261110_Step2C1_Execution_GREEN_Source_v1.0.sha256).
The additive context-summary/origin-coverage/interrupted-import tests have SHA256
`2ee5a99644634d0596b8d95a8a046f1de388d45c4a3d0069c893b27d9a117276`.
The amended contract is `cf6251518f160662c5e54d5fc4e92a67debfa400cc54b898e5dbc367b1362ec8`.
Root ran explicit Xcode 27 Core tests with filter
`OwnerPracticeDeletionV2|OwnerPracticeArchiveOwnershipTests|OwnerPracticeBundleTests|RecordingArchiveTests|VideoMotionArchiveTests|OwnerPracticeDeletionTests|VideoMotionDeletionTests|OwnerPracticeDeletionFenceTests|OwnerPracticeTransferTests|RecordingConnectivityTests`.
`/tmp/padel-step2-261109/step2c1-green-1.log`: exit 0, **110 declarations /
249 executions in 14 suites**, zero issues, 120.522 seconds. All 85 inputs matched.
Historical v1 capacity-characterization failures remain outside this selection;
this is not a full-suite or branch readiness claim.

Independent review found an additional base-witness concern: after the
`intentPersisted` boundary, a replaced base containing moved original child nodes
could pass child checks, with base replacement detected only at final save.
The existing passing tests do not cover that case. C1 remains source-blocked
pending an actual reproduction and correction. The focused C1-R follow-on is
limited to `OwnerPracticeDeletion.swift` plus a new root-witness regression and
evidence, hard 600 changed lines; the existing tests remain unchanged. Production
correction is held until RED. Native code is independently source-cleared but
not promoted, pending a stable Core state for its runtime verification.

## Reviewed constraints for the following C2 integration

The independent transport audit initially suggested a third confirmation leg,
then withdrew that requirement after root's minimality challenge. A two-leg
command/ACK protocol is sufficient if the origin's immutable command covers all
its local IDs, both producers are fenced/drained, receiver-local union ownership
is verified, and durable effective IDs block late arrivals. C1 must reject an
originating command that discovers additional local IDs before Intent/removal;
a fresh factory retry can include them. C2 must independently enforce that
coverage before sending. Receiver-side discovery of additional IDs remains valid.

Temporary global denial of unscoped raw transfers is role-specific: requester
until ACK-union reconciliation, receiver until its own local completion. Permanent
practice/ID tombstones remain afterward. Receiver `peerComplete == false` means
bilateral knowledge is unavailable; it must not cause permanent global denial or
a false bilateral-completion display. Receiver ACK replay must retain its exact
effective-ID delta. Definitively rejected foreign operations must not globally
block unrelated legacy recordings.

C2 also requires explicit kind/schema matching, ACK reconciliation through the
existing retained app/channel owners, durable expansion before extra-ID cleanup,
and removal of the owner-context raw-transfer fallback. This records reviewed
constraints only; C2 implementation, app wiring and acceptance tests remain open.


## C1-R original-base regression — 10 November 2026

Independent full five-file C1 source review is BLOCKED on original-base validation occurring after possible destructive work and rejection of valid raw transport `receipt-ack.json` files. No further source blocker was identified by that audit. Earlier GREEN1 is not clearance for these cases.

The independently challenged root-witness regression uses a real enrolled phone, receipt and raw import without a video/live-telemetry store. At `intentPersisted`, it replaces the base while retaining original payload directory identities. Against unchanged C1 production, the focused test ran and failed with four issues in 0.253 seconds (exit 1), proving payload preservation/no-tombstone/raw-retention violations. Log: `/tmp/padel-step2-261109/step2c1r-root-red.log`. All 86 inputs in `261110_Step2C1R_Root_RED_Source_v1.0.sha256` matched after the run.

Command: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --package-path Packages/PadelCore --scratch-path /tmp/padel-step2-261109/core --filter OwnerPracticeDeletionV2RootWitnessTests`. This is intentional failed regression evidence, not a passed gate. The receipt-ACK regression and both corrections remain pending.


### C1-R receipt-ACK regression RED

`OwnerPracticeDeletionV2ReceiptAckTests` ran against unchanged C1 production: two declarations/seven cases, 1.208 seconds, exit 1. Both valid pending/delivered ACK cases failed with directory-entry-limit errors; all five malformed/wrong-ID/wrong-digest/missing-receipt/unknown-file preservation cases passed. Log: `/tmp/padel-step2-261109/step2c1r-ack-red.log`. All 87 inputs in `261110_Step2C1R_ACK_RED_Source_v1.0.sha256` matched after the run. Command is the root-witness command above with filter `OwnerPracticeDeletionV2ReceiptAckTests`.

Both regressions now have failed runtime evidence. Director releases the minimal C1-R correction in `OwnerPracticeDeletion.swift` only, with frozen additive tests and a 600-changed-line cap. V1 behavior must remain unchanged; verification and independent source review follow.


### C1-R corrected source and GREEN1

Astra Extra High changed only `OwnerPracticeDeletion.swift` (127 changed production lines); three additive regression files total 192 lines. Frozen source SHA256 `4cda24f46788d9c46bc6ce47ab43d5b42893e4a8428bddf06d75236361ecddf4`. Independent source/test-contract review cleared original-base/notes binding, descriptor-relative removal, validated ACK ownership and ordered durable ACK-before-receipt cleanup. This is not committed-HEAD or merge clearance.

Core GREEN1 passed **114 declarations / 258 executions / 17 suites**, zero issues, 161.149 seconds, exit 0. Includes the three new regression suites plus all 14 suites from C1 GREEN1. All 88 inputs in `261110_Step2C1R_GREEN_Source_v1.0.sha256` matched afterward. Log `/tmp/padel-step2-261109/step2c1r-green-1.log`; same C1 filter plus automatically matched additive V2 suites. Both earlier RED runs remain recorded. No full-package pass is claimed; legacy capacity/lock ordering and transport/app activation remain open.


## C2 transport/ACK contract and initial RED — 10 November 2026

The independently challenged two-leg transport/ACK design is recorded in `docs/architecture/261110_Step2C2_Transport_ACK_Contract_v0.1.txt`. New local Intent3 records exact ACK union and absence witnesses; wire command/ACK v2 and all legacy v1 bytes remain unchanged. App/native activation is a later bounded package. Production release remains held pending test corrections and review.

Initial three-file additive tests (17 declarations / 51 planned executions) were frozen in `261110_Step2C2_RED_Source_v1.0.sha256` (91 inputs). RED1 compilation exited 1 without runtime execution: expected missing `acknowledgeWholePractice` plus two fixture defects (existing archive-write argument order and nested throwing Swift Testing macro). All 91 inputs matched afterward. Log `/tmp/padel-step2-c2-261110/red-1.log`. Astra is correcting only new test drafts, preserving assertions, and adding independently requested real partial-extra cleanup/cold-restart and malformed transport-boundary cases before a corrected RED run. No production code changed for C2.


### C2 RED2 fixture correction

Revised test freeze (18 declarations / 55 planned executions) passed focused source-contract review. RED2 still failed compilation, exit 1, before runtime: Intent3 capacity test used a throwing encoding call inside a boolean Swift Testing expression. This is a test-expression defect, not accepted missing-API evidence. All 91 v1.1 manifest inputs matched after the run. Log `/tmp/padel-step2-c2-261110/red-2.log`; Astra will stage the encoding outside the macro without changing assertions.

## Legacy v1 lock-order regression

The independently cleared contract/test exercises the actual archive import transaction and deletion contention callback. A nonblocking probe detects whether deletion incorrectly owns notes while waiting for import. On the inverted baseline, the test releases import before it can deadlock; bounded waits and cleanup prevent a hung suite.

The scoped baseline ran in `/tmp/padel-step2-legacy-261110/PadelCore`, copied from current production byte-for-byte, with all existing tests except the three unimplemented C2 test drafts, plus the new legacy regression. This snapshot exclusion avoids their unrelated missing APIs; it is not a full-suite claim and live files were not removed. The 89-input manifests use paths relative to that snapshot. RED1 failed compilation on two throwing `#require` expressions. The corrected RED2 **ran two declarations / three cases and failed three expected lock-order/import-success assertions in 0.693 seconds, exit 1**; real external notes/publication conflict preservation and explicit-retry cases passed. All 89 v1.1 inputs matched afterward. Logs `/tmp/padel-step2-legacy-261110/red-1.log` and `red-2.log` retained.

Director releases the minimal legacy transaction-first reorder in `OwnerPracticeDeletion.swift`, preserving blocking transactions and v2 behavior. The separately reviewed v1 capacity-test transition preserves original failure evidence and all payload-preservation assertions while explicitly testing frozen v1 limits; v2 legal-inventory acceptance tests remain unchanged.


### Legacy source correction and focused verification

Astra changed ten production lines (+6/-4), moving the unchanged v1 transaction acquisition/lifetime before nonblocking notes/publication locks. Frozen source `784b00e220834619c4ee6fd013f887fc27b5842dbd1ba4627375f3b82587ac9c`; independent source review confirmed every other source byte, including v2 behavior, unchanged. The separately reviewed test-only capacity transition was promoted.

Snapshot GREEN1 ran 29 declarations in eight suites, 7.845 seconds, exit 1. The new lock-order suite and all six other non-capacity suites passed. The sole failing suite was v1 limits: two assertions expected `OwnerTelemetryError.capacity`, while actual exact errors were `OwnerPracticeError.capacity`, producing nine issues across receipt counts13–20 and192 copies. The reservation21 exact `OwnerTelemetryError.integrity` case passed unchanged. No production change was made for this test correction. All89 frozen GREEN1 inputs matched.

After changing precisely those two error types, targeted capacity GREEN2 passed **three declarations / six executions**, 6.581 seconds, exit0; all89 inputs in `261110_Step2_V1_Limits_GREEN_Source_v1.0.sha256` matched. Final capacity-test hash `aa3ec611c5497a8281200e3a51e31815ee98390c98633fbf8368d7c981e36243`. Historical capacity failure logs/manifests remain intact. This is scoped snapshot evidence, not a full live-package verdict.

### C2 RED3 and source release

Final test macro correction preserved all Boolean conditions/assertion counts, and independent source review cleared the three drafts. RED3 compilation exited1 solely on missing `acknowledgeWholePractice` (no runtime tests). All92 inputs in `261110_Step2C2_RED_Source_v1.2.sha256` matched. Log `/tmp/padel-step2-c2-261110/red-3.log`. Director releases C2 only in `OwnerPracticeDeletion.swift` and `RecordingConnectivity.swift`, based on final legacy source784b00e2, with frozen 832-line tests and the reviewed161-line contract, total hard2500 lines/two risk domains. Native/app/UI changes remain outside this release.


### C2 candidate and GREEN1 compilation

Two-file candidate promoted at deletion `cf25ec9c44b7a9e68b63187180029d3057ba2db8c971adfc76f6bc006640d8d6`, connectivity `cae57f5ca7d435d05f5bdaef762400541303c7f7e7f1ca2cdaf477c261e19391`;347 changed production lines, estimated package1340. `261110_Step2C2_GREEN_Source_v1.0.sha256` freezes92 inputs, all matched after the run.

GREEN1 exited1 at test compilation: transport test169 calls semaphore.wait from an async context. Production compiled; runtime was not reached. Log `/tmp/padel-step2-c2-261110/green-1.log`. A minimal bounded async-safe test wait is being prepared; original3-second deadline and assertion must remain. Independent production source review is ongoing. This is not passing runtime evidence.


### C2 GREEN2 runtime failure

The independently reviewed test-only correction moved the async ACK callback's five-second semaphore wait onto a dispatch queue with one awaited continuation; absolute deadline captured before dispatch, synchronous three-second entry assertion unchanged. Transport test hash `d9c63fb29cf38fb4cd246bb88628561eb06a208de0baa88d705f564f5116e420`. Independent production source review found no blocker (optional additional boundary case noted); runtime verification remained required.

GREEN2 ran **18 declarations in three suites**, 5.942 seconds, exit1,14 issues. Intent3 contract suite passed. Both real scoped-extra-payload cases failed raw-start calibration validation. Four completed-proof ACK expansion boundary cases each failed with OwnerPracticeBundleError.integrity before expected injected boundary/Intent3 persistence (12 issues). These remain open, under concrete cause analysis; no assertions will be weakened to mask them. All92 inputs in `261110_Step2C2_GREEN_Source_v1.1.sha256` matched afterward. Log `/tmp/padel-step2-c2-261110/green-2.log`. Source clearance is not runtime success.


### C2 GREEN3 and final fixture correction

The independently confirmed implementation cause was completed telemetry's deliberately empty pinned directory. Minimal +10/-3 source correction permits only a completed retained proof validated by original-node/empty-directory checks in ACK inventory; ordinary C1 inventory stays strict. The clock fixture changed only practice offsets10/12 to0/2 for unchanged raw10/12 and mapping. Independent review cleared both exact diffs.

GREEN3 ran18 declarations/three suites,13.472s,exit1, with only two remaining scoped-owned-archive fixture errors. All completed-telemetry proof cases passed. All92 inputs in v1.2 manifest matched. Log `/tmp/padel-step2-c2-261110/green-3.log`. Author and reviewer independently traced the remaining errors to omitted labels.json in the test helper, rejected by the real bundle writer BEFORE ACK execution. The one-line fixture correction writes the required empty label history; production validation/assertions remain unchanged. Final cold-test hash f4d48dee1870f5393ec3003a8e1174a23a2b1c6b92e781166dc47a56ebd05d7c.


### Full Core1 failure and bounded scheduling diagnostic

Full Core1 ran564 declarations/56suites,410.819s,exit1,16issues. Fifteen callback/timing issues affected C2 and older preparation/video transport tests during simultaneous suite execution. The final unavailable error came from a C1 receiver-restart assertion that allowed unrelated unscoped raw while local deletion was pending, contrary to the now-approved C2 receiver rule. All92 frozen inputs matched afterward. Log `/tmp/padel-step2-c2-261110/full-core-1.log`; process sample showed active large-receipt inspection/encoding rather than a stalled process.

A bounded diagnostic used the exact same92inputs and unchanged deadlines, explicitly adding `--no-parallel` and selecting all C2 suites plus OwnerPreparationTransportTests and VideoMotionTransportTests. It passed **46 declarations in five suites**,23.351s,exit0; logs show each suite finishing before the next begins. Log `/tmp/padel-step2-c2-261110/serial-diagnostic-1.log`. This supports scheduling contention in the broad run; the failed broad run is retained, not reclassified as passing.

Independent contract review confirmed the stale C1 expectation. The +8/-1 test-only correction now requires exact unavailable while receiver pending, resumes the actual same command/Watch connection, then proves localComplete=true/peerComplete=false, unrelated ingress allowed, original ID denied/tombstoned. All original durableextra/noinitialtombstone assertions remain. Test SHA3e195bad71473fb35c8ae08263b77b4d74500f9d2d412033247990991c1a5bc2. Production/deadlines are unchanged. Full Core2 runs explicitly `--no-parallel` against92inputs frozen in Full_Core_Source_v1.1; results pending.


## E-Core export baseline — 10 November 2026

Independent contract/test review cleared exact-owned cleanup, cancellation, existing-Store publication lifetime, import/export lock correction and reader ownership contract, scoped to VideoMotionArchive/OwnerPracticeBundle plus a narrow Store helper only if required. App sharing and producer admission remain separate. Contracts are `docs/architecture/261110_Step2_Export_Ownership_Contract_v0.1.txt` (e8013273) and companion actual producer inventory (c962a36d).

To preserve live full-Core verification, baseline runs use `/tmp/padel-step2-export-261110/PadelCore`, copied byte-for-byte from current Core with approved additive tests. Existing-API cleanup RED1 ran4 declarations/nine cases,4.822s,exit1,six issues: late failure leaves owned scratch, and actual Task cancellation still returns an archive/leaves export bytes. Selection/readback and substituted-namespace preservation controls passed. All93 cleanup-manifest inputs matched afterward. Log `cleanup-red-1.log` under that folder's parent.

The lock regression used an explicitly **observer-instrumented baseline**, not unchanged production: +9/-1 in snapshot OwnerPracticeBundle adds an internal overload and forwards the real existing onContention callback; public signature/defaultnil, notes-before-transaction order and all other behavior stay unchanged. Observer source SHA65ef48cd9ffc212ec5fd6627d2524d0360c68d37294bd2a6c320a8b6e05a6ace. The test detects actual contention and safely aborts import before a deadlock. It ran2 declarations/two cases,0.274s,exit1,three expected notes-availability/import/export success failures. The real external-notes conflict/release/retry/payload preservation control passed. All94 observer-manifest inputs matched afterward. Log `lock-observed-red-1.log`. No live source change was made.

The lease API test is now added only to that snapshot;95 frozen inputs, expected missing-API compile RED pending. Keep all baseline failures and manifests.


### Full Core2 PASS

Explicitly sequential full Core2 passed **564 declarations / 1060 executions / 56 suites**, zero issues,766.904s,exit0. All92 inputs in `261110_Step2C2_Full_Core_Source_v1.1.sha256` matched afterward. Exact command: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test --package-path Packages/PadelCore --scratch-path /tmp/padel-step2-261109/core --no-parallel`. Log `/tmp/padel-step2-c2-261110/full-core-2.log`.

This is full package verification for the current C2+legacy correction source, following independent source challenge. Earlier concurrent full-suite failure remains preserved; deadlines and production behavior were not changed to make the sequential run pass. Subsequent test instructions should explicitly select `--no-parallel` for this full Core gate because tests own their intentional concurrency but independent heavy suites can starve each other's callback guards. Native app integration, CI, committed review and physical evidence remain unverified.

### E-Core lease RED and implementation release

Observer-instrumented snapshot lease RED1 exited1 solely for missing acquirePublication/discard/VideoMotionExportLease APIs; no runtime. All95 frozen inputs matched. Log `/tmp/padel-step2-export-261110/lease-red-1.log`. Director releases only off-tree E-Core implementation of the independently reviewed contract/tests: VideoMotionArchive and OwnerPracticeBundle, plus narrow Store helper only if demonstrated necessary (author currently expects two files), hard2500 total changed lines/two risk domains. Exact-owned cleanup, cancellation, actual retained Store exclusion and transaction-first export must preserve formats, unknown files, owner permissions and C2/v1 guarantees. Live and tested snapshot trees stay unchanged until candidate handoff.


### E-Core candidate and local GREEN

Three-file candidate promoted: Archivebc7c7c4772eb9f312fdf1768a37d2c956428d343fdf4c7a8ed995b510286efd0, Bundleb16e8bcf19fa56aefeb53426a2762d34a4a49e275ec32349d750c0d47d592656, Store84a99019cee7df18001a2e440e434bdb360d6d618cd30a2a0e103754ed8dcfc3.319production changed lines. Original live sources retained in `/tmp/padel-step2-export-261110/live-before-export`.

New export GREEN1 passed10 declarations/20 executions/three suites,7.221s,exit0. Relevant archive/ownership/Store/media/raw/deletion/C2 regressions then passed **85 declarations / 199 executions / 15 suites**,58.015s,exit0. Logs `/tmp/padel-step2-export-261110/green-1.log` and `regression-1.log`. All95 inputs in `261110_Step2_Export_GREEN_Source_v1.0.sha256` matched after each run. Full Core2 before these changes remains historical; this is affected-scope verification, not a second full-package claim.

Independent exact-source review found no blocker: exact pending/final identity and ancestors checked before cleanup, cancellation guards, retained actual Store exclusion, explicit failure-preserving close, cleanup after withdrawal, strict discard identity or verified completed deletion, and corrected transaction-before-notes order. Schema/entry grammar/limits unchanged. App share/native consumers and producer admission remain separate.

## 10 November — E-Core combined native Release verification

Non-Astra orchestration verified the completed native build after the E-Core
export changes. Explicit Xcode 27.0 (27A266a), iOS/watchOS 27 SDKs.
Command: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild build -project PadelStrokeLab.xcodeproj -scheme PadelStrokeLab -configuration Release -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/padel-step2-native-261110/ReleaseDerivedData CODE_SIGNING_ALLOWED=NO`.

Result: exit 0, BUILD SUCCEEDED, both Release-iphonesimulator and
Release-watchsimulator products present in the log. Log retained privately at
`/tmp/padel-step2-export-261110/combined-release-1.log`.
All 151 inputs in `261110_Step2_Export_Native_Release_Source_v1.0.sha256`
match after completion. This establishes compilation of both apps, not app
integration, physical behavior, installation or court readiness.

G0 rechecked: branch `feature/watch-video-motion`; HEAD/upstream/live branch
all `d240f02cf73b15031c8512252329ba1e21216c96`, ahead/behind 0/0.
The pre-existing local candidate remains uncommitted (117 changed entries).
No remote or device action was taken. Store admission and strengthened app
integration tests remain off-tree pending review/baseline.

## 10 November — Store admission A baseline opened

Independent non-Astra review cleared the frozen v0.1 Store admission tests
(`765421d8…`) and archive byte-boundary tests (`57cff1d1…`) for baseline only.
Root promoted those two tests and contract; no production code changed.
97 Core inputs frozen in `261110_Step2_Store_Admission_RED_Source_v1.0.sha256`.
The Store test selection uses explicit Xcode 27, the existing Core scratch path,
`--no-parallel --filter VideoMotionStoreAdmissionTests`; log
`/tmp/padel-step2-store-admission-261110/store-red-1.log`. Result pending.
The separate heavyweight archive-byte selection is not yet run.

Before production release, review requires the post-admission unrelated-retirement
case: an unrelated marker must not consume headroom owed to already-admitted
practice retirements. Astra is preparing a separate regression/amendment; the
v0.1 baseline files remain frozen. This is technical capacity correctness,
separate from the still-pending lifetime deletion-history product decision.

Store A RED1 completed: **6 declarations / 16 executions / 1 suite, 30 issues,
23.607 seconds, exit 1**. All97 frozen Core inputs matched afterward.
Failures demonstrate missing index/root admission preflights. Existing writes
at188 entries and interrupted growth beyond160 also produce directory-entry
limit errors after growth; these failures remain retained for author inspection.
No production change or weakened assertion. The separately reviewed archive
byte-boundary selection is running against the same frozen sources; log
`/tmp/padel-step2-store-admission-261110/archive-byte-boundaries-1.log`.
Disk preflight reported45GiB available; tests serialize one materialized1GiB
archive per case and sparse input media.

Existing archive selected-byte boundaries passed: **1 declaration /3 executions /
1 suite**,17.320seconds,exit0,97 source inputs unchanged. Verified limit−1 and
exact1GiB archives by independent read-back; limit+1 rejected before output.
This confirms the existing byte limit and requires no new quota or source change.

App activation RED1: six reviewed test candidates promoted, 153 inputs frozen
in `261110_Step2_App_Activation_RED_Source_v1.0.sha256`, all match afterward.
Both phone and Watch build-for-testing exited65; no runtime tests executed.
Phone failed on absent new coordinator-factory test seam and dependent enum
inference; Watch compiler failed to produce a diagnostic at VM tests412:89.
Author is isolating that expression before a corrected baseline. Logs/result
bundles retained under `/tmp/padel-step2-app-261110/{phone,watch}-red-1.*`.
No production source changed.

Store A v0.2 amendment and separate4-case unrelated-retirement regression were
independently cleared and promoted for RED.98 Core inputs frozen in
`261110_Step2_Store_Admission_RED_Source_v1.1.sha256`. Existing v0.1 tests frozen.

Store unrelated-retirement RED1 failed compilation on missing `try` at
ownerTestIdentity; no runtime evidence. Astra supplied the exact one-line
correction without assertion change (test SHA cddcbf83…). Corrected RED2
reproduced **1 declaration /4 executions /1 suite,12issues,24.816seconds,exit1**;
all98 inputs in RED v1.2 matched. Failures retained in
`/tmp/padel-step2-store-admission-261110/store-unattributed-red-{1,2}.log`.

Watch app RED2 applied only the independently justified optional-closure
if/else compiler correction (test SHA0f2a23fb…). It now fails only on expected
missing `VideoMotionStore.retainedRecordingEvidence` and
`afterMissingRawContextInspection` seam, exit65, no runtime tests.
All154 inputs in `261110_Step2_App_Activation_RED_Source_v1.1.sha256` matched.
Log/result bundle: `/tmp/padel-step2-app-261110/watch-red-2.*`.

Director ratifies Store A contracts v0.1+v0.2 and releases bounded Astra
implementation in `VideoMotionStore.swift` only, baseline84a99019…; frozen
tests unchanged, <=2500 total changed lines, two risk domains. No app source
release is implied; Store facade waits the Store admission freeze.

A first off-tree Store candidate f53c211f… (+137/−2) was blocked before
promotion by independent review. Exact reservation matching skipped full root
identity validation, despite historical canonical sessions potentially sharing
a practice UUID with incompatible owner/epoch groups. All new retirements
must validate that inventory; reservation credit may bypass only conservative
headroom, never identity validation. Generic root `.pending-UUID` acceptance
also exceeded deletionInventory's supported grammar; unknown root entries must
stay blocked/preserved (media-index pending remains supported). Astra is
correcting both and adding a separate historical-conflict regression.
No live production changes or passing-test claims for the rejected candidate.

Historical-group/root-pending inventory regression RED1 reproduced:
**2 declarations /4 executions /1suite,11issues,0.169seconds,exit1**;
all99 inputs matched REDv1.3. Canonical pre-retirement reads succeeded; missing
rejection publishes a marker and subsequent reads report retired, retained as
expected regression failure. Log `store-inventory-red-1.log` in Store package.
Revised off-tree source cfafda8… remains unpromoted: reviewer additionally found
that a supplied recording-only orphan binding can reveal a conflicting identity
against an existing live practice group after inventory reconstruction. Move
that target-vs-existing-group check before any attribution credit; add a narrow
regression. No live production change yet.

Final orphan-only identity RED1 reproduced **1declaration/3executions/1suite,
9issues,0.169seconds,exit1**;100inputs matched REDv1.4. No implementation
mutation happened before this failing baseline. After independent source
clearance, root promoted Astra Store89675349… (+128/−2lines) only; frozen
tests unchanged. All new retirements validate full root identity/grammar;
existing practice authority check precedes reservation credit. Previous Store
retained privately in `before-store-admission/`;100 inputs frozen in
`261110_Step2_Store_Admission_GREEN_Source_v1.0.sha256`. Verification pending.

App integration authoring release (off-tree only): Director ratifies independently
reviewed app activation contract and corrected executable tests; phone and
Watch expected missing-API baselines are recorded. Astra may author the five
listed production files, Store facade based on source-cleared89675349…;
no admission/source changes from Store A, no UI/export expansion. Frozen app
tests remain699 changed lines/13declarations/32planned cases. Prospective
production<=950lines,total<=2500,two risk domains. Live promotion awaits
Store verification and review of the exact app candidate.

App authoring scope clarification: native Watch app imports PadelCore without
@testable and cannot call the existing internal deletion ingress guard. Director
permits a sixth production path, `RecordingConnectivity.swift`, solely to make
existing `requireRecordingNotDeleted` public (no behavior change). This keeps
the guard in its actual owner rather than adding a misplaced wrapper in Store.
Existing eight-production-path/2500line/two-domain maximum remains. Candidate
is off-tree; B admission later preserves this visibility-only change.

Store A focused GREEN1 passed **10 declarations /27 executions /4 suites**,
zero issues,1022.952seconds,exit0. All100 inputs in GREENv1.0 matched after
completion. Main capacity suite213.705seconds; unrelated-retirement suite
808.545seconds exercises every owed retirement in all4 real boundary cases.
Identity-conflict and unknown-root preservation regressions also passed.
No assertion/deadline relaxation or retry. Log `store-green-1.log` retained.
Affected existing Store/media/archive/deletion/ACK/legacy-lock regressions are
now running against the same100input snapshot; `store-regressions-1.log`.
This is scoped verification, not full-current-Core/app/physical readiness.

Affected Store regressions GREEN1: **86 declarations /12 suites**,315.296seconds,
exit1,one issue. All100 frozeninputs matched. Eleven suites passed; only
`VideoMotionDeletionTests.checkedReservationWithForeignOwnerCannotBeAttributedByPracticeUUIDAlone`
fails at fixture setup's newly prohibited second foreign-owner create for the
same practice. Independent review confirms a historical donor-created fixture
correction is appropriate; production admission will not be relaxed.
Failure retained at `store-regressions-1.log`; no overall pass claim.

A historical compatibility fixture c267265b… was independently reviewed and
promoted (test-only,+21/−2). Focused existing deletion suite passed **9
declarations/17executions**,2.509seconds,exit0;100inputs matched GREENv1.1.
Other11 affected suites remain passing at unchanged production/test identity;
the earlier86declaration/178execution failed run stays recorded. No need to
repeat expensive passed admission tests for this isolated fixture edit.

App candidate f42e29c2… remains BLOCKED on unresolved-used absence and
late sidecar creation after absence inspection. Root made an isolated522-file
diagnostic checkout under `/tmp/padel-step2-app-261110/diagnostic-repo`, applied
only its frozen6files there. Live app code is unchanged. Phone build-for-testing
passed exit0;156inputs in `261110_Step2_App_Diagnostic_Source_v1.0.sha256` matched
against isolated tree. This is compile-only diagnostic evidence for a blocked
candidate, not source clearance; Watch test build is running. New defect tests
are being authored before corrections.

B primitives baseline: promoted only reviewed RecordingNamespaceAdmissionTests
(c4fa69bc…) so real existing producer regressions can run without the separate
connectivity test's missing observer seam masking them.101Coreinputs frozen in
`261110_Step2_Namespace_Admission_RED_Source_v1.0.sha256`; baseline running.

B primitive RED1 reproduced **10declarations/34executions/1suite,43issues**,
42.700seconds,exit1;101inputs matched. Missing capacity/namespace flock
protections reproduce on real writers; notes-lock ordering, transaction order
and failed-ID retention controls pass. Preserved in namespace-primitives-red-1.log.
The second reviewed connectivity test file is now promoted for separate
expected missing-observer compile baseline;102inputs frozen in REDv1.1.
No B production implementation yet.

Blocked app diagnostic Watch build-for-testing also passed exit0,156isolated
inputs unchanged. No runtime or defect-clearance claim. New2declaration/4case
orphan/sidecar-gap tests plus default-nil observation-only seam are under
independent review before an isolated behavioral RED run.

B connectivity RED1 exited1 on the sole expected missing initializer argument
`afterPracticeQueueInspection`, no runtime tests;102inputs matched. Log
namespace-connectivity-red-1.log retained. The primitive behavioral RED is
separate and remains recorded; no B source release yet.

Reviewed app r1 regression tests a5cf0240… plus observation-only service seam
25b08e6e… were applied only to isolated diagnostic tree; original blocked
candidate and live apps remain unchanged.156inputs frozen in App Diagnostic
v1.1. Watch compile/runtime will target WholePracticeLegacyAdmissionReviewRegressionTests
(2declarations/4cases); this is diagnostic RED, not a correction.

App gap RED1: Watch build-for-testing passed; UUID-isolated test host then
ran2declarations/4cases,8issues,0.862seconds,exit65.156isolated inputs matched.
Both orphan.used variants genuinely reproduce the unsafe.absent/raw-queue
behavior (6 assertion issues). Both late-sidecar cases instead abort during
fixture setup with `.conflictingRevision`; these are NOT proof of the intended
race. Author/reviewer are correcting only that setup's revision trajectory,
keeping safety assertions and blocked production behavior unchanged. Logs:
watch-gap-red-build-1.log and watch-gap-red-1.log; xcresults and exact UUID
runner retained privately. No source correction or live app promotion yet.

App gap RED2: independently reviewed fixture-only revision correction
(9e0c0979…; real owner.receive with higher revision and positive acceptance)
compiled and executed. **2declarations/4cases,9 assertion issues,1.071seconds,
exit65**;156isolated inputs matched. Both orphan variants reproduce6issues;
queue and deletion-classification late-sidecar routes reproduce3issues. No
setup/caught error remains. R1 failure remains distinct. Logs/results
watch-gap-red-build-2 and watch-gap-red-2 retained privately.

The correction contract is being reviewed before source release: reuse actual
owner exclusion through correlated rawqueue/delete completion, actualcommit
guard/tombstone proof, and a descriptor-pinned existing-only deletion-ledger
accessor for retained reservation attribution. Director permits eighth path
OwnerPracticeDeletion.swift only for that narrow proof accessor; original A
admission code unchanged. No recursive ingress-lock call is permitted.

Separate source audit confirmed Phone receipt-absence fallback also needs
bounded positive legacy classification for deletion/export. This is not covered
by Watch fixes; E-app tests address export and Phone-specific deletion test
planning is underway. No new UI/acquisition scope is authorized.

Original app activation wiring diagnostic selection passed on isolated blocked
R2 snapshot: phone6declarations/8executions/2suites,15.702seconds,exit0;
Watch7declarations/24executions/2suites,9.546seconds,exit0.156inputs matched.
These prove selected same-owner native-drain/ACK/v1-v2 wiring only; the known
orphan and late-reservation defects remain blocking. Each Watch runtime used
its own UUID-isolated host. Logs/results `{phone,watch}-wiring-diagnostic-1.*`.
The next eight-file correction contract/prospective tests are under independent
review; source remains unreleased and live apps unchanged.

## Step 2 continuation — bounded raw-operation completion prerequisite

G0 reverified branch/HEAD/upstream/live remote d240f02, draft PR5/base unchanged, no checks; Xcode27.0 (27A266a), both27SDKs. Store GREENv1.1 all100 inputs still match. No publication/installation. The current Gate Card replaces its stale current summary while preserving historical sections.

Director splits the larger correction to complete the smallest independent prerequisite first: RecordingConnectivity.queue optional exact local-operation terminal callback only. Independent review cleared contract5fb634e2a15a111b3a7f9a96154c166343de4e06a87bd1e3e178641e4b7d4ff4 and testdca2a9ce6d441f6f9308dcfbed2f139aefd20b441568a96871a9690ceee9cf36 (1declaration/4cases). Astra Extra High authors; root verifies; separate reviewer does not modify files. No larger facade/admission or app source release follows.

Isolated CoreVerification at /tmp/padel-step2-raw-queue-completion-261110 freezes102 inputs. Only excluded live test: RecordingNamespaceConnectivityTests.swift, whose separately retained B missing afterPracticeQueueInspection API prevents current full-Core compilation. This exclusion is explicit scoped verification, not full-Core clearance. Expected missing-completion RED is running against unchanged production cae57f5ca7d435d05f5bdaef762400541303c7f7e7f1ca2cdaf477c261e19391. Frozen test retains real fixture through actual callback, preventing teardown from deleting active writer files on timeout.

Raw completion RED1 failed expected missing API plus fixture no-async semaphore restrictions. Reviewed R2 converts test to synchronous with actual bounded drain callback and fixture ownership (918ec8ef…). Root mistakenly selected R2 baseline-tests during RED2, so that run repeated old fixture bytes; retained as execution error, not clean RED. RED3 explicit path/hash passed fixture compile and failed only missing completion parameter;102inputs matched.

Released/implemented only Connectivity.queue optional completion (+6/-2). Sourcef6619edfb036fc0d2cdbd255cedba13186ad0252ca96a19eb2f8d5c86d04ce04 independently source-cleared. GREEN1 passed17declarations/20executions/4suites,0.793seconds,exit0;102inputs matched. Selection: RecordingRawOperationCompletionTests, RecordingConnectivityTests, RecordingLocalCopiesTests, RecordingArchiveTests. New4cases cover real success, verified early return, archive failure and capacity rejection. Live test promoted; full-Core B missing seam remains explicitly unresolved. Logs under /tmp/padel-step2-raw-queue-completion-261110.

Director releases previously reviewed namespace B to Astra Extra High off-tree, five production files named in contract; preserve new callback. Real primitive RED and separate missing-observer RED already recorded. Ratified compound N+3 and late currentN+2 with future ledger scratch. Hard2500 total lines including554tests; no quota increase or history deletion. One production package active at a time.

Phone existing-path v0.4 baseline build failed only nonexistent OwnerPracticeStore.close calls, exit65;156isolated inputs frozen. Independent review cleared v0.5 fixture-only actual deinit lifetime correction (668c7fd3…); no production fix or behavioral RED yet. Prior v0.1–v0.3 generation/stream/cleanup corrections were reviewed before execution.

Phone legacy deletion RED: independently reviewed v0.5 fixture compiles (build2 exit0); runtime6declarations/16cases/2suites reproduced53assertion issues in6.632seconds,exit65. All156 isolated inputs matched. Positive unassigned legacy deletion passed; actual retained binding/context/reservation/retirement/unknown/busy, synchronous v2 ingress, native creator, pending receipt and delayed creator paths failed the required preservation checks. No fixture setup/throw failure remains. Trailing xcrun simctl lookup failure during runner cleanup is also retained; this does not erase the recorded test results or become a successful execution. Logs/results in /tmp/padel-step2-phone-legacy-deletion-261110/phone-red-{build-,}2.*. Live app source remains unchanged.

E-app frozen executable package independent review identified two test gaps before execution: cached setup.load does not prove the actual worker is free; use a fresh same-worker read and assert authority. Wrapper recreation must prove the same picker remains presented/visible, not identity alone. No tests/source changed or baseline executed. Other inspected native terminal-plus-dismissal ordering, real mixed artifacts/lease/cleanup assertions remain valid candidates; real system Save Copy/Cancel remains separate native UI evidence. Corrections deferred until the current namespace/retained-proof sequence permits E-app.

## 14 December 2026 — shared storage admission

The Mac and GitHub agreed on d240f02 before publishing the approved plan at
6861c30. Earlier temporary candidates were unavailable. The original test build
reproduced the missing afterPracticeQueueInspection argument. The five production
files follow the [storage contract](../architecture/261110_Step2_Namespace_Test_Contract_v0.1.txt).
Local Xcode 27.0 (27A266a), macOS 27, iOS and watchOS 27 SDKs. Swift Testing
was run serially with swift test --package-path Packages/PadelCore --no-parallel
and isolated scratch directories under DerivedData. The source author was
GPT-6.3 Astra. A separate GPT-6.2 Sol reviewer inspected the scoped diff.

| Execution | Outcome |
| --- | --- |
| Initial two builds | The first caught a captured non-Sendable descriptor owner. The second reached signing and failed on Finder metadata in the existing build location. The corrected owner confines descriptor use to the existing serial queue. The new DerivedData directory required no metadata stripping or change to signing. |
| First storage and regression results | 15 tests with 45 cases in 44.244 s, then 119 tests with 236 cases in 347.886 s passed on the initial implementation. These results precede the review fixes. |
| Review reproductions | Five new tests with eight cases failed with 11 issues in 7.005 s. An interrupted upload could strand a full inbox, the raw receipt could precede failed cleanup, and changed bytes, duplicate stages and full verified replays needed stronger checks. |
| First corrections | 83 tests with 176 cases in 12 suites passed in 89.548 s. |
| Interrupted rename recovery | The additional test reproduced one failure at 4094 entries in 3.795 s. The 4095 refusal preserved all bytes. The fix counts the verified existing final under the first lock and checks again at publication. |
| Final candidate | 28 tests with 69 cases in 4 suites passed in 65.905 s, exit 0. Filter RecordingNamespace(Connectivity|Admission)Tests, OwnerPracticeTransferTests and RecordingRawOperationCompletionTests. Source recheck cleared the scoped diff 8bf16a8e. |

[103 source inputs](261214_Storage_Admission_v1.0.sha256) identify this local snapshot.
Previous results are retained against their original code. No current full-suite,
formal committed review, live transfer or device result is implied.

## 14 December 2026 — retained recording evidence

The existing-only read path checks the shared video namespace, its live lease,
the recorded identity and proof of any retirement against both deletion ledgers.
An incomplete, unavailable or contradictory record cannot authorize raw handling.
This inspection creates no Store and makes no change to backup metadata.

Xcode 27.0 (27A266a), local macOS PadelCore Swift tests, serial. The first
build lacked the inspection API. The initial 26 tests and 48 cases passed in
4.307 s. Review identified a renamed reservation, an unwanted recovery sync and
a pending-witness test fixture error. A dedicated rename test failed, then the
27 tests and 49 cases passed in 4.220 s. Lost names with an intact ledger
reproduced one failure, then 28 tests and 50 cases passed in 4.328 s. A further
missing-ledger case failed. The corrected check requires a matching proof for
every retirement marker.

Final [104-input snapshot](261214_Retained_Recording_Proof_v1.0.sha256)
passed 28 tests and 50 cases across six suites in 4.268 s, exit 0. Suites were
VideoMotionRecordingEvidenceTests, VideoMotionStoreTests, VideoMotionDeletionTests,
OwnerPracticeDeletionV2ColdRestartTests, OwnerPracticeDeletionV2ReceiptAckResumeTests
and OwnerPracticeDeletionV2RootWitnessTests. Scoped source review cleared these
changes. Native consumers, operation-time exclusion and final review remain separate.


## 14 December 2026 — paired deletion and raw safeguards

Branch `feature/watch-video-motion`, local candidate over 6861c30. All cases
use synthetic data. No personal recordings, paired-hardware delivery, App Store
release, signing or physical installation was tested here. Logs and result
bundles are private in the checkpoint on the development Mac. Source manifests
identify the successive local snapshots. Earlier counts have been corrected to
exclude the Swift Testing run summary itself from the number of cases.

### Native deletion

The two existing app workers validate the owner and installation epochs before
an incoming request fences recording. Local requests fence immediately. Each
device waits for its own active recording to close before inventory and removal.
The requester applies the peer's full recording list and checks the written
result before reporting both devices cleared. A completed local replay reads
the stored acknowledgment without reopening removal. Explicit v1 bytes remain
on v1. A disconnected fixture distinguishes a missing transport owner from an
offline retained owner.

Xcode 27.0 (27A266a), Debug, standard iPhone and Watch schemes, disposable
O9–O11 simulators on iOS 27 and watchOS 27. Build for testing then test without
building. Disable parallel testing. The Watch run uses a fresh isolated UUID in
a copy of its generated test plan beside the built products. No production
preferences or signing changes.

| Candidate | Execution evidence |
| --- | --- |
| Initial test build | Both exited 65 before execution. Phone lacked the injected capture, clock and polling parameters. Watch lacked the post-inspection barrier. Test seams now require a bound temporary phone fixture or a coherent Watch fixture. |
| First app run | iPhone 23 tests, two issues, 246.006 s. A direct v1 fixture call bypassed the repository bracket and reported unavailable. The failure site did not establish which lease was busy. The withdrawn relaunch test lacked its retained transport owner. Watch 19 tests, four issues, 58.555 s. A 25-byte unrelated outbox file blocked both variants of the denied publication test. |
| Sibling and stage regression | One Core failure in five sibling cases. Both inventory passes preserve only a bare canonical UUID .pslpractice outbox sibling that has 8–43 bytes and no PSL prefix. Recognizable fragments, stages, managed names and ambiguous sizes still block. The five corrected cases passed, but an older test expected a spent incoming stage. That fixture now verifies cleanup before a denied receipt and separately recreates the empty crash stage after rename. The expanded seven-case matrix and related checks passed 14 tests and 44 cases in 79.159 s. |
| [Replay trial](261214_Paired_Deletion_Trial_v1.0.sha256) | Phone 23 tests, 31 cases passed in 184.754 s. Watch 19 tests, one issue, 51.882 s. Start was unavailable at the fixture’s immediate check. A concurrent app-owned poll can occupy the Start slot. The fixture now observes actual availability under its existing bound before pressing Start. Production waits and assertions are unchanged. |
| [Durable status](261214_Paired_Deletion_v1.0.sha256) | Phone 23 tests, 31 cases passed in 190.521 s. Concurrent Watch run failed two background drains in 69.077 s. The same binary isolated passed 19 tests and 42 cases in 28.149 s. The two-second timeout is unchanged. Concurrent runs remain a timing concern. |

### Single-recording operations

The phone test using a retained binding, reservation, open writer, prepared
receipt, pending deletion and genuine legacy data reproduced 20 issues in six
cases in 41.445 s. It demonstrated loss of synthetic originals under the old
fallback. The Core test build also exposed missing operation guards.

Raw operations now acquire the per-recording transaction, exclude a concurrent
receipt publisher, inspect the owner's namespace and block held, uncertain or
mixed capture data. Watch transfer also checks retained recovery evidence on
its own worker. New ownership, video and prepared imports reject deleted IDs.
A late transfer is checked again on activation. The legacy path rechecks absence when it acts on the ID. Durable same-device deletion markers permit
cleanup retries only, with the metadata removed last. Detached directory or
lock identities reject access. No global owner registry was introduced.

| Candidate | Execution evidence |
| --- | --- |
| [Operation trial](261214_Legacy_Admission_Trial_v1.0.sha256) | Core first failed one of 45 tests on an unrelated historical Recordings sibling lacking managed roots. Corrected path preserves it and rejects partial managed roots. 55 tests and 99 cases passed in 78.858 s. Phone 9 tests and 16 cases passed in 29.916 s including all six formerly failing conditions and genuine legacy export. |
| [Operation guards](261214_Operation_Guards_v1.0.sha256) | The new test fixture initially failed to compile because a throwing expression was inside a macro. After separating the read, five new cases reproduced eight failures on cleanup retry, replacement of the lock or directory and offline requeue. After correction, 77 tests and 133 cases in 10 suites passed in 61.465 s. |
| [Recording safety](261214_Recording_Safety_v1.0.sha256) | Both test builds passed. Watch 19 tests and 42 cases passed in 61.478 s. Review found a remaining authorization gap at native send after hashing and prior status emission. A test-first compile reproduced the missing cross-platform resume boundary. |

The Watch test runner logged a trailing simctl lookup diagnostic even on
successful executions. Exit status and Swift test totals are recorded
separately. No device or runner teardown success is inferred from those totals.


### Final transport boundary

[Transport admission](261214_Transport_Admission_v1.0.sha256) passed 93 Core
tests and 180 cases in 11 suites in 156.939 s. The phone run recorded one
unavailable error during the busy-store test in 173.533 s. A direct test
reader and a library refresh could compete for the same exclusive telemetry
lock. The test now routes the comparison through the actual library actor,
still requiring the exact unrelated practice and revision. Both Debug test
builds succeeded. Review identified a last gap after sender state was persisted
but before the file was handed to the framework.

[Final handoff candidate](261214_Paired_Handoff_v1.0.sha256) — the 162
source inputs were hashed and also copied to a verified private checkpoint.
Both app test builds succeeded. Explicit sends and activation share a final
non-suspending decision with deletion admission. No callback, hashing or
ledger publication runs under the ingress lock. A definite refusal restores the
prior matching ledger state. An unknown process interruption remains resumable.
The transport test uses the production decision path with a substitute for WC.
It passed all five activation scenarios including deletion after the transition,
zero handoffs, and identical original ledger bytes. Scoped independent source
review cleared the final handoff correction.

The broad Core run on this candidate exited 1 in 493.495 s, 93 tests and
181 cases in 11 suites. Four five-second observation deadlines expired in
RecordingNamespaceConnectivityTests. They covered a full verified replay, an
interrupted rename at 4094 entries and two late-change cases. The host was
heavily loaded during this run. No causal attribution or relaxed deadline is
assumed. The failed execution remains part of the evidence.

On the same 162-input snapshot, the separately scheduled
RecordingNamespaceConnectivityTests passed 11 tests and 21 cases in 148.112 s,
exit 0, with the original deadlines. Both app host selections passed when
scheduled separately. iPhone passed 31 tests and 46 cases across 5 suites in
230.487 s. Watch passed 19 tests and 42 cases across 3 suites in 46.254 s.
Xcode recorded a simctl lookup diagnostic during Watch teardown. The test
summary and xcodebuild exit were successful. Both builds reported actor
isolation warnings including the Watch environment default arguments. These
are local Debug checks. A full Core run, Release and clean CI remain open.

Reproduction settings for this checkpoint, from the repository root:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift test --package-path Packages/PadelCore --scratch-path "$HOME/Library/Developer/Xcode/DerivedData/PadelMaster-Core-261214" --no-parallel --filter 'RecordingRawOperationCompletionTests|OwnerPracticeStoreTests|VideoMotionStoreTests|RecordingLocalCopiesTests|VideoMotionRecordingEvidenceTests|OwnerPracticeTransferTests|OwnerPracticeDeletionV2ContextSummaryTests|OwnerPracticeDeletionV2ExecutionTests.unknownOutboxSibling|RecordingConnectivityTests|RecordingNamespaceConnectivityTests|OwnerPracticeDeletionV2TransportTests'
```

For app host tests use the project PadelStrokeLab.xcodeproj and
`-parallel-testing-enabled NO`, with a separate derived data directory and
a fresh result bundle per execution. Build for testing with only the scheme's
unit test target. Run test-without-building with these selections.

- PadelStrokeLab, iOS 27 simulator, PadelStrokeLabTests. Select
  WholePracticeAppActivationPhoneTests, WholePracticeActiveMixedPhoneDeletionTests,
  OwnerPracticeDeletionTests, OwnerPracticeReviewTests and RecordingLibraryTests.
- PadelStrokeLab Watch App, watchOS 27 simulator, PadelStrokeLab Watch AppTests.
  On the copied xctestrun, add `--owner-watch-fixture=<fresh UUID>` to the
  Watch test target's CommandLineArguments. Use the copy beside the original
  so its relative paths still resolve. Select WholePracticeAppActivationWatchTests,
  WholePracticeActiveMixedWatchDeletionTests and OwnerPracticeDeletionTests.

The separate scoped source checks do not replace committed-head review.
Keep camera navigation, synchronized replay and physical installation behind
the remaining storage-capacity and combined-export work.

### Checkpoint decision

After the two app runs ended, a separate run of the same eleven Core suites
passed all 93 tests and 181 cases in 108.281 s, exit 0. All 162 source hashes
still matched. No timeout or production behavior was changed between these
runs. This verifies the scoped checkpoint on the Mac. It does not explain
the prior timeouts or establish that the entire app is ready for court use.
The next bounded package is the approved 512-practice lifetime admission limit.
