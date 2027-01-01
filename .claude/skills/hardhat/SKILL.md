---
name: hardhat
description: "Mid-task, look at the work already in flight, derive its route from the changed paths, and put on the matching expert lens before continuing. Use when the outputs would be sharper with a specialist's eye and you did not know which one until the work took shape. Unlike /autoplan it has no prerequisites and runs no review."
---

# /hardhat — put on the right hat for the work already in flight

This skill is a **thin wrapper**: the canonical procedure lives in lettuce-codex at
`prompts/snippets/pick-the-hat-mid-task.md` and is loaded fresh at every invocation — never
copied here (composition by reference; two copies would drift).

## The distinction from /autoplan

`/autoplan` runs a fixed multi-hat sequence and **has prerequisites** — an approved plan to
review. `/hardhat` has none: it is invoked mid-task, on a hunch, and answers with evidence
derived from the diff. One is a gate; this is a lens.

## Steps

1. **Resolve the snippet via the canon read path** (`patterns/canon-read-path.md`):
   - If `{{CODEX_LOCAL_CLONE}}` is set for this project and the file exists, Read
     `{{CODEX_LOCAL_CLONE}}/prompts/snippets/pick-the-hat-mid-task.md`.
   - Else, if working inside the lettuce-codex repo itself (or a worktree of it),
     Read the repo-relative `prompts/snippets/pick-the-hat-mid-task.md` — this picks up in-flight
     branch edits that GitHub main would miss.
   - Otherwise (lettuce-codex is a PRIVATE repo — raw URLs 404), fetch via the
     authenticated GitHub CLI:
     `gh api repos/Lettuce-Labs/lettuce-codex/contents/prompts/snippets/pick-the-hat-mid-task.md --jq .content | base64 -d`.
2. **Execute the snippet end-to-end.** The snippet is the spec; this wrapper adds nothing
   and overrides nothing.
3. Honor every gate and stop-and-ask trip-wire exactly as written. **A hat is a lens, never a
   permission** — it changes what you notice, never what is authorized.

## Two answers this skill is allowed to give

- **"No hat fits."** Ordinary work does not need a lens, and forcing one produces confident
  writing about the wrong concerns.
- **"I could not derive the route."** If the tree is clean or `route-from-diff.sh` returns
  `unresolved`, that is reported — not papered over by inventing a route to justify a choice.
