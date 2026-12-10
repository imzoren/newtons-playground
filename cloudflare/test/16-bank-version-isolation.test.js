/**
 * THE BANK MUST NOT BE READ ACROSS VERSIONS.
 *
 * Every row the server scores against carries a version label, and the label
 * is the discriminator: `WHERE version = ?`. A read that forgets the filter
 * does not just return "more rows" - it returns rows from a DIFFERENT bank,
 * and the server then believes a question exists (or does not exist) because
 * some other bank says so.
 *
 * Two banks in one database is not an accident to guard against; it is the
 * design. The production database holds `v1-verified` today and will hold
 * `v2-official-150` after the approved change, and both have to be able to
 * sit in the same place while only one of them is served.
 *
 * These tests:
 *
 *   - check every statement in the Worker that reads the bank carries a
 *     version filter (a static check over the source, so a new query cannot
 *     join the family without one);
 *   - check the one read that had none - the "which laws does this bank know"
 *     lookup - now filters, and now keeps its answers apart per version.
 *
 * No database is touched: the second test drives the data layer with a stub.
 */

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

import { lawIdAllowed } from '../src/db.js';

const HERE = dirname(fileURLToPath(import.meta.url));
const SRC = join(HERE, '..', 'src');

const BANK_TABLES = /assessment_(questions|sessions|versions)\b/g;

/** Every source file in the Worker's source directory. */
function sourceFiles() {
  return readdirSync(SRC)
    .filter((name) => name.endsWith('.js'))
    .map((name) => join(SRC, name));
}

test('every read of the bank filters on the version', () => {
  const offenders = [];
  for (const path of sourceFiles()) {
    const text = readFileSync(path, 'utf8');
    for (const match of text.matchAll(BANK_TABLES)) {
      const start = match.index;
      // The comment the reference sits in is not a query. The source's
      // comments are their own lines, so a line that begins with a comment
      // marker is skipped.
      const lineStart = text.lastIndexOf('\n', start) + 1;
      const line = text.slice(lineStart, start).trim();
      if (line.startsWith('//') || line.startsWith('*') || line.startsWith('/*')) {
        continue;
      }
      // The statement the reference belongs to: from the reference to the end
      // of the line the SQL string is built on, plus the following lines,
      // because these are built by string concatenation.
      const window = text.slice(start, start + 400);
      if (!/version\s*=\s*\?/.test(window)) {
        const number = text.slice(0, start).split('\n').length;
        offenders.push(`${path.replace(/\\/g, '/')}:${number} ${match[0]}`);
      }
    }
  }
  assert.deepEqual(offenders, [],
    'these reads of the bank do not filter on a version');
});

test('the allowed-law lookup filters on the version it is asked about', async () => {
  const seen = [];
  const env = {
    DB: {
      prepare(sql) {
        seen.push(sql);
        return {
          bind(...params) {
            seen[seen.length - 1] = { sql, params };
            return {
              async all() {
                return { results: [{ law_id: 'first' }, { law_id: 'second' }] };
              },
            };
          },
        };
      },
    },
  };

  const allowed = await lawIdAllowed(env, 'v2-official-150');
  assert.deepEqual(allowed, ['first', 'second']);
  const first = seen[0];
  assert.match(first.sql, /FROM assessment_questions/);
  assert.match(first.sql, /WHERE version = \?/);
  assert.deepEqual(first.params, ['v2-official-150']);
});

test('two versions in one request do not see each other\'s answer', async () => {
  const asked = [];
  const env = {
    DB: {
      prepare(sql) {
        return {
          bind(...params) {
            asked.push(params[0]);
            const rows = params[0] === 'v2-official-150'
              ? [{ law_id: 'first' }, { law_id: 'second' }]
              : [{ law_id: 'first' }];
            return { async all() { return { results: rows }; } };
          },
        };
      },
    },
  };

  const v2 = await lawIdAllowed(env, 'v2-official-150');
  const v1 = await lawIdAllowed(env, 'v1-verified');
  assert.deepEqual(v2, ['first', 'second']);
  assert.deepEqual(v1, ['first']);
  assert.deepEqual(asked, ['v2-official-150', 'v1-verified']);
});
