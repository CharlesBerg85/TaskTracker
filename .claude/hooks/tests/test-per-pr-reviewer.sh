#!/usr/bin/env bash
# Fixtures for per-pr-reviewer.sh (#321).
#
# Cases assert what the resolver SAYS, not only what it returns. The whole point
# of this file is a machine-readable answer, so an exit code alone proves
# nothing: "resolved" and "resolved to the wrong reviewer" are both exit 0, and
# telling those apart is the entire defect being closed.
#
# The two REAL cases from the 2026-09-10 decision audit are pinned by name —
# a ticketless PR under parent-branch mode, and a genuine sub-item of a live
# parent branch. Those are the two the agent got wrong in opposite directions.
set -u
HOOKS="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="${PER_PR_REVIEWER_SCRIPT:-$HOOKS/per-pr-reviewer.sh}"
PASS=0; FAIL=0

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

# ── a gh shim, driven per-case by files in $GH_DIR ───────────────────────────
# base    → what `gh pr view <N> --json baseRefName` answers
# default → what `gh repo view --json defaultBranchRef` answers
# An EMPTY file means gh runs and answers nothing — the "installed but cannot
# see" shape (#237). Its absence means the flag is unsupported. Both matter:
# a gh that is present and unhelpful is the case admin-merge-gate currently
# treats as permission to proceed.
mkgh() {
  mkdir -p "$T/bin"
  cat > "$T/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in
  # files   → the PR's file list as the reviewer's jq filter emits it
  #           (filename<TAB>previous_filename), one row per file (1.4, #806)
  # names   → what the rename-blind `gh pr diff --name-only` would answer
  *"/files"*) [ -f "$GH_DIR/files" ] && { cat "$GH_DIR/files"; exit 0; }; exit 1 ;;
  *"api repos/"*"/pulls/"*) [ -f "$GH_DIR/files" ] && { awk 'END { print NR }' "$GH_DIR/files"; exit 0; }; exit 1 ;;
  *"pr diff"*) [ -f "$GH_DIR/names" ] && { cat "$GH_DIR/names"; exit 0; }; exit 1 ;;
  *"repo view"*) [ -f "$GH_DIR/default" ] && cat "$GH_DIR/default"; exit 0 ;;
  *"pr view"*)   [ -f "$GH_DIR/base" ]    && cat "$GH_DIR/base";    exit 0 ;;
esac
exit 1
SH
  chmod +x "$T/bin/gh" 2>/dev/null || true
}
mkgh

# mkrepo <dir> <integration-mode-line|-> <launch-state-line|->
mkrepo() {
  local d="$1"
  mkdir -p "$d/.claude"
  [ "$2" = "-" ] || printf '%s\n' "$2" > "$d/.claude/integration-mode"
  [ "$3" = "-" ] || printf '%s\n' "$3" > "$d/.claude/launch-state"
}

# run <dir> <ghdir> <pr> [extra args...]
run() {
  local d="$1" g="$2" pr="$3"; shift 3
  # PINS THE DEFAULT EXPLICITLY. The resolver reads REVIEW_ADVERSARIAL_DEPRECATED
  # from its environment, and `0` is the DOCUMENTED reversal value - named in the
  # hook header, DECISIONS.md, solo-dev-mode.md and the vended template as the
  # supported way to turn the trial off. A developer who exports it and then runs
  # `bash scripts/test.sh` would have turned ~11 of these assertions red, with the
  # suite reporting a failure that is really a configuration. run_undeprecated()
  # below pins the reversed direction; this pins the default, so neither depends
  # on the ambient shell.
  ( export GH_DIR="$g" REVIEW_ADVERSARIAL_DEPRECATED=1; PATH="$T/bin:$PATH" bash "$SCRIPT" --pr "$pr" --root "$d" "$@" 2>&1 )
}
# Same as run(), but with the 2026-09-16 adversarial deprecation turned OFF,
# so the preserved branch can be exercised. Exported, not a prefix assignment:
# the resolver runs in a child bash and only sees what is in its environment.
run_undeprecated() {
  local d="$1" g="$2" pr="$3"; shift 3
  ( export GH_DIR="$g" REVIEW_ADVERSARIAL_DEPRECATED=0; PATH="$T/bin:$PATH" bash "$SCRIPT" --pr "$pr" --root "$d" "$@" 2>&1 )
}
rc() { run "$@" >/dev/null 2>&1; echo $?; }

is()   { if [ "$3" -eq "$2" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL per-pr-reviewer: $1 (want exit $2, got $3)"; fi; }
says() { if printf '%s' "$3" | grep -qF -- "$2"; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL per-pr-reviewer: $1 (output lacks \"$2\")"; echo "    got: $(printf '%s' "$3" | head -3 | tr '\n' '|')"; fi; }
lacks(){ if printf '%s' "$3" | grep -qF -- "$2"; then FAIL=$((FAIL+1)); echo "FAIL per-pr-reviewer: $1 (output should NOT contain \"$2\")"; else PASS=$((PASS+1)); fi; }

TODAY=$(date +%F)

# ── THE #986 CASE: ticketless, parent-branch mode, merges straight to main ───
# The audit's sharpest row. The mode says every sub-item takes the light
# reviewer; this PR is not a sub-item and nothing gates it behind a parent
# close. The agent read the mode and ran codex five times.
G="$T/gh-main"; mkdir -p "$G"; echo main > "$G/base"; echo main > "$G/default"
D="$T/r986"; mkrepo "$D" "parent-branch $TODAY charles" "live $TODAY charles"
O=$(run "$D" "$G" 986)
is   "a ticketless PR under parent-branch still resolves" 0 "$(rc "$D" "$G" 986)"
# Derived adversarial (no parent gate), then routed to codex by the 2026-09-16
# deprecation. The derivation is what the note preserves.
says "...and names the reviewer the deprecation routes it to" "per-pr-reviewer=codex-review" "$O"
says "...while disclosing it would otherwise be adversarial" "note=review-adversarial-DEPRECATED" "$O"
says "...and says why, naming the missing parent gate" "no-parent-gate" "$O"
says "...and flags that the mode does not fit this PR" "note=mode-declares-parent-branch-but-this-pr-does-not-use-one" "$O"

# ── THE #987 CASE: a genuine sub-item of a live parent branch ───────────────
# Same repo, same markers, same day — and the opposite answer. If both cases
# resolved the same way the resolver would be worthless.
G="$T/gh-epic"; mkdir -p "$G"; echo "epic/D26-mobile-responsive" > "$G/base"; echo main > "$G/default"
D2="$T/r987"; mkrepo "$D2" "parent-branch $TODAY charles" "live $TODAY charles"
O=$(run "$D2" "$G" 987)
is   "a sub-item based on a parent branch resolves CODEX" 0 "$(rc "$D2" "$G" 987)"
says "...and names the reviewer" "per-pr-reviewer=codex-review" "$O"
says "...and names the parent branch it is based on" "epic/D26-mobile-responsive" "$O"
lacks "...and does NOT flag a mode mismatch, because there is none" "note=mode-declares-parent-branch" "$O"
# ...and because this answer is codex-review ON ITS OWN DERIVATION, not by
# substitution, it must carry its own reason and NO deprecation note. This is the
# guard on the substitution's scope: without it, a dropped
# `[ "$REVIEWER" = "review-adversarial" ]` condition would stamp every codex PR
# with a disclosure claiming it would otherwise have been adversarial - false, and
# false in the record the merge gate reads.
says  "...names its OWN reason, not the deprecation's" "reason=sub-item-of-parent-run-base-" "$O"
lacks "...and carries NO deprecation note, because nothing was substituted" "review-adversarial-DEPRECATED" "$O"

# ── direct mode: launch-state decides, both ways ────────────────────────────
G="$T/gh-main"
D3="$T/rdirect2"; mkrepo "$D3" "direct $TODAY charles" "live $TODAY charles"
O=$(run "$D3" "$G" 5)
says "direct + live (model 2) routes to codex while deprecated" "per-pr-reviewer=codex-review" "$O"
says "...and names the state it came from" "launch-state-live-model-2" "$O"

D4="$T/rdirect1"; mkrepo "$D4" "direct $TODAY charles" "pre-launch $TODAY charles"
O=$(run "$D4" "$G" 5)
says "direct + pre-launch resolves CODEX (model 1)" "per-pr-reviewer=codex-review" "$O"

# ── NO --pr IS NOT A QUESTION IT CAN ANSWER ────────────────────────────────
# The mode alone would happily produce an answer. That composition step is the
# defect, so a PR-less invocation must emit no reviewer at all — not a default.
O=$( ( export GH_DIR="$G"; PATH="$T/bin:$PATH" bash "$SCRIPT" --root "$D3" 2>&1 ) )
( export GH_DIR="$G"; PATH="$T/bin:$PATH" bash "$SCRIPT" --root "$D3" >/dev/null 2>&1 ); RC=$?
is    "no --pr is exit 2" 2 "$RC"
lacks "no --pr emits NO reviewer field, not a guessed one" "per-pr-reviewer=" "$O"

# ── an undeclared mode is carried forward as a note, never swallowed ────────
# integration-mode.sh prints `source=default` and exits 0 with no marker. Its
# own stderr calls that "a default, not a decision" (#258). Resolving anyway is
# correct — `direct` is the safe reading — but the gate consuming this must be
# able to see that nobody chose it.
D5="$T/rnomode"; mkrepo "$D5" "-" "live $TODAY charles"
O=$(run "$D5" "$G" 5)
is   "an absent integration-mode still resolves" 0 "$(rc "$D5" "$G" 5)"
says "...to the SAFE reviewer, routed by the deprecation" "per-pr-reviewer=codex-review" "$O"
says "...and says the mode was defaulted, not declared" "note=integration-mode-was-defaulted-not-declared" "$O"
says "...and reports the source machine-readably" "mode-source=default" "$O"

# ── cannot see is exit 3, and never a pass ─────────────────────────────────
# A gh that RUNS and answers nothing is the #237 shape. admin-merge-gate today
# does `command -v gh || allow` — present-but-useless reads as permission.
# Here it refuses.
GE="$T/gh-silent"; mkdir -p "$GE"; echo main > "$GE/default"   # no `base` file
O=$(run "$D3" "$GE" 5)
is   "a gh that answers no base ref is exit 3 (cannot see)" 3 "$(rc "$D3" "$GE" 5)"
lacks "...and emits NO reviewer" "per-pr-reviewer=" "$O"
says "...and names the likely cause rather than guessing" "not authenticated" "$O"

GD="$T/gh-nodefault"; mkdir -p "$GD"; echo main > "$GD/base"   # no `default` file
is "an unknown default branch is exit 3, not an assumption that it is 'main'" 3 "$(rc "$D3" "$GD" 5)"

# ── a marker that is present but malformed stops, and does not degrade ─────
D6="$T/rbadstate"; mkrepo "$D6" "direct $TODAY charles" "banana $TODAY charles"
is "an unknown launch state is exit 4, never a guessed model" 4 "$(rc "$D6" "$G" 5)"

D7="$T/rbadmode"; mkrepo "$D7" "sideways $TODAY charles" "live $TODAY charles"
is "an unknown integration mode is exit 4" 4 "$(rc "$D7" "$G" 5)"

# ── under parent-branch, launch-state is NOT consulted ─────────────────────
# Canon: launch-state "selects model 1/2 only under direct". Requiring it under
# parent-branch would invent a precondition and block work that does not need
# it. Pinned so a later edit cannot quietly add the dependency.
G2="$T/gh-epic"
D8="$T/rnostate"; mkrepo "$D8" "parent-branch $TODAY charles" "-"
is   "parent-branch resolves with NO launch-state marker at all" 0 "$(rc "$D8" "$G2" 987)"
says "...and reports the state as not applicable" "state=n/a" "$(run "$D8" "$G2" 987)"

# ── a non-numeric PR is refused before anything is consulted ───────────────
( export GH_DIR="$G"; PATH="$T/bin:$PATH" bash "$SCRIPT" --pr "986; rm -rf /" --root "$D3" >/dev/null 2>&1 ); RC=$?
is "a non-numeric --pr is refused" 2 "$RC"

# ── MUTATION BATTERY ─────────────────────────────────────────────────────────
# Twenty-six green on the first run is what a suite looks like when its cases
# were written from the same understanding as the code — agreeing with it rather
# than testing it. So every guarantee is deleted in turn and the suite must go
# RED. A surviving mutant is a claim nothing holds.
#
# This block runs BEFORE the summary and its results count toward PASS/FAIL. A
# battery placed after the exit gate runs, prints, and cannot fail the suite —
# that mistake was made in this repo once, and every mutant lived.
if [ "${PER_PR_MUTATION_RUN:-0}" = "0" ]; then
  mutant() { # mutant <name> <sed-expression>
    local name="$1" expr="$2"
    # THE MUTANT MUST LIVE BESIDE ITS SIBLINGS. per-pr-reviewer.sh resolves
    # integration-mode.sh and launch-state.sh from its OWN directory, so a
    # mutant written to a temp dir cannot find them and dies with exit 127 —
    # for a reason that has nothing to do with the guarantee being tested.
    # The first version of this battery did exactly that and reported all seven
    # mutants as killed. Every one was a false kill. So the whole hooks
    # directory is copied and the copy is mutated in place.
    local mdir="$T/hooks-$$"
    rm -rf "$mdir"; mkdir -p "$mdir"
    cp "$HOOKS"/*.sh "$mdir"/ 2>/dev/null
    local m="$mdir/per-pr-reviewer.sh"
    # THREE WAYS A MUTATION CAN PROVE NOTHING, AND ALL THREE LOOK LIKE A KILL.
    #   (1) the sed is INVALID     -> sed errors, $m is empty, the suite fails
    #                                 because the script is empty, and the mutant
    #                                 reports as killed. A FALSE KILL. This
    #                                 happened on the first run of this battery.
    #   (2) the sed MATCHES NOTHING -> $m is identical, the suite passes, and the
    #                                 mutant reports as survived, or worse gets
    #                                 "fixed" by weakening a real case.
    #   (3) the sed produces INVALID BASH -> same false kill as (1), quieter.
    # A battery that cannot tell "the guarantee is missing" from "my own
    # mutation was broken" is the instrument-that-lies shape, inside the
    # instrument written to catch it.
    if ! sed "$expr" "$SCRIPT" > "$m" 2>/dev/null; then rm -rf "$mdir";
      FAIL=$((FAIL+1)); echo "FAIL per-pr-reviewer: mutation '$name' has an INVALID sed expression — it proves nothing"
      rm -rf "$mdir"; return
    fi
    if ! bash -n "$m" 2>/dev/null; then
      FAIL=$((FAIL+1)); echo "FAIL per-pr-reviewer: mutation '$name' produced a script that does not parse — a suite failing on a syntax error is not a killed mutant"
      rm -rf "$mdir"; return
    fi
    if cmp -s "$m" "$SCRIPT"; then
      FAIL=$((FAIL+1)); echo "FAIL per-pr-reviewer: mutation '$name' changed NOTHING — the sed no longer matches the source, so it proves nothing"
      rm -rf "$mdir"; return
    fi
    if PER_PR_REVIEWER_SCRIPT="$m" PER_PR_MUTATION_RUN=1 bash "$0" >/dev/null 2>&1; then
      FAIL=$((FAIL+1)); echo "FAIL per-pr-reviewer: MUTANT SURVIVED — $name (suite still green with that guarantee removed)"
    else
      PASS=$((PASS+1))
    fi
    rm -rf "$mdir"
  }

  # The base ref is what distinguishes a sub-item from a standalone PR. Ignore
  # it and every PR gets the same reviewer — which is the #986/#988 defect.
  mutant "base ref ignored — everything resolves adversarial" \
    's|REVIEWER="codex-review"|REVIEWER="review-adversarial"|g'
  mutant "base ref ignored — everything resolves codex" \
    's|REVIEWER="review-adversarial"|REVIEWER="codex-review"|g'

  # The note is how a human learns the declared mode no longer fits the work.
  mutant "the mode-mismatch note is dropped" \
    's|NOTE="mode-declares-parent-branch-but-this-pr-does-not-use-one"|NOTE=""|'

  # #258: a defaulted mode read as a chosen one.
  mutant "a defaulted integration-mode is reported as declared" \
    's|MODE_NOTE="integration-mode-was-defaulted-not-declared"|MODE_NOTE=""|'

  # #237: a gh that runs and answers nothing must refuse, not proceed.
  mutant "an unreadable base ref no longer refuses" \
    's|^if \[ -z "\$BASE" \]; then|if false; then|'

  # Canon: launch-state is consulted ONLY under direct. Requiring it under
  # parent-branch invents a precondition and blocks work that does not need it.
  mutant "launch-state is required under parent-branch too" \
    's|^if \[ "\$MODE" = "direct" \]; then|if true; then|'

  # An unvalidated PR argument reaches gh, and gh reaches a shell.
  mutant "a non-numeric --pr is accepted" \
    's@\*\[!0-9\]\*)@zzzzz)@'
fi

# ── #351: naming an executor that is not on disk ─────────────────────────────
#
# The resolver's job is to stop an agent composing the reviewer answer itself. It
# did that, and then returned the name of a tool nobody had checked was present.
# On a fork that never received codex-review.js — which was EVERY fork, since
# canon did not vend it — "run /codex-review" is unactionable, so the agent
# substitutes /review-adversarial and the parent-branch cost model inverts,
# silently. Weeks of it at liquid-acre-wallet.
#
# The pair below is the discrimination: same repo, same markers, same sub-item
# shape, differing ONLY in whether the file exists. If the note fired in both the
# check would be noise; if it fired in neither the defect is unchanged.
G="$T/gh-epic351"; mkdir -p "$G"; echo "epic/x" > "$G/base"; echo main > "$G/default"

D351="$T/r351-absent"; mkrepo "$D351" "parent-branch $TODAY charles" "live $TODAY charles"
O=$(run "$D351" "$G" 351)
is    "codex-review required but executor ABSENT still resolves" 0 "$(rc "$D351" "$G" 351)"
says  "...and still names codex-review" "per-pr-reviewer=codex-review" "$O"
says  "...and DISCLOSES that the named executor is missing" "note=named-executor-codex-review.js-ABSENT" "$O"
says  "...and says a substitute must not be recorded as a codex pass" "false verdict" "$O"

D352="$T/r351-present"; mkrepo "$D352" "parent-branch $TODAY charles" "live $TODAY charles"
mkdir -p "$D352/.claude/workflows"; touch "$D352/.claude/workflows/codex-review.js"
O=$(run "$D352" "$G" 352)
says  "executor PRESENT resolves codex-review" "per-pr-reviewer=codex-review" "$O"
lacks "...and does NOT cry wolf about a missing executor" "named-executor-codex-review.js-ABSENT" "$O"

# The note must be scoped to the codex answer. An adversarial resolution has no
# codex-review dependency, so flagging it there would train readers to ignore it.
G2="$T/gh-main351"; mkdir -p "$G2"; echo main > "$G2/base"; echo main > "$G2/default"
O=$(run "$D351" "$G2" 353)
# PREMISE INVERTED BY THE DEPRECATION. This fixture used to resolve adversarial,
# which has no codex dependency, so the executor note correctly stayed silent.
says  "a formerly-adversarial resolution now routes to codex" "per-pr-reviewer=codex-review" "$O"
# ...and therefore DOES owe the executor check: routing everything to codex makes
# codex-review.js required in every project, including ones that never needed it
# under model 2. Saying so loudly is the point (#351) - silence here would be a
# fork told to run a file it does not have.
says  "...and now DOES owe the missing-executor disclosure" "named-executor-codex-review.js-ABSENT" "$O"
# RESTORED COVERAGE (#370-review finding). The assertion above replaced one that
# pinned the note's SCOPING: an adversarial resolution has no codex dependency,
# so it must NOT carry the executor note. Inverting it deleted the only guard on
# `[ "$REVIEWER" = "codex-review" ]` - drop that condition and every adversarial
# answer gains a false "executor missing" disclosure, with the suite still green.
# The reversed path is where an adversarial answer is still reachable, so it is
# where the scoping is now pinned.
O=$(run_undeprecated "$D351" "$G2" 353)
says  "reversed: the same PR resolves ADVERSARIAL again" "per-pr-reviewer=review-adversarial" "$O"
lacks "...and an adversarial answer carries NO codex-executor note" "named-executor-codex-review.js-ABSENT" "$O"


# ── THE DEPRECATION IS A TRIAL, AND THAT HAS TO BE ASSERTABLE ───────────────
# 2026-09-16: nothing routes to /review-adversarial. The derivation still runs
# in full and the substitution is applied afterwards, so three things must hold
# and none of them is provable by reading the comment that claims them:
#
#   1. the answer is codex-review wherever it used to be review-adversarial
#   2. the substitution is DISCLOSED, carrying the original derivation - an
#      undisclosed substitute recorded as a codex pass is a false verdict in the
#      merge gate (#351), and that rule does not stop applying because WE are
#      the ones substituting
#   3. the deprecated branch is REACHABLE - flipping the flag restores the old
#      answer exactly. This is what makes "deprecated, not removed" a fact about
#      the code rather than a promise in a comment. If someone later deletes the
#      branch and leaves the flag, this case goes red.
D_DEP="$T/rdeprecated"; mkrepo "$D_DEP" "direct $TODAY charles" "live $TODAY charles"
O=$(run "$D_DEP" "$G" 7)
says "a model-2 project routes to CODEX while adversarial is deprecated" "per-pr-reviewer=codex-review" "$O"
says "...and says the deprecation is why" "reason=review-adversarial-deprecated-routed-to-codex-review" "$O"
says "...and DISCLOSES the substitution" "note=review-adversarial-DEPRECATED" "$O"
says "...carrying the derivation it overrode" "would-otherwise-be-direct-mode-launch-state-live-model-2" "$O"
lacks "...and never names the deprecated reviewer as the answer" "per-pr-reviewer=review-adversarial" "$O"

# THE REVERSAL CONTROL. Same fixture, flag off. If this does not restore the
# adversarial answer, the logic this deprecation claims to be preserving is
# already gone and nobody would find out until they tried to turn it back on.
O=$(run_undeprecated "$D_DEP" "$G" 7)
says "flag OFF restores the adversarial route" "per-pr-reviewer=review-adversarial" "$O"
says "...with its original reason intact" "direct-mode-launch-state-live-model-2" "$O"
lacks "...and no deprecation note" "review-adversarial-DEPRECATED" "$O"


# ── BOTH SIDES OF A RENAME (1.4, #806 part 3) ───────────────────────────────
# The file list was `gh pr diff --name-only`, which names only a rename's NEW
# path. A migration moved into docs/ read as a docs-only PR and the answer was
# `none`. The rename row below is what GitHub's files endpoint returns; `names`
# is what the old call answered for the same PR.
D_RN="$T/rrename"; mkrepo "$D_RN" "direct $TODAY charles" "live $TODAY charles"
G="$T/gh-rename"; mkdir -p "$G"; echo main > "$G/base"; echo main > "$G/default"
printf 'docs/notes.md\t\n' > "$G/files"; printf 'docs/notes.md\n' > "$G/names"
O=$(run "$D_RN" "$G" 11)
says "CONTROL: a docs-only PR (no rename) still owes no reviewer" "per-pr-reviewer=none" "$O"
printf 'docs/notes.md\tsupabase/migrations/001_users.sql\n' > "$G/files"
O=$(run "$D_RN" "$G" 11)
lacks "a rename that hides a migration (docs/ <- supabase/migrations/) is NOT 'none'" "per-pr-reviewer=none" "$O"
says  "...it is judged by where the file WAS too, and owes the reviewer" "per-pr-reviewer=codex-review" "$O"
# The list must be WHOLE: a short one (the endpoint stops at 3000 files without
# saying so) never decides `none`.
printf 'docs/notes.md\t\n' > "$G/files"; printf '7\n' > "$G/count"
mkdir -p "$T/bin2"; sed 's#awk '"'"'END { print NR }'"'"' "$GH_DIR/files"#cat "$GH_DIR/count"#' "$T/bin/gh" > "$T/bin2/gh"; chmod +x "$T/bin2/gh"
O=$( export GH_DIR="$G" REVIEW_ADVERSARIAL_DEPRECATED=1; PATH="$T/bin2:$PATH" bash "$SCRIPT" --pr 11 --root "$D_RN" 2>&1 )
lacks "a file list shorter than changed_files never decides 'none'" "per-pr-reviewer=none" "$O"
# ONE FUNCTION, TWO COPIES, PINNED IDENTICAL. pr_changed_paths lives in the merge
# gate and, byte for byte, here; a fix to one that misses the other is the drift
# this check exists for.
fn_body() { awk '/^pr_changed_paths\(\) \{$/ { on = 1 } on { print } on && /^\}$/ { exit }' "$1"; }
GATE_FILE="$(dirname "$SCRIPT")/admin-merge-gate.sh"
[ -r "$GATE_FILE" ] || GATE_FILE="$HOOKS/admin-merge-gate.sh"
A=$(fn_body "$SCRIPT"); B=$(fn_body "$GATE_FILE")
if [ -n "$A" ] && [ "$A" = "$B" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL per-pr-reviewer: pr_changed_paths here is not byte-identical to admin-merge-gate.sh's (or is missing)"; fi

# ── PORTABILITY: THE FIELD PARSER (LCX 1.9q, #414) ──────────────────────────
# The four fields were read with `sed 's/.*\bmode=…'`. BSD sed has no `\b`, so on
# a Mac MODE was empty and every case above failed (22 passed, 32 failed) while
# Linux CI stayed green. CI has no BSD sed and faking one proves nothing, so the
# CI gate is STATIC: no GNU-only regex escape on any non-comment line. The
# behavioural proof on BSD is running this file on a Mac.
GNU_ESC='\\[bBwWsS<>]'
HITS=$(grep -vE '^[[:space:]]*#' "$SCRIPT" | grep -nE "$GNU_ESC")
if [ -z "$HITS" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL per-pr-reviewer: GNU-only regex escape on a non-comment line (BSD sed/grep ignore it):"; printf '    %s\n' "$HITS"; fi
# ...and the check can see the defect it exists for. Without this, a GNU_ESC
# that matched nothing would pass every script forever (instrument-that-lies).
if printf '%s\n' "MODE=\$(sed -n 's/.*\\bmode=\\([a-z-]*\\).*/\\1/p')" | grep -qE "$GNU_ESC"; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL per-pr-reviewer: the GNU-escape check does not flag the pre-1.9q \\b form"; fi

# STUBBED RESOLVERS. The real integration-mode.sh refuses an `=` in `by=`, so the
# malformed shapes below are unreachable through it — but the parser must not
# depend on that. A copy of the script runs beside stub resolvers that print
# $STUB_IM / $STUB_LS verbatim and exit 0.
SH="$T/stubhooks"; mkdir -p "$SH"
cp "$SCRIPT" "$SH/per-pr-reviewer.sh"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$STUB_IM"\n' > "$SH/integration-mode.sh"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$STUB_LS"\n' > "$SH/launch-state.sh"
DS="$T/rstub"; mkdir -p "$DS"
LS_OK="state=live declared=$TODAY by=charles model=2"
# stub <integration-mode-out> <launch-state-out> → prints output, then "rc=<N>"
stub() {
  ( export GH_DIR="$G" REVIEW_ADVERSARIAL_DEPRECATED=1 STUB_IM="$1" STUB_LS="$2"
    PATH="$T/bin:$PATH" bash "$SH/per-pr-reviewer.sh" --pr 9 --root "$DS" 2>&1; echo "rc=$?" )
}

# The POSITIVE control first: the stub harness reaches a resolution on the real
# resolvers' shapes. Without it every refusal below could be the harness failing.
O=$(stub "mode=direct source=declared declared=$TODAY by=charles deep-review=per-pr" "$LS_OK")
says "stub: well-formed resolver output resolves" "per-pr-reviewer=codex-review" "$O"
says "...through the direct/model-2 derivation" "would-otherwise-be-direct-mode-launch-state-live-model-2" "$O"
says "...with exit 0" "rc=0" "$O"
O=$(stub "mode=parent-branch source=declared declared=$TODAY by=charles deep-review=per-pr" "-")
says "stub: parent-branch output also resolves" "per-pr-reviewer=codex-review" "$O"

# Each of these must REFUSE (exit 4), never resolve to some mode. The old GNU
# form resolved the `by=a,mode=` row, the duplicate rows (last one wins) and
# `model=2x` (as 2).
for im in \
  "xmode=direct source=declared declared=$TODAY by=charles deep-review=per-pr" \
  "notmode=direct source=declared declared=$TODAY by=charles deep-review=per-pr" \
  "source=declared declared=$TODAY by=charles deep-review=per-pr" \
  "source=declared declared=$TODAY by=a,mode=direct deep-review=per-pr" \
  "mode= source=declared declared=$TODAY by=charles deep-review=per-pr" \
  "mode=Direct source=declared declared=$TODAY by=charles deep-review=per-pr" \
  "mode=direct source=declared declared=$TODAY by=x mode=parent-branch deep-review=per-pr"
do
  O=$(stub "$im" "$LS_OK")
  says  "stub: refuses integration-mode output '$im'" "rc=4" "$O"
  lacks "...and names no reviewer for integration-mode output '$im'" "per-pr-reviewer=" "$O"
done
for ls in \
  "state=live declared=$TODAY by=charles" \
  "state=live declared=$TODAY by=charles xmodel=2" \
  "state=live declared=$TODAY by=charles model=2x" \
  "state=live declared=$TODAY by=charles,model=1" \
  "state=live declared=$TODAY by=x model=1 model=2"
do
  O=$(stub "mode=direct source=declared declared=$TODAY by=charles deep-review=per-pr" "$ls")
  says  "stub: refuses launch-state output '$ls'" "rc=4" "$O"
  lacks "...and names no reviewer for launch-state output '$ls'" "per-pr-reviewer=" "$O"
done

echo "----------------------------------------"
echo "per-pr-reviewer fixture tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
