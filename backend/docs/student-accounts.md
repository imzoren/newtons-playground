# Student Accounts — Developer Notes

How student identity works end to end (Cloudflare Worker is canonical;
the Python backend under `backend/app/` is a local mirror and does **not**
serve these endpoints — it is not a deployed target).

## Model

- **Permanent Student ID** `NP-XXXXXX` (`students.student_code`, migration
  `0016_student_accounts.sql`): server-generated from the unambiguous
  32-char alphabet, unique-indexed, minted once (register / lazy
  backfill), never regenerated, never device-derived. Legacy rows were
  backfilled deterministically in the migration.
- **PIN**: six digits. Only a PBKDF2-SHA256 hash is stored
  (`identity.hashSecret`, iterations embedded in the stored string).
  Analysts: hashes and PINs never appear in responses or logs.
- **Per-device credentials**: one live credential per `(student, device)`.
  Registration/login upsert only the presenting `device_uid` row; other
  devices keep theirs. Logout deactivates only the presenting device.
  Identity for every student endpoint is resolved from the
  `X-Device-Credential` header server-side — never from client-supplied
  student ids in bodies.

## Endpoints

| Route | Auth | Notes |
|---|---|---|
| `POST /v1/students/register` | none (rate-limited) | Optional `pin`; returns `student_code` + credential. First-PIN-by-replay only when creating the account or from an already-bound device. |
| `POST /v1/students/login` | code + PIN | Enumeration-safe generic `BAD_CREDENTIALS`; dummy-PBKDF2 timing cover; 5-strike/15-min per-account lockout; IP bucket `student_login`. |
| `POST /v1/students/set-pin` | device credential | First enrollment (no hash yet) or change with current PIN. |
| `POST /v1/students/logout` | device credential | Deactivates presenting device only. |
| `GET /v1/students/me` | device credential | Own profile incl. `student_code`, `pin_set`. |
| `GET /v1/students/me/progress` | device credential | Own aggregates + bounded recent attempts + LA counts. |
| `POST /v1/dashboard/students/{id}/reset-pin` | teacher bearer | Teacher-authorized PIN enrollment/reset; audit-logged (`pin_reset`, detail = Student ID). |
| `GET /v1/dashboard/audit-log` | teacher bearer | Recent `admin_audit_log` rows with Student ID/name join. |

## Client behavior (Godot)

- Registration: local profile first; PIN sealed into the pending entry
  (`SecureStore.seal`) when offline; `register_open` presents it once.
  Success stores `student_code` in the profile enrollment and seals the
  PIN locally (`sealed_pin`) for offline login. The Student ID is shown
  on a confirmation panel — never before server issuance.
- Session: index key `logged_in_profile_id`. Boot applies the active
  progress path only for the logged-in profile; Opening routes
  session → Concept of the Day, profiles-without-session → Login,
  no profiles → Create Account. `switch_to` marks the session (it is
  only called post-authentication); `logout()` clears the session +
  in-memory identity, queues revocation, deletes **nothing**.
- Offline login: sealed-PIN verification when the server is unreachable;
  a definitive server refusal (401) always wins over a stale local PIN.
- Revocation queue: `pending_revocation` per profile, drained at the
  head of `SyncQueue._drain`; credential forgotten only after server ACK.
- Progress merge (`_apply_server_progress`, idempotent): XP = max,
  session completions = union, quiz best = max pct, pulled attempt ids
  remembered per profile. Local unsynchronized records are untouched.

## Migration & rollback notes

- `0016` is additive (nullable columns, deterministic code backfill,
  device index swap). Rollback = redeploy previous Worker version;
  columns are inert to old code.
- Live staging once diverged from repo migrations
  (`learning_activity_attempts` + tracking-row names). **Dump the live
  schema before any future migration** and apply single files by
  explicit staging DB name; never run deploy/migrate commands with the
  default `wrangler.toml` (it targets production).
