/**
 * The test server.
 *
 * ## HOW REQUESTS REACH THE WORKER
 *
 * Two paths, and the choice is deliberate.
 *
 * `handle()` is called directly with a hand-built `Request`. That is the
 * Worker's actual exported entrypoint, the D1 binding is a real one, and the
 * PBKDF2 is real WebCrypto - so nearly everything is exercised. What this path
 * skips is the HTTP parsing in front of the Worker.
 *
 * That is not a small gap, because the layer in front of a Worker eats headers:
 * `wrangler dev` proxies requests, and BOTH `wrangler dev` and Miniflare's
 * `dispatchFetch` STRIP the `Authorization` request header before the isolate
 * sees it. Every teacher-scoped route in this API authenticates with a bearer
 * token in `Authorization`, so under either proxy the entire teacher half of the
 * API is untestable - and an untestable half is a half that ships broken. (It is
 * a local-runtime artefact only; on a deployed Worker the header arrives intact,
 * and that is verified against the live URL after deploy.)
 *
 * So the suite drives `handle()` directly, and `99-runtime-smoke.test.js` runs a
 * small set of requests through real workerd as well, to catch anything that
 * only behaves outside Node.
 *
 * ## ISOLATION
 *
 * Each Miniflare instance gets its OWN in-memory D1. A test cannot be made to
 * pass or fail by another test's data, and there is no cleanup pass to forget.
 */

import { readFileSync, readdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

import { Miniflare } from 'miniflare';

import { buildBankSql, splitStatements } from '../scripts/bank-sql.mjs';
import worker from '../src/index.js';

const HERE = dirname(fileURLToPath(import.meta.url));
export const CLOUDFLARE_ROOT = join(HERE, '..');
export const ORIGIN = 'http://worker.test';
export const BANK_VERSION = 'v1-verified';

/**
 * Apply the D1 migrations, then the bank, to a fresh database.
 *
 * The SAME migration files the deployment uses, read from the SAME directory. A
 * test that passed against a hand-copied schema while the real migrations drifted
 * would be worse than no test, so there is one copy of the schema and both paths
 * read it.
 *
 * One statement per `prepare()`, which is exactly what the Worker does and what
 * `wrangler d1 migrations apply` does. (Not `exec()`: D1's `exec()` is a bulk
 * entry point that re-parses the whole string and rejects both a leading comment
 * header and a lone multi-line statement.)
 */
/**
 * Run SQL against THIS test's own database.
 *
 * Used only to reach states the API deliberately cannot produce - a class with no
 * enrollment PIN, say, which is what every class that predates migration 0008
 * looks like forever. Asserting such a state through the public routes would mean
 * pretending the migration is optional, and worse, it would assert it against the
 * developer's own local database instead of the throwaway one.
 */
export async function sql(database, statement) {
  const result = await database.prepare(statement).all();
  return result.results ?? [];
}

async function prepareDatabase(database) {
  const migrationDir = join(CLOUDFLARE_ROOT, 'migrations');
  for (const file of readdirSync(migrationDir).filter((f) => f.endsWith('.sql')).sort()) {
    for (const statement of splitStatements(readFileSync(join(migrationDir, file), 'utf8'))) {
      try {
        await database.prepare(statement).run();
      } catch (error) {
        throw new Error(
          `migration ${file} failed: ${error.message}\n--- ${statement.slice(0, 200)}`,
        );
      }
    }
  }
  for (const statement of buildBankSql(BANK_VERSION).statements) {
    await database.prepare(statement).run();
  }
}

/**
 * Start an isolated Worker.
 *
 * Miniflare loads the REAL `src/index.js`, so `dispatchViaWorkerd` reaches the
 * same code the deployment runs. `dispatch` calls that same exported entrypoint
 * directly, bypassing the proxy that would eat the `Authorization` header.
 *
 * `bindings` defaults to the DEPLOYED defaults, not the local development ones in
 * `.dev.vars`: the deployed Worker has registration closed and a minimal health
 * check, and the suite should test what ships.
 */
export async function startServer(bindings = {}, {
  seed = true,
  // `persist` names a directory on disk instead of memory, and `databaseName`
  // fixes the binding's database name. Two sequential instances pointed at the
  // same pair SHARE one database - the port of any Python test that ran two
  // `serve()` processes over the same SQLite file (Python: one file, many
  // servers; here: one persisted D1, many Miniflare instances). Instances must
  // not overlap in time: SQLite/Wrangler do not coordinate concurrent writers.
  persist = false,
  databaseName = null,
} = {}) {
  const miniflare = new Miniflare({
    modules: true,
    scriptPath: join(CLOUDFLARE_ROOT, 'src', 'index.js'),
    modulesRoot: CLOUDFLARE_ROOT,
    modulesRules: [{ type: 'ESModule', include: ['**/*.js'] }],
    d1Databases: { DB: databaseName ?? `np-test-${Math.random().toString(36).slice(2, 10)}` },
    d1Persist: persist,
    bindings: {
      BANK_VERSION,
      ALLOW_TEACHER_REGISTRATION: '1',
      HEALTH_VERBOSE: '0',
      PBKDF2_ITERATIONS: '10000',
      ...bindings,
    },
    compatibilityDate: '2025-01-01',
  });

  const database = await miniflare.getD1Database('DB');
  if (seed) await prepareDatabase(database);

  const env = await miniflare.getBindings();

  return {
    env,
    miniflare,
    database,
    /** The exported Worker entrypoint, called directly. */
    async dispatch(path, init = {}) {
      return worker.fetch(new Request(`${ORIGIN}${path}`, init), env, {});
    },
    /** The same Worker, reached through real workerd instead of a direct call. */
    dispatchViaWorkerd: (path, init = {}) => miniflare.dispatchFetch(`${ORIGIN}${path}`, init),
    async dispose() {
      await miniflare.dispose();
    },
  };
}