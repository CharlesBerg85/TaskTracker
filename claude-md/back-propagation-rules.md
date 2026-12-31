# Back-propagation rules

**What this is:** the discipline for promoting a project-level learning back into the canonical templates here in lettuce-codex.

**When to use:** any time you invent (or discover) a useful CLAUDE.md section, pattern, workflow refinement, or skill-routing rule inside a downstream project and you're wondering whether it belongs in the codex.

---

## The rule of two

A pattern earns promotion to the codex when it has proven its value in **two independent projects**.

- **One project** = an idea worth tracking, not yet a canonical pattern. Live with it locally in that project's CLAUDE.md.
- **Two projects** = pattern. Promote it: update the canonical template (`claude-md/`) or extract it as a standalone pattern (`patterns/`).
- **Three projects without promotion** = the codex has drift. Audit and back-propagate.

The "rule of two" exists because everything looks like a pattern in the project that invented it. Patterns are made by repetition, not by one developer's enthusiasm.

## The `defensive-rule` exception ⚠️

The rule of two assumes **affirmative patterns** — "we built X twice, it works, codify it."

There's a second category that needs different handling: **anti-pattern avoidances** — "we observed a specific failure mode that caused real damage; we want a rule that prevents recurrence."

For anti-pattern avoidances, the cost of recurrence (data loss, force-pushed work, security regression, broken commits, etc.) justifies promotion on **a single observation**.

### Rule-of-two status values

When triaging an intake item for codex landing, classify its rule-of-two status:

| Status | Meaning | Example |
|---|---|---|
| `net-new` | Infrastructure that doesn't need rule-of-two — building the foundation itself | The codex scaffold; a new top-level doc |
| `proven-in-1` | Affirmative pattern observed in one project, awaiting validation | A new skill chain shape that worked once |
| `proven-in-2` | Affirmative pattern proven in two projects — ready to promote | The two-comment PR review rule |
| `defensive-rule` | Anti-pattern avoidance — observed failure mode, single observation justifies | "Verify conflict markers gone before `git rebase --continue`" |
| `already-canonical` | The rule already exists in canonical; no-op verification only | "No push without developer approval" — already a NON-NEGOTIABLE |

### When to use `defensive-rule` instead of `proven-in-1`

A `defensive-rule` is appropriate when:
- The failure mode is **observable and concrete** (not speculative)
- The cost of recurrence is **high** (data loss, force-push, lost work, security incident, broken builds)
- The rule **prevents** rather than **prescribes** (you're forbidding a behavior, not codifying a new one)

If the rule prescribes a NEW positive behavior (e.g., "implement features this way"), it needs the standard rule-of-two — the proof that the pattern actually delivers value.

### Where the distinction came from

Introduced 2026-05-25 when processing the 18 workflow gaps from Monday item `12101142673`. Charlie was surfacing real Liquid Acre sprint failures (orchestrator force-pushing, agents rewriting production routes for mockup requests, broken conflict markers, post-compaction stale work). None met rule-of-two by the strict definition (one project), but all were defensive rules with high recurrence cost. The exception preserves the rule-of-two for affirmative patterns while letting defensive rules land where they belong.

## What's worth back-propagating

| Shape | Example | Where it lands |
|---|---|---|
| **A new non-negotiable** | "No push without developer approval" came out of an out-of-process push during AUTH-11. | Update the template's NON-NEGOTIABLE section. |
| **A new workflow gate** | The Phase 0 orchestrator + dispatch cards. | Update `workflows/feature-mode-workflow.md` + template's workflow section. |
| **A new skill chain** | Continuous checkpoint mode + `phase-1-{TICKET-ID}` git label. | Update `gstack/per-ticket-skill-routing.md` + template's skill chain section. |
| **A new reusable section** | "Two-comment PR review rule" — could be its own pattern file. | New file in `patterns/`, referenced from templates. |
| **A doc-update rule** | "When you push review fixes, mark resolved items as resolved in the dispatch card." | Add a row to the doc-update-rules table in templates. |
| **A figma board / visual** | New workflow chart on the LiquidAcre-Dev-Workflow board. | Add to `workflows/figma-references.md` + update the workflow doc's Mermaid. |

## What's NOT worth back-propagating

- **One-off project quirks** — a domain-specific naming convention, a vendor-specific oddity. Lives in that project's CLAUDE.md, doesn't belong in canonical templates.
- **Trivial refinements** — a typo fix, an em-dash, a Markdown table column tweak. Just fix the canonical directly when you happen to be there.
- **Patterns invented but never used twice** — these decay. If you haven't used it again in 90 days, let it die.

## How to back-propagate

1. **Flag the candidate in the downstream project's CLAUDE.md revision history** — add a note like "Pattern X added locally; candidate for back-propagation to lettuce-codex after second project use."
2. **When the second project picks it up, open a lettuce-codex PR** — title format `chore(template): back-propagate <pattern name> from <project A> + <project B>`.
3. **In the PR body, link to the two source projects' CLAUDE.md revision-history entries.** Quote the surrounding rationale.
4. **Bump the template version and record the entry in `CHANGELOG.md`.** Bump the template's revision footer (e.g., feature-mode template 1.1 → 1.2), then add an entry at the top of the codex `CHANGELOG.md` (below the Format block) in the house format: `## YYYY-MM-DD — <one-line summary>`, followed by **Source projects (rule of two)** (the two proving projects from step 3), **Artifacts updated**, **Template version bump**, **What changed** (bullets with rationale), and **Why now** (the triggering observation / incident / friction).
5. **Update both source projects' CLAUDE.mds** to remove the local copy and rely on the canonical (or note "now standard per codex v1.2").

## Versioning the canonical templates

Each template (`template-feature-mode.md`, `template-discovery-mode.md`) carries its own version footer. Bump on every back-propagation. Downstream projects can compare their `Forked from lettuce-codex feature-mode template v1.1` revision-history line against the canonical's current version to decide whether to pull updates.

There is no automated update mechanism — the codex is a *source of truth*, not a *replicating service*. Downstream projects pull when {{LEAD_DEV_NAME}} decides the changes are worth syncing.

## Anti-pattern: codex-driven design

**Do not invent patterns in the codex first and push them to downstream projects.** The codex is a record of what's been proven, not a hypothesis about what might work. If you find yourself editing the canonical because "this would be a good pattern," stop — go invent it in a real project and let the rule of two filter for survival.

The flow is: **downstream invents → downstream proves → downstream second-projects → codex absorbs.** Never the reverse.

## Periodic audit

Once per quarter (or when adding a third+ project to active development), audit:

- Are there patterns living in 2+ downstream projects that haven't been back-propagated?
- Are there sections in canonical templates that no active project uses anymore? (Candidate for deprecation.)
- Are downstream projects pinned to an older canonical version (e.g., template v0.8) — do they need to pull a refresh?

Record audit findings in this codex's `CHANGELOG.md`.

---

## 🏢 Project-specific patterns — where do they live?

**Question raised during pre-pilot self-audit:** if two of Charlie's projects need the same project-specific pattern (e.g., both Liquid Acre and a future wallet project need an Uphold-integration pattern), where does that pattern live? lettuce-codex `patterns/` is GENERIC only.

**Policy:**

| Pattern type | Where it lives |
|---|---|
| 🌐 Generic across all Charlie's projects (authority-order, stop-and-ask, etc.) | `lettuce-codex/patterns/` |
| 🎯 Project-family specific (e.g., Uphold-integration patterns shared across Liquid Acre + future Uphold projects) | A dedicated "family" pattern repo OR a section in the relevant project's CLAUDE.md — see decision tree below |
| 📁 Single-project specific (a Liquid Acre quirk that won't reappear) | That project's CLAUDE.md or its `docs/conventions/` |

### Decision tree

```
Is the pattern likely to be needed in 3+ projects?
├── Yes → Promote to lettuce-codex/patterns/ (rule of two satisfied)
└── No → Is it shared between 2 projects right now?
         ├── Yes → Family-level: create patterns/<family>/ subdirectory in lettuce-codex
         │        OR keep in BOTH projects' CLAUDE.mds with revision-history cross-references
         └── No → Single project: stays in that project's docs
```

### When a "family" emerges

When you notice 2+ projects share a domain (e.g., wallet apps using Uphold), consider creating `lettuce-codex/patterns/uphold-integration/` as a subdirectory. This keeps domain-specific patterns canonical without polluting the generic `patterns/` namespace.

**Cadence:** evaluate family-pattern promotion during quarterly audits. Don't pre-create families speculatively.

### Anti-pattern: bloating lettuce-codex

If a pattern is specific to Liquid Acre's Uphold integration and Liquid Acre is the ONLY project using Uphold, the pattern stays IN Liquid Acre. Promoting prematurely to lettuce-codex creates bloat that other projects have to either consume (irrelevant noise) or ignore (codex feels less canonical).

Wait for the second project before promoting.
