#!/usr/bin/env bash
# Mutation battery for the merge gate's fail-closed gh reads (LCX 1.8a). Each
# mutation reverts ONE decision, and merge-gate-gh-failure.test.sh must go RED
# for every one. An ALIVE line is a decision no case pins.
#
# MUTANTS RUN AGAINST COPIES, NEVER THE LIVE HOOKS (#491). Each mutation is
# applied to a fresh copy of the WHOLE hooks directory (a partial copy loses
# lib-hook-input.sh and takes the degraded path: guard-copies-run-degraded), and
# the suite is pointed at that copy with GATE_HOOKS_DIR. The hooks this checkout
# runs are never written, so a killed battery cannot leave a mutant live in the
# tree (OBS-195).
#
# NOT MUTATED, and why: the stale guards' comparison went from a PREFIX match
# (`"$X"*`) to an exact one. Behind the whole-SHA floor the two are equivalent
# (a 40-hex id is a prefix of a 40-hex head only by being equal to it), so no
# case can tell them apart; the floor is the decision, and it is mutated below.
set -u
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)" || exit 1
HOOKS=.claude/hooks
SUITE="$HOOKS/tests/merge-gate-gh-failure.test.sh"
SP=$(mktemp -d)
trap 'rm -rf "$SP"' EXIT
trap 'exit 130' INT TERM HUP
dead=0; alive=0; missed=0

# run_suite <hooks-copy> -> the suite's own failure count, or empty for NO RESULT
run_suite() {
  GATE_HOOKS_DIR="$1" bash "$SUITE" 2>&1 | grep -E '^gh-failure tests: [0-9]+ passed, [0-9]+ failed$' | tail -1 \
    | sed -E 's/.* ([0-9]+) failed$/\1/'
}
fresh_copy() { rm -rf "$SP/hooks"; mkdir -p "$SP/hooks"; cp -r "$HOOKS/." "$SP/hooks/"; }

# MUTANTS_SKIP_BASELINE=1 and MUTANTS_MATCH=<name substring> are for a targeted
# local run only (each mutant re-runs the whole suite), as in mutants-evidence-gate.sh.
if [ "${MUTANTS_SKIP_BASELINE:-0}" != 1 ]; then
  fresh_copy
  base=$(run_suite "$SP/hooks")
  if [ "$base" != 0 ]; then
    echo "FAIL: the suite is not GREEN on an unmutated copy (failures: ${base:-no result}) — the battery certifies nothing"
    exit 1
  fi
fi

mut() { # mut <file-under-hooks> <name> <old> <new> — <old> must occur exactly once
  local file="$1" name="$2" f
  case $name in *"${MUTANTS_MATCH:-}"*) ;; *) return ;; esac
  fresh_copy
  OLD="$3" NEW="$4" DST="$SP/hooks/$file" node -e '
    const fs=require("fs");
    const s=fs.readFileSync(process.env.DST,"utf8");
    const n=s.split(process.env.OLD).length-1;
    if(n!==1){process.exit(3);}
    const out=s.split(process.env.OLD).join(process.env.NEW);
    if(out===s){process.exit(4);}
    fs.writeFileSync(process.env.DST,out);
  '
  if [ $? -ne 0 ]; then
    echo "  MISS  $name  (anchor matched 0 or >1 times, or was a no-op)"; missed=$((missed+1)); return
  fi
  if ! bash -n "$SP/hooks/$file" 2>/dev/null; then
    echo "  MISS  $name  (the mutant does not parse — it would test nothing)"; missed=$((missed+1)); return
  fi
  # KILLED needs a RESULT (OBS-301): a run that printed no tally is NO RESULT.
  f=$(run_suite "$SP/hooks")
  if [ -z "$f" ]; then echo "  NO RESULT $name  — the suite printed no tally"; missed=$((missed+1))
  elif [ "$f" -gt 0 ]; then dead=$((dead+1)); echo "  killed $name ($f failing)"
  else echo "  ALIVE $name  — the suite stayed GREEN; this decision is pinned by no case"; alive=$((alive+1)); fi
}
G=admin-merge-gate.sh

# ── the toolchain contract ───────────────────────────────────────────────────
# LCX 1.8b inverted it: gh not found from the hook REFUSES. The mutant restores
# the old fail-open.
mut "$G" "gh not found here fails OPEN again (#101's old contract)" \
  'then retry with a bare: $(merge_hint "$PR_ARG")
EOF
  exit 2' \
  'then retry with a bare: $(merge_hint "$PR_ARG")
EOF
  allow'
# ── §3: CI green is an ALLOWLIST (LCX 1.8b) ──────────────────────────────────
mut "$G" "CI green is a denylist again (unknown buckets read as green)" \
  "grep -Ev '^(pass|skipping)'\"\$(printf '\\t')\"" \
  "grep -E '^(fail|pending|cancel)'"
mut "$G" "the allowlist matches a bucket PREFIX ('passed' is green)" \
  "grep -Ev '^(pass|skipping)'\"\$(printf '\\t')\"" \
  "grep -Ev '^(pass|skipping)'"
mut "$G" "an all-skipped check list passes condition 3" \
  '  if [ "$ALL_SKIP" = 1 ] && [ "$WAIVED_CHECK" != "NO-CHECKS-REPORTED" ]; then' \
  '  if false; then'
# ── one head for every check (LCX 1.8b) ──────────────────────────────────────
mut "$G" "the head recheck accepts a moved head" \
  '  [ "$_h" = "$HEAD_SHA" ] && return 0' \
  '  return 0'
mut "$G" "the final head recheck is not called" \
  'every check above was made against.
head_recheck' \
  'every check above was made against.
:'
mut "$G" "--match-head-commit naming another commit is accepted" \
  '  if [ "$MATCH_HEAD_N" -gt 1 ] || [ "$_mh" != "$HEAD_SHA" ]; then' \
  '  if [ "$MATCH_HEAD_N" -gt 1 ]; then'
mut "$G" "--match-head-commit given twice is accepted" \
  '  if [ "$MATCH_HEAD_N" -gt 1 ] || [ "$_mh" != "$HEAD_SHA" ]; then' \
  '  if [ "$_mh" != "$HEAD_SHA" ]; then'
# ── the codex effort floor (#521, LCX 1.8b) ──────────────────────────────────
mut "$G" "the effort floor is not enforced" \
  '    if [ "$(effort_rank "$CX_EFFORT")" -lt "$(effort_rank "$CX_FLOOR")" ]; then' \
  '    if false; then'
mut "$G" "AUTH/SECURITY and SCHEMA routes get the standard floor" \
  '          *auth*|*security*|*schema*|*migration*) CX_FLOOR_WHY="route $EF_ROUTE" ;;' \
  '          *auth*|*security*|*schema*|*migration*) CX_FLOOR=high; CX_FLOOR_WHY="route $EF_ROUTE" ;;'
mut "$G" "a MONEY route (requires.codex) gets the standard floor" \
  "            if [ \"\$(printf '%s' \"\$EF_CODEX\" | tr -d '\\r')\" = true ]; then" \
  "            if false; then"
mut "$G" "an underivable route gets the standard floor" \
  '    CX_FLOOR=xhigh; CX_FLOOR_WHY="the route could not be derived' \
  '    CX_FLOOR=high; CX_FLOOR_WHY="the route could not be derived'
mut "$G" "an absent or unknown effort ranks as high" \
  'xhigh) echo 5;; max) echo 6;; *) echo 0;; esac; }' \
  'xhigh) echo 5;; max) echo 6;; *) echo 4;; esac; }'
mut "$G" "the effort is read case-sensitively" \
  '    CX_EFFORT=$(lc "$(printf' \
  "    CX_EFFORT=\$(printf '%s' \"\$(printf"
# ── §3: the checks read and the no-checks probes ─────────────────────────────
mut "$G" "any failed checks read is read as 'no checks'" \
  "elif printf '%s\\n' \"\$GH_ERR\" | grep -q '^no checks reported on the '; then" \
  "elif true; then"
mut "$G" "the 'no checks reported' answer is refused like an error" \
  "elif printf '%s\\n' \"\$GH_ERR\" | grep -q '^no checks reported on the '; then" \
  "elif false; then"
mut "$G" "a failed repo-name probe is ignored" \
  '|| gh_fail "this repository'"'"'s name (gh repo view)' \
  '|| : "this repository'"'"'s name (gh repo view)'
mut "$G" "a failed workflow probe is ignored" \
  '[ "$GH_RC" -eq 0 ] || gh_fail "this repository'"'"'s workflow list' \
  'true || gh_fail "this repository'"'"'s workflow list'
# ── §4: the head and the comments ────────────────────────────────────────────
mut "$G" "a failed head read is ignored" \
  '[ "$GH_RC" -eq 0 ] || gh_fail "its head commit (gh pr view --json headRefOid), which' \
  'true || gh_fail "its head commit (gh pr view --json headRefOid), which'
mut "$G" "a head that is not a commit id is accepted" \
  "if ! printf '%s' \"\$HEAD_SHA\" | grep -Eq '^([0-9a-f]{40}|[0-9a-f]{64})\$'; then" \
  "if false; then"
mut "$G" "a failed comments read is ignored" \
  '[ "$GH_RC" -eq 0 ] || gh_fail "its comments' \
  'true || gh_fail "its comments'
mut "$G" "a failed title read is ignored" \
  '[ "$GH_RC" -eq 0 ] || gh_fail "its title' \
  'true || gh_fail "its title'
# The read-back group always "succeeds", so the refusal never runs: the decision
# itself, not its message (codex review of #510: the first cut removed only the
# echo and left the exit 2, so it proved nothing).
mut "$G" "a failed derived-requirement read is ignored" \
  "jq -r '.route // \"?\"' 2>/dev/null); }; then" \
  "jq -r '.route // \"?\"' 2>/dev/null) || true; }; then"
# ── the whole-SHA floor ──────────────────────────────────────────────────────
mut "$G" "a short targetSHA is accepted" \
  "if printf '%s' \"\$2\" | grep -Eq '^([0-9a-fA-F]{40}|[0-9a-fA-F]{64})\$'; then FULL_SHA=\$(lc \"\$2\"); return 0; fi" \
  "FULL_SHA=\$(lc \"\$2\"); return 0"
mut "$G" "the floor keeps the case (an upper-case id never matches)" \
  "then FULL_SHA=\$(lc \"\$2\"); return 0; fi" \
  "then FULL_SHA=\$2; return 0; fi"
# ── the trusted-author filter ────────────────────────────────────────────────
mut "$G" "any association is looked up" \
  '  case $2 in OWNER|MEMBER|COLLABORATOR) ;; *) return 1 ;; esac' \
  '  :'
mut "$G" "any permission counts" \
  '    admin|maintain|write) AUTH_OK=' \
  '    *) AUTH_OK='
mut "$G" "a failed permission lookup is ignored" \
  '[ "$GH_RC" -eq 0 ] || gh_fail "the repository permission' \
  'true || gh_fail "the repository permission'
mut "$G" "a bot login is looked up like a person" \
  "  case \$1 in ''|-|-*|*[!A-Za-z0-9-]*) return 1 ;; esac" \
  "  case \$1 in ''|-) return 1 ;; esac"
mut "$G" "every block counts, whoever posted it" \
  '  if author_trusted "$_vlogin" "$_vassoc"; then' \
  '  if true; then'
# ── which block decides ──────────────────────────────────────────────────────
mut "$G" "a block for the head is not preferred" \
  '      [ "${T_TYPE[$i]}" = "$t" ] && [ "${T_SHA[$i]}" = "$HEAD_SHA" ] && pick=$i' \
  '      false && pick=$i'
mut "$G" "for the head, a codex block outranks a REVIEW-VERDICT" \
  '  for t in R C; do' \
  '  for t in C R; do'
mut "$G" "an unreadable requirement does not prefer a REVIEW-VERDICT" \
  '    for ((i = 0; i < n; i++)); do [ "${T_TYPE[$i]}" = R ] && only=R; done' \
  '    :'
mut "$G" "blocks run on from one comment into the next" \
  '  $1 != cur { cur = $1; inb = 0 }' \
  '  $1 != cur { cur = $1 }'
# ── the other reads that fed a decision ──────────────────────────────────────
mut "$G" "the sweep runs gh when gh is absent (its own refusal, not the guard's)" \
  '  command -v gh >/dev/null 2>&1 || return 0
  for f in "${PENDING%/*}"/arm-intent-*; do' \
  '  for f in "${PENDING%/*}"/arm-intent-*; do'
mut "$G" "a failed intent-state read skips the intent" \
  '    if ! gh_call pr view "$n" --json state -q .state; then' \
  '    if ! gh_call pr view "$n" --json state -q .state; then continue; fi; if false; then'
mut "$G" "resolver exit 3 under a declared posture is skipped" \
  '    elif [ "$REQ_RC" -eq 3 ] && { [ -f "$PROJ/.claude/integration-mode" ] || [ -f "$PROJ/.claude/launch-state" ]; }; then' \
  '    elif false; then'
# ── #890: a lib-pr-slot.sh that did not load is not mode=off ─────────────────
mut "$G" "a lib that did not load reads as mode=off again (the fallback is dropped; QM17/QM18)" \
  '  if [ "$PRSLOT_LOADED" = 0 ]; then
    PRSLOT_MERGE_MODE=off;' \
  '  if false; then
    PRSLOT_MERGE_MODE=off;'
mut "$G" "a conf found without the lib is read as mode=off (QM17)" \
  '&& { PRSLOT_MERGE_MODE=bad; PRSLOT_CONF_FILE=$_cf;' \
  '&& { PRSLOT_MERGE_MODE=off; PRSLOT_CONF_FILE=$_cf;'
mut "$G" "the lib-less scan skips merge-mode.conf (QM17)" \
  '      for _cf in .claude/merge-mode.conf .claude/pr-slot.conf; do' \
  '      for _cf in .claude/pr-slot.conf; do'
mut "$G" "the lib-less scan skips the legacy pr-slot.conf (QM17e)" \
  '      for _cf in .claude/merge-mode.conf .claude/pr-slot.conf; do' \
  '      for _cf in .claude/merge-mode.conf; do'
mut "$G" "a lib too old to set PRSLOT_MERGE_MODE counts as loaded (QM19)" \
  '    [ -n "${PRSLOT_MERGE_MODE:-}" ] && PRSLOT_LOADED=1' \
  '    PRSLOT_LOADED=1'
mut "$G" "an inherited PRSLOT_MERGE_MODE stands in for the lib (QM19b)" \
  '  unset PRSLOT_MERGE_MODE
  if [ -n "$HOOK_DIR" ]' \
  '  if [ -n "$HOOK_DIR" ]'
# ── #859 (1.34): the post-enqueue state is GraphQL's answer, strictly shaped ──────
mut "$G" "[1.34] the post-enqueue read uses gh pr view --json mergeQueueEntry again (gh 2.103.3 rejects it; QM20)" \
  '      _qs=$(gh api graphql --hostname' \
  '      _qs=$(gh pr view "$PR_ARG" --json state,mergeQueueEntry,autoMergeRequest -q '"'"'if .state != "OPEN" then .state elif .mergeQueueEntry != null then "queued" elif .autoMergeRequest != null then "auto" else "none" end'"'"' 2>/dev/null | tr -d '"'"'\r'"'"'); : $(echo --hostname'
mut "$G" "[1.34] a GraphQL answer missing a field reads as none, not unreadable (QM20k)" \
  '-q '"'"'.data.resource | if type != "object" or (has("state") and has("isInMergeQueue") and has("mergeQueueEntry") and has("autoMergeRequest") | not) or (.isInMergeQueue | type) != "boolean" then "unreadable" elif' \
  '-q '"'"'.data.resource | if type != "object" then "unreadable" elif'
mut "$G" "[1.34] isInMergeQueue is not read: only an entry object counts as queued (QM20o)" \
  'elif .isInMergeQueue or .mergeQueueEntry != null then "queued"' \
  'elif .mergeQueueEntry != null then "queued"'
mut "$G" "[1.34] a URL of any shape names the PR (QM20n)" \
  "pull/[0-9]+' || { _qurl=''; return 0; }" \
  "pull/[0-9]+' || true"
mut "$G" "[1.34] a URL gh cannot read is not a failed read (QM20m)" \
  "        _qurl=\$(gh pr view \"\$PR_ARG\" --json url -q .url 2>/dev/null | tr -d '\\r\\n')" \
  "        _qurl=\$(gh pr view \"\$PR_ARG\" --json url -q .url 2>/dev/null | tr -d '\\r\\n'); [ -n \"\$_qurl\" ] || _qurl=https://github.com/o/r/pull/\$PR_ARG"
# ── #871 (1.34): the MQ-1 freeze after uat=red is enforced at the enqueue ────────
mut "$G" "[1.34] the enqueue never reads the live-claim ledger (FZ1)" \
  '  if [ -z "${PRSLOT_ISSUE:-}" ]; then' \
  '  if true; then'
mut "$G" "[1.34] a frozen ledger does not refuse the enqueue (FZ1)" \
  '    if [ "$_fz" = true ]; then' \
  '    if false; then'
mut "$G" "[1.34] [fix] anywhere in the title counts as the fix marker (FZ2b)" \
  "        '[fix]'*) GATE_FIX_BYPASS=1" \
  "        *'[fix]'*) GATE_FIX_BYPASS=1"
# The conductor's conditions on #871: the match is exact, the pass is said and
# recorded, and no issue= is said to be no freeze.
mut "$G" "[1.34] [fix] matches whatever the title's case ([FIX] is a fix; FZ2e)" \
  "tr -d '\\r') in
        '[fix]'*) GATE_FIX_BYPASS=1" \
  "tr -d '\\r' | tr 'A-Z' 'a-z') in
        '[fix]'*) GATE_FIX_BYPASS=1"
mut "$G" "[1.34] a [fix] pass through a frozen queue prints no self-assertion line (FZ2)" \
  '                  echo "[admin-merge-gate] FROZEN (uat=red on ledger' \
  '                  : "[admin-merge-gate] FROZEN (uat=red on ledger'
mut "$G" "[1.34] a [fix] pass through a frozen queue is not recorded in the ENQUEUE-GATE comment (FZ2c)" \
  '  if [ "${GATE_FIX_BYPASS:-0}" = 1 ]; then
    mk="$mk' \
  '  if false; then
    mk="$mk'
mut "$G" "[1.34] every enqueue is recorded as a [fix] pass (FZ5c)" \
  'GATE_FIX_BYPASS=0   # 1 only' \
  'GATE_FIX_BYPASS=1   # 1 only'
mut "$G" "[1.34] no issue= in the conf is silent again: no notice that no freeze is enforced (FZ10c)" \
  '    echo "[admin-merge-gate] mode=queue: ${PRSLOT_CONF_FILE:-.claude/merge-mode.conf} names no issue=' \
  '    : "[admin-merge-gate] mode=queue: ${PRSLOT_CONF_FILE:-.claude/merge-mode.conf} names no issue='
# ── #908 (1.34): no <rev>:<path> git argument without its MSYS exclusion ─────────
mut "$G" "[1.34] the #890 fallback reads <oid>:<path> with MSYS conversion on again (#908; MS2, MS3)" \
  'MSYS2_ARG_CONV_EXCL="$_s:" git -C "$PROJ" cat-file -e "$_s:$_cf"' \
  'git -C "$PROJ" cat-file -e "$_s:$_cf"'
mut "$G" "[1.34] a CHANGELOG union read loses its MSYS exclusion (#908; MS2)" \
  '"$(MSYS2_ARG_CONV_EXCL="$mb:" git -C "$PROJ" rev-parse --verify "$mb:CHANGELOG.md")"' \
  '"$(git -C "$PROJ" rev-parse --verify "$mb:CHANGELOG.md")"'
mut lib-pr-slot.sh "[1.34] lib-pr-slot.sh reads the conf with MSYS conversion on (#908; MS2)" \
  'txt=$(MSYS2_ARG_CONV_EXCL="$sha:" git -C "$d" show "$sha:$PRSLOT_CONF_FILE"' \
  'txt=$(git -C "$d" show "$sha:$PRSLOT_CONF_FILE"'
mut lib-verdict-carry.sh "[1.34] lib-verdict-carry.sh reads the local records list with MSYS conversion on (#908; MS2)" \
  'body=$(MSYS2_ARG_CONV_EXCL="${base}:" git -C "$d" show "${base}:$VC_DOCS_LOCAL_FILE"' \
  'body=$(git -C "$d" show "${base}:$VC_DOCS_LOCAL_FILE"'
mut "$G" "[1.34] a ledger that cannot be read lets the enqueue through (FZ6/FZ7)" \
  '    if [ -n "$_fzwhy" ]; then
      cat >&2 <<EOF
BLOCKED [FREEZE_UNREADABLE]' \
  '    if false; then
      cat >&2 <<EOF
BLOCKED [FREEZE_UNREADABLE]'

echo "----------------------------------------"
echo "gh-failure mutants: $dead killed, $alive alive, $missed missed"
[ "$alive" -eq 0 ] && [ "$missed" -eq 0 ]
