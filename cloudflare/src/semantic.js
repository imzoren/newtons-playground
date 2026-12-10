/**
 * Semantic payload normalisation and hashing.
 *
 * Ported from `backend/app/semantic.py`.
 *
 * The hash exists so the store can answer one question with certainty: "is this
 * the SAME attempt being retried, or a different one wearing the same id?"
 * Guessing would let a conflicting request overwrite an official record.
 *
 * Normalisation is deliberately strict about what counts as the same attempt:
 *   - the session, law and bank version,
 *   - the set of (question id, chosen option index) pairs,
 *   - the client's own score claims,
 * and deliberately silent about:
 *   - the ORDER the answers were submitted in, because that is not content,
 *   - `taken_at_ms`, because it is the learner's clock and is explicitly not
 *     authoritative - including it would manufacture a conflict out of clock
 *     drift,
 *   - `app_version` and `device_uid`, which are provenance metadata.
 *
 * Claims are INCLUDED. If a client's reported figures change between two
 * submissions of the same attempt id, that is a change worth surfacing.
 */

import * as errors from './errors.js';
import { jsonEscapeAscii } from './pysem.js';

export const HASH_LENGTH = 64;

/** A JSON-encodable form whose meaning does not depend on key order. */
export function canonicalPayload({ session, lawId, assessmentVersion, answers, claims }) {
  // Answers sorted by question id, so submission order cannot change the hash.
  // Python's `sorted(answers)` sorts the (qid, choice) TUPLES, so ties on qid
  // fall back to comparing the choice - reproduced here rather than leaving
  // `.sort()` to compare only the first element.
  const pairs = answers
    .map(([qid, choice]) => [String(qid), Number(choice)])
    .sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : a[1] - b[1]));

  return {
    law_id: String(lawId),
    session: Number(session),
    assessment_version: String(assessmentVersion),
    answers: pairs,
    claims: claims ?? null,
  };
}

/**
 * `json.dumps(payload, sort_keys=True, separators=(",", ":"), ensure_ascii=True)`
 *
 * Hand-built rather than delegated to `JSON.stringify`, for two reasons that
 * both matter:
 *
 *  - the key order has to be the sorted one Python produced, byte for byte, or
 *    a retry against a row written by the local backend hashes differently and
 *    comes back as a conflict instead of a duplicate;
 *  - `JSON.stringify` emits raw UTF-8 for non-ASCII, where Python emits `\uXXXX`.
 */
function canonicalJson(payload) {
  let out = '{"answers":[';
  for (let i = 0; i < payload.answers.length; i += 1) {
    if (i > 0) out += ',';
    const [qid, choice] = payload.answers[i];
    out += `["${jsonEscapeAscii(qid)}",${choice}]`;
  }
  out += '],"assessment_version":"';
  out += jsonEscapeAscii(payload.assessment_version);
  out += '","claims":';
  if (payload.claims === null) {
    out += 'null';
  } else {
    // Key order is correct = sorted: correct, perfect, pct, total.
    out += `{"correct":${Number(payload.claims.correct)}`;
    out += `,"perfect":${Number(payload.claims.perfect)}`;
    out += `,"pct":${Number(payload.claims.pct)}`;
    out += `,"total":${Number(payload.claims.total)}}`;
  }
  out += `,"law_id":"${jsonEscapeAscii(payload.law_id)}"`;
  out += `,"session":${Number(payload.session)}}`;
  return out;
}

export async function hashPayload(payload) {
  const encoded = encoderEncode(canonicalJson(payload));
  const digest = await crypto.subtle.digest('SHA-256', encoded);
  return toHexBytes(new Uint8Array(digest));
}

function encoderEncode(text) {
  return new TextEncoder().encode(text);
}

function toHexBytes(bytes) {
  let out = '';
  for (let i = 0; i < bytes.length; i += 1) out += bytes[i].toString(16).padStart(2, '0');
  return out;
}

/**
 * Claims as submitted, or null when the client sent none.
 *
 * A value that fails to convert to an int makes the whole claim set unusable,
 * because an unparseable claim cannot be compared honestly. The caller rejects
 * rather than guessing.
 */
export function normaliseClaims(correct, total, pct, perfect) {
  const values = [correct, total, pct, perfect];
  if (values.every((v) => v === null || v === undefined)) return null;

  const converted = [];
  for (const value of values) {
    // Python's `int()` on a bool yields 0/1, and on a numeric string the number.
    let parsed;
    if (typeof value === 'boolean') parsed = value ? 1 : 0;
    else if (typeof value === 'number') {
      parsed = Number.isFinite(value) ? Math.trunc(value) : null;
    } else if (typeof value === 'string' && /^[+-]?\d+$/.test(value.trim())) {
      parsed = Number.parseInt(value.trim(), 10);
    } else {
      parsed = null;
    }
    if (parsed === null || !Number.isSafeInteger(parsed)) {
      throw new errors.ApiError(
        errors.CLAIMS_DISAGREE,
        'a submitted score claim is not a number',
      );
    }
    converted.push(parsed);
  }

  return {
    correct: converted[0],
    total: converted[1],
    pct: converted[2],
    perfect: converted[3],
  };
}