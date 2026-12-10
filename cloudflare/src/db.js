/**
 * D1 access helpers and the per-request read cache.
 *
 * ## WHY THERE IS NO `BEGIN IMMEDIATE` HERE
 *
 * `backend/app/db.py` wraps every write in `BEGIN IMMEDIATE` ... `COMMIT`, and
 * `store.Register.register` relies on it for three guarantees. D1 has no
 * interactive transactions: each `prepare().run()` is its own implicit
 * transaction, and `db.batch()` is the only atomic unit - one implicit
 * transaction for the whole array, aborted and rolled back together if any
 * statement fails.
 *
 * Each Python transaction has therefore been rebuilt as an explicit `batch()`,
 * and each read-then-decide has been rewritten as a single guarded statement
 * whose WHERE clause is the decision. See store.js for the one that matters
 * most.
 */

const CACHE = Symbol('bank-cache');

/** Run one statement and return `null` when there are no rows. */
export async function first(env, sql, ...params) {
  const statement = env.DB.prepare(sql);
  const bound = params.length > 0 ? statement.bind(...params) : statement;
  return (await bound.first()) ?? null;
}

/** Run one statement and return every row. */
export async function all(env, sql, ...params) {
  const statement = env.DB.prepare(sql);
  const bound = params.length > 0 ? statement.bind(...params) : statement;
  const result = await bound.all();
  return result.results ?? [];
}

/** Run one write. Returns the D1 result, whose `meta.changes` is the row count. */
export async function run(env, sql, ...params) {
  const statement = env.DB.prepare(sql);
  const bound = params.length > 0 ? statement.bind(...params) : statement;
  return bound.run();
}

/** Run many statements in one atomic transaction. */
export function batch(env, statements) {
  return env.DB.batch(statements);
}

/** Build a bound statement for use inside a `batch()`. */
export function stmt(env, sql, params = []) {
  const statement = env.DB.prepare(sql);
  return params.length > 0 ? statement.bind(...params) : statement;
}

export function changesOf(result) {
  return Number(result?.meta?.changes ?? 0);
}

export function firstOf(results) {
  return (results && results.length > 0 ? results[0] : null) ?? null;
}

/**
 * Did D1 reject this write on a constraint?
 *
 * D1 surfaces SQLite's own error text, so the UNIQUE/PRIMARY KEY/CHECK names in
 * it are the same ones the local backend sees. The message is never returned to
 * a caller - it exists only so a caller can turn a constraint into the same
 * `409`/`4xx` the Python `sqlite3.IntegrityError` handler produced.
 */
export function isConstraintError(error) {
  if (!error) return false;
  const text = String(error.message ?? error);
  return (
    text.includes('constraint failed') ||
    text.includes('UNIQUE constraint') ||
    text.includes('PRIMARY KEY') ||
    text.includes('CHECK constraint') ||
    text.includes('FOREIGN KEY')
  );
}

/**
 * The question bank, memoised for the lifetime of one request.
 *
 * The Python code re-queries the bank per attempt, which a single
 * `attempts:sync` batch of up to 50 turns into up to 150 identical reads. In a
 * Worker those are billable D1 rows read. This caches the three bank lookups
 * for the duration of a request, which is exactly as long as the answer can
 * legitimately be true: a request is not long enough for an operator to change
 * the bank underneath it.
 *
 * Created lazily and attached to `env` with a Symbol key so nothing else can
 * collide with it.
 */
export function bank(env) {
  if (!env[CACHE]) {
    env[CACHE] = {
      sessionLawMap: null,
      lawIdAllowed: new Map(),
      expected: new Map(),
      sessionCounts: new Map(),
    };
  }
  return env[CACHE];
}

export function invalidateBank(env) {
  env[CACHE] = null;
}

/** The authoritative session-to-law mapping, read from the bank. */
export async function sessionLawMap(env, version) {
  const cache = bank(env);
  if (cache.sessionLawMap === null) {
    const rows = await all(
      env,
      'SELECT session_no, law_id FROM assessment_sessions WHERE version = ?',
      version,
    );
    cache.sessionLawMap = new Map(rows.map((r) => [Number(r.session_no), String(r.law_id)]));
  }
  return cache.sessionLawMap;
}

/**
 * The laws this bank has questions for.
 *
 * The query used to read `SELECT DISTINCT law_id FROM assessment_questions`
 * with NO version filter, so the answer was the union of every bank in the
 * database. A database that holds more than one bank - which is the whole
 * point of the version label - would therefore say a law was known when the
 * SERVED bank has no questions for it, and a later bank could add a law that
 * the bank being served had never heard of.
 *
 * It is filtered now, and the cache is keyed by version so that two versions
 * in one request cannot see each other's answer.
 */
export async function lawIdAllowed(env, version) {
  const cache = bank(env);
  if (!cache.lawIdAllowed.has(version)) {
    const rows = await all(
      env,
      'SELECT DISTINCT law_id FROM assessment_questions WHERE version = ?',
      version,
    );
    cache.lawIdAllowed.set(
      version,
      rows.length > 0 ? rows.map((r) => String(r.law_id)).sort() : ['first'],
    );
  }
  return cache.lawIdAllowed.get(version);
}

export async function loadExpected(env, version, session) {
  const cache = bank(env);
  const key = `${version}:${session}`;
  if (!cache.expected.has(key)) {
    const rows = await all(
      env,
      'SELECT qid, session_no, q_index, option_count, correct_idx, not_scored, law_id'
        + ' FROM assessment_questions WHERE version = ? AND session_no = ?'
        + ' ORDER BY q_index',
      version,
      session,
    );
    cache.expected.set(key, rows);
  }
  return cache.expected.get(key);
}

/** The question count the bank records for a content session, or null. */
export async function sessionQuestionCount(env, version, session) {
  const cache = bank(env);
  const key = `${version}:${session}`;
  if (!cache.sessionCounts.has(key)) {
    const row = await first(
      env,
      'SELECT question_count FROM assessment_sessions WHERE version = ? AND session_no = ?',
      version,
      session,
    );
    cache.sessionCounts.set(key, row ? Number(row.question_count) : null);
  }
  return cache.sessionCounts.get(key);
}