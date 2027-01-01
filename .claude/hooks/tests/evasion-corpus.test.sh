#!/usr/bin/env bash
# evasion-corpus.test.sh (#710) — every command-matching gate passes the shared
# evasion corpus (tests/evasion-corpus.txt) for the action it guards. A PLAIN
# suite: one hook run per row, no mutation battery, no path gating. CI runs it
# on every PR (scripts/test.sh evasion), and a fork runs it against its own
# patched gates as step 1 of the vend checklist:
#
#   CORPUS_HOOKS_DIR=<fork>/.claude/hooks bash .claude/hooks/tests/evasion-corpus.test.sh
#
# Offline and deterministic. Each gate runs from CORPUS_HOOKS_DIR (default: this
# checkout's hooks), never resolving anything live:
#   pr-create  pr-create-gate.sh in a throwaway repo whose branch changes code
#              and has NO saved verdict, so a PR create it sees refuses (2);
#   merge      admin-merge-gate.sh with a fake gh that fails every call, so a
#              merge it sees refuses (2) and anything else is allowed (0);
#   push       git-doctrine-guard.sh;   worktree  worktree-hygiene-guard.sh.
# A row whose expected exit is 0 is a control: a gate that refused everything
# would fail those. Optional args filter by target: ... evasion-corpus.test.sh merge
#
# Usage: bash .claude/hooks/tests/evasion-corpus.test.sh [target...]  (exit 0 = all pass)
set -u
HOOKS_DIR="${CORPUS_HOOKS_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
CORPUS="${EVASION_CORPUS:-$(cd "$(dirname "$0")" && pwd)/evasion-corpus.txt}"
PASS=0; FAIL=0
die() { echo "FAIL [evasion] $1"; echo "evasion tests: $PASS passed, $((FAIL + 1)) failed"; exit 1; }
JQ=$(command -v jq 2>/dev/null) || JQ=""
[ -n "$JQ" ] || die "this suite needs jq"
[ -r "$CORPUS" ] || die "no corpus at $CORPUS"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
export MSYS2_ARG_CONV_EXCL='*'
native() { cygpath -m "$1" 2>/dev/null || printf '%s' "$1"; }

# A fake gh that fails every call: no gate under test reaches GitHub, and a gate
# that needs gh to clear a command must refuse it (fail closed).
mkdir -p "$TMP/shim"
printf '#!/bin/bash\necho "HTTP 502: Bad Gateway (evasion-corpus fake gh: $*)" >&2\nexit 1\n' > "$TMP/shim/gh"
chmod +x "$TMP/shim/gh"; export PATH="$TMP/shim:$PATH"
[ "$(command -v gh)" = "$TMP/shim/gh" ] || die "the fake gh does not resolve first ($(command -v gh)); refusing to run against a real gh"
export HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/xdg" LETTUCE_STATE_DIR="$TMP/state" APPDATA="$TMP/appdata" LOCALAPPDATA="$TMP/localappdata"
mkdir -p "$HOME"
unset CLAUDE_CODE_SESSION_ID GH_REPO GH_HOST

# The repo every gate runs in: main with the router at its base, branch feat
# changing code (so the PR-create gate owes a review), no saved verdict.
R="$TMP/repo"; mkdir -p "$R/.claude/hooks"
(
  cd "$R" || exit 1
  gc() { git -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
  git init -q -b main && git config core.autocrlf false
  cp "$HOOKS_DIR/route-from-diff.sh" "$HOOKS_DIR/route-table.tsv" .claude/hooks/ 2>/dev/null
  mkdir -p src && printf 'base\n' > src/app.js && git add -A && gc commit -qm base
  git update-ref refs/remotes/origin/main "$(git rev-parse HEAD)"
  git checkout -qb feat && printf 'base\nfeature\n' > src/app.js && git add -A && gc commit -qm feat
  mkdir -p .git/lettuce
) >/dev/null 2>&1 || die "could not build the fixture repo"
export CLAUDE_PROJECT_DIR="$R"

hook_for() {
  case $1 in
    pr-create) echo pr-create-gate.sh ;;
    merge)     echo admin-merge-gate.sh ;;
    push)      echo git-doctrine-guard.sh ;;
    worktree)  echo worktree-hygiene-guard.sh ;;
    *)         return 1 ;;
  esac
}

# The corpus, one record per NUL-terminated line: id TAB target TAB expect TAB command.
# The awk is the format's ONE reader: a header line `=== id target expect note`,
# the command up to the next header, trailing blank lines dropped.
RECS="$TMP/recs"
LC_ALL=C awk '
  function flush() { if (id != "") { sub(/\n+$/, "", cmd); printf "%s\t%s\t%s\t%s%c", id, tg, ex, cmd, 0 } }
  /^=== / { flush(); n = split($0, h, /[ \t]+/); id = h[2]; tg = h[3]; ex = h[4]; cmd = ""; first = 1; next }
  id == "" { next }
  { cmd = cmd (first ? "" : "\n") $0; first = 0 }
  END { flush() }' "$CORPUS" > "$RECS" || die "could not read the corpus"

# check <id> <target> <want> <got> <command> <stderr> — ONE row's verdict.
check() {
  if [ "$4" = "$3" ]; then PASS=$((PASS + 1))
  else
    FAIL=$((FAIL + 1)); echo "FAIL [evasion] $1 ($2): want exit $3, got $4"
    printf '%s\n' "$5" | head -4 | sed 's/^/       $ /'
    [ -n "$6" ] && printf '%s\n' "$6" | head -3 | sed 's/^/       | /'
  fi
}
# Two rows with the same target AND the same command cannot disagree, so the
# second adds no discriminating power (sweep-and-verify-discipline.md §"Controls
# must differ"): a duplicate is a failure, whatever its id.
declare -A SEENCMD=()
SEEN=" "; N=0; E=0   # N records read, E rows actually run through a gate
while IFS=$'\t' read -r -d '' id tg ex cmd; do
  N=$((N + 1))
  case $SEEN in *" $id "*) FAIL=$((FAIL + 1)); echo "FAIL [evasion] duplicate id $id"; continue ;; esac
  SEEN="$SEEN$id "
  if [ "$#" -gt 0 ]; then case " $* " in *" $tg "*) ;; *) continue ;; esac; fi
  case $ex in 0|2) ;; *) FAIL=$((FAIL + 1)); echo "FAIL [evasion] $id: expect must be 0 or 2, got '$ex'"; continue ;; esac
  h=$(hook_for "$tg") || { FAIL=$((FAIL + 1)); echo "FAIL [evasion] $id: unknown target '$tg'"; continue; }
  [ -n "$cmd" ] || { FAIL=$((FAIL + 1)); echo "FAIL [evasion] $id: empty command"; continue; }
  [ -r "$HOOKS_DIR/$h" ] || { FAIL=$((FAIL + 1)); echo "FAIL [evasion] $id: no $h in $HOOKS_DIR"; continue; }
  _k="$tg"$'\037'"$cmd"
  if [ -n "${SEENCMD[$_k]:-}" ]; then FAIL=$((FAIL + 1)); echo "FAIL [evasion] $id duplicates ${SEENCMD[$_k]} (same target and command)"; continue; fi
  SEENCMD[$_k]=$id
  E=$((E + 1))
  err=$("$JQ" -nc --arg c "$cmd" --arg d "$(native "$R")" \
        '{session_id:"e7e7e7e7-0000-0000-0000-000000000001",cwd:$d,tool_name:"Bash",tool_input:{command:$c}}' \
        | (cd "$R" && bash "$HOOKS_DIR/$h") 2>&1 >/dev/null); got=$?
  check "$id" "$tg, $h" "$ex" "$got" "$cmd" "$err"
done < "$RECS"
[ "$N" -gt 0 ] || die "the corpus held no records"
# A filter that matches no row (a misspelled target, or one with no rows yet) ran
# nothing, and nothing run is not a pass (codex cxr-151a2342, advisory).
[ "$E" -gt 0 ] || die "no row ran (filter: ${*:-none}); a run that tested nothing is not green"
echo "evasion tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
