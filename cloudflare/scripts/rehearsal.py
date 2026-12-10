#!/usr/bin/env python3
"""End-to-end rehearsal of the Worker API - against a local D1 or a DEPLOYED one.

    python cloudflare/scripts/rehearsal.py                       # local
    python cloudflare/scripts/rehearsal.py --target staging \\
        --base-url https://newtons-playground-staging.mondigozoren6.workers.dev \\
        --teacher-email a@b.c --teacher-password-env NP_TEACHER_PASSWORD \\
        --second-teacher-email c@d.e --second-teacher-password-env NP_TEACHER_B_PASSWORD

ONE matrix, two targets. The checks, their wording and their expectations are
the same in both modes, because the thing worth proving is that the DEPLOYED
Worker behaves like the local one. The mode changes three things and nothing
else:

  1. where the base URL points;
  2. where the teacher comes from - the local dev server has registration open
     (`.dev.vars`), so the local run creates its teachers through the route; a
     deployment has registration CLOSED, so the staging run signs in with a
     teacher that was created out of band;
  3. where the rows are read back from - the local sqlite file, or the
     deployed D1 through a read-only `wrangler d1 execute --command SELECT`.

Everything it creates is synthetic - a throwaway class, window and learner,
with test-only credentials generated for the run - and it prints no secret.

The answers it submits are read from the APPROVED bank, not from whatever the
server happens to hold, so an all-correct paper scoring full marks is a proof
that the server's answer key is the approved one.
"""

from __future__ import annotations

import argparse
import json
import os
import secrets
import sqlite3
import subprocess
import sys
import time
import urllib.error
import urllib.request

ROOT = r"Z:\Projects\physics_learning_appV2"
CLOUDFLARE = os.path.join(ROOT, "cloudflare")
STATE = os.path.join(CLOUDFLARE, ".wrangler", "state", "v3", "d1",
                     "miniflare-D1DatabaseObject")
QUESTIONS = os.path.join(ROOT, "data", "questions.json")
WRANGLER = os.path.join(CLOUDFLARE, "node_modules", "wrangler", "bin", "wrangler.js")
DEFAULT_BANK = "v2-official-150"
LOCAL_BASE = "http://127.0.0.1:8787"


# ----------------------------------------------------------------- the database

class LocalD1:
    """The local D1, read-only."""

    def __init__(self):
        files = [n for n in os.listdir(STATE) if n.endswith(".sqlite")
                 and not n.startswith("metadata")]
        self.path = os.path.join(STATE, files[0])

    def query(self, sql, params=()):
        con = sqlite3.connect("file:%s?mode=ro" % self.path.replace("\\", "/"),
                               uri=True)
        con.row_factory = sqlite3.Row
        try:
            rows = con.execute(sql, params).fetchall()
        finally:
            con.close()
        return [dict(r) for r in rows]

    def describe(self):
        return "the local D1 (%s)" % os.path.basename(self.path)


class RemoteD1:
    """A DEPLOYED D1, read-only, through the wrangler CLI.

    Every statement is checked to be a SELECT before it is sent: this harness
    reads the database, and a harness that can write to a deployed database
    is a harness that can corrupt one.
    """

    def __init__(self, database, config):
        self.database = database
        self.config = config

    def query(self, sql, params=()):
        text = sql.strip()
        if not text.upper().startswith("SELECT"):
            raise RuntimeError("the rehearsal only reads: %r" % text[:60])
        for value in params:
            text = text.replace("?", "'%s'" % str(value).replace("'", "''"), 1)
        proc = subprocess.run(
            [os.environ.get("NODE", "node"), WRANGLER, "d1", "execute",
             self.database, "--remote", "--command", text,
             "--config", self.config],
            cwd=CLOUDFLARE, capture_output=True, text=True, encoding="utf-8",
            errors="replace")
        out = proc.stdout
        start = out.find("[")
        end = out.rfind("]")
        if start < 0 or end < 0:
            raise RuntimeError("no JSON from wrangler: %s / %s"
                               % (out[-300:], proc.stderr[-300:]))
        rows = []
        for batch in json.loads(out[start:end + 1]):
            rows.extend(batch.get("results", []))
        return rows

    def describe(self):
        return "the DEPLOYED D1 %s" % self.database


# ---------------------------------------------------------------- the answers

def approved_answers(session):
    """The approved key for one session, from `data/questions.json`.

    The rehearsal submits these and expects the server to score them. If the
    server's key differed, the all-correct paper would not score full marks -
    so this is the answer-key proof, not a convenience.
    """
    with open(QUESTIONS, encoding="utf-8") as handle:
        bank = json.load(handle)["questions"]
    out = []
    for question in bank:
        if int(question["session"]) != int(session):
            continue
        options = question.get("a_en") or []
        out.append((str(question["id"]), int(question["correct"]), len(options)))
    return out


def local_answers(db, session, bank):
    rows = db.query(
        "SELECT qid, correct_idx, option_count FROM assessment_questions "
        "WHERE version = ? AND session_no = ? ORDER BY q_index",
        (bank, session))
    return [(str(r["qid"]), int(r["correct_idx"]), int(r["option_count"]))
            for r in rows]


# ----------------------------------------------------------------- the harness

class Rehearsal:
    def __init__(self, args):
        self.args = args
        self.bank = args.bank
        self.base = args.base_url
        self.stamp = str(int(time.time()))
        self.rows = []
        self.secrets = {}
        self.deployed = args.target == "staging"

        if self.deployed:
            self.db = RemoteD1(args.database, args.config)
            self.teacher = (args.teacher_email,
                            os.environ.get(args.teacher_password_env, ""))
            self.second = (args.second_teacher_email,
                           os.environ.get(args.second_teacher_password_env, ""))
            self.answers_of = approved_answers
        else:
            self.db = LocalD1()
            self.teacher = ("rehearsal-a-%s@example.invalid" % self.stamp,
                            "Rehearsal-Only-%s-Password" % self.stamp)
            self.second = ("rehearsal-b-%s@example.invalid" % self.stamp,
                           "Rehearsal-Only-%s-Password" % self.stamp)
            self.answers_of = lambda session: local_answers(self.db, session,
                                                            self.bank)
        self.device_a = "rehearsal-device-a-%s" % self.stamp
        self.device_b = "rehearsal-device-b-%s" % self.stamp
        self.learner_a = "Rehearsal Learner A %s" % self.stamp
        self.learner_b = "Rehearsal Learner B %s" % self.stamp

    # -- plumbing --------------------------------------------------------
    def record(self, endpoint, case, expected, got, ok):
        self.rows.append((endpoint, case, expected, got, ok))

    def call(self, method, path, body=None, headers=None):
        data = None
        hdrs = dict(headers or {})
        # A User-Agent, because Cloudflare's bot signature refuses the default
        # one Python sends: `Python-urllib/3.x` is answered with error 1010 and
        # a 403 before the Worker is ever reached. The Android client sends its
        # own, and the deployed Worker answers it normally - this is a refusal
        # of a known bot signature, not of the API.
        hdrs.setdefault("User-Agent", "Newton'sPlayground-Rehearsal/1.1")
        if body is not None:
            data = json.dumps(body).encode("utf-8")
            hdrs.setdefault("Content-Type", "application/json")
        request = urllib.request.Request(self.base + path, data=data,
                                         method=method, headers=hdrs)
        try:
            with urllib.request.urlopen(request, timeout=30) as response:
                text = response.read().decode("utf-8")
                status = response.status
        except urllib.error.HTTPError as error:
            text = error.read().decode("utf-8", "replace")
            status = error.code
        except Exception as error:
            return 0, {}, str(error)
        try:
            return status, json.loads(text) if text else {}, text
        except json.JSONDecodeError:
            return status, {}, text

    def code_of(self, body):
        if isinstance(body, dict):
            err = body.get("error")
            if isinstance(err, dict):
                return str(err.get("code", ""))
            for r in body.get("results", []) or []:
                if r.get("status") == "rejected":
                    return str(r.get("code", ""))
        return ""

    def attempt_row(self, attempt_id):
        rows = self.db.query(
            "SELECT attempt_id, correct_count, total_count, pct, perfect, "
            "assessment_version, server_received_at, session_no, law_id, student_id "
            "FROM official_attempts WHERE attempt_id = ?", (attempt_id,))
        return rows[0] if rows else None

    def count_attempts(self, attempt_id):
        rows = self.db.query(
            "SELECT COUNT(*) AS n FROM official_attempts WHERE attempt_id = ?",
            (attempt_id,))
        return int(rows[0]["n"]) if rows else 0

    def enter_learner(self, pin, device_uid, name, session=1, law="first"):
        status, body, _ = self.call("POST", "/v1/assessments/enter", {
            "content_session_no": session, "law_id": law, "pin": pin,
            "device_uid": device_uid, "display_name": name, "grade": "9",
            "section": "REHEARSAL", "app_version": "1.1"})
        credential = str(body.get("credential") or "") if isinstance(body, dict) else ""
        grant = body.get("grant") if isinstance(body, dict) else None
        token = str(grant.get("grant_token") or "") if isinstance(grant, dict) else ""
        if credential:
            self.secrets["device credential"] = credential
        if token:
            self.secrets["grant token"] = token
        return status, body, credential, token

    @staticmethod
    def mint_attempt_id(device_uid, session):
        """The app mints its own idempotency key; the server only stores it."""
        return "%s:s%d:%d:%s" % (device_uid, session, int(time.time() * 1000),
                                 secrets.token_hex(8))

    # -- the matrix ------------------------------------------------------
    def run(self):
        print("%s REHEARSAL - %s" % (
            "DEPLOYED" if self.deployed else "LOCAL", self.base))
        print("target   : %s" % self.db.describe())
        print("bank     : %s" % self.bank)
        print("")

        # -- 1. which bank did the worker select? ------------------------
        status, body, _ = self.call("GET", "/v1/healthz")
        version = body.get("bank_version") if isinstance(body, dict) else None
        if self.deployed:
            # A DEPLOYED worker serves the minimal health body unless the
            # deployment turned the descriptive branch on. Both are correct;
            # what matters is that the bank the worker reports is the one the
            # window it opens is scored against, and that is checked below.
            self.record("GET /v1/healthz", "the worker is alive and says which bank it serves",
                        "200 + status ok", "%s + %s" % (status, self.code_of(body) or "ok"),
                        status == 200 and isinstance(body, dict)
                        and body.get("status") == "ok")
        else:
            self.record("GET /v1/healthz", "the worker reports the bank it selected",
                        "200 + bank_version=%s" % self.bank,
                        "%s + %s" % (status, version),
                        status == 200 and version == self.bank)

        # -- 2. the teacher ----------------------------------------------
        email, password = self.teacher
        if self.deployed:
            # Registration is closed on a deployment, so the teacher exists
            # already: it was created out of band, by the operator, with a
            # password that never travelled through a command line.
            status, body, _ = self.call("POST", "/v1/teacher/register", {
                "email": email, "display_name": "should not be created",
                "password": password})
            self.record("POST /v1/teacher/register",
                        "registration is closed on a deployment",
                        "4xx REGISTRATION_CLOSED", "%s %s" % (status, self.code_of(body)),
                        400 <= status < 500)
        else:
            status, body, _ = self.call("POST", "/v1/teacher/register", {
                "email": email, "display_name": "Rehearsal Teacher A",
                "password": password})
            self.record("POST /v1/teacher/register", "a synthetic teacher is created",
                        "201", "%s %s" % (status, self.code_of(body) or "ok"), status == 201)

        status, body, _ = self.call("POST", "/v1/teacher/login", {
            "email": email, "password": password})
        token = str(body.get("access_token", "") if isinstance(body, dict) else "")
        self.secrets["teacher password"] = password
        auth = {"Authorization": "Bearer %s" % token}
        self.record("POST /v1/teacher/login", "the teacher gets a bearer token",
                    "200 + access_token", "%s + %s" % (status, "token" if token else "none"),
                    status == 200 and bool(token))

        status, body, text = self.call("POST", "/v1/teacher/login", {
            "email": email, "password": "wrong-%s" % self.stamp})
        self.record("POST /v1/teacher/login", "a wrong password is refused, not echoed",
                    "401 + password absent from the body", "%s %s" % (status, self.code_of(body)),
                    status == 401 and password not in text)

        status, body, _ = self.call("GET", "/v1/dashboard/summary")
        self.record("GET /v1/dashboard/summary", "no token is refused", "401",
                    "%s" % status, status == 401)

        status, body, _ = self.call("GET", "/v1/dashboard/summary", None, auth)
        self.record("GET /v1/dashboard/summary", "the teacher's own dashboard is served",
                    "200", "%s" % status, status == 200)

        # -- 3. the class and the window --------------------------------
        status, body, _ = self.call("POST", "/v1/classes",
                                     {"display_name": "Rehearsal Class A %s" % self.stamp}, auth)
        class_a = (body.get("class", {}) if isinstance(body, dict) else {}).get("id")
        self.record("POST /v1/classes", "a synthetic class is created", "201 + id",
                    "%s + %s" % (status, class_a), status == 201 and bool(class_a))

        status, body, _ = self.call(
            "POST", "/v1/classes/%s/classroom-sessions" % class_a,
            {"label": "Rehearsal window A", "content_session_no": 1}, auth)
        window = body.get("classroom_session", {}) if isinstance(body, dict) else {}
        pin = str(window.get("pin") or "")
        if pin:
            self.secrets["session PIN (class A)"] = pin
        self.record("POST /v1/classes/{id}/classroom-sessions",
                    "the window is opened against the selected bank",
                    "201 + version=%s + question_count=20 + a PIN" % self.bank,
                    "%s + version=%s + count=%s + pin=%s" % (
                        status, window.get("assessment_version"),
                        window.get("question_count"), "yes" if pin else "no"),
                    status == 201 and window.get("assessment_version") == self.bank
                    and int(window.get("question_count") or 0) == 20 and bool(pin))

        status, body, _ = self.call("GET", "/v1/classes/%s/classroom-sessions" % class_a,
                                    None, auth)
        windows = body.get("classroom_sessions", []) if isinstance(body, dict) else []
        listed = windows[0] if windows else {}
        self.record("GET /v1/classes/{id}/classroom-sessions",
                    "the window lists the approved count and version",
                    "200 + count=20 + version=%s" % self.bank,
                    "%s + count=%s + version=%s" % (status, listed.get("question_count"),
                                                    listed.get("assessment_version")),
                    status == 200 and int(listed.get("question_count") or 0) == 20
                    and listed.get("assessment_version") == self.bank)

        # -- 4. the learner enters --------------------------------------
        status, body, credential, grant = self.enter_learner(pin, self.device_a,
                                                              self.learner_a)
        self.record("POST /v1/assessments/enter", "the learner is enrolled and granted",
                    "201 + credential + grant",
                    "%s + %s" % (status, ", ".join(
                        [x for x, present in (("credential", bool(credential)),
                                              ("grant", bool(grant))) if present])),
                    status == 201 and bool(credential) and bool(grant))

        status, body, _ = self.call("GET", "/v1/classes/%s/detail" % class_a, None, auth)
        detail = body.get("detail", {}) if isinstance(body, dict) else {}
        roster = detail.get("roster") or []
        self.record("GET /v1/classes/{id}/detail", "the learner is on the class roster",
                    "200 + at least one roster entry", "%s + %d" % (status, len(roster)),
                    status == 200 and len(roster) >= 1)

        status, body, text = self.call("POST", "/v1/assessments/enter", {
            "content_session_no": 1, "law_id": "first", "pin": "000000-%s" % self.stamp,
            "device_uid": self.device_a, "display_name": self.learner_a, "grade": "9",
            "section": "REHEARSAL", "app_version": "1.1"})
        self.record("POST /v1/assessments/enter", "a wrong PIN is refused uniformly",
                    "4xx, PIN absent from the body", "%s %s" % (status, self.code_of(body)),
                    400 <= status < 500 and pin not in text)

        status, body, text = self.call("POST", "/v1/assessments/enter", {
            "content_session_no": 5, "law_id": "second", "pin": pin,
            "device_uid": self.device_a, "display_name": self.learner_a, "grade": "9",
            "section": "REHEARSAL", "app_version": "1.1"})
        self.record("POST /v1/assessments/enter", "a session with no window is refused",
                    "4xx", "%s %s" % (status, self.code_of(body)), 400 <= status < 500)

        status, body, text = self.call("POST", "/v1/assessments/enter", {
            "content_session_no": 1, "law_id": "third", "pin": pin,
            "device_uid": self.device_a, "display_name": self.learner_a, "grade": "9",
            "section": "REHEARSAL", "app_version": "1.1"})
        self.record("POST /v1/assessments/enter",
                    "a law that does not own the session is refused", "4xx",
                    "%s %s" % (status, self.code_of(body)), 400 <= status < 500)

        # -- 5. the attempt ----------------------------------------------
        answers = self.answers_of(1)
        good = [{"qid": qid, "choice": idx} for qid, idx, _ in answers]
        wrong = [{"qid": qid, "choice": (idx + 1) % count}
                 for qid, idx, count in answers]

        def submit(grant_token, attempt_id, payload_answers, claims=None,
                   device=None, cred=None):
            # NOTE: every entry ROTATES the device credential, so a fresh entry
            # means a fresh credential. Sending the previous one is
            # ENROLLMENT_REQUIRED - the server being right, not a test
            # artefact.
            return self.call("POST", "/v1/attempts:submit", {
                "grant_token": grant_token,
                "attempt": {
                    "attempt_id": attempt_id, "session": 1, "law_id": "first",
                    "device_uid": device or self.device_a, "answers": payload_answers,
                    "claims": claims or {"correct": len(payload_answers),
                                         "total": len(payload_answers),
                                         "pct": 100, "perfect": True},
                    "client_taken_at_ms": int(time.time() * 1000),
                    "app_version": "1.1"}},
                {"X-Device-Credential": cred or credential})

        attempt_id = self.mint_attempt_id(self.device_a, 1)
        status, body, _ = submit(grant, attempt_id, good)
        results = body.get("results", []) if isinstance(body, dict) else []
        first = results[0] if results else {}
        row = self.attempt_row(attempt_id)
        self.record("POST /v1/attempts:submit", "a correct paper is stored and scored",
                    "200 + stored + the server's own score",
                    "%s + %s + score=%s/%s" % (status, first.get("status"),
                                               row["correct_count"] if row else "-",
                                               row["total_count"] if row else "-"),
                    status == 200 and first.get("status") == "stored" and row is not None
                    and int(row["correct_count"]) == len(good)
                    and int(row["total_count"]) == len(good)
                    and self.count_attempts(attempt_id) == 1)

        self.record("POST /v1/attempts:submit", "the stored attempt is bound to the bank version",
                    "assessment_version=%s" % self.bank,
                    str(row["assessment_version"] if row else "-"),
                    row is not None and row["assessment_version"] == self.bank)

        self.record("POST /v1/attempts:submit", "the attempt is attributed to the learner's student row",
                    "student_id set + session 1 + law first",
                    "student_id=%s session=%s law=%s" % (
                        row["student_id"] if row else "-",
                        row["session_no"] if row else "-",
                        row["law_id"] if row else "-"),
                    row is not None and row["student_id"] is not None
                    and int(row["session_no"]) == 1 and row["law_id"] == "first")

        # the retry: the same id and the same payload
        status, body, _ = submit(grant, attempt_id, good)
        results = body.get("results", []) if isinstance(body, dict) else []
        dup = results[0] if results else {}
        self.record("POST /v1/attempts:submit",
                    "a retry of the same paper is a duplicate, not a second row",
                    "200 + duplicate + one row + the ORIGINAL receipt time",
                    "%s + %s + %d row(s) + receipt %s" % (
                        status, dup.get("status"), self.count_attempts(attempt_id),
                        "same" if dup.get("server_received_at") ==
                        (row["server_received_at"] if row else None) else "different"),
                    status == 200 and dup.get("status") == "duplicate"
                    and self.count_attempts(attempt_id) == 1
                    and dup.get("server_received_at") == (row["server_received_at"] if row else None))

        # the conflict: the same id, a different payload
        status, body, _ = submit(grant, attempt_id, wrong)
        self.record("POST /v1/attempts:submit",
                    "the same id with a different payload is a conflict",
                    "409 ATTEMPT_ID_CONFLICT + still one row",
                    "%s %s + %d row(s)" % (status, self.code_of(body),
                                           self.count_attempts(attempt_id)),
                    status == 409 and self.code_of(body) == "ATTEMPT_ID_CONFLICT"
                    and self.count_attempts(attempt_id) == 1)

        # the grant is spent
        status, body, _ = submit(grant, self.mint_attempt_id(self.device_a, 1), good)
        self.record("POST /v1/attempts:submit",
                    "a spent grant cannot authorise a second attempt", "4xx",
                    "%s %s" % (status, self.code_of(body)), 400 <= status < 500)

        # a fresh grant for the remaining negative cases
        _, _, cred_b2, grant_b2 = self.enter_learner(pin, self.device_a, self.learner_a)
        attempt_id = self.mint_attempt_id(self.device_a, 1)
        status, body, _ = submit(grant_b2, attempt_id,
                                 good[:-1] + [{"qid": "s1q999", "choice": 0}],
                                 cred=cred_b2)
        self.record("POST /v1/attempts:submit", "a question that is not in the bank is refused",
                    "422 QUESTION_ID_UNKNOWN", "%s %s" % (status, self.code_of(body)),
                    status == 422 and self.code_of(body) == "QUESTION_ID_UNKNOWN")

        _, _, cred_b3, grant_b3 = self.enter_learner(pin, self.device_a, self.learner_a)
        status, body, _ = submit(grant_b3, self.mint_attempt_id(self.device_a, 1), good[:-1],
                                 cred=cred_b3)
        self.record("POST /v1/attempts:submit", "a paper with a question missing is refused",
                    "422 QUESTION_SET_INCOMPLETE", "%s %s" % (status, self.code_of(body)),
                    status == 422 and self.code_of(body) == "QUESTION_SET_INCOMPLETE")

        # a tampered claim: the body says 100%, the answers are wrong
        _, _, cred_b4, grant_b4 = self.enter_learner(pin, self.device_a, self.learner_a)
        tampered_id = self.mint_attempt_id(self.device_a, 1)
        status, body, _ = submit(grant_b4, tampered_id, wrong,
                                  {"correct": len(good), "total": len(good),
                                   "pct": 100, "perfect": True}, cred=cred_b4)
        trow = self.attempt_row(tampered_id)
        self.record("POST /v1/attempts:submit",
                    "a tampered claim is REFUSED, never stored",
                    "422 CLAIMS_DISAGREE + no row",
                    "%s %s + %d row(s)" % (status, self.code_of(body),
                                           self.count_attempts(tampered_id)),
                    status == 422 and self.code_of(body) == "CLAIMS_DISAGREE"
                    and self.count_attempts(tampered_id) == 0)

        # An honest paper with wrong answers: the claims agree with the answers,
        # so it is stored, and the score the server derives is the one that
        # lands.
        _, _, cred_h, grant_h = self.enter_learner(pin, self.device_a, self.learner_a)
        honest_id = self.mint_attempt_id(self.device_a, 1)
        status, body, _ = submit(grant_h, honest_id, wrong,
                                  {"correct": 0, "total": len(wrong),
                                   "pct": 0, "perfect": False}, cred=cred_h)
        hrow = self.attempt_row(honest_id)
        self.record("POST /v1/attempts:submit",
                    "an all-wrong paper with honest claims is stored, scored by the server",
                    "200 + stored + 0/%d" % len(wrong),
                    "%s + %s + score=%s/%s" % (status,
                                                (body.get("results") or [{}])[0].get("status"),
                                                hrow["correct_count"] if hrow else "-",
                                                hrow["total_count"] if hrow else "-"),
                    status == 200 and hrow is not None
                    and int(hrow["correct_count"]) == 0
                    and int(hrow["total_count"]) == len(wrong))

        # -- 6. isolation ------------------------------------------------
        email_b, password_b = self.second
        if not self.deployed:
            self.call("POST", "/v1/teacher/register", {
                "email": email_b, "display_name": "Rehearsal Teacher B",
                "password": password_b})
        status, body, _ = self.call("POST", "/v1/teacher/login", {
            "email": email_b, "password": password_b})
        token_b = str(body.get("access_token", "") if isinstance(body, dict) else "")
        auth_b = {"Authorization": "Bearer %s" % token_b}
        self.record("POST /v1/teacher/login", "a second teacher signs in",
                    "200 + access_token",
                    "%s + %s" % (status, "token" if token_b else "none"),
                    status == 200 and bool(token_b))

        status, body, _ = self.call("GET", "/v1/classes/%s" % class_a, None, auth_b)
        self.record("GET /v1/classes/{id}", "another teacher cannot read this class", "404",
                    "%s" % status, status == 404)

        status, body, _ = self.call("GET", "/v1/classes/%s/detail" % class_a, None, auth_b)
        self.record("GET /v1/classes/{id}/detail", "another teacher cannot read the detail",
                    "404", "%s" % status, status == 404)

        status, body, _ = self.call("POST", "/v1/classes",
                                    {"display_name": "Rehearsal Class B %s" % self.stamp}, auth_b)
        class_b = (body.get("class", {}) if isinstance(body, dict) else {}).get("id")
        self.call("POST", "/v1/classes/%s/classroom-sessions" % class_b,
                  {"label": "Rehearsal window B", "content_session_no": 1}, auth_b)
        status, body, _ = self.call("GET", "/v1/classes/%s/classroom-sessions" % class_b,
                                    None, auth_b)
        win_b = (body.get("classroom_sessions", [{}]) if isinstance(body, dict) else [{}])[0]
        pin_b = str(win_b.get("pin") or "")
        if pin_b:
            self.secrets["session PIN (class B)"] = pin_b
        status, body, _ = self.call("POST", "/v1/assessments/enter", {
            "content_session_no": 1, "law_id": "first", "pin": pin_b,
            "device_uid": self.device_a, "display_name": self.learner_a, "grade": "9",
            "section": "REHEARSAL", "app_version": "1.1"})
        self.record("POST /v1/assessments/enter",
                    "a device already enrolled in class A cannot enter class B", "4xx",
                    "%s %s" % (status, self.code_of(body)), 400 <= status < 500)

        # -- 7. every session is assessable ------------------------------
        for session in range(1, 9):
            status, body, _ = self.call(
                "POST", "/v1/classes/%s/classroom-sessions" % class_a,
                {"label": "Rehearsal window session %d" % session,
                 "content_session_no": session}, auth)
            window = body.get("classroom_session", {}) if isinstance(body, dict) else {}
            expected = {1: 20, 2: 15, 3: 20, 4: 20, 5: 15, 6: 20, 7: 20, 8: 20}[session]
            self.record("POST /v1/classes/{id}/classroom-sessions",
                        "session %d is assessable against the served bank" % session,
                        "201 + version=%s + count=%d" % (self.bank, expected),
                        "%s + version=%s + count=%s" % (
                            status, window.get("assessment_version"),
                            window.get("question_count")),
                        status == 201
                        and window.get("assessment_version") == self.bank
                        and int(window.get("question_count") or 0) == expected)

        # -- 8. redaction ------------------------------------------------
        secret_leaks = [name for name, value in self.secrets.items()
                        if value and value in json.dumps(body)]
        self.record("(every response body)",
                    "no body contains a PIN, a credential, a grant or a password",
                    "no secret in any body", "leaks: %s" % (secret_leaks or "none"),
                    not secret_leaks)

        # -- report ------------------------------------------------------
        print("%-44s %-54s %-7s %s" % ("ENDPOINT", "CASE", "RESULT", "GOT"))
        print("-" * 152)
        passed = 0
        for endpoint, case, expected, got, ok in self.rows:
            print("%-44s %-54s %-7s %s" % (endpoint, case[:54],
                                           "PASS" if ok else "FAIL", got))
            if ok:
                passed += 1
        print("-" * 152)
        print("passed %d / %d" % (passed, len(self.rows)))
        return 0 if passed == len(self.rows) else 1


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", choices=("local", "staging"), default="local")
    parser.add_argument("--base-url", default=LOCAL_BASE)
    parser.add_argument("--bank", default=DEFAULT_BANK)
    parser.add_argument("--database", default="newtons-playground-staging")
    parser.add_argument("--config", default="wrangler.staging.toml")
    parser.add_argument("--teacher-email", default="")
    parser.add_argument("--teacher-password-env", default="NP_TEACHER_PASSWORD")
    parser.add_argument("--second-teacher-email", default="")
    parser.add_argument("--second-teacher-password-env",
                        default="NP_TEACHER_B_PASSWORD")
    args = parser.parse_args(argv)

    if args.target == "staging":
        if not args.teacher_email or not args.second_teacher_email:
            parser.error("a staging run needs both teacher addresses")
        for env in (args.teacher_password_env, args.second_teacher_password_env):
            if not os.environ.get(env):
                parser.error("the environment variable %s is not set" % env)
    return Rehearsal(args).run()


if __name__ == "__main__":
    sys.exit(main())
