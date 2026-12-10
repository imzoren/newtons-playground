-- Newton's Playground - D1 schema, migration 12: the `not_scored` flag.
--
-- WHY THIS COLUMN EXISTS (DEC-08 / PO-05, Option A, authorized 2026-10-24)
--
-- One official Progress Check item is defective in the approved source: `s8q20`
-- keys `2500 N`, while the stem's own physics gives a = (10,000 - 2,500)/2,500
-- = 3 m/s^2 and a hitch tension of T = 500 x 3 = 1500 N. No listed option is
-- 1,500 N. The official key, the options and the stem are approved source
-- material and are NOT changed by this migration. The app has always withheld
-- the item from scoring (`data/educ_overlay/corrections.json` marks it
-- `under_review`; the quiz shows the correct physics and awards no point), so
-- a device displays at most 19/20 for Session 8 and can never show a perfect
-- score there. Until this migration the SERVER still counted the item against
-- the official key, so a learner who picked `2500 N` was shown 95% on the
-- device and recorded as 100% + perfect by the server.
--
-- THE POLICY, exactly:
--   * the item stays in the bank and in the question set: Session 8 still
--     holds 20 questions, the client still submits 20 answers, and
--     `total_count` stays 20 (the denominator does not move);
--   * `not_scored = 1` items are excluded from `correct_count` only, so
--     Session 8 tops out at 19/20 = 95%;
--   * `perfect` is `correct_count == total_count`, so a Session 8 attempt can
--     NEVER be perfect while a withheld item is in its denominator. A perfect
--     score remains reachable in every other session;
--   * per-answer rows are stored as `is_correct = 0` and the dashboard renders
--     them from this flag as "not counted", never as wrong.
--
-- The app's own source of truth for "withheld" is
-- `data/educ_overlay/corrections.json` (`under_review: true`). The seed
-- generator (`scripts/bank-sql.mjs`) derives this same flag from that overlay,
-- so a database seeded from scratch needs no update here; this migration
-- exists for databases seeded BEFORE the flag existed, where the seed's
-- `WHERE NOT EXISTS` guard means re-running the seed would silently leave the
-- old row (and its `not_scored = 0`) in place. The UPDATE below is therefore
-- explicit and idempotent, and it is scoped to the one bank label that holds
-- the item: production still serves the older `v1-verified` placeholder bank,
-- which holds no Session 8, so this changes nothing there.

ALTER TABLE assessment_questions
    ADD COLUMN not_scored INTEGER NOT NULL DEFAULT 0
        CONSTRAINT assessment_questions_not_scored_bool
        CHECK (not_scored IN (0, 1));

UPDATE assessment_questions
   SET not_scored = 1
 WHERE version = 'v2-official-150'
   AND qid = 's8q20';
