#!/usr/bin/env python3
"""Live probes of the DEPLOYED staging Worker: the rate limits and the budgets.

    python cloudflare/scripts/staging-probes.py --base-url https://...

WHAT IS PROBED, AND WHY IT IS PROBED SAFELY
===========================================

The Worker limits two things, and both are proven by the local suite against
a throwaway database. This proves them against the DEPLOYMENT, because a
deployment can be configured differently from the local server and the
configuration is what decides.

  1. the LOGIN budget - 30 attempts per caller per minute;
  2. the per-DEVICE PIN budget - 10 wrong PINs from one device against one
     window, after which that device is refused.

Three rules keep these probes from harming anything:

  - the login burst uses an address that DOES NOT EXIST. A wrong password for
    an unknown address is counted by the rate limiter and by nobody else -
    `recordFailedLogin` returns before it touches a row - so the operator's
    teacher account is not counted against and cannot be locked by the probe.
  - the PIN burst uses a device that exists only for the probe, and a window
    the probe creates and abandons, so nothing real is enrolled.
  - the operator's teacher signs in normally, through the same route a
    teacher uses.

The probe prints status codes and counts. It prints no secret.
"""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request

ROOT = r"Z:\Projects\physics_learning_appV2"
CLOUDFLARE = os.path.join(ROOT, "cloudflare")
WRANGLER = os.path.join(CLOUDFLARE, "node_modules", "wrangler", "bin", "wrangler.js")
UA = "Newton'sPlayground-Rehearsal/1.1"

ROWS = []


def record(case, expected, got, ok):
    ROWS.append((case, expected, got, ok))
    print("  %-6s %-56s %s" % ("PASS" if ok else "FAIL", case[:56], got))


def call(base, method, path, body=None, headers=None):
    data = None
    hdrs = dict(headers or {})
    hdrs.setdefault("User-Agent", UA)
    if body is not None:
        data = json.dumps(body).encode("utf-8")
        hdrs.setdefault("Content-Type", "application/json")
    request = urllib.request.Request(base + path, data=data, method=method,
                                     headers=hdrs)
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            return response.status, response.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as error:
        return error.code, error.read().decode("utf-8", "replace")
    except Exception as error:  # noqa: BLE001
        return 0, str(error)


def db_query(database, config, sql, params=()):
    """A read-only query against the DEPLOYED database."""
    text = sql.strip()
    if not text.upper().startswith("SELECT"):
        raise RuntimeError("the probes only read: %r" % text[:60])
    for value in params:
        text = text.replace("?", "'%s'" % str(value).replace("'", "''"), 1)
    proc = subprocess.run(
        [os.environ.get("NODE", "node"), WRANGLER, "d1", "execute", database,
         "--remote", "--command", text, "--config", config],
        cwd=CLOUDFLARE, capture_output=True, text=True, encoding="utf-8",
        errors="replace")
    out = proc.stdout
    start = out.find("[")
    end = out.rfind("]")
    if start < 0 or end < 0:
        raise RuntimeError("no JSON from wrangler: %s" % out[-300:])
    rows = []
    for batch in json.loads(out[start:end + 1]):
        rows.extend(batch.get("results", []))
    return rows


def _wait_for_a_fresh_window(database, config, window=61):
    """Wait until the caller's rate-limit window has closed.

    The limiter anchors a window on the first request after the previous one
    closes, so a burst that starts inside a live window can straddle the
    boundary and have its counter reset halfway through. The probe reads the
    bucket and waits for the window it belongs to to close, so the count it
    observes is the count of ONE window.
    """
    rows = db_query(database, config,
                    "SELECT window_start FROM rate_limit_buckets "
                    "WHERE bucket_key LIKE 'login|%'")
    if not rows:
        return
    newest = max(int(r["window_start"]) for r in rows)
    remaining = (newest + window) - int(time.time())
    while remaining > 0:
        time.sleep(min(remaining, 15))
        remaining = (newest + window) - int(time.time())


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base-url", required=True)
    parser.add_argument("--database", default="newtons-playground-staging")
    parser.add_argument("--config", default="wrangler.staging.toml")
    parser.add_argument("--teacher-email", required=True)
    parser.add_argument("--teacher-password-env", default="NP_TEACHER_PASSWORD")
    args = parser.parse_args(argv)

    base = args.base_url.rstrip("/")
    password = os.environ.get(args.teacher_password_env, "")
    if not password:
        parser.error("the environment variable %s is not set" % args.teacher_password_env)

    print("\n[LIVE PROBES] %s" % base)

    # -- 0. the accounts before ------------------------------------------
    before = db_query(args.database, args.config,
                      "SELECT email, failed_logins FROM teachers ORDER BY id;")
    before_state = {str(r["email"]): int(r["failed_logins"]) for r in before}
    print("  the teachers' failed-login counters before the probe: %s"
          % before_state)

    # -- 1. the login budget ---------------------------------------------
    # A caller gets 30 login attempts a minute. The address does not exist,
    # so nothing is counted against a teacher and no account can be locked.
    #
    # The burst has to start in a FRESH window, or it straddles the boundary
    # and the counter resets halfway through - which is what a slow burst
    # does. So the probe reads the bucket, waits for the window it belongs to
    # to close, and only then starts counting.
    ghost = "no-such-teacher-probe-%d@example.invalid" % int(time.time())
    codes = {}
    limited = False
    for attempt in range(3):
        _wait_for_a_fresh_window(args.database, args.config)
        codes = {}
        for _ in range(40):
            status, body = call(base, "POST", "/v1/teacher/login",
                                 {"email": ghost, "password": "wrong-password-probe"})
            codes[status] = codes.get(status, 0) + 1
            if status == 429:
                limited = True
                break
        if limited:
            break
    record("the login budget is enforced on the deployed worker",
           "a 429 after the budget",
           "%s" % dict(sorted(codes.items())), limited)

    # -- 2. no account was counted against --------------------------------
    after = db_query(args.database, args.config,
                     "SELECT email, failed_logins FROM teachers ORDER BY id;")
    after_state = {str(r["email"]): int(r["failed_logins"]) for r in after}
    record("the probe counted against no teacher account",
           "the counters unchanged",
           "%s" % after_state, after_state == before_state)

    # -- 3. the budget is a WINDOW, not a lockout ------------------------
    waited = 0
    status = 0
    while waited < 120:
        time.sleep(10)
        waited += 10
        status, body = call(base, "POST", "/v1/teacher/login",
                             {"email": args.teacher_email, "password": password})
        if status == 200:
            break
    record("a real teacher can sign in again once the window has passed",
           "200 after the window", "%s after %ds" % (status, waited), status == 200)
    token = ""
    if status == 200:
        try:
            token = str(json.loads(body).get("access_token", ""))
        except ValueError:
            token = ""
    if not token:
        print("  the probes need a teacher token; stopping")
        return 1
    auth = {"Authorization": "Bearer %s" % token}

    # -- 4. the per-device PIN budget ------------------------------------
    # A window the probe owns, and a device that exists only for the probe.
    stamp = str(int(time.time()))
    status, body = call(base, "POST", "/v1/classes",
                        {"display_name": "Probe Class %s" % stamp}, auth)
    class_id = str((json.loads(body).get("class", {}) or {}).get("id", "")) \
        if status == 201 else ""
    status, body = call(base, "POST", "/v1/classes/%s/classroom-sessions" % class_id,
                        {"label": "Probe window", "content_session_no": 1}, auth)
    window = json.loads(body).get("classroom_session", {}) if status == 201 else {}
    window_id = window.get("id")
    pin = str(window.get("pin") or "")
    if not window_id or not pin:
        record("the probe could not open a window of its own", "201 + a PIN",
               "%s" % status, False)
        return 1

    device = "probe-device-%s" % stamp
    pin_codes = {}
    for _ in range(14):
        status, _ = call(base, "POST", "/v1/assessments/enter", {
            "content_session_no": 1, "law_id": "first", "pin": "000000-not-a-pin",
            "device_uid": device, "display_name": "Probe Device", "grade": "9",
            "section": "PROBE", "app_version": "1.1"})
        pin_codes[status] = pin_codes.get(status, 0) + 1

    rows = db_query(args.database, args.config,
                     "SELECT failed_attempts, blocked_until FROM "
                     "classroom_pin_attempts_device WHERE device_uid = ?",
                     (device,))
    failed = int(rows[0]["failed_attempts"]) if rows else 0
    blocked_until = str(rows[0]["blocked_until"] or "") if rows else ""
    record("the per-device PIN budget is enforced on the deployed worker",
           "the device is counted and blocked after the budget",
           "%d failed attempt(s), blocked_until=%s" % (failed, blocked_until or "unset"),
           failed >= 10 and blocked_until != "")

    # And the block is real: the RIGHT pin is still refused for that device.
    status, _ = call(base, "POST", "/v1/assessments/enter", {
        "content_session_no": 1, "law_id": "first", "pin": pin,
        "device_uid": device, "display_name": "Probe Device", "grade": "9",
        "section": "PROBE", "app_version": "1.1"})
    record("a blocked device is refused even with the right PIN",
           "4xx", "%s" % status, 400 <= status < 500)

    # -- 5. no secret came back -------------------------------------------
    status, body = call(base, "POST", "/v1/teacher/login",
                         {"email": args.teacher_email, "password": password})
    record("a login response carries no password and no hash",
           "no password in the body",
           "the body is %d bytes and holds the password: %s"
           % (len(body), password in body),
           password not in body and "password_hash" not in body)

    print("")
    passed = sum(1 for row in ROWS if row[3])
    print("passed %d / %d" % (passed, len(ROWS)))
    return 0 if passed == len(ROWS) else 1


if __name__ == "__main__":
    sys.exit(main())
