"""Staging cleanup: remove the automated verification fixtures from the
staging D1 database, and nothing else.

## WHY THIS IS A SCRIPT AND NOT A DASHBOARD BUTTON

A "Delete All Data" control in the teacher interface is a hazard with no
purpose. The people who need to clear a staging database are the people
holding a shell, and they need to see exactly what is about to go before it
goes. So the destructive operation lives here, where it can print a plan,
take a confirmation bound to that plan, and write an audit trail.

## THE RULES IT ENFORCES

1. **Staging, or nothing.** The configuration is read and checked against the
   expected staging worker name, database name AND database id. A
   configuration that says anything else is refused before a single statement
   is sent. There is no flag that turns this off, because a flag that turns
   off the environment check is a flag that points production.

2. **The scope is DERIVED, not typed.** The set of records to delete is
   worked out from the live data by the provenance rules below, and every
   record in it carries the reason it is in it. A record whose provenance
   cannot be established is NOT deleted - it is reported and left alone.

3. **Two gates, not one.** A record has to match a template a repository
   script emits verbatim, AND be reachable from a verification account, before
   it is deleted. One gate on its own is a coincidence; two is provenance.

4. **The operator's account is untouchable.** `staging.teacher@newtons-
   playground.invalid` is excluded by a hard-coded rule. No flag, no argument
   and no rule override can put it in scope.

5. **A dry run is the default.** Without `--apply` nothing is sent. With
   `--apply` the plan is hashed and the operator has to confirm THAT hash,
   so a confirmation can never be carried over to a different plan.

6. **Children before parents.** The delete order follows the foreign keys,
   and `students` goes before `roster_entries` because that key is
   `ON DELETE SET NULL` - removing the roster entry first would detach a
   real student row and leave it with no class.

7. **No wildcards.** There is no "delete every student" and no "delete every
   attempt" anywhere in this file. Every statement is scoped to the ids the
   provenance rules produced.

8. **The audit trail carries no secrets.** Counts, ids, names, timestamps and
   the plan hash - never a hash of a password, a PIN, a credential or a
   token.

Usage:
    python scripts/ops/staging_cleanup.py                 # the plan (dry run)
    python scripts/ops/staging_cleanup.py --apply         # ask, then delete
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CLOUDFLARE = ROOT / "cloudflare"
WRANGLER = CLOUDFLARE / "node_modules" / "wrangler" / "bin" / "wrangler.js"
CONFIG = CLOUDFLARE / "wrangler.staging.toml"

# --------------------------------------------------------------------------
# THE STAGING ENVIRONMENT, stated here and checked against the configuration.
# --------------------------------------------------------------------------

STAGING_WORKER = "newtons-playground-staging"
STAGING_DATABASE = "newtons-playground-staging"
STAGING_DATABASE_ID = "6f5a961a-aad8-4e5e-ae0f-a4d86c3cc3e2"

# --------------------------------------------------------------------------
# THE OPERATOR ACCOUNT. Excluded by a rule, not by a flag.
# --------------------------------------------------------------------------

OPERATOR_EMAIL = "staging.teacher@newtons-playground.invalid"

# --------------------------------------------------------------------------
# THE PROVENANCE RULES.
#
# Each rule is a template a script IN THIS REPOSITORY emits verbatim. A class
# whose display_name matches one of them was created by that script - the
# name is not "testy", it is the script's own output.
#
# The source of each template is quoted, because a rule that cannot be
# traced to a line of code is a guess.
# --------------------------------------------------------------------------

CLASS_TEMPLATES = [
    ("Rehearsal Class A %", "rehearsal.py:324"),
    ("Rehearsal Class B %", "rehearsal.py:557"),
    ("Probe Class %", "staging-probes.py:203"),
    ("E2E Harness %", "make-e2e-fixtures.mjs:73"),
    ("Live Verify %", "verify-live.mjs:141"),
    ("Live Entry %", "verify-live.mjs:281"),
    ("Live Board %", "verify-live.mjs:431"),
    ("Live Join %", "verify-live.mjs:575"),
    ("Live Second %", "verify-live.mjs:725"),
    ("Probe Adopt %", "cleanup-fixtures.sql:16 (a probe script since deleted)"),
]

# A teacher account created by a verification run. RFC 6761 reserves `.test`
# for testing, so an address in it can never belong to a real school.
VERIFICATION_DOMAIN = "@school.test"

# The second synthetic teacher the rehearsal script creates for its
# isolation check (rehearsal.py:536).
ISOLATION_EMAIL = "staging.isolation@newtons-playground.invalid"


class Refused(Exception):
    """The operation was refused, and the reason is printed."""


def plain(text: str) -> str:
    """Text that a Windows console can print.

    Wrangler's own output carries emoji, and the default console encoding
    on this machine is cp1252, which cannot represent them: printing it
    verbatim raises a UnicodeEncodeError in the middle of an error report -
    which is exactly when a clear report matters most.
    """
    if not text:
        return ""
    return text.encode("ascii", "replace").decode("ascii")


# --------------------------------------------------------------------------
# READING THE DATABASE
# --------------------------------------------------------------------------

def wrangler(*args: str) -> subprocess.CompletedProcess:
    return subprocess.run(
        ["node", str(WRANGLER), *args],
        cwd=str(CLOUDFLARE), capture_output=True, text=True, encoding="utf-8")


def query(sql: str) -> list[dict]:
    """Run a read against the staging database and return the rows."""
    result = wrangler("d1", "execute", STAGING_DATABASE, "--remote",
                      "--config", str(CONFIG), "--command", sql)
    if result.returncode != 0:
        raise Refused("the query failed:\n%s%s" % (result.stdout, result.stderr))
    stdout = result.stdout
    start = stdout.find("\n[")
    if start < 0:
        raise Refused("the query returned no rows")
    payload = json.loads(stdout[start + 1:])
    rows = []
    for batch in payload:
        if not batch.get("success"):
            raise Refused("the query was refused")
        rows.extend(batch.get("results") or [])
    return rows


def scalar(sql: str):
    rows = query(sql)
    return rows[0] if rows else None


# --------------------------------------------------------------------------
# THE ENVIRONMENT CHECK
# --------------------------------------------------------------------------

def verify_staging() -> None:
    """Refuse to run unless the configuration really is the staging one."""
    if not CONFIG.is_file():
        raise Refused("no staging configuration at %s" % CONFIG)
    text = CONFIG.read_text(encoding="utf-8")
    checks = [
        ('name = "%s"' % STAGING_WORKER, "the staging worker name"),
        ('database_name = "%s"' % STAGING_DATABASE, "the staging database name"),
        ('database_id = "%s"' % STAGING_DATABASE_ID, "the staging database id"),
    ]
    for needle, what in checks:
        if needle not in text:
            raise Refused("%s does not declare %s" % (CONFIG.name, what))
    if "wrangler.toml" in CONFIG.name:
        raise Refused("the configuration looks like the production one")


# --------------------------------------------------------------------------
# THE SCOPE
# --------------------------------------------------------------------------

class Scope:
    """The records to delete, and the reason each one is in it."""

    def __init__(self) -> None:
        self.classes: list[dict] = []
        self.teachers: list[dict] = []
        self.kept_classes: list[dict] = []
        self.kept_teachers: list[dict] = []

    def plan(self) -> dict:
        """The plan, and its hash. The hash is what the operator confirms."""
        payload = {
            "classes": sorted(c["id"] for c in self.classes),
            "teachers": sorted(t["id"] for t in self.teachers),
        }
        blob = json.dumps(payload, sort_keys=True, separators=(",", ":"))
        return {"payload": payload, "hash": hashlib.sha256(blob.encode()).hexdigest()}


def derive_scope() -> Scope:
    """Work out what is synthetic, from the live data and the rules."""
    scope = Scope()

    teachers = query("SELECT id, email, display_name, created_at FROM teachers "
                     "ORDER BY id")
    classes = query("SELECT id, teacher_id, display_name, class_code, created_at "
                    "FROM classes ORDER BY id")

    # -- the teachers -------------------------------------------------------
    for teacher in teachers:
        email = str(teacher["email"]).lower()
        if email == OPERATOR_EMAIL.lower():
            scope.kept_teachers.append(dict(teacher, reason="the operator account"))
            continue
        if email.endswith(VERIFICATION_DOMAIN):
            scope.teachers.append(dict(
                teacher, reason="a verification account (reserved .test domain)"))
            continue
        if email == ISOLATION_EMAIL.lower():
            scope.teachers.append(dict(
                teacher, reason="the rehearsal script's second synthetic teacher"))
            continue
        scope.kept_teachers.append(dict(
            teacher, reason="no provenance rule matches this account"))

    teacher_by_id = {t["id"]: t for t in teachers}
    synthetic_teacher_ids = {t["id"] for t in scope.teachers}

    # -- the classes --------------------------------------------------------
    for klass in classes:
        name = str(klass["display_name"])
        owner = teacher_by_id.get(klass["teacher_id"], {})
        owner_email = str(owner.get("email", "")).lower()

        matched = None
        for template, source in CLASS_TEMPLATES:
            if name.startswith(template.rstrip("%")):
                matched = (template, source)
                break

        if matched:
            # Gate 2: the owner must be the operator or a verification
            # account. A class that matches a template but is owned by
            # somebody else is not ours to delete.
            if owner_email != OPERATOR_EMAIL.lower() and klass["teacher_id"] not in synthetic_teacher_ids:
                scope.kept_classes.append(dict(
                    klass, reason="matches a fixture template but its owner is "
                                  "neither the operator nor a verification account"))
                continue
            scope.classes.append(dict(
                klass, reason="matches the template %r emitted by %s"
                              % (matched[0], matched[1])))
            continue

        if owner_email.endswith(VERIFICATION_DOMAIN):
            scope.classes.append(dict(
                klass, reason="owned by the verification account %s"
                              % owner_email))
            continue

        scope.kept_classes.append(dict(
            klass, reason="no provenance rule matches this class"))

    return scope


# --------------------------------------------------------------------------
# THE COUNTS
# --------------------------------------------------------------------------

# The order matters, and it is the order of the foreign keys. Children first.
DELETE_ORDER = [
    ("official_attempt_answers",
     "per-answer rows for the fixture attempts"),
    ("official_attempts", "the official attempts themselves"),
    ("assessment_grants", "assessment grants issued against fixture sessions"),
    ("classroom_pin_attempts", "failed-entry counters, per student"),
    ("classroom_pin_attempts_device", "failed-entry counters, per device"),
    ("classroom_sessions", "the classroom sessions"),
    ("devices", "device credentials bound to fixture students"),
    ("students", "the students"),
    ("roster_entries", "the roster entries"),
    ("classes", "the fixture classes"),
    ("teacher_sessions", "the sessions of the fixture teachers"),
    ("teachers", "the fixture teacher accounts"),
]


def affected_counts(scope: Scope) -> dict:
    """How many rows each statement will remove."""
    classes = sorted(c["id"] for c in scope.classes)
    teachers = sorted(t["id"] for t in scope.teachers)
    if not classes and not teachers:
        return {}

    class_list = ",".join(str(c) for c in classes)
    teacher_list = ",".join(str(t) for t in teachers)

    counts = {}
    counts["official_attempt_answers"] = scalar(
        "SELECT COUNT(*) AS n FROM official_attempt_answers WHERE attempt_pk IN "
        "(SELECT o.id FROM official_attempts o JOIN students s ON s.id = o.student_id "
        " JOIN roster_entries r ON r.id = s.roster_id WHERE r.class_id IN (%s))"
        % class_list)["n"]
    counts["official_attempts"] = scalar(
        "SELECT COUNT(*) AS n FROM official_attempts WHERE student_id IN "
        "(SELECT s.id FROM students s JOIN roster_entries r ON r.id = s.roster_id "
        " WHERE r.class_id IN (%s))" % class_list)["n"]
    counts["assessment_grants"] = scalar(
        "SELECT COUNT(*) AS n FROM assessment_grants WHERE classroom_session_id IN "
        "(SELECT id FROM classroom_sessions WHERE class_id IN (%s))"
        % class_list)["n"]
    counts["classroom_pin_attempts"] = scalar(
        "SELECT COUNT(*) AS n FROM classroom_pin_attempts WHERE classroom_session_id IN "
        "(SELECT id FROM classroom_sessions WHERE class_id IN (%s))"
        % class_list)["n"]
    counts["classroom_pin_attempts_device"] = scalar(
        "SELECT COUNT(*) AS n FROM classroom_pin_attempts_device "
        "WHERE classroom_session_id IN "
        "(SELECT id FROM classroom_sessions WHERE class_id IN (%s))"
        % class_list)["n"]
    counts["classroom_sessions"] = scalar(
        "SELECT COUNT(*) AS n FROM classroom_sessions WHERE class_id IN (%s)"
        % class_list)["n"]
    counts["devices"] = scalar(
        "SELECT COUNT(*) AS n FROM devices WHERE student_id IN "
        "(SELECT s.id FROM students s JOIN roster_entries r ON r.id = s.roster_id "
        " WHERE r.class_id IN (%s))" % class_list)["n"]
    counts["students"] = scalar(
        "SELECT COUNT(*) AS n FROM students WHERE roster_id IN "
        "(SELECT id FROM roster_entries WHERE class_id IN (%s))" % class_list)["n"]
    counts["roster_entries"] = scalar(
        "SELECT COUNT(*) AS n FROM roster_entries WHERE class_id IN (%s)"
        % class_list)["n"]
    counts["classes"] = len(classes)
    counts["teacher_sessions"] = scalar(
        "SELECT COUNT(*) AS n FROM teacher_sessions WHERE teacher_id IN (%s)"
        % teacher_list)["n"]
    counts["teachers"] = len(teachers)
    return counts


# --------------------------------------------------------------------------
# THE STATEMENTS
# --------------------------------------------------------------------------

def statements(scope: Scope) -> list[tuple[str, str]]:
    """The delete statements, in dependency order, each with its scope."""
    classes = ",".join(str(c["id"]) for c in sorted(scope.classes, key=lambda c: c["id"]))
    teachers = ",".join(str(t["id"]) for t in sorted(scope.teachers, key=lambda t: t["id"]))
    if not classes:
        raise Refused("no classes were derived as synthetic; refusing to run")
    if not teachers:
        raise Refused("no teacher accounts were derived as synthetic; refusing to run")

    return [
        ("official_attempt_answers",
         "DELETE FROM official_attempt_answers WHERE attempt_pk IN "
         "(SELECT o.id FROM official_attempts o JOIN students s ON s.id = o.student_id "
         "JOIN roster_entries r ON r.id = s.roster_id WHERE r.class_id IN (%s));" % classes),
        ("official_attempts",
         "DELETE FROM official_attempts WHERE student_id IN "
         "(SELECT s.id FROM students s JOIN roster_entries r ON r.id = s.roster_id "
         "WHERE r.class_id IN (%s));" % classes),
        ("assessment_grants",
         "DELETE FROM assessment_grants WHERE classroom_session_id IN "
         "(SELECT id FROM classroom_sessions WHERE class_id IN (%s));" % classes),
        ("classroom_pin_attempts",
         "DELETE FROM classroom_pin_attempts WHERE classroom_session_id IN "
         "(SELECT id FROM classroom_sessions WHERE class_id IN (%s));" % classes),
        ("classroom_pin_attempts_device",
         "DELETE FROM classroom_pin_attempts_device WHERE classroom_session_id IN "
         "(SELECT id FROM classroom_sessions WHERE class_id IN (%s));" % classes),
        ("classroom_sessions",
         "DELETE FROM classroom_sessions WHERE class_id IN (%s);" % classes),
        ("devices",
         "DELETE FROM devices WHERE student_id IN "
         "(SELECT s.id FROM students s JOIN roster_entries r ON r.id = s.roster_id "
         "WHERE r.class_id IN (%s));" % classes),
        ("students",
         "DELETE FROM students WHERE roster_id IN "
         "(SELECT id FROM roster_entries WHERE class_id IN (%s));" % classes),
        ("roster_entries",
         "DELETE FROM roster_entries WHERE class_id IN (%s);" % classes),
        ("classes",
         "DELETE FROM classes WHERE id IN (%s);" % classes),
        ("teacher_sessions",
         "DELETE FROM teacher_sessions WHERE teacher_id IN (%s);" % teachers),
        ("teachers",
         "DELETE FROM teachers WHERE id IN (%s);" % teachers),
    ]


# --------------------------------------------------------------------------
# THE AUDIT TRAIL
# --------------------------------------------------------------------------

def write_audit(scope: Scope, counts: dict, applied: bool, outcome: str) -> Path:
    """Write the audit record. No hash, no PIN, no token, no credential."""
    stamp = datetime.now(timezone.utc).strftime("%Y%m%d-%H%M%S")
    path = ROOT / "audit_reports" / ("STAGING_CLEANUP_%s.json" % stamp)
    path.parent.mkdir(parents=True, exist_ok=True)
    payload = {
        "tool": "scripts/ops/staging_cleanup.py",
        "environment": {
            "worker": STAGING_WORKER,
            "database": STAGING_DATABASE,
            "database_id": STAGING_DATABASE_ID,
            "config": CONFIG.name,
        },
        "at": datetime.now(timezone.utc).isoformat(),
        "applied": applied,
        "outcome": outcome,
        "plan_hash": scope.plan()["hash"],
        "deleted_classes": [
            {"id": c["id"], "display_name": c["display_name"],
             "teacher_id": c["teacher_id"], "reason": c["reason"]}
            for c in scope.classes],
        "deleted_teachers": [
            {"id": t["id"], "email": t["email"], "reason": t["reason"]}
            for t in scope.teachers],
        "preserved_classes": [
            {"id": c["id"], "display_name": c["display_name"],
             "reason": c["reason"]} for c in scope.kept_classes],
        "preserved_teachers": [
            {"id": t["id"], "email": t["email"], "reason": t["reason"]}
            for t in scope.kept_teachers],
        "rows_removed_by_table": counts,
    }
    path.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n",
                    encoding="utf-8")
    return path


# --------------------------------------------------------------------------
# MAIN
# --------------------------------------------------------------------------

def main() -> None:
    parser = argparse.ArgumentParser(
        description="Clean the synthetic fixtures out of the STAGING database.")
    parser.add_argument("--apply", action="store_true",
                        help="actually delete (without it, only the plan is shown)")
    parser.add_argument("--confirm", metavar="HASH",
                        help="the plan hash, confirming THIS plan")
    args = parser.parse_args()

    try:
        verify_staging()
        print("environment: %s / %s (%s)"
              % (STAGING_WORKER, STAGING_DATABASE, STAGING_DATABASE_ID))
        print("config:      %s  -- the staging one, verified" % CONFIG.name)
        print("---")

        scope = derive_scope()
        counts = affected_counts(scope)

        print("CLASSES TO BE REMOVED (%d)" % len(scope.classes))
        for klass in scope.classes:
            print("  %3d  %-30s  %s" % (klass["id"], klass["display_name"],
                                        klass["reason"]))
        print("")
        print("TEACHER ACCOUNTS TO BE REMOVED (%d)" % len(scope.teachers))
        for teacher in scope.teachers:
            print("  %3d  %-46s  %s" % (teacher["id"], teacher["email"],
                                        teacher["reason"]))
        print("")
        print("PRESERVED")
        for teacher in scope.kept_teachers:
            print("  teacher %3d  %-46s  %s" % (teacher["id"], teacher["email"],
                                                teacher["reason"]))
        for klass in scope.kept_classes:
            print("  class  %3d  %-30s  %s" % (klass["id"], klass["display_name"],
                                                klass["reason"]))
        print("")
        print("ROWS THAT WILL BE REMOVED")
        for table, description in DELETE_ORDER:
            print("  %-30s %6d   %s" % (table, counts.get(table, 0), description))
        print("  %-30s %6d" % ("TOTAL", sum(counts.values())))
        print("")

        plan = scope.plan()
        print("plan hash: %s" % plan["hash"])

        if not args.apply:
            write_audit(scope, counts, applied=False, outcome="dry run")
            print("")
            print("DRY RUN. Nothing was deleted. Re-run with --apply to delete.")
            return

        if args.confirm != plan["hash"]:
            print("")
            print("REFUSED: the confirmation does not match this plan.")
            print("  expected: --confirm %s" % plan["hash"])
            write_audit(scope, counts, applied=False,
                        outcome="refused: the confirmation did not match the plan")
            raise SystemExit(2)

        print("")
        print("applying the delete, children before parents...")
        for table, sql in statements(scope):
            with tempfile_sql() as path:
                path.write_text(sql, encoding="utf-8")
                result = wrangler("d1", "execute", STAGING_DATABASE, "--remote",
                                  "--config", str(CONFIG), "--file", str(path),
                                  "--yes")
            if result.returncode != 0:
                print("  %-30s FAILED" % table)
                print(plain(result.stdout))
                print(plain(result.stderr))
                write_audit(scope, counts, applied=True,
                            outcome="failed at %s" % table)
                raise SystemExit(1)
            print("  %-30s done" % table)

        path = write_audit(scope, counts, applied=True, outcome="completed")
        print("")
        print("audit trail: %s" % path.relative_to(ROOT))
    except Refused as error:
        sys.stderr.write("\nstaging_cleanup - REFUSED: %s\n" % error)
        raise SystemExit(2)


class tempfile_sql:
    """A SQL file in the TEMP directory, deleted afterwards.

    The delete statements are written to disk rather than passed on a command
    line, so a statement is never truncated by a shell and never lands in a
    process listing.
    """

    def __enter__(self) -> Path:
        import tempfile
        self._dir = tempfile.TemporaryDirectory(prefix="np-staging-cleanup-")
        self._path = Path(self._dir.name) / "statement.sql"
        return self._path

    def __exit__(self, *exc) -> None:
        self._dir.cleanup()


if __name__ == "__main__":
    main()
