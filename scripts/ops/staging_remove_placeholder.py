"""Remove a placeholder test class from the STAGING database, and nothing else.

## WHY A SEPARATE TOOL

`scripts/ops/staging_cleanup.py` removes the automated verification fixtures: the
classes and accounts the repository's own scripts created, identified by the
templates those scripts emit. This tool removes a DIFFERENT thing - a class
and its roster entries that an operator created by hand, for a device test
that has not happened yet.

The two have different provenance and different risk, so they have different
tools. Mixing them would mean one script whose scope is "whatever matched
today", and a scope that cannot be read in one glance is a scope nobody
trusts.

## THE GATES

1. **Staging, or nothing.** The configuration is checked against the
   expected staging worker name, database name AND database id. There is no
   flag that turns this off.

2. **The class must be EMPTY.** The class may have no students, no devices,
   no attempts, no classroom sessions and no assessment grants. A class with
   a learner on it is refused: that is a real class, not a placeholder.

3. **The class must be named for what it is.** Its display name has to say
   it is a test - the tool looks for "test" in it, case-insensitively. A
   class called "Grade 9 - St. Lucia" is not a placeholder whatever else is
   true of it.

4. **The roster entries must have no students.** A roster entry that has a
   learner on it is refused for the same reason.

5. **The owner is never touched.** No teacher account is deleted here, ever.

6. **A dry run is the default.** Without `--apply` nothing is sent. With
   `--apply` the plan is hashed and the operator confirms THAT hash.

7. **No wildcards.** The statements name the ids the gates produced.

## THE ORDER

`roster_entries` before `classes`, because `roster_entries.class_id` is
`ON DELETE CASCADE` and `students.roster_id` is `ON DELETE SET NULL`:
children first, so no row is orphaned by a half-applied file.

Usage:
    python scripts/ops/staging_remove_placeholder.py --class-code CLS-762FNG
    python scripts/ops/staging_remove_placeholder.py --class-code CLS-762FNG --apply
"""

from __future__ import annotations

import argparse
import hashlib
import json
import subprocess
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CLOUDFLARE = ROOT / "cloudflare"
WRANGLER = CLOUDFLARE / "node_modules" / "wrangler" / "bin" / "wrangler.js"
CONFIG = CLOUDFLARE / "wrangler.staging.toml"

STAGING_WORKER = "newtons-playground-staging"
STAGING_DATABASE = "newtons-playground-staging"
STAGING_DATABASE_ID = "6f5a961a-aad8-4e5e-ae0f-a4d86c3cc3e2"

# A placeholder class has to SAY it is one. This is a SECOND gate, and the
# weaker of the two: the strong one is that the class is EMPTY. The words
# are the vocabulary a scratch class is named with.
PLACEHOLDER_WORDS = (
    "test", "testing", "acceptance", "demo", "sample", "placeholder",
    "rehearsal", "probe", "scratch", "temporary", "tmp",
)


class Refused(Exception):
    """The operation was refused, and the reason is printed."""


def plain(text: str) -> str:
    return (text or "").encode("ascii", "replace").decode("ascii")


def verify_staging() -> None:
    if not CONFIG.is_file():
        raise Refused("no staging configuration at %s" % CONFIG)
    text = CONFIG.read_text(encoding="utf-8")
    for needle, what in [
        ('name = "%s"' % STAGING_WORKER, "the staging worker name"),
        ('database_name = "%s"' % STAGING_DATABASE, "the staging database name"),
        ('database_id = "%s"' % STAGING_DATABASE_ID, "the staging database id"),
    ]:
        if needle not in text:
            raise Refused("%s does not declare %s" % (CONFIG.name, what))


def query(sql: str) -> list[dict]:
    result = subprocess.run(
        ["node", str(WRANGLER), "d1", "execute", STAGING_DATABASE, "--remote",
         "--config", str(CONFIG), "--command", sql],
        cwd=str(CLOUDFLARE), capture_output=True, text=True, encoding="utf-8")
    if result.returncode != 0:
        raise Refused("the query failed:\n%s%s"
                      % (plain(result.stdout), plain(result.stderr)))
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


def execute(statements: list[tuple[str, str]]) -> None:
    """Run the statements, one file each, in order."""
    for table, statement in statements:
        with tempfile.TemporaryDirectory(prefix="np-remove-") as directory:
            path = Path(directory) / "statement.sql"
            path.write_text(statement, encoding="utf-8")
            result = subprocess.run(
                ["node", str(WRANGLER), "d1", "execute", STAGING_DATABASE,
                 "--remote", "--config", str(CONFIG), "--file", str(path), "--yes"],
                cwd=str(CLOUDFLARE), capture_output=True, text=True, encoding="utf-8")
            if result.returncode != 0:
                raise Refused("%s failed:\n%s%s"
                              % (table, plain(result.stdout), plain(result.stderr)))


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Remove an EMPTY placeholder class from the STAGING database.")
    parser.add_argument("--class-code", required=True,
                        help="the class code of the placeholder class")
    parser.add_argument("--apply", action="store_true",
                        help="actually delete (without it, only the plan is shown)")
    parser.add_argument("--confirm", metavar="HASH",
                        help="the plan hash, confirming THIS plan")
    args = parser.parse_args()

    verify_staging()
    print("environment: %s / %s (%s)"
          % (STAGING_WORKER, STAGING_DATABASE, STAGING_DATABASE_ID))
    print("---")

    classes = query("SELECT id, class_code, display_name, teacher_id, created_at "
                    "FROM classes WHERE class_code = '%s'"
                    % args.class_code.replace("'", "''"))
    if len(classes) != 1:
        raise Refused("expected exactly one class with the code %s, found %d"
                      % (args.class_code, len(classes)))
    klass = classes[0]
    class_id = int(klass["id"])

    # -- GATE 3: the class has to SAY it is a scratch class ------------------
    name = str(klass["display_name"]).lower()
    if not any(word in name for word in PLACEHOLDER_WORDS):
        raise Refused("the class is called %r, which does not say it is a "
                      "placeholder; this tool only removes classes named for "
                      "a test" % klass["display_name"])

    # -- GATE 2: the class has to be empty -----------------------------------
    counts = scalar(
        "SELECT (SELECT COUNT(*) FROM students s JOIN roster_entries r "
        "        ON r.id = s.roster_id WHERE r.class_id = %d) AS students, "
        "(SELECT COUNT(*) FROM devices d JOIN students s ON s.id = d.student_id "
        "        JOIN roster_entries r ON r.id = s.roster_id WHERE r.class_id = %d) "
        "        AS devices, "
        "(SELECT COUNT(*) FROM official_attempts o JOIN students s ON s.id = o.student_id "
        "        JOIN roster_entries r ON r.id = s.roster_id WHERE r.class_id = %d) "
        "        AS attempts, "
        "(SELECT COUNT(*) FROM classroom_sessions cs WHERE cs.class_id = %d) "
        "        AS sessions, "
        "(SELECT COUNT(*) FROM assessment_grants g JOIN classroom_sessions cs "
        "        ON cs.id = g.classroom_session_id WHERE cs.class_id = %d) "
        "        AS grants"
        % (class_id, class_id, class_id, class_id, class_id))
    for key in ("students", "devices", "attempts", "sessions", "grants"):
        if int(counts[key]) != 0:
            raise Refused("the class has %s %s; it is not an empty placeholder"
                          % (counts[key], key))

    entries = query("SELECT id, roster_ref, display_name, grade, section, "
                    "created_at FROM roster_entries WHERE class_id = %d "
                    "ORDER BY id" % class_id)
    for entry in entries:
        linked = scalar("SELECT COUNT(*) AS n FROM students WHERE roster_id = %d"
                        % int(entry["id"]))
        if int(linked["n"]) != 0:
            raise Refused("the roster entry %s has %s student(s) on it; it is "
                          "not a placeholder" % (entry["roster_ref"], linked["n"]))

    print("CLASS TO BE REMOVED")
    print("  id            %d" % class_id)
    print("  class code    %s" % klass["class_code"])
    print("  display name  %s" % klass["display_name"])
    print("  created       %s" % klass["created_at"])
    print("  students %s   devices %s   attempts %s   sessions %s   grants %s"
          % (counts["students"], counts["devices"], counts["attempts"],
             counts["sessions"], counts["grants"]))
    print("")
    print("ROSTER ENTRIES TO BE REMOVED (%d)" % len(entries))
    for entry in entries:
        print("  id %-4s  %-8s  %-24s  grade %-4s  section %-12s  created %s"
              % (entry["id"], entry["roster_ref"], entry["display_name"],
                 entry["grade"] or "-", entry["section"] or "-",
                 entry["created_at"]))
    print("")
    print("NOT TOUCHED")
    print("  every teacher account, including the operator")
    print("  the question bank, the migrations and the rate-limit state")
    print("  every other class, roster entry, student, device and attempt")
    print("  every existing backup")

    payload = {"class_id": class_id,
               "roster_entry_ids": sorted(int(e["id"]) for e in entries)}
    blob = json.dumps(payload, sort_keys=True, separators=(",", ":"))
    plan_hash = hashlib.sha256(blob.encode()).hexdigest()
    print("")
    print("plan hash: %s" % plan_hash)

    audit = {
        "tool": "scripts/ops/staging_remove_placeholder.py",
        "environment": {
            "worker": STAGING_WORKER,
            "database": STAGING_DATABASE,
            "database_id": STAGING_DATABASE_ID,
            "config": CONFIG.name,
        },
        "at": datetime.now(timezone.utc).isoformat(),
        "applied": False,
        "outcome": "dry run",
        "plan_hash": plan_hash,
        "class": {"id": class_id, "class_code": klass["class_code"],
                  "display_name": klass["display_name"],
                  "created_at": klass["created_at"]},
        "roster_entries": [
            {"id": int(e["id"]), "roster_ref": e["roster_ref"],
             "display_name": e["display_name"], "grade": e["grade"],
             "section": e["section"], "created_at": e["created_at"]}
            for e in entries],
    }

    if not args.apply:
        path = ROOT / "audit_reports" / "STAGING_PLACEHOLDER_REMOVAL.json"
        path.write_text(json.dumps(audit, indent=2, sort_keys=True) + "\n",
                        encoding="utf-8")
        print("")
        print("DRY RUN. Nothing was deleted.")
        return

    if args.confirm != plan_hash:
        audit["outcome"] = "refused: the confirmation did not match the plan"
        (ROOT / "audit_reports" / "STAGING_PLACEHOLDER_REMOVAL.json").write_text(
            json.dumps(audit, indent=2, sort_keys=True) + "\n", encoding="utf-8")
        print("")
        print("REFUSED: the confirmation does not match this plan.")
        print("  expected: --confirm %s" % plan_hash)
        raise SystemExit(2)

    statements = []
    if entries:
        ids = ",".join(str(int(e["id"])) for e in entries)
        statements.append(("roster_entries",
                           "DELETE FROM roster_entries WHERE id IN (%s);" % ids))
    statements.append(("classes",
                       "DELETE FROM classes WHERE id = %d;" % class_id))

    print("")
    print("applying the delete, children before parents...")
    for table, statement in statements:
        execute([(table, statement)])
        print("  %-30s done" % table)

    audit["applied"] = True
    audit["outcome"] = "completed"
    path = ROOT / "audit_reports" / "STAGING_PLACEHOLDER_REMOVAL.json"
    path.write_text(json.dumps(audit, indent=2, sort_keys=True) + "\n",
                    encoding="utf-8")
    print("")
    print("audit trail: %s" % path.relative_to(ROOT))


if __name__ == "__main__":
    try:
        main()
    except Refused as error:
        sys.stderr.write("\nstaging_remove_placeholder - REFUSED: %s\n" % error)
        raise SystemExit(2)
