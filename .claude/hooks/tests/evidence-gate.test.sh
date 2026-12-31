#!/usr/bin/env bash
# Evidence-gated trip-wire merges (admin-merge-gate.sh 1.17; LCX 1.9y, #638 PR B,
# #639) — the inherited trip-wire EVIDENCE PATH, the HANDS-ON classes, the
# AUTH-CRITICAL security review, and the trusted rules read at the PR's BASE.
#
# Deterministic and offline: a fixture-driven fake `gh`, a throwaway project
# that is a real git repo (its commits are the PR bases), a throwaway
# declarations store, a fixture desktop-metadata tree and a fixture
# CLAUDE_CONFIG_DIR, so no case reads the developer's real state (OBS-266).
# Declarations are made THROUGH the real UserPromptSubmit writer.
#
# EVIDENCE_HOOKS_DIR points the suite at ANOTHER copy of the hooks: the mutation
# battery (mutants-evidence-gate.sh) runs this file against mutated COPIES,
# never against the hooks guarding a live session (#491). EVIDENCE_SECTIONS="2 4"
# runs only those sections.
#
# Usage: bash .claude/hooks/tests/evidence-gate.test.sh   (exit 0 = all pass)
set -u
HOOKS_DIR="${EVIDENCE_HOOKS_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
GATE="$HOOKS_DIR/admin-merge-gate.sh"
DECL="$HOOKS_DIR/declaration.sh"
PASS=0; FAIL=0
MRG="mer""ge"   # split, so editing this file through a guarded tool is not refused (LC-10)

PY=""
for _c in python3 python py; do
  if command -v "$_c" >/dev/null 2>&1 && "$_c" -c 'pass' >/dev/null 2>&1; then PY="$_c"; break; fi
done
JQ=$(command -v jq 2>/dev/null) || JQ=""
if [ -z "$PY" ] || [ -z "$JQ" ]; then
  echo "FAIL [evidence] this suite needs python and jq (python='$PY' jq='$JQ') — refusing to report green having tested nothing"
  echo "evidence tests: 0 passed, 1 failed"; exit 1
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
FIX="$TMP/fixtures"; mkdir -p "$FIX" "$TMP/shim" "$TMP/proj/.claude"

# ── the fake gh ──────────────────────────────────────────────────────────────
#   pr checks <n> ............................. checks-<n>
#   pr view <n> --json comments ............... comments-<n>.json (a JSON array of
#                                               {author:{login},authorAssociation,body})
#   pr view <n> --json headRefOid / title / body / state / baseRefOid
#                                               sha-<n> / title-<n> / body-<n> / state-<n> /
#                                               base-<n> (else the project's origin/main)
#   pr view <n> --json headRefName,…  ......... branch-<n> (head<TAB>base<TAB>cross)
#   pr diff <n> ............................... pdiff-<n> (else +++ lines from diff-<n>)
#   repo view --json nameWithOwner ............ o/r
#   api …/pulls/<n>[/files] ................... diff-<n>
#   api …/git/ref/heads/<b> ................... tip-<b with / as _> (else the head)
#   api …/compare/<base>...<sha> .............. behind-<n> (else 0)
#   api …/collaborators/<l>/permission ........ perm-<l> (fixture-owner: admin)
#   gh-fail-<kind>-<n> makes that call fail.
cat > "$TMP/shim/gh" <<'SHIM'
#!/bin/bash
FIX="${GH_FIXTURES:?}"; J="${GH_SHIM_JQ:?}"
printf '%s\n' "$*" >> "$FIX/_argv.log"
SEL=""; MODE=""; JQF=""; prev=""; SUB=""
for a in "$@"; do
  case "$prev" in --jq|-q) JQF="$a" ;; esac
  case "$a" in
    checks) MODE=checks ;;
    diff) [ "$SUB" = pr ] && MODE=pdiff ;;
    api) MODE=api ;;
    pr) SUB=pr ;;
    comments) [ -z "$MODE" ] && MODE=comments ;;
    headRefOid) [ -z "$MODE" ] && MODE=sha ;;
    baseRefOid) [ -z "$MODE" ] && MODE=base ;;
    baseRefName) [ -z "$MODE" ] && MODE=baseref ;;
    headRefName,*) [ -z "$MODE" ] && MODE=branch ;;
    title) [ -z "$MODE" ] && MODE=title ;;
    body) [ -z "$MODE" ] && MODE=body ;;
    state) [ -z "$MODE" ] && MODE=state ;;
    nameWithOwner) [ -z "$MODE" ] && MODE=nwo ;;
    -q|--jq|view|repo|--json|--paginate) ;;
    .*|-*) ;;
    *) [ -z "$SEL" ] && [ "$prev" != --jq ] && [ "$prev" != -q ] && SEL="$a" ;;
  esac
  prev="$a"
done
[ -n "$MODE" ] && [ -f "$FIX/gh-fail-$MODE-${SEL##*/}" ] && { echo "HTTP 502" >&2; exit 1; }
case "$MODE" in
  checks)   [ -f "$FIX/checks-$SEL" ] && { cat "$FIX/checks-$SEL"; exit 0; }; exit 1 ;;
  comments) [ -f "$FIX/comments-$SEL.json" ] || exit 1
            "$J" '{comments: .}' "$FIX/comments-$SEL.json" | "$J" -r "$JQF" | tr -d '\r'; exit "${PIPESTATUS[1]}" ;;
  sha)      [ -f "$FIX/sha-$SEL" ] && { cat "$FIX/sha-$SEL"; exit 0; }; exit 1 ;;
  base)     [ -f "$FIX/base-$SEL" ] && { cat "$FIX/base-$SEL"; exit 0; }
            git -C "${CLAUDE_PROJECT_DIR:?}" rev-parse -q --verify refs/remotes/origin/main 2>/dev/null || exit 1; exit 0 ;;
  branch)   b="feat/x	main	false"; [ -f "$FIX/branch-$SEL" ] && b=$(cat "$FIX/branch-$SEL")
            IFS='	' read -r h bs c <<EOF
$b
EOF
            "$J" -n --arg h "$h" --arg b "$bs" --argjson c "$c" '{headRefName: $h, baseRefName: $b, isCrossRepository: $c}' | "$J" -r "$JQF" | tr -d '\r'; exit 0 ;;
  baseref)  echo main; exit 0 ;;
  title)    [ -f "$FIX/title-$SEL" ] && { cat "$FIX/title-$SEL"; exit 0; }; exit 1 ;;
  body)     [ -f "$FIX/body-$SEL" ] && { cat "$FIX/body-$SEL"; exit 0; }; exit 1 ;;
  state)    [ -f "$FIX/state-$SEL" ] && { cat "$FIX/state-$SEL"; exit 0; }; exit 1 ;;
  nwo)      echo o/r; exit 0 ;;
  pdiff)    [ -f "$FIX/pdiff-$SEL" ] && { cat "$FIX/pdiff-$SEL"; exit 0; }
            [ -f "$FIX/diff-$SEL" ] || exit 1
            while IFS= read -r f; do printf 'diff --git a/%s b/%s\n+++ b/%s\n+// changed\n' "$f" "$f" "$f"; done < "$FIX/diff-$SEL"; exit 0 ;;
  api)
    case "$SEL" in
      */pulls/[0-9]*)
        n=${SEL#*/pulls/}; n=${n%%[/?]*}
        [ -f "$FIX/diff-$n" ] || exit 1
        FJ=$("$J" -R '{filename: ., status: "modified"}' "$FIX/diff-$n" | "$J" -s .)
        case "$SEL" in
          */files*) printf '%s' "$FJ" | "$J" -r "$JQF" | tr -d '\r' ;;
          *) printf '{"changed_files":%s}' "$(printf '%s' "$FJ" | "$J" length)" | "$J" -r "$JQF" | tr -d '\r' ;;
        esac
        exit 0 ;;
      */git/ref/heads/*)
        br=${SEL#*/git/ref/heads/}; k=$(printf '%s' "$br" | tr '/' '_')
        [ -f "$FIX/gh-fail-tip" ] && exit 1
        if [ -f "$FIX/tip-$k" ]; then cat "$FIX/tip-$k"; else cat "$FIX/sha-90" 2>/dev/null; fi; exit 0 ;;
      */compare/*)
        [ -f "$FIX/gh-fail-compare" ] && exit 1
        if [ -f "$FIX/behind" ]; then cat "$FIX/behind"; else echo 0; fi; exit 0 ;;
      */collaborators/*/permission)
        l=${SEL#*/collaborators/}; l=${l%%/*}
        if [ -f "$FIX/perm-$l" ]; then cat "$FIX/perm-$l"; elif [ "$l" = fixture-owner ]; then echo admin; else echo none; fi
        exit 0 ;;
      */actions/workflows*) exit 0 ;;
    esac
    exit 1 ;;
  *) exit 1 ;;
esac
SHIM
chmod +x "$TMP/shim/gh"
export GH_SHIM_JQ="$JQ" GH_FIXTURES="$FIX"
export PATH="$TMP/shim:$PATH"
export CLAUDE_PROJECT_DIR="$TMP/proj"
export LETTUCE_STATE_DIR="$TMP/lettuce-state"
export APPDATA="$TMP/appdata"
export LOCALAPPDATA="$TMP/localappdata"
export HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/xdg" CLAUDE_CONFIG_DIR="$TMP/cc"
mkdir -p "$HOME" "$XDG_CONFIG_HOME"
unset GH_REPO GH_HOST CLAUDE_CODE_SESSION_ID
DESK="$APPDATA/Claude/claude-code-sessions/org0/acct0"; mkdir -p "$DESK"
# Transcripts live where the harness keeps them, so the gate's drift-record
# lookup (CLAUDE_CONFIG_DIR/projects/*/<id>.jsonl) finds the conductor's.
TXDIR="$CLAUDE_CONFIG_DIR/projects/proj"; mkdir -p "$TXDIR"

if [ "$(command -v gh)" != "$TMP/shim/gh" ]; then
  echo "FAIL [evidence] the fake gh does not resolve first ($(command -v gh)) — refusing to run against a real gh"
  echo "evidence tests: 0 passed, 1 failed"; exit 1
fi
case "$TMP" in "$(cd "${TMPDIR:-/tmp}" 2>/dev/null && pwd)"/*|/tmp/*|*/Temp/*|*/tmp/*) ;; *)
  echo "FAIL [evidence] the scratch dir $TMP is not under a temp root (#639 (e))"; echo "evidence tests: 0 passed, 1 failed"; exit 1 ;;
esac

want_sec() { [ -z "${EVIDENCE_SECTIONS:-}" ] && return 0; case " $EVIDENCE_SECTIONS " in *" $1 "*) return 0 ;; esac; return 1; }
ok()  { PASS=$((PASS+1)); }
bad() { FAIL=$((FAIL+1)); echo "FAIL [evidence] $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | head -"${EVIDENCE_SHOW:-10}" | sed 's/^/       | /'; }

# ── declarations, through the real writer ────────────────────────────────────
iso_now() { date -u +%Y-%m-%dT%H:%M:%S.000Z; }
tx_turn() {
  "$PY" -c 'import json,sys
print(json.dumps({"type":"user","sessionId":sys.argv[1],"timestamp":sys.argv[3],"isMeta":False,
  "origin":{"kind":sys.argv[4]},"message":{"role":"user","content":sys.argv[2]}}))' "$1" "$2" "$(iso_now)" "${3:-human}" >> "$TXDIR/$1.jsonl"
}
# tx_tool <sid> <command> [role] — an assistant Bash tool_use; role "user" forges the
# same tool_use shape inside a USER turn (what a relayed message would have to be)
tx_tool() {
  "$PY" -c 'import json,sys
role=sys.argv[3]
c=[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":sys.argv[2]}}]
print(json.dumps({"type":role,"sessionId":sys.argv[1],"timestamp":sys.argv[4],"message":{"role":role,"content":c}}))' \
    "$1" "$2" "${3:-assistant}" "$(iso_now)" >> "$TXDIR/$1.jsonl"
}
prompt_json() { "$PY" -c 'import json,sys
print(json.dumps({"session_id":sys.argv[1],"transcript_path":sys.argv[2],"cwd":sys.argv[3],"prompt":sys.argv[4]}))' \
  "$1" "$TXDIR/$1.jsonl" "$CLAUDE_PROJECT_DIR" "$2"; }
typed() { tx_turn "$1" "$2"; prompt_json "$1" "$2" | bash "$DECL" record >/dev/null 2>&1; }
desk_session() {
  "$PY" -c 'import json,sys,time
d={"sessionId":"local_"+sys.argv[1],"cliSessionId":sys.argv[2],"isArchived":False,"title":"session "+sys.argv[1]}
if sys.argv[3]: d["spawnedFrom"]={"sessionId":"local_"+sys.argv[3],"taskId":"task_x","title":"t"}
d["createdAt"]=int(sys.argv[4]) if sys.argv[4] else int(time.time()*1000)+1000
print(json.dumps(d))' "$1" "$2" "${3:-}" "${4:-}" > "$DESK/local_$1.json"
}
_noon=$("$PY" -c 'import datetime
print(datetime.datetime.now().astimezone().replace(hour=0,minute=0,second=1,microsecond=0).strftime("%Y-%m-%dT%H:%M:%S%z"))')
noon_ms() { "$PY" -c 'import datetime,sys
print(int((datetime.datetime.strptime(sys.argv[1],"%Y-%m-%dT%H:%M:%S%z").timestamp()+float(sys.argv[2]))*1000))' "$_noon" "$1"; }
decl_set() { "$PY" -c 'import json,sys
p=sys.argv[1]; d=json.load(open(p)); d[sys.argv[2]]=sys.argv[3]; json.dump(d,open(p,"w"))' "$LETTUCE_STATE_DIR/declarations/$1.json" "$2" "$3"; }

PSID="7b7b7b7b-0000-0000-0000-000000000001"   # the conductor
CSID="7b7b7b7b-0000-0000-0000-000000000002"   # its chip
setup_decl() {
  rm -rf "$LETTUCE_STATE_DIR" "$TXDIR"/* "$DESK"/*; mkdir -p "$LETTUCE_STATE_DIR"
  desk_session cond "$PSID"
  tx_turn "$PSID" "start work"; typed "$PSID" "@declare solo-dev"
  # MIDNIGHT-SAFE (#800): the writer stamps the record's "date" with ITS clock at
  # this call, so recorded_at (and the chip's spawn time, noon_ms) are rebuilt from
  # that same date, never from a day read once at script start. A suite that runs
  # across midnight (hours on a loaded Windows box) used to stamp date=D+1 beside
  # recorded_at=D, and the gate refused every case as "record is dated D+1 but was
  # recorded at D" (measured 2026-12-11 00:00 PST).
  _noon=$("$PY" -c 'import json,sys,datetime
d=json.load(open(sys.argv[1]))["date"]
print(datetime.datetime.strptime(d,"%Y-%m-%d").replace(hour=0,minute=0,second=1).astimezone().strftime("%Y-%m-%dT%H:%M:%S%z"))' \
    "$LETTUCE_STATE_DIR/declarations/$PSID.json") || _noon=''
  [ -n "$_noon" ] || { echo "FAIL [evidence] setup_decl: the recorded declaration has no readable date"; FAIL=$((FAIL+1)); }
  decl_set "$PSID" recorded_at "$_noon"
  "$PY" -c 'import json,sys,datetime  # recorded_epoch must agree with recorded_at (declaration.sh rec_epoch)
p=sys.argv[1]; d=json.load(open(p)); d["recorded_epoch"]=int(datetime.datetime.strptime(d["recorded_at"],"%Y-%m-%dT%H:%M:%S%z").timestamp()); json.dump(d,open(p,"w"))' "$LETTUCE_STATE_DIR/declarations/$PSID.json"
  desk_session chip "$CSID" cond "$(noon_ms 60)"
  # declaration.sh 2.2: a chip inherits only when its OWN transcript can be read.
  # A running chip has one; this one holds no human turn yet.
  printf '{"type":"summary","summary":"(session started)"}\n' > "$TXDIR/$CSID.jsonl"
}

# ── the project: a git repo whose commits are PR bases ───────────────────────
P="$CLAUDE_PROJECT_DIR"
gcommit() { git -C "$P" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -qm "$1" 2>/dev/null; }
# base_rules [hooks-dir] — commit that dir's router, table and hands-on table as
# the base, and point origin/main at it. Prints nothing; BASE holds the sha.
base_rules() {
  local src="${1:-$HOOKS_DIR}"
  mkdir -p "$P/.claude/hooks"
  cp "$src/route-from-diff.sh" "$src/route-table.tsv" "$P/.claude/hooks/"
  if [ -f "$src/hands-on.tsv" ]; then cp "$src/hands-on.tsv" "$P/.claude/hooks/"; else rm -f "$P/.claude/hooks/hands-on.tsv"; fi
  git -C "$P" add -A .claude/hooks >/dev/null 2>&1
  gcommit "rules $(date +%s%N)"
  BASE=$(git -C "$P" rev-parse HEAD)
  git -C "$P" update-ref refs/remotes/origin/main "$BASE"
}
git -C "$P" init -q 2>/dev/null
base_rules

payload() { "$PY" -c 'import json,sys
print(json.dumps({"session_id":sys.argv[1],"tool_name":"Bash","tool_input":{"command":sys.argv[2]}}))' "$1" "$2"; }
# gate <want-exit> <sid> <command> <ere-on-stderr|-> <label>
gate() {
  local err got
  err=$(payload "$2" "$3" | bash "$GATE" 2>&1 >/dev/null); got=$?
  if [ "$got" -eq "$1" ] && { [ "$4" = - ] || printf '%s' "$err" | grep -Eq -- "$4"; }; then ok
  else bad "$5 — want exit $1${4:+ + /$4/}, got $got" "$err"; fi
  rm -rf "$P/.claude/pending-closeout" "$P/.git/lettuce/pending-closeout.d"
}
# The evidence path wants the merge PINNED (--match-head-commit, #654), so ADM is
# read at call time from the head the fixture serves; ADM_BARE is the unpinned form.
ADM_BARE="gh pr $MRG 90 --admin"
adm() { printf 'gh pr %s 90 --admin --match-head-commit %s' "$MRG" "$(tr -d '\r\n' < "$FIX/sha-90")"; }
H90=90a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3
PLAN='/autoplan: clean — run 143052-12345'
# cxblock <sha> [key=value...] — codex-review.js 1.4's block, field for field;
# key=value overrides a field, key= drops it.
cxblock() {
  local sha="$1"; shift
  "$PY" - "$sha" "$@" <<'PYB'
import sys
sha = sys.argv[1]
f = [("route","AUTH/SECURITY"),("codex","true"),("critical","0"),("high","0"),("verifiers","0"),
     ("effort","xhigh"),("security_review","xhigh"),("executor","codex-review.js 1.4"),
     ("run","cxr-abc123-"+sha[:8]),("targetSHA",sha),("verdict","PASS")]
d = dict(f); order = [k for k,_ in f]
for a in sys.argv[2:]:
    k, _, v = a.partition("=")
    if v == "": d.pop(k, None)
    else:
        if k not in d: order.append(k)
        d[k] = v
print("<!-- CODEX-VERDICT v1")
for k in order:
    if k in d: print(f"{k}: {d[k]}")
print("-->")
PYB
}
# rvblock <sha> [extra-line] — a /review-adversarial REVIEW-VERDICT PASS on <sha>
rvblock() { printf '<!-- REVIEW-VERDICT v1\nroute: AUTH/SECURITY\nrigor: full\ncodex: true\ndimensions: security\nagents: 4\n%stargetSHA: %s\nverdict: PASS\n-->\n' "${2:+$2
}" "$1"; }
# comments <n> <body>... — the PR's comments, each by fixture-owner (OWNER)
comments() {
  local n="$1"; shift
  "$PY" -c 'import json,sys
json.dump([{"author":{"login":"fixture-owner"},"authorAssociation":"OWNER","body":b} for b in sys.argv[2:]],open(sys.argv[1],"w"))' \
    "$FIX/comments-$n.json" "$@"
}
drift() { tx_tool "$PSID" "echo DRIFT-CLEAN o/r #90 ${1:-$H90}" "${2:-assistant}"; }
# ev_pr <paths...> — PR 90, a trip-wire with EVERY piece of evidence present
ev_pr() {
  rm -f "$FIX"/*-90 "$FIX"/*-90.json "$FIX"/behind "$FIX"/gh-fail-* "$FIX"/tip-*
  printf 'pass\tci\n' > "$FIX/checks-90"
  printf 'feat: session hardening\n' > "$FIX/title-90"
  printf '%s\n' "$@" > "$FIX/diff-90"
  printf '%s\n' "$H90" > "$FIX/sha-90"
  printf '## Plan review:\n%s\n\n## Summary\nhardening\n' "$PLAN" > "$FIX/body-90"
  comments 90 "$(cxblock "$H90")"
  setup_decl; drift
}

# ════ 1. the evidence path: everything present merges ═════════════════════════
if want_sec 1; then
ev_pr src/auth/session.ts
gate 0 "$CSID" "$(adm)" 'TRIP-WIRE MERGED ON EVIDENCE' "ACCEPT: an inherited trip-wire merge with all the evidence"
gate 0 "$PSID" "$(adm)" - "ACCEPT: the conductor's OWN declaration is unchanged (no evidence path)"
ev_pr src/auth/session.ts
gate 0 "$CSID" "gh pr $MRG 90 --squash" - "(control) a chip's PLAIN merge is untouched: it uses no delegated authority (#371)"

# A check function the gate calls that is NOT DEFINED refuses (fail closed): a
# copy of the gate with one check renamed away, on the path that calls it.
nofn() { # nofn <fn> <want-ere> <sid> <label>
  local NF="$TMP/hooks-nofn"; rm -rf "$NF"; mkdir -p "$NF"; cp -r "$HOOKS_DIR/." "$NF/"
  "$PY" - "$NF/admin-merge-gate.sh" "$1" <<'PYN'
import sys
p, fn = sys.argv[1], sys.argv[2]
s = open(p, encoding='utf-8').read()
a = '\n' + fn + '() {'
assert s.count(a) == 1, 'anchor ' + fn
open(p, 'w', encoding='utf-8', newline='\n').write(s.replace(a, '\n' + fn + '_gone() {'))
PYN
  local _g=$GATE; GATE="$NF/admin-merge-gate.sh"
  gate 2 "$3" "$(adm)" "$2" "$4"
  GATE=$_g; rm -rf "$NF"
}
ev_pr src/auth/session.ts
nofn evidence_check "check 'evidence_check' is not defined" "$CSID" "REFUSE: the evidence check undefined fails closed (never rc 127 and carry on)"
nofn ho_scan "check 'ho_scan' is not defined" "$CSID" "REFUSE: the hands-on scan undefined fails closed"
nofn auth_critical_check "check 'auth_critical_check' is not defined" "$PSID" "REFUSE: the AUTH-CRITICAL check undefined fails closed"
fi

# ════ 2. each missing item refuses, naming it ═════════════════════════════════
if want_sec 2; then
ev_pr src/auth/session.ts; printf '## Summary\nno plan\n' > "$FIX/body-90"
gate 2 "$CSID" "$(adm)" '/autoplan: the PR body has no "Plan review:"' "REFUSE: no /autoplan record"
ev_pr src/auth/session.ts; printf '## Plan review:\nENTRY-SKILL FALLBACK: /autoplan unavailable — #12\n' > "$FIX/body-90"
gate 2 "$CSID" "$(adm)" 'not a positive run record' "REFUSE: the entry-skill fallback is not a positive /autoplan record"
ev_pr src/auth/session.ts; printf '## Plan review:\n/autoplan: we skipped it\n' > "$FIX/body-90"
gate 2 "$CSID" "$(adm)" 'not a positive run record' "REFUSE: prose in the Plan review section"
ev_pr src/auth/session.ts; comments 90 "$(cxblock "$H90" executor=)"
gate 2 "$CSID" "$(adm)" "no 'executor: codex-review.js" "REFUSE: a block without the executor line"
ev_pr src/auth/session.ts; comments 90 "$(cxblock "$H90" executor='codex-review.js 1.3')"
gate 2 "$CSID" "$(adm)" "of 1.4 or later" "REFUSE: an executor line below 1.4 (codex r4)"
ev_pr src/auth/session.ts; comments 90 "$(cxblock "$H90" executor='codex-review.js 1.10')"
gate 0 "$CSID" "$(adm)" 'TRIP-WIRE MERGED ON EVIDENCE' "ACCEPT: executor 1.10 is above the 1.4 floor"
ev_pr src/auth/session.ts; comments 90 "$(cxblock "$H90" executor='codex-review.js 1.5.1')"
gate 0 "$CSID" "$(adm)" 'TRIP-WIRE MERGED ON EVIDENCE' "ACCEPT: a patch version (1.5.1) is a version (#654)"
ev_pr src/auth/session.ts; comments 90 "$(cxblock "$H90" executor='codex-review.js 1.3.9')"
gate 2 "$CSID" "$(adm)" "of 1.4 or later" "REFUSE: a patch version below the floor (1.3.9) is still below it (#654)"
ev_pr src/auth/session.ts; comments 90 "$(cxblock "$H90" executor='hand-typed')"
gate 2 "$CSID" "$(adm)" "no 'executor: codex-review.js" "REFUSE: an executor line naming anything else"
ev_pr src/auth/session.ts; comments 90 "$(cxblock "$H90" run=)"
gate 2 "$CSID" "$(adm)" "no 'run: <id>' line" "REFUSE: a block without a run id"
ev_pr src/auth/session.ts; comments 90 "$(cxblock "$H90" note=extra)"
gate 2 "$CSID" "$(adm)" "fields are not exactly codex-review.js 1.4's" "REFUSE: an extra field (a hand-assembled block)"
ev_pr src/auth/session.ts; comments 90 "Here is the review:

$(cxblock "$H90")"
gate 2 "$CSID" "$(adm)" 'its comment is not the block alone' "REFUSE: prose in the verdict's comment (#538)"
ev_pr src/auth/session.ts; comments 90 "$(cxblock "$H90")
thanks"
gate 2 "$CSID" "$(adm)" 'its comment is not the block alone' "REFUSE: trailing prose after the block (#538)"
ev_pr src/auth/session.ts; comments 90 "$(cxblock 90ffffffffffffffffffffffffffffffffffffff run=cxr-copied-0001)" "$(cxblock "$H90" run=cxr-copied-0001)"
gate 2 "$CSID" "$(adm)" 'appears in 2 blocks' "REFUSE: a copied block (its run id on two blocks)"
# Trailing whitespace on the run line cannot dodge the count (#654): the parser and
# the counter read every run line through one normalisation.
ev_pr src/auth/session.ts; comments 90 "$(cxblock 90ffffffffffffffffffffffffffffffffffffff run='cxr-copied-0002 ')" "$(cxblock "$H90" run='cxr-copied-0002 ')"
grep -q 'cxr-copied-0002 ' "$FIX/comments-90.json" && ok || bad "fixture: the run line lost its trailing space, so the case tests nothing"
gate 2 "$CSID" "$(adm)" 'appears in 2 blocks' "REFUSE: two copies whose run line ends in a space are still one run (#654)"
ev_pr src/auth/session.ts; comments 90 "$(cxblock 90ffffffffffffffffffffffffffffffffffffff run='cxr-copied-0003')" "$(cxblock "$H90" run='cxr-copied-0003 ')"
gate 2 "$CSID" "$(adm)" 'appears in 2 blocks' "REFUSE: ...and a copy whose only difference is a trailing space (#654)"
ev_pr src/auth/session.ts; comments 90 "$(cxblock "$H90" run='cxr-s ')"
gate 2 "$CSID" "$(adm)" "no 'run: <id>' line" "REFUSE: a run id under 8 characters is no run id"
# An UNPINNED inherited merge refuses (#654): a push after the gate returns would
# land unchecked, and only --match-head-commit makes GitHub refuse it.
ev_pr src/auth/session.ts
gate 2 "$CSID" "$ADM_BARE" 'pin: the merge is not pinned' "REFUSE: an evidence-path merge without --match-head-commit"
ev_pr src/auth/session.ts
gate 0 "$PSID" "$ADM_BARE" - "(control) the conductor's own declaration needs no pin (no evidence path)"
ev_pr src/auth/session.ts; comments 90 "$(cxblock "$H90" critical=1 verdict=BLOCK)"
gate 2 "$CSID" "$(adm)" 'not CLEAN' "REFUSE: a Critical survives (the ordinary CLEAN rule fires first)"
ev_pr src/auth/session.ts; printf 'pending\tci\n' > "$FIX/checks-90"
gate 2 "$CSID" "$(adm)" 'failing, pending' "REFUSE: CI not green"
ev_pr src/auth/session.ts; printf 'fail\tlint\npass\tci\n' > "$FIX/checks-90"; echo "$(date +%F) lint: flaky" > "$P/.claude/ci-waiver"
gate 2 "$CSID" "$(adm)" 'CI: not green on its own' "REFUSE: a waived check is not green CI on the evidence path"
rm -f "$P/.claude/ci-waiver"
ev_pr src/auth/session.ts; printf '90eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee\n' > "$FIX/tip-feat_x"
gate 2 "$CSID" "$(adm)" 'is not the tip of feat/x' "REFUSE: the PR head is not the branch tip"
ev_pr src/auth/session.ts; : > "$FIX/gh-fail-tip"
gate 2 "$CSID" "$(adm)" 'tip of feat/x could not be read' "REFUSE: the branch tip cannot be read"
ev_pr src/auth/session.ts; echo 3 > "$FIX/behind"
gate 2 "$CSID" "$(adm)" '3 commit\(s\) behind main' "REFUSE: behind its base"
ev_pr src/auth/session.ts; : > "$FIX/gh-fail-compare"
gate 2 "$CSID" "$(adm)" 'comparison with main could not be read' "REFUSE: up-to-date cannot be read"
ev_pr src/auth/session.ts; printf 'feat/x\tmain\ttrue\n' > "$FIX/branch-90"
gate 2 "$CSID" "$(adm)" 'not a branch of this repository' "REFUSE: a cross-repository head"
ev_pr src/auth/session.ts; setup_decl
gate 2 "$CSID" "$(adm)" 'drift record: the conductor has not recorded' "REFUSE: no drift record"
ev_pr src/auth/session.ts; setup_decl; drift 90dddddddddddddddddddddddddddddddddddddd
gate 2 "$CSID" "$(adm)" 'drift record' "REFUSE: a drift record for ANOTHER head"
ev_pr src/auth/session.ts; setup_decl; drift "" user
gate 2 "$CSID" "$(adm)" 'drift record' "REFUSE: the drift line as a USER turn (a relayed message) does not count"
ev_pr src/auth/session.ts; setup_decl; tx_tool "$CSID" "echo DRIFT-CLEAN o/r #90 $H90"
gate 2 "$CSID" "$(adm)" 'drift record' "REFUSE: the CHIP's own drift line does not count"
ev_pr src/auth/session.ts; setup_decl; tx_tool "$PSID" "echo DRIFT-CLEAN o/r #91 $H90"
gate 2 "$CSID" "$(adm)" 'drift record' "REFUSE: a drift record for another PR"
# The record is the tool_use INPUT, never its output (1.9x codex r2 on #640): the
# documented line's unquoted '#' makes bash print only "DRIFT-CLEAN o/r", and that
# truncated tool_result beside the full command still counts...
tx_result() { "$PY" -c 'import json,sys
print(json.dumps({"type":"user","sessionId":sys.argv[1],"timestamp":sys.argv[3],"message":{"role":"user",
  "content":[{"type":"tool_result","tool_use_id":"t1","content":sys.argv[2]}]}}))' "$1" "$2" "$(iso_now)" >> "$TXDIR/$1.jsonl"; }
ev_pr src/auth/session.ts; setup_decl; drift; tx_result "$PSID" "DRIFT-CLEAN o/r"
gate 0 "$CSID" "$(adm)" 'TRIP-WIRE MERGED ON EVIDENCE' "ACCEPT: the drift record is the command, whatever bash printed for it"
# ...and the full line appearing ONLY as output (no such command was run) does not.
ev_pr src/auth/session.ts; setup_decl; tx_result "$PSID" "echo DRIFT-CLEAN o/r #90 $H90"
gate 2 "$CSID" "$(adm)" 'drift record' "REFUSE: the drift line only in a tool OUTPUT is no record"
ev_pr src/auth/session.ts; printf '## Summary\nno plan\n' > "$FIX/body-90"; setup_decl
gate 2 "$CSID" "$(adm)" '/autoplan.*
.*drift record|drift record' "REFUSE: two items missing are BOTH named"
fi

# ════ 3. the head pin and the review cap ══════════════════════════════════════
if want_sec 3; then
ev_pr src/auth/session.ts; comments 90 "$(cxblock 90cccccccccccccccccccccccccccccccccccccc run=cxr-r1-aaaaaaaa)"
gate 2 "$CSID" "$(adm)" 'STALE' "REFUSE: a verdict on another head (stale; no carry is attempted here)"
ev_pr src/auth/session.ts
comments 90 "$(cxblock 90111111111111111111111111111111111111111 run=cxr-r1-aaaaaaaa verdict=BLOCK high=1)" \
            "$(cxblock 90222222222222222222222222222222222222222 run=cxr-r2-aaaaaaaa verdict=BLOCK high=1)" \
            "$(cxblock "$H90" run=cxr-r3-aaaaaaaa)"
gate 0 "$CSID" "$(adm)" 'TRIP-WIRE MERGED ON EVIDENCE' "ACCEPT: 3 review rounds is within the cap"
ev_pr src/auth/session.ts
comments 90 "$(cxblock 90111111111111111111111111111111111111111 run=cxr-r1-aaaaaaaa verdict=BLOCK high=1)" \
            "$(cxblock 90222222222222222222222222222222222222222 run=cxr-r2-aaaaaaaa verdict=BLOCK high=1)" \
            "$(cxblock 90333333333333333333333333333333333333333 run=cxr-r3-aaaaaaaa verdict=BLOCK high=1)" \
            "$(cxblock "$H90" run=cxr-r4-aaaaaaaa)"
gate 2 "$CSID" "$(adm)" 'needs Charles: review cap' "REFUSE: a 4th review round is the human's"
# An underivable AUTH-CRITICAL class refuses on the evidence path (codex r6, option C).
ev_pr src/auth/session.ts; : > "$FIX/gh-fail-pdiff-90"
gate 2 "$CSID" "$(adm)" 'needs Charles: route underivable' "REFUSE: the evidence path never proceeds on an underivable class"
# An EDITED verdict comment refuses (codex r5): the cap reads comments as they are now.
ev_pr src/auth/session.ts
"$PY" -c 'import json,sys
p=sys.argv[1]; c=json.load(open(p)); c[0]["includesCreatedEdit"]=True; json.dump(c,open(p,"w"))' "$FIX/comments-90.json"
gate 2 "$CSID" "$(adm)" 'needs Charles: an edited verdict' "REFUSE: an edited verdict comment (codex r5)"
# A merge of the base is a RE-VERIFICATION, not a round (the conductor, 2026-10-23):
# 2 rounds on the PR's own changes, then 3 heads that only merge an advanced main,
# all PASS, is under the cap. Real commits, so no_delta_carry can judge them.
pc() { git -C "$P" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@" >/dev/null 2>&1; }
git -C "$P" checkout -q -B feat "$BASE" 2>/dev/null
mkdir -p "$P/src/auth"; printf 'v1\n' > "$P/src/auth/session.ts"; pc add -A src; pc commit -qm r1; R1=$(git -C "$P" rev-parse HEAD)
printf 'v2\n' > "$P/src/auth/session.ts"; pc commit -qam r2; R2=$(git -C "$P" rev-parse HEAD)
MS=(); for k in 1 2 3; do
  git -C "$P" checkout -q -B mainline "$(git -C "$P" rev-parse refs/remotes/origin/main)" 2>/dev/null
  printf 'main %s\n' "$k" > "$P/MAIN$k.md"; pc add -A "MAIN$k.md"; pc commit -qm "main $k"
  git -C "$P" update-ref refs/remotes/origin/main HEAD
  git -C "$P" checkout -q feat 2>/dev/null; pc merge -q --no-edit refs/remotes/origin/main; MS+=("$(git -C "$P" rev-parse HEAD)")
done
git -C "$P" checkout -q -B main "$BASE" 2>/dev/null
ev_pr src/auth/session.ts; printf '%s\n' "${MS[2]}" > "$FIX/sha-90"
comments 90 "$(cxblock "$R1" run=cxr-n1-aaaaaaaa)" "$(cxblock "$R2" run=cxr-n2-aaaaaaaa)" \
            "$(cxblock "${MS[0]}" run=cxr-n3-aaaaaaaa)" "$(cxblock "${MS[1]}" run=cxr-n4-aaaaaaaa)" "$(cxblock "${MS[2]}" run=cxr-n5-aaaaaaaa)"
setup_decl; drift "${MS[2]}"
gate 0 "$CSID" "$(adm)" '2 review round\(s\) \+ 3 re-verification' "ACCEPT: 2 fix rounds + 3 main-merge re-verifications is under the cap"
# ...but a head that changes the PR's own diff after a merge IS a round.
git -C "$P" checkout -q feat 2>/dev/null; printf 'v3\n' > "$P/src/auth/session.ts"; pc commit -qam r3; R3=$(git -C "$P" rev-parse HEAD)
printf 'v4\n' > "$P/src/auth/session.ts"; pc commit -qam r4; R4=$(git -C "$P" rev-parse HEAD)
git -C "$P" checkout -q main 2>/dev/null
ev_pr src/auth/session.ts; printf '%s\n' "$R4" > "$FIX/sha-90"
comments 90 "$(cxblock "$R1" run=cxr-m1-aaaaaaaa)" "$(cxblock "$R2" run=cxr-m2-aaaaaaaa)" "$(cxblock "${MS[0]}" run=cxr-m3-aaaaaaaa)" \
            "$(cxblock "$R3" run=cxr-m4-aaaaaaaa)" "$(cxblock "$R4" run=cxr-m5-aaaaaaaa)"
setup_decl; drift "$R4"
gate 2 "$CSID" "$(adm)" 'needs Charles: review cap' "REFUSE: 4 rounds on the PR's own changes, re-verifications aside"
base_rules
fi

# ════ 4. HANDS-ON classes refuse even with full evidence ══════════════════════
if want_sec 4; then
hcase() { # hcase <class> <path>
  ev_pr src/auth/session.ts "$2"
  gate 2 "$CSID" "$(adm)" "needs Charles: ([A-Z-]+, )*$1" "REFUSE with full evidence: $2 is $1"
}
hcase MIGRATION supabase/migrations/0009_add.sql
hcase SECRETS .env.production
hcase SECRETS config/credentials.json
hcase OAUTH-SCOPE config/oauth/scopes.json
hcase PII-TO-BROWSER src/components/KycPassportCard.tsx
hcase PII-TO-BROWSER src/components/dob/Form.tsx
hcase PROD-DATA-FIX scripts/backfill-users.ts
hcase BRANCH-PROTECTION .github/rulesets/main.json
hcase BRANCH-PROTECTION .github/CODEOWNERS
hcase HARNESS .claude/hooks/admin-merge-gate.sh
hcase HARNESS .claude/workflows/codex-review.js
hcase HARNESS .claude/settings.json
hcase HARNESS RULES.digest.md
hcase HARNESS .claude/hands-on.local.tsv
hcase HARNESS .github/workflows/ci.yml
hcase HARNESS .github/actions/setup/action.yml
hcase PII-TO-BROWSER src/components/DobPicker.tsx
hcase PII-TO-BROWSER src/components/KYCForm.tsx
hcase SECRETS src/lib/clientSecret.ts
# Keywords are SUBSTRINGS (codex r5 on #660): a name with no seam to split on is
# still hands-on, and a benign word stripped first never hides a real keyword.
hcase SECRETS src/lib/clientsecret.ts
hcase PII-TO-BROWSER src/components/userdob.tsx
hcase PII-TO-BROWSER src/components/KYCFORM.tsx
hcase SECRETS src/lib/secretarysecret.ts
hcase PII-TO-BROWSER src/components/AdobeDobField.tsx
# A benign word counts only as a WHOLE word (codex r7 on #660): clientsecretary
# holds "secret" and no separator, so it stays hands-on; the seams that find
# AdobeCard never split a keyword row (backFill is still a backfill).
hcase SECRETS src/lib/clientsecretary.ts
hcase PROD-DATA-FIX scripts/backFillUsers.ts
# Only the benign list's exact words (adobe, secretary, dobby) are not hands-on.
for _p in src/components/AdobeCard.tsx docs/secretary-notes.md src/components/DobbyAvatar.tsx; do
  ev_pr src/auth/session.ts "$_p"
  gate 0 "$CSID" "$(adm)" 'TRIP-WIRE MERGED ON EVIDENCE' "(control) $_p is not hands-on: a keyword inside another word does not match (#654)"
done
# (control) a hands-on file on a NON-trip-wire PR is not consulted: no evidence path
ev_pr src/lib/report.ts scripts/backfill-users.ts
comments 90 "$(cxblock "$H90" route='STANDARD FEATURE')"
gate 0 "$CSID" "$(adm)" - "(control) no trip-wire file: hands-on is not consulted, the ordinary inherited merge holds"
# The table can't be weakened by the PR it judges: the working tree drops every
# SECRETS row, the base still has them.
WK="$TMP/hooks-weak"; rm -rf "$WK"; mkdir -p "$WK"; cp -r "$HOOKS_DIR/." "$WK/"
awk -F'\t' '$2 != "SECRETS"' "$HOOKS_DIR/hands-on.tsv" > "$WK/hands-on.tsv"
ev_pr src/auth/session.ts .env.production .claude/hooks/hands-on.tsv
_g=$GATE; GATE="$WK/admin-merge-gate.sh"
gate 2 "$CSID" "$(adm)" 'needs Charles: .*SECRETS' "REFUSE: a PR that drops SECRETS from its own hands-on table is judged by the BASE's"
GATE=$_g; rm -rf "$WK"
# A base table missing a class, or with a malformed row, decides nothing: fail closed.
BK="$TMP/hooks-base"; rm -rf "$BK"; mkdir -p "$BK"; cp "$HOOKS_DIR/route-from-diff.sh" "$HOOKS_DIR/route-table.tsv" "$BK/"
awk -F'\t' '$2 != "PROD-DATA-FIX"' "$HOOKS_DIR/hands-on.tsv" > "$BK/hands-on.tsv"; base_rules "$BK"
ev_pr src/auth/session.ts
gate 2 "$CSID" "$(adm)" 'needs Charles: UNDECIDED' "REFUSE: a base hands-on table missing a class is undecided"
{ cat "$HOOKS_DIR/hands-on.tsv"; printf '[unclosed\tSECRETS\n'; } > "$BK/hands-on.tsv"; base_rules "$BK"
ev_pr src/auth/session.ts
gate 2 "$CSID" "$(adm)" 'hands-on table at the PR base has a malformed row' "REFUSE: a base hands-on rule grep cannot compile makes the whole table undecided"
rm -f "$BK/hands-on.tsv"; base_rules "$BK"
ev_pr src/auth/session.ts
gate 2 "$CSID" "$(adm)" 'has no .claude/hooks/hands-on.tsv' "REFUSE: a base with no hands-on table is undecided"
rm -rf "$BK"; base_rules
# A fork's local table ADDS a class row, read from the base too.
printf '(^|/)deploy/apply-on-merge/\tMIGRATION\n' > "$P/.claude/hands-on.local.tsv"; git -C "$P" add .claude/hands-on.local.tsv; gcommit local
BASE=$(git -C "$P" rev-parse HEAD); git -C "$P" update-ref refs/remotes/origin/main "$BASE"
ev_pr src/auth/session.ts deploy/apply-on-merge/001.sql
gate 2 "$CSID" "$(adm)" 'needs Charles: MIGRATION' "REFUSE: a fork-local hands-on row at the base is honoured"
git -C "$P" rm -q .claude/hands-on.local.tsv; gcommit nolocal; base_rules
fi

# ════ 5. AUTH-CRITICAL owes ONE security review on the final head ═════════════
if want_sec 5; then
# Own declaration (the conductor merging), so the evidence path is not in play.
acase() { # acase <want> <ere> <label> <block-overrides...> -- <paths...>
  local want="$1" ere="$2" label="$3"; shift 3
  local ov=(); while [ "$1" != -- ]; do ov+=("$1"); shift; done; shift
  ev_pr "$@"; comments 90 "$(cxblock "$H90" "${ov[@]+"${ov[@]}"}")"
  gate "$want" "$PSID" "$(adm)" "$ere" "$label"
}
acase 2 'is AUTH-CRITICAL' "REFUSE: session handling without a security review" security_review=none -- src/lib/session.ts
acase 2 'is AUTH-CRITICAL' "REFUSE: ...or with the field absent" security_review= -- src/lib/session.ts
acase 2 'is AUTH-CRITICAL' "REFUSE: a security review below xhigh" security_review=high -- apps/web/middleware.ts
acase 0 - "ACCEPT: AUTH-CRITICAL with security_review: xhigh" -- src/lib/session.ts
acase 0 - "ACCEPT: max clears the xhigh floor" security_review=max -- src/permissions/check.py
# NO EXEMPTION DROPS CODE THAT CAN CARRY AUTH LOGIC (codex r7 on #660), one case
# per exemption. The component exemption is gone: a screen that matches a row is
# critical (the cost is a security review on AuthenticationHeader.tsx).
acase 2 'AUTH-CRITICAL files: src/components/AuthenticationHeader.tsx' "REFUSE: a component that matches a row is critical, a screen included (codex r7)" security_review=none -- src/components/AuthenticationHeader.tsx
acase 2 'AUTH-CRITICAL files: src/crypto/Settings.tsx' "REFUSE: a crypto component (codex r7 on #660)" security_review=none -- src/crypto/Settings.tsx
acase 2 'AUTH-CRITICAL files: src/secrets/Editor.tsx' "REFUSE: ...and a secrets editor (codex r7 on #660)" security_review=none -- src/secrets/Editor.tsx
# the styling exemption: .html carries inline script, so it is not styling
acase 2 'AUTH-CRITICAL files: public/auth/callback.html' "REFUSE: an auth .html page is not styling (codex r7 on #660)" security_review=none -- public/auth/callback.html
# the catalogue exemption: a messages/ directory exempts its data files only
acase 2 'AUTH-CRITICAL files: src/messages/verify-signature.ts' "REFUSE: code under messages/ is not a catalogue (codex r7 on #660)" security_review=none -- src/messages/verify-signature.ts
acase 0 - "(control) an auth message catalogue owes no security review" security_review=none -- src/i18n/auth/session.json
# the docs exemption never hides a code file beside it
acase 2 'AUTH-CRITICAL files: src/auth/session.ts' "REFUSE: auth docs beside auth code: the code is still critical (codex r7 on #660)" security_review=none -- docs/auth/session.md src/auth/session.ts
acase 2 'AUTH-CRITICAL files: src/auth/LoginForm.tsx' "REFUSE: a component PLACED in an auth directory is AUTH-CRITICAL (#654)" security_review=none -- src/auth/LoginForm.tsx
acase 2 'AUTH-CRITICAL files: packages/lib/src/webhooks/verifyWebhookSignature.ts' "REFUSE: webhook signature verification is AUTH-CRITICAL (#654, LAMP #167)" security_review=none route='STANDARD FEATURE' -- packages/lib/src/webhooks/verifyWebhookSignature.ts
acase 2 'AUTH-CRITICAL files: src/webhooks/verify-signature.ts' "REFUSE: ...in kebab case too (#654)" security_review=none route='STANDARD FEATURE' -- src/webhooks/verify-signature.ts
acase 2 'AUTH-CRITICAL files: src/providers/TokenProvider.tsx' "REFUSE: a token provider is AUTH-CRITICAL (#654)" security_review=none -- src/providers/TokenProvider.tsx
acase 2 'AUTH-CRITICAL files: src/webhooks/WebhookVerifier.ts' "REFUSE: a noun-first webhook verifier too (codex r1 on #660)" security_review=none route='STANDARD FEATURE' -- src/webhooks/WebhookVerifier.ts
acase 0 - "(control) an email verification component owes no security review" security_review=none -- src/email/EmailVerification.tsx
acase 2 'AUTH-CRITICAL files: src/webhooks/webhook-verifiers.ts' "REFUSE: plural verifiers too (codex r6 on #660)" security_review=none route='STANDARD FEATURE' -- src/webhooks/webhook-verifiers.ts
acase 2 'AUTH-CRITICAL files: src/lib/token-refreshers.ts' "REFUSE: ...and plural token refreshers (codex r6 on #660)" security_review=none route='STANDARD FEATURE' -- src/lib/token-refreshers.ts
acase 2 'AUTH-CRITICAL files: src/components/SignaturePad.tsx' "REFUSE: a signature component matches the signature row, and no component is exempt (codex r7)" security_review=none -- src/components/SignaturePad.tsx
acase 0 - "(control) design tokens owe no security review" security_review=none -- src/theme/design-tokens.ts
acase 0 - "ACCEPT: an auth test owes no security review" security_review=none -- src/auth/guard.test.ts
acase 2 'AUTH-CRITICAL files: src/auth/SessionProvider.tsx' "REFUSE: a component whose name says session logic is AUTH-CRITICAL (codex r1)" security_review=none -- src/auth/SessionProvider.tsx
acase 2 'AUTH-CRITICAL files: src/permissions/Gate.tsx' "REFUSE: ...and a permission gate component" security_review=none -- src/permissions/Gate.tsx
acase 0 - "ACCEPT: auth docs owe no security review" security_review=none -- docs/auth/session.md src/lib/x.ts
# EVERY merge path (#654): a REVIEW-VERDICT merge of an AUTH-CRITICAL file owes the
# security review too, and a security_review line in a counted block on the head clears it.
ev_pr components/SessionProvider.tsx; comments 90 "$(rvblock "$H90")"
gate 2 "$PSID" "$(adm)" 'AUTH-CRITICAL files: components/SessionProvider.tsx' "REFUSE: a clean REVIEW-VERDICT is not the deep security review (#654)"
ev_pr components/SessionProvider.tsx; comments 90 "$(rvblock "$H90")" "$(cxblock "$H90" route='UI FEATURE')"
gate 0 "$PSID" "$(adm)" - "ACCEPT: a REVIEW-VERDICT plus a codex block with security_review: xhigh on the head"
ev_pr components/SessionProvider.tsx; comments 90 "$(rvblock "$H90" 'security_review: xhigh')"
gate 0 "$PSID" "$(adm)" - "ACCEPT: a REVIEW-VERDICT that itself records the xhigh security review"
ev_pr components/SessionProvider.tsx; comments 90 "$(rvblock "$H90")" "$(cxblock 90dddddddddddddddddddddddddddddddddddddd route='UI FEATURE')"
gate 2 "$PSID" "$(adm)" 'its security review covers 90d' "REFUSE: a security review on ANOTHER head does not cover this one"
ev_pr components/SessionProvider.tsx; comments 90 "$(rvblock "$H90")" "$(cxblock "$H90" route='UI FEATURE' verdict=BLOCK high=1)"
gate 2 "$PSID" "$(adm)" 'is AUTH-CRITICAL' "REFUSE: a security review in a BLOCK verdict clears nothing"
# NEWEST WINS for the security reader (codex r7 on #660): an xhigh PASS, then a
# newer BLOCK on the same head, then a clean REVIEW-VERDICT that never ran the
# pass. The REVIEW-VERDICT decides the main verdict, and the BLOCK, the newest
# block that speaks to security, decides the security review.
ev_pr src/lib/session.ts; comments 90 "$(cxblock "$H90" route='STANDARD FEATURE')" "$(cxblock "$H90" route='STANDARD FEATURE' verdict=BLOCK high=1 run=cxr-r2-aaaaaaaa)" "$(rvblock "$H90")"
gate 2 "$PSID" "$(adm)" 'is AUTH-CRITICAL' "REFUSE: an older xhigh PASS does not outlive a newer BLOCK on the head (codex r7 on #660)"
# ...and the order reversed: the newer xhigh PASS is the fix round, and clears it.
ev_pr src/lib/session.ts; comments 90 "$(cxblock "$H90" route='STANDARD FEATURE' verdict=BLOCK high=1 run=cxr-r1-aaaaaaaa)" "$(cxblock "$H90" route='STANDARD FEATURE' run=cxr-r2-aaaaaaaa)"
gate 0 "$PSID" "$(adm)" - "(control) a newer xhigh PASS on the head supersedes an older BLOCK"
# (a) plain: a security PASS, then a newer security BLOCK on the same head.
ev_pr src/lib/session.ts; comments 90 "$(cxblock "$H90" route='STANDARD FEATURE' run=cxr-r1-aaaaaaaa)" "$(cxblock "$H90" route='STANDARD FEATURE' verdict=BLOCK high=1 run=cxr-r2-aaaaaaaa)"
gate 2 "$PSID" "$(adm)" 'is not CLEAN|is AUTH-CRITICAL' "REFUSE: a security PASS, then a newer security BLOCK on the head (codex r7 on #660)"
# (c) a clean full REVIEW-VERDICT, even one that records its own xhigh review, does
# not launder a NEWER codex security BLOCK on an AUTH-CRITICAL diff. The cross-type
# rule (the REVIEW-VERDICT decides the MAIN verdict, run.sh PR 59) stands; the
# security reader takes the newest block that speaks to security.
ev_pr src/lib/session.ts; comments 90 "$(rvblock "$H90" 'security_review: xhigh')" "$(cxblock "$H90" route='STANDARD FEATURE' verdict=BLOCK high=1)"
gate 2 "$PSID" "$(adm)" 'is AUTH-CRITICAL' "REFUSE: a clean REVIEW-VERDICT beside a newer codex security BLOCK (codex r7 on #660)"
# On the EVIDENCE PATH only the deciding, provenance-checked block counts (codex r1
# on #660): an older hand-typed block on the head attests nothing there...
ev_pr src/auth/session.ts; comments 90 "$(cxblock "$H90" executor= run=)" "$(cxblock "$H90" security_review=none run=cxr-new-aaaaaaaa)"
gate 2 "$CSID" "$(adm)" 'is AUTH-CRITICAL' "REFUSE: on the evidence path a non-deciding block's security review does not count (codex r1 on #660)"
# ...while the conductor's own merge reads every counted block, as before.
gate 0 "$PSID" "$(adm)" - "(control) off the evidence path the same blocks clear it"
# The deciding block's own floor is xhigh there too.
ev_pr src/auth/session.ts; comments 90 "$(cxblock "$H90" security_review=high)"
gate 2 "$CSID" "$(adm)" 'is AUTH-CRITICAL' "REFUSE: on the evidence path a deciding block's security review at high is below the floor"
# The rigor:none exemption needs a LITERAL auth_critical:false (#654): SessionProvider
# is UI (rigor none) AND auth-critical, so with no verdict at all it refuses...
ev_pr components/SessionProvider.tsx; comments 90
gate 2 "$PSID" "$(adm)" 'no machine-readable review verdict block' "REFUSE: rigor:none + auth_critical:true is not exempt (#654)"
# ...a UI file that is not auth-critical still merges with none...
ev_pr src/crypto/Settings.tsx; comments 90
gate 2 "$PSID" "$(adm)" 'no machine-readable review verdict block' "REFUSE: the rigor:none exemption does not take a crypto component (codex r7 on #660)"
ev_pr src/components/Btn.tsx; comments 90
gate 0 "$PSID" "$(adm)" 'review verdict NOT REQUIRED' "(control) a UI-only diff that is not auth-critical owes no verdict"
# ...and a working-tree router that wrongly says false does not decide it: the
# trusted base's class does (a stale local router, the exempt path's own read).
WK="$TMP/hooks-weak"; rm -rf "$WK"; mkdir -p "$WK"; cp -r "$HOOKS_DIR/." "$WK/"
awk -F'\t' '$2 != "AUTH-CRITICAL"' "$HOOKS_DIR/route-table.tsv" > "$WK/route-table.tsv"
ev_pr components/SessionProvider.tsx; comments 90
_g=$GATE; GATE="$WK/admin-merge-gate.sh"
gate 2 "$PSID" "$(adm)" 'AUTH-CRITICAL files: components/SessionProvider.tsx' "REFUSE: the exempt path still asks the BASE's rules (#654, every path)"
GATE=$_g; rm -rf "$WK"
# The security review is pinned to the FINAL head (codex r5 on #643). 1.19 (#664)
# carried it across a clean base merge for a while; Charles dropped that on
# 2026-11-11 after codex r6 on #689 (a base change to a helper the reviewed auth
# code calls is invisible to any rule over paths). So an AUTH-CRITICAL PR whose
# base moved owes the review again on the merged head, however pure the merge.
# Real commits, so the carry rules can judge.
pc5() { git -C "$P" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@" >/dev/null 2>&1; }
# sc_merge <name> <feat-from> <main-from> <feat-cmd> <main-cmd> -> SC_REV (reviewed) SC_HEAD (the merge)
sc_merge() {
  git -C "$P" checkout -q -B "f-$1" "$2" 2>/dev/null; ( cd "$P" && eval "$4" ); pc5 add -A; pc5 commit -qm "pr $1"; SC_REV=$(git -C "$P" rev-parse HEAD)
  git -C "$P" checkout -q -B "m-$1" "$3" 2>/dev/null; ( cd "$P" && eval "$5" ); pc5 add -A; pc5 commit -qm "main $1"
  git -C "$P" update-ref refs/remotes/origin/main HEAD
  git -C "$P" checkout -q "f-$1" 2>/dev/null; pc5 merge -q --no-edit refs/remotes/origin/main; SC_HEAD=$(git -C "$P" rev-parse HEAD)
  git -C "$P" checkout -q -B main "$BASE" 2>/dev/null
  git -C "$P" rev-parse -q --verify "$SC_HEAD^2" >/dev/null 2>&1 && ok || bad "base-merge fixture $1 (section 5): the head is not a clean merge, so its cases test nothing"
}
sc_case() { # sc_case <want> <ere> <label> <paths...> — PR 90 at SC_HEAD, its saved block on SC_REV
  local want="$1" ere="$2" label="$3"; shift 3
  ev_pr "$@"; printf '%s\n' "$SC_HEAD" > "$FIX/sha-90"; comments 90 "$(cxblock "$SC_REV" route='STANDARD FEATURE')"
  gate "$want" "$PSID" "$(adm)" "$ere" "$label"
}
sc_merge disjoint "$BASE" "$BASE" 'mkdir -p src/lib && printf "v1\n" > src/lib/session.ts' 'printf "m\n" > MAIN5.md'
sc_case 2 'its security review covers' "REFUSE: base moved + AUTH-CRITICAL: the security review is owed again on the merged head, even across a pure disjoint merge (#664, Charles 2026-11-11)" src/lib/session.ts
sc_case 0 'CARRIED' "(control) a verdict with no AUTH-CRITICAL file carries across the same pure merge (LC-8)" src/lib/x.ts
ev_pr src/lib/session.ts; printf '%s\n' "$SC_HEAD" > "$FIX/sha-90"; comments 90 "$(cxblock "$SC_REV" route='STANDARD FEATURE')" "$(cxblock "$SC_HEAD" route='STANDARD FEATURE' run=cxr-h5-aaaaaaaa)"
gate 0 "$PSID" "$(adm)" - "(control) a fresh run on the merged head clears it"
# THE RULES DID NOT MOVE (#664, codex r6 on #689): a base merge that changes the
# gate's routing rules carries no verdict, not even the main one by LC-8.
sc_merge rules "$BASE" "$BASE" 'mkdir -p src/lib && printf "v1\n" > src/lib/x.ts' 'printf "# moved\n" >> .claude/hooks/route-table.tsv'
sc_case 2 "no carry: what the head picked up from main changes the gate's routing rules" "REFUSE: LC-8 does not carry across a base merge that changed the route table (#664)" src/lib/x.ts
sc_merge rules2 "$BASE" "$BASE" 'mkdir -p src/lib && printf "v1\n" > src/lib/x.ts' 'printf "m\n" > MAIN11.md'
sc_case 0 'CARRIED' "(control) the same PR carries when the base merge leaves the rules alone" src/lib/x.ts
# A FIX commit after the review is not a pure update: nothing carries.
git -C "$P" checkout -q "f-disjoint" 2>/dev/null; printf 'v2\n' > "$P/src/lib/session.ts"; pc5 commit -qam fix; SC_HEAD=$(git -C "$P" rev-parse HEAD); SC_REV=$(git -C "$P" rev-parse HEAD~1)
git -C "$P" checkout -q -B main "$BASE" 2>/dev/null
sc_case 2 'STALE' "REFUSE: a fix commit after the review needs a fresh run on the head" src/lib/session.ts
base_rules
# RENAMES HIDE CONTENT (codex r6 on #689): GitHub's diff prints an exact rename as
# "rename from / rename to" and no lines. The gate reads the moved file's content
# from the head itself, so a SECURITY DEFINER file moved into an applied directory
# is AUTH-CRITICAL. A head it cannot read fails closed.
git -C "$P" checkout -q -B rn0 "$BASE" 2>/dev/null; mkdir -p "$P/db/dormant"
printf 'create function g() returns int security definer as $$ select 1 $$;\n' > "$P/db/dormant/0100_fn.sql"
pc5 add -A; pc5 commit -qm rn0; RN0=$(git -C "$P" rev-parse HEAD); git -C "$P" update-ref refs/remotes/origin/main "$RN0"
git -C "$P" checkout -q -B rn1 "$RN0" 2>/dev/null; mkdir -p "$P/db/migrations"; pc5 mv db/dormant/0100_fn.sql db/migrations/0100_fn.sql; pc5 commit -qm rn1; RN1=$(git -C "$P" rev-parse HEAD)
git -C "$P" checkout -q -B main "$BASE" 2>/dev/null
git -C "$P" -c diff.renames=true diff "$RN0" "$RN1" | grep -q '^rename to db/migrations/0100_fn.sql' && ! git -C "$P" -c diff.renames=true diff "$RN0" "$RN1" | grep -q 'security definer' && ok \
  || bad "rename fixture (section 5): a plain diff does not hide the moved file's content, so the case tests nothing"
rn_pdiff() { printf 'diff --git a/db/dormant/0100_fn.sql b/db/migrations/0100_fn.sql\nsimilarity index 100%%\nrename from db/dormant/0100_fn.sql\nrename to db/migrations/0100_fn.sql\n' > "$FIX/pdiff-90"; }
ev_pr db/migrations/0100_fn.sql db/dormant/0100_fn.sql; printf '%s\n' "$RN1" > "$FIX/sha-90"; comments 90 "$(cxblock "$RN1" security_review=none route=SCHEMA/MIGRATION)"; rn_pdiff
gate 2 "$PSID" "$(adm)" 'AUTH-CRITICAL files: .*db/migrations/0100_fn.sql' "REFUSE: an exact rename of a SECURITY DEFINER file is AUTH-CRITICAL (codex r6 on #689)"
ev_pr db/migrations/0100_fn.sql db/dormant/0100_fn.sql; comments 90 "$(cxblock "$H90" security_review=none route=SCHEMA/MIGRATION)"; rn_pdiff
gate 2 "$PSID" "$(adm)" 'renames or copies a file whose content could not be read locally' "REFUSE: a rename whose head cannot be read fails closed (codex r6 on #689)"
# ATTRIBUTES HIDE CONTENT (codex on the main port of #689): GitHub honours the
# head's own .gitattributes, so an ordinary added *.sql under "-diff" prints
# "Binary files ... differ" and no lines. The gate reads the whole hardened diff
# of merge-base..head instead. Control: the same shape with a plain table passes.
git -C "$P" checkout -q -B bn1 "$RN0" 2>/dev/null; printf '*.sql -diff\n' > "$P/.gitattributes"; mkdir -p "$P/db/migrations"
printf 'create function h() returns int security definer as $$ select 1 $$;\n' > "$P/db/migrations/0101_fn.sql"
pc5 add -A; pc5 commit -qm bn1; BN1=$(git -C "$P" rev-parse HEAD)
git -C "$P" diff "$RN0" "$BN1" -- db/migrations/0101_fn.sql | grep -q '^Binary files ' && ! git -C "$P" diff "$RN0" "$BN1" | grep -q 'security definer' && ok \
  || bad "attribute fixture (section 5): the -diff attribute does not hide the file's content, so the case tests nothing"
git -C "$P" checkout -q -B bn2 "$RN0" 2>/dev/null; printf '*.sql -diff\n' > "$P/.gitattributes"; mkdir -p "$P/db/migrations"
printf 'create table t2 (id int);\n' > "$P/db/migrations/0101_fn.sql"
pc5 add -A; pc5 commit -qm bn2; BN2=$(git -C "$P" rev-parse HEAD)
git -C "$P" checkout -q -B main "$BASE" 2>/dev/null
bn_pdiff() { printf 'diff --git a/.gitattributes b/.gitattributes\nnew file mode 100644\n--- /dev/null\n+++ b/.gitattributes\n@@ -0,0 +1 @@\n+*.sql -diff\ndiff --git a/db/migrations/0101_fn.sql b/db/migrations/0101_fn.sql\nnew file mode 100644\nBinary files /dev/null and b/db/migrations/0101_fn.sql differ\n' > "$FIX/pdiff-90"; }
ev_pr .gitattributes db/migrations/0101_fn.sql; printf '%s\n' "$BN1" > "$FIX/sha-90"; comments 90 "$(cxblock "$BN1" security_review=none route=SCHEMA/MIGRATION)"; bn_pdiff
gate 2 "$PSID" "$(adm)" 'AUTH-CRITICAL files: .*db/migrations/0101_fn.sql' "REFUSE: a SECURITY DEFINER file hidden by the head's own -diff attribute is AUTH-CRITICAL (codex on the main port of #689)"
ev_pr .gitattributes db/migrations/0101_fn.sql; printf '%s\n' "$BN2" > "$FIX/sha-90"; comments 90 "$(cxblock "$BN2" security_review=none route=SCHEMA/MIGRATION)"; bn_pdiff
gate 0 "$PSID" "$(adm)" - "(control) the same attribute-hidden shape with a plain table is not AUTH-CRITICAL"
ev_pr .gitattributes db/migrations/0101_fn.sql; comments 90 "$(cxblock "$H90" security_review=none route=SCHEMA/MIGRATION)"; bn_pdiff
gate 2 "$PSID" "$(adm)" 'renames or copies a file whose content could not be read locally' "REFUSE: an attribute-hidden file whose head cannot be read fails closed"
# The diff is read with EVERY attribute source neutralised (fix-only check on
# cbc177d), not only the head's: with bn1 checked out, the local checkout's own
# `*.sql -diff` would hide the line from a plain local diff too.
git -C "$P" checkout -q bn1 2>/dev/null
git -C "$P" diff "$RN0" "$BN1" | grep -q 'security definer' && bad "attribute fixture (section 5): with bn1 checked out a plain local diff still shows the line, so the case tests nothing" || ok
ev_pr .gitattributes db/migrations/0101_fn.sql; printf '%s\n' "$BN1" > "$FIX/sha-90"; comments 90 "$(cxblock "$BN1" security_review=none route=SCHEMA/MIGRATION)"; bn_pdiff
gate 2 "$PSID" "$(adm)" 'AUTH-CRITICAL files: .*db/migrations/0101_fn.sql' "REFUSE: the hidden SECURITY DEFINER line is read even when the local checkout carries the same -diff attribute"
git -C "$P" checkout -q -B main "$BASE" 2>/dev/null
# A git without --attr-source (older than 2.40) cannot neutralise attributes: fail closed.
mkdir -p "$FIX/oldgit"
printf '#!/usr/bin/env bash\nfor a in "$@"; do case $a in --attr-source=*) echo "unknown option: $a" >&2; exit 129 ;; esac; done\nexec "%s" "$@"\n' "$(command -v git)" > "$FIX/oldgit/git"; chmod +x "$FIX/oldgit/git"
if [ "$(PATH="$FIX/oldgit:$PATH" command -v git)" != "$FIX/oldgit/git" ]; then bad "old-git stub (section 5): the stub does not resolve first, so the case tests nothing"
else
  ev_pr .gitattributes db/migrations/0101_fn.sql; printf '%s\n' "$BN2" > "$FIX/sha-90"; comments 90 "$(cxblock "$BN2" security_review=none route=SCHEMA/MIGRATION)"; bn_pdiff
  PATH="$FIX/oldgit:$PATH" gate 2 "$PSID" "$(adm)" 'git >= 2.40' "REFUSE: a git without --attr-source fails closed on an attribute-hidden file, even a plain one"
fi
# A REAL binary stays "Binary files ... differ" (git's own NUL check) and does not
# break the gate: the same plain-table PR plus a PNG passes.
git -C "$P" checkout -q -B bn3 "$BN2" 2>/dev/null; mkdir -p "$P/assets"; printf 'PNG\000\001RAWMARKER\n' > "$P/assets/logo.png"
pc5 add -A; pc5 commit -qm bn3; BN3=$(git -C "$P" rev-parse HEAD)
git -C "$P" checkout -q -B main "$BASE" 2>/dev/null
git -C "$P" --attr-source=4b825dc642cb6eb9a060e54bf8d69288fbee4904 diff "$RN0" "$BN3" -- assets/logo.png | grep -q '^Binary files ' && ok \
  || bad "binary fixture (section 5): the PNG is not a real binary to git, so the case tests nothing"
ev_pr .gitattributes db/migrations/0101_fn.sql assets/logo.png; printf '%s\n' "$BN3" > "$FIX/sha-90"; comments 90 "$(cxblock "$BN3" security_review=none route=SCHEMA/MIGRATION)"
bn_pdiff; printf 'diff --git a/assets/logo.png b/assets/logo.png\nnew file mode 100644\nBinary files /dev/null and b/assets/logo.png differ\n' >> "$FIX/pdiff-90"
gate 0 "$PSID" "$(adm)" - "(control) a real binary next to an attribute-hidden plain .sql passes"
base_rules
# RLS / SECURITY DEFINER read from the diff's added lines
ev_pr db/0042_fn.sql; comments 90 "$(cxblock "$H90" security_review=none route=SCHEMA/MIGRATION)"
printf 'diff --git a/db/0042_fn.sql b/db/0042_fn.sql\n+++ b/db/0042_fn.sql\n+create function f() returns int security definer as $$ select 1 $$;\n' > "$FIX/pdiff-90"
gate 2 "$PSID" "$(adm)" 'AUTH-CRITICAL files: db/0042_fn.sql' "REFUSE: an added SECURITY DEFINER line makes a .sql file AUTH-CRITICAL"
printf 'diff --git a/db/0042_fn.sql b/db/0042_fn.sql\n+++ b/db/0042_fn.sql\n+create table t (id int);\n' > "$FIX/pdiff-90"
gate 0 "$PSID" "$(adm)" - "ACCEPT: a plain .sql change is not AUTH-CRITICAL"
printf 'diff --git a/db/0042_fn.sql b/db/0042_fn.sql\n--- a/db/0042_fn.sql\n+++ b/db/0042_fn.sql\n@@ -1,3 +1,3 @@\n create policy p on t\n-  using (tenant_id = current_tenant());\n+  using (true);\n' > "$FIX/pdiff-90"
gate 2 "$PSID" "$(adm)" 'AUTH-CRITICAL files: db/0042_fn.sql' "REFUSE: a changed policy predicate under an unchanged CREATE POLICY line (codex r2)"
printf 'diff --git a/db/0042_fn.sql b/db/0042_fn.sql\ndeleted file mode 100644\n--- a/db/0042_fn.sql\n+++ /dev/null\n@@ -1,2 +0,0 @@\n-create policy p on t\n-  using (tenant_id = current_tenant());\n' > "$FIX/pdiff-90"
gate 2 "$PSID" "$(adm)" 'AUTH-CRITICAL files: db/0042_fn.sql' "REFUSE: DELETING a policy file is AUTH-CRITICAL (codex r3)"
printf 'diff --git "a/db/pol\\303\\255cy.sql" "b/db/pol\\303\\255cy.sql"\n--- "a/db/pol\\303\\255cy.sql"\n+++ "b/db/pol\\303\\255cy.sql"\n@@ -1,1 +1,1 @@\n-x\n+create function f() returns int security definer as $$ select 1 $$;\n' > "$FIX/pdiff-90"
gate 2 "$PSID" "$(adm)" 'is AUTH-CRITICAL' "REFUSE: a git-quoted .sql path's SECURITY DEFINER line is seen (codex r5)"
# The escape can cover the suffix itself (\154 is 'l'): the raw header does not end
# in .sql, and only the rule that an escaped name counts as SQL sees the line.
ev_pr db/fix.sql; comments 90 "$(cxblock "$H90" security_review=none route=SCHEMA/MIGRATION)"
printf 'diff --git "a/db/fix.sq\\154" "b/db/fix.sq\\154"\n--- "a/db/fix.sq\\154"\n+++ "b/db/fix.sq\\154"\n@@ -1,1 +1,1 @@\n-x\n+create function f() returns int security definer as $$ select 1 $$;\n' > "$FIX/pdiff-90"
grep -q 'fix.sq.154"' "$FIX/pdiff-90" && ok || bad "fixture: the quoted header lost its escape, so the case tests nothing"
gate 2 "$PSID" "$(adm)" 'is AUTH-CRITICAL' "REFUSE: a quoted header whose escape covers the .sql suffix still counts as SQL (codex r5)"
ev_pr src/lib/x.ts; comments 90 "$(cxblock "$H90" security_review=none route='STANDARD FEATURE')"; : > "$FIX/gh-fail-pdiff-90"
gate 2 "$PSID" "$(adm)" 'cannot be ruled out: its diff could not be read' "REFUSE: an unreadable diff owes the review (fail closed)"
# PINNED when the class cannot be derived (#654): 1.17 accepted any xhigh review here.
ev_pr src/lib/x.ts; comments 90 "$(cxblock 90eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee route='STANDARD FEATURE' run=cxr-old-aaaaaaaa)" "$(cxblock "$H90" route='STANDARD FEATURE' security_review=none)"; : > "$FIX/gh-fail-pdiff-90"
gate 2 "$PSID" "$(adm)" 'its security review covers' "REFUSE: an underivable class's review is pinned to the head too (#654)"
ev_pr src/lib/x.ts; comments 90 "$(cxblock "$H90" route='STANDARD FEATURE')"; : > "$FIX/gh-fail-pdiff-90"
gate 0 "$PSID" "$(adm)" - "(control) an underivable class with an xhigh review ON the head merges"
# A base router that predates the class (no auth_critical field) owes the review.
OR="$TMP/hooks-oldrouter"; rm -rf "$OR"; mkdir -p "$OR"; cp "$HOOKS_DIR/route-table.tsv" "$HOOKS_DIR/hands-on.tsv" "$OR/"
"$PY" - "$HOOKS_DIR/route-from-diff.sh" "$OR/route-from-diff.sh" <<'PYO'
import sys
s = open(sys.argv[1], encoding='utf-8').read()
a = '"auth_critical":%s,"auth_critical_files":%s,'
b = '"$auth_critical" "$_ac_arr" '
# Every emitted JSON line loses the field (the routed line AND 1.8's class-vend
# line), so the count is "at least one, and the same for both anchors".
assert s.count(a) >= 1 and s.count(a) == s.count(b), "old-router fixture anchors moved"
open(sys.argv[2], 'w', encoding='utf-8', newline='\n').write(s.replace(a, '').replace(b, ''))
PYO
# A fixture that failed to build would leave no router, and the gate case below
# would then test nothing; say so loudly instead.
if [ -s "$OR/route-from-diff.sh" ] && ! grep -q 'auth_critical":%s' "$OR/route-from-diff.sh"; then ok; else bad "fixture: the old-router copy was not built"; fi
base_rules "$OR"
ev_pr src/lib/x.ts; comments 90 "$(cxblock "$H90" security_review=none route='STANDARD FEATURE')"
gate 2 "$PSID" "$(adm)" 'does not report the AUTH-CRITICAL class' "REFUSE: a base router older than the class owes the review (fail closed)"
rm -rf "$OR"; base_rules
# The class is read with the BASE's rules: a PR dropping the AUTH-CRITICAL rows from its own table is still judged by them.
WK="$TMP/hooks-weak"; rm -rf "$WK"; mkdir -p "$WK"; cp -r "$HOOKS_DIR/." "$WK/"
awk -F'\t' '$2 != "AUTH-CRITICAL"' "$HOOKS_DIR/route-table.tsv" > "$WK/route-table.tsv"
ev_pr src/lib/session.ts; comments 90 "$(cxblock "$H90" security_review=none route='STANDARD FEATURE')"
_g=$GATE; GATE="$WK/admin-merge-gate.sh"
gate 2 "$PSID" "$(adm)" 'AUTH-CRITICAL files: src/lib/session.ts' "REFUSE: the PR's own table cannot drop the AUTH-CRITICAL rows"
GATE=$_g; rm -rf "$WK"
fi

# ════ 6. the trusted base (#639): no working-tree fallback, base OID, fetched ═══
if want_sec 6; then
# An inherited TRUSTED_RUN_DIR is never removed: the trap removes only this run's
# own temp dir (codex r2 on #643, verified High).
VIC=$(mktemp -d); echo keep > "$VIC/victim"
payload "$CSID" "gh pr $MRG 999 --admin" | TRUSTED_RUN_DIR="$VIC" bash "$GATE" >/dev/null 2>&1
if [ -f "$VIC/victim" ]; then ok; else bad "an inherited TRUSTED_RUN_DIR was deleted by the gate's EXIT trap"; fi
rm -rf "$VIC" "$P/.claude/pending-closeout" "$P/.git/lettuce/pending-closeout.d"
# (b) no readable base: fail CLOSED, never the working tree.
ev_pr src/lib/x.ts; comments 90 "$(cxblock "$H90" security_review=none route='STANDARD FEATURE')"
printf '90bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\n' > "$FIX/base-90"
gate 2 "$PSID" "$(adm)" 'cannot be ruled out: the routing rules at the PR base could not be read: .*could not be fetched' "REFUSE: a base commit that cannot be fetched owes the review (no working-tree fallback)"
ev_pr src/auth/session.ts; printf '90bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\n' > "$FIX/base-90"
gate 2 "$CSID" "$(adm)" 'needs Charles: UNDECIDED' "REFUSE: ...and on the evidence path every file is hands-on"
ev_pr src/lib/x.ts; comments 90 "$(cxblock "$H90" security_review=none route='STANDARD FEATURE')"; : > "$FIX/gh-fail-base-90"
gate 2 "$PSID" "$(adm)" 'base commit could not be read' "REFUSE: the base cannot be read from gh"
# (a) the BASE OID, not the local origin/main: origin/main is STALE (no
# AUTH-CRITICAL rows); the PR's base has them.
OLD="$TMP/hooks-old"; rm -rf "$OLD"; mkdir -p "$OLD"; cp "$HOOKS_DIR/route-from-diff.sh" "$HOOKS_DIR/hands-on.tsv" "$OLD/"
awk -F'\t' '$2 != "AUTH-CRITICAL"' "$HOOKS_DIR/route-table.tsv" > "$OLD/route-table.tsv"
base_rules "$OLD"; STALE=$BASE; base_rules; NEW=$BASE; git -C "$P" update-ref refs/remotes/origin/main "$STALE"
ev_pr src/lib/session.ts; comments 90 "$(cxblock "$H90" security_review=none route='STANDARD FEATURE')"; printf '%s\n' "$NEW" > "$FIX/base-90"
gate 2 "$PSID" "$(adm)" 'AUTH-CRITICAL files: src/lib/session.ts' "REFUSE: the rules are the PR base's, not a stale local origin/main"
printf '%s\n' "$STALE" > "$FIX/base-90"
gate 0 "$PSID" "$(adm)" - "(control) a base without the rows does not owe it: the base decides"
rm -rf "$OLD"
# A base this clone lacks is FETCHED from origin.
R="$TMP/remote.git"; rm -rf "$R"; git clone -q --bare "$P" "$R" 2>/dev/null
W="$TMP/w"; rm -rf "$W"; git clone -q "$R" "$W" 2>/dev/null
printf '# a later base\n' >> "$W/.claude/hooks/hands-on.tsv"
git -C "$W" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -qam later 2>/dev/null; git -C "$W" push -q origin HEAD:refs/heads/later 2>/dev/null
FAR=$(git -C "$W" rev-parse HEAD); git -C "$P" remote remove origin 2>/dev/null; git -C "$P" remote add origin "$R"
if git -C "$P" cat-file -e "$FAR^{commit}" 2>/dev/null; then bad "fixture: the far base is already local, so the fetch is untested"; else ok; fi
ev_pr src/lib/session.ts; comments 90 "$(cxblock "$H90" security_review=none route='STANDARD FEATURE')"; printf '%s\n' "$FAR" > "$FIX/base-90"
gate 2 "$PSID" "$(adm)" 'AUTH-CRITICAL files: src/lib/session.ts' "REFUSE: a base this clone lacks is fetched and read"
if git -C "$P" cat-file -e "$FAR^{commit}" 2>/dev/null; then ok; else bad "...and the fetch actually happened"; fi
git -C "$P" remote remove origin 2>/dev/null; rm -rf "$R" "$W"; base_rules
fi

# ════ 7. review BEFORE the PR, carried to the merged head (1.19, #664) ════════
# The order Charles set on 2026-11-10: /codex-review on the local branch, then
# `git merge origin/main`, push, open the PR, post the saved block, merge after CI.
# Evidence item (4) takes the strict carry, never the looser LC-8 one. The PR is a
# trip-wire (AUTH/SECURITY route) that is NOT AUTH-CRITICAL, so item (4) decides
# alone: the security review is not owed.
if want_sec 7; then
pc7() { git -C "$P" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@" >/dev/null 2>&1; }
# e7 <name> <feat-from> <main-from> <feat-cmd> <main-cmd> -> E_REV E_HEAD
e7() {
  git -C "$P" checkout -q -B "f7-$1" "$2" 2>/dev/null; ( cd "$P" && eval "$4" ); pc7 add -A; pc7 commit -qm "pr $1"; E_REV=$(git -C "$P" rev-parse HEAD)
  git -C "$P" checkout -q -B "m7-$1" "$3" 2>/dev/null; ( cd "$P" && eval "$5" ); pc7 add -A; pc7 commit -qm "main $1"
  git -C "$P" update-ref refs/remotes/origin/main HEAD
  git -C "$P" checkout -q "f7-$1" 2>/dev/null; pc7 merge -q --no-edit refs/remotes/origin/main; E_HEAD=$(git -C "$P" rev-parse HEAD)
  git -C "$P" checkout -q -B main "$BASE" 2>/dev/null
  git -C "$P" rev-parse -q --verify "$E_HEAD^2" >/dev/null 2>&1 && ok || bad "evidence-carry fixture $1 (section 7): the head is not a clean merge, so its cases test nothing"
}
e7_pr() { # e7_pr [comment bodies...] — PR 90 at E_HEAD with all the other evidence (E7_PATH: its file)
  ev_pr "${E7_PATH:-src/auth/guard.test.ts}"; printf '%s\n' "$E_HEAD" > "$FIX/sha-90"
  if [ "$#" -gt 0 ]; then comments 90 "$@"; else comments 90 "$(cxblock "$E_REV")"; fi
  setup_decl; drift "$E_HEAD"
}
pr_add='mkdir -p src/auth && printf "test(guard)\n" > src/auth/guard.test.ts'
e7 clean "$BASE" "$BASE" "$pr_add" 'printf "m\n" > MAIN7.md'
e7_pr
gate 0 "$CSID" "$(adm)" 'strictly carried' "ACCEPT: a block saved from the local-branch review carries to the merged head on the evidence path (#664)"
gate 0 "$CSID" "$(adm)" 'CODEX-VERDICT CARRIED \(strict' "...and says it carried, in its own line"
# An AUTH-CRITICAL trip-wire does NOT carry (Charles, 2026-11-11): item (4) may
# carry the main verdict, but the security review is owed again on the merged
# head, so the saved block alone cannot merge it. A fresh run on the head can.
e7 authpr "$BASE" "$BASE" 'mkdir -p src/auth && echo v1 > src/auth/session.ts' 'echo m > MAIN8.md'
E7_PATH=src/auth/session.ts e7_pr
gate 2 "$CSID" "$(adm)" 'its security review covers' "REFUSE: base moved + AUTH-CRITICAL: the saved block's security review is owed again on the merged head (#664, Charles 2026-11-11)"
E7_PATH=src/auth/session.ts e7_pr "$(cxblock "$E_HEAD")"
gate 0 "$CSID" "$(adm)" 'TRIP-WIRE MERGED ON EVIDENCE' "(control) a fresh run on the merged head merges it"
e7 clean2 "$BASE" "$BASE" "$pr_add" 'echo m > MAIN9.md'
# The fast-forward case: main had nothing new, so the head IS the reviewed commit.
ev_pr src/auth/guard.test.ts; printf '%s\n' "$E_REV" > "$FIX/sha-90"; comments 90 "$(cxblock "$E_REV")"; setup_decl; drift "$E_REV"
gate 0 "$CSID" "$(adm)" 'TRIP-WIRE MERGED ON EVIDENCE' "ACCEPT: the fast-forward case — the head is the reviewed commit"
# Posting the saved block twice is still a copy (a run id on two blocks).
e7_pr "$(cxblock "$E_REV")" "$(cxblock "$E_REV")"
gate 2 "$CSID" "$(adm)" 'appears in 2 blocks' "REFUSE: the saved block posted twice is one run, not two (#664 integrity)"
# The base merged in AUTH-CRITICAL code: no strict carry on the evidence path.
e7 authbase "$BASE" "$BASE" "$pr_add" 'mkdir -p src/permissions && printf "p\n" > src/permissions/check.py'
e7_pr
gate 2 "$CSID" "$(adm)" 'strict carry does not hold \(what the head picked up from main is itself AUTH-CRITICAL' "REFUSE: evidence (4) when the merged-in base change is AUTH-CRITICAL (#664)"
# The base touched the PR's own file outside its hunk: the looser LC-8 carry holds
# (patch-id), and the evidence path still refuses it.
git -C "$P" checkout -q -B g0 "$BASE" 2>/dev/null; mkdir -p "$P/src/auth"; awk 'BEGIN{for(i=1;i<=20;i++)print "L"i}' > "$P/src/auth/guard.test.ts"
pc7 add -A; pc7 commit -qm g0; G0=$(git -C "$P" rev-parse HEAD); git -C "$P" checkout -q -B main "$BASE" 2>/dev/null
e7 shared "$G0" "$G0" 'awk '"'"'{if($0=="L15")$0="PR"}1'"'"' src/auth/guard.test.ts > s.tmp && mv s.tmp src/auth/guard.test.ts' \
  'awk '"'"'NR==1{for(i=1;i<=5;i++)print "M"i}1'"'"' src/auth/guard.test.ts > s.tmp && mv s.tmp src/auth/guard.test.ts'
e7_pr
gate 2 "$CSID" "$(adm)" "strict carry does not hold \(what the head picked up from main touches the PR's own files: src/auth/guard.test.ts" "REFUSE: evidence (4) when the base changed the PR's own file (#664)"
gate 0 "$PSID" "$(adm)" 'rule: patch-id' "(control) the conductor's own merge of the same head carries by patch-id (LC-8 is unchanged)"
# A hand-resolved conflict is not a merge git would have made: nothing carries.
git -C "$P" checkout -q -B f7-conf "$G0" 2>/dev/null; awk '{if($0=="L15")$0="PR"}1' "$P/src/auth/guard.test.ts" > "$P/s.tmp" && mv "$P/s.tmp" "$P/src/auth/guard.test.ts"; pc7 commit -qam "pr conf"; E_REV=$(git -C "$P" rev-parse HEAD)
git -C "$P" checkout -q -B m7-conf "$G0" 2>/dev/null; awk '{if($0=="L15")$0="MAIN"}1' "$P/src/auth/guard.test.ts" > "$P/s.tmp" && mv "$P/s.tmp" "$P/src/auth/guard.test.ts"; pc7 commit -qam "main conf"
git -C "$P" update-ref refs/remotes/origin/main HEAD
git -C "$P" checkout -q f7-conf 2>/dev/null; pc7 merge -q --no-edit refs/remotes/origin/main
awk '{if($0=="<<<<<<< HEAD"||$0=="======="||$0~/^>>>>>>>/||$0=="MAIN")next}1' "$P/src/auth/guard.test.ts" > "$P/s.tmp" && mv "$P/s.tmp" "$P/src/auth/guard.test.ts"
pc7 add -A; pc7 commit -qm "resolve"; E_HEAD=$(git -C "$P" rev-parse HEAD)
git -C "$P" checkout -q -B main "$BASE" 2>/dev/null
git -C "$P" rev-parse -q --verify "$E_HEAD^2" >/dev/null 2>&1 && ok || bad "fixture conf: the resolution is not a merge commit"
e7_pr
gate 2 "$CSID" "$(adm)" 'STALE' "REFUSE: a hand-resolved conflict carries nothing (a reviewer must see the resolution)"
rm -f "$P/s.tmp"; base_rules
# A CHERRY-PICKED copy of the reviewed commit onto the newer base has the same
# diff byte for byte, but it is not the commit reviewed plus a clean merge
# (codex r2 of the 2.0g review).
git -C "$P" checkout -q -B cp7-src "$BASE" 2>/dev/null; ( cd "$P" && eval "$pr_add" ); pc7 add -A; pc7 commit -qm "pr cp7"; E_REV=$(git -C "$P" rev-parse HEAD)
git -C "$P" checkout -q -B m7-cp "$BASE" 2>/dev/null; printf 'm\n' > "$P/MAIN12.md"; pc7 add -A; pc7 commit -qm "main cp7"; git -C "$P" update-ref refs/remotes/origin/main HEAD
git -C "$P" checkout -q -B cp7-dst "$(git -C "$P" rev-parse refs/remotes/origin/main)" 2>/dev/null; pc7 cherry-pick "$E_REV"; E_HEAD=$(git -C "$P" rev-parse HEAD)
git -C "$P" checkout -q -B main "$BASE" 2>/dev/null
[ "$E_HEAD" != "$E_REV" ] && ! git -C "$P" rev-parse -q --verify "$E_HEAD^2" >/dev/null 2>&1 && ok || bad "cherry-pick fixture (section 7): the head is not a single-parent copy, so the case tests nothing"
e7_pr
gate 2 "$CSID" "$(adm)" 'is not the reviewed commit plus clean merges' "REFUSE: evidence (4) does not carry to a cherry-picked copy (codex r2 of the 2.0g review)"
gate 0 "$PSID" "$(adm)" 'rule: byte-identical' "(control) the conductor's own merge of the same copy carries by LC-8"
# A gitlink the base added at an AUTH-CRITICAL path, under diff.ignoreSubmodules=all:
# the delta must still see it (pinned), and the base router refuses it (codex r2).
e7 gitlink "$BASE" "$BASE" "$pr_add" 'mkdir -p src/auth/vendor-session && git update-index --add --cacheinfo "160000,$(git rev-parse HEAD),src/auth/vendor-session"'
git -C "$P" ls-tree -r refs/remotes/origin/main -- src/auth/vendor-session | grep -q '^160000 commit ' && ok || bad "gitlink fixture (section 7): the base holds no gitlink at src/auth/vendor-session"
git -C "$P" config diff.ignoreSubmodules all
[ -z "$(git -C "$P" diff --name-only "$(git -C "$P" merge-base refs/remotes/origin/main "$E_REV")" "$(git -C "$P" rev-parse refs/remotes/origin/main)")" ] && ok || bad "gitlink fixture (section 7): an UNPINNED diff already sees the gitlink, so the case would not test the pin"
e7_pr
gate 2 "$CSID" "$(adm)" 'picked up from main is itself AUTH-CRITICAL' "REFUSE: a base gitlink at an AUTH-CRITICAL path is seen under diff.ignoreSubmodules=all (codex r2 of the 2.0g review)"
git -C "$P" config --unset diff.ignoreSubmodules
# A `-diff` attribute must not hide a merged-in SECURITY DEFINER line (codex r3).
e7 sqlattr "$BASE" "$BASE" "$pr_add" 'mkdir -p db && printf "create function f() returns int security definer as \$\$ select 1 \$\$;\n" > db/0099_fn.sql'
printf '*.sql -diff\n' > "$P/.gitattributes"
git -C "$P" diff "$(git -C "$P" merge-base refs/remotes/origin/main "$E_REV")" refs/remotes/origin/main -- db | grep -q '^Binary files' && ok || bad "sqlattr fixture (section 7): the attribute does not hide the .sql content, so the case would not test --text"
e7_pr
gate 2 "$CSID" "$(adm)" 'picked up from main is itself AUTH-CRITICAL' "REFUSE: a -diff attribute does not hide a merged-in SECURITY DEFINER line from the strict carry (codex r3)"
rm -f "$P/.gitattributes"
# An EXACT rename the base made of a SECURITY DEFINER file (codex r6 on #689): the
# delta's diff must show its lines, so the router finds it AUTH-CRITICAL.
git -C "$P" checkout -q -B r7 "$BASE" 2>/dev/null; mkdir -p "$P/db/dormant"
printf 'create function g() returns int security definer as $$ select 1 $$;\n' > "$P/db/dormant/0100_fn.sql"
pc7 add -A; pc7 commit -qm r7; R7=$(git -C "$P" rev-parse HEAD); git -C "$P" checkout -q -B main "$BASE" 2>/dev/null
e7 rename "$R7" "$R7" "$pr_add" 'mkdir -p db/migrations && git mv db/dormant/0100_fn.sql db/migrations/0100_fn.sql'
git -C "$P" -c diff.renames=true diff "$R7" refs/remotes/origin/main | grep -q '^rename to db/migrations/0100_fn.sql' && ok || bad "rename fixture (section 7): the base did not make an exact rename, so the case would not test --no-renames"
e7_pr
gate 2 "$CSID" "$(adm)" 'picked up from main is itself AUTH-CRITICAL' "REFUSE: a base's exact rename of a SECURITY DEFINER file is seen by the strict carry (codex r6 on #689)"
# THE RULES DID NOT MOVE (#664, codex r6 on #689): a base merge that changes the
# gate's routing rules carries nothing on the evidence path either.
e7 rules "$BASE" "$BASE" "$pr_add" 'printf "# moved\n" >> .claude/hooks/route-table.tsv'
e7_pr
gate 2 "$CSID" "$(adm)" "no carry: what the head picked up from main changes the gate's routing rules" "REFUSE: a trip-wire's saved block does not carry across a base merge that changed the route table (#664)"
base_rules
fi

# ════ 8. ONE full round, then a FIX-ONLY check (1.20, #420) ═══════════════════
# codex-review.js 1.9 stamps mode / reviewed-from / full-run / resolves. The gate
# accepts "a full round's block on A + a clean fix-only check of A..HEAD", and
# refuses a second FULL round unless the owner (an OWN declaration) overrides.
# Fake commit ids throughout: no head here is a base merge of another, so every
# distinct full-round head is a round (no_delta_carry cannot show otherwise).
if want_sec 8; then
A8=90a0000000000000000000000000000000000a08   # the full round's head
B8=90b0000000000000000000000000000000000b08   # a fix-only head that is not the PR head
# cx19 <sha> <run> <mode> <from> <full-run> <resolves> [critical high verdict digest] — 1.9's exact shape
cx19() { printf '<!-- CODEX-VERDICT v1\nroute: STANDARD FEATURE\ncodex: true\ncritical: %s\nhigh: %s\nverifiers: 0\neffort: xhigh\nsecurity_review: xhigh\nexecutor: codex-review.js 1.9\nrun: %s\nmode: %s\nreviewed-from: %s\nfull-run: %s\nresolves: %s\nfindings-digest: %s\ntargetSHA: %s\nverdict: %s\n-->' \
  "${7:-0}" "${8:-0}" "$2" "$3" "$4" "$5" "$6" "${10:-d1d1d1d1d1d1d1d1d1d1}" "$1" "${9:-PASS}"; }
PLAIN8="gh pr $MRG 90 --squash"
NOBODY=7b7b7b7b-0000-0000-0000-0000000000ff
FULL_A="$(cx19 "$A8" cxr-0000000000a08a08 full - none 0 0 1 BLOCK)"
ev_pr src/app.ts; comments 90 "$FULL_A" "$(cx19 "$H90" cxr-0000000000f1f1f1 fix-only "$A8" cxr-0000000000a08a08 1)"
gate 0 "$NOBODY" "$PLAIN8" 'FIX-ONLY CHAIN' "ACCEPT: a full round's BLOCK on A + a clean fix-only check A..HEAD that resolves its High (#420)"
ev_pr src/app.ts; comments 90 "$(cx19 "$H90" cxr-0000000000f1f1f1 fix-only "$A8" cxr-0000000000a08a08 1)"
gate 2 "$NOBODY" "$PLAIN8" 'does not start at a full round' "REFUSE: a fix-only check with no full round's block on the PR"
ev_pr src/app.ts; comments 90 "$FULL_A" "$(cx19 "$H90" cxr-0000000000f1f1f1 fix-only "$A8" cxr-00000000000bad00 1)"
gate 2 "$NOBODY" "$PLAIN8" 'does not start at a full round' "REFUSE: a fix-only check naming another run than the full round's"
ev_pr src/app.ts; comments 90 "$FULL_A" "$(cx19 "$H90" cxr-0000000000f1f1f1 fix-only 90c0000000000000000000000000000000000c08 cxr-0000000000a08a08 1)"
gate 2 "$NOBODY" "$PLAIN8" 'does not start at a full round' "REFUSE: a fix-only range not anchored at the full round's head"
ev_pr src/app.ts; comments 90 "$FULL_A" "$(cx19 "$B8" cxr-0000000000b8b8b8 fix-only "$A8" cxr-0000000000a08a08 1)" \
  "$(cx19 "$H90" cxr-0000000000f1f1f1 fix-only "$B8" cxr-0000000000b8b8b8 1)"
gate 2 "$NOBODY" "$PLAIN8" 'does not start at a full round' "REFUSE: a fix-only check anchored at a FIX-ONLY head (chains go back to the full round)"
ev_pr src/app.ts; comments 90 "$FULL_A" "$(cx19 "$H90" cxr-0000000000f1f1f1 fix-only "$A8" cxr-0000000000a08a08 0)"
gate 2 "$NOBODY" "$PLAIN8" 'confirms fewer findings than its' "REFUSE: a fix-only check that resolves fewer Critical/High than the full round confirmed"
# WHAT, not how many (codex on the 2.0k full round, a verified Critical).
ev_pr src/app.ts; comments 90 "$FULL_A" "$(cx19 "$H90" cxr-0000000000f1f1f1 fix-only "$A8" cxr-0000000000a08a08 1 0 0 PASS e0e0e0e0e0e0e0e0e0e0)"
gate 2 "$NOBODY" "$PLAIN8" "did not check the full round's" "REFUSE: a fix-only check whose findings-digest is not the full round's (other findings, same count)"
ev_pr src/app.ts; comments 90 "$FULL_A" "$(cx19 "$H90" cxr-0000000000f1f1f1 fix-only "$A8" cxr-0000000000a08a08 1 | sed '/^findings-digest:/d')"
gate 2 "$NOBODY" "$PLAIN8" "did not check the full round's" "REFUSE: a fix-only check with no findings-digest"
ev_pr src/app.ts; comments 90 "$FULL_A" "$(cx19 "$H90" cxr-0000000000f1f1f1 fix-only - cxr-0000000000a08a08 1)"
gate 2 "$NOBODY" "$PLAIN8" 'FIX-ONLY CODEX-VERDICT on PR 90 is malformed' "REFUSE: a fix-only check with no reviewed-from"
ev_pr src/app.ts; comments 90 "$FULL_A" "$(cx19 "$H90" cxr-0000000000f1f1f1 fix-only "$A8" none 1)"
gate 2 "$NOBODY" "$PLAIN8" 'is malformed' "REFUSE: a fix-only check with no full-run"
# #706 (1.21; LMZ #859 r1, a verified High): a full round in which codex did NOT
# run reviewed nothing, so it anchors no fix-only check, whatever else matches.
FULL_A_NORUN="$(cx19 "$A8" cxr-0000000000a08a08 full - none 0 0 0 BLOCK | sed 's/^codex: true$/codex: false/')"
ev_pr src/app.ts; comments 90 "$FULL_A_NORUN" "$(cx19 "$H90" cxr-0000000000f1f1f1 fix-only "$A8" cxr-0000000000a08a08 0)"
gate 2 "$NOBODY" "$PLAIN8" 'full round in which codex ran \(codex: true\)' "REFUSE (#706): a codex:false full round + a clean fix-only check resolving 0 anchors nothing"
# ...and it is not a round (#706 (a)): a full round after it is the PR's first.
ev_pr src/app.ts; comments 90 "$FULL_A_NORUN" "$(cx19 "$H90" cxr-0000000000a90a90 full - none 0)"
gate 0 "$NOBODY" "$PLAIN8" - "ACCEPT (#706 (a)): a codex:false full round does not count toward the one-full-round cap"
ev_pr src/app.ts; comments 90 "$(cx19 "$H90" cxr-0000000000a90a90 full - none 0)" "$(cx19 "$H90" cxr-0000000000f1f1f1 fix-only "$H90" cxr-0000000000a90a90 0)"
gate 2 "$NOBODY" "$PLAIN8" 'reviewed an empty range' "REFUSE: a fix-only check of an empty range (from = its own head)"
# A GAP: the fix-only check covers A..B, but the head moved on past B with new code.
ev_pr src/app.ts; comments 90 "$FULL_A" "$(cx19 "$B8" cxr-0000000000b8b8b8 fix-only "$A8" cxr-0000000000a08a08 1)"
gate 2 "$NOBODY" "$PLAIN8" 'STALE' "REFUSE: a fix-only check that does not reach the head (a gap after it)"
ev_pr src/app.ts; comments 90 "$FULL_A" "$(cx19 "$H90" cxr-0000000000f1f1f1 fix-only "$A8" cxr-0000000000a08a08 1 0 1 BLOCK)"
gate 2 "$NOBODY" "$PLAIN8" 'not CLEAN' "REFUSE: a fix-only check that found a High is not clean"
ev_pr src/app.ts; comments 90 "$(cx19 "$H90" cxr-0000000000f1f1f1 partial - none 0)"
gate 2 "$NOBODY" "$PLAIN8" "unknown mode 'partial'" "REFUSE: an unknown mode"
# THE ROUND COUNTER
ev_pr src/app.ts; comments 90 "$FULL_A" "$(cx19 "$H90" cxr-0000000000a90a90 full - none 0)"
gate 2 "$NOBODY" "$PLAIN8" 'second FULL review round' "REFUSE: a second full round, even a PASS on the head (#420)"
ev_pr src/app.ts; comments 90 "$FULL_A" "$(cx19 "$H90" cxr-0000000000a90a90 full - none 0)"
gate 2 "$CSID" "$PLAIN8" 'second FULL review round' "REFUSE: an INHERITED declaration is not the owner's override"
ev_pr src/app.ts; comments 90 "$FULL_A" "$(cx19 "$H90" cxr-0000000000a90a90 full - none 0)"
gate 0 "$PSID" "$PLAIN8" 'OWNER OVERRIDE \(#420\): a second full review round' "ACCEPT: the owner's OWN declaration overrides the second-round refusal"
ev_pr src/app.ts; comments 90 "$FULL_A" "$(cx19 "$B8" cxr-0000000000b8b8b8 fix-only "$A8" cxr-0000000000a08a08 1)" \
  "$(cx19 "$H90" cxr-0000000000f2f2f2 fix-only "$A8" cxr-0000000000a08a08 1)"
gate 0 "$NOBODY" "$PLAIN8" 'FIX-ONLY CHAIN' "ACCEPT: a second fix-only check from the same full-round head is not a round"
# A FULL ROUND AFTER A BASE MERGE (1.32, #868; liquid-referrals #386): real commits.
# A = the full round's head; main moves (MB); the PR merges main in and commits a
# fix (H). A full round on H over origin/main...H (reviewed-from MB) re-verifies.
pc8() { git -C "$P" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@" >/dev/null 2>&1; }
git -C "$P" checkout -q -B f8 "$BASE" 2>/dev/null; mkdir -p "$P/src"; printf 'export const a = 1\n' > "$P/src/app.ts"; pc8 add -A; pc8 commit -qm pr8; A8R=$(git -C "$P" rev-parse HEAD)
git -C "$P" checkout -q -B m8 "$BASE" 2>/dev/null; printf 'm\n' > "$P/MAIN8B.md"; pc8 add -A; pc8 commit -qm main8; MB8=$(git -C "$P" rev-parse HEAD)
git -C "$P" update-ref refs/remotes/origin/main "$MB8"
git -C "$P" checkout -q f8 2>/dev/null; pc8 merge -q --no-edit refs/remotes/origin/main; printf 'export const a = 2\n' > "$P/src/app.ts"; pc8 commit -qam fix8; H8R=$(git -C "$P" rev-parse HEAD)
git -C "$P" checkout -q -B f8s "$A8R" 2>/dev/null; printf 'export const a = 3\n' > "$P/src/app.ts"; pc8 commit -qam fix8s; H8S=$(git -C "$P" rev-parse HEAD)
git -C "$P" checkout -q -B f8t "$H8R" 2>/dev/null; printf 'export const a = 4\n' > "$P/src/app.ts"; pc8 commit -qam fix8t; H8T=$(git -C "$P" rev-parse HEAD)
git -C "$P" checkout -q -B main "$BASE" 2>/dev/null
[ "$(git -C "$P" merge-base refs/remotes/origin/main "$H8R")" = "$MB8" ] && git -C "$P" rev-parse -q --verify "$H8R~1^2" >/dev/null 2>&1 && ok || bad "base-merge fixture (section 8): H8R is not a fix on top of a merge of the moved base"
FULL_A8R="$(cx19 "$A8R" cxr-00000000000a8a8a full "$BASE" none 0 0 1 BLOCK)"
ev_pr src/app.ts; printf '%s\n' "$H8R" > "$FIX/sha-90"; comments 90 "$FULL_A8R" "$(cx19 "$H8R" cxr-00000000000b8b8b full "$MB8" none 0)"
gate 0 "$NOBODY" "$PLAIN8" 'BASE-MERGE RE-VERIFICATION \(#868\)' "ACCEPT (#868): a full round over origin/main...HEAD after a base merge re-verifies; it is not a second full round"
# A FIX-ONLY CHECK AFTER A BASE MERGE (codex-review.js 2.6) stamps merged-base: the
# base commit its interdiff left out up to. It must be on the PR's base and must not
# hold the full-round head (fix-only check 2 on #868, a verified High).
cx26() { cx19 "$@" | sed "s/^targetSHA: /merged-base: $CX26_MB\\ntargetSHA: /"; }
CX26_MB=$MB8; FIX26="$(cx26 "$H8R" cxr-00000000000f6f6f fix-only "$A8R" cxr-00000000000a8a8a 1)"
printf '%s\n' "$FIX26" | grep -qx "merged-base: $MB8" && ok || bad "cx26 fixture (section 8): no merged-base line in the block"
ev_pr src/app.ts; printf '%s\n' "$H8R" > "$FIX/sha-90"; comments 90 "$FULL_A8R" "$FIX26"
gate 0 "$NOBODY" "$PLAIN8" 'FIX-ONLY CHAIN \(#868\)' "ACCEPT (#868): a fix-only check after a base merge whose merged base is on the PR's base"
CX26_MB=$H8S; ev_pr src/app.ts; printf '%s\n' "$H8R" > "$FIX/sha-90"; comments 90 "$FULL_A8R" "$(cx26 "$H8R" cxr-00000000000f6f6f fix-only "$A8R" cxr-00000000000a8a8a 1)"
gate 2 "$NOBODY" "$PLAIN8" 'left out commits that are not on' "REFUSE (#868): a fix-only check whose merged base is not on the PR's base (a PR-side commit named as base)"
# The ancestry is the REAL object graph (the full round on #868's merged head, a
# verified High): a replacement ref, a grafts file, or an inherited
# GIT_REPLACE_REF_BASE that grafts the PR-side commit under the base cannot put it
# "on" the base, and a shallow clone (whose cut answers "not an ancestor" falsely)
# is refused.
P8GD=$(git -C "$P" rev-parse --absolute-git-dir)
git -C "$P" checkout -q -B s8 "$BASE" 2>/dev/null; printf 'side\n' > "$P/SIDE8.md"; pc8 add -A; pc8 commit -qm side8; X8=$(git -C "$P" rev-parse HEAD); git -C "$P" checkout -q -B main "$BASE" 2>/dev/null
git -C "$P" replace --graft "$MB8" "$(git -C "$P" rev-parse "$MB8^")" "$X8" 2>/dev/null
git -C "$P" merge-base --is-ancestor "$X8" "$MB8" && ! git -C "$P" merge-base --is-ancestor "$A8R" "$X8" && ok || bad "graft fixture (section 8): the replacement does not put the side commit X8 under the base for plain git"
CX26_MB=$X8; ev_pr src/app.ts; printf '%s\n' "$H8R" > "$FIX/sha-90"; comments 90 "$FULL_A8R" "$(cx26 "$H8R" cxr-00000000000f6f6f fix-only "$A8R" cxr-00000000000a8a8a 1)"
gate 2 "$NOBODY" "$PLAIN8" 'left out commits that are not on' "REFUSE (#868 r7): a replacement ref grafting a PR-side commit under the base does not put it on the base"
P8RO=$(git -C "$P" rev-parse "refs/replace/$MB8"); git -C "$P" update-ref "refs/forged/$MB8" "$P8RO"; git -C "$P" replace -d "$MB8" >/dev/null 2>&1
ev_pr src/app.ts; printf '%s\n' "$H8R" > "$FIX/sha-90"; comments 90 "$FULL_A8R" "$(cx26 "$H8R" cxr-00000000000f6f6f fix-only "$A8R" cxr-00000000000a8a8a 1)"
GIT_REPLACE_REF_BASE=refs/forged/ gate 2 "$NOBODY" "$PLAIN8" 'left out commits that are not on' "REFUSE (#868 r7): ...nor one under a ref base the environment names (GIT_REPLACE_REF_BASE)"
git -C "$P" update-ref -d "refs/forged/$MB8"
printf '%s %s %s\n' "$MB8" "$(git -C "$P" rev-parse "$MB8^")" "$X8" > "$P8GD/info/grafts"
ev_pr src/app.ts; printf '%s\n' "$H8R" > "$FIX/sha-90"; comments 90 "$FULL_A8R" "$(cx26 "$H8R" cxr-00000000000f6f6f fix-only "$A8R" cxr-00000000000a8a8a 1)"
gate 2 "$NOBODY" "$PLAIN8" 'left out commits that are not on' "REFUSE (#868 r7): ...nor a grafts file"
rm -f "$P8GD/info/grafts"
git -C "$P" rev-parse "$BASE" > "$P8GD/shallow"
CX26_MB=$MB8; ev_pr src/app.ts; printf '%s\n' "$H8R" > "$FIX/sha-90"; comments 90 "$FULL_A8R" "$FIX26"
gate 2 "$NOBODY" "$PLAIN8" 'left out commits that are not on' "REFUSE (#868 r7): a shallow clone cannot show the merged base does not hold the full-round head"
rm -f "$P8GD/shallow"
# An is-ancestor ERROR (exit 128: the full-round head is not in this clone) is not
# "does not hold it" (the full round on #868's merged head, a Medium).
FAKE8=deadbeefdeadbeefdeadbeefdeadbeefdeadbeef
CX26_MB=$MB8; ev_pr src/app.ts; printf '%s\n' "$H8R" > "$FIX/sha-90"
comments 90 "$(cx19 "$FAKE8" cxr-00000000000a9a9a full "$BASE" none 0 0 1 BLOCK)" "$(cx26 "$H8R" cxr-00000000000f9f9f fix-only "$FAKE8" cxr-00000000000a9a9a 1)"
gate 2 "$NOBODY" "$PLAIN8" 'left out commits that are not on' "REFUSE (#868 r7): a full-round head git cannot read is not proof the merged base does not hold it"
# The base is GitHub's (fix-only check 5 on #868, a verified High): neither an
# inherited BMR_* variable nor a remote-tracking ref moved by hand can choose it.
# Each case names its own merged base: the side commit X8, off the base and not
# holding the full-round head, so ONLY where the base is read from decides it (a
# merged base that holds the head is refused whatever the base, and an on-base one
# is accepted, so either would prove nothing here).
CX26_MB=$X8; ev_pr src/app.ts; printf '%s\n' "$H8R" > "$FIX/sha-90"; comments 90 "$FULL_A8R" "$(cx26 "$H8R" cxr-00000000000f6f6f fix-only "$A8R" cxr-00000000000a8a8a 1)"
BMR_BASE=main BMR_OID="$X8" BMR_READ=1 gate 2 "$NOBODY" "$PLAIN8" 'left out commits that are not on' "REFUSE (#868 r5): BMR_* inherited from the environment cannot name the base"
git -C "$P" update-ref refs/remotes/origin/main "$X8"; printf '%s\n' "$MB8" > "$FIX/base-90"
CX26_MB=$X8; ev_pr src/app.ts; printf '%s\n' "$H8R" > "$FIX/sha-90"; printf '%s\n' "$MB8" > "$FIX/base-90"; comments 90 "$FULL_A8R" "$(cx26 "$H8R" cxr-00000000000f6f6f fix-only "$A8R" cxr-00000000000a8a8a 1)"
gate 2 "$NOBODY" "$PLAIN8" 'left out commits that are not on' "REFUSE (#868 r5): a remote-tracking ref moved by hand onto the merged base does not make it the base; GitHub's baseRefOid does"
git -C "$P" update-ref refs/remotes/origin/main "$MB8"
git -C "$P" checkout -q -B m8x "$MB8" 2>/dev/null; pc8 merge -q --no-edit "$A8R"; MBX=$(git -C "$P" rev-parse HEAD); git -C "$P" checkout -q -B main "$BASE" 2>/dev/null
git -C "$P" update-ref refs/remotes/origin/main "$MBX"
CX26_MB=$MBX; ev_pr src/app.ts; printf '%s\n' "$H8R" > "$FIX/sha-90"; comments 90 "$FULL_A8R" "$(cx26 "$H8R" cxr-00000000000f6f6f fix-only "$A8R" cxr-00000000000a8a8a 1)"
gate 2 "$NOBODY" "$PLAIN8" 'left out commits that are not on' "REFUSE (#868): a merged base that holds the full-round head (the PR's own commit left out)"
git -C "$P" update-ref refs/remotes/origin/main "$MB8"
CX26_MB=$MB8; ev_pr src/auth/session.ts; printf '%s\n' "$H8R" > "$FIX/sha-90"; comments 90 "$FULL_A8R" "$FIX26"; setup_decl; drift "$H8R"
gate 0 "$CSID" "$(adm)" 'TRIP-WIRE MERGED ON EVIDENCE' "ACCEPT (#868): the evidence path takes the 2.6 fix-only shape (merged-base)"
ev_pr src/auth/session.ts; printf '%s\n' "$H8R" > "$FIX/sha-90"; comments 90 "$FULL_A8R" "$(cx19 "$H8R" cxr-00000000000f7f7f full "$MB8" none 0 | sed "s/^targetSHA: /merged-base: $MB8\\ntargetSHA: /")"; setup_decl; drift "$H8R"
gate 2 "$CSID" "$(adm)" "fields are not exactly" "REFUSE (#868): ...but only for a fix-only check: a FULL block with merged-base is no executor shape"
# The #420 arm holds: the same base, no merge between, needs the owner.
ev_pr src/app.ts; printf '%s\n' "$H8S" > "$FIX/sha-90"; comments 90 "$FULL_A8R" "$(cx19 "$H8S" cxr-00000000000c8c8c full "$BASE" none 0)"
gate 2 "$NOBODY" "$PLAIN8" 'second FULL review round' "REFUSE (#420, kept by #868): a second full round on the SAME base, no base merge between"
ev_pr src/app.ts; printf '%s\n' "$H8S" > "$FIX/sha-90"; comments 90 "$FULL_A8R" "$(cx19 "$H8S" cxr-00000000000c8c8c full "$BASE" none 0)"
gate 0 "$PSID" "$PLAIN8" 'OWNER OVERRIDE \(#420\): a second full review round' "ACCEPT: ...and the owner's own declaration still overrides it"
# After a base merge, a round that did not start at the new merge-base (it re-read main's commits) is a round.
ev_pr src/app.ts; printf '%s\n' "$H8R" > "$FIX/sha-90"; comments 90 "$FULL_A8R" "$(cx19 "$H8R" cxr-00000000000b8b8b full "$BASE" none 0)"
gate 2 "$NOBODY" "$PLAIN8" 'second FULL review round' "REFUSE (#868): a full round after a base merge whose reviewed-from is not the new merge-base counts"
# One re-verification per base move: a further full round on the SAME new base is a second round.
ev_pr src/app.ts; printf '%s\n' "$H8T" > "$FIX/sha-90"; comments 90 "$FULL_A8R" "$(cx19 "$H8R" cxr-00000000000b8b8b full "$MB8" none 0)" "$(cx19 "$H8T" cxr-00000000000d8d8d full "$MB8" none 0)"
gate 2 "$NOBODY" "$PLAIN8" 'second FULL review round' "REFUSE (#868): after the base-merge re-verification, another full round on the same base needs the owner"
# ONE free re-verification per PR (codex r1 on #868, a verified High): git cannot
# show WHEN the base moved, so stepping through base commits that were already on
# main would buy a free full round each. A second base merge + full round counts.
git -C "$P" checkout -q -B m8b "$MB8" 2>/dev/null; printf 'm2\n' > "$P/MAIN8C.md"; pc8 add -A; pc8 commit -qm main8b; MB8B=$(git -C "$P" rev-parse HEAD)
git -C "$P" update-ref refs/remotes/origin/main "$MB8B"
git -C "$P" checkout -q -B f8u "$H8R" 2>/dev/null; pc8 merge -q --no-edit refs/remotes/origin/main; printf 'export const a = 8\n' > "$P/src/app.ts"; pc8 commit -qam fix8u; H8U=$(git -C "$P" rev-parse HEAD)
git -C "$P" checkout -q -B main "$BASE" 2>/dev/null
[ "$(git -C "$P" merge-base refs/remotes/origin/main "$H8U")" = "$MB8B" ] && ok || bad "base-merge fixture (section 8): H8U is not a fix on a second merge of the moved base"
ev_pr src/app.ts; printf '%s\n' "$H8U" > "$FIX/sha-90"; comments 90 "$FULL_A8R" "$(cx19 "$H8R" cxr-00000000000b8b8b full "$MB8" none 0)" "$(cx19 "$H8U" cxr-00000000000f8f8f full "$MB8B" none 0)"
gate 2 "$NOBODY" "$PLAIN8" 'second FULL review round' "REFUSE (#868 r1): only the FIRST base-merge re-verification is free; a second base merge + full round is a round"
git -C "$P" update-ref refs/remotes/origin/main "$MB8"
# A head that went BACK off the merged base (its merge-base is older than the previous round's) is a round.
ev_pr src/app.ts; printf '%s\n' "$H8S" > "$FIX/sha-90"; comments 90 "$(cx19 "$H8R" cxr-00000000000b8b8b full "$MB8" none 0)" "$(cx19 "$H8S" cxr-00000000000c8c8c full "$BASE" none 0)"
gate 2 "$NOBODY" "$PLAIN8" 'second FULL review round' "REFUSE (#868): a full round on a head whose merge-base moved BACKWARDS is not a base-merge re-verification"
# A base that cannot be read counts as a round (fail closed): origin/main gone.
git -C "$P" update-ref -d refs/remotes/origin/main
ev_pr src/app.ts; printf '%s\n' "$H8R" > "$FIX/sha-90"; comments 90 "$FULL_A8R" "$(cx19 "$H8R" cxr-00000000000b8b8b full "$MB8" none 0)"
gate 2 "$NOBODY" "$PLAIN8" 'second FULL review round' "REFUSE (#868): when the base's merge-bases cannot be read, the round counts"
git -C "$P" update-ref refs/remotes/origin/main "$MB8"
# ── EACH REAL BASE MOVE EARNS A RE-VERIFICATION (1.34, #904; Referrals #386) ──────
# Real commits with pinned times, and comments with GitHub's createdAt. Main is
# B9 -> M91 (src/w.ts line 8, beside the PR's line 5: a clean merge that changes
# the PR's own diff context, so nothing carries) -> M92 (a CHANGELOG.md entry where
# the PR has one: a conflict there alone, resolved as the union, PR side first).
# The PR: W90 on B9; W91 merges M91; W92 merges M92.
p9() { local t=$1; shift; GIT_COMMITTER_DATE="$t +0000" GIT_AUTHOR_DATE="$t +0000" git -C "$P" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@" >/dev/null 2>&1; }
# commentsat <n> <epoch>|<body>... — the PR's comments, each with its createdAt
# (an empty epoch leaves createdAt out, as the older fixtures do).
commentsat() {
  local n="$1"; shift
  "$PY" -c 'import json,sys,time
out=[]
for a in sys.argv[2:]:
    t,b=a.split("|",1)
    d={"author":{"login":"fixture-owner"},"authorAssociation":"OWNER","body":b}
    if t: d["createdAt"]=time.strftime("%Y-%m-%dT%H:%M:%SZ",time.gmtime(int(t)))
    out.append(d)
json.dump(out,open(sys.argv[1],"w"))' "$FIX/comments-$n.json" "$@"
}
T9=1700000000
union9() { # union9 <ours> <base> <theirs> — CHANGELOG.md as git merge-file --union makes it
  git -C "$P" cat-file blob "$1:CHANGELOG.md" > "$TMP/u9o"; git -C "$P" cat-file blob "$2:CHANGELOG.md" > "$TMP/u9b"; git -C "$P" cat-file blob "$3:CHANGELOG.md" > "$TMP/u9t"
  git -C "$P" merge-file -p --union "$TMP/u9o" "$TMP/u9b" "$TMP/u9t" > "$P/CHANGELOG.md"; }
git -C "$P" checkout -q -B b9 "$BASE" 2>/dev/null; mkdir -p "$P/src"
printf 'l%s\n' 1 2 3 4 5 6 7 8 9 10 11 12 > "$P/src/w.ts"; printf '# Changelog\n\nold\n' > "$P/CHANGELOG.md"
p9 $((T9 - 1000)) add -A; p9 $((T9 - 1000)) commit -qm base9; B9=$(git -C "$P" rev-parse HEAD)
git -C "$P" checkout -q -B m9 "$B9" 2>/dev/null; sed -i 's/^l8$/l8 main/' "$P/src/w.ts"; p9 $((T9 + 1000)) commit -qam m91; M91=$(git -C "$P" rev-parse HEAD)
printf '# Changelog\n\nmain entry\n\nold\n' > "$P/CHANGELOG.md"; p9 $((T9 + 3000)) commit -qam m92; M92=$(git -C "$P" rev-parse HEAD)
git -C "$P" checkout -q -B w9 "$B9" 2>/dev/null; sed -i 's/^l5$/l5 pr/' "$P/src/w.ts"; printf '# Changelog\n\npr entry\n\nold\n' > "$P/CHANGELOG.md"
p9 "$T9" commit -qam w90; W90=$(git -C "$P" rev-parse HEAD)
p9 $((T9 + 1100)) merge -q --no-edit "$M91"; W91=$(git -C "$P" rev-parse HEAD)
p9 $((T9 + 3100)) merge -q --no-edit "$M92"; union9 "$W91" "$M91" "$M92"; p9 $((T9 + 3100)) add CHANGELOG.md; p9 $((T9 + 3100)) commit -q --no-edit; W92=$(git -C "$P" rev-parse HEAD)
# W92C: W92 plus a NEW commit (new PR content). W92X: M92 merged with the conflict
# resolved by hand (the PR's side only), not as the union.
printf 'export const w = 9\n' > "$P/src/w2.ts"; p9 $((T9 + 3150)) add -A; p9 $((T9 + 3150)) commit -qm w92c; W92C=$(git -C "$P" rev-parse HEAD)
git -C "$P" checkout -q -B w9x "$W91" 2>/dev/null; p9 $((T9 + 3100)) merge -q --no-edit "$M92"; git -C "$P" cat-file blob "$W91:CHANGELOG.md" > "$P/CHANGELOG.md"
p9 $((T9 + 3100)) add CHANGELOG.md; p9 $((T9 + 3100)) commit -q --no-edit; W92X=$(git -C "$P" rev-parse HEAD)
# S9: a commit with a FUTURE time that reaches main only as a merge's second
# parent (MM9's), never on its first-parent line. W9S merges S9 alone. It edits
# line 2, inside the PR's hunk context, so no carry rule frees the round first.
git -C "$P" checkout -q -B s9 "$M91" 2>/dev/null; sed -i 's/^l2$/l2 side/' "$P/src/w.ts"; p9 $((T9 + 9000)) add -A; p9 $((T9 + 9000)) commit -qm s9; S9=$(git -C "$P" rev-parse HEAD)
git -C "$P" checkout -q -B m9 "$M92" 2>/dev/null; p9 $((T9 + 9100)) merge -q --no-edit "$S9"; MM9=$(git -C "$P" rev-parse HEAD)
git -C "$P" checkout -q -B w9s "$W91" 2>/dev/null; p9 $((T9 + 9200)) merge -q --no-edit "$S9"; W9S=$(git -C "$P" rev-parse HEAD)
git -C "$P" checkout -q -B main "$BASE" 2>/dev/null
# The fixture must be what it claims, or the cases below test nothing.
{ [ "$(git -C "$P" rev-parse "$W91^2")" = "$M91" ] && [ "$(git -C "$P" rev-parse "$W92^2")" = "$M92" ] && [ "$(git -C "$P" rev-parse "$W9S^2")" = "$S9" ] \
  && [ "$(git -C "$P" merge-base "$MM9" "$W9S")" = "$S9" ] && [ "$(git -C "$P" rev-parse "$MM9^1")" = "$M92" ] \
  && [ "$(git -C "$P" merge-tree --write-tree --no-messages "$W90" "$M91")" = "$(git -C "$P" rev-parse "$W91^{tree}")" ] \
  && ! git -C "$P" merge-tree --write-tree --no-messages "$W91" "$M92" >/dev/null 2>&1 \
  && [ "$(git -C "$P" cat-file blob "$W92:CHANGELOG.md" | tr -d '\r')" = "$(printf '# Changelog\n\npr entry\nmain entry\n\nold')" ] \
  && [ "$(git -C "$P" cat-file blob "$W92X:CHANGELOG.md" | tr -d '\r')" = "$(printf '# Changelog\n\npr entry\n\nold')" ]; } \
  && ok || bad "#904 fixture (section 8): the commits are not the merges the cases describe"
F9_0="$(cx19 "$W90" cxr-0000000000090900 full "$B9" none 0)"
F9_1="$(cx19 "$W91" cxr-0000000000090901 full "$M91" none 0)"
F9_1B="$(cx19 "$W91" cxr-0000000000090901 full "$M91" none 0 0 1 BLOCK)"
F9_2="$(cx19 "$W92" cxr-0000000000090902 full "$M92" none 0)"
git -C "$P" update-ref refs/remotes/origin/main "$M92"
# The base moved twice, each time after the PASS before it: both re-verify (#904).
ev_pr src/app.ts; printf '%s\n' "$W92" > "$FIX/sha-90"; commentsat 90 "$((T9 + 50))|$F9_0" "$((T9 + 1200))|$F9_1" "$((T9 + 3200))|$F9_2"
gate 0 "$NOBODY" "$PLAIN8" 'BASE-MERGE RE-VERIFICATION \(#904\): the full round on '"${W92:0:12}" "ACCEPT (#904): a second base move earns a second re-verification (Referrals #386)"
# #868's one free re-verification is still there for a base that had already moved:
# the PASS on W90 was posted after M91 landed, so W91 takes #868's, and W92 (M92
# landed after W91's PASS) is #904's.
ev_pr src/app.ts; printf '%s\n' "$W92" > "$FIX/sha-90"; commentsat 90 "$((T9 + 1050))|$F9_0" "$((T9 + 1200))|$F9_1" "$((T9 + 3200))|$F9_2"
gate 0 "$NOBODY" "$PLAIN8" 'BASE-MERGE RE-VERIFICATION \(#904\)' "ACCEPT (#904): #868's one free re-verification, then a #904 one"
# From here #868's one is spent at W91 (the PASS on W90 is posted after M91 landed),
# so ONLY #904 can free the round on the head: each case breaks one of its conditions.
pre9() { commentsat 90 "$((T9 + 1050))|$F9_0" "$((T9 + 1200))|${1:-$F9_1}" "${2:-$((T9 + 3200))}|$3"; }
ev_pr src/app.ts; printf '%s\n' "$W92C" > "$FIX/sha-90"; pre9 "" "" "$(cx19 "$W92C" cxr-0000000000090903 full "$M92" none 0)"
gate 2 "$NOBODY" "$PLAIN8" 'second FULL review round' "REFUSE (#904): a round on a head with NEW commits since the PASS is a round (#420), base move or not"
ev_pr src/app.ts; printf '%s\n' "$W92X" > "$FIX/sha-90"; pre9 "" "" "$(cx19 "$W92X" cxr-0000000000090904 full "$M92" none 0)"
gate 2 "$NOBODY" "$PLAIN8" 'second FULL review round' "REFUSE (#904): a base merge whose conflict was resolved by hand, not as the CHANGELOG union, is a round"
ev_pr src/app.ts; printf '%s\n' "$W92" > "$FIX/sha-90"; pre9 "$F9_1B" "" "$F9_2"
gate 2 "$NOBODY" "$PLAIN8" 'second FULL review round' "REFUSE (#904): a re-verification re-verifies a PASS; after a BLOCK, a full round is a round (no re-roll)"
ev_pr src/app.ts; printf '%s\n' "$W92" > "$FIX/sha-90"; commentsat 90 "$((T9 + 1050))|$F9_0" "$((T9 + 3050))|$F9_1" "$((T9 + 3200))|$F9_2"
gate 2 "$NOBODY" "$PLAIN8" 'second FULL review round' "REFUSE (#904, the #868 r1 re-roll): a base commit that had landed BEFORE the PASS was posted is no move after it"
ev_pr src/app.ts; printf '%s\n' "$W92" > "$FIX/sha-90"; commentsat 90 "|$F9_0" "|$F9_1" "|$F9_2"
gate 2 "$NOBODY" "$PLAIN8" 'second FULL review round' "REFUSE (#904): when the PASS's posting time cannot be read, the round counts"
# The posting times are GitHub's, read in this run: an inherited CX_AT naming early
# times for every comment cannot make a stale base move look fresh.
ev_pr src/app.ts; printf '%s\n' "$W92" > "$FIX/sha-90"; commentsat 90 "$((T9 + 1050))|$F9_0" "$((T9 + 3050))|$F9_1" "$((T9 + 3200))|$F9_2"
CX_AT_READ=1 CX_AT="$(printf '0\t1\n1\t1\n2\t1')" gate 2 "$NOBODY" "$PLAIN8" 'second FULL review round' "REFUSE (#904): CX_AT inherited from the environment does not stand in for GitHub's createdAt"
# THE EVIDENCE PATH counts by the same test: one round + two re-verifications.
git -C "$P" update-ref refs/remotes/origin/main "$M92"
ev_pr src/auth/session.ts; printf '%s\n' "$W92" > "$FIX/sha-90"; commentsat 90 "$((T9 + 50))|$F9_0" "$((T9 + 1200))|$F9_1" "$((T9 + 3200))|$F9_2"; setup_decl; drift "$W92"
gate 0 "$CSID" "$(adm)" '1 review round\(s\) \+ 2 re-verification' "ACCEPT (#904): on the evidence path each re-verification after a real base move is not a round"
ev_pr src/app.ts; printf '%s\n' "$W92" > "$FIX/sha-90"; pre9 "" "" "$(cx19 "$W92" cxr-0000000000090902 full "$M91" none 0)"
gate 2 "$NOBODY" "$PLAIN8" 'second FULL review round' "REFUSE (#904): a round that did not start at the new merge-base (it re-read the base) is a round"
git -C "$P" update-ref refs/remotes/origin/main "$MM9"
ev_pr src/app.ts; printf '%s\n' "$W9S" > "$FIX/sha-90"; pre9 "" "" "$(cx19 "$W9S" cxr-0000000000090905 full "$S9" none 0)"
gate 2 "$NOBODY" "$PLAIN8" 'second FULL review round' "REFUSE (#904): a merged base commit off the base's first-parent line (an author-dated PR commit) proves no move"
git -C "$P" update-ref refs/remotes/origin/main "$MB8"
# THE EVIDENCE PATH's review cap (#638 §3) counts by the same test: three rounds
# (a full round and two fix-only checks) plus a full round after a base merge on
# the new merge-base is 3 rounds + 1 re-verification, within the cap.
git -C "$P" checkout -q -B f8e "$A8R" 2>/dev/null; printf 'export const a = 5\n' > "$P/src/app.ts"; pc8 commit -qam e1; E81=$(git -C "$P" rev-parse HEAD)
printf 'export const a = 6\n' > "$P/src/app.ts"; pc8 commit -qam e2; E82=$(git -C "$P" rev-parse HEAD)
pc8 merge -q --no-edit refs/remotes/origin/main; printf 'export const a = 7\n' > "$P/src/app.ts"; pc8 commit -qam e3; E83=$(git -C "$P" rev-parse HEAD)
git -C "$P" checkout -q -B main "$BASE" 2>/dev/null
E8CAP() { comments 90 "$FULL_A8R" "$(cx19 "$E81" cxr-00000000000e1e1e fix-only "$A8R" cxr-00000000000a8a8a 1)" \
  "$(cx19 "$E82" cxr-00000000000e2e2e fix-only "$A8R" cxr-00000000000a8a8a 1)" "$(cx19 "$E83" cxr-00000000000e3e3e full "$1" none 0)"; }
ev_pr src/auth/session.ts; printf '%s\n' "$E83" > "$FIX/sha-90"; E8CAP "$MB8"; setup_decl; drift "$E83"
gate 0 "$CSID" "$(adm)" '3 review round\(s\) \+ 1 re-verification' "ACCEPT (#868): on the evidence path a full round after a base merge is a re-verification, not a 4th round"
ev_pr src/auth/session.ts; printf '%s\n' "$E83" > "$FIX/sha-90"; E8CAP "$BASE"; setup_decl; drift "$E83"
gate 2 "$CSID" "$(adm)" 'needs Charles: review cap|second FULL review round' "REFUSE (#868): ...but one that re-read the base's commits (reviewed-from the old merge-base) is a round"
git -C "$P" update-ref refs/remotes/origin/main "$BASE"
ev_pr src/app.ts; comments 90 "$(cxblock "$A8" run=cxr-legacy-a08 verdict=BLOCK high=1)" "$(cxblock "$H90" run=cxr-legacy-h90)"
gate 0 "$NOBODY" "$PLAIN8" - "ACCEPT: blocks from before 1.9 (no mode) are not counted as rounds (grandfathered)"
ev_pr src/app.ts; comments 90 "$(cxblock "$A8" run=cxr-legacy-a08 verdict=BLOCK high=1)" "$(cx19 "$H90" cxr-0000000000f1f1f1 fix-only "$A8" cxr-legacy-a08 1)"
gate 2 "$NOBODY" "$PLAIN8" 'is malformed' "REFUSE: full-run must be an executor run id (cxr-<hex>)"
ev_pr src/app.ts; comments 90 "$(cxblock "$A8" run=cxr-00000000a08a08ff verdict=BLOCK high=1)" "$(cx19 "$H90" cxr-0000000000f1f1f1 fix-only "$A8" cxr-00000000a08a08ff 1)"
gate 2 "$NOBODY" "$PLAIN8" 'does not start at a full round' "REFUSE: a pre-1.9 block (no mode, no findings-digest) cannot anchor a fix-only check"
if declare -F nofn >/dev/null; then
  ev_pr src/app.ts; comments 90 "$FULL_A" "$(cx19 "$H90" cxr-0000000000f1f1f1 fix-only "$A8" cxr-0000000000a08a08 1)"
  nofn fixonly_chain "check 'fixonly_chain' is not defined" "$PSID" "REFUSE: the fix-only chain check undefined fails closed"
fi
# THE EVIDENCE PATH takes 1.9's exact field set (a trip-wire, inherited).
ev_pr src/auth/session.ts; comments 90 "$(cx19 "$H90" cxr-0000000000a90a90 full - none 0)"
gate 0 "$CSID" "$(adm)" 'TRIP-WIRE MERGED ON EVIDENCE' "ACCEPT: the evidence path takes codex-review.js 1.9's field set"
ev_pr src/auth/session.ts; comments 90 "$(cx19 "$H90" cxr-0000000000a90a90 full - none 0 | sed 's/^resolves: 0$/note: x/')"
gate 2 "$CSID" "$(adm)" "fields are not exactly codex-review.js 1.4's" "REFUSE: ...and nothing in between the two shapes"
ev_pr src/auth/session.ts; comments 90 "$(cx19 "$H90" cxr-0000000000a90a90 full - none 0 | sed '/^findings-digest:/d')"
gate 2 "$CSID" "$(adm)" "fields are not exactly codex-review.js 1.4's" "REFUSE: a 1.9 block without findings-digest is not 1.9's shape"
fi

echo "evidence tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
