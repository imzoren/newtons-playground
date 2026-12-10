/**
 * The `not_scored` policy for withheld assessment items (DEC-08 / PO-05 Option A).
 *
 * ## THE DEFECT THIS GUARDS
 *
 * `s8q20` is defective in the approved source: it keys `2500 N`, while the
 * stem's own physics gives a = (10,000 - 2,500)/2,500 = 3 m/s^2 and a hitch
 * tension of T = 500 x 3 = 1500 N. No listed option is 1,500 N. The official
 * key, options and stem are approved source material and are unchanged here.
 *
 * The device has always withheld the item (the shared overlay marks it
 * `under_review`; the quiz awards no point and shows the correct physics), so
 * a learner could be shown 19/20 = 95% while the server recorded 20/20 =
 * 100% + perfect. Migration 0012 adds `assessment_questions.not_scored` and
 * the server now withholds the item the same way the device does.
 *
 * ## THE POLICY, EXACTLY
 *
 *   1. the item stays in the bank and in the question set: Session 8 still
 *      holds 20 questions and the client still submits 20 answers;
 *   2. `total_count` stays 20 - the denominator never moves;
 *   3. `not_scored` items are excluded from `correct_count`, so Session 8
 *      tops out at 19/20 = 95%;
 *   4. `perfect` is `correct == total`, so Session 8 can NEVER be perfect
 *      while the defective item is in its denominator, and every other
 *      session stays perfectly achievable;
 *   5. the learner's answer is still recorded, range-checked and reviewed -
 *      rendered as "not counted", never as a miss, and no option is shown as
 *      "correct" for the item, because Educ has not ruled on the key.
 *
 * The flag's source of truth is `data/educ_overlay/corrections.json`
 * (`under_review: true`), which the seed generator reads and which the app
 * reads for the same decision on the device.
 */

import test from 'node:test';
import assert from 'node:assert/strict';

import {
  post, get, codeOf, makeTeacher, makeClassWithStudent, enrollStudent,
  authorizeStudent, attemptFor, questionsFor,
} from './harness.mjs';

const S8Q20 = 's8q20';

/** Session 8's answers with `s8q20` answered at `choice`, everything else right. */
function sessionEightAttempt(choice, overrides = {}) {
  const base = attemptFor(8);
  const answers = base.answers.map((a) => (
    a.qid === S8Q20 ? { qid: a.qid, choice } : a
  ));
  return { ...base, answers, ...overrides };
}

test('the official key on the withheld item scores 19/20 - not 20/20', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);
  const student = await enrollStudent(klass);

  // Every answer correct, INCLUDING the official key on the defective item.
  // Before the policy this was the one attempt that diverged: the device
  // showed 19/20 while the server said 20/20, perfect.
  const attempt = sessionEightAttempt(2); // s8q20's official key is index 2
  const recorded = await post('/v1/attempts:record', { attempt }, student);
  assert.equal(recorded.status, 200, recorded.raw);

  const results = await get(`/v1/classes/${klass.id}/results`, teacher);
  const row = results.body.results[0];
  assert.equal(row.total_count, 20, 'the denominator must stay at the full set');
  assert.equal(row.correct_count, 19, 'the withheld item must not be credited');
  assert.equal(row.pct, 95);
  assert.equal(row.perfect, 0, 'Session 8 must not be perfect with a withheld item');
});

test('a wrong answer on the withheld item scores exactly the same 19/20', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);
  const student = await enrollStudent(klass);

  // The property that makes the item SCORE-FREE: choosing the key and
  // choosing anything else produce identical scores. Nothing about the
  // learner's answer can move the number.
  const attempt = sessionEightAttempt(3); // any non-key option
  const recorded = await post('/v1/attempts:record', { attempt }, student);
  assert.equal(recorded.status, 200, recorded.raw);

  const results = await get(`/v1/classes/${klass.id}/results`, teacher);
  const row = results.body.results[0];
  assert.equal(row.total_count, 20);
  assert.equal(row.correct_count, 19, 'a withheld item cannot deduct either');
  assert.equal(row.pct, 95);
  assert.equal(row.perfect, 0);
});

test('a retry of a withheld-item attempt converges on the same row', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);
  const student = await enrollStudent(klass);

  const attempt = sessionEightAttempt(2);
  const first = await post('/v1/attempts:record', { attempt }, student);
  assert.equal(first.status, 200, first.raw);

  // A lost-response retry: same id, same payload. One row, the ORIGINAL
  // receipt, the same withheld score - never a second attempt and never a
  // recomputed-from-a-different-bank score.
  const retry = await post('/v1/attempts:record', { attempt }, student);
  assert.equal(retry.status, 200, retry.raw);
  assert.equal(retry.body.results[0].status, 'duplicate');
  assert.equal(retry.body.results[0].server_received_at,
    first.body.results[0].server_received_at);

  const results = await get(`/v1/classes/${klass.id}/results`, teacher);
  assert.equal(results.body.results.length, 1, 'a retry must not duplicate the row');
  const row = results.body.results[0];
  assert.equal(row.correct_count, 19);
  assert.equal(row.perfect, 0);
});

test('a perfect score is still reachable in a session with no withheld item', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);
  const student = await enrollStudent(klass);

  // Session 1 has no withheld item: 20 of 20 must still be 100% and perfect.
  // The policy removes one Session 8 ceiling, not the meaning of perfection.
  const attempt = attemptFor(1); // every answer correct by construction
  const recorded = await post('/v1/attempts:record', { attempt }, student);
  assert.equal(recorded.status, 200, recorded.raw);

  const results = await get(`/v1/classes/${klass.id}/results`, teacher);
  const row = results.body.results[0];
  assert.equal(row.total_count, 20);
  assert.equal(row.correct_count, 20);
  assert.equal(row.pct, 100);
  assert.equal(row.perfect, 1);
});

test('a client claiming the pre-policy 20/20 is rejected, not corrected', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);
  const student = await enrollStudent(klass);

  // The old client behaviour, replayed: it computed 20/20 locally from the
  // official key and SENT the claim. The server must refuse the disagreement
  // rather than silently accept a score the withheld item cannot produce.
  //
  // The refusal is NOT an error envelope: a batch route answers 422 when
  // every attempt in it was rejected, and the per-attempt reason travels in
  // `results[0]`. Both halves are asserted, because "422 with an empty body"
  // would also satisfy a status-only check while telling the teacher nothing.
  const attempt = sessionEightAttempt(2, {
    claims: { correct: 20, total: 20, pct: 100, perfect: 1 },
  });
  const refused = await post('/v1/attempts:record', { attempt }, student);
  assert.equal(refused.status, 422, refused.raw);
  assert.equal(refused.body.stored, 0, 'nothing may be stored on a refusal');
  assert.equal(refused.body.rejected, 1);
  assert.equal(refused.body.results[0].code, 'CLAIMS_DISAGREE');
  // The detail names every field that disagreed, so a developer can see that
  // it is the WITHHELD ITEM that moved all three numbers.
  assert.match(refused.body.results[0].detail, /correct 20 != 19/);
  assert.match(refused.body.results[0].detail, /pct 100 != 95/);
  assert.match(refused.body.results[0].detail, /perfect 1 != 0/);

  const results = await get(`/v1/classes/${klass.id}/results`, teacher);
  assert.equal(results.body.results.length, 0, 'nothing may be stored on a refusal');
});

test('the grant path the shipped client uses stores the same withheld score, retry-safe', async () => {
  // `scripts/core/sync_queue.gd` submits official classroom attempts to
  // `/v1/attempts:submit` with a single-use grant - NOT to `:record`. The
  // policy must hold identically on that route, including the lost-response
  // retry that spends the grant a second time in the one case the server
  // allows it.
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);
  const student = await enrollStudent(klass);
  const grant = await authorizeStudent(teacher, student, klass.id, 8);

  const attempt = sessionEightAttempt(2);
  // This route takes ONE attempt per request - the exact shape
  // `scripts/core/sync_queue.gd` sends - and answers with a batch envelope.
  // The grant travels at the body level on this route, not on the attempt.
  const stored = await post('/v1/attempts:submit', {
    grant_token: grant.grant.grant_token,
    attempt,
  }, student);
  assert.equal(stored.status, 200, stored.raw);
  assert.equal(stored.body.stored, 1);
  assert.equal(stored.body.results[0].status, 'stored');

  // The retry of a lost response: same id, same payload, same grant - the
  // one case in which a spent grant is still usable. One row, the ORIGINAL
  // receipt, the same withheld score. No second reward, no recomputation
  // from a different bank, no contradictory number.
  const retry = await post('/v1/attempts:submit', {
    grant_token: grant.grant.grant_token,
    attempt,
  }, student);
  assert.equal(retry.status, 200, retry.raw);
  assert.equal(retry.body.duplicates, 1);
  assert.equal(retry.body.results[0].status, 'duplicate');
  assert.equal(retry.body.results[0].server_received_at,
    stored.body.results[0].server_received_at);

  // The score the teacher reads is the withheld one, identical to the
  // grantless path: 19/20, 95%, not perfect - and still one row.
  const results = await get(`/v1/classes/${klass.id}/results`, teacher);
  assert.equal(results.body.results.length, 1, 'a retry must not duplicate the row');
  const row = results.body.results[0];
  assert.equal(row.total_count, 20);
  assert.equal(row.correct_count, 19);
  assert.equal(row.pct, 95);
  assert.equal(row.perfect, 0);
});

test('the attempt review marks the withheld item as not counted, not as a miss', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);
  const student = await enrollStudent(klass);

  const attempt = sessionEightAttempt(2);
  const recorded = await post('/v1/attempts:record', { attempt }, student);
  assert.equal(recorded.status, 200, recorded.raw);

  const detail = await get(
    `/v1/classes/${klass.id}/results/${attempt.attempt_id}`, teacher,
  );
  assert.equal(detail.status, 200, detail.raw);
  const a = detail.body.attempt;

  // The score a teacher reads is the withheld one: 19/20, 95%, not perfect.
  assert.equal(a.score_label, '19/20');
  assert.equal(a.pct, 95);
  assert.equal(a.perfect, false);

  // The withheld item is counted as "not correct" for the totals, and is
  // named separately so the dashboard can break it out of "missed".
  assert.equal(a.not_scored_count, 1);
  assert.equal(a.missed_count, 1);

  const withheld = (a.questions || []).find((q) => q.qid === S8Q20);
  assert.ok(withheld, 'the withheld item must still appear in the review');
  assert.equal(withheld.not_scored, true);
  assert.equal(withheld.is_correct, false);
  assert.equal(withheld.selected_idx, 2, "the learner's answer is still recorded");

  const normal = (a.questions || []).find((q) => q.qid !== S8Q20);
  assert.equal(normal.not_scored, false, 'only the flagged item is withheld');
  assert.equal(a.questions.length, 20, 'the review still lists the full paper');
});
