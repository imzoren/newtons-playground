/**
 * Student accounts: permanent Student IDs (NP-XXXXXX), six-digit PIN login,
 * per-device credentials, enumeration-safe failures, lockout, teacher reset.
 *
 * Properties pinned here (Phase 1 of the student account system):
 *  - registration with a PIN returns a permanent NP- code and stores only a
 *    PBKDF2 hash (the PIN itself is nowhere in the stored row);
 *  - login with code+PIN issues a credential for THAT device only, and a
 *    second device logging in does not invalidate the first (approved
 *    multi-device decision - this replaces the old supersede rule);
 *  - unknown code, wrong PIN, locked and archived accounts are ONE generic
 *    refusal (same status, code and message);
 *  - repeated wrong PINs lock the account; the lock expires;
 *  - logout revokes only the presenting device's credential;
 *  - a legacy account (registered without a PIN) cannot be claimed from a
 *    new device by profile_id alone: registration replay from a NEW device
 *    does not set a PIN, while the already-bound device may enroll one;
 *  - teacher reset-pin is the authorized enrollment path for legacy
 *    accounts, is audit-logged, and the log detail never contains the PIN;
 *  - progress retrieval returns only the credential owner's records.
 */

import test from 'node:test';
import assert from 'node:assert/strict';

import {
  post, get, codeOf, withDevice, makeTeacher, attemptFor, server, isolatedServer,
} from './harness.mjs';
import { sql } from './server.mjs';

let counter = 0;

function profile(overrides = {}) {
  counter += 1;
  return {
    profile_id: `p_acct_test_${counter}_${Date.now().toString(36)}`,
    display_name: `Account Student ${counter}`,
    grade: 'Grade 9',
    section: 'Mango',
    device_uid: `dev-acct-${counter}-${Date.now().toString(36)}`,
    app_version: '1.1-test',
    ...overrides,
  };
}

const CODE_RE = /^NP-[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{6}$/;

async function register(p) {
  return post('/v1/students/register', p);
}

async function login(studentCode, pin, deviceUid) {
  return post('/v1/students/login', {
    student_code: studentCode,
    pin,
    device_uid: deviceUid,
    app_version: '1.1-test',
  });
}

async function recordAttempt(credential, attempt) {
  return post('/v1/attempts:record', { attempt }, { headers: withDevice(credential) });
}

test('registration with a PIN issues a permanent NP code and stores only a hash', async () => {
  const p = profile({ pin: '246810' });
  const registered = await register(p);
  assert.equal(registered.status, 200, registered.raw);
  assert.match(registered.body.student_code ?? '', CODE_RE);
  assert.equal(typeof registered.body.credential, 'string');

  const active = await server();
  const rows = await sql(active.database,
    `SELECT pin_hash, student_code FROM students WHERE profile_id = '${p.profile_id}'`);
  assert.equal(rows.length, 1);
  assert.match(rows[0].student_code ?? '', CODE_RE);
  assert.ok(String(rows[0].pin_hash).startsWith('pbkdf2_sha256$'), 'PIN is PBKDF2-hashed');
  assert.ok(!String(rows[0].pin_hash).includes('246810'), 'PIN does not appear in storage');

  // The issued code is stable across re-registration (permanent).
  const again = await register(p);
  assert.equal(again.status, 200, again.raw);
  assert.equal(again.body.student_code, registered.body.student_code);
});

test('invalid PIN shapes are rejected at registration', async () => {
  for (const bad of ['12345', '1234567', 'abcdef', '12 34 56']) {
    const res = await register(profile({ pin: bad }));
    assert.equal(res.status, 422, `${bad}: ${res.raw}`);
    assert.equal(codeOf(res), 'MISSING_FIELD');
  }
});

test('login succeeds on a second device without invalidating the first', async () => {
  const p = profile({ pin: '135790' });
  const registered = await register(p);
  assert.equal(registered.status, 200, registered.raw);
  const code = registered.body.student_code;

  const second = await login(code, '135790', `${p.device_uid}-phone2`);
  assert.equal(second.status, 200, second.raw);
  assert.equal(second.body.student_code, code);
  assert.equal(second.body.student_id, registered.body.student_id);
  assert.notEqual(second.body.credential, registered.body.credential);

  // Both devices remain live (approved multi-device rule).
  const me1 = await get('/v1/students/me', { headers: withDevice(registered.body.credential) });
  assert.equal(me1.status, 200, me1.raw);
  assert.equal(me1.body.student_code, code);
  const me2 = await get('/v1/students/me', { headers: withDevice(second.body.credential) });
  assert.equal(me2.status, 200, me2.raw);

  // Both devices' attempts land on the SAME server student.
  const a1 = attemptFor(1, { wrong: 1 });
  const a2 = attemptFor(1, { wrong: 2 });
  assert.equal((await recordAttempt(registered.body.credential, a1)).status, 200);
  assert.equal((await recordAttempt(second.body.credential, a2)).status, 200);
  const active = await server();
  const rows = await sql(active.database,
    `SELECT DISTINCT student_id FROM official_attempts WHERE attempt_id IN ('${a1.attempt_id}', '${a2.attempt_id}')`);
  assert.equal(rows.length, 1);
  assert.equal(rows[0].student_id, registered.body.student_id);
});

test('failed logins are enumeration-safe: unknown code and wrong PIN look identical', async () => {
  const p = profile({ pin: '112233' });
  const registered = await register(p);
  assert.equal(registered.status, 200, registered.raw);

  const unknown = await login('NP-ZZZZZ9', '112233', `${p.device_uid}-x`);
  const wrongPin = await login(registered.body.student_code, '999999', `${p.device_uid}-x`);
  assert.equal(unknown.status, 401, unknown.raw);
  assert.equal(wrongPin.status, 401, wrongPin.raw);
  assert.equal(codeOf(unknown), 'BAD_CREDENTIALS');
  assert.equal(codeOf(wrongPin), codeOf(unknown));
  assert.equal(wrongPin.body.error.message, unknown.body.error.message,
    'the refusal text must not distinguish unknown code from wrong PIN');
});

test('repeated wrong PINs lock the account until the lockout expires', async () => {
  // Dedicated server: short lockout so the test can watch it expire.
  const limited = await isolatedServer({ LOGIN_LOCKOUT: '3', LOGIN_LOCKOUT_SECONDS: '1' });
  try {
    const dispatch = (path, body) => limited.dispatch(path, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'CF-Connecting-IP': `198.18.25.${10 + counter}`,
      },
      body: JSON.stringify(body),
    });
    counter += 1;
    const p = profile({ pin: '445566' });
    const regRes = await dispatch('/v1/students/register', p);
    const reg = await regRes.json();
    assert.equal(regRes.status, 200, JSON.stringify(reg));
    const code = reg.student_code;

    for (let i = 0; i < 3; i += 1) {
      const badRes = await dispatch('/v1/students/login', {
        student_code: code, pin: '000000', device_uid: `${p.device_uid}-lk`,
      });
      assert.equal(badRes.status, 401);
    }
    // Locked: even the correct PIN is refused with the same generic error.
    const lockedRes = await dispatch('/v1/students/login', {
      student_code: code, pin: '445566', device_uid: `${p.device_uid}-lk`,
    });
    assert.equal(lockedRes.status, 401);
    assert.equal((await lockedRes.json()).error.code, 'BAD_CREDENTIALS');

    await new Promise((resolve) => { setTimeout(resolve, 1300); });
    const afterRes = await dispatch('/v1/students/login', {
      student_code: code, pin: '445566', device_uid: `${p.device_uid}-lk`,
    });
    assert.equal(afterRes.status, 200, 'correct PIN works after the lock expires');
  } finally {
    await limited.dispose();
  }
});

test('logout revokes only the presenting device', async () => {
  const p = profile({ pin: '778899' });
  const registered = await register(p);
  assert.equal(registered.status, 200, registered.raw);
  const code = registered.body.student_code;

  const second = await login(code, '778899', `${p.device_uid}-phone2`);
  assert.equal(second.status, 200, second.raw);

  const out = await post('/v1/students/logout', {}, { headers: withDevice(second.body.credential) });
  assert.equal(out.status, 200, out.raw);
  assert.equal(out.body.ok, true);

  const meAfter = await get('/v1/students/me', { headers: withDevice(second.body.credential) });
  assert.equal(meAfter.status, 401, meAfter.raw);

  const meFirst = await get('/v1/students/me', { headers: withDevice(registered.body.credential) });
  assert.equal(meFirst.status, 200, 'the first device stays logged in');
});

test('a legacy account cannot be PIN-claimed from a new device, but its bound device can enroll', async () => {
  // Registered the old way: no PIN at all.
  const p = profile();
  const registered = await register(p);
  assert.equal(registered.status, 200, registered.raw);
  assert.match(registered.body.student_code ?? '', CODE_RE,
    'even a legacy registration receives its permanent code');

  // A NEW device replaying registration with a PIN must NOT set that PIN.
  const claim = await register({ ...p, device_uid: `${p.device_uid}-newphone`, pin: '121212' });
  assert.equal(claim.status, 200, claim.raw);
  const active = await server();
  let rows = await sql(active.database,
    `SELECT pin_hash FROM students WHERE profile_id = '${p.profile_id}'`);
  assert.equal(rows[0].pin_hash, null, 'new-device replay must not claim the account');

  const denied = await login(registered.body.student_code, '121212', `${p.device_uid}-newphone`);
  assert.equal(denied.status, 401, denied.raw);

  // The already-bound device CAN enroll the first PIN (same policy as the
  // app's own replay, exercised at the API level here).
  const enroll = await register({ ...p, pin: '121212' });
  assert.equal(enroll.status, 200, enroll.raw);
  rows = await sql(active.database,
    `SELECT pin_hash FROM students WHERE profile_id = '${p.profile_id}'`);
  assert.ok(String(rows[0].pin_hash).startsWith('pbkdf2_sha256$'), 'bound device enrolled a PIN');

  const ok = await login(registered.body.student_code, '121212', `${p.device_uid}-phone2`);
  assert.equal(ok.status, 200, ok.raw);
});

test('set-pin changes a PIN only with the current one (or first enrollment)', async () => {
  const p = profile();
  const registered = await register(p);
  assert.equal(registered.status, 200, registered.raw);
  const headers = withDevice(registered.body.credential);

  const first = await post('/v1/students/set-pin', { new_pin: '334455' }, { headers });
  assert.equal(first.status, 200, first.raw);
  assert.match(first.body.student_code ?? '', CODE_RE);

  const wrongCurrent = await post('/v1/students/set-pin',
    { current_pin: '000000', new_pin: '667788' }, { headers });
  assert.equal(wrongCurrent.status, 401, wrongCurrent.raw);
  assert.equal(codeOf(wrongCurrent), 'BAD_CREDENTIALS');

  const changed = await post('/v1/students/set-pin',
    { current_pin: '334455', new_pin: '667788' }, { headers });
  assert.equal(changed.status, 200, changed.raw);

  const oldPin = await login(registered.body.student_code, '334455', `${p.device_uid}-p2`);
  assert.equal(oldPin.status, 401);
  const newPin = await login(registered.body.student_code, '667788', `${p.device_uid}-p2`);
  assert.equal(newPin.status, 200, newPin.raw);
});

test('teacher reset-pin enrolls a legacy account and is audit-logged without the PIN', async () => {
  const teacher = await makeTeacher();
  const p = profile();
  const registered = await register(p);
  assert.equal(registered.status, 200, registered.raw);
  const studentId = registered.body.student_id;

  const unauthenticated = await post(`/v1/dashboard/students/${studentId}/reset-pin`, { pin: '654321' });
  assert.equal(unauthenticated.status, 401, unauthenticated.raw);

  const badPin = await post(`/v1/dashboard/students/${studentId}/reset-pin`,
    { pin: '12345' }, teacher);
  assert.equal(badPin.status, 422, badPin.raw);

  const reset = await post(`/v1/dashboard/students/${studentId}/reset-pin`,
    { pin: '654321' }, teacher);
  assert.equal(reset.status, 200, reset.raw);
  assert.match(reset.body.student_code ?? '', CODE_RE);

  const loginOk = await login(reset.body.student_code, '654321', `${p.device_uid}-t`);
  assert.equal(loginOk.status, 200, loginOk.raw);

  const active = await server();
  const audit = await sql(active.database,
    `SELECT action, detail FROM admin_audit_log WHERE student_id = ${studentId} AND action = 'pin_reset'`);
  assert.equal(audit.length, 1, 'the reset is audit-logged');
  assert.ok(!String(audit[0].detail).includes('654321'), 'the audit detail never carries the PIN');

  // Directory/profile expose the code and PIN-set flag (never the hash).
  const directory = await get('/v1/dashboard/students', teacher);
  assert.equal(directory.status, 200, directory.raw);
  const row = (directory.body.students ?? directory.body)
    .find((r) => r.student_id === studentId);
  assert.ok(row, 'student is in the directory');
  assert.equal(row.student_code, reset.body.student_code);
  assert.ok(row.pin_set === 1 || row.pin_set === true, 'directory shows PIN is set');

  const profileView = await get(`/v1/dashboard/students/${studentId}`, teacher);
  assert.equal(profileView.status, 200, profileView.raw);
  assert.equal(profileView.body.student.student_code, reset.body.student_code);
  assert.equal(profileView.body.student.pin_set, true);
  assert.ok(!profileView.raw.includes('654321'), 'PIN never appears in responses');
  assert.ok(!profileView.raw.includes('pbkdf2_sha256'), 'hash never appears in responses');
});

test('progress retrieval returns only the credential owner\'s records, idempotently', async () => {
  const a = profile({ pin: '101010' });
  const b = profile({ pin: '202020' });
  const regA = await register(a);
  const regB = await register(b);
  assert.equal(regA.status, 200, regA.raw);
  assert.equal(regB.status, 200, regB.raw);

  const attempt = attemptFor(2, { wrong: 4 });
  const recorded = await recordAttempt(regA.body.credential, attempt);
  assert.equal(recorded.status, 200, recorded.raw);
  assert.equal(recorded.body.results?.[0]?.status, 'stored');

  // Duplicate upload of the same attempt_id is a duplicate, not a new row.
  const dup = await recordAttempt(regA.body.credential, attempt);
  assert.equal(dup.status, 200, dup.raw);
  assert.equal(dup.body.results?.[0]?.status, 'duplicate');

  const progressA = await get('/v1/students/me/progress', { headers: withDevice(regA.body.credential) });
  assert.equal(progressA.status, 200, progressA.raw);
  assert.equal(progressA.body.student_code, regA.body.student_code);
  const mine = (progressA.body.attempts ?? []).find((x) => x.attempt_id === attempt.attempt_id);
  assert.ok(mine, 'own attempt is in own progress');
  const s2 = (progressA.body.sessions ?? []).find((s) => Number(s.session_no) === 2);
  assert.ok(s2 && Number(s2.attempts) === 1, 'per-session aggregate counts it once');

  const progressB = await get('/v1/students/me/progress', { headers: withDevice(regB.body.credential) });
  assert.equal(progressB.status, 200, progressB.raw);
  assert.ok(!(progressB.body.attempts ?? []).some((x) => x.attempt_id === attempt.attempt_id),
    'another student\'s credential never sees this attempt');

  const anon = await get('/v1/students/me/progress');
  assert.equal(anon.status, 401, anon.raw);
});

test('the audit log is teacher-readable and login returns the student_uid handle', async () => {
  const teacher = await makeTeacher();
  const p = profile({ pin: '606060' });
  const registered = await register(p);
  assert.equal(registered.status, 200, registered.raw);

  const loggedIn = await login(registered.body.student_code, '606060', `${p.device_uid}-a2`);
  assert.equal(loggedIn.status, 200, loggedIn.raw);
  assert.equal(loggedIn.body.student_uid, registered.body.student_uid);

  const reset = await post(`/v1/dashboard/students/${registered.body.student_id}/reset-pin`,
    { pin: '707070' }, teacher);
  assert.equal(reset.status, 200, reset.raw);

  const anon = await get('/v1/dashboard/audit-log');
  assert.equal(anon.status, 401, anon.raw);

  const log = await get('/v1/dashboard/audit-log', teacher);
  assert.equal(log.status, 200, log.raw);
  const entries = log.body.entries ?? [];
  const pinReset = entries.find((e) => e.action === 'pin_reset' && e.student_id === registered.body.student_id);
  assert.ok(pinReset, 'the pin_reset audit row is listed');
  assert.equal(pinReset.student_code, registered.body.student_code);
  assert.ok(!JSON.stringify(entries).includes('707070'), 'audit rows never carry the PIN');
  assert.ok(!JSON.stringify(entries).includes('pbkdf2'), 'audit rows never carry hashes');
});

test('an archived student cannot log in until restored', async () => {
  const teacher = await makeTeacher();
  const p = profile({ pin: '909090' });
  const registered = await register(p);
  assert.equal(registered.status, 200, registered.raw);
  const studentId = registered.body.student_id;

  const archived = await post(`/v1/dashboard/students/${studentId}/archive`, {}, teacher);
  assert.equal(archived.status, 200, archived.raw);

  const denied = await login(registered.body.student_code, '909090', `${p.device_uid}-arch`);
  assert.equal(denied.status, 401, denied.raw);
  assert.equal(codeOf(denied), 'BAD_CREDENTIALS');

  const restored = await post(`/v1/dashboard/students/${studentId}/restore`, {}, teacher);
  assert.equal(restored.status, 200, restored.raw);
  const ok = await login(registered.body.student_code, '909090', `${p.device_uid}-arch`);
  assert.equal(ok.status, 200, ok.raw);
});
