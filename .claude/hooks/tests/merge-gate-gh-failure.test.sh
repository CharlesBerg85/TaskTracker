#!/usr/bin/env bash
# The merge gate FAILS CLOSED on a gh call that runs and errors (LCX 1.8a).
#
# THE CLASS: a failed `gh` call was read as "nothing found", and "nothing found"
# passed. `X=$(gh … 2>/dev/null || echo "")` (or `|| echo "__GH_ERR__"` with no
# else) turned a 502, a rate limit or a dropped connection into "no verdict
# comments", "no checks", "no head to compare", and each of those skipped the
# condition it fed. Harry's sweep found it in a fork's copy (LMZ #136); canon had
# it too. This suite drives each call to fail, three ways (exit 1, rate-limit
# text, empty output), plus the decisions that came with it: a whole-SHA floor
# on targetSHA, a trusted-author filter on verdict blocks, and the newest block
# deciding.
#
# THE CONTRACT IT PINS (#101, made precise):
#   gh NOT INSTALLED            -> fail OPEN (the merge cannot run without gh)
#   gh installed, call errors   -> BLOCK, naming the call and saying retry
#
# Deterministic and offline: a fixture-driven fake gh (asserted to resolve FIRST:
# stub-harness-must-guard-resolution, OBS-266), a throwaway CLAUDE_PROJECT_DIR,
# and a throwaway declarations store. Every merge here is a plain squash, which
# needs no declaration (condition 1 binds bypassing merges only).
#
# GATE_HOOKS_DIR points the suite at ANOTHER copy of the hooks: the mutation
# battery (mutants-gh-failure.sh) runs it against mutated COPIES, never against
# the hooks guarding a live session (#491), and the same switch runs it against
# the pre-fix gate to show which cases that gate fails.
#
# Usage: bash .claude/hooks/tests/merge-gate-gh-failure.test.sh   (exit 0 = all pass)
set -u
HOOKS_DIR="${GATE_HOOKS_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
GATE="$HOOKS_DIR/admin-merge-gate.sh"
PASS=0; FAIL=0
MRG="mer""ge"   # split, so editing this file through a guarded tool is not refused (LC-10)
. "$(dirname "$0")/lib-mask.sh"

PY=""
for _c in python3 python py; do
  if command -v "$_c" >/dev/null 2>&1 && "$_c" -c 'pass' >/dev/null 2>&1; then PY="$_c"; break; fi
done
JQ=$(command -v jq 2>/dev/null) || JQ=""
if [ -z "$PY" ] || [ -z "$JQ" ]; then
  echo "FAIL [gh-failure] this suite needs python and jq (python='$PY' jq='$JQ') — refusing to report green having tested nothing"
  echo "gh-failure tests: 0 passed, 1 failed"; exit 1
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
FIX="$TMP/fixtures"; mkdir -p "$FIX" "$TMP/shim" "$TMP/proj/.claude"

# ── the fake gh ──────────────────────────────────────────────────────────────
# Per call, from fixture files in $GH_FIXTURES. A FAILURE is injected per call
# kind with fail-<kind>-<key>: its first line is the exit code, the rest is what
# gh prints on stderr. empty-<kind>-<key> makes the call succeed with no output.
#   kind      call                                          key    fixture
#   checks    pr checks <n>                                 <n>    checks-<n> (bucket<TAB>name)
#   comments  pr view <n> --json comments                   <n>    comments-<n>.json
#   sha       pr view <n> --json headRefOid                 <n>    sha-<n>
#   title     pr view <n> --json title                      <n>    title-<n>
#   state     pr view <n> --json state                      <n>    state-<n>
#   base      pr view <n> --json baseRefName                <n>    base-<n>
#   nwo       repo view --json nameWithOwner                repo   nwo
#   workflows api … /actions/workflows                      repo   workflows (one id per line)
#   perm      api …/collaborators/<login>/permission        login  perm-<login>
#   files     api …/pulls/<n>[/files]                       <n>    diff-<n>, else one ordinary file
# comments-<n>.json is [{"login","assoc","body"}…], served as GitHub's shape and
# run through the gate's OWN -q filter by a real jq, so the filter is under test.
cat > "$TMP/shim/gh" <<'SHIM'
#!/bin/bash
FIX="${GH_FIXTURES:?}"; J="${GH_SHIM_JQ:?}"
printf '%s\n' "$*" >> "$FIX/_argv.log"
SEL=""; MODE=""; JQF=""; prev=""; QU=""
for a in "$@"; do
  case "$prev" in --jq|-q) JQF="$a"; prev="$a"; continue ;; --hostname) prev="$a"; continue ;; esac
  case "$a" in
    # 1.34 (#859): the queue state is `gh api graphql … resource(url: $u)`. The old
    # `gh pr view --json …mergeQueueEntry…` answers as gh 2.103.3 does: an error.
    graphql) MODE=mqe ;;
    u=*) QU=${a#u=} ;;
    *mergeQueueEntry*) [ "$MODE" = mqe ] || MODE=mqeold ;;
    url) [ -z "$MODE" ] && MODE=url ;;
    checks) MODE=checks ;;
    api) MODE=api ;;
    comments) [ -z "$MODE" ] && MODE=comments ;;
    comment) [ -z "$MODE" ] && MODE=postc ;;   # gh pr comment <n> --body … (#800 PR F: the ENQUEUE-GATE marker)
    headRefOid) [ -z "$MODE" ] && MODE=sha ;;
    title) [ -z "$MODE" ] && MODE=title ;;
    state) [ -z "$MODE" ] && MODE=state ;;
    baseRefName) [ -z "$MODE" ] && MODE=base ;;
    nameWithOwner) [ -z "$MODE" ] && MODE=nwo ;;
    -q|--jq|pr|view|repo|--json|--paginate|bucket,name) ;;
    -*) ;;
    *) [ -z "$SEL" ] && SEL="$a" ;;
  esac
  prev="$a"
done
KEY="$SEL"
if [ "$MODE" = api ]; then
  case "$SEL" in
    */actions/workflows*) MODE=workflows; KEY=repo ;;
    */collaborators/*/permission) MODE=perm; KEY=${SEL#*/collaborators/}; KEY=${KEY%%/*} ;;
    */pulls/[0-9]*) MODE=files; KEY=${SEL#*/pulls/}; KEY=${KEY%%[/?]*} ;;
    */rules/branches/*) MODE=rules; KEY=${SEL##*/} ;;
    */issues/*/comments*) MODE=ledger; KEY=${SEL#*/issues/}; KEY=${KEY%%/*} ;;   # #871: the live-claim ledger
  esac
fi
[ "$MODE" = nwo ] && KEY=repo
[ "$MODE" = mqe ] && KEY=${QU##*/}
if [ -f "$FIX/fail-$MODE-$KEY" ]; then
  [ -f "$FIX/failout-$MODE-$KEY" ] && cat "$FIX/failout-$MODE-$KEY"   # what it printed before failing
  rc=$(head -1 "$FIX/fail-$MODE-$KEY"); tail -n +2 "$FIX/fail-$MODE-$KEY" >&2; exit "$rc"
fi
[ -f "$FIX/empty-$MODE-$KEY" ] && exit 0
case "$MODE" in
  checks)   [ -f "$FIX/checks-$KEY" ] && { cat "$FIX/checks-$KEY"; exit 0; }
            echo "no checks reported on the 'feature-$KEY' branch" >&2; exit 1 ;;
  comments) [ -f "$FIX/comments-$KEY.json" ] || { echo '{"comments":[]}' | "$J" -r "$JQF" | tr -d '\r'; exit 0; }
            "$J" '{comments: [.[] | {author: (if .login == null then null else {login: .login} end), authorAssociation: .assoc, body: .body}]}' \
              "$FIX/comments-$KEY.json" | "$J" -r "$JQF" | tr -d '\r'; exit "${PIPESTATUS[1]}" ;;
  sha|title|state|base)
            # sha-seq-<n>: the head MOVES. The Nth head read answers line N (the
            # last line once they run out); the count lives in sha-seq-<n>.n.
            if [ "$MODE" = sha ] && [ -f "$FIX/sha-seq-$KEY" ]; then
              c=$(cat "$FIX/sha-seq-$KEY.n" 2>/dev/null || echo 0); c=$((c + 1)); echo "$c" > "$FIX/sha-seq-$KEY.n"
              l=$(sed -n "${c}p" "$FIX/sha-seq-$KEY"); [ -n "$l" ] || l=$(tail -1 "$FIX/sha-seq-$KEY")
              printf '%s\n' "$l"; exit 0
            fi
            [ -f "$FIX/$MODE-$KEY" ] && { cat "$FIX/$MODE-$KEY"; exit 0; }
            echo "no pull requests found" >&2; exit 1 ;;
  nwo)      echo "o/r"; exit 0 ;;
  rules)    if [ -f "$FIX/rules-$KEY" ]; then cat "$FIX/rules-$KEY"; else echo none; fi; exit 0 ;;
  # mqe-seq-<n>: one answer per read, first line first (the last line repeats), for
  # GitHub catching up after an enqueue (#855).
  # mqj-<n>: a real GraphQL response body, run through the gate's OWN -q filter by
  # a real jq (#859), so the filter is under test, not a canned answer.
  mqeold)   echo 'Unknown JSON field: "mergeQueueEntry"' >&2; exit 1 ;;
  # ledger-<issue>.json: the issue's comments as the REST API returns them, run
  # through the caller's --jq (lib-pr-slot.sh prslot_fetch) one compact object a line.
  ledger)   [ -f "$FIX/ledger-$KEY.json" ] || { echo "HTTP 404" >&2; exit 1; }
            "$J" -c "$JQF" "$FIX/ledger-$KEY.json" | tr -d '\r'; exit "${PIPESTATUS[0]}" ;;
  url)      if [ -f "$FIX/url-$KEY" ]; then cat "$FIX/url-$KEY"; else echo "https://github.com/o/r/pull/$KEY"; fi; exit 0 ;;
  mqe)      if [ -f "$FIX/mqj-$KEY" ]; then "$J" -r "$JQF" "$FIX/mqj-$KEY" | tr -d '\r'; exit "${PIPESTATUS[0]}"; fi
            if [ -f "$FIX/mqe-seq-$KEY" ]; then
              head -n 1 "$FIX/mqe-seq-$KEY"
              [ "$(wc -l < "$FIX/mqe-seq-$KEY")" -gt 1 ] && { tail -n +2 "$FIX/mqe-seq-$KEY" > "$FIX/mqe-seq-$KEY.n"; mv "$FIX/mqe-seq-$KEY.n" "$FIX/mqe-seq-$KEY"; }
              exit 0
            fi
            if [ -f "$FIX/mqe-$KEY" ]; then cat "$FIX/mqe-$KEY"; else echo queued; fi; exit 0 ;;
  workflows) [ -f "$FIX/workflows" ] && cat "$FIX/workflows"; exit 0 ;;
  perm)     if [ -f "$FIX/perm-$KEY" ]; then cat "$FIX/perm-$KEY"; else echo none; fi; exit 0 ;;
  postc)    exit 0 ;;   # posted; the body is in _argv.log (fail-postc-<n> makes it fail)
  files)
    if [ -f "$FIX/diff-$KEY" ]; then FJ=$("$J" -R '{filename: ., status: "modified"}' "$FIX/diff-$KEY" | "$J" -s .)
    else FJ='[{"filename":"src/lib/fixture-default.ts","status":"modified"}]'; fi
    case "$SEL" in
      */files*) printf '%s' "$FJ" | "$J" -r "$JQF" | tr -d '\r' ;;
      *) printf '{"changed_files":%s}' "$(printf '%s' "$FJ" | "$J" length | tr -d '\r')" | "$J" -r "$JQF" | tr -d '\r' ;;
    esac
    exit 0 ;;
  *) exit 1 ;;
esac
SHIM
chmod +x "$TMP/shim/gh"
export GH_SHIM_JQ="$JQ" GH_FIXTURES="$FIX"
export PATH="$TMP/shim:$PATH"
export CLAUDE_PROJECT_DIR="$TMP/proj"
export LETTUCE_STATE_DIR="$TMP/lettuce-state"
export APPDATA="$TMP/appdata"
export LOCALAPPDATA="$TMP/localappdata"   # the packaged app's root (declaration.sh 1.8, #616), off the real one
# The post-enqueue re-reads (1.30, #855) wait 1+2+4+8 s by default; the fixtures
# answer at once, so the suite waits nothing (QM13 checks the default schedule).
export ADMIN_GATE_ENQUEUE_RETRY_SECS="0 0 0"
unset GH_REPO GH_HOST
SID="2b2b2b2b-0000-0000-0000-000000000001"

# The shim must be the gh that runs (stub-harness-must-guard-resolution): a C:/
# HOME can split PATH so the REAL gh answers, and every case would test GitHub.
if [ "$(command -v gh)" != "$TMP/shim/gh" ]; then
  echo "FAIL [gh-failure] the fake gh does not resolve first ($(command -v gh)) — refusing to run against a real gh"
  echo "gh-failure tests: 0 passed, 1 failed"; exit 1
fi

# ── assertions ───────────────────────────────────────────────────────────────
ok()  { PASS=$((PASS+1)); }
bad() { FAIL=$((FAIL+1)); echo "FAIL [gh-failure] $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | head -8 | sed 's/^/       | /'; }
payload() { "$PY" -c 'import json,sys
print(json.dumps({"session_id":sys.argv[1],"tool_name":"Bash","tool_input":{"command":sys.argv[2]}}))' "$SID" "$1"; }
reset_state() { rm -rf "$CLAUDE_PROJECT_DIR/.claude"; mkdir -p "$CLAUDE_PROJECT_DIR/.claude"; }
# gate <want-exit> <pr> <ere-on-stderr|-> <label> [PATH]
gate() { gatec "$1" "$2" "$3" "$4" "gh pr $MRG $2 --squash" "${5:-$PATH}"; }
# gatec <want-exit> <pr> <ere-on-stderr|-> <label> <command> [PATH] — any command
gatec() {
  local err got
  err=$(payload "$5" | PATH="${6:-$PATH}" bash "$GATE" 2>&1 >/dev/null); got=$?
  if [ "$got" -eq "$1" ] && { [ "$3" = - ] || printf '%s' "$err" | grep -Eq -- "$3"; }; then ok
  else bad "$4 — want exit $1${3:+ + /$3/}, got $got" "$err"; fi
  reset_state   # an allowed merge arms the ratchet; each case stands alone
}

# ── fixtures ─────────────────────────────────────────────────────────────────
sha_of() { printf '%s%s' "$1" 0000000000000000000000000000000000000000 | cut -c1-40; }   # 40 hex
OLD_SHA=e1d0000000000000000000000000000000000000
OWNER=fx-owner; echo admin > "$FIX/perm-$OWNER"
# cx <codex> <critical> <high> <targetSHA> <verdict> [effort, default high; - omits the line]
cx() {
  local eff="${6:-high}" el='' sr=xhigh
  [ "$eff" = - ] || el="effort: $eff\n"
  # security_review (1.17, #638 §2): this shim serves no PR base, so every PR's
  # AUTH-CRITICAL class is "cannot be ruled out"; the line keeps each case about
  # what it was written for. The class itself: evidence-gate.test.sh. A run that
  # did not run claims no security pass, as codex-review.js stamps it (1.18,
  # codex r7 on #660: the newest block that speaks to security decides).
  [ "$1" = true ] || sr=none
  printf "codex review complete.\n\n<!-- CODEX-VERDICT v1\nroute: STANDARD FEATURE\ncodex: %s\ncritical: %s\nhigh: %s\nverifiers: 3\n${el}security_review: ${sr}\ntargetSHA: %s\nverdict: %s\n-->\n" "$1" "$2" "$3" "$4" "$5"
}
# rv <targetSHA> <verdict>
# security_review (1.18, #654): the AUTH-CRITICAL check runs on the REVIEW-VERDICT
# path too, and this shim serves no PR base, so a block carries the line as cx does.
rv() { printf 'adversarial review complete.\n\n<!-- REVIEW-VERDICT v1\nroute: STANDARD FEATURE\nrigor: full\ncodex: true\ndimensions: correctness\nagents: 4\nsecurity_review: xhigh\ntargetSHA: %s\nverdict: %s\n-->\n' "$1" "$2"; }
# comments <n> then (<login> <assoc> <body>)... — the PR's comments, oldest first
comments() {
  local n="$1"; shift
  "$PY" -c 'import json,sys
a=sys.argv[2:]; print(json.dumps([{"login":a[i] or None,"assoc":a[i+1],"body":a[i+2]} for i in range(0,len(a),3)]))' x "$@" > "$FIX/comments-$n.json"
}
# fail <kind> <key> <rc> [stderr]  /  empty <kind> <key>
fail()  { { echo "$3"; [ -n "${4:-}" ] && printf '%s\n' "$4"; } > "$FIX/fail-$1-$2"; }
empty() { : > "$FIX/empty-$1-$2"; }
# good_pr <n> — a PR that clears every condition: green CI, a clean codex verdict
# from the repo owner on the current head.
good_pr() {
  local n="$1" h; h=$(sha_of "$n")
  rm -f "$FIX"/*-"$n" "$FIX"/*-"$n".json "$FIX/workflows"
  printf 'pass\tci\npass\tlint\n' > "$FIX/checks-$n"
  printf '%s\n' "$h" > "$FIX/sha-$n"
  printf 'an ordinary PR\n' > "$FIX/title-$n"
  comments "$n" "$OWNER" OWNER "$(cx true 0 0 "$h" PASS)"
}
RATE='gh: API rate limit exceeded for user ID 1. (HTTP 403)'

reset_state

# ── CONTROLS: the fixture clears the gate when nothing fails ─────────────────
good_pr 200
gate 0 200 - "CONTROL: a green PR with a clean owner verdict on its head merges"

# ── 1. the comments read (§4 used to be skipped whole on any failure) ────────
good_pr 201; fail comments 201 1 'HTTP 502: Bad Gateway (https://api.github.com/graphql)'
gate 2 201 'could not read its comments.*exit 1' "comments read fails (exit 1, 502) -> BLOCK, not a skipped verdict check"
good_pr 202; fail comments 202 1 "$RATE"
gate 2 202 'could not read its comments.*rate limit' "comments read rate-limited -> BLOCK, naming gh's own error"
good_pr 203; fail comments 203 4 'error connecting to api.github.com'
gate 2 203 'retry' "comments read fails (exit 4, network) -> BLOCK, saying retry"
good_pr 204; comments 204 "$OWNER" OWNER '__GH_ERR__'
gate 2 204 'no machine-readable review verdict' "a comment whose whole body is __GH_ERR__ is a comment, not a skip"
good_pr 205; empty comments 205
gate 2 205 'no machine-readable review verdict' "comments read returns nothing -> no verdict -> BLOCK"

# ── 2. the checks read, and the no-checks probes behind it ───────────────────
good_pr 210; rm -f "$FIX/checks-210"; fail checks 210 1 "$RATE"
gate 2 210 'could not read its CI checks' "checks read rate-limited, zero workflows -> BLOCK (it is not 'no checks')"
good_pr 211; rm -f "$FIX/checks-211"; fail checks 211 1 'HTTP 502: Bad Gateway'
fail nwo repo 1 'HTTP 502: Bad Gateway'
gate 2 211 'could not read its CI checks' "checks read AND repo probe fail -> BLOCK"
rm -f "$FIX/fail-nwo-repo"
good_pr 212; rm -f "$FIX/checks-212"; empty checks 212
fail nwo repo 1 'HTTP 502: Bad Gateway'
gate 2 212 "could not read this repository's name" "no checks + repo-name probe fails -> BLOCK (used to allow)"
rm -f "$FIX/fail-nwo-repo"
good_pr 213; rm -f "$FIX/checks-213"
fail workflows repo 1 "$RATE"
gate 2 213 "could not read this repository's workflow list" "no checks reported + workflow probe rate-limited -> BLOCK (used to allow)"
rm -f "$FIX/fail-workflows-repo"
good_pr 214; rm -f "$FIX/checks-214"
gate 0 214 - "CONTROL: 'no checks reported' on a repo with ZERO workflows still merges (the one gh failure that IS an answer)"
good_pr 215; rm -f "$FIX/checks-215"; printf '101\n102\n' > "$FIX/workflows"
gate 2 215 'reports NO CI checks' "CONTROL: no checks on a repo WITH workflows still blocks (OBS-128)"
rm -f "$FIX/workflows"
good_pr 216; printf 'pass\tci\nfail\tlint\n' > "$FIX/checks-216"
gate 2 216 'failing, pending, or cancelled' "CONTROL: a failing check still blocks"

# ── 3. the head read (both stale-review guards were skipped on an empty head) ─
good_pr 220; comments 220 "$OWNER" OWNER "$(cx true 0 0 "$OLD_SHA" PASS)"; fail sha 220 1 'HTTP 502: Bad Gateway'
gate 2 220 'could not read its head commit' "head read fails under a STALE codex verdict -> BLOCK (stale guard used to be skipped)"
good_pr 221; comments 221 "$OWNER" OWNER "$(rv "$OLD_SHA" PASS)"; fail sha 221 1 "$RATE"
gate 2 221 'could not read its head commit' "head read rate-limited under a STALE review verdict -> BLOCK"
good_pr 222; comments 222 "$OWNER" OWNER "$(cx true 0 0 "$OLD_SHA" PASS)"; empty sha 222
gate 2 222 'not a full commit id|could not read its head' "head read returns nothing -> BLOCK"
good_pr 224; comments 224 "$OWNER" OWNER "$(cx true 0 0 "$OLD_SHA" PASS)"
fail sha 224 1 'HTTP 502: Bad Gateway'; printf '%s\n' "$OLD_SHA" > "$FIX/failout-sha-224"
gate 2 224 'could not read its head commit \(gh pr view --json headRefOid\), which every check is bound to' "head read EXITS 1 after printing a whole id -> BLOCK at the FIRST read (the exit status decides, not the output; the recheck is not what refuses)"
good_pr 223; comments 223 "$OWNER" OWNER "$(cx true 0 0 "$OLD_SHA" PASS)"
gate 2 223 'STALE' "CONTROL: a stale codex verdict with a readable head blocks"

# ── 4. targetSHA must be a whole commit id ───────────────────────────────────
good_pr 230; printf 'd%s\n' 230000000000000000000000000000000000000 > "$FIX/sha-230"
comments 230 "$OWNER" OWNER "$(cx true 0 0 d PASS)"
gate 2 230 'not.*whole commit id' "codex 'targetSHA: d' on a head starting with d -> BLOCK (was a prefix match)"
good_pr 231; printf 'd%s\n' 231000000000000000000000000000000000000 > "$FIX/sha-231"
comments 231 "$OWNER" OWNER "$(rv d PASS)"
gate 2 231 'not.*whole commit id' "review 'targetSHA: d' on a head starting with d -> BLOCK"
good_pr 232; comments 232 "$OWNER" OWNER "$(cx true 0 0 "$(sha_of 232 | cut -c1-7)" PASS)"
gate 2 232 'not.*whole commit id' "a 7-character abbreviation is refused too (both producers stamp the full id)"
# A head WITH hex letters, or upper-casing it changes nothing and the case is vacuous.
good_pr 233; printf 'abcdef%s\n' 2330000000000000000000000000000000 > "$FIX/sha-233"
comments 233 "$OWNER" OWNER "$(cx true 0 0 ABCDEF2330000000000000000000000000000000 PASS)"
gate 0 233 - "CONTROL: the full id in upper case still matches the head"

# ── 5. only an account that can push here counts ─────────────────────────────
good_pr 240; comments 240 drive-by NONE "$(cx true 0 0 "$(sha_of 240)" PASS)"
gate 2 240 'IGNORED.*drive-by' "a clean verdict from a stranger (NONE) -> ignored -> BLOCK"
good_pr 241; comments 241 helper CONTRIBUTOR "$(cx true 0 0 "$(sha_of 241)" PASS)"; echo write > "$FIX/perm-helper"
gate 2 241 'IGNORED.*helper' "a CONTRIBUTOR's verdict -> ignored without a lookup, even if GitHub would say write"
good_pr 242; comments 242 reader MEMBER "$(cx true 0 0 "$(sha_of 242)" PASS)"; echo read > "$FIX/perm-reader"
gate 2 242 'IGNORED.*reader' "an org MEMBER with only read access -> ignored -> BLOCK"
good_pr 243; comments 243 writer MEMBER "$(cx true 0 0 "$(sha_of 243)" PASS)"; echo write > "$FIX/perm-writer"
gate 0 243 - "CONTROL: an org MEMBER with write access counts"
good_pr 244; comments 244 flaky COLLABORATOR "$(cx true 0 0 "$(sha_of 244)" PASS)"; fail perm flaky 1 "$RATE"
gate 2 244 "permission of 'flaky'" "the author's permission lookup fails -> BLOCK (unchecked is not checked)"
good_pr 245; comments 245 "$OWNER" OWNER "$(cx true 0 1 "$(sha_of 245)" BLOCK)" \
                         drive-by NONE "$(cx true 0 0 "$(sha_of 245)" PASS)"
gate 2 245 'not CLEAN' "a stranger's later PASS does not clear the owner's BLOCK"
good_pr 246; comments 246 'dependabot[bot]' MEMBER "$(cx true 0 0 "$(sha_of 246)" PASS)"; echo write > "$FIX/perm-dependabot[bot]"
gate 2 246 'IGNORED' "a bot login never counts, whatever GitHub says it may do"
# A block is parsed within ONE comment. A stranger's UNCLOSED block used to run on
# into the next comment and close at the owner's `-->`, and so read as the owner's.
good_pr 247
comments 247 drive-by NONE "$(cx true 0 0 "$(sha_of 247)" PASS | sed '/^-->$/d')" \
                       "$OWNER" OWNER 'template footer -->'
gate 2 247 'no machine-readable review verdict' "a stranger's unclosed block cannot borrow the owner's closing line"

# ── 6. the newest block for the head decides ─────────────────────────────────
good_pr 250; comments 250 "$OWNER" OWNER "$(rv "$OLD_SHA" PASS)" "$OWNER" OWNER "$(cx true 0 0 "$(sha_of 250)" PASS)"
gate 0 250 - "an OLD review verdict beside a NEWER clean codex verdict on the head -> the newer one decides (was: stale BLOCK)"
good_pr 251; comments 251 "$OWNER" OWNER "$(cx true 0 0 "$(sha_of 251)" PASS)" "$OWNER" OWNER "$(cx true 1 0 "$OLD_SHA" BLOCK)"
gate 0 251 - "a later block about ANOTHER commit does not displace the block for the head"
good_pr 252; comments 252 "$OWNER" OWNER "$(rv "$(sha_of 252)" BLOCK)" "$OWNER" OWNER "$(cx true 0 0 "$(sha_of 252)" PASS)"
gate 2 252 'did not PASS' "the stronger reviewer's BLOCK on the head is not cleared by a later codex PASS"
good_pr 255; comments 255 "$OWNER" OWNER "$(rv "$(sha_of 255)" PASS)" "$OWNER" OWNER "$(cx false 0 0 "$(sha_of 255)" BLOCK)"
gate 0 255 - "the stronger reviewer's PASS on the head is not undone by a later failed codex run"
good_pr 253; comments 253 "$OWNER" OWNER "$(cx true 0 1 "$(sha_of 253)" BLOCK)" "$OWNER" OWNER "$(cx true 0 0 "$(sha_of 253)" PASS)"
gate 0 253 - "CONTROL: a re-run codex PASS on the same head supersedes its own earlier BLOCK"
good_pr 254; comments 254 "$OWNER" OWNER "$(cx true 0 0 "$OLD_SHA" PASS)" "$OWNER" OWNER "$(cx true 0 0 "$(printf 'f%.0s' $(seq 40))" PASS)"
gate 2 254 'STALE' "CONTROL: with no block on the head, the newest block decides and is stale"

# ── 7. a merged PR's leftover intent: its state read must answer ─────────────
good_pr 260
printf '{"hooks":{"PostToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"admin-merge-gate.sh --post"}]}]}}\n' > "$TMP/settings.json"
sweep_case() { # sweep_case <want> <ere> <label>
  cp "$TMP/settings.json" "$CLAUDE_PROJECT_DIR/.claude/settings.json"
  printf 'PR 261 2026-01-01 awaiting merge confirmation\n' > "$CLAUDE_PROJECT_DIR/.claude/arm-intent-261"
  gate "$1" 260 "$2" "$3"
}
fail state 261 1 "$RATE"
sweep_case 2 'PR #261 has an unconfirmed merge intent' "an intent whose PR's state cannot be read -> BLOCK (its debt was skipped)"
rm -f "$FIX/fail-state-261"; echo MERGED > "$FIX/state-261"
sweep_case 0 'NOTICE: close-out for PR #261' "CONTROL: an intent whose PR MERGED arms its debt and announces it (#800: not a block)"
echo OPEN > "$FIX/state-261"
sweep_case 0 - "CONTROL: an intent whose PR is still OPEN is kept and does not block"

# ── 8. a declared posture the reviewer resolver could not read ───────────────
good_pr 270
posture() { printf 'parent-branch %s charles\n' "$(date +%F)" > "$CLAUDE_PROJECT_DIR/.claude/integration-mode"
            printf 'live %s charles\n' "$(date +%F)" > "$CLAUDE_PROJECT_DIR/.claude/launch-state"; }
posture; fail base 270 1 'HTTP 502: Bad Gateway'
gate 2 270 'REQUIRED REVIEWER COULD NOT BE ESTABLISHED' "a declared posture + the resolver's gh read failing (exit 3) + a codex verdict -> BLOCK (was skipped)"
good_pr 271; posture; fail base 271 1 'HTTP 502: Bad Gateway'
comments 271 "$OWNER" OWNER "$(rv "$(sha_of 271)" PASS)"
gate 0 271 - "CONTROL: the same, with a REVIEW-VERDICT (the stronger artifact satisfies any requirement)"
good_pr 272; posture; fail base 272 1 'HTTP 502: Bad Gateway'
comments 272 "$OWNER" OWNER "$(rv "$(sha_of 272)" PASS)" "$OWNER" OWNER "$(cx true 0 0 "$(sha_of 272)" PASS)"
gate 0 272 - "an unreadable requirement with a REVIEW-VERDICT AND a newer codex verdict -> the REVIEW-VERDICT decides"
# The REVIEW-VERDICT is on an OLDER commit and the codex block on the head. A codex
# block cannot stand in here at all, so the REVIEW-VERDICT is still the one tried
# (a branch update could carry it); this one is stale, and says so.
good_pr 273; posture; fail base 273 1 'HTTP 502: Bad Gateway'
comments 273 "$OWNER" OWNER "$(rv "$OLD_SHA" PASS)" "$OWNER" OWNER "$(cx true 0 0 "$(sha_of 273)" PASS)"
gate 2 273 'STALE' "an unreadable requirement: an older REVIEW-VERDICT is still the one judged, not the codex block on the head"

# ── 8b. a jq that fails on the derived requirement's read-back ───────────────
# The rigor/codex floor reads route-from-diff's answer with three jq calls; an
# empty DERIVED_CODEX from a FAILED one read as "codex not required".
JQB="$TMP/jq-breaks"; mkdir -p "$JQB"
printf '#!/bin/bash\ncase "$*" in *requires.codex*) exit 5 ;; esac\nexec "%s" "$@"\n' "$JQ" > "$JQB/jq"; chmod +x "$JQB/jq"
if [ "$(PATH="$JQB:$PATH" command -v jq)" = "$JQB/jq" ] && ! PATH="$JQB:$PATH" jq -n '.requires.codex' >/dev/null 2>&1 \
   && [ "$(PATH="$JQB:$PATH" jq -n '1')" = 1 ]; then
  good_pr 285; comments 285 "$OWNER" OWNER "$(rv "$(sha_of 285)" PASS)"
  gate 2 285 'could not be read back' "jq fails reading .requires.codex -> BLOCK (the codex floor was skipped)" "$JQB:$PATH"
else
  bad "fixture: the failing-jq wrapper does not resolve first, or does not fail only on .requires.codex"
fi

# ── 9. the title read on a PR with no verdict ────────────────────────────────
good_pr 280; comments 280 "$OWNER" OWNER 'looks good to me'; fail title 280 1 "$RATE"
gate 2 280 'could not read its title' "no verdict + the title read fails -> BLOCK naming the call"

# ── 10. the toolchain: gh NOT FOUND here refuses (LCX 1.8b), erroring blocks ─
# gh absent: a PATH holding what the gate needs, and no gh. lib-mask.sh RULE 1:
# exec-wrappers, never copies or links; the mask asserts it was built.
# Until 1.8b this case failed OPEN (#101): "the merge cannot run without gh
# either". Liquid Manzana's triage (LMZ #222) showed it can — gh named by path,
# or a gh only the merge shell's profile puts on PATH — so it refuses now.
NOGH="$TMP/nogh-bin"
mask_build "$NOGH" bash sh date sed grep cat mkdir rm head tail awk dirname basename env tr cut sort uniq wc jq \
  || bad "fixture: the gh-less mask could not be built"
mask_guard "$NOGH" "$NOGH" "gh-failure gh-absent"
mask_forbids "$NOGH" "gh-failure gh-absent" gh
mask_requires "$NOGH" "gh-failure gh-absent" jq
good_pr 290
gate 2 290 'gh cannot be found from this hook' "gh not on the HOOK's PATH, bare gh -> BLOCK (the merge's shell may still find it)" "$NOGH"
good_pr 293
gatec 2 293 'gh cannot be found from this hook' "gh named by an ABSOLUTE path, not on the hook's PATH -> BLOCK (failed OPEN before 1.8b)" \
  "\"/c/Program Files/GitHub CLI/gh.exe\" pr $MRG 293 --squash" "$NOGH"
good_pr 294
# #809: a backslash in the command word makes the program name unreadable to the
# merge gate, so its fail-closed refusal fires before the gh-not-found check. Still
# a BLOCK, with the earlier message.
gatec 2 294 'whose name the merge gate cannot read' "gh named by a Windows path with backslashes -> BLOCK" \
  "'C:\\Program Files\\GitHub CLI\\gh.exe' pr $MRG 294 --squash" "$NOGH"
# ...with a leftover intent waiting for the sweep, too: the sweep runs BEFORE the
# guard and must not crash or allow on its own (codex review of #510).
good_pr 292
cp "$TMP/settings.json" "$CLAUDE_PROJECT_DIR/.claude/settings.json"
printf 'PR 261 2026-01-01 awaiting merge confirmation\n' > "$CLAUDE_PROJECT_DIR/.claude/arm-intent-261"
gate 2 292 'gh cannot be found from this hook' "gh not found here, with a leftover intent -> BLOCK at the guard" "$NOGH"
# gh present, every call erroring: the merge CAN run, so nothing may pass.
good_pr 291
for _k in checks comments sha title; do fail "$_k" 291 1 'gh: To get started with GitHub CLI, please run:  gh auth login'; done
gate 2 291 'could not read' "gh PRESENT but unauthenticated / erroring on every call -> BLOCK"

# ── 11. CI green is an ALLOWLIST (LCX 1.8b) ──────────────────────────────────
# It was a denylist (fail|pending|cancel), so any other bucket read as green.
good_pr 300; printf 'pass\tci\nneutral\tlint\n' > "$FIX/checks-300"
gate 2 300 'bucket this gate does not count as green' "an UNKNOWN bucket ('neutral') -> BLOCK (read as green before 1.8b)"
good_pr 301; printf 'pass\tci\nstale\tlint\n' > "$FIX/checks-301"
gate 2 301 'stale' "a NEW bucket name gh might add ('stale') -> BLOCK"
good_pr 302; printf 'pass\tci\n\tlint\n' > "$FIX/checks-302"
gate 2 302 'does not count as green' "an EMPTY bucket -> BLOCK"
good_pr 303; printf 'pass\tci\npassed\tlint\n' > "$FIX/checks-303"
gate 2 303 'passed' "a bucket that only STARTS with pass ('passed') -> BLOCK (the whole field must match)"
good_pr 304; printf 'pass\tci\nskipping\tdeploy\n' > "$FIX/checks-304"
gate 0 304 - "CONTROL: pass + skipping is green"
good_pr 306; printf 'skipping\tci\nskipping\tlint\n' > "$FIX/checks-306"
gate 2 306 'NONE of them passed' "an ALL-SKIPPED check list -> BLOCK (no check passed; liquid-acre-marketplace #132)"
good_pr 307; printf 'skipping\tci\n' > "$FIX/checks-307"; echo "$(date +%F) NO-CHECKS-REPORTED: every job is paths-filtered here" > "$CLAUDE_PROJECT_DIR/.claude/ci-waiver"
gate 0 307 - "CONTROL: an all-skipped list clears with the distinguished NO-CHECKS-REPORTED waiver"
good_pr 308; printf 'skipping\tci\nfail\tlint\n' > "$FIX/checks-308"; echo "$(date +%F) lint: known-broken" > "$CLAUDE_PROJECT_DIR/.claude/ci-waiver"
gate 0 308 - "CONTROL: skipped + a check-scoped WAIVED failure clears condition 3 (the documented blocker path; not all-skipped)"
good_pr 305; printf 'pass\tci\nneutral\tlint\n' > "$FIX/checks-305"; echo "$(date +%F) lint: known-flaky" > "$CLAUDE_PROJECT_DIR/.claude/ci-waiver"
gate 0 305 - "CONTROL: a check-scoped waiver still clears an unknown bucket by NAME"
# A FULL CHECK LIST (#747). Since the CI cut there is no path gate and no skipped
# job: every job runs on every PR. Condition 3 has no list of required names: all
# of them passing is green, one of them pending is not.
# The rows come from a FIXTURE workflow written here, shaped like a real one (job
# ids, job names, step names at a deeper indent). They used to come from the
# repo's own .github/workflows/validate.yml -- canon's file, which a fork does not
# have (a fork's CI is its own ci.yml), so in every fork this case failed on a
# missing file rather than on the gate (#806 point 5; the #745 leak class). The
# gate never reads the workflow; the names are only realistic labels, so a
# fixture tests exactly what the canon file did.
_WF="$TMP/fixture-validate.yml"
cat > "$_WF" <<'WF'
name: validate
on: [pull_request]
jobs:
  manifest:
    name: Vend manifest current
    runs-on: ubuntu-latest
    steps:
      - name: check the manifest
        run: echo ok
  hooks:
    name: Hook regression tests (deterministic, no AI)
    runs-on: ubuntu-latest
    steps:
      - name: run the hook suite
        run: echo ok
  workflows:
    name: Workflow executor tests
    runs-on: ubuntu-latest
    steps:
      - run: echo ok
  links:
    name: Links resolve
    runs-on: ubuntu-latest
    steps:
      - run: echo ok
  freshness:
    name: Vend freshness
    runs-on: ubuntu-latest
    steps:
      - run: echo ok
  sample:
    name: Sample fork suites
    runs-on: ubuntu-latest
    steps:
      - run: echo ok
WF
_rows() { # _rows <bucket for the LAST job> -> every fixture job as "bucket<TAB>name"
  awk -v lb="$1" '
    /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { id = $1; next }
    /^    name: / && id != "" { nm = $0; sub(/^    name: /, "", nm); n++; names[n] = nm; id = "" }
    END { for (i = 1; i <= n; i++) printf "%s\t%s\n", (i == n ? lb : "pass"), names[i] }
  ' "$_WF"
}
rm -f "$CLAUDE_PROJECT_DIR/.claude/ci-waiver"   # no waiver may help these two cases
good_pr 309; _rows pass > "$FIX/checks-309"
if [ "$(grep -c '^pass	' "$FIX/checks-309")" -ge 5 ] && grep -q '^pass	Hook regression tests (deterministic, no AI)$' "$FIX/checks-309"; then
  gate 0 309 - "CONTROL: every job of a full workflow passing is green (#747)"
else
  bad "could not build the check list from the fixture workflow" "$(head -5 "$FIX/checks-309")"
fi
good_pr 312; _rows pending > "$FIX/checks-312"
gate 2 312 'failing, pending' "the same list with one real job still PENDING -> BLOCK (#747)"

# ── 12. every check is bound to ONE head, read first (LCX 1.8b) ──────────────
# sha-seq: the first head read answers line 1, the next line 2. A head that moves
# between the read every check is bound to and the recheck after them refuses.
good_pr 310; printf '%s\n%s\n' "$(sha_of 310)" "$(sha_of 3109)" > "$FIX/sha-seq-310"
gate 2 310 'head MOVED while this gate was checking' "the head moves AFTER the checks were read -> BLOCK"
good_pr 311; printf '%s\n%s\n' "$(sha_of 311)" "$(sha_of 311)" > "$FIX/sha-seq-311"
gate 0 311 - "CONTROL: a head that stays put merges (both reads agree)"
good_pr 313; printf '%s\n%s\n' "$(sha_of 313)" "not-a-sha" > "$FIX/sha-seq-313"
gate 2 313 'head MOVED' "the recheck answers garbage -> BLOCK (garbage is not the same head)"
# --match-head-commit makes GitHub refuse a merge whose head moved after the gate.
good_pr 314
gatec 0 314 - "--match-head-commit naming the checked head, whole -> merges" "gh pr $MRG 314 --squash --match-head-commit $(sha_of 314)"
good_pr 315
gatec 0 315 - "--match-head-commit=<head> (inline form) -> merges" "gh pr $MRG 315 --squash --match-head-commit=$(sha_of 315)"
good_pr 316
gatec 2 316 'does not name PR 316' "--match-head-commit naming ANOTHER commit -> BLOCK" "gh pr $MRG 316 --squash --match-head-commit $OLD_SHA"
good_pr 317
gatec 2 317 'does not name PR 317' "--match-head-commit with a 7-character prefix -> BLOCK (whole id only)" "gh pr $MRG 317 --squash --match-head-commit $(sha_of 317 | cut -c1-7)"
good_pr 318
gatec 2 318 'given 2 times' "--match-head-commit given twice, the head both times -> BLOCK (only the count refuses)" "gh pr $MRG 318 --squash --match-head-commit $(sha_of 318) --match-head-commit $(sha_of 318)"

# ── 13. the codex effort floor (#521, LCX 1.8b) ──────────────────────────────
good_pr 320; comments 320 "$OWNER" OWNER "$(cx true 0 0 "$(sha_of 320)" PASS -)"
gate 2 320 'effort: <absent>' "a codex block with NO effort field (pre-1.8b) -> BLOCK"
good_pr 321; comments 321 "$OWNER" OWNER "$(cx true 0 0 "$(sha_of 321)" PASS medium)"
gate 2 321 'effort >= high' "effort: medium on a STANDARD route -> BLOCK"
good_pr 322; printf 'src/auth/session.ts\n' > "$FIX/diff-322"; comments 322 "$OWNER" OWNER "$(cx true 0 0 "$(sha_of 322)" PASS high)"
gate 2 322 'route AUTH/SECURITY.*effort >= xhigh' "effort: high on an AUTH/SECURITY diff -> BLOCK (the #521 case)"
good_pr 323; printf 'src/auth/session.ts\n' > "$FIX/diff-323"; comments 323 "$OWNER" OWNER "$(cx true 0 0 "$(sha_of 323)" PASS xhigh)"
gate 0 323 - "CONTROL: effort: xhigh on an AUTH/SECURITY diff merges"
good_pr 324; printf 'src/lib/payments/charge.ts\n' > "$FIX/diff-324"; comments 324 "$OWNER" OWNER "$(cx true 0 0 "$(sha_of 324)" PASS high)"
gate 2 324 'MONEY.*effort >= xhigh' "effort: high on a MONEY diff -> BLOCK"
good_pr 325; printf 'supabase/migrations/001_init.sql\n' > "$FIX/diff-325"; comments 325 "$OWNER" OWNER "$(cx true 0 0 "$(sha_of 325)" PASS high)"
gate 2 325 'SCHEMA/MIGRATION.*effort >= xhigh' "effort: high on a SCHEMA/MIGRATION diff -> BLOCK"
good_pr 326; printf 'src/auth/session.ts\n' > "$FIX/diff-326"; comments 326 "$OWNER" OWNER "$(cx true 0 0 "$(sha_of 326)" PASS max)"
gate 0 326 - "CONTROL: effort: max clears the xhigh floor"
good_pr 327; comments 327 "$OWNER" OWNER "$(cx true 0 0 "$(sha_of 327)" PASS bogus)"
gate 2 327 'effort: bogus' "an unrecognised effort value -> BLOCK (ranks below every floor)"
good_pr 328; comments 328 "$OWNER" OWNER "$(cx true 0 0 "$(sha_of 328)" PASS XHIGH)"
gate 0 328 - "CONTROL: effort is read case-insensitively (XHIGH on a standard route merges)"
good_pr 329; comments 329 "$OWNER" OWNER "$(cx true 0 0 "$(sha_of 329)" PASS high)"; fail files 329 1 "$RATE"
gate 2 329 'could not be derived.*effort >= xhigh' "the PR's files cannot be listed -> the high-risk floor applies -> effort: high BLOCKS"

# #709 (LCX 2.0p; ported from LMZ #859 /codex-review r4): bash 5.3 runs `${ cmd; }`
# and `${| cmd; }`, and a substitution nested in ${…} or $((…)) runs too. A merge
# written in any of those forms is still a merge: with `pr checks` failing, the
# gate must refuse each one exactly as it refuses the plain squash (the control).
# The lib's heredoc stripper drops an unquoted body (where bash runs those forms)
# and, misreading `<<<hi` as a heredoc, the lines after a here-string (which bash
# runs as commands); the gate puts both back into its scan.
good_pr 330; rm -f "$FIX/checks-330"; fail checks 330 1 'HTTP 502: Bad Gateway'
for _c in "gh pr $MRG 330 --squash" "x=\${ gh pr $MRG 330 --squash; }" "x=\${| gh pr $MRG 330 --squash; }" \
          "echo \"\${ gh pr $MRG 330 --squash; }\"" "echo \${x:-\$(gh pr $MRG 330 --squash)}" \
          "echo \$(( \$(gh pr $MRG 330 --squash | wc -l) ))" $'cat <<EOF\n${ gh pr '"$MRG"$' 330 --squash; }\nEOF' \
          $'cat <<EOF\n${| gh pr '"$MRG"$' 330 --squash; }\nEOF' $'cat <<EOF\n$(gh pr '"$MRG"$' 330 --squash)\nEOF' \
          $'cat <<EOF\n`gh pr '"$MRG"$' 330 --squash`\nEOF' $'cat <<<hi\ngh pr '"$MRG"$' 330 --squash' \
          $'cat <<<hi\ngh pr '"$MRG"$' 330 --squash\nhi'; do
  gatec 2 330 'HTTP 502|BLOCKED' "#709: a merge in a funsub or nested substitution is still gated: $_c" "$_c"
done
# #709 (LMZ #859 round 6): FAIL-CLOSED ON ANY
# MENTION in a heredoc or here-string body, superseding opener parsing. Round 5 split
# an opener with a backslash-newline (`$\` + newline + `(`), which bash joins. New
# cases, each allowed by the pre-rule gate (a quoted body fed to bash/sh was already
# refused by the consumer rule; it stays here as the case the conductor named):
for _c in $'cat <<EOF\n$\\\n(gh pr '"$MRG"$' 330 --squash)\nEOF' $'cat <<EOF\ng\\h pr '"$MRG"$' 330 --squash\nEOF' \
          $'cat <<EOF\n$\\\n{ gh pr '"$MRG"$' 330 --squash; }\nEOF' $'cat <<EOF\n$\\\n(g${x}h pr '"$MRG"$' 330 --squash)\nEOF' \
          $'cat <<EOF\n$\\\n(curl -X PUT https://api.github.com/repos/o/r/pulls/330/'"$MRG"$')\nEOF' \
          $'cat <<EOF\n$\\\n(gh api graphql -f query='"$MRG"$'PullRequest)\nEOF' $'cat <<EOF\n$\\\n(g$(true)h pr '"$MRG"$' 330)\nEOF' \
          "cat <<<'gh pr $MRG 330 --squash'" $'cat <<\'EOF\'\ngh pr '"$MRG"$' 330 --squash\nEOF' \
          $'bash <<\'EOF\'\ngh pr '"$MRG"$' 330 --squash\nEOF' $'sh <<"EOF"\ngh pr '"$MRG"$' 330 --squash\nEOF'; do
  gatec 2 330 'names a merge|BLOCKED' "#709 r6: a body that names a merge is refused: $_c" "$_c"
done
# Flipped by the rule (the earlier controls; now refused, the documented cost):
for _c in $'cat <<"EOF"\n${ gh pr '"$MRG"$' 330 --squash; }\nEOF' $'cat <<EOF\nrun gh pr '"$MRG"$' 330 --squash later\nEOF'; do
  gatec 2 330 'names a merge' "#709 r6 cost: a body that only mentions a merge: $_c" "$_c"
done
# Ordinary bodies that name no merge stay allowed (whole words only: github and
# merged are not gh and merge).
for _c in $'gh pr comment 330 --body-file - <<EOF\nbuilt $(date)\nEOF' $'cat <<\'EOF\'\nready to '"$MRG"$' after review\nEOF' \
          "cat <<<'hello'" $'gh issue create --body-file - <<EOF\nthe pr was '"$MRG"$'d by the github bot\nEOF'; do
  gatec 0 330 - "#709 r6 control: a body that names no merge: $_c" "$_c"
done
# #709 (LMZ #859 round 7; #710): every backslash-
# newline is JOINED before any parsing (bash joins it before it reads operators), so
# `case $CMD in *'<<'*)`, the tag parser and the lib strip all see `<<`. r6
# (cxr-71dffc7a93554634e557) split the operator: `cat <\` + newline + `<EOF`.
# New cases, allowed by the pre-join gate:
for _c in $'cat <\\\n<EOF\ndon\'t $(gh pr '"$MRG"$' 330 --squash)\nEOF' $'cat <<\\\n<\'gh pr '"$MRG"$' 330 --squash\'' \
          $'cat <\\\n<-EOF\n\tdon\'t $(gh pr '"$MRG"$' 330)\n\tEOF' $'cat <\\\n<EO\\\nF\ndon\'t $(gh pr '"$MRG"$' 330)\nEOF' \
          $'gh api -X PUT repos/o/r/pulls/330/mer\\\nge'; do
  gatec 2 330 'BLOCKED|names a merge|HTTP 502' "#709 r7: a split operator or word is joined first: $_c" "$_c"
done
# A split command name at top level, and a comment ending in a backslash (bash does
# not join a comment, so the merge runs on the next line: ambiguous, refused).
for _c in $'g\\\nh pr '"$MRG"$' 330 --squash' $'# note \\\ngh pr '"$MRG"$' 330 --squash'; do
  gatec 2 330 'BLOCKED|HTTP 502' "#709 r7: split name / comment continuation: $_c" "$_c"
done
# Ordinary multi-line commands with continuations stay allowed.
for _c in $'gh pr view 330 \\\n  --json title' $'ls -la \\\n  /tmp' $'gh pr comment 330 \\\n  --body-file notes.md'; do
  gatec 0 330 - "#709 r7 control: an ordinary backslash continuation: $_c" "$_c"
done

# ── 9. mode=queue: enqueue is a gated merge (#800 PR C) ────────────────────────
# A real repo whose origin/main carries .claude/merge-mode.conf (the conf is read
# from the DEFAULT branch, never the working tree). The fake gh answers the PR's
# base (base-<n>) and the count of merge_queue rules on it (rules-<branch>).
mkconf_repo() { # mkconf_repo <dir> <conf line>
  rm -rf "$1"; mkdir -p "$1"
  ( cd "$1" && git init -q -b main && mkdir -p .claude && printf '%s\n' "$2" > .claude/merge-mode.conf \
    && git add -A && git -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -qm conf \
    && git remote add origin https://github.com/o/r.git && git update-ref refs/remotes/origin/main HEAD ) >/dev/null 2>&1
}
_SAVED_PROJ=$CLAUDE_PROJECT_DIR
mkconf_repo "$TMP/qproj" 'mode=queue repo=o/r version=2'
mkconf_repo "$TMP/oproj" 'mode=off'
export CLAUDE_PROJECT_DIR="$TMP/qproj"; reset_state
qpr() { good_pr "$1"; printf 'main\n' > "$FIX/base-$1"; }
MH340="--match-head-commit $(sha_of 340)"
qpr 340; echo '1 1 pinned' > "$FIX/rules-main"; : > "$FIX/_argv.log"
gatec 0 340 'live merge queue' "QM1 mode=queue: enqueue (--auto --match-head-commit <head>) on a clean verdict and green CI is allowed" "gh pr $MRG 340 --auto $MH340"
# #800 PR F: an allowed enqueue posts the ENQUEUE-GATE marker LAST, naming the head
# every check judged and the base tip it judged against; the required merge_group
# check `Review verdict` merges only a head so marked (web-UI enqueues carry none).
_qb=$(git -C "$TMP/qproj" rev-parse refs/remotes/origin/main | tr -d '\r')
grep -qF "pr comment 340 --body <!-- ENQUEUE-GATE v1 pr=340 head=$(sha_of 340) base=$_qb -->" "$FIX/_argv.log" \
  && ok || bad "QM13 an allowed enqueue posts the ENQUEUE-GATE marker naming the head and the judged base" "$(grep -F 'pr comment' "$FIX/_argv.log")"
[ "$(grep -cF 'ENQUEUE-GATE' "$FIX/_argv.log")" = 1 ] && ok || bad "QM13b exactly one marker per allowed enqueue" "$(grep -F 'ENQUEUE-GATE' "$FIX/_argv.log")"
qpr 340; fail postc 340 1 'HTTP 403: Resource not accessible'
gatec 2 340 'ENQUEUE-GATE marker could not be posted' "QM13c a marker that cannot be posted refuses the enqueue (the queue would eject it anyway)" "gh pr $MRG 340 --auto $MH340"
rm -f "$FIX/fail-postc-340"
qpr 340; : > "$FIX/_argv.log"
gatec 2 340 'QUEUE_ONLY' "QM13d a refused direct merge posts no marker" "gh pr $MRG 340 --merge"
grep -qF 'ENQUEUE-GATE' "$FIX/_argv.log" && bad "QM13d a refused run must never leave a marker behind" "$(grep -F 'ENQUEUE-GATE' "$FIX/_argv.log")" || ok
qpr 340; echo none > "$FIX/rules-main"
gatec 2 340 'QUEUE_NOT_ENABLED' "QM2 mode=queue but no merge_queue rule on the base: --auto would be plain auto-merge, refused" "gh pr $MRG 340 --auto $MH340"
# The queue must serialise (adopted from the pilot's mq_mode): both group sizes 1.
qpr 340; echo '5 1 pinned' > "$FIX/rules-main"
gatec 2 340 'one PR at a time' "QM2b a queue that builds 5 PRs at once is refused" "gh pr $MRG 340 --auto $MH340"
qpr 340; echo '1 5 pinned' > "$FIX/rules-main"
gatec 2 340 'one PR at a time' "QM2c a queue that merges 5 PRs at once is refused" "gh pr $MRG 340 --auto $MH340"
# Required checks pinned to GitHub Actions (integration_id 15368; the pilot's codex
# pass): a check matched by NAME alone is satisfied by any token that can post a
# commit status under that name. The rules query reports the unpinned names (the
# query itself is proved on real ruleset JSON in the template suite's jq cases).
qpr 340; echo '1 1 unpinned:test' > "$FIX/rules-main"
gatec 2 340 'matched.*by NAME only|NAME only' "QM2d a required check with the WRONG or no integration_id is not ready: enqueue refused" "gh pr $MRG 340 --auto $MH340"
gatec 2 340 'integration_id 15368\): test' "QM2d' the refusal names the unpinned check" "gh pr $MRG 340 --auto $MH340"
qpr 340; echo '1 1 nochecks' > "$FIX/rules-main"
gatec 2 340 'requires no' "QM2e a queue with no required check at all is refused" "gh pr $MRG 340 --auto $MH340"
# QM2f: the gate's OWN rules query (lib-pr-slot.sh PRSLOT_MQ_JQ, which the gate
# passes to gh --jq), run by jq on real rules/branches JSON: the shim above answers
# canned text, so it cannot catch a query that misreads the API. Shapes from
# liquid-referrals' readback (2026-12-11).
_qq=$( . "$HOOKS_DIR/lib-pr-slot.sh" >/dev/null 2>&1; printf '%s' "${PRSLOT_MQ_JQ:-}")
grep -q -- '--jq "$PRSLOT_MQ_JQ"' "$GATE" && ok || bad "QM2f the gate no longer reads the rules with PRSLOT_MQ_JQ (update this case)"
if [ -z "$_qq" ]; then bad "QM2f lib-pr-slot.sh defines no PRSLOT_MQ_JQ"
else
  _mq='{"type":"merge_queue","parameters":{"merge_method":"SQUASH","max_entries_to_build":1,"min_entries_to_merge":1,"max_entries_to_merge":1,"grouping_strategy":"ALLGREEN"}}'
  _rs() { printf '{"type":"required_status_checks","parameters":{"strict_required_status_checks_policy":false,"required_status_checks":[%s]}}' "$1"; }
  qjq() { # qjq <want> <label> <rules json array>
    local got; got=$(printf '%s' "$3" | jq -r "$_qq" 2>&1)
    [ "$got" = "$1" ] && ok || bad "$2 (want '$1', got '$got')"
  }
  _rv='{"context":"Review verdict","integration_id":15368}'
  qjq '1 1 pinned' "QM2f a queue + checks pinned to 15368, Review verdict among them, is ready" "[{\"type\":\"deletion\"},$_mq,$(_rs "{\"context\":\"test\",\"integration_id\":15368},{\"context\":\"Gitleaks\",\"integration_id\":15368},$_rv")]"
  # 1.27 (#800 codex cxr-80f0242055606f4afb4a): every check pinned but no
  # `Review verdict` is NOT ready: a web-page enqueue would skip the gate.
  qjq '1 1 noverdict' "QM2f every check pinned but no Review verdict is not ready" "[$_mq,$(_rs '{"context":"test","integration_id":15368},{"context":"Gitleaks","integration_id":15368}')]"
  qjq '1 1 unpinned:Review verdict' "QM2f a Review verdict matched by NAME only is not ready (unpinned wins)" "[$_mq,$(_rs '{"context":"test","integration_id":15368},{"context":"Review verdict"}')]"
  qjq '1 1 pinned' "QM2f Review verdict in a second ruleset is read" "[$_mq,$(_rs '{"context":"test","integration_id":15368}'),$(_rs "$_rv")]"
  qjq '1 1 unpinned:test' "QM2f a matching NAME with the WRONG integration_id is not ready" "[$_mq,$(_rs '{"context":"test","integration_id":99999}')]"
  qjq '1 1 unpinned:test' "QM2f a matching NAME with NO integration_id is not ready" "[$_mq,$(_rs '{"context":"test"}')]"
  qjq '1 1 unpinned:Semgrep' "QM2f one unpinned check among pinned ones is named" "[$_mq,$(_rs '{"context":"test","integration_id":15368},{"context":"Semgrep"}')]"
  qjq '1 1 unpinned:test' "QM2f checks split across two rulesets are all read" "[$_mq,$(_rs '{"context":"Gitleaks","integration_id":15368}'),$(_rs '{"context":"test","integration_id":1}')]"
  qjq '1 1 nochecks' "QM2f a queue with no required_status_checks rule has nothing to wait for" "[$_mq]"
  qjq 'none' "QM2f no merge_queue rule is 'none'" '[{"type":"deletion"}]'
  qjq '5 1 pinned' "QM2f the group size is read from the merge_queue rule" "[{\"type\":\"merge_queue\",\"parameters\":{\"max_entries_to_build\":5,\"max_entries_to_merge\":1}},$(_rs "{\"context\":\"test\",\"integration_id\":15368},$_rv")]"
fi
qpr 340; echo '1 1 noverdict' > "$FIX/rules-main"
gatec 2 340 'require the .Review verdict. check' "QM2g a queue that does not require Review verdict: enqueue refused (QUEUE_NOT_ENABLED)" "gh pr $MRG 340 --auto $MH340"
qpr 340; echo '1 1 pinned' > "$FIX/rules-main"
gatec 2 340 'METHOD_FROM_RULESET' "QM3 a method flag with --auto in queue mode is refused" "gh pr $MRG 340 --auto --squash $MH340"
gatec 2 340 'METHOD_FROM_RULESET' "QM3b the short method flag too" "gh pr $MRG 340 --auto -m $MH340"
gatec 0 340 'live merge queue' "QM3c a method word as a flag VALUE (--body --squash) is not a method flag" "gh pr $MRG 340 --auto --body --squash $MH340"
gatec 2 340 'cannot enqueue' "QM4 --admin never enqueues" "gh pr $MRG 340 --auto --admin $MH340"
gatec 2 340 'not an enqueue' "QM5 --auto --disable-auto is not a pass" "gh pr $MRG 340 --auto --disable-auto $MH340"
gatec 2 340 'match-head-commit <head sha> is required' "QM5b --auto without --match-head-commit is refused" "gh pr $MRG 340 --auto"
gatec 2 340 'match-head-commit' "QM5c --match-head-commit naming another sha is refused" "gh pr $MRG 340 --auto --match-head-commit $OLD_SHA"
qpr 341; echo '1 1 pinned' > "$FIX/rules-main"; comments 341 "$OWNER" OWNER "$(cx true 0 0 "$OLD_SHA" PASS)"
gatec 2 341 'BLOCKED' "QM6 enqueue with a stale verdict is refused (the same checks as a direct merge)" "gh pr $MRG 341 --auto --match-head-commit $(sha_of 341)"
qpr 342; echo '1 1 pinned' > "$FIX/rules-main"; printf 'fail\tci\n' > "$FIX/checks-342"
gatec 2 342 'failing, pending, or cancelled' "QM7 enqueue with failing CI is refused" "gh pr $MRG 342 --auto --match-head-commit $(sha_of 342)"
qpr 340; fail rules main 1 "$RATE"
gatec 2 340 'could not read the rules' "QM8 a failed rules lookup refuses (fails closed)" "gh pr $MRG 340 --auto $MH340"
rm -f "$FIX/fail-rules-main"
qpr 340; echo '1 1 pinned' > "$FIX/rules-main"
gatec 2 340 'QUEUE_ONLY' "QM9 a direct merge in queue mode lands ahead of the queue: refused (no out-of-turn merges)" "gh pr $MRG 340 --merge"
gatec 2 340 'QUEUE_ONLY' "QM9b a direct --admin merge in queue mode is refused" "gh pr $MRG 340 --admin"
gatec 2 340 'QUEUE_ONLY' "QM9c the REST merge endpoint in queue mode is refused" "gh api -X PUT repos/o/r/pulls/340/$MRG"
gatec 0 340 - "QM9d CONTROL: turning auto-merge off is allowed in queue mode" "gh pr $MRG 340 --disable-auto"
# THE POST HALF: an --auto that GitHub only armed as auto-merge is turned off.
postq() { # postq <want> <mqe fixture> <ere> <label>
  qpr 340; echo '1 1 pinned' > "$FIX/rules-main"; printf '%s\n' "$2" > "$FIX/mqe-340"; : > "$FIX/_argv.log"
  local err got; err=$(payload "gh pr $MRG 340 --auto $MH340" | bash "$GATE" --post 2>&1 >/dev/null); got=$?
  if [ "$got" -eq "$1" ] && { [ "$3" = - ] || printf '%s' "$err" | grep -Eq -- "$3"; }; then ok; else bad "$4 — want exit $1 + /$3/, got $got" "$err"; fi
  reset_state
}
postq 2 auto 'NOT_ENQUEUED' "QM11 --post: an --auto that only armed auto-merge is reported NOT_ENQUEUED"
postq 2 auto 'Auto-merge was turned OFF' "QM11b --post turns auto-merge OFF"
grep -q -- "--disable-auto" "$FIX/_argv.log" && ok || bad "QM11c --post really called gh pr $MRG --disable-auto" "$(cat "$FIX/_argv.log")"
postq 0 queued - "QM12 --post: a real queue entry passes"
grep -q -- "--disable-auto" "$FIX/_argv.log" && bad "QM12b a queued PR must not have auto-merge turned off" || ok
# 1.27 (#800 codex cxr-80f0242055606f4afb4a, High): only queued, a closed state
# and none are known-safe. An answer the gate cannot read may hide an armed
# auto-merge, so it is turned off and reported, never a notice.
postq 0 none 'enqueue did not take' "QM12c --post: nothing queued and nothing armed is a notice, not a block"
grep -q -- "--disable-auto" "$FIX/_argv.log" && bad "QM12c2 nothing armed: auto-merge must not be touched" || ok
fail mqe 340 1 "$RATE"
postq 2 - 'ENQUEUE_UNCONFIRMED' "QM12d --post: a failed status read is ENQUEUE_UNCONFIRMED (fails closed)"
rm -f "$FIX/fail-mqe-340"
fail mqe 340 1 "$RATE"
postq 2 - 'Auto-merge was turned OFF' "QM12d2 --post: a failed status read turns auto-merge OFF"
grep -q -- "--disable-auto" "$FIX/_argv.log" && ok || bad "QM12d3 a failed status read really called gh pr $MRG --disable-auto" "$(cat "$FIX/_argv.log")"
rm -f "$FIX/fail-mqe-340"
postq 2 '' 'ENQUEUE_UNCONFIRMED' "QM12e --post: an EMPTY status answer is ENQUEUE_UNCONFIRMED"
postq 2 'weird' "gh answered 'weird'" "QM12f --post: an unexpected status is ENQUEUE_UNCONFIRMED and names the answer"
# 1.30 (#855, Referrals #364): GitHub lags the enqueue. A first read that says "auto"
# (or fails, or is empty) and a later one that says "queued" is a queued PR: no
# block, and auto-merge is NOT turned off on the stale read.
postseq() { # postseq <want> <answers, one per read> <ere> <label>
  qpr 340; echo '1 1 pinned' > "$FIX/rules-main"; printf '%b' "$2" > "$FIX/mqe-seq-340"; : > "$FIX/_argv.log"
  local err got; err=$(payload "gh pr $MRG 340 --auto $MH340" | bash "$GATE" --post 2>&1 >/dev/null); got=$?
  if [ "$got" -eq "$1" ] && { [ "$3" = - ] || printf '%s' "$err" | grep -Eq -- "$3"; }; then ok; else bad "$4 — want exit $1 + /$3/, got $got" "$err"; fi
  rm -f "$FIX/mqe-seq-340"; reset_state
}
postseq 0 'auto\nqueued\n' - "QM13 --post: a stale first read (auto) then queued is a queued PR"
grep -q -- "--disable-auto" "$FIX/_argv.log" && bad "QM13b a PR queued on the re-read must not have auto-merge turned off" || ok
postseq 0 '\n\nqueued\n' - "QM13c --post: empty reads then queued is a queued PR"
postseq 0 'none\nMERGED\n' - "QM13d --post: a PR that merged while the gate re-read is fine"
postseq 2 'auto\nauto\nauto\nauto\n' 'NOT_ENQUEUED' "QM13e --post: auto on EVERY read is still NOT_ENQUEUED"
grep -q -- "--disable-auto" "$FIX/_argv.log" && ok || bad "QM13f auto on every read still turns auto-merge off"
postseq 2 'auto\nauto\nauto\nweird\n' "gh answered 'weird'" "QM13g --post: the LAST read decides (weird after autos is ENQUEUE_UNCONFIRMED)"
# The re-read schedule: with no retries (an empty knob) the first read decides,
# so a lagging "auto" turns auto-merge off (the safe direction, never a pass).
ADMIN_GATE_ENQUEUE_RETRY_SECS='' postseq 2 'auto\nqueued\n' 'NOT_ENQUEUED' "QM13h --post: no retries means one read, which fails safe"
ADMIN_GATE_ENQUEUE_RETRY_SECS='x' postseq 2 'auto\nqueued\n' 'NOT_ENQUEUED' "QM13i --post: a malformed knob means no retries, never a pass"
grep -q 'ADMIN_GATE_ENQUEUE_RETRY_SECS-1 2 4 8' "$GATE" && ok || bad "QM13j the default re-read schedule is 1 2 4 8 seconds"
# The knob can only SHORTEN the wait (codex cxr-a2901affa48891b527fe): more than four
# re-reads, or more than 15 s in all, is malformed, so the first read decides.
ADMIN_GATE_ENQUEUE_RETRY_SECS='0 0 0 0 0' postseq 2 'auto\nqueued\n' 'NOT_ENQUEUED' "QM13k --post: five re-reads is over the cap: one read, which fails safe"
ADMIN_GATE_ENQUEUE_RETRY_SECS='16' postseq 2 'auto\nqueued\n' 'NOT_ENQUEUED' "QM13l --post: a 16 s wait is over the 15 s cap: one read, which fails safe"
ADMIN_GATE_ENQUEUE_RETRY_SECS='3600' postseq 2 'auto\nqueued\n' 'NOT_ENQUEUED' "QM13m --post: an hour's wait is refused, never held"
ADMIN_GATE_ENQUEUE_RETRY_SECS='0 0 0 0' postseq 0 'auto\nauto\nauto\nauto\nqueued\n' - "QM13n CONTROL: four re-reads (the cap) are allowed"
# 1.31 (#849): A FAILED ENQUEUE VOIDS ITS MARKER. Every outcome but queued / MERGED /
# CLOSED posts an ENQUEUE-GATE-VOID naming the enqueued head, which review-verdict.sh
# 1.2 reads as cancelling the marker the PreToolUse half posted.
VOID340="pr comment 340 --body <!-- ENQUEUE-GATE-VOID v1 pr=340 head=$(sha_of 340) -->"
postq 0 none 'ENQUEUE-GATE-VOID posted' "QM15 --post: an enqueue that did not take (none) voids its marker"
grep -qF -- "$VOID340" "$FIX/_argv.log" && ok || bad "QM15b the VOID names the PR and the enqueued head" "$(cat "$FIX/_argv.log")"
postq 2 auto 'NOT_ENQUEUED' "QM15c --post: NOT_ENQUEUED still blocks"
grep -qF -- "$VOID340" "$FIX/_argv.log" && ok || bad "QM15d NOT_ENQUEUED voids the marker too" "$(cat "$FIX/_argv.log")"
postq 2 weird 'ENQUEUE_UNCONFIRMED' "QM15e --post: ENQUEUE_UNCONFIRMED still blocks"
grep -qF -- "$VOID340" "$FIX/_argv.log" && ok || bad "QM15f ENQUEUE_UNCONFIRMED voids the marker too" "$(cat "$FIX/_argv.log")"
postq 0 CLOSED 'is CLOSED: its ENQUEUE-GATE marker is voided' "QM15j --post: a PR CLOSED around the enqueue voids its marker (a reopen cannot reuse it)"
grep -qF -- "$VOID340" "$FIX/_argv.log" && ok || bad "QM15k CLOSED posts the VOID for the enqueued head" "$(cat "$FIX/_argv.log")"
postq 0 queued - "QM15g CONTROL: a queued PR's marker stands"
grep -qF 'ENQUEUE-GATE-VOID' "$FIX/_argv.log" && bad "QM15h a queued PR gets no VOID" "$(cat "$FIX/_argv.log")" || ok
# (inline, not postq: postq's good_pr clears every fixture of PR 340, the failure too)
qpr 340; echo '1 1 pinned' > "$FIX/rules-main"; printf 'none\n' > "$FIX/mqe-340"; : > "$FIX/_argv.log"
fail postc 340 1 "$RATE"
_qerr=$(payload "gh pr $MRG 340 --auto $MH340" | bash "$GATE" --post 2>&1 >/dev/null); _qrc=$?
[ "$_qrc" = 2 ] && printf '%s' "$_qerr" | grep -q 'could NOT be posted' && printf '%s' "$_qerr" | grep -qF "gh pr comment 340 --body '<!-- ENQUEUE-GATE-VOID v1 pr=340 head=$(sha_of 340) -->'" \
  && ok || bad "QM15i --post: a VOID that cannot be posted is said loudly (exit 2), with the command to post it — got $_qrc" "$_qerr"
rm -f "$FIX/fail-postc-340"; reset_state
# ...and for a PR CLOSED around the enqueue, the same (QM15l).
qpr 340; echo '1 1 pinned' > "$FIX/rules-main"; printf 'CLOSED\n' > "$FIX/mqe-340"; : > "$FIX/_argv.log"
fail postc 340 1 "$RATE"
_qerr=$(payload "gh pr $MRG 340 --auto $MH340" | bash "$GATE" --post 2>&1 >/dev/null); _qrc=$?
[ "$_qrc" = 2 ] && printf '%s' "$_qerr" | grep -q 'could NOT be posted' && ok \
  || bad "QM15l --post: a CLOSED PR whose VOID cannot be posted is said loudly (exit 2) — got $_qrc" "$_qerr"
rm -f "$FIX/fail-postc-340"; reset_state
# 1.34 (#859; Referrals #366/#367/#386/#391/#392): THE QUEUE STATE IS GITHUB'S
# GRAPHQL ANSWER, run through the gate's own filter. The old read, `gh pr view
# --json state,mergeQueueEntry,…`, answers here as gh 2.103.3 does ("Unknown JSON
# field"), so a gate that still used it would read every real enqueue as nothing.
postj() { # postj <want> <graphql response JSON> <ere> <label>
  qpr 340; echo '1 1 pinned' > "$FIX/rules-main"; printf '%s\n' "$2" > "$FIX/mqj-340"; : > "$FIX/_argv.log"
  local err got; err=$(payload "gh pr $MRG 340 --auto $MH340" | bash "$GATE" --post 2>&1 >/dev/null); got=$?
  if [ "$got" -eq "$1" ] && { [ "$3" = - ] || printf '%s' "$err" | grep -Eq -- "$3"; }; then ok; else bad "$4 — want exit $1 + /$3/, got $got" "$err"; fi
  reset_state
}
mqj() { printf '{"data":{"resource":{"state":"%s","isInMergeQueue":%s,"mergeQueueEntry":%s,"autoMergeRequest":%s}}}' "$@"; }
postj 0 "$(mqj OPEN true '{"state":"QUEUED"}' '{"enabledAt":"2026-12-18T10:00:00Z"}')" - "QM20 (#859) --post: a real GraphQL queue entry (isInMergeQueue, QUEUED) passes"
grep -q -- "--disable-auto" "$FIX/_argv.log" && bad "QM20b (#859) a PR GitHub HAS queued must not have auto-merge turned off" "$(cat "$FIX/_argv.log")" || ok
grep -qF 'ENQUEUE-GATE-VOID' "$FIX/_argv.log" && bad "QM20c (#859) a PR GitHub HAS queued gets no VOID" "$(cat "$FIX/_argv.log")" || ok
grep -q -- '--json [^ ]*mergeQueueEntry' "$FIX/_argv.log" && bad "QM20d (#859) the gate still asks gh pr view for --json mergeQueueEntry" "$(cat "$FIX/_argv.log")" || ok
grep -q 'api graphql' "$FIX/_argv.log" && grep -qF 'u=https://github.com/o/r/pull/340' "$FIX/_argv.log" && ok || bad "QM20e (#859) the state is read through GraphQL for the PR's own URL" "$(cat "$FIX/_argv.log")"
postj 0 "$(mqj OPEN false '{"state":"AWAITING_CHECKS"}' null)" - "QM20f (#859) an entry with isInMergeQueue false still reads as queued (either says so)"
postj 0 "$(mqj OPEN true null '{"enabledAt":"2026-12-18T10:00:00Z"}')" - "QM20o (#859) isInMergeQueue true with no entry object yet reads as queued"
grep -q -- "--disable-auto" "$FIX/_argv.log" && bad "QM20p (#859) isInMergeQueue true must not turn auto-merge off" "$(cat "$FIX/_argv.log")" || ok
postj 2 "$(mqj OPEN false null '{"enabledAt":"2026-12-18T10:00:00Z"}')" 'NOT_ENQUEUED' "QM20g (#859) auto-merge armed and NOT queued is still NOT_ENQUEUED"
grep -q -- "--disable-auto" "$FIX/_argv.log" && grep -qF 'ENQUEUE-GATE-VOID' "$FIX/_argv.log" && ok || bad "QM20h (#859) ...and still turns auto-merge off and voids the marker" "$(cat "$FIX/_argv.log")"
postj 0 "$(mqj OPEN false null null)" 'enqueue did not take' "QM20i (#859) nothing queued and nothing armed is the notice"
postj 0 "$(mqj MERGED false null null)" - "QM20j (#859) MERGED at the enqueued head is fine"
# A REAL UNCONFIRMED ENQUEUE STILL VOIDS (the brief's mutant line): every shape the
# filter cannot vouch for is ENQUEUE_UNCONFIRMED, turns auto-merge off and voids.
for _c in 'no isInMergeQueue key|{"data":{"resource":{"state":"OPEN","mergeQueueEntry":null,"autoMergeRequest":null}}}' \
          'isInMergeQueue null|{"data":{"resource":{"state":"OPEN","isInMergeQueue":null,"mergeQueueEntry":null,"autoMergeRequest":null}}}' \
          'no autoMergeRequest key|{"data":{"resource":{"state":"OPEN","isInMergeQueue":false,"mergeQueueEntry":null}}}' \
          'resource null (not a PR)|{"data":{"resource":null}}' \
          'errors only|{"errors":[{"message":"Something went wrong"}]}' \
          'resource is an Issue (no PR fields)|{"data":{"resource":{}}}'; do
  postj 2 "${_c#*|}" 'ENQUEUE_UNCONFIRMED' "QM20k (#859) ${_c%%|*}: ENQUEUE_UNCONFIRMED (fails closed)"
  grep -q -- "--disable-auto" "$FIX/_argv.log" && grep -qF "$VOID340" "$FIX/_argv.log" && ok || bad "QM20l (#859) ${_c%%|*}: auto-merge off and the marker voided" "$(cat "$FIX/_argv.log")"
done
# The PR's URL is the key: one gh cannot read, or one of another shape, is unconfirmed.
qpr 340; echo '1 1 pinned' > "$FIX/rules-main"; mqj OPEN true '{"state":"QUEUED"}' null > "$FIX/mqj-340"; fail url 340 1 "$RATE"; : > "$FIX/_argv.log"
_qerr=$(payload "gh pr $MRG 340 --auto $MH340" | bash "$GATE" --post 2>&1 >/dev/null); _qrc=$?
[ "$_qrc" = 2 ] && printf '%s' "$_qerr" | grep -q ENQUEUE_UNCONFIRMED && grep -qF "$VOID340" "$FIX/_argv.log" && ! grep -q 'api graphql' "$FIX/_argv.log" \
  && ok || bad "QM20m (#859) a URL gh cannot read is ENQUEUE_UNCONFIRMED and voids; no state is read for a PR it cannot name — got $_qrc" "$_qerr"
reset_state
qpr 340; echo '1 1 pinned' > "$FIX/rules-main"; mqj OPEN true '{"state":"QUEUED"}' null > "$FIX/mqj-340"; printf 'https://github.com/o/r/issues/340\n' > "$FIX/url-340"; : > "$FIX/_argv.log"
_qerr=$(payload "gh pr $MRG 340 --auto $MH340" | bash "$GATE" --post 2>&1 >/dev/null); _qrc=$?
[ "$_qrc" = 2 ] && printf '%s' "$_qerr" | grep -q ENQUEUE_UNCONFIRMED && ok || bad "QM20n (#859) a URL that is not a pull request's is ENQUEUE_UNCONFIRMED — got $_qrc" "$_qerr"
reset_state
# 1.31 (#849 item 1): WHICH HEAD MERGED. MERGED is accepted only for the head the
# enqueue named; another head, or none gh can name, is reported loudly.
postmerged() { # postmerged <want> <head gh reports> <ere> <label>
  qpr 340; echo '1 1 pinned' > "$FIX/rules-main"; printf 'MERGED\n' > "$FIX/mqe-340"; : > "$FIX/_argv.log"
  local err got; printf '%s\n' "$2" > "$FIX/sha-340"
  err=$(payload "gh pr $MRG 340 --auto $MH340" | bash "$GATE" --post 2>&1 >/dev/null); got=$?
  if [ "$got" -eq "$1" ] && { [ "$3" = - ] || printf '%s' "$err" | grep -Eq -- "$3"; }; then ok; else bad "$4 — want exit $1 + /$3/, got $got" "$err"; fi
  printf '%s\n' "$(sha_of 340)" > "$FIX/sha-340"; reset_state
}
postmerged 0 "$(sha_of 340)" - "QM16 CONTROL: --post: MERGED at the enqueued head is fine"
postmerged 2 "$(sha_of 349)" 'MERGED HEAD MISMATCH' "QM16b --post: MERGED at ANOTHER head is reported loudly"
postmerged 2 '' 'MERGED HEAD MISMATCH' "QM16d --post: a MERGED PR whose head gh cannot name is reported loudly"
grep -qF 'ENQUEUE-GATE-VOID' "$FIX/_argv.log" && bad "QM16e a merged PR gets no VOID" || ok
# A conf that exists but cannot be read is not mode=off (#800 codex): the merge
# mode is unknown, so no merge passes; turning auto-merge off still does.
mkconf_repo "$TMP/bproj" 'mode=queue version=2'
export CLAUDE_PROJECT_DIR="$TMP/bproj"; reset_state
qpr 340; echo '1 1 pinned' > "$FIX/rules-main"
gatec 2 340 'CONF_BAD' "QM14 a malformed conf (mode=queue, no repo=) refuses a direct merge" "gh pr $MRG 340 --squash"
gatec 2 340 'CONF_BAD' "QM14b … and an enqueue" "gh pr $MRG 340 --auto $MH340"
gatec 2 340 'CONF_BAD' "QM14c … and the REST merge endpoint" "gh api -X PUT repos/o/r/pulls/340/$MRG"
gatec 0 340 - "QM14d CONTROL: --disable-auto still passes under a malformed conf" "gh pr $MRG 340 --disable-auto"
mkconf_repo "$TMP/bproj" 'mode=queue repo=other/repo version=2'
gatec 2 340 'names repo=other/repo' "QM14e a conf naming another repo is CONF_BAD, and says why" "gh pr $MRG 340 --squash"
export CLAUDE_PROJECT_DIR="$TMP/qproj"; reset_state

# ── 14. #890: the queue rule when lib-pr-slot.sh does not load ─────────────────
# A lib that did not load is not mode=off. Each case runs the gate from a WHOLE
# copy of the hooks under test (a partial copy loses lib-hook-input.sh and takes
# the degraded path), with only lib-pr-slot.sh changed.
_GATE_SAVED=$GATE
libcopy() { # libcopy <dir> -> $GATE in a whole hooks copy without lib-pr-slot.sh
  rm -rf "$1"; mkdir -p "$1"; cp -r "$HOOKS_DIR/." "$1/"; rm -f "$1/lib-pr-slot.sh"; GATE="$1/admin-merge-gate.sh"
}
mkfile_repo() { # mkfile_repo <dir> <path or -> <content> — origin/main holds <path> (- = no conf)
  rm -rf "$1"; mkdir -p "$1/.claude"
  ( cd "$1" && git init -q -b main && { [ "$2" = - ] && echo x > README || printf '%s\n' "$3" > "$2"; } \
    && git add -A && git -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -qm init \
    && git remote add origin https://github.com/o/r.git && git update-ref refs/remotes/origin/main HEAD ) >/dev/null 2>&1
}
mkfile_repo "$TMP/nproj" - ''
mkfile_repo "$TMP/lproj" .claude/pr-slot.conf 'mode=shared repo=o/r issue=7'
libcopy "$TMP/h-nolib"
export CLAUDE_PROJECT_DIR="$TMP/qproj"; reset_state; qpr 340; echo '1 1 pinned' > "$FIX/rules-main"
gatec 2 340 'CONF_BAD.*lib-pr-slot.sh did not load' "QM17 mode=queue + lib-pr-slot.sh MISSING: a direct merge is refused (#890)" "gh pr $MRG 340 --squash"
gatec 2 340 'CONF_BAD' "QM17b mode=queue + lib missing: an enqueue is refused" "gh pr $MRG 340 --auto $MH340"
gatec 2 340 'CONF_BAD' "QM17c mode=queue + lib missing: the REST merge endpoint is refused" "gh api -X PUT repos/o/r/pulls/340/$MRG"
gatec 0 340 - "QM17d CONTROL: --disable-auto still passes with the lib missing" "gh pr $MRG 340 --disable-auto"
export CLAUDE_PROJECT_DIR="$TMP/lproj"; reset_state; qpr 340
gatec 2 340 'CONF_BAD.*pr-slot.conf' "QM17e a legacy pr-slot.conf + lib missing: a direct merge is refused" "gh pr $MRG 340 --squash"
export CLAUDE_PROJECT_DIR="$TMP/nproj"; reset_state; qpr 340
gatec 0 340 - "QM17f CONTROL: no conf anywhere + lib missing is mode=off, and a direct merge passes" "gh pr $MRG 340 --squash"
# Unparseable: the first line does not parse, so nothing in the lib is defined.
{ printf 'if then fi (\n'; cat "$HOOKS_DIR/lib-pr-slot.sh"; } > "$TMP/h-nolib/lib-pr-slot.sh"
bash -n "$TMP/h-nolib/lib-pr-slot.sh" 2>/dev/null && bad "QM18 fixture: the broken lib parses"
export CLAUDE_PROJECT_DIR="$TMP/qproj"; reset_state; qpr 340
gatec 2 340 'CONF_BAD.*lib-pr-slot.sh did not load' "QM18 mode=queue + an UNPARSEABLE lib-pr-slot.sh: a direct merge is refused" "gh pr $MRG 340 --squash"
# Too old: a lib that loads but predates merge-mode.conf (no PRSLOT_MERGE_MODE).
printf 'prslot_conf() { PRSLOT_MODE=missing; PRSLOT_CONF_ERR=""; PRSLOT_CONF_FILE=""; }\n' > "$TMP/h-nolib/lib-pr-slot.sh"
gatec 2 340 'CONF_BAD.*older than 1.3' "QM19 mode=queue + a lib too old to read merge-mode.conf: a direct merge is refused" "gh pr $MRG 340 --squash"
export PRSLOT_MERGE_MODE=off
gatec 2 340 'CONF_BAD' "QM19b … and an INHERITED PRSLOT_MERGE_MODE=off does not stand in for the lib" "gh pr $MRG 340 --squash"
unset PRSLOT_MERGE_MODE
GATE=$_GATE_SAVED
gatec 2 340 'QUEUE_ONLY' "QM19c CONTROL: the real lib still reads mode=queue (QUEUE_ONLY, not CONF_BAD)" "gh pr $MRG 340 --squash"
export CLAUDE_PROJECT_DIR="$TMP/qproj"; reset_state
# ── 1.34 (#871; Referrals, MQ-1): THE FREEZE AFTER uat=red IS ENFORCED AT THE ENQUEUE ──
# The conf names the live-claim ledger (issue=722). The ledger replays through
# lib-pr-slot.sh; frozen refuses unless the title starts with [fix]; a ledger that
# cannot be read refuses. A [fix] pass is said and recorded (FZ2, FZ2c); the match
# is exact (FZ2b, FZ2e); no issue= is said to be no freeze (FZ10c).
mkconf_repo "$TMP/fzproj" 'mode=queue repo=o/r version=2 issue=722'
export CLAUDE_PROJECT_DIR="$TMP/fzproj"; reset_state
fzled() { # fzled <line>… — the ledger: PROTOCOL 1, then these lines, by a MEMBER, a minute apart
  local i=0 l; printf '[]' > "$FIX/ledger-722.json"
  for l in 'PROTOCOL 1' "$@"; do
    i=$((i + 1))
    "$JQ" --arg t "$("$JQ" -nr --argjson s "$((1765000000 + i * 60))" '$s | todate')" --arg b "$l" \
      '. + [{id: (length + 1), user: {login: "charles"}, author_association: "MEMBER", created_at: $t, updated_at: $t, body: $b}]' \
      "$FIX/ledger-722.json" > "$FIX/ledger-722.n" && mv "$FIX/ledger-722.n" "$FIX/ledger-722.json"
  done
}
FZ_RED=('CLAIM live:db-migrate by C (Charles)' 'RELEASE live:db-migrate uat=red (Charles)')
qpr 340; echo '1 1 pinned' > "$FIX/rules-main"; fzled "${FZ_RED[@]}"; : > "$FIX/_argv.log"
gatec 2 340 'BLOCKED \[FROZEN\]' "FZ1 (#871) frozen after uat=red: an enqueue whose title is not [fix] is refused" "gh pr $MRG 340 --auto $MH340"
grep -qF 'ENQUEUE-GATE v1' "$FIX/_argv.log" && bad "FZ1b (#871) a refused enqueue posts no ENQUEUE-GATE marker" "$(cat "$FIX/_argv.log")" || ok
qpr 340; echo '1 1 pinned' > "$FIX/rules-main"; fzled "${FZ_RED[@]}"; printf '[fix] revert the bad migration\n' > "$FIX/title-340"; : > "$FIX/_argv.log"
# The conductor's condition 2: the pass is SAID (a self-assertion, humans check) and
# RECORDED in the ENQUEUE-GATE comment, after the marker line, which is unchanged.
gatec 0 340 'FROZEN \(uat=red on ledger #722\): enqueue of PR 340 allowed as \[fix\] .* a SELF-ASSERTION, humans check' "FZ2 (#871) frozen + a [fix] title: the enqueue is allowed, and the gate says it is a self-assertion" "gh pr $MRG 340 --auto $MH340"
grep -qF "<!-- ENQUEUE-GATE-FIX v1 pr=340 head=$(sha_of 340) ledger=722 -->" "$FIX/_argv.log" && grep -q 'FROZEN queue (uat=red on ledger #722) as `\[fix\]`.*self-assertion' "$FIX/_argv.log" \
  && ok || bad "FZ2c (#871) the [fix] pass is recorded in the ENQUEUE-GATE comment, naming the head and the ledger" "$(cat "$FIX/_argv.log")"
grep -qE "^pr comment 340 --body <!-- ENQUEUE-GATE v1 pr=340 head=$(sha_of 340) base=[0-9a-f]{40} -->\$" "$FIX/_argv.log" \
  && ok || bad "FZ2d (#871) the marker line itself is unchanged by the record (review-verdict.sh reads it)" "$(cat "$FIX/_argv.log")"
qpr 340; echo '1 1 pinned' > "$FIX/rules-main"; fzled "${FZ_RED[@]}"; printf 'fix: the bad migration [fix]\n' > "$FIX/title-340"
gatec 2 340 'BLOCKED \[FROZEN\]' "FZ2b (#871) [fix] counts only as the title's PREFIX" "gh pr $MRG 340 --auto $MH340"
# Condition 3: the match is EXACT. Neither another case nor a leading space counts.
for _t in '[FIX] revert the bad migration' '[Fix] revert the bad migration' ' [fix] revert the bad migration'; do
  qpr 340; echo '1 1 pinned' > "$FIX/rules-main"; fzled "${FZ_RED[@]}"; printf '%s\n' "$_t" > "$FIX/title-340"; : > "$FIX/_argv.log"
  gatec 2 340 'BLOCKED \[FROZEN\]' "FZ2e (#871) the title '$_t' is not [fix]: no case-folded or padded match" "gh pr $MRG 340 --auto $MH340"
  grep -qF 'ENQUEUE-GATE' "$FIX/_argv.log" && bad "FZ2f (#871) a refused '$_t' posts no marker and no [fix] record" "$(cat "$FIX/_argv.log")" || ok
done
qpr 340; echo '1 1 pinned' > "$FIX/rules-main"; fzled "${FZ_RED[@]}" 'CLAIM live:db-fix fix by C (Charles)' 'RELEASE live:db-fix uat=green (Charles)'
gatec 0 340 'live merge queue' "FZ3 (#871) a uat=green release after the red one unfreezes: an ordinary enqueue passes" "gh pr $MRG 340 --auto $MH340"
qpr 340; echo '1 1 pinned' > "$FIX/rules-main"; fzled "${FZ_RED[@]}" 'OVERRIDE unfreeze reverted by hand (Charles)'
gatec 0 340 'live merge queue' "FZ4 (#871) the human's OVERRIDE unfreeze unfreezes" "gh pr $MRG 340 --auto $MH340"
qpr 340; echo '1 1 pinned' > "$FIX/rules-main"; fzled; : > "$FIX/_argv.log"
gatec 0 340 'live merge queue' "FZ5 (#871) CONTROL: a ledger with no red release is not frozen" "gh pr $MRG 340 --auto $MH340"
grep -q 'issues/722/comments' "$FIX/_argv.log" && ok || bad "FZ5b (#871) the enqueue really read the ledger" "$(cat "$FIX/_argv.log")"
grep -qF 'ENQUEUE-GATE v1' "$FIX/_argv.log" && ! grep -qF 'ENQUEUE-GATE-FIX' "$FIX/_argv.log" && ok || bad "FZ5c (#871) an enqueue through an UNFROZEN queue carries no [fix] record" "$(cat "$FIX/_argv.log")"
# ...not even when its title is [fix]: the record is for a pass through a FROZEN queue.
qpr 340; echo '1 1 pinned' > "$FIX/rules-main"; fzled; printf '[fix] an ordinary fix\n' > "$FIX/title-340"; : > "$FIX/_argv.log"
_qerr=$(payload "gh pr $MRG 340 --auto $MH340" | bash "$GATE" 2>&1 >/dev/null); _qrc=$?; reset_state
[ "$_qrc" = 0 ] && grep -qF 'ENQUEUE-GATE v1' "$FIX/_argv.log" && ! grep -qF 'ENQUEUE-GATE-FIX' "$FIX/_argv.log" && ! printf '%s' "$_qerr" | grep -q 'SELF-ASSERTION' \
  && ok || bad "FZ5d (#871) a [fix] title on an UNFROZEN queue is an ordinary enqueue: no record, no self-assertion line — got $_qrc" "$_qerr"
# With issue= configured the gate does NOT say "no freeze is enforced".
printf '%s' "$_qerr" | grep -q 'NO FREEZE' && bad "FZ5e (#871) with issue= configured the no-ledger notice must not print" "$_qerr" || ok
qpr 340; echo '1 1 pinned' > "$FIX/rules-main"; fzled; fail ledger 722 1 "$RATE"
gatec 2 340 'FREEZE_UNREADABLE' "FZ6 (#871) a ledger gh cannot read refuses the enqueue (fails closed)" "gh pr $MRG 340 --auto $MH340"
rm -f "$FIX/fail-ledger-722"
qpr 340; echo '1 1 pinned' > "$FIX/rules-main"; printf '[{"id":"x","user":{"login":"charles"},"author_association":"MEMBER","created_at":"2026-12-01T00:00:00Z","updated_at":"2026-12-01T00:00:00Z","body":"PROTOCOL 1"}]' > "$FIX/ledger-722.json"
gatec 2 340 'FREEZE_UNREADABLE' "FZ7 (#871) a malformed ledger page refuses the enqueue" "gh pr $MRG 340 --auto $MH340"
qpr 340; echo '1 1 pinned' > "$FIX/rules-main"; fzled "${FZ_RED[@]}"; fail title 340 1 "$RATE"
gatec 2 340 'whether it is a \[fix\]' "FZ8 (#871) frozen and the title cannot be read: refused" "gh pr $MRG 340 --auto $MH340"
rm -f "$FIX/fail-title-340"
# A frozen ledger's red release by a NON-collaborator never counts (the replay's
# own rule), so it cannot be used to freeze, or thaw, a queue.
qpr 340; echo '1 1 pinned' > "$FIX/rules-main"; fzled 'CLAIM live:db by C (Charles)'
"$JQ" '. + [{id: 99, user: {login: "rando"}, author_association: "NONE", created_at: "2026-12-10T00:00:00Z", updated_at: "2026-12-10T00:00:00Z", body: "RELEASE live:db uat=red (Rando)"}]' "$FIX/ledger-722.json" > "$FIX/ledger-722.n" && mv "$FIX/ledger-722.n" "$FIX/ledger-722.json"
gatec 0 340 'live merge queue' "FZ9 (#871) CONTROL: a stranger's uat=red line does not freeze the queue" "gh pr $MRG 340 --auto $MH340"
# No issue= in the conf: no ledger to read, so the queue is never frozen by the gate.
export CLAUDE_PROJECT_DIR="$TMP/qproj"; reset_state; qpr 340; echo '1 1 pinned' > "$FIX/rules-main"; : > "$FIX/_argv.log"
gatec 0 340 'live merge queue' "FZ10 (#871) CONTROL: no issue= in the conf, no ledger read" "gh pr $MRG 340 --auto $MH340"
grep -q 'issues/.*/comments' "$FIX/_argv.log" && bad "FZ10b (#871) with no issue= the gate read some ledger anyway" "$(cat "$FIX/_argv.log")" || ok
# The conductor's condition 1: no issue= is no freeze, and the gate SAYS so.
qpr 340; echo '1 1 pinned' > "$FIX/rules-main"
gatec 0 340 'mode=queue: \.claude/merge-mode\.conf names no issue=, so there is no live-claim ledger and NO FREEZE after a uat=red release is enforced' "FZ10c (#871) no issue= in the conf: the gate says no freeze is enforced" "gh pr $MRG 340 --auto $MH340"
# ── #908 (P1; Liquid Manzana fork patch F14): NO UNEXCLUDED <rev>:<path> GIT ARGUMENT ──
# Git Bash may rewrite an argument shaped a:b/c as a Windows path list. The #890
# fallback read the committed conf that way; the read failed, the conf read as
# absent, and a queue project fell to mode=off. Which shapes MSYS rewrites is its
# own heuristic (on Git for Windows 2.55 a bare sha survives and refs/a/b:c/d does
# not), so this is a PIN, not a behaviour case: in the gate and every lib it
# sources, each git `<rev>:<path>` argument has its own MSYS2_ARG_CONV_EXCL on the
# same line.
msys_pin() { # msys_pin <file>… -> one "file:line: text" per offending line
  awk '
    /^[[:space:]]*#/ { next }
    /git / {
      l = $0
      gsub(/\$\{[A-Za-z_][A-Za-z_0-9]*:[-+=?][^}]*\}/, "$V", l)   # ${X:-default} is not a <rev>:<path>
      n = gsub(/"(\$\{?[A-Za-z_][A-Za-z_0-9]*\}?|HEAD|FETCH_HEAD|refs\/[^":[:space:]]*|origin\/[^":[:space:]]*)(\^[^":[:space:]]*)?:[^"[:space:]]+"/, "", l)
      m = gsub(/MSYS2_ARG_CONV_EXCL=/, "", l)
      if (n > m) printf "%s:%d: %s\n", FILENAME, FNR, $0
    }' "$@"
}
# The detector itself: it sees each shape the gate has used, and counts per read.
printf '%s\n' '  git -C "$PROJ" cat-file -e "$_s:$_cf" 2>/dev/null' > "$TMP/pin-a"
printf '%s\n' '  x=$(git -C "$d" show "${base}:$F") && y=$(MSYS2_ARG_CONV_EXCL="$m:" git -C "$d" rev-parse "${m}^2:CHANGELOG.md")' > "$TMP/pin-b"
printf '%s\n' '  git -C "$P" show "HEAD:.claude/x" ; git show "refs/remotes/origin/main:.claude/y"; git show "origin/main:a/b"' > "$TMP/pin-c"
printf '%s\n' '  MSYS2_ARG_CONV_EXCL="$_s:" git -C "$PROJ" cat-file -e "$_s:$_cf" 2>/dev/null' \
  '  # git show "$a:$b" in a comment' '  git -C "$P" cat-file -e "$oid^{commit}"' '  echo "the queue on $o/$r:$b" # git says' \
  '  mb=$(git -C "$PROJ" rev-parse -q --verify "refs/remotes/origin/${GATE_MQ_BASE:-}^{commit}" 2>/dev/null)' > "$TMP/pin-ok"
[ "$(msys_pin "$TMP/pin-a" | grep -c .)" = 1 ] && [ "$(msys_pin "$TMP/pin-b" | grep -c .)" = 1 ] && [ "$(msys_pin "$TMP/pin-c" | grep -c .)" = 1 ] \
  && ok || bad "MS0 (#908) the pin's detector misses an unexcluded <rev>:<path> read" "$(msys_pin "$TMP/pin-a" "$TMP/pin-b" "$TMP/pin-c")"
[ -z "$(msys_pin "$TMP/pin-ok")" ] && ok || bad "MS0b (#908) the pin's detector flags an excluded read, a comment or a non-read" "$(msys_pin "$TMP/pin-ok")"
_pinf=("$HOOKS_DIR/admin-merge-gate.sh")
while IFS= read -r _l; do [ -r "$HOOKS_DIR/$_l" ] && _pinf+=("$HOOKS_DIR/$_l"); done \
  < <(grep -oE '\$HOOK_DIR/lib-[a-z-]+\.sh' "$HOOKS_DIR/admin-merge-gate.sh" | sed 's|^\$HOOK_DIR/||' | sort -u)
[ "${#_pinf[@]}" -ge 4 ] && ok || bad "MS1 (#908) the pin found fewer than the gate and its three libs to scan" "${_pinf[*]}"
_pino=$(msys_pin "${_pinf[@]}")
[ -z "$_pino" ] && ok || bad "MS2 (#908) a git <rev>:<path> argument without its own MSYS2_ARG_CONV_EXCL (Git Bash may rewrite it; the read then fails as ABSENT)" "$_pino"
# ...and the #890 fallback's read is one of the excluded ones, by name.
grep -qF 'MSYS2_ARG_CONV_EXCL="$_s:" git -C "$PROJ" cat-file -e "$_s:$_cf"' "$HOOKS_DIR/admin-merge-gate.sh" \
  && ok || bad "MS3 (#908) the #890 fallback's conf read is not excluded from MSYS conversion"
# MS4 (#931): the same pin over EVERY hook, not only the gate and the libs it
# sources. lib-levels.sh (the levels conf read) and worktree-local-config.sh (the
# pinned-script and .worktreeinclude reads) had five such reads left. A wrapper
# function counts: `top_git` and `wt_git` end in `git `, so the detector sees them,
# and an assignment before a function call is exported to the git it runs.
_pinall=()
for _l in "$HOOKS_DIR"/*.sh; do [ -r "$_l" ] && _pinall+=("$_l"); done
[ "${#_pinall[@]}" -ge 20 ] && ok || bad "MS4a (#931) the pin found fewer than 20 hooks to scan" "${#_pinall[@]}"
_pino=$(msys_pin "${_pinall[@]}")
[ -z "$_pino" ] && ok || bad "MS4 (#931) a hook has a git <rev>:<path> argument without its own MSYS2_ARG_CONV_EXCL" "$_pino"
# ...and the detector does see a read made through a wrapper function.
printf '%s\n' '  blob=$(top_git rev-parse -q --verify "$commit:$SCRIPT_REL" 2>/dev/null)' > "$TMP/pin-w"
[ "$(msys_pin "$TMP/pin-w" | grep -c .)" = 1 ] && ok || bad "MS4b (#931) the pin's detector misses a read made through a *_git wrapper"
# The claim the fix rests on, measured: an assignment before a FUNCTION call
# reaches the child process the function starts.
_msf() { ( sh -c 'printf %s "${MSYS2_ARG_CONV_EXCL:-unset}"' ); }
[ "$(MSYS2_ARG_CONV_EXCL='abc:' _msf)" = 'abc:' ] && ok || bad "MS4c (#931) an assignment before a function call did not reach the function's child process"
export CLAUDE_PROJECT_DIR="$TMP/oproj"; reset_state
qpr 340; echo '1 1 pinned' > "$FIX/rules-main"
gatec 2 340 'refused until #454' "QM10 mode=off: --auto stays refused" "gh pr $MRG 340 --auto"
export CLAUDE_PROJECT_DIR="$_SAVED_PROJ"; reset_state

echo "----------------------------------------"
echo "gh-failure tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
