"""SQLite lifecycle, transactions, and migration running.

`BEGIN IMMEDIATE` is the important choice: it takes the write lock at the start
of the transaction, so two concurrent submissions are serialised rather than
both reading stale state. Combined with the UNIQUE constraint on attempt_id,
that is what guarantees at most one row per attempt under concurrency.
"""

from __future__ import annotations

import sqlite3
from contextlib import contextmanager
from pathlib import Path
from typing import Iterator

from . import config

SCHEMA_DIR = config.BACKEND_ROOT / "schema"
ROLLBACK_DIR = SCHEMA_DIR / "rollback"

# SQLite has no row-level security, so migration 003 is Postgres-only and is
# skipped here by name. The reason is documented in the migration itself.
_SQLITE_SKIPPED = {"003_rls_policies.sql"}

# Data backfills that cannot be expressed as portable DDL, keyed by the
# migration that introduced the column they populate.
#
# They live here rather than in the .sql files because generating an unguessable
# identifier is a Python concern: `randomblob()` is SQLite-only and
# `gen_random_bytes()` is Postgres-only, and a migration that silently ran on
# only one of them would leave the other with half-backfilled identities.
_DATA_BACKFILLS = {
    "007_server_assigned_student_uid.sql": "_backfill_server_assigned_uid",
}


def _backfill_server_assigned_uid(conn: sqlite3.Connection) -> None:
    """Give every existing student a server-assigned handle.

    Runs after the column exists. Two groups, and the distinction matters:

    - **Students.** Every row gets a fresh handle. There was no previous
      server-side value, so there is nothing to preserve.
    - **Attempts.** Only rows whose `student_id` is already set are
      re-attributed. That column was resolved server-side from a credential
      (migration 005), so the student it names is known rather than claimed -
      it is the one link in these rows that can be trusted. Rows with a NULL
      `student_id` predate credential binding entirely; their stored pseudonym
      is left exactly as it was rather than guessed at.

    An official record is never rewritten to invent an identity. Where the
    evidence does not exist, the row is left alone and stays visibly
    unattributed.
    """
    from . import identity

    for row in conn.execute(
            "SELECT id FROM students WHERE student_uid IS NULL").fetchall():
        conn.execute("UPDATE students SET student_uid = ? WHERE id = ?",
                     (identity.generate_student_uid(), row["id"]))

    conn.execute(
        "UPDATE official_attempts SET student_uid = ("
        "  SELECT s.student_uid FROM students s"
        "  WHERE s.id = official_attempts.student_id"
        ") WHERE student_id IS NOT NULL"
        "  AND EXISTS (SELECT 1 FROM students s"
        "               WHERE s.id = official_attempts.student_id"
        "               AND s.student_uid IS NOT NULL)"
        "  AND student_uid IS NOT ("
        "  SELECT s.student_uid FROM students s"
        "  WHERE s.id = official_attempts.student_id)")


def connect(path: Path | None = None) -> sqlite3.Connection:
    """Open a connection with the pragmas the design depends on.

    - foreign_keys: enforced per connection in SQLite, so it must be on or the
      attempt/answer transaction can silently diverge.
    - busy_timeout: waits for a competing writer instead of failing instantly.
    """
    # Read through config.db_path() rather than config.DB_PATH so a runtime
    # NP_DB_PATH actually takes effect for a caller that passes no path.
    target = Path(path) if path else config.db_path()
    target.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(target), timeout=30.0, isolation_level=None)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA foreign_keys = ON")
    conn.execute("PRAGMA busy_timeout = 30000")
    return conn


@contextmanager
def transaction(conn: sqlite3.Connection) -> Iterator[sqlite3.Connection]:
    """One all-or-nothing unit of work.

    Rolls back on ANY exception, including an IntegrityError from the UNIQUE
    constraint - the caller decides how to interpret that, but no partial write
    ever survives to be read by anyone.

    The rollback is tolerant of there being nothing to roll back: `executescript`
    commits as a side effect, so a statement that ran inside one has already
    ended the transaction by the time a later failure is reported. Swallowing
    "cannot rollback" here keeps the ORIGINAL error visible instead of masking it.
    """
    conn.execute("BEGIN IMMEDIATE")
    try:
        yield conn
    except BaseException:
        try:
            conn.execute("ROLLBACK")
        except sqlite3.OperationalError:
            pass
        raise
    try:
        conn.execute("COMMIT")
    except sqlite3.OperationalError:
        pass


def _split_statements(sql: str) -> list[str]:
    """Split a migration into executable statements.

    Comments are stripped BEFORE splitting on ';'. The other order round
    truncates a statement that has a semicolon inside a comment, which the
    migrations do have, and the database then reports "incomplete input" on a
    statement that never ended.
    """
    kept = [
        line for line in sql.splitlines()
        if not line.strip().startswith("--")
    ]
    body = "\n".join(kept)
    statements = []
    for chunk in body.split(";"):
        text = chunk.strip()
        if text:
            statements.append(text)
    return statements


def _apply_file(conn: sqlite3.Connection, path: Path) -> None:
    """Run a migration file's statements one at a time.

    Deliberately NOT `executescript`: that helper issues a COMMIT before it runs,
    which would silently end an enclosing transaction and make the
    all-or-nothing guarantee false exactly when it matters.
    """
    for statement in _split_statements(path.read_text(encoding="utf-8")):
        conn.execute(statement)


def up(conn: sqlite3.Connection) -> list[str]:
    """Apply every unapplied migration in order. Returns what was applied."""
    applied: list[str] = []
    conn.execute(
        "CREATE TABLE IF NOT EXISTS schema_migrations ("
        "  filename TEXT PRIMARY KEY,"
        "  applied_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ','now'))"
        ")"
    )
    already = {
        row["filename"] for row in conn.execute("SELECT filename FROM schema_migrations")
    }
    for path in sorted(SCHEMA_DIR.glob("*.sql")):
        if path.name in already:
            continue
        if path.name in _SQLITE_SKIPPED:
            applied.append(f"{path.name} (skipped: PostgreSQL-only)")
            continue
        _apply_file(conn, path)
        backfill = _DATA_BACKFILLS.get(path.name)
        if backfill is not None:
            globals()[backfill](conn)
        conn.execute("INSERT INTO schema_migrations (filename) VALUES (?)", (path.name,))
        applied.append(path.name)
    return applied


def down(conn: sqlite3.Connection) -> list[str]:
    """Roll back every applied migration, newest first."""
    rolled: list[str] = []
    conn.execute(
        "CREATE TABLE IF NOT EXISTS schema_migrations ("
        "  filename TEXT PRIMARY KEY,"
        "  applied_at TEXT"
        "  DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ','now'))"
        ")"
    )
    rows = list(
        conn.execute("SELECT filename FROM schema_migrations ORDER BY filename DESC")
    )
    for row in rows:
        name = row["filename"]
        if name in _SQLITE_SKIPPED:
            continue
        down_path = ROLLBACK_DIR / name.replace(".sql", "_down.sql")
        if not down_path.exists():
            continue
        with transaction(conn):
            _apply_file(conn, down_path)
            # A one-element tuple. Without the trailing comma this binds one
            # character per placeholder instead of the whole filename.
            conn.execute("DELETE FROM schema_migrations WHERE filename = ?", (name,))
        rolled.append(name)
    return rolled


def status(conn: sqlite3.Connection) -> list[str]:
    try:
        rows = list(
            conn.execute("SELECT filename FROM schema_migrations ORDER BY filename")
        )
    except sqlite3.OperationalError:
        return []
    return [row["filename"] for row in rows]
