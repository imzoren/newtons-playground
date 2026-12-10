# Supabase vs self-hosted — for a small-school pilot

**Nothing in this document has been verified against current pricing.** No
account was created, no billing was enabled, no quote was fetched. Every figure
below is a question to answer before committing, not a fact.

## What Phase 3A needs

For one class of, say, 20–40 students over a school year:

- A Postgres-compatible database.
- Authentication for teachers (Phase 3B) and, eventually, students.
- Row-level security, so a teacher reads only their own class.
- A place to run API code.
- Backups and a restorable path.

That is a small, steady workload. The hard requirements are availability,
restorability, and not being surprised by a bill.

## Option A — Supabase (managed PostgreSQL)

| | |
|---|---|
| **Authentication** | Built in: email/password, magic links, third-party. Teacher login is close to free in engineering time. JWT claims feed `current_setting('app.current_auth_user')` in migration 003. |
| **Database** | Managed Postgres with a GUI, which also gives a non-developer a way to look at data. |
| **API effort** | Low. Auto-generated REST plus Edge Functions for the validation Phase 3A needs. The verification logic moves across as-is. |
| **Hosting / maintenance** | Very low. You do not patch, tune, or back up Postgres yourself. |
| **Cost** | There is a free tier and paid tiers. **VERIFY:** current free-tier limits (database size, bandwidth, auth users, function invocations), whether **free projects pause after a period of inactivity** and what that means for a school over the summer, and the paid price once a pilot outgrows the free tier. |
| **Privacy / access control** | Strong technical controls (RLS + JWT). The open question is **data residency and third-party processing** — data leaves the school's premises. For a Philippine school this is a Data Protection Officer/legal question, not a technical one. |
| **Pilot suitability** | Very good. Fastest path with the least operational burden. |

**Risks to verify:** free-tier quotas; idle-pausing behaviour; what a project
pause costs you in practice (a school opening the app in June and finding it
asleep); backup frequency and how far back you can restore; the cost of leaving.

## Option B — self-hosted API + Postgres/MariaDB

| | |
|---|---|
| **Authentication** | You build it. Realistically a well-trodden library, not bespoke, but still your code to secure. |
| **Database** | Full control. MariaDB is cheapest to run; Postgres matches the schema exactly as written. |
| **API effort** | Highest. Every route, validation path and deployment script is yours. |
| **Hosting / maintenance** | Ongoing: patching, TLS renewal, backups, monitoring, restores, alerting. All of it yours, forever. |
| **Cost** | A small VPS is typically a few dollars a month, plus a domain. Predictable and usually cheaper than a paid tier at steady state. **VERIFY:** the provider's current price, backup storage, and support terms. |
| **Privacy / access control** | Best fit if the school requires data to stay on its own premises or an in-country host. |
| **Pilot suitability** | Good if someone at the school will own operations. Poor if nobody will — an unpatched, unbacked-up server is worse than a managed one. |

**Risks to verify:** who patches it; what happens if that person leaves; whether
the host offers managed backups and restores; restoration actually rehearsed.

## Option C (named, not recommended now)

A low-cost managed application platform (Render/Railway/Fly) plus a managed
database. Cheaper than a paid Supabase tier at small scale, but you implement
authentication and every route, and usage-based billing can surprise. Worth
revisiting if the pilot outgrows a free tier and does not want self-hosting.

## Recommendation

**Supabase for the pilot**, on three conditions:

1. **Verify current free-tier limits and the idle-pause behaviour before
   committing** — this is the single most likely way a school pilot breaks.
2. **Keep the schema portable.** It already is; the deltas are in
   `portability.md`. Treat Supabase as the host, not as the architecture, so a
   move to option B stays a migration rather than a rewrite.
3. **Get the privacy question answered first.** If the school's DPO requires
   data on school premises, option B becomes mandatory and the recommendation
   reverses. That is a decision to surface before implementation, not after.

**This is a recommendation for review, not a commitment.** It needs your
approval, and it needs the pricing and residency questions answered by the
school.
