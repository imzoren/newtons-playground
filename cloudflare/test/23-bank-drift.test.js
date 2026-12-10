/**
 * Bank-drift guard.
 *
 * Three places state what the question bank holds, and they must agree:
 *
 *   1. `data/questions.json`            - the bank the Godot app serves;
 *   2. `cloudflare/scripts/bank-sql.mjs` - the seed validator;
 *   3. `cloudflare/src/config.js`        - the runtime's session table.
 *
 * When they drifted (app bank grew to 161 while both server tables still
 * said 150), every Cloudflare test failed at seeding and Sessions 2 and 5
 * could never be scored end-to-end. This test pins all three to the same
 * numbers so the next drift fails HERE, loudly, instead of at the front
 * door of the whole suite.
 *
 * NOTE on scope: aligning the LOCAL tables to the app bank (161) does not
 * adopt 161 on staging. The deployed staging bank is `v2-official-150`;
 * reseeding it to the 161-question app bank is blocked pending EDUC
 * approval of the expanded S2/S5 content (see the repair report). This
 * test guards code/data consistency, not deployment state.
 */

import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

import { PROJECT_ROOT } from './harness.mjs';
import {
  SESSION_QUESTION_COUNTS as SEED_COUNTS,
  TOTAL_QUESTIONS as SEED_TOTAL,
  readBank,
  validateBank,
} from '../scripts/bank-sql.mjs';
import {
  SESSION_QUESTION_COUNTS as RUNTIME_COUNTS,
  TOTAL_QUESTIONS as RUNTIME_TOTAL,
} from '../src/config.js';

function countsFromBankFile() {
  const decoded = JSON.parse(readFileSync(join(PROJECT_ROOT, 'data', 'questions.json'), 'utf8'));
  const counts = {};
  for (const q of decoded.questions) {
    counts[q.session] = (counts[q.session] ?? 0) + 1;
  }
  return counts;
}

test('seed validator, runtime table and questions.json agree', () => {
  const actual = countsFromBankFile();
  for (const [session, count] of Object.entries(actual)) {
    assert.equal(SEED_COUNTS[session], count, `seed validator session ${session}`);
    assert.equal(RUNTIME_COUNTS[session], count, `runtime table session ${session}`);
  }
  const total = Object.values(actual).reduce((a, b) => a + b, 0);
  assert.equal(SEED_TOTAL, total);
  assert.equal(RUNTIME_TOTAL, total);
});

test('validateBank accepts the current app bank', () => {
  const summary = validateBank(readBank());
  const actual = countsFromBankFile();
  assert.equal(summary.total_questions, Object.values(actual).reduce((a, b) => a + b, 0));
  assert.deepEqual(summary.sessions, Object.keys(actual).map(Number).sort((a, b) => a - b));
});
