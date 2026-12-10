/**
 * The durable sink.
 *
 * Ported from `backend/app/store.py`. One method does the serious work:
 * `register`. It is the only path by which an attempt can become official, and it
 * is written so that the three impossible-to-let-happen cases are impossible:
 *
 *   - two records for one attempt_id   -> the UNIQUE constraint, enforced by D1
 *   - a score without its answers      -> both in one atomic batch
 *   - a half-written attempt           -> the batch rolls back on any failure
 *
 * ## HOW THE TRANSACTION WAS REBUILT FOR D1
 *
 * The Python version opens `BEGIN IMMEDIATE`, spends the grant, inserts the
 * attempt, inserts ten answers, and commits. `consume()` is a conditional UPDATE
 * that only matches a row whose `consumed_at IS NULL`, so two submissions racing
 * on one grant produce exactly one match; the loser raises and its insert is
 * rolled back with it.
 *
 * D1 has no interactive transactions. The atomic unit is `db.batch()`, so the
 * same three things are done in one batch, in this order:
 *
 *   1. INSERT the attempt, but only `WHERE EXISTS` a grant that is either
 *      unconsumed or was consumed BY THIS ATTEMPT. The guard IS the concurrency
 *      check - the insert writes zero rows when the grant was already spent by a
 *      different attempt, which is then reported as GRANT_NOT_USABLE with
 *      nothing written.
 *   2. INSERT the answers, resolving `attempt_pk` through a subquery on
 *      `attempt_id`. This is what lets ten dependent rows live in the same batch
 *      as the parent without knowing its autoincrement id in advance.
 *   3. UPDATE the grant to consumed, `WHERE consumed_at IS NULL`.
 *
 * Order matters: the guarded insert runs BEFORE the consume, so it observes the
 * pre-consume state of the grant. Inside one transaction both statements see the
 * same snapshot and agree, which is the whole argument.
 *
 * A unique-constraint failure anywhere in the batch aborts and rolls back the
 * entire batch - so a concurrent writer that beat us to this attempt_id cannot
 * leave a burned grant behind. That case is then re-read and answered as
 * duplicate or conflict, exactly as the Python `sqlite3.IntegrityError` handler
 * did.
 */

import * as errors from './errors.js';
import * as db from './db.js';
import { nowIso } from './pysem.js';
import { recordDuplicate, recordRejected, recordStored } from './records.js';

function existingAttempt(env, attemptId) {
  return db.first(
    env,
    'SELECT id, payload_hash, server_received_at, student_uid, student_id'
      + ' FROM official_attempts WHERE attempt_id = ?',
    attemptId,
  );
}

/**
 * Report an already-stored attempt BEFORE the new payload is validated.
 *
 * Deliberately the first thing a submission meets. An attempt id that is already
 * in the store means someone is trying to write an official record again, and
 * that is worth saying whether or not the new payload is otherwise valid.
 *
 * `studentId` is the student the caller's CREDENTIAL is bound to. When given, the
 * stored attempt is only reported as a duplicate to the student whose grant
 * actually paid for it - which is why the lookup is on the GRANT's student_id
 * and not the attempt's own `student_uid`: that column holds the identifier the
 * CLIENT declared, and on this route two different students legitimately send
 * the same one, so comparing it proves nothing.
 *
 * The grant is deliberately still not checked for VALIDITY here. That is what
 * lets a learner who never saw the response get their original receipt back
 * after the grant has been spent or expired. Being able to re-read your own
 * receipt is the feature; being able to read someone else's is the bug, and only
 * the second one is guarded.
 */
export async function resolveExisting(
  env,
  attemptId,
  payloadHash,
  studentId = null,
  { grantless = false } = {},
) {
  const existing = await existingAttempt(env, attemptId);
  if (existing === null) return null;
  if (existing.payload_hash !== payloadHash) {
    // A different payload wearing the same id is a conflict. The stored row is
    // left exactly as it is - an official record is never rewritten by a later
    // submission.
    throw new errors.ApiError(
      errors.ATTEMPT_ID_CONFLICT,
      'attempt_id already recorded with a different payload',
    );
  }
  if (studentId !== null) {
    let owner = await db.first(
      env,
      'SELECT student_id FROM assessment_grants WHERE consumed_attempt_id = ?',
      attemptId,
    );
    // A PIN-free attempt has no grant to name its owner, so ownership comes from
    // the stored attempt's own server-resolved `student_id`. Only the record
    // route asks for this; the protected route keeps its grant-based answer.
    if (owner === null && grantless) owner = { student_id: existing.student_id };
    if (owner === null || Number(owner.student_id) !== Number(studentId)) {
      // Refused in the same words as any other unusable grant, so this cannot be
      // used to probe which attempt ids exist.
      throw new errors.ApiError(errors.GRANT_NOT_USABLE, 'that assessment grant is not valid');
    }
  }
  return recordDuplicate(attemptId, existing.server_received_at);
}

/**
 * Store one verified attempt, or report duplicate/conflict.
 *
 * Throws ApiError only for a conflict: everything else is reported in the
 * returned per-record result, because a batch must be allowed to succeed
 * partially.
 *
 * `studentId` is the roster-linked student resolved server-side from the device
 * credential. It is NEVER read from the request.
 *
 * `grant` is the assessment grant, when the attempt came through a protected
 * route. When present it is SPENT HERE, inside the same atomic batch and
 * immediately after the guarded insert, which is the only place that makes
 * "single use" true:
 *
 *  - spend and insert are one atomic unit, so a grant can never be burned by a
 *    submission that then fails to store;
 *  - a stored attempt can never exist whose grant was left unspent;
 *  - a grant is therefore spent at most once, by at most one attempt, and never
 *    by an attempt that was not stored.
 */
export async function registerAttempt(env, verified, {
  studentUid,
  deviceUid,
  appVersion,
  clientTakenAtMs,
  assessmentVersion,
  payloadHash,
  claims,
  studentId = null,
  grant = null,
  xpEarned = null,
  now,
}) {
  const attemptId = verified.attempt_id;
  const stamp = now ?? nowIso();

  const existing = await existingAttempt(env, attemptId);
  if (existing !== null) {
    if (existing.payload_hash !== payloadHash) {
      throw new errors.ApiError(
        errors.ATTEMPT_ID_CONFLICT,
        'attempt_id already recorded with a different payload',
      );
    }
    return recordDuplicate(attemptId, existing.server_received_at);
  }

  // ## THE FOUR ENRICHMENT COLUMNS (migration 0013)
  //
  // `activity_type` is FIXED to 'progress_check'. V1 synchronizes official
  // Progress Checks only; practice, challenge and simulation are device-local
  // by decision, so a payload cannot choose this value - a client that sends
  // `activity_type: 'simulation'` gets a Progress Check row, because that is
  // what the row IS.
  //
  // `xp_earned` is the device's own award, recorded as advisory metadata. It is
  // never a score, never ranked, and NULL when the client sent none.
  //
  // `attempt_number` is the 1-based ordinal within (student, law, session),
  // computed HERE - a client-supplied number would be a claim about order, and
  // the server is the only party that knows the true order.
  //
  // `completion_status` is 'completed': V1 records finished runs only. The
  // 'abandoned' value exists for a later phase, not for this one.
  const columns = [
    'attempt_id', 'student_uid', 'device_uid', 'law_id', 'session_no',
    'correct_count', 'total_count', 'pct', 'perfect',
    'assessment_version', 'client_taken_at_ms', 'app_version',
    'payload_hash', 'claim_correct', 'claim_total', 'claim_pct',
    'claim_perfect', 'student_id', 'server_received_at',
    'activity_type', 'xp_earned', 'attempt_number', 'completion_status',
  ];
  const values = [
    attemptId,
    studentUid ?? null,
    deviceUid ?? null,
    verified.law_id,
    verified.session_no,
    verified.correct_count,
    verified.total_count,
    verified.pct,
    verified.perfect,
    assessmentVersion,
    clientTakenAtMs ?? null,
    appVersion ?? null,
    payloadHash,
    claims === null || claims === undefined ? null : claims.correct,
    claims === null || claims === undefined ? null : claims.total,
    claims === null || claims === undefined ? null : claims.pct,
    claims === null || claims === undefined ? null : claims.perfect,
    studentId,
    stamp,
    'progress_check',
    xpEarned ?? null,
    null, // replaced by the ordinal subquery below
    'completed',
  ];

  // The ordinal is a SUBQUERY in the same statement that inserts the row, so
  // the count and the write cannot disagree with each other. It is placed at
  // the attempt_number position, and its three parameters are bound there.
  const attemptIdx = columns.indexOf('attempt_number');
  const ordinalSql = '(SELECT COUNT(*) FROM official_attempts o2'
    + ' WHERE o2.student_id = ? AND o2.law_id = ? AND o2.session_no = ?) + 1';
  const selectExprs = values.map((_, i) => (i === attemptIdx ? ordinalSql : '?'));
  const selectParams = [
    ...values.slice(0, attemptIdx),
    studentId, verified.law_id, verified.session_no,
    ...values.slice(attemptIdx + 1),
  ];

  let statements;
  if (grant !== null) {
    statements = [
      // 1. The guarded parent insert. See the module header for why the guard is
      //    `consumed_at IS NULL OR consumed_attempt_id = ?`.
      db.stmt(
        env,
        `INSERT INTO official_attempts (${columns.join(', ')})
         SELECT ${selectExprs.join(', ')}
         WHERE EXISTS (
           SELECT 1 FROM assessment_grants
           WHERE id = ? AND student_id = ? AND device_id = ?
             AND (consumed_at IS NULL OR consumed_attempt_id = ?)
         )`,
        [...selectParams, grant.id, Number(grant.student_id), Number(grant.device_id), attemptId],
      ),
    ];
    // 2. The answers, in the same batch, resolving the parent by attempt_id.
    //    The answers are written with the score, so a score can never outlive its
    //    evidence.
    for (const answer of verified.answers) {
      statements.push(db.stmt(
        env,
        'INSERT INTO official_attempt_answers'
          + ' (attempt_pk, qid, q_index, selected_idx, is_correct)'
          + ' SELECT id, ?, ?, ?, ? FROM official_attempts WHERE attempt_id = ?',
        [answer.qid, answer.q_index, answer.selected_idx, answer.is_correct, attemptId],
      ));
    }
    // 3. Spend the grant. A no-op when it was already consumed by THIS attempt,
    //    which is exactly the lost-response retry.
    statements.push(db.stmt(
      env,
      'UPDATE assessment_grants SET consumed_at = ?, consumed_attempt_id = ?'
        + ' WHERE id = ? AND consumed_at IS NULL',
      [stamp, attemptId, grant.id],
    ));
  } else {
    statements = [
      db.stmt(
        env,
        `INSERT INTO official_attempts (${columns.join(', ')})
         SELECT ${selectExprs.join(', ')}`,
        selectParams,
      ),
    ];
    for (const answer of verified.answers) {
      statements.push(db.stmt(
        env,
        'INSERT INTO official_attempt_answers'
          + ' (attempt_pk, qid, q_index, selected_idx, is_correct)'
          + ' SELECT id, ?, ?, ?, ? FROM official_attempts WHERE attempt_id = ?',
        [answer.qid, answer.q_index, answer.selected_idx, answer.is_correct, attemptId],
      ));
    }
  }

  let insertChanges;
  try {
    const results = await db.batch(env, statements);
    insertChanges = db.changesOf(results[0]);
  } catch (error) {
    // Either a concurrent writer stored this attempt first, or a constraint
    // rejected ours. Re-read: if it is there now, the concurrent case applies and
    // the hash decides duplicate vs conflict; otherwise our row was the invalid
    // one and is reported as a rejection rather than crashing the batch.
    if (!db.isConstraintError(error)) throw error;
    const after = await existingAttempt(env, attemptId);
    if (after !== null) {
      if (after.payload_hash !== payloadHash) {
        throw new errors.ApiError(
          errors.ATTEMPT_ID_CONFLICT,
          'attempt_id already recorded with a different payload',
        );
      }
      return recordDuplicate(attemptId, after.server_received_at);
    }
    return recordRejected(attemptId, errors.INTERNAL, 'the attempt could not be recorded');
  }

  if (grant !== null && insertChanges === 0) {
    // The guard found no usable grant. Nothing was written - the batch inserted
    // zero rows for the attempt and its answers, and the consume matched nothing
    // either.
    throw new errors.ApiError(
      errors.GRANT_NOT_USABLE,
      'that assessment grant has already been used',
    );
  }

  const row = await existingAttempt(env, attemptId);
  return recordStored(attemptId, row.server_received_at);
}

function _stableStringify(value) {
  if (value === null || typeof value !== 'object') return JSON.stringify(value);
  if (Array.isArray(value)) return '[' + value.map(_stableStringify).join(',') + ']';
  const keys = Object.keys(value).sort();
  return '{' + keys.map((k) => JSON.stringify(k) + ':' + _stableStringify(value[k])).join(',') + '}';
}

async function _laHash(payload) {
  const bytes = new TextEncoder().encode(_stableStringify(payload));
  const digest = await crypto.subtle.digest('SHA-256', bytes);
  return Array.from(new Uint8Array(digest)).map((b) => b.toString(16).padStart(2, '0')).join('');
}

/** Separate Learning Activity Performance. Does NOT touch official_attempts.
 *  Compatible with staging schema (activity_id, scoring, score/max_score/percentage, details). */
export async function registerLearningActivity(env, parsed, { studentUid, deviceUid, appVersion, studentId, profileLocalId, now, classId, deviceId }) {
  const attemptId = parsed.attempt_id;
  const stamp = now ?? nowIso();
  const completedMs = parsed.completed_at_ms ?? parsed.client_taken_at_ms ?? null;
  const notScored = parsed.not_scored ? 1 : 0;
  const scoreEarned = notScored ? null : parsed.score_earned;
  const maxScore = notScored ? null : parsed.max_score;
  const pct = notScored ? null : Math.round((Number(scoreEarned) / Number(maxScore)) * 100);
  const correctCount = notScored ? null : parsed.correct_count;
  const incorrectCount = notScored ? null : parsed.incorrect_count;
  const scoring = notScored ? 'completion_only' : 'scored';
  const details = JSON.stringify({
    ...(parsed.metadata && typeof parsed.metadata === 'object' ? parsed.metadata : {}),
    correct_count: correctCount,
    incorrect_count: incorrectCount,
    xp_earned: parsed.xp_earned ?? null,
    profile_local_id: profileLocalId ?? parsed.profile_local_id ?? null,
    started_at_ms: parsed.started_at_ms ?? null,
    completion_status: parsed.completion_status || 'completed',
    not_scored: Boolean(parsed.not_scored),
  });
  const hash = await _laHash({
    attempt_id: attemptId,
    law_id: parsed.law_id,
    session_no: parsed.session_no,
    activity_name: parsed.activity_name,
    activity_type: parsed.activity_type,
    not_scored: notScored,
    score_earned: scoreEarned,
    max_score: maxScore,
    correct_count: correctCount,
    incorrect_count: incorrectCount,
    completion_status: parsed.completion_status,
    started_at_ms: parsed.started_at_ms,
    completed_at_ms: completedMs,
    metadata: parsed.metadata,
  });

  const existing = await db.first(env, 'SELECT payload_hash, server_received_at FROM learning_activity_attempts WHERE activity_id = ?', attemptId);
  if (existing !== null) {
    if (existing.payload_hash !== hash) {
      throw new errors.ApiError(errors.ATTEMPT_ID_CONFLICT, 'attempt_id already recorded with a different payload');
    }
    return recordDuplicate(attemptId, existing.server_received_at);
  }

  try {
    await db.run(env,
      `INSERT INTO learning_activity_attempts (
         activity_id, student_id, student_uid, class_id, device_id, device_uid,
         law_id, session_no, activity_type, activity_name, scoring,
         score, max_score, percentage, points, max_points,
         completed, completed_at_ms, client_taken_at_ms,
         server_received_at, app_version, sync_status, payload_hash, details
       ) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
      attemptId, studentId ?? null, studentUid ?? null, classId ?? null, deviceId ?? null, deviceUid ?? null,
      parsed.law_id, parsed.session_no, parsed.activity_type, parsed.activity_name, scoring,
      scoreEarned, maxScore, pct, scoreEarned, maxScore,
      (parsed.completion_status || 'completed') === 'completed' ? 1 : 0,
      completedMs ?? null, parsed.client_taken_at_ms ?? null,
      stamp, appVersion ?? parsed.app_version ?? null, 'synced', hash, details);
  } catch (error) {
    if (!db.isConstraintError(error)) throw error;
    const after = await db.first(env, 'SELECT payload_hash, server_received_at FROM learning_activity_attempts WHERE activity_id = ?', attemptId);
    if (after !== null) {
      if (after.payload_hash !== hash) {
        throw new errors.ApiError(errors.ATTEMPT_ID_CONFLICT, 'attempt_id already recorded with a different payload');
      }
      return recordDuplicate(attemptId, after.server_received_at);
    }
    throw error;
  }

  return recordStored(attemptId, stamp);
}