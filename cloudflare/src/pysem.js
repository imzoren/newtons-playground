/**
 * Python semantics the port has to reproduce exactly.
 *
 * The backend is Python, the Worker is JavaScript, and a handful of Python
 * behaviours are observable through the wire contract. Each helper here exists
 * because getting it wrong changes an answer a test asserts.
 */

// ---------------------------------------------------------------- time

/**
 * `YYYY-MM-DDTHH:MM:SS.sssZ` - the format `backend/app/directory.py:_now_iso`
 * produces, and the one every timestamp comparison in this system depends on.
 *
 * It is load-bearing: `expires_at <= now`, `now < opens_at`,
 * `blocked_until > now` and `ORDER BY created_at DESC` are all LEXICOGRAPHIC
 * string comparisons, not datetime arithmetic. Any format that sorts correctly
 * would work, but this is the one the local backend writes, so a database moved
 * between the two keeps ordering correctly.
 *
 * `Date.prototype.toISOString` already emits exactly three fractional digits,
 * so this is the same string Python produces with
 * `strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z"`.
 */
export function nowIso(date = new Date()) {
  return date.toISOString();
}

export function nowPlus(seconds, reference) {
  return new Date(Date.parse(reference) + seconds * 1000).toISOString();
}

export function nowMinus(seconds, reference) {
  return new Date(Date.parse(reference) - seconds * 1000).toISOString();
}

// ---------------------------------------------------------------- numbers

/**
 * Python's `round()`: half to EVEN, not half away from zero.
 *
 * `Math.round(2.5)` is 3; `round(2.5)` is 2. `compute_score` in verify.py is
 * the only place this is observable, and it divides two integers, but a
 * difference here would change a stored `pct`, which is an official record.
 */
export function pyRound(value) {
  const floor = Math.floor(value);
  const diff = value - floor;
  if (diff > 0.5) return floor + 1;
  if (diff < 0.5) return floor;
  // Exactly .5 - round to the even neighbour.
  return floor % 2 === 0 ? floor : floor + 1;
}

/** Python's `round(value, digits)`, to the accuracy the callers need. */
export function pyRoundTo(value, digits) {
  const scale = Math.pow(10, digits);
  return pyRound(value * scale) / scale;
}

/**
 * Python's `int(value)`, including its willingness to coerce.
 *
 * Returns `null` where Python would raise `ValueError`/`TypeError`. Note that
 * Python's `bool` IS an `int`, and that `int("3.5")` raises while
 * `int(3.7)` truncates - both of which verify.py relies on distinguishing.
 */
export function pyInt(value) {
  if (typeof value === 'boolean') return value ? 1 : 0;
  if (typeof value === 'number') {
    if (!Number.isFinite(value)) return null;
    return Math.trunc(value);
  }
  if (typeof value === 'string') {
    const text = value.trim();
    if (!/^[+-]?\d+$/.test(text)) return null;
    const parsed = Number.parseInt(text, 10);
    return Number.isSafeInteger(parsed) ? parsed : null;
  }
  return null;
}

/** `_as_int` in server.py / sync.py: -1 for anything that is not convertible. */
export function asInt(value) {
  const parsed = pyInt(value);
  return parsed === null ? -1 : parsed;
}

// ---------------------------------------------------------------- json

const ESCAPES = {
  '"': '\\"',
  '\\': '\\\\',
  '\b': '\\b',
  '\f': '\\f',
  '\n': '\\n',
  '\r': '\\r',
  '\t': '\\t',
};

/**
 * Escape one string exactly as Python's `json.dumps(..., ensure_ascii=True)`
 * does.
 *
 * This is not cosmetic. `semantic.hash_payload` hashes the JSON encoding of the
 * canonical payload, and that hash is what decides whether a retried attempt is
 * a `duplicate` or a `409 ATTEMPT_ID_CONFLICT`. If the Worker encoded a question
 * id differently from the backend that wrote the row, a legitimate retry would
 * come back as a conflict and the learner's queued attempt would be stuck.
 */
export function jsonEscapeAscii(text) {
  let out = '';
  for (const ch of text) {
    const code = ch.codePointAt(0);
    const escape = ESCAPES[ch];
    if (escape !== undefined) {
      out += escape;
    } else if (code < 0x20) {
      out += `\\u${code.toString(16).padStart(4, '0')}`;
    } else if (code < 0x7f) {
      out += ch;
    } else if (code <= 0xffff) {
      out += `\\u${code.toString(16).padStart(4, '0')}`;
    } else {
      const adjusted = code - 0x10000;
      const high = 0xd800 + (adjusted >> 10);
      const low = 0xdc00 + (adjusted & 0x3ff);
      out += `\\u${high.toString(16).padStart(4, '0')}`;
      out += `\\u${low.toString(16).padStart(4, '0')}`;
    }
  }
  return out;
}