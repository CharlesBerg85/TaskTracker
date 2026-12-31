#!/usr/bin/env bash
# pr-slot.sh — wait your turn to open a PR (LCX 2.0q, #699). Version 1.6.1 (1.6.1 = 1.6 + the NO_VERDICT hint no longer says to save the block by hand: codex-review.js 2.5 saves it, #717; 1.3 = 1.0.1 #766 same-change rule + the per-command flag allowlist of LCX 2.0t; 1.4 = 1.3 + main's 1.1 slot-ownership fix, #752/#759, merged in by the 2026-12-10 main -> proving-grounds re-sync; 1.5 = 1.4 + #800 PR C's merge modes; 1.6 = 1.5 + #800 PR E: the slot is deprecated and `live` points at scripts/live-claim.sh).
#
# DEPRECATED (#800, Charles 2026-12-10): the PR slot serialises only projects that
# still run mode=slot. LiquidTeams projects move to mode=queue (GitHub's merge
# queue) and every other project to mode=off. It keeps working until the vend has
# moved everyone. The LIVE CLAIM is not deprecated: it moved to its own front
# door, scripts/live-claim.sh, which works in every mode (it calls `live` here).
#
# One open PR per project, across both developers. A finished, codex-clean branch
# waits in a first-come LINE (on its own machine, pushed, no PR: no CI) and opens
# its PR only when it holds the project's SLOT. One CLAIM covers the whole trip:
# PR open -> CI -> merge -> deploy green -> RELEASE. pr-create-gate.sh refuses
# `gh pr create` unless this branch holds the slot. Protocol and rules:
# patterns/conductor-mesh.md §10; the ledger grammar and replay rules:
# .claude/hooks/lib-pr-slot.sh.
#
# YOU HOLD THE SLOT when the ledger's holder is your KEY **and** the GitHub LOGIN
# it recorded is yours. A key is whatever the caller named — a branch, a
# live:<label> — so it is the same string for every claimant of it, and only the
# login tells the winner of a race from the loser (#752).
#
# USAGE  bash scripts/pr-slot.sh <command> [flags]
#   ready                 THE ENTRY POINT. Claims the slot if it is your turn,
#                         otherwise joins the line, then prints the one background
#                         command to wait with.
#   status [--json]       holder, frozen flag, the line, ignored lines and why;
#                         --json is schema 1 (see status_json below).
#   queue                 join the line (or move to the back if the head changed).
#   claim [--fix]         take the slot (your turn only; --fix while frozen).
#   release --uat green|red|none [--pr N] [--merge SHA] [--run ID]
#   release --ci-red [--pr N]     red CI past 30 minutes: free the slot; re-queue
#                         once the fix is reviewed.
#   leave                 drop out of the line.
#   live claim <label> [--fix] | live release <label> --uat green|red|none [--run ID]
#                         a live-environment change (AWS, a migration…) holds the
#                         slot like a PR (§10 "Not only merges").
#   render                rebuild the issue body's "current line" table from the
#                         ledger (display only; nothing reads it).
#   watch-cmd             print the single background command for the current
#                         state (§10 2a–2d, or a ≤15-minute single shot).
#   init --issue N        cut a project over: posts `PROTOCOL 1`, adds the table
#                         markers, retitles the issue, prints the conf to commit.
#   doctor                check gh auth, the conf, the markers, git config, push.
#   Common flags: --branch B (default: current branch), --by "<conductor title>",
#   --human <name> (defaults: git config lettuce.conductor / lettuce.human),
#   --note "<text>" (commentary after the ledger line).
#
# OUTCOMES (stdout, first word): CLAIMED, QUEUED position=N, ALREADY_QUEUED
# position=N, LOST_RACE_QUEUED position=N, RELEASED, LEFT, RENDERED,
# LEDGER_UPDATED_RENDER_FAILED. REFUSALS (stderr): `REFUSED <CODE>: <why>` then
# `next: <exact command>`. Codes: NO_CONF, SOLO, QUEUE, NO_LEDGER, BAD_CONF, NOT_INITIALISED,
# GH_ERROR, NOT_PUSHED, NO_VERDICT, SLOT_HELD, NOT_YOUR_TURN, NOT_IN_LINE,
# FROZEN, HEAD_MOVED, NOT_HOLDER, NO_IDENTITY, ALREADY_INITIALISED, NO_MARKERS.
# EXIT 0 done · 1 refused · 2 usage · 3 environment (gh, network, git).
set -u

die_usage() { echo "pr-slot: $1 (bash scripts/pr-slot.sh --help)" >&2; exit 2; }
refuse() { echo "REFUSED $1: $2" >&2; [ -n "${3:-}" ] && echo "next: $3" >&2; [ -n "${ISSUE_URL:-}" ] && echo "ledger: $ISSUE_URL" >&2; exit "${4:-1}"; }

case ${1:-} in -h|--help|help|'') sed -n '2,/^set -u$/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 0 ;; esac
CMD=$1; shift
case $CMD in ready|status|queue|claim|release|leave|live|render|watch-cmd|init|doctor) ;; *) die_usage "unknown command '$CMD'" ;; esac
SUB=''
[ "$CMD" = live ] && { SUB=${1:-}; shift || true; LABEL=${1:-}; shift || true; }
JSON=0; ISSUE_ARG=''; UAT=''; RUN=''; MERGE=''; PRNUM=''; CIRED=0; FIX=0; NOTE=''; BRANCH=''; BY=''; HUMAN=''
SEEN=''
while [ $# -gt 0 ]; do
  case $1 in --*) SEEN="$SEEN $1" ;; esac
  case $1 in
    --json) JSON=1 ;;
    --fix) FIX=1 ;;
    --ci-red) CIRED=1 ;;
    --issue|--uat|--run|--merge|--pr|--note|--branch|--by|--human)
      [ $# -ge 2 ] || die_usage "$1 needs a value"
      case $1 in
        --issue) ISSUE_ARG=$2 ;; --uat) UAT=$(printf '%s' "$2" | tr 'A-Z' 'a-z') ;; --run) RUN=$2 ;;
        --merge) MERGE=$2 ;; --pr) PRNUM=${2#\#} ;; --note) NOTE=$2 ;; --branch) BRANCH=$2 ;;
        --by) BY=$2 ;; --human) HUMAN=$2 ;;
      esac; shift ;;
    *) die_usage "unknown argument '$1'" ;;
  esac
  shift
done
# Each command takes only its own flags, checked on the PARSED argv, after the shell has joined any
# quotes (LCX 2.0t, fix-only check 3's High: `status --iss''ue N` passed the textual ask rule
# `pr-slot.sh * --issue *`, and Bash handed this script `--issue`). Only init and doctor take --issue,
# so no allow-listed command (ready/status/queue/release/leave/watch-cmd) can point the ledger at
# another issue, however the flag is spelled. A flag a command does not list is a usage error.
# --fix (claim through a uat=red freeze) is taken ONLY by claim and live, which are not allow-listed,
# so breaking a freeze always prompts (full round cxr-37ab5efdfbcf48ab4665, a verified High: `ready
# --fix` claimed through the freeze under the allowed `pr-slot.sh ready *`). queue never read it.
case $CMD in
  ready|queue) OK_FLAGS='--branch --by --human --note' ;;
  claim)     OK_FLAGS='--branch --by --human --note --fix' ;;
  status)    OK_FLAGS='--json --branch' ;;
  release)   OK_FLAGS='--uat --pr --merge --run --ci-red --branch --by --human --note' ;;
  leave)     OK_FLAGS='--branch --by --human --note' ;;
  watch-cmd) OK_FLAGS='--branch' ;;
  render)    OK_FLAGS='' ;;
  live)      OK_FLAGS='--fix --uat --run --by --human --note' ;;
  init|doctor) OK_FLAGS='--issue --by --human --note' ;;
  *) OK_FLAGS='' ;;
esac
for f in $SEEN; do
  case " $OK_FLAGS " in *" $f "*) ;; *) die_usage "$CMD does not take $f" ;; esac
done

ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || refuse GH_ERROR "not inside a git checkout" '' 3
LIB="$ROOT/.claude/hooks/lib-pr-slot.sh"
[ -r "$LIB" ] || refuse GH_ERROR "$LIB is missing (vend .claude/hooks/lib-pr-slot.sh)" '' 3
# shellcheck source=../.claude/hooks/lib-pr-slot.sh
. "$LIB"
G() { git -C "$ROOT" "$@"; }

read -r HOST OWNER REPO <<EOF
$(prslot_slug "$(G config --get remote.origin.url 2>/dev/null)")
EOF
[ -n "${REPO:-}" ] || refuse GH_ERROR "origin is not a host/owner/repo remote" '' 3
prslot_conf "$ROOT"
ISSUE=${ISSUE_ARG:-$PRSLOT_ISSUE}
ISSUE_URL=''; [ -n "$ISSUE" ] && ISSUE_URL="https://$HOST/$OWNER/$REPO/issues/$ISSUE"
api() { prslot_gh 20 api --hostname "$HOST" "$@"; }

# need_ledger — the live-claim ledger: the slot issue (mode=slot), or issue= in a
# mode=off / mode=queue conf (#800).
need_ledger() {
  case $PRSLOT_MODE in
    shared) ;;
    off|solo|queue) [ -n "$ISSUE" ] || refuse NO_LEDGER "this project (mode=$PRSLOT_MERGE_MODE) names no live-claim ledger issue" "add issue=<N> to $PRSLOT_CONF_FILE on the default branch, then: bash scripts/pr-slot.sh init --issue <N>" ;;
    bad) refuse BAD_CONF "$PRSLOT_CONF_REF:$PRSLOT_CONF_FILE: $PRSLOT_CONF_ERR" "fix the conf on the default branch" ;;
    *) refuse NO_LEDGER "no .claude/merge-mode.conf on origin's default branch, so no live-claim ledger issue" "commit .claude/merge-mode.conf = mode=off issue=<N>, then: bash scripts/pr-slot.sh init --issue <N>" ;;
  esac
}
need_shared() {
  case $PRSLOT_MODE in
    shared) ;;
    solo|off) refuse SOLO "this project is mode=$PRSLOT_MODE in $PRSLOT_CONF_REF:$PRSLOT_CONF_FILE; there is no slot to wait for" "gh pr create (mode=off: no serialization, #800)" ;;
    queue) refuse QUEUE "this project is mode=queue in $PRSLOT_CONF_REF:$PRSLOT_CONF_FILE: GitHub's merge queue serialises merges, there is no slot (#800)" "gh pr create, then once green: gh pr merge <N> --auto --match-head-commit <head sha>" ;;
    bad) refuse BAD_CONF "$PRSLOT_CONF_REF:$PRSLOT_CONF_FILE: $PRSLOT_CONF_ERR" "fix the conf on the default branch" ;;
    *) refuse NO_CONF "no .claude/merge-mode.conf (or legacy .claude/pr-slot.conf) on origin's default branch${PRSLOT_CONF_ERR:+ ($PRSLOT_CONF_ERR)}" "bash scripts/pr-slot.sh init --issue <slot issue number>" ;;
  esac
}
STATE=''
load_state() {
  local nd rc
  nd=$(prslot_fetch "$HOST" "$OWNER" "$REPO" "$ISSUE" 20); rc=$?
  [ "$rc" -eq 0 ] || refuse GH_ERROR "could not read the ledger (gh exit $rc)" "gh auth status; then re-run" 3
  STATE=$(printf '%s' "$nd" | sed '/^$/d' | prslot_replay) || refuse GH_ERROR "the ledger did not replay" '' 3
  [ "$(printf '%s' "$STATE" | jq -r .protocol)" = 1 ] || refuse NOT_INITIALISED "the ledger has no PROTOCOL 1 line yet" "bash scripts/pr-slot.sh init --issue $ISSUE"
}
st() { printf '%s' "$STATE" | jq -r "$@"; }
LOGIN=''
whoami_gh() { [ -n "$LOGIN" ] || LOGIN=$(api user --jq .login 2>/dev/null) || LOGIN=''; [ -n "$LOGIN" ] || refuse GH_ERROR "gh is not signed in to $HOST" "gh auth login --hostname $HOST" 3; }
identity() {
  [ -n "$BY" ] || BY=$(G config --get lettuce.conductor 2>/dev/null) || BY=''
  [ -n "$HUMAN" ] || HUMAN=$(G config --get lettuce.human 2>/dev/null) || HUMAN=''
  [ -n "$BY" ] || refuse NO_IDENTITY "no conductor title for the ledger line" "git config lettuce.conductor \"<your conductor's title>\"  (or --by)"
  [ -n "$HUMAN" ] || refuse NO_IDENTITY "no human name for the ledger line" "git config lettuce.human <your name>  (or --human)"
}
cur_branch() {
  [ -n "$BRANCH" ] || BRANCH=$(G symbolic-ref -q --short HEAD 2>/dev/null) || BRANCH=''
  case $BRANCH in ''|-*|*[!A-Za-z0-9._/-]*) refuse NOT_PUSHED "'${BRANCH:-detached HEAD}' is not a branch this tool can queue" "git switch <your branch>" ;; esac
}
HEADSHA=''
cur_head() { HEADSHA=$(G rev-parse -q --verify "refs/heads/$BRANCH^{commit}" 2>/dev/null) || refuse NOT_PUSHED "branch $BRANCH does not resolve here" "git switch $BRANCH"; }
need_pushed() {
  local r
  r=$(prslot_deadline 20 git -C "$ROOT" ls-remote origin "refs/heads/$BRANCH" 2>/dev/null | awk '{print $1}')
  [ "$r" = "$HEADSHA" ] || refuse NOT_PUSHED "origin/$BRANCH is ${r:-absent}, not ${HEADSHA:0:12}: a queued branch must be pushed (a branch push runs no CI; only a PR does)" "git push -u origin $BRANCH"
}
VERDICT=''
need_verdict() {
  local out
  out=$(cd "$ROOT" && bash "$ROOT/.claude/hooks/pr-create-gate.sh" --verdict-only --branch "$BRANCH" 2>/dev/null) || out=''
  VERDICT=$(printf '%s\n' "$out" | sed -n 's/^verdict=//p' | head -1)
  [ -n "$VERDICT" ] || refuse NO_VERDICT "no saved clean codex verdict covers ${HEADSHA:0:12}; only finished work takes a spot" "/codex-review on this branch (the run saves its own block, codex-review.js 2.5), then bash scripts/pr-slot.sh ready"
}
# same_change <old sha> <new sha> — the gate's carry rule (lib-pr-slot.sh
# prslot_same_change, #766): the same commit, or the same OWN change against the
# default base, wherever a base merge moved it. 1.0 compared the raw diffs byte
# for byte, and a required base merge into a shared record file read as a
# different change (HEAD_MOVED on every claim after main moved).
same_change() { prslot_same_change "$ROOT" "refs/remotes/$PRSLOT_CONF_REF" "$1" "$2"; }
post() {
  local body=$1
  [ -n "$NOTE" ] && body="$body"$'\n\n'"$NOTE"
  api -X POST "repos/$OWNER/$REPO/issues/$ISSUE/comments" -f body="$body" >/dev/null 2>&1 \
    || refuse GH_ERROR "could not post to the ledger" "gh auth status; then re-run" 3
}
pos_of() { st --arg b "$1" '[.line[] | select(.branch == $b) | .position][0] // empty'; }
# WHO HOLDS THE SLOT is the KEY **and** the LOGIN the replay recorded (#752).
# Every key is built wholly from the caller's own argument — a branch name, or
# live:<label> — so it is identical for every concurrent claimant of it and
# cannot tell the winner of a race from the loser: both reload the same
# holder.key, and a key-only test let BOTH print CLAIMED, then both run the live
# operation the slot exists to serialise. lib-pr-slot.sh records .holder.login
# for every holder kind (live, branch) and admits only the first CLAIM, so the
# login is the one thing that differs. This is the same pair `release` has always
# compared, and the replay's own rule 7 (only the owner changes an entry).
#   holder_is_me  — this key is held BY ME: the only thing that may say CLAIMED.
#   holder_other  — this key is held, by someone else: refuse SLOT_HELD.
# $LOGIN is never empty here (whoami_gh refuses first), and an empty one matches
# nothing: .holder.login is a non-empty string for every holder.
holder_is_me() { [ -n "$LOGIN" ] && [ "$(st '.holder.key // empty')" = "$1" ] && [ "$(st '.holder.login // empty')" = "$LOGIN" ]; }
holder_other() { [ "$(st '.holder.key // empty')" = "$1" ] && [ "$(st '.holder.login // empty')" != "$LOGIN" ]; }
# can_claim <branch> <now> -> prints a reason code, empty when it may claim.
can_claim() {
  printf '%s' "$STATE" | jq -r --arg b "$1" --arg me "$LOGIN" --argjson now "$2" --argjson fix "$FIX" '
    ([.line[] | select(.branch == $b)][0]) as $e
    | if .holder != null then (if .holder.key == $b and .holder.login == $me then "HOLDS" else "SLOT_HELD" end)
      elif .frozen and $fix == 0 then "FROZEN"
      elif .override_next == $b or (.line | length) == 0 then ""
      elif $e == null then "NOT_IN_LINE"
      elif $e.position == 1 or $now >= $e.eligible_at then ""
      else "NOT_YOUR_TURN" end'
}
render_table() {
  printf '%s' "$STATE" | jq -r --arg now "$(date -u +%Y-%m-%dT%H:%MZ)" '
    def s7: .[0:7];
    def hm: todate | .[11:16] + "Z";
    "<!-- PR-LINE:BEGIN -->",
    "### Current line (rebuilt from the ledger by `scripts/pr-slot.sh render`, \($now))",
    "The comments below are the ledger and the source of truth; this table is display only.",
    (if .frozen then "\n**🧊 FROZEN** after a `uat=red` release: only a `CLAIM … fix` counts until a `uat=green` release." else empty end),
    "",
    "| # | Branch | Head | Human | Conductor | State |",
    "|---|---|---|---|---|---|",
    (if .holder != null then
      "| 🟢 | `\(.holder.key)` | \(if .holder.head then "`" + (.holder.head | s7) + "`" else "–" end) | \(.holder.human // "?") | \(.holder.by // "?") | holds the slot since \(.holder.since | hm)\(if .holder.fix then " (fix)" else "" end) |"
     else "| – | _slot free_ | | | | |" end),
    (.line[] | "| \(.position) | `\(.branch)` | `\(.head | s7)` | \(.human // "?") | \(.by // "?") | waiting\(if .eligible_at then "; turn from " + (.eligible_at | hm) else "" end) |"),
    "<!-- PR-LINE:END -->"'
}
do_render() {
  local body new t
  body=$(api "repos/$OWNER/$REPO/issues/$ISSUE" --jq .body 2>/dev/null) || { echo "LEDGER_UPDATED_RENDER_FAILED (could not read the issue body)"; return 1; }
  case $body in *'<!-- PR-LINE:BEGIN -->'*'<!-- PR-LINE:END -->'*) ;; *) echo "LEDGER_UPDATED_RENDER_FAILED (no PR-LINE markers in the issue body; bash scripts/pr-slot.sh init --issue $ISSUE)"; return 1 ;; esac
  t=$(mktemp -d) || return 1
  printf '%s' "$body" | tr -d '\r' > "$t/old"; render_table > "$t/table"
  awk -v tf="$t/table" 'BEGIN { while ((getline l < tf) > 0) tab = tab l "\n" }
    /<!-- PR-LINE:BEGIN -->/ && !done { printf "%s", tab; skip = 1; next }
    skip && /<!-- PR-LINE:END -->/ { skip = 0; done = 1; next }
    !skip { print }' "$t/old" > "$t/new"
  jq -n --rawfile b "$(prslot_npath "$t/new")" '{body: $b}' > "$t/req.json"
  if api -X PATCH "repos/$OWNER/$REPO/issues/$ISSUE" --input "$(prslot_npath "$t/req.json")" >/dev/null 2>&1; then rm -rf "$t"; echo RENDERED; return 0; fi
  rm -rf "$t"; echo "LEDGER_UPDATED_RENDER_FAILED (the PATCH failed; bash scripts/pr-slot.sh render)"; return 1
}
watch_cmd() {
  local hk pr
  hk=$(st '.holder.key // empty'); [ "$(st '.holder.kind // empty')" = branch ] || hk=''
  if [ -n "$hk" ]; then
    pr=$(api "repos/$OWNER/$REPO/pulls?state=open&head=$OWNER:$hk" --jq '.[0].number // empty' 2>/dev/null) || pr=''
    if [ -n "$pr" ]; then echo "gh pr checks $pr --watch --repo $OWNER/$REPO   # background; when it exits: bash scripts/pr-slot.sh status (§10 2a-2d)"; return; fi
  fi
  echo "sleep 900; bash scripts/pr-slot.sh status   # background, one shot at a time (§10 fallback)"
}
status_json() {
  local now=$1 rc=$2 next=$3
  printf '%s' "$STATE" | jq --arg mode "$PRSLOT_MODE" --arg url "$ISSUE_URL" --arg b "$BRANCH" --arg rc "$rc" --arg next "$next" --argjson now "$now" '
    {schema: 1, mode: $mode, issue_url: $url, protocol, holder, frozen, override_next,
     line: [.line[] | {position, branch, head, verdict, human, conductor: .by, login, queued_at: (.queued_at | todate), eligible_at: (if .eligible_at then (.eligible_at | todate) else null end)}],
     turn_expires_at: (if .holder == null and (.line | length) > 1 then (.line[1].eligible_at | todate) else null end),
     branch: $b, can_claim: ($rc == ""), reason_code: (if $rc == "" then null else $rc end), next_action: $next,
     ignored, now: ($now | todate)}'
}

NOW=$(date -u +%s)
case $CMD in
  status)
    if [ "$PRSLOT_MODE" != shared ]; then
      if [ "$JSON" = 1 ]; then jq -n --arg m "$PRSLOT_MODE" --arg e "$PRSLOT_CONF_ERR" '{schema: 1, mode: $m, error: (if $e == "" then null else $e end)}'; else echo "mode=$PRSLOT_MODE${PRSLOT_CONF_ERR:+ ($PRSLOT_CONF_ERR)}: no slot to wait for"; fi
      exit 0
    fi
    # whoami_gh before can_claim: HOLDS is "I hold it", which needs this login,
    # not only the branch name (#752). The ledger read above already needed gh.
    load_state; whoami_gh; BRANCH=${BRANCH:-$(G symbolic-ref -q --short HEAD 2>/dev/null)}
    RC=$(can_claim "$BRANCH" "$NOW")
    case $RC in
      '') NEXT="bash scripts/pr-slot.sh ready" ;; HOLDS) NEXT="gh pr create (you hold the slot); release when deployed: bash scripts/pr-slot.sh release --uat green" ;;
      NOT_IN_LINE) NEXT="bash scripts/pr-slot.sh ready" ;; *) NEXT=$(watch_cmd) ;;
    esac
    if [ "$JSON" = 1 ]; then status_json "$NOW" "$RC" "$NEXT"; exit 0; fi
    echo "ledger: $ISSUE_URL"
    render_table | sed -n '/^| /p'
    st '.ignored[-5:][] | "ignored: \(.line[0:70]) — \(.reason)"'
    echo "you ($BRANCH): ${RC:-may claim now}"; echo "next: $NEXT" ;;

  ready|queue|claim)
    need_shared; cur_branch; cur_head; load_state; whoami_gh
    POS=$(pos_of "$BRANCH")
    holder_is_me "$BRANCH" && { echo "CLAIMED (already: $BRANCH holds the slot)"; exit 0; }
    # The same branch name on the other developer's machine is not this branch:
    # saying CLAIMED there told a non-holder it held the slot, and posted nothing
    # (#752). A QUEUE would be ignored by the replay anyway ("this branch holds
    # the slot"), so refuse rather than join a line this name cannot enter.
    holder_other "$BRANCH" && refuse SLOT_HELD "$BRANCH holds the slot for $(st '.holder.login'), not for you ($LOGIN): a branch name is not an identity, and only the holder's login releases it" "$(watch_cmd)"
    need_pushed; need_verdict; identity
    E_HEAD=$(st --arg b "$BRANCH" '[.line[] | select(.branch == $b) | .head][0] // empty')
    do_queue() {
      if [ -n "$E_HEAD" ] && [ "$E_HEAD" = "$HEADSHA" ]; then echo "ALREADY_QUEUED position=$POS"; return; fi
      post "QUEUE $BRANCH head=$HEADSHA verdict=$VERDICT by $BY ($HUMAN)"
      load_state; POS=$(pos_of "$BRANCH")
      [ -n "$POS" ] || refuse GH_ERROR "posted QUEUE but the replay does not show $BRANCH in line: $(st --arg b "$BRANCH" '[.ignored[] | select(.line | contains($b))][-1].reason // "unknown"')" "bash scripts/pr-slot.sh status" 3
      echo "QUEUED position=$POS"
    }
    if [ "$CMD" = queue ]; then do_queue; do_render >&2 || true; exit 0; fi
    # A queued head that is a different CHANGE lost its spot: re-queue at the back.
    if [ -n "$E_HEAD" ] && ! same_change "$E_HEAD" "$HEADSHA"; then
      [ "$CMD" = claim ] && refuse HEAD_MOVED "queued head ${E_HEAD:0:12} and the branch head ${HEADSHA:0:12} are different changes; the spot was for the reviewed change" "bash scripts/pr-slot.sh queue   (goes to the back)"
      E_HEAD=''; do_queue; do_render >&2 || true; echo "watch: $(watch_cmd)"; exit 0
    fi
    RC=$(can_claim "$BRANCH" "$NOW")
    if [ -n "$RC" ]; then
      if [ "$CMD" = claim ]; then
        case $RC in
          FROZEN) refuse FROZEN "the slot is frozen after a uat=red release; only a fix claims" "bash scripts/pr-slot.sh claim --fix   (only if this branch IS the revert or fix)" ;;
          NOT_IN_LINE) refuse NOT_IN_LINE "the line is not empty and $BRANCH is not in it" "bash scripts/pr-slot.sh ready" ;;
          *) refuse "$RC" "$(st '"holder: \(.holder.key // "none"); line: \([.line[].branch] | join(", "))"')" "$(watch_cmd)" ;;
        esac
      fi
      [ -n "$POS" ] || do_queue
      [ -n "$POS" ] && [ "$CMD" = ready ] && [ -n "$E_HEAD" ] && echo "ALREADY_QUEUED position=$POS"
      do_render >&2 || true
      echo "watch: $(watch_cmd)"; exit 0
    fi
    FIXW=''; [ "$FIX" = 1 ] && FIXW=' fix'
    # A base merge while waiting moved the head but not the change (same_change
    # above): the claim names the queued head, which the replay requires.
    QW=''; [ -n "$E_HEAD" ] && [ "$E_HEAD" != "$HEADSHA" ] && QW=" queued=$E_HEAD"
    post "CLAIM $BRANCH head=$HEADSHA$QW$FIXW by $BY ($HUMAN)"
    load_state
    if holder_is_me "$BRANCH"; then
      echo "CLAIMED"; do_render >&2 || true
      echo "next: gh pr create --base ${PRSLOT_CONF_REF#origin/} …   then post the saved verdict block(s); release after the deploy is green"
      exit 0
    fi
    # Lost to a branch of the SAME NAME owned by another login: the key matches
    # and the slot is still not ours (#752). The line is closed to this name
    # while it holds, so this is a refusal, not a LOST_RACE_QUEUED.
    holder_other "$BRANCH" && refuse SLOT_HELD "a $BRANCH owned by $(st '.holder.login') claimed the slot first, not this one ($LOGIN): the same branch name on two machines is two branches" "$(watch_cmd)"
    WHY=$(st --arg b "$BRANCH" '[.ignored[] | select(.line | startswith("CLAIM " + $b + " "))][-1].reason // "another claim landed first"')
    POS=$(pos_of "$BRANCH"); E_HEAD=$(st --arg b "$BRANCH" '[.line[] | select(.branch == $b) | .head][0] // empty')
    [ -n "$POS" ] || do_queue >/dev/null
    POS=$(pos_of "$BRANCH")
    echo "LOST_RACE_QUEUED position=$POS ($WHY)"; do_render >&2 || true
    echo "watch: $(watch_cmd)"; exit 0 ;;

  release)
    need_shared; cur_branch; load_state; whoami_gh
    [ "$(st '.holder.key // empty')" = "$BRANCH" ] || refuse NOT_HOLDER "$BRANCH does not hold the slot (holder: $(st '.holder.key // "none"'))" "bash scripts/pr-slot.sh status"
    [ "$(st '.holder.login')" = "$LOGIN" ] || refuse NOT_HOLDER "the slot was claimed by $(st .holder.login), not $LOGIN; another login frees it only with an OVERRIDE free <reason> comment" "bash scripts/pr-slot.sh status"
    identity
    PRW=''; [ -n "$PRNUM" ] && PRW=" #$PRNUM"
    if [ "$CIRED" = 1 ]; then LINE="RELEASE $BRANCH$PRW ci=red ($HUMAN)"
    else
      case $UAT in green|red|none) ;; *) die_usage "release needs --uat green|red|none, or --ci-red" ;; esac
      LINE="RELEASE $BRANCH$PRW${MERGE:+ merge=$MERGE} uat=$UAT${RUN:+ run=$RUN} ($HUMAN)"
    fi
    post "$LINE"; load_state
    [ "$(st '.holder.key // empty')" != "$BRANCH" ] || refuse GH_ERROR "posted the RELEASE but the replay still shows $BRANCH holding: $(st '.ignored[-1].reason')" "bash scripts/pr-slot.sh status" 3
    echo RELEASED; do_render >&2 || true
    [ "$CIRED" = 1 ] && echo "next: fix the CI failure, re-review, then bash scripts/pr-slot.sh ready (back of the line)"
    exit 0 ;;

  leave)
    need_shared; cur_branch; load_state; whoami_gh; identity
    [ -n "$(pos_of "$BRANCH")" ] || refuse NOT_IN_LINE "$BRANCH is not in the line" "bash scripts/pr-slot.sh status"
    post "LEAVE $BRANCH ($HUMAN)"; load_state
    [ -z "$(pos_of "$BRANCH")" ] || refuse GH_ERROR "posted LEAVE but $BRANCH is still in line: $(st '.ignored[-1].reason')" '' 3
    echo LEFT; do_render >&2 || true; exit 0 ;;

  live)
    # 1.5 (#800, Charles decision 2): a live claim is independent of the merge
    # mode. It needs only a ledger issue: the slot issue in mode=slot, or issue=
    # in a mode=off / mode=queue conf. scripts/live-claim.sh is the front door.
    [ "${LIVE_CLAIM_FRONT_DOOR:-}" = 1 ] || echo "pr-slot: 'pr-slot.sh live' is deprecated (#800); use: bash scripts/live-claim.sh $SUB $LABEL …" >&2
    need_ledger; load_state; whoami_gh; identity
    case $LABEL in ''|*[!A-Za-z0-9._/-]*) die_usage "live $SUB needs a label of letters, digits, . _ / -" ;; esac
    case $SUB in
      claim)
        [ "$(st '.holder != null')" = false ] || refuse SLOT_HELD "held by $(st .holder.key)" "$(watch_cmd)"
        [ "$(st .frozen)" = false ] || [ "$FIX" = 1 ] || refuse FROZEN "frozen after uat=red" "bash scripts/pr-slot.sh live claim $LABEL --fix   (a revert or fix only)"
        FIXW=''; [ "$FIX" = 1 ] && FIXW=' fix'
        post "CLAIM live:$LABEL$FIXW by $BY ($HUMAN)"; load_state
        # Two collaborators claiming live:<label> post the IDENTICAL key, so the
        # recorded login decides: the replay admits the earlier comment and
        # ignores the later one, and without this the loser also printed CLAIMED
        # and ran the live operation (#752, the confirmed High).
        holder_is_me "live:$LABEL" || refuse SLOT_HELD "another claim landed first: the slot is held by $(st '.holder.key // "?"') for $(st '.holder.login // "?"'), not for you ($LOGIN)" "$(watch_cmd)"
        echo CLAIMED; do_render >&2 || true ;;
      release)
        case $UAT in green|red|none) ;; *) die_usage "live release needs --uat green|red|none" ;; esac
        [ "$(st '.holder.key // empty')" = "live:$LABEL" ] || refuse NOT_HOLDER "live:$LABEL does not hold the slot (holder: $(st '.holder.key // "none"'))" "bash scripts/pr-slot.sh status"
        # The same pair the branch release has always compared. Not a #752
        # instance — the replay refuses another login's RELEASE either way, and
        # the negative post-check below catches it — but with the claim above now
        # reading the login, this is the one ownership test left that did not, and
        # it saves posting a line the ledger will ignore.
        holder_is_me "live:$LABEL" || refuse NOT_HOLDER "live:$LABEL was claimed by $(st .holder.login), not $LOGIN; another login frees it only with an OVERRIDE free <reason> comment" "bash scripts/pr-slot.sh status"
        post "RELEASE live:$LABEL uat=$UAT${RUN:+ run=$RUN} ($HUMAN)"; load_state
        [ "$(st '.holder.key // empty')" != "live:$LABEL" ] || refuse GH_ERROR "posted but still held: $(st '.ignored[-1].reason')" '' 3
        # A red release freezes the LEDGER. Under a merge queue that does not stop
        # GitHub merging the next PR (decision 3): a human pauses the queue by hand.
        [ "$UAT" = red ] && [ "$PRSLOT_MERGE_MODE" = queue ] && echo "FROZEN for live claims. mode=queue: GitHub keeps merging until a HUMAN pauses the merge queue (patterns/conductor-mesh.md §10 \"A red deploy\"). Tell your human now." >&2
        echo RELEASED; do_render >&2 || true ;;
      *) die_usage "live claim|release <label>" ;;
    esac
    exit 0 ;;

  render) need_shared; load_state; do_render; exit $? ;;
  watch-cmd) need_shared; load_state; watch_cmd; exit 0 ;;

  init)
    case $ISSUE_ARG in ''|0*|*[!0-9]*) die_usage "init needs --issue <number>" ;; esac
    whoami_gh
    ND=$(prslot_fetch "$HOST" "$OWNER" "$REPO" "$ISSUE" 20) || refuse GH_ERROR "could not read issue #$ISSUE's comments" '' 3
    # Initialised means the REPLAY counts a PROTOCOL 1 (a collaborator's, unedited),
    # not that some comment's text says so (codex full round, advisory).
    if printf '%s\n' "$ND" | sed '/^$/d' | prslot_replay | jq -e '.protocol == 1' >/dev/null 2>&1; then
      echo "ALREADY_INITIALISED: issue #$ISSUE has a PROTOCOL 1 line; nothing posted" >&2
    else
      identity
      post "PROTOCOL 1 — PR SLOT cutover by $BY ($HUMAN): from here the slot is taken BEFORE the PR opens (lettuce-codex#699, conductor-mesh §10). Legacy MERGE SLOT lines above no longer count."
    fi
    BODY=$(api "repos/$OWNER/$REPO/issues/$ISSUE" --jq .body 2>/dev/null) || refuse GH_ERROR "could not read the issue body" '' 3
    case $BODY in
      *'<!-- PR-LINE:BEGIN -->'*) ;;
      *) T=$(mktemp -d); printf '%s\n\n<!-- PR-LINE:BEGIN -->\n<!-- PR-LINE:END -->\n' "$BODY" | tr -d '\r' > "$T/b"
         jq -n --rawfile b "$(prslot_npath "$T/b")" '{body: $b, title: "PR SLOT (open → merge → UAT)"}' > "$T/r.json"
         api -X PATCH "repos/$OWNER/$REPO/issues/$ISSUE" --input "$(prslot_npath "$T/r.json")" >/dev/null 2>&1 || { rm -rf "$T"; refuse GH_ERROR "could not add the markers" '' 3; }
         rm -rf "$T" ;;
    esac
    load_state; do_render || true
    echo "next: commit .claude/merge-mode.conf on the default branch with ONE of:  mode=off issue=$ISSUE  (live claims only)  |  mode=queue repo=$OWNER/$REPO version=2 issue=$ISSUE  |  mode=slot repo=$OWNER/$REPO issue=$ISSUE version=2 (deprecated)"
    exit 0 ;;

  doctor)
    ok=0
    chk() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1${3:+ — $3}"; ok=1; fi; }
    chk "gh signed in to $HOST" 'api user --jq .login >/dev/null 2>&1' "gh auth login --hostname $HOST"
    chk "conf mode on $PRSLOT_CONF_REF: $PRSLOT_MODE (merge mode $PRSLOT_MERGE_MODE)" 'case $PRSLOT_MODE in shared|solo|off|queue) true ;; *) false ;; esac' "${PRSLOT_CONF_ERR:-commit .claude/merge-mode.conf}"
    # mode=queue: the base's live ruleset, read with the gate's own query
    # (lib-pr-slot.sh PRSLOT_MQ_JQ). Ready is exactly "1 1 pinned": a merge queue
    # merging one PR at a time, and every required check pinned to GitHub Actions
    # (integration_id 15368), never matched by name alone, and `Review verdict`
    # among them ("noverdict" otherwise; #800 codex cxr-80f0242055606f4afb4a).
    if [ "$PRSLOT_MERGE_MODE" = queue ]; then
      MQB=${PRSLOT_CONF_REF#origin/}
      MQ=$(api "repos/$OWNER/$REPO/rules/branches/$MQB" --jq "${PRSLOT_MQ_JQ:-}" 2>/dev/null) || MQ="unreadable"
      [ -n "${PRSLOT_MQ_JQ:-}" ] || MQ="no query (lib-pr-slot.sh older than 1.3)"
      chk "merge queue on $MQB ready: $MQ" '[ "$MQ" = "1 1 pinned" ]' "a HUMAN fixes the ruleset: one PR at a time (build 1, merge 1) and every required check pinned to GitHub Actions, integration_id 15368, one of them \`Review verdict\` (templates/merge-queue/main-merge-queue.ruleset.json, patterns/conductor-mesh.md §10 step 3b)"
    fi
    if [ "$PRSLOT_MODE" = shared ]; then
      chk "ledger readable (issue #$ISSUE)" 'ND=$(prslot_fetch "$HOST" "$OWNER" "$REPO" "$ISSUE" 20)'
      chk "PROTOCOL 1 counted by the replay" 'printf "%s\n" "${ND:-}" | sed "/^$/d" | prslot_replay | jq -e ".protocol == 1" >/dev/null 2>&1' "bash scripts/pr-slot.sh init --issue $ISSUE"
      chk "table markers in the issue body" 'api "repos/$OWNER/$REPO/issues/$ISSUE" --jq .body 2>/dev/null | grep -q "PR-LINE:BEGIN"' "bash scripts/pr-slot.sh init --issue $ISSUE"
    fi
    chk "git config lettuce.conductor" 'G config --get lettuce.conductor >/dev/null' 'git config lettuce.conductor "<conductor title>"'
    chk "git config lettuce.human" 'G config --get lettuce.human >/dev/null' 'git config lettuce.human <name>'
    B=$(G symbolic-ref -q --short HEAD 2>/dev/null) || B=''
    [ -n "$B" ] && chk "branch $B pushed at its head" '[ "$(G ls-remote origin "refs/heads/$B" 2>/dev/null | cut -f1)" = "$(G rev-parse HEAD)" ]' "git push -u origin $B"
    exit $ok ;;

  *) die_usage "unknown command '$CMD'" ;;
esac
