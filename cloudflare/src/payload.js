/**
 * Request parsing: bytes in, a normalised structure out.
 *
 * Ported from `backend/app/payload.py`. Everything that can be structurally
 * wrong with a request is caught here, so verify.js receives a predictable
 * shape and can concentrate on academic correctness.
 */

import * as errors from './errors.js';
import { MAX_BATCH, MAX_BODY_BYTES } from './config.js';
import { normaliseClaims } from './semantic.js';
import { pyInt } from './pysem.js';

function isPlainObject(value) {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

/** A parsed batch request before any academic validation. */
export function parseBody(raw, alreadySizeChecked = false) {
  if (!alreadySizeChecked && raw.length > MAX_BODY_BYTES) {
    throw new errors.ApiError(errors.BODY_TOO_LARGE, 'request body too large');
  }
  let decoded;
  try {
    const text = new TextDecoder().decode(raw);
    decoded = text.trim() === '' ? {} : JSON.parse(text);
  } catch {
    throw new errors.ApiError(errors.MALFORMED_JSON, 'body is not valid JSON');
  }
  if (!isPlainObject(decoded)) {
    throw new errors.ApiError(errors.NOT_AN_OBJECT, 'body must be a JSON object');
  }

  const attempts = decoded.attempts;
  if (!Array.isArray(attempts)) {
    throw new errors.ApiError(errors.MISSING_FIELD, 'attempts must be a list');
  }
  if (attempts.length === 0) {
    throw new errors.ApiError(errors.EMPTY_BATCH, 'attempts is empty');
  }
  if (attempts.length > MAX_BATCH) {
    throw new errors.ApiError(
      errors.BATCH_TOO_LARGE,
      `batch exceeds ${MAX_BATCH} attempts`,
    );
  }
  return { attempts };
}

/** Normalise one attempt entry from a valid JSON batch. */
export function parseAttempt(entry) {
  if (!isPlainObject(entry)) {
    throw new errors.ApiError(errors.NOT_AN_OBJECT, 'an attempt entry is not an object');
  }

  const attemptId = entry.attempt_id;
  if (typeof attemptId !== 'string' || attemptId.trim() === '') {
    throw new errors.ApiError(errors.INVALID_ATTEMPT_ID, 'attempt_id is missing');
  }
  const trimmedId = attemptId.trim();
  // The client generates "<uid>:s<session>:<ms>:<16 hex>", which is long but
  // bounded. Anything wildly longer is a bug or an attack, not a run.
  if (trimmedId.length > 256) {
    throw new errors.ApiError(errors.INVALID_ATTEMPT_ID, 'attempt_id is too long');
  }

  if (entry.session === null || entry.session === undefined) {
    throw new errors.ApiError(errors.MISSING_FIELD, 'session is missing');
  }

  const answers = entry.answers;
  if (!Array.isArray(answers)) {
    throw new errors.ApiError(errors.MISSING_FIELD, 'answers must be a list');
  }

  let claims = null;
  const rawClaims = entry.claims;
  if (rawClaims !== null && rawClaims !== undefined) {
    if (!isPlainObject(rawClaims)) {
      throw new errors.ApiError(errors.MISSING_FIELD, 'claims must be an object');
    }
    claims = normaliseClaims(
      rawClaims.correct,
      rawClaims.total,
      rawClaims.pct,
      rawClaims.perfect,
    );
  }

  return {
    attempt_id: trimmedId,
    session: entry.session,
    law_id: entry.law_id,
    app_version: entry.app_version,
    answers,
    claims,
    client_taken_at_ms: intOrNone(entry.client_taken_at_ms),
    device_uid: entry.device_uid,
    // Advisory metadata only. The server RECORDS the device's own XP award for
    // the run; it never recomputes, ranks or trusts it, and a missing value is
    // NULL rather than zero. Parsed here so the routes can carry it to the
    // store without another pass over the entry.
    xp_earned: intOrNone(entry.xp_earned),
    // Carried so the routes can check it. Never persisted.
    student_uid: entry.student_uid,
    // Kept only so rejectPractice can see the markers; never persisted.
    practice: entry.practice,
    practice_mode: entry.practice_mode,
    is_practice: entry.is_practice,
    kind: entry.kind,
    mode: entry.mode,
  };
}

/** Normalise a separate Learning Activity Performance record. */
export function parseLearningActivity(entry) {
  if (!isPlainObject(entry)) {
    throw new errors.ApiError(errors.NOT_AN_OBJECT, 'an activity entry is not an object');
  }
  const attemptId = entry.attempt_id;
  if (typeof attemptId !== 'string' || attemptId.trim() === '') {
    throw new errors.ApiError(errors.INVALID_ATTEMPT_ID, 'attempt_id is missing');
  }
  const trimmedId = attemptId.trim();
  if (trimmedId.length > 256) {
    throw new errors.ApiError(errors.INVALID_ATTEMPT_ID, 'attempt_id is too long');
  }
  const sessionNo = intOrNone(entry.session_no);
  if (sessionNo === null || sessionNo < 0 || sessionNo > 8) {
    throw new errors.ApiError(errors.MISSING_FIELD, 'session_no is missing or out of range');
  }
  const lawId = typeof entry.law_id === 'string' ? entry.law_id : '';
  if (!['first', 'second', 'third'].includes(lawId)) {
    throw new errors.ApiError(errors.MISSING_FIELD, 'law_id is missing or unknown');
  }
  const notScored = Boolean(entry.not_scored);
  let scoreEarned = null;
  let maxScore = null;
  let correctCount = null;
  let incorrectCount = null;
  if (!notScored) {
    if (typeof entry.score_earned !== 'number' || !Number.isFinite(entry.score_earned)
        || typeof entry.max_score !== 'number' || !Number.isFinite(entry.max_score)
        || entry.max_score <= 0 || entry.score_earned < 0 || entry.score_earned > entry.max_score) {
      throw new errors.ApiError(errors.MISSING_FIELD, 'scored activity needs score_earned in 0..max_score and max_score > 0');
    }
    scoreEarned = entry.score_earned;
    maxScore = entry.max_score;
    if (entry.correct_count !== null && entry.correct_count !== undefined) {
      if (!Number.isInteger(entry.correct_count) || entry.correct_count < 0) throw new errors.ApiError(errors.MISSING_FIELD, 'correct_count invalid');
      correctCount = entry.correct_count;
    }
    if (entry.incorrect_count !== null && entry.incorrect_count !== undefined) {
      if (!Number.isInteger(entry.incorrect_count) || entry.incorrect_count < 0) throw new errors.ApiError(errors.MISSING_FIELD, 'incorrect_count invalid');
      incorrectCount = entry.incorrect_count;
    }
  }
  return {
    attempt_id: trimmedId,
    law_id: lawId,
    session_no: sessionNo,
    activity_name: typeof entry.activity_name === 'string' && entry.activity_name.trim() !== '' ? entry.activity_name.trim().slice(0, 200) : 'unknown',
    activity_type: typeof entry.activity_type === 'string' && entry.activity_type.trim() !== '' ? entry.activity_type.trim().slice(0, 64) : 'other',
    not_scored: notScored,
    score_earned: scoreEarned,
    max_score: maxScore,
    correct_count: correctCount,
    incorrect_count: incorrectCount,
    completion_status: typeof entry.completion_status === 'string' ? entry.completion_status.slice(0, 32) : 'completed',
    started_at_ms: intOrNone(entry.started_at_ms),
    completed_at_ms: intOrNone(entry.completed_at_ms),
    client_taken_at_ms: intOrNone(entry.client_taken_at_ms),
    app_version: typeof entry.app_version === 'string' ? entry.app_version.slice(0, 64) : null,
    xp_earned: intOrNone(entry.xp_earned),
    profile_local_id: typeof entry.profile_local_id === 'string' ? entry.profile_local_id.slice(0, 64) : null,
    metadata: isPlainObject(entry.metadata) ? entry.metadata : {},
    // identity fields are NEVER read; server resolves from credential
    device_uid: entry.device_uid,
  };
}

function intOrNone(value) {
  if (value === null || value === undefined) return null;
  return pyInt(value);
}

/**
 * The submitted answers as (qid, choice) pairs, skipping anything unusable.
 *
 * A malformed entry cannot contribute to the hash, so it cannot make a conflict
 * look like a duplicate. `verifyAttempt` then rejects it properly.
 */
export function rawAnswers(parsed) {
  const out = [];
  for (const answer of parsed.answers ?? []) {
    if (!isPlainObject(answer)) continue;
    const qid = answer.qid;
    const choice = answer.choice;
    // A JSON boolean is not an option index, even though Python's `bool` is an
    // `int` - the Python source checks `not isinstance(choice, bool)` for
    // exactly this reason.
    if (typeof qid === 'string' && typeof choice === 'number' && Number.isInteger(choice)) {
      out.push([qid.trim(), choice]);
    }
  }
  return out;
}

/** The attempt id an entry carries, for reporting a rejection against it. */
export function attemptIdOf(entry) {
  if (!isPlainObject(entry)) return null;
  const value = entry.attempt_id;
  if (typeof value !== 'string') return null;
  return value.trim() || null;
}

export { isPlainObject };