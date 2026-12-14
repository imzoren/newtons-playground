/**
 * The directory: teachers, classes, rosters, students and devices.
 *
 * Ported from `backend/app/directory.py`. This module owns every identity
 * question the server answers, and it is deliberately strict about two things:
 *
 * **Teacher ownership is checked at every query, not once at the route.** A
 * method that reads a class by id takes the teacher id and the class id and
 * refuses anything that does not match both. There is no `getClassForAdmin` - a
 * helper that skipped the check would be the next thing somebody reached for in
 * an emergency.
 *
 * **Enrollment never attaches an installation to someone else's roster record.**
 *   - valid credentials, roster entry not holding a live device
 *         -> bound; the durable student is created the first time and reused
 *            every time after
 *   - valid credentials, roster entry already holding a live DIFFERENT device
 *         -> REFUSED. The existing binding is untouched. Recovery is a teacher
 *            releasing it, never a silent move.
 *   - valid credentials, the SAME device re-presenting them
 *         -> idempotent, but the credential IS rotated.
 *
 * Every failure returns the same error code, `ENROLLMENT_REFUSED`. A response
 * that distinguished "wrong PIN" from "unknown roster reference" would let a
 * caller walk the roster by error message.
 */

import * as errors from './errors.js';
import * as identity from './identity.js';
import * as db from './db.js';
import { nowIso, nowPlus, nowMinus } from './pysem.js';

// `join_enabled` is a BOOLEAN derived from whether a class PIN exists, never the
// PIN itself and never its hash. It is what the dashboard shows next to the rotate
// button, so a teacher can tell "students join with this code" from "this class has
// no code yet" without a read route ever carrying a secret.
const CLASS_PUBLIC = 'SELECT id, class_code, display_name, enrollment_status,'
  + ' is_archived, created_at,'
  + ' (enrollment_pin_hash IS NOT NULL) AS join_enabled FROM classes';

export { nowIso as now };

// ------------------------------------------------------------------ helpers

/** `_required` in directory.py. */
export function required(value, field, maximum) {
  if (typeof value !== 'string') {
    throw new errors.ApiError(errors.MISSING_FIELD, `${field} is missing`);
  }
  const text = value.trim();
  if (text === '') {
    throw new errors.ApiError(errors.MISSING_FIELD, `${field} is missing`);
  }
  return text.slice(0, maximum);
}

/**
 * `_optional` - a field the learner may leave blank, normalised to NULL.
 *
 * Grade and section are the two fields a learner is most likely to skip, and an
 * empty string is a trap for every comparison downstream: '' sorts before '9'
 * but is not equal to NULL in SQLite, so a blank section would file one learner
 * separately from a learner who genuinely has no section. One place decides that,
 * here, so nothing else has to think about it.
 */
export function optionalText(value, maximum) {
  if (typeof value !== 'string') return null;
  const text = value.trim();
  return text === '' ? null : text.slice(0, maximum);
}

/** `_check_password` in directory.py. */
export function checkPassword(password) {
  if (typeof password !== 'string' || password.length < identity.MIN_PASSWORD) {
    throw new errors.ApiError(
      errors.WEAK_PASSWORD,
      `a password must be at least ${identity.MIN_PASSWORD} characters`,
    );
  }
  if (password.length > identity.MAX_PASSWORD) {
    // Bounded so an unauthenticated caller cannot choose how expensive a
    // server-side hash is: PBKDF2 cost scales with input length.
    throw new errors.ApiError(
      errors.WEAK_PASSWORD,
      `a password must be at most ${identity.MAX_PASSWORD} characters`,
    );
  }
}

function tokenOf(authorization) {
  if (!authorization) return null;
  const trimmed = authorization.trimStart();
  const parts = trimmed.split(/\s+/, 2);
  if (parts.length !== 2 || parts[0].toLowerCase() !== 'bearer') return null;
  return parts[1].trim() || null;
}

// ------------------------------------------------------------------ teachers

const USERNAME_RE = /^[a-z0-9][a-z0-9._-]{2,29}$/;

/**
 * Normalise an optional teacher username. Usernames are login identifiers,
 * stored lower-cased and unique case-insensitively by a partial unique index.
 * Null/empty means "no username assigned" (legacy email-only accounts).
 */
export function normaliseUsername(value) {
  if (value === null || value === undefined || String(value).trim() === '') return null;
  const username = required(value, 'username', 30).toLowerCase();
  if (!USERNAME_RE.test(username)) {
    throw new errors.ApiError(
      errors.INVALID_USERNAME,
      'username must be 3-30 characters: letters, digits, dot, underscore or hyphen, starting with a letter or digit',
    );
  }
  return username;
}

export async function createTeacher(env, config, email, displayName, password, username = null) {
  const normalisedEmail = required(email, 'email', 254);
  if (!normalisedEmail.includes('@')) {
    throw new errors.ApiError(errors.INVALID_EMAIL, 'not an email address');
  }
  const name = required(displayName, 'display_name', 120);
  const normalisedUsername = normaliseUsername(username);
  checkPassword(password);

  const passwordHash = await identity.hashSecret(password, config.pbkdf2Iterations);
  try {
    const result = await db.run(
      env,
      'INSERT INTO teachers (email, username, display_name, password_hash, created_at)'
        + " VALUES (lower(?), ?, ?, ?, ?)",
      normalisedEmail,
      normalisedUsername,
      name,
      passwordHash,
      nowIso(),
    );
    return await teacherPublic(env, Number(result.meta.last_row_id));
  } catch (error) {
    // Deliberately does not confirm that the address is taken. Whether a teacher
    // exists is not a caller's business either.
    if (db.isConstraintError(error)) {
      throw new errors.ApiError(errors.TEACHER_TAKEN, 'that teacher could not be created');
    }
    throw error;
  }
}

export async function teacherPublic(env, teacherId) {
  const row = await db.first(
    env,
    'SELECT id, email, username, display_name, created_at FROM teachers WHERE id = ?',
    teacherId,
  );
  return row ?? {};
}

/**
 * Verify a teacher and issue a session.
 *
 * The identifier may be a username or, for backward compatibility with
 * existing accounts/clients, an email address. Usernames never contain '@'
 * (enforced at creation), so the presence of '@' selects the email path.
 *
 * Lockout is checked AFTER the password is verified, and a wrong password, an
 * unknown identifier and a disabled account are the same refusal in the same words.
 */
export async function authenticateTeacher(env, config, identifier, password) {
  const now = nowIso();
  const field = typeof identifier === 'string' && identifier.includes('@') ? 'email' : 'username';
  const ident = required(identifier, field, 254);
  checkPassword(password);

  const byEmail = ident.includes('@');
  const row = await db.first(
    env,
    'SELECT id, password_hash, is_disabled, failed_logins, last_failed_at'
      + (byEmail
        ? ' FROM teachers WHERE lower(email) = lower(?)'
        : ' FROM teachers WHERE lower(username) = lower(?)'),
    ident,
  );

  // A uniform refusal first: no "no such teacher", no "account disabled".
  if (row === null || !(await identity.verifySecret(password, row.password_hash))) {
    await recordFailedLogin(env, row, now);
    throw new errors.ApiError(errors.BAD_CREDENTIALS, 'those credentials were not accepted');
  }
  // Disabled is checked only AFTER the password is known good, so a caller who
  // does not know the password never learns the state.
  if (Number(row.is_disabled) === 1) {
    throw new errors.ApiError(errors.BAD_CREDENTIALS, 'those credentials were not accepted');
  }
  if (isLoginLocked(config, row, now)) {
    throw new errors.ApiError(errors.LOGIN_LOCKED, 'too many failed attempts, try again later');
  }

  const token = identity.newCredential();
  const expires = nowPlus(config.sessionTtlSeconds, now);
  const tokenHash = await identity.hashCredential(token);

  // Both statements in one atomic batch: a session row is never created without
  // the counter reset that permits the next attempt.
  await db.batch(env, [
    db.stmt(
      env,
      'INSERT INTO teacher_sessions (teacher_id, token_hash, expires_at, created_at)'
        + ' VALUES (?, ?, ?, ?)',
      [row.id, tokenHash, expires, now],
    ),
    db.stmt(
      env,
      'UPDATE teachers SET failed_logins = 0, last_failed_at = NULL WHERE id = ?',
      [row.id],
    ),
  ]);

  return {
    access_token: token,
    expires_at: expires,
    teacher_id: Number(row.id),
    teacher: await teacherPublic(env, Number(row.id)),
  };
}

/** Resolve a bearer token to the teacher it belongs to, or refuse. */
export async function authTeacher(env, authorization) {
  if (!authorization) {
    throw new errors.ApiError(errors.NOT_AUTHENTICATED, 'no session token');
  }
  const token = tokenOf(authorization);
  if (token === null) {
    throw new errors.ApiError(errors.NOT_AUTHENTICATED, 'malformed session token');
  }

  const session = await db.first(
    env,
    'SELECT teacher_id, expires_at, revoked_at FROM teacher_sessions WHERE token_hash = ?',
    await identity.hashCredential(token),
  );
  if (session === null) {
    throw new errors.ApiError(errors.NOT_AUTHENTICATED, 'session not valid');
  }
  if (String(session.expires_at) <= nowIso()) {
    throw new errors.ApiError(errors.SESSION_EXPIRED, 'session expired');
  }
  if (session.revoked_at !== null && session.revoked_at !== undefined) {
    throw new errors.ApiError(errors.NOT_AUTHENTICATED, 'session ended');
  }
  // A disabled teacher's existing sessions die with the disable: checking
  // only at login would leave up to SESSION_TTL of access after revocation.
  const teacher = await db.first(
    env,
    'SELECT is_disabled FROM teachers WHERE id = ?',
    Number(session.teacher_id),
  );
  if (teacher === null || Number(teacher.is_disabled) === 1) {
    throw new errors.ApiError(errors.NOT_AUTHENTICATED, 'session not valid');
  }
  return teacherPublic(env, Number(session.teacher_id));
}

export async function revokeSession(env, authorization) {
  const token = tokenOf(authorization);
  if (token === null) return;
  await db.run(
    env,
    'UPDATE teacher_sessions SET revoked_at = ? WHERE token_hash = ?',
    nowIso(),
    await identity.hashCredential(token),
  );
}

/**
 * Change a teacher's OWN password.
 *
 * ## WHAT HAPPENS, IN ORDER
 *
 *   1. the CURRENT password is verified against the stored hash,
 *   2. the NEW password is measured by the same rule every other password is,
 *   3. the new hash is written with the SAME hashing the server uses
 *      everywhere else - never in the clear, never in a log, never in a
 *      response,
 *   4. every OTHER session for this teacher is revoked.
 *
 * ## WHY THE CURRENT PASSWORD IS ASKED FOR
 *
 * A session token is a BEARER credential: whoever holds it can already read
 * everything this teacher can read. Letting a password be changed with only
 * that token would turn a stolen session into permanent access to the
 * account. The current password is the second thing a caller must have.
 *
 * ## WHY THE OTHER SESSIONS GO, AND THIS ONE STAYS
 *
 * A password change is usually the answer to "I think somebody else has my
 * password", so every OTHER device is signed out. The device doing the change
 * stays signed in: a person who has just proved they know the password is not
 * asked to sign in again in the same breath.
 *
 * ## WHAT IS NOT COUNTED
 *
 * A wrong current password here does NOT touch `failed_logins`. That counter
 * exists to slow down guessing from the outside. This route is already behind
 * a valid session, and counting here could lock a teacher out of the account
 * they are signed in to.
 */
export async function changePassword(
  env,
  config,
  teacherId,
  authorization,
  currentPassword,
  newPassword,
) {
  // Both are measured by the same rule, so a password that could never have
  // been set is never accepted here either.
  checkPassword(currentPassword);
  checkPassword(newPassword);

  const row = await db.first(
    env,
    'SELECT id, password_hash FROM teachers WHERE id = ?',
    teacherId,
  );
  if (row === null) {
    throw new errors.ApiError(errors.NOT_FOUND, 'no such teacher');
  }
  if (!(await identity.verifySecret(currentPassword, row.password_hash))) {
    throw new errors.ApiError(
      errors.BAD_CREDENTIALS,
      'your current password was not accepted',
    );
  }
  if (await identity.verifySecret(newPassword, row.password_hash)) {
    throw new errors.ApiError(
      errors.WEAK_PASSWORD,
      'the new password must be different from the current one',
    );
  }

  const hash = await identity.hashSecret(newPassword, config.pbkdf2Iterations);
  const token = tokenOf(authorization);
  const currentHash = token === null ? '' : await identity.hashCredential(token);

  // The new hash and the revocation are ONE batch: a password change that
  // left the other sessions alive would be a password change that did not do
  // the one thing it was asked to do.
  const results = await db.batch(env, [
    db.stmt(env, 'UPDATE teachers SET password_hash = ? WHERE id = ?', [hash, teacherId]),
    db.stmt(
      env,
      'UPDATE teacher_sessions SET revoked_at = ?'
        + ' WHERE teacher_id = ? AND revoked_at IS NULL AND token_hash != ?',
      [nowIso(), teacherId, currentHash],
    ),
  ]);

  return {
    changed: true,
    sessions_revoked: db.changesOf(results[1]),
    // The teacher who made the change stays signed in on this device.
    current_session_kept: true,
  };
}

async function recordFailedLogin(env, row, now) {
  if (row === null) {
    // No such teacher. Counting the failure nowhere means a caller can always
    // keep guessing at an address that does not exist, which is a cost to the
    // server rather than a risk to a real account.
    return;
  }
  await db.run(
    env,
    'UPDATE teachers SET failed_logins = failed_logins + 1, last_failed_at = ?'
      + ' WHERE id = ?',
    now,
    row.id,
  );
}

function isLoginLocked(config, row, now) {
  const attempts = Number(row.failed_logins);
  if (attempts < identity.loginLockoutThreshold(config)) return false;
  const last = row.last_failed_at;
  if (!last) return attempts >= identity.loginLockoutHardThreshold(config);
  return String(last) > nowMinus(config.loginLockoutSeconds, now);
}

// ------------------------------------------------------------------- classes

/**
 * Create a class, with its enrollment PIN.
 *
 * The PIN is minted here and handed to the teacher exactly once. It is stored as
 * a hash and never again available to anyone - including the teacher, who rotates
 * it rather than recovers it, which is the same rule the roster and classroom PINs
 * have always followed.
 *
 * The PIN is returned SEPARATELY from the class record, deliberately. The class
 * record is what every read route returns, forever; putting a one-time secret in
 * it would mean one careless spread of that shape into a SELECT and every
 * subsequent read of any class leaks a live PIN. A sibling key cannot leak that
 * way, because no read route produces it.
 */
export async function createClass(env, config, teacherId, displayName) {
  const name = required(displayName, 'display_name', 120);
  const pin = identity.generatePin();
  const pinHash = await identity.hashSecret(pin, config.pbkdf2Iterations);

  // Retry on the (astronomically unlikely) code collision rather than surfacing
  // it: a class code is a public identifier and its uniqueness is the database's
  // job, not the caller's concern.
  for (let attempt = 0; attempt < 6; attempt += 1) {
    const code = identity.generateClassCode();
    try {
      const result = await db.run(
        env,
        'INSERT INTO classes (teacher_id, class_code, display_name,'
          + " enrollment_status, enrollment_pin_hash, created_at)"
          + " VALUES (?, ?, ?, 'open', ?, ?)",
        teacherId,
        code,
        name,
        pinHash,
        nowIso(),
      );
      return {
        class: await classPublic(env, Number(result.meta.last_row_id)),
        enrollment_pin: pin,
      };
    } catch (error) {
      if (!db.isConstraintError(error)) throw error;
    }
  }
  throw new errors.ApiError(errors.INTERNAL, 'could not allocate a class code');
}

/**
 * Issue a fresh class enrollment PIN and clear any block.
 *
 * Also the switch that turns self-enrollment ON for a class created before this
 * existed: its `enrollment_pin_hash` is NULL, which means "no class PIN yet", and
 * rotating is how a teacher gets one. Every existing class keeps working through
 * its per-learner roster PINs either way.
 */
export async function rotateEnrollmentPin(env, config, teacherId, classId) {
  await ownedClass(env, teacherId, classId);
  const pin = identity.generatePin();
  const pinHash = await identity.hashSecret(pin, config.pbkdf2Iterations);
  await db.run(
    env,
    'UPDATE classes SET enrollment_pin_hash = ?,'
      + ' enrollment_pin_generation = enrollment_pin_generation + 1,'
      + ' enrollment_pin_attempts = 0, enrollment_pin_blocked = 0'
      + ' WHERE id = ?',
    pinHash,
    classId,
  );
  return { pin, refreshed: true };
}

/** Whether this class has a class-level PIN students can join with. */
export async function classJoinEnabled(env, teacherId, classId) {
  const row = await db.first(
    env,
    'SELECT enrollment_pin_hash IS NOT NULL AS has_pin FROM classes'
      + ' WHERE id = ? AND teacher_id = ?',
    classId,
    teacherId,
  );
  return row !== null && Number(row.has_pin) === 1;
}

export async function classPublic(env, classId) {
  const row = await db.first(env, `${CLASS_PUBLIC} WHERE id = ?`, classId);
  return row ?? {};
}

export async function listClasses(env, teacherId) {
  return db.all(
    env,
    'SELECT c.id, c.class_code, c.display_name, c.enrollment_status,'
      + ' c.is_archived, c.created_at,'
      + ' (c.enrollment_pin_hash IS NOT NULL) AS join_enabled,'
      + ' (SELECT COUNT(*) FROM roster_entries r WHERE r.class_id = c.id) AS roster_size,'
      // How many official results this class has produced, so a class card can
      // say what is in it without opening it.
      + ' (SELECT COUNT(*) FROM official_attempts o'
      + '   JOIN students s ON s.id = o.student_id'
      + '   JOIN roster_entries r2 ON r2.id = s.roster_id'
      + '   WHERE r2.class_id = c.id) AS result_count'
      + ' FROM classes c WHERE c.teacher_id = ? AND c.is_archived = 0'
      + ' ORDER BY c.created_at DESC',
    teacherId,
  );
}

/**
 * A class the caller must own, or a refusal.
 *
 * Refuses with NOT_FOUND rather than FORBIDDEN: answering "that class exists
 * but is not yours" tells another teacher's roster size, which is none of their
 * business.
 */
export async function ownedClass(env, teacherId, classId) {
  const row = await db.first(
    env,
    'SELECT id, teacher_id, class_code, display_name, enrollment_status,'
      + ' is_archived FROM classes WHERE id = ? AND teacher_id = ?',
    classId,
    teacherId,
  );
  if (row === null) {
    throw new errors.ApiError(errors.NOT_FOUND, 'no such class');
  }
  return row;
}

export async function updateClass(env, teacherId, classId, {
  displayName,
  enrollmentStatus,
  isArchived,
}) {
  const existing = await ownedClass(env, teacherId, classId);
  let name = existing.display_name;
  let status = existing.enrollment_status;
  if (displayName !== undefined && displayName !== null) {
    name = required(displayName, 'display_name', 120);
  }
  if (enrollmentStatus !== undefined && enrollmentStatus !== null) {
    if (enrollmentStatus !== 'open' && enrollmentStatus !== 'closed') {
      throw new errors.ApiError(
        errors.INVALID_STATUS,
        'enrollment_status must be open or closed',
      );
    }
    status = enrollmentStatus;
  }
  const archived = isArchived === undefined || isArchived === null
    ? null
    : (isArchived ? 1 : 0);

  await db.run(
    env,
    'UPDATE classes SET display_name = ?, enrollment_status = ?,'
      + ' is_archived = COALESCE(?, is_archived) WHERE id = ?',
    name,
    status,
    archived,
    classId,
  );
  return classPublic(env, classId);
}

// -------------------------------------------------------------------- roster

export async function addRosterEntry(env, config, teacherId, classId, displayName,
  { grade = null, section = null } = {}) {
  await ownedClass(env, teacherId, classId);
  const name = required(displayName, 'display_name', 120);
  const gradeText = optionalText(grade, 16);
  const sectionText = optionalText(section, 64);
  // The PIN is generated here and returned exactly once. It is stored as a hash
  // and never again available to anyone, including the teacher - a teacher who
  // loses it reissues rather than recovers.
  const pin = identity.generatePin();
  const pinHash = await identity.hashSecret(pin, config.pbkdf2Iterations);

  for (let attempt = 0; attempt < 6; attempt += 1) {
    const ref = identity.generateRosterRef();
    try {
      await db.run(
        env,
        'INSERT INTO roster_entries (class_id, roster_ref, display_name, grade,'
          + ' section, pin_hash, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
        classId,
        ref,
        name,
        gradeText,
        sectionText,
        pinHash,
        nowIso(),
      );
      const entry = await rosterEntryPublic(env, classId, ref);
      const klass = await classPublic(env, classId);
      return { ...entry, pin, class_code: klass.class_code };
    } catch (error) {
      if (!db.isConstraintError(error)) throw error;
    }
  }
  throw new errors.ApiError(errors.INTERNAL, 'could not allocate a roster code');
}

export async function rosterEntryPublic(env, classId, rosterRef) {
  const row = await db.first(
    env,
    'SELECT id, roster_ref, display_name, grade, section, link_blocked, auto_created,'
      + ' created_at FROM roster_entries WHERE class_id = ? AND roster_ref = ?',
    classId,
    rosterRef,
  );
  return row ?? {};
}

/**
 * The roster, in classroom order.
 *
 * The sort used to be `created_at DESC`, which was fine when a teacher typed
 * thirty names into a form and wrong the moment students enrol themselves: the
 * order then reflected thirty separate moments in time and told the teacher
 * nothing about who is sitting in front of them. It is now grade, then section,
 * then name - which is how a teacher reads a room, and is stable as new learners
 * arrive instead of reshuffling every time one joins.
 *
 * Grade sorts NUMERICALLY, not as text. Text sorting puts "11" before "9", which
 * is the single most embarrassing way a grade-ordered list can be wrong, and it is
 * wrong in exactly the situation a teacher will notice. A grade that is not a
 * number ("K", "Grade 8") sorts after every numeric one rather than being guessed
 * at, and a missing grade sorts last again - an unknown is not a year 9.
 *
 * `COALESCE(..., '')` in the ORDER BY rather than in the SELECT: the blank fields
 * still come back as NULL (so the dashboard can distinguish "no grade recorded"
 * from "grade 0"), but they sort together instead of interleaving.
 */
export async function listRoster(env, teacherId, classId) {
  await ownedClass(env, teacherId, classId);
  return db.all(
    env,
    'SELECT r.id, r.roster_ref, r.display_name, r.grade, r.section,'
      + ' r.link_blocked, r.link_attempts, r.created_at, r.auto_created,'
      + ' s.id AS student_id, s.student_uid,'
      + ' (SELECT COUNT(*) FROM devices d WHERE d.student_id = s.id'
      + '  AND d.is_active = 1) AS active_device_count'
      + ' FROM roster_entries r LEFT JOIN students s ON s.roster_id = r.id'
      + ' WHERE r.class_id = ?'
      + ' ORDER BY CASE'
      + "   WHEN r.grade GLOB '[0-9]*' THEN CAST(r.grade AS INTEGER)"
      + '   ELSE 999999 END,'
      + " COALESCE(r.grade, ''), COALESCE(r.section, ''),"
      + ' lower(r.display_name), r.created_at',
    classId,
  );
}

export async function ownedRosterEntry(env, teacherId, classId, rosterId) {
  await ownedClass(env, teacherId, classId);
  const row = await db.first(
    env,
    'SELECT r.id, r.roster_ref, r.display_name, r.link_blocked, r.link_attempts'
      + ' FROM roster_entries r WHERE r.id = ? AND r.class_id = ?',
    rosterId,
    classId,
  );
  if (row === null) {
    throw new errors.ApiError(errors.NOT_FOUND, 'no such roster entry');
  }
  return row;
}

/**
 * Rename a roster entry, and optionally set its grade and section.
 *
 * Grade and section are TEACHER-MANAGED values (decision D7): the learner's
 * own device profile is display-only, and this is the one write that sets
 * what the dashboard reports. An absent field leaves the stored value alone,
 * so an older client that only renames a student cannot blank the reporting
 * columns - the merge is explicit rather than "overwrite with whatever came
 * in".
 *
 * Both writes stay in one atomic batch: a roster entry and the student it
 * links to must never disagree about who this is.
 */
export async function renameRosterEntry(env, teacherId, classId, rosterId, displayName,
  { grade = undefined, section = undefined } = {}) {
  const entry = await ownedRosterEntry(env, teacherId, classId, rosterId);
  // A PATCH is a PARTIAL update: a field that is absent keeps its stored
  // value, so a teacher can correct a grade without re-typing the name. The
  // name is validated only when it is actually being changed.
  const name = displayName === undefined || displayName === null
    ? entry.display_name
    : required(displayName, 'display_name', 120);
  const sets = ['display_name = ?'];
  const params = [name];
  if (grade !== undefined) {
    sets.push('grade = ?');
    params.push(optionalText(grade, 16));
  }
  if (section !== undefined) {
    sets.push('section = ?');
    params.push(optionalText(section, 64));
  }
  params.push(rosterId);
  await db.batch(env, [
    db.stmt(env, `UPDATE roster_entries SET ${sets.join(', ')} WHERE id = ?`, params),
    db.stmt(env, 'UPDATE students SET display_name = ? WHERE roster_id = ?', [name, entry.id]),
  ]);
  return rosterEntryPublic(env, classId, entry.roster_ref);
}

/** Issue a fresh PIN and clear any link block, in one transaction. */
export async function reissuePin(env, config, teacherId, classId, rosterId) {
  const entry = await ownedRosterEntry(env, teacherId, classId, rosterId);
  const pin = identity.generatePin();
  const pinHash = await identity.hashSecret(pin, config.pbkdf2Iterations);
  await db.run(
    env,
    'UPDATE roster_entries SET pin_hash = ?, link_blocked = 0, link_attempts = 0'
      + ' WHERE id = ?',
    pinHash,
    rosterId,
  );
  return { pin, refreshed: true, roster_ref: entry.roster_ref };
}

export async function deleteRosterEntry(env, teacherId, classId, rosterId) {
  await ownedRosterEntry(env, teacherId, classId, rosterId);
  // ON DELETE SET NULL detaches the student from this roster entry but keeps the
  // student and every attempt they made. What is deleted is the teacher's record
  // of who this is, not the learner's history.
  await db.batch(env, [
    db.stmt(env, 'UPDATE students SET roster_id = NULL WHERE roster_id = ?', [rosterId]),
    db.stmt(env, 'DELETE FROM roster_entries WHERE id = ?', [rosterId]),
  ]);
}

/**
 * Release the live device binding. The documented recovery path.
 *
 * Deactivating the device does NOT delete the student, so a fresh install can
 * enroll with the same PIN and be bound to the same student record - the
 * learner's earlier attempts stay theirs.
 */
export async function releaseDevice(env, teacherId, classId, rosterId) {
  const entry = await ownedRosterEntry(env, teacherId, classId, rosterId);
  const now = nowIso();
  const results = await db.batch(env, [
    db.stmt(
      env,
      'UPDATE devices SET is_active = 0, last_seen_at = ? WHERE student_id ='
        + ' (SELECT id FROM students WHERE roster_id = ?) AND is_active = 1',
      [now, rosterId],
    ),
    db.stmt(
      env,
      'UPDATE roster_entries SET link_attempts = 0, link_blocked = 0 WHERE id = ?',
      [rosterId],
    ),
  ]);
  return { released: db.changesOf(results[0]), roster_ref: entry.roster_ref };
}

// ---------------------------------------------------------------- enrollment

/**
 * The student an installation is bound to, or null.
 *
 * Deliberately NOT filtered on `is_active`: this is the history question
 * ("which student did this installation belong to?"), and a released device
 * still answers it.
 */
export async function studentForDevice(env, deviceUid) {
  return db.first(
    env,
    'SELECT s.id, s.id AS student_id, s.roster_id, s.display_name, s.created_at'
      + ' FROM devices d JOIN students s ON s.id = d.student_id'
      + ' WHERE d.device_uid = ?',
    deviceUid,
  );
}

/**
 * Bind an installation to a roster record, or refuse uniformly.
 *
 * Every failure returns ENROLLMENT_REFUSED. Unknown class, unknown roster
 * reference, wrong PIN, blocked entry, and a roster entry already holding a live
 * device are indistinguishable to a caller, which is what stops the roster being
 * walked by error message.
 */
export async function enroll(env, config, {
  classCode,
  rosterRef,
  pin,
  deviceUid,
  appVersion,
}) {
  const now = nowIso();

  // A malformed credential field is folded into the same refusal rather than
  // answered with MISSING_FIELD: "this field was absent" is itself a way to
  // tell one failure mode from another, and uniform is the point.
  let code;
  let ref;
  let secret;
  let uid;
  try {
    code = required(classCode, 'class_code', 64);
    ref = required(rosterRef, 'roster_ref', 32);
    secret = required(pin, 'pin', 32);
    uid = required(deviceUid, 'device_uid', 64);
  } catch {
    throw new errors.ApiError(errors.ENROLLMENT_REFUSED, 'enrollment was refused');
  }

  const klass = await db.first(
    env,
    'SELECT id, teacher_id, enrollment_status FROM classes WHERE class_code = ?',
    code,
  );
  let entry = null;
  if (klass !== null && klass.enrollment_status === 'open') {
    entry = await db.first(
      env,
      'SELECT id, class_id, pin_hash, link_blocked, link_attempts'
        + ' FROM roster_entries WHERE class_id = ? AND roster_ref = ?',
      klass.id,
      ref,
    );
  }

  const pinOk = entry !== null
    && Number(entry.link_blocked) !== 1
    && await identity.verifySecret(secret, entry.pin_hash);

  if (klass === null || entry === null || !pinOk) {
    await countFailedLink(env, config, klass, entry, now);
    throw new errors.ApiError(errors.ENROLLMENT_REFUSED, 'enrollment was refused');
  }

  const holder = await activeDeviceHolder(env, entry.id);
  if (holder !== null && holder.device_uid !== uid) {
    // A live installation already holds this roster entry. Refused, and the
    // existing binding is left exactly as it is: an official assessment record
    // must never be silently handed to a new device.
    await countFailedLink(env, config, klass, entry, now);
    throw new errors.ApiError(errors.ENROLLMENT_REFUSED, 'enrollment was refused');
  }

  const credential = identity.newCredential();
  const credentialHash = await identity.hashCredential(credential);

  let studentId;
  if (holder !== null) {
    // The same installation re-presenting: idempotent in EFFECT - the binding
    // and the student do not change - but the credential IS ROTATED.
    //
    // It has to be. A credential is minted above and returned to the caller; if
    // only last_seen_at were updated, credential_hash would keep pointing at the
    // PREVIOUS token and every later request would come back
    // ENROLLMENT_REQUIRED, which reads exactly like a released device.
    studentId = Number(holder.student_id);
    await db.batch(env, [
      db.stmt(
        env,
        'UPDATE devices SET last_seen_at = ?, app_version = ?, credential_hash = ?'
          + ' WHERE id = ?',
        [now, appVersion ?? null, credentialHash, holder.id],
      ),
      db.stmt(
        env,
        'UPDATE roster_entries SET link_attempts = 0, link_blocked = 0 WHERE id = ?',
        [entry.id],
      ),
    ]);
  } else {
    studentId = await studentForRoster(env, entry.id);
    if (studentId === null) {
      const created = await db.first(
        env,
        'INSERT INTO students (roster_id, display_name, student_uid, created_at)'
          + ' VALUES (?, (SELECT display_name FROM roster_entries WHERE id = ?), ?, ?)'
          + ' RETURNING id',
        entry.id,
        entry.id,
        identity.generateStudentUid(),
        now,
      );
      studentId = Number(created.id);
    }

    // Is this installation known at all? It can be, and that is ORDINARY: a
    // teacher released the binding and the same phone enrolls again. The row is
    // still there with is_active = 0, and devices.device_uid is UNIQUE - so a
    // second INSERT would raise, which surfaced as a 500 when a teacher did
    // exactly what the dashboard offers them.
    //
    // So a RELEASED device belonging to THIS student is reactivated with a fresh
    // credential, keeping its identity and its history. A released device
    // belonging to somebody ELSE is refused: that is a shared phone changing
    // hands.
    const known = await db.first(
      env,
      'SELECT id, student_id FROM devices WHERE device_uid = ?',
      uid,
    );

    const statements = [];
    if (known === null) {
      statements.push(db.stmt(
        env,
        'INSERT INTO devices (student_id, device_uid, credential_hash, app_version,'
          + ' first_seen_at, last_seen_at) VALUES (?, ?, ?, ?, ?, ?)',
        [studentId, uid, credentialHash, appVersion ?? null, now, now],
      ));
    } else if (Number(known.student_id) !== studentId) {
      throw new errors.ApiError(errors.ENROLLMENT_REFUSED, 'enrollment was refused');
    } else {
      // Same installation, same student, previously released. `first_seen_at` is
      // left alone: it is when this device was first ever known, and overwriting
      // it would age the installation's record on every rejoin.
      statements.push(db.stmt(
        env,
        'UPDATE devices SET credential_hash = ?, is_active = 1, app_version = ?,'
          + ' last_seen_at = ? WHERE id = ?',
        [credentialHash, appVersion ?? null, now, known.id],
      ));
    }
    statements.push(db.stmt(
      env,
      'UPDATE roster_entries SET link_attempts = 0, link_blocked = 0 WHERE id = ?',
      [entry.id],
    ));
    await db.batch(env, statements);
  }

  const profile = await db.first(
    env,
    'SELECT r.display_name, r.grade, r.section, s.created_at'
      + ' FROM roster_entries r LEFT JOIN students s ON s.roster_id = r.id'
      + ' WHERE r.id = ?',
    entry.id,
  );
  return {
    credential,
    teacher_id: Number(klass.teacher_id),
    class_id: Number(klass.id),
    class_code: code,
    student_id: studentId,
    roster_ref: ref,
    display_name: profile?.display_name ?? null,
    grade: profile?.grade ?? null,
    section: profile?.section ?? null,
    created_at: profile?.created_at ?? null,
  };
}

// --------------------------------------------------- the learner record itself

/**
 * Make a learner exist on a class, from a saved profile and a device identity.
 *
 * ## ONE implementation, because there are now TWO authorisations
 *
 * A learner can be put on a roster by presenting the CLASS PIN, or by presenting
 * an open SESSION PIN on this class's window. Those are different secrets with
 * different owners, but the thing they grant is the same - "this device may be on
 * this class's roster as itself" - and the rules around that (one student per
 * device, one device per student, find-or-create on the profile, never steal a
 * roster entry from somebody already using it) must not be allowed to drift
 * between them. So both paths call this.
 *
 * ## What it guarantees
 *
 *   - a device already bound to THIS class gets its credential rotated and its
 *     binding refreshed, and nothing is created (idempotent by effect);
 *   - a device bound to ANOTHER class is refused with the honest code, because a
 *     shared phone changing hands is a teacher's decision, not a lookup;
 *   - a device whose roster entry was deleted keeps its student row and its
 *     history, and is re-adopted rather than replaced;
 *   - a matching unclaimed roster entry is linked; otherwise one is made;
 *   - `created` says whether a roster entry was made, so a caller can tell a
 *     first join from a retry.
 *
 * Returns `{ studentId, rosterId, deviceId, credential, created }`.
 */
export async function resolveLearnerForClass(env, config, {
  classId,
  displayName,
  grade,
  section,
  deviceUid,
  appVersion,
  now,
}) {
  const bound = await db.first(
    env,
    'SELECT d.id AS device_id, d.student_id, d.is_active, s.roster_id'
      + ' FROM devices d JOIN students s ON s.id = d.student_id'
      + ' WHERE d.device_uid = ?',
    deviceUid,
  );

  // `is_active` is deliberately not consulted: a released device is exactly the
  // case this must heal, since the teacher released it so the same phone could
  // join again.
  const hasRoster = bound !== null
    && bound.roster_id !== null
    && bound.roster_id !== undefined;

  if (hasRoster) {
    const currentClass = await db.first(
      env,
      'SELECT class_id FROM roster_entries WHERE id = ?',
      Number(bound.roster_id),
    );
    if (currentClass !== null && Number(currentClass.class_id) !== Number(classId)) {
      throw new errors.ApiError(
        errors.ENROLLMENT_DEVICE_BOUND,
        'this device is already enrolled in another class',
      );
    }
    const credential = identity.newCredential();
    await db.batch(env, [
      db.stmt(
        env,
        'UPDATE devices SET credential_hash = ?, app_version = ?, is_active = 1,'
          + ' last_seen_at = ? WHERE id = ?',
        [
          await identity.hashCredential(credential),
          appVersion ?? null,
          now,
          Number(bound.device_id),
        ],
      ),
      db.stmt(
        env,
        'UPDATE roster_entries SET link_attempts = 0, link_blocked = 0 WHERE id = ?',
        [Number(bound.roster_id)],
      ),
    ]);
    return {
      studentId: Number(bound.student_id),
      rosterId: Number(bound.roster_id),
      deviceId: Number(bound.device_id),
      credential,
      created: 0,
      rosterCreated: 0,
    };
  }

  // The roster entry to land on. Matched on the WHOLE profile: two "Ana Reyes" in
  // one class are two learners in different sections, and folding them together
  // would merge two children's histories. Restricted to entries with no student,
  // so joining never steals one from a learner already using it.
  const name = required(displayName, 'display_name', 120);
  const gradeText = optionalText(grade, 16);
  const sectionText = optionalText(section, 64);

  let entry = await db.first(
    env,
    'SELECT id, roster_ref FROM roster_entries WHERE class_id = ?'
      + ' AND lower(display_name) = ?'
      + " AND COALESCE(grade, '') = COALESCE(?, '')"
      + " AND COALESCE(section, '') = COALESCE(?, '')"
      + ' AND link_blocked = 0'
      + ' AND NOT EXISTS (SELECT 1 FROM students s WHERE s.roster_id = roster_entries.id)'
      + ' ORDER BY created_at LIMIT 1',
    Number(classId),
    name.toLowerCase(),
    gradeText,
    sectionText,
  );

  let rosterCreated = 0;
  if (entry === null) {
    entry = await createRosterEntryForLearner(env, config, {
      classId: Number(classId),
      name,
      grade: gradeText,
      section: sectionText,
      now,
    });
    rosterCreated = 1;
  }

  const rosterId = Number(entry.id);
  const detachedStudentId = !hasRoster && bound !== null
    ? Number(bound.student_id)
    : null;
  let studentId = await studentForRoster(env, rosterId);

  const credential = identity.newCredential();
  const credentialHash = await identity.hashCredential(credential);
  const statements = [];

  if (studentId === null && detachedStudentId !== null) {
    statements.push(db.stmt(
      env,
      'UPDATE students SET roster_id = ?, display_name = ? WHERE id = ?',
      [rosterId, name, detachedStudentId],
    ));
    studentId = detachedStudentId;
  } else if (studentId === null) {
    const student = await db.first(
      env,
      'INSERT INTO students (roster_id, display_name, student_uid, grade, section,'
        + ' created_at) VALUES (?, ?, ?, ?, ?, ?) RETURNING id',
      rosterId,
      name,
      identity.generateStudentUid(),
      gradeText,
      sectionText,
      now,
    );
    studentId = Number(student.id);
  }

  if (bound === null) {
    statements.push(db.stmt(
      env,
      'INSERT INTO devices (student_id, device_uid, credential_hash, app_version,'
        + ' first_seen_at, last_seen_at) VALUES (?, ?, ?, ?, ?, ?)',
      [studentId, deviceUid, credentialHash, appVersion ?? null, now, now],
    ));
  } else {
    if (Number(bound.student_id) !== studentId) {
      throw new errors.ApiError(
        errors.ENROLLMENT_DEVICE_BOUND,
        'this device is already enrolled as another learner',
      );
    }
    // `first_seen_at` is left alone: it is when this device was first ever known.
    statements.push(db.stmt(
      env,
      'UPDATE devices SET credential_hash = ?, is_active = 1, app_version = ?,'
        + ' last_seen_at = ? WHERE id = ?',
      [credentialHash, appVersion ?? null, now, Number(bound.device_id)],
    ));
  }

  // Only when the learner supplied them: an empty form must not erase what is
  // already known.
  if (gradeText !== null || sectionText !== null) {
    statements.push(db.stmt(
      env,
      'UPDATE students SET grade = COALESCE(?, grade),'
        + ' section = COALESCE(?, section) WHERE id = ?',
      [gradeText, sectionText, studentId],
    ));
  }
  statements.push(db.stmt(
    env,
    'UPDATE roster_entries SET link_attempts = 0, link_blocked = 0 WHERE id = ?',
    [rosterId],
  ));

  const results = await db.batch(env, statements);

  // The device row is either the INSERT just made or the row that was updated;
  // both are known here without a re-read.
  const deviceId = bound === null
    ? Number(results[0].meta.last_row_id)
    : Number(bound.device_id);

  return { studentId, rosterId, deviceId, credential, created: 1, rosterCreated };
}

// --------------------------------------------------- self-enrollment by PIN

/**
 * Join a class with the CLASS PIN and the learner's own profile.
 *
 * This is the student-first path. The teacher writes one PIN on the board; every
 * learner types it once with the name, section and grade they already entered on
 * the Student Information screen, and the server finds or makes their roster
 * entry. No teacher action per learner.
 *
 * ## What the PIN authorises, exactly
 *
 * "You may be on this class's roster as yourself." That is the whole of it, and
 * it is a real grant, so it is protected like one:
 *
 *   - it is stored only as a hash and is rate limited per caller (the same
 *     `enroll` bucket the per-learner PIN used);
 *   - a bounded number of wrong guesses blocks the PIN for that class until the
 *     teacher rotates it, which is what makes ten digits worth anything;
 *   - a closed or archived class refuses it, as does a class with no class PIN
 *     configured (a pre-0008 class, until its teacher rotates one into place).
 *
 * What it does NOT authorise, and cannot be talked into: an assessment. The
 * classroom session PIN is still required for that, on a separate route, and the
 * grant it issues is still single-use. Joining a class does not start an
 * assessment; it puts the learner on the roster so an assessment can find them.
 *
 * ## Refusals
 *
 * Everything that is not the caller's own business is the same uniform
 * ENROLLMENT_REFUSED: unknown class code, no class PIN configured, closed class,
 * wrong PIN, blocked PIN. A caller cannot walk class codes by error message.
 *
 * The one exception is ENROLLMENT_DEVICE_BOUND - see errors.js for why that one
 * discloses, and what it discloses (the caller's own state, never the server's).
 */
export async function joinClass(env, config, {
  classCode,
  pin,
  deviceUid,
  displayName,
  grade,
  section,
  appVersion,
}) {
  const now = nowIso();

  // Malformed input is folded into the same uniform refusal, for the same reason
  // as `enroll`: "this field was absent" is itself a way to tell failure modes
  // apart, and uniform is the point.
  let code;
  let secret;
  let uid;
  let name;
  let gradeText;
  let sectionText;
  try {
    code = required(classCode, 'class_code', 64);
    secret = required(pin, 'pin', 32);
    uid = required(deviceUid, 'device_uid', 64);
    name = required(displayName, 'display_name', 120);
    gradeText = optionalText(grade, 16);
    sectionText = optionalText(section, 64);
  } catch {
    throw new errors.ApiError(errors.ENROLLMENT_REFUSED, 'enrollment was refused');
  }

  const klass = await db.first(
    env,
    'SELECT id, teacher_id, enrollment_status, enrollment_pin_hash,'
      + ' enrollment_pin_blocked FROM classes WHERE class_code = ?',
    code,
  );

  // A class with no class PIN is NOT counted against: there is no secret to
  // guess, so there is nothing to throttle. The cost lands on the server, not on
  // a real class's PIN.
  const canCheckPin = klass !== null
    && klass.enrollment_status === 'open'
    && klass.enrollment_pin_hash !== null
    && klass.enrollment_pin_hash !== undefined;

  if (!canCheckPin) {
    throw new errors.ApiError(errors.ENROLLMENT_REFUSED, 'enrollment was refused');
  }

  const pinOk = Number(klass.enrollment_pin_blocked) !== 1
    && await identity.verifySecret(secret, klass.enrollment_pin_hash);

  if (!pinOk) {
    await countFailedClassJoin(env, config, Number(klass.id), now);
    throw new errors.ApiError(errors.ENROLLMENT_REFUSED, 'enrollment was refused');
  }

  // Everything from here is "make this learner exist on this class", which the
  // session-PIN path needs too and which must not be implemented twice.
  const learner = await resolveLearnerForClass(env, config, {
    classId: Number(klass.id),
    displayName: name,
    grade: gradeText,
    section: sectionText,
    deviceUid: uid,
    appVersion,
    now,
  });

  const profile = await db.first(
    env,
    'SELECT r.display_name, r.grade, r.section, s.created_at'
      + ' FROM roster_entries r LEFT JOIN students s ON s.roster_id = r.id'
      + ' WHERE r.id = ?',
    learner.rosterId,
  );
  return {
    credential: learner.credential,
    teacher_id: Number(klass.teacher_id),
    class_id: Number(klass.id),
    class_code: code,
    student_id: learner.studentId,
    roster_ref: (await rosterRefOf(env, learner.rosterId)) ?? '',
    created: learner.rosterCreated,
    display_name: profile?.display_name ?? name,
    grade: profile?.grade ?? gradeText,
    section: profile?.section ?? sectionText,
    created_at: profile?.created_at ?? now,
  };
}

/**
 * Make the roster entry a self-joining learner lands on.
 *
 * It carries a roster PIN like any other entry - the column is NOT NULL and the
 * legacy `/v1/enroll/link` route must keep working against it - but that PIN is
 * generated, hashed and NEVER RETURNED. Nobody learns it, so nobody can use it:
 * the only way onto this entry is the class PIN, and if the teacher loses the
 * class PIN they rotate it, which invalidates nothing about this entry.
 */
async function createRosterEntryForLearner(env, config, { classId, name, grade, section, now }) {
  const pinHash = await identity.hashSecret(
    identity.generatePin(),
    config.pbkdf2Iterations,
  );

  for (let attempt = 0; attempt < 6; attempt += 1) {
    const ref = identity.generateRosterRef();
    try {
      const created = await db.first(
        env,
        'INSERT INTO roster_entries (class_id, roster_ref, display_name, grade,'
          + ' section, pin_hash, auto_created, created_at)'
          + ' VALUES (?, ?, ?, ?, ?, ?, 1, ?) RETURNING id, roster_ref',
        classId,
        ref,
        name,
        grade,
        section,
        pinHash,
        now,
      );
      return created;
    } catch (error) {
      if (!db.isConstraintError(error)) throw error;
    }
  }
  throw new errors.ApiError(errors.INTERNAL, 'could not allocate a roster reference');
}

function rosterRefOf(env, rosterId) {
  return db
    .first(env, 'SELECT roster_ref FROM roster_entries WHERE id = ?', rosterId)
    .then((row) => (row === null ? null : String(row.roster_ref)));
}

/**
 * Count a wrong class PIN against that class, atomically.
 *
 * The CASE expression IS the threshold, so this cannot lose a count under
 * concurrency - the same argument as `countFailedLink` on the roster entry.
 */
async function countFailedClassJoin(env, config, classId, now) {
  const threshold = identity.linkLockoutThreshold(config);
  await db.run(
    env,
    'UPDATE classes SET'
      + ' enrollment_pin_attempts = enrollment_pin_attempts + 1,'
      + ' enrollment_pin_blocked = CASE'
      + '   WHEN enrollment_pin_attempts + 1 >= ? THEN 1 ELSE 0 END'
      + ' WHERE id = ?',
    threshold,
    classId,
  );
}

/** The student a device credential authorises, or null. */
export async function studentForCredential(env, credential) {
  return db.first(
    env,
    'SELECT student_id, device_uid FROM devices WHERE credential_hash = ? AND is_active = 1',
    await identity.hashCredential(credential),
  );
}

function activeDeviceHolder(env, rosterId) {
  return db.first(
    env,
    'SELECT d.id, d.device_uid, d.student_id FROM devices d'
      + ' JOIN students s ON s.id = d.student_id'
      + ' WHERE s.roster_id = ? AND d.is_active = 1',
    rosterId,
  );
}

function studentForRoster(env, rosterId) {
  return db.first(env, 'SELECT id FROM students WHERE roster_id = ?', rosterId)
    .then((row) => (row === null ? null : Number(row.id)));
}

/**
 * Count a bad PIN against one roster entry, atomically.
 *
 * The CASE expression IS the threshold, so this cannot lose a count under
 * concurrency the way the Python read-modify-write could - and `blocked_until`
 * is cleared on a non-blocking attempt, matching the upsert in classroom.js.
 */
async function countFailedLink(env, config, klass, entry, now) {
  if (entry === null) {
    // Nothing to throttle: the caller aimed at a class or roster entry that does
    // not exist. The cost lands on the server, not on a real learner's PIN.
    return;
  }
  const threshold = identity.linkLockoutThreshold(config);
  await db.run(
    env,
    'UPDATE roster_entries SET'
      + ' link_attempts = link_attempts + 1,'
      + ' link_blocked = CASE WHEN link_attempts + 1 >= ? THEN 1 ELSE 0 END'
      + ' WHERE id = ?',
    threshold,
    entry.id,
  );
}

// ---------------------------------------------------------------------------
// Student accounts: permanent Student IDs, six-digit PIN login, per-device
// credentials.
//
// PINs exist only as PBKDF2-SHA256 hashes (identity.hashSecret) and are
// never returned. Login failures are deliberately uniform: unknown Student
// ID, wrong PIN, locked account and archived account all answer
// BAD_CREDENTIALS with one generic message, and unknown/absent hashes
// still pay a dummy PBKDF2 verification so responses do not reveal
// whether an account exists. DUMMY_PIN_HASH is a well-formed hash of a
// PIN nobody uses, at the default work factor.
const DUMMY_PIN_HASH = 'pbkdf2_sha256$10000$CyteMJ7q56z1vBRavcLNZQ==$yLKmyqENSckRbfI7uHkedeR5kC4v6095IrtKPNkEl+A=';
const STUDENT_AUTH_MESSAGE = 'Student ID or PIN does not match';

function isSixDigitPin(pin) {
  return typeof pin === 'string' && /^\d{6}$/.test(pin);
}

/**
 * A student's permanent NP-XXXXXX code, minted once and never regenerated.
 * Retry-on-collision against the partial-unique index mirrors the class
 * code generators above.
 */
export async function ensureStudentCode(env, studentId, currentCode) {
  if (currentCode) return currentCode;
  for (let attempt = 0; attempt < 12; attempt += 1) {
    const candidate = identity.generateStudentCode();
    try {
      await db.run(
        env,
        'UPDATE students SET student_code = ? WHERE id = ? AND student_code IS NULL',
        candidate, studentId,
      );
    } catch (error) {
      if (!db.isConstraintError(error)) throw error;
      continue;
    }
    const again = await db.first(env, 'SELECT student_code FROM students WHERE id = ?', studentId);
    if (again && again.student_code) return again.student_code;
  }
  const row = await db.first(env, 'SELECT student_code FROM students WHERE id = ?', studentId);
  return row?.student_code ?? null;
}

async function bumpPinFailures(env, config, studentRow) {
  const threshold = Math.max(1, Number(config.loginLockoutAttempts) || 5);
  const lockSeconds = Math.max(1, Number(config.loginLockoutSeconds) || 900);
  // Login passes a students row (id); set-pin passes a bound-device row
  // (student_id). Both name the same student.
  const studentId = studentRow.id ?? studentRow.student_id;
  const failures = Number(studentRow.pin_failed_attempts || 0) + 1;
  if (failures >= threshold) {
    await db.run(
      env,
      'UPDATE students SET pin_failed_attempts = 0, pin_locked_until_ms = ? WHERE id = ?',
      Date.now() + lockSeconds * 1000, studentId,
    );
  } else {
    await db.run(
      env,
      'UPDATE students SET pin_failed_attempts = ? WHERE id = ?',
      failures, studentId,
    );
  }
}

async function resetPinFailures(env, studentId) {
  await db.run(
    env,
    'UPDATE students SET pin_failed_attempts = 0, pin_locked_until_ms = NULL WHERE id = ?',
    studentId,
  );
}

/**
 * Resolve a live device credential to its student, for the student-facing
 * account routes. Identity comes from the credential alone - never from a
 * client-supplied student id in the body.
 */
async function boundStudent(env, credential) {
  if (typeof credential !== 'string' || credential.trim() === '') {
    throw new errors.ApiError(errors.ENROLLMENT_REQUIRED, 'an enrolled device credential is required');
  }
  const row = await db.first(
    env,
    'SELECT d.id AS device_id, d.student_id, d.device_uid,'
      + ' s.display_name, s.grade, s.section, s.student_code, s.pin_hash,'
      + ' s.pin_failed_attempts, s.pin_locked_until_ms, s.registration_source,'
      + ' s.archived_at, s.profile_id, s.roster_id'
      + ' FROM devices d JOIN students s ON s.id = d.student_id'
      + ' WHERE d.credential_hash = ? AND d.is_active = 1',
    await identity.hashCredential(credential),
  );
  if (row === null) {
    throw new errors.ApiError(errors.ENROLLMENT_REQUIRED, 'an enrolled device credential is required');
  }
  return row;
}

export async function openRegister(env, config, {
  profileId, displayName, grade, section, deviceUid, appVersion, pin,
}) {
  const now = nowIso();
  // Identifier length is REJECTED, not truncated: truncating would silently
  // merge two distinct long identifiers into one student.
  if (typeof profileId === 'string' && profileId.trim().length > 128) {
    throw new errors.ApiError(errors.MISSING_FIELD, 'profile_id is too long');
  }
  if (typeof deviceUid === 'string' && deviceUid.trim().length > 64) {
    throw new errors.ApiError(errors.MISSING_FIELD, 'device_uid is too long');
  }
  const pid = required(profileId, 'profile_id', 128);
  const name = required(displayName, 'display_name', 120);
  const gradeText = optionalText(grade, 16);
  const sectionText = optionalText(section, 64);
  const uid = required(deviceUid, 'device_uid', 64);
  // A six-digit PIN is optional for backward compatibility with installed
  // builds; when supplied it is hashed here and never stored or returned
  // in clear. An invalid shape is a plain validation error - the caller is
  // creating their own account, so nothing about another account leaks.
  const pinText = (typeof pin === 'string' && pin.trim() !== '') ? pin.trim() : null;
  if (pinText !== null && !isSixDigitPin(pinText)) {
    throw new errors.ApiError(errors.MISSING_FIELD, 'pin must be six digits');
  }
  const pinHash = pinText !== null
    ? await identity.hashSecret(pinText, config.pbkdf2Iterations)
    : null;

  // Tombstone check: a permanently deleted profile_id can never register
  // again (a pending-registration retry must not silently recreate the
  // deleted account). The refusal is the generic enrollment refusal used
  // for every other enrollment failure - it must not reveal that this id
  // once existed. Checked against the id exactly as stored server-side.
  const tombstoned = await db.first(env,
    'SELECT profile_id FROM deleted_profile_tombstones WHERE profile_id = ?', pid);
  if (tombstoned !== null) {
    throw new errors.ApiError(errors.ENROLLMENT_REFUSED, 'registration refused');
  }

  // Idempotent by profile_id: same profile re-registering gets same student.
  const knownDevice = await db.first(env, 'SELECT id, student_id, is_active FROM devices WHERE device_uid = ?', uid);

  let student = await db.first(env,
    'SELECT id, student_uid, student_code, pin_hash, display_name, grade, section, roster_id, profile_id, created_at FROM students WHERE profile_id = ?',
    pid);
  // A device bound to a DIFFERENT student refuses the call BEFORE any
  // profile mutation, so a refused re-registration cannot overwrite the
  // existing student's name/grade/section.
  if (knownDevice !== null && student !== null && Number(knownDevice.student_id) !== Number(student.id)) {
    throw new errors.ApiError(errors.ENROLLMENT_DEVICE_BOUND, 'this device is already registered to another student profile');
  }
  let createdNow = false;
  if (student === null) {
    // If this device is already bound to a different open student, refuse before creating orphan.
    if (knownDevice !== null) {
      // Client should use per-profile device_uid.
      throw new errors.ApiError(errors.ENROLLMENT_DEVICE_BOUND, 'this device is already registered to another student profile');
    }
    const suid = identity.generateStudentUid();
    // Insert with a fresh Student ID; a code collision retries with a new
    // code, while a profile_id race replays as the existing student (the
    // other insert won). Any other failure rethrows unchanged.
    let lastInsertError = null;
    for (let attempt = 0; attempt < 8 && student === null; attempt += 1) {
      try {
        student = await db.first(env,
          'INSERT INTO students (roster_id, display_name, student_uid, grade, section, created_at, profile_id, registration_source, student_code, pin_hash) VALUES (NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?) RETURNING id, student_uid, student_code, pin_hash, display_name, grade, section, roster_id, profile_id, created_at',
          name, suid, gradeText, sectionText, now, pid, 'open', identity.generateStudentCode(), pinHash);
        createdNow = true;
      } catch (error) {
        const raced = await db.first(env,
          'SELECT id, student_uid, student_code, pin_hash, display_name, grade, section, roster_id, profile_id, created_at FROM students WHERE profile_id = ?',
          pid);
        if (raced !== null) {
          student = raced;
          await db.run(env,
            'UPDATE students SET display_name = ?, grade = COALESCE(?, grade), section = COALESCE(?, section) WHERE id = ?',
            name, gradeText, sectionText, Number(student.id));
          student = await db.first(env, 'SELECT id, student_uid, student_code, pin_hash, display_name, grade, section, roster_id, profile_id, created_at FROM students WHERE id = ?', Number(student.id));
        } else if (db.isConstraintError(error) && attempt < 7) {
          lastInsertError = error;
          continue;
        } else {
          throw error;
        }
      }
    }
    if (student === null) throw lastInsertError ?? new Error('registration failed');
  } else {
    await db.run(env,
      'UPDATE students SET display_name = ?, grade = COALESCE(?, grade), section = COALESCE(?, section) WHERE id = ?',
      name, gradeText, sectionText, Number(student.id));
    student = await db.first(env, 'SELECT id, student_uid, student_code, pin_hash, display_name, grade, section, roster_id, profile_id, created_at FROM students WHERE id = ?', Number(student.id));
  }

  const studentId = Number(student.id);

  // First-PIN enrollment by registration replay is allowed only when the
  // account has no PIN yet AND this request either created the account or
  // comes from a device already bound to this student. Claiming a legacy
  // account from a NEW device by profile_id alone must not set a PIN (the
  // credential below still issues, exactly as installed builds expect):
  // teacher-authorized PIN reset is the path for that case. An existing
  // PIN is never overwritten by registration; PIN changes go through
  // studentSetPin with the current PIN.
  if (pinHash !== null && (student.pin_hash === null || student.pin_hash === undefined)) {
    const deviceBoundHere = knownDevice !== null
      && Number(knownDevice.student_id) === studentId;
    if (createdNow || deviceBoundHere) {
      await db.run(env,
        'UPDATE students SET pin_hash = ? WHERE id = ? AND pin_hash IS NULL',
        pinHash, studentId);
    }
  }

  const credential = identity.newCredential();
  const credentialHash = await identity.hashCredential(credential);

  const known = knownDevice ?? await db.first(env, 'SELECT id, student_id, is_active FROM devices WHERE device_uid = ?', uid);
  if (known === null) {
    // Per-device activation: this device gets its own live credential and
    // the student's OTHER devices keep theirs. Revocation is per device
    // (logout, teacher release-device), never per student.
    await db.run(env,
      'INSERT INTO devices (student_id, device_uid, credential_hash, app_version, first_seen_at, last_seen_at, is_active) VALUES (?, ?, ?, ?, ?, ?, 1)',
      studentId, uid, credentialHash, appVersion ?? null, now, now);
  } else if (Number(known.student_id) !== studentId) {
    throw new errors.ApiError(errors.ENROLLMENT_DEVICE_BOUND, 'this device is already registered to another student profile');
  } else {
    await db.run(env,
      'UPDATE devices SET credential_hash = ?, app_version = ?, is_active = 1, last_seen_at = ? WHERE id = ?',
      credentialHash, appVersion ?? null, now, Number(known.id));
  }

  const studentCode = await ensureStudentCode(env, studentId, student.student_code ?? null);

  return {
    ok: true,
    student_id: studentId,
    profile_id: pid,
    student_code: studentCode,
    student_uid: student.student_uid ?? null,
    display_name: student.display_name,
    grade: student.grade ?? null,
    section: student.section ?? null,
    credential,
    created_at: student.created_at,
    registration_source: 'open',
  };
}

/**
 * Student login with permanent Student ID + six-digit PIN.
 *
 * Enumeration-safe by construction: unknown code, wrong PIN, locked
 * account, archived account and PIN-less legacy account all answer the
 * same BAD_CREDENTIALS with the same message, and every failure path
 * pays one PBKDF2 verification (against the dummy hash when there is no
 * real hash to check). Repeated failures lock the ACCOUNT (not just the
 * caller) for loginLockoutSeconds; the IP rate limiter in router.js is
 * the second layer. Success issues/rotates a credential for THIS device
 * only - other devices' credentials stay live.
 */
export async function studentLogin(env, config, {
  studentCode, pin, deviceUid, appVersion,
}) {
  const code = typeof studentCode === 'string' ? studentCode.trim().toUpperCase() : '';
  const pinText = typeof pin === 'string' ? pin.trim() : '';
  const uid = required(deviceUid, 'device_uid', 64);
  const fail = () => new errors.ApiError(errors.BAD_CREDENTIALS, STUDENT_AUTH_MESSAGE);

  if (code === '' || !isSixDigitPin(pinText)) {
    await identity.verifySecret(pinText, DUMMY_PIN_HASH);
    throw fail();
  }

  const student = await db.first(env,
    'SELECT id, display_name, grade, section, student_code, student_uid, pin_hash,'
      + ' pin_failed_attempts, pin_locked_until_ms, archived_at, registration_source'
      + ' FROM students WHERE student_code = ?',
    code);
  if (student === null) {
    await identity.verifySecret(pinText, DUMMY_PIN_HASH);
    throw fail();
  }
  const hasPinHash = student.pin_hash !== null && student.pin_hash !== undefined;
  const locked = student.pin_locked_until_ms !== null
    && student.pin_locked_until_ms !== undefined
    && Number(student.pin_locked_until_ms) > Date.now();
  const archived = student.archived_at !== null && student.archived_at !== undefined;
  if (!hasPinHash || locked || archived) {
    await identity.verifySecret(pinText, hasPinHash ? student.pin_hash : DUMMY_PIN_HASH);
    throw fail();
  }
  const okPin = await identity.verifySecret(pinText, student.pin_hash);
  if (!okPin) {
    await bumpPinFailures(env, config, student);
    throw fail();
  }

  const studentId = Number(student.id);
  const knownDevice = await db.first(
    env, 'SELECT id, student_id FROM devices WHERE device_uid = ?', uid);
  if (knownDevice !== null && Number(knownDevice.student_id) !== studentId) {
    // This device is bound to a different student. Same generic refusal:
    // which student a device belongs to is never disclosed here.
    throw fail();
  }

  await resetPinFailures(env, studentId);
  const credential = identity.newCredential();
  const credentialHash = await identity.hashCredential(credential);
  const now = nowIso();
  if (knownDevice === null) {
    await db.run(env,
      'INSERT INTO devices (student_id, device_uid, credential_hash, app_version, first_seen_at, last_seen_at, is_active) VALUES (?, ?, ?, ?, ?, ?, 1)',
      studentId, uid, credentialHash, appVersion ?? null, now, now);
  } else {
    await db.run(env,
      'UPDATE devices SET credential_hash = ?, app_version = ?, is_active = 1, last_seen_at = ? WHERE id = ?',
      credentialHash, appVersion ?? null, now, Number(knownDevice.id));
  }

  return {
    ok: true,
    credential,
    student_id: studentId,
    student_code: student.student_code,
    student_uid: student.student_uid ?? null,
    display_name: student.display_name,
    grade: student.grade ?? null,
    section: student.section ?? null,
    registration_source: student.registration_source,
  };
}

/**
 * Set or change the account PIN, authenticated by the device credential.
 *
 * First-time enrollment (no PIN hash yet) is allowed for the credential
 * holder - the device already proved possession of the credential the
 * server issued to this student. Claiming a legacy account from a new
 * device without a credential is NOT possible here; that path is the
 * teacher-authorized dashboard reset. Changing an existing PIN requires
 * the current PIN and counts failures toward the same lockout as login.
 */
export async function studentSetPin(env, config, credential, {
  currentPin, newPin,
}) {
  const bound = await boundStudent(env, credential);
  const newPinText = typeof newPin === 'string' ? newPin.trim() : '';
  if (!isSixDigitPin(newPinText)) {
    throw new errors.ApiError(errors.MISSING_FIELD, 'pin must be six digits');
  }
  const hasPinHash = bound.pin_hash !== null && bound.pin_hash !== undefined;
  if (hasPinHash) {
    const current = typeof currentPin === 'string' ? currentPin.trim() : '';
    const okPin = await identity.verifySecret(current, bound.pin_hash);
    if (!okPin) {
      await bumpPinFailures(env, config, bound);
      throw new errors.ApiError(errors.BAD_CREDENTIALS, 'current PIN does not match');
    }
  }
  const hash = await identity.hashSecret(newPinText, config.pbkdf2Iterations);
  await db.run(env,
    'UPDATE students SET pin_hash = ?, pin_failed_attempts = 0,'
      + ' pin_locked_until_ms = NULL, pin_generation = pin_generation + 1 WHERE id = ?',
    hash, bound.student_id);
  const code = await ensureStudentCode(env, bound.student_id, bound.student_code ?? null);
  return { ok: true, student_code: code };
}

/**
 * Log out THIS device: its credential stops resolving immediately.
 * Other devices of the same student are unaffected, and nothing about
 * the student's records changes.
 */
export async function studentLogout(env, config, credential) {
  const bound = await boundStudent(env, credential);
  await db.run(env, 'UPDATE devices SET is_active = 0 WHERE id = ?', bound.device_id);
  return { ok: true };
}

/** The authenticated student's own profile (credential-resolved identity). */
export async function studentMe(env, config, credential) {
  const bound = await boundStudent(env, credential);
  const code = await ensureStudentCode(env, bound.student_id, bound.student_code ?? null);
  return {
    ok: true,
    student_id: bound.student_id,
    student_code: code,
    display_name: bound.display_name,
    grade: bound.grade ?? null,
    section: bound.section ?? null,
    registration_source: bound.registration_source,
    pin_set: bound.pin_hash !== null && bound.pin_hash !== undefined,
    archived: bound.archived_at !== null && bound.archived_at !== undefined,
  };
}

/**
 * Account-specific progress retrieval for a new-device login.
 *
 * Returns ONLY the authenticated student's server-synchronized history:
 * per-session official-attempt aggregates plus a bounded recent-attempt
 * list and learning-activity counts. Attempt identity is the server
 * attempt_id, which is also the client idempotency key, so a client
 * merging this into local storage cannot create duplicates. Local
 * unsynchronized records are never touched by this read; conflict
 * resolution (max-progress merge, pending records preserved) is the
 * client's documented job - see the Phase 1 report.
 */
export async function studentProgress(env, config, credential, limitRaw) {
  const bound = await boundStudent(env, credential);
  let limit = Number.parseInt(limitRaw, 10);
  if (!Number.isInteger(limit) || limit < 1) limit = 200;
  limit = Math.min(limit, 500);
  const sessions = await db.all(env,
    'SELECT session_no, law_id, COUNT(*) AS attempts, MAX(pct) AS best_pct,'
      + ' SUM(perfect) AS perfect_attempts, COALESCE(SUM(xp_earned), 0) AS xp_earned,'
      + ' MAX(server_received_at) AS last_received_at'
      + ' FROM official_attempts WHERE student_id = ?'
      + ' GROUP BY session_no, law_id ORDER BY session_no',
    bound.student_id);
  const attempts = await db.all(env,
    'SELECT attempt_id, law_id, session_no, correct_count, total_count, pct,'
      + ' perfect, xp_earned, completion_status, client_taken_at_ms, server_received_at'
      + ' FROM official_attempts WHERE student_id = ?'
      + ' ORDER BY server_received_at DESC, id DESC LIMIT ?',
    bound.student_id, limit);
  const activities = await db.all(env,
    'SELECT session_no, COUNT(*) AS attempts, MAX(server_received_at) AS last_received_at'
      + ' FROM learning_activity_attempts WHERE student_id = ?'
      + ' GROUP BY session_no ORDER BY session_no',
    bound.student_id);
  return {
    ok: true,
    student_code: bound.student_code ?? null,
    sessions,
    attempts,
    learning_activities: activities,
  };
}
