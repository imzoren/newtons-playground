# Software Engineering Documentation — Newton's Playground

This folder publishes the project's **Software Engineering II system documentation**
(December 2026): the academic project record covering the problem statement, objectives,
requirements, system design (architecture, use-case/activity/data-flow diagrams, ERD and
data dictionary), user-interface documentation, evaluation instruments, test results,
conclusions and recommendations.

- **Authors:** Zoren Mondigo & Jeneth G. Floria
- **Submitted to:** Karen Kate A. Remorosa, Instructor
- **Institution:** North Eastern Mindanao State University
- **Source document:** `Soft-Eng II - Mondigo & Floria.docx` (authors' original, retained outside this repository)

## Files

| File | Description |
|---|---|
| [`software-engineering-documentation.md`](software-engineering-documentation.md) | Searchable Markdown version (the corrected text — see Publication Notes) |
| [`software-engineering-documentation.pdf`](software-engineering-documentation.pdf) | Print-layout PDF rendered from the same corrected text |
| [`images/`](images/) | All 25 figures extracted from the original document (diagrams + UI screenshots), embedded by the Markdown |

## How this relates to the other documentation

This document is the Software Engineering project record — *why* the system was built,
*what* was required, and *how it was evaluated*. For the living technical documentation
(current implementation, build/release process, pilot status), see:

- [`README.md`](../../README.md) — overview, architecture, offline-first/sync, Admin Dashboard, pilot APK
- [`docs/SYSTEM_ARCHITECTURE.md`](../SYSTEM_ARCHITECTURE.md) — system shape, autoloads, persistence
- [`docs/PROJECT_STRUCTURE.md`](../PROJECT_STRUCTURE.md) — folder-by-folder map
- [`docs/TESTING_GUIDE.md`](../TESTING_GUIDE.md) — harness catalogue and commands
- [`docs/PILOT_READINESS.md`](../PILOT_READINESS.md) — pilot status, limitations and checklist
- [`docs/BUILD_AND_EXPORT_GUIDE.md`](../BUILD_AND_EXPORT_GUIDE.md) / [`docs/RELEASE_BUILD.md`](../RELEASE_BUILD.md) — building and releasing

Where this document (written during development, December 2026) and the living
documentation disagree, the living documentation and the source code win.

## Publication Notes — corrections applied to the original document

The authors' original DOCX was preserved unchanged outside the repository.
For publication, a corrected copy was prepared and both the Markdown and PDF above
were generated from it. Corrections were limited to factual accuracy against the
implemented system (verified in code/data, December 2026); the document's structure,
arguments, authorship and recorded development results were otherwise retained.

1. **Content counts.** "15 key terms and 60 quiz questions" (early-prototype figures
   appearing in Parts I, §4.2 and §9.1) corrected to the implemented content:
   **142 glossary records** (`data/terms.json`) and **161 Progress Check questions**
   across eight sessions (`data/questions.json`: 20/20/20/20/21/20/20/20).
2. **Backend identity.** The original presents the Python + SQLite backend as the
   production backend. The canonical backend in this repository is the
   **Cloudflare Worker + D1** implementation (`cloudflare/`); the Python backend
   (`backend/`) is a local prototype/mirror of the same API and schema used for
   development and the HTTP integration testing reported in Part IV. Figures 3 and 6
   depict that prototype's topology; a framing sentence was added in §8.1, and
   Recommendation 5 was corrected accordingly (deploy/configure the Cloudflare
   backend; Python backend retained as prototype).
3. **Database description.** Table 6 in the original lists six principal tables;
   the ERD (Figure 7) shows the full entity set, which matches the implemented
   schemas in both backends (`backend/schema/`, `cloudflare/migrations/`).
   A sentence noting the additional Cloudflare-only tables (rate limiting,
   learning-activity attempts, admin audit, tombstones) was added in §8.5.2.
4. **Automated test results.** Table 12 and the repeated "40 stale or failed flow
   assertions" statements reflected development-time results (December 2026).
   They were updated to results re-verified on the current tree
   (runtime 932/0, simulation 354/0, flow 2,714/0 on 2026-12-14); rows that could
   not be re-verified are marked as development-time recordings. The HTTP
   enrollment/authorization test matrix (Table 9, 94/100) is retained as recorded.
5. **Physical Android testing.** Unqualified "completed and passed" claims were
   aligned with [`docs/PILOT_READINESS.md`](../PILOT_READINESS.md): owner-reported
   acceptance for an earlier pilot build whose exact identity was not recorded;
   physical validation of the latest pilot build (Build 31) remains pending.
6. **User Acceptance results.** Table 13 (all characteristics 5.00 / 100%) is
   retained as the authors' recorded survey outcome, with the added caveat that
   respondent count and raw response data are not archived in this repository.
7. **Missing dashboard screenshots.** The original §8.6 promises a teacher-dashboard
   subsection (8.6.2) but contains no dashboard screenshots; none were fabricated.
   Dashboard behaviour is documented in the main README (Admin Dashboard) instead.
8. **Editorial repairs.** Cover author line spacing (`Zoren Mondigo & Jeneth G. Floria`);
   mis-styled paragraphs that used heading styles (Part IV/V introductions, §9.3
   sub-paragraphs, recommendation list) restored to body/list formatting in Markdown.
   References were kept as authored, with one added pointer paragraph to the
   repository documentation listed above.

No student personal information, credentials, secrets or private data were found in
the source document (verified by scan) or are published here.
