-- Newton's Playground - Cloudflare D1 schema, migration 7.
--
-- Rate limit buckets.
--
-- NO ANALOGUE IN THE LOCAL SCHEMA, and the difference is deliberate.
--
-- `backend/app/ratelimit.py` keeps its counters in a dict on the server object:
-- one process, one set of counters. A Worker has no such thing. An isolate's
-- global memory is shared by an unbounded number of concurrent requests, is
-- discarded whenever the isolate is evicted, and is not shared with the next
-- isolate at all. A limiter built on it would limit one isolate's slice of traffic
-- and nothing else - it would look configured and do almost nothing, which is
-- worse than no limiter.
--
-- So the counters live in D1, beside everything else. Only four routes write a
-- row here: login, register, enroll and authorize. The attempt routes are not
-- rate limited (they authenticate by an indexed hash lookup rather than PBKDF2,
-- and carry their own per-device throttles), so the steady-state row count is the
-- number of distinct callers that touched those four routes in one window.
--
-- bucket_key is "<limiter name>|<caller address>". The caller address is
-- `CF-Connecting-IP`, which Cloudflare's edge overwrites with the real client
-- address on every request. It cannot be spoofed by the caller - which is the
-- property `X-Forwarded-For` does not have, and which the local limiter got from
-- the socket peer instead. `X-Forwarded-For` is still ignored.

CREATE TABLE IF NOT EXISTS rate_limit_buckets (
    bucket_key   TEXT    PRIMARY KEY,
    window_start INTEGER NOT NULL,
    count        INTEGER NOT NULL CHECK (count >= 0)
);

CREATE INDEX IF NOT EXISTS ix_rl_window ON rate_limit_buckets (window_start);