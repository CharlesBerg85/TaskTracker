# How to fork a CLAUDE.md template

**What this is:** the 5-step recipe for taking a canonical template from `claude-md/` and turning it into a project-specific CLAUDE.md.

**When to use:** at the start of every new project (feature-mode) or engagement (discovery-mode).

---

## Step 1 — Pick the right template

| Engagement shape | Template |
|---|---|
| You're building / actively shipping features. Code lands on `main`. | `claude-md/template-feature-mode.md` |
| You're inheriting a project from another dev. Read-only audit / intake. No commits to client repos. | `claude-md/template-discovery-mode.md` |

If you're unsure, ask: **"Will any code I write land in the project's repo during this phase?"** If yes → feature-mode. If no → discovery-mode.

A single project crosses both modes over its lifecycle (discovery → feature). When that transition happens, archive the discovery-mode CLAUDE.md (per the template's Phase 2 transition section) and fork the feature-mode template fresh.

## Step 2 — Copy to project root

For a feature-mode project (CLAUDE.md lives in the repo root):

```bash
cd /path/to/<project-repo>
curl -L https://raw.githubusercontent.com/Lettuce-Labs/lettuce-codex/main/claude-md/template-feature-mode.md > CLAUDE.md
```

For a discovery-mode engagement (CLAUDE.md lives at the workspace level, NOT inside any client repo):

```bash
cd "/path/to/Workspace Name"
curl -L https://raw.githubusercontent.com/Lettuce-Labs/lettuce-codex/main/claude-md/template-discovery-mode.md > CLAUDE.md
```

(`gh api` works too if `curl` doesn't reach a private template — `gh api repos/Lettuce-Labs/lettuce-codex/contents/claude-md/template-feature-mode.md --jq '.content' | base64 -d > CLAUDE.md`.)

## Step 3 — Fill in placeholders

Open the file. The top comment block lists every `{{PLACEHOLDER}}` and what it means. Do a find-and-replace pass:

```bash
# LITERAL substitution — no regex, on purpose.
#
# Two traps this avoids, both of which we shipped before:
#   `sed -i ''` is BSD-only. GNU sed takes the backup suffix ATTACHED (-i.bak)
#   and reads a bare '' as the SCRIPT, so it hunts for a file named
#   `s/{{X}}/y/` and fails. No single -i spelling works on both.
#
#   And `sed s|{{X}}|$value|` is WORSE than failing, because it corrupts
#   QUIETLY: `&` in a sed replacement means "the whole match", so the value
#   `Tom & Jerry` lands as `Tom {{PROJECT_NAME}} Jerry`. A value containing the
#   delimiter (`|`) or a backslash breaks it differently again. Placeholder
#   values are arbitrary user strings; they are exactly the wrong thing to hand
#   to a regex engine.
#
# awk with index/substr does a literal find-and-replace with no metacharacters
# in either the needle or the replacement, and `awk` is already a required
# dependency (.claude/hooks/dependencies.tsv). The value travels via ENVIRON
# rather than -v, because -v processes backslash escapes.
subst() {  # subst <PLACEHOLDER-NAME> <value> <file>
  P="{{$1}}" V="$2" awk '
    BEGIN { p = ENVIRON["P"]; v = ENVIRON["V"] }
    { out = ""
      while ((i = index($0, p)) > 0) { out = out substr($0, 1, i-1) v; $0 = substr($0, i + length(p)) }
      print out $0 }
  ' "$3" > "$3.tmp" && mv "$3.tmp" "$3"
}

subst PROJECT_NAME 'Your Project'              CLAUDE.md
subst REPO_URL     'github.com/<org>/<repo>'   CLAUDE.md
# ... repeat per placeholder

# Confirm none were missed before you commit:
grep -n '{{' CLAUDE.md || echo "no placeholders remain"
```

**awk takes the value literally, but your shell sees it first.** Inside double quotes the shell still expands `$VAR`, `$(…)`, backticks and some backslashes before `subst` runs, so `"$HOME/x"` arrives as `/home/you/x`. **Pass values in single quotes**, as above, and `Tom & Jerry`, `C:\path\to\thing`, `a|b` and `$HOME/x` all land exactly as written. The one character that needs care is a single quote inside the value: write it as `'\''`.

Or open in an editor and use multi-cursor find-and-replace.

**Common gotchas:**
- `{{LANGUAGE}}` appears inside code-formatted strings — don't replace with multi-word values like "TypeScript strict" if it'll break formatting.
- The "Core architectural principle" section is a *placeholder section*, not a placeholder string. Replace the explainer paragraph with the project's actual invariant (e.g., "thin UI, thick Uphold").
- The "Stop and ask" section has `{{PRIMARY_INTEGRATION}}`-keyed rows. If your project has no primary integration, delete those rows rather than leaving the placeholder.

## Step 4 — Prune optional sections

The feature-mode template includes optional sections that don't apply to every project. Delete what doesn't fit:

- **Phase 0 orchestrator pattern** — keep only if running multi-subitem parent tickets through parallel sub-agents (typically larger projects)
- **Continuous checkpoint mode (gstack)** — keep only if `gstack-config set checkpoint_mode continuous` is actually enabled
- **Follow-up tickets — created during parent rollup (Stage 16a)** — keep only if your PM tool has a tech-debt parent set up
- **Two-comment PR review rule** — keep only if you have a reviewer agent set up (otherwise simplify to single self-review)

Pruning is encouraged. A focused 400-line CLAUDE.md beats an unread 700-line one. Document what you cut in the revision history.

## Step 5 — Start a fresh revision history

Delete the example revision-history row at the bottom and replace with:

```
| 0.1 | <today's date> | Forked from lettuce-codex feature-mode template v<X.Y>. Initial <Project Name> adaptation. |
```

Bump the version whenever the template content changes locally. When you adopt a new pattern from the canonical (or invent one worth back-propagating), record it here.

## After forking

1. **Commit CLAUDE.md as the first commit in the project (or first commit of the phase).** This becomes the cold-start contract for every future session.
2. **Notify {{LEAD_DEV_NAME}}** that the project is now under the canonical template. If anything in the template needed deviation, flag it — that's a candidate for back-propagation (see `back-propagation-rules.md`).
3. **Run a session in the new project** to verify the template lands cleanly. Watch for places the agent asks "what does this mean?" — that's a sign of a missed placeholder or an unclear section.

## Keeping the project current: run `scripts/vend.sh`

Never vend by hand or with an AI session. From a canon clone:

```bash
bash scripts/vend.sh /path/to/<project-repo> --dry-run   # the plan; writes nothing
bash scripts/vend.sh /path/to/<project-repo>             # branch vend/<canon-sha12> + one PR, landed through the merge queue
```

**Who opens the PR (#940, #845).** Where the project's merge queue is set up, the script does, and lands it: `--no-merge` opens it and stops before the merge. Where the project's committed `.claude/merge-mode.conf` says `mode=off`, the script pushes the branch, opens the PR and stops: there is no queue to enter, and the project merges the PR through its own flow. `--no-pr` only builds the branch locally and sends nothing. Anywhere else (no conf at all, the deprecated slot, a queue that is declared but not live), every run but `--no-pr` and `--dry-run` stops at exit 5, so the route is `--no-pr`, a push, and a hand-run `gh pr create`. A missing conf is not a decision to run without a queue: a project that means `mode=off` commits it. The vend also keeps one managed block in `.prettierignore`, between its two `lettuce-codex vended` marker lines, listing every vended path so the project's prettier leaves them as canon ships them (#860); never edit between the markers. The create gate that judges a hand-run `gh pr create` is the copy already installed in the project, the one from before this vend: from `pr-create-gate.sh` 1.8 it opens a pure vend with no codex verdict (it needs `CODEX_LOCAL_CLONE` set to a current canon clone); an older copy asks for one `/codex-review` round. So the vend that delivers 1.8 still pays that round, and the next one does not. A branch with anything added on top of the vend commit (a hand port, a divergent file) is not a pure vend and owes its normal review.

The project must run the **merge queue** first: `.claude/merge-mode.conf` on its default branch says `mode=queue`, and a human applied the ruleset (`patterns/conductor-mesh.md` §10). Otherwise the vend stops before anything leaves the machine, with `queue not set up on <repo>: get Charles's OK, then apply the ruleset (§10 steps)`. It never writes that file itself.

A vend PR is class **`vend`**: every changed file is canon's blob at a commit on canon `main`, which the record's `# canon-sha:` line names and which is never older than the one the project already has. The merge gate checks that on blob ids, with canon's own `.claude/hooks/lib-vend-class.sh` read from the canon clone's `origin/main` (`CODEX_LOCAL_CLONE`). It never uses the project's copy, which a PR can rewrite. So the PR owes **no codex review**. A project's **first** vend of the merge gate takes two PRs, the gate first: follow `patterns/conductor-mesh.md` §10 "First vend: two PRs, the gate first". It includes the pre-push check that must print `VEND`. The script waits for the PR's CI, runs the project's own merge gate on the enqueue (which posts the marker the queue's `Review verdict` check reads), and enqueues it; GitHub merges it when the queue's checks pass. Red CI or a gate refusal leaves the PR open (exit 6) for an agent to take. `--no-merge` stops once the PR is open.

It copies every `claude-md/VENDED.tsv` path from canon `origin/main`, byte for byte, deletes files listed in `claude-md/RETIRED.tsv`, and replaces the CLAUDE.md text between `<!-- canon:begin template=feature-mode -->` (or `template=discovery-mode`) and `<!-- canon:end -->`. Everything outside those two lines is yours; the template you copied in Step 2 already carries them. It records what it vended in the project's `.claude/vend-record.tsv`.

It **refuses the whole vend** and writes nothing when a vended file was changed in the project (drift), or when CLAUDE.md's markers are missing, doubled or out of order. Put project-specific rules in `.local` files (e.g. `.claude/route-table.local.tsv`) or outside the canon block, never in a vended file. A deliberate, temporary difference goes in `.claude/vend-deviations.tsv` (`path<TAB>reason`); the vend skips that path and lists it. A file older than the manifest matches no hash canon published and is refused too; once you have checked by hand that canon's copy should replace it, rerun with `--adopt <path>`. A vended file you deleted is drift too (`--adopt` restores it), and a damaged `.claude/vend-record.tsv` row stops the vend, naming the line. A rerun at the same canon sha is safe: no second PR. An open PR under the same head name counts as this vend only when its base, its repository and its head commit all match; any other is refused by number.

## After a vend: which tests to run

**CI is the gate, not your machine.** Every vended suite already ran on canon's Linux CI at the vended commit, inside a fork-shaped project (canon's `scripts/test-sample-fork.sh`), before that commit reached canon `main`. `vend.sh` then waits for your vend PR's own CI and leaves the PR open if it is red. A local run after a vend adds a smoke check on your machine; it is never what the vend waits on, and neither is the archive of the session that ran it.

| Where | Run | Do not run |
|---|---|---|
| Any machine | the parse check below (seconds) | `mutants-*.sh` |
| Linux, macOS | optional: `bash .claude/hooks/tests/run.sh` (the whole hook suite; the CI job that runs it takes under ten minutes on canon's Linux runner) | `mutants-*.sh` |
| Windows (Git Bash) | optional: `bash .claude/hooks/tests/run.sh --max-seconds 600` | `run.sh` with no limit; `mutants-*.sh` |

```bash
# The parse check: a hook that does not parse blocks every tool call it guards.
# It prints one line per broken file and exits non-zero if there is one.
( rc=0; for f in .claude/hooks/*.sh; do bash -n "$f" || { echo "PARSE FAIL $f"; rc=1; }; done; exit "$rc" )
```

- **Windows needs the limit.** Every case in `run.sh` starts a new bash, which is slow on Git Bash: a run with no limit went 80+ minutes without finishing (#938).
- **`--max-seconds N` is a smoke check, never a pass.** At the first case boundary after N seconds it prints a `NOT RUN [time limit]` line naming the line it stopped before, ends its summary with `INCOMPLETE`, and exits 3. A `FAIL` line it printed before stopping is real. Exit 0 means every case ran and passed; exit 3 means the cases after the stop were not run on this machine, and Linux CI is still their proof. One case or one folded suite can run past the limit before the run stops.
- **`mutants-*.sh` are canon's mutation batteries, and no project runs them.** Each re-runs a whole suite once per mutant. They are vended so the files match canon; `run.sh` does not call them, and canon itself runs one only when it is asked for by name.
- **A run you stopped may leave processes behind on Windows.** `scripts/pre-archive-check.sh` then fails its `processes` item and marks them `TEST RUN`, with their pids. Stop those pids and re-run the check; nothing waits on that run's result.
- **A project with its own forked `run.sh`** (a declared deviation) does not receive `--max-seconds` until it ports it.

## When to NOT fork

Don't fork a template just to write a one-off doc. The templates are heavy by design (gstack non-negotiables, dispatch cards, gates) — they earn their weight on multi-month projects. For a single weekend hack: write a 20-line README and skip CLAUDE.md entirely.
