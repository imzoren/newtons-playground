# Phase 3C dependencies

Phase 3B built the identity layer: teachers, classes, rosters, enrollment, and
server-side attribution. Phase 3C has now built the **reliable sync queue** and
its ingestion route. Nothing is **deployed**, and nothing is **wired to a
device**. This file records what was built, what was deliberately left out, and
what still stands between this and a teacher who can see a class.

Read `sync.md` for the queue design and `phase3b-dependencies.md` for what 3B
decided.

## What Phase 3C built

| # | Item | Status |
|---|---|---|
| 1 | Durable offline-to-online queue, four explicit states | Done — `sync_queue.gd`, `attempt_store.gd` |
| 1 | Local-save status kept separate from server-sync status | Done — `local_status` / `sync_status` |
| 2 | Retry-safe uploads; duplicates never duplicate | Done — idempotent by `attempt_id` |
| 3 | Server bound to an enrolled identity, not a client uid | Done — `/v1/attempts:sync` requires a live credential |
| 4 | Practice Mode kept outside the pipeline | Done — no path exists, and the server refuses it independently |
| 5 | Per-question answers captured in **original bank index** | Done — `_settled` in `quiz_engine.gd` |
| 6 | Backward compatibility with existing local data | Done — records without answers load and are explained, never deleted |
| 7 | Interrupted-request, retry, duplicate, identity, offline tests | Done — 52 app checks, 27 server checks |

## What was deliberately NOT built, and why

**No automatic sync scheduling.** `sync_now()` is called by nothing in the app
except the test harness. Scheduling needs a policy — on launch, on Results, on
resume, or on a timer — and a backoff tuned to how a school network actually
behaves. Guessing here would mean a device on school Wi-Fi retrying on a
schedule nobody has reviewed.

**No sync status UI.** `AttemptStore.sync_state_counts()` and
`SyncQueue.status_line()` answer the question, but nothing renders it. The honest
states exist and are tested; a screen is design work.

**No enrolment screen.** The device credential is currently provisioned out of
band. This is the largest remaining gap for a real classroom: a learner cannot
yet enter a class code, roster reference and PIN from the app, which means
`has_credential()` is false for every real device and `sync_now()` correctly
refuses. The queue is built and correct; it has nothing to talk to yet.

**No Android networking.** `permissions/internet` is still `false` and no APK
was rebuilt, per the phase's boundaries. `SyncQueue` performs no network I/O in
any shipped build.

**No merge by device identifier.** Unchanged from 3B. If a device claims an
identifier that matches another installation, nothing is merged.

## Still blocking, in order

1. **The enrolment screen.** Without it no device is enrolled and nothing can
   upload. Everything else in this phase is downstream of it.
2. **Android networking**, then a real device test. `loopback` HTTP will not
   work on a phone, so a debug build needs a reachable host and a decision about
   `usesCleartextTraffic` that must not ship in a release.
3. **Sync status UI**, so a learner can see "2 results not yet uploaded" and a
   teacher can ask why.
4. **Sync scheduling and backoff**, once there is a real network to measure.
5. **The teacher results read side.** The queue is the last piece of the write
   path; a teacher still cannot see a learner's results at all, which is the
   actual goal.
6. **An audit log of teacher reads.**
7. **RLS has never been executed** against a live Postgres instance.
8. **Privacy work**, blocked on the school rather than on us.

## The data-safety hotfix — the destructive-test hazard, and what was done about it

### What the hazard was

`--runtime-verify` **deleted the developer's own `user://` files while reporting
success.** Specifically:

1. The persistence section armed a guard that *moved* the real files aside, and
   disarmed at the end to move them back. But sections that run **after** it
   (`_verify_official_results_ui`, `_verify_practice_results_ui`) call
   `AttemptStore.clear()` — which **deletes** `attempts.json` — with no guard in
   place. The guard's own `_p2_disarm_guard_named` and `_p2_sweep_artifacts` also
   deleted every path in `_P2_FILES` unconditionally, before and after the
   restore.
2. The run still printed `phase2: the real user files were restored after
   testing` **PASS**.

A guard scoped to one section protects nothing outside that section. That is the
whole lesson.

### What changed

| File | Change |
|---|---|
| `scripts/qa/support/data_guard.gd` | **New.** The single guard mechanism: `arm` / `disarm` / `recover` / `sweep`, all paths parameterised |
| `scripts/core/runtime_verify.gd` | Guard is now armed in `_run` for the **whole run** and disarmed once at the end. The section no longer arms or disarms. `_p2_guarded_names` and `_p2_sweep_artifacts` now delegate to the shared guard |
| `scripts/core/sync_verify.gd` | Its duplicate guard implementation deleted; uses the shared one |
| `scripts/core/attempt_store.gd` | `begin_isolated` / `end_isolated`, honoured by `clear()` and `_do_write()` — the switch `SaveStore` already had |
| `scripts/core/dev_tools.gd` | `AttemptStore` isolation deliberately **not** enabled; documented why |
| `backend/tests/test_data_guard.ps1` | **New.** Isolated verification of the guard in a throwaway project |
| `backend/tests/data_guard_cases.gd` | **New.** The guard's scenarios and synthetic sentinels |

The manifest format is now stated in one place: an **object**, `{"moved": [...]}`
A bare array is rejected rather than silently read as "nothing to restore" —
that exact mismatch is what let a restore run no-op and then delete the
originals.

### The four rules the guard enforces

1. Never delete a file the guard is holding — it is the only copy.
2. Never treat an unreadable manifest as "nothing to restore".
3. A guard directory with files and no manifest is a **stop, not a cleanup**.
4. A crash is recoverable: the manifest is written before any test runs, and
   `arm` repairs a previous crashed run before it starts.

### How to verify it without touching real data

```powershell
powershell -ExecutionPolicy Bypass -File backend\tests\test_data_guard.ps1
```

Godot has no `--user-data-dir` flag, so the suite builds a **throwaway project
with a unique `config/name`**, which gives it its own `user://`. It exercises
normal completion, a failing assertion, a simulated crash, an orphaned guard, a
wrong-shaped manifest, `sweep`, and a missing original — 22 checks — and then
deletes both the temp project and its user directory.

## Still true after the hotfix

`--runtime-verify` and `--sync-verify` were **not run** against the real user
directory during this hotfix, by instruction. The guard's behaviour is covered by
the isolated suite above; the harnesses' own wiring is compile-checked only. See
the implementation report for exactly what was and was not executed.

### Final integration verification

Verified by running the **actual** harnesses in a throwaway copy of the whole
project — all assets, all scenes, all 8 autoloads, `.godot` cache included —
copied to TEMP with a unique `config/name`, so its `user://` resolved to a
throwaway directory. `builds/` and `.git` were excluded from the copy, so the
existing APKs were never read, moved or rewritten.

| Run | Result | Sentinels after |
|---|---|---|
| `--runtime-verify` | 572 passed, 0 failed, exit 0 | all 6 byte-identical |
| `--sync-verify` | 53 passed, 0 failed, exit 0 | all 6 byte-identical |
| Alternating the two, twice more | both green, exit 0 | all 6 byte-identical each time |
| `--sync-verify` with an injected failing check | exit 1, failure reported | all 6 byte-identical |
| `--runtime-verify` aborted mid-run (early exit) | exit 7 | all 6 **held** in the guard, none lost |
| `--sync-verify` aborted mid-run (early exit) | hung, then killed | all 6 **held** in the guard, none lost |
| Recovery run after each abort | green, exit 0 | all 6 **recovered byte-identical** |

Sentinels were synthetic and hash-compared before and after every run, never
by asking the guard whether it believed it had restored correctly.

### Two further defects this verification found

Both were found by *running* the harnesses, and both are fixed:

1. **`sync_verify` rewrote `savegame.json`.** It called
   `SaveStore.end_isolated()`, so `GameState.load_game()` re-serialised the
   file on the way past. The values survived; the bytes did not — `total_xp`
   became `98765.0`. It never needed the real save path: only `AttemptStore`
   does, for the restart-persistence test. `SaveStore` is now left isolated.

2. **`_P3C_FILES` was an incomplete protection list.** It covered only
   `attempts.json*` and `identity.json*`, so `savegame.json`,
   `settings.json` and their backups were outside the guard entirely. A
   protection list scoped to what a test "should" touch is not a protection
   list. It is now the same set `runtime_verify` protects.

A third defect was fixed earlier in the same pass: the legacy
`_p2_arm_guard_named` wrote a **bare-array** manifest while the shared reader
requires an object, so helper guards were reading back an empty list of
originals. It — and the three helpers that read it — now delegate to
`DataGuard`, leaving one manifest writer in the project.

## What remains a limitation

`--runtime-verify` and `--sync-verify` still do real work against a real
`user://` path; they are made safe by the guard, not by being pointed somewhere
else. The harness copy is what makes this *verifiable*. Running either harness
in the real project directory is still only as safe as the guard, so it should
still not be run casually on a machine holding data you care about.

`AttemptStore.begin_isolated` exists but is not wired into `dev_tools.gd`,
because `results: an unsaved result warns the learner` needs to force a real
write failure. That check was left intact rather than weakened to hide a hazard.

## The one thing that must not be forgotten

`POST /v1/attempts:batch` — the Phase 3A route — **still accepts unbound
requests** attributed to a claimed `student_uid`. The new route does not. If a
build ships using the old one, the queue's attribution guarantee is optional and
`student_id` becomes decorative. That route must be closed or credential-gated
before any real deployment. It is deliberately still open here, because Phase 3A's
tests depend on it.