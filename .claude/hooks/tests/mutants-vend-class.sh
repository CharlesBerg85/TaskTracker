#!/usr/bin/env bash
# Mutation battery for the vend PR class (#806 part 3): lib-vend-class.sh, the
# merge gate's vend path, per-pr-reviewer.sh (the class, and its rename-aware file
# list), route-from-diff.sh (the class on a range, and --no-renames) and the
# create gate (pr-create-gate.sh 1.8, #940). Each
# mutation reverts ONE decision; the named suite must go RED for every one. An
# ALIVE line is a decision no case pins.
#
# MUTANTS RUN AGAINST A COPY OF .claude/hooks, NEVER THE LIVE ONE (#491, OBS-195):
# vend-class.test.sh takes VC_HOOKS_DIR and test-per-pr-reviewer.sh takes
# PER_PR_REVIEWER_SCRIPT, so a killed battery leaves nothing mutated.
#
# WRITTEN WITH THE FILE TOOL, NOT A HEREDOC. Every mutation asserts its anchor
# occurs EXACTLY once and that the mutated file DIFFERS and still parses, so a
# lost byte reads as MISS, never as a kill.
set -u
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)" || exit 1
SP=$(mktemp -d) && [ -n "$SP" ] && [ -d "$SP" ] || { echo "FAIL: mktemp failed"; exit 1; }
trap 'rm -rf "$SP"' EXIT
trap 'exit 130' INT TERM HUP
dead=0; alive=0; missed=0

fresh() { rm -rf "$SP/.claude"; mkdir -p "$SP/.claude"; cp -R .claude/hooks "$SP/.claude/hooks"; }
# run_suite <vc|rev> -> the number of failures, from the suite's own tally line
run_suite() {
  case "$1" in
    vc)  VC_HOOKS_DIR="$SP/.claude/hooks" bash .claude/hooks/tests/vend-class.test.sh 2>&1 \
           | grep -E '^vend-class tests: [0-9]+ passed, [0-9]+ failed$' | tail -1 | sed -E 's/.* ([0-9]+) failed$/\1/' ;;
    rev) PER_PR_REVIEWER_SCRIPT="$SP/.claude/hooks/per-pr-reviewer.sh" bash .claude/hooks/tests/test-per-pr-reviewer.sh 2>&1 \
           | grep -E '^per-pr-reviewer fixture tests: [0-9]+ passed, [0-9]+ failed$' | tail -1 | sed -E 's/.* ([0-9]+) failed$/\1/' ;;
  esac
}

if [ -z "${MUT_DRY:-}" ]; then
  fresh
  for s in vc rev; do
    b=$(run_suite "$s")
    [ "$b" = 0 ] || { echo "FAIL: the $s suite is not GREEN on unmutated copies (failures: ${b:-no result}) — the battery certifies nothing"; exit 1; }
  done
fi

mut() { # mut <file> <suite> <name> <old> <new> — <old> must occur exactly once
  local file="$1" suite="$2" name="$3" f
  # MUT_ONLY=<ERE>: run only the mutants whose name matches (a slow machine
  # re-checks the decisions a change touched; CI runs them all).
  if [ -n "${MUT_ONLY:-}" ] && ! printf '%s' "$name" | grep -Eq -- "$MUT_ONLY"; then return; fi
  fresh
  # OLD and NEW travel to node as FILES: Git Bash path-converts env vars and argv
  # handed to a native binary.
  printf '%s' "$4" > "$SP/old.txt"; printf '%s' "$5" > "$SP/new.txt"
  node -e '
    const fs=require("fs"); const [dst,o,w]=process.argv.slice(1);
    const s=fs.readFileSync(dst,"utf8"), OLD=fs.readFileSync(o,"utf8"), NEW=fs.readFileSync(w,"utf8");
    if(s.split(OLD).length-1!==1){process.exit(3);}
    const out=s.split(OLD).join(NEW);
    if(out===s){process.exit(4);}
    fs.writeFileSync(dst,out);
  ' "$SP/$file" "$SP/old.txt" "$SP/new.txt"
  if [ $? -ne 0 ]; then echo "  MISS  $name  (anchor matched 0 or >1 times, or was a no-op)"; missed=$((missed+1)); return; fi
  if cmp -s "$file" "$SP/$file"; then echo "  MISS  $name  (identical to the original)"; missed=$((missed+1)); return; fi
  if ! bash -n "$SP/$file" 2>/dev/null; then echo "  MISS  $name  (the mutant does not parse)"; missed=$((missed+1)); return; fi
  if [ -n "${MUT_DRY:-}" ]; then echo "  applies $name"; return; fi
  f=$(run_suite "$suite")
  if [ -z "$f" ]; then echo "  NO RESULT $name  — the suite printed no tally"; missed=$((missed+1))
  elif [ "$f" -gt 0 ]; then dead=$((dead+1)); echo "  killed $name ($f failing)"
  else echo "  ALIVE $name  — the suite stayed GREEN; this decision is pinned by no case"; alive=$((alive+1)); fi
}

# mutall <name> <old> <new>: the SAME mutation in all five byte-identical loader copies
# (VEND-CLASS-TRUSTED), so T6 stays green and only a case about the decision can kill it.
# A one-copy mutant of the loader dies on T6 alone, which proves nothing about the check.
LOADERS=".claude/hooks/admin-merge-gate.sh .claude/hooks/per-pr-reviewer.sh .claude/hooks/route-from-diff.sh .claude/hooks/closeout-inputs.sh .claude/hooks/pr-create-gate.sh"
mutall() {
  local name="$1" f c
  if [ -n "${MUT_ONLY:-}" ] && ! printf '%s' "$name" | grep -Eq -- "$MUT_ONLY"; then return; fi
  fresh
  printf '%s' "$2" > "$SP/old.txt"; printf '%s' "$3" > "$SP/new.txt"
  for c in $LOADERS; do
    node -e '
      const fs=require("fs"); const [dst,o,w]=process.argv.slice(1);
      const s=fs.readFileSync(dst,"utf8"), OLD=fs.readFileSync(o,"utf8"), NEW=fs.readFileSync(w,"utf8");
      if(s.split(OLD).length-1!==1){process.exit(3);}
      const out=s.split(OLD).join(NEW);
      if(out===s){process.exit(4);}
      fs.writeFileSync(dst,out);
    ' "$SP/$c" "$SP/old.txt" "$SP/new.txt" || { echo "  MISS  $name  (anchor matched 0 or >1 times in $c, or was a no-op)"; missed=$((missed+1)); return; }
    cmp -s "$c" "$SP/$c" && { echo "  MISS  $name  ($c identical to the original)"; missed=$((missed+1)); return; }
    bash -n "$SP/$c" 2>/dev/null || { echo "  MISS  $name  (the $c mutant does not parse)"; missed=$((missed+1)); return; }
  done
  if [ -n "${MUT_DRY:-}" ]; then echo "  applies $name"; return; fi
  f=$(run_suite vc)
  if [ -z "$f" ]; then echo "  NO RESULT $name  — the suite printed no tally"; missed=$((missed+1))
  elif [ "$f" -gt 0 ]; then dead=$((dead+1)); echo "  killed $name ($f failing)"
  else echo "  ALIVE $name  — the suite stayed GREEN; this decision is pinned by no case"; alive=$((alive+1)); fi
}

L=.claude/hooks/lib-vend-class.sh
# ── the lib: the anchor, the blobs, the paths, CLAUDE.md, the record ─────────
mut $L vc "lib: a canon commit off canon main anchors a vend" \
  'git -C "$VC_C" merge-base --is-ancestor "$VC_V" "$main" 2>/dev/null \' \
  'true \'
mut $L vc "lib: any canon-main commit anchors, not only the tip (codex fix-only)" \
  '  [ "$VC_V" = "$main" ] \' \
  '  true \'
mut $L vc "lib: a PARTIAL vend passes (companions left behind; codex fix-only HIGH)" \
  '    vend__blob_is_canon "$p" || { vend__fail "a vend at $VC_V leaves $p' \
  '    true || { vend__fail "a vend at $VC_V leaves $p'
mut $L vc "lib: a complete vend may leave a stale record row" \
  '    [ -n "$hs" ] || { vend__fail "the head'"'"'s vend record has no row for $p' \
  '    true || { vend__fail "the head'"'"'s vend record has no row for $p'
mut $L vc "lib: the head's record may still list a retired path" \
  '    ! cut -f1 "$VC_T/h.rows" | grep -Fxq -- "$p" || { vend__fail' \
  '    true || { vend__fail'
mut $L vc "lib: an anchor older than the base's anchor passes (a downgrade)" \
  '[ "$(printf '"'"'%s\n'"'"' "$s" | wc -l | tr -d '"'"' '"'"')" = 1 ] && git -C "$VC_C" merge-base --is-ancestor "$s" "$VC_V" 2>/dev/null \' \
  'true \'
mut $L vc "lib: a file moved back past its base row's canon sha passes" \
  's=$(git -C "$VC_C" rev-parse -q --verify "$hs^{commit}" 2>/dev/null) && git -C "$VC_C" merge-base --is-ancestor "$s" "$VC_V" 2>/dev/null \
          || { vend__fail "$p: the base' \
  'true \
          || { vend__fail "$p: the base'
mut $L vc "lib: a changed vended file's base is not checked for drift (codex r1)" \
  '(and mode) at $VC_V"; return 1; }
      vend__base_ok "$p" || return 1' \
  '(and mode) at $VC_V"; return 1; }'
mut $L vc "lib: a retired file's base is not checked for drift (codex r1)" \
  'but the head still holds it"; return 1; }
      vend__base_ok "$p" || return 1' \
  'but the head still holds it"; return 1; }'
mut $L vc "lib: a declared deviation may be overwritten" \
  '  grep -Fxq -- "$1" "$VC_T/deviations" && { vend__fail' \
  '  false && { vend__fail'
mut $L vc "lib: a file the project deleted may be restored" \
  '    [ -z "$rh" ] || { vend__fail' \
  '    true || { vend__fail'
mut $L vc "lib: a drifted base with a record row passes" \
  '    [ "$bh" = "$rh" ] && return 0' \
  '    return 0'
mut $L vc "lib: a blob that is not canon's passes" \
  '[ "$1" = "$4" ] && [ "$3" = "$6" ]' \
  '[ "$1" = "$4" ]'
mut $L vc "lib: a mode that is not canon's passes" \
  '[ "$2" = blob ] && [ "$5" = blob ] && [ "$1" = "$4" ] &&' \
  '[ "$2" = blob ] && [ "$5" = blob ] &&'
mut $L vc "lib: the change list is rename-blind (a rename hides a project file)" \
  'diff --no-renames --no-ext-diff' \
  'diff --no-ext-diff'
mut $L vc "lib: the caller's (GitHub's) list is ignored" \
  '    tr -d '"'"'\r'"'"' < "$X" >> "$VC_T/changed"' \
  '    :'
mut $L vc "lib: a path canon does not vend passes" \
  'vend__fail "$p is not a path canon vends or retires at $VC_V"; return 1' \
  ':'
# The whole-vend retired check, not the changed-path arm's copy: that second layer
# can never refuse alone (a non-deviation path is caught here first, and a
# deviation by vend__base_ok after it), so mutating it is an equivalent mutant.
mut $L vc "lib: a retired file the head keeps passes" \
  '    [ -z "$(vend__entry "$VC_T/h.tree" "$p")" ] || { vend__fail' \
  '    true || { vend__fail'
mut $L vc "lib: CLAUDE.md may change outside its block" \
  'cmp -s "$VC_T/m.pre" "$VC_T/h.pre" && cmp -s "$VC_T/m.post" "$VC_T/h.post" \' \
  'true \'
mut $L vc "lib: CLAUDE.md's block need not be the template's" \
  'cmp -s "$VC_T/t.mid" "$VC_T/h.mid" ||' \
  'true ||'
mut $L vc "lib: CLAUDE.md's block is compared with every CR deleted (a lone CR passes)" \
  '  vend__lines "$VC_T/h.claude" "$((hb + 1))" "$((hx - 1))" > "$VC_T/h.mid"' \
  '  vend__lines "$VC_T/h.claude" "$((hb + 1))" "$((hx - 1))" | tr -d '"'"'\r'"'"' > "$VC_T/h.mid"'
# ── .prettierignore: only its managed block (1.3, #860; PI1-PI14) ────────────
mut $L vc "lib: .prettierignore is never checked (any change to it is class vend)" \
  '      .prettierignore) vend__prettierignore || return 1; continue ;;' \
  '      .prettierignore) continue ;;'
mut $L vc "lib: the managed block need not be canon's list of vended paths (PI3, PI4, PI5)" \
  '  cmp -s "$VC_T/pi.want" "$VC_T/h.pimid" \' \
  '  true \'
mut $L vc "lib: the managed block is compared with every CR deleted (a lone CR passes; PI9)" \
  '  vend__lines "$VC_T/h.pi" "$hb" "$hx" > "$VC_T/h.pimid"' \
  '  vend__lines "$VC_T/h.pi" "$hb" "$hx" | tr -d '"'"'\r'"'"' > "$VC_T/h.pimid"'
mut $L vc "lib: .prettierignore may change outside its block (PI1, PI2)" \
  '  cmp -s "$VC_T/m.pipre" "$VC_T/h.pipre" && cmp -s "$VC_T/m.pipost" "$VC_T/h.pipost" \' \
  '  true \'
mut $L vc "lib: a NEW .prettierignore may hold more than the block (PI11)" \
  '    [ ! -s "$VC_T/h.pipre" ] && [ ! -s "$VC_T/h.pipost" ] \' \
  '    true \'
mut $L vc "lib: an appended block may be followed by text (PI14)" \
  '    [ ! -s "$VC_T/h.pipost" ] || { vend__fail ".prettierignore gained' \
  '    true || { vend__fail ".prettierignore gained'
mut $L vc "lib: an append may also change the project's own lines (PI13)" \
  '    vend__fail ".prettierignore changed outside its managed block"; return 1' \
  '    return 0'
mut $L vc "lib: a deleted .prettierignore passes (PI6)" \
  '  [ -n "$he" ] || { vend__fail ".prettierignore is deleted' \
  '  [ -n "$he" ] || return 0; [ -n "$he" ] || { vend__fail ".prettierignore is deleted'
mut $L vc "lib: .prettierignore's mode may change (PI7)" \
  '  [ "${me%% *}" = "${he%% *}" ] || { vend__fail ".prettierignore' \
  '  true || { vend__fail ".prettierignore'
mut $L vc "lib: a record row may carry any hash" \
  '-v h="$hh" '"'"'$1 == p && $2 == h { f = 1 } END { exit !f }'"'"' "$VC_T/vended" \' \
  '-v h="$hh" '"'"'{ f = 1 } END { exit !f }'"'"' "$VC_T/vended" \'

# ── the merge gate ───────────────────────────────────────────────────────────
G=.claude/hooks/admin-merge-gate.sh
mut $G vc "gate: the vend class is never asked" \
  '    if vend_pr_class; then' \
  '    if false; then'
mut $G vc "gate: a vend PR still owes the AUTH-CRITICAL security pass" \
  '  [ "${VEND_CLASS:-}" = 1 ] && { AC_DONE=1; return 0; }' \
  ''
mut $G vc "gate: the AUTH-CRITICAL waiver applies to a PR that is NOT class vend" \
  '  [ "${VEND_CLASS:-}" = 1 ] && { AC_DONE=1; return 0; }' \
  '  { AC_DONE=1; return 0; }'
mut $G vc "gate: a posted verdict block outranks the vend class (codex r1)" \
  "      VBLOCK=''; CBLOCK=''" \
  '      :'
# THE CLASSIFIER NEVER COMES FROM THE CALLER'S TREE (Vend 8.0 hotfix): each of
# these puts back the bug Referrals' codex found, in one caller. A change to the
# loader in ONE copy is caught by vend-class.test.sh T6 (the five are byte-identical).
mut $G vc "gate: the classifier is sourced from the gate's own directory again (the PR's tree)" \
  '  vend_class_trusted "$PROJ" "$mb" "$HEAD_SHA" "$CODEX_LOCAL_CLONE" "$lf"; rc=$?' \
  '  . "$HOOK_DIR/lib-vend-class.sh"; vend_class "$PROJ" "$mb" "$HEAD_SHA" "$CODEX_LOCAL_CLONE" "$lf"; rc=$?'
mut .claude/hooks/per-pr-reviewer.sh vc "reviewer: the classifier is sourced from the reviewer's own directory again" \
  '      if vend_class_trusted "$ROOT" "$VC_MB" "$2" "$CODEX_LOCAL_CLONE" "$VC_LF"; then' \
  '      if . "$HERE/lib-vend-class.sh" && vend_class "$ROOT" "$VC_MB" "$2" "$CODEX_LOCAL_CLONE" "$VC_LF"; then'
mut .claude/hooks/route-from-diff.sh vc "router: the classifier is sourced from the router's own directory again" \
  '     && vend_class_trusted . "$_vb" "$_vh" "$CODEX_LOCAL_CLONE"; then' \
  '     && . "$SCRIPT_DIR/lib-vend-class.sh" && vend_class . "$_vb" "$_vh" "$CODEX_LOCAL_CLONE"; then'
mut $G vc "gate: in mode=queue the hint names --squash again, a command the gate refuses (#957; G10)" \
  "    printf 'gh pr merge %s --auto --match-head-commit %s' \"\$1\" \"\${2:-<head sha>}\"" \
  "    printf 'gh pr merge %s --squash --match-head-commit %s' \"\$1\" \"\${2:-<head sha>}\""
mut $G vc "gate: a PR that is not class vend does not say why" \
  '        *) echo "[admin-merge-gate] PR $PR_ARG is not class vend: $VEND_WHY" >&2 ;;' \
  '        *) ;;'

# ── the create gate (pr-create-gate.sh 1.8, #940) ────────────────────────────
PCG=.claude/hooks/pr-create-gate.sh
mut $PCG vc "create gate: the vend class is never asked (the #940 gap itself; N1, N6)" \
  '  pc_vend "$h" && { VEND_SEEN=' \
  '  false && { VEND_SEEN='
mut $PCG vc "create gate: the classifier is sourced from the gate's own directory again (the PR's tree; T4c)" \
  '  if vend_class_trusted "$CWD" "$mb" "$1" "$CODEX_LOCAL_CLONE"; then' \
  '  if . "$HOOK_DIR/lib-vend-class.sh" && vend_class "$CWD" "$mb" "$1" "$CODEX_LOCAL_CLONE"; then'
mut $PCG vc "create gate: a head that is not class vend does not say why (N2, N3, N4)" \
  '${PC_VEND_WHY:+. The head changes .claude/vend-record.tsv but is NOT class vend, so its review is owed: $PC_VEND_WHY}' \
  ''
mut $PCG vc "create gate: any head that changes its vend record opens, whatever the classifier says (N2, N3)" \
  '  PC_VEND_WHY=${VEND_WHY:-the trusted classifier did not affirm the class}
  return 1' \
  '  return 0'

# ── per-pr-reviewer.sh ───────────────────────────────────────────────────────
R=.claude/hooks/per-pr-reviewer.sh
mut $R rev "reviewer: the file list is rename-blind again (gh pr diff --name-only)" \
  '  RG_FILES=$(pr_changed_paths "$PR") || RG_FILES=""' \
  '  RG_FILES=$(gh pr diff "$PR" --name-only 2>/dev/null || true)'
mut $R rev "reviewer: a short file list is trusted" \
  '  [ "$n" = "$want" ] || return 1' \
  '  true'
mut $R vc "reviewer: the vend class is never asked" \
  '      if vend_class_trusted "$ROOT" "$VC_MB" "$2" "$CODEX_LOCAL_CLONE" "$VC_LF"; then' \
  '      if false; then'

# ── route-from-diff.sh ───────────────────────────────────────────────────────
F=.claude/hooks/route-from-diff.sh
mut $F vc "router: a range is rename-blind again" \
  'diff --no-renames --name-only "$mode"' \
  'diff --name-only "$mode"'
mut $F vc "router: a vend range is never class vend" \
  '     && vend_class_trusted . "$_vb" "$_vh" "$CODEX_LOCAL_CLONE"; then' \
  '     && false; then'

# ── close-out's vend fact (closeout-inputs.sh 2.4, #856) ─────────────────────
CI=.claude/hooks/closeout-inputs.sh
mut $CI vc "closeout: the classifier is sourced from the helper's own directory again" \
  '  vend_class_trusted_at "$v" "$top" "$mb" "$head" "$vd/canon" "$lf"; rc=$?' \
  '  . "$HERE/lib-vend-class.sh"; vend_class "$top" "$mb" "$head" "$vd/canon" "$lf"; rc=$?'
mut $CI vc "closeout: a canon commit that was no longer the tip at the merge passes" \
  '      [[ "$sdate" > "$merged" ]] \' \
  '      true \'
mut $CI vc "closeout: a canon commit off canon main's first-parent line passes" \
  '    *) vend_no "canon commit $v is not on canon main'"'"'s first-parent line in the canon clone (git -C <clone> fetch origin)"; return ;;' \
  '    *) ;;'
mut $CI vc "closeout: an unmerged PR is judged as of a merge" \
  '  [ "$st" = MERGED ] || { vend_no' \
  '  true || { vend_no'
mut $CI vc "closeout: a fact for the canon commit the classifier did not affirm passes" \
  '  if [ "$rc" = 0 ] && [ "$VEND_CANON_SHA" = "$v" ]; then' \
  '  if true; then'
# The count's canonical form (#855): one copy loosened back to "not 0" (T9 and T6).
mut $G vc "gate: the loader accepts a zero-padded count again (00)" \
  "case \$_n in ''|*[!0-9]*|0*) false ;; *) true ;; esac; then" \
  "case \$_n in ''|*[!0-9]*|0) false ;; *) true ;; esac; then"

# ── THE CLONE IS CANON AND CURRENT (#849): each reverts one check, in all five loaders ──
mutall "loader: user-info may span a path again (https://attacker/@github.com/..., codex Critical; K8)" \
  "local u=\"\$1\" ch='[A-Za-z0-9._-]' re" \
  "local u=\"\$1\" ch='[^@]' re"
mutall "loader: user-info may be percent-encoded again (ssh://attacker.example%2F@github.com/..., codex fix-only Critical; K8, K8b)" \
  "local u=\"\$1\" ch='[A-Za-z0-9._-]' re" \
  "local u=\"\$1\" ch='[A-Za-z0-9._~%+-]' re"
mutall "loader: the scp form takes a password again (attacker.example:x@github.com:..., codex fix-only Critical; K8)" \
  're="^(${ch}+@)?github\.com:(.+)$"
  if [[ $u =~ $re ]]; then [ "${BASH_REMATCH[2]}" = "$CANON_ORIGIN" ]; return; fi' \
  're="^(${ch}+(:${ch}*)?@)?github\.com:(.+)$"
  if [[ $u =~ $re ]]; then [ "${BASH_REMATCH[3]}" = "$CANON_ORIGIN" ]; return; fi'
mutall "loader: a clone whose origin is not canon is trusted (K1, K1b, K2)" \
  '  canon__url "$_u" || { CANON_WHY=' \
  '  true || { CANON_WHY='
mutall "loader: a FETCH_HEAD of any age proves freshness (K3, K3c)" \
  '[ "$_a" -ge "$CANON_FRESH_SECS" ] ||' \
  'false ||'
mutall "loader: a FETCH_HEAD dated in the future proves freshness (K3e)" \
  ' || [ "$_a" -lt -60 ]; then' \
  '; then'
mutall "loader: the window is longer than ten minutes (K3c)" \
  'CANON_FRESH_SECS=600' \
  'CANON_FRESH_SECS=700'
mutall "loader: a FETCH_HEAD line at another commit proves origin/main (K4)" \
  '    [ "$_s" = "$CANON_TIP" ] || continue' \
  '    :'
mutall "loader: a FETCH_HEAD of another branch proves main (K5)" \
  '    case $_r in "$_p"*) canon__url "${_r#"$_p"}" && { _ok=1; break; } ;; esac' \
  '    canon__url "${_r##* of }" && { _ok=1; break; }'
mutall "loader: a FETCH_HEAD from another repository proves canon (K6)" \
  '    case $_r in "$_p"*) canon__url "${_r#"$_p"}" && { _ok=1; break; } ;; esac' \
  '    case $_r in "$_p"*) _ok=1; break ;; esac'
mutall "loader: the clone is never checked (the #849 gap itself)" \
  '  canon_clone_ok "$4" || { VEND_WHY="$CANON_WHY: not class vend"; return 1; }
  vend_class_trusted_at "$CANON_TIP" "$@"' \
  '  vend_class_trusted_at "$(git -C "$4" rev-parse -q --verify refs/remotes/origin/main 2>/dev/null)" "$@"'
mut $CI vc "closeout: the vend fact reads an unchecked clone's origin/main again (#849 item 2)" \
  '  canon_clone_ok "$CODEX_LOCAL_CLONE" || { vend_no "$CANON_WHY: not class vend"; return; }
  main=$CANON_TIP' \
  '  main=$(git -C "$CODEX_LOCAL_CLONE" rev-parse -q --verify '"'"'refs/remotes/origin/main^{commit}'"'"' 2>/dev/null | tr -d '"'"'\r'"'"')'

# ── THE OBJECT GRAPH IS GIT'S OWN, AND WHOLE (#909): each reverts one guard ─────
# The behaviour cases (X1-X7) are what kill these; X8 pins the guard's presence in
# every reader, so a mutant of a reader that no behaviour case drives dies on X8.
mut $CI vc "closeout: replace refs and grafts are honoured again (X3, X4)" \
  'unset GIT_REPLACE_REF_BASE
export GIT_NO_REPLACE_OBJECTS=1 GIT_GRAFT_FILE=/nonexistent/lettuce-no-grafts' \
  ':'
mut $L vc "lib: replace refs and grafts are honoured again (X2)" \
  '  unset GIT_REPLACE_REF_BASE
  export GIT_NO_REPLACE_OBJECTS=1 GIT_GRAFT_FILE=/nonexistent/lettuce-no-grafts' \
  '  :'
mut $CI vc "closeout: a shallow project clone is read (X5)" \
  '  [ "$(git rev-parse --is-shallow-repository 2>/dev/null)" = false ] \' \
  '  true \'
mut $CI vc "closeout: a shallow canon clone is read (X6)" \
  '  [ "$(git -C "$CODEX_LOCAL_CLONE" rev-parse --is-shallow-repository 2>/dev/null)" = false ] \' \
  '  true \'
mut $L vc "lib: a shallow project clone is classed (X5b)" \
  '  [ "$(git -C "$VC_P" rev-parse --is-shallow-repository 2>/dev/null)" = false ] \' \
  '  true \'
mut $L vc "lib: a shallow canon clone is classed (X6b)" \
  '  [ "$(git -C "$VC_C" rev-parse --is-shallow-repository 2>/dev/null)" = false ] \' \
  '  true \'
for rd in .claude/hooks/per-pr-reviewer.sh .claude/hooks/route-from-diff.sh .claude/hooks/records.sh .claude/hooks/pr-create-gate.sh; do
  mut $rd vc "${rd##*/}: replace refs and grafts are honoured again (X8)" \
    'unset GIT_REPLACE_REF_BASE
export GIT_NO_REPLACE_OBJECTS=1 GIT_GRAFT_FILE=/nonexistent/lettuce-no-grafts' \
    ':'
done

echo "vend-class mutants: $dead killed, $alive alive, $missed missed"
[ "$alive" -eq 0 ] && [ "$missed" -eq 0 ]
