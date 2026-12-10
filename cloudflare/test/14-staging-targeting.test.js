/**
 * WHICH DATABASE DOES A WRITE GO TO?
 *
 * Two scripts in this repository write to D1: `seed-bank.mjs` and
 * `create-teacher.mjs`. Both used to hardcode the production database name,
 * and the teacher script defaulted to `--remote`. A staging operator who ran
 * either of them without a flag would have written to PRODUCTION - silently,
 * because a seed that lands in the wrong database still looks like a seed
 * that worked, and a teacher that lands in the wrong database is a teacher
 * with a real password hash in it.
 *
 * These tests pin the rules that close that hole:
 *
 *   - NO TARGET MEANS NO WRITE;
 *   - a staging target resolves to the staging configuration and the staging
 *     database, and to nothing else;
 *   - local targeting stays local;
 *   - production cannot be selected by accident;
 *   - conflicting or incomplete arguments are refused;
 *   - the generated seed SQL is INSERT-only and carries the selected version.
 *
 * No test here touches a database. The resolution is a pure function over
 * arguments and a configuration file, so the whole file is safe to run.
 */

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

import {
  resolveTarget, parseTarget, readConfig, classify, wranglerArgs, describe,
  TargetError, MODE_LOCAL, MODE_REMOTE,
} from '../scripts/target.mjs';
import { buildBankSql } from '../scripts/bank-sql.mjs';

const PRODUCTION_CONFIG = `name = "newtons-playground"
main = "src/index.js"
compatibility_date = "2025-01-01"
workers_dev = true

[[d1_databases]]
binding = "DB"
database_name = "newtons_playground"
database_id = "35b8adea-741e-4b89-9199-316001e97c02"
migrations_dir = "migrations"

[vars]
BANK_VERSION = "v1-verified"
`;

const STAGING_CONFIG = `name = "newtons-playground-staging"
main = "src/index.js"
compatibility_date = "2025-01-01"
workers_dev = true

[[d1_databases]]
binding = "DB"
database_name = "newtons-playground-staging"
database_id = "00000000-1111-2222-3333-444444444444"
migrations_dir = "migrations"

[vars]
BANK_VERSION = "v2-official-150"
`;

function workspace() {
  const dir = mkdtempSync(join(tmpdir(), 'np-target-'));
  writeFileSync(join(dir, 'wrangler.toml'), PRODUCTION_CONFIG);
  writeFileSync(join(dir, 'wrangler.staging.toml'), STAGING_CONFIG);
  return dir;
}

test('no target means no database write', () => {
  const dir = workspace();
  try {
    const target = resolveTarget([], { cwd: dir });
    assert.equal(target.write, false);
    assert.match(target.reason, /no target/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('a staging target resolves only to the staging configuration and database', () => {
  const dir = workspace();
  try {
    const target = resolveTarget([
      '--remote', '--db', 'newtons-playground-staging',
      '--config', join(dir, 'wrangler.staging.toml'),
    ], { cwd: dir });
    assert.equal(target.write, true);
    assert.equal(target.mode, MODE_REMOTE);
    assert.equal(target.kind, 'staging');
    assert.equal(target.worker, 'newtons-playground-staging');
    assert.equal(target.database, 'newtons-playground-staging');
    assert.equal(target.id, '00000000-1111-2222-3333-444444444444');
    // The production id and database must not appear anywhere in it.
    const rendered = JSON.stringify(target);
    assert.doesNotMatch(rendered, /35b8adea/);
    assert.doesNotMatch(rendered, /newtons_playground"/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('the staging database cannot be reached through the production configuration', () => {
  const dir = workspace();
  try {
    assert.throws(() => resolveTarget([
      '--remote', '--db', 'newtons-playground-staging',
    ], { cwd: dir }), TargetError);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('local targeting stays local', () => {
  const dir = workspace();
  try {
    const target = resolveTarget(['--local'], { cwd: dir });
    assert.equal(target.write, true);
    assert.equal(target.mode, MODE_LOCAL);
    assert.equal(target.kind, MODE_LOCAL);
    assert.equal(target.database, 'newtons_playground');
    const args = wranglerArgs(target, { file: 'seed.sql' });
    assert.ok(args.includes('--local'));
    assert.ok(!args.includes('--remote'));
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('production requires an explicit target and cannot be selected by accident', () => {
  const dir = workspace();
  try {
    // A remote write with no database named is refused.
    assert.throws(() => resolveTarget(['--remote'], { cwd: dir }),
      /must name the database/);
    // A remote write that names a database not in the configuration is refused.
    assert.throws(() => resolveTarget(['--remote', '--db', 'somewhere_else'],
      { cwd: dir }), /no D1 binding named/);
    // The production database is reachable ONLY by naming it and the
    // configuration that declares it.
    const target = resolveTarget([
      '--remote', '--db', 'newtons_playground',
    ], { cwd: dir });
    assert.equal(target.kind, 'production');
    assert.equal(target.database, 'newtons_playground');
    assert.equal(target.id, '35b8adea-741e-4b89-9199-316001e97c02');
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('conflicting target arguments are rejected', () => {
  const dir = workspace();
  try {
    assert.throws(() => parseTarget(['--local', '--remote']),
      /cannot both be given/);
    assert.throws(() => parseTarget(['--apply']),
      /--apply needs a target/);
    assert.throws(() => parseTarget(['--db', '  ']), /needs a database name/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('an incomplete target is rejected', () => {
  const dir = workspace();
  try {
    // A binding with no id cannot be written to.
    writeFileSync(join(dir, 'broken.toml'), `name = "x"
[[d1_databases]]
binding = "DB"
database_name = "newtons_playground"
`);
    assert.throws(() => resolveTarget([
      '--remote', '--db', 'newtons_playground', '--config', join(dir, 'broken.toml'),
    ], { cwd: dir }), /no database_id/);
    // A configuration that does not exist is refused, not ignored.
    assert.throws(() => resolveTarget([
      '--remote', '--db', 'newtons_playground', '--config', join(dir, 'nope.toml'),
    ], { cwd: dir }), /no wrangler configuration/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('a target is classified before anything is written', () => {
  assert.equal(classify('newtons-playground', 'newtons_playground'), 'production');
  assert.equal(classify('newtons-playground-staging', 'newtons-playground-staging'),
    'staging');
  assert.equal(classify('newtons-playground-staging', 'newtons_playground-staging'),
    'staging');
});

test('the resolved target is described in words an operator can read', () => {
  const dir = workspace();
  try {
    const target = resolveTarget([
      '--remote', '--db', 'newtons-playground-staging',
      '--config', join(dir, 'wrangler.staging.toml'),
    ], { cwd: dir });
    const text = describe(target);
    assert.match(text, /staging/);
    assert.match(text, /newtons-playground-staging/);
    assert.doesNotMatch(text, /35b8adea/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('the configuration reader sees the worker, the bindings and the id', () => {
  const dir = workspace();
  try {
    const config = readConfig(join(dir, 'wrangler.staging.toml'));
    assert.equal(config.name, 'newtons-playground-staging');
    assert.equal(config.d1.length, 1);
    assert.equal(config.d1[0].database_name, 'newtons-playground-staging');
    assert.equal(config.d1[0].database_id, '00000000-1111-2222-3333-444444444444');
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('the generated seed SQL remains INSERT-only and uses the selected version', () => {
  const { statements } = buildBankSql('v2-official-150');
  assert.ok(statements.length > 100);
  for (const statement of statements) {
    assert.equal(statement.trim().split(/\s+/)[0].toUpperCase(), 'INSERT');
    assert.ok(statement.includes("'v2-official-150'"));
    assert.ok(!statement.includes("'v1-verified'"));
  }
});
