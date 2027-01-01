#!/usr/bin/env bash
# Mutation battery for the evidence gate (admin-merge-gate.sh 1.17,
# route-from-diff.sh 1.5; LCX 1.9y, #638 PR B, #639). Each mutation reverts ONE
# rule — an evidence item, a hands-on rule, the AUTH-CRITICAL review, the trusted
# base — and evidence-gate.test.sh must go RED for every one. An ALIVE line is a
# rule no case pins.
#
# MUTANTS RUN AGAINST COPIES, NEVER THE LIVE HOOKS (#491): a fresh copy of the
# WHOLE hooks directory per mutation (a partial copy takes the degraded path),
# the suite pointed at it with EVIDENCE_HOOKS_DIR, and only the section that
# must kill it run (EVIDENCE_SECTIONS). The unmutated baseline runs every section.
#
# Not mutated here, stated: route_trusted's own fail-closed arm (no caller in this
# suite reaches it with unread rules; ui_scan does, and mutants-ludicrous.sh
# mutates it), the strict carry's own no-delta and merge-base preconditions
# (removing either still leaves no carry, for a different reason, so no case
# isolates them; the no-delta carry's rules are pinned in run.sh), and ho_scan's per-file
# "undecided" arm (ho_rows has already refused every rule grep cannot compile).
set -u
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)" || exit 1
HOOKS=.claude/hooks
SUITE="${EVIDENCE_MUTANT_SUITE:-$HOOKS/tests/evidence-gate.test.sh}"   # override: an anchor-only dry run
SP=$(mktemp -d)
trap 'rm -rf "$SP"' EXIT
trap 'exit 130' INT TERM HUP
dead=0; alive=0; missed=0

run_suite() { # run_suite <hooks-copy> [sections] -> the suite's failure count, or empty for NO RESULT
  EVIDENCE_HOOKS_DIR="$1" EVIDENCE_SECTIONS="${2:-}" bash "$SUITE" 2>&1 | grep -E '^evidence tests: [0-9]+ passed, [0-9]+ failed$' | tail -1 \
    | sed -E 's/.* ([0-9]+) failed$/\1/'
}
fresh_copy() { rm -rf "$SP/hooks"; mkdir -p "$SP/hooks"; cp -r "$HOOKS/." "$SP/hooks/"; }

if [ "${MUTANTS_SKIP_BASELINE:-0}" != 1 ]; then
  fresh_copy
  base=$(run_suite "$SP/hooks")
  if [ "$base" != 0 ]; then
    echo "FAIL: the suite is not GREEN on an unmutated copy (failures: ${base:-no result}) — the battery certifies nothing"
    exit 1
  fi
fi

mut() { # mut <file-under-hooks> <sections> <name> <old> <new> — <old> must occur exactly once
  local file="$1" secs="$2" name="$3" f
  case " ${MUTANTS_ONLY:-} " in "  ") ;; *" $secs "*) ;; *) return ;; esac
  case $name in *"${MUTANTS_MATCH:-}"*) ;; *) return ;; esac   # a name substring, for a targeted local run
  fresh_copy
  OLD="$4" NEW="$5" DST="$SP/hooks/$file" node -e '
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
  if case $file in *.sh) ! bash -n "$SP/hooks/$file" 2>/dev/null ;; *) false ;; esac; then
    echo "  MISS  $name  (the mutant does not parse — it would test nothing)"; missed=$((missed+1)); return
  fi
  f=$(run_suite "$SP/hooks" "$secs")
  if [ -z "$f" ]; then echo "  NO RESULT $name  — the suite printed no tally"; missed=$((missed+1))
  elif [ "$f" -gt 0 ]; then dead=$((dead+1)); echo "  killed $name ($f failing)"
  else echo "  ALIVE $name  — the suite stayed GREEN; this rule is pinned by no case"; alive=$((alive+1)); fi
}
G=admin-merge-gate.sh
R=route-from-diff.sh

# ── the evidence items (#638 §1, §3) ─────────────────────────────────────────
mut "$G" 2 "no Plan review section is accepted" \
  '    if ! has_text "$plan"; then miss="$miss' \
  '    if false; then miss="$miss'
mut "$G" 2 "a Plan review that is not a positive /autoplan record is accepted" \
  '    elif ! review_record "$plan" "$REC_PLAN"; then miss="$miss' \
  '    elif false; then miss="$miss'
mut "$G" 2 "a block with no executor line counts" \
  '    printf '"'"'%s\n'"'"' "$CBLOCK" | grep -Eq '"'"'^executor: codex-review\.js (1\.([4-9]|[1-9][0-9]+)|[2-9]\.[0-9]+|[1-9][0-9]+\.[0-9]+)(\.[0-9]+)?[[:space:]]*$'"'"' || miss="$miss' \
  '    true || miss="$miss'
mut "$G" 2 "any executor version counts (no 1.4 floor)" \
  '(1\.([4-9]|[1-9][0-9]+)|[2-9]\.[0-9]+|[1-9][0-9]+\.[0-9]+)(\.[0-9]+)?[[:space:]]*$' \
  '[0-9]+\.[0-9]+(\.[0-9]+)?[[:space:]]*$'
mut "$G" 2 "a patch executor version is no version (#654)" \
  '[1-9][0-9]+\.[0-9]+)(\.[0-9]+)?[[:space:]]*$' \
  '[1-9][0-9]+\.[0-9]+)[[:space:]]*$'
mut "$G" 2 "a block with no run id counts" \
  '    if [ -z "$run" ]; then miss="$miss' \
  '    if false; then miss="$miss'
mut "$G" 2 "a copied block (its run id twice) counts" \
  '      [ "$cmt" -le 1 ] || miss="$miss' \
  '      true || miss="$miss'
mut "$G" 2 "the copy counter wants the exact line again (trailing space dodges it, #654)" \
  'run_ids | grep -qxF -- "$run" && cmt=$((cmt + 1))' \
  'grep -qx "run: $run" && cmt=$((cmt + 1))'
mut "$G" 2 "an unpinned evidence-path merge is accepted (#654)" \
  '  [ "$INV_KIND" = P ] && [ "$MATCH_HEAD_N" = 1 ] || miss="$miss' \
  '  true || miss="$miss'
# The shape check has two arms since #420 (1.4's fields or 1.9's), three since
# #868 (2.6's fix-only shape); all go, so any field set counts — the same rule the
# single-arm anchor removed before.
mut "$G" 2 "a block with other fields counts" \
  '    [ "$shape" = "$EV_FIELDS" ] || [ "$shape" = "$EV_FIELDS_19" ] || { [ "$shape" = "$EV_FIELDS_26" ] && [ "$(cx_field "$CBLOCK" mode)" = fix-only ]; } || miss="$miss' \
  '    true || miss="$miss'
mut "$G" 2 "a block inside prose counts (#538)" \
  '    [ "$bare" = bare ] || miss="$miss' \
  '    true || miss="$miss'
mut "$G" 2 "a waived check counts as green CI" \
  '  [ "${CI_GREEN:-0}" = 1 ] || miss="$miss' \
  '  true || miss="$miss'
mut "$G" 2 "a head that is not the branch tip is accepted" \
  '        [ "$tip" = "$HEAD_SHA" ] || miss="$miss' \
  '        true || miss="$miss'
mut "$G" 2 "an unreadable branch tip reads as the head" \
  '      if gh_call api "repos/{owner}/{repo}/git/ref/heads/$head_ref" --jq .object.sha; then' \
  '      if true; then GH_OUT=$HEAD_SHA;'
mut "$G" 2 "a branch behind its base is accepted" \
  '        [ "$behind" = 0 ] || miss="$miss' \
  '        true || miss="$miss'
mut "$G" 2 "an unreadable comparison reads as up to date" \
  '      if gh_call api "repos/{owner}/{repo}/compare/$base_ref...$HEAD_SHA" --jq .behind_by; then' \
  '      if true; then GH_OUT=0;'
mut "$G" 2 "a cross-repository head is accepted" \
  '    if [ "$cross" != false ] || [ -z "$head_ref" ] || [ -z "$base_ref" ]; then miss="$miss' \
  '    if [ -z "$head_ref" ] || [ -z "$base_ref" ]; then miss="$miss'
mut "$G" 2 "no drift record is accepted" \
  '    [ "$found" = 1 ] || miss="$miss' \
  '    true || miss="$miss'
mut "$G" 2 "a drift line in a USER turn counts" \
  'select(.type == "assistant") | .message.content[]?' \
  '.message.content[]?'
mut "$G" 2 "a drift record for another head or PR counts" \
  '| select(. == $w)' \
  '| select(startswith($w[0:24]))'
mut "$G" 2 "the CHIP's own transcript is read for the drift record" \
  "  lin=\$(printf '%s\\n' \"\$DECL_OUT\" | sed -n 's/^conductor_lineage=//p' | head -1)" \
  "  lin=\$(printf '%s\\n' \"\$DECL_OUT\" | sed -n 's/^lineage=//p' | head -1)"
mut "$G" 3 "a 4th review round is within the cap" \
  '  if [ "${rounds:-0}" -gt 3 ]; then' \
  '  if [ "${rounds:-0}" -gt 4 ]; then'
mut "$G" 3 "the evidence path proceeds on an underivable class" \
  '  if [ -n "$why" ] && [ "${EVIDENCE_PATH:-0}" = 1 ]; then' \
  '  if false; then'
mut "$G" 3 "an edited verdict comment is accepted" \
  'select(.includesCreatedEdit == true)' \
  'select(.includesCreatedEdit == "never")'
# #420's full_round_cap carries the same counting line, so these two anchor on
# the evidence path's copy by the comment 1.32 (#868) put above it.
mut "$G" 3 "a base-merge re-verification counts as a review round" \
  '# here too, by the same test as the #420 cap (base_merge_reverify), and ONCE.
    if [ -n "$prev" ] && no_delta_carry "$prev" "$s"; then reverify=$((reverify + 1))' \
  '# here too, by the same test as the #420 cap (base_merge_reverify), and ONCE.
    if false; then reverify=$((reverify + 1))'
mut "$G" 3 "a head that changes the PR's own diff is a re-verification" \
  '# here too, by the same test as the #420 cap (base_merge_reverify), and ONCE.
    if [ -n "$prev" ] && no_delta_carry "$prev" "$s"; then reverify=$((reverify + 1))' \
  '# here too, by the same test as the #420 cap (base_merge_reverify), and ONCE.
    if [ -n "$prev" ]; then reverify=$((reverify + 1))'
mut "$G" 1 "an undefined check function is a pass (rc 127, carry on)" \
  '    declare -F "$_f" >/dev/null 2>&1 && continue' \
  '    continue'
mut "$G" 1 "the evidence path never runs (a trip-wire merges on inheritance alone)" \
  'if [ "$EVIDENCE_PATH" = 1 ]; then need_fns evidence_check md_section has_text review_record no_delta_carry rules_unmoved pure_merge_update strict_carry base_move_reverify bmr_merge_only cx_posted_at; evidence_check; fi' \
  ':'

# ── hands-on (#638 §1 (d), (e)) ──────────────────────────────────────────────
mut "$G" 4 "a trip-wire PR is never checked for hands-on classes" \
  '  [ -n "$TW_HIT" ] && ho_scan' \
  '  :'
mut "$G" 4 "a base table missing a class is accepted" \
  '    case $HO_HAVE in *" $c "*) ;; *) HO_WHY="the canon hands-on table at the PR base has no $c row"; return 1 ;; esac' \
  '    :'
mut "$G" 4 "a hands-on rule grep cannot compile is accepted" \
  "    printf 'x' | LC_ALL=C grep -qiE -- \"\$rx\" 2>/dev/null; [ \$? -le 1 ] || return 1" \
  '    :'
mut "$G" 4 "the hands-on table is read from the PR's working tree" \
  '  ho_rows "$T_HO" || {' \
  '  ho_rows "$(cat "$HOOK_DIR/hands-on.tsv")" || {'
mut "$G" 4 "a base with no hands-on table clears every file" \
  '    absent) HO_WHY="the PR base ($TRUSTED_SHA) has no .claude/hooks/hands-on.tsv"; return 1 ;;' \
  '    absent) return 0 ;;'
mut "$G" 4 "a fork's local hands-on rows are dropped" \
  '  ho_rows "$T_HO_LOCAL" || {' \
  '  : || {'
mut "$G" 4 "the benign list is not applied (codex r5 on #660)" \
  "HO_BENIGN='adobe|secretary|secretaries|secretarial|secretariat|dobby'" \
  "HO_BENIGN='never-a-benign-word'"
mut "$G" 4 "the benign words are unanchored again (codex r7 on #660)" \
  's#(^|[/_.$HO_TAB-])($HO_BENIGN)([/_.$HO_TAB-]|\$)#\1_\3#g; s#(^|[/_.$HO_TAB-])($HO_BENIGN)([/_.$HO_TAB-]|\$)#\1_\3#g' \
  's#($HO_BENIGN)#_#g'
mut "$G" 4 "the benign list swallows a real keyword (codex r5 on #660)" \
  "HO_BENIGN='adobe|secretary|secretaries|secretarial|secretariat|dobby'" \
  "HO_BENIGN='adobe|secretar[a-z]*|secretaries|secretarial|secretariat|dobby'"
mut hands-on.tsv 4 "the .github/workflows HARNESS row is gone (#654)" \
  '\.github/(workflows|actions)/	HARNESS' \
  '\.github/never-a-dir/	HARNESS'
mut hands-on.tsv 4 "a keyword row is word-bounded again (codex r5 on #660)" \
  'secret	SECRETS
credential' \
  '(^|[/_.-])secrets?([/_.-]|$)	SECRETS
credential'

# ── AUTH-CRITICAL (#638 §2) ──────────────────────────────────────────────────
mut "$G" 5 "the AUTH-CRITICAL check never runs" \
  'before its ledger write.
  need_fns auth_critical_check sec_review_on_head route_trusted trusted_prepare trusted_materialize
  auth_critical_check' \
  'before its ledger write.
  :'
mut "$G" 5 "a security review at high clears the floor" \
  '  [ "${T_VER[$last]}" = PASS ] && [ "$(effort_rank "$e")" -ge "$(effort_rank xhigh)" ] && return 0' \
  '  [ "${T_VER[$last]}" = PASS ] && [ "$(effort_rank "$e")" -ge "$(effort_rank high)" ] && return 0'
mut "$G" 5 "an older security PASS outlives a newer verdict on the head (codex r7 on #660)" \
  '      if [ -n "$e" ] && [ "$e" != none ]; then last=$i; fi' \
  '      if [ -n "$e" ] && [ "$e" != none ]; then [ "$last" -ge 0 ] || last=$i; fi'
mut "$G" 5 "on the evidence path a security review at high clears the floor (codex r1 on #660)" \
  '    if [ -n "$s" ] && [ "$s" = "$(lc "$HEAD_SHA")" ] && [ "$v" = PASS ]; then
      [ "$(effort_rank "$e")" -ge "$(effort_rank xhigh)" ] && return 0' \
  '    if [ -n "$s" ] && [ "$s" = "$(lc "$HEAD_SHA")" ] && [ "$v" = PASS ]; then
      [ "$(effort_rank "$e")" -ge "$(effort_rank high)" ] && return 0'
mut "$G" 5 "a security review on another head is accepted (no final-head pin)" \
  '    if [ "${T_SHA[$i]}" = "$HEAD_SHA" ]; then
      if [ -n "$e" ] && [ "$e" != none ]; then last=$i; fi' \
  '    if true; then
      if [ -n "$e" ] && [ "$e" != none ]; then last=$i; fi'
mut "$G" 5 "a security review in a BLOCK verdict counts (#654)" \
  '  [ "${T_VER[$last]}" = PASS ] && [ "$(effort_rank "$e")" -ge "$(effort_rank xhigh)" ] && return 0' \
  '  [ "$(effort_rank "$e")" -ge "$(effort_rank xhigh)" ] && return 0'
mut "$G" 5 "on the evidence path any counted block attests the security review (codex r1 on #660)" \
  '  if [ "${EVIDENCE_PATH:-0}" = 1 ]; then
    e=$(lc "$(printf' \
  '  if false; then
    e=$(lc "$(printf'
mut "$G" 5 "the rigor:none exemption ignores auth_critical (#654)" \
  ' && [ "$(printf '"'"'%s'"'"' "$EX_AC" | tr -d '"'"'\r'"'"')" = "false" ]; then' \
  '; then'
mut "$G" 5 "the class is read with the PR's own table" \
  'aj=$(printf '"'"'%s\n'"'"' "$files" | ROUTE_DIFF_FILE="$diff_f" route_trusted 2>/dev/null)' \
  'aj=$(printf '"'"'%s\n'"'"' "$files" | ROUTE_DIFF_FILE="$diff_f" bash "$ROUTER" --stdin 2>/dev/null)'
mut "$G" 5 "the diff's content never reaches the router (SECURITY DEFINER unseen)" \
  'ROUTE_DIFF_FILE="$diff_f" route_trusted 2>/dev/null)' \
  'route_trusted 2>/dev/null)'
mut "$G" 5 "an unreadable diff reads as no SECURITY DEFINER" \
  '  elif ! gh_call pr diff "$PR_ARG"; then why=' \
  '  elif ! gh_call pr diff "$PR_ARG" && false; then why='
mut "$G" 5 "a base router without the class reads as not critical" \
  '          *) why="the base router (older than route-from-diff 1.5?) does not report the AUTH-CRITICAL class" ;;' \
  '          *) return 0 ;;'
mut "$R" 5 "the AUTH-CRITICAL rows are dropped by the router" \
  '  if [ "$rt" = "AUTH-CRITICAL" ]; then AC_RX+=("$rx"); continue; fi
  # MONEY rows carry' \
  '  if [ "$rt" = "AUTH-CRITICAL" ]; then continue; fi
  # MONEY rows carry'
mut "$R" 5 "UI copy, styling and tests are not exempt" \
  '  rx_match "$AC_NONCRIT" "${MATCHFORM[$fidx]}" && continue' \
  '  :'
mut "$R" 5 "a component file is exempt again (codex r7 on #660)" \
  '  rx_match "$AC_NONCRIT" "${MATCHFORM[$fidx]}" && continue
  ac_files+=("$f")' \
  '  rx_match "$AC_NONCRIT" "${MATCHFORM[$fidx]}" && continue
  rx_match '"'"'\.(tsx|jsx|vue|svelte)$'"'"' "${MATCHFORM[$fidx]}" && continue
  ac_files+=("$f")'
mut "$R" 5 "a messages/ directory exempts its code, not only its catalogues (codex r7 on #660)" \
  '|(^|/)(locales?|i18n|messages|translations)/([^/]+/)*[^/]+\.(json|ya?ml|po|pot|properties|xliff|xlf|arb|strings|resx)$'"'"'' \
  '|(^|/)(locales?|i18n|messages|translations)/'"'"''
mut "$R" 5 "html is exempt as styling again (codex r7 on #660)" \
  '\.(css|scss|sass|less|styl|svg|png|jpe?g|gif|webp|ico)$' \
  '\.(css|scss|sass|less|styl|svg|png|jpe?g|gif|webp|ico|html?)$'
mut route-table.tsv 5 "the signature-verification row is gone (#654)" \
  '(^|[/_.-])(signatures?|sig[-_]?verif(y|ies|iers?|ications?))([/_.-]|$)	AUTH-CRITICAL	full	true' \
  '(^|[/_.-])never-a-token([/_.-]|$)	AUTH-CRITICAL	full	true'
mut route-table.tsv 5 "the noun-first verifier row is gone (codex r1 on #660)" \
  '(^|[/_.-])(webhooks?|tokens?|jwts?|hmacs?|sigs?|otps?|totp)[-_]?verif(y|ies|iers?|ications?)([/_.-]|$)	AUTH-CRITICAL	full	true' \
  '(^|[/_.-])never-a-token([/_.-]|$)	AUTH-CRITICAL	full	true'
mut route-table.tsv 5 "the token-provider row is gone (#654)" \
  '(^|[/_.-])tokens?[-_]?(providers?|stores?|storage|managers?|services?|refresh(ers?|es)?|caches?|handlers?|utils?|helpers?|contexts?)([/_.-]|$)	AUTH-CRITICAL	full	true' \
  '(^|[/_.-])never-a-token([/_.-]|$)	AUTH-CRITICAL	full	true'
mut "$R" 5 "docs are not exempt" \
  '  if [ "${DOCF[$fidx]-}" = 1 ] && [ "${EXEMPTF[$fidx]-}" != 1 ]; then continue; fi' \
  '  :'
mut "$R" 5 "a git-quoted .sql path is never SQL" \
  '                 sq = (esc || tolower(o)' \
  '                 sq = (tolower(o)'
mut "$R" 5 "a deleted .sql file's removed lines are not seen" \
  '                 sq = (esc || tolower(o) ~ /\.sql$/ || tolower(n) ~ /\.sql$/); next }' \
  '                 sq = (esc || tolower(n) ~ /\.sql$/); next }'
mut "$R" 5 "an added SECURITY DEFINER line is not seen" \
  'l ~ /security[ \t]+(definer|invoker)|' \
  'l ~ /never-a-match-xyz|'

# ── the strict carry: review before the PR (1.19, #664) ─────────────────────
# It carries the MAIN verdict on the evidence path (item 4) only. The security
# review never carries (Charles, 2026-11-11, after codex r6 on #689).
mut "$G" 7 "the strict carry ignores a base change to the PR's own files" "$(cat <<'EOM'
  [ -z "$hit" ] || { SC_WHY="what the head picked up from $ND_BASE touches the PR's own files: $hit"; return 1; }
EOM
)" '  :'
mut "$G" 7 "the strict carry takes AUTH-CRITICAL base code" "$(cat <<'EOM'
    true) SC_WHY="what the head picked up from $ND_BASE is itself AUTH-CRITICAL"; return 1 ;;
EOM
)" "$(cat <<'EOM'
    true) return 0 ;;
EOM
)"
mut "$G" 7 "the strict carry takes a rebased or cherry-picked copy" \
  '  pure_merge_update "$reviewed" "$head" "$ND_BASE" || {' \
  '  true || {'
mut "$G" 7 "the strict carry's delta honours diff.ignoreSubmodules" \
  'diff --name-only --no-renames --no-ext-diff --ignore-submodules=none "$mo" "$mn" -- 2>' \
  'diff --name-only --no-renames --no-ext-diff "$mo" "$mn" -- 2>'
mut "$G" 7 "the strict carry's delta diff honours a -diff attribute" \
  'diff -U3 --text --no-renames --no-color --no-ext-diff --no-textconv --ignore-submodules=none --submodule=short "$mo" "$mn"' \
  'diff -U3 --no-renames --no-color --no-ext-diff --no-textconv --ignore-submodules=none --submodule=short "$mo" "$mn"'
mut "$G" 7 "the strict carry's delta diff hides an exact rename's content" \
  'diff -U3 --text --no-renames --no-color --no-ext-diff --no-textconv --ignore-submodules=none --submodule=short "$mo" "$mn"' \
  'diff -U3 --text -M --no-color --no-ext-diff --no-textconv --ignore-submodules=none --submodule=short "$mo" "$mn"'
mut "$G" 7 "evidence (4) takes the looser no-delta carry" \
  '      if strict_carry "$CX_SHA" "$HEAD_SHA"; then' \
  '      if no_delta_carry "$CX_SHA" "$HEAD_SHA"; then'
mut "$G" 7 "evidence (4) never carries (the 1.18 rule)" \
  '      if strict_carry "$CX_SHA" "$HEAD_SHA"; then' \
  '      if false; then'
# The rules did not move (#664, codex r6 on #689): no carry, LC-8 or strict,
# across a base merge that changed the gate's routing rules. The body moved to
# lib-verdict-carry.sh (vc_rules_unmoved) in #800 PR A; the gate sources it.
mut lib-verdict-carry.sh "5 7" "a carry survives a base merge that changed the routing rules" \
  '  [ -z "$ch" ]
}' \
  '  true
}'
# The security review is pinned to the head again (the 1.18 rule, restored).
mut "$G" "5 7" "the security review carries from an off-head xhigh PASS (the dropped carry)" \
  '    elif [ "$v" = PASS ] && [ "$(effort_rank "$e")" -ge "$(effort_rank xhigh)" ]; then
      SR_OTHER=$s
    fi' \
  '    elif [ "$v" = PASS ] && [ "$(effort_rank "$e")" -ge "$(effort_rank xhigh)" ]; then
      return 0
    fi'
mut "$G" 5 "the security review carries off the evidence path from any xhigh PASS (the dropped carry)" \
  '      # a PASS on ANOTHER head only: a BLOCK'"'"'s review is no stale review (codex r3 on #660)
      SR_OTHER=${T_SHA[$i]}' \
  '      # a PASS on ANOTHER head only: a BLOCK'"'"'s review is no stale review (codex r3 on #660)
      return 0'
# Renames hide content in GitHub's diff (codex r6 on #689).
mut "$G" 5 "the AUTH-CRITICAL check reads no renamed file's content" \
  '    elif ! rn_t=$(rename_content "$diff_t"); then' \
  '    elif ! rn_t=; then'
# Attributes hide content in GitHub's diff too (codex on the main port of #689).
mut "$G" 5 "an attribute-hidden file's content is not read" \
  '  case $'"'"'\n'"'"'"$1" in *$'"'"'\nBinary files '"'"'*) bin=1 ;; esac' \
  '  :'
# ...and the local checkout's own attributes must not hide it again (fix-only on cbc177d).
mut "$G" 5 "the attribute-hidden diff honours local attributes" \
  '    git -C "$PROJ" --attr-source="$GATE_EMPTY_TREE" -c core.attributesFile=/dev/null \
      diff -U3' \
  '    git -C "$PROJ" \
      diff -U3'
mut "$G" 5 "a rename whose head cannot be read is no rename" \
  '  git -C "$PROJ" cat-file -e "${HEAD_SHA}^{commit}" 2>/dev/null || return 1
  mb=' \
  '  git -C "$PROJ" cat-file -e "${HEAD_SHA}^{commit}" 2>/dev/null || return 0
  mb='

# ── the trusted base (#639) ──────────────────────────────────────────────────
mut "$G" 6 "an inherited TRUSTED_RUN_DIR reaches the EXIT trap's rm -rf" \
  "# exists; only trusted_open ever sets it, to a dir mktemp just made.
TRUSTED_RUN_DIR=''" \
  "# exists; only trusted_open ever sets it, to a dir mktemp just made.
:"
mut "$G" 6 "a base this clone lacks is never fetched" \
  '    git -C "$PROJ" fetch -q --no-tags origin "$oid" >/dev/null 2>&1' \
  '    :'
mut "$G" 6 "the local origin/main is read instead of the PR's base" \
  "  oid=\$(lc \"\$(printf '%s' \"\$GH_OUT\" | tr -d '\\r\\n')\")" \
  '  oid=$(git -C "$PROJ" rev-parse origin/main)'
mut "$G" 6 "unread trusted rules fall back to the working-tree hands-on table" \
  '  [ "$TRUSTED_OK" = 1 ] || { HO_WHY="the rules at the PR base could not be read: $TRUSTED_WHY"; return 1; }' \
  '  [ "$TRUSTED_OK" = 1 ] || { T_HO=$(cat "$HOOK_DIR/hands-on.tsv"); T_HO_STATE=main; }'

# ── #706 (1.21): a codex:false full round anchors nothing and is not a round ──
mut "$G" 8 "a codex:false full round anchors a fix-only check (#706)" \
  '    # resolving a BLOCK round is what a fix-only check is for.
    [ "$(cx_field "$blk" codex)" = true ] || continue' \
  '    # resolving a BLOCK round is what a fix-only check is for.
    :'
mut "$G" 8 "full_round_cap counts a codex:false full round (#706 (a))" \
  "    # forces is the PR's first full round, not a second one.
    [ \"\$(cx_field \"\$blk\" codex)\" = true ] || continue" \
  "    # forces is the PR's first full round, not a second one.
    :"

# ── #868 (1.32): a full round after a base merge re-verifies; the same base does not ──
mut "$G" 8 "the #420 cap ignores a base-merge re-verification (#868)" \
  '    elif [ -n "$prev" ] && [ "$bmr" = 0 ] && base_merge_reverify "$prev" "$s" "$blk"; then' \
  '    elif false; then'
mut "$G" 8 "the #420 cap frees every base-merge re-verification (#868, codex r1 High)" \
  'base_merge_reverify "$prev" "$s" "$blk"; then reverify=$((reverify + 1)); bmr=1' \
  'base_merge_reverify "$prev" "$s" "$blk"; then reverify=$((reverify + 1)); bmr=0'
mut "$G" 8 "the evidence cap ignores a base-merge re-verification (#868)" \
  '    elif [ -n "$prev" ] && [ "$bmr" = 0 ] && base_merge_reverify "$prev" "$s" "$(printf' \
  '    elif false && base_merge_reverify "$prev" "$s" "$(printf'
mut "$G" 8 "any second full round re-verifies, the base unmoved (#868 keeps #420)" \
  '  [ "$mp" != "$mh" ] || return 1' \
  '  :'
mut "$G" 8 "a round after a base merge re-verifies from any start (#868)" \
  '  [ "$from" = "$mh" ] || return 1' \
  '  :'
mut "$G" 8 "a fix-only check's merged-base is not checked (#868, fix-only 2 High)" \
  '  if [ -n "$mb" ]; then' \
  '  if false; then'
mut "$G" 8 "a merged base off the PR's base passes (#868)" \
  '       || ! git -C "$PROJ" merge-base --is-ancestor "$mb" "$BMR_OID" 2>/dev/null \' \
  '       || false \'
mut "$G" 8 "a merged base holding the full-round head passes (#868)" \
  '       || [ "$holds" != 1 ]; then' \
  '       || false; then'
mut "$G" 8 "an is-ancestor ERROR reads as not holding the full-round head (#868 r7 Medium)" \
  '       || [ "$holds" != 1 ]; then' \
  '       || [ "$holds" = 0 ]; then'
mut "$G" 8 "the gate honours replacement refs and grafts (#868 r7 High)" \
  'export GIT_NO_REPLACE_OBJECTS=1 GIT_GRAFT_FILE=/nonexistent/lettuce-no-grafts' \
  ':'
mut "$G" 8 "a shallow clone's ancestry is trusted (#868 r7)" \
  '       || [ "$(git -C "$PROJ" rev-parse --is-shallow-repository 2>/dev/null)" != false ] \' \
  '       || false \'
mut "$G" 8 "the evidence path takes the 2.6 shape on a full block (#868)" \
  '{ [ "$shape" = "$EV_FIELDS_26" ] && [ "$(cx_field "$CBLOCK" mode)" = fix-only ]; }' \
  '{ [ "$shape" = "$EV_FIELDS_26" ]; }'
mut "$G" 8 "the PR base is taken from the environment (#868, fix-only 5 High)" \
  "BMR_BASE=''; BMR_OID=''; BMR_READ=0" \
  ': "${BMR_BASE:=}" "${BMR_OID:=}" "${BMR_READ:=0}"'
mut "$G" 8 "the merged base is checked against the local remote-tracking ref (#868)" \
  'merge-base --is-ancestor "$mb" "$BMR_OID"' \
  'merge-base --is-ancestor "$mb" "refs/remotes/origin/$BMR_BASE"'
mut "$G" 8 "a base merge that went backwards re-verifies (#868)" \
  '  git -C "$PROJ" merge-base --is-ancestor "$mp" "$mh" 2>/dev/null || return 1' \
  '  :'

# ── #904 (1.34): each REAL base move earns a re-verification of a PASS on unchanged content ──
# Not mutated, stated: bmr_merge_only's CHANGELOG-only conflict list, its second-
# parent-on-the-base check and its attribute neutralising (empty --attr-source, no
# info/attributes). Each backs the tree comparison mutated below: a merge-tree
# result with any other conflict, or across a non-base parent, still has to equal
# the committed tree, so no case isolates them; they stay as defence in depth.
mut "$G" 8 "the #420 cap ignores a re-verification after a second base move (#904, Referrals #386)" \
  '    elif [ -n "$prev" ] && base_move_reverify "$i" "$s" "$blk"; then' \
  '    elif false; then'
mut "$G" 8 "the evidence cap ignores a re-verification after a second base move (#904)" \
  '    elif [ -n "$prev" ] && base_move_reverify "$i" "$s" "$(printf' \
  '    elif false && base_move_reverify "$i" "$s" "$(printf'
mut "$G" 8 "a re-verification frees a round after a BLOCK: a re-roll (#904)" \
  '  [ "$j" -ge 0 ] && [ "${T_VER[$j]}" = PASS ] || return 1' \
  '  [ "$j" -ge 0 ] || return 1'
mut "$G" 8 "#904's allowance covers a round with NEW commits (#420 must still apply)" \
  '  extra=$(git -C "$PROJ" rev-list --no-merges "$c..$head" "^$BMR_OID" -- 2>/dev/null) || return 1
  [ -z "$extra" ] || return 1' \
  '  extra=$(git -C "$PROJ" rev-list --no-merges "$c..$head" "^$BMR_OID" -- 2>/dev/null) || return 1
  :'
mut "$G" 8 "#904's allowance covers a hand-resolved base merge (its tree is not git's)" \
  '    [ -n "$t" ] && [ "$t" = "$(git -C "$PROJ" rev-parse "${m}^{tree}" 2>/dev/null)" ] || return 1' \
  '    :'
mut "$G" 8 "the CHANGELOG.md conflict is not resolved as the union (#904's allowance refuses a real base merge)" \
  '      t=$( { git -C "$PROJ" ls-tree "$t" | awk' \
  '      : $( { git -C "$PROJ" ls-tree "$t" | awk'
mut "$G" 8 "a base commit that landed before the PASS counts as a move after it (#904; the #868 r1 re-roll)" \
  '  [ "$mt" -gt "$tc" ] || return 1' \
  '  :'
mut "$G" 8 "a merged base off the base's first-parent line proves a move (#904)" \
  '  git -C "$PROJ" rev-list --first-parent "$BMR_OID" 2>/dev/null | tr -d '"'"'\r'"'"' | grep -qxF -- "$mh" || return 1' \
  '  :'
mut "$G" 8 "an unreadable posting time reads as the epoch (#904 fails open)" \
  '  tc=$(cx_posted_at "${T_IDX[$j]}") || return 1' \
  '  tc=$(cx_posted_at "${T_IDX[$j]}") || tc=0'
mut "$G" 8 "the posting times are taken from the environment (#904)" \
  "CX_AT_READ=0; CX_AT=''" \
  ': "${CX_AT_READ:=0}" "${CX_AT:=}"'
mut "$G" 8 "a #904 round re-verifies from any start (#904)" \
  '  [ "$mh" = "$from" ] || return 1' \
  '  :'

echo "evidence mutants: $dead killed, $alive alive, $missed missed"
[ "$alive" -eq 0 ] && [ "$missed" -eq 0 ]
