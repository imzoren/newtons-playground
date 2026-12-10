/**
 * Response envelopes.
 *
 * A verbatim port of `backend/app/records.py`.
 *
 * A batch may contain successes and failures at once, so the HTTP status cannot
 * describe the whole request: 200 would lie about a rejected record, and 422
 * would lie about a stored one. The convention is therefore:
 *
 * - 200   every attempt was stored or was a duplicate
 * - 207   mixed
 * - 422   nothing was stored and at least one attempt was rejected
 * - 409   the whole request is refused because an attempt_id conflicts
 *
 * Per-attempt outcomes are always in the body, so a client never has to infer
 * state from a status code.
 */

import * as errors from './errors.js';

export function recordStored(attemptId, receivedAt) {
  return {
    attempt_id: attemptId,
    status: errors.STORED,
    server_received_at: receivedAt,
  };
}

export function recordDuplicate(attemptId, receivedAt) {
  return {
    attempt_id: attemptId,
    status: errors.DUPLICATE,
    server_received_at: receivedAt,
  };
}

export function recordRejected(attemptId, code, detail) {
  return {
    attempt_id: attemptId,
    status: errors.REJECTED,
    code,
    detail,
  };
}

/** Build the response body and choose the status that tells the truth. */
export function batchEnvelope(results) {
  let stored = 0;
  let duplicates = 0;
  let rejected = 0;
  for (const r of results) {
    if (r.status === errors.STORED) stored += 1;
    else if (r.status === errors.DUPLICATE) duplicates += 1;
    else if (r.status === errors.REJECTED) rejected += 1;
  }
  const accepted = stored + duplicates;

  let status;
  if (accepted && rejected) status = 207;
  else if (rejected) status = 422;
  else status = 200;

  return {
    status,
    body: {
      received: results.length,
      stored,
      duplicates,
      rejected,
      results,
      // A client must never infer acknowledgement from the status code: 207 is
      // a mixed batch and 200 covers a whole-batch duplicate, so neither says
      // "these specific ids are safe to forget". `duplicate` counts as
      // acknowledged on purpose - it is the answer to "is my attempt in the
      // store?", and yes it is.
      acknowledged: accepted,
    },
  };
}

export function errorEnvelope(code, detail = '') {
  return { error: { code, detail: detail || code } };
}