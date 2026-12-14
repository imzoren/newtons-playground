/* Newton's Playground — Teacher Dashboard
   ---------------------------------------------------------------------------
   Vanilla JS, no build step, no dependency — the same constraint the backend
   runs under.

   ## WHAT THIS DASHBOARD IS

   A STUDENT PERFORMANCE MONITORING SYSTEM. It answers four questions:

     1. WHO IS IN MY CLASSES?      the student directory
     2. HOW ARE THEY DOING?         each student's performance profile
     3. WHAT HAPPENED?             every official result, in one table
     4. IS MY ACCOUNT OK?           the account page

   It is not a classroom administration platform. There is no class creation,
   no roster editing, no device release, and no class administration of any
   kind: a teacher who wants to see how their students are doing should not have
   to walk past a classroom console to get there.

   ## WHAT IS STILL HERE, AND WHY

   The JOIN CODE. A student joins a class by typing the code the teacher puts
   on the board, and that code belongs to a session - so it is shown on the
   student's own profile, next to the class they belong to, where a teacher who
   is about to run a lesson will already be. Everything else about running a
   classroom is gone from the teacher-facing screens.

   The backend keeps all of it: the class routes, the roster routes, the
   session routes. The MOBILE APP enrols through them and the provisioning
   tools use them. Removing a screen is not removing a mechanism.

   ## THE LANGUAGE IS A TEACHER'S

   A student is a student, not a roster entry. A result is a result, not an
   "official attempt". The number a student types to join a session is a JOIN
   CODE, because that is what it is: it is written on the board and the class
   reads it out. It is not a secret, and nothing in the teacher-facing screens
   asks a teacher to manage PIN codes.

   ## SECURITY NOTES A REVIEWER SHOULD CHECK

   1. The bearer token lives in `sessionStorage`, NOT `localStorage`. It dies
      with the tab, so a shared classroom machine does not keep a teacher
      session open after someone closes it. It is never put in a cookie, so it
      is never sent automatically and cannot be forged cross-site.

   2. Nothing is authorised client-side. Hiding a button is not a control; the
      server refuses what the caller may not do, and the UI just does not offer
      it. Every state-changing request sends `Authorization: Bearer <token>`.

   3. No teacher-supplied id is used to read another teacher's data. Every call
      that names a student passes an id the server itself returned, and the
      server re-checks ownership on every route.

   4. Failures show the server's own message where it has one. The server is
      written deliberately not to distinguish "no such student" from "someone
      else's student", and this file does not try to work around that.

   5. A password typed into the account form is read once, sent once, and
      then forgotten: it is never echoed back, never logged, never put in a
      URL, and never written into this page.
*/
"use strict";

const TOKEN_KEY = "np_teacher_token";
const WHO_KEY = "np_teacher_who";

// How long a single request may take before it is abandoned and reported. The
// server answers in milliseconds on loopback; anything near this is a fault,
// and a fault should look like a fault rather than an unresponsive page.
const REQUEST_TIMEOUT_MS = 15000;

// The shortest password the server will accept. The same rule, the same
// number: the server is what enforces it, and this only tells the teacher
// before they press Save.
const MIN_PASSWORD = 12;
const MAX_PASSWORD = 128;

const RESULTS_FILTER_DEFAULTS = {
  class: "", grade: "", section: "", assessment: "", student: "",
  from: "", to: "",
};

const STUDENT_SORTERS = {
  name: (s) => String(s.student_name ?? ""),
  latest: (s) => Number(s.latest_pct ?? -1),
  average: (s) => Number(s.average_pct ?? -1),
  // The displayed "Last activity" is max(latest_activity_at, last_attempt_at);
  // the sorter must read the same value or the column sorts by a different day
  // than the one it shows.
  activity: (s) => {
    const learning = String(s.latest_activity_at ?? "");
    const attempt = String(s.last_attempt_at ?? "");
    return learning > attempt ? learning : attempt;
  },
};

/**
 * How each sortable column reads its value off a result row.
 *
 * Every key must match a column heading rendered by `paintResults()` - a key
 * with no heading is a sort that silently does nothing, and a heading with no
 * key is a button that throws.
 */
const RESULT_SORTERS = {
  student: (r) => String(r.student_name ?? ""),
  class: (r) => String(r.class_name ?? ""),
  grade: (r) => String(r.student_grade ?? ""),
  section: (r) => String(r.student_section ?? ""),
  assessment: (r) => assessmentKey(r),
  score: (r) => Number(r.pct ?? 0),
  average: (r) => studentAverageFor(r),
  xp: (r) => Number(r.xp_earned ?? 0),
  attempt: (r) => Number(r.attempt_number ?? 0),
  received: (r) => String(r.server_received_at ?? ""),
};

const state = {
  token: null,
  who: null,
  view: "home",
  activeStudentId: null,
  classes: [],
  // The student directory, and the results, are kept in memory so filtering
  // and sorting are decisions about rows already in hand rather than another
  // request. Nothing here is a score the server did not compute; these are
  // the rows it returned.
  students: [],
  results: [],
  studentFilters: { name: "", grade: "", section: "" },
  studentsArchived: false,
  // Bulk-selection state for the directory: student ids ticked via the row
  // checkboxes or "Select all shown". Cleared when the archived/active
  // view flips, because the two lists are disjoint.
  selectedStudents: new Set(),
  studentSort: { key: "name", dir: 1 },
  filters: Object.assign({}, RESULTS_FILTER_DEFAULTS),
  sort: { key: "received", dir: -1 },
  // Separate Learning Activity Performance filters
  learningStudent: null,
  learningClass: null,
  learningClassFilter: "",
  learningLaw: "",
  learningSession: "",
};

/* ------------------------------------------------------------------ http --- */

async function api(method, path, body) {
  const headers = {};
  if (state.token) headers["Authorization"] = "Bearer " + state.token;
  let payload;
  if (body !== undefined && body !== null) {
    headers["Content-Type"] = "application/json";
    payload = JSON.stringify(body);
  }
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), REQUEST_TIMEOUT_MS);
  let res;
  try {
    res = await fetch(path, {
      method,
      headers,
      body: payload,
      cache: "no-store",
      signal: controller.signal,
    });
  } catch (cause) {
    clearTimeout(timer);
    const err = new Error(cause && cause.name === "AbortError"
      ? "The server did not respond in time. Check that it is running."
      : "Could not reach the server.");
    err.status = 0;
    throw err;
  }
  clearTimeout(timer);
  const text = await res.text();
  if (res.status === 401 && state.token) {
    // A 401 is NOT always the end of the session.
    //
    // The account page answers 401 for a wrong CURRENT password, and signing
    // a teacher out of the dashboard because they mistyped it would be
    // absurd. Only the codes that mean "this session is over" end it; the
    // rest are handed back to the caller, which shows the server's own
    // message where the teacher typed it.
    const code = _errorCode(text);
    if (code === "NOT_AUTHENTICATED" || code === "SESSION_EXPIRED") {
      clearSession();
      document.getElementById("app").hidden = true;
      document.getElementById("login-view").hidden = false;
      const err = new Error("Your session ended. Please sign in again.");
      err.status = 401;
      throw err;
    }
  }
  if (!res.ok) {
    let detail = "Request failed (" + res.status + ")";
    try {
      const data = JSON.parse(text);
      detail = (data && data.error && data.error.detail) || detail;
    } catch { /* not JSON; keep the status message */ }
    const err = new Error(detail);
    err.status = res.status;
    throw err;
  }
  if (!text.trim()) return {};
  return JSON.parse(text);
}

/** The error code out of a refusal body, or "" when it is not one. */
function _errorCode(text) {
  try {
    const data = JSON.parse(text);
    return (data && data.error && data.error.code) || "";
  } catch {
    return "";
  }
}

/**
 * A raw-text GET with the session attached. `api()` always parses JSON; a CSV
 * export is not JSON, and parsing it would turn a good file into an error.
 */
async function apiRaw(method, path) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), REQUEST_TIMEOUT_MS);
  let res;
  try {
    res = await fetch(path, {
      method,
      headers: state.token ? { Authorization: "Bearer " + state.token } : {},
      cache: "no-store",
      signal: controller.signal,
    });
  } catch (cause) {
    clearTimeout(timer);
    const err = new Error(cause && cause.name === "AbortError"
      ? "The server did not respond in time. Check that it is running."
      : "Could not reach the server.");
    err.status = 0;
    throw err;
  }
  clearTimeout(timer);
  const text = await res.text();
  if (res.status === 401 && state.token) {
    const code = _errorCode(text);
    if (code === "NOT_AUTHENTICATED" || code === "SESSION_EXPIRED") {
      clearSession();
      document.getElementById("app").hidden = true;
      document.getElementById("login-view").hidden = false;
      const err = new Error("Your session ended. Please sign in again.");
      err.status = 401;
      throw err;
    }
  }
  if (!res.ok) {
    let detail = "Request failed (" + res.status + ")";
    try {
      const data = JSON.parse(text);
      detail = (data && data.error && data.error.detail) || detail;
    } catch { /* not JSON; keep the status message */ }
    const err = new Error(detail);
    err.status = res.status;
    throw err;
  }
  return text;
}

/* ---------------------------------------------------------------- session --- */

function saveSession(token, teacher) {
  state.token = token;
  state.who = teacher || null;
  try {
    sessionStorage.setItem(TOKEN_KEY, token);
    if (teacher) sessionStorage.setItem(WHO_KEY, JSON.stringify(teacher));
  } catch {
    // Private mode. In-memory only, which is the safer fallback anyway.
  }
}

function restoreSession() {
  try {
    const t = sessionStorage.getItem(TOKEN_KEY);
    const w = sessionStorage.getItem(WHO_KEY);
    if (t) state.token = t;
    if (w) state.who = JSON.parse(w);
  } catch { /* ignore */ }
  return Boolean(state.token);
}

function clearSession() {
  state.token = null;
  state.who = null;
  state.activeStudentId = null;
  state.classes = [];
  state.students = [];
  state.results = [];
  try {
    sessionStorage.removeItem(TOKEN_KEY);
    sessionStorage.removeItem(WHO_KEY);
  } catch { /* ignore */ }
}

function setLoginError(msg) {
  const el = document.getElementById("login-error");
  el.textContent = msg;
  el.hidden = false;
}

function hideLoginError() {
  document.getElementById("login-error").hidden = true;
}

function handleLogin(event) {
  event.preventDefault();
  const username = document.getElementById("username").value.trim();
  const password = document.getElementById("password").value;
  if (!username || !password) {
    setLoginError("Enter both your username and password.");
    return;
  }

  const button = document.getElementById("login-button");
  button.disabled = true;
  button.textContent = "Signing in…";
  api("POST", "/v1/teacher/login", { username, password })
    .then((data) => {
      // The server returns its session and its public teacher record. It does
      // not echo the password hash or anything else, so what is kept is only
      // what it handed over.
      saveSession(data.access_token, data.teacher || null);
      document.getElementById("login-error").hidden = true;
      document.getElementById("login-form").reset();
      enterApp();
    })
    .catch((err) => setLoginError(err.message || "Sign in failed."))
    .finally(() => {
      button.disabled = false;
      button.textContent = "Sign in";
    });
}

async function handleLogout() {
  try { await api("POST", "/v1/teacher/logout"); } catch { /* already gone */ }
  clearSession();
  document.getElementById("app").hidden = true;
  document.getElementById("login-view").hidden = false;
}

function enterApp() {
  document.getElementById("login-view").hidden = true;
  document.getElementById("app").hidden = false;
  const who = state.who;
  const identity = (who && (who.username || who.email)) ? (who.username || who.email) : "";
  document.getElementById("who").textContent = identity;
  // The same identity, in the mobile navigation panel. On a phone the header
  // has room for the logo, the title and the menu button, and nothing else.
  const mobileWho = document.getElementById("who-mobile");
  if (mobileWho) mobileWho.textContent = identity;
  state.view = "home";
  render();
}

/* ------------------------------------------------------------- rendering --- */

const view = () => document.getElementById("view");

function esc(s) {
  // Everything from the server goes through here. A student display name comes
  // from a teacher's keyboard, so it must never be able to inject markup.
  return String(s === null || s === undefined ? "" : s)
    .replace(/&/g, "&amp;").replace(/</g, "&lt;")
    .replace(/>/g, "&gt;").replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

function pct(n) { return (n === null || n === undefined) ? "—" : n + "%"; }

/**
 * THE ICONS, drawn rather than typed.
 *
 * ## ONE FAMILY, ONE WEIGHT
 *
 * Every icon is an outline: a 24x24 box, a 2px stroke, round caps and joins,
 * no fills. A filled icon beside an outlined one makes a set read as two
 * sets, so the stroke is set ONCE, here, rather than per icon.
 *
 * The size is a parameter, because an icon in a chip and an icon on a
 * navigation button are not the same size - and a set drawn at one size and
 * scaled by the stylesheet looks wrong at the others.
 *
 * ## WHY THEY ARE INLINE SVG AND NOT A FONT
 *
 * An icon font is an extra download and an extra failure mode (the page
 * renders with boxes where the icons should be), and it cannot inherit the
 * colour of the text it sits in. Inline SVG inherits `currentColor`, so an
 * icon in a chip is the chip's colour, and one in a button is the button's.
 */
const ICONS = {
  // --- the four sections ---
  home: '<path d="m3 9 9-7 9 7v11a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>'
    + '<polyline points="9 22 9 12 15 12 15 22"/>',
  users: '<path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/>'
    + '<circle cx="9" cy="7" r="4"/>'
    + '<path d="M22 21v-2a4 4 0 0 0-3-3.87"/>'
    + '<path d="M16 3.13a4 4 0 0 1 0 7.75"/>',
  "clipboard-list": '<rect width="8" height="4" x="8" y="2" rx="1"/>'
    + '<path d="M16 4h2a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h2"/>'
    + '<path d="m9 14 2 2 4-4"/>',
  "user-round": '<circle cx="12" cy="8" r="5"/><path d="M20 21a8 8 0 1 0-16 0"/>',

  // --- the numbers on the home screen ---
  grid: '<rect width="7" height="7" x="3" y="3" rx="1"/>'
    + '<rect width="7" height="7" x="14" y="3" rx="1"/>'
    + '<rect width="7" height="7" x="14" y="14" rx="1"/>'
    + '<rect width="7" height="7" x="3" y="14" rx="1"/>',
  badge: '<circle cx="12" cy="8" r="6"/>'
    + '<path d="m15.5 12.9 1.5 8.5a.5.5 0 0 1-.8.5l-3.6-2.7a1 1 0 0 0-1.2 0'
    + 'l-3.6 2.7a.5.5 0 0 1-.8-.5l1.5-8.5"/>',
  gauge: '<path d="m12 14 4-4"/><path d="M3.3 19a10 10 0 1 1 17.4 0"/>',
  trend: '<polyline points="22 7 13.5 15.5 8.5 10.5 2 17"/>'
    + '<polyline points="16 7 22 7 22 13"/>',
  zap: '<polygon points="13 2 3 14 12 14 11 22 21 10 12 10 13 2"/>',
  clock: '<circle cx="12" cy="12" r="10"/><polyline points="12 6 12 12 16 14"/>',
  calendar: '<path d="M8 2v4"/><path d="M16 2v4"/>'
    + '<rect width="18" height="18" x="3" y="4" rx="2"/><path d="M3 10h18"/>',

  // --- the states ---
  check: '<path d="M20 6 9 17l-5-5"/>',
  warn: '<path d="m21.7 18-8-14a2 2 0 0 0-3.5 0l-8 14A2 2 0 0 0 4 21h16'
    + 'a2 2 0 0 0 1.7-3"/><path d="M12 9v4"/><path d="M12 17h.01"/>',

  // --- the actions ---
  search: '<circle cx="11" cy="11" r="8"/><path d="m21 21-4.3-4.3"/>',
  filter: '<polygon points="22 3 2 3 10 12.46 10 19 14 21 14 12.46 22 3"/>',
  download: '<path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/>'
    + '<polyline points="7 10 12 15 17 10"/><line x1="12" x2="12" y1="15" y2="3"/>',
  sort: '<path d="m21 16-4 4-4-4"/><path d="M17 20V4"/>'
    + '<path d="m3 8 4-4 4 4"/><path d="M7 4v16"/>',
  chart: '<path d="M3 3v16a2 2 0 0 0 2 2h16"/><path d="M18 17V9"/>'
    + '<path d="M13 17V5"/><path d="M8 17v-3"/>',
  key: '<circle cx="7.5" cy="15.5" r="5.5"/><path d="m21 2-9.6 9.6"/>'
    + '<path d="m15.5 7.5 3 3L22 7l-3-3"/>',
  eye: '<path d="M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7-10-7-10-7Z"/>'
    + '<circle cx="12" cy="12" r="3"/>',
  "eye-off": '<path d="M10.7 5.1A10.4 10.4 0 0 1 12 5c6.5 0 10 7 10 7'
    + 'a13.2 13.2 0 0 1-1.7 2.7"/><path d="M6.6 6.6A13.5 13.5 0 0 0 2 12s3.5 7 10 7'
    + 'a9.7 9.7 0 0 0 5.4-1.6"/><path d="M14.1 14.1a3 3 0 1 1-4.2-4.2"/>'
    + '<line x1="2" x2="22" y1="2" y2="22"/>',
  "log-out": '<path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4"/>'
    + '<polyline points="16 17 21 12 16 7"/><line x1="21" x2="9" y1="12" y2="12"/>',
  "arrow-left": '<path d="m12 19-7-7 7-7"/><path d="M19 12H5"/>',
  copy: '<rect width="14" height="14" x="8" y="8" rx="2"/>'
    + '<path d="M4 16c-1.1 0-2-.9-2-2V4c0-1.1.9-2 2-2h10c1.1 0 2 .9 2 2"/>',
  play: '<polygon points="6 3 20 12 6 21 6 3"/>',
  refresh: '<path d="M3 12a9 9 0 0 1 9-9 9.75 9.75 0 0 1 6.7 2.7L21 8"/>'
    + '<path d="M21 3v5h-5"/><path d="M21 12a9 9 0 0 1-9 9 9.75 9.75 0 0 1-6.7-2.7L3 16"/>'
    + '<path d="M8 16H3v5"/>',
  document: '<path d="M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7Z"/>'
    + '<path d="M14 2v4a2 2 0 0 0 2 2h4"/><path d="M10 9H8"/><path d="M16 13H8"/>'
    + '<path d="M16 17H8"/>',
};

function icon(name, size) {
  const body = ICONS[name];
  if (!body) return "";
  const px = size || 16;
  return '<svg viewBox="0 0 24 24" width="' + px + '" height="' + px + '"'
    + ' fill="none" stroke="currentColor" stroke-width="2"'
    + ' stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">'
    + body + "</svg>";
}

function statusChip(s) {
  const map = {
    active: ["ok", "Live now", "check"],
    open: ["info", "Open", "check"],
    scheduled: ["info", "Scheduled", "clock"],
    closed: ["bad", "Closed", "warn"],
    revoked: ["bad", "Ended", "warn"],
    expired: ["warn", "Expired", "clock"],
  };
  const found = map[s] || ["info", esc(s), "clock"];
  return '<span class="chip chip--' + found[0] + '">'
    + icon(found[2]) + esc(found[1]) + "</span>";
}

/** How a student is enrolled, in the teacher's words. */
function enrollmentChip(student) {
  if (!student.student_id) {
    return '<span class="chip chip--warn">' + icon("warn") + "Waiting</span>";
  }
  if (Number(student.active_device_count || 0) > 0) {
    return '<span class="chip chip--ok">' + icon("check") + "Enrolled</span>";
  }
  return '<span class="chip chip--info">' + icon("clock") + "Not linked</span>";
}

function renderNav() {
  document.querySelectorAll(".nav__item").forEach((b) => {
    const active = (b.dataset.view === "students")
      ? (state.view === "students" || state.view === "student")
      : (b.dataset.view === state.view);
    b.classList.toggle("is-active", active);
  });
}

/**
 * THE FOUR SECTIONS.
 *
 * ## WHY THEY ARE BUILT HERE AND NOT WRITTEN INTO THE HTML
 *
 * So that the dashboard has ONE set of icons. The navigation and the rest of
 * the interface draw from the same table of paths at the same weight, so the
 * mark beside "Students" and the mark on the Students statistic are the same
 * drawing. Written into the HTML, the two would be two copies that drift.
 *
 * ## THE MOBILE PANEL
 *
 * On a phone the four sections do not fit in a row beside the brand and the
 * account, so they drop from the header as a panel instead. The panel is
 * closed by default and is opened by the one button that says so; Escape
 * closes it, and choosing a section closes it.
 */
const SECTIONS = [
  { id: "home", label: "Home", icon: "home" },
  { id: "students", label: "Students", icon: "users" },
  { id: "results", label: "Results", icon: "clipboard-list" },
  { id: "learning", label: "Learning Activity", icon: "clipboard-list" },
  { id: "account", label: "Account", icon: "user-round" },
];

function buildNav() {
  const host = document.querySelector("#primary-nav .nav__items");
  if (!host) return;
  host.innerHTML = SECTIONS.map((section) => {
    return '<button class="nav__item' + (section.id === "home" ? " is-active" : "")
      + '" data-view="' + section.id + '" type="button">'
      + icon(section.icon, 17)
      + "<span>" + esc(section.label) + "</span></button>";
  }).join("");
  host.querySelectorAll(".nav__item").forEach((button) => {
    button.addEventListener("click", () => {
      closeNav();
      show(button.dataset.view);
    });
  });
}

/** Whether the mobile navigation panel is open. */
function navIsOpen() {
  return document.body.classList.contains("nav-open");
}

/** Open the mobile navigation panel and tell the button that it is open. */
function openNav() {
  document.body.classList.add("nav-open");
  setNavToggleState(true);
}

/** Close the mobile navigation panel. */
function closeNav() {
  if (!navIsOpen()) return;
  document.body.classList.remove("nav-open");
  setNavToggleState(false);
}

/**
 * The button that opens the panel says which state it is in.
 *
 * `aria-expanded` is what a screen reader announces, and the label is what
 * a teacher who cannot see the panel state reads - so both are kept true.
 */
function setNavToggleState(open) {
  const toggle = document.getElementById("nav-toggle");
  if (!toggle) return;
  toggle.setAttribute("aria-expanded", open ? "true" : "false");
  toggle.setAttribute("aria-label",
    open ? "Close the navigation menu" : "Open the navigation menu");
}

function loading(msg) {
  view().innerHTML = '<p class="loading">' + esc(msg) + "</p>"
    + '<div class="skeleton"></div><div class="skeleton"></div><div class="skeleton"></div>';
}

function failure(msg) {
  view().innerHTML = '<div class="card"><div class="empty"><strong>'
    + "Something went wrong</strong>" + esc(msg) + "</div></div>";
}

function emptyCard(title, body, actionHtml) {
  return '<div class="empty"><strong>' + esc(title) + "</strong>"
    + esc(body) + (actionHtml || "") + "</div>";
}

function shortTime(iso) {
  if (!iso) return "—";
  const d = new Date(iso);
  if (isNaN(d)) return iso;
  return d.toLocaleString(undefined,
    { month: "short", day: "numeric", hour: "2-digit", minute: "2-digit" });
}

function dateOnly(iso) {
  if (!iso) return "—";
  const d = new Date(iso);
  if (isNaN(d)) return String(iso).slice(0, 10);
  return d.toLocaleDateString(undefined, { year: "numeric", month: "short", day: "numeric" });
}

/** The law a result belongs to, in the words the app itself uses. */
function lawLabel(lawId) {
  const map = {
    first: "Newton's First Law",
    second: "Newton's Second Law",
    third: "Newton's Third Law",
  };
  return map[String(lawId)] || String(lawId || "—");
}

/** The assessment a result belongs to: a law AND a lesson, which are one
 *  thing to a teacher and two columns in the table. */
function assessmentLabel(r) {
  const lesson = "Lesson " + (r.session_no === null || r.session_no === undefined
    ? "—" : r.session_no);
  return lesson;
}

/** The key that identifies an assessment for filtering and sorting. */
function assessmentKey(r) {
  return String(r.law_id ?? "") + "|" + String(r.session_no ?? "");
}

/** The score the server computed, as a count and a percentage. */
function scoreLabel(r) {
  const total = r.total_count;
  const correct = r.correct_count;
  // A row without a count is shown as the percentage it does have rather than
  // as a fabricated denominator: the table must never imply there were ten.
  if (total === null || total === undefined
      || correct === null || correct === undefined) {
    return pct(r.pct);
  }
  return correct + "/" + total + " (" + pct(r.pct) + ")";
}

/** Distinct, sorted values of one field, for a filter menu. */
function distinctOptions(rows, field) {
  const seen = new Set();
  for (const r of rows) {
    const v = r[field];
    if (v !== null && v !== undefined && String(v) !== "") seen.add(String(v));
  }
  return Array.from(seen).sort((a, b) => a.localeCompare(b, undefined,
    { numeric: true, sensitivity: "base" }));
}

/**
 * One labelled control in the filter bar.
 *
 * `iconName` puts a mark inside the control - a magnifier in a search box -
 * as a sibling of the input rather than as a background image. A background
 * image would have to be a `data:` URL, and the dashboard's
 * Content-Security-Policy is `default-src 'self'` with no `data:` - so the
 * browser would refuse to paint it and the field would look empty.
 */
function filterControl(id, label, inner, extraClass, iconName) {
  const field = iconName
    ? '<span class="filter__field">' + icon(iconName, 15) + inner + "</span>"
    : inner;
  return '<label class="filter' + (extraClass ? " " + extraClass : "")
    + '" for="' + id + '"><span class="filter__label">' + esc(label) + "</span>"
    + field + "</label>";
}

/**
 * A select of the distinct values of one field.
 *
 * The options are either plain strings, or `{id, label}` pairs where the
 * value on the wire is not the text on the screen - a class id, or an
 * assessment key made of a law and a lesson.
 */
function filterSelect(id, label, options, value, allLabel) {
  let html = '<select id="' + id + '"><option value="">'
    + esc(allLabel) + "</option>";
  for (const option of options) {
    const optionId = (option && typeof option === "object")
      ? String(option.id) : String(option);
    const optionLabel = (option && typeof option === "object")
      ? String(option.label) : String(option);
    html += '<option value="' + esc(optionId) + '"'
      + (optionId === String(value) ? " selected" : "") + ">"
      + esc(optionLabel) + "</option>";
  }
  return filterControl(id, label, html + "</select>");
}

/**
 * A table cell, carrying the label it will show on a phone.
 *
 * On a narrow screen every table becomes a list of cards, and a bare "75%"
 * floating on its own says nothing. So each cell carries its own label in
 * `data-label`, which the stylesheet reads: the label shown on a phone and
 * the heading shown on a desktop are the same string, and they cannot drift
 * apart the way two separately-written lists would.
 */
function cell(label, content, extraClass) {
  return "<td" + (extraClass ? ' class="' + extraClass + '"' : "")
    + ' data-label="' + esc(label) + '">' + content + "</td>";
}

/**
 * The cell that holds the row's ACTIONS rather than a value.
 *
 * On a phone the row is a card whose values are right aligned, so the
 * actions have to be marked: otherwise they line up with the labels on the
 * left and read as one more value.
 */
function cellAction(content) {
  return '<td class="cell--action" data-label="">' + content + "</td>";
}

/** The sortable column headings, with the current order marked. */
function sortHead(key, label, numeric) {
  const on = state.sort.key === key;
  const arrow = on ? (state.sort.dir === 1 ? " ▲" : " ▼") : "";
  return '<th' + (numeric ? ' class="num"' : "") + '>'
    + '<button class="th-sort" data-sort="' + key + '" type="button">'
    + esc(label) + '<span class="th-sort__mark" aria-hidden="true">'
    + arrow + "</span>"
    + (on ? '<span class="visually-hidden"> (sorted '
        + (state.sort.dir === 1 ? "ascending" : "descending") + ")</span>" : "")
    + "</button></th>";
}

/* ----------------------------------------------------------- view: home ---- */

/**
 * THE HOME SCREEN: what is happening across the teacher's students.
 *
 * ## WHAT IS ON IT
 *
 * Five numbers - how many students, how many groups they teach, how many
 * assessments have been completed, how many results have been verified, and
 * how the students are doing overall - then the latest activity, then the
 * students whose averages are lowest.
 *
 * ## THE LOWEST AVERAGES
 *
 * It is a RANKING, not a judgement: the server's own scores, lowest first,
 * with the numbers next to them. No student is labelled "at risk" or "on
 * track" by a rule the project cannot support - a teacher knows their
 * students, and this is the list to start with.
 */
async function renderHome() {
  state.view = "home";
  renderNav();
  loading("Loading your dashboard…");
  let summary, students = [];
  try {
    const [sum, dir] = await Promise.all([
      api("GET", "/v1/dashboard/summary"),
      api("GET", "/v1/dashboard/students"),
    ]);
    summary = sum.summary || {};
    students = (dir && dir.students) || [];
  } catch (err) {
    failure(err.message || "Could not load your dashboard.");
    return;
  }
  state.students = students;

  // Every number below comes from those two responses. Nothing is cached,
  // nothing is invented, and a failed read shows an error rather than a zero
  // that would read as "you have no students".
  const groups = new Set();
  let enrolled = 0;
  for (const s of students) {
    if (s.student_grade || s.student_section) {
      groups.add(String(s.student_grade || "") + "|" + String(s.student_section || ""));
    }
    if (Number(s.active_device_count || 0) > 0) enrolled += 1;
  }
  const stats = [
    { icon: "users", label: "Total Enrolled Students", value: summary.students,
      hint: "with a device linked" },
    { icon: "grid", label: "Grade / Section Groups",
      value: summary.groups === undefined ? groups.size : summary.groups,
      hint: "across your classes" },
    { icon: "clipboard-list", label: "Official Assessments",
      value: summary.assessments_completed, hint: "lessons completed" },
    { icon: "badge", label: "Verified Results", value: summary.results,
      hint: "server-scored submissions" },
  ];
  if (summary.average_pct !== null && summary.average_pct !== undefined) {
    stats.push({ icon: "gauge", label: "Overall Student Performance",
      value: pct(summary.average_pct), hint: "average of every verified result" });
  }

  let html = '<div class="stats">';
  for (const s of stats) {
    html += '<div class="stat"><div class="stat__top">'
      + '<div class="stat__label">' + esc(s.label) + "</div>"
      + '<span class="stat__icon">' + icon(s.icon) + "</span></div>"
      + '<div class="stat__value">'
      + esc((s.value === undefined || s.value === null) ? "—" : s.value)
      + '</div><div class="stat__hint">' + esc(s.hint) + "</div></div>";
  }
  html += "</div>";

  // The recent activity. It is the answer to "has anything happened?", so it
  // names the student, the class, the assessment and the score - everything a
  // teacher would say out loud about a result.
  const recent = Array.isArray(summary.recent) ? summary.recent : [];
  html += '<div class="card"><div class="section-head"><div class="section-head__title">'
    + "<h2>Recent assessment activity</h2>"
    + '<span class="section-head__count">' + recent.length
    + (recent.length === 1 ? " latest result" : " latest results")
    + "</span></div></div>";
  if (!recent.length) {
    html += emptyCard("No results yet",
      "Results appear here as soon as a student completes a Progress Check and "
      + "their device syncs.");
  } else {
    html += '<div class="table-wrap"><table class="table--records table--cards">'
      + "<thead><tr>"
      + "<th>Student</th><th>Grade &amp; Section</th><th>Class</th>"
      + "<th>Assessment</th><th>Score</th><th class=\"num\">%</th>"
      + "<th>Submitted</th></tr></thead><tbody>";
    for (const r of recent) {
      html += "<tr>"
        + cell("Student", esc(r.student_name || "—"))
        + cell("Grade & Section", esc(r.student_grade || "—")
          + (r.student_section ? " · " + esc(r.student_section) : ""))
        + cell("Class", esc(r.class_name || "—"))
        + cell("Assessment", esc(assessmentLabel(r))
          + '<div class="subtle">' + esc(lawLabel(r.law_id)) + "</div>")
        + cell("Score", esc(scoreLabel(r)), "num")
        + cell("%", esc(pct(r.pct)), "num")
        + cell("Submitted", esc(shortTime(r.server_received_at)), "nowrap")
        + "</tr>";
    }
    html += "</tbody></table></div>";
  }
  html += "</div>";

  // The students whose averages are lowest. A ranking of the server's own
  // scores, and nothing more.
  const ranked = students
    .filter((s) => s.student_id && s.average_pct !== null
      && s.average_pct !== undefined)
    .sort((a, b) => Number(a.average_pct) - Number(b.average_pct))
    .slice(0, 5);
  if (ranked.length) {
    html += '<div class="card"><div class="section-head"><div class="section-head__title">'
      + "<h2>Lowest averages</h2>"
      + '<span class="section-head__count">server scores, lowest first</span></div></div>'
      + '<div class="table-wrap"><table class="table--records table--cards"><thead><tr>'
      + "<th>Student</th><th>Grade &amp; Section</th>"
      + '<th class="num">Assessments</th><th class="num">Average</th>'
      + '<th class="num">Latest</th><th></th></tr></thead><tbody>';
    for (const s of ranked) {
      html += "<tr>"
        + cell("Student", esc(s.student_name || "—"))
        + cell("Grade & Section", esc(s.student_grade || "—")
          + (s.student_section ? " · " + esc(s.student_section) : ""))
        + cell("Assessments", esc(s.attempts || 0), "num")
        + cell("Average", esc(pct(s.average_pct)), "num")
        + cell("Latest", esc(pct(s.latest_pct)), "num")
        + cellAction(s.student_id
          ? '<button class="btn btn--small btn--quiet" data-student="' + esc(s.student_id)
            + '" type="button">Profile</button>'
          : '<span class="subtle">not linked</span>')
        + "</tr>";
    }
    html += "</tbody></table></div></div>";
  }

  view().innerHTML = html;
}

/* -------------------------------------------------------- view: students --- */

/**
 * THE STUDENT DIRECTORY.
 *
 * The unit this dashboard reads is the student, so this is a list of students:
 * who they are, which group they are in, how many assessments they have done
 * and how they are doing in them.
 *
 * ## ORGANISED BY GRADE AND SECTION
 *
 * The groups are the teacher's groups - "Grade 9 · St. Lucia" - because that
 * is how a teacher thinks about a class. The sort applies to the students
 * inside each group.
 */
/* ------------------------------------------------- student management --- */

/** A small modal on the review dialog's pattern, for one management action. */
function studentDialog(title, bodyHtml) {
  const dlg = document.createElement("dialog");
  dlg.className = "dialog";
  dlg.innerHTML = "<h3>" + esc(title) + "</h3>" + bodyHtml;
  document.body.appendChild(dlg);
  dlg.showModal();
  const close = () => { dlg.close(); dlg.remove(); };
  dlg.querySelectorAll("[data-close]").forEach((b) => b.addEventListener("click", close));
  return { dlg, close };
}

function refreshStudentViews(studentId) {
  if (state.view === "student" && String(state.activeStudentId) === String(studentId)) {
    return renderStudentProfile(studentId);
  }
  return renderStudents();
}

function openEditStudentDialog(target) {
  const id = target.getAttribute("data-edit-student");
  const { dlg, close } = studentDialog("Edit student",
    '<label for="edit-name">Full name</label>'
    + '<input id="edit-name" maxlength="120" value="'
    + esc(target.getAttribute("data-edit-name") || "") + '">'
    + '<label for="edit-grade">Grade level</label>'
    + '<input id="edit-grade" maxlength="16" value="'
    + esc(target.getAttribute("data-edit-grade") || "") + '">'
    + '<label for="edit-section">Section</label>'
    + '<input id="edit-section" maxlength="64" value="'
    + esc(target.getAttribute("data-edit-section") || "") + '">'
    + '<p id="edit-error" class="msg msg--error" role="alert" hidden></p>'
    + '<div class="dialog__actions">'
    + '<button class="btn btn--quiet" data-close type="button">Cancel</button>'
    + '<button class="btn btn--small" id="edit-save" type="button">Save changes</button>'
    + "</div>");
  dlg.querySelector("#edit-save").addEventListener("click", async () => {
    const errEl = dlg.querySelector("#edit-error");
    const payload = {
      display_name: dlg.querySelector("#edit-name").value.trim(),
      grade: dlg.querySelector("#edit-grade").value.trim(),
      section: dlg.querySelector("#edit-section").value.trim(),
    };
    if (!payload.display_name || !payload.grade || !payload.section) {
      errEl.textContent = "Full name, grade and section are all required.";
      errEl.hidden = false;
      return;
    }
    try {
      await api("PATCH", "/v1/dashboard/students/" + id, payload);
      close();
      await refreshStudentViews(id);
    } catch (err) {
      errEl.textContent = err.message || "Could not save those changes.";
      errEl.hidden = false;
    }
  });
}

function confirmArchiveStudent(id, name) {
  const { dlg, close } = studentDialog("Archive student",
    '<p class="dialog__body">Archive <strong>' + esc(name || "this student")
    + "</strong>? They will disappear from the active directory. Every result, "
    + "activity and registration detail is preserved, and the student can be "
    + "restored at any time.</p>"
    + '<p id="archive-error" class="msg msg--error" role="alert" hidden></p>'
    + '<div class="dialog__actions">'
    + '<button class="btn btn--quiet" data-close type="button">Cancel</button>'
    + '<button class="btn btn--small" id="archive-confirm" type="button">Archive student</button>'
    + "</div>");
  dlg.querySelector("#archive-confirm").addEventListener("click", async () => {
    const errEl = dlg.querySelector("#archive-error");
    try {
      await api("POST", "/v1/dashboard/students/" + id + "/archive", {});
      close();
      await refreshStudentViews(id);
    } catch (err) {
      errEl.textContent = err.message || "Could not archive this student.";
      errEl.hidden = false;
    }
  });
}

async function restoreStudent(id) {
  try {
    await api("POST", "/v1/dashboard/students/" + id + "/restore", {});
    await refreshStudentViews(id);
  } catch (err) {
    failure(err.message || "Could not restore this student.");
  }
}

function confirmDeleteStudent(id, name, code) {
  const { dlg, close } = studentDialog("Delete student permanently",
    '<p class="dialog__body">Permanently delete <strong>' + esc(name || "this student")
    + "</strong>" + (code ? ' (Student ID <strong>' + esc(code) + "</strong>)" : "") + "? "
    + "This permanently deletes the account <strong>and all of its associated "
    + "learning records</strong> — attempts, scores, activities and device "
    + "credentials. It cannot be undone.</p>"
    + '<label for="delete-confirm">Type the student\'s full name to confirm</label>'
    + '<input id="delete-confirm" autocomplete="off" spellcheck="false" placeholder="'
    + esc(name || "") + '">'
    + '<p id="delete-error" class="msg msg--error" role="alert" hidden></p>'
    + '<div class="dialog__actions">'
    + '<button class="btn btn--quiet" data-close type="button">Cancel</button>'
    + '<button class="btn btn--small btn--danger" id="delete-confirm-btn" type="button" disabled>'
    + "Delete permanently</button>"
    + "</div>");
  const input = dlg.querySelector("#delete-confirm");
  const confirmBtn = dlg.querySelector("#delete-confirm-btn");
  input.addEventListener("input", () => {
    confirmBtn.disabled = input.value.trim() !== (name || "");
  });
  confirmBtn.addEventListener("click", async () => {
    const errEl = dlg.querySelector("#delete-error");
    confirmBtn.disabled = true;
    try {
      await api("DELETE", "/v1/dashboard/students/" + id, { confirm_name: input.value.trim() });
      close();
      state.activeStudentId = null;
      await renderStudents();
      toast("Student deleted.", "ok");
    } catch (err) {
      confirmBtn.disabled = false;
      errEl.textContent = err.message || "Could not delete this student.";
      errEl.hidden = false;
    }
  });
  input.focus();
}


function selectedStudentRows() {
  return (state.students || []).filter(
    (s) => s.student_id && state.selectedStudents.has(String(s.student_id)));
}

function updateBulkBar() {
  const n = state.selectedStudents.size;
  const countEl = document.getElementById("bulk-count");
  if (countEl) {
    countEl.textContent = "Selected: " + n + (n === 1 ? " student" : " students");
  }
  const arch = document.querySelector("[data-bulk-archive]");
  const del = document.querySelector("[data-bulk-delete]");
  if (arch) arch.disabled = n === 0;
  if (del) del.disabled = n === 0;
  const sa = document.getElementById("select-all-students");
  if (sa) {
    const visibleIds = filteredStudents().map((s) => String(s.student_id));
    const selVisible = visibleIds.filter((id) => state.selectedStudents.has(id)).length;
    sa.checked = visibleIds.length > 0 && selVisible === visibleIds.length;
    sa.indeterminate = selVisible > 0 && selVisible < visibleIds.length;
  }
}

function bulkResultToast(out, verb) {
  const failed = (out.results || []).filter((r) => !r.ok);
  const firstFail = failed[0];
  const msg = verb + ": " + out.succeeded + " done"
    + (out.failed ? ", " + out.failed + " could not be done"
      + (firstFail ? " (first: " + (firstFail.detail || firstFail.code || "error") + ")" : "") : "");
  toast(msg, out.failed ? "warn" : "ok");
}

function confirmBulkArchive() {
  const rowsSel = selectedStudentRows();
  if (!rowsSel.length) return;
  const names = rowsSel.slice(0, 5).map((s) => esc(s.student_name || "?")).join(", ")
    + (rowsSel.length > 5 ? "…" : "");
  const { dlg, close } = studentDialog("Archive " + rowsSel.length + " students",
    '<p class="dialog__body">Archive <strong>' + names + "</strong>? They "
    + "disappear from the active directory. All results and history are "
    + "preserved, and they can be restored at any time.</p>"
    + '<p id="bulk-error" class="msg msg--error" role="alert" hidden></p>'
    + '<div class="dialog__actions">'
    + '<button class="btn btn--quiet" data-close type="button">Cancel</button>'
    + '<button class="btn btn--small" id="bulk-archive-confirm" type="button">Archive selected</button>'
    + "</div>");
  dlg.querySelector("#bulk-archive-confirm").addEventListener("click", async () => {
    const errEl = dlg.querySelector("#bulk-error");
    const btn = dlg.querySelector("#bulk-archive-confirm");
    btn.disabled = true;
    btn.textContent = "Working…";
    try {
      const out = await api("POST", "/v1/dashboard/students/bulk", {
        action: "archive",
        student_ids: rowsSel.map((s) => Number(s.student_id)),
      });
      close();
      state.selectedStudents.clear();
      await renderStudents();
      bulkResultToast(out, "Archived");
    } catch (err) {
      btn.disabled = false;
      btn.textContent = "Archive selected";
      errEl.textContent = err.message || "Could not archive the selected students.";
      errEl.hidden = false;
    }
  });
}

function confirmBulkDelete() {
  const rowsSel = selectedStudentRows();
  if (!rowsSel.length) return;
  const names = rowsSel.slice(0, 5).map((s) => esc(s.student_name || "?")).join(", ")
    + (rowsSel.length > 5 ? "…" : "");
  const { dlg, close } = studentDialog("Delete " + rowsSel.length + " students permanently",
    '<p class="dialog__body">Permanently delete <strong>' + names + "</strong>? "
    + "Each account <strong>and all of its associated learning records</strong> "
    + "— attempts, scores, activities and device credentials — will be "
    + "deleted. This cannot be undone.</p>"
    + '<label for="bulk-delete-confirm">Type DELETE to confirm</label>'
    + '<input id="bulk-delete-confirm" autocomplete="off" spellcheck="false" placeholder="DELETE">'
    + '<p id="bulk-error" class="msg msg--error" role="alert" hidden></p>'
    + '<div class="dialog__actions">'
    + '<button class="btn btn--quiet" data-close type="button">Cancel</button>'
    + '<button class="btn btn--small btn--danger" id="bulk-delete-btn" type="button" disabled>Delete selected</button>'
    + "</div>");
  const input = dlg.querySelector("#bulk-delete-confirm");
  const btn = dlg.querySelector("#bulk-delete-btn");
  input.addEventListener("input", () => {
    btn.disabled = input.value.trim() !== "DELETE";
  });
  btn.addEventListener("click", async () => {
    const errEl = dlg.querySelector("#bulk-error");
    btn.disabled = true;
    btn.textContent = "Working…";
    try {
      const out = await api("POST", "/v1/dashboard/students/bulk", {
        action: "delete",
        confirm: "DELETE",
        student_ids: rowsSel.map((s) => Number(s.student_id)),
      });
      close();
      state.selectedStudents.clear();
      await renderStudents();
      bulkResultToast(out, "Deleted eligible students");
    } catch (err) {
      btn.disabled = false;
      btn.textContent = "Delete selected";
      errEl.textContent = err.message || "Could not delete the selected students.";
      errEl.hidden = false;
    }
  });
  input.focus();
}

function confirmResetStudentPin(id, name) {
  const { dlg, close } = studentDialog("Reset student PIN",
    '<p class="dialog__body">Set a new six-digit PIN for <strong>' + esc(name || "this student")
    + "</strong>. Give the student this PIN — they can change it after "
    + "logging in. Their progress and history stay exactly as they are.</p>"
    + '<label for="reset-pin-input">New six-digit PIN</label>'
    + '<input id="reset-pin-input" autocomplete="off" inputmode="numeric" maxlength="6" '
    + 'spellcheck="false" placeholder="000000">'
    + '<p id="reset-pin-error" class="msg msg--error" role="alert" hidden></p>'
    + '<p id="reset-pin-done" class="dialog__body" hidden></p>'
    + '<div class="dialog__actions">'
    + '<button class="btn btn--quiet" data-close type="button">Cancel</button>'
    + '<button class="btn btn--small" id="reset-pin-confirm" type="button" disabled>Reset PIN</button>'
    + "</div>");
  const input = dlg.querySelector("#reset-pin-input");
  const confirmBtn = dlg.querySelector("#reset-pin-confirm");
  const doneEl = dlg.querySelector("#reset-pin-done");
  let finished = false;
  input.addEventListener("input", () => {
    input.value = input.value.replace(/\D/g, "").slice(0, 6);
    confirmBtn.disabled = !/^\d{6}$/.test(input.value);
  });
  confirmBtn.addEventListener("click", async () => {
    if (finished) { close(); return; }
    const errEl = dlg.querySelector("#reset-pin-error");
    try {
      const out = await api("POST", "/v1/dashboard/students/" + id + "/reset-pin", { pin: input.value.trim() });
      finished = true;
      input.disabled = true;
      confirmBtn.textContent = "Done";
      doneEl.textContent = "PIN reset. Student ID: " + ((out && out.student_code) || "—")
        + ". Give the student the PIN you entered; they can change it after logging in.";
      doneEl.hidden = false;
      errEl.hidden = true;
      await refreshStudentViews(id);
    } catch (err) {
      errEl.textContent = err.message || "Could not reset this student's PIN.";
      errEl.hidden = false;
    }
  });
  input.focus();
}

async function renderStudents() {
  state.view = "students";
  renderNav();
  loading("Loading your students…");
  let students;
  try {
    const out = await api("GET", state.studentsArchived
      ? "/v1/dashboard/students?archived=1"
      : "/v1/dashboard/students");
    students = (out && out.students) || [];
  } catch (err) {
    failure(err.message || "Could not load your students.");
    return;
  }
  state.students = students;
  state.selectedStudents.clear();
  state.studentFilters = { name: "", grade: "", section: "" };
  paintStudents();
}


/** The students that survive the directory filters, in the chosen order. */
function filteredStudents() {
  const f = state.studentFilters;
  const needle = f.name.trim().toLowerCase();
  const rows = (state.students || []).filter((s) => {
    if (f.grade && String(s.student_grade ?? "") !== f.grade) return false;
    if (f.section && String(s.student_section ?? "") !== f.section) return false;
    if (needle
      && !String(s.student_name ?? "").toLowerCase().includes(needle)
      && !String(s.student_code ?? "").toLowerCase().includes(needle)) {
      return false;
    }
    return true;
  });
  const get = STUDENT_SORTERS[state.studentSort.key] || STUDENT_SORTERS.name;
  const dir = state.studentSort.dir;
  return rows.slice().sort((a, b) => {
    const x = get(a);
    const y = get(b);
    if (typeof x === "number" && typeof y === "number") return (x - y) * dir;
    return String(x).localeCompare(String(y), undefined, { numeric: true }) * dir;
  });
}


/** The directory, grouped by grade and section. */
function paintStudents() {
  const rows = filteredStudents();
  const all = state.students || [];

  let html = '<div class="head"><div class="head__title"><h2>Students</h2></div>'
    + '<p class="card__note">Everyone in your classes, and how they are '
    + "doing.</p></div>";

  html += '<div class="card"><div class="section-head"><div class="section-head__title">'
    + "<h2>Student directory</h2>"
    + '<span class="section-head__count">' + rows.length
    + (rows.length === 1 ? " student" : " students") + "</span></div></div>";

  html += '<div class="filters">'
    + filterControl("s-name", "Search student",
      '<input id="s-name" type="search" value="' + esc(state.studentFilters.name)
      + '" placeholder="Any part of a name" autocomplete="off">', "filter--search",
      "search")
    + filterSelect("s-grade", "Grade level", distinctOptions(all, "student_grade"),
      state.studentFilters.grade, "All grades")
    + filterSelect("s-section", "Section", distinctOptions(all, "student_section"),
      state.studentFilters.section, "All sections")
    + filterSelect("s-archived", "Status",
      [{ id: "", label: "Active students" }, { id: "1", label: "Archived students" }],
      state.studentsArchived ? "1" : "", "Active students")
    + '<button class="btn btn--small btn--icon" data-clear-students type="button"'
    + (state.studentFilters.name || state.studentFilters.grade
      || state.studentFilters.section || state.studentsArchived ? "" : " disabled")
    + ">" + icon("refresh", 15) + "<span>Clear filters</span></button>"
    + "</div>";

  html += '<div class="bulk-bar">'
    + '<label class="bulk-select-all"><input type="checkbox" id="select-all-students"> Select all shown</label>'
    + '<span id="bulk-count" class="bulk-count">Selected: 0 students</span>'
    + '<button class="btn btn--small btn--quiet" data-clear-selection type="button">Clear selection</button>'
    + '<button class="btn btn--small" data-bulk-archive type="button" disabled>Archive selected</button>'
    + '<button class="btn btn--small btn--danger" data-bulk-delete type="button" disabled>Delete selected</button>'
    + "</div>";

  const summary = [];
  if (state.studentFilters.name.trim()) {
    summary.push('"' + state.studentFilters.name.trim() + '"');
  }
  if (state.studentFilters.grade) summary.push("grade " + state.studentFilters.grade);
  if (state.studentFilters.section) summary.push("section " + state.studentFilters.section);
  if (state.studentsArchived) summary.push("archived students only");
  if (summary.length) {
    html += '<p class="card__note">Showing ' + rows.length
      + (rows.length === 1 ? " student" : " students") + " · filtered by "
      + esc(summary.join(", ")) + "</p>";
  }

  if (!rows.length) {
    html += state.studentsArchived
      ? emptyCard("No archived students",
        "Archived students are hidden from the active directory. Switch the "
        + "Status filter back to Active students to see everyone else.")
      : all.length
        ? emptyCard("No students match these filters",
          "Clear the filters above to see every student in your classes.")
        : emptyCard("No students yet",
          "Students appear here once they join a class with the join code you "
          + "put on the board.");
  } else {
    // The groups: the teacher's own groups, in order, with the students
    // inside each of them in the chosen order.
    const groups = new Map();
    for (const s of rows) {
      const grade = String(s.student_grade ?? "");
      const section = String(s.student_section ?? "");
      const key = grade + "|" + section;
      if (!groups.has(key)) {
        groups.set(key, { grade, section, students: [] });
      }
      groups.get(key).students.push(s);
    }
    const ordered = Array.from(groups.values()).sort((a, b) => {
      const g = (a.grade || "").localeCompare(b.grade || "", undefined, { numeric: true });
      if (g !== 0) return g;
      return (a.section || "").localeCompare(b.section || "", undefined, { numeric: true });
    });

    for (const group of ordered) {
      const label = (group.grade || "Grade not recorded")
        + (group.section ? " · " + group.section : "");
      html += '<div class="group"><div class="group__head">'
        + "<h3>" + esc(label) + "</h3>"
        + '<span class="group__count">' + group.students.length
        + (group.students.length === 1 ? " student" : " students")
        + "</span></div>"
        + '<div class="table-wrap"><table class="table--records table--cards"><thead><tr">'
        + "<th><span class=\"visually-hidden\">Select</span></th>"
        + studentSortHead("name", "Student")
        + "<th>Student ID</th>"
        + "<th>Status</th>"
        + "<th>Registered</th>"
        + '<th class="num">Activities</th>'
        + studentSortHead("latest", "Latest score", true)
        + studentSortHead("average", "Average", true)
        + '<th class="num">Assessments</th>'
        + studentSortHead("activity", "Last activity")
        + "<th></th></tr></thead><tbody>";
      for (const s of group.students) {
        const lastAct = (s.latest_activity_at && (!s.last_attempt_at || String(s.latest_activity_at) > String(s.last_attempt_at)))
          ? s.latest_activity_at : s.last_attempt_at;
        const archived = !!(s.archived_at);
        const hasHistory = Number(s.attempts || 0) > 0
          || Number(s.completed_activities || 0) > 0;
        const actions = s.student_id
          ? '<button class="btn btn--small btn--quiet" data-student="' + esc(s.student_id)
              + '" type="button">Profile</button>'
            + ' <button class="btn btn--small btn--quiet" data-edit-student="' + esc(s.student_id)
              + '" data-edit-name="' + esc(s.student_name || "")
              + '" data-edit-grade="' + esc(s.student_grade || "")
              + '" data-edit-section="' + esc(s.student_section || "")
              + '" type="button">Edit</button>'
            + ' <button class="btn btn--small btn--quiet" data-reset-pin="' + esc(s.student_id)
              + '" data-reset-name="' + esc(s.student_name || "")
              + '" type="button">Reset PIN</button>'
            + (archived
              ? ' <button class="btn btn--small btn--quiet" data-restore-student="' + esc(s.student_id)
                + '" type="button">Restore</button>'
              : ' <button class="btn btn--small btn--quiet" data-archive-student="' + esc(s.student_id)
                + '" data-archive-name="' + esc(s.student_name || "")
                + '" type="button">Archive</button>')
            + ' <button class="btn btn--small btn--danger" data-delete-student="' + esc(s.student_id)
              + '" data-delete-name="' + esc(s.student_name || "") + '"'
              + ' data-delete-code="' + esc(s.student_code || "") + '"'
              + ' data-delete-history="' + (hasHistory ? "1" : "0") + '" type="button">Delete</button>'
          : '<span class="subtle">not linked</span>';
        html += "<tr>"
          + cell("Select", '<input type="checkbox" data-select-student="' + esc(s.student_id)
            + '" aria-label="Select ' + esc(s.student_name || "student") + '"'
            + (state.selectedStudents.has(String(s.student_id)) ? " checked" : "") + ">")
          + cell("Student", esc((s.student_name || "?")
            + (s.class_name === "Open Registration" ? " (Open Registration)" : "")))
          + cell("Student ID", esc(s.student_code || "—"))
          + cell("Status", archived
            ? '<span class="chip chip--warn">Archived</span>'
            : enrollmentChip(s))
          + cell("Registered", esc(dateOnly(s.registration_date)), "nowrap")
          + cell("Activities", esc(s.completed_activities || 0), "num")
          + cell("Latest score", esc(pct(s.latest_pct)), "num")
          + cell("Average", esc(pct(s.average_pct)), "num")
          + cell("Assessments", esc(s.attempts || 0), "num")
          + cell("Last activity", esc(dateOnly(lastAct)), "nowrap")
          + cellAction('<div class="btn-row">' + actions + "</div>")
          + "</tr>";
      }
      html += "</tbody></table></div></div>";
    }
  }

  html += "</div>";
  view().innerHTML = html;
  updateBulkBar();
}


/** A sortable column heading in the student directory. */
function studentSortHead(key, label, numeric) {
  const on = state.studentSort.key === key;
  const arrow = on ? (state.studentSort.dir === 1 ? " ▲" : " ▼") : "";
  return '<th' + (numeric ? ' class="num"' : "") + '>'
    + '<button class="th-sort" data-student-sort="' + key + '" type="button">'
    + esc(label) + '<span class="th-sort__mark" aria-hidden="true">'
    + arrow + "</span>"
    + (on ? '<span class="visually-hidden"> (sorted '
        + (state.studentSort.dir === 1 ? "ascending" : "descending") + ")</span>" : "")
    + "</button></th>";
}


/* ------------------------------------------------- view: student profile --- */

/**
 * ONE STUDENT'S PERFORMANCE PROFILE.
 *
 * Their identity, the summary of their performance, and their whole official
 * assessment history.
 *
 * ## THE CLASS STRIP
 *
 * The join code of the class this student belongs to, with a way to open a
 * session. It is here, and only here, because it is how the NEXT student
 * joins - and a teacher who is about to run a lesson is already looking at
 * their students.
 */
async function renderStudentProfile(studentId) {
  state.view = "student";
  renderNav();
  loading("Loading the student…");
  let student;
  try {
    const out = await api("GET", "/v1/dashboard/students/" + studentId);
    student = (out && out.student) || null;
  } catch (err) {
    failure(err.message || "Could not open that student.");
    return;
  }
  if (!student) {
    failure("That student could not be found.");
    return;
  }
  state.activeStudentId = studentId;

  const attempts = Array.isArray(student.attempts) ? student.attempts : [];
  // Learning Activity history is a SEPARATE record set from official results:
  // fetched on its own endpoint and rendered in its own section below. On an
  // origin without it (the Python prototype) this simply stays empty.
  let learningActivities = [];
  try {
    const laOut = await api("GET", "/v1/dashboard/learning-activities/students/" + studentId);
    learningActivities = (laOut && laOut.activities) || [];
  } catch (e) {
    learningActivities = [];
  }
  // Account-management audit trail for THIS student (teacher actions only:
  // edit / archive / restore / delete / pin_reset). Best-effort: an origin
  // without the audit endpoint simply shows no card.
  let auditEntries = [];
  try {
    const auditOut = await api("GET", "/v1/dashboard/audit-log?limit=200");
    auditEntries = ((auditOut && auditOut.entries) || [])
      .filter((e) => Number(e.student_id) === Number(studentId));
  } catch (e) {
    auditEntries = [];
  }
  const hasProfileHistory = attempts.length > 0 || learningActivities.length > 0;
  let html = '<div class="head"><div class="head__title">'
    + "<h2>" + esc(student.student_name || "Student") + "</h2>"
    + enrollmentChip({
      student_id: student.student_id,
      active_device_count: student.active_devices,
    })
    + (student.archived_at
      ? ' <span class="chip chip--warn">Archived</span>' : "")
    + "</div>"
    + '<div class="meta head__meta">'
    + '<div class="meta__item"><span class="meta__label">Grade level</span>'
    + '<span class="meta__value">' + esc(student.student_grade || "—") + "</span></div>"
    + '<div class="meta__item"><span class="meta__label">Section</span>'
    + '<span class="meta__value">' + esc(student.student_section || "—") + "</span></div>"
    + '<div class="meta__item"><span class="meta__label">Class</span>'
    + '<span class="meta__value">' + esc(student.class_name || "—") + "</span></div>"
    + '<div class="meta__item"><span class="meta__label">Registered</span>'
    + '<span class="meta__value">' + esc(student.registration_date
      ? dateOnly(student.registration_date) : "—") + "</span></div>"
    + '<div class="meta__item"><span class="meta__label">Student ID</span>'
    + '<span class="meta__value">' + esc(student.student_code || "—") + "</span></div>"
    + '<div class="meta__item"><span class="meta__label">PIN</span>'
    + '<span class="meta__value">' + (student.pin_set ? "Set" : "Not set yet") + "</span></div>"
    + "</div></div>"
    + '<div class="btn-row btn-row--spaced">'
    + '<button class="btn btn--quiet btn--small btn--icon" data-back-students '
    + 'type="button">' + icon("arrow-left", 15) + "<span>All students</span></button>"
    + "</div>"
    + '<div class="btn-row btn-row--spaced">'
    + '<button class="btn btn--quiet btn--small" data-edit-student="' + esc(student.student_id)
    + '" data-edit-name="' + esc(student.student_name || "")
    + '" data-edit-grade="' + esc(student.student_grade || "")
    + '" data-edit-section="' + esc(student.student_section || "")
    + '" type="button">Edit student</button>'
    + '<button class="btn btn--quiet btn--small" data-reset-pin="' + esc(student.student_id)
    + '" data-reset-name="' + esc(student.student_name || "")
    + '" type="button">Reset PIN</button>'
    + (student.archived_at
      ? '<button class="btn btn--quiet btn--small" data-restore-student="' + esc(student.student_id)
        + '" type="button">Restore student</button>'
      : '<button class="btn btn--quiet btn--small" data-archive-student="' + esc(student.student_id)
        + '" data-archive-name="' + esc(student.student_name || "")
        + '" type="button">Archive student</button>')
    + '<button class="btn btn--small btn--danger" data-delete-student="' + esc(student.student_id)
    + '" data-delete-name="' + esc(student.student_name || "") + '"'
    + ' data-delete-code="' + esc(student.student_code || "") + '"'
    + ' data-delete-history="' + (hasProfileHistory ? "1" : "0") + '" type="button">Delete student</button>'
    + "</div>";

  if (auditEntries.length) {
    html += '<div class="card"><div class="section-head"><div class="section-head__title">'
      + "<h2>Account activity</h2>"
      + '<span class="section-head__count">teacher actions</span></div></div>'
      + '<div class="table-wrap"><table class="table--records table--cards"><thead><tr>'
      + "<th>Action</th><th>Detail</th><th>When</th></tr></thead><tbody>";
    for (const e of auditEntries) {
      html += "<tr>" + cell("Action", esc(e.action || ""))
        + cell("Detail", esc(e.detail || ""))
        + cell("When", esc(dateOnly(e.created_at) || ""), "nowrap") + "</tr>";
    }
    html += "</tbody></table></div></div>";
  }

  // The performance summary.
  html += '<div class="card"><div class="section-head"><div class="section-head__title">'
    + "<h2>Performance</h2>"
    + '<span class="section-head__count">server-verified scores</span></div></div>'
    + '<div class="stats">'
    + statTile("clipboard-list", "Assessments completed", attempts.length,
      "official results")
    + statTile("trend", "Average score", pct(student.average_pct), "across them")
    + statTile("badge", "Highest score", pct(student.best_pct), "best attempt")
    + statTile("clock", "Latest score", pct(student.latest_pct), "most recent")
    + statTile("zap", "Total XP", student.total_xp === 0
      && !student.attempts.length ? "—" : (student.total_xp ?? "—"), "advisory")
    + "</div></div>";

  // The assessment history.
  html += '<div class="card"><div class="section-head"><div class="section-head__title">'
    + "<h2>Assessment history</h2>"
    + '<span class="section-head__count">' + attempts.length
    + (attempts.length === 1 ? " result" : " results") + "</span></div></div>";
  if (!attempts.length) {
    html += emptyCard("No official results yet",
      "This student has not completed a Progress Check yet.");
  } else {
    html += '<div class="table-wrap"><table class="table--records table--cards">'
      + "<thead><tr>"
      + "<th>Assessment</th><th>Score</th><th class=\"num\">%</th>"
      + '<th class="num">XP</th><th class="num">Attempt</th>'
      + "<th>Submitted</th><th>Status</th><th></th></tr></thead><tbody>";
    for (const a of attempts) {
      const flagged = (a.claim_pct !== null && a.claim_pct !== undefined
        && a.claim_pct !== a.pct);
      const statusLabel = String(a.completion_status ?? "completed") === "completed"
        ? "Verified" : esc(String(a.completion_status ?? ""));
      html += "<tr>"
        + cell("Assessment", esc(assessmentLabel(a))
          + '<div class="subtle">' + esc(lawLabel(a.law_id)) + "</div>")
        + cell("Score", esc(scoreLabel(a))
          + (a.perfect ? ' <span class="chip chip--ok">Perfect</span>' : ""), "num")
        + cell("%", esc(pct(a.pct)), "num")
        + cell("XP", esc(a.xp_earned === null || a.xp_earned === undefined
          ? "—" : a.xp_earned), "num")
        + cell("Attempt", esc(a.attempt_number === null
          || a.attempt_number === undefined ? "—" : a.attempt_number), "num")
        + cell("Submitted", esc(shortTime(a.server_received_at)), "nowrap")
        + cell("Status", '<span class="chip chip--' + (flagged ? "warn" : "ok") + '">'
          + icon(flagged ? "warn" : "check", 12) + esc(statusLabel)
          + (flagged ? " · app differs" : "") + "</span>")
        + cellAction('<button class="btn btn--small btn--quiet" data-review="'
          + esc(a.attempt_id) + '" data-class="' + esc(student.class_id)
          + '" type="button">Review</button>')
        + "</tr>";
    }
    html += "</tbody></table></div>";
  }
  html += "</div>";

  // Learning Activity history: a separate record set, rendered separately.
  html += '<div class="card"><div class="section-head"><div class="section-head__title">'
    + "<h2>Learning activity history</h2>"
    + '<span class="section-head__count">separate from official results</span></div></div>';
  if (!learningActivities.length) {
    html += emptyCard("No learning activities yet",
      "Scored simulations, practice and discussions appear here once they sync.");
  } else {
    html += '<div class="table-wrap"><table class="table--records table--cards">'
      + "<thead><tr>"
      + "<th>Activity</th><th>Session</th><th>Score</th><th class=\"num\">%</th>"
      + "<th>Completed</th><th>Status</th></tr></thead><tbody>";
    for (const a of learningActivities) {
      const score = a.not_scored
        ? "completion only"
        : esc(String(a.score_earned ?? "—")) + " / " + esc(String(a.max_score ?? "—"));
      html += "<tr>"
        + cell("Activity", esc(a.activity_name || a.activity_type || "—")
          + '<div class="subtle">' + esc(lawLabel(a.law_id)) + "</div>")
        + cell("Session", "S" + esc(String(a.session_no ?? "—")))
        + cell("Score", score, "num")
        + cell("%", esc(a.not_scored ? "—" : pct(a.pct)), "num")
        + cell("Completed", esc(shortTime(a.completed_at_ms
          ? new Date(Number(a.completed_at_ms)).toISOString()
          : a.server_received_at)), "nowrap")
        + cell("Status", '<span class="chip chip--' + (a.server_received_at ? "ok" : "warn") + '">'
          + esc(a.server_received_at ? "Synced" : String(a.completion_status || "pending")) + "</span>")
        + "</tr>";
    }
    html += "</tbody></table></div>";
  }
  html += "</div>";

  // The class this student belongs to, and how the next one joins.
  html += '<div class="card"><div class="section-head"><div class="section-head__title">'
    + "<h2>Class</h2>"
    + '<span class="section-head__count">how a student joins</span></div></div>'
    + '<div class="meta">'
    + '<div class="meta__item"><span class="meta__label">Class</span>'
    + '<span class="meta__value">' + esc(student.class_name || "—") + "</span></div>"
    + '<div class="meta__item"><span class="meta__label">Class code</span>'
    + '<span class="meta__value mono">' + esc(student.class_code || "—") + "</span></div>"
    + '<div class="meta__item"><span class="meta__label">Join code</span>'
    + '<span class="meta__value">' + (student.join_code
      ? '<span class="pill">' + esc(student.join_code) + "</span> "
        + '<button class="btn btn--small btn--icon" data-copy="' + esc(student.join_code)
        + '" type="button">' + icon("copy", 14) + "<span>Copy</span></button>"
      : '<span class="subtle">no session open</span>') + "</span></div>"
    + "</div>"
    + '<div class="form__actions">'
    + '<button class="btn btn--small btn--icon" data-open-session="' + esc(student.class_id)
    + '" type="button">' + icon("play", 14) + "<span>Open a session</span></button></div>"
    + "</div>";

  view().innerHTML = html;
}


/** One statistic tile, used by the home screen and the student profile. */
function statTile(iconName, label, value, hint) {
  return '<div class="stat"><div class="stat__top">'
    + '<div class="stat__label">' + esc(label) + "</div>"
    + '<span class="stat__icon">' + icon(iconName) + "</span></div>"
    + '<div class="stat__value">'
    + esc((value === undefined || value === null) ? "—" : value)
    + '</div><div class="stat__hint">' + esc(hint) + "</div></div>";
}

/* --------------------------------------------------------- view: results --- */

/**
 * THE RESULTS VIEW: one table of every official result the teacher owns.
 *
 * ## WHY ONE TABLE
 *
 * A teacher with two classes asks "how is my year 9 doing?" - and a table
 * that could only ever show one class at a time cannot answer it. So the view
 * holds every result, and the class is a FILTER rather than a separate page.
 *
 * ## THE FILTERS AND THE TABLE CANNOT DISAGREE
 *
 * Every filter here is a decision about rows already in hand: no second
 * request, no chance of the count in the header disagreeing with the rows
 * under it, and a teacher can narrow and widen as often as they like.
 *
 * ## THE SCORE IS THE SERVER'S
 *
 * The percentage in the table is the server's own recomputation from the
 * answer key, never the app's claim. Where the app claimed something
 * different, the row says so - because verifying server-side rather than
 * trusting the app is the whole point of the column.
 */
/** Separate Learning Activity Performance. NOT official Progress Check. */
async function renderLearning() {
  state.view = "learning";
  renderNav();
  loading("Loading learning activity.");
  try {
    const classesOut = await api("GET", "/v1/classes");
    const classes = (classesOut && classesOut.classes) || [];
    const studentsOut = await api("GET", "/v1/dashboard/students").catch(() => null);
    const studentOptions = ((studentsOut && studentsOut.students) || [])
      .map((s) => ({ id: String(s.student_id), label: s.student_name || ("Student " + s.student_id) }));
    let path = "/v1/dashboard/learning-activities";
    if (state.learningStudent) {
      path = "/v1/dashboard/learning-activities/students/" + state.learningStudent;
    } else if (state.learningClass) {
      path = "/v1/dashboard/learning-activities/classes/" + state.learningClass;
    } else {
      const p = new URLSearchParams();
      if (state.learningClassFilter) p.set("class_id", state.learningClassFilter);
      if (state.learningLaw) p.set("law_id", state.learningLaw);
      if (state.learningSession) p.set("session_no", state.learningSession);
      if (p.toString()) path += "?" + p.toString();
    }
    const out = await api("GET", path);
    const activities = (out && out.activities) || [];
    const summary = (out && out.summary) || null;
    const student = (out && out.student) || null;
    let html = '<div class="head"><div class="head__title"><h2>Learning Activity Performance</h2>'
      + '<span class="card__note">separate from official Progress Check Results</span></div></div>';
    html += '<div class="card"><div class="section-head"><div class="section-head__title"><h2>'
      + (student ? esc(student.student_name || "Student") : "All learning activities")
      + '</h2><span class="section-head__count">' + activities.length + ' results</span></div>'
      + '<div class="btn-row"><button class="btn btn--small" id="clear-learning" type="button">Clear</button></div></div>';
    if (summary) {
      html += '<p class="card__note">Total activities ' + (summary.total_activities_completed ?? 0)
        + ' · scored attempts ' + (summary.total_scored_attempts ?? 0)
        + ' · sessions ' + (summary.total_completed_sessions ?? 0)
        + ' · average ' + pct(summary.average_percentage) + '</p>';
    }
    // Filters
    html += '<div class="filters">'
      + filterSelect("l-student", "Student", studentOptions, state.learningStudent || "", "All students")
      + filterSelect("l-class", "Class", classes.map((c) => ({ id: String(c.id), label: c.display_name })), state.learningClassFilter, "All classes")
      + filterSelect("l-law", "Law", [{id:"first",label:"First Law"},{id:"second",label:"Second Law"},{id:"third",label:"Third Law"}], state.learningLaw, "All laws")
      + filterControl("l-session", "Session", '<input id="l-session" type="number" min="0" max="8" value="' + esc(state.learningSession || "") + '" placeholder="Any">')
      + '</div>';
    if (!activities.length) {
      html += emptyCard("No learning activity results yet", "Separate Learning Activity Performance appears when scored simulations/practice sync. Completion-only is shown separately.");
    } else {
      html += '<div class="table-wrap"><table class="table--records table--cards"><thead><tr>'
        + '<th>Student</th><th>Grade</th><th>Section</th><th>Class</th><th>Law</th><th>Session</th><th>Activity</th><th>Score</th><th>Max</th><th>%</th><th>Correct/Incorrect</th><th>Status</th><th>Completed</th><th>Sync</th></tr></thead><tbody>';
      for (const a of activities) {
        const score = a.not_scored ? "not scored" : esc(String(a.score_earned ?? ""));
        const max = a.not_scored ? "—" : esc(String(a.max_score ?? ""));
        const percent = a.not_scored ? "—" : pct(a.pct);
        const ci = a.not_scored ? "—" : esc(String(a.correct_count ?? "—") + "/" + String(a.incorrect_count ?? "—"));
        html += '<tr>'
          + cell("Student", esc(a.student_name || "-"))
          + cell("Grade", esc(a.student_grade || "-"))
          + cell("Section", esc(a.student_section || "-"))
          + cell("Class", esc(a.class_name || "-"))
          + cell("Law", lawLabel(a.law_id))
          + cell("Session", "S" + esc(String(a.session_no)) + " " + esc(a.activity_name || ""))
          + cell("Activity", esc(a.activity_name || "") + '<div class="subtle">' + esc(a.activity_type || "") + '</div>')
          + cell("Score", score) + cell("Max", max) + cell("%", percent) + cell("Correct/Incorrect", ci)
          + cell("Status", esc(a.completion_status || "completed"))
          + cell("Completed", shortTime(a.completed_at_ms
            ? new Date(Number(a.completed_at_ms)).toISOString()
            : a.server_received_at))
          + cell("Sync", a.server_received_at
            ? '<span class="chip chip--ok">synced</span>'
            : '<span class="chip chip--warn">pending</span>') + '</tr>';
      }
      html += '</tbody></table></div>';
    }
    html += '</div>';
    view().innerHTML = html;
    document.getElementById("clear-learning")?.addEventListener("click", () => {
      state.learningStudent = null; state.learningClass = null; state.learningClassFilter = ""; state.learningLaw = ""; state.learningSession = ""; renderLearning();
    });
    const bindL = (id, set) => { const el = document.getElementById(id); if (el) el.addEventListener("change", () => { set(el.value); renderLearning(); }); };
    bindL("l-student", (v) => { state.learningStudent = v || null; });
    bindL("l-class", (v) => { state.learningClassFilter = v; });
    bindL("l-law", (v) => { state.learningLaw = v; });
    bindL("l-session", (v) => { state.learningSession = v; });
  } catch (err) {
    failure(err.message || "Could not load learning activity.");
  }
}

async function renderResults() {
  state.view = "results";
  renderNav();
  loading("Loading results…");
  let classes, results = [];
  try {
    const [cls, res] = await Promise.all([
      api("GET", "/v1/classes"),
      api("GET", "/v1/dashboard/results"),
    ]);
    classes = (cls && cls.classes) || [];
    results = (res && res.results) || [];
  } catch (err) {
    failure(err.message || "Could not load results.");
    return;
  }
  state.classes = classes;
  state.results = results;
  paintResults();
}


/** Each student's average across the rows in view - a fact, not a label. */
function studentAverages(rows) {
  const byStudent = new Map();
  for (const r of rows) {
    const key = String(r.student_id ?? "") + "|" + String(r.student_name ?? "");
    let entry = byStudent.get(key);
    if (!entry) {
      entry = { sum: 0, n: 0 };
      byStudent.set(key, entry);
    }
    entry.sum += Number(r.pct ?? 0);
    entry.n += 1;
  }
  const out = new Map();
  for (const [key, entry] of byStudent.entries()) {
    out.set(key, Math.round((entry.sum / entry.n) * 10) / 10);
  }
  return out;
}

/**
 * One row's student-average for the sorter. The API sends no per-row average
 * field (`student_average` never existed server-side), so the sorter reads the
 * client-computed map over the rows in hand, cached per results array.
 */
let _studentAverageCache = { source: null, map: null };
function studentAverageFor(r) {
  const src = state.results || [];
  if (_studentAverageCache.source !== src) {
    _studentAverageCache = { source: src, map: studentAverages(src) };
  }
  const key = String(r.student_id ?? "") + "|" + String(r.student_name ?? "");
  return Number(_studentAverageCache.map.get(key) ?? 0);
}


/** Rebuild the table from the rows already in hand. */
function paintResults() {
  const rows = filteredResults();
  const classes = state.classes;
  const averages = studentAverages(rows);

  let html = '<div class="head"><div class="head__title"><h2>Results</h2></div>'
    + '<p class="card__note">Every official result in your classes. Scores are '
    + "verified by the server.</p></div>";

  html += '<div class="card">';
  html += '<div class="section-head"><div class="section-head__title">'
    + "<h2>Student performance</h2>"
    + '<span class="section-head__count">' + rows.length
    + (rows.length === 1 ? " result" : " results") + "</span></div>"
    + '<div class="btn-row">'
    + '<button class="btn btn--small btn--icon" data-lowest-first type="button">'
    + icon("chart", 15) + "<span>Lowest score first</span></button>"
    + '<button class="btn btn--small btn--icon" data-export-csv type="button">'
    + icon("download", 15) + "<span>Export CSV</span></button>"
    + "</div></div>";

  // The filter bar. Every menu is built from the rows on hand, so a grade
  // nobody is in is never offered - and a filter that cannot match anything is
  // not a filter, it is a way to make the table look broken.
  const all = state.results || [];
  const assessments = [];
  const seenAssessments = new Set();
  for (const r of all) {
    const key = assessmentKey(r);
    if (seenAssessments.has(key)) continue;
    seenAssessments.add(key);
    assessments.push({ key, label: assessmentLabel(r), law: lawLabel(r.law_id) });
  }
  assessments.sort((a, b) => a.label.localeCompare(b.label, undefined,
    { numeric: true }) || a.law.localeCompare(b.law));

  html += '<div class="filters">'
    + filterControl("f-student", "Search student",
      '<input id="f-student" type="search" value="' + esc(state.filters.student)
      + '" placeholder="Any part of a name" autocomplete="off">', "filter--search",
      "search")
    + filterSelect("f-class", "Class",
      classes.map((c) => ({ id: String(c.id), label: c.display_name })),
      state.filters.class, "All classes")
    + filterSelect("f-grade", "Grade", distinctOptions(all, "student_grade"),
      state.filters.grade, "All grades")
    + filterSelect("f-section", "Section", distinctOptions(all, "student_section"),
      state.filters.section, "All sections")
    + filterSelect("f-assessment", "Assessment",
      assessments.map((a) => ({ id: a.key, label: a.label })),
      state.filters.assessment, "All assessments")
    + filterControl("f-from", "From",
      '<input id="f-from" type="date" value="' + esc(state.filters.from) + '">')
    + filterControl("f-to", "Until",
      '<input id="f-to" type="date" value="' + esc(state.filters.to) + '">')
    + '<button class="btn btn--small btn--icon" data-clear-filters type="button"'
    + (activeFilterSummary().length ? "" : " disabled")
    + ">" + icon("refresh", 15) + "<span>Clear filters</span></button>"
    + "</div>";

  const summary = activeFilterSummary();
  if (summary.length) {
    html += '<p class="card__note">Showing ' + rows.length
      + (rows.length === 1 ? " result" : " results") + " · filtered by "
      + esc(summary.join(", ")) + "</p>";
  }

  if (!rows.length) {
    html += state.results.length
      ? emptyCard("No results match these filters",
        "Clear the filters above to see every official result in your classes.")
      : emptyCard("No official results yet",
        "Results appear as soon as students complete and sync a Progress Check.");
  } else {
    html += '<div class="table-wrap"><table class="table--records table--cards">'
      + "<thead><tr>"
      + sortHead("student", "Student")
      + sortHead("grade", "Grade")
      + sortHead("section", "Section")
      + "<th>Registration date</th>"
      + sortHead("class", "Class")
      + sortHead("assessment", "Session / Activity")
      + "<th>Actual score</th>"
      + "<th>Total questions</th>"
      + sortHead("score", "Percentage", true)
      + sortHead("received", "Completion date")
      + "<th>Synchronization status</th>"
      + "<th></th></tr></thead><tbody>";
    for (const r of rows) {
      const flagged = (r.claim_pct !== null && r.claim_pct !== undefined
        && r.claim_pct !== r.pct);
      const syncLabel = r.completion_status
        ? String(r.completion_status)
        : (r.server_received_at ? "Synced" : "Pending");
      const actual = (r.correct_count === null || r.correct_count === undefined) ? "-" : String(r.correct_count);
      const total = (r.total_count === null || r.total_count === undefined) ? "-" : String(r.total_count);
      const pctVal = (r.pct === null || r.pct === undefined) ? "-" : (String(r.pct) + "%");
      const reg = r.registration_date ? dateOnly(r.registration_date) : "-";
      html += "<tr>"
        + cell("Student", esc(r.student_name || "-"))
        + cell("Grade", esc(r.student_grade || "-"))
        + cell("Section", esc(r.student_section || "-"))
        + cell("Registration date", esc(reg), "nowrap")
        + cell("Class", esc(r.class_name || "Open Registration"))
        + cell("Session / Activity", esc(assessmentLabel(r))
          + '<div class="subtle">' + esc(lawLabel(r.law_id))
          + (r.activity_type && r.activity_type !== "progress_check"
            ? " · " + esc(r.activity_type) : "")
          + "</div>")
        + cell("Actual score", esc(actual), "num")
        + cell("Total questions", esc(total), "num")
        + cell("Percentage", esc(pctVal) + (r.perfect ? ' <span class="chip chip--ok">Perfect</span>' : ""), "num")
        + cell("Completion date", esc(shortTime(r.client_taken_at_ms
          ? new Date(Number(r.client_taken_at_ms)).toISOString()
          : r.server_received_at)), "nowrap")
        + cell("Synchronization status", '<span class="chip chip--' + (flagged ? "warn" : "ok") + '">'
          + icon(flagged ? "warn" : "check", 12) + esc(syncLabel)
          + (flagged ? " - app differs" : "") + "</span>")
        + cellAction('<div class="btn-row">'
          + '<button class="btn btn--small btn--quiet" data-review="' + esc(r.attempt_id)
          + '" data-class="' + esc(r.class_id) + '" type="button">Review</button>'
          + '<button class="btn btn--small btn--quiet" data-student="' + esc(r.student_id)
          + '" type="button">Profile</button>'
          + "</div>")
        + "</tr>";
    }
    html += "</tbody></table></div>";
    html += '<p class="table-hint">Scroll the table sideways to see every '
      + "column. The page itself does not move.</p>";
  }
  html += "</div>";

  view().innerHTML = html;
}


/** The rows that survive the current filters, in the current sort order. */
function filteredResults() {
  const f = state.filters;
  const needle = f.student.trim().toLowerCase();
  const rows = (state.results || []).filter((r) => {
    if (f.grade && String(r.student_grade ?? "") !== f.grade) return false;
    if (f.section && String(r.student_section ?? "") !== f.section) return false;
    if (f.class && String(r.class_id ?? "") !== f.class) return false;
    if (f.assessment && assessmentKey(r) !== f.assessment) return false;
    if (needle && !String(r.student_name ?? "").toLowerCase().includes(needle)) {
      return false;
    }
    if (f.from || f.to) {
      // The server's UTC day, from the same timestamp the Submitted column shows.
      const day = String(r.server_received_at || "").slice(0, 10);
      if (!day) return false;
      if (f.from && day < f.from) return false;
      if (f.to && day > f.to) return false;
    }
    return true;
  });

  const get = RESULT_SORTERS[state.sort.key] || RESULT_SORTERS.received;
  const dir = state.sort.dir;
  return rows.slice().sort((a, b) => {
    const x = get(a);
    const y = get(b);
    if (typeof x === "number" && typeof y === "number") return (x - y) * dir;
    return String(x).localeCompare(String(y), undefined, { numeric: true }) * dir;
  });
}


/** Which filters are currently narrowing the view, for the count line. */
function activeFilterSummary() {
  const f = state.filters;
  const parts = [];
  if (f.class) {
    const c = state.classes.find((x) => String(x.id) === String(f.class));
    parts.push(c ? c.display_name : "class " + f.class);
  }
  if (f.grade) parts.push("grade " + f.grade);
  if (f.section) parts.push("section " + f.section);
  if (f.assessment) {
    const match = state.results.find((r) => assessmentKey(r) === f.assessment);
    parts.push(match ? assessmentLabel(match) : "assessment");
  }
  if (f.student.trim()) parts.push('"' + f.student.trim() + '"');
  if (f.from) parts.push("from " + f.from);
  if (f.to) parts.push("until " + f.to);
  return parts;
}


/** Re-read the filter controls and repaint, without another request. */
function readFiltersFromDom() {
  const value = (id) => {
    const el = document.getElementById(id);
    return el ? el.value : "";
  };
  state.filters = {
    class: value("f-class"),
    grade: value("f-grade"),
    section: value("f-section"),
    assessment: value("f-assessment"),
    student: value("f-student"),
    from: value("f-from"),
    to: value("f-to"),
  };
  paintResults();
}

/* ---------------------------------------------------------- view: account --- */

/**
 * THE ACCOUNT PAGE: who is signed in, and the one thing the teacher can change
 * about it - their own password.
 */
function renderAccount() {
  state.view = "account";
  renderNav();
  const who = state.who || {};
  let html = '<div class="head"><div class="head__title"><h2>Account</h2></div>'
    + '<p class="card__note">Your account, and your sign-in.</p></div>';

  html += '<div class="account">';

  html += '<div class="card"><div class="section-head"><div class="section-head__title">'
    + "<h2>Your account</h2></div></div>"
    + '<div class="identity">'
    + '<div class="identity__row"><span class="identity__label">Name</span>'
    + '<span class="identity__value">' + esc(who.display_name || "—") + "</span></div>"
    + '<div class="identity__row"><span class="identity__label">Username</span>'
    + '<span class="identity__value">' + esc(who.username || who.email || "—") + "</span></div>"
    + '<div class="identity__row"><span class="identity__label">Member since</span>'
    + '<span class="identity__value">' + esc(dateOnly(who.created_at)) + "</span></div>"
    + "</div>"
    + '<div class="form__actions"><button class="btn btn--quiet btn--icon" '
    + 'id="account-signout" type="button">' + icon("log-out", 15)
    + "<span>Sign out</span></button></div>"
    + "</div>";

  html += '<div class="card"><div class="section-head"><div class="section-head__title">'
    + "<h2>Change your password</h2></div></div>"
    + '<form class="form" id="password-form" novalidate>'
    + '<div class="form__row"><label for="current-password">Current password</label>'
    + '<div class="password"><input id="current-password" type="password" '
    + 'autocomplete="current-password" required>'
    + revealButton("current-password", "current password") + "</div></div>"
    + '<div class="form__row"><label for="new-password">New password</label>'
    + '<div class="password"><input id="new-password" type="password" '
    + 'autocomplete="new-password" required>'
    + revealButton("new-password", "new password") + "</div>"
    + '<ul class="rules" id="password-rules">'
    + "<li>At least " + MIN_PASSWORD + " characters</li>"
    + "<li>No more than " + MAX_PASSWORD + " characters</li>"
    + "<li>Different from your current password</li>"
    + "</ul></div>"
    + '<div class="form__row"><label for="confirm-password">Confirm new password</label>'
    + '<div class="password"><input id="confirm-password" type="password" '
    + 'autocomplete="new-password" required>'
    + revealButton("confirm-password", "confirmed password") + "</div></div>"
    + '<p class="form__error" id="password-error" role="alert" hidden></p>'
    + '<p class="form__ok" id="password-ok" role="status" hidden></p>'
    + '<div class="form__actions">'
    + '<button class="btn" id="password-save" type="submit">Save changes</button>'
    + "</div></form></div>";

  html += "</div>";
  view().innerHTML = html;

  const form = document.getElementById("password-form");
  form.addEventListener("submit", changePassword);
  document.getElementById("account-signout").addEventListener("click", handleLogout);
  document.getElementById("new-password").addEventListener("input", () => {
    _updatePasswordRules();
  });
}

/**
 * A show/hide control for one password field.
 *
 * The button carries BOTH an eye and the word "Show", and the word is what
 * the handler swaps when the field changes - the eye is decoration, and
 * replacing the button's whole contents would throw it away.
 */
function revealButton(fieldId, name) {
  return '<button class="btn btn--quiet btn--small btn--icon" data-reveal="'
    + fieldId + '" data-reveal-name="' + esc(name) + '" type="button"'
    + ' aria-label="Show the ' + esc(name) + '" aria-pressed="false">'
    + '<span class="reveal__icon">' + icon("eye", 15) + "</span>"
    + '<span class="reveal__label">Show</span></button>';
}

/** The requirements list, marked as they are met. */
function _updatePasswordRules() {
  const rules = document.getElementById("password-rules");
  if (!rules) return;
  const value = document.getElementById("new-password").value;
  const items = rules.querySelectorAll("li");
  if (items.length > 0) {
    items[0].classList.toggle("is-met", value.length >= MIN_PASSWORD);
  }
  if (items.length > 1) {
    items[1].classList.toggle("is-met", value.length <= MAX_PASSWORD);
  }
  if (items.length > 2) {
    items[2].classList.toggle("is-met", value.length > 0
      && value !== document.getElementById("current-password").value);
  }
}

/**
 * Change the signed-in teacher's password.
 *
 * The current password is verified by the SERVER, against the stored hash;
 * nothing here decides whether it is right. The new password is sent once,
 * over the same bearer session as every other request, and is never echoed
 * back, never logged and never put in a URL.
 */
async function changePassword(event) {
  event.preventDefault();
  const errorEl = document.getElementById("password-error");
  const okEl = document.getElementById("password-ok");
  errorEl.hidden = true;
  okEl.hidden = true;

  const current = document.getElementById("current-password").value;
  const next = document.getElementById("new-password").value;
  const confirm = document.getElementById("confirm-password").value;

  const fail = (message) => {
    errorEl.textContent = message;
    errorEl.hidden = false;
  };
  if (!current || !next || !confirm) {
    fail("Fill in all three fields.");
    return;
  }
  if (next.length < MIN_PASSWORD) {
    fail("A password must be at least " + MIN_PASSWORD + " characters.");
    return;
  }
  if (next.length > MAX_PASSWORD) {
    fail("A password must be no more than " + MAX_PASSWORD + " characters.");
    return;
  }
  if (next !== confirm) {
    fail("The two new passwords do not match.");
    return;
  }
  if (next === current) {
    fail("The new password must be different from the current one.");
    return;
  }

  const button = document.getElementById("password-save");
  button.disabled = true;
  button.textContent = "Saving…";
  try {
    const out = await api("POST", "/v1/teacher/password", {
      current_password: current,
      new_password: next,
    });
    // The fields are cleared the moment the change is accepted, so the old
    // password is not left sitting in a form on a shared machine.
    document.getElementById("password-form").reset();
    _updatePasswordRules();
    const revoked = Number(out.sessions_revoked || 0);
    okEl.textContent = "Your password has been changed."
      + (revoked > 0
        ? " " + revoked + (revoked === 1 ? " other session" : " other sessions")
          + " on your other devices " + (revoked === 1 ? "was" : "were")
          + " signed out."
        : "");
    okEl.hidden = false;
  } catch (err) {
    fail(err.message || "Could not change your password.");
  } finally {
    button.disabled = false;
    button.textContent = "Save changes";
  }
}

/* --------------------------------------------------------------- dialogs --- */

/**
 * A confirmation, in a real <dialog>, so the browser gives focus handling and
 * Escape for free.
 */
function confirm(message, confirmLabel, danger) {
  return new Promise((resolve) => {
    const dlg = document.createElement("dialog");
    dlg.className = "dialog";
    dlg.innerHTML = "<h3>" + esc(message) + "</h3>"
      + '<div class="dialog__actions">'
      + '<button class="btn btn--quiet" data-no type="button">Cancel</button>'
      + '<button class="btn' + (danger ? " btn--danger" : "") + '" data-yes type="button">'
      + esc(confirmLabel) + "</button></div>";
    document.body.appendChild(dlg);
    dlg.showModal();
    const done = (v) => { dlg.close(); dlg.remove(); resolve(v); };
    dlg.querySelector("[data-no]").onclick = () => done(false);
    dlg.querySelector("[data-yes]").onclick = () => done(true);
    // Escape closes the dialog and leaves the promise unresolved until this
    // fires; resolving here makes a dismissal a cancellation, never a confirm.
    dlg.addEventListener("close", () => {
      if (dlg.isConnected) done(false);
    });
  });
}

/**
 * Shows a message to the teacher, prepended to whatever is on screen.
 *
 * ## CALL IT AFTER THE RE-RENDER, NOT BEFORE
 *
 * Every action in this file finishes by re-rendering, which REPLACES the
 * view's children - including a toast that was prepended a moment earlier.
 * Toasting first and rendering second therefore shows the teacher nothing at
 * all. So the order at every call site is: await the render, then toast.
 */
function toast(message, kind) {
  const p = document.createElement("p");
  p.className = "msg "
    + (kind === "error" ? "msg--error" : kind === "warn" ? "msg--warn" : "msg--ok");
  p.setAttribute("role", "status");
  p.textContent = message;
  view().prepend(p);
  setTimeout(() => p.remove(), 7000);
}

/**
 * ONE PAPER, opened from the row it belongs to.
 *
 * Everything shown here is read from the server: the score is the server's
 * recomputation, and each item carries the option the learner picked, the option
 * that was right, whether they matched, and the module's own explanation.
 */
async function openReview(attemptId, classId) {
  const dlg = document.createElement("dialog");
  dlg.className = "dialog dialog--review";
  dlg.innerHTML = "<h3>Reviewing…</h3>";
  document.body.appendChild(dlg);
  dlg.showModal();

  let attempt;
  try {
    // Open-registration attempts have no class: they are reviewed through
    // the dashboard-level attempt route instead of the class-scoped one.
    const reviewPath = (classId && classId !== "null")
      ? "/v1/classes/" + classId + "/results/" + encodeURIComponent(attemptId)
      : "/v1/dashboard/attempts/" + encodeURIComponent(attemptId);
    const out = await api("GET", reviewPath);
    attempt = (out && out.attempt) || null;
  } catch (err) {
    dlg.innerHTML = "<h3>Could not open this paper</h3>"
      + '<p class="dialog__body">' + esc(err.message || "Unknown failure.") + "</p>"
      + '<div class="dialog__actions"><button class="btn" data-close type="button">'
      + "Close</button></div>";
    dlg.querySelector("[data-close]").onclick = () => { dlg.close(); dlg.remove(); };
    return;
  }
  if (!attempt) {
    dlg.close();
    dlg.remove();
    return;
  }

  const missedAll = (attempt.missed_count || 0);
  // Items the bank withholds from scoring (`not_scored`, migration 0012) are
  // counted as "not correct" in `missed_count`, but they are not the learner's
  // misses: the source item is defective and under curriculum review. They are
  // broken out here so a 19/20 with one withheld item reads as "0 missed" and
  // gets its own "not counted" block.
  const withheldCount = (attempt.not_scored_count || 0);
  const missed = missedAll - withheldCount;
  let html = "<h3>" + esc(attempt.student_name || "Student") + "</h3>"
    + '<p class="dialog__body">'
    + esc(lawLabel(attempt.law_id)) + " · " + esc(assessmentLabel(attempt))
    + " · " + esc(attempt.class_name || "")
    + (attempt.student_grade ? " · grade " + esc(attempt.student_grade) : "")
    + (attempt.student_section ? " · " + esc(attempt.student_section) : "")
    + "</p>";

  html += '<div class="review__summary">'
    + '<div><span class="review__big">' + esc(attempt.score_label) + "</span>"
    + '<span class="card__note">' + esc(pct(attempt.pct)) + " · server-verified</span></div>"
    + '<div><span class="review__big">' + esc(attempt.question_count - missedAll)
    + "/" + esc(attempt.question_count) + "</span>"
    + '<span class="card__note">correct</span></div>'
    + '<div><span class="review__big">' + esc(missed) + "</span>"
    + '<span class="card__note">missed</span></div>'
    + (withheldCount > 0
      ? '<div><span class="review__big">' + esc(withheldCount) + "</span>"
        + '<span class="card__note">not counted (under review)</span></div>'
      : "")
    + "</div>";

  html += '<p class="card__note">Submitted '
    + esc(shortTime(attempt.server_received_at))
    + (attempt.app_version ? " · app " + esc(attempt.app_version) : "") + "</p>";

  if (attempt.text_available === false) {
    html += '<p class="msg msg--warn">Some questions in this paper have no stored '
      + "wording, so they cannot be shown. Their recorded answers and verdicts "
      + "are still listed.</p>";
  }

  const questions = Array.isArray(attempt.questions) ? attempt.questions : [];
  html += '<ol class="review__list">';
  for (const q of questions) {
    const withheld = Boolean(q.not_scored);
    const right = Boolean(q.is_correct);
    html += '<li class="review__item'
      + ((!right && !withheld) ? " review__item--missed" : "") + '">'
      + '<div class="review__head"><strong>Q' + esc(q.number) + "</strong>";
    if (withheld) {
      html += '<span class="chip chip--warn">not counted</span>';
    } else if (right) {
      html += '<span class="chip chip--ok">correct</span>';
    } else {
      html += '<span class="chip chip--bad">missed</span>';
    }
    html += "</div>";
    if (q.review_available === false) {
      html += '<p class="card__note">This question has no stored wording, so '
        + "only its recorded verdict can be shown.</p>";
    } else {
      if (q.prompt) {
        html += '<p class="review__prompt">' + esc(q.prompt) + "</p>";
      }
      const options = Array.isArray(q.options) ? q.options : [];
      html += '<ol class="review__options">';
      for (let index = 0; index < options.length; index += 1) {
        const chosen = Number(q.selected_idx ?? q.chosen_index) === index;
        html += '<li class="review__option'
          + (right ? " review__option--right" : "")
          + (chosen && !right && !withheld ? " review__option--wrong" : "")
          + '"><span class="review__letter">'
          + esc(String.fromCharCode(65 + index)) + ".</span>"
          + esc(options[index]) + "</li>";
      }
      html += "</ol>";
      if (q.explanation) {
        html += '<p class="review__why"><strong>Why:</strong> '
          + esc(q.explanation) + "</p>";
      }
    }
    html += "</li>";
  }
  html += "</ol>";

  html += '<div class="dialog__actions">'
    + '<button class="btn" data-close type="button">Close</button></div>';
  dlg.innerHTML = html;
  dlg.querySelector("[data-close]").onclick = () => { dlg.close(); dlg.remove(); };
}

/* --------------------------------------------------------------- actions --- */

/**
 * Open a classroom session for a class.
 *
 * The join code is returned once, here, and is shown on the student's profile
 * afterwards - it is written on the board for the class to read out, so it is
 * not a secret and it does not need a "shown only once" warning.
 */
async function openClassSession(classId) {
  const dlg = document.createElement("dialog");
  dlg.className = "dialog";
  dlg.innerHTML = "<h3>Open a session</h3>"
    + '<p class="dialog__body">A session is a timed window. The join code it '
    + "produces is what students type to link their device.</p>"
    + '<div class="form__row"><label for="session-label">Label</label>'
    + '<input id="session-label" type="text" value="Lesson"></div>'
    + '<div class="form__row"><label for="session-lesson">Lesson number (1-8)</label>'
    + '<input id="session-lesson" type="number" min="1" max="8" value="1"></div>'
    + '<div class="form__row"><label for="session-hours">Open for (hours)</label>'
    + '<input id="session-hours" type="number" min="0.25" step="0.25" value="1"></div>'
    + '<div class="dialog__actions">'
    + '<button class="btn btn--quiet" data-cancel type="button">Cancel</button>'
    + '<button class="btn" data-save type="button">Open session</button></div>';
  document.body.appendChild(dlg);
  dlg.showModal();
  const close = () => { dlg.close(); dlg.remove(); };
  dlg.querySelector("[data-cancel]").onclick = close;
  dlg.addEventListener("close", () => { if (dlg.isConnected) close(); });
  dlg.querySelector("[data-save]").onclick = async () => {
    const lesson = parseInt(dlg.querySelector("#session-lesson").value, 10);
    const hours = parseFloat(dlg.querySelector("#session-hours").value);
    const label = dlg.querySelector("#session-label").value.trim();
    if (!Number.isInteger(lesson) || lesson < 1 || lesson > 8) {
      toast("A lesson number between 1 and 8 is required.", "error");
      return;
    }
    if (!isFinite(hours) || hours <= 0) {
      toast("The session needs a length in hours.", "error");
      return;
    }
    try {
      const out = await api("POST",
        "/v1/classes/" + classId + "/classroom-sessions", {
          label: label || "Lesson",
          content_session_no: lesson,
          opens_at: new Date().toISOString(),
          closes_at: new Date(Date.now() + hours * 3600e3).toISOString(),
        });
      const created = out.classroom_session || {};
      close();
      // Render first, toast second - see toast(): the profile is the durable
      // copy of the code.
      if (state.activeStudentId) {
        await renderStudentProfile(state.activeStudentId);
      }
      const codeText = created.pin
        ? " Join code " + created.pin + " - write it on the board."
        : "";
      toast("Session " + (created.label || "session") + " opened." + codeText, "ok");
    } catch (err) {
      toast(err.message || "Could not open the session.", "error");
    }
  };
}

/**
 * Copy the join code to the clipboard, for writing it on the board.
 *
 * The code is already on this page in plain sight - a teacher who can read it
 * can certainly type it - so the clipboard is not the sensitive act; being
 * unable to get six digits from a projector into a phone is.
 */
async function copyJoinCode(code) {
  try {
    if (navigator.clipboard && navigator.clipboard.writeText) {
      await navigator.clipboard.writeText(code);
    } else {
      const holder = document.createElement("textarea");
      holder.value = code;
      holder.setAttribute("readonly", "");
      holder.style.position = "fixed";
      holder.style.opacity = "0";
      document.body.appendChild(holder);
      holder.select();
      document.execCommand("copy");
      document.body.removeChild(holder);
    }
    toast("Join code copied. Write it on the board.", "ok");
  } catch (err) {
    toast("Could not copy. Write the code down from the page.", "error");
  }
}

/**
 * Export the results the teacher is looking at as CSV.
 *
 * The filter state is sent to the SERVER as query parameters, so the file
 * contains exactly the rows the teacher is looking at and the filtering is the
 * server's own - a client cannot claim a filter it did not apply. The bearer
 * token cannot go in a URL, so the download is fetched with the session and
 * handed to the browser as a blob rather than navigated to.
 */
async function exportCsv() {
  const params = new URLSearchParams();
  const f = state.filters;
  if (f.grade) params.set("grade", f.grade);
  if (f.section) params.set("section", f.section);
  if (f.class) params.set("class", f.class);
  if (f.assessment) {
    const [law, session] = String(f.assessment).split("|");
    if (law) params.set("law", law);
    if (session) params.set("session", session);
  }
  if (f.student.trim()) params.set("student", f.student.trim());
  if (f.from) params.set("from", f.from);
  if (f.to) params.set("to", f.to);
  const query = params.toString();
  const path = f.class
    ? "/v1/classes/" + f.class + "/export.csv" + (query ? "?" + query : "")
    : "/v1/dashboard/export.csv" + (query ? "?" + query : "");
  try {
    const text = await apiRaw("GET", path);
    const blob = new Blob([text], { type: "text/csv;charset=utf-8" });
    const url = URL.createObjectURL(blob);
    const link = document.createElement("a");
    link.href = url;
    link.download = "official-results.csv";
    document.body.appendChild(link);
    link.click();
    document.body.removeChild(link);
    URL.revokeObjectURL(url);
    toast("CSV exported.", "ok");
  } catch (err) {
    toast(err.message || "Could not export the CSV.", "error");
  }
}

/* --------------------------------------------------------------- routing --- */

function show(route) {
  if (route === "students") return renderStudents();
  if (route === "results") return renderResults();
  if (route === "learning") return renderLearning();
  if (route === "account") return renderAccount();
  return renderHome();
}

function render() {
  if (state.view === "student") {
    return renderStudentProfile(state.activeStudentId);
  }
  if (state.view === "students") return renderStudents();
  if (state.view === "results") return renderResults();
  if (state.view === "learning") return renderLearning();
  if (state.view === "account") return renderAccount();
  return renderHome();
}

/* --------------------------------------------------------------- wiring --- */

// Clear the error as soon as the teacher types. A stale message from an
// earlier attempt - "your session ended" left over from a token that expired
// on a previous page load - otherwise sits there looking like the verdict on
// the credentials being typed now.
for (const id of ["username", "password"]) {
  const field = document.getElementById(id);
  if (field) {
    field.addEventListener("input", () => {
      if (!state.token) hideLoginError();
    });
  }
}

function init() {
  document.getElementById("login-form").addEventListener("submit", handleLogin);
  // Show/hide for the LOGIN password field: type="button" in the markup so it
  // can never submit the form, and toggling changes only the input's type -
  // the entered password value is preserved exactly, in both directions.
  const passwordToggle = document.getElementById("password-toggle");
  if (passwordToggle) {
    passwordToggle.addEventListener("click", () => {
      const field = document.getElementById("password");
      if (!field) return;
      const showing = field.type === "text";
      field.type = showing ? "password" : "text";
      const label = showing ? "Show password" : "Hide password";
      passwordToggle.setAttribute("aria-label", label);
      passwordToggle.title = label;
      passwordToggle.setAttribute("aria-pressed", showing ? "false" : "true");
      const glyph = passwordToggle.querySelector(".password-toggle__icon");
      if (glyph) glyph.innerHTML = icon(showing ? "eye" : "eye-off", 20);
      field.focus();
    });
  }
  document.getElementById("logout").addEventListener("click", handleLogout);
  // The sign-out in the mobile navigation panel is a second control for the
  // same action, so it gets its own handler rather than a shared id.
  const mobileLogout = document.getElementById("logout-mobile");
  if (mobileLogout) mobileLogout.addEventListener("click", handleLogout);

  // The four sections, built from the one set of icons.
  buildNav();

  // The mobile navigation panel.
  const toggle = document.getElementById("nav-toggle");
  if (toggle) {
    toggle.addEventListener("click", () => {
      if (navIsOpen()) closeNav();
      else openNav();
    });
  }
  // Escape closes the panel: a disclosure that swallows the Escape key
  // strands a keyboard user inside it.
  document.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && navIsOpen()) {
      closeNav();
      if (toggle) toggle.focus();
    }
  });
  // A click anywhere else closes it too, so the panel never sits open over
  // the page after the teacher has started reading.
  document.addEventListener("click", (event) => {
    if (!navIsOpen()) return;
    const nav = document.getElementById("primary-nav");
    const head = toggle;
    if (nav && nav.contains(event.target)) return;
    if (head && head.contains(event.target)) return;
    closeNav();
  });

  // One delegated listener for the whole main region. Every data-* attribute is
  // read at the time of the click, so a stale row cannot act on a deleted id.
  document.getElementById("main").addEventListener("click", async (event) => {
    const target = event.target.closest(
      "[data-student],[data-student-sort],[data-back-students],[data-open-session],"
      + "[data-copy],[data-export-csv],[data-review],[data-sort],"
      + "[data-clear-filters],[data-clear-students],[data-lowest-first],"
      + "[data-reveal],[data-edit-student],[data-archive-student],"
      + "[data-restore-student],[data-delete-student],[data-reset-pin],"
      + "[data-clear-selection],[data-bulk-archive],[data-bulk-delete]");
    if (!target) return;

    if (target.hasAttribute("data-reveal")) {
      const field = document.getElementById(target.getAttribute("data-reveal"));
      if (field) {
        const hidden = field.type === "password";
        field.type = hidden ? "text" : "password";
        // Both the word and the eye change, and the button says which state
        // it is in - to a screen reader as well as to an eye.
        const label = target.querySelector(".reveal__label");
        if (label) label.textContent = hidden ? "Hide" : "Show";
        const glyph = target.querySelector(".reveal__icon");
        if (glyph) glyph.innerHTML = icon(hidden ? "eye-off" : "eye", 15);
        const name = target.getAttribute("data-reveal-name") || "password";
        target.setAttribute("aria-label",
          (hidden ? "Hide" : "Show") + " the " + name);
        target.setAttribute("aria-pressed", hidden ? "true" : "false");
      }
      return;
    }

    // Student management actions (directory rows and the profile page).
    if (target.hasAttribute("data-edit-student")) {
      return openEditStudentDialog(target);
    }
    if (target.hasAttribute("data-archive-student")) {
      return confirmArchiveStudent(
        target.getAttribute("data-archive-student"),
        target.getAttribute("data-archive-name"));
    }
    if (target.hasAttribute("data-restore-student")) {
      return restoreStudent(target.getAttribute("data-restore-student"));
    }
    if (target.hasAttribute("data-delete-student")) {
      return confirmDeleteStudent(
        target.getAttribute("data-delete-student"),
        target.getAttribute("data-delete-name"),
        target.getAttribute("data-delete-code"));
    }
    if (target.hasAttribute("data-clear-selection")) {
      state.selectedStudents.clear();
      return paintStudents();
    }
    if (target.hasAttribute("data-bulk-archive")) {
      return confirmBulkArchive();
    }
    if (target.hasAttribute("data-bulk-delete")) {
      return confirmBulkDelete();
    }
    if (target.hasAttribute("data-reset-pin")) {
      return confirmResetStudentPin(
        target.getAttribute("data-reset-pin"),
        target.getAttribute("data-reset-name"));
    }

    // Opening a student, and the join code of their class.
    if (target.hasAttribute("data-student")) {
      state.activeStudentId = target.getAttribute("data-student");
      return renderStudentProfile(state.activeStudentId);
    }
    if (target.hasAttribute("data-back-students")) {
      state.activeStudentId = null;
      return renderStudents();
    }
    if (target.hasAttribute("data-open-session")) {
      return openClassSession(target.getAttribute("data-open-session"));
    }
    if (target.hasAttribute("data-copy")) {
      return copyJoinCode(target.getAttribute("data-copy"));
    }
    if (target.hasAttribute("data-export-csv")) {
      return exportCsv();
    }
    if (target.hasAttribute("data-review")) {
      return openReview(target.getAttribute("data-review"),
        target.getAttribute("data-class"));
    }
    if (target.hasAttribute("data-student-sort")) {
      const key = target.getAttribute("data-student-sort");
      // Clicking the sorted column flips it; clicking anything else starts at
      // ascending for a name and descending for a score - the order a teacher
      // reads a list of names, and the order a teacher reads a list of scores.
      if (state.studentSort.key === key) state.studentSort.dir = -state.studentSort.dir;
      else {
        state.studentSort = {
          key: key,
          dir: (key === "latest" || key === "average") ? -1 : 1,
        };
      }
      return paintStudents();
    }
    if (target.hasAttribute("data-clear-students")) {
      state.studentFilters = { name: "", grade: "", section: "" };
      if (state.studentsArchived) {
        state.studentsArchived = false;
        return renderStudents();
      }
      return paintStudents();
    }
    if (target.hasAttribute("data-lowest-first")) {
      // The lowest score first: the students whose results are worth looking
      // at, without a rule that decides who is "at risk".
      state.sort = { key: "score", dir: 1 };
      return paintResults();
    }
    if (target.hasAttribute("data-sort")) {
      const key = target.getAttribute("data-sort");
      // Clicking the sorted column flips it; clicking anything else starts at
      // descending for a date column and ascending for a name column - the
      // order a teacher reads a name list in.
      if (state.sort.key === key) state.sort.dir = -state.sort.dir;
      else {
        state.sort = {
          key: key,
          dir: (key === "received" || key === "score" || key === "xp"
            || key === "average") ? -1 : 1,
        };
      }
      return paintResults();
    }
    if (target.hasAttribute("data-clear-filters")) {
      state.filters = Object.assign({}, RESULTS_FILTER_DEFAULTS);
      return paintResults();
    }
  });

  document.getElementById("main").addEventListener("change", (event) => {
    // Any filter that changes repaints from the rows already loaded. The date
    // fields fire `change` on commit, so a half-typed date never repaints.
    if (event.target && /^(f-class|f-grade|f-section|f-assessment|f-from|f-to)$/
      .test(event.target.id || "")) {
      return readFiltersFromDom();
    }
    if (event.target && event.target.id === "select-all-students") {
      // Select-all means the currently shown (filtered) rows only.
      const visible = filteredStudents();
      if (event.target.checked) {
        for (const s of visible) {
          if (s.student_id) state.selectedStudents.add(String(s.student_id));
        }
      } else {
        for (const s of visible) {
          if (s.student_id) state.selectedStudents.delete(String(s.student_id));
        }
      }
      return paintStudents();
    }
    if (event.target && event.target.getAttribute
      && event.target.getAttribute("data-select-student")) {
      const sid = event.target.getAttribute("data-select-student");
      if (event.target.checked) state.selectedStudents.add(sid);
      else state.selectedStudents.delete(sid);
      return updateBulkBar();
    }
    if (event.target && event.target.id === "s-archived") {
      state.studentsArchived = event.target.value === "1";
      // Active and archived lists are disjoint; stale ticks must not carry.
      state.selectedStudents.clear();
      return renderStudents();
    }
    if (event.target && /^(s-grade|s-section)$/.test(event.target.id || "")) {
      return readStudentFiltersFromDom();
    }
  });

  // The search boxes repaint as they are typed, because a teacher looking for
  // one student should not have to press anything.
  document.getElementById("main").addEventListener("input", (event) => {
    if (event.target && event.target.id === "f-student") {
      return readFiltersFromDom();
    }
    if (event.target && event.target.id === "s-name") {
      return readStudentFiltersFromDom();
    }
  });

  if (restoreSession()) {
    enterApp();
  } else {
    document.getElementById("login-view").hidden = false;
  }
}


/** Re-read the directory filters and repaint, without another request. */
function readStudentFiltersFromDom() {
  const value = (id) => {
    const el = document.getElementById(id);
    return el ? el.value : "";
  };
  state.studentFilters = {
    name: value("s-name"),
    grade: value("s-grade"),
    section: value("s-section"),
  };
  paintStudents();
}

document.addEventListener("DOMContentLoaded", init);
