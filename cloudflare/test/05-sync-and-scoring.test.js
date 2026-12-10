/**
 * The queued-ingestion route and the scoring/validation rules.
 *
 * Ported from backend/tests/test_26_sync_route.py, test_12_mixed_batch.py,
 * test_02_score_computation.py, test_03_tampered_claims.py, test_04_question_sets.py,
 * test_05_answer_values.py, test_07_empty_sessions.py, test_08_batch.py,
 * test_09_idempotency_and_conflict.py, test_14_practice.py and
 * test_17_malformed.py.
 *
 * NOTE ON WHICH ROUTE THE SHIPPED CLIENT USES: `scripts/core/sync_queue.gd` submits
 * ONE attempt per request to `/v1/attempts:submit`, and test_31 pins that it does
 * NOT call this route. The batch contract is still implemented and tested here,
 * because a queued device is a real thing this server must keep answering.
 */

import test from 'node:test';
import assert from 'node:assert/strict';

import {
  post, get, codeOf, makeTeacher, makeClassWithStudents, enrollStudent, makeWindow,
  authorizeStudent, authorizedSession, attemptFor, questionsFor, LAW_FOR, withDevice,
} from './harness.mjs';

// ---------------------------------------------------------------- sync route

test('the sync route requires a live device credential, uniformly', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);
  const batch = { attempts: [attemptFor(1)] };

  const missing = await post('/v1/attempts:sync', batch);
  assert.equal(missing.status, 401);
  assert.equal(codeOf(missing), 'ENROLLMENT_REQUIRED');
  assert.equal(missing.body.error.detail, 'an enrolled device credential is required');

  const empty = await post('/v1/attempts:sync', batch, {
    headers: withDevice(''),
  });
  assert.equal(empty.status, 401);
  assert.equal(codeOf(empty), 'ENROLLMENT_REQUIRED');

  const unknown = await post('/v1/attempts:sync', batch, {
    headers: withDevice('never-issued'),
  });
  assert.equal(unknown.status, 401);
  assert.equal(codeOf(unknown), 'ENROLLMENT_REQUIRED');
  // The same words the protected route uses, so the two attempt routes refuse
  // an unknown device in exactly the same way.
  assert.equal(unknown.body.error.detail, 'an enrolled device credential is required');
});

test('a released device cannot spend its queue afterwards', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);

  await post(`/v1/classes/${entry.id}/roster/${entry.rosterId}/release-device`, {}, teacher);

  const refused = await post('/v1/attempts:sync', { attempts: [attemptFor(1)] }, student);
  assert.equal(refused.status, 401);
  assert.equal(codeOf(refused), 'ENROLLMENT_REQUIRED');
});

test('the batch envelope reports stored, duplicates and rejected, with the right status', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);

  // Fixed ids, so the second batch really is a retry of the first rather than a
  // fresh set of attempts that happens to look similar.
  // A grant is per assessment and single-use, so two stored records need two
  // grants. The route is grant-bound: the credential proves WHO, the grant
  // proves that a teacher authorised THIS assessment.
  const first = attemptFor(1);
  const second = attemptFor(1);
  const grantA = await authorizeStudent(teacher, student, entry.id, 1);
  const grantB = await authorizeStudent(teacher, student, entry.id, 1);
  first.grant_token = grantA.grant.grant_token;
  second.grant_token = grantB.grant.grant_token;

  const good = await post('/v1/attempts:sync', { attempts: [first, second] }, student);
  assert.equal(good.status, 200);
  assert.equal(good.body.received, 2);
  assert.equal(good.body.stored, 2);
  assert.equal(good.body.duplicates, 0);
  assert.equal(good.body.rejected, 0);
  assert.equal(good.body.acknowledged, 2);

  // The retry of a LOST RESPONSE: the same attempt ids, the same payloads and
  // the same grants. The grants were spent by these attempts, which is the one
  // case in which a spent grant is still usable.
  const again = await post('/v1/attempts:sync', { attempts: [first, second] }, student);
  assert.equal(again.status, 200);
  assert.equal(again.body.duplicates, 2);
  assert.equal(again.body.acknowledged, 2, 'a duplicate IS an acknowledgement');
  assert.equal(
    again.body.results[0].server_received_at,
    good.body.results[0].server_received_at,
    'the ORIGINAL receipt comes back, not a fresh one',
  );

  // Mixed: one good, two rejected.
  //
  // The grant is checked BEFORE the payload, exactly as the protected route
  // does it, so a refusal that used to be reported as a payload problem is
  // now reported as a scope problem. Both are refusals, and the property -
  // nothing is stored - is what this test is for.
  const grantC = await authorizeStudent(teacher, student, entry.id, 1);
  const grantD = await authorizeStudent(teacher, student, entry.id, 1);
  const grantE = await authorizeStudent(teacher, student, entry.id, 1);
  const mixed = await post('/v1/attempts:sync', {
    attempts: [
      { ...attemptFor(1), grant_token: grantC.grant.grant_token },
      { ...attemptFor(1, { session: 5 }), grant_token: grantD.grant.grant_token },
      { ...attemptFor(1, { practice_mode: true }), grant_token: grantE.grant.grant_token },
    ],
  }, student);
  assert.equal(mixed.status, 207, 'a mixed batch is 207, which says nothing on its own');
  assert.equal(mixed.body.received, 3);
  assert.equal(mixed.body.stored, 1);
  assert.equal(mixed.body.rejected, 2);
  assert.equal(mixed.body.acknowledged, 1);
  assert.equal(mixed.body.results[1].code, 'GRANT_SCOPE_MISMATCH');
  assert.equal(mixed.body.results[2].code, 'PRACTICE_PAYLOAD');

  // All bad.
  const grantF = await authorizeStudent(teacher, student, entry.id, 1);
  const grantG = await authorizeStudent(teacher, student, entry.id, 1);
  const allBad = await post('/v1/attempts:sync', {
    attempts: [
      { ...attemptFor(1, { session: 5 }), grant_token: grantF.grant.grant_token },
      { ...attemptFor(1, { practice_mode: true }), grant_token: grantG.grant.grant_token },
    ],
  }, student);
  assert.equal(allBad.status, 422);
  assert.equal(allBad.body.acknowledged, 0);
});

test('a whole-batch rejection stores nothing, and a partial one stores exactly the good ids', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);

  const grantH = await authorizeStudent(teacher, student, entry.id, 1);
  const grantI = await authorizeStudent(teacher, student, entry.id, 1);
  const rejected = await post('/v1/attempts:sync', {
    attempts: [
      { ...attemptFor(1, { session: 8 }), grant_token: grantH.grant.grant_token },
      { ...attemptFor(1, { practice: 'practice' }), grant_token: grantI.grant.grant_token },
    ],
  }, student);
  assert.equal(rejected.status, 422);
  assert.equal(rejected.body.acknowledged, 0);

  const results = await get(`/v1/classes/${entry.id}/results`, teacher);
  assert.equal(results.body.results.length, 0, 'a rejected batch wrote nothing');

  const grantJ = await authorizeStudent(teacher, student, entry.id, 1);
  const grantK = await authorizeStudent(teacher, student, entry.id, 1);
  const partial = await post('/v1/attempts:sync', {
    attempts: [
      { ...attemptFor(1), grant_token: grantJ.grant.grant_token },
      { ...attemptFor(1, { session: 8 }), grant_token: grantK.grant.grant_token },
    ],
  }, student);
  assert.equal(partial.status, 207);
  const stored = await get(`/v1/classes/${entry.id}/results`, teacher);
  assert.equal(stored.body.results.length, 1);
  assert.equal(stored.body.results[0].attempt_id, partial.body.results[0].attempt_id);
});

test('the batch envelope validates its own shape', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);

  const cases = [
    [{}, 'MISSING_FIELD', 422],
    [{ attempts: 'nope' }, 'MISSING_FIELD', 422],
    [{ attempts: [] }, 'EMPTY_BATCH', 422],
  ];
  for (const [body, expected, status] of cases) {
    const response = await post('/v1/attempts:sync', body, student);
    assert.equal(response.status, status, JSON.stringify(body));
    assert.equal(codeOf(response), expected, JSON.stringify(body));
  }

  const tooMany = await post('/v1/attempts:sync', {
    attempts: Array.from({ length: 51 }, () => attemptFor(1)),
  }, student);
  assert.equal(tooMany.status, 422);
  assert.equal(codeOf(tooMany), 'BATCH_TOO_LARGE');

  // Fifty is the boundary and must be accepted as a SHAPE. The records in
  // it carry no grant, so they are refused - but not for their number.
  const exactlyFifty = await post('/v1/attempts:sync', {
    attempts: Array.from({ length: 50 }, () => attemptFor(1)),
  }, student);
  assert.notEqual(codeOf(exactlyFifty), 'BATCH_TOO_LARGE', 'fifty is allowed');
});

test('a malformed record is rejected without discarding the rest of the batch', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);

  const grantL = await authorizeStudent(teacher, student, entry.id, 1);
  const grantM = await authorizeStudent(teacher, student, entry.id, 1);
  const response = await post('/v1/attempts:sync', {
    attempts: [
      { ...attemptFor(1), grant_token: grantL.grant.grant_token },
      'not-an-object',
      { session: 1, law_id: 'first', answers: [] },
      { ...attemptFor(1), grant_token: grantM.grant.grant_token },
    ],
  }, student);

  assert.equal(response.status, 207);
  assert.equal(response.body.stored, 2);
  assert.equal(response.body.rejected, 2);
  assert.equal(response.body.results[1].code, 'NOT_AN_OBJECT');
  assert.equal(response.body.results[2].code, 'INVALID_ATTEMPT_ID');
  // A record with no usable id is reported against an empty id, not against a
  // neighbouring record's.
  assert.equal(response.body.results[1].attempt_id, '');
});

// ------------------------------------------------------------------- scoring

test('the score is recomputed from the bank, never taken from the client', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  // One installation, four assessments. An enrolment is per installation and a
  // grant is per assessment, so this is the shape a real learner produces.
  const student = await enrollStudent(entry);

  const expected = [];
  for (const [sessionNo, wrong] of [[1, 0], [2, 3], [3, 7], [4, 10]]) {
    const { grant } = await authorizeStudent(teacher, student, entry.id, sessionNo);
    const response = await post('/v1/attempts:submit', {
      grant_token: grant.grant_token,
      attempt: attemptFor(sessionNo, { wrong }),
    }, student);
    assert.equal(response.body.results[0].status, 'stored', `session ${sessionNo}`);
    expected.push({ sessionNo, correct: questionsFor(sessionNo).length - wrong });
  }

  const results = await get(`/v1/classes/${entry.id}/results`, teacher);
  assert.equal(results.body.results.length, 4);
  for (const { sessionNo, correct } of expected) {
    const row = results.body.results.find((r) => r.session_no === sessionNo);
    assert.equal(row.correct_count, correct, `session ${sessionNo}`);
    assert.equal(row.total_count, questionsFor(sessionNo).length);
    assert.equal(row.pct, Math.round((correct * 100) / questionsFor(sessionNo).length));
    assert.equal(row.perfect, correct === questionsFor(sessionNo).length ? 1 : 0);
    assert.equal(row.law_id, LAW_FOR[sessionNo]);
  }
});

test('an answer set that is not exactly the session bank is rejected', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);
  const { grant } = await authorizeStudent(teacher, student, entry.id, 1);

  const cases = [
    ['a missing question', (a) => ({ ...a, answers: a.answers.slice(1) }), 'QUESTION_SET_INCOMPLETE'],
    // Re-sending the first question alongside the rest. Note this is an
    // ELEVEN-answer set, not a reordering: a permutation is still a valid set.
    ['a duplicated question', (a) => ({ ...a, answers: [...a.answers, a.answers[0]] }), 'QUESTION_ID_DUPLICATE'],
    ['an unknown question', (a) => ({ ...a, answers: [{ qid: 's1q999', choice: 0 }, ...a.answers.slice(1)] }), 'QUESTION_ID_UNKNOWN'],
    ['no answers at all', (a) => ({ ...a, answers: [] }), 'MISSING_FIELD'],
    ['a fractional choice', (a) => ({ ...a, answers: [{ ...a.answers[0], choice: 1.5 }, ...a.answers.slice(1)] }), 'ANSWER_VALUE_INVALID'],
    ['a string choice', (a) => ({ ...a, answers: [{ ...a.answers[0], choice: '1' }, ...a.answers.slice(1)] }), 'ANSWER_VALUE_INVALID'],
    ['a boolean choice', (a) => ({ ...a, answers: [{ ...a.answers[0], choice: true }, ...a.answers.slice(1)] }), 'ANSWER_VALUE_INVALID'],
    ['a negative choice', (a) => ({ ...a, answers: [{ ...a.answers[0], choice: -1 }, ...a.answers.slice(1)] }), 'ANSWER_VALUE_INVALID'],
    ['a choice past the end', (a) => ({ ...a, answers: [{ ...a.answers[0], choice: 99 }, ...a.answers.slice(1)] }), 'ANSWER_VALUE_INVALID'],
  ];

  // The SAME grant throughout, which is itself part of the assertion: a rejected
  // attempt does not spend the grant, so a learner can fix the problem and try
  // again without re-authorizing.
  for (const [label, mutate, expected] of cases) {
    const attempt = mutate(attemptFor(1));
    const response = await post('/v1/attempts:submit', {
      grant_token: grant.grant_token,
      attempt,
    }, student);
    assert.equal(response.body.results[0].status, 'rejected', label);
    assert.equal(response.body.results[0].code, expected, `${label}: ${response.raw}`);
  }

  // ...and the grant still works once the payload is right.
  const fixed = await post('/v1/attempts:submit', {
    grant_token: grant.grant_token,
    attempt: attemptFor(1),
  }, student);
  assert.equal(fixed.body.results[0].status, 'stored', 'the grant was spent by a rejection');
});

test('an empty content session can never be assessed', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);

  // A session with no questions can never have a window, so it can never
  // have a grant, so an attempt for it is refused before it is even scored.
  const grant = await authorizeStudent(teacher, student, entry.id, 1);
  for (const sessionNo of [5, 8]) {
    const response = await post('/v1/attempts:sync', {
      attempts: [
        {
          ...attemptFor(1, { session: sessionNo, law_id: 'second' }),
          grant_token: grant.grant.grant_token,
        },
      ],
    }, student);
    assert.equal(response.status, 422);
    assert.equal(response.body.stored, 0);
    assert.equal(response.body.results[0].code, 'GRANT_SCOPE_MISMATCH');
  }
});

test('the wrong law for a session is rejected, not silently re-keyed', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);

  // The grant is checked before the payload, and the grant carries the law
  // its window belongs to, so a claim of the wrong law is refused by the
  // scope check. The property - a wrong law is never silently re-keyed - is
  // unchanged.
  for (const [sessionNo, wrongLaw] of [[1, 'second'], [1, 'third'], [3, 'first'], [7, 'second']]) {
    const grant = await authorizeStudent(teacher, student, entry.id, sessionNo);
    const response = await post('/v1/attempts:sync', {
      attempts: [
        { ...attemptFor(sessionNo), law_id: wrongLaw, grant_token: grant.grant.grant_token },
      ],
    }, student);
    assert.equal(response.body.results[0].code, 'GRANT_SCOPE_MISMATCH', `session ${sessionNo} as ${wrongLaw}`);
    assert.equal(response.body.stored, 0, `session ${sessionNo} as ${wrongLaw}`);
  }

  const grant = await authorizeStudent(teacher, student, entry.id, 1);
  const invented = await post('/v1/attempts:sync', {
    attempts: [{ ...attemptFor(1), law_id: 'fourth', grant_token: grant.grant.grant_token }],
  }, student);
  assert.equal(invented.body.results[0].code, 'GRANT_SCOPE_MISMATCH');
  assert.equal(invented.body.stored, 0);
});

test('anything shaped like Practice is refused before a score is computed', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);

  const markers = [
    { practice: true },
    { practice_mode: true },
    { is_practice: true },
    { kind: 'practice' },
    { mode: 'practise' },
    { practice: 'yes' },
    { law_id: 'mixed' },
    { law_id: 'practice' },
    { law_id: 'any' },
  ];
  // The markers that change the LAW are refused by the grant's scope check
  // before the payload is ever looked at; the ones that only claim practice
  // are refused by the payload check. Neither is stored.
  for (const marker of markers) {
    const grant = await authorizeStudent(teacher, student, entry.id, 1);
    const response = await post('/v1/attempts:sync', {
      attempts: [{ ...attemptFor(1), ...marker, grant_token: grant.grant.grant_token }],
    }, student);
    assert.equal(response.body.stored, 0, JSON.stringify(marker));
    assert.ok(
      ['PRACTICE_PAYLOAD', 'GRANT_SCOPE_MISMATCH'].includes(response.body.results[0].code),
      `${JSON.stringify(marker)} -> ${response.body.results[0].code}`,
    );
  }

  // The client's explicit `practice_mode: false` is fine - the shipped queue
  // asserts it rather than omitting it.
  const grant = await authorizeStudent(teacher, student, entry.id, 1);
  const explicit = await post('/v1/attempts:sync', {
    attempts: [{ ...attemptFor(1), grant_token: grant.grant.grant_token }],
  }, student);
  assert.equal(explicit.body.results[0].status, 'stored');
});

test('a missing or unassessable session is refused, and nothing is scored', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);
  const grant = await authorizeStudent(teacher, student, entry.id, 1);

  const noSession = await post('/v1/attempts:sync', {
    attempts: [
      {
        attempt_id: 'no-session', law_id: 'first', answers: [],
        grant_token: grant.grant.grant_token,
      },
    ],
  }, student);
  assert.equal(noSession.body.results[0].code, 'MISSING_FIELD');

  // A session that does not exist is refused. The grant is checked before the
  // payload, so the refusal names the scope rather than the session - the
  // property that matters is that a bogus session never scores.
  for (const session of [0, 9, -1]) {
    const response = await post('/v1/attempts:sync', {
      attempts: [
        {
          ...attemptFor(1, { session }),
          grant_token: grant.grant.grant_token,
        },
      ],
    }, student);
    assert.equal(response.body.stored, 0, `session ${session}`);
    assert.ok(
      ['UNKNOWN_SESSION', 'GRANT_SCOPE_MISMATCH', 'GRANT_NOT_USABLE']
        .includes(response.body.results[0].code),
      `session ${session} -> ${response.body.results[0].code}`,
    );
  }

  const notANumber = await post('/v1/attempts:sync', {
    attempts: [
      {
        ...attemptFor(1, { session: 'first' }),
        grant_token: grant.grant.grant_token,
      },
    ],
  }, student);
  assert.equal(notANumber.body.stored, 0);
  assert.ok(
    ['MISSING_FIELD', 'GRANT_SCOPE_MISMATCH'].includes(
      notANumber.body.results[0].code,
    ),
    `a non-numeric session -> ${notANumber.body.results[0].code}`,
  );
});

test('a claim that is not a number is refused, and the route says how', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);
  const { grant } = await authorizeStudent(teacher, student, entry.id, 1);
  const badClaims = { correct: 'nine', total: 10, pct: 90, perfect: 0 };

  // The batch route reports per record, so one bad record cannot discard the rest
  // of a queue.
  const grantBatch = await authorizeStudent(teacher, student, entry.id, 1);
  const grantBatch2 = await authorizeStudent(teacher, student, entry.id, 1);
  const batched = await post('/v1/attempts:sync', {
    attempts: [
      { ...attemptFor(1, { claims: badClaims }), grant_token: grantBatch.grant.grant_token },
      { ...attemptFor(1), grant_token: grantBatch2.grant.grant_token },
    ],
  }, student);
  assert.equal(batched.status, 207);
  assert.equal(batched.body.results[0].code, 'CLAIMS_DISAGREE');
  assert.equal(batched.body.results[0].detail, 'a submitted score claim is not a number');
  assert.equal(batched.body.results[1].status, 'stored', 'the good record was discarded');

  // The single-attempt route parses outside its per-record envelope, so the same
  // problem is a whole-request refusal. Both are 422 CLAIMS_DISAGREE; only the
  // shape differs, and the shape is what the client branches on.
  const single = await post('/v1/attempts:submit', {
    grant_token: grant.grant_token,
    attempt: attemptFor(1, { claims: badClaims }),
  }, student);
  assert.equal(single.status, 422);
  assert.equal(codeOf(single), 'CLAIMS_DISAGREE');
  assert.equal(single.body.error.detail, 'a submitted score claim is not a number');
});

test('the semantic hash ignores provenance and submission order', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const { student, grant } = await authorizedSession(teacher, entry, 1);
  assert.ok(grant.grant_token);

  const attemptId = attemptFor(1).attempt_id;
  const original = attemptFor(1, { attemptId });
  const first = await post('/v1/attempts:submit', {
    grant_token: grant.grant_token,
    attempt: original,
  }, student);
  assert.equal(first.body.results[0].status, 'stored');
  const receipt = first.body.results[0].server_received_at;

  // The same attempt, with the answers reversed, a different client clock, a
  // different app version, and a different declared handle. Nothing that is not
  // CONTENT may change whether this is a retry.
  const second = await authorizeStudent(teacher, student, entry.id, 1);
  const reordered = attemptFor(1, { attemptId });
  reordered.answers = [...reordered.answers].reverse();
  reordered.client_taken_at_ms = 1999999999999;
  reordered.app_version = '9.9.9-different';
  reordered.student_uid = 's-something-else-entirely';

  const retry = await post('/v1/attempts:submit', {
    grant_token: second.grant.grant_token,
    attempt: reordered,
  }, student);
  assert.equal(retry.status, 200, retry.raw);
  assert.equal(retry.body.results[0].status, 'duplicate');
  assert.equal(retry.body.results[0].server_received_at, receipt);
});

test('a changed claim is a conflict, not a duplicate', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const { student, grant } = await authorizedSession(teacher, entry, 1);
  assert.ok(grant.grant_token);

  const attemptId = attemptFor(1).attempt_id;
  const first = await post('/v1/attempts:submit', {
    grant_token: grant.grant_token,
    attempt: attemptFor(1, { attemptId }),
  }, student);
  assert.equal(first.body.results[0].status, 'stored');

  const second = await authorizeStudent(teacher, student, entry.id, 1);
  const changed = attemptFor(1, { attemptId, claims: { correct: 9, total: 10, pct: 90, perfect: 0 } });
  const conflict = await post('/v1/attempts:submit', {
    grant_token: second.grant.grant_token,
    attempt: changed,
  }, student);
  // The claim differs, so the payload hash differs, so this is a conflict even
  // though the answers are the same. A client's reported figures changing
  // between two submissions of the same attempt is worth surfacing.
  assert.equal(conflict.status, 409);
  assert.equal(codeOf(conflict), 'ATTEMPT_ID_CONFLICT');
});

test('an attempt id is bounded and must be a non-blank string', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);

  const grantId = await authorizeStudent(teacher, student, entry.id, 1);
  const tooLong = await post('/v1/attempts:sync', {
    attempts: [
      { ...attemptFor(1), attempt_id: 'x'.repeat(257), grant_token: grantId.grant.grant_token },
    ],
  }, student);
  assert.equal(tooLong.body.results[0].code, 'INVALID_ATTEMPT_ID');

  for (const attemptId of ['', '   ', 12345, null]) {
    const response = await post('/v1/attempts:sync', {
      attempts: [
        { ...attemptFor(1), attempt_id: attemptId, grant_token: grantId.grant.grant_token },
      ],
    }, student);
    assert.equal(response.body.results[0].code, 'INVALID_ATTEMPT_ID', JSON.stringify(attemptId));
  }

  // Exactly at the limit is fine.
  const grantId2 = await authorizeStudent(teacher, student, entry.id, 1);
  const atLimit = await post('/v1/attempts:sync', {
    attempts: [
      { ...attemptFor(1), attempt_id: 'x'.repeat(256), grant_token: grantId2.grant.grant_token },
    ],
  }, student);
  assert.equal(atLimit.body.results[0].status, 'stored');
});