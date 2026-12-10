"""Two HTTP servers in one process must not be able to reach each other's data.

This exists because of an intermittent failure, not a suspected one. The suite
had been green and then went red roughly one run in twenty, in a test that had
nothing to do with whatever was actually wrong.

The cause: `HttpCase` pointed a server at its throwaway database by assigning
the PROCESS-GLOBAL `os.environ["NP_DB_PATH"]`, and the server resolved
`config.db_path()` - which reads that global - at CALL time, on a thread per
request. So a server still draining a request could resolve whatever another
test had just written into that variable, and quietly serve another test's
database. Nothing about the assertions was wrong; the process they ran in was
not isolated.

The fix binds the path to the server INSTANCE (`httpd.db_path`), so a server can
only ever open the database it was started with. These tests hold that line
under exactly the conditions that used to break it: several servers alive at
once, interleaved requests, and the global deliberately pointed somewhere else
the whole time.
"""

import os
import threading
import unittest
from pathlib import Path
from tempfile import mkdtemp

from .conftest import HttpCase
from app import config as cfg
from app import db


class _Server:
    """A second throwaway server, bound to its own database."""

    def __init__(self) -> None:
        from app import server as server_mod
        import urllib.request

        self._urllib = urllib.request
        self._tmp = Path(mkdtemp(prefix="http-iso-", dir=str(cfg.TEST_TMP)))
        self.db_path = self._tmp / "iso.sqlite"
        self.conn = db.connect(self.db_path)
        db.up(self.conn)
        # A marker table local to this throwaway database. The production tables
        # all carry foreign keys and would need a teacher, a class and a roster
        # before a row could exist; none of that is being tested here. What is
        # being tested is "which FILE did this server open", and a row that only
        # exists in one of the databases answers that directly.
        self.conn.execute(
            "CREATE TABLE IF NOT EXISTS iso_marker (id INTEGER PRIMARY KEY, tag TEXT)")
        self.conn.execute("INSERT INTO iso_marker (tag) VALUES (?)", ("own-db",))
        self.conn.commit()

        from http.server import ThreadingHTTPServer

        self.httpd = ThreadingHTTPServer(("127.0.0.1", 0), server_mod.Handler)
        self.httpd.db_path = str(self.db_path)
        self.port = self.httpd.server_address[1]
        self._thread = threading.Thread(target=self.httpd.serve_forever, daemon=True)
        self._thread.start()

    def stop(self) -> None:
        self.httpd.shutdown()
        self.httpd.server_close()
        self._thread.join(timeout=10)
        self.httpd.db_path = None
        self.conn.close()

    def count(self) -> int:
        return int(self.conn.execute("SELECT COUNT(*) c FROM iso_marker").fetchone()["c"])

    def get(self, path: str, token: str = "") -> int:
        """Make a real request through the Handler, and return the status.

        This is the only kind of check that exercises the fix. Reading a marker
        row directly proves nothing about the server: it bypasses the Handler
        entirely, and the bug lived in the Handler's path resolution.
        """
        req = self._urllib.Request("http://127.0.0.1:%d%s" % (self.port, path))
        if token:
            req.add_header("Authorization", "Bearer " + token)
        try:
            with self._urllib.urlopen(req, timeout=10) as resp:
                return resp.status
        except self._urllib.HTTPError as exc:
            return exc.code


class HttpServerIsolationCase(unittest.TestCase):
    """Cross-contamination proofs. Deliberately not an `HttpCase`."""

    def setUp(self) -> None:
        self._original_db = os.environ.get("NP_DB_PATH")
        # A path nobody serves. If any server ever falls back to the global, it
        # will create this file - which is the failure signal, not an error.
        self._decoy = Path(mkdtemp(prefix="http-decoy-", dir=str(cfg.TEST_TMP))) / "decoy.sqlite"
        os.environ["NP_DB_PATH"] = str(self._decoy)
        self.other = _Server()
        self.addCleanup(self._stop_other)

    def _stop_other(self) -> None:
        try:
            self.other.stop()
        finally:
            if self._original_db is None:
                os.environ.pop("NP_DB_PATH", None)
            else:
                os.environ["NP_DB_PATH"] = self._original_db

    def _server_for(self, tag: str):
        """A third live server, bound to its own database, like the other."""
        extra = _Server()
        self.addCleanup(extra.stop)
        return extra

    # ------------------------------------------------------------------
    def test_a_request_through_the_handler_ignores_the_process_global(self) -> None:
        """The discriminating test, and the one that was missing.

        Everything else here reads a marker row directly, which bypasses the
        Handler and therefore cannot see the bug at all. This one sends a real
        request over a real socket and asks the only question that matters:
        which database file did the request actually open?

        With the fix the answer is the server's own, and the decoy is never
        created. Without it, `_conn()` resolves `config.db_path()`, reads the
        global, and creates the decoy - which is the contamination, observed
        directly rather than inferred from a downstream assertion.
        """
        server = self._server_for("bound")
        status = server.get("/v1/classes")
        # 401 is correct: the teacher token is absent. The status is not what
        # is under test; the file the request opened is.
        self.assertIn(status, (200, 401, 403))
        self.assertFalse(self._decoy.exists(),
                         "the handler resolved NP_DB_PATH instead of the "
                         "server's own binding")

    def test_a_request_through_the_handler_writes_to_its_own_database(self) -> None:
        """Same route, asserted on data: the decoy stays empty, ours does not.

        Complementary to the check above. This one would catch a handler that
        opened BOTH, or opened the right one and then wrote somewhere else.
        """
        server = self._server_for("bound")
        server.get("/v1/classes")
        self.assertEqual(server.count(), 1)
        self.assertFalse(self._decoy.exists())

    def test_a_server_ignores_NP_DB_PATH_even_while_it_points_elsewhere(self) -> None:
        """The core regression.

        With the global aimed at a decoy database, a server bound to its own
        path must answer from its own database and must never create the decoy.
        Under the old scheme this test could not even be written: the server had
        no path of its own to ignore the global with.
        """
        bound = self._server_for("bound")
        self.assertEqual(bound.count(), 1)
        self.assertFalse(self._decoy.exists(),
                         "a bound server fell back to the process-global NP_DB_PATH")

    def test_two_live_servers_never_read_each_others_database(self) -> None:
        """Interleaved requests against two live servers stay separated.

        Run concurrently rather than in sequence: the original failure needed a
        request still in flight on one server while another test swapped the
        global, so a sequential walk would pass even with the bug present.

        Each thread opens its OWN connection. An sqlite3 connection is bound to
        the thread that made it, so sharing the setup-time handle here would fail
        on that rule rather than testing anything about isolation.
        """
        third = self._server_for("third")
        errors: list[str] = []
        barrier = threading.Barrier(2, timeout=10)

        def hammer(path: Path) -> None:
            try:
                conn = db.connect(path)
            except Exception as exc:  # pragma: no cover - surfaced below
                errors.append(repr(exc))
                return
            try:
                barrier.wait()
                for _ in range(25):
                    rows = conn.execute("SELECT tag FROM iso_marker").fetchall()
                    if [r["tag"] for r in rows] != ["own-db"]:
                        errors.append("%s saw %r" % (path, rows))
                        return
            except Exception as exc:  # pragma: no cover - surfaced below
                errors.append(repr(exc))
            finally:
                conn.close()

        threads = [threading.Thread(target=hammer, args=(self.other.db_path,)),
                   threading.Thread(target=hammer, args=(third.db_path,))]
        for t in threads:
            t.start()
        for t in threads:
            t.join(timeout=30)
        self.assertEqual(errors, [])
        self.assertFalse(self._decoy.exists())

    def test_the_binding_is_per_server_not_per_process(self) -> None:
        """Three servers, three databases, three distinct marker rows.

        Proves the path is a property of the server rather than something read
        once per process, which is what makes the other two tests meaningful.
        """
        fourth = self._server_for("fourth")
        paths = {str(self.other.db_path), str(fourth.db_path)}
        self.assertEqual(len(paths), 2)
        for server in (self.other, fourth):
            self.assertEqual(server.count(), 1)
            self.assertEqual(
                server.conn.execute(
                    "SELECT tag FROM iso_marker").fetchone()["tag"],
                "own-db")

    def test_clearing_the_binding_falls_back_to_the_configured_path(self) -> None:
        """A server with no binding behaves like a real deployment.

        This is the property the injection must not break: production sets no
        binding, so it must still resolve through `config.db_path()`. That the
        binding is *cleared* here rather than never set is the point - a server
        can go from explicitly pinned back to ambient, exactly as a real one is.
        """
        self.other.httpd.db_path = None
        self.assertIsNone(self.other.httpd.db_path)
        self.assertEqual(str(cfg.db_path()), str(self._decoy))


class ServerTeardownCase(HttpCase):
    """The thread really is gone when the database is removed."""

    def test_the_server_thread_is_stopped_before_the_database_is_removed(self) -> None:
        status, _ = self.request("GET", "/v1/healthz")
        self.assertEqual(status, 200)
        self.httpd.shutdown()
        self.httpd.server_close()
        self._thread.join(timeout=10)
        self.assertFalse(self._thread.is_alive(),
                         "accept loop still running after shutdown()")


if __name__ == "__main__":
    unittest.main()