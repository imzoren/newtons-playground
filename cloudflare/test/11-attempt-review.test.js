/**
 * ONE PAPER, READ PROPERLY.
 *
 * A teacher can open any official result and see the attempt: who took it, which
 * fixed lesson it belongs to, the server's own score as a raw count, and every
 * question with the option the learner picked, the option that was right, whether
 * it matched, and the module's explanation.
 *
 * Two things are being guarded here that a review page can get wrong in ways a
 * teacher would never notice:
 *
 *   1. READING SOMETHING ELSE'S PAPER. The attempt id is the CLIENT's own string,
 *      so it can be guessed or copied. Every row is reached through the class and
 *      its owner, and a teacher who does not own the class gets the same NOT_FOUND
 *      an id that never existed gets.
 *
 *   2. FILLING IN A GAP. The bank did not carry question text until migration
 *      0011. An attempt whose wording is not there must be shown honestly - the
 *      stored indices and the verdict are still real and still shown, and the page
 *      says the words are unavailable rather than inventing them. A review that
 *      quietly makes up a question is worse than one that admits it cannot show it.
 */

import test from 'node:test';
import assert from 'node:assert/strict';

import { server, get, post, codeOf, withDevice, makeTeacher, attemptFor, questionsFor } from './harness.mjs';

const HOUR = 3_600_000;

/** A class with one open session and one attempt already submitted into it. */
async function gradedAttempt(teacher, sessionNo, { wrong = 3 } = {}) {
  const created = await post('/v1/classes', { display_name: 'Physics 9' }, teacher);
  assert.equal(created.status, 201, created.raw);
  const classId = created.body.class.id;
  const window = await post(`/v1/classes/${classId}/classroom-sessions`, {
    label: 'Period 3',
    content_session_no: sessionNo,
    opens_at: new Date(Date.now() - 60_000).toISOString(),
    closes_at: new Date(Date.now() + HOUR).toISOString(),
  }, teacher);
  assert.equal(window.status, 201, window.raw);
  const pin = window.body.classroom_session.pin;

  const entered = await post('/v1/assessments/enter', {
    content_session_no: sessionNo,
    pin,
    device_uid: `dev-review-${classId}`,
    display_name: 'Ana Reyes',
    grade: '9',
    section: 'St. Lucia',
    app_version: '1.1',
  });
  assert.equal(entered.status, 201, entered.raw);

  const attempt = attemptFor(sessionNo, { wrong, attempt_id: `review-${classId}` });
  const submitted = await post('/v1/attempts:submit', {
    grant_token: entered.body.grant.grant_token,
    attempt,
  }, { headers: withDevice(entered.body.credential) });
  assert.equal(submitted.status, 200, submitted.raw);
  assert.equal(submitted.body.stored, 1, submitted.raw);
  return { classId, attemptId: attempt.attempt_id, wrong, sessionNo };
}

test('a teacher reads one attempt: the score as a count, and every question', async () => {
  const teacher = await makeTeacher();
  const graded = await gradedAttempt(teacher, 2, { wrong: 3 });

  const detail = await get(
    `/v1/classes/${graded.classId}/results/${graded.attemptId}`, teacher,
  );
  assert.equal(detail.status, 200, detail.raw);
  const a = detail.body.attempt;

  // Who, where, and which lesson - from the roster the student actually joined.
  assert.equal(a.student_name, 'Ana Reyes');
  assert.equal(a.student_grade, '9');
  assert.equal(a.student_section, 'St. Lucia');
  assert.equal(a.class_id, graded.classId);
  assert.equal(a.law_id, 'first');
  assert.equal(a.session_no, 2);

  // The raw score, not a percentage that hides how many questions there were.
  // The graded attempt is session 2's: however many official questions the
  // current app bank holds for session 2 (20 since the 2026-12-06 bank
  // reconciliation), three missed.
  const totalQuestions = questionsFor(2).length;
  assert.equal(a.total_count, totalQuestions);
  assert.equal(a.correct_count, totalQuestions - 3, 'the server recomputed the score from the bank');
  assert.equal(a.pct, Math.round(((totalQuestions - 3) / totalQuestions) * 100));
  assert.equal(a.score_label, `${totalQuestions - 3}/${totalQuestions}`);
  assert.equal(a.missed_count, 3);

  // Every question, in order, with the words the learner was shown.
  assert.equal(a.questions.length, totalQuestions);
  assert.equal(a.question_count, totalQuestions);
  assert.equal(a.text_available, true);
  for (const q of a.questions) {
    assert.ok(q.prompt && q.prompt.length > 0, `no question text for ${q.qid}`);
    assert.ok(Array.isArray(q.options) && q.options.length === q.option_count);
    assert.ok(q.selected_text, `no text for what ${q.qid} was answered with`);
    assert.ok(q.correct_text, `no text for the right answer to ${q.qid}`);
    assert.equal(q.selected_text, q.options[q.selected_idx],
      'the chosen option text does not line up with the chosen index');
    assert.equal(q.correct_text, q.options[q.correct_idx],
      'the correct option text does not line up with the correct index');
    // The verdict is the stored one, not a comparison the page invents.
    assert.equal(q.is_correct, q.selected_idx === q.correct_idx);
    assert.ok(q.explanation && q.explanation.length > 0, `no explanation for ${q.qid}`);
  }

  // Exactly three wrong, and they are marked.
  const missed = a.questions.filter((q) => !q.is_correct);
  assert.equal(missed.length, 3);
  assert.ok(missed.every((q) => q.selected_idx !== q.correct_idx));
});

test("an app cannot dictate the score, and cannot submit one that disagrees", async () => {
  const teacher = await makeTeacher();
  const created = await post('/v1/classes', { display_name: 'Physics 9' }, teacher);
  const classId = created.body.class.id;
  const window = await post(`/v1/classes/${classId}/classroom-sessions`, {
    label: 'Period 3',
    content_session_no: 1,
    opens_at: new Date(Date.now() - 60_000).toISOString(),
    closes_at: new Date(Date.now() + HOUR).toISOString(),
  }, teacher);
  const entered = await post('/v1/assessments/enter', {
    content_session_no: 1,
    pin: window.body.classroom_session.pin,
    device_uid: 'dev-claim-review',
    display_name: 'Ana Reyes',
    grade: '9',
    section: 'St. Lucia',
    app_version: '1.1',
  });

  // An app that gets everything wrong and claims 10/10. The server scores the
  // answers itself, finds the claim disagrees, and rejects THAT ITEM in the batch
  // - so nothing is stored, and no later screen has anything to misread. A claim
  // can therefore never become an official result, in the table or in a review.
  const attempt = attemptFor(1, {
    wrong: 10,
    attempt_id: `review-claim-${classId}`,
    claims: { correct: 10, total: 10, pct: 100, perfect: 1 },
  });
  const submitted = await post('/v1/attempts:submit', {
    grant_token: entered.body.grant.grant_token,
    attempt,
  }, { headers: withDevice(entered.body.credential) });
  assert.equal(submitted.body.results[0].code, 'CLAIMS_DISAGREE', submitted.raw);

  const rows = await get(`/v1/classes/${classId}/results`, teacher);
  assert.equal(rows.body.results.length, 0, 'a rejected claim reached the results table');

  const detail = await get(`/v1/classes/${classId}/results/${attempt.attempt_id}`, teacher);
  assert.equal(detail.status, 404, 'a rejected claim is reviewable');
});

test('an attempt with no wording in the bank is shown honestly, not invented', async () => {
  const teacher = await makeTeacher();
  const graded = await gradedAttempt(teacher, 1, { wrong: 1 });

  // A question written before migration 0011: the index and the verdict are real,
  // the words are not there. This is the state an older attempt is in, and the
  // review must survive it without losing the other nine questions.
  const started = await server();
  // Only the WORDING goes missing, which is the state a pre-0011 attempt's
  // question is in: the bank stored indices and nothing else. The rationale
  // stays, so the page has something to show and must not invent the rest.
  await started.database
    .prepare('UPDATE assessment_questions SET prompt_en = NULL, options_en = NULL'
      + " WHERE version = 'v1-verified' AND qid = 's1q2'")
    .run();

  const detail = await get(
    `/v1/classes/${graded.classId}/results/${graded.attemptId}`, teacher,
  );
  assert.equal(detail.status, 200, detail.raw);
  const a = detail.body.attempt;

  assert.equal(a.questions.length, 20, 'one wordless question lost the rest');
  assert.equal(a.text_available, false, 'the page would imply everything was shown');
  assert.equal(a.missed_count, 1);

  const wordless = a.questions.find((q) => q.qid === 's1q2');
  assert.equal(wordless.review_available, false);
  assert.equal(wordless.prompt, null);
  assert.equal(wordless.options, null);
  assert.equal(wordless.selected_text, null);
  // The rationale is still shown - only the wording of the question and its
  // options is missing, which is exactly what the page has to work around.
  assert.ok(wordless.explanation && wordless.explanation.length > 0);
  // The stored record is still there and still shown.
  assert.equal(typeof wordless.selected_idx, 'number');
  assert.equal(typeof wordless.correct_idx, 'number');
  assert.equal(wordless.is_correct, wordless.selected_idx === wordless.correct_idx);

  const intact = a.questions.filter((q) => q.qid !== 's1q2');
  assert.ok(intact.every((q) => q.review_available),
    'a question that HAS wording stopped being reviewable');
});

test("nobody else's paper is readable, and a wrong id says nothing", async () => {
  const teacher = await makeTeacher();
  const stranger = await makeTeacher();
  const graded = await gradedAttempt(teacher, 3, { wrong: 2 });

  const mine = await get(`/v1/classes/${graded.classId}/results/${graded.attemptId}`, teacher);
  assert.equal(mine.status, 200);

  // Another teacher: the same answer an id that never existed gets, so the route
  // cannot be used to learn that an attempt id exists.
  const theirs = await get(`/v1/classes/${graded.classId}/results/${graded.attemptId}`, stranger);
  assert.equal(theirs.status, 404);
  const absent = await get(`/v1/classes/${graded.classId}/results/never-existed`, teacher);
  assert.equal(absent.status, 404);
  assert.equal(codeOf(theirs), codeOf(absent),
    'a foreign attempt must not be distinguishable from a missing one');

  // Their own class does not become a window onto someone else's class id.
  const ownClass = await post('/v1/classes', { display_name: 'Stranger' }, stranger);
  const viaTheirs = await get(
    `/v1/classes/${ownClass.body.class.id}/results/${graded.attemptId}`, stranger,
  );
  assert.equal(viaTheirs.status, 404);
});

test('a review never carries a PIN, a credential or a grant', async () => {
  const teacher = await makeTeacher();
  const graded = await gradedAttempt(teacher, 1, { wrong: 0 });

  const detail = await get(
    `/v1/classes/${graded.classId}/results/${graded.attemptId}`, teacher,
  );
  const raw = JSON.stringify(detail.body).toLowerCase();
  for (const forbidden of ['pin', 'credential', 'grant_token', 'password', 'hash', 'device_uid']) {
    assert.equal(raw.includes(`"${forbidden}"`), false, `the review leaked ${forbidden}`);
  }
  assert.equal(detail.body.attempt.perfect, true, 'a 10/10 attempt');
});
