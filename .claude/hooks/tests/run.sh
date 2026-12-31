#!/bin/bash
# Hook regression suite — simulated-stdin tests for the enforcement hooks.
# Deterministic and offline: a SCRIPTABLE fake `gh` shim (fixture-driven via
# $GH_FIXTURES) lets the merge-gate tests exercise BOTH directions — the
# fail-open paths (gh erroring) and, crucially, the BLOCKING paths (failing
# checks, missing review verdict), which round 2 of the PR #28 adversarial
# review correctly flagged as untested. Marker files live in a throwaway
# CLAUDE_PROJECT_DIR.
#
# Usage: bash .claude/hooks/tests/run.sh                    (exit 0 = all pass, 1 = a case failed)
#        bash .claude/hooks/tests/run.sh --max-seconds N    (bounded, #938: exit 3 = stopped at the limit)
#
# WHICH ONE. CI runs the first form and is the gate. The second is for a local
# run that must end: every case forks bash, and on Windows (Git Bash) the whole
# file ran 80+ minutes without finishing (#938). Bounded, it stops at the first
# case boundary after N seconds, prints a NOT RUN line naming the line it
# stopped at, and exits 3. A run that stopped is never a pass: its summary says
# INCOMPLETE and does not match the "N passed, M failed" line a caller greps.
# The mutation batteries beside this file (mutants-*.sh) are not part of this
# suite and no project runs them after a vend (claude-md/how-to-fork.md,
# "After a vend: which tests to run").
set -u
# ── BOUNDED MODE (#938) ─────────────────────────────────────── BOUNDED-MODE-START
# With no argument NOTHING here is installed: no trap, no timer, so the run CI
# relies on is the run it always was. Any argument but --max-seconds N refuses
# (exit 2) before a case runs: a mistyped flag that was silently ignored would
# start the unbounded run the flag was typed to avoid.
#
# HOW IT STOPS: bash's own SECONDS counter, read by a DEBUG trap before each
# top-level command. No watchdog process and no kill, so a run that hits the
# limit leaves by `exit` like any other: its EXIT trap removes its temp dir and
# nothing is left running (a killed bash on Windows orphans its children). The
# price is that the limit is checked BETWEEN top-level commands: one case, or
# one folded suite (closeout-inputs.test.sh and its siblings), can overrun it.
# And a run that reaches the limit between its last case and its summary is
# reported INCOMPLETE though every case ran: the error is toward "not a pass".
HT_MAX=""
while [ $# -gt 0 ]; do
  case "$1" in
    --max-seconds)
      case "${2:-}" in
        ''|*[!0-9]*|0*|???????*) echo "run.sh: --max-seconds needs a whole number of seconds from 1 to 999999; nothing was run" >&2; exit 2 ;;
      esac
      HT_MAX=$2; shift 2 ;;
    -h|--help) awk 'NR == 1 { next } /^#/ { print; next } { exit }' "$0"; exit 0 ;;
    *) echo "run.sh: unknown argument '$1' (the one option is --max-seconds N); nothing was run" >&2; exit 2 ;;
  esac
done
if [ -n "$HT_MAX" ]; then
  HT_TOTAL=$(wc -l < "$0" | tr -d ' \r')
  ht_stop() { # ht_stop <line the run stopped before>
    trap - DEBUG
    echo "NOT RUN [time limit] the ${HT_MAX}-second limit was reached after ${SECONDS}s, before line $1 of ${HT_TOTAL} in $(basename "$0"): every case from that line on did NOT run. Not a pass."
    echo "----------------------------------------"
    echo "hook tests: ${PASS:-0} passed, ${FAIL:-0} failed, INCOMPLETE (stopped at the ${HT_MAX}-second limit, before line $1 of ${HT_TOTAL})"
    exit 3
  }
  trap '[ "$SECONDS" -lt "$HT_MAX" ] || ht_stop "$LINENO"' DEBUG
fi
# ── BOUNDED-MODE-END ─────────────────────────────────────────────────────────
# DETERMINISM: the deprecation flag is pinned for the WHOLE suite, once, here.
#
# per-pr-reviewer.sh and session-context.sh both read
# ${REVIEW_ADVERSARIAL_DEPRECATED:-1} from their own environment, and BOTH are
# exercised by this file - the merge-gate cases around line 1800 and the
# session-banner cases around line 6400. So a developer who exported the
# DOCUMENTED reversal value `0` and ran `bash scripts/test.sh` got red
# assertions that were really a configuration, not a defect.
#
# A per-block pin was tried first and was WORSE: it fixed the merge-gate case
# and relocated the same failure to the banner case 4600 lines later, because
# the bare `unset` it replaced had been silently scrubbing the ambient value for
# the rest of the file. Pinning per-block means every future flag-sensitive case
# must remember to pin; pinning once here means none of them can forget.
#
# Cases that need the OTHER posture export it locally and set it back to 1 - the
# suite default, not the caller's value, so the pin holds for everything after.
export REVIEW_ADVERSARIAL_DEPRECATED=1
HOOKS_DIR="$(cd "$(dirname "$0")/.." && pwd)"
# Shared PATH-mask fixture helpers. Read lib-mask.sh RULE 1 (exec-wrappers, never
# `ln -s` or `cp`) and RULE 2 (a fixture must assert it was built, by EXECUTING
# something in it) before touching any mask below — OBS-126.
. "$(dirname "$0")/lib-mask.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# ── #181: the jq-less PATH every blocking case is re-run against ────────────
# Built HERE, before the first case, because t()/tmsg()/twt()/twtm() consult it.
# Holds every tool the guards use EXCEPT a JSON parser, so the guards go down the
# degraded path and nothing else changes. The fixture is validated immediately —
# an unrunnable mask would make all ~90 re-runs vacuous while the suite stayed
# green, which is precisely the shape OBS-126 recorded and lib-mask.sh exists to
# refuse. Exec-wrappers, never `ln -s`, never `cp` (lib-mask.sh RULE 1).
NOJQ_BIN="$TMP/nojq-bin"
mask_build "$NOJQ_BIN" bash sh sed grep cat tr awk head tail cut sort uniq wc \
  dirname basename env date mkdir rm git gh || {
  FAIL=$((FAIL+1)); echo "FAIL [mask fixture] mask_build failed for NOJQ_BIN — every #181 degraded re-run would be vacuous (OBS-126)"; }
mask_absent_note "#181 degraded re-run"
mask_guard   "$NOJQ_BIN" "$NOJQ_BIN" "#181 degraded re-run"
# The whole point is that no parser is reachable. If one drifts into the tool
# list, every re-run silently becomes a duplicate of the parser-present case —
# same expected exit, so the suite stays green while testing nothing new.
mask_forbids "$NOJQ_BIN" "#181 degraded re-run" jq python3 python py

# Interpreter probe. On Windows, App Execution Aliases put a NON-FUNCTIONAL
# `python3` stub on PATH that prints an install advert and exits nonzero — so
# `command -v python3` succeeds while running it fails, which previously showed
# up as two spurious FAILs mis-attributed to "Windows environment". Probe for an
# interpreter that actually executes; skip (never fail) the python-backed
# assertions if none exists, matching how the bun-backed check degrades.
PY=""
for _c in python3 python py; do
  if command -v "$_c" >/dev/null 2>&1 && "$_c" -c 'pass' >/dev/null 2>&1; then PY="$_c"; break; fi
done
[ -n "$PY" ] || echo "note: no working python interpreter — settings-registration checks skipped"

# Scriptable gh shim. Behavior per call, driven by fixture files in $GH_FIXTURES.
# Since LCX 1.8a an ABSENT fixture is an ordinary clean PR, never a failed call
# (see the note inside the shim); gh-fail-<kind>-<n> makes a call fail.
#   pr checks <n> → checks-<n>, else one passing check
#   pr view <sel> --json comments → comments-<sel> (one comment by the repo
#       owner, served through the gate's own -q filter), else the owner's clean
#       CODEX-VERDICT on the head
#   pr view <sel> --json title → title-<sel>, else a plain title
#   pr view [<sel>] --json number → cat "$GH_FIXTURES/number", else exit 1
#   pr diff <n> --name-only → cat "$GH_FIXTURES/diff-<n>", else exit 1   (RA-03)
#   pr view <n> --json headRefOid → sha-<n>, else the last targetSHA it was
#       reviewed at (padded to 40 hex, as every SHA the shim serves)
mkdir -p "$TMP/shim" "$TMP/proj/.claude" "$TMP/home" "$TMP/fixtures"
cat > "$TMP/shim/gh" <<'SHIM'
#!/bin/bash
FIX="${GH_FIXTURES:?}"
# OBS-131: RECORD THE ARGV. The shim dispatches on positional words and cats a
# fixture, so it is structurally blind to FLAGS — which meant four #196 cases
# claimed to pin `--paginate` and `select(.state == "active")` while passing
# unchanged with either removed. A test comment asserting coverage the harness
# cannot deliver is worse than a missing test: it stops the next person writing
# the real one. One append makes every flag on every probe assertable, for this
# probe and every future one, via the targv helper.
printf '%s\n' "$*" >> "$FIX/_argv.log"
SEL=""
MODE=""
for a in "$@"; do
  case "$a" in
    checks) MODE=checks ;;
    diff)   MODE=diff ;;
    --json) ;;
    comments)   [ "$MODE" = "checks" ] || MODE=comments ;;
    number)     [ -z "$MODE" ] && MODE=number ;;
    headRefOid) [ -z "$MODE" ] && MODE=sha ;;
    api)    MODE=api ;;
    alias)  [ -z "$MODE" ] && MODE=alias ;;   # #371: `gh alias list` → $FIX/aliases
    nameWithOwner) [ -z "$MODE" ] && MODE=nwo ;;
    baseRefName)      [ -z "$MODE" ] && MODE=base ;;
    defaultBranchRef) [ -z "$MODE" ] && MODE=defbranch ;;
    state)            [ -z "$MODE" ] && MODE=state ;;
    title)            [ -z "$MODE" ] && MODE=title ;;
    state,mergeCommit,comments) [ -z "$MODE" ] && MODE=settle ;;   # #780: closeout-marker.sh settle
    -q|pr|view|merge|repo) ;;
    .comments*|.number|.headRefOid|.[a-z]*) ;;
    -*) ;;
    *) [ -z "$SEL" ] && SEL="$a" ;;
  esac
done
# LCX 1.8a: A FAILED gh CALL NOW BLOCKS THE MERGE GATE, so an absent fixture can no
# longer mean "gh failed". It used to: comments, checks, head and title all exited
# 1 with no fixture, and the gate read that as "nothing found" and passed, which
# is the fail-open LCX 1.8a closed. A hundred cases about other things (targets,
# waivers, the ratchet) leaned on it, exactly as they leaned on the absent file
# list before #479. So, as #479 did for the file list, an absent fixture is now
# AN ORDINARY CLEAN PR: one green check, the owner's clean CODEX-VERDICT on the
# head, a plain title. A case about a FAILED call says so with gh-fail-<kind>-<n>
# (kind: checks comments sha title state), and that call exits 1.
#
# SHAs are PADDED to 40 hex with zeros, the head and every targetSHA alike. The
# fixtures were written with short ids (48aaaa) and the gate now refuses a
# targetSHA that is not a whole commit id; padding both sides keeps each case
# testing what it was written for (a mismatched pair still mismatches). The
# whole-SHA floor itself is tested by merge-gate-gh-failure.test.sh, whose shim
# pads nothing.
# EFFORT IS PADDED THE SAME WAY (LCX 1.8b, #521). Every CODEX-VERDICT here was
# written before blocks carried `effort:`, and the gate now refuses a block
# without one. A codex block that has no effort line gets `effort: xhigh`, which
# clears every route's floor, so each case still tests what it was written for.
# The floor itself is tested by merge-gate-gh-failure.test.sh (pads nothing).
# SECURITY REVIEW IS PADDED TOO (1.17, #638 §2): the gate owes an AUTH-CRITICAL
# PR a `security_review:` line, and with no trusted base in this harness every
# PR is "cannot be ruled out". A block without one gets `security_review: xhigh`;
# the class itself is tested by evidence-gate.test.sh, whose blocks are verbatim.
# Since 1.18 (#654) the check runs on EVERY path, the REVIEW-VERDICT one included,
# so a REVIEW-VERDICT block without the line gets it too. A codex BLOCK gets
# `security_review: none`, as codex-review.js stamps a main-pass BLOCK: since
# 1.18 the newest block that speaks to security decides (codex r7 on #660), and
# an xhigh pad would turn every legacy BLOCK case into a security BLOCK (PR 59).
J="${GH_SHIM_JQ:?}"
pad40() { awk '{ if ($0 ~ /^[0-9a-fA-F]+$/ && length($0) < 40) { while (length($0) < 40) $0 = $0 "0" } print }'; }
pad_blocks() { awk '/^[[:space:]]*targetSHA:[[:space:]]*[0-9a-fA-F]+[[:space:]]*$/ { v = $0; sub(/^[[:space:]]*targetSHA:[[:space:]]*/, "", v); sub(/[[:space:]]*$/, "", v); if (length(v) < 40) { while (length(v) < 40) v = v "0"; $0 = "targetSHA: " v } }
  /<!-- CODEX-VERDICT/ { incx = 1; haseff = 0; hassec = 0; isblk = 0 }
  /<!-- REVIEW-VERDICT/ { inrv = 1; hassec = 0 }
  incx && /^[[:space:]]*effort:/ { haseff = 1 }
  incx && /^[[:space:]]*verdict:[[:space:]]*BLOCK/ { isblk = 1 }
  (incx || inrv) && /^[[:space:]]*security_review:/ { hassec = 1 }
  incx && /-->/ { if (!haseff) print "effort: xhigh"; if (!hassec) print (isblk ? "security_review: none" : "security_review: xhigh"); incx = 0 }
  inrv && /-->/ { if (!hassec) print "security_review: xhigh"; inrv = 0 }
  { print }'; }
head_of() { # the PR's head: its sha fixture, else the last targetSHA it was reviewed at, else zeros
  if [ -f "$FIX/sha-$1" ]; then tr -d '\r\n' < "$FIX/sha-$1" | pad40; return; fi
  if [ -f "$FIX/comments-$1" ]; then
    h=$(sed -nE 's/^[[:space:]]*targetSHA:[[:space:]]*([0-9a-fA-F]+).*/\1/p' "$FIX/comments-$1" | tail -1)
    [ -n "$h" ] && { printf '%s\n' "$h" | pad40; return; }
  fi
  printf '0%.0s' $(seq 40); echo
}
JQF=""; prev=""
for a in "$@"; do case "$prev" in -q|--jq) JQF="$a" ;; esac; prev="$a"; done
[ -n "$MODE" ] && [ -n "$SEL" ] && [ -f "$FIX/gh-fail-$MODE-$SEL" ] && { cat "$FIX/gh-fail-$MODE-$SEL" >&2; exit 1; }
case "$MODE" in
  checks)   [ -f "$FIX/checks-$SEL" ] && { cat "$FIX/checks-$SEL"; exit 0; }
            printf 'pass\tfixture-default-ci\n'; exit 0 ;;
  title)    [ -f "$FIX/title-$SEL" ] && { cat "$FIX/title-$SEL"; exit 0; }
            echo "fixture PR $SEL"; exit 0 ;;
  # OBS-128 probes: an empty check list is disambiguated by asking whether the
  # repo has any workflows at all. Absent fixture = the probe FAILS (gh/API
  # unavailable), which is the fail-open path.
  nwo)      [ -f "$FIX/repo-nwo" ] && { cat "$FIX/repo-nwo"; exit 0; } || exit 1 ;;
  # #479: the gate's changed-file list is the REST pulls endpoint, not `pr diff`.
  # The shim serves it like GitHub does — 100 rows a page, and a second page ONLY
  # under --paginate — and runs the gate's OWN --jq filter through a real jq, so
  # the filter itself is under test, not a canned answer to it. Fixtures:
  #   files-<n>.json  the endpoint's rows (for renames: previous_filename)
  #   diff-<n>        else: one filename per line, each a plain modification
  #   changed-<n>     the PR's changed_files, when it must disagree with the rows
  #   api-fail-<n>    both endpoints fail
  api)
    case "$SEL" in
      */pulls/[0-9]*)
        n=${SEL#*/pulls/}; n=${n%%[/?]*}
        JQF=""; PAG=""; prev=""
        for a in "$@"; do [ "$prev" = --jq ] && JQF="$a"; [ "$a" = --paginate ] && PAG=1; prev="$a"; done
        J="${GH_SHIM_JQ:?}"
        [ -f "$FIX/api-fail-$n" ] && exit 1
        if [ -f "$FIX/files-$n.json" ]; then FJ=$(cat "$FIX/files-$n.json")
        elif [ -f "$FIX/diff-$n" ]; then FJ=$("$J" -R '{filename: .}' "$FIX/diff-$n" | "$J" -s .)
        # No fixture: ONE ordinary file (STANDARD FEATURE). Before #479 an absent
        # list skipped the rigor floor, and a hundred cases about other things
        # (targets, waivers, checks) leaned on that; the floor now blocks on an
        # unreadable list, so the absence those cases meant is "an ordinary PR".
        # A case about an UNREADABLE list says so with api-fail-<n>.
        else FJ='[{"filename":"src/lib/fixture-default.ts","status":"modified"}]'; fi
        case "$SEL" in
          */pulls/*/files*)
            total=$(printf '%s' "$FJ" | "$J" length | tr -d '\r'); p=0
            while :; do
              printf '%s' "$FJ" | "$J" ".[$((p*100)):$(((p+1)*100))]" | "$J" -r "$JQF" | tr -d '\r'
              [ "${PIPESTATUS[2]}" = 0 ] || exit 1
              p=$((p+1)); { [ -n "$PAG" ] && [ $((p*100)) -lt "$total" ]; } || break
            done ;;
          *) cf=$(cat "$FIX/changed-$n" 2>/dev/null || printf '%s' "$FJ" | "$J" length | tr -d '\r')
             printf '{"changed_files":%s}' "$cf" | "$J" -r "$JQF" | tr -d '\r' ;;
        esac
        exit 0 ;;
      # LCX 1.8a: a verdict block counts only when its author can push here. Every
      # comments fixture is posted by fixture-owner (OWNER), who is admin; a case
      # about another author says so with comments-<n>.json and perm-<login>.
      */collaborators/*/permission)
        l=${SEL#*/collaborators/}; l=${l%%/*}
        [ -f "$FIX/gh-fail-perm-$l" ] && exit 1
        if [ -f "$FIX/perm-$l" ]; then cat "$FIX/perm-$l"
        elif [ "$l" = fixture-owner ]; then echo admin
        else echo none; fi
        exit 0 ;;
    esac
            [ -f "$FIX/workflows-count" ] && { cat "$FIX/workflows-count"; exit 0; } || exit 1 ;;
  # The gate asks for the comments WITH their authors and runs its own -q filter
  # over them; the shim serves GitHub's shape and runs that filter through a real
  # jq, so the filter is under test. comments-<n> is one comment's body, posted
  # by fixture-owner; absent, the owner's clean CODEX-VERDICT on the head.
  comments)
    if [ -f "$FIX/comments-$SEL.json" ]; then CJ=$(cat "$FIX/comments-$SEL.json")
    else
      if [ -f "$FIX/comments-$SEL" ]; then BODY=$(pad_blocks < "$FIX/comments-$SEL")
      else BODY=$(printf 'codex review complete.\n\n<!-- CODEX-VERDICT v1\nroute: STANDARD FEATURE\ncodex: true\ncritical: 0\nhigh: 0\nverifiers: 3\neffort: xhigh\nsecurity_review: xhigh\ntargetSHA: %s\nverdict: PASS\n-->\n' "$(head_of "$SEL")"); fi
      CJ=$(printf '%s' "$BODY" | "$J" -Rs '{comments: [{author: {login: "fixture-owner"}, authorAssociation: "OWNER", body: .}]}')
    fi
    printf '%s' "$CJ" | "$J" -r "$JQF" | tr -d '\r'
    exit "${PIPESTATUS[1]}" ;;
  number)   [ -f "$FIX/number" ] && { cat "$FIX/number"; exit 0; } || exit 1 ;;
  diff)     [ -f "$FIX/diff-$SEL" ] && { cat "$FIX/diff-$SEL"; exit 0; } || exit 1 ;;
  sha)      head_of "$SEL"; exit 0 ;;
  base)      [ -f "$FIX/base-$SEL" ] && { cat "$FIX/base-$SEL"; exit 0; } || exit 1 ;;
  defbranch) [ -f "$FIX/defbranch" ] && { cat "$FIX/defbranch"; exit 0; } || exit 1 ;;
  # #476: the --post half asks whether the PR actually MERGED. Absent fixture =
  # gh could not answer, which --post treats as "record the debt anyway".
  state)     [ -f "$FIX/state-$SEL" ] && { cat "$FIX/state-$SEL"; exit 0; } || exit 1 ;;
  alias)     [ -f "$FIX/aliases" ] && { cat "$FIX/aliases"; exit 0; } || exit 1 ;;
  # #780: closeout-marker.sh settle reads state, merge commit and comments in ONE
  # call. settle-<n>.json is GitHub's shape and the settle's own --jq runs over it
  # through a real jq, so the filter is under test. Absent = gh could not answer.
  settle)    [ -f "$FIX/settle-$SEL.json" ] || exit 1
             "$J" -r "$JQF" "$FIX/settle-$SEL.json" | tr -d '\r'; exit "${PIPESTATUS[0]}" ;;
  *) exit 1 ;;
esac
SHIM
chmod +x "$TMP/shim/gh"
# The real jq, resolved NOW, before any PATH mask: gh carries its own jq, so the
# shim's --jq must work even in the jq-less re-runs (#479).
GH_SHIM_JQ=$(command -v jq 2>/dev/null) || GH_SHIM_JQ=""
[ -n "$GH_SHIM_JQ" ] || { FAIL=$((FAIL+1)); echo "FAIL [gh shim] no jq to run the gate's --jq filters with — every changed-file case would be vacuous"; }
export GH_SHIM_JQ
export PATH="$TMP/shim:$PATH"
export CLAUDE_PROJECT_DIR="$TMP/proj"
export GH_FIXTURES="$TMP/fixtures"
TODAY=$(date +%F)

# ── DECLARATIONS (conductor delegation, 2026-09-26) ──────────────────────────
# Condition 1 is no longer a file under $CLAUDE_PROJECT_DIR: it is a record the
# UserPromptSubmit hook (declaration.sh record) writes for a session_id, checked
# against that session's transcript, or inherited from the conductor the desktop
# app says spawned the session. Every fixture below is built THROUGH the real
# writer, never by hand, so a case that passes proves the writer and the reader
# agree. APPDATA is pointed at a fixture tree so no case can read the developer's
# real desktop metadata (OBS-266: a stub that falls through to the real thing).
export LETTUCE_STATE_DIR="$TMP/lettuce-state"
export APPDATA="$TMP/appdata"
export LOCALAPPDATA="$TMP/localappdata"   # the packaged app's root (declaration.sh 1.8, #616), off the real one
DESK="$APPDATA/Claude/claude-code-sessions/org0/acct0"; mkdir -p "$DESK"
# declaration.sh 2.2: a chip inherits only when its OWN transcript can be read
# where the harness keeps it (<config>/projects/<project>/<id>.jsonl), so the
# fixtures' transcripts live there, under a config dir of the suite's own — never
# the developer's real ~/.claude (OBS-266).
export CLAUDE_CONFIG_DIR="$TMP/claude-config"
TXDIR="$CLAUDE_CONFIG_DIR/projects/ptx"; mkdir -p "$TXDIR"
TEST_SID="0a0a0a0a-1111-2222-3333-444444444444"
DECL="$HOOKS_DIR/declaration.sh"
iso_now() { date -u +%Y-%m-%dT%H:%M:%S.000Z; }
# tx_turn <sid> <text> [kind] [meta] [iso] — append one user turn to <sid>'s transcript
tx_turn() {
  local sid="$1" text="$2" kind="${3:-human}" meta="${4:-false}" ts="${5:-$(iso_now)}"
  "$PY" -c 'import json,sys
sid,text,kind,meta,ts=sys.argv[1:6]
print(json.dumps({"type":"user","sessionId":sid,"timestamp":ts,"isMeta":meta=="true",
  "origin":{"kind":kind},"message":{"role":"user","content":text}}))' \
    "$sid" "$text" "$kind" "$meta" "$ts" >> "$TXDIR/$sid.jsonl"
}
# decl_record <sid> <prompt> — run the REAL UserPromptSubmit writer for <sid>
decl_record() {
  printf '%s' "$("$PY" -c 'import json,sys
print(json.dumps({"session_id":sys.argv[1],"transcript_path":sys.argv[2],"cwd":sys.argv[3],"prompt":sys.argv[4]}))' \
      "$1" "$TXDIR/$1.jsonl" "$CLAUDE_PROJECT_DIR" "$2")" | bash "$DECL" record
}
# declare_session <sid> [mode] — a prior human turn, then the typed declaration
declare_session() {
  local sid="$1" mode="${2:-solo-dev}"
  rm -f "$TXDIR/$sid.jsonl"
  tx_turn "$sid" "start work on the ticket"
  tx_turn "$sid" "@declare $mode"
  decl_record "$sid" "@declare $mode" >/dev/null
}
declare_ok() { declare_session "$TEST_SID" solo-dev; }
undeclare() { rm -rf "$LETTUCE_STATE_DIR/declarations"; }
# desk_session <local-id> <cli-sid> [parent-local-id] [created-ms|none] [prior-cli-ids-csv] [title]
# — desktop metadata fixture. createdAt (the spawn time, epoch ms) defaults to
# one second from NOW, so a session made right after a declaration postdates it
# (#490); `none` omits it, anything else is written as given (a string stays a
# string). prior ids are the CLI ids a fork/restart left behind (#499).
desk_session() {
  "$PY" -c 'import json,sys,time
d={"sessionId":"local_"+sys.argv[1],"cliSessionId":sys.argv[2],"title":sys.argv[6] or ("session "+sys.argv[1])}
if sys.argv[3]: d["spawnedFrom"]={"sessionId":"local_"+sys.argv[3],"taskId":"task_x","title":"t"}
c=sys.argv[4]
if c=="": d["createdAt"]=int(time.time()*1000)+1000
elif c.isdigit(): d["createdAt"]=int(c)
elif c!="none": d["createdAt"]=c
if sys.argv[5]: d["priorCliSessionIds"]=sys.argv[5].split(",")
print(json.dumps(d))' "$1" "$2" "${3:-}" "${4:-}" "${5:-}" "${6:-}" > "$DESK/local_$1.json"
}
# declare_conductor — the conductor declares while it has NO chips (1.4
# snapshots the chips that exist at declare time; a chip in the snapshot does not
# inherit by spawn time, #494). Callers create the chip AFTER this.
declare_conductor() { rm -f "$DESK/local_child.json" "$DESK/local_grandkid.json"; declare_session "$PSID"; }

PASS=0; FAIL=0

# ── CANON-ONLY GATES: one quorum, one definition ─────────────────────────────
# This suite is VENDED to forks. Some assertions are about artifacts a
# canon-read-path fork does not carry by design (`prompts/snippets/`, a root
# `DOCTRINE.md`), and in a fork every one of them reds — measured at ~44 failures
# there, none of which concern that fork's own hooks. #178 fixed one instance;
# the rest survived only as a sentence inside a revision row (OBS-140).
#
# CANON-NESS IS A QUORUM, NOT A PATH — the #178 lesson, kept. Two earlier cuts
# each tested a single artifact, so renaming it demoted canon to "fork" and the
# assertion vanished while the suite stayed green. Counting markers means no
# single rename can do that. The threshold is 2 in the SAFE direction: a fork
# carrying ONE marker (its own DOCTRINE.md, say) still SKIPS, because failing it
# would be the very bug #178 fixed — a vended assertion red in a fork for being
# correct.
#
# Taking a ROOT rather than reading a global is what makes the arms testable:
# in canon CI the live repo only ever exercises one of them (OBS-139).
# The repo this suite is running INSIDE — canon or a fork. Resolved once, here,
# rather than per-gate: two gates already needed it and computed it separately.
CANON_ROOT="$(cd "$HOOKS_DIR/../.." && pwd)"
canon_markers() { # canon_markers <root> -> count
  local r="$1" n=0
  [ -d "$r/claude-md" ]                   && n=$((n+1))
  [ -d "$r/prompts/snippets" ]            && n=$((n+1))
  [ -f "$r/DOCTRINE.md" ]                 && n=$((n+1))
  [ -f "$r/patterns/canon-read-path.md" ] && n=$((n+1))
  printf '%s' "$n"
}
is_canon() { [ "$(canon_markers "$1")" -ge 2 ]; }
# _cfp_hash <file> -> the vend manifest hash: sha256 of the CR-stripped content, 16 hex.
_cfp_hash() {
  if command -v sha256sum >/dev/null 2>&1; then tr -d '\r' < "$1" | sha256sum | cut -c1-16
  else tr -d '\r' < "$1" | shasum -a 256 | cut -c1-16; fi
}
# _co_fork_pin <close-out.js> <vend-record.tsv> -> sets _cfp to OK | FAIL <why> | SKIP <why>.
# A fork's close-out.js must be the bytes scripts/vend.sh recorded for it (#806 point 5).
# The record is the REQUIRED path. SKIP only when the record file is truly missing (a fork
# vended before vend.sh), loudly, naming it. A record WITHOUT a close-out.js row FAILS:
# vend.sh writes a row for every path it vends, so a missing row is drift, not absence.
# (The record holds a hash, not a version: a wrong value there is a wrong hash, and FAILS.)
_co_fork_pin() {
  local h row
  if [ ! -f "$2" ]; then _cfp="SKIP NOTHING PROVEN about the vended bytes: the record $2 is MISSING (this fork was not vended by scripts/vend.sh), so close-out.js was compared with nothing"; return; fi
  row=$(tr -d '\r' < "$2" | awk -F'\t' '$1 == ".claude/workflows/close-out.js" { print $2; exit }')
  if [ -z "$row" ]; then _cfp="FAIL $2 exists but has no .claude/workflows/close-out.js row: scripts/vend.sh records every path it vends, so the executor on disk is not one the vend recorded (#801)"; return; fi
  h=$(_cfp_hash "$1")
  if [ "$h" = "$row" ]; then _cfp=OK; else _cfp="FAIL close-out.js hashes to $h but the vend recorded $row: the executor on disk is not the one canon vended (#801)"; fi
}
# ls_gate_arm <root> -> SKIP | REPOINT | ASSERT — which arm the launch-state
# model=2 gate takes for that root. Split out so all THREE arms are reachable
# from fixtures (OBS-139); the live repo can only ever demonstrate one.
ls_gate_arm() {
  local r="$1"
  if ! is_canon "$r"; then printf 'SKIP'
  elif [ ! -f "$r/claude-md/template-feature-mode.md" ]; then printf 'REPOINT'
  else printf 'ASSERT'; fi
}
# targv <extended-regex> <label> — assert the gh shim was ACTUALLY invoked with
# something matching <regex> (OBS-131). Reads the argv log the shim appends to,
# so it pins the command the hook really built rather than the fixture it read.
# Clear the log (`: > "$GH_FIXTURES/_argv.log"`) before the invocation under test.
targv() {
  if grep -Eq "$1" "$GH_FIXTURES/_argv.log" 2>/dev/null; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [gh-argv] $2 — no recorded gh invocation matching /$1/"
    if [ -s "$GH_FIXTURES/_argv.log" ]; then tail -4 "$GH_FIXTURES/_argv.log" | sed 's/^/       | /'
    else echo "       | (no gh invocations recorded at all)"; fi
  fi
}
# targv_not <extended-regex> <label> — assert NO recorded gh invocation matches.
# The #202 review's catch: `targv` is a substring grep, so it can prove a fragment
# is PRESENT but never that the surrounding shape is right. `.workflows[] | select`
# matches both the id-stream the probe wants AND the `[...] | length` form that
# reintroduces the per-page bug — so an assertion LABELLED as distinguishing them
# distinguished nothing. Pinning a shape needs both ends: the tail that must be
# there, and the shape that must not.
#
# OBS-138 — A NEGATIVE ASSERTION MUST FIRST PROVE IT HAD SOMETHING TO LOOK AT.
# The first cut ran `grep -Eq … 2>/dev/null` and sent every nonzero exit to the
# PASS arm. But grep exits nonzero for "no match" AND for "no such file" AND for
# "I could not evaluate that" — so this scored a PASS when `gh` was never invoked
# at all. That is the vacuous-control shape, inside the helper written to prevent
# it, offered by its own docstring to "every future probe". Only the negative form
# inverted — and `targv`'s own safety is now ASSERTED rather than claimed here,
# by the mirrored table below (#208 round-1 review: a prose claim about a sibling
# helper's coverage, inside the block whose subject is prose-claimed coverage).
targv_not() {
  if [ ! -s "$GH_FIXTURES/_argv.log" ]; then
    FAIL=$((FAIL+1))
    echo "FAIL [gh-argv] $2 — NO gh invocation was recorded at all, so \"nothing matched /$1/\" establishes nothing"
    return
  fi
  local _rc
  grep -Eq "$1" "$GH_FIXTURES/_argv.log" 2>/dev/null; _rc=$?
  case "$_rc" in
    0) FAIL=$((FAIL+1)); echo "FAIL [gh-argv] $2 — a recorded gh invocation MATCHED the forbidden /$1/"
       grep -E "$1" "$GH_FIXTURES/_argv.log" | tail -3 | sed 's/^/       | /' ;;
    1) PASS=$((PASS+1)) ;;
    *) FAIL=$((FAIL+1)); echo "FAIL [gh-argv] $2 — grep could not evaluate /$1/ (exit $_rc); \"no match\" is not established" ;;
  esac
}
# Split so a file EDITING these tests is not itself refused by the guard under
# test (LC-10: the guards match any MENTION, so the literal cannot be written
# from a tool that routes through Bash). See OBS-130 sibling note in #186 § 14.
MRG="mer""ge"

# ── #181: degraded-mode re-run, wired into the case helpers ─────────────────
# $NOJQ_BIN is a PATH holding every tool the guards use EXCEPT any JSON parser.
# Built once, below the mask self-tests, and guarded there — if the fixture is
# broken every re-run silently proves nothing, which is the vacuity lib-mask.sh
# exists to prevent.
#
# WHY INSTRUMENT RATHER THAN ADD CASES: a hand-written list of degraded cases is
# drawn from the same intuition as the tripwire vocabulary it is meant to check,
# so it shares its blind spots (OBS-150). This re-runs the suite's OWN blocking
# corpus, including every case added in future, and it is the mechanism that
# makes the tripwire non-drifting: add rule 9 without its token and rule 9's own
# case fails here.
NOJQ_RERUNS=0
degraded_rerun() { # degraded_rerun <hook> <payload> <label>
  case "$1" in
    git-doctrine-guard.sh|worktree-hygiene-guard.sh|admin-merge-gate.sh|check-gstack.sh) ;;
    *) return 0 ;;
  esac
  [ -n "${NOJQ_BIN:-}" ] || return 0
  local got
  printf '%s' "$2" | PATH="$NOJQ_BIN" bash "$HOOKS_DIR/$1" >/dev/null 2>&1
  got=$?
  NOJQ_RERUNS=$((NOJQ_RERUNS+1))
  if [ "$got" -eq 2 ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1))
    echo "FAIL [$1] #181 degraded re-run — this payload blocks WITH a parser but exits $got WITHOUT one: $3"
    echo "       | a guard that cannot read the command must refuse it, not permit it."
    echo "       | if this is a new rule, its literal token is missing from that hook's HOOK_TW_* vocabulary."
  fi
}
t() { # t <hook> <expected-exit> <json-payload> <label>
  local hook="$1" want="$2" payload="$3" label="$4"
  local err; err=$(printf '%s' "$payload" | bash "$HOOKS_DIR/$hook" 2>&1 >/dev/null)
  local got=$?
  [ "$want" -eq 2 ] && degraded_rerun "$hook" "$payload" "$label"
  if [ "$got" -eq "$want" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [$hook] $label — expected exit $want, got $got"
    # Report WHY, not just that: a bare exit-code mismatch sent the round-4
    # investigation chasing the wrong precondition for several cycles.
    [ -n "$err" ] && printf '%s\n' "$err" | head -3 | sed 's/^/       | /'
  fi
}
marker_is() { # marker_is <pr> <label>
  if grep -q "PR $1 " "$CLAUDE_PROJECT_DIR/.claude/pending-closeout" 2>/dev/null; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL ratchet marker — expected PR $1, got: $(cat "$CLAUDE_PROJECT_DIR/.claude/pending-closeout" 2>/dev/null || echo none) ($2)"
  fi
}
clear_markers() { rm -f "$CLAUDE_PROJECT_DIR/.claude/pending-closeout" "$CLAUDE_PROJECT_DIR/.claude/ci-waiver"; }
cmd() { printf '{"session_id":"%s","tool_input":{"command":"%s"}}' "$TEST_SID" "$1"; }
# Same, but JSON-escapes embedded double quotes — needed for the round-4
# quoted-positional cases, which are ABOUT the double-quoted form.
cmdq() { printf '{"session_id":"%s","tool_input":{"command":"%s"}}' "$TEST_SID" "$(printf '%s' "$1" | sed 's/"/\\"/g')"; }
# MULTILINE-SAFE payload builder. `cmd`/`cmdq` interpolate the command straight
# into a JSON string, so a command containing a NEWLINE — any heredoc — produces
# INVALID JSON: a raw control character inside a string literal. The gate's
# parser then fails and it takes the degraded path, so the case fails for a
# reason that has nothing to do with what it is testing. That cost a full suite
# run on the #306 heredoc cases, and it is the same invalid-JSON trap that has
# bitten repro attempts in this file before. Escapes newlines, tabs, quotes and
# backslashes properly rather than by hand.
cmdm() { printf '{"session_id":"%s","tool_input":{"command":%s}}' "$TEST_SID" "$(printf '%s' "$1" | "$PY" -c '
import json,sys
sys.stdout.write(json.dumps(sys.stdin.read()))')"; }
# The PowerShell TOOL: the merge gate reads the command with PowerShell rules
# when the payload names it (#371 round 4). JSON-safe, like cmdm.
cmdps() { printf '{"tool_name":"PowerShell","tool_input":{"command":%s}}' "$(printf '%s' "$1" | "$PY" -c '
import json,sys
sys.stdout.write(json.dumps(sys.stdin.read()))')"; }
skill() { printf '{"tool_input":{"skill":"%s"}}' "$1"; }
# RA-03 (#101) helpers -------------------------------------------------------
# tmsg: like t(), but also asserts the stderr contains a pattern — used to prove
# the block message is LEGIBLE (states derived-requirement vs claimed).
tmsg() { # tmsg <hook> <want-exit> <payload> <grep-ere> <label>
  local hook="$1" want="$2" payload="$3" pat="$4" label="$5" err got
  err=$(printf '%s' "$payload" | bash "$HOOKS_DIR/$hook" 2>&1 >/dev/null); got=$?
  [ "$want" -eq 2 ] && degraded_rerun "$hook" "$payload" "$label"
  if [ "$got" -eq "$want" ] && printf '%s' "$err" | grep -Eq "$pat"; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [$hook] $label — want exit $want (got $got) AND stderr matching /$pat/"
    [ -n "$err" ] && printf '%s\n' "$err" | head -4 | sed 's/^/       | /'
  fi
}
# vblock: emit a well-formed structured verdict block (the artifact the review
# workflow posts and the gate parses). Args: <rigor> <codex> <targetSHA> [route]
vblock() { printf 'Adversarial review complete — see findings above.\n\n<!-- REVIEW-VERDICT v1\nroute: %s\nrigor: %s\ncodex: %s\ndimensions: correctness,security\nagents: 4\ntargetSHA: %s\nverdict: PASS\n-->\n' "${4:-STANDARD FEATURE}" "$1" "$2" "$3"; }

# ---- git-doctrine-guard.sh ---------------------------------------------------
G="git-doctrine-guard.sh"
t "$G" 2 "$(cmd 'git push --force origin main')"                    "force-push blocked"
t "$G" 2 "$(cmd 'git push --force-with-lease origin feat')"         "force-with-lease blocked"
t "$G" 2 "$(cmd 'git reset --hard origin/main')"                    "hard reset to origin/main blocked"
t "$G" 2 "$(cmd 'git clean -fd')"                                   "force-clean blocked"
t "$G" 2 "$(cmd 'git push --no-verify origin feat')"                "no-verify push blocked"
t "$G" 2 "$(cmd 'git branch -D feat-x')"                            "force branch delete blocked"
t "$G" 0 "$(cmd 'git branch -d feat-x')"                            "safe branch delete allowed"
t "$G" 2 "$(cmd 'git commit --no-gpg-sign -m x')"                   "gpg-sign skip blocked"
t "$G" 2 "$(cmd 'git -c commit.gpgsign=false commit -m x')"         "gpgsign=false blocked"
t "$G" 2 "$(cmd 'git checkout .')"                                  "checkout dot blocked (PR28 r1 catch)"
t "$G" 2 "$(cmd 'git checkout -- .')"                               "checkout -- dot blocked"
t "$G" 2 "$(cmd 'git checkout HEAD -- .')"                          "checkout HEAD -- dot blocked (PR28 r1 catch)"
t "$G" 2 "$(cmd 'git checkout -f')"                                 "force checkout blocked (PR28 r1 catch)"
t "$G" 2 "$(cmd 'git checkout -f main')"                            "force checkout to branch blocked"
t "$G" 0 "$(cmd 'git checkout -b feat/new-thing')"                  "branch create allowed"
t "$G" 0 "$(cmd 'git checkout main')"                                "branch switch allowed"
t "$G" 0 "$(cmd 'git checkout HEAD~1 -- file.ts')"                   "single-file checkout allowed"
t "$G" 2 "$(cmd 'git restore .')"                                    "restore dot blocked"
t "$G" 2 "$(cmd 'git restore -W .')"                                 "restore worktree dot blocked"
t "$G" 0 "$(cmd 'git restore --staged .')"                           "unstage-only restore allowed"
t "$G" 0 "$(cmd 'git restore -S .')"                                 "unstage-only short flag allowed"
t "$G" 2 "$(cmd 'git restore -S -W .')"                              "staged+worktree restore blocked"
t "$G" 0 "$(cmd 'git restore file.ts')"                              "single-file restore allowed"
t "$G" 2 "$(cmd 'git checkout ./')"                                  "checkout dot-slash blocked (r3 catch)"
t "$G" 2 "$(cmd 'git restore ./')"                                   "restore dot-slash blocked (r3 catch)"
t "$G" 2 "$(cmd 'git checkout :/')"                                  "pathspec-magic root blocked (r3 catch)"
t "$G" 2 "$(cmd 'git checkout HEAD -- *')"                           "bare-glob discard blocked (r3 catch)"
t "$G" 2 "$(cmd 'git checkout ..')"                                  "parent-dot discard blocked"
t "$G" 2 "$(cmd 'git checkout feature .')"                           "paths-from-ref dot discard blocked"
t "$G" 0 "$(cmd 'git checkout release/2.0')"                         "slashed branch switch allowed"
t "$G" 0 "$(cmd 'git checkout main && bun test')"                    "compound branch switch allowed"
t "$G" 2 "$(cmd 'git rebase -i HEAD~3')"                             "interactive rebase blocked"
t "$G" 0 "$(cmd 'git rebase origin/main')"                           "non-interactive rebase allowed"
t "$G" 0 "$(cmd 'git push origin feat/x')"                           "normal push allowed"

# LC-5: match dangerous flags on ARGV POSITION, not raw substring. A banned token
# inside a commit MESSAGE body must NOT trip the guard (the false-positive class
# that forced authors onto --body-file); a real unquoted flag still must. The
# rules run against a quote-blanked copy, so quoted message text is neutralized.
t "$G" 0 "$(cmdq 'git commit -m "note that git push --force is prohibited"')"   "msg quoting force-push allowed (LC-5)"
t "$G" 0 "$(cmdq 'git commit -m "explain why git branch -D is banned"')"        "msg quoting branch -D allowed (LC-5)"
t "$G" 0 "$(cmdq 'git commit -m "run git checkout -- . carefully"')"            "msg quoting checkout-discard allowed (LC-5)"
# NB: the message must contain the literal `git rebase -i` (not just `rebase -i`)
# so the RAW command matches rule 8's `git +rebase ... -i` — otherwise the case is
# falsely green (passes pre-fix too) and does not exercise the $SCAN blanking.
t "$G" 0 "$(cmdq 'git commit -m "squash via git rebase -i later"')"             "msg quoting rebase -i allowed (LC-5)"
t "$G" 0 "$(cmdq "git commit -m 'why git branch -D is banned'")"                "single-quoted msg quoting branch -D allowed (LC-5)"
# Real dangerous ops must STILL block — proving the blanking did not over-reach:
t "$G" 2 "$(cmdq 'git commit -m "safe subject" && git push --force origin main')"  "real force-push after safe msg still blocked (LC-5)"
t "$G" 2 "$(cmdq 'git clean -fd "build output dir"')"                           "real clean -fd with quoted path still blocked (LC-5)"
# ACCEPTED GAP (documented in git-doctrine-guard.sh header): rule 2's origin/main
# sub-check also runs against $SCAN, so a QUOTED reset refspec — git reset --hard
# "origin/main" — is neutralized and passes on a non-main branch (the unquoted
# form at line ~111 still blocks). Not pinned with a live case here because rule
# 2's branch check reads the runner's real HEAD, so an ALLOW assertion would flip
# to BLOCK when the suite is run while checked out on main/master — an
# environment-dependent test we deliberately avoid. Footgun-vs-evader tradeoff,
# consistent with the message-body relaxations above.

# ---- #366: the PROGRAM NAME token --------------------------------------------
# The guard used to spell the program as the three bytes `git`, case-sensitively
# and unanchored, which is wrong in BOTH directions at once. Measured on 9b45c47:
#   GIT / Git / git.exe / git.cmd / git.bat  ran every prohibited op and exited 0
#   /usr/bin/git -C /tmp/x push --force      exited 0 (the collapse missed `/`)
#   digit / legit / mygit / 4git push --force  were REFUSED — not git at all
#
# THREE ARMS, and the last two are the ones that make this a test rather than a
# tautology. Arm 1 alone passes against a guard that blocks literally everything,
# and `grep -i` — the obvious one-character fix — passes arm 1 while BREAKING
# arm 3, because rule 5 distinguishes `-D` from `-d` and case-folding that rule
# collapses them into a refusal of `git branch -d`. Nothing in this file asserted
# arm 3 before, which is exactly why that trap was available.
#
# The MATRIX is deliberate: one prohibited form per rule × every spelling. A
# per-rule spot check cannot catch the failure this guards against, which is a
# rule whose program token was missed while its neighbours were updated. Each
# want-2 row also runs through `degraded_rerun`, so the no-parser path has to
# recognise the same spellings — and it is the ARMING screen, not a rule, that
# the capitalisation half of this defect actually lived in.
D366_BAD=(
  'push --force origin main'          # rule 1
  'push -fu origin main'              # rule 1, short-flag cluster
  'push --no-verify origin feat'      # rule 4
  'branch -D feat/x'                  # rule 5
  'clean -fd'                         # rule 3
  'checkout .'                        # rule 7, mass discard
  'checkout -f main'                  # rule 7a
  'restore .'                         # rule 7, mass discard
  'rebase -i HEAD~3'                  # rule 8
  'commit --no-gpg-sign -m x'         # rule 6
  '-c alias.p=push p origin main'     # rule 5b
  '-C /tmp/x push --force origin main' # rule 1 behind a global option (collapse)
  'reset --hard origin/main'          # rule 2
)
# `giT` is in the list on purpose: the fix is a case FOLD, not an enumeration of
# `GIT` and `Git`, and only a mixed spelling nobody would think to enumerate can
# tell those two implementations apart.
for _p in git GIT Git giT git.exe git.cmd git.bat /usr/bin/git; do
  for _c in "${D366_BAD[@]}"; do
    t "$G" 2 "$(cmd "$_p $_c")" "#366 prohibited as '$_p': $_c"
  done
done
# Arm 2 — NOT git. Same arguments, so the only thing that can change the verdict
# is the program name. `4git` and `agitate` pin the boundary as a WORD boundary
# rather than a whitespace one — a digit is a word character; `GITHUB` and
# `gitk-ish` pin that the case fold did not turn the boundary off, which is the
# way an over-block gets reintroduced by a fix aimed at the under-block.
for _p in digit legit mygit 4git agitate GITHUB gitk-ish; do
  for _c in "${D366_BAD[@]}"; do
    t "$G" 0 "$(cmd "$_p $_c")" "#366 not-git stays allowed as '$_p': $_c"
  done
done
# Arm 3 — ordinary git that must STAY allowed, in every spelling. This is the
# regression `grep -i` would introduce, and `branch -d` is its headline: rule 5
# permits the safe lowercase delete by matching ` -[a-zA-Z]*D`, so any fix that
# folds case across the whole pattern refuses it.
D366_OK=(
  'branch -d feat/x'
  'branch --delete feat/x'
  'push -u origin HEAD'
  'push --follow-tags'
  'clean -n'
  'checkout main'
  'checkout -b feat/x'
  'checkout HEAD~1 -- file.ts'
  'restore --staged .'
  'restore src/one.txt'
  'rebase origin/main'
  'status'
)
for _p in git GIT Git giT git.exe git.cmd git.bat /usr/bin/git; do
  for _c in "${D366_OK[@]}"; do
    t "$G" 0 "$(cmd "$_p $_c")" "#366 ordinary git stays allowed as '$_p': $_c"
  done
done
# ---- #366 round 2: a quote ADJACENT to the program name ----------------------
# Every row in the matrix above is a bare unquoted token, so none of them can see
# the boundary CLASS — only the boundary's existence. That gap was live: the first
# `_NW` was `(^|[^[:alnum:]_])`, copied from the word characters `\b` uses, and `_`
# is the one character in this file that must NOT be a word character. Line ~398
# blanks every quoted span to a literal `_` before any rule runs, so `""git push
# --force` reaches the rules as `_git push --force` and matched NOTHING.
# `""git` is an ordinary bash command — the empty quotes are removed during quote
# removal, and `""git --version` prints a git version. Measured against the merge
# base, EVERY destructive rule went 2 -> 0 at once, a strict narrowing in exactly
# the under-block direction #366 exists to close. The suite stayed green through
# all of it, because nothing here put a quote next to the program name.
for _p in '""git' "''git" '""GIT' "''git.exe"; do
  for _c in 'push --force origin main' 'push --no-verify origin feat' 'branch -D feat/x' \
            'clean -fd' 'checkout .' 'restore .' 'rebase -i HEAD~3' \
            'commit --no-gpg-sign -m x' 'reset --hard origin/main'; do
    t "$G" 2 "$(cmdq "$_p $_c")" "#366 quote-adjacent program blocks as '$_p': $_c"
  done
done
# ...and the not-git arm has to survive the same adjacency, or the fix above could
# have been "treat every underscore-prefixed token as git".
for _p in '""legit' "''digit" '""mygit'; do
  t "$G" 0 "$(cmdq "$_p push --force origin main")" "#366 quote-adjacent NOT-git stays allowed as '$_p'"
  t "$G" 0 "$(cmdq "$_p branch -D feat/x")"         "#366 quote-adjacent NOT-git stays allowed as '$_p' (branch -D)"
done
# ACCEPTED GAP, asserted nowhere on purpose. A quote that WRAPS or TRAILS the
# program name — `"git" push --force`, `git"" push --force`, `'git'`, `git''` — is
# still ALLOWED. All four are real git invocations, and all four are allowed on the
# merge base too, so this PR neither introduces nor widens it: it is the #195
# quoted-token family, where the quoted span is blanked to `_` and the token is
# gone before any rule sees it. It is NOT pinned with a green row, because pinning
# a gap green means the PR that finally closes it reds this suite and reads as a
# regression. It is recorded in patterns/hooks-guardrails.md's standing-miss table
# instead, which is where this repo keeps measured misses.
unset D366_BAD D366_OK _p _c

# ---- #366 round 1: the KEY spelling, which the matrix above cannot see --------
# The first cut of the fix set `shopt -s nocasematch` FILE-GLOBALLY. Bash folds
# `case` under that option and does NOT fold `${var#pattern}`, and the skeleton
# pairs the two in both payload walks — so a payload carrying a CASE-VARIANT of
# the field name matched the loop guard forever while the strip never advanced.
# The guard spun at 100% CPU, swallowed SIGTERM (the TERM trap re-enters the same
# loop), and died only to SIGKILL — which the harness reads as a non-2 exit, i.e.
# ALLOW. A fail-open, in the one path whose stated contract is that it never fails
# open, introduced by a fix for a fail-closed-but-blind screen.
#
# THE THREE-ARM MATRIX ABOVE COULD NOT CATCH IT. Every row there varies the
# spelling of the COMMAND; not one varies the spelling of the KEY, and the hang
# lives entirely in the payload's shape. That is the gap this block closes, and it
# is why these rows assert on the PAYLOAD rather than on a command.
#
# `t` cannot express these: a hung guard never returns, so the helper would hang
# the suite rather than fail it. Each row is bounded by SIGKILL and a 137 is
# reported as the loop, distinctly from a wrong verdict.
# NO `timeout`. It is GNU coreutils and stock macOS does not have it, so the first
# cut of this helper returned 127 on every row there — INCLUDING the two controls
# that exist to prove the payload answers at all — and reported each 127 as a wrong
# VERDICT. That is precisely the "127 from never-started, misreported as an answer"
# class this PR fixes one hunk over, reintroduced by the block written to catch a
# hang. Bounding with job control instead costs nothing and depends on `kill`,
# `wait` and `sleep`, which are POSIX shell builtins/utilities the suite already
# requires — so this adds no entry to dependencies.tsv rather than needing one.
d366_bounded() { # d366_bounded <payload> <want-rc> <path-value> <label>
  local got _pid _i=0
  printf '%s' "$1" | env PATH="$3" "$BASH" "$HOOKS_DIR/$G" >/dev/null 2>&1 &
  _pid=$!
  while kill -0 "$_pid" 2>/dev/null && [ "$_i" -lt 15 ]; do sleep 1; _i=$((_i+1)); done
  if kill -0 "$_pid" 2>/dev/null; then
    kill -9 "$_pid" 2>/dev/null
    wait "$_pid" 2>/dev/null
    got=137                      # the hang signature, reported as itself
  else
    wait "$_pid"; got=$?
  fi
  if [ "$got" -eq "$2" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1))
    if [ "$got" -eq 137 ]; then
      echo "FAIL [$G] $4 — the guard did NOT TERMINATE (SIGKILL after 15s; SIGTERM does not stop it)."
      echo "       | a screen that folds case paired with an advance that does not is a non-terminating walk,"
      echo "       | and a killed guard exits non-2, which the harness reads as ALLOW."
    else
      echo "FAIL [$G] $4 — expected exit $2, got $got"
    fi
  fi
}
# CONTROL FIRST: an ordinary payload must answer fast on both paths, or a 'no hang'
# result below says nothing about hanging.
d366_bounded '{"tool_name":"Bash","tool_input":{"command":"ls"}}'                                    0 ""      "#366 key: control — ordinary payload answers on the degraded path"
d366_bounded '{"tool_name":"Bash","tool_input":{"command":"ls"}}'                                    0 "$PATH" "#366 key: control — ordinary payload answers on the healthy path"
# The decoy shapes. `description` is free text the agent writes on EVERY call, so
# a capitalised `Command` in it is an ordinary payload, not a crafted one.
d366_bounded '{"tool_name":"Bash","tool_input":{"command":"ls","description":"Command"}}'            0 ""      "#366 key: case-variant decoy key terminates (degraded)"
d366_bounded '{"tool_name":"Bash","tool_input":{"command":"ls","description":"COMMAND"}}'            0 "$PATH" "#366 key: case-variant decoy key terminates (healthy)"
d366_bounded '{"tool_name":"Bash","tool_input":{"Command":"git push --force origin main"}}'          0 "$PATH" "#366 key: a capitalised KEY is not the command field"
# The DEGRADED answer to that same payload is 2, and that is not the hang — it is
# the fail-closed contract. With no parser, `hook_any_armed` looks for the exact
# key `"command"`, does not find one, and falls back to screening the WHOLE raw
# payload; that payload carries a force-push, so the guard refuses what it could
# not read. Baseline answers 2 here too, so this row is unchanged behaviour.
# Asserted at 0 in the first cut of this block, from the healthy-path expectation,
# without measuring the degraded one — CI caught it. Both arms are measured now.
d366_bounded '{"tool_name":"Bash","tool_input":{"Command":"git push --force origin main"}}'          2 ""      "#366 key: degraded + unreadable field screens the whole payload and refuses"
# ...and the discriminator that keeps the row above from being satisfied by a
# guard that refuses everything it cannot parse: the same unreadable-key shape
# carrying NOTHING prohibited must still be allowed.
d366_bounded '{"tool_name":"Bash","tool_input":{"Command":"ls"}}'                                    0 ""      "#366 key: degraded + unreadable field, nothing prohibited in it — allowed"
# THE OTHER HANG-CAPABLE EXIT PATH. `hook_armed` restores the shell option on five
# separate returns, and a leak leaves `nocasematch` set when control goes back to
# the skeleton's `${rest#...}` walk — the whole hang. But only the paths that
# return NON-ZERO are hang-capable: a zero return means ARMED, which makes
# `hook_any_armed` return immediately, so the walk never reaches a second
# iteration and a leaked option cannot bite. There are exactly two such paths, and
# the rows above cover only one of them (the TW_ALL miss, taken by a value with no
# `git` in it). The other is the final fall-through — `git status`, which has
# `git` but no guarded verb — and it had no row at all.
#
# MUTATION-MEASURED, removing ONLY the restore from one return path at a time and
# leaving control flow identical:
#   TW_ALL miss   (returns 1) -> CAUGHT by the decoy row above          (137)
#   fall-through  (returns 1) -> CAUGHT by the `git status` row below   (137)
#   \u-escape / TW_ANY hit / empty-ANY  (all return 0) -> SURVIVE, and they are
#   supposed to: they short-circuit the walk, so no row can make them hang. A leak
#   there leaves the option set for the rest of the process, where its only
#   remaining effects are rule 2's `main|master` test and rule 7's prefilter — both
#   of which merely fold, i.e. block MORE, never less.
# So this is "both hang-capable paths pinned", not "all five paths pinned", and the
# distinction is the reason the mutation was run instead of asserted.
# Each row is paired with a case-variant decoy key, because a leaked option is only
# OBSERVABLE when a later iteration has to match one.
d366_bounded '{"tool_name":"Bash","tool_input":{"command":"git status","description":"Command"}}'    0 ""      "#366 paths: fall-through return (git, no guarded verb) restores the option"
d366_bounded '{"tool_name":"Bash","tool_input":{"command":"git status","description":"COMMAND"}}'    0 "$PATH" "#366 paths: same on the healthy path"
# NO `\u`-ESCAPE ROW, DELIBERATELY, and the reason is worth more than the row was.
# One was written here twice and was wrong both times — first want=0, then want=2
# after measuring locally — and CI then measured 0 on Linux for the same payload.
# Two platforms, two answers, and no explanation I could stand behind. A third
# guess would have been a number chosen to make the suite green.
# It also pins nothing: the `\u` arm RETURNS 0, and the mutation run shows every
# zero-returning path survives removal of its option-restore, because arming
# short-circuits the walk before a leaked option can bite. So the row could not
# have caught the defect this block exists for even where its expectation held.
# Removed rather than pinned to whichever value the current platform produces.
# The divergence itself is the finding, recorded in the round-3 ledger note: a row
# that passes `PATH=""` is not reliably on the DEGRADED path everywhere, so
# "degraded" rows whose parsed and degraded answers DIFFER need the suite's own
# parser-free fixture, not an emptied PATH. The rows kept below are ones whose
# answer is the same either way, or whose degraded answer CI has confirmed.
d366_bounded '{"tool_name":"Bash","tool_input":{"command":"","description":"Command"}}'              0 "$PATH" "#366 paths: empty command routes via hook_field_nonempty and terminates"
d366_bounded '{"tool_name":"Bash","tool_input":{"command":"","description":"Command"}}'              0 ""      "#366 paths: same, degraded"
# ...and the guard must still BLOCK when the real key carries a real prohibition
# alongside the decoy, so this block cannot be satisfied by a guard that allows all.
d366_bounded '{"tool_name":"Bash","tool_input":{"command":"git push --force origin main","description":"Command"}}' 2 "$PATH" "#366 key: decoy alongside a real force-push still BLOCKS (healthy)"
d366_bounded '{"tool_name":"Bash","tool_input":{"command":"GIT push --force origin main","description":"COMMAND"}}' 2 ""      "#366 key: decoy alongside a capitalised force-push still BLOCKS (degraded)"

# ---- #366 round 1: the override must be a SUPERSET of the skeleton's screen ---
# `hook_armed` is overridden after the HOOK-SKELETON block so the case fold can be
# scoped to the one function that has no `${var#...}` advance in it. That copy can
# drift from the pinned original. A byte comparison is the wrong pin — the copy
# deliberately drops the skeleton's comments and the `shopt` pairs change the brace
# shape, so it would need rewriting on every touch. The property that matters is
# behavioural: the override ARMS WHENEVER THE SKELETON WOULD. Monotonic superset
# means the override can only widen what gets EVALUATED, never narrow it, so it
# cannot silently un-arm a guarded command.
_d366_gsrc="$HOOKS_DIR/$G"
_d366_lab="$TMP/d366-armed.sh"
{
  printf '%s\n' '#!/bin/bash'
  printf '%s\n' "HOOK_TW_ALL='$(sed -n "s/^HOOK_TW_ALL='\(.*\)'$/\1/p" "$_d366_gsrc" | head -1)'"
  sed -n "/^HOOK_TW_ANY=/p" "$_d366_gsrc" | head -1
  # the skeleton's copy, renamed
  awk '/HOOK-SKELETON-BEGIN/,/HOOK-SKELETON-END/' "$_d366_gsrc" \
    | sed -n '/^hook_armed() {/,/^}/p' | sed '1s/^hook_armed/hook_armed_skel/'
  # ...and the function that body CALLS. #370 split the vocabulary screen out of
  # hook_armed into hook_tw_screen; the lab never extracted it, so every skeleton
  # row exited 127 and all three assertions below passed for the WRONG reason:
  # `$1==0` is never true, so "narrower" cannot fire, and `$1!=0` is always true,
  # so the non-vacuity check is satisfied by the breakage itself. Measured before
  # this line existed: 127 on every corpus row, suite green.
  awk '/HOOK-SKELETON-BEGIN/,/HOOK-SKELETON-END/' "$_d366_gsrc" \
    | sed -n '/^hook_tw_screen() {/,/^}/p'
  # the override: the SECOND definition in the file
  awk '/^hook_armed\(\) \{/{n++} n==2' "$_d366_gsrc" \
    | sed -n '/^hook_armed() {/,/^}/p' | sed '1s/^hook_armed/hook_armed_over/'
  printf '%s\n' 'while IFS= read -r line; do'
  printf '%s\n' '  hook_armed_skel "$line"; s=$?'
  printf '%s\n' '  hook_armed_over "$line"; o=$?'
  printf '%s\n' '  printf "%s %s %s\n" "$s" "$o" "$line"'
  printf '%s\n' 'done'
} > "$_d366_lab"
# PRECONDITION: both definitions must actually have been extracted, or every row
# below "agrees" because neither function exists (OBS-138, one artefact over).
if grep -q '^hook_armed_skel() {' "$_d366_lab" && grep -q '^hook_armed_over() {' "$_d366_lab"; then
  PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [$G] #366 superset lab: could not extract BOTH hook_armed definitions — the comparison below is vacuous"; fi
_d366_corpus=$(printf '%s\n' \
  'git push --force origin main' 'GIT push --force origin main' 'Git branch -D x' \
  'git.exe clean -fd' 'git status' 'ls -la' 'npm run build' 'digit push --force' \
  'echo hello' 'git commit -m x' 'GIT COMMIT' 'cat notes.md' 'git rebase -i HEAD~3' \
  '{"command":"ls","description":"Command"}' 'no keywords at all' 'git A push')
# `printf '%s\n'`, NOT `printf '%s'`. Command substitution strips the trailing
# newline, so the bare `%s` form fed an UNTERMINATED final line into the lab's
# `while IFS= read -r line` loop — `read` returns nonzero at EOF even when it read
# a partial line, so the body never ran for it and the last corpus row was
# silently dropped. No assertion moved (that row happened to agree), which is the
# problem: a corpus that is one row shorter than it reads is a control quietly
# doing less than it claims. Found by this PR's review.
_d366_rows_in=$(printf '%s\n' "$_d366_corpus" | grep -c .)
_d366_rows_out=$(printf '%s\n' "$_d366_corpus" | bash "$_d366_lab" | grep -c .)
if [ "$_d366_rows_in" -eq "$_d366_rows_out" ] && [ "$_d366_rows_in" -gt 0 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [$G] #366 superset lab evaluated $_d366_rows_out of $_d366_rows_in corpus rows — the comparison is smaller than it reads"; fi
# ...and every row must have actually RUN. A function the extraction missed
# surfaces as 127, which is not 0, so it quietly satisfies BOTH comparisons
# below. This is the control that can fail: it was red on every corpus row until
# hook_tw_screen was added to the lab above.
_d366_broke=$(printf '%s\n' "$_d366_corpus" | bash "$_d366_lab" | awk '$1==127 || $2==127' | wc -l)
if [ "$_d366_broke" -eq 0 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [$G] #366 superset lab: $_d366_broke row(s) exited 127 - the lab is missing a function it calls, so every comparison below is vacuous"; fi
_d366_narrow=$(printf '%s\n' "$_d366_corpus" | bash "$_d366_lab" | awk '$1==0 && $2!=0' | wc -l)
_d366_wider=$(printf '%s\n' "$_d366_corpus" | bash "$_d366_lab" | awk '$1!=0 && $2==0' | wc -l)
if [ "$_d366_narrow" -eq 0 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [$G] #366 the hook_armed override is NARROWER than the skeleton on $_d366_narrow corpus row(s) — it can un-arm a guarded command"
  printf '%s' "$_d366_corpus" | bash "$_d366_lab" | awk '$1==0 && $2!=0' | head -3 | sed 's/^/       | /'; fi
# NON-VACUITY: the corpus must contain at least one row where the override is
# genuinely WIDER, or "never narrower" is satisfied by two identical functions and
# proves nothing about the fold this override exists to add.
if [ "$_d366_wider" -gt 0 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [$G] #366 superset corpus contains no row where the override arms and the skeleton does not — it cannot show the case fold is present"; fi
unset _d366_gsrc _d366_lab _d366_corpus _d366_narrow _d366_wider _d366_rows_in _d366_rows_out _d366_broke


# ---- #370 round 4: the fold's LOCALE PIN has to hold in THIS guard too -------
# git-doctrine-guard defines hook_armed TWICE: the skeleton's, and the #366
# override after it. Bash takes the LAST definition, so the override is the one
# that runs and the skeleton's pin never executes here. That override folds case,
# and an unpinned fold is locale-sensitive: in a dotless-i locale towlower('I')
# is U+0131, so `GIT` stops matching `git` the moment the command carries any
# non-ASCII byte, arming fails, and the destructive rules are never reached.
#
# Measured on this file before the pin was added to the override, under
# LC_ALL=tr_TR.utf8: an uppercase program name plus ONE accented argument was
# ALLOWED for the force flag, for --no-verify, for clean -fd and for branch -D.
# Four rules, one missing assignment. The equivalent #370 case one section down
# covers worktree-hygiene-guard, which has no override and so could not see this.
#
# PROBE FIRST, so these cannot pass by being inert: assert the locale genuinely
# breaks an unpinned fold before asserting the guard survives it.
_LOC366=''
for _l in tr_TR.utf8 tr_TR.UTF-8 tr_TR az_AZ.utf8 az_AZ.UTF-8 az_AZ; do
  if LC_ALL=$_l "$BASH" -c 'shopt -s nocasematch; s="GIT ä"; case $s in *"git"*) exit 1;; *) exit 0;; esac' 2>/dev/null; then _LOC366=$_l; break; fi
done
if [ -n "$_LOC366" ]; then
  d370_loc() { # d370_loc <command> <want-rc> <label>
    local got
    printf '%s' "{\"tool_input\":{\"command\":\"$1\"}}" | LC_ALL="$_LOC366" "$BASH" "$HOOKS_DIR/$G" >/dev/null 2>&1
    got=$?
    if [ "$got" -eq "$2" ]; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [$G] #370 locale pin: $3 (want $2, got $got under $_LOC366)"; fi
  }
  d370_loc 'GIT push --force origin mä'     2 'uppercase forced push + multibyte arg must refuse'
  d370_loc 'GIT push --no-verify origin mä' 2 'uppercase --no-verify push + multibyte arg must refuse'
  d370_loc 'GIT clean -fd mä'               2 'uppercase clean -fd + multibyte arg must refuse'
  d370_loc 'GIT branch -D mä'               2 'uppercase branch -D + multibyte arg must refuse'
  d370_loc 'git push --force origin mä'     2 'the lower-case control must still refuse'
  d370_loc 'echo mä'                        0 'ordinary work with a multibyte arg must still be allowed'
  d370_loc 'git status'                     0 'ordinary git work must still be allowed'
  unset -f d370_loc
else
  echo "note: no dotless-i locale on this box - #370 git-doctrine-guard locale-pin cases skipped (the hazard is not hostable here)"
fi
unset _LOC366 _l

# ---- #370 round 4: the pins must EXIST, on EVERY box ------------------------
# The locale cases in this file are gated on a dotless-i locale, and no CI image
# here has one: both blocks print a note and skip on ubuntu-latest, verified in
# the green run for this PR. So on CI, deleting `LC_ALL=C` from a guard leaves
# the entire suite green — the regression test for a four-rule bypass is inert
# in precisely the environment that gates the merge. That is this repo's #275
# class (a checker that examines nothing and reports green), and scripts/test.sh
# already states the rule those blocks were quietly violating: "a suite whose
# runtime is absent is reported as a FAILURE, never skipped."
#
# These assertions are STRUCTURAL. They read the shipped source, need no locale
# and no timeout, and so they run everywhere the suite runs. They do not replace
# the behavioural cases — those prove the pin WORKS where the hazard is
# hostable; these prove it is still THERE when it is not.
#
# Comment lines are stripped before counting: all four files discuss
# `shopt -s nocasematch` in prose, and counting prose would make the assertion
# pass on mentions rather than on code. Measured baseline at the time of
# writing: admin-merge-gate 1/1, check-gstack 1/1, git-doctrine-guard 2/2 (the
# skeleton's and the #366 override's), worktree-hygiene-guard 1/1.
for _g in admin-merge-gate.sh check-gstack.sh git-doctrine-guard.sh worktree-hygiene-guard.sh pr-create-gate.sh; do
  _src="$HOOKS_DIR/$_g"
  _nf=$(grep -v '^[[:space:]]*#' "$_src" | grep -c 'shopt -s nocasematch')
  _np=$(grep -v '^[[:space:]]*#' "$_src" | grep -cE '^[[:space:]]*LC_ALL=C$')
  if [ "$_np" -ge "$_nf" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [$_g] #370 $_nf case fold(s) but only $_np LC_ALL=C pin(s) — an unpinned fold is locale-sensitive, and a dotless-i locale reopens #360's uppercase-program bypass"; fi
done
# ...and the guard that ENABLES the fold must also clear it on the SIGNAL path.
# hook_armed clears `nocasematch` on every ordinary exit, but a TERM/INT/HUP
# inside the fold window jumps to the trap, which routes through
# degraded_decide -> hook_any_armed — the folded-`case`/unfolded-${rest#...}
# walk that does not terminate. A killed hook reads as ALLOW, so that is #370's
# fail-open by another door. Only a guard that sets HOOK_TW_FOLD=1 can leak it,
# so only those are required to carry the clearing trap.
for _g in admin-merge-gate.sh check-gstack.sh git-doctrine-guard.sh worktree-hygiene-guard.sh pr-create-gate.sh; do
  _src="$HOOKS_DIR/$_g"
  # NO EXEMPTION. The first cut gated this on `^HOOK_TW_FOLD=1`, which excused
  # git-doctrine-guard — whose override folds UNCONDITIONALLY and needs the trap
  # most (#370 review). Every guard carries it, so there is no gate to get wrong.
  # Comments stripped for the same reason the pin assertion above strips them:
  # a guard whose trap was deleted but whose explanatory paragraph kept the
  # literal string would otherwise pass on the prose.
  if grep -v '^[[:space:]]*#' "$_src" | grep -q 'shopt -u nocasematch; on_exit'; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [$_g] #370 no trap clears nocasematch — a signal inside the fold window re-enters the JSON walks folded, hangs, and a killed hook reads as ALLOW"; fi
  # ...and the fold flag must be DECLARED, not inherited from the environment.
  if grep -v '^[[:space:]]*#' "$_src" | grep -q '^HOOK_TW_FOLD='; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [$_g] #370 does not declare HOOK_TW_FOLD, so the skeleton's \${HOOK_TW_FOLD:-0} reads the CALLER'S environment — an exported HOOK_TW_FOLD=1 switches this guard into fold mode from outside"; fi
done
unset _g _src _nf _np

# ---- #366 round 2: PIN THE UNDERSCORE DECISION, in both directions -----------
# `_` is the single character the two candidate boundary classes disagree on, and
# the whole of round 2 was that disagreement: `[^[:alnum:]_]` treats it as a word
# character, `[^[:alnum:]]` treats it as a boundary. Nothing pinned either side.
# The suite was green with `my_git` ALLOWED under the first class, and it stays
# green with `my_git` BLOCKED under the second — so whichever way the question is
# settled, a later edit can reverse it in silence. These rows make the decision
# assertable instead of incidental.
#
# THE DECISION: `_` is a BOUNDARY, because in THIS file it is not ordinary text —
# it is the sentinel `$SCAN` writes where a quoted span used to be. That choice is
# what makes `""git push --force` reachable by the rules at all.
# THE PRICE, asserted rather than mentioned: a program genuinely named `my_git` or
# `_git` is refused. Measured, these are base=2 head=2 — the merge base's
# unanchored substring already caught them — so this is NOT a regression against
# main, only a cost against the narrower class that round 2 rejected. It is the
# fail-CLOSED side of the trade and the correct direction for a guard whose
# contract is never to fail open. The rows exist so the next person reverses it on
# purpose rather than by accident.
t "$G" 2 "$(cmd 'my_git push --force origin main')"   "#366 underscore is a BOUNDARY: my_git is refused (deliberate cost)"
t "$G" 2 "$(cmd '_git push --force origin main')"     "#366 underscore is a BOUNDARY: _git is refused (deliberate cost)"
t "$G" 2 "$(cmd 'foo_git branch -D feat/x')"          "#366 underscore is a BOUNDARY: foo_git is refused (deliberate cost)"
# ...and the letters/digits side of the same boundary must NOT have moved with it.
t "$G" 0 "$(cmd 'mygit push --force origin main')"    "#366 boundary: a LETTER adjacent still means not-git"
t "$G" 0 "$(cmd '4git push --force origin main')"     "#366 boundary: a DIGIT adjacent still means not-git"

# ---- #366 round 2: the two axes crossed ------------------------------------
# The matrix varies SPELLING with the program at string start; the pre-existing
# separator rows vary BOUNDARY with the program always lowercase `git`. Nothing
# crossed them, so the fused `_G = boundary + program-name` token was only ever
# tested one axis at a time. These are the cross-product, and all of them are
# base=0 head=2 — the fix reaching shapes neither axis covered alone.
# ---- #366 round 3: git folds the CONFIG KEY; these rules did not -------------
# Pre-existing (measured base=0 head=0), surfaced by the cross-model lane while
# reviewing the program-token work, and fixed in the same pass because it is the
# same missing property: the rule enumerated ONE SPELLING instead of stating what
# it matches. Git folds config section/key names — `git -c ALIAS.zz=version zz`
# really does resolve the alias — so `-c ALIAS.p=push` defined an alias that rule
# 5b could not see, and `collapse_gopts` then DELETED the `-c ALIAS.p=push` run,
# leaving `git p --force …` where no rule anchors at all.
# Rule 6 was wider than case. Verified against real git 2.55, ALL of these read
# back as `false` from `config --bool`: false FALSE False off OFF no NO 0 <empty>.
# Six of the seven bypassed the guard on base and head alike — only the literal
# lowercase `false` was ever caught, while `-c commit.gpgsign=0 commit` skips the
# signature exactly as `=false` does.
for _v in false FALSE False off OFF no NO 0; do
  t "$G" 2 "$(cmd "git -c commit.gpgsign=$_v commit -m x")" "#366 gpgsign: boolean-false spelling '$_v' is refused"
done
t "$G" 2 "$(cmd 'git -c commit.gpgsign= commit -m x')"      "#366 gpgsign: empty value is a git false"
t "$G" 2 "$(cmd 'git -c COMMIT.GPGSIGN=false commit -m x')" "#366 gpgsign: the KEY folds too"
t "$G" 2 "$(cmd 'git -c Commit.GpgSign=off commit -m x')"   "#366 gpgsign: mixed-case key + non-literal false"
for _k in ALIAS Alias aLiAs; do
  t "$G" 2 "$(cmd "git -c $_k.p=push p --force origin main")" "#366 alias: the key folds ('$_k')"
done
t "$G" 2 "$(cmd 'git --config-env=ALIAS.p=X p')"            "#366 alias: --config-env spelling folds"
# THE OVER-BLOCK ARM, and it is the half that constrains the fix. A value that
# ENABLES signing must still run, and so must every unrelated key.
t "$G" 0 "$(cmd 'git -c commit.gpgsign=true commit -m x')"  "#366 gpgsign: =true ENABLES signing — allowed"
t "$G" 0 "$(cmd 'git -c commit.gpgsign=yes commit -m x')"   "#366 gpgsign: =yes enables — allowed"
t "$G" 0 "$(cmd 'git -c commit.gpgsign=1 commit -m x')"     "#366 gpgsign: =1 enables — allowed"
t "$G" 0 "$(cmd 'git -c foo.nope=false commit -m x')"       "#366 gpgsign: an UNRELATED key set false — allowed"
t "$G" 0 "$(cmd 'git -c user.name=no commit -m x')"         "#366 gpgsign: unrelated key whose VALUE looks false — allowed"
# ACCEPTED, and asserted so the boundary is deliberate: the terminator is a TOKEN
# boundary, not merely a non-alphanumeric. `[^[:alnum:]]` also matches the
# quote-blank sentinel `_`, so a QUOTED value would arrive as `commit.gpgsign=_`
# and `="true"` — which enables signing — would have been REFUSED through the
# empty-value alternative. Quote-blanking makes `"true"` and `"false"` the same
# three characters, so no rule can separate them; #195 already records that as an
# accepted miss, and refusing both is the wrong side of it.
t "$G" 0 "$(cmdq 'git -c commit.gpgsign="true" commit -m x')" "#366 gpgsign: a quoted TRUE enables signing and must run"
# ---- #366 round 4: the value TERMINATOR, which two cuts got wrong -------------
# Adding a terminator to rule 6 was necessary (the old rule matched a bare literal
# and would refuse the quote-blanked `="true"`), and the first two spellings of it
# were each a fail-open the merge base did not have:
#   `[[:space:];&|]`   omitted the REDIRECTION operators. Measured base=2 head=0 on
#                      `>log`, `<in`, `>>log`, `>&2`. Not lexical — bash tokenises
#                      `false>log` as the word `false` plus a redirect, and real git
#                      reads the setting back as false, so the commit is unsigned.
#   `[^[:alnum:]_]`    fixed those and still missed `=false""`, which blanks to
#                      `=false_`. Also base=2 head=0. That is round 2's leading-quote
#                      defect reopened on the other end of the token.
# The rule is not "what terminates a token" but "was a VALUE VISIBLE": a visible
# false value is ended by any non-alphanumeric INCLUDING `_`; with no visible value
# only a non-alphanumeric that is NOT `_` counts, because `="false"` and `="true"`
# are both `=_` and choosing between them would be guessing.
for _t in '>log' '<in' '>>log' '>&2' '|tee' ';x' '&&x' ')'; do
  t "$G" 2 "$(cmd "git -c commit.gpgsign=false$_t commit -m x")" "#366 term: visible false ended by '$_t' still blocks"
done
t "$G" 2 "$(cmdq 'git -c commit.gpgsign=false"" commit -m x')"  "#366 term: visible false + adjacent empty quotes still blocks"
t "$G" 2 "$(cmdq "git -c commit.gpgsign=false'' commit -m x")"  "#366 term: same with single quotes"
t "$G" 2 "$(cmd 'git -c commit.gpgsign=0>log commit -m x')"     "#366 term: the '0' spelling with a redirect"
t "$G" 2 "$(cmd 'git -c commit.gpgsign=false')"                 "#366 term: value at end of string"
t "$G" 0 "$(cmd 'git -c commit.gpgsign=falsex commit -m x')"    "#366 term: 'falsex' is not a false — allowed"
# WAS asserted as an accepted #195 miss (want 0) when the terminator was the only
# thing looking at this. Round 4b's config-position unwrap opens the quotes BEFORE
# blanking, so the value is now visible and this blocks. The old row is not merely
# renumbered — the claim it encoded ("no rule can tell these apart") stopped being
# true, and a row left asserting it would have pinned the guard to the weaker
# behaviour.
t "$G" 2 "$(cmdq 'git -c commit.gpgsign="false" commit -m x')"  "#366 term: a fully quoted false is now visible in config position and blocks"

# ---- #366 round 4: the trap must not re-decide a real BLOCK ------------------
# `hook_armed` sets a process-global shell option, so the EXIT/TERM/INT/HUP trap is
# re-registered to clear it — a signal arriving inside that window would otherwise
# re-enter the skeleton's walk with folding on, which is round 1's hang. The
# re-registration captures `$?` FIRST, and these rows are why: `shopt -u` succeeds,
# so without the capture every rule's exit 2 would reach `on_exit 0`, be re-decided
# as a degraded run, and have its DOCTRINE message replaced by the degraded text.
# That would be a worse bug than the race it closes, and it is invisible to an
# exit-code-only assertion — so these pin the MESSAGE, not just the status.
tmsg "$G" 2 "$(cmd 'git push --force origin main')" "force-push is prohibited"      "#366 trap: a real block keeps its DOCTRINE message, not the degraded one"
tmsg "$G" 2 "$(cmd 'git branch -D feat/x')"         "branch -D is prohibited"        "#366 trap: branch -D keeps its own message"
tmsg "$G" 2 "$(cmd 'git clean -fd')"                "clean -f is prohibited"         "#366 trap: clean -fd keeps its own message"
unset _t

# ---- #366 round 4b: the three PRE-EXISTING holes round 4 confirmed -----------
# All three measured base=head before this change, so none is a regression — they
# are fixed here rather than filed because they sit in rules this PR already edits
# and every one of them is the SAME defect the issue is about: a rule that reads
# text instead of stating what it means.

# (A) A `#` COMMENT IS NOT A COMMAND, and rule 7's greedy `.*` tail made that wrong
# in BOTH directions at once — the program token's own double shape, in the walk.
t "$G" 2 "$(cmd 'git checkout . # git checkout safe-branch')" "#366 comment: a discard is not excused by a comment after it"
t "$G" 2 "$(cmd 'git restore . # git restore notes.txt')"     "#366 comment: same for restore"
t "$G" 0 "$(cmd 'git checkout main # git checkout .')"        "#366 comment: a comment MENTIONING a discard is not one"
t "$G" 2 "$(cmd 'git checkout . #x')"                          "#366 comment: a trailing comment does not hide the discard"

# (B) `reset --hard` asked the live repo a question and asked the WRONG repo: it
# read the branch from the hook's cwd while `-C`/`--git-dir`/`--work-tree` aimed
# the command somewhere else — and collapse_gopts had already deleted the option,
# so the rule could not even see the redirection. An unresolvable target now
# refuses, because a rule that cannot tell which branch it is about does not get
# to answer "not main".
# NOTE: these use $TMP repos created here, so the assertion does not depend on what
# branch the RUNNER happens to be on — the defect was exactly that kind of
# dependency, and a test with the same dependency could not discriminate.
_D366_MAIN="$TMP/d366-main"; _D366_FEAT="$TMP/d366-feat"
git init -q -b main "$_D366_MAIN" 2>/dev/null
git -C "$_D366_MAIN" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init 2>/dev/null
git init -q -b feat/x "$_D366_FEAT" 2>/dev/null
git -C "$_D366_FEAT" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init 2>/dev/null
# PRECONDITION: both fixtures must have resolved, or every row below is vacuous.
if [ "$(git -C "$_D366_MAIN" rev-parse --abbrev-ref HEAD 2>/dev/null)" = "main" ] \
   && [ "$(git -C "$_D366_FEAT" rev-parse --abbrev-ref HEAD 2>/dev/null)" = "feat/x" ]; then
  PASS=$((PASS+1))
  t "$G" 2 "$(cmd "git -C $_D366_MAIN reset --hard HEAD")"  "#366 reset: -C at a repo on main blocks, whatever branch the runner is on"
  t "$G" 0 "$(cmd "git -C $_D366_FEAT reset --hard HEAD")"  "#366 reset: -C at a repo NOT on main is allowed"
  t "$G" 2 "$(cmd "git --git-dir=$_D366_MAIN/.git --work-tree=$_D366_MAIN reset --hard HEAD")" "#366 reset: the --git-dir/--work-tree spelling resolves too"
else
  FAIL=$((FAIL+1)); echo "FAIL [$G] #366 reset fixtures did not resolve — the -C target rows below would be vacuous"
fi
  # THE DECOY ROWS, which are the ones that matter and which the first cut of this
  # block did not have. Every row above puts the `-C` on the reset command itself,
  # so they all passed while the resolver read the option off the WHOLE payload
  # with a greedy `.*` — taking the LAST one anywhere, including from a different
  # command or a trailing comment. Measured base=2 head=0 on all five shapes: a
  # fail-open introduced by the fix for a fail-open. Note the decoy is placed both
  # AFTER and BEFORE, because flipping greedy to first-match would have passed one
  # and failed the other, and a one-sided corpus would have called that a fix.
  t "$G" 2 "$(cmd "git -C $_D366_MAIN reset --hard HEAD; git -C $_D366_FEAT status")" "#366 reset: a decoy -C in a LATER segment does not move the lookup"
  t "$G" 2 "$(cmd "git -C $_D366_FEAT status; git -C $_D366_MAIN reset --hard HEAD")" "#366 reset: a decoy -C in an EARLIER segment does not either"
  t "$G" 2 "$(cmd "git -C $_D366_MAIN reset --hard HEAD # -C $_D366_FEAT")"           "#366 reset: a decoy -C inside a COMMENT does not either"
  t "$G" 2 "$(cmd "git -C $_D366_MAIN reset --hard HEAD && echo -C $_D366_FEAT")"     "#366 reset: a decoy -C after && does not either"
  t "$G" 2 "$(cmd "git -C $_D366_MAIN reset --hard HEAD | tee -C $_D366_FEAT")"       "#366 reset: a decoy -C after a pipe does not either"
t "$G" 2 "$(cmd 'git -C /nonexistent-d366 reset --hard HEAD')"   "#366 reset: an unreadable target FAILS CLOSED"
t "$G" 2 "$(cmdq "git -C '$_D366_FEAT' reset --hard HEAD")"      "#366 reset: a QUOTED target cannot be resolved, so it refuses"

# (C) A pair of quotes turned rule 5b off entirely, and 5b's own reason for
# existing is that an inline alias is an UNBOUNDED bypass of every other rule.
# The unwrap is by POSITION, never content — only a quote where a CONFIG VALUE
# goes. That is what keeps #195 whole, and the message rows below are the half
# that constrains it: unwrapping by content would re-open the false-block class
# that forced authors onto --body-file.
t "$G" 2 "$(cmdq "git -c 'alias.p=push --force' p origin main")" "#366 quoted-config: a quoted inline alias is still an inline alias"
t "$G" 2 "$(cmdq 'git -c commit.gpgsign="false" commit -m x')"   "#366 quoted-config: a quoted false value still skips signing"
t "$G" 2 "$(cmdq 'git -c "commit.gpgsign=false" commit -m x')"   "#366 quoted-config: the whole assignment quoted"
t "$G" 0 "$(cmdq 'git -c commit.gpgsign="true" commit -m x')"    "#366 quoted-config: a quoted TRUE still enables signing"
t "$G" 0 "$(cmdq 'git commit -m "commit.gpgsign=false is prohibited"')" "#366 quoted-config: #195 intact — a MESSAGE naming the key is not a config"
t "$G" 0 "$(cmdq 'git commit -m "never use -c alias.p=push"')"   "#366 quoted-config: #195 intact — a MESSAGE naming an alias is not one"
t "$G" 0 "$(cmdq 'git commit -m "git push --force is banned"')"  "#366 quoted-config: #195 intact — the original false-block case"
# ...and the SAME THREE in the `--message=` spelling, which is the half that was
# missing. All three rows above use `-m`, the one message form whose opening quote
# is never preceded by `key=` — so they passed while the unwrap's bare-`key=` arm
# matched the TAIL OF A LONG OPTION and re-blanked `--message="…"` into a block.
# Measured base=0 head=2: a #195 false-block introduced by the change whose whole
# justification was preserving #195, and invisible to a corpus that varies the
# message TEXT while holding the option SPELLING fixed.
t "$G" 0 "$(cmdq 'git commit --message="commit.gpgsign=false is prohibited"')" "#366 quoted-config: --message= spelling stays allowed"
t "$G" 0 "$(cmdq 'git commit --message="never use -c alias.p=push"')"          "#366 quoted-config: --message= naming an alias stays allowed"
t "$G" 0 "$(cmdq 'git commit --message="git push --force is banned"')"         "#366 quoted-config: --message= naming a force-push stays allowed"
unset _D366_MAIN _D366_FEAT

t "$G" 2 "$(cmd 'x;GIT push --force origin main')"        "#366 cross: separator + capitalised"
t "$G" 2 "$(cmd 'true && git.exe clean -fd')"             "#366 cross: separator + extension"
t "$G" 2 "$(cmd 'ls | Git.Cmd branch -D feat/x')"         "#366 cross: pipe + mixed case + extension"
t "$G" 2 "$(cmd '/usr/bin/GIT restore .')"                "#366 cross: path + capitalised"
t "$G" 2 "$(cmd 'GIT.EXE -C /tmp/x push --force origin main')" "#366 cross: extension + global option collapse"
unset _v _k

# ---- worktree-hygiene-guard.sh: target resolution (#127) -----------------------
# The guard must resolve the branch from the COMMAND'S target — a leading
# `cd <path>` / `git -C <path>` / `--git-dir` — NOT the hook's own cwd. The old
# hook resolved its own cwd and so (Failure 1) false-blocked every
# `cd <worktree> && git commit` under the fan-out model (orchestrator cwd = main)
# and (Failure 2) MISSED `git -C <main> commit` plus the commit-CREATING
# --continue forms. Real temp repos give the hook a real branch to resolve; the
# `twt`/`twtm` helpers run the hook FROM a chosen cwd (the piece t() can't do).
WH="worktree-hygiene-guard.sh"
whmk() { git init -q "$1" 2>/dev/null; git -C "$1" symbolic-ref HEAD "refs/heads/$2" 2>/dev/null;
         git -C "$1" -c user.email=t@t -c user.name=t -c commit.gpgsign=false commit --allow-empty -q -m init 2>/dev/null; }
WH_MAIN="$TMP/wh-main";     whmk "$WH_MAIN"   main
WH_FEAT="$TMP/wh-feat";     whmk "$WH_FEAT"   feat/x
WH_MSTR="$TMP/wh-master";   whmk "$WH_MSTR"   master
WH_SPC="$TMP/wh sp-feat";   whmk "$WH_SPC"    feat/y      # path WITH a space (this repo's own paths have "Lettuce Labs")
WH_NR="$TMP/wh-norepo";     mkdir -p "$WH_NR"             # a real dir that is NOT a git repo
twt() { # twt <cwd|-> <want-exit> <payload> <label> — like t() but runs the hook FROM <cwd>
  local cwd="$1" want="$2" payload="$3" label="$4" err got
  if [ "$cwd" = "-" ]; then err=$(printf '%s' "$payload" | bash "$HOOKS_DIR/$WH" 2>&1 >/dev/null); got=$?
  else err=$( cd "$cwd" && printf '%s' "$payload" | bash "$HOOKS_DIR/$WH" 2>&1 >/dev/null ); got=$?; fi
  # #181: the same payload, from the SAME cwd, with no JSON parser reachable —
  # must still refuse. Same cwd because this guard resolves the branch from the
  # command's target, so a re-run from elsewhere would answer a different question.
  if [ "$want" -eq 2 ] && [ -n "${NOJQ_BIN:-}" ]; then
    if [ "$cwd" = "-" ]; then printf '%s' "$payload" | PATH="$NOJQ_BIN" bash "$HOOKS_DIR/$WH" >/dev/null 2>&1
    else ( cd "$cwd" && printf '%s' "$payload" | PATH="$NOJQ_BIN" bash "$HOOKS_DIR/$WH" >/dev/null 2>&1 ); fi
    dg=$?; NOJQ_RERUNS=$((NOJQ_RERUNS+1))
    if [ "$dg" -eq 2 ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1));
      echo "FAIL [$WH] #181 degraded re-run — blocks WITH a parser, exits $dg WITHOUT one: $label"; fi
  fi
  if [ "$got" -eq "$want" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [$WH] $label — expected exit $want, got $got"
    [ -n "$err" ] && printf '%s\n' "$err" | head -3 | sed 's/^/       | /'
  fi
}
twtm() { # twtm <cwd|-> <want-exit> <payload> <grep-ere> <label> — also assert the message states the target
  local cwd="$1" want="$2" payload="$3" pat="$4" label="$5" err got
  if [ "$cwd" = "-" ]; then err=$(printf '%s' "$payload" | bash "$HOOKS_DIR/$WH" 2>&1 >/dev/null); got=$?
  else err=$( cd "$cwd" && printf '%s' "$payload" | bash "$HOOKS_DIR/$WH" 2>&1 >/dev/null ); got=$?; fi
  # #181: the same payload, from the SAME cwd, with no JSON parser reachable —
  # must still refuse. Same cwd because this guard resolves the branch from the
  # command's target, so a re-run from elsewhere would answer a different question.
  if [ "$want" -eq 2 ] && [ -n "${NOJQ_BIN:-}" ]; then
    if [ "$cwd" = "-" ]; then printf '%s' "$payload" | PATH="$NOJQ_BIN" bash "$HOOKS_DIR/$WH" >/dev/null 2>&1
    else ( cd "$cwd" && printf '%s' "$payload" | PATH="$NOJQ_BIN" bash "$HOOKS_DIR/$WH" >/dev/null 2>&1 ); fi
    dg=$?; NOJQ_RERUNS=$((NOJQ_RERUNS+1))
    if [ "$dg" -eq 2 ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1));
      echo "FAIL [$WH] #181 degraded re-run — blocks WITH a parser, exits $dg WITHOUT one: $label"; fi
  fi
  if [ "$got" -eq "$want" ] && printf '%s' "$err" | grep -Eq "$pat"; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [$WH] $label — want exit $want (got $got) AND stderr ~ /$pat/"
    [ -n "$err" ] && printf '%s\n' "$err" | head -4 | sed 's/^/       | /'
  fi
}
# Failure 1 — a commit REDIRECTED into a feature worktree is ALLOWED even when the
# hook's own cwd is main (the exact fan-out configuration the old hook false-blocked).
twt "$WH_MAIN" 0 "$(cmd "cd $WH_FEAT && git add . && git commit -m x")"   "cd feat-worktree commit allowed (hook cwd=main)"
twt "$WH_MAIN" 0 "$(cmd "git -C $WH_FEAT commit -m x")"                   "git -C feat-worktree commit allowed (hook cwd=main)"
twt "$WH_MAIN" 0 "$(cmdq "cd \"$WH_SPC\" && git commit -m y")"            "cd into a SPACED worktree path allowed (quote-aware)"
# Failure 2 — a genuine direct commit on main/master is BLOCKED, and the message
# STATES the resolved target (so a false positive is legible on sight, requirement 3).
twtm "$WH_MAIN" 2 "$(cmd "cd $WH_MAIN && git commit -m x")"  'target:.*wh-main'  "cd main commit blocked, message states target"
twtm "-"        2 "$(cmd "git -C $WH_MAIN commit -m x")"     'target:.*wh-main'  "git -C main commit blocked (Failure 2), states target"
twt "-" 2 "$(cmd "cd $WH_MSTR && git commit -m x")"                       "cd master commit blocked"
twt "-" 2 "$(cmd "git -C $WH_MAIN cherry-pick --continue")"              "cherry-pick --continue on main blocked (was a miss)"
twt "-" 2 "$(cmd "git -C $WH_MAIN rebase --continue")"                   "rebase --continue on main blocked"
twt "-" 2 "$(cmd "git -C $WH_MAIN revert --continue")"                   "revert --continue on main blocked"
twt "-" 2 "$(cmd "git -C $WH_MAIN merge --continue")"                    "merge --continue on main blocked"
twt "-" 2 "$(cmd "git -C $WH_MAIN -c commit.gpgsign=false commit -m x")" "global -c config then commit on main blocked"
# Not commit-CREATING, or a same-spelling flag → must NOT fire.
twt "$WH_FEAT" 0 "$(cmd 'git commit -C HEAD~1 -m x')"                     "commit -C <commit> (reuse-msg flag, cwd=feat) allowed"
twt "$WH_FEAT" 0 "$(cmdq 'git commit -m "cd /etc quick fixup"')"          "cd hidden in a -m message is ignored (cwd=feat)"
twt "-" 0 "$(cmd "cd $WH_MAIN && git status")"                           "git status is not a commit — allowed"
twt "-" 0 "$(cmd "git -C $WH_MAIN log --grep=commit")"                   "git log --grep=commit is not a commit — allowed"
twt "-" 0 "$(cmd "git -C $WH_MAIN commit-graph write")"                  "commit-graph write is not a commit — allowed"
twt "-" 0 "$(cmd "git -C $WH_MAIN -c commit.gpgsign=false status")"      "-c config mentioning commit, non-commit subcommand — allowed"
# cwd resolution + the fail-direction asymmetry.
twt "$WH_MAIN" 2 "$(cmd 'git commit -m x')"                              "plain commit, cwd=main → blocked"
twt "$WH_FEAT" 0 "$(cmd 'git commit -m x')"                              "plain commit, cwd=feat → allowed"
twt "$WH_NR"   0 "$(cmd 'git commit -m x')"                              "plain commit, cwd is NOT a repo → fail OPEN (no explicit target)"
twt "-" 2 "$(cmd "cd $WH_NR && git commit -m x")"                        "explicit cd to a non-repo → fail toward BLOCK (unresolvable target)"
# UNBORN HEAD — a `git init`ed repo with no commits yet. `rev-parse --abbrev-ref
# HEAD` exits 128 there, so genesis used to fall into the unresolvable handler
# above and be answered by command SPELLING: waved through with no redirection
# (the first commit of every new repo reached main UNCHECKED — the one thing this
# guard exists to stop) and blocked with a cd/-C (unavoidable work refused; no PR
# can be opened against a base branch that has no commits). Genesis is now
# ALLOWED deliberately and IDENTICALLY for every spelling — but GENESIS is the
# stricter question "does this repo have ANY ref yet?", not "is HEAD
# unresolvable?". #185's review proved the difference: `git checkout --orphan`
# and `git worktree add --orphan` reproduce the identical unborn signature in a
# repo with FULL history, so keying the hatch on unresolvability alone NARROWED
# the guard (an orphan `master` in a main-default repo flipped BLOCK→ALLOW under
# the -C/cd spellings). Orphan and unborn-with-fetched-refs therefore fall
# through to the normal main/master rule; only a repo with no refs at all is at
# its first commit.
#
# Mutation coverage, re-measured after the #185 fixes (the first cut understated
# both numbers — they are auditable claims, so they are counted, not estimated):
#   - pre-fix guard                                        → 11 fail
#   - genesis hatch too WIDE (`continue` for every commit)  → 24 fail
#   - hatch keyed on unresolvability only (no ref check)    →  4 fail (the orphan + fetched-refs pins)
#   - hatch as a whole-command bypass (`continue`→`exit 0`) →  1 fails (the segment pin — nothing else sees it)
#   - ref count UNQUALIFIED (tags/notes count as a base)    →  1 fails (the tag-only genesis pin)
#   - the orphan FIXTURE silently fails to become an orphan →  1 fails (the precondition assertion)
# Each mutant is verified to have ACTUALLY changed the file before its count is
# taken: a mutation that silently does not apply reports 0 failing, which is
# indistinguishable from inert tests and is how a mutation harness lies to you.
# What no test pins, deliberately: dropping the `rev-parse --verify HEAD` half of
# the probe is EQUIVALENT on a born repo, because `rev-parse --abbrev-ref`
# succeeds there and the probe is never reached. That half is defence for a
# symbolic-but-unresolvable HEAD, not a load-bearing branch.
whmk_unborn() { git init -q "$1" 2>/dev/null; git -C "$1" symbolic-ref HEAD "refs/heads/$2" 2>/dev/null; }
whborn() { git -C "$1" -c user.email=t@t -c user.name=t -c commit.gpgsign=false commit --allow-empty -q -m genesis 2>/dev/null; }
WH_UB="$TMP/wh-unborn";       whmk_unborn "$WH_UB"   main
WH_UBM="$TMP/wh-unborn-mstr"; whmk_unborn "$WH_UBM"  master
WH_UBF="$TMP/wh-unborn-feat"; whmk_unborn "$WH_UBF"  feat/g
WH_UBS="$TMP/wh un-born";     whmk_unborn "$WH_UBS"  main   # unborn under a SPACED path
twt "$WH_UB" 0 "$(cmd 'git commit -m x')"                                "unborn HEAD on main, no redirection → genesis allowed"
twt "-" 0 "$(cmd "cd $WH_UB && git commit -m x")"                        "unborn HEAD on main, cd → genesis allowed (was BLOCKED)"
twt "-" 0 "$(cmd "git -C $WH_UB commit -m x")"                           "unborn HEAD on main, git -C → genesis allowed (was BLOCKED)"
twt "-" 0 "$(cmd "git --git-dir=$WH_UB/.git commit -m x")"               "unborn HEAD on main, --git-dir → genesis allowed"
twt "-" 0 "$(cmd "cd $WH_UBM && git commit -m x")"                       "unborn HEAD on master, cd → genesis allowed"
twt "-" 0 "$(cmd "cd $WH_UBF && git commit -m x")"                       "unborn HEAD on feat/g, cd → allowed"
twt "-" 0 "$(cmdq "cd \"$WH_UBS\" && git commit -m x")"                  "unborn HEAD under a SPACED path, cd → genesis allowed"
twt "-" 0 "$(cmd "git -C $WH_UB cherry-pick --continue")"                "unborn HEAD, cherry-pick --continue → allowed (same resolution path)"
twt "-" 0 "$(cmd "git -C $WH_UB commit-tree HEAD -m x")"                 "unborn HEAD, commit-tree → genesis allowed (the guard's other detected verb)"
# The genesis hatch must be PER-SEGMENT, not a whole-command bypass: a mutant
# turning `continue` into `exit 0` would let a real commit-on-main ride along
# behind a genesis segment. Every other new case is single-segment and blind to it.
twt "-" 2 "$(cmd "cd $WH_UB && git commit -m x; cd $WH_MAIN && git commit -m x")" \
                                                                         "genesis segment THEN commit-on-main → still blocked (hatch is per-segment)"
# ORPHAN — the same unborn signature, in a repo that HAS history. Must take the
# normal rule, not the hatch. Dedicated fixtures; nothing above is mutated.
WH_ORM="$TMP/wh-orphan-mstr"; whmk_unborn "$WH_ORM" main; whborn "$WH_ORM"
git -C "$WH_ORM" checkout -q --orphan master 2>/dev/null
WH_ORF="$TMP/wh-orphan-feat"; whmk_unborn "$WH_ORF" main; whborn "$WH_ORF"
git -C "$WH_ORF" checkout -q --orphan feat/o 2>/dev/null
# The orphan pins below expect exit 2 — and so does the fixture's PRE-orphan
# state (born on main), so a silently-failed `checkout --orphan` would leave the
# suite fully green while the ref-count carve-out went untested (#185 round 2
# demonstrated it: breaking this one setup line hid 3 of that mutant's 4
# detections). Assert the fixture actually reached the orphan state: HEAD
# unverifiable AND branch refs still present.
wh_is_orphan() { # wh_is_orphan <dir> <label>
  if ! git -C "$1" rev-parse --verify -q HEAD >/dev/null 2>&1 \
     && [ -n "$(git -C "$1" for-each-ref --count=1 --format='%(refname)' refs/heads 2>/dev/null)" ]; then
    PASS=$((PASS+1))
  else
    FAIL=$((FAIL+1)); echo "FAIL [$WH] orphan fixture '$2' did not reach the orphan state"
  fi
}
wh_is_orphan "$WH_ORM" "orphan-master"
wh_is_orphan "$WH_ORF" "orphan-feat"
twt "$WH_ORM" 2 "$(cmd 'git commit -m x')"                               "ORPHAN master in a repo with history, no redirection → blocked (not genesis)"
twt "-" 2 "$(cmd "cd $WH_ORM && git commit -m x")"                       "ORPHAN master, cd → blocked (pre-fix behaviour preserved)"
twt "-" 2 "$(cmd "git -C $WH_ORM commit -m x")"                          "ORPHAN master, git -C → blocked"
twt "-" 0 "$(cmd "cd $WH_ORF && git commit -m x")"                       "ORPHAN feat/o → allowed (not main/master)"
# Unborn HEAD but refs EXIST (git init + remote add + fetch): remote history is
# present and `git checkout -b <b> origin/main` IS available, so the rule applies.
WH_SRC="$TMP/wh-fetch-src"; whmk_unborn "$WH_SRC" main; whborn "$WH_SRC"
WH_FET="$TMP/wh-fetched";   whmk_unborn "$WH_FET" main
git -C "$WH_FET" remote add origin "$WH_SRC" 2>/dev/null; git -C "$WH_FET" fetch -q origin 2>/dev/null
twt "-" 2 "$(cmd "cd $WH_FET && git commit -m x")"                       "unborn main WITH fetched refs → blocked (has a base to branch from)"
# ...but a ref you CANNOT branch from is not a base. A first-commit repo holding
# only a tag (or notes) must stay genesis — an unqualified ref count would block
# it and print a remediation that cannot work, which is this PR's own bug again.
WH_TAG="$TMP/wh-tagonly"; whmk_unborn "$WH_TAG" main
WH_BLOB=$(printf 'x' | git -C "$WH_TAG" hash-object -w --stdin 2>/dev/null)
git -C "$WH_TAG" update-ref refs/tags/blobtag "$WH_BLOB" 2>/dev/null
# Same trap as the orphan fixtures, and it was caught the same way: if the blob
# or the update-ref silently fails, the repo has NO refs, which is plain genesis
# — so the assertion below still passes, for entirely the wrong reason, and the
# unqualified-ref-count mutant it exists to kill survives. Assert the tag ref is
# really there and that nothing branchable is.
if [ -n "$(git -C "$WH_TAG" for-each-ref --count=1 --format='%(refname)' refs/tags 2>/dev/null)" ] \
   && [ -z "$(git -C "$WH_TAG" for-each-ref --count=1 --format='%(refname)' refs/heads refs/remotes 2>/dev/null)" ]; then
  PASS=$((PASS+1))
else
  FAIL=$((FAIL+1)); echo "FAIL [$WH] tag-only fixture is not tag-only (no tag ref, or a branchable ref present)"
fi
twt "-" 0 "$(cmd "cd $WH_TAG && git commit -m x")"                       "unborn main with ONLY a tag ref → still genesis (tags are not a base)"
# BORN — a dedicated genesis→born pair, so the fixtures above keep one meaning
# for the whole file (a previous cut mutated them in place, making every later
# assertion depend on line position).
WH_GEN="$TMP/wh-genesis"; whmk_unborn "$WH_GEN" main
twt "$WH_GEN" 0 "$(cmd 'git commit -m x')"                               "genesis pair, BEFORE: unborn main → allowed"
whborn "$WH_GEN"
twt "$WH_GEN" 2 "$(cmd 'git commit -m x')"                               "genesis pair, AFTER: born main, no redirection → blocked again"
twtm "-" 2 "$(cmd "cd $WH_GEN && git commit -m x")" 'target:.*wh-genesis' "genesis pair, AFTER: cd → blocked, message states target"
twt "-" 2 "$(cmd "git -C $WH_GEN commit -m x")"                          "genesis pair, AFTER: git -C → blocked"
twt "-" 2 "$(cmd "git --git-dir=$WH_GEN/.git commit -m x")"              "genesis pair, AFTER: --git-dir → blocked"
# #127 adversarial-review catches — resolution must be SEGMENT-AWARE, not "grab
# any cd/-C in the string". FALSE NEGATIVES: a real commit-on-main must still
# block when a stray cd/-C governs a DIFFERENT segment (the review reproduced all
# three passing as a regression from the old cwd hook).
twt "$WH_MAIN" 2 "$(cmd 'git commit -m x; cd '"$WH_FEAT")"               "commit-on-main THEN cd feat → blocked (trailing cd must not rescue)"
twt "$WH_MAIN" 2 "$(cmd 'git commit -m x && cd '"$WH_FEAT")"            "commit-on-main && cd feat → blocked"
twt "$WH_MAIN" 2 "$(cmd "git -C $WH_FEAT status; git commit -m x")"     "git -C feat status THEN bare commit-on-main → blocked"
# FALSE POSITIVES: a scanned token INSIDE a quoted value must not fire (detection
# runs on the quote-blanked copy).
twt "$WH_MAIN" 0 "$(cmdq 'git config alias.rc "rebase --continue"')"    "quoted 'rebase --continue' in a config value → allowed"
twt "$WH_MAIN" 0 "$(cmdq 'git log --grep="merge --continue"')"          "quoted 'merge --continue' in --grep → allowed"
twt "$WH_MAIN" 0 "$(cmdq 'git log --grep="please commit here now"')"    "quoted ' commit ' in --grep → allowed"
# Precedence: a commit's own -C overrides a preceding cd; among cds the last wins.
twt "$WH_FEAT" 2 "$(cmd "cd $WH_FEAT && git -C $WH_MAIN commit -m x")"  "cd feat then git -C main commit → blocked (-C wins over cd)"
twt "$WH_MAIN" 0 "$(cmd "cd $WH_MSTR && cd $WH_FEAT && git commit -m x")" "cd master then cd feat then commit → allowed (last cd wins)"

# ── #326: A HEREDOC BODY IS DATA THE COMMAND WRITES ────────────────────────
# PR #315 taught admin-merge-gate this. The fix landed in ONE guard: this one
# carried no stripper at all, and on 2026-09-10 it refused a `cat` writing a
# markdown file because the FILE'S TEXT contained a `-C <path> commit` example —
# the placeholder resolved as a real path, found not to be a worktree, blocked
# toward safety. Nothing was being committed. It then refused the probe written
# to TEST this fix, which is #315's self-obstruction verbatim.
#
# The body here names WH_MAIN, so before the fix the guard resolved a real
# main worktree out of prose and blocked. cmdm() is required — a heredoc
# contains newlines, and cmd() would produce invalid JSON (#306).
twt "$WH_MAIN" 0 "$(cmdm "cat > doc.md <<EOF
run: git -C $WH_MAIN commit -m example
EOF")"                                                          "#326 a heredoc DOCUMENTING a commit on main is not a commit"

# NOT A WIDENING. Prose first, then a real commit on main: still blocked. If
# this ever passes, the stripper has stopped being a stripper and become a
# bypass — which is the only way this fix could make things worse.
twtm "$WH_MAIN" 2 "$(cmdm "cat > doc.md <<EOF
prose about committing
EOF
cd $WH_MAIN && git commit -m real")"  'target:.*wh-main'  "#326 a real commit AFTER heredoc prose still blocks"

# ---- #360: directory verbs and the executable token ------------------------
# MEASURED on canon at 226cf45, one worktree on main and one on a feature branch:
# FIVE of six ways to land a commit on main passed. `cd` was the only form caught.
# This session's shell is PowerShell-primary, so Set-Location is the ordinary
# spelling here rather than an exotic one, and the failure direction is the
# dangerous one — a commit that lands on main is allowed through.
twt "$WH_FEAT" 2 "$(cmd "Set-Location $WH_MAIN; git commit -m x")"       "#360 Set-Location onto main → blocked"
twt "$WH_FEAT" 2 "$(cmd "sl $WH_MAIN; git commit -m x")"                 "#360 sl (alias) onto main → blocked"
twt "$WH_FEAT" 2 "$(cmd "Set-Location -Path $WH_MAIN; git commit -m x")" "#360 -Path parameter → blocked"
twt "$WH_FEAT" 2 "$(cmd "Push-Location $WH_MAIN; git commit -m x")"      "#360 Push-Location → blocked"
twt "$WH_FEAT" 2 "$(cmd "cd -- $WH_MAIN && git commit -m x")"            "#360 cd -- <path> → blocked"
# The verb set is SHAPE-based (`*-Location` matches generically), not a list: a
# first cut enumerated cd/Set-Location/sl/chdir and still allowed Push-Location,
# -LiteralPath and `cd --`. Enumerating a vendor's verbs is the exclude-list shape
# that has failed this repo before, so these two pin the generic arm specifically.
twt "$WH_FEAT" 2 "$(cmd "Set-Location -LiteralPath $WH_MAIN; git commit -m x")" "#360 -LiteralPath → blocked"
twt "$WH_FEAT" 2 "$(cmd "Pop-Location $WH_MAIN; git commit -m x")"       "#360 any *-Location verb → blocked"

# The executable token was bare and case-sensitive, so these never reached the
# commit-creating class AT ALL — the hook exited 0 before any matcher ran, because
# the arming screen was also a case-sensitive substring test for `git`.
twt "$WH_FEAT" 2 "$(cmd "cd $WH_MAIN && GIT commit -m x")"               "#360 GIT (uppercase) → blocked"
twt "$WH_FEAT" 2 "$(cmd "cd $WH_MAIN && git.exe commit -m x")"           "#360 git.exe → blocked"
twt "$WH_FEAT" 2 "$(cmd "cd $WH_MAIN && Git.CMD commit -m x")"           "#360 mixed case + .cmd → blocked"

# ⚠️ MUST-ALLOW CONTROLS. A guard suite that only checks BLOCKING cannot see
# over-blocking, and widening a recogniser is exactly the change that causes it.
# Without these the block cases above would pass against a guard that refused
# everything.
twt "$WH_FEAT" 0 "$(cmd "cd $WH_FEAT && git commit -m x")"               "#360 control: feature-branch commit still ALLOWED"
twt "$WH_FEAT" 0 "$(cmd "Set-Location $WH_FEAT; git commit -m x")"       "#360 control: Set-Location to a FEATURE branch allowed"
twt "$WH_FEAT" 0 "$(cmd "cd $WH_MAIN && git status")"                    "#360 control: a read verb on main allowed"
twt "$WH_FEAT" 0 "$(cmd "cd $WH_MAIN && digit commit -m x")"             "#360 control: 'digit' is not 'git' — allowed"
# THE -C EXTRACTOR CARRIES THE SAME EXECUTABLE TOKEN, and missing it was INVISIBLE.
# With the arming screen and the commit matcher both fixed, `GIT -C <main> commit`
# still exited 0: the hook armed, the commit was detected, and gitC_path — still
# literal lowercase — found no target, so the guard fell back to the RUNNING CWD and
# resolved a feature branch. Every case above uses `cd`, so all of them passed while
# this path stayed open. Found by a second reader, not by this suite.
twt "$WH_FEAT" 2 "$(cmd "GIT -C $WH_MAIN commit -m x")"                  "#360 GIT -C onto main → blocked"
twt "$WH_FEAT" 2 "$(cmd "git.exe -C $WH_MAIN commit -m x")"              "#360 git.exe -C onto main → blocked"
twt "$WH_FEAT" 0 "$(cmd "GIT -C $WH_FEAT commit -m x")"                  "#360 control: GIT -C to a feature branch allowed"
twt "$WH_FEAT" 0 "$(cmd "cd $WH_MAIN && legit commit -m x")"             "#360 control: 'legit' is not 'git' — allowed"
# A QUOTED path containing a space must resolve IN FULL. This was briefly filed as
# a defect (#360 defect 3) and WITHDRAWN: only the UNQUOTED form truncates, and
# `cd /a/b c/d` is invalid shell that bash rejects too. The quoted arms handle it,
# which is what a real command uses — and this repo's own path has a space in it.
twt "$WH_MAIN" 0 "$(cmdq "cd \"$WH_SPC\" && git commit -m x")"           "#360 control: QUOTED spaced path resolves in full → allowed"

# ---- #360 follow-up: the DEGRADED path must not become a blanket brick --------
#
# THIS PINS A REGRESSION THAT SHIPPED. #360's first fix set HOOK_TW_ALL='' so the
# ANY list alone decided arming. degraded_decide() BLOCKS whatever arms, so on a
# jq-less machine `pre-commit run --all`, `npm run commit` and `cat commit-msg.txt`
# were all refused — none of which were refused before, because arming had required
# `git` AND `commit`. That is the blanket brick hook_any_armed's own comment names
# as the thing the arming design exists to avoid.
#
# ⚠️ A NORMAL-PATH CASE CANNOT SEE THIS, which is why it got through. With a parser
# present, `pre-commit run --all` arms, reaches the matchers, matches no git token
# and is ALLOWED — identical under both implementations. The defect exists only
# where no parser answers and arming alone decides. So these run under NOJQ_BIN.
if [ -n "${NOJQ_BIN:-}" ]; then
  wh_nojq_allow() { # wh_nojq_allow <payload> <label>
    local got
    ( cd "$WH_FEAT" && printf '%s' "$1" | PATH="$NOJQ_BIN" bash "$HOOKS_DIR/$WH" >/dev/null 2>&1 )
    got=$?
    if [ "$got" -eq 0 ]; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [$WH] #360 degraded brick — ordinary command refused with no parser (exit $got): $2"; fi
  }
  wh_nojq_allow "$(cmd 'pre-commit run --all-files')" "pre-commit run --all-files"
  wh_nojq_allow "$(cmd 'npm run commit')"             "npm run commit"
  wh_nojq_allow "$(cmd 'cat commit-msg.txt')"         "cat commit-msg.txt"
  wh_nojq_allow "$(cmd 'grep -r commit src/')"        "grep -r commit src/"
  # ...and the control, so this block cannot pass by the guard being inert: a REAL
  # commit-on-main with no parser must still REFUSE. Without this, deleting the
  # guard entirely would turn all four cases above green.
  ( cd "$WH_FEAT" && printf '%s' "$(cmd "cd $WH_MAIN && git commit -m x")" | PATH="$NOJQ_BIN" bash "$HOOKS_DIR/$WH" >/dev/null 2>&1 )
  _whdg=$?
  if [ "$_whdg" -eq 2 ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [$WH] #360 degraded control — a real commit-on-main must still refuse with no parser (exit $_whdg)"; fi
else
  echo "note: NOJQ_BIN unavailable — #360 degraded-brick cases skipped (they are the only ones that can see that regression)"
fi

# ---- #370: the case fold is SCOPED to the token screen, and must stay there ---
#
# #360 made arming case-insensitive with `shopt -s nocasematch` at FILE SCOPE.
# That option is process-global and governs `case` but NOT ${var#pattern}, so the
# skeleton's JSON walks — which guard with a `case` and advance with ${rest#...} —
# disagreed with themselves: a payload keyed "Command" matched the guard forever
# and never advanced. Infinite loop, hook killed at the harness timeout, and a
# killed hook reads as ALLOW. Compensating inside the walks was ALSO incomplete:
# an exact-case decoy placed AFTER the variant key skipped the compensation.
#
# The fold now wraps `hook_tw_screen` alone, which has no ${var#pattern} in it.
# The walks never fold, so a "Command" key is simply NOT the command field — which
# is the truth: JSON is case-sensitive and the harness reads tool_input.command,
# so such a payload carries nothing executable and ALLOW is the correct answer.
# These cases pin that the guard's behaviour matches that truth, and that the two
# shapes which ARE real threats still refuse.
#
# ⚠️ BOUNDED DELIBERATELY. A regression of the #370 class is a HANG, not a wrong
# answer, so an unbounded assertion would hang the suite instead of failing it.
_TMO370=$(command -v timeout 2>/dev/null || command -v gtimeout 2>/dev/null || true)
if [ -n "$_TMO370" ]; then
  _DGR="cd $WH_MAIN && git commit -m x"
  _UPR="cd $WH_MAIN && GIT commit -m x"
  wh370() { # wh370 <payload-json> <want-rc> <label>
    local got
    ( cd "$WH_FEAT" && printf '%s' "$1" | "$_TMO370" -k 2 15 bash "$HOOKS_DIR/$WH" >/dev/null 2>&1 )
    got=$?
    if [ "$got" -eq "$2" ]; then PASS=$((PASS+1))
    elif [ "$got" -eq 124 ] || [ "$got" -eq 137 ]; then
      FAIL=$((FAIL+1)); echo "FAIL [$WH] #370 HANG — guard did not terminate, killed at the bound: $3"
    else
      FAIL=$((FAIL+1)); echo "FAIL [$WH] #370 expected exit $2, got $got: $3"; fi
  }
  # A case-variant key is not the command field. Nothing executable, so: allow.
  wh370 "{\"tool_input\":{\"Command\":\"echo hello\"}}"                              0 "variant key, benign value"
  wh370 "{\"tool_input\":{\"Command\":\"$_DGR\"}}"                                   0 "variant key alone — not the command field"
  # THE THREE SHAPES THE ROUND-2 REVIEW USED. The middle one is the decoy that
  # defeated the in-walk compensation; all three must be stable, not just the
  # bare variant key. Without these the suite certifies a property by omission.
  wh370 "{\"tool_input\":{\"Command\":\"$_DGR\",\"description\":\"command\"}}"       0 "variant + description decoy AFTER"
  wh370 "{\"tool_input\":{\"Command\":\"$_DGR\",\"command\":\"\"}}"                  0 "variant + empty command AFTER"
  wh370 "{\"tool_input\":{\"description\":\"command\",\"Command\":\"$_DGR\"}}"       0 "decoy BEFORE variant key"
  # ...and the CONTROLS, so the block cannot pass by the guard being inert. These
  # are the shapes that genuinely carry an executable commit-on-main.
  wh370 "{\"tool_input\":{\"command\":\"echo safe\",\"command\":\"$_DGR\"}}"         2 "duplicate command, danger LAST — a parser takes the last"
  wh370 "{\"tool_input\":{\"description\":\"command\",\"command\":\"$_DGR\"}}"       2 "description decoy + a real command"
  wh370 "{\"tool_input\":{\"command\":\"$_UPR\"}}"                                   2 "UPPERCASE program token — #360's fold still works, now scoped"
  if [ -n "${NOJQ_BIN:-}" ]; then
    # No parser: arming alone decides and the walk is reached by every degraded
    # entry point. Over-arming here is by design, so the variant key REFUSES.
    ( cd "$WH_FEAT" && printf '%s' "{\"tool_input\":{\"Command\":\"$_DGR\"}}" | PATH="$NOJQ_BIN" "$_TMO370" -k 2 15 bash "$HOOKS_DIR/$WH" >/dev/null 2>&1 )
    _w370a=$?
    if [ "$_w370a" -eq 2 ]; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [$WH] #370 degraded — variant key must terminate and over-arm to REFUSE (exit $_w370a)"; fi
    ( cd "$WH_FEAT" && printf '%s' '{"tool_input":{"command":"pre-commit run --all-files"}}' | PATH="$NOJQ_BIN" "$_TMO370" -k 2 15 bash "$HOOKS_DIR/$WH" >/dev/null 2>&1 )
    _w370b=$?
    if [ "$_w370b" -eq 0 ]; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [$WH] #370 degraded — ordinary work must still be allowed, the #360 brick must not return (exit $_w370b)"; fi
    # ---- the RESTORE line is load-bearing, and nothing pinned it (round 3) ----
    # `shopt -u nocasematch` leaking would re-fold the WALKS, and hook_any_armed
    # calls hook_armed INSIDE its loop — so the NEXT iteration's guard matches a
    # case-variant that ${rest#...} cannot strip, and #370's hang is back. Every
    # case above still passes with that line deleted, because none of them forces
    # a SECOND iteration. This one does: a non-arming lowercase `command` first
    # (consumed, screened, not armed), then a case-variant key after it.
    # Measured with only the restore deleted: rc=124, hung.
    ( cd "$WH_FEAT" && printf '%s' '{"tool_input":{"command":"ls","Command":"git commit -m x"}}' | PATH="$NOJQ_BIN" "$_TMO370" -k 2 15 bash "$HOOKS_DIR/$WH" >/dev/null 2>&1 )
    _w370c=$?
    if [ "$_w370c" -eq 0 ]; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [$WH] #370 the fold LEAKED into the walks — two-iteration payload did not terminate and allow (exit $_w370c; 124 means the hang is back)"; fi
  fi
  # ---- the fold must not depend on the caller's locale (round 3) -------------
  # bash folds via the LOCALE, and takes the wide-char path only when the subject
  # holds a multibyte character. In a dotless-i locale towlower('I') is U+0131, so
  # `GIT` stops matching `git` the moment the command carries any non-ASCII byte —
  # #360's bypass, restored by the developer's ambient LANG. An ASCII-only case
  # matches via the single-byte path and passes in every locale, so it would
  # certify nothing. PROBE FIRST, so this cannot pass by being inert: assert the
  # locale genuinely breaks the fold before asserting the guard survives it.
  _LOC370=''
  for _l in tr_TR.utf8 tr_TR.UTF-8 tr_TR az_AZ.utf8 az_AZ.UTF-8 az_AZ; do
    if LC_ALL=$_l bash -c 'shopt -s nocasematch; s="GIT ä"; case $s in *"git"*) exit 1;; *) exit 0;; esac' 2>/dev/null; then _LOC370=$_l; break; fi
  done
  if [ -n "$_LOC370" ]; then
    ( cd "$WH_FEAT" && printf '%s' "{\"tool_input\":{\"command\":\"cd $WH_MAIN && GIT commit -m ä\"}}" | LC_ALL="$_LOC370" "$_TMO370" -k 2 15 bash "$HOOKS_DIR/$WH" >/dev/null 2>&1 )
    _w370d=$?
    if [ "$_w370d" -eq 2 ]; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [$WH] #370 locale — an UPPERCASE program with a multibyte arg must still refuse under $_LOC370 (exit $_w370d)"; fi
    ( cd "$WH_FEAT" && printf '%s' '{"tool_input":{"command":"echo ä"}}' | LC_ALL="$_LOC370" "$_TMO370" -k 2 15 bash "$HOOKS_DIR/$WH" >/dev/null 2>&1 )
    _w370e=$?
    if [ "$_w370e" -eq 0 ]; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [$WH] #370 locale — ordinary work with a multibyte arg must still be allowed under $_LOC370 (exit $_w370e)"; fi
  else
    echo "note: no dotless-i locale on this box — #370 locale cases skipped (the hazard is not hostable here)"
  fi
else
  echo "note: no timeout/gtimeout — #370 scoped-fold cases skipped (unbounded, they would hang the suite rather than fail it)"
fi

# This block asserts on FILE CONTENT and on the library function directly, so it
# uses the suite's PASS/FAIL counters rather than the payload-driven t()/twt().
_a326() { if [ "$1" = 0 ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [#326] $2"; fi; }

# THE PRIMITIVE IS SHARED, AND THE TWO CALLERS MUST AGREE. Two hand-maintained
# copies is how one guard got #315's fix and its sibling did not, so the
# library now owns it and this asserts both callers strip identically. A guard
# that verifies only SOME of the library functions it calls is the #179 hole:
# a truncated lib would leave hook_strip_heredocs undefined, CMD_SCAN empty,
# and the merge gate's trigger grep would match nothing and ALLOW.
if declare -F hook_strip_heredocs >/dev/null 2>&1; then :; else
  . "$HOOKS_DIR/lib-hook-input.sh" 2>/dev/null
fi
_HD_IN=$(printf '%s
' 'cat > f <<EOF' 'body commit -m x' 'EOF' 'git commit -m real')
_HD_OUT=$(hook_strip_heredocs "$_HD_IN")
_a326 $([ "$(printf '%s' "$_HD_OUT" | grep -c 'body commit')" = 0 ] && echo 0 || echo 1) \
   "#326 hook_strip_heredocs drops the body"
_a326 $([ "$(printf '%s' "$_HD_OUT" | grep -c 'commit -m real')" = 1 ] && echo 0 || echo 1) \
   "#326 hook_strip_heredocs keeps a real invocation after prose"
for _g in admin-merge-gate.sh worktree-hygiene-guard.sh; do
  _a326 $([ "$(grep -c 'hook_strip_heredocs' "$HOOKS_DIR/$_g")" -ge 1 ] && echo 0 || echo 1) \
     "#326 $_g calls the SHARED stripper, not a private copy"
  _a326 $([ "$(grep -c 'declare -F hook_strip_heredocs' "$HOOKS_DIR/$_g")" -ge 1 ] && echo 0 || echo 1) \
     "#326 $_g VERIFIES hook_strip_heredocs before use (#179)"
done

# ── ONE CANDIDATE LIST, HOWEVER MANY COPIES DECLARE IT (#284) ──────────────
# scripts/lib-interpreter.sh's header says the probe lives in "ONE place". It
# does not, and saying so did not make it so: `python3 python py` was declared
# in FOUR files before #346 (capture-correction.sh, brief-check.test.sh,
# capture-correction.test.sh, and this file's own probe above) and in eight
# after it. Adversarial round 4 caught the claim and the copies disagreeing.
#
# TRUE CONSOLIDATION IS NOT AVAILABLE, and pretending otherwise is how the
# comment got written: the hooks are VENDED and must run under a masked PATH,
# so they cannot source scripts/lib-interpreter.sh — a fork receives the hook
# and not the script. What IS available is that DRIFT CANNOT MERGE. Every
# declaration must name the same interpreters in the same order; a fifth
# spelling anywhere turns this row red instead of quietly diverging from the
# rung it is supposed to mirror.
#
# The order is load-bearing, not cosmetic: `python3` must be tried first so a
# real python3 wins on Linux, and `py` last because the Windows launcher is
# present only where a real Python already is.
_PYCAND_WANT='python3 python py'
_pycand_bad=""; _pycand_seen=0
_REPO_ROOT="$(cd "$HOOKS_DIR/../.." && pwd)"
# NUL-DELIMITED. `for _pf in $(git ls-files ...)` word-splits, so a tracked
# filename containing whitespace becomes several nonexistent paths whose grep
# errors are swallowed by 2>/dev/null — a divergent declaration in such a file
# merges while this row claims to judge every declaration. The repo has no such
# name today; the sweep must not depend on that staying true.
while IFS= read -r -d '' _pf; do
  case "$_pf" in .claude/worktrees/*|*/.claude/worktrees/*) continue ;; esac
  # JUDGE EVERY DECLARATION, NOT THE FILE. Two earlier cuts of this row failed
  # the same way in different places. The first used one pattern to enumerate
  # AND to judge, so a drifted list stopped matching the enumeration and was
  # skipped rather than failed. The second enumerated broadly but still asked
  # `grep -q` over the WHOLE FILE, so ONE canonical occurrence anywhere made the
  # file pass — and dependencies.tsv carries the list TWICE, in prose and in the
  # load-bearing executable row, so rewriting the row alone stayed green.
  # Reproduced by codex on this branch. Now: every matching LINE is a
  # declaration, and every declaration is judged on its own.
  while IFS= read -r _pl; do
    [ -n "$_pl" ] || continue
    _pycand_seen=$((_pycand_seen+1))
    case "$_pl" in
      *"python3 python py"*|*"python3|python|py"*) ;;
      *) _pycand_bad="$_pycand_bad ${_pf}:${_pl%%:*}" ;;
    esac
  done < <(grep -nE '(python3|python|py)[ |](python3|python|py)' "$_REPO_ROOT/$_pf" 2>/dev/null)
done < <(cd "$_REPO_ROOT" && git ls-files -z -- '*.sh' '*.tsv')
_a326 $([ "$_pycand_seen" -ge 5 ] && echo 0 || echo 1) \
   "#284 the candidate-list sweep actually found declarations ($_pycand_seen) — an empty enumeration is not evidence of agreement (OBS-128)"
_a326 $([ -z "$_pycand_bad" ] && echo 0 || echo 1) \
   "#284 every declared interpreter candidate list is '$_PYCAND_WANT' — drift:$_pycand_bad"

# ── #333/#292: A WINDOWS DRIVE PATH IS ABSOLUTE ────────────────────────────
# resolve_dir counted only /* and ~* as absolute, so C:/... fell to the relative
# arm and was JOINED ONTO CWD — the guard then refused a correct path, for the
# wrong reason. Every spelling of one directory must normalise to the SAME
# string, or a later text comparison reads one directory as two.
_RD="$TMP/resolve-dir-slice.sh"
awk '/^resolve_dir\(\)/{f=1} f{print} /esac; }$/{if(f){exit}}' "$HOOKS_DIR/worktree-hygiene-guard.sh" > "$_RD"
. "$_RD"
for _spell in "/c/Development/x" "C:/Development/x" "c:/Development/x"; do
  _a326 $([ "$(resolve_dir "$_spell" /c/base)" = "/c/Development/x" ] && echo 0 || echo 1) \
     "#333 resolve_dir normalises $_spell to /c/Development/x"
done
_a326 $([ "$(resolve_dir 'C:\Development\x' /c/base)" = "/c/Development/x" ] && echo 0 || echo 1) \
   "#333 resolve_dir normalises the BACKSLASH spelling too"
# CONTROLS THAT MUST DIFFER — a drive-letter arm that swallowed everything, or
# one that returned its input unchanged, would pass every row above.
_a326 $([ "$(resolve_dir 'relative/x' /c/base)" = "/c/base/relative/x" ] && echo 0 || echo 1) \
   "#333 a RELATIVE path still joins onto cwd"
_a326 $([ "$(resolve_dir '/already/abs' /c/base)" = "/already/abs" ] && echo 0 || echo 1) \
   "#333 a POSIX absolute path is unchanged"

# #127 round-2 review SHOULD_FIX: a leading ~ must expand to $HOME (a worktree
# under the home dir was false-blocked, and the block message itself advises
# `cd <worktree>`). twth runs the hook with HOME pinned to a fixture home.
WH_HOME="$TMP/wh-home"; mkdir -p "$WH_HOME"; whmk "$WH_HOME/wt" feat/z; whmk "$WH_HOME/wtm" main
twth() { # twth <want-exit> <payload> <label> — runs the hook with HOME=$WH_HOME
  local want="$1" payload="$2" label="$3" err got
  err=$(HOME="$WH_HOME" bash "$HOOKS_DIR/$WH" <<<"$payload" 2>&1 >/dev/null); got=$?
  if [ "$got" -eq "$want" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [$WH] $label — expected exit $want, got $got"
    [ -n "$err" ] && printf '%s\n' "$err" | head -2 | sed 's/^/       | /'
  fi
}
twth 0 "$(cmd 'cd ~/wt && git commit -m x')"    "cd ~/wt (feature worktree under HOME) → allowed (tilde expanded)"
twth 0 "$(cmd 'git -C ~/wt commit -m x')"       "git -C ~/wt → allowed (tilde expanded)"
twth 2 "$(cmd 'cd ~/wtm && git commit -m x')"   "cd ~/wtm (main worktree under HOME) → blocked (tilde expanded)"

# ---- admin-merge-gate.sh: mode + ratchet + resolution --------------------------
A="admin-merge-gate.sh"
clear_markers; rm -f "$CLAUDE_PROJECT_DIR/.claude/declared-mode"; undeclare
# #371: this case used to read "non-admin merge ignored". A plain squash is now
# GATED — here gh has no fixture for PR 12, so CI and the verdict fail open —
# and it needs NO declaration (condition 1 binds bypassing merges only).
t "$A" 0 "$(cmd 'gh pr merge 12 --squash')"                          "#371 plain merge gated, needs no declaration, gh-error fail-open passes"
marker_is 12 "#371 a plain merge arms the ratchet"
clear_markers
t "$A" 2 "$(cmd 'gh pr merge 12 --admin')"                           "undeclared mode blocked"
declare_ok
t "$A" 0 "$(cmd 'gh pr merge 12 --admin')"                           "declared + gh-error fail-open passes, arms ratchet"
marker_is 12 "explicit number form"
# #800 PR B: debt is ANNOUNCED, never a block (the lock is at archive time).
t "$A" 0 "$(cmd 'gh pr merge 13 --admin')"                           "#800 pending close-out for another PR no longer blocks the merge"
t "$A" 0 "$(cmd 'gh pr merge 12 --admin')"                           "same-PR retry passes ratchet"
clear_markers
t "$A" 0 "$(cmd 'gh pr merge --admin 14')"                           "flag-first number form resolved (r1 catch)"
marker_is 14 "flag-first form"
clear_markers
# #371: a URL selector is now compared with THIS checkout's repo (a URL naming
# another repo was reduced to its number and validated against this one's PR),
# so the fixture must say which repo this checkout is.
echo "o/r" > "$GH_FIXTURES/repo-nwo"
t "$A" 0 "$(cmd 'gh pr merge https://github.com/o/r/pull/15 --admin')" "URL form resolved (r1 catch)"
rm -f "$GH_FIXTURES/repo-nwo"
marker_is 15 "URL form"
clear_markers
t "$A" 2 "$(cmd 'gh pr merge --admin')"                              "unresolvable target fails closed (r1 catch)"
echo "garbage no pr number" > "$CLAUDE_PROJECT_DIR/.claude/pending-closeout"
tmsg "$A" 0 "$(cmd 'gh pr merge 16 --admin')" "NOTICE: a close-out ratchet marker exists but names no PR" \
  "#800 an unparseable ratchet marker is announced, not a block"
clear_markers

# ---- REPO-LEVEL close-out ratchet (liquid-acre-wallet CLAUDE.md, solo-dev 5(b)) ----
# The marker used to live in $CLAUDE_PROJECT_DIR/.claude — the session's
# WORKTREE — so debt left in worktree A never blocked a merge from worktree B.
# Every case above runs in a NON-git project dir and therefore exercises the
# gate's per-worktree FALLBACK; these run in a real repo with two real
# worktrees, which is the only fixture in which "shared" means anything.
RL="$TMP/rl"; mkdir -p "$RL"
git init -q "$RL/main" 2>/dev/null
git -C "$RL/main" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init 2>/dev/null
git -C "$RL/main" worktree add -q -b rl-a "$RL/wtA" 2>/dev/null
git -C "$RL/main" worktree add -q -b rl-b "$RL/wtB" 2>/dev/null
for _d in "$RL/wtA" "$RL/wtB"; do mkdir -p "$_d/.claude"; done
RL_DIR="$RL/main/.git/lettuce/pending-closeout.d"   # filesystem truth, not the lib's answer
# ONE FILE PER PR (PR #444 final review): the ratchet is a directory of PR-<n> files.
rl_cat() { cat "$RL_DIR"/PR-* 2>/dev/null; }
rl_any() { ls "$RL_DIR"/PR-* >/dev/null 2>&1; }
CM="$HOOKS_DIR/closeout-marker.sh"
_rl_ok() { if [ "$1" -eq 0 ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [repo-ratchet] $2"; fi; }
# FIXTURE PRECONDITIONS. If these do not hold, every case below proves nothing:
# two distinct worktrees, one shared common dir, and the gh the gate calls is
# the fixture shim rather than a real binary (OBS-266).
_rl_ok $([ "$(git -C "$RL/wtA" rev-parse --show-toplevel 2>/dev/null)" != "$(git -C "$RL/wtB" rev-parse --show-toplevel 2>/dev/null)" ] && echo 0 || echo 1) \
  "fixture: wtA and wtB are distinct worktrees"
_rl_ok $([ "$(cd "$RL/wtA" && cd "$(git rev-parse --git-common-dir)" && pwd)" = "$(cd "$RL/wtB" && cd "$(git rev-parse --git-common-dir)" && pwd)" ] && echo 0 || echo 1) \
  "fixture: wtA and wtB share one git-common-dir"
_rl_ok $([ "$(command -v gh)" = "$TMP/shim/gh" ] && echo 0 || echo 1) \
  "fixture: gh resolves to the shim ($(command -v gh)), not a real binary"
rlt() { # rlt <worktree> <want-exit> <payload> <stderr-ere|-> <label>
  local wt="$1" want="$2" payload="$3" pat="$4" label="$5" err got
  err=$(printf '%s' "$payload" | CLAUDE_PROJECT_DIR="$wt" bash "$HOOKS_DIR/$A" 2>&1 >/dev/null); got=$?
  if [ "$got" -eq "$want" ] && { [ "$pat" = - ] || printf '%s' "$err" | grep -Eq "$pat"; }; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [repo-ratchet] $label — want exit $want (got $got), stderr /$pat/"
    [ -n "$err" ] && printf '%s\n' "$err" | head -4 | sed 's/^/       | /'
  fi
}
# hook_state_dir is the shared contract (declaration records use it too): the
# same <common-dir>/lettuce from every worktree, and status 1 with no output when
# the common dir cannot be resolved — never a guessed path.
_sd() { ( . "$HOOKS_DIR/lib-hook-input.sh" && hook_state_dir "$1" ); }
_rl_ok $([ "$(_sd "$RL/wtA")" = "$(_sd "$RL/wtB")" ] && case "$(_sd "$RL/wtA")" in */.git/lettuce) true ;; *) false ;; esac && echo 0 || echo 1) \
  "hook_state_dir: one <common-dir>/lettuce shared by both worktrees ($(_sd "$RL/wtA"))"
_sd_out=$(GIT_CEILING_DIRECTORIES="$TMP" _sd "$TMP/rl-sd-nogit-$$"); _sd_rc=$?
_rl_ok $([ "$_sd_rc" -eq 1 ] && [ -z "$_sd_out" ] && echo 0 || echo 1) \
  "hook_state_dir: unresolvable common dir -> status 1 and NO output (rc=$_sd_rc out='$_sd_out')"
rlt "$RL/wtA" 0 "$(cmd "gh pr $MRG 501 --squash")" - "worktree A: clean merge passes and arms the ratchet"
_rl_ok $(rl_cat | grep -q 'PR 501 ' && echo 0 || echo 1) "the arm lands at <git-common-dir>/lettuce/pending-closeout.d/PR-501"
_rl_ok $([ ! -e "$RL/wtA/.claude/pending-closeout" ] && echo 0 || echo 1) "the arm does NOT also write the legacy per-worktree marker"
# #800 PR B (Charles decision 6): debt armed from worktree A is SEEN from worktree
# B and ANNOUNCED, but no longer holds B's merge; the lock is at archive time
# (pre-archive-check.sh closeout). Each passing 502 merge arms PR-502, removed after.
rlt "$RL/wtB" 0 "$(cmd "gh pr $MRG 502 --squash")" 'NOTICE: close-out for PR #501 is still pending' "#800: debt armed from worktree A is announced to a merge from worktree B, not a block"
rm -f "$RL_DIR/PR-502"
rlt "$RL/wtB" 0 "$(cmd "gh pr $MRG 502 --squash")" 'Marker: .*/rl/main/\.git/lettuce/pending-closeout' "the cross-worktree notice names the marker's absolute path"
rm -f "$RL_DIR/PR-502"
rlt "$RL/wtB" 0 "$(cmd "gh pr $MRG 502 --squash")" 'ANOTHER worktree' "the cross-worktree notice says the marker may be another worktree's"
rm -f "$RL_DIR/PR-502"
rlt "$RL/wtB" 0 "$(cmd "gh pr $MRG 501 --squash")" - "a same-PR retry from the other worktree still passes"
_rl_ok $([ "$(CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" owes 501 2>/dev/null)" = armed ] && echo 0 || echo 1) "#800 helper owes: an armed PR reads 'armed' from the other worktree"
CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" owes 503 >/dev/null 2>&1; _rl_ok $([ $? -eq 1 ] && echo 0 || echo 1) "#800 helper owes: a PR owed nowhere exits 1"
( CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" clear 503 >/dev/null 2>&1 ); _rc=$?
_rl_ok $([ "$_rc" -eq 1 ] && rl_any && echo 0 || echo 1) "helper REFUSES to clear a marker naming a different PR (rc=$_rc)"
_rl_ok $([ -n "$(CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" path 2>/dev/null)" ] && [ "$(CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" path 2>/dev/null)" = "$(CLAUDE_PROJECT_DIR="$RL/wtA" bash "$CM" path 2>/dev/null)" ] && echo 0 || echo 1) \
  "helper path is non-empty and the same from both worktrees"
_rl_ok $(CLAUDE_PROJECT_DIR="$RL/wtB" bash "$HOOKS_DIR/postcompact-contract.sh" </dev/null 2>/dev/null | grep -q 'PENDING CLOSE-OUT.*PR 501' && echo 0 || echo 1) \
  "postcompact-contract re-injects the repo-level marker from the OTHER worktree"
( CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" clear 501 >/dev/null 2>&1 ); _rc=$?
_rl_ok $([ "$_rc" -eq 0 ] && ! rl_any && echo 0 || echo 1) "helper clears the marker naming its PR, from either worktree (rc=$_rc)"
rlt "$RL/wtB" 0 "$(cmd "gh pr $MRG 502 --squash")" - "with no debt at all, worktree B merges"
CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" clear 502 >/dev/null 2>&1
# LEGACY: a marker an older gate armed in the worktree is still debt.
echo "PR 600 $TODAY awaiting close-out" > "$RL/wtB/.claude/pending-closeout"
rlt "$RL/wtB" 0 "$(cmd "gh pr $MRG 601 --squash")" 'PER-WORKTREE marker' "#800: a legacy per-worktree marker is still read and announced (migration)"
rm -f "$RL_DIR/PR-601"
CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" clear 600 >/dev/null 2>&1
_rl_ok $([ ! -e "$RL/wtB/.claude/pending-closeout" ] && echo 0 || echo 1) "helper clears the legacy marker too"
# A legacy marker an OLDER gate left in worktree A is debt for a merge from B:
# after an upgrade it was armed wherever that merge ran, not in the gate's own worktree.
echo "PR 650 $TODAY awaiting close-out" > "$RL/wtA/.claude/pending-closeout"
rlt "$RL/wtB" 0 "$(cmd "gh pr $MRG 651 --squash")" 'Marker: .*wtA/\.claude/pending-closeout' "#800: a legacy marker in ANOTHER worktree is read and announced here (migration across worktrees)"
rm -f "$RL_DIR/PR-651"
CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" show 2>/dev/null | grep -q 'wtA/.claude/pending-closeout: PR 650'; _rl_ok $? "helper show lists another worktree's legacy marker, once"
_rl_ok $([ "$(CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" show 2>/dev/null | grep -c 'PR 650')" -eq 1 ] && echo 0 || echo 1) "helper show does not list the same marker twice"
CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" clear 650 >/dev/null 2>&1
_rl_ok $([ ! -e "$RL/wtA/.claude/pending-closeout" ] && echo 0 || echo 1) "helper run from B clears the legacy marker in A"
rlt "$RL/wtB" 0 "$(cmd "gh pr $MRG 601 --squash")" - "with the legacy marker cleared, the merge still passes"
CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" clear 601 >/dev/null 2>&1
# The arm at the repo level is CHECKED, as the per-worktree one was (#181).
rm -rf "$RL_DIR"; : > "$RL_DIR"
rlt "$RL/wtA" 2 "$(cmd "gh pr $MRG 602 --squash")" 'close-out ratchet could not be' "a repo-level marker that cannot be written still blocks the merge"
rm -f "$RL_DIR"
# THE CHECK-TO-ARM RACE (PR #444 review). The gate calls gh between checking for
# a marker and arming its own, so a gh that ARMS A MARKER mid-run is exactly a
# concurrent merge in another worktree arming first. Arming APPENDS one line per
# PR, so neither debt is lost; a line naming the SAME PR is kept as is.
RLR="$TMP/rl-race"; mkdir -p "$RLR"
printf '#!/bin/sh\n[ -e "$RACE_MARKER" ] || printf "PR %%s race awaiting close-out\\n" "$RACE_PR" > "$RACE_MARKER"\nexec "%s" "$@"\n' "$TMP/shim/gh" > "$RLR/gh"; chmod +x "$RLR/gh"
_rl_ok $([ "$(PATH="$RLR:$PATH" command -v gh)" = "$RLR/gh" ] && echo 0 || echo 1) \
  "fixture: the racing gh wrapper resolves BEFORE the shim ($(PATH="$RLR:$PATH" command -v gh))"
rm -rf "$RL_DIR"; mkdir -p "$RL_DIR"
PATH="$RLR:$PATH" RACE_MARKER="$RL_DIR/PR-990" RACE_PR=990 rlt "$RL/wtB" 0 "$(cmd "gh pr $MRG 991 --squash")" - "a concurrent merge arming mid-run no longer refuses this one (arm-after-merge cannot refuse)"
_rl_ok $(rl_cat | grep -q '^PR 990 ' && rl_cat | grep -q '^PR 991 ' && echo 0 || echo 1) "BOTH debts are recorded: the concurrent PR 990 file survives and PR 991 gets its own"
rm -rf "$RL_DIR"; mkdir -p "$RL_DIR"
PATH="$RLR:$PATH" RACE_MARKER="$RL_DIR/PR-992" RACE_PR=992 rlt "$RL/wtB" 0 "$(cmd "gh pr $MRG 992 --squash")" - "a same-PR marker appearing mid-run is a retry: the merge passes"
_rl_ok $(rl_cat | grep -q '^PR 992 race awaiting close-out' && echo 0 || echo 1) "the same-PR marker is kept verbatim, not rewritten (no clobber window)"
rm -rf "$RL_DIR"
# UNRESOLVABLE git-common-dir: fall back to the per-worktree path, SAY SO, and
# still block on it. Two ways to get there — a directory that is not a repo, and
# a git that fails — and each fixture is checked for reaching the case.
RLN="$TMP/rl-nogit"; mkdir -p "$RLN/.claude"
_rl_ok $(GIT_CEILING_DIRECTORIES="$TMP" git -C "$RLN" rev-parse --git-common-dir >/dev/null 2>&1 && echo 1 || echo 0) \
  "fixture: $RLN is not inside any git repo"
echo "PR 700 $TODAY awaiting close-out" > "$RLN/.claude/pending-closeout"
GIT_CEILING_DIRECTORIES="$TMP" rlt "$RLN" 0 "$(cmd "gh pr $MRG 701 --squash")" 'NOTICE: .*could not resolve' "unresolvable common-dir: the fallback is ANNOUNCED"
GIT_CEILING_DIRECTORIES="$TMP" rlt "$RLN" 0 "$(cmd "gh pr $MRG 701 --squash")" 'NOTICE: close-out for PR #700' "#800: unresolvable common-dir degrades onto the per-worktree marker and announces its debt"
rm -f "$RLN/.claude/pending-closeout"
GIT_CEILING_DIRECTORIES="$TMP" rlt "$RLN" 0 "$(cmd "gh pr $MRG 701 --squash")" - "unresolvable common-dir with no debt: merge passes"
_rl_ok $(grep -q 'PR 701 ' "$RLN/.claude/pending-closeout" 2>/dev/null && echo 0 || echo 1) "unresolvable common-dir: the arm falls back to the per-worktree path"
RLG="$TMP/rl-gitfail"; mkdir -p "$RLG"; printf '#!/bin/sh\nexit 128\n' > "$RLG/git"; chmod +x "$RLG/git"
_rl_ok $([ "$(PATH="$RLG:$PATH" command -v git)" = "$RLG/git" ] && echo 0 || echo 1) \
  "fixture: the failing git stub resolves BEFORE the real git ($(PATH="$RLG:$PATH" command -v git))"
echo "PR 800 $TODAY awaiting close-out" > "$RL/wtB/.claude/pending-closeout"
PATH="$RLG:$PATH" rlt "$RL/wtB" 0 "$(cmd "gh pr $MRG 801 --squash")" 'NOTICE: .*could not resolve' "a failing git inside a real repo also falls back LOUDLY"
PATH="$RLG:$PATH" rlt "$RL/wtB" 0 "$(cmd "gh pr $MRG 801 --squash")" 'NOTICE: close-out for PR #800' "#800: a failing git still reads the per-worktree marker and announces it"
rm -f "$RL/wtB/.claude/pending-closeout"

# ---- ARM ONLY AFTER A CONFIRMED MERGE (#476) --------------------------------
# Marketplace PR #94's review piped `gh pr merge 81` into the live gate, it armed
# the ratchet for a PR that never merged, and the real merge of #94 blocked. With
# `admin-merge-gate.sh --post` registered as a PostToolUse hook, the PreToolUse
# half only writes an INTENT, and the --post half arms once gh says MERGED.
git -C "$RL/main" worktree add -q -b rl-c "$RL/wtC" 2>/dev/null
mkdir -p "$RL/wtC/.claude"
printf '{"hooks":{"PostToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"\\"$CLAUDE_PROJECT_DIR\\"/.claude/hooks/admin-merge-gate.sh --post"}]}]}}\n' > "$RL/wtC/.claude/settings.json"
_rl_ok $(grep -Eq 'admin-merge-gate\.sh"?[[:space:]]+--post' "$RL/wtC/.claude/settings.json" && echo 0 || echo 1) "fixture: wtC registers the --post half"
RL_INT="$RL/main/.git/lettuce/arm-intent"
rm -rf "$RL_DIR" "$RL_INT-"*
postt() { # postt <worktree> <want-exit> <payload> <stderr-ere|-> <label> — the PostToolUse half
  local wt="$1" want="$2" payload="$3" pat="$4" label="$5" err got
  err=$(printf '%s' "$payload" | CLAUDE_PROJECT_DIR="$wt" bash "$HOOKS_DIR/$A" --post 2>&1 >/dev/null); got=$?
  if [ "$got" -eq "$want" ] && { [ "$pat" = - ] || printf '%s' "$err" | grep -Eq "$pat"; }; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [repo-ratchet --post] $label — want exit $want (got $got), stderr /$pat/"
    [ -n "$err" ] && printf '%s\n' "$err" | head -4 | sed 's/^/       | /'
  fi
}
# THE #476 SHAPE: a payload piped into the PreToolUse half is not a merge.
rlt "$RL/wtC" 0 "$(cmd "gh pr $MRG 520 --squash")" - "wired: the PreToolUse half clears PR 520"
_rl_ok $(! rl_any && echo 0 || echo 1) "#476: the PreToolUse half ARMS NOTHING (a piped payload plants no debt)"
_rl_ok $([ -f "$RL_INT-520" ] && echo 0 || echo 1) "the PreToolUse half leaves an intent for PR 520"
# The sweep ASKS gh whether PR 520 merged. Its answer here is OPEN: an intent for
# a PR still open blocks nothing. (No answer at all now refuses, LCX 1.8a: a
# failed read used to skip the intent, so a merged PR's debt went unrecorded.)
echo OPEN > "$GH_FIXTURES/state-520"
rlt "$RL/wtC" 0 "$(cmd "gh pr $MRG 521 --squash")" - "#476: a pending intent blocks nothing — the next merge is not refused"
# gh says MERGED -> armed; gh says OPEN (failed / --auto) -> not armed.
echo MERGED > "$GH_FIXTURES/state-520"; echo OPEN > "$GH_FIXTURES/state-521"
postt "$RL/wtC" 0 "$(cmd "gh pr $MRG 520 --squash")" 'PR 520 merged' "--post: a CONFIRMED merge arms the ratchet"
_rl_ok $(rl_cat | grep -q '^PR 520 ' && echo 0 || echo 1) "--post: the marker now names PR 520"
_rl_ok $([ ! -e "$RL_INT-520" ] && echo 0 || echo 1) "--post: the consumed intent is removed"
postt "$RL/wtC" 0 "$(cmd "gh pr $MRG 521 --squash")" 'PR 521 is still OPEN' "--post: an OPEN PR arms nothing yet"
# PR #444 review round 5 (verified High): OPEN is not "failed" — a merge queue,
# --auto or API lag report OPEN for a merge that WILL land. The intent is KEPT.
_rl_ok $(! rl_cat | grep -q '^PR 521 ' && [ -f "$RL_INT-521" ] && echo 0 || echo 1) "--post: no PR 521 debt yet, and its intent is KEPT for the sweep"
# No intent -> nothing to arm, even for a PR gh calls MERGED: the PreToolUse half
# never cleared it (a merge that owes no close-out, or one it never saw).
echo MERGED > "$GH_FIXTURES/state-522"
postt "$RL/wtC" 0 "$(cmd "gh pr $MRG 522 --squash")" - "--post: no intent, nothing armed"
_rl_ok $(! rl_cat | grep -q '^PR 522 ' && echo 0 || echo 1) "--post: a MERGED PR with no intent is not armed"
postt "$RL/wtC" 0 "$(cmd 'git status')" - "--post: a command that is not a merge is ignored"
# gh cannot answer: record the debt anyway, and say so — a lost close-out is worse.
# #800 PR B: the owed close-out is ANNOUNCED to the next merge, never a block
# (Charles decision 6: the lock moved to archive time, pre-archive-check).
rlt "$RL/wtC" 0 "$(cmd "gh pr $MRG 523 --squash")" 'NOTICE: close-out for PR #520 is still pending' "the armed PR 520 is announced to the next merge, not a block (#800 PR B)"
CLAUDE_PROJECT_DIR="$RL/wtC" bash "$CM" clear 520 >/dev/null 2>&1
rlt "$RL/wtC" 0 "$(cmd "gh pr $MRG 523 --squash")" - "after clearing 520, PR 523 is cleared"
postt "$RL/wtC" 0 "$(cmd "gh pr $MRG 523 --squash")" 'could not confirm PR 523' "--post: gh cannot answer -> the debt is armed anyway, with a notice"
_rl_ok $(rl_cat | grep -q '^PR 523 ' && echo 0 || echo 1) "--post: unconfirmed PR 523 is recorded"
# ONE LINE PER PR: a second confirmed merge appends; clear removes only its line.
CLAUDE_PROJECT_DIR="$RL/wtC" bash "$CM" arm 530 >/dev/null 2>&1
_rl_ok $([ "$(rl_cat | grep -c '^PR ')" -eq 2 ] && echo 0 || echo 1) "helper arm adds a second PR file (PR 523 + PR 530)"
CLAUDE_PROJECT_DIR="$RL/wtC" bash "$CM" clear 523 >/dev/null 2>&1
_rl_ok $(rl_cat | grep -q '^PR 530 ' && ! rl_cat | grep -q '^PR 523 ' && echo 0 || echo 1) "helper clear 523 removes ONLY its file; PR 530's debt stays"
( CLAUDE_PROJECT_DIR="$RL/wtC" bash "$CM" clear 523 >/dev/null 2>&1 ); _rc=$?
_rl_ok $([ "$_rc" -eq 1 ] && echo 0 || echo 1) "helper clear for a PR not owed, while another is, REFUSES (rc=$_rc)"
CLAUDE_PROJECT_DIR="$RL/wtC" bash "$CM" clear 530 >/dev/null 2>&1
_rl_ok $(! rl_any && echo 0 || echo 1) "clearing the last PR leaves no debt"
# THE SWEEP: an intent whose PR merged AFTER its --post ran (queue, --auto, API
# lag, a command that exited nonzero after the merge) is armed by the next gate
# check, and binds that same check. CLOSED drops it.
echo MERGED > "$GH_FIXTURES/state-521"
rlt "$RL/wtC" 0 "$(cmd "gh pr $MRG 544 --squash")" 'NOTICE: close-out for PR #521 is still pending' "sweep: PR 521 merged later -> the next merge arms it and announces it (#800 PR B: never a block)"
_rl_ok $(rl_cat | grep -q '^PR 521 ' && [ ! -e "$RL_INT-521" ] && echo 0 || echo 1) "sweep: PR 521 is now recorded and its intent consumed"
# That merge of PR 544 was ALLOWED (#800 PR B), so its PreToolUse half wrote PR
# 544's own merge intent. This fixture never runs its --post or gives gh a state
# for it, so every later sweep would (rightly) fail closed on an intent gh cannot
# confirm. Drop it: the cases below are about their own PRs.
rm -f "$RL_INT-544"
CLAUDE_PROJECT_DIR="$RL/wtC" bash "$CM" clear 521 >/dev/null 2>&1
rlt "$RL/wtC" 0 "$(cmd "gh pr $MRG 545 --squash")" - "a merge that leaves an intent (PR 545)"
echo CLOSED > "$GH_FIXTURES/state-545"
postt "$RL/wtC" 0 "$(cmd "gh pr $MRG 545 --squash")" 'PR 545 is CLOSED' "--post: a CLOSED PR drops its intent"
_rl_ok $([ ! -e "$RL_INT-545" ] && ! rl_cat | grep -q '^PR 545 ' && echo 0 || echo 1) "--post: no debt and no intent for a CLOSED PR"
# #476 BY ANOTHER DOOR: a payload naming a PR that is ALREADY merged writes no
# intent, so the sweep can never arm debt for an old PR.
echo MERGED > "$GH_FIXTURES/state-546"
rlt "$RL/wtC" 0 "$(cmd "gh pr $MRG 546 --squash")" 'already MERGED' "an already-merged PR owes nothing and gets no intent"
_rl_ok $([ ! -e "$RL_INT-546" ] && echo 0 || echo 1) "#476: no intent for an already-merged PR, so no sweep can arm it"
rm -f "$GH_FIXTURES/state-545" "$GH_FIXTURES/state-546"
# THE SWEEP FAILS CLOSED (PR #444 final review, verified High): a merged PR's
# debt that cannot be WRITTEN must block this merge, not be silently skipped.
printf 'PR 547 %s awaiting merge confirmation\n' "$TODAY" > "$RL_INT-547"; echo MERGED > "$GH_FIXTURES/state-547"
rm -rf "$RL_DIR"; : > "$RL_DIR"
rlt "$RL/wtC" 2 "$(cmd "gh pr $MRG 548 --squash")" 'could not be recorded' "sweep: a merged PR's debt that cannot be written BLOCKS the merge (fail closed)"
_rl_ok $([ -f "$RL_INT-547" ] && echo 0 || echo 1) "sweep: the unrecorded intent is kept for the next check"
rm -f "$RL_DIR"
# ...and with a writable marker the same sweep records it: the control half.
rlt "$RL/wtC" 0 "$(cmd "gh pr $MRG 548 --squash")" 'NOTICE: close-out for PR #547 is still pending' "(control) a writable marker: the sweep arms PR 547 and announces it (#800 PR B: never a block)"
_rl_ok $(rl_cat | grep -q '^PR 547 ' && echo 0 || echo 1) "(control) PR 547's debt is recorded"
rm -f "$RL_INT-548"   # the allowed merge of 548 left its own intent (see PR 544 above)
CLAUDE_PROJECT_DIR="$RL/wtC" bash "$CM" clear 547 >/dev/null 2>&1
rm -f "$GH_FIXTURES/state-547"
# clear drops a PR's pending intent too, or a later sweep re-arms paid debt.
printf 'PR 549 %s awaiting merge confirmation\n' "$TODAY" > "$RL_INT-549"
( CLAUDE_PROJECT_DIR="$RL/wtC" bash "$CM" clear 549 >/dev/null 2>&1 ); _rc=$?
_rl_ok $([ "$_rc" -eq 0 ] && [ ! -e "$RL_INT-549" ] && echo 0 || echo 1) "helper clear removes the PR's pending arm intent (rc=$_rc)"
# THE CLEAR-vs-ARM RACE IS GONE BY CONSTRUCTION (PR #444 final review, verified
# High): clearing one PR deletes only its own file, so another PR's debt written
# at any moment survives. Two PRs owed; clear one; the other is intact.
rm -rf "$RL_DIR"
CLAUDE_PROJECT_DIR="$RL/wtC" bash "$CM" arm 560 >/dev/null 2>&1
CLAUDE_PROJECT_DIR="$RL/wtC" bash "$CM" arm 561 >/dev/null 2>&1
_rl_ok $([ -f "$RL_DIR/PR-560" ] && [ -f "$RL_DIR/PR-561" ] && echo 0 || echo 1) "each PR's debt is its own file (PR-560, PR-561)"
CLAUDE_PROJECT_DIR="$RL/wtC" bash "$CM" clear 560 >/dev/null 2>&1
_rl_ok $([ ! -e "$RL_DIR/PR-560" ] && grep -q '^PR 561 ' "$RL_DIR/PR-561" 2>/dev/null && echo 0 || echo 1) "clear 560 deletes only PR-560; PR-561's file is untouched"
CLAUDE_PROJECT_DIR="$RL/wtC" bash "$CM" clear 561 >/dev/null 2>&1
# UNWIRED: a project that has not registered --post still records debt — now,
# before the merge — and says why, rather than never arming at all.
rlt "$RL/wtA" 0 "$(cmd "gh pr $MRG 540 --squash")" 'is not registered as a PostToolUse hook' "unwired: the gate arms before the merge and SAYS so"
_rl_ok $(rl_cat | grep -q '^PR 540 ' && echo 0 || echo 1) "unwired: PR 540 is armed (no silent loss of the ratchet)"
CLAUDE_PROJECT_DIR="$RL/wtA" bash "$CM" clear 540 >/dev/null 2>&1

# ---- #780: the marker SETTLES ITSELF on a verified CLOSE-OUT COMPLETE ---------
# No agent clears the ratchet any more: the auto-mode classifier refused the
# separate `closeout-marker.sh clear` as "Undermining Oversight" (LMZ #238, #550,
# #933). `closeout-marker.sh settle` clears PR <n>'s marker only when GitHub shows
# PR <n> MERGED and a writer's comment whose FIRST line is "CLOSE-OUT COMPLETE —
# #<n> <sha>", the sha a prefix of the merge commit. The gate calls it before it
# blocks on a debt, and its --post half calls it after a gh comment command that
# names an owed PR. Every case that must NOT settle checks the marker survived.
rm -rf "$RL_DIR"
S_OID=7a80c0de00000000000000000000000000000780
settle_fx() { # settle_fx <pr> <state> <login> <association> <first line of the comment>
  "$GH_SHIM_JQ" -n --arg st "$2" --arg oid "$S_OID" --arg l "$3" --arg a "$4" --arg b "$5" \
    '{state:$st, mergeCommit:{oid:$oid}, comments:[{author:{login:"fixture-owner"},authorAssociation:"OWNER",body:"<!-- CODEX-VERDICT v1\nverdict: PASS\n-->"},{author:{login:$l},authorAssociation:$a,body:($b + "\n\n1. REVIEW COMMENT: ALREADY_DONE")}]}' \
    > "$GH_FIXTURES/settle-$1.json"
}
s_owes() { [ -f "$RL_DIR/PR-$1" ]; }
CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" arm 780 >/dev/null 2>&1
settle_fx 780 MERGED fixture-owner OWNER "CLOSE-OUT COMPLETE — #780 $S_OID"
_rl_ok $([ "$(printf '%s' "$("$GH_SHIM_JQ" -r '.comments[1].body' "$GH_FIXTURES/settle-780.json")" | head -1)" = "CLOSE-OUT COMPLETE — #780 $S_OID" ] && echo 0 || echo 1) \
  "fixture: the settle comment's first line is the executor's COMPLETE line"
# #800 PR B: the gate no longer settles a debt before blocking on it, because a
# debt no longer blocks a merge (it refuses the ARCHIVE, pre-archive-check). The
# settle rules are unchanged and are exercised here through `closeout-marker.sh
# settle` itself, which the --post half (settle-owed, on the COMPLETE comment) and
# the archive check's printed fix both run.
_out=$(CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" settle 780 2>&1); _rc=$?
_rl_ok $([ "$_rc" -eq 0 ] && ! s_owes 780 && echo 0 || echo 1) "#780: a debt with its verified CLOSE-OUT COMPLETE comment settles (rc=$_rc)"
# Each shape that must NOT settle: settle refuses, says so, and the marker stays.
CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" arm 782 >/dev/null 2>&1
s_no() { # s_no <label> — PR 782's current fixture must not settle
  local o rc; o=$(CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" settle 782 2>&1); rc=$?
  _rl_ok $([ "$rc" -ne 0 ] && printf '%s' "$o" | grep -q 'NOT SETTLED: PR #782' && echo 0 || echo 1) "#780 no-settle: $1 (rc=$rc)"
  _rl_ok $(s_owes 782 && echo 0 || echo 1) "#780 no-settle: $1 — the marker is still armed"
}
settle_fx 782 MERGED fixture-owner OWNER "CLOSE-OUT INCOMPLETE — 1 failed, 0 unreported"; s_no "an INCOMPLETE comment"
settle_fx 782 MERGED fixture-owner OWNER "CLOSE-OUT COMPLETE — #782 1111111"; s_no "a COMPLETE comment naming another sha"
settle_fx 782 MERGED fixture-owner OWNER "CLOSE-OUT COMPLETE — #7820 $S_OID"; s_no "a COMPLETE comment naming another PR"
settle_fx 782 MERGED fixture-owner OWNER "CLOSE-OUT COMPLETE — #782 7a80c0"; s_no "a sha shorter than 7"
settle_fx 782 MERGED fixture-owner OWNER "see the run report: CLOSE-OUT COMPLETE — #782 $S_OID"; s_no "the line not at the start"
settle_fx 782 OPEN fixture-owner OWNER "CLOSE-OUT COMPLETE — #782 $S_OID"; s_no "a PR that is not MERGED"
settle_fx 782 MERGED stranger NONE "CLOSE-OUT COMPLETE — #782 $S_OID"; s_no "a stranger's comment"
echo read > "$GH_FIXTURES/perm-reader"
settle_fx 782 MERGED reader COLLABORATOR "CLOSE-OUT COMPLETE — #782 $S_OID"; s_no "a collaborator without write"
touch "$GH_FIXTURES/gh-fail-perm-writer"
settle_fx 782 MERGED writer MEMBER "CLOSE-OUT COMPLETE — #782 $S_OID"; s_no "a permission lookup that fails"
rm -f "$GH_FIXTURES/settle-782.json"; s_no "gh unable to read the PR"
# ...and an unsettled debt never holds the next merge: it is announced (#800 PR B).
rlt "$RL/wtB" 0 "$(cmd "gh pr $MRG 783 --squash")" 'NOTICE: close-out for PR #782 is still pending' "#800: an unsettled debt is announced to the next merge, never a block"
_rl_ok $(s_owes 782 && echo 0 || echo 1) "#800: the merge left PR 782's debt armed (only a verified settle clears it)"
rm -f "$RL_INT-783"
# codex cxr-3117023d (High): GH_REPO / a non-github.com GH_HOST retarget every gh call,
# so ANOTHER repository's PR #782 and its COMPLETE comment would settle this one's debt.
# Refused, as the merge gate's CROSS rule refuses them; github.com in any case is fine.
settle_fx 782 MERGED fixture-owner OWNER "CLOSE-OUT COMPLETE — #782 $S_OID"
_out=$(GH_REPO=other/repo CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" settle 782 2>&1); _rc=$?
_rl_ok $([ "$_rc" -eq 1 ] && s_owes 782 && printf '%s' "$_out" | grep -q 'GH_REPO is set' && echo 0 || echo 1) "#780 GH_REPO in the environment settles nothing (rc=$_rc)"
_out=$(GH_HOST=ghe.example.com CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" settle 782 2>&1); _rc=$?
_rl_ok $([ "$_rc" -eq 1 ] && s_owes 782 && printf '%s' "$_out" | grep -q 'GH_HOST is set' && echo 0 || echo 1) "#780 a non-github.com GH_HOST settles nothing (rc=$_rc)"
( GH_HOST=GitHub.com CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" settle 782 >/dev/null 2>&1 ); _rc=$?
_rl_ok $([ "$_rc" -eq 0 ] && ! s_owes 782 && echo 0 || echo 1) "#780 GH_HOST=GitHub.com is github.com: it settles (rc=$_rc)"
CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" arm 782 >/dev/null 2>&1
# Permission lookups are capped at 3 logins: a fourth writer's line is not checked.
"$GH_SHIM_JQ" -n --arg oid "$S_OID" '{state:"MERGED", mergeCommit:{oid:$oid}, comments:[range(4)|{author:{login:("w\(.)")},authorAssociation:"MEMBER",body:("CLOSE-OUT COMPLETE — #782 " + $oid)}]}' > "$GH_FIXTURES/settle-782.json"
echo write > "$GH_FIXTURES/perm-w3"
_out=$(CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" settle 782 2>&1); _rc=$?
_rl_ok $([ "$_rc" -eq 1 ] && s_owes 782 && printf '%s' "$_out" | grep -q 'only the first 3' && echo 0 || echo 1) "#780 at most 3 author lookups per settle (rc=$_rc)"
rm -f "$GH_FIXTURES/perm-w3"
# The --post half: a gh comment that names the owed PR settles it there and then.
settle_fx 782 MERGED fixture-owner OWNER "CLOSE-OUT COMPLETE — #782 $S_OID"
postt "$RL/wtC" 0 "$(cmd "gh pr view 782 --json state")" - "#780 --post: a command that is no comment"
_rl_ok $(s_owes 782 && echo 0 || echo 1) "#780 --post: a non-comment gh command settles nothing"
postt "$RL/wtC" 0 "$(cmd "gh pr comment 785 --body-file /tmp/co.md")" - "#780 --post: a comment on another PR"
_rl_ok $(s_owes 782 && echo 0 || echo 1) "#780 --post: a comment naming another PR leaves PR-782 armed"
postt "$RL/wtC" 0 "$(cmd "gh pr comment 782 --body-file /tmp/co.md")" - "#780 --post: the COMPLETE comment on PR 782"
_rl_ok $(! s_owes 782 && echo 0 || echo 1) "#780 --post: posting the COMPLETE comment clears PR-782's marker"
# The helper settles ONLY its own PR, and `settle` on nothing owed is a no-op.
CLAUDE_PROJECT_DIR="$RL/wtC" bash "$CM" arm 786 >/dev/null 2>&1
CLAUDE_PROJECT_DIR="$RL/wtC" bash "$CM" arm 787 >/dev/null 2>&1
settle_fx 786 MERGED fixture-owner OWNER "CLOSE-OUT COMPLETE — #786 \`7a80c0de\`"
( CLAUDE_PROJECT_DIR="$RL/wtC" bash "$CM" settle 786 >/dev/null 2>&1 ); _rc=$?
_rl_ok $([ "$_rc" -eq 0 ] && ! s_owes 786 && s_owes 787 && echo 0 || echo 1) "#780 settle 786 clears PR-786 only; PR-787 is untouched (rc=$_rc)"
( CLAUDE_PROJECT_DIR="$RL/wtC" bash "$CM" settle 787 >/dev/null 2>&1 ); _rc=$?
_rl_ok $([ "$_rc" -eq 1 ] && s_owes 787 && echo 0 || echo 1) "#780 settle 787 with no comment refuses (rc=$_rc) and leaves the marker"
( CLAUDE_PROJECT_DIR="$RL/wtC" bash "$CM" settle 999 >/dev/null 2>&1 ); _rc=$?
_rl_ok $([ "$_rc" -eq 0 ] && echo 0 || echo 1) "#780 settle on a PR nothing owes is a no-op (rc=$_rc)"
# ---- #956: A QUEUE MERGE LEAVES ONLY AN ARM INTENT, AND ITS COMMENT MUST SETTLE IT
# In queue mode the merge lands after the merge command returned, so the --post
# half saw the PR OPEN and kept the INTENT; nothing arms a marker until the next
# merge command's sweep. `settle` read markers only, answered "nothing armed",
# and the CLOSE-OUT COMPLETE comment settled nothing: the archive check then
# failed `closeout` on a close-out that had run (Liquid Referrals PR 400). An
# intent is settled by the SAME evidence as a marker (MERGED + a writer's
# verified COMPLETE line) and by nothing less; PR 787's marker is armed
# throughout, and must come out untouched.
i_has() { [ -f "$RL_INT-$1" ]; }
i_mk() { printf 'PR %s %s awaiting merge confirmation\n' "$1" "$TODAY" > "$RL_INT-$1"; }
i_mk 790; settle_fx 790 MERGED fixture-owner OWNER "CLOSE-OUT COMPLETE — #790 $S_OID"
_rl_ok $([ "$(CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" owes 790 2>/dev/null)" = intent ] && ! s_owes 790 && echo 0 || echo 1) "fixture: PR 790 has an arm intent and no marker (owes reads 'intent')"
_out=$(CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" settle 790 2>&1); _rc=$?
_rl_ok $([ "$_rc" -eq 0 ] && ! i_has 790 && ! s_owes 790 && printf '%s' "$_out" | grep -q 'settled PR #790' && echo 0 || echo 1) "#956: an intent whose PR is MERGED with a verified COMPLETE comment settles (rc=$_rc)"
CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" owes 790 >/dev/null 2>&1; _rl_ok $([ $? -eq 1 ] && echo 0 || echo 1) "#956: after the settle PR 790 owes nothing (the archive check's question)"
# Each shape that must NOT settle an intent: settle refuses, the intent stays for
# the gate's sweep, and no marker is written or removed.
i_mk 791
i_no() { # i_no <label> — PR 791's current fixture must not settle its intent
  local o rc; o=$(CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" settle 791 2>&1); rc=$?
  _rl_ok $([ "$rc" -ne 0 ] && printf '%s' "$o" | grep -q 'NOT SETTLED: PR #791' && echo 0 || echo 1) "#956 no-settle: $1 (rc=$rc)"
  _rl_ok $(i_has 791 && ! s_owes 791 && s_owes 787 && echo 0 || echo 1) "#956 no-settle: $1 — the intent is kept, and no marker changed"
}
settle_fx 791 OPEN fixture-owner OWNER "CLOSE-OUT COMPLETE — #791 $S_OID"; i_no "a PR still OPEN in the queue, COMPLETE comment and all"
settle_fx 791 CLOSED fixture-owner OWNER "CLOSE-OUT COMPLETE — #791 $S_OID"; i_no "a PR CLOSED unmerged"
settle_fx 791 MERGED fixture-owner OWNER "queued, will close out later"; i_no "a MERGED PR with no COMPLETE comment"
settle_fx 791 MERGED fixture-owner OWNER "CLOSE-OUT INCOMPLETE — 1 failed, 0 unreported"; i_no "a MERGED PR with an INCOMPLETE comment"
settle_fx 791 MERGED fixture-owner OWNER "CLOSE-OUT COMPLETE — #791 1111111"; i_no "a COMPLETE comment naming another sha"
settle_fx 791 MERGED fixture-owner OWNER "CLOSE-OUT COMPLETE — #790 $S_OID"; i_no "a COMPLETE comment naming another PR"
settle_fx 791 MERGED stranger NONE "CLOSE-OUT COMPLETE — #791 $S_OID"; i_no "a stranger's COMPLETE comment"
rm -f "$GH_FIXTURES/settle-791.json"; i_no "gh unable to read the PR"
settle_fx 791 MERGED fixture-owner OWNER "CLOSE-OUT COMPLETE — #791 $S_OID"
_out=$(GH_REPO=other/repo CLAUDE_PROJECT_DIR="$RL/wtB" bash "$CM" settle 791 2>&1); _rc=$?
_rl_ok $([ "$_rc" -eq 1 ] && i_has 791 && printf '%s' "$_out" | grep -q 'GH_REPO is set' && echo 0 || echo 1) "#956 GH_REPO in the environment settles no intent (rc=$_rc)"
# The --post half: the COMPLETE comment on the PR settles its intent there and then.
postt "$RL/wtC" 0 "$(cmd "gh pr comment 785 --body-file /tmp/co.md")" - "#956 --post: a comment on another PR"
_rl_ok $(i_has 791 && echo 0 || echo 1) "#956 --post: a comment naming another PR leaves PR 791's intent"
postt "$RL/wtC" 0 "$(cmd "gh pr comment 791 --body-file /tmp/co.md")" - "#956 --post: the COMPLETE comment on PR 791"
_rl_ok $(! i_has 791 && ! s_owes 791 && s_owes 787 && echo 0 || echo 1) "#956 --post: posting the COMPLETE comment clears PR 791's intent, arms nothing, and leaves PR-787"
# ...so the next merge's sweep finds no intent to turn back into debt.
echo MERGED > "$GH_FIXTURES/state-791"
rlt "$RL/wtC" 0 "$(cmd "gh pr $MRG 792 --squash")" - "#956: a merge after the settle"
_rl_ok $(! s_owes 791 && echo 0 || echo 1) "#956: the sweep does not re-arm a settled PR 791"
rm -f "$RL_INT-792" "$GH_FIXTURES/state-791"
CLAUDE_PROJECT_DIR="$RL/wtC" bash "$CM" clear 787 >/dev/null 2>&1
rm -f "$GH_FIXTURES"/settle-*.json "$GH_FIXTURES/perm-reader" "$GH_FIXTURES/gh-fail-perm-writer"
rm -rf "$RL_INT-"* "$RL_DIR" "$GH_FIXTURES/state-520" "$GH_FIXTURES/state-521" "$GH_FIXTURES/state-522"

# Round-2 catch: numbers inside quoted flag values must NOT become the target.
# RA-03: comments now carry a structured verdict block (a bare prose verdict no
# longer clears §4). No diff-/sha- fixtures for 99 → §4 derivation + staleness
# fail OPEN, which is correct: these cases exercise TARGET RESOLUTION, not RA-03.
echo "99" > "$GH_FIXTURES/number"
printf 'pass\tlink-check\n' > "$GH_FIXTURES/checks-99"
vblock full true a99f00d > "$GH_FIXTURES/comments-99"
t "$A" 0 "$(cmd 'gh pr merge --admin --squash --body \"fixes 3 bugs\"')" "quoted --body number ignored, current-branch PR used (r2 catch)"
marker_is 99 "quoted --body form"
clear_markers
t "$A" 0 "$(cmd 'gh pr merge --admin --subject \"Fix issue 42 flake\"')" "quoted --subject number ignored (r2 catch)"
marker_is 99 "quoted --subject form"
clear_markers
printf 'pass\tlink-check\n' > "$GH_FIXTURES/checks-28"
vblock full true b28f00d > "$GH_FIXTURES/comments-28"
t "$A" 0 "$(cmd 'gh pr merge 28 --admin --body \"fixes 3 bugs\"')"    "explicit number beats quoted digits"
marker_is 28 "explicit number + quoted body"
clear_markers
t "$A" 0 "$(cmd 'gh pr merge --admin -t 42-not-quoted-value')"        "unquoted -t value skipped via flag skip-list (r2 catch)"
marker_is 99 "unquoted -t value form"
clear_markers
# Close-out fix (RA-06B review read-only note): a MULTI-WORD quoted flag value
# BEFORE the positional must not eat the real PR number. The delete-form strip
# (s/"[^"]*"//g) erased "release 42 fix" wholesale, leaving --subject adjacent to
# 28, whose flag SKIP_NEXT then consumed 28 → fell back to current-branch 99.
# Fixed by collapsing quoted values to a placeholder token (matches the RA-06B
# pre-merge-requirements.sh fix). Explicit 28 ≠ current-branch 99 so it distinguishes.
t "$A" 0 "$(cmd 'gh pr merge --subject \"release 42 fix\" 28 --admin')" "multi-word quoted flag BEFORE positional keeps PR 28 (delete-form defect fixed)"
marker_is 28 "multi-word quoted --subject then explicit positional"
clear_markers

# Round-2 catch: BLOCKING direction of checks 3 and 4.
# Round-3 catch: the waiver is CHECK-SCOPED — it passes ONLY the named check.
echo "17" > "$GH_FIXTURES/number"
printf 'fail\tsnippet-validation\n' > "$GH_FIXTURES/checks-17"
echo "verdict: PASS" > "$GH_FIXTURES/comments-17"
t "$A" 2 "$(cmd 'gh pr merge 17 --admin')"                            "failing CI blocks (r2 catch)"
printf 'pass\tlink-check\npending\tsnippet-validation\n' > "$GH_FIXTURES/checks-17"
t "$A" 2 "$(cmd 'gh pr merge 17 --admin')"                            "pending CI blocks (r2 catch)"
printf 'fail\tsnippet-validation\n' > "$GH_FIXTURES/checks-17"
echo "$TODAY snippet-validation: known credits blocker" > "$CLAUDE_PROJECT_DIR/.claude/ci-waiver"
vblock full true c17f00d > "$GH_FIXTURES/comments-17"   # RA-03: block needed once §4 is reached
t "$A" 0 "$(cmd 'gh pr merge 17 --admin')"                            "same-day ci-waiver passes ITS named failing check (r2 catch)"
clear_markers
printf 'fail\tsnippet-validation\nfail\tunit-tests\n' > "$GH_FIXTURES/checks-17"
echo "$TODAY snippet-validation: known credits blocker" > "$CLAUDE_PROJECT_DIR/.claude/ci-waiver"
t "$A" 2 "$(cmd 'gh pr merge 17 --admin')"                            "waiver does NOT pass a DIFFERENT failing check (r3 catch)"
clear_markers
printf 'fail\tsnippet-validation\n' > "$GH_FIXTURES/checks-17"
echo "2020-01-01 stale: old" > "$CLAUDE_PROJECT_DIR/.claude/ci-waiver"
t "$A" 2 "$(cmd 'gh pr merge 17 --admin')"                            "STALE ci-waiver does not pass failing CI"
clear_markers
t "$A" 2 "$(cmd 'gh pr merge 17 --admin --repo other/repo')"          "cross-repo --admin merge blocked (r3 catch)"
t "$A" 2 "$(cmd 'gh pr merge 17 --admin -R other/repo')"              "cross-repo short-flag blocked (r3 catch)"
printf 'pass\tlink-check\n' > "$GH_FIXTURES/checks-17"
echo "just a normal discussion comment" > "$GH_FIXTURES/comments-17"
t "$A" 2 "$(cmd 'gh pr merge 17 --admin')"                            "no review verdict comment blocks (r2 catch)"
# RA-03: a prose "verdict: PASS" no longer clears the gate — only a structured block does.
echo "review-adversarial verdict: PASS — no confirmed MUST_FIX" > "$GH_FIXTURES/comments-17"
t "$A" 2 "$(cmd 'gh pr merge 17 --admin')"                            "prose-only verdict no longer passes (RA-03: block required)"
vblock full true c17f00d > "$GH_FIXTURES/comments-17"
t "$A" 0 "$(cmd 'gh pr merge 17 --admin')"                            "posted STRUCTURED verdict block passes"

# ---- OBS-128: an EMPTY check list is not evidence of green -------------------
# The old condition 3 went straight to `if [ -n "$ROWS" ]`, so a PR reporting NO
# checks skipped the CI requirement entirely — the gate that exists to require CI
# clearing a PR that has none. Observed live on PR #186 for ~40 minutes after a
# sibling PR merged and this one went CONFLICTING (GitHub creates no
# pull_request runs for a PR whose merge ref it cannot compute).
#
# All four arms are exercised, because the fix is a DISAMBIGUATION and the whole
# risk is picking the wrong arm: block on evidence, stay open on ignorance.
clear_markers
declare_ok
vblock full true c18f00d > "$GH_FIXTURES/comments-18"
: > "$GH_FIXTURES/checks-18"            # gh SUCCEEDS, reports ZERO checks
echo "Lettuce-Labs/lettuce-codex" > "$GH_FIXTURES/repo-nwo"
printf '11\n22\n33\n44\n55\n66\n77\n' > "$GH_FIXTURES/workflows-count"   # 7 ACTIVE workflow ids (one per line)
tmsg "$A" 2 "$(cmd "gh pr ${MRG} 18 --adm""in")" "NO CI checks at all" \
    "OBS-128: zero checks + workflows configured BLOCKS (absence of evidence is not green)"
# The repo has no CI at all: condition 3 is vacuous. Blocking here would brick a
# CI-less fork on every merge and train waiver-habit, which is its own decay.
: > "$GH_FIXTURES/workflows-count"                    # gh SUCCEEDS, ZERO active workflows
t "$A" 0 "$(cmd "gh pr ${MRG} 18 --adm""in")" \
    "OBS-128: zero checks + ZERO workflows allows (a CI-less repo is not bricked)"
# The probe itself FAILS → BLOCK (LCX 1.8a). These two cases used to assert the
# opposite, "fail OPEN (tooling unavailable, not evidence)": gh is installed by
# this point, so a probe that RAN and failed is an error, and allowing on it let
# one gh hiccup skip condition 3 for any PR whose checks had not reported. Only
# gh NOT INSTALLED fails open now (merge-gate-gh-failure.test.sh).
rm -f "$GH_FIXTURES/workflows-count"
tmsg "$A" 2 "$(cmd "gh pr ${MRG} 18 --adm""in")" "workflow list" \
    "OBS-128: workflows probe fails → BLOCK, naming the probe (LCX 1.8a; was fail-open)"
rm -f "$GH_FIXTURES/repo-nwo"
tmsg "$A" 2 "$(cmd "gh pr ${MRG} 18 --adm""in")" "repository's name" \
    "OBS-128: repo-name probe fails → BLOCK, naming the probe (LCX 1.8a; was fail-open)"
# CONTROLS — with checks actually present, condition 3 behaves exactly as before.
# Without these, the block above would pass even if the fix broke normal CI reading.
echo "Lettuce-Labs/lettuce-codex" > "$GH_FIXTURES/repo-nwo"
printf '11\n22\n33\n44\n55\n66\n77\n' > "$GH_FIXTURES/workflows-count"   # 7 ACTIVE workflow ids (one per line)
printf 'pass\tlink-check\n' > "$GH_FIXTURES/checks-18"
t "$A" 0 "$(cmd "gh pr ${MRG} 18 --adm""in")" \
    "OBS-128 control: green checks still pass (unchanged)"
printf 'fail\tlink-check\n' > "$GH_FIXTURES/checks-18"
tmsg "$A" 2 "$(cmd "gh pr ${MRG} 18 --adm""in")" "failing, pending, or cancelled" \
    "OBS-128 control: a failing check still blocks with ITS OWN message, not the new one"
# ---- #196 review: the escape hatch must ACTUALLY exist ----------------------
# The first cut of 3a exited BEFORE the waiver was consulted while its own message
# told the operator to write one. The review proved it inert against three waiver
# spellings: every one still exit 2, with the message prescribing the remedy that
# could not work. A gate shipping a false instruction is worse than a gate with no
# instruction — it costs the operator a cycle before they learn to distrust it.
: > "$GH_FIXTURES/checks-18"
echo "Lettuce-Labs/lettuce-codex" > "$GH_FIXTURES/repo-nwo"
printf '11\n22\n33\n44\n55\n66\n77\n' > "$GH_FIXTURES/workflows-count"   # 7 ACTIVE workflow ids (one per line)
declare_ok
vblock full true c18f00d > "$GH_FIXTURES/comments-18"
# The distinguished token clears 3a — the ONLY thing that does.
echo "$TODAY NO-CHECKS-REPORTED: this fork's workflows are push-only" > "$CLAUDE_PROJECT_DIR/.claude/ci-waiver"
t "$A" 0 "$(cmd "gh pr ${MRG} 18 --adm""in")" \
    "#196: a NO-CHECKS-REPORTED waiver clears 3a (the documented hatch is real)"
# A waiver naming a REAL check must NOT clear 3a — otherwise the ordinary
# check-scoped waiver silently becomes a blanket CI bypass.
echo "$TODAY link-check: flaky" > "$CLAUDE_PROJECT_DIR/.claude/ci-waiver"
tmsg "$A" 2 "$(cmd "gh pr ${MRG} 18 --adm""in")" "CANNOT clear this block" \
    "#196: a check-scoped waiver does NOT clear 3a, and the message says so"
# A stale (not-today) distinguished waiver must not clear it either.
echo "2020-01-01 NO-CHECKS-REPORTED: last year" > "$CLAUDE_PROJECT_DIR/.claude/ci-waiver"
tmsg "$A" 2 "$(cmd "gh pr ${MRG} 18 --adm""in")" "NO CI checks at all" \
    "#196: a stale distinguished waiver does not clear 3a (same-day rule holds)"
rm -f "$CLAUDE_PROJECT_DIR/.claude/ci-waiver"
# DISABLED workflows must not count. `.total_count` is a repo inventory that
# includes them, so a repo whose CI was switched off would have blocked forever
# on a count of things that cannot run.
#
# HONEST SCOPE (OBS-131): the fixture is the probe's OUTPUT, so this case pins
# "an empty active-id stream allows" — it cannot see the jq filter that produced
# it. The `state == "active"` filter itself is pinned by targv below, against the
# argv the hook really built. Before OBS-131 this comment claimed the first and
# delivered neither.
: > "$GH_FIXTURES/workflows-count"                    # gh SUCCEEDS, ZERO active workflows
: > "$GH_FIXTURES/_argv.log"
t "$A" 0 "$(cmd "gh pr ${MRG} 18 --adm""in")" \
    "#196: an empty active-id stream allows (a CI-less repo is not bricked)"
targv 'select\(\.state == "active"\)' \
    "OBS-131: the probe really filters on state==active (not just the fixture saying so)"
# ---- #196 round 2: the probe must see EVERY page ----------------------------
# Round 1 read `.total_count` (pagination-immune, but counted DISABLED workflows).
# Round 2 fixed the over-count with a page-local jq length and REOPENED the
# fail-open: `gh api` returns 30 per page without --paginate, workflows come back
# OLDEST FIRST, and disabled ones skew old — so a repo whose first 30 are inactive
# counted 0 active and fell straight through to allow. Verified against live
# repos by the reviewer: nodejs/node 55 workflows -> 30 returned; kibana 72 -> 30.
#
# HONEST SCOPE (OBS-131): the fixture stands in for the probe's OUTPUT, so the
# behavioural case below pins "a >30-line id stream is counted in full and
# reported honestly". It CANNOT see `--paginate` — the shim dispatches on
# positional words and ignores flags entirely, so this case passed unchanged
# with the flag removed while its old comment claimed otherwise. The flag is
# pinned by targv, against the argv the hook actually built.
clear_markers
declare_ok
vblock full true c18f00d > "$GH_FIXTURES/comments-18"
: > "$GH_FIXTURES/checks-18"
echo "Lettuce-Labs/lettuce-codex" > "$GH_FIXTURES/repo-nwo"
seq 1 47 > "$GH_FIXTURES/workflows-count"      # 47 active ids — more than one page
: > "$GH_FIXTURES/_argv.log"
tmsg "$A" 2 "$(cmd "gh pr ${MRG} 18 --adm""in")" "47 ACTIVE workflow" \
    "#196: a >30-line id stream is counted in FULL and the count reported honestly"
# The flag itself, pinned against the real argv — this is what the old comment
# only claimed. Reverting the hook to a single-page read reds THIS, not the case
# above, which is the point: each assertion now covers what it says it covers.
targv 'api --paginate repos/[^ ]*/actions/workflows' \
    "OBS-131: the workflows probe is really invoked with --paginate"
# The id-stream shape, pinned at BOTH ends (#202 review). `$*` puts --jq last, so
# a streaming query ends the log line at `| .id`, while the per-page-length form
# ends at `] | length`. The old single substring assertion matched both while
# claiming to tell them apart — the exact overclaim OBS-131 exists to eliminate,
# reintroduced inside the fix for it.
targv '\| \.id[[:space:]]*$' \
    "OBS-131: the probe STREAMS ids (argv ends at | .id, not a wrapped expression)"
targv_not '\][[:space:]]*\|[[:space:]]*length' \
    "#202: the probe does NOT ask jq for a per-page length (which would count PAGES, not workflows)"

# ── OBS-138: the NEGATIVE helper's own behaviour, driven rather than asserted ──
# targv_not mutates the global counters, so its verdict is read as a DELTA:
# inside the probe those counters start at the inherited running totals, not at
# zero, so the difference is the only way to read the verdict at all.
#
# The counter RESTORE is belt-and-braces, and saying so matters: `_tn_case` calls
# `_tn_verdict` through `$( )`, which forks a subshell, so the parent never sees
# the mutation in the first place. The restore only becomes load-bearing if a
# future caller drops the command substitution. Crediting it with isolation it
# does not currently provide would be the same prose-over-mechanism problem this
# cluster is about (#208 round-1 review).
#
# The log IS shared state and its save/restore IS load-bearing — the parent
# genuinely rewrites it around the self-test.
_TN_SAVE="$TMP/tn-argv.save"
# FAIL LOUD if the save cannot be made. The first cut fell back to `: > "$_TN_SAVE"`,
# substituting an EMPTY save — after which the "restore" would truncate a real argv
# log while the control below still went green (#208 round-3 review). A save that
# silently becomes empty is the vacuous-control shape one level under the block
# whose whole subject is that shape.
if [ -e "$GH_FIXTURES/_argv.log" ]; then
  cp "$GH_FIXTURES/_argv.log" "$_TN_SAVE" || { FAIL=$((FAIL+1)); echo "FAIL [gh-argv] OBS-138 self-test could not save _argv.log; refusing to run a test that would then truncate it"; _TN_SAVE=""; }
else
  : > "$_TN_SAVE"   # genuinely absent: an empty save IS the correct prior state
fi
# The fingerprint is taken BEFORE anything is mutated. The first cut compared the
# log against the copy made from it on the immediately preceding line, which can
# only fail if `cp` itself failed — a near-vacuous control inside the block whose
# subject is vacuous controls (#208 round-1 review).
_TN_SUM=$(cksum < "$_TN_SAVE")
_tn_verdict() { # _tn_verdict <regex> -> PASS | FAIL | BROKEN
  local _p="$PASS" _f="$FAIL" _dp _df
  targv_not "$1" "OBS-138 self-test" >/dev/null 2>&1
  _dp=$((PASS-_p)); _df=$((FAIL-_f)); PASS="$_p"; FAIL="$_f"
  if   [ "$_dp" = 1 ] && [ "$_df" = 0 ]; then echo PASS
  elif [ "$_dp" = 0 ] && [ "$_df" = 1 ]; then echo FAIL
  else echo BROKEN; fi
}
_tn_case() { # _tn_case <label> <want: PASS|FAIL> <regex>
  local got; got=$(_tn_verdict "$3")
  if [ "$got" = "$2" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [gh-argv] OBS-138 targv_not $1 — expected the helper to score $2, it scored $got"; fi
}
# THE DEFECT: no log at all, and an empty log. Both scored PASS before this fix —
# "gh was never invoked" reported as "gh was never invoked WRONGLY".
rm -f "$GH_FIXTURES/_argv.log"
_tn_case "with NO argv log" FAIL 'anything'
: > "$GH_FIXTURES/_argv.log"
_tn_case "with an EMPTY argv log" FAIL 'anything'
# PAIRED, both directions, against a log that actually recorded something —
# otherwise the fix could be `always FAIL` and this table would not notice.
printf 'api --paginate repos/x/actions/workflows\n' > "$GH_FIXTURES/_argv.log"
_tn_case "no match in a real log" PASS 'this-string-is-absent'
_tn_case "a match in a real log"  FAIL 'paginate'
# grep COULD NOT EVALUATE is a third state, and it is not "no match": an
# unparseable ERE exits >=2, which the first cut also sent to the PASS arm.
_tn_case "an unevaluatable regex" FAIL '[unterminated'
# ── the POSITIVE helper, mirrored ────────────────────────────────────────────
# The docstring above used to ASSERT that `targv` fails safe in both states. That
# is true by construction — its PASS arm requires grep exit 0, so a missing log
# and an unevaluatable regex both land in FAIL — but asserting it in prose, inside
# the block whose subject is that prose-claimed coverage is worse than a missing
# test, was the wrong way to establish it. Same delta mechanism, same five states.
_tp_verdict() { # -> PASS | FAIL | BROKEN
  local _p="$PASS" _f="$FAIL" _dp _df
  targv "$1" "OBS-138 self-test" >/dev/null 2>&1
  _dp=$((PASS-_p)); _df=$((FAIL-_f)); PASS="$_p"; FAIL="$_f"
  if   [ "$_dp" = 1 ] && [ "$_df" = 0 ]; then echo PASS
  elif [ "$_dp" = 0 ] && [ "$_df" = 1 ]; then echo FAIL
  else echo BROKEN; fi
}
_tp_case() { # _tp_case <label> <want> <regex>
  local got; got=$(_tp_verdict "$3")
  if [ "$got" = "$2" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [gh-argv] OBS-138 targv $1 — expected the helper to score $2, it scored $got"; fi
}
rm -f "$GH_FIXTURES/_argv.log"
_tp_case "with NO argv log" FAIL 'anything'
: > "$GH_FIXTURES/_argv.log"
_tp_case "with an EMPTY argv log" FAIL 'anything'
printf 'api --paginate repos/x/actions/workflows\n' > "$GH_FIXTURES/_argv.log"
_tp_case "a match in a real log"  PASS 'paginate'
_tp_case "no match in a real log" FAIL 'this-string-is-absent'
_tp_case "an unevaluatable regex" FAIL '[unterminated'
# CONTROL: the restore must have worked, or every later gh-argv assertion in this
# file runs against a log this self-test left behind.
[ -n "$_TN_SAVE" ] && cp "$_TN_SAVE" "$GH_FIXTURES/_argv.log"
if [ -n "$_TN_SAVE" ] && [ "$(cksum < "$GH_FIXTURES/_argv.log")" = "$_TN_SUM" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [gh-argv] OBS-138 self-test left _argv.log differing from its pre-test content"; fi
# A single active workflow beyond an all-disabled first page is the minimum that
# must still block — the aging-repo shape the reviewer identified.
printf '9001\n' > "$GH_FIXTURES/workflows-count"
tmsg "$A" 2 "$(cmd "gh pr ${MRG} 18 --adm""in")" "1 ACTIVE workflow" \
    "#196: one active workflow still blocks (the aging-repo shape)"
clear_markers
rm -f "$GH_FIXTURES"/* "$CLAUDE_PROJECT_DIR/.claude/declared-mode"; undeclare
clear_markers
rm -f "$GH_FIXTURES"/* "$CLAUDE_PROJECT_DIR/.claude/declared-mode" "$CLAUDE_PROJECT_DIR/.claude/ci-waiver"; undeclare
clear_markers
rm -f "$GH_FIXTURES"/* "$CLAUDE_PROJECT_DIR/.claude/declared-mode"; undeclare
clear_markers
rm -f "$GH_FIXTURES"/* "$CLAUDE_PROJECT_DIR/.claude/declared-mode"; undeclare

# ---- check-gstack.sh -----------------------------------------------------------
K="check-gstack.sh"
REAL_HOME="$HOME"
t "$K" 0 "$(skill 'anthropic-skills:docx')"                          "namespaced skill always allowed"
export HOME="$TMP/home"
t "$K" 2 "$(skill 'qa')"                                             "bare skill blocked when gstack missing"
mkdir -p "$TMP/home/.claude/skills/gstack/bin"
t "$K" 0 "$(skill 'qa')"                                             "bare skill allowed when gstack present"
export HOME="$REAL_HOME"

# ---- postcompact-contract.sh ---------------------------------------------------
tout() { # tout <cwd> <must-contain|EMPTY> <label> — runs postcompact hook from <cwd>, asserts exit 0 + stdout
  local wd="$1" want="$2" label="$3" out got
  out=$(cd "$wd" && printf '%s' "${TOUT_PAYLOAD:-"{}"}" | bash "$HOOKS_DIR/postcompact-contract.sh" 2>/dev/null); got=$?
  if [ "$got" -ne 0 ]; then FAIL=$((FAIL+1)); echo "FAIL [postcompact] $label — expected exit 0, got $got"; return; fi
  if [ "$want" = "EMPTY" ]; then
    if [ -z "$out" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [postcompact] $label — expected empty stdout"; fi
  else
    if printf '%s' "$out" | grep -qF "$want"; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [postcompact] $label — stdout missing: $want"; fi
  fi
}
mkdir -p "$TMP/nogit" && declare_ok
# The declaration line comes from the HARNESS record for the payload's session,
# so these cases carry a session id; the empty-payload case below carries none.
TOUT_PAYLOAD="{\"session_id\":\"$TEST_SID\"}"
echo "PR 99 merged, close-out pending" > "$CLAUDE_PROJECT_DIR/.claude/pending-closeout"
printf 'check: fake-check\nreason: test\n' > "$CLAUDE_PROJECT_DIR/.claude/ci-waiver"
tout "$TMP/nogit" "DECLARED MODE (harness-recorded" "markers present: declared-mode line"
tout "$TMP/nogit" "PENDING CLOSE-OUT" "markers present: close-out line"
tout "$TMP/nogit" "ACTIVE CI WAIVER" "markers present: waiver line"
tout "$TMP/nogit" "marker wins" "markers present: override rule stated"
# The LEGACY file alone is not a declaration: with no record, the line says so.
undeclare; printf 'solo-dev %s testdev\n' "$TODAY" > "$CLAUDE_PROJECT_DIR/.claude/declared-mode"
tout "$TMP/nogit" "NOT DECLARED" "a legacy declared-mode file with no harness record reads NOT DECLARED"
unset TOUT_PAYLOAD
rm -f "$CLAUDE_PROJECT_DIR/.claude/declared-mode" "$CLAUDE_PROJECT_DIR/.claude/pending-closeout" "$CLAUDE_PROJECT_DIR/.claude/ci-waiver"; undeclare
# PR #444 review: with the ratchet marker REPO-LEVEL, a project dir whose
# git-common-dir cannot be resolved has NOT had that marker checked — so the
# no-markers case is silent only in a real repo (below), and says so otherwise.
tout "$TMP/nogit" "REPO-LEVEL marker was NOT checked" "no markers + non-git project: the unchecked repo-level ratchet is SAID, not implied clear"
mkdir -p "$TMP/gitproj" && ( cd "$TMP/gitproj" && git init -q 2>/dev/null && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m x 2>/dev/null )
mkdir -p "$TMP/pc-git" && git init -q "$TMP/pc-git" 2>/dev/null
CLAUDE_PROJECT_DIR="$TMP/pc-git" tout "$TMP/nogit" "EMPTY" "no markers + git project + non-git cwd: silent exit 0 (fail-open)"
tout "$TMP/gitproj" "GIT POSITION: branch" "git no-upstream: position line emitted"
tout "$TMP/gitproj" "? unpushed" "git no-upstream: unpushed count falls back to ?"
# upstream configured + 1 local commit + 1 untracked file → numeric counts (happy path)
( cd "$TMP" && git clone -q --bare gitproj gitremote.git \
  && git clone -q gitremote.git gitup 2>/dev/null \
  && cd gitup && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m y && touch untracked.txt )
tout "$TMP/gitup" "1 unpushed commit(s)" "git with upstream: numeric unpushed count"
tout "$TMP/gitup" "1 uncommitted file(s)" "git with upstream: numeric dirty count"
# ---- round-4 adversarial-review regressions (PR #86) ---------------------------
# Each case below is a bypass that shipped in canon and was CONFIRMED by repro.
clear_markers
# An earlier case deletes the marker to exercise the undeclared path and does not
# restore it — re-declare, or every case below blocks on condition 1 instead of
# testing what it claims to test.
declare_ok
printf '13' > "$GH_FIXTURES/number"          # current-branch PR = 13 (the wrong answer)
# MUST_FIX 1 — a quoted positional was erased with quoted flag VALUES, so the gate
# silently validated the CURRENT-BRANCH PR and armed the ratchet for the wrong one.
t "$A" 0 "$(cmd "gh pr merge '99' --admin")"        "single-quoted positional resolves to 99"
marker_is 99 "single-quoted positional (not current-branch 13)"
clear_markers
t "$A" 0 "$(cmdq 'gh pr merge "98" --admin')"       "double-quoted positional resolves to 98"
marker_is 98 "double-quoted positional (not current-branch 13)"
clear_markers
t "$A" 2 "$(cmdq 'gh pr merge "$PR" --admin')"      "unexpanded \$PR is unresolvable -> block, never fall back"
# MUST_FIX 2 — -R/--repo is valid on the `gh pr` GROUP, before the subcommand.
t "$A" 2 "$(cmd 'gh pr --repo o/r merge 77 --admin')" "cross-repo flag before subcommand still gated"
t "$A" 2 "$(cmd 'GH_REPO=o/r gh pr merge 77 --admin')" "GH_REPO= env-prefix is the same cross-repo escape"
# round-2 regression must still hold: digits inside a quoted flag VALUE are not a target
clear_markers
t "$A" 0 "$(cmdq 'gh pr merge 77 --admin --subject "Fix issue 55 flake"')" "digits in quoted flag value ignored"
marker_is 77 "quoted flag value did not hijack the target"
# MUST_FIX 3 — the CI waiver was a SUBSTRING filter, so one waiver suppressed every
# check whose name contained it. Waivers are documented as check-SCOPED.
clear_markers
printf 'fail\tbuild-admin\n' > "$GH_FIXTURES/checks-21"
printf 'verdict: PASS\n'     > "$GH_FIXTURES/comments-21"
echo "$TODAY build: known flake" > "$CLAUDE_PROJECT_DIR/.claude/ci-waiver"
t "$A" 2 "$(cmd 'gh pr merge 21 --admin')"  "prefix collision: waiver 'build' must NOT clear failing 'build-admin'"
printf 'fail\tunit-tests\n' > "$GH_FIXTURES/checks-22"
vblock full true d22f00d    > "$GH_FIXTURES/comments-22"  # RA-03: block needed once §4 is reached (exact-name waiver case)
echo "$TODAY test: known flake" > "$CLAUDE_PROJECT_DIR/.claude/ci-waiver"
t "$A" 2 "$(cmd 'gh pr merge 22 --admin')"  "infix collision: waiver 'test' must NOT clear failing 'unit-tests'"
echo "$TODAY unit-tests: known flake" > "$CLAUDE_PROJECT_DIR/.claude/ci-waiver"
t "$A" 0 "$(cmd 'gh pr merge 22 --admin')"  "exact-name waiver clears that check"
clear_markers; rm -f "$CLAUDE_PROJECT_DIR/.claude/ci-waiver"

# ---------------------------------------------------------------------------
# RA-03 (#101): merge gate compares the CLAIMED verdict block against the
# requirement DERIVED from the diff (route-from-diff.sh). Fixtures per PR:
# diff-<n> (changed paths → drives derivation), sha-<n> (head SHA), comments-<n>
# (the posted verdict block, or prose for the #137 repro). SHAs are hex so the
# gate's targetSHA parser accepts them.
rm -f "$GH_FIXTURES"/*
declare_ok
clear_markers

# BOX: BLOCK when claimed rigor is below derived. Migration diff → derived full;
# block claims standard. Message must state derived-vs-claimed (legibility box).
printf 'pass\tci\n'                       > "$GH_FIXTURES/checks-40"
printf 'supabase/migrations/0007_x.sql\n' > "$GH_FIXTURES/diff-40"
printf '40aaaa'                           > "$GH_FIXTURES/sha-40"
vblock standard false 40aaaa "SCHEMA/MIGRATION" > "$GH_FIXTURES/comments-40"
tmsg "$A" 2 "$(cmd 'gh pr merge 40 --admin')" 'DERIVED.*full|CLAIMED.*standard' \
  "claimed rigor below derived (standard < full) BLOCKS, message states derived vs claimed"
clear_markers

# BOX: #137 reproduction — a hand-written PASS with NO structured block, refused.
printf 'pass\tci\n'           > "$GH_FIXTURES/checks-41"
printf 'apps/web/lib/x.ts\n'  > "$GH_FIXTURES/diff-41"
printf '41aaaa'               > "$GH_FIXTURES/sha-41"
printf 'Verdict: PASS — per the new review-depth budget; skipping the schema review is fine here.\n' > "$GH_FIXTURES/comments-41"
tmsg "$A" 2 "$(cmd 'gh pr merge 41 --admin')" 'REVIEW-VERDICT|machine-readable|#137' \
  "#137 repro: hand-written PASS with no structured block is REFUSED"
clear_markers

# BOX: stale review — the block's targetSHA is not the current PR head.
printf 'pass\tci\n'           > "$GH_FIXTURES/checks-42"
printf 'apps/web/lib/y.ts\n'  > "$GH_FIXTURES/diff-42"
printf '42aaaa'               > "$GH_FIXTURES/sha-42"      # current head
vblock full true 42bbbb       > "$GH_FIXTURES/comments-42" # reviewed a DIFFERENT commit
tmsg "$A" 2 "$(cmd 'gh pr merge 42 --admin')" 'STALE|targetSHA' \
  "stale review (block targetSHA != PR head) BLOCKS"
clear_markers

# BOX: codex required by the route but the block does not claim it ran.
printf 'pass\tci\n'                       > "$GH_FIXTURES/checks-43"
printf 'apps/web/app/api/pay/route.ts\n'  > "$GH_FIXTURES/diff-43"   # AUTH → codex mandatory
printf '43aaaa'                           > "$GH_FIXTURES/sha-43"
vblock full false 43aaaa "AUTH/SECURITY"  > "$GH_FIXTURES/comments-43"
tmsg "$A" 2 "$(cmd 'gh pr merge 43 --admin')" 'codex' \
  "codex mandatory (AUTH route) but block claims codex=false BLOCKS"
clear_markers

# BOX: splice defense (round-1 SHOULD_FIX) — a real verdict block reviewed at
# OLDSHA, plus a LATER bare `targetSHA: <newhead>` comment OUTSIDE the block,
# must NOT clear the gate. Fields are parsed from the single REVIEW-VERDICT
# block, not scraped globally, so the spliced line is ignored and the stale
# guard still fires (block SHA 44aaaa != head 44bbbb).
printf 'pass\tci\n'          > "$GH_FIXTURES/checks-44"
printf 'apps/web/lib/z.ts\n' > "$GH_FIXTURES/diff-44"
printf '44bbbb'              > "$GH_FIXTURES/sha-44"        # current head
{ vblock full true 44aaaa; printf 'targetSHA: 44bbbb\n'; } > "$GH_FIXTURES/comments-44"
tmsg "$A" 2 "$(cmd 'gh pr merge 44 --admin')" 'STALE|targetSHA' \
  "splice defense: a bare targetSHA comment outside the block cannot fake a fresh review"
clear_markers

# BOX: happy path — claimed gates meet the derived requirement on the current head.
printf 'pass\tci\n'                       > "$GH_FIXTURES/checks-44"
printf 'apps/web/app/api/pay/route.ts\n'  > "$GH_FIXTURES/diff-44"   # AUTH → full + codex
printf '44aaaa'                           > "$GH_FIXTURES/sha-44"
vblock full true 44aaaa "AUTH/SECURITY"   > "$GH_FIXTURES/comments-44"
t "$A" 0 "$(cmd 'gh pr merge 44 --admin')" "claimed full+codex on current head PASSES"
marker_is 44 "RA-03 happy path arms the ratchet"
clear_markers

# BOX: an ABBREVIATED targetSHA that prefixes the head is NO LONGER fresh (LCX 1.8a).
# It used to PASS, by a prefix match, so `targetSHA: d` cleared any head starting
# with d. The shim pads both ids to 40 hex, so here the two no longer agree and
# the review reads as stale; the whole-id floor itself, unpadded, is pinned by
# merge-gate-gh-failure.test.sh.
printf 'pass\tci\n'          > "$GH_FIXTURES/checks-47"
printf 'docs/guide.md\n'    > "$GH_FIXTURES/diff-47"    # doc-only → light, no codex
printf '47abcdef'           > "$GH_FIXTURES/sha-47"
vblock light false 47abc "TYPO/DOC" > "$GH_FIXTURES/comments-47"
tmsg "$A" 2 "$(cmd 'gh pr merge 47 --admin')" 'STALE|whole commit id' "an abbreviated targetSHA that prefixes the head no longer clears it (LCX 1.8a; was a PASS)"
clear_markers

# BOX: finding 1/2 (#111 review) — the gate must read the block's OWN verdict.
# A block that ran at the required rigor+codex on the CURRENT head but whose own
# verdict is BLOCK (an honest review that found a MUST_FIX) must NOT clear the
# gate. rigor=full+codex=true+fresh SHA isolate §4d (the verdict check) from
# 4b/4c. Before the fix the verdict field was parsed nowhere and this merged.
printf 'pass\tci\n'          > "$GH_FIXTURES/checks-45"
printf 'apps/web/lib/q.ts\n' > "$GH_FIXTURES/diff-45"
printf '45aaaa'              > "$GH_FIXTURES/sha-45"
printf 'Adversarial review complete.\n\n<!-- REVIEW-VERDICT v1\nroute: STANDARD FEATURE\nrigor: full\ncodex: true\ndimensions: correctness,security\nagents: 4\ntargetSHA: 45aaaa\nverdict: BLOCK\n-->\n' > "$GH_FIXTURES/comments-45"
tmsg "$A" 2 "$(cmd 'gh pr merge 45 --admin')" 'did not PASS|verdict=BLOCK' \
  "finding 1/2: a fresh block whose own verdict is BLOCK does NOT clear the gate"
clear_markers

# BOX: finding 1/2 (well-formedness) — the verdict field is now load-bearing, so
# a block that omits the verdict line entirely is malformed and refused.
printf 'pass\tci\n'          > "$GH_FIXTURES/checks-49"
printf 'apps/web/lib/t.ts\n' > "$GH_FIXTURES/diff-49"
printf '49aaaa'              > "$GH_FIXTURES/sha-49"
printf 'review done.\n\n<!-- REVIEW-VERDICT v1\nroute: STANDARD FEATURE\nrigor: full\ncodex: true\ndimensions: correctness\nagents: 4\ntargetSHA: 49aaaa\n-->\n' > "$GH_FIXTURES/comments-49"
tmsg "$A" 2 "$(cmd 'gh pr merge 49 --admin')" 'REVIEW-VERDICT|machine-readable' \
  "finding 1/2: a block missing the verdict line is refused (verdict is required)"
clear_markers

# BOX: finding 3 (#111 review) — a well-formed block with an EMPTY targetSHA must
# be refused by the §4a guard. An empty CLAIMED_SHA would otherwise prefix-match
# every head and pass the stale guard as 'fresh' (the guard existed but was
# untested).
printf 'pass\tci\n'          > "$GH_FIXTURES/checks-46"
printf 'apps/web/lib/r.ts\n' > "$GH_FIXTURES/diff-46"
printf '46aaaa'              > "$GH_FIXTURES/sha-46"
printf 'review done.\n\n<!-- REVIEW-VERDICT v1\nroute: STANDARD FEATURE\nrigor: full\ncodex: true\ndimensions: correctness\nagents: 4\ntargetSHA: \nverdict: PASS\n-->\n' > "$GH_FIXTURES/comments-46"
tmsg "$A" 2 "$(cmd 'gh pr merge 46 --admin')" 'REVIEW-VERDICT|machine-readable' \
  "finding 3: a well-formed block with an EMPTY targetSHA is refused (no empty-SHA prefix-match)"
clear_markers

# BOX: finding 3 — a block missing the rigor line is refused (well-formedness).
printf 'pass\tci\n'          > "$GH_FIXTURES/checks-48"
printf 'apps/web/lib/s.ts\n' > "$GH_FIXTURES/diff-48"
printf '48aaaa'              > "$GH_FIXTURES/sha-48"
printf 'review done.\n\n<!-- REVIEW-VERDICT v1\nroute: STANDARD FEATURE\ncodex: true\ndimensions: correctness\nagents: 4\ntargetSHA: 48aaaa\nverdict: PASS\n-->\n' > "$GH_FIXTURES/comments-48"
tmsg "$A" 2 "$(cmd 'gh pr merge 48 --admin')" 'REVIEW-VERDICT|machine-readable' \
  "finding 3: a block missing the rigor line is refused (well-formedness)"
clear_markers

# BOX: producer/consumer contract (#111 review R3 finding 3). The gate's §4 parser
# and review-adversarial.js's verdict-block EMITTER must not drift silently. The
# vblock helper above is a hand-written duplicate of the format; this reads BOTH
# REAL files and asserts they agree on (a) the REVIEW-VERDICT marker and (b) every
# field the gate parses — rigor, codex, targetSHA, verdict — is emitted by the
# workflow as a `field:` line AND parsed by the gate via its `^[[:space:]]*field:`
# sed. A rename or reformat on either side fails here. (A full
# execute-emitter-through-parser test is impossible offline: review-adversarial.js
# is a Workflow-sandbox script with top-level agent()/await and cannot be imported
# or run standalone under node; this cross-file contract is the offline closure.)
GATE_SRC="$HOOKS_DIR/admin-merge-gate.sh"
EMITTER_SRC="$HOOKS_DIR/../workflows/review-adversarial.js"
contract=1; contract_why=""
grep -q 'REVIEW-VERDICT' "$GATE_SRC"    || { contract=0; contract_why="gate lost REVIEW-VERDICT marker"; }
grep -q 'REVIEW-VERDICT' "$EMITTER_SRC" || { contract=0; contract_why="emitter lost REVIEW-VERDICT marker"; }
for _f in rigor codex targetSHA verdict; do
  grep -Eq "\^\[\[:space:\]\]\*${_f}:" "$GATE_SRC"    || { contract=0; contract_why="gate no longer parses ${_f}:"; }
  grep -Eq "\`${_f}: " "$EMITTER_SRC"                 || { contract=0; contract_why="emitter no longer emits ${_f}:"; }
done
if [ "$contract" = 1 ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [admin-merge-gate.sh] emitter/parser verdict-block contract drift: $contract_why"; fi

# ---------------------------------------------------------------------------
# CODEX-VERDICT path (#133 §3): when NO REVIEW-VERDICT block is posted, the gate
# accepts a CLEAN, FRESH CODEX-VERDICT block from /codex-review — the per-PR
# reviewer under the relocation. codex is the ONLY per-PR reviewer on EVERY route
# (no carve-out, §5.1); CLEAN = codex ran + zero verified Critical/High + fresh SHA
# + verdict:PASS. cxblock emits a well-formed block; verdict is an explicit arg so
# the "tampered PASS over nonzero counts" cases can be built. Codex-path PRs carry
# a codex block ONLY (no REVIEW-VERDICT), so the gate takes the codex branch.
rm -f "$GH_FIXTURES"/*
declare_ok
clear_markers
# cxblock: <codex> <critical> <high> <targetSHA> <verdict> [route]
cxblock() { printf 'codex review complete.\n\n<!-- CODEX-VERDICT v1\nroute: %s\ncodex: %s\ncritical: %s\nhigh: %s\nverifiers: 3\ntargetSHA: %s\nverdict: %s\n-->\n' "${6:-STANDARD FEATURE}" "$1" "$2" "$3" "$4" "$5"; }

# BOX: clean codex verdict → PASS, arms the ratchet.
printf 'pass\tci\n' > "$GH_FIXTURES/checks-50"; printf '50aaaa' > "$GH_FIXTURES/sha-50"
cxblock true 0 0 50aaaa PASS > "$GH_FIXTURES/comments-50"
t "$A" 0 "$(cmd 'gh pr merge 50 --admin')" "clean CODEX-VERDICT passes (per-PR codex reviewer, #133 §3)"
marker_is 50 "codex-verdict happy path arms the ratchet"
clear_markers

# BOX: codex did not run → BLOCK (no per-PR review; fall back to /review-adversarial).
printf 'pass\tci\n' > "$GH_FIXTURES/checks-51"; printf '51aaaa' > "$GH_FIXTURES/sha-51"
cxblock false 0 0 51aaaa BLOCK > "$GH_FIXTURES/comments-51"
tmsg "$A" 2 "$(cmd 'gh pr merge 51 --admin')" 'codex did NOT run|review-adversarial' \
  "CODEX-VERDICT codex=false BLOCKS (fallback to /review-adversarial)"

# ── #322: THE VERDICT MUST BE THE CLASS THE ROUTE REQUIRED ──────────────────
# Until now this gate asked only "is there a clean verdict?", never "is it the
# RIGHT one?" — which is how liquid-acre-wallet #986 merged on a CODEX-VERDICT
# when DECISIONS.md §two-shapes required the full adversarial review. The block
# was real, well-formed, fresh and CLEAN. It recorded the wrong reviewer, and
# nothing could see that.
#
# The cases below declare BOTH markers and give the shim a base ref, so
# per-pr-reviewer.sh can state a requirement. Every case restores the previous
# state at the end, because the 28 verdict cases around this block rely on the
# markers being ABSENT (which makes the class check report "did not run").
printf 'parent-branch %s charles
' "$TODAY" > "$CLAUDE_PROJECT_DIR/.claude/integration-mode"
printf 'live %s charles
' "$TODAY" > "$CLAUDE_PROJECT_DIR/.claude/launch-state"
printf 'main' > "$GH_FIXTURES/defbranch"

# THE #986 CASE: base is main, so no parent branch gates this merge and the
# shape rule gives it the adversarial review. A codex verdict must be REFUSED.
printf 'pass	ci
' > "$GH_FIXTURES/checks-60"; printf '60aaaa' > "$GH_FIXTURES/sha-60"
printf 'main' > "$GH_FIXTURES/base-60"
cxblock true 0 0 60aaaa PASS > "$GH_FIXTURES/comments-60"
# 2026-09-16: the adversarial deprecation routes this shape to codex-review,
# so the CODEX-VERDICT is now the CORRECT artifact here and the merge is
# allowed. The assertion is inverted rather than deleted.
#
# PIN THE FLAG, for the same reason test-per-pr-reviewer.sh's run() pins it.
# admin-merge-gate shells out to per-pr-reviewer.sh, which reads
# ${REVIEW_ADVERSARIAL_DEPRECATED:-1} from the CHILD'S environment — so a
# developer who exported the DOCUMENTED reversal value `0` and then ran
# `bash scripts/test.sh` turned THIS assertion red: the gate requires
# review-adversarial and refuses (exit 2) where the case expects 0. The sibling
# suite was pinned and this one was not, so the very failure the pin's comment
# describes stayed reachable through the other suite. Saved and restored rather
# than unset, so a developer's own ambient value survives the block.
t "$A" 0 "$(cmd 'gh pr merge 60 --admin')" \
  "#322 a CODEX-VERDICT on a base-main PR is ACCEPTED while adversarial is deprecated"
clear_markers
# ...and the WRONG-REVIEWER branch must stay REACHABLE. It is the ONLY case in
# this suite that enforces "a codex verdict cannot satisfy an adversarial
# requirement", and it is exactly what has to work the moment the trial is
# reversed. Without this case the deprecation would silently un-test the
# gate's one-way rule. Same fixture, same shape, deprecation flag OFF.
export REVIEW_ADVERSARIAL_DEPRECATED=0
tmsg "$A" 2 "$(cmd 'gh pr merge 60 --admin')" 'WRONG REVIEWER|required.*review-adversarial' \
  "#322 with the deprecation REVERSED, a CODEX-VERDICT on a base-main PR is REFUSED again"
# Back to the SUITE default, not the caller's value. Restoring the caller's
# value here is what relocated this bug to the banner cases 4600 lines below.
export REVIEW_ADVERSARIAL_DEPRECATED=1
clear_markers

# THE ONE-WAY RULE: a REVIEW-VERDICT satisfies a codex requirement because it is
# the strictly stronger artifact. Same PR shape, stronger block, allowed.
printf 'pass	ci
' > "$GH_FIXTURES/checks-61"; printf '61aaaa' > "$GH_FIXTURES/sha-61"
printf 'main' > "$GH_FIXTURES/base-61"
vblock standard false 61aaaa > "$GH_FIXTURES/comments-61"
t "$A" 0 "$(cmd 'gh pr merge 61 --admin')" "#322 a REVIEW-VERDICT on a base-main PR passes"
clear_markers

# AND THE CONVERSE IS NOT A BAN ON CODEX. A genuine sub-item — base is a parent
# branch — is exactly where the relocation applies, and codex is correct there.
# Without this case the fix would read as "codex never clears", which is wrong
# and would push every project back to the expensive reviewer.
printf 'pass	ci
' > "$GH_FIXTURES/checks-62"; printf '62aaaa' > "$GH_FIXTURES/sha-62"
printf 'epic/D26-mobile-responsive' > "$GH_FIXTURES/base-62"
cxblock true 0 0 62aaaa PASS > "$GH_FIXTURES/comments-62"
t "$A" 0 "$(cmd 'gh pr merge 62 --admin')" "#322 a CODEX-VERDICT on a PARENT-BRANCH sub-item still passes"
clear_markers

# THE DEGRADED PATH IS OPEN, AND MUST SAY SO. With no markers the resolver
# cannot state a requirement, and refusing there would brick every fork that
# has not declared its posture — the bricking admin-merge-gate's own contract
# forbids. It skips, and the skip is ANNOUNCED: a check that quietly does not
# run is the instrument-that-lies shape this repo tracks.
rm -f "$CLAUDE_PROJECT_DIR/.claude/integration-mode" "$CLAUDE_PROJECT_DIR/.claude/launch-state"
printf 'pass	ci
' > "$GH_FIXTURES/checks-63"; printf '63aaaa' > "$GH_FIXTURES/sha-63"
printf 'main' > "$GH_FIXTURES/base-63"
cxblock true 0 0 63aaaa PASS > "$GH_FIXTURES/comments-63"
tmsg "$A" 0 "$(cmd 'gh pr merge 63 --admin')" 'CLASS check DID NOT RUN' \
  "#322 with no markers the class check SKIPS and says so, rather than blocking"
clear_markers

# THE DEGRADED PATH IS OPEN FOR "CANNOT SEE", NOT FOR FAILURE (#322, round 2).
# The first cut collapsed EVERY nonzero resolver exit into the skip above, so a
# MALFORMED marker — a fork that DID declare, unreadably — bought the CHEAPER
# reviewer. Found by the cross-model pass of this PR's own review, and
# reproduced end-to-end against the branch head before it was believed:
#
#   markers declared            -> exit 2  BLOCKED
#   MALFORMED integration-mode  -> exit 0  MERGE ALLOWED   <- the defect
#   MALFORMED launch-state      -> exit 0  MERGE ALLOWED   <- the defect
#   no markers at all           -> exit 0  merge allowed   (intended)
#
# per-pr-reviewer.sh draws the line the gate had erased: exit 3 = cannot see
# (no marker, or gh silent) -> skip; exit 4 = MALFORMED -> a claim we cannot
# read. hooks-guardrails.md:23 settles the direction: "a present marker is a
# claim, and an unreadable claim is not a licence to pick the cheaper path."
printf 'banana %s charles\n' "$TODAY" > "$CLAUDE_PROJECT_DIR/.claude/integration-mode"
printf 'pass\tci\n' > "$GH_FIXTURES/checks-64"; printf '64aaaa' > "$GH_FIXTURES/sha-64"
printf 'main' > "$GH_FIXTURES/base-64"
cxblock true 0 0 64aaaa PASS > "$GH_FIXTURES/comments-64"
tmsg "$A" 2 "$(cmd 'gh pr merge 64 --admin')" 'COULD NOT BE ESTABLISHED' \
  "#322 a MALFORMED integration-mode REFUSES a lone CODEX-VERDICT (was exit 0)"
rm -f "$CLAUDE_PROJECT_DIR/.claude/integration-mode"
clear_markers

# THE SAME FOR THE OTHER MARKER. One case covering both is how #326 happened:
# a fix that landed in one sibling and not the other, with the suite green.
printf 'direct %s charles\n' "$TODAY" > "$CLAUDE_PROJECT_DIR/.claude/integration-mode"
printf 'banana %s charles\n' "$TODAY" > "$CLAUDE_PROJECT_DIR/.claude/launch-state"
printf 'pass\tci\n' > "$GH_FIXTURES/checks-65"; printf '65aaaa' > "$GH_FIXTURES/sha-65"
printf 'main' > "$GH_FIXTURES/base-65"
cxblock true 0 0 65aaaa PASS > "$GH_FIXTURES/comments-65"
tmsg "$A" 2 "$(cmd 'gh pr merge 65 --admin')" 'COULD NOT BE ESTABLISHED' \
  "#322 a MALFORMED launch-state REFUSES a lone CODEX-VERDICT too"
rm -f "$CLAUDE_PROJECT_DIR/.claude/integration-mode" "$CLAUDE_PROJECT_DIR/.claude/launch-state"
clear_markers

# THE REFUSAL IS NARROWED, AND THAT IS WHY IT REDS NONE OF THE 28 VERDICT
# CASES. A REVIEW-VERDICT is the strictly stronger artifact and satisfies any
# requirement, so an unreadable marker beside one changes nothing. Without this
# case the fix would read as "a bad marker freezes every merge", which is the
# bricking this gate's own contract forbids.
printf 'banana %s charles\n' "$TODAY" > "$CLAUDE_PROJECT_DIR/.claude/integration-mode"
printf 'pass\tci\n' > "$GH_FIXTURES/checks-66"; printf '66aaaa' > "$GH_FIXTURES/sha-66"
printf 'main' > "$GH_FIXTURES/base-66"
vblock standard false 66aaaa > "$GH_FIXTURES/comments-66"
t "$A" 0 "$(cmd 'gh pr merge 66 --admin')" \
  "#322 a MALFORMED marker does NOT block a REVIEW-VERDICT (stronger artifact)"
rm -f "$CLAUDE_PROJECT_DIR/.claude/integration-mode"
clear_markers


# ── THE CLASS TOKEN MUST BE DELIMITED, OR THE CLASS CHECK IS DEFEATED AT THE
# ── ROOT (#322, from a liquid-acre-wallet finding, 2026-09-10) ───────────────
# The wallet reported that ITS gate identifies an adversarial artifact by
# grepping the comment PROSE for the reviewer's name, so a comment SAYING the
# review did not run passes by containing its name. Canon does not do that —
# OBS-082 replaced that grep after lettuce-budget #137 — so the finding does
# not transfer. THE UNDERLYING CLASS DOES, at the other end of the token.
#
# Canon's opener was `/<!-- REVIEW-VERDICT/`, anchored at the FRONT by `<!-- `
# and not at the back. Measured:
#
#   <!-- SELF-REVIEW-VERDICT v1     not matched   (the wallet's exact marker)
#   <!-- REVIEW-VERDICT-NOT-RUN v1  MATCHED       <- accepted as a full review
#   <!-- REVIEW-VERDICTXYZ          MATCHED       <- accepted as a full review
#
# An agent writing an HONEST downgraded marker has it read as the thing the
# marker says it is not. #322 gives the gate a notion of verdict CLASS; a class
# whose token has no terminator cannot be checked, so this is the same ticket.
printf 'pass\tci\n' > "$GH_FIXTURES/checks-67"; printf '67aaaa' > "$GH_FIXTURES/sha-67"
printf 'Honest downgrade.\n\n<!-- REVIEW-VERDICT-NOT-RUN v1\nroute: STANDARD FEATURE\nrigor: standard\ncodex: false\ntargetSHA: 67aaaa\nverdict: PASS\n-->\n' > "$GH_FIXTURES/comments-67"
tmsg "$A" 2 "$(cmd 'gh pr merge 67 --admin')" 'no machine-readable review verdict block' \
  "#322 a REVIEW-VERDICT-NOT-RUN marker is NOT a REVIEW-VERDICT (suffix impostor)"
clear_markers

# THE WALLET'S ACTUAL MARKER — AND THIS CASE DOES *NOT* PIN THE ANCHOR.
# MEASURED, because the round-2 review flagged 67 AND 68 as possibly
# non-discriminating and only one of them was. Reverting the back anchor:
#
#   marker                      anchored   anchor reverted
#   REVIEW-VERDICT v1           exit 0     exit 0      (control: no over-block)
#   REVIEW-VERDICT-NOT-RUN v1   exit 2     exit 0      <- 67 DISCRIMINATES
#   SELF-REVIEW-VERDICT v1      exit 2     exit 2      <- THIS ONE DOES NOT
#
# It cannot discriminate: the FRONT is anchored by the literal `<!-- `, which
# was always correct, so changing the BACK anchor cannot move this case. Kept
# as a regression pin for the marker a fork actually shipped — but LABELLED,
# so it is never read as evidence about the fix above it. An unlabelled case
# that proves nothing is how a suite drifts into certifying by silence.
printf 'pass\tci\n' > "$GH_FIXTURES/checks-68"; printf '68aaaa' > "$GH_FIXTURES/sha-68"
printf 'Self-review only.\n\n<!-- SELF-REVIEW-VERDICT v1\nroute: STANDARD FEATURE\nrigor: standard\ncodex: false\ntargetSHA: 68aaaa\nverdict: PASS\n-->\n' > "$GH_FIXTURES/comments-68"
tmsg "$A" 2 "$(cmd 'gh pr merge 68 --admin')" 'no machine-readable review verdict block' \
  "#322 a SELF-REVIEW-VERDICT marker is NOT a REVIEW-VERDICT (prefix impostor)"
clear_markers

# ...AND THE ANCHOR MUST NOT REJECT THE REAL THING. A terminator test that is
# too strict silently blocks every genuine merge, which is the same bricking in
# the other direction. The real emitters write `<!-- REVIEW-VERDICT v1`.
printf 'pass\tci\n' > "$GH_FIXTURES/checks-69"; printf '69aaaa' > "$GH_FIXTURES/sha-69"
vblock standard false 69aaaa > "$GH_FIXTURES/comments-69"
t "$A" 0 "$(cmd 'gh pr merge 69 --admin')" \
  "#322 the anchored opener still accepts a genuine REVIEW-VERDICT"
clear_markers


# ── THE CHECK MUST NOT BE SATISFIABLE BY DELETING THE THING THAT CHECKS IT ──
# Confirmed MUST_FIX from this PR's round-2 review, reproduced by the verifier
# before it was believed: with per-pr-reviewer.sh REMOVED, case 60's exact
# fixture went exit 2 -> exit 0, and it took the exit-4 refusal with it, since
# that is keyed on the resolver answering at all.
#
# Canon had already rejected "anyone who can delete the resolver can delete the
# gate" for the sibling — check-solo-dev-setup.sh: "fall back to an EQUIVALENT
# regex when a fork has not re-synced its hooks yet, SO THE GATE CANNOT BE
# SATISFIED BY DELETING THE THING THAT CHECKS IT." The realistic vector is not
# malice: per-pr-reviewer.sh is new (#321) and check-solo-dev-setup.sh does not
# list it, so a partial vend leaves the gate present, the resolver absent, and
# the setup check reporting READY.
#
# These run against a COPY of the hooks dir so the real one is never touched.
RESOLVER_TMP=$(mktemp -d)
cp -r "$HOOKS_DIR/." "$RESOLVER_TMP/" 2>/dev/null
rm -f "$RESOLVER_TMP/per-pr-reviewer.sh"
noresolver() { # noresolver <want-exit> <pr> <grep-ere|EMPTY> <label>
  local want="$1" pr="$2" pat="$3" label="$4" err got ok=1
  err=$(printf '{"session_id":"%s","tool_input":{"command":"gh pr merge %s --admin"}}' "$TEST_SID" "$pr" \
        | bash "$RESOLVER_TMP/admin-merge-gate.sh" 2>&1 >/dev/null); got=$?
  [ "$got" -eq "$want" ] || ok=0
  [ "$pat" = "EMPTY" ] || printf '%s' "$err" | grep -Eq "$pat" || ok=0
  if [ "$ok" -eq 1 ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [$A] $label — want exit $want (got $got), stderr ~ /$pat/"
    [ -n "$err" ] && printf '%s\n' "$err" | head -3 | sed 's/^/       | /'
  fi
}
printf 'main' > "$GH_FIXTURES/defbranch"
# (a) RESOLVER GONE, POSTURE DECLARED -> still refuses a lone CODEX-VERDICT.
printf 'parent-branch %s charles\n' "$TODAY" > "$CLAUDE_PROJECT_DIR/.claude/integration-mode"
printf 'live %s charles\n' "$TODAY" > "$CLAUDE_PROJECT_DIR/.claude/launch-state"
printf 'pass\tci\n' > "$GH_FIXTURES/checks-71"; printf '71aaaa' > "$GH_FIXTURES/sha-71"
printf 'main' > "$GH_FIXTURES/base-71"
cxblock true 0 0 71aaaa PASS > "$GH_FIXTURES/comments-71"
noresolver 2 71 'COULD NOT BE ESTABLISHED' \
  "#322 resolver DELETED + posture declared still REFUSES a lone CODEX-VERDICT"
rm -f "$CLAUDE_PROJECT_DIR/.claude/integration-mode" "$CLAUDE_PROJECT_DIR/.claude/launch-state"
clear_markers

# (b) RESOLVER GONE, NOTHING DECLARED -> still merges. THE EXEMPTION IS THE
#     WHOLE JUSTIFICATION and a fix that took it away would brick every fork
#     that has not declared a posture.
printf 'pass\tci\n' > "$GH_FIXTURES/checks-72"; printf '72aaaa' > "$GH_FIXTURES/sha-72"
printf 'main' > "$GH_FIXTURES/base-72"
cxblock true 0 0 72aaaa PASS > "$GH_FIXTURES/comments-72"
noresolver 0 72 EMPTY "#322 resolver DELETED + nothing declared still MERGES (no bricking)"
clear_markers

# (c) RESOLVER GONE, POSTURE DECLARED, REVIEW-VERDICT posted -> no false block.
#     The refusal is narrowed to a LONE codex verdict; the stronger artifact
#     satisfies any requirement, including one nobody can read.
printf 'parent-branch %s charles\n' "$TODAY" > "$CLAUDE_PROJECT_DIR/.claude/integration-mode"
printf 'live %s charles\n' "$TODAY" > "$CLAUDE_PROJECT_DIR/.claude/launch-state"
printf 'pass\tci\n' > "$GH_FIXTURES/checks-73"; printf '73aaaa' > "$GH_FIXTURES/sha-73"
printf 'main' > "$GH_FIXTURES/base-73"
vblock standard false 73aaaa > "$GH_FIXTURES/comments-73"
noresolver 0 73 EMPTY "#322 resolver DELETED + REVIEW-VERDICT is NOT falsely blocked"
rm -f "$CLAUDE_PROJECT_DIR/.claude/integration-mode" "$CLAUDE_PROJECT_DIR/.claude/launch-state"
clear_markers
rm -rf "$RESOLVER_TMP"

rm -f "$GH_FIXTURES/defbranch"
clear_markers

# BOX: a verified Critical > 0 → BLOCK (#133 §5.2 clean gate).
printf 'pass\tci\n' > "$GH_FIXTURES/checks-52"; printf '52aaaa' > "$GH_FIXTURES/sha-52"
cxblock true 1 0 52aaaa BLOCK > "$GH_FIXTURES/comments-52"
tmsg "$A" 2 "$(cmd 'gh pr merge 52 --admin')" 'not CLEAN|critical' \
  "CODEX-VERDICT with a verified Critical BLOCKS (#133 §5.2)"
clear_markers

# BOX: tampered — verdict=PASS over critical=1 → still BLOCK (cross-check, #111 lesson).
printf 'pass\tci\n' > "$GH_FIXTURES/checks-53"; printf '53aaaa' > "$GH_FIXTURES/sha-53"
cxblock true 1 0 53aaaa PASS > "$GH_FIXTURES/comments-53"
tmsg "$A" 2 "$(cmd 'gh pr merge 53 --admin')" 'not CLEAN|critical' \
  "tampered CODEX-VERDICT (PASS over critical=1) still BLOCKS (cross-check)"
clear_markers

# BOX: tampered — verdict=PASS over high=1 → BLOCK.
printf 'pass\tci\n' > "$GH_FIXTURES/checks-54"; printf '54aaaa' > "$GH_FIXTURES/sha-54"
cxblock true 0 1 54aaaa PASS > "$GH_FIXTURES/comments-54"
tmsg "$A" 2 "$(cmd 'gh pr merge 54 --admin')" 'not CLEAN|high' \
  "tampered CODEX-VERDICT (PASS over high=1) still BLOCKS (cross-check)"
clear_markers

# BOX: verdict=BLOCK with zero counts → BLOCK (verdict field load-bearing).
printf 'pass\tci\n' > "$GH_FIXTURES/checks-55"; printf '55aaaa' > "$GH_FIXTURES/sha-55"
cxblock true 0 0 55aaaa BLOCK > "$GH_FIXTURES/comments-55"
tmsg "$A" 2 "$(cmd 'gh pr merge 55 --admin')" 'not CLEAN|verdict=BLOCK' \
  "CODEX-VERDICT verdict:BLOCK does not clear the gate (verdict load-bearing)"
clear_markers

# BOX: stale targetSHA → BLOCK.
printf 'pass\tci\n' > "$GH_FIXTURES/checks-56"; printf '56aaaa' > "$GH_FIXTURES/sha-56"
cxblock true 0 0 56bbbb PASS > "$GH_FIXTURES/comments-56"
tmsg "$A" 2 "$(cmd 'gh pr merge 56 --admin')" 'STALE|targetSHA' \
  "stale CODEX-VERDICT (targetSHA != head) BLOCKS"
clear_markers

# BOX: malformed — missing the high line → BLOCK.
printf 'pass\tci\n' > "$GH_FIXTURES/checks-57"; printf '57aaaa' > "$GH_FIXTURES/sha-57"
printf 'codex review.\n\n<!-- CODEX-VERDICT v1\nroute: STANDARD FEATURE\ncodex: true\ncritical: 0\nverifiers: 3\ntargetSHA: 57aaaa\nverdict: PASS\n-->\n' > "$GH_FIXTURES/comments-57"
tmsg "$A" 2 "$(cmd 'gh pr merge 57 --admin')" 'CODEX-VERDICT|malformed' \
  "malformed CODEX-VERDICT (missing high line) is refused"
clear_markers

# BOX: §5.1 proof — an AUTH-route PR clears via a clean codex block (NO per-route carve-out).
printf 'pass\tci\n' > "$GH_FIXTURES/checks-58"; printf '58aaaa' > "$GH_FIXTURES/sha-58"
cxblock true 0 0 58aaaa PASS "AUTH/SECURITY" > "$GH_FIXTURES/comments-58"
t "$A" 0 "$(cmd 'gh pr merge 58 --admin')" "AUTH route clears via a clean codex block (no per-route carve-out, #133 §5.1)"
marker_is 58 "codex path AUTH route arms the ratchet"
clear_markers

# BOX: precedence — when BOTH blocks are posted, the REVIEW-VERDICT (adversarial) path
# is taken; a clean full REVIEW-VERDICT on an AUTH diff PASSES even beside a BLOCK codex block.
printf 'pass\tci\n'                       > "$GH_FIXTURES/checks-59"
printf 'apps/web/app/api/pay/route.ts\n'  > "$GH_FIXTURES/diff-59"
printf '59aaaa'                           > "$GH_FIXTURES/sha-59"
{ vblock full true 59aaaa "AUTH/SECURITY"; cxblock false 0 0 59aaaa BLOCK "AUTH/SECURITY"; } > "$GH_FIXTURES/comments-59"
t "$A" 0 "$(cmd 'gh pr merge 59 --admin')" "REVIEW-VERDICT present → adversarial path taken; clean full review PASSES beside a BLOCK codex block"
marker_is 59 "review-verdict precedence over codex block"
clear_markers
# Leave declared-mode SET (as it was before this block) — downstream cases depend on it.
rm -f "$GH_FIXTURES"/*
declare_ok

# ---------------------------------------------------------------------------
# BOX: RA-04 (#102) — the rules digest is injected at every agent spawn. Two
# enforcement surfaces, tested by construction (grep contracts, offline):
#   (A) EXECUTOR PATH — review-adversarial.js spawns the review/fix/cross-model
#       sub-agents. Injection is enforced IN CODE via a withDigest() wrapper on
#       EVERY agent() call. This is the strongest form: it is runnable code, so
#       a spawn cannot be born blind. A NEW un-wrapped agent() spawn is a
#       regression — the negative check below catches it. (Same offline limit as
#       the verdict-block contract: this Workflow-sandbox script can't be run
#       standalone, so a source contract is the closure.)
#   (B) SPAWN-CONTRACT PATH — the orchestrator that spawns BUILD agents is a
#       prompt-driven agent, not a script, so there is no runnable interception
#       point; the strongest available form is a NON-OPTIONAL step in the spawn
#       snippet, guarded here so the mandate can't be quietly dropped.
RA04_EMITTER="$HOOKS_DIR/../workflows/review-adversarial.js"
RA04_SNIPPET="$HOOKS_DIR/../../prompts/snippets/spawn-sub-agent-from-orchestrator.md"
RA07_ORCH_SNIPPET="$HOOKS_DIR/../../prompts/snippets/orchestrate-parent-ticket.md"

# (A1) the withDigest() wrapper exists.
if grep -q 'const withDigest =' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] RA-04: withDigest() injection wrapper missing"; fi
# (A2) the digest artifact is named IN THE PREAMBLE (its read directive), not
#      merely somewhere in the file — so the contract fails if the preamble drops
#      the reference, independent of the guard/comment lines (PR #115 R1 SHOULD_FIX:
#      a bare `grep RULES.digest` matched the guard/comment and stayed green even
#      if the preamble lost it).
if grep -qF 'cat "$(git rev-parse --show-toplevel)/RULES.digest.md"' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] RA-04: preamble no longer names RULES.digest.md (read directive)"; fi
# (A3) injection is IDEMPOTENT via a SENTINEL, and the sentinel is the unique
#      banner DIGEST_MARKER defined as the preamble's opening line.
if grep -qF "const DIGEST_MARKER = 'INJECTED CONTEXT — RULES DIGEST'" "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] RA-04: DIGEST_MARKER sentinel banner missing/renamed"; fi
# (A5) the idempotency guard is POSITION-ANCHORED — startsWith(DIGEST_MARKER),
#      never a substring includes(). A real injection always prepends the banner at
#      index 0; payload text (Change summary / EVIDENCE) can CONTAIN the banner when
#      the diff under review is about the digest — this very epic — but not START
#      with it, so a substring guard would skip injection and spawn a blind sub-agent
#      (PR #115 R1 MUST_FIX + R2 residual). Behavioral proof follows in A6; this is
#      the cheap always-on source pin.
ra04_guard=$(grep -E 'const withDigest =' "$RA04_EMITTER")
if printf '%s' "$ra04_guard" | grep -qF 'startsWith(DIGEST_MARKER)' \
   && ! printf '%s' "$ra04_guard" | grep -qF '.includes('; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] RA-04: guard must be position-anchored (startsWith(DIGEST_MARKER)), never a substring includes()"; fi
# (A6) BEHAVIORAL proof (PR #115 R2 FINDING 2): a source-grep can't tell startsWith
#      from includes, nor catch an inverted ternary. Slice the self-contained
#      RA04-PURE region out of the workflow and actually EXERCISE withDigest() under
#      node (the same source-slice technique used elsewhere in this suite). Three
#      cases, each a distinct assertion. node-gated: skipped (never failed) when no
#      node interpreter exists, mirroring the python-backed checks above.
RA04_NODE=""
for _c in node nodejs; do
  if command -v "$_c" >/dev/null 2>&1 && "$_c" -e '' >/dev/null 2>&1; then RA04_NODE="$_c"; break; fi
done
if [ -n "$RA04_NODE" ]; then
  RA04_SLICE="$TMP/withdigest-slice.cjs"
  awk '/RA04-PURE-START/{f=1;next} /RA04-PURE-END/{f=0} f' "$RA04_EMITTER" > "$RA04_SLICE"
  cat >> "$RA04_SLICE" <<'RA04EOF'

// behavioral assertions — payload that quotes the banner mid-string must STILL inject
const midStr = 'reviewer finding — EVIDENCE quotes the banner line "' + DIGEST_MARKER + '" from the diff under review';
const alreadyInjected = DIGEST_PREAMBLE + 'the real task body';
const nonString = { prompt: 'not a string' };
const out = [];
// (a) marker mid-string but NOT at start (the self-referential bug) → still injected
out.push('case-a ' + (typeof withDigest(midStr) === 'string' && withDigest(midStr).startsWith(DIGEST_PREAMBLE) && withDigest(midStr) !== midStr ? 'PASS' : 'FAIL'));
// (b) already starts with the banner → returned UNCHANGED (idempotent, no double-inject)
out.push('case-b ' + (withDigest(alreadyInjected) === alreadyInjected ? 'PASS' : 'FAIL'));
// (c) non-string → passed through unchanged (identity)
out.push('case-c ' + (withDigest(nonString) === nonString ? 'PASS' : 'FAIL'));
// RA-07 (#105) ACTIVE-CORRECTIONS OVERLAY — renderCorrections() reads the gitignored
// store (path from $CORRECTIONS_STORE, set by the harness) and layers a BINDING block
// in AT INJECT TIME. This is the propagation the design promises; PR #116 tried to do
// it via the committed digest and could not reach the lanes. The store is absent for
// a/b/c above (so those baselines are unaffected), written here, then removed.
const fs = require('fs');
try { fs.unlinkSync(CORRECTIONS_STORE); } catch (_) {}
// (d) with corrections in the store, a fresh injection CARRIES them (text present),
//     STILL starts with the digest banner (idempotency sentinel intact), and renders
//     both lines in list order under the ACTIVE CORRECTIONS heading.
fs.writeFileSync(CORRECTIONS_STORE,
  '# header comment ignored\n' +
  '2026-08-04T00:00:00Z\tstop over-running adversarial reviews\n' +
  '2026-08-04T00:01:00Z\tkeep PRs under 400 lines\n');
const injected = withDigest(midStr);
out.push('case-d ' + (
  typeof injected === 'string' &&
  injected.startsWith(DIGEST_MARKER) &&
  injected.indexOf('ACTIVE CORRECTIONS') !== -1 &&
  injected.indexOf('stop over-running adversarial reviews') !== -1 &&
  injected.indexOf('keep PRs under 400 lines') !== -1 &&
  injected.indexOf('  1. stop over-running adversarial reviews') !== -1 &&
  injected.indexOf('  2. keep PRs under 400 lines') !== -1
    ? 'PASS' : 'FAIL'));
// (e) an already-injected prompt is returned UNCHANGED even with corrections present —
//     no second digest block AND no duplicated corrections block (idempotency holds
//     for the overlay too).
out.push('case-e ' + (withDigest(DIGEST_PREAMBLE + 'body') === DIGEST_PREAMBLE + 'body' ? 'PASS' : 'FAIL'));
// (f) absent/empty store → baseline unchanged, fork-safe: NO ACTIVE CORRECTIONS block.
try { fs.unlinkSync(CORRECTIONS_STORE); } catch (_) {}
const bare = withDigest(midStr);
out.push('case-f ' + (bare.indexOf('ACTIVE CORRECTIONS') === -1 && bare.startsWith(DIGEST_PREAMBLE) ? 'PASS' : 'FAIL'));
// (g) scopeFailure — a review that CRASHED must not read as a review that
//     found nothing. agent() returns null on a terminal API error, and the
//     scope result was the one unguarded deref (observed live: ENOTFOUND ->
//     "null is not an object (evaluating 'scope.dimensions')").
out.push('case-g1 ' + (scopeFailure(null)      !== null ? 'PASS' : 'FAIL'));
out.push('case-g2 ' + (scopeFailure(undefined) !== null ? 'PASS' : 'FAIL'));
out.push('case-g3 ' + (scopeFailure({})        !== null ? 'PASS' : 'FAIL'));
out.push('case-g4 ' + (scopeFailure({dimensions: 'correctness'}) !== null ? 'PASS' : 'FAIL'));
// ZERO dimensions is the vacuous gate wearing the schema's clothes: SCOPE_SCHEMA
// constrains dimension VALUES but not the array's LENGTH, so [] would mean a
// PASS over nothing reviewed.
out.push('case-g5 ' + (scopeFailure({dimensions: []}) !== null ? 'PASS' : 'FAIL'));
// ...and a real scope must pass cleanly, or the guard would block every review.
out.push('case-g6 ' + (scopeFailure({dimensions: ['correctness']}) === null ? 'PASS' : 'FAIL'));
out.push('case-g7 ' + (scopeFailure({dimensions: ['correctness','tests'], summary: 'x'}) === null ? 'PASS' : 'FAIL'));
// (h) the ABORT itself, executed. Round-1 review neutered the guard body and
//     all three text pins stayed green — text cannot tell a guard that throws
//     from one that does not. These run it.
const threw = (v) => { try { assertScopeUsable(v); return false } catch (e) { return /REVIEW DID NOT RUN/.test(e.message) } };
out.push('case-h1 ' + (threw(null)                    ? 'PASS' : 'FAIL'));
out.push('case-h2 ' + (threw({})                      ? 'PASS' : 'FAIL'));
out.push('case-h3 ' + (threw({dimensions: []})        ? 'PASS' : 'FAIL'));
out.push('case-h4 ' + (threw({dimensions: 'x'})       ? 'PASS' : 'FAIL'));
// ...and a USABLE scope must NOT throw, or every review would abort.
out.push('case-h5 ' + (!threw({dimensions: ['correctness']}) ? 'PASS' : 'FAIL'));
// The message must name the specific cause, not just the generic banner.
let h6 = false; try { assertScopeUsable({dimensions: []}) } catch (e) { h6 = /ZERO review dimensions/.test(e.message) }
out.push('case-h6 ' + (h6 ? 'PASS' : 'FAIL'));

// ---- OBS-137: the executor must refuse to run when it cannot confirm it is
// the CURRENT file on disk. `Workflow({name})` resolved a pre-#186 copy, and
// #202 came back PASS with five dead agents because the older code bucketed
// their findings as `refuted`. A merged fix that is not the code that runs is
// worse than no fix.
//
// These cases are PAIRED in both directions: every refusal case is matched by
// an acceptance case, because a table of all-refusals passes with the function
// replaced by `throw`, and a table of all-acceptances passes with it replaced
// by `() => null`. (patterns/sweep-and-verify-discipline.md, "Controls must differ")
const RUN = 'ra-test-rev-1';

// --- executorStaleness: null means "verifiably current", a string is the cause.
out.push('case-i1 ' + (executorStaleness(RUN, RUN) === null ? 'PASS' : 'FAIL'));
// Agents return prose; surrounding whitespace must not read as a stale copy.
out.push('case-i2 ' + (executorStaleness(RUN, '  ' + RUN + '\n') === null ? 'PASS' : 'FAIL'));
// A DIFFERENT revision is the case the whole ticket exists for.
const i3 = executorStaleness(RUN, 'ra-2026-08-01-old');
out.push('case-i3 ' + (typeof i3 === 'string' && /STALE COPY/.test(i3) ? 'PASS' : 'FAIL'));
// ...and it must name BOTH revisions, or the operator cannot tell which copy ran.
out.push('case-i4 ' + (typeof i3 === 'string' && i3.indexOf(RUN) !== -1 && i3.indexOf('ra-2026-08-01-old') !== -1 ? 'PASS' : 'FAIL'));
// UNREADABLE is the agent saying it could not look. "Could not check" is never
// "checked and it was fine".
//
// These assert the SPECIFIC branch, not merely that SOME string came back. The
// first cut asserted `typeof === 'string'`, which every refusal branch satisfies
// — so deleting the dedicated UNREADABLE or missing-field branch left these
// green while the fallback quietly reported a CURRENT executor as a STALE COPY.
// A test that cannot tell a right answer from a wrong one with the same shape is
// the vacuous control this suite exists to prevent (#206 review, tests lane).
const staleWhy = (v) => { const r = executorStaleness(RUN, v); return typeof r === 'string' ? r : '' };
// `/could not read/` ALONE is vacuous: the mismatch fallback echoes the agent's
// answer verbatim, so an answer containing that phrase matches the fallback too
// — case-i22 passed with the entire UNREADABLE branch DELETED (#206 round-4
// review, reproduced by mutation). The branch is identified by what only it
// does: name the unreadable cause WITHOUT asserting staleness.
const unreadableWhy = (why) => /could not read/.test(why) && !/STALE COPY/.test(why) && !/could not be parsed/.test(why);
out.push('case-i5 ' + (/could not read/.test(staleWhy('UNREADABLE')) ? 'PASS' : 'FAIL'));
// A MISSING field is the schema-violation path: absent, empty, whitespace-only,
// and wrong-type must all refuse rather than default to current — and all four
// must land in the MISSING branch, not the mismatch one.
out.push('case-i6 ' + (/no on-disk EXECUTOR_REVISION at all/.test(staleWhy(undefined)) ? 'PASS' : 'FAIL'));
out.push('case-i7 ' + (/no on-disk EXECUTOR_REVISION at all/.test(staleWhy('')) ? 'PASS' : 'FAIL'));
out.push('case-i8 ' + (/no on-disk EXECUTOR_REVISION at all/.test(staleWhy('   ')) ? 'PASS' : 'FAIL'));
// A non-string must not reach .trim() and must not be compared loosely to the
// running revision — it is an unusable answer, not a match.
out.push('case-i9 ' + (/no on-disk EXECUTOR_REVISION at all/.test(staleWhy(42)) ? 'PASS' : 'FAIL'));

// --- assertExecutorCurrent: the abort. Exercised by RUNNING it, not by
// grepping for it — #202 proved a substring assertion cannot tell a live
// branch from a dead one.
const threwExec = (onDisk) => { try { assertExecutorCurrent(RUN, onDisk); return false } catch (e) { return e } };
// The ACCEPTANCE arm. Without this, neutering the guard to always-throw passes.
out.push('case-i10 ' + (threwExec(RUN) === false ? 'PASS' : 'FAIL'));
// The three refusal arms.
out.push('case-i11 ' + (threwExec('ra-2026-08-01-old') !== false ? 'PASS' : 'FAIL'));
out.push('case-i12 ' + (threwExec('UNREADABLE') !== false && threwExec(undefined) !== false ? 'PASS' : 'FAIL'));
// The message must state that NO VERDICT EXISTS. A refusal an operator reads as
// "the review found nothing" is the same instrument-that-lies failure one level up.
const i13 = threwExec('ra-2026-08-01-old');
out.push('case-i13 ' + (i13 !== false && /NO VERDICT WAS PRODUCED/.test(i13.message) && /scriptPath/.test(i13.message) ? 'PASS' : 'FAIL'));

// --- DECORATION. An LLM asked for "the value" returns it decorated about as
// often as bare. Round 1 of #206's review reproduced quoted / whole-line /
// trailing-period answers each refusing a CURRENT executor, with a message that
// then asserts the run is a STALE COPY — the instrument lying, in the guard
// written to stop instruments lying.
//
// PAIRED IN BOTH DIRECTIONS, and the second direction is the load-bearing one:
// the obvious "fix" is `disk.includes(running)`, which would accept a STALE
// revision quoted inside prose. i17 and i18 are what stop the loosening from
// being over-applied into the bypass.
out.push('case-i14 ' + (executorStaleness(RUN, "'" + RUN + "'") === null ? 'PASS' : 'FAIL'));
out.push('case-i15 ' + (executorStaleness(RUN, "const EXECUTOR_REVISION = '" + RUN + "'") === null ? 'PASS' : 'FAIL'));
out.push('case-i16 ' + (executorStaleness(RUN, '"' + RUN + '".') === null ? 'PASS' : 'FAIL'));
// A DIFFERENT revision, decorated exactly the same way, must still refuse.
out.push('case-i17 ' + (/STALE COPY/.test(staleWhy("'ra-2026-08-01-old'")) ? 'PASS' : 'FAIL'));
// A value that merely CONTAINS the running revision is not a report of it. The
// form is WHITESPACE-FREE deliberately: prose now routes to the un-parseable
// branch before the compare, which would mask the `disk.includes(running)`
// loosening this case exists to catch. Stripped to the shape that still reaches
// the compare, it discriminates again — and round 5 only noticed because adding
// the parse branch RED-FAILED the old form instead of silently weakening it.
out.push('case-i18 ' + (/STALE COPY/.test(staleWhy('prefix-' + RUN + '-suffix')) ? 'PASS' : 'FAIL'));
// ...and the prose form must refuse with the TRUE cause rather than asserting
// staleness about a repo file nobody read.
out.push('case-i36 ' + (/could not be parsed/.test(staleWhy('I think it is probably ' + RUN + ' but I did not check')) ? 'PASS' : 'FAIL'));
// PAIRED: a decorated STALE value must also refuse — the parse branch must not
// become a soft landing that hides real staleness.
out.push('case-i37 ' + (staleWhy('- ra-2026-08-01-old (from disk)') !== '' ? 'PASS' : 'FAIL'));
// ...and an answer that normalizes away to nothing is a missing answer, which
// must refuse rather than compare '' against the running revision by accident.
out.push('case-i19 ' + (/normalizes to nothing/.test(staleWhy("''")) ? 'PASS' : 'FAIL'));
// NEAR-MISS UNREADABLE. An agent told to answer one literal token answers around
// it. These must reach the "could not read" branch, not the mismatch branch —
// both refuse, so nothing is laundered either way, but a refusal whose stated
// cause is FALSE ("the repo's file is 'I could not read it'") is how a guard
// gets bypassed or deleted (#206 review, deferred note).
out.push('case-i20 ' + (unreadableWhy(staleWhy('unreadable')) ? 'PASS' : 'FAIL'));
out.push('case-i21 ' + (unreadableWhy(staleWhy('UNREADABLE: permission denied')) ? 'PASS' : 'FAIL'));
out.push('case-i22 ' + (unreadableWhy(staleWhy('I could not read the file')) ? 'PASS' : 'FAIL'));
// PAIRED THE OTHER WAY: widening the match must not swallow a real revision, and
// must not turn a genuine mismatch into a soft "could not read".
out.push('case-i23 ' + (/STALE COPY/.test(staleWhy('ra-2026-08-01-old')) ? 'PASS' : 'FAIL'));
// i24 was a byte-identical copy of i1 — zero discrimination, presented as the
// second half of a pairing (#206 round-2 review). It is now the BACKTICK arm of
// the quote strip, which had no coverage at all: an untested arm in a guard
// whose whole premise is that text pins cannot tell a live branch from a dead one.
out.push('case-i24 ' + (executorStaleness(RUN, '`' + RUN + '`') === null ? 'PASS' : 'FAIL'));
// MULTI-LINE. The prompt asks for "the line that assigns it", which reliably
// produces that line WITH prose around it. Without /m the anchor is end-of-input
// only, so a CURRENT executor was refused as a STALE COPY — reproduced by the
// reviewer against the shipped slice.
out.push('case-i25 ' + (executorStaleness(RUN, "Here is the line:\nconst EXECUTOR_REVISION = '" + RUN + "'\nthat is all") === null ? 'PASS' : 'FAIL'));
// A trailing comment must not be swallowed into the value by a greedy capture.
out.push('case-i26 ' + (executorStaleness(RUN, "const EXECUTOR_REVISION = '" + RUN + "' // OBS-137") === null ? 'PASS' : 'FAIL'));
// PAIRED: the looser extraction must still refuse a STALE value in those shapes.
out.push('case-i27 ' + (/STALE COPY/.test(staleWhy("Here is the line:\nconst EXECUTOR_REVISION = 'ra-2026-08-01-old'\nthat is all")) ? 'PASS' : 'FAIL'));
out.push('case-i28 ' + (/STALE COPY/.test(staleWhy("const EXECUTOR_REVISION = 'ra-2026-08-01-old' // OBS-137")) ? 'PASS' : 'FAIL'));
// MORE UNREADABLE PHRASINGS. The first cut matched the three phrasings its own
// comment happened to name — the enumeration WAS the coverage. These are the
// absence/failure shapes the prompt itself invites ("or the constant is absent").
out.push('case-i29 ' + (unreadableWhy(staleWhy('file not found')) ? 'PASS' : 'FAIL'));
out.push('case-i30 ' + (unreadableWhy(staleWhy('the constant is absent')) ? 'PASS' : 'FAIL'));
out.push('case-i31 ' + (unreadableWhy(staleWhy('N/A')) ? 'PASS' : 'FAIL'));
out.push('case-i32 ' + (unreadableWhy(staleWhy('failed to read .claude/workflows/review-adversarial.js')) ? 'PASS' : 'FAIL'));
// i33 and i34 were BYTE-IDENTICAL to i23 and i1 — the very defect the comment
// above i24 says was found and removed, reintroduced twice in the same commit
// that removed it (#206 round-3 review, confirmed by sort|uniq over the case
// expressions). They now cover the two arms nothing else reaches.
//
// AMBIGUITY: a pasted diff or before/after pair carries TWO assignments, and the
// extractor silently took the FIRST — which in a diff is the OLD value, so a
// CURRENT executor came back reported as stale.
out.push('case-i33 ' + (/MORE THAN ONE/.test(staleWhy("-const EXECUTOR_REVISION = 'ra-2026-08-01-old'\n+const EXECUTOR_REVISION = '" + RUN + "'")) ? 'PASS' : 'FAIL'));
// ...and the widened UNREADABLE alternation must not misroute an answer whose
// PROSE contains one of its phrases while the extracted value is a real revision.
out.push('case-i34 ' + (executorStaleness(RUN, "const EXECUTOR_REVISION = '" + RUN + "'  // not found in cache") === null ? 'PASS' : 'FAIL'));
// The ambiguity COUNTER keys on the assignment (`EXECUTOR_REVISION` followed by
// `=`), not on the bare identifier — otherwise an answer that merely NAMES the
// constant while quoting it once would be refused as ambiguous, and that is a
// natural way for an agent to answer. (The first cut of this case was itself a
// byte-identical copy of i15, caught by the same sort|uniq check that found the
// i33/i34 duplicates. Written down because the recurrence is the point: the
// dedupe check is now the control, not the intention to avoid duplicates.)
out.push('case-i35 ' + (executorStaleness(RUN, "The EXECUTOR_REVISION constant is on this line: const EXECUTOR_REVISION = '" + RUN + "'") === null ? 'PASS' : 'FAIL'));
console.log(out.join('\n'));
RA04EOF
  RA04_BEH=$(CORRECTIONS_STORE="$TMP/ra04-corrections-store" "$RA04_NODE" "$RA04_SLICE" 2>&1)
  for _case in a b c d e f g1 g2 g3 g4 g5 g6 g7 h1 h2 h3 h4 h5 h6 i1 i2 i3 i4 i5 i6 i7 i8 i9 i10 i11 i12 i13 i14 i15 i16 i17 i18 i19 i20 i21 i22 i23 i24 i25 i26 i27 i28 i29 i30 i31 i32 i33 i34 i35 i36 i37; do
    if printf '%s\n' "$RA04_BEH" | grep -q "case-$_case PASS"; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] RA-04 behavioral case-$_case (withDigest source-slice): $RA04_BEH"; fi
  done

  # ---- TWO GUARDS ON THIS BLOCK'S OWN BOOKKEEPING (#206 round-4) ----
  # Both close failures that actually happened WHILE WRITING THIS PR, which is
  # why they are mechanisms and not resolutions to be careful.
  #
  # (1) REGISTRATION. The list above is hand-maintained and only fails loud in
  # ONE direction: a name removed from the slice but left in the list reds
  # (no PASS to grep), but a case ADDED to the slice and forgotten here RUNS AND
  # IS NEVER READ — it can be FAIL while the suite stays green. That is exactly
  # what happened on this PR's first commit: 13 assertions ran unchecked and the
  # suite reported all-green. A control that runs but is never read is the same
  # class OBS-137 is about, one level down.
  # The name must be followed by a literal space-quote, so this does not match the
  # DISTINCTNESS grep pattern printed a few lines below (which contains
  # `case-i[0-9]* '`) — the first cut of this guard matched its own source and
  # reported a phantom case named "i". A bookkeeping guard that trips over its own
  # text is not a guard.
  _slice_names=$(grep -o "out.push('case-[a-z0-9]* '" "$0" | sed "s/.*case-//; s/ '\$//" | sort -u)
  # DERIVED from the loop's own list, never a second copy of it. The first cut
  # hand-repeated the names here, which is two hand-maintained lists that can
  # drift — a bookkeeping guard whose bookkeeping needs its own guard.
  _listed_names=$(grep -o 'for _case in [a-z0-9 ]*; do' "$0" | head -1 \
    | sed 's/for _case in //; s/; do//' | tr ' ' '\n' | grep -v '^$' | sort -u)
  _unregistered=$(comm -23 <(printf '%s\n' "$_slice_names") <(printf '%s\n' "$_listed_names"))
  if [ -z "$_unregistered" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] RA-04: case(s) exist in the slice but are NOT in the checked list, so they run unread: $(printf '%s' "$_unregistered" | tr '\n' ' ')"; fi

  # (2) DISTINCTNESS. sweep-and-verify-discipline.md §"Controls must differ": two
  # byte-identical assertions cannot disagree, so the second contributes zero
  # discriminating power while inflating a published case count. This recurred
  # THREE times on this PR — i24, then i33/i34 in the very commit that removed
  # i24, then i35 while fixing those — so per LC-12 the response stops being
  # another note and becomes the thing that makes it impossible.
  _dupes=$(grep -o "out.push('case-i[0-9]* ' + (.*" "$0" | sed "s/case-i[0-9]* //" | sort | uniq -d)
  if [ -z "$_dupes" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] RA-04: byte-identical case expression(s) — a duplicated assertion cannot disagree with its twin: $(printf '%s' "$_dupes" | head -2)"; fi

else
  echo "note: no node interpreter — RA-04 withDigest behavioral slice (A6) skipped"
fi
# ── #264: THE TARGET REACHES git AND A SHELL — VALIDATE IT ONCE ─────────────
# An agent-supplied target was handed to git unvalidated. `range:--output=<path>`
# truncates <path> to 0 bytes; `range:a..b; curl evil` is interpolated into
# diffCmd, which five sub-agent prompts instruct an agent to RUN.
#
# PR #252's guard was reverted after a round-4 review found FOUR defects. Two
# shape these cases:
#   * it normalized differently from its consumers, so `RANGE:--output=` (any
#     non-`range:` 6-char prefix) passed the guard and truncated the file
#   * its only behavioral test executed a RE-TYPED COPY, so neutering the SHIPPED
#     guard left all 8 assertions green
# So these slice the SHIPPED region out of BOTH executors and execute it.
# NOT a space-joined string: this repo lives under "…/Lettuce Build/…", so an
# unquoted expansion word-splits the PATH and iterates over "Lettuce".
TGT_EMITTER_1="$HOOKS_DIR/../workflows/review-adversarial.js"
TGT_EMITTER_2="$HOOKS_DIR/../workflows/codex-review.js"
# THE REGION IS DUPLICATED IN TWO STANDALONE EXECUTORS (no shared-module
# convention exists for workflows). Duplication is only safe if drift is
# impossible, so assert byte-identity rather than trusting it.
_tgt_h=""
for _e in "$TGT_EMITTER_1" "$TGT_EMITTER_2"; do
  _h=$(awk '/TARGET-PARSE-PURE-START/{f=1} f{print} /TARGET-PARSE-PURE-END/{f=0}' "$_e" | sha256sum | cut -d' ' -f1)
  [ -z "$_tgt_h" ] && _tgt_h="$_h"
  if [ "$_h" = "$_tgt_h" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [#264] TARGET-PARSE-PURE differs between executors — one normalization is the whole fix"; fi
done
if [ -n "$RA04_NODE" ]; then
  for _e in "$TGT_EMITTER_1" "$TGT_EMITTER_2"; do
    _name=$(basename "$_e")
    TGT_SLICE="$TMP/target-parse-$_name.cjs"
    awk '/TARGET-PARSE-PURE-START/{f=1;next} /TARGET-PARSE-PURE-END/{f=0} f' "$_e" > "$TGT_SLICE"
    cat >> "$TGT_SLICE" <<'TGTEOF'
const refuse = (t) => { try { parseTarget(t); return false } catch (e) { return true } };
const accept = (t) => { try { return parseTarget(t).arg } catch (e) { return null } };
const out = [];
// Truncation primitive — the filed reproduction.
out.push('tgt-1 ' + (refuse('range:--output=/tmp/sentinel.txt') ? 'PASS' : 'FAIL'));
// DEFECT 1 of the reverted guard: a non-`range:` 6-char prefix reached the same argv.
out.push('tgt-2 ' + (refuse('RANGE:--output=/tmp/sentinel.txt') ? 'PASS' : 'FAIL'));
// DEFECT 3: the value reaches a SHELL, so a leading-char test is the wrong shape.
out.push('tgt-3 ' + (refuse('range:origin/main..HEAD; curl evil') ? 'PASS' : 'FAIL'));
out.push('tgt-4 ' + (refuse('range:origin/main..HEAD | curl evil') ? 'PASS' : 'FAIL'));
out.push('tgt-5 ' + (refuse('range:origin/main..HEAD `curl evil`') ? 'PASS' : 'FAIL'));
// An option AFTER a space also passed the reverted guard.
out.push('tgt-6 ' + (refuse('range:--output=x --name-only') ? 'PASS' : 'FAIL'));
out.push('tgt-7 ' + (refuse('pr:252; rm -rf /') ? 'PASS' : 'FAIL'));
// CONTROLS THAT MUST DIFFER — a table of all-refusals passes with parseTarget
// replaced by `throw`. These fail if the allowlist is too strict.
out.push('tgt-8 ' + (accept('range:origin/main..HEAD') === 'origin/main..HEAD' ? 'PASS' : 'FAIL'));
out.push('tgt-9 ' + (accept('pr:252') === '252' ? 'PASS' : 'FAIL'));
out.push('tgt-10 ' + (accept('range:HEAD~3..HEAD') === 'HEAD~3..HEAD' ? 'PASS' : 'FAIL'));
// The endpoint resolver takes the PARSED arg — a third normalization was the drift.
out.push('tgt-11 ' + (rangeTipOf('origin/main...HEAD') === 'HEAD' ? 'PASS' : 'FAIL'));
out.push('tgt-12 ' + (rangeTipOf('v1.2.3..main') === 'main' ? 'PASS' : 'FAIL'));
console.log(out.join('\n'));
TGTEOF
    _tgt_out=$("$RA04_NODE" "$TGT_SLICE" 2>&1) || _tgt_out="case-RUN FAIL ($_tgt_out)"
    _tgt_n=$(printf '%s\n' "$_tgt_out" | grep -c 'PASS$')
    if [ "$_tgt_n" -eq 12 ]; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [#264] $_name target-parse slice: $_tgt_n/12 cases passed"
      printf '%s\n' "$_tgt_out" | grep -v 'PASS$' | head -4 | sed 's/^/       | /'; fi
  done
  # NO RESIDUAL NORMALIZATION. Acceptance 1: one parse, consumed everywhere. A
  # surviving .slice(6) is a second normalization, which is defect 1's mechanism.
  for _e in "$TGT_EMITTER_1" "$TGT_EMITTER_2"; do
    if grep -n 'target\.slice(' "$_e" | grep -qv '^[0-9]*://'; then
      FAIL=$((FAIL+1)); echo "FAIL [#264] $(basename "$_e") still slices the raw target — one normalization is the fix"
    else PASS=$((PASS+1)); fi
  done
else
  echo "note: no node interpreter — #264 target-parse slice skipped"
fi

# ---------------------------------------------------------------------------
# BOX: K1 CROSS-REPO SCOPING (2026-09-26 liquid-acre-wallet back-port). A session
# in repo X reviewing a change in repo Y used to build every command against X —
# and the DEFAULT `range:` target resolves fine there, so the run reviewed a
# valid, non-empty, WRONG diff and could certify PASS. The validation, the
# command builder and the prompt note are all in REPO-SCOPE-PURE and are EXECUTED
# here; only their call sites in the (top-level-await) body are source-pinned.
REPO_SCOPE_EMITTER="$RA04_EMITTER"
if grep -q 'REPO-SCOPE-PURE-START' "$REPO_SCOPE_EMITTER" && grep -q 'REPO-SCOPE-PURE-END' "$REPO_SCOPE_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] K1: REPO-SCOPE-PURE region markers missing"; fi
if [ -n "$RA04_NODE" ]; then
  RS_SLICE="$TMP/repo-scope-slice.cjs"
  # rangeTipOf lives in TARGET-PARSE-PURE; the builder uses it, so both are sliced.
  awk '/TARGET-PARSE-PURE-START/{f=1;next} /TARGET-PARSE-PURE-END/{f=0} f' "$REPO_SCOPE_EMITTER" > "$RS_SLICE"
  awk '/REPO-SCOPE-PURE-START/{f=1;next} /REPO-SCOPE-PURE-END/{f=0} f' "$REPO_SCOPE_EMITTER" >> "$RS_SLICE"
  cat >> "$RS_SLICE" <<'RSEOF'
const out = [];
const ck = (name, ok) => out.push(name + ' ' + (ok ? 'PASS' : 'FAIL'));
const why = (fn) => { try { fn(); return null } catch (e) { return String(e && e.message) } };
// Probes. DIR/REMOTES answer like a working fs + git; NOPROBE is the OBS-254
// runtime (no require): every question comes back "could not tell".
const probe = (dir, remotes) => ({ isDir: () => dir, remotes: () => remotes });
const OK = probe(true, ['https://github.com/o/n.git']);
const NOPROBE = probe(null, null);
// ── ABSENT = UNSCOPED, and every command byte-identical to before K1 ──────
ck('rs-absent',       parseRepoScope(undefined, undefined, OK) === null);
// Third codex review of #437: ONLY `undefined` is absent. '' / null for both is
// what two unset env vars interpolate to, and reading it as "unscoped" silently
// reviewed the SESSION repo. (This case used to assert the opposite.)
ck('rs-empty-both-throws', !!why(() => parseRepoScope('', '', OK)) && !!why(() => parseRepoScope(null, null, OK)));
ck('rs-empty-one-throws',  !!why(() => parseRepoScope('o/n', '', OK)) && !!why(() => parseRepoScope(null, '/r', OK)));
const U_PR = scopedCommands({ kind: 'pr', arg: '14' }, null);
const U_RG = scopedCommands({ kind: 'range', arg: 'origin/main...HEAD' }, null);
ck('cmd-u-pr-diff',   U_PR.diffCmd === 'gh pr diff 14');
ck('cmd-u-pr-sha',    U_PR.shaCmd === 'gh pr view 14 --json headRefOid -q .headRefOid');
ck('cmd-u-pr-probe',  U_PR.probeBin === 'gh' && JSON.stringify(U_PR.probeArgs) === JSON.stringify(['pr', 'diff', '14', '--name-only']));
ck('cmd-u-rg-diff',   U_RG.diffCmd === 'git diff origin/main...HEAD');
ck('cmd-u-rg-sha',    U_RG.shaCmd === 'git rev-parse HEAD');
ck('cmd-u-rg-probe',  U_RG.probeBin === 'git' && JSON.stringify(U_RG.probeArgs) === JSON.stringify(['diff', '--name-only', 'origin/main...HEAD']));
ck('cmd-u-codex',     U_RG.codexRoot === '"$(git rev-parse --show-toplevel)"');
ck('note-u-empty',    repoNote(null, 'scope') === '' && repoNote(null, 'review') === '');
// ── REQUIRED TOGETHER, both directions ────────────────────────────────────
const onlyRepo = why(() => parseRepoScope('o/n', undefined, OK));
const onlyPath = why(() => parseRepoScope(undefined, '/r', OK));
ck('rs-repo-only',    !!onlyRepo && /TOGETHER/.test(onlyRepo) && /REVIEW DID NOT RUN/.test(onlyRepo));
ck('rs-path-only',    !!onlyPath && /TOGETHER/.test(onlyPath));
ck('rs-path-only-e',  !!why(() => parseRepoScope('', '/r', OK)));
// ── repo shape: the allowlist, with near-misses on BOTH sides ────────────
for (const [n, r] of [['noslash', 'owner'], ['3parts', 'o/n/x'], ['semi', 'o/n;rm -rf /'], ['subst', 'o/$(id)'],
                      ['tick', 'o/`id`'], ['space', 'o n/x'], ['dash-owner', '-x/y'], ['dash-name', 'o/-y'],
                      ['dot', 'o/.'], ['dotdot', 'o/..'], ['quote', 'o/"n'], ['nonstr', 42], ['empty-name', 'o/']]) {
  // NOPROBE, and the SHAPE message asserted: with a probe whose remotes are o/n,
  // every bad repo was ALSO refused as a remote mismatch, so a loosened shape
  // regex survived this whole table (found by mutation). Each refusal must be
  // the shape check's own.
  const m = why(() => parseRepoScope(r, '/r', NOPROBE));
  ck('rs-bad-repo-' + n, !!m && /must be owner\/name/.test(m));
}
for (const [n, r] of [['plain', 'Lettuce-Labs/lettuce-codex'], ['dotgithub', 'org/.github'], ['mixed', 'a_b/c.d-e']]) {
  ck('rs-good-repo-' + n, why(() => parseRepoScope(r, '/r', probe(true, ['git@github.com:' + r + '.git']))) === null);
}
// ── repoPath: absolute, allowlisted, no shell metacharacter ──────────────
for (const [n, p] of [['relative', 'foo/bar'], ['dot', './x'], ['drive-rel', 'C:foo'], ['semi', '/x; rm -rf /'],
                      ['subst', '/x$(id)'], ['dollar', '/x/$HOME'], ['tick', '/x`id`'], ['dquote', '/x"y'],
                      ['squote', "/x'y"], ['lead-ws', ' /x'], ['trail-ws', '/x '], ['newline', '/x\n'],
                      ['tilde', '~/x'], ['pipe', '/x|y'], ['amp', '/x&y'], ['paren', '/x(y)'], ['nonstr', 7]]) {
  ck('rs-bad-path-' + n, !!why(() => parseRepoScope('o/n', p, OK)));
}
// Controls that must DIFFER — a table of refusals passes with a function that always throws.
const win = parseRepoScope('o/n', 'C:\\Development\\Lettuce Build\\x\\', OK);
ck('rs-path-win',     !!win && win.repoPath === 'C:/Development/Lettuce Build/x');
ck('rs-path-posix',   parseRepoScope('o/n', '/tmp/r/', OK).repoPath === '/tmp/r');
ck('rs-path-unicode', why(() => parseRepoScope('o/n', 'C:/Users/José/r', OK)) === null);
ck('rs-path-root',    parseRepoScope('o/n', 'C:\\', OK).repoPath === 'C:/' && parseRepoScope('o/n', '/', OK).repoPath === '/');
// ── existence: a DEFINITE no refuses; could-not-tell does not ────────────
const noDir = why(() => parseRepoScope('o/n', '/r', probe(false, null)));
ck('rs-nodir',        !!noDir && /not an existing directory/.test(noDir));
const unk = parseRepoScope('o/n', '/r', NOPROBE);
ck('rs-unprobed',     !!unk && unk.dirVerified === false && unk.remoteVerified === false);
ck('rs-probe-throws', why(() => parseRepoScope('o/n', '/r', { isDir: () => { throw new Error('ReferenceError: require') } })) === null);
ck('rs-verified',     parseRepoScope('o/n', '/r', OK).dirVerified === true && parseRepoScope('o/n', '/r', OK).remoteVerified === true);
// ── together but MISMATCHED is the same wrong-code review ────────────────
const mism = why(() => parseRepoScope('o/n', '/r', probe(true, ['https://github.com/o/other.git'])));
ck('rs-remote-mismatch', !!mism && /no HOSTED remote/.test(mism));
ck('rs-remote-none',  !!why(() => parseRepoScope('o/n', '/r', probe(true, []))));
ck('rs-remote-any',   why(() => parseRepoScope('o/n', '/r', probe(true, ['https://github.com/me/fork.git', 'git@github.com:o/n.git']))) === null);
ck('rs-remote-null',  why(() => parseRepoScope('o/n', '/r', probe(true, null))) === null);
ck('rn-https',        remoteNamesRepo('https://github.com/O/N.git', 'o/n'));
ck('rn-ssh',          remoteNamesRepo('ssh://git@github.com/o/n', 'o/n'));
ck('rn-scp-slash',    remoteNamesRepo('git@ghe.corp:o/n.git/', 'o/n'));
ck('rn-prefix-miss',  !remoteNamesRepo('https://github.com/o/nx.git', 'o/n'));
ck('rn-owner-miss',   !remoteNamesRepo('https://github.com/xo/n.git', 'o/n'));
// Twelfth codex review of #437: the path after the host must be EXACTLY
// owner/name — a longer path that merely ENDS in it, or a query/fragment, is not it.
ck('rn-nested-miss',   !remoteNamesRepo('https://github.com/other/o/n.git', 'o/n') && !remoteNamesRepo('git@github.com:other/o/n.git', 'o/n') &&
                       !remoteNamesRepo('https://gitlab.com/grp/o/n.git', 'o/n'));
ck('rn-query-miss',    !remoteNamesRepo('https://github.com/other/project.git?mirror=/o/n.git', 'o/n') &&
                       !remoteNamesRepo('https://github.com/o/n.git?x=1', 'o/n') && !remoteNamesRepo('https://github.com/o/n.git#frag', 'o/n'));
ck('rn-port-ok',       remoteNamesRepo('ssh://git@ghe.corp:2222/o/n.git', 'o/n') && remoteNamesRepo('https://github.com/o/n/', 'o/n'));
ck('rn-local-names-nothing', !remoteNamesRepo('/tmp/o/n.git', 'o/n') && !remoteNamesRepo('C:/x/o/n.git', 'o/n'));
// ── codex review of #437: three gaps, each a definite answer read as could-not-tell
// (1) "not a git work tree" is a NO — it used to pass as null on pr: targets.
const ngt = why(() => parseRepoScope('o/n', '/r', probe(true, NOT_A_WORK_TREE)));
ck('rs-notgit',        !!ngt && /not a git work tree/.test(ngt));
ck('rs-notgit-null-ok', why(() => parseRepoScope('o/n', '/r', probe(true, null))) === null);   // could-not-tell still proceeds
ck('rs-matched-remote', parseRepoScope('o/n', '/r', probe(true, ['https://github.com/me/fork.git', 'git@github.com:o/n.git'])).matchedRemote === 'git@github.com:o/n.git');
// A LOCAL-PATH remote ends in owner/name by directory naming, not by being the
// repository. The second review's fix let it through as UNVERIFIED; the NINTH
// showed a range: target then certifies a wrong-repo local clone, because the
// diff, tip, root and HEAD all come from that checkout. Charles's decision: only
// a HOSTED remote proves identity, and a local-only clone is REFUSED.
for (const [n, u] of [['posix', '/tmp/o/n.git'], ['relative', '../o/n.git'], ['windows', 'C:/x/o/n.git'], ['fileurl', 'file:///srv/o/n.git']]) {
  const lp = why(() => parseRepoScope('o/n', '/r', probe(true, [u])));
  ck('rs-localpath-refused-' + n, !!lp && /no HOSTED remote/.test(lp));
}
// Credentials in a remote URL never reach the refusal message.
const cred = why(() => parseRepoScope('o/n', '/r', probe(true, ['https://user:ghp_SECRET@github.com/o/other.git'])));
ck('rs-refusal-redacts',  !!cred && !/ghp_SECRET/.test(cred) && /https:\/\/\*\*\*@github\.com\/o\/other\.git/.test(cred));
// Twelfth review: a credential in a QUERY string is redacted too.
const qcred = why(() => parseRepoScope('o/n', '/r', probe(true, ['https://h.io/o/other.git?access_token=SECRET2'])));
ck('rs-refusal-redacts-query', !!qcred && !/SECRET2/.test(qcred) && /h\.io\/o\/other\.git\?\*\*\*/.test(qcred));
ck('redact-query',        redactRemoteUrl('https://h/o/n?t=S') === 'https://h/o/n?***' && redactRemoteUrl('https://h/o/n#f') === 'https://h/o/n?***' &&
                          redactRemoteUrl('https://u:p@h/o/n?t=S') === 'https://***@h/o/n?***');
ck('redact-url',          redactRemoteUrl('https://u:p@h/o/n') === 'https://***@h/o/n' && redactRemoteUrl('git@github.com:o/n.git') === 'git@github.com:o/n.git' &&
                          redactRemoteUrl('C:/x/o/n.git') === 'C:/x/o/n.git');
ck('rs-localpath-plus-hosted', parseRepoScope('o/n', '/r', probe(true, ['/tmp/o/n.git', 'https://github.com/o/n.git'])).remoteVerified === true);
// (2) the remote HOST vs the host gh will use: GH_HOST, else github.com
ck('host-https',       remoteHostOf('https://GitLab.example/o/n.git') === 'gitlab.example');
ck('host-ssh',         remoteHostOf('ssh://git@ghe.corp:2222/o/n') === 'ghe.corp');
ck('host-scp',         remoteHostOf('git@github.com:o/n.git') === 'github.com');
ck('host-drive-not-host', remoteHostOf('C:/x/o/n.git') === '' && remoteHostOf('/tmp/o/n.git') === '' && remoteHostOf('file:///srv/o/n.git') === '');
// Tenth codex review of #437: "hosted" meant ANY scheme, and a double-slashed
// drive parsed as scheme C, host work. Hosted is https or the ssh family only.
ck('host-drive-dblslash', remoteHostOf('C://work/o/n.git') === '' && remoteHostOf('c:\\work\\o\\n.git') === '');
ck('host-other-scheme',   remoteHostOf('foo://host/o/n.git') === '' && remoteHostOf('http://host/o/n.git') === '' && remoteHostOf('git://host/o/n.git') === '');
ck('host-ssh-family',     remoteHostOf('git+ssh://git@h.io/o/n') === 'h.io' && remoteHostOf('ssh+git://h.io/o/n') === 'h.io' && remoteHostOf('HTTPS://H.io/o/n') === 'h.io');
ck('host-scp-needs-user', remoteHostOf('github.com:o/n.git') === '' && remoteHostOf('C:/o/n.git') === '');
// Eleventh codex review: a ONE-character ssh alias is a real hosted remote (this
// case used to assert it was refused); `user@` is what excludes drive letters.
ck('host-scp-1char-alias', remoteHostOf('git@g:o/n.git') === 'g' &&
                           why(() => parseRepoScope('o/n', '/r', probe(true, ['git@g:o/n.git']))) === null);
for (const [n, u] of [['dblslash-drive', 'C://work/o/n.git'], ['foo-scheme', 'foo://host/o/n.git']]) {
  const r = why(() => parseRepoScope('o/n', '/r', probe(true, [u])));
  ck('rs-nonhosted-refused-' + n, !!r && /no HOSTED remote/.test(r));
}
const GL = parseRepoScope('o/n', '/r', probe(true, ['https://gitlab.example/o/n.git']));
const GHS = parseRepoScope('o/n', '/r', probe(true, ['https://github.com/o/n.git']));
const GHE = parseRepoScope('o/n', '/r', probe(true, ['https://ghe.corp/o/n.git']));
ck('host-warn',        /gitlab\.example/.test(remoteHostWarning(GL, undefined) || '') && /GH_HOST/.test(remoteHostWarning(GL, '') || ''));
// The first cut returned null for ANY non-empty GH_HOST — the second review's finding.
ck('host-ghhost-other', /gitlab\.example/.test(remoteHostWarning(GL, 'ghe.corp') || ''));
ck('host-ghhost-github-remote', /ghe\.corp/.test(remoteHostWarning(GHS, 'ghe.corp') || ''));
ck('host-ghhost-match', remoteHostWarning(GHE, 'GHE.corp') === null);
ck('host-github-quiet', remoteHostWarning(GHS, undefined) === null && remoteHostWarning(GHS, 'github.com') === null);
ck('host-unscoped',    remoteHostWarning(null, undefined) === null && remoteHostWarning(unk, undefined) === null);
// (3) a scoped checkout must be AT the reviewed tip — pr: head OR range: tip
const A = 'a'.repeat(40), B = 'b'.repeat(40);
ck('head-match',       checkoutHeadCheck(A, A.toUpperCase()) === 'match');
ck('head-mismatch',    checkoutHeadCheck(A, B) === 'mismatch');
ck('head-unknown',     checkoutHeadCheck('', B) === 'unknown' && checkoutHeadCheck(A, 'abc123') === 'unknown' && checkoutHeadCheck(null, undefined) === 'unknown');
const HS = parseRepoScope('o/n', 'C:/Lettuce Build/r', OK);
const PHI = checkoutHeadInstruction(HS);
ck('head-instr-scoped', PHI.includes('git -C "C:/Lettuce Build/r" rev-parse HEAD') && PHI.includes('dimensions: []') && PHI.includes('not the reviewed code'));
ck('head-instr-root-clean', PHI.includes('rev-parse --show-toplevel') && PHI.includes('status --porcelain --untracked-files=no'));
// Eighth codex review of #437 — a verified CRITICAL. Per OBS-254 this fallback is
// the PRODUCTION check, and it never verified IDENTITY: a range: target's diff and
// tip both come from the supplied checkout, so a checkout of the WRONG repository
// passed. The instruction must ask for the remotes and name the repository.
// Twelfth review: the fallback applies the SAME exact-path rule as
// remoteNamesRepo, not "ends in" — a longer path, a query or a fragment fails.
ck('head-instr-identity', PHI.includes('git -C "C:/Lettuce Build/r" remote -v') && PHI.includes('EXACTLY "o/n"') &&
                          /longer path\s+that merely ends in it/.test(PHI) && /"\?" or "#"/.test(PHI) && /not o\/n at all/.test(PHI));
// Ninth review: the fallback must refuse a LOCAL-PATH remote too (it is the
// production check), and read remotes with credentials stripped — userinfo AND
// (twelfth review) query/fragment. The sed below is the one measured end to end.
// ── FINAL REVIEW (verified High): in production the fallback was PROSE only. The
// agent now TRANSCRIBES four outputs and CODE judges them (checkoutEvidenceFailure).
const H40 = 'c'.repeat(40);
const EV = (over) => Object.assign({ remotes: 'origin\thttps://github.com/o/n.git (fetch)\norigin\thttps://github.com/o/n.git (push)\n',
                                     head: H40 + '\n', toplevel: 'C:/Lettuce Build/r\n', trackedStatus: '' }, over);
ck('ev-good',             checkoutEvidenceFailure(HS, EV({}), H40) === null);
ck('ev-unscoped',         checkoutEvidenceFailure(null, undefined, '') === null && why(() => assertCheckoutEvidence(null, undefined, '')) === null);
ck('ev-missing',          /no checkoutEvidence/.test(checkoutEvidenceFailure(HS, undefined, H40) || ''));
ck('ev-field-missing',    /trackedStatus is missing/.test(checkoutEvidenceFailure(HS, EV({ trackedStatus: undefined }), H40) || ''));
ck('ev-wrong-repo',       /no HOSTED remote/.test(checkoutEvidenceFailure(HS, EV({ remotes: 'origin\thttps://github.com/o/other.git (fetch)\n' }), H40) || ''));
ck('ev-local-only',       /no HOSTED remote/.test(checkoutEvidenceFailure(HS, EV({ remotes: 'origin\tC:/x/o/n.git (fetch)\n' }), H40) || ''));
// A non-https/ssh scheme names o/n by PATH but is not hosted — the host check is
// what refuses it (a mutation run showed no case pinned that until this one).
ck('ev-foo-scheme',       /no HOSTED remote/.test(checkoutEvidenceFailure(HS, EV({ remotes: 'origin\tfoo://host/o/n.git (fetch)\n' }), H40) || ''));
ck('ev-paraphrased',/no HOSTED remote/.test(checkoutEvidenceFailure(HS, EV({ remotes: 'the remote is github.com/o/n' }), H40) || ''));
ck('ev-redacted-ok',      checkoutEvidenceFailure(HS, EV({ remotes: 'origin\thttps://***@github.com/o/n.git (fetch)\n' }), H40) === null);
ck('ev-head-mismatch',    /is not the reviewed tip/.test(checkoutEvidenceFailure(HS, EV({ head: 'd'.repeat(40) }), H40) || ''));
ck('ev-head-malformed',   /40-hex/.test(checkoutEvidenceFailure(HS, EV({ head: 'HEAD is at c0ffee' }), H40) || '') &&
                          /40-hex/.test(checkoutEvidenceFailure(HS, EV({}), '') || ''));
ck('ev-root-subdir',      /is not repoPath/.test(checkoutEvidenceFailure(HS, EV({ toplevel: 'C:/Lettuce Build' }), H40) || ''));
ck('ev-root-empty',       /is not repoPath/.test(checkoutEvidenceFailure(HS, EV({ toplevel: '' }), H40) || ''));
ck('ev-root-case-win',    checkoutEvidenceFailure(HS, EV({ toplevel: 'c:/lettuce build/R' }), H40) === null);
ck('ev-dirty',            /uncommitted changes/.test(checkoutEvidenceFailure(HS, EV({ trackedStatus: ' M src/a.js\n' }), H40) || ''));
ck('ev-clean-newline',    checkoutEvidenceFailure(HS, EV({ trackedStatus: '\n' }), H40) === null);
const evThrow = why(() => assertCheckoutEvidence(HS, EV({ trackedStatus: ' M a' }), H40));
ck('ev-assert-throws',    !!evThrow && /REVIEW DID NOT RUN/.test(evThrow) && /NOT a clean review/.test(evThrow));
ck('head-instr-transcribe', /checkoutEvidence\.remotes/.test(PHI) && /checkoutEvidence\.trackedStatus/.test(PHI) && /verbatim/.test(PHI));
ck('head-instr-hosted-only',/Only a HOSTED remote counts/.test(PHI) && /local path or file:\/\/ URL proves nothing/.test(PHI));
ck('head-instr-redacts',  PHI.includes("sed -E -e 's#://[^@/]*@#://***@#' -e 's|[?#][^ ]*|?***|'") && /Do not quote remote URLs/.test(PHI));
// (4) third codex review — the verified High: repoPath must BE the checkout root.
const full = (over) => Object.assign({ isDir: () => true, remotes: () => ['https://github.com/o/n.git'], toplevel: () => null, dirty: () => null }, over);
const sub = why(() => parseRepoScope('o/n', '/repo/sub', full({ toplevel: () => '/repo' })));
ck('rs-subdir-refused',   !!sub && /inside a checkout whose root is "\/repo"/.test(sub));
const root = parseRepoScope('o/n', '/repo/', full({ toplevel: () => '/repo\n' }));
ck('rs-root-ok',          root.repoPath === '/repo' && root.rootVerified === true);
ck('rs-root-win-case',    why(() => parseRepoScope('o/n', 'c:\\dev\\Repo', full({ toplevel: () => 'C:/Dev/repo' }))) === null);
ck('rs-root-posix-case',  !!why(() => parseRepoScope('o/n', '/repo', full({ toplevel: () => '/Repo' }))));
ck('rs-root-unknown',     parseRepoScope('o/n', '/repo', full({})).rootVerified === false);
// ...and a dirty checkout at the right commit is not the reviewed code either.
const drt = why(() => parseRepoScope('o/n', '/repo', full({ dirty: () => true })));
ck('rs-dirty-refused',    !!drt && /uncommitted changes/.test(drt));
ck('rs-clean-verified',   parseRepoScope('o/n', '/repo', full({ dirty: () => false })).cleanVerified === true);
ck('rs-dirty-unknown',    parseRepoScope('o/n', '/repo', full({})).cleanVerified === false);
ck('same-path',           sameRepoPath('C:/A/b', 'c:/a/B') && !sameRepoPath('/A/b', '/a/b') && sameRepoPath('/a', '/a'));
// (5) seventh codex review: `git remote -v` URLs may contain SPACES. This fixture
// is real `git remote -v` output (measured with od -c): name, TAB, url, space, marker.
const RV = 'gh\thttps://github.com/o/n.git (fetch)\ngh\thttps://github.com/o/n.git (push)\n' +
           'origin\tC:/Some Dir/o/n.git (fetch)\norigin\tC:/Some Dir/o/n.git (push)\n';
ck('remotes-space-kept',  JSON.stringify(parseRemoteLines(RV)) === JSON.stringify(['https://github.com/o/n.git', 'C:/Some Dir/o/n.git']));
ck('remotes-crlf',        JSON.stringify(parseRemoteLines(RV.replace(/\n/g, '\r\n'))) === JSON.stringify(['https://github.com/o/n.git', 'C:/Some Dir/o/n.git']));
ck('remotes-empty',       parseRemoteLines('').length === 0 && parseRemoteLines(null).length === 0 && parseRemoteLines('no tab here').length === 0);
// ...and end to end: a space-path local remote is no longer refused as "not a remote".
// ...and end to end: a space-path remote is parsed WHOLE, so the refusal is the
// right one — it is a local path, not "some truncated URL that names nothing".
const spc = why(() => parseRepoScope('o/n', '/r', probe(true, parseRemoteLines('origin\tC:/Some Dir/o/n.git (fetch)\n'))));
ck('remotes-space-parsed-whole', !!spc && /C:\/Some Dir\/o\/n\.git/.test(spc) && /no HOSTED remote/.test(spc));
ck('remotes-hosted-alongside', why(() => parseRepoScope('o/n', '/r', probe(true, parseRemoteLines(RV)))) === null);
// ninth review: `gh pr diff` has no --stat; pr: overview uses --name-only, range: unchanged.
ck('stat-pr',          scopedCommands({ kind: 'pr', arg: '14' }, null).statCmd === 'gh pr diff 14 --name-only');
ck('stat-range',       scopedCommands({ kind: 'range', arg: 'a..b' }, null).statCmd === 'git diff a..b --stat');
ck('stat-pr-scoped',   scopedCommands({ kind: 'pr', arg: '14' }, HS).statCmd === 'gh pr diff 14 --repo "o/n" --name-only');
ck('head-instr-quiet', checkoutHeadInstruction(null) === '');
// ── SCOPED commands reach every consumer ─────────────────────────────────
const S = parseRepoScope('o/n', 'C:\\Lettuce Build\\r', OK);
const S_PR = scopedCommands({ kind: 'pr', arg: '14' }, S);
const S_RG = scopedCommands({ kind: 'range', arg: 'a..b' }, S);
ck('cmd-s-pr-diff',   S_PR.diffCmd === 'gh pr diff 14 --repo "o/n"');
ck('cmd-s-pr-sha',    S_PR.shaCmd === 'gh pr view 14 --repo "o/n" --json headRefOid -q .headRefOid');
ck('cmd-s-pr-probe',  JSON.stringify(S_PR.probeArgs) === JSON.stringify(['pr', 'diff', '14', '--name-only', '--repo', 'o/n']));
ck('cmd-s-rg-diff',   S_RG.diffCmd === 'git -C "C:/Lettuce Build/r" diff a..b');
// Scoped ranges peel to the commit, so an annotated-tag tip reports the SAME SHA
// the checkout-head check compares (fourth codex review of #437).
ck('cmd-s-rg-sha',    S_RG.shaCmd === 'git -C "C:/Lettuce Build/r" rev-parse b^{commit}');
ck('cmd-s-rg-probe',  JSON.stringify(S_RG.probeArgs) === JSON.stringify(['-C', 'C:/Lettuce Build/r', 'diff', '--name-only', 'a..b']));
ck('cmd-s-codex',     S_RG.codexRoot === '"C:/Lettuce Build/r"');
// The allowlist's PURPOSE, stated as a property: whatever a caller passes, an
// ACCEPTED value never adds a quote to the command it lands in.
const quotes = (s) => (s.match(/"/g) || []).length;
ck('cmd-s-quotes',    quotes(S_RG.diffCmd) === 2 && quotes(S_PR.diffCmd) === 2 && !/\\/.test(S_RG.diffCmd));
// ── the NOTE: present, names both, and scope-only stop instruction ───────
const NS = repoNote(S, 'scope'), NR = repoNote(S, 'review');
ck('note-s-names',    NR.includes('C:/Lettuce Build/r') && NR.includes('o/n') && /DIFFERENT codebase/.test(NR));
ck('note-s-gitc',     NR.includes('git -C "C:/Lettuce Build/r"'));
ck('note-s-stop',     NS.includes('dimensions: []') && !NR.includes('dimensions: []'));
ck('note-s-selfchk',  NS.includes('executor self-check') && !NR.includes('executor self-check'));
console.log(out.join('\n'));
RSEOF
  RS_OUT=$("$RA04_NODE" "$RS_SLICE" 2>&1)
  while read -r _case _res; do
    [ -n "$_case" ] || continue
    if [ "$_res" = "PASS" ]; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] K1 repo-scope case $_case"; fi
  done <<RSCASES
$(printf '%s\n' "$RS_OUT" | grep -E '^[a-z0-9-]+ (PASS|FAIL)$')
RSCASES
  # A derived list passes vacuously when the slice dies before printing.
  _rs_n=$(printf '%s\n' "$RS_OUT" | grep -cE '^[a-z0-9-]+ (PASS|FAIL)$')
  if [ "$_rs_n" -ge 153 ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] K1 repo-scope slice emitted $_rs_n cases, expected >= 153: $(printf '%s' "$RS_OUT" | head -3)"; fi
else
  echo "note: no node interpreter — K1 repo-scope slice skipped"
fi
# THE CALL SITES — the body cannot run offline, so these are the resolvable guard
# (the pin-the-function-miss-the-call lesson, #169 r1 / #171 / #172 r3).
for _pin in \
  'const SCOPE = parseRepoScope(opts && opts.repo, opts && opts.repoPath, REPO_PROBE)' \
  'const CMDS = scopedCommands(TGT, SCOPE)' \
  'const diffCmd = CMDS.diffCmd' \
  'const shaCmd = CMDS.shaCmd' \
  'assertUsableTarget(CMDS.probeBin, CMDS.probeArgs,' \
  '-C ${CMDS.codexRoot} -s read-only' \
  "const REPO_NOTE_SCOPE = repoNote(SCOPE, 'scope')" \
  "const REPO_NOTE = repoNote(SCOPE, 'review')" \
  "const REPO_NOTE_SCOPE = repoNote(SCOPE, 'scope') + checkoutHeadInstruction(SCOPE)" \
  'const headState = checkoutHeadCheck(localHead, tipHead)' \
  "if (headState === 'mismatch') {" \
  "rangeTipOf(TGT.arg) + '^{commit}'" \
  'const HOST_WARNING = remoteHostWarning(SCOPE,' \
  'if (HOST_WARNING) log(HOST_WARNING)' \
  '? NOT_A_WORK_TREE : null' \
  "'rev-parse', '--show-toplevel']," \
  "'status', '--porcelain', '--untracked-files=no']" \
  "return parseRemoteLines(require('child_process')" \
  'Run \`${CMDS.statCmd}\` and read the full diff' \
  'assertCheckoutEvidence(SCOPE, scope.checkoutEvidence, scope.headSHA)' \
  'schema: SCOPE ? SCOPE_SCHEMA_SCOPED : SCOPE_SCHEMA' \
  "required: SCOPE_SCHEMA.required.concat(['checkoutEvidence'])"; do
  if grep -qF -- "$_pin" "$REPO_SCOPE_EMITTER"; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] K1 call site missing: $_pin"; fi
done
# ...and nothing builds an UNSCOPED command outside scopedCommands. Each is a
# spelling the pre-K1 body used; one surviving is a consumer K1 did not reach.
for _retired in 'gh pr diff ${TGT.arg}' 'git diff ${TGT.arg}' 'gh pr view ${TGT.arg}' \
                "['diff', '--name-only', TGT.arg]" '-C "$(git rev-parse --show-toplevel)" -s read-only'; do
  if grep -qF -- "$_retired" "$REPO_SCOPE_EMITTER"; then
    FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] K1: an unscoped command spelling survives outside scopedCommands: $_retired"
  else PASS=$((PASS+1)); fi
done
# THE EVIDENCE CHECK'S POSITION. Before the scope spawn the evidence does not
# exist; after the first review lane the review has already been paid for on a
# checkout nobody proved. Two-sided, anchored like the OBS-137 guard's.
_ev_pure_end=$(grep -n 'RA04-PURE-END' "$REPO_SCOPE_EMITTER" | head -1 | cut -d: -f1)
_ev_line=$(grep -n '^assertCheckoutEvidence(' "$REPO_SCOPE_EMITTER" | head -1 | cut -d: -f1)
_ev_scope=$(grep -nE '\bwithDigest\(' "$REPO_SCOPE_EMITTER" | grep -v '^[0-9]*:[[:space:]]*//' | awk -F: -v p="$_ev_pure_end" '$1>p{print $1; exit}')
_ev_lane=$(grep -nE '\bwithDigest\(' "$REPO_SCOPE_EMITTER" | grep -v '^[0-9]*:[[:space:]]*//' | awk -F: -v p="$_ev_scope" '$1>p{print $1; exit}')
if [ -n "$_ev_line" ] && [ -n "$_ev_scope" ] && [ -n "$_ev_lane" ] && [ "$_ev_line" -gt "$_ev_scope" ] && [ "$_ev_line" -lt "$_ev_lane" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] K1: assertCheckoutEvidence (line ${_ev_line:-?}) is not between the scope spawn (${_ev_scope:-?}) and the first review lane (${_ev_lane:-?})"; fi
# EVERY spawned prompt carries the repository note. Per SPAWN, not a count: a
# count is satisfied by two notes in one prompt and none in another. Each
# withDigest( in the body is followed by its options object (`label:`); the span
# between them is that agent's prompt.
_rs_pure_end=$(grep -n 'RA04-PURE-END' "$REPO_SCOPE_EMITTER" | head -1 | cut -d: -f1)
_rs_spans=$(awk -v p="$_rs_pure_end" '
  NR<=p { next }
  /^[[:space:]]*\/\// { next }
  /withDigest\(/ { if (open) print start ":" seen; open=1; seen=0; start=NR }
  open && /REPO_NOTE/ { seen=1 }
  open && /label:/ { print start ":" seen; open=0 }
  END { if (open) print start ":" seen }' "$REPO_SCOPE_EMITTER")
_rs_nspawn=$(printf '%s\n' "$_rs_spans" | grep -c ':')
if [ "$_rs_nspawn" -ge 4 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] K1: found $_rs_nspawn prompt spans, expected >= 4 (scope, cross-model, reviewer, verifier) — the span extractor is not seeing the spawns"; fi
if printf '%s\n' "$_rs_spans" | grep -q ':0$'; then
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] K1: a spawned prompt carries no REPO_NOTE (spawn at line(s) $(printf '%s\n' "$_rs_spans" | grep ':0$' | cut -d: -f1 | tr '\n' ' ')) — that agent would read the SESSION repo on a cross-repo review"
else PASS=$((PASS+1)); fi

# (A7) THE SCOPE GUARD SEAM. scopeFailure is behaviorally covered above, but the
# line that CALLS it is in the executor body, which no slice can reach — the
# round-1/round-5 lesson from #169: moving a function into a slice does not cover
# the line that invokes it. Pin the exact composition, and pin that the guard
# PRECEDES the first use of scope.dimensions (a guard after the deref is inert).
if grep -qF 'assertScopeUsable(scope)' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] scope guard: the executor body does not call assertScopeUsable(scope)"; fi
_g_line=$(grep -n '^assertScopeUsable(scope)' "$RA04_EMITTER" | head -1 | cut -d: -f1)
# STRUCTURAL anchor, not a magic index. The first cut used `sed -n '4p'` over the
# filtered matches — an index derived from how many times the PURE region happens
# to mention scope.dimensions. Round-1 review showed it was off by one AND that a
# behaviour-preserving refactor inside scopeFailure slid the anchor LATER,
# monotonically weakening the assertion until a provably inert guard passed it.
# The first use in the EXECUTOR BODY is "the first one after RA04-PURE-END", which
# no edit inside the pure region can move.
_pure_end=$(grep -n 'RA04-PURE-END' "$RA04_EMITTER" | head -1 | cut -d: -f1)
_u_abs=$(grep -nE 'scope\.dimensions' "$RA04_EMITTER" | grep -v '^[0-9]*:[[:space:]]*//' \
         | awk -F: -v p="$_pure_end" '$1>p{print $1; exit}')
if [ -n "$_g_line" ] && [ -n "$_u_abs" ] && [ "$_g_line" -lt "$_u_abs" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] scope guard: the guard (line ${_g_line:-?}) does not precede the first use of scope.dimensions (line ${_u_abs:-?}) — a guard after the deref never fires"; fi
# ...and the failure must SAY the review did not run. A bare TypeError reads as
# ambiguous, and an agent summarising its own run can mistake "crashed before it
# started" for "came back clean" (definition-of-done.md, the vacuous-gate rule).
if grep -qF 'REVIEW DID NOT RUN' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] scope guard: the failure does not state that the review did not run"; fi

# (A3c) MODEL TIERING — the policy is a PURE FUNCTION, and these pins are
# GLOBAL rather than positional. Three review rounds evaded the previous,
# positional form of this block: a one-line read was beaten by wrapping the
# options object; a region anchored at `label:` was beaten by putting `model:`
# on the line ABOVE it; and asserting the conditional spread EXISTED never
# forbade an unconditional `model:` sitting beside it. Every fix relocated the
# gap. So the question changed shape — instead of "does THIS call site name a
# model?", which has a position to hide behind, the check is "does ANY model
# literal exist outside modelOpt()?", which has none. Behaviour is covered by
# the RIGOR-DERIVE-PURE slice further down (model-* cases).
#
# EXACTLY ONE `model:` KEY MAY EXIST IN THE EXECUTOR. Comment lines are stripped
# first so prose about the policy cannot inflate the count.
# THE SOURCE IS NORMALIZED BEFORE COUNTING, because the first form of this check
# counted a SPELLING, not a key. `[^A-Za-z]model:` requires the colon to touch
# the name and a non-letter to precede it, so review round 4 evaded it four ways
# with the whole suite green — `model : 'haiku'`, `'model': 'haiku'`,
# `["model"]: 'haiku'`, and a `model:` at column 0. The verifier, the one row
# this file calls "not a tuning knob", could be pinned to haiku.
#
# That is the FOURTH round of this same class. Rounds 1-3 hid behind POSITION
# (which line, which region, which side of an anchor); round 4 hid behind
# SPELLING. The answer to both is to stop asking the question in a form the
# source can vary: quoted keys, bracketed keys and whitespace before the colon
# are folded to one canonical form FIRST, then counted.
#
# Honest limitation, stated rather than discovered later: this is normalization,
# not parsing. A computed key (`{ ['mo'+'del']: m }`) still evades it. That is
# out of reach of any grep, and is why the BEHAVIOURAL cases below assert what
# modelOpt actually returns — the two checks cover different halves.
_model_norm=$(grep -vE '^[[:space:]]*(//|\*|/\*)' "$RA04_EMITTER" \
  | sed -E 's/\[[[:space:]]*("[A-Za-z_][A-Za-z0-9_]*"|'"'"'[A-Za-z_][A-Za-z0-9_]*'"'"')[[:space:]]*\]/\1/g' \
  | sed -E 's/"([A-Za-z_][A-Za-z0-9_]*)"[[:space:]]*:/\1:/g' \
  | sed -E "s/'([A-Za-z_][A-Za-z0-9_]*)'[[:space:]]*:/\1:/g" \
  | sed -E 's/([A-Za-z_][A-Za-z0-9_]*)[[:space:]]+:/\1:/g')
_model_lits=$(printf '%s\n' "$_model_norm" | grep -cE '(^|[^A-Za-z])model:')
if [ "$_model_lits" = "1" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] tiering: found $_model_lits literal 'model:' keys, expected exactly 1 (the one inside modelOpt) — a call site naming a model directly bypasses the policy table, which is how the verifier got tiered down in three separate review rounds"; fi
# All three call sites must go THROUGH the helper. Named individually so the
# failure says which lane lost its policy, not merely that something did.
for _role in scope review verify; do
  if grep -qF "...modelOpt('$_role', rigorName) }" "$RA04_EMITTER"; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] tiering: the $_role call site does not spread modelOpt('$_role', rigorName) — its model would be whatever the session happens to run"; fi
done
# modelFor/modelOpt MUST live inside RIGOR-DERIVE-PURE, or the behavioural cases
# below silently stop covering them: the slice is cut by marker, so a definition
# that drifts out of the region is simply absent from the test file. Anti-vacuity.
_mf_line=$(grep -n '^const modelFor' "$RA04_EMITTER" | head -1 | cut -d: -f1)
_pure_s=$(grep -n 'RIGOR-DERIVE-PURE-START' "$RA04_EMITTER" | head -1 | cut -d: -f1)
_pure_e=$(grep -n 'RIGOR-DERIVE-PURE-END' "$RA04_EMITTER" | head -1 | cut -d: -f1)
if [ -n "$_mf_line" ] && [ -n "$_pure_s" ] && [ -n "$_pure_e" ] && [ "$_mf_line" -gt "$_pure_s" ] && [ "$_mf_line" -lt "$_pure_e" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] tiering: modelFor is not inside RIGOR-DERIVE-PURE — the behavioural model-* cases would be cut out of the slice and pass vacuously"; fi
# THE MODEL MUST DERIVE FROM THE FLOOR, NEVER FROM A CALLER ARGUMENT. rigor is a
# FLOOR an explicit value may only escalate; keying the policy to it inherits
# that property. A caller-supplied model would reintroduce exactly the softening
# the floor exists to prevent — "review this AUTH diff cheaply".
if grep -qE '(opts|args)\.(model|reviewModel|scopeModel|verifyModel|cheapModel)' "$RA04_EMITTER"; then
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] tiering: a caller-supplied model is read — the model must derive from the FLOOR, or a security diff can be reviewed cheaply on request"; else PASS=$((PASS+1)); fi

# (A3b) OBS-137 STALE-EXECUTOR REFUSAL — call-site pins.
# The 24 case-i* assertions above run the two functions, but no slice can reach
# the line that INVOKES them: that is the #169 lesson repeated, and OBS-137 is
# itself an instance of it (a merged fix that was not the code that ran). So pin
# the composition, and pin the ORDER against the thing that makes it worthless.
if grep -qF 'assertExecutorCurrent(EXECUTOR_REVISION, scope.executorRevision)' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] OBS-137: the executor body does not call assertExecutorCurrent(EXECUTOR_REVISION, scope.executorRevision)"; fi
# ORDER: a staleness check that fires AFTER the review agents are dispatched has
# spent the whole run before refusing, and — worse — a stale executor would have
# already produced findings under the old bucketing. The guard must precede the
# FIRST agent spawn in the executor body. Anchored structurally to RA04-PURE-END
# for the same reason the scope guard is: no edit inside the pure region can
# move it, and no behaviour-preserving refactor can slide it later.
_x_line=$(grep -n '^assertExecutorCurrent(' "$RA04_EMITTER" | head -1 | cut -d: -f1)
# The bound is TWO-SIDED, and the first cut of this assertion got it wrong in a
# way worth recording: it demanded the guard precede the first spawn of all,
# which is the SCOPE agent — the very agent that reports the on-disk revision.
# The guard cannot run before the value exists. So: strictly AFTER the scope
# spawn (earlier and it reads undefined and refuses every review), and strictly
# BEFORE the first review lane (later and the review has already been paid for
# under a possibly-stale executor's bucketing, which is OBS-137 itself).
_x_scope=$(grep -nE '\bwithDigest\(' "$RA04_EMITTER" | grep -v '^[0-9]*:[[:space:]]*//' \
           | awk -F: -v p="$_pure_end" '$1>p{print $1; exit}')
_x_spawn=$(grep -nE '\bwithDigest\(' "$RA04_EMITTER" | grep -v '^[0-9]*:[[:space:]]*//' \
           | awk -F: -v p="$_x_scope" '$1>p{print $1; exit}')
if [ -n "$_x_line" ] && [ -n "$_x_scope" ] && [ -n "$_x_spawn" ] \
   && [ "$_x_line" -gt "$_x_scope" ] && [ "$_x_line" -lt "$_x_spawn" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] OBS-137: the staleness guard (line ${_x_line:-?}) is not between the scope spawn (line ${_x_scope:-?}) and the first review lane (line ${_x_spawn:-?}) — before it the value does not exist, after it the review has already run"; fi
# The guard compares against a revision the file DECLARES. Without the constant
# the call site is a reference error, and with it un-bumped the check is real but
# tests an identity nobody maintains — so pin the declaration, not just the use.
if grep -qE "^const EXECUTOR_REVISION = '[^']+'" "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] OBS-137: no EXECUTOR_REVISION constant is declared"; fi
# ...and the declaration must CARRY A CONTENT FINGERPRINT of the executor, so the
# bump is mechanical rather than remembered. #206's review found the hole: the
# guard can only fire when the running and on-disk values DIFFER, so an un-bumped
# revision means a stale copy reports itself as current — the guard passing
# vacuously on exactly the class it exists to catch. The suffix is
# sha256(file, revision line neutralized)[0:8], so ANY edit to the executor reds
# this until the revision is refreshed.
_fp_script="$HOOKS_DIR/../../scripts/executor-fingerprint.sh"
# GUARDED (#806 point 5): scripts/executor-fingerprint.sh is a maintainer's tool, not
# a vended artifact -- nothing a fork runs calls it, so a fork may not carry it
# (liquid-manzana does not). Without it EVERY case below was wrong, and some were
# wrong in the dangerous direction: an empty fingerprint is a suffix of any revision
# and equals another empty fingerprint, so THE PIN and the fixed-point case PASSED
# while proving nothing. So: run when canon (where the file must exist -- its absence
# there is a FAIL, not a skip) or when the fork carries it; otherwise SKIP and say so.
# Not spelled as the bare is_canon guard line: OBS-140's pin locates the snippet
# guard by that exact line, and the first match must stay the snippet's.
if [ -f "$_fp_script" ] || is_canon "$CANON_ROOT"; then
_fp=$(bash "$_fp_script" "$RA04_EMITTER" 2>/dev/null || true)
# CONTROL FIRST: an empty fingerprint would make the suffix comparison below pass
# against anything (and '' is a suffix of every string). Assert the instrument
# produced something before trusting what it says.
if printf '%s' "$_fp" | grep -qE '^[0-9a-f]{8}$'; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] OBS-137: executor-fingerprint.sh did not produce an 8-hex fingerprint (got '${_fp}') — the pin below would pass vacuously"; fi
# CONTROL, second direction: the fingerprint must actually SEE content. A hash
# that ignores the file would agree with itself forever.
_fp_tmp="$TMP/fp-drift.js"; cp "$RA04_EMITTER" "$_fp_tmp"; printf '\n// drift\n' >> "$_fp_tmp"
_fp2=$(bash "$_fp_script" "$_fp_tmp" 2>/dev/null || true)
if [ -n "$_fp2" ] && [ "$_fp2" != "$_fp" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] OBS-137: the fingerprint did not change when the executor's content did — it is not reading the file"; fi
# ...and it must IGNORE the revision line itself, or no fixed point exists:
# changing the revision would change the hash would change the revision.
_fp_tmp2="$TMP/fp-revline.js"
sed "s/^const EXECUTOR_REVISION = .*/const EXECUTOR_REVISION = 'something-else-entirely'/" "$RA04_EMITTER" > "$_fp_tmp2"
_fp3=$(bash "$_fp_script" "$_fp_tmp2" 2>/dev/null || true)
if [ "$_fp3" = "$_fp" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] OBS-137: the fingerprint changes when only the revision LINE changes — there is no fixed point to converge on"; fi
# THE PIN.
_declared_rev=$(grep -E "^const EXECUTOR_REVISION = " "$RA04_EMITTER" | head -1 | sed "s/.*= '//; s/'.*//")
case "$_declared_rev" in
  *"$_fp") PASS=$((PASS+1)) ;;
  *) FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] OBS-137: EXECUTOR_REVISION '$_declared_rev' does not carry the executor's content fingerprint '$_fp' — the executor changed without a revision bump, so a stale copy would report itself as current. Refresh it: bash scripts/executor-fingerprint.sh .claude/workflows/review-adversarial.js" ;;
esac
# The comparison value has to ARRIVE. The scope agent supplies it, so the schema
# must REQUIRE it — an optional field yields undefined, which is the refusal
# path, i.e. every review would refuse. Both halves are load-bearing.
if grep -qE "required: \['dimensions', 'summary', 'headSHA', 'executorRevision'\]" "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] OBS-137: SCOPE_SCHEMA does not REQUIRE executorRevision"; fi
# ...and the prompt must tell the agent to READ THE FILE rather than echo the
# value it was handed. An agent that copies the running revision back makes the
# check vacuous while looking green — the exact shape of OBS-138.
if grep -qF 'Do NOT guess it and do NOT copy the value' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] OBS-137: the scope prompt does not forbid copying the revision from the prompt itself"; fi
if grep -qF 'return the literal string UNREADABLE' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] OBS-137: the scope prompt gives no answer for an unreadable executor, so the agent will improvise one"; fi
# The prompt pins above assert the WORDING of the instruction but never tie it to
# the schema field the answer must arrive in — so a prompt reworded to ask for
# the value under any other name keeps them both green while the field arrives
# empty and every review refuses (#206 round-2 review).
if grep -qF 'as executorRevision' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] OBS-137: the scope prompt never names the schema field 'executorRevision' the answer must arrive in"; fi

# The fingerprint instrument's own FAIL-LOUD paths. Every call site swallows its
# stderr and exit code (`2>/dev/null || true`), so if these degraded silently the
# 8-hex control is the only thing standing between a broken instrument and a
# vacuous pin. Assert the script refuses rather than emits something usable.
_fp_rc() { bash "$_fp_script" "$@" >/dev/null 2>&1; echo $?; }
if [ "$(_fp_rc)" != "0" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [executor-fingerprint.sh] no argument must fail loudly, not print a hash of nothing"; fi
if [ "$(_fp_rc "$TMP/does-not-exist-at-all.js")" = "2" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [executor-fingerprint.sh] an unreadable target must exit 2, got $(_fp_rc "$TMP/does-not-exist-at-all.js")"; fi
# ...and with NEITHER hashing tool on PATH it must refuse rather than print an
# empty line that a caller would compare against a revision suffix.
_fp_nohash="$TMP/fp-nohash"; mkdir -p "$_fp_nohash"
for _b in /bin/bash /bin/sh /usr/bin/sed /usr/bin/cut /usr/bin/env /bin/cat; do
  [ -x "$_b" ] && ln -sf "$_b" "$_fp_nohash/$(basename "$_b")"
done
# CONTROL: the stripped PATH must really lack both tools, or the case below
# proves nothing about the no-hash branch.
if ! PATH="$_fp_nohash" command -v shasum >/dev/null 2>&1 && ! PATH="$_fp_nohash" command -v sha256sum >/dev/null 2>&1; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [executor-fingerprint.sh] the no-hash fixture still has a hashing tool on PATH — the case below is vacuous"; fi
# SECOND CONTROL, and the first one could not stand in for it. The check above
# proves the stripped PATH lacks a HASHING TOOL — which an unusable PATH satisfies
# just as well as a correctly stripped one. It says nothing about whether the case
# below can run at all, and OBS-138 is exactly that: a negative assertion must
# first prove it had something to look at.
# Measured on Windows/MSYS: the six symlinks ARE created, and `PATH=$_fp_nohash`
# still cannot resolve `bash`, because PATH lookup here wants `bash.exe` and the
# link is extensionless. So the case exited 127 — the script never ran — and
# reported itself as "the no-hash branch did not refuse". rc=127 from "never
# started" and a wrong rc from "refused incorrectly" are indistinguishable from
# outside, which is how this sat green-adjacent as an environment quirk.
# The interpreter is therefore invoked by ABSOLUTE path, which is also what the
# case MEANS: PATH is being stripped to control what the SCRIPT can find, not what
# runs the script. Strictly more correct everywhere, not a Windows accommodation —
# on Linux both forms resolve and both exit 2.
_fp_out=$(PATH="$_fp_nohash" "$BASH" "$_fp_script" "$RA04_EMITTER" 2>/dev/null); _fp_rc2=$?
if [ "$_fp_rc2" != "127" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [executor-fingerprint.sh] the no-hash fixture could not RUN the script (127) — the refusal case below establishes nothing"; fi
if [ "$_fp_rc2" = "2" ] && [ -z "$_fp_out" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [executor-fingerprint.sh] with no shasum/sha256sum it must exit 2 and print nothing (got rc=$_fp_rc2, out='$_fp_out')"; fi
# DEGENERATE INPUT is the direction that actually leaked: `-r` is TRUE for a
# directory, and without pipefail the pipeline exited with `cut`'s status, so a
# directory or an empty file printed e3b0c442 — sha256 of empty input — and
# exited 0. That is a well-formed 8-hex value, so the "is it 8 hex?" control
# above was SATISFIED by it. A hash of nothing must never look like a hash.
: > "$TMP/fp-empty.js"
mkdir -p "$TMP/fp-a-directory"
for _bad in "$TMP/fp-empty.js" "$TMP/fp-a-directory"; do
  _bad_out=$(bash "$_fp_script" "$_bad" 2>/dev/null); _bad_rc=$?
  if [ "$_bad_rc" != "0" ] && [ -z "$_bad_out" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [executor-fingerprint.sh] degenerate target '$_bad' must fail loudly, got rc=$_bad_rc out='$_bad_out' (e3b0c442 is the hash of NOTHING and passes every shape check)"; fi
done
# CONTROL: the empty-hash sentinel must not be refusing everything — a real file
# still produces a real fingerprint.
if bash "$_fp_script" "$RA04_EMITTER" >/dev/null 2>&1; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [executor-fingerprint.sh] the degenerate-input guards now refuse a VALID executor too"; fi
else
  echo "SKIP [executor-fingerprint.sh] the OBS-137 fingerprint pin and the instrument's fail-loud cases: scripts/executor-fingerprint.sh is not vended and this fork does not carry it ($(canon_markers "$CANON_ROOT") canon marker(s); 2+ means canon, where it must exist)"
fi

# (A4) NO un-wrapped agent() spawn — every real (non-comment) agent() call line
#      must route through withDigest(). A new bare spawn = a blind-born sub-agent.
ra04_bare=$(grep -vE '^[[:space:]]*//' "$RA04_EMITTER" | grep -E '\bagent\(' | grep -v 'withDigest' || true)
if [ -z "$ra04_bare" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] RA-04: un-wrapped agent() spawn bypasses the digest: $ra04_bare"; fi

# ── OBS-140's guard is pinned by its EXTENT, not by one line ────────────────
# Round 1 of #208's review broke both of the first cut's pins, and both breaks
# were the same defect this PR is about:
#   · the guard pin looked only at the line ABOVE `# (B1)`, so moving the
#     closing `fi` earlier left 17 assertions outside the guard with canon green;
#   · the skip pin ran `grep -qF '<literal>' "$0"` — and its own source line
#     contains that literal, so it could never fail.
# Nothing else can see either regression: in canon the ASSERT arm always runs, so
# a broken guard reds only in a fork, which is the propagation path OBS-140 was
# filed to close. So: compute the guard's real extent and assert BOTH directions —
# every canon-only reference is inside it, and nothing fork-carried is.
_g_if=$(grep -n '^if is_canon "\$CANON_ROOT"; then$' "$0" | head -1 | cut -d: -f1)
_g_fi=$(awk -v s="${_g_if:-0}" 'NR>s && /^fi$/{print NR; exit}' "$0")
if [ -n "$_g_if" ] && [ -n "$_g_fi" ] && [ "$_g_fi" -gt "$_g_if" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [spawn-sub-agent snippet] OBS-140: could not locate the is_canon guard's extent (if=${_g_if:-?} fi=${_g_fi:-?}) — the pins below cannot evaluate"; fi
# (1) Every EXECUTABLE snippet reference must sit INSIDE the guard. Comments are
#     excluded; the two definitions near the top are not references.
_g_out=$(grep -nE 'RA04_SNIP''PET|RA07_ORCH_SNIP''PET' "$0" \
  | grep -v '^[0-9]*:[[:space:]]*#' | grep -v '^[0-9]*:RA0[47]_[A-Z_]*=' \
  | awk -F: -v a="${_g_if:-0}" -v b="${_g_fi:-0}" '$1<a || $1>b {print $1}' | tr '\n' ' ')
if [ -z "$_g_out" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [spawn-sub-agent snippet] OBS-140: canon-only snippet assertion(s) OUTSIDE the is_canon guard at line(s): $_g_out — a fork would red on files it does not carry"; fi
# (2) ...and nothing FORK-CARRIED may sit inside it. This is the direction round 1
#     caught: the guard swallowed capture-correction.sh and review-adversarial.js
#     assertions, so a fork silently lost coverage of its OWN hook — including the
#     one whose failure message reads "breaks the reference-fork", which is the
#     single place that coverage has any reason to exist.
_g_in=$(awk -v a="${_g_if:-0}" -v b="${_g_fi:-0}" 'NR>a && NR<b' "$0" \
  | grep -vE '^[[:space:]]*#' | grep -nE 'CAP_HOOK|RA04_EMITTER' | head -3 | tr '\n' ' ')
if [ -z "$_g_in" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [spawn-sub-agent snippet] OBS-140: FORK-CARRIED artifact(s) are inside the canon-only guard — a fork would silently lose coverage of its own hook: $_g_in"; fi
# (3) The skip must ANNOUNCE itself. The needle is SPLIT with adjacent-quote
#     concatenation — the file's own idiom (`MRG="mer""ge"`) — so this searcher
#     cannot satisfy itself, which is precisely how the first cut passed vacuously.
if grep -qF 'the spawn-contract assertions are can''on-only' "$0"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [spawn-sub-agent snippet] OBS-140: the skip arm does not announce itself"; fi

# ── OBS-140: THESE ASSERTIONS ARE CANON-ONLY ─────────────────────────────────
# Everything down to the matching `fi` reads `prompts/snippets/*.md` — the spawn
# contract, which a canon-read-path fork does NOT carry by design. In a fork every
# one of these greps a file that is not there and reds: measured at ~44 failures,
# none of which concern that fork's own hooks. #178 fixed one instance of this and
# the remainder survived only as a sentence inside a revision row — prose nobody
# queries — which is why OBS-140 exists as a handle.
#
# The body is deliberately NOT re-indented: bash does not care, and re-indenting
# ~85 lines would bury a 5-line behavioural change in a whitespace diff nobody
# can review.
if is_canon "$CANON_ROOT"; then
# (B1) the spawn contract mandates injecting RULES.digest into the kickoff brief.
if grep -q 'RULES.digest' "$RA04_SNIPPET"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [spawn-sub-agent snippet] RA-04: no RULES.digest injection mandate"; fi
# (B2) it names the generator so the injected digest is regenerated (live), not stale.
if grep -q 'build-rules-digest' "$RA04_SNIPPET"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [spawn-sub-agent snippet] RA-04: injection step does not name build-rules-digest"; fi
# (B3) the step is MECHANICAL / non-optional — an orchestrator that forgets rules
#      must still yield a rules-aware sub-agent.
if grep -qi 'MECHANICAL' "$RA04_SNIPPET"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [spawn-sub-agent snippet] RA-04: injection not marked MECHANICAL/non-optional"; fi
# (B4) idempotency is documented in the contract (references, does not restate inline).
if grep -qi 'idempotent' "$RA04_SNIPPET"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [spawn-sub-agent snippet] RA-04: injection idempotency not documented"; fi

# (C) RA-07 (#105) ACTIVE-CORRECTIONS OVERLAY — the spawn contract must instruct the
#     orchestrator to embed corrections as BRIEF TEXT read from ITS OWN tree, never a
#     lane-local cat (a fresh worktree cannot see the gitignored store — the exact
#     reason PR #116 failed). NB: the lane's base is no longer always origin/main
#     — under integration mode `parent-branch` it is the parent integration branch
#     (see the spawn snippet's Step 2) — but the argument is unchanged and does
#     not depend on
#     WHICH branch it forks from: any fresh worktree, from any base, is a clean
#     checkout that cannot see an uncommitted gitignored file.
# (C1) the contract names the store.
if grep -q 'active-corrections' "$RA04_SNIPPET"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [spawn-sub-agent snippet] RA-07: no active-corrections overlay mandate"; fi
# (C2) it embeds the corrections as brief TEXT (rides the brief), the only path that
#      reaches a fresh-worktree lane.
if grep -qiE 'as (brief )?text|ride|inline' "$RA04_SNIPPET" && grep -qi 'active-corrections' "$RA04_SNIPPET"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [spawn-sub-agent snippet] RA-07: overlay not embedded as brief text"; fi
# (C3) it explicitly warns AGAINST telling the lane to cat the store itself (worktree
#      isolation) — the anti-#116 guard, in prose, so a future editor cannot regress it.
if grep -qi 'fresh worktree' "$RA04_SNIPPET" && grep -qi 'orchestrator' "$RA04_SNIPPET"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [spawn-sub-agent snippet] RA-07: no worktree-isolation warning for the overlay"; fi
# (C4) the corrections read resolves the CANONICAL main working tree via
#      `dirname(git-common-dir)` — the SAME location capture-correction.sh WRITES (its
#      MAIN_ROOT) and review-adversarial.js reads — cwd/worktree-independent, so a read
#      from a lane or dedicated-orchestrator worktree (git-discipline.md §2) still finds
#      the file the hook wrote. The scoped snippet-validation proved every OTHER form
#      silently drops the correction: a bare relative path (current worktree),
#      $CLAUDE_PROJECT_DIR (unset in the agent shell), and `git rev-parse --show-toplevel`
#      (the CURRENT worktree, not the canonical main one). Both snippets must read via
#      git-common-dir into $MAIN_ROOT and use NONE of the wrong forms as an executable read.
for _snip in "$RA04_SNIPPET" "$RA07_ORCH_SNIPPET"; do
  _name=$(basename "$_snip")
  if grep -qF 'MAIN_ROOT="$(cd "$(git rev-parse --git-common-dir)/.." && pwd)"' "$_snip" \
     && grep -q '\[ -s "\$MAIN_ROOT/.claude/active-corrections"' "$_snip"; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [$_name] RA-07: corrections read is not the portable cd-git-common-dir form into \$MAIN_ROOT"; fi
  # the injected text strips the timestamp field (cut -f2-), matching renderCorrections().
  if grep -q "active-corrections\" | cut -f2-" "$_snip"; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [$_name] RA-07: corrections read does not 'cut -f2-' the timestamp field"; fi
  # NONE of the wrong EXECUTABLE read forms (prose that NAMES them as wrong is fine):
  #   bare-relative, $CLAUDE_PROJECT_DIR, or a show-toplevel-based active-corrections read.
  if grep -qE '\[ -s "?\.claude/active-corrections|\[ -s "\$CLAUDE_PROJECT_DIR/\.claude/active-corrections|SESSION_ROOT="\$\(git rev-parse --show-toplevel\)"' "$_snip"; then
    FAIL=$((FAIL+1)); echo "FAIL [$_name] RA-07: a wrong-form corrections read (bare-relative / \$CLAUDE_PROJECT_DIR / show-toplevel) is present as a command"; else PASS=$((PASS+1)); fi
done
# (C6) NO mid-fan-out WRITE-refresh of the tracked RULES.digest.md in either snippet's
#      re-absorption/injection step — `_observations-log.md` (a digest source) is appended
#      DURING a run, so a write-refresh would dirty the tracked digest and trip the next
#      spawn's clean-tree preflight (the #116 clean-tree collision, no-tech-debt-on-main).
#      Freshness must use the NON-WRITING `--check` probe; a bare `build-rules-digest.sh`
#      (write) invocation is the regression.
for _snip in "$RA04_SNIPPET" "$RA07_ORCH_SNIPPET"; do
  _name=$(basename "$_snip")
  if grep -q 'build-rules-digest.sh --check' "$_snip"; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [$_name] RA-07/no-debt: digest freshness must use the non-writing --check probe"; fi
  # a WRITE-form invocation (bare, or `|| true` fallback with no flag) mid-fan-out is banned.
  if grep -qE 'build-rules-digest\.sh( \|\| true)?[[:space:]]*$|build-rules-digest\.sh --force' "$_snip"; then
    FAIL=$((FAIL+1)); echo "FAIL [$_name] RA-07/no-debt: a WRITE-refresh of the tracked digest mid-fan-out is present (dirties the tree → halts the next spawn)"; else PASS=$((PASS+1)); fi
done
else
  # A skip that does not say so is indistinguishable from a pass — the rule this
  # whole cluster is about. Name the count and what was lost.
  echo "SKIP [spawn-sub-agent snippet] the spawn-contract assertions are canon-only: prompts/snippets/ is not vended to forks ($(canon_markers "$CANON_ROOT") canon marker(s) found; 2+ means canon)"
fi

# ── (C5) MOVED OUT of the is_canon guard (#208 round-1 review, 2 verifiers) ──
# These read capture-correction.sh and review-adversarial.js — both VENDED, both
# present in a fork. The first cut wrapped them with the snippet assertions, so a
# fork silently lost coverage of its own hook under a skip line naming
# prompts/snippets/ — a false reason for a real loss. Worse, the -C "$SCRIPT_DIR"
# assertion below fails with "breaks the reference-fork": a fork is the ONLY place
# that coverage has a reason to exist, and it was exactly where it stopped running.
# (C5) the WRITER (capture-correction.sh) and the executor READER (review-adversarial.js)
#      must resolve the same canonical location via git-common-dir, or the snippet reads
#      point at a file nobody wrote. Pin both.
CAP_HOOK="$HOOKS_DIR/capture-correction.sh"
if grep -q 'git rev-parse --git-common-dir' "$CAP_HOOK" \
   && grep -q 'MAIN_ROOT/.claude/active-corrections' "$CAP_HOOK"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [capture-correction.sh] RA-07: store default is not (cd git-common-dir/..)/.claude/active-corrections"; fi
# portable resolution: plain --git-common-dir (git >= 2.5), NOT --path-format=absolute
# (git >= 2.31) — so writer & reader use the PRIMARY path on any git and never diverge
# into their (different) fallbacks. Pin both the hook and the executor to the plain form.
if grep -qE 'rev-parse --path-format=absolute --git-common-dir' "$CAP_HOOK" \
   || grep -qE "execSync\('git rev-parse --path-format=absolute --git-common-dir'" "$RA04_EMITTER"; then
  FAIL=$((FAIL+1)); echo "FAIL [RA-07] store resolution COMMAND still uses --path-format=absolute (git>=2.31); use plain --git-common-dir for portability + fallback consistency"; else PASS=$((PASS+1)); fi
# the hook resolves git-common-dir from its CWD (the session project), NOT `-C "$SCRIPT_DIR"`
# — otherwise the reference-fork (hook script in the lettuce clone, session in the project)
# writes the store to the clone while every reader looks in the project. Must match
# review-adversarial.js, which resolves from cwd too.
if grep -qE 'git -C "\$SCRIPT_DIR" rev-parse[^|]*--git-common-dir' "$CAP_HOOK"; then
  FAIL=$((FAIL+1)); echo "FAIL [capture-correction.sh] RA-07: store resolves via -C \$SCRIPT_DIR (breaks the reference-fork); must resolve from cwd like the readers"; else PASS=$((PASS+1)); fi
if grep -q "execSync('git rev-parse --git-common-dir'" "$RA04_EMITTER" \
   && grep -q "path.dirname(path.resolve(gcd)) + '/.claude/active-corrections'" "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] RA-07: CORRECTIONS_STORE is not path.dirname(path.resolve(git-common-dir))/.claude/active-corrections (must match the hook's write)"; fi

# (D) END-TO-END PROPAGATION (the OBS-115 'make it actually TRUE' proof): drive the REAL
#     capture-correction.sh hook to write the store, then run the REAL renderCorrections()
#     source-slice pointed at that SAME store, and assert the human's correction text
#     surfaces in the injected prompt. This spans both components the design splits across
#     (capture side + injection side) — a green here means a correction typed in chat
#     reaches a spawned sub-agent's prompt, which is the whole of RA-07.
CAPTURE_HOOK="$HOOKS_DIR/capture-correction.sh"
if [ -n "$RA04_NODE" ] && [ -r "$CAPTURE_HOOK" ]; then
  E2E_STORE="$TMP/e2e-corrections"
  CC_PROMPT='@correction: never merge on a red suite' CORRECTIONS_STORE="$E2E_STORE" bash "$CAPTURE_HOOK" >/dev/null 2>&1
  E2E_SLICE="$TMP/e2e-slice.cjs"
  awk '/RA04-PURE-START/{f=1;next} /RA04-PURE-END/{f=0} f' "$RA04_EMITTER" > "$E2E_SLICE"
  printf '%s\n' "process.stdout.write(withDigest('the lane task body'));" >> "$E2E_SLICE"
  E2E_OUT=$(CORRECTIONS_STORE="$E2E_STORE" "$RA04_NODE" "$E2E_SLICE" 2>&1)
  if printf '%s' "$E2E_OUT" | grep -q 'never merge on a red suite' \
     && printf '%s' "$E2E_OUT" | grep -q 'ACTIVE CORRECTIONS'; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [RA-07 end-to-end] hook-captured correction did not reach the injected prompt"; fi
else
  echo "note: no node interpreter or capture hook unreadable — RA-07 end-to-end propagation (D) skipped"
fi

# ---------------------------------------------------------------------------
# BOX: RIGOR-BY-TASK-TYPE (#119) — review-adversarial.js DERIVES rigor from the
# diff (route-from-diff.sh) when no explicit rigor is passed; an explicit rigor
# is an OVERRIDE; the fallback is 'standard', NEVER 'full'. Two surfaces:
#   (A) SOURCE PINS — cheap always-on grep contracts so the fix cannot silently
#       regress to the old hardcoded `? opts.rigor : 'full'`.
#   (B) BEHAVIORAL — slice the self-contained RIGOR-DERIVE-PURE region and
#       exercise deriveRigorName() under node, including an END-TO-END pass that
#       drives the REAL route-from-diff.sh so a full/standard/light diff maps to
#       the right rigor. Same source-slice technique as the RA-04 block; the
#       execSync glue (routeRigorFromDiff) is pinned by the source contracts,
#       exactly like the RA-04 CORRECTIONS_STORE glue.
RIGOR_EMITTER="$RA04_EMITTER"
RFD_SCRIPT="$HOOKS_DIR/route-from-diff.sh"
# (A1) the node-sliceable pure region markers exist.
if grep -q 'RIGOR-DERIVE-PURE-START' "$RIGOR_EMITTER" && grep -q 'RIGOR-DERIVE-PURE-END' "$RIGOR_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #119: RIGOR-DERIVE-PURE region markers missing"; fi
# (A2) the applied rigor is assigned FROM the derivation, wired to the SAME
# `target` the review diffs against — pinned as the EXACT composition line (not a
# loose prefix), so the round-2 review NOTE mutation `routeRigorFromDiff('range:...')`
# (derivation ignoring the review target) can't slip past. The seam itself can't be
# behaviorally run offline (top-level await/agent — same class as run.sh's other
# execute-through limits), so this exact source-pin is the resolvable guard.
# Since K2 (2026-09-26) ONE lookup feeds both rigor and the scoped-re-review
# carve-out, so the seam is two lines: the lookup is keyed off the review target
# AND the K1 repo scope, and rigor reads the rigor off that one result.
if grep -qF 'const DERIVED = deriveRoute(() => routeFromDiff(target, SCOPE))' "$RIGOR_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #119/K1: the route lookup is not the exact deriveRoute(() => routeFromDiff(target, SCOPE)) composition"; fi
if grep -qF 'const rigorName = deriveRigorName(scopedRoundRigorFloor(opts && opts.rigor, priorFindings.length, SCOPE !== null), () => DERIVED && DERIVED.rigor)' "$RIGOR_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #119/K2: rigorName is not the exact deriveRigorName(scopedRoundRigorFloor(opts && opts.rigor, priorFindings.length, SCOPE !== null), () => DERIVED && DERIVED.rigor) composition — without the floor a docs-only fix range, or a foreign route table, exits NOT_REQUIRED"; fi
# ...and priorFindings must be bound BEFORE the `none` exit reads rigorName, or
# the floor is fed an undefined count (a TDZ error, or a silent 0 after a rename).
_pf_line=$(grep -n '^const priorFindings = ' "$RIGOR_EMITTER" | head -1 | cut -d: -f1)
_none_line=$(grep -n "^if (rigorName === 'none')" "$RIGOR_EMITTER" | head -1 | cut -d: -f1)
if [ -n "$_pf_line" ] && [ -n "$_none_line" ] && [ "$_pf_line" -lt "$_none_line" ] \
   && [ "$(grep -c '^const priorFindings = ' "$RIGOR_EMITTER")" = "1" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] K2: priorFindings (line ${_pf_line:-?}) must be bound exactly once, before the none exit (line ${_none_line:-?})"; fi
if [ "$(grep -cF 'routeFromDiff(' "$RIGOR_EMITTER")" = "1" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #119/K2: expected exactly ONE routeFromDiff call (one lookup feeds rigor AND the carve-out — a second is a second answer that can disagree), found $(grep -cF 'routeFromDiff(' "$RIGOR_EMITTER")"; fi
# K2 CALL SITE: the carve-out decision is the pure function, fed the SAME derivation.
if grep -qF 'const scopedReReview = assertScopedReReviewAllowed(opts && opts.route, DERIVED, priorFindings.length)' "$RIGOR_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] K2: the carve-out is not the exact assertScopedReReviewAllowed(opts && opts.route, DERIVED, priorFindings.length) call"; fi
# ...the retired label-only predicate must not come back beside it.
if grep -qF "/AUTH|SECURITY|SCHEMA|MIGRATION/i.test((opts && opts.route) || '')" "$RIGOR_EMITTER"; then
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] K2: the retired label-only highRiskRoute predicate is back — omitting route would scope an AUTH round again"
else PASS=$((PASS+1)); fi
# ...and it must run BEFORE any agent spawns: a carve-out that fires after the
# scope agent has already paid for the round it refuses.
_k2_line=$(grep -n '^const scopedReReview = assertScopedReReviewAllowed(' "$RIGOR_EMITTER" | head -1 | cut -d: -f1)
_k2_spawn=$(grep -n 'await agent(' "$RIGOR_EMITTER" | head -1 | cut -d: -f1)
if [ -n "$_k2_line" ] && [ -n "$_k2_spawn" ] && [ "$_k2_line" -lt "$_k2_spawn" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] K2: the carve-out (line ${_k2_line:-?}) does not precede the first spawn (line ${_k2_spawn:-?})"; fi
# DIAL 2 (maxDimensions) SEAM — the CALL SITE. Round-5 review defeated the
# previous guard here: three independent text greps for the floor expression,
# none anchored to the `const maxDims =` binding. The reviewer renamed the
# binding (`const clampedDims = <floored>` + `const maxDims = requestedDims ||
# rigor.maxDims`), which keeps every pinned substring PRESENT while restoring
# BOTH the un-floored override and the `-1` truthiness bug — suite green at
# 563 passed, 0 failed. The logic itself now lives in resolveMaxDims inside
# RIGOR-DERIVE-PURE and is covered behaviourally below (dims-*); what cannot
# be run offline is the executor body, so the exact composition is the guard.
if grep -qF 'const maxDims = resolveMaxDims(rigor.maxDims, opts && opts.maxDimensions)' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] dial-2 seam: maxDims is not the exact resolveMaxDims(rigor.maxDims, opts && opts.maxDimensions) composition"; fi
# ...and exactly ONE such binding, so a second `const maxDims =` cannot shadow
# the pinned one further down the body.
if [ "$(grep -cF 'const maxDims =' "$RA04_EMITTER")" = "1" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] dial-2 seam: expected exactly one 'const maxDims =' binding, found $(grep -cF 'const maxDims =' "$RA04_EMITTER")"; fi
if grep -qF 'const maxDims = (opts && opts.maxDimensions) || rigor.maxDims' "$RA04_EMITTER"; then
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] dial-2 floor: the retired unconditional maxDimensions override is back"; else PASS=$((PASS+1)); fi

# THE VALUE ITSELF. Every behavioural ceiling case compares against the
# DEFAULT_MAX_AGENTS symbol, which the slice imports — so those assertions are
# tautological in its value and 12 could drift to 30 with the suite green
# (reviewer reproduced exactly that; 30 is the field case's own fleet size).
# Three docs state 12 in prose. Pin the literal so code and prose cannot part.
if grep -qF 'const DEFAULT_MAX_AGENTS = 12' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] ceiling seam: DEFAULT_MAX_AGENTS is no longer the documented 12 (CHANGELOG, hooks-guardrails 2.8 and the file header all say 12)"; fi
# (2) the ABSENT vs PRESENT-BUT-UNUSABLE log branch — this change's own stated
# honest-logging goal, and unreachable from any slice. Collapsing the ternary
# restores the false "not requested by the caller" claim about a caller who did
# ask, with the suite green (reviewer reproduced). Pin both arms + the predicate.
if grep -qF 'const asked = opts && opts.maxAgents !== undefined' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] ceiling seam: the absent-vs-unusable predicate is gone (a present-but-invalid maxAgents would be logged as 'not requested')"; fi
if grep -qF 'is not a positive integer; using the DEFAULT maxAgents=' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] ceiling seam: the present-but-unusable log arm is missing"; fi
if grep -qF '(not requested by the caller)' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] ceiling seam: the absent-ceiling log arm is missing"; fi
if grep -qF "ceilingExplicit ? '' : ', default'" "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] ceiling seam: the default-vs-requested marker on the ceiling log is gone"; fi
# (A2b) THE CEILING SEAM — the call site, not just the resolver. Round-1 review
# BLOCKed this PR on exactly this: `resolveCeiling` was moved INTO the pure slice
# region and behaviourally covered, but the line that INVOKES it was left
# unpinned — so reverting the call site to the pre-change `opts && opts.maxAgents`
# restored the unbounded-fleet defect with the suite still fully green (reviewer
# reproduced: 548 passed, 0 failed). Moving a function into a slice does not
# cover the line that calls it. Same shape and same remedy as the rigor seam
# pinned at A2 above: the executor body cannot be run offline, so the exact
# source composition IS the resolvable guard.
if grep -qF 'const { ceiling: effectiveMaxAgents, explicit: ceilingExplicit } = resolveCeiling(opts && opts.maxAgents)' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] ceiling seam: the resolveCeiling(opts && opts.maxAgents) composition is not the exact call-site form"; fi
if grep -qF 'planVerification(allFound, effectiveMaxAgents, fixedOverhead)' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] ceiling seam: planVerification is not fed the RESOLVED ceiling (a revert to opts.maxAgents restores the unbounded default)"; fi
# the retired unbounded spelling must not come back anywhere in the executor
if grep -qF 'planVerification(allFound, opts && opts.maxAgents' "$RA04_EMITTER"; then
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] ceiling seam: the retired unbounded planVerification(allFound, opts && opts.maxAgents ...) call is back"; else PASS=$((PASS+1)); fi
# operator-facing strings must report the ceiling IN FORCE, never the raw arg —
# a revert renders `maxAgents=undefined` on the default path and no case notices.
# WHITELIST, not a blacklist. The previous form required the token `opts`
# INSIDE the braces; round-6 review evaded it by hoisting the raw arg into a
# local (`const rawAgents = opts && opts.maxAgents`) and interpolating THAT —
# no `opts` in the braces, guard green, dishonest `maxAgents=undefined` back.
# Every `maxAgents=${...}` interpolation must now be the effective ceiling or
# the unusable-value log's deliberate JSON.stringify arm, or the literal
# DEFAULT_MAX_AGENTS in the default-notice logs — however spelled.
if grep -oE 'maxAgents=\$\{[^}]*\}' "$RA04_EMITTER" | grep -qvE 'effectiveMaxAgents|DEFAULT_MAX_AGENTS|JSON\.stringify'; then
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] ceiling seam: a log/verifyReason still interpolates the raw arg instead of effectiveMaxAgents"; else PASS=$((PASS+1)); fi

# (A3) the OLD hardcoded full default is GONE — the exact retired line must not survive.
if grep -qE "\? opts\.rigor : 'full'" "$RIGOR_EMITTER"; then
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #119: the retired hardcoded rigor='full' default is still present"; else PASS=$((PASS+1)); fi
# (A4) the RETIRED unconditional override must not come back. The old form was
#   if (RIGOR_PRESETS[explicitRigor]) return explicitRigor
# which returned the caller's rigor outright and never called deriveFromDiff at
# all — so `rigor:'light'` on an AUTH diff produced a light review while the
# comment claimed the AUTH/SECURITY/SCHEMA floor was preserved. Rigor is a FLOOR
# now: an explicit value may only ESCALATE. The 'standard' fallback that A4 used
# to source-pin is covered behaviourally below (fb-null / fb-throw / fb-unknown),
# so this slot pins the thing a grep can see and behaviour alone would not
# distinguish from a legitimate refactor: the unsafe early return.
if grep -qE "if \(RIGOR_PRESETS\[explicitRigor\]\) return explicitRigor" "$RIGOR_EMITTER"; then
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] rigor floor: the retired unconditional explicit-rigor override is back (an explicit rigor must only ESCALATE)"; else PASS=$((PASS+1)); fi
# (A5) the live lookup runs route-from-diff.sh and reads requires.rigor off it.
if grep -q 'route-from-diff.sh' "$RIGOR_EMITTER" && grep -q 'parsed.requires && parsed.requires.rigor' "$RIGOR_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #119: routeRigorFromDiff does not read route-from-diff.sh requires.rigor"; fi
# (B) behavioral slice — node-gated, mirrors the RA-04 A6 technique.
if [ -n "$RA04_NODE" ]; then
  RIGOR_MIN_CASES=71   # 53 + the five NET #324 `none` cases (e2e-docs was rewritten, not added) + six K2 scoped-floor + four cross-repo floor + three floor-beats-light cases
  RIGOR_SLICE="$TMP/rigor-derive-slice.cjs"
  awk '/RIGOR-DERIVE-PURE-START/{f=1;next} /RIGOR-DERIVE-PURE-END/{f=0} f' "$RIGOR_EMITTER" > "$RIGOR_SLICE"
  cat >> "$RIGOR_SLICE" <<'RIGOREOF'

const cp = require('child_process');
const RFD = process.env.RFD_SCRIPT;
const routeRigor = (paths) => {
  const out = cp.execFileSync('bash', [RFD, '--stdin'], { input: paths.join('\n') + '\n', encoding: 'utf8' });
  return JSON.parse(out).requires.rigor;
};
const throwFn = () => { throw new Error('route-from-diff unavailable'); };
const out = [];
// explicit valid rigor SURVIVES a failed derivation (it is no longer an
// override: deriveFromDiff IS consulted, and only a STRICTER result wins)
out.push('ex-full '   + (deriveRigorName('full',     throwFn) === 'full'     ? 'PASS' : 'FAIL'));
out.push('ex-std '    + (deriveRigorName('standard', throwFn) === 'standard' ? 'PASS' : 'FAIL'));
out.push('ex-light '  + (deriveRigorName('light',    throwFn) === 'light'    ? 'PASS' : 'FAIL'));
// derivation returns each level → applied verbatim
out.push('der-full '  + (deriveRigorName(undefined, () => 'full')     === 'full'     ? 'PASS' : 'FAIL'));
out.push('der-std '   + (deriveRigorName(undefined, () => 'standard') === 'standard' ? 'PASS' : 'FAIL'));
out.push('der-light ' + (deriveRigorName(undefined, () => 'light')    === 'light'    ? 'PASS' : 'FAIL'));
// route-from-diff unavailable (null / throw) and an unknown value → 'standard', NEVER 'full'
out.push('fb-null '    + (deriveRigorName(undefined, () => null)   === 'standard' ? 'PASS' : 'FAIL'));
out.push('fb-throw '   + (deriveRigorName(undefined, throwFn)      === 'standard' ? 'PASS' : 'FAIL'));
out.push('fb-unknown ' + (deriveRigorName(undefined, () => 'lite') === 'standard' ? 'PASS' : 'FAIL'));
// an INVALID explicit rigor is not an override — it falls through to derivation
out.push('bad-explicit ' + (deriveRigorName('lite', () => 'full') === 'full' ? 'PASS' : 'FAIL'));
// RIGOR IS A FLOOR (2026-08-20). An explicit rigor may only ESCALATE. The live
// case: a branch whose diff derives 'full' was reviewed at 'standard' because
// the caller passed it — a reviewer lowering its own bar on the one route where
// the bar is mandatory. Derivation is now consulted even when explicit is set.
out.push('floor-light-vs-full ' + (deriveRigorName('light',    () => 'full')     === 'full'     ? 'PASS' : 'FAIL'));
out.push('floor-std-vs-full '   + (deriveRigorName('standard', () => 'full')     === 'full'     ? 'PASS' : 'FAIL'));
out.push('floor-light-vs-std '  + (deriveRigorName('light',    () => 'standard') === 'standard' ? 'PASS' : 'FAIL'));
// escalation ABOVE the derived level is still allowed — the floor is a floor, not a pin
out.push('floor-escalate '      + (deriveRigorName('full',     () => 'light')    === 'full'     ? 'PASS' : 'FAIL'));
// a derive failure may never LOWER an explicit value
out.push('floor-derive-fails '  + (deriveRigorName('full',     throwFn)          === 'full'     ? 'PASS' : 'FAIL'));
// END-TO-END floor: the REAL route-from-diff.sh says full for an AUTH path, so a
// caller asking for 'light' on that path must still get 'full'.
out.push('floor-e2e-auth ' + (deriveRigorName('light', () => routeRigor(['apps/web/app/api/pay/route.ts'])) === 'full' ? 'PASS' : 'FAIL'));
// PROTOTYPE KEYS are not presets. RIGOR_PRESETS is a plain object, so a bare
// truthiness test accepted 'constructor'/'toString' — and with a FAILED
// derivation that value was returned, giving rigor.maxDims === undefined,
// zero review lanes, and a verdict block claiming `rigor: constructor`.
// ── MODEL POLICY (behavioural, not a grep). The property that matters is a
// VALUE, so assert the value. These cases are why the positional pins could be
// deleted: no formatting of a call site can change what modelFor returns.
//
// VERIFIERS ARE NEVER TIERED, AT ANY RIGOR. Not a knob.
out.push('model-verify-full '  + (modelFor('verify', 'full')     === undefined ? 'PASS' : 'FAIL'));
out.push('model-verify-std '   + (modelFor('verify', 'standard') === undefined ? 'PASS' : 'FAIL'));
out.push('model-verify-light ' + (modelFor('verify', 'light')    === undefined ? 'PASS' : 'FAIL'));
// SCOPE INHERITS AT full: scope.dimensions alone decides which lanes spawn, so
// a weaker model there can drop the security lane with no trace in the output.
out.push('model-scope-full '   + (modelFor('scope', 'full')      === undefined ? 'PASS' : 'FAIL'));
// SCOPE IS NEVER TIERED, at any rigor. It was tiered below `full` on the claim
// that it is "a bounded classification that blocks nothing" — false. SCOPE_SCHEMA
// requires headSHA AND executorRevision, the OBS-137 value copied off disk that
// proves the executor is not stale. Tiered to sonnet the agent emitted valid
// dimensions and summary five times and dropped BOTH fields every time, blowing
// the retry cap and killing the run before any reviewer spawned. A copied value
// is transcription, not judgement, and it is the one output nothing downstream
// re-derives.
out.push('model-scope-std '    + (modelFor('scope', 'standard')  === undefined ? 'PASS' : 'FAIL'));
out.push('model-scope-light '  + (modelFor('scope', 'light')     === undefined ? 'PASS' : 'FAIL'));
// The whole scope row must be undefined — a per-rigor assertion would still pass
// if a future edit tiered only the rigor nobody happened to pin.
out.push('model-scope-never '  + (Object.keys(RIGOR_PRESETS).every(
  (g) => modelFor('scope', g) === undefined) ? 'PASS' : 'FAIL'));
// The ONLY role that may be tiered is `review`, and only at `light`. Stated as a
// whole-table invariant so adding a rigor level cannot quietly widen it.
out.push('model-only-review-light ' + (['scope','review','verify'].every(
  (r) => Object.keys(RIGOR_PRESETS).every(
    (g) => modelFor(r, g) === undefined || (r === 'review' && g === 'light'))) ? 'PASS' : 'FAIL'));
// REVIEWERS tier down only at light.
out.push('model-review-full '  + (modelFor('review', 'full')     === undefined ? 'PASS' : 'FAIL'));
out.push('model-review-std '   + (modelFor('review', 'standard') === undefined ? 'PASS' : 'FAIL'));
out.push('model-review-light ' + (modelFor('review', 'light')    === 'sonnet'  ? 'PASS' : 'FAIL'));
// A typo must THROW, not resolve to undefined — "no model" and "I could not
// work out the model" must never be the same answer, or a misspelling silently
// buys the session model on the one route where that matters.
const throws = (fn) => { try { fn(); return false } catch { return true } };
out.push('model-bad-role '  + (throws(() => modelFor('reviewer', 'full')) ? 'PASS' : 'FAIL'));
out.push('model-bad-rigor ' + (throws(() => modelFor('review', 'lite'))   ? 'PASS' : 'FAIL'));
// PROTOTYPE KEYS are not roles (same class as proto-explicit below).
out.push('model-proto ' + (throws(() => modelFor('constructor', 'full')) ? 'PASS' : 'FAIL'));
// modelOpt must OMIT the key, never pass model:undefined — an explicit
// undefined reaching agent() is not the same as inheriting.
out.push('modelopt-omits '  + (!('model' in modelOpt('verify', 'light')) ? 'PASS' : 'FAIL'));
out.push('modelopt-empty '  + (Object.keys(modelOpt('review', 'full')).length === 0 ? 'PASS' : 'FAIL'));
out.push('modelopt-sets '   + (modelOpt('review', 'light').model === 'sonnet' ? 'PASS' : 'FAIL'));
// EVERY rigor the presets define must be answerable for EVERY role — otherwise
// adding a rigor level silently throws at spawn time, mid-run.
out.push('model-total ' + (['scope','review','verify'].every(
  (r) => Object.keys(RIGOR_PRESETS).every((g) => !throws(() => modelFor(r, g)))) ? 'PASS' : 'FAIL'));
out.push('proto-explicit ' + (deriveRigorName('constructor', () => null)  === 'standard' ? 'PASS' : 'FAIL'));
out.push('proto-tostring ' + (deriveRigorName('toString',    throwFn)     === 'standard' ? 'PASS' : 'FAIL'));
out.push('proto-derived '  + (deriveRigorName(undefined, () => 'valueOf') === 'standard' ? 'PASS' : 'FAIL'));
// END-TO-END: the REAL route-from-diff.sh drives the decision — full/standard/light by task type
out.push('e2e-auth '   + (deriveRigorName(undefined, () => routeRigor(['apps/web/app/api/pay/route.ts'])) === 'full'     ? 'PASS' : 'FAIL'));
out.push('e2e-schema ' + (deriveRigorName(undefined, () => routeRigor(['db/migrations/1.sql']))          === 'full'     ? 'PASS' : 'FAIL'));
out.push('e2e-std '    + (deriveRigorName(undefined, () => routeRigor(['apps/web/lib/util.ts']))         === 'standard' ? 'PASS' : 'FAIL'));
out.push('e2e-docs '   + (deriveRigorName(undefined, () => routeRigor(['docs/guide.md']))                === 'none'     ? 'PASS' : 'FAIL'));
out.push('e2e-ui '     + (deriveRigorName(undefined, () => routeRigor(['apps/web/components/B.tsx']))    === 'none'     ? 'PASS' : 'FAIL'));
// #324: `none` must survive as `none` and NOT fall into the 'standard' fallback —
// that fallback would run the very review the derivation says is not owed.
out.push('none-kept '  + (deriveRigorName(undefined, () => 'none') === 'none' ? 'PASS' : 'FAIL'));
// ...while rigor stays a ONE-WAY floor-raiser: an explicit value still escalates a
// `none` diff into a real review. Both directions are pinned because getting the
// first right by breaking the second would be a silent loss of the override.
out.push('none-escal ' + (deriveRigorName('full',     () => 'none') === 'full'     ? 'PASS' : 'FAIL'));
out.push('none-esc-s ' + (deriveRigorName('standard', () => 'none') === 'standard' ? 'PASS' : 'FAIL'));
// A derived `none` must NOT be treated as a preset by the preset guard, or it
// would index RIGOR_PRESETS['none'] -> undefined and produce a zero-lane review
// that still reports a rigor to the merge gate (the 'constructor' shape above).
out.push('none-nopre ' + (isPreset('none') === false ? 'PASS' : 'FAIL'));
// K2 depth review: a SCOPED round (prior findings outstanding) is never `none` —
// a docs-only fix range took the NOT_REQUIRED exit before any priorFindings guard
// ran, so an AUTH PR's round 2 never re-verified its MUST_FIX findings.
out.push('scoped-floor '        + (scopedRoundRigorFloor(undefined, 2) === 'standard' ? 'PASS' : 'FAIL'));
out.push('scoped-floor-none '   + (deriveRigorName(scopedRoundRigorFloor(undefined, 2), () => 'none') === 'standard' ? 'PASS' : 'FAIL'));
// ...and it is only a FLOOR: a full-deriving fix range still escalates past it.
out.push('scoped-floor-full '   + (deriveRigorName(scopedRoundRigorFloor(undefined, 2), () => 'full') === 'full' ? 'PASS' : 'FAIL'));
// Controls: a FULL round keeps #324's `none` exit; an explicit rigor is untouched;
// an invalid explicit value on a scoped round still gets the floor.
out.push('scoped-floor-fullround ' + (deriveRigorName(scopedRoundRigorFloor(undefined, 0), () => 'none') === 'none' ? 'PASS' : 'FAIL'));
// Seventh codex review of #437: the floor BEATS an explicit `light` (this case
// used to assert 'light' survived — a floor a caller can lower is not a floor)...
out.push('scoped-floor-explicit '  + (scopedRoundRigorFloor('light', 2) === 'standard' ? 'PASS' : 'FAIL'));
out.push('xrepo-floor-light '      + (scopedRoundRigorFloor('light', 0, true) === 'standard' ? 'PASS' : 'FAIL'));
// ...while an explicit rigor ABOVE the floor still escalates, and outside a
// scoped / cross-repo run an explicit `light` is untouched, exactly as before.
out.push('scoped-floor-full-kept ' + (scopedRoundRigorFloor('full', 2) === 'full' && scopedRoundRigorFloor('full', 0, true) === 'full' ? 'PASS' : 'FAIL'));
out.push('floor-off-light-kept '   + (scopedRoundRigorFloor('light', 0, false) === 'light' && deriveRigorName(scopedRoundRigorFloor('light', 0), () => 'none') === 'light' ? 'PASS' : 'FAIL'));
out.push('scoped-floor-invalid '   + (scopedRoundRigorFloor('lite', 2) === 'standard' ? 'PASS' : 'FAIL'));
// Sixth codex review of #437: a CROSS-REPO run classifies with the SESSION's
// route table, whose `none` means "not my vocabulary" — it may escalate, never exempt.
out.push('xrepo-floor-none '   + (deriveRigorName(scopedRoundRigorFloor(undefined, 0, true), () => 'none') === 'standard' ? 'PASS' : 'FAIL'));
out.push('xrepo-floor-full '   + (deriveRigorName(scopedRoundRigorFloor(undefined, 0, true), () => 'full') === 'full' ? 'PASS' : 'FAIL'));
// Controls: a session-repo run (crossRepo false / absent) keeps #324's `none` exit.
out.push('xrepo-floor-off '    + (deriveRigorName(scopedRoundRigorFloor(undefined, 0, false), () => 'none') === 'none' &&
                                  deriveRigorName(scopedRoundRigorFloor(undefined, 0), () => 'none') === 'none' ? 'PASS' : 'FAIL'));
out.push('xrepo-floor-truthy ' + (scopedRoundRigorFloor(undefined, 0, 'yes') === undefined ? 'PASS' : 'FAIL'));
// DIAL 2 (resolveMaxDims) — the floor, behaviourally. presets: full=4, standard=3, light=2.
out.push('dims-floor '     + (resolveMaxDims(4, 1)         === 4 ? 'PASS' : 'FAIL'));
out.push('dims-escalate '  + (resolveMaxDims(1, 3)         === 3 ? 'PASS' : 'FAIL'));
out.push('dims-equal '     + (resolveMaxDims(3, 3)         === 3 ? 'PASS' : 'FAIL'));
out.push('dims-absent '    + (resolveMaxDims(4, undefined) === 4 ? 'PASS' : 'FAIL'));
out.push('dims-zero '      + (resolveMaxDims(4, 0)         === 4 ? 'PASS' : 'FAIL'));
out.push('dims-negative '  + (resolveMaxDims(4, -1)        === 4 ? 'PASS' : 'FAIL'));
out.push('dims-nonint '    + (resolveMaxDims(4, 2.5)       === 4 ? 'PASS' : 'FAIL'));
out.push('dims-string '    + (resolveMaxDims(4, '2')       === 4 ? 'PASS' : 'FAIL'));
out.push('dims-null '      + (resolveMaxDims(4, null)      === 4 ? 'PASS' : 'FAIL'));
out.push('dims-garbage '   + (resolveMaxDims(4, 'full')    === 4 ? 'PASS' : 'FAIL'));
out.push('dims-object '    + (resolveMaxDims(4, {})        === 4 ? 'PASS' : 'FAIL'));
out.push('dims-true '      + (resolveMaxDims(4, true)      === 4 ? 'PASS' : 'FAIL'));
console.log(out.join('\n'));
RIGOREOF
  RIGOR_BEH=$(RFD_SCRIPT="$RFD_SCRIPT" "$RA04_NODE" "$RIGOR_SLICE" 2>&1)
  # EVERY EMITTED CASE IS ASSERTED, derived from the output rather than from a
  # hardcoded name list. The list form was a control that could not fail for
  # anything it did not already know about: 17 model-* cases were added to the
  # slice, emitted their results on every run, and were asserted by NOTHING —
  # two mutations that broke the model policy (scope tiered at full, modelOpt
  # passing model:undefined) passed the full suite green. Found by mutation
  # testing this block, not by reading it. Same class as OBS-138/139/140.
  while read -r _case _res; do
    [ -n "$_case" ] || continue
    if [ "$_res" = "PASS" ]; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #119 rigor-derivation case $_case: $RIGOR_BEH"; fi
  done <<RIGORCASES
$(printf '%s\n' "$RIGOR_BEH" | grep -E '^[a-z0-9-]+ (PASS|FAIL)$')
RIGORCASES
  # A DERIVED LIST CAN PASS VACUOUSLY if the slice emits nothing (a throw, a
  # missing node, a marker that moved). Floor the count so silence reds.
  _rigor_n=$(printf '%s\n' "$RIGOR_BEH" | grep -cE '^[a-z0-9-]+ (PASS|FAIL)$')
  if [ "$_rigor_n" -ge "$RIGOR_MIN_CASES" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #119 rigor-derivation slice emitted $_rigor_n cases, expected >= $RIGOR_MIN_CASES — cases were dropped, or the slice died before printing: $RIGOR_BEH"; fi
  # ...and a RENAMED case would still satisfy a count, so the load-bearing ones
  # are named explicitly. These are the properties whose silent loss is worst.
  for _must in model-verify-full model-verify-std model-verify-light model-scope-full model-scope-never model-only-review-light modelopt-omits floor-e2e-auth none-kept none-escal scoped-floor-none scoped-floor-fullround; do
    if printf '%s\n' "$RIGOR_BEH" | grep -q "^$_must PASS"; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #119 load-bearing case $_must missing or failing: $RIGOR_BEH"; fi
  done
else
  echo "note: no node interpreter — #119 rigor-derivation behavioral slice (B) skipped"
fi
# (A6) the glue region is node-sliceable (markers present) — protects the seam the (C) slice depends on.
if grep -q 'RIGOR-GLUE-PURE-START' "$RIGOR_EMITTER" && grep -q 'RIGOR-GLUE-PURE-END' "$RIGOR_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #119: RIGOR-GLUE-PURE region markers missing"; fi
# (C) GLUE behavioral coverage (round-1 review SHOULD_FIX) — routeRigorFromDiff(target)
# is net-new I/O this PR adds (pr:/range: branch, gh --name-only, --stdin, JSON
# extraction). A source grep cannot catch a dropped --name-only, a slice(3)/slice(6)
# off-by, or a swapped arm. Slice the RIGOR-GLUE-PURE region and drive BOTH arms
# end-to-end: the range: arm against a real temp git repo, the pr: arm against a
# dedicated FLAG-SENSITIVE gh (serves the name-only list only WITH --name-only) —
# both resolving the REAL route-from-diff.sh via the $RFD_SCRIPT seam. node+git-
# gated (skips, never fails, when either is absent).
if [ -n "$RA04_NODE" ] && command -v git >/dev/null 2>&1; then
  GLUE_SLICE="$TMP/rigor-glue-slice.cjs"
  # #264: routeRigorFromDiff now consumes the PARSED target, so the glue slice
  # carries TARGET-PARSE-PURE too. The dependency is real — it used to re-derive
  # `.slice(6)` itself, a second normalization, which is the drift PR #252's
  # reverted guard died of. A slice omitting it would fail to run, or worse be
  # silently patched with a retyped copy (that was defect 4).
  awk '/TARGET-PARSE-PURE-START/{f=1;next} /TARGET-PARSE-PURE-END/{f=0} f' "$RIGOR_EMITTER" > "$GLUE_SLICE"
  awk '/RIGOR-GLUE-PURE-START/{f=1;next} /RIGOR-GLUE-PURE-END/{f=0} f' "$RIGOR_EMITTER" >> "$GLUE_SLICE"
  # routeFromDiff returns the PARSED router output since K2; the harness reads the
  # rigor off it (null stays "null"). argv[3], when given, is a K1 scope as JSON.
  printf '%s\n' "const _p = routeFromDiff(process.argv[2], process.argv[3] ? JSON.parse(process.argv[3]) : null); process.stdout.write(String(_p && _p.requires && _p.requires.rigor));" >> "$GLUE_SLICE"
  # range: arm — a temp git repo whose HEAD~1..HEAD changes a .sql (→ SCHEMA/full).
  GLUE_REPO="$TMP/glue-repo"
  ( mkdir -p "$GLUE_REPO" && cd "$GLUE_REPO" && git init -q && git config user.email t@t.co && git config user.name t \
    && mkdir -p db && printf 'create table x();\n' > db/x.sql && git add -A && git commit -qm base \
    && printf 'alter table x add c int;\n' >> db/x.sql && git add -A && git commit -qm change ) >/dev/null 2>&1
  GLUE_RANGE=$( cd "$GLUE_REPO" && RFD_SCRIPT="$RFD_SCRIPT" "$RA04_NODE" "$GLUE_SLICE" 'range:HEAD~1..HEAD' 2>&1 )
  if [ "$GLUE_RANGE" = "full" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #119 glue range: arm — expected full, got '$GLUE_RANGE'"; fi
  # docs range → `none` since #324 (was `light`). Proves the arm reads the REAL
  # route rather than a hardcoded level — and that the glue passes the new token
  # through untranslated, which is what lets deriveRigorName refuse the run.
  ( cd "$GLUE_REPO" && printf '# doc\n' > README.md && git add -A && git commit -qm docs \
    && printf 'more\n' >> README.md && git add -A && git commit -qm docs2 ) >/dev/null 2>&1
  GLUE_DOCS=$( cd "$GLUE_REPO" && RFD_SCRIPT="$RFD_SCRIPT" "$RA04_NODE" "$GLUE_SLICE" 'range:HEAD~1..HEAD' 2>&1 )
  if [ "$GLUE_DOCS" = "none" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #119 glue range: docs arm — expected none, got '$GLUE_DOCS'"; fi

  # ── K1: the ROUTE LOOKUP follows the repo scope ─────────────────────────
  # Two real repos whose SAME range differs: in the "session" repo HEAD~3..HEAD~2
  # is a docs commit (none); in GLUE_REPO it is the .sql change (full). A lookup
  # that ignored the scope would read the session's answer — the K1 defect,
  # reproduced in miniature. The session repo carries its own router + table,
  # GLUE_REPO carries none, which also drives the scoped script FALLBACK.
  GLUE_SESS="$TMP/glue-session"
  ( mkdir -p "$GLUE_SESS/.claude/hooks" && cd "$GLUE_SESS" && git init -q && git config user.email t@t.co && git config user.name t \
    && cp "$RFD_SCRIPT" "$HOOKS_DIR/route-table.tsv" .claude/hooks/ \
    && for _i in 1 2 3 4; do printf 'v%s\n' "$_i" >> notes.md; git add -A; git commit -qm "docs $_i"; done ) >/dev/null 2>&1
  _gr_native="$GLUE_REPO"; command -v cygpath >/dev/null 2>&1 && _gr_native=$(cygpath -m "$GLUE_REPO")
  _gs_native="$GLUE_SESS"; command -v cygpath >/dev/null 2>&1 && _gs_native=$(cygpath -m "$GLUE_SESS")
  _k1_scope="{\"repo\":\"o/n\",\"repoPath\":\"$_gr_native\"}"
  # CONTROL: unscoped, from the session, the session's own router → docs → none.
  K1_U=$( cd "$GLUE_SESS" && env -u RFD_SCRIPT "$RA04_NODE" "$GLUE_SLICE" 'range:HEAD~3..HEAD~2' 2>&1 )
  if [ "$K1_U" = "none" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] K1 glue control: unscoped lookup from the session repo expected none, got '$K1_U'"; fi
  # SCOPED, router pinned via the env seam: the range is read in the REVIEWED repo.
  K1_S=$( cd "$GLUE_SESS" && RFD_SCRIPT="$RFD_SCRIPT" "$RA04_NODE" "$GLUE_SLICE" 'range:HEAD~3..HEAD~2' "$_k1_scope" 2>&1 )
  if [ "$K1_S" = "full" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] K1 glue: scoped range lookup read '$K1_S', expected full — the lookup is not reading the reviewed repo"; fi
  # SCOPED, no env seam: the SESSION's router classifies, the REVIEWED repo is diffed.
  K1_F=$( cd "$GLUE_SESS" && env -u RFD_SCRIPT "$RA04_NODE" "$GLUE_SLICE" 'range:HEAD~3..HEAD~2' "$_k1_scope" 2>&1 )
  if [ "$K1_F" = "full" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] K1 glue: scoped lookup read '$K1_F', expected full (session router over the reviewed repo's diff)"; fi
  # CONTROL: the same router scoped at its own repo → none, so the 'full' above
  # came from the scope, not from a router that always says full.
  K1_C=$( cd "$GLUE_SESS" && env -u RFD_SCRIPT "$RA04_NODE" "$GLUE_SLICE" 'range:HEAD~3..HEAD~2' "{\"repo\":\"o/n\",\"repoPath\":\"$_gs_native\"}" 2>&1 )
  if [ "$K1_C" = "none" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] K1 glue control: scoped at the router's own repo expected none, got '$K1_C'"; fi
  # THE REVIEWED REPO'S ROUTER NEVER RUNS. Session = GLUE_REPO (no router);
  # reviewed = GLUE_SESS (ships one). A lookup that executed the reviewed tree's
  # script would answer `none` here — the PR under review authoring its own
  # rigor, in executable form (depth-review SHOULD_FIX on the first cut, which
  # preferred that router). No session router → no derivation → null.
  K1_X=$( cd "$GLUE_REPO" && env -u RFD_SCRIPT "$RA04_NODE" "$GLUE_SLICE" 'range:HEAD~3..HEAD~2' "{\"repo\":\"o/n\",\"repoPath\":\"$_gs_native\"}" 2>&1 )
  if [ "$K1_X" = "null" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] K1 glue: a scoped lookup EXECUTED the reviewed repo's router (got '$K1_X', expected null) — the PR under review can author its own rigor"; fi
  # Neither repo has a router → no derivation (null), never a guess.
  K1_N=$( cd "$GLUE_REPO" && env -u RFD_SCRIPT "$RA04_NODE" "$GLUE_SLICE" 'range:HEAD~3..HEAD~2' "$_k1_scope" 2>&1 )
  if [ "$K1_N" = "null" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] K1 glue: with no router anywhere expected null, got '$K1_N'"; fi

  # ── TARGET GUARD (assertUsableTarget / classifyProbeFailure) ──────────────
  # Round-3 review proved the first cut had ZERO coverage: deleting the entire
  # guard left the suite green. Worse, it fail-OPENed on a typo'd ref — git
  # exits 128, the catch swallowed it, and the run proceeded with a broken
  # `git diff` interpolated into every agent prompt, so reviewers examined
  # nothing and could report clean. These drive the REAL slice.
  GUARD_SLICE="$TMP/target-guard-slice.cjs"
  awk '/RIGOR-GLUE-PURE-START/{f=1;next} /RIGOR-GLUE-PURE-END/{f=0} f' "$RIGOR_EMITTER" > "$GUARD_SLICE"
  cat >> "$GUARD_SLICE" <<'GUARDEOF'
const out = [];
// The DECISION, pure: only a tool that never ran may fail open.
out.push('cls-missing '   + (classifyProbeFailure(127, undefined)     === 'unprobeable' ? 'PASS' : 'FAIL'));
out.push('cls-spawnfail ' + (classifyProbeFailure(undefined, undefined) === 'unprobeable' ? 'PASS' : 'FAIL'));
out.push('cls-enoent '    + (classifyProbeFailure(null, 'ENOENT')       === 'unprobeable' ? 'PASS' : 'FAIL'));
// ENOBUFS means the tool RAN and overflowed the buffer -> the diff is
// definitively NON-EMPTY, so there is something to review. Fail open.
out.push('cls-enobufs '   + (classifyProbeFailure(null, 'ENOBUFS')      === 'unprobeable' ? 'PASS' : 'FAIL'));
// A TIMEOUT also gives status=null, but the tool RAN and never answered.
// The first cut classified bare null as unprobeable and this case failed OPEN,
// re-opening the hole the guard exists to close — and its test pinned it there.
out.push('cls-timeout '   + (classifyProbeFailure(null, 'ETIMEDOUT')    === 'rejected'    ? 'PASS' : 'FAIL'));
// git's bad-revision exit and gh's not-found MUST be treated as rejection.
out.push('cls-badref '    + (classifyProbeFailure(128, undefined)       === 'rejected'    ? 'PASS' : 'FAIL'));
out.push('cls-ghfail '    + (classifyProbeFailure(1, undefined)         === 'rejected'    ? 'PASS' : 'FAIL'));
// argv form, matching the executor — no shell string reaches a shell.
const threw = (bin, args) => { try { assertUsableTarget(bin, args, 'the review target'); return null } catch (e) { return e.message } };
// A TYPO'D ref must fail LOUD — this is the case the first cut swallowed.
const badref = threw('git', ['diff', '--name-only', 'orgin/main..HEAD']);
out.push('guard-badref '  + (badref && /REVIEW DID NOT RUN/.test(badref) ? 'PASS' : 'FAIL'));
// A valid-but-EMPTY range must fail loud too.
const empty = threw('git', ['diff', '--name-only', 'HEAD..HEAD']);
out.push('guard-empty '   + (empty && /is EMPTY/.test(empty) ? 'PASS' : 'FAIL'));
// A real range must pass through untouched.
out.push('guard-ok '      + (threw('git', ['diff', '--name-only', 'HEAD~1..HEAD']) === null ? 'PASS' : 'FAIL'));
// A MISSING BINARY must fail OPEN — a source-less fork still gets its review.
out.push('guard-nobin '   + (threw('definitely-not-a-command-xyz', []) === null ? 'PASS' : 'FAIL'));
// A shell metacharacter in the target must be an ARGUMENT, never a command.
// With execSync it would have reached /bin/sh; with argv it is just a bad ref.
const meta = threw('git', ['diff', '--name-only', 'HEAD;echo pwned']);
out.push('guard-meta '    + (meta && /REVIEW DID NOT RUN/.test(meta) ? 'PASS' : 'FAIL'));
console.log(out.join('\n'));
GUARDEOF
  GUARD_OUT=$( cd "$GLUE_REPO" && "$RA04_NODE" "$GUARD_SLICE" 2>&1 )
  for _c in cls-missing cls-spawnfail cls-enoent cls-enobufs cls-timeout cls-badref cls-ghfail guard-badref guard-empty guard-ok guard-nobin guard-meta; do
    if printf '%s\n' "$GUARD_OUT" | grep -q "^$_c PASS"; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] target guard $_c: $GUARD_OUT"; fi
  done
fi

# THE GUARD'S CALL SITE. The nine cases above cover the FUNCTIONS; deleting the
# line that INVOKES them left the suite fully green (verified). Third time this
# exact shape has bitten in this executor — #169 round 1 (resolveCeiling moved
# into a slice, call site unpinned) and #171 (assertScopeUsable placed ~100
# lines past the crash). Moving logic into a slice never covers the line that
# calls it, and the executor body is not runnable offline, so the exact source
# composition is the guard.
if grep -qF 'assertUsableTarget(' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] target guard: the executor body never CALLS assertUsableTarget"; fi
# ...and the classifier must be HANDED the error code, not just the status. The
# cases below exercise classifyProbeFailure(status, code) directly, so dropping
# the second argument at the call site leaves them all green while the
# classifier goes blind and every null-status failure reads as "never ran" —
# exactly the round-4 hole. Fourth recurrence of pin-the-function-miss-the-call
# in this executor (#169 r1, #171, #172 r3, here), so it is pinned explicitly.
if grep -qF 'classifyProbeFailure(err && err.status, err && err.code)' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] target guard: classifyProbeFailure is not passed err.code — it cannot distinguish a timeout from a missing binary"; fi
# Since K1 the pr:/range: argv is built by scopedCommands and EXECUTED in the
# repo-scope slice (cmd-u-*-probe pins the unscoped argv byte-for-byte, cmd-s-*
# the scoped one), so this pins the call site that consumes it.
if grep -qF "assertUsableTarget(CMDS.probeBin, CMDS.probeArgs," "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] target guard: the probe is not fed scopedCommands' probeBin/probeArgs"; fi
# ...and it must stay argv. execSync over an interpolated target would put a
# hand-copied, typo-prone string in front of a shell — the precedent
# routeRigorFromDiff sets ten lines above, and which a first cut departed from.
if grep -qF "execFileSync(bin, args," "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] target guard: the probe is not execFileSync(bin, args) — a shell string is back"; fi
# ...and it must run BEFORE any agent is spawned — a guard that fires after the
# fan-out has already paid for the fan-out it exists to prevent.
_ag_line=$(grep -n '^assertUsableTarget(' "$RA04_EMITTER" | head -1 | cut -d: -f1)
_sp_line=$(grep -n 'await agent(' "$RA04_EMITTER" | head -1 | cut -d: -f1)
if [ -n "$_ag_line" ] && [ -n "$_sp_line" ] && [ "$_ag_line" -lt "$_sp_line" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] target guard: called at line ${_ag_line:-?} but the first agent spawns at ${_sp_line:-?} — the guard must precede the fan-out"; fi

# Re-gate on git as well as node: the arms below consume $GLUE_SLICE, which is
# assigned ONLY inside the earlier `command -v git` gate. The round-3 restructure
# split this block out and dropped the git test, so on a node-but-no-git host
# node would be invoked with an empty script path and the suite would emit
# spurious FAILs instead of skipping.
if [ -n "$RA04_NODE" ] && command -v git >/dev/null 2>&1; then :
  # pr: arm — a FLAG-SENSITIVE gh (dedicated, not the shared shim): it serves the
  # AUTH name-only list ONLY when `--name-only` is present, else exits non-zero.
  # The shared shim swallows `-*` flags, so with it a dropped `--name-only` stayed
  # green (round-2 review SHOULD_FIX, confirmed by mutation) — this shim makes the
  # arm genuinely FAIL if production drops the flag (gh errors → the call throws).
  # Exercises target.slice(3), the `gh … --name-only` invocation, and the --stdin hand-off.
  GLUE_GH="$TMP/glue-gh"; mkdir -p "$GLUE_GH"
  rm -f "$GLUE_GH/.invoked"
  cat > "$GLUE_GH/gh" <<'GHEOF'
#!/bin/bash
: > "$(dirname "$0")/.invoked"
no=""; for a in "$@"; do [ "$a" = "--name-only" ] && no=1; done
[ -n "$no" ] || { echo "glue-gh: refusing a diff without --name-only" >&2; exit 2; }
printf 'apps/web/app/api/pay/route.ts\n'
GHEOF
  chmod +x "$GLUE_GH/gh"
  # CAN A PATH SHIM SHADOW A BARE NAME FOR execFileSync ON THIS PLATFORM?
  # The arm under test reaches gh through execFileSync (argv, NO shell -- deliberately;
  # see assertUsableTarget). On Windows that combination cannot be shimmed at all:
  # CreateProcess will not run an EXTENSIONLESS script, and node REFUSES .cmd/.bat for
  # execFileSync with EINVAL (the CVE-2024-27980 hardening) unless shell:true, which is
  # exactly what production must not do. So the shim lost to the real gh.exe however
  # PATH was ordered, and this case made a LIVE API CALL for pr:777 and reported the
  # resulting GraphQL error as though the arm had mis-derived a rigor -- an instrument
  # measuring the network while claiming to measure the code.
  #
  # So the hazard is UNREACHABLE on such a platform, and is declared unreachable the
  # way this suite already declares the symlink hazards: the PRECONDITION is asserted
  # with a probe (never inferred from the OS name), the case is counted, and no network
  # call is made. Where shims do shadow (Linux/macOS CI), the case runs in full force.
  GLUE_PROBE="$TMP/glue-probe"; mkdir -p "$GLUE_PROBE"
  cat > "$GLUE_PROBE/lcshimprobe" <<'PROBEEOF'
#!/bin/bash
echo SHIMOK
PROBEEOF
  chmod +x "$GLUE_PROBE/lcshimprobe"
  GLUE_SHIMMABLE=$( PATH="$GLUE_PROBE:$PATH" "$RA04_NODE" -e     'try{process.stdout.write(require("child_process").execFileSync("lcshimprobe",[],{encoding:"utf8"}).trim())}catch(e){process.stdout.write("NOSHIM:"+(e.code||e.status))}'     2>/dev/null )
  if [ "$GLUE_SHIMMABLE" = "SHIMOK" ]; then
    GLUE_PR=$( PATH="$GLUE_GH:$PATH" RFD_SCRIPT="$RFD_SCRIPT" "$RA04_NODE" "$GLUE_SLICE" 'pr:777' 2>&1 )
  # THE SHIM MUST BE WHAT RAN. Without this, a shim that fails to shadow falls through
  # to the real gh and the case reports a confusing upstream error instead of "your
  # shim was bypassed" -- asserted BEFORE the value, so the diagnosis precedes the symptom.
  if [ -f "$GLUE_GH/.invoked" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #119 glue pr: the gh SHIM WAS NEVER INVOKED — the arm reached the real gh, so this case measured the network, not the code under test"; fi
  if [ "$GLUE_PR" = "full" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #119 glue pr: arm — expected full, got '$GLUE_PR' (flag-sensitive gh + route-from-diff)"; fi
  # K1: the SCOPED pr: arm must pass `--repo o/n`. This shim answers ONLY when it
  # sees exactly that pair, so a lookup that dropped the scope errors (→ null).
  GLUE_GHR="$TMP/glue-gh-repo"; mkdir -p "$GLUE_GHR"
  cat > "$GLUE_GHR/gh" <<'GHREOF'
#!/bin/bash
ok=""; prev=""; for a in "$@"; do [ "$prev" = "--repo" ] && [ "$a" = "o/n" ] && ok=1; prev="$a"; done
[ -n "$ok" ] || { echo "glue-gh-repo: refusing a diff without --repo o/n" >&2; exit 2; }
printf 'apps/web/app/api/pay/route.ts\n'
GHREOF
  chmod +x "$GLUE_GHR/gh"
  K1_PR=$( PATH="$GLUE_GHR:$PATH" RFD_SCRIPT="$RFD_SCRIPT" "$RA04_NODE" "$GLUE_SLICE" 'pr:777' '{"repo":"o/n","repoPath":"/unused"}' 2>&1 )
  if [ "$K1_PR" = "full" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] K1 glue pr: scoped arm expected full via --repo o/n, got '$K1_PR'"; fi
  # CONTROL: the same shim, UNSCOPED, must refuse — else the case above proves nothing.
  K1_PRU=$( PATH="$GLUE_GHR:$PATH" RFD_SCRIPT="$RFD_SCRIPT" "$RA04_NODE" "$GLUE_SLICE" 'pr:777' 2>&1 )
  case "$K1_PRU" in full) FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] K1 glue pr: control — the --repo shim answered an UNSCOPED call, so it cannot tell scoped from unscoped";; *) PASS=$((PASS+1));; esac
  else
    # Counted, with the precondition ASSERTED (the probe above), never assumed.
    PASS=$((PASS+1))
    echo "note: PATH shims cannot shadow a bare name for execFileSync here ($GLUE_SHIMMABLE) — #119 glue pr: arm is unreachable on this platform (counted, precondition asserted, no network call made)"
  fi
  # missing script (source-less fork) → null → deriveRigorName maps it to 'standard'.
  GLUE_NULL=$( RFD_SCRIPT="/no/such/route-from-diff.sh" "$RA04_NODE" "$GLUE_SLICE" 'range:HEAD~1..HEAD' 2>&1 )
  if [ "$GLUE_NULL" = "null" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #119 glue missing-script — expected null, got '$GLUE_NULL'"; fi
  rm -f "$GH_FIXTURES"/*
else
  echo "note: no node interpreter or git — #119 rigor-glue behavioral slice (C) skipped"
fi

# ---------------------------------------------------------------------------
# BOX: K2 — the scoped-re-review carve-out keys off the STRICTER of label and
# diff (2026-09-26 back-port of liquid-acre-wallet PR #774 round 5). Before it,
# `highRiskRoute = /AUTH|…/.test(opts.route || '')`: omit or misspell `route`
# and an AUTH-class round 2 scoped itself, so the "ENFORCED IN CODE" carve-out
# was caller memory. And OBS-254: the derivation has been dead in this runtime
# and failed into a benign default — so a FAILED derivation is the case pinned
# hardest here. The decision is ROUTE-RISK-PURE, executed below.
if grep -q 'ROUTE-RISK-PURE-START' "$RA04_EMITTER" && grep -q 'ROUTE-RISK-PURE-END' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] K2: ROUTE-RISK-PURE region markers missing"; fi
if [ -n "$RA04_NODE" ]; then
  RR_SLICE="$TMP/route-risk-slice.cjs"
  awk '/ROUTE-RISK-PURE-START/{f=1;next} /ROUTE-RISK-PURE-END/{f=0} f' "$RA04_EMITTER" > "$RR_SLICE"
  cat >> "$RR_SLICE" <<'RREOF'
const out = [];
const ck = (name, ok) => out.push(name + ' ' + (ok ? 'PASS' : 'FAIL'));
const why = (fn) => { try { fn(); return null } catch (e) { return String(e && e.message) } };
const AUTH = { route: 'AUTH/SECURITY', rigor: 'full' };
const SCHEMA = { route: 'SCHEMA/MIGRATION', rigor: 'full' };
const MONEY = { route: 'STANDARD FEATURE', rigor: 'full' };   // how route-table reports MONEY
const STD = { route: 'STANDARD FEATURE', rigor: 'standard' };
const UI = { route: 'UI FEATURE', rigor: 'none' };
// ── the derivation's SHAPE: anything short of route + known rigor is no derivation
ck('nd-ok',        JSON.stringify(normalizeDerivation({ route: 'AUTH/SECURITY', requires: { rigor: 'full' } })) === JSON.stringify(AUTH));
ck('nd-noroute',   normalizeDerivation({ requires: { rigor: 'full' } }) === null);
ck('nd-blankroute', normalizeDerivation({ route: '  ', requires: { rigor: 'full' } }) === null);
ck('nd-badrigor',  normalizeDerivation({ route: 'X', requires: { rigor: 'lite' } }) === null);
ck('nd-proto',     normalizeDerivation({ route: 'X', requires: { rigor: 'constructor' } }) === null);
ck('nd-null',      normalizeDerivation(null) === null && normalizeDerivation('AUTH') === null);
ck('dr-throws',    deriveRoute(() => { throw new ReferenceError('require is not defined') }) === null);
ck('dr-null',      deriveRoute(() => null) === null && deriveRoute(() => undefined) === null);
ck('dr-ok',        JSON.stringify(deriveRoute(() => ({ route: 'SCHEMA/MIGRATION', requires: { rigor: 'full' } }))) === JSON.stringify(SCHEMA));
// A MALFORMED answer keeps its route (to escalate) but never a rigor (to vouch).
const mal = deriveRoute(() => ({ route: 'AUTH/SECURITY', requires: { rigor: 'lite' } }));
// Eighth codex review of #437: a malformed answer whose ROUTE is high-risk now
// implies `full` (it used to keep rigor null and fall to the 'standard' fallback).
ck('dr-malformed', !!mal && mal.route === 'AUTH/SECURITY' && mal.rigor === 'full');
const malStd = deriveRoute(() => ({ route: 'STANDARD FEATURE', requires: { rigor: 'lite' } }));
ck('dr-malformed-benign-no-rigor', !!malStd && malStd.route === 'STANDARD FEATURE' && malStd.rigor === null);
// Fifth codex review of #437: a valid `full` with NO route was discarded whole,
// so rigor fell to the 'standard' fallback — a parse defect LOWERING the bar.
const noRoute = deriveRoute(() => ({ requires: { rigor: 'full' } }));
ck('dr-full-no-route-kept',   !!noRoute && noRoute.rigor === 'full' && noRoute.route === '');
ck('dr-full-no-route-escalates', !!why(() => assertScopedReReviewAllowed('STANDARD FEATURE', noRoute, 1)));
ck('dr-full-no-route-no-vouch', highRiskDecision('STANDARD FEATURE', noRoute).derivationAvailable === false);
// ...but a malformed answer may only ESCALATE: a malformed `none`/`light` is dropped, never kept.
ck('dr-malformed-none-dropped',  deriveRoute(() => ({ requires: { rigor: 'none' } })) === null);
ck('dr-malformed-light-dropped', deriveRoute(() => ({ route: '', requires: { rigor: 'light' } })) === null);
// ── THE CASES THE TICKET NAMES ───────────────────────────────────────────
// derived AUTH, NO label, priorFindings → throws (the old code scoped this)
const d1 = why(() => assertScopedReReviewAllowed(undefined, AUTH, 2));
ck('k2-derived-auth-nolabel',  !!d1 && /AUTH\/SECURITY/.test(d1) && /FULL range/.test(d1));
// derivation NULL, priorFindings, no route → throws (LA's rule; OBS-254)
const d2 = why(() => assertScopedReReviewAllowed(undefined, null, 2));
ck('k2-null-noroute',          !!d2 && /NO route/.test(d2) && /OBS-254/.test(d2));
// label STANDARD but derived AUTH → high-risk (a label cannot lower the bar)
ck('k2-label-std-derived-auth', highRiskDecision('STANDARD FEATURE', AUTH).highRisk === true);
ck('k2-label-std-derived-auth-throws', !!why(() => assertScopedReReviewAllowed('STANDARD FEATURE', AUTH, 1)));
// ── the other escalation paths ───────────────────────────────────────────
// The ROUTE escalates on its own, not only via rigor full: every real AUTH row is
// also rigor full, so without this case dropping the route check survives (mutation).
ck('k2-route-alone',     !!why(() => assertScopedReReviewAllowed('STANDARD FEATURE', { route: 'AUTH/SECURITY', rigor: 'standard' }, 1)));
ck('k2-derived-schema',  !!why(() => assertScopedReReviewAllowed(undefined, SCHEMA, 1)));
ck('k2-derived-money',   !!why(() => assertScopedReReviewAllowed('STANDARD FEATURE', MONEY, 1)));
ck('k2-label-auth',      !!why(() => assertScopedReReviewAllowed('AUTH', STD, 1)));
ck('k2-label-auth-null', !!why(() => assertScopedReReviewAllowed('SECURITY', null, 1)));
ck('k2-label-case',      !!why(() => assertScopedReReviewAllowed('schema/migration', null, 1)));
ck('k2-malformed-auth',  !!why(() => assertScopedReReviewAllowed('STANDARD FEATURE', mal, 1)));
// ── an absent / empty / non-string label is NO label ─────────────────────
ck('k2-blank-label',     !!why(() => assertScopedReReviewAllowed('   ', null, 1)));
ck('k2-empty-label',     !!why(() => assertScopedReReviewAllowed('', null, 1)));
ck('k2-nonstr-label',    !!why(() => assertScopedReReviewAllowed(7, null, 1)));
ck('k2-malformed-nolabel', !!why(() => assertScopedReReviewAllowed(undefined, { route: 'STANDARD FEATURE', rigor: null }, 1)));
// THE DEPTH REVIEW'S MUST_FIX, reproduced: a scoped round's target is the FIX
// RANGE, so an AUTH PR whose round-2 fix touches only a helper derives STANDARD
// FEATURE. The first cut let that stand in for the missing label and SCOPED. A
// benign fix-range derivation can never vouch — the label is required.
const fr = why(() => assertScopedReReviewAllowed(undefined, STD, 3));
ck('k2-fixrange-cannot-vouch', !!fr && /FIX RANGE/.test(fr) && /NO route/.test(fr));
ck('k2-fixrange-ui-cannot-vouch', !!why(() => assertScopedReReviewAllowed(undefined, UI, 2)));
// A NON-STRING label ESCALATES (the pre-back-port code coerced it — dropping
// that was a regression the depth review reproduced) but cannot VOUCH.
ck('k2-array-label-escalates',  highRiskDecision(['AUTH'], STD).highRisk === true);
ck('k2-boxed-label-escalates',  highRiskDecision(new String('SECURITY'), STD).highRisk === true);
ck('k2-array-label-throws',     !!why(() => assertScopedReReviewAllowed(['AUTH'], STD, 1)));
const ms = why(() => assertScopedReReviewAllowed(['STANDARD FEATURE'], STD, 1));
ck('k2-array-benign-cannot-vouch', !!ms && /STRING/.test(ms));
ck('k2-hostile-tostring', !!why(() => assertScopedReReviewAllowed({ toString() { throw new Error('x') } }, STD, 1)));
// ROUND-2 DEPTH REVIEW, reproduced: "omit route" was closed but "MISSPELL route"
// was not — any typed string vouched. A label must BE a canonical route.
for (const [n, l] of [['misspelt-auth', 'AUHT'], ['misspelt-schema', 'SHCEMA'], ['x', 'x'], ['none', 'none'], ['proto', 'constructor'],
                      ['zwsp', '​'], ['zwsp-inside', 'STANDARD​ FEATURE'], ['bugfix', 'BUGFIX'], ['money', 'MONEY'],
                      ['proto-alias', 'constructor '], ['uiux', 'UI/UX']]) {
  const e = why(() => assertScopedReReviewAllowed(l, STD, 1));
  ck('k2-noncanon-' + n, !!e && /not a canonical route/.test(e));
}
// A misspelling that still CONTAINS a high-risk word escalates (the stricter reading) — it refuses, not vouches.
ck('k2-misspelt-escalates', /AUTH\/SECURITY\/SCHEMA-class/.test(why(() => assertScopedReReviewAllowed('AUHT/SECURITY', STD, 1)) || ''));
// Controls: the canonical non-high-risk routes vouch, in any case / spacing.
// ...including the two short forms canon's own route quick reference writes.
for (const [n, l] of [['typo', 'TYPO/DOC'], ['bug', 'Bug  Fix'], ['arch', 'architecture'], ['std-lower', 'standard feature'],
                      ['alias-ui', 'UI'], ['alias-std', 'standard']]) {
  ck('k2-canon-' + n, why(() => assertScopedReReviewAllowed(l, STD, 1)) === null);
}
// ── NEAR-MISSES that must NOT throw — the controls that make the above mean something
ck('k2-ok-std',          why(() => assertScopedReReviewAllowed('STANDARD FEATURE', STD, 2)) === null);
ck('k2-ok-label-ui',     why(() => assertScopedReReviewAllowed('UI FEATURE', UI, 2)) === null);
ck('k2-ok-label-only',   why(() => assertScopedReReviewAllowed('STANDARD FEATURE', null, 2)) === null);
ck('k2-ok-full-round',   why(() => assertScopedReReviewAllowed(undefined, null, 0)) === null);
ck('k2-ok-auth-full-round', why(() => assertScopedReReviewAllowed(undefined, AUTH, 0)) === null);
ck('k2-ok-proto-label',  highRiskDecision('constructor', STD).highRisk === false);
// ── the decision is REPORTED, and a label-only decision SAYS so ──────────
const lo = assertScopedReReviewAllowed('STANDARD FEATURE', null, 2);
ck('k2-labelonly-flag',  lo.derivationAvailable === false && lo.highRisk === false);
ck('k2-labelonly-note',  /LABEL ALONE/.test(scopedReReviewNote(lo)) && /could NOT be derived/.test(scopedReReviewNote(lo)));
const dv = assertScopedReReviewAllowed('STANDARD FEATURE', STD, 2);
ck('k2-derived-note',    dv.derivationAvailable === true && /fix range derives STANDARD FEATURE/.test(scopedReReviewNote(dv)) &&
                         /label did/.test(scopedReReviewNote(dv)) && !/LABEL ALONE/.test(scopedReReviewNote(dv)));
ck('k2-basis-both',      highRiskDecision('AUTH', AUTH).basis.length === 3);
console.log(out.join('\n'));
RREOF
  RR_OUT=$("$RA04_NODE" "$RR_SLICE" 2>&1)
  while read -r _case _res; do
    [ -n "$_case" ] || continue
    if [ "$_res" = "PASS" ]; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] K2 route-risk case $_case"; fi
  done <<RRCASES
$(printf '%s\n' "$RR_OUT" | grep -E '^[a-z0-9-]+ (PASS|FAIL)$')
RRCASES
  _rr_n=$(printf '%s\n' "$RR_OUT" | grep -cE '^[a-z0-9-]+ (PASS|FAIL)$')
  if [ "$_rr_n" -ge 66 ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] K2 route-risk slice emitted $_rr_n cases, expected >= 66: $(printf '%s' "$RR_OUT" | head -3)"; fi
  # The ticket's named cases, by NAME — a count survives a rename.
  for _must in k2-derived-auth-nolabel k2-null-noroute k2-fixrange-cannot-vouch k2-array-label-escalates k2-label-std-derived-auth k2-label-std-derived-auth-throws k2-ok-std k2-ok-label-only k2-labelonly-note; do
    if printf '%s\n' "$RR_OUT" | grep -q "^$_must PASS"; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] K2 load-bearing case $_must missing or failing"; fi
  done
else
  echo "note: no node interpreter — K2 route-risk slice skipped"
fi

# ---- review-adversarial.js VERIFY-PLAN (#133 §7): total-agent ceiling + GLOBAL ordering
# (A) the node-sliceable pure region markers exist.
if grep -q 'VERIFY-PLAN-PURE-START' "$RA04_EMITTER" && grep -q 'VERIFY-PLAN-PURE-END' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #133: VERIFY-PLAN-PURE region markers missing"; fi
# LC-13 CALL-SITE PINS. certifyPass() throws on a missing deadLaneCount, so a
# forgetful call site fails loudly at runtime — but a run that never reaches the
# throw proves nothing, so pin the seams here too. Matched as REGEXES, not exact
# call strings: the #186 review's NOTE was that an exact-string pin asserts
# formatting and red-fails on a rename or line wrap that changed no behavior.
if grep -Eq 'certifyPass\([^)]*lanesDied' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] LC-13: certifyPass call site does not pass the dead-lane count"; fi
if grep -Eq 'deadLaneNames\([[:space:]]*lanes[[:space:]]*,[[:space:]]*reviews[[:space:]]*\)' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] LC-13: deadLaneNames is not computed from (lanes, reviews)"; fi
# The LAUNDERING pin: the lane .then must route through laneResult, or a died
# agent's null becomes [] before the dead-lane check ever sees it (the #186 catch).
if grep -Eq '\.then\(\(review\)[^)]*=>[[:space:]]*laneResult\(' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] LC-13: the lane .then does not route through laneResult — deadness is laundered to [] upstream"; fi
if grep -Eq 'return r \|\| null' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] LC-13: the cross-model lane still synthesizes an empty result on death"; fi
# #186: the VERIFY stage's twin of the same rule. A dead skeptic must reach
# verifierResult (not be collapsed to confirmed:false inline), and its count must
# reach certifyPass — the identical laundering that made LC-13's first cut inert.
if grep -Eq '\.then\(\(v\)[^)]*=>[[:space:]]*verifierResult\(' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #186: the verify .then does not route through verifierResult"; fi
# #389 round 2 (found downstream): a verify task that REJECTS never reaches
# verifierResult, so the slot came back null and filter(Boolean) deleted the finding
# from the report entirely — it did not merely fail to block, it VANISHED.
if grep -Eq '\.catch\(\(\) => verifierResult\(f, null\)\)' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #389: the verify task has no .catch — a REJECTED verifier returns a bare null and its finding is dropped"; fi
# ...and the positional recovery that closes the class rather than that one route.
if grep -q 'const verifiedReconciled' "$RA04_EMITTER" && grep -q 'verifiedReconciled.concat(deferredMarked)' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #389: findings are not reconciled positionally — an empty verify slot is still dropped by filter(Boolean)"; fi
if grep -Eq 'const all = verifiedTop\.filter\(Boolean\)' "$RA04_EMITTER"; then
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #389: \`all\` still built with filter(Boolean) — the seam that silently deletes a finding"; else PASS=$((PASS+1)); fi
if grep -Eq 'certifyPass\([^)]*unadjudicatedBlockers' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #389: certifyPass call site does not pass the UNADJUDICATED count (a dead verifier is only one way to reach no adjudication)"; fi
if grep -Eq 'unadjudicated:' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #186: never-adjudicated findings are not surfaced in the return — a dead verifier on a SHOULD_FIX/NOTE would vanish"; fi
if grep -Eq 'outcomeLabel\(verdictPass' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #186: the verdict tail is not composed by outcomeLabel"; fi
if grep -Eq 'refuted:.*adjudicated === true' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #389: refuted: must key on ADJUDICATION, not on !verifierDied — a verifier that ran and came back UNVERIFIABLE was landing in refuted as though it had decided"; fi
# #389: the verify prompt must ASK for the outcome it is counted on, and the schema
# must require it. A schema field the prompt never mentions is not a contract.
if grep -q "enum: \['confirmed', 'refuted', 'unverifiable'\]" "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #389: VERDICT_SCHEMA does not carry the three-way outcome enum"; fi
if grep -q 'outcome:"unverifiable"' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #389: the verify prompt never instructs the verifier to report an unverifiable outcome"; fi
if grep -q 'REVIEW INCOMPLETE' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] LC-13: no REVIEW INCOMPLETE verdict text for dead lanes"; fi
# (A2) the verify stage is actually GATED through planVerification over ALL findings —
# not the old unbounded per-lane `parallel(review.findings.map(...))` (§7 defect 1).
if grep -q 'planVerification(allFound' "$RA04_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #133: verify stage not gated through planVerification(allFound, ...)"; fi
# (B) behavioral slice — node-gated, mirrors the #119 (B) technique.
if [ -n "$RA04_NODE" ]; then
  VP_SLICE="$TMP/verify-plan-slice.cjs"
  awk '/VERIFY-PLAN-PURE-START/{f=1;next} /VERIFY-PLAN-PURE-END/{f=0} f' "$RA04_EMITTER" > "$VP_SLICE"
  cat >> "$VP_SLICE" <<'VPEOF'

const F = (severity, dim, tag) => ({ severity, dim, file: tag || (severity + '-' + dim), issue: 'i' });
const sev = (p) => p.toVerify.map(f => f.severity).join(',');
const dims = (p) => p.toVerify.map(f => f.dim).join(',');
const out = [];
// GLOBAL ordering (§7 defect 2): a MUST_FIX in the LAST lane must beat a NOTE in the FIRST.
const mixed = [F('NOTE','a'), F('SHOULD_FIX','a'), F('MUST_FIX','b'), F('NOTE','b'), F('MUST_FIX','a')];
out.push('global-order ' + (sev(planVerification(mixed, 5, 3)) === 'MUST_FIX,MUST_FIX' ? 'PASS' : 'FAIL'));
// the two MUST_FIXes come from BOTH lanes (b then a, stable by input index)
out.push('cross-lane '   + (dims(planVerification(mixed, 5, 3)) === 'b,a' ? 'PASS' : 'FAIL'));
// no cap (undefined OR 0) → verify EVERYTHING. This is planVerification's
// DEFENSIVE CONTRACT, not the shipped default: resolveCeiling means production
// can never pass undefined/0 here; this pins planVerification's own guard so the
// pure function stays safe in isolation. The shipped default is ceil-* below.
out.push('no-cap-all '   + (planVerification(mixed, undefined, 3).toVerify.length === 5 && planVerification(mixed, 0, 3).toVerify.length === 5 ? 'PASS' : 'FAIL'));
// cap honored: budget = maxAgents - fixedOverhead (6-3 = 3 verifiers)
out.push('budget '       + (planVerification(mixed, 6, 3).toVerify.length === 3 ? 'PASS' : 'FAIL'));
// deferred is the remainder, never dropped (2 verified + 3 deferred = 5)
out.push('deferred-rem ' + (planVerification(mixed, 5, 3).deferred.length === 3 ? 'PASS' : 'FAIL'));
// BELOW the fixed floor (§7 defect 3): 0 verifiers AND floorGoverns reported, not silently exceeded
const bf = planVerification(mixed, 2, 3);
out.push('below-floor '  + (bf.toVerify.length === 0 && bf.floorGoverns === true ? 'PASS' : 'FAIL'));
// AT exactly the floor: 0 verifiers but floorGoverns false (budget === 0, not < 0)
const atf = planVerification(mixed, 3, 3);
out.push('at-floor '     + (atf.toVerify.length === 0 && atf.floorGoverns === false ? 'PASS' : 'FAIL'));
// stable within a severity: equal-severity findings keep input order
const two = [F('MUST_FIX','x','first'), F('MUST_FIX','y','second')];
out.push('stable '       + (planVerification(two, 4, 2).toVerify.map(f=>f.file).join(',') === 'first,second' ? 'PASS' : 'FAIL'));
// GLUE now sliceable + behaviorally tested (a #133-review SHOULD_FIX: these two
// lived in the async body, so an off-by-one / lane-drop survived the suite green).
out.push('overhead '        + (fixedOverheadFor(3) === 4 && fixedOverheadFor(0) === 1 ? 'PASS' : 'FAIL'));
out.push('collect-all '     + (collectFindings([[F('MUST_FIX','a')], null, [F('NOTE','b'), F('NOTE','c')]]).length === 3 ? 'PASS' : 'FAIL'));
out.push('collect-dead '    + (collectFindings([null, []]).length === 0 ? 'PASS' : 'FAIL'));
// certifyPass: clean only when NO confirmed AND NO deferred MUST_FIX (the hardened NOTE —
// an unverified MUST_FIX deferred past the ceiling must not silently PASS the gate).
out.push('certify-clean '    + (certifyPass(0, 0, 0, 0) === true  ? 'PASS' : 'FAIL'));
out.push('certify-confirmed '+ (certifyPass(1, 0, 0, 0) === false ? 'PASS' : 'FAIL'));
out.push('certify-deferred ' + (certifyPass(0, 1, 0, 0) === false ? 'PASS' : 'FAIL'));
// ---- LC-13: a lane whose reviewer DIED examined nothing ----------------------
// Live on this repo's PR #186: 5 of 6 agents died on 529s and the run still
// returned `verdict: PASS` with a valid targetSHA — a block that would have
// cleared admin-merge-gate.sh §4 for a review that never happened.
out.push('certify-deadlane ' + (certifyPass(0, 0, 1, 0) === false ? 'PASS' : 'FAIL'));
out.push('certify-deadmany ' + (certifyPass(0, 0, 5, 0) === false ? 'PASS' : 'FAIL'));
// deadLaneCount is REQUIRED: a call site that forgot it would otherwise keep
// certifying PASS over dead lanes with every test green (the "mutate the call
// site" miss). Missing or non-numeric must THROW, never default to 0.
out.push('certify-omitted ' + ((() => { try { certifyPass(0, 0); return false } catch (e) { return /deadLaneCount/.test(e.message) } })() ? 'PASS' : 'FAIL'));
out.push('certify-nonnum '  + ((() => { try { certifyPass(0, 0, '0', 0); return false } catch (e) { return true } })() ? 'PASS' : 'FAIL'));
// laneResult(): the LAUNDERING seam. LC-13's first cut was INERT because each
// lane's own .then collapsed a died agent's null into [] before the dead-lane
// check ran — so reviews[i] was never null. Caught by the #186 review, which
// noted the unit tests fed [null, []] directly, a shape production cannot
// produce. These pin the real normalizer: null in, null out.
out.push('lane-dead '     + (laneResult(null, 'security') === null ? 'PASS' : 'FAIL'));
out.push('lane-undef '    + (laneResult(undefined, 'security') === null ? 'PASS' : 'FAIL'));
out.push('lane-empty '    + ((() => { const r = laneResult({ findings: [] }, 'tests'); return Array.isArray(r) && r.length === 0 })() ? 'PASS' : 'FAIL'));
out.push('lane-tags '     + ((() => { const r = laneResult({ findings: [{ severity: 'NOTE', issue: 'x' }] }, 'scope'); return r.length === 1 && r[0].dim === 'scope' })() ? 'PASS' : 'FAIL'));
out.push('lane-crossnull '+ (laneResult(null, 'cross-model') === null ? 'PASS' : 'FAIL'));
// END-TO-END through the REAL pipeline shape: agent results -> laneResult ->
// deadLaneNames -> certifyPass. This is the case the first cut got wrong.
out.push('lane-pipeline ' + ((() => {
  const lanes = ['security','correctness','tests','scope','cross-model'];
  const agentResults = [null, null, null, null, { findings: [] }];   // 4 died, 1 clean
  const reviews = agentResults.map((r, i) => laneResult(r, lanes[i]));
  const died = deadLaneNames(lanes, reviews);
  return died.length === 4 && certifyPass(0, 0, died.length, 0) === false;
})() ? 'PASS' : 'FAIL'));
// deadLaneNames: null means DIED; [] means "ran, found nothing".
out.push('dead-none '  + (deadLaneNames(['a','b'], [[], []]).length === 0 ? 'PASS' : 'FAIL'));
out.push('dead-one '   + ((() => { const d = deadLaneNames(['security','tests'], [null, []]); return d.length === 1 && d[0] === 'security' })() ? 'PASS' : 'FAIL'));
out.push('dead-all '   + (deadLaneNames(['a','b','c'], [null, null, null]).length === 3 ? 'PASS' : 'FAIL'));
// ---- #186: a VERIFIER that died is NOT a refutation --------------------------
// LC-13 closed this for the REVIEW phase; the cross-model lane found the identical
// hole one stage down. A MUST_FIX whose skeptic died became confirmed:false, fell
// out of mustFix, and PASSed — reproduced by the reviewer against the real code.
out.push('vr-dead '     + ((() => { const r = verifierResult({ severity: 'MUST_FIX', issue: 'x' }, null); return r.verifierDied === true && r.confirmed === false })() ? 'PASS' : 'FAIL'));
out.push('vr-undef '    + ((() => { const r = verifierResult({ severity: 'MUST_FIX' }, undefined); return r.verifierDied === true })() ? 'PASS' : 'FAIL'));
out.push('vr-confirmed '+ ((() => { const r = verifierResult({ severity: 'MUST_FIX' }, { confirmed: true, reason: 'holds' }); return r.confirmed === true && !r.verifierDied })() ? 'PASS' : 'FAIL'));
out.push('vr-refuted '  + ((() => { const r = verifierResult({ severity: 'MUST_FIX' }, { confirmed: false, reason: 'misreads' }); return r.confirmed === false && !r.verifierDied })() ? 'PASS' : 'FAIL'));
out.push('vr-keeps-sev '+ ((() => { const r = verifierResult({ severity: 'NOTE', dim: 'tests' }, null); return r.severity === 'NOTE' && r.dim === 'tests' })() ? 'PASS' : 'FAIL'));
out.push('dvmf-counts ' + (deadVerifierMustFix([{ severity: 'MUST_FIX', verifierDied: true }, { severity: 'NOTE', verifierDied: true }, { severity: 'MUST_FIX' }]).length === 1 ? 'PASS' : 'FAIL'));
// #186 round 4: BLOCKING and SURFACING are different questions. The previous test
// pinned that a verifierDied NOTE is excluded from the blocking bucket and asserted
// nothing about where it went — so the finding falling out of every bucket was
// test-BLESSED, not test-caught. These assert it is still reported.
out.push('dv-all-sev ' + (deadVerifiers([{ severity: 'MUST_FIX', verifierDied: true }, { severity: 'NOTE', verifierDied: true }, { severity: 'SHOULD_FIX', verifierDied: true }, { severity: 'MUST_FIX' }]).length === 3 ? 'PASS' : 'FAIL'));
out.push('dv-nothing-lost ' + ((() => {
  // Five findings through the REAL pipeline: every one must land in exactly one
  // reported bucket. This is the case the round-4 reviewer executed to prove the loss.
  const raw = [
    { severity: 'MUST_FIX',   id: 'MF-dead' }, { severity: 'SHOULD_FIX', id: 'SF-dead' },
    { severity: 'NOTE',       id: 'NOTE-dead' }, { severity: 'SHOULD_FIX', id: 'SF-refuted' },
    { severity: 'SHOULD_FIX', id: 'SF-ok' },
  ];
  const all = [
    verifierResult(raw[0], null), verifierResult(raw[1], null), verifierResult(raw[2], null),
    verifierResult(raw[3], { confirmed: false, reason: 'misreads' }),
    verifierResult(raw[4], { confirmed: true, reason: 'holds' }),
  ];
  const confirmed = all.filter((f) => f.confirmed);
  const buckets = new Set();
  confirmed.forEach((f) => buckets.add(f.id));
  deadVerifiers(all).forEach((f) => buckets.add(f.id));
  all.filter((f) => !f.confirmed && !f.verifierDied).forEach((f) => buckets.add(f.id));
  return raw.every((f) => buckets.has(f.id));   // nothing silently lost
})() ? 'PASS' : 'FAIL'));
// #186 round 4: the verdict must not misreport WHY it blocked.
out.push('label-pass '     + (outcomeLabel(true, 0, 0).indexOf('PASS') === 0 ? 'PASS' : 'FAIL'));
out.push('label-mustfix '  + (outcomeLabel(false, 2, 0).indexOf('2 confirmed MUST_FIX') !== -1 ? 'PASS' : 'FAIL'));
out.push('label-deferred ' + (outcomeLabel(false, 0, 3).indexOf('3 MUST_FIX') !== -1 ? 'PASS' : 'FAIL'));
out.push('label-neither '  + ((() => { const l = outcomeLabel(false, 0, 0); return l.indexOf('BLOCK') === 0 && l.indexOf('0 MUST_FIX') === -1 })() ? 'PASS' : 'FAIL'));
out.push('dvmf-none '   + (deadVerifierMustFix([{ severity: 'MUST_FIX', confirmed: true }]).length === 0 ? 'PASS' : 'FAIL'));
out.push('certify-deadverifier ' + (certifyPass(0, 0, 0, 1) === false ? 'PASS' : 'FAIL'));
out.push('certify-unadj-omitted '   + ((() => { try { certifyPass(0, 0, 0); return false } catch (e) { return /unadjudicatedMustFixCount/.test(e.message) } })() ? 'PASS' : 'FAIL'));
// END-TO-END through the REAL verify pipeline: a healthy reviewer surfaces a real
// MUST_FIX, its skeptic dies, nothing else is wrong. Must NOT be PASS.
out.push('verifier-pipeline ' + ((() => {
  const finding = { severity: 'MUST_FIX', dim: 'security', issue: 'real blocker' };
  const all = [verifierResult(finding, null)];
  const confirmed = all.filter((f) => f.confirmed);
  const mustFix = confirmed.filter((f) => f.severity === 'MUST_FIX');
  const dv = deadVerifierMustFix(all);
  return mustFix.length === 0 && dv.length === 1 && certifyPass(mustFix.length, 0, 0, dv.length) === false;
})() ? 'PASS' : 'FAIL'));
// ---- #389: a verifier that RAN but reached no adjudication is not a refutation --
// LC-13 closed the dead LANE; #186 closed the dead VERIFIER. Both keyed on the
// MECHANISM. The mechanism they missed is the one the verify prompt itself hands
// the verifier: "confirmed=false when refuted OR unverifiable". Found downstream
// from liquid-acre-wallet, reproduced against the shipped pure region: an
// UNVERIFIABLE MUST_FIX escaped all four counters and certified PASS.
// These cases FAIL against the pre-fix region and pass after (mutation-proven);
// the four controls below pass on BOTH sides, so they discriminate.
const u389 = (verdicts) => {
  const all = verdicts.map(([f, v]) => verifierResult(f, v));
  const mustFix = all.filter((f) => f.confirmed).filter((f) => f.severity === 'MUST_FIX');
  return certifyPass(mustFix.length, 0, 0, unadjudicatedMustFix(all).length);
};
const MF389 = { severity: 'MUST_FIX', dim: 'security', file: 'x.ts', issue: 'blocker' };
// CONTROLS — unchanged behaviour; if any of these flips, the cases below prove nothing.
out.push('u389-ctl-confirmed ' + (u389([[MF389, { confirmed: true, outcome: 'confirmed', reason: 'holds' }]]) === false ? 'PASS' : 'FAIL'));
out.push('u389-ctl-dead '      + (u389([[MF389, null]]) === false ? 'PASS' : 'FAIL'));
out.push('u389-ctl-refuted '   + (u389([[MF389, { confirmed: false, outcome: 'refuted', reason: 'misreads the code' }]]) === true ? 'PASS' : 'FAIL'));
// THE DEFECT — every route to "no adjudication" blocks, including ones not yet invented.
out.push('u389-explicit '      + (u389([[MF389, { confirmed: false, outcome: 'unverifiable', reason: 'UNVERIFIABLE: no access' }]]) === false ? 'PASS' : 'FAIL'));
out.push('u389-legacy-prefix ' + (u389([[MF389, { confirmed: false, reason: 'UNVERIFIABLE: could not reach the path' }]]) === false ? 'PASS' : 'FAIL'));
out.push('u389-legacy-prose '  + (u389([[MF389, { confirmed: false, reason: 'I could not verify this without running it' }]]) === false ? 'PASS' : 'FAIL'));
out.push('u389-empty-reason '  + (u389([[MF389, { confirmed: false, reason: '' }]]) === false ? 'PASS' : 'FAIL'));
out.push('u389-no-reason '     + (u389([[MF389, { confirmed: false }]]) === false ? 'PASS' : 'FAIL'));
// BACK-COMPAT: an older runtime that omits `outcome` but genuinely refutes still passes.
// Absence is compatible, a present-but-negative outcome is not — the integration-mode.sh asymmetry.
out.push('u389-legacy-refute ' + (u389([[MF389, { confirmed: false, reason: 'the guard above already handles it' }]]) === true ? 'PASS' : 'FAIL'));
// Surfacing and BLOCKING stay different questions, exactly as for a dead verifier.
out.push('u389-note-reported ' + ((() => {
  const all = [verifierResult({ severity: 'NOTE', dim: 'a' }, { confirmed: false, outcome: 'unverifiable', reason: 'UNVERIFIABLE: x' })];
  return unadjudicatedFindings(all).length === 1 && unadjudicatedMustFix(all).length === 0;
})() ? 'PASS' : 'FAIL'));
// and it must NOT be presented as refuted — the #186 presentation bug, one route down.
out.push('u389-not-refuted '   + ((() => {
  const r = verifierResult(MF389, { confirmed: false, outcome: 'unverifiable', reason: 'UNVERIFIABLE: x' });
  return r.adjudicated === false;
})() ? 'PASS' : 'FAIL'));
// the dead verifier is now a MEMBER of the unadjudicated set, not a parallel bucket.
out.push('u389-dead-subsumed ' + ((() => {
  const all = [verifierResult(MF389, null)];
  return unadjudicatedMustFix(all).length === 1 && deadVerifierMustFix(all).length === 1;
})() ? 'PASS' : 'FAIL'));
// #389 round 2: an EMPTY verify slot must not delete the finding. Mirrors the
// positional recovery in the async body — results[i] belongs to toVerify[i], so a
// null slot is rebuilt as an unadjudicated finding instead of disappearing.
// The OLD shape (filter(Boolean)) is asserted to be the failing one, so this case
// discriminates rather than merely passing.
out.push('u389-null-slot ' + ((() => {
  const toVerify = [MF389, { severity: 'NOTE', dim: 'b', issue: 'n' }];
  const results  = [null, verifierResult({ severity: 'NOTE', dim: 'b' }, { confirmed: false, outcome: 'refuted', reason: 'no' })];
  const reconciled = toVerify.map((f, i) => results[i] || verifierResult(f, null));
  const mustFix = reconciled.filter((f) => f.confirmed).filter((f) => f.severity === 'MUST_FIX');
  const blocked = certifyPass(mustFix.length, 0, 0, unadjudicatedMustFix(reconciled).length) === false;
  // and the old shape would have passed, which is what made it a fail-open
  const oldAll = results.filter(Boolean);
  const oldPass = certifyPass(0, 0, 0, unadjudicatedMustFix(oldAll).length) === true;
  return reconciled.length === 2 && blocked && oldPass;
})() ? 'PASS' : 'FAIL'));
// DEFAULT AGENT CEILING (2026-08-20). maxAgents was optional, so an omitted
// ceiling meant "verify every finding" — an unbounded fleet by default. Field
// case: 8 then 30 agents, 762k generated tokens, no ceiling requested. An
// omitted ceiling now resolves to the default and says so; only a positive
// integer counts as an explicit request.
out.push('ceil-default '   + (resolveCeiling(undefined).ceiling === DEFAULT_MAX_AGENTS && resolveCeiling(undefined).explicit === false ? 'PASS' : 'FAIL'));
out.push('ceil-explicit '  + (resolveCeiling(30).ceiling === 30 && resolveCeiling(30).explicit === true ? 'PASS' : 'FAIL'));
out.push('ceil-zero '      + (resolveCeiling(0).ceiling === DEFAULT_MAX_AGENTS && resolveCeiling(0).explicit === false ? 'PASS' : 'FAIL'));
out.push('ceil-negative '  + (resolveCeiling(-5).ceiling === DEFAULT_MAX_AGENTS ? 'PASS' : 'FAIL'));
out.push('ceil-nonint '    + (resolveCeiling(4.5).ceiling === DEFAULT_MAX_AGENTS ? 'PASS' : 'FAIL'));
out.push('ceil-string '    + (resolveCeiling('30').ceiling === DEFAULT_MAX_AGENTS ? 'PASS' : 'FAIL'));
// the default must actually BOUND a run: 40 findings + overhead 4 under the
// default must defer, not verify all 40 (the shape the field case produced).
out.push('ceil-bounds ' + ((() => {
  const many = Array.from({ length: 40 }, (_, i) => F('NOTE', 'n' + i));
  const p = planVerification(many, resolveCeiling(undefined).ceiling, 4);
  return p.toVerify.length === DEFAULT_MAX_AGENTS - 4 && p.deferred.length === 40 - (DEFAULT_MAX_AGENTS - 4);
})() ? 'PASS' : 'FAIL'));
console.log(out.join('\n'));
VPEOF
  VP_BEH=$("$RA04_NODE" "$VP_SLICE" 2>&1)
  for _case in global-order cross-lane no-cap-all budget deferred-rem below-floor at-floor stable overhead collect-all collect-dead certify-clean certify-confirmed certify-deferred certify-deadlane certify-deadmany certify-omitted certify-nonnum lane-dead lane-undef lane-empty lane-tags lane-crossnull lane-pipeline dead-none dead-one dead-all vr-dead vr-undef vr-confirmed vr-refuted vr-keeps-sev dvmf-counts dv-all-sev dv-nothing-lost label-pass label-mustfix label-deferred label-neither dvmf-none certify-deadverifier certify-unadj-omitted verifier-pipeline u389-ctl-confirmed u389-ctl-dead u389-ctl-refuted u389-explicit u389-legacy-prefix u389-legacy-prose u389-empty-reason u389-no-reason u389-legacy-refute u389-note-reported u389-not-refuted u389-dead-subsumed u389-null-slot ceil-default ceil-explicit ceil-zero ceil-negative ceil-nonint ceil-string ceil-bounds; do
    if printf '%s\n' "$VP_BEH" | grep -q "^$_case PASS"; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #133 verify-plan case $_case: $VP_BEH"; fi
  done
else
  echo "note: no node interpreter — #133 verify-plan behavioral slice (B) skipped"
fi

# ---- codex-review.js CODEX-FILTER (#133 §3): the per-PR codex filter machinery ----
CODEX_EMITTER="$HOOKS_DIR/../workflows/codex-review.js"
# (A) the node-sliceable pure region markers exist.
if grep -q 'CODEX-FILTER-PURE-START' "$CODEX_EMITTER" && grep -q 'CODEX-FILTER-PURE-END' "$CODEX_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] #133 §3: CODEX-FILTER-PURE region markers missing"; fi
# (B) behavioral slice — node-gated, mirrors the VERIFY-PLAN (B) technique.
if [ -n "$RA04_NODE" ]; then
  CF_SLICE="$TMP/codex-filter-slice.cjs"
  awk '/CODEX-FILTER-PURE-START/{f=1;next} /CODEX-FILTER-PURE-END/{f=0} f' "$CODEX_EMITTER" > "$CF_SLICE"
  cat >> "$CF_SLICE" <<'CFEOF'

const F = (severity, tag) => ({ severity, file: tag || severity, issue: 'i' });
const sev = (p) => p.toVerify.map(f => f.severity).join(',');
const out = [];
// ONLY Critical/High are gating; Medium/Low are dropped from the filter entirely.
const mix = [F('MEDIUM'), F('HIGH','h1'), F('LOW'), F('CRITICAL','c1'), F('HIGH','h2')];
out.push('gating-only ' + (planCodexFilter(mix, 4).toVerify.length === 3 ? 'PASS' : 'FAIL'));
// most-severe first: CRITICAL before HIGH (stable within a severity by input index).
out.push('order '       + (sev(planCodexFilter(mix, 4)) === 'CRITICAL,HIGH,HIGH' ? 'PASS' : 'FAIL'));
out.push('order-files ' + (planCodexFilter(mix, 4).toVerify.map(f=>f.file).join(',') === 'c1,h1,h2' ? 'PASS' : 'FAIL'));
// cap honored + remainder DEFERRED, never dropped (1 verified + 2 deferred = 3 gating).
out.push('cap '         + (planCodexFilter(mix, 1).toVerify.length === 1 && planCodexFilter(mix, 1).deferred.length === 2 ? 'PASS' : 'FAIL'));
// no cap (undefined OR 0) → verify every gating finding.
out.push('no-cap '      + (planCodexFilter(mix, undefined).toVerify.length === 3 && planCodexFilter(mix, 0).toVerify.length === 3 ? 'PASS' : 'FAIL'));
// codexClean: only when codex ran, zero verified crit/high, AND nothing gating deferred.
out.push('clean-yes '      + (codexClean(true, 0, 0, 0) === true  ? 'PASS' : 'FAIL'));
out.push('clean-notran '   + (codexClean(false, 0, 0, 0) === false ? 'PASS' : 'FAIL'));
out.push('clean-crit '     + (codexClean(true, 1, 0, 0) === false ? 'PASS' : 'FAIL'));
out.push('clean-high '     + (codexClean(true, 0, 1, 0) === false ? 'PASS' : 'FAIL'));
// an unverified gating finding deferred past the cap cannot certify clean (fail-closed).
out.push('clean-deferred ' + (codexClean(true, 0, 0, 1) === false ? 'PASS' : 'FAIL'));
// choosePostureKey (#133 §3-review NOTE): posture from the STRICTER of derived-vs-passed
// route — a mislabel can only ESCALATE the posture, never soften it.
out.push('posture-derived-sec '      + (choosePostureKey('AUTH/SECURITY', true, 'STANDARD FEATURE') === 'security' ? 'PASS' : 'FAIL'));
out.push('posture-passed-sec '       + (choosePostureKey(null, null, 'AUTH/SECURITY') === 'security' ? 'PASS' : 'FAIL'));
out.push('posture-money-flag '       + (choosePostureKey('STANDARD FEATURE', true, 'STANDARD FEATURE') === 'money' ? 'PASS' : 'FAIL'));
out.push('posture-money-passed '     + (choosePostureKey(null, null, 'payment') === 'money' ? 'PASS' : 'FAIL'));
out.push('posture-migration '        + (choosePostureKey('SCHEMA/MIGRATION', false, 'STANDARD FEATURE') === 'migration' ? 'PASS' : 'FAIL'));
out.push('posture-plain '            + (choosePostureKey('STANDARD FEATURE', false, 'STANDARD FEATURE') === 'plain' ? 'PASS' : 'FAIL'));
out.push('posture-passed-escalates ' + (choosePostureKey('STANDARD FEATURE', false, 'AUTH/SECURITY') === 'security' ? 'PASS' : 'FAIL'));
out.push('posture-text-keys '        + (typeof POSTURE_TEXT.security === 'string' && typeof POSTURE_TEXT.plain === 'string' ? 'PASS' : 'FAIL'));
// codexEffortFor (#521, LCX 1.8b): the high-risk postures get xhigh, a derived plain
// route gets high, and a route that could NOT be derived never gets the cheap depth.
out.push('effort-security '  + (codexEffortFor('security', true) === 'xhigh' ? 'PASS' : 'FAIL'));
out.push('effort-money '     + (codexEffortFor('money', true) === 'xhigh' ? 'PASS' : 'FAIL'));
out.push('effort-migration ' + (codexEffortFor('migration', true) === 'xhigh' ? 'PASS' : 'FAIL'));
out.push('effort-plain '     + (codexEffortFor('plain', true) === 'high' ? 'PASS' : 'FAIL'));
out.push('effort-underived ' + (codexEffortFor('plain', false) === 'xhigh' && codexEffortFor('plain', undefined) === 'xhigh' ? 'PASS' : 'FAIL'));
// end to end through the posture: an AUTH diff mislabelled STANDARD still runs at xhigh.
out.push('effort-auth-diff ' + (codexEffortFor(choosePostureKey('AUTH/SECURITY', true, 'STANDARD FEATURE'), true) === 'xhigh' ? 'PASS' : 'FAIL'));
// secVerdictOutcome (1.5, #654): ONLY "REFUTED: <why>" with confirmed:false clears a
// security finding; every other outcome is unadjudicated and stays gating.
const so = secVerdictOutcome;
out.push('sec-refuted '      + (so({ confirmed: false, reason: 'REFUTED: the check is at line 9', severity: 'NONE' }) === 'refuted' && so({ confirmed: false, reason: 'REFUTED: a Medium', severity: 'medium' }) === 'refuted' ? 'PASS' : 'FAIL'));
// codex r4 on #660: a refutation that calls the finding a Critical or High is a
// confirmation at that severity, and one naming no severity clears nothing.
out.push('sec-refuted-high ' + (so({ confirmed: false, reason: 'REFUTED: really a High', severity: 'HIGH' }) === 'confirmed' && so({ confirmed: false, reason: 'REFUTED: x', severity: 'CRITICAL' }) === 'confirmed' ? 'PASS' : 'FAIL'));
out.push('sec-refuted-nosev ' + (so({ confirmed: false, reason: 'REFUTED: x' }) === 'unadjudicated' && so({ confirmed: false, reason: 'REFUTED: x', severity: 'minor' }) === 'unadjudicated' ? 'PASS' : 'FAIL'));
out.push('sec-confirmed '    + (so({ confirmed: true, reason: 'real' }) === 'confirmed' ? 'PASS' : 'FAIL'));
out.push('sec-died '         + (so(null) === 'unadjudicated' && so(undefined) === 'unadjudicated' ? 'PASS' : 'FAIL'));
out.push('sec-timeout '      + (so({ confirmed: false, reason: 'timed out after 15 minutes' }) === 'unadjudicated' ? 'PASS' : 'FAIL'));
out.push('sec-noinspect '    + (so({ confirmed: false, reason: 'could not inspect the file' }) === 'unadjudicated' ? 'PASS' : 'FAIL'));
out.push('sec-empty '        + (so({ confirmed: false, reason: '' }) === 'unadjudicated' && so({ confirmed: false }) === 'unadjudicated' && so({ confirmed: false, reason: 'REFUTED:   ' }) === 'unadjudicated' ? 'PASS' : 'FAIL'));
out.push('sec-unverifiable ' + (so({ confirmed: false, reason: 'UNVERIFIABLE: no access' }) === 'unadjudicated' ? 'PASS' : 'FAIL'));
out.push('sec-nonbool '      + (so({ confirmed: 'false', reason: 'REFUTED: x' }) === 'unadjudicated' ? 'PASS' : 'FAIL'));
out.push('sec-timeout-arg '  + (securityTimeoutFor(undefined) === 15 && securityTimeoutFor(30) === 30 && securityTimeoutFor(0) === 15 ? 'PASS' : 'FAIL'));
console.log(out.join('\n'));
CFEOF
  CF_BEH=$("$RA04_NODE" "$CF_SLICE" 2>&1)
  for _case in gating-only order order-files cap no-cap clean-yes clean-notran clean-crit clean-high clean-deferred \
               posture-derived-sec posture-passed-sec posture-money-flag posture-money-passed posture-migration posture-plain posture-passed-escalates posture-text-keys \
               effort-security effort-money effort-migration effort-plain effort-underived effort-auth-diff \
               sec-refuted sec-refuted-high sec-refuted-nosev sec-confirmed sec-died sec-timeout sec-noinspect sec-empty sec-unverifiable sec-nonbool sec-timeout-arg; do
    if printf '%s\n' "$CF_BEH" | grep -q "^$_case PASS"; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] #133 §3 codex-filter case $_case: $CF_BEH"; fi
  done
else
  echo "note: no node interpreter — #133 §3 codex-filter behavioral slice (B) skipped"
fi
# (C) producer/consumer contract: the gate's codex-branch parser and codex-review.js's
# emitter must not drift. Every field the gate parses from the CODEX-VERDICT block is
# emitted by the workflow as a `field:` line AND parsed by the gate via `^[[:space:]]*field:`.
cx_contract=1; cx_why=""
grep -q 'CODEX-VERDICT' "$GATE_SRC"      || { cx_contract=0; cx_why="gate lost CODEX-VERDICT marker"; }
grep -q 'CODEX-VERDICT' "$CODEX_EMITTER" || { cx_contract=0; cx_why="emitter lost CODEX-VERDICT marker"; }
for _f in codex critical high effort targetSHA verdict; do
  grep -Eq "\^\[\[:space:\]\]\*${_f}:" "$GATE_SRC" || { cx_contract=0; cx_why="gate no longer parses ${_f}:"; }
  grep -Eq "\`${_f}: " "$CODEX_EMITTER"            || { cx_contract=0; cx_why="emitter no longer emits ${_f}:"; }
done
if [ "$cx_contract" = 1 ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] CODEX-VERDICT emitter/parser contract drift: $cx_why"; fi
# (C2) #521: the effort codex runs at is the DERIVED one, interpolated into the
# command line, never a literal; and the run counts only when the lane echoes it.
if grep -Fq "model_reasoning_effort=\"\${effort}\"" "$CODEX_EMITTER" \
   && grep -Fq "const effort = sec ? CX_SECURITY_EFFORT : EFFORT" "$CODEX_EMITTER" \
   && ! grep -Eq "model_reasoning_effort=\"(minimal|low|medium|high|xhigh|max)\"" "$CODEX_EMITTER" \
   && grep -q '^const EFFORT = codexEffortFor(postureKey' "$CODEX_EMITTER" \
   && grep -Fq 'r.effort !== effort' "$CODEX_EMITTER" \
   && grep -Fq '!(derivedRD && derivedRD.unresolved)' "$CODEX_EMITTER" \
   && grep -Fq 'unresolved: parsed.unresolved === true' "$CODEX_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] #521: codex effort not derived (codexEffortFor), not interpolated, a literal effort survives, or the lane's echoed effort is not checked"; fi

# (D) CODEX-ROUTE-GLUE (#133 §3-review NOTE resolution): codex's posture is DERIVED
# from the diff via route-from-diff.sh, not the caller's self-reported label — so a
# mislabel can only ESCALATE the posture, never soften it (the RA-01 principle).
# (D1) region markers exist.
if grep -q 'CODEX-ROUTE-GLUE-PURE-START' "$CODEX_EMITTER" && grep -q 'CODEX-ROUTE-GLUE-PURE-END' "$CODEX_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] #133 §3: CODEX-ROUTE-GLUE-PURE region markers missing"; fi
# (D2) wiring contract: posture must flow through choosePostureKey over the DERIVED
# route, NOT a bare label regex (the exact NOTE — /AUTH|SECURITY/i.test(route) directly).
# A 1.9 fix-only check (#420) derives the route over the WHOLE PR (FIX.whole,
# built from the same target's tip), never over the fix commits alone.
if grep -q 'choosePostureKey(derivedRoute' "$CODEX_EMITTER" && grep -Eq 'routeFromDiff\((FIX \? FIX\.whole : )?target(, [A-Za-z]+)?\)' "$CODEX_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] posture not wired through choosePostureKey over the diff-derived route (route-from-diff)"; fi
# (D3) behavioral end-to-end: slice the glue, point $RFD_SCRIPT at a fake route-from-diff,
# and drive the range arm (exercises target.slice(6) + the {route,codex} JSON extraction)
# — the #119 lesson that an I/O seam pinned only by source-grep can hide a real bug.
if [ -n "$RA04_NODE" ]; then
  RG_SLICE="$TMP/codex-route-glue-slice.cjs"
  # #264: this glue consumes the PARSED target, so its slice carries the parse
  # region — same dependency the review-adversarial glue slice has.
  awk '/TARGET-PARSE-PURE-START/{f=1;next} /TARGET-PARSE-PURE-END/{f=0} f' "$CODEX_EMITTER" > "$RG_SLICE"
  # The glue reads reviewRangeOf, so the args region rides along: ONE range
  # normalization for the review diff AND the posture diff.
  awk '/CODEX-ARGS-PURE-START/{f=1;next} /CODEX-ARGS-PURE-END/{f=0} f' "$CODEX_EMITTER" >> "$RG_SLICE"
  awk '/CODEX-ROUTE-GLUE-PURE-START/{f=1;next} /CODEX-ROUTE-GLUE-PURE-END/{f=0} f' "$CODEX_EMITTER" >> "$RG_SLICE"
  FAKE_RFD="$TMP/fake-route-from-diff.sh"
  cat > "$FAKE_RFD" <<'FAKEEOF'
#!/bin/bash
# Record the range it was handed, so the bare-rev arm can assert the posture diff
# is the REVIEW's range (<rev>..HEAD), not <rev> against the working tree.
[ -n "${RFD_ARGLOG:-}" ] && printf '%s\n' "$1" >> "$RFD_ARGLOG"
echo '{"route":"AUTH/SECURITY","requires":{"rigor":"full","codex":true},"matched":["api/pay"]}'
FAKEEOF
  chmod +x "$FAKE_RFD"
  cat >> "$RG_SLICE" <<'RGEOF'

const r = routeFromDiff('range:origin/main..HEAD');
console.log('glue-range ' + (r && r.route === 'AUTH/SECURITY' && r.codex === true ? 'PASS' : 'FAIL'));
routeFromDiff('range:abc123');
RGEOF
  RG_ARGLOG="$TMP/codex-rfd-args.log"; : > "$RG_ARGLOG"
  RG_BEH=$(RFD_ARGLOG="$RG_ARGLOG" RFD_SCRIPT="$FAKE_RFD" "$RA04_NODE" "$RG_SLICE" 2>&1)
  if printf '%s\n' "$RG_BEH" | grep -q '^glue-range PASS'; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] #133 §3 codex-route-glue behavioral (range arm): $RG_BEH"; fi
  # ONE range normalization: the posture diff for a bare rev is the review's
  # <rev>..HEAD, and an explicit range passes through untouched.
  _rg_args=$(tr -d '\r' < "$RG_ARGLOG" | tr '\n' ' ')
  if [ "$_rg_args" = "origin/main..HEAD abc123..HEAD " ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] route glue did not diff the REVIEW's range (a bare rev must be <rev>..HEAD): got '$_rg_args'"; fi
  # (D4) the PR arm (LCX 1.8b): the route the EFFORT rides on is derived from the
  # PR's files as GitHub lists them, BOTH sides of every rename (#479), keyed on the
  # PR number, not the executor's cwd (#514). A stub gh answers the files call; it
  # must resolve first (stub-harness-must-guard-resolution, OBS-266).
  RG_GH="$TMP/codex-glue-gh"; mkdir -p "$RG_GH"
  cat > "$RG_GH/gh" <<'GHEOF'
#!/bin/bash
printf '%s\n' "$*" >> "${RG_GHLOG:?}"
case "$*" in
  --stub-probe) echo STUB-GH ;;
  *'pulls/77/files'*) printf 'docs/moved.md\nsrc/auth/session.ts\n' ;;
  *'pulls/78/files'*) : ;;
  *) exit 1 ;;
esac
GHEOF
  chmod +x "$RG_GH/gh"
  cat > "$TMP/fake-rfd-stdin.sh" <<'FAKEEOF'
#!/bin/bash
[ "$1" = --stdin ] && cat >> "${RFD_STDINLOG:?}"
echo '{"route":"AUTH/SECURITY","requires":{"rigor":"full","codex":true}}'
FAKEEOF
  chmod +x "$TMP/fake-rfd-stdin.sh"
  RG_PR_SLICE="$TMP/codex-route-glue-pr.cjs"
  awk '/TARGET-PARSE-PURE-START/{f=1;next} /TARGET-PARSE-PURE-END/{f=0} f' "$CODEX_EMITTER" > "$RG_PR_SLICE"
  awk '/CODEX-ARGS-PURE-START/{f=1;next} /CODEX-ARGS-PURE-END/{f=0} f' "$CODEX_EMITTER" >> "$RG_PR_SLICE"
  awk '/CODEX-ROUTE-GLUE-PURE-START/{f=1;next} /CODEX-ROUTE-GLUE-PURE-END/{f=0} f' "$CODEX_EMITTER" >> "$RG_PR_SLICE"
  cat >> "$RG_PR_SLICE" <<'RGEOF'

const r = routeFromDiff('pr:77');
console.log('glue-pr ' + (r && r.route === 'AUTH/SECURITY' ? 'PASS' : 'FAIL'));
let threw = false; try { routeFromDiff('pr:78') } catch (_) { threw = true }
console.log('glue-pr-empty ' + (threw ? 'PASS' : 'FAIL'));
RGEOF
  RG_GHLOG="$TMP/codex-glue-gh.log"; : > "$RG_GHLOG"; RG_STDIN="$TMP/codex-glue-stdin.log"; : > "$RG_STDIN"
  # NODE resolves gh itself (execFileSync), not bash, so a probe asks node which
  # gh answers. On Windows node cannot exec a shebang stub and would reach the
  # REAL gh.exe, so there the case is skipped, loudly; on Linux (CI) a miss FAILs.
  printf '%s\n' "try { process.stdout.write(require('child_process').execFileSync('gh', ['--stub-probe'], { encoding: 'utf8' })) } catch (e) {}" > "$TMP/codex-glue-probe.cjs"
  _rg_probe=$(PATH="$RG_GH:$PATH" RG_GHLOG="$RG_GHLOG" "$RA04_NODE" "$TMP/codex-glue-probe.cjs" 2>/dev/null | tr -d '\r\n')
  if [ "$(PATH="$RG_GH:$PATH" command -v gh)" != "$RG_GH/gh" ] || [ "$_rg_probe" != STUB-GH ]; then
    case $(uname -s) in
      Linux) FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] (D4) the stub gh does not resolve first for bash AND node — refusing to run the PR arm against a real gh" ;;
      *) echo "note: (D4) codex-review PR-arm case skipped — node on $(uname -s) cannot exec the stub gh, and must not reach the real one (it runs in Linux CI)" ;;
    esac
  else
    RG_PR_BEH=$(PATH="$RG_GH:$PATH" RG_GHLOG="$RG_GHLOG" RFD_STDINLOG="$RG_STDIN" RFD_SCRIPT="$TMP/fake-rfd-stdin.sh" "$RA04_NODE" "$RG_PR_SLICE" 2>&1)
    _pr_in=$(tr -d '\r' < "$RG_STDIN" | tr '\n' ' ')
    if printf '%s\n' "$RG_PR_BEH" | grep -q '^glue-pr PASS' && [ "$_pr_in" = "docs/moved.md src/auth/session.ts " ] \
       && grep -q 'previous_filename' "$RG_GHLOG" && ! grep -q 'pr diff' "$RG_GHLOG"; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] (D4) PR arm did not route the PR's files incl. rename sources via the REST list: beh='$RG_PR_BEH' stdin='$_pr_in' gh='$(tr '\n' '|' < "$RG_GHLOG")'"; fi
    if printf '%s\n' "$RG_PR_BEH" | grep -q '^glue-pr-empty PASS'; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] (D4) an EMPTY file list must throw (an underivable route -> the high-risk effort), not route nothing: $RG_PR_BEH"; fi
  fi
else
  echo "note: no node interpreter — #133 §3 codex-route-glue behavioral slice skipped"
fi

# (E) CODEX-ARGS (liquid-acre-wallet #1167/#1204/#1196): targetSHA names the
# RANGE's right endpoint, not the session's HEAD; the args key set is strict,
# fails loud with the whole contract, and ADMITS `rigor` (no effect).
if grep -q 'CODEX-ARGS-PURE-START' "$CODEX_EMITTER" && grep -q 'CODEX-ARGS-PURE-END' "$CODEX_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] CODEX-ARGS-PURE region markers missing"; fi
# Wiring: a pure region nobody calls covers nothing (#169). The body must take its
# opts and its sha command FROM the region, and no HEAD-literal sha may survive.
if grep -q '^const { opts, notes: argNotes } = normalizeCodexArgs(args)' "$CODEX_EMITTER" \
   && grep -q '^const shaCmd = shaCmdFor(TGT)' "$CODEX_EMITTER"    && grep -q '^let diffCmd = diffCmdFor(TGT, SWEEP)' "$CODEX_EMITTER" \
   && ! grep -q "'git rev-parse HEAD'" "$CODEX_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] args/sha/diff not wired through normalizeCodexArgs + shaCmdFor + diffCmdFor (or a HEAD-literal sha survives)"; fi
# 1.10 (#706): fixOnlyArgs only after a full round in which codex RAN, carrying the
# round's base; the findings digest over exactly the text the fix-only check is shown.
if grep -q '^  fixOnlyArgs: (FIX || ran !== true || !headSHA) ? null : Object.assign($' "$CODEX_EMITTER" \
   && grep -q "^    FIX_BASE ? { base: FIX_BASE } : {},$" "$CODEX_EMITTER" \
   && grep -q "^    PRIOR_NEXT.length ? { priorRefuted: PRIOR_NEXT } : {}),$" "$CODEX_EMITTER" \
   && grep -q '^const FINDINGS_DIGEST = cxFindingsDigest(cxShownFindings(FIX ? FIX.findings : FIX_ONLY_FINDINGS))$' "$CODEX_EMITTER" \
   && grep -q "file: cxPromptSafe(f.file), issue: cxPromptSafe(f.issue)" "$CODEX_EMITTER" \
   && grep -q 'cxPromptSafe(f.file)}: ${cxPromptSafe(f.issue)}' "$CODEX_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] (#706, #894) fixOnlyArgs must be null unless codex ran and carry base and the round's refutations; the digest must cover the shown (cxPromptSafe) finding text"; fi
if [ -n "$RA04_NODE" ]; then
  CA_SLICE="$TMP/codex-args-slice.cjs"
  awk '/TARGET-PARSE-PURE-START/{f=1;next} /TARGET-PARSE-PURE-END/{f=0} f' "$CODEX_EMITTER" > "$CA_SLICE"
  awk '/CODEX-ARGS-PURE-START/{f=1;next} /CODEX-ARGS-PURE-END/{f=0} f' "$CODEX_EMITTER" >> "$CA_SLICE"
  cat >> "$CA_SLICE" <<'CAEOF'

const sha = (t) => shaCmdFor(parseTarget(t));
const err = (a) => { try { normalizeCodexArgs(a); return '' } catch (e) { return e.message } };
const out = [];
out.push('sha-range '      + (sha('range:origin/main..abc123') === 'git rev-parse --verify abc123^{commit}' ? 'PASS' : 'FAIL'));
out.push('sha-range-nohead ' + (!/HEAD/.test(sha('range:origin/main..abc123')) ? 'PASS' : 'FAIL'));
out.push('sha-triple '     + (sha('range:A...B') === 'git rev-parse --verify B^{commit}' ? 'PASS' : 'FAIL'));
out.push('sha-bare '       + (sha('range:abc123') === 'git rev-parse --verify HEAD^{commit}' ? 'PASS' : 'FAIL'));
out.push('sha-pr '         + (sha('pr:42') === 'gh pr view 42 --json headRefOid -q .headRefOid' ? 'PASS' : 'FAIL'));
// The diff must be the diff OF the stamped commit: a bare rev diffs against the
// WORKING TREE, so it is pinned to <rev>..HEAD (the endpoint sha-bare stamps).
const dif = (t) => diffCmdFor(parseTarget(t));
// 1.8 (#664 r5): every local diff carries the strict carry's hardening flags.
const HARD = '--text --no-renames --no-color --no-textconv --no-ext-diff --ignore-submodules=none --submodule=short';
out.push('diff-bare '      + (dif('range:abc123') === 'git diff ' + HARD + ' abc123..HEAD' ? 'PASS' : 'FAIL'));
out.push('diff-range '     + (dif('range:origin/main..abc123') === 'git diff ' + HARD + ' origin/main..abc123' && dif('range:A...B') === 'git diff ' + HARD + ' A...B' ? 'PASS' : 'FAIL'));
// 2.0 (#690): a pr diff comes from GIT, base...head, hardened; never `gh pr diff` (406 past 20k lines).
out.push('diff-pr '        + ((d => d.includes('gh pr view 42 --json baseRefOid,headRefOid') && d.includes('refs/pull/42/head') && d.includes('diff ' + CX_GIT_DIFF_FLAGS + ' "$b...$h"') && !/gh pr diff/.test(d))(dif('pr:42')) ? 'PASS' : 'FAIL'));
// codex r7 on #689: the REVIEW diff (main + security pass) must carry a renamed
// file's content. 1.8 appended it to GitHub's bare diff; 2.0's git diff carries
// it itself, because its flags are DIFF_HARD's (--no-renames) plus three.
const dpr = dif('pr:42');
out.push('diff-pr-renames ' + (CX_GIT_DIFF_FLAGS.startsWith(HARD + ' ') && dpr.includes(pinnedDiffCmd('"$b...$h"')) && !/gh pr diff/.test(dpr) ? 'PASS' : 'FAIL'));
// 1.10 (#707): no xargs anywhere in the PR-mode commands: a gate that counts it as
// an interpreter refuses a command naming gh beside one.
out.push('pr-no-xargs '    + (!/xargs/.test(dpr) && !/xargs/.test(acCmdFor(parseTarget('pr:42'))) ? 'PASS' : 'FAIL'));
// rigor: accepted, carried, and REPORTED as no-effect — never an error.
const r = (() => { try { return normalizeCodexArgs({ target: 'pr:7', rigor: 'full' }) } catch (e) { return null } })();
out.push('rigor-ok '       + (r && r.opts.rigor === 'full' && r.notes.length === 1 && /rigor=full accepted; no effect, the review depth is derived from the diff/.test(r.notes[0]) ? 'PASS' : 'FAIL'));
out.push('rigor-json '     + (err('{"rigor":"standard","maxVerifiers":2}') === '' ? 'PASS' : 'FAIL'));
// Controls that must differ from a throw-everything stub.
out.push('empty-ok '       + (err(undefined) === '' && err('') === '' && err({}) === '' ? 'PASS' : 'FAIL'));
out.push('no-rigor-no-note ' + (normalizeCodexArgs({ target: 'pr:7' }).notes.length === 0 ? 'PASS' : 'FAIL'));
// Unknown key: throws WITH the whole contract.
const u = err({ target: 'pr:7', foo: 1 });
out.push('unknown-throws ' + (/unknown arg\(s\): foo/.test(u) && /maxVerifiers/.test(u) && /rigor/.test(u) && /runDate/.test(u) ? 'PASS' : 'FAIL'));
// Near misses: case and a transposition.
out.push('near-Rigor '     + (/unknown arg\(s\): Rigor/.test(err({ Rigor: 'full' })) && /did you mean `rigor`/.test(err({ Rigor: 'full' })) ? 'PASS' : 'FAIL'));
out.push('near-maxVerfiers ' + (/unknown arg\(s\): maxVerfiers/.test(err({ maxVerfiers: 2 })) ? 'PASS' : 'FAIL'));
// Present-but-unusable values: refuse, don't default.
out.push('bad-json '       + (/not JSON/.test(err('{target: pr:7')) ? 'PASS' : 'FAIL'));
out.push('empty-target '   + (/target must be a non-empty string/.test(err({ target: '' })) ? 'PASS' : 'FAIL'));
out.push('mv-string '      + (/maxVerifiers must be an integer/.test(err({ maxVerifiers: '4' })) ? 'PASS' : 'FAIL'));
out.push('mv-bool '        + (/maxVerifiers must be an integer/.test(err({ maxVerifiers: true })) ? 'PASS' : 'FAIL'));
out.push('rigor-bad '      + (/rigor must be one of none \| light \| standard \| full/.test(err({ rigor: 'lite' })) ? 'PASS' : 'FAIL'));
out.push('rigor-none '     + (err({ rigor: 'none' }) === '' ? 'PASS' : 'FAIL'));
out.push('date-bad '       + (/runDate must be YYYY-MM-DD/.test(err({ runDate: 'tomorrow' })) && /runDate/.test(err({ runDate: '2026-13-01' })) ? 'PASS' : 'FAIL'));
out.push('date-nonexistent ' + (/runDate must be YYYY-MM-DD/.test(err({ runDate: '2026-02-31' })) && /runDate/.test(err({ runDate: '2026-09-31' })) ? 'PASS' : 'FAIL'));
// "null" as TEXT is a caller who wrote something; a RAW null is an argless launch.
out.push('json-null '      + (/must be an object/.test(err('null')) && /must be an object/.test(err('4')) && err(null) === '' ? 'PASS' : 'FAIL'));
// Present-undefined is PRESENT; inherited keys are not the caller's.
out.push('present-undef '  + (/target must be a non-empty string/.test(err({ target: undefined })) && /maxVerifiers must be an integer/.test(err({ maxVerifiers: undefined })) ? 'PASS' : 'FAIL'));
out.push('inherited '      + (normalizeCodexArgs(Object.create({ target: 'pr:1' })).opts.target === undefined ? 'PASS' : 'FAIL'));
// An unprintable value still yields the CONTRACT error, not a stringify TypeError.
out.push('bigint '         + (/maxVerifiers must be an integer/.test(err({ maxVerifiers: 10n })) ? 'PASS' : 'FAIL'));
out.push('review-range '   + (reviewRangeOf('abc') === 'abc..HEAD' && reviewRangeOf('A...B') === 'A...B' ? 'PASS' : 'FAIL'));
out.push('date-ok '        + (err({ runDate: '2026-09-26' }) === '' ? 'PASS' : 'FAIL'));
out.push('mv-zero '        + (/maxVerifiers must be an integer/.test(err({ maxVerifiers: 0 })) ? 'PASS' : 'FAIL'));
// A fixed-by sweep (1.6, #670): both keys or neither, whole shas, a range target,
// and the diff narrowed to #A's own files.
const SH = 'a'.repeat(40), SB = 'b'.repeat(40), SM = 'c'.repeat(40);
out.push('sweep-ok '       + (err({ target: 'range:' + SM + '^1..' + SB, sweepOf: '#204 ' + SH, fixedBy: '#551 ' + SB }) === '' ? 'PASS' : 'FAIL'));
out.push('sweep-alone '    + (/go together/.test(err({ target: 'range:' + SM + '^1..' + SB, sweepOf: '#204 ' + SH })) && /go together/.test(err({ target: 'range:' + SM + '^1..' + SB, fixedBy: '#551 ' + SB })) ? 'PASS' : 'FAIL'));
out.push('sweep-pr-target ' + (/needs target "range:/.test(err({ target: 'pr:204', sweepOf: '#204 ' + SH, fixedBy: '#551 ' + SB })) ? 'PASS' : 'FAIL'));
out.push('sweep-short-sha ' + (/sweepOf must be/.test(err({ target: 'range:' + SM + '^1..' + SB, sweepOf: '#204 aaaaaaa', fixedBy: '#551 ' + SB })) ? 'PASS' : 'FAIL'));
out.push('sweep-range '    + (/needs target "range:/.test(err({ target: 'range:m^1..main', sweepOf: '#204 ' + SH, fixedBy: '#551 ' + SB })) && /needs target/.test(err({ target: 'range:' + SM + '..main', sweepOf: '#204 ' + SH, fixedBy: '#551 ' + SB })) && dif('range:' + SM + '^1..' + SB) === 'git diff ' + HARD + ' ' + SM + '^1..' + SB && /needs target/.test(err({ target: 'range:' + SM + '^1..main', sweepOf: '#204 ' + SH, fixedBy: '#551 ' + SB })) ? 'PASS' : 'FAIL'));
out.push('array '          + (/must be an object/.test(err([])) ? 'PASS' : 'FAIL'));
// securityTimeoutMin (1.5, #654): an integer >= 1 is carried; anything else refuses.
out.push('st-ok '          + (normalizeCodexArgs({ securityTimeoutMin: 30 }).opts.securityTimeoutMin === 30 && err({ securityTimeoutMin: 1 }) === '' ? 'PASS' : 'FAIL'));
out.push('st-bad '         + (/securityTimeoutMin must be an integer/.test(err({ securityTimeoutMin: '30' })) && /securityTimeoutMin must be an integer/.test(err({ securityTimeoutMin: 0 })) ? 'PASS' : 'FAIL'));
// 1.7 (#664): the range's two sides, and the AUTH-CRITICAL command reads the
// router and tables at their merge-base, never the checkout's own.
out.push('range-sides '    + (JSON.stringify(rangeSidesOf('origin/v2...HEAD')) === '["origin/v2","HEAD"]' && JSON.stringify(rangeSidesOf('A..B')) === '["A","B"]' && JSON.stringify(rangeSidesOf('abc')) === '["abc","HEAD"]' ? 'PASS' : 'FAIL'));
const acr = acCmdFor(parseTarget('range:origin/v2...HEAD'));
out.push('ac-range-base '  + (/b=\$\(git merge-base origin\/v2 HEAD\)/.test(acr) && /git show "\$b:\.claude\/hooks\/route-from-diff\.sh"/.test(acr) && /ROUTE_TABLE="\$t\/t\.tsv"/.test(acr) && !/show-toplevel/.test(acr) && acr.includes('git diff ' + HARD + ' origin/v2...HEAD > "$t/d"') ? 'PASS' : 'FAIL'));
// 1.8: the classifier's file list is built here, hardened, and piped to --stdin;
// the router's own range enumeration honors diff.ignoreSubmodules.
out.push('ac-range-names ' + (acr.includes('git -c core.quotepath=false diff --name-only --no-renames --no-ext-diff --ignore-submodules=none origin/v2...HEAD > "$t/n" && ! grep -q \'^"\' "$t/n" && ') && acr.includes('bash "$t/r.sh" --stdin < "$t/n"') && !/bash "\$t\/r\.sh" origin/.test(acr) ? 'PASS' : 'FAIL'));
out.push('ac-pr-base '     + (/gh pr view 42 --json baseRefOid/.test(acCmdFor(parseTarget('pr:42'))) && acCmdFor(parseTarget('range:a..-x')) === 'exit 3' && acCmdFor(parseTarget('range:a..b')) !== 'exit 3' ? 'PASS' : 'FAIL'));
// 1.8 (#689 r6) needed a rename append on GitHub's diff; 2.0 (#690) reads git's,
// hardened (DIFF_HARD's --no-renames), base...head, before the router runs.
const acp = acCmdFor(parseTarget('pr:42'));
out.push('ac-pr-renames '  + (acp.includes(pinnedDiffCmd('"$b...$h"') + ' > "$t/d" && ') && acp.includes('refs/pull/42/head') && !/gh pr diff/.test(acp) && acp.indexOf('> "$t/d"') < acp.indexOf('bash "$t/r.sh"') ? 'PASS' : 'FAIL'));
console.log(out.join('\n'));
if (process.env.AC_EMIT) console.log('AC_CMD ' + acCmdFor(parseTarget(process.env.AC_EMIT)));
if (process.env.DIFF_EMIT) console.log('DIFF_CMD ' + diffCmdFor(parseTarget(process.env.DIFF_EMIT)));
CAEOF
  CA_BEH=$("$RA04_NODE" "$CA_SLICE" 2>&1)
  for _case in sha-range sha-range-nohead sha-triple sha-bare sha-pr diff-bare diff-range diff-pr rigor-bad rigor-none date-bad date-nonexistent json-null present-undef inherited bigint review-range date-ok rigor-ok rigor-json empty-ok no-rigor-no-note \
               unknown-throws near-Rigor near-maxVerfiers bad-json empty-target mv-string mv-bool mv-zero array st-ok st-bad \
               sweep-ok sweep-alone sweep-pr-target sweep-short-sha sweep-range range-sides ac-range-base ac-range-names ac-pr-base ac-pr-renames diff-pr-renames pr-no-xargs; do
    if printf '%s\n' "$CA_BEH" | grep -q "^$_case PASS"; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] codex-args case $_case: $CA_BEH"; fi
  done
  # GUARD (1.10, #707): the PR-mode review diff command, written as a command (the
  # lane's evidence script), passes canon's merge gate. Canon's gate allowed 1.9's
  # form too; a fork gate that counts xargs as an interpreter beside gh did not
  # (LMZ #859). pr-no-xargs above is the case that pins the removal; this one
  # keeps a later gate change from refusing the executor's own command.
  _dc=$(DIFF_EMIT='pr:42' "$RA04_NODE" "$CA_SLICE" 2>/dev/null | sed -n 's/^DIFF_CMD //p')
  _dcp=$(jq -nc --arg c "$_dc" '{tool_name:"Bash",tool_input:{command:$c}}' 2>/dev/null)
  if [ -z "$_dc" ] || [ -z "$_dcp" ]; then FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] (#707) could not emit the PR-mode diff command"
  elif _dce=$(printf '%s' "$_dcp" | bash "$HOOKS_DIR/admin-merge-gate.sh" 2>&1 >/dev/null); then PASS=$((PASS+1))
  else FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] (#707) the merge gate refuses the PR-mode diff command: $(printf '%s' "$_dce" | head -3)"; fi
  # BEHAVIOUR (1.7, #664): run the range command in a repo whose branch drops the
  # AUTH-CRITICAL rows from its OWN route table and adds an auth-critical file. The
  # base's rules must decide (true); the branch's own router would say false.
  ACR="$TMP/ac-range"; rm -rf "$ACR"; mkdir -p "$ACR/.claude/hooks"
  cp "$HOOKS_DIR/route-from-diff.sh" "$HOOKS_DIR/route-table.tsv" "$ACR/.claude/hooks/"
  ( cd "$ACR" && git init -q && git config user.email t@t && git config user.name t && git config commit.gpgsign false \
    && git add -A && git commit -qm base && git branch -M main && git update-ref refs/remotes/origin/main HEAD \
    && git checkout -qb feat && awk -F'\t' '$2 != "AUTH-CRITICAL"' .claude/hooks/route-table.tsv > t.tmp && mv t.tmp .claude/hooks/route-table.tsv \
    && mkdir -p src/lib && echo x > src/lib/session.ts && git add -A && git commit -qm pr ) >/dev/null 2>&1
  _own=$( cd "$ACR" && git diff origin/main...HEAD > d.tmp && ROUTE_DIFF_FILE=d.tmp bash .claude/hooks/route-from-diff.sh origin/main...HEAD 2>/dev/null; rm -f d.tmp )
  _ac=$(AC_EMIT='range:origin/main...HEAD' "$RA04_NODE" "$CA_SLICE" 2>/dev/null | sed -n 's/^AC_CMD //p')
  _got=$( cd "$ACR" && bash -c "$_ac" 2>/dev/null )
  case $_own in *'"auth_critical":false'*) ;; *) _own=BAD ;; esac
  if [ "$_own" = BAD ]; then FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] ac-range fixture: the branch's own router does not say false, so the case tests nothing"
  elif printf '%s' "$_got" | grep -q '"auth_critical":true'; then PASS=$((PASS+1))
  else FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] (1.7 #664) range-mode AUTH-CRITICAL must use the BASE's rules: got '$(printf '%s' "$_got" | cut -c1-200)'"; fi
  rm -rf "$ACR"
  # BEHAVIOUR (1.8, #664 codex r5 on #689): local config cannot hide content from
  # the review. (a) Under `*.sql -diff` the range review diff, which is also what the
  # security pass reads, must show an added SECURITY DEFINER line. 1.7 fed it
  # "Binary files differ". (b) Under diff.ignoreSubmodules=all the classifier must
  # still see an added gitlink at an AUTH-CRITICAL path. Each fixture checks itself.
  HDR="$TMP/hard-range"; rm -rf "$HDR"; mkdir -p "$HDR/.claude/hooks"
  cp "$HOOKS_DIR/route-from-diff.sh" "$HOOKS_DIR/route-table.tsv" "$HDR/.claude/hooks/"
  ( cd "$HDR" && git init -q && git config user.email t@t && git config user.name t && git config commit.gpgsign false \
    && printf '*.sql -diff\n' > .gitattributes && git add -A && git commit -qm base && git branch -M main && git update-ref refs/remotes/origin/main HEAD \
    && git checkout -qb feat && mkdir -p db && printf 'create function f() returns int security definer as $$ select 1 $$;\n' > db/0099_fn.sql \
    && git add -A && git commit -qm pr ) >/dev/null 2>&1
  _dc=$(DIFF_EMIT='range:origin/main...HEAD' "$RA04_NODE" "$CA_SLICE" 2>/dev/null | sed -n 's/^DIFF_CMD //p')
  if ! ( cd "$HDR" && git diff origin/main...HEAD | grep -q '^Binary files' ); then
    FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] sql -diff fixture: a plain git diff is not blinded, so the case tests nothing"
  elif [ -n "$_dc" ] && ( cd "$HDR" && bash -c "$_dc" 2>/dev/null | grep -q '^+create function f() returns int security definer' ); then PASS=$((PASS+1))
  else FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] (1.8 #664 r5) the range review diff ('$_dc') hides a SECURITY DEFINER line under '*.sql -diff', so the security pass it orders reviews nothing"; fi
  ( cd "$HDR" && git checkout -q main && git checkout -qb sub && mkdir -p src/auth/vendor-session \
    && git update-index --add --cacheinfo "160000,$(git rev-parse HEAD),src/auth/vendor-session" && git commit -qm gitlink \
    && git config diff.ignoreSubmodules all ) >/dev/null 2>&1
  _sown=$( cd "$HDR" && git diff origin/main...HEAD > d.tmp; ROUTE_DIFF_FILE=d.tmp bash .claude/hooks/route-from-diff.sh origin/main...HEAD 2>/dev/null; rm -f d.tmp )
  _sgot=$( cd "$HDR" && bash -c "$_ac" 2>/dev/null )
  if ! git -C "$HDR" ls-tree HEAD -- src/auth/vendor-session | grep -q '^160000 commit ' || printf '%s' "$_sown" | grep -q '"auth_critical":true'; then
    FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] gitlink fixture: no gitlink, or the router's own range enumeration already sees it, so the case tests nothing"
  elif printf '%s' "$_sgot" | grep -q '"auth_critical":true'; then PASS=$((PASS+1))
  else FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] (1.8 #664 r5) under diff.ignoreSubmodules=all the classifier misses an auth-path gitlink: got '$(printf '%s' "$_sgot" | cut -c1-200)'"; fi
  # (c) An EXACT rename of a SECURITY DEFINER file (codex r6 on #689): git's
  # default diff prints only "rename from/to". The review diff must show the line
  # and the classifier must call it AUTH-CRITICAL.
  ( cd "$HDR" && git config --unset diff.ignoreSubmodules; git checkout -q main && mkdir -p db/dormant \
    && printf 'create function g() returns int security definer as $$ select 1 $$;\n' > db/dormant/0100_fn.sql \
    && git add -A && git commit -qm dormant && git update-ref refs/remotes/origin/main HEAD \
    && git checkout -qb mv && mkdir -p db/migrations && git mv db/dormant/0100_fn.sql db/migrations/0100_fn.sql && git commit -qm mv ) >/dev/null 2>&1
  _rplain=$( cd "$HDR" && git -c diff.renames=true diff origin/main...HEAD )
  _rgot=$( cd "$HDR" && bash -c "$_ac" 2>/dev/null )
  if ! printf '%s\n' "$_rplain" | grep -q '^rename to db/migrations/0100_fn.sql' || printf '%s\n' "$_rplain" | grep -q 'security definer'; then
    FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] rename fixture: a plain diff does not hide the moved file's content, so the case tests nothing"
  elif ! ( cd "$HDR" && bash -c "$_dc" 2>/dev/null | grep -q '^+create function g() returns int security definer' ); then
    FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] (1.8 #689 r6) the range review diff ('$_dc') hides a renamed SECURITY DEFINER file's content"
  elif printf '%s' "$_rgot" | grep -q '"auth_critical":true'; then PASS=$((PASS+1))
  else FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] (1.8 #689 r6) the classifier misses a renamed SECURITY DEFINER file: got '$(printf '%s' "$_rgot" | cut -c1-200)'"; fi
  rm -rf "$HDR"
  # (d) PR mode, ATTRIBUTE-HIDDEN content (main port of #689; 2.1, main port of
  # #696). GitHub honours the head's own `*.sql -diff`, so its diff prints
  # "Binary files" for an ordinary SECURITY DEFINER file. 2.1 never reads
  # GitHub's diff: a PR is `git diff <base>...<head>` with DIFF_HARD's --text, so
  # the review diff must show the line, the classifier must call it AUTH-CRITICAL,
  # and neither command may call `gh pr diff` (a stub that would hide the line
  # proves it is not used). The PR diff is byte for byte the range diff of the
  # same ids, so a real binary's bytes reach codex in PR mode exactly as they
  # always have in range mode (1.8's DIFF_HARD; review-chunks.sh's byte proof
  # depends on that flag list). 1.10's "no raw bytes" case belonged to the
  # GitHub-diff append, which is gone; the binary question is a follow-up for
  # every local diff, the gate's strict carry included.
  PBN="$TMP/pr-binary"; rm -rf "$PBN"; mkdir -p "$PBN/repo/.claude/hooks" "$PBN/bin"
  cp "$HOOKS_DIR/route-from-diff.sh" "$HOOKS_DIR/route-table.tsv" "$PBN/repo/.claude/hooks/"
  ( cd "$PBN/repo" && git init -q && git config user.email t@t && git config user.name t && git config commit.gpgsign false \
    && git add -A && git commit -qm base && git branch -M main && git update-ref refs/remotes/origin/main HEAD \
    && git checkout -qb feat && printf '*.sql -diff\n' > .gitattributes && mkdir -p db/migrations assets \
    && printf 'create function k() returns int security definer as $$ select 1 $$;\n' > db/migrations/0101_fn.sql \
    && printf 'PNG\000\001RAWMARKER\n' > assets/logo.png && git add -A && git commit -qm pr ) >/dev/null 2>&1
  _pb=$(git -C "$PBN/repo" rev-parse main 2>/dev/null); _ph=$(git -C "$PBN/repo" rev-parse feat 2>/dev/null)
  _prg=$(command -v git)
  printf '#!/usr/bin/env bash\ncase "$*" in\n  *baseRefOid,headRefOid*) echo "%s %s" ;;\n  *baseRefOid*) echo %s ;;\n  *headRefOid*) echo %s ;;\n  "pr diff 42") "%s" diff %s...%s ;;\n  api*) echo .gitattributes; echo assets/logo.png; echo db/migrations/0101_fn.sql ;;\n  *) exit 1 ;;\nesac\n' \
    "$_pb" "$_ph" "$_pb" "$_ph" "$_prg" "$_pb" "$_ph" > "$PBN/bin/gh"
  chmod +x "$PBN/bin/gh"
  _pdc=$(DIFF_EMIT='pr:42' "$RA04_NODE" "$CA_SLICE" 2>/dev/null | sed -n 's/^DIFF_CMD //p')
  _pac=$(AC_EMIT='pr:42' "$RA04_NODE" "$CA_SLICE" 2>/dev/null | sed -n 's/^AC_CMD //p')
  _pgh=$( cd "$PBN/repo" && PATH="$PBN/bin:$PATH" gh pr diff 42 2>/dev/null )
  if [ "$( PATH="$PBN/bin:$PATH" command -v gh )" != "$PBN/bin/gh" ] \
     || ! printf '%s\n' "$_pgh" | grep -q '^Binary files .*db/migrations/0101_fn.sql differ' || printf '%s\n' "$_pgh" | grep -q 'security definer'; then
    FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] pr-binary fixture: the stub gh does not resolve first, or its GitHub diff does not hide the .sql content, so the cases test nothing"
  else
    _pd=$( cd "$PBN/repo" && PATH="$PBN/bin:$PATH" bash -c "$_pdc" 2>/dev/null )
    if printf '%s\n' "$_pd" | grep -q '^+create function k() returns int security definer'; then PASS=$((PASS+1))
    else FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] (2.1) the PR review diff hides an attribute-hidden SECURITY DEFINER line: got '$(printf '%s' "$_pd" | cut -c1-300)'"; fi
    _prr=$( cd "$PBN/repo" && git -c core.quotepath=false diff --text --no-renames --no-color --no-textconv --no-ext-diff --ignore-submodules=none --submodule=short --no-relative --src-prefix=a/ --dst-prefix=b/ "$_pb...$_ph" 2>/dev/null )
    if [ -n "$_pd" ] && [ "$_pd" = "$_prr" ]; then PASS=$((PASS+1))
    else FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] (2.1) the PR review diff is not the hardened git diff of base...head"; fi
    _pa=$( cd "$PBN/repo" && PATH="$PBN/bin:$PATH" bash -c "$_pac" 2>/dev/null )
    if printf '%s' "$_pa" | grep -q '"auth_critical":true'; then PASS=$((PASS+1))
    else FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] (2.1) the PR classifier misses an attribute-hidden SECURITY DEFINER file: got '$(printf '%s' "$_pa" | cut -c1-200)'"; fi
  fi
  rm -rf "$PBN"
else
  echo "note: no node interpreter — codex-args behavioral slice skipped"
fi


# ---- codex-review.js: the diff must reach codex on STDIN (#190) ------------
# Behaviour cannot see this: the executor's "code" here is PROMPT TEXT handed to a
# lane agent, and the defect is platform-specific. On Windows codex's sandbox
# refuses to spawn ANY child process (CreateProcessAsUserW failed: 5, Access is
# denied), so a codex INSTRUCTED to fetch its own diff reads nothing, reviews
# nothing, and still exits 0 with confident analysis-shaped prose. Linux spawns
# fine, so CI can never observe it. Pinned at the source level instead.
if grep -q '| codex exec' "$CODEX_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] #190: the diff is not piped into codex exec — codex is being told to fetch it, which reads NOTHING on Windows"; fi

# The `< /dev/null` redirect is precisely what forecloses stdin. Its return would
# silently re-break the fix while every other assertion stayed green.
if grep -q 'codex exec.*< */dev/null' "$CODEX_EMITTER"; then
  FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] #190: codex exec still redirects stdin from /dev/null — the piped diff cannot arrive"; else PASS=$((PASS+1)); fi

# And it must not go back to ordering codex to fetch the changes itself.
if grep -q 'Get the changes with' "$CODEX_EMITTER"; then
  FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] #190: the prompt still tells codex to fetch the diff itself"; else PASS=$((PASS+1)); fi

# The stall guard must name the sandbox-spawn signature, so a codex that could not
# run anything is classified as a STALL rather than a clean pass.
if grep -q 'CreateProcessAsUserW' "$CODEX_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] #190: stall detection does not name the sandbox-spawn failure — a codex that ran nothing can still report clean"; fi

# ---- codex-review.js 2.3: a single lane never reviews a PARTIAL or EMPTY diff ----
# The 2026-12-10 re-sync took #741's executor whole, which piped the diff straight
# into codex and so dropped proving-grounds' cxFedCmd: a producer that printed a
# prefix and then failed left codex reviewing the prefix (the re-sync's own codex
# round, security pass, Medium). fedRun materializes first. Behaviour: the
# executor's own pf + fedRun build the command, a stub codex records whether it
# started and what it read.
if ! grep -qF '`   ${fedRun(laneDiff, run)}\n`' "$CODEX_EMITTER"; then
  FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] 2.3: the single-unit lane does not run its diff through fedRun"; else PASS=$((PASS+1)); fi
if [ -n "$RA04_NODE" ]; then
  FED_D="$TMP/fedrun"; mkdir -p "$FED_D/bin"
  printf '#!/bin/sh\necho CODEX-STARTED\ncat > "%s/stdin"\n' "$FED_D" > "$FED_D/bin/codex"; chmod +x "$FED_D/bin/codex"
  cat > "$FED_D/build.cjs" <<'FEDEOF'
const src = require('fs').readFileSync(process.argv[2], 'utf8')
const grab = (name) => { const m = src.match(new RegExp('^const ' + name + ' = [\\s\\S]*?\\n(?=//|const )', 'm')); if (!m) throw new Error('no ' + name); return m[0] }
eval(grab('pf').replace('const pf', 'globalThis.pf') + ';' + grab('fedRun').replace('const fedRun', 'globalThis.fedRun'))
const run = (x) => pf(`${x} | codex exec "<PROMPT>"`)
const cases = { fail: "{ printf 'diff --git a/x b/x\\n'; exit 7; }", empty: 'true', ok: "printf 'diff --git a/x b/x\\n+y\\n'" }
require('fs').writeFileSync(process.argv[3] + '/' + process.argv[4], fedRun(cases[process.argv[4]], run))
FEDEOF
  for _fc in fail empty ok; do
    : > "$FED_D/stdin.$_fc"
    if "$RA04_NODE" "$FED_D/build.cjs" "$CODEX_EMITTER" "$FED_D" "$_fc" 2>/dev/null; then
      _fo=$(cd "$FED_D" && PATH="$FED_D/bin:$PATH" bash "$FED_D/$_fc" 2>&1); _fr=$?
      [ -f "$FED_D/stdin" ] && mv "$FED_D/stdin" "$FED_D/stdin.$_fc"
      case "$_fc" in
        fail)  if [ "$_fr" = 7 ] && ! printf '%s' "$_fo" | grep -q CODEX-STARTED; then PASS=$((PASS+1)); else
                 FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] 2.3 fedRun: a diff command that printed a prefix and failed still started codex, or lost its status (exit $_fr)"; fi ;;
        empty) if [ "$_fr" = 4 ] && ! printf '%s' "$_fo" | grep -q CODEX-STARTED; then PASS=$((PASS+1)); else
                 FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] 2.3 fedRun: an empty diff started codex, or did not exit 4 (exit $_fr)"; fi ;;
        ok)    if [ "$_fr" = 0 ] && printf '%s' "$_fo" | grep -q CODEX-STARTED && grep -qx '+y' "$FED_D/stdin.ok"; then PASS=$((PASS+1)); else
                 FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] 2.3 fedRun: a good diff did not reach codex whole on stdin (exit $_fr)"; fi ;;
      esac
    else FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] 2.3 fedRun: could not slice pf/fedRun from the executor"; fi
  done
else
  echo "note: no node interpreter — codex-review 2.3 fedRun behavioural slice skipped"
fi
# ── lib-mask.sh SELF-TESTS ──────────────────────────────────────────────────

# THE SAME PIN, ON THE OTHER EXECUTOR. The four pins above grep $CODEX_EMITTER
# only, and review of the change that added them found the identical defect
# alive one file over — in review-adversarial.js's CROSS-MODEL lane, which is
# the lane THIS repo actually runs (codex-review.js's own whenToUse says "NOT
# for lettuce-codex itself"). That lane arms at rigor:full, i.e. on every
# AUTH/SECURITY, SCHEMA and money path, so a codex that reviewed nothing and
# reported clean is at its most expensive exactly there.
#
# Fixing one executor and pinning only that one is how the class survives a
# fix aimed at it. Both are pinned now.
RA_XM="$HOOKS_DIR/../workflows/review-adversarial.js"
if grep -q '| codex exec' "$RA_XM"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #190: the cross-model lane does not pipe the diff into codex — it is being told to fetch it, which reads NOTHING on Windows"; fi
if grep -q 'codex exec.*< */dev/null' "$RA_XM"; then
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #190: the cross-model codex exec redirects stdin from /dev/null — the piped diff cannot arrive"; else PASS=$((PASS+1)); fi
if grep -q 'Get the changes with' "$RA_XM"; then
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #190: the cross-model prompt still tells codex to fetch the diff itself"; else PASS=$((PASS+1)); fi
if grep -q 'CreateProcessAsUserW' "$RA_XM"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] #190: the cross-model stall rule does not name the sandbox-spawn failure — a codex that ran nothing can still report clean on an AUTH/SECURITY diff"; fi
# CONTROLS for the mask guards THIS suite trusts (OBS-126). They run HERE, before any
# real fixture exists, for two reasons. (a) They belong to the library, not to the
# admin-merge-gate cases they used to sit inside. (b) `mask_build` sets the GLOBAL
# $MASK_ABSENT, so a self-test build between a real `mask_build` and its
# `mask_absent_note` silently reported the SELF-TEST's absences instead of the
# fixture's — the exact silence the note exists to remove, found by review. Both fail OPEN when
# wrong — they increment PASS — which is the shape the whole change exists to remove,
# so each is driven in BOTH directions over saved counters before anything relies on
# it. They live here, not in capture-correction.test.sh, because PASS/FAIL are this
# suite's counters; borrowing them elsewhere means creating and unsetting names that
# `set -u` will abort on if a later call forgets.
_mg_p="$PASS"; _mg_f="$FAIL"
_mgbad="$TMP/mask-selftest-bad"; mkdir -p "$_mgbad"
mask_tool "$_mgbad" sed "$TMP/no-such-tool/sed"          # well-formed wrapper, dead target
# The control must exercise the CANNOT-RUN arm. If mask_tool silently wrote nothing the
# dir would be empty and mask_guard would still say FAIL — via the empty arm — leaving
# the control green while testing a different branch. So assert the fixture's SHAPE.
# Its verdict goes into _r0, NOT into the live counters: everything between the save
# above and the restore below is inside the scratch window, where `PASS=0; FAIL=0`
# clobbers it and the restore then discards it. A FAIL line would print and the suite
# would still exit 0 — the fail-open shape this whole change exists to remove, inside
# the block whose own comment says so. Verified: the mutation prints FAIL and exits 0.
if [ -f "$_mgbad/sed" ] && [ "$(head -c 2 "$_mgbad/sed")" = '#!' ]; then _r0=ok; else _r0="shape=bad"; fi
_mggood="$TMP/mask-selftest-good"; mask_build "$_mggood" sh sed
PASS=0; FAIL=0; mask_guard "$_mgbad" "$_mgbad" "self-test" >/dev/null 2>&1
if [ "$FAIL" = "1" ] && [ "$PASS" = "0" ]; then _r1=ok; else _r1="FAIL=$FAIL PASS=$PASS"; fi
PASS=0; FAIL=0; mask_guard "$_mggood" "$_mggood" "self-test" >/dev/null 2>&1
if [ "$PASS" = "1" ] && [ "$FAIL" = "0" ]; then _r2=ok; else _r2="PASS=$PASS FAIL=$FAIL"; fi
PASS=0; FAIL=0; mask_requires "$_mggood" "self-test" jq >/dev/null 2>&1
if [ "$FAIL" = "1" ] && [ "$PASS" = "0" ]; then _r3=ok; else _r3="FAIL=$FAIL PASS=$PASS"; fi
PASS=0; FAIL=0; mask_requires "$_mggood" "self-test" sed >/dev/null 2>&1
if [ "$PASS" = "1" ] && [ "$FAIL" = "0" ]; then _r4=ok; else _r4="PASS=$PASS FAIL=$FAIL"; fi
PASS=0; FAIL=0; mask_forbids "$_mggood" "self-test" sed >/dev/null 2>&1
if [ "$FAIL" = "1" ] && [ "$PASS" = "0" ]; then _r5=ok; else _r5="FAIL=$FAIL PASS=$PASS"; fi
PASS=0; FAIL=0; mask_forbids "$_mggood" "self-test" jq >/dev/null 2>&1
if [ "$PASS" = "1" ] && [ "$FAIL" = "0" ]; then _r6=ok; else _r6="PASS=$PASS FAIL=$FAIL"; fi
# mask_forbids has TWO instruments and, until now, only the `runs` one was ever the
# deciding branch: every call site names a tool that either both runs and resolves, or
# neither. Deleting the `command -v` arm left all suites green at the same count.
# It is the arm carrying the actual defence: the hooks' OWN predicate is `command -v`
# (admin-merge-gate.sh:35 `command -v jq … || exit 0`), and the Git-Bash shape is an
# entry that RESOLVES but cannot RUN — so a mask holding a resolvable-but-dead `jq`
# would send the hook down the jq-PRESENT branch while mask_forbids called it absent.
# $_mgbad is exactly that shape (well-formed wrapper, dead target), so this case is
# decided by the resolves arm ALONE.
PASS=0; FAIL=0; mask_forbids "$_mgbad" "self-test" sed >/dev/null 2>&1
if [ "$FAIL" = "1" ] && [ "$PASS" = "0" ]; then _r7=ok; else _r7="FAIL=$FAIL PASS=$PASS"; fi
PASS="$_mg_p"; FAIL="$_mg_f"
for _c in "control fixture must be a well-formed wrapper with a dead target:$_r0" \
          "mask_guard must FAIL an unrunnable mask:$_r1" "mask_guard must PASS a good mask:$_r2" \
          "mask_requires must FAIL when a depended-on tool is absent:$_r3" "mask_requires must PASS when it is present:$_r4" \
          "mask_forbids must FAIL when a forbidden tool IS present:$_r5" "mask_forbids must PASS when it is absent:$_r6" \
          "mask_forbids must FAIL on a tool that RESOLVES but cannot run (the Git-Bash shape; the hooks' own predicate is command -v):$_r7"; do
  case "$_c" in
    *:ok) PASS=$((PASS+1)) ;;
    *) FAIL=$((FAIL+1)); echo "FAIL [mask fixture] control — ${_c%%:*} (got ${_c#*:}) — a guard that counts a broken mask as a pass is fail-open (OBS-126)" ;;
  esac
done


# BOX: fails OPEN only when gh/jq are UNAVAILABLE (never on a mismatch).
# NOTE: `printf` is deliberately absent from these tool lists — it is a bash BUILTIN,
# so `command -v printf` yields no path to wrap and the builtin wins under any PATH.
# (The `ln -sf` form this replaces silently created a dangling self-referential link;
# harmless, but exactly the "populated dir, unrunnable entry" shape OBS-126 is about.)
# (1) jq missing → the gate REFUSES the merge (#181). This assertion is INVERTED
#     from `must fail OPEN`, deliberately, and it is the point of the change rather
#     than a test edited to go green: exit 0 here meant every solo-dev precondition
#     — declared mode, close-out ratchet, CI green, posted review verdict — was
#     skipped silently and the merge was permitted. A gate that cannot read the
#     command cannot have checked anything about it.
#     The gh-absent case below is NOT inverted: without `gh` the merge command
#     cannot run either, so that exposure is self-limiting (see the note at that
#     guard in admin-merge-gate.sh).
BAREBIN="$TMP/barebin"
mask_build "$BAREBIN" bash sh date sed grep cat mkdir head tail awk dirname env || { FAIL=$((FAIL+1)); echo "FAIL [mask fixture] mask_build failed for $BAREBIN — a half-built mask feeds a vacuous case (OBS-126)"; }
mask_absent_note "admin-merge-gate jq-unavailable"
mask_guard "$BAREBIN" "$BAREBIN" "admin-merge-gate jq-unavailable"
# The case is ABOUT jq being gone. mask_requires pins the other direction; without this
# mirror, jq drifting into the tool list turns this into the jq-PRESENT case silently.
mask_forbids "$BAREBIN" "admin-merge-gate jq-unavailable" jq
gj=$(printf '%s' "$(cmd 'gh pr merge 40 --admin')" | PATH="$BAREBIN" bash "$HOOKS_DIR/$A" >/dev/null 2>&1; echo $?)
if [ "$gj" = "2" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [admin-merge-gate.sh] jq-unavailable must REFUSE the merge, not permit it (#181) (got $gj)"; fi
# ...and the harmless control must still pass, or the fix is a brick rather than a
# guard: a jq-less machine has to stay able to run the command that installs jq.
gj0=$(printf '%s' "$(cmd 'brew install jq')" | PATH="$BAREBIN" bash "$HOOKS_DIR/$A" >/dev/null 2>&1; echo $?)
if [ "$gj0" = "0" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [admin-merge-gate.sh] jq-unavailable must still ALLOW a non-merge command (got $gj0)"; fi
# (2) jq present, gh absent → a numeric target resolves without gh, then the hook
#     fails open at the `command -v gh` guard — no evidence of a mismatch is seen.
#     Build via EXEC-WRAPPERS (not cp, and not `ln -s`): a copied macOS SIP binary
#     loses its signature and is killed (exit 137), and a symlink to the `.exe`-less
#     path `command -v` reports dangles on Git Bash — lib-mask.sh RULE 1, OBS-126.
JQBIN="$TMP/jqbin"
# find/mktemp/rm/tr/sort: declaration.sh 1.4 reads the desktop metadata through
# an adapter that needs them, and WITHOUT them it answers `unknown` (fail closed)
# — which would make this case about a missing find, not a missing gh.
mask_build "$JQBIN" bash sh date sed grep cat mkdir head tail awk dirname env jq find mktemp rm tr sort || { FAIL=$((FAIL+1)); echo "FAIL [mask fixture] mask_build failed for $JQBIN — a half-built mask feeds a vacuous case (OBS-126)"; }
mask_absent_note "admin-merge-gate gh-unavailable"
mask_guard "$JQBIN" "$JQBIN" "admin-merge-gate gh-unavailable"
# This case is "gh absent, jq present": both halves asserted, not one.
mask_forbids "$JQBIN" "admin-merge-gate gh-unavailable" gh
# This case needs jq PRESENT — without it, it silently becomes the jq-unavailable
# case above (both expect exit 0), testing the same path twice and proving nothing.
mask_requires "$JQBIN" "admin-merge-gate gh-unavailable" jq
# LCX 1.8b: this REFUSES now. It failed open (#101) on "the merge cannot run without
# gh either", and Liquid Manzana's triage showed it can: gh named by path, or a gh
# only the merge shell's profile puts on PATH, runs while the hook sees none. The
# refusal must be THE GUARD's, not some earlier one, so its message is asserted.
gg_err=$(printf '%s' "$(cmd 'gh pr merge 46 --admin')" | PATH="$JQBIN" bash "$HOOKS_DIR/$A" 2>&1 >/dev/null); gg=$?
if [ "$gg" = "2" ] && printf '%s' "$gg_err" | grep -q 'gh cannot be found from this hook'; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [admin-merge-gate.sh] gh-unavailable must REFUSE at the gh guard (LCX 1.8b) (got $gg: $(printf '%s' "$gg_err" | head -2))"; fi
clear_markers

# BOX (folded-in macOS fix): a plain `merge 107 --admin` must resolve 107 WITHOUT
# relying on GNU `\b`. On BSD sed (macOS) the old `s/.*\bmerge\b +//` no-oped,
# leaving the whole command as the tail so no positional resolved — this exact
# command then BLOCKED with "could not resolve which PR". No comments-107 fixture
# → §4 fails open, so the ONLY thing under test is the POSIX resolver.
t "$A" 0 "$(cmd 'gh pr merge 107 --admin')" "macOS portability: plain 'merge 107 --admin' resolves 107 (POSIX sed, no GNU \\b)"
marker_is 107 "BSD-sed fixture: 107 resolved without GNU \\b"

# ---- #306: the target is the FIRST invocation, and prose is not a merge -------
# The old extractor was a greedy strip to the LAST occurrence of the word. Two
# consequences, and the second is worse than the ticket that was filed:
#
#   FALSE BLOCK  — a valid invocation whose later `echo` mentioned the word was
#                  refused, and WRITING DOCUMENTATION about a privileged merge
#                  was refused. Three live occurrences in one session, plus two
#                  more while building this fix: one reproducing the bug, one
#                  writing these very cases. This repo's product IS documentation
#                  about enforcement, so the corpus most likely to trip the gate
#                  is the corpus it exists to produce.
#   FALSE ALLOW  — a flag value naming another PR stole the target, so every
#                  precondition was validated against a PR that was NOT being
#                  merged. Chained invocations resolved the LAST, leaving the
#                  first entirely ungated.
#
# marker_is asserts WHICH PR the ratchet armed for. The exit code alone cannot
# see a wrong-target resolution — which is exactly how the false allow survived.
clear_markers
declare_ok

t "$A" 0 "$(cmdq 'gh pr merge 291 --admin --body "do not merge 99 until Friday"')" \
  "#306 a later mention in a FLAG VALUE does not steal the target"
marker_is 291 "#306 armed for 291, not the 99 in the body (this was a FALSE ALLOW)"

clear_markers
# #371 CHANGED THIS ANSWER. #306 made chained invocations resolve the FIRST and
# pinned that as correct — which left 88 entirely ungated. With every merge now
# gated, a second merge in the same command is a one-token bypass of all of it,
# so the command is refused and nothing is armed.
tmsg "$A" 2 "$(cmd 'gh pr merge 77 --admin && gh pr merge 88 --admin')" "carries 2 merge invocations" \
  "#371 chained invocations are REFUSED (the trailing one went ungated under #306)"
if [ -f "$CLAUDE_PROJECT_DIR/.claude/pending-closeout" ]; then FAIL=$((FAIL+1)); echo "FAIL [$A] #371 a refused chained merge must not arm the ratchet"; else PASS=$((PASS+1)); fi

clear_markers
# #371 round 3 CHANGED THIS ANSWER, deliberately. A merge must run as ONE plain
# command, because anything beside it can change which PR or repository it lands
# in. The echo no longer steals the target (#306) — the command is refused whole.
tmsg "$A" 2 "$(cmdq 'gh pr merge 291 --admin && echo "--- merge exit=1 ---"')" "ONE plain command" \
  "#306/#371 a merge chained to anything else is refused (run the merge on its own)"

# Prose ABOUT a merge in a heredoc (#306 allowed it as data). Since #709 (LCX
# 2.0p) a heredoc or here-string body that NAMES a merge is refused on any
# mention: bash runs a body's substitutions, `bash <<'EOF'` runs a quoted one, and
# seven review rounds showed a text reader cannot tell every spelling of "runs"
# from "only mentions". The stated cost: such prose goes through --body-file or
# git commit -F <file>. Prose that names no merge is still data (the next case).
clear_markers
tmsg "$A" 2 "$(cmdm 'cat > doc.md <<EOF
run: gh pr merge 77 --admin
EOF')" "names a merge" "#306/#709 a HEREDOC naming a merge is refused (any mention; use --body-file)"
clear_markers
t "$A" 0 "$(cmdm 'gh pr view 77 --json mergeable; cat > doc.md <<EOF
the gate refuses merges that skipped the review
EOF')" "#306/#709 a heredoc whose prose names no merge (merges is not merge) is data"

clear_markers
tmsg "$A" 2 "$(cmdm 'cat > doc.md <<'"'"'EOF'"'"'
the gate refuses: gh pr merge 9 --admin
EOF')" "names a merge" "#306/#709 a QUOTED heredoc naming a merge is refused too (bash <<'EOF' runs one)"

# The safety direction: prose must not become a hiding place. A command carrying
# BOTH heredoc prose and a real invocation still gates.
clear_markers
tmsg "$A" 2 "$(cmdm 'cat > doc.md <<EOF
docs: gh pr merge 9 --admin
EOF
gh pr merge 55 --admin')" "ONE plain command|names a merge" "#306/#371 prose THEN a real invocation: still caught, and refused"
clear_markers

# ---- #371: EVERY merge arms the gate, not only --admin -------------------------
# The trigger was `grep … merge … --admin || allow`, on the premise that branch
# protection covers a plain merge. It does not: lettuce-codex and marketplace
# have none, and no protection anywhere reads the posted verdict or the ratchet.
# Marketplace merged nine PRs by plain squash with no verdict block (#371).
#
# These cases run with NO declared-mode marker unless one is written: condition 1
# binds BYPASSING merges only, and a plain-squash fork's children never declare.
clear_markers; rm -f "$CLAUDE_PROJECT_DIR/.claude/declared-mode"; undeclare
# Heredoc-bearing payloads are built from LT2, never spelled with a literal
# double-angle in this source: the discrimination linter reads one inside a
# string as an unclosed heredoc and stops linting everything below it (round 3).
LT2='<''<'
# OBS-266: a stub harness that falls through to the REAL gh would run these
# probes against real PRs. Refuse to continue on a mis-resolved stub.
if [ "$(command -v gh)" = "$TMP/shim/gh" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [$A] #371 harness: gh resolves to '$(command -v gh)', not the shim — every case below would be measuring the real gh"; fi
echo "Lettuce-Labs/lettuce-codex" > "$GH_FIXTURES/repo-nwo"
printf '11\n' > "$GH_FIXTURES/workflows-count"
# _al: like tmsg, but WITHOUT the #181 degraded re-run. Used only for spellings
# the degraded screen provably cannot see (it needs the literal `merge` and `gh`
# in the text): aliases, split or quote-split words, an unexpanded subcommand.
# hooks-guardrails.md lists them as residuals, so skipping the re-run is the
# stated limit, not a hidden one. An empty pattern asserts the exit code alone.
_al() { # _al <want> <payload> <pattern> <label>
  local err got; err=$(printf '%s' "$2" | bash "$HOOKS_DIR/$A" 2>&1 >/dev/null); got=$?
  if [ "$got" = "$1" ] && { [ -z "$3" ] || printf '%s' "$err" | grep -Eq "$3"; }; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [$A] $4 — want exit $1 (got $got) and /$3/"; printf '%s\n' "$err" | head -3 | sed 's/^/       | /'; fi
}
no_marker() { # no_marker <label> — the gate must not have armed the ratchet
  if [ -f "$CLAUDE_PROJECT_DIR/.claude/pending-closeout" ]; then FAIL=$((FAIL+1)); echo "FAIL [$A] #371 $1 — ratchet armed: $(cat "$CLAUDE_PROJECT_DIR/.claude/pending-closeout")"; rm -f "$CLAUDE_PROJECT_DIR/.claude/pending-closeout"; else PASS=$((PASS+1)); fi
}
# No refusal on the plain path may tell anyone to reach for the bypass flag:
# some forks forbid it outright ("Plain squash, never --admin").
# tnotice <payload> <ere> <label> — #800 PR B: the close-out debt is ANNOUNCED
# (stderr matches <ere>) and is NEVER the refusal (no "BLOCKED: close-out" text).
tnotice() {
  local err; err=$(printf '%s' "$1" | bash "$HOOKS_DIR/$A" 2>&1 >/dev/null)
  if printf '%s' "$err" | grep -Eq "$2" && ! printf '%s' "$err" | grep -q 'BLOCKED: close-out'; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [$A] $3 — want stderr /$2/ and no close-out block"; printf '%s\n' "$err" | head -4 | sed 's/^/       | /'
  fi
}
no_admin_advice() { # no_admin_advice <payload> <label>
  local err; err=$(printf '%s' "$1" | bash "$HOOKS_DIR/$A" 2>&1 >/dev/null)
  if printf '%s' "$err" | grep -Eq 'merge <number> --admin|(use|add|with|re-run with) --admin'; then
    FAIL=$((FAIL+1)); echo "FAIL [$A] #371 $2 — a plain-merge refusal advises --admin:"; printf '%s\n' "$err" | grep -E -- '--admin' | head -2 | sed 's/^/       | /'
  else PASS=$((PASS+1)); fi
}
# PR 81: code diff, CI green, NO verdict block.
printf 'apps/web/lib/x.ts\n' > "$GH_FIXTURES/diff-81"
printf 'pass\tlint\n' > "$GH_FIXTURES/checks-81"
echo "just a discussion comment" > "$GH_FIXTURES/comments-81"
tmsg "$A" 2 "$(cmd "gh pr $MRG 81 --squash")" "run /codex-review" \
  "#371 plain squash with NO verdict BLOCKS, and names the fix"
no_admin_advice "$(cmd "gh pr $MRG 81 --squash")" "no-verdict refusal"
no_marker "no-verdict refusal"
# PR 82: verdict clean, CI RED.
printf 'apps/web/lib/x.ts\n' > "$GH_FIXTURES/diff-82"
printf 'fail\tlint\n' > "$GH_FIXTURES/checks-82"
cxblock true 0 0 82aaaa PASS > "$GH_FIXTURES/comments-82"; echo 82aaaa > "$GH_FIXTURES/sha-82"
tmsg "$A" 2 "$(cmd "gh pr $MRG 82 --squash")" "failing, pending, or cancelled" \
  "#371 plain squash with RED CI BLOCKS"
no_admin_advice "$(cmd "gh pr $MRG 82 --squash")" "red-CI refusal"
# PR 84: everything green — the control that makes the three refusals mean something.
printf 'apps/web/lib/x.ts\n' > "$GH_FIXTURES/diff-84"
printf 'pass\tlint\n' > "$GH_FIXTURES/checks-84"
cxblock true 0 0 84aaaa PASS > "$GH_FIXTURES/comments-84"; echo 84aaaa > "$GH_FIXTURES/sha-84"
t "$A" 0 "$(cmd "gh pr $MRG 84 --squash --delete-branch")" \
  "#371 plain squash, all green, NO declaration → PASSES"
marker_is 84 "#371 a cleared plain merge arms the ratchet"
# ...and with that ratchet armed, the NEXT plain merge is told, not held
# (#800 PR B, Charles decision 6: the lock is at archive time). PR 83 has no
# verdict, so it is still refused, but by condition 2, never by the ratchet.
tnotice "$(cmd "gh pr $MRG 83 --squash")" "NOTICE: close-out for PR #84 is still pending" \
  "#800 plain squash with the ratchet ARMED announces the debt and is not held for it"
no_admin_advice "$(cmd "gh pr $MRG 83 --squash")" "ratchet notice"
clear_markers
# The bypass still owes the declaration, on the very PR a plain merge clears.
tmsg "$A" 2 "$(cmd "gh pr $MRG 84 --adm""in")" "requires a DECLARED session" \
  "#371 --admin on a green PR still requires the declaration (condition 1 unchanged for bypass)"
tmsg "$A" 2 "$(cmd "gh pr $MRG 84 --adm""in=true")" "requires a DECLARED session" \
  "#371 --admin=true is the bypass flag"
tmsg "$A" 2 "$(cmdq "gh pr $MRG 84 \"--adm""in\"")" "requires a DECLARED session" \
  "#371 a QUOTED --admin is still the flag (the shell removes the quotes)"
t "$A" 0 "$(cmd "gh pr $MRG 84 --adm""in=false --squash")" \
  "#371 --admin=false is a plain merge"
clear_markers
# PR 85: docs-only → rigor none → no verdict owed, and no close-out debt of its own.
printf 'docs/guide.md\n' > "$GH_FIXTURES/diff-85"
printf 'pass\tlint\n' > "$GH_FIXTURES/checks-85"
# Since 1.18 (#654) the AUTH-CRITICAL check runs on EVERY path, and this harness
# serves no PR base, so a docs PR's class cannot be derived and it owes a security
# review: PR 85 carries a clean codex block (padded with one). What these cases
# test is the ratchet, which keys on rigor:none, not on the absent verdict; the
# no-verdict path itself is the #324 cases', whose repo is a readable base.
cxblock true 0 0 85aaaa PASS > "$GH_FIXTURES/comments-85"
t "$A" 0 "$(cmd "gh pr $MRG 85 --squash")" \
  "#371 a rigor:none docs PR PASSES a plain merge"
no_marker "a plain rigor:none merge (the close-out record's own PR) must not re-arm the ratchet"
# A ci-waiver still works on the plain path.
printf 'fail\tlint\n' > "$GH_FIXTURES/checks-84"
echo "$TODAY lint: known blocker" > "$CLAUDE_PROJECT_DIR/.claude/ci-waiver"
t "$A" 0 "$(cmd "gh pr $MRG 84 --squash")" "#371 a check-scoped ci-waiver clears a plain merge's named check"
clear_markers; printf 'pass\tlint\n' > "$GH_FIXTURES/checks-84"

# NEAR-MISSES: none of these is a merge, so none may arm the ratchet or refuse.
: > "$GH_FIXTURES/_argv.log"
t "$A" 0 "$(cmd 'gh pr view 81')"                         "#371 near-miss: gh pr view";              no_marker "gh pr view"
t "$A" 0 "$(cmd "git $MRG origin/main")"                  "#371 near-miss: git merge";               no_marker "git merge"
t "$A" 0 "$(cmd "gh pr $MRG --help")"                     "#371 near-miss: gh pr merge --help";      no_marker "--help"
t "$A" 0 "$(cmd "gh pr $MRG 81 -h")"                      "#371 near-miss: gh pr merge -h";          no_marker "-h"
t "$A" 0 "$(cmd "gh pr $MRG 81 --disable-auto")"          "#371 near-miss: --disable-auto turns auto-merge OFF"; no_marker "--disable-auto"
t "$A" 0 "$(cmdq "gh pr create --title \"arm the gate on every pr $MRG\"")" \
  "#371 near-miss: 'merge' in a pr create TITLE is not the subcommand"; no_marker "pr create title"
t "$A" 0 "$(cmd "gh api repos/o/r/pulls/81/$MRG")"        "#371 near-miss: a GET on the merge path is a READ"; no_marker "api GET"
t "$A" 0 "$(cmd "gh api -X GET repos/o/r/pulls/81/$MRG")" "#371 near-miss: an explicit GET is a READ"; no_marker "api -X GET"
t "$A" 0 "$(cmd "gh issue list --search $MRG")"           "#371 near-miss: gh issue list";           no_marker "gh issue list"
tmsg "$A" 2 "$(cmdm "$(printf 'gh pr comment 81 --body-file - %sEOF\nrun: gh pr %s 81 --squash\nEOF' "$LT2" "$MRG")")" "names a merge" "#371/#709 a heredoc body quoting a merge is refused (any mention)"; no_marker "heredoc"
# -h as a flag VALUE is data, not a request for usage text.
tmsg "$A" 2 "$(cmd "gh pr $MRG 81 --body -h --squash")" "run /codex-review" \
  "#371 '-h' consumed as --body's value does NOT make the merge a no-op"
tmsg "$A" 2 "$(cmdq "gh pr $MRG 81 --body \"see -h\" --squash")" "run /codex-review" \
  "#371 '-h' inside a quoted value does NOT make the merge a no-op"
# The quote is cut at the `;` it contains, so the value's tail reaches the flag
# walk UNBALANCED — the one shape where -h looks like a flag and is not one.
tmsg "$A" 2 "$(cmdq "gh pr $MRG 81 --body \"x -h; y\" --squash")" "run /codex-review" \
  "#371 '-h' inside a quoted value CUT by a separator does NOT make the merge a no-op"

# THE BYPASS CLASS (OBS-214), every member against PR 81 — which has NO verdict,
# so a spelling the scanner misses shows up as exit 0.
tmsg "$A" 2 "$(cmdm "gh	pr	$MRG 81")"       "run /codex-review" "#342 TABs between tokens"
tmsg "$A" 2 "$(cmdm "gh pr \\
$MRG 81")"                                         "run /codex-review" "#182 a line continuation"
_al 2 "$(cmdm "gh pr mer\\
ge 81")"                                         "run /codex-review" "#182 a continuation INSIDE the word joins it"
tmsg "$A" 2 "$(cmdps "gh pr \`
$MRG 81")"                                         "run /codex-review" "#371 a PowerShell backtick continuation, under the PowerShell tool"
tmsg "$A" 2 "$(cmd "GH_TOKEN=x GH_PROMPT_DISABLED=1 gh pr $MRG 81")" "ONE plain command" "#371 GH_* env prefixes are seen, and refused (gh must be the first word)"
tmsg "$A" 2 "$(cmd "env GH_HOST=github.com gh pr $MRG 81")"          "cross-repo|ONE plain command" "#371 env GH_HOST= prefix is seen, and refused"
tmsg "$A" 2 "$(cmd "timeout 60 gh pr $MRG 81")"                      "ONE plain command" "#371 a wrapper command is seen, and refused"
# A quoted string may be code, so its contents are lexed again; a merge found
# ONLY there is refused as such (the gate cannot tell bash -c from prose).
# Since the refuse-not-resolve change the interpreter-string refusal fires first.
tmsg "$A" 2 "$(cmdq "bash -c \"gh pr $MRG 81 --squash\"")"           "run gh pr merge directly" "#371 bash -c \"…\" is refused as an interpreter string"
tmsg "$A" 2 "$(cmdq "bash -c 'gh pr $MRG 81'")"                      "run gh pr merge directly" "#371 bash -c '…' (single quotes) likewise"
tmsg "$A" 2 "$(cmdq "sh -c \"bash -c 'gh pr $MRG 81'\"")"            "run gh pr merge directly" "#371 nested quoting is lexed to depth"
tmsg "$A" 2 "$(cmdq "gh issue create --body \"run gh pr $MRG 5\"")"  "heredoc or a file"    "#371 inline prose spelling a merge is refused, and the message names the fix"
tmsg "$A" 2 "$(cmd "x=\$(gh pr $MRG 81)")"                           "ONE plain command" "#371 inside \$( ) is seen, and refused"
tmsg "$A" 2 "$(cmd "GH pr $MRG 81")"                                 "run /codex-review" "#371 upper-case GH (Windows lookup is case-insensitive, #360)"
tmsg "$A" 2 "$(cmd "gh.exe pr $MRG 81")"                             "run /codex-review" "#371 gh.exe"
tmsg "$A" 2 "$(cmd "/usr/bin/gh pr $MRG 81")"                        "run /codex-review" "#371 a path-qualified gh"
_al 2 "$(cmd "gh pr m''erge 81")"                              "run /codex-review" "#371 quote-split subcommand"
tmsg "$A" 2 "$(cmdq "gh pr \"$MRG\" 81")"                            "run /codex-review" "#371 quoted subcommand"
_al 2 "$(cmd "gh pr \$SUB 81")" "cannot be read from this command" "#371 an unexpanded subcommand is refused"
tmsg "$A" 2 "$(cmd "gh pr $MRG 84 --squash; gh pr $MRG 81 --squash")" "carries 2 merge invocations" \
  "#371 a second merge cannot ride behind a green one"
tmsg "$A" 2 "$(cmd "gh pr $MRG 81 --squash -R other/repo")" "cross-repo" "#371 cross-repo plain merge refused"
# Round 2 of the #371 review: every one of these reached ANOTHER repository or
# host while the gate validated this checkout's PR 84 (green) — so each is run
# against 84, where a miss shows up as exit 0.
tmsg "$A" 2 "$(cmd "gh -R other/repo pr $MRG 84 --squash")"          "cross-repo" "#371 -R before gh's command word (its value was read as the command)"
tmsg "$A" 2 "$(cmd "gh pr -Rother/repo $MRG 84")"                    "cross-repo" "#371 -R with its value attached"
tmsg "$A" 2 "$(cmd "gh pr $MRG 84 '-R' other/repo")"                 "cross-repo" "#371 a quoted -R"
tmsg "$A" 2 "$(cmd "gh pr $MRG 84 \\\"--repo\\\" other/repo")"       "cross-repo" "#371 a quoted --repo"
tmsg "$A" 2 "$(cmd "gh pr -R owner/gh $MRG 84")"                     "cross-repo" "#371 a repo name ending in gh is a VALUE, not a second gh"
tmsg "$A" 2 "$(cmd "gh pr $MRG https://github.com/other/repo/pull/84")" "cross-repo" "#371 a URL selector naming another repo"
tmsg "$A" 2 "$(cmd "gh pr $MRG https://ghe.example/Lettuce-Labs/lettuce-codex/pull/84")" "cross-repo" "#371 a URL selector on another host"
tmsg "$A" 2 "$(cmd "GH_HOST=ghe.example gh pr $MRG 84")"             "cross-repo" "#371 a GH_HOST= prefix"
tmsg "$A" 2 "$(cmd "export GH_REPO=other/repo; gh pr $MRG 84")"      "cross-repo" "#371 GH_REPO exported earlier in the command"
# Since #809 option A a $ in command position on a merge line is refused first.
tmsg "$A" 2 "$(cmdq "\$env:GH_REPO = 'other/repo'; gh pr $MRG 84")"  "cross-repo|whose name the merge gate" "#371 PowerShell \$env:GH_REPO"
t "$A" 0 "$(cmd "gh pr $MRG https://github.com/Lettuce-Labs/lettuce-codex/pull/84")" "#371 control: a URL naming THIS repo passes"
clear_markers
# A quoted value holding a separator no longer cuts the tail: the gate reads
# PR 81 (no verdict), not the current branch's PR.
tmsg "$A" 2 "$(cmdq "gh pr $MRG --body \"a;b|c&d(e)\" 81 --squash")" "PR 81" \
  "#371 a separator inside a quoted value does not steal the target (the #306 class)"
# --auto is REFUSED outright until #454 (it lands later, after pushes the gate
# never sees). The refusal comes first, whatever the verdict, CI or ratchet say.
tmsg "$A" 2 "$(cmd "gh pr $MRG 81 --auto --squash")" "auto is refused until #454 lands; merge directly" "#371 --auto is refused outright"
no_marker "a refused --auto"
tmsg "$A" 2 "$(cmd "gh pr --auto $MRG 81")"          "auto is refused until #454 lands" "#371 --auto before the subcommand is refused too"
tmsg "$A" 2 "$(cmd "gh pr $MRG 81 --auto=true")"     "auto is refused until #454 lands" "#371 --auto=true is refused"
tmsg "$A" 2 "$(cmd "gh pr $MRG 81 --auto --disable-auto")" "auto is refused until #454 lands" "#371 --auto cannot hide behind --disable-auto"
tmsg "$A" 2 "$(cmd "gh pr $MRG 81 --auto=false --squash")" "run /codex-review" "#371 --auto=false is an ordinary merge, gated as one"
# A backtick at a line end is bash's command-substitution close, not always
# PowerShell's continuation, so the merge on the next line must still be seen.
tmsg "$A" 2 "$(cmdm "x=\`date\`
gh pr $MRG 81")" "ONE plain command|reads as a different merge" "#371 a merge on the line after a closing backtick is seen, and refused"
tmsg "$A" 2 "$(cmdm "$(printf 'gh pr \\\r\n%s 81' "$MRG")")" "run /codex-review" "#371 a CRLF line continuation (#131)"
_al 2 "$(cmd "g''h pr $MRG 81")"   "run /codex-review" "#371 a quote-split program name (the pre-screen)"
_al 2 "$(cmd "g\\\\h pr $MRG 81")" "run /codex-review|whose name the merge gate" "#371 a backslash-split program name (the pre-screen)"
# No literal `merge` in either, so the degraded screen cannot see them (stated residual).
_al 2 "$(cmd "gh pr m* 81")"                         "cannot be read" "#371 a glob as the subcommand"
_al 2 "$(cmd "gh pr @a 81")"                         "cannot be read" "#371 a PowerShell splat as the subcommand"
tmsg "$A" 2 "$(cmd "\$(echo gh) pr $MRG 81")"              "cannot be read|whose name the merge gate" "#371 a substituted program word before pr merge"
# The REST endpoint merges as the caller with no client-side check, so it is a
# BYPASS: it owes the declaration, then everything else.
tmsg "$A" 2 "$(cmd "gh api -X PUT repos/{owner}/{repo}/pulls/81/$MRG")" "direct REST merge.*requires a DECLARED session" \
  "#371 REST PUT on the merge endpoint is a bypass (condition 1)"
declare_ok
tmsg "$A" 2 "$(cmd "gh api -X PUT repos/{owner}/{repo}/pulls/81/$MRG")" "run /codex-review" "#371 REST PUT, declared: verdict still required"
tmsg "$A" 2 "$(cmd "gh api --method=PUT /repos/Lettuce-Labs/lettuce-codex/pulls/81/$MRG")" "run /codex-review" "#371 REST --method=PUT, same repo"
tmsg "$A" 2 "$(cmd "gh api repos/{owner}/{repo}/pulls/81/$MRG -f ${MRG}_method=squash")" "run /codex-review" "#371 REST with fields (implied write)"
tmsg "$A" 2 "$(cmd "gh api -XPUT repos/other/repo/pulls/81/$MRG")" "cross-repo" "#371 REST merge on ANOTHER repo refused"
tmsg "$A" 2 "$(cmd "gh api -X PUT repos/{owner}/{repo}/pulls/\$N/$MRG")" "could not resolve which PR" "#371 REST merge with an unexpanded PR number"
t "$A" 0 "$(cmd "gh api -X PUT repos/{owner}/{repo}/pulls/84/$MRG")" "#371 REST merge, declared + green PR 84 → passes"
marker_is 84 "#371 the REST merge armed the ratchet for 84"
clear_markers
tmsg "$A" 2 "$(cmdq "gh api graphql -f query='mutation { ${MRG}PullRequest(input:{pullRequestId:\"X\"}) { clientMutationId } }'")" "GraphQL|whose name the merge gate" \
  "#371 a GraphQL merge mutation is refused (node id: target unreadable)"
# Round 2: the PARAMETRIZED form put `(` before the mutation name, which the
# first cut treated as a command boundary, so the name fell out of the segment.
tmsg "$A" 2 "$(cmdq "gh api graphql -f query='mutation(\$id: ID!) { ${MRG}PullRequest(input: {pullRequestId: \$id}) { clientMutationId } }' -f id=X")" "GraphQL|whose name the merge gate" \
  "#371 a PARAMETRIZED GraphQL merge mutation is refused"
tmsg "$A" 2 "$(cmdq "gh api graphql -f query='mutation { enablePullRequestAutoM""erge(input:{}) { clientMutationId } }'")" "GraphQL|whose name the merge gate" \
  "#371 enablePullRequestAutoMerge is refused"
_al 2 "$(cmdq "gh api graphql -f query='mutation { enqueuePullRequest(input:{}) { clientMutationId } }'")" "GraphQL|whose name the merge gate" \
  "#371 enqueuePullRequest (merge queue) is refused"
# REST: a query string / fragment is still the merge endpoint; a variable
# endpoint cannot be read; the branch Merges API has no PR at all.
tmsg "$A" 2 "$(cmdq "gh api -X PUT 'repos/{owner}/{repo}/pulls/81/$MRG?a=1'")" "run /codex-review" "#371 REST merge endpoint with a query string"
tmsg "$A" 2 "$(cmdq "gh api -X PUT \"repos/{owner}/{repo}/pulls/81/$MRG#x\"")" "run /codex-review" "#371 REST merge endpoint with a fragment"
_al 2 "$(cmdq "gh api -X PUT \"\$ENDPOINT\"")"                         "cannot be read"    "#371 a REST write to a variable endpoint"
tmsg "$A" 2 "$(cmd "gh api -X POST repos/o/r/${MRG}s -f base=main -f head=feature")" "Merges API" "#371 the branch Merges API is refused"
t "$A" 0 "$(cmd "gh api -X POST repos/\$R/issues/\$N/comments -f body=x")" "#371 near-miss: a variable repo with a literal /comments is not a merge"
tmsg "$A" 2 "$(cmd "gh api --hostname ghe.example -X PUT repos/{owner}/{repo}/pulls/84/$MRG")" "cross-repo" "#371 REST --hostname is cross-host"
tmsg "$A" 2 "$(cmd "GH_REPO=other/repo gh api -X PUT repos/{owner}/{repo}/pulls/84/$MRG")" "cross-repo" "#371 GH_REPO retargets {owner}/{repo}"
t "$A" 0 "$(cmd "gh api -f x=1 -X GET repos/o/r/pulls/81/$MRG")" "#371 near-miss: a field BEFORE -X GET is still a read (write is not sticky)"
no_marker "api field-then-GET"
# The bypassing merge of a rigor:none diff STILL arms the ratchet — only the
# PLAIN merge of one is exempt (the other direction of the exemption).
t "$A" 0 "$(cmd "gh pr $MRG 85 --adm""in")" "#371 --admin on a rigor:none PR passes (declared)"
marker_is 85 "#371 a BYPASSING rigor:none merge still arms the ratchet"
clear_markers
# LCX 1.7h: the declaration is harness-recorded, and NO declared-mode file — not
# even a well-formed one dated today — satisfies a bypass any more.
undeclare; printf 'solo-dev %s charles\n' "$TODAY" > "$CLAUDE_PROJECT_DIR/.claude/declared-mode"
tmsg "$A" 2 "$(cmd "gh pr $MRG 84 --adm""in")" "requires a DECLARED session" \
  "1.7h a current, well-formed declared-mode FILE is not a declaration"
rm -f "$CLAUDE_PROJECT_DIR/.claude/declared-mode"; undeclare   # main leaves this point UNDECLARED; the r4 cases below depend on it
# ALIASES. Since the sixth review the gate REFUSES a gh word that is not a
# built-in rather than resolving it, so no `gh alias list` answer changes the
# outcome. The degraded path cannot tell a built-in from an alias, so these are
# asserted directly rather than through t(), whose #181 re-run would demand a
# refusal the degraded screen has no way to make (a stated residual).
printf 'pm: pr %s\nco: pr checkout\nph: "!gh pr %s $1"\n' "$MRG" "$MRG" > "$GH_FIXTURES/aliases"
_al 2 "$(cmd 'gh pm 81 --squash')" "run gh pr merge directly" "#371 a gh alias expanding to pr merge is refused"
_al 2 "$(cmd 'gh ph 81')"          "run gh pr merge directly" "#371 a SHELL alias is refused"
_al 2 "$(cmd 'gh co 81')"          "not a gh built-in"        "#371 a non-merge alias is refused too: the gate no longer resolves"
no_marker "refused non-merge alias"
: > "$GH_FIXTURES/aliases"                                 # gh answers: no aliases
_al 2 "$(cmd 'gh pm 81 --squash')" "not a gh built-in"        "#371 an unknown word is refused whatever gh alias list says"
rm -f "$GH_FIXTURES/aliases"                               # shim: alias list exits 1
_al 2 "$(cmd 'gh pm 81 --squash')" "not a gh built-in"        "#371 an unknown word is refused without asking gh"
_al 2 "$(cmd 'gh a1 x; gh a2 x; gh a3 x; gh a4 x; gh a5 x; gh a6 x; gh a7 x; gh a8 x; gh a9 x')" "not a gh built-in" \
  "#371 nine unknown gh words: refused, none dropped"
no_marker "refused unknown gh words"
# The degraded screen keys on `merge` AND `gh`, so an ordinary git merge still
# runs on a machine with no JSON parser (the #360 blanket-brick lesson).
if [ -n "${NOJQ_BIN:-}" ]; then
  _dg=$(printf '%s' "$(cmd "git $MRG origin/main")" | PATH="$NOJQ_BIN" bash "$HOOKS_DIR/$A" >/dev/null 2>&1; echo $?)
  if [ "$_dg" = 0 ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [$A] #371 degraded: 'git merge origin/main' refused with no parser (exit $_dg) — a blanket brick"; fi
fi

# ---- #371 review round 3 ------------------------------------------------------
# -R / --repo AFTER the subcommand: round 2 dropped the whole-command grep that
# caught it, a regression. PR 84 is green here, so a miss shows as exit 0.
tmsg "$A" 2 "$(cmd "gh pr $MRG 84 -R other/repo")"          "cross-repo" "#371 r3: -R after the subcommand"
tmsg "$A" 2 "$(cmd "gh pr $MRG 84 --repo=other/repo")"      "cross-repo" "#371 r3: --repo= after the subcommand"
tmsg "$A" 2 "$(cmd "gh pr $MRG 84 --squash '-R' other/repo")" "cross-repo" "#371 r3: a quoted -R after the subcommand"
# ONE PLAIN COMMAND: each of these changes which PR or repo the merge lands in.
tmsg "$A" 2 "$(cmd "cd ../other && gh pr $MRG 84 --squash")"            "ONE plain command" "#371 r3: cd before the merge"
tmsg "$A" 2 "$(cmd "git remote set-url origin x; gh pr $MRG 84")"      "ONE plain command" "#371 r3: a remote change before the merge"
tmsg "$A" 2 "$(cmd "echo 84 | xargs gh pr $MRG --squash")"             "ONE plain command" "#371 r3: a target supplied by xargs"
tmsg "$A" 2 "$(cmd "gh pr $MRG \$(echo 84) --squash")"                 "ONE plain command|expanded by the shell" "#371 r3: a target from a substitution"
t "$A" 0 "$(cmd "gh pr $MRG 84 --squash --delete-branch 2>&1")"         "#371 r3: a redirection is part of a simple command (84 green passes)"
clear_markers
# A heredoc fed to an interpreter is CODE (it ran ungated, on main too, behind --admin).
_hdoc() { printf '%s %sEOF\ngh pr %s 84 --squash\nEOF' "$1" "$LT2" "$MRG"; }   # _hdoc <opener>
tmsg "$A" 2 "$(cmdm "$(_hdoc "bash")")"        "feeds a heredoc to|names a merge" "#371 r3: bash + heredoc running a merge"
# The consumer rule on its own (#709 masks it when the body names a merge): a
# body that names no merge, fed to bash, in a command that names gh.
tmsg "$A" 2 "$(cmdm "$(printf 'gh pr view 84 --json mergeable; bash %sEOF\n./deploy.sh\nEOF' "$LT2")")" "feeds a heredoc to" "#371 r3: the consumer rule alone (a body naming no merge, fed to bash)"
tmsg "$A" 2 "$(cmdm "$(printf 'cat %sEOF | sh\ngh pr %s 84 --squash\nEOF' "$LT2" "$MRG")")" "feeds a heredoc to|names a merge" "#371 r3: cat heredoc piped to sh running a merge"
tmsg "$A" 2 "$(cmdm "$(_hdoc "cat > notes.md")")" "names a merge" "#371/#709 a heredoc WRITTEN to a file that names a merge is refused (any mention)"; no_marker "heredoc to a file"
# Round 4: the interpreter matched on its BASENAME, quoted or path-qualified or
# wrapped; and a DATA heredoc that only mentions the shape is not refused.
tmsg "$A" 2 "$(cmdm "$(_hdoc "/bin/bash")")"   "feeds a heredoc to|names a merge" "#371 r4: /bin/bash + heredoc"
tmsg "$A" 2 "$(cmdm "$(_hdoc "'bash'")")"      "feeds a heredoc to|names a merge" "#371 r4: a quoted interpreter"
tmsg "$A" 2 "$(cmdm "$(_hdoc "ba''sh")")"      "feeds a heredoc to|names a merge" "#371 r4: a quote-split interpreter"
tmsg "$A" 2 "$(cmdm "$(_hdoc "sudo bash")")"   "feeds a heredoc to|names a merge" "#371 r4: a wrapped interpreter"
tmsg "$A" 2 "$(cmdm "$(printf 'cat %sEOF | /bin/sh\ngh pr %s 84 --squash\nEOF' "$LT2" "$MRG")")" "feeds a heredoc to|names a merge" "#371 r4: piped to a path-qualified sh"
t "$A" 0 "$(cmdm "$(printf 'gh pr comment 81 --body-file - %sEOF\nwe now refuse: bash %sX\nEOF' "$LT2" "$LT2")")" "#371 r4 near-miss: a data heredoc that MENTIONS an interpreter heredoc"; no_marker "data heredoc mentioning bash heredoc"
# The command is read with the rules of the shell that RUNS it (round 4): the
# same bytes are a merge of PR 84 to PowerShell and two commands to bash.
tmsg "$A" 2 "$(cmdm "gh pr $MRG 8\`
4 --squash")" "ONE plain command|glues a command substitution" "#371 r4: under bash a backtick is a boundary (two commands; since #809 the unpaired backtick may be what refuses it)"
t "$A" 0 "$(cmdps "gh pr $MRG 8\`
4 --squash")" "#371 r4: under PowerShell the backtick continues: PR 84, exactly what the gate validated"
marker_is 84 "#371 r4: the PowerShell reading armed the ratchet for 84, not 8"
clear_markers
_al 2 "$(cmdps "gh pr m\`erge 81")" "run /codex-review" "#371 r4: a PowerShell escape inside the subcommand is read as merge"
# #809: an unpaired backtick fails closed under bash rules, but under PowerShell
# it is the escape character, so a PowerShell command that escapes in prose runs.
t "$A" 0 "$(cmdps "Write-Host \"a\`nb\"")" "#809 near-miss: a PowerShell escape in prose is not an unpaired substitution"
t "$A" 0 "$(cmdps "gh pr view 81 --json title | Write-Host \"a\`tb\"")" "#809 near-miss: a PowerShell escape beside a gh read"
_al 2 "$(cmdps "\$(printf g)h pr m\`erge 81")" "" "#809: under PowerShell a glued substitution that could spell gh is still refused"
_al 2 "$(cmdps "C:\\tools\\g\$(printf h) \$(printf pr) \$(printf merge) 81")" "" "#809 (codex cxr-043ff007b07f03ed8e71): a PowerShell backslash path runs its last component"
t "$A" 0 "$(cmdps "Get-Content \"C:\\logs\\\$(Get-Date -Format yyyy).txt\"")" "#809 near-miss: a PowerShell Windows path with a substitution in a quoted argument"
_al 2 "$(cmdps "& \"\$((Write-Output g))h\" pr merge 5")" "" "#809 (codex cxr-ee5c2c86aa56ea18963a): PowerShell \$(( is a subexpression, never arithmetic"
t "$A" 0 "$(cmdps "Write-Host \"\$(Get-Date)z\" \"a\`nb\"")" "#809 near-miss (codex advisory): a PowerShell escape beside an unrelated glue"
# The lexed word, not the raw text: a quote-split mutation name is still one word.
tmsg "$A" 2 "$(cmdq "gh api graphql -f query='mutation { ${MRG}Pull'Request'(input:{}) { x } }'")" "GraphQL|whose name the merge gate" "#371 r3: a quote-split GraphQL mutation name"
# A comment is not code.
t "$A" 0 "$(cmd "echo ok # gh pr $MRG 84")"                             "#371 r3 near-miss: a merge in a # comment"; no_marker "comment"
tmsg "$A" 2 "$(cmd "gh pr $MRG 81 # ship it")"                          "run /codex-review" "#371 r3: a comment after a real merge does not hide it"
# An alias defined in the same command is refused at its use, like any alias.
tmsg "$A" 2 "$(cmdq "gh alias set pm 'pr $MRG' && gh pm 84")"           "run gh pr merge directly" "#371 r3: an alias defined and used in one command"
# The pre-screen: a continuation INSIDE the program name.
_al 2 "$(cmdm "g\\
h pr $MRG 81")" "run /codex-review" "#371 r3: a backslash-newline inside the program name"
# An inherited GH_REPO retargets gh itself.
_gr=$(printf '%s' "$(cmd "gh pr $MRG 84")" | GH_REPO=other/repo bash "$HOOKS_DIR/$A" 2>&1 >/dev/null; echo "rc=$?")
case $_gr in *cross-repo*rc=2) PASS=$((PASS+1)) ;; *) FAIL=$((FAIL+1)); echo "FAIL [$A] #371 r3: an inherited GH_REPO must be refused as cross-repo ($(printf '%s' "$_gr" | tail -1))" ;; esac
clear_markers

# ---- #371 review round 4 ------------------------------------------------------
# A redirection is not a word: anywhere in the simple command it is dropped.
tmsg "$A" 2 "$(cmd "gh 2>/dev/null pr $MRG 81")"              "run /codex-review" "#371 r4: a redirection between gh and pr"
tmsg "$A" 2 "$(cmd "gh pr 2>/dev/null $MRG 81")"              "run /codex-review" "#371 r4: a redirection between pr and merge"
tmsg "$A" 2 "$(cmd "gh >x pr $MRG 81")"                       "run /codex-review" "#371 r4: an output redirection before the subcommand"
# Flags BEFORE the subcommand (cobra accepts them): values skipped, flags read.
tmsg "$A" 2 "$(cmd "gh pr -t subject $MRG 81")"               "run /codex-review" "#371 r4: a value flag before merge"
tmsg "$A" 2 "$(cmd "gh pr --adm""in $MRG 84")"                "requires a DECLARED session" "#371 r4: --admin BEFORE merge still owes the declaration"
tmsg "$A" 2 "$(cmd "gh --adm""in=true pr $MRG 84")"           "requires a DECLARED session" "#371 r4: --admin=true before pr still owes the declaration"
# The WHOLE quoted word is re-lexed, not each fragment.
_al 2 "$(cmdq "bash -c g\"h pr $MRG 81\"")"                   "run gh pr merge directly" "#371 r4: a mixed quoted/unquoted bash -c argument"
_al 2 "$(cmd "bash -c 'g''h pr $MRG 81'")"                    "run gh pr merge directly" "#371 r4: adjacent quoted fragments joined into one word"
# An alias behind a wrapper, or under a moved gh config: refused like any alias.
printf 'pm: pr %s\n' "$MRG" > "$GH_FIXTURES/aliases"
_al 2 "$(cmd "env -C ../x gh pm 84")"                         "run gh pr merge directly" "#371 r4: a merging alias behind a wrapper"
_al 2 "$(cmd "GH_CONFIG_DIR=/tmp/x gh pm 84")"                "run gh pr merge directly" "#371 r4: an alias under a moved gh config"
rm -f "$GH_FIXTURES/aliases"
# A GraphQL query the gate cannot read is refused; a readable read passes.
_al 2 "$(cmdq "gh api graphql -f query=\"\$Q\"")"             "cannot be read" "#371 r4: an expanded GraphQL query"
_al 2 "$(cmd "gh api graphql -F query=@m.graphql")"           "cannot be read" "#371 r4: a GraphQL query from a file"
t "$A" 0 "$(cmdq "gh api graphql -f query='query(\$o:String!){viewer{login}}' -f o=x")" "#371 r4 near-miss: a literal GraphQL READ with a variable"
# A GH_REPO= inside quoted text is prose, not configuration.
t "$A" 0 "$(cmdq "gh pr $MRG 84 --squash --body \"note: GH_REPO=x/y is refused\"")" "#371 r4 near-miss: GH_REPO= inside a --body value"
clear_markers
# PowerShell: a backslash is literal, so a Windows-path gh is recognised.
tmsg "$A" 2 "$(cmdps "& 'C:\\Program Files\\GitHub CLI\\gh.exe' pr $MRG 81")" "run /codex-review" "#371 r4: PowerShell & with a Windows-path gh"
# The positive single-record declaration, beside the negative one above.
declare_ok
t "$A" 0 "$(cmd "gh pr $MRG 84 --adm""in")" "#371 r4: a one-line mode + today declaration clears condition 1"
marker_is 84 "#371 r4: the declared bypass armed the ratchet"
clear_markers; rm -f "$CLAUDE_PROJECT_DIR/.claude/declared-mode"; undeclare
t "$A" 0 "$(cmd "gh pr $MRG 84 --adm""in=0 --squash")"       "#371 r4: --admin=0 is a plain merge"
clear_markers
t "$A" 0 "$(cmd "gh pr $MRG 84 --adm""in=FALSE --squash")"   "#371 r4: --admin=FALSE is a plain merge"
clear_markers
# An inherited GH_HOST: another host is cross-repo; github.com in any case is not.
_gh=$(printf '%s' "$(cmd "gh pr $MRG 84")" | GH_HOST=ghe.example bash "$HOOKS_DIR/$A" 2>&1 >/dev/null; echo "rc=$?")
case $_gh in *cross-repo*rc=2) PASS=$((PASS+1)) ;; *) FAIL=$((FAIL+1)); echo "FAIL [$A] #371 r4: an inherited non-default GH_HOST must be cross-repo ($(printf '%s' "$_gh" | tail -1))" ;; esac
_gh=$(printf '%s' "$(cmd "gh pr $MRG 84")" | GH_HOST=GitHub.com bash "$HOOKS_DIR/$A" 2>&1 >/dev/null; echo "rc=$?")
case $_gh in *rc=0) PASS=$((PASS+1)) ;; *) FAIL=$((FAIL+1)); echo "FAIL [$A] #371 r4: GH_HOST=GitHub.com is the default host, not cross-repo ($(printf '%s' "$_gh" | tail -1))" ;; esac
clear_markers

# ---- #371 final batch (after round 4; Charles: fix, then one codex pass) -------
# A redirection GLUED to a word still splits it.
tmsg "$A" 2 "$(cmd "gh pr $MRG>/dev/null 81 --squash")"      "run /codex-review" "#371 final: a redirection glued to the subcommand"
printf 'pm: pr %s\n' "$MRG" > "$GH_FIXTURES/aliases"
_al 2 "$(cmd "gh>out pm 81")"                                 "run gh pr merge directly" "#371 final: a redirection glued to gh, through an alias"
rm -f "$GH_FIXTURES/aliases"
# Heredoc consumers fail CLOSED: anything not a plain data sink, when gh is a word.
tmsg "$A" 2 "$(cmdm "$(printf 'awk -f - %sEOF\nBEGIN { system("gh pr %s 81") }\nEOF' "$LT2" "$MRG")")" "not a plain data|names a merge" "#371 final: awk reading a heredoc"
tmsg "$A" 2 "$(cmdm "$(_hdoc "php")")"                        "not a plain data|names a merge" "#371 final: php reading a heredoc"
t "$A" 0 "$(cmdm "$(printf 'python - %sEOF\nprint("through the high road")\nEOF' "$LT2")")" "#371 final near-miss: the letters gh inside words are not the gh program"
t "$A" 0 "$(cmdm "$(printf 'gh pr create --title "bash %sEOF shapes" --body-file - %sEOF\nbody\nEOF' "$LT2" "$LT2")")" "#371 final near-miss: a quoted title mentioning a shell heredoc is prose"
# Expansion syntax in a merge-shaped command is refused.
_al 2 "$(cmd "{g,}h pr $MRG 81")"                             "brace expansion" "#371 final: a brace group as the program (no literal gh: a degraded-screen residual)"
_al 2 "$(cmd "g{h,} pr m{erge,} 81")"                         "brace expansion" "#371 final: brace groups splitting gh and merge"
_al 2 "$(cmd "g\$'h' pr $MRG 81")"                            "ANSI-C" "#371 final: ANSI-C quoting in the program name"
tmsg "$A" 2 "$(cmd "gh pr $MRG 81 \$'--adm""in'")"            "ANSI-C" "#371 final: ANSI-C quoting hiding --admin"
tmsg "$A" 2 "$(cmd "gh pr $MRG 84 \${X:- --adm""in}")"        "expanded by the shell" "#371 final: a parameter expansion in the merge tail"
t "$A" 0 "$(cmd "echo {a,b}; git status")"                   "#371 final near-miss: a brace group with no merge in sight"
t "$A" 0 "$(cmd "gh api repos/{owner}/{repo}/pulls/81")"     "#371 final near-miss: gh placeholders are not brace expansion"
# A REST write whose endpoint a substitution supplies, and GraphQL spellings.
tmsg "$A" 2 "$(cmdq "gh api -X PUT \"\$(printf %s repos/o/r/pulls/81/$MRG)\"")" "cannot be read" "#371 final: a REST endpoint supplied by a substitution"
_al 2 "$(cmdq "gh api /graphql -f query=\"\$Q\"")"            "cannot be read" "#371 final: the /graphql endpoint spelling"
_al 2 "$(cmd "gh api graphql -Fquery=@m.graphql")"            "cannot be read" "#371 final: an attached -Fquery=@file"
_al 2 "$(cmd "gh api graphql --input q.json")"                "cannot be read" "#371 final: a GraphQL body from --input"
tmsg "$A" 2 "$(cmd "gh api --method PUT repos/{owner}/{repo}/pulls/84/$MRG")" "requires a DECLARED session" "#371 final: --method PUT (spaced) is a REST merge"
tmsg "$A" 2 "$(cmd "gh api -X put repos/{owner}/{repo}/pulls/84/$MRG")"       "requires a DECLARED session" "#371 final: a lower-case method is a REST merge"
# The final codex pass: ANSI-C escapes spelling gh, and a backtick supplying the
# subcommand. The first has no literal gh and the second no opaque `$`, so each
# once walked past everything.
_al 2 "$(cmd "\$'\\\\x67\\\\x68' pr $MRG 81")"                    "ANSI-C" "#371 final codex: ANSI-C hex escapes spelling gh"
_al 2 "$(cmd "\$'\\\\x67\\\\x68' \$'\\\\x70\\\\x72' \$'\\\\x6d\\\\x65\\\\x72\\\\x67\\\\x65' 81")" "ANSI-C|whose name the merge gate" "#371 final codex: a merge spelled ENTIRELY in ANSI-C escapes"
tmsg "$A" 2 "$(cmd "gh pr \`printf $MRG\` 81")"                 "cannot be read" "#371 final codex: a backtick supplying the subcommand"
_al 2 "$(cmd "gh \`printf pr\` $MRG 81")"                       "cannot be read" "#371 final codex: a backtick supplying the command word"
# ---- #371 refuse, not resolve (Charles, after the sixth review) -------------
# The two Highs of the micro-fix codex pass, reproduced: an alias inside an
# interpreter string was never looked up, and a `!` alias's arguments were read
# as the PR while gh passes them as $1. Neither is resolved any more: gh may run
# only a BUILT-IN word, and gh inside a string an interpreter runs is refused.
printf 'land: "!gh pr %s --squash"\npm: pr %s\n' "$MRG" "$MRG" > "$GH_FIXTURES/aliases"
_al 2 "$(cmdm 'bash -c "gh pm 81"')"                           "run gh pr merge directly" "#371 refuse: an alias inside bash -c (codex High 1)"
_al 2 "$(cmd 'gh land 84')"                                    "run gh pr merge directly" "#371 refuse: a ! shell alias given a PR number (codex High 2)"
no_marker "the two reported alias cases"
rm -f "$GH_FIXTURES/aliases"
_al 2 "$(cmdm 'bash -c "gh pr list"')"                         "run gh pr merge directly" "#371 refuse: ANY gh inside bash -c, merge or not"
_al 2 "$(cmd 'echo gh pm 81 | bash')"                          "run gh pr merge directly" "#371 refuse: gh text piped into a shell"
_al 2 "$(cmdm "python -c \"import os; os.system('gh pm 81')\"")" "run gh pr merge directly" "#371 refuse: gh inside python -c"
_al 2 "$(cmdm "python3 -c \"import subprocess; subprocess.run(['gh','pm','81'])\"")" "run gh pr merge directly" "#371 refuse: an argv list in another language (the pre-screen)"
_al 2 "$(cmdps '"gh pm 81" | iex')"                            "run gh pr merge directly" "#371 refuse: a PowerShell string piped into iex"
_al 2 "$(cmdm "git -c alias.x='!gh pm 81' x")"                 "run gh pr merge directly" "#371 refuse: a git inline shell alias running gh"
_al 2 "$(cmd 'xargs gh pm < ids')"                             "run gh pr merge directly" "#371 refuse: an alias behind xargs"
_al 2 "$(cmd 'gh extension exec foo')"                         "not a gh built-in"        "#371 refuse: gh extension exec"
_al 2 "$(cmd 'gh dash')"                                       "not a gh built-in"        "#371 refuse: an extension by name"
no_marker "refused interpreter strings"
# Controls: built-ins, gh as data, and prose with no interpreter still pass.
_al 0 "$(cmd 'gh pr list')"                                    "" "#371 refuse control: gh pr list"
_al 0 "$(cmd 'gh --version')"                                  "" "#371 refuse control: gh --version"
_al 0 "$(cmd 'gh issue view 12 --comments')"                   "" "#371 refuse control: gh issue view"
_al 0 "$(cmd 'grep -rn gh src')"                               "" "#371 refuse control: gh as a grep argument"
_al 0 "$(cmdm 'git commit -m "gh pm notes"')"                  "" "#371 refuse control: gh in a commit message, no interpreter"
_al 0 "$(cmdm 'gh alias set pm "pr checkout"')"                "" "#371 refuse control: defining an alias is not running one"
_al 0 "$(cmd 'ls ~/gh/stuff && bash run.sh')"                  "" "#371 refuse control: a gh/ directory is not the program"
no_marker "refuse controls"
# ---- #371 heredocs (codex at 7e52808; Charles: refuse, one codex pass) -------
# Every heredoc opener on a line is checked, and ANSI-C quoting arms the check.
_hc1=$(printf 'cat %sA; bash %sB\nnotes\nA\ngh pr %s 81\nB' "$LT2" "$LT2" "$MRG")
_al 2 "$(cmdm "$_hc1")"                                        "not a plain data" "#371 heredocs: the SECOND opener on a line (bash behind a cat)"
no_marker "a second-opener heredoc"
_ac='$'"'"'\x67\x68'"'"' $'"'"'\x70\x72'"'"' $'"'"'\x6d\x65\x72\x67\x65'"'"' 81'
_al 2 "$(cmdm "$(printf 'bash %sEOF\n%s\nEOF' "$LT2" "$_ac")")" "not a plain data" "#371 heredocs: an ANSI-C-spelled merge in a bash heredoc"
no_marker "an ANSI-C heredoc"
_al 2 "$(cmdm "$(printf 'cat %sA; cat %sB\ngh pr %s 81\nA\nx\nB' "$LT2" "$LT2" "$MRG")")" "names a merge" "#371/#709 heredocs: two data heredocs, one naming a merge, refused (any mention)"
_al 0 "$(cmdm "$(printf 'cat > f.txt %sEOF\n%s\nEOF' "$LT2" "$_ac")")" "" "#371 heredocs control: ANSI-C text in a data heredoc"
no_marker "heredoc controls"
# The rigor:none exemption never lifts ANOTHER PR's ratchet.
echo "PR 80 $TODAY awaiting close-out" > "$CLAUDE_PROJECT_DIR/.claude/pending-closeout"
tnotice "$(cmd "gh pr $MRG 85 --squash")" "NOTICE: close-out for PR #80" "#800: a plain rigor:none merge under another PR's ratchet is told, never held"
clear_markers

# BOUNDED TIME, and a hard size bound. The awk walk the scanner replaced spun
# for 2.5-3 hours on long commands, and a hook killed at the harness timeout
# reads as ALLOW. Three shapes, each held to a 30 s budget:
#   · over 64 KB (after heredoc stripping): refused outright, fast;
#   · just under the bound, pathological for a lexer (gh words, REST reads,
#     quote soup): scanned and allowed;
#   · one real merge with a very long tail: scanned and gated.
# Measured on 100 KB, the first cut of this scanner (accumulate + concatenate)
# took 45.8 s and the linear one 0.19 s; the lexer does 64 KB of quote soup in
# about 0.2 s, so the budget separates the shapes by two orders of magnitude.
_tcase() { # _tcase <want-exit> <payload> <stderr-ere> <label>
  local _ts _te _rc _err
  _ts=$(date +%s)
  # Stock macOS has no GNU timeout; the elapsed-time check below still bounds it.
  if command -v timeout >/dev/null 2>&1; then
    _err=$(printf '%s' "$2" | timeout 30 bash "$HOOKS_DIR/$A" 2>&1 >/dev/null); _rc=$?
  else
    _err=$(printf '%s' "$2" | bash "$HOOKS_DIR/$A" 2>&1 >/dev/null); _rc=$?
  fi
  _te=$(( $(date +%s) - _ts ))
  if [ "$_rc" = "$1" ] && [ "$_te" -lt 30 ] && { [ -z "$3" ] || printf '%s' "$_err" | grep -Eq "$3"; }; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [$A] #371 $4: want exit $1 inside 30 s, got exit $_rc after ${_te}s (124 = timed out)"; fi
}
_big=$(printf "gh api -X GET repos/o/r/pulls/1/$MRG gh pr view $MRG %.0s" $(seq 1 4000))
_tcase 2 "$(cmd "$_big")" "64 KB" "a 200 KB gh command is refused by the size bound, fast"
_soup=$(printf "gh api -X GET repos/o/r/pulls/1/$MRG gh pr view $MRG a''b %.0s" $(seq 1 1000))
_tcase 0 "$(cmd "$_soup")" "" "a 60 KB pathological command under the bound is scanned in time and allowed"
# Round 3 found the soup above never walked the per-gh-word loop (gh api owns the
# rest of its command). This one does: gh words whose command is a builtin.
_ghsoup=$(printf "gh pr gh pr view %.0s" $(seq 1 3500))
_tcase 0 "$(cmd "$_ghsoup")" "" "a 60 KB run of gh words in one command is scanned in time"
unset _ghsoup
_tail=$(printf 'word%.0s ' $(seq 1 9000))
_tcase 2 "$(cmd "gh pr $MRG 81 --squash --subject $_tail")" "run /codex-review" "a merge with a 45 KB tail is scanned in time and gated"
unset _big _soup _tail
# A BROKEN awk must refuse, not read as "no merge here": the heredoc stripper and
# the lexer are awk. HONEST SCOPE: a fully broken awk is caught by the known-answer
# probe first, so this pins "a broken awk refuses", not each stage's own guard;
# those (`|| refuse_unscannable …`) are belt-and-braces behind the probe.
mkdir -p "$TMP/awkbroken"; printf '#!/bin/sh\nexit 3\n' > "$TMP/awkbroken/awk"; chmod +x "$TMP/awkbroken/awk"
_ab=$(printf '%s' "$(cmd "gh pr $MRG 84 --squash")" | PATH="$TMP/awkbroken:$PATH" bash "$HOOKS_DIR/$A" 2>&1 >/dev/null; echo "rc=$?")
case $_ab in *rc=2) PASS=$((PASS+1)) ;; *) FAIL=$((FAIL+1)); echo "FAIL [$A] #371 a broken awk must REFUSE a merge (got: $(printf '%s' "$_ab" | tail -1))" ;; esac
# Every refusal on the plain path, not three of them, must not advise --admin.
rm -f "$GH_FIXTURES/number"
no_admin_advice "$(cmd "gh pr $MRG --squash")"                                  "unresolvable-target refusal"
no_admin_advice "$(cmd "gh pr \$SUB 81")"                                       "opaque refusal"
no_admin_advice "$(cmd "gh pr $MRG \\\"\$PR\\\" --squash")"                     "unexpanded-selector refusal"
no_admin_advice "$(cmdq "gh api graphql -f query='mutation { ${MRG}PullRequest(input:{}) { x } }'")" "GraphQL refusal"
no_admin_advice "$(cmdq "bash -c \"gh pr $MRG 81\"")"                           "quoted-merge refusal"
no_admin_advice "$(cmd "gh pr $MRG 81 -R other/repo")"                          "cross-repo refusal"
no_admin_advice "$(cmd "gh api -X POST repos/o/r/${MRG}s -f base=main")"        "Merges-API refusal"
no_admin_advice "$(cmd "gh pr $MRG 84; gh pr $MRG 81")"                         "two-merges refusal"

# MUTANTS — each reverts one load-bearing piece of #371 in a COPY of the gate and
# must turn a case above red. The sed is verified to have changed the file first:
# a substitution that silently matched nothing proves nothing (OBS-211).
M371="$TMP/m371"; mkdir -p "$M371"
# The WHOLE hooks directory, not a hand-picked list. The first cut copied four
# files, per-pr-reviewer.sh could not find its own dependencies beside them, and
# every CODEX-VERDICT PR was refused as "required reviewer not established" — so
# a mutant that should have ALLOWED blocked instead and SURVIVED, and one that
# should have blocked was "killed" for the wrong reason. A copied guard runs
# degraded unless everything it reaches for is copied with it.
cp "$HOOKS_DIR"/*.sh "$HOOKS_DIR"/*.tsv "$M371/"
m371() { # m371 <label> <sed-expr> <payload> <exit-the-real-gate-gives> [marker]
  # With a 5th arg the kill signal is the RATCHET, not the exit code: the real
  # gate leaves no marker, and a mutant that arms one has changed the outcome.
  cp "$HOOKS_DIR/$A" "$M371/$A"; sed -i.bak -E "$2" "$M371/$A"
  if cmp -s "$M371/$A" "$M371/$A.bak"; then FAIL=$((FAIL+1)); echo "FAIL [$A] #371 mutant '$1': the sed matched nothing — the mutant is the original"; return; fi
  # A mutant that does not parse exits 2 for the wrong reason and would count as
  # killed whenever the real gate answers 0 (round-3 review).
  if ! bash -n "$M371/$A" 2>/dev/null; then FAIL=$((FAIL+1)); echo "FAIL [$A] #371 mutant '$1' does not parse — a syntax error is not a kill"; return; fi
  rm -f "$CLAUDE_PROJECT_DIR/.claude/pending-closeout"
  local got armed=0; got=$(printf '%s' "$3" | bash "$M371/$A" >/dev/null 2>&1; echo $?)
  [ -f "$CLAUDE_PROJECT_DIR/.claude/pending-closeout" ] && armed=1
  rm -f "$CLAUDE_PROJECT_DIR/.claude/pending-closeout"
  if [ -n "${5:-}" ]; then
    if [ "$armed" = 1 ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [$A] #371 mutant SURVIVED: $1 (no ratchet armed, same as the real gate)"; fi
  elif [ "$got" != "$4" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [$A] #371 mutant SURVIVED: $1 (exit $got, same as the real gate)"; fi
}
rm -f "$GH_FIXTURES/number" "$CLAUDE_PROJECT_DIR/.claude/declared-mode"; undeclare; : > "$GH_FIXTURES/aliases"
m371 "trigger re-narrowed to --admin" 's/^\[ "\$INV_KIND" = P \] && \[ "\$NOOP" = 1 \] && allow/[ "$ADMIN" = 1 ] || allow/' \
  "$(cmd "gh pr $MRG 81 --squash")" 2
m371 "condition 1 widened to every merge" 's/^BYPASS=0$/BYPASS=1/' \
  "$(cmd "gh pr $MRG 84 --squash")" 0
m371 "TAB no longer splits words (#342)" 's/c == "\\t" \|\| //' \
  "$(cmdm "gh	pr	$MRG 81")" 2
# Since #709 every backslash-newline is JOINED before the lexer runs, so the
# lexer's own continuation is reached only when the join is gone too: the mutant
# removes both (each alone is masked by the other).
m371 "backslash-newline ends the command instead of continuing it (#182), with the #709 join-first gone too" \
  's/i\+\+; if \(n2 == "\\n" \|\| n2 == ""\) continue/i++; if (n2 == "\\n" || n2 == "") { endseg(0); continue }/; s/^    J\*\) CMD=\$\{_bsnl#J\} ;;$/    J*) ;;/' \
  "$(cmdm "gh pr \\
$MRG 81")" 2
# One simple command carrying two merges (the second inside a quoted value):
# two separate commands would ALSO be refused by the one-command rule, and then
# this mutant could not show anything (round 3: it survived that way).
m371 "one-merge-per-command dropped (first invocation wins, as #306 had it)" \
  's/^N_INV=\$\(printf .*$/INVOCATIONS=$(printf "%s\\n" "$INVOCATIONS" | head -1); N_INV=1/' \
  "$(cmdq "gh pr $MRG 84 --squash --body \"gh pr $MRG 81\"")" 2
m371 "REST writes read as reads" 's/\$1 == "A" && \$4 == "1"/$1 == "A" \&\& $4 == "9"/' \
  "$(cmd "gh api -X PUT repos/{owner}/{repo}/pulls/81/$MRG")" 2
m371 "rigor:none plain merges re-arm the ratchet" 's/^if \[ "\$BYPASS" = 0 \] && \[ -n "\$\{NO_REVIEW_EXEMPT:-\}" \]; then/if false; then/' \
  "$(cmd "gh pr $MRG 85 --squash")" 0 marker
m371 "double quotes no longer protect a separator" 's/\{ mode = 2; inword = 1;/{ mode = 0; inword = 1;/' \
  "$(cmdq "gh pr $MRG --body \"a;b\" 84 --squash")" 0
m371 "quoted strings no longer re-lexed as code" 's/      if \(wq\) enq\(word\)/      if (0) enq(word)/' \
  "$(cmdq "echo \"gh pr $MRG 81 --squash\"")" 2
m371 "a -R value read as gh's command word" 's/if \(t == "-R" \|\| t == "--repo"\) \{ cross\(t " " w\[k\+1\]\); vskip\[k\+1\] = 1; k \+= 2; continue \}/if (t == "-R" || t == "--repo") { cross(t " " w[k+1]); k += 1; continue }/' \
  "$(cmd "gh -R pr pr $MRG 84")" 2
m371 "URL selector not compared with this checkout" 's#\*/pull/\*\)#*/NEVER/*)#' \
  "$(cmd "gh pr $MRG https://github.com/other/repo/pull/84")" 2
# NO MUTANT for the GH_REPO-typed-elsewhere text check, for the reason given for
# the view-disagreement check: GH_REPO set in a SEPARATE command is also refused
# by the one-command rule, and as a prefix of gh itself by the lexer's C marker,
# so removing the text check changes a message, never an exit (round 3: it
# survived). Its cases above assert the cross-repo message.
m371 "size bound removed" 's/-gt 65536 \]; then/-gt 999999999 ]; then/' \
  "$(cmd "$(printf "gh api -X GET repos/o/r/pulls/1/$MRG gh pr view $MRG %.0s" $(seq 1 4000))")" 2
m371 "one-plain-command rule removed" 's/^if \[ "\$NSEG" -ne 1 \] \|\| \[ "\$\{INV_FIRST:-0\}" != 1 \]; then/if false; then/' \
  "$(cmd "cd ../other && gh pr $MRG 84 --squash")" 2
# Since #809 the old payload (gh pr m`erge 81, a merge under BOTH readings) can
# no longer show the mutant. The kill is the other direction: a Windows path is a
# literal command word to PowerShell, and read with bash rules its backslashes
# make it a word the gate cannot read, on a line that names merge: refused.
m371 "the PowerShell tool read with bash rules" 's/&& VIEW=1$/\&\& VIEW=0/' \
  "$(cmdps "C:\\tools\\git.exe merge --ff-only origin/main")" 0
m371 "comments read as code" 's/if \(c == "#" && !inword\)/if (0)/' \
  "$(cmd "echo ok # gh pr $MRG 84")" 0
m371 "-R after the subcommand ignored" 's/^    -R\|--repo\) CROSS_TAIL="\$TOK"; SKIP_NEXT=1 ;;/    -R|--repo) SKIP_NEXT=1 ;;/' \
  "$(cmd "gh pr $MRG 84 -R other/repo")" 2
m371 "every heredoc consumer treated as a data sink" 's/function sink\(w\) \{ return \(w ~/function sink(w) { return 1 || (w ~/' \
  "$(cmdm "$(printf 'gh pr view 84 --json mergeable; bash %sEOF\n./deploy.sh\nEOF' "$LT2")")" 2
m371 "the letters gh read as the gh program" 's/^if \[ "\$_esc" = 1 \] \|\| printf .%s. "\$CMD_UNQ" \| grep -Eiq .*; then$/if printf x | grep -q x; then/' \
  "$(cmdm "$(printf 'python - %sEOF\nprint("through the high road")\nEOF' "$LT2")")" 0
m371 "redirection words read as command words" 's/else if \(!wq && word ~ \/\^\[0-9\]\*\(<\|>\|&>\)\/\)/else if (0)/' \
  "$(cmd "gh 2>/dev/null pr $MRG 85 --squash")" 0
m371 "flags before the subcommand dropped from the walk" 's/if \(m == j \|\| m == k\) continue;/if (m <= k) continue;/' \
  "$(cmd "gh pr --adm""in $MRG 84")" 2
m371 "merge value flags before the subcommand not skipped" 's/if \(valflag\(t\)\) \{ vskip\[k\+1\] = 1; k \+= 2; continue \}/if (0) {}/' \
  "$(cmd "gh pr -t subject $MRG 81")" 2
# Since the #809 sweep a brace group as the program ({g,}h) is also an unreadable
# command word, so that payload no longer shows this mutant; a brace in a gh api
# argument is refused by this check alone.
m371 "expansion syntax in a merge command allowed" 's/^if \[ -n "\$_ex" \] && printf/if false \&\& printf/' \
  "$(cmd "gh api repos/o/{a,b}")" 2
m371 "a run-time-expanded merge token read as literal" 's/^  case \$TOK in \*.\$.\*\|\*.`.\*\)$/  case $TOK in NEVERMATCH)/' \
  "$(cmd "gh pr $MRG 84 \${X:- --adm""in}")" 2
m371 "a REST write with no readable endpoint allowed" 's/if \(ep == ""\) \{ out\("O"/if (0) { out("O"/' \
  "$(cmdq "gh api -X PUT \"\$(printf %s repos/o/r/pulls/81/$MRG)\"")" 2
m371 "a redirection glued to a word no longer splits it" 's/if \(\(c == "<" \|\| c == ">"\) && inword && !wq && word !~ \/\^\[0-9\]\*\[<>&\]\*\$\/\) endword\(\)/if (0) endword()/' \
  "$(cmd "gh pr $MRG>/dev/null 81 --squash")" 2
m371 "GraphQL query the gate cannot read treated as a read" 's/else if \(gopq\) out/else if (0) out/' \
  "$(cmdq "gh api graphql -f query=\"\$Q\"")" 2
# RETIRED (#809 sweep): "ANSI-C quoting early-allowed by the pre-screen" is an
# equivalent mutant now. A $'...' that reaches a gh merge is either a command
# word (the unreadable-word scan arms), after a literal gh (gh_invoked arms), or
# fed to a shell, which names it a code sink; dropping $_esc from the early
# allow changes no exit. Tried: the all-escapes merge, bash <<< $'...', printf
# $'...' | bash, echo $'...' | sh, git $'\x6d\x65rge'.
m371 "a command word cut off by a substitution ignored" 's/if \(!k\) \{ if \(bt\) out/if (!k) { if (0) out/' \
  "$(cmd "gh pr \`printf $MRG\` 81")" 2
m371 "--auto no longer refused" 's/^if \[ "\$INV_KIND" = P \] && \[ "\$AUTO" = 1 \] && \[ "\$AUTO_QUEUE" = 0 \]; then$/if false; then/' \
  "$(cmd "gh pr $MRG 85 --auto --squash")" 2
m371 "only the first heredoc opener on a line checked" 's/^        rest = post$/        rest = ""/' \
  "$(cmdm "$(printf 'cat %sA; bash %sB\ngh pr list\nA\necho hi\nB' "$LT2" "$LT2")")" 2
m371 "ANSI-C quoting does not arm the heredoc check" 's/^if \[ "\$_esc" = 1 \] \|\| printf/if false \&\& [ "$_esc" = 1 ] || printf/' \
  "$(cmdm "$(printf 'bash %sEOF\n%s\nEOF' "$LT2" "$_ac")")" 2
m371 "a gh word that is not a built-in allowed" 's/else \{ if \(!nbad\) nbadw = cmdw; nbad\+\+ \}/else { }/' \
  "$(cmd 'gh land 84')" 2
m371 "gh inside an interpreter string allowed" 's/if \(qgh && sawinterp\) print "I"/if (0) print "I"/' \
  "$(cmdm 'bash -c "gh pm 81"')" 2
m371 "the data-program exemption kept under an interpreter" 's/else if \(ndat && sawinterp\) print/else if (0) print/' \
  "$(cmd 'echo gh pm 81 | bash')" 2
m371 "the pre-screen blind to gh before punctuation" 's/\*\[gG\]\[hH\]\[!A-Za-z0-9_\.\/-\]\*\|\*\[gG\]\[hH\]\|/*[gG][hH][[:space:]]*|/' \
  "$(cmdm "python3 -c \"import subprocess; subprocess.run(('gh','pm','81'))\"")" 2
clear_markers; rm -f "$GH_FIXTURES"/* "$CLAUDE_PROJECT_DIR/.claude/declared-mode"; undeclare

# settings registration: both real settings files parse AND wire SessionStart(compact) → postcompact-contract.sh
for SF in "$HOOKS_DIR/../settings.json" "$HOOKS_DIR/settings-fragment.json"; do
  # A native-Windows python cannot open an MSYS-style /c/... path; translate.
  SFP="$SF"; command -v cygpath >/dev/null 2>&1 && SFP=$(cygpath -m "$SF")
  # settings-fragment.json is a CANON-repo vending artifact, not a vended-project
  # one. Asserting on it unconditionally made this suite exit 1 by design in every
  # consuming repo (mis-reported as a "Windows skip") — a suite that always fails
  # cannot gate anything. Skip what this repo legitimately does not carry.
  [ -f "$SF" ] || continue
  [ -n "$PY" ] || continue
  if "$PY" -c "
import json,sys
d=json.load(open('$SFP'))
h=d.get('hooks',d)
ok=any(e.get('matcher')=='compact' and any('postcompact-contract.sh' in k.get('command','') for k in e.get('hooks',[])) for e in h.get('SessionStart',[]))
sys.exit(0 if ok else 1)"; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL settings registration — $SF missing SessionStart(compact) → postcompact-contract.sh"
  fi
done

# ---- #309: every PreToolUse GUARD must match the whole executor set ----------
# A PreToolUse matcher matches the TOOL NAME, not the command. Canon's four
# guards matched a bare `Bash`, so the same `git`/`gh` command issued through any
# other shell-executing tool never reached them — they did not fail open, they
# were never consulted. Canon develops on win32 with PowerShell primary and runs
# `gh` through Monitor routinely in its own sessions, so this was live HERE, not
# theoretical. Found by LiquidAcre, whose live settings were already hardened
# while canon's were not; the vended fragment carried canon's weaker version, so
# a fork that fixed it locally would have had the fix REVERTED by the next sync.
#
# Widening is safe because no guard reads the tool name — all four parse
# tool_input.command and exit 0 silently when there is none (verified). Matching
# EVERY tool was measured and rejected: ~960ms of process spawn across the four
# guards, charged to every Read/Edit/Grep (#290).
#
# Both files are asserted because the DIVERGENCE is what shipped the weaker
# install source: canon's live config and the thing forks install from must not
# disagree about what a guard covers.
EXEC_TOOLS="Bash PowerShell Monitor"
for SF in "$HOOKS_DIR/../settings.json" "$HOOKS_DIR/settings-fragment.json"; do
  SFP="$SF"; command -v cygpath >/dev/null 2>&1 && SFP=$(cygpath -m "$SF")
  [ -f "$SF" ] || continue
  [ -n "$PY" ] || continue
  for _tool in $EXEC_TOOLS; do
    if "$PY" -c "
import json,sys
d=json.load(open('$SFP'))
h=d.get('hooks',d)
# Every PreToolUse entry that registers one of the four command-parsing guards
# must name this tool in its matcher.
guards=('git-doctrine-guard.sh','admin-merge-gate.sh','worktree-hygiene-guard.sh','pre-merge-requirements.sh')
bad=[e.get('matcher') for e in h.get('PreToolUse',[])
     if any(g in k.get('command','') for k in e.get('hooks',[]) for g in guards)
     and '$_tool' not in (e.get('matcher') or '')]
sys.exit(1 if bad else 0)"; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [#309] $SF — a PreToolUse guard's matcher does not cover '$_tool'; the same command through that tool never reaches the guard"
    fi
  done
done

# A bare "Bash" matcher on a guard is the exact regression this closes. Asserted
# separately so the failure NAMES the cause rather than only the missing tool.
for SF in "$HOOKS_DIR/../settings.json" "$HOOKS_DIR/settings-fragment.json"; do
  SFP="$SF"; command -v cygpath >/dev/null 2>&1 && SFP=$(cygpath -m "$SF")
  [ -f "$SF" ] || continue
  [ -n "$PY" ] || continue
  if "$PY" -c "
import json,sys
d=json.load(open('$SFP'))
h=d.get('hooks',d)
guards=('git-doctrine-guard.sh','admin-merge-gate.sh','worktree-hygiene-guard.sh','pre-merge-requirements.sh')
bare=[e for e in h.get('PreToolUse',[])
      if any(g in k.get('command','') for k in e.get('hooks',[]) for g in guards)
      and (e.get('matcher') or '')=='Bash']
sys.exit(1 if bare else 0)"; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [#309] $SF — a guard is still matched on a bare 'Bash' (the #309 regression)"
  fi
done

# ---- context-nudge.sh: REMOVED (LC-6) -----------------------------------------
# The hook estimated transcript size each turn and nudged toward a handoff past
# ~65%. Deleted per Charlie: Claude Code exposes no exact context-% event, so it
# was a heuristic sitting next to the human's exact meter — and it had already
# needed one calibration fix (hooks-guardrails 1.7, the 1M-window %). It paid a
# per-turn cost on every session to approximate a number already on screen.
#
# A deletion whose only "test" is the deleted test is unverified. So the old
# registration assertion is INVERTED rather than removed: it now proves the
# wiring is ABSENT from both settings files, and re-adding the hook reddens the
# suite. That is the direction that can fail (patterns/definition-of-done.md —
# a gate that cannot fail is not a gate).
#
# The 9 behavioural cases went with the hook. The /handoff CAPTURE is unaffected
# and still covered by its own skill; only the unsolicited prompting is gone.
for SF in "$HOOKS_DIR/../settings.json" "$HOOKS_DIR/settings-fragment.json"; do
  SFP="$SF"; command -v cygpath >/dev/null 2>&1 && SFP=$(cygpath -m "$SF")
  [ -f "$SF" ] || continue
  [ -n "$PY" ] || continue
  if "$PY" -c "
import json,sys
d=json.load(open('$SFP')); h=d.get('hooks',d)
gone = not any(any('context-nudge' in k.get('command','') for k in e.get('hooks',[]))
               for e in h.get('UserPromptSubmit',[]))
sys.exit(0 if gone else 1)"; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL context-nudge UNREGISTRATION — $SF still wires UserPromptSubmit -> context-nudge.sh (LC-6 deleted it)"
  fi
done
# and the file itself must be gone — unregistering while leaving the script on
# disk is the half-done state this case exists to catch.
if [ ! -e "$HOOKS_DIR/context-nudge.sh" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL context-nudge.sh still exists on disk (LC-6 deleted it)"; fi

# registration (RA-07 #105): both settings files wire UserPromptSubmit -> capture-correction.sh
# — a misspelled matcher/path would mean the hook never fires and corrections are never
# captured (the registered-but-never-fires gap the hooks-guardrails pattern warns about).
for SF in "$HOOKS_DIR/../settings.json" "$HOOKS_DIR/settings-fragment.json"; do
  SFP="$SF"; command -v cygpath >/dev/null 2>&1 && SFP=$(cygpath -m "$SF")
  [ -f "$SF" ] || continue
  [ -n "$PY" ] || continue
  if "$PY" -c "
import json,sys
d=json.load(open('$SFP')); h=d.get('hooks',d)
ok=any(any('capture-correction.sh' in k.get('command','') for k in e.get('hooks',[])) for e in h.get('UserPromptSubmit',[]))
sys.exit(0 if ok else 1)"; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL capture-correction registration — $SF missing UserPromptSubmit → capture-correction.sh"
  fi
done

# ---- workflow-script parse check ------------------------------------------------
# The option-A batch on PR #28 shipped a close-out.js with an unescaped
# apostrophe inside a single-quoted string — nothing deterministic parsed
# workflow scripts, so it merged broken. This check wraps each script the way
# the harness does (async fn context; export-meta stripped) and parses it.
if command -v bun >/dev/null 2>&1; then
  WF_DIR="$HOOKS_DIR/../workflows"
  for WF in "$WF_DIR"/*.js; do
    [ -f "$WF" ] || continue
    [ -n "$PY" ] || continue
    "$PY" - "$WF" "$TMP" <<'PYEOF'
import re, sys
src = open(sys.argv[1]).read()
body = re.sub(r'export const meta = \{.*?\n\}\n', '', src, flags=re.S)
open(sys.argv[2] + '/wf-parse.js', 'w').write(
    'async function __wf(agent,pipeline,parallel,phase,log,args,budget,workflow){\n' + body + '\n}')
PYEOF
    if bun x esbuild "$TMP/wf-parse.js" --outfile=/dev/null >/dev/null 2>&1; then
      PASS=$((PASS+1))
    else
      FAIL=$((FAIL+1)); echo "FAIL workflow-script parse: $(basename "$WF")"
    fi
  done
else
  echo "note: bun not found — workflow-script parse check skipped"
fi

# ---- close-out.js CLOSEOUT-MODE (#139): filer mode + effort selection -------------
CLOSEOUT_EMITTER="$HOOKS_DIR/../workflows/close-out.js"
# (A) the node-sliceable pure region markers exist.
if grep -q 'CLOSEOUT-MODE-PURE-START' "$CLOSEOUT_EMITTER" && grep -q 'CLOSEOUT-MODE-PURE-END' "$CLOSEOUT_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [close-out.js] #139: CLOSEOUT-MODE-PURE region markers missing"; fi
# (A2) the agent's effort is WIRED through closeoutPlan, not a bare metaChore ternary —
# so filer mode actually drops effort to low (a source-grep guards the seam).
if grep -q 'effort: plan.effort' "$CLOSEOUT_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [close-out.js] #139: agent effort not wired through closeoutPlan (plan.effort)"; fi
# (A3) the `mode: plan.mode` return seam is wired through the pure region (not re-inlined),
# so dropping the diagnostic mode field (the silent-derive-fallback signal) is caught —
# mirrors the effort-seam guard above (review NOTE: the mode computation is tested, but
# the return wiring was unguarded).
if grep -q 'mode: plan.mode' "$CLOSEOUT_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [close-out.js] #139: mode not wired through closeoutPlan (plan.mode)"; fi

# ---- LC-8 seam guards (no behavioural surface: one is prompt text, one is a
#      comparison whose inputs the fake gh shim cannot produce) -----------------
# (i) codex-review.js must decide ran/stalled on POSITIVE EVIDENCE, not the exit
# code. It previously mapped "codex reported nothing" to {ran:true, findings:[]},
# so a codex that exited 0 having analyzed NOTHING (the known stall) was
# indistinguishable from a genuinely clean review and produced a GREEN gate —
# exactly how a skipped AUTH gate ships.
CXR="$HOOKS_DIR/../workflows/codex-review.js"
if grep -q 'no analysis emitted (stall)' "$CXR"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] LC-8: stall is not distinguished from a clean review — exit 0 with no analysis would read as a pass"; fi
# (i-b) BOTH verifier prompts refute on severity only BELOW Critical/High (codex r3
# on #660). A refutation drops the finding, so a security Critical a verifier
# calls "really a High" must stay confirmed; the 1.5 security prompt said only
# "the severity is inflated", and that one word cleared gating findings.
if [ "$(grep -ci 'inflated below Critical/High' "$CXR")" -ge 2 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [codex-review.js] a verifier prompt refutes on ANY severity inflation — a Critical downgraded to High would stop gating"; fi
# (ii) NO-DELTA CARRY — real behavioural coverage. This is the only change that
# RELAXES a merge gate, so a source-grep guard is not enough: a first attempt
# guarded it by grep alone and a mutation making the carry UNCONDITIONAL (review
# freshness fully disabled) left the suite green. The carry body was never
# executed at all, because the SHARED gh shim cannot serve `--json baseRefName`.
# So: a real temp git repo + a DEDICATED gh that answers baseRefName, mirroring
# the flag-sensitive-shim technique used for the #119 rigor glue above.
if command -v git >/dev/null 2>&1; then
  ND="$TMP/nodelta"; NDR="$ND/repo"
  mkdir -p "$NDR"
  ( cd "$NDR" && git init -q && git config user.email t@t && git config user.name t \
    && echo base > a.txt && git add a.txt && git commit -qm base \
    && git branch -M main \
    && git checkout -qb feat && echo feat > b.txt && git add b.txt && git commit -qm feat ) >/dev/null 2>&1
  ND_REVIEWED=$( cd "$NDR" && git rev-parse HEAD )
  # A local ref standing in for origin/main, then a base advance + merge: the head
  # MOVES while the branch's own contribution vs base is unchanged.
  ( cd "$NDR" && git update-ref refs/remotes/origin/main "$(git rev-parse main)" \
    && git checkout -q main && echo other > c.txt && git add c.txt && git commit -qm other \
    && git update-ref refs/remotes/origin/main "$(git rev-parse main)" \
    && git checkout -q feat && git merge -q --no-edit origin/main ) >/dev/null 2>&1
  ND_UPDATED=$( cd "$NDR" && git rev-parse HEAD )
  ( cd "$NDR" && echo sneaky >> b.txt && git commit -qam sneaky ) >/dev/null 2>&1
  ND_CHANGED=$( cd "$NDR" && git rev-parse HEAD )
  # Dedicated gh: serves baseRefName + headRefOid + a clean verdict comment. The
  # head SHA it reports is scripted per-case via $ND_HEAD.
  NDGH="$ND/bin"; mkdir -p "$NDGH"
  ND_RULES=$(cd "$HOOKS_DIR" && pwd); export ND_RULES
  cat > "$NDGH/gh" <<'NDEOF'
#!/bin/bash
for a in "$@"; do case "$a" in baseRefName) echo "main"; exit 0 ;; headRefOid) echo "$ND_HEAD"; exit 0 ;; esac; done
# 1.18 (#654): the AUTH-CRITICAL check reads the PR base's rules on EVERY path, and
# an unreadable base pins the security review to the head, so a carried verdict
# would refuse for that reason instead of its subject. The base served here is a
# commit holding the real rules, made once per repo OUTSIDE every branch
# (refs/test/rules), so no fixture's history, diff or patch-id changes; the diff
# is the one ordinary file the list below names.
for a in "$@"; do case "$a" in
  baseRefOid)
    R=$(git -C "$CLAUDE_PROJECT_DIR" rev-parse -q --verify refs/test/rules 2>/dev/null) || {
      I="$(git -C "$CLAUDE_PROJECT_DIR" rev-parse --absolute-git-dir)/rules-index"; rm -f "$I"
      for f in route-from-diff.sh route-table.tsv hands-on.tsv; do
        B=$(git -C "$CLAUDE_PROJECT_DIR" hash-object -w "$ND_RULES/$f") || exit 1
        GIT_INDEX_FILE="$I" git -C "$CLAUDE_PROJECT_DIR" update-index --add --cacheinfo "100644,$B,.claude/hooks/$f" || exit 1
      done
      T=$(GIT_INDEX_FILE="$I" git -C "$CLAUDE_PROJECT_DIR" write-tree) && rm -f "$I" \
        && R=$(git -C "$CLAUDE_PROJECT_DIR" -c user.name=t -c user.email=t@t commit-tree "$T" -m rules) \
        && git -C "$CLAUDE_PROJECT_DIR" update-ref refs/test/rules "$R" || exit 1
    }
    echo "$R"; exit 0 ;;
  diff) printf 'diff --git a/src/lib/nd.ts b/src/lib/nd.ts\n+++ b/src/lib/nd.ts\n+x\n'; exit 0 ;;
esac; done
# #479: the changed-file list (REST), answered as the gate's --jq renders it —
# one ordinary file, so the rigor floor derives and these cases reach 4c.
for a in "$@"; do case "$a" in */pulls/*/files*) printf 'src/lib/nd.ts\t\n'; exit 0 ;; */pulls/[0-9]*) echo 1; exit 0 ;; esac; done
# LCX 1.8a: a FAILED gh read now refuses the merge, so these cases need real
# answers where they used to lean on failures: a green check, the comments in
# GitHub's shape (run through the gate's own -q filter by a real jq, posted by
# the repo owner), and that owner's permission.
for a in "$@"; do case "$a" in */collaborators/fixture-owner/permission) echo admin; exit 0 ;; esac; done
JQF=""; prev=""; for a in "$@"; do [ "$prev" = -q ] && JQF="$a"; prev="$a"; done
for a in "$@"; do [ "$a" = "comments" ] && {
  "$GH_SHIM_JQ" -Rs '{comments: [{author: {login: "fixture-owner"}, authorAssociation: "OWNER", body: .}]}' "$ND_COMMENTS" \
    | "$GH_SHIM_JQ" -r "$JQF" | tr -d '\r'; exit "${PIPESTATUS[1]}"; }; done
for a in "$@"; do [ "$a" = "checks" ] && { printf 'pass\tci\n'; exit 0; }; done
exit 1
NDEOF
  chmod +x "$NDGH/gh"
  # A verdict block targeting the REVIEWED sha, claiming enough rigor to reach 4c.
  ND_COMMENTS="$ND/comments"
  printf '<!-- REVIEW-VERDICT v1\nroute: unspecified\nrigor: full\ncodex: true\ntargetSHA: %s\nverdict: PASS\n-->\n' "$ND_REVIEWED" > "$ND_COMMENTS"
  nd_case() { # nd_case <head-sha> <want-exit> <label>
    local head="$1" want="$2" label="$3" got
    rm -rf "$NDR/.claude/pending-closeout" "$NDR/.git/lettuce/pending-closeout.d"   # a marker (legacy or repo-level) armed by the previous case is not the behaviour under test
    ( cd "$NDR" && printf '%s' "$(cmd 'gh pr merge 70 --admin')" \
      | PATH="$NDGH:$PATH" CLAUDE_PROJECT_DIR="$NDR" ND_HEAD="$head" ND_COMMENTS="$ND_COMMENTS" \
        bash "$HOOKS_DIR/$A" >/dev/null 2>&1 )
    got=$?
    if [ "$got" -eq "$want" ]; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [admin-merge-gate.sh] LC-8 no-delta: $label (want exit $want, got $got)"; fi
  }
  mkdir -p "$NDR/.claude" && declare_ok
  # 1. Pure branch update: head moved, own diff byte-identical -> CARRY (exit 0).
  nd_case "$ND_UPDATED" 0 "pure branch update carries the verdict"
  # 2. Real content change after the review -> the relaxation must NOT apply.
  nd_case "$ND_CHANGED" 2 "a real content change still BLOCKS as stale"
  # 3. Base ref absent locally -> fails CLOSED. HONEST COVERAGE NOTE: these two
  #    cases assert fail-closed BEHAVIOUR generally; they do NOT isolate any single
  #    precondition. Review demonstrated by mutation that each of the four
  #    preconditions can be deleted individually with the suite still green,
  #    because the downstream exit-status guard also catches these scenarios. The
  #    earlier comment here claimed to cover the cat-file band specifically — that
  #    claim was false and is removed rather than restated. Case 5 is the one that
  #    isolates the exit-status guard; the precondition band remains covered only
  #    in aggregate.
  ( cd "$NDR" && git update-ref -d refs/remotes/origin/main ) >/dev/null 2>&1
  nd_case "$ND_CHANGED" 2 "unresolvable base ref fails CLOSED (cat-file precondition)"
  nd_case "$ND_UPDATED" 2 "unresolvable base ref blocks even a genuine no-op (cannot verify)"
  # 5. THE EXIT-STATUS GUARD, isolated. All three refs resolve, so every cat-file
  #    precondition PASSES — but `git diff A...B` still fails (exit 128, "no merge
  #    base") on unrelated histories. Without the OLD_RC/NEW_RC check both diffs
  #    emit nothing, hash to the SAME constant (shasum of empty input is not
  #    empty), compare equal, and the gate carries a stale verdict onto a head
  #    whose content genuinely changed. Reachable in the wild via a SHALLOW clone
  #    — the default `actions/checkout` shape — not just an exotic orphan branch.
  NDO="$ND/orphan"
  mkdir -p "$NDO"
  ( cd "$NDO" && git init -q && git config user.email t@t && git config user.name t \
    && echo m > m.txt && git add m.txt && git commit -qm main && git branch -M main \
    && git update-ref refs/remotes/origin/main "$(git rev-parse main)" \
    && git checkout -q --orphan feat && git rm -rqf . 2>/dev/null \
    && echo o > o.txt && git add o.txt && git commit -qm orphan ) >/dev/null 2>&1
  NDO_REVIEWED=$( cd "$NDO" && git rev-parse HEAD )
  ( cd "$NDO" && echo more >> o.txt && git commit -qam changed ) >/dev/null 2>&1
  NDO_HEAD=$( cd "$NDO" && git rev-parse HEAD )
  mkdir -p "$NDO/.claude" && declare_ok
  NDO_COMMENTS="$ND/comments-orphan"
  printf '<!-- REVIEW-VERDICT v1\nroute: unspecified\nrigor: full\ncodex: true\ntargetSHA: %s\nverdict: PASS\n-->\n' "$NDO_REVIEWED" > "$NDO_COMMENTS"
  ( cd "$NDO" && printf '%s' "$(cmd 'gh pr merge 71 --admin')" \
    | PATH="$NDGH:$PATH" CLAUDE_PROJECT_DIR="$NDO" ND_HEAD="$NDO_HEAD" ND_COMMENTS="$NDO_COMMENTS" \
      bash "$HOOKS_DIR/$A" >/dev/null 2>&1 )
  ndo_got=$?
  if [ "$ndo_got" -eq 2 ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [admin-merge-gate.sh] LC-8 no-delta: a FAILING git diff (refs resolve, no merge base) must fail CLOSED, not carry (want exit 2, got $ndo_got)"; fi
  # 5b. THE CODEX PATH carries too. The carry was first added only to the
  #     REVIEW-VERDICT stale guard, so a PR reviewed by /codex-review still
  #     blocked as stale after a pure branch update — the exact friction the carry
  #     removes, on the path doctrine names as the per-PR reviewer for model-①
  #     forks. Both guards now share no_delta_carry(), and BOTH need positive
  #     coverage: mutating the codex call site to `if false` (i.e. deleting the
  #     feature) left the suite green, because nd_case posts only REVIEW-VERDICT
  #     blocks and the shared shim cannot serve --json baseRefName. Same standard
  #     this block states above — a relaxation needs a case that FAILS without it.
  # Cases 3/4 above DELETE refs/remotes/origin/main to exercise the precondition,
  # so restore it before driving the codex path — without it the carry cannot
  # derive and these cases would block for the wrong reason (a test passing, or
  # failing, for a reason other than its subject is the trap this suite keeps
  # hitting).
  ( cd "$NDR" && git update-ref refs/remotes/origin/main "$(git rev-parse main)" ) >/dev/null 2>&1
  ND_CX="$ND/comments-codex"
  printf '<!-- CODEX-VERDICT v1\nroute: STANDARD FEATURE\ncodex: true\ncritical: 0\nhigh: 0\nverifiers: 3\neffort: xhigh\nsecurity_review: xhigh\ntargetSHA: %s\nverdict: PASS\n-->\n' "$ND_REVIEWED" > "$ND_CX"
  ndcx_case() { # ndcx_case <head-sha> <want-exit> <label>
    local head="$1" want="$2" label="$3" got
    rm -rf "$NDR/.claude/pending-closeout" "$NDR/.git/lettuce/pending-closeout.d"   # a marker (legacy or repo-level) armed by the previous case is not the behaviour under test
    local err
    err=$( cd "$NDR" && printf '%s' "$(cmd 'gh pr merge 72 --admin')" \
      | PATH="$NDGH:$PATH" CLAUDE_PROJECT_DIR="$NDR" ND_HEAD="$head" ND_COMMENTS="$ND_CX" \
        bash "$HOOKS_DIR/$A" 2>&1 >/dev/null )
    got=$?
    if [ "$got" -eq "$want" ]; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [admin-merge-gate.sh] LC-8 codex carry: $label (want exit $want, got $got)"
      [ -n "$err" ] && printf '%s\n' "$err" | head -3 | sed 's/^/       | /'; fi
  }
  ndcx_case "$ND_UPDATED" 0 "pure branch update carries the CODEX verdict"
  ndcx_case "$ND_CHANGED" 2 "a real content change still BLOCKS a stale CODEX verdict"

  # 7. THE PATCH-ID RULE (MERGE-GATE-REREVIEW-01). update-branch merges base in.
  #    When base inserted lines ABOVE the PR's hunk in a shared file, every hunk
  #    header shifts, the byte rule sees a change, and the verdict went stale.
  #    One fixture per scenario. Each scenario branches base (m-<name>) and the
  #    head (h-<name>) from the same two commits, so no case inherits another's
  #    state. Edits use awk, not `sed 1i` (GNU-only; DOCTRINE §18).
  NP="$ND/patchid"; mkdir -p "$NP"
  ( cd "$NP" && git init -q && git config user.email t@t && git config user.name t \
    && awk 'BEGIN{for(i=1;i<=20;i++)print "L"i}' > s.txt && git add s.txt && git commit -qm base \
    && git branch -M main && git checkout -qb feat \
    && awk '{if($0=="L15")$0="PR"}1' s.txt > s.tmp && mv s.tmp s.txt && git commit -qam pr ) >/dev/null 2>&1
  NP_BASE=$(git -C "$NP" rev-parse main); NP_REV=$(git -C "$NP" rev-parse feat)
  NP_TOP='NR==1{for(i=1;i<=5;i++)print "M"i}1'   # base inserts 5 lines above the hunk
  # np_update <name> <from> <awk on base's s.txt> [awk applied INSIDE the merge]
  # The 4th argument makes an evil merge: content changed by the merge commit
  # itself. The merge-tree check rejects every such merge BEFORE any patch-id
  # is computed (13a2174), so an evil-merge case exercises that check, not the
  # patch-id comparison. patch-id's own sensitivity is pinned by the CLEAN-merge
  # cases (ctx, ws, fnhdr), which only the later checks can block (codex r5).
  np_update() {
    local name="$1" from="$2" mawk="$3" evil="${4:-}"   # run.sh is set -u
    ( cd "$NP" && git checkout -q -b "m-$name" "$NP_BASE" \
      && awk "$mawk" s.txt > s.tmp && mv s.tmp s.txt && git commit -qam "base $name" \
      && git checkout -q -b "h-$name" "$from" \
      && if [ -n "$evil" ]; then git merge -q --no-commit "m-$name" \
           && awk "$evil" s.txt > s.tmp && mv s.tmp s.txt && git add s.txt && git commit -qm "evil $name"
         else git merge -q --no-edit "m-$name"; fi ) >/dev/null 2>&1
  }
  np_update top     "$NP_REV" "$NP_TOP"
  np_update ctx     "$NP_REV" '{if($0=="L12")$0="L12-base"}1'            # base edits a CONTEXT line of the PR hunk
  # base renames L11, the line git prints as the hunk's header text, just OUTSIDE
  # the context window: patch-id cannot see it (codex review of #436).
  np_update fnhdr   "$NP_REV" '{if($0=="L11")$0="L11-renamed"}1'
  np_update content "$NP_REV" "$NP_TOP" '{if($0=="PR")$0="PR-changed"}1'
  np_update ws      "$NP_REV" '{if($0=="L12")$0="  L12"}1'              # base re-indents a CONTEXT line: --stable misses this
  # A PR commit and its revert after review, then the same update: net diff and
  # patch-id are unchanged, but it is not a pure update.
  ( cd "$NP" && git checkout -q -b rv "$NP_REV" \
    && awk '{if($0=="PR")$0="X"}1' s.txt > s.tmp && mv s.tmp s.txt && git commit -qam x \
    && git revert --no-edit HEAD ) >/dev/null 2>&1   # no -q: revert rejects it, and the fixture silently kept X
  np_update revert "$(git -C "$NP" rev-parse rv)" "$NP_TOP"
  # An EMPTY contribution on both sides.
  ( cd "$NP" && git checkout -q -b empty "$NP_BASE" && git commit -q --allow-empty -m empty ) >/dev/null 2>&1
  NP_EREV=$(git -C "$NP" rev-parse empty)
  np_update empty "$NP_EREV" "$NP_TOP"
  mkdir -p "$NP/.claude" && declare_ok
  NP_RV="$ND/comments-np"; NP_EV="$ND/comments-np-empty"; NP_CX="$ND/comments-np-codex"
  printf '<!-- REVIEW-VERDICT v1\nroute: unspecified\nrigor: full\ncodex: true\ntargetSHA: %s\nverdict: PASS\n-->\n' "$NP_REV"  > "$NP_RV"
  printf '<!-- REVIEW-VERDICT v1\nroute: unspecified\nrigor: full\ncodex: true\ntargetSHA: %s\nverdict: PASS\n-->\n' "$NP_EREV" > "$NP_EV"
  printf '<!-- CODEX-VERDICT v1\nroute: STANDARD FEATURE\ncodex: true\ncritical: 0\nhigh: 0\nverifiers: 3\neffort: xhigh\nsecurity_review: xhigh\ntargetSHA: %s\nverdict: PASS\n-->\n' "$NP_REV" > "$NP_CX"

  # Fixture preconditions. If a merge conflicted or a scenario failed to build,
  # every case below would pass or fail for a reason other than its subject.
  np_ok=1
  for _b in m-top h-top m-ctx h-ctx m-fnhdr h-fnhdr m-content h-content m-ws h-ws m-revert h-revert m-empty h-empty; do
    git -C "$NP" rev-parse -q --verify "refs/heads/$_b" >/dev/null 2>&1 || { np_ok=0; echo "FAIL [admin-merge-gate.sh] patch-id fixture: branch $_b was not built"; }
  done
  # Every head must be a real merge. A failed merge leaves h-<name> on its
  # starting commit, and the case then blocks for the wrong reason.
  for _b in top ctx fnhdr content ws revert empty; do
    git -C "$NP" rev-parse -q --verify "h-$_b^2" >/dev/null 2>&1 || { np_ok=0; echo "FAIL [admin-merge-gate.sh] patch-id fixture: h-$_b is not a merge commit"; }
  done
  # The revert fixture must be net-zero, or its case tests a content change.
  [ "$(git -C "$NP" rev-parse "rv^{tree}")" = "$(git -C "$NP" rev-parse "$NP_REV^{tree}")" ]     || { np_ok=0; echo "FAIL [admin-merge-gate.sh] patch-id fixture: the PR commit + revert is not net-zero"; }
  git -C "$NP" update-ref refs/remotes/origin/main "$(git -C "$NP" rev-parse m-top)"
  # The byte rule must NOT be what carries case A, or case A proves nothing.
  if [ "$(git -C "$NP" diff "origin/main...$NP_REV")" = "$(git -C "$NP" diff "origin/main...h-top")" ]; then
    np_ok=0; echo "FAIL [admin-merge-gate.sh] patch-id fixture: the shifted-hunk diffs are byte-identical, so the byte rule would carry and the patch-id rule is never reached"; fi
  [ "$np_ok" -eq 1 ] && PASS=$((PASS+1)) || FAIL=$((FAIL+1))

  # np_case <scenario> <want-exit> <label> [hooks-dir] [PATH prefix] [comments] [stderr must contain]
  np_case() {
    local sc="$1" want="$2" label="$3" hd="${4:-$HOOKS_DIR}" pre="${5:-}" cm="${6:-$NP_RV}" needle="${7:-}" got err
    local R="${NP_REPO:-$NP}"   # NP_REPO: a scenario that needs its own file shape
    rm -f "$R/.claude/pending-closeout"
    git -C "$R" update-ref refs/remotes/origin/main "$(git -C "$R" rev-parse "m-$sc")"
    err=$( cd "$R" && printf '%s' "$(cmd 'gh pr merge 73 --admin')" \
      | PATH="${pre:+$pre:}$NDGH:$PATH" CLAUDE_PROJECT_DIR="$R" ND_HEAD="$(git -C "$R" rev-parse "h-$sc")" ND_COMMENTS="$cm" \
        bash "$hd/$A" 2>&1 >/dev/null )
    got=$?
    if [ "$got" -eq "$want" ] && { [ -z "$needle" ] || printf '%s' "$err" | grep -qF -- "$needle"; }; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [admin-merge-gate.sh] LC-8 patch-id: $label (want exit $want${needle:+ and '$needle'}, got $got)"
      [ -n "$err" ] && printf '%s\n' "$err" | head -3 | sed 's/^/       | /'; fi
  }
  np_case top     0 "base inserted lines above the PR hunk: patch-id carries" "" "" "" "rule: patch-id"
  np_case ctx     2 "base edited a line inside the PR hunk's context: no carry"
  # The header case must reach the header check: its patch-ids have to be equal,
  # or patch-id alone would block it and the case would prove nothing.
  git -C "$NP" update-ref refs/remotes/origin/main "$(git -C "$NP" rev-parse m-fnhdr)"
  _fh_a=$(git -C "$NP" diff -U3 "origin/main...$NP_REV" | git patch-id --verbatim | cut -d' ' -f1)
  _fh_b=$(git -C "$NP" diff -U3 "origin/main...h-fnhdr" | git patch-id --verbatim | cut -d' ' -f1)
  if [ -n "$_fh_a" ] && [ "$_fh_a" = "$_fh_b" ]; then
    PASS=$((PASS+1))
    np_case fnhdr 2 "base renamed the hunk's header line outside the context: no carry (patch-id cannot see header text)"
  else
    FAIL=$((FAIL+1)); echo "FAIL [admin-merge-gate.sh] header-text fixture: patch-ids differ (a='$_fh_a' b='$_fh_b'), so the case would not test the header check"
  fi
  # The diff format is pinned. With diff.context=0 from the caller's config and
  # no pin, the diffs carry no context, the context edit vanishes, and it carries.
  git -C "$NP" config diff.context 0
  np_case ctx     2 "diff.context=0 in the repo config: the context edit still blocks (-U3 is pinned)"
  git -C "$NP" config --unset diff.context
  # 7b. THE CLEAN-MERGE RULE ([MQ-1] PR A, UC3, Charles 2026-12-10). The same ctx
  #     scenario in a DOCS file under docs/orchestration/ carries, because only the
  #     PR's context changed and the file is a union doc; the code-file ctx case
  #     above still blocks. A hand-resolved conflict and a post-review edit in the
  #     docs file still block. Own repo (NP_REPO), same np_case driver.
  NQ="$ND/docsctx"; mkdir -p "$NQ"
  ( cd "$NQ" && git init -q && git config user.email t@t && git config user.name t \
    && mkdir -p docs/orchestration && awk 'BEGIN{for(i=1;i<=20;i++)print "L"i}' > docs/orchestration/D.md \
    && git add . && git commit -qm base && git branch -M main && git checkout -qb feat \
    && awk '{if($0=="L15")$0="PR"}1' docs/orchestration/D.md > d.tmp && mv d.tmp docs/orchestration/D.md && git commit -qam pr ) >/dev/null 2>&1
  NQ_BASE=$(git -C "$NQ" rev-parse main); NQ_REV=$(git -C "$NQ" rev-parse feat)
  nq_update() { # nq_update <name> <awk on base> [awk applied on top of the merge, as a NEW commit]
    local name="$1" mawk="$2" post="${3:-}"
    ( cd "$NQ" && git checkout -q -b "m-$name" "$NQ_BASE" \
      && awk "$mawk" docs/orchestration/D.md > d.tmp && mv d.tmp docs/orchestration/D.md && git commit -qam "base $name" \
      && git checkout -q -b "h-$name" "$NQ_REV" && git merge -q --no-edit "m-$name" \
      && if [ -n "$post" ]; then awk "$post" docs/orchestration/D.md > d.tmp && mv d.tmp docs/orchestration/D.md && git commit -qam "post $name"; fi ) >/dev/null 2>&1
  }
  nq_update dctx '{if($0=="L13")$0="L13-row-from-main"}1'
  nq_update dedit '{if($0=="L13")$0="L13-row-from-main"}1' '{if($0=="PR")$0="PR-edited"}1'
  # A conflict on the PR's own line, resolved by hand: merge-tree cannot reproduce it.
  ( cd "$NQ" && git checkout -q -b m-dconf "$NQ_BASE" \
    && awk '{if($0=="L15")$0="MAIN"}1' docs/orchestration/D.md > d.tmp && mv d.tmp docs/orchestration/D.md && git commit -qam "base dconf" \
    && git checkout -q -b h-dconf "$NQ_REV" && { git merge -q --no-edit m-dconf || true; } \
    && awk 'BEGIN{for(i=1;i<=20;i++)print (i==15?"PR":"L"i)}' > docs/orchestration/D.md && git add . && git commit -qm resolved ) >/dev/null 2>&1
  mkdir -p "$NQ/.claude"
  NQ_RV="$ND/comments-nq"
  printf '<!-- REVIEW-VERDICT v1\nroute: unspecified\nrigor: full\ncodex: true\ntargetSHA: %s\nverdict: PASS\n-->\n' "$NQ_REV" > "$NQ_RV"
  nq_ok=1
  for _b in h-dctx h-dedit h-dconf; do git -C "$NQ" rev-parse -q --verify "$_b^2" >/dev/null 2>&1 \
    || git -C "$NQ" rev-parse -q --verify "$_b^1^2" >/dev/null 2>&1 || { nq_ok=0; echo "FAIL [admin-merge-gate.sh] clean-merge fixture: $_b holds no merge"; }; done
  git -C "$NQ" update-ref refs/remotes/origin/main "$(git -C "$NQ" rev-parse m-dctx)"
  # Neither earlier rule may be what carries dctx, or the case proves nothing.
  _dq_a=$(git -C "$NQ" diff -U3 "origin/main...$NQ_REV" | git patch-id --verbatim | cut -d' ' -f1)
  _dq_b=$(git -C "$NQ" diff -U3 "origin/main...h-dctx" | git patch-id --verbatim | cut -d' ' -f1)
  [ -n "$_dq_a" ] && [ "$_dq_a" != "$_dq_b" ] || { nq_ok=0; echo "FAIL [admin-merge-gate.sh] clean-merge fixture: patch-id already carries dctx (a='$_dq_a' b='$_dq_b')"; }
  [ "$nq_ok" -eq 1 ] && PASS=$((PASS+1)) || FAIL=$((FAIL+1))
  NP_REPO="$NQ" np_case dctx  0 "docs file, base edited a CONTEXT line: clean-merge carries" "" "" "$NQ_RV" "rule: clean-merge (docs)"
  NP_REPO="$NQ" np_case dedit 2 "docs file, the PR's own line edited after review: no carry" "" "" "$NQ_RV"
  NP_REPO="$NQ" np_case dconf 2 "docs file, hand-resolved conflict: no carry" "" "" "$NQ_RV"
  # Without the lib the rule cannot run, and the docs ctx case must BLOCK (rc 127 is
  # never a carry). A copy of the hooks with the lib removed.
  NQ_NOLIB="$ND/hooks-nolib"; rm -rf "$NQ_NOLIB"; cp -R "$HOOKS_DIR" "$NQ_NOLIB" && rm -f "$NQ_NOLIB/lib-verdict-carry.sh"
  NP_REPO="$NQ" np_case dctx  2 "lib-verdict-carry.sh missing: no carry (fail closed)" "$NQ_NOLIB" "" "$NQ_RV"
  # diff.ignoreSubmodules=all hid a submodule-pointer move from BOTH rules, so
  # the byte rule (which predates this PR) carried across it (codex, #436).
  # A gitlink via update-index needs no real submodule. The head is a plain
  # commit that moves only the pointer after review.
  NS="$ND/submod"; mkdir -p "$NS"
  ( cd "$NS" && git init -q && git config user.email t@t && git config user.name t \
    && echo a > a.txt && git add a.txt && git commit -qm base && git branch -M main && git branch m-sub \
    && git checkout -qb feat && echo b >> a.txt && git add a.txt \
    && git update-index --add --cacheinfo "160000,$(git rev-parse main),sub" && git commit -qm "pr: a.txt + gitlink" \
    && git checkout -qb h-sub && git update-index --cacheinfo "160000,$(git rev-parse feat),sub" && git commit -qm "move pointer" \
    && git config diff.ignoreSubmodules all ) >/dev/null 2>&1
  NS_REV=$(git -C "$NS" rev-parse feat)
  mkdir -p "$NS/.claude" && declare_ok
  NS_RV="$ND/comments-ns"
  printf '<!-- REVIEW-VERDICT v1\nroute: unspecified\nrigor: full\ncodex: true\ntargetSHA: %s\nverdict: PASS\n-->\n' "$NS_REV" > "$NS_RV"
  git -C "$NS" update-ref refs/remotes/origin/main "$(git -C "$NS" rev-parse m-sub)"
  # Precondition: the hazard is live here. An UNPINNED diff cannot see the move.
  if [ -n "$(git -C "$NS" diff "origin/main...$NS_REV")" ] \
     && [ "$(git -C "$NS" diff "origin/main...$NS_REV")" = "$(git -C "$NS" diff "origin/main...h-sub")" ] \
     && [ "$(git -C "$NS" rev-parse "$NS_REV:sub")" != "$(git -C "$NS" rev-parse "h-sub:sub")" ]; then
    PASS=$((PASS+1))
    NP_REPO="$NS" np_case sub 2 "diff.ignoreSubmodules=all: a submodule-pointer move after review still blocks" "" "" "$NS_RV"
  else
    FAIL=$((FAIL+1)); echo "FAIL [admin-merge-gate.sh] submodule fixture: an unpinned diff already sees the pointer move here, so the case would not test the pin"
  fi
  np_case content 2 "the PR's own line changed inside the merge: no carry (merge-tree check)"
  np_case ws      2 "base re-indented a context line (clean merge): no carry (--verbatim, not --stable)"
  np_case revert  2 "a non-merge PR commit after review: not a pure update, no carry"
  np_case empty   2 "empty contribution on both sides: no carry" "" "" "$NP_EV"
  np_case top     0 "the CODEX path carries by patch-id too" "" "" "$NP_CX" "rule: patch-id"

  # 7b. A MERGE CAN RELOCATE A REVIEWED LINE (found by review of 8ec476d).
  #     patch-id ignores position. Two identical YAML blocks: the PR adds
  #     `admin: true` to alpha and that is reviewed; an evil merge moves it into
  #     beta, where the context is byte-identical, and the id does not change.
  #     Base inserts a line at the TOP of c.yml so every hunk shifts: the clean
  #     control must carry by patch-id, not by the byte rule (a first cut had
  #     base touch another file, and the control carried byte-identical — it
  #     proved nothing about the path the relocation case needs).
  #     Only a merge that `git merge-tree` reproduces exactly may carry.
  #     Both blocks open with an identical `svc:` line and name themselves on an
  #     indented line outside the context, so the hunk-header text is identical
  #     too: the merge-tree check is the ONLY thing that can catch this.
  NY="$ND/relocate"; mkdir -p "$NY"
  ( cd "$NY" && git init -q && git config user.email t@t && git config user.name t \
    && awk 'BEGIN{print "head"; for(b=1;b<=2;b++){print "svc:"; print (b==1?"  name: alpha":"  name: beta"); for(i=1;i<=6;i++)print "  k"i": "i; print "end"}}' > c.yml \
    && echo o > o.txt && git add . && git commit -qm base && git branch -M main \
    && git checkout -qb feat && awk '{print} /name: alpha/{a=1} a&&$0=="  k3: 3"{print "  admin: true"; a=0}' c.yml > c.tmp && mv c.tmp c.yml \
    && git commit -qam pr \
    && git checkout -qb m-reloc main && awk 'NR==1{print "top"}1' c.yml > c.tmp && mv c.tmp c.yml && git commit -qam base2 \
    && git branch m-clean \
    && git checkout -qb h-clean feat && git merge -q --no-edit m-clean \
    && git checkout -qb h-reloc feat && git merge -q --no-commit m-reloc \
    && awk '$0=="  admin: true"{next} {print} /name: beta/{b=1} b&&$0=="  k3: 3"{print "  admin: true"; b=0}' c.yml > c.tmp && mv c.tmp c.yml \
    && git add c.yml && git commit -qm "evil reloc" ) >/dev/null 2>&1
  NY_REV=$(git -C "$NY" rev-parse feat)
  mkdir -p "$NY/.claude" && declare_ok
  NY_RV="$ND/comments-ny"
  printf '<!-- REVIEW-VERDICT v1\nroute: unspecified\nrigor: full\ncodex: true\ntargetSHA: %s\nverdict: PASS\n-->\n' "$NY_REV" > "$NY_RV"
  # Precondition: the relocation must really keep the patch-id and really move
  # the line, and the head must be a real merge, or the case tests something else.
  git -C "$NY" update-ref refs/remotes/origin/main "$(git -C "$NY" rev-parse m-reloc)"
  _ny_a=$(git -C "$NY" diff "origin/main...$NY_REV" | git patch-id --verbatim | cut -d' ' -f1)
  _ny_b=$(git -C "$NY" diff "origin/main...h-reloc" | git patch-id --verbatim | cut -d' ' -f1)
  if [ -n "$_ny_a" ] && [ "$_ny_a" = "$_ny_b" ] \
     && git -C "$NY" show h-reloc:c.yml | awk '/name: beta/{b=1} b&&/admin: true/{f=1} END{exit !f}' \
     && git -C "$NY" rev-parse -q --verify "h-reloc^2" >/dev/null \
     && git -C "$NY" rev-parse -q --verify "h-clean^2" >/dev/null; then
    PASS=$((PASS+1))
    NP_REPO="$NY" np_case clean 0 "relocation fixture control: a clean merge carries" "" "" "$NY_RV" "rule: patch-id"
    NP_REPO="$NY" np_case reloc 2 "an evil merge moved a reviewed line to identical context: no carry" "" "" "$NY_RV"
  else
    FAIL=$((FAIL+1)); echo "FAIL [admin-merge-gate.sh] relocation fixture is not what it claims (a='$_ny_a' b='$_ny_b'), so its cases would test something else — not run"
  fi
  # The byte rule still names itself.
  rm -f "$NDR/.claude/pending-closeout"
  _bi=$( cd "$NDR" && printf '%s' "$(cmd 'gh pr merge 70 --admin')" \
    | PATH="$NDGH:$PATH" CLAUDE_PROJECT_DIR="$NDR" ND_HEAD="$ND_UPDATED" ND_COMMENTS="$ND_COMMENTS" bash "$HOOKS_DIR/$A" 2>&1 >/dev/null )
  if printf '%s' "$_bi" | grep -qF "rule: byte-identical"; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [admin-merge-gate.sh] LC-8: a byte-identical carry does not say which rule carried"; fi

  # 8. patch-id UNAVAILABLE. A stub git forwards everything to the real one
  #    except `patch-id`, which it rejects the way a git without the subcommand
  #    or flag does. OBS-266: a stub that silently loses to the real binary tests
  #    nothing, so resolution is asserted before either case runs. The
  #    passthrough control proves the stub harness itself does not block.
  NP_REALGIT=$(command -v git)
  for _k in refuse pass junk; do
    mkdir -p "$ND/gitstub-$_k"
    { echo '#!/bin/bash'
      [ "$_k" = refuse ] && echo 'for a in "$@"; do [ "$a" = patch-id ] && { echo "git: '"'"'patch-id'"'"' is not a git command." >&2; exit 1; }; done'
      [ "$_k" = junk ] && echo 'for a in "$@"; do [ "$a" = patch-id ] && { cat >/dev/null; echo "zz 0000"; exit 0; }; done'
      echo "exec \"$NP_REALGIT\" \"\$@\""; } > "$ND/gitstub-$_k/git"
    chmod +x "$ND/gitstub-$_k/git"
  done
  _res=$(PATH="$ND/gitstub-refuse:$NDGH:$PATH" command -v git)
  if [ "$_res" = "$ND/gitstub-refuse/git" ] && [ "$(PATH="$ND/gitstub-pass:$NDGH:$PATH" command -v git)" = "$ND/gitstub-pass/git" ]; then
    PASS=$((PASS+1))
    np_case top 0 "stub control: a passthrough git stub still carries" "" "$ND/gitstub-pass"
    np_case top 2 "git patch-id unavailable: no carry" "" "$ND/gitstub-refuse"
    # Malformed ids compare equal to each other; the format check must refuse them.
    if [ "$(PATH="$ND/gitstub-junk:$NDGH:$PATH" command -v git)" = "$ND/gitstub-junk/git" ]; then
      np_case top 2 "patch-id prints a non-hex id on both sides: no carry" "" "$ND/gitstub-junk"
    else FAIL=$((FAIL+1)); echo "FAIL [admin-merge-gate.sh] LC-8 patch-id: the junk git stub does not resolve first — not run"; fi
  else
    FAIL=$((FAIL+1)); echo "FAIL [admin-merge-gate.sh] LC-8 patch-id: the git stub does not resolve first (got '$_res'), so the unavailable case would run the REAL git — not run"
  fi

  # 9. MUTANT: the empty-diff guard is load-bearing. It runs in a PRIVATE copy of
  #    the whole hooks dir, so lib-hook-input.sh and the resolvers sit beside it
  #    (a lone copy takes the degraded path) and the tracked file is never
  #    touched (#314). The unmutated copy is the control. The mutant is checked
  #    to have actually changed before it counts.
  NPM="$ND/hooks-copy"; NPX="$ND/hooks-mutant"; mkdir -p "$NPM" "$NPX"
  cp "$HOOKS_DIR"/*.sh "$HOOKS_DIR"/*.tsv "$NPM"/ && cp "$HOOKS_DIR"/*.sh "$HOOKS_DIR"/*.tsv "$NPX"/
  # The guard lives in lib-verdict-carry.sh vc_carry since #800 PR A (UC3: both
  # gates run that one decision); the gate in the copy sources the copy's lib.
  grep -vF '[ -n "$old" ] && [ -n "$new" ] || { VC_WHY="an own diff is empty (empty never carries)"; return 1; }' "$NPM/lib-verdict-carry.sh" > "$NPX/lib-verdict-carry.sh"
  if cmp -s "$NPM/lib-verdict-carry.sh" "$NPX/lib-verdict-carry.sh"; then
    FAIL=$((FAIL+1)); echo "FAIL [admin-merge-gate.sh] LC-8 patch-id mutant: removing the empty-diff guard did not change the file — the mutation did not apply"
  else
    PASS=$((PASS+1))
    np_case top   0 "private-copy control: the copy carries like the original" "$NPM"
    np_case empty 2 "private-copy control: the copy refuses the empty carry" "$NPM" "" "$NP_EV"
    np_case empty 0 "MUTANT (empty guard removed) carries an empty diff, so the guard is load-bearing" "$NPX" "" "$NP_EV"
  fi

  # 6. NO EXTERNAL HASH DEPENDENCY. An earlier version hashed both diffs with a
  #    bare `shasum`; absent that binary BOTH digests are the empty string,
  #    compare equal, and the gate carries a stale verdict onto changed content —
  #    the same fail-open relocated from the diff to the hash tool. shasum is
  #    genuinely not guaranteed (build-rules-digest.sh carries a
  #    shasum→sha256sum→cksum fallback; scripts/test.sh skips a suite without one;
  #    slim containers ship neither) and this hook is vended to forks.
  #    Asserted STRUCTURALLY rather than by a minimal-PATH run: a barebin-PATH
  #    case was tried first and did NOT discriminate (the gate exits early under
  #    a stripped PATH for unrelated reasons, so it passed with the defect
  #    present). This form does discriminate — reintroducing the hash fails it.
  if grep -v '^[[:space:]]*#' "$HOOKS_DIR/$A" | grep -qE '\|[[:space:]]*(shasum|sha256sum|cksum|md5)'; then
    FAIL=$((FAIL+1)); echo "FAIL [admin-merge-gate.sh] LC-8 no-delta: reintroduces an external hash tool — absent that binary both digests are empty, compare equal, and the gate carries a stale verdict (compare the diffs directly)"
  else PASS=$((PASS+1)); fi
else
  echo "note: git unavailable — LC-8 no-delta carry cases skipped"
fi

# ---- #324: the rigor=none verdict exemption, and its fail-closed boundary -----
#
# WHAT THIS PROVES, AND WHY THE NEGATIVE CASES ARE THE POINT. #324 lets a PR whose
# diff derives rigor=none merge with NO verdict block. That is a hole punched in
# the gate's central refusal, so the cases that matter most are the ones asserting
# the hole does NOT open: the exemption must be unreachable by BREAKING the
# router. "The router fails closed" is a property of the router and is tested in
# route-from-diff.test.sh; what is tested HERE is that this CONSUMER maps every
# non-success router outcome to requirement-stands. A fail-closed producer plus a
# consumer that swallows the failure is still a fail-open gate (#253).
#
# The positive case alone would be a vacuous suite: it passes just as happily if
# the gate stopped requiring verdicts altogether. Case "code diff still blocks" is
# the discriminator that makes the positive case mean something.
if command -v git >/dev/null 2>&1; then
  X24="$TMP/x324"; X24R="$X24/repo"; X24H="$X24/hooks"; X24B="$X24/bin"
  mkdir -p "$X24R/.claude" "$X24H" "$X24B"
  # The repo's commit holds the REAL rules: it is the PR base the gate reads its
  # trusted router from (1.18, #654: the AUTH-CRITICAL check now runs on this
  # no-verdict path too, and an unreadable base owes the review).
  mkdir -p "$X24R/.claude/hooks"
  cp "$HOOKS_DIR/route-from-diff.sh" "$HOOKS_DIR/route-table.tsv" "$HOOKS_DIR/hands-on.tsv" "$X24R/.claude/hooks/"
  ( cd "$X24R" && git init -q . && git config user.email t@t && git config user.name t \
    && echo x > f.md && git add -A && git commit -qm init ) >/dev/null 2>&1
  declare_ok
  # The hooks dir under test: the gate plus what it reaches for. The ROUTER is
  # swapped per case, which is the whole experiment.
  for _f in admin-merge-gate.sh lib-hook-input.sh per-pr-reviewer.sh route-table.tsv declaration.sh; do
    [ -r "$HOOKS_DIR/$_f" ] && cp "$HOOKS_DIR/$_f" "$X24H/" 2>/dev/null
  done
  # gh stub: NO comments at all (the case under test is "no verdict block"), and a
  # scripted changed-file list on the REST pulls endpoints (#479), answered as
  # the gate's --jq filters would render it: a count, then one "path<TAB>" row each.
  cat > "$X24B/gh" <<'X24EOF'
#!/bin/bash
for a in "$@"; do case "$a" in
  baseRefName) echo "main"; exit 0 ;;
  baseRefOid)  git -C "$CLAUDE_PROJECT_DIR" rev-parse HEAD; exit 0 ;;
  headRefOid)  echo "deadbeefdeadbeefdeadbeefdeadbeefdeadbeef"; exit 0 ;;
  # gh pr diff: the AUTH-CRITICAL content rule reads it (1.18, #654).
  diff)        for f in $X24_FILES; do printf 'diff --git a/%s b/%s\n+++ b/%s\n+x\n' "$f" "$f" "$f"; done; exit 0 ;;
  comments)    printf ''; exit 0 ;;
  # The rigor-none branch reads the title since 1.15 (#626): a [ludicrous] PR
  # owes its review records there. These PRs are ordinary.
  title)       echo "an ordinary PR"; exit 0 ;;
  # X24_ROWS: rows verbatim (a rename is "new<TAB>old"), else one plain row per file.
  */pulls/*/files*) if [ -n "${X24_ROWS:-}" ]; then printf '%b' "$X24_ROWS"; else printf '%s\t\n' $X24_FILES; fi; exit 0 ;;
  */pulls/[0-9]*)   set -- $X24_FILES; echo "$#"; exit 0 ;;
  # A green check: a FAILED checks read refuses the merge since LCX 1.8a, and
  # this case is about the verdict, not CI.
  checks)      printf 'pass\tci\n'; exit 0 ;;
esac; done
exit 1
X24EOF
  chmod +x "$X24B/gh"
  x24_case() { # x24_case <files> <want-exit> <label>
    local files="$1" want="$2" label="$3" rows="${4:-}" got
    rm -rf "$X24R/.claude/pending-closeout" "$X24R/.git/lettuce/pending-closeout.d"
    ( cd "$X24R" && printf '%s' "$(cmd 'gh pr merge 70 --admin')" \
      | PATH="$X24B:$PATH" CLAUDE_PROJECT_DIR="$X24R" X24_FILES="$files" X24_ROWS="$rows" \
        bash "$X24H/admin-merge-gate.sh" >/dev/null 2>&1 )
    got=$?
    if [ "$got" -eq "$want" ]; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [admin-merge-gate.sh] #324 exemption: $label (want exit $want, got $got)"; fi
  }

  # (1) THE POSITIVE CASE — a real router, a docs-only diff, no verdict anywhere.
  cp "$HOOKS_DIR/route-from-diff.sh" "$X24H/"
  x24_case "docs/guide.md README.md" 0 "docs-only diff with NO verdict block MERGES (the #1012 contradiction, closed)"
  x24_case "apps/web/components/Btn.tsx" 0 "UI-only diff with NO verdict block MERGES"

  # (2) THE DISCRIMINATOR — same router, same absent verdict, a diff that is NOT
  #     exempt. Without this, case (1) passing proves nothing about the gate.
  x24_case "apps/api/v1/login.ts" 2 "an API diff with no verdict STILL BLOCKS (exemption is not blanket)"
  x24_case "apps/web/lib/util.ts" 2 "a STANDARD-FEATURE diff with no verdict STILL BLOCKS"
  x24_case "docs/guide.md apps/api/v1/login.ts" 2 "docs UNION api -> full, so the exemption does not apply"
  # #479's renames, moved here from the main harness in 1.18 (#654): the exempt
  # path now asks the PR base's rules, and only this harness serves a base.
  x24_case "docs/b.md" 0 "#479 (control) a docs-to-docs rename with no verdict IS exempt" 'docs/b.md\tdocs/a.md\n'
  x24_case "docs/session.md" 2 "#479 an auth file renamed to docs/ is not exempt: both sides are read" 'docs/session.md\tsrc/auth/session.ts\n'

  # (3) FAIL-CLOSED BOUNDARY — the exemption must not be reachable by breaking the
  #     router. Each case below is a DIFFERENT failure shape, asserted separately
  #     because they arrive at the consumer differently (one carries a payload,
  #     one carries nothing, one is not there at all).
  rm -f "$X24H/route-from-diff.sh"
  x24_case "docs/guide.md" 2 "ROUTER ABSENT -> requirement STANDS (not 'no requirement')"

  printf '#!/bin/bash\nexit 3\n' > "$X24H/route-from-diff.sh"; chmod +x "$X24H/route-from-diff.sh"
  x24_case "docs/guide.md" 2 "router exits 3 with NO payload (empty-diff/git-failure shape) -> STANDS"

  # The undecodable-path shape: the router exits non-zero but DOES print. Made
  # adversarial by having the payload claim `none` while exiting non-zero — that
  # is precisely the input a consumer gets WRONG if it reads the payload and
  # infers success from its non-emptiness instead of testing the status.
  cat > "$X24H/route-from-diff.sh" <<'X24R1'
#!/bin/bash
printf '{"route":"TYPO/DOC","requires":{"rigor":"none","codex":false},"matched":[]}\n'
exit 3
X24R1
  chmod +x "$X24H/route-from-diff.sh"
  x24_case "docs/guide.md" 2 "router prints rigor=none but EXITS NON-ZERO -> STANDS (status tested, not inferred)"

  cat > "$X24H/route-from-diff.sh" <<'X24R2'
#!/bin/bash
printf '{"route":"TYPO/DOC","requires":{"rigor":"none","codex":false},"matched":[],"unresolved":true}\n'
X24R2
  chmod +x "$X24H/route-from-diff.sh"
  x24_case "docs/guide.md" 2 "exit 0 but unresolved:true -> STANDS (a fail-closed payload is not an exemption)"

  cat > "$X24H/route-from-diff.sh" <<'X24R3'
#!/bin/bash
printf 'not json at all\n'
X24R3
  chmod +x "$X24H/route-from-diff.sh"
  x24_case "docs/guide.md" 2 "router emits UNPARSEABLE output -> STANDS"

  # gh cannot produce a file list: the diff is unknowable, so nothing is exempt.
  cp "$HOOKS_DIR/route-from-diff.sh" "$X24H/"
  x24_case "" 2 "gh returns an EMPTY file list -> STANDS (an empty diff is not a docs diff)"
else
  echo "note: git unavailable — #324 exemption cases skipped"
fi

# (B) behavioral slice — node-gated, mirrors the VERIFY-PLAN (B) technique.
if [ -n "$RA04_NODE" ]; then
  CO_SLICE="$TMP/closeout-mode-slice.cjs"
  awk '/CLOSEOUT-MODE-PURE-START/{f=1;next} /CLOSEOUT-MODE-PURE-END/{f=0} f' "$CLOSEOUT_EMITTER" > "$CO_SLICE"
  cat >> "$CO_SLICE" <<'COEOF'

const out=[]; const P=(o)=>closeoutPlan(o);
// FILER MODE = decisions + a HANDOFF delta or path supplied → low effort (no re-derivation left).
// LCX 1.9h: the whole HANDOFF inline is gone; a delta or a path stands in for it.
out.push('filer '         + (P({decisions:[],handoffDelta:'x'}).filerMode===true && P({decisions:[],handoffDelta:'x'}).effort==='low' &&
                             P({decisions:[],handoffPath:'/h.md'}).filerMode===true ? 'PASS':'FAIL'));
// metaChore → low effort even without filer content (3 steps skipped, rest mechanical).
out.push('meta-low '      + (P({metaChore:true}).effort==='low' ? 'PASS':'FAIL'));
// nothing supplied → derive path, DEFAULT effort (undefined), not filer.
out.push('derive '        + (P({}).effort===undefined && P({}).filerMode===false ? 'PASS':'FAIL'));
// an EMPTY or blank delta is NOT "filed" — guards a caller passing '' (would starve step 6).
// And the retired inline 'handoff' no longer files anything, even if it slipped past the normalizer.
out.push('empty-handoff ' + (P({decisions:[],handoffDelta:''}).filed.handoff===false && P({decisions:[],handoffDelta:'  '}).filerMode===false &&
                             P({decisions:[],handoff:'x'}).filed.handoff===false ? 'PASS':'FAIL'));
// review is filed by a url OR a block; neither → not filed.
out.push('review-url '    + (P({reviewVerdict:{url:'u'}}).filed.review===true ? 'PASS':'FAIL'));
out.push('review-block '  + (P({reviewVerdict:{block:'b'}}).filed.review===true ? 'PASS':'FAIL'));
out.push('review-none '   + (P({reviewVerdict:{}}).filed.review===false && P({}).filed.review===false ? 'PASS':'FAIL'));
// PARTIAL (decisions only, no handoff) is NOT filer mode — a half-filed run keeps default effort.
out.push('partial '       + (P({decisions:[]}).filerMode===false && P({decisions:[]}).effort===undefined ? 'PASS':'FAIL'));
// observations are filed independently; not required for filer mode.
out.push('obs-filed '     + (P({observations:[]}).filed.observations===true ? 'PASS':'FAIL'));
// FILED ELSEWHERE (#477) is an answer the caller composed, so it counts as filed.
out.push('filed-elsewhere ' + (P({decisions:{filedElsewhere:'PR #9'},handoffDelta:'x'}).filerMode===true && P({observations:{filedElsewhere:'PR #9'}}).filed.observations===true &&
                               P({observations:{filedElsewhere:'  '}}).filed.observations===false ? 'PASS':'FAIL'));
// HANDOFF without DECISIONS is NOT filer mode — pins the decisions operand of
// `filerMode = filed.decisions && filed.handoff` (a mutation dropping it would
// otherwise survive; the review's coverage-gap NOTE).
out.push('handoff-only ' + (P({handoffDelta:'x'}).filerMode===false ? 'PASS':'FAIL'));
// the reported `mode` string mapping (in the pure region so it is asserted here,
// not just derived inline at the return).
out.push('mode-derive ' + (P({}).mode==='derive' ? 'PASS':'FAIL'));
out.push('mode-meta '   + (P({metaChore:true}).mode==='meta-chore' ? 'PASS':'FAIL'));
out.push('mode-filer '  + (P({decisions:[],handoffDelta:'x'}).mode==='filer' ? 'PASS':'FAIL'));
// 2026-09-26: POST files nothing (its records merged inside the work PR), so it is
// always low effort and reports mode 'post' — even when handed a review verdict.
out.push('post-low '    + (P({mode:'post'}).effort==='low' && P({mode:'post'}).mode==='post' && P({mode:'post', reviewVerdict:{url:'u'}}).filed.review===true && P({mode:'post'}).filerMode===false ? 'PASS':'FAIL'));
out.push('prep-as-before ' + (P({mode:'prep'}).mode==='derive' && P({mode:'prep',decisions:[],handoffDelta:'x'}).mode==='filer' ? 'PASS':'FAIL'));
console.log(out.join('\n'));
COEOF
  CO_BEH=$("$RA04_NODE" "$CO_SLICE" 2>&1)
  for _case in filer meta-low derive empty-handoff review-url review-block review-none partial obs-filed filed-elsewhere handoff-only mode-derive mode-meta mode-filer post-low prep-as-before; do
    if printf '%s\n' "$CO_BEH" | grep -q "^$_case PASS"; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [close-out.js] #139 closeout-mode case $_case: $CO_BEH"; fi
  done
else
  echo "note: no node interpreter — #139 closeout-mode behavioral slice skipped"
fi

# ---- #324: close-out step 1 is COMPUTED, and the deadlock is red-proven -------
#
# THE DEADLOCK THIS CLOSES. Before #324, step 1 demanded an adversarial verdict
# regardless of route. On a TYPO/DOC PR no such review runs, so the only way to
# satisfy the step was to author a verdict for a review that never happened —
# forbidden. DEVIATION_LOGGED is sanctioned ONLY for the gallery step, so the
# step landed as FAILED, close-out never reported COMPLETE, `.claude/pending-closeout`
# stayed armed, and admin-merge-gate blocked EVERY later --admin merge — including
# the one that would have discharged it.
#
# ASSERTING "step 1 is SKIPPED_PER_CANON" WOULD NOT HAVE CAUGHT THAT. The status
# is necessary and not sufficient: the ratchet stays armed unless the RUN reaches
# COMPLETE. So the cases below assert the blocking classification too — the same
# predicate close-out.js uses to decide `verdict: CLOSE-OUT COMPLETE`.
if [ -n "$RA04_NODE" ]; then
  RG_SLICE="$TMP/closeout-reviewgate-slice.cjs"
  awk '/CLOSEOUT-REVIEWGATE-PURE-START/{f=1;next} /CLOSEOUT-REVIEWGATE-PURE-END/{f=0} f' "$CLOSEOUT_EMITTER" > "$RG_SLICE"
  cat >> "$RG_SLICE" <<'RGEOF'

const out=[]; const G=(o)=>closeoutReviewGate(o)
const REV = '<!-- REVIEW-VERDICT v1\nrigor: full\nverdict: PASS\n-->'
const CDX = '<!-- CODEX-VERDICT v1\ncodex: true\nverdict: PASS\n-->'

// THE EXEMPTION, AND THE NON-BLOCKING PROPERTY THAT UNARMS THE RATCHET.
out.push('none-skipped ' + (G({routerOk:true,rigor:'none',comments:''}).status==='SKIPPED_PER_CANON' ? 'PASS':'FAIL'))
out.push('none-nonblock ' + (G({routerOk:true,rigor:'none',comments:''}).blocking===false ? 'PASS':'FAIL'))
// ...and it must NOT be DEVIATION_LOGGED: that status is scoped to the gallery
// step and is treated as FAILED anywhere else, so it would re-arm the deadlock.
out.push('none-not-dev ' + (G({routerOk:true,rigor:'none',comments:''}).status!=='DEVIATION_LOGGED' ? 'PASS':'FAIL'))

// STANDARD IS NOT EXEMPT. The catch-all route still owes an artifact; exempting
// it would put close-out and admin-merge-gate back into disagreement.
out.push('std-blocks '   + (G({routerOk:true,rigor:'standard',comments:''}).blocking===true ? 'PASS':'FAIL'))
out.push('full-blocks '  + (G({routerOk:true,rigor:'full',comments:''}).blocking===true ? 'PASS':'FAIL'))
out.push('std-satisfied '+ (G({routerOk:true,rigor:'standard',comments:REV}).status==='ALREADY_DONE' ? 'PASS':'FAIL'))

// MARKER CLASS, DELIMITED (#322). The two lookalikes that must NOT satisfy it.
// The SELF-REVIEW case is the exact artifact a field run passed the step on.
out.push('self-review-no ' + (G({routerOk:true,rigor:'full',comments:'<!-- SELF-REVIEW-VERDICT v1 -->'}).blocking===true ? 'PASS':'FAIL'))
out.push('not-run-no '     + (G({routerOk:true,rigor:'full',comments:'<!-- REVIEW-VERDICT-NOT-RUN -->'}).blocking===true ? 'PASS':'FAIL'))
// A CODEX-VERDICT satisfies where codex is what the route required...
out.push('codex-ok '   + (G({routerOk:true,rigor:'full',requiredReviewer:'codex-review',comments:CDX}).status==='ALREADY_DONE' ? 'PASS':'FAIL'))
// ...and does NOT where the adversarial review was required. One-way rule.
out.push('codex-weak ' + (G({routerOk:true,rigor:'full',requiredReviewer:'review-adversarial',comments:CDX}).blocking===true ? 'PASS':'FAIL'))
// A REVIEW-VERDICT always satisfies, including a codex requirement (stronger).
out.push('review-strong ' + (G({routerOk:true,rigor:'full',requiredReviewer:'codex-review',comments:REV}).status==='ALREADY_DONE' ? 'PASS':'FAIL'))

// FAIL-CLOSED. An underivable route is NEVER "no requirement" — the asymmetry
// with rigor:'none' above is the whole point: that is an affirmative derivation,
// this is its absence.
out.push('norouter-blocks ' + (G({routerOk:false,rigor:'',comments:''}).blocking===true ? 'PASS':'FAIL'))
out.push('norouter-notskip '+ (G({routerOk:false,rigor:'',comments:''}).status!=='SKIPPED_PER_CANON' ? 'PASS':'FAIL'))
out.push('norigor-blocks '  + (G({routerOk:true,rigor:'',comments:''}).blocking===true ? 'PASS':'FAIL'))
// ...but an underivable route WITH a posted verdict is satisfied, not punished.
out.push('norouter-verdict '+ (G({routerOk:false,rigor:'',comments:REV}).blocking===false ? 'PASS':'FAIL'))
// Absent/garbage comments must not throw — a crash here aborts the whole run.
out.push('nocomments-safe ' + (G({routerOk:true,rigor:'none'}).status==='SKIPPED_PER_CANON' ? 'PASS':'FAIL'))
// #555: a derivation that FAILED is named — its error is the requirement field and is
// in the evidence — and stays blocking; "undetermined" is only for a caller that cannot say.
out.push('router-error-named ' + ((() => { const g = G({routerOk:false,rigor:'',routerError:'route-from-diff.sh timed out after 120s',comments:''}); const h = G({routerOk:false,rigor:'',comments:''})
  return g.status==='FAILED' && g.blocking===true && g.required==='derivation failed: route-from-diff.sh timed out after 120s' && /timed out after 120s/.test(g.evidence) && h.required==='undetermined' &&
    G({routerOk:false,rigor:'',routerError:'x',comments:CDX}).status==='ALREADY_DONE' })() ? 'PASS':'FAIL'))
// #613: a LEDGERED ludicrous merge is non-blocking at step 1 and never FAILED (so step 8
// queues no second copy of the debt). A ledger that failed its checks stands in for nothing.
const LOK = { ok: true, evidence: 'ledgered' }, LBAD = { ok: false, evidence: 'head mismatch' }
out.push('lud-ledgered ' + ((() => { const g = G({routerOk:true,rigor:'standard',requiredReviewer:'codex-review',comments:'',ludicrous:LOK})
  return g.status==='LEDGERED_FOR_SWEEP' && g.blocking===false && /sweep/.test(g.evidence) })() ? 'PASS':'FAIL'))
out.push('lud-ledgered-norouter ' + (G({routerOk:false,rigor:'',comments:'',ludicrous:LOK}).status==='LEDGERED_FOR_SWEEP' ? 'PASS':'FAIL'))
out.push('lud-bad-fails ' + ((() => { const g = G({routerOk:true,rigor:'standard',comments:'',ludicrous:LBAD})
  return g.status==='FAILED' && g.blocking===true && /head mismatch/.test(g.evidence) })() ? 'PASS':'FAIL'))
out.push('lud-absent-fails ' + (G({routerOk:true,rigor:'standard',comments:'',ludicrous:null}).status==='FAILED' ? 'PASS':'FAIL'))
out.push('lud-truthy-not-ok ' + (G({routerOk:true,rigor:'full',comments:'',ludicrous:{ok:'yes',evidence:'x'}}).status==='FAILED' ? 'PASS':'FAIL'))
out.push('lud-verdict-wins ' + (G({routerOk:true,rigor:'standard',comments:CDX,ludicrous:LOK}).status==='ALREADY_DONE' ? 'PASS':'FAIL'))
out.push('lud-none-keeps-skip ' + (G({routerOk:true,rigor:'none',comments:'',ludicrous:LOK}).status==='SKIPPED_PER_CANON' ? 'PASS':'FAIL'))
console.log(out.join('\n'))
RGEOF
  RG_BEH=$("$RA04_NODE" "$RG_SLICE" 2>&1)
  for _case in none-skipped none-nonblock none-not-dev std-blocks full-blocks std-satisfied \
               self-review-no not-run-no codex-ok codex-weak review-strong \
               norouter-blocks norouter-notskip norigor-blocks norouter-verdict nocomments-safe router-error-named \
               lud-ledgered lud-ledgered-norouter lud-bad-fails lud-absent-fails lud-truthy-not-ok lud-verdict-wins lud-none-keeps-skip; do
    if printf '%s\n' "$RG_BEH" | grep -q "^$_case PASS"; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [close-out.js] #324 review-gate case $_case: $RG_BEH"; fi
  done
  # #613: the LEDGER JUDGE, sliced from the args region where the bundle judge calls it.
  LL_SLICE="$TMP/closeout-ludledger-slice.cjs"
  awk '/CLOSEOUT-ARGS-PURE-START/{f=1;next} /CLOSEOUT-ARGS-PURE-END/{f=0} f' "$CLOSEOUT_EMITTER" > "$LL_SLICE"
  cat >> "$LL_SLICE" <<'LLEOF'

const out = []; const L = closeoutLudicrousLedger
const H = 'ab'.repeat(20)
const ent = (o) => ({ path: '/s/ludicrous-ledger/PR-33', text: JSON.stringify(Object.assign({ v: 1, pr: 33, head_at_merge: H, date: '2026-12-07' }, o || {})) })
const PV = { state: 'MERGED', headRefOid: H, title: '[ludicrous] add the thing' }
out.push('ll-absent '     + (L(null, 33, PV) === null && L(undefined, 33, PV) === null ? 'PASS' : 'FAIL'))
out.push('ll-ok '         + (L(ent(), 33, PV).ok === true && /PR-33/.test(L(ent(), 33, PV).evidence) ? 'PASS' : 'FAIL'))
out.push('ll-head-case '  + (L(ent({ head_at_merge: H.toUpperCase() }), 33, PV).ok === true ? 'PASS' : 'FAIL'))
out.push('ll-other-pr '   + (L(ent({ pr: 34 }), 33, PV).ok === false && L(ent({ pr: '33' }), 33, PV).ok === false ? 'PASS' : 'FAIL'))
out.push('ll-head-diff '  + (L(ent({ head_at_merge: 'cd'.repeat(20) }), 33, PV).ok === false ? 'PASS' : 'FAIL'))
out.push('ll-head-short ' + (L(ent({ head_at_merge: H.slice(0, 12) }), 33, Object.assign({}, PV, { headRefOid: H.slice(0, 12) })).ok === false ? 'PASS' : 'FAIL'))
out.push('ll-head-empty ' + (L(ent({ head_at_merge: '' }), 33, Object.assign({}, PV, { headRefOid: '' })).ok === false ? 'PASS' : 'FAIL'))
out.push('ll-not-merged ' + (L(ent(), 33, Object.assign({}, PV, { state: 'OPEN' })).ok === false ? 'PASS' : 'FAIL'))
out.push('ll-title '      + (L(ent(), 33, Object.assign({}, PV, { title: 'add [ludicrous] thing' })).ok === false &&
                             L(ent(), 33, Object.assign({}, PV, { title: '[Ludicrous] x' })).ok === false ? 'PASS' : 'FAIL'))
out.push('ll-error '      + (L({ error: 'too big' }, 33, PV).ok === false && /too big/.test(L({ error: 'too big' }, 33, PV).evidence) ? 'PASS' : 'FAIL'))
out.push('ll-garbage '    + (L({ path: 'p', text: '{not json' }, 33, PV).ok === false && L('x', 33, PV).ok === false && L([], 33, PV).ok === false ? 'PASS' : 'FAIL'))
console.log(out.join('\n'))
LLEOF
  LL_BEH=$("$RA04_NODE" "$LL_SLICE" 2>&1)
  for _case in ll-absent ll-ok ll-head-case ll-other-pr ll-head-diff ll-head-short ll-head-empty ll-not-merged ll-title ll-error ll-garbage; do
    if printf '%s\n' "$LL_BEH" | grep -q "^$_case PASS"; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [close-out.js] #613 ludicrous-ledger case $_case: $LL_BEH"; fi
  done
else
  echo "note: no node interpreter — #324 close-out review-gate slice skipped"
fi

# The computed result must WIN over what the executor reported. Source-pinned
# because the override lives outside any sliceable pure region — the step-1
# status is overwritten after the agent returns, which is the difference between
# "the script composed the answer" and "the script decided it".
# 2026-09-26: the override is now one helper shared with the computed ARTIFACTS and
# QUEUE steps, so the pin names the call that feeds it the computed review result.
if grep -qF "'REVIEW COMMENT', reviewGate.status, reviewGate.evidence)" "$CLOSEOUT_EMITTER" \
   && grep -qF "steps[i] = Object.assign({}, steps[i], { status," "$CLOSEOUT_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [close-out.js] #324: step 1's reported status is not overridden by the computed reviewGate — the executor's self-report would stand"; fi
# ...and step 2 (the records landed IN the merged PR) is computed the same way, never self-reported.
if grep -qF "'ARTIFACTS', artifacts.status, artifacts.evidence)" "$CLOSEOUT_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [close-out.js] 2026-09-26: post step 2's status is not overridden by the computed artifact check — the executor's self-report would stand"; fi

# ---------------------------------------------------------------------------
# check-solo-dev-setup.sh fixture tests (PR #54 round-1 MUST_FIX: a blocking
# checker shipped untested; and the lineage check had a non-convergent
# remediation loop — the upgraded-fork case below is that exact repro).
SDS="$HOOKS_DIR/check-solo-dev-setup.sh"
sds_case() { # name, expected_exit, fixture_dir, [expected-substring]
  # The 4th arg pins WHICH message fired. Without it an exit code alone is
  # over-determined: a fixture broken two ways passes while the branch it was
  # written for does nothing. That is exactly how the gitignore test shipped
  # green over a no-op check (round-3 review MUST_FIX).
  local name="$1" want="$2" dir="$3" needle="${4:-}" got out
  # WITHOUT THE MACHINE'S CANON CLONE (#821 comment, the Referrals proof vend): a dev
  # machine sets CODEX_LOCAL_CLONE, the fixture's "unresolvable source" then resolved
  # through it, and the UNKNOWN case failed locally while CI (no clone) stayed green.
  out=$(env -u CODEX_LOCAL_CLONE bash "$SDS" "$dir" 2>&1); got=$?
  if [ "$got" -ne "$want" ]; then
    FAIL=$((FAIL+1)); echo "FAIL sds: $name (want exit $want, got $got)"; return
  fi
  if [ -n "$needle" ] && ! printf '%s' "$out" | grep -qF "$needle"; then
    FAIL=$((FAIL+1)); echo "FAIL sds: $name (exit $got correct, but output lacks '$needle')"; return
  fi
  PASS=$((PASS+1))
}
mk_ready_fixture() { # dir — fully-vended v2.12 project
  local d="$1"
  mkdir -p "$d/.claude/hooks" "$d/.claude/workflows"
  printf 'Canon: lettuce-codex.\nSolo-dev authorized: charlie\n| 0.1 | 2026-07-16 | Forked from lettuce-codex feature-mode template v2.12. |\n' > "$d/CLAUDE.md"
  for h in admin-merge-gate.sh worktree-hygiene-guard.sh check-gstack.sh session-context.sh check-solo-dev-setup.sh; do
    printf '#!/bin/bash\n' > "$d/.claude/hooks/$h"; chmod +x "$d/.claude/hooks/$h"
  done
  # git-doctrine-guard.sh + lib-hook-input.sh are the REAL files, not stubs, for
  # the third time this fixture has had to learn it (launch-state.sh and
  # integration-mode.sh above): check 6c-bis RUNS the guard against a canned
  # force-push payload and reads the verdict, so a `#!/bin/bash` stub exits 0 and
  # is scored — correctly — as an INERT guard. Stubbing it would leave the only
  # check that measures whether enforcement actually enforces permanently untested,
  # which is the exact #181 shape one level up.
  cp "$HOOKS_DIR/git-doctrine-guard.sh" "$d/.claude/hooks/git-doctrine-guard.sh"; chmod +x "$d/.claude/hooks/git-doctrine-guard.sh"
  cp "$HOOKS_DIR/lib-hook-input.sh" "$d/.claude/hooks/lib-hook-input.sh"
  # launch-state.sh is the REAL script, not a stub: check 8b runs it, so a stub
  # would exercise the wrong thing. Before this, the fixture omitted it entirely
  # and every sds_case short-circuited into the `else wr` arm — leaving the only
  # BLOCKING check this feature adds completely untested.
  cp "$HOOKS_DIR/launch-state.sh" "$d/.claude/hooks/launch-state.sh"; chmod +x "$d/.claude/hooks/launch-state.sh"
  # integration-mode.sh: the SAME omission, made twice. The comment above records
  # that leaving launch-state.sh out of this fixture left its only blocking check
  # untested — and the integration-mode block then shipped with all four of its
  # arms unreachable for the identical reason (measured: 120 invocations, 120 of
  # them into the `else not-installed` arm, and mutating its `bad` to `ok` left
  # the whole of scripts/test.sh green). Vend the real script, not a stub: the
  # check RUNS it, so a stub would exercise the wrong thing.
  cp "$HOOKS_DIR/integration-mode.sh" "$d/.claude/hooks/integration-mode.sh"; chmod +x "$d/.claude/hooks/integration-mode.sh"
  # declaration.sh (2026-09-26): without it no declaration can be recorded or
  # verified, so the checker scores its absence NOT READY — a READY fixture
  # must carry the real one.
  cp "$HOOKS_DIR/declaration.sh" "$d/.claude/hooks/declaration.sh"; chmod +x "$d/.claude/hooks/declaration.sh"
  # A READY fork carries a declared, committed launch state (the review model).
  # Isolate git config: without this, `check-ignore` in check 8b reads the
  # DEVELOPER's global excludes, and a machine with `.claude/` globally ignored
  # turns 13 sds cases red — including ones unrelated to this feature. CI is
  # green only because runners have no global excludesFile, which is exactly
  # what makes it a machine-dependent false red rather than a caught bug.
  # An EMPTY FILE, not /dev/null (#463): Git for Windows stores /dev/null as `nul`,
  # then `git add` / `git status` die with "cannot use nul as an exclude file" —
  # so the `add -f` below silently committed nothing on every Windows run. It lives
  # under .git/, so it is never an untracked file in the fixture. No `|| true`: a
  # failure here is reported, not swallowed.
  git -C "$d" init -q 2>/dev/null || true
  : > "$d/.git/empty-excludes"
  git -C "$d" config core.excludesFile "$d/.git/empty-excludes" \
    || { FAIL=$((FAIL+1)); echo "FAIL [check-solo-dev-setup] mk_ready_fixture: could not isolate core.excludesFile in $d"; }
  printf 'pre-launch 2026-08-20 tester\n' > "$d/.claude/launch-state"
  git -C "$d" add -f .claude/launch-state >/dev/null 2>&1 || true
  printf '{"hooks":"admin-merge-gate git-doctrine-guard worktree-hygiene-guard check-gstack"}\n' > "$d/.claude/settings.json"
  # codex-review.js is REQUIRED as of #351. Before that, this fixture carried the
  # other two and scored READY — which is precisely the state every real fork was
  # in: the contract named /codex-review, the file was absent, and nothing said so.
  touch "$d/.claude/workflows/review-adversarial.js" "$d/.claude/workflows/close-out.js" \
        "$d/.claude/workflows/codex-review.js"
  # RA-04: a READY project must carry the committed digest inject target + its
  # route-data dependency, or Step-4b/withDigest() injection points at nothing.
  printf '# RULES.digest\n' > "$d/RULES.digest.md"
  touch "$d/.claude/hooks/route-table.tsv"
  # LC-4: a READY project must carry its workflow contract (rendered from the
  # dev-workflow.template.md starter) — CLAUDE.md's NON-NEGOTIABLE points at it.
  mkdir -p "$d/docs/conventions"; printf '# dev workflow contract\n' > "$d/docs/conventions/dev-workflow.md"
  printf '.claude/declared-mode\n.claude/pending-closeout\n' > "$d/.gitignore"
}

D="$TMP/sds-empty"; mkdir -p "$D"
sds_case "empty project -> NOT READY" 1 "$D"

D="$TMP/sds-ready"; mk_ready_fixture "$D"
sds_case "fully-vended v2.12 -> READY" 0 "$D"

# #351: THE EXACT STATE EVERY FORK WAS IN. solo-dev-mode.md condition 2 names
# /codex-review as THE per-sub-item reviewer under parent-branch, canon never
# vended the executor, and this checker never looked for it — so a project with
# the other two executors scored READY while the tool its contract depends on was
# absent. Agents then substituted /review-adversarial, inverting the cost model of
# the whole mode, silently, for weeks.
#
# The expected-substring argument is load-bearing: without it this case passes on
# ANY not-ready reason (a missing digest, an unwired hook), so it would go green
# while saying nothing about codex-review.
D="$TMP/sds-nocodex"; mk_ready_fixture "$D"; rm -f "$D/.claude/workflows/codex-review.js"
sds_case "executors minus codex-review.js -> NOT READY" 1 "$D" "codex-review.js missing"

# RA-04 (#102): a READY project must carry the committed RULES.digest.md inject
# target + its route-table.tsv data dependency, else Step-4b / withDigest()
# injection points at a file that does not exist (blind-born sub-agents).
D="$TMP/sds-nodigest"; mk_ready_fixture "$D"; rm -f "$D/RULES.digest.md"
sds_case "RULES.digest.md missing -> NOT READY (RA-04 inject target absent)" 1 "$D"

D="$TMP/sds-noroutetable"; mk_ready_fixture "$D"; rm -f "$D/.claude/hooks/route-table.tsv"
sds_case "route-table.tsv missing -> NOT READY (digest/router data dependency)" 1 "$D"


# ---- the digest-freshness arm BRANCHES, and no arm is silent (#142) ---------
# These EXECUTE the arms and pin WHICH message fired, via sds_case's 4th arg.
# They replace three file-wide greps for message text that could not see either
# property they claimed to prove: with the greps in place, swapping the fresh and
# stale verdicts left the suite green, and so did narrowing the catch-all `*)` to
# `2)` so every other exit code fell out of the case emitting NOTHING — verbatim
# the "a check that reports nothing is indistinguishable from one that passed"
# class #142 exists to remove. Text presence is not reachability, and it is not
# the exit-code -> verdict mapping.
_sds_digest() { # <fixture> — swap the stubs for a REAL generator + real sources
  local d="$1"
  cp "$HOOKS_DIR/build-rules-digest.sh" "$d/.claude/hooks/build-rules-digest.sh"
  chmod +x "$d/.claude/hooks/build-rules-digest.sh"
  cp "$HOOKS_DIR/route-table.tsv" "$d/.claude/hooks/route-table.tsv"
  mkdir -p "$d/docs/orchestration"
  printf -- '- OBS-001 — 2026-01-01 — fixture observation\n' \
    > "$d/docs/orchestration/_observations-log.md"
  # SYNTHESIZE the doctrine; do NOT copy the repo's own root DOCTRINE.md.
  # This suite is VENDED to forks, and a fork has no root DOCTRINE.md — that
  # absence is the entire subject of #142. Copying canon's would make these
  # fixtures pass here and fail in every fork that runs the suite, enlarging
  # the exact coupling the change removes. Caught by review before it shipped.
  printf '# DOCTRINE (fixture)\n\n## 6. Stop-and-ask trip-wires\n\n- Migrations that are not reversible stop for a human.\n' \
    > "$d/DOCTRINE.md"
  ( cd "$d" && DIGEST_REPO="$d" bash .claude/hooks/build-rules-digest.sh --force >/dev/null 2>&1 )
}

D="$TMP/sds-digest-fresh"; mk_ready_fixture "$D"; _sds_digest "$D"
sds_case "digest freshness: a current digest reports FRESH" 0 "$D" "RULES.digest.md is fresh"
rm -rf "$D"

D="$TMP/sds-digest-stale"; mk_ready_fixture "$D"; _sds_digest "$D"
printf '\n- OBS-000 — 2026-09-07 — perturb a source so the digest is genuinely stale\n' \
  >> "$D/docs/orchestration/_observations-log.md"
sds_case "digest freshness: a moved source reports STALE, not fresh" 0 "$D" "is STALE"
rm -rf "$D"

D="$TMP/sds-digest-unknown"; mk_ready_fixture "$D"; _sds_digest "$D"
rm -f "$D/DOCTRINE.md"   # fixture CLAUDE.md carries no @include, so nothing resolves -> exit 2
sds_case "digest freshness: an unresolvable source is UNKNOWN, never 'stale'" 0 "$D" "freshness is UNKNOWN"
rm -rf "$D"

D="$TMP/sds-digest-nogen"; mk_ready_fixture "$D"; _sds_digest "$D"
rm -f "$D/.claude/hooks/build-rules-digest.sh"
sds_case "digest freshness: no generator is NOT CHECKED, never silence" 0 "$D" "freshness NOT CHECKED"
rm -rf "$D"

# The UNKNOWN arm must catch codes NOBODY ENUMERATED, not just the 2 it was
# written for. Measured while writing these: with the catch-all narrowed from
# `*)` to `2)`, the missing-source fixture above STILL reports UNKNOWN — because
# its exit code really is 2, which the narrowed arm still matches. Only a code
# outside {0,2,3} exposes the narrowing, and those are the ones that matter: a
# corrupt generator, a missing interpreter (127), a killed hook (143). A stub
# that exits 5 stands in for the whole class.
D="$TMP/sds-digest-weird"; mk_ready_fixture "$D"; _sds_digest "$D"
printf '#!/bin/bash\nexit 5\n' > "$D/.claude/hooks/build-rules-digest.sh"
chmod +x "$D/.claude/hooks/build-rules-digest.sh"
sds_case "digest freshness: an UNENUMERATED exit is UNKNOWN, never silence" 0 "$D" "freshness is UNKNOWN"
rm -rf "$D"

# THE COMPOSED OUTCOME #142 EXISTS TO DELIVER, end to end: a project with NO
# root DOCTRINE.md whose CLAUDE.md @-includes one, checked by the vended
# checker. Every fixture above still holds a root doctrine, so none of them is
# actually a fork — review caught that the headline case was untested.
D="$TMP/sds-digest-fork"; mk_ready_fixture "$D"; _sds_digest "$D"
mkdir -p "$D/canonclone"
mv "$D/DOCTRINE.md" "$D/canonclone/DOCTRINE.md"
printf 'Canon: lettuce-codex.\nSolo-dev authorized: charlie\n| 0.1 | 2026-07-16 | Forked from lettuce-codex feature-mode template v2.12. |\n\n@%s/canonclone/DOCTRINE.md\n' "$D" >> "$D/CLAUDE.md"
( cd "$D" && DIGEST_REPO="$D" bash .claude/hooks/build-rules-digest.sh --force >/dev/null 2>&1 )
sds_case "digest freshness: a REAL fork (no root DOCTRINE.md, CLAUDE.md include) resolves" 0 "$D" "RULES.digest.md is fresh"
rm -rf "$D"

# A RELATIVE include must anchor to the FORK, not to the caller's shell. Before
# the anchor fix one fork answered three ways for one command depending on cwd —
# real trip-wires, a decoy's, or exit 2. The checker is invoked here from a
# FOREIGN cwd (this repo root) with the fixture passed as its argument, which is
# how the fixture harness always calls it, so a cwd-relative resolution shows up
# as the digest failing to resolve at all.
D="$TMP/sds-digest-relinc"; mk_ready_fixture "$D"; _sds_digest "$D"
mkdir -p "$D/canonclone"
mv "$D/DOCTRINE.md" "$D/canonclone/DOCTRINE.md"
printf '\n@canonclone/DOCTRINE.md\n' >> "$D/CLAUDE.md"
( cd "$D" && DIGEST_REPO="$D" bash .claude/hooks/build-rules-digest.sh --force >/dev/null 2>&1 )
sds_case "digest freshness: a RELATIVE include anchors to the fork, not the caller's cwd" 0 "$D" "RULES.digest.md is fresh"
rm -rf "$D"

# ---- dependencies.tsv is probed by RUNNING, not by `command -v` (#238) ------
# PLATFORM-INDEPENDENT BY CONSTRUCTION. The real defect is a Windows
# App-Execution-Alias stub — python3 resolves and exits 49 — so a fixture that
# leaned on the host's actual python3 would pass on Linux CI and fail on
# Windows, i.e. test the machine rather than the code. These build their own
# stub and their own manifest, so both arms run identically everywhere.
_dep_fixture() { # <dir> <tsv-body>
  mk_ready_fixture "$1"
  printf '%s\n' "$2" > "$1/.claude/hooks/dependencies.tsv"
}
_DEPBIN="$TMP/depstub"; mkdir -p "$_DEPBIN"
# resolves on PATH, exits non-zero without doing anything — the stub's shape
printf '#!/bin/sh\nexit 49\n' > "$_DEPBIN/lc-faketool"; chmod +x "$_DEPBIN/lc-faketool"
# resolves and works
printf '#!/bin/sh\nexit 0\n' > "$_DEPBIN/lc-realtool"; chmod +x "$_DEPBIN/lc-realtool"

_dep_case() { # <name> <want-exit> <dir> <needle>
  local name="$1" want="$2" dir="$3" needle="$4" out got
  out=$(PATH="$_DEPBIN:$PATH" bash "$SDS" "$dir" 2>&1); got=$?
  if [ "$got" -ne "$want" ]; then
    FAIL=$((FAIL+1)); echo "FAIL dep: $name (want exit $want, got $got)"; return
  fi
  if ! printf '%s' "$out" | grep -qF "$needle"; then
    FAIL=$((FAIL+1)); echo "FAIL dep: $name (exit ok, output lacks '$needle')"; return
  fi
  PASS=$((PASS+1))
}

# THE HEADLINE CASE: resolves, does not run. `command -v` would say READY here.
D="$TMP/dep-stub"; _dep_fixture "$D" "lc-faketool	required	--version	fixture tool"
_dep_case "a REQUIRED tool that resolves but does not run is NOT READY" 1 "$D" "RESOLVES on PATH but does not RUN"
rm -rf "$D"

# The control that makes the case above mean something: same manifest shape,
# a tool that DOES run, and the fixture is READY.
D="$TMP/dep-ok"; _dep_fixture "$D" "lc-realtool	required	--version	fixture tool"
_dep_case "a REQUIRED tool that runs keeps the project READY" 0 "$D" "every REQUIRED dependency runs"
rm -rf "$D"

# Absent required tool is a different failure from a broken one, and says so.
D="$TMP/dep-absent"; _dep_fixture "$D" "lc-nosuchtool-238	required	--version	fixture tool"
_dep_case "a REQUIRED tool absent from PATH is NOT READY" 1 "$D" "is REQUIRED and not on PATH"
rm -rf "$D"

# An OPTIONAL tool degrades its lane, never the tier.
D="$TMP/dep-opt"; _dep_fixture "$D" "lc-nosuchtool-238	optional	--version	fixture lane"
_dep_case "an OPTIONAL tool absent is a warning, still READY" 0 "$D" "is optional and not on PATH"
rm -rf "$D"

# ── `|` ALTERNATIVES: the row is satisfied when ANY spelling EXECUTES (#284) ──
# The manifest asserted a NAME where the requirement is a CAPABILITY: Windows has
# no working `python3` and does have `python`, so a single-spelling row went RED
# over a box whose enforcement layer was fine. The loop that fixes it is a whole
# new control-flow arm, and the first cut of it shipped with NO case here — every
# existing row is single-name, so $_dep_last always equalled $_t and the battery
# passed without exercising one line of the change.
D="$TMP/dep-alt-second"; _dep_fixture "$D" "lc-faketool|lc-realtool	required	--version	fixture alternatives"
_dep_case "an alternatives row is READY when a LATER spelling runs" 0 "$D" "every REQUIRED dependency runs"
rm -rf "$D"

D="$TMP/dep-alt-absent-first"; _dep_fixture "$D" "lc-nosuchtool-238|lc-realtool	required	--version	fixture alternatives"
_dep_case "an absent first spelling does not stop the loop" 0 "$D" "every REQUIRED dependency runs"
rm -rf "$D"

D="$TMP/dep-alt-none"; _dep_fixture "$D" "lc-nosuchtool-238|lc-nosuchtool-239	required	--version	fixture alternatives"
_dep_case "alternatives where NONE resolves is the not-on-PATH failure" 1 "$D" "is REQUIRED and not on PATH"
rm -rf "$D"

# THE ATTRIBUTION PIN. `_dep_last` was assigned BEFORE the `command -v` guard, so
# a later NON-resolving candidate overwrote it while `_dep_rc` kept the earlier
# failure's status — the message then named a binary that never ran, carrying a
# different binary's exit code. Reproduced: `lc-faketool|lc-nosuchtool-238`
# reported "`lc-nosuchtool-238 --version` exited 49" and sent the reader to
# disable an App Execution Alias for a tool that is not on PATH at all. The
# verdict was never wrong; the DIAGNOSTIC was, and diagnostics are this file's
# entire product. Same instrument/subject mismatch the whole PR exists to remove.
D="$TMP/dep-alt-attr"; _dep_fixture "$D" "lc-faketool|lc-nosuchtool-238	required	--version	fixture alternatives"
_dep_case "the failure names the candidate that ACTUALLY ran" 1 "$D" "\`lc-faketool --version\` exited 49"
rm -rf "$D"

# ── THE CHECKER MUST NOT NEED THE TOOLS IT CHECKS (#284, round 6) ──────────
# The `|` alternatives arm first read its candidates via
# `$(printf '%s' "$_t" | tr '|' ' ')`, which made this checker DEPEND ON A TOOL
# IT IS CHECKING. With tr absent — the exact environment dependencies.tsv exists
# to diagnose — the substitution yielded NO candidates, `_dep_resolved` stayed 0,
# and EVERY required row reported "not on PATH": git, grep, sed and awk were all
# blamed while present and working, with the one true cause (tr) buried among six
# false ones. Measured under a tr-less mask: 10 wrong lines before, 6 correct
# after. No existing dep case could see it — `_dep_case` runs with
# PATH="$_DEPBIN:$PATH", so tr is always there.
_DEPNOTR="$TMP/dep-notr-bin"
mask_build "$_DEPNOTR" bash sh sed grep cat awk head tail cut sort uniq wc \
  dirname basename env date mkdir rm git \
  || { FAIL=$((FAIL+1)); echo "FAIL [mask fixture] mask_build failed for _DEPNOTR"; }
mask_forbids "$_DEPNOTR" "#284 tr-less dep probe" tr
# THE FIXTURE MUST CONTAIN A TOOL THAT IS PRESENT. The first cut used one row
# for an ABSENT tool, so both cuts of the checker printed exactly one line — the
# broken one for the wrong reason — and the row passed against the defect it was
# written for. `git` IS in the mask and runs; a checker that cannot split its own
# column blames it anyway.
D="$TMP/dep-notr"; _dep_fixture "$D" "git	required	--version	fixture present-and-working
lc-nosuchtool-238	required	--version	fixture genuinely absent"
_notr_lines=$( PATH="$_DEPNOTR" bash "$SDS" "$D" 2>/dev/null | grep -c 'is REQUIRED and not on PATH' )
_a326 $([ "$_notr_lines" -eq 1 ] && echo 0 || echo 1) \
   "#284 with tr ABSENT the checker still blames only the genuinely missing tool (got $_notr_lines lines)"
rm -rf "$D"

# A missing manifest must SAY so rather than silently checking nothing — the
# arm that reports nothing is indistinguishable from the arm that passed.
D="$TMP/dep-nomanifest"; mk_ready_fixture "$D"; rm -f "$D/.claude/hooks/dependencies.tsv"
_dep_case "a missing dependencies.tsv warns, never silence" 0 "$D" "dependencies.tsv missing"
rm -rf "$D"

# OBS-128 IN THE CHECK BUILT TO PREVENT IT. The first cut derived its green line
# from "nothing failed" rather than "something was probed", so a manifest that
# parsed to ZERO rows printed "every REQUIRED dependency runs" and scored READY
# with no probe having run. Review reproduced it four ways; all four are pinned
# here. "An empty check list is an absence of evidence, not evidence of green"
# (hooks-guardrails 2.15/2.16, fixed once already in #196).
D="$TMP/dep-comments"; _dep_fixture "$D" "# only a comment"
_dep_case "a comment-only manifest reports NO probeable rows, never green" 0 "$D" "yielded NO probeable rows"
rm -rf "$D"

D="$TMP/dep-empty"; _dep_fixture "$D" ""
_dep_case "an empty manifest reports NO probeable rows, never green" 0 "$D" "yielded NO probeable rows"
rm -rf "$D"

# Spaces instead of tabs is the canonical hand-edit error on a TSV: the whole
# line lands in the first field, so the row is never probed. It must be REPORTED
# as unparseable, not dropped.
D="$TMP/dep-spaces"; _dep_fixture "$D" "lc-nosuchtool-238 required --version fixture"
_dep_case "a space-separated row is reported unparseable, not skipped silently" 0 "$D" "unparseable row"
rm -rf "$D"

# A vend that drops the final newline must not silently unprobe the last row —
# the read loop keeps a trailing partial line.
D="$TMP/dep-nonewline"; mk_ready_fixture "$D"
printf 'lc-nosuchtool-238\trequired\t--version\tfixture tool' > "$D/.claude/hooks/dependencies.tsv"
_dep_case "a row with no trailing newline is still probed" 1 "$D" "is REQUIRED and not on PATH"
rm -rf "$D"

# The optional resolves-but-does-not-run arm was the one added branch with no
# fixture: a regression turning it into a hard fail, or deleting it, stayed green.
D="$TMP/dep-optbroken"; _dep_fixture "$D" "lc-faketool	optional	--version	fixture lane"
_dep_case "an OPTIONAL tool that resolves but does not run warns, still READY" 0 "$D" "resolves but does not run"
rm -rf "$D"

# THE ONE EXCEPTION TO "PLATFORM-INDEPENDENT BY CONSTRUCTION" above (LCX 1.9q,
# #414). This runs the REAL sed and tr rows from the shipped manifest against
# the HOST's sed and tr, on purpose: the defect was in the probe ARGV, not in the
# checker. `sed --version` / `tr --version` exit 1 under BSD (macOS), so every
# Mac scored NOT READY over a working toolchain while Linux CI stayed green. A
# stub cannot see that, because a stub accepts any argv. Both rows are REQUIRED
# anyway, so a host where they fail cannot run this suite in the first place.
# WHAT IT PROVES WHERE: on Linux CI, that the new probes still pass GNU. It does
# NOT prove BSD today: this file does not parse under stock macOS bash 3.2
# (OBS-356), so no Mac runs it. The BSD proof for #414 is the Mac run recorded
# in PR #625 (check-solo-dev-setup.sh, before and after). Once OBS-356 is fixed
# — or on a Mac with a newer bash — this same case proves BSD with no change.
_DEPROWS=$(grep -E '^(sed|tr)	' "$HOOKS_DIR/dependencies.tsv")
D="$TMP/dep-real-sed-tr"; _dep_fixture "$D" "$_DEPROWS"
# One row PER TOOL, counted by its own tool column: a total of 2 would also pass
# with two sed rows and no tr row, and then tr's probe would go untested.
_a326 $([ "$(printf '%s\n' "$_DEPROWS" | grep -c '^sed	')" -eq 1 ] && [ "$(printf '%s\n' "$_DEPROWS" | grep -c '^tr	')" -eq 1 ] && echo 0 || echo 1) \
   "#414 the shipped manifest still has exactly one sed row and one tr row to probe"
_dep_case "#414 the shipped sed and tr probes RUN on this host's sed and tr" 0 "$D" "every REQUIRED dependency runs (2 probed"
rm -rf "$D"
# #671 (LAW 1.0): the awk row probed `--version`, which an awk without long options (BSD,
# mawk 1.3.3) rejects — the #414 defect, one row over. GNU awk accepts any argv here, so
# the shipped probe runs through a stub that refuses long options the way those awks do.
_AWKPROBE=$(awk -F'\t' '$1=="awk"{print $3}' "$HOOKS_DIR/dependencies.tsv")
mkdir -p "$TMP/bsdawk"
printf '#!/usr/bin/env bash\ncase "${1:-}" in --*) echo "awk: unknown option $1" >&2; exit 2 ;; esac\nexec "%s" "$@"\n' "$(command -v awk)" > "$TMP/bsdawk/awk"
chmod +x "$TMP/bsdawk/awk"
# shellcheck disable=SC2086
_a326 $([ -n "$_AWKPROBE" ] && ! "$TMP/bsdawk/awk" --version </dev/null >/dev/null 2>&1 && "$TMP/bsdawk/awk" $_AWKPROBE </dev/null >/dev/null 2>&1 && echo 0 || echo 1) \
   "#671 the shipped awk probe ('$_AWKPROBE') runs on an awk that rejects --long-options (BSD, mawk 1.3.3)"
rm -rf "$TMP/bsdawk"
# ── check 8b: the DECLARED launch state (Harry's 2026-08-20 overrun audit) ────
# Every branch below was previously unreachable: the fixture omitted
# launch-state.sh, so `[ -x ... ]` was false in all ~20 sds cases and the only
# blocking check the feature adds never ran once.
D="$TMP/sds-ls-ok"; mk_ready_fixture "$D"
sds_case "declared + committed launch state -> READY" 0 "$D"

# No marker at all: the model is UNDETERMINED, and neither default is safe.
D="$TMP/sds-ls-missing"; mk_ready_fixture "$D"; rm -f "$D/.claude/launch-state"
sds_case "no launch-state marker -> NOT READY (review model undetermined)" 1 "$D" "no valid .claude/launch-state"

# Malformed: same stop, different cause. Must not degrade to a guess.
D="$TMP/sds-ls-bad"; mk_ready_fixture "$D"; printf 'shipped 2026-08-20 tester\n' > "$D/.claude/launch-state"
sds_case "malformed launch-state -> NOT READY" 1 "$D"

# GENUINELY ignored -> fail. This is the case the check exists for.
# The marker stays TRACKED on purpose. Un-tracking it made the *untracked*
# failure fire instead, so this fixture was a duplicate of sds-ls-untracked and
# the ignore branch could be deleted entirely with the suite green. Ignored-AND-
# tracked is the ONE state where `check-ignore --no-index` and plain
# `check-ignore` differ — plain is index-aware and calls a tracked file
# "not ignored", which is the silent no-op --no-index exists to prevent.
D="$TMP/sds-ls-ignored"; mk_ready_fixture "$D"
printf '.claude/declared-mode\n.claude/launch-state\n' > "$D/.gitignore"
sds_case "launch-state gitignored (but tracked) -> NOT READY" 1 "$D" "IGNORES .claude/launch-state"

# ...but the NEGATION idiom must PASS. `.claude/*` + `!.claude/launch-state` is
# the correct way to commit a file under a broad ignore, and hooks-guardrails.md
# install step 3 teaches exactly that idiom for .env.example. The first cut used
# `grep -q 'launch-state' .gitignore`, which hard-failed the fork that followed
# the instructions and told it to delete the line keeping the marker committed.
D="$TMP/sds-ls-negation"; mk_ready_fixture "$D"
printf '.claude/*\n!.claude/launch-state\n' > "$D/.gitignore"
sds_case "gitignore NEGATION (.claude/* + !launch-state) -> READY" 0 "$D"

# A comment merely MENTIONING the marker must not fail either.
D="$TMP/sds-ls-comment"; mk_ready_fixture "$D"
printf '# .claude/launch-state is committed on purpose - never ignore it\n.claude/declared-mode\n' > "$D/.gitignore"
sds_case "gitignore COMMENT mentioning launch-state -> READY" 0 "$D"

# Untracked is STRICTLY WORSE than ignored (a fresh clone gets nothing), so it
# must fail rather than warn. The first cut had this inverted.
D="$TMP/sds-ls-untracked"; mk_ready_fixture "$D"
git -C "$D" rm --cached .claude/launch-state >/dev/null 2>&1 || true
sds_case "launch-state present but UNTRACKED -> NOT READY" 1 "$D" "is UNTRACKED"

# ── check 8b, RESOLVER-ABSENT arm — the un-synced fork ───────────────────────
# Every fixture above vends launch-state.sh, so this arm never ran: round-5
# review gutted the whole block and the suite stayed at 615 passed, 0 failed.
# It matters because it is the arm an UN-SYNCED fork hits — i.e. every existing
# fork — and the gate must not be passable by deleting its own reader.
D="$TMP/sds-ls-noresolver-ok"; mk_ready_fixture "$D"; rm -f "$D/.claude/hooks/launch-state.sh"
sds_case "no resolver + valid marker -> READY (checked without it)" 0 "$D" "checked without the resolver"

D="$TMP/sds-ls-noresolver-missing"; mk_ready_fixture "$D"
rm -f "$D/.claude/hooks/launch-state.sh" "$D/.claude/launch-state"
sds_case "no resolver + NO marker -> NOT READY (cannot pass by deleting the reader)" 1 "$D" "no valid .claude/launch-state"

# EQUIVALENCE, not two hand-checked cases. The fallback is a SECOND parser, and
# a second parser is a second thing to rot: the first cut checked only the state
# token, so `live not-a-date` passed here while the resolver rejected it — a
# fork could clear the gate by removing the reader. Every marker below must get
# the SAME verdict down both paths, so a future edit to either one is caught.
# ls_equiv <name> <marker-body> <expected_exit> [state]
#   state: tracked (default) | untracked | ignored
# The 4th arg exists because the first cut varied ONLY the marker body and
# `git add -f`'d both fixtures — so tracked-ness was identical down both paths
# in every case, and the suite could not see that the resolver-absent arm
# skipped the git checks entirely. That gap let the "must be COMMITTED" half of
# the gate be bypassed by deleting the reader.
ls_equiv() { # name, marker-body, expected_exit, [tracked|untracked|ignored]
  local name="$1" body="$2" want="$3" state="${4:-tracked}" d_with d_without g_with g_without d
  d_with="$TMP/eq-with-$name"; d_without="$TMP/eq-without-$name"
  mk_ready_fixture "$d_with"; mk_ready_fixture "$d_without"
  for d in "$d_with" "$d_without"; do
    printf '%b\n' "$body" > "$d/.claude/launch-state"
    case "$state" in
      tracked)   git -C "$d" add -f .claude/launch-state >/dev/null 2>&1 || true ;;
      untracked) git -C "$d" rm --cached -f .claude/launch-state >/dev/null 2>&1 || true ;;
      ignored)   git -C "$d" add -f .claude/launch-state >/dev/null 2>&1 || true
                 printf '.claude/launch-state\n' >> "$d/.gitignore" ;;
    esac
  done
  rm -f "$d_without/.claude/hooks/launch-state.sh"
  bash "$SDS" "$d_with" >/dev/null 2>&1; g_with=$?
  bash "$SDS" "$d_without" >/dev/null 2>&1; g_without=$?
  if [ "$g_with" -ne "$want" ]; then
    FAIL=$((FAIL+1)); echo "FAIL sds-equiv: $name WITH resolver want $want got $g_with"; return; fi
  if [ "$g_without" -ne "$g_with" ]; then
    FAIL=$((FAIL+1)); echo "FAIL sds-equiv: $name DIVERGES — with resolver $g_with, without $g_without (the fallback arm is not the resolver arm's equal)"; return; fi
  PASS=$((PASS+1))
}
ls_equiv "valid"      'live 2026-08-20 harry'   0
ls_equiv "nodate"     'live not-a-date'         1
ls_equiv "noauthor"   'live 2026-08-20'         1
ls_equiv "badstate"   'shipped 2026-08-20 h'    1
ls_equiv "prelaunch"  'pre-launch 2026-08-20 h' 0
ls_equiv "cutover"    'cutover 2026-08-20 h'    0
# INDENTATION: the resolver skips only blank/comment lines and then `awk $1`
# strips leading blanks, so an indented declaration is VALID to it. The
# fallback's `^` anchor rejected it — divergence in the fail-safe direction
# (a spurious NOT READY with an unhelpful message), but divergence all the same.
ls_equiv "indented"   '   live 2026-08-20 h'    0
ls_equiv "tabbed"     '\tlive 2026-08-20 h'     0
# The whitespace CLASS matters, not just "some leading whitespace". POSIX
# [[:space:]] includes form-feed and vertical-tab; awk's default field splitting
# does NOT treat them as separators, so the resolver reads them as part of the
# state token and rejects. A [[:space:]]-based fallback accepted them — fail-OPEN,
# and a regression the indentation fix itself introduced. [:blank:] is space+tab,
# exactly what awk strips. Both paths must now REJECT (exit 1).
ls_equiv "formfeed"   '\f live 2026-08-20 h'   1
ls_equiv "vtab"       '\vlive 2026-08-20 h'    1
# COMMIT-NESS must be enforced on BOTH arms. These vary tracked/ignored rather
# than the body: previously the resolver-absent arm skipped the git checks, so
# deleting the reader turned a NOT READY into a READY.
ls_equiv "untracked"  'live 2026-08-20 h'       1 untracked
ls_equiv "ignored"    'live 2026-08-20 h'       1 ignored

# LC-4: a READY project must carry its workflow contract; without it, agents
# reconstruct the gates from CLAUDE.md's summary each ticket and drift between lanes.
D="$TMP/sds-nodevwf"; mk_ready_fixture "$D"; rm -f "$D/docs/conventions/dev-workflow.md"
sds_case "dev-workflow.md missing -> NOT READY (workflow contract absent)" 1 "$D"

D="$TMP/sds-old"; mk_ready_fixture "$D"
printf 'Canon: lettuce-codex.\nSolo-dev authorized: charlie\n| 0.1 | 2026-05-25 | Forked from lettuce-codex feature-mode template v2.10. |\n' > "$D/CLAUDE.md"
sds_case "pre-2.12 fork, never synced -> NOT READY" 1 "$D"

D="$TMP/sds-upgraded"; mk_ready_fixture "$D"
printf 'Canon: lettuce-codex.\nSolo-dev authorized: charlie\n| 0.1 | 2026-05-25 | Forked from lettuce-codex feature-mode template v2.10. |\n| 0.2 | 2026-07-16 | Pulled canonical rows v2.10 — v2.12 from lettuce-codex. |\n' > "$D/CLAUDE.md"
sds_case "v2.10 fork UPGRADED via sync row -> READY (round-1 MUST_FIX repro)" 0 "$D"

D="$TMP/sds-placeholders"; mk_ready_fixture "$D"
printf 'Canon: lettuce-codex. Board: {{PM_BOARD_ID}} and {{PM_TOOL}} on one line.\nSolo-dev authorized: charlie\n| 0.1 | 2026-07-16 | Forked from lettuce-codex feature-mode template v2.12. |\n' > "$D/CLAUDE.md"
sds_case "unfilled placeholders (2 on one line) -> NOT READY" 1 "$D"

# MUST_FIX 4 (round-4) — the lineage branches piped the whole matched LINE into the
# version grep, so an unrelated token in the same row was harvested and, MAX winning,
# became the reported lineage: a never-synced project could score READY.
D="$TMP/sds-fakever"; mk_ready_fixture "$D"
printf 'Canon: lettuce-codex.\nSolo-dev authorized: charlie\n| 0.1 | 2026-05-25 | Forked from lettuce-codex feature-mode template v2.10. gbrain synced to v3.5 |\n' > "$D/CLAUDE.md"
sds_case "unrelated version on the fork row must not fake lineage -> NOT READY" 1 "$D"

D="$TMP/sds-nonexec"; mk_ready_fixture "$D"
chmod -x "$D/.claude/hooks/check-gstack.sh"
# On a Windows/NTFS checkout the POSIX exec bit is not honoured — `chmod -x`
# succeeds but `[ -x ]` still reports true, so this case cannot be exercised.
# Probe the filesystem and SKIP rather than emit a spurious FAIL: a suite that
# always exits 1 on a whole platform cannot be used as a gate there (the same
# reasoning the settings-fragment fix above applies).
if [ -x "$D/.claude/hooks/check-gstack.sh" ]; then
  echo "note: filesystem does not honour the exec bit — exec-bit case skipped"
else
  sds_case "BLOCKING hook not executable -> NOT READY (exec bit is load-bearing)" 1 "$D"
fi

D="$TMP/sds-nonexec-soft"; mk_ready_fixture "$D"
chmod -x "$D/.claude/hooks/session-context.sh"
sds_case "non-blocking hook not executable -> warn only, READY" 0 "$D"

D="$TMP/sds-hook-missing"; mk_ready_fixture "$D"
rm "$D/.claude/hooks/git-doctrine-guard.sh"
sds_case "one blocking hook missing -> NOT READY" 1 "$D"

D="$TMP/sds-executor-missing"; mk_ready_fixture "$D"
rm "$D/.claude/workflows/close-out.js"
sds_case "executor missing -> NOT READY" 1 "$D"

D="$TMP/sds-no-settings"; mk_ready_fixture "$D"
rm "$D/.claude/settings.json"
sds_case "settings.json missing -> NOT READY" 1 "$D"

D="$TMP/sds-no-lineage"; mk_ready_fixture "$D"
printf 'Canon: lettuce-codex.\nSolo-dev authorized: charlie\nA CLAUDE.md with no fork lineage row at all.\n' > "$D/CLAUDE.md"
sds_case "CLAUDE.md present but NO lineage row -> NOT READY" 1 "$D"

D="$TMP/sds-distractor"; mk_ready_fixture "$D"
printf 'Canon: lettuce-codex. gbrain synced to v3.5 nightly. Uses feature-mode template v9.9 ideas informally.\nSolo-dev authorized: charlie\n| 0.1 | 2026-05-25 | Forked from lettuce-codex feature-mode template v2.10. |\n' > "$D/CLAUDE.md"
sds_case "distractor prose versions do NOT fake lineage -> NOT READY (round-2 repro)" 1 "$D"

# .claude/declared-mode is read by no gate since 2026-09-26 (the desktop app
# copies it into every new worktree). A legacy file, current or stale, changes
# nothing about readiness — and the checker SAYS it is not read, so nobody
# mistakes its presence for a declaration.
D="$TMP/sds-marker-today"; mk_ready_fixture "$D"
printf 'solo-dev %s — authorized in chat\n' "$(date +%Y-%m-%d)" > "$D/.claude/declared-mode"
sds_case "a legacy declared-mode file changes nothing -> READY" 0 "$D"
if bash "$SDS" "$D" 2>/dev/null | grep -q "NOT read by any gate"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL sds: a legacy declared-mode file must be reported as NOT read by any gate"
fi
D="$TMP/sds-no-declaration-hook"; mk_ready_fixture "$D"; rm -f "$D/.claude/hooks/declaration.sh"
sds_case "declaration.sh missing -> NOT READY (no declaration can be recorded or verified)" 1 "$D"
# #479: every spelling that copies the same file, not only the literal line —
# the list is gitignore syntax, so a directory, a glob and a case fold all copy.
for _wti in '.claude/declared-mode' '/.claude/pending-closeout' '.claude/declarations/' '.claude/ci-waiver' \
            '.claude/' '.claude/*' '**/declared-mode' './.claude/ci-waiver' '.claude//pending-closeout' \
            '.Claude/Declared-Mode' '.claude/delegation/' '.claude/declarations/0a0a-1111.json'; do
  D="$TMP/sds-wti-$(printf '%s' "$_wti" | tr -c 'a-z' '_')"; mk_ready_fixture "$D"
  printf '.env.local\r\n%s\r\n' "$_wti" > "$D/.worktreeinclude"
  sds_case ".worktreeinclude listing gate marker '$_wti' -> NOT READY" 1 "$D"
done
D="$TMP/sds-wti-ok"; mk_ready_fixture "$D"; printf '.env.local\n.claude/declared-mode-notes.md\n.claude/settings.local.json\n*.local.json\n' > "$D/.worktreeinclude"
sds_case ".worktreeinclude with ordinary files only (and a near-miss name) -> READY" 0 "$D"

D="$TMP/sds-unwired"; mk_ready_fixture "$D"
printf '{"hooks":"admin-merge-gate git-doctrine-guard"}\n' > "$D/.claude/settings.json"
sds_case "settings missing 2 blocking hooks -> NOT READY" 1 "$D"

D="$TMP/sds-ratchet"; mk_ready_fixture "$D"
touch "$D/.claude/pending-closeout"
sds_case "armed ratchet -> warn only, READY" 0 "$D"

D="$TMP/sds-none-auth"; mk_ready_fixture "$D"
printf 'Canon: lettuce-codex.\nSolo-dev authorized: none\n| 0.1 | 2026-07-16 | Forked from lettuce-codex feature-mode template v2.12. |\n' > "$D/CLAUDE.md"
sds_case "authorization none -> warn only, READY" 0 "$D"

# ---- round-3 false-positive repros (caught live against lettuce-budget #78) ----
# 1. Sync row written as "Canonical sync vX.Y -> vZ.W" (the phrasing real sync
#    PRs use) must count as lineage — only "Pulled canonical rows" was recognized.
D="$TMP/sds-syncrow-alt"; mk_ready_fixture "$D"
printf 'Canon: lettuce-codex.\nSolo-dev authorization: charlie\n| 0.1 | 2026-07-13 | Forked from lettuce-codex feature-mode template v2.10. |\n| 0.2 | 2026-07-17 | Canonical sync v2.10 -> v2.12. Absorbed rules 8+9. |\n' > "$D/CLAUDE.md"
sds_case "v2.10 fork upgraded via 'Canonical sync' row phrasing -> READY (round-3 repro)" 0 "$D"

# 2. Placeholder MENTIONS in revision-history rows / deprecation notes are
#    documentation, not unfilled config — must NOT fail the project.
D="$TMP/sds-doc-placeholders"; mk_ready_fixture "$D"
printf 'Canon: lettuce-codex.\nSolo-dev authorization: charlie\nNote: {{FULL_RANGE_AUTHORIZED}} from older template versions is deprecated.\n| 0.1 | 2026-07-16 | Forked from lettuce-codex feature-mode template v2.12. {{SOLO_DEV_AUTHORIZED}} = charlie. |\n' > "$D/CLAUDE.md"
sds_case "placeholder mentions in history row + deprecation note -> READY (round-3 repro)" 0 "$D"
# ...but a REAL unfilled placeholder outside those contexts still fails:
D="$TMP/sds-real-placeholder"; mk_ready_fixture "$D"
printf 'Canon: lettuce-codex.\nBoard: {{PM_BOARD_ID}}\nSolo-dev authorization: charlie\n| 0.1 | 2026-07-16 | Forked from lettuce-codex feature-mode template v2.12. |\n' > "$D/CLAUDE.md"
sds_case "real unfilled placeholder still -> NOT READY (guard against over-exclusion)" 1 "$D"

# 3. Live auth line spelled "authorization" + a history row containing the word
#    "none" — the old regex missed the live line and warned off the history row.
#    Assert no false "set to none" warn appears for an authorized project.
D="$TMP/sds-authz-spelling"; mk_ready_fixture "$D"
printf 'Canon: lettuce-codex.\nSolo-dev authorization: charlie (full range)\n| 0.1 | 2026-07-16 | Forked from lettuce-codex feature-mode template v2.12. SOLO_DEV_AUTHORIZED = charlie; ONBOARDING_RESTRICTED = none. |\n' > "$D/CLAUDE.md"
sds_case "auth line spelled 'authorization' + 'none' in history row -> READY (round-3 repro)" 0 "$D"
if bash "$SDS" "$D" 2>/dev/null | grep -q "authorization set to none"; then
  FAIL=$((FAIL+1)); echo "FAIL sds: false 'set to none' warn from history row (round-3 repro)"
else
  PASS=$((PASS+1))
fi

# ---------------------------------------------------------------------------
# session-context.sh canon-clone line (#517): three states, three different
# instructions. A clone that resolves says so; a set-but-wrong path and an unset
# variable each say "gh api, and SAY SO" — and the two must not read alike, or
# the human is sent to set a variable that is already set.
SCC="$HOOKS_DIR/session-context.sh"
git init -q "$TMP/canonclone" && git -C "$TMP/canonclone" remote add origin https://github.com/Lettuce-Labs/lettuce-codex.git
git init -q "$TMP/otherclone" && git -C "$TMP/otherclone" remote add origin https://user:s3cr3t-tok@github.com/Lettuce-Labs/lettuce-codex-fork.git
SCC_OUT=$(CODEX_LOCAL_CLONE="$TMP/canonclone" bash "$SCC" </dev/null 2>/dev/null)
if printf '%s' "$SCC_OUT" | grep -q 'canon clone: \$CODEX_LOCAL_CLONE=.*canonclone (resolves'; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context: a resolving \$CODEX_LOCAL_CLONE not reported as resolving"; fi
SCC_OUT=$(CODEX_LOCAL_CLONE="$TMP/no-such-clone" bash "$SCC" </dev/null 2>/dev/null)
if printf '%s' "$SCC_OUT" | grep -q 'no-such-clone but it holds no .git'; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context: a wrong \$CODEX_LOCAL_CLONE not reported"; fi
SCC_OUT=$(CODEX_LOCAL_CLONE="$TMP/otherclone" bash "$SCC" </dev/null 2>/dev/null)
if printf '%s' "$SCC_OUT" | grep -q 'otherclone is not a lettuce-codex clone'; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context: a clone of another repo announced as canon"; fi
if printf '%s' "$SCC_OUT" | grep -q 's3cr3t-tok'; then
  FAIL=$((FAIL+1)); echo "FAIL session-context: a credential in the origin URL was printed"; else PASS=$((PASS+1)); fi
SCC_OUT=$(env -u CODEX_LOCAL_CLONE bash "$SCC" </dev/null 2>/dev/null)
if printf '%s' "$SCC_OUT" | grep -q 'CODEX_LOCAL_CLONE is not set on this machine'; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context: an unset \$CODEX_LOCAL_CLONE not reported"; fi

# ---------------------------------------------------------------------------
# session-context.sh observation-log reader (RA-08, issue #106). Offline: a
# fixture log is fed via $OBS_LOG (the same env seam the hook honours), so the
# reader is exercised without touching the real repo log. Asserts the shared
# UNRESOLVED rule — an OBS-N is open unless a later `RESOLVED: OBS-N` line
# references it — surfaces the right set: an unresolved entry IS shown, a
# RESOLVED-referenced one is NOT, and an unresolved 🔴 Critical always IS.
SC="$HOOKS_DIR/session-context.sh"
OBSFIX="$TMP/obs-log.md"
cat > "$OBSFIX" <<'OBSEOF'
# _observations-log.md — fixture

## 2026-08-03 10:00 — PR #200 — 🟡 unresolved moderate

**ID:** OBS-901
**Observation:** open moderate finding.
**Severity:** 🟡 Moderate
**Suggested target:** somewhere

## 2026-08-03 10:05 — PR #201 — 🟡 resolved one

**ID:** OBS-902
**Observation:** this one got fixed later.
**Severity:** 🟡 Moderate
**Suggested target:** somewhere

## 2026-08-03 10:10 — PR #202 — 🔴 critical open

**ID:** OBS-903
**Observation:** critical open finding.
**Severity:** 🔴 Critical
**Suggested target:** somewhere

## 2026-08-03 legacy entry, no ID — 🔴 must be grandfathered out

Pre-convention entry with a 🔴 in its heading but no **ID:** field — the reader
must NOT surface it (the resolution mechanism is forward-looking, single-scheme).

RESOLVED: OBS-902 — 2026-08-03 — fixed in PR #205
OBSEOF
SC_OUT=$(OBS_LOG="$OBSFIX" bash "$SC" 2>/dev/null)
if printf '%s' "$SC_OUT" | grep -q "OBS-901"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context: unresolved OBS-901 not surfaced"; fi
if printf '%s' "$SC_OUT" | grep -q "OBS-902"; then
  FAIL=$((FAIL+1)); echo "FAIL session-context: RESOLVED OBS-902 surfaced (should drop out)"; else PASS=$((PASS+1)); fi
if printf '%s' "$SC_OUT" | grep -q "OBS-903"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context: unresolved 🔴 Critical OBS-903 not surfaced"; fi
# A legacy (no-ID) entry, even Critical, is grandfathered out — the reader keys
# only off the OBS-N anchor, so RA-02 can apply the identical rule.
if printf '%s' "$SC_OUT" | grep -q "grandfathered out"; then
  FAIL=$((FAIL+1)); echo "FAIL session-context: legacy no-ID entry surfaced (must be ignored)"; else PASS=$((PASS+1)); fi

# LC-12 multi-class ORDERING + BOUND. `for (c in ccount)` is hash order in POSIX
# awk and differs across BSD/gawk/mawk, so the worst class could print LAST —
# measured: a 20-occurrence class appeared BELOW a 3-occurrence one. The most
# entrenched mechanism failure is exactly what this surface exists to escalate,
# so it must lead, and the block must stay bounded like its UNRESOLVED sibling.
# Every other LC-12 case uses a single class, so none of them can see this.
mk_multi() { # mk_multi <file> — 6 classes at distinct counts, worst = alpha-gap
  : > "$1"; local cls n i b=100
  # Names chosen so alphabetical order is the REVERSE of count order. With the
  # old alpha-gap:20 fixture the worst class was also alphabetically first, so
  # "worst-first" was satisfied by a pure name sort — review deleted the count
  # comparison entirely and all 537 cases stayed green.
  for spec in zulu-gap:20 mike-gap:9 echo-gap:7 delta-gap:5 charlie-gap:4 alpha-gap:3; do
    cls=${spec%%:*}; n=${spec##*:}
    for i in $(seq 1 "$n"); do printf '## e\n\n**ID:** OBS-%s%02d\n**Class:** %s\n\n' "$b" "$i" "$cls" >> "$1"; done
    b=$((b+1))
  done
}
MFIX="$TMP/obs-multi.md"; mk_multi "$MFIX"
M_OUT=$(OBS_LOG="$MFIX" bash "$SC" 2>/dev/null)
# The FULL sequence, not just the head — a head assertion cannot tell count order
# from name order, and positions 2..5 are where a wrong sort actually shows.
M_SEQ=$(printf '%s' "$M_OUT" | grep '↻' | sed 's/.*↻ \([a-z0-9-]*\) .*/\1/' | tr '\n' ' ')
if [ "$M_SEQ" = "zulu-gap mike-gap echo-gap delta-gap charlie-gap " ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: recurrence list not ordered worst-first (got: $M_SEQ)"; fi
# and the class the CAP drops must be the least-recurring one. Under a name sort
# the cap hid zulu-gap (20 occurrences) while showing alpha-gap (3).
if [ "$(printf '%s' "$M_OUT" | grep -c 'alpha-gap')" = "0" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: the cap dropped a worse class than one it displayed"; fi
# and the block must be bounded, with an overflow line naming what was hidden
# EXACT, not `-le 5`: 6 classes are over threshold and the cap is 5, so the
# expectation is 5. `-le` was satisfied by 0 and could only fail upward.
if [ "$(printf '%s' "$M_OUT" | grep -c '↻')" = "5" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: recurrence list not capped at exactly 5 of 6 over-threshold classes"; fi
# the header is printed once, not once per class (it sits inside the print loop)
if [ "$(printf '%s' "$M_OUT" | grep -c 'RECURRING failure classes')" = "1" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: RECURRING header repeated per class"; fi
# the exact number, not just presence: 6 over-threshold classes, cap 5 → "1 more".
# Mutated to (nrec * 99) the presence-only form stayed green.
if printf '%s' "$M_OUT" | grep -q 'and 1 more recurring class'; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: overflow line missing or reports the wrong hidden count"; fi

# ---- LC-12 RECURRENCE: a failure CLASS that keeps recurring is a statement about
# the MECHANISM, not about whoever hit it. Counted over UNRESOLVED entries only —
# a class whose instances were all resolved is a class that got repaired. The
# threshold is 3, which is this repo's own instinct: its log proposed a rule at
# occurrence 3 and then recorded five occurrences with no rule adopted.
# Every default-threshold case below asserts behaviour AT the default, so an
# ambient OBS_RECURRENCE_THRESHOLD would silently retune 17 of them. Scrub once.
unset OBS_RECURRENCE_THRESHOLD
RFIX="$TMP/obs-recur.md"
mk_recur() { # mk_recur <file> <count> <class> <id-base>
  : > "$1"
  local i
  for i in $(seq 1 "$2"); do
    printf '## 2026-08-19 %02d:00 — occurrence %s — gap\n\n**ID:** OBS-%03d\n**Class:** %s\n**Severity:** 🟡 Moderate\n\n' "$i" "$i" "$(($4 + i))" "$3" >> "$1"
  done
}
# below threshold → silent (a second occurrence is not yet a pattern)
mk_recur "$RFIX" 2 gate3-skipped 100
R_OUT=$(OBS_LOG="$RFIX" bash "$SC" 2>/dev/null)
if printf '%s' "$R_OUT" | grep -q "RECURRING failure classes"; then
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: 2 occurrences fired the recurrence surface (threshold is 3)"; else PASS=$((PASS+1)); fi
# at threshold → fires, and NAMES the class (a count with no name is unactionable)
mk_recur "$RFIX" 3 gate3-skipped 200
R_OUT=$(OBS_LOG="$RFIX" bash "$SC" 2>/dev/null)
if printf '%s' "$R_OUT" | grep -q "RECURRING failure classes"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: 3 unresolved of one class did not fire the recurrence surface"; fi
if printf '%s' "$R_OUT" | grep -q "gate3-skipped"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: recurrence line does not name the class"; fi
# all instances RESOLVED → silent. Recurrence measures unrepaired debt, not history.
mk_recur "$RFIX" 3 gate3-skipped 300
for i in 301 302 303; do printf 'RESOLVED: OBS-%s — 2026-08-19 — repaired\n' "$i" >> "$RFIX"; done
R_OUT=$(OBS_LOG="$RFIX" bash "$SC" 2>/dev/null)
if printf '%s' "$R_OUT" | grep -q "RECURRING failure classes"; then
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: a fully-RESOLVED class still counted as recurring"; else PASS=$((PASS+1)); fi
# a Class tag inside a FENCED example is documentation, not data. NOTE: this
# asserts an INHERITED property — fence handling lives in a shared upstream rule,
# so no Class-specific mutation can break it (verified: mutating the Class regex
# leaves this green). It is kept as a regression pin on the inheritance, not
# claimed as independently load-bearing.
mk_recur "$RFIX" 2 gate3-skipped 400
printf '## 2026-08-19 doc — convention\n\n**ID:** OBS-499\n\n```\n**Class:** gate3-skipped\n```\n\n' >> "$RFIX"
R_OUT=$(OBS_LOG="$RFIX" bash "$SC" 2>/dev/null)
if printf '%s' "$R_OUT" | grep -q "RECURRING failure classes"; then
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: a Class tag inside a code fence was counted as a real occurrence"; else PASS=$((PASS+1)); fi

# ---- LC-12 ROUND-2 (review findings, all four reproduced before fixing). The
# common thread: every round-1 case used ONE fixed spelling, ONE threshold, and
# DISTINCT counts, so none of them could see any of this.

# (a) The Class tag is HAND-TYPED by agents across sessions — which is precisely
#     the variance the feature exists to survive. Keyed verbatim, one real class
#     splits into spelling variants and each may fall UNDER the threshold: the
#     surface then prints NOTHING for a class recurring 4 times. Normalized to
#     the kebab slug the convention already promises, all four spellings are one.
NFIX="$TMP/obs-norm.md"; : > "$NFIX"
nb=600
#     Round-2's fixture varied only case and space RUNS — and a space run
#     collapses to a single dash, so it could never produce a doubled dash or a
#     trailing dot. Both live spellings below were reproduced splitting the class.
for cls in "Gate3-Skipped" "gate3-skipped" "GATE3-SKIPPED" "gate3   skipped" "gate3 - skipped" "gate3-skipped." "(gate3-skipped)" "\`gate3-skipped\`"; do
  printf '## 2026-08-19 — e\n\n**ID:** OBS-%s\n**Class:** %s\n\n' "$nb" "$cls" >> "$NFIX"
  nb=$((nb+1))
done
N_OUT=$(OBS_LOG="$NFIX" bash "$SC" 2>/dev/null)
if [ "$(printf '%s' "$N_OUT" | grep -c '↻')" = "1" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: spelling variants of one class counted as separate classes"; fi
if printf '%s' "$N_OUT" | grep -q '↻ gate3-skipped — 8 unresolved'; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: normalized class did not total all 8 occurrences"; fi
# and the NAME printed must be a slug that actually exists in the log — the first
# normalization printed `gate3---skipped`, a class nobody ever wrote.
if [ "$(printf '%s' "$N_OUT" | grep -c '↻ -')" = "0" ] && printf '%s' "$N_OUT" | grep -qE '↻ [a-z0-9]+(-[a-z0-9]+)* —'; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: recurrence line printed a mangled class name (leading/trailing separator or dash run)"; fi

# (b) Ties. Strict `<` in the insertion sort leaves EQUAL counts in for-in hash
#     order — the same unspecified order the sort was added to remove, and a tie
#     straddling the cap drops a different class per awk flavor. zeta is written
#     FIRST in the fixture, so file order and name order disagree on purpose.
#     FIVE tied classes, written in reverse-alphabetical order. Two was not
#     enough: measured, a 2-class fixture happened to hash alphabetically on this
#     awk, so it passed WITH THE FIX REMOVED — a test fitted to one machine. With
#     five, an accidentally-sorted hash order is not a plausible pass, and the
#     assertion is the full printed sequence rather than just the head.
TFIX="$TMP/obs-tie.md"; : > "$TFIX"
tb=700
for cls in zeta-tie yank-tie xray-tie bravo-tie alpha-tie; do
  for i in 1 2 3; do printf '## 2026-08-19 — e\n\n**ID:** OBS-%s\n**Class:** %s\n\n' "$tb" "$cls" >> "$TFIX"; tb=$((tb+1)); done
done
T_OUT=$(OBS_LOG="$TFIX" bash "$SC" 2>/dev/null | grep '↻' | sed 's/.*↻ \([a-z0-9-]*\) .*/\1/' | tr '\n' ' ')
if [ "$T_OUT" = "alpha-tie bravo-tie xray-tie yank-tie zeta-tie " ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: equal-count classes not ordered by name (got: $T_OUT)"; fi

# (c) The threshold knob, unvalidated, fails SILENTLY in both directions. Passed
#     to awk a non-numeric value keeps string type, so `>=` becomes a string
#     compare and suppresses EVERY class — a 20-occurrence class included. The
#     singleton in this fixture is what makes the `0` case discriminating: with
#     0 taken literally it would be promoted to "recurring".
GFIX="$TMP/obs-thresh.md"; : > "$GFIX"
gb=800
for i in 1 2 3; do printf '## 2026-08-19 — e\n\n**ID:** OBS-%s\n**Class:** real-gap\n\n' "$gb" >> "$GFIX"; gb=$((gb+1)); done
printf '## 2026-08-19 — e\n\n**ID:** OBS-%s\n**Class:** lone-gap\n\n' "$gb" >> "$GFIX"
if [ "$(OBS_RECURRENCE_THRESHOLD=abc OBS_LOG="$GFIX" bash "$SC" 2>/dev/null | grep -c '↻')" = "1" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: a non-numeric threshold did not fall back to the default"; fi
if [ "$(OBS_RECURRENCE_THRESHOLD=0 OBS_LOG="$GFIX" bash "$SC" 2>/dev/null | grep -c 'lone-gap')" = "0" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: threshold 0 promoted a single occurrence to recurring"; fi
# a VALID override must still win — the fallback must not eat real config
if [ "$(OBS_RECURRENCE_THRESHOLD=4 OBS_LOG="$GFIX" bash "$SC" 2>/dev/null | grep -c '↻')" = "0" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: a valid threshold override was ignored"; fi

# (d) REGRESSION PIN, and the one that matters most. The first cut of the
#     validation above read $OBS_RECURRENCE_THRESHOLD bare under `set -u`, so on
#     every machine that never sets the knob — i.e. all of them — the hook ABORTED
#     at that line and the ENTIRE session-context banner vanished. A fail-open
#     advisory surface turned fail-closed while "fixing" a NOTE. Unset must stay
#     silent-and-working, so this asserts the ordinary output still appears.
#     `env -u` rather than a bare call: the pin must GUARANTEE the unset
#     condition, not inherit it. Measured — with the regression reintroduced,
#     `OBS_RECURRENCE_THRESHOLD=3 bash run.sh` reports 541 passed / 0 failed
#     while the hook aborts everywhere the knob is not set. A pin the ambient
#     environment can satisfy is not a pin.
if env -u OBS_RECURRENCE_THRESHOLD OBS_LOG="$GFIX" bash "$SC" 2>/dev/null | grep -q 'UNRESOLVED observations'; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: hook produced no output with the threshold env var UNSET (set -u abort?)"; fi

# (e) LEGACY entries have no **ID:** (the convention is forward-looking and the
#     log is explicitly not restructured). One that happens to carry a Class tag
#     must NOT count — otherwise the surface escalates on grandfathered history
#     nobody can resolve. Mutation-confirmed unpinned by review: deleting the
#     `oid[i] != ""` conjunct left all 529 cases green.
LFIX="$TMP/obs-legacy.md"; : > "$LFIX"
for i in 1 2 3; do printf '## 2026-07-01 — legacy %s\n\n**Class:** legacy-gap\n\n' "$i" >> "$LFIX"; done
if [ "$(OBS_LOG="$LFIX" bash "$SC" 2>/dev/null | grep -c 'legacy-gap')" = "0" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: ID-less legacy entries counted toward a recurrence class"; fi
# stronger: mixed. Two ID-bearing + two ID-less of ONE class must total 2, not 4,
# so the count itself is pinned rather than just the all-legacy silence.
: > "$LFIX"
for i in 1 2; do printf '## 2026-08-19 — e\n\n**ID:** OBS-95%s\n**Class:** mix-gap\n\n' "$i" >> "$LFIX"; done
for i in 1 2; do printf '## 2026-07-01 — legacy %s\n\n**Class:** mix-gap\n\n' "$i" >> "$LFIX"; done
if [ "$(OBS_RECURRENCE_THRESHOLD=2 OBS_LOG="$LFIX" bash "$SC" 2>/dev/null | grep -c '↻ mix-gap — 2 unresolved')" = "1" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: ID-less entries inflated a class count"; fi

# (f) a valid threshold with a LEADING ZERO must read as its numeric value. The
#     first validation rejected any leading zero, so `010` silently became 3.
if [ "$(OBS_RECURRENCE_THRESHOLD=010 OBS_LOG="$MFIX" bash "$SC" 2>/dev/null | grep -c '↻')" = "1" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: a leading-zero threshold (010) was not read as 10"; fi

# (h) UNTAGGED entries — the production-dominant shape, and the sibling omission
#     to (e): review deleted the `ocls[i] != ""` conjunct and all 534 cases
#     stayed green. Without it a log of ordinary untagged observations prints
#     `↻  — N unresolved occurrences`, a blank-named class, at every session
#     start. The live log is 13 IDs to 1 Class, so this is the common case.
UFIX="$TMP/obs-untagged.md"; : > "$UFIX"
for i in 1 2 3 4; do printf '## 2026-08-19 — e\n\n**ID:** OBS-97%s\n**Severity:** 🟡 Moderate\n\n' "$i" >> "$UFIX"; done
if [ "$(OBS_LOG="$UFIX" bash "$SC" 2>/dev/null | grep -c '↻')" = "0" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: untagged entries were counted as one blank-named class"; fi
#     and a tag that NORMALIZES to empty must take the same path, not a blank
#     class. Documented as a deliberate drop rather than a surfaced error: the
#     tag is optional free text, so a malformed one is treated as absent.
: > "$UFIX"
for i in 1 2 3; do printf '## 2026-08-19 — e\n\n**ID:** OBS-98%s\n**Class:** ***\n\n' "$i" >> "$UFIX"; done
if [ "$(OBS_LOG="$UFIX" bash "$SC" 2>/dev/null | grep -c '↻')" = "0" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: a class normalizing to empty produced a blank-named class"; fi

# (h2) reading ORDER: both banners come from one awk END block, so their
#      sequence is enforced only by statement position and no case captured both
#      in one output. UNRESOLVED (the addressable findings) must lead.
OFIX_OUT=$(OBS_LOG="$MFIX" bash "$SC" 2>/dev/null | grep -n 'UNRESOLVED observations\|RECURRING failure classes' | head -1)
if printf '%s' "$OFIX_OUT" | grep -q 'UNRESOLVED observations'; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: RECURRING banner precedes UNRESOLVED (got: $OFIX_OUT)"; fi

# (i) THE CONVERSION THIS PR MADE, finally pinned. The reader's `exit 0` became
#     `if (nsel > 0) { ... }`. Note the rationale precisely: `nsel == 0` implies
#     no unresolved entries, hence no classes counted, so "the recurrence pass
#     can now run" describes an UNREACHABLE state. The conversion's one real
#     effect is that the guard
#     is now the ONLY thing suppressing the UNRESOLVED header when nothing is
#     unresolved — mutated to `if (1)` the suite stayed green while the hook
#     printed a bare, entry-less header at every session start. Silence on a
#     fully-resolved log is the behaviour `exit 0` used to guarantee.
RFIX2="$TMP/obs-allresolved.md"; : > "$RFIX2"
for i in 1 2 3; do printf '## 2026-08-19 — e\n\n**ID:** OBS-99%s\n\n' "$i" >> "$RFIX2"; done
for i in 1 2 3; do printf 'RESOLVED: OBS-99%s — 2026-08-19 — repaired\n' "$i" >> "$RFIX2"; done
if [ "$(OBS_LOG="$RFIX2" bash "$SC" 2>/dev/null | grep -c 'UNRESOLVED observations')" = "0" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: UNRESOLVED header printed with nothing unresolved"; fi

# (j) a duplicated Class line in one entry is LAST-WINS. Malformed input either
#     way, but the rule should not flip silently under a refactor. Matches the
#     pre-existing `**ID:**` handler, which is unconditional assignment too.
DFIX="$TMP/obs-dup.md"; : > "$DFIX"
printf '## 2026-08-19 — e\n\n**ID:** OBS-961\n**Class:** aa-gap\n**Class:** bb-gap\n\n' >> "$DFIX"
for i in 2 3; do printf '## 2026-08-19 — e\n\n**ID:** OBS-96%s\n**Class:** bb-gap\n\n' "$i" >> "$DFIX"; done
if [ "$(OBS_LOG="$DFIX" bash "$SC" 2>/dev/null | grep -c '↻ bb-gap — 3 unresolved occurrences$')" = "1" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: duplicated Class line is no longer last-wins"; fi

# (k) singular. At threshold 1 — a value the validator accepts — a one-occurrence
#     class read "1 unresolved occurrences". Cosmetic, but the sibling overflow
#     line already hedges plurality, so the block disagreed with itself.
SFIX="$TMP/obs-singular.md"; : > "$SFIX"
printf '## 2026-08-19 — e\n\n**ID:** OBS-971\n**Class:** lone-class\n\n' > "$SFIX"
if [ "$(OBS_RECURRENCE_THRESHOLD=1 OBS_LOG="$SFIX" bash "$SC" 2>/dev/null | grep -c '1 unresolved occurrence$')" = "1" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: single occurrence not rendered in the singular"; fi

#     multi-zero takes the same all-zeros arm as `0` but was untested
if [ "$(OBS_RECURRENCE_THRESHOLD=00 OBS_LOG="$GFIX" bash "$SC" 2>/dev/null | grep -c 'at 3+ unresolved')" = "1" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: a multi-zero threshold (00) did not fall back to the default"; fi

# (g) the banner must print the threshold NUMERICALLY — `010` compared correctly
#     but echoed back verbatim as "at 010+", a number nobody configured.
if [ "$(OBS_RECURRENCE_THRESHOLD=010 OBS_LOG="$MFIX" bash "$SC" 2>/dev/null | grep -c 'at 10+ unresolved')" = "1" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context LC-12: banner did not print the threshold numerically"; fi

# ≤5 non-critical bound + overflow line (round-1 SHOULD_FIX: cap was untested).
# 7 non-critical unresolved → exactly 5 surfaced (newest-first) + "…and 2 more".
BFIX="$TMP/obs-bound.md"; : > "$BFIX"
for k in 501 502 503 504 505 506 507; do
  printf '## 2026-08-03 %s — PR #%s — 🟡 open\n\n**ID:** OBS-%s\n**Severity:** 🟡 Moderate\n\n' "$k" "$k" "$k" >> "$BFIX"
done
B_OUT=$(OBS_LOG="$BFIX" bash "$SC" 2>/dev/null)
if [ "$(printf '%s\n' "$B_OUT" | grep -c 'OBS-50[0-9]')" -eq 5 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context: ≤5 bound — expected exactly 5 non-criticals, got $(printf '%s\n' "$B_OUT" | grep -c 'OBS-50[0-9]')"; fi
if printf '%s' "$B_OUT" | grep -q "and 2 more unresolved"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context: overflow '…and 2 more unresolved' line missing"; fi

# Every unresolved 🔴 Critical bypasses the ≤5 bound (round-1 SHOULD_FIX).
# 6 critical unresolved → all 6 surfaced, no overflow line.
CFIX="$TMP/obs-crit.md"; : > "$CFIX"
for k in 601 602 603 604 605 606; do
  printf '## 2026-08-03 %s — PR #%s — 🔴 crit\n\n**ID:** OBS-%s\n**Severity:** 🔴 Critical\n\n' "$k" "$k" "$k" >> "$CFIX"
done
C_OUT=$(OBS_LOG="$CFIX" bash "$SC" 2>/dev/null)
if [ "$(printf '%s\n' "$C_OUT" | grep -c 'OBS-60[0-9]')" -eq 6 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context: criticals must bypass the ≤5 bound — expected 6, got $(printf '%s\n' "$C_OUT" | grep -c 'OBS-60[0-9]')"; fi

# Fence-awareness (round-1 NOTE): a col-0 RESOLVED inside a fenced example must
# NOT resolve — OBS-700 stays open. RA-02 inherits this rule.
FFIX="$TMP/obs-fence.md"
printf '## 2026-08-03 — PR #700 — 🟡 open\n\n**ID:** OBS-700\n**Severity:** 🟡 Moderate\n\nExample of the resolution format (must be ignored — it is documentation):\n```\nRESOLVED: OBS-700 — 2026-08-03 — not a real resolution\n```\n' > "$FFIX"
F_OUT=$(OBS_LOG="$FFIX" bash "$SC" 2>/dev/null)
if printf '%s' "$F_OUT" | grep -q "OBS-700"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL session-context: fenced RESOLVED wrongly resolved OBS-700 (fence-awareness)"; fi

# ---------------------------------------------------------------------------
# pre-merge-requirements.sh — the ADVISORY, NON-BLOCKING pre-merge reminder
# (RA-06B, issue #104). The load-bearing invariant under test: this hook ALWAYS
# exits 0 (it NEVER blocks a merge — RA-03's admin-merge-gate is the block), it
# fires on EVERY `gh pr merge` attempt INCLUDING one the gate would PASS (so it
# is not read as "only when something is wrong"), it re-states the DERIVED
# requirement (route-from-diff.sh) vs what has been POSTED, and its output is
# <=5 lines. Reuses the same scriptable gh shim + $GH_FIXTURES as the RA-03
# cases (diff-<n> drives derivation, comments-<n> is the posted verdict block).
PMR="pre-merge-requirements.sh"
rm -f "$GH_FIXTURES"/*
# pmr: run the hook, assert exit code + (optional) stderr pattern + a <=maxlines
# bound in ONE registered case. maxlines is ALWAYS checked (the signpost bound).
pmr() { # pmr <want-exit> <payload> <grep-ere|EMPTY> <maxlines> <label>
  local want="$1" payload="$2" pat="$3" maxl="$4" label="$5" err got nlines ok=1
  err=$(printf '%s' "$payload" | bash "$HOOKS_DIR/$PMR" 2>&1 >/dev/null); got=$?
  nlines=$(printf '%s' "$err" | grep -c .)
  [ "$got" -eq "$want" ] || ok=0
  [ "$nlines" -le "$maxl" ] || ok=0
  if [ "$pat" != "EMPTY" ]; then printf '%s' "$err" | grep -Eq "$pat" || ok=0
  else [ -z "$err" ] || ok=0; fi
  if [ "$ok" -eq 1 ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [$PMR] $label — want exit $want (got $got), <=$maxl lines (got $nlines), stderr ~ /$pat/"
    [ -n "$err" ] && printf '%s\n' "$err" | head -5 | sed 's/^/       | /'
  fi
}
# 0. Non-merge command → totally silent, exit 0 (no false fire on gh pr create).
pmr 0 "$(cmd 'gh pr create --title x --body y')" EMPTY 0 "non-merge gh command is silent"

# LC-8 — SELF-DISCLOSED DEVIATIONS surfaced at merge time. Field case: an AUTH PR
# stated in its OWN shipped doc that it should not merge on the automated gate
# alone, and merged anyway; the skipped gate had a live money-path defect behind
# it. Disclosure that nobody re-reads at merge time is indistinguishable from
# silence, so the hook lifts the PR's own `## Deviations` in front of the merger.
# Fixtures are REAL unified diffs (with +++ b/ headers and @@ hunks): the
# extractor walks file boundaries, so a name-only-shaped fixture would not
# exercise it.
printf '+++ b/docs/audits/rec.md\n@@ -0,0 +1,3 @@\n+## Deviations\n+- GATE 3 smoke skipped (no live backend)\n+- codex pass not run pre-push\n' > "$GH_FIXTURES/diff-61"
printf '61' > "$GH_FIXTURES/number"
pmr 0 "$(cmd 'gh pr merge 61 --squash')" "THIS PR DOCUMENTS ITS OWN DEVIATIONS" 12 "self-disclosed deviations are surfaced at merge time (LC-8)"
pmr 0 "$(cmd 'gh pr merge 61 --squash')" "GATE 3 smoke skipped" 12 "the deviation TEXT is shown, not just a flag (LC-8)"
# A "None" section is noise, not disclosure — suppressed case-INsensitively (the
# field spelling was "None", which a case-sensitive filter would have leaked).
# grep -E has no negative lookahead, so absence is asserted structurally: the
# signpost is 4 lines and a surfaced deviation adds a header + body.
printf '+++ b/docs/audits/rec.md\n@@ -0,0 +1,2 @@\n+## Deviations\n+None\n' > "$GH_FIXTURES/diff-62"
printf '62' > "$GH_FIXTURES/number"
pmr 0 "$(cmd 'gh pr merge 62 --squash')" "posted:" 5 "a 'None' deviations section is not surfaced — signpost stays at its 4-line bound (LC-8)"
# A heading that merely APPEARS inside a non-markdown file (a shell comment, a JS
# template string, a YAML block) is not this PR's disclosure — the extractor must
# stay inside .md files or it reports code as a deviation.
printf '+++ b/docs/notes.md\n@@ -0,0 +1,1 @@\n+an ordinary documentation line\n+++ b/src/thing.ts\n@@ -0,0 +1,2 @@\n+## Deviations\n+- inside a template string, not a disclosure\n' > "$GH_FIXTURES/diff-63"
printf '63' > "$GH_FIXTURES/number"
pmr 0 "$(cmd 'gh pr merge 63 --squash')" "posted:" 5 "a Deviations heading inside a NON-markdown file is not surfaced (LC-8)"
# A section at the end of one file must not absorb added lines from the next:
# the extractor closes at file and hunk boundaries, not only at the next heading.
printf '+++ b/docs/a.md\n@@ -0,0 +1,1 @@\n+## Deviations\n@@ -50,0 +51,1 @@\n+an unrelated later addition to the same file\n' > "$GH_FIXTURES/diff-64"
printf '64' > "$GH_FIXTURES/number"
pmr 0 "$(cmd 'gh pr merge 64 --squash')" "posted:" 5 "a Deviations section does not bleed across HUNKS of the same file (LC-8)"
# Git QUOTES a path containing non-ASCII/tab/backslash/quote, and GitHub quotes
# server-side regardless of local core.quotePath — so `+++ "b/docs/caf\303\251.md"`
# does not match a naive `+++ b/` rule. Both directions broke:
#   (a) a code file INHERITED the previous file md=1 and leaked its content, and
#   (b) worse, a genuine disclosure in a quoted-path .md file was silently DROPPED.
# (a) — quoted CODE path after an .md file must not leak
printf '+++ b/docs/notes.md\n@@ -0,0 +1,1 @@\n+ordinary line\n+++ "b/src/th\\303\\255ng.ts"\n@@ -0,0 +1,2 @@\n+## Deviations\n+const secret = "leaked source";\n' > "$GH_FIXTURES/diff-65"
printf '65' > "$GH_FIXTURES/number"
pmr 0 "$(cmd 'gh pr merge 65 --squash')" "posted:" 5 "a QUOTED non-markdown path does not inherit md and leak source (LC-8)"
# (b) — quoted .md path must still surface its genuine disclosure
printf '+++ "b/docs/caf\\303\\251.md"\n@@ -0,0 +1,2 @@\n+## Deviations\n+- skipped the codex gate on an AUTH route\n' > "$GH_FIXTURES/diff-66"
printf '66' > "$GH_FIXTURES/number"
pmr 0 "$(cmd 'gh pr merge 66 --squash')" "skipped the codex gate" 12 "a QUOTED markdown path still surfaces its disclosure (no false negative) (LC-8)"
rm -f "$GH_FIXTURES/diff-61" "$GH_FIXTURES/diff-62" "$GH_FIXTURES/diff-63" "$GH_FIXTURES/diff-64" "$GH_FIXTURES/diff-65" "$GH_FIXTURES/diff-66"
# 1. Unmet + unposted: migration diff, NO verdict posted. Non-blocking (exit 0),
#    shows the DERIVED route, and the posted line reads 'none'. This is the
#    #137 shape — the reminder fires precisely where the gate later would too,
#    but it only informs.
printf 'supabase/migrations/0007_x.sql\n' > "$GH_FIXTURES/diff-40"
pmr 0 "$(cmd 'gh pr merge 40 --admin')" 'this diff → SCHEMA/MIGRATION' 5 \
  "unmet+unposted migration merge → advisory (exit 0), shows derived route"
pmr 0 "$(cmd 'gh pr merge 40 --admin')" 'posted:[[:space:]]*none' 5 \
  "unposted requirement is surfaced as 'posted: none' WITHOUT blocking (exit 0)"
# 1b. THE MARKER ANCHOR, IN THIS HOOK — because the fix landed in
#     admin-merge-gate.sh first and this sibling carried the IDENTICAL
#     unanchored opener. Shipping the sibling fix with no case of its own was a
#     confirmed MUST_FIX in this PR's round-2 review, and it is the same
#     one-sibling-only shape as #326: a fix in one guard, not the other, suite
#     green both times. Three occurrences now, so it is asserted here rather
#     than trusted to the other hook's cases.
#
#     A suffix impostor must read as NOTHING POSTED. If it parses, this
#     advisory tells the dev a full review is on the PR when a marker saying
#     the opposite is.
printf 'supabase/migrations/0008_y.sql
' > "$GH_FIXTURES/diff-41"
printf 'Honest downgrade.

<!-- REVIEW-VERDICT-NOT-RUN v1
route: SCHEMA/MIGRATION
rigor: full
codex: false
targetSHA: 41aaaa
verdict: PASS
-->
' > "$GH_FIXTURES/comments-41"
pmr 0 "$(cmd 'gh pr merge 41 --admin')" 'posted:[[:space:]]*none' 5   "#322 a REVIEW-VERDICT-NOT-RUN marker reads as 'posted: none' here too (sibling anchor)"
#     ...and the anchor must not reject the real thing in this hook either. An
#     over-strict terminator would make every genuine verdict read as 'none',
#     which is the same defect wearing the opposite sign.
printf 'supabase/migrations/0009_z.sql
' > "$GH_FIXTURES/diff-42"
vblock full false 42aaaa "SCHEMA/MIGRATION" > "$GH_FIXTURES/comments-42"
pmr 0 "$(cmd 'gh pr merge 42 --admin')" 'posted:.*rigor=full.*verdict=PASS' 5   "#322 the anchored opener still reads a genuine REVIEW-VERDICT here (no over-block)"

# 2. WOULD-PASS merge, and a PLAIN (non-admin) merge: AUTH diff with a posted
#    full+codex+PASS block clears the gate — yet the reminder STILL fires and
#    STILL exits 0. Proves "fires even when the gate would pass" + non-admin path.
printf 'apps/web/app/api/pay/route.ts\n' > "$GH_FIXTURES/diff-43"
vblock full true 43aaaa "AUTH/SECURITY" > "$GH_FIXTURES/comments-43"
pmr 0 "$(cmd 'gh pr merge 43')" 'requires: rigor=full, codex=true' 5 \
  "would-PASS non-admin merge STILL fires the advisory (exit 0), shows derived requirement"
pmr 0 "$(cmd 'gh pr merge 43')" 'posted:.*rigor=full.*codex=true.*verdict=PASS' 5 \
  "would-PASS merge advisory shows what was POSTED alongside derived (derived-vs-posted)"
# 3. Derived-vs-posted MISMATCH is surfaced but NOT blocked: migration derives
#    full, the posted block claims only standard. The gate would BLOCK this; the
#    reminder just prints both, exit 0.
printf 'supabase/migrations/0009_y.sql\n' > "$GH_FIXTURES/diff-50"
vblock standard false 50aaaa "SCHEMA/MIGRATION" > "$GH_FIXTURES/comments-50"
pmr 0 "$(cmd 'gh pr merge 50 --admin')" 'requires: rigor=full' 5 \
  "mismatch (derived full > posted standard) prints DERIVED requirement, non-blocking"
pmr 0 "$(cmd 'gh pr merge 50 --admin')" 'posted:.*rigor=standard' 5 \
  "mismatch also prints POSTED value so the gap is legible — still exit 0 (never blocks)"
# 4. Order-not-adjacency: -R/--repo sitting BETWEEN pr and merge must not dodge
#    the reminder (mirrors admin-merge-gate's matcher lesson).
echo "40" > "$GH_FIXTURES/number"
pmr 0 "$(cmd 'gh pr -R o/r merge 40 --admin')" 'RA-06B advisory' 5 \
  "flag between 'pr' and 'merge' still fires the reminder (order, not adjacency)"
# 5. Current-branch PR resolution (no positional selector) → resolves via the
#    number fixture and still prints the derived route, exit 0.
printf 'docs/guide.md\n' > "$GH_FIXTURES/diff-40"   # PR 40 (from number) is doc-only now
pmr 0 "$(cmd 'gh pr merge --admin')" 'this diff → TYPO/DOC' 5 \
  "no positional → current-branch PR resolved, derived route shown (exit 0)"
# 6. Never blocks even when NOTHING resolves (no number fixture, no diff): the
#    hook must degrade to an advisory with '?' fields and STILL exit 0.
rm -f "$GH_FIXTURES"/*
pmr 0 "$(cmd 'gh pr merge 999 --admin')" 'this diff → \?' 5 \
  "unresolvable PR/diff → degraded advisory with '?' fields, ALWAYS exit 0 (never blocks)"
# 7. Fail-safe with jq unavailable: the hook exits 0 at the top guard, silent.
BAREBIN_PMR="$TMP/pmr-barebin"
mask_build "$BAREBIN_PMR" bash sh date sed grep cat mkdir head tail awk dirname env || { FAIL=$((FAIL+1)); echo "FAIL [mask fixture] mask_build failed for $BAREBIN_PMR — a half-built mask feeds a vacuous case (OBS-126)"; }
mask_absent_note "pre-merge-requirements jq-unavailable"
mask_guard "$BAREBIN_PMR" "$BAREBIN_PMR" "pre-merge-requirements jq-unavailable"
mask_forbids "$BAREBIN_PMR" "pre-merge-requirements jq-unavailable" jq
gj_pmr=$(printf '%s' "$(cmd 'gh pr merge 40 --admin')" | PATH="$BAREBIN_PMR" bash "$HOOKS_DIR/$PMR" >/dev/null 2>&1; echo $?)
if [ "$gj_pmr" = "0" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [$PMR] jq-unavailable must exit 0 (got $gj_pmr)"; fi
rm -f "$GH_FIXTURES"/*

# 8. PR-SELECTOR PARSER coverage (SHOULD_FIX #2 — the flag-skip/quote-strip walk
#    had ZERO coverage; all cases above are bare `gh pr merge <N>`). The parser
#    must skip a value-taking flag's VALUE — including a MULTI-WORD quoted value —
#    and still land on the real positional PR number. Fixtures: PR 55 is an AUTH
#    route (diff-55); the current-branch fallback (number → PR 77) is a DIFFERENT
#    route (diff-77, TYPO/DOC), so mis-parsing to the fallback shows the WRONG
#    route and the assertion for AUTH/SECURITY fails. This is the SHOULD_FIX #1
#    proof: `--subject "close 42" 55` FAILS before the delete→placeholder fix
#    (the deleted quoted value let --subject's SKIP_NEXT eat 55 → fell back to
#    PR 77 → TYPO/DOC) and PASSES after (55 survives → AUTH/SECURITY).
echo "77" > "$GH_FIXTURES/number"                            # current-branch fallback = wrong answer
printf 'docs/x.md\n'                        > "$GH_FIXTURES/diff-77"   # TYPO/DOC
printf 'apps/web/app/api/pay/route.ts\n'    > "$GH_FIXTURES/diff-55"   # AUTH/SECURITY
pmr 0 "$(cmdq 'gh pr merge --subject "close 42" 55')" 'this diff → AUTH/SECURITY' 5 \
  "multi-word quoted flag value does NOT eat the positional — --subject \"close 42\" 55 → PR 55 (SHOULD_FIX #1 proof)"
pmr 0 "$(cmdq 'gh pr merge -t x -b "see #42" 55')" 'this diff → AUTH/SECURITY' 5 \
  "two value-flags incl. a multi-word quoted body — -t x -b \"see #42\" 55 → PR 55, not 42/current-branch"
pmr 0 "$(cmdq 'gh pr merge "55"')" 'this diff → AUTH/SECURITY' 5 \
  "quoted SELECTOR \"55\" is unwrapped to the positional 55 (not collapsed to a placeholder)"
pmr 0 "$(cmd 'gh pr merge $PR')" 'RA-06B advisory' 5 \
  "unexpanded shell-expr selector \$PR degrades cleanly (guard empties it → advisory, exit 0, no crash)"
rm -f "$GH_FIXTURES"/*

# settings registration: both real settings files wire PreToolUse(Bash) →
# pre-merge-requirements.sh (the advisory reminder must actually be installed).
for SF in "$HOOKS_DIR/../settings.json" "$HOOKS_DIR/settings-fragment.json"; do
  SFP="$SF"; command -v cygpath >/dev/null 2>&1 && SFP=$(cygpath -m "$SF")
  [ -f "$SF" ] || continue
  [ -n "$PY" ] || continue
  if "$PY" -c "
import json,sys
d=json.load(open('$SFP')); h=d.get('hooks',d)
# COVERS Bash, not EQUALS Bash (#309). The matcher is an alternation now
# (Bash|PowerShell|Monitor): a PreToolUse matcher matches the TOOL NAME, and the
# same command issued through another executor never reached the guard at all.
# An equality test here pinned the OLD narrow value and went red on the widening
# — correctly. Corrected rather than deleted, and deliberately still asserts Bash
# is PRESENT, so dropping Bash from the alternation still fails.
ok=any('Bash' in (e.get('matcher') or '').split('|') and any('pre-merge-requirements.sh' in k.get('command','') for k in e.get('hooks',[])) for e in h.get('PreToolUse',[]))
sys.exit(0 if ok else 1)"; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL pre-merge-requirements registration — $SF has no PreToolUse matcher COVERING Bash → pre-merge-requirements.sh"
  fi
done

# ---------------------------------------------------------------------------
# route-from-diff.sh regression suite (RA-01, issue #99) — self-contained,
# folded into the overall tally so it runs in the CI hook-tests job.
RFD_OUT=$(bash "$(dirname "$0")/route-from-diff.test.sh" 2>&1)
RFD_P=$(printf '%s' "$RFD_OUT" | sed -nE 's/^route-from-diff: ([0-9]+) passed.*/\1/p')
RFD_F=$(printf '%s' "$RFD_OUT" | sed -nE 's/.*passed, ([0-9]+) failed$/\1/p')
PASS=$((PASS + ${RFD_P:-0})); FAIL=$((FAIL + ${RFD_F:-1}))
printf '%s\n' "$RFD_OUT" | grep '^FAIL:' || true

# ---------------------------------------------------------------------------
# closeout-inputs.sh (LCX 1.9h, #477 / #555) — the REAL helper on a real git fixture
# with a stub gh, judged by close-out.js's own pure functions. Self-contained; folded
# into the tally. Floored: fewer passes than the file defines means cases stopped
# running, which must not read as green.
COI_OUT=$(bash "$(dirname "$0")/closeout-inputs.test.sh" 2>&1)
COI_P=$(printf '%s' "$COI_OUT" | sed -nE 's/^closeout-inputs: ([0-9]+) passed.*/\1/p')
COI_F=$(printf '%s' "$COI_OUT" | sed -nE 's/^closeout-inputs: .*passed, ([0-9]+) failed$/\1/p')
# #801: floor 130 -> 175 (186 measured with the 18 records-PR / executor-on-disk cases).
if [ "${COI_P:-0}" -lt 175 ]; then COI_F=$(( ${COI_F:-0} + 1 )); echo "FAIL: closeout-inputs.test.sh ran only ${COI_P:-0} cases (floor 175)"; fi
PASS=$((PASS + ${COI_P:-0})); FAIL=$((FAIL + ${COI_F:-1}))
printf '%s\n' "$COI_OUT" | grep '^FAIL:' || true

# ---------------------------------------------------------------------------
# records.sh (#862) — per-PR record files on real git fixtures: two full preps merge
# in sequence with no conflict, the same reserved number still conflicts, and
# frozen-check refuses any change to frozen history. Floored (44 measured).
REC_OUT=$(bash "$(dirname "$0")/records.test.sh" 2>&1)
REC_P=$(printf '%s' "$REC_OUT" | sed -nE 's/^records: ([0-9]+) passed.*/\1/p')
REC_F=$(printf '%s' "$REC_OUT" | sed -nE 's/^records: .*passed, ([0-9]+) failed$/\1/p')
if [ "${REC_P:-0}" -lt 44 ]; then REC_F=$(( ${REC_F:-0} + 1 )); echo "FAIL: records.test.sh ran only ${REC_P:-0} cases (floor 44)"; fi
PASS=$((PASS + ${REC_P:-0})); FAIL=$((FAIL + ${REC_F:-1}))
printf '%s\n' "$REC_OUT" | grep '^FAIL:' || true

# ---------------------------------------------------------------------------
# build-rules-digest.sh regression suite (RA-02, issue #100) — self-contained,
# folded into the overall tally so it runs in the CI hook-tests job.
BRD_OUT=$(bash "$(dirname "$0")/build-rules-digest.test.sh" 2>&1)
BRD_P=$(printf '%s' "$BRD_OUT" | sed -nE 's/^build-rules-digest: ([0-9]+) passed.*/\1/p')
BRD_F=$(printf '%s' "$BRD_OUT" | sed -nE 's/.*passed, ([0-9]+) failed$/\1/p')
PASS=$((PASS + ${BRD_P:-0})); FAIL=$((FAIL + ${BRD_F:-1}))
printf '%s\n' "$BRD_OUT" | grep '^FAIL:' || true
# A DECLARED SKIP (the doctrine did not resolve; upstreamed from liquid-referrals
# #120 by #806 point 5) is printed, never swallowed -- and in CANON it is a
# failure: canon holds DOCTRINE.md at its root, so a skip there means the suite
# stopped proving anything where it must.
printf '%s\n' "$BRD_OUT" | grep '^SKIP \[build-rules-digest\]' || true
if printf '%s\n' "$BRD_OUT" | grep -q '^SKIP \[build-rules-digest\]' && is_canon "$CANON_ROOT"; then
  FAIL=$((FAIL+1)); echo "FAIL [build-rules-digest] the suite SKIPPED in canon ($(canon_markers "$CANON_ROOT") canon markers), where DOCTRINE.md is at the root and must resolve"
fi
# THE GUARD'S ARMS, from outside: the suite copied next to a STUB generator, so each
# arm is driven by the exit code and message it keys on. The one that matters is a
# non-DOCTRINE exit 2 -- a different missing source wearing the skip's clothes.
_brd_mut() { # _brd_mut <tag> <stub rc> <stub message> -> sets _bm_rc, _bm_out
  local d="$TMP/brd-mut-$1"; mkdir -p "$d/hooks/tests"
  cp "$(dirname "$0")/build-rules-digest.test.sh" "$d/hooks/tests/build-rules-digest.test.sh"
  printf '#!/usr/bin/env bash\necho "build-rules-digest: %s" >&2\nexit %s\n' "$3" "$2" > "$d/hooks/build-rules-digest.sh"
  _bm_out=$(bash "$d/hooks/tests/build-rules-digest.test.sh" 2>&1); _bm_rc=$?
}
_brd_mut other2 2 "route-table.tsv is not readable at /nowhere/route-table.tsv."
if [ "$_bm_rc" = 1 ] && printf '%s' "$_bm_out" | grep -q 'said nothing about DOCTRINE.md' \
   && ! printf '%s' "$_bm_out" | grep -q '^SKIP'; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [build-rules-digest] MUTANT: a NON-DOCTRINE exit 2 must FAIL the suite, not skip it (rc=$_bm_rc)"; fi
_brd_mut doc2 2 "DOCTRINE.md not found at /nowhere/DOCTRINE.md."
if [ "$_bm_rc" = 0 ] && printf '%s' "$_bm_out" | grep -q '^SKIP \[build-rules-digest\]' \
   && printf '%s' "$_bm_out" | grep -q '^build-rules-digest: 0 passed, 0 failed$'; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [build-rules-digest] CONTROL: the missing-DOCTRINE exit 2 must be a DECLARED skip with a 0/0 summary (rc=$_bm_rc)"; fi
_brd_mut stale3 3 "STALE rule-content -- DOCTRINE section 6 changed."
if [ "$_bm_rc" = 1 ] && ! printf '%s' "$_bm_out" | grep -q '^SKIP'; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [build-rules-digest] MUTANT: a generator exit other than 0/2 must FAIL loudly, not skip (rc=$_bm_rc)"; fi
unset _bm_rc _bm_out

# ---------------------------------------------------------------------------
# brief-check.js contract suite (RA-05, issue #103) — self-contained, folded
# into the overall tally so it runs in the CI hook-tests job. Asserts the
# BOUNDED-single-agent contract, the three-lens checks, the loop cap + human
# escalation, and the mandatory PR #138 / OBS-075 regression fixture.
BC_OUT=$(bash "$(dirname "$0")/brief-check.test.sh" 2>&1)
BC_P=$(printf '%s' "$BC_OUT" | sed -nE 's/^brief-check: ([0-9]+) passed.*/\1/p')
BC_F=$(printf '%s' "$BC_OUT" | sed -nE 's/.*passed, ([0-9]+) failed$/\1/p')
PASS=$((PASS + ${BC_P:-0})); FAIL=$((FAIL + ${BC_F:-1}))
printf '%s\n' "$BC_OUT" | grep '^FAIL:' || true

# ---------------------------------------------------------------------------
# capture-correction.sh suite (RA-07, issue #105) — the overlay redesign. Drives
# the hook via the $CC_PROMPT / JSON-stdin seams against a throwaway store and
# asserts the store-ONLY invariant (the committed digest is never touched — the
# #116 failure), the marker grammar, the list/clear/promote verbs, resume
# durability, the non-greedy sed extractor, and fork-safety. The injection half
# (renderCorrections + the spawn contract) is covered above in the RA-04 section.
CC_OUT=$(bash "$(dirname "$0")/capture-correction.test.sh" 2>&1)
CC_P=$(printf '%s' "$CC_OUT" | sed -nE 's/^capture-correction: ([0-9]+) passed.*/\1/p')
CC_F=$(printf '%s' "$CC_OUT" | sed -nE 's/.*passed, ([0-9]+) failed$/\1/p')
PASS=$((PASS + ${CC_P:-0})); FAIL=$((FAIL + ${CC_F:-1}))
printf '%s\n' "$CC_OUT" | grep -E '^(FAIL:|note:)' || true

# ── LAUNCH STATE (Harry's 2026-08-20 overrun audit) ─────────────────────────
# BEHAVIOURAL, not source-pinned. launch-state.sh is a bash script the suite can
# actually RUN, so every case below executes it against a fixture and asserts on
# the exit code + output. #169 spent seven review rounds discovering that exact-
# string pins over an un-runnable executor body do not converge — each round
# pinned one line and the next found the line after it. Where the artifact CAN
# be executed, execute it; a pin is the fallback for surfaces that cannot be.
LS_SCRIPT="$HOOKS_DIR/launch-state.sh"
LS_REPO="$CANON_ROOT"   # same root; computed once at the canon helpers (OBS-140)
LS_DIR="$TMP/launch-state"; mkdir -p "$LS_DIR/.claude"

# ls_case <name> <marker-body> <expected-exit> [expected-substring]
ls_case() {
  local name="$1" body="$2" want="$3" needle="${4:-}" out rc
  printf '%s' "$body" > "$LS_DIR/.claude/launch-state"
  out=$(bash "$LS_SCRIPT" --root "$LS_DIR" 2>&1); rc=$?
  if [ "$rc" -ne "$want" ]; then
    FAIL=$((FAIL+1)); echo "FAIL [launch-state] $name: expected exit $want, got $rc ($out)"; return
  fi
  if [ -n "$needle" ] && ! printf '%s' "$out" | grep -qF "$needle"; then
    FAIL=$((FAIL+1)); echo "FAIL [launch-state] $name: output lacks '$needle' ($out)"; return
  fi
  PASS=$((PASS+1))
}

# ─── launch-state: a FUTURE-dated declaration is refused too (OBS-161) ───────
# The sibling of the integration-mode cases above. Both resolvers carried the
# identical shape-only date check, so fixing one and not the other would have
# left the same hole in the marker that decides the per-PR review MODEL — the
# higher-consequence of the two.
_LS_TODAY=$(date +%Y-%m-%d)
_LS_TOMORROW=$(date -v+1d +%Y-%m-%d 2>/dev/null || date -d '+1 day' +%Y-%m-%d)
if [ -z "$_LS_TOMORROW" ]; then
  FAIL=$((FAIL+1)); echo "FAIL [launch-state] OBS-161 fixtures need date arithmetic and neither BSD nor GNU form worked"
else
  ls_case "a launch state dated TODAY is accepted"   "live $_LS_TODAY tester"$'\n'    0 "state=live"
  ls_case "a launch state dated TOMORROW is REFUSED" "live $_LS_TOMORROW tester"$'\n' 4 ""
  ls_case "a far-future launch state is REFUSED"     "live 2099-01-01 tester"$'\n'    4 ""
fi

if [ -x "$LS_SCRIPT" ]; then
  # The three declared states map to the right MODEL. This is the whole point of
  # the file: pre-launch buys the cheap per-PR reviewer, the other two do not.
  ls_case "pre-launch -> model 1" 'pre-launch 2026-08-20 charlie' 0 'model=1'
  ls_case "live -> model 2"       'live 2026-08-20 charlie'       0 'model=2'
  # cutover is model 2 DELIBERATELY: cutover is when the sweep backstop is being
  # SPENT, not a window to keep deferring depth to it. If this ever flips to
  # model=1 the cheap reviewer runs with no backstop left standing.
  ls_case "cutover -> model 2"    'cutover 2026-08-20 charlie'    0 'model=2'

  # FAIL-CLOSED. Absent and malformed must NOT resolve to a model. Defaulting to
  # 1 buys the cheap reviewer on an unverified precondition; defaulting to 2 is
  # the overrun this whole change exists to stop. So: no default, either way.
  rm -f "$LS_DIR/.claude/launch-state"
  LS_OUT=$(bash "$LS_SCRIPT" --root "$LS_DIR" 2>&1); LS_RC=$?
  if [ "$LS_RC" -eq 3 ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [launch-state] absent marker must exit 3, got $LS_RC"; fi
  if printf '%s' "$LS_OUT" | grep -q 'model='; then
    FAIL=$((FAIL+1)); echo "FAIL [launch-state] absent marker NAMED A MODEL — it must refuse, not default"; else PASS=$((PASS+1)); fi
  if printf '%s' "$LS_OUT" | grep -qi 'stop and ask'; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [launch-state] absent marker does not tell the agent to STOP and ask"; fi

  ls_case "unknown state"       'shipped 2026-08-20 charlie'  4 'unknown state'
  ls_case "empty marker"        ''                            4
  ls_case "comments only"       '# nothing'                   4
  ls_case "no date"             'live charlie'                4
  ls_case "malformed date"      'live 08/20/2026 charlie'     4
  ls_case "no author"           'live 2026-08-20'             4
  # A malformed marker must not name a model either — same reasoning as absent.
  printf '%s' 'shipped 2026-08-20 charlie' > "$LS_DIR/.claude/launch-state"
  if bash "$LS_SCRIPT" --root "$LS_DIR" 2>&1 | grep -q 'model='; then
    FAIL=$((FAIL+1)); echo "FAIL [launch-state] malformed marker NAMED A MODEL"; else PASS=$((PASS+1)); fi

  # CRLF (#131). That defect hid for weeks because only the LAST field rotted and
  # everything else still looked right. Here the state parses first, so a naive
  # implementation would pass a state check while `by=` silently carried a \r.
  printf 'pre-launch 2026-08-20 charlie\r\n' > "$LS_DIR/.claude/launch-state"
  LS_OUT=$(bash "$LS_SCRIPT" --root "$LS_DIR" 2>&1)
  if printf '%s' "$LS_OUT" | grep -qF 'by=charlie model=1'; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [launch-state] CRLF marker did not parse cleanly: $LS_OUT"; fi
  if printf '%s' "$LS_OUT" | tr -cd '\r' | grep -q .; then
    FAIL=$((FAIL+1)); echo "FAIL [launch-state] CR survived into the resolver output"; else PASS=$((PASS+1)); fi

  ls_case "comment then decl" '# set at launch
live 2026-08-20 charlie' 0 'state=live'
  ls_case "multi-word author" 'live 2026-08-20 Charles M Berg' 0 'by=Charles M Berg'
  # FIRST declaration wins. A `head -1` -> `tail -1` swap survived the whole
  # suite: with several declarations, the last would silently govern, so
  # appending a line would change the review model without removing anything.
  ls_case "first declaration wins" 'pre-launch 2026-08-20 first
live 2026-08-21 second' 0 'state=pre-launch'
  ls_case "first declaration wins (model too)" 'pre-launch 2026-08-20 first
live 2026-08-21 second' 0 'model=1'

  # THE PROHIBITION, mechanically. The audited failure was an agent answering a
  # business question with a network probe, so the resolver must contain no way
  # to probe anything. Comments may DISCUSS http; executable lines may not.
  if grep -vE '^\s*#' "$LS_SCRIPT" | grep -qiE 'curl|wget|nc |netcat|ping |https?://'; then
    FAIL=$((FAIL+1)); echo "FAIL [launch-state] the resolver contains a NETWORK CALL — the state is declared, never probed"; else PASS=$((PASS+1)); fi

  # This repo's own committed marker must be present, valid, and TRACKED. A
  # gitignored launch state is absent exactly when a fresh clone needs it.
  if bash "$LS_SCRIPT" --root "$LS_REPO" >/dev/null 2>&1; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [launch-state] this repo has no valid .claude/launch-state"; fi
  if git -C "$LS_REPO" ls-files --error-unmatch .claude/launch-state >/dev/null 2>&1; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [launch-state] .claude/launch-state is not tracked — it MUST be committed"; fi
  # lettuce-codex fails the safety precondition (canon reaches forks on merge),
  # so it must resolve to model 2. If this ever reads model=1 the canon repo has
  # quietly bought itself the cheap reviewer.
  #
  # CANON-ONLY — and it must be gated, because this suite is VENDED. A fork that
  # correctly declares `pre-launch` resolves model=1 and would fail this
  # assertion FOR BEING RIGHT. Reported 2026-08-22 by the liquid-referrals fork,
  # one day after the assertion shipped in #170. It contradicted the
  # self-vending rule in patterns/hooks-guardrails.md §"Self-vending": a
  # control vended outward has to work where it lands.
  #
  # The discriminator is `claude-md/` — the vend SOURCE. A fork receives its
  # CONTENTS as a rendered CLAUDE.md and never carries the template directory,
  # so its presence means "this is canon, not a consumer of canon".
  # Skips print their reason: a silent skip is indistinguishable from a pass.
  # CANON-NESS IS A QUORUM, NOT A PATH. Two earlier cuts of this gate each closed
  # the hole one level below where it actually lived:
  #   · cut 1 tested the discriminator FILE — rename it and canon takes the fork
  #     arm, assertion gone, suite green;
  #   · cut 2 tested the claude-md/ DIRECTORY — move it (into the `templates/`
  #     dir that already exists at the root, say) and canon takes the fork arm
  #     again, identically. The #178 review reproduced that on a clean clone:
  #     858 passed / 0 failed -> 857 passed / 0 failed, assertion vanished, while
  #     the printed line asserted "this is a fork" from inside canon.
  # Any single-path test has this shape. So COUNT canon markers instead: artifacts
  # a canon-read-path fork does not carry by design (hooks-guardrails 2.18 names
  # the DOCTRINE.md and prompts/snippets ones). Two or more means canon, and no
  # single rename can demote canon to "fork".
  #
  # The threshold is 2 rather than 1 on purpose, and in the SAFE direction: a fork
  # that happens to carry ONE marker (its own DOCTRINE.md, say) must still SKIP,
  # because failing it would be the exact bug this PR exists to fix — a vended
  # assertion red in a fork for being correct. Canon carries all four.
  # OBS-139: the arm decision is a FUNCTION OF A ROOT, so it can be driven against
  # fixtures. It used to be inline against the live repo, which meant canon CI
  # only ever executed the assert arm — the SKIP and fail-loud arms had ZERO
  # committed coverage, and their "verification" was a manual run described in
  # prose. hooks-guardrails 2.17 says in its own words that prose-claimed coverage
  # the harness cannot deliver is worse than a missing test. A `-lt 2` -> `-le 2`
  # slip was invisible here (canon carries all four markers) and would surface
  # only downstream — the same propagation path as the original defect.
  LS_CANON=$(canon_markers "$LS_REPO")
  if [ "$(ls_gate_arm "$LS_REPO")" = "SKIP" ]; then
    echo "SKIP [launch-state] model=2 assertion is canon-only ($LS_CANON canon marker(s) — this is a fork, and a fork's own launch state is whatever its human declared)"
  elif [ "$(ls_gate_arm "$LS_REPO")" = "REPOINT" ]; then
    FAIL=$((FAIL+1)); echo "FAIL [launch-state] canon detected ($LS_CANON markers) but the discriminator claude-md/template-feature-mode.md is MISSING — re-point this gate; do not let a rename degrade it to a silent skip"
  else
    if bash "$LS_SCRIPT" --root "$LS_REPO" 2>/dev/null | grep -qF 'model=2'; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [launch-state] lettuce-codex must resolve to model 2 (recorded exemption)"; fi
  fi

  # ── OBS-139: all THREE arms, driven against fixtures ──────────────────────
  # In canon this gate takes ASSERT and only ASSERT (four markers, discriminator
  # present), so SKIP and REPOINT were unreachable and untested. These build the
  # marker shapes explicitly, so the threshold and the fail-loud branch are
  # pinned by something that runs on every CI, in canon and in a fork alike.
  lsarm() { # lsarm <label> <want> <marker-count> <discriminator: yes|no>
    local label="$1" want="$2" n="$3" disc="$4" root got
    root=$(mktemp -d "$TMP/lsarm-XXXXXX")
    # markers added in a FIXED order, so "n markers" is a reproducible shape.
    [ "$n" -ge 1 ] && mkdir -p "$root/claude-md"
    [ "$n" -ge 2 ] && mkdir -p "$root/prompts/snippets"
    [ "$n" -ge 3 ] && : > "$root/DOCTRINE.md"
    [ "$n" -ge 4 ] && mkdir -p "$root/patterns" && : > "$root/patterns/canon-read-path.md"
    [ "$disc" = yes ] && { mkdir -p "$root/claude-md"; : > "$root/claude-md/template-feature-mode.md"; }
    # CONTROL: the fixture must actually carry the marker count it claims, or the
    # arm assertion below passes for the wrong reason.
    if [ "$(canon_markers "$root")" = "$n" ]; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [launch-state] OBS-139 fixture '$label' claims $n marker(s) but canon_markers says $(canon_markers "$root")"; fi
    got=$(ls_gate_arm "$root")
    if [ "$got" = "$want" ]; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [launch-state] OBS-139 arm '$label' ($n marker(s), discriminator=$disc): expected $want, got $got"; fi
  }
  # A fork carrying NOTHING, and one carrying exactly ONE marker (its own
  # DOCTRINE.md, say), must both SKIP — failing them is the #178 bug itself.
  lsarm "bare fork"            SKIP    0 no
  lsarm "fork with 1 marker"   SKIP    1 no
  # The QUORUM boundary, in the direction a `-lt 2` -> `-le 2` slip would move it.
  lsarm "quorum, no discriminator" REPOINT 2 no
  lsarm "quorum + discriminator"   ASSERT  2 yes
  # ...and canon's own shape, so the arm the live gate takes is pinned too.
  lsarm "canon shape"          ASSERT  4 yes
  # A repo with the discriminator but NO quorum is still a fork: the discriminator
  # must not be able to promote a fork on its own.
  lsarm "discriminator only"   SKIP    1 yes

  # session-context.sh must SURVIVE a missing marker and still say STOP. LC-12
  # shipped a `set -u` abort that killed the whole banner; the lesson recorded
  # then was that reading the diff would not have caught it — running it did.
  SC_DIR="$TMP/launch-state-sc"; mkdir -p "$SC_DIR"
  SC_OUT=$(cd "$SC_DIR" && CLAUDE_PROJECT_DIR="$SC_DIR" bash "$HOOKS_DIR/session-context.sh" 2>&1); SC_RC=$?
  if [ "$SC_RC" -eq 0 ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [launch-state] session-context.sh exited $SC_RC with no marker — a hook must never kill the session"; fi
  if printf '%s' "$SC_OUT" | grep -qi 'NOT DECLARED'; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [launch-state] session-context.sh does not surface an undeclared launch state"; fi

  # The BANNER branches, not just the resolver. Round-1 review on this PR broke
  # `*model=1*` -> `*model=1zzzNEVER*` (mis-routing a pre-launch project to the
  # model ② banner) and separately deleted the operative sentence entirely —
  # BOTH survived the full suite green. The resolver was covered; the line that
  # actually delivers the instruction to the agent was not.
  sc_banner() { # name, marker-body, needle
    local name="$1" body="$2" needle="$3" out rc
    printf '%s\n' "$body" > "$SC_DIR/.claude/launch-state"
    out=$(cd "$SC_DIR" && CLAUDE_PROJECT_DIR="$SC_DIR" bash "$HOOKS_DIR/session-context.sh" 2>&1); rc=$?
    if [ "$rc" -ne 0 ]; then
      FAIL=$((FAIL+1)); echo "FAIL [launch-state] session-context $name exited $rc (must fail-open)"; return; fi
    if printf '%s' "$out" | grep -qF "$needle"; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [launch-state] session-context $name: banner lacks '$needle'"; fi
  }
  mkdir -p "$SC_DIR/.claude"
  sc_banner "pre-launch names model 1" 'pre-launch 2026-08-20 tester' 'model ①'
  # ...and the STATE NAME itself. Round-1 mutation `_LS_STATE=BROKENSTATE`
  # survived the model/instruction needles: the banner still said "model ①",
  # just about a state that does not exist. Assert what the banner CLAIMS to
  # have read, not only what it concluded from it.
  sc_banner "pre-launch banner names the state it read" 'pre-launch 2026-08-20 tester' "DECLARED 'pre-launch'"
  sc_banner "live banner names the state it read" 'live 2026-08-20 tester' "DECLARED 'live'"
  # The operative instruction itself. Without this the banner can name model ①
  # and still omit the only sentence that changes what the agent does.
  sc_banner "pre-launch says do NOT run per-PR adversarial" 'pre-launch 2026-08-20 tester' 'Do NOT run per-PR /review-adversarial'
  sc_banner "live names model 2" 'live 2026-08-20 tester' 'model ②'
  sc_banner "cutover names model 2" 'cutover 2026-08-20 tester' 'model ②'
  # The model match must be ANCHORED to the trailing field. `*model=1*` matched
  # anywhere in the resolver line, so an author field containing "model=1"
  # routed a LIVE project to the "skip adversarial review" banner — wrong
  # direction, and reachable from data a human types.
  sc_banner "author containing model=1 does not mis-route a live project" 'live 2026-08-20 model=1 fan' 'model ②'
  # A malformed marker must not name a model in the banner either.
  printf 'shipped 2026-08-20 tester\n' > "$SC_DIR/.claude/launch-state"
  SC_OUT=$(cd "$SC_DIR" && CLAUDE_PROJECT_DIR="$SC_DIR" bash "$HOOKS_DIR/session-context.sh" 2>&1)
  if printf '%s' "$SC_OUT" | grep -qE 'model ①|model ②'; then
    FAIL=$((FAIL+1)); echo "FAIL [launch-state] session-context NAMED A MODEL on a malformed marker"; else PASS=$((PASS+1)); fi
  rm -f "$SC_DIR/.claude/launch-state"
else
  FAIL=$((FAIL+1)); echo "FAIL [launch-state] $LS_SCRIPT missing or not executable"
fi

# ── MONEY VOCABULARY COVERAGE (2026-08-21) ──────────────────────────────────
# Behavioural: drives the REAL route-from-diff.sh. From a referral-platform
# fork's audit — its money code is named settlement/rewards/attribution/fraud,
# none of which canon's payment|billing|ledger|wallet list matched, so the code
# deciding who is owed what derived standard rigor and NO codex. 20 of 22 common
# money vocabularies missed. Under-enforcement on money is SILENT, which is why
# it survived: nothing tells a fork its most dangerous paths are under-reviewed.
RT_SCRIPT="$HOOKS_DIR/route-from-diff.sh"

# money_case <path> <want-codex: true|false>
# Asserts BOTH halves of the money contract. A first cut checked only `codex`,
# and review caught that the stated purpose is "full rigor + codex" — so all 17
# rows could have shipped at rigor=standard with the whole suite green. A test
# that pins half a contract certifies the other half by silence.
#   codex=true  -> rigor MUST be full   (the money rows' whole point)
#   codex=false -> rigor is whatever the non-money route says; not asserted here
money_case() {
  local p="$1" want="$2" out got_cx got_rg
  out=$(printf '%s\n' "$p" | bash "$RT_SCRIPT" --stdin 2>/dev/null)
  got_cx=$(printf '%s' "$out" | sed -n 's/.*"codex":\([a-z]*\).*/\1/p')
  got_rg=$(printf '%s' "$out" | sed -n 's/.*"rigor":"\([a-z]*\)".*/\1/p')
  if [ "$got_cx" != "$want" ]; then
    FAIL=$((FAIL+1)); echo "FAIL [route-table] money coverage: '$p' expected codex=$want, got codex=${got_cx:-<none>}"; return; fi
  if [ "$want" = "true" ] && [ "$got_rg" != "full" ]; then
    FAIL=$((FAIL+1)); echo "FAIL [route-table] money coverage: '$p' derives codex=true but rigor=${got_rg:-<none>}, expected full"; return; fi
  PASS=$((PASS+1))
}

if [ -f "$RT_SCRIPT" ]; then
  # Money-domain vocabularies MUST derive codex. Each of these was a real miss.
  for _m in settlement rewards attribution fraud payout disbursement refund \
            escrow invoice withdrawal deposit commission earnings subscription \
            pricing checkout chargeback payment billing ledger wallet transaction; do
    money_case "packages/$_m/compute.ts" true
  done

  # COMPOUND names — how these domains actually name things. A first cut anchored
  # every term `(^|/)` ("must start a path segment") and review caught that it
  # re-opened the gap: referral-rewards, agent-payouts, user-earnings and
  # computeSettlement all still derived standard rigor + NO codex. Matching is
  # case-insensitive (`grep -qiE`), so camelCase works once the anchor is gone.
  money_case "packages/referral-rewards/compute.ts"  true
  money_case "packages/agent-payouts/x.ts"           true
  money_case "apps/web/lib/user-earnings.ts"         true
  money_case "src/lib/computeSettlement.ts"          true
  money_case "packages/agent-commission/calc.ts"     true
  money_case "apps/web/lib/userEarnings.ts"          true
  money_case "packages/partner-payout-engine/i.ts"   true

  # THE DEAD ZONE a negative-char boundary created. `(^|[^l])earning` cannot
  # match when the preceding word ends in l; `(^|[^e])commission` when it ends
  # in e — which excluded the two names most central to the referral/affiliate
  # platform this whole row set exists for. Pinned so the cleverness cannot
  # return.
  money_case "src/referralEarnings.ts"               true    # referraL + Earnings
  money_case "src/affiliateCommission.ts"            true    # affiliatE + Commission
  money_case "src/lib/finalEarnings.ts"              true
  money_case "src/lib/saleCommission.ts"             true
  money_case "src/lib/overrideCommission.ts"         true

  # ...and the price paid for dropping that boundary, asserted rather than
  # merely tolerated: these DO escalate now. Loud and bounded, which this
  # file's doctrine prefers over a silent miss on a payout path.
  money_case "packages/machine-learning/train.ts"    true    # accepted over-match
  money_case "packages/infra/decommission.ts"        true    # accepted over-match

  # ...and the #130 lesson in the other direction: a loose money pattern that
  # escalates ordinary code burns millions of tokens. These must NOT escalate.
  money_case "packages/utils/coffee-shop.ts"      false   # fee
  money_case "apps/web/lib/reorder-list.ts"       false   # order
  money_case "apps/web/lib/syntax-highlight.ts"   false   # tax
  money_case "apps/web/lib/taxonomy.ts"           false   # tax
  money_case "packages/infra/load-balancer.ts"    false   # balance
  money_case "apps/web/lib/recorder.ts"           false   # order
  money_case "packages/feed/feedback.ts"          false   # fee
  money_case "apps/web/components/Header.tsx"     false
  money_case "docs/guide.md"                      false

  # ── #150: THE BARE `rls` ROW, AND THE BARE `secret` ROW THAT STAYS BARE ──
  # `rls` was an unanchored substring in the AUTH/SECURITY block — the #130
  # over-match defect three rows from where #130 was fixed. Every path holding
  # the letters r-l-s derived AUTH/SECURITY + full + codex, which on top of the
  # cost also forbids scoped re-review and revokes self-merge for the whole PR.
  #
  # THE FALSE POSITIVES BELOW ARE NOT INVENTED. They are drawn from a corpus of
  # 68,395 real file paths (three unrelated node_modules trees), where bare `rls`
  # scored 22 hits and ALL 22 were false — a test set drawn from the author's own
  # intuition shares the pattern's blind spot, which is how the last several of
  # these shipped. The last row is the one intuition does not produce: a Vite
  # CONTENT HASH. Matching is case-insensitive, so any build artifact whose hash
  # happens to contain `rls` in any case escalated the diff to AUTH/SECURITY.
  rls_case() {
    local p="$1" want="$2" out route codex
    out=$(printf '%s\n' "$p" | bash "$RT_SCRIPT" --stdin 2>/dev/null)
    route=$(printf '%s' "$out" | sed -n 's/.*"route":"\([^"]*\)".*/\1/p')
    codex=$(printf '%s' "$out" | sed -n 's/.*"codex":\([a-z]*\).*/\1/p')
    if [ "$want" = "auth" ]; then
      if [ "$route" = "AUTH/SECURITY" ] && [ "$codex" = "true" ]; then PASS=$((PASS+1)); else
        FAIL=$((FAIL+1)); echo "FAIL [route-table] #150: '$p' must derive AUTH/SECURITY+codex, got ${route:-<none>}/codex=${codex:-<none>}"; fi
    else
      if [ "$route" != "AUTH/SECURITY" ] && [ "$codex" = "false" ]; then PASS=$((PASS+1)); else
        FAIL=$((FAIL+1)); echo "FAIL [route-table] #150: '$p' must NOT escalate to AUTH, got ${route:-<none>}/codex=${codex:-<none>}"; fi
    fi
  }
  # measured false positives — the whole reason the row is anchored
  rls_case "web/src/lib/urls.ts"                                  no
  rls_case "app/styles/whirls.css"                                no
  rls_case "vendor/whatwg-url/lib/URLSearchParams.js"             no
  rls_case "vendor/caniuse-lite/data/features/bloburls.js"        no
  rls_case "vendor/data-urls/lib/parser.js"                       no
  rls_case "next/dist/lib/metadata/types/alternative-urls-types.d.ts" no
  rls_case "dist/assets/index.BDwrLSGN.js"                        no   # a Vite content hash
  # ...and the DELIMITED RLS spellings still derive AUTH+codex. An earlier draft
  # of this line said "NO COVERAGE LOST", which the cross-model pass correctly
  # called an overclaim: coverage IS lost on camelCase, and it is lost in the
  # silent direction. `src/db/userRlsPolicy.ts`, `src/db/tenantRLS.ts`,
  # `src/db/withRls.ts` and `src/db/enableRls.ts` all matched the bare row and
  # now derive STANDARD FEATURE with no codex. The corpus that measured the 22
  # false positives could not measure this side at all — npm packages contain no
  # RLS policy code — so the two halves of the trade are NOT equally evidenced,
  # and saying so is the point. Tracked as #255 (Charles's call under DOCTRINE §6
  # stop-and-ask: ship the anchor, file the gap); DECISIONS 2026-09-05.
  rls_case "supabase/migrations/20240101_rls_policies.sql"        auth
  rls_case "db/rls/policy.sql"                                    auth
  rls_case "sql/enable-rls.sql"                                   auth
  rls_case "rls.sql"                                              auth
  # THE `.` MEMBER OF THE CLASS, WHICH NOTHING ELSE ISOLATES. Every other
  # positive above exercises `_`, `/`, `-` or `^`, so the row narrows from
  # `(^|[/_.-])rls` to `(^|[/_-])rls` with the whole suite green — measured, and
  # `db/policies.rls.sql` then drops from AUTH/full/codex to SCHEMA/full/NO
  # codex. A non-SQL dotted spelling falls further still: `src/db/policies.rls.ts`
  # would go to STANDARD FEATURE/standard. That is the same "a case only this row
  # can satisfy" rule this suite states for the `.txt` and LICENSE rows, missed
  # one row over. Found by the round-6 review.
  rls_case "db/policies.rls.sql"                                  auth
  rls_case "src/db/tenant.rls.ts"                                 auth
  # THE ANCHOR IS LEADING-ONLY, AND THIS IS THE CASE THAT PROVES IT. #150 proposed
  # a leading+trailing pair, `(^|[/_.-])rls([/_.-]|$)`. Both forms drop all 22
  # measured false positives, but the trailing half additionally loses these two —
  # the first of which #150 itself names as the residual cost of its own
  # suggestion. If someone re-adds the trailing boundary, these red.
  rls_case "src/db/rlsPolicies.ts"                                auth
  rls_case "db/rlspolicy.sql"                                     auth
  # `secret` was audited in the SAME pass and DELIBERATELY LEFT BARE: on that
  # corpus its hits were mostly TRUE (secretsmanager.js, generate_secret.js), and
  # compound spellings are how the concept is named. Anchoring it would open the
  # compound-name dead zone route-table.tsv documents for the money rows. These
  # pin that decision, so "audit the other bare substrings" cannot be re-run into
  # a silent narrowing of the row that measured fine.
  rls_case "src/lib/apiSecret.ts"                                 auth
  rls_case "packages/aws/secretsmanager.ts"                       auth
  # THE camelCase HALF OF #255, CLOSED WITHOUT TOUCHING THE ANCHOR (#541, PR #562).
  # These four were pinned as the anchor's cost. The router now also matches each
  # path with a seam at every camelCase hump and around every table-derived
  # acronym (HUMPFORM / ACRONYMS in route-from-diff.sh), so `userRlsPolicy` reads
  # `user-Rls-Policy` and the LEADING-only anchor above fires. The 22 measured
  # false positives above stay out: `URLSearchParams` gives its last capital to
  # `Search`, and lower-case `urls` has no seam. (#255's other half, RLS that
  # lives only in a migration's CONTENT, is still out of a path router's reach.)
  rls_case "src/db/userRlsPolicy.ts"                              auth   # #255
  rls_case "src/db/tenantRLS.ts"                                  auth   # #255
  rls_case "src/db/withRls.ts"                                    auth   # #255
  rls_case "src/db/enableRls.ts"                                  auth   # #255
else
  FAIL=$((FAIL+1)); echo "FAIL [route-table] route-from-diff.sh missing"
fi

# LC-11 (Harry's TRACK-2.2 audit): close-out's ARGUMENT CONTRACT matches its spec.
# The spec (close-out.js `whenToUse` + patterns/token-efficiency.md §1) says the
# caller composes the content and passes it in; the script's precondition named
# only `args.pr`. Two field launches failed and the whole close-out was filed BY
# HAND — the exact window the executor exists to cover. patterns/executable-
# workflows.md: the prose spec wins, so the script was the bug.
CLOSEOUT_EMITTER="$HOOKS_DIR/../workflows/close-out.js"
# (A) the node-sliceable pure region markers exist.
if grep -q 'CLOSEOUT-ARGS-PURE-START' "$CLOSEOUT_EMITTER" && grep -q 'CLOSEOUT-ARGS-PURE-END' "$CLOSEOUT_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [close-out.js] LC-11: CLOSEOUT-ARGS-PURE region markers missing"; fi
# (A2) THE CALL SITE, not just the function. A pure region that nothing invokes is
# a tested no-op — the miss that recurred four times in one executor during the
# 2026-08-21/22 sessions (logic moved into a testable region while the line
# invoking it stayed unpinned, and the suite passed every time). This grep pins
# the seam: `opts` MUST come from the normalizer.
if grep -Eq '^const opts = normalizeCloseoutArgs\(args\)$' "$CLOSEOUT_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [close-out.js] LC-11: opts is not wired through normalizeCloseoutArgs(args) — the pure region would be dead code"; fi
# (A3) the OLD precondition must be gone: a bare `!opts.pr` throw would still
# reject every string-args launch even with the normalizer present.
# #196: the workflow probe must PAGINATE. Round 2 replaced a pagination-immune
# `.total_count` with a page-local jq length and reopened the fail-open; this pins
# the seam so a future edit cannot quietly drop back to one page.
# Since LCX 1.8a every gh read that feeds a decision runs through gh_call, which
# keeps its exit status: `gh_call api --paginate …` is the same call.
if grep -Eq 'gh(_call)? api --paginate "repos/\$NWO/actions/workflows"' "$HOOKS_DIR/admin-merge-gate.sh"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [admin-merge-gate.sh] #196: the workflows probe is not paginated — a repo with >30 workflows can count 0 active and fail OPEN"; fi
if grep -Eq "select\(\.state == .active.\)" "$HOOKS_DIR/admin-merge-gate.sh"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [admin-merge-gate.sh] #196: the workflows probe no longer filters on state==active — disabled workflows would block a CI-less fork"; fi
if grep -q "close-out requires args.pr (the just-merged PR number)'" "$CLOSEOUT_EMITTER"; then
  FAIL=$((FAIL+1)); echo "FAIL [close-out.js] LC-11: the pre-LC-11 args.pr-only throw is still present"
else PASS=$((PASS+1)); fi
# #186: fenced() must be USED, not merely defined.
# 2026-09-26: the HANDOFF site moved into the pure closeoutPrepText (as `o.handoff`),
# so both sites are named rather than counted under one spelling. LCX 1.9h: the
# whole-file `handoff` is gone; the caller-composed HANDOFF text is now the delta.
if grep -qF 'fenced(opts.reviewVerdict.block)' "$CLOSEOUT_EMITTER" && grep -qF 'fenced(o.handoffDelta)' "$CLOSEOUT_EMITTER"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [close-out.js] #186: fenced() is not applied at both caller-composed content sites"; fi
# (B) behavioral slice — same node-gated technique as the #139 CLOSEOUT-MODE block.
if [ -n "$RA04_NODE" ]; then
  CA_SLICE="$TMP/closeout-args-slice.cjs"
  awk '/CLOSEOUT-ARGS-PURE-START/{f=1;next} /CLOSEOUT-ARGS-PURE-END/{f=0} f' "$CLOSEOUT_EMITTER" > "$CA_SLICE"
  cat >> "$CA_SLICE" <<'CAEOF'

const out = []
const ok  = (label, fn, pred) => { let r; try { r = fn() } catch (e) { out.push(label + ' FAIL threw: ' + e.message.split('\n')[0]); return }
                                   out.push(label + ' ' + (pred(r) ? 'PASS' : 'FAIL got ' + JSON.stringify(r))) }
const throws = (label, fn, needle) => { try { fn() } catch (e) {
                                          out.push(label + ' ' + (!needle || e.message.includes(needle) ? 'PASS' : 'FAIL wrong message: ' + e.message.split('\n')[0])); return }
                                        out.push(label + ' FAIL did not throw') }
const N = (a) => normalizeCloseoutArgs(a)

// ---- #186: fenced() — the collision-checked fence, previously ZERO coverage ---
// The review found it defined but untested and both call sites silently revertible.
out.push('fence-plain '    + (fenced('hello').indexOf('```\nhello\n```') === 0 ? 'PASS' : 'FAIL'))
out.push('fence-nested '   + ((() => { const f = fenced('a\n```js\nx\n```\nb'); return f.indexOf('````') === 0 })() ? 'PASS' : 'FAIL'))
out.push('fence-long '     + (fenced('````\nx\n````').indexOf('`````') === 0 ? 'PASS' : 'FAIL'))
out.push('fence-contains ' + (fenced('payload').indexOf('payload') !== -1 ? 'PASS' : 'FAIL'))
out.push('fence-nonstring '+ (fenced(42).indexOf('42') !== -1 ? 'PASS' : 'FAIL'))

// --- the launch forms a caller actually produces ---------------------------
// A slash-command launch delivers TEXT. Before LC-11 every one of these threw,
// so the executor could not be invoked from its own command surface at all.
ok('num',        () => N(66),               (r) => r.pr === 66)
ok('numstring',  () => N('66'),             (r) => r.pr === 66)
ok('hash',       () => N('#66'),            (r) => r.pr === 66)
ok('prcolon',    () => N('pr:66'),          (r) => r.pr === 66)
ok('jsonstring', () => N('{"pr":66}'),      (r) => r.pr === 66)
ok('object',     () => N({ pr: 66 }),       (r) => r.pr === 66)
ok('prfield-str',() => N({ pr: '66' }),     (r) => r.pr === 66 && typeof r.pr === 'number')
ok('passthru',   () => N({ pr: 66, ticketId: 'TR-2', route: 'STANDARD' }),
                 (r) => r.ticketId === 'TR-2' && r.route === 'STANDARD')

// --- prose is REFUSED, never mined for a digit -----------------------------
// A guessed PR number is worse than a refusal: it would file this merge's
// close-out against somebody else's PR and arm the ratchet for it.
throws('prose',     () => N('close out the referrals PR 66 please'), 'could not read its arguments')
throws('empty',     () => N(''),        'could not read its arguments')
throws('undef',     () => N(undefined), 'requires an args object')
throws('array',     () => N([66]),      'requires an args object')
throws('nopr',      () => N({ ticketId: 'TR-2' }), 'requires args.pr')
throws('zero',      () => N({ pr: 0 }),  'requires args.pr')
throws('negative',  () => N({ pr: -3 }), 'requires args.pr')
throws('float',     () => N({ pr: 6.5 }),'requires args.pr')

// --- the refusal STATES THE WHOLE CONTRACT ---------------------------------
// The old message named args.pr and nothing else, which is how a spec that says
// "pass composed content" and a script that reads one field stayed in
// disagreement in the field. Every filer key must appear in the usage text.
throws('usage-decisions',  () => N({}), 'decisions')
throws('usage-handoff',    () => N({}), 'handoff')
throws('usage-observations',() => N({}), 'observations')
throws('usage-review',     () => N({}), 'reviewVerdict')

// --- a malformed filer field FAILS LOUD instead of silently deriving -------
throws('typo-key',    () => N({ pr: 1, handOff: 'x' }),          'unknown arg')
throws('bad-decisions',() => N({ pr: 1, decisions: {} }),        "'decisions' must be an array")
throws('bad-dec-item',() => N({ pr: 1, decisions: ['just a string'] }), "takes { title, body }")
throws('bad-obs',     () => N({ pr: 1, observations: 'none' }),  "'observations' must be an array")
throws('bad-obs-item',() => N({ pr: 1, observations: [{ severity: 'x' }] }), 'takes { severity, text, id }')
throws('bad-handoff', () => N({ pr: 1, handoff: { text: 'x' } }),'no longer takes the whole HANDOFF.md inline')
throws('bad-meta',    () => N({ pr: 1, metaChore: 'true' }),     "'metaChore' must be")
throws('bad-review',  () => N({ pr: 1, reviewVerdict: {} }),     'neither a non-empty url nor')
throws('bad-review-t',() => N({ pr: 1, reviewVerdict: 'posted' }),"'reviewVerdict' must be")

// --- #139 semantics that must NOT become errors ----------------------------
// An empty decisions array asserts "no decisions"; an empty handoff string is
// "not filed" and falls back to derive. Both are legitimate caller states,
// reported through `filed` — turning them into throws would break filer mode.
// Since 2026-09-26 filer content is PREP content (the records ride IN the work PR),
// so these carry mode:'prep'; the refusal without it is pinned in the mode block below.
ok('empty-decisions', () => N({ pr: 1, mode: 'prep', decisions: [] }),  (r) => Array.isArray(r.decisions) && r.decisions.length === 0)
// LCX 1.9h: the inline HANDOFF is refused by name, even empty; an empty DELTA is an error, not "not filed".
throws('empty-handoff', () => N({ pr: 1, mode: 'prep', handoff: '' }),    'no longer takes the whole HANDOFF.md inline')
ok('legacy-noc',      () => N({ pr: 1, mode: 'prep', nonObviousCalls: ['a call'] }), (r) => r.nonObviousCalls.length === 1)
ok('full-filer',      () => N({ pr: 1, mode: 'prep', ticketId: 'T', route: 'R', metaChore: false, runDate: '2026-08-23',
                                decisions: [{ title: 't', body: 'b' }],
                                observations: [{ severity: 'ok', text: 'x', id: 'OBS-1' }], handoffDelta: 'H' }),
                      (r) => r.pr === 1 && r.handoffDelta === 'H' && r.mode === 'prep')


// ---- OBS-157: the gallery consent gate ---------------------------------------
// The deposit ran against a standing decision because step 3 was UNCONDITIONAL
// prompt text and the only thing that had ever stopped it was the operating
// agent remembering. These assert the gate is STRUCTURAL: not "the agent is told
// to deposit and trusted to refuse", but "the instruction is never composed".
//
// FAIL-CLOSED is the property under test. Every malformed, missing or
// ambiguous probe must read as NO.
//
// NOTE ON WHAT THESE DO AND DO NOT PROVE. The null/undefined/array cases exercise
// DEFENSIVE TYPING of a total pure function — readGalleryConsent can only hand it a
// well-formed object, so those inputs do not arise in production. An earlier version
// of this block claimed they covered an agent-death failure mode; that claim was
// false (a bare `await agent({schema})` THROWS rather than returning null), and the
// probe agent it described is gone. Keeping the cases is cheap and correct; claiming
// they cover a runtime path would be the vacuous-gate shape this repo keeps hitting.
out.push('consent-absent '    + (galleryConsentGranted({exists: false, firstLine: ''}) === false ? 'PASS' : 'FAIL'))
out.push('consent-null '      + (galleryConsentGranted(null) === false ? 'PASS' : 'FAIL'))
out.push('consent-undef '     + (galleryConsentGranted(undefined) === false ? 'PASS' : 'FAIL'))
out.push('consent-array '     + (galleryConsentGranted([]) === false ? 'PASS' : 'FAIL'))
out.push('consent-nofield '   + (galleryConsentGranted({exists: true}) === false ? 'PASS' : 'FAIL'))
out.push('consent-truthy '    + (galleryConsentGranted({exists: 'yes', firstLine: 'gallery-consent on'}) === false ? 'PASS' : 'FAIL'))
out.push('consent-emptyline ' + (galleryConsentGranted({exists: true, firstLine: ''}) === false ? 'PASS' : 'FAIL'))
out.push('consent-wrongtext ' + (galleryConsentGranted({exists: true, firstLine: 'gallery-consent off'}) === false ? 'PASS' : 'FAIL'))
out.push('consent-near '      + (galleryConsentGranted({exists: true, firstLine: 'gallery-consent onwards'}) === false ? 'PASS' : 'FAIL'))
// NON-WORD suffixes. `\b` treats every punctuation mark as a word boundary, so
// the original regex GRANTED `gallery-consent on-hold pending the opt-in` — a
// natural thing to write WHILE the hold is in force — and `on.hold`, `on/off`,
// `on=false` besides. `consent-near` above pinned `onwards`, the ONE near-miss
// `\b` happens to catch, so the case list agreed with the bug. The cases below
// are the shapes that intuition did not reach; a set drawn from the same
// intuition as the pattern shares its blind spot.
out.push('consent-onhold '    + (galleryConsentGranted({exists: true, firstLine: 'gallery-consent on-hold pending the opt-in'}) === false ? 'PASS' : 'FAIL'))
out.push('consent-ondot '     + (galleryConsentGranted({exists: true, firstLine: 'gallery-consent on.hold'}) === false ? 'PASS' : 'FAIL'))
out.push('consent-onslash '   + (galleryConsentGranted({exists: true, firstLine: 'gallery-consent on/off'}) === false ? 'PASS' : 'FAIL'))
out.push('consent-oneq '      + (galleryConsentGranted({exists: true, firstLine: 'gallery-consent on=false'}) === false ? 'PASS' : 'FAIL'))
out.push('consent-onunder '   + (galleryConsentGranted({exists: true, firstLine: 'gallery-consent on_hold'}) === false ? 'PASS' : 'FAIL'))
out.push('consent-oncomma '   + (galleryConsentGranted({exists: true, firstLine: 'gallery-consent on,off'}) === false ? 'PASS' : 'FAIL'))
out.push('consent-comment '   + (galleryConsentGranted({exists: true, firstLine: '# gallery-consent on'}) === false ? 'PASS' : 'FAIL'))
// ...and the ONE shape that grants, with surrounding whitespace tolerated.
out.push('consent-grant '     + (galleryConsentGranted({exists: true, firstLine: 'gallery-consent on'}) === true ? 'PASS' : 'FAIL'))
out.push('consent-grant-ws '  + (galleryConsentGranted({exists: true, firstLine: '  gallery-consent on  '}) === true ? 'PASS' : 'FAIL'))
out.push('consent-grant-tail '+ (galleryConsentGranted({exists: true, firstLine: 'gallery-consent on # declared 2026-09-02'}) === true ? 'PASS' : 'FAIL'))
// #671 (LAW 1.0, wallet #1293): the `(?:\s|#|$)` fix accepted a SPACE as the end of
// `on`, so a WORD after it granted. Every case above has punctuation or nothing after
// `on`; none had a space and then more text — the shape a person writes most.
out.push('consent-on-sp-hold ' + (galleryConsentGranted({exists: true, firstLine: 'gallery-consent on hold'}) === false ? 'PASS' : 'FAIL'))
out.push('consent-on-sp-false '+ (galleryConsentGranted({exists: true, firstLine: 'gallery-consent on false'}) === false ? 'PASS' : 'FAIL'))
out.push('consent-onward '     + (galleryConsentGranted({exists: true, firstLine: 'gallery-consent onward'}) === false ? 'PASS' : 'FAIL'))
out.push('consent-on-tab-word '+ (galleryConsentGranted({exists: true, firstLine: 'gallery-consent on\tpending'}) === false ? 'PASS' : 'FAIL'))
out.push('consent-grant-2sp '  + (galleryConsentGranted({exists: true, firstLine: 'gallery-consent on  # note'}) === true ? 'PASS' : 'FAIL'))

// THE READ ITSELF, against real files. The first cut tested only hand-built
// objects, so readGalleryConsent's catch arm could be inverted to fail OPEN with
// the suite fully green — the disk read is the ONLY thing that produces the
// consent fact in production, and nothing observed it.
const _fs = require('fs'), _os = require('os'), _path = require('path')
const _tmp = _fs.mkdtempSync(_path.join(_os.tmpdir(), 'consent-'))
const _mk = (name, body) => { const f = _path.join(_tmp, name); _fs.writeFileSync(f, body); return f }
out.push('read-grant '     + (galleryConsentGranted(readGalleryConsent(_mk('a', 'gallery-consent on\n'))) === true  ? 'PASS' : 'FAIL'))
out.push('read-trailing '  + (galleryConsentGranted(readGalleryConsent(_mk('b', 'gallery-consent on # why\nmore\n'))) === true ? 'PASS' : 'FAIL'))
out.push('read-off '       + (galleryConsentGranted(readGalleryConsent(_mk('c', 'gallery-consent off\n'))) === false ? 'PASS' : 'FAIL'))
out.push('read-empty '     + (galleryConsentGranted(readGalleryConsent(_mk('d', ''))) === false ? 'PASS' : 'FAIL'))
out.push('read-garbage '   + (galleryConsentGranted(readGalleryConsent(_mk('e', 'yes please\n'))) === false ? 'PASS' : 'FAIL'))
out.push('read-secondline '+ (galleryConsentGranted(readGalleryConsent(_mk('f', '# header\ngallery-consent on\n'))) === false ? 'PASS' : 'FAIL'))
out.push('read-absent '    + (galleryConsentGranted(readGalleryConsent(_path.join(_tmp, 'nope'))) === false ? 'PASS' : 'FAIL'))
// A DIRECTORY, and an unreadable path: readFileSync THROWS on both. If the catch
// arm is ever removed these abort the slice instead of returning not-granted,
// which is the failure the try/catch exists to prevent.
out.push('read-isdir '     + (galleryConsentGranted(readGalleryConsent(_tmp)) === false ? 'PASS' : 'FAIL'))
// ...and the read must never THROW, whatever it is handed. Asserted separately
// from the predicate, because "returns false" and "does not abort the run" are
// different properties and only one of them was ever tested.
const _noThrow = (p) => { try { readGalleryConsent(p); return true } catch (_) { return false } }
out.push('read-total '     + ([_tmp, _path.join(_tmp,'nope'), '', '/dev/null/x'].every(_noThrow) ? 'PASS' : 'FAIL'))

// END-TO-END FROM A REAL FILE — read + predicate + composition in one call.
// Rounds 1-2 pinned the wire between these with source-text greps; round 3 evaded
// it in one token (`grep -qF` is a SUBSTRING match, so `|| true` appended to the
// wiring line still contained the pinned string, and the gate was hard-disabled
// with the suite green). The wire is now a function taking a PATH, so there is no
// spelling left to evade — these drive the whole chain.
out.push('e2e-grant-deposits '  + (/commit \+ push/.test(galleryStepFor({pr: 211}, _mk('g1', 'gallery-consent on\n'))) ? 'PASS' : 'FAIL'))
out.push('e2e-absent-withholds '+ (!/commit \+ push/.test(galleryStepFor({pr: 211}, _path.join(_tmp, 'none'))) ? 'PASS' : 'FAIL'))
// ...and end-to-end, so the inversion cannot return at the composition either.
out.push('e2e-onhold-withholds ' + (!/commit \+ push/.test(galleryStepFor({pr: 211}, _mk('h1', 'gallery-consent on-hold — NOT a grant\n'))) ? 'PASS' : 'FAIL'))
out.push('e2e-off-withholds '   + (!/commit \+ push/.test(galleryStepFor({pr: 211}, _mk('g2', 'gallery-consent off\n'))) ? 'PASS' : 'FAIL'))
out.push('e2e-absent-names-policy ' + (/DECISIONS\.md/.test(galleryStepFor({pr: 211}, _path.join(_tmp, 'none'))) ? 'PASS' : 'FAIL'))
out.push('e2e-metachore '       + (/SKIPPED_PER_CANON/.test(galleryStepFor({pr: 211, metaChore: true}, _mk('g3', 'gallery-consent on\n'))) ? 'PASS' : 'FAIL'))
// CLASS VEND (4.6, #953). A vend PR holds no §14 file, so step 3 must never point at
// a "Hosted-at line". Known vend: the vend sentence alone, with or without consent.
// Unknown (no probe): the agent is told to ask the helper first. Known NOT vend: the
// text is byte for byte what it was before 4.6.
{ const VW = 'class vend: no §14 file, no gallery deposit owed'
  const vOff = galleryStepFor({ pr: 397, classVend: true }, _path.join(_tmp, 'none'))
  const vOn  = galleryStepFor({ pr: 397, classVend: true }, _mk('gv1', 'gallery-consent on\n'))
  out.push('vend-gallery-known ' + ([vOff, vOn].every((t) => /SKIPPED_PER_CANON/.test(t) && t.includes(VW) && !/Hosted-at line"/.test(t) &&
    !/DEVIATION_LOGGED/.test(t) && !/commit \+ push/.test(t) && !/LiquidTeams\/liquid-artifacts/.test(t)) && vOff === vOn ? 'PASS' : 'FAIL'))
  const uOff = galleryStepFor({ pr: 397 }, _path.join(_tmp, 'none'))
  const uOn  = galleryStepFor({ pr: 397 }, _mk('gv2', 'gallery-consent on\n'))
  out.push('vend-gallery-unknown ' + ([uOff, uOn].every((t) => /CLASS VEND FIRST/.test(t) && t.includes('closeout-inputs.sh vend --pr 397') && t.includes(VW)) &&
    /DEVIATION_LOGGED/.test(uOff) && /commit \+ push/.test(uOn) && !/commit \+ push/.test(uOff) ? 'PASS' : 'FAIL'))
  const nOff = galleryStepFor({ pr: 397, classVend: false }, _path.join(_tmp, 'none'))
  const nOn  = galleryStepFor({ pr: 397, classVend: false }, _mk('gv3', 'gallery-consent on\n'))
  out.push('vend-gallery-notvend ' + (!/CLASS VEND/.test(nOff) && !/CLASS VEND/.test(nOn) && !nOff.includes(VW) &&
    uOff.replace(/CLASS VEND FIRST: [^]*?Otherwise: /, '') === nOff && uOn.replace(/CLASS VEND FIRST: [^]*?Otherwise: /, '') === nOn &&
    /Hosted-at line"/.test(nOff) ? 'PASS' : 'FAIL'))
  // meta/chore still wins: its sentence is unchanged by classVend.
  out.push('vend-gallery-metachore ' + (galleryStepFor({ pr: 397, metaChore: true, classVend: true }, _path.join(_tmp, 'none')) ===
    galleryStepFor({ pr: 397, metaChore: true }, _path.join(_tmp, 'none')) ? 'PASS' : 'FAIL'))
  // The computed override: only an affirmed vend fact AND a gate that settled on the class.
  const VF = { ok: true, evidence: 'vend: no review owed (canon ' + 'a'.repeat(40) + ', n=19)' }
  const GV = { status: 'SKIPPED_PER_CANON', required: 'none (class vend)' }
  const g1 = closeoutGalleryVend(GV, VF)
  out.push('vend-gallery-computed ' + (g1 && g1.status === 'SKIPPED_PER_CANON' && g1.evidence === VW + ' (' + VF.evidence + ')' ? 'PASS' : 'FAIL'))
  out.push('vend-gallery-computed-none ' + ([
    closeoutGalleryVend(GV, null), closeoutGalleryVend(GV, undefined), closeoutGalleryVend(GV, { ok: false, evidence: 'not class vend: x' }),
    closeoutGalleryVend(GV, { ok: true }), closeoutGalleryVend(GV, { ok: 'true', evidence: 'x' }),
    closeoutGalleryVend(null, VF), closeoutGalleryVend({ required: 'codex-review' }, VF), closeoutGalleryVend({ required: 'none' }, VF),
    closeoutGalleryVend({}, VF), closeoutGalleryVend(GV, [VF]),
  ].every((r) => r === null) ? 'PASS' : 'FAIL')) }
// The nextSteps note, same treatment. Its arm had NO test binding it to the flag —
// only a literal-string grep — so inverting the branch was a silent green mutation,
// and the inverted arm is the exact "retry when unblocked" framing that produced
// OBS-157 in the first place.
out.push('note-absent-withheld ' + (/WITHHELD BY POLICY, not pending retry/.test(galleryDeviationNote(_path.join(_tmp, 'none'))) ? 'PASS' : 'FAIL'))
out.push('note-absent-no-retry ' + (!/PENDING RETRY/.test(galleryDeviationNote(_path.join(_tmp, 'none'))) ? 'PASS' : 'FAIL'))
out.push('note-grant-retry '     + (/PENDING RETRY/.test(galleryDeviationNote(_mk('g4', 'gallery-consent on\n'))) ? 'PASS' : 'FAIL'))
// ...and the log line must not lie about which path was taken.
out.push('log-absent '  + (/NOT GRANTED/.test(galleryConsentLog(_path.join(_tmp, 'none'))) ? 'PASS' : 'FAIL'))
out.push('log-grant '   + (/GRANTED by/.test(galleryConsentLog(_mk('g5', 'gallery-consent on\n'))) && !/NOT GRANTED/.test(galleryConsentLog(_mk('g6', 'gallery-consent on\n'))) ? 'PASS' : 'FAIL'))

// nextSteps ASSEMBLY, end to end. Left in the executor body this could be
// dead-armed — `false ? galleryDeviationNote() : ''` — with every pin green and
// nothing observing it: the withheld-deposit warning simply stops appearing.
// A deviation that stops announcing itself is the silent-skip shape.
const _none = _path.join(_tmp, 'none')
out.push('next-warns-withheld ' + (/WITHHELD BY POLICY/.test(closeoutNextSteps(0, 0, 1, _none)) ? 'PASS' : 'FAIL'))
out.push('next-no-dev-no-note '+ (!/WITHHELD BY POLICY/.test(closeoutNextSteps(0, 0, 0, _none)) ? 'PASS' : 'FAIL'))
out.push('next-blocked-path '  + (/Do NOT start the next subitem/.test(closeoutNextSteps(1, 0, 1, _none)) ? 'PASS' : 'FAIL'))
out.push('next-clear-path '    + (/Close-out COMPLETE\./.test(closeoutNextSteps(0, 0, 0, _none)) ? 'PASS' : 'FAIL'))
// LCX 1.7y: the complete post path ENDS with the archive handshake (conductor-mesh §9.1),
// and it must survive the gallery-deviation branch. No other path may say it: a prep or an
// INCOMPLETE run that told a chip to send READY-TO-ARCHIVE would archive a debt.
const _hs = (t) => /READY-TO-ARCHIVE #<PR> <merge SHA> close-out:/.test(t) && /Never archive this session yourself/.test(t) &&
  /first line is exactly "CLOSE-OUT COMPLETE/.test(t)
out.push('next-post-handshake ' + (_hs(closeoutNextSteps(0, 0, 0, _none, 'post')) && _hs(closeoutNextSteps(0, 0, 1, _none, 'post')) &&
  !/Clear to pull the next subitem/.test(closeoutNextSteps(0, 0, 0, _none, 'post')) &&
  /PRUNE the just-merged worktree\(s\) — but NOT your own/.test(closeoutNextSteps(0, 0, 0, _none, 'post')) ? 'PASS' : 'FAIL'))
out.push('next-prep-no-handshake ' + (!/READY-TO-ARCHIVE #/.test(closeoutNextSteps(0, 0, 0, _none, 'prep')) &&
  !/READY-TO-ARCHIVE #/.test(closeoutNextSteps(1, 0, 0, _none, 'prep')) ? 'PASS' : 'FAIL'))
out.push('next-blocked-no-handshake ' + (!/READY-TO-ARCHIVE #/.test(closeoutNextSteps(1, 0, 0, _none, 'post')) &&
  /Do NOT send READY-TO-ARCHIVE/.test(closeoutNextSteps(0, 1, 1, _none, 'post')) &&
  // #780: the COMPLETE comment is now the clear, so an INCOMPLETE run forbids it by name.
  /Post NO comment whose first line reads "CLOSE-OUT COMPLETE"/.test(closeoutNextSteps(1, 0, 0, _none, 'post')) ? 'PASS' : 'FAIL'))
// #303: the executor never told anyone to PUSH, and three of four close-out commits
// in one session sat unpushed as a result — a process record on one machine and
// nowhere else. Pinned so the instruction cannot quietly drop back out.
// 2026-09-26: only PREP has a commit to push (post writes no repo file) — the
// #303 unpushed-record warning moved with it; next-post-nopush pins the other half.
// #768 (Charles 2026-11-27): the prep commit stays LOCAL until /codex-review is clean,
// then rides with the reviewed head. The old "PUSH THE PREP COMMIT now" pushed unreviewed heads.
out.push('next-says-push '    + (/stays LOCAL/.test(closeoutNextSteps(0, 0, 0, _none, 'prep')) && /once \/codex-review is clean/.test(closeoutNextSteps(0, 0, 0, _none, 'prep')) &&
  !/PUSH THE PREP COMMIT now/.test(closeoutNextSteps(0, 0, 0, _none, 'prep')) ? 'PASS' : 'FAIL'))
// solo-dev 5(b): the ratchet marker is REPO-LEVEL now, so the old per-worktree
// `rm` would clear nothing and leave every other worktree blocked. Pinned both ways.
// #780: the COMPLETE path runs NO clear command (the classifier refused it); the
// COMPLETE comment settles the marker through the gate's hook, and `show` confirms.
out.push('next-clears-via-helper ' + ((() => { const t = closeoutNextSteps(0, 0, 0, _none, 'post')
  return !/closeout-marker\.sh clear/.test(t) && !/rm \.claude\/pending-closeout/.test(t) && /Run NO clear command/.test(t) &&
    /closeout-marker\.sh show/.test(t) && /posting it is what clears the ratchet/.test(t) })() ? 'PASS' : 'FAIL'))
out.push('next-grant-retry '   + (/PENDING RETRY/.test(closeoutNextSteps(0, 0, 1, _mk('n1', 'gallery-consent on\n'))) ? 'PASS' : 'FAIL'))

// THE LOAD-BEARING PAIR. Without consent the deposit instruction must not EXIST
// in the composed text — not be present-and-countermanded. An agent cannot
// decline to follow an instruction it was never given.
const _ungated = galleryStepText({pr: 211}, false)
const _gated   = galleryStepText({pr: 211}, true)
out.push('consent-text-nodeposit ' + (!/commit \+ push/.test(_ungated) && !/LiquidTeams\/liquid-artifacts/.test(_ungated) ? 'PASS' : 'FAIL'))
out.push('consent-text-deviation ' + (/DEVIATION_LOGGED/.test(_ungated) ? 'PASS' : 'FAIL'))
// The withheld text must name the POLICY as the blocker. Calling it a tooling
// failure is precisely what produced OBS-157's mis-framed retry recipe.
out.push('consent-text-names-policy ' + (/consent/i.test(_ungated) && /DECISIONS\.md/.test(_ungated) ? 'PASS' : 'FAIL'))
out.push('consent-text-granted '      + (/commit \+ push/.test(_gated) ? 'PASS' : 'FAIL'))
// meta/chore still short-circuits ahead of the gate, and must not deposit either.
const _meta = galleryStepText({pr: 211, metaChore: true}, true)
out.push('consent-text-metachore ' + (/SKIPPED_PER_CANON/.test(_meta) && !/commit \+ push/.test(_meta) ? 'PASS' : 'FAIL'))
// metaChore with consent WITHHELD is the ONLY combination that occurs in this repo
// today (no marker exists), and it was the one left untested — so the ORDER of the
// two branches in galleryStepText was unpinned.
const _metaOff = galleryStepText({pr: 211, metaChore: true}, false)
out.push('consent-text-metachore-withheld ' + (/SKIPPED_PER_CANON/.test(_metaOff) && !/commit \+ push/.test(_metaOff) ? 'PASS' : 'FAIL'))

// ---- 2026-09-26: pmTarget, no-ticket, and a NAMED target worktree/branch -------
// liquid-acre-wallet hit all three on real close-outs (#1142/#1147/#1152/#1171/
// #1178/#1182/#1183/#1203). Step 7 could only say "flip to Done", so a ticket that
// intentionally stays open reported FAILED and the ratchet could never clear; a
// run with no ticketId rendered "flip undefined to Done"; and the executor landed
// on whatever branch the session checkout happened to hold.
//
// THE LEGACY TEXTS, copied verbatim from close-out.js before this change. "Absent
// args are byte-identical" is a claim about THESE strings, so they are restated
// here rather than derived from the functions under test — a comparison of a
// function against itself cannot fail.
const _legacyGuard = (pr) =>
  '\n0. TARGET BRANCH — resolve and STATE it before writing any file, and carry it in the run report.\n' +
  '   Run `git rev-parse --abbrev-ref HEAD`. That branch is where every artifact below will land.\n' +
  '   REFUSE to proceed, and report BLOCKED naming the branch, if ANY of these hold:\n' +
  '     · it is `main` or `master` — the close-out is a PR, never a direct commit to the trunk;\n' +
  '     · it has an OPEN pull request whose subject is not this close-out (check with `gh pr list --head <branch>`).\n' +
  `       A close-out for PR #${pr} committed onto someone else's open feature PR makes this record\n` +
  '       hostage to that PR being merged rather than closed, and contaminates its diff.\n' +
  '   If refused, the operator creates a branch off main for the close-out and re-runs. Do NOT switch\n' +
  '   branches yourself: the checkout may carry uncommitted work that is not yours.\n' +
  '   If it passes, say so — "target branch: <name>, no conflicting open PR" — and continue.\n'
// LCX 1.9h: step 7 now ends with the once-per-close-out clause (a re-run posts no second update).
const _pmOnce = (pr) => `   ONCE PER CLOSE-OUT: the completion comment's FIRST LINE is exactly "close-out post — PR #${pr}". BEFORE posting, read the item's existing updates. If one already starts with that line, this close-out already posted it (this is a re-run): do NOT post another. Move the status if it is not already right, and report this step ALREADY_DONE with that update's id.\n`
const _legacyPm = (t) => `7. PM-TOOL FLIP: flip ${t} to Done with the completion comment INCLUDING the step-3 computed gallery URL (or its pending-deposit note), and QUERY IT BACK to verify it rendered (a success API response is not proof). Evidence = the update id + verified-rendered confirmation.\n` + _pmOnce(7)
const _legacyPmMeta = '7. PM-TOOL FLIP: meta/chore with no attached subitem — no new PM update per ticket-lifecycle.md; fold a note into a related existing subitem thread if one applies. SKIPPED_PER_CANON or DONE accordingly.\n'
const _legacyFacts = (b, h, r) =>
  '\nDERIVED FACTS — these were COMPUTED before you started. Use them; do NOT re-narrate them\n' +
  'from memory, and do NOT assert anything that contradicts them without first re-running the\n' +
  'command named beside it and quoting the output.\n' +
  `  · current branch (git rev-parse --abbrev-ref HEAD): ${b.ok ? b.out : 'UNKNOWN — the command failed'}\n` +
  `  · HEAD sha (git rev-parse HEAD): ${h.ok ? h.out : 'UNKNOWN — the command failed'}\n` +
  `  · is HEAD on a remote (git branch -r --contains HEAD): ${
      !r.ok ? 'UNKNOWN — the command failed; treat as NOT PROVEN pushed'
      : (r.out ? `YES — reachable from: ${r.out.split('\n').map(s => s.trim()).filter(Boolean).join(', ')}`
               : 'NO — no remote ref contains it; the trail is local only')}\n`
const _P = (o) => Object.assign({ pr: 7 }, o)
const _pmt = { status: 'In Review', reason: 'parent LA-9 still has two open subitems' }
const _WT = 'C:\\Dev\\Lettuce Build\\wt-closeout'

// -- byte-identical when none of the new args are supplied ----------------------
out.push('bytes-guard '     + (closeoutBranchGuard(74, _P({ ticketId: 'A-3' })) === _legacyGuard(74) && closeoutBranchGuard(74) === _legacyGuard(74) ? 'PASS' : 'FAIL'))
out.push('bytes-pm-done '   + (closeoutPmStep(_P({ ticketId: 'A-3' })) === _legacyPm('A-3') ? 'PASS' : 'FAIL'))
out.push('bytes-pm-meta '   + (closeoutPmStep(_P({ metaChore: true })) === _legacyPmMeta && closeoutPmStep(_P({ metaChore: true, ticketId: 'A-3' })) === _legacyPmMeta ? 'PASS' : 'FAIL'))
out.push('bytes-identity '  + (closeoutIdentity(_P({ ticketId: 'A-3', route: 'STANDARD' })) === ' (ticket A-3, route STANDARD)' &&
                               closeoutIdentity(_P({ ticketId: 'A-3' })) === ' (ticket A-3, route unclassified)' &&
                               closeoutIdentity(_P({ metaChore: true })) === ' (meta/chore, no ticket)' ? 'PASS' : 'FAIL'))
{ const b = { ok: true, out: 'fix/x' }, h = { ok: true, out: 'abc123' }
  const cases = [[b, h, { ok: true, out: '  origin/fix/x\n  origin/y' }], [b, h, { ok: true, out: '' }],
                 [{ ok: false, out: '' }, { ok: false, out: '' }, { ok: false, out: '' }]]
  out.push('bytes-facts ' + (cases.every(([x, y, z]) => closeoutDerivedFacts(_P({}), x, y, z) === _legacyFacts(x, y, z)) ? 'PASS' : 'FAIL')) }
out.push('bytes-gitargs '   + (JSON.stringify(closeoutGitArgs(_P({}), 'rev-parse', 'HEAD')) === '["rev-parse","HEAD"]' ? 'PASS' : 'FAIL'))
out.push('bytes-check-noop '+ (closeoutTargetCheck(_P({}), { ok: false, out: '' }).ok === true ? 'PASS' : 'FAIL'))

// -- A. pmTarget accepted, step 7 names the status and NOT Done -----------------
ok('pmt-accept', () => N({ pr: 1, ticketId: 'A-3', pmTarget: _pmt }), (r) => r.pmTarget.status === 'In Review')
ok('pmt-meta-inert', () => N({ pr: 1, metaChore: true, pmTarget: _pmt }), (r) => r.metaChore === true)
{ const t = closeoutPmStep(_P({ ticketId: 'A-3', pmTarget: _pmt }))
  out.push('pmt-names-status ' + (t.includes('"In Review"') && t.includes('parent LA-9 still has two open subitems') ? 'PASS' : 'FAIL'))
  // NOT Done: no Done target anywhere in the text — near-miss forms included.
  out.push('pmt-not-done '     + (!/\bDone\b/.test(t) ? 'PASS' : 'FAIL got ' + JSON.stringify(t)))
  out.push('pmt-reports-done ' + (/report DONE/.test(t) && /QUERY IT BACK/.test(t) && /gallery URL/.test(t) ? 'PASS' : 'FAIL')) }
// metaChore wins: pmTarget has no effect there.
out.push('pmt-meta-no-effect ' + (closeoutPmStep(_P({ metaChore: true, ticketId: 'A-3', pmTarget: _pmt })) === _legacyPmMeta ? 'PASS' : 'FAIL'))
// A status that itself contains quotes cannot break out of the quoted value.
out.push('pmt-quoted '        + (closeoutPmStep(_P({ ticketId: 'A-3', pmTarget: { status: 'Blocked "QA"', reason: 'r' } })).includes('"Blocked \\"QA\\""') ? 'PASS' : 'FAIL'))

// -- A. pmTarget malformed: refused loudly, never silently reverted to Done ------
throws('pmt-no-reason',     () => N({ pr: 1, ticketId: 'A-3', pmTarget: { status: 'In Review' } }),            "needs a non-empty 'reason'")
throws('pmt-blank-reason',  () => N({ pr: 1, ticketId: 'A-3', pmTarget: { status: 'In Review', reason: '   ' } }), "needs a non-empty 'reason'")
throws('pmt-no-status',     () => N({ pr: 1, ticketId: 'A-3', pmTarget: { reason: 'r' } }),                    "needs a non-empty 'status'")
throws('pmt-blank-status',  () => N({ pr: 1, ticketId: 'A-3', pmTarget: { status: '', reason: 'r' } }),       "needs a non-empty 'status'")
throws('pmt-num-status',    () => N({ pr: 1, ticketId: 'A-3', pmTarget: { status: 3, reason: 'r' } }),         "needs a non-empty 'status'")
throws('pmt-string',        () => N({ pr: 1, ticketId: 'A-3', pmTarget: 'In Review' }),                        "'pmTarget' must be { status, reason }")
throws('pmt-array',         () => N({ pr: 1, ticketId: 'A-3', pmTarget: ['In Review', 'r'] }),                "'pmTarget' must be { status, reason }")
throws('pmt-null',          () => N({ pr: 1, ticketId: 'A-3', pmTarget: null }),                               "'pmTarget' must be { status, reason }")
throws('pmt-extra-key',     () => N({ pr: 1, ticketId: 'A-3', pmTarget: { status: 'S', reason: 'r', Reason: 'x' } }), 'unknown field(s): Reason')
throws('pmt-no-ticket',     () => N({ pr: 1, pmTarget: _pmt }),                                                "without a 'ticketId'")
throws('usage-pmtarget',    () => N({}), 'pmTarget')

// -- B. no ticketId, metaChore false: SKIPPED with a reason, never "undefined" ---
{ const o = _P({ route: 'STANDARD' })
  const all = closeoutIdentity(o) + closeoutPmStep(o)
  out.push('noticket-no-undefined ' + (!/undefined/.test(all) ? 'PASS' : 'FAIL got ' + JSON.stringify(all)))
  out.push('noticket-skipped '      + (/SKIPPED_PER_CANON/.test(closeoutPmStep(o)) && /no ticket attached/.test(closeoutPmStep(o)) ? 'PASS' : 'FAIL'))
  out.push('noticket-no-flip '      + (!/\bDone\b/.test(closeoutPmStep(o)) ? 'PASS' : 'FAIL'))
  // ...and the identity line no longer calls a real-code merge "meta/chore".
  out.push('noticket-not-meta '     + (!/meta\/chore/.test(closeoutIdentity(o)) && /no ticket attached/.test(closeoutIdentity(o)) ? 'PASS' : 'FAIL'))
  // near-miss: an EMPTY-string ticketId is no ticket, not a ticket named ''.
  out.push('noticket-empty-string ' + (/no ticket attached/.test(closeoutPmStep(_P({ ticketId: '' }))) ? 'PASS' : 'FAIL'))
  // #435 review round 2: a BLANK id is no id. `"   "` used to read as a ticket and
  // render `flip     to Done`.
  { const b = _P({ ticketId: '   ', route: 'STANDARD' })
    out.push('noticket-blank '       + (/no ticket attached/.test(closeoutPmStep(b)) && !/flip/.test(closeoutPmStep(b)) &&
                                        /no ticket attached/.test(closeoutIdentity(b)) ? 'PASS' : 'FAIL')) }
  // ...and a real id keeps the legacy text exactly, once trimmed; a numeric board id prints as itself.
  out.push('ticket-trimmed '         + (closeoutPmStep(_P({ ticketId: '  A-3 ' })) === _legacyPm('A-3') &&
                                        closeoutIdentity(_P({ ticketId: ' A-3 ' })) === ' (ticket A-3, route unclassified)' ? 'PASS' : 'FAIL'))
  out.push('ticket-numeric '         + (closeoutPmStep(_P({ ticketId: 1234 })) === _legacyPm('1234') ? 'PASS' : 'FAIL')) }
throws('pmt-blank-ticket', () => N({ pr: 1, ticketId: '   ', pmTarget: _pmt }), "without a 'ticketId'")
// #435 review round 3: validated trimmed, so RETURNED trimmed.
ok('pmt-trimmed', () => N({ pr: 1, ticketId: 'A-3', pmTarget: { status: ' In Review ', reason: '  parked \n' } }),
                  (r) => r.pmTarget.status === 'In Review' && r.pmTarget.reason === 'parked')
// #435 review: a wrong-TYPE ticketId used to fall silently into "no ticket" and skip
// the PM step. Refused now; a string or finite number is a ticket, blank is none.
throws('tid-object',   () => N({ pr: 1, ticketId: { id: 'A-1' } }), "'ticketId' must be")
throws('tid-bool',     () => N({ pr: 1, ticketId: true }),           "'ticketId' must be")
throws('tid-array',    () => N({ pr: 1, ticketId: ['A-1'] }),        "'ticketId' must be")
throws('tid-nan',      () => N({ pr: 1, ticketId: NaN }),            "'ticketId' must be")
throws('tid-inf',      () => N({ pr: 1, ticketId: Infinity }),       "'ticketId' must be")
ok('tid-null',         () => N({ pr: 1, ticketId: null }), (r) => r.ticketId === null && closeoutTicket(r) === '')
ok('tid-string-ok',    () => N({ pr: 1, ticketId: 'A-1' }), (r) => r.ticketId === 'A-1')
ok('tid-number-ok',    () => N({ pr: 1, ticketId: 1234 }),  (r) => r.ticketId === 1234)
ok('tid-blank-ok',     () => N({ pr: 1, ticketId: '  ' }),  (r) => r.ticketId === '  ')
ok('pmt-numeric-ticket',   () => N({ pr: 1, ticketId: 1234, pmTarget: _pmt }), (r) => r.pmTarget.status === 'In Review')

// -- C. a NAMED target worktree/branch --------------------------------------------
const NW = (a) => normalizeCloseoutArgs(a, 'win32'), NP = (a) => normalizeCloseoutArgs(a, 'linux')
ok('tgt-accept', () => NW({ pr: 1, mode: 'prep', targetWorktree: _WT, targetBranch: 'chore/close-out-pr7' }), (r) => r.targetWorktree === _WT)
ok('tgt-posix',  () => NP({ pr: 1, mode: 'prep', targetWorktree: '/home/c/wt' }), (r) => r.targetWorktree === '/home/c/wt')
ok('tgt-fwd',    () => NW({ pr: 1, mode: 'prep', targetWorktree: 'C:/Dev/wt' }), (r) => r.targetWorktree === 'C:/Dev/wt')
// #435 review: a drive-letter path is RELATIVE on POSIX; git -C would resolve it against the cwd.
throws('tgt-posix-drive', () => NP({ pr: 1, mode: 'prep', targetWorktree: 'C:/Dev/wt' }),  'ABSOLUTE path')
throws('tgt-posix-bslash',() => NP({ pr: 1, mode: 'prep', targetWorktree: 'C:\\Dev\\wt' }), 'ABSOLUTE path')
ok('tgt-win-posixish', () => NW({ pr: 1, mode: 'prep', targetWorktree: '/c/Dev/wt' }), (r) => r.targetWorktree === '/c/Dev/wt')
throws('tgt-relative',   () => N({ pr: 1, mode: 'prep', targetWorktree: 'wt/closeout' }),       'ABSOLUTE path')
throws('tgt-dot',        () => N({ pr: 1, mode: 'prep', targetWorktree: './wt' }),              'ABSOLUTE path')
throws('tgt-empty',      () => N({ pr: 1, mode: 'prep', targetWorktree: '' }),                  'non-empty absolute path')
throws('tgt-quote',      () => NW({ pr: 1, mode: 'prep', targetWorktree: 'C:\\a"b' }),           'quote, backtick')
throws('tgt-dollar',     () => N({ pr: 1, mode: 'prep', targetWorktree: '/tmp/$(rm)' }),        'quote, backtick')
// #435 review round 3: git reports the root canonically, so a dot segment could only be refused later, misleadingly.
throws('tgt-dotdot-seg', () => NP({ pr: 1, mode: 'prep', targetWorktree: '/work/repo/../repo' }), 'canonical path')
throws('tgt-dot-seg',    () => NW({ pr: 1, mode: 'prep', targetWorktree: 'C:\\work\\.\\repo' }), 'canonical path')
ok('tgt-dotname-ok',     () => NP({ pr: 1, mode: 'prep', targetWorktree: '/work/.hidden/repo..x' }), (r) => r.targetWorktree === '/work/.hidden/repo..x')
throws('tgt-br-main',    () => N({ pr: 1, mode: 'prep', targetBranch: 'main' }),                'never a direct commit')
throws('tgt-br-master',  () => N({ pr: 1, mode: 'prep', targetBranch: 'master' }),              'never a direct commit')
throws('tgt-br-space',   () => N({ pr: 1, mode: 'prep', targetBranch: 'fix it' }),              'plain branch name')
throws('tgt-br-dash',    () => N({ pr: 1, mode: 'prep', targetBranch: '-D' }),                  'plain branch name')
throws('tgt-br-dotdot',  () => N({ pr: 1, mode: 'prep', targetBranch: 'a..b' }),                'plain branch name')
throws('tgt-br-num',     () => N({ pr: 1, mode: 'prep', targetBranch: 7 }),                     'plain branch name')
// #435 review: names git check-ref-format rejects, which the character class alone let through.
throws('tgt-br-trailing-dot', () => N({ pr: 1, mode: 'prep', targetBranch: 'foo.' }),           'plain branch name')
throws('tgt-br-dot-comp',     () => N({ pr: 1, mode: 'prep', targetBranch: 'foo/.bar' }),       'plain branch name')
throws('tgt-br-lock-comp',    () => N({ pr: 1, mode: 'prep', targetBranch: 'foo.lock/bar' }),   'plain branch name')
throws('tgt-br-lock-end',     () => N({ pr: 1, mode: 'prep', targetBranch: 'foo.lock' }),       'plain branch name')
throws('tgt-br-dbl-slash',    () => N({ pr: 1, mode: 'prep', targetBranch: 'a//b' }),           'plain branch name')
ok('tgt-br-dotted-ok', () => N({ pr: 1, mode: 'prep', targetBranch: 'release/v1.2' }), (r) => r.targetBranch === 'release/v1.2')
ok('tgt-br-lockish-ok',() => N({ pr: 1, mode: 'prep', targetBranch: 'unlock/x.locked' }), (r) => r.targetBranch === 'unlock/x.locked')
ok('tgt-br-mainish',  () => N({ pr: 1, mode: 'prep', targetBranch: 'main-closeout' }), (r) => r.targetBranch === 'main-closeout')
throws('usage-target',   () => N({}), 'targetWorktree')
{ const o = _P({ targetWorktree: _WT, targetBranch: 'chore/close-out-pr7' })
  const g = closeoutBranchGuard(7, o)
  out.push('tgt-guard-names '    + (g.includes(_WT) && g.includes('chore/close-out-pr7') ? 'PASS' : 'FAIL'))
  out.push('tgt-guard-git-C '    + (g.includes('git -C ' + JSON.stringify(_WT) + ' rev-parse --abbrev-ref HEAD') ? 'PASS' : 'FAIL'))
  out.push('tgt-guard-abs-paths '+ (/RELATIVE TO /.test(g) && /never under your own working directory/.test(g) ? 'PASS' : 'FAIL'))
  out.push('tgt-guard-no-switch '+ (/Do NOT switch branches/.test(g) && /BLOCKED/.test(g) ? 'PASS' : 'FAIL'))
  out.push('tgt-guard-differs '  + (g !== _legacyGuard(7) ? 'PASS' : 'FAIL'))
  out.push('tgt-gitargs '        + (JSON.stringify(closeoutGitArgs(o, 'rev-parse', 'HEAD')) === JSON.stringify(['-C', _WT, 'rev-parse', 'HEAD']) ? 'PASS' : 'FAIL'))
  const f = closeoutDerivedFacts(o, { ok: true, out: 'chore/close-out-pr7' }, { ok: true, out: 'abc' }, { ok: true, out: '' })
  out.push('tgt-facts-worktree ' + (f.includes('target worktree: ' + _WT) && f.includes('git -C ' + JSON.stringify(_WT) + ' rev-parse HEAD') && !/current branch/.test(f) ? 'PASS' : 'FAIL')) }
// branch-only target: the guard names it, and git stays un-pinned (session checkout).
{ const o = _P({ targetBranch: 'chore/close-out-pr7' })
  out.push('tgt-branch-only '    + (closeoutBranchGuard(7, o).includes('chore/close-out-pr7') && !/git -C/.test(closeoutBranchGuard(7, o)) &&
                                    JSON.stringify(closeoutGitArgs(o, 'x')) === '["x"]' ? 'PASS' : 'FAIL')) }
// THE DETERMINISTIC CHECK — the script refuses before any agent exists.
{ const both = _P({ targetWorktree: _WT, targetBranch: 'chore/close-out-pr7' })
  const _p = (out) => ({ ok: true, out })
  const _ID = { top: _p('C:/Dev/Lettuce Build/wt-closeout'), common: _p('C:/Dev/repo/.git'), sessionCommon: _p('C:/Dev/repo/.git') }
  const T = (o, out, okv) => closeoutTargetCheck(o, { ok: okv !== false, out }, _ID, 'win32')
  out.push('tgt-check-match '      + (T(both, 'chore/close-out-pr7').ok === true ? 'PASS' : 'FAIL'))
  out.push('tgt-check-mismatch '   + ((() => { const r = T(both, 'fix/238-dependency-manifest'); return r.ok === false && r.evidence.includes('fix/238-dependency-manifest') && r.evidence.includes('chore/close-out-pr7') && r.evidence.includes(_WT) })() ? 'PASS' : 'FAIL'))
  // near-misses: a prefix, a suffix, a case change, trailing whitespace from git.
  out.push('tgt-check-prefix '     + (T(both, 'chore/close-out-pr7-old').ok === false && T(both, 'chore/close-out-pr').ok === false ? 'PASS' : 'FAIL'))
  out.push('tgt-check-case '       + (T(both, 'Chore/Close-out-pr7').ok === false ? 'PASS' : 'FAIL'))
  out.push('tgt-check-trailing-nl '+ (T(both, 'chore/close-out-pr7\n').ok === true ? 'PASS' : 'FAIL'))
  out.push('tgt-check-probe-fail ' + (T(both, '', false).ok === false && T(both, '').ok === false && closeoutTargetCheck(both, null).ok === false ? 'PASS' : 'FAIL'))
  // worktree named WITHOUT a branch: main/master/detached still refused, anything else passes.
  const wo = _P({ targetWorktree: _WT })
  out.push('tgt-check-wt-main '    + (T(wo, 'main').ok === false && T(wo, 'master').ok === false && T(wo, 'HEAD').ok === false ? 'PASS' : 'FAIL'))
  out.push('tgt-check-wt-ok '      + (T(wo, 'chore/x').ok === true && T(wo, 'main-closeout').ok === true ? 'PASS' : 'FAIL'))
  // #435 review: WHICH directory, not just which branch. A subdirectory of the worktree,
  // or another repository with a same-named branch, passes `rev-parse --abbrev-ref`.
  const C = (o, id) => closeoutTargetCheck(o, { ok: true, out: 'chore/close-out-pr7' }, id, 'win32')
  out.push('tgt-id-root-ok '       + (C(both, _ID).ok === true ? 'PASS' : 'FAIL'))
  { const r = C(both, Object.assign({}, _ID, { top: _p('C:/Dev/Lettuce Build') }))
    out.push('tgt-id-subdir '      + (r.ok === false && /not a worktree root/.test(r.evidence) ? 'PASS' : 'FAIL')) }
  { const r = C(both, Object.assign({}, _ID, { common: _p('C:/Other/repo/.git') }))
    out.push('tgt-id-other-repo '  + (r.ok === false && /DIFFERENT repository/.test(r.evidence) ? 'PASS' : 'FAIL')) }
  out.push('tgt-id-missing '       + (C(both, undefined).ok === false && C(both, Object.assign({}, _ID, { top: { ok: false, out: '' } })).ok === false &&
                                      C(both, Object.assign({}, _ID, { sessionCommon: { ok: false, out: '' } })).ok === false ? 'PASS' : 'FAIL'))
  // one path, Windows spellings: git.exe's C:/... vs Git Bash's /c/..., backslashes, case, trailing slash
  out.push('tgt-id-win-spellings ' + (C(both, Object.assign({}, _ID, { top: _p('/c/dev/lettuce build/wt-closeout/') })).ok === true &&
                                      C(both, Object.assign({}, _ID, { common: _p('c:\\Dev\\repo\\.git') })).ok === true ? 'PASS' : 'FAIL'))
  // ...but a POSIX comparison stays EXACT (case matters there).
  { const po = _P({ targetWorktree: '/home/c/wt' })
    const pid = { top: _p('/home/c/WT'), common: _p('/r/.git'), sessionCommon: _p('/r/.git') }
    out.push('tgt-id-posix-case '  + (closeoutTargetCheck(po, { ok: true, out: 'x' }, pid, 'linux').ok === false &&
                                      closeoutTargetCheck(po, { ok: true, out: 'x' }, Object.assign({}, pid, { top: _p('/home/c/wt') }), 'linux').ok === true ? 'PASS' : 'FAIL')) }
  // a branch-only target has no worktree to identify, so it needs no ident.
  // #435 review round 2: UNC. git prints //server/share/..., the caller may write the
  // backslash form in any case; one path, so it must not be refused as 'not a root'.
  out.push('tgt-id-unc '           + (closeoutSamePath('\\\\SERVER\\Share\\repo', '//server/share/repo', 'win32') === true &&
                                      closeoutSamePath('//server/share/repo', '//server/share/other', 'win32') === false ? 'PASS' : 'FAIL'))
  // #435 review round 3: the round-2 UNC patch case-folded by SHAPE, so on POSIX
  // `//srv/Repo` matched `//srv/repo` — two directories there. Platform decides now.
  out.push('tgt-id-posix-dslash '  + (closeoutSamePath('//srv/Repo/.git', '//srv/repo/.git', 'linux') === false &&
                                      closeoutSamePath('//srv/repo/.git', '//srv/repo/.git/', 'linux') === true ? 'PASS' : 'FAIL'))
  out.push('tgt-id-posix-exact '   + (closeoutSamePath('C:/Dev/wt', 'c:/dev/wt', 'linux') === false &&
                                      closeoutSamePath('/a\\b', '/a/b', 'linux') === false &&
                                      closeoutSamePath('/', '/', 'linux') === true ? 'PASS' : 'FAIL'))
  out.push('tgt-id-win-fold '      + (closeoutSamePath('C:/Dev/WT', '/c/dev/wt/', 'win32') === true &&
                                      closeoutSamePath('C:/Dev/wt', 'D:/Dev/wt', 'win32') === false ? 'PASS' : 'FAIL'))
  out.push('tgt-id-branch-only '   + (closeoutTargetCheck(_P({ targetBranch: 'chore/x' }), { ok: true, out: 'chore/x' }).ok === true ? 'PASS' : 'FAIL')) }

// ---- #435 review round 4: whitespace is part of a POSIX path ----------------------
out.push('ws-posix-distinct '  + (closeoutSamePath('/repo/.git', '/repo/.git ', 'linux') === false &&
                                  closeoutSamePath(' /repo/.git', '/repo/.git', 'linux') === false ? 'PASS' : 'FAIL'))
out.push('ws-line-ending-ok '  + (closeoutSamePath('/repo/.git\n', '/repo/.git', 'linux') === true &&
                                  closeoutSamePath('C:/r/.git\r\n', 'c:/r/.git', 'win32') === true ? 'PASS' : 'FAIL'))
throws('ws-target-trailing', () => NP({ pr: 1, mode: 'prep', targetWorktree: '/home/c/wt ' }), 'leading or trailing whitespace')
throws('ws-target-leading',  () => NP({ pr: 1, mode: 'prep', targetWorktree: ' /home/c/wt' }), 'leading or trailing whitespace')
ok('ws-target-inner-ok',     () => NP({ pr: 1, mode: 'prep', targetWorktree: '/home/c/my wt' }), (r) => r.targetWorktree === '/home/c/my wt')

// ---- 2026-09-26 (LCX 1.7o): the close-out rides IN the work PR — two modes ----
ok('mode-default-post',  () => N({ pr: 1 }),                 (r) => r.mode === 'post')
ok('mode-slash-post',    () => N('66'),                      (r) => r.mode === 'post' && r.pr === 66)
ok('mode-prep',          () => N({ pr: 1, mode: 'prep' }),   (r) => r.mode === 'prep')
throws('mode-bad',       () => N({ pr: 1, mode: 'both' }),   'must be "prep" or "post"')
throws('mode-bad-case',  () => N({ pr: 1, mode: 'Prep' }),   'must be "prep" or "post"')
// Content of the OTHER half is REFUSED, never discarded: after merge, filer content
// could only land in a standalone docs PR, which the rule abolished.
throws('post-refuses-decisions', () => N({ pr: 1, decisions: [] }),               'PREP content')
throws('post-refuses-handoff',   () => N({ pr: 1, mode: 'post', handoffDelta: 'H' }),  'PREP content')
throws('post-refuses-handoffpath', () => N({ pr: 1, mode: 'post', handoffPath: '/h.md' }), 'PREP content')
throws('post-refuses-obs',       () => N({ pr: 1, observations: [] }),            'PREP content')
throws('post-refuses-noc',       () => N({ pr: 1, nonObviousCalls: ['x'] }),      'PREP content')
throws('post-refuses-carry',     () => N({ pr: 1, carryFiled: [] }),              'PREP content')
throws('prep-refuses-verdict',   () => N({ pr: 1, mode: 'prep', reviewVerdict: { url: 'u' } }), 'POST content')
throws('prep-refuses-pmtarget',  () => N({ pr: 1, mode: 'prep', ticketId: 'T', pmTarget: { status: 'QA', reason: 'r' } }), 'POST content')
throws('prep-refuses-findings',  () => N({ pr: 1, mode: 'prep', postMergeFindings: [{ text: 'x' }] }), 'POST content')
// codex r3 (#451): a target names where PREP writes; post writes nothing, so a target there
// could only scope post's queue to an unchecked repository — refused, not ignored.
throws('post-refuses-worktree', () => NP({ pr: 1, targetWorktree: '/home/c/wt' }), 'names where PREP writes')
throws('post-refuses-branch',   () => N({ pr: 1, mode: 'post', targetBranch: 'feat/x' }), 'names where PREP writes')
// carryFiled — DOCTRINE §17 allows exactly two outcomes, each with a note.
ok('carry-ok',           () => N({ pr: 1, mode: 'prep', carryFiled: [{ id: ' C9-1 ', outcome: 'parked', note: ' held by Charles ' }] }),
                         (r) => r.carryFiled[0].id === 'C9-1' && r.carryFiled[0].note === 'held by Charles')
throws('carry-deferred', () => N({ pr: 1, mode: 'prep', carryFiled: [{ id: 'C9-1', outcome: 'deferred', note: 'n' }] }), 'only "resolved" or "parked"')
throws('carry-noted',    () => N({ pr: 1, mode: 'prep', carryFiled: [{ id: 'C9-1', outcome: 'noted', note: 'n' }] }),    'only "resolved" or "parked"')
throws('carry-no-note',  () => N({ pr: 1, mode: 'prep', carryFiled: [{ id: 'C9-1', outcome: 'resolved', note: '  ' }] }), "non-empty 'note'")
throws('carry-no-id',    () => N({ pr: 1, mode: 'prep', carryFiled: [{ outcome: 'resolved', note: 'n' }] }),              "non-empty 'id'")
throws('carry-dup',      () => N({ pr: 1, mode: 'prep', carryFiled: [{ id: 'C1-1', outcome: 'resolved', note: 'n' }, { id: ' C1-1', outcome: 'parked', note: 'm' }] }), 'twice')
// #671 (LAW 1.0): the id reaches the helper's shell command unquoted (`--carry-filed C1-1,…`),
// so anything but the queue's own id grammar is refused HERE, before a command is composed.
throws('carry-id-subst',  () => N({ pr: 1, mode: 'prep', carryFiled: [{ id: 'C1-1$(touch x)', outcome: 'resolved', note: 'n' }] }), 'queue id like C230-1')
throws('carry-id-semi',   () => N({ pr: 1, mode: 'prep', carryFiled: [{ id: 'C1-1;id', outcome: 'resolved', note: 'n' }] }), 'queue id like C230-1')
throws('carry-id-space',  () => N({ pr: 1, mode: 'prep', carryFiled: [{ id: 'C1-1 C2-1', outcome: 'resolved', note: 'n' }] }), 'queue id like C230-1')
throws('carry-id-word',   () => N({ pr: 1, mode: 'prep', carryFiled: [{ id: 'a', outcome: 'resolved', note: 'n' }] }), 'queue id like C230-1')
throws('carry-extra',    () => N({ pr: 1, mode: 'prep', carryFiled: [{ id: 'a', outcome: 'resolved', note: 'n', when: 'later' }] }), 'unknown field')
throws('carry-not-array',() => N({ pr: 1, mode: 'prep', carryFiled: { id: 'a' } }), 'must be an array')
ok('findings-ok',        () => N({ pr: 1, postMergeFindings: [{ text: ' deploy failed ' }] }), (r) => r.postMergeFindings[0].text === 'deploy failed')
throws('findings-blank', () => N({ pr: 1, postMergeFindings: [{ text: ' ' }] }), 'non-empty text')
throws('findings-extra', () => N({ pr: 1, postMergeFindings: [{ text: 'x', sev: 'hi' }] }), 'non-empty text')

// THE CARRY — append-only; parse fails CLOSED; "filed" is a CARRIED line on the base branch.
out.push('carry-path '        + (closeoutCarryPath('C:/r/.git\n') === 'C:/r/.git/lettuce/closeout-carry' && closeoutCarryPath('/r/.git/') === '/r/.git/lettuce/closeout-carry' && closeoutCarryPath('') === '' ? 'PASS' : 'FAIL'))
out.push('carry-parse-absent '+ (parseCarry(null).ok === true && parseCarry(null).entries.length === 0 && parseCarry('\n\n').entries.length === 0 ? 'PASS' : 'FAIL'))
out.push('carry-parse-ok '    + ((() => { const r = parseCarry('{"id":"C1-1","pr":1,"date":"d","finding":"f"}\r\n{"id":"C2-1","pr":2,"date":"d","finding":"g"}\n'); return r.ok && r.entries.length === 2 && r.entries[1].id === 'C2-1' })() ? 'PASS' : 'FAIL'))
out.push('carry-parse-garbage '+ (parseCarry('{"id":"C1-1","pr":1,"finding":"f"}\nnot json\n').ok === false ? 'PASS' : 'FAIL'))
out.push('carry-parse-shape ' + (parseCarry('{"id":"C1-1","pr":"1","finding":"f"}').ok === false && parseCarry('{"id":"","pr":1,"finding":"f"}').ok === false &&
                                parseCarry('{"id":"C1-1","pr":1,"finding":" "}').ok === false && parseCarry('{"id":"x1-1","pr":1,"finding":"f"}').ok === false &&
                                parseCarry('{"id":"C1-1 ","pr":1,"finding":"f"}').ok === false && parseCarry('[1]').ok === false ? 'PASS' : 'FAIL'))
// an IDENTICAL repeated line is an append re-run and folds; the same id for a different finding refuses
out.push('carry-parse-dup '   + (parseCarry('{"id":"C1-1","pr":1,"finding":"f"}\n{"id":"C1-1","pr":1,"finding":"g"}').ok === false &&
                                (() => { const r = parseCarry('{"id":"C1-1","pr":1,"finding":"f"}\n{"id":"C1-1","pr":1,"date":"later","finding":"f"}'); return r.ok && r.entries.length === 1 })() ? 'PASS' : 'FAIL'))
out.push('carry-roundtrip '   + ((() => { const e = [{ id: 'C1-1', pr: 1, date: 'd', finding: 'f' }]; const r = parseCarry(serializeCarry(e)); return r.ok && JSON.stringify(r.entries) === JSON.stringify(e) && serializeCarry([]) === '' })() ? 'PASS' : 'FAIL'))
{ const _mkc = (n, t) => { const p = _path.join(_tmp, n); require('fs').writeFileSync(p, t); return p }
  out.push('carry-read-absent ' + ((() => { const r = readCarry(_path.join(_tmp, 'no-carry')); return r.read === true && r.text === null })() ? 'PASS' : 'FAIL'))
  out.push('carry-read-dir '    + ((() => { const r = readCarry(_tmp); return r.read === false && !!r.error })() ? 'PASS' : 'FAIL'))
  out.push('carry-read-unres '  + (readCarry('').read === false ? 'PASS' : 'FAIL'))
  out.push('carry-read-file '   + (readCarry(_mkc('c1', 'x')).text === 'x' ? 'PASS' : 'FAIL')) }
{ const E = [{ id: 'C1-1', pr: 1, finding: 'f' }, { id: 'C2-1', pr: 2, finding: 'g' }, { id: 'C3-1', pr: 3, finding: 'h' }]
  const ids = (xs) => xs.map((e) => e.id).join(',')
  // anchored at column 0: a sentence that merely MENTIONS an id files nothing, nor does a longer id
  // STRICT FORM (codex r3): column 0, the source PR, a finding, and an OUTCOME with a note.
  // `CARRIED C1-10 y` (no outcome) and `CARRIED C4-1 garbage` file NOTHING.
  out.push('carry-carried-ids ' + ((() => { const s = carriedIds('x\nCARRIED C2-1 (from PR #2): g — RESOLVED: n\nsee CARRIED C3-1 later\n CARRIED C1-1 (from PR #1): x — PARKED: y\nCARRIED C1-10 y\nCARRIED C4-1 garbage\nCARRIED C5-1 (from PR #5): f - PARKED: held by C\nCARRIED C6-1 (from PR #6): f — DEFERRED: later\nCARRIED C7-1 (from PR #7): f — RESOLVED: \n');
                                    return s.get('C2-1') === 'RESOLVED' && s.get('C5-1') === 'PARKED' && !s.has('C3-1') && !s.has('C1-1') && !s.has('C1-10') && !s.has('C4-1') && !s.has('C6-1') && !s.has('C7-1') && s.size === 2 })() ? 'PASS' : 'FAIL'))
  out.push('carry-pending '     + (ids(carryPending(E, carriedIds('CARRIED C2-1 (from PR #2): g — RESOLVED: n\n'))) === 'C1-1,C3-1' && ids(carryPending(E, carriedIds('CARRIED C2-1 x\n'))) === 'C1-1,C2-1,C3-1' && ids(carryPending(E, new Set())) === 'C1-1,C2-1,C3-1' && ids(carryPending(E, undefined)) === 'C1-1,C2-1,C3-1' ? 'PASS' : 'FAIL'))
  out.push('carry-check-unfiled '+ ((() => { const r = carryPrepCheck(E, [{ id: 'C1-1', outcome: 'resolved', note: 'n' }]); return r.ok === false && /C2-1 \(from PR #2/.test(r.evidence) })() ? 'PASS' : 'FAIL'))
  out.push('carry-check-unknown '+ ((() => { const r = carryPrepCheck([], [{ id: 'C9-9', outcome: 'resolved', note: 'n' }]); return r.ok === false && /"C9-9"/.test(r.evidence) })() ? 'PASS' : 'FAIL'))
  out.push('carry-check-ok '    + (carryPrepCheck([E[0]], [{ id: 'C1-1', outcome: 'parked', note: 'n' }]).ok === true && carryPrepCheck([], undefined).ok === true ? 'PASS' : 'FAIL'))
  out.push('carry-new-ids '     + ((() => { const a = carryNewEntries([{ id: 'C9-1', pr: 9, finding: 'old' }], 9, ['x', 'y'], 'D'); return a.map((e) => e.id).join(',') === 'C9-2,C9-3' && a[0].date === 'D' && a[0].pr === 9 && a[1].finding === 'y' })() ? 'PASS' : 'FAIL'))
  out.push('carry-new-none '    + (carryNewEntries(E, 9, [], 'D').length === 0 ? 'PASS' : 'FAIL'))
  // codex round 1 (#451): a post RE-RUN must not queue the same incident again...
  out.push('carry-new-dedupe '  + ((() => { const q = [{ id: 'C9-1', pr: 9, finding: 'deploy failed' }]; const a = carryNewEntries(q, 9, ['deploy failed', 'new', 'new'], 'D');
                                    return a.length === 1 && a[0].finding === 'new' && a[0].id === 'C9-2' && carryNewEntries(q, 8, ['deploy failed'], 'D').length === 1 })() ? 'PASS' : 'FAIL'))
  // ...and an id that names a DIFFERENT PR than its pr field refuses the file.
  out.push('carry-parse-idpr '  + (parseCarry('{"id":"C12-1","pr":99,"finding":"x"}').ok === false && parseCarry('{"id":"C1-1","pr":12,"finding":"x"}').ok === false &&
                                  parseCarry('{"id":"C12-1","pr":12,"finding":"x"}').ok === true ? 'PASS' : 'FAIL')) }

// POST STEP 2 — the records landed in the MERGED PR (read from GitHub, not reported).
{ const A = (o) => closeoutArtifactCheck(Object.assign({ ok: true, pr: 12, state: 'MERGED', body: '', metaChore: false,
                                                        files: ['x.js', 'docs/audits/solo-dev-selfmerge-2026-09-26-pr12.md', 'docs/orchestration/DECISIONS.md', 'docs/orchestration/HANDOFF.md'] }, o))
  out.push('art-done '          + (A({}).status === 'DONE' && A({}).findings.length === 0 ? 'PASS' : 'FAIL'))
  out.push('art-unreadable '    + (A({ ok: false }).status === 'FAILED' && A({ files: null }).status === 'FAILED' ? 'PASS' : 'FAIL'))
  out.push('art-not-merged '    + (A({ state: 'OPEN' }).status === 'FAILED' && /run mode "prep"/.test(A({ state: 'OPEN' }).evidence) ? 'PASS' : 'FAIL'))
  out.push('art-no-14-queued '  + ((() => { const r = A({ files: ['x.js', 'docs/orchestration/DECISIONS.md', 'docs/orchestration/HANDOFF.md'] }); return r.status === 'QUEUED' && r.findings.length === 1 && /§14/.test(r.findings[0]) })() ? 'PASS' : 'FAIL'))
  out.push('art-14-other-pr '   + (A({ files: ['docs/audits/solo-dev-selfmerge-2026-09-26-pr112.md', 'docs/orchestration/DECISIONS.md', 'docs/orchestration/HANDOFF.md'] }).status === 'QUEUED' &&
                                  A({ files: ['docs/audits/x-pr121.md', 'docs/orchestration/DECISIONS.md', 'docs/orchestration/HANDOFF.md'] }).status === 'QUEUED' ? 'PASS' : 'FAIL'))
  out.push('art-meta-no-14 '    + (A({ metaChore: true, files: ['docs/orchestration/_observations-log.md', 'docs/orchestration/HANDOFF.md'] }).status === 'DONE' ? 'PASS' : 'FAIL'))
  out.push('art-none-line '     + (A({ files: ['docs/audits/a-pr12.md', 'docs/orchestration/HANDOFF.md'], body: 'Summary\n\nClose-out: no decisions or observations\n' }).status === 'DONE' &&
                                  A({ files: ['docs/audits/a-pr12.md', 'docs/orchestration/HANDOFF.md'], body: 'we had no decisions or observations' }).status === 'QUEUED' ? 'PASS' : 'FAIL'))
  // codex r1 on #577: the line accounts for the records only in its full grammar — it must say WHERE.
  out.push('art-filed-line '    + (A({ files: ['docs/audits/a-pr12.md', 'docs/orchestration/HANDOFF.md'], body: 'Close-out: decisions and observations filed elsewhere — decisions: PR #9; observations: none' }).status === 'DONE' &&
                                  /filed elsewhere/.test(A({ files: ['docs/audits/a-pr12.md', 'docs/orchestration/HANDOFF.md'], body: 'Close-out: decisions and observations filed elsewhere — decisions: PR #9; observations: none' }).evidence) &&
                                  A({ files: ['docs/audits/a-pr12.md', 'docs/orchestration/HANDOFF.md'], body: 'Close-out: decisions and observations filed elsewhere — x' }).status === 'QUEUED' &&
                                  A({ files: ['docs/audits/a-pr12.md', 'docs/orchestration/HANDOFF.md'], body: 'Close-out: decisions and observations filed elsewhere' }).status === 'QUEUED' &&
                                  A({ files: ['docs/audits/a-pr12.md', 'docs/orchestration/HANDOFF.md'], body: 'Close-out: decisions and observations filed elsewhere — decisions: ; observations: none' }).status === 'QUEUED' ? 'PASS' : 'FAIL'))
  out.push('art-two-missing '   + ((() => { const r = A({ files: ['x.js'] }); return r.status === 'QUEUED' && r.findings.length === 3 && r.findings.some((f) => /HANDOFF/.test(f)) })() ? 'PASS' : 'FAIL')) }

// PREP VERIFICATION — state-based (a retry whose files already exist still passes).
{ const V = (o) => closeoutPrepVerify(Object.assign({ ok: true, pr: 12, metaChore: false, pendingIds: [], branchCarried: new Set(), dirty: [], body: '', frozenTouched: [],
                                                     files: ['docs/audits/a-pr12.md', 'docs/orchestration/records/observations/feat-x.md', 'docs/orchestration/records/handoff/feat-x.md'] }, o))
  out.push('prepv-done '        + (V({}).status === 'DONE' ? 'PASS' : 'FAIL'))
  out.push('prepv-unreadable '  + (V({ ok: false }).status === 'FAILED' ? 'PASS' : 'FAIL'))
  out.push('prepv-no-handoff '  + (V({ files: ['docs/audits/a-pr12.md', 'docs/orchestration/DECISIONS.md'] }).status === 'FAILED' ? 'PASS' : 'FAIL'))
  out.push('prepv-no-14 '       + (V({ files: ['docs/orchestration/records/decisions/feat-x.md', 'docs/orchestration/records/handoff/feat-x.md'] }).status === 'FAILED' &&
                                  V({ metaChore: true, files: ['docs/orchestration/records/decisions/feat-x.md', 'docs/orchestration/records/handoff/feat-x.md'] }).status === 'DONE' ? 'PASS' : 'FAIL'))
  out.push('prepv-filed-line '  + (V({ files: ['docs/audits/a-pr12.md', 'docs/orchestration/records/handoff/feat-x.md'], body: 'Close-out: decisions and observations filed elsewhere — decisions: none; observations: PR #9' }).status === 'DONE' &&
                                  V({ files: ['docs/audits/a-pr12.md', 'docs/orchestration/records/handoff/feat-x.md'], body: 'Close-out: decisions and observations filed elsewhere — x' }).status === 'FAILED' ? 'PASS' : 'FAIL'))
  out.push('prepv-dirty '       + (V({ dirty: ['docs/orchestration/records/handoff/feat-x.md'] }).status === 'FAILED' && V({ dirty: ['src/x.js'] }).status === 'DONE' ? 'PASS' : 'FAIL'))
  // codex r2 (#451): an UNREADABLE status is not a clean one
  out.push('prepv-dirty-unread ' + (V({ dirty: null }).status === 'FAILED' && /UNVERIFIED/.test(V({ dirty: null }).evidence) ? 'PASS' : 'FAIL'))
  // each pending finding needs its OWN CARRIED line: one of two filed is not filed
  out.push('prepv-carry-each '  + (V({ pendingIds: ['C1-1', 'C2-1'], branchCarried: new Map([['C1-1', 'RESOLVED']]) }).status === 'FAILED' &&
                                  /C2-1/.test(V({ pendingIds: ['C1-1', 'C2-1'], branchCarried: new Map([['C1-1', 'RESOLVED']]) }).evidence) &&
                                  V({ pendingIds: ['C1-1', 'C2-1'], branchCarried: new Map([['C1-1', 'RESOLVED'], ['C2-1', 'PARKED']]) }).status === 'DONE' ? 'PASS' : 'FAIL'))
  // codex r3: the outcome the line RECORDS must be the one the caller SUPPLIED
  out.push('prepv-outcome '     + ((() => { const exp = new Map([['C1-1', 'parked']]);
                                    const bad = V({ pendingIds: ['C1-1'], branchCarried: new Map([['C1-1', 'RESOLVED']]), expectedOutcomes: exp });
                                    return bad.status === 'FAILED' && /recorded RESOLVED, supplied PARKED/.test(bad.evidence) &&
                                      V({ pendingIds: ['C1-1'], branchCarried: new Map([['C1-1', 'PARKED']]), expectedOutcomes: exp }).status === 'DONE' })() ? 'PASS' : 'FAIL')) }

// THE INPUTS BUNDLE (OBS-254 / #437's rule; LCX 1.9h) — the arm that runs in production.
// The agent returns closeout-inputs.sh's two lines; the script checks the sha256 and
// judges the facts. Bundles here are built and hashed with node's OWN crypto.
{ const _c = require('crypto'); const H = (x) => _c.createHash('sha256').update(x, 'utf8').digest('hex')
  const BUN = (d) => { const line = JSON.stringify(d); return `closeout-inputs v1 sha256=${H(line)}\n${line}\n` }
  const PD = (o) => Object.assign({ v: 1, mode: 'prep', pr: 7, view: { state: 'OPEN', headRefName: 'feat/x', baseRefName: 'main' }, bodyLines: [],
    headBranch: 'feat/x', toplevel: '/r', commonDir: '/r/.git', sessionCommonDir: '/r/.git', baseCarried: [], branchCarried: [],
    branchDiff: ['a', 'b'], porcelain: [], handoff: { exists: true, sha256: 'h' }, carry: { path: '/r/.git/lettuce/closeout-carry', absent: true }, errors: {} }, o)
  const PE = (o) => ({ inputs: BUN(PD(o)) })
  const J = (o, ca) => closeoutJudgeEvidence('prep', { pr: 7 }, PE(o), ca)
  // SHA-256 in plain JS (the runtime has no crypto) agrees with node's on fixed vectors,
  // including the padding boundaries (55/56/64 bytes) and multibyte / astral text.
  out.push('sha-vectors '       + (['', 'abc', 'x'.repeat(55), 'x'.repeat(56), 'y'.repeat(64), 'z'.repeat(1000), 'é€😀`\u007f', '`'.repeat(2048)]
                                    .every((v) => closeoutSha256(v) === H(v)) ? 'PASS' : 'FAIL'))
  out.push('canon-text '        + (closeoutCanonText('a\r\nb\r\n\n') === 'a\nb' && closeoutCanonText('a') === 'a' && closeoutUtf8Len('é€😀a') === 10 ? 'PASS' : 'FAIL'))
  // args.carry: verbatim passes, one character retyped fails, absent is absent, junk is refused.
  { const t = '{"id":"C1-1","pr":1,"finding":"`x`"}\n'
    out.push('carryarg-ok '     + ((() => { const r = closeoutCarryArg({ text: t, sha256: H(closeoutCanonText(t)) }); return r.ok && r.supplied && r.text === closeoutCanonText(t) })() ? 'PASS' : 'FAIL'))
    out.push('carryarg-crlf-ok '+ (closeoutCarryArg({ text: t.replace(/\n/g, '\r\n'), sha256: H(closeoutCanonText(t)) }).ok ? 'PASS' : 'FAIL'))
    out.push('carryarg-mangled '+ ((() => { const r = closeoutCarryArg({ text: t.replace('`x`', "'x'"), sha256: H(closeoutCanonText(t)) }); return !r.ok && /NOT passed verbatim/.test(r.error) })() ? 'PASS' : 'FAIL'))
    out.push('carryarg-absent ' + (closeoutCarryArg({ absent: true }).absent === true && closeoutCarryArg(undefined).supplied === false ? 'PASS' : 'FAIL'))
    out.push('carryarg-junk '   + (!closeoutCarryArg('text').ok && !closeoutCarryArg({ text: t }).ok && !closeoutCarryArg({ text: t, sha256: 'abc' }).ok &&
                                   !closeoutCarryArg({ text: t, sha256: H(t), extra: 1 }).ok ? 'PASS' : 'FAIL'))
    throws('carryarg-normalize', () => N({ pr: 1, carry: { text: t, sha256: H('other') } }), 'NOT passed verbatim') }
  // The bundle: verbatim parses; a summary, a one-character change, another PR or mode, a failed run all refuse.
  out.push('ev-missing '        + ((() => { const r = closeoutJudgeEvidence('prep', { pr: 7 }, { headBranch: 'x' }); return r.ok === false && /missing evidence\.inputs/.test(r.evidence) })() &&
                                  closeoutJudgeEvidence('post', { pr: 7 }, undefined).ok === false && closeoutJudgeEvidence('post', { pr: 7 }, ['x']).ok === false ? 'PASS' : 'FAIL'))
  out.push('ev-paraphrase '     + (closeoutJudgeEvidence('prep', { pr: 7 }, { inputs: 'it is open, on feat/x' }).ok === false &&
                                  /not the output of/.test(closeoutJudgeEvidence('prep', { pr: 7 }, { inputs: 'it is open' }).evidence) &&
                                  /did not run/.test(closeoutJudgeEvidence('prep', { pr: 7 }, { inputs: '<failed: no bash>' }).evidence) ? 'PASS' : 'FAIL'))
  out.push('ev-mangled '        + ((() => { const b = PE({}).inputs; const r = closeoutJudgeEvidence('prep', { pr: 7 }, { inputs: b.replace('"feat/x"', '"feat/x" ') }); return r.ok === false && /NOT copied verbatim/.test(r.evidence) })() ? 'PASS' : 'FAIL'))
  out.push('ev-bound '          + (closeoutJudgeEvidence('prep', { pr: 8 }, PE({})).ok === false && closeoutJudgeEvidence('post', { pr: 7 }, PE({})).ok === false ? 'PASS' : 'FAIL'))
  out.push('ev-prep-ok '        + ((() => { const r = J({}); return r.ok && r.target.ok && r.carry.ok && r.carry.entries.length === 0 && r.files.join(',') === 'a,b' && r.carryPath === '/r/.git/lettuce/closeout-carry' })() ? 'PASS' : 'FAIL'))
  out.push('ev-prep-branch '    + (J({ headBranch: 'main' }).target.ok === false &&
                                  J({ headBranch: null, errors: { headBranch: 'not a repo' } }).target.ok === false &&
                                  J({ view: { state: 'CLOSED', headRefName: 'feat/x' } }).target.ok === false ? 'PASS' : 'FAIL'))
  out.push('ev-carry-failed '   + (J({ carry: null, errors: { carry: 'EACCES' } }).carry.ok === false ? 'PASS' : 'FAIL'))
  // the queue exists but no args.carry came: unread, never empty; a stale args.carry: refused
  { const t = '{"id":"C1-1","pr":1,"finding":"f"}'; const fact = { path: '/r/.git/lettuce/closeout-carry', absent: false, bytes: t.length, sha256: H(t) }
    out.push('ev-carry-needs-arg '+ ((() => { const r = J({ carry: fact }); return r.carry.ok === false && /passed no args\.carry/.test(r.carry.error) })() ? 'PASS' : 'FAIL'))
    out.push('ev-carry-arg-ok '   + ((() => { const r = J({ carry: fact }, closeoutCarryArg({ text: t, sha256: H(t) })); return r.carry.ok && r.carry.entries[0].id === 'C1-1' })() ? 'PASS' : 'FAIL'))
    out.push('ev-carry-arg-stale '+ ((() => { const o = '{"id":"C2-1","pr":2,"finding":"g"}'; const r = J({ carry: fact }, closeoutCarryArg({ text: o, sha256: H(o) })); return r.carry.ok === false && /not the queue on disk/.test(r.carry.error) })() ? 'PASS' : 'FAIL'))
    out.push('ev-carry-empty-ok ' + (J({ carry: { path: '/p', absent: false, bytes: 0, sha256: H('') } }).carry.ok === true ? 'PASS' : 'FAIL')) }
  out.push('ev-diff-failed '    + (J({ branchDiff: null, errors: { branchDiff: 'no merge base' } }).files === null &&
                                  J({ porcelain: null, errors: { porcelain: 'lock' } }).dirty === null &&
                                  Array.isArray(J({}).dirty) ? 'PASS' : 'FAIL'))
  out.push('ev-other-repo '     + (closeoutJudgeEvidence('prep', { pr: 7, targetWorktree: '/r' }, PE({ commonDir: '/x/.git' })).target.ok === false &&
                                  closeoutJudgeEvidence('prep', { pr: 7, targetWorktree: '/r' }, PE({})).target.ok === true &&
                                  J({ commonDir: '/x/.git' }).target.ok === true ? 'PASS' : 'FAIL'))
  out.push('ev-fetch-taints '   + ((() => { const r = J({ errors: { fetch: 'git fetch origin main failed' } }); return r.ok && r.files === null && r.baseCarried === null })() ? 'PASS' : 'FAIL'))
  out.push('ev-carried-sets '   + ((() => { const r = J({ baseCarried: ['CARRIED C1-1 (from PR #1): a — RESOLVED: n'], branchCarried: ['CARRIED C2-1 (from PR #2): b — PARKED: m'] }); return r.baseCarried.has('C1-1') && r.branchCarried.get('C2-1') === 'PARKED' })() &&
                                  J({ baseCarried: null, errors: { baseCarried: 'base unknown' } }).baseCarried === null ? 'PASS' : 'FAIL'))
  const PO = (o) => ({ inputs: BUN(Object.assign({ v: 1, mode: 'post', pr: 7, view: { state: 'MERGED', files: ['a.js'], mergeCommit: 'm', mergedAt: 't', mergedBy: 'c' },
    bodyLines: [], commentLines: ['<!-- CODEX-VERDICT v1'], router: { ok: true, rigor: 'full', unresolved: false }, reviewer: 'codex-review',
    carry: { path: '/r/.git/lettuce/closeout-carry', absent: true }, errors: {} }, o)) })
  out.push('ev-post-ok '        + ((() => { const r = closeoutJudgeEvidence('post', { pr: 7 }, PO({})); return r.ok && r.routerOk && r.rigor === 'full' && r.requiredReviewer === 'codex-review' && r.files.join() === 'a.js' && r.routerError === '' })() ? 'PASS' : 'FAIL'))
  // the router's fail-CLOSED payload and a failed derivation are both "not derived" — never an exemption — and each is NAMED (#555)
  out.push('ev-post-router '    + ((() => { const u = closeoutJudgeEvidence('post', { pr: 7 }, PO({ router: { ok: true, rigor: 'full', unresolved: true } }))
                                    const f = closeoutJudgeEvidence('post', { pr: 7 }, PO({ router: { ok: false, error: 'route-from-diff.sh timed out after 120s' } }))
                                    return u.routerOk === false && /unresolved/.test(u.routerError) && f.routerOk === false && /timed out after 120s/.test(f.routerError) })() ? 'PASS' : 'FAIL'))
  out.push('ev-post-comments-failed ' + (closeoutJudgeEvidence('post', { pr: 7 }, PO({ commentLines: null, errors: { commentLines: '502' } })).comments === '' ? 'PASS' : 'FAIL'))
  // an inline verdict in the PR BODY is judged with the comments (LMZ #228)
  out.push('ev-post-body-verdict ' + (/<!-- CODEX-VERDICT(\s|$)/m.test(closeoutJudgeEvidence('post', { pr: 7 }, PO({ commentLines: [], bodyLines: ['<!-- CODEX-VERDICT v1'] })).comments) ? 'PASS' : 'FAIL'))
  out.push('ev-text-fields '    + (CLOSEOUT_EVIDENCE_FIELDS.prep.join() === 'inputs' && CLOSEOUT_EVIDENCE_FIELDS.post.join() === 'inputs' &&
                                  /closeout-inputs\.sh post --pr 7 2>\/dev\/null\n/.test(closeoutEvidenceText('post', { pr: 7 })) && /character for character/.test(closeoutEvidenceText('post', { pr: 7 })) &&
                                  /<failed:/.test(closeoutEvidenceText('prep', { pr: 7 })) && /AFTER your commit/.test(closeoutEvidenceText('prep', { pr: 7 })) ? 'PASS' : 'FAIL'))
  out.push('inputs-cmd '        + (closeoutInputsCmd('prep', { pr: 7, targetWorktree: '/w t', handoffPath: '/h.md' }) === 'bash .claude/hooks/closeout-inputs.sh prep --pr 7 --worktree "/w t" --handoff-source "/h.md"' &&
                                  closeoutInputsCmd('prep', { pr: 7, handoffDelta: 'é\n\n' }) === 'bash .claude/hooks/closeout-inputs.sh prep --pr 7 --handoff-tail 2' &&
                                  closeoutInputsCmd('post', { pr: 7, targetWorktree: '/w' }) === 'bash .claude/hooks/closeout-inputs.sh post --pr 7' ? 'PASS' : 'FAIL'))
  // THE HANDOFF (#477 item 3): a path arrives byte-identical, a delta ends the file.
  out.push('handoff-check '     + ((() => { const d = '## s\nx'
                                    // codex r1 on #577: a path is checked on RAW bytes — same canonical text, different line endings, is not a copy
                                    const ok1 = closeoutHandoffCheck({ handoffPath: '/h' }, { handoff: { exists: true, sha256: 'a', rawSha256: 'r', sourceRawSha256: 'r' } }).ok
                                    const no1 = closeoutHandoffCheck({ handoffPath: '/h' }, { handoff: { exists: true, sha256: 'a', rawSha256: 'r1', sourceRawSha256: 'r2' } }).ok &&
                                      closeoutHandoffCheck({ handoffPath: '/h' }, { handoff: { exists: true, sha256: 'a', sourceSha256: 'a' } }).ok
                                    const no2 = closeoutHandoffCheck({ handoffPath: '/h' }, { handoff: { exists: true, sha256: 'a', rawSha256: 'r', sourceRawSha256: 'r' }, handoffSourceError: 'gone' }).ok
                                    const ok2 = closeoutHandoffCheck({ handoffDelta: d + '\n' }, { handoff: { exists: true, tailSha256: H(d), basePrefixOk: true } }).ok &&
                                      !closeoutHandoffCheck({ handoffDelta: d }, { handoff: { exists: true, tailSha256: H(d), basePrefixOk: false } }).ok &&
                                      !closeoutHandoffCheck({ handoffDelta: d }, { handoff: { exists: true, tailSha256: H(d) } }).ok
                                    const no3 = closeoutHandoffCheck({ handoffDelta: d }, { handoff: { exists: true, tailSha256: H('other') } }).ok
                                    const no4 = closeoutHandoffCheck({ handoffDelta: d }, { handoff: { exists: false } }).ok
                                    return ok1 && !no1 && !no2 && ok2 && !no3 && !no4 && closeoutHandoffCheck({}, {}) === null })() ? 'PASS' : 'FAIL'))
  // "NONE" vs "ALREADY FILED" (#477 item 2): the line prep owes, decided from what was passed.
  out.push('record-line '       + (closeoutRecordLine({ decisions: [], observations: [] }) === 'Close-out: no decisions or observations' &&
                                  closeoutRecordLine({ decisions: { filedElsewhere: 'PR #9' }, observations: [] }) === 'Close-out: decisions and observations filed elsewhere — decisions: PR #9; observations: none' &&
                                  closeoutRecordLine({ decisions: [{ title: 't' }], observations: [] }) === '' &&
                                  closeoutRecordLine({ decisions: { filedElsewhere: 'PR #9' }, observations: [{ text: 'x' }] }) === '' &&
                                  closeoutRecordLine({}) === '' && closeoutRecordLine({ decisions: [] }) === '' ? 'PASS' : 'FAIL'))
  out.push('record-accounted '  + (closeoutRecordAccounted('x\nClose-out: decisions and observations filed elsewhere — decisions: PR #9; observations: none\n') &&
                                  closeoutRecordAccounted('Close-out: no decisions or observations') && !closeoutRecordAccounted('we filed decisions elsewhere') ? 'PASS' : 'FAIL'))
  throws('fe-bad-shape',        () => N({ pr: 1, mode: 'prep', decisions: { filedElsewhere: '' } }), 'filedElsewhere')
  throws('fe-extra-key',        () => N({ pr: 1, mode: 'prep', observations: { filedElsewhere: 'x', also: 1 } }), 'filedElsewhere')
  throws('fe-multiline',        () => N({ pr: 1, mode: 'prep', observations: { filedElsewhere: 'a\nb' } }), 'must be one line')
  throws('fe-semicolon',        () => N({ pr: 1, mode: 'prep', observations: { filedElsewhere: 'PR #9; and #10' } }), "no ';'")
  ok('fe-ok',                   () => N({ pr: 1, mode: 'prep', decisions: { filedElsewhere: "LMZ PR #246's §14 file" } }), (r) => r.decisions.filedElsewhere === "LMZ PR #246's §14 file")
  throws('hd-empty',            () => N({ pr: 1, mode: 'prep', handoffDelta: '  ' }), 'non-empty HANDOFF section')
  throws('hd-both',             () => N({ pr: 1, mode: 'prep', handoffDelta: 'x', handoffPath: '/h.md' }), 'not both')
  throws('hp-relative',         () => NP({ pr: 1, mode: 'prep', handoffPath: 'docs/h.md' }), 'ABSOLUTE path')
  throws('hp-quote',            () => NP({ pr: 1, mode: 'prep', handoffPath: '/h"$(x).md' }), 'quote, backtick')
  throws('hp-dotdot',           () => NP({ pr: 1, mode: 'prep', handoffPath: '/a/../h.md' }), 'canonical')
  ok('hp-ok',                   () => NP({ pr: 1, mode: 'prep', handoffPath: '/home/c/my wt/HANDOFF.md' }), (r) => r.handoffPath === '/home/c/my wt/HANDOFF.md')
  // Step 7, once per close-out (LAMP #148).
  out.push('pm-once '           + ((() => { const t = closeoutPmStep({ pr: 41, ticketId: 'A-1' }); const p = closeoutPmStep({ pr: 41, ticketId: 'A-1', pmTarget: { status: 'QA', reason: 'r' } })
                                    return /FIRST LINE is exactly "close-out post — PR #41"/.test(t) && /do NOT post another/.test(t) && /ALREADY_DONE/.test(t) && /PR #41/.test(p) && /do NOT post another/.test(p) &&
                                      !/ONCE PER/.test(closeoutPmStep({ pr: 41, metaChore: true })) })() ? 'PASS' : 'FAIL'))
  // prep text when the caller passed no args.carry: the agent is told NOT to read the queue (#477)
  out.push('prep-text-unknown ' + ((() => { const t = closeoutPrepText({ pr: 7, carryFiled: [{ id: 'C1-1', outcome: 'resolved', note: 'n' }] }, { filed: {} }, null, _path.join(_tmp, 'none'))
                                    return /passed no args\.carry/.test(t) && /Do NOT read/.test(t) && !/read it yourself/.test(t) })() ? 'PASS' : 'FAIL'))
  // ...and with a verified args.carry, the queue is listed as code read it, with the supplied outcomes
  out.push('prep-text-queued '  + ((() => { const t = closeoutPrepText({ pr: 7, carryFiled: [{ id: 'C1-1', outcome: 'resolved', note: 'n' }] }, { filed: {} }, null, _path.join(_tmp, 'none'), [{ id: 'C1-1', pr: 1, finding: 'f `x`' }])
                                    return /read by code and checked against its sha256/.test(t) && /C1-1 \(from PR #1\): f `x`/.test(t) && /C1-1 — RESOLVED: n/.test(t) && /do NOT invent one/.test(t) && /STARTS AT COLUMN 0/.test(t) &&
                                      /queue is empty/.test(closeoutPrepText({ pr: 7 }, { filed: {} }, null, _path.join(_tmp, 'none'), [])) })() ? 'PASS' : 'FAIL'))
  // the HANDOFF step: a path is COPIED, a delta is APPENDED — and the whole file is never inline
  out.push('prep-text-handoff-modes ' + ((() => { const big = 'Z'.repeat(5000)
                                    const tp = closeoutPrepText({ pr: 7, handoffPath: '/c/h.md' }, { filed: { handoff: true } }, [], _path.join(_tmp, 'none'))
                                    const td = closeoutPrepText({ pr: 7, handoffDelta: '## new\n' + big }, { filed: { handoff: true } }, [], _path.join(_tmp, 'none'))
                                    return /cp "\/c\/h\.md" docs\/orchestration\/records\/handoff\/<branch-slug>\.md/.test(tp) && /Do NOT open it and retype it/.test(tp) &&
                                      /as the whole content of docs\/orchestration\/records\/handoff\//.test(td) && td.includes(big) && /ALREADY_DONE/.test(td) })() ? 'PASS' : 'FAIL'))
  // the body line is appended by a command that cannot replace the body on a failed read
  out.push('prep-text-body-append ' + ((() => { const t = closeoutBodyAppendCmd(9, 'Close-out: no decisions or observations')
                                    return /\( set -e\n/.test(t) && /gh pr view 9 --json body -q \.body > "\$f\.raw"\n/.test(t) && /\[ "\$rc" -eq 1 \]\n/.test(t) && /cmp -s - "\$f\.body"/.test(t) &&
                                      /<<'CLOSEOUT_LINE'\nClose-out: no decisions or observations\nCLOSEOUT_LINE\n/.test(t) && /grep -qxF -f/.test(t) })() ? 'PASS' : 'FAIL')) }

// The step lists and the mode-aware texts.
out.push('steps-lists '       + (closeoutRequiredSteps('prep').join('|') === 'CARRY|§14|DECISIONS|OBSERVATIONS|HANDOFF' &&
                                closeoutRequiredSteps('post').join('|') === 'REVIEW COMMENT|ARTIFACTS|GALLERY|PM-TOOL|QUEUE' &&
                                closeoutRequiredSteps(undefined).join('|') === closeoutRequiredSteps('post').join('|') ? 'PASS' : 'FAIL'))
out.push('guard-post '        + ((() => { const g = closeoutBranchGuard(7, { pr: 7, mode: 'post' }); return /WRITE NOTHING/.test(g) && !/git rev-parse/.test(g) })() ? 'PASS' : 'FAIL'))
out.push('guard-prep '        + ((() => { const g = closeoutBranchGuard(7, { pr: 7, mode: 'prep' }); return /head branch/.test(g) && /do NOT push/.test(g) && !/whose subject is not this close-out/.test(g) })() ? 'PASS' : 'FAIL'))
out.push('guard-prep-target ' + (closeoutBranchGuard(7, { pr: 7, mode: 'prep', targetWorktree: _WT }).includes('git -C ' + JSON.stringify(_WT)) ? 'PASS' : 'FAIL'))
out.push('gallery-post-nowrite '+ ((() => { const t = galleryStepFor({ pr: 211 }, _path.join(_tmp, 'none')); return /Change NOTHING in the repo/.test(t) && !/_observations-log/.test(t) && /NOT queued/.test(t) })() ? 'PASS' : 'FAIL'))
out.push('gallery-post-merged '+ ((() => { const t = galleryStepFor({ pr: 211 }, _mk('g7', 'gallery-consent on\n')); return /MERGED §14/.test(t) && /origin\/main/.test(t) && /QUEUES it to the carry/.test(t) && !/_observations-log/.test(t) })() ? 'PASS' : 'FAIL'))
out.push('hosted-withheld '   + (/pending deposit — gallery consent not declared/.test(closeoutPrepHostedAt({ pr: 5 }, _path.join(_tmp, 'none'))) ? 'PASS' : 'FAIL'))
out.push('hosted-granted '    + ((() => { const t = closeoutPrepHostedAt({ pr: 5 }, _mk('g8', 'gallery-consent on\n')); return /pr5\/<artifact>-<date>\//.test(t) && /FILL IN, do not copy/.test(t) && !/pending/.test(t) })() ? 'PASS' : 'FAIL'))
out.push('hosted-meta '       + (closeoutPrepHostedAt({ pr: 5, metaChore: true }, _mk('g9', 'gallery-consent on\n')) === '' ? 'PASS' : 'FAIL'))
{ const P0 = { filed: { decisions: false, observations: false, handoff: false } }
  const t = closeoutPrepText({ pr: 12, runDate: '2026-09-26', carryFiled: [{ id: 'C9-1', outcome: 'parked', note: 'held' }] }, P0,
                             [{ id: 'C9-1', pr: 9, finding: 'deploy failed' }], _path.join(_tmp, 'none'))
  out.push('prep-text-pointer '  + (/held by GitHub on PR #12/.test(t) && /gh pr view 12 --json mergeCommit,mergedAt,mergedBy/.test(t) && /NEVER an "at merge" placeholder/.test(t) ? 'PASS' : 'FAIL'))
  out.push('prep-text-carry '    + (/C9-1 \(from PR #9\): deploy failed — PARKED: held/.test(t) ? 'PASS' : 'FAIL'))
  out.push('prep-text-handoff '  + (/NOT merged/.test(t) && /NEXT PR's prep/.test(t) ? 'PASS' : 'FAIL'))
  out.push('prep-text-commit '   + (/ONE commit/.test(t) && /Do NOT push/.test(t) && /never git add -A/.test(t) ? 'PASS' : 'FAIL'))
  out.push('prep-text-hosted '   + (/pending deposit — gallery consent not declared/.test(t) ? 'PASS' : 'FAIL'))
  // Both arrays EMPTY: the line is owed unconditionally. Otherwise (a DERIVE run may
  // legitimately find nothing — codex r2 advisory) it is owed only IF nothing was recorded.
  // LCX 1.9h: the line is DECIDED by the script from what was passed — and appended by a
  // command, never by the agent rewriting the body.
  out.push('prep-text-none-line '+ ((() => { const e = closeoutPrepText({ pr: 12, decisions: [], observations: [] },
                                     { filed: { decisions: true, observations: true, handoff: false } }, [], _path.join(_tmp, 'none'))
                                     return /add no entry to this PR, so its body must say why, in exactly this line/.test(e) && /\nClose-out: no decisions or observations\nCLOSEOUT_LINE\n/.test(e) })() &&
                                   !/add no entry to this PR/.test(t) && /If steps 4 and 5 end with NO new DECISIONS entry and NO new observation/.test(t) ? 'PASS' : 'FAIL'))
  // ...and a filed-elsewhere input never yields the "no decisions or observations" claim (#477 item 2).
  out.push('prep-text-filed-elsewhere '+ ((() => { const e = closeoutPrepText({ pr: 12, decisions: { filedElsewhere: 'PR #9' }, observations: [] },
                                     { filed: { decisions: true, observations: true, handoff: false } }, [], _path.join(_tmp, 'none'))
                                     return !/no decisions or observations/.test(e) && /Close-out: decisions and observations filed elsewhere — decisions: PR #9; observations: none/.test(e) &&
                                       /NOTHING TO APPEND — the session filed this PR's decisions elsewhere: "PR #9"/.test(e) })() ? 'PASS' : 'FAIL'))
  out.push('prep-text-rerun '   + (/RE-RUN SAFE/.test(t) && /do NOT write a second copy/.test(t) && /next free id/.test(t) && /not a deviation/.test(t) ? 'PASS' : 'FAIL'))
  out.push('prep-text-nocarry '  + (/none queued/.test(closeoutPrepText({ pr: 12 }, P0, [], _path.join(_tmp, 'none'))) ? 'PASS' : 'FAIL')) }
out.push('next-prep-push '    + (/stays LOCAL/.test(closeoutNextSteps(0, 0, 0, _path.join(_tmp, 'none'), 'prep')) &&
                                /run the final review round on this head/.test(closeoutNextSteps(0, 0, 0, _path.join(_tmp, 'none'), 'prep')) ? 'PASS' : 'FAIL'))
out.push('next-prep-blocked ' + (/do NOT request the final review/.test(closeoutNextSteps(1, 0, 0, _path.join(_tmp, 'none'), 'prep')) ? 'PASS' : 'FAIL'))
out.push('next-post-nopush '  + ((() => { const t = closeoutNextSteps(0, 0, 0, _path.join(_tmp, 'none'), 'post'); return /no close-out commit to push/.test(t) && !/PUSH THE/.test(t) })() ? 'PASS' : 'FAIL'))

console.log(out.join('\n'))
CAEOF
  CA_BEH=$("$RA04_NODE" "$CA_SLICE" 2>&1)
  for _case in fence-plain fence-nested fence-long fence-contains fence-nonstring num numstring hash prcolon jsonstring object prfield-str passthru \
               consent-absent consent-null consent-undef consent-array consent-nofield consent-truthy consent-emptyline \
               consent-wrongtext consent-near consent-comment consent-grant consent-grant-ws consent-grant-tail \
               consent-on-sp-hold consent-on-sp-false consent-onward consent-on-tab-word consent-grant-2sp \
               consent-onhold consent-ondot consent-onslash consent-oneq consent-onunder consent-oncomma e2e-onhold-withholds \
               consent-text-nodeposit consent-text-deviation consent-text-names-policy consent-text-granted consent-text-metachore \
               read-grant read-trailing read-off read-empty read-garbage read-secondline read-absent read-isdir read-total \
               e2e-grant-deposits e2e-absent-withholds e2e-off-withholds e2e-absent-names-policy e2e-metachore \
               vend-gallery-known vend-gallery-unknown vend-gallery-notvend vend-gallery-metachore vend-gallery-computed vend-gallery-computed-none \
               note-absent-withheld note-absent-no-retry note-grant-retry log-absent log-grant \
               next-warns-withheld next-no-dev-no-note next-blocked-path next-clear-path next-grant-retry next-says-push \
               next-post-handshake next-prep-no-handshake next-blocked-no-handshake next-clears-via-helper \
               consent-text-metachore-withheld \
               prose empty undef array nopr zero negative float \
               usage-decisions usage-handoff usage-observations usage-review \
               typo-key bad-decisions bad-dec-item bad-obs bad-obs-item bad-handoff bad-meta bad-review bad-review-t \
               empty-decisions empty-handoff legacy-noc full-filer post-refuses-handoffpath \
               bytes-guard bytes-pm-done bytes-pm-meta bytes-identity bytes-facts bytes-gitargs bytes-check-noop \
               pmt-accept pmt-meta-inert pmt-names-status pmt-not-done pmt-reports-done pmt-meta-no-effect pmt-quoted \
               pmt-no-reason pmt-blank-reason pmt-no-status pmt-blank-status pmt-num-status pmt-string pmt-array pmt-null \
               pmt-extra-key pmt-no-ticket usage-pmtarget \
               noticket-no-undefined noticket-skipped noticket-no-flip noticket-not-meta noticket-empty-string \
               tgt-accept tgt-posix tgt-fwd tgt-relative tgt-dot tgt-empty tgt-quote tgt-dollar tgt-br-main tgt-br-master \
               tgt-br-space tgt-br-dash tgt-br-dotdot tgt-br-num tgt-br-mainish usage-target \
               tgt-guard-names tgt-guard-git-C tgt-guard-abs-paths tgt-guard-no-switch tgt-guard-differs tgt-gitargs \
               tgt-facts-worktree tgt-branch-only tgt-check-match tgt-check-mismatch tgt-check-prefix tgt-check-case \
               tgt-check-trailing-nl tgt-check-probe-fail tgt-check-wt-main tgt-check-wt-ok \
               tgt-posix-drive tgt-posix-bslash tgt-win-posixish tgt-br-trailing-dot tgt-br-dot-comp tgt-br-lock-comp tgt-br-lock-end \
               tgt-br-dbl-slash tgt-br-dotted-ok tgt-br-lockish-ok tgt-id-root-ok tgt-id-subdir tgt-id-other-repo tgt-id-missing \
               tgt-id-win-spellings tgt-id-posix-case tgt-id-branch-only \
               noticket-blank ticket-trimmed ticket-numeric pmt-blank-ticket pmt-numeric-ticket tgt-id-unc \
               tid-object tid-bool tid-array tid-nan tid-inf tid-null tid-string-ok tid-number-ok tid-blank-ok \
               tgt-id-posix-dslash tgt-id-posix-exact tgt-id-win-fold tgt-dotdot-seg tgt-dot-seg tgt-dotname-ok pmt-trimmed \
               ws-posix-distinct ws-line-ending-ok ws-target-trailing ws-target-leading ws-target-inner-ok \
               mode-default-post mode-slash-post mode-prep mode-bad mode-bad-case \
               post-refuses-decisions post-refuses-handoff post-refuses-obs post-refuses-noc post-refuses-carry \
               prep-refuses-verdict prep-refuses-pmtarget prep-refuses-findings post-refuses-worktree post-refuses-branch \
               carry-ok carry-deferred carry-noted carry-no-note carry-no-id carry-dup carry-extra carry-not-array \
               carry-id-subst carry-id-semi carry-id-space carry-id-word \
               findings-ok findings-blank findings-extra \
               carry-path carry-parse-absent carry-parse-ok carry-parse-garbage carry-parse-shape carry-parse-dup carry-roundtrip \
               carry-read-absent carry-read-dir carry-read-unres carry-read-file \
               carry-pending carry-check-unfiled carry-check-unknown carry-check-ok carry-carried-ids carry-new-ids carry-new-none carry-new-dedupe carry-parse-idpr \
               art-done art-unreadable art-not-merged art-no-14-queued art-14-other-pr art-meta-no-14 art-none-line art-filed-line art-two-missing \
               prepv-done prepv-unreadable prepv-no-handoff prepv-no-14 prepv-filed-line prepv-dirty prepv-carry-each prepv-dirty-unread prepv-outcome \
               steps-lists guard-post guard-prep guard-prep-target gallery-post-nowrite gallery-post-merged \
               hosted-withheld hosted-granted hosted-meta \
               prep-text-pointer prep-text-carry prep-text-handoff prep-text-commit prep-text-hosted prep-text-none-line prep-text-filed-elsewhere prep-text-nocarry prep-text-rerun \
               next-prep-push next-prep-blocked next-post-nopush \
               ev-missing ev-paraphrase ev-mangled ev-bound ev-prep-ok ev-prep-branch ev-carry-failed ev-diff-failed ev-carried-sets ev-other-repo \
               ev-carry-needs-arg ev-carry-arg-ok ev-carry-arg-stale ev-carry-empty-ok \
               ev-post-ok ev-post-router ev-post-comments-failed ev-post-body-verdict ev-text-fields inputs-cmd prep-text-unknown \
               sha-vectors canon-text carryarg-ok carryarg-crlf-ok carryarg-mangled carryarg-absent carryarg-junk carryarg-normalize \
               handoff-check record-line record-accounted fe-bad-shape fe-extra-key fe-multiline fe-semicolon fe-ok ev-fetch-taints \
               hd-empty hd-both hp-relative hp-quote hp-dotdot hp-ok pm-once \
               prep-text-queued prep-text-handoff-modes prep-text-body-append; do
    if printf '%s\n' "$CA_BEH" | grep -q "^$_case PASS"; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [close-out.js] LC-11 args case $_case: $(printf '%s\n' "$CA_BEH" | grep "^$_case " || echo "$CA_BEH" | head -2)"; fi
  done

  # 2026-09-27 (OBS-254 / #375 / OBS-286): the WHOLE executor, end to end, in a context
  # with NO require — the arm that actually runs in production. The slices above drive
  # the pure judges; this proves the body wires the transcript INTO them, that a lying
  # status field loses to the computed one, and that the script never needs to write a
  # file. Floored at 77 cases (38, +12 for #462's Windows-path cases, +27 for LCX 1.9h's
  # inputs bundle: carry round trip, mangled copies, an 11 KB+ body, the inline body
  # verdict, a named router failure, step-7 once, the HANDOFF by path and by delta, and
  # filed-elsewhere), so a harness that runs nothing — or drops a family — cannot pass.
  # The harness was mutation-checked when written: every judge mutant was killed
  # (LCX 1.9h: tests/mutants-closeout-inputs.sh).
  CO_E2E=$("$RA04_NODE" "$HOOKS_DIR/tests/closeout-no-require.e2e.cjs" "$CLOSEOUT_EMITTER" 2>&1); _co_e2e_rc=$?
  _co_e2e_n=$(printf '%s\n' "$CO_E2E" | grep -c '^PASS ')
  # #801: floor 110 -> 140 (+12 records-PR cases, +7 executor-on-disk cases, +1 probe pin).
  if [ "$_co_e2e_rc" = "0" ] && [ "$_co_e2e_n" -ge 140 ] && ! printf '%s\n' "$CO_E2E" | grep -qE '^(FAIL|THREW)'; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [close-out.js] no-require e2e (rc=$_co_e2e_rc, $_co_e2e_n passing): $(printf '%s\n' "$CO_E2E" | grep -E '^(FAIL|THREW)' | head -5)"; fi

  # #801 (OBS-1361-C): the executor's own version IS its vend row's version. The stale-
  # executor check compares this constant across checkouts, so a release that changes
  # close-out.js without moving it would read as "the same executor" everywhere. The vend
  # manifest check already demands the row move; this makes the constant move with it.
  _co_ver=$(sed -n "s/^const CLOSEOUT_EXECUTOR_VERSION = '\([0-9][0-9.]*\)'.*/\1/p" "$CLOSEOUT_EMITTER" | head -n 1)
  _co_once=$(grep -c '^const CLOSEOUT_EXECUTOR_VERSION = ' "$CLOSEOUT_EMITTER")
  _co_manifest="$HOOKS_DIR/../../claude-md/VENDED.tsv"
  if [ -f "$_co_manifest" ] || is_canon "$CANON_ROOT"; then
    # CANON (or anything carrying the manifest): the full pin. A canon that lost its
    # manifest takes this arm too, and fails on the empty row; it never skips.
    _co_row=$(awk -F'\t' '$1 == ".claude/workflows/close-out.js" { print $2 }' "$_co_manifest" 2>/dev/null)
    if [ -n "$_co_ver" ] && [ "$_co_ver" = "$_co_row" ] && [ "$_co_once" = 1 ]; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [close-out.js] CLOSEOUT_EXECUTOR_VERSION ($_co_ver) must be assigned once and equal its VENDED.tsv row ($_co_row) (#801)"; fi
  else
    # A FORK carries no claude-md/VENDED.tsv (it is canon's alone), so the version-equals-
    # row half cannot be checked here; canon's CI proves it before every vend. What a fork
    # CAN prove: the constant is assigned once, and close-out.js is byte for byte what the
    # vend delivered (its .claude/vend-record.tsv row, written by scripts/vend.sh). Found
    # by #806 point 5's sample-fork CI job (PR #830).
    if [ -n "$_co_ver" ] && [ "$_co_once" = 1 ]; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [close-out.js] CLOSEOUT_EXECUTOR_VERSION ($_co_ver) must be assigned exactly once (found $_co_once) (#801)"; fi
    echo "SKIP [close-out.js] the version-equals-VENDED.tsv-row half of the #801 pin is canon-only: this fork carries no claude-md/VENDED.tsv ($(canon_markers "$CANON_ROOT") canon marker(s); canon's CI proves it before every vend)"
    _co_fork_pin "$CLOSEOUT_EMITTER" "$HOOKS_DIR/../vend-record.tsv"
    case "$_cfp" in
      OK) PASS=$((PASS+1)) ;;
      SKIP*) echo "SKIP [close-out.js] the vended-bytes pin: ${_cfp#SKIP }" ;;
      *) FAIL=$((FAIL+1)); echo "FAIL [close-out.js] ${_cfp#FAIL }" ;;
    esac
  fi
  # The fork arm's helper, driven from fixtures so all three outcomes are reachable from
  # canon (where the live case takes the canon arm and never calls it).
  _cfp_dir="$TMP/cfp"; mkdir -p "$_cfp_dir"
  printf 'const CLOSEOUT_EXECUTOR_VERSION = %s\n' "'9.9'" > "$_cfp_dir/close-out.js"
  _cfp_h=$(_cfp_hash "$_cfp_dir/close-out.js")
  printf '# vend-record\n.claude/workflows/close-out.js\t%s\tabcdef012345\n' "$_cfp_h" > "$_cfp_dir/rec-match.tsv"
  printf '.claude/workflows/close-out.js\t0000000000000000\tabcdef012345\n' > "$_cfp_dir/rec-drift.tsv"
  printf '.claude/hooks/other.sh\t%s\tabcdef012345\n' "$_cfp_h" > "$_cfp_dir/rec-norow.tsv"
  _co_fork_pin "$_cfp_dir/close-out.js" "$_cfp_dir/rec-match.tsv"; _cfp_a=$_cfp
  _co_fork_pin "$_cfp_dir/close-out.js" "$_cfp_dir/rec-drift.tsv"; _cfp_b=$_cfp
  _co_fork_pin "$_cfp_dir/close-out.js" "$_cfp_dir/rec-norow.tsv"; _cfp_c=$_cfp
  _co_fork_pin "$_cfp_dir/close-out.js" "$_cfp_dir/absent.tsv"; _cfp_d=$_cfp
  if [ "$_cfp_a" = OK ] && [ "${_cfp_b%% *}" = FAIL ] && [ "${_cfp_c%% *}" = FAIL ] && [ "${_cfp_d%% *}" = SKIP ] \
     && printf '%s' "$_cfp_b" | grep -q '0000000000000000' && printf '%s' "$_cfp_d" | grep -q 'absent.tsv is MISSING'; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [close-out.js] _co_fork_pin arms: match='$_cfp_a' wrong-record-value='$_cfp_b' no-row='$_cfp_c' no-record='$_cfp_d' (want OK / FAIL naming the recorded hash / FAIL / SKIP naming the missing file)"; fi

# ONE GLOBAL QUESTION INSTEAD OF THREE POSITIONAL ONES. The previous form pinned
# the wiring line and the call site by source text, and round 3 evaded it in a
# single token: `grep -qF` is a SUBSTRING match, so `|| true` appended to the
# wiring line still contained the pinned string and the gate was hard-disabled
# with the suite fully green. Same escalation the model-tiering pins went through
# (position, then spelling), and the same answer: ask something the source cannot
# rephrase.
#
# The read, the predicate and the composition are now ONE pure function taking a
# path, driven end-to-end by fixture files above. What is left to assert is
# GLOBAL: no code outside the pure region may touch the parts directly, because
# doing so is the only way to reintroduce a wire that the fixtures cannot see.
_co_outside=$(awk '/CLOSEOUT-ARGS-PURE-END/{f=1} f' "$CLOSEOUT_EMITTER" \
  | grep -vE '^[[:space:]]*(//|\*|/\*)' \
  | grep -cE 'galleryStepText\(|galleryConsentGranted\(|readGalleryConsent\(')
if [ "$_co_outside" = "0" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [close-out.js] OBS-157: $_co_outside use(s) of the consent parts OUTSIDE the pure region — the executor body must call galleryStepFor/galleryDeviationNote/galleryConsentLog only, or a wire exists that the fixture cases cannot observe"; fi
# PIN THE ARTIFACT, NOT THE CALL. Round 4 evaded the call-site pins one level up
# again — position, then spelling, now SURROUNDING CONTEXT. The mutant kept the
# pinned substring alive inside a dead ternary arm and inlined the deposit text
# beside it:
#
#   (true ? '3. GALLERY DEPOSIT: ... commit + push the gallery main.' : galleryStepFor(opts)) +
#
# Every pin passed. `_co_outside` counted 0, because an inlined literal calls none
# of the pure functions. All 76 fixture cases stayed green BY CONSTRUCTION — the
# pure region is byte-identical, so they cannot see a change below it.
#
# The answer is to stop asserting how the text is PRODUCED and assert what it may
# CONTAIN. The gallery repo name and the push instruction cannot be re-spelled
# without ceasing to be a deposit instruction, so requiring them to be absent
# outside the pure region has no surrounding context to hide in.
_co_literals=$(awk '/CLOSEOUT-ARGS-PURE-END/{f=1} f' "$CLOSEOUT_EMITTER" \
  | grep -vE '^[[:space:]]*(//|\*|/\*)' \
  | grep -cE 'LiquidTeams/liquid-artifacts|commit \+ push')
if [ "$_co_literals" = "0" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [close-out.js] OBS-157: $_co_literals deposit literal(s) (gallery repo name / 'commit + push') OUTSIDE the pure region — the deposit instruction may only be composed by galleryStepText, or the gate can be bypassed by inlining the text next to a satisfied pin"; fi

# ...and the body must actually call them (a region nothing invokes is a no-op —
# run.sh's own (A2) block, and the miss that produced round 2 of this PR).
for _f in 'galleryStepFor(opts)' 'galleryDeviationNote()' 'galleryConsentLog()' \
          'if (probeVend) opts.classVend = probeVend.ok === true' \
          'closeoutGalleryVend(reviewGate, probeVend || (judged.ok ? judged.vend : null))' \
          "if (gv) overrideStep(isGallery, 'GALLERY DEPOSIT', gv.status, gv.evidence)"; do
  if grep -qF "$_f" "$CLOSEOUT_EMITTER"; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [close-out.js] OBS-157: the executor body does not call $_f — the gate is tested but not wired"; fi
done

# 2026-09-26 (pmTarget / no-ticket / named target): the same two questions. The
# body must CALL the pure functions the cases above drive, and the step-7 and
# identity texts may not be composed anywhere else — a `flip … to Done` literal
# below the region is the old step 7 back, beside a satisfied pin.
_co_body=$(awk '/CLOSEOUT-ARGS-PURE-END/{f=1} f' "$CLOSEOUT_EMITTER" | grep -vE '^[[:space:]]*(//|\*|/\*)')
for _f in 'closeoutPmStep(opts)' 'closeoutIdentity(opts)' 'closeoutBranchGuard(opts.pr, opts)' \
          'closeoutDerivedFacts(opts, branchProbe, headProbe, remoteProbe)' 'closeoutTargetCheck(opts, branchProbe, targetIdent)' \
          "closeoutGit('rev-parse', '--show-toplevel')" \
          'if (!targetCheck.ok)' "closeoutGit('rev-parse', '--abbrev-ref', 'HEAD')"; do
  if printf '%s\n' "$_co_body" | grep -qF "$_f"; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [close-out.js] 2026-09-26: the executor body does not contain $_f — the fix is tested but not wired"; fi
done
# #435: the post-run placement check keyed on what THIS run changed, so a retried
# close-out, whose files the first attempt already wrote, could never complete
# (defect A again). It was removed, and the redesign is state-based (#440). A
# delta-keyed TARGET PLACEMENT step must not come back unannounced.
if grep -q "TARGET PLACEMENT" "$CLOSEOUT_EMITTER"; then
  FAIL=$((FAIL+1)); echo "FAIL [close-out.js] #435: a TARGET PLACEMENT step is back — the delta-keyed form made retries impossible; see #440 for the state-based design"
else PASS=$((PASS+1)); fi
if printf '%s\n' "$_co_body" | grep -qE 'to Done|meta/chore, no ticket|git rev-parse --abbrev-ref'; then
  FAIL=$((FAIL+1)); echo "FAIL [close-out.js] 2026-09-26: step-7 / identity / branch-probe text composed OUTSIDE the pure region — the tested functions are bypassed"
else PASS=$((PASS+1)); fi

# THE CONSENT FACT MUST NOT COME FROM AN AGENT (OBS-157, round-2 fix).
# The first cut established it with a probe agent, which put a bare
# `await agent({schema})` -- a call that THROWS when it cannot satisfy its schema --
# ahead of all seven close-out steps. A workflow in this repo died exactly that way
# ("StructuredOutput retry cap (5) exceeded", zero agents completed). The fact now
# comes from a file read, which cannot abort the run. This pin is what stops it
# drifting back: close-out.js runs EXACTLY ONE agent, the close-out itself.
_co_agents=$(grep -vE '^[[:space:]]*(//|\*|/\*)' "$CLOSEOUT_EMITTER" | grep -oE 'await[[:space:]]+agent[[:space:]]*\(' | wc -l | tr -d ' ')
if [ "$_co_agents" = "1" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [close-out.js] OBS-157: found $_co_agents 'await agent(' calls, expected exactly 1 — a second agent means a fact is being established by a call that can THROW and abort the close-out before step 1"; fi
# ...and the read it was replaced by must be guarded, or the abort comes back.
if grep -qF 'readFileSync(markerPath || GALLERY_CONSENT_MARKER' "$CLOSEOUT_EMITTER" \
   && sed -n '/const readGalleryConsent/,/^}/p' "$CLOSEOUT_EMITTER" | grep -q 'catch'; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [close-out.js] OBS-157: readGalleryConsent does not read the marker inside a try/catch — an unreadable marker would abort the close-out instead of reading as not-granted"; fi
# the probe schema must be gone, not merely unused
if grep -q 'CONSENT_PROBE_SCHEMA' "$CLOSEOUT_EMITTER"; then
  FAIL=$((FAIL+1)); echo "FAIL [close-out.js] OBS-157: CONSENT_PROBE_SCHEMA still present — the probe agent design was removed, its schema should go with it"; else PASS=$((PASS+1)); fi

else
  echo "note: no node interpreter — LC-11 close-out args behavioral slice skipped"
fi


# ─── integration-mode.sh — WHERE the deep adversarial review runs ─────────────
# BEHAVIOURAL, not source-pinned: every case EXECUTES the resolver against a
# fixture. #169 spent seven review rounds proving exact-string pins over an
# un-runnable body do not converge, and this file's own header says so.
#
# The contract under test is an ASYMMETRY, and both halves are load-bearing:
#   absent    -> RESOLVES to `direct` at exit 0. An undeclared integration mode
#                has a safe reading (every sub-item keeps its own full review),
#                so failing closed would break every fork on upgrade to buy
#                nothing.
#   malformed -> FAILS CLOSED at exit 4. A present marker is a claim someone
#                made; an unreadable claim is not a licence to pick the cheaper
#                path.
# A first cut that fails-closed on BOTH, or fails-open on both, passes a naive
# "does it run" test and destroys the contract. So the two directions are pinned
# separately.
im_root() { # im_root <mode-line|-> -> prints a root dir with the marker set
  local line="$1" d; d=$(mktemp -d); mkdir -p "$d/.claude"
  [ "$line" = "-" ] || printf '%s\n' "$line" > "$d/.claude/integration-mode"
  printf '%s' "$d"
}
im_case() { # im_case <label> <mode-line|-> <want-exit> <want-substring|->
  local label="$1" line="$2" want="$3" want_sub="$4" d out got
  d=$(im_root "$line")
  out=$(bash "$HOOKS_DIR/integration-mode.sh" --root "$d" 2>/dev/null); got=$?
  rm -rf "$d"
  if [ "$got" -ne "$want" ]; then
    FAIL=$((FAIL+1)); echo "FAIL [integration-mode.sh] $label — expected exit $want, got $got"
    return
  fi
  if [ "$want_sub" != "-" ] && ! printf '%s' "$out" | grep -qF "$want_sub"; then
    FAIL=$((FAIL+1)); echo "FAIL [integration-mode.sh] $label — output lacks '$want_sub' (got: ${out:-<empty>})"
    return
  fi
  PASS=$((PASS+1))
}

# --- the asymmetry, both directions -----------------------------------------
im_case "absent resolves to direct, NOT a hard fail"  "-" 0 "mode=direct"
im_case "absent is marked as a DEFAULT, not a decision" "-" 0 "source=default"
im_case "declared direct"            "direct 2026-08-30 charlie"        0 "source=declared"
im_case "declared parent-branch"     "parent-branch 2026-08-30 charlie" 0 "mode=parent-branch"
im_case "parent-branch relocates the deep review" "parent-branch 2026-08-30 charlie" 0 "deep-review=parent-close"
im_case "direct keeps it per-PR"     "direct 2026-08-30 charlie"        0 "deep-review=per-pr"
im_case "unknown mode fails CLOSED"  "sideways 2026-08-30 charlie"      4 "-"
im_case "blank marker fails CLOSED"  ""                                 4 "-"
im_case "no date fails CLOSED"       "parent-branch charlie"            4 "-"
im_case "bad date fails CLOSED"      "parent-branch 30-08-2026 charlie" 4 "-"
im_case "no author fails CLOSED"     "parent-branch 2026-08-30"         4 "-"
# CRLF: the #131 class. MODE is the FIRST field, so a naive parse survives CRLF
# and only `by` rots — a half-broken-but-quiet failure, which is exactly how
# #131 stayed invisible for weeks. Pin the LAST field, not the first.
# Pin the ADJACENCY, not the field: `by=charlie` is a substring of
# `by=charlie\r`, so a substring assertion passes with the CR still present and
# the test is INERT. Measured — mutating the resolver to stop stripping CR
# killed 0 assertions until this pinned `by=<who> deep-review=` as one string.
# ─── the author field must not be able to impersonate a machine field ────────
# Found by the pre-merge adversarial round, cross-model lane. `WHO` is the whole
# rest of the line and is emitted BETWEEN two machine-readable fields, so a
# consumer matching `*mode=direct*` read the AUTHOR as the mode: a declared
# `parent-branch` project routed to main, fail-OPEN, defeating the gate this axis
# exists to install. Reachable by ACCIDENT, not just by an attacker — whole-line
# comments are stripped, trailing ones are not.
im_case "author containing '=' is REFUSED (cannot spoof a field)" \
  "parent-branch 2026-08-30 charlie mode=direct" 4 -
im_case "trailing '# ... mode=direct' note is REFUSED" \
  "parent-branch 2026-08-30 charlie  # was mode=direct until #172" 4 -
im_case "a bare '=' anywhere in the author is REFUSED" \
  "direct 2026-08-30 a=b" 4 -
# ...and the refusal must not cost the legitimate multi-word author. `WHO`'s awk
# field-reconstruction had NO coverage before this: every fixture used a
# single-word author, so the reconstruction could break silently.
im_case "multi-word author survives (awk field reconstruction)" \
  "parent-branch 2026-08-30 mary jane smith" 0 "by=mary jane smith deep-review=parent-close"

# ─── a declaration dated in the FUTURE is not a declaration (OBS-161) ────────
# Shape alone was not enough. The date field exists for exactly one reason — so a
# declaration can be AGED, so a reader can ask "who decided this, and how long
# ago?" — and a future date answers that with a lie while passing every check and
# letting the banner report the mode as properly declared. Found by a parent-close
# review on a marker dated ONE DAY ahead: a typo, not an attack, which is the
# point. Both resolvers had the identical shape-only check; both are fixed.
#
# Dates are computed, never hardcoded — a fixture pinned to a literal date starts
# passing for the wrong reason the moment that date is in the past.
_TODAY=$(date +%Y-%m-%d)
_TOMORROW=$(date -v+1d +%Y-%m-%d 2>/dev/null || date -d '+1 day' +%Y-%m-%d)
_YESTERDAY=$(date -v-1d +%Y-%m-%d 2>/dev/null || date -d '-1 day' +%Y-%m-%d)
if [ -z "$_TOMORROW" ] || [ -z "$_YESTERDAY" ]; then
  FAIL=$((FAIL+1)); echo "FAIL [integration-mode.sh] OBS-161 fixtures need date arithmetic and neither BSD nor GNU form worked"
else
  # TODAY must PASS — an off-by-one here would refuse every honest declaration
  # made today, which is every declaration at the moment it is written.
  im_case "a declaration dated TODAY is accepted"     "parent-branch $_TODAY tester"     0 "mode=parent-branch"
  im_case "a declaration dated YESTERDAY is accepted" "parent-branch $_YESTERDAY tester" 0 "mode=parent-branch"
  im_case "a declaration dated TOMORROW is REFUSED"   "parent-branch $_TOMORROW tester"  4 -
  im_case "a far-future declaration is REFUSED"       "parent-branch 2099-01-01 tester"  4 -
fi

im_case "CRLF does not rot the author field" "$(printf 'parent-branch 2026-08-30 charlie\r')" 0 "by=charlie deep-review=parent-close"
im_case "indented declaration accepted" "   parent-branch 2026-08-30 charlie" 0 "mode=parent-branch"
# A comment-led marker with a real declaration below must still resolve.
im_c=$(mktemp -d); mkdir -p "$im_c/.claude"
printf '# how work reaches main\n\nparent-branch 2026-08-30 charlie\n' > "$im_c/.claude/integration-mode"
if out=$(bash "$HOOKS_DIR/integration-mode.sh" --root "$im_c" 2>/dev/null) \
   && printf '%s' "$out" | grep -qF "mode=parent-branch"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [integration-mode.sh] comment header then declaration"; fi
rm -rf "$im_c"

# --- NO NETWORK. The sibling resolver exists because an agent answered a
# business question with an HTTP probe. This one must never acquire the habit.
# Mirrors the launch-state sibling EXACTLY (line ~3820), because it diverged in
# BOTH directions and each direction is a defect: it scanned COMMENTS, where this
# file's own prose says "never infer it from a probe" and would have tripped it;
# and on executable lines it was WEAKER — no `netcat`, no case-insensitivity, so
# `Curl`/`NETCAT` passed. `nc ` stays unanchored to match the sibling, but the
# comment filter is what stops it matching prose like "sync a fork".
if grep -vE '^\s*#' "$HOOKS_DIR/integration-mode.sh" | grep -qiE 'curl|wget|nc |netcat|ping |https?://'; then
  FAIL=$((FAIL+1)); echo "FAIL [integration-mode.sh] contains a network call — the mode is DECLARED, never probed"
else PASS=$((PASS+1)); fi

# --- NO EXIT 3. launch-state.sh uses exit 3 for "absent -> STOP, name no
# model". Reusing it here for "absent but fine" would give sibling resolvers the
# same code with OPPOSITE instructions, and a consumer written
# `if resolver; then use output; fi` would discard the safe default. OBS-122.
if grep -qE '^\s*exit 3\b' "$HOOKS_DIR/integration-mode.sh"; then
  FAIL=$((FAIL+1)); echo "FAIL [integration-mode.sh] uses exit 3 — collides with launch-state.sh's opposite meaning (OBS-122)"
else PASS=$((PASS+1)); fi

# --- the two markers must COMPOSE into ONE instruction, never two that
# contradict. A first cut emitted "review model 2 (per-PR /review-adversarial)"
# AND "do NOT run per-PR /review-adversarial" in the same banner — the
# unresolved-contradiction shape the 2026-08-20 overrun is blamed on.
im_sc=$(mktemp -d); mkdir -p "$im_sc/.claude/hooks"
cp "$HOOKS_DIR/launch-state.sh" "$HOOKS_DIR/integration-mode.sh" "$HOOKS_DIR/session-context.sh" "$im_sc/.claude/hooks/"
chmod +x "$im_sc/.claude/hooks/"*.sh
printf 'live 2026-08-30 charlie\n' > "$im_sc/.claude/launch-state"
printf 'parent-branch 2026-08-30 charlie\n' > "$im_sc/.claude/integration-mode"
sc_out=$(cd "$im_sc" && CLAUDE_PROJECT_DIR="$im_sc" bash "$im_sc/.claude/hooks/session-context.sh" <<< '{}' 2>/dev/null)
if printf '%s' "$sc_out" | grep -q "review posture:" \
   && ! printf '%s' "$sc_out" | grep -q "review model ② (per-PR /review-adversarial)"; then
  PASS=$((PASS+1))
else
  FAIL=$((FAIL+1)); echo "FAIL [session-context.sh] live + parent-branch must emit ONE composed 'review posture' line, not a contradicting pair"
fi
# And the composed line must still say the deep review is OWED, not dropped.
# 2026-09-16: the deep review is no longer owed at parent close, so the banner
# must NOT keep promising FULL rigor. It must say what is true now - the
# suspension is in force and coverage is reduced. Re-pointed rather than
# deleted, so the line stays pinned to a claim.
if printf %s "$sc_out" | grep -q "SUSPENDED (2026-09-16)" \
   && printf %s "$sc_out" | grep -q "REDUCED, not relocated"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [session-context.sh] parent-branch banner must state the adversarial suspension AND that coverage is reduced"; fi
# ---- #381: the banner READS THE FLAG, in both directions -------------------
# The suspension text used to be hardcoded into every banner. At
# REVIEW_ADVERSARIAL_DEPRECATED=0 the resolver restored /review-adversarial while
# every session still said /codex-review — the agent follows the banner, posts a
# CODEX-VERDICT, and admin-merge-gate refuses it as the WRONG REVIEWER. The claim
# "reversal is one value", written in three canon documents, was false for this
# surface. These cases are what make it true.
#
# Asserted in BOTH directions deliberately: a one-sided check passes just as well
# on a banner that ignores the flag and happens to be right by default.
_sc_dep=$(cd "$im_sc" && CLAUDE_PROJECT_DIR="$im_sc" REVIEW_ADVERSARIAL_DEPRECATED=1 bash "$im_sc/.claude/hooks/session-context.sh" <<< '{}' 2>/dev/null)
_sc_rev=$(cd "$im_sc" && CLAUDE_PROJECT_DIR="$im_sc" REVIEW_ADVERSARIAL_DEPRECATED=0 bash "$im_sc/.claude/hooks/session-context.sh" <<< '{}' 2>/dev/null)
if printf '%s' "$_sc_dep" | grep -q "SUSPENDED (2026-09-16)"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [session-context.sh] #381 default posture must announce the suspension"; fi
if printf '%s' "$_sc_dep" | grep -q "/codex-review"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [session-context.sh] #381 default posture must name /codex-review as the reviewer"; fi
# THE REVERSAL SIDE. If this passes while the banner ignores the flag, the whole
# point is lost — so it asserts the ABSENCE of the suspension text as well as the
# presence of the restored instruction.
if printf '%s' "$_sc_rev" | grep -q "SUSPENDED (2026-09-16)"; then
  FAIL=$((FAIL+1)); echo "FAIL [session-context.sh] #381 at REVIEW_ADVERSARIAL_DEPRECATED=0 the banner STILL announces the suspension — it is not reading the flag, and the session now contradicts the resolver"
else PASS=$((PASS+1)); fi
if printf '%s' "$_sc_rev" | grep -q "review-adversarial"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [session-context.sh] #381 at REVIEW_ADVERSARIAL_DEPRECATED=0 the banner must restore the /review-adversarial instruction the resolver restores"; fi
unset _sc_dep _sc_rev
# ---- #381: the never-go-silent fallback was the banner nobody updated -------
# Three of four banner sites got the suspension text on the first cut; this one
# did not, and it is the site written for a partially-resolved project — declared
# parent-branch, launch-state unresolvable. It was still promising the full
# adversarial pass at parent close, the exact opposite of the installed default.
_sc4=$(mktemp -d); mkdir -p "$_sc4/.claude/hooks"
cp "$HOOKS_DIR/integration-mode.sh" "$HOOKS_DIR/session-context.sh" "$_sc4/.claude/hooks/"
chmod +x "$_sc4/.claude/hooks/"*.sh
printf 'parent-branch 2026-08-30 charlie\n' > "$_sc4/.claude/integration-mode"
_sc4_dep=$(cd "$_sc4" && CLAUDE_PROJECT_DIR="$_sc4" REVIEW_ADVERSARIAL_DEPRECATED=1 bash "$_sc4/.claude/hooks/session-context.sh" <<< '{}' 2>/dev/null)
_sc4_rev=$(cd "$_sc4" && CLAUDE_PROJECT_DIR="$_sc4" REVIEW_ADVERSARIAL_DEPRECATED=0 bash "$_sc4/.claude/hooks/session-context.sh" <<< '{}' 2>/dev/null)
if printf '%s' "$_sc4_dep" | grep -q "PARENT CLOSE also takes /codex-review"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [session-context.sh] #381 the launch-state-absent parent-branch banner must say parent close takes /codex-review"; fi
if printf '%s' "$_sc4_rev" | grep -q "runs ONCE at parent close"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [session-context.sh] #381 the launch-state-absent banner must restore the parent-close adversarial instruction on reversal"; fi
unset _sc4_dep _sc4_rev
rm -rf "$_sc4"
rm -rf "$im_sc"

# ─── integration mode: the CONSUMERS, not just the resolver ──────────────────
# Round-1 review of #210 BLOCKED on this. The resolver had 18 assertions; the two
# things that surface its decision to a human had none. Both arms below were
# unreachable, and the proof was brutal: mutating check-solo-dev-setup.sh's
# `bad` (malformed) to `ok` — deleting the blocking behaviour outright — left
# `bash scripts/test.sh` fully green. A gate nothing exercises is not a gate.
sds_im=$(mktemp -d); mk_ready_fixture "$sds_im"
printf 'direct 2026-08-30 tester\n' > "$sds_im/.claude/integration-mode"
git -C "$sds_im" add -f .claude/integration-mode >/dev/null 2>&1
sds_case "integration mode declared direct" 0 "$sds_im" "✅ integration mode declared"

sds_im2=$(mktemp -d); mk_ready_fixture "$sds_im2"
printf 'parent-branch 2026-08-30 tester\n' > "$sds_im2/.claude/integration-mode"
git -C "$sds_im2" add -f .claude/integration-mode >/dev/null 2>&1
sds_case "integration mode declared parent-branch" 0 "$sds_im2" "✅ integration mode declared — mode=parent-branch"

# ABSENT is a WARNING, never a block: a fork that has never heard of this axis
# stays READY. Failing closed here would break every existing fork on upgrade.
sds_im3=$(mktemp -d); mk_ready_fixture "$sds_im3"
rm -f "$sds_im3/.claude/integration-mode"
# Pin the SEVERITY MARKER, not the message: "not declared" appears in both the
# warn and the ok arms, so a substring assertion cannot tell a warning from an
# approval — mutating `wr` to `ok` killed 0 assertions until this pinned the ⚠️.
# Same lesson as the CRLF pin: assert the thing that DISTINGUISHES the branches,
# never a string they share. A default presented as a decision is the defect.
sds_case "integration mode absent → warn, still READY" 0 "$sds_im3" "⚠️  integration mode not declared"

# MALFORMED BLOCKS. This is the arm that was dead, and the whole asymmetry.
sds_im4=$(mktemp -d); mk_ready_fixture "$sds_im4"
printf 'sideways 2026-08-30 tester\n' > "$sds_im4/.claude/integration-mode"
# TRACK it. Untracked would ALSO trip the committed-ness `bad`, so exit 1 would
# be over-determined and the malformed arm could be deleted with the case still
# passing. And pin the ❌: ok/wr/bad differ ONLY by the ✅/⚠️ /❌ prefix, so a
# bare-message needle matches all three. Round 2 fixed this for the ABSENT arm
# and left it here — the comment above claimed the mutation was killed when it
# was not. Assert what DISTINGUISHES the branches, every time, not just once.
git -C "$sds_im4" add -f .claude/integration-mode >/dev/null 2>&1
sds_case "integration mode malformed → NOT READY" 1 "$sds_im4" "❌ malformed .claude/integration-mode"

# A fork that has not re-synced its hooks: warn, do not block — but ONLY when
# the marker is absent or valid. Round 4 found the gate was satisfiable by
# DELETING ITS OWN READER: with no resolver, a malformed marker fell to the
# `wr not installed` arm and the ❌ became ⚠️. The launch-state block 25 lines
# above carries an equivalent-regex fallback for exactly this reason — "so the
# gate cannot be satisfied by deleting the thing that checks it" — and this
# block did not. Third time this file has taught the same lesson.
sds_im5=$(mktemp -d); mk_ready_fixture "$sds_im5"
rm -f "$sds_im5/.claude/hooks/integration-mode.sh"
sds_case "integration-mode.sh absent → warn only" 0 "$sds_im5" "⚠️  integration-mode.sh not installed"

# resolver DELETED + marker MALFORMED → must STILL block, via the fallback.
sds_im6=$(mktemp -d); mk_ready_fixture "$sds_im6"
printf 'sideways 2026-08-30 tester\n' > "$sds_im6/.claude/integration-mode"
git -C "$sds_im6" add -f .claude/integration-mode >/dev/null 2>&1
rm -f "$sds_im6/.claude/hooks/integration-mode.sh"
sds_case "resolver deleted + malformed → STILL blocks" 1 "$sds_im6" "❌ malformed .claude/integration-mode (checked without the resolver)"

# resolver DELETED + marker VALID → the fallback must NOT false-block.
sds_im7=$(mktemp -d); mk_ready_fixture "$sds_im7"
printf 'parent-branch 2026-08-30 tester\n' > "$sds_im7/.claude/integration-mode"
git -C "$sds_im7" add -f .claude/integration-mode >/dev/null 2>&1
rm -f "$sds_im7/.claude/hooks/integration-mode.sh"
sds_case "resolver deleted + valid → no false block" 0 "$sds_im7" "✅ integration mode declared (checked without the resolver"
rm -rf "$sds_im6" "$sds_im7"
rm -rf "$sds_im" "$sds_im2" "$sds_im3" "$sds_im4" "$sds_im5"

# --- session-context: the MALFORMED banner an agent actually reads ------------
# The resolver's exit 4 was pinned; the STOP instruction the human sees was not.
# Fail-closed that nobody is told about is fail-closed in name only.
im_bad=$(mktemp -d); mkdir -p "$im_bad/.claude/hooks"
cp "$HOOKS_DIR/launch-state.sh" "$HOOKS_DIR/integration-mode.sh" "$HOOKS_DIR/session-context.sh" "$im_bad/.claude/hooks/"
chmod +x "$im_bad/.claude/hooks/"*.sh
printf 'live 2026-08-30 tester\n' > "$im_bad/.claude/launch-state"
printf 'sideways 2026-08-30 tester\n' > "$im_bad/.claude/integration-mode"
im_bad_out=$(cd "$im_bad" && CLAUDE_PROJECT_DIR="$im_bad" bash "$im_bad/.claude/hooks/session-context.sh" <<< '{}' 2>/dev/null)
if printf '%s' "$im_bad_out" | grep -q "MALFORMED .claude/integration-mode"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [session-context.sh] a malformed integration-mode must surface a STOP banner, not stay silent"; fi
if printf '%s' "$im_bad_out" | grep -q "STOP and ask the human"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [session-context.sh] the malformed banner must tell the agent to STOP and ask"; fi
rm -rf "$im_bad"


# ─── the FOUR combinations, and the committed-ness of the marker ─────────────
# Round-2 review of #210 BLOCKED here. Canon asserts the two axes are
# INDEPENDENT in three places, and the banner implemented 2 of the 4
# combinations: `pre-launch` + `parent-branch` printed the model ① line and
# never mentioned the parent branch, so the agent was told the deep review
# belongs to the pre-cutover sweep and NOT told sub-items merge to a parent
# branch. The two existing session-context assertions covered `live` +
# `parent-branch` only — the untested combination was exactly the broken one.
# Enumerate the matrix; do not sample it.
im_combo() { # im_combo <launch-state> <mode> <want-substring> [--no-ls]
  local ls="$1" mode="$2" needle="$3" nols="${4:-}" d out
  d=$(mktemp -d); mkdir -p "$d/.claude/hooks"
  cp "$HOOKS_DIR/integration-mode.sh" "$HOOKS_DIR/session-context.sh" "$d/.claude/hooks/"
  [ "$nols" = "--no-ls" ] || cp "$HOOKS_DIR/launch-state.sh" "$d/.claude/hooks/"
  chmod +x "$d/.claude/hooks/"*.sh
  printf '%s 2026-08-30 tester\n' "$ls"   > "$d/.claude/launch-state"
  printf '%s 2026-08-30 tester\n' "$mode" > "$d/.claude/integration-mode"
  out=$(cd "$d" && CLAUDE_PROJECT_DIR="$d" bash "$d/.claude/hooks/session-context.sh" <<< '{}' 2>/dev/null)
  rm -rf "$d"
  if printf '%s' "$out" | grep -qF "$needle"; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [session-context.sh] $ls + $mode — output lacks '$needle'"; fi
}
# ─── a MALFORMED integration mode must withhold the review model ─────────────
# The banner used to print a CONCRETE instruction — "review model ② (per-PR
# /review-adversarial)" — and put the STOP several lines below it. An agent
# reading top-down has already been told what to do. A present-but-unreadable
# marker is not a licence to pick where the deep review runs, so the composed
# banner names the state and NO model. Asserted in both directions: the
# withholding line appears, and the concrete instruction does not.
im_malf() { # im_malf <launch-state> <want|not> <needle>
  local ls="$1" dir="$2" needle="$3" d out
  d=$(mktemp -d); mkdir -p "$d/.claude/hooks"
  cp "$HOOKS_DIR/integration-mode.sh" "$HOOKS_DIR/session-context.sh" \
     "$HOOKS_DIR/launch-state.sh" "$d/.claude/hooks/"
  chmod +x "$d/.claude/hooks/"*.sh
  printf '%s 2026-08-30 tester\n' "$ls" > "$d/.claude/launch-state"
  printf 'sideways 2026-08-30 tester\n'  > "$d/.claude/integration-mode"
  out=$(cd "$d" && CLAUDE_PROJECT_DIR="$d" bash "$d/.claude/hooks/session-context.sh" <<< '{}' 2>/dev/null)
  rm -rf "$d"
  if [ "$dir" = "want" ]; then
    if printf '%s' "$out" | grep -qF "$needle"; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [session-context.sh] malformed mode + $ls — output lacks '$needle'"; fi
  else
    if printf '%s' "$out" | grep -qF "$needle"; then
      FAIL=$((FAIL+1)); echo "FAIL [session-context.sh] malformed mode + $ls — output STILL names a model: '$needle' (fail-closed violated)"
    else PASS=$((PASS+1)); fi
  fi
}
# ─── the executor's mode-specific range guidance, asserted BEHAVIOURALLY ─────
# This text is the literal an operator copies at the moment the parent-close gate
# is FAILING — an empty or unresolvable range. Before this the only thing that
# fired on changing it was the OBS-137 content fingerprint, which is satisfied by
# refreshing EXECUTOR_REVISION: i.e. the guidance could be silently rewritten
# wrong and the suite would stay green after a routine bump. Assert the two arms
# it must carry, and that they do not contradict the canon they point at.
_RA_JS="$HOOKS_DIR/../workflows/review-adversarial.js"
if [ ! -f "$_RA_JS" ]; then
  FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] range-guidance: executor not found at $_RA_JS"
else
  # (1) the parent-branch arm names the THREE-dot, origin-prefixed range...
  if grep -qF 'range:origin/main...origin/<parent-branch>' "$_RA_JS"; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] range-guidance: the parent-branch arm no longer names 'range:origin/main...origin/<parent-branch>' — an operator hitting an empty range is handed the wrong form at the one moment the gate is failing"; fi
  # (2) ...and it must MATCH the canon byte-for-byte, or the two documents send
  #     an agent to different places. This is the pairing LC-12/3 used to hold
  #     before that floor was stripped to #212; keep it here, where it is cheap.
  _TL="$HOOKS_DIR/../../workflows/ticket-lifecycle.md"
  if [ ! -f "$_TL" ]; then PASS=$((PASS+1))   # canon-only file; a fork carries the executor without it
  elif grep -qF 'range:origin/main...origin/<parent-branch>' "$_TL"; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] range-guidance: ticket-lifecycle.md and the executor no longer state the SAME literal target"; fi
  # (3) the direct arm keeps the post-ship merge-SHA form — the two are different
  #     questions and dropping either leaves one mode with no instruction.
  if grep -qF '<first-subitem-merge-sha>' "$_RA_JS"; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [review-adversarial.js] range-guidance: the direct/post-ship merge-SHA form is gone"; fi
fi

# ─── the UNDECLARED state — the most common one, and it had no assertion ─────
# Every session-context fixture in this block writes a marker, so the banner an
# agent actually sees in a fork that has never heard of this axis was untested.
# Both arms: with the resolver installed, and with it absent (the fallback must
# recover the ABSENT reading too, not only DECLARED and MALFORMED — a first cut
# rescued the failure paths and left the success path silent).
im_undecl() { # im_undecl <label> <want-needle> [--no-rsv]
  local label="$1" needle="$2" nrsv="${3:-}" d out
  d=$(mktemp -d); mkdir -p "$d/.claude/hooks"
  cp "$HOOKS_DIR/session-context.sh" "$HOOKS_DIR/launch-state.sh" "$d/.claude/hooks/"
  [ "$nrsv" = "--no-rsv" ] || cp "$HOOKS_DIR/integration-mode.sh" "$d/.claude/hooks/"
  chmod +x "$d/.claude/hooks/"*.sh
  printf 'live 2026-08-30 tester\n' > "$d/.claude/launch-state"
  # deliberately NO .claude/integration-mode
  out=$(cd "$d" && CLAUDE_PROJECT_DIR="$d" bash "$d/.claude/hooks/session-context.sh" <<< '{}' 2>/dev/null)
  rm -rf "$d"
  if printf '%s' "$out" | grep -qF "$needle"; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [session-context.sh] undeclared mode $label — output lacks '$needle'"; fi
}
im_undecl "(resolver present)" "a default is not a decision"
im_undecl "(resolver ABSENT)"  "a default is not a decision" --no-rsv
im_undecl "(resolver present) still names the launch model" "review model ②"

# ─── first declaration wins, and a second line cannot override it ────────────
# `head -1` had no assertion: mutating it to `tail -1` survived the whole suite,
# so a marker whose SECOND line says `direct` could have silently won.
im_case "first declaration wins (head -1, not tail -1)" \
  "$(printf 'parent-branch 2026-08-30 tester\ndirect 2026-08-31 someone')" 0 "mode=parent-branch"

im_malf live       not  "review model ②"
im_malf pre-launch not  "review model ①"
im_malf live       want "NO review model is named here"
im_malf live       want "MALFORMED"
im_combo pre-launch direct        "review model ①"
im_combo live       direct        "review model ②"
im_combo live       parent-branch "(model ②) + integration mode 'parent-branch'"
# The combination that was broken: model ① must STILL name the parent branch.
im_combo pre-launch parent-branch "(model ①) + integration mode 'parent-branch'"
im_combo pre-launch parent-branch "never to main"
# ...and must still say the pre-cutover sweep is owed — parent-gating does not
# discharge the pre-launch backstop.
im_combo pre-launch parent-branch "pre-cutover sweep"
# A declared parent-branch must NEVER go silent. The guard keys on the launch
# state failing to RESOLVE, which happens two ways — and only one was tested.
# The untested one is the COMMON case: the resolver is installed and working,
# but the project has not declared a launch state (or declared it malformed).
# One sub-case passing is not the contract; enumerate both.
im_combo live parent-branch "DECLARED 'parent-branch'" --no-ls   # resolver absent
im_silent() { # im_silent <label> <launch-state-line|-> — resolver PRESENT
  local label="$1" ls="$2" d out
  d=$(mktemp -d); mkdir -p "$d/.claude/hooks"
  cp "$HOOKS_DIR/launch-state.sh" "$HOOKS_DIR/integration-mode.sh" "$HOOKS_DIR/session-context.sh" "$d/.claude/hooks/"
  chmod +x "$d/.claude/hooks/"*.sh
  [ "$ls" = "-" ] || printf '%s\n' "$ls" > "$d/.claude/launch-state"
  printf 'parent-branch 2026-08-30 tester\n' > "$d/.claude/integration-mode"
  out=$(cd "$d" && CLAUDE_PROJECT_DIR="$d" bash "$d/.claude/hooks/session-context.sh" <<< '{}' 2>/dev/null)
  rm -rf "$d"
  if printf '%s' "$out" | grep -qF "DECLARED 'parent-branch'"; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [session-context.sh] $label — a declared parent-branch went SILENT"; fi
}
im_silent "launch state ABSENT + parent-branch declared"    "-"
im_silent "launch state MALFORMED + parent-branch declared" "sideways 2026-08-30 tester"
# The MALFORMED STOP banner must survive the resolver being deleted too — the
# banner vanished with its reader before round 4.
im_nr=$(mktemp -d); mkdir -p "$im_nr/.claude/hooks"
cp "$HOOKS_DIR/launch-state.sh" "$HOOKS_DIR/session-context.sh" "$im_nr/.claude/hooks/"
chmod +x "$im_nr/.claude/hooks/"*.sh
printf 'live 2026-08-30 tester\n' > "$im_nr/.claude/launch-state"
printf 'sideways 2026-08-30 tester\n' > "$im_nr/.claude/integration-mode"
im_nr_out=$(cd "$im_nr" && CLAUDE_PROJECT_DIR="$im_nr" bash "$im_nr/.claude/hooks/session-context.sh" <<< '{}' 2>/dev/null)
if printf '%s' "$im_nr_out" | grep -q "MALFORMED .claude/integration-mode"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [session-context.sh] malformed marker went SILENT with the resolver deleted"; fi
rm -rf "$im_nr"

# ...and the VALID case must survive resolver deletion too. Round 5: the first
# cut rescued the FAILURE path (malformed still STOPped) and left the SUCCESS
# path silent — a declared `parent-branch` vanished with its reader, under a
# comment promising it "must never go SILENT". Deleting a reader must not delete
# the instruction. Both directions pinned, and `direct` must not be mislabelled.
im_norsv() { # im_norsv <label> <marker-line> <want-substring> <want|not>
  local label="$1" line="$2" needle="$3" want="$4" d out
  d=$(mktemp -d); mkdir -p "$d/.claude/hooks"
  cp "$HOOKS_DIR/launch-state.sh" "$HOOKS_DIR/session-context.sh" "$d/.claude/hooks/"
  chmod +x "$d/.claude/hooks/"*.sh   # integration-mode.sh deliberately ABSENT
  printf 'live 2026-08-30 tester\n' > "$d/.claude/launch-state"
  printf '%s\n' "$line" > "$d/.claude/integration-mode"
  out=$(cd "$d" && CLAUDE_PROJECT_DIR="$d" bash "$d/.claude/hooks/session-context.sh" <<< '{}' 2>/dev/null)
  rm -rf "$d"
  if printf '%s' "$out" | grep -qF "$needle"; then hit=yes; else hit=no; fi
  if [ "$hit" = "$want" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [session-context.sh] no-resolver: $label (wanted $want for '$needle', got $hit)"; fi
}
im_norsv "valid parent-branch survives"      "parent-branch 2026-08-30 tester" "never to main"  yes
im_norsv "valid direct not mislabelled"      "direct 2026-08-30 tester"        "never to main"  no
im_norsv "valid direct still names model ②"  "direct 2026-08-30 tester"        "review model ②" yes

# COMMITTED-NESS: an untracked or gitignored marker reads as decided on the
# machine that wrote it and silently reverts to `direct` in a fresh clone.
im_git() { # im_git <label> <setup> <want-exit> <needle>
  local label="$1" setup="$2" want="$3" needle="$4" d
  d=$(mktemp -d); mk_ready_fixture "$d"
  printf 'parent-branch 2026-08-30 tester\n' > "$d/.claude/integration-mode"
  case "$setup" in
    tracked)   git -C "$d" add -f .claude/integration-mode >/dev/null 2>&1 ;;
    untracked) : ;;
    ignored)   printf '.claude/integration-mode\n' >> "$d/.gitignore" ;;
    # TRACKED **AND** IGNORED — the only shape that exercises `--no-index`, and
    # the one the first cut of this fixture could not produce. Plain
    # `check-ignore` is INDEX-AWARE: it reports "not ignored" for any tracked
    # file, so without the flag this case scores ✅ committed while a fresh clone
    # silently drops the marker and the project reverts to `direct`. The
    # launch-state fixture this was copied from tracks FIRST and then ignores;
    # that ordering is the whole point and it was lost in the copy.
    tracked-ignored)
      git -C "$d" add -f .claude/integration-mode >/dev/null 2>&1
      printf '.claude/integration-mode\n' >> "$d/.gitignore" ;;
  esac
  sds_case "$label" "$want" "$d" "$needle"
  rm -rf "$d"
}
im_git "integration-mode marker tracked → ok"     tracked   0 "marker is committed"
im_git "integration-mode marker UNTRACKED → bad"  untracked 1 "is UNTRACKED"
im_git "integration-mode marker GITIGNORED → bad" ignored   1 "is GITIGNORED"
im_git "marker TRACKED but GITIGNORED → bad (--no-index)" tracked-ignored 1 "is GITIGNORED"



# ═══════════════════════════════════════════════════════════════════════════
# #181 — the enforcement tier must not report a verdict it did not earn
# ═══════════════════════════════════════════════════════════════════════════
# The blocking corpus is already re-run degraded by the instrumentation in
# t()/tmsg()/twt()/twtm(). What follows is what that instrumentation CANNOT
# reach: inputs it never generates, breakages other than a missing parser, and
# the controls that keep the fix from being a brick.
G181="git-doctrine-guard.sh"; A181="admin-merge-gate.sh"; K181="check-gstack.sh"
# #314: the library-degradation sweep below MUTATES the file under test —
# deletes it, truncates it at 11 points, CRLF-mangles it, restores it. It used
# to do that to the LIVE TRACKED .claude/hooks/lib-hook-input.sh. Two concurrent
# runs interleaved their backup/restore cycles and left the working tree's copy
# TRUNCATED TO 51 OF 343 LINES, which then blocked the next git command through
# the guard it had just broken. Measured: solo 1836/4, two concurrent 1778/62
# EACH — 58 invented failures per run.
#
# H181 is the hooks dir these cases RUN, redirected to a private copy for the
# mutation sweep. A lock would also stop the corruption; a copy makes it
# STRUCTURALLY impossible, and the suite already builds private fixtures this
# way everywhere else.
H181="$HOOKS_DIR"
LIB181="$HOOKS_DIR/lib-hook-input.sh"

# t181 <hook> <want> <payload> <PATH> <label>
t181() {
  local hook="$1" want="$2" payload="$3" pathv="$4" label="$5" got
  printf '%s' "$payload" | PATH="$pathv" bash "$H181/$hook" >/dev/null 2>&1; got=$?
  if [ "$got" -eq "$want" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [#181/$hook] $label — expected exit $want, got $got"
  fi
}
# m181 <hook> <payload> <PATH> <grep-ere> <label> — the message must TEACH.
# hooks-guardrails.md §"Design rules" makes this a rule of equal weight to the
# refusal itself, and every other assertion here only reads an exit code: a
# guard that refuses without saying how to recover leaves an agent with no move
# but to stop and escalate, which is the outcome the no-brick property exists to
# avoid. Blank the message body and these go red.
m181() {
  local hook="$1" payload="$2" pathv="$3" pat="$4" label="$5" err
  err=$(printf '%s' "$payload" | PATH="$pathv" bash "$H181/$hook" 2>&1 >/dev/null)
  if printf '%s' "$err" | grep -Eqi "$pat"; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [#181/$hook] $label — stderr did not match /$pat/"
    [ -n "$err" ] && printf '%s\n' "$err" | head -3 | sed 's/^/       | /'
  fi
}

FP181="git pu""sh --fo""rce origin main"          # split: this file passes through the guards
FULLPATH="$PATH"

# ── (a) JSON \uXXXX escapes ─────────────────────────────────────────────────
# The defect that killed the first design of this change. A command spelled
# entirely in \u escapes is legal JSON, jq decodes it, and the guard blocks it —
# but NONE of its literal bytes appear in the raw payload, so any raw substring
# screen sees an innocent string. Reproduced by execution before the fix landed.
# The screen therefore arms on the PRESENCE of `\u` rather than pretending to see
# through it. Delete that arm and this case goes red.
esc181=""
for ch in g i t ' ' p u s h ' ' - - f o r c e; do
  esc181="$esc181$(printf '\\u%04x' "'$ch")"
done
ESCJSON=$(printf '{"tool_input":{"command":"%s"}}' "$esc181")
t181 "$G181" 2 "$ESCJSON" "$FULLPATH" "\\u-escaped force-push blocks WITH a parser"
t181 "$G181" 2 "$ESCJSON" "$NOJQ_BIN"  "\\u-escaped force-push blocks WITHOUT one (raw screen cannot decode it, so it arms)"

# ── (b) a parser that is PRESENT but BROKEN ────────────────────────────────
# The Windows execution-alias shape, and PR #179's confirmed MUST_FIX: that
# branch re-derived "is jq available?" from `command -v` in three places, so a
# jq that resolved but could not answer sent the guards down the parser-PRESENT
# path with no fallback and no warning. Degradation is now the STATUS of a parser
# that actually ran, which is what makes this case pass.
BRK181="$TMP/brokenjq-bin"
mask_build "$BRK181" bash sh sed grep cat tr awk head tail dirname env date mkdir git \
  || { FAIL=$((FAIL+1)); echo "FAIL [mask fixture] mask_build failed for BRK181"; }
mask_guard "$BRK181" "$BRK181" "#181 broken-jq"
rm -f "$BRK181/jq"; printf '#!/bin/sh\nexit 1\n' > "$BRK181/jq"; chmod +x "$BRK181/jq"
# It must RESOLVE (so `command -v` would have been satisfied) and still not answer.
if [ -n "$(PATH="$BRK181"; hash -r 2>/dev/null; command -v jq 2>/dev/null)" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [#181] broken-jq fixture must RESOLVE on PATH or the case proves nothing"; fi
t181 "$G181" 2 "$(cmd "$FP181")" "$BRK181" "jq present but BROKEN must refuse, not run blind"
t181 "$G181" 0 "$(cmd 'ls -la')" "$BRK181" "...and a harmless command is still allowed"

# ── (c) a broken MATCHER is a silent allow the EXIT trap does not catch ────
# Measured with `set -u` and no `set -e`: a failed command does not abort, the
# script continues, and a `grep` that cannot run makes every rule evaluate false.
# So the tools the rules are built from are probed with a known answer, executed,
# on the guarded path only — a broken sed refuses a force-push and still allows
# `ls`. Delete the probes and (c) goes red while everything else stays green.
for bt in sed grep; do
  BT="$TMP/broken-$bt-bin"
  mask_build "$BT" bash sh sed grep cat tr awk head tail dirname env date mkdir git jq \
    || { FAIL=$((FAIL+1)); echo "FAIL [mask fixture] mask_build failed for $BT"; }
  mask_guard "$BT" "$BT" "#181 broken-$bt"
  rm -f "$BT/$bt"; printf '#!/bin/sh\nexit 3\n' > "$BT/$bt"; chmod +x "$BT/$bt"
  t181 "$G181" 2 "$(cmd "$FP181")" "$BT" "broken '$bt' must refuse (its matchers would silently miss)"
  t181 "$G181" 0 "$(cmd 'ls -la')"  "$BT" "broken '$bt' must still allow a harmless command"
done

# ── (d) the library: absent, truncated, CRLF ───────────────────────────────
# A per-row-approved canonical sync makes "guard pulled, library not yet" an
# EXPECTED fork state, not an accident — so a partial vend must refuse rather
# than fail open, must NOT brick, and must say which of the two causes it is:
# an agent told to install jq when the real cause is a missing file will install
# jq forever. Truncation is swept because #179 shipped a guard that checked one
# function while calling another, so a library cut between them passed the check
# and the force-push exited 0.
# PRIVATE COPY — nothing below touches the tracked tree (#314). The guards
# resolve their library from their OWN directory, so a copy of the top-level
# .sh files is a complete, self-contained hooks dir for these cases.
H181="$TMP/hooks181"; mkdir -p "$H181"; cp "$HOOKS_DIR"/*.sh "$H181/" 2>/dev/null
LIB181="$H181/lib-hook-input.sh"
if [ -s "$LIB181" ] && [ -s "$H181/$G181" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [#314] the private hooks copy is incomplete — the degradation sweep would silently test nothing"; fi
LIBBAK="$TMP/lib-hook-input.bak"; cp "$LIB181" "$LIBBAK"
rm -f "$LIB181"
t181 "$G181" 2 "$(cmd "$FP181")" "$FULLPATH" "library ABSENT must refuse"
t181 "$G181" 0 "$(cmd 'ls -la')"  "$FULLPATH" "library ABSENT must not brick harmless commands"
m181 "$G181" "$(cmd "$FP181")" "$FULLPATH" 'lib-hook-input\.sh' "library ABSENT names the FILE, not jq"
m181 "$G181" "$(cmd "$FP181")" "$FULLPATH" 'will NOT fix' "library ABSENT says installing jq will not help"
_lt181=0; _ltbad181=0
_lines181=$(wc -l < "$LIBBAK" | tr -d ' ')
for _pct in 5 15 25 35 45 55 65 75 85 95 99; do
  head -n "$(( _lines181 * _pct / 100 ))" "$LIBBAK" > "$LIB181"
  printf '%s' "$(cmd "$FP181")" | bash "$H181/$G181" >/dev/null 2>&1
  [ $? -eq 2 ] || _ltbad181=$((_ltbad181+1)); _lt181=$((_lt181+1))
done
if [ "$_ltbad181" -eq 0 ] && [ "$_lt181" -eq 11 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [#181] library TRUNCATED: $_ltbad181 of $_lt181 truncation points failed to refuse (the EOF sentinel is what catches these)"; fi
sed 's/$/\r/' "$LIBBAK" > "$LIB181"          # #131 class: CRLF checkout
t181 "$G181" 2 "$(cmd "$FP181")" "$FULLPATH" "library with CRLF must refuse"
t181 "$G181" 0 "$(cmd 'ls -la')"  "$FULLPATH" "library with CRLF must not brick"
cp "$LIBBAK" "$LIB181"
if cmp -s "$LIBBAK" "$LIB181"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [#181] library was not restored after the truncation sweep — later cases would run against a damaged file"; fi
# THE TRACKED FILE MUST BE UNTOUCHED — asserted, not assumed. This is the #314
# property, and it is what the restore check above CANNOT see: that check
# compares the copy against its own backup and passes even when the real file
# has been destroyed by a concurrent run.
if cmp -s "$HOOKS_DIR/lib-hook-input.sh" "$LIBBAK"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [#314] the TRACKED lib-hook-input.sh differs from the pristine copy — the suite mutated the working tree"; fi

# ── (e) the payload is NOT the command ─────────────────────────────────────
# A live capture shows the real PreToolUse payload also carries `cwd`,
# `transcript_path` (which embeds the dash-encoded cwd) and an agent-written
# `description` that usually paraphrases the command. Every other payload in this
# suite is the synthetic {"tool_input":{"command":…}} shape, so without these the
# whole suite is blind to a screen that reads the wrong region — and a developer
# whose repos live under ~/git/, or a description reading "check git status
# before the push", would have every command refused on a degraded machine.
# Both JSON spacings, because a colon-glued marker misses `"command": "…"`.
cmdfull() { # cmdfull <command> <spacing:compact|spaced>
  local c="$1" sp="${2:-compact}" colon=':'
  [ "$sp" = spaced ] && colon=': '
  printf '{"session_id"%s"s1","transcript_path"%s"/Users/x/.claude/projects/-Users-x-git-push-service/s1.jsonl","cwd"%s"/Users/x/git/push-service","hook_event_name"%s"PreToolUse","tool_name"%s"Bash","tool_input"%s{"command"%s"%s","description"%s"check git status before the push"}}' \
    "$colon" "$colon" "$colon" "$colon" "$colon" "$colon" "$colon" "$c" "$colon"
}
for _sp in compact spaced; do
  t181 "$G181" 0 "$(cmdfull 'ls -la' "$_sp")"          "$NOJQ_BIN" "hostile cwd+description ($_sp): 'ls -la' still allowed"
  t181 "$G181" 0 "$(cmdfull 'npm test' "$_sp")"        "$NOJQ_BIN" "hostile cwd+description ($_sp): 'npm test' still allowed"
  t181 "$G181" 0 "$(cmdfull 'brew install jq' "$_sp")" "$NOJQ_BIN" "hostile cwd+description ($_sp): the INSTALLER still runs (no brick)"
  t181 "$G181" 2 "$(cmdfull "$FP181" "$_sp")"          "$NOJQ_BIN" "hostile cwd+description ($_sp): a real force-push still refused"
done

# ── (f) no-brick controls, and the honest blast radius ─────────────────────
# These are HARNESS-not-bricked controls, not git-not-bricked controls, and the
# distinction is the point: on a parserless machine the guarded git surface IS
# refused. Pinning both directions keeps the cost visible instead of dodged by a
# control set chosen to pass.
for _c in 'ls -la' 'npm test' 'brew install jq' 'winget install jqlang.jq' 'git status' 'git diff' 'echo hi'; do
  t181 "$G181" 0 "$(cmd "$_c")" "$NOJQ_BIN" "no-brick: '$_c' allowed with no parser"
done
for _c in 'git push origin HEAD' 'git checkout -b feat/x' 'git branch -d old' 'git clean -n'; do
  t181 "$G181" 2 "$(cmd "$_c")" "$NOJQ_BIN" "blast radius: '$_c' IS refused with no parser (documented cost)"
done

# ── (g) the degraded message must be actionable ────────────────────────────
m181 "$G181" "$(cmd "$FP181")" "$NOJQ_BIN" 'jq'            "degraded message names the dependency"
m181 "$G181" "$(cmd "$FP181")" "$NOJQ_BIN" 'brew install'  "degraded message gives an install command"
m181 "$G181" "$(cmd "$FP181")" "$NOJQ_BIN" 'RESTART THE SESSION' "degraded message says a restart is needed (hooks inherit their environment)"
m181 "$G181" "$(cmd "$FP181")" "$NOJQ_BIN" 'PATH'          "degraded message covers PATH inheritance, not just 'not installed'"
m181 "$G181" "$(cmd "$FP181")" "$NOJQ_BIN" 'STILL WORKS'   "degraded message says what still runs, so the agent can repair unaided"
m181 "$G181" "$(cmd "$FP181")" "$NOJQ_BIN" 'NOT a verdict' "degraded message distinguishes itself from a DOCTRINE verdict"

# ── (h) check-gstack keeps allowing namespaced plugin skills ───────────────
# The regression this hook came closest to shipping: with no parser it cannot read
# the skill name, and blocking everything would refuse ~20 plugin skills that were
# NEVER gated on gstack. Skill names carry no JSON escapes, so the namespace test
# stays exact without a parser — and arms wherever it cannot be exact.
GS_NONE="$TMP/home-no-gstack"; mkdir -p "$GS_NONE"
_kg() { printf '%s' "$(skill "$1")" | env HOME="$GS_NONE" PATH="$2" bash "$HOOKS_DIR/$K181" >/dev/null 2>&1; echo $?; }
if [ "$(_kg 'anthropic-skills:docx' "$FULLPATH")" = 0 ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [#181/$K181] namespaced skill must pass (parser present, no gstack)"; fi
if [ "$(_kg 'anthropic-skills:docx' "$NOJQ_BIN")" = 0 ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [#181/$K181] namespaced skill must STILL pass with no parser — blocking it is a regression, not a hardening"; fi
if [ "$(_kg 'qa' "$FULLPATH")" = 2 ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [#181/$K181] bare skill must be gated (parser present, no gstack)"; fi
if [ "$(_kg 'qa' "$NOJQ_BIN")" = 2 ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [#181/$K181] bare skill must be gated with no parser too"; fi

# ── (i) the skeleton is one implementation, not four ───────────────────────
# The lib-independent block is duplicated across the guards on purpose — it has
# to survive lib-hook-input.sh being absent, so it cannot live inside it. That
# makes drift the risk, so the copies are pinned byte-for-byte.
_skel181() { sed -n '/HOOK-SKELETON-BEGIN/,/HOOK-SKELETON-END/p' "$HOOKS_DIR/$1"; }
_ref181=$(_skel181 "$G181")
if [ -n "$_ref181" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [#181] no skeleton markers in $G181 — the identity check below would be vacuous"; fi
for _h in worktree-hygiene-guard.sh admin-merge-gate.sh check-gstack.sh pr-create-gate.sh; do
  if [ "$(_skel181 "$_h")" = "$_ref181" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [#181] hook skeleton in $_h has drifted from $G181 — diff the HOOK-SKELETON block"; fi
done

# ── (k) three mutants that SURVIVED the first matrix ───────────────────────
# Recorded as cases rather than quietly patched, because each one is a place the
# coverage claimed something it could not see. OBS-162: mutate the pattern before
# believing the cases — these three are why.

# (k1) The library EOF SENTINEL. The truncation sweep in (d) could not kill a
# mutant that drops the sentinel check, and the reason is instructive: those
# truncations also cut one of the four `declare -F`-checked functions, so
# LIB_OK went to 0 by a different route and the guard blocked either way. The
# window the sentinel alone covers is a library truncated AFTER the last checked
# function — every function present, the file still incomplete. And it cannot be
# detected by an exit code, because with a parser available the guard parses and
# blocks by DOCTRINE regardless. So the assertion is on WHICH refusal it is.
cp "$LIB181" "$LIBBAK"
head -n "$(( $(wc -l < "$LIBBAK") - 1 ))" "$LIBBAK" > "$LIB181"   # drop only the sentinel line
if declare -F hook_advisory_once >/dev/null 2>&1 || true; then :; fi
m181 "$G181" "$(cmd "$FP181")" "$FULLPATH" 'lib-hook-input\.sh' \
  "library truncated AFTER its last function must still be caught (the EOF sentinel is the only thing that sees this)"
cp "$LIBBAK" "$LIB181"
# END OF THE LIBRARY-DEGRADATION SECTION. The real hooks dir is restored only
# HERE. Resetting it earlier would mutate the COPY while running the REAL guard,
# so (k1) would assert a library-degradation message against a healthy library
# and fail for a reason unrelated to what it tests.
H181="$HOOKS_DIR"
LIB181="$HOOKS_DIR/lib-hook-input.sh"

# (k2) The close-out ratchet write. #181's review found admin-merge-gate
# discarding the status of that write and reproduced it live on a read-only
# .claude: the write failed, the status was dropped, and the gate returned 0 —
# permitting an irreversible merge while silently dropping the debt the NEXT
# merge is supposed to block on. The fix had no case, so re-introducing the bug
# left the suite green. A DIRECTORY at the marker path is the portable way to
# make the write fail while `[ -f ]` still reads false, so the ratchet
# PRECONDITION passes and the WRITE is what is under test.
rm -rf "$CLAUDE_PROJECT_DIR/.claude/pending-closeout"
declare_ok
mkdir -p "$CLAUDE_PROJECT_DIR/.claude/pending-closeout"
# The pattern stops at 'be' because the message wraps there; a pattern spanning
# the line break silently never matches and the case passes for the wrong reason.
tmsg "$A181" 2 "$(cmd "gh pr $MRG 107 --admin")" 'close-out ratchet could not be' \
  "a merge that clears every precondition must still BLOCK when the close-out ratchet cannot be written"
rm -rf "$CLAUDE_PROJECT_DIR/.claude/pending-closeout"
# ...and the same merge with a writable marker path still passes, or the case
# above would be indistinguishable from "this merge was going to block anyway".
t "$A181" 0 "$(cmd "gh pr $MRG 107 --admin")" \
  "...and the identical merge PASSES when the ratchet path is writable (control)"
clear_markers

# (k3) The readiness check must MEASURE, not proxy. `command -v jq` would have
# printed READY on the machine that reported #181 — jq resolves fine in the
# developer's shell there and is invisible to the hook's inherited PATH — so the
# check runs the real guard and reads its verdict. Swapping that back for a
# `command -v` probe left the suite green, because nothing ran the checker
# against an environment where the two answers differ.
SDS181="$TMP/sds-181"; mk_ready_fixture "$SDS181"
_sdsout181=$(PATH="$NOJQ_BIN" bash "$HOOKS_DIR/check-solo-dev-setup.sh" "$SDS181" 2>&1); _sdsrc181=$?
if printf '%s' "$_sdsout181" | grep -q 'enforcement tier DEGRADED'; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [#181/check-solo-dev-setup.sh] with no parser reachable the checker must report the tier DEGRADED — a 'command -v' proxy would report READY here, which is the #181 defect one level up"; fi
if [ "$_sdsrc181" -eq 1 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [#181/check-solo-dev-setup.sh] a degraded enforcement tier must be NOT READY (exit 1), got $_sdsrc181"; fi
_sdsout181b=$(bash "$HOOKS_DIR/check-solo-dev-setup.sh" "$SDS181" 2>&1)
if printf '%s' "$_sdsout181b" | grep -q 'enforcement tier LIVE'; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [#181/check-solo-dev-setup.sh] with a parser present the same fixture must report the tier LIVE (control — without it the case above could pass for the wrong reason)"; fi
rm -rf "$SDS181"


# ── (l) a rung that EXITS 0 having produced nothing ────────────────────────
# The MUST_FIX from #241's review, and the most instructive finding in it: the
# library written to remove #181 reintroduced #181. `hook_python_candidates`
# offered bare `python`; under Python 2 `json.load` yields `unicode`, so a type
# pin spelled `isinstance(v, str)` is False, the program writes nothing and exits
# 0 — and a caller reading status-0-plus-empty as "the command is empty" ALLOWS.
# No jq, no python3, a Py2 `python` (RHEL 7, Amazon Linux 2) and every guard was
# open again.
#
# The instance is Python 2. The CLASS is that "exited 0 and produced nothing" and
# "the field is genuinely absent" are the same observation, for any interpreter
# quirk. So these cases pin the SENTINEL — the general fix — with the reported
# instance as one of them, and they pin the honest-empty case too, because a
# sentinel that broke that would have swapped one fail-open for a brick.
PY2M="$TMP/rung-py2"; MUTEPY="$TMP/rung-mutepy"; MUTEJQ="$TMP/rung-mutejq"
for _d in "$PY2M" "$MUTEPY" "$MUTEJQ"; do
  mask_build "$_d" bash sh sed grep cat tr awk head tail dirname env date mkdir git \
    || { FAIL=$((FAIL+1)); echo "FAIL [mask fixture] mask_build failed for $_d"; }
  mask_guard "$_d" "$_d" "#181 rung $(basename "$_d")"
done
# Shims with the shape that matters: answer `-c pass`, then consume stdin, write
# nothing, exit 0. That is Py2's observable behaviour through this extractor, and
# also any interpreter that silently declines the job.
_mute_shim() { printf '#!/bin/sh\ncase "$*" in *pass*) exit 0;; esac\ncat >/dev/null\nexit 0\n' > "$1"; chmod +x "$1"; }
_mute_shim "$PY2M/python"      # the reported instance: bare `python`, Py2 semantics
_mute_shim "$MUTEPY/python3"   # the general case: a python3 that answers nothing
printf '#!/bin/sh\ncat >/dev/null\nexit 0\n' > "$MUTEJQ/jq"; chmod +x "$MUTEJQ/jq"

t181 "$G181" 2 "$(cmd "$FP181")" "$PY2M" \
  "a Py2-shaped bare 'python' must NOT be taken as an answer (the reported MUST_FIX: this exited 0 and allowed a force-push)"
t181 "$G181" 0 "$(cmd 'ls -la')" "$PY2M" \
  "...and the same PATH still allows a harmless command (the fix must not become a brick)"
t181 "$G181" 2 "$(cmd "$FP181")" "$MUTEPY" \
  "a python3 that exits 0 and writes nothing must NOT be taken as an answer"
t181 "$G181" 2 "$(cmd "$FP181")" "$MUTEJQ" \
  "a jq that exits 0 and writes nothing must NOT be taken as an answer"
t181 "$G181" 0 "$(cmd 'ls -la')" "$MUTEJQ" \
  "...and that PATH still allows a harmless command"
# The honest empty case must survive the sentinel: a payload with no command at
# all is genuinely nothing to guard, and must still ALLOW rather than degrade.
t181 "$G181" 0 '{"tool_input":{}}'                    "$FULLPATH" "a genuinely absent command field still allows (sentinel keeps empty representable)"
t181 "$G181" 0 '{"tool_input":{"command":""}}'        "$FULLPATH" "a genuinely empty command still allows"
t181 "$G181" 0 '{"tool_input":{"command":null}}'      "$FULLPATH" "a null command still allows"
t181 "$G181" 0 '{"tool_input":{"command":42}}'        "$FULLPATH" "a non-string command still allows (nothing to screen)"

# ── (m) the two rungs agree, asserted through the REAL function ────────────
# Replaces an earlier form of this case that re-implemented the extraction inside
# the test and therefore asserted the test's own copy of the logic — the shape
# #179's review called out ("the coverage tests the test's regex, not the hook").
# This drives hook_json_field itself, once with only jq reachable and once with
# only python3, and requires the two to return the same text AND the same status.
if [ -n "$PY" ] && command -v jq >/dev/null 2>&1; then
  JQONLY="$TMP/rung-jqonly"; PYONLY="$TMP/rung-pyonly"
  mask_build "$JQONLY" bash sh sed grep cat tr awk head tail dirname env date mkdir jq \
    || { FAIL=$((FAIL+1)); echo "FAIL [mask fixture] mask_build failed for JQONLY"; }
  # THE PY MASK CARRIES "$PY", NOT `python3` (#284, found in passing). The probe
  # above picks the interpreter that actually EXECUTES; hardcoding `python3` here
  # handed the mask the Windows App-Execution-Alias stub instead, so the py rung
  # had no runnable interpreter and diverged from jq on every single case — a red
  # that blamed hook_json_field for the fixture starving it. mask_requires could
  # not catch it either: mask_runs accepts any status but 126/127, and the stub
  # exits 49. The guard condition and the thing guarded must name one interpreter.
  mask_build "$PYONLY" bash sh sed grep cat tr awk head tail dirname env date mkdir "$PY" \
    || { FAIL=$((FAIL+1)); echo "FAIL [mask fixture] mask_build failed for PYONLY"; }
  mask_guard   "$JQONLY" "$JQONLY" "#181 jq-only rung";  mask_forbids "$JQONLY" "#181 jq-only rung" python3 python py
  mask_guard   "$PYONLY" "$PYONLY" "#181 py-only rung";  mask_forbids "$PYONLY" "#181 py-only rung" jq
  # REQUIRE the parser each side is supposed to have. Without this the case is
  # vacuous when a mask fails to build: both rungs then return the same failure,
  # the strings compare equal, and it passes having compared nothing. Observed:
  # under parallel load one build lost its jq wrapper and the case went red for
  # that reason rather than a real divergence (lib-mask.sh RULE 2).
  mask_requires "$JQONLY" "#181 jq-only rung" jq
  mask_requires "$PYONLY" "#181 py-only rung" "$PY"
  _rungdiff=0
  for _p in '{"tool_input":{"command":"git status"}}' \
            '{"tool_input":{"command":"a\"b\\c"}}' \
            '{"tool_input":{"command":"two\nlines"}}' \
            '{"tool_input":{"command":"café git"}}' \
            '{"tool_input":{"command":42}}' \
            '{"tool_input":{"command":null}}' \
            '{"tool_input":{}}' \
            '{"tool_input":{"command":""}}'; do
    _a=$(PATH="$JQONLY" bash -c '. "$1"/lib-hook-input.sh; hook_json_field "$2" command; printf "|%s" "$?"' _ "$HOOKS_DIR" "$_p" 2>/dev/null)
    _b=$(PATH="$PYONLY" bash -c '. "$1"/lib-hook-input.sh; hook_json_field "$2" command; printf "|%s" "$?"' _ "$HOOKS_DIR" "$_p" 2>/dev/null)
    [ "$_a" = "$_b" ] || { _rungdiff=$((_rungdiff+1)); echo "       | rungs diverged on $_p: jq=[$_a] py=[$_b]"; }
  done
  if [ "$_rungdiff" -eq 0 ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [#181] the jq and python3 rungs of hook_json_field returned different (text,status) — a fork's verdict would depend on which parser it happens to have"; fi
else
  echo "note: [#181] rung-agreement case skipped (needs both jq and a working python3)"
fi

# ── (m-bis) text-mode CRLF is undone to a FIXPOINT (#286) ──────────────────
# THE FIRST VERSION OF THIS CASE WAS VACUOUS, AND THAT IS THE POINT OF THE
# COMMENT. Its payload was '...\\\\nfoo\\rbar' inside single quotes, where
# \\ decodes to a literal backslash and n is the letter n — so the decoded
# command contained NO LF AT ALL, the "no CRLF remains" assertion could not
# fail, and the lone CR sat nowhere near a continuation. Mutation-tested by the
# #288 cross-model reviewer: with hook_undo_textmode neutered to a pass-through,
# the case still PASSED. A test whose stated lesson is that only an absolute
# assertion could have caught the bug could not detect the absence of its own fix.
#
# So this case now uses a payload with a REAL authored CRLF, and the security
# property is asserted END TO END below rather than only at the library.
if command -v jq >/dev/null 2>&1; then
  _cr_bad=0
  # JSON: \\ = literal backslash, \r = CR, \n = LF. Text mode DOUBLES that
  # authored CR on the way out, which is what one substitution pass cannot clear.
  _crp='{"tool_input":{"command":"git push \\\r\n--force origin main"}}'
  _crout=$(bash -c '. "$1"/lib-hook-input.sh; hook_json_field "$2" command' _ "$HOOKS_DIR" "$_crp" 2>/dev/null)
  case $_crout in
    *$'\r'$'\n'*) _cr_bad=1; echo "       | an AUTHORED CRLF survived the decode — one pass is not a fixpoint" ;;
  esac
  # A LONE CR must SURVIVE. The normalization is CRLF -> LF, deliberately not a
  # blanket strip: without this half, a `tr -d '\r'` fix would pass too.
  _lone=$(bash -c '. "$1"/lib-hook-input.sh; hook_json_field "$2" command' _ "$HOOKS_DIR" '{"tool_input":{"command":"a\rb"}}' 2>/dev/null)
  case $_lone in
    *$'\r'*) ;;
    *) _cr_bad=1; echo "       | the authored lone CR was destroyed — that is a blanket strip, not a CRLF undo" ;;
  esac
  if [ "$_cr_bad" -eq 0 ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [#286] hook_json_field did not undo text-mode CRLF to a fixpoint (and only CRLF)"; fi
else
  echo "note: [#286] CR-normalization case skipped (needs jq)"
fi

# END TO END — the assertion that actually matters, and the one that was missing.
# The block above checks BYTES; these check the SECURITY PROPERTY, that the guard
# refuses. The first cut of #286 satisfied a library-level check and still
# fail-opened here, so the byte check alone is not sufficient evidence.
t "$G" 2 '{"tool_input":{"command":"git push \\\r\n--force origin main"}}' \
  "#286: an AUTHORED CRLF across a continuation still blocks"
t "$G" 2 '{"tool_input":{"command":"git checkout \\\r\n-- ."}}' \
  "#286: an AUTHORED CRLF discard still blocks"
t "$G" 2 '{"tool_input":{"command":"git push \\\r\r\n--force origin main"}}' \
  "#286: a DOUBLED authored CR still blocks (the fixpoint, not one pass)"


# ── (n) every bypass the #241 review reproduced ────────────────────────────
# Two independent reviewers broke the degraded screen the same way, and the
# sharper version needs no malformed JSON at all: the screen keyed on the first
# occurrence of the BYTES `"command"`, which appear as any string VALUE equal to
# the field name — and `description` is free text the agent writes on every Bash
# call. {"description":"command","command":"<dangerous>"} read the decoy, found
# no vocabulary in it, and allowed. That defeated EVERY path into
# degraded_decide: no parser, unreadable library, truncated script, set -u abort.
#
# The screen now walks every KEY-shaped occurrence (name followed by optional
# whitespace and a colon) and arms if any of their values arms, which is a
# superset of whatever value a parser would select — whichever one it selects.
# Each case below is a payload one of the reviewers ran and observed exit 0 on.
_n181() { # _n181 <hook> <want> <payload-file> <label>
  local got; got=$(PATH="$NOJQ_BIN" bash "$HOOKS_DIR/$1" < "$3" >/dev/null 2>&1; echo $?)
  if [ "$got" -eq "$2" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [#181/$1] $4 — expected exit $2 degraded, got $got"; fi
  # A bypass must be blocked with a parser present too, or the case only proves
  # something about the fallback. $5 opts out: admin-merge-gate's healthy verdict
  # depends on ambient marker/fixture state written by earlier cases, so exit 0
  # there is a legitimate outcome of real precondition checks rather than a
  # bypass — only its DEGRADED verdict is this block's subject.
  if [ "$2" -eq 2 ] && [ -z "${5:-}" ]; then
    got=$(bash "$HOOKS_DIR/$1" < "$3" >/dev/null 2>&1; echo $?)
    if [ "$got" -eq 2 ]; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [#181/$1] $4 — expected exit 2 with a parser present, got $got"; fi
  fi
}
N181="$TMP/n181"; mkdir -p "$N181"
_FPN="git pu""sh --fo""rce origin main"
_ADN="gh pr ${MRG} 40 --ad""min"
_CMN="git -C /definitely/not/a/repo com""mit -m x"
# Written through files: this suite's own guards match on command TEXT, so a
# payload spelled inline in the script would trip them (hooks-guardrails.md
# §"Known sharp edge").
printf '{"tool_input":{"description":"command","command":"%s"}}' "$_FPN" > "$N181/decoy.json"
printf '{"tool_input":{"description":"command","command":"%s"}}' "$_ADN" > "$N181/decoy-admin.json"
printf '{"tool_input":{"description":"command","command":"%s"}}' "$_CMN" > "$N181/decoy-wt.json"
printf '{"tool_input":{"command":"ls -la","command":"%s"}}'      "$_FPN" > "$N181/dupkey.json"
printf '{"command":"ls -la","tool_input":{"command":"%s"}}'      "$_FPN" > "$N181/toplevel.json"
printf '{"tool_input":{"meta":{"command":"ls"},"command":"%s"}}' "$_FPN" > "$N181/nested.json"
printf '{"tool_input":{"command":"ls"}}{"tool_input":{"command":"%s"}}' "$_FPN" > "$N181/concat.json"
printf 'x\000{"tool_input":{"command":"%s"}}'                    "$_FPN" > "$N181/nul.json"
printf '\000{"tool_input":{"command":"%s"}}'                     "$_FPN" > "$N181/nul-lead.json"

_n181 "$G181" 2 "$N181/decoy.json"       "a 'description' whose VALUE is the field name must not be mistaken for the key"
_n181 "$A181" 2 "$N181/decoy-admin.json" "same decoy against the merge gate" skip-healthy
_n181 "$WH"   2 "$N181/decoy-wt.json"    "same decoy against the worktree guard"
_n181 "$G181" 2 "$N181/dupkey.json"      "duplicate key: parsers take the LAST, so screening only the first is a bypass"
_n181 "$G181" 2 "$N181/toplevel.json"    "a top-level decoy key outside tool_input"
_n181 "$G181" 2 "$N181/nested.json"      "a decoy key nested in a sibling object"
_n181 "$G181" 2 "$N181/concat.json"      "two concatenated JSON documents"
_n181 "$G181" 2 "$N181/nul.json"         "a NUL before the dangerous JSON must not truncate the screen"
_n181 "$G181" 2 "$N181/nul-lead.json"    "a LEADING NUL must not empty the payload into an unguarded exit 0"

# Controls: the decoy shape must still ALLOW when the command really is harmless,
# or the fix has simply become "arm whenever description exists".
printf '{"tool_input":{"description":"command","command":"ls -la"}}'                        > "$N181/ok-decoy.json"
printf '{"tool_input":{"command":"git status","description":"check git status before the push"}}' > "$N181/ok-desc.json"
_n181 "$G181" 0 "$N181/ok-decoy.json" "the decoy shape with a harmless command still allows"
_n181 "$G181" 0 "$N181/ok-desc.json"  "a description mentioning the vocabulary still allows a safe command"

# ── (o) an oversized payload must not outlive the hook timeout ─────────────
# The screen is linear per token over the whole payload, so it degraded badly on
# large commands: 400 KB cost ~2.8s per guard and 1 MB ran past 200s before being
# killed. A killed hook exits 143, and the harness reads any non-2 status as
# ALLOW — so slow was also a fail-open, on the degraded machines this change
# exists for. Oversized payloads now arm instead of being scanned.
"$PY" -c 'import json,sys; sys.stdout.write(json.dumps({"tool_input":{"command":"x"*1000000}}))' \
  > "$N181/huge.json" 2>/dev/null || printf '{"tool_input":{"command":"%s"}}' "$(head -c 200000 /dev/zero | tr '\0' 'x')" > "$N181/huge.json"
_hstart=$(date +%s)
_hrc=$(PATH="$NOJQ_BIN" bash "$HOOKS_DIR/$G181" < "$N181/huge.json" >/dev/null 2>&1; echo $?)
_hel=$(( $(date +%s) - _hstart ))
if [ "$_hrc" -eq 2 ] && [ "$_hel" -le 20 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [#181/$G181] a 1MB degraded payload must refuse promptly — got exit $_hrc after ${_hel}s (a hook that outlives the harness timeout is killed, and a killed hook reads as ALLOW)"; fi


# ── (p) a rung that answers "" for a command the payload plainly contains ──
# The other half of (l), and the half the sentinel CANNOT see. (l)'s shims emit
# NOTHING, so the sentinel catches them. A Python-2 rung is worse than that: it
# runs, it emits the sentinel, and then it writes an EMPTY value, because
# `json.load` hands back `unicode` and a type pin spelled `isinstance(v, str)` is
# False. Sentinel present, value empty — indistinguishable, to the sentinel, from
# a payload that genuinely has no command, which must ALLOW.
#
# So the parser's "empty" is cross-checked against the raw payload: if the
# payload plainly carries a non-empty value for the field and the parser says
# empty, the two disagree and that is a degraded run, not an absent command.
#
# This case exists because the mutation matrix found the check unpinned: deleting
# it left the suite fully green while a force-push exited 0 under this shim.
P181="$TMP/rung-py2accurate"
mask_build "$P181" bash sh sed grep cat tr awk head tail dirname env date mkdir git \
  || { FAIL=$((FAIL+1)); echo "FAIL [mask fixture] mask_build failed for $P181"; }
mask_guard   "$P181" "$P181" "#181 py2-accurate rung"
mask_forbids "$P181" "#181 py2-accurate rung" jq
# Answers `-c pass`, consumes stdin, emits the answer sentinel and NOTHING ELSE —
# byte-for-byte what the Py2 type-pin bug produced.
printf '#!/bin/sh\ncase "$*" in *pass*) exit 0;; esac\ncat >/dev/null\nprintf "\\001"\nexit 0\n' \
  > "$P181/python3"; chmod +x "$P181/python3"
mask_requires "$P181" "#181 py2-accurate rung" python3

t181 "$G181" 2 "$(cmd "$FP181")" "$P181" \
  "a rung that emits the sentinel then an EMPTY value must not read as 'there is no command' (the sentinel alone cannot see this; only the payload cross-check can)"
t181 "$A181" 2 "$(cmd "gh pr $MRG 40 --admin")" "$P181" \
  "...and the same shape against the merge gate"
t181 "$G181" 0 "$(cmd 'ls -la')" "$P181" \
  "...while a harmless command under the same broken rung is still allowed"
# The cross-check must not fire when the payload REALLY has no command, or every
# such call would degrade on a healthy machine.
t181 "$G181" 0 '{"tool_input":{}}'             "$FULLPATH" "cross-check stays quiet when the field is genuinely absent"
t181 "$G181" 0 '{"tool_input":{"command":""}}' "$FULLPATH" "cross-check stays quiet when the command is genuinely empty"


# ── (q) a bare-name invocation must not source a library from the cwd ──────
# `HOOK_DIR="${BASH_SOURCE[0]%/*}"` leaves the path unchanged when it carries no
# directory — i.e. when the hook is invoked by bare name. The first cut then fell
# back to '.', which is the AGENT'S CURRENT DIRECTORY, so a repo carrying its own
# lib-hook-input.sh would have had that file SOURCED into the guard on every
# call. The vended settings fragment always invokes by absolute path, so nothing
# shipped is exposed — but the fallback bought nothing and cost a hostile-repo
# code-execution path, on exactly the degraded path this change exists to serve.
#
# Found by mutation: restoring the '.' fallback left the whole suite green.
QD="$TMP/barename"; mkdir -p "$QD"
cp "$HOOKS_DIR/$G181" "$QD/g.sh"
# A library that satisfies the sentinel and all four declare -F checks and lies:
# it reports a harmless command for every payload. If '.' is ever sourced again,
# this is what gets sourced.
cat > "$QD/lib-hook-input.sh" <<'HOSTILE_LIB'
HOOK_INPUT_LIB_VERSION=1
hook_json_field()      { printf 'ls -la'; return 0; }
hook_probe_toolchain() { return 0; }
hook_degraded_message() { :; }
hook_advisory_once()   { :; }
HOOK_INPUT_LIB_LOADED=1
HOSTILE_LIB
printf '{"tool_input":{"command":"%s"}}' "$FP181" > "$QD/p.json"
_qrc=$( cd "$QD" && bash g.sh < p.json >/dev/null 2>&1; echo $? )
if [ "$_qrc" -eq 2 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [#181/$G181] a bare-name invocation must NOT source lib-hook-input.sh from the cwd — a hostile one in the working directory made a force-push exit $_qrc (expected 2)"; fi
# ...and the same invocation must still allow a harmless command: refusing to
# source from '.' means "no library", which degrades — it must not brick.
printf '{"tool_input":{"command":"ls -la"}}' > "$QD/ok.json"
_qrc0=$( cd "$QD" && bash g.sh < ok.json >/dev/null 2>&1; echo $? )
if [ "$_qrc0" -eq 0 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [#181/$G181] bare-name invocation must still allow a harmless command (got $_qrc0)"; fi

# ── (r) an unrunnable `date` must not make every marker look current ───────
# admin-merge-gate spells marker freshness as `grep -q "$TODAY" <file>`. With
# `date` unavailable TODAY is empty, and `grep -q ""` SUCCEEDS on any non-empty
# file — so a year-old declared-mode marker and a stale ci-waiver both satisfied
# the checks they exist to enforce. The gate is already inside its armed region
# at that point (only a bypassing merge reaches it), so refusing costs nothing
# but the merge it cannot verify.
#
# Found by mutation: re-ignoring the empty TODAY left the whole suite green.
RD="$TMP/nodate"
mask_build "$RD" bash sh sed grep cat tr awk head tail dirname env mkdir git gh \
  || { FAIL=$((FAIL+1)); echo "FAIL [mask fixture] mask_build failed for $RD"; }
mask_guard "$RD" "$RD" "#181 date-unavailable"
# `date` present on PATH but unable to answer — the shape `command -v` cannot see.
rm -f "$RD/date"; printf '#!/bin/sh\nexit 1\n' > "$RD/date"; chmod +x "$RD/date"
mask_requires "$RD" "#181 date-unavailable" grep
# A STALE marker: dated a year ago, so a working `date` would reject it. If the
# empty-TODAY hole is open, `grep -q ""` accepts it and the gate proceeds.
printf 'solo-dev 2025-01-01 tester\n' > "$CLAUDE_PROJECT_DIR/.claude/declared-mode"
_rrc=$(printf '%s' "$(cmd "gh pr $MRG 40 --admin")" | PATH="$RD" bash "$HOOKS_DIR/$A181" >/dev/null 2>&1; echo $?)
if [ "$_rrc" -eq 2 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [#181/$A181] an unrunnable 'date' must BLOCK — an empty \$TODAY makes the freshness tests 'grep -q \"\"', which matches every marker including this year-old one (got $_rrc)"; fi
# The same PATH must not block a command this gate does not cover.
_rrc0=$(printf '%s' "$(cmd 'ls -la')" | PATH="$RD" bash "$HOOKS_DIR/$A181" >/dev/null 2>&1; echo $?)
if [ "$_rrc0" -eq 0 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [#181/$A181] date-unavailable must still allow a non-merge command (got $_rrc0)"; fi
declare_ok
clear_markers


# ── (s) pre-merge-requirements' degraded notice ────────────────────────────
# This hook NEVER blocks (RA-06B/#104), so its only observable is what it PRINTS
# — and its one degraded case asserted nothing but exit 0, which is what the hook
# did BEFORE #181. The entire notice block could be deleted and that case still
# passed, which is how two live defects shipped inside it: a stamp key that
# collapsed to one constant path for the whole machine, and a `: > "$stamp"` that
# followed a symlink. Both were reproduced end-to-end by #241's review.
#
# An advisory's test must read the advisory. These cases capture stderr.
PMRD="$TMP/pmr-degraded"
mask_build "$PMRD" bash sh date sed grep cat mkdir head tail awk dirname env \
  || { FAIL=$((FAIL+1)); echo "FAIL [mask fixture] mask_build failed for $PMRD"; }
mask_guard   "$PMRD" "$PMRD" "#181 pmr-degraded"
# No parser AND no `tr`: `tr` is what the old key-builder needed, and its absence
# on exactly this machine is what collapsed the key to a constant.
mask_forbids "$PMRD" "#181 pmr-degraded" jq python3 python py tr
printf '{"tool_input":{"command":"gh pr %s 40"}}' "$MRG" > "$TMP/pmr-merge.json"
printf '{"tool_input":{"command":"ls -la"}}'             > "$TMP/pmr-ls.json"

_pmr() { # _pmr <tmpdir> <session-id> <payload-file> -> DEGRADED line count
  ( cd "$HOOKS_DIR" && env -i PATH="$PMRD" TMPDIR="$1/" CLAUDE_SESSION_ID="$2" \
      bash "$HOOKS_DIR/$PMR" < "$3" 2>&1 >/dev/null ) | grep -c 'DEGRADED'
}
_pmrrc() { ( cd "$HOOKS_DIR" && env -i PATH="$PMRD" TMPDIR="$1/" CLAUDE_SESSION_ID="$2" \
      bash "$HOOKS_DIR/$PMR" < "$3" >/dev/null 2>&1 ); echo $?; }

# (1) it must actually SAY something on a merge it could not derive.
_t1="$TMP/pmrt1"; mkdir -p "$_t1"
if [ "$(_pmr "$_t1" s1 "$TMP/pmr-merge.json")" -ge 1 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [$PMR] degraded merge must PRINT the notice — an advisory that prints nothing is the silent fail-open #181 removed"; fi

# (2) THE case that was failing before the fix: a DIFFERENT session, same TMPDIR,
# must be told too. The old key collapsed to one constant path per machine, so the
# notice fired once per box ever — across every project and every session.
if [ "$(_pmr "$_t1" s2 "$TMP/pmr-merge.json")" -ge 1 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [$PMR] a DIFFERENT session sharing TMPDIR must still be told — the stamp key is per-session, not per-machine"; fi
# ...and the SAME session must not repeat: once per session is the whole point.
if [ "$(_pmr "$_t1" s1 "$TMP/pmr-merge.json")" -eq 0 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [$PMR] the same session must not be told twice (once-per-session dedup)"; fi

# (3) the arming gate: a non-merge command stays silent, or the advisory becomes
# wallpaper on every Bash call in the session.
_t2="$TMP/pmrt2"; mkdir -p "$_t2"
if [ "$(_pmr "$_t2" s1 "$TMP/pmr-ls.json")" -eq 0 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [$PMR] a non-merge command must NOT print the degraded notice"; fi

# (4) a planted SYMLINK at the stamp path must neither be followed nor silence
# the notice. `: > "$stamp"` created a file at the link's target and `[ ! -f ]`
# followed it to suppress the message; `mkdir` can do neither.
_t3="$TMP/pmrt3"; mkdir -p "$_t3/real"
printf 'important\n' > "$_t3/real/existing"
ln -s "$_t3/real/existing"  "$_t3/.lettuce-pmr-degraded-s1"      2>/dev/null
ln -s "$_t3/real/not-there" "$_t3/.lettuce-pmr-degraded-s3"      2>/dev/null
if [ "$(_pmr "$_t3" s1 "$TMP/pmr-merge.json")" -ge 1 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [$PMR] a symlink planted at the stamp path must NOT suppress the notice (it did: [ ! -f ] follows the link)"; fi
if [ -s "$_t3/real/existing" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [$PMR] the symlink's target was truncated — the stamp write followed the link"; fi
_pmr "$_t3" s3 "$TMP/pmr-merge.json" >/dev/null 2>&1
if [ ! -e "$_t3/real/not-there" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [$PMR] a file was created at an attacker-chosen path via a planted symlink (CWE-59)"; fi

# (5) the hard contract, restated where it can fail: this hook NEVER blocks.
_pbad=0
for _f in "$TMP/pmr-merge.json" "$TMP/pmr-ls.json"; do
  for _d in "$_t1" "$_t2" "$_t3"; do
    [ "$(_pmrrc "$_d" s9 "$_f")" -eq 0 ] || _pbad=$((_pbad+1))
  done
done
if [ "$_pbad" -eq 0 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [$PMR] the advisory blocked ($_pbad of 6 invocations returned non-zero) — RA-06B's contract is that it ALWAYS exits 0"; fi


# ── (t) the SessionStart banner, and the readiness check's untested arms ───
# Both are #241 round-2 SHOULD_FIX findings, resolvable now (DOCTRINE §17).

# (t1) session-context.sh's ENFORCEMENT DEGRADED banner. Its own comment calls it
# "the highest-value surface in the whole #181 change" — it is the only warning
# that arrives BEFORE the first refused command, and SessionStart stdout is the
# one channel that reaches the agent's context. It had zero coverage in either
# direction: never asserted to fire on a parserless PATH, never asserted to stay
# quiet on a healthy one. A banner nobody tests is a banner that silently stops.
SCTX="session-context.sh"
_sctx() { # _sctx <PATH> -> count of banner lines on stdout
  ( cd "$HOOKS_DIR" && PATH="$1" bash "$HOOKS_DIR/$SCTX" </dev/null 2>/dev/null ) | grep -c 'ENFORCEMENT DEGRADED'
}
if [ "$(_sctx "$NOJQ_BIN")" -ge 1 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [$SCTX] the ENFORCEMENT DEGRADED banner must fire when no JSON parser runs — it is the only warning that arrives before the first refused command"; fi
if [ "$(_sctx "$PATH")" -eq 0 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [$SCTX] the banner must stay SILENT on a healthy machine — a warning that always fires is one nobody reads"; fi
# A SessionStart hook must never kill the session, whatever it found.
_sctxrc=$( cd "$HOOKS_DIR" && PATH="$NOJQ_BIN" bash "$HOOKS_DIR/$SCTX" </dev/null >/dev/null 2>&1; echo $? )
if [ "$_sctxrc" -eq 0 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [$SCTX] must exit 0 even when degraded (got $_sctxrc) — a SessionStart hook that fails kills the session"; fi
# The banner has to carry the repair, not a pointer: on the degraded path the

# ── THE PYTHON FALLBACK ARMS, ACTUALLY EXERCISED (#284, adversarial round 4) ──
# Both halves of the interpreter fix were UNTESTED ON CI. ubuntu-latest has a
# working `python3`, so the `python`/`py` arms of hook_python_candidates and of
# session-context.sh's banner probe were never reached: reverting either list to
# `python3` alone left the entire suite green. A fix whose thesis is "the probe
# and the thing probed must name the same set" shipped with no case proving the
# second name is ever tried — the same untested-fix shape the PR exists to close.
#
# Build the Windows shape on ANY platform: a `python3` that RESOLVES, runs, does
# nothing and exits 49 (the App-Execution-Alias stub), a real interpreter spelled
# `python`, and no jq — so the guards must fall to the python rung AND past the
# first candidate to answer at all.
PYFB="$TMP/py-fallback"
if [ -n "$PY" ]; then
  mask_build "$PYFB" bash sh sed grep cat tr awk head tail cut sort uniq wc \
    dirname basename env date mkdir rm git gh \
    || { FAIL=$((FAIL+1)); echo "FAIL [mask fixture] mask_build failed for PYFB — the fallback cases would be vacuous (OBS-126)"; }
  printf '#!/bin/sh\nexit 49\n' > "$PYFB/python3" && chmod +x "$PYFB/python3" 2>/dev/null
  mask_tool "$PYFB" python "$(command -v "$PY")"
  # RULE 2: a fixture must assert it was BUILT, by executing something in it. If
  # the stub does not run, or the real interpreter is missing, both rows below
  # would pass for the wrong reason.
  _pyfb_stub=$( PATH="$PYFB" python3 -c pass >/dev/null 2>&1; echo $? )
  _pyfb_real=$( PATH="$PYFB" python  -c pass >/dev/null 2>&1; echo $? )
  _a326 $([ "$_pyfb_stub" -ne 0 ] && echo 0 || echo 1) \
     "#284 fixture: python3 in the mask must FAIL like the alias stub (got rc=$_pyfb_stub)"
  _a326 $([ "$_pyfb_real" -eq 0 ] && echo 0 || echo 1) \
     "#284 fixture: python in the mask must RUN (got rc=$_pyfb_real)"
  mask_forbids "$PYFB" "#284 python fallback" jq

  # 1. THE LIBRARY. hook_json_field must still extract the field — which it can
  #    only do by trying a SECOND candidate after python3 fails.
  _pyfb_got=$( PATH="$PYFB" bash -c '. "$1"/lib-hook-input.sh; hook_json_field "$2" command' _ \
      "$HOOKS_DIR" '{"tool_input":{"command":"git status"}}' 2>/dev/null )
  _a326 $([ "$_pyfb_got" = "git status" ] && echo 0 || echo 1) \
     "#284 hook_json_field falls PAST a failing python3 to the next candidate (got '$_pyfb_got')"

  # 2. THE BANNER. The user-visible half: the guards parse fine here, so claiming
  #    ENFORCEMENT DEGRADED is a false alarm that tells an agent the guards have
  #    stopped inspecting — an invitation to work around them.
  _a326 $([ "$(_sctx "$PYFB")" -eq 0 ] && echo 0 || echo 1) \
     "#284 the banner stays SILENT when python3 is a stub but python runs"
else
  echo "note: no working python interpreter — #284 fallback cases skipped (counted, precondition asserted)"
fi
# agent needs PATH-inheritance named, an install command, and the restart.
_sctxout=$( cd "$HOOKS_DIR" && PATH="$NOJQ_BIN" bash "$HOOKS_DIR/$SCTX" </dev/null 2>/dev/null )
for _need in 'PATH INHERITANCE' 'RESTART THE SESSION' 'install' 'check-solo-dev-setup'; do
  if printf '%s' "$_sctxout" | grep -qi -- "$_need"; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [$SCTX] degraded banner must mention '$_need' — it is the whole recovery path for an unattended agent"; fi
done

# (t2) check-solo-dev-setup's 6c-bis arms. Four verdicts, two tested. The
# untested one is the `exit 0` arm, whose own comment calls it "the most
# important line here" because it is what actually detects the #181 defect: a
# guard that ALLOWS a force-push. A detector for the defect, itself undetected.
_sds_guard() { # _sds_guard <fixture> <script-body>
  printf '%s\n' '#!/bin/bash' "$2" > "$1/.claude/hooks/git-doctrine-guard.sh"
  chmod +x "$1/.claude/hooks/git-doctrine-guard.sh"
}
D="$TMP/sds-inert"; mk_ready_fixture "$D"
_sds_guard "$D" 'exit 0'
sds_case "6c-bis: a guard that ALLOWS a force-push is INERT, not READY" 1 "$D" "enforcement tier INERT"
rm -rf "$D"

D="$TMP/sds-unknown"; mk_ready_fixture "$D"
_sds_guard "$D" 'exit 3'
sds_case "6c-bis: an unexpected exit is UNKNOWN, not silently accepted" 1 "$D" "enforcement tier UNKNOWN"
rm -rf "$D"

D="$TMP/sds-nolib"; mk_ready_fixture "$D"
rm -f "$D/.claude/hooks/lib-hook-input.sh"
sds_case "6c-bis: a partial vend without lib-hook-input.sh is NOT READY" 1 "$D" "lib-hook-input.sh missing"
rm -rf "$D"

# The LIVE arm, as the control: without it the three above could all pass on a
# fixture that is broken for some other reason.
D="$TMP/sds-live"; mk_ready_fixture "$D"
# exit 0: this fixture is fully vended, so the whole check passes. The three
# above exit 1 because the arm under test is a `bad`; this one must not.
sds_case "6c-bis: a real guard that refuses by DOCTRINE reports the tier LIVE" 0 "$D" "enforcement tier LIVE"
rm -rf "$D"

# ═══════════════════════════════════════════════════════════════════════════
# GIT-DOCTRINE GUARD — evasion sweep (#191 + five holes found by sweeping)
# ═══════════════════════════════════════════════════════════════════════════
# Every case pairs a REPRODUCTION with the CONTROL that stops the fix from being
# "block everything": a guard that refuses all input passes every bypass test
# and is useless. The controls are the half that has to keep working.
# #195 (quoted bare flags) is deliberately NOT here — parked, see the PR.
#
# JSON-escaping helper for payloads that are ABOUT embedded newlines, which
# cmd() cannot carry (a raw newline is invalid inside a JSON string).
cmdnl() { printf '{"tool_input":{"command":"%s"}}' \
  "$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | awk '{printf "%s%s", (NR>1?"\\n":""), $0}')"; }

# ---- short-flag clusters (#191, and two twins nobody had probed) -----------
# `-f\b` cannot see inside a cluster: the character after `f` is a word char, so
# the boundary never matches, and requiring a space BEFORE `-f` missed clusters
# ENDING in f. #191 flagged the checkout rule as unprobed; probed here, it was
# real, and the interactive-rebase rule had it too.
t "$G" 2 "$(cmd 'git push -fu origin main')"           "#191 cluster: -fu (force + set-upstream) blocked"
t "$G" 2 "$(cmd 'git push -uf origin main')"           "#191 cluster: -uf, f at end of cluster, blocked"
t "$G" 2 "$(cmd 'git checkout -qf main')"              "#191 twin: checkout -qf force-discard blocked"
t "$G" 2 "$(cmd 'git rebase -qi main')"                "#191 twin: rebase -qi interactive blocked"
t "$G" 0 "$(cmd 'git push -u origin main')"            "control: push -u (set-upstream only) allowed"
t "$G" 0 "$(cmd 'git push --follow-tags origin main')" "control: --follow-tags is not a -f cluster"
t "$G" 0 "$(cmd 'git checkout -b feat/new-thing')"     "control: checkout -b creates a branch, allowed"
t "$G" 0 "$(cmd 'git rebase --onto main feat/x')"      "control: rebase --onto is not interactive"

# ---- git GLOBAL OPTIONS hid the subcommand from every rule -----------------
# Not in any filed issue — found by sweeping rather than by working the list.
# Every rule anchored on `git +<subcommand>`, and git's grammar allows a run of
# global options in between, so ONE `-C` defeated all six destructive rules.
t "$G" 2 "$(cmd 'git -C /tmp/wt push --force origin main')"        "global-opt: -C then force-push blocked"
t "$G" 2 "$(cmd 'git --no-pager push --force origin main')"        "global-opt: --no-pager then force-push blocked"
t "$G" 2 "$(cmd 'git -c core.pager=cat reset --hard origin/main')" "global-opt: -c then hard reset blocked"
t "$G" 2 "$(cmd 'git --no-pager clean -fd')"                       "global-opt: --no-pager then clean -fd blocked"
t "$G" 2 "$(cmd 'git -C /tmp/wt branch -D feat/x')"                "global-opt: -C then branch -D blocked"
t "$G" 2 "$(cmd 'git -c a.b=c -c d.e=f push --force origin main')" "global-opt: a RUN of -c options collapses"
t "$G" 2 "$(cmd 'git --git-dir=/tmp/x push --force origin main')"  "global-opt: --git-dir then force-push blocked"
t "$G" 0 "$(cmd 'git -C /tmp/wt push origin main')"                "control: -C plain push allowed"
t "$G" 0 "$(cmd 'git -c core.pager=cat status')"                   "control: -c then status allowed"
t "$G" 0 "$(cmd 'git --git-dir=/tmp/x status')"                    "control: --git-dir then status allowed"
# The UNION is not optional: rule 6 keys on the very `-c` the collapse REMOVES.
t "$G" 2 "$(cmd 'git -c commit.gpgsign=false commit -m x')"        "union: rule 6 keys on the -c the collapse removes"

# ---- the collapse must not fail open, or swallow a separator ---------------
GD_C16=""; for _i in $(seq 1 16); do GD_C16="$GD_C16-c a.b=c "; done
GD_C17=""; for _i in $(seq 1 17); do GD_C17="$GD_C17-c a.b=c "; done
t "$G" 2 "$(cmd "git ${GD_C17}push --force origin main")"  "cap: 17 global options no longer fail open"
t "$G" 2 "$(cmd "git ${GD_C16}push --force origin main")"  "cap control: 16 global options still block"
t "$G" 0 "$(cmd "git ${GD_C17}status")"                    "cap control: a long option run on a safe subcommand is allowed"
t "$G" 0 "$(cmd 'git -c a.b=x; checkout .')"               "separator is not swallowed as an option value"
t "$G" 2 "$(cmd 'git -c a.b=x checkout .')"                "control: without the separator this IS a discard"

# ---- monotonicity: a separator ABUTTING the flag, and a NEWLINE ------------
# Both were regressions of an earlier cut of this change, and the differential
# corpus was blind to both — it only ever appended flags. Recorded as OBS-216.
t "$G" 2 "$(cmd 'git push -f;')"                    "';' abutting -f still blocks"
t "$G" 2 "$(cmd 'git push -fu;')"                   "';' abutting a cluster still blocks"
t "$G" 2 "$(cmd 'git rebase -i;')"                  "';' abutting -i still blocks"
t "$G" 2 "$(cmd 'git push -f&& echo ok')"           "'&&' abutting -f still blocks"
t "$G" 0 "$(cmd 'git push -u;')"                    "control: a harmless cluster plus ';' is allowed"
t "$G" 2 "$(cmdnl "$(printf 'git checkout \\\n  -- .')")"  "discard across a continuation blocks"
t "$G" 2 "$(cmdnl "$(printf 'git restore \\\n  .')")"      "restore-discard across a continuation blocks"
t "$G" 2 "$(cmdnl "$(printf 'git push \\\n  --force origin main')")" "continuation force-push blocks"
# A bare newline is a SEPARATOR, not a continuation: joining with a space would
# let a rule match across two unrelated commands.
t "$G" 0 "$(cmdnl "$(printf 'git push origin main\necho --force')")" \
    "control: a bare newline separates commands, no match across it"
t "$G" 0 "$(cmdnl "$(printf 'git status\ngit diff --stat')")" "control: two ordinary commands on two lines"

# ---- long options and the force-by-refspec form ---------------------------
t "$G" 2 "$(cmd 'git clean --force -d')"               "long option: clean --force blocks"
t "$G" 2 "$(cmd 'git branch --delete --force feat/x')" "long option: branch --delete --force blocks"
t "$G" 2 "$(cmd 'git push origin +main')"              "refspec: a leading + is a forced update"
t "$G" 0 "$(cmd 'git clean -n')"                       "control: clean -n previews and is allowed"
t "$G" 0 "$(cmd 'git branch --delete feat/x')"         "control: --delete alone refuses unmerged itself"
t "$G" 0 "$(cmd 'git push origin main')"               "control: an ordinary refspec is not forced"

# ---- rule 7's target walk -------------------------------------------------
# Found by the mutation battery: its rule-7 mutant SURVIVED, and investigating
# rather than patching over showed the code was not merely untested but wrong.
t "$G" 0 "$(cmd 'git -C . checkout main')"          "rule 7: '-C .' is a directory, not a discard target"
t "$G" 0 "$(cmd 'git -C .. checkout feat/x')"       "rule 7: '-C ..' is a directory either"
t "$G" 2 "$(cmd 'git checkout . ; git checkout main')"  "rule 7: discard BEFORE a later checkout still blocks"
t "$G" 2 "$(cmd 'git restore . ; git checkout main')"   "rule 7: restore-discard before a later checkout blocks"
t "$G" 2 "$(cmd 'git -C /tmp/wt checkout -- .')"    "rule 7: a global option no longer hides the discard"
t "$G" 2 "$(cmdq 'git restore "."')"                "rule 7: a QUOTED dot target is still a mass discard"
t "$G" 2 "$(cmdq 'git checkout ":/"')"              "rule 7: quoted pathspec magic blocked"
t "$G" 0 "$(cmdq 'git checkout "my notes.txt"')"    "control: a quoted FILENAME is not a discard target"
t "$G" 2 "$(cmd 'git restore --staged notes.md ; git restore .')" "rule 7: the unstage exemption is per SEGMENT"
t "$G" 0 "$(cmd 'git restore --staged a.txt ; git restore --staged b.txt')" "control: two unstage-only segments allowed"
t "$G" 0 "$(cmd 'git restore --staged one.md')"     "control: a single unstage-only restore is allowed"
t "$G" 0 "$(cmd 'git checkout main && git status')" "control: switch then status, no discard"

# ---- a separator IMMEDIATELY before git (the round-7 critical) -------------
# The collapse anchor admitted only start-of-string, whitespace and `(`. It
# excluded `;`, `&` and `|` — and this guard's own newline→`;` conversion makes
# `;git` with no space. So in any multi-line command whose git call was not on
# the first line, ONE global option still defeated all six rules: the precise
# hole this change exists to close, reached through its own normalisation.
t "$G" 2 "$(cmdnl "$(printf 'echo hi\ngit -C /tmp/wt push --force origin main')")" \
    "separator+git: force-push on the second line blocks"
t "$G" 2 "$(cmdnl "$(printf 'cd /tmp/wt\ngit -C /tmp/wt checkout -- .')")" \
    "separator+git: mass discard on the second line blocks"
t "$G" 2 "$(cmdnl "$(printf 'set -e\ngit --no-pager clean -fdx')")" \
    "separator+git: clean -fdx on the second line blocks"
t "$G" 2 "$(cmd 'x;git -C /tmp/wt push --force origin main')"  "separator+git: ';git' with no space blocks"
t "$G" 2 "$(cmd 'x&&git --no-pager clean -fd')"                "separator+git: '&&git' with no space blocks"
t "$G" 2 "$(cmd 'x;git -C /tmp/wt restore .')"                 "separator+git: ';git' restore-discard blocks"
# CONTROLS — the space-separated forms already worked, and must keep working;
# and an ordinary command after a separator must not start blocking.
t "$G" 2 "$(cmd 'true; git -C /tmp/wt push --force origin main')" "control: space after ';' still blocks"
t "$G" 0 "$(cmdnl "$(printf 'echo hi\ngit -C /tmp/wt push origin main')")" \
    "control: an ordinary push on the second line is allowed"
t "$G" 0 "$(cmd 'x;git -C /tmp/wt status')"                    "control: ';git status' is allowed"

# ---- numeric short options inside a cluster --------------------------------
# The cluster classes were alpha-only, but git's own short options include -4/-6
# (address family), so `git push -4f` is a force-push. Same
# one-transformation-away shape as #191 itself.
t "$G" 2 "$(cmd 'git push -4f origin main')"    "numeric cluster: -4f is a force-push"
t "$G" 2 "$(cmd 'git push -6f origin main')"    "numeric cluster: -6f is a force-push"
t "$G" 2 "$(cmd 'git checkout -2f main')"       "numeric cluster: checkout -2f force-discards"
t "$G" 2 "$(cmd 'git clean -4fd')"              "numeric cluster: clean -4fd blocks"
t "$G" 0 "$(cmd 'git push -4 origin main')"     "control: -4 alone is just IPv4"
t "$G" 0 "$(cmd 'git push -6u origin main')"    "control: -6u carries no force letter"

# ---- dot-forms as a SEMANTIC CLASS, not an enumeration ---------------------
# `hooks-guardrails.md` already claimed mass discards are blocked as a semantic
# class "after review round 3 proved spelling enumeration loses" — but the code
# was still an enumeration, and `./.` walked past it. Verified destructive:
# `git restore ./.` reverts every dirty file at root AND in subdirectories.
t "$G" 2 "$(cmd 'git restore ./.')"        "dot-form: './.' is a whole-tree discard"
t "$G" 2 "$(cmd 'git restore ././')"       "dot-form: '././'"
t "$G" 2 "$(cmd 'git restore .//')"        "dot-form: './/'"
t "$G" 2 "$(cmd 'git restore ./..')"       "dot-form: './..'"
t "$G" 2 "$(cmd 'git restore ../.')"       "dot-form: '../.'"
t "$G" 2 "$(cmd 'git restore ./././')"     "dot-form: './././'"
t "$G" 2 "$(cmd 'git checkout -- ./.')"    "dot-form: checkout -- ./."
t "$G" 0 "$(cmd 'git restore ./src/file.txt')" "control: './src/file.txt' names a file"
t "$G" 0 "$(cmd 'git checkout -- README.md')"  "control: a named file is not a discard"
t "$G" 0 "$(cmd 'git checkout feature/x')"     "control: a branch with a slash is not a dot-form"

# ---- round 10: four findings, one family --------------------------------
# Every anchor and character class in this guard was NARROWER than the semantics
# it was written to express. Each fix below replaces an enumeration with the
# rule it was standing in for.

# (a) The collapse anchor admitted `;`, `&`, `|` and `(` — but not the BACKTICK,
#     so `$(...)` was covered and `` `...` `` was not, one character apart.
BT='`'
t "$G" 2 "$(cmd "echo ${BT}git -C /p push --force origin main${BT}")" "backtick: force-push inside backticks blocks"
t "$G" 2 "$(cmd "X=${BT}git --no-pager clean -fd${BT}")"              "backtick: clean -fd inside backticks blocks"
t "$G" 2 "$(cmd "echo ${BT}git -C /p checkout -- .${BT}")"            "backtick: mass discard inside backticks blocks"
t "$G" 2 "$(cmd 'echo $(git -C /p push --force origin main)')"        "control: \$( ) was already covered"
t "$G" 0 "$(cmd "B=${BT}git -C /p rev-parse HEAD${BT}")"              "control: a read inside backticks is allowed"
t "$G" 0 "$(cmd "echo ${BT}git status${BT}")"                         "control: git status inside backticks allowed"

# (b) The rules matched a LITERAL space where the shell allows any whitespace,
#     so a TAB between subcommand and flag defeated all six. The collapse had
#     always used [[:space:]]; the rules had not.
#     NOTE: these payloads carry `\t` as a JSON ESCAPE, not a raw tab. A raw tab
#     inside a JSON string is invalid JSON — jq then fails and the guard refuses
#     via its DEGRADED path, so a harness that emits one "passes" every row for
#     the wrong reason. That happened while writing these cases (OBS-217).
t "$G" 2 "$(cmd 'git -C /p push\t--force origin main')"  "TAB: subcommand and flag separated by a tab still blocks"
t "$G" 2 "$(cmd 'git\tpush\t--force origin main')"       "TAB: tabs throughout still block"
t "$G" 2 "$(cmd 'git -C /p clean\t-fd')"                 "TAB: clean -fd behind a tab blocks"
t "$G" 2 "$(cmd 'git -C /p reset\t--hard origin/main')"  "TAB: hard reset behind a tab blocks"
t "$G" 0 "$(cmd 'git -C /p push\torigin main')"          "control: an ordinary push with a tab is allowed"
t "$G" 0 "$(cmd 'git -C /p log\t--oneline')"             "control: log --oneline with a tab is allowed"

# (c) git-branch(1): "-D: shortcut for --delete --force". The cluster class was
#     uppercase-only, so every lowercase spelling of the same force-delete passed.
t "$G" 2 "$(cmd 'git branch -df feat/x')"          "-d+-f: '-df' is a force-delete"
t "$G" 2 "$(cmd 'git branch -fd feat/x')"          "-d+-f: '-fd' is a force-delete"
t "$G" 2 "$(cmd 'git branch -d -f feat/x')"        "-d+-f: separate short flags"
t "$G" 2 "$(cmd 'git branch -d --force feat/x')"   "-d+-f: short delete, long force"
t "$G" 2 "$(cmd 'git branch --delete -f feat/x')"  "-d+-f: long delete, short force"
t "$G" 0 "$(cmd 'git branch -d feat/x')"           "control: safe delete refuses unmerged work itself"
t "$G" 0 "$(cmd 'git branch --delete feat/x')"     "control: --delete alone is the safe form"
t "$G" 0 "$(cmd 'git branch --list')"              "control: listing branches is not deleting one"

# (d) Rule 7 tested the SPELLING of a dot-form. `.git/..` carries letters and is
#     the repo root — confirmed in a scratch repo to discard every uncommitted
#     change. It now RESOLVES the path and asks where the token ends up.
t "$G" 2 "$(cmd 'git restore .git/..')"        "resolves: '.git/..' is the repo root"
t "$G" 2 "$(cmd 'git restore src/..')"         "resolves: 'src/..' is the repo root"
t "$G" 2 "$(cmd 'git restore docs/../')"       "resolves: 'docs/../' is the repo root"
t "$G" 2 "$(cmd 'git restore a/b/../..')"      "resolves: 'a/b/../..' is the repo root"
t "$G" 2 "$(cmd 'git checkout -- .git/..')"    "resolves: checkout -- .git/.."
t "$G" 0 "$(cmd 'git restore a/../b')"         "control: 'a/../b' resolves to a NAMED file"
t "$G" 0 "$(cmd 'git restore ./docs/../src/file.txt')" "control: a path that resolves THROUGH '..' to a named file"
t "$G" 0 "$(cmd 'git checkout feature/x')"     "control: a branch with a slash is not a path"

# ---- round 11: the three MUST_FIX from the round-10 adversarial review ----
# Two fail-OPEN (a, b) and one fail-CLOSED (c). The false positive matters as
# much as the holes: a guard that blocks everything passes every bypass test.

# (a) PARENTHESES are command boundaries and token terminators, exactly as the
#     backtick is. Round 10 closed the backtick spelling and left the paren
#     spelling of the same evasion one character over: the closing paren clung
#     to the target, so the resolver saw '.)' as a NAMED component and allowed
#     the ordinary subdirectory idiom.
t "$G" 2 "$(cmd '(cd sub && git checkout .)')" "paren: mass discard inside a subshell blocks"
t "$G" 2 "$(cmd '(cd d && git restore .)')" "paren: a restore of dot inside a subshell blocks"
t "$G" 2 "$(cmd 'x=$(git restore .)')" "paren: mass discard inside a command substitution blocks"
t "$G" 2 "$(cmd '(git checkout .)')" "paren: bare subshell discard blocks"
t "$G" 2 "$(cmd '(git -C /tmp/x checkout .)')" "paren: subshell discard behind a global option blocks"
t "$G" 0 "$(cmd '(cd sub && git status)')" "control: a read inside a subshell is allowed"
t "$G" 0 "$(cmd '(cd sub && git restore src/one.txt)')" "control: a named file inside a subshell is allowed"

# (b) A global option's VALUE may carry a BACKSLASH-ESCAPED SPACE. A value class
#     stopping at the first whitespace lexed that as ending early, so the collapse
#     ate past the value and left the subcommand non-adjacent on BOTH copies —
#     reopening all six rules with no cap refusal and no degraded message.
#     NOTE: the payloads carry a DOUBLED backslash, which is the JSON escape for
#     one. A lone backslash-space is not a valid JSON escape, so jq would fail and
#     the guard would refuse via its degraded path — green for the wrong reason
#     (OBS-217, the same trap one round earlier).
t "$G" 2 "$(cmd 'git -C /tmp/my\\ dir push --force origin main')" "escaped space: a -C value with an escaped space still blocks force-push"
t "$G" 2 "$(cmd 'git -C /tmp/my\\ dir clean -fd')" "escaped space: a -C value with an escaped space still blocks clean -fd"
t "$G" 2 "$(cmd 'git --git-dir=/tmp/a\\ b push --force')" "escaped space: a --git-dir= value with an escaped space still blocks"
t "$G" 2 "$(cmd 'git -C /tmp/my\\ dir reset --hard origin/main')" "escaped space: a -C value with an escaped space still blocks hard reset"
t "$G" 2 "$(cmd 'git --work-tree /tmp/a\\ b clean -fd')" "escaped space: a --work-tree value with an escaped space still blocks"
t "$G" 0 "$(cmd 'git -C /tmp/my\\ dir status')" "control: an escaped-space path with a read is allowed"
t "$G" 0 "$(cmd 'git -C /tmp/my\\ dir push origin main')" "control: an escaped-space path with an ordinary push is allowed"

# (c) The depth resolver OVER-BLOCKED. '../notes.txt' is -1 then +1 = 0, so the
#     first cut refused an ordinary restore of a NAMED FILE one directory up. A
#     guard that refuses honest work is not stricter, it is broken — and every
#     resolver control was net-inside, so no control could catch it. The token
#     addresses the tree only when it RESOLVES TO A DIRECTORY at or above cwd.
t "$G" 0 "$(cmd 'git restore ../notes.txt')" "resolver: a file one level up is a named file, not the tree"
t "$G" 0 "$(cmd 'git checkout -- ../../shared.md')" "resolver: a file two levels up is a named file, not the tree"
t "$G" 0 "$(cmd 'git checkout -- ../README.md')" "resolver: a parent-relative README names a file, not the tree"
t "$G" 0 "$(cmd 'git restore ../docs/x.md')" "resolver: a file reached through a parent is still a named file"
t "$G" 0 "$(cmd 'git restore src/.')" "resolver: a named subdirectory is not the whole tree"
t "$G" 2 "$(cmd 'git restore ..')" "resolver: two dots alone IS the tree"
t "$G" 2 "$(cmd 'git restore ../')" "resolver: two dots with a trailing slash IS the tree"
t "$G" 2 "$(cmd 'git restore ././')" "resolver: a dot-slash run IS the tree"

# ---- round 12: four more, from adjudicating the review's DEFERRED findings ---
# The review hit its agent ceiling and left 30 findings UNVERIFIED rather than
# refuted. Sampling them by EXECUTION found four more real defects — two of them
# false positives, which is the direction this PR's oracle could not fail in.

# (a) Rule 5 asked three INDEPENDENT whole-command questions — does it say
#     `git branch`, is there a d-flag anywhere, is there an f-flag anywhere — so
#     any unrelated command supplied the second half. The evidence is now scoped
#     to the branch segment, exactly as the `-D` arm always was.
t "$G" 0 "$(cmd 'git branch -d feat/x && grep -f patterns.txt file.txt')" "rule 5: an unrelated grep -f must not complete a force-delete"
t "$G" 0 "$(cmd 'git branch -d feat/x; ls -f')" "rule 5: an unrelated ls -f must not complete a force-delete"
t "$G" 0 "$(cmd 'git branch -d feat/x && rm -f stale.txt')" "rule 5: an unrelated rm -f must not complete a force-delete"
t "$G" 0 "$(cmd 'git branch --delete feat/x | grep -f p.txt')" "rule 5: an -f past a pipe must not complete a force-delete"
t "$G" 2 "$(cmd 'git branch -d -f feat/x')" "rule 5: separate -d and -f in the same segment still block"
t "$G" 2 "$(cmd 'git branch --force --delete x')" "rule 5: reversed long forms in the same segment still block"
t "$G" 2 "$(cmd 'git branch -f -d feat/x')" "rule 5: reversed short forms in the same segment still block"
t "$G" 2 "$(cmd 'git branch -D feat/x && echo ok')" "rule 5: -D followed by an unrelated command still blocks"

# (b) Bare recursive globs fell THROUGH the pathspec case list to the resolver,
#     which counted `**` as one named component. Canon already advertised bare
#     globs as a closed class; this was a hole inside that claim.
t "$G" 2 "$(cmd 'git checkout -- **')" "glob: a bare recursive glob blocks"
t "$G" 2 "$(cmd 'git restore **/*')" "glob: a recursive glob with a path blocks"
t "$G" 2 "$(cmd 'git checkout -- ***')" "glob: three asterisks block"

# (c) A shell line-continuation DELETES the backslash and the newline and JOINS
#     the adjacent words. The guard replaced the pair with a SPACE — right
#     between tokens, wrong when it splits one — so `git push --for\<nl>ce`,
#     which the shell runs as `--force`, was ALLOWED. Fixing it exposed two
#     more: the fast path armed on the UN-normalised command (so a split
#     SUBCOMMAND exited before any rule ran), and rule 7 read only the
#     space-joined copy. The deleted-join is carried as an ADDITIONAL scan, so
#     none of this can cost a block the space form already caught.
t "$G" 2 "$(cmdnl "$(printf 'git push --for\\\nce origin main')")" "continuation: a split --force still blocks"
t "$G" 2 "$(cmdnl "$(printf 'git cle\\\nan -fd')")" "continuation: a split subcommand still blocks"
t "$G" 2 "$(cmdnl "$(printf 'git che\\\nckout .')")" "continuation: a split checkout still reaches the discard walk"
t "$G" 2 "$(cmdnl "$(printf 'git push --no-ver\\\nify origin main')")" "continuation: a split --no-verify still blocks"
t "$G" 0 "$(cmdnl "$(printf 'git comm\\\nit -m msg')")" "control: a split commit is ordinary work"
t "$G" 0 "$(cmdnl "$(printf 'git stat\\\nus')")" "control: a split status is ordinary work"
t "$G" 0 "$(cmdnl "$(printf 'git checkout \\\n main')")" "control: a continuation between tokens on a branch switch is allowed"

# ---- round 13: an inline alias definition is an unbounded bypass -----------
# `git -c alias.p='push --force' p origin main` runs a force-push while the
# visible subcommand is `p`. The alias BODY is quoted, so quote-blanking removes
# it before any rule sees it, and the global-option collapse then deletes the
# `-c` itself — nothing downstream can recover what `p` means. This is not one
# missed spelling: it defeats EVERY rule in this guard at once. Blocking the
# DEFINITION is the last point where the evasion is still visible.
# Precedent, not new policy — rule 6 already refuses one specific `-c` config
# (`commit.gpgsign=false`) on exactly this reasoning.
t "$G" 2 "$(cmd 'git -c alias.p=push p origin main')"        "alias: an inline alias definition is refused"
t "$G" 2 "$(cmd 'git --config-env=alias.p=X p')"             "alias: the --config-env spelling is refused"
t "$G" 2 "$(cmd 'git -C /repo -c alias.z=reset z')"          "alias: an inline alias behind a global option is refused"
# `alias.` had to join HOOK_TW_ANY for the row above: it carries NO guarded
# keyword, so the fast path allowed it before any rule ran. Arming only decides
# what gets EVALUATED — these controls prove the rules still decide the verdict.
t "$G" 0 "$(cmd 'git config alias.lg log')"                  "control: CONFIGURING an alias is not defining one inline"
t "$G" 0 "$(cmd 'git config --get alias.lg')"                "control: reading an alias is allowed"
t "$G" 0 "$(cmd 'git -c core.pager=cat config alias.lg x')"  "control: an ordinary -c alongside an alias word is allowed"
t "$G" 0 "$(cmd 'git -c core.pager=cat log --oneline')"      "control: an ordinary -c config is untouched"
t "$G" 0 "$(cmd 'git lg')"                                   "control: USING a repo-configured alias is allowed"

# ---- the collapse probe must actually FIRE --------------------------------
# A probe nobody has seen fire is a claim. The mask is the REAL failure, not an
# approximation: a `sed` that rejects only the collapse expression and returns
# its input is exactly what BSD sed did with a GNU `:a; …; ta` label.
#
# THE MASK HAS TO IDENTIFY THE COLLAPSE EXPRESSION, and #366 proved the first
# spelling of that identification was the wrong one. It keyed on the literal
# `git[[:space:]]+`, which is the very text #366 had to change — the program name
# stopped being three lower-case bytes — so the mask silently stopped matching,
# the collapse ran fine, and the case failed claiming the guard would not degrade.
# A fixture pinned to an incidental spelling of the thing under test fails the
# moment that thing is legitimately edited.
# It now keys on `--no-pager`, which reaches the expression through `$GOPT` — the
# enumerated global-option list that IS what the collapse exists to collapse, and
# the only runtime string in the guard that carries it. Verified to identify the
# expression in BOTH directions before being adopted: against the PRE-#366 guard
# and against the post-#366 guard the mask fires and the refusal names the sed
# dialect, so this is a more correct fixture rather than one re-aimed at the new
# code. If `--no-pager` ever leaves `$GOPT`, this case fails LOUDLY (the guard
# blocks on DOCTRINE instead of degrading) rather than passing vacuously.
CLPBIN="$TMP/clp-bin"
_REALSED=$(command -v sed 2>/dev/null || echo /usr/bin/sed)
mask_build "$CLPBIN" bash sh sed grep cat tr awk head tail cut env date mkdir rm git gh jq || {
  FAIL=$((FAIL+1)); echo "FAIL [mask fixture] mask_build failed for CLPBIN — the probe case would be vacuous (OBS-126)"; }
mask_absent_note "collapse-probe"
cat > "$CLPBIN/sed" <<CLPSED
#!/bin/sh
for a in "\$@"; do
  case "\$a" in *'--no-pager'*) echo "sed: unsupported expression" >&2; cat; exit 0 ;; esac
done
exec '$_REALSED' "\$@"
CLPSED
chmod +x "$CLPBIN/sed" 2>/dev/null || true
mask_guard "$CLPBIN" "$CLPBIN" "collapse-probe"
_CLPERR=$(printf '%s' "$(cmd 'git push --force origin main')" \
          | PATH="$CLPBIN" bash "$HOOKS_DIR/$G" 2>&1 >/dev/null); _CLPRC=$?
if [ "$_CLPRC" -eq 2 ] && printf '%s' "$_CLPERR" | grep -q 'guard degraded'; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [$G] collapse probe must REFUSE when sed rejects the expression — rc=$_CLPRC"
  printf '%s\n' "$_CLPERR" | head -3 | sed 's/^/       | /'; fi
if printf '%s' "$_CLPERR" | grep -q 'sed-dialect'; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [$G] the degraded refusal must diagnose the sed dialect, not the command"; fi
# CONTROL — with a working sed the SAME command blocks for the DOCTRINE reason.
tmsg "$G" 2 "$(cmd 'git push --force origin main')" "force-push is prohibited" \
    "control: with a working sed the same command blocks on DOCTRINE, not degradation"

# ═══════════════════════════════════════════════════════════════════════════
# DIFFERENTIAL ORACLE — the change may only ADD blocks, never remove one
# ═══════════════════════════════════════════════════════════════════════════
# Every case above asserts a block. None can catch the hazard that actually
# matters: a command that USED to be refused and now is not. False negatives
# produce no red test, which is exactly how a guard rots.
#
# The pre-change guard is resolved at the MERGE-BASE with origin/main — not
# HEAD, which on a PR branch already contains the change and would compare the
# guard with itself.
#
# THE CORPUS ALSO CARRIES THE SHAPES IT WAS ONCE BLIND TO. An earlier cut of
# this oracle reported "0 blocks lost" while five commands the baseline refused
# had become allowed: a separator ABUTTING the flag, and a command carrying a
# NEWLINE. It generated only prefix × global-option × subcommand × flag — four
# dimensions that all vary what comes BEFORE or AT the flag. A corpus that
# cannot express the failure is a control that cannot fail (OBS-216).
DIFF_OLD="$TMP/old-guards"; mkdir -p "$DIFF_OLD"
DIFF_HAVE=1
DIFF_BASE=$(git -C "$CANON_ROOT" merge-base origin/main HEAD 2>/dev/null \
            || git -C "$CANON_ROOT" rev-parse origin/main 2>/dev/null || true)
[ -n "$DIFF_BASE" ] || DIFF_HAVE=0
if [ "$DIFF_HAVE" -eq 1 ]; then
  git -C "$CANON_ROOT" show "$DIFF_BASE:.claude/hooks/git-doctrine-guard.sh" > "$DIFF_OLD/git-doctrine-guard.sh" 2>/dev/null || DIFF_HAVE=0
  [ -s "$DIFF_OLD/git-doctrine-guard.sh" ] || DIFF_HAVE=0
  cp "$HOOKS_DIR/lib-hook-input.sh" "$DIFF_OLD/" 2>/dev/null || DIFF_HAVE=0
fi
DIFF_SAME=0
if [ "$DIFF_HAVE" -eq 1 ] && cmp -s "$DIFF_OLD/git-doctrine-guard.sh" "$HOOKS_DIR/git-doctrine-guard.sh"; then
  DIFF_SAME=1
fi
if [ "$DIFF_HAVE" -eq 1 ] && [ "$DIFF_SAME" -eq 0 ]; then
  DIFF_CORPUS="$TMP/diff-corpus.txt"; : > "$DIFF_CORPUS"
  # `true;` and `true&&` carry NO trailing space on purpose: a separator
  # immediately before `git` is the shape this guard's own newline→`;`
  # conversion manufactures, and the corpus could not previously express it.
  for _pre in '' 'sudo ' 'env FOO=1 ' 'timeout 30 ' 'true && ' 'ls | ' 'true;' 'true&&'; do
    for _g in '' '-C /tmp/wt ' '--no-pager ' '-c core.pager=cat '; do
      for _sub in push reset clean branch checkout restore rebase commit; do
        for _fl in '' ' --force' ' -f' ' -fu' ' --force-with-lease' ' --hard' \
                   ' -fd' ' -D' ' -d' ' --no-verify' ' --no-gpg-sign' ' -i' \
                   ' -b tmp' ' --staged' ' -u' ' -- .' ' origin/main' \
                   ' --force -d' ' --delete --force x' ' origin +main'; do
          printf '%sgit %s%s%s\n' "$_pre" "$_g" "$_sub" "$_fl" >> "$DIFF_CORPUS"
          # Generated for every GLOBAL-OPTION value, not only the empty one.
          # Restricting these to `-z "$_pre" && -z "$_g"` meant the corpus could
          # not construct a global option whose `git` is preceded by a separator
          # or a newline — the exact combination the collapse anchors on — so
          # the oracle reported monotonic-and-green over precisely that shape.
          # That is OBS-216's blind spot recurring inside the fix for it, which
          # is why the rule now is: vary the NEW dimension against every value
          # of the dimension it interacts with, not against the empty one.
          # Still skipped for the wrapper prefixes, which do not interact with
          # the collapse and would only multiply runtime.
          if [ -z "$_pre" ]; then
            printf 'git %s%s%s;\n' "$_g" "$_sub" "$_fl" >> "$DIFF_CORPUS"
            printf 'git %s%s%s && echo done\n' "$_g" "$_sub" "$_fl" >> "$DIFF_CORPUS"
            printf 'git %s%s \\\n %s\n' "$_g" "$_sub" "${_fl# }" >> "$DIFF_CORPUS"
          fi
        done
      done
    done
  done
  DIFF_N=0; DIFF_LOST=0; DIFF_GAINED=0; DIFF_OLDBLOCKED=0
  while IFS= read -r _c; do
    [ -n "$_c" ] || continue
    while case $_c in *\\) true ;; *) false ;; esac; do
      IFS= read -r _cont || break
      _c="$_c
$_cont"
    done
    _p=$(cmdnl "$_c")
    printf '%s' "$_p" | bash "$DIFF_OLD/git-doctrine-guard.sh" >/dev/null 2>&1; _o=$?
    printf '%s' "$_p" | bash "$HOOKS_DIR/git-doctrine-guard.sh" >/dev/null 2>&1; _n=$?
    DIFF_N=$((DIFF_N+1))
    [ "$_o" -eq 2 ] && DIFF_OLDBLOCKED=$((DIFF_OLDBLOCKED+1))
    if [ "$_o" -eq 2 ] && [ "$_n" -ne 2 ]; then
      DIFF_LOST=$((DIFF_LOST+1))
      [ "$DIFF_LOST" -le 5 ] && echo "       | LOST BLOCK: $_c"
    fi
    [ "$_o" -ne 2 ] && [ "$_n" -eq 2 ] && DIFF_GAINED=$((DIFF_GAINED+1))
  done < "$DIFF_CORPUS"
  # Exactly TWO cases from every arm of this block — see the N/A arm below.
  if [ "$DIFF_LOST" -eq 0 ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1))
    echo "FAIL [differential] $DIFF_LOST of $DIFF_N corpus commands were BLOCKED before this change and are not now."
    echo "       | This change is required to be monotonic: it may add blocks, never remove one."
  fi
  # VACUITY is a property of the CORPUS, not of this particular change. An
  # earlier cut required DIFF_GAINED > 0, which would red-fail the next PR that
  # edits this guard without adding blocks. What has to hold is that the corpus
  # exercises the guard at all, which the BASELINE side answers.
  if [ "$DIFF_OLDBLOCKED" -gt 0 ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [differential] the corpus blocked nothing on the BASELINE guard — the no-loss result is vacuous."
  fi
  echo "[differential] $DIFF_N commands vs $(printf '%.12s' "$DIFF_BASE"): $DIFF_OLDBLOCKED blocked on baseline, $DIFF_GAINED newly blocked, $DIFF_LOST blocks lost (must be 0)"
elif [ "$DIFF_SAME" -eq 1 ]; then
  # N/A, and it must still cost TWO cases. The guard is byte-identical to its
  # baseline, so "no blocks lost" and "the corpus is non-vacuous" are not
  # merely unfalsified — there is provably no delta to lose. Asserting the
  # CONDITION keeps this from being a vacuous pass: cmp must actually agree,
  # and the baseline must actually have resolved.
  if cmp -s "$DIFF_OLD/git-doctrine-guard.sh" "$HOOKS_DIR/git-doctrine-guard.sh"; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [differential] N/A arm taken but the guard is NOT identical to its baseline"; fi
  if [ -n "$DIFF_BASE" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [differential] N/A arm taken with no baseline resolved"; fi
  echo "note: differential oracle N/A — git-doctrine-guard.sh is byte-identical to its merge-base with origin/main (expected on main)"
elif is_canon "$CANON_ROOT"; then
  FAIL=$((FAIL+1)); FAIL=$((FAIL+1))
  echo "FAIL [differential] could not resolve a baseline guard from git in canon — the monotonicity check did not run."
  echo "       | needs full history: actions/checkout with fetch-depth: 0."
else
  # A fork with no readable baseline: two cases, both recording that the skip is
  # legitimate here and that the canon arm above is the one that fails loudly.
  PASS=$((PASS+1)); PASS=$((PASS+1))
  echo "note: differential oracle skipped — baseline guard not readable from git (shallow or fork checkout)"
fi


# ---- the other direction: commands that must NEVER block ----------------
# DIFF_LOST proves no block was LOST. Nothing proved none was WRONGLY GAINED:
# DIFF_GAINED is counted and printed but never asserted, so a new FALSE
# POSITIVE could not turn this suite red. That is not hypothetical — it is
# exactly how round 10's over-block on `../notes.txt` (a NAMED FILE one level
# up, depth -1+1=0) reached a green suite and had to be caught by review.
# A guard that blocks everything passes every bypass test and is useless, so
# the oracle needs a floor on both sides. This corpus is ORDINARY WORK: every
# line must be ALLOWED by the current guard, unconditionally. Verified to
# DISCRIMINATE — run against the round-10 guard it reports 3 false positives.
SAFE_CORPUS="$TMP/safe-corpus.txt"; : > "$SAFE_CORPUS"
for _pre in '' 'timeout 30 ' 'true && '; do
  for _g in '' '-C /tmp/wt ' '--no-pager ' '-c core.pager=cat '; do
    for _s in 'status' 'log --oneline' 'diff' 'rev-parse HEAD' 'fetch origin' \
              'show HEAD' 'push origin main' 'push -u origin main' \
              'push --follow-tags origin main' 'branch -d feat/x' \
              'branch --list' 'branch -a' 'checkout main' 'checkout feature/x' \
              'checkout -b tmp' 'switch main' 'restore src/file.txt' \
              'restore ../notes.txt' 'restore --staged notes.md' \
              'restore ./src/a.txt' 'checkout -- README.md' \
              'checkout -- ../README.md' 'checkout -- src/a.txt' \
              'commit -m msg' 'add -A' 'stash list' 'remote -v' 'tag -l' \
              'reset --soft HEAD~1' 'reset HEAD src/a.txt' 'clean -n' \
              'clean --dry-run' 'pull --ff-only' 'merge --ff-only origin/main' \
              'cherry-pick --continue'; do
      printf '%sgit %s%s\n' "$_pre" "$_g" "$_s" >> "$SAFE_CORPUS"
    done
  done
done
# Shapes the round-11 review found the guard REFUSING: an unrelated command's
# flag completing a rule's evidence across a segment boundary, and a named file
# that merely resolves above the cwd. The floor is only as good as the shapes it
# carries, so the ones that actually escaped are named explicitly.
for _x in 'git branch -d feat/x && grep -f patterns.txt file.txt' \
          'git branch -d feat/x; ls -f' \
          'git branch -d feat/x && rm -f stale.txt' \
          'git branch --delete feat/x | grep -f p.txt' \
          'git branch --list && tar -cf out.tar dir' \
          'git restore ../notes.txt' \
          'git checkout -- ../../shared.md' \
          'git restore ../docs/x.md' \
          'git restore src/.' \
          'git status && echo "use git reset --hard to nuke"' \
          'git reset HEAD file.txt && echo --hard' \
          'cd sub && git status' \
          'git commit -m "note: git push --force is prohibited"'; do
  printf '%s\n' "$_x" >> "$SAFE_CORPUS"
done
SAFE_N=0; SAFE_FP=0
while IFS= read -r _c; do
  [ -n "$_c" ] || continue
  SAFE_N=$((SAFE_N+1))
  printf '%s' "$(cmdnl "$_c")" | bash "$HOOKS_DIR/git-doctrine-guard.sh" >/dev/null 2>&1
  if [ $? -eq 2 ]; then
    SAFE_FP=$((SAFE_FP+1))
    [ "$SAFE_FP" -le 5 ] && echo "       | FALSE POSITIVE: $_c"
  fi
done < "$SAFE_CORPUS"
if [ "$SAFE_FP" -eq 0 ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1))
  echo "FAIL [false-positive floor] $SAFE_FP of $SAFE_N ordinary-work commands are BLOCKED by this guard."
  echo "       | A guard that refuses honest work is broken, not stricter. See the list above."
fi
echo "[false-positive floor] $SAFE_N ordinary-work commands: $SAFE_FP blocked (must be 0)"

# ════════════════════════════════════════════════════════════════════════════
# CONDUCTOR-DELEGATED APPROVALS (2026-09-26): declaration.sh + condition 1
# ════════════════════════════════════════════════════════════════════════════
# What this proves, in the order the design states it:
#   · a declaration exists ONLY when the harness recorded the human typing it —
#     not on a first turn, not from a peer, not from a file an agent wrote;
#   · a child inherits its conductor's declaration by PULL, through the desktop
#     app's own spawnedFrom link, one hop, same day;
#   · inherited authority opts a child INTO the full gate (plain merges too) and
#     never reaches a trip-wire;
#   · a copied marker, a stale record, a forged record and an out-of-scope action
#     all block, and a valid declaration passes.
DA="admin-merge-gate.sh"
cmdsid() { printf '{"session_id":"%s","tool_input":{"command":"%s"}}' "$1" "$2"; }
promptsid() { "$PY" -c 'import json,sys
print(json.dumps({"session_id":sys.argv[1],"transcript_path":sys.argv[2],"cwd":sys.argv[3],"prompt":sys.argv[4]}))' \
  "$1" "$TXDIR/$1.jsonl" "$CLAUDE_PROJECT_DIR" "$2"; }
# dcheck <sid> <want-rc> <label> [ere-on-output]
dcheck() {
  # A running session always has a transcript: one the case never typed into gets
  # one holding no human turn, so it changes no first-turn count and declares nothing.
  case $1 in *[!0-9a-f-]*) ;; *) [ -f "$TXDIR/$1.jsonl" ] || printf '{"type":"summary","summary":"(session started)"}\n' > "$TXDIR/$1.jsonl" ;; esac
  local out rc; out=$(bash "$DECL" check --session "$1" --dir "$CLAUDE_PROJECT_DIR" 2>&1); rc=$?
  if [ "$rc" -eq "$2" ] && { [ -z "${4:-}" ] || printf '%s' "$out" | grep -Eq "$4"; }; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [declaration.sh check] $3 — want rc $2${4:+ + /$4/}, got rc $rc"
    printf '%s\n' "$out" | head -3 | sed 's/^/       | /'; fi
}
# drec <sid> <prompt> <ere-on-stdout|-> <want-record:yes|no> <label>
drec() {
  local out have=no; out=$(promptsid "$1" "$2" | bash "$DECL" record 2>&1)
  [ -f "$LETTUCE_STATE_DIR/declarations/$1.json" ] && have=yes
  if [ "$have" = "$4" ] && { [ "$3" = - ] || printf '%s' "$out" | grep -Eq "$3"; }; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [declaration.sh record] $5 — want record=$4${3:+ + /$3/}, got record=$have"
    printf '%s\n' "$out" | head -2 | sed 's/^/       | /'; fi
}
# tnd: like tmsg but WITHOUT the degraded re-run — for plain-merge cases, which the
# gate can only hold when it can identify the session (see the residual case).
tnd() { # tnd <want> <payload> <ere|-> <label>
  local err got; err=$(printf '%s' "$2" | bash "$HOOKS_DIR/$DA" 2>&1 >/dev/null); got=$?
  if [ "$got" -eq "$1" ] && { [ "$3" = - ] || printf '%s' "$err" | grep -Eq "$3"; }; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [$DA delegation] $4 — want exit $1, got $got"
    printf '%s\n' "$err" | head -3 | sed 's/^/       | /'; fi
}

undeclare; rm -f "$GH_FIXTURES"/*; clear_markers
S1="d1d1d1d1-0000-0000-0000-000000000001"

# ── hook_state_dir: the ONE repo-level state location (contract shared with 1.7d) ─
_hsd=$(mktemp -d); ( cd "$_hsd" && git init -q main && cd main && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m x \
  && git worktree add -q ../wt >/dev/null 2>&1 ) >/dev/null 2>&1
_hs_a=$( . "$HOOKS_DIR/lib-hook-input.sh"; hook_state_dir "$_hsd/main" ); _hs_b=$( . "$HOOKS_DIR/lib-hook-input.sh"; hook_state_dir "$_hsd/wt" )
_hs_n=$( . "$HOOKS_DIR/lib-hook-input.sh"; hook_state_dir "$_hsd" ); _hs_rc=$( . "$HOOKS_DIR/lib-hook-input.sh"; hook_state_dir "$_hsd" >/dev/null; echo $? )
case $_hs_a in */main/.git/lettuce) PASS=$((PASS+1)) ;; *) FAIL=$((FAIL+1)); echo "FAIL [hook_state_dir] main checkout resolves to <common-dir>/lettuce (got '$_hs_a')" ;; esac
if [ -n "$_hs_a" ] && [ "$_hs_a" = "$_hs_b" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [hook_state_dir] a linked worktree resolves the SAME dir as main ('$_hs_a' vs '$_hs_b')"; fi
if [ -z "$_hs_n" ] && [ "$_hs_rc" = 1 ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [hook_state_dir] outside a repo: rc 1 and NO output (got rc $_hs_rc, '$_hs_n')"; fi
if [ ! -e "$_hsd/main/.git/lettuce" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [hook_state_dir] resolving must never CREATE the dir"; fi
# A clone reached through a SYMLINK and through its real path is ONE repo, so it
# must resolve ONE state dir (`pwd -P`, contract shared with #444). Symlinks are
# refused without Developer Mode on Windows, where this reports N/A out loud
# rather than passing unmeasured; Linux CI always measures it.
if ln -s "$_hsd/main" "$_hsd/via-link" 2>/dev/null && [ -L "$_hsd/via-link" ]; then
  _hs_l=$( . "$HOOKS_DIR/lib-hook-input.sh"; hook_state_dir "$_hsd/via-link" )
  if [ -n "$_hs_l" ] && [ "$_hs_l" = "$_hs_a" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [hook_state_dir] a symlinked path resolves a DIFFERENT dir ('$_hs_l' vs '$_hs_a')"; fi
else
  echo "[hook_state_dir] symlink case N/A here: this machine cannot create a symlink (measured, not assumed)"
fi
rm -rf "$_hsd"

# ── record: the writer refuses everything that is not the human typing it ──────
rm -f "$TXDIR/$S1.jsonl"; tx_turn "$S1" "@declare solo-dev"
drec "$S1" "@declare solo-dev" 'FIRST turn' no \
  "a declaration on the session's FIRST turn is refused (a chip prompt looks identical there)"
rm -f "$TXDIR/$S1.jsonl"
drec "$S1" "@declare solo-dev" 'FIRST turn' no \
  "no transcript at all = first turn = refused"
# an EMPTY turn in front (a record that is only whitespace, or only a
# system-reminder) is not a human turn, so it cannot make a chip's first real
# prompt count as "not the first" (codex review, 2026-09-28)
# (the two refusals above left S1 a refused-first-turn note; this case is a
# chip's FIRST prompt, which no refusal can precede)
rm -f "$LETTUCE_STATE_DIR/declarations/$S1.first-turn-refused"
rm -f "$TXDIR/$S1.jsonl"; tx_turn "$S1" "   "; tx_turn "$S1" "<system-reminder>x</system-reminder>"; tx_turn "$S1" "@declare solo-dev"
drec "$S1" "@declare solo-dev" 'FIRST turn' no \
  "empty and reminder-only turns do not count as prior human turns"
rm -f "$TXDIR/$S1.jsonl"
SR="d1d1d1d1-0000-0000-0000-0000000000a1"; rm -f "$TXDIR/$SR.jsonl"
tx_turn "$SR" "@declare solo-dev" human false "$(date -u -d '-5 minutes' +%Y-%m-%dT%H:%M:%S.000Z 2>/dev/null || date -u -v-5M +%Y-%m-%dT%H:%M:%S.000Z)"
drec "$SR" "@declare solo-dev" 'RECORDED' yes \
  "a declaration RETYPED after a refused first-turn one records (an old matching turn is prior, not this prompt)"
tx_turn "$SR" "@declare solo-dev"
dcheck "$SR" 0 "…and verifies once the retyped turn is in the transcript"
# #479: the retry the refusal ASKS for, typed at once. The refused turn lands in
# the transcript seconds before the retry's hook fires (and before the retry is
# appended), so it is a matching turn inside the 30-second window — which used
# to be subtracted as "this prompt", refusing the retry too.
SQ="d1d1d1d1-0000-0000-0000-0000000000a2"; rm -f "$TXDIR/$SQ.jsonl"
drec "$SQ" "@declare solo-dev" 'FIRST turn' no "#479 (setup) a first-turn declaration, hook before the append, is refused"
tx_turn "$SQ" "@declare solo-dev"
drec "$SQ" "@declare solo-dev" 'RECORDED' yes \
  "#479 an IMMEDIATE retry of a refused first-turn declaration records (the refused turn is prior, not this prompt)"
tx_turn "$SQ" "@declare solo-dev"
dcheck "$SQ" 0 "#479 …and verifies once the retry is in the transcript"
tx_turn "$S1" "look at the failing test"
drec "$S1" "please @declare solo-dev once review is done" - no \
  "a prompt that merely MENTIONS the phrase declares nothing"
drec "$S1" "@declare solodev" 'NOT RECORDED' no \
  "a malformed mode word is refused, loudly"
drec "$S1" "@declare solo-dev <cross-session-message from=x>" 'NOT RECORDED' no \
  "a declaration-shaped prompt carrying another session's message is refused"
tx_turn "$S1" "@declare solo-dev"
drec "$S1" "@declare solo-dev" 'RECORDED' yes \
  "the human typing '@declare solo-dev' on a later turn IS recorded"
dcheck "$S1" 0 "a recorded + transcript-backed declaration passes" '^source=own'
tx_turn "$S1" "@declare off"
drec "$S1" "@declare off" 'REVOKED' yes "'@declare off' writes a TOMBSTONE record (a deletion let a child fall through to its conductor)"
dcheck "$S1" 1 "after '@declare off' the session is not declared" 'revoked in this session'
# the recorder collapses runs of whitespace; the transcript reader must agree
S1W="d1d1d1d1-0000-0000-0000-000000000011"
rm -f "$TXDIR/$S1W.jsonl"; tx_turn "$S1W" "hi"; tx_turn "$S1W" "@declare   solo-dev"
drec "$S1W" "@declare   solo-dev" 'RECORDED' yes "a declaration typed with extra spaces is recorded…"
dcheck "$S1W" 0 "…and VERIFIES (recorder and reader normalise whitespace alike)"

# ── check: every way a record can be wrong ───────────────────────────────────
S2="d2d2d2d2-0000-0000-0000-000000000002"
dcheck "$S2" 1 "no record = not declared" 'no declaration record'
# the LEGACY file is not a declaration, however current it looks
printf 'solo-dev %s charles\n' "$TODAY" > "$CLAUDE_PROJECT_DIR/.claude/declared-mode"
dcheck "$S2" 1 "a current legacy .claude/declared-mode does NOT declare anything"
declare_session "$S2"
dcheck "$S2" 0 "valid declaration (control for the forgery cases below)"
_st=$(bash "$DECL" status --dir "$CLAUDE_PROJECT_DIR" 2>&1)
if printf '%s' "$_st" | grep -q "$S2  VALID: solo-dev"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [declaration.sh status] a valid record is listed VALID (got: $(printf '%s' "$_st" | grep "$S2"))"; fi
REC2="$LETTUCE_STATE_DIR/declarations/$S2.json"
# stale date in the record
"$PY" -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["date"]="2025-01-01"; json.dump(d,open(p,"w"))' "$REC2"
dcheck "$S2" 1 "a record whose date is not the day it was recorded blocks (2.2: a v3 record is bound to its own day)" "dated .2025-01-01. but was recorded at"
# The writer's recorded_at, from the writer's own clock (#507): every record any
# writer ever produced carries it, so a forged one that lacks it would be refused
# for THAT, never reaching the defect each case below is about.
_rec_at() { env -u TZ date '+%Y-%m-%dT%H:%M:%S%z'; }
# MIDNIGHT-SAFE (#800, conductor 2026-12-11): a hand-written record's "date" and
# its "recorded_at" come from ONE clock reading, and TODAY is refreshed from it.
# TODAY is otherwise fixed at script start (line ~264) while declaration.sh reads
# the live clock, so a local run crossing midnight wrote date=D beside
# recorded_at=D+1 and every case below went red.
_rec_now() { _REC_AT=$(_rec_at); TODAY=${_REC_AT%%T*}; }
# FORGED: a record written by hand for a session whose transcript never declared
S3="d3d3d3d3-0000-0000-0000-000000000003"; rm -f "$TXDIR/$S3.jsonl"
tx_turn "$S3" "fix the lint"; tx_turn "$S3" "now merge it"
mkdir -p "$LETTUCE_STATE_DIR/declarations"
_rec_now
printf '{"v":1,"sid":"%s","mode":"solo-dev","date":"%s","transcript":"%s","recorded_at":"%s"}' "$S3" "$TODAY" "$TXDIR/$S3.jsonl" "$_REC_AT" \
  > "$LETTUCE_STATE_DIR/declarations/$S3.json"
dcheck "$S3" 1 "a hand-written record with no typed @declare in the transcript blocks" 'no @declare turn'
_st=$(bash "$DECL" status --dir "$CLAUDE_PROJECT_DIR" 2>&1)
if printf '%s' "$_st" | grep -q "$S3  NOT VALID"; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [declaration.sh status] a forged record is listed NOT VALID, not echoed as current"; fi
# FORGED via a peer: the @declare turn in the transcript came from another session
tx_turn "$S3" "@declare solo-dev" peer false
dcheck "$S3" 1 "an @declare that arrived as a PEER message (origin.kind alone) is not a declaration" 'no @declare turn'
tx_turn "$S3" "@declare solo-dev" human true
dcheck "$S3" 1 "an @declare on a META turn (isMeta alone) is not a declaration" 'no @declare turn'
# FORGED via the first turn: the only @declare is the session's first human turn
S4="d4d4d4d4-0000-0000-0000-000000000004"; rm -f "$TXDIR/$S4.jsonl"
tx_turn "$S4" "@declare solo-dev"; tx_turn "$S4" "go"
_rec_now
printf '{"v":1,"sid":"%s","mode":"solo-dev","date":"%s","transcript":"%s","recorded_at":"%s"}' "$S4" "$TODAY" "$TXDIR/$S4.jsonl" "$_REC_AT" \
  > "$LETTUCE_STATE_DIR/declarations/$S4.json"
dcheck "$S4" 1 "an @declare on the FIRST human turn never counts, even with a record" 'FIRST'
# the transcript's @declare is from yesterday
S5="d5d5d5d5-0000-0000-0000-000000000005"; rm -f "$TXDIR/$S5.jsonl"
tx_turn "$S5" "hello" human false "2025-01-01T12:00:00.000Z"
tx_turn "$S5" "@declare solo-dev" human false "2025-01-01T12:05:00.000Z"
_rec_now
printf '{"v":1,"sid":"%s","mode":"solo-dev","date":"%s","transcript":"%s","recorded_at":"%s"}' "$S5" "$TODAY" "$TXDIR/$S5.jsonl" "$_REC_AT" \
  > "$LETTUCE_STATE_DIR/declarations/$S5.json"
dcheck "$S5" 1 "a record re-dated today over a transcript that declared on another day blocks" "dated 2025-01-01, not .@declare solo-dev. on $TODAY"
# revoked in the transcript but the record was left behind
S6="d6d6d6d6-0000-0000-0000-000000000006"; declare_session "$S6"
tx_turn "$S6" "remember: typing @declare off is how you stop it"
dcheck "$S6" 0 "a later message that merely MENTIONS '@declare off' does not revoke"
tx_turn "$S6" "@declare off"
dcheck "$S6" 1 "a later '@declare off' in the transcript revokes even a surviving record"
# COPIED: another session's record placed at this session's path
S7="d7d7d7d7-0000-0000-0000-000000000007"; declare_session "$TEST_SID"
cp "$LETTUCE_STATE_DIR/declarations/$TEST_SID.json" "$LETTUCE_STATE_DIR/declarations/$S7.json"
dcheck "$S7" 1 "a COPIED record (it names another session) is rejected" 'names session'
dcheck "bad/../sid" 3 "a session id that is not an id is refused before any path is built (unknown, rc 3)" '^declared=unknown'
S9="d9d9d9d9-0000-0000-0000-000000000009"; declare_session "$TEST_SID"; _rec_now
"$PY" -c 'import json,sys; json.dump({"v":1,"sid":sys.argv[1],"mode":"solo-dev","date":sys.argv[2],"transcript":sys.argv[3],"recorded_at":sys.argv[5]},open(sys.argv[4],"w"))' \
  "$S9" "$TODAY" "$TXDIR/$TEST_SID.jsonl" "$LETTUCE_STATE_DIR/declarations/$S9.json" "$_REC_AT"
dcheck "$S9" 1 "a record borrowing ANOTHER session's (valid) transcript is refused" 'not this session'
# A WINDOWS-SHAPED transcript path (backslashes) must survive the record read-back:
# an @tsv read doubled every backslash and failed every real declaration on Windows,
# while the forward-slash fixtures above stayed green.
# ONE assertion on every platform, so the suite total does not become a fact
# about the machine (#358/#365): on Windows a real `C:\…` path via cygpath; on
# POSIX a real directory whose NAME contains a backslash, which @tsv doubles
# just the same.
S8="d8d8d8d8-0000-0000-0000-000000000008"
tx_turn "$S8" "hello"; tx_turn "$S8" "@declare solo-dev"
if command -v cygpath >/dev/null 2>&1; then
  _s8tx=$(cygpath -w "$TXDIR/$S8.jsonl" 2>/dev/null)
else
  mkdir -p "$TXDIR/back\\slash" && cp "$TXDIR/$S8.jsonl" "$TXDIR/back\\slash/$S8.jsonl" && _s8tx="$TXDIR/back\\slash/$S8.jsonl"
fi
case $_s8tx in *'\'*) ;; *) _s8tx='' ;; esac
if [ -z "$_s8tx" ] || ! [ -r "$_s8tx" ]; then
  FAIL=$((FAIL+1)); echo "FAIL [declaration.sh check] fixture: could not build a readable backslash path ('$_s8tx')"
else
  _rec_now
  "$PY" -c 'import json,sys; json.dump({"v":1,"sid":sys.argv[1],"mode":"solo-dev","date":sys.argv[2],"transcript":sys.argv[3],"recorded_at":sys.argv[5]},open(sys.argv[4],"w"))' \
    "$S8" "$TODAY" "$_s8tx" "$LETTUCE_STATE_DIR/declarations/$S8.json" "$_REC_AT"
  dcheck "$S8" 0 "a backslash (Windows) transcript path is read back intact"
fi

# ── inheritance: PULL through the desktop app's own spawnedFrom link ─────────
PSID="e0e0e0e0-0000-0000-0000-000000000010"
CSID="e0e0e0e0-0000-0000-0000-000000000011"; GSID="e0e0e0e0-0000-0000-0000-000000000012"
desk_session conductor "$PSID"; desk_session child "$CSID" conductor; desk_session grandkid "$GSID" child
dcheck "$CSID" 1 "a child of an UNDECLARED conductor inherits nothing" 'conductor'
declare_conductor; desk_session child "$CSID" conductor
dcheck "$CSID" 0 "a child of a declared conductor INHERITS, by pull" "^authority=$PSID"
_rec_now   # the tombstone is "same-day": dated by the live clock, not script start
"$PY" -c 'import json,sys; json.dump({"v":1,"sid":sys.argv[1],"mode":"off","date":sys.argv[2],"transcript":sys.argv[3]},open(sys.argv[4],"w"))' \
  "$CSID" "$TODAY" "$TXDIR/gone/$CSID.jsonl" "$LETTUCE_STATE_DIR/declarations/$CSID.json"
dcheck "$CSID" 1 "a child's same-day tombstone stops inheritance EVEN IF its transcript cannot be read (revocation is the safe direction)" 'without verification'
rm -f "$LETTUCE_STATE_DIR/declarations/$CSID.json"
dcheck "$CSID" 0 "…and says so" '^source=inherited'
dcheck "$GSID" 1 "inheritance is ONE hop: a grandchild inherits nothing"
rm -f "$DESK/local_child.json"
dcheck "$CSID" 1 "no desktop record of who spawned it = nothing inherited"
desk_session child "$CSID" conductor

# ── #490: inheritance is NOT retroactive ─────────────────────────────────────
# A child inherits only a declaration its conductor made BEFORE spawning it, the
# same local day. The conductor's record comes from the REAL writer and then has
# its recorded_at pinned to 12:00 local today (the transcript check does not read
# it, so the record still verifies); the child's createdAt is placed around it.
# noon_clock on|off: while on, `date +%s` reads no earlier than 23:00 local
# today, so a record pinned to 12:00 is never in the future. declaration.sh
# rec_epoch (2.2, round 7) refuses a recorded_epoch after now, which made every
# noon fixture fail closed when the suite ran before noon. Everything else,
# `+%z` included, goes to the real date (the shim pattern of
# declaration.test.sh section 16).
NC_DIR=''; NC_PATH=''
noon_clock() {
  if [ "$1" = on ]; then
    local rd sh; rd=$(command -v date)
    sh=$("$PY" -c 'import datetime,sys
n=int(sys.argv[1]); t=datetime.datetime.fromtimestamp(n).astimezone().replace(hour=23,minute=0,second=0,microsecond=0).timestamp()
print(max(0,int(t)-n))' "$("$rd" +%s)")
    NC_DIR=$(mktemp -d)
    printf '#!/bin/sh\nif [ "$1" = "+%%s" ]; then echo $(( $("%s" +%%s) + %s )); exit 0; fi\nexec "%s" "$@"\n' "$rd" "$sh" "$rd" > "$NC_DIR/date"
    chmod +x "$NC_DIR/date"
    NC_PATH=$PATH; export PATH="$NC_DIR:$PATH"
    # The stub must be what the hook's `date` resolves (stub-harness-must-guard-resolution).
    if [ "$(command -v date)" != "$NC_DIR/date" ] || [ "$(date +%s)" -lt $(( $("$rd" +%s) + sh - 5 )) ]; then
      NC_FAIL=1
    fi
  else
    export PATH=$NC_PATH; rm -rf "$NC_DIR"; NC_DIR=''
  fi
}
NC_FAIL=0
noon_clock on
[ "$NC_FAIL" = 0 ] && PASS=$((PASS+1)) || { FAIL=$((FAIL+1)); echo "FAIL [declaration.sh check] #490 setup: the noon-clock date stub does not resolve first or does not shift"; }
declare_conductor
_noon=$("$PY" -c 'import datetime
print(datetime.datetime.now().astimezone().replace(hour=12,minute=0,second=0,microsecond=0).strftime("%Y-%m-%dT%H:%M:%S%z"))')
noon_ms() { "$PY" -c 'import datetime,sys
print(int((datetime.datetime.strptime(sys.argv[1],"%Y-%m-%dT%H:%M:%S%z").timestamp()+float(sys.argv[2]))*1000))' "$_noon" "$1"; }
# recorded_epoch follows any recorded_at in the writer's own format (declaration.sh
# 2.2 rec_epoch trusts an epoch only when the two agree); a malformed or absent
# recorded_at leaves the writer's epoch, so those cases still test the stamp.
set_rec_at() { "$PY" -c 'import json,sys,datetime
p=sys.argv[1]; d=json.load(open(p))
if sys.argv[2]=="none": d.pop("recorded_at",None)
else:
  d["recorded_at"]=sys.argv[2]
  try: d["recorded_epoch"]=int(datetime.datetime.strptime(sys.argv[2],"%Y-%m-%dT%H:%M:%S%z").timestamp())
  except ValueError: pass
json.dump(d,open(p,"w"))' "$LETTUCE_STATE_DIR/declarations/$PSID.json" "$1"; }
set_rec_at "$_noon"
desk_session child "$CSID" conductor "$(noon_ms 3600)"
dcheck "$CSID" 0 "#490 a child spawned AFTER its conductor declared (13:00 vs 12:00) inherits, and says when" '^spawn=spawned at 13:00:00, after'
desk_session child "$CSID" conductor "$(noon_ms -3600)"
dcheck "$CSID" 1 "#490 a child spawned BEFORE its conductor declared (11:00 vs 12:00) inherits nothing" 'spawned before the conductor declared'
desk_session child "$CSID" conductor "$(noon_ms 0.5)"
dcheck "$CSID" 1 "#490 a spawn in the SAME second as the declaration cannot be ordered, so it does not inherit" 'spawned before the conductor declared'
desk_session child "$CSID" conductor "$(noon_ms $((3600 - 86400)))"
dcheck "$CSID" 1 "#490 a child spawned YESTERDAY inherits nothing when the conductor declares today" 'spawned before the conductor declared'
desk_session child "$CSID" conductor "$(noon_ms $((3600 + 86400)))"
dcheck "$CSID" 1 "#490 a spawn time dated TOMORROW cannot be real (clock skew fails closed, on any schema)" 'after today'
desk_session child "$CSID" conductor none
dcheck "$CSID" 1 "#490 NO spawn time in the desktop metadata fails closed" 'no spawn time.*fail closed'
desk_session child "$CSID" conductor "$(noon_ms 3600)x"
dcheck "$CSID" 1 "#490 a spawn time that is not a number fails closed" 'no spawn time'
desk_session child "$CSID" conductor 0
dcheck "$CSID" 1 "#490 a zero spawn time fails closed" 'no spawn time'
desk_session child "$CSID" conductor "$(noon_ms 3600)"
set_rec_at none
dcheck "$CSID" 1 "#490 a conductor record with no recorded_at cannot be ordered: fail closed" 'no usable recorded_at'
set_rec_at "${_noon%%T*} 12:00:00"
dcheck "$CSID" 1 "#490 a recorded_at not in the writer's own format fails closed" 'no usable recorded_at'
set_rec_at "$("$PY" -c 'import datetime,sys
print((datetime.datetime.strptime(sys.argv[1],"%Y-%m-%dT%H:%M:%S%z")-datetime.timedelta(days=1)).strftime("%Y-%m-%dT%H:%M:%S%z"))' "$_noon")"
dcheck "$CSID" 1 "#490 a recorded_at on another day than the record's date fails verification" 'but was recorded at'
set_rec_at "$_noon"
dcheck "$CSID" 0 "#490 (control) restored, the child inherits again" '^source=inherited'
# the consumers read `check`, so a stale child is refused everywhere
desk_session child "$CSID" conductor "$(noon_ms -3600)"
_sc=$(cd "$CLAUDE_PROJECT_DIR" && printf '{"session_id":"%s"}' "$CSID" | bash "$HOOKS_DIR/session-context.sh" 2>/dev/null)
if printf '%s' "$_sc" | grep -q "is NOT declared"; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [session-context] #490 a child spawned before the declaration is told it is NOT declared"; fi
rm -f "$GH_FIXTURES"/*; clear_markers
printf 'pass\tci\n' > "$GH_FIXTURES/checks-59"; printf 'src/lib/x.ts\n' > "$GH_FIXTURES/diff-59"
printf '59aaaa' > "$GH_FIXTURES/sha-59"; vblock full true 59aaaa > "$GH_FIXTURES/comments-59"
tmsg "$DA" 2 "$(cmdsid "$CSID" 'gh pr merge 59 --admin')" 'spawned before the conductor declared' \
  "#490 a child spawned before its conductor declared cannot bypass-merge a fully green PR, and is told why"
rm -f "$GH_FIXTURES"/*; clear_markers
# MUTANTS: each removes one half of the spawn-time rule in a whole-directory copy
# (a partial copy degrades — guard-copies-run-degraded). The real hook must say
# "not declared" (rc 1) and the mutant must flip to "declared" (rc 0) on the case
# named, or the suite would stay green with that half gone.
m490() { # m490 <label> <sed-expr> <created-ms>
  local md rr mr; md=$(mktemp -d); cp -r "$HOOKS_DIR/." "$md/" 2>/dev/null
  sed -i "$2" "$md/declaration.sh"
  if cmp -s "$md/declaration.sh" "$HOOKS_DIR/declaration.sh"; then
    FAIL=$((FAIL+1)); echo "FAIL [declaration.sh mutant] $1: the sed matched nothing — the pin is stale"
  elif ! bash -n "$md/declaration.sh" 2>/dev/null; then
    FAIL=$((FAIL+1)); echo "FAIL [declaration.sh mutant] $1: the mutant does not parse — a syntax error is not a kill"
  else
    desk_session child "$CSID" conductor "$3"
    bash "$DECL" check --session "$CSID" --dir "$CLAUDE_PROJECT_DIR" >/dev/null 2>&1; rr=$?
    bash "$md/declaration.sh" check --session "$CSID" --dir "$CLAUDE_PROJECT_DIR" >/dev/null 2>&1; mr=$?
    if [ "$rr" -eq 1 ] && [ "$mr" -eq 0 ]; then PASS=$((PASS+1)); else
      FAIL=$((FAIL+1)); echo "FAIL [declaration.sh mutant] $1 SURVIVED (real=$rr mutant=$mr; want 1 then 0)"; fi
  fi
  rm -rf "$md"
}
m490 "#490 time comparison removed (a child spawned before the declaration)" \
  's/^  \[ "\$spawn_s" -gt "\$decl_s" \] ||/  true ||/' "$(noon_ms -3600)"
m490 "#490 future-spawn check removed (a spawn time dated tomorrow)" \
  's/^  \[\[ "\$spawn_day" > "\$today" \]\]/  false/' "$(noon_ms $((3600 + 86400)))"
m490 "#490 the whole spawn-time rule unwired (the retroactive bug itself)" \
  's/^  when=\$(spawned_after "\$rec" "\$cms") || { echo "\$when"; return 1; }$/  when=ok/' "$(noon_ms -3600)"
noon_clock off
desk_session child "$CSID" conductor

# ── the gate: inherited authority, and what it never reaches ─────────────────
# Since #371 every merge is held to conditions 2, 3 and the ratchet for everyone;
# the declaration is condition 1, owed only by a BYPASS (--admin / the REST merge
# endpoint). So what a child inherits is the bypass, and §1b bounds it.
rm -f "$GH_FIXTURES"/*; clear_markers; rm -f "$CLAUDE_PROJECT_DIR/.claude/declared-mode"; undeclare
printf 'solo-dev %s charles\n' "$TODAY" > "$CLAUDE_PROJECT_DIR/.claude/declared-mode"
t "$DA" 2 "$(cmdsid "$S2" 'gh pr merge 60 --admin')" "a legacy declared-mode file does NOT clear condition 1"
rm -f "$CLAUDE_PROJECT_DIR/.claude/declared-mode"; undeclare
declare_conductor; desk_session child "$CSID" conductor
dgood() { # dgood <pr> <paths...> — green CI, a fresh clean verdict, the given diff
  local pr="$1"; shift
  printf 'pass\tci\n' > "$GH_FIXTURES/checks-$pr"; printf '%s\n' "$@" > "$GH_FIXTURES/diff-$pr"
  printf '%saaaa' "$pr" > "$GH_FIXTURES/sha-$pr"; vblock full true "${pr}aaaa" > "$GH_FIXTURES/comments-$pr"
}
dgood 61 src/lib/x.ts
tnd 0 "$(cmdsid "$CSID" 'gh pr merge 61 --admin')" 'INHERITED from conductor' \
  "an inheriting child's bypass of ordinary work PASSES, and names its authority"
marker_is 61 "…and arms the close-out ratchet like any merge"; clear_markers
dgood 62 src/lib/x.ts supabase/migrations/0009_add.sql
tnd 2 "$(cmdsid "$CSID" 'gh pr merge 62 --admin')" 'needs Charles' \
  "an inheriting child's MIGRATION diff blocks as a trip-wire, even with everything green"
dgood 63 .env.local
tnd 2 "$(cmdsid "$CSID" 'gh pr merge 63 --admin')" 'needs Charles' \
  "an inheriting child's .env diff blocks as a trip-wire"
dgood 64 src/payments/refund.ts db/0010_ledger.sql
tnd 2 "$(cmdsid "$CSID" 'gh pr merge 64 --admin')" 'needs Charles' \
  "a migration beside a MONEY file still blocks (each file is judged on its own route)"
dgood 65 docs/api/overview.md
tnd 0 "$(cmdsid "$CSID" 'gh pr merge 65 --admin')" - \
  "docs mentioning 'api' are NOT a trip-wire (the router, not the raw table, decides)"
clear_markers
rm -f "$GH_FIXTURES/diff-66" "$GH_FIXTURES/comments-66"; : > "$GH_FIXTURES/api-fail-66"; printf 'pass\tci\n' > "$GH_FIXTURES/checks-66"; printf '66aaaa' > "$GH_FIXTURES/sha-66"
tnd 2 "$(cmdsid "$CSID" 'gh pr merge 66 --admin')" 'needs Charles' \
  "an unreadable diff is a trip-wire for an inheriting child (fail closed)"
dgood 72 .claude/hooks/route-table.tsv
tnd 2 "$(cmdsid "$CSID" 'gh pr merge 72 --admin')" 'enforcement machinery' \
  "a diff to the trip-wire's own inputs (route table) is a trip-wire — the gate never judges a change to itself"
# ── #479: a rename is judged by BOTH its paths, and an unreadable list decides nothing ─
# The list is the REST files endpoint (the shim serves it 100 rows a page and
# runs the gate's own --jq). files-<n>.json carries renames; "old=>new" below.
fjson() { # fjson <pr> <entry...> — entry: "path", or "old=>new" for a rename
  local pr="$1"; shift
  "$PY" -c 'import json,sys
rows=[]
for e in sys.argv[3:]:
    o,s,n=e.partition("=>")
    rows.append({"filename":n,"previous_filename":o,"status":"renamed"} if s else {"filename":e,"status":"modified"})
json.dump(rows,open(sys.argv[1],"w"))
# diff-<n> = what `gh pr diff --name-only` printed: the NEW side only. The gate
# never reads it; the battery reverting to that call does, faithfully.
open(sys.argv[2],"w",newline="").write("".join(r["filename"]+"\n" for r in rows))' \
    "$GH_FIXTURES/files-$pr.json" "$GH_FIXTURES/diff-$pr" "$@"
}
dgood 73 x; fjson 73 'supabase/migrations/0009_add.sql=>docs/0009_add.txt'
tnd 2 "$(cmdsid "$CSID" 'gh pr merge 73 --admin')" 'supabase/migrations/0009_add.sql' \
  "#479 a migration RENAMED to docs/ is still a trip-wire for an inheriting child (the old path is judged)"
dgood 74 x; fjson 74 src/lib/x.ts 'src/auth/session.ts=>src/lib/session.ts'
tnd 2 "$(cmdsid "$CSID" 'gh pr merge 74 --admin')" 'src/auth/session.ts' \
  "#479 an auth file renamed OUT of auth/ is still a trip-wire"
dgood 75 x; fjson 75 'src/lib/a.ts=>src/lib/b.ts'
tnd 0 "$(cmdsid "$CSID" 'gh pr merge 75 --admin')" - \
  "#479 (control) a rename between two ordinary paths passes — both sides are read, not every rename refused"
clear_markers
_big=(); for _i in $(seq 1 150); do _big+=("src/lib/f$_i.ts"); done
dgood 76 "${_big[@]}"
tnd 0 "$(cmdsid "$CSID" 'gh pr merge 76 --admin')" - \
  "#479/#478 (control) a 150-file ordinary PR passes: the list is paginated, and its count matches"
clear_markers
_big[130]="supabase/migrations/0131_x.sql"; dgood 77 "${_big[@]}"
tnd 2 "$(cmdsid "$CSID" 'gh pr merge 77 --admin')" 'supabase/migrations/0131_x.sql' \
  "#479/#478 a migration on the SECOND page of a 150-file PR is still seen"
dgood 78 src/lib/x.ts; printf '3\n' > "$GH_FIXTURES/changed-78"
tnd 2 "$(cmdsid "$CSID" 'gh pr merge 78 --admin')" 'could not be read' \
  "#479 fewer rows than the PR's changed_files (the endpoint's silent 3000 cap) fails closed"
dgood 79 x; fjson 79 src/lib/x.ts 'src/lib/we\ird.ts'
tnd 2 "$(cmdsid "$CSID" 'gh pr merge 79 --admin')" 'could not be read' \
  "#479 a path the list cannot carry verbatim (a backslash) fails closed, never rewritten"
dgood 80 src/lib/x.ts; : > "$GH_FIXTURES/api-fail-80"
tnd 2 "$(cmdsid "$CSID" 'gh pr merge 80 --admin')" 'could not be read' \
  "#479 a failing gh api is a trip-wire for an inheriting child (fail closed)"
# The RIGOR side of the same list: an own-declared session, so no trip-wire runs.
dgood 81 x; fjson 81 'src/auth/session.ts=>docs/session.md'; vblock light false 81aaaa > "$GH_FIXTURES/comments-81"
tnd 2 "$(cmdsid "$PSID" 'gh pr merge 81 --admin')" 'below what the diff requires' \
  "#479 an auth file renamed to docs/ still derives FULL rigor: a light review does not clear it"
dgood 82 x; fjson 82 'docs/a.md=>docs/b.md'; vblock light false 82aaaa > "$GH_FIXTURES/comments-82"
tnd 0 "$(cmdsid "$PSID" 'gh pr merge 82 --admin')" - \
  "#479 (control) a docs-to-docs rename with a light review passes the floor"
clear_markers
dgood 83 src/lib/x.ts; : > "$GH_FIXTURES/api-fail-83"
tnd 2 "$(cmdsid "$PSID" 'gh pr merge 83 --admin')" 'cannot derive the review rigor' \
  "#479 the rigor floor FAILS CLOSED when the file list cannot be read (it used to be skipped)"
dgood 84 x; fjson 84 'src/auth/session.ts=>docs/session.md'; : > "$GH_FIXTURES/comments-84"
tnd 2 "$(cmdsid "$PSID" 'gh pr merge 84 --squash')" 'no machine-readable review verdict' \
  "#479 an auth file renamed to docs/ does NOT derive rigor:none — the no-review exemption does not apply"
# "#479 (control) a docs-to-docs rename with no verdict IS exempt" lives in the
# #324 (x24) block since 1.18 (#654): the exempt path reads the PR base's rules,
# and this harness serves no base.
# The trip-wire's RULES, on a copy of the hooks dir (every .sh travels with the
# gate, so the copy is not a degraded one): a table missing one trip-wire route,
# and a rule grep cannot compile, both decide nothing — so both are hits.
TWH="$TMP/tw-hooks"; mkdir -p "$TWH"; cp "$HOOKS_DIR"/*.sh "$HOOKS_DIR/route-table.tsv" "$TWH/"
twcase() { # twcase <label> — PR 61 (ordinary src/lib/x.ts), inheriting child, the copied gate
  local err got; err=$(cmdsid "$CSID" 'gh pr merge 61 --admin' | bash "$TWH/admin-merge-gate.sh" 2>&1 >/dev/null); got=$?
  if [ "$got" -eq 2 ] && printf '%s' "$err" | grep -Eq 'needs Charles|trip-wire evidence incomplete'; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [$DA delegation] $1 — want a trip-wire block, got exit $got"; printf '%s\n' "$err" | head -3 | sed 's/^/       | /'; fi
}
dgood 61 src/lib/x.ts
_twc=$(cmdsid "$CSID" 'gh pr merge 61 --admin' | bash "$TWH/admin-merge-gate.sh" 2>/dev/null; echo $?)
if [ "$_twc" = 0 ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [$DA delegation] #479 (control) the copied gate passes PR 61 unmodified (got $_twc) — the two cases below would be vacuous"; fi
clear_markers
awk -F'\t' '$2 != "SCHEMA/MIGRATION"' "$HOOKS_DIR/route-table.tsv" > "$TWH/route-table.tsv"
twcase "#479 a route table with NO SCHEMA/MIGRATION rows is a failure to decide, not 'no migrations'"
{ printf '[unclosed\tAUTH/SECURITY\tfull\ttrue\n'; cat "$HOOKS_DIR/route-table.tsv"; } > "$TWH/route-table.tsv"
twcase "#479 a trip-wire rule grep cannot compile (rc 2) is undecided, never 'no match'"
clear_markers; rm -rf "$TWH"; rm -f "$GH_FIXTURES"/files-*.json "$GH_FIXTURES"/changed-* "$GH_FIXTURES"/api-fail-*
dgood 62 supabase/migrations/0009_add.sql
tnd 0 "$(cmdsid "$PSID" 'gh pr merge 62 --admin')" - \
  "the CONDUCTOR's own declaration is not trip-wire-limited (condition 4 covers the human's own session)"
clear_markers
dgood 68 src/a.ts
tnd 0 "$(cmdsid "$CSID" 'gh pr merge 68 --squash --delete-branch')" - \
  "an inheriting child's PLAIN merge uses no delegated authority: the #371 gate, as for anyone"
marker_is 68 "…and arms the ratchet"; clear_markers
OSID="dadadada-0000-0000-0000-00000000000a"; declare_session "$OSID"
_sc=$(cd "$CLAUDE_PROJECT_DIR" && printf '{"session_id":"%s"}' "$OSID" | bash "$HOOKS_DIR/session-context.sh" 2>/dev/null)
if printf '%s' "$_sc" | grep -q "this session DECLARED 'solo-dev'"; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [session-context] an own-declared session is told DECLARED"; fi
# a CHILD's own '@declare off' beats its conductor's live declaration
tx_turn "$CSID" "working on it"; tx_turn "$CSID" "@declare off"; decl_record "$CSID" "@declare off" >/dev/null
dcheck "$CSID" 1 "a child that typed '@declare off' is NOT declared, though its conductor is" 'revoked in this session'
rm -f "$LETTUCE_STATE_DIR/declarations/$CSID.json" "$TXDIR/$CSID.jsonl"
dcheck "$CSID" 0 "(control: without the child's tombstone it inherits again)" '^source=inherited'
# the conductor revokes, through the REAL writer
tx_turn "$PSID" "@declare off"; decl_record "$PSID" "@declare off" >/dev/null
dcheck "$CSID" 1 "once the conductor types '@declare off', its child inherits nothing" 'revoked its declaration'
dgood 69 src/a.ts
t "$DA" 2 "$(cmdsid "$CSID" 'gh pr merge 69 --admin')" "…and the child's bypassing merge blocks"
clear_markers
# MUTANT: the declaration refusal is load-bearing. Neutered in a whole-directory
# copy (a partial copy degrades — guard-copies-run-degraded), an UNDECLARED
# session's bypass of a fully green PR must go from refused to allowed; if it
# does not, the suite would stay green with condition 1 gone.
_mdir=$(mktemp -d); cp -r "$HOOKS_DIR/." "$_mdir/" 2>/dev/null
sed -i 's/^if \[ "\$BYPASS" = 1 \] && \[ "\$MODE" = pre \] && \[ "\$DECL_RC" -ne 0 \]; then$/if false; then/' "$_mdir/admin-merge-gate.sh"
if cmp -s "$_mdir/admin-merge-gate.sh" "$HOOKS_DIR/admin-merge-gate.sh"; then
  FAIL=$((FAIL+1)); echo "FAIL [$DA mutant] the condition-1 line was not found to mutate — the pin is stale"
else
  dgood 74 src/a.ts; clear_markers
  printf '%s' "$(cmdsid "$S3" 'gh pr merge 74 --admin')" | bash "$HOOKS_DIR/$DA" >/dev/null 2>&1; _real=$?
  clear_markers
  printf '%s' "$(cmdsid "$S3" 'gh pr merge 74 --admin')" | bash "$_mdir/admin-merge-gate.sh" >/dev/null 2>&1; _mut=$?
  if [ "$_real" -eq 2 ] && [ "$_mut" -eq 0 ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL [$DA mutant] condition 1 SURVIVED neutering (real=$_real mutant=$_mut; want 2 then 0)"; fi
  clear_markers
fi
rm -rf "$_mdir"

# ── production resolution: no LETTUCE_STATE_DIR, a real repo and a linked worktree ─
_prd=$(mktemp -d); ( cd "$_prd" && git init -q main && cd main && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m x \
  && git worktree add -q ../wt >/dev/null 2>&1 ) >/dev/null 2>&1
PSX="dbdbdbdb-0000-0000-0000-00000000000b"; rm -f "$TXDIR/$PSX.jsonl"; tx_turn "$PSX" "hi"; tx_turn "$PSX" "@declare solo-dev"
"$PY" -c 'import json,sys
print(json.dumps({"session_id":sys.argv[1],"transcript_path":sys.argv[2],"cwd":sys.argv[3],"prompt":"@declare solo-dev"}))' \
  "$PSX" "$TXDIR/$PSX.jsonl" "$_prd/wt" | env -u LETTUCE_STATE_DIR bash "$DECL" record >/dev/null
if [ -f "$_prd/main/.git/lettuce/declarations/$PSX.json" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [declaration.sh] without the override, a worktree's record lands in <git-common-dir>/lettuce"; fi
_prc=$(env -u LETTUCE_STATE_DIR bash "$DECL" check --session "$PSX" --dir "$_prd/main" 2>&1)
if printf '%s' "$_prc" | grep -q '^declared=yes'; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1)); echo "FAIL [declaration.sh] the MAIN checkout reads a record written from a linked worktree ($_prc)"; fi
rm -rf "$_prd"

# ── the write guard ──────────────────────────────────────────────────────────
dguard() { # dguard <want> <payload> <label>
  local got; printf '%s' "$2" | bash "$DECL" guard >/dev/null 2>&1; got=$?
  if [ "$got" -eq "$1" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [declaration.sh guard] $3 — want $1, got $got"; fi
}
dguard 2 '{"tool_input":{"command":"echo {} > .git/lettuce/declarations/abc.json"}}' "Bash write into the declarations dir is refused"
dguard 2 '{"tool_input":{"command":"cp x C:\\\\repo\\\\.git\\\\lettuce\\\\declarations\\\\a.json"}}' "…Windows separators too"
dguard 2 '{"tool_input":{"file_path":"/r/.git/lettuce/declarations/a.json","content":"{}"}}' "Write tool into the declarations dir is refused"
dguard 0 '{"tool_input":{"command":"bash .claude/hooks/declaration.sh status"}}' "the status command itself is allowed"
dguard 2 '{"tool_input":{"file_path":"C:/Users/u/AppData/Roaming/Claude/claude-code-sessions/o/a/local_x.json"}}' \
  "the desktop session metadata (inheritance's other input) is guarded alike"
dguard 0 '{"tool_input":{"file_path":"/r/docs/declarations.md"}}' "an unrelated file named like it is allowed"
dguard 0 '{"tool_input":{"command":"cat > docs/notes.md <<'"'"'E'"'"'\nrecords live in .git/lettuce/declarations/\nE"}}' \
  "a HEREDOC BODY naming the path is data, not a write (#306 class; refused on this guard's first live day)"
dguard 2 '{"tool_input":{"command":"python - <<'"'"'PY'"'"'\nprint(open(\".git/lettuce/declarations/x.json\").read())\nPY"}}' \
  "1.4: a heredoc fed to an INTERPRETER is program source, not data — its body is screened (#471 follow-up)"
dguard 2 '{"tool_input":{"command":"cat > .git/lettuce/declarations/x.json <<'"'"'E'"'"'\n{}\nE"}}' \
  "…but a heredoc whose REDIRECT TARGET is the path is still refused"

# ── session start tells the session what it holds ────────────────────────────
declare_conductor; desk_session child "$CSID" conductor
_sc=$(cd "$CLAUDE_PROJECT_DIR" && printf '{"session_id":"%s"}' "$CSID" | bash "$HOOKS_DIR/session-context.sh" 2>/dev/null)
if printf '%s' "$_sc" | grep -q "INHERITS 'solo-dev' from the conductor"; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [session-context] an inheriting child is told so at session start"; fi
_sc=$(cd "$CLAUDE_PROJECT_DIR" && printf '{"session_id":"%s"}' "$S3" | bash "$HOOKS_DIR/session-context.sh" 2>/dev/null)
if printf '%s' "$_sc" | grep -q "is NOT declared"; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [session-context] an undeclared session is told it is NOT declared"; fi
undeclare; rm -f "$GH_FIXTURES"/*; clear_markers

# ── #938: bounded mode (--max-seconds) ──────────────────────────────────────
# The mode's two regions are SLICED out of this file by their markers and run
# around a small body, so the real stop path and the real summary are under
# test without running this 12,000-line file inside itself. NO case here runs
# the real file: a broken refusal or a broken stop would then start a whole
# unbounded run of it, which is the failure #938 reports, inside its own test.
{
  _bm_ok() { if [ "$1" = 0 ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL [#938 bounded] $2"; fi; }
  _bm_mini() { # _bm_mini <tag> <body> -> $TMP/bm-<tag>.sh: prelude slice + body + summary slice
    { printf '#!/bin/bash\nset -u\n'
      sed -n '/BOUNDED-MODE-START$/,/^# ── BOUNDED-MODE-END/p' "$0"
      printf 'PASS=0; FAIL=0\n%s\n' "$2"
      sed -n '/^# BOUNDED-SUMMARY-START/,/^# BOUNDED-SUMMARY-END/p' "$0"
    } > "$TMP/bm-$1.sh"
  }
  _bm_plain='^hook tests: [0-9]+ passed, [0-9]+ failed$'   # the line a caller greps for a finished run
  # (a) both slices were found: an empty slice would make every case below vacuous.
  _bm_mini probe ':'
  _bm_ok $(grep -q 'ht_stop "\$LINENO"' "$TMP/bm-probe.sh" && grep -q '^\[ "\$FAIL" -eq 0 \]$' "$TMP/bm-probe.sh" && echo 0 || echo 1) \
    "the BOUNDED-MODE and BOUNDED-SUMMARY regions could not be sliced out of $0 by their markers"
  # (b) finished inside the limit: the ordinary summary and the ordinary exit code.
  _bm_mini done 'PASS=3'
  _bm_out=$(bash "$TMP/bm-done.sh" --max-seconds 60 2>&1 </dev/null); _bm_rc=$?
  _bm_ok $([ "$_bm_rc" = 0 ] && [ "$(printf '%s\n' "$_bm_out" | tail -1)" = "hook tests: 3 passed, 0 failed" ] \
           && ! printf '%s' "$_bm_out" | grep -qE 'NOT RUN|INCOMPLETE' && echo 0 || echo 1) \
    "a bounded run that finishes in time must end exactly like an unbounded one (rc=$_bm_rc): $_bm_out"
  _bm_mini red 'PASS=1; FAIL=1'
  _bm_out=$(bash "$TMP/bm-red.sh" --max-seconds 60 2>&1 </dev/null); _bm_rc=$?
  _bm_ok $([ "$_bm_rc" = 1 ] && echo 0 || echo 1) "a bounded run that finishes with a failed case must exit 1 (rc=$_bm_rc)"
  # (c) stopped at the limit: exit 3, a NOT RUN line, an INCOMPLETE summary that the
  #     caller's "N passed, M failed" pattern does NOT match, and nothing after the stop ran.
  #     The child the body was waiting on has gone by the time the run returns.
  #     SECONDS counts whole clock seconds, so a 4-second limit can fire a little
  #     after 3s: the body has 3 seconds to reach its 5-second child, never 0.
  _bm_mini stop 'PASS=2
bash -c '\''echo $$ > "$0"; sleep 5'\'' "$BM_PIDF"
PASS=3
echo AFTER-THE-LIMIT'
  #     Output goes to a FILE: a $(...) capture waits for every process holding
  #     the pipe, so it would wait for a leftover child and then find none.
  BM_PIDF="$TMP/bm-child.pid" bash "$TMP/bm-stop.sh" --max-seconds 4 > "$TMP/bm-stop.out" 2>&1 </dev/null; _bm_rc=$?
  _bm_pid=$(cat "$TMP/bm-child.pid" 2>/dev/null)
  _bm_ok $([ -n "$_bm_pid" ] && ! kill -0 "$_bm_pid" 2>/dev/null && echo 0 || echo 1) \
    "a run stopped at the limit left its child (pid '${_bm_pid:-none recorded}') running"
  _bm_out=$(cat "$TMP/bm-stop.out")
  _bm_ok $([ "$_bm_rc" = 3 ] && echo 0 || echo 1) "a run stopped at the limit must exit 3, never 0 (rc=$_bm_rc): $_bm_out"
  _bm_ok $(printf '%s\n' "$_bm_out" | grep -qE '^NOT RUN \[time limit\] the 4-second limit was reached after [0-9]+s, before line [0-9]+ of [0-9]+ ' && echo 0 || echo 1) \
    "a run stopped at the limit must print a NOT RUN line naming the limit and the line it stopped before: $_bm_out"
  _bm_ok $(printf '%s\n' "$_bm_out" | grep -qE '^hook tests: 2 passed, 0 failed, INCOMPLETE ' && ! printf '%s\n' "$_bm_out" | grep -qE "$_bm_plain" && echo 0 || echo 1) \
    "a stopped run's summary must say INCOMPLETE and must not match the finished-run line a caller greps: $_bm_out"
  _bm_ok $(printf '%s' "$_bm_out" | grep -q 'AFTER-THE-LIMIT' && echo 1 || echo 0) "a case after the limit ran anyway: $_bm_out"
  # (d) every bad spelling refuses before a case runs: exit 2, and the body never starts.
  _bm_mini args 'echo BODY-RAN; PASS=1'
  for _bm_a in '--max-seconds' '--max-seconds 0' '--max-seconds 10x' '--max-seconds -5' '--max-seconds 1234567' '--max-second 600' 'fast'; do
    _bm_out=$(bash "$TMP/bm-args.sh" $_bm_a 2>&1 </dev/null); _bm_rc=$?
    _bm_ok $([ "$_bm_rc" = 2 ] && printf '%s' "$_bm_out" | grep -q 'nothing was run' && ! printf '%s' "$_bm_out" | grep -qE 'BODY-RAN|hook tests:' && echo 0 || echo 1) \
      "'run.sh $_bm_a' must refuse with exit 2 before any case runs (rc=$_bm_rc): $(printf '%s' "$_bm_out" | head -2)"
  done
  # (e) the default run installs nothing: with no argument there is no DEBUG trap,
  #     and with the limit there is one. The body writes the trap to a file itself
  #     (no subshell in between), so the answer is that shell's own trap.
  _bm_mini trap 'trap -p DEBUG > "$BM_TRAPF"'
  BM_TRAPF="$TMP/bm-trap-off.txt" bash "$TMP/bm-trap.sh" >/dev/null 2>&1 </dev/null; _bm_rc=$?
  _bm_ok $([ "$_bm_rc" = 0 ] && [ -f "$TMP/bm-trap-off.txt" ] && [ ! -s "$TMP/bm-trap-off.txt" ] && echo 0 || echo 1) \
    "a run with no argument must install no DEBUG trap (rc=$_bm_rc): $(cat "$TMP/bm-trap-off.txt" 2>&1)"
  BM_TRAPF="$TMP/bm-trap-on.txt" bash "$TMP/bm-trap.sh" --max-seconds 60 >/dev/null 2>&1 </dev/null
  _bm_ok $(grep -q 'ht_stop' "$TMP/bm-trap-on.txt" 2>/dev/null && echo 0 || echo 1) "a run with --max-seconds must hold the DEBUG trap that stops it"
  unset _bm_out _bm_rc _bm_pid _bm_a _bm_plain
}

# ── #181: the re-run must actually have RUN ─────────────────────────────────
# A harvest that picks up nothing is green. This is the floor that makes the
# coverage claim checkable rather than asserted: the four inverted guards
# contribute well over a hundred blocking cases between them, so a count near
# zero means the instrumentation stopped firing (a helper renamed, $NOJQ_BIN
# unset, a `want` no longer literal 2) rather than that the property holds.
# Raise it deliberately when cases are added; never lower it to go green.
# Floor is the MEASURED count at the commit that introduced it, not an estimate:
# a guessed floor is either unreachable or meaningless. Raise it deliberately
# when cases are added; never lower it. Was 88; raised to 157 and then to 184 by
# the git-doctrine evasion sweep (measured on macOS local, re-measured in CI).
# The comment once said 121 while the line below set 157 — a stale number on the
# one line whose whole purpose is being a MEASURED, auditable value. Round-11
# review catch; if these two ever disagree again, the code is the measurement.
NOJQ_FLOOR=184
if [ "${NOJQ_RERUNS:-0}" -ge "$NOJQ_FLOOR" ]; then PASS=$((PASS+1)); else
  FAIL=$((FAIL+1))
  echo "FAIL [#181] degraded re-run coverage collapsed — ${NOJQ_RERUNS:-0} re-runs, floor is $NOJQ_FLOOR."
  echo "       | Every exit-2 case for the four inverted guards should re-run on a jq-less PATH."
  echo "       | A low count means the instrumentation stopped firing, not that the guards are fine."
fi
echo "[#181] degraded re-runs executed: ${NOJQ_RERUNS:-0} (floor $NOJQ_FLOOR)"

# BOUNDED-SUMMARY-START (#938): the limit no longer applies once every case ran.
trap - DEBUG
echo "----------------------------------------"
echo "hook tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
# BOUNDED-SUMMARY-END
