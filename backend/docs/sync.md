# Phase 3C — reliable attempt synchronization

How an official attempt gets from a phone with no connection to a server that
verifies it, and what happens when everything goes wrong on the way.

Read `api.md` for the route contract and `security-limitations.md` for what is
still development-only.

## The shape of the problem

An attempt recorded offline is a permanent record of work the learner cannot
re-earn. Every design decision below follows from that:

1. **Record first, upload later.** Recording is synchronous and local. It never
   waits for, and never depends on, a network.
2. **Retry is normal, not exceptional.** A client cannot tell "the server
   committed and the reply was lost" from "the request never arrived". So the
   system is built assuming retries happen constantly.
3. **Never lose an attempt to a bug in this machinery.** A failed sync is a
   status change and a log line. It is never a deletion, and never a reason the
   app stops working.

## What was missing before this phase

`AttemptStore` recorded `correct`, `total`, `pct` and `perfect` — and **no
per-question answers**. The server verifies an attempt *from its answers*
(`verify.py` recomputes the score and rejects any disagreement). So a record
written before Phase 3C was a score no server could check, and every one of them
would have been refused as `QUESTION_SET_INCOMPLETE` forever.

Fixing that required teaching the quiz to capture what was tapped, which is
`QuizEngine._settled`.

### Why answers are ORIGINAL bank indices

The quiz shuffles each question's options (Fisher–Yates, stable per question
id) so no letter is reliably right. The learner taps a **display position**.

The server compares `choice` against `correct_idx` in `data/questions.json` and
has never seen that shuffle. Submitting a display position would therefore be
**scored against the wrong key** — recorded as a confidently wrong answer, not
rejected. `_record_settled` walks `_shuffles[qid]` to translate back to the bank
index, and that mapping is private to the engine, which is why the engine does
the recording rather than the quiz scene.

### A timeout still records an answer

The clock running out has no tile to translate, but the server requires one entry
per question. Leaving it out would make the submission permanently unsyncable and
punish the learner for time.

So a timeout records the **first original option that is not correct**. This is
deliberately visible rather than tidy: the learner did not answer, and the server
will mark it wrong — exactly how the app scored it on screen. What matters is
that the recorded answer is *wrong*, so the server's independent recomputation
agrees with the local score. Had it picked the correct option, the server would
compute a **higher** score than the learner was shown and the record would
contradict itself.

## The two statuses

```
local_status   is the RECORD on this device?      saved
sync_status    does the SERVER have this record?  pending -> syncing -> synced
                                                     \-> failed
```

They were one question before Phase 3C, and a single flag would lie in both
directions: a record durably written offline is not "unsaved", and a synced
record whose local write failed is not safe.

`failed` is **only** for a refusal the server will repeat — a malformed payload,
a revoked credential, a conflicting id. A record that simply could not be
uploaded is never marked `failed`; nothing refused it. That distinction is what
stops the state from meaning two different things at once.

## The four sync states

| State | Meaning |
|---|---|
| `pending` | Recorded locally, not yet offered |
| `syncing` | A request is **in flight right now** |
| `synced` | The server confirmed the row exists |
| `failed` | The server refused it and retrying will not help |

`syncing` is written to disk **before** the request leaves, not after it returns.
That is the entire interrupted-upload story: if the process dies mid-request the
next launch finds `syncing` and knows a request may have been in flight. It
cannot know whether the server committed, so `recover_interrupted()` resets it to
`pending` — the honest state — and it is re-offered. Re-offering is safe
*precisely because* `attempt_id` is idempotent server-side.

## Never mark synced on a guess

The only path to `synced` is an explicit per-record `stored` or `duplicate`.
Never a status code, never "the request didn't error", never a heuristic.

A record the response does not mention at all returns to `pending` with the
reason recorded. Silence is not confirmation — this is what makes a truncated or
proxied response safe.

## Interruption and data loss

| Interruption | What happens |
|---|---|
| App killed mid-upload | Record is `syncing` on disk; next launch resets it to `pending` and re-offers. Retry is idempotent |
| Response lost after the server committed | Same as above; the retry returns `duplicate` and the **original** receipt time |
| Disk full / write fails | `has_unsaved_attempts()` is true; the record is in memory only and the Results screen says so (Phase 2 behaviour, unchanged) |
| Power loss mid-write | `attempts.json.bak` restores the newest durable state (Phase 2 behaviour, unchanged) |
| No network, ever | The record sits `pending` indefinitely and **nothing else is affected** |

No interruption loses an attempt. The one case that cannot be covered is a record
that never reached the disk at all — documented as such by Phase 2 and unchanged
here, because it is a hardware limit rather than a queue bug.

## Identity recovery after a reinstall or a cleared app data

This is the honest answer, and it is worth stating plainly.

**A reinstall or "clear app data" destroys the device credential.** The
credential lives in `user://identity.json` beside the device uid, and both go.
Nothing on the device can recover it. There is no backup copy anywhere.

What happens next:

1. The attempts in `attempts.json` are **also gone** — `user://` is emptied by a
   data clear. A plain reinstall (without clearing data) keeps both.
2. The learner re-enrols with the **same class code, roster reference and PIN**.
   No backup code exists and none is issued.
3. If the old device is still live on the server, the new install is **refused**.
   This is intentional — it is what stops one learner's official history
   transferring to whoever now holds the device.
4. A teacher resolves it with `release-device`, which frees the entry **without
   touching the learner's history**.
5. After release, the new installation is bound to the **same `student_id`**, so
   earlier attempts remain that learner's own.

**The consequence that matters:** a device with no credential cannot upload at
all. `sync_now()` refuses to start and says why, rather than sending a request
that is certain to be refused. Attempts recorded while unenrolled stay
`pending` and are uploaded once the learner enrols.

**What is not yet built:** the enrolment screen that would let a learner perform
step 2. Until it exists, recovery is manual.

## What was deliberately not built

- **No automatic sync scheduling.** `sync_now()` is called by nothing in the app.
  Scheduling it needs a policy (on launch? on Results? on resume?) and a backoff
  that has been reviewed by someone who knows how the school network behaves.
- **No sync status UI.** The states are queryable; nothing renders them yet.
- **No Android networking.** `permissions/internet` is still `false`, no APK was
  rebuilt, and `SyncQueue` performs no network I/O in any shipped build.
- **No merge by device identifier.** If a device claims an identifier that
  matches another installation, nothing is merged. Phase 3B already refused to
  build a reconciliation endpoint for this reason, and nothing here changes it.