/**
 * Build the D1 seed SQL for the assessment bank.
 *
 * Ported from `backend/app/seed.py`, with the same two carefulness rules:
 *
 *  1. **It is not a copy of the academic content.** It stores a question's id,
 *     its session, its law, its position in the session, its option count and its
 *     correct option index. No question text, no option text, no explanation: the
 *     server needs none of those to verify an answer, and duplicating them would
 *     create a second place for the approved material to drift.
 *
 *  2. **It validates the bank before loading it.** A bank that does not have
 *     exactly ten questions in six sessions, with 5 and 8 empty, is a discrepancy
 *     to be reported rather than a shape to be accommodated.
 *
 * data/questions.json is read once and only read. It is never written to.
 *
 * The loader is idempotent: an existing version is never overwritten, because an
 * attempt may already be scored against it and a silent reload would make a past
 * record unverifiable.
 */

import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
export const PROJECT_ROOT = join(HERE, '..', '..');
export const BANK_SOURCE = join(PROJECT_ROOT, 'data', 'questions.json');
// The app-level review overlay. It is the app's OWN source of truth for "this
// item is withheld from scoring while Educ reviews the source defect" - the
// quiz reads the same file to show the UNDER REVIEW notice and to skip the
// point. Deriving the server's `not_scored` flag from it keeps the two halves
// unable to disagree: an item the device withholds is, by construction, an
// item the server withholds.
export const OVERLAY_SOURCE = join(PROJECT_ROOT, 'data', 'educ_overlay',
  'corrections.json');

/**
 * The question ids the app withholds from scoring (`under_review: true`).
 *
 * A missing or unreadable overlay yields an EMPTY set rather than a throw: the
 * overlay is an app-side safeguard, not bank data, and a seed that could not
 * read it must still be able to load the approved bank (flagging nothing) -
 * never one that silently drops approved questions.
 *
 * Only Progress Check ids matter here (the bank this file seeds); challenge
 * ids in the overlay are Practice-only and are not in `assessment_questions`.
 */
export function readNotScoredOverlay(source = OVERLAY_SOURCE) {
  try {
    const decoded = JSON.parse(readFileSync(source, 'utf8'));
    const items = decoded && typeof decoded === 'object' ? decoded.items : null;
    if (!items || typeof items !== 'object' || Array.isArray(items)) {
      return new Set();
    }
    return new Set(
      Object.entries(items)
        .filter(([, value]) => value && value.under_review === true)
        .map(([qid]) => String(qid)),
    );
  } catch {
    return new Set();
  }
}

// Ported from backend/app/structure.py, which is itself a declared duplication
// of the app's ContentDB.SESSIONS table. See that file for why it is duplicated
// rather than parsed at runtime.
export const SESSION_TO_LAW = {
  1: 'first', 2: 'first',
  3: 'second', 4: 'second', 5: 'second',
  6: 'third', 7: 'third', 8: 'third',
};
// The APP bank: every one of the eight sessions, with the current official
// Progress Check length per session, mirroring `data/questions.json`
// (161 questions; reconciled 2026-12-06 - see config.js for the staging
// adoption blocker: the deployed staging bank is still v2-official-150 and
// must not be reseeded to 161 without EDUC approval).
//
// It used to say "sessions 5 and 8 are empty" and "ten questions each" - the
// shape of the placeholder bank that shipped before the official EDUC
// curriculum replaced it. That expectation made the local D1 refuse to seed
// at all, so every test in the suite failed at the server's front door, and
// the same check would have refused the official content in production.
export const SESSION_QUESTION_COUNTS = {
  1: 20, 2: 20, 3: 20, 4: 20, 5: 21, 6: 20, 7: 20, 8: 20,
};

export const TOTAL_QUESTIONS = 161;

export class BankDiscrepancy extends Error {}

export function readBank(source = BANK_SOURCE) {
  const decoded = JSON.parse(readFileSync(source, 'utf8'));
  if (typeof decoded !== 'object' || decoded === null || Array.isArray(decoded)) {
    throw new BankDiscrepancy('question bank is not a JSON object');
  }
  if (!Array.isArray(decoded.questions)) {
    throw new BankDiscrepancy('question bank has no questions array');
  }
  return decoded.questions;
}

export function validateBank(questions) {
  const seen = new Map();
  for (const question of questions) {
    if (!Number.isInteger(question.session)) {
      throw new BankDiscrepancy('a question has no integer session');
    }
    if (!seen.has(question.session)) seen.set(question.session, []);
    seen.get(question.session).push(question);
  }

  const expected = Object.keys(SESSION_QUESTION_COUNTS)
    .map(Number)
    .filter((s) => SESSION_QUESTION_COUNTS[s] > 0)
    .sort((a, b) => a - b);
  const actual = [...seen.keys()].sort((a, b) => a - b);
  if (actual.join(',') !== expected.join(',')) {
    throw new BankDiscrepancy(
      `populated sessions are [${actual}], expected [${expected}]`,
    );
  }

  let total = 0;
  for (const [session, rows] of seen) {
    const want = SESSION_QUESTION_COUNTS[session];
    if (rows.length !== want) {
      throw new BankDiscrepancy(
        `session ${session} holds ${rows.length} questions, expected ${want}`,
      );
    }
    const ids = rows.map((r) => String(r.id ?? ''));
    if (new Set(ids).size !== ids.length) {
      throw new BankDiscrepancy(`session ${session} repeats a question id`);
    }
    total += rows.length;
  }
  if (total !== TOTAL_QUESTIONS) {
    throw new BankDiscrepancy(
      `the bank holds ${total} questions, expected ${TOTAL_QUESTIONS}`,
    );
  }

  return { sessions: actual, total_questions: total };
}

/**
 * Project the verified bank into the rows the store needs.
 *
 * `q_index` is the question's position within its session, in bank order. This is
 * what makes "the ten expected questions" a checkable claim rather than a guess.
 */
export function project(questions, notScored = readNotScoredOverlay()) {
  const bySession = new Map();
  for (const question of questions) {
    const session = Number(question.session);
    if (!bySession.has(session)) bySession.set(session, []);
    bySession.get(session).push(question);
  }

  const rows = [];
  for (const [session, entries] of bySession) {
    const law = SESSION_TO_LAW[session];
    if (law === undefined) continue;
    entries.forEach((question, index) => {
      const options = question.a_en ?? [];
      const optionsTl = question.a_tl ?? [];
      rows.push({
        qid: String(question.id),
        session_no: session,
        law_id: law,
        q_index: index,
        option_count: options.length,
        correct_idx: Number(question.correct ?? 0),
        // 1 when the app overlay withholds this item from scoring (see
        // `readNotScoredOverlay` and migration 0012). The official key above
        // is still seeded unchanged; the flag only removes the item from the
        // server's `correct_count`, never from the question set.
        not_scored: notScored.has(String(question.id)) ? 1 : 0,
        // The words, from the same file the ids and the answer key came from
        // (migration 0011). They are seeded HERE as well as by the migration, so
        // that a database built by this script - a test database, a rebuilt local
        // bank - carries the same text a deployed one does, rather than a review
        // page that works in production and says "no text available" in a test.
        prompt_en: question.q_en ?? null,
        prompt_tl: question.q_tl ?? null,
        options_en: JSON.stringify(options),
        options_tl: JSON.stringify(optionsTl),
        answer_label: question.correct_note ?? null,
        explanation_en: question.e_en ?? null,
        explanation_tl: question.e_tl ?? null,
      });
    });
  }
  return rows;
}

/**
 * SQL single-quoted string literal. Quotes inside are doubled.
 *
 * A semicolon inside the material - twelve of the module's explanations have one
 * - is emitted as `char(59)`, exactly as migration 0011 does it. `npm run seed`
 * hands this file to `wrangler d1 execute --file`, and that entry point splits on
 * `;` without understanding a string literal, so a literal semicolon would end the
 * statement halfway through a sentence. What SQLite stores is the same character,
 * byte for byte.
 */
export function literal(value) {
  const text = String(value);
  const parts = text.split(';');
  if (parts.length === 1) return `'${text.replace(/'/g, "''")}'`;
  return parts
    .map((part) => `'${part.replace(/'/g, "''")}'`)
    .join(' || char(59) || ');
}

/** Build the seed statements for one bank version. */
export function buildBankSql(bankVersion, source = BANK_SOURCE) {
  const questions = readBank(source);
  const summary = validateBank(questions);
  const rows = project(questions);

  const sessions = new Map();
  for (const row of rows) {
    const key = row.session_no;
    if (!sessions.has(key)) sessions.set(key, { law_id: row.law_id, count: 0 });
    sessions.get(key).count += 1;
  }
  const sessionRows = [...sessions.entries()].sort((a, b) => a[0] - b[0]);

  const statements = [];

  statements.push(
    `INSERT INTO assessment_versions (version, source_file, question_count, session_count, loaded_at)`
    + ` SELECT ${literal(bankVersion)}, ${literal('data/questions.json')}, ${rows.length}, ${sessionRows.length},`
    + " strftime('%Y-%m-%dT%H:%M:%fZ', 'now')"
    + ` WHERE NOT EXISTS (SELECT 1 FROM assessment_versions WHERE version = ${literal(bankVersion)})`,
  );

  for (const [sessionNo, value] of sessionRows) {
    statements.push(
      `INSERT INTO assessment_sessions (version, session_no, law_id, question_count)`
      + ` SELECT ${literal(bankVersion)}, ${sessionNo}, ${literal(value.law_id)}, ${value.count}`
      + ` WHERE NOT EXISTS (SELECT 1 FROM assessment_sessions`
      + ` WHERE version = ${literal(bankVersion)} AND session_no = ${sessionNo})`,
    );
  }

  for (const row of rows) {
    statements.push(
      'INSERT INTO assessment_questions (version, qid, session_no, law_id, q_index,'
        + ' option_count, correct_idx, not_scored, prompt_en, prompt_tl, options_en, options_tl,'
        + ' answer_label, explanation_en, explanation_tl)'
        + ` SELECT ${literal(bankVersion)}, ${literal(row.qid)}, ${row.session_no}, ${literal(row.law_id)},`
        + ` ${row.q_index}, ${row.option_count}, ${row.correct_idx}, ${row.not_scored},`
        + ` ${literal(row.prompt_en)}, ${literal(row.prompt_tl)},`
        + ` ${literal(row.options_en)}, ${literal(row.options_tl)},`
        + ` ${literal(row.answer_label)}, ${literal(row.explanation_en)}, ${literal(row.explanation_tl)}`
        + ' WHERE NOT EXISTS (SELECT 1 FROM assessment_questions'
        + ` WHERE version = ${literal(bankVersion)} AND qid = ${literal(row.qid)})`,
    );
  }

  return { statements, summary, rows };
}

/**
 * Split a migration file into single statements.
 *
 * A deliberate port of `backend/app/db.py:_split_statements`: comment-only lines
 * are dropped BEFORE splitting on `;`, and each statement is then executed on its
 * own. Stripping comments afterwards would leave a statement whose trailing
 * fragment is a bare `-` and a syntax error.
 */
export function splitStatements(sql) {
  const kept = sql
    .split('\n')
    .filter((line) => !line.trim().startsWith('--'))
    .join('\n');
  return kept
    .split(';')
    .map((statement) => statement.trim())
    .filter((statement) => statement !== '');
}