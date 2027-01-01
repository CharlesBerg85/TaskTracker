#!/usr/bin/env bash
# capture-correction.sh — UserPromptSubmit hook (+ CLI) that captures a human-MARKED
# behavioural correction THE MOMENT it is given, into a gitignored OVERLAY that the
# injection layer reads at spawn (RA-07, #105; consumer slice of the #98 re-absorption
# epic). This is the REDESIGN — PR #116's first attempt was closed unmerged (see below).
#
# The problem (issue #105): a correction the human gives mid-session — "stop doing X" —
# lives in the most volatile context there is. It decays first, is never re-delivered,
# and becomes durable only if the agent CHOOSES to persist it. In the audited run the
# human had to say it TWICE before the behaviour changed and a third time before it was
# written down; every sub-agent spawned in that window was blind to it.
#
# The fix: the human MARKS the correction (an explicit `@correction:` token — never an
# inference from tone or the agent's own self-criticism; a false positive would pollute
# the injected context and that is worse than a miss, out-of-scope per #105). This hook,
# firing on the SAME turn the marker is typed, writes it into an ephemeral, gitignored
# store — `.claude/active-corrections`. Nothing tracked is touched. The INJECTION layer
# (RA-04's `withDigest()` in review-adversarial.js, and the orchestrator's kickoff-brief
# composition in the spawn/orchestrate snippets) reads that store alongside the committed
# RULES.digest.md and layers it in as an "ACTIVE CORRECTIONS" block, so every sub-agent
# spawned afterward honours the correction WITHOUT the orchestrator restating it.
#
# WHY THE OVERLAY, NOT THE DIGEST (the #116 redesign — read this before "simplifying"):
# The first attempt folded the correction into the WORKING-TREE `RULES.digest.md` and
# expected lanes to inherit it via `cat RULES.digest.md`. Two facts make that impossible
# and are the reason this hook writes ONLY the overlay:
#   1. Worktree isolation. Lanes spawn in FRESH worktrees created from origin/main; a
#      `cat RULES.digest.md` there reads the COMMITTED baseline and can NEVER see an
#      uncommitted change in the orchestrator's tree. So a correction written to the
#      working-tree digest never reaches a lane.
#   2. Authority order. The clean-tree preflight that halts on a dirty tree lives in the
#      ranked pattern patterns/git-discipline.md §2; a carve-out written into a generated
#      snippet ranks BELOW it (patterns/authority-order.md) and cannot override it.
#      Dirtying the tracked digest jams every subsequent spawn's preflight.
# By storing ONLY in the gitignored overlay, nothing tracked is dirtied (no preflight
# collision, no carve-out needed anywhere, RULES.digest.md stays clean/committed) and the
# correction reaches lanes through the brief TEXT the orchestrator composes — which the
# fresh worktree DOES receive — not a file it would `cat` locally.
#
# Grammar (all human-typed in chat; the marker IS the "behavioural vs task" signal):
#   @correction: <text>          capture a behavioural correction (colon optional)
#   @corrections list            list the active corrections (no mutation)
#   @corrections clear           clear ALL active corrections
#   @corrections clear <n>       clear correction #n (from `list`) — they must not pile up forever
#   @corrections promote <n>     print the REVIEWED-change promotion path to canon (never auto-edits)
# A prompt WITHOUT the marker (a task instruction — "now build Y") passes through untouched.
#
# Durability: the store is a plain on-disk file in the worktree, so a captured correction
# survives compaction and session resume (the working tree is the same one the resumed
# session reopens); postcompact-contract.sh re-reads disk over the summary by the same
# principle. It is ephemeral + gitignored — session-scoped, NOT canon. Promotion to
# permanent canon (CLAUDE.md / DOCTRINE) stays a reviewed PR so the overlay never becomes
# a shadow rulebook (#105 out-of-scope: auto-editing canon).
#
# Fork-safety: the overlay is OPTIONAL — this hook depends on NOTHING the injection layer
# needs (no generator, no route data). Absent/empty store = no corrections block, digest
# baseline unchanged. The reader side (RA-04) always reads the COMMITTED digest, and reads
# the overlay only as an additive layer when present.
#
# Advisory, fail-open, exit 0 ALWAYS — a UserPromptSubmit hook must never brick a prompt.
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="${CAPTURE_REPO:-$(cd "$SCRIPT_DIR/../.." && pwd)}"
# The store lives at ONE canonical, git-derivable location — the repo's MAIN working
# tree (`git-common-dir`) — so that every READER (review-adversarial.js's
# renderCorrections(), the spawn/orchestrate snippets) resolves the SAME path the SAME
# way, from whatever worktree it happens to be in. This is load-bearing: git-discipline.md
# §2 runs the orchestrator from a DEDICATED linked worktree and each lane from its own
# linked worktree, so a per-session-checkout store (this hook's cwd, or $CLAUDE_PROJECT_DIR)
# would sit somewhere no reader can cwd-independently locate — the correction would be
# silently dropped from every lane brief. Anchoring the store at the main worktree, and
# having every reader compute `dirname(git-common-dir)`, closes that (this was the RA-07
# #105 propagation bug the scoped snippet-validation caught across four rounds). Resolve
# from the hook's CWD (the session's project checkout at UserPromptSubmit time) — NOT
# `-C "$SCRIPT_DIR"`. review-adversarial.js resolves the store the same way, from its
# executor cwd, so writer and reader must agree on cwd, not on the hook's file location:
# in the codex's REFERENCE-fork model the hook script lives in the lettuce-codex clone
# while the session is the CONSUMING project, so `-C "$SCRIPT_DIR"` would write the store
# into the clone (where no project reader looks) — a silent drop. git-common-dir from any
# cwd INSIDE the project repo (including a lane / dedicated-orchestrator linked worktree)
# resolves to that project's ONE main worktree, matching every reader. Uses plain
# `--git-common-dir` (git ≥ 2.5, 2015) and absolutizes via `cd … && pwd` — NOT
# `--path-format=absolute` (git ≥ 2.31), so the primary path succeeds on essentially any
# git and the reader (review-adversarial.js resolves the same way) never diverges into a
# fallback. Fall back to $REPO only when git is unavailable or cwd is outside a repo.
_GCD="$(git rev-parse --git-common-dir 2>/dev/null)"
if [ -n "$_GCD" ]; then MAIN_ROOT="$(cd "$_GCD/.." 2>/dev/null && pwd)"; fi
[ -n "${MAIN_ROOT:-}" ] || MAIN_ROOT="$REPO"
STORE="${CORRECTIONS_STORE:-$MAIN_ROOT/.claude/active-corrections}"

# ── prompt acquisition ─────────────────────────────────────────────────────
# $CC_PROMPT is the CLI/test seam (mirrors the $OBS_LOG seam in the other hooks).
# Otherwise read the UserPromptSubmit JSON on stdin and pull `.prompt`. Fast path:
# if the raw payload doesn't even mention the marker token, exit before any parse —
# the overwhelmingly common non-correction prompt costs one grep.
extract_prompt_json() {
  local raw="$1" p
  if command -v jq >/dev/null 2>&1; then
    printf '%s' "$raw" | jq -r '.prompt // empty' 2>/dev/null && return 0
  fi
  for p in python3 python py; do
    if command -v "$p" >/dev/null 2>&1 && "$p" -c 'pass' >/dev/null 2>&1; then
      printf '%s' "$raw" | "$p" -c 'import sys,json
try: sys.stdout.write(json.load(sys.stdin).get("prompt","") or "")
except Exception: pass' 2>/dev/null && return 0
    fi
  done
  # Last-resort sed (single-line best-effort; jq/python are the real paths). The
  # capture group is NON-GREEDY (`[^"]*` stops at the first quote) — matching the
  # first quote and no further — so when `.prompt` is NOT the
  # final JSON key (the real UserPromptSubmit shape {"prompt":"...","transcript_path":"..."})
  # the trailing keys are NOT swallowed into the captured text. Embedded escaped
  # quotes inside the prompt remain a known best-effort limitation.
  printf '%s' "$raw" | sed -n 's/.*"prompt"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' \
    | sed 's/\\n/\
/g; s/\\"/"/g'
}

if [ -n "${CC_PROMPT+x}" ]; then
  PROMPT="$CC_PROMPT"
else
  RAW="$(cat 2>/dev/null || true)"
  printf '%s' "$RAW" | grep -qi '@correction' || exit 0
  PROMPT="$(extract_prompt_json "$RAW")"
fi
[ -n "$PROMPT" ] || exit 0

# ── store helpers ──────────────────────────────────────────────────────────
ensure_store() {
  [ -f "$STORE" ] && return 0
  mkdir -p "$(dirname "$STORE")" 2>/dev/null || true
  {
    printf '# active-corrections — session-scoped behavioural corrections captured by capture-correction.sh (RA-07, #105).\n'
    printf '# Each active line: <ISO-8601 UTC timestamp><TAB><correction text>. Ephemeral + gitignored; survives\n'
    printf '# compaction/resume (on-disk); cleared by the human (@corrections clear). Layered into the injected\n'
    printf '# context at spawn (RA-04 withDigest + the orchestrator brief); NOT canon until promoted.\n'
  } > "$STORE" 2>/dev/null || true
}
# active data lines (drop comments + blanks), in file order (oldest→newest).
active_lines() { [ -f "$STORE" ] || return 0; grep -vE '^[[:space:]]*#|^[[:space:]]*$' "$STORE" 2>/dev/null; }
# grep -c ALWAYS prints a count (0 on no match); the exit status is irrelevant here,
# so no `|| echo 0` (that would print a SECOND "0" and yield the string "0\n0").
active_count() { active_lines | grep -c . 2>/dev/null; }
# text of the nth active correction (1-based, in list order). Rebuilds fields 2..NF
# with a real-tab join (a string literal "\t", NOT a regex — BSD awk does not treat
# `\t` in a regex reliably as a tab), so any embedded tab in the text is preserved,
# matching the JS reader's `t.slice(1).join('\t')` — both consumers read it identically.
nth_text() { active_lines | awk -F'\t' -v n="$1" 'NR==n{ if(NF<2){print $1; exit} out=$2; for(i=3;i<=NF;i++) out=out "\t" $i; print out; exit }'; }

# ── verbs ──────────────────────────────────────────────────────────────────
do_capture() {
  local text="$1"
  if [ -z "$text" ]; then
    printf '[hooks] @correction: needs text — e.g. "@correction: stop over-running adversarial reviews". Nothing captured.\n'
    return 0
  fi
  ensure_store
  local ts; ts="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date +%s)"
  printf '%s\t%s\n' "$ts" "$text" >> "$STORE" 2>/dev/null || true
  printf '[hooks] ✅ correction captured into the active-corrections overlay THIS turn — sub-agents spawned after now inherit it: RA-04 withDigest() layers it into every executor spawn, and the orchestrator embeds it into each kickoff brief. No restating needed:\n  • %s\nManage: @corrections list · @corrections clear [n] · promote to reviewed canon: @corrections promote <n>. Session-scoped, gitignored, NOT canon.\n' "$text"
}

do_list() {
  local n; n="$(active_count)"
  if [ "${n:-0}" -gt 0 ] 2>/dev/null; then
    printf '[hooks] %s active correction(s) (session-scoped; layered into every spawn via the injection overlay):\n' "$n"
    active_lines | awk -F'\t' '{ if(NF<2){printf "  %d. %s\n", NR, $1; next} out=$2; for(i=3;i<=NF;i++) out=out "\t" $i; printf "  %d. %s\n", NR, out }'
    printf '  clear all: @corrections clear   ·   clear one: @corrections clear <n>   ·   promote to canon (reviewed): @corrections promote <n>\n'
  else
    printf '[hooks] no active corrections. Capture one with: @correction: <behavioural instruction>\n'
  fi
}

do_clear() {
  local arg="$1"
  [ -f "$STORE" ] || { printf '[hooks] no active corrections to clear.\n'; return 0; }
  if [ -z "$arg" ] || [ "$arg" = "all" ]; then
    local t; t="$(mktemp 2>/dev/null)" || t="$STORE.tmp$$"
    grep -E '^[[:space:]]*#' "$STORE" 2>/dev/null > "$t"
    mv "$t" "$STORE" 2>/dev/null || true
    printf '[hooks] cleared ALL active corrections; the injection overlay is now empty (spawns carry no corrections block).\n'
  elif printf '%s' "$arg" | grep -qE '^[0-9]+$'; then
    local total; total="$(active_count)"
    if [ "$arg" -lt 1 ] || [ "$arg" -gt "${total:-0}" ] 2>/dev/null; then
      printf '[hooks] no correction #%s (there are %s). Use @corrections list.\n' "$arg" "${total:-0}"
      return 0
    fi
    local t; t="$(mktemp 2>/dev/null)" || t="$STORE.tmp$$"
    awk -v n="$arg" '
      /^[[:space:]]*#/ || /^[[:space:]]*$/ { print; next }
      { c++; if (c==n) next; print }
    ' "$STORE" > "$t" 2>/dev/null && mv "$t" "$STORE" 2>/dev/null
    printf '[hooks] cleared correction #%s.\n' "$arg"
  else
    printf '[hooks] usage: @corrections clear [<n>|all]\n'
  fi
}

do_promote() {
  local arg="$1" text=""
  printf '%s' "$arg" | grep -qE '^[0-9]+$' && text="$(nth_text "$arg")"
  printf '[hooks] PROMOTION is a REVIEWED change — this hook will NOT auto-edit CLAUDE.md or DOCTRINE.md. An active correction is session-scoped; making it permanent must stay a reviewed change so the overlay never becomes a shadow rulebook (#105).\n'
  if [ -n "$text" ]; then
    printf '  To promote correction #%s — "%s":\n' "$arg" "$text"
  else
    printf '  To promote a correction (find its number with @corrections list):\n'
  fi
  printf '  1. Propose the edit to the right canon file (CLAUDE.md / DOCTRINE.md / a pattern under patterns/) as a NORMAL PR, reviewed like any doctrine change (authority order: DOCTRINE wins).\n'
  printf '  2. After it merges, clear it here: @corrections clear %s\n' "${arg:-<n>}"
}

# ── dispatch ───────────────────────────────────────────────────────────────
# The marker match is CASE-INSENSITIVE end-to-end — chat clients and mobile
# keyboards routinely auto-capitalize a line's first letter, so `@Correction:`
# is a realistic input, not exotic. The dispatch greps use `-i`; the extraction
# seds must match, but BSD/macOS sed has NO `s///I` flag, so the marker token is
# written as a bracketed char class ([Cc][Oo]…) — portable AND case-insensitive.
# Only the MARKER is matched; the captured correction TEXT keeps its original case.
#
# Management verbs (plural @corrections) checked before the singular capture token.
if printf '%s' "$PROMPT" | grep -qiE '^[[:space:]]*@corrections([[:space:]]|$)'; then
  line="$(printf '%s\n' "$PROMPT" | grep -m1 -iE '^[[:space:]]*@corrections([[:space:]]|$)')"
  verb="$(printf '%s' "$line" | sed -nE 's/^[[:space:]]*@[Cc][Oo][Rr][Rr][Ee][Cc][Tt][Ii][Oo][Nn][Ss][[:space:]]+([A-Za-z]+).*/\1/p' | tr 'A-Z' 'a-z')"
  arg="$(printf '%s' "$line" | sed -nE 's/^[[:space:]]*@[Cc][Oo][Rr][Rr][Ee][Cc][Tt][Ii][Oo][Nn][Ss][[:space:]]+[A-Za-z]+[[:space:]]+([^[:space:]].*)/\1/p')"
  case "$verb" in
    list)    do_list ;;
    clear)   do_clear "$arg" ;;
    promote) do_promote "$arg" ;;
    *)       printf '[hooks] @corrections verbs: list · clear [<n>|all] · promote <n>\n' ;;
  esac
  exit 0
fi

# Capture: first line that STARTS with the @correction token (deliberate, human-marked).
if printf '%s' "$PROMPT" | grep -qiE '^[[:space:]]*@correction([:[:space:]]|$)'; then
  line="$(printf '%s\n' "$PROMPT" | grep -m1 -iE '^[[:space:]]*@correction([:[:space:]]|$)')"
  text="$(printf '%s' "$line" | sed -E 's/^[[:space:]]*@[Cc][Oo][Rr][Rr][Ee][Cc][Tt][Ii][Oo][Nn][[:space:]]*:?[[:space:]]*//; s/[[:space:]]+$//')"
  do_capture "$text"
  exit 0
fi

# No marker → a task instruction or ordinary prompt: pass through untouched.
exit 0
