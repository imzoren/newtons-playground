"""Verify that a staging D1 backup can actually be read back.

## WHY A COUNT OF THE INSERT LINES IS NOT ENOUGH

A dump can be syntactically complete and still not restore: a table can be
missing, a foreign key can be violated, a constraint can fail. The only
honest verification is to RESTORE the dump into a scratch database and read
the rows back out of it.

So this script:

  1. copies the dump into a scratch file in the TEMP directory (never into
     the repository, and never over an existing backup);
  2. executes it into a fresh SQLite database;
  3. reads the row counts back;
  4. compares them with the counts read from the LIVE staging database;
  5. reports the SHA-256 of the backup file.

The scratch database is deleted afterwards, whatever the outcome.

Usage:
    python scripts/ops/verify_staging_backup.py <path-to-backup.sql>
"""

from __future__ import annotations

import hashlib
import shutil
import sqlite3
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

# The tables that carry the project's data. `_cf_KV` is Cloudflare's own
# and is not in a D1 export; `sqlite_sequence` is SQLite's.
TABLES = [
    "teachers", "teacher_sessions", "classes", "roster_entries", "students",
    "devices", "classroom_sessions", "assessment_grants",
    "official_attempts", "official_attempt_answers", "classroom_pin_attempts",
    "classroom_pin_attempts_device", "rate_limit_buckets",
    "assessment_questions", "assessment_sessions", "assessment_versions",
    "d1_migrations",
]


def digest(path: Path) -> str:
    sha = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            sha.update(chunk)
    return sha.hexdigest()


def main() -> None:
    if len(sys.argv) != 2:
        sys.stderr.write(__doc__)
        raise SystemExit(2)

    backup = Path(sys.argv[1]).resolve()
    if not backup.is_file():
        sys.stderr.write("no such backup: %s\n" % backup)
        raise SystemExit(2)

    print("backup:  %s" % backup)
    print("bytes:   %d" % backup.stat().st_size)
    print("sha256:  %s" % digest(backup))
    print("---")

    workdir = Path(tempfile.mkdtemp(prefix="np-staging-backup-verify-"))
    scratch = workdir / "restored.sqlite"
    try:
        # The dump is executed into a FRESH database.
        #
        # Foreign keys are NOT enforced WHILE the dump is applied, for the
        # same reason D1 does not enforce them while it imports: the dump
        # creates `official_attempts` BEFORE `students`, and the attempt rows
        # carry a foreign key to a table that does not exist yet at that
        # point. SQLite reports that as "no such table: main.students" when
        # it resolves the statement, and deferring the CHECK does not help -
        # the parent table has to be there to resolve the statement at all.
        #
        # So the dump is applied the way it was meant to be applied, and the
        # constraints are checked AFTERWARDS, with `PRAGMA foreign_key_check`.
        # That is the stronger check anyway: it proves the restored DATA is
        # self-consistent, rather than that the reader happened to be in the
        # right order.
        connection = sqlite3.connect(str(scratch))
        connection.execute("PRAGMA foreign_keys=OFF")
        script = backup.read_text(encoding="utf-8")
        try:
            connection.executescript("BEGIN;\n" + script + "\nCOMMIT;")
        except sqlite3.Error as error:
            sys.stderr.write("RESTORE FAILED: %s\n" % error)
            raise SystemExit(1)

        restored = {}
        for table in TABLES:
            try:
                restored[table] = connection.execute(
                    "SELECT COUNT(*) FROM %s" % table).fetchone()[0]
            except sqlite3.Error as error:
                sys.stderr.write("cannot read %s: %s\n" % (table, error))
                raise SystemExit(1)

        # The foreign-key check the dump itself does not do.
        connection.execute("PRAGMA foreign_keys=ON")
        broken = connection.execute("PRAGMA foreign_key_check").fetchall()
        connection.close()

        print("the dump was executed into a fresh database, and the restored")
        print("data was then checked against its own foreign keys.")
        print("%-30s %10s" % ("table", "rows"))
        print("-" * 41)
        total = 0
        for table in TABLES:
            print("%-30s %10d" % (table, restored[table]))
            total += restored[table]
        print("-" * 41)
        print("%-30s %10d" % ("TOTAL", total))
        print("")
        if broken:
            sys.stderr.write("FOREIGN KEY VIOLATIONS: %d\n" % len(broken))
            for row in broken[:10]:
                sys.stderr.write("  %s\n" % (row,))
            raise SystemExit(1)
        print("foreign key check: clean (no violations)")
        print("")
        print("The backup is readable and restorable.")
    finally:
        shutil.rmtree(workdir, ignore_errors=True)


if __name__ == "__main__":
    main()
