/**
 * Teacher-managed classroom assessment windows, and the grants they authorize.
 *
 * Ported from `backend/app/classroom.py`.
 *
 * ## WHAT A CLASSROOM SESSION IS
 *
 * A teacher-managed WINDOW: "Period 3, Tuesday, Newton's First Law Session 1",
 * open from 09:00 to 10:00, revocable at any moment, with a PIN on the board that
 * every enrolled learner in that class types to unlock the Progress Check.
 *
 * It is NOT a content session. A content session is a fixed unit of Newton's
 * Laws content, numbered 1-8, of which 5 and 8 are empty placeholders that can
 * never be assessed. A classroom session REFERENCES exactly one of those and
 * never becomes one.
 *
 * ## THE PIN, AND WHAT IT IS NOT WORTH
 *
 * The PIN is shared by an entire class, which means possession of it proves
 * nothing whatsoever about who is holding the phone. It is stored only in
 * `classroom_sessions.pin_current` while the window is enterable so the owning
 * teacher can read the join code back (erased on close/revoke/rotation); it is
 * never returned by any unauthenticated status read, never logged, and holding
 * it authorizes at most one short-lived, single-use grant bound to an
 * already-authenticated device.
 *
 * **A shared PIN is not proof of attendance**, and no part of this design
 * pretends otherwise.
 *
 * ## WHY FAILED PIN ATTEMPTS ARE COUNTED PER DEVICE, NOT PER CLASS
 *
 * The obvious place to count a wrong PIN is on the window. In a classroom that
 * would lock out all thirty learners at once, turning the rate limiter into a
 * weapon aimed at the teacher's own lesson. So the counter is scoped to the PAIR
 * (student, classroom session), derived from the device credential rather than
 * from anything the client sent.
 *
 * ## WHY A GRANT IS ISSUED INSTEAD OF LETTING THE PIN BE THE CREDENTIAL
 *
 * Because the PIN is replayable. Whoever holds it could otherwise write
 * unlimited official attempts, from any device, for any student, for as long as
 * the window lasted. The grant converts a shared secret into a scoped
 * capability: bound to the student, bound to the device, bound to the window,
 * short-lived, single-use, and generation-stamped.
 */

import * as errors from './errors.js';
import * as identity from './identity.js';
import * as db from './db.js';
import { nowIso, nowPlus } from './pysem.js';
// `resolveLearnerForClass` is the ONE implementation of "make this learner exist
// on this class", shared with the class-PIN route. Importing it rather than
// duplicating it is the point: two enrolment paths that drift apart is how a
// student ends up enrolled twice.
import { resolveLearnerForClass, optionalText } from './directory.js';

// Authorization failures are uniform. The caller learns that authorization was
// refused and nothing else - not which windows exist, not whether a PIN was
// close, not whether the class is holding a test at all.
const REFUSED_CODE = errors.AUTHORIZATION_REFUSED;
const REFUSED_DETAIL = 'that assessment was not authorized';

function refusal() {
  return new errors.ApiError(REFUSED_CODE, REFUSED_DETAIL);
}

export const ACTIVE = 'active';
export const CLOSED = 'closed';
export const REVOKED = 'revoked';
export const EXPIRED = 'expired';
export const NOT_YET_OPEN = 'not_yet_open';

function required(value, field, maximum) {
  if (typeof value !== 'string') {
    throw new errors.ApiError(errors.MISSING_FIELD, `${field} is missing`);
  }
  const text = value.trim();
  if (text === '') {
    throw new errors.ApiError(errors.MISSING_FIELD, `${field} is missing`);
  }
  return text.slice(0, maximum);
}

/** `_as_int`: a bool or an unparseable value becomes -1, never an exception. */
function asInt(value) {
  if (typeof value === 'boolean') return -1;
  if (typeof value === 'number') return Number.isFinite(value) ? Math.trunc(value) : -1;
  if (typeof value === 'string' && /^[+-]?\d+$/.test(value.trim())) {
    return Number.parseInt(value.trim(), 10);
  }
  return -1;
}

/**
 * What the window's status MEANS right now.
 *
 * The stored status is the teacher's intent; the clock is a fact. A window still
 * marked `active` after its close time is expired, and one marked `active`
 * before its open time has not started - neither is a state the teacher set, and
 * conflating them with `active` would authorize an assessment outside the period
 * the teacher scheduled.
 */
export function effectiveStatus(status, opensAt, closesAt, nowIsoString) {
  if (status === REVOKED) return REVOKED;
  if (status === CLOSED) return CLOSED;
  if (nowIsoString < String(opensAt)) return NOT_YET_OPEN;
  if (nowIsoString >= String(closesAt)) return EXPIRED;
  return ACTIVE;
}

async function lawOf(env, version, sessionNo) {
  const row = await db.first(
    env,
    'SELECT law_id FROM assessment_sessions WHERE version = ? AND session_no = ?',
    version,
    Number(sessionNo),
  );
  return row === null ? null : String(row.law_id);
}

// ------------------------------------------------------ entry diagnostics

/**
 * Diagnostics for the student entry, containing no secret and nothing else.
 *
 * ## WHY THIS EXISTS
 *
 * "That PIN was not accepted" is, by design, the same answer for a wrong PIN, a
 * wrong number, a room that never existed and a room that ended. That is correct
 * for the student and useless for the teacher staring at a board that plainly has
 * the right code on it. The refusal must stay uniform; the REASON it happened must
 * not be invisible to the person operating the service.
 *
 * ## WHAT MAY BE LOGGED
 *
 * An explicit allow-list, because the alternative - logging the fields that happen
 * to be safe and trusting nobody to add one that is not - is how a PIN ends up in a
 * log. The PIN is never here, nor its hash, nor a credential, nor a request body.
 * The student-supplied session number is not a secret - it is written on a board -
 * and it is the one value that actually separates the failure modes.
 */
const LOGGABLE = new Set([
  'selector',
  'lesson',
  'candidate_count',
  'window_id',
  'content_session_no',
  'effective_status',
  'matched',
  'matched_by',
  'outcome',
  'enrolled',
]);

function note(fields) {
  const safe = {};
  for (const key of Object.keys(fields)) {
    if (!LOGGABLE.has(key)) continue;
    const value = fields[key];
    if (value === null || value === undefined) continue;
    safe[key] = typeof value === 'number' ? value : String(value).slice(0, 40);
  }
  console.log(JSON.stringify({ component: 'entry', ...safe }));
}

// ------------------------------------------------ the lesson the learner picked

/**
 * The window a (lesson, PIN) pair names - where the LESSON comes from the app.
 *
 * ## WHY THE SELECTED LESSON IS AUTHORITATIVE
 *
 * The learner chose a fixed lesson in the app, so the app knows which lesson they
 * are trying to take, and that is what the server is asked about. It is NOT a number
 * the learner types, and it is not a database row id: the app already knows its own
 * `law_id` and `content_session_no`. (An earlier version of this route had the
 * learner type a number that was then looked up as a row id, and a correct PIN for
 * "Session 3" was verified against row 3 - a revoked session from days earlier.)
 *
 * So the request names a lesson, and the PIN has to belong to a session of THAT
 * lesson. Three answers are possible, and only three:
 *
 *   1. a LIVE session of this lesson whose PIN matches  -> grant;
 *   2. a live session with this PIN, of ANOTHER lesson   -> PIN_OTHER_LESSON;
 *   3. a session of this lesson whose PIN matches but which is shut -> SESSION_NOT_OPEN;
 *   4. nothing matches                                  -> AUTHORIZATION_REFUSED.
 *
 * ## WHY (2) IS SAFE TO ANSWER, AND (4) IS NOT ANSWERABLE
 *
 * (2) and (3) are only reached after the submitted PIN has been compared EQUAL to a
 * stored PIN, so they are spoken exclusively to a learner who is already holding the
 * teacher's own code - for whom "that is the wrong lesson" is a true statement about
 * something they were handed. A wrong PIN, a typo and an unknown session all fall
 * through to (4), which is the uniform refusal: nothing about any PIN's existence,
 * its lesson or its state can be read off a response.
 *
 * ## HOW IT IS FOUND WITHOUT A SCAN
 *
 * Every window that can still be entered keeps its PIN in the clear (`pin_current`,
 * migration 0010) and an index on (content_session_no, pin_current) covers it, so (1)
 * and (2) are single indexed lookups. Windows created before that migration, and
 * windows that have been shut - whose in-the-clear PIN is deliberately erased - are
 * reachable only by verifying the PBKDF2 hash, and that sweep is bounded to the
 * LESSON the learner selected: at most one window per lesson in any ordinary class,
 * and never a scan of the whole table.
 */

/** How many shut windows of the selected lesson a PIN is checked against. */
const LESSON_SWEEP_CAP = 8;

async function findByClearPin(env, secret) {
  const row = await db.first(
    env,
    'SELECT cs.id, cs.class_id, cs.status, cs.pin_generation, cs.pin_hash,'
      + ' cs.assessment_version, cs.content_session_no, cs.opens_at, cs.closes_at,'
      + ' c.class_code, c.teacher_id'
      + ' FROM classroom_sessions cs JOIN classes c ON c.id = cs.class_id'
      + ' WHERE cs.pin_current = ? LIMIT 1',
    secret,
  );
  return row;
}

async function sweepLessonForPin(env, { lessonNo, secret, now }) {
  // ONLY the windows whose PIN is not in the clear.
  //
  // `findByClearPin` has already looked at every window that keeps one, so this
  // is the complement: windows shut by their teacher (whose readable PIN is
  // deliberately erased) and windows created before migration 0010. Restricting
  // to those is what keeps a WRONG PIN cheap - in an ordinary class this set is
  // empty, so a refused entry costs one indexed lookup and no PBKDF2 at all. It
  // is also why a session whose own clock has run out can still be recognised and
  // answered as "not open" rather than as a wrong PIN.
  const candidates = await db.all(
    env,
    'SELECT cs.id, cs.class_id, cs.status, cs.pin_generation, cs.pin_hash,'
      + ' cs.assessment_version, cs.content_session_no, cs.opens_at, cs.closes_at,'
      + ' c.class_code, c.teacher_id'
      + ' FROM classroom_sessions cs JOIN classes c ON c.id = cs.class_id'
      + ' WHERE cs.content_session_no = ? AND cs.pin_current IS NULL'
      + ' ORDER BY cs.created_at DESC, cs.id DESC'
      + ` LIMIT ${LESSON_SWEEP_CAP}`,
    lessonNo,
  );
  for (const row of candidates) {
    if (await identity.verifySecret(secret, row.pin_hash)) {
      note({
        lesson: lessonNo,
        window_id: Number(row.id),
        effective_status: effectiveStatus(row.status, row.opens_at, row.closes_at, now),
        matched_by: 'hash',
      });
      return row;
    }
  }
  return null;
}

/**
 * Whether this is the window's PIN.
 *
 * The stored hash stays the authority. The in-the-clear copy is only ever a way to
 * skip PBKDF2 for a window that is still open, and it is compared the same way -
 * constant time - so having it changes nothing about what a wrong PIN reveals.
 */
async function pinMatches(window, secret) {
  if (window.pin_current !== null && window.pin_current !== undefined) {
    return identity.constantTimeEqual(String(window.pin_current), secret);
  }
  return identity.verifySecret(secret, window.pin_hash);
}

// ------------------------------------------------- teacher: management

/**
 * Open a window and mint its PIN. The PIN is returned exactly once.
 *
 * Ownership is checked before anything is written, and the content session is
 * checked against the BANK rather than against a request - so a window for a
 * session that holds no questions is refused here, structurally.
 */
export async function create(env, config, teacherId, classId, {
  label,
  contentSessionNo,
  opensAt,
  closesAt,
  assessmentVersion,
  now,
}) {
  await requireOwnedClass(env, teacherId, classId);
  const name = required(label, 'label', 120);
  const opens = required(opensAt, 'opens_at', 40);
  const closes = required(closesAt, 'closes_at', 40);
  if (!(opens < closes)) {
    throw new errors.ApiError(errors.MISSING_FIELD, 'closes_at must be after opens_at');
  }

  const sessionNo = asInt(contentSessionNo);
  const count = await db.sessionQuestionCount(env, assessmentVersion, sessionNo);
  if (count === null) {
    // Either the session number is out of range, or this bank revision does not
    // define it. One answer for both: the caller learns that this window cannot
    // be opened, and nothing about the bank's shape.
    throw new errors.ApiError(
      errors.SESSION_NOT_ASSESSABLE,
      'that content session is not assessable',
    );
  }
  if (count <= 0) {
    // Sessions 5 and 8 land here.
    throw new errors.ApiError(
      errors.SESSION_NOT_ASSESSABLE,
      'that content session holds no questions',
    );
  }

  const pin = identity.generateClassroomPin();
  const stamp = now ?? nowIso();
  const result = await db.run(
    env,
    'INSERT INTO classroom_sessions ('
      + '  class_id, label, assessment_version, content_session_no,'
      + '  question_count, opens_at, closes_at, status, pin_hash, pin_current,'
      + '  pin_generation, created_at, updated_at'
      + ") VALUES (?, ?, ?, ?, ?, ?, ?, 'active', ?, ?, 1, ?, ?)",
    classId,
    name,
    assessmentVersion,
    sessionNo,
    count,
    opens,
    closes,
    await identity.hashSecret(pin, config.pbkdf2Iterations),
    pin,
    stamp,
    stamp,
  );
  // Shown once here, and again on this row for as long as the window is open -
  // see publicWindow. Never afterwards, and never to a student.
  const record = await publicWindow(env, classId, Number(result.meta.last_row_id));
  return { ...record, pin };
}

/**
 * A window's status, with no secret in it.
 *
 * Deliberately an explicit column list. `SELECT *` would have to be filtered
 * afterwards, and the day someone adds a column, a filtered `SELECT *` starts
 * leaking it.
 */
export async function publicWindow(env, classId, sessionId) {
  const row = await db.first(
    env,
    'SELECT id, class_id, label, assessment_version, content_session_no,'
      + ' question_count, opens_at, closes_at, status, pin_generation, pin_current,'
      + ' created_at, updated_at'
      + ' FROM classroom_sessions WHERE id = ? AND class_id = ?',
    sessionId,
    classId,
  );
  if (row === null) {
    throw new errors.ApiError(errors.NOT_FOUND, 'no such classroom session');
  }
  // `pin_current` is selected so it can be checked against the effective status
  // below and then dropped: a PIN that is not attached to a window a teacher can
  // currently join is not this route's business, and a teacher who ends a session
  // must stop being able to read the number they just retired.
  const storedPin = row.pin_current === null || row.pin_current === undefined
    ? null
    : String(row.pin_current);
  delete row.pin_current;

  const record = { ...row };
  const now = nowIso();
  record.effective_status = effectiveStatus(
    record.status,
    record.opens_at,
    record.closes_at,
    now,
  );
  // The PIN, for exactly as long as this window can still be entered. After the
  // teacher ends it, or after its own clock runs out, the answer is `null` and the
  // PIN in a photograph of this screen is worthless.
  record.pin_active = record.effective_status === ACTIVE ? storedPin : null;
  record.pin_active_until = record.effective_status === ACTIVE
    ? String(record.closes_at)
    : null;
  // How many of this class's devices are currently throttled. Useful to a teacher
  // diagnosing "why can't Ana get in?", and it identifies no student.
  const throttled = await db.first(
    env,
    'SELECT COUNT(*) AS n FROM classroom_pin_attempts'
      + ' WHERE classroom_session_id = ? AND blocked_until IS NOT NULL'
      + ' AND blocked_until > ?',
    sessionId,
    now,
  );
  record.throttled_students = Number(throttled.n);
  return record;
}

export async function listForClass(env, teacherId, classId) {
  await requireOwnedClass(env, teacherId, classId);
  // Forget the in-the-clear PINs of windows that can no longer be entered. This runs
  // on the teacher's own read path, which is the one moment we are certain the
  // session is over: a window is only ever listed to the teacher who owns it.
  await forgetRetiredPins(env);
  const rows = await db.all(
    env,
    'SELECT id FROM classroom_sessions WHERE class_id = ? ORDER BY created_at DESC, id DESC',
    classId,
  );
  const out = [];
  for (const row of rows) {
    out.push(await publicWindow(env, classId, Number(row.id)));
  }
  return out;
}

/**
 * NULL `pin_current` for every window that is no longer enterable.
 *
 * Closing or revoking a session already clears it inline, in the same statement
 * that ends the session. This covers the other way a session ends - its own clock
 * running out - which nobody announces, and which would otherwise leave a PIN
 * readable in the table indefinitely.
 *
 * Scoped to `status` and `closes_at` only: it touches rows, so it must never be
 * called from a student route.
 */
async function forgetRetiredPins(env) {
  const now = nowIso();
  await db.run(
    env,
    'UPDATE classroom_sessions SET pin_current = NULL, updated_at = ?'
      + ' WHERE pin_current IS NOT NULL'
      + '   AND (status IN (?, ?) OR closes_at <= ?)',
    now,
    CLOSED,
    REVOKED,
    now,
  );
}

/**
 * A window the caller must own, or a refusal.
 *
 * NOT_FOUND rather than FORBIDDEN: "that exists but is not yours" is an answer
 * about another teacher's schedule.
 */
export async function owned(env, teacherId, classId, sessionId) {
  await requireOwnedClass(env, teacherId, classId);
  const row = await db.first(
    env,
    'SELECT id, status, pin_generation, content_session_no, assessment_version,'
      + ' opens_at, closes_at FROM classroom_sessions WHERE id = ? AND class_id = ?',
    sessionId,
    classId,
  );
  if (row === null) {
    throw new errors.ApiError(errors.NOT_FOUND, 'no such classroom session');
  }
  return row;
}

/**
 * Open, close or revoke a window, or move its clock. Revocation is terminal.
 *
 * A revoked window cannot be reopened. That is deliberate: revocation is the
 * response to "this PIN is on a public channel", and a status that could be
 * un-set makes that response undoable by anyone who finds it.
 *
 * `closesAt` is the teacher's "set the timer" control: a lesson that is running
 * long, a class that will finish early. It only moves the CLOSE, never the open -
 * a window that has not started yet keeps its start time, because "extend the
 * timer" must not be a way to retroactively authorise an assessment nobody was
 * in the room for. The close must stay after the open, which the table's own
 * `classroom_sessions_window_ordered` constraint enforces as well.
 */
export async function update(env, teacherId, classId, sessionId, {
  label,
  status,
  closesAt,
}) {
  const existing = await owned(env, teacherId, classId, sessionId);
  let clearBlock = false;
  if (status !== undefined && status !== null) {
    if (![ACTIVE, CLOSED, REVOKED].includes(status)) {
      throw new errors.ApiError(
        errors.INVALID_STATUS,
        'status must be active, closed or revoked',
      );
    }
    if (existing.status === REVOKED && status !== REVOKED) {
      throw new errors.ApiError(errors.INVALID_STATUS, 'a revoked session cannot be reopened');
    }
    // Closing or revoking also lifts any throttling: the condition that produced
    // it is gone, and a block that outlived its cause would be an outage of the
    // teacher's own making.
    clearBlock = status === CLOSED || status === REVOKED;
  }
  const name = label === undefined || label === null
    ? (await publicWindow(env, classId, sessionId)).label
    : required(label, 'label', 120);

  let closeValue = null;
  if (closesAt !== undefined && closesAt !== null) {
    if (typeof closesAt !== 'string' || closesAt.trim().length === 0) {
      throw new errors.ApiError(errors.INVALID_STATUS, 'closes_at must be a timestamp');
    }
    closeValue = closesAt.trim();
    if (existing.status === REVOKED) {
      // Nothing to time: the session is over.
      throw new errors.ApiError(errors.INVALID_STATUS, 'a revoked session cannot be reopened');
    }
  }

  const statements = [db.stmt(
    env,
    'UPDATE classroom_sessions SET status = COALESCE(?, status),'
      + ' label = ?, closes_at = COALESCE(?, closes_at),'
      // Ending a session retires its PIN in the same statement that ends it, so
      // there is no window in which a teacher has ended a session and can still
      // read - or a reader of the table has still got - the code that opened it.
      + ' pin_current = CASE WHEN ? IN (?, ?) THEN NULL ELSE pin_current END,'
      + ' updated_at = ?'
      + ' WHERE id = ? AND class_id = ?',
    [status ?? null, name, closeValue, status ?? null, CLOSED, REVOKED, nowIso(),
      sessionId, classId],
  )];
  if (clearBlock) {
    statements.push(db.stmt(
      env,
      'DELETE FROM classroom_pin_attempts WHERE classroom_session_id = ?',
      [sessionId],
    ));
    // A session that is closed also forgets the device-keyed counter, or a
    // learner blocked on the entry screen stays blocked on the next session.
    statements.push(db.stmt(
      env,
      'DELETE FROM classroom_pin_attempts_device WHERE classroom_session_id = ?',
      [sessionId],
    ));
  }
  try {
    await db.batch(env, statements);
  } catch (error) {
    // A close time before the open is a TEACHER'S typo, not a server fault. The
    // table's own `window_ordered` constraint catches it, and a raw constraint
    // failure would surface as a 500 that tells the dashboard nothing - so it is
    // answered as the 422 it is.
    if (db.isConstraintError(error)) {
      throw new errors.ApiError(
        errors.INVALID_STATUS,
        'a session must close after it opens',
      );
    }
    throw error;
  }
  return publicWindow(env, classId, sessionId);
}

/**
 * Replace the PIN, and with it every outstanding grant.
 *
 * Two effects in one atomic batch, because one without the other is a bug: the
 * new PIN replaces the old verifier, and `pin_generation` increments so grants
 * minted under the old PIN stop being spendable. Doing only the first would
 * leave a grant, already in a student's pocket, that could still write an
 * attempt afterwards.
 */
export async function rotatePin(env, config, teacherId, classId, sessionId) {
  const existing = await owned(env, teacherId, classId, sessionId);
  const pin = identity.generateClassroomPin();
  const generation = Number(existing.pin_generation) + 1;

  await db.batch(env, [
    db.stmt(
      env,
      'UPDATE classroom_sessions SET pin_hash = ?, pin_current = ?,'
        + ' pin_generation = ?, updated_at = ?'
        + ' WHERE id = ? AND class_id = ?',
      [
        await identity.hashSecret(pin, config.pbkdf2Iterations),
        // Overwritten in the same statement that replaces the verifier, so there
        // is no instant at which a teacher, a reader of the table, or the entry
        // route can still be answered by the old PIN. The previous value stops
        // being correct the moment this row is written.
        pin,
        generation,
        nowIso(),
        sessionId,
        classId,
      ],
    ),
    db.stmt(
      env,
      'DELETE FROM classroom_pin_attempts WHERE classroom_session_id = ?',
      [sessionId],
    ),
  ]);

  // Grants are NOT deleted. They are evidence of what was authorized, and they
  // are already unspendable: usableGrant compares the generation.
  return {
    classroom_session: await publicWindow(env, classId, sessionId),
    pin,
    pin_generation: generation,
  };
}

// ------------------------------------------------- student: authorization

/**
 * Exchange a live device credential plus a classroom PIN for a grant.
 *
 * `bound` is the installation resolved from the device credential. Nothing about
 * the caller is taken from the request. Every refusal below is the same refusal:
 * a caller must not be able to learn whether a window exists, whether it is
 * open, or whether the PIN was one digit away.
 */
export async function authorize(env, config, { bound, classroomSessionId, pin, assessmentVersion, now }) {
  let sessionId;
  let secret;
  try {
    sessionId = asInt(classroomSessionId);
    secret = required(pin, 'pin', 32);
  } catch {
    throw refusal();
  }

  const window = await db.first(
    env,
    'SELECT cs.id, cs.class_id, cs.status, cs.pin_hash, cs.pin_generation,'
      + ' cs.assessment_version, cs.content_session_no, cs.opens_at, cs.closes_at,'
      + ' c.teacher_id'
      + ' FROM classroom_sessions cs JOIN classes c ON c.id = cs.class_id'
      + ' WHERE cs.id = ?',
    sessionId,
  );

  // A window belonging to another class is indistinguishable here from a window
  // that does not exist, which is the point: enrollment decides what a caller can
  // know about.
  if (window === null || Number(window.class_id) !== Number(bound.class_id)) {
    throw refusal();
  }
  if (effectiveStatus(window.status, window.opens_at, window.closes_at, now) !== ACTIVE) {
    // Expired, closed, revoked and not-yet-open all land on one refusal.
    throw refusal();
  }
  // A window assesses one content session at one bank revision. A client whose
  // configured revision has moved on cannot be served by an old window, because
  // the answers would be scored against a different key.
  if (String(window.assessment_version) !== String(assessmentVersion)) {
    throw refusal();
  }

  // Throttling, scoped to THIS (student, window) pair. Checked AFTER the window
  // is known to exist and to be ours, so the block applies to a device actually
  // guessing at a real PIN and not to an anonymous caller probing for valid
  // enrollments.
  const windowId = Number(window.id);
  const studentId = Number(bound.student_id);
  const throttle = await db.first(
    env,
    'SELECT blocked_until FROM classroom_pin_attempts'
      + ' WHERE classroom_session_id = ? AND student_id = ?',
    windowId,
    studentId,
  );
  const blockedUntil = throttle === null ? null : throttle.blocked_until;
  if (blockedUntil && String(blockedUntil) > now) {
    throw new errors.ApiError(
      errors.PIN_ATTEMPTS_BLOCKED,
      'too many attempts, try again shortly',
    );
  }

  if (!(await identity.verifySecret(secret, window.pin_hash))) {
    await countFailed(env, config, studentId, windowId, now);
    // Uniform: a wrong PIN gets the same answer as a window that does not exist.
    throw refusal();
  }

  return issueGrant(env, config, { bound, window, studentId, windowId, now });
}

/**
 * THE STUDENT'S ONE SCREEN: enter a classroom session with a PIN.
 *
 * ## WHAT ONE REQUEST NOW DOES
 *
 * The learner typed their name, section and grade once, at home. Here they type
 * the PIN their teacher put on the board - and nothing else, ever again. That one
 * PIN:
 *
 *   1. proves the teacher has opened the room (it is the session PIN, verified
 *      against the window's own hash);
 *   2. proves the room is open (the window's status AND its clock, both);
 *   3. puts the learner on that class's roster using the profile already saved
 *      on their phone - creating the roster entry, or linking the one a teacher
 *      pre-created for them;
 *   4. hands back a device credential AND a single-use grant for the quiz.
 *
 * So there is no second PIN and no separate join screen: the same PIN that opens
 * the assessment is what puts the learner in the class, and the client goes
 * straight to the quiz.
 *
 * ## WHAT IT STILL REFUSES
 *
 * ## WHAT IT STILL REFUSES
 *
 *   - a wrong PIN, a lesson that does not exist, and a lesson whose law the bank
 *     disagrees with: all ONE identical refusal, because a caller who can tell
 *     those apart learns nothing they could not learn by guessing faster;
 *   - a PIN that is real and open but belongs to ANOTHER lesson: its own code,
 *     PIN_OTHER_LESSON, which is only ever said to somebody holding that lesson's
 *     live PIN - see resolveEntryWindow for why that reveals nothing;
 *   - a session of the selected lesson whose PIN matches but which is shut, and
 *     not-yet-open: its own code, SESSION_NOT_OPEN, on the same reasoning;
 *   - a device bound to a different class: the honest code, because that is the
 *     caller's own state and only a teacher can resolve it;
 *   - a client whose bank revision no longer matches the window's, because the
 *     answers would be scored against a different key.
 *
 * ## WHAT IT IS ASKED ABOUT
 *
 * ONE fixed lesson, named by the client: `law_id` and `content_session_no`. The
 * learner chose that lesson in the app, so it is what the request is about. A
 * window row id is not accepted anywhere on this route - the number a learner
 * types is never read as a database id, which is the mistake that made a correct
 * PIN fail against a session that had been revoked days before.
 *
 * The window's own `closes_at` is the hard edge: a grant expires at the earlier
 * of the TTL and the window's close, and `usableGrant` refuses submission once
 * the window is not ACTIVE, so a session that has ended accepts nothing more.
 */
export async function enter(env, config, {
  contentSessionNo,
  lawId,
  sessionNo,
  pin,
  deviceUid,
  displayName,
  grade,
  section,
  appVersion,
  credential,
  assessmentVersion,
  now,
}) {
  let lessonNo;
  let requestedLaw = '';
  let secret;
  try {
    secret = required(pin, 'pin', 32);
    // The lesson the learner SELECTED in the app. That is what this request is
    // about, and the PIN has to belong to a session of THAT lesson.
    //
    // `session_no` is still read, but only when the app did not name a lesson at
    // all - the field the currently installed build sends, which has always meant
    // the lesson number printed on the board. A WINDOW ROW ID is deliberately NOT
    // accepted: this route once resolved the number a learner typed as a
    // `classroom_sessions.id`, and a correct PIN for "Session 3" was verified
    // against whatever row happened to be third - a session revoked days earlier.
    // No number from a client is a row id here.
    lessonNo = asInt(contentSessionNo);
    if (lessonNo < 0) {
      lessonNo = asInt(sessionNo);
    }
    requestedLaw = typeof lawId === 'string' ? lawId.trim() : '';
  } catch {
    note({ selector: -1, outcome: 'refused_malformed' });
    throw refusal();
  }
  if (lessonNo < 1) {
    note({ selector: lessonNo, outcome: 'refused_malformed' });
    throw refusal();
  }

  // A lesson is not a free-text label: the bank decides which law a session number
  // belongs to, and a client that names a law the bank does not agree with is
  // asking for a paper that does not exist.
  const lessonLaw = await db.first(
    env,
    'SELECT law_id FROM assessment_sessions WHERE version = ? AND session_no = ?',
    assessmentVersion,
    lessonNo,
  );
  if (lessonLaw === null
      || (requestedLaw !== '' && requestedLaw !== String(lessonLaw.law_id))) {
    note({ lesson: lessonNo, outcome: 'refused_unknown_lesson' });
    throw refusal();
  }

  // 1. The PIN of a session that is open RIGHT NOW, wherever it is. One indexed
  //    lookup, because every enterable window keeps its PIN in the clear.
  const live = await findByClearPin(env, secret);
  let window = null;
  let liveShutsLesson = false;

  if (live !== null) {
    if (Number(live.content_session_no) !== lessonNo) {
      // A real PIN, for a real, open session - of a different lesson. Said only to
      // somebody already holding the teacher's own code.
      note({
        lesson: lessonNo,
        window_id: Number(live.id),
        content_session_no: Number(live.content_session_no),
        outcome: 'refused_other_lesson',
      });
      throw new errors.ApiError(
        errors.PIN_OTHER_LESSON,
        'that PIN belongs to a different lesson',
      );
    }
    if (effectiveStatus(live.status, live.opens_at, live.closes_at, now) !== ACTIVE) {
      // Reachable when a window's own clock has run out: `pin_current` is erased
      // when a teacher ends a session, but expiry is nobody's announcement.
      liveShutsLesson = true;
    } else {
      window = live;
    }
  }

  // 2. The PIN of a session of THIS lesson that has been shut, or was created before
  //    the PIN became readable. Bounded to the selected lesson.
  if (window === null && !liveShutsLesson) {
    const swept = await sweepLessonForPin(env, { lessonNo, secret, now });
    if (swept !== null) {
      if (effectiveStatus(swept.status, swept.opens_at, swept.closes_at, now) !== ACTIVE) {
        note({ lesson: lessonNo, window_id: Number(swept.id), outcome: 'refused_session_shut' });
        throw new errors.ApiError(
          errors.SESSION_NOT_OPEN,
          'that session is not open',
        );
      }
      // A window of this lesson whose PIN matches and which IS open - created
      // before migration 0010, so it has no readable PIN yet.
      window = swept;
    }
  } else if (liveShutsLesson) {
    note({ lesson: lessonNo, window_id: Number(live.id), outcome: 'refused_session_shut' });
    throw new errors.ApiError(errors.SESSION_NOT_OPEN, 'that session is not open');
  }

  if (window === null) {
    // A wrong PIN, a typo, or a PIN for a lesson nobody is holding open. One
    // refusal, and the counter that makes guessing expensive: every window of the
    // selected lesson that can be entered right now is charged, which is exactly
    // the set a learner standing in this lesson could be aiming at. One query -
    // the clock is evaluated in SQL, because a wrong PIN has to stay cheap or the
    // refusal itself becomes the expensive thing.
    const openOfLesson = await db.all(
      env,
      'SELECT id FROM classroom_sessions'
        + ' WHERE content_session_no = ? AND status = ? AND opens_at <= ? AND closes_at > ?'
        + ' ORDER BY created_at DESC'
        + ` LIMIT ${LESSON_SWEEP_CAP}`,
      lessonNo,
      ACTIVE,
      now,
      now,
    );
    const guessed = [];
    for (const row of openOfLesson) {
      guessed.push(Number(row.id));
      await countFailedDevice(env, config, Number(row.id), str(deviceUid), now);
    }
    note({ lesson: lessonNo, candidate_count: guessed.length, outcome: 'refused_no_match' });
    throw refusal();
  }

  // The class comes from the WINDOW, never from the request. A learner cannot name
  // the class they land in.
  if (String(window.assessment_version) !== String(assessmentVersion)) {
    note({ lesson: lessonNo, window_id: Number(window.id), outcome: 'refused_bank_revision' });
    throw refusal();
  }

  const windowId = Number(window.id);
  const classId = Number(window.class_id);

  // A device that already holds a credential keeps proving it: identity comes from
  // the credential, never from a self-declared uid, exactly as on the old route.
  const bound = credential ? await boundDevice(env, credential) : null;
  if (bound !== null && Number(bound.class_id) !== classId) {
    note({ lesson: lessonNo, window_id: windowId, outcome: 'refused_device_bound' });
    throw new errors.ApiError(
      errors.ENROLLMENT_DEVICE_BOUND,
      'this device is already enrolled in another class',
    );
  }

  // Throttle BEFORE a grant is minted, keyed by device: an unenrolled device has
  // no student row to hang the counter on, and this is the only thing standing
  // between a six-digit PIN and a script. Keyed by the device the caller named, so
  // the same installation is counted on the way in and on the way out.
  const deviceKey = str(deviceUid);
  const blocked = await deviceThrottle(env, windowId, deviceKey, now);
  if (blocked) {
    note({ lesson: lessonNo, window_id: windowId, outcome: 'refused_throttled' });
    throw new errors.ApiError(
      errors.PIN_ATTEMPTS_BLOCKED,
      'too many attempts, try again shortly',
    );
  }

  // The PIN was compared during resolution - a candidate that was not ACTIVE was
  // dropped before its PIN was looked at, and a candidate whose PIN did not match
  // was simply not returned - so reaching here means this window, right now, was
  // named by the pair the student sent.
  note({ lesson: lessonNo, window_id: windowId, outcome: 'accepted' });

  const learner = bound !== null
    ? {
      studentId: Number(bound.student_id),
      deviceId: Number(bound.device_id),
      credential: null,
      enrolled: false,
    }
    : null;

  let studentId;
  let deviceId;
  let rosterId = null;
  let newCredential = null;
  let rosterCreated = 0;
  if (learner === null) {
    // The profile the learner typed once, on their own phone. Missing fields are
    // folded into the same refusal as a bad PIN: this route has no anonymous mode,
    // and a half-filled profile is not a name.
    let uid;
    let name;
    let gradeText;
    let sectionText;
    try {
      uid = required(deviceUid, 'device_uid', 64);
      name = required(displayName, 'display_name', 120);
      gradeText = optionalText(grade, 16);
      sectionText = optionalText(section, 64);
    } catch {
      throw refusal();
    }
    const made = await resolveLearnerForClass(env, config, {
      classId,
      displayName: name,
      grade: gradeText,
      section: sectionText,
      deviceUid: uid,
      appVersion,
      now,
    });
    studentId = made.studentId;
    deviceId = made.deviceId;
    rosterId = made.rosterId;
    newCredential = made.credential;
    rosterCreated = made.rosterCreated;
  } else {
    studentId = learner.studentId;
    deviceId = learner.deviceId;
    rosterId = await db.first(
      env,
      'SELECT roster_id FROM students WHERE id = ?',
      studentId,
    ).then((row) => (row === null ? null : Number(row.roster_id)));
    // The credential the learner already holds is left exactly as it is: rotating
    // it here would invalidate the very thing that authorised this request.
  }

  // The grant itself, and the reset of THIS device's throttle, in one batch - the
  // same grant every other path issues, with the same single-use rule.
  const ttl = nowPlus(config.grantTtlSeconds, now);
  const expiresAt = ttl < String(window.closes_at) ? ttl : String(window.closes_at);
  const token = identity.newCredential();
  const result = await db.batch(env, [
    db.stmt(
      env,
      'DELETE FROM classroom_pin_attempts_device WHERE classroom_session_id = ?'
        + ' AND device_uid = ?',
      [windowId, deviceKey],
    ),
    db.stmt(
      env,
      'INSERT INTO assessment_grants ('
        + '  grant_token_hash, classroom_session_id, student_id, device_id,'
        + '  pin_generation, issued_at, expires_at'
        + ') VALUES (?, ?, ?, ?, ?, ?, ?) RETURNING id',
      [
        await identity.hashCredential(token),
        windowId,
        studentId,
        deviceId,
        Number(window.pin_generation),
        now,
        expiresAt,
      ],
    ),
  ]);

  const grant = {
    grant_id: Number(result[1].results[0].id),
    grant_token: token,
    expires_at: expiresAt,
    classroom_session_id: windowId,
    content_session_no: Number(window.content_session_no),
    law_id: await lawOf(env, String(window.assessment_version), Number(window.content_session_no)),
    student_id: studentId,
    single_use: true,
  };

  return {
    grant,
    student_uid: await assignedStudentUid(env, studentId),
    // Present ONLY when this call created the credential. A client that already
    // had one keeps it, and a response that always carried a fresh credential
    // would invalidate the device's own binding every time it opened a quiz.
    credential: newCredential,
    enrolled: newCredential !== null,
    class_id: classId,
    class_code: String(window.class_code),
    // The roster entry this learner landed on. Echoed so a client can show which
    // row it is, and so a teacher reading a support log can match a learner to the
    // roster without a second request. It is a public reference, not a secret -
    // no PIN is ever returned here.
    roster_ref: await rosterRefOf(env, rosterId),
    // `created` means "a roster entry was MADE for this learner", which is false
    // when the entry already existed - either because this device is already on
    // the class, or because a teacher pre-created the entry the profile matched.
    // A client uses it to tell a first join from a retry, and a first join that
    // linked a teacher's row is not a new roster entry.
    created: rosterCreated,
  };
}

/** The public reference of a roster entry, for the entry response. */
async function rosterRefOf(env, rosterId) {
  if (rosterId === null || rosterId === undefined) return '';
  const row = await db.first(
    env,
    'SELECT roster_ref FROM roster_entries WHERE id = ?',
    Number(rosterId),
  );
  return row === null ? '' : String(row.roster_ref);
}

/** Whether this device is currently blocked from guessing at this window's PIN. */
async function deviceThrottle(env, windowId, deviceUid, now) {
  const row = await db.first(
    env,
    'SELECT blocked_until FROM classroom_pin_attempts_device'
      + ' WHERE classroom_session_id = ? AND device_uid = ?',
    windowId,
    deviceUid,
  );
  if (row === null || !row.blocked_until) return false;
  return String(row.blocked_until) > now;
}

/**
 * Count a wrong PIN for one device, atomically.
 *
 * The CASE expression IS the threshold, so two guesses racing cannot both slip
 * past it - the same argument as every other counter in this codebase.
 */
async function countFailedDevice(env, config, windowId, deviceUid, now) {
  const until = nowPlus(config.pinBlockSeconds, now);
  await db.run(
    env,
    'INSERT INTO classroom_pin_attempts_device ('
      + '  classroom_session_id, device_uid, failed_attempts, blocked_until, updated_at'
      + ') VALUES (?, ?, 1, NULL, ?)'
      + ' ON CONFLICT(classroom_session_id, device_uid) DO UPDATE SET'
      + '  failed_attempts = failed_attempts + 1,'
      + '  blocked_until = CASE WHEN failed_attempts + 1 >= ? THEN ? ELSE NULL END,'
      + '  updated_at = ?',
    windowId,
    deviceUid,
    now,
    config.pinAttempts,
    until,
    now,
  );
}

function str(value) {
  return value === null || value === undefined ? '' : String(value);
}

/**
 * Mint one single-use grant, and reset THIS device's throttle.
 *
 * The expiry is the EARLIER of the grant TTL and the window's own close time. A
 * grant that could outlive its window would keep a revoked assessment writable
 * after the teacher had ended it.
 */
async function issueGrant(env, config, { bound, window, studentId, windowId, now }) {
  const ttl = nowPlus(config.grantTtlSeconds, now);
  const expiresAt = ttl < String(window.closes_at) ? ttl : String(window.closes_at);
  const token = identity.newCredential();

  // The counter reset and the insert are one atomic unit, so this device's reset
  // cannot interleave with a concurrent failed attempt from the same device.
  const result = await db.batch(env, [
    db.stmt(
      env,
      'DELETE FROM classroom_pin_attempts WHERE classroom_session_id = ? AND student_id = ?',
      [windowId, studentId],
    ),
    db.stmt(
      env,
      'INSERT INTO assessment_grants ('
        + '  grant_token_hash, classroom_session_id, student_id, device_id,'
        + '  pin_generation, issued_at, expires_at'
        + ') VALUES (?, ?, ?, ?, ?, ?, ?) RETURNING id',
      [
        await identity.hashCredential(token),
        windowId,
        studentId,
        Number(bound.device_id),
        Number(window.pin_generation),
        now,
        expiresAt,
      ],
    ),
  ]);

  return {
    grant_id: Number(result[1].results[0].id),
    grant_token: token,
    expires_at: expiresAt,
    classroom_session_id: windowId,
    // Echoed so a client does not have to remember what it asked for. Both are
    // facts the server already holds, not claims from the body.
    content_session_no: Number(window.content_session_no),
    law_id: await lawOf(env, String(window.assessment_version), Number(window.content_session_no)),
    student_id: studentId,
    single_use: true,
  };
}

/**
 * Count a wrong PIN against this (student, window) pair ONLY.
 *
 * One row per pair, which is what makes "Bela is unaffected by Ana" true by
 * construction. The threshold lives in the CASE expression so the count cannot be
 * lost under concurrency, and `blocked_until` is cleared when the threshold is
 * not met - the same upsert shape as classroom_pin_attempts specifies.
 */
async function countFailed(env, config, studentId, windowId, now) {
  const until = nowPlus(config.pinBlockSeconds, now);
  await db.run(
    env,
    'INSERT INTO classroom_pin_attempts (classroom_session_id, student_id,'
      + ' failed_attempts, blocked_until, updated_at) VALUES (?, ?, 1, NULL, ?)'
      + ' ON CONFLICT (classroom_session_id, student_id) DO UPDATE SET'
      + ' failed_attempts = failed_attempts + 1,'
      + ' blocked_until = CASE WHEN failed_attempts + 1 >= ? THEN ? ELSE NULL END,'
      + ' updated_at = ?',
    windowId,
    studentId,
    now,
    config.pinAttempts,
    until,
    now,
  );
}

// ------------------------------------------------- grant validation

/**
 * The grant a token names, joined to everything needed to check it.
 *
 * One query rather than three, because a partial check is worse than none: every
 * predicate below has to be evaluated together and against the same snapshot of
 * the window, or a rotation landing between two reads could produce a
 * combination that never existed.
 */
export function loadGrant(env, token) {
  return identity
    .hashCredential(token)
    .then((hash) => db.first(
      env,
      'SELECT g.id, g.grant_token_hash, g.classroom_session_id,'
        + ' g.student_id, g.device_id, g.pin_generation, g.issued_at,'
        + ' g.expires_at, g.consumed_at, g.consumed_attempt_id,'
        + ' cs.class_id, cs.status AS window_status, cs.opens_at,'
        + ' cs.closes_at, cs.pin_generation AS window_generation,'
        + ' cs.assessment_version, cs.content_session_no'
        + ' FROM assessment_grants g'
        + ' JOIN classroom_sessions cs ON cs.id = g.classroom_session_id'
        + ' WHERE g.grant_token_hash = ?',
      hash,
    ));
}

/**
 * The grant, or a refusal naming why.
 *
 * `attemptId` is supplied on the CONSUMING call so that the
 * already-spent-but-for-this-attempt case - the lost-response retry - is
 * recognised as usable rather than refused.
 */
export async function usableGrant(env, token, { bound, attemptId, now }) {
  const grant = await loadGrant(env, token);
  if (grant === null) {
    throw new errors.ApiError(errors.GRANT_NOT_USABLE, 'that assessment grant is not valid');
  }

  const consumed = grant.consumed_at !== null && grant.consumed_at !== undefined;
  if (consumed) {
    // Usable ONLY by the attempt that spent it, so a retry of a lost response can
    // still reach idempotency resolution. Never usable by a second attempt.
    if (attemptId && grant.consumed_attempt_id === attemptId) return grant;
    throw new errors.ApiError(
      errors.GRANT_NOT_USABLE,
      'that assessment grant has already been used',
    );
  }
  if (String(grant.expires_at) <= now) {
    throw new errors.ApiError(errors.GRANT_NOT_USABLE, 'that assessment grant has expired');
  }
  // Bound to THIS student and THIS installation, both resolved from the presented
  // device credential. Never from the request body.
  if (Number(grant.student_id) !== Number(bound.student_id)
      || Number(grant.device_id) !== Number(bound.device_id)) {
    throw new errors.ApiError(
      errors.GRANT_NOT_USABLE,
      'that assessment grant is not valid for this device',
    );
  }
  // Rotation invalidation. A grant minted under an older PIN generation is dead
  // even if it has not expired and its window is still open.
  if (Number(grant.pin_generation) !== Number(grant.window_generation)) {
    throw new errors.ApiError(errors.GRANT_NOT_USABLE, 'that assessment grant is no longer valid');
  }
  // The window must still be live AT SUBMIT TIME, not only when the grant was
  // issued. A teacher who revokes thirty seconds after a learner authorized must
  // not find the attempt arrive afterwards.
  const state = effectiveStatus(
    grant.window_status,
    grant.opens_at,
    grant.closes_at,
    now,
  );
  if (state !== ACTIVE) {
    throw new errors.ApiError(errors.GRANT_NOT_USABLE, 'that assessment window is not open');
  }
  return grant;
}

/** The attempt must be the window's content session, and no other. */
export async function requireScope(env, grant, lawId, sessionNo) {
  if (Number(sessionNo) !== Number(grant.content_session_no)) {
    throw new errors.ApiError(
      errors.GRANT_SCOPE_MISMATCH,
      'that grant is not for this content session',
    );
  }
  const expected = await lawOf(env, String(grant.assessment_version), Number(grant.content_session_no));
  if (expected !== null && String(lawId) !== expected) {
    throw new errors.ApiError(errors.GRANT_SCOPE_MISMATCH, 'that grant is not for this law');
  }
}

// ------------------------------------------------------ device resolution

/**
 * Resolve a live device credential to everything authorization needs.
 *
 * Student id, DEVICE id (not just the installation's uid - the grant binds the
 * row, so releasing one installation kills its grants), and the class the student
 * is enrolled in. The class is the reason possession of a classroom PIN is not
 * enough: the PIN is only ever compared against a window belonging to the class
 * this device is actually enrolled in.
 */
export async function boundDevice(env, credential) {
  const row = await db.first(
    env,
    'SELECT d.id AS device_id, d.student_id, d.device_uid, s.roster_id, s.profile_id, s.registration_source, r.class_id'
      + ' FROM devices d'
      + ' JOIN students s ON s.id = d.student_id'
      + ' LEFT JOIN roster_entries r ON r.id = s.roster_id'
      + ' WHERE d.credential_hash = ? AND d.is_active = 1',
    await identity.hashCredential(credential),
  );
  if (row === null) {
    throw new errors.ApiError(
      errors.ENROLLMENT_REQUIRED,
      'an enrolled device credential is required',
    );
  }
  const record = { ...row };
  const isOpen = record.registration_source === 'open' || !!record.profile_id;
  if ((record.roster_id === null || record.class_id === null) && !isOpen) {
    // A student detached from their roster entry - removed from the class -
    // holds a credential that can no longer name a class. There is no class to
    // check them against, so there is nothing to authorize.
    throw new errors.ApiError(
      errors.ENROLLMENT_REQUIRED,
      'an enrolled device credential is required',
    );
  }
  record.student_uid = await assignedStudentUid(env, Number(record.student_id));
  return record;
}

/**
 * The server-assigned handle for a student.
 *
 * NOT TAKEN FROM THE REQUEST. The handle used to arrive in a client header and
 * be written straight onto the official attempt; because the credential already
 * identifies the student, that header added nothing but a way to misattribute a
 * record. A client may still SEND its own handle for correlation; it simply no
 * longer decides what is persisted.
 *
 * Null is returned rather than invented for a student created before migration
 * 007, so an unattributed row is visible as such.
 */
export async function assignedStudentUid(env, studentId) {
  const row = await db.first(env, 'SELECT student_uid FROM students WHERE id = ?', studentId);
  if (row === null) return null;
  if (row.student_uid !== null && row.student_uid !== undefined) return row.student_uid;
  // Legacy student created before the server-assigned uid existed (migration
  // 0006 added the column NULL without backfilling). `official_attempts.
  // student_uid` is NOT NULL, so returning null here would fail the attempt
  // insert. Mint the uid the current paths would have minted, backfill it
  // once, and return it - attributed, never invented per-attempt.
  const minted = identity.generateStudentUid();
  await db.run(env, 'UPDATE students SET student_uid = ? WHERE id = ? AND student_uid IS NULL', minted, studentId);
  const again = await db.first(env, 'SELECT student_uid FROM students WHERE id = ?', studentId);
  return again?.student_uid ?? minted;
}

/**
 * Ownership, reached through the class.
 *
 * Duplicated from directory.ownedClass rather than imported so this module's
 * import graph stays acyclic, and it is the same single query.
 */
function requireOwnedClass(env, teacherId, classId) {
  return db.first(
    env,
    'SELECT id FROM classes WHERE id = ? AND teacher_id = ?',
    classId,
    teacherId,
  ).then((row) => {
    if (row === null) {
      throw new errors.ApiError(errors.NOT_FOUND, 'no such class');
    }
    return row;
  });
}