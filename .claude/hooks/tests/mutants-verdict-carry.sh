#!/usr/bin/env bash
# Mutation battery for lib-verdict-carry.sh 1.3's re-derivable rule (#863). Each
# mutation reverts ONE decision; verdict-carry.test.sh §17 (VC_SECTION=17, both
# gates through agree()) must go RED for every one. An ALIVE line is a decision no
# case pins.
#
# NOT MUTATED, and why: the per-commit checks (a non-merge commit after the review
# touches declared files only; a base merge differs from git's own merge only in
# declared files). Every change they refuse also changes some file's own diff, which
# vc_file_carries then refuses, so reverting either alone is an equivalent mutant.
# They stay as defence in depth and as the clearer refusal message.
#
# MUTANTS RUN AGAINST A COPY OF .claude/hooks, NEVER THE LIVE ONE (#491, OBS-195).
# WRITTEN WITH THE FILE TOOL, NOT A HEREDOC: every mutation asserts its anchor occurs
# EXACTLY once and that the mutated file DIFFERS and still parses.
set -u
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)" || exit 1
SP=$(mktemp -d) && [ -n "$SP" ] && [ -d "$SP" ] || { echo "FAIL: mktemp failed"; exit 1; }
trap 'rm -rf "$SP"' EXIT
trap 'exit 130' INT TERM HUP
dead=0; alive=0; missed=0

fresh() { rm -rf "$SP/.claude"; mkdir -p "$SP/.claude"; cp -R .claude/hooks "$SP/.claude/hooks"; }
run_suite() {
  VC_SECTION=17 VC_HOOKS_DIR="$SP/.claude/hooks" bash .claude/hooks/tests/verdict-carry.test.sh 2>&1 \
    | grep -E '^verdict-carry tests: [0-9]+ passed, [0-9]+ failed$' | tail -1 | sed -E 's/.* ([0-9]+) failed$/\1/'
}

if [ -z "${MUT_DRY:-}" ]; then
  fresh
  b=$(run_suite)
  [ "$b" = 0 ] || { echo "FAIL: §17 is not GREEN on an unmutated copy (failures: ${b:-no result}) — the battery certifies nothing"; exit 1; }
fi

mut() { # mut <file> <name> <old> <new> — <old> must occur exactly once
  local file="$1" name="$2" f
  fresh
  printf '%s' "$3" > "$SP/old.txt"; printf '%s' "$4" > "$SP/new.txt"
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
  f=$(run_suite)
  if [ -z "$f" ]; then echo "  NO RESULT $name  — the suite printed no tally"; missed=$((missed+1))
  elif [ "$f" -gt 0 ]; then dead=$((dead+1)); echo "  killed $name ($f failing)"
  else echo "  ALIVE $name  — the suite stayed GREEN; this decision is pinned by no case"; alive=$((alive+1)); fi
}

L=.claude/hooks/lib-verdict-carry.sh
mut $L "the re-derived bytes are never compared (17c, 17g, 17i, 17n)" \
  '  [ -n "$got" ] && [ "$got" = "$want" ] \' \
  '  true \'
mut $L "the list is read from the PR's head, not the merge point (17h)" \
  '  vc_load_derived "$d" "$mpt" || { VC_WHY="$VC_DERIVED_FILE could not be read at the merge point"; return 1; }' \
  '  vc_load_derived "$d" "$head" || { VC_WHY="$VC_DERIVED_FILE could not be read at the merge point"; return 1; }'
mut $L "the command runs on the HEAD's tree, so the PR's code runs (17g, 17v)" \
  '  _vc_out "$mpt" "$t/mpt.idx" || { rm -rf "$t"; VC_WHY="$p: the merge point'"'"'s tree could not be copied out"; return 1; }' \
  '  _vc_out "$head" "$t/mpt.idx" || { rm -rf "$t"; VC_WHY="$p: the merge point'"'"'s tree could not be copied out"; return 1; }'
mut $L "the command's exit status is ignored (17k)" \
  '  if [ "$rc" -ne 0 ]; then rm -rf "$t"; VC_WHY="$p: the base'"'"'s re-derive command exited $rc"; return 1; fi' \
  '  :'
mut $L "no declared file is set back to the merge point before the command runs (17y, 17z)" \
  '    rm -rf "${x:?}/$q"
    if MSYS2_ARG_CONV_EXCL="$mpt:" git -C "$d" cat-file -e "$mpt:$q" 2>/dev/null; then' \
  '    if false; then'
mut $L "only the file being derived is set back, so another declared file can vouch for it (17y)" \
  '  for q in ${VC_DERIVED_PATHS[@]+"${VC_DERIVED_PATHS[@]}"} "$p"; do' \
  '  for q in "$p"; do'
mut $L "a harness path may be declared derived (17l)" \
  '      /*|*..*|*'"'"'*'"'"'*|*'"'"'?'"'"'*|*'"'"'['"'"'*|./*|*/|.claude|.claude/*|.github|.github/*|.git|.git/*|scripts|scripts/*) continue ;;' \
  '      /*|*..*|*'"'"'*'"'"'*|*'"'"'?'"'"'*|*'"'"'['"'"'*|./*|*/|.github|.github/*|.git|.git/*|scripts|scripts/*) continue ;;'
mut $L "the derived list is not a routing rule (17m)" \
  '  .claude/records-only.local.tsv .claude/derived-carry.local.tsv)' \
  '  .claude/records-only.local.tsv)'
mut $L "rule 4 is never tried (17a, 17b, 17h)" \
  '  if vc_derived_carry "$@"; then VC_RULE="derived (re-derived at the base)"; return 0; fi' \
  '  :'
mut $L "the guard is not exported (17o)" \
  'unset GIT_REPLACE_REF_BASE
export GIT_NO_REPLACE_OBJECTS=1 GIT_GRAFT_FILE=/nonexistent/lettuce-no-grafts' \
  ':'
# codex r1: plain words, the head's entry, and no path under a symlink.
# NOT MUTATED, and why: the `./` and trailing `/` trims before the input comparison
# (no case here spells a word that way and still overlaps an input), the second
# _vc_under_dirs call after the command ran (the first already refused the same
# path), and its `-L` test of the scratch copy (the tree test refuses first; it is
# there for a platform whose checkout makes a link the tree did not name).
mut $L "a command a shell would have to read is a derived row (17q)" \
  '    _vc_plain_command "$c" || continue' \
  '    :'
mut $L "the runner does not check the command is plain words (17q3)" \
  '  _vc_plain_command "$cmd" || { VC_WHY="$p: the re-derive command is not plain words"; return 1; }' \
  '  :'
mut $L "the head entry's mode and type are never compared (17r, 17s)" \
  '  [ "${hl%% *}" = "${ml%% *}" ] && [ "$hl" = "${hl%% *} blob $want"$'"'"'\t'"'"'"$p" ] \' \
  '  true \'
mut $L "an input may sit under a symlink entry (17u)" \
  '    _vc_under_dirs "$d" "$head" "$x" "$in" \' \
  '    true \'
mut $L "a declared file may sit under a symlink entry (17u)" \
  '    _vc_under_dirs "$d" "$head" "$x" "$q" \' \
  '    true \'
mut $L "a flag may carry a path (17q)" \
  '      -*[./]*) return 1 ;;' \
  '      -*[./]*) ;;'
mut $L "an absolute or climbing word is plain (17q)" \
  '      /*|*..*) return 1 ;;' \
  '      /*|*..*) ;;'
mut $L "shell characters are plain (17q)" \
  '  case $1 in *[!A-Za-z0-9_./\ -]*) return 1 ;; esac
  read -r -a ws <<< "$1"
  [ "${#ws[@]}" -gt 0 ] || return 1' \
  '  read -r -a ws <<< "$1"
  [ "${#ws[@]}" -gt 0 ] || return 1'
# codex r3 (a verified High): the base's tree, the head's data only, an empty environment.
mut $L "the caller's environment reaches the command (17w)" \
  '    exec env -i "${envv[@]}" timeout 300 "${toks[@]}" </dev/null >/dev/null 2>&1 ); rc=$?' \
  '    exec env "${envv[@]}" timeout 300 "${toks[@]}" </dev/null >/dev/null 2>&1 ); rc=$?'
mut $L "an input may hold a symlink or a submodule at the head (17t)" \
  '    if printf '"'"'%s\n'"'"' "$lines" | grep -qvE '"'"'^(100644|100755) blob '"'"'; then' \
  '    if false; then'
mut $L "a command word may sit under an input (17x2)" \
  '      case "$tok/" in "$in/"*) VC_WHY=' \
  '      case "$tok/" in "$in/NEVER"*) VC_WHY='
mut $L "a command word may hold an input (17x3)" \
  '      case "$in/" in "$tok/"*) VC_WHY=' \
  '      case "$in/" in "$tok/NEVER"*) VC_WHY='
mut $L "the command words are compared to the inputs in their own case (17x3)" \
  '    tok=$(printf '"'"'%s'"'"' "$tok" | tr '"'"'A-Z'"'"' '"'"'a-z'"'"')
    for in in' \
  '    for in in'
mut $L "a row with inputs that are not plain repository paths is a derived row (17q)" \
  '    _vc_plain_inputs "$ins" || continue' \
  '    :'
mut $L "the runner does not check the inputs (17x4)" \
  '  _vc_plain_inputs "$ins" || { VC_WHY="$p: the row'"'"'s inputs are not plain repository paths outside the harness"; return 1; }' \
  '  :'
mut $L "the harness, .github/ or scripts/ may be an input (17q)" \
  '    case $lw in .claude|.claude/*|.github|.github/*|.git|.git/*|scripts|scripts/*) return 1 ;; esac' \
  '    :'
mut $L "an absolute, climbing, flag or non-canonical input is plain (17q)" \
  '    case $w in '"''"'|-*|/*|.|./*|*/.|*..*|*//*|*/./*) return 1 ;; esac' \
  '    :'
mut $L "shell characters in the inputs are plain (17q)" \
  '  case $1 in *[!A-Za-z0-9_./\ -]*) return 1 ;; esac
  read -r -a ws <<< "$1"
  for w in' \
  '  read -r -a ws <<< "$1"
  for w in'
mut $L "a doubled slash or a /./ in a command word is plain (17q)" \
  '      *//*|*/./*) return 1 ;;' \
  '      *//*|*/./*) ;;'

echo "verdict-carry mutants: $dead killed, $alive alive, $missed missed"
[ "$alive" -eq 0 ] && [ "$missed" -eq 0 ]
