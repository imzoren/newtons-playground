"""Small local maintenance commands.

These exist so the setup guide can quote one short command per step instead of
telling a reader to remember Python import paths.

    python -m backend.tools init_db      apply the migrations
    python -m backend.tools down_db      roll them back
    python -m backend.tools seed_db      load the bank from data/questions.json
    python -m backend.tools reset_db     rollback, migrate, seed
    python -m backend.tools check_db     print what is currently in the database
    python -m backend.tools create_teacher   create one teacher, on NP_DB_PATH
"""

from __future__ import annotations

import sqlite3

from .app import config, db, errors, seed


def _open() -> sqlite3.Connection:
    return db.connect()


def init_db() -> int:
    conn = _open()
    try:
        applied = db.up(conn)
        if applied:
            for name in applied:
                print("applied  %s" % name)
        else:
            print("already up to date")
        return 0
    finally:
        conn.close()


def down_db() -> int:
    conn = _open()
    try:
        rolled = db.down(conn)
        if rolled:
            for name in rolled:
                print("rolled back  %s" % name)
        else:
            print("nothing to roll back")
        return 0
    finally:
        conn.close()


def seed_db() -> int:
    conn = _open()
    try:
        summary = seed.load_into(conn)
        print("bank version : %s" % summary["version"])
        print("questions    : %d" % summary["questions"])
        print("sessions     : %s" % summary["sessions"])
        print("already loaded: %s" % summary["already_loaded"])
        return 0
    except seed.BankDiscrepancy as exc:
        print("BANK DISCREPANCY: %s" % exc)
        return 2
    finally:
        conn.close()


def reset_db() -> int:
    down_db()
    init_db()
    return seed_db()


def check_db() -> int:
    conn = _open()
    try:
        print("database : %s" % config.DB_PATH)
        print("migrations:")
        for name in db.status(conn):
            print("  %s" % name)
        # Phase 1's tables are listed too, so `check_db` answers "what does this
        # deployment actually have?" rather than stopping at the attempts. The
        # handlers all tolerate a missing table, so this also works against a
        # database migrated before 006.
        for table in ("assessment_versions", "assessment_questions",
                      "official_attempts", "official_attempt_answers",
                      "teachers", "classes", "roster_entries", "students",
                      "devices", "classroom_sessions", "assessment_grants",
                      "classroom_pin_attempts"):
            try:
                count = conn.execute(
                    "SELECT COUNT(*) AS n FROM %s" % table).fetchone()["n"]
                print("%-26s %d rows" % (table, count))
            except sqlite3.OperationalError:
                print("%-26s (table not created)" % table)
        return 0
    finally:
        conn.close()


def create_teacher() -> int:
    """Create one teacher account, from the console, on the configured database.

    THE SUPPORTED WAY TO PROVISION THE FIRST TEACHER.

    `POST /v1/teacher/register` is closed by default now (an unauthenticated
    route that mints an account is disqualifying on a public endpoint), which
    leaves a deployment needing exactly one legitimate way in. This is it: a
    local command, over SSH or on the console, against whatever `NP_DB_PATH`
    names - so it never opens the public route to do it.

    The password is read with `getpass`, which does not echo. It is not printed,
    not logged, and not stored in the shell history of a command line - passing
    it as an argument would put it in `ps` and in the transcript of whoever ran
    it. The account row holds only its PBKDF2 hash.

    The database it touches is `NP_DB_PATH`, so the operator points it at the
    production file explicitly. It refuses rather than guessing if that is not
    set, because the default is the DEVELOPMENT database and a bootstrap
    command silently pointed at the wrong file is how the wrong database gets a
    real teacher's credentials in it.
    """
    import getpass
    import os

    from .app import directory as directory_mod

    target = os.environ.get("NP_DB_PATH")
    if not target:
        print("refusing to guess a database.")
        print("Set NP_DB_PATH to the database this teacher belongs in, e.g.")
        print('  $env:NP_DB_PATH = "/var/lib/newton/newton.db"   # PowerShell')
        print('  export NP_DB_PATH=/var/lib/newton/newton.db    # bash')
        return 2

    email = input("teacher email: ").strip()
    display_name = input("display name: ").strip()
    password = getpass.getpass("password (not echoed): ")
    confirm = getpass.getpass("password again: ")
    if password != confirm:
        print("the two passwords did not match; no account was created.")
        return 2

    conn = _open()
    try:
        teacher = directory_mod.Directory(conn).create_teacher(
            email, display_name, password)
        # Only the non-secret fields. Never the password, never a hash.
        print("created teacher id %s (%s)"
              % (teacher.get("id"), teacher.get("email")))
        print("They can now sign in at the dashboard.")
        return 0
    except errors.ApiError as exc:
        # ApiError details are written to be safe to show a caller, and this is
        # the operator rather than a stranger, so the reason is useful here.
        print("not created: %s" % (exc.detail or exc.code))
        return 2
    finally:
        conn.close()


COMMANDS = {
    "init_db": init_db,
    "down_db": down_db,
    "seed_db": seed_db,
    "reset_db": reset_db,
    "check_db": check_db,
    "create_teacher": create_teacher,
}


def main(argv: list[str] | None = None) -> int:
    import sys

    args = list(sys.argv[1:] if argv is None else argv)
    if not args:
        print(__doc__)
        return 0
    command = args[0]
    handler = COMMANDS.get(command)
    if handler is None:
        print("unknown command: %s" % command)
        print(__doc__)
        return 2
    return handler()


if __name__ == "__main__":
    raise SystemExit(main())
