#!/usr/bin/env bash
# Fixtures for check-pickup-declaration.sh (#295/#301).
#
# The hook ships in SHADOW MODE — it never blocks — so the assertion that matters
# is NOT the exit code, which is 0 on every path by design. An exit-code-only
# suite here would pass on a hook that had been deleted. Every case therefore
# asserts the OBSERVATION CHANNEL: whether stderr carries the report, and for the
# negative cases that it carries NOTHING.
#
# The enforcement cases run the same hook with PICKUP_GATE_ENFORCE=1, so the
# decision is pinned in both postures from one set of fixtures. That is the point
# of withholding only the exit code: the shadow suite is also the blocking suite.
set -u

HOOK="${BASH_SOURCE[0]%/*}/../check-pickup-declaration.sh"
PASS=0; FAIL=0
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/.claude"

payload() { printf '{"tool_name":"Edit","tool_input":{"file_path":"%s"},"description":"edit a file"}' "$1"; }

# run <payload> [env...] -> sets RC and OUT (stderr only; stdout is not the channel)
run() {
  local p="$1"; shift
  OUT=$(printf '%s' "$p" | CLAUDE_PROJECT_DIR="$T" "$@" bash "$HOOK" 2>&1 >/dev/null); RC=$?
}

# observes <label> <path>   — the report MUST appear, and MUST name the file
observes() {
  local label="$1" path="$2"
  run "$(payload "$path")"
  if [ "$RC" -ne 0 ]; then
    FAIL=$((FAIL+1)); echo "FAIL pickup: $label (shadow mode must exit 0, got $RC)"; return
  fi
  case $OUT in
    *"SHADOW MODE"*) ;;
    *) FAIL=$((FAIL+1)); echo "FAIL pickup: $label (expected an observation, got: ${OUT:-<silence>})"; return ;;
  esac
  # NAMING THE FILE IS LOAD-BEARING. A report that says only "a code file" sends
  # the reader hunting; and a needle of just "SHADOW MODE" would pass on a hook
  # that fired for every path, which is the over-broad failure this scope exists
  # to avoid.
  case $OUT in
    *"$path"*) PASS=$((PASS+1)) ;;
    *) FAIL=$((FAIL+1)); echo "FAIL pickup: $label (report does not NAME the file $path)" ;;
  esac
}

# silent <label> <path>     — nothing on the channel at all
silent() {
  local label="$1" path="$2"
  run "$(payload "$path")"
  if [ "$RC" -ne 0 ]; then
    FAIL=$((FAIL+1)); echo "FAIL pickup: $label (must exit 0, got $RC)"; return
  fi
  if [ -n "$OUT" ]; then
    FAIL=$((FAIL+1)); echo "FAIL pickup: $label (expected silence, got: $OUT)"; return
  fi
  PASS=$((PASS+1))
}

# exits <label> <want-rc> <path> <env-assignment...>
exits() {
  local label="$1" want="$2" path="$3"; shift 3
  run "$(payload "$path")" "$@"
  if [ "$RC" -ne "$want" ]; then
    FAIL=$((FAIL+1)); echo "FAIL pickup: $label (want exit $want, got $RC)"; return
  fi
  PASS=$((PASS+1))
}

TODAY=$(date +%F)

# ── no declaration on disk ─────────────────────────────────────────────────
rm -f "$T/.claude/current-ticket"
observes "a .ts edit with NO declaration is observed"          "src/api/handler.ts"
observes "...and a .py edit likewise"                          "app/main.py"
observes "...and a .sh edit likewise"                          "scripts/deploy.sh"
observes "a WINDOWS-separator path is observed too"            "src\\api\\handler.ts"

# The scope exclusions. Each is a file people edit constantly OUTSIDE any ticket;
# an observation on these is noise, and noise trains the reader to ignore the
# channel (hooks-guardrails 2.16(a)).
silent "a .md file is out of scope"                            "docs/orchestration/HANDOFF.md"
silent "anything under docs/ is out of scope"                  "docs/manual/index.html"
# THE ONE THAT ACTUALLY PINS THE docs/ ARM. The two cases above pass with the
# docs/ exclusion DELETED, because neither path carries a code extension and both
# already fall through to the catch-all — mutation proved it. Only a code-suffix
# file under docs/ reaches the arm at all. A worked example in the manual is not
# ticketed code, and firing on it would put the observation channel in front of
# anyone editing documentation samples.
silent "a CODE-suffix file under docs/ is still out of scope" "docs/examples/sample.ts"
silent "...including a shell sample"                          "docs/examples/build.sh"
silent "the marker directory itself is out of scope"           ".claude/hooks/check-gstack.sh"
silent "scratchpad work is out of scope"                       "/tmp/scratchpad/probe.ts"
silent "a lockfile is out of scope"                            "bun.lock"
silent "an unknown extension stays quiet"                      "notes.rst"
# DATA FORMATS ARE IN SCOPE, and this pins the two-pass fix. A first cut listed
# them as excluded "config"; removing them from the exclusion was NOT enough,
# because anything unlisted falls to the catch-all and stays quiet. Only an
# observes() case proves they actually reach the report. route-table.tsv is the
# file that decides how risky every other change is — the gate going silent on
# it would be the worst single blind spot available.
observes "a .tsv route table IS in scope"                      "config/route-table.tsv"
observes "a CI workflow IS in scope"                           ".github/workflows/validate.yml"
observes "a schema .json IS in scope"                          "schema/user.json"
observes "an extension-less Dockerfile IS in scope"            "Dockerfile"

# ── a CURRENT declaration silences it ──────────────────────────────────────
printf 'FEAT-42 STANDARD FEATURE %s\n' "$TODAY" > "$T/.claude/current-ticket"
silent "a current declaration silences the .ts case"           "src/api/handler.ts"
silent "...and the .py case"                                   "app/main.py"

# ── a STALE declaration does NOT ───────────────────────────────────────────
# Same-day, like .claude/declared-mode: a declaration from a previous session
# describes a ticket that session was on, and carrying it forward silently is
# how a marker stops meaning anything.
printf 'FEAT-42 STANDARD FEATURE 2020-01-01\n' > "$T/.claude/current-ticket"
observes "a STALE declaration is observed, not accepted"       "src/api/handler.ts"
run "$(payload "src/api/handler.ts")"
case $OUT in
  *STALE*) PASS=$((PASS+1)) ;;
  *) FAIL=$((FAIL+1)); echo "FAIL pickup: the stale report must SAY it is stale (got: $OUT)" ;;
esac

# ── degraded input: an observer with nothing to say says nothing ───────────
rm -f "$T/.claude/current-ticket"
OUT=$(printf '' | CLAUDE_PROJECT_DIR="$T" bash "$HOOK" 2>&1 >/dev/null); RC=$?
if [ "$RC" -eq 0 ] && [ -z "$OUT" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL pickup: an EMPTY payload must be silent exit 0 (rc=$RC out=$OUT)"; fi

OUT=$(printf 'not json at all' | CLAUDE_PROJECT_DIR="$T" bash "$HOOK" 2>&1 >/dev/null); RC=$?
if [ "$RC" -eq 0 ] && [ -z "$OUT" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL pickup: an UNPARSEABLE payload must be silent exit 0 (rc=$RC out=$OUT)"; fi

OUT=$(printf '{"tool_input":{"old_string":"x"}}' | CLAUDE_PROJECT_DIR="$T" bash "$HOOK" 2>&1 >/dev/null); RC=$?
if [ "$RC" -eq 0 ] && [ -z "$OUT" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL pickup: a payload with NO file_path must be silent exit 0 (rc=$RC out=$OUT)"; fi

# A decoy: `file_path` appearing as a VALUE before the real key. The sibling
# guards were all bypassed this way, and `description` is free text the agent
# writes on EVERY call — so this is reachable in normal use, not synthetic.
#
# THE ASSERTION IS THAT THE REAL PATH STILL WINS. An earlier version of this case
# used a decoy with no real file_path after it and asserted silence; that passed
# whether the scan walked occurrences or stopped at the first, so it pinned
# nothing. Mutation caught it: taking the first match made the hook go SILENT on
# a genuine .ts edit, which is a false NEGATIVE — the direction that matters.
# The decoy value must be EXACTLY `file_path` — quotes included. A first draft
# used "file_path handling", in which the literal `"file_path"` never appears, so
# the scan saw no decoy at all and the case passed on a hook that had the bug.
OUT=$(printf '{"description":"file_path","tool_input":{"file_path":"src/real.ts"}}' \
  | CLAUDE_PROJECT_DIR="$T" bash "$HOOK" 2>&1 >/dev/null); RC=$?
if [ "$RC" -eq 0 ] && [ "${OUT#*src/real.ts}" != "$OUT" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL pickup: a decoy 'file_path' VALUE must not hide the real key (rc=$RC out=${OUT:-<silence>})"; fi

# And the pure-decoy direction: no real key at all means nothing to say.
OUT=$(printf '{"description":"file_path","tool_input":{"note":"src/x.ts"}}' \
  | CLAUDE_PROJECT_DIR="$T" bash "$HOOK" 2>&1 >/dev/null); RC=$?
if [ "$RC" -eq 0 ] && [ -z "$OUT" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL pickup: a decoy with NO real key must stay silent (rc=$RC out=$OUT)"; fi

# ── the enforcement posture, from the same fixtures ────────────────────────
rm -f "$T/.claude/current-ticket"
exits "ENFORCE=1 + code + no declaration BLOCKS"    2 "src/api/handler.ts" env PICKUP_GATE_ENFORCE=1
exits "ENFORCE=1 + an out-of-scope doc ALLOWS"      0 "docs/HANDOFF.md"     env PICKUP_GATE_ENFORCE=1
printf 'FEAT-42 STANDARD FEATURE %s\n' "$TODAY" > "$T/.claude/current-ticket"
exits "ENFORCE=1 + a current declaration ALLOWS"    0 "src/api/handler.ts" env PICKUP_GATE_ENFORCE=1
# The default posture must NOT block on the same input the enforcing one refuses
# — that is the whole claim of shipping shadow-first, and nothing else pins it.
rm -f "$T/.claude/current-ticket"
exits "default posture does NOT block that input"   0 "src/api/handler.ts"

# ── the marker must NAME A ROUTE, not just carry a date ────────────────────
# This is the WIRE between the two halves of the mechanism (#300 writes the
# declaration, #301 reads it). Without it the doors' ROUTE/CHAIN/GATES format is
# decorative: a file containing "x" plus today's date would satisfy the gate, and
# an agent could certify itself with anything — the shape this repo already
# refuses for .claude/declared-mode. Landing either half without this pin leaves
# it a tested no-op (hooks-guardrails 2.26).
printf 'x %s\n' "$TODAY" > "$T/.claude/current-ticket"
observes "a marker with TODAY but NO ROUTE does not satisfy the gate" "src/api/handler.ts"
run "$(payload "src/api/handler.ts")"
case $OUT in
  *"names no route"*) PASS=$((PASS+1)) ;;
  *) FAIL=$((FAIL+1)); echo "FAIL pickup: a routeless marker must be reported as MALFORMED, not stale/absent (got: $OUT)" ;;
esac
for r in "TYPO/DOC" "BUG FIX" "UI FEATURE" "SCHEMA/MIGRATION" "AUTH/SECURITY" "ARCHITECTURE" "STANDARD FEATURE"; do
  printf 'FEAT-1 %s %s\n' "$r" "$TODAY" > "$T/.claude/current-ticket"
  silent "route '$r' is accepted" "src/api/handler.ts"
done

# ── THE UNBLOCK INSTRUCTION MUST ACTUALLY WORK ─────────────────────────────
# hooks-guardrails 2.16(a): a gate once shipped a message telling the operator to
# write a waiver the gate never consulted. The remedy was inert, which costs a
# cycle and then costs trust. So this does not re-type the command — it EXTRACTS
# the one the hook prints and runs it, meaning the test follows the message if the
# message ever changes.
rm -f "$T/.claude/current-ticket"
run "$(payload "src/api/handler.ts")"
CMD=$(printf '%s\n' "$OUT" | grep -oE 'echo "[^"]*" > \.claude/current-ticket' | head -1)
if [ -z "$CMD" ]; then
  FAIL=$((FAIL+1)); echo "FAIL pickup: the report prints no runnable unblock command"
else
  # Substitute the placeholders a human would fill, then run it verbatim.
  REAL=$(printf '%s' "$CMD" | sed "s|<TICKET>|FEAT-42|; s|<ROUTE>|STANDARD FEATURE|")
  ( cd "$T" && eval "$REAL" ) 2>/dev/null
  if [ ! -f "$T/.claude/current-ticket" ]; then
    FAIL=$((FAIL+1)); echo "FAIL pickup: the printed unblock command did not create the marker"
  else
    run "$(payload "src/api/handler.ts")"
    if [ -z "$OUT" ]; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL pickup: the marker written by the hook's OWN instruction is still rejected — the remedy is inert (2.16(a)); got: $OUT"
    fi
  fi
fi

echo "----------------------------------------"
echo "pickup-declaration fixture tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
