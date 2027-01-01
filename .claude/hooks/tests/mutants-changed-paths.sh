#!/usr/bin/env bash
# Mutation battery for #479: the merge gate's changed-file list (both sides of
# every rename, paginated, counted, fail-closed) and the two Mediums shipped with
# it (declaration.sh's refused-first-turn retry, check-solo-dev-setup.sh's
# .worktreeinclude matcher). Each mutation reverts ONE decision; the hook suite
# must go RED for every one. An ALIVE line is a decision no case pins.
#
# The mutants are applied IN PLACE, to the hooks the suite runs, and restored
# after each run and on any exit or signal (OBS-195: a killed battery once left
# its mutants live in the tree). Run it from a checkout whose hooks are not the
# ones guarding your own session — CI, or a scratch worktree.
set -u
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)" || exit 1
SP=$(mktemp -d)
SUITE=.claude/hooks/tests/run.sh
GATE=.claude/hooks/admin-merge-gate.sh
DECL=.claude/hooks/declaration.sh
SDS=.claude/hooks/check-solo-dev-setup.sh
for f in "$GATE" "$DECL" "$SDS"; do cp "$f" "$SP/$(basename "$f").orig"; done
restore() { for f in "$GATE" "$DECL" "$SDS"; do cp "$SP/$(basename "$f").orig" "$f"; done; }
trap 'restore; rm -rf "$SP"' EXIT
trap 'exit 130' INT TERM HUP
dead=0; alive=0; missed=0

if ! bash "$SUITE" >/dev/null 2>&1; then
  echo "FAIL: the suite is RED before any mutation — the battery certifies nothing"
  exit 1
fi

mut() { # mut <file> <name> <old> <new> — <old> must occur exactly once
  local file="$1" name="$2" old="$3" new="$4"
  OLD="$old" NEW="$new" SRC="$SP/$(basename "$file").orig" DST="$file" node -e '
    const fs=require("fs");
    const s=fs.readFileSync(process.env.SRC,"utf8");
    const n=s.split(process.env.OLD).length-1;
    if(n!==1){process.exit(3);}
    const out=s.split(process.env.OLD).join(process.env.NEW);
    if(out===s){process.exit(4);}
    fs.writeFileSync(process.env.DST,out);
  '
  if [ $? -ne 0 ]; then
    echo "  MISS  $name  (anchor matched 0 or >1, or was a no-op)"
    missed=$((missed+1)); restore; return
  fi
  if ! bash -n "$file" 2>/dev/null; then
    echo "  MISS  $name  (the mutant does not parse — it would test nothing)"
    missed=$((missed+1)); restore; return
  fi
  # KILLED needs a RESULT (OBS-301): the suite's own tally line with failures in
  # it. A run killed by a signal, timed out or aborted prints no tally, and a
  # non-zero exit without one is NO RESULT, never a kill.
  local tally f
  tally=$(bash "$SUITE" 2>&1 | grep -E '^hook tests: [0-9]+ passed, [0-9]+ failed$' | tail -1)
  f=$(printf '%s' "$tally" | sed -E 's/.* ([0-9]+) failed$/\1/')
  if [ -z "$tally" ]; then
    echo "  NO RESULT $name  — the suite printed no tally (killed, timed out, or aborted)"
    missed=$((missed+1))
  elif [ "$f" -gt 0 ]; then
    dead=$((dead+1))
  else
    echo "  ALIVE $name  — the suite stayed GREEN; this decision is pinned by no case"
    alive=$((alive+1))
  fi
  restore
}

# ── the list itself ──────────────────────────────────────────────────────────
mut "$GATE" "list only a rename's NEW path (drop previous_filename)" \
  '[.filename, (.previous_filename // "")]' \
  '[.filename, ""]'
mut "$GATE" "read one page only (drop --paginate, #478)" \
  'gh api --paginate "repos/{owner}/{repo}/pulls/$pr/files' \
  'gh api "repos/{owner}/{repo}/pulls/$pr/files'
mut "$GATE" "trust a short list (drop the changed_files count check)" \
  '  [ "$n" = "$want" ] || return 1' \
  '  true'
mut "$GATE" "carry a path the list cannot hold verbatim (drop the unsafe-path refusal)" \
  'if any(.[]; explode | any(. < 32 or . == 127 or . == 92)) then error("unsafe path") else @tsv end' \
  '@tsv'

# ── §1b the inherited-bypass trip-wire ──────────────────────────────────────
mut "$GATE" "trip-wire reads the old new-path-only list" \
  'TW_FILES=$(pr_changed_paths "$PR_ARG") || TW_FILES=""' \
  'TW_FILES=$(gh pr diff "$PR_ARG" --name-only 2>/dev/null || echo "")'
mut "$GATE" "trip-wire: an unreadable list clears (fail open)" \
  'if [ -z "$TW_FILES" ] || [ ! -r "$ROUTER" ]' \
  'if [ ! -r "$ROUTER" ]'
mut "$GATE" "trip-wire: one trip-wire route missing from the table still clears" \
  ' || [ "$TW_ROWS" != both ]; then' \
  '; then'
mut "$GATE" "trip-wire: grep rc 2 reads as no-match" \
  'case $g_rc in 0) cand=1; break ;; 1) ;; *) cand=2; break ;; esac' \
  'case $g_rc in 0) cand=1; break ;; *) ;; esac'

# ── §4b the rigor floor and the rigor:none exemption ─────────────────────────
mut "$GATE" "rigor:none exemption reads the old new-path-only list" \
  'EX_FILES=$(pr_changed_paths "$PR_ARG") || EX_FILES=""' \
  'EX_FILES=$(gh pr diff "$PR_ARG" --name-only 2>/dev/null || echo "")'
mut "$GATE" "rigor floor reads the old new-path-only list" \
  'DIFF_FILES=$(pr_changed_paths "$PR_ARG") || DIFF_FILES=""' \
  'DIFF_FILES=$(gh pr diff "$PR_ARG" --name-only 2>/dev/null || echo "")'
mut "$GATE" "rigor floor skipped when it cannot be derived (fail open)" \
  '    if [ -n "$DERIVED_WHY" ]; then' \
  '    if false; then'

# ── the Mediums ──────────────────────────────────────────────────────────────
mut "$DECL" "an immediate retry subtracts the refused turn again" \
  'if [ "$h_last" = "$norm" ] && [ ! -f "$refused" ]; then' \
  'if [ "$h_last" = "$norm" ]; then'
mut "$SDS" ".worktreeinclude matched case-sensitively" \
  ' -c core.ignorecase=true' \
  ''
mut "$SDS" ".worktreeinclude spellings not folded (./ and //)" \
  's#^(\./)+##; s#/(\./)+#/#g; s#//+#/#g' \
  's#^$##'
mut "$SDS" ".worktreeinclude: a per-session file under a marker directory is not caught" \
  '  if [ -n "$m" ]; then printf' \
  '  if false; then printf'
mut "$SDS" ".worktreeinclude matched as literal lines only (the pre-#479 check)" \
  '  _wti_hit=$(wti_marker_hit "$ROOT/.worktreeinclude"); _wti_rc=$?' \
  '  _wti_hit=""; tr -d '"'"'\r'"'"' < "$ROOT/.worktreeinclude" | grep -Eq '"'"'^/?\.claude/(declared-mode|pending-closeout|ci-waiver|declarations|delegation)(/|$)'"'"'; _wti_rc=$(( $? == 0 ? 0 : 1 ))'

echo "Result: $dead dead · $alive alive · $missed missed"
[ "$alive" -eq 0 ] && [ "$missed" -eq 0 ]
