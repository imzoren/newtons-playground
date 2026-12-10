"""Run a read-only SQL query against the STAGING D1 database.

## WHY THIS EXISTS

A staging query has to be obviously, verifiably a staging query - every
time, without the operator having to remember. This script:

  - refuses to run at all unless the target's database name ends in
    `-staging` and the configuration is `wrangler.staging.toml`;
  - prints the target (database name, database id, worker name) before the
    query runs, so the transcript shows what was asked of;
  - is read-only: it runs `SELECT` statements only, and refuses anything
    that is not one.

It prints the rows as JSON, so the caller can read them without parsing
wrangler's own output format.

Usage:
    python scripts/ops/staging_query.py "SELECT ... "
    python scripts/ops/staging_query.py --file query.sql
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CLOUDFLARE = ROOT / "cloudflare"
WRANGLER = CLOUDFLARE / "node_modules" / "wrangler" / "bin" / "wrangler.js"
CONFIG = CLOUDFLARE / "wrangler.staging.toml"

# The staging database, by name and by id. Both are stated here so a
# mismatch against the configuration is caught before anything is sent.
STAGING_DB = "newtons-playground-staging"
STAGING_DB_ID = "6f5a961a-aad8-4e5e-ae0f-a4d86c3cc3e2"
STAGING_WORKER = "newtons-playground-staging"


def refuse(message: str) -> None:
    sys.stderr.write("staging_query - REFUSED: %s\n" % message)
    raise SystemExit(2)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("sql", nargs="?", help="a SELECT statement")
    parser.add_argument("--file", help="a file holding a SELECT statement")
    args = parser.parse_args()

    sql = args.sql
    if args.file:
        sql = (ROOT / args.file).read_text(encoding="utf-8")
    if not sql or not sql.strip():
        refuse("no statement was given")

    # The statement must be a read. This is the guard that makes the script
    # safe to hand to someone who has not read this file.
    head = sql.strip().split(None, 1)[0].lower()
    if head not in ("select", "with"):
        refuse("only SELECT (or WITH ... SELECT) statements may be run here, "
               "not %r" % head)
    lowered = sql.lower()
    for forbidden in ("insert ", "update ", "delete ", "drop ", "alter ",
                      "replace ", "create ", "update or", "pragma "):
        if forbidden in lowered:
            refuse("the statement contains %r, which is not a read" % forbidden.strip())

    # The configuration must be the staging one, and it must name the
    # staging database and the staging id. A configuration that says
    # otherwise is not the configuration this script was written for.
    config_text = CONFIG.read_text(encoding="utf-8")
    if 'name = "%s"' % STAGING_WORKER not in config_text:
        refuse("%s does not declare the staging worker" % CONFIG.name)
    if 'database_name = "%s"' % STAGING_DB not in config_text:
        refuse("%s does not declare the staging database" % CONFIG.name)
    if 'database_id = "%s"' % STAGING_DB_ID not in config_text:
        refuse("%s does not declare the staging database id" % CONFIG.name)

    print("target: database=%s  id=%s  worker=%s  config=%s"
          % (STAGING_DB, STAGING_DB_ID, STAGING_WORKER, CONFIG.name))
    print("mode:   READ ONLY (remote)")
    print("---")

    result = subprocess.run(
        ["node", str(WRANGLER), "d1", "execute", STAGING_DB, "--remote",
         "--config", str(CONFIG), "--command", sql],
        cwd=str(CLOUDFLARE), capture_output=True, text=True, encoding="utf-8")
    if result.returncode != 0:
        sys.stderr.write(result.stdout or "")
        sys.stderr.write(result.stderr or "")
        raise SystemExit("staging_query - the query failed")

    # Wrangler prints a banner before its JSON, so the payload is found
    # rather than assumed: the JSON starts at the first line that is exactly
    # an opening bracket.
    stdout = result.stdout
    start = stdout.find("\n[")
    if start < 0:
        sys.stderr.write(stdout)
        raise SystemExit("staging_query - the output held no JSON payload")
    payload = json.loads(stdout[start + 1:])
    rows = []
    for batch in payload:
        if not batch.get("success"):
            sys.stderr.write(stdout)
            raise SystemExit("staging_query - the query was refused")
        rows.extend(batch.get("results") or [])

    if not rows:
        print("(no rows)")
        return
    columns = list(rows[0].keys())
    widths = [max(len(c), *(len(str(r.get(c, ""))) for r in rows)) for c in columns]
    print(" | ".join(c.ljust(w) for c, w in zip(columns, widths)))
    print("-+-".join("-" * w for w in widths))
    for row in rows:
        print(" | ".join(str(row.get(c, "")).ljust(w)
                         for c, w in zip(columns, widths)))
    print("---")
    print("%d row(s)" % len(rows))


if __name__ == "__main__":
    main()
