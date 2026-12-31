#!/usr/bin/env bash
# pr-slot.test.sh (LCX 2.0q, #699) — the PR slot: ledger replay, the gate's slot
# phase, and scripts/pr-slot.sh. Deterministic and offline: a STATEFUL fake gh
# (an issue's comments, its body, the open PRs, the signed-in login) that refuses
# any call it does not model, throwaway git repos, and a stub declaration.sh in a
# COPY of the hooks for the owner override (never the live hooks, #491).
#
# Usage: bash .claude/hooks/tests/pr-slot.test.sh   (exit 0 = all pass)
set -u
HOOKS_DIR="${PRSLOT_HOOKS_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
REPO_ROOT="$(cd "$HOOKS_DIR/../.." && pwd)"
PASS=0; FAIL=0
command -v jq >/dev/null 2>&1 || { echo "FAIL [prslot] this suite needs jq"; echo "prslot tests: 0 passed, 1 failed"; exit 1; }
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
export MSYS2_ARG_CONV_EXCL='*'
native() { cygpath -m "$1" 2>/dev/null || printf '%s' "$1"; }
ok()  { PASS=$((PASS+1)); }
bad() { FAIL=$((FAIL+1)); echo "FAIL [prslot] $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | head -8 | sed 's/^/       | /'; }
check() { if [ "$2" = "$3" ]; then ok; else bad "$1 — want '$3', got '$2'"; fi; }
# PRSLOT_ONLY=G (or S, C, M, or several: GC) runs only those sections after the
# always-on replay cases; for slow local machines. CI runs everything.
want() { [ -z "${PRSLOT_ONLY:-}" ] || case $PRSLOT_ONLY in *"$1"*) return 0 ;; *) return 1 ;; esac; }
# shellcheck source=../lib-pr-slot.sh
. "$HOOKS_DIR/lib-pr-slot.sh"

# ════ 1. replay (pure) ════════════════════════════════════════════════════════
T0=1794873600   # 2026-11-17T00:00:00Z
iso() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || jq -nr --argjson t "$1" '$t | todate'; }
EV=''; _id=0
ev() { # ev <login> <+seconds> <line> [assoc] [edited-by-seconds]
  _id=$((_id + 1))
  EV="$EV$(jq -nc --argjson id "$_id" --arg l "$1" --argjson c "$((T0 + $2))" --argjson e "${5:-0}" --arg line "$3" --arg a "${4:-MEMBER}" \
           '{id: $id, login: $l, assoc: $a, created: ($c | todate), updated: (($c + $e) | todate), line: $line}')"$'\n'
}
S1=1111111111111111111111111111111111111111; S2=2222222222222222222222222222222222222222; S3=3333333333333333333333333333333333333333; S4=4444444444444444444444444444444444444444
rp() { printf '%s' "$EV" | sed '/^$/d' | prslot_replay | jq -r "$1"; }
fresh() { EV=''; _id=0; ev a 0 'PROTOCOL 1'; }

# The portable deadline (stock macOS has no timeout): a 10 s command under a 2 s
# watchdog returns 124 within a few seconds, and a quick command keeps its status.
_t=$SECONDS; prslot_watchdog 2 sleep 10; _rc=$?
check "W1 the watchdog stops a stalled command (124)" "$_rc" "124"
[ $((SECONDS - _t)) -le 6 ] && ok || bad "W2 the watchdog took $((SECONDS - _t)) s for a 2 s deadline"
prslot_watchdog 5 sh -c 'exit 3'; check "W3 the watchdog keeps a quick command's status" "$?" "3"
_t=$SECONDS; _o=$(prslot_watchdog 20 echo hi); check "W4 a quick command under a 20 s watchdog" "$_o" "hi"
[ $((SECONDS - _t)) -le 5 ] && ok || bad "W5 the watchdog's sleep held the command substitution open ($((SECONDS - _t)) s)"

replay_cases() {
EV=''; _id=0; ev a 0 "QUEUE f/a head=$S1 verdict=cxr-1 by C (Charles)"; ev a 5 "CLAIM f/a head=$S1 by C (Charles)"
check "R1 no PROTOCOL 1: nothing counts" "$(rp '"\(.protocol) \(.holder) \(.line | length)"')" "0 null 0"
fresh; ev a 10 "QUEUE f/a head=$S1 verdict=cxr-1 by Lettuce Codex 5.0 (CONDUCTOR) (Charles)"; ev a 20 "CLAIM f/a head=$S1 by Lettuce Codex 5.0 (CONDUCTOR) (Charles)"
check "R2 first in line claims" "$(rp '"\(.holder.key) \(.holder.human) \(.line | length)"')" "f/a Charles 0"
check "R2b conductor title parsed" "$(rp .holder.by)" "Lettuce Codex 5.0 (CONDUCTOR)"
ev b 30 "CLAIM f/b head=$S2 by H (Harry)"
check "R3 a CLAIM while held is ignored" "$(rp '"\(.holder.key)|\(.ignored[-1].reason)"')" "f/a|slot held by f/a"
fresh; ev a 10 "QUEUE f/a head=$S1 verdict=cxr-1 by C (Charles)"; ev b 20 "QUEUE f/b head=$S2 verdict=cxr-2 by H (Harry)"; ev c 25 "QUEUE f/c head=$S3 verdict=cxr-3 by H (Harry)"
ev b 1799 "CLAIM f/b head=$S2 by H (Harry)"
check "R4 entry 2 before its turn (F+1799) is ignored" "$(rp '"\(.holder)|\(.ignored[-1].reason | startswith("not this branch"))"')" "null|true"
ev b 1800 "CLAIM f/b head=$S2 by H (Harry)"
check "R5 entry 2 at F+1800 claims; entry 1 keeps its place" "$(rp '"\(.holder.key) \([.line[].branch] | join(","))"')" "f/b f/a,f/c"
fresh; ev a 10 "QUEUE f/a head=$S1 verdict=v by C (C)"; ev b 20 "QUEUE f/b head=$S2 verdict=v by H (H)"; ev c 25 "QUEUE f/c head=$S3 verdict=v by H (H)"
ev c 3599 "CLAIM f/c head=$S3 by H (H)"; check "R6 entry 3 at F+3599 ignored" "$(rp .holder)" "null"
ev c 3600 "CLAIM f/c head=$S3 by H (H)"; check "R7 entry 3 at F+3600 claims" "$(rp .holder.key)" "f/c"
fresh; ev a 10 "QUEUE f/a head=$S1 verdict=v by C (C)"; ev b 20 "QUEUE f/b head=$S2 verdict=v by H (H)"; ev a 30 "QUEUE f/a head=$S1 verdict=v by C (C)"
check "R8 same-head QUEUE is a no-op" "$(rp '[.line[].branch] | join(",")')" "f/a,f/b"
ev a 40 "QUEUE f/a head=$S4 verdict=v by C (C)"
check "R9 changed-head QUEUE goes to the back" "$(rp '"\([.line[].branch] | join(",")) \(.line[1].head[0:4])"')" "f/b,f/a 4444"
ev b 50 "LEAVE f/a (H)"; check "R10 another login's LEAVE is ignored" "$(rp '"\(.line | length)|\(.ignored[-1].reason)"')" "2|queued by another login; only an OVERRIDE changes it"
ev b 60 "QUEUE f/a head=$S3 verdict=v by H (H)"; check "R11 another login's QUEUE of the branch is ignored" "$(rp '.line[1].head[0:4]')" "4444"
ev a 70 "LEAVE f/a (C)"; check "R12 the owner's LEAVE drops it" "$(rp '[.line[].branch] | join(",")')" "f/b"
fresh; ev a 10 "CLAIM f/a head=$S1 by C (C)"; ev b 20 "RELEASE f/a uat=green (H)"
check "R13 another login's RELEASE is ignored" "$(rp '"\(.holder.key)|\(.ignored[-1].reason | startswith("only the holder"))"')" "f/a|true"
fresh; ev a 10 "CLAIM f/a head=$S1 by C (C)" MEMBER 1
check "R14 an edited comment never counts (+1 s)" "$(rp '"\(.holder)|\(.ignored[-1].reason)"')" "null|edited; post a new line instead"
fresh; ev x 10 "CLAIM f/a head=$S1 by X (X)" NONE
check "R15 a non-collaborator's line never counts" "$(rp '"\(.holder)|\(.ignored[-1].reason)"')" "null|author is not a collaborator"
fresh; ev a 10 "CLAIM f/a head=$S1 by C (C)"; ev a 20 "RELEASE f/a #5 merge=abc uat=RED run=9 (C)"
ev b 30 "CLAIM f/b head=$S2 by H (H)"
check "R16 uat=red freezes; a plain CLAIM is ignored" "$(rp '"\(.frozen) \(.holder)"')" "true null"
ev b 40 "CLAIM f/b head=$S2 fix by H (H)"; check "R17 a fix CLAIM holds while frozen" "$(rp '"\(.holder.key) \(.holder.fix)"')" "f/b true"
ev b 50 "RELEASE f/b uat=green (H)"; check "R18 uat=green unfreezes" "$(rp '"\(.frozen) \(.holder)"')" "false null"
fresh; ev a 10 "CLAIM f/a head=$S1 by fix crew (C)"; ev a 20 "RELEASE f/a uat=red (C)"; ev a 30 "CLAIM f/a head=$S1 by fix crew (C)"
check "R19 a fix word inside the by-title is not a fix flag" "$(rp .holder)" "null"
fresh; ev a 10 "CLAIM f/a head=$S1 by C (C)"; ev a 20 "RELEASE f/a ci=red (C)"
check "R20 ci=red frees without freezing" "$(rp '"\(.holder) \(.frozen) \(.last_release.ci)"')" "null false red"
fresh; ev a 10 "CLAIM f/a head=$S1 by C (C)"; ev a 20 "RELEASE f/a uat=none (C)"
check "R21 uat=none frees" "$(rp .holder)" "null"
ev a 30 "RELEASE f/a (C)"; check "R22 RELEASE of a free slot is ignored" "$(rp .ignored[-1].reason)" "the slot is not held"
fresh; ev a 10 "CLAIM f/a head=$S1 by C (C)"; ev a 20 "RELEASE f/a by C (C)"
check "R23 RELEASE with neither uat= nor ci=red is ignored" "$(rp .holder.key)" "f/a"
fresh; ev a 10 "QUEUE f/a head=$S1 verdict=v by C (C)"; ev b 20 "QUEUE f/b head=$S2 verdict=v by H (H)"
ev h 30 "OVERRIDE next=f/b Charles asked: hotfix"; ev b 40 "CLAIM f/b head=$S2 by H (H)"
check "R24 OVERRIDE next= lets entry 2 claim at once" "$(rp '"\(.holder.key) \(.override_next)"')" "f/b null"
ev h 50 "OVERRIDE free"; check "R25 OVERRIDE without a reason is ignored" "$(rp .holder.key)" "f/b"
ev h 60 "OVERRIDE free stale 2h, both humans agreed"; check "R26 OVERRIDE free frees a stale claim" "$(rp .holder)" "null"
ev h 70 "OVERRIDE drop=f/a gone for the week"; check "R27 OVERRIDE drop= removes an entry" "$(rp '.line | length')" "0"
fresh; ev a 10 "CLAIM f/a head=$S1 by C (C)"; ev a 20 "RELEASE f/a uat=red (C)"; ev h 30 "OVERRIDE unfreeze reverted by hand"
check "R28 OVERRIDE unfreeze" "$(rp .frozen)" "false"
fresh; ev a 10 "CLAIM #857 head=$S1 by C (C)"
check "R29 legacy CLAIM #N after PROTOCOL 1 is ignored" "$(rp '"\(.holder)|\(.ignored[-1].reason | startswith("legacy"))"')" "null|true"
fresh; ev a 10 "CLAIM live:aws-sg-revoke by C (C)"; ev b 20 "QUEUE f/b head=$S2 verdict=v by H (H)"; ev b 30 "CLAIM f/b head=$S2 by H (H)"
check "R30 a live: claim holds the slot" "$(rp '"\(.holder.key) \(.holder.kind)"')" "live:aws-sg-revoke live"
ev a 40 "RELEASE live:aws-sg-revoke uat=green (C)"; check "R31 live release frees it" "$(rp .holder)" "null"
fresh; ev a 10 "CLAIM f/a head=$S1 by C (C)"; ev a 20 'PROTOCOL 1'
check "R32 a later PROTOCOL 1 resets the state" "$(rp .holder)" "null"
fresh; ev a 10 "QUEUE f/a head=$S1 verdict=v by C (C)"; ev b 20 "QUEUE f/b head=$S2 verdict=v by H (H)"
ev z 30 "CLAIM f/z head=$S3 by Z (Z)"; check "R33 a branch not in a non-empty line cannot claim" "$(rp .ignored[-1].reason)" "not in line; QUEUE first"
ev a 100 "CLAIM f/a head=$S1 by C (C)"; ev a 5000 "RELEASE f/a uat=green (C)"
ev b 5000 "CLAIM f/b head=$S2 by H (H)"
check "R34 F resets at a release: entry 1 claims at once" "$(rp .holder.key)" "f/b"
fresh; ev a 10 "QUEUE f/a head=1234 verdict=v by C (C)"; check "R35 a short head is refused" "$(rp .ignored[-1].reason)" "QUEUE needs head=<40-hex sha>"
ev a 20 "QUEUE f/a head=$S1 by C (C)"; check "R36 QUEUE needs a verdict" "$(rp .ignored[-1].reason)" "QUEUE needs verdict=<run id|none-owed>"
ev a 30 "QUEUE -x head=$S1 verdict=v by C (C)"; check "R37 a dash branch is refused" "$(rp .ignored[-1].reason)" "QUEUE needs a branch name"
fresh; EV="$EV$(jq -nc --argjson t "$T0" 'range(1; 251) | {id: (1000 + .), login: "a", assoc: "MEMBER", created: (($t + . * 2) | todate), updated: (($t + . * 2) | todate), line: "SLOT FREE note \(.)"}')"$'\n'
ev a 600 "CLAIM f/a head=$S1 by C (C)"
check "R38 250 non-ledger comments before a claim" "$(rp .holder.key)" "f/a"
fresh; ev a 10 "CLAIM f/a head=$S1 by C (C)"
check "R39 table eligible_at only when free" "$(rp '.holder != null')" "true"
fresh; ev a 10 "QUEUE f/a head=$S1 verdict=v by C (C)"; ev a 20 "CLAIM f/a head=$S4 by C (C)"
check "R40 a CLAIM for a different head than the queued one is ignored" "$(rp '"\(.holder)|\(.ignored[-1].reason | startswith("the CLAIM head is not the queued head"))"')" "null|true"
ev a 30 "CLAIM f/a head=$S4 queued=$S1 by C (C)"
check "R41 a CLAIM naming the queued head (same change after a base merge) holds" "$(rp '"\(.holder.key) \(.holder.head[0:4])"')" "f/a 4444"
fresh; ev a 10 "QUEUE f/a head=$S1 verdict=v by C (C)"; ev a 20 "CLAIM f/a head=$S4 queued=$S2 by C (C)"
check "R42 queued= naming some other head does not count" "$(rp .holder)" "null"
fresh; ev a 10 "QUEUE f/a head=$S1 verdict=v by C (C)"; ev b 15 "QUEUE f/b head=$S3 verdict=v by H (H)"; ev a 20 "CLAIM f/a head=$S4 queued=$S1 by C (C)"
check "R43 the holder keeps ITS queued head (read before it leaves the line)" "$(rp '.holder.queued[0:4]')" "1111"
}
replay_cases


# ════ fake gh (stateful) ═════════════════════════════════════════════════════
GHS="$(native "$TMP")/ghs"; mkdir -p "$TMP/shim" "$GHS"
cat > "$TMP/shim/gh" <<'SHIM'
#!/bin/bash
# fake gh: the slot issue's comments (comments.json), body, title, open PRs, login.
S=${GHS:?}; echo "$*" >> "$S/calls"
[ "${GH_FAIL:-0}" = 1 ] && { echo "HTTP 502" >&2; exit 1; }
[ "${GH_STALL:-0}" = 1 ] && exec sleep 40
[ "$1" = alias ] && [ "$2" = list ] && exit 1
[ "$1" = api ] || { echo "fake gh: unmodelled call: $*" >&2; exit 1; }
shift; M=GET; J=''; P=''; IN=''; B=''
while [ $# -gt 0 ]; do
  case $1 in
    --hostname) [ "$2" = github.com ] || { echo "fake gh: host $2" >&2; exit 1; }; shift ;;
    --paginate) ;;
    -X|--method) M=$2; shift ;;
    --jq|-q) J=$2; shift ;;
    --input) IN=$2; shift ;;
    -f) case $2 in body=*) B=${2#body=} ;; *) echo "fake gh: field $2" >&2; exit 1 ;; esac; shift ;;
    -*) echo "fake gh: flag $1" >&2; exit 1 ;;
    *) P=$1 ;;
  esac; shift
done
out() { if [ -n "$J" ]; then jq -rc "$J"; else cat; fi; }
case "$M $P" in
  'GET user') printf '{"login":"%s"}' "${GH_LOGIN:-charles}" | out ;;
  "GET repos/acme/widget/issues/7/comments?per_page=100")
    [ "${GH_BADJSON:-0}" = 1 ] && { echo 'not json'; exit 0; }
    out < "$S/comments.json" ;;
  'POST repos/acme/widget/issues/7/comments')
    # GH_RACE: harry's line lands between our read and our post. GH_RACE_LINE
    # overrides what he posts, so the race can be run on the SAME key we are
    # claiming (#752) and not only on a different branch.
    if [ "${GH_RACE:-0}" = 1 ] && printf '%s' "$B" | grep -q '^CLAIM ' && [ ! -f "$S/raced" ]; then
      touch "$S/raced"
      jq --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg r "${GH_RACE_LINE:-CLAIM f/race head=9999999999999999999999999999999999999999 by H (Harry)}" '. + [{id: (length + 1), user: {login: "harry"}, author_association: "MEMBER", created_at: $t, updated_at: $t, body: $r}]' "$S/comments.json" > "$S/c" && mv "$S/c" "$S/comments.json"
    fi
    jq --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg b "$B" --arg l "${GH_LOGIN:-charles}" '. + [{id: (length + 1), user: {login: $l}, author_association: "MEMBER", created_at: $t, updated_at: $t, body: $b}]' "$S/comments.json" > "$S/c" && mv "$S/c" "$S/comments.json"
    echo '{}' ;;
  'GET repos/acme/widget/issues/7') jq -n --rawfile b "$S/body" '{body: $b}' | out ;;
  'PATCH repos/acme/widget/issues/7')
    [ "${GH_NOPATCH:-0}" = 1 ] && exit 1
    jq -r .body "$IN" > "$S/body"; jq -r '.title // empty' "$IN" >> "$S/titles"; echo '{}' ;;
  "GET repos/acme/widget/pulls?state=open&per_page=100") out < "$S/prs.json" ;;
  GET\ repos/acme/widget/pulls\?state=open\&head=*) out < "$S/prs.json" ;;
  'GET repos/acme/widget/rules/branches/main') [ -f "$S/rules.json" ] || { echo "HTTP 404" >&2; exit 1; }; out < "$S/rules.json" ;;
  *) echo "fake gh: unmodelled api: $M $P" >&2; exit 1 ;;
esac
SHIM
chmod +x "$TMP/shim/gh"; export PATH="$TMP/shim:$PATH" GHS
if [ "$(command -v gh)" != "$TMP/shim/gh" ]; then echo "FAIL [prslot] the fake gh does not resolve first"; echo "prslot tests: $PASS passed, $((FAIL+1)) failed"; exit 1; fi
export HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/xdg" LETTUCE_STATE_DIR="$TMP/state"; mkdir -p "$HOME"
unset CLAUDE_CODE_SESSION_ID GH_REPO GH_HOST
ledger() { # ledger <line>… — reset the issue: PROTOCOL 1 (10 min ago) then these lines, by charles
  local t i=0 l
  printf '[]' > "$GHS/comments.json"; printf 'PR SLOT\n\n<!-- PR-LINE:BEGIN -->\n<!-- PR-LINE:END -->\n' > "$GHS/body"; printf '[]' > "$GHS/prs.json"; : > "$GHS/calls"; rm -f "$GHS/raced"
  for l in 'PROTOCOL 1' "$@"; do
    i=$((i + 1)); t=$(jq -nr --argjson s "$(( $(date -u +%s) - 600 + i ))" '$s | todate')
    jq --arg t "$t" --arg b "$l" '. + [{id: (length + 1), user: {login: (if ($b | test("\\(Harry\\)$")) then "harry" else "charles" end)}, author_association: "MEMBER", created_at: $t, updated_at: $t, body: $b}]' "$GHS/comments.json" > "$GHS/c" && mv "$GHS/c" "$GHS/comments.json"
  done
}
gc() { git -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
# repo [conf] — main (router, conf) + branch feat changing src/app.js; origin
# url github.com/acme/widget; R, BASE, HEAD1.
repo() {
  R="$TMP/r$RANDOM$RANDOM"; mkdir -p "$R/.claude/hooks"; cd "$R" || exit 1
  git init -q -b main; git config core.autocrlf false
  cp "$HOOKS_DIR/route-from-diff.sh" "$HOOKS_DIR/route-table.tsv" .claude/hooks/
  mkdir -p src docs; printf 'base\n' > src/app.js; printf 'doc\n' > docs/a.md
  [ -n "${1:-}" ] && printf '%s\n' "$1" > ".claude/${CONF_NAME:-pr-slot.conf}"
  [ -n "${2:-}" ] && printf '%s\n' "$2" > .claude/pr-slot.conf
  git add -A; gc commit -qm base; BASE=$(git rev-parse HEAD)
  git remote add origin https://github.com/acme/widget.git
  git update-ref refs/remotes/origin/main "$BASE"
  git checkout -qb feat; printf 'base\nfeature\n' > src/app.js; git add -A; gc commit -qm feat
  HEAD1=$(git rev-parse HEAD); mkdir -p .git/lettuce
  cd "$TMP" || exit 1
}
save() { # save <sha> <run> — a clean full-round 1.9 block
  printf '<!-- CODEX-VERDICT v1\nroute: STANDARD FEATURE\ncodex: true\ncritical: 0\nhigh: 0\nverifiers: 0\neffort: high\nsecurity_review: none\nexecutor: codex-review.js 1.9\nrun: %s\nmode: full\nreviewed-from: %s\nfull-run: %s\nresolves: 0\nfindings-digest: d1d1d1d1d1d1d1d1d1d1\ntargetSHA: %s\nverdict: PASS\n-->\n' "$2" "$1" "$2" "$1" > "$R/.git/lettuce/codex-verdict-$1-$2.txt"
}
HOOK="$HOOKS_DIR/pr-create-gate.sh"
hook() { # hook <want-exit> <command> <ere|-> <label> [hook path]
  local err got
  err=$(jq -nc --arg c "$2" --arg d "$(native "$R")" '{session_id:"7c7c7c7c-0000-0000-0000-000000000001",cwd:$d,tool_name:"Bash",tool_input:{command:$c}}' \
        | bash "${5:-$HOOK}" 2>&1 >/dev/null); got=$?
  if [ "$got" -eq "$1" ] && { [ "$3" = - ] || printf '%s' "$err" | grep -Eq -- "$3"; }; then ok
  else bad "$4 — want exit $1${3:+ + /$3/}, got $got" "$err"; fi
}
SHARED='mode=shared repo=acme/widget issue=7 version=1'
# prj <number> <head owner> <head ref> <head repo|null> <base ref> <default branch|null>
# — one open PR as the pulls API lists it (the fields the gate reads, #939).
prj() {
  jq -nc --argjson n "$1" --arg o "$2" --arg h "$3" --arg r "$4" --arg b "$5" --arg d "$6" \
    '{number: $n, head: {label: ($o + ":" + $h), ref: $h, repo: (if $r == "null" then null else {full_name: $r} end)},
      base: {ref: $b, repo: {full_name: "acme/widget", default_branch: (if $d == "null" then null else $d end)}}, user: {type: "User"}}'
}

# ════ 1b. THE SAME CHANGE across a base merge (#766; git only) ═══════════════
# shift_build <resolution> — on $R (from repo): SA is the reviewed head, SH is SA
# merged with a main that moved the way the record files move. main inserts two
# lines ABOVE the reviewed code hunk (a clean shift) and appends to the record
# file the branch also appended to, at the same spot. That is a real conflict,
# resolved by hand: the liquid-referrals RPT-6 shape (their #179). The resolution
# is <resolution>:
#   main-first / own-first  keep both blocks, main's or the branch's first
#   inside                  the branch's block INSIDE main's (a move)
#   edited                  main-first, one reviewed line edited (same length)
#   moved                   main-first, and the reviewed code line moved down one
#   chmod                   main-first, and the code file made executable
shift_build() {
  cd "$R" || exit 1
  git checkout -q main; mkdir -p docs/orchestration
  printf 'x1\nx\nx\nx\nx5\n' > src/app.js; printf '# D\n\nrow0\n' > docs/orchestration/DECISIONS.md
  printf 'ign0\n' > docs/ignore.txt
  git add src docs; gc commit -qm base2; git update-ref refs/remotes/origin/main HEAD
  git checkout -q -B feat main
  printf 'x1\nx\nX\nx\nx5\n' > src/app.js; printf 'rowF1\nrowF2\n' >> docs/orchestration/DECISIONS.md
  printf 'ign1\n' >> docs/ignore.txt
  git add src docs; gc commit -qm reviewed; SA=$(git rev-parse HEAD)
  git checkout -q main
  printf 'h1\nh2\nx1\nx\nx\nx\nx5\n' > src/app.js; printf 'rowM1\nrowM2\n' >> docs/orchestration/DECISIONS.md
  printf 'readme\n' > docs/README.md
  # main made the branch's ignore-file change too (it leaves the own diff).
  printf 'ign1\n' >> docs/ignore.txt
  git add src docs; gc commit -qm main-moves; git update-ref refs/remotes/origin/main HEAD; SB=$(git rev-parse HEAD)
  git checkout -q feat; gc merge -q --no-edit main >/dev/null 2>&1
  case $1 in
    own-first) printf '# D\n\nrow0\nrowF1\nrowF2\nrowM1\nrowM2\n' ;;
    inside)    printf '# D\n\nrow0\nrowM1\nrowF1\nrowF2\nrowM2\n' ;;
    edited)    printf '# D\n\nrow0\nrowM1\nrowM2\nrowF1\nrowFX\n' ;;
    *)         printf '# D\n\nrow0\nrowM1\nrowM2\nrowF1\nrowF2\n' ;;
  esac > docs/orchestration/DECISIONS.md
  [ "$1" = moved ] && printf 'h1\nh2\nx1\nx\nx\nX\nx5\n' > src/app.js
  git add src docs; [ "$1" = chmod ] && git update-index --chmod=+x src/app.js
  gc commit -q --no-edit; SH=$(git rev-parse HEAD)
  cd "$TMP" || exit 1
}
# sc <a> <b> — prslot_same_change's answer for the fixture, as its exit status.
sc() { prslot_same_change "$(native "$R")" refs/remotes/origin/main "$1" "$2"; echo $?; }
if want S; then
repo; shift_build main-first
# The fixture must BE the bug, or the cases below prove nothing: the merge
# conflicted, it is a 2-parent merge of main, and the old byte rule refuses it.
git -C "$(native "$R")" merge-tree --write-tree "$SA" "$SB" >/dev/null 2>&1; check "S0 fixture: the base merge conflicts (a hand resolution, like RPT-6)" "$?" "1"
[ "$(git -C "$(native "$R")" rev-parse "$SH^2")" = "$SB" ] && ok || bad "S0b fixture: the head is not a merge of main"
_mo=$(git -C "$(native "$R")" merge-base "$SB" "$SA")
[ "$(git -C "$(native "$R")" diff -U3 --no-renames "$_mo" "$SA")" != "$(git -C "$(native "$R")" diff -U3 --no-renames "$SB" "$SH")" ] && ok || bad "S0c fixture: the raw diffs are equal, so the 1.0 byte rule would carry it and the case tests nothing"
check "S1 the reviewed change merged with main, main's block first: the same change" "$(sc "$SA" "$SH")" "0"
check "S1b the same commit is the same change" "$(sc "$SA" "$SA")" "0"
repo; shift_build own-first; check "S2 the branch's block first: the same change" "$(sc "$SA" "$SH")" "0"
repo; shift_build inside;   check "S3 the branch's block INSIDE main's is a move: different" "$(sc "$SA" "$SH")" "1"
repo; shift_build edited;   check "S4 a reviewed line edited in the resolution: different" "$(sc "$SA" "$SH")" "1"
repo; shift_build moved;    check "S5 a reviewed code line moved one line down: different" "$(sc "$SA" "$SH")" "1"
repo; shift_build chmod;    check "S6 the code file's mode changed after the review: different" "$(sc "$SA" "$SH")" "1"
repo; shift_build main-first
cd "$R" && printf 'h1\nh2\nx1\nx\nY\nx\nx5\n' > src/app.js && gc commit -qam real && SH2=$(git rev-parse HEAD) && cd "$TMP"
check "S7 a real code change after the base merge: different" "$(sc "$SA" "$SH2")" "1"
cd "$R" && printf 'new\n' > src/new.js && git add src && gc commit -qm add && SH3=$(git rev-parse HEAD) && cd "$TMP"
check "S8 a file added after the base merge: different" "$(sc "$SH" "$SH3")" "1"
check "S9 an empty own change never carries" "$(sc "$SB" "$SH")" "1"
check "S10 a head that does not resolve" "$(sc "$SA" 0123456789012345678901234567890123456789)" "1"
# S11–S13 (codex cxr-4058d7d3, a verified High): a NUL byte in an own diff. An
# AWK may cut a line at a NUL, so B\0safe and B\0evil could read alike; a path
# whose own diff holds a NUL carries only as the same blob and mode.
repo; cd "$R" || exit 1
git checkout -q main && printf 'A\000base\n' > bin.dat && git add bin.dat && gc commit -qm bin && git update-ref refs/remotes/origin/main HEAD
git checkout -q -B nulA main && printf 'B\000safe\n' > bin.dat && gc commit -qam safe && NA=$(git rev-parse HEAD)
git checkout -q -B nulB main && printf 'B\000evil\n' > bin.dat && gc commit -qam evil && NB=$(git rev-parse HEAD)
# the reviewed binary unchanged, main moved elsewhere and was merged in: the same change
git checkout -q main && printf 'more\n' >> docs/a.md && gc commit -qam main2 && git update-ref refs/remotes/origin/main HEAD
git checkout -q nulA && gc merge -q --no-edit main >/dev/null 2>&1 && NM=$(git rev-parse HEAD); cd "$TMP"
check "S11 a binary changed AFTER its NUL is a different change" "$(sc "$NA" "$NB")" "1"
check "S12 the reviewed binary, unchanged across a base merge, is the same change" "$(sc "$NA" "$NM")" "0"
# The check itself, called directly: gawk compares strings with NULs in them, so
# S11 alone cannot tell the check from a binary-safe awk.
_t=$(mktemp -d); _m=$(git -C "$(native "$R")" merge-base refs/remotes/origin/main "$NA")
prslot__own "$(native "$R")" "$_m" "$NA" > "$_t/o"; prslot__own "$(native "$R")" "$_m" "$NB" > "$_t/n"
( prslot__nul_ok "$(native "$R")" "$_m" "$NA" "$_m" "$NB" "$(native "$_t")" "0:bin.dat" "0:bin.dat" ); check "S13 prslot__nul_ok refuses a NUL path whose blob differs" "$?" "1"
( prslot__nul_ok "$(native "$R")" "$_m" "$NA" "$_m" "$NA" "$(native "$_t")" "0:bin.dat" "0:bin.dat" ); check "S13b prslot__nul_ok passes the same blob" "$?" "0"
rm -rf "$_t"
# Mutant: the blob comparison off. S13 must notice.
_lib=$(cat "$HOOKS_DIR/lib-pr-slot.sh"); _anc='      [ "$ea" = "$eb" ] || return 1'
if [ "${_lib/"$_anc"/}" != "$_lib" ]; then
  _t=$(mktemp -d); printf '%s\n' "${_lib/"$_anc"/      :}" > "$_t/lib.sh"
  prslot__own "$(native "$R")" "$_m" "$NA" > "$_t/o"; prslot__own "$(native "$R")" "$_m" "$NB" > "$_t/n"
  ( . "$_t/lib.sh"; prslot__nul_ok "$(native "$R")" "$_m" "$NA" "$_m" "$NB" "$(native "$_t")" "0:bin.dat" "0:bin.dat" ) && ok || bad "MUTANT SURVIVED (lib): a NUL path's blob is not compared"
  rm -rf "$_t"
else bad "NUL mutant anchor missing"; fi
fi
# ════ 2. the gate's slot phase ═══════════════════════════════════════════════
if want G; then
repo "$SHARED"; save "$HEAD1" cxr-aaaaaaaa11
ledger "CLAIM feat head=$HEAD1 by C (Charles)"
hook 0 'gh pr create --fill' 'PR slot held by this branch' "G1 holder with a verdict opens"
ledger
hook 2 'gh pr create --fill' 'does not hold the slot \(holder: none; line: empty\)' "G2 a free slot is not a claim"
ledger "CLAIM other head=$S1 by H (Harry)"
hook 2 'gh pr create --fill' "does not hold the slot \(holder: other;" "G3 held by another branch"
ledger "QUEUE feat head=$HEAD1 verdict=cxr-aaaaaaaa11 by C (Charles)"
hook 2 'gh pr create --fill' "does not hold the slot \(holder: none; line: feat\)" "G4 queued is not holding"
ledger "CLAIM live:db-migrate by C (Charles)"
hook 2 'gh pr create --fill' "does not hold the slot \(holder: live:db-migrate;" "G5 a live: holder refuses every PR"
ledger "CLAIM feat head=$HEAD1 by C (Charles)"; printf '[{"number":12,"head":{"label":"acme:other"},"user":{"type":"User"}}]' > "$GHS/prs.json"
hook 2 'gh pr create --fill' 'PR #12 \(acme:other\) is already open' "G6 another open PR refuses"
printf '[{"number":13,"head":{"label":"acme:dependabot/x"},"user":{"type":"Bot"}}]' > "$GHS/prs.json"
hook 0 'gh pr create --fill' - "G7 a bot PR does not count"
printf '[{"number":14,"head":{"label":"ACME:feat"},"user":{"type":"User"}}]' > "$GHS/prs.json"
hook 2 'gh pr create --fill' 'PR #14 \(ACME:feat\) is already open' "G7b this branch's own open PR refuses a second one"
# 1.10 (#939): A PROMOTION DOES NOT BLOCK THE BRANCH IT PROMOTES. An open PR whose
# head is the new PR's BASE branch (same repository) and whose base is the
# repository's default branch does not count as "the one open PR": its head is the
# base itself. Everything else about it must hold, or it counts like any other.
cd "$R" && git update-ref refs/remotes/origin/pg "$BASE" && cd "$TMP"
printf '[%s]' "$(prj 20 acme pg acme/widget main main)" > "$GHS/prs.json"
hook 2 'gh pr create --fill' 'PR #20 \(acme:pg\) is already open' "G7f1 (#939) an open promotion still blocks a PR into the default branch"
hook 2 'gh pr create --base main --fill' 'PR #20 \(acme:pg\) is already open' "G7f2 (#939) ... and with the default base named"
hook 0 'gh pr create --base pg --fill' 'PR #20 \(acme:pg into main\) is open and does not count' "G7f3 (#939) an open promotion (pg into main) does not block a PR into pg"
printf '[%s]' "$(prj 21 evil pg evil/widget main main)" > "$GHS/prs.json"
hook 2 'gh pr create --base pg --fill' 'PR #21 \(evil:pg\) is already open' "G7f4 (#939) a fork's branch of the same name is not the promotion"
printf '[%s]' "$(prj 22 acme pg null main main)" > "$GHS/prs.json"
hook 2 'gh pr create --base pg --fill' 'PR #22 ' "G7f5 (#939) a head whose repository cannot be read counts"
printf '[%s]' "$(prj 23 acme pg acme/widget release main)" > "$GHS/prs.json"
hook 2 'gh pr create --base pg --fill' 'PR #23 ' "G7f6 (#939) a PR from the base branch into a NON-default branch counts"
printf '[%s]' "$(prj 24 acme other acme/widget main main)" > "$GHS/prs.json"
hook 2 'gh pr create --base pg --fill' 'PR #24 ' "G7f7 (#939) a PR into the default branch from ANOTHER branch counts"
printf '[%s]' "$(prj 25 acme pg acme/widget main null)" > "$GHS/prs.json"
hook 2 'gh pr create --base pg --fill' 'PR #25 ' "G7f8 (#939) an unknown default branch exempts nothing"
printf '[%s,%s]' "$(prj 20 acme pg acme/widget main main)" "$(prj 27 acme other acme/widget pg main)" > "$GHS/prs.json"
hook 2 'gh pr create --base pg --fill' 'PR #27 \(acme:other\) is already open' "G7f9 (#939) a second feature PR into pg still refuses beside the promotion"
printf '[{"number":28,"head":{"label":"acme:pg"},"user":{"type":"User"}}]' > "$GHS/prs.json"
hook 2 'gh pr create --base pg --fill' 'PR #28 ' "G7f10 (#939) a PR entry with no base or repository fields counts"
printf '[%s]' "$(prj 29 acme pg acme/widget main main)" > "$GHS/prs.json"
hook 2 'gh pr create --head pg --base main --fill' - "G7f11 (#939) the promotion's own second PR is not exempt"
printf '[]' > "$GHS/prs.json"
# The ledger changes in the same command as the PR open (codex full round High).
for c in 'bash scripts/pr-slot.sh claim && gh pr create --fill' 'gh issue comment 7 --body "OVERRIDE free x"; gh pr create' \
         'gh api repos/acme/widget/issues/7/comments -f body=CLAIM && gh pr create' "bash scripts/pr-sl''ot.sh release --ci-red; gh pr create" \
         'gh issue edit 7 --body x && gh pr create'; do
  hook 2 "$c" 'must be the only command on its line|changes the PR SLOT ledger' "G7c ledger change + PR open in one command: $c"
done
# Any other command on the line (fix-only check 1: the denylist cannot be complete).
for c in 'curl -s -X POST -d @c.json https://api.github.com/repos/acme/widget/issues/7/comments; gh pr create' \
         'X=pr-sl; bash scripts/${X}ot.sh release --ci-red; gh pr create' 'git status && gh pr create --fill' \
         'gh pr create --title "$(git log -1 --format=%s)"' 'gh pr create --fill; gh pr create --head other' \
         'gh pr create --fill | tee /dev/null'; do
  hook 2 "$c" 'must be the only command on its line|changes the PR SLOT ledger' "G7d one command only in a shared project: $c"
done
hook 0 'FOO=1 timeout 60 gh pr create --title "slot" --body-file b.md' 'PR slot held' "G7e wrappers and quoted literals are still one command"
# HEAD_MOVED: the claim names a different change.
cd "$R" && printf 'base\nfeature\nmore\n' > src/app.js && gc commit -qam more && HEAD2=$(git rev-parse HEAD) && cd "$TMP"
save "$HEAD2" cxr-aaaaaaaa22; ledger "CLAIM feat head=$HEAD1 by C (Charles)"
hook 2 'gh pr create --fill' 'BLOCKED \[HEAD_MOVED\]' "G8 claim head is a different change"
# Same change after the base moved: carries.
repo "$SHARED"; cd "$R" && git checkout -q main && printf 'x\n' > docs/b.md && git add -A && gc commit -qm b2 && git update-ref refs/remotes/origin/main HEAD \
  && git checkout -q feat && gc merge -q --no-edit main && HEAD3=$(git rev-parse HEAD) && cd "$TMP"
save "$HEAD3" cxr-aaaaaaaa33; ledger "CLAIM feat head=$HEAD1 by C (Charles)"
hook 0 'gh pr create --fill' 'PR slot held' "G9 claim head = same change after a base merge"
# A forged queued= (the CLAIM names the queued head, but its head is a different
# change): the replay accepts the line, the gate refuses (fix-only check 2).
repo "$SHARED"; cd "$R" && QH=$HEAD1 && printf 'base\nfeature\nother change\n' > src/app.js && gc commit -qam other && NH=$(git rev-parse HEAD) && save "$NH" cxr-aaaaaaaa66 && cd "$TMP"
ledger "QUEUE feat head=$QH verdict=cxr-aaaaaaaa11 by C (Charles)" "CLAIM feat head=$NH queued=$QH by C (Charles)"
hook 2 'gh pr create --fill' 'the branch queued with' "G9b a forged queued= cannot carry the spot to a different change"
# A CLAIM at the reviewed head, then the base merge into the record file the
# branch also changed (a HAND-RESOLVED conflict) and a shifted code hunk: the
# liquid-referrals RPT-6 shape. 1.3 (#766) carried it at PR open; the merge gate
# never did (a hand resolution is no pure merge update, and the code file's
# context moved). UC3, conductor ruling 2026-12-11: the opener runs the merge
# gate's rule (lib-verdict-carry.sh vc_carry), so it refuses too, rather than
# open a PR on a review the merge would reject. Re-review the merged head.
repo "$SHARED"; shift_build main-first; save "$SA" cxr-aaaaaaaa77; ledger "CLAIM feat head=$SA by C (Charles)"
hook 2 'gh pr create --fill' 'no saved CLEAN codex verdict covers|HEAD_MOVED' "G9c a hand-resolved base merge (RPT-6) is not carried at PR open, as at merge (UC3)"
save "$SH" cxr-aaaaaaaa7a
hook 2 'gh pr create --fill' 'BLOCKED \[HEAD_MOVED\]' "G9c2 with the merged head reviewed, the CLAIM at the old head is still HEAD_MOVED (re-queue)"
cd "$R" && printf 'h1\nh2\nx1\nx\nY\nx\nx5\n' > src/app.js && gc commit -qam real && save "$(git rev-parse HEAD)" cxr-aaaaaaaa78 && cd "$TMP"
hook 2 'gh pr create --fill' 'BLOCKED \[HEAD_MOVED\]' "G9d a real code change after the base merge is still HEAD_MOVED (#766)"
repo "$SHARED"; shift_build inside; save "$SA" cxr-aaaaaaaa77; save "$SH" cxr-aaaaaaaa79; ledger "CLAIM feat head=$SA by C (Charles)"
hook 2 'gh pr create --fill' 'BLOCKED \[HEAD_MOVED\]' "G9e a reviewed block moved inside main's is still HEAD_MOVED (#766)"
# Docs-only is slot-bound (G1 decision 1).
repo "$SHARED"; cd "$R" && git checkout -q -B docs main && printf 'more doc\n' >> docs/a.md && git add -A && gc commit -qm d && cd "$TMP"
ledger; hook 2 'gh pr create --fill' 'NOT_HOLDER' "G10 a docs-only PR still needs the slot"
ledger "CLAIM docs head=$(cd "$R" && git rev-parse HEAD) by C (Charles)"; hook 0 'gh pr create --fill' 'PR slot held' "G11 docs-only holder opens with no verdict"
# Several targets: every one must hold.
repo "$SHARED"; save "$HEAD1" cxr-aaaaaaaa11; cd "$R" && git branch other && cd "$TMP"
ledger "CLAIM feat head=$HEAD1 by C (Charles)"
hook 2 'gh pr create --head other --fill' "'other' does not hold the slot" "G12 --head naming a non-holder"
hook 2 'gh pr create --fill; gh pr create --head other' 'must be the only command on its line' "G13 two creates on one line"
# Errors refuse.
GH_FAIL=1 hook 2 'gh pr create --fill' 'BLOCKED \[GH_ERROR\]' "G14 a gh error refuses"
GH_BADJSON=1 hook 2 'gh pr create --fill' 'BLOCKED \[GH_ERROR\]' "G15 a malformed page refuses"
_t=$SECONDS; GH_STALL=1 hook 2 'gh pr create --fill' 'gh exit 124' "G16 a stalled gh hits the 20-second deadline"
[ $((SECONDS - _t)) -le 45 ] && ok || bad "G16b the deadline took $((SECONDS - _t)) s (budget 45: 20 s deadline + hook start-up, inside the 60 s hook timeout)"
printf '[]' > "$GHS/comments.json"; hook 2 'gh pr create --fill' 'BLOCKED \[NOT_INITIALISED\]' "G17 no PROTOCOL 1 line"
grep -q 'repos/acme/widget/issues/7/comments' "$GHS/calls" && ! grep -v 'acme/widget' "$GHS/calls" | grep -q 'repos/' && ok || bad "G18 every ledger call names origin's repo"
GH_REPO=evil/other hook 2 'gh pr create --fill' "not this checkout's origin" "G19 GH_REPO elsewhere is refused before the ledger"
# Config modes.
repo 'mode=solo'; save "$HEAD1" cxr-aaaaaaaa11; ledger
hook 0 'gh pr create --fill' 'codex verdict on file' "G20 mode=solo: no slot check"
repo; save "$HEAD1" cxr-aaaaaaaa11
hook 0 'gh pr create --fill' 'no .claude/merge-mode.conf on origin/main: mode=off' "G21 missing conf: mode=off + notice (#800)"
# Git Bash rewrites a/b:c/d arguments as a path list unless MSYS2_ARG_CONV_EXCL says
# not to; the gate must still see a shared conf with conversion ON (lettuce-sim).
repo "$SHARED"; save "$HEAD1" cxr-aaaaaaaa11; ledger
MSYS2_ARG_CONV_EXCL= hook 2 'gh pr create --fill' 'does not hold the slot' "G21b shared conf read with MSYS conversion on"
repo 'mode=shared issue=7'; save "$HEAD1" cxr-aaaaaaaa11
hook 2 'gh pr create --fill' 'needs version=1' "G22 shared without version=1 refuses"
repo 'mode=shared issue=x version=1'; hook 2 'gh pr create --fill' 'needs issue=<number>' "G23 a bad issue number refuses"
repo 'mode=shared issue=7 version=1'; hook 2 'gh pr create --fill' 'needs repo=<owner>/<repo>' "G23b shared without repo= refuses"
repo 'mode=shared repo=Lettuce-Labs/lettuce-codex issue=7 version=1'; hook 2 'gh pr create --fill' 'copied from another project' "G23c a conf copied from another project refuses"
repo 'mode=shared repo=ACME/Widget issue=7 version=1'; save "$HEAD1" cxr-aaaaaaaa11; ledger "CLAIM feat head=$HEAD1 by C (Charles)"; hook 0 'gh pr create --fill' 'PR slot held' "G23d repo= compares case-insensitively"
repo; save "$HEAD1" cxr-aaaaaaaa11; cd "$R" && printf '%s\n' "$SHARED" > .claude/pr-slot.conf && git add -A && gc commit -qm conf-on-branch && save "$(git rev-parse HEAD)" cxr-aaaaaaaa44 && cd "$TMP"
ledger; hook 0 'gh pr create --fill' 'mode=off' "G24 a conf only on the branch does not count"
# ---- THE MERGE MODE (#800 PR C): .claude/merge-mode.conf, mode=off|queue|slot ----
CONF_NAME=merge-mode.conf repo 'mode=off'; save "$HEAD1" cxr-aaaaaaaa11; ledger
hook 0 'gh pr create --fill' 'codex verdict on file' "MM1 merge-mode.conf mode=off: no slot check"
CONF_NAME=merge-mode.conf repo 'mode=queue repo=acme/widget version=2'; save "$HEAD1" cxr-aaaaaaaa11; ledger
hook 0 'gh pr create --fill' 'mode=queue .*gh pr merge <N> --auto' "MM2 mode=queue: no slot, the enqueue command is named"
CONF_NAME=merge-mode.conf repo 'mode=queue repo=acme/widget version=2'
hook 2 'gh pr create --fill' 'no saved CLEAN codex verdict covers' "MM3 mode=queue still needs the saved verdict"
CONF_NAME=merge-mode.conf repo 'mode=queue repo=acme/widget'; save "$HEAD1" cxr-aaaaaaaa11
hook 2 'gh pr create --fill' 'merge-mode.conf: mode=queue needs version=2' "MM4 mode=queue without version=2 refuses, naming the file"
CONF_NAME=merge-mode.conf repo 'mode=queue repo=other/repo version=2'; save "$HEAD1" cxr-aaaaaaaa11
hook 2 'gh pr create --fill' 'copied from another project' "MM5 a queue conf naming another repo refuses"
CONF_NAME=merge-mode.conf repo 'mode=off' "$SHARED"; save "$HEAD1" cxr-aaaaaaaa11; ledger
hook 0 'gh pr create --fill' 'codex verdict on file' "MM6 merge-mode.conf wins over a legacy shared pr-slot.conf"
CONF_NAME=merge-mode.conf repo 'mode=slot repo=acme/widget issue=7 version=2'; save "$HEAD1" cxr-aaaaaaaa11; ledger
hook 2 'gh pr create --fill' 'does not hold the slot' "MM7 mode=slot (deprecated) still enforces the slot"
ledger "CLAIM feat head=$HEAD1 by C (Charles)"; hook 0 'gh pr create --fill' 'mode=slot is DEPRECATED' "MM8 mode=slot holder opens, with the deprecation notice"
CONF_NAME=merge-mode.conf repo 'mode=sideways'; save "$HEAD1" cxr-aaaaaaaa11
hook 2 'gh pr create --fill' 'mode must be off, queue or slot' "MM9 an unknown mode refuses"
CONF_NAME=merge-mode.conf repo 'mode=off issue=x'; save "$HEAD1" cxr-aaaaaaaa11
hook 2 'gh pr create --fill' 'issue= must be a number' "MM10 a bad optional issue= refuses"
repo; save "$HEAD1" cxr-aaaaaaaa11; cd "$R" && printf 'mode=slot repo=acme/widget issue=7 version=2\n' > .claude/merge-mode.conf && git add -A && gc commit -qm conf-on-branch && save "$(git rev-parse HEAD)" cxr-aaaaaaaa45 && cd "$TMP"
ledger; hook 0 'gh pr create --fill' 'mode=off' "MM11 a merge-mode.conf only on the branch does not count"
# 1.10 (#897): A LIB TOO OLD TO READ merge-mode.conf IS NOT mode=off. A pre-1.3
# lib-pr-slot.sh reads only the legacy .claude/pr-slot.conf and never sets
# PRSLOT_MERGE_MODE. Beside a newer gate, a project whose default branch carries
# merge-mode.conf (it may say slot or queue) read as "no conf". The stub below is
# what such a lib does for a repo with no legacy file: mode missing, no merge mode.
OL="$TMP/hooks-oldlib"; rm -rf "$OL"; cp -R "$HOOKS_DIR" "$OL"
printf '%s\n' 'PRSLOT_LIB_VERSION=1.2' 'prslot_conf() { PRSLOT_MODE=${OLDLIB_MODE:-missing}; PRSLOT_ISSUE=""; PRSLOT_CONF_REF=origin/main; PRSLOT_CONF_ERR=""; }' > "$OL/lib-pr-slot.sh"
CONF_NAME=merge-mode.conf repo 'mode=slot repo=acme/widget issue=7 version=2'; save "$HEAD1" cxr-aaaaaaaa11; ledger
hook 2 'gh pr create --fill' 'older than 1\.3 and cannot read' "V1 (#897) an old lib beside a merge-mode.conf refuses and says to vend the lib" "$OL/pr-create-gate.sh"
PRSLOT_MERGE_MODE=off PRSLOT_CONF_FILE=.claude/merge-mode.conf hook 2 'gh pr create --fill' 'BLOCKED \[BAD_CONF\]' "V2 (#897) an exported PRSLOT_MERGE_MODE cannot stand in for the lib's answer" "$OL/pr-create-gate.sh"
CONF_NAME=merge-mode.conf repo 'mode=off'; save "$HEAD1" cxr-aaaaaaaa11
hook 2 'gh pr create --fill' 'BLOCKED \[BAD_CONF\]' "V3 (#897) ... whatever the file says: the old lib cannot read it" "$OL/pr-create-gate.sh"
repo; save "$HEAD1" cxr-aaaaaaaa11
hook 2 'gh pr create --fill' 'older than 1\.3 and cannot read' "V4 (#897) an old lib with no conf at all refuses too (it did before, by dying on an unset variable)" "$OL/pr-create-gate.sh"
repo 'mode=solo'; save "$HEAD1" cxr-aaaaaaaa11
OLDLIB_MODE=solo hook 2 'gh pr create --fill' 'older than 1\.3 and cannot read' "V5 (#897) ... and beside a legacy pr-slot.conf" "$OL/pr-create-gate.sh"
PRSLOT_CONF_FILE=.claude/pr-slot.conf hook 2 'gh pr create --fill' 'BLOCKED \[BAD_CONF\]' "V6 (#897) an exported PRSLOT_CONF_FILE no longer carries an old lib through (it opened the PR before 1.10)" "$OL/pr-create-gate.sh"
rm -rf "$OL"
# The owner override waives the verdict only (G1 decision 3).
HC="$TMP/hooks-copy"; rm -rf "$HC"; cp -R "$HOOKS_DIR" "$HC"
printf '#!/bin/bash\necho declared=yes\necho source=own\n' > "$HC/declaration.sh"
repo "$SHARED"; ledger "CLAIM feat head=$HEAD1 by C (Charles)"
hook 0 'gh pr create --fill' 'OWNER OVERRIDE.*PR slot is still checked' "G25 override + slot: opens" "$HC/pr-create-gate.sh"
ledger; hook 2 'gh pr create --fill' 'BLOCKED \[NOT_HOLDER\]' "G26 override without the slot is refused" "$HC/pr-create-gate.sh"
repo 'mode=solo'; hook 0 'gh pr create --fill' 'OWNER OVERRIDE' "G27 solo: the override still allows (unchanged)" "$HC/pr-create-gate.sh"
repo "$SHARED"; ledger "CLAIM feat head=$HEAD1 by C (Charles)"
hook 2 'gh pr create --head no-such-branch' 'shares a PR slot \(#699\): the override waives the verdict only' "G28 shared: a resolution failure is not overridable" "$HC/pr-create-gate.sh"
# --verdict-only (argv mode used by pr-slot.sh).
repo "$SHARED"; save "$HEAD1" cxr-aaaaaaaa11
_o=$(cd "$R" && bash "$HOOK" --verdict-only --branch feat 2>/dev/null); check "G29 --verdict-only names the run" "$_o" "verdict=cxr-aaaaaaaa11"
cd "$R" && git checkout -q -B docs2 main && printf 'd\n' >> docs/a.md && git add -A && gc commit -qm d && cd "$TMP"
_o=$(cd "$R" && bash "$HOOK" --verdict-only --branch docs2 2>/dev/null); check "G30 --verdict-only on docs-only" "$_o" "verdict=none-owed"
(cd "$R" && git checkout -q feat && printf 'x\n' >> src/app.js && gc commit -qam unrev && bash "$HOOK" --verdict-only --branch feat >/dev/null 2>&1); check "G31 --verdict-only on an unreviewed head exits 1" "$?" "1"
(cd "$R" && bash "$HOOK" --verdict-only --branch '-x' >/dev/null 2>&1); check "G32 --verdict-only refuses a dash branch" "$?" "1"
# 1.10 (#853): an empty back-merge. --verdict-only is the gate's own answer, so
# the slot takes the branch exactly when the gate would open its PR.
repo "$SHARED"; cd "$R" && git checkout -q main && gc commit -q --allow-empty -m promotion && git update-ref refs/remotes/origin/main HEAD \
  && git checkout -q -b bm "$BASE" && gc merge -q --no-ff --no-edit main >/dev/null 2>&1; cd "$TMP"
_o=$(cd "$R" && bash "$HOOK" --verdict-only --branch bm 2>/dev/null); check "G33 (#853) --verdict-only on an empty back-merge" "$_o" "verdict=none-owed"
cd "$R" && git checkout -q main && printf 'hotfix\n' > src/app.js && gc commit -qam hotfix && git update-ref refs/remotes/origin/main "$BASE" \
  && git checkout -q -b bo "$BASE" && gc merge -q -s ours --no-edit main >/dev/null 2>&1; cd "$TMP"
(cd "$R" && bash "$HOOK" --verdict-only --branch bo >/dev/null 2>&1); check "G34 (#853) --verdict-only on an ours-merge that discards a commit exits 1" "$?" "1"

fi
# ════ 2b. the default branch with no origin/HEAD (#898) ══════════════════════
if want D; then
# 1.5 (#898): THE DEFAULT BRANCH WITH NO origin/HEAD. The lib guessed main, then
# master, and with neither read "no conf" (no slot). Now a checkout that has
# origin branches but none of those asks the remote which branch is the default,
# and refuses when it cannot tell or has not fetched it.
# drepo <default> <fetched> — origin is a local bare repo whose HEAD is <default>;
# the checkout has only refs/remotes/origin/<fetched>, carrying the shared conf.
drepo() {
  repo "$SHARED"; BARE="$TMP/dbare$RANDOM$RANDOM.git"; git init -q --bare "$(native "$BARE")"
  cd "$R" || exit 1
  local u; u=$(native "$BARE"); case $u in /*) u="file://$u" ;; *) u="file:///$u" ;; esac
  git config "url.$u.insteadOf" https://github.com/acme/widget.git
  # A branch pushed by NAME: Git Bash rewrites a `main:refs/heads/x` refspec as a path list.
  git branch -f "$1" main; MSYS2_ARG_CONV_EXCL= git push -q origin "$1" 2>/dev/null
  [ -n "$(git --git-dir="$(native "$BARE")" rev-parse -q --verify "refs/heads/$1" 2>/dev/null)" ] || bad "drepo fixture: '$1' did not reach the bare origin"
  git --git-dir="$(native "$BARE")" symbolic-ref HEAD "refs/heads/$1"
  git update-ref -d refs/remotes/origin/main; git update-ref -d "refs/remotes/origin/$1" 2>/dev/null; git update-ref "refs/remotes/origin/$2" "$BASE"
  cd "$TMP" || exit 1
}
# MSYS conversion ON for these, as for every call that reaches the local bare origin
# (crepo, cli): with it off, git hands its own upload-pack the file URL's /C:/ path
# unconverted. A real remote is https and does not care.
dconf() { ( export MSYS2_ARG_CONV_EXCL=; prslot_conf "$(native "$R")"; printf '%s|%s|%s' "$PRSLOT_MODE" "$PRSLOT_CONF_REF" "$PRSLOT_CONF_ERR" ); }
drepo develop develop
check "D1 (#898) no origin/HEAD, default 'develop': the remote names it and its conf is read" "$(dconf)" "shared|origin/develop|"
[ "$(dconf)" = "shared|origin/develop|" ] || bad "D1 detail: what the remote says here" "$(cd "$R" && MSYS2_ARG_CONV_EXCL= git ls-remote --symref origin HEAD 2>&1; echo "rc=$?"; git --git-dir="$(native "$BARE")" symbolic-ref HEAD 2>&1)"
drepo develop other
case $(dconf) in 'bad||'*'develop'*'git fetch origin'*) ok ;; *) bad "D2 (#898) the remote's default is not fetched here: refuse and say to fetch it" "$(dconf)" ;; esac
repo "$SHARED"; git -C "$(native "$R")" update-ref -d refs/remotes/origin/main; git -C "$(native "$R")" update-ref refs/remotes/origin/develop "$BASE"
git -C "$(native "$R")" remote set-url origin "$(native "$TMP/no-such-remote.git")"
case $(dconf) in 'bad||'*'git remote set-head origin'*) ok ;; *) bad "D3 (#898) the remote cannot be asked: refuse (bad), never 'no conf'" "$(dconf)" ;; esac
repo "$SHARED"; git -C "$(native "$R")" update-ref -d refs/remotes/origin/main
case $(dconf) in 'missing||'*) ok ;; *) bad "D4 (#898) a checkout with no origin branch at all is still 'missing' (unchanged)" "$(dconf)" ;; esac
# origin/main present: read as before, and the remote is never asked (a shim logs git's calls).
DG_REAL=$(command -v git); mkdir -p "$TMP/dgit"; export DG_REAL
printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> "$GHS/dgitcalls"\nexec "$DG_REAL" "$@"\n' > "$TMP/dgit/git"; chmod +x "$TMP/dgit/git"
repo "$SHARED"; : > "$GHS/dgitcalls"
check "D5 (#898) origin/main present: read as before" "$(PATH="$TMP/dgit:$PATH" dconf)" "shared|origin/main|"
[ -s "$GHS/dgitcalls" ] && ! grep -q 'ls-remote' "$GHS/dgitcalls" && ok || bad "D5b (#898) the remote was asked although origin/main resolves (or the shim never ran)" "$(cat "$GHS/dgitcalls")"
drepo develop develop; git -C "$(native "$R")" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/develop
check "D6 (#898) origin/HEAD set: it wins, as before" "$(dconf)" "shared|origin/develop|"
# The gate, end to end, on the D1 shape: the slot is enforced (it read as mode=off).
drepo develop develop; save "$HEAD1" cxr-aaaaaaaa11; ledger
MSYS2_ARG_CONV_EXCL= hook 2 'gh pr create --base develop --fill' 'does not hold the slot' "D7 (#898) the gate enforces the slot of a 'develop' default with no origin/HEAD"
MSYS2_ARG_CONV_EXCL= hook 2 'gh pr create --fill' 'does not hold the slot' "D8 (#898) with no base named, the base is that default branch (the old guess, main, does not resolve here)"
ledger "CLAIM feat head=$HEAD1 by C (Charles)"
MSYS2_ARG_CONV_EXCL= hook 0 'gh pr create --fill' 'PR slot held' "D9 (#898) ... and the holder opens against it"
fi
# ════ 3. scripts/pr-slot.sh ══════════════════════════════════════════════════
if want C; then
CLI="$REPO_ROOT/scripts/pr-slot.sh"
# crepo — a repo whose origin is a local bare repo (git url.insteadOf keeps the
# configured url github.com/acme/widget, which the ledger calls are built from).
crepo() { # crepo [conf] — default the shared slot conf
  repo "${1:-$SHARED}"; BARE="$TMP/bare$RANDOM$RANDOM.git"; git init -q --bare "$(native "$BARE")"
  cd "$R" || exit 1
  # A drive path (C:/…) would read as scp-style host:path, so name it as a file URL.
  local u; u=$(native "$BARE"); case $u in /*) u="file://$u" ;; *) u="file:///$u" ;; esac
  git config "url.$u.insteadOf" https://github.com/acme/widget.git
  cp "$HOOKS_DIR/pr-create-gate.sh" "$HOOKS_DIR/lib-pr-slot.sh" "$HOOKS_DIR/lib-hook-input.sh" .claude/hooks/ 2>/dev/null
  MSYS2_ARG_CONV_EXCL= git push -q origin main feat 2>/dev/null; MSYS2_ARG_CONV_EXCL= git fetch -q origin 2>/dev/null
  git config lettuce.conductor 'Lettuce Codex 5.0 (CONDUCTOR)'; git config lettuce.human Charles
  save "$HEAD1" cxr-aaaaaaaa11
  cd "$TMP" || exit 1
}
cli() { (cd "$R" && MSYS2_ARG_CONV_EXCL= bash "$CLI" "$@"); }
crepo; ledger
_o=$(cli ready 2>/dev/null); check "C1 ready on a free slot claims" "$(printf '%s' "$_o" | head -1)" "CLAIMED"
jq -r '.[-1].body' "$GHS/comments.json" | grep -q "^CLAIM feat head=$HEAD1 by Lettuce Codex 5.0 (CONDUCTOR) (Charles)$" && ok || bad "C2 the CLAIM line" "$(jq -r '.[-1].body' "$GHS/comments.json")"
grep -q '| 🟢 | `feat` |' "$GHS/body" && ok || bad "C3 the body table shows the holder" "$(cat "$GHS/body")"
_o=$(cli ready 2>/dev/null); check "C4 ready again while holding" "$_o" "CLAIMED (already: feat holds the slot)"
# ── two claimants of ONE key (#752) ──────────────────────────────────────────
# A key is caller-supplied, so the other developer's branch of the SAME NAME
# replays to the identical holder.key, and the login the replay recorded is the
# only thing that tells them apart. Before the fix this pre-flight answered
# CLAIMED to a non-holder, and posted nothing at all.
ledger "CLAIM feat head=$S1 by H (Harry)"
_e=$(cli ready 2>&1 >/dev/null); printf '%s' "$_e" | grep -q '^REFUSED SLOT_HELD: feat holds the slot for harry' && ok || bad "C4b a feat held by another login is not this feat" "$_e"
_o=$(cli ready 2>/dev/null); check "C4c the non-holder is told nothing on stdout" "$_o" ""
_o=$(GH_LOGIN=harry cli ready 2>/dev/null); check "C4d harry's client reads that same hold as his" "$_o" "CLAIMED (already: feat holds the slot)"
_j=$(cli status --json 2>/dev/null); check "C4e status: another login's hold of this name is not HOLDS" "$(printf '%s' "$_j" | jq -r '[.can_claim, .reason_code] | @csv')" 'false,"SLOT_HELD"'
# The control on those: our OWN hold must still read HOLDS, or the fix would be
# "never the holder" rather than "the holder is a login".
ledger "CLAIM feat head=$HEAD1 by C (Charles)"
_j=$(cli status --json 2>/dev/null); check "C4f status: our own hold still reads HOLDS" "$(printf '%s' "$_j" | jq -r '[.can_claim, .reason_code] | @csv')" 'false,"HOLDS"'
ledger "CLAIM other head=$S1 by H (Harry)"
_o=$(cli ready 2>/dev/null); check "C5 ready while held queues" "$(printf '%s' "$_o" | head -1)" "QUEUED position=1"
printf '%s' "$_o" | grep -q '^watch: sleep 900; bash scripts/pr-slot.sh status' && ok || bad "C6 ready prints the watch command" "$_o"
_o=$(cli ready 2>/dev/null); check "C7 ready again: same head is not re-posted" "$(printf '%s' "$_o" | head -1)" "ALREADY_QUEUED position=1"
check "C8 one QUEUE line in the ledger" "$(jq '[.[] | select(.body | startswith("QUEUE "))] | length' "$GHS/comments.json")" "1"
grep -q '| 1 | `feat` |' "$GHS/body" && ok || bad "C9 the body table shows the line" "$(cat "$GHS/body")"
_e=$(cli claim 2>&1 >/dev/null); printf '%s' "$_e" | grep -q '^REFUSED SLOT_HELD' && ok || bad "C10 claim while held" "$_e"
_j=$(cli status --json 2>/dev/null)
check "C11 status --json schema" "$(printf '%s' "$_j" | jq -c '[.schema, .mode, .holder.key, .line[0].branch, .line[0].position, .can_claim, .reason_code, (keys | sort)]')" \
  '[1,"shared","other","feat",1,false,"SLOT_HELD",["branch","can_claim","frozen","holder","ignored","issue_url","line","mode","next_action","now","override_next","protocol","reason_code","schema","turn_expires_at"]]'
_o=$(cli leave 2>/dev/null); check "C12 leave" "$_o" "LEFT"
# lost race: another CLAIM lands between read and post.
ledger; _o=$(GH_RACE=1 cli ready 2>/dev/null); check "C13 a lost race leaves the branch queued" "$(printf '%s' "$_o" | head -1 | cut -d' ' -f1-2)" "LOST_RACE_QUEUED position=1"
# The same race on the SAME branch name: both CLAIMs carry key=feat, so the key
# alone cannot say which of the two won it (#752).
ledger
_o=$(GH_RACE=1 GH_RACE_LINE="CLAIM feat head=$S2 by H (Harry)" cli claim 2>"$TMP/e752"); _e=$(cat "$TMP/e752")
printf '%s' "$_e" | grep -q '^REFUSED SLOT_HELD: a feat owned by harry claimed the slot first' && ok || bad "C13b a claim raced on this branch name by another login" "$_e"
check "C13c and its stdout carries no outcome at all" "$_o" ""
_j=$(cli status --json 2>/dev/null); check "C13d the holder is harry's branch of that name" "$(printf '%s' "$_j" | jq -r '[.holder.key, .holder.login] | @csv')" '"feat","harry"'
# release, then the next branch claims.
ledger "CLAIM feat head=$HEAD1 by C (Charles)"
_o=$(cli release --uat green --pr 5 --run 42 --merge abc 2>/dev/null); check "C14 release" "$_o" "RELEASED"
check "C15 the RELEASE line" "$(jq -r '.[-1].body' "$GHS/comments.json")" "RELEASE feat #5 merge=abc uat=green run=42 (Charles)"
ledger "CLAIM feat head=$HEAD1 by H (Harry)"
_e=$(cli release --uat green 2>&1 >/dev/null); printf '%s' "$_e" | grep -q '^REFUSED NOT_HOLDER' && ok || bad "C16 another login cannot release" "$_e"
ledger "CLAIM feat head=$HEAD1 by C (Charles)"; _o=$(cli release --ci-red 2>/dev/null); check "C17 release --ci-red" "$(printf '%s' "$_o" | head -1)" "RELEASED"
check "C18 the ci=red line" "$(jq -r '.[-1].body' "$GHS/comments.json")" "RELEASE feat ci=red (Charles)"
# refusals
ledger; cd "$R" && printf 'x\n' >> src/app.js && gc commit -qam unpushed && save "$(git rev-parse HEAD)" cxr-aaaaaaaa55 && cd "$TMP"
_e=$(cli ready 2>&1 >/dev/null); printf '%s' "$_e" | grep -q '^REFUSED NOT_PUSHED' && printf '%s' "$_e" | grep -q '^next: git push -u origin feat' && ok || bad "C19 an unpushed head" "$_e"
(cd "$R" && MSYS2_ARG_CONV_EXCL= git push -q origin feat 2>/dev/null); rm -f "$R"/.git/lettuce/*cxr-aaaaaaaa55*
_e=$(cli ready 2>&1 >/dev/null); printf '%s' "$_e" | grep -q '^REFUSED NO_VERDICT' && ok || bad "C20 no verdict, no spot" "$_e"
(cd "$R" && save "$(git rev-parse HEAD)" cxr-aaaaaaaa55 && git config --unset lettuce.human)
_e=$(cli ready 2>&1 >/dev/null); printf '%s' "$_e" | grep -q '^REFUSED NO_IDENTITY' && printf '%s' "$_e" | grep -q 'git config lettuce.human' && ok || bad "C21 no identity" "$_e"
(cd "$R" && git config lettuce.human Charles)
# HEAD_MOVED on claim: queued at HEAD1, now a different change.
ledger "QUEUE feat head=$HEAD1 verdict=cxr-aaaaaaaa11 by C (Charles)"
_e=$(cli claim 2>&1 >/dev/null); printf '%s' "$_e" | grep -q '^REFUSED HEAD_MOVED' && ok || bad "C22 claim with a moved head" "$_e"
_o=$(cli ready 2>/dev/null); check "C23 ready with a moved head re-queues at the back" "$(printf '%s' "$_o" | head -1)" "QUEUED position=1"
# #766: queued at the reviewed head, then the required base merge into a shared
# record file: the spot carries (CLAIM ... queued=<the reviewed head>).
cpush() { (cd "$R" && MSYS2_ARG_CONV_EXCL= git push -q -f origin main feat 2>/dev/null && MSYS2_ARG_CONV_EXCL= git fetch -q origin 2>/dev/null); }
crepo; shift_build main-first; save "$SA" cxr-aaaaaaaa77; cpush
ledger "QUEUE feat head=$SA verdict=cxr-aaaaaaaa77 by C (Charles)"
# UC3 (conductor ruling 2026-12-11): the claim's verdict check is the PR-open
# gate's, which now runs the merge gate's rule, and that rule does not carry a
# review across a hand-resolved base merge (RPT-6). So the merged head needs its
# own review before it claims...
_o=$(cli claim 2>&1); check "C23b claim after a hand-resolved base merge needs a review of the merged head (UC3)" "$(printf '%s' "$_o" | grep -m1 -E '^(CLAIMED|REFUSED [A-Z_]+)' | cut -d: -f1)" "REFUSED NO_VERDICT"
check "C23c the refused claim posted nothing" "$(jq -r '.[-1].body' "$GHS/comments.json")" "QUEUE feat head=$SA verdict=cxr-aaaaaaaa77 by C (Charles)"
# ...and once it has one, the SPOT still carries: the slot ledger's own same-change
# rule (#766, prslot_same_change) says the queued head and the merged head are one change.
save "$SH" cxr-aaaaaaaa7b
_o=$(cli claim 2>&1); check "C23c2 with the merged head reviewed, the claim keeps its queued spot (#766)" "$(printf '%s' "$_o" | grep -m1 -E '^(CLAIMED|REFUSED)')" "CLAIMED"
check "C23c3 the CLAIM names the queued head" "$(jq -r '.[-1].body' "$GHS/comments.json")" "CLAIM feat head=$SH queued=$SA by Lettuce Codex 5.0 (CONDUCTOR) (Charles)"
crepo; shift_build main-first; save "$SA" cxr-aaaaaaaa77
cd "$R" && printf 'h1\nh2\nx1\nx\nY\nx\nx5\n' > src/app.js && gc commit -qam real && save "$(git rev-parse HEAD)" cxr-aaaaaaaa78 && cd "$TMP"; cpush
ledger "QUEUE feat head=$SA verdict=cxr-aaaaaaaa77 by C (Charles)"
_e=$(cli claim 2>&1 >/dev/null); printf '%s' "$_e" | grep -q '^REFUSED HEAD_MOVED' && ok || bad "C23d a real change after the base merge still refuses the claim (#766)" "$_e"
# frozen
ledger "CLAIM x head=$S1 by C (Charles)" "RELEASE x uat=red (Charles)"
_e=$(cli claim 2>&1 >/dev/null); printf '%s' "$_e" | grep -q '^REFUSED FROZEN' && ok || bad "C24 claim while frozen" "$_e"
_o=$(cli claim --fix 2>/dev/null); check "C25 claim --fix while frozen" "$(printf '%s' "$_o" | head -1)" "CLAIMED"
# live
ledger; _o=$(cli live claim db-migrate 2>/dev/null); check "C26 live claim" "$_o" "CLAIMED"
_o=$(cli live release db-migrate --uat green 2>/dev/null); check "C27 live release" "$_o" "RELEASED"
# Two collaborators claim live:db-migrate — the scenario #752 is filed on. Both
# post the IDENTICAL key, the replay admits the earlier comment and ignores the
# later one, and a key-only post-check let BOTH clients print CLAIMED and both
# run the live operation the slot exists to serialise.
ledger
_w=$(GH_LOGIN=harry cli live claim db-migrate 2>/dev/null); _l=$(cli live claim db-migrate 2>/dev/null)
check "C27b two claimants of one label in turn: exactly one CLAIMED" "$(printf '%s\n%s\n' "$_w" "$_l" | grep -c '^CLAIMED$')" "1"
ledger
_o=$(GH_RACE=1 GH_RACE_LINE='CLAIM live:db-migrate by H (Harry)' cli live claim db-migrate 2>"$TMP/e752"); _e=$(cat "$TMP/e752")
printf '%s' "$_e" | grep -q '^REFUSED SLOT_HELD: another claim landed first: the slot is held by live:db-migrate for harry' && ok || bad "C27c both claim a free slot: the later line refuses" "$_e"
check "C27d the later claimant of one label prints no CLAIMED" "$_o" ""
# And the slot really is harry's: he releases it and this login cannot — without
# posting a line the ledger would ignore.
_e=$(cli live release db-migrate --uat green 2>&1 >/dev/null); printf '%s' "$_e" | grep -q '^REFUSED NOT_HOLDER: live:db-migrate was claimed by harry' && ok || bad "C27e another login cannot release a live claim" "$_e"
check "C27f the refused release posted nothing" "$(jq '[.[] | select(.body | startswith("RELEASE "))] | length' "$GHS/comments.json")" "0"
_o=$(GH_LOGIN=harry cli live release db-migrate --uat green 2>/dev/null); check "C27g the login that claimed the label releases it" "$_o" "RELEASED"
# ---- LIVE CLAIMS IN EVERY MODE (#800 PR E, Charles decision 2) ----
LC="$REPO_ROOT/scripts/live-claim.sh"
lc() { (cd "$R" && MSYS2_ARG_CONV_EXCL= bash "$LC" "$@"); }
_e=$(cli live claim db-old 2>&1 >/dev/null); printf '%s' "$_e" | grep -q "deprecated (#800); use: bash scripts/live-claim.sh" && ok || bad "L27a 'pr-slot.sh live' names the new front door" "$_e"
cli live release db-old --uat green >/dev/null 2>&1
ledger; _o=$(lc claim db-new 2>"$TMP/lc-err"); _e=$(cat "$TMP/lc-err")
check "L27b live-claim.sh claim in a slot project" "$_o" "CLAIMED"
printf '%s' "$_e" | grep -q deprecated && bad "L27b2 the front door prints no deprecation line" "$_e" || ok
_o=$(lc release db-new --uat green 2>/dev/null); check "L27c live-claim.sh release" "$_o" "RELEASED"
CONF_NAME=merge-mode.conf crepo 'mode=off issue=7'; ledger
_o=$(lc claim aws-sg 2>/dev/null); check "L27d mode=off with a ledger issue: a live claim works" "$_o" "CLAIMED"
_o=$(lc release aws-sg --uat green 2>/dev/null); check "L27e mode=off: live release" "$_o" "RELEASED"
CONF_NAME=merge-mode.conf crepo 'mode=off'; ledger
_e=$(lc claim aws-sg 2>&1 >/dev/null); printf '%s' "$_e" | grep -q '^REFUSED NO_LEDGER' && ok || bad "L27f mode=off without issue= refuses NO_LEDGER, naming the fix" "$_e"
CONF_NAME=merge-mode.conf crepo 'mode=queue repo=acme/widget version=2 issue=7'; ledger
lc claim ecs-update >/dev/null 2>&1
_e=$(lc release ecs-update --uat red 2>&1 >/dev/null); printf '%s' "$_e" | grep -q 'a HUMAN pauses the merge queue' && ok || bad "L27g mode=queue: a red live release tells the human to pause the queue" "$_e"
_e=$(lc claim next-change 2>&1 >/dev/null); printf '%s' "$_e" | grep -q '^REFUSED FROZEN' && ok || bad "L27h after uat=red, live claims are frozen in queue mode too" "$_e"
_e=$(lc 2>&1); printf '%s' "$_e" | grep -q 'live-claim.sh 1.0' && ok || bad "L27i live-claim.sh with no command prints its usage" "$_e"
crepo; ledger
# render failure is reported, never fatal to the ledger write
ledger; _o=$(GH_NOPATCH=1 cli ready 2>&1); printf '%s' "$_o" | grep -q '^CLAIMED' && printf '%s' "$_o" | grep -q 'LEDGER_UPDATED_RENDER_FAILED' && ok || bad "C28 a failed render after a claim" "$_o"
# init
printf '[]' > "$GHS/comments.json"; printf 'Old MERGE SLOT body\n' > "$GHS/body"; : > "$GHS/titles"
_o=$(cli init --issue 7 2>&1); printf '%s' "$_o" | grep -q 'mode=slot repo=acme/widget issue=7 version=2 (deprecated)' \
  && printf '%s' "$_o" | grep -q 'mode=queue repo=acme/widget version=2 issue=7' && ok || bad "C29 init prints the confs (#800: the modes, slot deprecated)" "$_o"
jq -r '.[-1].body' "$GHS/comments.json" | grep -q '^PROTOCOL 1 ' && ok || bad "C30 init posts PROTOCOL 1"
grep -q 'PR-LINE:BEGIN' "$GHS/body" && grep -q 'Old MERGE SLOT body' "$GHS/body" && ok || bad "C31 init keeps the body and adds the markers" "$(cat "$GHS/body")"
grep -q 'PR SLOT (open → merge → UAT)' "$GHS/titles" && ok || bad "C32 init retitles the issue"
_o=$(cli init --issue 7 2>&1); check "C33 init twice posts nothing" "$(jq '[.[] | select(.body | startswith("PROTOCOL"))] | length' "$GHS/comments.json")" "1"
printf '[{"id":1,"user":{"login":"x"},"author_association":"NONE","created_at":"2026-11-17T00:00:00Z","updated_at":"2026-11-17T00:00:00Z","body":"PROTOCOL 1"}]' > "$GHS/comments.json"
_o=$(cli init --issue 7 2>&1); check "C33b a non-collaborator's PROTOCOL 1 does not stop the cutover" "$(jq '[.[] | select(.user.login == "charles" and (.body | startswith("PROTOCOL 1")))] | length' "$GHS/comments.json")" "1"
# solo and usage
repo 'mode=solo'; cp "$HOOKS_DIR/lib-pr-slot.sh" "$R/.claude/hooks/"; _e=$(cli ready 2>&1 >/dev/null); printf '%s' "$_e" | grep -q '^REFUSED SOLO' && ok || bad "C34 ready in a solo project" "$_e"
# #800 PR C: mode=off and mode=queue have no slot; ready says what to do instead.
CONF_NAME=merge-mode.conf repo 'mode=off'; cp "$HOOKS_DIR/lib-pr-slot.sh" "$R/.claude/hooks/"; _e=$(cli ready 2>&1 >/dev/null); printf '%s' "$_e" | grep -q '^REFUSED SOLO.*mode=off' && ok || bad "C34b ready in a mode=off project" "$_e"
CONF_NAME=merge-mode.conf repo 'mode=queue repo=acme/widget version=2'; cp "$HOOKS_DIR/lib-pr-slot.sh" "$R/.claude/hooks/"; _e=$(cli ready 2>&1 >/dev/null); printf '%s' "$_e" | grep -q '^REFUSED QUEUE' && printf '%s' "$_e" | grep -q -- '--auto' && ok || bad "C34c ready in a mode=queue project names the enqueue" "$_e"
# doctor in a mode=queue project reads the base's live ruleset with the gate's
# own query (lib-pr-slot.sh PRSLOT_MQ_JQ). Ready is exactly one PR at a time and
# every required check pinned to GitHub Actions (integration_id 15368): a check
# matched by NAME alone is "not ready" (the pilot's codex pass). The fake gh runs
# the real query (jq) on these rules/branches shapes.
_mqr='{"type":"merge_queue","parameters":{"max_entries_to_build":1,"min_entries_to_merge":1,"max_entries_to_merge":1}}'
dq() { # dq <want-ere> <label> <rules.json content, or - for none: gh answers 404>
  if [ "$3" = - ]; then rm -f "$GHS/rules.json"; else printf '%s' "$3" > "$GHS/rules.json"; fi
  local o; o=$(cli doctor 2>&1)
  printf '%s\n' "$o" | grep -Eq "$1" && ok || bad "$2" "$o"
}
CONF_NAME=merge-mode.conf repo 'mode=queue repo=acme/widget version=2'; cp "$HOOKS_DIR/lib-pr-slot.sh" "$R/.claude/hooks/"
dq '^ok    merge queue on main ready: 1 1 pinned' "C36 doctor: a serialised queue with every check pinned to 15368, Review verdict among them, is ready" \
  "[$_mqr,{\"type\":\"required_status_checks\",\"parameters\":{\"required_status_checks\":[{\"context\":\"test\",\"integration_id\":15368},{\"context\":\"Review verdict\",\"integration_id\":15368}]}}]"
dq '^FAIL  merge queue on main ready: 1 1 noverdict .*Review verdict' "C36g doctor: every check pinned but no Review verdict is not ready (#800 codex)" \
  "[$_mqr,{\"type\":\"required_status_checks\",\"parameters\":{\"required_status_checks\":[{\"context\":\"test\",\"integration_id\":15368}]}}]"
dq '^FAIL  merge queue on main ready: 1 1 unpinned:test .*integration_id 15368' "C36b doctor: the right NAME with the WRONG integration_id is not ready" \
  "[$_mqr,{\"type\":\"required_status_checks\",\"parameters\":{\"required_status_checks\":[{\"context\":\"test\",\"integration_id\":4242}]}}]"
dq '^FAIL  merge queue on main ready: 1 1 unpinned:test' "C36c doctor: the right NAME with NO integration_id is not ready" \
  "[$_mqr,{\"type\":\"required_status_checks\",\"parameters\":{\"required_status_checks\":[{\"context\":\"test\"}]}}]"
dq '^FAIL  merge queue on main ready: none' "C36d doctor: no merge_queue rule is not ready" '[{"type":"deletion"}]'
dq '^FAIL  merge queue on main ready: unreadable' "C36e doctor: an unreadable ruleset is not ready (never assumed)" -
CONF_NAME=merge-mode.conf repo 'mode=off'; cp "$HOOKS_DIR/lib-pr-slot.sh" "$R/.claude/hooks/"
_o=$(cli doctor 2>&1); printf '%s\n' "$_o" | grep -q 'merge queue on' && bad "C36f doctor in a mode=off project does not read the ruleset" "$_o" || ok
(cli bogus >/dev/null 2>&1); check "C35 an unknown command exits 2" "$?" "2"

fi

# ════ 4. mutants: every rule must be load-bearing ════════════════════════════
if want M; then
# Each mutant breaks ONE rule in a copy (pure-bash literal replacement, asserted
# to have changed the text) and the cases above must notice. A mutant that
# survives is a rule no case pins.
MUT="$TMP/mut"; mkdir -p "$MUT"
mutate() { # mutate <src> <dst> <from> <to> — fails the suite if <from> is absent
  local t; t=$(cat "$1"); [ "${t/"$3"/}" != "$t" ] || { bad "mutant anchor missing in $(basename "$1"): $3"; return 1; }
  printf '%s\n' "${t/"$3"/"$4"}" > "$2"
}
lib_mutant() { # lib_mutant <label> <from> <to>
  mutate "$HOOKS_DIR/lib-pr-slot.sh" "$MUT/lib.sh" "$2" "$3" || return
  local f; f=$( (PASS=0; FAIL=0; . "$MUT/lib.sh"; replay_cases >/dev/null 2>&1; echo "$FAIL") )
  [ "${f:-0}" -gt 0 ] && ok || bad "MUTANT SURVIVED (replay): $1"
}
lib_mutant "edited comments count"        'elif $c.updated != $c.created then' 'elif false then'
lib_mutant "any author counts"            'IN("OWNER","MEMBER","COLLABORATOR")' 'IN("OWNER","MEMBER","COLLABORATOR","NONE")'
lib_mutant "anyone releases"              'elif .holder.login != $c.login then' 'elif false then'
lib_mutant "anyone leaves an entry"       'elif .line[$i].login != $c.login then ign($c; $l; "queued by another login; only an OVERRIDE changes it")
            else .line |= del(.[$i]) end' 'else .line |= del(.[$i]) end'
lib_mutant "no turn window"               'or ($i != null and $ts >= eligible_at($i))' 'or ($i != null)'
lib_mutant "turns all at once"            '($k * $turn)' '($k * 0)'
lib_mutant "frozen ignores fix"           'elif .frozen and ($t | fixflag | not) then' 'elif false then'
lib_mutant "same head moves to the back"  'elif $i != null and .line[$i].head == $f.head then .' 'elif false then .'
lib_mutant "no cutover"                   'elif $kw != "PROTOCOL" and .protocol < 1 then .' 'elif false then .'
lib_mutant "fix read from the title"      '.[2:] | (index(["by"]) // length) as $e | .[0:$e] | index(["fix"]) != null' '.[2:] | index(["fix"]) != null'
lib_mutant "red does not freeze"          'if $f.uat == "red" then .frozen = true' 'if false then .frozen = true'
lib_mutant "a claim is not bound to its queued head" 'elif $i != null and .line[$i].head != $f.head and ($f.queued // "") != .line[$i].head then' 'elif false then'
lib_mutant "the queued head is read after the entry left" '(if $i != null then .line[$i].head else null end) as $qh' '(.line[$i + 1].head // null) as $qh'
lib_mutant "legacy claims count"          'if $kind == "legacy" then ign(' 'if false then ign('
# Gate mutants: one case each, in a copy of the hooks.
gate_mutant() { # gate_mutant <label> <from> <to> <setup fn> <command> <exit the ORIGINAL gives>
  local hc="$MUT/hooks" err got
  rm -rf "$hc"; cp -R "$HOOKS_DIR" "$hc"
  [ "${7:-}" = override ] && printf '#!/bin/bash\necho declared=yes\necho source=own\n' > "$hc/declaration.sh"
  mutate "$HOOKS_DIR/pr-create-gate.sh" "$hc/pr-create-gate.sh" "$2" "$3" || return
  "$4"
  err=$(jq -nc --arg c "$5" --arg d "$(native "$R")" '{session_id:"7c7c7c7c-0000-0000-0000-000000000001",cwd:$d,tool_name:"Bash",tool_input:{command:$c}}' \
        | bash "$hc/pr-create-gate.sh" 2>&1 >/dev/null); got=$?
  [ "$got" -ne "$6" ] && ok || bad "MUTANT SURVIVED (gate): $1" "$err"
}
gm_free()   { repo "$SHARED"; save "$HEAD1" cxr-aaaaaaaa11; ledger; }
gm_moved()  { repo "$SHARED"; cd "$R" && printf 'base\nfeature\nmore\n' > src/app.js && gc commit -qam more && save "$(git rev-parse HEAD)" cxr-aaaaaaaa22 && cd "$TMP"; ledger "CLAIM feat head=$HEAD1 by C (Charles)"; }
gm_open()   { repo "$SHARED"; save "$HEAD1" cxr-aaaaaaaa11; ledger "CLAIM feat head=$HEAD1 by C (Charles)"; printf '[{"number":12,"head":{"label":"acme:other"},"user":{"type":"User"}}]' > "$GHS/prs.json"; }
gm_nover()  { repo "$SHARED"; ledger; }
gate_mutant "the slot phase never runs"      '&& slot_check "$BR" "$HEADS"' '&& :'                                     gm_free  'gh pr create --fill' 2
gate_mutant "a moved head is still covered"  'covers "$hh" "$h" || slot_refuse' 'true || slot_refuse'                gm_moved 'gh pr create --fill' 2
gm_twocmd() { repo "$SHARED"; save "$HEAD1" cxr-aaaaaaaa11; ledger "CLAIM feat head=$HEAD1 by C (Charles)"; }
gate_mutant "several commands may share the line" '{ [ "$PC_NSEG" -ne 1 ] || [ "$PC_INTERP" = 1 ]; }' 'false' gm_twocmd 'git status && gh pr create --fill' 2
gm_forged() { repo "$SHARED"; cd "$R" && printf 'base\nfeature\nother change\n' > src/app.js && gc commit -qam other && save "$(git rev-parse HEAD)" cxr-aaaaaaaa66 && NH=$(git rev-parse HEAD) && cd "$TMP"; ledger "QUEUE feat head=$HEAD1 verdict=cxr-aaaaaaaa11 by C (Charles)" "CLAIM feat head=$NH queued=$HEAD1 by C (Charles)"; }
gate_mutant "the queued head is not checked" '[ -z "$hq" ] || covers "$hq" "$h" || slot_refuse' 'true || slot_refuse' gm_forged 'gh pr create --fill' 2
gate_mutant "open PRs are ignored"           'slot_refuse OPEN_PR' ':'                                                  gm_open  'gh pr create --fill' 2
# 1.10 (#939): each clause of the promotion exemption is load-bearing. gm_prom
# <prj args…> sets ONE open PR; the command opens a PR into pg.
gm_prom()   { repo "$SHARED"; save "$HEAD1" cxr-aaaaaaaa11; git -C "$(native "$R")" update-ref refs/remotes/origin/pg "$BASE"; ledger "CLAIM feat head=$HEAD1 by C (Charles)"; printf '[%s]' "$(prj "$@")" > "$GHS/prs.json"; }
gm_fork()   { gm_prom 21 evil pg evil/widget main main; }
gm_nondef() { gm_prom 23 acme pg acme/widget release main; }
gm_otherh() { gm_prom 24 acme other acme/widget main main; }
gm_nodef()  { repo "$SHARED"; save "$HEAD1" cxr-aaaaaaaa11; git -C "$(native "$R")" update-ref refs/remotes/origin/pg "$BASE"; ledger "CLAIM feat head=$HEAD1 by C (Charles)"
              printf '[{"number":30,"head":{"label":"acme:pg","ref":"pg","repo":{"full_name":"acme/widget"}},"base":{"repo":{"full_name":"acme/widget"}},"user":{"type":"User"}}]' > "$GHS/prs.json"; }
gm_nodef; hook 2 'gh pr create --base pg --fill' 'PR #30 ' "G7f12 (#939) control: no base ref and no default branch exempts nothing"
gate_mutant "(#939) a fork's branch passes as the promotion"      '[ "${_same:-}" = same ] && ' ''              gm_fork   'gh pr create --base pg --fill' 2
gate_mutant "(#939) a PR into any branch passes as the promotion" ' && [ "${_b:-}" = "$_def" ]' ''              gm_nondef 'gh pr create --base pg --fill' 2
gate_mutant "(#939) any head passes as the promotion"             ' && [ "${_hr:-}" = "$PC_BASE" ]' ''          gm_otherh 'gh pr create --base pg --fill' 2
gate_mutant "(#939) an unknown default branch matches itself"     ' && [ "${_def:--}" != - ]' ''                gm_nodef  'gh pr create --base pg --fill' 2
gm_promain() { gm_prom 20 acme main acme/widget main main; }
gm_promain; hook 2 'gh pr create --fill' 'PR #20 ' "G7f13 (#939) control: an open PR does not exempt a PR into the default branch itself"
gate_mutant "(#939) the default branch may be the promoted one"   ' && [ "$PC_BASE" != "$_def" ]' ''            gm_promain 'gh pr create --fill' 2
# 1.10 (#897): the old-lib skew must refuse; without the check it reads as no conf.
gm_oldlib() { CONF_NAME=merge-mode.conf repo 'mode=slot repo=acme/widget issue=7 version=2'; save "$HEAD1" cxr-aaaaaaaa11; ledger
              printf '%s\n' 'PRSLOT_LIB_VERSION=1.2' 'prslot_conf() { PRSLOT_MODE=missing; PRSLOT_ISSUE=""; PRSLOT_CONF_REF=origin/main; PRSLOT_CONF_ERR=""; }' > "$MUT/hooks/lib-pr-slot.sh"; }
gate_mutant "(#897) an old lib beside merge-mode.conf reads as no conf" '  if [ -z "${PRSLOT_MERGE_MODE:-}" ]; then' '  if false; then' gm_oldlib 'gh pr create --fill' 2
PRSLOT_MERGE_MODE=off gate_mutant "(#897) an exported merge mode stands in for the lib's" 'unset PRSLOT_MERGE_MODE PRSLOT_CONF_FILE' ':' gm_oldlib 'gh pr create --fill' 2
# #800 PR C: the no-slot test is now one flag (solo|missing|off|queue -> SLOT_NOSLOT=1).
gate_mutant "the override waives the slot"   'if [ "$SLOT_NOSLOT" = 1 ]; then' 'if true; then' gm_nover 'gh pr create --fill' 2 override
# another branch holds the slot AT THE SAME COMMIT: only the branch comparison refuses
# (with a different head, the head check masks it).
gm_held()   { repo "$SHARED"; save "$HEAD1" cxr-aaaaaaaa11; ledger "CLAIM other head=$HEAD1 by H (Harry)"; }
gate_mutant "the holder's branch is not compared (same commit)" '[ "$hk" = "$br" ] || slot_refuse' 'true || slot_refuse'    gm_held  'gh pr create --fill' 2
# UC3 (conductor ruling 2026-12-11): covers must not carry what the merge gate
# refuses. A covers that answers yes without the shared rule opens a PR on the
# RPT-6 shape again. (That covers CALLS vc_carry is pinned by verdict-carry.test.sh
# §16; here the RPT-6 fixture's own path lists already differ, so the refusal
# comes from covers' path-list test before vc_carry runs.)
gm_shift()  { repo "$SHARED"; shift_build main-first; save "$SA" cxr-aaaaaaaa77; ledger "CLAIM feat head=$SA by C (Charles)"; }
gate_mutant "covers carries without the merge gate's rule (UC3)" '  declare -F vc_carry >/dev/null 2>&1 || return 1' '  return 0' gm_shift 'gh pr create --fill' 2
# lib_mutant <label> <from> <to> <resolution> <want: the ORIGINAL's answer> —
# the mutated lib, sourced in a subshell, must answer the fixture differently.
lib_mutant() {
  local got
  mutate "$HOOKS_DIR/lib-pr-slot.sh" "$MUT/lib.sh" "$2" "$3" || return
  cmp -s "$HOOKS_DIR/lib-pr-slot.sh" "$MUT/lib.sh" && { bad "lib mutant did not change the file: $1"; return; }
  repo; shift_build "$4"
  check "lib mutant control ($1): the original answers $5" "$(sc "$SA" "$SH")" "$5"
  # shellcheck disable=SC1091
  got=$( . "$MUT/lib.sh"; sc "$SA" "$SH" )
  [ "$got" != "$5" ] && ok || bad "MUTANT SURVIVED (lib): $1"
}
lib_mutant "hunk positions are not checked"      '      if (!inmap(k, s1, s2) || !inmap(k, s1 + c[1], s2 + c[1])) { print k; break }' '' moved 1
lib_mutant "anywhere inside a base region"       'return q == bS2[k, j] || q == bE2[k, j]' 'return q >= bS2[k, j] && q <= bE2[k, j]' inside 1
lib_mutant "no latitude in a base region"        'if (p <= bE[k, j]) return q == bS2[k, j] || q == bE2[k, j]' 'if (p <= bE[k, j]) return q == p + d' main-first 0
lib_mutant "the base's own hunks are not read"   '  else if (key in all) { j = ++nb[key];' '  else if (0) { j = ++nb[key];' main-first 0
lib_mutant "hunk content is not compared"        ' || body[1, k, i] != body[2, k, i]' '' edited 1
lib_mutant "the file header is not compared"     'if (hdr[1, k] != hdr[2, k] || nh[1, k] != nh[2, k])' 'if (nh[1, k] != nh[2, k])' chmod 1
lib_mutant "the per-file clean-merge fallback is off" 'prslot__merged "$d" "$m" "$a" "$mh" "$b" "$k" || { rc=1; break; }' 'false || { rc=1; break; }' main-first 0
lib_mutant "the fallback ignores the mode"       '  if [ "$1" = "$2" ]; then [ "$4" = "$3" ] || return 1' '  if true; then :' chmod 1
fi

# ════ 5. the verdict scan's cost (#776) ═══════════════════════════════════════
# The ledger's 20 seconds start at the ledger read, and a checkout full of saved
# verdicts costs one merge-base and one path list per sha, not full diffs.
if want T; then
REALGIT=$(command -v git); mkdir -p "$TMP/slowgit" "$TMP/countgit"
# slowgit: the FIRST merge-base stalls 21 s (past the whole 20-second budget).
printf '#!/bin/bash\ncase " $* " in *" merge-base "*) [ -f "$GHS/slow-done" ] || { : > "$GHS/slow-done"; sleep 21; } ;; esac\nexec "$REALGIT" "$@"\n' > "$TMP/slowgit/git"
# countgit: logs every call, one line each.
printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> "$GHS/gitcalls"\nexec "$REALGIT" "$@"\n' > "$TMP/countgit/git"
chmod +x "$TMP/slowgit/git" "$TMP/countgit/git"
export REALGIT
slow_fixture() { # the verdict is on HEAD1; the PR head is HEAD1 after a base merge
  repo "$SHARED"; save "$HEAD1" cxr-aaaaaaaa11
  cd "$R" && git checkout -q main && printf 'x\n' > docs/b.md && git add -A && gc commit -qm b2 && git update-ref refs/remotes/origin/main HEAD \
    && git checkout -q feat && gc merge -q --no-edit main && HEADM=$(git rev-parse HEAD); cd "$TMP"
  ledger "CLAIM feat head=$HEADM by C (Charles)"; rm -f "$GHS/slow-done"
}
slow_fixture
PATH="$TMP/slowgit:$PATH" hook 0 'gh pr create --fill' 'PR slot held' "T1 a slow verdict scan leaves the ledger read its full 20 s (#776)"
[ -f "$GHS/slow-done" ] && ok || bad "T1b the slow git shim never ran (T1 proves nothing)"
grep -q 'issues/7/comments' "$GHS/calls" && ok || bad "T1c the ledger was never read from gh"
# Thirty saved verdicts for other changes (other paths), none for the head: each
# is refused on its path list, so no full -U0 diff runs at all.
repo; cd "$R" || exit 1
for _n in $(seq 1 30); do
  git checkout -q -B "o$_n" refs/remotes/origin/main && printf '%s\n' "$_n" > "docs/o$_n.md" && git add -A && gc commit -qm "o$_n" && save "$(git rev-parse HEAD)" "cxr-bbbbbbbb$(printf '%02d' "$_n")"
done
git checkout -q feat; cd "$TMP"
: > "$GHS/gitcalls"
PATH="$TMP/countgit:$PATH" hook 2 'gh pr create --fill' 'no saved CLEAN codex verdict covers' "T2 thirty unrelated saved verdicts still refuse an unreviewed head"
_d=$(grep -c ' diff -U0 ' "$GHS/gitcalls"); _m=$(grep -c ' merge-base ' "$GHS/gitcalls")
[ "$_d" -eq 0 ] && ok || bad "T2b thirty unrelated verdicts ran $_d full diffs (want 0: their paths differ from the head's)"
[ "$_m" -le 40 ] && ok || bad "T2c thirty verdicts ran $_m merge-bases (want one per sha, <= 40)"
# The same review saved twice (two runs on one sha) is compared once.
repo; shift_build main-first; save "$SA" cxr-aaaaaaaa77; save "$SA" cxr-aaaaaaaa78
cd "$R" && printf 'h1\nh2\nx1\nx\nY\nx\nx5\n' > src/app.js && gc commit -qam real && cd "$TMP"
: > "$GHS/gitcalls"
PATH="$TMP/countgit:$PATH" hook 2 'gh pr create --fill' 'no saved CLEAN codex verdict covers' "T3 two saved runs on a reviewed sha do not cover a real change"
_d=$(grep -c ' diff -U0 ' "$GHS/gitcalls")
[ "$_d" -le 3 ] && ok || bad "T3b the pair was compared again for the second run ($_d full diffs, want <= 3)"
# Mutants, each in a copy of the hooks.
TM="$TMP/tmut"
tmut() { # tmut <file> <from> <to> — one literal replacement in the copy; the anchor must exist
  local t; t=$(cat "$TM/$1"); [ "${t/"$2"/}" != "$t" ] || { bad "T mutant anchor missing in $1: $2"; return 1; }
  printf '%s\n' "${t/"$2"/"$3"}" > "$TM/$1"
}
rm -rf "$TM"; cp -R "$HOOKS_DIR" "$TM"
if tmut pr-create-gate.sh "SLOT_STATE=''; SLOT_OPEN=''; SLOT_T0='';" 'SLOT_STATE=; SLOT_OPEN=; SLOT_T0=$SECONDS;' \
   && tmut pr-create-gate.sh '    SLOT_T0=$SECONDS' '    :'; then
  slow_fixture
  _e=$(jq -nc --arg c 'gh pr create --fill' --arg d "$(native "$R")" '{session_id:"7c7c7c7c-0000-0000-0000-000000000001",cwd:$d,tool_name:"Bash",tool_input:{command:$c}}' \
       | PATH="$TMP/slowgit:$PATH" bash "$TM/pr-create-gate.sh" 2>&1 >/dev/null); _g=$?
  [ "$_g" -eq 2 ] && printf '%s' "$_e" | grep -q 'gh exit 124' && ok || bad "MUTANT SURVIVED (T): the timer starts at the top level again (exit $_g)" "$_e"
fi
rm -rf "$TM"; cp -R "$HOOKS_DIR" "$TM"
# UC3 (conductor ruling 2026-12-11): the opener's covers no longer calls
# prslot_same_change, so the path-list refusal that keeps T2 cheap is covers' own
# test, before vc_carry. With it off, every unrelated verdict runs vc_carry's
# merge-bases and T2c's budget breaks.
if tmut pr-create-gate.sh '| sort -u)" ] || return 1 ;;' '| sort -u)" ] || true ;;'; then
  repo; cd "$R" || exit 1
  for _n in $(seq 1 30); do
    git checkout -q -B "o$_n" refs/remotes/origin/main && printf '%s\n' "$_n" > "docs/o$_n.md" && git add -A && gc commit -qm "o$_n" && save "$(git rev-parse HEAD)" "cxr-bbbbbbbb$(printf '%02d' "$_n")"
  done
  git checkout -q feat; cd "$TMP"; : > "$GHS/gitcalls"
  jq -nc --arg c 'gh pr create --fill' --arg d "$(native "$R")" '{session_id:"7c7c7c7c-0000-0000-0000-000000000001",cwd:$d,tool_name:"Bash",tool_input:{command:$c}}' \
    | PATH="$TMP/countgit:$PATH" bash "$TM/pr-create-gate.sh" >/dev/null 2>&1
  _m=$(grep -c ' merge-base ' "$GHS/gitcalls")
  [ "$_m" -gt 40 ] && ok || bad "MUTANT SURVIVED (T): covers' path-list refusal is off and T2 still ran only $_m merge-bases"
fi
rm -rf "$TM"
fi

echo "prslot tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
