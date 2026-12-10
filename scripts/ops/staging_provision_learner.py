"""Provision a class and a roster entry on the STAGING server, so a learner
can enrol through the installed Android app.

## WHAT THE INSTALLED BUILD ACTUALLY DOES

This is the question the tool exists to answer, so it is answered here
precisely.

The Android client makes exactly two server calls:

  - `POST /v1/enroll/link`  - class code, the learner's OWN student code,
    and that learner's PIN. This is the enrolment.
  - `POST /v1/attempts:record`  - the Progress Check write path. It carries
    the device credential and NOTHING else: no classroom PIN, no grant, no
    session. The server resolves the student from the credential and
    recomputes the score from the bank.

The link-student dialog on the phone asks for three things and the app
sends them as they are typed
(`scenes/student_picker/student_picker.gd`, `scripts/core/profiles.gd`):

    class code    the class's code
    student code  the roster entry's reference
    PIN           that roster entry's PIN

**So the app requires a roster entry that already exists.** It does not
create one. The name, grade and section the learner types on the phone's
Student Information screen are LOCAL to the phone - they are never sent to
the server at enrolment, and the server has no idea they were typed.

What the dashboard shows is the ROSTER ENTRY's name, grade and section. So
the details that appear in the dashboard are the ones provisioned here.

That is why this tool takes them as arguments and has NO defaults: the
details are the teacher's to choose, and a tool that invents them would put
a name in the dashboard that nobody chose.

## THE SERVER ALSO HAS A SELF-ENROLMENT ROUTE

`POST /v1/enroll/join` takes the LEARNER's own name, grade and section,
with the class PIN, and creates or links the roster entry from them. It is
implemented, rate-limited and covered by the Worker's own test suite.

**No shipped scene calls it.** The installed build calls `/v1/enroll/link`.
So this tool provisions the roster entry the installed build needs, rather
than inventing a registration mechanism that does not exist on the phone.

## THE CODES

The class PIN and the roster PIN are returned ONCE by the server and are
printed here, on the console, because the human has to be able to type
them into a phone. They are throwaway codes for a class that exists only
for one test. They are NOT written to the audit trail and NOT written to
any file.

Usage:
    python scripts/ops/staging_provision_learner.py \\
        --class-name "Grade 9 - St. Lucia" \\
        --learner "Ana Reyes|9|St. Lucia"

    python scripts/ops/staging_provision_learner.py \\
        --class-name "Grade 9 - St. Lucia" \\
        --learner "Ana Reyes|9|St. Lucia" \\
        --learner "Bela Ortiz|9|San Jose"
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
import urllib.error
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CLOUDFLARE = ROOT / "cloudflare"
CONFIG = CLOUDFLARE / "wrangler.staging.toml"

STAGING_WORKER = "newtons-playground-staging"
STAGING_DATABASE = "newtons-playground-staging"
STAGING_DATABASE_ID = "6f5a961a-aad8-4e5e-ae0f-a4d86c3cc3e2"
STAGING_BASE = "https://newtons-playground-staging.mondigozoren6.workers.dev"

TEACHER_EMAIL = "staging.teacher@newtons-playground.invalid"
PASSWORD_FILE = Path.home() / "keys" / "newtons-playground-staging-teacher.password.dpapi"


class Refused(Exception):
    """The operation was refused, and the reason is printed."""


def plain(text: str) -> str:
    return (text or "").encode("ascii", "replace").decode("ascii")


def verify_staging() -> None:
    """Refuse to run unless the configuration really is the staging one."""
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


def teacher_password() -> str:
    """The staging teacher's password, from the DPAPI file on this machine.

    The file is encrypted with Windows DPAPI (CurrentUser), so only this
    machine, and this user, can read it. The password is never printed,
    never written to a file and never sent anywhere but the login request.
    """
    if not PASSWORD_FILE.is_file():
        raise Refused("no password source at %s" % PASSWORD_FILE)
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
    if result.returncode != 0:
        raise Refused("the password file could not be read on this machine")
    password = result.stdout.strip()
    if not password:
        raise Refused("the password file decrypted to nothing")
    return password


def call(method: str, path: str, body=None, token: str | None = None):
    """One request to the staging Worker."""
    data = json.dumps(body).encode("utf-8") if body is not None else None
    headers = {
        "Accept": "application/json",
        # Cloudflare's bot protection bans the default urllib agent with
        # "Error 1010: Access denied" before the request ever reaches the
        # Worker, so this script has to introduce itself as the ordinary
        # client it is.
        "User-Agent": "NewtonPlayground-Operator/1.0 (+staging maintenance)",
    }
    if data is not None:
        headers["Content-Type"] = "application/json"
    if token:
        headers["Authorization"] = "Bearer %s" % token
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


def parse_learner(spec: str) -> dict:
    """One "Name|Grade|Section" into its three parts.

    The name is required. The grade and the section are optional, because
    the server allows them to be absent - but if you want them in the
    dashboard, they are what you type here.
    """
    parts = [part.strip() for part in spec.split("|")]
    name = parts[0] if parts else ""
    if not name:
        raise Refused("a learner needs a name: %r has none" % spec)
    grade = parts[1] if len(parts) > 1 else ""
    section = parts[2] if len(parts) > 2 else ""
    return {"display_name": name, "grade": grade or None,
            "section": section or None}


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Provision a class and roster entries on the STAGING server.")
    parser.add_argument("--class-name", required=True,
                        help="the class's display name, as it will appear")
    parser.add_argument("--learner", action="append", default=[], required=True,
                        metavar="NAME|GRADE|SECTION",
                        help="repeatable: a learner's name, grade and section")
    args = parser.parse_args()

    try:
        verify_staging()
        print("environment: %s / %s (%s)"
              % (STAGING_WORKER, STAGING_DATABASE, STAGING_DATABASE_ID))
        print("server:      %s" % STAGING_BASE)
        print("---")

        learners = [parse_learner(spec) for spec in args.learner]

        password = teacher_password()
        status, body = call("POST", "/v1/teacher/login",
                            {"email": TEACHER_EMAIL, "password": password})
        if status != 200:
            raise Refused("the teacher could not sign in: %s" % body)
        token = body["access_token"]
        print("signed in as %s" % body.get("teacher", {}).get("email"))

        status, created = call("POST", "/v1/classes",
                               {"display_name": args.class_name}, token=token)
        if status != 201:
            raise Refused("the class could not be created: %s" % created)
        klass = created["class"]

        entries = []
        for learner in learners:
            payload = {"display_name": learner["display_name"]}
            if learner["grade"]:
                payload["grade"] = learner["grade"]
            if learner["section"]:
                payload["section"] = learner["section"]
            status, entry = call(
                "POST", "/v1/classes/%d/roster" % klass["id"], payload, token=token)
            if status != 201:
                raise Refused("the roster entry for %r could not be created: %s"
                              % (learner["display_name"], entry))
            entries.append(entry["roster_entry"])

        print("")
        print("=" * 68)
        print("READY TO ENROL")
        print("=" * 68)
        print("  class name     %s" % klass["display_name"])
        print("  class code     %s" % klass["class_code"])
        if created.get("enrollment_pin"):
            print("  class PIN      %s   (for the server's self-enrolment"
                  " route; this build does not use it)" % created["enrollment_pin"])
        print("")
        for entry in entries:
            print("  learner        %s" % entry["display_name"])
            print("    student code  %s" % entry["roster_ref"])
            print("    PIN           %s" % entry["pin"])
            if entry.get("grade"):
                print("    grade         %s" % entry["grade"])
            if entry.get("section"):
                print("    section       %s" % entry["section"])
        print("")
        print("On the phone: class code -> student code -> PIN.")
        print("The Progress Check itself needs no PIN.")
        print("These codes are throwaway test credentials and are shown once.")

        stamp = datetime.now(timezone.utc).strftime("%Y%m%d-%H%M%S")
        audit = {
            "tool": "scripts/ops/staging_provision_learner.py",
            "environment": {
                "worker": STAGING_WORKER,
                "database": STAGING_DATABASE,
                "database_id": STAGING_DATABASE_ID,
                "server": STAGING_BASE,
            },
            "at": datetime.now(timezone.utc).isoformat(),
            "teacher": TEACHER_EMAIL,
            "class_id": klass["id"],
            "class_name": klass["display_name"],
            "class_code": klass["class_code"],
            "roster_entries": [
                {"roster_ref": e["roster_ref"], "display_name": e["display_name"],
                 "grade": e.get("grade"), "section": e.get("section")}
                for e in entries],
            "note": "the PINs are deliberately not recorded here; they are "
                    "shown once, on the console",
        }
        path = ROOT / "audit_reports" / ("STAGING_PROVISION_%s.json" % stamp)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(audit, indent=2, sort_keys=True) + "\n",
                        encoding="utf-8")
        print("")
        print("audit trail: %s" % path.relative_to(ROOT))
    except Refused as error:
        sys.stderr.write("\nstaging_provision_learner - REFUSED: %s\n" % error)
        raise SystemExit(2)


if __name__ == "__main__":
    main()
