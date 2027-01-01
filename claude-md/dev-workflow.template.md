<!--
  VENDED STARTER — render this into the fork at docs/conventions/dev-workflow.md.
  Fill every {{PLACEHOLDER}}. This is the file claude-md/template-feature-mode.md
  ("Read the dev workflow before any ticket") points at, and check-solo-dev-setup.sh
  requires present for a READY project. Keep the three ## headings below verbatim —
  the CLAUDE.md cross-references anchor to them (#no-push-without-developer-approval,
  #ticket-type-routing-key, #16a-follow-up-tickets--created-during-parent-rollup-automatic).
  It is DELIBERATELY thin: the full contract is canon; this records only the project delta,
  so the two never diverge (DOC-TREE.md: "the project's adaptation of feature-mode-workflow").
-->
# {{PROJECT_NAME}} — Dev Workflow Contract

**What this is:** {{PROJECT_NAME}}'s adaptation of the canonical feature-mode workflow. The **full phase-by-phase gate contract** (Phase 0 fan-out + Phases 1–6, every gate, in order) is the canon [`workflows/feature-mode-workflow.md`](https://github.com/Lettuce-Labs/lettuce-codex/blob/main/workflows/feature-mode-workflow.md) — read it as the authority. This file records ONLY what is specific to {{PROJECT_NAME}}, so the canon stays the single source and this doc never rots into a second copy of it.

**Read order each session:** this file → the canon contract above → the gate list in `CLAUDE.md`. When this file and the canon disagree, the canon wins (report the drift, don't follow the stale local copy).

## Project specifics — the gates as they run here

| Gate | Canon intent | This project |
|---|---|---|
| GATE 0 | Orchestration plan approval (parents only) | {{GATE0_NOTES}} |
| GATE 1 | Plan approved before any code | {{GATE1_NOTES}} |
| GATE 3 | Local smoke on a hot-reloaded dev server before commit. **MANUAL** in team flow, **AUTOMATIC** per subitem under a declared parent run | `{{LOCAL_DEV_CMD}}` — {{GATE3_NOTES}} (kit: §"Smoke-test kit" below) |
| GATE 4 | Preview smoke + PR review. **MANUAL** in team flow; **AUTOMATIC** under a declared parent run when a preview test account can be provisioned, otherwise STRUCK | {{GATE4_NOTES}} |
| GATE 5 | Review clean + CI green → squash-merge | {{GATE5_NOTES}} |
| GATE 6 | Post-deploy error-rate watch + **AUTOMATIC** smoke of public routes (authenticated production checks are MANUAL; never seed production) | {{GATE6_NOTES}} (⚠️ if the dependency, e.g. a Sentry DSN, is absent this gate must be STRUCK, not recorded as a standing failure — an un-runnable gate is not a gate; `patterns/definition-of-done.md`) |

### Smoke-test kit — this project's specifics

Canon owns the shape ([`patterns/smoke-testing.md`](https://github.com/Lettuce-Labs/lettuce-codex/blob/main/patterns/smoke-testing.md)): the two smoke kinds, which gate requires which, the kit every MANUAL ask carries, and STRUCK instead of "partial". A missing required smoke blocks parent close unless the dev types a named waiver. **A plan or push approval is never a smoke test.** This table holds only what is specific to {{PROJECT_NAME}}. **A smoke ask missing any row's answer is NOT READY TO SEND.**

| Kit element | This project |
|---|---|
| Test account(s) + where their credentials are documented (a file path, never the value) | {{SMOKE_TEST_ACCOUNTS}} |
| Committed, idempotent seed/fixture script (LOCAL/PREVIEW only; refuses production) + its teardown | {{SMOKE_SEED_CMD}} |
| Readiness checks: backend health URL, migrations-current command, dev-server URL, required local config (existence only) | {{SMOKE_READINESS_CHECKS}} |
| Authenticated-verification option for AUTOMATIC smokes (A human-handed session · B minted session · C dev-only bypass · D persisted profile) | {{SMOKE_AUTH_OPTION}} |
| Known human-only setup steps | {{SMOKE_HUMAN_ONLY_STEPS}} |

> **⏸️ SUSPENDED 2026-09-17 — adversarial review is deprecated, and nothing routes to it.** `/review-adversarial` is **deprecated, not removed**. Nothing selects it automatically — not per PR, and **not at parent close**. Every PR and every parent close take **`/codex-review`**. **Wherever the bullet below says the per-PR reviewer is `/review-adversarial` (model ②), or that the full adversarial pass is relocated to parent close, read `/codex-review` instead.**
>
> Enforced by `.claude/hooks/per-pr-reviewer.sh` — it still derives the full answer, then routes `review-adversarial` → `codex-review` and **discloses** the substitution in its output. **Reversal is one value:** `REVIEW_ADVERSARIAL_DEPRECATED=0`, and every route returns to what it derived before. **`/review-adversarial` is unchanged and still runs when invoked BY NAME** on any diff that wants it. The text below is retained verbatim on purpose: this is a reversible trial, and that text describes the routing that resumes the moment it ends.

- **Per-PR review model:** {{REVIEW_MODEL}} — resolved from TWO declared markers, integration mode FIRST because it can override the other. Run `bash .claude/hooks/integration-mode.sh`: `parent-branch` means the per-sub-item reviewer is `/codex-review` at ANY launch state (the full adversarial pass is relocated to parent close, before the parent reaches `main`), and `exit 4` means stop and ask. Under `direct`, `bash .claude/hooks/launch-state.sh` selects as before — model ① `/codex-review` (projects with a pre-launch gate) or model ② `/review-adversarial` (live projects). See `patterns/solo-dev-mode.md` §"Pre-cutover model" and §"Integration mode". Post the verdict block either way — it is the audit record.
- **Merge:** default to a plain `gh pr merge --squash`; `--admin` only to bypass a branch-protection rule, and name what it bypasses (`solo-dev-mode.md` §"Merge discipline"). The `admin-merge-gate` hook gates EVERY merge (posted verdict, CI green, close-out ratchet), so a plain squash is not an ungated path (#371). Run it as ONE plain command on its own — the gate refuses a merge chained to anything else, because what runs beside it can change which PR lands.
- **Commit convention:** {{COMMIT_CONVENTION}} — note `merge:` is NOT a commitlint type; use `chore:` for a merge/close-out commit.

## No push without developer approval

Every `git push` needs the developer's approval — satisfied once per session when the developer types `@declare solo-dev` (not as the session's first message) and the `declaration.sh` hook records it — the agent never writes it (`solo-dev-mode.md` condition 1 / [DOCTRINE.md §2.5](https://github.com/Lettuce-Labs/lettuce-codex/blob/main/DOCTRINE.md)). That declaration is DOCTRINE §2's one carve-out, and it may also be inherited from the declaring conductor that spawned the session (`solo-dev-mode.md` §"Conductor delegation", `conductor-mesh.md` §4.2): a session whose `bash .claude/hooks/declaration.sh check` reads `declared=yes` pushes and merges per its route without asking, and trip-wires still stop it at plan time. A trip-wire PR merges on evidence, not on a human click (DOCTRINE §6 "Merge-time effect": the card click, a positive `/autoplan` record, an executor-posted `CODEX-VERDICT` PASS on the final head with 0 Critical/High, CI green with the head at the branch tip, a clean conductor drift checklist); the human stays in the loop only for a plan change, unresolved findings, smoke tests, irreversible or out-of-repo actions, and harness PRs. Force-push is prohibited; integrate `main` with `git merge`, never `git rebase` a pushed branch. {{PUSH_NOTES}}

## Ticket-type routing key

The 7-route classification (typo/doc · bug fix · UI feature · schema · auth · architecture · standard) decides which gates fire and at what rigor. It is **derived from the changed file paths**, never a typed label — the canonical mapping is [`.claude/hooks/route-table.tsv`](https://github.com/Lettuce-Labs/lettuce-codex/blob/main/.claude/hooks/route-table.tsv) (via `route-from-diff.sh`). {{PROJECT}}'s server API / auth / schema paths that differ from the Next.js + Supabase defaults are overridden here:

{{ROUTE_OVERRIDES}}

## 16a. Follow-up tickets — created during parent rollup (automatic)

DOCTRINE §17 (no tech debt on main) governs, and its text wins over this summary. For a finding surfaced mid-ticket, first ask which kind it is, whatever its size, severity or age. It is **debt** if it is in or adjacent to what you changed, or if the sub-item needs it in order to finish. That includes small `/review` INVESTIGATE polish. It is **new work** only if it is a different thing (§17 rule 3), which gets its own `{{PM_TOOL}}` follow-up under {{PM_TECH_DEBT_PARENT_ID}} (which MUST exist, because a new-work rule with no destination loses the work). Debt that is **resolvable → resolve it now**, in the same PR or in its own separate PR that merges before this sub-item does. An opened-but-unmerged fix is not a resolved one. Debt that is **not resolvable now** (a decision you don't own, a dependency that isn't ready) → the sub-item is BLOCKED and surfaced to the lead dev. It does not merge carrying the debt. A review's non-blocking findings that a PR does not fix (a final-head PASS's Medium/Low, anything past the stop-bar) go on ONE rolling checklist per parent under {{PM_TECH_DEBT_PARENT_ID}}, triaged at parent close; a GitHub issue is for a real bug only (DOCTRINE §17, #638). Findings at parent close, after every sub-item has merged, follow the parent-close gate in `workflows/ticket-lifecycle.md`. Full rules: [`workflows/ticket-lifecycle.md` §"Stage 16a"](https://github.com/Lettuce-Labs/lettuce-codex/blob/main/workflows/ticket-lifecycle.md). {{FOLLOWUP_NOTES}}

## Revision history

| Version | Date | Notes |
|---|---|---|
| — | 2026-09-26 | **Starter v1.3 — §16a obeys DOCTRINE §17.** The section fixed a finding only when it was Small **and** In-scope **and** Defensive and sent everything else to the tech-debt parent. It now states §17's own test. Debt means in or adjacent to the change, or needed by the sub-item to finish, INVESTIGATE polish included: resolvable → resolve now (the fix PR merges first); not resolvable → BLOCKED. New work means a different thing → its own ticket. Findings at parent close follow the parent-close gate. Mirrors `workflows/ticket-lifecycle.md` 1.10. Source: liquid-acre-wallet #1201. Not a fork revision row — this line records the STARTER version bump; forks keep their own 0.x table. |
| — | 2026-09-26 | **Starter 1.4 — the Merge bullet says the gate covers a plain squash (#371).** It already defaulted to plain squash; it now says why that is not an ungated path: `admin-merge-gate` arms on every `gh pr merge`, not only `--admin`. Not a fork revision row — this line records the STARTER version; forks keep their own 0.x table. |
| — | 2026-10-22 | **Starter 1.6 — the push section names the inherited declaration (LCX 1.9v, #631).** It said `@declare solo-dev` satisfies push approval but not that a chip inherits it from its declaring conductor, so a chip reading `declared=yes` (inherited) still held its push for the human. It now says so, and that trip-wires still stop. Not a fork revision row — this line records the STARTER version; forks keep their own 0.x table. |
| — | 2026-10-23 | **Starter 1.7 — trip-wire PRs merge on evidence; advisories go on one list per parent (#638 PR A, LCX 1.9x).** The push section says the stop-and-ask list fires at plan time and a trip-wire PR merges on DOCTRINE §6's evidence, with the human kept only for its five classes. §16a sends non-blocking findings a PR does not fix to one rolling checklist per parent (DOCTRINE §17). Not a fork revision row — this line records the starter bump. |
| 0.1 | {{DATE}} | Initial {{PROJECT_NAME}} workflow contract, rendered from the lettuce-codex `dev-workflow.template.md` starter. Fill the gate table + route overrides + deviation notes. |
