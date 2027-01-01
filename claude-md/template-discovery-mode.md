<!--
====================================================================
CANONICAL DISCOVERY-MODE CLAUDE.md TEMPLATE
====================================================================
Source: Generational Health CLAUDE.md v0.1 (2026-05-18), genericized for codex.
Use this template when starting a read-only inherited-project engagement —
intake / audit / Phase 1 onboarding with NO feature work, NO commits to
client repos, NO shipping.

For active product development, use template-feature-mode.md instead.

Required placeholder substitutions (search & replace before committing):
  {{PROJECT_NAME}}               — engagement name (e.g., "Generational Health")
  {{PROJECT_BLURB}}               — one-sentence what the engagement is
  {{CLIENT_NAME}}                 — client company (e.g., "Generational Health")
  {{CLIENT_DOMAIN}}               — client domain (e.g., "generationalh.com")
  {{CLIENT_CONTACT_NAME}}         — primary client stakeholder
  {{OUTGOING_DEV_NAME}}           — name of outgoing developer (for credential handoff)
  {{OUTGOING_DEV_FIRM}}           — outgoing dev's firm
  {{OPERATING_ENTITY}}            — your operating entity (e.g., "Moonlighting")
  {{LEAD_DEV_NAME}}               — your name (typically "Charles" / "Charlie")
  {{PARTNER_BRAND}}               — partner brand name (or "n/a")
  {{PARTNER_BRAND_NOTE}}          — one-line on the relationship (or "")
  {{COMPLIANCE_SCOPE}}            — e.g., "HIPAA", "PCI-DSS", "SOC2", "none"
  {{COMPLIANCE_BLURB}}            — one-line on what the scope means in practice
  {{REPO_LIST}}                   — bulleted list of client repos with one-liner each
  {{STACK_TABLE}}                 — markdown table of repo → framework → language → runtime
  {{SHARED_PLATFORM}}             — bulleted list of shared services (DB, email, LLM, etc.)
  {{GBRAIN_SUPABASE_PROJECT}}     — your gbrain backing project (e.g., "lettuce-know")
  {{GBRAIN_SUPABASE_REF}}         — Supabase project ref
  {{NO_INDEX_REPO}}               — repo that gbrain must NOT index (or "n/a")
  {{NO_INDEX_REASON}}             — why (e.g., "HIPAA boundary — no BAA with embedding provider")
  {{DEFERRED_DEV_ENGINE_NOTE}}    — note on Ollama / local embeddings if applicable
  {{PHASE_1_FEE}}                 — flat fee for Phase 1 (e.g., "$4K")
  {{PHASE_2_RATE}}                — hourly rate for Phase 2
  {{PHASE_2_CAP}}                 — monthly hour cap for Phase 2
  {{PHASE_2_TERMS}}               — payment terms (e.g., "Net 15")
  {{FIGMA_WORKFLOW_BOARD_ID}}     — Figma board ID for the discovery workflow chart
  {{FIGMA_WORKFLOW_CHART_NAME}}   — chart name

The 6 D-GATEs are structural — don't rename them. If your engagement
genuinely has different gates, document the divergence in a project ADR
rather than renaming gates here.

Revision history at the bottom is local to the engagement — start it fresh
with "0.1 | <date> | Forked from lettuce-codex discovery-mode template v0.1".
====================================================================
-->

# {{PROJECT_NAME}} — Claude Code Project Notes

This file is loaded into every Claude Code session opened at this workspace.
It tells Claude what the engagement is, how it's structured, and the rules of the road.

This is a **DISCOVERY-MODE** engagement. Phase 1 work only — no feature development,
no commits to client repos, no shipping. Discovery produces analysis artifacts.
When Phase 2 ongoing-support work begins, this file gets swapped for a feature-mode CLAUDE.md
(see [`claude-md/template-feature-mode.md`](https://github.com/Lettuce-Labs/lettuce-codex/blob/main/claude-md/template-feature-mode.md) in lettuce-codex).

<!-- canon:begin template=discovery-mode -->
## 🏛️ NON-NEGOTIABLE: Doctrine in effect — read FIRST every session

Before reading the rest of this file, the agent MUST internalize:

1. **[`Lettuce-Labs/lettuce-codex/DOCTRINE.md`](https://github.com/Lettuce-Labs/lettuce-codex/blob/main/DOCTRINE.md)** — universal rules across every project (and every engagement). Agent operating principles, git discipline (including §2.5 destructive-ops prohibition), ticket-description quality, continuous audit, authority order, stop-and-ask trip-wires, mockup-vs-production, naming hygiene, doctrine inheritance, **§11 Trinity of Truth**, **§12 Per-Parent-Ticket Audit**.
2. **[`Lettuce-Labs/lettuce-codex/DOC-TREE.md`](https://github.com/Lettuce-Labs/lettuce-codex/blob/main/DOC-TREE.md)** — canonical doc tree layout. For discovery-mode, the workspace-level `docs/discovery/` tree is the primary deliverable target.

The doctrine sits ABOVE this CLAUDE.md in the authority chain. When this file contradicts the doctrine without explicit justification, the doctrine wins.

**Doctrine updates inherit implicitly** — no per-project canonical sync needed for doctrine changes.

_This section, between the canon markers, belongs to canon: `scripts/vend.sh` replaces it on every vend and keeps everything outside it. Put this engagement's own rules outside the markers._
<!-- canon:end -->

## 🙏 NON-NEGOTIABLE: Trinity of Truth (DOCTRINE.md §11) — applies to discovery output

Discovery's mandate is to produce all three pillars OR audit existing artifacts into shape:

| Pillar | Discovery deliverable | Phase |
|---|---|---|
| 📜 **Empirical Docs** | Workspace-level `docs/discovery/` tree + per-repo audited docs preserved | Phase 4 (5 passes) |
| 📜 **Empirical Docs — structural KG** | `<repo>/.understand-anything/knowledge-graph.json` | Phase 4.5 |
| 🔁 **Flowcharts** | `docs/discovery/ui-flows.md` + Mermaid for every flow | Phase 5a |
| 🎨 **Wireframes** | Figma board with every existing screen + every planned-feature surface | Phase 5b |

**Respect existing artifacts.** If the project has Figma boards, scattered docs, or partial flowcharts — AUDIT what's there + refactor into the canonical doc tree. Only CREATE what's genuinely missing.

**Read-only applies to source code, not foundational artifacts.** Discovery creates wireframes, flowcharts, KG, and `docs/discovery/` content — those are additive, not violations of the read-only contract.

## NON-NEGOTIABLE: gstack must be installed

Before doing ANY work in this workspace, verify gstack is installed globally:

```bash
test -d ~/.claude/skills/gstack/bin && echo "GSTACK_OK" || echo "GSTACK_MISSING"
```

If GSTACK_MISSING: STOP. Do not proceed. Tell {{LEAD_DEV_NAME}}:

> gstack is required for all AI-assisted work in this engagement.
> Install per https://github.com/garrytan/gstack and restart your AI coding tool.

## NON-NEGOTIABLE: Read the discovery workflow before any analysis pass

Full canonical workflow: [`workflows/brownfield-workflow.md`](https://github.com/Lettuce-Labs/lettuce-codex/blob/main/workflows/brownfield-workflow.md). The 7-phase + 4.5 + 5a/5b form:

| Phase | Purpose | Trinity pillar |
|---|---|---|
| **Phase 1 — Intake** | Confirm repos, ownership, platform priority; inventory existing artifacts | — |
| **Phase 2 — Stack ID** | Framework/language/runtime + env-var matrix (3-way cross-reference: code / .env / CI) | — |
| **Phase 3 — Local setup** | Install + run + `/setup-gbrain` + `/sync-gbrain` with precondition gate (`gbrain doctor` must show embeddings configured before sync) | — |
| **Phase 4 — Analysis (5 passes)** | Architecture / dependencies / deployment+integrations / known-issues / cross-system. Audit in-repo docs against live code (`accurate / partial / stale / aspirational`). | 📜 Empirical Docs |
| **Phase 4.5 — Knowledge Graph** | Run `/understand` against the source repo → `<repo>/.understand-anything/knowledge-graph.json`. Install via [`prompts/snippets/install-understand-anything.md`](https://github.com/Lettuce-Labs/lettuce-codex/blob/main/prompts/snippets/install-understand-anything.md) if not already installed. Reuse existing KG if present. | 📜 Empirical Docs (structural) |
| **Phase 5a — Flowcharts** | Mermaid for every major user flow (auth, CRUD, business flows, planned-feature flows). Land in `docs/discovery/ui-flows.md`. Reuse existing flowcharts if present. | 🔁 Flowcharts |
| **Phase 5b — Wireframes** | Wireframes for every existing screen + every planned-feature surface. Reuse existing Figma boards if present; create if missing (mockup exception). Lo-fi for current state; hi-fi mockup variants OPTIONAL for redesign-direction exploration. Upload via `upload_assets`. | 🎨 Wireframes |
| **Phase 6 — Security & dogfooding** | `/cso` daily + live DB inspection (Supabase advisors / RLS / function security) + dogfood with test accounts. Flag concerns IN CHAT immediately. | — |
| **Phase 7 — Close-out** | Trinity completeness verification + Codex Back-Propagation Report + cleanup-handoff prompt that opens the next session (feature-mode). | — |

**Legacy D-GATE mapping (for projects forking pre-2026-05-27 canonical):**

| Old D-GATE | New Phase |
|---|---|
| D-GATE 1 (intake) | Phase 1 |
| D-GATE 2 (stack ID) | Phase 2 |
| D-GATE 3 (local setup) | Phase 3 |
| D-GATE 4 (per-repo analysis) | Phase 4 (5 passes) |
| D-GATE 5 (security + risk) | Phase 6 |
| D-GATE 6 (close-out) | Phase 7 |

Phase 4.5 (KG), Phase 5a (Flowcharts), Phase 5b (Wireframes) are net-new from the Trinity of Truth doctrine (DOCTRINE.md §11, 2026-05-27).

Discovery is **read-only by contract on the source code.** NO refactors, NO fixes, NO commits to the project's source code.
If you see broken code, document it. Do not "improve" it. That's Phase 2 (feature-mode) work.

**Wireframes / flowcharts / KG / `docs/discovery/` content are ADDITIVE artifacts** — they don't violate the read-only contract.

## NON-NEGOTIABLE: {{COMPLIANCE_SCOPE}} boundary

This engagement is {{COMPLIANCE_SCOPE}}-scoped. {{COMPLIANCE_BLURB}}

Concrete rules:

- **gbrain does NOT index `{{NO_INDEX_REPO}}`.** {{NO_INDEX_REASON}}. Indexing would ship
  source through third-party embedding/chunking APIs that don't have a compliance agreement
  in place. Re-evaluate this boundary only if (a) appropriate vendor agreements are signed,
  (b) {{CLIENT_CONTACT_NAME}} authorizes, or (c) {{LEAD_DEV_NAME}} switches to local embeddings
  ({{DEFERRED_DEV_ENGINE_NOTE}}).
- **For sensitive areas, prefer reading module files, mappers, and schemas over prompt /
  config / data files.** Module files describe what code does without loading sensitive
  payload content. Full content is read only for focused, single-file deep dives.
- **If a session hits a vendor Usage Policy classifier** (e.g.,
  `API Error: Claude Code is unable to respond to this request, which appears to
  violate our Usage Policy`), capture the request ID and switch model or provider.
  Do NOT redact or rewrite source files to "work around" the classifier. The content is
  the product.
- **Discovery docs are local-only.** All analysis artifacts live at the workspace
  level (`docs/discovery/`), NEVER inside any client repo.

## Skill chain — discovery-mode skills

These are the skills you reach for during a discovery engagement. The chain is
different from feature-mode work.

| Use case | Skill |
|---|---|
| Initial knowledge base setup | `/setup-gbrain`, `/sync-gbrain` |
| Code quality baseline | `/health` |
| Security posture (daily mode) | `/cso` |
| Historical context from commits | `/retro` |
| Architectural second opinion | `/codex consult` |
| Focused root-cause on a specific concern | `/investigate` |
| Architectural decision needed (rare) | `/office-hours` |

**Skills explicitly NOT used in discovery:**

- `/ship` — no PRs in discovery
- `/qa` — first-pass analysis doesn't QA the running app
- `/review` — no diffs to review
- `/autoplan` — not planning feature work
- `/design-review` — no implementation to verify against
- `/land-and-deploy` — explicit no

## gstack skill reference card

| Skill | When to invoke |
|---|---|
| `/setup-gbrain` | One-time per machine. Installs gbrain CLI, registers MCP server |
| `/sync-gbrain` | Once per repo. Indexed repos only — NOT compliance-scoped repos |
| `/health` | Run early in D-GATE 4. Captures lint/typecheck/test/dead-code baseline per repo |
| `/cso` daily | Security posture scan. Daily mode is zero-noise; comprehensive mode reads broadly and may hit Usage Policy classifiers on sensitive content |
| `/retro` | Historical context from commit history. Past work patterns, what shipped recently |
| `/codex` consult | Independent second opinion. Useful for unfamiliar stacks |
| `/investigate` | Read-only deep dive on a specific question |
| `/office-hours` | Only if a real architectural decision arises (uncommon in discovery) |

## What this is

{{PROJECT_NAME}} is {{PROJECT_BLURB}}.

{{REPO_LIST}}

**Client:** {{CLIENT_CONTACT_NAME}} ({{CLIENT_NAME}}, {{CLIENT_DOMAIN}})
**Outgoing developer:** {{OUTGOING_DEV_NAME}} ({{OUTGOING_DEV_FIRM}}) — credential handoff
**Operating entity:** {{OPERATING_ENTITY}} ({{LEAD_DEV_NAME}}'s DBA)
{{PARTNER_BRAND_NOTE}}
**Engagement:** Phase 1 onboarding ({{PHASE_1_FEE}} flat) + Phase 2 ongoing support ({{PHASE_2_RATE}}, {{PHASE_2_CAP}} cap, {{PHASE_2_TERMS}})

## Stack summary

{{STACK_TABLE}}

**Shared platform:**

{{SHARED_PLATFORM}}

## Repo and workspace layout

```
/{{PROJECT_NAME}}/                                 ← workspace root
├── CLAUDE.md                                      ← this file
├── repos/
│   ├── <repo-1>/                                  ← indexed
│   ├── <repo-2>/                                  ← indexed
│   └── <repo-3>/                                  ← {{COMPLIANCE_SCOPE}}-scoped, NOT indexed
└── docs/
    └── discovery/                                 ← all analysis artifacts live here
        ├── 00-system-overview.md                  ← how the pieces talk
        ├── 99-risk-register.md                    ← cross-system risks
        ├── <repo-1>/                              ← per-repo discovery docs
        ├── <repo-2>/
        └── <repo-3>/
```

## Core operating principle: read, document, do not touch

> Discovery is read-only by contract. Produce analysis artifacts.
> Do not modify, refactor, or "improve" client source code under any circumstances.

This applies to every file in `repos/*`. The only files you can freely write
to are in `docs/discovery/`.

## Conventions

**Doc location**
- All discovery artifacts at workspace level: `docs/discovery/`
- NEVER inside a client repo (no `repos/X/docs/discovery/`)
- One folder per repo + two cross-cutting docs (system-overview, risk-register)

**Doc structure per repo (the full discovery deliverable set)**
- `architecture.md` — directory structure, modules, data flow, Mermaid system diagram
- `dependencies.md` — versions, outdated packages, vulnerabilities (`npm audit` / equivalent)
- `deployment.md` — host, CI/CD, env-var matrix, deploy commands
- `integrations.md` — external services networked from this repo
- `known-issues.md` — TODOs, FIXMEs, code smells, fragility points, **doc-accuracy audit** (per-doc verdict: `accurate / partial / stale / aspirational`)
- `feature-roadmap.md` — catalog of planned-feature docs (the project's roadmap, preserved per Trinity directive)
- `ui-flows.md` — Mermaid flowcharts for every implemented + planned flow (Phase 5a — 🔁 Flowcharts pillar)
- `security-findings.md` — Phase 6 security advisor + live SQL + RLS / function audit findings
- `BACK-PROP-REPORT.md` — Phase 7 clustered observations → canonical update proposals

**Cross-system docs (workspace level, not per-repo)**
- `00-system-overview.md` — entry-point index; top-5 takeaways; phase scoreboard; cross-repo architecture
- `99-risk-register.md` — severity-ranked risks (R-1..R-N) with mitigation per risk

**Mockup / wireframe deliverables (Phase 5b — 🎨 Wireframes pillar)**
- `docs/discovery/mockups/` (workspace level) — any hi-fi mockup variants produced during redesign exploration
- Figma board uploaded via `upload_assets` — wireframes for every existing screen + every planned-feature surface

**Knowledge graph (Phase 4.5 — 📜 Empirical Docs structural)**
- `<repo>/.understand-anything/knowledge-graph.json` (in-repo, the canonical KG output location)
- `<repo>/.understand-anything/fingerprints.json` + `meta.json` for incremental refresh

**Additional docs for backend/ML repos** (as applicable)
- `agents-overview.md` — what each backend component does (high-level, no payload content)
- `data-model.md` — domain models, DB tables touched, sensitive-data handling architecture

**Markdown style**
- One H1 per doc (the title)
- Status indicator near the top: `Status: stub | in-progress | complete`
- Date of last analysis pass near the top
- Source-of-truth pointer: "Verified against `path/to/file.ts` on YYYY-MM-DD"

## Authority order — which source wins when sources disagree

When two sources say different things, the higher item wins:

1. **SOW** ({{OPERATING_ENTITY}} ↔ {{CLIENT_NAME}}, Phase 1 + Phase 2)
2. **This file (CLAUDE.md)** — engagement rules
3. **Live code in `repos/*`** — what's actually running
4. **Per-repo `README.md`** — repo-specific documentation
5. **In-repo docs** (`DEPENDENCY_INJECTION_FLOW.md`, etc.)
6. **Discovery docs in `docs/discovery/`** — your own analysis (lowest authority; verify against code before quoting back)

If a source disagrees with live code, flag it as stale in the relevant discovery doc.

## Required reading per analysis type

When you pick up a specific analysis task, read these BEFORE writing:

| You're documenting | Read first |
|---|---|
| Anything | This file, plus the relevant per-repo `README.md` |
| Architecture | Top-level entry points, config files (`package.json`, `pyproject.toml`, equivalents), main router/app file |
| Dependencies | Package manifest + lockfile for each language/runtime in the repo |
| Deployment | Deploy provider config files (e.g., `vercel.json`, `railway.toml`, `eas.json`), CI config |
| Integrations | env vars in code + per-repo `.env.example` / `.env.template` |
| Data model | Domain model files + DB schema (read schema, not data) |

## Definition of done — discovery engagement (Trinity verified)

Discovery is complete when ALL of these are true:

**📜 Empirical Docs pillar:**
- [ ] All per-repo discovery docs populated (architecture, dependencies, deployment, integrations, known-issues, feature-roadmap, security-findings)
- [ ] `00-system-overview.md` populated with cross-repo architecture + Mermaid diagram + top-5 takeaways
- [ ] `99-risk-register.md` populated with severity-ranked risks + mitigation per risk
- [ ] Phase 4.5 KG generated: `<repo>/.understand-anything/knowledge-graph.json` (or existing KG audited)

**🔁 Flowcharts pillar:**
- [ ] `ui-flows.md` has a Mermaid flowchart for every major user flow (existing + planned)
- [ ] Each flowchart has code-path citations
- [ ] Existing legacy flowcharts (e.g., ASCII art) verdicted: accurate / partial / stale

**🎨 Wireframes pillar:**
- [ ] Figma board with wireframes for every existing screen (or screenshots if app already exists)
- [ ] Wireframes for every planned-feature surface (per `feature-roadmap.md`)
- [ ] Existing Figma assets (if any) verdicted + integrated

**Phase 6 + 7 hygiene:**
- [ ] Any security concerns surfaced to {{LEAD_DEV_NAME}} in chat (not buried in docs)
- [ ] `security-findings.md` produced with verified findings (live DB if possible)
- [ ] `BACK-PROP-REPORT.md` written with clustered observations → canonical update proposals
- [ ] Cleanup-handoff prompt generated (the next-session entry into feature mode)
- [ ] Summary check-in held with {{LEAD_DEV_NAME}} before close-out
- [ ] Discovery docs reviewed by {{LEAD_DEV_NAME}} at billable quality

If any of the 3 pillar checklists is incomplete → discovery is NOT done; do not transition to feature mode.

## Doc update rules — discovery

| When you | Update this doc |
|---|---|
| Read a new module or area of code | The relevant `architecture.md` |
| Find a hardcoded secret, exposed key, or critical risk | FLAG IN CHAT IMMEDIATELY, then add to `risk-register.md` |
| Find a TODO, FIXME, or code smell | The relevant `known-issues.md` |
| Identify a new external integration | The relevant `integrations.md` |
| Find an undocumented env var | Add to `deployment.md` + credentials checklist for {{OUTGOING_DEV_NAME}} |
| Identify a cross-system dependency | `00-system-overview.md` |

Update the status indicator (`stub | in-progress | complete`) as you go.
Update "last verified" dates when you re-read source files.

## STOP AND ASK — never proceed without confirmation

Stop and ask {{LEAD_DEV_NAME}} before:

- **Touching ANY file in `repos/*`** — discovery is read-only by contract
- **Indexing the {{COMPLIANCE_SCOPE}}-scoped repo via gbrain** — explicit boundary
- **Sharing source code or excerpts with third-party tools** beyond what's documented (gbrain → OpenAI for embeddings on non-scoped repos only)
- **Treating a memory or doc as current** without verifying against live code
- **Filling in a discovery doc with assumptions** — be explicit about verified vs assumed
- **Refactoring, fixing, or "improving" inherited code** — STOP, that's Phase 2 work
- **Committing anything** — discovery docs are local-only, no git commits to any repo

If unsure, stop and ask.

## Source-of-truth registry

| Slot | Value |
|---|---|
| Client | {{CLIENT_NAME}} ({{CLIENT_DOMAIN}}) |
| Client contact | {{CLIENT_CONTACT_NAME}} |
| Outgoing dev | {{OUTGOING_DEV_NAME}} ({{OUTGOING_DEV_FIRM}}) |
| Operating entity | {{OPERATING_ENTITY}} ({{LEAD_DEV_NAME}}'s DBA) |
| Partner brand | {{PARTNER_BRAND}} |
| Code repos | listed above in §"What this is" |
| Default branch | (per-repo, verify via `git symbolic-ref refs/remotes/origin/HEAD`) |
| Design source | Figma boards (per engagement) |
| Discovery workflow visual | "{{FIGMA_WORKFLOW_CHART_NAME}}" on Figma board `{{FIGMA_WORKFLOW_BOARD_ID}}` |
| Architecture docs | `docs/discovery/` (local only) |
| gbrain backing store | `{{GBRAIN_SUPABASE_PROJECT}}` Supabase project ({{LEAD_DEV_NAME}}'s personal, NOT client) |
| Production DB | per-repo (verify; client-owned, not {{LEAD_DEV_NAME}}'s) |

## GBrain Configuration (configured by /setup-gbrain)

- **Mode:** local-stdio
- **Engine:** postgres (Supabase project `{{GBRAIN_SUPABASE_PROJECT}}`, ref `{{GBRAIN_SUPABASE_REF}}`)
- **Config file:** `~/.gbrain/config.json` (mode 0600)
- **CLI location:** `~/.bun/bin/gbrain`
- **MCP registered:** yes — `~/.claude.json` mcpServers (user scope) + workspace-level `.mcp.json` (fallback)
- **Per-repo policies:**
  - Non-scoped repos → `read-write`
  - `{{NO_INDEX_REPO}}` → `deny` ({{COMPLIANCE_SCOPE}} boundary)
- **Artifacts sync:** off (deferred; re-evaluate after Phase 1 discovery wraps)
- **Embedding provider:** OpenAI `text-embedding-3-large` (default; {{COMPLIANCE_SCOPE}} boundary keeps scoped repo unindexed regardless)

## GBrain Search Guidance (configured by /setup-gbrain)
<!-- gstack-gbrain-search-guidance:start -->

GBrain is set up and the smoke test passed on this machine. The agent should
prefer gbrain over Grep when the question is semantic or when you don't know
the exact identifier yet. Two indexed corpora are available via the `gbrain`
CLI (and the `mcp__gbrain__*` tools after a Claude Code session restart):

- This workspace's non-scoped repos once `/sync-gbrain` is run in each.
- `~/.gstack/` curated memory (registered as `gstack-brain-<user>` source via
  the existing federation pipeline) once artifacts sync is enabled.

Prefer gbrain when:
- "Where is X handled?" / semantic intent, no exact string yet:
    `gbrain search "<terms>"` or `gbrain query "<question>"`
- "Where is symbol Y defined?" / symbol-based code questions:
    `gbrain code-def <symbol>` or `gbrain code-refs <symbol>`
- "What calls Y?" / "What does Y depend on?":
    `gbrain code-callers <symbol>` / `gbrain code-callees <symbol>`
- "What did we decide last time?" / past plans, retros, learnings:
    `gbrain search "<terms>" --source gstack-brain-<user>`

Grep is still right for known exact strings, regex, multiline patterns, and
file globs. The brain auto-syncs incrementally on every gstack skill start.
Run `/sync-gbrain` to force-refresh, `/sync-gbrain --full` for full reindex.

**{{COMPLIANCE_SCOPE}} boundary reminder:** `gbrain` queries that surface results from
`{{NO_INDEX_REPO}}` should return zero hits because that repo's remote is set to
`deny` policy. If a result from `{{NO_INDEX_REPO}}` ever appears, that is a
boundary violation — stop and investigate before proceeding.

<!-- gstack-gbrain-search-guidance:end -->

## Documentation cadence — discovery

Every discovery doc is **shipped in this same workspace** as you produce it.
Update the `00-system-overview.md` index whenever you add or significantly
expand a per-repo doc. Write docs at billable quality — the deliverable is
what {{CLIENT_CONTACT_NAME}} will receive at close-out.

## Phase 1 SOW reference (concise)

- **Phase 1 deliverables:** credential/repo/hosting audit + transfer, architecture
  review of all repos in scope, deployment / integrations / known-issues
  documentation, internal tooling setup, discovery call with stakeholders
- **Phase 2 deliverables:** bug fixes, feature work, infra, performance,
  consultation — {{PHASE_2_RATE}}, {{PHASE_2_CAP}}, {{PHASE_2_TERMS}}

## Session pickup recipe — discovery

When starting a fresh session in this workspace, do these in order:

1. Run `test -d ~/.claude/skills/gstack/bin` — confirm gstack is loaded
2. Read this file (CLAUDE.md) end to end
3. Auto-loaded memory files give the rest of the engagement context
4. Run `gbrain search "current discovery state and recent findings"` — fast context recall (non-scoped repos only)
5. Run `git status` and `git log --oneline -3` in each repo — confirm no unexpected changes (none should exist; we don't commit during discovery)
6. Read the relevant section of `00-system-overview.md` if it exists
7. Summarize in 4-6 lines: which D-GATE you're at, which discovery docs are done vs pending, what's blocked, what to work on next
8. Wait for direction from {{LEAD_DEV_NAME}}

## Phase 2 transition criteria

When discovery wraps and feature-mode (Phase 2) begins:

1. Archive this discovery-mode CLAUDE.md to `docs/discovery/CLAUDE.md.discovery-archive.md`
2. Fork the canonical feature-mode CLAUDE.md template ([lettuce-codex/claude-md/template-feature-mode.md](https://github.com/Lettuce-Labs/lettuce-codex/blob/main/claude-md/template-feature-mode.md)) → a feature-mode CLAUDE.md for {{PROJECT_NAME}}
3. Re-evaluate the {{COMPLIANCE_SCOPE}} gbrain boundary based on {{CLIENT_CONTACT_NAME}}'s authorization and vendor-agreement progress (if applicable)
4. Set up the feature-mode gates (G1 through G6) per `workflows/feature-mode-workflow.md`, with adjustments for {{COMPLIANCE_SCOPE}} scope (if applicable)
5. **Paste the cleanup-handoff prompt** generated at Phase 7 close-out into the first message of the new feature-mode session. The prompt is self-contained — it lists the top-priority cleanup items from `99-risk-register.md` and references the discovery doc set produced in this engagement.

## Canonical template revision history (this template, lettuce-codex level)

| Version | Date | Notes |
|---|---|---|
| 0.1 | 2026-05-18 | Initial — sourced from Generational Health CLAUDE.md, genericized. 6 D-GATE structure. |
| 0.2 | 2026-05-27 | Updated for DOCTRINE.md v1.1 §11 Trinity of Truth. Replaced 6 D-GATE structure with 7-phase + Phase 4.5 KG + Phase 5a Flowcharts + Phase 5b Wireframes form (legacy D-GATE mapping preserved). Added Trinity NON-NEGOTIABLE block. Added Phase 4.5 KG step + reference to `install-understand-anything.md` snippet. Expanded doc-structure list (added: feature-roadmap, security-findings, BACK-PROP-REPORT). Restructured Definition of done into per-pillar Trinity verification. Updated Phase 2 transition criteria to reference cleanup-handoff prompt. Triggered by the lettuce-budget brownfield pilot (May 25-28) which surfaced that the template lagged the workflow doc. |

## Engagement revision history (your project's adaptation — start fresh below)

| Version | Date | Notes |
|---|---|---|
| 0.1 | YYYY-MM-DD | Forked from [Lettuce-Labs/lettuce-codex](https://github.com/Lettuce-Labs/lettuce-codex) discovery-mode template v0.2. Initial {{PROJECT_NAME}} adaptation. |
