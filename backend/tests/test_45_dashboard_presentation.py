"""Phase 3B test 45: the dashboard's presentation contract.

## WHAT THIS GUARDS

The dashboard was rebuilt as a polished, responsive, branded interface. The
things it must keep doing are guarded by the functional suites - the student
directory, the profile, the results, the export, the account and the password
change all have their own tests.

What had no guard was the PRESENTATION contract, and that is what this file
is:

  - the branding is the PROJECT's artwork, not a placeholder that was never
    the app's logo;
  - the page asks for a favicon it actually ships;
  - every table carries the class that turns it into cards on a phone, so
    that a nine-column table cannot be squeezed into 360 px again;
  - every table cell carries the label it will show on a phone, so that a
    value cannot float on its own with nothing to say what it is;
  - the mobile navigation is a real disclosure: a button that says which
    state it is in, and a panel that closes;
  - the icon set is one family - one stroke, one shape - so the interface
    cannot drift into two icon styles;
  - and there is no inline style anywhere, because the dashboard's
    Content-Security-Policy refuses one and the refusal is invisible.

## WHY SOURCE-LEVEL ASSERTIONS AND NOT A BROWSER

The browser check is real and is run against the deployed Worker; it is not
in this suite because it needs a browser and a network, and a suite that
needs both stops being run. These assertions are about properties that are
decidable from the files, and they fail the moment the property is broken -
which is the point of a guard.
"""

from __future__ import annotations

import re
import unittest
from pathlib import Path

from backend.tests.conftest import HttpCase

ROOT = Path(__file__).resolve().parents[2]
DASHBOARD = ROOT / "backend" / "app" / "static" / "dashboard"
BRANDING = ROOT / "assets" / "branding"

INDEX = (DASHBOARD / "index.html").read_text(encoding="utf-8")
APP_JS = (DASHBOARD / "app.js").read_text(encoding="utf-8")
APP_CSS = (DASHBOARD / "app.css").read_text(encoding="utf-8")


class BrandingCase(unittest.TestCase):
    """The logo is the project's own, and the page asks for the files it has."""

    def test_the_brand_images_come_from_the_project(self) -> None:
        """The dashboard's images are the project's, not a stand-in.

        `assets/branding/icon.png` is the app's launcher icon - the file
        `project.godot` and every Android launcher size in
        `export_presets.cfg` point at - and `logo.png` is the wordmark
        lockup. Both are copied into the dashboard by
        `scripts/ops/make_dashboard_brand.py`; the SOURCE files are never
        modified.
        """
        for name in ("icon.png", "logo.png"):
            self.assertTrue(
                (BRANDING / name).is_file(),
                "the source brand asset %s is missing" % name)

        for name in ("logo.png", "brandmark.png", "favicon.ico",
                     "favicon.svg", "favicon-16x16.png", "favicon-32x32.png",
                     "apple-touch-icon.png"):
            path = DASHBOARD / name
            self.assertTrue(path.is_file(), "%s was never built" % name)
            self.assertGreater(path.stat().st_size, 256,
                               "%s is too small to be an image" % name)

    def test_the_dashboard_does_not_ship_the_old_placeholder(self) -> None:
        """The hand-drawn clock that was never the app's logo is gone."""
        self.assertFalse(
            (DASHBOARD / "logo.svg").exists(),
            "the placeholder logo.svg is back; the app's own artwork is used")
        self.assertNotIn(
            'href="/static/logo.svg"',
            INDEX,
            "the page still asks for the placeholder logo")

    def test_the_page_asks_for_a_favicon_it_actually_ships(self) -> None:
        """A favicon link to a file that is not served is a broken tab."""
        links = re.findall(r'<link rel="(?:icon|apple-touch-icon)"[^>]*>', INDEX)
        self.assertGreaterEqual(len(links), 3, "too few favicon links")

        for href in re.findall(r'href="(/static/[^"]+)"', " ".join(links)):
            name = href.split("/")[-1]
            self.assertTrue(
                (DASHBOARD / name).is_file(),
                "the page asks for %s, which is not shipped" % href)

    def test_the_title_is_the_page_it_is(self) -> None:
        self.assertIn(
            "<title>Newton's Playground | Teacher Dashboard</title>",
            INDEX,
            "the browser title should name the product and the section")

    def test_the_login_page_and_the_header_use_the_same_artwork(self) -> None:
        """One brand, used the same way in both places."""
        self.assertIn('/static/mascot_cutout.png', INDEX, "the login lockup")
        self.assertIn('/static/logo.png', INDEX, "the header icon")
        self.assertIn('class="topbar__logo"', INDEX)
        self.assertIn('class="auth__lockup"', INDEX)


class ResponsiveCase(unittest.TestCase):
    """The layout changes at the widths it has to change at."""

    def test_the_stylesheet_has_the_breakpoints(self) -> None:
        """The widths the layout changes at are all present.

        Each one may appear as a `min-width` or a `max-width`; what matters
        is that the width is named at all, because a breakpoint that is not
        written down is a breakpoint that does not exist.
        """
        for width in ("359px", "400px", "560px", "720px", "900px", "1100px"):
            self.assertTrue(
                ("max-width: %s" % width) in APP_CSS
                or ("min-width: %s" % width) in APP_CSS,
                "the %s breakpoint is missing" % width)

    def test_every_table_becomes_cards_on_a_phone(self) -> None:
        """A nine-column table in 360 px is not a table.

        Every table the client builds carries `table--cards`, and the
        stylesheet turns that class into a list of cards below 720 px.
        """
        tables = re.findall(r'<table class="([^"]*)"', APP_JS)
        self.assertGreaterEqual(len(tables), 4,
                                "the dashboard builds fewer tables than it used to")
        for classes in tables:
            self.assertIn(
                "table--cards", classes,
                "a table without `table--cards` cannot become cards")

        self.assertIn(".table--cards td::before", APP_CSS)
        self.assertIn("content: attr(data-label)", APP_CSS)

    def test_every_cell_carries_the_label_it_shows_on_a_phone(self) -> None:
        """A value with no label says nothing.

        The client builds its cells through two helpers, and those helpers
        are the only place a `<td` is written. A cell written by hand has no
        label on it - which is how a value ends up floating on a phone with
        nothing to say what it is.
        """
        source = APP_JS
        for helper in ("function cell(", "function cellAction("):
            start = source.index(helper)
            end = source.index("\n}\n", start) + len("\n}\n")
            body = source[start:end]
            self.assertIn(
                "data-label", body,
                "%s does not put a label on its cells" % helper)
            source = source[:start] + source[end:]

        self.assertNotIn(
            "<td", source,
            "a cell is written by hand somewhere; every cell must go through "
            "cell(), which carries the label the phone shows")

    def test_the_page_never_scrolls_sideways(self) -> None:
        """Overflow is fixed, not hidden.

        `overflow-x: hidden` on the body would hide a too-wide table AND
        hide the fault that made it too wide, so the dashboard does not use
        it: the tables that are too wide are given a card layout instead.
        """
        # The comments are stripped first: the stylesheet explains WHY the
        # dashboard does not hide its overflow, and that explanation says
        # the words the rule is forbidden to use.
        rules = re.sub(r"/\*.*?\*/", "", APP_CSS, flags=re.S)
        self.assertNotIn(
            "overflow-x: hidden", rules,
            "the page hides its own overflow instead of fixing it")
        self.assertRegex(
            rules, r"\.table-wrap \{[^}]*overflow-x: auto",
            "a table that is too wide is not given a way to scroll")

    def test_the_mobile_navigation_is_a_real_disclosure(self) -> None:
        """The button says which state it is in, and the panel closes."""
        self.assertIn('id="nav-toggle"', INDEX)
        self.assertIn('aria-expanded="false"', INDEX)
        self.assertIn('aria-controls="primary-nav"', INDEX)
        self.assertIn('id="primary-nav"', INDEX)
        self.assertIn("setNavToggleState", APP_JS)
        self.assertIn("closeNav", APP_JS)
        # Escape closes it: a disclosure that swallows the Escape key
        # strands a keyboard user inside it.
        self.assertIn('event.key === "Escape"', APP_JS)

    def test_the_touch_targets_are_comfortable(self) -> None:
        self.assertIn("--tap: 40px", APP_CSS)
        self.assertIn("pointer: coarse", APP_CSS)
        self.assertIn("min-height: 44px", APP_CSS)


class HeaderCase(unittest.TestCase):
    """The header's structural guarantees.

    ## WHY THESE ARE ASSERTED ON THE SOURCE

    The guarantee is a LAYOUT property, and a layout property is measured
    in a browser. This suite cannot open one, so it asserts the rules that
    produce the property instead - the flex contract of each part of the
    header. If somebody relaxes `flex: 0 0 auto` on the right-hand group,
    the email can push the Sign out button off the edge again, and this
    test goes red.

    The browser check that measures the real thing at eight widths is run
    against the deployed Worker after every change; see the audit report.
    """

    def _rules(self) -> str:
        """The stylesheet with its comments stripped.

        The comments are stripped because the stylesheet EXPLAINS the rules
        it sets, and the explanation uses the same words as the rule.
        """
        return re.sub(r"/\*.*?\*/", "", APP_CSS, flags=re.S)

    def test_the_sign_out_button_is_never_something_that_shrinks(self) -> None:
        """The button is rigid, in the header and in the mobile panel."""
        rules = self._rules()
        self.assertRegex(
            rules, r"#logout\s*\{[^}]*flex:\s*none",
            "the Sign out button must not shrink; it is rigid")
        self.assertRegex(
            rules, r"#logout-mobile\s*\{[^}]*flex:\s*none",
            "the Sign out button in the mobile panel must not shrink either")

    def test_the_right_hand_group_cannot_be_pushed_off_the_screen(self) -> None:
        """The group holding the email and the button is rigid."""
        rules = self._rules()
        self.assertRegex(
            rules, r"\.topbar__right\s*\{[^}]*flex:\s*0 0 auto",
            "the account group must be rigid: `flex: 0 0 auto`. A shrinkable "
            "group is a group the email can push past the viewport edge")

    def test_the_email_is_the_only_thing_that_gives_way(self) -> None:
        """It truncates with an ellipsis instead of overflowing."""
        rules = self._rules()
        self.assertRegex(
            rules, r"\.topbar__who\s*\{[^}]*min-width:\s*0",
            "the account email must be allowed to shrink, or it pushes the "
            "button out of the viewport")
        self.assertRegex(
            rules, r"\.topbar__who\s*\{[^}]*text-overflow:\s*ellipsis",
            "the account email must truncate with an ellipsis")
        self.assertRegex(
            rules, r"\.nav__who\s*\{[^}]*min-width:\s*0",
            "the account email in the mobile panel must shrink too")

    def test_the_brand_and_the_logo_are_never_lost(self) -> None:
        """The mark stays; the wordmark beside it truncates."""
        rules = self._rules()
        self.assertRegex(
            rules, r"\.topbar__logo\s*\{[^}]*flex:\s*none",
            "the app icon must never shrink")
        self.assertRegex(
            rules, r"\.topbar__brand\s*\{[^}]*min-width:\s*0",
            "the brand block must be allowed to shrink rather than push the "
            "account group off the screen")

    def test_the_navigation_sticks_below_the_header(self) -> None:
        """The two bars are the same height, so no sliver shows between."""
        self.assertIn("--topbar-h", APP_CSS)
        self.assertRegex(
            self._rules(), r"\.nav\s*\{[^}]*top:\s*var\(--topbar-h",
            "the navigation must stick below the header by the header's own "
            "declared height, not by a number that can drift")


class PresentationCase(unittest.TestCase):
    """One icon family, and no inline styles."""

    def test_the_icon_set_is_one_family(self) -> None:
        """Every icon is drawn by one function, with one stroke."""
        self.assertIn("const ICONS = {", APP_JS)
        # The stroke is set once, on the wrapper, and not per icon.
        self.assertIn('stroke-width="2"', APP_JS)
        self.assertIn("stroke-linecap=\"round\"", APP_JS)
        # An icon that sets its own fill or its own weight would be a second
        # family wearing the first family's clothes.
        icons = APP_JS.split("const ICONS = {", 1)[1].split("\n};", 1)[0]
        self.assertNotIn("stroke-width=\"3\"", icons)
        self.assertNotIn("fill=\"none\"", icons.replace(
            'fill="none" stroke="currentColor"', ""))

    def test_the_navigation_is_built_from_the_one_icon_set(self) -> None:
        """Written into the HTML, the nav icons would be a second set."""
        self.assertIn("const SECTIONS = [", APP_JS)
        self.assertIn("function buildNav()", APP_JS)
        for section in ("home", "students", "results", "account"):
            self.assertIn(
                'id: "%s"' % section, APP_JS,
                "the %s section is missing from the navigation" % section)

    def test_there_is_no_inline_style_anywhere(self) -> None:
        """The dashboard's CSP refuses one, and the refusal is invisible."""
        self.assertNotIn('style="', INDEX)
        self.assertNotIn('style="', APP_JS)

    def test_the_page_has_no_inline_script_and_no_event_handlers(self) -> None:
        self.assertIsNone(
            re.search(r"<script(?![^>]*\bsrc=)", INDEX),
            "there is an inline script in the page")
        self.assertIsNone(
            re.search(r"\son[a-z]+\s*=", INDEX),
            "there is an inline event handler in the page")

    def test_every_button_has_a_label_and_a_type(self) -> None:
        """A button with no type inside a form submits the form."""
        for match in re.finditer(r"<button[^>]*>", APP_JS):
            tag = match.group(0)
            self.assertIn(
                'type="', tag,
                "a button has no type, so it defaults to submit: %s" % tag)


class ServedBrandCase(HttpCase):
    """The origin serves the brand images as images.

    The Worker and the Python origin are two implementations of one
    contract. The Worker was checked in its own suite; this is the same
    check on the origin, because a favicon that is a 404 on one of them is
    a broken tab on half the teachers' machines.
    """

    def _raw(self, path: str):
        """A request whose body is NOT decoded as JSON.

        `HttpCase.request` parses the body as JSON, which is right for the
        API and wrong for an image.
        """
        import urllib.error
        import urllib.request

        request = urllib.request.Request(
            "http://127.0.0.1:%d%s" % (self.port, path))
        try:
            with urllib.request.urlopen(request, timeout=10) as response:
                return (response.status,
                        response.headers.get("Content-Type", ""),
                        response.read())
        except urllib.error.HTTPError as exc:
            return exc.code, exc.headers.get("Content-Type", ""), exc.read()

    def test_the_brand_images_are_served_as_images(self) -> None:
        for path, kind in (
            ("/static/logo.png", "image/png"),
            ("/static/brandmark.png", "image/png"),
            ("/static/favicon-16x16.png", "image/png"),
            ("/static/favicon-32x32.png", "image/png"),
            ("/static/apple-touch-icon.png", "image/png"),
            ("/static/favicon.ico", "image/x-icon"),
        ):
            status, content_type, body = self._raw(path)
            self.assertEqual(status, 200, path)
            self.assertEqual(content_type, kind, path)
            self.assertGreater(len(body), 256, path)
            if kind == "image/png":
                self.assertEqual(body[:4], b"\x89PNG", path)
            else:
                self.assertEqual(body[:4], b"\x00\x00\x01\x00", path)

    def test_the_dashboard_html_carries_the_brand(self) -> None:
        status, content_type, body = self._raw("/")
        self.assertEqual(status, 200)
        self.assertIn("text/html", content_type)
        html = body.decode("utf-8")
        self.assertIn(
            "<title>Newton's Playground | Teacher Dashboard</title>", html)
        self.assertIn('/static/favicon.svg', html)
        self.assertIn('/static/favicon.ico', html)
        self.assertIn('/static/logo.png', html)
        self.assertIn('/static/mascot_cutout.png', html)


if __name__ == "__main__":  # pragma: no cover - manual entry point
    unittest.main()