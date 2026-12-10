/* Executes the REAL dashboard client, under a DOM small enough to fit here.
   ---------------------------------------------------------------------------
   Run by `test_37_dashboard_browsed.py`:

       node backend/tests/dashboard_toast_driver.js <path/to/app.js>

   and asked one question: after an action that ends in a re-render, is the
   confirmation message still attached to the view?

   ## WHY AN EXECUTION TEST AND NOT A SOURCE GREP

   The defect it guards (audit D1) is an ORDERING bug: `toast()` prepends a
   message node to `#view`, and the render that follows the same action rebuilds
   `#view` with `innerHTML`, which replaces the element's children - so the
   message is detached within the same tick. Asserting that "toast comes after
   renderClasses in the file" would catch a rearrangement of the source but not
   the property anyone actually cares about: a teacher holding a one-time
   enrollment PIN. So the client is loaded for real and driven through the three
   PIN-bearing actions.

   ## WHAT THE SHIM IS, AND WHAT IT DELIBERATELY IS NOT

   It implements only what these code paths touch: `getElementById`,
   `createElement`, `prepend`/`appendChild`/`remove`, `innerHTML`,
   `textContent`, `className`, attributes, listeners, `querySelector`, and a
   `<dialog>` that confirms itself. The one behaviour that is modelled
   faithfully - because it IS the bug - is `innerHTML` discarding the node's
   current children on assignment.

   It is not a browser and does not pretend to be: there is no layout, no CSS,
   no event loop beyond microtasks, and timers never fire (the 7-second PIN
   dismissal is therefore never what removes the message; if the render removed
   it, the render is what the test sees).

   Exits non-zero if the client throws; otherwise prints one JSON report on
   stdout, with a scenario per dashboard action that shows a message.
*/
"use strict";

const fs = require("fs");
const vm = require("vm");

const APP_PATH = process.argv[2];
if (!APP_PATH) {
  process.stderr.write(
    "usage: node dashboard_toast_driver.js <path/to/app.js>\n");
  process.exit(2);
}

/* ------------------------------------------------------------------- DOM --- */

class Element {
  constructor(tag) {
    this.tagName = String(tag || "div").toUpperCase();
    this.children = [];
    this._parent = null;
    this._html = "";
    this._text = "";
    this.className = "";
    this.id = "";
    this.hidden = false;
    this.disabled = false;
    this.value = "";
    this.dataset = {};
    this.style = {};
    this.attributes = {};
    this.isConnected = true;
    this._closed = false;
    this._listeners = new Map();
    this._selectors = new Map();
  }

  get innerHTML() {
    return this._html;
  }

  set innerHTML(value) {
    // THE BEHAVIOUR UNDER TEST. The browser parses the markup and makes it the
    // element's children, dropping whatever was attached before - which, for
    // app.js, means a toast prepended a moment earlier. Modelling this
    // faithfully is the entire reason this driver exists: with a shim that
    // appended instead of replaced, the defect could not be observed at all.
    this._html = String(value);
    for (const child of this.children) {
      child._parent = null;
    }
    this.children = [];
  }

  get textContent() {
    return this._text;
  }

  set textContent(value) {
    this._text = String(value);
  }

  get classList() {
    const self = this;
    const names = () =>
      self.className.split(/\s+/).filter((n) => n.length > 0);
    const write = (list) => { self.className = list.join(" "); };
    return {
      contains: (name) => names().includes(name),
      add: (name) => { const n = names(); if (!n.includes(name)) n.push(name); write(n); },
      remove: (name) => write(names().filter((x) => x !== name)),
      toggle: (name, force) => {
        const has = names().includes(name);
        const want = force === undefined ? !has : Boolean(force);
        if (want && !has) names().push(name);
        if (!want && has) write(names().filter((x) => x !== name));
        return want;
      },
    };
  }

  prepend(node) {
    this._detach(node);
    node._parent = this;
    this.children.unshift(node);
  }

  appendChild(node) {
    this._detach(node);
    node._parent = this;
    this.children.push(node);
    return node;
  }

  removeChild(node) {
    this._detach(node);
    return node;
  }

  _detach(node) {
    if (node._parent) {
      const at = node._parent.children.indexOf(node);
      if (at >= 0) {
        node._parent.children.splice(at, 1);
      }
      node._parent = null;
    }
  }

  remove() {
    this._detach(this);
    this.isConnected = false;
  }

  setAttribute(name, value) {
    this.attributes[name] = String(value);
  }

  getAttribute(name) {
    return Object.prototype.hasOwnProperty.call(this.attributes, name)
      ? this.attributes[name] : null;
  }

  hasAttribute(name) {
    return Object.prototype.hasOwnProperty.call(this.attributes, name);
  }

  removeAttribute(name) {
    delete this.attributes[name];
  }

  addEventListener(type, handler) {
    if (!this._listeners.has(type)) {
      this._listeners.set(type, []);
    }
    this._listeners.get(type).push(handler);
  }

  removeEventListener(type, handler) {
    const list = this._listeners.get(type) || [];
    const at = list.indexOf(handler);
    if (at >= 0) {
      list.splice(at, 1);
    }
  }

  // Elements the driver never renders are answered with a stub per selector, so
  // assigning `onclick` to it and calling it later both hit the same object -
  // which is how the self-confirming dialog below is driven.
  querySelector(selector) {
    if (!this._selectors.has(selector)) {
      this._selectors.set(selector, new Element("stub"));
    }
    return this._selectors.get(selector);
  }

  querySelectorAll() {
    return [];
  }

  closest() {
    return null;
  }

  focus() {}

  reset() {}

  // The export action builds a link and clicks it. There is no browser here,
  // so the click is a no-op - what is under test is the message it leaves.
  click() {}

  // `<dialog>.showModal()` parks the dialog on screen; a human then clicks a
  // button. The driver's human always confirms, so the click is scheduled as a
  // microtask - strictly AFTER the synchronous code in `confirm()` has assigned
  // the handlers, exactly as a real click could never happen sooner.
  showModal() {
    queueMicrotask(() => {
      // The confirmation dialog answers on [data-yes]; the forms answer on
      // [data-save]. The driver's human always confirms, whichever it is.
      //
      // The selector is asked for each in turn and the FIRST ONE THAT HAS A
      // HANDLER is the one clicked: `querySelector` here always answers with
      // a stub, so a stub without a handler has to be stepped over rather
      // than treated as the answer.
      // The session form's fields. A browser would carry the defaults the
      // form was built with; here they have to be set, and `querySelector`
      // answers with the SAME stub for the same selector, so what is set
      // here is what the handler reads.
      this.querySelector("#session-label").value = "Lesson";
      this.querySelector("#session-lesson").value = "1";
      this.querySelector("#session-hours").value = "1";
      for (const selector of ["[data-yes]", "[data-save]"]) {
        const button = this.querySelector(selector);
        if (button && typeof button.onclick === "function") {
          button.onclick();
          return;
        }
      }
    });
  }

  // Firing `close` synchronously would re-enter `confirm()`'s `done()` before
  // the dialog is detached, and a real browser fires it from a queued task, so
  // the event is deferred the same way. By the time it runs, `remove()` has
  // already cleared `isConnected` and the listener stands down.
  close() {
    if (this._closed) {
      return;
    }
    this._closed = true;
    queueMicrotask(() => {
      const handlers = this._listeners.get("close") || [];
      for (const handler of handlers) {
        handler();
      }
    });
  }
}

/* --------------------------------------------------------------- responses - */

const RESPONSES = {
  "GET /v1/dashboard/summary": {
    summary: {
      classes: 1, students: 1, assessments: 1, assessments_completed: 1,
      groups: 1, results: 0, average_pct: 75,
    },
  },
  "GET /v1/classes": {
    classes: [{
      id: 41, class_code: "K7M2Q", display_name: "Grade 10",
      enrollment_status: "open",
    }],
  },
  "GET /v1/dashboard/students": {
    students: [{
      student_id: 5, roster_id: 7, student_name: "Ada Lovelace",
      student_grade: "9", student_section: "St. Lucia",
      class_id: 41, class_name: "Grade 10", class_code: "K7M2Q",
      attempts: 2, best_pct: 100, average_pct: 87.5, latest_pct: 75,
      last_attempt_at: "2026-10-14T09:30:00.000Z", active_device_count: 1,
    }],
  },
  "GET /v1/dashboard/students/5": {
    student: {
      student_id: 5, student_name: "Ada Lovelace",
      student_grade: "9", student_section: "St. Lucia",
      class_id: 41, class_name: "Grade 10", class_code: "K7M2Q",
      enrollment_status: "enrolled", active_devices: 1,
      attempts: [], attempts_count: 0, best_pct: null, average_pct: null,
      latest_pct: null, last_attempt_at: null, total_xp: 0,
      perfect_attempts: 0, join_code: "5521", session_open: true,
    },
  },
  "GET /v1/classes/41/detail": {
    detail: {
      class: { id: 41, class_code: "K7M2Q", display_name: "Grade 10" },
      roster: [{
        id: 7, roster_ref: "S-01", display_name: "Ada Lovelace",
        student_id: null, active_device_count: 0,
      }],
      students: [{
        student_id: null, roster_id: 7, student_name: "Ada Lovelace",
        attempts: 0, best_pct: null, average_pct: null, latest_pct: null,
        perfect_attempts: null, last_attempt_at: null,
      }],
      classroom_sessions: [{
        id: 3, label: "Lab", content_session_no: 1, status: "open",
        // The join code the teacher writes on the board, and the one the table
        // shows for as long as the window can be entered.
        pin_active: "5521",
        opens_at: "2026-10-14T09:00:00.000Z",
        closes_at: "2026-10-14T10:00:00.000Z",
      }],
      results: [],
      result_count: 0,
    },
  },
  "GET /v1/dashboard/export.csv": "student_name,grade,section\nAna,9,St. Lucia\n",
  "POST /v1/classes": {
    class: { id: 42, class_code: "N3P9T", display_name: "Physics" },
  },
  "POST /v1/classes/41/roster": {
    roster_entry: { id: 8, roster_ref: "S-02", display_name: "Grace", pin: "7391" },
  },
  "POST /v1/classes/41/classroom-sessions": {
    classroom_session: {
      id: 4, label: "Lab", content_session_no: 1, pin: "5521", status: "open",
    },
  },
  "POST /v1/classes/41/classroom-sessions/3/rotate-pin": { pin: "9081" },
  "DELETE /v1/classes/41/classroom-sessions/3": { deleted: true },
  "POST /v1/classes/41/roster/7/release-device": { released: true },
};

/* ----------------------------------------------------------------- world --- */

const elements = new Map();
const requests = [];
let prompts = [];

const document = {
  body: new Element("body"),
  getElementById(id) {
    if (!elements.has(id)) {
      elements.set(id, new Element("div"));
    }
    return elements.get(id);
  },
  createElement(tag) {
    return new Element(tag);
  },
  querySelectorAll() {
    return [];
  },
  addEventListener() {
    // `DOMContentLoaded` is never dispatched, so `init()` never runs: this
    // driver drives the action functions directly, and the wiring they depend
    // on is not what is under test.
  },
};

const sandbox = {
  console,
  document,
  // Timers are inert on purpose. The 7-second PIN dismissal would otherwise
  // hold the Node process open per scenario, and no assertion here depends on a
  // timer firing: what is being checked is attachment to the DOM after the
  // render, and a message removed by the render is removed without one.
  setTimeout: () => 0,
  clearTimeout: () => {},
  queueMicrotask,
  AbortController,
  fetch: async (path, options) => {
    const key = (options && options.method ? options.method : "GET")
      + " " + path;
    requests.push(key);
    const payload = RESPONSES[key];
    if (!payload) {
      throw new Error("driver has no canned response for " + key);
    }
    // Rotating a PIN replaces it in the class detail, so the table the
    // teacher is looking at carries the NEW one. This is what the server
    // does - the old PIN stops working at once and the new one is shown in
    // the table - and it is the only way the driver can show where a
    // rotated PIN ends up for the teacher.
    if (key === "POST /v1/classes/41/classroom-sessions/3/rotate-pin") {
      const detail = RESPONSES["GET /v1/classes/41/detail"].detail;
      for (const window of detail.classroom_sessions) {
        if (window.id === 3) window.pin_active = payload.pin;
      }
    }
    const text = JSON.stringify(payload);
    return { ok: true, status: 200, text: async () => text };
  },
  prompt: () => {
    if (!prompts.length) {
      throw new Error("the client asked for a prompt this scenario did not queue");
    }
    return prompts.shift();
  },
  sessionStorage: {
    _data: new Map(),
    getItem(k) { return this._data.has(k) ? this._data.get(k) : null; },
    setItem(k, v) { this._data.set(k, String(v)); },
    removeItem(k) { this._data.delete(k); },
  },
  // The clipboard the copy action writes to. There is no clipboard here, and
  // none is needed: what is under test is the message that follows.
  navigator: {
    clipboard: {
      writeText: async () => {},
    },
  },
  // The three browser APIs the export action uses, reduced to what it needs:
  // a query string it can build, a blob it can wrap, and a URL it can hand
  // over. The file's CONTENT is not what this test is about.
  URLSearchParams: class {
    constructor() { this._pairs = []; }
    set(k, v) { this._pairs.push([String(k), String(v)]); }
    toString() {
      return this._pairs.map(([k, v]) => k + "=" + encodeURIComponent(v)).join("&");
    }
  },
  Blob: class {
    constructor(parts) { this.parts = parts; }
  },
  URL: {
    createObjectURL() { return "blob:driver"; },
    revokeObjectURL() {},
  },
};

const context = vm.createContext(sandbox);
vm.runInContext(source(), context, { filename: "app.js" });

function source() {
  return fs.readFileSync(APP_PATH, "utf8");
}

/* ------------------------------------------------------------- scenarios --- */

function resetView() {
  const view = document.getElementById("view");
  view.innerHTML = "";
  view._text = "";
}

// What the teacher can actually see: message nodes still attached to the view,
// in their classes and their words, plus the page underneath them.
function report() {
  const view = document.getElementById("view");
  return {
    page_has_students: view.innerHTML.includes("Students"),
    page_has_directory: view.innerHTML.includes("Student directory"),
    // The page itself, so a caller can check that a number the teacher needs
    // (a join code) is on the screen, and not only in a message.
    page_text: view.innerHTML,
    // Whether the page's markup BALANCES.
    //
    // An unbalanced page is not a cosmetic problem: a section head left open
    // puts everything after it inside a flex ROW, which is how a summary of
    // five numbers ended up as a narrow column down the side of the page.
    // Counting the tags is a cheap way to catch it before a teacher does.
    balanced: balancedMarkup(view.innerHTML),
    attached_messages: view.children
      .filter((node) => /(^|\s)msg(\s|$)/.test(node.className))
      .map((node) => ({
        classes: node.className,
        role: node.getAttribute("role"),
        text: node.textContent,
        attached_to_view: node._parent === view,
      })),
    requests: requests.slice(),
  };
}

/**
 * Whether the markup's tags balance.
 *
 * Every open tag must have a close and vice versa. The tags are counted
 * rather than parsed: a browser would fix a missing close by nesting the rest
 * of the page inside it, and that nesting is exactly the bug this catches.
 */
function balancedMarkup(html) {
  const opens = (html.match(/<div\b/g) || []).length;
  const closes = (html.match(/<\/div>/g) || []).length;
  return opens === closes;
}

async function run(name, setup) {
  resetView();
  requests.length = 0;
  prompts = setup.prompts || [];
  // Signed in and looking at a student - the state the actions above assume.
  vm.runInContext(
    'state.token = "driver-token"; state.who = { email: "t@example.invalid" };'
    + "state.activeStudentId = 5;", context);
  const scenarios = {};
  try {
    await vm.runInContext(setup.call, context);
    // Some actions finish in a dialog: the click handler is a promise the
    // call above does not await, so the page it renders and the message it
    // leaves are still on their way. A tick of the real clock lets them
    // arrive before the page is read.
    await new Promise((resolve) => setTimeout(resolve, 60));
    scenarios[name] = Object.assign({ ok: true }, report());
  } catch (err) {
    scenarios[name] = {
      ok: false,
      error: String(err && err.stack ? err.stack : err),
    };
  }
  return scenarios;
}

async function main() {
  const out = {};

  // The actions that are left, and that put a message on the teacher's
  // screen.
  //
  // There is deliberately no scenario for creating a class, editing a
  // roster, releasing a device or ending a session: those controls are gone
  // from the teacher-facing dashboard, and a scenario for a retired action
  // would keep the retired action alive.
  Object.assign(out, await run("open_session", {
    prompts: ["Lab", "1", "1"],
    call: "openClassSession(41)",
  }));
  Object.assign(out, await run("copy_code", {
    call: "copyJoinCode('5521')",
  }));
  Object.assign(out, await run("export_csv", {
    call: "exportCsv()",
  }));

  // The two views a teacher reads most, rendered and checked for balance.
  Object.assign(out, await run("students_page", {
    call: "renderStudents()",
  }));
  Object.assign(out, await run("profile_page", {
    call: "renderStudentProfile(5)",
  }));

  process.stdout.write(JSON.stringify(out, null, 2));
}

main().then(() => process.exit(0)).catch((err) => {
  process.stderr.write(String(err && err.stack ? err.stack : err) + "\n");
  process.exit(1);
});
