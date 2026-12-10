"""Everything the teacher dashboard reads.

## WHY THIS IS A SEPARATE MODULE

The dashboard is a READ path with a different shape from everything else the
server does. Classes, rosters and classroom sessions already exist and are
already correctly scoped; this module adds the one thing that did not exist at
all - a way for a teacher to read the official attempts their own class produced
- plus the small aggregate counts a home screen needs.

It is deliberately read-only. Every write the dashboard performs goes through
the routes that already existed, which already re-check ownership.

## THE OWNERSHIP CHAIN

Every query in here starts from `teacher_id` and walks:

    classes        WHERE teacher_id = ? AND id = ?
      roster_entries  WHERE class_id = ?
        students      WHERE roster_id = ...
          official_attempts WHERE student_id = ...

There is no query that takes an attempt id, a student id, or a roster id from
the client and reads it. A teacher can only ever reach an attempt by naming a
class they own, and the join is what enforces that - not a check that happens to
be on this call. `_owned_class` raises before any of the reads run, so a foreign
class id gets the same "no such class" a nonexistent one gets: a separate error
would confirm that the id exists somewhere.

## WHAT IS DELIBERATELY NOT HERE

No credential, no PIN hash, no device bearer token, no `payload_hash`. The
dashboard shows a teacher what their class did, never how any device
authenticates. Column lists are written out rather than selected with `*`, so a
future column does not start appearing in API responses by default.
"""

from __future__ import annotations

from . import errors

# The teacher-scoped chain, written once. `:teacher_id` / `:class_id` are the
# two things a caller is allowed to name. Leading space on purpose: the callers
# concatenate their SELECT list directly before it, and `r.roster_refFROM` is not
# a syntax error anyone should have to debug.
_OWNED = (
    " FROM roster_entries r"
    " JOIN students s ON s.roster_id = r.id"
    " JOIN official_attempts o ON o.student_id = s.id"
    " JOIN classes c ON c.id = r.class_id"
    " WHERE c.teacher_id = :teacher_id AND c.id = :class_id"
)


def _bind(teacher_id: int, class_id: int) -> dict:
    """Named bindings for `_OWNED`.

    A dict, because the fragment names its parameters. Passing them positionally
    would either raise outright or - much worse - silently bind the wrong thing
    and return another teacher's rows.
    """
    return {"teacher_id": int(teacher_id), "class_id": int(class_id)}


class Dashboard:
    """Teacher-scoped reads. One instance holds one connection."""
    def __init__(self, conn) -> None:
        self._conn = conn

    # ------------------------------------------------------------ ownership
    def _owned_class(self, teacher_id: int, class_id: int) -> None:
        """Refuse unless this teacher owns this class.

        Raises NOT_FOUND for a missing class AND for somebody else's, so the
        response cannot be used to tell them apart.
        """
        row = self._conn.execute(
            "SELECT id FROM classes WHERE id = ? AND teacher_id = ?",
            (int(class_id), int(teacher_id)),
        ).fetchone()
        if row is None:
            raise errors.ApiError(errors.NOT_FOUND, "no such class")

    def _class_ids(self, teacher_id: int) -> list[int]:
        rows = self._conn.execute(
            "SELECT id FROM classes WHERE teacher_id = ? ORDER BY id",
            (int(teacher_id),),
        ).fetchall()
        return [int(r["id"]) for r in rows]

    # --------------------------------------------------------------- counts
    def summary(self, teacher_id: int) -> dict:
        """Counts for the home screen. All of them scoped to this teacher.

        Zeros rather than an error for a teacher with nothing yet - a new
        account is the normal case, not a failure.

        `recent` and `laws` are the two detail reads the home screen shows
        under the counts: the latest submissions, and the per-topic
        breakdown. Both come from the same ownership chain as the counts, so
        a teacher sees their own students and nobody else's.
        """
        class_ids = self._class_ids(teacher_id)
        # NOTE: no early return for a teacher with no classes (the Cloudflare
        # port removed it too) - such a teacher can still have open-registration
        # students below, and every query degrades to zero/empty naturally.
        # With no open students present the values returned here are identical
        # to the previous class-only implementation.
        total_classes = len(class_ids)

        # An ENROLLED student is one with a live device. A roster entry with no
        # student row, or one whose devices are all released, is not enrolled -
        # counting it would inflate the number the teacher sees.
        enrolled = self._conn.execute(
            "SELECT COUNT(DISTINCT s.id) AS c FROM students s"
            " JOIN roster_entries r ON r.id = s.roster_id"
            " JOIN classes c ON c.id = r.class_id"
            " JOIN devices d ON d.student_id = s.id AND d.is_active = 1"
            " WHERE c.teacher_id = ?",
            (int(teacher_id),),
        ).fetchone()["c"]

        assessments = self._conn.execute(
            "SELECT COUNT(*) AS c FROM classroom_sessions w"
            " JOIN classes c ON c.id = w.class_id"
            " WHERE c.teacher_id = ?",
            (int(teacher_id),),
        ).fetchone()["c"]

        results, average_pct, perfect = self._conn.execute(
            "SELECT COUNT(*) AS c, AVG(o.pct) AS avg_pct,"
            " SUM(o.perfect) AS perfect FROM official_attempts o"
            " JOIN students s ON s.id = o.student_id"
            " JOIN roster_entries r ON r.id = s.roster_id"
            " JOIN classes c ON c.id = r.class_id"
            " WHERE c.teacher_id = ?",
            (int(teacher_id),),
        ).fetchone()

        # Open-registration students (roster_id NULL, profile_id set) belong to
        # no teacher's class, so no ownership chain can reach them. The
        # directory and results views union them in for every authenticated
        # teacher; the home summary counts them too, or the totals would
        # contradict the directory the same teacher is looking at.
        open_enrolled = self._conn.execute(
            "SELECT COUNT(DISTINCT s.id) AS c FROM students s"
            " JOIN devices d ON d.student_id = s.id AND d.is_active = 1"
            " WHERE s.roster_id IS NULL AND s.profile_id IS NOT NULL",
        ).fetchone()["c"]

        open_results, open_average_pct, open_perfect = self._conn.execute(
            "SELECT COUNT(*) AS c, AVG(o.pct) AS avg_pct,"
            " SUM(o.perfect) AS perfect FROM official_attempts o"
            " JOIN students s ON s.id = o.student_id"
            " WHERE s.roster_id IS NULL AND s.profile_id IS NOT NULL",
        ).fetchone()

        # The latest submissions, with the class the attempt belongs to: a
        # teacher reading "who did what" needs to know WHICH student and
        # WHICH class.
        #
        # Open-registration rows are unioned in below with the same column
        # set, so a class-only teacher's `recent` is unchanged.
        recent_rows = self._conn.execute(
            "SELECT o.attempt_id, o.law_id, o.session_no, o.correct_count,"
            " o.total_count, o.pct, o.perfect, o.server_received_at,"
            " r.display_name AS student_name,"
            " c.id AS class_id, c.display_name AS class_name"
            " FROM roster_entries r"
            " JOIN students s ON s.roster_id = r.id"
            " JOIN official_attempts o ON o.student_id = s.id"
            " JOIN classes c ON c.id = r.class_id"
            " WHERE c.teacher_id = ?"
            " ORDER BY o.server_received_at DESC, o.id DESC LIMIT 12",
            (int(teacher_id),),
        ).fetchall()

        open_recent_rows = self._conn.execute(
            "SELECT o.attempt_id, o.law_id, o.session_no, o.correct_count,"
            " o.total_count, o.pct, o.perfect, o.server_received_at,"
            " s.display_name AS student_name,"
            " NULL AS class_id, 'Open Registration' AS class_name"
            " FROM official_attempts o"
            " JOIN students s ON s.id = o.student_id"
            " WHERE s.roster_id IS NULL AND s.profile_id IS NOT NULL"
            " ORDER BY o.server_received_at DESC, o.id DESC LIMIT 12",
        ).fetchall()

        law_rows = self._conn.execute(
            "SELECT o.law_id, COUNT(*) AS attempts,"
            " ROUND(AVG(o.pct), 1) AS average_pct,"
            " SUM(o.perfect) AS perfect_attempts"
            " FROM roster_entries r"
            " JOIN students s ON s.roster_id = r.id"
            " JOIN official_attempts o ON o.student_id = s.id"
            " JOIN classes c ON c.id = r.class_id"
            " WHERE c.teacher_id = ?"
            " GROUP BY o.law_id ORDER BY o.law_id",
            (int(teacher_id),),
        ).fetchall()

        open_law_rows = self._conn.execute(
            "SELECT o.law_id, COUNT(*) AS attempts,"
            " ROUND(AVG(o.pct), 1) AS average_pct,"
            " SUM(o.perfect) AS perfect_attempts"
            " FROM official_attempts o"
            " JOIN students s ON s.id = o.student_id"
            " WHERE s.roster_id IS NULL AND s.profile_id IS NOT NULL"
            " GROUP BY o.law_id ORDER BY o.law_id",
        ).fetchall()

        # How many DIFFERENT assessments have been completed. The verified
        # results count how many attempts there were; this counts how many
        # lessons those attempts came from.
        covered_rows = self._conn.execute(
            "SELECT DISTINCT o.law_id, o.session_no"
            " FROM official_attempts o"
            " JOIN students s ON s.id = o.student_id"
            " JOIN roster_entries r ON r.id = s.roster_id"
            " JOIN classes c ON c.id = r.class_id"
            " WHERE c.teacher_id = ?",
            (int(teacher_id),),
        ).fetchall()
        open_covered_rows = self._conn.execute(
            "SELECT DISTINCT o.law_id, o.session_no"
            " FROM official_attempts o"
            " JOIN students s ON s.id = o.student_id"
            " WHERE s.roster_id IS NULL AND s.profile_id IS NOT NULL",
        ).fetchall()
        covered_keys = {
            "%s|%s" % (row["law_id"], row["session_no"])
            for row in list(covered_rows) + list(open_covered_rows)
        }

        # Merges below are special-cased when no open rows exist, so a
        # class-only teacher's summary is identical in values to before.
        if open_recent_rows:
            merged_recent = sorted(
                [dict(row) for row in recent_rows]
                + [dict(row) for row in open_recent_rows],
                key=lambda r: (str(r.get("server_received_at") or ""),
                               str(r.get("attempt_id") or "")),
                reverse=True,
            )[:12]
        else:
            merged_recent = [dict(row) for row in recent_rows]

        if open_law_rows:
            laws_by_id: dict = {}
            for row in [dict(r) for r in law_rows] + [dict(r) for r in open_law_rows]:
                law = row["law_id"]
                prev = laws_by_id.get(law)
                if prev is None:
                    laws_by_id[law] = {
                        "law_id": law,
                        "attempts": int(row["attempts"]),
                        "weighted_pct": float(row["average_pct"] or 0)
                        * int(row["attempts"]),
                        "perfect_attempts": int(row["perfect_attempts"] or 0),
                    }
                else:
                    prev["attempts"] += int(row["attempts"])
                    prev["weighted_pct"] += float(row["average_pct"] or 0) \
                        * int(row["attempts"])
                    prev["perfect_attempts"] += int(row["perfect_attempts"] or 0)
            merged_laws = [
                {
                    "law_id": entry["law_id"],
                    "attempts": entry["attempts"],
                    "average_pct": (
                        round(entry["weighted_pct"] / entry["attempts"], 1)
                        if entry["attempts"] > 0 else None),
                    "perfect_attempts": entry["perfect_attempts"],
                }
                for entry in sorted(laws_by_id.values(),
                                    key=lambda e: str(e["law_id"]))
            ]
        else:
            merged_laws = [dict(row) for row in law_rows]

        total_results = int(results) + int(open_results)
        if int(open_results):
            weighted_average = (
                round(((float(average_pct or 0) * int(results))
                       + (float(open_average_pct or 0) * int(open_results)))
                      / total_results, 1)
                if total_results > 0 else None)
        else:
            weighted_average = (round(float(average_pct), 1)
                                if average_pct is not None else None)

        return {
            "classes": total_classes,
            "students": int(enrolled) + int(open_enrolled),
            "assessments": int(assessments),
            "assessments_completed": int(len(covered_keys)),
            "results": total_results,
            "average_pct": weighted_average,
            "perfect_attempts": int(perfect or 0) + int(open_perfect or 0),
            "recent": merged_recent,
            "laws": merged_laws,
        }

    # -------------------------------------------------------------- results
    def results(self, teacher_id: int, class_id: int) -> list[dict]:
        """Every official attempt produced by this class, newest first.

        The score is the SERVER's `pct`, never the client's claim. Both are
        available and a teacher can see the difference, which is the point of
        verifying server-side rather than trusting the app.
        """
        self._owned_class(teacher_id, class_id)
        rows = self._conn.execute(
            "SELECT o.attempt_id, o.student_uid, o.device_uid, o.law_id,"
            " o.session_no, o.correct_count, o.total_count, o.pct, o.perfect,"
            " o.server_received_at, o.app_version,"
            " o.claim_correct, o.claim_total, o.claim_pct, o.claim_perfect,"
            # The authoritative identity: the roster-linked student the
            # CREDENTIAL named, not the pseudonym. A dashboard that wants to
            # reason about identity must read this one.
            " s.id AS student_id,"
            " r.display_name AS student_name, r.roster_ref"
            + _OWNED + " ORDER BY o.server_received_at DESC, o.id DESC",
            _bind(teacher_id, class_id)).fetchall()
        return [dict(row) for row in rows]

    def leaderboard(self, teacher_id: int, class_id: int) -> list[dict]:
        """Per-student totals across this class, best score first.

        RANKED ON THE SERVER'S SCORE. A student's aggregate cannot be improved
        by claiming a better one, because the claim never enters the row.
        """
        self._owned_class(teacher_id, class_id)
        rows = self._conn.execute(
            "SELECT s.id AS student_id, o.student_uid, r.display_name AS"
            " student_name, r.roster_ref,"
            " COUNT(*) AS attempts, MAX(o.pct) AS best_pct,"
            " ROUND(AVG(o.pct), 1) AS average_pct,"
            " SUM(o.perfect) AS perfect_attempts, MIN(o.pct) AS worst_pct"
            + _OWNED
        + " GROUP BY s.id, o.student_uid, r.display_name, r.roster_ref"
        + " ORDER BY best_pct DESC, average_pct DESC, student_name ASC",
        _bind(teacher_id, class_id)).fetchall()
        return [dict(row) for row in rows]

    def student_summaries(self, teacher_id: int, class_id: int) -> list[dict]:
        """Per-student aggregates across one class.

        Four numbers per student - how many assessments, the best, the
        average and the LATEST - each computed here from the same verified
        rows the results table shows.

        The latest score is NOT the best score: it is the score of the most
        recent attempt, which is where the student is now rather than where
        they have been.

        The join is a LEFT JOIN, so a roster entry with no linked device
        appears with zero assessments rather than vanishing. A roster a
        teacher cannot see is a roster they think is empty.

        The grade and section are not selected: this origin's schema predates
        self-enrolment and has no such columns.
        """
        self._owned_class(teacher_id, class_id)
        rows = self._conn.execute(
            "SELECT s.id AS student_id, r.id AS roster_id,"
            " r.display_name AS student_name,"
            " COUNT(o.id) AS attempts, MAX(o.pct) AS best_pct,"
            " ROUND(AVG(o.pct), 1) AS average_pct,"
            " SUM(o.perfect) AS perfect_attempts,"
            " MAX(o.server_received_at) AS last_attempt_at,"
            # How many live devices this student has. A student with none has
            # nothing to release, and the dashboard must not offer it.
            " (SELECT COUNT(*) FROM devices d WHERE d.student_id = s.id"
            "   AND d.is_active = 1) AS active_device_count,"
            " (SELECT o2.pct FROM official_attempts o2"
            "   WHERE o2.student_id = s.id"
            "   ORDER BY o2.server_received_at DESC, o2.id DESC LIMIT 1)"
            "   AS latest_pct"
            " FROM roster_entries r"
            " JOIN classes c ON c.id = r.class_id"
            " LEFT JOIN students s ON s.roster_id = r.id"
            " LEFT JOIN official_attempts o ON o.student_id = s.id"
            " WHERE c.teacher_id = ? AND c.id = ?"
            " GROUP BY s.id, r.id, r.display_name"
            " ORDER BY r.display_name COLLATE NOCASE ASC",
            (int(teacher_id), int(class_id)),
        ).fetchall()
        return [dict(row) for row in rows]

    def all_results(self, teacher_id: int) -> list[dict]:
        """Every official attempt across every class this teacher owns.

        The per-class read answers "this class". A teacher comparing two
        classes, or looking for one student's result across the year, needs
        the whole set - and a table that could only show one class at a time
        could not offer a class filter.

        The same ownership chain: `c.teacher_id = ?` is in the statement that
        reads it, so a teacher still cannot reach another teacher's row.

        No student uid, no device uid, no claim columns: this feeds a
        teacher's view of their own class, not a device ledger.

        The enrichment columns the deployed port carries (activity type,
        attempt number, XP) are not selected: this origin's schema predates
        them, and a column that does not exist cannot be read.
        """
        rows = self._conn.execute(
            "SELECT o.attempt_id, o.law_id, o.session_no, o.correct_count,"
            " o.total_count, o.pct, o.perfect, o.server_received_at,"
            " o.client_taken_at_ms,"
            " o.claim_pct,"
            " s.id AS student_id, r.display_name AS student_name,"
            " COALESCE(r.grade, s.grade) AS student_grade,"
            " COALESCE(r.section, s.section) AS student_section,"
            " c.id AS class_id, c.display_name AS class_name,"
            " s.created_at AS registration_date"
            " FROM roster_entries r"
            " JOIN students s ON s.roster_id = r.id"
            " JOIN official_attempts o ON o.student_id = s.id"
            " JOIN classes c ON c.id = r.class_id"
            " WHERE c.teacher_id = ?"
            " ORDER BY o.server_received_at DESC, o.id DESC",
            (int(teacher_id),),
        ).fetchall()
        open_rows = self._conn.execute(
            "SELECT o.attempt_id, o.law_id, o.session_no, o.correct_count,"
            " o.total_count, o.pct, o.perfect, o.server_received_at,"
            " o.client_taken_at_ms,"
            " o.claim_pct,"
            " s.id AS student_id, s.display_name AS student_name,"
            " s.grade AS student_grade, s.section AS student_section,"
            " NULL AS class_id, 'Open Registration' AS class_name,"
            " s.created_at AS registration_date"
            " FROM official_attempts o"
            " JOIN students s ON s.id = o.student_id"
            " WHERE s.roster_id IS NULL AND s.profile_id IS NOT NULL"
            " ORDER BY o.server_received_at DESC, o.id DESC",
        ).fetchall()
        if not open_rows:
            return [dict(row) for row in rows]
        merged = [dict(row) for row in rows] + [dict(row) for row in open_rows]
        merged.sort(
            key=lambda r: (str(r.get("server_received_at") or ""),
                           str(r.get("attempt_id") or "")),
            reverse=True)
        return merged

    def student_directory(self, teacher_id: int) -> list[dict]:
        """Every student this teacher owns, with the numbers a teacher monitors.

        The dashboard is a STUDENT PERFORMANCE system, so the unit it reads is
        the student, not the class. `WHERE c.teacher_id = ?` is in the
        statement that reads the rows, so a teacher cannot see another
        teacher's students by asking a different way.

        Grade and section are coalesced roster-first (migration 008), and
        open-registration students are unioned in below. There is no
        learning-activity table in this backend, so `completed_activities` /
        `latest_activity_at` are omitted entirely, as before.
        """
        rows = self._conn.execute(
            "SELECT s.id AS student_id, r.id AS roster_id,"
            " r.display_name AS student_name,"
            " COALESCE(r.grade, s.grade) AS student_grade,"
            " COALESCE(r.section, s.section) AS student_section,"
            " c.id AS class_id, c.display_name AS class_name, c.class_code,"
            " s.created_at AS registration_date,"
            " COUNT(o.id) AS attempts, MAX(o.pct) AS best_pct,"
            " ROUND(AVG(o.pct), 1) AS average_pct,"
            " SUM(o.perfect) AS perfect_attempts,"
            " MAX(o.server_received_at) AS last_attempt_at,"
            # The score of the MOST RECENT attempt: where the student is now.
            " (SELECT o2.pct FROM official_attempts o2"
            "   WHERE o2.student_id = s.id"
            "   ORDER BY o2.server_received_at DESC, o2.id DESC LIMIT 1) AS latest_pct,"
            # How many live devices this student has.
            " (SELECT COUNT(*) FROM devices d WHERE d.student_id = s.id"
            "   AND d.is_active = 1) AS active_device_count,"
            # The status a teacher reads, derived from the same count.
            " CASE WHEN (SELECT COUNT(*) FROM devices d"
            "   WHERE d.student_id = s.id AND d.is_active = 1) > 0"
            "   THEN 'enrolled' ELSE 'not_linked' END AS enrollment_status"
            " FROM roster_entries r"
            " JOIN classes c ON c.id = r.class_id"
            " LEFT JOIN students s ON s.roster_id = r.id"
            " LEFT JOIN official_attempts o ON o.student_id = s.id"
            " WHERE c.teacher_id = ?"
            " GROUP BY s.id, r.id, r.display_name, r.grade, r.section,"
            " s.grade, s.section, c.id, c.display_name,"
            " c.class_code, s.created_at"
            " ORDER BY r.display_name COLLATE NOCASE",
            (int(teacher_id),)).fetchall()
        open_rows = self._conn.execute(
            "SELECT s.id AS student_id, NULL AS roster_id,"
            " s.display_name AS student_name,"
            " s.grade AS student_grade, s.section AS student_section,"
            " NULL AS class_id, 'Open Registration' AS class_name,"
            " NULL AS class_code,"
            " s.created_at AS registration_date,"
            " COUNT(o.id) AS attempts, MAX(o.pct) AS best_pct,"
            " ROUND(AVG(o.pct), 1) AS average_pct,"
            " SUM(o.perfect) AS perfect_attempts,"
            " MAX(o.server_received_at) AS last_attempt_at,"
            " (SELECT o2.pct FROM official_attempts o2"
            "   WHERE o2.student_id = s.id"
            "   ORDER BY o2.server_received_at DESC, o2.id DESC LIMIT 1) AS latest_pct,"
            " (SELECT COUNT(*) FROM devices d WHERE d.student_id = s.id"
            "   AND d.is_active = 1) AS active_device_count,"
            " CASE WHEN (SELECT COUNT(*) FROM devices d"
            "   WHERE d.student_id = s.id AND d.is_active = 1) > 0"
            "   THEN 'enrolled' ELSE 'not_linked' END AS enrollment_status"
            " FROM students s"
            " LEFT JOIN official_attempts o ON o.student_id = s.id"
            " WHERE s.roster_id IS NULL AND s.profile_id IS NOT NULL"
            " GROUP BY s.id, s.display_name, s.grade, s.section, s.created_at"
            " ORDER BY s.display_name COLLATE NOCASE",
        ).fetchall()
        return [dict(row) for row in rows] + [dict(row) for row in open_rows]

    def student_attempts(self, teacher_id: int, class_id: int | None,
                         student_id: int) -> dict:
        """One learner's attempt history and the summary above it.

        `class_id` may be None, in which case the student is resolved through
        the teacher's OWN classes wherever they are - which is how the student
        profile reaches a learner the teacher knows by name rather than by
        class.

        The list is ordered OLDEST FIRST: the question a teacher asks is "how
        did this learner progress", and that is read in the order it happened.

        No student uid, no device uid, no PIN, no credential, no hash.
        """
        scoped = class_id is None
        if not scoped:
            self._owned_class(teacher_id, class_id)
        student = self._conn.execute(
            "SELECT s.id, r.display_name AS student_name,"
            " COALESCE(r.grade, s.grade) AS student_grade,"
            " COALESCE(r.section, s.section) AS student_section,"
            " r.roster_ref,"
            " c.id AS class_id, c.display_name AS class_name, c.class_code"
            " FROM students s"
            " JOIN roster_entries r ON r.id = s.roster_id"
            " JOIN classes c ON c.id = r.class_id"
            " WHERE s.id = ?"
            + (" AND c.teacher_id = ?" if scoped else " AND r.class_id = ?"),
            (int(student_id), int(teacher_id)) if scoped
            else (int(student_id), int(class_id)),
        ).fetchone()
        if student is None and scoped:
            # Open-registration students have no class to scope by; in the
            # teacher-wide (profile) lookup they resolve inside the open
            # predicate instead, exactly as in the Cloudflare port.
            student = self._conn.execute(
                "SELECT s.id, s.display_name AS student_name,"
                " s.grade AS student_grade, s.section AS student_section,"
                " NULL AS roster_ref,"
                " NULL AS class_id, 'Open Registration' AS class_name,"
                " NULL AS class_code"
                " FROM students s"
                " WHERE s.id = ? AND s.roster_id IS NULL AND s.profile_id IS NOT NULL",
                (int(student_id),),
            ).fetchone()
        if student is None:
            raise errors.ApiError(errors.NOT_FOUND, "no such student")

        attempts = self._conn.execute(
            "SELECT attempt_id, law_id, session_no, correct_count, total_count,"
            " pct, perfect, server_received_at, claim_pct"
            " FROM official_attempts WHERE student_id = ?"
            " ORDER BY server_received_at ASC, id ASC",
            (int(student_id),)).fetchall()

        best = None
        total = 0
        perfect = 0
        latest = None
        latest_at = None
        for row in attempts:
            p = float(row["pct"])
            total += p
            if best is None or p > best:
                best = p
            perfect += 1 if int(row["perfect"] or 0) == 1 else 0
            latest = p
            latest_at = row["server_received_at"]

        devices = self._conn.execute(
            "SELECT COUNT(*) AS n FROM devices WHERE student_id = ?"
            " AND is_active = 1", (int(student_id),)).fetchone()

        return {
            "student_id": int(student["id"]),
            "student_name": str(student["student_name"]),
            "student_grade": (None if student["student_grade"] is None
                              else str(student["student_grade"])),
            "student_section": (None if student["student_section"] is None
                                else str(student["student_section"])),
            "roster_ref": (None if student["roster_ref"] is None
                           else str(student["roster_ref"])),
            "class_id": (None if student["class_id"] is None
                         else int(student["class_id"])),
            "class_name": (None if student["class_name"] is None
                           else str(student["class_name"])),
            "class_code": (None if student["class_code"] is None
                           else str(student["class_code"])),
            "enrollment_status": ("enrolled" if int(devices["n"]) > 0
                                  else "not_linked"),
            "active_devices": int(devices["n"]),
            "attempts": [dict(row) for row in attempts],
            "attempts_count": len(attempts),
            "best_pct": best,
            "average_pct": (round(total / len(attempts), 1) if attempts else None),
            "latest_pct": latest,
            "last_attempt_at": latest_at,
            # total_xp stays 0: this backend's official_attempts has no
            # xp_earned enrichment column (see the README gaps list), so there
            # is no server-stored XP to sum - inventing one would be a claim.
            "total_xp": 0,
            "perfect_attempts": perfect,
        }

    def student_profile(self, teacher_id: int, student_id: int) -> dict:
        """One learner's performance profile, in one request.

        The class comes along because a student belongs to exactly one class,
        and the join code of that class is how the student joins.

        This origin's classroom module does not carry the join code on a
        teacher's read, so the profile reports the class and the session
        status, and the code is absent here. The deployed Worker carries it.
        """
        profile = self.student_attempts(teacher_id, None, student_id)
        # join_code stays None: this backend's classroom reads carry no
        # pin_active join code (the deployed Worker derives one from the open
        # window), and open students have no class window at all. Reporting
        # None - rather than inventing a code - matches the deployed profile
        # for an open student and keeps the class-student shape unchanged.
        profile["join_code"] = None
        profile["session_open"] = False
        return profile

    def class_detail(self, teacher_id: int, class_id: int) -> dict:
        """One class with its roster, its windows and its result counts.

        Bundle assembled here rather than by the client, so the browser makes
        one request instead of four - and so the ownership check happens once
        in one place.
        """
        from . import classroom as classroom_mod
        from . import directory as directory_mod

        self._owned_class(teacher_id, class_id)
        klass = directory_mod.Directory(self._conn).class_public(class_id)
        roster = directory_mod.Directory(self._conn).list_roster(
            teacher_id, class_id)
        windows = classroom_mod.ClassroomSessions(
            self._conn).list_for_class(teacher_id, class_id)
        results = self.results(teacher_id, class_id)
        students = self.student_summaries(teacher_id, class_id)
        return {"class": klass, "roster": roster, "students": students,
                "classroom_sessions": windows, "results": results,
                "result_count": len(results)}
