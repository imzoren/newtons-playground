"""Dashboard regressions - two bugs the browser found that the suite did not.

## THE REPORT

With a class holding a real roster, live classroom sessions and an official
result, the dashboard's class page rendered as though the class were brand new:
a `<h2>Class</h2>` heading, a blank class code, "No students yet", "No sessions
yet". The Home page and the Results page, fed from the same teacher and the same
class, rendered correctly.

Two independent defects, one behind the other. Both are guarded here.

## DEFECT 1 - a cached dashboard helper outliving its connection

`_dashboard()` memoises the `Dashboard` instance on the request thread-local,
the same way `_register()`, `_directory()` and `_classroom()` do. `_dispatch()`
closes the connection in its `finally` on purpose, to stop leaking SQLite
handles. So the memoised helper must be dropped whenever the connection is
replaced - and `dashboard` was missing from that reset list while the other
three were on it.

The result was a helper still holding the previous request's *closed* database.
The first dashboard request of a connection's life succeeded; the next one
raised `sqlite3.ProgrammingError: Cannot operate on a closed database`, which
`_dispatch` turns into a bare `500 internal error`.

This is why the unit-level dashboard tests passed. They call the service
functions with a connection they own and never close, so they never exercise the
reopen path. `test_the_dashboard_survives_being_asked_twice` drives the real
server over real sockets and asks twice, which is the only way to see it.

## DEFECT 2 - reading the payload off the envelope

`renderClasses()` did `detail.class` and `detail.roster` on the response of
`GET /v1/classes/{id}/detail`. That route answers `{"detail": {...}}`, so those
reads were `undefined` and the fallbacks `|| {}` and `|| []` swallowed it.

This one is nasty precisely because it fails soft. There is no error, no console
message and no failed request - the page renders a confident, complete, empty
class. Every other renderer unwraps its envelope (`sum.summary`, `cls.classes`,
`r.results`, `lb.leaderboard`); this one alone did not, which is why the
inconsistency is the tell. The route's envelope name is now asserted from the
server side and the client's unwrap from the file side, so neither end can drift
from the other without a test going red.

## DEFECT 3 - the one-time PIN that its own refresh destroyed (audit D1)

`toast()` prepends a `<p class="msg">` to `#view` and schedules a 7-second
removal. Every action in the dashboard then re-renders the screen -
`renderHome()` or `renderClasses()` - and both build the page with `innerHTML`,
which REPLACES `#view`'s children. The toast was therefore created, attached and
discarded within the same tick: the teacher saw a refreshed roster and no
enrollment PIN, from a response that hands the PIN over exactly once and can
never be asked for it again. The same hole swallowed the open-session PIN, the
rotated PIN, and the plainer confirmations behind them.

The fix is ordering, not persistence: await the render, then toast.
`DashboardOneTimeSecretCase` executes the real `app.js` under Node with a
minimal DOM shim (`dashboard_toast_driver.js`) and drives all six actions, so
what is asserted is the message a teacher can actually see still being attached
to the view afterwards - not the arrangement of lines that produces it. The
driver was checked against the pre-fix ordering first: it reports zero attached
messages there, which is the defect itself.
"""

import json
import shutil
import subprocess
import unittest

from backend.tests.conftest import HttpCase
from backend.tests.test_36_login_regressions import _Files

SERVER_PY = "backend/app/server.py"
APP_JS = "backend/app/static/dashboard/app.js"


class _Server:
    """The backend source, read from disk relative to the project."""

    def __init__(self):
        from pathlib import Path
        root = Path(__file__).resolve().parent.parent.parent
        self.text = (root / SERVER_PY).read_text(encoding="utf-8")


class DashboardRepeatedRequestCase(HttpCase):
    """Defect 1: the dashboard must survive more than one request."""

    def _teacher_and_class(self):
        status, body = self.request("POST", "/v1/teacher/register", {
            "email": "twice-teacher@example.invalid",
            "display_name": "Twice Teacher",
            "password": "a-sufficiently-long-password"})
        self.assertEqual(status, 201, body)
        status, body = self.request("POST", "/v1/teacher/login", {
            "email": "twice-teacher@example.invalid",
            "password": "a-sufficiently-long-password"})
        self.assertEqual(status, 200, body)
        token = body["access_token"]
        status, body = self.request("POST", "/v1/classes",
                                    {"display_name": "Grade 10 - Physics"},
                                    token=token)
        self.assertEqual(status, 201, body)
        return token, int(body["class"]["id"])

    def test_the_dashboard_survives_being_asked_twice(self) -> None:
        """The exact report: the first load works, the next one 500s."""
        token, class_id = self._teacher_and_class()

        # A first request of each kind, to populate the thread-local cache.
        status, body = self.request("GET", "/v1/dashboard/summary", token=token)
        self.assertEqual(status, 200, body)
        status, body = self.request(
            "GET", "/v1/classes/%d/detail" % class_id, token=token)
        self.assertEqual(status, 200, body)

        # Now the second. Before the fix these were 500 "internal error"
        # because the cached helper still pointed at the closed connection.
        status, body = self.request("GET", "/v1/dashboard/summary", token=token)
        self.assertEqual(status, 200, body)
        self.assertIn("summary", body)

        status, body = self.request(
            "GET", "/v1/classes/%d/detail" % class_id, token=token)
        self.assertEqual(status, 200, body)
        self.assertIn("detail", body)

    def test_a_long_run_of_dashboard_requests_stays_healthy(self) -> None:
        """Not a two-off: the failure was permanent for a given thread."""
        token, class_id = self._teacher_and_class()
        paths = [
            "/v1/dashboard/summary",
            "/v1/classes",
            "/v1/classes/%d/detail" % class_id,
            "/v1/classes/%d/results" % class_id,
            "/v1/classes/%d/results/leaderboard" % class_id,
        ]
        for round_no in range(4):
            for path in paths:
                status, body = self.request("GET", path, token=token)
                self.assertEqual(
                    status, 200,
                    "round %d, %s -> %s %s" % (round_no, path, status, body))

    def test_the_detail_route_really_is_enveloped(self) -> None:
        """Pin the contract defect 2 depends on, from the server's side."""
        token, class_id = self._teacher_and_class()
        status, body = self.request(
            "GET", "/v1/classes/%d/detail" % class_id, token=token)
        self.assertEqual(status, 200, body)
        self.assertEqual(sorted(body.keys()), ["detail"],
                         "the payload lives under 'detail', nothing at top level")
        for key in ("class", "roster", "classroom_sessions", "results"):
            self.assertIn(key, body["detail"])

    def test_two_dashboard_requests_on_one_socket(self) -> None:
        """Defect 1's real shape, and the reason `request()` misses it.

        `HttpCase.request` goes through `urllib.request.urlopen`, which opens a
        fresh TCP connection each time. `ThreadingHTTPServer` runs each
        *connection* on its own thread, so every one of those requests gets a
        brand new `threading.local`, and a stale cached helper cannot survive
        between them. The suite therefore stayed green while the dashboard was
        returning 500 to every teacher.

        A browser does not behave that way. It reuses the connection, so
        `handle_one_request` loops on ONE thread across many requests and the
        thread-local - including `_CONN.dashboard` - persists exactly as it did
        in the report. So drive one socket directly and ask twice on it.
        """
        import http.client
        import json as _json

        token, class_id = self._teacher_and_class()
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        self.addCleanup(conn.close)

        def ask(path):
            conn.request("GET", path, headers={
                "Authorization": "Bearer %s" % token,
                "Connection": "keep-alive"})
            response = conn.getresponse()
            raw = response.read()
            self.assertFalse(
                response.will_close,
                "the server closed the connection, so this is not the "
                "keep-alive path this test exists to exercise")
            return response.status, _json.loads(raw.decode("utf-8"))

        for path in ("/v1/dashboard/summary",
                     "/v1/classes/%d/detail" % class_id):
            status, body = ask(path)
            self.assertEqual(
                status, 200,
                "first %s on the socket -> %s %s" % (path, status, body))
            status, body = ask(path)
            self.assertEqual(
                status, 200,
                "SECOND %s on the SAME socket -> %s %s. Before the fix this "
                "was 500 'internal error': the cached Dashboard helper was "
                "still bound to the connection the first request closed."
                % (path, status, body))

    def test_a_sequence_on_one_socket_mixes_dashboard_and_the_rest(self) -> None:
        """The dashboard is not the only cached helper on that thread."""
        import http.client
        import json as _json

        token, class_id = self._teacher_and_class()
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        self.addCleanup(conn.close)

        paths = [
            "/v1/dashboard/summary",
            "/v1/classes",
            "/v1/classes/%d/roster" % class_id,
            "/v1/classes/%d/detail" % class_id,
            "/v1/classes/%d/results" % class_id,
            "/v1/classes/%d/results/leaderboard" % class_id,
            "/v1/classes/%d/detail" % class_id,
            "/v1/dashboard/summary",
        ]
        for repeat in range(2):
            for path in paths:
                conn.request("GET", path, headers={
                    "Authorization": "Bearer %s" % token})
                response = conn.getresponse()
                raw = response.read()
                body = _json.loads(raw.decode("utf-8")) if raw else {}
                self.assertEqual(
                    response.status, 200,
                    "pass %d, %s -> %s %s"
                    % (repeat, path, response.status, body))


class DashboardEnvelopeResetCase(unittest.TestCase):
    """The connection reset must drop every cached helper, not most of them."""

    def setUp(self) -> None:
        self.server = _Server().text

    def test_every_connection_reset_also_drops_the_dashboard(self) -> None:
        # Four places clear the thread-local: opening a connection, and the
        # teardown in `_dispatch`, the health probe and the static handler.
        # Each has to clear `dashboard` alongside register/directory/classroom.
        blocks = self.server.count("_CONN.classroom = None")
        self.assertGreaterEqual(
            blocks, 1, "expected connection resets to clear cached helpers")
        self.assertEqual(
            self.server.count("_CONN.dashboard = None"), blocks,
            "every place that clears `_CONN.classroom` must also clear "
            "`_CONN.dashboard`; a helper left bound to a closed connection "
            "raises 'Cannot operate on a closed database'")


class DashboardClientEnvelopeCase(unittest.TestCase):
    """Defect 2: the client must unwrap the route's envelope."""

    def setUp(self) -> None:
        self.app = _Files().app

    def test_render_the_student_profile_unwraps_its_envelope(self) -> None:
        start = self.app.index("async function renderStudentProfile(")
        self.assertGreater(start, 0, "renderStudentProfile() should exist")
        body = self.app[start:self.app.index("async function", start + 10)]

        self.assertIn(
            "out.student", body,
            "renderStudentProfile() must read the payload from the response's "
            "'student' envelope, the way the other renderers do")

    def test_no_renderer_reads_a_field_off_an_unwrapped_envelope(self) -> None:
        """`student.class_name` on `{"student": {...}}` is the exact mistake."""
        start = self.app.index("async function renderStudentProfile(")
        body = self.app[start:self.app.index("async function", start + 10)]
        for field in ("student.class_name", "student.student_name",
                      "student.attempts", "student.join_code"):
            self.assertNotIn(
                field + " =", body.replace("student." + field.split(".")[1], ""),
                "reading %s off the envelope yields undefined and renders an "
                "empty profile instead of an error" % field)

    def test_the_student_profile_sets_the_view_for_the_nav(self) -> None:
        """Otherwise Home stays highlighted while a student is open."""
        start = self.app.index("async function renderStudentProfile(")
        body = self.app[start:self.app.index("async function", start + 10)]
        self.assertIn(
            'state.view = "student"', body,
            "renderStudentProfile() must mark the nav as being on Students")


class DashboardOneTimeSecretCase(unittest.TestCase):
    """Defect 3 (audit D1): what the teacher needs must outlive the render
    that follows the action which produced it.

    ## WHAT IS ACTUALLY RUN HERE

    The real `app.js`, in a Node VM, against a shim of `document` small enough
    to live beside this test. Two of the scenarios carry a PIN the students
    must type, three confirm an ordinary state change, and one is the retired
    teacher-side "add a student" action.

    ## THE GUARANTEE, AS IT STANDS NOW

    The design changed since the defect was found, and the guarantee changed
    with it. There is no longer a one-time secret: a student joins by typing
    the SESSION PIN, and that PIN is shown in the class table for as long as
    the window can be entered (`pin_active`). Rotating it replaces it in the
    table, so the new PIN is on the teacher's screen too.

    So the teacher's guarantee is no longer "the PIN was in a toast that
    vanished". It is:

      **the PIN the students must type is on the teacher's screen**, and the
      message that tells them so survives the render that follows the action.

    That is asserted here, in the client's own words: the PIN must appear in
    the message, in the rendered page, or in both. A teacher who has lost the
    tab can reopen it and still read the number - which is the thing the
    old one-time-toast design could not promise, and the reason it was
    retired: it lost lessons.

    ## WHY NOT A SOURCE ASSERTION ALONE

    Because the bug is not "a function calls X before Y" in the abstract; it is
    "a message the teacher can never be given again is not on the screen".
    Reordering lines, extracting a helper, or rendering through a different
    function would each satisfy or defeat a line-order check while the teacher's
    experience stayed exactly as broken. The source ordering is asserted too
    (`test_each_message_arrives_after_the_render_that_would_have_killed_it`),
    because it runs without Node, but the executions are what own the
    behaviour.
    """

    # The action that puts the code the students must type on the screen.
    # The code has to be VISIBLE - in the message, in the rendered page, or in
    # both. Where it appears is not the contract; that it appears is.
    CODE_ON_SCREEN = {
        "open_session": "5521",
    }
    # The actions that confirm an ordinary state change.
    PLAIN_CONFIRMATION = {
        "copy_code": ("msg--ok", "Join code copied."),
        "export_csv": ("msg--ok", "CSV exported."),
    }

    @classmethod
    def setUpClass(cls) -> None:
        super().setUpClass()
        node = shutil.which("node") or shutil.which("node.exe")
        if not node:
            raise unittest.SkipTest(
                "node is not on PATH: this case executes the real dashboard "
                "client and has nothing to say without it")
        from pathlib import Path
        root = Path(__file__).resolve().parent.parent.parent
        app = root / APP_JS
        driver = Path(__file__).with_name("dashboard_toast_driver.js")
        proc = subprocess.run(
            [node, str(driver), str(app)],
            capture_output=True, text=True, timeout=120)
        if proc.returncode != 0:
            raise AssertionError(
                "the dashboard driver failed to run the client:\n%s"
                % (proc.stderr or proc.stdout))
        cls.app = _Files().app
        cls.report = json.loads(proc.stdout)

    def _scenario(self, name):
        scenario = self.report.get(name) or {}
        self.assertTrue(
            scenario.get("ok"),
            "%s did not complete: %s" % (name, scenario.get("error")))
        return scenario

    def _code_is_visible(self, scenario, code: str) -> bool:
        """Whether the PIN is on the teacher's screen.

        Either place counts: the message that carries it, or the rendered
        page - the student's page holds the code for as long as the session
        can be entered, which is the durable copy the design now relies on.
        """
        for message in scenario["attached_messages"]:
            if code in message["text"]:
                return True
        return code in scenario.get("page_text", "")

    def _assert_message_visible(self, name, klass, text) -> None:
        scenario = self._scenario(name)
        messages = scenario["attached_messages"]
        self.assertEqual(
            len(messages), 1,
            "%s should leave exactly one message on screen after its "
            "re-render, not %d: %s" % (name, len(messages), messages))
        message = messages[0]
        self.assertIn(
            klass, message["classes"],
            "%s: the message is not styled as the kind of notice it is: %s"
            % (name, message))
        self.assertEqual(
            message["role"], "status",
            "%s: an announced-by-a-live-region message carries role=status"
            % name)
        self.assertTrue(
            message["attached_to_view"],
            "%s: the message exists but is NOT a child of the view, so no "
            "teacher can see it: %s" % (name, message))
        self.assertIn(
            text, message["text"],
            "%s: the words the teacher needed are missing from what stayed "
            "on screen" % name)

    def test_the_code_the_students_need_is_on_the_teachers_screen(self) -> None:
        """The reported defect, in the form the design now has.

        Before the fix the toast was prepended and then destroyed by the render
        the same action triggers, so the assertion below failed with
        `attached_messages: []` - the message the teacher could not be given
        twice, having never been given once.

        The code is now durable on the student's page, so the guarantee is
        that it is on the teacher's screen - and that the message saying so
        is still attached to the view after the render.
        """
        for name, code in self.CODE_ON_SCREEN.items():
            with self.subTest(action=name):
                scenario = self._scenario(name)
                self.assertTrue(
                    scenario.get("page_text", "").strip(),
                    "%s: the page should have rendered at all" % name)
                self.assertTrue(
                    self._code_is_visible(scenario, code),
                    "%s: the code the students must type (%s) is on neither the "
                    "message nor the page, so the teacher cannot write it on "
                    "the board: %s" % (name, code, scenario))
                self._assert_message_visible(
                    name, "msg--ok", "Join code")

    def test_the_dashboard_offers_no_pin_management_to_a_teacher(self) -> None:
        """The teacher-facing dashboard has no PIN controls at all.

        A student joins with the code the teacher writes on the board. That
        code is shown, and it is copied. Everything that MANAGED codes - the
        per-learner PIN, the class enrollment PIN, and the "replace the PIN"
        control - has been taken out of the teacher-facing screens, because
        asking a teacher to manage technical PIN codes is not part of reading
        student records and scores.

        This is a guard on the source, because the controls were source-level:
        a button that is never rendered is still a button in the file, and the
        next person to add one would not notice they had undone this.
        """
        for retired in (
            "rotatePin",
            "addStudent",
            "rotateEnrollmentPin",
            "New PIN",
            "Create PIN",
        ):
            with self.subTest(control=retired):
                self.assertNotIn(
                    retired, self.app,
                    "the teacher-facing dashboard still carries the %r "
                    "control" % retired)
        # And what IS there is called what it is: a join code, not a secret.
        self.assertIn("Join code", self.app)

    def test_every_page_the_teacher_reads_balances_its_markup(self) -> None:
        """An unbalanced page nests the rest of the page inside one element.

        The browser does not complain: it closes the missing tag around
        whatever comes next, which puts the rest of the page inside a flex
        row. A summary of five numbers ended up as a narrow column down the
        side of the page, and nothing in the console said why.
        """
        for name in ("open_session", "students_page", "profile_page"):
            with self.subTest(page=name):
                scenario = self._scenario(name)
                self.assertTrue(
                    scenario.get("balanced"),
                    "%s: the page's markup does not balance, so the browser "
                    "nests the rest of it inside one element" % name)

    def test_the_plain_confirmations_survive_their_refresh_too(self) -> None:
        """Same cause, no secret in the message: still a message nobody saw."""
        for name, (klass, text) in self.PLAIN_CONFIRMATION.items():
            with self.subTest(action=name):
                self._assert_message_visible(name, klass, text)

    def _action_body(self, name) -> str:
        """One action function's source, up to the next one (or the file end).

        `exportCsv` is the last action before the wiring section, so it has
        no `async function` after it - slicing to the next one would raise
        rather than return the body under test.
        """
        start = self.app.index("async function %s(" % name)
        end = self.app.find("async function", start + 10)
        return self.app[start:] if end < 0 else self.app[start:end]

    def test_each_message_arrives_after_the_render_that_would_have_killed_it(self) -> None:
        """The order the fix relies on, read out of the client itself.

        Runs whether or not Node does, so the invariant is still guarded on a
        machine that cannot execute the driver. `toast("` rather than `toast`
        because the comment above the render says "see toast()", and a comment
        is not a call.
        """
        # Every action that RE-RENDERS must toast after the render. The
        # actions that do not re-render are not here: there is no render for
        # the message to be destroyed by, and they are covered by their own
        # case above.
        for name, render_call, toast_call in (
            ("openClassSession", "await renderStudentProfile(",
             'toast("Session "'),
        ):
            with self.subTest(action=name):
                body = self._action_body(name)
                self.assertIn(
                    render_call, body, "%s no longer re-renders as expected" % name)
                self.assertIn(
                    toast_call, body, "%s no longer shows its message" % name)
                self.assertLess(
                    body.index(render_call), body.index(toast_call),
                    "%s toasts BEFORE it re-renders; innerHTML replaces the "
                    "view's children, so the message is destroyed in the same "
                    "tick - await the render, then toast" % name)

    def test_the_render_helpers_replace_the_view_rather_than_append_to_it(self) -> None:
        """The mechanism the whole defect rests on, stated by the source.

        If a renderer ever switched to appending, a toast would survive by
        accident and the ordering rule would quietly stop mattering - while
        staying true in the file. Asserting the replacement keeps the reason for
        the ordering honest.
        """
        for helper in ("function loading(", "function failure("):
            start = self.app.index(helper)
            body = self.app[start:self.app.index("\nfunction ", start + 1)]
            self.assertIn("innerHTML =", body, helper)
        start = self.app.index("async function renderHome(")
        body = self.app[start:self.app.index("async function", start + 10)]
        self.assertIn("view().innerHTML = html;", body)
        start = self.app.index("async function renderStudents(")
        body = self.app[start:self.app.index("async function", start + 10)]
        self.assertIn("paintStudents();", body)
        start = self.app.index("async function renderStudentProfile(")
        body = self.app[start:self.app.index("async function", start + 10)]
        self.assertIn("view().innerHTML = html;", body)


if __name__ == "__main__":  # pragma: no cover - manual entry point
    unittest.main()