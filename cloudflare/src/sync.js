/**
 * Ingestion of queued official attempts from an enrolled device.
 *
 * Ported from `backend/app/sync.py`.
 *
 * ## WHY THIS IS A SEPARATE ROUTE
 *
 * `POST /v1/attempts:batch` accepted unbound attempts attributed to whatever
 * `student_uid` the caller claimed. This is the contract that replaced it:
 *
 *     an attempt ingested here MUST arrive with a live device credential.
 *
 * `ingest` never looks at a `student_uid` to decide who the attempt belongs to.
 * It resolves `student_id` from the credential, and refuses the request when the
 * credential is absent, unknown, or belongs to a device the teacher has released.
 * An unbound attempt is not "accepted with a weaker guarantee" - it is refused,
 * because a silent fallback would produce exactly the attribution the queue
 * exists to avoid.
 *
 * ## AND IT MUST ARRIVE WITH THE GRANT THAT AUTHORISED IT
 *
 * The credential proves WHO is asking. It never proved that a teacher
 * authorised THIS assessment for this learner, and a credential-only write path
 * meant any enrolled device could write an official attempt for any law and
 * any session, with no window open and nobody's consent. That is a forgeable
 * official score.
 *
 * So every queued attempt now carries the `grant_token` that authorised it, and
 * this route applies the SAME checks `POST /v1/attempts:submit` applies:
 * `classroom.usableGrant` (live, unconsumed, unexpired, bound to this student
 * and this device, generation-stamped, window still open) and
 * `classroom.requireScope` (this law, this content session). The grant is then
 * spent in the same atomic batch that writes the attempt, by the same guarded
 * insert in `store.registerAttempt`.
 *
 * A record whose grant is missing, dead or out of scope is REJECTED, per
 * record, and nothing is written for it. A batch in which NO record carries a
 * grant is a client that is using this route wrongly, and the whole request is
 * refused rather than answered with a batch of refusals.
 *
 * ## WHAT MAKES RETRY SAFE
 *
 * The client cannot know whether its request reached the server. A timeout after
 * the server committed is indistinguishable, from the client's side, from a
 * timeout before it did. So retry is the normal case, and it is safe for one
 * reason: `attempt_id` is the client's stable idempotency key and the store
 * already resolves it (same payload -> `duplicate`, different payload -> `409`).
 * A retried attempt converges on exactly one row, and a retry after a lost
 * response returns the ORIGINAL receipt time rather than minting a new one.
 *
 * ## NOTE ON WHICH ROUTE THE SHIPPED CLIENT USES
 *
 * `scripts/core/sync_queue.gd` submits ONE attempt per request to
 * `/v1/attempts:submit`, not here - `test_31` pins that. This route remains the
 * batch contract for a queued device and is fully implemented, but the client
 * this migration ships does not depend on it.
 */

import * as errors from './errors.js';
import * as records from './records.js';
import * as classroom from './classroom.js';
import * as identity from './identity.js';
import * as payloadMod from './payload.js';
import * as ratelimit from './ratelimit.js';
import * as store from './store.js';
import * as verify from './verify.js';
import { canonicalPayload, hashPayload } from './semantic.js';
import { asInt, nowIso } from './pysem.js';

/**
 * Authenticate the caller, then store whatever it sent.
 *
 * `alreadySizeChecked` says the body limit was enforced at the socket, so it is
 * not measured a second time.
 */
export async function ingest(env, config, { credential, rawBody, alreadySizeChecked = false }) {
  if (!credential) {
    // Refused, not downgraded. A queued attempt with no credential has no
    // identity, and an unattributed official record is worse than one that waits
    // in the learner's queue until they enrol.
    throw new errors.ApiError(
      errors.ENROLLMENT_REQUIRED,
      'an enrolled device credential is required',
    );
  }
  const bound = await classroom.boundDevice(env, credential);
  const studentId = Number(bound.student_id);
  // The credential is the only identity source that can be trusted.
  const studentUid = bound.student_uid;

  // The write path gets its own budget. The shared PBKDF2 limiter is
  // deliberately not applied here - these routes authenticate by an indexed
  // hash lookup rather than a password - so the write path carries its own
  // per-DEVICE limit, keyed on the credential's hash and never on the
  // credential itself.
  const nowSeconds = Math.floor(Date.now() / 1000);
  const decision = await ratelimit.checkDeviceAttempt(
    env,
    config,
    await identity.hashCredential(credential),
    nowSeconds,
  );
  if (!decision.allowed) {
    const refusal = new errors.ApiError(
      errors.RATE_LIMITED,
      'too many queued attempts; wait for the window to reopen',
    );
    refusal.headers = { 'Retry-After': String(decision.retry_after) };
    throw refusal;
  }

  const request = payloadMod.parseBody(rawBody, alreadySizeChecked);

  const results = [];
  for (const entry of request.attempts) {
    results.push(await ingestOne(env, config, entry, studentUid, bound, studentId));
  }
  return records.batchEnvelope(results);
}

async function ingestOne(env, config, entry, studentUid, bound, studentId) {
  let parsed;
  try {
    parsed = payloadMod.parseAttempt(entry);
  } catch (error) {
    if (error instanceof errors.ApiError) {
      return records.recordRejected(
        String(payloadMod.attemptIdOf(entry) ?? ''),
        error.code,
        error.detail,
      );
    }
    throw error;
  }

  // The conflict check runs BEFORE validation, exactly as in the protected route,
  // so a retry of something already stored is recognised as such even if the
  // rest of the payload would not have passed. "You are writing an official
  // record again" is the more important thing to say.
  const semanticHash = await hashPayload(canonicalPayload({
    session: asInt(parsed.session),
    lawId: String(parsed.law_id ?? ''),
    assessmentVersion: config.bankVersion,
    answers: payloadMod.rawAnswers(parsed),
    claims: parsed.claims,
  }));

  // The student's own scope, as in the protected route: an attempt id that
  // belongs to another student is a conflict, not a duplicate.
  const already = await store.resolveExisting(env, parsed.attempt_id, semanticHash, studentId);
  if (already !== null) return already;

  // THE GRANT. The same checks the protected route applies, in the same order,
  // and a failure is reported against THIS record so one dead grant cannot
  // discard the rest of the batch.
  const grantToken = typeof entry?.grant_token === 'string' ? entry.grant_token.trim() : '';
  if (grantToken === '') {
    return records.recordRejected(
      parsed.attempt_id,
      errors.GRANT_NOT_USABLE,
      'this attempt carries no assessment grant',
    );
  }
  let grant;
  try {
    grant = await classroom.usableGrant(env, grantToken, {
      bound,
      attemptId: parsed.attempt_id,
      now: nowIso(),
    });
    await classroom.requireScope(env, grant, String(parsed.law_id ?? ''), asInt(parsed.session));
  } catch (error) {
    if (error instanceof errors.ApiError) {
      return records.recordRejected(parsed.attempt_id, error.code, error.detail);
    }
    throw error;
  }

  // A bound installation reports only its OWN identifiers. It does not get to
  // name the student: studentId came from the credential above.
  const reportedDevice = parsed.device_uid;
  if (reportedDevice && reportedDevice !== bound.device_uid) {
    // Reported PER RECORD rather than raised, so one bad record cannot discard
    // the rest of the batch. Nothing is written either way.
    return records.recordRejected(
      parsed.attempt_id,
      errors.IDENTITY_MISMATCH,
      "the installation's device does not match its enrollment",
    );
  }

  let verified;
  try {
    verified = await verify.verifyAttempt(env, parsed, config.bankVersion);
  } catch (error) {
    if (error instanceof errors.ApiError) {
      return records.recordRejected(parsed.attempt_id, error.code, error.detail);
    }
    throw error;
  }

  return store.registerAttempt(env, verified, {
    studentUid,
    deviceUid: parsed.device_uid,
    appVersion: parsed.app_version,
    clientTakenAtMs: parsed.client_taken_at_ms,
    assessmentVersion: config.bankVersion,
    payloadHash: semanticHash,
    claims: parsed.claims,
    studentId,
    // The grant travels with the write, so the insert is guarded by it and the
    // grant is spent in the same batch.
    grant,
    xpEarned: parsed.xp_earned,
    now: nowIso(),
  });
}

/**
 * The live device a credential belongs to, or a refusal.
 *
 * `is_active = 1` is the filter that matters. A teacher who releases a device
 * keeps the student's history but revokes its authority to write new official
 * attempts, and a queue that had already been populated must not be able to spend
 * that revoked credential afterwards.
 *
 * The lookup itself is `classroom.boundDevice`, the SAME one the protected
 * route uses. This module used to carry its own copy, and the copy did not
 * select the device ROW id - only the installation's uid - so a grant, which
 * binds the row, could never match it. One lookup, one answer.
 */
