# TaskTracker — Dev Workflow Contract

**What this is:** TaskTracker's adaptation of the canonical feature-mode workflow. The **full phase-by-phase gate contract** (Phase 0 fan-out + Phases 1–6, every gate, in order) is the canon [`workflows/feature-mode-workflow.md`](https://github.com/Lettuce-Labs/lettuce-codex/blob/main/workflows/feature-mode-workflow.md) — read it as the authority. This file records ONLY what is specific to TaskTracker, so the canon stays the single source and this doc never rots into a second copy of it.

**Read order each session:** this file → the canon contract above → the gate list in `CLAUDE.md`. When this file and the canon disagree, the canon wins (report the drift, don't follow the stale local copy).

## Project specifics — the gates as they run here

| Gate | Canon intent | This project |
|---|---|---|
| GATE 0 | Orchestration plan approval (parents only) | Parent issue #1 runs through a conductor session that offers one chip per subitem; Charles approves which chips start |
| GATE 1 | Plan approved before any code | The subitem's GitHub issue holds the scope. Charles's click on the chip approves the plan on its card |
| GATE 3 | Local smoke on a hot-reloaded dev server before commit. **MANUAL** in team flow, **AUTOMATIC** per subitem under a declared parent run | `npm run dev` — Vite on http://localhost:5173. `npm test` and `npm run build` also pass before a PR opens (kit: §"Smoke-test kit" below) |
| GATE 4 | Preview smoke + PR review. **MANUAL** in team flow; **AUTOMATIC** under a declared parent run when a preview test account can be provisioned, otherwise STRUCK | STRUCK today: the deploy provider is TBD, so there is no preview to smoke. The PR review still runs |
| GATE 5 | Review clean + CI green → squash-merge | CI check `test-and-build` green. This repo merges with a merge commit, as every PR so far: `gh pr merge <N> --merge` (`mode=off`, `patterns/conductor-mesh.md` §10). It does not squash |
| GATE 6 | Post-deploy error-rate watch + **AUTOMATIC** smoke of public routes (authenticated production checks are MANUAL; never seed production) | STRUCK today: there is no production deploy and no error provider (TBD, n/a) (⚠️ if the dependency, e.g. a Sentry DSN, is absent this gate must be STRUCK, not recorded as a standing failure — an un-runnable gate is not a gate; `patterns/definition-of-done.md`) |

### Smoke-test kit — this project's specifics

Canon owns the shape ([`patterns/smoke-testing.md`](https://github.com/Lettuce-Labs/lettuce-codex/blob/main/patterns/smoke-testing.md)): the two smoke kinds, which gate requires which, the kit every MANUAL ask carries, and STRUCK instead of "partial". A missing required smoke blocks parent close unless the dev types a named waiver. **A plan or push approval is never a smoke test.** This table holds only what is specific to TaskTracker. **A smoke ask missing any row's answer is NOT READY TO SEND.**

| Kit element | This project |
|---|---|
| Test account(s) + where their credentials are documented (a file path, never the value) | n/a. The app has no accounts and no sign-in |
| Committed, idempotent seed/fixture script (LOCAL/PREVIEW only; refuses production) + its teardown | n/a. There is no seed script: `src/storage.js` shows sample tasks on a first visit. To start over, remove the `tasktracker.tasks.v2` key from the browser's localStorage for http://localhost:5173 |
| Readiness checks: backend health URL, migrations-current command, dev-server URL, required local config (existence only) | Dev server answers at http://localhost:5173 after `npm run dev`. No backend, no migrations, no local config file |
| Authenticated-verification option for AUTOMATIC smokes (A human-handed session · B minted session · C dev-only bypass · D persisted profile) | n/a (nothing is behind a sign-in) |
| Known human-only setup steps | None known |

> **⏸️ SUSPENDED 2026-09-17 — adversarial review is deprecated, and nothing routes to it.** `/review-adversarial` is **deprecated, not removed**. Nothing selects it automatically — not per PR, and **not at parent close**. Every PR and every parent close take **`/codex-review`**. **Wherever the bullet below says the per-PR reviewer is `/review-adversarial` (model ②), or that the full adversarial pass is relocated to parent close, read `/codex-review` instead.**
>
> Enforced by `.claude/hooks/per-pr-reviewer.sh` — it still derives the full answer, then routes `review-adversarial` → `codex-review` and **discloses** the substitution in its output. **Reversal is one value:** `REVIEW_ADVERSARIAL_DEPRECATED=0`, and every route returns to what it derived before. **`/review-adversarial` is unchanged and still runs when invoked BY NAME** on any diff that wants it. The text below is retained verbatim on purpose: this is a reversible trial, and that text describes the routing that resumes the moment it ends.

- **Per-PR review model:** TBD. No human has committed `.claude/launch-state` yet, so `launch-state.sh` names no model: stop and ask Charles — resolved from TWO declared markers, integration mode FIRST because it can override the other. Run `bash .claude/hooks/integration-mode.sh`: `parent-branch` means the per-sub-item reviewer is `/codex-review` at ANY launch state (the full adversarial pass is relocated to parent close, before the parent reaches `main`), and `exit 4` means stop and ask. Under `direct`, `bash .claude/hooks/launch-state.sh` selects as before — model ① `/codex-review` (projects with a pre-launch gate) or model ② `/review-adversarial` (live projects). See `patterns/solo-dev-mode.md` §"Pre-cutover model" and §"Integration mode". Post the verdict block either way — it is the audit record.
- **Merge:** default to a plain `gh pr merge --squash`; `--admin` only to bypass a branch-protection rule, and name what it bypasses (`solo-dev-mode.md` §"Merge discipline"). The `admin-merge-gate` hook gates EVERY merge (posted verdict, CI green, close-out ratchet), so a plain squash is not an ungated path (#371). Run it as ONE plain command on its own — the gate refuses a merge chained to anything else, because what runs beside it can change which PR lands.
- **Commit convention:** a plain imperative sentence as the subject, with no type prefix (`Limit the date input to four-digit years`). This repo runs no commitlint — note `merge:` is NOT a commitlint type; use `chore:` for a merge/close-out commit.

## No push without developer approval

Every `git push` needs the developer's approval — satisfied once per session when the developer types `@declare solo-dev` (not as the session's first message) and the `declaration.sh` hook records it — the agent never writes it (`solo-dev-mode.md` condition 1 / [DOCTRINE.md §2.5](https://github.com/Lettuce-Labs/lettuce-codex/blob/main/DOCTRINE.md)). That declaration is DOCTRINE §2's one carve-out, and it may also be inherited from the declaring conductor that spawned the session (`solo-dev-mode.md` §"Conductor delegation", `conductor-mesh.md` §4.2): a session whose `bash .claude/hooks/declaration.sh check` reads `declared=yes` pushes and merges per its route without asking, and trip-wires still stop it at plan time. A trip-wire PR merges on evidence, not on a human click (DOCTRINE §6 "Merge-time effect": the card click, a positive `/autoplan` record, an executor-posted `CODEX-VERDICT` PASS on the final head with 0 Critical/High, CI green with the head at the branch tip, a clean conductor drift checklist); the human stays in the loop only for a plan change, unresolved findings, smoke tests, irreversible or out-of-repo actions, and harness PRs. Force-push is prohibited; integrate `main` with `git merge`, never `git rebase` a pushed branch. Harness PRs (`.claude/**`, `scripts/**`, `claude-md/**`, `templates/**`, `RULES.digest.md`) are Charles's to review and merge.

## Ticket-type routing key

The 7-route classification (typo/doc · bug fix · UI feature · schema · auth · architecture · standard) decides which gates fire and at what rigor. It is **derived from the changed file paths**, never a typed label — the canonical mapping is [`.claude/hooks/route-table.tsv`](https://github.com/Lettuce-Labs/lettuce-codex/blob/main/.claude/hooks/route-table.tsv) (via `route-from-diff.sh`). TaskTracker's server API / auth / schema paths that differ from the Next.js + Supabase defaults are overridden here:

None. TaskTracker has no server API, no auth and no schema paths, so canon's table is used as it stands and there is no `.claude/route-table.local.tsv`. As derived on 2027-01-01 by `route-from-diff.sh`, one path at a time: `src/storage.js` → STANDARD FEATURE, rigor `standard`; `src/App.jsx`, `src/components/*.jsx` and `src/index.css` → UI FEATURE, rigor `none`; `.claude/settings.json` → rigor `full`, codex. `src/App.jsx` holds the app's state as well as its routes, and at rigor `none` a change to it owes no reviewer. Whether to raise it with a local row is TBD (Charles's call); a local row can only add strictness.

## 16a. Follow-up tickets — created during parent rollup (automatic)

DOCTRINE §17 (no tech debt on main) governs, and its text wins over this summary. For a finding surfaced mid-ticket, first ask which kind it is, whatever its size, severity or age. It is **debt** if it is in or adjacent to what you changed, or if the sub-item needs it in order to finish. That includes small `/review` INVESTIGATE polish. It is **new work** only if it is a different thing (§17 rule 3), which gets its own `GitHub Projects` follow-up under `TBD` (which MUST exist, because a new-work rule with no destination loses the work). Debt that is **resolvable → resolve it now**, in the same PR or in its own separate PR that merges before this sub-item does. An opened-but-unmerged fix is not a resolved one. Debt that is **not resolvable now** (a decision you don't own, a dependency that isn't ready) → the sub-item is BLOCKED and surfaced to the lead dev. It does not merge carrying the debt. A review's non-blocking findings that a PR does not fix (a final-head PASS's Medium/Low, anything past the stop-bar) go on ONE rolling checklist per parent under `TBD`, triaged at parent close; a GitHub issue is for a real bug only (DOCTRINE §17, #638). Findings at parent close, after every sub-item has merged, follow the parent-close gate in `workflows/ticket-lifecycle.md`. Full rules: [`workflows/ticket-lifecycle.md` §"Stage 16a"](https://github.com/Lettuce-Labs/lettuce-codex/blob/main/workflows/ticket-lifecycle.md). **TaskTracker has no tech-debt parent yet (`TBD`).** Until Charles creates one on the dev board, new work becomes its own issue on the board and is reported to him, and the rolling checklist has no home.

## Revision history

| Version | Date | Notes |
|---|---|---|
| 0.1 | 2027-01-01 | Initial TaskTracker workflow contract, rendered from the lettuce-codex `dev-workflow.template.md` starter 1.7 at canon `main` `712626518eec` (issue #15). `TBD`: the per-PR review model (needs `.claude/launch-state`), the tech-debt parent, and whether `src/App.jsx` gets a stricter local route row. |
