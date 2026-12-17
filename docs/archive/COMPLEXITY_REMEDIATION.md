# Complexity and reliability remediation

**Implementation record · December 17, 2026 · Baseline `6ff7fbf`**

All eleven changes below are implemented. This document retains the approved
steps and their acceptance criteria for the [roadmap](../IMPLEMENTATION_PLAN.md#complexity-and-reliability-remediation).
See [current status](../IMPLEMENTATION_STATUS.md) for verification results and
[operator validation](../OPERATOR_VALIDATION.md) for outstanding hands-on checks.

## Results and remaining costs

| Workload | Before | After |
| --- | --- | --- |
| Queue snapshot validations before dispatch of 50, 100 and 200 unchanged articles | 100, 200, 400 predicted by the original two passes | 50, 100, 200 observed |
| Retirement comparisons for 100, 200 and 400 unrelated episodes | 4,950, 19,900, 79,800 | 0, 0, 0 |
| Entries indexed for 50, 100 and 200 unrelated admission lookups with changing evidence | 2,500, 10,000, 40,000 | At most 100, 200, 400 |
| Median grouping time for those three admission series | 14.4, 57.0, 231.6 ms | 1.1, 3.0, 8.9 ms |
| Median editor initialization plus ten dictionary/error reads at 50, 100, 250 and 500 entries | 20.9, 26.6, 52.9, 96.7 ms | 1.0, 2.7, 6.2, 12.0 ms |

Timing samples used five runs of isolated Swift helpers compiled with `-O`
on the same Mac. Peak resident memory across the admission series was 5.23 MB
before and 5.26 MB after. For the editor it was 22.50 MB before and 8.98 MB
after. The editor used synthetic entries in memory. The admission benchmark
looked up one group per entry, adding evidence after each lookup. Neither
series measures UI rendering, SQLite I/O, network traffic or speech.

The drain still scans membership between completions, so total metadata visits
can remain quadratic. Admission still compares catalog contents and evidence.
A dense group can require examining many related articles. The indexes avoid
repeated parsing, normalization and comparison of unrelated candidates.
All caches are transient. Existing storage formats remain unchanged.

## Goals and sequence

Keep unattended podcast processing responsive as the library grows, make
large Libro jobs predictable, and simplify the code that protects saved work.
The review found two high-priority performance problems, three defects and
six other performance or maintenance issues. The steps below retain the original
sequence and acceptance criteria. For current commands, see [development gates](../DEVELOPMENT.md).

| Phase | Steps | Completion criterion |
| --- | --- | --- |
| 0. Baseline | Establish measurements and expected behavior | Reproducible isolated fixtures and recorded starting counts |
| 1. VoiceRelay queue and publication | 1–3 | Safe launch recovery, bounded planning work and unchanged retirement decisions |
| 2. Libro and document preparation | 4–6 | Early batch feedback, linear queue projections and caption lookup |
| 3. Admission and shared settings | 7–9 | Less repeated grouping and validation, safe settings-only recovery |
| 4. Orchestration and errors | 10–11 | Equivalent fresh and resumed results, explicit fallback decisions |
| 5. Integration | Verify and document | Automated evidence recorded separately from operator acceptance |

Run phase 0 first. Steps 1 and 2 share queue lookups. Step 7 should reuse
the matching rules checked in step 3. Finish the behavior changes before
reorganizing the same code in step 10. Libro and shared settings work can
proceed independently of VoiceRelay. Keep each change independently testable
and reversible, with its tests and any coordinated app/package edits together.

### Constraints throughout

- Follow the [architecture](../ARCHITECTURE.md). Keep MLX in the helper, one
  speech worker per app, API > Libro > podcasts priority, CPU admission,
  cancellation and safe handoff. Keep legacy exclusion and verified resume.
- Preserve original text, mappings, timing, chapters and audio levels. Keep
  source and destination proofs, recovery consent, completed recordings,
  private data, model assets and existing settings intact.
- Keep existing database, manifest, checkpoint, backup and preference formats.
  Prefer local Swift collections and existing SQLite keys. If a persistent
  migration appears necessary, document the evidence and recovery path and
  revisit scope before introducing it.
- Keep app workflows in their owners and reusable behavior in the existing
  shared targets. Add no new service, runtime dependency or workflow framework.

## Phase 0 — Establish a reproducible baseline

1. Record the starting revision, build configuration, toolchain and any
   existing failures. Run the relevant isolated suites before changing each
   owner. Use temporary libraries, generated documents, fake delivery clients
   and synthetic speech. Keep payloads and private paths out of reports.
2. Add focused regression cases beside the owning tests before each fix.
   Reproduce defects with deterministic suspension points or boundary inputs.
   Where reproduction contradicts the review, resolve the discrepancy first.
3. Count work using fixture-local observers or injected test doubles. Count
   actual row decodes, validations and comparisons, including nested calls.
   Keep counters out of production persistence and avoid a global metrics layer.
4. For each size series below, hold item size constant, record before/after
   counts and compare results for the same inputs. Use exact operation counts
   or bounds in tests. Repeat representative optimized runs on the same Mac
   for median time and peak memory. Keep timing out of pass/fail assertions.
   The review's interpreted Swift timings were exploratory.

## Phase 1 — VoiceRelay queue and publication

### 1. P2 defect — Make launch recovery safe across suspension

Owners · [AppModel](../../VoiceRelay/Sources/VoiceRelayApp/VoiceRelayApp.swift),
[SpeechQueue](../../VoiceRelay/Sources/VoiceRelayCore/SpeechQueue.swift) and
[Store](../../VoiceRelay/Sources/VoiceRelayCore/Store.swift).

1. Extend [ProcessingTests](../../VoiceRelay/Tests/VoiceRelayAppTests/ProcessingTests.swift)
   to suspend recovery, remove an earlier row, remove the target, refresh
   the library, or change its state. Include failed and interrupted rows.
2. Snapshot interrupted identities and attempts. In the writer, requeue only
   the same still-interrupted attempt. Exclude active work and preserve the
   separate manual Retry behavior. Introduce a keyed queue lookup here.
3. After each await, check cancellation, shutdown, automation and library
   identity. Resolve the current row by ID before updating it. Refresh from
   storage if the view has moved on. Never retain array positions across awaits.

**Pass when** eligible interrupted jobs resume once, failed jobs stay manual,
removed jobs stay absent and a stale response cannot overwrite a newer row
or start work after Stop.

### 2. P1 performance — Plan unchanged queue entries once per drain

Owners · `SpeechQueue.waitingBatch`, `drainQueue`, `runPipelineArticle`,
claim/finish operations and `NativeStore` in the files above.

1. Count queue and episode decodes, snapshot checks, plan upgrades and full
   reads for 50, 100 and 200 ready entries. Exercise fresh and legacy records.
   Separate queue planning costs from synthesis, recovery and publication.
2. Reuse the initial ready and failed lists. Extend the keyed read to episode
   and snapshot identity checks. Preserve FIFO order, legacy host resolution,
   removed-entry filtering, interrupted-job guards and the single-drain rule.
3. Keep only IDs, relevant version evidence and chunk counts for this drain.
   Refresh lightweight membership for additions, changes and removals.
   Replan affected entries only. Avoid retaining article bodies. A saved hash
   alone cannot prove that the underlying bytes are still valid.
4. After CPU work and again at claim, verify the current row, episode and
   snapshot against the planned input. Discard stale successes and failures.
   Keep actual content verification before use. Leave the next row removable
   until its speech turn. Preserve progress totals, pending admissions,
   cancellation and the separate fixed-batch path.

**Pass when** an unchanged drain plans each article once, has no repeated
full-queue decoding inside a row check and shows linear planning validations.
Account separately for any remaining per-completion membership scans, bounded
by quadratic total row visits. Run [TitleRecoveryTests](../../VoiceRelay/Tests/VoiceRelayCoreTests/TitleRecoveryTests.swift)
and [CoreTests](../../VoiceRelay/Tests/VoiceRelayCoreTests/CoreTests.swift) with
late admission, removal, rename, retry, corrupted bytes and changed snapshots.
Verify survivors keep their order and one bad row cannot stall the rest.

### 3. P1 performance — Index duplicate retirement inside the transaction

Owners · [Store](../../VoiceRelay/Sources/VoiceRelayCore/Store.swift),
[ArticleDuplicates](../../VoiceRelay/Sources/VoiceRelayCore/ArticleDuplicates.swift)
and [Delivery](../../VoiceRelay/Sources/VoiceRelayCore/Delivery.swift).

1. Capture retirement decisions and subsequent feed/delete intent for mixed
   histories. Include unrelated titles, missing hosts, same title on different
   sites, exact-source reprocessing and late-discovered remote predecessors.
2. Build transaction-local candidate lists once by normalized original host
   and title, and separately by original source identity. Reuse current
   normalization and fallback rules. Process successors newest first and
   compare only the appropriate bucket. Preserve ordering within buckets.
3. Keep the writer transaction and all eligibility checks. Require the correct
   destination, confirmed feed membership and matching audio hash. Preserve
   blocked/inactive exclusions, finalization, retry and crash recovery rules.
   Never schedule removal from a previous destination.

**Pass when** 100, 200 and 400 unrelated episodes require linear key creation
and zero unrelated candidate comparisons. Measure heavily duplicated histories
separately. Compare decisions against the baseline in [ArticleDuplicateTests](../../VoiceRelay/Tests/VoiceRelayCoreTests/ArticleDuplicateTests.swift)
and [DeliveryTests](../../VoiceRelay/Tests/VoiceRelayCoreTests/DeliveryTests.swift).
Inject upload, feed and restart failures and verify that old media remains
available until replacement is confirmed.

## Phase 2 — Libro and document preparation

### 4. P2 defect — Reject oversized batches before expensive preparation

1. Give [LibroBatchRecovery](../../swift-packages/Sources/ProcessingPipeline/LibroBatchRecovery.swift)
   one named limit of 1,000 documents. Apply it to fresh requests before
   hashing and retain defensive validation of reopened manifests.
2. In [QueueIntakePolicy](../../Libro/macos/LibroCore/Sources/LibroCore/QueueIntakePolicy.swift)
   and [IntakeModel](../../Libro/macos/Libro/App/IntakeModel.swift), check the
   final selection after Skip or Overwrite and before artwork, recovery or
   generation. Keep larger imports possible. Report the selected count,
   maximum and how to split the work. Keep the queue editable.
3. Extend `QueueIntakePolicyTests` and `LibroBatchRecoveryTests` for 999,
   1,000 and 1,001 eligible documents, a larger selection reduced by Skip,
   all skipped, Cancel and an oversized saved manifest.

**Pass when** valid selections follow the existing workflow. Oversized ones
perform zero recovery proof reads, create no recovery state, mark no individual
jobs failed and leave existing outputs and approval safeguards intact.

### 5. P2 performance — Build Libro queue membership once per projection

1. In `IntakeModel` count set builds and ID visits for 100, 500 and 1,000
   active inputs, including mixed queues with pending and finished work.
2. Capture the active set outside filters. Reuse the displayed-document
   dictionary for membership and index output names once by ID at completion.
   Share stable membership with [DocumentQueueView](../../Libro/macos/Libro/App/DocumentQueueView.swift)
   rows. Prefer local values. If retained, refresh on start, resume and finish.
3. Cover ordering, selection, status icons, new arrivals, skip, retry,
   cancellation and published output names in LibroCore policy/ordering tests.
   Keep live source and destination identity checks in the batch planner.

**Pass when** each projection visits a linear number of documents and active
items, row checks reuse membership and completion performs no per-result scan.
Check main-actor behavior separately during operator acceptance.

### 6. P2 performance — Index captioned PDF pages

1. In [DocumentImages](../../swift-packages/Sources/DocumentProcessing/DocumentImages.swift),
   collect page indices with nonempty caption text in one CPU-admitted pass
   before the PDF loop. Account for any earlier generated captions. Preserve
   the current precedence of narration text over source text.
2. Use set membership for page decisions. Keep cancellation, progress,
   page order, image detection, OCR precedence, origin and outline mappings,
   attempt limits and description-time accounting unchanged.
3. Extend DocumentProcessing tests with image-free, sparsely illustrated,
   authored-caption, blank-caption and mixed documents. Use generated block
   lists for large counts and small PDF fixtures for end-to-end behavior.

**Pass when** caption checks take one block pass plus at most one lookup per
page. Compare 500, 1,000 and 10,000 simulated pages. Verify the same caption
requests and output with injected providers, including disabled/unavailable
paths and cancellation in `PreparationAdmissionTests`.

## Phase 3 — Reading List admission and shared settings

### 7. P2 performance — Reuse duplicate evidence during admission

1. Measure group builds, normalized keys and evidence updates for 50, 100
   and 200 unrelated admissions. Include headline bridges between groups,
   corrected headlines that split a group and changed Reading List membership.
2. In `SpeechQueue.enqueueReadingListSource` and `ArticleDuplicates`, reuse
   URL and title/host lookups for a stable admission sequence. Find the
   connected entries by following shared keys. Update changed evidence and
   remove obsolete associations. Rebuild on incompatible catalog changes.
   Keep the existing full grouping as a test oracle while comparing results.
3. Keep the commit-time catalog check, cancellation, explicit reprocessing,
   offline reuse and winner rules, including the 5% tolerance, recency and
   stable tie-break. Bound cached state to keys and IDs. Release it on
   cancellation, completion or library change.

**Pass when** unrelated admissions avoid a full regroup for every fetch,
key creation grows with entries plus changed evidence, and both algorithms
agree on group membership, winners and inactive IDs. Measure catalog I/O
separately. Keep retirement's stricter matching rules independent of admission.

### 8. P2 performance — Share one validation result per dictionary edit

1. In [PronunciationEditor](../../swift-packages/Sources/PronunciationUI/PronunciationEditor.swift)
   retain one success or failure for the current draft. Update it on edit,
   addition, removal, load, discarded changes and import. Keep the on-disk
   revision distinct from draft identity.
2. Have [PronunciationSettingsView](../../swift-packages/Sources/PronunciationUI/PronunciationSettingsView.swift)
   reuse that result for row availability, preview, status and Save. Preserve
   blank drafts, validation messages, autosave debounce and conflict handling.
   Keep independent validation at the storage boundary.
3. Extend `PronunciationUITests` with invalid-to-valid edits, simultaneous
   saves, changes during a save, reload, import and repeated reads for 50,
   100, 250 and 500 entries.

**Pass when** reading any number of rows performs at most one editor validation
per draft revision. A failed validation cannot leave an older preview enabled
or overwrite a newer saved dictionary.

### 9. P3 defect — Allow settings-only recovery with an unreadable dictionary

1. In [SettingsBackup](../../swift-packages/Sources/PronunciationUI/SettingsBackup.swift)
   validate the entire incoming file independently of local dictionary access.
   Distinguish a missing dictionary from an unreadable one. Represent an
   unavailable local snapshot explicitly and never invent an empty revision.
2. In [SettingsBackupSection](../../swift-packages/Sources/PronunciationUI/SettingsBackupSection.swift)
   offer valid same-app settings with a clear explanation and pronunciation
   replacement disabled. Enforce this in the restore operation too. For a
   cross-app file with no safe action, explain why import cannot proceed.
3. Retain reviewed bytes, busy and draft guards, revision checks, write-before-
   preferences ordering, credential exclusions and current export behavior.
   Extend [SettingsBackupTests](../../swift-packages/Tests/PronunciationUITests/SettingsBackupTests.swift)
   for missing, malformed, oversized, unsupported and concurrently changed
   local files, invalid backups and cancellation.

**Pass when** either app can restore its valid settings while leaving damaged
dictionary bytes untouched. Invalid incoming files change nothing. Both apps
still use **Backup & Restore Settings** and default exports to `~/Downloads`.

## Phase 4 — Orchestration and errors

### 10. P2 maintainability — Separate independently testable responsibilities

Work in the following order. Capture outputs and failure transitions first.
Keep the existing public entry points. Stop extracting when a change merely
relocates branches or requires passing the whole mutable coordinator state.

1. In [FixtureCoordinator.execute](../../VoiceRelay/Sources/VoiceRelayCore/FixtureCoordinator.swift),
   use one operation to consume a verified checkpoint for both new and reused
   chunks. Append assembly artifacts, spoken text and artifact counts together.
   Preserve fresh-only synthesis counts, commit boundaries, suspension, progress
   and pending-task joins. Compare fresh, interrupted and mixed reuse paths.
2. Separate speech execution from artifact finalization where the verified
   results form a natural input. Check chunk order, gaps, chapter timing,
   transcripts, hashes and publication readiness. Inject corrupt checkpoints,
   cancellation, disk failures and restart. Preserve completed recordings.
3. In `Delivery.deliverPending`, isolate reconciliation decisions from network
   operations and durable ledger writes. Keep side effects in visible order.
   Exercise unsafe feeds, blocked IDs, changed destinations, backoff, forced
   retries, second publication and a crash between retirement and ledger save.
4. In [NarrationPlanner.prepare](../../swift-packages/Sources/NarrationCore/NarrationPlanner.swift),
   isolate block projection and join decisions from chunk emission where
   fixtures can compare the outputs. Retain document-wide cue state, source
   ranges, omissions, notes, notices and acoustic fingerprint compatibility.

**Pass when** changing checkpoint accounting requires one implementation and
each extracted decision has focused coverage. Compare externally observable
results and recovery transitions to phase 0. Function length alone is not
an acceptance criterion.

### 11. P3 maintainability — Classify mapping failures by type

1. Trace budget errors in [ProjectionMapping](../../swift-packages/Sources/NarrationCore/ProjectionMapping.swift)
   and its callers. Introduce a private or module-internal error identifying
   mapping or expansion exhaustion. Keep public error behavior compatible.
2. Replace both message substring checks in `NarrationPlanner` with typed
   handling. Permit one retry without optional layout where appropriate.
   Surface mandatory exhaustion, malformed mappings and cancellation directly.
3. Add NarrationCore fixtures for block projection, joined blocks, cue
   composition, boundary counts and failure during the plain retry.

**Pass when** changing diagnostic wording cannot change control flow.
Optional fallback preserves source text and emits its notice once. Mandatory
failures never truncate text, loop or silently drop required transformations.

## Phase 5 — Integration and sign-off

1. From the repository root use the [development gates](../DEVELOPMENT.md).
   Run `bash scripts/check.sh --tier quick --scope voicerelay`, the equivalent
   `--scope libro` or `--scope shared` with relevant test filters for each
   change. Run the affected suites after each phase and `bash scripts/check.sh`
   for the integrated candidate. Investigate regressions against the baseline.
2. Exercise cross-app priority, cancellation, queue recovery and shared
   pronunciation conflicts with synthetic fixtures. Run
   `bash scripts/check.sh --tier release --adhoc --skip-archives` for the
   integrated app changes and any layout or dependency change. Keep installed
   builds untouched. Record configuration and build evidence separately.
3. Record each step's revision, fixture sizes, before/after counts, timing
   context, memory, test results and outstanding risks. Revert or narrow a
   failing change before proceeding with dependent work. Discard transient
   indexes on restart. Recovery must work from existing durable data alone.
4. Update the affected user guides, [architecture](../ARCHITECTURE.md),
   [regression corpus](../REGRESSION_CORPUS.md), [status](../IMPLEMENTATION_STATUS.md)
   and [roadmap](../IMPLEMENTATION_PLAN.md) as changes land. Follow
   [development versioning](../DEVELOPMENT.md#development-versioning) for any
   actual milestone.
5. Use the existing [operator checklist](../OPERATOR_VALIDATION.md) for GUI,
   real-document, listening and live-service acceptance. Relevant areas include
   L04–L08, V04–V09, B01 and CN01–CN04. Record pending acceptance explicitly.
   Archive this plan under the [documentation policy](../DOCUMENTATION.md) once
   the work is complete and current guides cover the resulting behavior.
