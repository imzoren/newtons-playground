/**
 * THE REAL CONFIGURATIONS, NOT EXAMPLES.
 *
 * `14-staging-targeting.test.js` proves the RESOLVER behaves. It does so with
 * configurations it writes into a temporary directory, which means it would
 * still pass if somebody edited the repository's own `wrangler.toml` and
 * `wrangler.staging.toml` into something dangerous.
 *
 * So this file reads the two configurations that are actually in the
 * repository and pins the things that must never change:
 *
 *   - the staging configuration resolves to the STAGING database, with an id
 *     of its own, and never to the production one;
 *   - the production configuration still points at the production database;
 *   - neither configuration mentions the other's database, worker or id;
 *   - the staging configuration carries the approved bank version, and the
 *     production one still carries the old one;
 *   - the two configurations are genuinely separate files, so a staging
 *     command can never pick up the production bindings by accident.
 *
 * Nothing here writes to a database, and nothing here reads a credential.
 */

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

import {
  resolveTarget, readConfig, describe, TargetError,
} from '../scripts/target.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '..');
const PRODUCTION_CONFIG = join(ROOT, 'wrangler.toml');
const STAGING_CONFIG = join(ROOT, 'wrangler.staging.toml');

const PRODUCTION_DATABASE = 'newtons_playground';
const PRODUCTION_WORKER = 'newtons-playground';
const PRODUCTION_ID = '35b8adea-741e-4b89-9199-316001e97c02';
const STAGING_DATABASE = 'newtons-playground-staging';
const STAGING_WORKER = 'newtons-playground-staging';
const STAGING_ID = '6f5a961a-aad8-4e5e-ae0f-a4d86c3cc3e2';

function body(path) {
  return readFileSync(path, 'utf8');
}

test('the production configuration still points at the production database', () => {
  const config = readConfig(PRODUCTION_CONFIG);
  assert.equal(config.name, PRODUCTION_WORKER);
  assert.equal(config.d1.length, 1);
  assert.equal(config.d1[0].database_name, PRODUCTION_DATABASE);
  assert.equal(config.d1[0].database_id, PRODUCTION_ID);
  assert.equal(config.d1[0].binding, 'DB');
});

test('the staging configuration points at the staging database', () => {
  const config = readConfig(STAGING_CONFIG);
  assert.equal(config.name, STAGING_WORKER);
  assert.equal(config.d1.length, 1);
  assert.equal(config.d1[0].database_name, STAGING_DATABASE);
  assert.equal(config.d1[0].database_id, STAGING_ID);
  assert.equal(config.d1[0].binding, 'DB');
});

test('the staging configuration mentions nothing from production', () => {
  const text = body(STAGING_CONFIG);
  assert.doesNotMatch(text, new RegExp(PRODUCTION_ID));
  assert.doesNotMatch(text, new RegExp(`"${PRODUCTION_DATABASE}"`));
  assert.doesNotMatch(text, new RegExp(`"${PRODUCTION_WORKER}"`));
  // The production hostname, too: a staging Worker must not answer on it.
  assert.doesNotMatch(text, /newtons-playground\.mondigozoren6\.workers\.dev/);
  // And no secret: the live Worker has none, so the staging one needs none.
  // This looks for an ASSIGNMENT of a secret-looking key - a comment that
  // says "no secret" is not a secret.
  assert.doesNotMatch(text,
    /^\s*[A-Z_]*(PASSWORD|SECRET|TOKEN|API_KEY|PRIVATE_KEY)[A-Z_]*\s*=/m);
});

test('the production configuration mentions nothing from staging', () => {
  const text = body(PRODUCTION_CONFIG);
  assert.doesNotMatch(text, new RegExp(STAGING_ID));
  assert.doesNotMatch(text, new RegExp(`"${STAGING_DATABASE}"`));
  assert.doesNotMatch(text, new RegExp(`"${STAGING_WORKER}"`));
});

test('each configuration carries its own bank version', () => {
  assert.match(body(STAGING_CONFIG), /BANK_VERSION\s*=\s*"v2-official-150"/);
  assert.match(body(PRODUCTION_CONFIG), /BANK_VERSION\s*=\s*"v1-verified"/);
});

test('a staging write through the real staging configuration resolves to staging', () => {
  const target = resolveTarget([
    '--remote', '--db', STAGING_DATABASE, '--config', STAGING_CONFIG,
  ], { cwd: ROOT });
  assert.equal(target.write, true);
  assert.equal(target.kind, 'staging');
  assert.equal(target.worker, STAGING_WORKER);
  assert.equal(target.database, STAGING_DATABASE);
  assert.equal(target.id, STAGING_ID);
  assert.match(describe(target), /STAGING/);
  assert.doesNotMatch(describe(target), new RegExp(PRODUCTION_ID));
});

test('the production database cannot be reached through the real staging configuration', () => {
  assert.throws(() => resolveTarget([
    '--remote', '--db', PRODUCTION_DATABASE, '--config', STAGING_CONFIG,
  ], { cwd: ROOT }), TargetError);
});

test('the staging database cannot be reached through the real production configuration', () => {
  assert.throws(() => resolveTarget([
    '--remote', '--db', STAGING_DATABASE, '--config', PRODUCTION_CONFIG,
  ], { cwd: ROOT }), TargetError);
});

test('the two configurations are separate files', () => {
  // If they were ever the same file, a staging command could reach the
  // production bindings by accident. The staging file has to be its own.
  assert.notEqual(PRODUCTION_CONFIG, STAGING_CONFIG);
  assert.doesNotMatch(body(STAGING_CONFIG), /\[env\./);
});
