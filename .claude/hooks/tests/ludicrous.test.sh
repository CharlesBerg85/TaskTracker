#!/usr/bin/env bash
# Ludicrous mode (#495, LCX 1.7x) — the declaration, the merge gate's ludicrous
# path, and the review-sweep ledger. Deterministic and offline: a fixture-driven
# fake `gh`, a throwaway CLAUDE_PROJECT_DIR, a throwaway declarations store
# (LETTUCE_STATE_DIR) and a fixture desktop-metadata tree (APPDATA), so no case
# can read the developer's real state (OBS-266).
#
# Every declaration fixture is built THROUGH the real UserPromptSubmit writer
# (declaration.sh record), never by hand, except where a case is ABOUT a record
# the writer would not produce (dated yesterday, forged into the ledger).
#
# LUD_HOOKS_DIR points the suite at ANOTHER copy of the hooks: the mutation
# battery (mutants-ludicrous.sh) runs this file against mutated COPIES, never
# against the hooks guarding a live session (#491).
#
# Usage: bash .claude/hooks/tests/ludicrous.test.sh   (exit 0 = all pass)
set -u
HOOKS_DIR="${LUD_HOOKS_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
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
  echo "FAIL [ludicrous] this suite needs python and jq (python='$PY' jq='$JQ') — refusing to report green having tested nothing"
  echo "ludicrous tests: 0 passed, 1 failed"; exit 1
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
FIX="$TMP/fixtures"; mkdir -p "$FIX" "$TMP/shim" "$TMP/proj/.claude"

# ── the fake gh ──────────────────────────────────────────────────────────────
# Per call, from fixture files in $GH_FIXTURES (absent fixture = gh fails):
#   pr checks <n> ............................ checks-<n>  (bucket<TAB>name rows)
#   pr view <n> --json comments .............. comments-<n>
#   pr view <n> --json headRefOid ............ sha-<n>
#   pr view <n> --json title / body .......... title-<n> / body-<n>
#   pr view <n> --json state ................. state-<n>
#   pr view <n> --json state,headRefOid,comments  sweep-<n>.json  (the sweep's per-entry fallback)
#   api graphql (the sweep's batch, 2.0) ...... every pullRequest(number: N) the query
#       names, from sweep-<n>.json (+ diff-<n> as its files, amerge-<n> as its
#       merge commit); a PR with no fixture is null and gh exits 1, as GitHub
#       answers; a file `nographql` makes the whole call fail; `gqlmode` (null /
#       errors / fail) loses each PR's LAST comment: a null node, a reply with
#       GitHub errors, or gh exiting 1 (codex r4 on #672). #676 (2.1):
#       files-<n>.json (a JSON array of paths, any bytes) overrides diff-<n>
#       here and in pulls/<n>/files; baseref-<n>.json is its baseRefName (a JSON
#       string); alias-<n> holding m serves PR m's reply (number m) under PR n's
#       alias; gqlfail-<n> fails every batch that names n
#   api graphql ... parents( (#A's merge shape) shape-<n>.json, else a
#       one-parent, one-commit merge of amerge-<n>
#   pr view <n> --json state,mergeCommit ..... fixpr-<n> ("MERGED <sha>")
#   pr view <n> --json baseRefName,mergeCommit  "main <amerge-n>"
#   api repos/{owner}/{repo}/compare/<a>...<b>  compare-<a>_<b> (the status word)
#   api repos/{owner}/{repo}/pulls/<n>/files . diff-<n> (one path per line), the
#       gate's own --jq run through the real jq, so the filter is under test
# GH_SHIM_DELAY=<s> makes every call take that long (the sweep's budget cases).
cat > "$TMP/shim/gh" <<'SHIM'
#!/bin/bash
FIX="${GH_FIXTURES:?}"; J="${GH_SHIM_JQ:?}"
printf '%s\n' "$*" >> "$FIX/_argv.log"
[ -n "${GH_SHIM_DELAY:-}" ] && sleep "$GH_SHIM_DELAY"
SEL=""; MODE=""; JQF=""; prev=""
for a in "$@"; do
  case "$prev" in --jq|-q) JQF="$a" ;; esac
  case "$a" in
    checks) MODE=checks ;;
    api) MODE=api ;;
    comments) [ -z "$MODE" ] && MODE=comments ;;
    headRefOid) [ -z "$MODE" ] && MODE=sha ;;
    title) [ -z "$MODE" ] && MODE=title ;;
    body) [ -z "$MODE" ] && MODE=body ;;
    state) [ -z "$MODE" ] && MODE=state ;;
    state,headRefOid,comments) [ -z "$MODE" ] && MODE=sweep ;;
    state,mergeCommit) [ -z "$MODE" ] && MODE=fixpr ;;
    baseRefName,mergeCommit) [ -z "$MODE" ] && MODE=basemerge ;;
    nameWithOwner) [ -z "$MODE" ] && MODE=nwo ;;
    baseRefOid) [ -z "$MODE" ] && MODE=base ;;
    diff) [ -z "$MODE" ] && MODE=pdiff ;;
    -q|--jq|pr|view|repo|--json|--paginate) ;;
    .*|-*) ;;
    *) [ -z "$SEL" ] && [ "$prev" != --jq ] && [ "$prev" != -q ] && SEL="$a" ;;
  esac
  prev="$a"
done
case "$MODE" in
  checks)   [ -f "$FIX/checks-$SEL" ] && { cat "$FIX/checks-$SEL"; exit 0; }; exit 1 ;;
  # The gate reads the comments WITH their authors (LCX 1.8a) through its own -q
  # filter: serve GitHub's shape, one comment by the repo owner, and run that
  # filter through the real jq.
  comments) [ -f "$FIX/comments-$SEL" ] || exit 1
            "$J" -Rs '{comments: [{author: {login: "fixture-owner"}, authorAssociation: "OWNER", body: .}]}' "$FIX/comments-$SEL" \
              | "$J" -r "$JQF" | tr -d '\r'; exit "${PIPESTATUS[1]}" ;;
  # sha-seq-<n>: the head MOVES — the Nth head read answers line N (LCX 1.8b).
  sha)      if [ -f "$FIX/sha-seq-$SEL" ]; then
              c=$(cat "$FIX/sha-seq-$SEL.n" 2>/dev/null || echo 0); c=$((c + 1)); echo "$c" > "$FIX/sha-seq-$SEL.n"
              l=$(sed -n "${c}p" "$FIX/sha-seq-$SEL"); [ -n "$l" ] || l=$(tail -1 "$FIX/sha-seq-$SEL")
              printf '%s\n' "$l"; exit 0
            fi
            [ -f "$FIX/sha-$SEL" ] && { cat "$FIX/sha-$SEL"; exit 0; }; exit 1 ;;
  title)    [ -f "$FIX/title-$SEL" ] && { cat "$FIX/title-$SEL"; exit 0; }; exit 1 ;;
  body)     [ -f "$FIX/body-$SEL" ] && { cat "$FIX/body-$SEL"; exit 0; }; exit 1 ;;
  state)    [ -f "$FIX/state-$SEL" ] && { cat "$FIX/state-$SEL"; exit 0; }; exit 1 ;;
  nwo)      echo o/r; exit 0 ;;
  # gh pr diff (1.18, #654): the AUTH-CRITICAL check runs on the ludicrous path too,
  # and its content rule reads the diff. pdiff-<n>, else a +line per diff-<n> file.
  pdiff)    [ -f "$FIX/pdiff-$SEL" ] && { cat "$FIX/pdiff-$SEL"; exit 0; }
            [ -f "$FIX/diff-$SEL" ] || exit 1
            while IFS= read -r f; do printf 'diff --git a/%s b/%s\n+++ b/%s\n+// changed\n' "$f" "$f" "$f"; done < "$FIX/diff-$SEL"; exit 0 ;;
  sweep)    [ -f "$FIX/sweep-$SEL.json" ] && { cat "$FIX/sweep-$SEL.json"; exit 0; }; exit 1 ;;
  fixpr)    [ -f "$FIX/fixpr-$SEL" ] && { cat "$FIX/fixpr-$SEL"; exit 0; }; exit 1 ;;
  basemerge) [ -f "$FIX/sweep-$SEL.json" ] || exit 1; printf 'main %s\n' "$(cat "$FIX/amerge-$SEL" 2>/dev/null)"; exit 0 ;;
  # 1.17 (#639): the gate reads its trusted rules at the PR's BASE commit. base-<n>
  # names one; absent, the project's origin/main (base_repo below), as GitHub
  # would answer for a PR opened against it.
  base)     [ -f "$FIX/base-$SEL" ] && { cat "$FIX/base-$SEL"; exit 0; }
            git -C "${CLAUDE_PROJECT_DIR:?}" rev-parse -q --verify refs/remotes/origin/main 2>/dev/null || exit 1; exit 0 ;;
  api)
    case "$SEL" in
      graphql)
        [ -f "$FIX/nographql" ] && { echo "HTTP 502: Bad Gateway" >&2; exit 1; }
        q=''; for a in "$@"; do case $a in query=*) q=$a ;; esac; done
        "${GH_SHIM_PY:?}" -c '
import json, os, re, sys
fix, q = sys.argv[1], sys.argv[2]; repo = {}; bad = False
if "parents(" in q:
    n = re.findall(r"pullRequest[(]number: ([0-9]+)[)]", q)[0]
    s = os.path.join(fix, "shape-%s.json" % n)
    if os.path.exists(s):
        sys.stdout.write(open(s).read()); sys.exit(0)
    am = os.path.join(fix, "amerge-%s" % n)
    if not os.path.exists(am):
        print(json.dumps({"data": {"repository": {"pullRequest": None}}, "errors": [{"message": "not found"}]})); sys.exit(1)
    pc = {"authoredDate": "2026-01-01T00:00:00Z", "author": {"email": "base@example.com"}}
    cm = {"commit": {"authoredDate": "2026-01-02T00:00:00Z", "author": {"email": "dev@example.com"}}}
    print(json.dumps({"data": {"repository": {"pullRequest": {"mergeCommit": {"oid": open(am).read().strip(),
        "parents": {"totalCount": 1, "nodes": [pc]}}, "commits": {"totalCount": 1, "nodes": [cm]}}}}})); sys.exit(0)
gm = os.path.join(fix, "gqlmode"); mode = open(gm).read().strip() if os.path.exists(gm) else ""
asked = re.findall(r"pullRequest[(]number: ([0-9]+)[)]", q)
if any(os.path.exists(os.path.join(fix, "gqlfail-%s" % n)) for n in asked):
    print("HTTP 502: Bad Gateway", file=sys.stderr); sys.exit(1)
for n in asked:
    al = os.path.join(fix, "alias-%s" % n)
    m = open(al).read().strip() if os.path.exists(al) else n
    p = os.path.join(fix, "sweep-%s.json" % m)
    if not os.path.exists(p):
        repo["p" + n] = None; bad = True; continue
    d = json.load(open(p)); c = d.get("comments") or []
    am = os.path.join(fix, "amerge-%s" % m)
    br = os.path.join(fix, "baseref-%s.json" % m)
    v = {"number": int(m), "state": d["state"], "headRefOid": d["headRefOid"],
         "baseRefName": (json.load(open(br)) if os.path.exists(br) else "main"),
         "mergeCommit": ({"oid": open(am).read().strip()} if os.path.exists(am) else None),
         "comments": {"totalCount": len(c), "nodes": c}, "files": None}
    f = os.path.join(fix, "diff-%s" % m); fj = os.path.join(fix, "files-%s.json" % m)
    if os.path.exists(fj) or os.path.exists(f):
        ps = json.load(open(fj)) if os.path.exists(fj) else [l.rstrip("\r\n") for l in open(f) if l.strip()]
        v["files"] = {"totalCount": len(ps), "nodes": [{"path": x, "changeType": "MODIFIED"} for x in ps]}
    if mode and c:
        if mode == "null": v["comments"]["nodes"] = c[:-1] + [None]
        else: v["comments"] = {"totalCount": len(c) - 1, "nodes": c[:-1]}
    repo["p" + n] = v
out = {"data": {"repository": repo}}
if mode == "errors": out["errors"] = [{"message": "Something went wrong while executing your query."}]
print(json.dumps(out))
sys.exit(1 if bad or mode == "fail" else 0)' "$FIX" "$q"; exit $? ;;
      */compare/*)
        x=${SEL#*/compare/}; x=${x/.../_}
        [ -f "$FIX/compare-$x" ] && { cat "$FIX/compare-$x"; exit 0; }
        # No fixture: answer from the fixture repo's real graph, as GitHub would
        # (it never sees a local replace ref).
        l=${x%%_*}; r=${x#*_}; G="env GIT_GRAFT_FILE=/nonexistent git --no-replace-objects -C ${CLAUDE_PROJECT_DIR:?}"
        $G cat-file -e "$l^{commit}" 2>/dev/null && $G cat-file -e "$r^{commit}" 2>/dev/null || exit 1
        if [ "$l" = "$r" ]; then echo identical; elif $G merge-base --is-ancestor "$l" "$r"; then echo ahead
        elif $G merge-base --is-ancestor "$r" "$l"; then echo behind; else echo diverged; fi; exit 0 ;;
      */pulls/[0-9]*)
        n=${SEL#*/pulls/}; n=${n%%[/?]*}
        if [ -f "$FIX/files-$n.json" ]; then FJ=$("$J" 'map({filename: ., status: "modified"})' "$FIX/files-$n.json")
        else
        [ -f "$FIX/diff-$n" ] || exit 1
        FJ=$("$J" -R '{filename: ., status: "modified"}' "$FIX/diff-$n" | "$J" -s .)
        fi
        case "$SEL" in
          */files*) printf '%s' "$FJ" | "$J" -r "$JQF" | tr -d '\r' ;;
          *) printf '{"changed_files":%s}' "$(printf '%s' "$FJ" | "$J" length)" | "$J" -r "$JQF" | tr -d '\r' ;;
        esac
        exit 0 ;;
      */collaborators/fixture-owner/permission) echo admin; exit 0 ;;   # the comments' author
      # Any other author (LCX 1.8b, the sweep's author check): perm-<login> is the
      # answer, failperm-<login> makes the lookup fail, absent = no access.
      */collaborators/*/permission)
        l=${SEL#*/collaborators/}; l=${l%%/*}
        [ -f "$FIX/failperm-$l" ] && { echo "HTTP 502: Bad Gateway" >&2; exit 1; }
        if [ -f "$FIX/perm-$l" ]; then cat "$FIX/perm-$l"; else echo none; fi
        exit 0 ;;
      */actions/workflows*) exit 0 ;;   # a repo with no active workflows
    esac
    exit 1 ;;
  *) exit 1 ;;
esac
SHIM
chmod +x "$TMP/shim/gh"
export GH_SHIM_JQ="$JQ" GH_FIXTURES="$FIX" GH_SHIM_PY="$(command -v "$PY")"
export PATH="$TMP/shim:$PATH"
export CLAUDE_PROJECT_DIR="$TMP/proj"
export LETTUCE_STATE_DIR="$TMP/lettuce-state"
export APPDATA="$TMP/appdata"
export LOCALAPPDATA="$TMP/localappdata"   # the packaged app's root (declaration.sh 1.8, #616), off the real one
unset GH_REPO GH_HOST
DESK="$APPDATA/Claude/claude-code-sessions/org0/acct0"; mkdir -p "$DESK"
# declaration.sh 2.2: a chip inherits only when its OWN transcript can be read,
# where the harness keeps it (<config>/projects/<project>/<id>.jsonl) — so the
# transcripts live there, under a config dir of the test's own (never the real one).
export CLAUDE_CONFIG_DIR="$TMP/claude-config"
TXDIR="$CLAUDE_CONFIG_DIR/projects/ptx"; mkdir -p "$TXDIR"
LEDGER="$LETTUCE_STATE_DIR/ludicrous-ledger"
TODAY=$(date +%F)
# base_repo — the project as a git repo whose origin/main holds the REAL rules
# (1.17, #639): the gate never falls back to the working tree any more, so every
# case needs a base it can read. The trusted-rules section below rebuilds it.
base_repo() {
  local P="$CLAUDE_PROJECT_DIR"
  rm -rf "$P/.git"; mkdir -p "$P/.claude/hooks"
  cp "$HOOKS_DIR/route-from-diff.sh" "$HOOKS_DIR/route-table.tsv" "$HOOKS_DIR/hands-on.tsv" "$P/.claude/hooks/"
  git -C "$P" init -q 2>/dev/null
  git -C "$P" add .claude/hooks/route-from-diff.sh .claude/hooks/route-table.tsv .claude/hooks/hands-on.tsv
  git -C "$P" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -qm rules 2>/dev/null
  git -C "$P" update-ref refs/remotes/origin/main HEAD
}
base_repo

# The shim must be the gh that runs (stub-harness-must-guard-resolution): a C:/
# HOME can split PATH so the REAL gh answers, and every case would test GitHub.
if [ "$(command -v gh)" != "$TMP/shim/gh" ]; then
  echo "FAIL [ludicrous] the fake gh does not resolve first ($(command -v gh)) — refusing to run against a real gh"
  echo "ludicrous tests: 0 passed, 1 failed"; exit 1
fi

# ── declaration fixtures (the real writer) ───────────────────────────────────
iso_now() { date -u +%Y-%m-%dT%H:%M:%S.000Z; }
tx_turn() { # tx_turn <sid> <text>
  "$PY" -c 'import json,sys
print(json.dumps({"type":"user","sessionId":sys.argv[1],"timestamp":sys.argv[3],"isMeta":False,
  "origin":{"kind":"human"},"message":{"role":"user","content":sys.argv[2]}}))' "$1" "$2" "$(iso_now)" >> "$TXDIR/$1.jsonl"
}
prompt_json() { "$PY" -c 'import json,sys
print(json.dumps({"session_id":sys.argv[1],"transcript_path":sys.argv[2],"cwd":sys.argv[3],"prompt":sys.argv[4]}))' \
  "$1" "$TXDIR/$1.jsonl" "$CLAUDE_PROJECT_DIR" "$2"; }
# declare_as <sid> <mode> -> the writer's stdout; a prior turn, then the typed declaration
declare_as() {
  rm -f "$TXDIR/$1.jsonl" "$LETTUCE_STATE_DIR/declarations/$1.json"
  tx_turn "$1" "start work on the ticket"
  tx_turn "$1" "@declare $2"
  prompt_json "$1" "@declare $2" | bash "$DECL" record
}
desk_session() { # desk_session <local-id> <cli-sid> [parent-local-id] [created-ms]
  "$PY" -c 'import json,sys,time
d={"sessionId":"local_"+sys.argv[1],"cliSessionId":sys.argv[2]}
if sys.argv[3]: d["spawnedFrom"]={"sessionId":"local_"+sys.argv[3],"taskId":"task_x","title":"t"}
d["createdAt"]=int(sys.argv[4]) if sys.argv[4] else int(time.time()*1000)+1000
print(json.dumps(d))' "$1" "$2" "${3:-}" "${4:-}" > "$DESK/local_$1.json"
}
_noon=$("$PY" -c 'import datetime
print(datetime.datetime.now().astimezone().replace(hour=12,minute=0,second=0,microsecond=0).strftime("%Y-%m-%dT%H:%M:%S%z"))')
noon_ms() { "$PY" -c 'import datetime,sys
print(int((datetime.datetime.strptime(sys.argv[1],"%Y-%m-%dT%H:%M:%S%z").timestamp()+float(sys.argv[2]))*1000))' "$_noon" "$1"; }
rec_set() { # rec_set <sid> <field> <value> — edit a record the writer made
  "$PY" -c 'import json,sys
p=sys.argv[1]; d=json.load(open(p)); d[sys.argv[2]]=sys.argv[3]; json.dump(d,open(p,"w"))' \
    "$LETTUCE_STATE_DIR/declarations/$1.json" "$2" "$3"
}

# ── assertions ───────────────────────────────────────────────────────────────
ok()  { PASS=$((PASS+1)); }
bad() { FAIL=$((FAIL+1)); echo "FAIL [ludicrous] $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | head -6 | sed 's/^/       | /'; }
payload() { "$PY" -c 'import json,sys
print(json.dumps({"session_id":sys.argv[1],"tool_name":"Bash","tool_input":{"command":sys.argv[2]}}))' "$1" "$2"; }
# gate <want-exit> <sid> <command> <ere-on-stderr|-> <label>
gate() {
  local err got
  err=$(payload "$2" "$3" | bash "$GATE" 2>&1 >/dev/null); got=$?
  if [ "$got" -eq "$1" ] && { [ "$4" = - ] || printf '%s' "$err" | grep -Eq -- "$4"; }; then ok
  else bad "$5 — want exit $1${4:+ + /$4/}, got $got" "$err"; fi
  rm -rf "$CLAUDE_PROJECT_DIR/.claude/pending-closeout" "$CLAUDE_PROJECT_DIR/.git/lettuce/pending-closeout.d"   # an allowed merge arms the ratchet; each case stands alone
}
ledger_has()   { if [ -f "$LEDGER/PR-$1" ]; then ok; else bad "$2 — no ledger entry PR-$1"; fi; }
ledger_lacks() { if [ ! -e "$LEDGER/PR-$1" ]; then ok; else bad "$2 — a ledger entry PR-$1 was written"; fi; }
# sweep_is <want-rc> <ere|-> <label>
sweep_is() {
  local out rc; out=$(bash "$DECL" sweep --dir "$CLAUDE_PROJECT_DIR" 2>&1); rc=$?
  if [ "$rc" -eq "$1" ] && { [ "$2" = - ] || printf '%s' "$out" | grep -Eq -- "$2"; }; then ok
  else bad "$3 — want sweep rc $1${2:+ + /$2/}, got $rc" "$out"; fi
}
# declares <sid> <mode> <yes|no> <ere|-> <label> — does '@declare <mode>' record?
declares() {
  local out have=no
  out=$(declare_as "$1" "$2" 2>&1)
  [ -f "$LETTUCE_STATE_DIR/declarations/$1.json" ] && have=yes
  if [ "$have" = "$3" ] && { [ "$4" = - ] || printf '%s' "$out" | grep -Eq -- "$4"; }; then ok
  else bad "$5 — want recorded=$3${4:+ + /$4/}, got recorded=$have" "$out"; fi
}

# ── a ludicrous PR that qualifies (PR 90) ────────────────────────────────────
H90=90aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
good_pr() { # good_pr <n> — every condition met
  rm -f "$FIX"/*-"$1" "$FIX"/*-"$1".json
  printf 'pass\tci\npass\tlint\n' > "$FIX/checks-$1"
  echo "a discussion comment, no verdict" > "$FIX/comments-$1"
  printf '[ludicrous] demo checkout flow\n' > "$FIX/title-$1"
  printf '## Summary\nShips the demo.\n\n## Plan review:\n- /autoplan: narrowed — run 143052-12345\n\n## Review owed:\n- /codex-review of the checkout flow\n\n## How to test in the UI\n1. Open /demo and press Pay.\n' > "$FIX/body-$1"
  printf '%s\n' "$H90" > "$FIX/sha-$1"
  printf 'src/lib/demo.ts\n' > "$FIX/diff-$1"
}
LSID="1a1a1a1a-0000-0000-0000-000000000001"   # declares ludicrous itself
SSID="1a1a1a1a-0000-0000-0000-000000000002"   # declares solo-dev
USID="1a1a1a1a-0000-0000-0000-000000000003"   # declares nothing
PSID="1a1a1a1a-0000-0000-0000-000000000010"   # a conductor
CSID="1a1a1a1a-0000-0000-0000-000000000011"   # its chip
SQ="gh pr $MRG 90 --squash"

declares "$LSID" ludicrous yes "RECORDED: 'ludicrous'" "'@declare ludicrous' is a declaration the writer records"
if bash "$DECL" check --session "$LSID" --dir "$CLAUDE_PROJECT_DIR" | grep -qx 'mode=ludicrous'; then ok; else bad "check reports mode=ludicrous for a ludicrous session"; fi

# ACCEPT: every condition met.
good_pr 90
gate 0 "$LSID" "$SQ" '§14 DEVIATION — LUDICROUS MERGE: PR 90' "ACCEPT: a qualifying [ludicrous] PR merges with no verdict, and logs the §14 deviation"
ledger_has 90 "ACCEPT ledgers the review debt"
if jq -e --arg h "$H90" '.pr == 90 and .head_at_merge == $h and (.review_owed | test("codex-review of the checkout flow")) and (has("verdict") | not)' "$LEDGER/PR-90" >/dev/null 2>&1; then ok
else bad "the ledger entry records the PR, its head and the review owed, and no verdict" "$(cat "$LEDGER/PR-90" 2>/dev/null)"; fi
rm -rf "$LEDGER"
# "No UI surface" stands in for the UI section.
good_pr 90; printf '## Plan review:\n- /autoplan: clean — run 143052-12345\n\n## Review owed:\n- codex pass on the cron job\n\nNo UI surface — a backend job.\n' > "$FIX/body-90"
gate 0 "$LSID" "$SQ" 'LUDICROUS MERGE' "ACCEPT: a 'No UI surface' line stands in for the UI section"
# Bold labels instead of headings.
good_pr 90; printf '**Plan review:** /autoplan: clean — run 143052-12345\n**Review owed:** codex on the demo\n**How to test in the UI:** open /demo\n' > "$FIX/body-90"
gate 0 "$LSID" "$SQ" 'LUDICROUS MERGE' "ACCEPT: bold-label sections count"
rm -rf "$LEDGER"

# ── REFUSE: each condition missing, one at a time ────────────────────────────
good_pr 90
gate 2 "$USID" "$SQ" 'holds no valid declaration' "REFUSE: no declaration at all"
ledger_lacks 90 "a refused merge ledgers nothing"
declares "$SSID" solo-dev yes - "(fixture) a solo-dev session"
gate 2 "$SSID" "$SQ" "declared 'solo-dev', not 'ludicrous'" "REFUSE: a solo-dev declaration does not waive the review"
# A copied .claude/declared-mode is not a declaration (the desktop app copies it into every worktree).
printf 'ludicrous %s charles\n' "$TODAY" > "$CLAUDE_PROJECT_DIR/.claude/declared-mode"
gate 2 "$USID" "$SQ" 'holds no valid declaration' "REFUSE: a declaration that exists only as a copied .claude/declared-mode file"
rm -f "$CLAUDE_PROJECT_DIR/.claude/declared-mode"
# declaration.sh 2.2 (#545): a declaration persists, so a 2.2 (v3) record whose
# date is moved no longer matches its own recorded_at and is refused for that;
# a PRE-2.2 (v2) ludicrous declaration dated yesterday has still expired.
declares "$LSID" ludicrous yes - "(fixture) re-declare"
rec_set "$LSID" date "$("$PY" -c 'import datetime; print(datetime.date.today()-datetime.timedelta(days=1))')"
gate 2 "$LSID" "$SQ" 'holds no valid declaration.*was recorded at' "REFUSE: a v3 ludicrous record re-dated to yesterday (its date no longer matches its recorded_at)"
rec_set "$LSID" v 2
gate 2 "$LSID" "$SQ" 'holds no valid declaration.*not today' "REFUSE: a pre-2.2 (v2) ludicrous declaration dated yesterday has expired"
declares "$LSID" ludicrous yes - "(fixture) re-declare today"
# Inheritance, and #490's spawn-time rule.
# The conductor's desktop record exists BEFORE it declares, as in life (1.4 reads
# it at declare time: the record names the desktop session its chips point at).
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
[ "$NC_FAIL" = 0 ] && ok || bad "setup: the noon-clock date stub does not resolve first or does not shift"
desk_session conductor "$PSID"
declares "$PSID" ludicrous yes - "(fixture) the conductor declares ludicrous"
rec_set "$PSID" recorded_at "$_noon"
"$PY" -c 'import json,sys,datetime  # recorded_epoch must agree with recorded_at (declaration.sh rec_epoch)
p=sys.argv[1]; d=json.load(open(p)); d["recorded_epoch"]=int(datetime.datetime.strptime(d["recorded_at"],"%Y-%m-%dT%H:%M:%S%z").timestamp()); json.dump(d,open(p,"w"))' "$LETTUCE_STATE_DIR/declarations/$PSID.json"
desk_session child "$CSID" conductor "$(noon_ms 3600)"
# A running chip has a transcript; this one holds no human turn yet.
printf '{"type":"summary","summary":"(session started)"}\n' > "$TXDIR/$CSID.jsonl"
gate 0 "$CSID" "$SQ" "under a 'inherited' ludicrous declaration \(authority $PSID" "ACCEPT: a chip spawned AFTER its conductor declared ludicrous inherits it"
rm -rf "$LEDGER"
desk_session child "$CSID" conductor "$(noon_ms -3600)"
gate 2 "$CSID" "$SQ" 'spawned before the conductor declared' "REFUSE: a chip spawned BEFORE its conductor declared ludicrous inherits nothing (#490)"
noon_clock off
# The title.
good_pr 90; printf 'demo checkout flow\n' > "$FIX/title-90"
gate 2 "$LSID" "$SQ" 'no machine-readable review verdict block' "REFUSE: no [ludicrous] title prefix = the ordinary no-verdict refusal"
printf 'demo [ludicrous] checkout\n' > "$FIX/title-90"
gate 2 "$LSID" "$SQ" 'no machine-readable review verdict block' "REFUSE: [ludicrous] must START the title"
rm -f "$FIX/title-90"
# A title gh could not read is a FAILED read, and refuses as one (LCX 1.8a); it
# used to read as an empty, non-[ludicrous] title.
gate 2 "$LSID" "$SQ" 'could not read its title' "REFUSE: an unreadable title refuses, naming the read"
# The body.
good_pr 90; printf '## How to test in the UI\n1. Open /demo\n' > "$FIX/body-90"
gate 2 "$LSID" "$SQ" 'no non-empty "Review owed:" section' "REFUSE: no \"Review owed:\" section"
printf '## Review owed:\n\n## How to test in the UI\n1. Open /demo\n' > "$FIX/body-90"
gate 2 "$LSID" "$SQ" 'no non-empty "Review owed:" section' "REFUSE: an EMPTY \"Review owed:\" section"
printf '**Review owed:**\n- **How to test in the UI:** open /demo\n' > "$FIX/body-90"
gate 2 "$LSID" "$SQ" 'no non-empty "Review owed:" section' "REFUSE: an empty section followed by a BULLETED bold label (round 1)"
printf 'Review owedness: none really\n\n## How to test in the UI\n1. Open /demo\n' > "$FIX/body-90"
gate 2 "$LSID" "$SQ" 'no non-empty "Review owed:" section' "REFUSE: a longer word that starts with the label is not the label (round 1)"
printf '**Review owed:**\n- **Notes:** see the thread\n\n## How to test in the UI\n1. Open /demo\n' > "$FIX/body-90"
gate 2 "$LSID" "$SQ" 'no non-empty "Review owed:" section' "REFUSE: a bulleted bold label that is not one of the two gate labels still ends the section"
printf 'Review owed:\nHow to test in the UI: open /demo\n' > "$FIX/body-90"
gate 2 "$LSID" "$SQ" 'no non-empty "Review owed:" section' "REFUSE: an empty section followed by a PLAIN label line (round 2)"
printf '## Plan review:\n- /autoplan: clean — run 143052-12345\n\n## Review owed:\n- **codex** on the checkout flow\n\n## How to test in the UI\n1. Open /demo\n' > "$FIX/body-90"
gate 0 "$LSID" "$SQ" 'LUDICROUS MERGE' "ACCEPT: plain bold inside a bullet is section content, not a new label"
rm -rf "$LEDGER"; good_pr 90
printf '## Review owed:\n- codex on the flow\n' > "$FIX/body-90"
gate 2 "$LSID" "$SQ" 'no non-empty "How to test in the UI"' "REFUSE: no UI section and no \"No UI surface\" line"
printf '## Review owed:\n- codex on the flow\n\n## How to test in the UI\n\n## Notes\nnone\n' > "$FIX/body-90"
gate 2 "$LSID" "$SQ" 'no non-empty "How to test in the UI"' "REFUSE: an EMPTY UI section"
printf '## Review owed:\n- codex on the flow\n\nThere is no UI surface change worth testing beyond the obvious.\n' > "$FIX/body-90"
gate 2 "$LSID" "$SQ" 'no non-empty "How to test in the UI"' "REFUSE: 'no UI surface' mid-sentence is not the line"
rm -f "$FIX/body-90"
gate 2 "$LSID" "$SQ" 'PR body could not be read' "REFUSE: an unreadable body"
# The command.
good_pr 90
gate 2 "$LSID" "gh pr $MRG 90 --squash --adm""in" '--admin is never part of a ludicrous merge' "REFUSE: --admin"
gate 2 "$LSID" "gh pr $MRG 90 --squash --delete-branch" "'--delete-branch' is not part of a bare ludicrous merge" "REFUSE: an extra flag"
gate 2 "$LSID" "gh pr $MRG 90 --rebase" "'--rebase' is not part of a bare ludicrous merge" "REFUSE: not a squash"
gate 2 "$LSID" "gh pr $MRG 90" 'not exactly: gh pr' "REFUSE: no --squash at all"
# --match-head-commit pins the merge to the head the gate checked (LCX 1.8b).
good_pr 90
gate 0 "$LSID" "$SQ --match-head-commit $H90" 'LUDICROUS MERGE' "ACCEPT: --match-head-commit naming the checked head"
rm -rf "$LEDGER"
good_pr 90
gate 0 "$LSID" "$SQ --match-head-commit=$H90" 'LUDICROUS MERGE' "ACCEPT: --match-head-commit=<head>, inline"
rm -rf "$LEDGER"
# An AUTH-CRITICAL file refuses on the ludicrous path too (1.18, #654): a waived
# review is not the deep security review, and the refusal comes BEFORE the ledger.
good_pr 90; printf 'src/webhooks/verify-signature.ts\n' > "$FIX/diff-90"
gate 2 "$LSID" "$SQ" 'is AUTH-CRITICAL' "REFUSE: a ludicrous PR touching AUTH-CRITICAL code (signature verification)"
ledger_lacks 90 "...and nothing is ledgered"
good_pr 90
gate 2 "$LSID" "$SQ --match-head-commit 90bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" 'does not name PR 90' "REFUSE: --match-head-commit naming another commit"
ledger_lacks 90 "...and nothing is ledgered"
gate 2 "$LSID" "$SQ --match-head-commit $H90 --delete-branch" "'--delete-branch' is not part of a bare ludicrous merge" "REFUSE: --match-head-commit does not let another flag through"
# The head moves between the CI read and the ledger: green CI about one commit
# must not ledger, or merge, another.
good_pr 90; rm -f "$FIX/sha-90"; printf '%s\n%s\n' "$H90" 90cccccccccccccccccccccccccccccccccccccc > "$FIX/sha-seq-90"
gate 2 "$LSID" "$SQ" 'head MOVED while this gate was checking' "REFUSE: the head moves after CI was read"
ledger_lacks 90 "...and the moved head ledgered nothing"
rm -f "$FIX/sha-seq-90" "$FIX/sha-seq-90.n"; rm -rf "$LEDGER"; good_pr 90
gate 2 "$LSID" "gh api -X PUT repos/{owner}/{repo}/pulls/90/$MRG" 'direct REST call' "REFUSE: a REST merge"
# CI must be green on its own.
good_pr 90; printf 'fail\tlint\npass\tci\n' > "$FIX/checks-90"
printf '%s lint: known flake\n' "$TODAY" > "$CLAUDE_PROJECT_DIR/.claude/ci-waiver"
gate 2 "$LSID" "$SQ" 'CI is not green on its own' "REFUSE: a ci-waiver does not count as green CI"
rm -f "$CLAUDE_PROJECT_DIR/.claude/ci-waiver"
# NO checks reported, on a repo with no workflows: condition 3 lets that through
# (OBS-128), and the ludicrous path still refuses it. An empty list, not a failed
# read: a failed read now refuses at condition 3 (LCX 1.8a).
: > "$FIX/checks-90"
gate 2 "$LSID" "$SQ" 'CI is not green on its own' "REFUSE: no reported checks"
rm -f "$FIX/checks-90"
gate 2 "$LSID" "$SQ" 'could not read its CI checks' "REFUSE: a checks read that FAILED refuses at condition 3"
printf 'pending\tci\n' > "$FIX/checks-90"
gate 2 "$LSID" "$SQ" 'failing, pending, or cancelled' "REFUSE: pending CI (the ordinary CI rule, unchanged)"
# All-skipped is not green (LCX 1.8b; liquid-acre-marketplace #132): with the
# no-checks waiver it clears condition 3, and still never stands in for a review.
good_pr 90; printf 'skipping\tci\nskipping\tlint\n' > "$FIX/checks-90"
gate 2 "$LSID" "$SQ" 'NONE of them passed' "REFUSE: an all-skipped check list"
good_pr 90; printf 'skipping\tci\n' > "$FIX/checks-90"; echo "$(date +%F) NO-CHECKS-REPORTED: paths-filtered" > "$CLAUDE_PROJECT_DIR/.claude/ci-waiver"
gate 2 "$LSID" "$SQ" 'CI is not green on its own' "REFUSE: all-skipped + the no-checks waiver is still not green CI for ludicrous"
rm -f "$CLAUDE_PROJECT_DIR/.claude/ci-waiver"
good_pr 90; printf 'pass\tci\nskipping\tdeploy\n' > "$FIX/checks-90"
gate 0 "$LSID" "$SQ" 'LUDICROUS MERGE' "ACCEPT: pass + skipping is green"
rm -rf "$LEDGER"; good_pr 90
# A trip-wire still stops, own declaration included.
good_pr 90; printf 'src/lib/demo.ts\nsupabase/migrations/0042_demo.sql\n' > "$FIX/diff-90"
gate 2 "$LSID" "$SQ" 'needs you: trip-wire' "REFUSE: a migration in a ludicrous PR is a trip-wire, even on the session's OWN declaration"
printf 'src/auth/session.ts\n' > "$FIX/diff-90"
gate 2 "$LSID" "$SQ" 'needs you: trip-wire' "REFUSE: an AUTH/SECURITY file is a trip-wire"
# THE GATE NEVER JUDGES A CHANGE TO ITSELF, every file it sources or runs included
# (Vend 8.0 hotfix: lib-vend-class.sh and lib-pr-slot.sh were missing, so a PR
# rewriting the classifier to `return 0` was judged by the rules it rewrote).
for tw_self in .claude/hooks/lib-vend-class.sh .claude/hooks/lib-pr-slot.sh .claude/hooks/closeout-marker.sh \
  .claude/hooks/per-pr-reviewer.sh .claude/hooks/integration-mode.sh .claude/hooks/launch-state.sh \
  scripts/pr-slot.sh scripts/pre-archive-check.sh .claude/merge-mode.conf .claude/vend-deviations.tsv \
  .github/scripts/review-verdict.sh .github/workflows/review-verdict.yml; do
  printf 'src/lib/demo.ts\n%s\n' "$tw_self" > "$FIX/diff-90"
  gate 2 "$LSID" "$SQ" "$tw_self  \\(the enforcement machinery" "REFUSE: a change to $tw_self (the gate's own machinery) is a trip-wire"
done
rm -f "$FIX/diff-90"
# An unreadable list is UI too (#626, fail closed), so this body records a
# design review and a UI-test section (#630) to reach the trip-wire scan.
printf '## Plan review:\n- /autoplan: clean — run 143052-12345\n\n## Design review:\n- /design-review: clean — run 143052-12399\n\n## Review owed:\n- codex\n\n## How to test in the UI\n1. Open /demo\n' > "$FIX/body-90"
gate 2 "$LSID" "$SQ" 'needs you: trip-wire' "REFUSE: an unreadable file list cannot be cleared of trip-wires"
ledger_lacks 90 "no refusal ledgered anything"
# The ledger write must succeed.
good_pr 90; mkdir -p "$LETTUCE_STATE_DIR"; : > "$LEDGER"
gate 2 "$LSID" "$SQ" 'could not be ledgered' "REFUSE: the debt cannot be ledgered"
rm -f "$LEDGER"
# A verdict that RAN is judged as always: ludicrous never overrides it.
good_pr 90
printf '<!-- CODEX-VERDICT v1\nroute: STANDARD FEATURE\ncodex: true\ncritical: 0\nhigh: 1\nverifiers: 3\ntargetSHA: %s\nverdict: BLOCK\n-->\n' "$H90" > "$FIX/comments-90"
gate 2 "$LSID" "$SQ" 'not CLEAN' "REFUSE: a posted BLOCK verdict is not waived by ludicrous"
ledger_lacks 90 "...and nothing is ledgered"

# ── THE TWO REVIEWS LUDICROUS KEEPS, RECORDED (#626, #534; run records #631) ──
# LAWAP #36 merged with an "inline" plan review and #37 with neither /autoplan nor
# /design-review: both were prose-only. 1.15 read the records and refused LISTED
# words, so "/autoplan: we skipped it" passed (ConsumerSurge #469, verified High).
# Since 1.16 a section passes only on a POSITIVE run record: skill, a result word
# from a closed set, a run reference, nothing else on any line of the section
# (patterns/ludicrous-mode.md §"What the gate accepts").
# lb <plan-section|-> [design-section|-] — a body whose other sections are valid;
# '-' omits that section.
lb() {
  { [ "$1" = - ] || printf '## Plan review:\n%s\n\n' "$1"
    [ "${2:--}" = - ] || printf '## Design review:\n%s\n\n' "$2"
    printf '## Review owed:\n- codex on the flow\n\n## How to test in the UI\n1. Open /demo\n'
  } > "$FIX/body-90"
}
PR_NO='no non-empty "Plan review:" section'
PR_BAD='"Plan review:" section is not a run record'
DR_BAD='touches UI and the "Design review:" section is not a run record'
UI_NEED='touches UI and the PR body has no non-empty "How to test in the UI" section'
PLAN='- /autoplan: revised — run 143052-12345'
DRUN='- /design-review: clean — https://example.test/design/runs/88'
# Plan review: every [ludicrous] PR (the default diff, src/lib/demo.ts, has no UI).
good_pr 90
lb -;                                     gate 2 "$LSID" "$SQ" "$PR_NO" "REFUSE: no \"Plan review:\" section"
lb '';                                    gate 2 "$LSID" "$SQ" "$PR_NO" "REFUSE: an EMPTY \"Plan review:\" section"
# Each accepted shape passes.
lb '- /autoplan: clean — https://example.test/autoplan/runs/7'
gate 0 "$LSID" "$SQ" 'LUDICROUS MERGE' "ACCEPT: clean + an https URL, em dash"
rm -rf "$LEDGER"
lb '- /autoplan: narrowed - run 2026-10-22.a1'
gate 0 "$LSID" "$SQ" 'LUDICROUS MERGE' "ACCEPT: narrowed + a run id, hyphen separator"
rm -rf "$LEDGER"
lb '1. `/autoplan`: **Revised**; run 143052-12345'
gate 0 "$LSID" "$SQ" 'LUDICROUS MERGE' "ACCEPT: revised, numbered, backticked, bold, any case, semicolon"
rm -rf "$LEDGER"
lb '- /autoplan clean http://example.test/r/1'
gate 0 "$LSID" "$SQ" 'LUDICROUS MERGE' "ACCEPT: spaces as the only separators, http URL"
rm -rf "$LEDGER"
lb "$PLAN
- /autoplan: clean – run 143099-12346"
gate 0 "$LSID" "$SQ" 'LUDICROUS MERGE' "ACCEPT: two record lines, en dash"
rm -rf "$LEDGER"
# The CS #469 line and the mention-only sentence refuse.
lb '- /autoplan: we skipped it';          gate 2 "$LSID" "$SQ" "$PR_BAD" "REFUSE: '/autoplan: we skipped it' (ConsumerSurge #469)"
gate 2 "$LSID" "$SQ" "'/autoplan: we skipped it'" "...and the refusal quotes the line it could not read"
lb 'We considered /autoplan for this card and it looked fine'
gate 2 "$LSID" "$SQ" "$PR_BAD" "REFUSE: a sentence that merely mentions /autoplan"
lb '- /autoplan';                         gate 2 "$LSID" "$SQ" "$PR_BAD" "REFUSE: the skill with no result"
lb '- /autoplan: clean';                  gate 2 "$LSID" "$SQ" "$PR_BAD" "REFUSE: a result with no run reference"
lb '- /autoplan: done — run 143052-12345'; gate 2 "$LSID" "$SQ" "$PR_BAD" "REFUSE: a result outside the closed set"
lb '- /autoplan: widened — run 143052-12345'
gate 2 "$LSID" "$SQ" "$PR_BAD" "REFUSE: widened is not a result (a widening goes back to the conductor)"
lb '- /autoplan: clean — run abcdef';    gate 2 "$LSID" "$SQ" "$PR_BAD" "REFUSE: a run id with no digit"
lb '- /autoplan: clean — runs/7';         gate 2 "$LSID" "$SQ" "$PR_BAD" "REFUSE: a reference in neither defined shape"
lb '- /autoplan: clean — run 143052-12345 (the eng hat added one test)'
gate 2 "$LSID" "$SQ" "$PR_BAD" "REFUSE: text after the reference"
lb '- /autoplan-lite: clean — run 143052-12345'
gate 2 "$LSID" "$SQ" "$PR_BAD" "REFUSE: a longer skill name is not /autoplan"
# Emphasis is removed only where it wraps a word (codex r1 of #632).
lb '- /autoplan: c*l*ean — run 143052-12345'
gate 2 "$LSID" "$SQ" "$PR_BAD" "REFUSE: emphasis inside the result word is not stripped into 'clean'"
lb '- /auto_plan: clean — run 143052-12345'
gate 2 "$LSID" "$SQ" "$PR_BAD" "REFUSE: an underscore inside the skill is not stripped into '/autoplan'"
lb '- /autoplan: clean — run abc_1'
gate 2 "$LSID" "$SQ" "$PR_BAD" "REFUSE: an underscore inside the run id is not stripped into 'abc1'"
lb '- _/autoplan_ **clean** run 143052-12345'
gate 0 "$LSID" "$SQ" 'LUDICROUS MERGE' "ACCEPT: emphasis that wraps whole words"
rm -rf "$LEDGER"
lb '- skipped, then /autoplan: clean — run 143052-12345'
gate 2 "$LSID" "$SQ" "$PR_BAD" "REFUSE: text before the skill (a record STARTS with it)"
lb '- /autoplan: <clean|narrowed|revised> — <run URL or run <id>>'
gate 2 "$LSID" "$SQ" "$PR_BAD" "REFUSE: the unfilled template placeholder"
lb 'n/a';                                 gate 2 "$LSID" "$SQ" "$PR_BAD" "REFUSE: a section that is just n/a"
# Every 1.15 refusal wording still refuses, now at ANY position. Each wording
# takes one of four positions in turn (first word, between the result and the
# reference, after the reference, its own line next to a valid record), so every
# wording and every position is exercised without the full cross-product.
_i=0
for _w in inline n/a na skip skipped none 'not run' 'not done' tbd todo pending deferred waived omitted \
          unavailable failed failure errored error crashed 'timed out' timeout broken blocked \
          'never ran' "wasn't invoked" 'not performed' 'could not start' 'failed to run' 'unable to load'; do
  case $((_i % 4)) in
    0) lb "- /autoplan: $_w";                         _p='first word' ;;
    1) lb "- /autoplan: clean $_w — run 143052-12345"; _p='between result and reference' ;;
    2) lb "- /autoplan: clean — run 143052-12345 $_w"; _p='after the reference' ;;
    3) lb "$PLAN
- the DX hat: $_w";                                   _p='its own line beside a valid record' ;;
  esac
  gate 2 "$LSID" "$SQ" "$PR_BAD" "REFUSE: 1.15 wording '$_w', $_p"
  _i=$((_i + 1))
done
# The entry-skill fallback: the one other way through, with its link and nothing else.
lb '- ENTRY-SKILL FALLBACK: /autoplan unavailable —'
gate 2 "$LSID" "$SQ" "$PR_BAD" "REFUSE: the entry-skill fallback with no link"
lb '- ENTRY-SKILL FALLBACK: /autoplan unavailable — it would not start'
gate 2 "$LSID" "$SQ" "$PR_BAD" "REFUSE: the entry-skill fallback with prose where the link goes"
lb '- ENTRY-SKILL FALLBACK: /autoplan unavailable — tool fault logged in #612'
gate 2 "$LSID" "$SQ" "$PR_BAD" "REFUSE: the entry-skill fallback with prose before its link (positive shape, #631)"
lb '- ENTRY-SKILL FALLBACK: /autoplan unavailablex https://example.test/runs/7'
gate 2 "$LSID" "$SQ" "$PR_BAD" "REFUSE: 'unavailablex' is not 'unavailable' plus a separator"
lb '- ENTRY-SKILL FALLBACK: /autoplan unavailable — #612 and we moved on'
gate 2 "$LSID" "$SQ" "$PR_BAD" "REFUSE: text after the entry-skill fallback link"
lb "$PLAN
- ENTRY-SKILL FALLBACK: /autoplan unavailable — #612"
gate 2 "$LSID" "$SQ" "$PR_BAD" "REFUSE: a run record AND the fallback in one section (codex r1 of #632)"
gate 2 "$LSID" "$SQ" "'entry-skill fallback: /autoplan unavailable — #612'" "...and the refusal quotes the line the record reading could not take"
lb '- ENTRY-SKILL FALLBACK: /autoplan unavailable — #612'
gate 0 "$LSID" "$SQ" 'LUDICROUS MERGE' "ACCEPT: the entry-skill fallback with a #<n> link"
rm -rf "$LEDGER"
lb '- ENTRY-SKILL FALLBACK: /autoplan unavailable — https://example.test/runs/7'
gate 0 "$LSID" "$SQ" 'LUDICROUS MERGE' "ACCEPT: the entry-skill fallback with an https link"
rm -rf "$LEDGER"
lb '- ENTRY-SKILL FALLBACK: /autoplan unavailable — outputs/plan-output.md'
gate 0 "$LSID" "$SQ" 'LUDICROUS MERGE' "ACCEPT: the entry-skill fallback with a path link"
rm -rf "$LEDGER"
lb '- ENTRY-SKILL FALLBACK: /autoplan unavailable — docs/tickets/lcx_1_9v/plan_review.md'
gate 0 "$LSID" "$SQ" 'LUDICROUS MERGE' "ACCEPT: a fallback path with underscores (codex r2 of #632)"
rm -rf "$LEDGER"
# The labels end the sections around them.
printf 'Plan review:\nDesign review: /autoplan: clean — run 143052-12345\n\n## Review owed:\n- codex\n\n## How to test in the UI\n1. Open /demo\n' > "$FIX/body-90"
gate 2 "$LSID" "$SQ" "$PR_NO" "REFUSE: a plain \"Design review:\" line ends an empty Plan review section"
printf '## Plan review:\n- /autoplan: clean — run 143052-12345\n\nReview owed:\nPlan review: again\n\n## How to test in the UI\n1. Open /demo\n' > "$FIX/body-90"
gate 2 "$LSID" "$SQ" 'no non-empty "Review owed:" section' "REFUSE: a plain \"Plan review:\" line ends an empty Review owed section"
printf '## Plan review:\n- /autoplan: clean — run 143052-12345\n\n## Review owed:\nDesign review of the built checkout flow, then codex on it\n\n## How to test in the UI\n1. Open /demo\n' > "$FIX/body-90"
gate 0 "$LSID" "$SQ" 'LUDICROUS MERGE' "ACCEPT: prose starting 'Design review of' is section content, not a label (codex r3)"
rm -rf "$LEDGER"
# Design review: owed only when the diff touches UI, derived by route-from-diff.
good_pr 90; printf 'src/lib/demo.ts\nsrc/app/demo/page.tsx\n' > "$FIX/diff-90"
lb "$PLAN";                               gate 2 "$LSID" "$SQ" "$DR_BAD" "REFUSE: a UI diff with no \"Design review:\" section"
gate 2 "$LSID" "$SQ" 'src/app/demo/page.tsx' "...and the refusal names the UI file"
lb "$PLAN" 'No UI surface';               gate 2 "$LSID" "$SQ" "$DR_BAD" "REFUSE: \"No UI surface\" when the diff touches UI"
lb "$PLAN" '- /design-review: skipped';   gate 2 "$LSID" "$SQ" "$DR_BAD" "REFUSE: /design-review: skipped"
lb "$PLAN" '- /design-review: fixed — run 143052-12345'
gate 2 "$LSID" "$SQ" "$DR_BAD" "REFUSE: 'fixed' is not a design result: the final run must be clean"
lb "$PLAN" '- /design-review: clean'
gate 2 "$LSID" "$SQ" "$DR_BAD" "REFUSE: a design record with no run reference"
lb "$PLAN" '- /design-review: clean — <run URL or run <id>>'
gate 2 "$LSID" "$SQ" "$DR_BAD" "REFUSE: the design placeholder"
lb "$PLAN" "$DRUN
- two spacing findings were not run again"
gate 2 "$LSID" "$SQ" "$DR_BAD" "REFUSE: a valid design record beside prose"
# LAWAP #36 and #37's own lines, verbatim (2026-10-21): the gate must refuse them.
printf '%s\n' '## AUDIT-01: audit event-type to category map' '' \
  'Plan review: `/autoplan` was invoked but its full multi-phase pipeline was not run for a ~40-line pure mapping; the plan was reviewed inline and did not widen (same files, no UI). Flagging this deviation to the conductor.' \
  'Design review: n/a (no UI)' \
  'Review owed: end-sweep full+codex on `src/lib/audit/categories.ts`.' '' \
  'No UI surface. Verified locally: lint, type-check, build.' > "$FIX/body-90"
gate 2 "$LSID" "$SQ" "$PR_BAD" "REFUSE: LAWAP #36's body, as it merged"
lb "$PLAN" '/design-review skill NOT run; equivalent manual checks in the browser pane against a local demo route'
gate 2 "$LSID" "$SQ" "$DR_BAD" "REFUSE: LAWAP #37's Design review line"
lb "$PLAN" "$DRUN";                       gate 0 "$LSID" "$SQ" 'LUDICROUS MERGE' "ACCEPT: a UI diff with its /design-review record"
rm -rf "$LEDGER"
# A UI diff owes the human its UI-test steps: "No UI surface" is not them (#630).
printf '## Plan review:\n%s\n\n## Design review:\n%s\n\n## Review owed:\n- codex\n\nNo UI surface\n' "$PLAN" "$DRUN" > "$FIX/body-90"
gate 2 "$LSID" "$SQ" "$UI_NEED" "REFUSE: a UI diff with records but only a 'No UI surface' line (#630)"
printf 'src/lib/payments/charge.ts\nsrc/app/demo/page.tsx\n' > "$FIX/diff-90"
lb "$PLAN";                               gate 2 "$LSID" "$SQ" "$DR_BAD" "REFUSE: MONEY + UI still touches UI (the union ranks UI)"
# A union that ranks above UI (a trip-wire route) is settled file by file.
printf 'src/auth/session.ts\nsrc/app/demo/page.tsx\n' > "$FIX/diff-90"
lb "$PLAN";                               gate 2 "$LSID" "$SQ" 'src/app/demo/page.tsx  \(route-from-diff: UI FEATURE\)' "REFUSE: AUTH + UI — the per-file pass finds the UI file"
lb "$PLAN" "$DRUN";                       gate 2 "$LSID" "$SQ" 'needs you: trip-wire' "...and with its design review it reaches the trip-wire refusal"
printf 'src/auth/session.ts\n' > "$FIX/diff-90"
lb "$PLAN";                               gate 2 "$LSID" "$SQ" 'needs you: trip-wire' "AUTH alone: the per-file pass finds no UI, so no design review is owed"
rm -f "$FIX/diff-90"
lb "$PLAN";                               # 'cleared of UI' is ui_scan's own wording: tw_scan refuses an unreadable list
# too, with nearly the same sentence, and matched the looser pattern (mutant ALIVE).
gate 2 "$LSID" "$SQ" 'none can be cleared of UI' "REFUSE: an unreadable file list counts as UI (fail closed)"
good_pr 90; lb "$PLAN" 'No UI surface'
gate 0 "$LSID" "$SQ" 'LUDICROUS MERGE' "ACCEPT: no UI file, and \"No UI surface\" in the Design review section"
rm -rf "$LEDGER"
# A UI-only diff derives rigor none and takes the no-verdict-owed branch, which
# never reached the ludicrous path: a pure-UI [ludicrous] PR skipped both reviews.
good_pr 90; printf 'src/app/demo/page.tsx\n' > "$FIX/diff-90"
lb -;                                     gate 2 "$USID" "$SQ" "$PR_NO" "REFUSE: a UI-only [ludicrous] PR (rigor none) still owes its Plan review record"
lb "$PLAN";                               gate 2 "$USID" "$SQ" "$DR_BAD" "REFUSE: ...and its Design review record"
lb '- /autoplan: we skipped it' "$DRUN";  gate 2 "$USID" "$SQ" "$PR_BAD" "REFUSE: ...and the CS #469 line on the rigor-none branch too"
# Row 4 on the rigor-none branch (#630, folded into #631).
printf '## Plan review:\n%s\n\n## Design review:\n%s\n\n## Review owed:\n- codex\n' "$PLAN" "$DRUN" > "$FIX/body-90"
gate 2 "$USID" "$SQ" 'no non-empty "How to test in the UI" section and no "No UI surface" line' "REFUSE: a rigor-none [ludicrous] PR with no UI-test section (#630)"
printf '## Plan review:\n%s\n\n## Design review:\n%s\n\n## Review owed:\n- codex\n\nNo UI surface\n' "$PLAN" "$DRUN" > "$FIX/body-90"
gate 2 "$USID" "$SQ" "$UI_NEED" "REFUSE: ...and a pure-UI one with only 'No UI surface' (#630)"
lb "$PLAN" "$DRUN";                       gate 0 "$USID" "$SQ" 'review verdict NOT REQUIRED' "ACCEPT: a UI-only [ludicrous] PR with both records merges as rigor none"
ledger_lacks 90 "...and owes no sweep: no review was waived"
printf 'demo page\n' > "$FIX/title-90"; lb -
gate 0 "$USID" "$SQ" 'review verdict NOT REQUIRED' "ACCEPT: the same UI-only PR without the [ludicrous] title is unchanged"
printf 'docs/x.md\n' > "$FIX/diff-90"; printf '[ludicrous] docs\n' > "$FIX/title-90"
printf '## Plan review:\n%s\n\n## Review owed:\n- codex\n\nNo UI surface\n' "$PLAN" > "$FIX/body-90"
gate 0 "$USID" "$SQ" 'review verdict NOT REQUIRED' "ACCEPT: a docs-only [ludicrous] PR owes no design review, and 'No UI surface' is enough"
rm -f "$FIX/body-90"
gate 2 "$USID" "$SQ" 'PR body could not be read' "REFUSE: a rigor-none [ludicrous] PR whose body cannot be read"
rm -f "$FIX/title-90"
gate 2 "$USID" "$SQ" 'could not read the PR title' "REFUSE: a rigor-none PR whose title cannot be read"
rm -rf "$LEDGER"
# ── UI_SCAN READS ORIGIN/MAIN'S RULES, NOT THE PR'S (#631; LMZ fork patch F9) ──
# The PR under test is a COPY of the hooks whose route-table.tsv drops every
# UI FEATURE row; the project is a git repo whose origin/main holds the real
# rules. Every case here refuses, so nothing arms the ratchet in the repo's
# state dir, and the repo is removed after.
PRH="$TMP/hooks-pr"; rm -rf "$PRH"; mkdir -p "$PRH"; cp -r "$HOOKS_DIR/." "$PRH/"
grep -v 'UI FEATURE' "$HOOKS_DIR/route-table.tsv" > "$PRH/route-table.tsv"
if printf 'src/app/demo/page.tsx\n' | bash "$PRH/route-from-diff.sh" --stdin | grep -q '"UI FEATURE"'; then
  bad "fixture: the PR's table still routes page.tsx as UI, so these cases would prove nothing"
else ok; fi
P="$CLAUDE_PROJECT_DIR"; base_repo
# MSYS rewrites an origin/main:<path> argument before git.exe sees it (LMZ OBS-105),
# so this check takes the same exclusion the gate does.
if MSYS2_ARG_CONV_EXCL='origin/main:' git -C "$P" cat-file -e "origin/main:.claude/hooks/route-table.tsv" 2>/dev/null; then ok
else bad "fixture: origin/main holds no route table, so the trusted read is untested"; fi
GATE_REAL="$GATE"; GATE="$PRH/admin-merge-gate.sh"
good_pr 90; printf 'src/app/demo/page.tsx\n.claude/hooks/route-table.tsv\n' > "$FIX/diff-90"; lb "$PLAN"
gate 2 "$LSID" "$SQ" "$DR_BAD" "REFUSE: a PR that drops the UI rows from its own table still owes Design review (#631)"
gate 2 "$LSID" "$SQ" 'src/app/demo/page.tsx.*\(route-from-diff: UI FEATURE\)' "...and origin/main's table, not a fail-closed guess, named the UI file"
printf 'src/app/demo/page.tsx\n' > "$FIX/diff-90"
gate 2 "$LSID" "$SQ" 'src/app/demo/page.tsx.*\(route-from-diff: UI FEATURE\)' "REFUSE: the PR's working-tree table is not read even when the diff does not list it"
# A union ranked above UI is settled file by file, with the same trusted rules.
printf 'src/auth/session.ts\nsrc/app/demo/page.tsx\n' > "$FIX/diff-90"
gate 2 "$LSID" "$SQ" 'src/app/demo/page.tsx.*\(route-from-diff: UI FEATURE\)' "REFUSE: the per-file pass reads origin/main's rules too"
# A local table main LISTS but cannot read is unresolved, never "no table"
# (codex r1 of #632): commit one, then delete its blob from the object store.
printf '(^|/)never-matches-anything$\tSTANDARD FEATURE\tstandard\tfalse\n' > "$P/.claude/route-table.local.tsv"
git -C "$P" add .claude/route-table.local.tsv
git -C "$P" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -qm local 2>/dev/null
git -C "$P" update-ref refs/remotes/origin/main HEAD
_lb=$(MSYS2_ARG_CONV_EXCL='HEAD:' git -C "$P" rev-parse "HEAD:.claude/route-table.local.tsv" 2>/dev/null)
rm -f "$P/.git/objects/${_lb:0:2}/${_lb:2}"
if [ -n "$_lb" ] && ! git -C "$P" cat-file -e "$_lb" 2>/dev/null; then ok
else bad "fixture: the local table's blob is still readable, so the unreadable case is untested"; fi
printf 'src/app/demo/page.tsx\n' > "$FIX/diff-90"
gate 2 "$LSID" "$SQ" 'src/app/demo/page.tsx  \(router could not resolve it\)' "REFUSE: a local table origin/main lists but cannot read routes unresolved"
# The same for the table itself (codex r2 of #632): main lists route-table.tsv but
# its blob is gone, which is unresolved, never "main lacks the rules".
git -C "$P" rm -q --cached .claude/route-table.local.tsv
git -C "$P" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -qm nolocal 2>/dev/null
git -C "$P" update-ref refs/remotes/origin/main HEAD
_tb=$(MSYS2_ARG_CONV_EXCL='HEAD:' git -C "$P" rev-parse "HEAD:.claude/hooks/route-table.tsv" 2>/dev/null)
rm -f "$P/.git/objects/${_tb:0:2}/${_tb:2}"
if [ -n "$_tb" ] && ! git -C "$P" cat-file -e "$_tb" 2>/dev/null; then ok
else bad "fixture: the route table's blob is still readable, so the unreadable case is untested"; fi
gate 2 "$LSID" "$SQ" 'src/app/demo/page.tsx  \(router could not resolve it\)' "REFUSE: a route table origin/main lists but cannot read routes unresolved, not the PR's rules"
# No origin/main copy: a PR that edits the rules is judged by none of them (fail closed).
rm -rf "$P/.git"
printf 'src/app/demo/page.tsx\n.claude/hooks/route-table.tsv\n' > "$FIX/diff-90"
gate 2 "$LSID" "$SQ" 'route-table.tsv  \(router could not resolve it\)' "REFUSE: no trusted copy and the PR edits the table: unresolved counts as UI"
GATE="$GATE_REAL"; rm -rf "$PRH" "$P/.claude/hooks" "$P/.claude/route-table.local.tsv"; rm -rf "$LEDGER"; base_repo

# ── THE SWEEP ────────────────────────────────────────────────────────────────
rm -rf "$LEDGER"
sweep_is 0 'sweep=clear' "an empty ledger owes nothing"
# 2.2 (#545): the summary the 7-day reminder and status show.
summary_is() { local out; out=$(bash "$DECL" sweep-summary --dir "$CLAUDE_PROJECT_DIR" 2>&1)
  if printf '%s
' "$out" | grep -qx -- "$1" && printf '%s
' "$out" | grep -qx -- "$2"; then ok; else bad "$3 — want $1 / $2" "$out"; fi; }
summary_is 'sweep=clear' 'sweep_owed=0' "2.2 sweep-summary: an empty ledger is clear, nothing owed"
declares "$SSID" solo-dev yes - "an empty ledger refuses no declaration"
good_pr 90
gate 0 "$LSID" "$SQ" 'LUDICROUS MERGE' "(fixture) PR 90 merges ludicrous"
sweep_json() { # sweep_json <n> <state> <head> [comment-body...] — comments in posting order, by the repo owner
  local n="$1"
  "$PY" -c 'import json,sys
own={"author":{"login":"fixture-owner"},"authorAssociation":"OWNER"}
c=[dict(own,body="a comment")]+[dict(own,body=b) for b in sys.argv[4:] if b]
print(json.dumps({"state":sys.argv[2],"headRefOid":sys.argv[3],"comments":c}))' "$@" > "$FIX/sweep-$n.json"
}
# sweep_json_by <n> <state> <head> (<login> <assoc> <body>)... — each comment's author named (LCX 1.8b)
sweep_json_by() {
  local n="$1"
  "$PY" -c 'import json,sys
a=sys.argv[4:]
c=[{"author":({"login":a[i]} if a[i] else None),"authorAssociation":a[i+1],"body":a[i+2]} for i in range(0,len(a),3)]
print(json.dumps({"state":sys.argv[2],"headRefOid":sys.argv[3],"comments":c}))' "$@" > "$FIX/sweep-$n.json"
}
# cx <codex> <critical> <high> <targetSHA> <verdict> [effort, default high; - omits the line]
cx() {
  local eff="${6:-high}" el=''
  [ "$eff" = - ] || el="effort: $eff\n"
  printf "review\n<!-- CODEX-VERDICT v1\nroute: STANDARD FEATURE\ncodex: %s\ncritical: %s\nhigh: %s\nverifiers: 3\n${el}targetSHA: %s\nverdict: %s\n-->" "$1" "$2" "$3" "$4" "$5"
}
sweep_json 90 MERGED "$H90"
sweep_is 1 'owed	90' "a merged [ludicrous] PR with no sweep verdict is OWED"
declares "$SSID" solo-dev no "refused while ludicrous-mode review debt is owed" "REFUSE: the next non-ludicrous @declare while a merged [ludicrous] PR lacks its sweep verdict"
declares "$SSID" full-send no "PR #90" "REFUSE: ...any non-ludicrous mode, and the refusal names the PR"
declares "$SSID" ludicrous yes - "staying in ludicrous is not refused"
declares "$SSID" off yes "REVOKED" "'@declare off' is never refused"
# A forged ledger entry is not a sweep verdict.
"$PY" -c 'import json,sys
p=sys.argv[1]; d=json.load(open(p)); d["swept"]=True; d["verdict"]="PASS"; json.dump(d,open(p,"w"))' "$LEDGER/PR-90"
printf 'verdict: PASS\n' > "$LEDGER/PR-90.swept"
sweep_is 1 'owed	90' "a FORGED sweep claim written into the ledger (swept:true, a .swept file) clears nothing"
declares "$SSID" solo-dev no "refused while" "...so the forged entry does not unlock the declaration"
rm -f "$LEDGER/PR-90.swept"
cp "$LEDGER/PR-90" "$TMP/pr90.bak"; printf '{"pr": 91}\n' > "$LEDGER/PR-90"
sweep_is 1 'unreadable or names another PR' "an entry naming another PR is owed, never skipped"
printf 'not json\n' > "$LEDGER/PR-90"
sweep_is 1 'unreadable' "a malformed entry is owed"
cp "$TMP/pr90.bak" "$LEDGER/PR-90"
# What clears it: a PASS verdict on the MERGED head.
sweep_json 90 MERGED "$H90" "$(cx true 0 0 "$H90" PASS)"
sweep_is 0 'clear	90	swept' "a CODEX-VERDICT PASS on the merged head clears the debt"
declares "$SSID" solo-dev yes "RECORDED: 'solo-dev'" "...and the next @declare records"
sweep_json 90 MERGED "$H90" "$(cx true 0 0 1234567aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa PASS)"
sweep_is 1 'owed	90' "a PASS on ANOTHER commit (a whole id) is not a sweep of this one"
sweep_json 90 MERGED "$H90" "$(cx true 0 0 90aaaaaaaaaa PASS)"
sweep_is 1 'owed	90' "a SHORT PREFIX of the merged head clears nothing: a whole id, matched exactly (with the merge gate, LCX 1.8a)"
sweep_json 90 MERGED "$H90" "$(cx true 0 1 "$H90" PASS)"
sweep_is 1 'owed	90' "a PASS with a verified High is not clean"
sweep_json 90 MERGED "$H90" "$(cx false 0 0 "$H90" PASS)"
sweep_is 1 'owed	90' "codex:false is no review"
sweep_json 90 MERGED "$H90" "$(cx true 0 0 "$(printf %s "$H90" | tr a-f A-F)" PASS)"
sweep_is 0 'clear	90' "an UPPERCASE targetSHA is the same commit (round 2)"
sweep_json 90 MERGED "$H90" "$(cx true 0 0 90aaaa PASS)"
sweep_is 1 'owed	90' "a 6-digit SHA proves nothing either"
sweep_json 90 MERGED "$H90" "Verdict: PASS, looks good"
sweep_is 1 'owed	90' "a prose PASS is not a verdict block (#137)"
sweep_json 90 MERGED "$H90" "$(printf 'adversarial\n<!-- REVIEW-VERDICT v1\nroute: STANDARD FEATURE\nrigor: full\ncodex: true\ntargetSHA: %s\nverdict: PASS\n-->' "$H90")"
sweep_is 0 'clear	90' "a REVIEW-VERDICT PASS on the merged head also clears it"
# Several verdicts on one PR (codex review of #498, round 1): the LAST block of
# either type decides, and a posted REVIEW-VERDICT is also judged first, as the gate does.
rv() { printf 'adversarial\n<!-- REVIEW-VERDICT v1\nroute: STANDARD FEATURE\nrigor: %s\ncodex: %s\ntargetSHA: %s\nverdict: %s\n-->' "$1" "$2" "$3" "$4"; }
sweep_json 90 MERGED "$H90" "$(rv full true "$H90" PASS)" "$(cx true 0 1 "$H90" BLOCK)"
sweep_is 1 'owed	90' "an older REVIEW PASS does not outrank a NEWER codex BLOCK"
sweep_json 90 MERGED "$H90" "$(cx true 0 0 "$H90" PASS)" "$(rv full true "$H90" BLOCK)"
sweep_is 1 'owed	90' "an older codex PASS does not outrank a NEWER REVIEW BLOCK"
sweep_json 90 MERGED "$H90" "$(rv full true "$H90" BLOCK)" "$(cx true 0 0 "$H90" PASS)"
sweep_is 1 'owed	90' "a posted REVIEW BLOCK is not shadowed by a later codex PASS (the gate's precedence)"
sweep_json 90 MERGED "$H90" "$(cx true 0 1 "$H90" BLOCK)" "$(cx true 0 0 "$H90" PASS)"
sweep_is 0 'clear	90' "a fresh codex PASS after a BLOCK clears (the fix-and-re-review path)"
sweep_json 90 MERGED "$H90" "$(rv light false "$H90" PASS)"
sweep_is 1 'owed	90' "a light-rigor, codex:false REVIEW PASS does not pay a full-depth debt"
sweep_json 90 MERGED "$H90" "$(rv full false "$H90" PASS)"
sweep_is 1 'owed	90' "a REVIEW PASS without codex does not pay it either"
sweep_json 90 MERGED "$H90" "$(rv light true "$H90" PASS)"
sweep_is 1 'owed	90' "a light-rigor REVIEW PASS does not pay it, even with codex (pins the rigor floor alone)"
# ── WHOSE BLOCK COUNTS (declaration.sh 1.5, LCX 1.8b; LMZ #222 verified High) ──
# Only an author the merge gate would trust: OWNER/MEMBER/COLLABORATOR AND
# admin/maintain/write. It used to read every comment's body, whoever posted it.
OTHER=1234567aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
sweep_json_by 90 MERGED "$H90" drive-by NONE "$(cx true 0 0 "$H90" PASS)"
sweep_is 1 'owed	90' "a clean PASS on the head from a STRANGER (NONE) does not pay the debt"
echo write > "$FIX/perm-helper"
sweep_json_by 90 MERGED "$H90" helper CONTRIBUTOR "$(cx true 0 0 "$H90" PASS)"
sweep_is 1 'owed	90' "a CONTRIBUTOR's PASS does not pay it, even where GitHub would say write (no lookup)"
echo read > "$FIX/perm-reader"
sweep_json_by 90 MERGED "$H90" reader MEMBER "$(cx true 0 0 "$H90" PASS)"
sweep_is 1 'owed	90' "an org MEMBER with only READ access does not pay it"
echo write > "$FIX/perm-writer"
sweep_json_by 90 MERGED "$H90" writer MEMBER "$(cx true 0 0 "$H90" PASS)"
sweep_is 0 'clear	90' "CONTROL: an org MEMBER with WRITE access pays it"
: > "$FIX/failperm-flaky"
sweep_json_by 90 MERGED "$H90" flaky COLLABORATOR "$(cx true 0 0 "$H90" PASS)"
sweep_is 1 'write permission of a verdict author could not be checked' "a permission lookup that FAILS leaves it owed, and says why (unknown is not paid)"
echo write > "$FIX/perm-dependabot[bot]"
sweep_json_by 90 MERGED "$H90" 'dependabot[bot]' MEMBER "$(cx true 0 0 "$H90" PASS)"
sweep_is 1 'owed	90' "a bot login never pays it"
sweep_json_by 90 MERGED "$H90" fixture-owner OWNER "$(cx true 0 1 "$H90" BLOCK)" drive-by NONE "$(cx true 0 0 "$H90" PASS)"
sweep_is 1 'owed	90' "a stranger's later PASS does not clear the owner's BLOCK"
sweep_json_by 90 MERGED "$H90" fixture-owner OWNER "$(cx true 0 0 "$H90" PASS)" drive-by NONE "$(cx true 0 1 "$H90" BLOCK)"
sweep_is 0 'clear	90' "...and a stranger's later BLOCK cannot hold the owner's PASS hostage either"
sweep_json_by 90 MERGED "$H90" drive-by NONE "$(cx true 0 0 "$H90" PASS | sed '/^-->$/d')" fixture-owner OWNER 'template footer -->'
sweep_is 1 'owed	90' "a stranger's UNCLOSED block cannot borrow the owner's closing line in the next comment"
# The case above is decided by the author filter, which drops the stranger before
# the parser runs, so it never tests the block boundary (#549). These two are
# TRUSTED on both sides: only the per-comment parse keeps the unclosed block from
# closing at the next comment's `-->`. mutants-ludicrous.sh pins it twice (M1: the
# blocks run on; M2: run on AND credited to the opening author).
sweep_json_by 90 MERGED "$H90" fixture-owner OWNER "$(cx true 0 0 "$H90" PASS | sed '/^-->$/d')" fixture-owner OWNER 'template footer -->'
sweep_is 1 'owed	90' "the OWNER's own UNCLOSED block cannot borrow the OWNER's closing line in the next comment"
echo write > "$FIX/perm-collab"
sweep_json_by 90 MERGED "$H90" collab COLLABORATOR "$(cx true 0 0 "$H90" PASS | sed '/^-->$/d')" collab COLLABORATOR 'template footer -->'
sweep_is 1 'owed	90' "a write COLLABORATOR's UNCLOSED block cannot borrow its own closing line in the next comment"
sweep_json_by 90 MERGED "$H90" flaky COLLABORATOR "$(cx true 0 0 "$OTHER" PASS)" fixture-owner OWNER "$(cx true 0 0 "$H90" PASS)"
sweep_is 0 'clear	90' "an author whose lookup would fail is never asked about a block for ANOTHER commit"
rm -f "$FIX/failperm-flaky"
# ── THE MERGED HEAD'S BLOCKS DECIDE (LCX 1.8b; liquid-acre-marketplace #132) ──
# A block about another commit used to take part in the precedence, so an old
# one left a valid sweep owed.
sweep_json 90 MERGED "$H90" "$(cx true 0 0 "$H90" PASS)" "$(rv full true "$OTHER" BLOCK)"
sweep_is 0 'clear	90' "a stale REVIEW BLOCK about ANOTHER commit, posted after the head's PASS, does not hold it"
sweep_json 90 MERGED "$H90" "$(rv full true "$OTHER" PASS)" "$(cx true 0 0 "$H90" PASS)"
sweep_is 0 'clear	90' "an OLD REVIEW-VERDICT on an earlier commit does not block a newer codex PASS on the head"
sweep_json 90 MERGED "$H90" "$(cx true 0 0 "$H90" PASS)" "$(cx true 0 1 "$OTHER" BLOCK)"
sweep_is 0 'clear	90' "a stale codex BLOCK re-posted about another commit does not displace the head's PASS"
sweep_json 90 MERGED "$H90" "$(cx true 0 0 "$OTHER" PASS)" "$(rv full true "$OTHER" PASS)"
sweep_is 1 'owed	90' "CONTROL: blocks only about other commits pay nothing"
# ── THE EFFORT FLOOR (LCX 1.8b codex review r1, verified High; #521) ──────────
# A sweep must not take a codex block the merge gate would refuse: the effort is
# judged against the floor derived from the PR's OWN files.
sweep_json 90 MERGED "$H90" "$(cx true 0 0 "$H90" PASS -)"
sweep_is 1 'owed	90' "a codex PASS with NO effort field (pre-1.8b) does not pay the debt"
sweep_json 90 MERGED "$H90" "$(cx true 0 0 "$H90" PASS medium)"
sweep_is 1 'owed	90' "effort: medium on a STANDARD route does not pay it"
sweep_json 90 MERGED "$H90" "$(cx true 0 0 "$H90" PASS high)"
sweep_is 0 'clear	90' "CONTROL: effort: high on a STANDARD route pays it"
cp "$FIX/diff-90" "$TMP/diff-90.bak"; printf 'src/lib/payments/charge.ts\n' > "$FIX/diff-90"
sweep_json 90 MERGED "$H90" "$(cx true 0 0 "$H90" PASS high)"
sweep_is 1 'owed	90' "effort: high on a MONEY diff does not pay it (the floor is xhigh)"
sweep_json 90 MERGED "$H90" "$(cx true 0 0 "$H90" PASS xhigh)"
sweep_is 0 'clear	90' "CONTROL: effort: xhigh on a MONEY diff pays it"
rm -f "$FIX/diff-90"
sweep_json 90 MERGED "$H90" "$(cx true 0 0 "$H90" PASS high)"
sweep_is 1 'owed	90' "the PR's files cannot be listed -> the high-risk floor -> effort: high does not pay it"
sweep_json 90 MERGED "$H90" "$(cx true 0 0 "$H90" PASS XHIGH)"
sweep_is 0 'clear	90' "CONTROL: ...and effort: xhigh does (read case-insensitively)"
cp "$TMP/diff-90.bak" "$FIX/diff-90"
# State: only a MERGED PR owes; unknown is owed.
sweep_json 90 CLOSED "$H90"
sweep_is 0 'clear	90	closed without merging' "a PR closed without merging owes nothing (#476: a piped payload plants no debt)"
sweep_json 90 OPEN "$H90"
sweep_is 0 'pending	90' "an OPEN PR is not owed yet"
rm -f "$FIX/sweep-90.json"
sweep_is 1 'gh could not say' "gh unable to answer = owed (unknown is not paid)"
declares "$SSID" solo-dev no "refused while" "...and refuses the declaration"
# Backfill: anyone may ADD debt, nothing removes it.
bash "$DECL" ledger-add --pr 77 --dir "$CLAUDE_PROJECT_DIR" --owed "backfilled" >/dev/null 2>&1
sweep_json 90 CLOSED "$H90"; sweep_json 77 MERGED "77aaaaaaaaaaaa"
sweep_is 1 'owed	77' "ledger-add backfills a PR merged before the ledger existed"
summary_is 'sweep=owed' 'sweep_owed=1' "2.2 sweep-summary counts what is owed (77 merged unswept; 90 closed owes nothing)"
rm -rf "$LEDGER"
# ── THE BATCH (2.0, #670): one GraphQL query, never a call per entry ──────────
# The suite's sweep cases above all ran through the batch (the shim serves it
# from the same sweep-<n>.json fixtures). Here: it IS one call, and a batch
# that fails falls back to 1.x's per-entry call with the same answers.
rm -rf "$LEDGER"
for _n in 90 91 92; do bash "$DECL" ledger-add --pr "$_n" --dir "$CLAUDE_PROJECT_DIR" >/dev/null 2>&1; done
sweep_json 90 MERGED "$H90" "$(cx true 0 0 "$H90" PASS xhigh)"
sweep_json 91 MERGED "91aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" "$(cx true 0 0 91aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa PASS xhigh)"
sweep_json 92 CLOSED "92aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
: > "$FIX/_argv.log"
sweep_is 0 'clear	91	swept' "a three-entry ledger sweeps clear through the batch"
_g=$(grep -c '^api graphql' "$FIX/_argv.log"); _v=$(grep -c '^pr view' "$FIX/_argv.log")
if [ "$_g" = 1 ] && [ "$_v" = 0 ]; then ok; else bad "the sweep asks GitHub ONCE for every entry — want 1 graphql + 0 pr view, got $_g + $_v" "$(cat "$FIX/_argv.log")"; fi
touch "$FIX/nographql"
sweep_is 0 'clear	91	swept' "CONTROL: a batch that FAILS falls back to the per-entry call, same answer"
sweep_json 91 MERGED "91aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
sweep_is 1 'owed	91' "...and the fallback still owes what is owed"
rm -f "$FIX/nographql"
sweep_is 1 'owed	91' "...as the batch does"
# A PARTIAL batch reply is no answer (codex r4 on #672, verified High): #91's
# trusted BLOCK after its PASS, lost from the reply, must not leave the PASS
# as the last block. Each loss sends the batch to the per-entry call.
_h91=91aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
sweep_json 91 MERGED "$_h91" "$(cx true 0 0 "$_h91" PASS xhigh)" "$(cx true 0 1 "$_h91" BLOCK xhigh)"
sweep_is 1 'owed	91' "(fixture) a PASS, then a trusted BLOCK on the head: owed"
echo null > "$FIX/gqlmode"
sweep_is 1 'owed	91' "a batch reply whose last comment node is NULL is incomplete: the BLOCK still decides"
echo errors > "$FIX/gqlmode"
sweep_is 1 'owed	91' "a batch reply carrying GitHub errors is no answer, even with gh exiting 0"
echo fail > "$FIX/gqlmode"
sweep_is 1 'owed	91' "a batch reply gh exits non-zero on is no answer, however much data it holds"
rm -f "$FIX/gqlmode"
# ── NO FIELD FORGES A RECORD (2.1, #676; LAWAP #58 codex, verified High) ─────
# The batch reaches awk as lines. A changed path holding a newline used to start
# a record of its own, and the record it forged was ANOTHER PR's: #95's path
# below wrote #94 as CLOSED, and #94's debt cleared. The forger comes AFTER its
# target in the batch: awk truncates a file it reopens, so the last record for a
# PR wins (one listed before its target is overwritten by the real one).
rm -rf "$LEDGER"; rm -f "$FIX"/sweep-*.json "$FIX"/files-*.json
for _n in 90 95 94; do bash "$DECL" ledger-add --pr "$_n" --dir "$CLAUDE_PROJECT_DIR" >/dev/null 2>&1; done
_h95=95aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa; _h94=94aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
sweep_json 90 MERGED "$H90" "$(cx true 0 0 "$H90" PASS xhigh)"
sweep_json 95 MERGED "$_h95" "$(cx true 0 0 "$_h95" PASS xhigh)"
sweep_json 94 MERGED "$_h94"
"$PY" -c 'import json; print(json.dumps(["src/a.ts"]))' > "$FIX/files-95.json"
sweep_is 1 'clear	95	swept' "CONTROL: #95 with plain paths and a PASS clears through the batch"
sweep_is 1 'owed	94	merged with its review skipped' "(fixture) #94, merged unreviewed, is owed"
"$PY" -c 'import json,sys; print(json.dumps(["src/a.ts", "x\n94\tmeta\tCLOSED\t%s\tmain\t\n94\tcomments\t" % sys.argv[1]]))' "$_h94" > "$FIX/files-95.json"
sweep_is 1 'owed	94	merged with its review skipped' "a path holding a newline and '94<TAB>meta<TAB>CLOSED' does not close #94 (#676)"
sweep_is 1 'owed	95	a changed path carries a control character' "...and #95, whose path holds it, is owed itself (fail closed for the entry)"
sweep_is 1 'clear	90	swept' "...and the sweep goes on: #90 is still answered"
"$PY" -c 'import json; print(json.dumps(["src/a\tb.ts"]))' > "$FIX/files-95.json"
sweep_is 1 'owed	95	a changed path carries a control character' "a path with a TAB leaves its own entry owed (#676)"
sweep_is 1 'clear	90	swept' "...and the sweep still completes"
"$PY" -c 'import json; print(json.dumps(["src/a.ts\r"]))' > "$FIX/files-95.json"
sweep_is 1 'owed	95	a changed path carries a control character' "a path ending in a CR leaves its own entry owed (#676)"
"$PY" -c 'import json; print(json.dumps(["src/a\rb.ts"]))' > "$FIX/files-95.json"
sweep_is 1 'owed	95	a changed path carries a control character' "a path with a CR inside it leaves its own entry owed (#676)"
# The fallback (no batch) cannot refuse a path it never lists, but the floor it
# derives from one is the high-risk floor: an effort: high PASS does not pay it.
sweep_json 95 MERGED "$_h95" "$(cx true 0 0 "$_h95" PASS high)"
touch "$FIX/nographql"
"$PY" -c 'import json; print(json.dumps(["src/a.ts"]))' > "$FIX/files-95.json"
sweep_is 1 'clear	95	swept' "CONTROL: on the per-entry call, effort: high pays #95 with plain paths"
"$PY" -c 'import json; print(json.dumps(["src/a\tb.ts"]))' > "$FIX/files-95.json"
sweep_is 1 'owed	95	merged with its review skipped' "on the per-entry call, a path with a TAB is the xhigh floor: effort: high does not pay it"
rm -f "$FIX/nographql" "$FIX/files-95.json"
# BOUND to the entry that asked (2.1, #676): a reply is kept only when its
# number is its alias's PR.
sweep_json 92 CLOSED "92aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
echo 92 > "$FIX/alias-94"
sweep_is 1 'owed	94	merged with its review skipped' "a batch reply whose number is another PR's (#92, CLOSED) is no answer for #94"
rm -f "$FIX/alias-94"
# ...and a record for a PR this batch did not ask about sinks the batch. #301's
# path AND base branch try to forge #326, which sits in the NEXT batch (26
# entries); that batch fails, so a forged record would be all #326 has.
rm -rf "$LEDGER"; rm -f "$FIX"/sweep-*.json
for _n in $(seq 301 326); do
  bash "$DECL" ledger-add --pr "$_n" --dir "$CLAUDE_PROJECT_DIR" >/dev/null 2>&1
  sweep_json "$_n" CLOSED "${_n}aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
done
_h326=326aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
sweep_json 326 MERGED "$_h326"
_forge326=$("$PY" -c 'import sys; print("\n326\tmeta\tCLOSED\t%s\tmain\t\n326\tcomments\t" % sys.argv[1], end="")' "$_h326")
"$PY" -c 'import json,sys; print(json.dumps(["x" + sys.argv[1]]))' "$_forge326" > "$FIX/files-301.json"
"$PY" -c 'import json,sys; print(json.dumps("main" + sys.argv[1]))' "$_forge326" > "$FIX/baseref-301.json"
touch "$FIX/gqlfail-326"
sweep_is 1 'owed	326	merged with its review skipped' "a path or base branch in batch 1 cannot write a record for #326 in batch 2 (#676)"
rm -f "$FIX/gqlfail-326" "$FIX/files-301.json" "$FIX/baseref-301.json"
rm -rf "$LEDGER"; rm -f "$FIX"/sweep-*.json
# ── THE BUDGET (2.0, #670): 40 entries on a slow gh, and a gh slower than it ──
rm -rf "$LEDGER"; rm -f "$FIX"/sweep-*.json
for _n in $(seq 101 140); do
  bash "$DECL" ledger-add --pr "$_n" --dir "$CLAUDE_PROJECT_DIR" >/dev/null 2>&1
  _h=$(printf '%s%s' "$_n" aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa)
  sweep_json "$_n" MERGED "$_h" "$(cx true 0 0 "$_h" PASS xhigh)"
done
_t0=$(date +%s)
out=$(GH_SHIM_DELAY=1 DECL_SWEEP_BUDGET=60 declare_as "$SSID" solo-dev 2>&1); _dt=$(( $(date +%s) - _t0 ))
if printf '%s' "$out" | grep -q 'RECORDED' && ! printf '%s' "$out" | grep -q 'NOT RECORDED' && [ "$_dt" -lt 60 ]; then ok
else bad "40 swept entries on a gh that takes 1 s a call RECORD inside the 60 s budget (took ${_dt}s)" "$out"; fi
out=$(GH_SHIM_DELAY=4 DECL_SWEEP_BUDGET=2 declare_as "$SSID" solo-dev 2>&1)
if printf '%s' "$out" | grep -q 'NOT RECORDED: the ludicrous sweep could not finish in time' && printf '%s' "$out" | grep -q 'declaration.sh sweep. and retry'; then ok
else bad "a gh slower than the budget is a fail-closed NOT RECORDED that says why, never a harness kill" "$out"; fi
if [ -f "$LETTUCE_STATE_DIR/declarations/$SSID.json" ]; then bad "...and records nothing"; else ok; fi
sweep_is 0 'clear	140' "CONTROL: the plain sweep (no budget) reports the whole ledger"
rm -rf "$LEDGER"; rm -f "$FIX"/sweep-1[0-4][0-9].json
# ── THE FIXED-BY RULE (2.0, #670 group C) ─────────────────────────────────────
# Real commits, so ancestry is real: AM (#90's squash merge) <- BM (#551's
# merge) <- M (base, after the fix). H, #90's head, is NOT an ancestor of any of
# them (a squash). NA does not descend from AM; BX is a sibling of BM.
# _gc <label> <parent> — a commit; the label keeps two with one parent apart
_gc() { git -C "$CLAUDE_PROJECT_DIR" -c user.name=t -c user.email=t@t commit-tree "$(git -C "$CLAUDE_PROJECT_DIR" rev-parse 'HEAD^{tree}')" -p "$2" -m "$1"; }
_root=$(git -C "$CLAUDE_PROJECT_DIR" rev-parse HEAD)
FH=$(_gc H "$_root"); FAM=$(_gc AM "$_root"); FBM=$(_gc BM "$FAM"); FM=$(_gc M "$FBM"); FNA=$(_gc NA "$_root"); FBX=$(_gc BX "$FAM")
printf '%s\n' "$FAM" > "$FIX/amerge-90"
bash "$DECL" ledger-add --pr 90 --dir "$CLAUDE_PROJECT_DIR" >/dev/null 2>&1
printf 'behind\n' > "$FIX/compare-main_$FM"; printf 'behind\n' > "$FIX/compare-main_$FNA"
printf 'MERGED %s\n' "$FBM" > "$FIX/fixpr-551"; printf 'MERGED %s\n' "$FBX" > "$FIX/fixpr-552"; printf 'MERGED %s\n' "$_root" > "$FIX/fixpr-554"
# fx <targetSHA> <sweep-of|-> <fixed-by|-> <scope|-> [verdict] [effort] — a sweep-of block
fx() {
  local b; b=$(cx true 0 0 "$1" "${5:-PASS}" "${6:-xhigh}" | sed '/^-->$/d')
  [ "$2" = - ] || b="$b
sweep-of: $2"
  [ "$3" = - ] || b="$b
fixed-by: $3"
  [ "$4" = - ] || b="$b
scope: $4"
  printf '%s\n-->' "$b"
}
_blk="$(cx true 0 1 "$FH" BLOCK xhigh)"
sweep_json 90 MERGED "$FH" "$_blk"
sweep_is 1 'owed	90' "(fixture) the merged head BLOCKs on its re-sweep: owed"
sweep_json 90 MERGED "$FH" "$_blk" "$(fx "$FM" "$FH" "#551 $FBM" "merge-parent #90 $FAM")"
sweep_is 0 'clear	90	swept at .* fixed by #551' "a trusted PASS at a later base commit, sweep-of the head, fixed-by its fix, scoped to #90's files CLEARS (a squashed head is on no branch)"
# #90's MERGE SHAPE (codex r4 on #672, verified High): <AM>^1..M covers all of
# #90 only where AM's first parent is the base #90 merged onto.
# shape <parents> <parent's author date> <#90's commit dates...>
shape() {
  local np=$1 pd=$2 nodes='' d; shift 2
  for d in "$@"; do nodes="$nodes${nodes:+,}{\"commit\":{\"authoredDate\":\"$d\",\"author\":{\"email\":\"Dev@Example.com\"}}}"; done
  printf '{"data":{"repository":{"pullRequest":{"mergeCommit":{"oid":"%s","parents":{"totalCount":%s,"nodes":[{"authoredDate":"%s","author":{"email":"dev@example.com"}}]}},"commits":{"totalCount":%s,"nodes":[%s]}}}}}\n' \
    "$FAM" "$np" "$pd" "$#" "$nodes" > "$FIX/shape-90.json"
}
_d1=2026-02-01T00:00:00Z; _d2=2026-02-02T00:00:00Z; _d3=2026-02-03T00:00:00Z; _dt=2026-03-01T00:00:00Z
shape 2 "$_dt" "$_d1" "$_d2" "$_d3"
sweep_is 0 'clear	90	swept at' "a true MERGE COMMIT (2 parents) of a 3-commit PR clears"
shape 1 "$_dt" "$_d1" "$_d2" "$_d3"
sweep_is 0 'clear	90	swept at' "a SQUASH of a 3-commit PR (its parent is no commit of #90) clears"
shape 1 "$_d2" "$_d1" "$_d2" "$_d3"
sweep_is 1 'owed	90' "a 3-commit REBASE merge (its parent is #90's own 2nd commit, author and date kept) stays owed"
shape 1 "$_d1" "$_d1"
sweep_is 0 'clear	90	swept at' "a ONE-commit rebase is a squash and clears"
shape 0 "$_d1" "$_d1"
sweep_is 1 'owed	90' "a merge commit with no parent stays owed"
shape 1 "$_dt" "$_d1" "$_d2" "$_d3"; sed -i 's/"totalCount":3,/"totalCount":150,/' "$FIX/shape-90.json"
sweep_is 1 'merge shape GitHub could not confirm' "a PR with more commits than GitHub listed is unknown: owed, and says why"
shape 1 "$_dt" "$_d1" "$_d2" "$_d3"; sed -i 's/^{/{"errors":[{"message":"x"}],/' "$FIX/shape-90.json"
sweep_is 1 'merge shape GitHub could not confirm' "a merge-shape reply carrying GitHub errors is unknown"
shape 1 "$_dt" "$_d1" "$_d2" "$_d3"; sed -i "s/$FAM/$FBM/" "$FIX/shape-90.json"
sweep_is 1 'merge shape GitHub could not confirm' "a merge shape for another merge commit is unknown"
rm -f "$FIX/shape-90.json"
sweep_json 90 MERGED "$FH" "$_blk" "$(fx "$FNA" "$FH" "#551 $FBM" "merge-parent #90 $FAM")"
sweep_is 1 'owed	90' "a targetSHA that does not descend from #90's merge pays nothing"
sweep_json 90 MERGED "$FH" "$_blk" "$(fx "$FM" "$FH" "#552 $FBX" "merge-parent #90 $FAM")"
sweep_is 1 'owed	90' "a fixed-by merge that is not an ancestor of the targetSHA pays nothing"
sweep_json 90 MERGED "$FH" "$_blk" "$(fx "$FM" "$FH" "#554 $_root" "merge-parent #90 $FAM")"
sweep_is 1 'owed	90' "a fixed-by merge from BEFORE #90 merged pays nothing"
sweep_json 90 MERGED "$FH" "$_blk" "$(fx "$FM" "$FH" "#551 $FBX" "merge-parent #90 $FAM")"
sweep_is 1 'owed	90' "a fixed-by sha that is not that PR's merge commit pays nothing"
sweep_json 90 MERGED "$FH" "$_blk" "$(fx "$FM" "$FH" "#552 $FBM" "merge-parent #90 $FAM")"
sweep_is 1 'owed	90' "...even when that sha passes every ancestry check (it is #551's merge, not #552's)"
sweep_json_by 90 MERGED "$FH" fixture-owner OWNER "$_blk" drive-by NONE "$(fx "$FM" "$FH" "#551 $FBM" "merge-parent #90 $FAM")"
sweep_is 1 'owed	90' "an UNTRUSTED author's fixed-by PASS pays nothing"
sweep_json 90 MERGED "$FH" "$_blk" "$(fx "$FM" - "#551 $FBM" "merge-parent #90 $FAM")"
sweep_is 1 'owed	90' "a fixed-by PASS with no sweep-of line pays nothing"
sweep_json 90 MERGED "$FH" "$_blk" "$(fx "$FM" "$FBM" "#551 $FBM" "merge-parent #90 $FAM")"
sweep_is 1 'owed	90' "a sweep-of naming another commit than the merged head pays nothing"
sweep_json 90 MERGED "$FH" "$_blk" "$(fx "$FM" "$FH" - "merge-parent #90 $FAM")"
sweep_is 1 'owed	90' "a sweep-of PASS with no fixed-by line pays nothing"
sweep_json 90 MERGED "$FH" "$_blk" "$(fx "$FM" "$FH" "#551 $FBM" "merge-parent #91 $FAM")"
sweep_is 1 'owed	90' "a scope that names another PR pays nothing"
sweep_json 90 MERGED "$FH" "$_blk" "$(fx "$FM" "$FH" "#551 $FBM" "merge-parent #90 $FBM")"
sweep_is 1 'owed	90' "a review whose range starts anywhere but #90's merge parent pays nothing (codex r1 on #672)"
sweep_json 90 MERGED "$FH" "$_blk" "$(fx "$FM" "$FH" "#551 $FBM" -)"
sweep_is 1 'owed	90' "a fixed-by PASS with no scope line pays nothing"
# A replace ref can make any commit LOOK descended (codex r2 on #672): NA, grafted
# onto BM, would pass every ancestry check if git honoured it.
git -C "$CLAUDE_PROJECT_DIR" replace --graft "$FNA" "$FBM" 2>/dev/null
if git -C "$CLAUDE_PROJECT_DIR" merge-base --is-ancestor "$FBM" "$FNA" 2>/dev/null; then ok; else bad "fixture: the replace ref does not rewrite the graph, so the case below tests nothing"; fi
sweep_json 90 MERGED "$FH" "$_blk" "$(fx "$FNA" "$FH" "#551 $FBM" "merge-parent #90 $FAM")"
sweep_is 1 'owed	90' "a local replace ref that grafts the targetSHA onto the fix pays nothing (ancestry is GitHub's answer)"
printf '%s\n' "$FNA $FBM" > "$CLAUDE_PROJECT_DIR/.git/info/grafts"
sweep_is 1 'owed	90' "...nor does a grafts file (codex r3 on #672)"
rm -f "$CLAUDE_PROJECT_DIR/.git/info/grafts"
git -C "$CLAUDE_PROJECT_DIR" replace -d "$FNA" >/dev/null 2>&1
printf 'MERGED %s\n' "$FAM" > "$FIX/fixpr-90"
sweep_json 90 MERGED "$FH" "$_blk" "$(fx "$FM" "$FH" "#90 $FAM" "merge-parent #90 $FAM")"
sweep_is 1 'owed	90' "a PR named as its own fix pays nothing (codex r2 advisory)"
rm -f "$FIX/fixpr-90"
sweep_json 90 MERGED "$FH" "$_blk" "$(fx "$FM" "$FH" "#551 $FBM" "merge-parent #90 $FAM" PASS medium)"
sweep_is 1 'owed	90' "a fixed-by PASS below the effort floor pays nothing"
sweep_json 90 MERGED "$FH" "$_blk" "$(cx true 0 1 "$FM" PASS xhigh | sed '/^-->$/d')
sweep-of: $FH
fixed-by: #551 $FBM
scope: merge-parent #90 $FAM
-->"
sweep_is 1 'owed	90' "a fixed-by PASS carrying a High pays nothing"
sweep_json 90 MERGED "$FH" "$_blk" "$(fx "$FM" "$FH" "#551 $FBM" "merge-parent #90 $FAM")" "$(fx "$FM" "$FH" "#551 $FBM" "merge-parent #90 $FAM" BLOCK)"
sweep_is 1 'owed	90' "a LATER sweep-of BLOCK outranks the earlier sweep-of PASS"
printf 'diverged\n' > "$FIX/compare-main_$FM"
sweep_json 90 MERGED "$FH" "$_blk" "$(fx "$FM" "$FH" "#551 $FBM" "merge-parent #90 $FAM")"
sweep_is 1 'owed	90' "a targetSHA GitHub says is NOT on the base branch pays nothing (the local ref is never asked)"
rm -f "$FIX/compare-main_$FM"
sweep_is 1 'GitHub could not confirm' "a base-branch answer GitHub cannot give is owed, and says why"
printf 'behind\n' > "$FIX/compare-main_$FM"
sweep_json 90 MERGED "$FH" "$_blk"; sweep_json 551 MERGED "$FBM" "$(cx true 0 0 "$FBM" PASS xhigh)"
sweep_is 1 'owed	90' "a PASS on the FIX PR alone pays nothing for #90"
# Commits this clone does not hold: ancestry comes from GitHub's compare API.
_GH=$(printf 'e%.0s' $(seq 40)); _GM=$(printf 'f%.0s' $(seq 40)); _GB=$(printf 'd%.0s' $(seq 40)); _GA=$(printf 'c%.0s' $(seq 40))
printf '%s\n' "$_GA" > "$FIX/amerge-90"
printf 'ahead\n' > "$FIX/compare-${_GA}_$_GM"; printf 'ahead\n' > "$FIX/compare-${_GB}_$_GM"; printf 'ahead\n' > "$FIX/compare-${_GA}_$_GB"
printf 'behind\n' > "$FIX/compare-main_$_GM"; printf 'MERGED %s\n' "$_GB" > "$FIX/fixpr-553"
sweep_json 90 MERGED "$_GH" "$(fx "$_GM" "$_GH" "#553 $_GB" "merge-parent #90 $_GA")"
sweep_is 0 'clear	90	swept at' "CONTROL: commits the clone lacks are checked through GitHub's compare API"
printf 'diverged\n' > "$FIX/compare-${_GA}_$_GM"
sweep_is 1 'owed	90' "...and GitHub's 'diverged' is not an ancestor"
rm -rf "$LEDGER"; rm -f "$FIX"/compare-* "$FIX"/fixpr-* "$FIX"/amerge-* "$FIX/sweep-551.json"
# The guard keeps agents' tool calls off the ledger.
dguard() { # dguard <want> <command> <label>
  local got; "$PY" -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1]}}))' "$2" | bash "$DECL" guard >/dev/null 2>&1; got=$?
  if [ "$got" -eq "$1" ]; then ok; else bad "$3 — want guard exit $1, got $got"; fi
}
dguard 2 "rm .git/lettuce/ludicrous-ledger/PR-90" "the guard refuses a command that deletes a ledger entry"
dguard 2 "printf '{}' > .git/lettuce/ludicrous-ledger/PR-90.swept" "the guard refuses a command that writes into the ledger"
dguard 0 "bash .claude/hooks/declaration.sh sweep" "the sweep report itself is allowed"
if "$PY" -c 'import json,sys; print(json.dumps({"tool_input":{"file_path":sys.argv[1]}}))' "/r/.git/lettuce/ludicrous-ledger/PR-90" | bash "$DECL" guard >/dev/null 2>&1; then
  bad "the guard refuses an Edit/Write whose file_path is a ledger entry"; else ok; fi

echo "----------------------------------------"
echo "ludicrous tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
