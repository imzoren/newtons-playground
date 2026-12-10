"""Prove the STAGING pipeline works, end to end, before a physical device test.

## WHAT THIS PROVES

Three things at once, on the DEPLOYED staging Worker:

  1. **Enrolment.** A learner joins with a class code, a student code and a
     PIN - the three codes the installed Android build asks for - and the
     server issues a device credential.

  2. **Scoring, and the Session 8 rule.** An attempt is written through
     `POST /v1/attempts:record` - the PIN-free write path the installed build
     uses - with nineteen of session 8's twenty questions answered correctly
     and the twentieth, the one the project withholds from scoring, answered
     wrongly. The server must score it **19/20 = 95%**. It must NOT treat the
     withheld item as a miss, and it must NOT round 19/20 up to perfect.

  3. **The dashboard.** The teacher reads the student directory and the
     student's profile, and sees the right name, the right grade, the right
     section, the right score and the assessment history.

## WHAT IT LEAVES BEHIND

NOTHING. The verification learner, its device, its attempt, its answers and
its roster entry are removed before the script exits, so the staging
database is exactly as clean as it was before. The evidence is in the
printed output and in the screenshots, not in the database.

A SEPARATE roster entry is used for the verification, because the server
binds one live device per roster entry: enrolling the verification learner
onto the test class's own roster entry would take that entry's device slot
and the Realme would be refused.

Usage:
    python scripts/ops/staging_verify_pipeline.py --class-code <CODE> ...
"""

from __future__ import annotations

import argparse
import hashlib
import json
import subprocess
import sys
import time
import urllib.error
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CLOUDFLARE = ROOT / "cloudflare"
CONFIG = CLOUDFLARE / "wrangler.staging.toml"
STAGING_BASE = "https://newtons-playground-staging.mondigozoren6.workers.dev"

STAGING_WORKER = "newtons-playground-staging"
STAGING_DATABASE = "newtons-playground-staging"
STAGING_DATABASE_ID = "6f5a961a-aad8-4e5e-ae0f-a4d86c3cc3e2"

TEACHER_EMAIL = "staging.teacher@newtons-playground.invalid"
PASSWORD_FILE = Path.home() / "keys" / "newtons-playground-staging-teacher.password.dpapi"

# Session 8's questions and their correct options, read from the bank.
SESSION_8 = [
    ("s8q1", 3), ("s8q2", 0), ("s8q3", 1), ("s8q4", 3), ("s8q5", 3),
    ("s8q6", 3), ("s8q7", 1), ("s8q8", 1), ("s8q9", 0), ("s8q10", 2),
    ("s8q11", 0), ("s8q12", 0), ("s8q13", 3), ("s8q14", 3), ("s8q15", 1),
    ("s8q16", 3), ("s8q17", 0), ("s8q18", 2), ("s8q19", 2), ("s8q20", 2),
]
# The one item the project withholds from scoring (migration 0012).
WITHHELD = "s8q20"


class Refused(Exception):
    """The operation was refused, and the reason is printed."""


def plain(text: str) -> str:
    return (text or "").encode("ascii", "replace").decode("ascii")


def verify_staging() -> None:
    text = CONFIG.read_text(encoding="utf-8")
    for needle, what in [
        ('name = "%s"' % STAGING_WORKER, "the staging worker name"),
        ('database_name = "%s"' % STAGING_DATABASE, "the staging database name"),
        ('database_id = "%s"' % STAGING_DATABASE_ID, "the staging database id"),
    ]:
        if needle not in text:
            raise Refused("%s does not declare %s" % (CONFIG.name, what))


def teacher_password() -> str:
    script = (
        "Add-Type -AssemblyName System.Security; "
        "$b = [IO.File]::ReadAllBytes('%s'); "
        "$p = [System.Security.Cryptography.ProtectedData]::Unprotect("
        "$b, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser); "
        "[Console]::Out.Write([Text.Encoding]::UTF8.GetString($p))"
        % str(PASSWORD_FILE).replace("'", "''")
    )
    result = subprocess.run(
        ["powershell", "-NoProfile", "-NonInteractive", "-Command", script],
        capture_output=True, text=True, encoding="utf-8")
    if result.returncode != 0 or not result.stdout.strip():
        raise Refused("the password file could not be read on this machine")
    return result.stdout.strip()


def call(method: str, path: str, body=None, token=None, credential=None):
    data = json.dumps(body).encode("utf-8") if body is not None else None
    headers = {
        "Accept": "application/json",
        "User-Agent": "NewtonPlayground-Operator/1.0 (+staging maintenance)",
    }
    if data is not None:
        headers["Content-Type"] = "application/json"
    if token:
        headers["Authorization"] = "Bearer %s" % token
    if credential:
        headers["X-Device-Credential"] = credential
    request = urllib.request.Request(
        STAGING_BASE + path, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            raw = response.read().decode("utf-8")
            return response.status, (json.loads(raw) if raw.strip() else {})
    except urllib.error.HTTPError as exc:
        raw = exc.read().decode("utf-8", "replace")
        try:
            return exc.code, json.loads(raw)
        except json.JSONDecodeError:
            return exc.code, {"error": {"detail": raw[:300]}}


def sql(statement: str) -> None:
    """Run one statement against the staging database, from the cleanup tool."""
    import tempfile
    with tempfile.TemporaryDirectory(prefix="np-verify-") as directory:
        path = Path(directory) / "statement.sql"
        path.write_text(statement, encoding="utf-8")
        result = subprocess.run(
            ["node", str(CLOUDFLARE / "node_modules" / "wrangler" / "bin" / "wrangler.js"),
             "d1", "execute", STAGING_DATABASE, "--remote", "--config", str(CONFIG),
             "--file", str(path), "--yes"],
            cwd=str(CLOUDFLARE), capture_output=True, text=True, encoding="utf-8")
        if result.returncode != 0:
            raise Refused("the database statement failed:\n%s%s"
                          % (plain(result.stdout), plain(result.stderr)))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--class-code", required=True,
                        help="the class code of the class to verify against")
    parser.add_argument("--grade", default="9")
    parser.add_argument("--section", default="St. Lucia")
    parser.add_argument("--learner-name", default="Pipeline Verification Learner")
    args = parser.parse_args()

    verify_staging()
    print("environment: %s / %s" % (STAGING_WORKER, STAGING_DATABASE))
    print("server:      %s" % STAGING_BASE)
    print("---")

    password = teacher_password()
    status, body = call("POST", "/v1/teacher/login",
                        {"email": TEACHER_EMAIL, "password": password})
    if status != 200:
        raise Refused("the teacher could not sign in: %s" % body)
    token = body["access_token"]
    print("signed in as %s" % body.get("teacher", {}).get("email"))

    # -- 0. a roster entry of its own, so the test class's entry is untouched
    status, classes = call("GET", "/v1/classes", None, token=token)
    class_id = None
    for klass in classes.get("classes", []):
        if klass.get("class_code") == args.class_code:
            class_id = klass["id"]
    if class_id is None:
        raise Refused("no class with the code %s" % args.class_code)
    print("class:       %s (id %d)" % (args.class_code, class_id))

    status, entry = call("POST", "/v1/classes/%d/roster" % class_id,
                         {"display_name": args.learner_name,
                          "grade": args.grade, "section": args.section}, token=token)
    if status != 201:
        raise Refused("the verification roster entry could not be created: %s" % entry)
    entry = entry["roster_entry"]
    verification_roster_id = entry["id"]
    print("verification roster entry: %s (%s / %s / %s)"
          % (entry["roster_ref"], args.learner_name, args.grade, args.section))

    device_uid = hashlib.sha256(
        ("pipeline-verification:%d" % time.time()).encode()).hexdigest()[:32]

    student_id = None
    try:
        # -- 1. ENROLMENT, the way the installed build does it
        status, enrolled = call("POST", "/v1/enroll/link", {
            "class_code": args.class_code,
            "roster_ref": entry["roster_ref"],
            "pin": entry["pin"],
            "device_uid": device_uid,
            "app_version": "1.1",
        })
        if status != 200:
            raise Refused("enrolment was refused: %s" % enrolled)
        credential = enrolled["credential"]
        student_id = int(enrolled["student_id"])
        print("")
        print("1. ENROLMENT")
        print("   status            200")
        print("   student_id        %d" % student_id)
        print("   credential        issued (%d chars)" % len(credential))
        print("   device_uid        %s (32 hex, as the app mints it)" % device_uid)

        # -- 2. THE ATTEMPT: 19 right, and the withheld one wrong
        answers = []
        for qid, correct in SESSION_8:
            choice = correct if qid != WITHHELD else (correct + 1) % 4
            answers.append({"qid": qid, "choice": choice})
        attempt_id = "%s:s8:%d:%s" % (device_uid, int(time.time() * 1000),
                                      device_uid[:16])
        status, recorded = call("POST", "/v1/attempts:record", {
            "attempt": {
                "attempt_id": attempt_id,
                "session": 8,
                "law_id": "third",
                "app_version": "1.1",
                "client_taken_at_ms": int(time.time() * 1000),
                "device_uid": device_uid,
                "xp_earned": 40,
                "answers": answers,
            }
        }, credential=credential)
        if status not in (200, 201):
            raise Refused("the attempt was refused: %s" % recorded)
        print("")
        print("2. THE ATTEMPT (session 8, nineteen right, the withheld one wrong)")
        print("   status            %d" % status)
        print("   acknowledged      %s" % recorded.get("acknowledged"))
        print("   stored            %s" % recorded.get("stored"))
        print("   the write path returns an ACKNOWLEDGEMENT, not a score: the")
        print("   score is the server's, and it is read from the dashboard below.")

        # -- 3. THE DASHBOARD
        status, directory = call("GET", "/v1/dashboard/students", None, token=token)
        listed = [s for s in directory.get("students", [])
                  if s.get("student_id") == student_id]
        if not listed:
            raise Refused("the learner is not in the student directory")
        row = listed[0]
        status, profile = call("GET", "/v1/dashboard/students/%d" % student_id,
                                None, token=token)
        student = profile["student"]
        print("")
        print("3. THE DASHBOARD")
        print("   directory         %s / grade %s / section %s"
              % (row["student_name"], row["student_grade"], row["student_section"]))
        print("   latest score      %s%%" % row["latest_pct"])
        print("   average score     %s%%" % row["average_pct"])
        print("   history           %d result(s)" % len(student["attempts"]))
        attempt = student["attempts"][0]
        print("   the result        %s  %s/%s = %s%%  attempt %s  xp %s"
              % (attempt["session_no"], attempt["correct_count"],
                 attempt["total_count"], attempt["pct"],
                 attempt.get("attempt_number"), attempt.get("xp_earned")))
        if str(attempt["pct"]) != "95":
            raise Refused("the server scored it %s%%, not 95%%: the Session 8 "
                          "rule is not holding" % attempt["pct"])
        if str(attempt["correct_count"]) != "19" or str(attempt["total_count"]) != "20":
            raise Refused("the server scored it %s/%s, not 19/20"
                          % (attempt["correct_count"], attempt["total_count"]))
        if row["student_grade"] != args.grade:
            raise Refused("the directory shows grade %r" % row["student_grade"])
        if row["student_section"] != args.section:
            raise Refused("the directory shows section %r" % row["student_section"])
        if str(row["latest_pct"]) != "95":
            raise Refused("the directory shows %s%%, not 95%%" % row["latest_pct"])
        print("")
        print("THE PIPELINE IS WORKING ON THE DEPLOYED STAGING WORKER.")
        print("The Session 8 rule holds: 19/20 is 95%%, not perfect and not a fail.")

        with open(ROOT / "audit_reports" / "STAGING_PIPELINE_VERIFICATION.json",
                  "w", encoding="utf-8") as handle:
            json.dump({
                "at": datetime.now(timezone.utc).isoformat(),
                "server": STAGING_BASE,
                "class_code": args.class_code,
                "student_id": student_id,
                "roster_ref": entry["roster_ref"],
                "grade": row["student_grade"],
                "section": row["student_section"],
                "session_8_score": "%s/%s" % (attempt["correct_count"],
                                             attempt["total_count"]),
                "session_8_pct": attempt["pct"],
                "xp_earned": attempt.get("xp_earned"),
                "note": "the verification learner is removed by this script; "
                        "this file is the evidence",
            }, handle, indent=2, sort_keys=True)
            handle.write("\n")
    finally:
        # -- 4. REMOVE EVERYTHING THE VERIFICATION CREATED
        print("")
        print("4. REMOVING THE VERIFICATION RECORDS")
        if student_id is not None:
            sql("DELETE FROM official_attempt_answers WHERE attempt_pk IN "
                "(SELECT id FROM official_attempts WHERE student_id = %d);" % student_id)
            sql("DELETE FROM official_attempts WHERE student_id = %d;" % student_id)
            sql("DELETE FROM assessment_grants WHERE student_id = %d;" % student_id)
            sql("DELETE FROM classroom_pin_attempts WHERE student_id = %d;" % student_id)
            sql("DELETE FROM devices WHERE student_id = %d;" % student_id)
            sql("DELETE FROM students WHERE id = %d;" % student_id)
        sql("DELETE FROM roster_entries WHERE id = %d;" % verification_roster_id)
        print("   removed: the verification student, its device, its attempt,")
        print("            its answers and its roster entry.")
        print("            The test class and its own roster entry are untouched.")


if __name__ == "__main__":
    try:
        main()
    except Refused as error:
        sys.stderr.write("\nstaging_verify_pipeline - REFUSED: %s\n" % error)
        raise SystemExit(2)
