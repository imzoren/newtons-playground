/**
 * The seed TOOL, not the seed data.
 *
 * Two things about `scripts/seed-bank.mjs` decide where a bank is written and
 * what the generated file claims about itself. Both were wrong once:
 *
 *   1. The header ended with a hardcoded "5 and 8 empty" - true of the
 *      placeholder bank, false of the approved one. The generator validates
 *      that all eight sessions are populated, so the file would have said
 *      "8 populated (1, 2, 3, 4, 5, 6, 7, 8), 5 and 8 empty" in the same
 *      breath. A stale line in a generated artefact is how the wrong bank
 *      gets believed.
 *
 *   2. `--local` did not seed the local database (the apply step only ran on
 *      `--apply`, which meant REMOTE), so the documented way to seed locally
 *      silently did nothing - while a bare `--apply` reached the deployed
 *      database.
 *
 * These tests pin both, and they do it without touching a database.
 */

import { test } from 'node:test';
import assert from 'node:assert/strict';

import { seedHeader, resolveTargetFor, selectedBankVersion, bankVersionRefusal,
  DEFAULT_BANK_VERSION } from '../scripts/seed-bank.mjs';
import { buildBankSql, validateBank, SESSION_QUESTION_COUNTS, TOTAL_QUESTIONS } from '../scripts/bank-sql.mjs';
import { readConfig, bankVersionFor as declaredBankVersion } from '../scripts/target.mjs';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

test('the header describes the bank that was built', () => {
  const summary = { sessions: [1, 2, 3, 4, 5, 6, 7, 8], total_questions: 150 };
  const header = seedHeader('v2-official-150', summary, 150);
  assert.match(header, /-- version {4}v2-official-150/);
  assert.match(header, /-- questions {2}150/);
  assert.match(header, /-- sessions {3}8 populated \(1, 2, 3, 4, 5, 6, 7, 8\)/);
  // The clause that used to be hardcoded and wrong.
  assert.doesNotMatch(header, /empty/);
});

test('the header names an empty session only when the table says so', () => {
  const summary = { sessions: [1, 2], total_questions: 30 };
  const header = seedHeader('v-test', summary, 30, { 1: 20, 2: 10, 5: 0, 8: 0 });
  assert.match(header, /-- sessions {3}2 populated \(1, 2\), 5 and 8 empty/);
});

test('the header does not claim a session is empty when it is not', () => {
  for (const s of Object.keys(SESSION_QUESTION_COUNTS)) {
    assert.ok(Number(SESSION_QUESTION_COUNTS[s]) > 0,
      `session ${s} must have questions`);
  }
  const summary = { sessions: Object.keys(SESSION_QUESTION_COUNTS).map(Number), total_questions: TOTAL_QUESTIONS };
  assert.doesNotMatch(seedHeader('v-test', summary, TOTAL_QUESTIONS), /empty/);
});

test('a bare --apply is refused: the target must be named', () => {
  assert.throws(() => resolveTargetFor(['--apply']),
    /--apply needs a target/);
});

test('--local applies to the local database', () => {
  const target = resolveTargetFor(['--local']);
  assert.equal(target.write, true);
  assert.equal(target.mode, 'local');
  assert.equal(target.kind, 'local');
});

test('--remote applies to the deployed database', () => {
  const target = resolveTargetFor([
    '--remote', '--db', 'newtons_playground',
  ]);
  assert.equal(target.write, true);
  assert.equal(target.mode, 'remote');
  assert.equal(target.kind, 'production');
  assert.equal(target.database, 'newtons_playground');
});

test('--apply --local is the same as --local', () => {
  const target = resolveTargetFor(['--apply', '--local']);
  assert.equal(target.write, true);
  assert.equal(target.mode, 'local');
});

test('two targets at once are refused', () => {
  assert.throws(() => resolveTargetFor(['--local', '--remote']),
    /cannot both be given/);
});

test('no flags writes the file and touches no database', () => {
  const target = resolveTargetFor([]);
  assert.equal(target.write, false);
});

test('the generated SQL contains no destructive statement', () => {
  const { statements } = buildBankSql('v-test-label');
  assert.ok(statements.length > 100, 'the bank is not empty');
  for (const statement of statements) {
    const verb = statement.trim().split(/\s+/)[0].toUpperCase();
    assert.equal(verb, 'INSERT', `unexpected statement: ${statement.slice(0, 60)}`);
  }
});

test('the generated SQL carries one version label and never another', () => {
  const { statements } = buildBankSql('v2-official-150');
  for (const statement of statements) {
    assert.ok(statement.includes("'v2-official-150'"),
      'every statement must name the bank it belongs to');
    assert.ok(!statement.includes("'v1-verified'"),
      'a statement must never touch another bank');
  }
});

test('the approved bank is what the generator reads', () => {
  const { summary, rows } = buildBankSql('v-test-label');
  assert.equal(summary.total_questions, TOTAL_QUESTIONS);
  assert.equal(rows.length, TOTAL_QUESTIONS);
  assert.deepEqual(summary.sessions, [1, 2, 3, 4, 5, 6, 7, 8]);
  for (const [session, want] of Object.entries(SESSION_QUESTION_COUNTS)) {
    const got = rows.filter((r) => r.session_no === Number(session)).length;
    assert.equal(got, Number(want), `session ${session} holds ${got} questions`);
  }
});

// --- THE LABEL ------------------------------------------------------------------
//
// The generator always builds the SAME 150 approved questions. Only the label
// is a choice, and the label is what every read on the server filters on.
//
// The default used to be `v1-verified` - the label of the OLDER, 60-question
// bank - so `npm run seed` produced a file whose header said "v1-verified" and
// whose body held 150 questions. Applied to a database serving `v1-verified`,
// those rows land inside the old bank's label, beside the old sixty, and the
// two banks become indistinguishable. Applied to a database serving
// `v2-official-150`, they land where nothing reads them.

test('the default label is the label of the bank that is built', () => {
  assert.equal(DEFAULT_BANK_VERSION, 'v2-official-150');
  assert.equal(selectedBankVersion([], {}), 'v2-official-150');
  assert.equal(selectedBankVersion([], { BANK_VERSION: 'v-explicit' }), 'v-explicit');
});

test('the label can be named on the command line, for a Windows shell', () => {
  assert.equal(selectedBankVersion(['--version', 'v2-official-150'], {}),
    'v2-official-150');
  // The flag wins over the environment.
  assert.equal(selectedBankVersion(['--version', 'v-flag'], { BANK_VERSION: 'v-env' }),
    'v-flag');
  // And a flag with no value is refused rather than silently ignored.
  assert.throws(() => selectedBankVersion(['--version'], {}), /needs a bank version/);
  assert.throws(() => selectedBankVersion(['--version', '--local'], {}),
    /needs a bank version/);
});

test('a remote write whose label disagrees with the target is refused', () => {
  const dir = mkdtempSync(join(tmpdir(), 'np-label-'));
  try {
    const configPath = join(dir, 'wrangler.staging.toml');
    writeFileSync(configPath, `name = "newtons-playground-staging"
[[d1_databases]]
binding = "DB"
database_name = "newtons-playground-staging"
database_id = "00000000-1111-2222-3333-444444444444"
[vars]
BANK_VERSION = "v2-official-150"
`);
    const target = resolveTargetFor([
      '--remote', '--db', 'newtons-playground-staging', '--config', configPath,
    ]);
    assert.equal(bankVersionRefusal(target, 'v2-official-150'), '');
    const refusal = bankVersionRefusal(target, 'v1-verified');
    assert.notEqual(refusal, '');
    assert.match(refusal, /v1-verified/);
    assert.match(refusal, /v2-official-150/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('a remote write with no label at all in the configuration is refused', () => {
  const dir = mkdtempSync(join(tmpdir(), 'np-label-'));
  try {
    const configPath = join(dir, 'wrangler.novars.toml');
    writeFileSync(configPath, `name = "newtons-playground-staging"
[[d1_databases]]
binding = "DB"
database_name = "newtons-playground-staging"
database_id = "00000000-1111-2222-3333-444444444444"
`);
    const target = resolveTargetFor([
      '--remote', '--db', 'newtons-playground-staging', '--config', configPath,
    ]);
    assert.match(bankVersionRefusal(target, 'v2-official-150'),
      /declares no BANK_VERSION/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('the local database is not refused for a differing label', () => {
  // The rehearsal runs the local Worker with `--var BANK_VERSION:...` on the
  // command line, so the configuration's own value is not the one the local
  // server serves. The local database is a scratch one; the difference is
  // printed there, not refused.
  const target = resolveTargetFor(['--local']);
  assert.equal(bankVersionRefusal(target, 'v2-official-150'), '');
});

test('the configuration reader sees the bank version a Worker is served with', () => {
  const dir = mkdtempSync(join(tmpdir(), 'np-label-'));
  try {
    const configPath = join(dir, 'wrangler.staging.toml');
    writeFileSync(configPath, `name = "newtons-playground-staging"
[vars]
BANK_VERSION = "v2-official-150"
PBKDF2_ITERATIONS = "10000"
`);
    const config = readConfig(configPath);
    assert.equal(declaredBankVersion(config), 'v2-official-150');
    assert.equal(config.vars.PBKDF2_ITERATIONS, '10000');
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
