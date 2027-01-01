---
name: deep-review
description: "Run the multi-agent adversarial review on demand against the current PR (or an explicit target), then post its verdict block to the PR. Use when a specific diff wants a stronger-than-single-agent review — adversarial review is deprecated as an automatic route (2026-09-16), so this is the by-name path."
---

# /deep-review — the by-name adversarial review

This skill is a **thin wrapper**: the canonical procedure lives in lettuce-codex at
`prompts/snippets/deep-review-on-demand.md` and is loaded fresh at every invocation — never
copied here (composition by reference; two copies would drift).

**Naming, deliberately:** the skill is `/deep-review`, the executor it drives is
`.claude/workflows/review-adversarial.js`. They are named differently on purpose — two names
differing only in word order is the disambiguation hazard DOCTRINE §8 exists to prevent.
"Deep review" is already canon's term for this pass in `patterns/solo-dev-mode.md` and the
session-start banners.

## Steps

1. **Resolve the snippet via the canon read path** (`patterns/canon-read-path.md`):
   - If `{{CODEX_LOCAL_CLONE}}` is set for this project and the file exists, Read
     `{{CODEX_LOCAL_CLONE}}/prompts/snippets/deep-review-on-demand.md`.
   - Else, if working inside the lettuce-codex repo itself (or a worktree of it),
     Read the repo-relative `prompts/snippets/deep-review-on-demand.md` — this picks up in-flight
     branch edits that GitHub main would miss.
   - Otherwise (lettuce-codex is a PRIVATE repo — raw URLs 404), fetch via the
     authenticated GitHub CLI:
     `gh api repos/Lettuce-Labs/lettuce-codex/contents/prompts/snippets/deep-review-on-demand.md --jq .content | base64 -d`.
2. **Execute the snippet end-to-end.** The snippet is the spec; this wrapper adds nothing
   and overrides nothing.
3. Honor every gate and stop-and-ask trip-wire in the snippet exactly as written — invoking a
   review via a skill changes how it loads, never who approves what, and **never whether a
   human authorizes the merge that follows it.**

## What this skill does NOT do

- **It does not merge.** A PASS verdict is an input to a merge decision, not the decision.
- **It does not re-enable automatic routing.** That is `REVIEW_ADVERSARIAL_DEPRECATED=0` in
  `.claude/hooks/per-pr-reviewer.sh`, and it is a posture change for the whole project, not
  something a per-invocation skill should reach for.
