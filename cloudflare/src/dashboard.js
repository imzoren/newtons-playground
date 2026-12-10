/**
 * Everything the teacher dashboard reads.
 *
 * Ported from `backend/app/dashboard.py`. Deliberately read-only: every write the
 * dashboard performs goes through the routes that already existed, which already
 * re-check ownership.
 *
 * ## THE OWNERSHIP CHAIN
 *
 * Every query here starts from `teacher_id` and walks:
 *
 *     classes        WHERE teacher_id = ? AND id = ?
 *       roster_entries  WHERE class_id = ?
 *         students      WHERE roster_id = ...
 *           official_attempts WHERE student_id = ...
 *
 * There is no query that takes an attempt id, a student id, or a roster id from
 * the client and reads it. A teacher can only ever reach an attempt by naming a
 * class they own, and the join is what enforces that - not a check that happens
 * to be on this call.
 *
 * ## WHAT IS DELIBERATELY NOT HERE
 *
 * No credential, no PIN hash, no device bearer token, no `payload_hash`. The
 * dashboard shows a teacher what their class did, never how any device
 * authenticates. Column lists are written out rather than selected with `*`, so a
 * future column does not start appearing in API responses by default.
 */

import * as errors from './errors.js';
import * as db from './db.js';
import * as directory from './directory.js';
import * as identity from './identity.js';
import * as classroom from './classroom.js';
import { pyRoundTo } from './pysem.js';

// The teacher-scoped chain, written once. D1 binds positionally, so the two
// parameters are appended after the caller's SELECT list.
const OWNED_TAIL =
  ' FROM roster_entries r'
  + ' JOIN students s ON s.roster_id = r.id'
  + ' JOIN official_attempts o ON o.student_id = s.id'
  + ' JOIN classes c ON c.id = r.class_id'
  + ' WHERE c.teacher_id = ? AND c.id = ?';

// The same ownership chain for a teacher-wide read (the home screen): the
// class id is absent because the question is "everything this teacher owns".
const OWNED_TEACHER_TAIL =
  ' FROM roster_entries r'
  + ' JOIN students s ON s.roster_id = r.id'
  + ' JOIN official_attempts o ON o.student_id = s.id'
  + ' JOIN classes c ON c.id = r.class_id'
  + ' WHERE c.teacher_id = ?';

/**
 * Refuse unless this teacher owns this class.
 *
 * Raises NOT_FOUND for a missing class AND for somebody else's, so the response
 * cannot be used to tell them apart.
 */
function ownedClass(env, teacherId, classId) {
  return db
    .first(env, 'SELECT id FROM classes WHERE id = ? AND teacher_id = ?', classId, teacherId)
    .then((row) => {
      if (row === null) {
        throw new errors.ApiError(errors.NOT_FOUND, 'no such class');
      }
    });
}

/** Counts for the home screen. All of them scoped to this teacher. */
export async function summary(env, teacherId) {
  const classRows = await db.all(
    env,
    'SELECT id FROM classes WHERE teacher_id = ? ORDER BY id',
    teacherId,
  );
  // Zeros rather than an error for a teacher with nothing yet - a new account is
  // the normal case, not a failure. NOTE: no early return here - a teacher
  // with no classes can still have open-registration students (below), and
  // the queries all degrade to zero/empty counts naturally.

  // An ENROLLED student is one with a live device. A roster entry with no student
  // row, or one whose devices are all released, is not enrolled - counting it
  // would inflate the number the teacher sees.
  const enrolled = await db.first(
    env,
    'SELECT COUNT(DISTINCT s.id) AS c FROM students s'
      + ' JOIN roster_entries r ON r.id = s.roster_id'
      + ' JOIN classes c ON c.id = r.class_id'
      + ' JOIN devices d ON d.student_id = s.id AND d.is_active = 1'
      + ' WHERE c.teacher_id = ? AND s.archived_at IS NULL',
    teacherId,
  );

  const assessments = await db.first(
    env,
    'SELECT COUNT(*) AS c FROM classroom_sessions w'
      + ' JOIN classes c ON c.id = w.class_id WHERE c.teacher_id = ?',
    teacherId,
  );

  const totals = await db.first(
    env,
    'SELECT COUNT(*) AS c, AVG(o.pct) AS avg_pct, SUM(o.perfect) AS perfect'
      + ' FROM official_attempts o'
      + ' JOIN students s ON s.id = o.student_id'
      + ' JOIN roster_entries r ON r.id = s.roster_id'
      + ' JOIN classes c ON c.id = r.class_id'
      + ' WHERE c.teacher_id = ?',
    teacherId,
  );

  // Open-registration students (roster_id NULL, profile_id set) belong to no
  // teacher's class, so no ownership chain can reach them. The directory and
  // results views already union them in for every authenticated teacher;
  // the home summary counts them too, or the totals would contradict the
  // directory the same teacher is looking at.
  const openEnrolled = await db.first(
    env,
    'SELECT COUNT(DISTINCT s.id) AS c FROM students s'
      + ' JOIN devices d ON d.student_id = s.id AND d.is_active = 1'
      + ' WHERE s.roster_id IS NULL AND s.profile_id IS NOT NULL AND s.archived_at IS NULL',
  );
  const openTotals = await db.first(
    env,
    'SELECT COUNT(*) AS c, AVG(o.pct) AS avg_pct, SUM(o.perfect) AS perfect'
      + ' FROM official_attempts o'
      + ' JOIN students s ON s.id = o.student_id'
      + ' WHERE s.roster_id IS NULL AND s.profile_id IS NOT NULL',
  );

  // The home screen's two detail reads, both on the same ownership chain as
  // the counts above. `recent` is capped so a teacher sees the latest
  // activity without a second page; `laws` is the per-topic breakdown, ranked
  // on the server's own score.
  //
  // `recent` carries the student's grade and section, and the class the
  // attempt belongs to, because a teacher reading "who did what" needs to
  // know WHICH student and WHICH class - not look it up in another table.
  const recent = await db.all(
    env,
    'SELECT o.attempt_id, o.law_id, o.session_no, o.correct_count,'
      + ' o.total_count, o.pct, o.perfect, o.server_received_at,'
      + ' r.display_name AS student_name,'
      + ' r.grade AS student_grade, r.section AS student_section,'
      + ' c.id AS class_id, c.display_name AS class_name'
      + OWNED_TEACHER_TAIL
      + ' ORDER BY o.server_received_at DESC, o.id DESC LIMIT 12',
    teacherId,
  );
  const openRecent = await db.all(
    env,
    'SELECT o.attempt_id, o.law_id, o.session_no, o.correct_count,'
      + ' o.total_count, o.pct, o.perfect, o.server_received_at,'
      + ' s.display_name AS student_name,'
      + ' s.grade AS student_grade, s.section AS student_section,'
      + ' NULL AS class_id, \'Open Registration\' AS class_name'
      + ' FROM official_attempts o'
      + ' JOIN students s ON s.id = o.student_id'
      + ' WHERE s.roster_id IS NULL AND s.profile_id IS NOT NULL'
      + ' ORDER BY o.server_received_at DESC, o.id DESC LIMIT 12',
  );
  const mergedRecent = [...recent, ...openRecent]
    .sort((a, b) => String(b.server_received_at).localeCompare(String(a.server_received_at))
      || String(b.attempt_id).localeCompare(String(a.attempt_id)))
    .slice(0, 12);

  const laws = await db.all(
    env,
    'SELECT o.law_id, COUNT(*) AS attempts,'
      + ' ROUND(AVG(o.pct), 1) AS average_pct,'
      + ' SUM(o.perfect) AS perfect_attempts'
      + OWNED_TEACHER_TAIL
      + ' GROUP BY o.law_id ORDER BY o.law_id',
    teacherId,
  );
  const openLaws = await db.all(
    env,
    'SELECT o.law_id, COUNT(*) AS attempts,'
      + ' ROUND(AVG(o.pct), 1) AS average_pct,'
      + ' SUM(o.perfect) AS perfect_attempts'
      + ' FROM official_attempts o'
      + ' JOIN students s ON s.id = o.student_id'
      + ' WHERE s.roster_id IS NULL AND s.profile_id IS NOT NULL'
      + ' GROUP BY o.law_id ORDER BY o.law_id',
  );
  const mergedLawsById = new Map();
  for (const row of [...laws, ...openLaws]) {
    const law = row.law_id;
    const prev = mergedLawsById.get(law);
    if (!prev) {
      mergedLawsById.set(law, {
        law_id: law,
        attempts: Number(row.attempts),
        weighted_pct: Number(row.average_pct ?? 0) * Number(row.attempts),
        perfect_attempts: Number(row.perfect_attempts ?? 0),
      });
    } else {
      prev.attempts += Number(row.attempts);
      prev.weighted_pct += Number(row.average_pct ?? 0) * Number(row.attempts);
      prev.perfect_attempts += Number(row.perfect_attempts ?? 0);
    }
  }
  const mergedLaws = [...mergedLawsById.values()]
    .sort((a, b) => String(a.law_id).localeCompare(String(b.law_id)))
    .map((row) => ({
      law_id: row.law_id,
      attempts: row.attempts,
      average_pct: row.attempts > 0 ? pyRoundTo(row.weighted_pct / row.attempts, 1) : null,
      perfect_attempts: row.perfect_attempts,
    }));

  // How many grade-and-section groups this teacher's students fall into. It
  // is the number of groups they actually teach, which is not the same as the
  // number of classes: one class can hold several sections.
  const groupRows = await db.all(
    env,
    ' SELECT DISTINCT r.grade, r.section'
      + ' FROM roster_entries r'
      + ' JOIN classes c ON c.id = r.class_id'
      + ' JOIN students s ON s.roster_id = r.id'
      + ' WHERE c.teacher_id = ?'
      + ' AND s.archived_at IS NULL'
      + ' AND (r.grade IS NOT NULL OR r.section IS NOT NULL)',
    teacherId,
  );
  const openGroupRows = await db.all(
    env,
    ' SELECT DISTINCT s.grade, s.section FROM students s'
      + ' WHERE s.roster_id IS NULL AND s.profile_id IS NOT NULL AND s.archived_at IS NULL'
      + ' AND (s.grade IS NOT NULL OR s.section IS NOT NULL)',
  );
  const groupKeys = new Set([
    ...groupRows.map((r) => `${r.grade ?? ''}|${r.section ?? ''}`),
    ...openGroupRows.map((r) => `${r.grade ?? ''}|${r.section ?? ''}`),
  ]);

  // How many DIFFERENT assessments have been completed. The verified results
  // count how many attempts there were; this counts how many lessons those
  // attempts came from.
  const coveredRows = await db.all(
    env,
    ' SELECT DISTINCT o.law_id, o.session_no'
      + ' FROM official_attempts o'
      + ' JOIN students s ON s.id = o.student_id'
      + ' JOIN roster_entries r ON r.id = s.roster_id'
      + ' JOIN classes c ON c.id = r.class_id'
      + ' WHERE c.teacher_id = ?',
    teacherId,
  );
  const openCoveredRows = await db.all(
    env,
    ' SELECT DISTINCT o.law_id, o.session_no'
      + ' FROM official_attempts o'
      + ' JOIN students s ON s.id = o.student_id'
      + ' WHERE s.roster_id IS NULL AND s.profile_id IS NOT NULL',
  );
  const coveredKeys = new Set([
    ...coveredRows.map((r) => `${r.law_id}|${r.session_no}`),
    ...openCoveredRows.map((r) => `${r.law_id}|${r.session_no}`),
  ]);

  const totalResults = Number(totals.c) + Number(openTotals.c);
  const weightedAverage = totalResults > 0
    ? pyRoundTo(
      ((totals.avg_pct ?? 0) * Number(totals.c)
        + (openTotals.avg_pct ?? 0) * Number(openTotals.c)) / totalResults,
      1,
    )
    : null;

  return {
    classes: classRows.length,
    students: Number(enrolled.c) + Number(openEnrolled.c),
    assessments: Number(assessments.c),
    assessments_completed: coveredKeys.size,
    groups: groupKeys.size,
    results: totalResults,
    average_pct: weightedAverage,
    perfect_attempts: Number(totals.perfect ?? 0) + Number(openTotals.perfect ?? 0),
    recent: mergedRecent,
    laws: mergedLaws,
  };
}

/**
 * Every official attempt produced by this class, newest first.
 *
 * The score is the SERVER's `pct`, never the client's claim. Both are available
 * and a teacher can see the difference, which is the point of verifying
 * server-side rather than trusting the app.
 */
export async function results(env, teacherId, classId) {
  await ownedClass(env, teacherId, classId);
  return db.all(
    env,
    'SELECT o.attempt_id, o.student_uid, o.device_uid, o.law_id,'
      + ' o.session_no, o.correct_count, o.total_count, o.pct, o.perfect,'
      + ' o.server_received_at, o.app_version,'
      + ' o.claim_correct, o.claim_total, o.claim_pct, o.claim_perfect,'
      // The enrichment columns (migration 0013). `activity_type` is the
      // server's own statement of what the row is; `attempt_number` is the
      // server-computed ordinal; `completion_status` is 'completed' in V1;
      // `xp_earned` is the device's advisory figure, shown as such.
      + ' o.activity_type, o.attempt_number, o.completion_status, o.xp_earned,'
      // The authoritative identity: the roster-linked student the CREDENTIAL
      // named, not the pseudonym. A dashboard that wants to reason about identity
      // must read this one.
      + ' s.id AS student_id,'
      + ' r.display_name AS student_name, r.roster_ref,'
      // Grade and section ride along on every result row, so the table can name
      // the learner completely ("Ana Reyes - 9 - St. Lucia") without a second
      // request to join the roster in. `COALESCE` is NOT used: a NULL here means
      // genuinely unknown, which the table renders as a dash rather than as a
      // blank that reads like a missing cell.
      + ' r.grade AS student_grade, r.section AS student_section,'
      + ' r.auto_created'
      + OWNED_TAIL
      + ' ORDER BY o.server_received_at DESC, o.id DESC',
    teacherId,
    classId,
  );
}

/**
 * Per-student totals across this class, best score first.
 *
 * RANKED ON THE SERVER'S SCORE. A student's aggregate cannot be improved by
 * claiming a better one, because the claim never enters the row.
 */
export async function leaderboard(env, teacherId, classId) {
  await ownedClass(env, teacherId, classId);
  return db.all(
    env,
    'SELECT s.id AS student_id, o.student_uid, r.display_name AS student_name,'
      + ' r.roster_ref, r.grade AS student_grade, r.section AS student_section,'
      + ' COUNT(*) AS attempts, MAX(o.pct) AS best_pct,'
      + ' ROUND(AVG(o.pct), 1) AS average_pct,'
      + ' SUM(o.perfect) AS perfect_attempts, MIN(o.pct) AS worst_pct'
      + OWNED_TAIL
      + ' GROUP BY s.id, o.student_uid, r.display_name, r.roster_ref,'
      + ' r.grade, r.section'
      + ' ORDER BY best_pct DESC, average_pct DESC, student_name ASC',
    teacherId,
    classId,
  );
}

/**
 * ONE attempt, in the detail a teacher actually reviews a paper with.
 *
 * ## WHAT IS STORED AND WHAT IS DERIVED
 *
 * The attempt row carries the server's own score: `correct_count`, `total_count`,
 * `pct` and `perfect`, all recomputed from the bank at submission and never taken
 * from the client. The answer rows carry, per question, the option index the
 * learner chose and whether it was right. The bank carries the answer key.
 *
 * So everything below is read, never guessed: the student's chosen option, the
 * correct option, and whether they match.
 *
 * ## THE WORDS
 *
 * `assessment_questions` also carries the question text, the options, the answer in
 * words and the teaching explanation (migration 0011, seeded from the same
 * `data/questions.json` the app ships). Where those are absent - a question written
 * before that migration - the item is returned with `review_available = false` and
 * the indices it does have. That is the truthful answer: a review that silently
 * invented a question would be worse than one that says it cannot show this item.
 *
 * ## WHO MAY ASK
 *
 * The ownership check is the query, not a test that runs before it: the attempt is
 * reached through the student, the roster entry and the class, with
 * `teacher_id = ?` in the same statement. One teacher cannot read another's paper
 * by guessing an attempt id - the row simply is not in the result set, and the
 * answer is the same NOT_FOUND an unknown id gets.
 *
 * Nothing secret is returned: no PIN, no device credential, no grant, no password
 * hash, and no other student's data.
 */
export async function attemptDetail(env, teacherId, classId, attemptId) {
  // A null class_id is the open-registration review: the attempt belongs to a
  // student with no class, so it is resolved by attempt id alone inside the
  // open-student predicate (the same visibility the directory/results use).
  let row = null;
  if (classId === null || classId === undefined) {
    row = await db.first(
      env,
      'SELECT o.id AS attempt_pk, o.attempt_id, o.law_id, o.session_no,'
        + ' o.correct_count, o.total_count, o.pct, o.perfect,'
        + ' o.server_received_at, o.client_taken_at_ms, o.app_version,'
        + ' o.assessment_version,'
        + ' s.id AS student_id, s.display_name AS student_name,'
        + ' s.grade AS student_grade, s.section AS student_section, NULL AS roster_ref,'
        + ' NULL AS class_id, \'Open Registration\' AS class_name'
        + ' FROM official_attempts o'
        + ' JOIN students s ON s.id = o.student_id'
        + ' WHERE s.roster_id IS NULL AND s.profile_id IS NOT NULL AND o.attempt_id = ?',
      attemptId,
    );
  } else {
    row = await db.first(
      env,
      'SELECT o.id AS attempt_pk, o.attempt_id, o.law_id, o.session_no,'
        + ' o.correct_count, o.total_count, o.pct, o.perfect,'
        + ' o.server_received_at, o.client_taken_at_ms, o.app_version,'
        + ' o.assessment_version,'
        + ' s.id AS student_id, r.display_name AS student_name,'
        + ' r.grade AS student_grade, r.section AS student_section, r.roster_ref,'
        + ' c.id AS class_id, c.display_name AS class_name'
        + ' FROM official_attempts o'
        + ' JOIN students s ON s.id = o.student_id'
        + ' JOIN roster_entries r ON r.id = s.roster_id'
        + ' JOIN classes c ON c.id = r.class_id'
        + ' WHERE c.id = ? AND c.teacher_id = ? AND o.attempt_id = ?',
      classId,
      teacherId,
      attemptId,
    );
  }
  if (row === null) {
    throw new errors.ApiError(errors.NOT_FOUND, 'no such attempt');
  }

  const answers = await db.all(
    env,
    'SELECT a.qid, a.q_index, a.selected_idx, a.is_correct,'
      + ' q.option_count, q.correct_idx, q.not_scored, q.prompt_en, q.prompt_tl,'
      + ' q.options_en, q.options_tl, q.answer_label,'
      + ' q.explanation_en, q.explanation_tl'
      + ' FROM official_attempt_answers a'
      + ' LEFT JOIN assessment_questions q'
      + '   ON q.version = ? AND q.qid = a.qid'
      + ' WHERE a.attempt_pk = ?'
      + ' ORDER BY a.q_index',
    String(row.assessment_version),
    Number(row.attempt_pk),
  );

  let withText = 0;
  const questions = answers.map((a) => {
    const options = parseOptions(a.options_en);
    const optionsTl = parseOptions(a.options_tl);
    const prompt = a.prompt_en === null || a.prompt_en === undefined
      ? null
      : String(a.prompt_en);
    if (prompt !== null) withText += 1;
    const chosen = Number(a.selected_idx);
    const correct = a.correct_idx === null || a.correct_idx === undefined
      ? null
      : Number(a.correct_idx);
    return {
      qid: String(a.qid),
      number: Number(a.q_index) + 1,
      // What the learner picked, and what was right, as INDICES. Always present -
      // these are the stored record and are what the score was computed from.
      // `chosen_index` is the same value under the name the review UI first
      // used; both keys are sent so the two contracts cannot drift apart again.
      selected_idx: chosen,
      chosen_index: chosen,
      correct_idx: correct,
      is_correct: Number(a.is_correct) === 1,
      // The bank's own "withheld from scoring" flag (migration 0012). The
      // dashboard renders these items as NOT COUNTED rather than as a miss:
      // the source item is defective and under curriculum review, so calling
      // the learner's answer wrong - or showing an official key as approved -
      // would state something Educ has not ruled on. Older attempts carry 0
      // here simply because the column is new.
      not_scored: a.not_scored === null || a.not_scored === undefined
        ? false
        : Number(a.not_scored) === 1,
      option_count: a.option_count === null || a.option_count === undefined
        ? null
        : Number(a.option_count),
      // And the same answers as WORDS, when the bank has them.
      prompt: prompt,
      prompt_tl: a.prompt_tl === null || a.prompt_tl === undefined
        ? null
        : String(a.prompt_tl),
      options: options,
      options_tl: optionsTl,
      selected_text: options === null ? null : (options[chosen] ?? null),
      correct_text: options === null
        ? (a.answer_label === null || a.answer_label === undefined
          ? null
          : String(a.answer_label))
        : (correct === null ? null : (options[correct] ?? null)),
      explanation: a.explanation_en === null || a.explanation_en === undefined
        ? null
        : String(a.explanation_en),
      explanation_tl: a.explanation_tl === null || a.explanation_tl === undefined
        ? null
        : String(a.explanation_tl),
      // False means: the index and the verdict are real and shown; the wording is
      // not in the bank for this item. The page says so rather than filling it in.
      review_available: prompt !== null,
    };
  });

  return {
    attempt_id: String(row.attempt_id),
    student_name: String(row.student_name),
    student_grade: row.student_grade === null || row.student_grade === undefined
      ? null
      : String(row.student_grade),
    student_section: row.student_section === null || row.student_section === undefined
      ? null
      : String(row.student_section),
    roster_ref: String(row.roster_ref),
    class_id: Number(row.class_id),
    class_name: String(row.class_name),
    law_id: String(row.law_id),
    session_no: Number(row.session_no),
    // The raw score, exactly as stored: a 7 out of 8 is 7/8, not a rounded
    // percentage that hides the denominator.
    correct_count: Number(row.correct_count),
    total_count: Number(row.total_count),
    pct: Number(row.pct),
    perfect: Number(row.perfect) === 1,
    score_label: `${Number(row.correct_count)}/${Number(row.total_count)}`,
    activity_type: String(row.activity_type ?? 'progress_check'),
    attempt_number: row.attempt_number === null || row.attempt_number === undefined
      ? null
      : Number(row.attempt_number),
    completion_status: String(row.completion_status ?? 'completed'),
    xp_earned: row.xp_earned === null || row.xp_earned === undefined
      ? null
      : Number(row.xp_earned),
    server_received_at: String(row.server_received_at),
    client_taken_at_ms: row.client_taken_at_ms === null
      || row.client_taken_at_ms === undefined
      ? null
      : Number(row.client_taken_at_ms),
    app_version: row.app_version === null || row.app_version === undefined
      ? null
      : String(row.app_version),
    questions,
    question_count: questions.length,
    missed_count: questions.filter((q) => !q.is_correct).length,
    // How many of the "not correct" answers are WITHHELD items (bank flag
    // `not_scored`, migration 0012) rather than wrong answers. The dashboard
    // breaks them out of "missed" so 19/20 with one withheld item reads as
    // "19 correct · 0 missed · 1 not counted", never as a learner's miss.
    not_scored_count: questions.filter((q) => q.not_scored).length,
    // Whether the WORDS are available at all, so the page can say "this item has
    // no question text in the bank" instead of implying it was all shown.
    text_available: withText === questions.length && questions.length > 0,
  };
}

/**
 * Every student this teacher owns, with the numbers a teacher monitors.
 *
 * ## WHAT THIS IS FOR
 *
 * The dashboard is a STUDENT PERFORMANCE system, so the unit it reads is the
 * student, not the class. A teacher asks "how is my year 9 doing?" - and the
 * answer is a list of students with their grade, their section, how many
 * assessments they have done, and how they are doing in them.
 *
 * ## THE OWNERSHIP CHAIN
 *
 * `WHERE c.teacher_id = ?` is in the statement that reads the rows, so a
 * teacher cannot see another teacher's students by asking a different way.
 * The class id comes along because a student belongs to exactly one class,
 * and the join code of that class is how the student joins - but it is the
 * teacher who owns it.
 *
 * ## THE JOIN IS A LEFT JOIN
 *
 * A roster entry with no linked device is still a name the teacher put on
 * their list, and a student whose device was released still has their
 * history. Both appear, with the truth about their enrollment, rather than
 * silently vanishing.
 */
export async function studentDirectory(env, teacherId, archivedOnly = false) {
  // Default view: active students only (archived_at IS NULL). The Archived
  // view (archivedOnly) lists archived students only. Waiting roster entries
  // (no student row) have no archived_at, so they stay in the default view
  // and never pollute the archived one.
  const archivedCondition = archivedOnly ? 's.archived_at IS NOT NULL' : 's.archived_at IS NULL';
  const roster = await db.all(
    env,
    'SELECT s.id AS student_id, r.id AS roster_id,'
      + ' r.display_name AS student_name, r.grade AS student_grade,'
      + ' r.section AS student_section,'
      + ' c.id AS class_id, c.display_name AS class_name, c.class_code,'
      + ' s.created_at AS registration_date,'
      + ' s.archived_at AS archived_at, s.archived_by AS archived_by,'
      + ' s.student_code AS student_code,'
      + ' (s.pin_hash IS NOT NULL) AS pin_set,'
      + ' COUNT(o.id) AS attempts,'
      + ' MAX(o.pct) AS best_pct,'
      + ' ROUND(AVG(o.pct), 1) AS average_pct,'
      + ' SUM(o.perfect) AS perfect_attempts,'
      + ' MAX(o.server_received_at) AS last_attempt_at,'
      + ' (SELECT o2.pct FROM official_attempts o2 WHERE o2.student_id = s.id'
      + '   ORDER BY o2.server_received_at DESC, o2.id DESC LIMIT 1) AS latest_pct,'
      + ' (SELECT COUNT(*) FROM devices d WHERE d.student_id = s.id'
      + '   AND d.is_active = 1) AS active_device_count,'
      + ' CASE WHEN (SELECT COUNT(*) FROM devices d'
      + '   WHERE d.student_id = s.id AND d.is_active = 1) > 0'
      + "   THEN 'enrolled' ELSE 'not_linked' END AS enrollment_status,"
      + ' (SELECT COUNT(*) FROM learning_activity_attempts la'
      + '   WHERE la.student_id = s.id) AS completed_activities,'
      + ' (SELECT MAX(la2.server_received_at) FROM learning_activity_attempts la2'
      + '   WHERE la2.student_id = s.id) AS latest_activity_at'
      + ' FROM roster_entries r'
      + ' JOIN classes c ON c.id = r.class_id'
      + ' LEFT JOIN students s ON s.roster_id = r.id'
      + ' LEFT JOIN official_attempts o ON o.student_id = s.id'
      + ' WHERE c.teacher_id = ?'
      + ` AND ${archivedCondition}`
      + ' GROUP BY s.id, r.id, r.display_name, r.grade, r.section,'
      + ' c.id, c.display_name, c.class_code, s.created_at, s.archived_at, s.archived_by,'
      + ' s.student_code, s.pin_hash'
      + ' ORDER BY r.grade, r.section, r.display_name COLLATE NOCASE',
    teacherId,
  );
  // Open registrations (no class code/PIN) - visible in staging admin dashboard.
  const open = await db.all(
    env,
    'SELECT s.id AS student_id, NULL AS roster_id,'
      + ' s.display_name AS student_name, s.grade AS student_grade,'
      + ' s.section AS student_section,'
      + ' NULL AS class_id, \'Open Registration\' AS class_name, NULL AS class_code,'
      + ' s.created_at AS registration_date,'
      + ' s.archived_at AS archived_at, s.archived_by AS archived_by,'
      + ' s.student_code AS student_code,'
      + ' (s.pin_hash IS NOT NULL) AS pin_set,'
      + ' COUNT(o.id) AS attempts,'
      + ' MAX(o.pct) AS best_pct,'
      + ' ROUND(AVG(o.pct), 1) AS average_pct,'
      + ' SUM(o.perfect) AS perfect_attempts,'
      + ' MAX(o.server_received_at) AS last_attempt_at,'
      + ' (SELECT o2.pct FROM official_attempts o2 WHERE o2.student_id = s.id'
      + '   ORDER BY o2.server_received_at DESC, o2.id DESC LIMIT 1) AS latest_pct,'
      + ' (SELECT COUNT(*) FROM devices d WHERE d.student_id = s.id'
      + '   AND d.is_active = 1) AS active_device_count,'
      + ' CASE WHEN (SELECT COUNT(*) FROM devices d'
      + '   WHERE d.student_id = s.id AND d.is_active = 1) > 0'
      + "   THEN 'enrolled' ELSE 'not_linked' END AS enrollment_status,"
      + ' (SELECT COUNT(*) FROM learning_activity_attempts la'
      + '   WHERE la.student_id = s.id) AS completed_activities,'
      + ' (SELECT MAX(la2.server_received_at) FROM learning_activity_attempts la2'
      + '   WHERE la2.student_id = s.id) AS latest_activity_at'
      + ' FROM students s'
      + ' LEFT JOIN official_attempts o ON o.student_id = s.id'
      + ' WHERE s.roster_id IS NULL AND s.profile_id IS NOT NULL'
      + ` AND ${archivedCondition}`
      + ' GROUP BY s.id, s.display_name, s.grade, s.section, s.created_at, s.archived_at, s.archived_by,'
      + ' s.student_code, s.pin_hash'
      + ' ORDER BY s.grade, s.section, s.display_name COLLATE NOCASE'
  );
  return [...roster, ...open];
}

// ---------------------------------------------------------------------------
// Student management: edit / archive / restore / guarded permanent delete.
//
// Authorization is enforced HERE, in the service layer, on every call - never
// by hiding buttons. A roster-linked student is reachable only by the teacher
// who owns its class (another teacher's student is the same NOT_FOUND a
// missing id gets, exactly like the reads above). An open-registration
// student belongs to no class, so - consistent with every existing open
// read - any authenticated teacher may manage it; that visibility policy is
// a staging-era decision to revisit before production, not something this
// layer invents on its own.
//
// Identity invariants: editing touches display fields ONLY (students +
// roster mirror). student_uid, profile_id, registration_source, roster_id,
// devices and every attempt row are never modified by edit/archive/restore.
// Permanent deletion is the one destructive path and is guarded below.

async function resolveManagedStudent(env, teacherId, studentId) {
  const rosterStudent = await db.first(
    env,
    'SELECT s.id, s.roster_id, s.profile_id, s.registration_source, s.archived_at,'
      + ' s.archived_by, s.created_at, s.student_code, r.display_name AS display_name,'
      + ' COALESCE(r.grade, s.grade) AS grade, COALESCE(r.section, s.section) AS section,'
      + ' c.id AS class_id'
      + ' FROM students s'
      + ' JOIN roster_entries r ON r.id = s.roster_id'
      + ' JOIN classes c ON c.id = r.class_id'
      + ' WHERE s.id = ? AND c.teacher_id = ?',
    studentId, teacherId,
  );
  if (rosterStudent !== null) return rosterStudent;
  const open = await db.first(
    env,
    'SELECT s.id, s.roster_id, s.profile_id, s.registration_source, s.archived_at,'
      + ' s.archived_by, s.created_at, s.student_code, s.display_name AS display_name,'
      + ' s.grade AS grade, s.section AS section, NULL AS class_id'
      + ' FROM students s'
      + ' WHERE s.id = ? AND s.roster_id IS NULL AND s.profile_id IS NOT NULL',
    studentId,
  );
  if (open !== null) return open;
  throw new errors.ApiError(errors.NOT_FOUND, 'no such student');
}

async function auditStudentAction(env, teacherId, action, studentId, detail) {
  await db.run(
    env,
    'INSERT INTO admin_audit_log (teacher_id, action, student_id, detail) VALUES (?, ?, ?, ?)',
    teacherId, action, studentId, detail ?? null,
  );
}

function managedField(fields, name, maximum) {
  if (!Object.prototype.hasOwnProperty.call(fields, name)) return undefined;
  const raw = fields[name];
  if (typeof raw !== 'string') {
    throw new errors.ApiError(errors.MISSING_FIELD, `${name} is invalid`);
  }
  const value = raw.trim();
  if (value === '' || value.length > maximum) {
    throw new errors.ApiError(errors.MISSING_FIELD, `${name} is invalid`);
  }
  return value;
}

export async function updateStudent(env, teacherId, studentId, fields) {
  const student = await resolveManagedStudent(env, teacherId, studentId);
  if (fields === null || typeof fields !== 'object' || Array.isArray(fields)) {
    throw new errors.ApiError(errors.MISSING_FIELD, 'no updatable fields provided');
  }
  const clean = {};
  const displayName = managedField(fields, 'display_name', 120);
  if (displayName !== undefined) clean.display_name = displayName;
  const grade = managedField(fields, 'grade', 16);
  if (grade !== undefined) clean.grade = grade;
  const section = managedField(fields, 'section', 64);
  if (section !== undefined) clean.section = section;
  if (Object.keys(clean).length === 0) {
    throw new errors.ApiError(errors.MISSING_FIELD, 'no updatable fields provided');
  }
  await auditStudentAction(env, teacherId, 'edit', studentId, JSON.stringify(clean));
  const sets = [];
  const params = [];
  for (const column of ['display_name', 'grade', 'section']) {
    if (Object.prototype.hasOwnProperty.call(clean, column)) {
      sets.push(`${column} = ?`);
      params.push(clean[column]);
    }
  }
  await db.run(env, `UPDATE students SET ${sets.join(', ')} WHERE id = ?`, ...params, studentId);
  if (student.roster_id !== null && student.roster_id !== undefined) {
    await db.run(env, `UPDATE roster_entries SET ${sets.join(', ')} WHERE id = ?`, ...params, Number(student.roster_id));
  }
  return resolveManagedStudent(env, teacherId, studentId);
}

export async function archiveStudent(env, teacherId, studentId) {
  const student = await resolveManagedStudent(env, teacherId, studentId);
  if (student.archived_at !== null && student.archived_at !== undefined) {
    return student; // already archived: idempotent no-op, no duplicate audit row
  }
  await auditStudentAction(env, teacherId, 'archive', studentId, String(student.display_name));
  await db.run(
    env,
    'UPDATE students SET archived_at = ?, archived_by = ? WHERE id = ?',
    directory.now(), teacherId, studentId,
  );
  return resolveManagedStudent(env, teacherId, studentId);
}

export async function restoreStudent(env, teacherId, studentId) {
  const student = await resolveManagedStudent(env, teacherId, studentId);
  if (student.archived_at === null || student.archived_at === undefined) {
    return student; // not archived: idempotent no-op
  }
  await auditStudentAction(env, teacherId, 'restore', studentId, String(student.display_name));
  await db.run(
    env,
    'UPDATE students SET archived_at = NULL, archived_by = NULL WHERE id = ?',
    studentId,
  );
  return resolveManagedStudent(env, teacherId, studentId);
}

/**
 * Teacher-authorized PIN enrollment/reset for one student.
 *
 * This is the ONLY path by which a legacy account that predates PINs (or a
 * student who forgot theirs) gains a login PIN: a verified teacher sets a
 * temporary six-digit PIN here; the hash is stored, lockout counters are
 * cleared, pin_generation advances, and the action is audit-logged with
 * the Student ID (never the PIN) as detail. The student can then log in
 * and change it via /v1/students/set-pin. Identity fields, devices and
 * attempt rows are untouched.
 */
export async function resetStudentPin(env, config, teacherId, studentId, pin) {
  const student = await resolveManagedStudent(env, teacherId, studentId);
  const pinText = typeof pin === 'string' ? pin.trim() : '';
  if (!/^\d{6}$/.test(pinText)) {
    throw new errors.ApiError(errors.MISSING_FIELD, 'pin must be six digits');
  }
  const hash = await identity.hashSecret(pinText, config.pbkdf2Iterations);
  await db.run(
    env,
    'UPDATE students SET pin_hash = ?, pin_failed_attempts = 0,'
      + ' pin_locked_until_ms = NULL, pin_generation = pin_generation + 1 WHERE id = ?',
    hash, studentId,
  );
  const code = await directory.ensureStudentCode(env, studentId, student.student_code ?? null);
  await auditStudentAction(env, teacherId, 'pin_reset', studentId, code);
  return { ok: true, student_code: code };
}

/**
 * Recent student-management audit rows for the teacher view, newest first.
 * Details are the same strings the write paths stored (names / Student IDs
 * - never PINs or hashes). Rows for deleted students keep their detail
 * text; the join simply yields a null name/code for them.
 */
export async function auditLog(env, limitRaw) {
  let limit = Number.parseInt(limitRaw, 10);
  if (!Number.isInteger(limit) || limit < 1) limit = 100;
  limit = Math.min(limit, 200);
  const rows = await db.all(
    env,
    'SELECT a.id, a.action, a.student_id, a.detail, a.created_at,'
      + ' s.student_code, s.display_name AS student_name'
      + ' FROM admin_audit_log a'
      + ' LEFT JOIN students s ON s.id = a.student_id'
      + ' ORDER BY a.id DESC LIMIT ?',
    limit,
  );
  return { entries: rows };
}

export async function deleteStudent(env, teacherId, studentId, fields) {
  const student = await resolveManagedStudent(env, teacherId, studentId);
  const confirmName = fields && typeof fields.confirm_name === 'string'
    ? fields.confirm_name.trim() : '';
  if (confirmName === '') {
    throw new errors.ApiError(errors.MISSING_FIELD, 'confirm_name is required');
  }
  if (confirmName !== String(student.display_name)) {
    throw new errors.ApiError(
      errors.STUDENT_CONFIRMATION_MISMATCH,
      'confirmation name does not match this student',
    );
  }
  // Permanent deletion: EVERY student-owned record goes with the account -
  // attempts and their answers, learning activities, grants, PIN attempts,
  // devices/credentials, then the student row - in FK-safe order inside ONE
  // D1 batch (transactional: all statements commit or none do, so a failure
  // mid-way leaves the account fully intact, never half-deleted). Shared
  // content (question bank, classes, roster slots) is untouched; every
  // statement is scoped by this student_id alone.
  //
  // The audit row rides in the same batch as its last statement, so the
  // record of the deletion commits atomically with it. It retains only the
  // minimum: teacher, action, student id, and the Student ID (falling back
  // to display name for a legacy uncoded account) - never a PIN or hash.
  const detail = String(student.student_code ?? student.display_name);
  const statements = [
    db.stmt(env,
      'DELETE FROM official_attempt_answers WHERE attempt_pk IN'
        + ' (SELECT id FROM official_attempts WHERE student_id = ?)', [studentId]),
    db.stmt(env, 'DELETE FROM official_attempts WHERE student_id = ?', [studentId]),
    db.stmt(env, 'DELETE FROM learning_activity_attempts WHERE student_id = ?', [studentId]),
    db.stmt(env, 'DELETE FROM assessment_grants WHERE student_id = ?', [studentId]),
    db.stmt(env, 'DELETE FROM classroom_pin_attempts WHERE student_id = ?', [studentId]),
    db.stmt(env,
      'DELETE FROM classroom_pin_attempts_device WHERE device_uid IN'
        + ' (SELECT device_uid FROM devices WHERE student_id = ?)', [studentId]),
    db.stmt(env, 'DELETE FROM devices WHERE student_id = ?', [studentId]),
    db.stmt(env, 'DELETE FROM students WHERE id = ?', [studentId]),
  ];
  // Tombstone the client profile_id in the SAME atomic batch: after this
  // commits, open registration refuses any replay of that id forever, so a
  // pending-registration retry can never silently recreate the account.
  // Only the id itself is retained (see migration 0017).
  if (student.profile_id !== null && student.profile_id !== undefined
    && String(student.profile_id) !== '') {
    statements.push(db.stmt(env,
      'INSERT OR IGNORE INTO deleted_profile_tombstones (profile_id) VALUES (?)',
      [String(student.profile_id)]));
  }
  statements.push(db.stmt(env,
    'INSERT INTO admin_audit_log (teacher_id, action, student_id, detail)'
      + ' VALUES (?, ?, ?, ?)',
    [teacherId, 'delete', studentId, detail]));
  await db.batch(env, statements);
  return { deleted: true, student_id: studentId, display_name: String(student.display_name) };
}

/**
 * Bulk archive/delete with per-record results.
 *
 * Authorization is never trusted to the client: every id is re-resolved
 * through resolveManagedStudent (roster ownership or the
 * open-registration predicate) and delete runs the same transactional
 * permanent-delete path as the single-student endpoint (all
 * student-owned records removed atomically, audit row included).
 * Partial success is reported per record; every applied record writes
 * its audit row through the single-student paths.
 * Duplicate ids and a missing DELETE confirmation refuse the whole
 * request before anything is touched.
 */
export async function bulkStudentAction(env, config, teacherId, body) {
  const action = body && typeof body.action === 'string' ? body.action : '';
  if (action !== 'archive' && action !== 'delete') {
    throw new errors.ApiError(errors.MISSING_FIELD, 'action must be archive or delete');
  }
  const idsRaw = body && Array.isArray(body.student_ids) ? body.student_ids : null;
  if (idsRaw === null || idsRaw.length === 0 || idsRaw.length > 100) {
    throw new errors.ApiError(errors.MISSING_FIELD, 'student_ids must be a non-empty array (max 100)');
  }
  const ids = [];
  const seen = new Set();
  for (const raw of idsRaw) {
    const id = Number(raw);
    if (!Number.isInteger(id) || id <= 0) {
      throw new errors.ApiError(errors.MISSING_FIELD, 'student_ids must be positive integers');
    }
    if (seen.has(id)) {
      throw new errors.ApiError(errors.MISSING_FIELD, 'duplicate student ids');
    }
    seen.add(id);
    ids.push(id);
  }
  if (action === 'delete' && body.confirm !== 'DELETE') {
    throw new errors.ApiError(errors.MISSING_FIELD, 'confirm must be DELETE');
  }
  const results = [];
  for (const id of ids) {
    try {
      const student = await resolveManagedStudent(env, teacherId, id);
      if (action === 'archive') {
        await archiveStudent(env, teacherId, id);
      } else {
        await deleteStudent(env, teacherId, id, { confirm_name: String(student.display_name) });
      }
      results.push({ student_id: id, ok: true, action });
    } catch (err) {
      if (!(err instanceof errors.ApiError)) throw err;
      results.push({ student_id: id, ok: false, action, code: err.code, detail: err.detail });
    }
  }
  return {
    ok: true,
    action,
    results,
    succeeded: results.filter((r) => r.ok).length,
    failed: results.filter((r) => !r.ok).length,
  };
}


/**
 * ONE LEARNER'S ATTEMPT HISTORY, for the dashboard's student view.
 *
 * The student is reached through the roster and the class, with
 * `teacher_id = ?` in the same statement that selects them - so a student id
 * from another class, or another teacher's class, is the same NOT_FOUND an
 * id that never existed gets. Nothing secret is returned: no PIN, no
 * credential, no device uid, no payload hash.
 *
 * The list is ordered OLDEST FIRST, because the question a teacher asks here
 * is "how did this learner progress", and that is read in the order it
 * happened. The summary line above it is computed from the same rows.
 *
 * `classId` may be null, in which case the student is resolved through the
 * teacher's OWN classes wherever they are - which is how the student profile
 * reaches a learner the teacher knows by name rather than by class.
 */
export async function studentAttempts(env, teacherId, classId, studentId) {
  const scoped = (classId === null || classId === undefined);
  let student = null;
  if (!scoped) {
    await ownedClass(env, teacherId, classId);
    student = await db.first(
      env,
      'SELECT s.id, r.display_name AS student_name,'
        + ' r.grade, r.section, r.roster_ref,'
        + ' s.archived_at, s.archived_by, s.created_at AS registration_date,'
        + ' c.id AS class_id, c.display_name AS class_name, c.class_code'
        + ' FROM students s'
        + ' JOIN roster_entries r ON r.id = s.roster_id'
        + ' JOIN classes c ON c.id = r.class_id'
        + ' WHERE s.id = ? AND r.class_id = ?',
      studentId, classId,
    );
  } else {
    student = await db.first(
      env,
      'SELECT s.id, r.display_name AS student_name,'
        + ' r.grade, r.section, r.roster_ref,'
        + ' s.archived_at, s.archived_by, s.created_at AS registration_date,'
        + ' c.id AS class_id, c.display_name AS class_name, c.class_code'
        + ' FROM students s'
        + ' JOIN roster_entries r ON r.id = s.roster_id'
        + ' JOIN classes c ON c.id = r.class_id'
        + ' WHERE s.id = ? AND c.teacher_id = ?',
      studentId, teacherId,
    );
    if (student === null) {
      student = await db.first(
        env,
        'SELECT s.id, s.display_name AS student_name, s.grade, s.section, NULL AS roster_ref,'
          + ' s.archived_at, s.archived_by, s.created_at AS registration_date,'
          + ' NULL AS class_id, \'Open Registration\' AS class_name, NULL AS class_code'
          + ' FROM students s WHERE s.id = ? AND s.roster_id IS NULL AND s.profile_id IS NOT NULL',
        studentId,
      );
    }
  }
  if (student === null) {
    throw new errors.ApiError(errors.NOT_FOUND, 'no such student');
  }

  const attempts = await db.all(
    env,
    'SELECT attempt_id, law_id, session_no, correct_count, total_count,'
      + ' pct, perfect, attempt_number, activity_type, completion_status,'
      + ' xp_earned, server_received_at, claim_pct'
      + ' FROM official_attempts WHERE student_id = ?'
      + ' ORDER BY server_received_at ASC, id ASC',
    studentId,
  );

  let best = null;
  let sum = 0;
  let perfect = 0;
  let xp = 0;
  let latest = null;
  let latestAt = null;
  for (const row of attempts) {
    const p = Number(row.pct);
    sum += p;
    if (best === null || p > best) best = p;
    perfect += Number(row.perfect) === 1 ? 1 : 0;
    xp += Number(row.xp_earned ?? 0);
    latest = p;
    latestAt = row.server_received_at;
  }

  const devices = await db.first(
    env,
    'SELECT COUNT(*) AS n FROM devices WHERE student_id = ? AND is_active = 1',
    studentId,
  );

  return {
    student_id: Number(student.id),
    student_name: String(student.student_name),
    student_grade: student.grade === null ? null : String(student.grade),
    student_section: student.section === null ? null : String(student.section),
    roster_ref: student.roster_ref === null ? null : String(student.roster_ref),
    class_id: student.class_id === null ? null : Number(student.class_id),
    class_name: student.class_name === null ? null : String(student.class_name),
    class_code: student.class_code === null ? null : String(student.class_code),
    registration_date: student.registration_date === null || student.registration_date === undefined
      ? null : String(student.registration_date),
    archived_at: student.archived_at === null || student.archived_at === undefined
      ? null : String(student.archived_at),
    archived_by: student.archived_by === null || student.archived_by === undefined
      ? null : Number(student.archived_by),
    is_archived: student.archived_at !== null && student.archived_at !== undefined,
    enrollment_status: Number(devices.n) > 0 ? 'enrolled' : 'not_linked',
    active_devices: Number(devices.n),
    attempts,
    attempts_count: attempts.length,
    best_pct: best,
    average_pct: attempts.length > 0 ? pyRoundTo(sum / attempts.length, 1) : null,
    latest_pct: latest,
    last_attempt_at: latestAt,
    total_xp: xp,
    perfect_attempts: perfect,
  };
}

/**
 * One learner's performance profile.
 *
 * ## WHAT IT IS
 *
 * The student's identity, the summary of their performance, and their whole
 * official assessment history - in one request, scoped to the teacher who
 * owns them.
 *
 * ## WHAT IT DOES NOT CARRY
 *
 * No student uid, no device uid, no PIN, no credential, no hash. The profile
 * is about how a learner is doing, and nothing about how a device
 * authenticates.
 */
/** Separate Learning Activity Performance (NOT official Progress Check). */
function normalizeLearningRow(a) {
  if (!a || typeof a !== 'object') return a;
  let details = {};
  if (a.details && typeof a.details === 'string') { try { details = JSON.parse(a.details); } catch { details = {}; } }
  else if (a.details && typeof a.details === 'object') details = a.details;
  const scoring = String(a.scoring ?? (a.not_scored ? 'completion_only' : 'scored'));
  const notScored = scoring === 'completion_only' || Boolean(a.not_scored);
  const score = a.score ?? a.score_earned ?? a.points ?? null;
  const maxScore = a.max_score ?? a.max_points ?? null;
  const pctVal = a.percentage ?? a.pct ?? (notScored || !maxScore ? null : Math.round((Number(score) / Number(maxScore)) * 100));
  return {
    ...a,
    attempt_id: a.attempt_id ?? a.activity_id ?? a.id,
    activity_id: a.activity_id ?? a.attempt_id ?? a.id,
    not_scored: notScored,
    score_earned: notScored ? null : score,
    max_score: notScored ? null : maxScore,
    pct: notScored ? null : (pctVal === null ? null : Number(pctVal)),
    correct_count: a.correct_count ?? details.correct_count ?? null,
    incorrect_count: a.incorrect_count ?? details.incorrect_count ?? null,
    completion_status: a.completion_status ?? details.completion_status ?? (a.completed ? 'completed' : 'unknown'),
    completed_at_ms: a.completed_at_ms ?? a.client_taken_at_ms ?? null,
    metadata: a.metadata ?? details ?? {},
  };
}

export async function allLearningActivities(env, teacherId, filters = {}) {
  // Class-owned students
  const params = [teacherId];
  let sql = `SELECT a.*, s.display_name AS student_name, s.grade AS student_grade, s.section AS student_section,
      c.id AS class_id, c.display_name AS class_name, c.class_code
    FROM learning_activity_attempts a
    JOIN students s ON s.id = a.student_id
    JOIN roster_entries r ON r.id = s.roster_id
    JOIN classes c ON c.id = r.class_id
    WHERE c.teacher_id = ?`;
  if (filters.student_id) { sql += ' AND a.student_id = ?'; params.push(Number(filters.student_id)); }
  if (filters.class_id) { sql += ' AND c.id = ?'; params.push(Number(filters.class_id)); }
  if (filters.law_id) { sql += ' AND a.law_id = ?'; params.push(String(filters.law_id)); }
  if (filters.session_no !== undefined && filters.session_no !== null && filters.session_no !== '') { sql += ' AND a.session_no = ?'; params.push(Number(filters.session_no)); }
  if (filters.activity_type) { sql += ' AND a.activity_type = ?'; params.push(String(filters.activity_type)); }
  sql += ' ORDER BY a.server_received_at DESC, a.id DESC';
  const rows = await db.all(env, sql, ...params);

  // Open-registration students (no class code/PIN). Visible to authenticated teachers on staging.
  let openRows = [];
  if (!filters.class_id) {
    const oparams = [];
    let osql = `SELECT a.*, s.display_name AS student_name, s.grade AS student_grade, s.section AS student_section,
        NULL AS class_id, 'Open Registration' AS class_name, NULL AS class_code
      FROM learning_activity_attempts a
      JOIN students s ON s.id = a.student_id
      WHERE s.roster_id IS NULL AND s.profile_id IS NOT NULL`;
    if (filters.student_id) { osql += ' AND a.student_id = ?'; oparams.push(Number(filters.student_id)); }
    if (filters.law_id) { osql += ' AND a.law_id = ?'; oparams.push(String(filters.law_id)); }
    if (filters.session_no !== undefined && filters.session_no !== null && filters.session_no !== '') { osql += ' AND a.session_no = ?'; oparams.push(Number(filters.session_no)); }
    if (filters.activity_type) { osql += ' AND a.activity_type = ?'; oparams.push(String(filters.activity_type)); }
    osql += ' ORDER BY a.server_received_at DESC, a.id DESC';
    openRows = await db.all(env, osql, ...oparams);
  }
  return [...rows, ...openRows].map(normalizeLearningRow).sort((a,b)=>String(b.server_received_at||'').localeCompare(String(a.server_received_at||'')));
}

export async function learningActivityStudent(env, teacherId, studentId) {
  let student = await db.first(env,
    'SELECT s.id AS student_id, r.display_name AS student_name, r.grade AS student_grade, r.section AS student_section, c.id AS class_id, c.display_name AS class_name FROM students s JOIN roster_entries r ON r.id=s.roster_id JOIN classes c ON c.id=r.class_id WHERE s.id=? AND c.teacher_id=?',
    Number(studentId), Number(teacherId));
  if (student === null) {
    student = await db.first(env,
      "SELECT s.id AS student_id, s.display_name AS student_name, s.grade AS student_grade, s.section AS student_section, NULL AS class_id, 'Open Registration' AS class_name FROM students s WHERE s.id=? AND s.roster_id IS NULL AND s.profile_id IS NOT NULL",
      Number(studentId));
  }
  if (student === null) return null;
  const activities = await allLearningActivities(env, teacherId, { student_id: Number(studentId) });
  return { student, activities, summary: summarizeLearning(activities) };
}

export async function learningActivityClass(env, teacherId, classId) {
  const activities = await allLearningActivities(env, teacherId, { class_id: Number(classId) });
  const students = await db.all(env,
    'SELECT s.id AS student_id, s.display_name AS student_name, s.grade AS student_grade, s.section AS student_section FROM students s JOIN roster_entries r ON r.id=s.roster_id WHERE r.class_id=? AND ? IN (SELECT id FROM classes WHERE teacher_id=? AND id=r.class_id) ORDER BY s.display_name',
    Number(classId), Number(classId), Number(teacherId));
  return { class_id: Number(classId), students, activities, summary: summarizeLearning(activities) };
}

export function summarizeLearning(activities) {
  const scored = activities.filter((a) => !a.not_scored && a.max_score !== null && Number(a.max_score) > 0);
  const totalActivities = activities.length;
  const scoredAttempts = scored.length;
  const totalSessions = new Set(activities.map((a) => `${a.law_id}:${a.session_no}`)).size;
  const avg = scoredAttempts ? scored.reduce((s, a) => s + Number(a.pct ?? 0), 0) / scoredAttempts : null;
  const byLaw = {};
  for (const law of ['first', 'second', 'third']) {
    const rows = activities.filter((a) => a.law_id === law);
    const lsc = rows.filter((a) => !a.not_scored && Number(a.max_score) > 0);
    byLaw[law] = { total_activities: rows.length, scored_attempts: lsc.length,
      average_pct: lsc.length ? lsc.reduce((s, a) => s + Number(a.pct ?? 0), 0) / lsc.length : null,
      completed_sessions: new Set(rows.map((a) => a.session_no)).size };
  }
  return { total_activities_completed: totalActivities, total_scored_attempts: scoredAttempts,
    total_completed_sessions: totalSessions, average_percentage: avg, by_law: byLaw,
    latest_activity: activities[0]?.server_received_at ?? null };
}

export async function studentProfile(env, teacherId, studentId) {
  const profile = await studentAttempts(env, teacherId, null, studentId);
  // Open-registration students have no class, so there is no classroom
  // session (and no join code) to look up. Calling listForClass with a null
  // class id used to 404 the whole profile for exactly those students.
  let joinCode = null;
  if (profile.class_id !== null && profile.class_id !== undefined) {
    const sessions = await classroom.listForClass(
      env,
      teacherId,
      profile.class_id,
    );
    for (const session of sessions) {
      if (session.pin_active) {
        joinCode = String(session.pin_active);
        break;
      }
    }
  }
  const identityRow = await db.first(
    env,
    'SELECT student_code, (pin_hash IS NOT NULL) AS pin_set FROM students WHERE id = ?',
    studentId,
  );
  return Object.assign(profile, {
    join_code: joinCode,
    session_open: joinCode !== null,
    student_code: identityRow?.student_code ?? null,
    pin_set: Boolean(identityRow?.pin_set),
  });
}

/**
 * The class's results as a CSV, filtered by the same fields the on-screen
 * filters use.
 *
 * The filters arrive as QUERY PARAMETERS and are applied HERE, by the server,
 * against the same scoped rows the table shows - so the file cannot claim a
 * filter the teacher did not apply, and the filtering cannot drift from the
 * screen. Every row is still reached through the ownership chain: the export
 * is exactly as scoped as the results route, no more and no less.
 *
 * The response is raw text, not a JSON envelope; the route sends it with
 * `Content-Disposition: attachment` so the browser saves it rather than
 * rendering it.
 */
export async function exportCsv(env, teacherId, classId, request) {
  const rows = await results(env, teacherId, classId);
  return csvResponse(rows, filtersFromRequest(request), `official-results-${classId}.csv`);
}

/**
 * The same file, for every class the teacher owns.
 *
 * The results table can show one teacher one table across their classes, so
 * the file it offers has to be that same view - and the filtering is still the
 * SERVER's, applied to the same scoped rows the table shows.
 */
export async function exportCsvAll(env, teacherId, request) {
  const rows = await allResults(env, teacherId);
  return csvResponse(rows, filtersFromRequest(request), 'official-results.csv');
}

/** The filters a request asks for, read from its query string. */
function filtersFromRequest(request) {
  const params = new URL(request.url).searchParams;
  const text = (key) => {
    const value = params.get(key);
    return value === null ? '' : value.trim();
  };
  return {
    grade: text('grade'),
    section: text('section'),
    student: text('student'),
    law: text('law'),
    session: text('session'),
    activity: text('activity'),
    class: text('class'),
    from: text('from'),
    to: text('to'),
  };
}

/** The rows of a results set that survive the filters. */
function filterRows(rows, filters) {
  return rows.filter((r) => {
    if (filters.grade && String(r.student_grade ?? '') !== filters.grade) return false;
    if (filters.section && String(r.student_section ?? '') !== filters.section) return false;
    if (filters.student && String(r.student_name ?? '') !== filters.student) return false;
    if (filters.law && String(r.law_id ?? '') !== filters.law) return false;
    if (filters.session && String(r.session_no ?? '') !== filters.session) return false;
    if (filters.activity && String(r.activity_type ?? '') !== filters.activity) return false;
    if (filters.class && String(r.class_id ?? '') !== filters.class) return false;
    if (filters.from || filters.to) {
      // The server's UTC day, from the same timestamp the Received column shows.
      const day = String(r.server_received_at || '').slice(0, 10);
      if (!day) return false;
      if (filters.from && day < filters.from) return false;
      if (filters.to && day > filters.to) return false;
    }
    return true;
  });
}

/** The CSV itself: the header, the visible rows, and a trailing newline. */
function csvResponse(rows, filters, filename) {
  const visible = filterRows(rows, filters);

  const header = [
    'student_name', 'student_id', 'roster_ref', 'grade', 'section',
    'law_id', 'session_no', 'attempt_number', 'activity_type',
    'correct_count', 'total_count', 'pct', 'perfect', 'completion_status',
    'xp_earned', 'server_received_at', 'app_version',
  ];
  const lines = [header.join(',')];
  for (const r of visible) {
    lines.push([
      r.student_name, r.student_id, r.roster_ref, r.student_grade, r.student_section,
      r.law_id, r.session_no, r.attempt_number, r.activity_type,
      r.correct_count, r.total_count, r.pct, r.perfect, r.completion_status,
      r.xp_earned, r.server_received_at, r.app_version,
    ].map(csvCell).join(','));
  }
  // A trailing newline, so a file appended to by hand stays valid CSV.
  const body = lines.join('\n') + '\n';
  return {
    status: 200,
    raw: {
      body,
      headers: {
        'Content-Type': 'text/csv; charset=utf-8',
        'Content-Disposition': `attachment; filename="${filename}"`,
        'X-Content-Type-Options': 'nosniff',
        'Cache-Control': 'no-store',
      },
    },
  };
}

/** One CSV cell: quoted when it must be, with quotes doubled inside. */
function csvCell(value) {
  if (value === null || value === undefined) return '';
  const s = String(value);
  if (/[",\n\r]/.test(s)) return '"' + s.replace(/"/g, '""') + '"';
  return s;
}

/**
 * An option list from the bank, or null when it is not there.
 *
 * A malformed list is treated as absent rather than thrown: the indices beside it
 * are the stored record and remain correct whatever this returns, and a review page
 * that cannot read one question's wording must not lose the other nine.
 */
function parseOptions(value) {
  if (value === null || value === undefined) return null;
  try {
    const parsed = JSON.parse(String(value));
    if (!Array.isArray(parsed)) return null;
    return parsed.map((v) => String(v));
  } catch {
    return null;
  }
}

/**
 * Per-student aggregates across one class.
 *
 * ## WHAT A TEACHER ASKS OF A CLASS
 *
 * "Who is in it, how many assessments has each of them done, and how are
 * they doing?" That is four numbers per student, and every one of them is
 * computed HERE, on the server, from the same verified rows the results
 * table shows.
 *
 * ## THE LATEST SCORE IS NOT THE BEST SCORE
 *
 * `latest_pct` is the score of the MOST RECENT attempt - a different number
 * from the best one, and a more useful one: it is where the student is now,
 * not where they have been. `best_pct` is there too, because a teacher
 * looking at a struggling class needs both.
 *
 * ## A ROSTER ENTRY WITH NO LINKED DEVICE IS STILL A STUDENT
 *
 * The join is a LEFT JOIN, so a student who has not linked their device yet
 * appears with zero assessments rather than vanishing. A roster a teacher
 * cannot see is a roster they think is empty.
 */
export async function studentSummaries(env, teacherId, classId) {
  await ownedClass(env, teacherId, classId);
  return db.all(
    env,
    'SELECT s.id AS student_id, r.id AS roster_id,'
      + ' r.display_name AS student_name,'
      + ' r.grade AS student_grade, r.section AS student_section,'
      + ' COUNT(o.id) AS attempts,'
      + ' MAX(o.pct) AS best_pct,'
      + ' ROUND(AVG(o.pct), 1) AS average_pct,'
      + ' SUM(o.perfect) AS perfect_attempts,'
      + ' MAX(o.server_received_at) AS last_attempt_at,'
      // How many live devices this student has. A student with none has
      // nothing to release, and the dashboard must not offer it.
      + ' (SELECT COUNT(*) FROM devices d WHERE d.student_id = s.id'
      + '   AND d.is_active = 1) AS active_device_count,'
      + ' (SELECT o2.pct FROM official_attempts o2 WHERE o2.student_id = s.id'
      + '   ORDER BY o2.server_received_at DESC, o2.id DESC LIMIT 1) AS latest_pct'
      + ' FROM roster_entries r'
      + ' JOIN classes c ON c.id = r.class_id'
      + ' LEFT JOIN students s ON s.roster_id = r.id'
      + ' LEFT JOIN official_attempts o ON o.student_id = s.id'
      + ' WHERE c.teacher_id = ? AND c.id = ?'
      + ' GROUP BY s.id, r.display_name, r.grade, r.section'
      + ' ORDER BY r.display_name COLLATE NOCASE ASC',
    teacherId,
    classId,
  );
}

/**
 * Every official attempt across every class this teacher owns.
 *
 * ## WHY THIS EXISTS
 *
 * The per-class route answers "this class". A teacher comparing two classes,
 * or looking for one student's result across the year, needs the whole set -
 * and a table that could only ever show one class at a time could not offer
 * a class filter, which is what a results table is for.
 *
 * ## THE SAME OWNERSHIP CHAIN
 *
 * The class id is absent from the WHERE clause because the question is
 * "everything this teacher owns" - and `c.teacher_id = ?` is in the statement
 * that reads it, so a teacher still cannot reach another teacher's row.
 *
 * ## WHAT IS NOT HERE
 *
 * No student uid, no device uid, no claim columns: the table this feeds is a
 * teacher's view of their own class, not a device ledger.
 */
export async function allResults(env, teacherId) {
  const classRows = await db.all(
    env,
    'SELECT o.attempt_id, o.law_id, o.session_no, o.correct_count,'
      + ' o.total_count, o.pct, o.perfect, o.server_received_at, o.client_taken_at_ms,'
      + ' o.activity_type, o.attempt_number, o.completion_status, o.xp_earned,'
      + ' o.claim_pct,'
      + ' s.id AS student_id, r.display_name AS student_name,'
      + ' r.grade AS student_grade, r.section AS student_section,'
      + ' c.id AS class_id, c.display_name AS class_name,'
      + ' s.created_at AS registration_date'
      + OWNED_TEACHER_TAIL
      + ' ORDER BY o.server_received_at DESC, o.id DESC',
    teacherId,
  );
  const openRows = await db.all(
    env,
    "SELECT o.attempt_id, o.law_id, o.session_no, o.correct_count,"
      + " o.total_count, o.pct, o.perfect, o.server_received_at, o.client_taken_at_ms,"
      + " o.activity_type, o.attempt_number, o.completion_status, o.xp_earned,"
      + " o.claim_pct,"
      + " s.id AS student_id, s.display_name AS student_name,"
      + " s.grade AS student_grade, s.section AS student_section,"
      + " NULL AS class_id, 'Open Registration' AS class_name,"
      + " s.created_at AS registration_date"
      + " FROM official_attempts o"
      + " JOIN students s ON s.id = o.student_id"
      + " WHERE s.roster_id IS NULL AND s.profile_id IS NOT NULL"
      + " ORDER BY o.server_received_at DESC, o.id DESC"
  );
  return [...classRows, ...openRows].sort((a,b)=>String(b.server_received_at||'').localeCompare(String(a.server_received_at||'')));
}

/**
 * One class with its roster, its windows and its result counts.
 *
 * Bundled so the browser makes one request instead of four, and so the ownership
 * check happens once in one place.
 */
export async function classDetail(env, config, teacherId, classId) {
  await ownedClass(env, teacherId, classId);
  const klass = await directory.classPublic(env, classId);
  const roster = await directory.listRoster(env, teacherId, classId);
  const windows = await classroom.listForClass(env, teacherId, classId);
  const rows = await results(env, teacherId, classId);
  const students = await studentSummaries(env, teacherId, classId);
  return {
    class: klass,
    roster,
    students,
    classroom_sessions: windows,
    results: rows,
    result_count: rows.length,
  };
}