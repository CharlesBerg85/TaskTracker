#!/usr/bin/env bash
# Mutation battery for ludicrous mode (#495, LCX 1.7x). Each mutation reverts ONE
# decision of the ludicrous path, the sweep ledger or its guard, and
# ludicrous.test.sh must go RED for every one. An ALIVE line is a decision no
# case pins.
#
# MUTANTS RUN AGAINST COPIES, NEVER THE LIVE HOOKS (#491). Each mutation is
# applied to a fresh copy of the WHOLE hooks directory (a partial copy loses
# lib-hook-input.sh and takes the degraded path: guard-copies-run-degraded), and
# the suite is pointed at that copy with LUD_HOOKS_DIR. The hooks this checkout
# runs are never written, so a killed battery cannot leave a mutant live in the
# tree (OBS-195).
set -u
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)" || exit 1
HOOKS=.claude/hooks
SUITE="${LUD_MUTANT_SUITE:-$HOOKS/tests/ludicrous.test.sh}"   # override: an anchor-only dry run
SP=$(mktemp -d)
trap 'rm -rf "$SP"' EXIT
trap 'exit 130' INT TERM HUP
dead=0; alive=0; missed=0

# run_suite <hooks-copy> -> the suite's own failure count, or empty for NO RESULT
run_suite() {
  LUD_HOOKS_DIR="$1" bash "$SUITE" 2>&1 | grep -E '^ludicrous tests: [0-9]+ passed, [0-9]+ failed$' | tail -1 \
    | sed -E 's/.* ([0-9]+) failed$/\1/'
}
fresh_copy() { rm -rf "$SP/hooks"; mkdir -p "$SP/hooks"; cp -r "$HOOKS/." "$SP/hooks/"; }

fresh_copy
base=$(run_suite "$SP/hooks")
if [ "$base" != 0 ]; then
  echo "FAIL: the suite is not GREEN on an unmutated copy (failures: ${base:-no result}) — the battery certifies nothing"
  exit 1
fi

# mut <file-under-hooks> <name> <old> <new> [<old2> <new2>] — each <old> must occur
# exactly once. The optional second pair (#676) takes down a SECOND wall in the
# same mutant: a check that stands behind another one can only be pinned with
# the one in front of it removed, and an ALIVE line there is still a real gap.
mut() {
  local file="$1" name="$2" f
  fresh_copy
  OLD="$3" NEW="$4" OLD2="${5:-}" NEW2="${6:-}" DST="$SP/hooks/$file" node -e '
    const fs=require("fs");
    let s=fs.readFileSync(process.env.DST,"utf8");
    const pairs=[[process.env.OLD,process.env.NEW]];
    if(process.env.OLD2){pairs.push([process.env.OLD2,process.env.NEW2]);}
    for(const [o,nw] of pairs){
      const n=s.split(o).length-1;
      if(n!==1){process.exit(3);}
      const out=s.split(o).join(nw);
      if(out===s){process.exit(4);}
      s=out;
    }
    fs.writeFileSync(process.env.DST,s);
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
D=declaration.sh

# ── the declaration ──────────────────────────────────────────────────────────
mut "$D" "ludicrous is not a declared mode" \
  "DECL_MODES='solo-dev|full-send|bug-bash|e2e|end-to-end|ludicrous'" \
  "DECL_MODES='solo-dev|full-send|bug-bash|e2e|end-to-end'"
# ── the gate's ludicrous path, one condition at a time ───────────────────────
mut "$G" "any title takes the ludicrous path" \
  "case \$LUD_TITLE in '[ludicrous]'*) ludicrous_path ;; esac" \
  "ludicrous_path"
mut "$G" "the ludicrous path is never taken" \
  "case \$LUD_TITLE in '[ludicrous]'*) ludicrous_path ;; esac" \
  ":"
mut "$G" "--admin allowed" \
  '[ "$ADMIN" = 0 ] || lud_refuse' \
  'true || lud_refuse'
mut "$G" "an extra flag allowed" \
  "      *) lud_refuse \"'\$tok' is not part of a bare ludicrous merge" \
  "      *) : \"'\$tok' is not part of a bare ludicrous merge"
mut "$G" "no --squash required" \
  '[ "$ntok" = 2 ] && printf' \
  'true || printf'
mut "$G" "a REST merge allowed" \
  '[ "$INV_KIND" = P ] || lud_refuse' \
  'true || lud_refuse'
mut "$G" "no declaration required" \
  'if [ "$drc" -ne 0 ]; then' \
  'if false; then'
mut "$G" "any declared mode waives the review" \
  '[ "$dmode" = ludicrous ] || lud_refuse' \
  'true || lud_refuse'
mut "$G" "no Review owed section required" \
  'has_text "$owed" || lud_refuse' \
  'true || lud_refuse'
mut "$G" "no UI section required" \
  '  has_text "$ui" && return 0' \
  '  return 0'
mut "$G" "a heading does not end a section" \
  '    /^[[:space:]]*#/ || /^[[:space:]>*_-]*(\*\*|__)[^*_]+:' \
  '    /^NEVER-A-LINE$/ || /^[[:space:]>*_-]*(\*\*|__)[^*_]+:'
mut "$G" "a plain label line does not end a section" \
  'if (index(t2, "review owed") == 1 || index(t2, "how to test in the ui") == 1 || index(t2, "no ui surface") == 1) exit' \
  'if (0) exit'
mut "$G" "CI green not required" \
  '[ "${CI_GREEN:-0}" = 1 ] || lud_refuse' \
  'true || lud_refuse'
mut "$G" "a ci-waiver counts as green" \
  '  [ -z "$BAD" ] && [ "$HAS_PASS" = 1 ] && CI_GREEN=1' \
  '  [ -z "$UNWAIVED" ] && [ "$HAS_PASS" = 1 ] && CI_GREEN=1'
mut "$G" "no trip-wire scan on the ludicrous path" \
  '  # (f) no trip-wire, whoever declared
  tw_scan' \
  '  # (f) no trip-wire, whoever declared
  TW_HIT='"''"
# LCX 1.8b: the head is re-read before the ledger, and --match-head-commit is the
# one extra flag, with its value consumed.
mut "$G" "CI_GREEN does not need a pass (all-skipped + waiver is green)" \
  '  [ -z "$BAD" ] && [ "$HAS_PASS" = 1 ] && CI_GREEN=1' \
  '  [ -z "$BAD" ] && CI_GREEN=1'
# 1.18 (#654) put the AUTH-CRITICAL check between the comment and the recheck, so
# both mutants anchor on the call pair itself (the universal call is followed by
# a blank line, not by head_recheck).
mut "$G" "the ludicrous path does not recheck the head before ledgering" \
  '  auth_critical_check
  head_recheck
  head=$HEAD_SHA' \
  '  auth_critical_check
  :
  head=$HEAD_SHA'
mut "$G" "the ludicrous path ledgers an AUTH-CRITICAL PR without its security review (#654)" \
  '  auth_critical_check
  head_recheck
  head=$HEAD_SHA' \
  '  :
  head_recheck
  head=$HEAD_SHA'
mut "$G" "--match-head-commit is refused on the ludicrous path" \
  '      --match-head-commit) mhv=1; continue ;;' \
  '      --match-head-commit) ;;'
mut "$G" "the --match-head-commit value is counted as a token" \
  '    if [ "$mhv" = 1 ]; then mhv=0; continue; fi   # the value of --match-head-commit' \
  '    mhv=0'
# ── the two reviews ludicrous keeps, recorded (#626, #534; run records #631) ──
mut "$G" "no Plan review section required" \
  'has_text "$plan" || lud_refuse' \
  'true || lud_refuse'
mut "$G" "the plan run record is not checked" \
  '    || lud_refuse "the \"Plan review:\" section is not a run record' \
  '    || : "the \"Plan review:\" section is not a run record'
mut "$G" "a plan result outside the closed set is accepted" \
  'REC_PLAN="^/autoplan${REVIEW_SEP}(clean|narrowed|revised)${REVIEW_SEP}' \
  'REC_PLAN="^/autoplan${REVIEW_SEP}[^[:space:]]+${REVIEW_SEP}'
mut "$G" "the plan run reference is optional" \
  '(clean|narrowed|revised)${REVIEW_SEP}${REVIEW_REF}\$"' \
  '(clean|narrowed|revised)(${REVIEW_SEP}${REVIEW_REF})?\$"'
mut "$G" "text may follow the plan run reference" \
  '(clean|narrowed|revised)${REVIEW_SEP}${REVIEW_REF}\$"' \
  '(clean|narrowed|revised)${REVIEW_SEP}${REVIEW_REF}"'
mut "$G" "the record need not START with the skill" \
  'REC_PLAN="^/autoplan${REVIEW_SEP}' \
  'REC_PLAN="/autoplan${REVIEW_SEP}'
mut "$G" "a run id needs no digit" \
  "run[[:space:]]+([0-9][a-z0-9.-]*|[a-z][a-z0-9.-]*[0-9][a-z0-9.-]*))'" \
  "run[[:space:]]+[a-z0-9][a-z0-9.-]*)'"
mut "$G" "any reference shape counts" \
  "REVIEW_REF='(https?://[^[:space:]]+|run" \
  "REVIEW_REF='([^[:space:]]+|run"
mut "$G" "only the first line of a section is checked" \
  "REC_BAD=\$(printf '%s\\n' \"\$norm\" | LC_ALL=C grep -Ev -- \"\$2\" | head -1)" \
  "REC_BAD=\$(printf '%s\\n' \"\$norm\" | head -1 | LC_ALL=C grep -Ev -- \"\$2\")"
mut "$G" "an empty section is a record" \
  '  [ -n "$norm" ] && [ -z "$REC_BAD" ]' \
  '  [ -z "$REC_BAD" ]'
mut "$G" "the entry-skill fallback needs no link" \
  'unavailable${REVIEW_SEP}(https?://[^[:space:]]+|#[0-9]+|[a-z0-9._-]+(/[a-z0-9._-]+)+)\$"' \
  'unavailable${REVIEW_SEP}.+\$"'
mut "$G" "text may follow the entry-skill fallback link" \
  'unavailable${REVIEW_SEP}(https?://[^[:space:]]+|#[0-9]+|[a-z0-9._-]+(/[a-z0-9._-]+)+)\$"' \
  'unavailable${REVIEW_SEP}(https?://[^[:space:]]+|#[0-9]+|[a-z0-9._-]+(/[a-z0-9._-]+)+)"'
mut "$G" "the entry-skill fallback is not accepted" \
  'review_record "$plan" "$REC_FALLBACK"; }' \
  'false; }'
mut "$G" "a plan section may mix run records and the fallback" \
  'review_record "$plan" "$REC_PLAN" || { pbad=$REC_BAD; review_record "$plan" "$REC_FALLBACK"; }' \
  'review_record "$plan" "($REC_PLAN)|($REC_FALLBACK)" || { pbad=$REC_BAD; false; }'
mut "$G" "emphasis is stripped anywhere in a record line" \
  '      n = split(l, w, /[[:space:]]+/); l = ""' \
  '      gsub(/[`*_]/, "", l); n = split(l, w, /[[:space:]]+/); l = ""'
mut "$G" "the new labels do not end a section" \
  '    { if (t2 ~ /^(plan|design) review[*_[:space:]]*(:|$)/) exit }' \
  '    { }'
mut "$G" "prose that starts with a label word ends a section" \
  '    { if (t2 ~ /^(plan|design) review[*_[:space:]]*(:|$)/) exit }' \
  '    { if (t2 ~ /^(plan|design) review/) exit }'
mut "$G" "no Design review required, UI or not" \
  '  [ -n "$UI_HIT" ] || return 0' \
  '  return 0'
mut "$G" "the design run record is not checked" \
  '    || lud_refuse "the diff touches UI and the \"Design review:\" section is not a run record' \
  '    || : "the diff touches UI and the \"Design review:\" section is not a run record'
mut "$G" "a design result other than clean is accepted" \
  'REC_DESIGN="^/design-review${REVIEW_SEP}clean${REVIEW_SEP}' \
  'REC_DESIGN="^/design-review${REVIEW_SEP}[a-z]+${REVIEW_SEP}'
mut "$G" "a UI FEATURE union reads as no UI" \
  '    "UI FEATURE")
      UI_HIT="' \
  '    "UI FEATURE") return ;; "NEVER-A-ROUTE")
      UI_HIT="'
mut "$G" "a union above UI is never settled file by file" \
  '    "TYPO/DOC"|"STANDARD FEATURE") trusted_close; return ;;' \
  '    *) trusted_close; return ;;'
mut "$G" "the per-file pass does not see a UI file" \
  "      *'\"route\":\"UI FEATURE\"'*) UI_HIT=\"\$UI_HIT" \
  "      *'\"route\":\"NEVER-A-ROUTE\"'*) UI_HIT=\"\$UI_HIT"
mut "$G" "an unreadable file list reads as no UI" \
  '  (the changed files could not be read and routed, so none can be cleared of UI)"; return' \
  '  (the changed files could not be read and routed, so none can be cleared of UI)"; UI_HIT=""; return'
# ── ui_scan reads the PR BASE's rules (#631, #639; LMZ fork patch F9) ────────
mut "$G" "the UI union reads the PR's working-tree rules" \
  "  if uj=\$(printf '%s\\n' \"\$files\" | route_trusted 2>/dev/null); then" \
  "  if uj=\$(printf '%s\\n' \"\$files\" | bash \"\$ROUTER\" --stdin 2>/dev/null); then"
mut "$G" "the per-file UI pass reads the PR's working-tree rules" \
  "    fj=\$(printf '%s\\n' \"\$f\" | route_trusted 2>/dev/null)" \
  "    fj=\$(printf '%s\\n' \"\$f\" | bash \"\$ROUTER\" --stdin 2>/dev/null)"
mut "$G" "a fallback path may not hold an underscore" \
  '|#[0-9]+|[a-z0-9._-]+(/[a-z0-9._-]+)+)\$"' \
  '|#[0-9]+|[a-z0-9.-]+(/[a-z0-9.-]+)+)\$"'
mut "$G" "a trusted local table that cannot be read counts as absent" \
  '    t_show .claude/route-table.local.tsv T_LOCAL || { TRUSTED_WHY="the local route table base $oid lists could not be read"; return 0; } ;;' \
  '    t_show .claude/route-table.local.tsv T_LOCAL || : ;;'
mut "$G" "a trusted route table that cannot be read is skipped" \
  '  t_show .claude/hooks/route-table.tsv T_TABLE && [ -n "$T_TABLE" ] || { TRUSTED_WHY="the route table at base $oid could not be read"; return 0; }' \
  '  t_show .claude/hooks/route-table.tsv T_TABLE || T_TABLE=$(cat "$HOOK_DIR/route-table.tsv")'
mut "$G" "the trusted copy is run against the PR's table" \
  'out=$(ROUTE_TABLE="$d/table.tsv" ROUTE_TABLE_LOCAL="$d/local.tsv" bash "$d/hooks/router.sh" --stdin 2>/dev/null)' \
  'out=$(bash "$ROUTER" --stdin 2>/dev/null)'
mut "$G" "with no trusted base, the PR's working-tree rules decide (#639 (b))" \
  "  if [ \"\$TRUSTED_OK\" != 1 ]; then cat >/dev/null; printf '%s' \"\$unres\"; return 0; fi" \
  '  if [ "$TRUSTED_OK" != 1 ]; then bash "$ROUTER" --stdin 2>/dev/null; return; fi'
# ── row 4 on a UI diff and on the rigor-none branch (#630) ───────────────────
mut "$G" "\"No UI surface\" stands in for the UI section on a UI diff" \
  '  lud_ui_test "$body" "$UI_HIT"' \
  '  lud_ui_test "$body"'
mut "$G" "a rigor-none [ludicrous] PR skips row 4" \
  '        lud_ui_test "$GH_OUT"' \
  '        :'
mut "$G" "a rigor-none [ludicrous] PR skips its review records" \
  '        lud_review_records "$GH_OUT" ;;' \
  '        : ;;'
mut "$G" "the ludicrous path skips its review records" \
  '  lud_review_records "$body"' \
  '  :'
mut "$G" "a failed ledger write is ignored" \
  '|| lud_refuse "the review debt could not be ledgered' \
  '|| : "the review debt could not be ledgered'
# ── the sweep ────────────────────────────────────────────────────────────────
mut "$D" "the next declaration is never refused" \
  '      if [ "$sweep_rc" -ne 0 ]; then' \
  '      if false; then'
# ── the sweep's budget and the fixed-by rule (2.0, #670) ─────────────────────
mut "$D" "a sweep out of time reads as owed debt, not as a timeout" \
  '      if [ "$sweep_rc" -eq 4 ]; then' \
  '      if false; then'
mut "$D" "the sweep's budget never runs out" \
  '[ "$SW_NOW" -ge "$SW_DEADLINE" ]; }' \
  'false; }'
mut "$D" "the effort floor is never derived (lazy floor always xhigh)" \
  '      if [ "$er" -eq 4 ]; then' \
  '      if false; then'
mut "$D" "a fixed-by block for another head counts" \
  '    [ "$so" = "$head" ] || continue' \
  '    [ -n "$so" ] || continue'
mut "$D" "a fixed-by block counts whoever posted it" \
  '    sweep_author_trusted "$SW_F_REPO" "$login" "$assoc"' \
  '    true'
mut "$D" "a fixed-by block need not pass" \
  '  block_passes CODEX-VERDICT "$txt" "$m" lazy || return 1' \
  '  :'
mut "$D" "a fixed-by block's scope is not read" \
  '  [ "$sc" = "$pr" ] || return 1' \
  '  :'
mut "$D" "the fixed-by ancestry trusts the local graph again" \
  '  [ "$x" = "$y" ] && return 0' \
  '  [ "$x" = "$y" ] && return 0; git -C "$SW_F_REPO" merge-base --is-ancestor "$x" "$y" 2>/dev/null && return 0'
mut "$D" "a PR may be its own fix" \
  '  { [ "$fbn" != "$pr" ] && [ "$fbs" != "$amerge" ]; } || return 1' \
  '  :'
# ── codex r4 on #672: a partial batch, and #A's merge shape ─────────────────
mut "$D" "a batch gh failed on still answers" \
  '" 2>/dev/null) || continue
    # An answer only' \
  '" 2>/dev/null)
    # An answer only'
mut "$D" "a batch reply carrying GitHub errors still answers" \
  "jq -r 'select((.errors // null) == null) | .data.repository" \
  "jq -r '.data.repository"
mut "$D" "a null comment node reads as an empty comment" \
  '              and ($p.comments.nodes | all(type == "object" and (.body | type) == "string"))' \
  '              and true'
# ── #676 (2.1): no batch field forges a record, every record bound ─────────
mut "$D" "a changed path with a control character is not refused" \
  '              and ([$p.files.nodes[] | objects | .path | strings | select(test("[\u0000-\u001f\u007f]"))] | length) > 0' \
  '              and false'
mut "$D" "a refused entry is not owed" \
  '    if [ -n "$tmp" ] && [ -f "$tmp/pr-$n.refused" ]; then' \
  '    if false; then'
mut "$D" "the per-entry floor does not mark a control-character path" \
  '| if test("[\u0000-\u001f\u007f]") then "//control//" else . end'"'" \
  "'"
mut "$D" "the per-entry floor reads a marked path as a route" \
  '  case $files in *//control//*) echo xhigh; return ;; esac' \
  '  :'
mut "$D" "a batch reply is kept whatever PR number it carries" \
  '        | select(($p.number | type) == "number" and ($p.number | tostring) == $n)' \
  '        | .'
mut "$D" "(refusal down) a second state record for a PR is appended" \
  '              and ([$p.files.nodes[] | objects | .path | strings | select(test("[\u0000-\u001f\u007f]"))] | length) > 0' \
  '              and false' \
  '          $2 == "meta" && ($1 in met) { exit 3 }' \
  '          $2 == "meta" && 0 { exit 3 }'
mut "$D" "(refusal down) a record for a PR this batch did not ask about is written" \
  '              and ([$p.files.nodes[] | objects | .path | strings | select(test("[\u0000-\u001f\u007f]"))] | length) > 0' \
  '              and false' \
  '          $1 !~ /^[0-9]+$/ || index(want, " " $1 " ") == 0 { exit 3 }' \
  '          $1 !~ /^[0-9]+$/ { next }'
mut "$D" "(binding down) the state record is not escaped" \
  '| map(tostring) | @tsv)),' \
  '| map(tostring) | join("\t"))),' \
  '          $1 !~ /^[0-9]+$/ || index(want, " " $1 " ") == 0 { exit 3 }' \
  '          $1 !~ /^[0-9]+$/ { next }'
mut "$D" "the fixed-by rule ignores #A's merge shape" \
  '  sw_merge_shape "$pr" "$amerge"; case $? in 0) ;; 1) return 1 ;; *) return 3 ;; esac' \
  '  :'
mut "$D" "a rebase's parent is never matched to #A's commits" \
  '            then "other" else "base" end' \
  '            then "base" else "base" end'
mut "$D" "a two-parent merge commit is not a base" \
  '        elif $c.parents.totalCount == 2 then "base"' \
  '        elif $c.parents.totalCount == 2 then "other"'
mut "$D" "a no-parent merge commit is a base" \
  '        elif $c.parents.totalCount != 1 then "other"' \
  '        elif false then "other"'
mut "$D" "a one-commit PR is matched like a rebase" \
  '        elif $p.commits.totalCount == 1 then "base"' \
  '        elif false then "base"'
mut "$D" "a merge shape GitHub listed only in part is trusted" \
  '        elif ($p.commits.totalCount // 1e9) > ($p.commits.nodes | length) or' \
  '        elif false or'
mut "$D" "a merge-shape reply carrying errors is trusted" \
  "jq -r --arg m \"\$2\" 'if (.errors // null) != null then \"unknown\" else" \
  "jq -r --arg m \"\$2\" 'if false then \"unknown\" else"
mut "$D" "a merge shape for another commit is trusted" \
  '      | if (($c.oid // "") | ascii_downcase) != $m then "unknown"' \
  '      | if false then "unknown"'
mut "$D" "a fixed-by review may start anywhere (its lower bound is not #A's merge)" \
  '  [ "$scm" = "$amerge" ] || return 1' \
  '  :'
mut "$D" "a fixed-by targetSHA need not descend from the merge" \
  '  sw_ancestor "$amerge" "$m";  case $? in 0) ;; 1) return 1 ;; *) return 3 ;; esac' \
  '  :'
mut "$D" "a fixed-by targetSHA need not be on the base branch" \
  '  sw_on_base "$base" "$m";     case $? in 0) ;; 1) return 1 ;; *) return 3 ;; esac' \
  '  :'
mut "$D" "a fixed-by sha need not be the fix PR's merge commit" \
  '  [ "$SW_FM" = "$fbs" ] || return 1' \
  '  :'
mut "$D" "a fixed-by merge need not be an ancestor of the targetSHA" \
  '  sw_ancestor "$fbs" "$m";     case $? in 0) ;; 1) return 1 ;; *) return 3 ;; esac' \
  '  :'
mut "$D" "GitHub's base-branch answer is not read (every M is on the base)" \
  '  case $(printf '"'"'%s'"'"' "$s" | tr -d '"'"'\r\n'"'"') in
    behind|identical) SW_BASE_OK=' \
  '  case behind in
    behind|identical) SW_BASE_OK='
mut "$D" "a verdict on any commit clears" \
  '    [ "$sha" = "$head" ] || continue' \
  '    :'
mut "$D" "an uppercase targetSHA never matches" \
  'sha = tolower(substr(v, 1, RLENGTH))' \
  'sha = substr(v, 1, RLENGTH)'
mut "$D" "a short SHA prefix clears (prefix match instead of the whole id)" \
  '    case ${#sha} in 40|64) ;; *) continue ;; esac
    [ "$sha" = "$head" ] || continue' \
  '    case $head in "$sha"*) ;; *) continue ;; esac'
mut "$D" "codex:false clears" \
  '[ "$cx" = true ] || return 1' \
  'true || return 1'
mut "$D" "codex counts not checked" \
  '[ "$cr" = 0 ] && [ "$hi" = 0 ] || return 1' \
  'true || return 1'
mut "$D" "a REVIEW-VERDICT at any rigor clears" \
  '[ "$rg" = full ] || return 1' \
  'true || return 1'
mut "$D" "the FIRST verdict block decides, not the last" \
  '      0) last_blk="$t$SW_US$blk";' \
  '      0) [ -n "$last_blk" ] || last_blk="$t$SW_US$blk";'
mut "$D" "a posted REVIEW BLOCK can be shadowed by a codex PASS" \
  '  if [ -n "$rv_blk" ]; then' \
  '  if false; then'
# ── the sweep's author check (1.5, LCX 1.8b) ─────────────────────────────────
mut "$D" "the sweep ignores the effort floor" \
  '    sw_rank "$floor"; [ "$er" -ge "$RK" ] || return 1' \
  '    :'
mut "$D" "a MONEY route (requires.codex) gets the sweep's standard floor" \
  '  if [ "$cx" != false ] || [ "$unres" != false ]; then echo xhigh; return; fi' \
  '  :'
mut "$D" "an unlistable PR gets the sweep's standard floor" \
  "else . end' 2>/dev/null) || { echo xhigh; return; }" \
  "else . end' 2>/dev/null) || { echo high; return; }"
mut "$D" "the sweep reads effort case-sensitively" \
  '[Xx][Hh][Ii][Gg][Hh]) RK=5' \
  'xhigh) RK=5'
mut "$D" "the sweep looks up any association" \
  '  case $3 in OWNER|MEMBER|COLLABORATOR) ;; *) return 1 ;; esac' \
  '  :'
mut "$D" "the sweep counts any permission" \
  '    admin|maintain|write) SW_AUTH_OK=' \
  '    *) SW_AUTH_OK='
mut "$D" "the sweep ignores a failed permission lookup" \
  '      2) return 2 ;;' \
  '      2) ;;'
mut "$D" "every block pays the sweep, whoever posted it" \
  '    sweep_author_trusted "$repo" "$login" "$assoc"' \
  '    true'
mut "$D" "the sweep looks up a bot login like a person" \
  "  case \$2 in ''|-|-*|*[!A-Za-z0-9-]*) return 1 ;; esac" \
  "  case \$2 in ''|-) return 1 ;; esac"
mut "$D" "sweep blocks run on from one comment into the next" \
  '    $1 != cur { cur = $1; inb = 0 }' \
  '    $1 != cur { cur = $1 }'
# #549: the same run-on, but the block is credited to the author who OPENED it.
# The stranger case cannot see this one (the stranger is filtered either way);
# only the trusted-author cases go red.
mut "$D" "sweep blocks run on and are credited to their opening author" \
  '    $1 != cur { cur = $1; inb = 0 }
    {
      line = unesc($4)
      if (line ~ /<!-- CODEX-VERDICT([[:space:]]|$)/) { inb = 1; kind = "CODEX-VERDICT"; buf = ""; sha = "" }
      else if (line ~ /<!-- REVIEW-VERDICT([[:space:]]|$)/) { inb = 1; kind = "REVIEW-VERDICT"; buf = ""; sha = "" }
      if (!inb) next
      l2 = line; gsub(/[\t\036]/, " ", l2); buf = buf l2 "\036"
      if (sha == "" && line ~ /^[[:space:]]*targetSHA:[[:space:]]*[0-9a-fA-F]/) {
        v = line; sub(/^[[:space:]]*targetSHA:[[:space:]]*/, "", v); match(v, /^[0-9a-fA-F]+/); sha = tolower(substr(v, 1, RLENGTH)) }
      if (line ~ /-->/) { inb = 0; printf "%s\t%s\t%s\t%s\t%s\n", $2, $3, kind, (sha == "" ? "-" : sha), buf }' \
  '    $1 != cur { cur = $1 }
    {
      line = unesc($4)
      if (line ~ /<!-- CODEX-VERDICT([[:space:]]|$)/) { inb = 1; kind = "CODEX-VERDICT"; buf = ""; sha = ""; oa = $2; os = $3 }
      else if (line ~ /<!-- REVIEW-VERDICT([[:space:]]|$)/) { inb = 1; kind = "REVIEW-VERDICT"; buf = ""; sha = ""; oa = $2; os = $3 }
      if (!inb) next
      l2 = line; gsub(/[\t\036]/, " ", l2); buf = buf l2 "\036"
      if (sha == "" && line ~ /^[[:space:]]*targetSHA:[[:space:]]*[0-9a-fA-F]/) {
        v = line; sub(/^[[:space:]]*targetSHA:[[:space:]]*/, "", v); match(v, /^[0-9a-fA-F]+/); sha = tolower(substr(v, 1, RLENGTH)) }
      if (line ~ /-->/) { inb = 0; printf "%s\t%s\t%s\t%s\t%s\n", oa, os, kind, (sha == "" ? "-" : sha), buf }'
mut "$G" "a longer word matches the label" \
  'if (index(t, ph) == 1 && (nx == "" || nx ~ /[:*_[:space:]]/)) {' \
  'if (index(t, ph) == 1) {'
mut "$G" "a bulleted label does not end a section" \
  '/^[[:space:]>*_-]*(\*\*|__)[^*_]+:[[:space:]]*(\*\*|__)/' \
  '/^(\*\*|__)[^*_]+:[[:space:]]*(\*\*|__)/'
mut "$D" "gh unanswerable = paid" \
  "gh could not say whether it merged — unknown is not paid\\n' \"\$n\"; rc=1" \
  "gh could not say whether it merged — unknown is not paid\\n' \"\$n\"; rc=0"
mut "$D" "a malformed entry is skipped" \
  'if [ "$rec_pr" != "$n" ]; then' \
  'if false; then'
mut "$D" "a CLOSED PR is owed" \
  "      CLOSED) printf 'clear" \
  "      CLOSED) rc=1; printf 'clear"
mut "$D" "the guard does not cover the ledger" \
  '(declarations|ludicrous-ledger)' \
  '(declarations)'

echo "----------------------------------------"
echo "ludicrous mutants: $dead killed, $alive alive, $missed missed"
[ "$alive" -eq 0 ] && [ "$missed" -eq 0 ]
