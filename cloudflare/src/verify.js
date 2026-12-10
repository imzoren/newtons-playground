/**
 * Independent server-side verification of an official attempt.
 *
 * Ported from `backend/app/verify.py`. This is the point of the whole system:
 * the client's score is never accepted, only re-derived. The bank is the sole
 * authority for what the right answer was, and the client's own figures are
 * compared against the recomputed ones purely so a disagreement can be caught.
 *
 * Excepting the selection of the right option, every check here is one the
 * client could have passed honestly. That removes the *effortless* lie without
 * pretending to stop a determined user who can read the answer key out of the
 * packaged resources.
 */

import * as errors from './errors.js';
import { loadExpected, lawIdAllowed, sessionLawMap } from './db.js';
import { pyInt, pyRound } from './pysem.js';

// Keys that mark a payload as Practice Mode. Practice has no session, no law_id
// from the official set, and no place in the official store at all.
const PRACTICE_KEYS = ['practice', 'practice_mode', 'is_practice', 'kind', 'mode'];
const PRACTICE_LAW_IDS = ['mixed', 'practice', 'any'];
const TRUTHY_STRINGS = ['true', 'yes', '1', 'on', 'practice', 'practise'];

const SESSION_MIN = 1;
const SESSION_MAX = 8;

function isTruthy(value) {
  if (typeof value === 'boolean') return value;
  if (typeof value === 'number') return value !== 0;
  if (typeof value === 'string') return TRUTHY_STRINGS.includes(value.trim().toLowerCase());
  return false;
}

/** Refuse anything shaped like Practice, before a score is computed. */
export function rejectPractice(parsed) {
  for (const key of PRACTICE_KEYS) {
    if (isTruthy(parsed[key])) {
      throw new errors.ApiError(errors.PRACTICE_PAYLOAD, `practice marker ${key}`);
    }
  }
  const lawId = String(parsed.law_id ?? '').trim().toLowerCase();
  if (PRACTICE_LAW_IDS.includes(lawId)) {
    throw new errors.ApiError(errors.PRACTICE_PAYLOAD, 'law id is a practice pool');
  }
}

async function verifiedSession(env, version, parsed) {
  // Python's `int(parsed.get("session"))`, which RAISES rather than coercing a
  // bad value to a sentinel - so an unparseable session is MISSING_FIELD, not
  // "out of range".
  const session = pyInt(parsed.session);
  if (session === null) {
    throw new errors.ApiError(errors.MISSING_FIELD, 'session is missing or not a number');
  }
  if (session < SESSION_MIN || session > SESSION_MAX) {
    throw new errors.ApiError(errors.UNKNOWN_SESSION, `session ${session} out of range`);
  }
  const known = await sessionLawMap(env, version);
  if (!known.has(session)) {
    // A session with no seeded questions is a content gap rather than a client
    // error, but the answer is the same.
    throw new errors.ApiError(
      errors.SESSION_NOT_ASSESSABLE,
      `session ${session} has no approved questions`,
    );
  }
  return session;
}

async function verifiedLaw(env, version, parsed, session) {
  const lawId = String(parsed.law_id ?? '').trim();
  if (lawId === '') {
    throw new errors.ApiError(errors.MISSING_FIELD, 'law_id is missing');
  }
  const allowed = await lawIdAllowed(env, version);
  if (!allowed.includes(lawId)) {
    throw new errors.ApiError(errors.LAW_MISMATCH, `unknown law '${lawId}'`);
  }
  const expected = (await sessionLawMap(env, version)).get(session);
  if (lawId !== expected) {
    // A wrong law/session pairing is rejected rather than silently re-keyed,
    // because it usually means the client sent the wrong session.
    throw new errors.ApiError(
      errors.LAW_MISMATCH,
      `law '${lawId}' does not own session ${session}`,
    );
  }
  return lawId;
}

function verifiedAnswers(parsed, expected) {
  const raw = parsed.answers;
  if (!Array.isArray(raw)) {
    throw new errors.ApiError(errors.MISSING_FIELD, 'answers must be a list');
  }
  if (raw.length === 0) {
    throw new errors.ApiError(errors.MISSING_FIELD, 'answers is empty');
  }

  const seen = new Set();
  for (const entry of raw) {
    if (typeof entry !== 'object' || entry === null || Array.isArray(entry)) {
      throw new errors.ApiError(errors.MISSING_FIELD, 'an answer entry is not an object');
    }
    const qid = entry.qid;
    if (typeof qid !== 'string' || qid.trim() === '') {
      throw new errors.ApiError(errors.MISSING_FIELD, 'an answer has no question id');
    }
    const trimmed = qid.trim();
    if (seen.has(trimmed)) {
      throw new errors.ApiError(
        errors.QUESTION_ID_DUPLICATE,
        `question '${trimmed}' submitted twice`,
      );
    }
    seen.add(trimmed);
  }

  const expectedByQid = new Map(expected.map((row) => [String(row.qid), row]));
  const unknown = [...seen].filter((qid) => !expectedByQid.has(qid)).sort();
  if (unknown.length > 0) {
    throw new errors.ApiError(
      errors.QUESTION_ID_UNKNOWN,
      `question '${unknown[0]}' is not in this session's bank`,
    );
  }
  const missing = [...expectedByQid.keys()].filter((qid) => !seen.has(qid)).sort();
  if (missing.length > 0) {
    throw new errors.ApiError(
      errors.QUESTION_SET_INCOMPLETE,
      `${missing.length} question(s) missing, first is '${missing[0]}'`,
    );
  }
  if (seen.size !== expected.length) {
    throw new errors.ApiError(
      errors.QUESTION_ID_EXTRA,
      `expected ${expected.length} questions, got ${seen.size}`,
    );
  }

  // The bank is the authority for what an assessment holds. There is no
  // hard-coded length here any more: the seed checks the bank against the
  // approved per-session counts, and the server reads the length it seeded.
  // A hard-coded ten was the shape of the PLACEHOLDER bank, and it would have
  // refused every official attempt - 15 or 20 questions - as "not approved".
  if (expected.length === 0) {
    throw new errors.ApiError(
      errors.SESSION_NOT_ASSESSABLE,
      `session ${Number(parsed.session)} holds no approved questions`,
    );
  }

  const resolved = [];
  // Python iterates `sorted(seen)`, which is the default string order. JS's
  // default Array#sort is UTF-16 code-unit order, which agrees for the ASCII
  // question ids this bank uses and is the correct Unicode order anyway.
  for (const qid of [...seen].sort()) {
    const row = expectedByQid.get(qid);
    const choice = verifiedChoice(raw.find((e) => e && e.qid === qid) ?? {}, row);
    // ## A WITHHELD ITEM (`not_scored = 1`) IS STORED AS NOT-CORRECT
    //
    // The bank flag means "this item's source data is defective and Educ has
    // not ruled on it" (migration 0012; the app's own overlay marks it
    // `under_review` and awards no point either). The learner's answer is
    // still recorded, still range-checked, and still part of the question
    // set - but `is_correct` is forced to 0 so that `computeScore`, the stored
    // row, and every consumer that sums this field agree by construction:
    // the item can never add a point, and never subtract one, because it was
    // never counted as correct to begin with.
    //
    // "Incorrect" is not what this means to a LEARNER, and the dashboard
    // renders the flag from the bank as "not counted", never as a miss.
    const notScored = Number(row.not_scored) === 1;
    resolved.push({
      qid,
      q_index: Number(row.q_index),
      selected_idx: choice,
      is_correct: (notScored || choice !== Number(row.correct_idx)) ? 0 : 1,
    });
  }
  return resolved;
}

function verifiedChoice(entry, expectedRow) {
  const choice = entry.choice;
  // A float, a string, null or a bool is not an option index. JSON makes 1.0 a
  // valid-looking number for a client that rounded; it is not one here.
  if (typeof choice !== 'number' || !Number.isInteger(choice)) {
    throw new errors.ApiError(
      errors.ANSWER_VALUE_INVALID,
      `choice for '${entry.qid}' is not an integer`,
    );
  }
  const optionCount = Number(expectedRow.option_count);
  if (choice < 0 || choice >= optionCount) {
    throw new errors.ApiError(
      errors.ANSWER_VALUE_INVALID,
      `choice ${choice} out of range for '${entry.qid}'`,
    );
  }
  return choice;
}

/**
 * Derive every score field from the verified answers alone.
 *
 * ## THE DENOMINATOR NEVER MOVES
 *
 * `total_count` is the number of answers in the question set - the full,
 * official length of the session (20 for Session 8). A withheld item
 * (`is_correct` forced to 0 by `verifiedAnswers` because the bank flags it
 * `not_scored`) therefore stays in the denominator while contributing
 * nothing to the numerator: Session 8 tops out at 19/20 = 95%, and `perfect`
 * - defined here as `correct === total` - is UNREACHABLE for Session 8 for as
 * long as the defective item remains in the approved set. Every other
 * session has no withheld item and stays perfectly achievable.
 *
 * This mirrors the device exactly: the quiz keeps 20 questions, withholds the
 * point for the same item (the shared overlay), and shows at most 19/20.
 */
export function computeScore(answers) {
  const total = answers.length;
  let correct = 0;
  for (const a of answers) correct += Number(a.is_correct);
  // Python's round() is half-to-even; pyRound reproduces that.
  const pct = total > 0 ? pyRound((correct / total) * 100.0) : 0;
  return {
    correct_count: correct,
    total_count: total,
    pct,
    perfect: total > 0 && correct === total ? 1 : 0,
  };
}

function checkClaims(claimed, computed) {
  if (claimed === null || claimed === undefined) return;
  const mismatches = [];
  const pairs = [
    ['correct', 'correct_count'],
    ['total', 'total_count'],
    ['pct', 'pct'],
    ['perfect', 'perfect'],
  ];
  for (const [field, serverField] of pairs) {
    if (Number(claimed[field]) !== Number(computed[serverField])) {
      mismatches.push(`${field} ${claimed[field]} != ${computed[serverField]}`);
    }
  }
  if (mismatches.length > 0) {
    // A disagreement is a rejection, not a correction: silently trusting our own
    // recomputation would hide a client bug that ought to be visible.
    throw new errors.ApiError(errors.CLAIMS_DISAGREE, mismatches.join('; '));
  }
}

/** Fully verify one parsed attempt. Throws ApiError on any problem. */
export async function verifyAttempt(env, parsed, assessmentVersion) {
  rejectPractice(parsed);
  const session = await verifiedSession(env, assessmentVersion, parsed);
  const lawId = await verifiedLaw(env, assessmentVersion, parsed, session);
  const expected = await loadExpected(env, assessmentVersion, session);
  if (expected.length === 0) {
    throw new errors.ApiError(
      errors.SESSION_NOT_ASSESSABLE,
      `session ${session} has no questions`,
    );
  }

  const answers = verifiedAnswers(parsed, expected);
  const computed = computeScore(answers);
  checkClaims(parsed.claims, computed);

  return {
    attempt_id: parsed.attempt_id,
    law_id: lawId,
    session_no: session,
    correct_count: computed.correct_count,
    total_count: computed.total_count,
    pct: computed.pct,
    perfect: computed.perfect,
    answers,
  };
}