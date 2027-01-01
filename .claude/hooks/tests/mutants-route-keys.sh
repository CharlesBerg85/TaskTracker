#!/usr/bin/env bash
# Mutation battery for route-keys.test.sh (#541, LCX 1.9g). Each mutation reverts
# ONE decision: a key/custody/alembic row deleted, a boundary loosened, or one
# check in the extension reader disabled. route-keys.test.sh must go RED for
# every one. An ALIVE line is a decision no case pins.
#
# MUTANTS RUN AGAINST COPIES, NEVER THE LIVE HOOKS (#491). Each mutation is
# applied to a fresh copy of the whole hooks directory, and the suite is pointed
# at it with RK_HOOKS_DIR. A killed battery cannot leave a mutant live in the
# tree (OBS-195).
#
# THIS FILE IS WRITTEN WITH THE FILE TOOL, NOT A HEREDOC OR `node -e`. Several
# anchors hold backslashes and `$'…'`. The Bash tool strips backslashes in both
# of those (bash-tool-eats-backslashes), and a mutant whose anchor lost a byte
# matches nothing. Every mutation still asserts its anchor occurs EXACTLY once
# and that the mutated file DIFFERS from the original, so a lost byte reads as
# MISS, not as a kill.
set -u
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)" || exit 1
HOOKS=.claude/hooks
# A failed mktemp must stop the battery: fresh_copy runs `rm -rf "$SP/hooks"`.
SP=$(mktemp -d) && [ -n "$SP" ] && [ -d "$SP" ] || { echo "FAIL: mktemp failed"; exit 1; }
trap 'rm -rf "$SP"' EXIT
trap 'exit 130' INT TERM HUP
dead=0; alive=0; missed=0

run_suite() {
  # SUITE=rfd677 (#677): the #677 block of route-from-diff.test.sh, run on the copy
  # (that suite finds its router beside itself, so the copy is what it tests).
  if [ "${SUITE:-rk}" = rfd677 ]; then
    RFD_SECTION=677 bash "$1/tests/route-from-diff.test.sh" 2>&1 | grep -E '^route-from-diff: [0-9]+ passed, [0-9]+ failed$' | tail -1 \
      | sed -E 's/.* ([0-9]+) failed$/\1/'
    return
  fi
  RK_HOOKS_DIR="$1" bash "$1/tests/route-keys.test.sh" 2>&1 | grep -E '^route-keys tests: [0-9]+ passed, [0-9]+ failed$' | tail -1 \
    | sed -E 's/.* ([0-9]+) failed$/\1/'
}
fresh_copy() { rm -rf "$SP/hooks"; mkdir -p "$SP/hooks"; cp -r "$HOOKS/." "$SP/hooks/"; }

fresh_copy
if [ -n "${MUT_DRY:-}" ] || [ "${MUT_SECTION:-}" = 677 ]; then base=0; else base=$(run_suite "$SP/hooks"); fi
if [ "$base" != 0 ]; then
  echo "FAIL: the suite is not GREEN on an unmutated copy (failures: ${base:-no result}) — the battery certifies nothing"
  exit 1
fi

mut() { # mut <file-under-hooks> <name> <old> <new> — <old> must occur exactly once
  local file="$1" name="$2" f
  # MUT_SECTION=677 skips every route-keys mutant (they are not #677's).
  [ "${MUT_SECTION:-}" = 677 ] && [ "${SUITE:-rk}" != rfd677 ] && return 0
  fresh_copy
  # OLD and NEW travel to node as FILES, never as env vars or argv. On Git Bash
  # for Windows an env var handed to a native binary is path-converted:
  # `(^|/)alembic/versions/` arrived in node as
  # `(^|C:/Program Files/Git/)alembic/versions/`. Measured. Only paths cross
  # the boundary now, and converting those is what makes them work.
  printf '%s' "$3" > "$SP/old.txt"; printf '%s' "$4" > "$SP/new.txt"
  node -e '
    const fs=require("fs"); const [dst,o,w]=process.argv.slice(1);
    const s=fs.readFileSync(dst,"utf8"), OLD=fs.readFileSync(o,"utf8"), NEW=fs.readFileSync(w,"utf8");
    const n=s.split(OLD).length-1;
    if(n!==1){process.exit(3);}
    const out=s.split(OLD).join(NEW);
    if(out===s){process.exit(4);}
    fs.writeFileSync(dst,out);
  ' "$SP/hooks/$file" "$SP/old.txt" "$SP/new.txt"
  if [ $? -ne 0 ]; then
    echo "  MISS  $name  (anchor matched 0 or >1 times, or was a no-op)"; missed=$((missed+1)); return
  fi
  if cmp -s "$HOOKS/$file" "$SP/hooks/$file"; then
    echo "  MISS  $name  (the mutated copy is identical to the original)"; missed=$((missed+1)); return
  fi
  case "$file" in *.sh)
    if ! bash -n "$SP/hooks/$file" 2>/dev/null; then
      echo "  MISS  $name  (the mutant does not parse — it would test nothing)"; missed=$((missed+1)); return
    fi ;;
  esac
  # MUT_DRY=1 checks every anchor applies and parses, without running the suite.
  if [ -n "${MUT_DRY:-}" ]; then echo "  applies $name"; return; fi
  f=$(run_suite "$SP/hooks")
  if [ -z "$f" ]; then echo "  NO RESULT $name  — the suite printed no tally"; missed=$((missed+1))
  elif [ "$f" -gt 0 ]; then dead=$((dead+1)); echo "  killed $name ($f failing)"
  else echo "  ALIVE $name  — the suite stayed GREEN; this decision is pinned by no case"; alive=$((alive+1)); fi
}
T=route-table.tsv
R=route-from-diff.sh
row() { printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4"; }
A="AUTH/SECURITY"

# ── the rows, one deleted at a time ──────────────────────────────────────────
for rx in '(^|[/_.-])signers?([/_.-]|$)' 'private[-_]?keys?' 'mainnet[-_]?keys?' 'wallet[-_]?keys?' \
          'key[-_]?stores?' '(^|/)keys?/' '(^|[/_.-])vaults?([/_.-]|$)' '(^|[/_.-])(kms|hsm)' 'custod(y|ial|ian)' \
          'fireblocks' 'mnemonic' 'seed[-_]?phrase' '(^|[/_.-])task[-_]?def(inition)?s?([/_.-]|$)'; do
  mut "$T" "row deleted: $rx" "$(row "$rx" "$A" full true)" "# deleted by mutant
"
done
for rx in '(^|[/_.-])key[-_]?(pairs?|managers?|rings?|gen|generators?|loaders?|material|rotation)([/_.-]|$)' \
          '(^|[/_.-])signing[-_]?keys?([/_.-]|$)'; do
  mut "$T" "row deleted: $rx" "$(row "$rx" "$A" full true)" "# deleted by mutant
"
done
mut "$T" "row deleted: alembic/versions" "$(row '(^|/)alembic/versions/' SCHEMA/MIGRATION full false)" "# deleted by mutant
"
# A key row demoted to the UI route loses to nothing and must still be caught.
mut "$T" "signer row demoted to STANDARD/standard" \
  "$(row '(^|[/_.-])signers?([/_.-]|$)' "$A" full true)" "$(row '(^|[/_.-])signers?([/_.-]|$)' 'STANDARD FEATURE' standard false)"

# ── the boundaries, loosened ─────────────────────────────────────────────────
mut "$T" "signer loses its left boundary (designer.tsx)" \
  "$(row '(^|[/_.-])signers?([/_.-]|$)' "$A" full true)" "$(row 'signers?([/_.-]|$)' "$A" full true)"
mut "$T" "vault loses its right boundary (vaultline.css)" \
  "$(row '(^|[/_.-])vaults?([/_.-]|$)' "$A" full true)" "$(row '(^|[/_.-])vaults?' "$A" full true)"
mut "$T" "keys/ loses its segment anchor (monkeys/)" \
  "$(row '(^|/)keys?/' "$A" full true)" "$(row 'keys?/' "$A" full true)"
mut "$T" "bare key instead of keys/ (KeyboardShortcut.tsx)" \
  "$(row '(^|/)keys?/' "$A" full true)" "$(row 'key' "$A" full true)"
mut "$T" "task-def loses its right boundary (taskdefaults.ts)" \
  "$(row '(^|[/_.-])task[-_]?def(inition)?s?([/_.-]|$)' "$A" full true)" "$(row '(^|[/_.-])task[-_]?def' "$A" full true)"
mut "$T" "alembic row widened to alembic/ (env.py)" \
  "$(row '(^|/)alembic/versions/' SCHEMA/MIGRATION full false)" "$(row '(^|/)alembic/' SCHEMA/MIGRATION full false)"

# ── the extension reader, one check at a time ────────────────────────────────
mut "$R" "the extension is never read" \
  'if [ -e "$LOCAL_TABLE" ] || [ -L "$LOCAL_TABLE" ]; then' \
  'if false; then'
mut "$R" "the default location is inside hooks/, not beside it" \
  'LOCAL_TABLE="${ROUTE_TABLE_LOCAL:-$SCRIPT_DIR/../route-table.local.tsv}"' \
  'LOCAL_TABLE="${ROUTE_TABLE_LOCAL:-$SCRIPT_DIR/route-table.local.tsv}"'
mut "$R" "a missing ROUTE_TABLE_LOCAL is silently skipped" \
  '  die "route table extension not found: $LOCAL_TABLE (ROUTE_TABLE_LOCAL names it)" 2' \
  '  :'
mut "$R" "a directory passes as the extension" \
  '{ [ -f "$LOCAL_TABLE" ] && [ -r "$LOCAL_TABLE" ]; } || die' \
  'true || die'
mut "$R" "the field count is not checked" \
  '[ "${#_tabs}" -eq 3 ] || _bad' \
  'true || _bad'
mut "$R" "a TYPO/DOC or MONEY-SCOPE row is accepted" \
  '"TYPO/DOC"|MONEY-SCOPE) _bad' \
  '"TYPO/DOC"|MONEY-SCOPE) ;; *NEVER*) _bad'
mut "$R" "an unknown route is accepted" \
  '      *) _bad "unknown route '"'"'$rt'"'"'" ;;' \
  '      *) ;;'
mut "$R" "rigor none/light is accepted" \
  'none|light) _bad' \
  'none|light) ;; *NEVER*) _bad'
mut "$R" "an unknown rigor is accepted" \
  '      *) _bad "bad rigor '"'"'$rg'"'"'" ;;' \
  '      *) ;;'
mut "$R" "the codex flag is not checked" \
  'case "$cx" in true|false) ;; *) _bad "bad codex flag '"'"'$cx'"'"'" ;; esac' \
  ':'
mut "$R" "a regex that does not compile is accepted" \
  '[ $? -le 1 ] || _bad' \
  'true || _bad'
mut "$R" "a CRLF extension is not stripped" \
  '    _line="${_line%$'"'"'\r'"'"'}"' \
  '    :'
mut "$R" "the extension drops a last row without a newline" \
  'while IFS= read -r _line || [ -n "$_line" ]; do' \
  'while IFS= read -r _line; do'
mut "$R" "a MONEY extension row is not mapped to STANDARD FEATURE" \
  '    if [ "$rt" = "MONEY" ]; then _money=1; rt="STANDARD FEATURE"; fi' \
  '    :'
mut "$R" "the refusal does not name the line" \
  'die "malformed route table extension: $LOCAL_TABLE line $_ln: $1" 2' \
  'die "malformed route table extension: $LOCAL_TABLE: $1" 2'

# ── review round 1 (/codex-review of #562): the camelCase seam and the contract ─
mut "$R" "the hump form is never used" \
  'seam_form "$_m"; hump_form "$_SEAM"; HUMPFORM+=("$_HUMP")' \
  'HUMPFORM+=("$_m")'
# #577 replaced the grep-per-row block with in-process matching over both forms;
# the five mutants below pin the same decisions in the new spelling.
mut "$R" "only the hump form is matched (the original is dropped)" \
  'if rx_match "${RX[$_i]}" "$_mf" || rx_match "${RX[$_i]}" "$_hf"; then HITS' \
  'if rx_match "${RX[$_i]}" "$_hf"; then HITS'
mut "$R" "the money scope ignores the hump form" \
  'if rx_match "$_sc" "$_mf" || rx_match "$_sc" "$_hf"; then INSCOPE' \
  'if rx_match "$_sc" "$_mf"; then INSCOPE'
mut "$R" "an AUTH/MONEY extension row may skip full + codex" \
  '        { [ "$rg" = full ] && [ "$cx" = true ]; } || _bad' \
  '        true || _bad'
mut "$R" "a SCHEMA extension row may skip full" \
  '        [ "$rg" = full ] || _bad "route '"'"'$rt'"'"' must be '"'"'full'"'"', as every canon $rt row is; got '"'"'$rg'"'"'" ;;' \
  '        : ;;'
mut "$R" "a backreference is accepted" \
  'case "$rx" in *\\[1-9]*) _bad' \
  'case "$rx" in NEVER) _bad'
mut "$R" "a symlinked extension is accepted" \
  '[ ! -L "$LOCAL_TABLE" ] || die' \
  'true || die'

# ── review round 2: acronym seam, key material, dangling link, control bytes ───
mut "$R" "no seam before the last capital of an acronym (KMSClient)" \
  '      [A-Z][A-Z]) case "$next" in [a-z]) out="$out-" ;; esac ;;' \
  '      [A-Z][A-Z]) : ;;'
for rx in '\.(pem|key|p8|pk8|p12|pfx|jks|ppk)(\.(bak|old|orig|backup|save|tmp|[0-9]+))?$' '(^|/)id_(rsa|dsa|ecdsa|ed25519)(_sk)?(\.(bak|old|orig|backup|save|tmp|[0-9]+))?$'; do
  mut "$T" "row deleted: $rx" "$(row "$rx" "$A" full true)" "# deleted by mutant
"
done
mut "$T" "the key-material row loses .p8" \
  "$(row '\.(pem|key|p8|pk8|p12|pfx|jks|ppk)(\.(bak|old|orig|backup|save|tmp|[0-9]+))?$' "$A" full true)" "$(row '\.(pem|key|pk8|p12|pfx|jks|ppk)(\.(bak|old|orig|backup|save|tmp|[0-9]+))?$' "$A" full true)"
mut "$T" "the ssh row admits the public half" \
  "$(row '(^|/)id_(rsa|dsa|ecdsa|ed25519)(_sk)?(\.(bak|old|orig|backup|save|tmp|[0-9]+))?$' "$A" full true)" "$(row '(^|/)id_(rsa|dsa|ecdsa|ed25519)' "$A" full true)"
mut "$R" "a dangling default symlink reads as no extension" \
  'if [ -e "$LOCAL_TABLE" ] || [ -L "$LOCAL_TABLE" ]; then' \
  'if [ -e "$LOCAL_TABLE" ]; then'
mut "$R" "control bytes reach the diagnostic" \
  'die() { printf '"'"'route-from-diff: %s\n'"'"' "$(printf '"'"'%s'"'"' "$1" | tr -d '"'"'\000-\037\177'"'"')" >&2;' \
  'die() { printf '"'"'route-from-diff: %s\n'"'"' "$1" >&2;'

# ── review round 3: one-sided acronym boundary, backup suffixes, .ppk ─────────
mut "$T" "kms/hsm gain a right boundary (Kmsclient)" \
  "$(row '(^|[/_.-])(kms|hsm)' "$A" full true)" "$(row '(^|[/_.-])(kms|hsm)([/_.-]|$)' "$A" full true)"
mut "$T" "mfa/totp/jwt gain a right boundary (Jwtclient)" \
  "$(row '(^|[/_.-])(mfa|totp|jwt)' "$A" full true)" "$(row '(^|[/_.-])(mfa|totp|jwt)([/_.-]|$)' "$A" full true)"
mut "$T" "vault loses its left boundary" \
  "$(row '(^|[/_.-])vaults?([/_.-]|$)' "$A" full true)" "$(row 'vaults?([/_.-]|$)' "$A" full true)"
mut "$T" "a key file with a backup suffix is missed" \
  "$(row '\.(pem|key|p8|pk8|p12|pfx|jks|ppk)(\.(bak|old|orig|backup|save|tmp|[0-9]+))?$' "$A" full true)" "$(row '\.(pem|key|p8|pk8|p12|pfx|jks|ppk)$' "$A" full true)"
mut "$T" "any suffix after a key extension counts (messages.key.ts)" \
  "$(row '\.(pem|key|p8|pk8|p12|pfx|jks|ppk)(\.(bak|old|orig|backup|save|tmp|[0-9]+))?$' "$A" full true)" "$(row '\.(pem|key|p8|pk8|p12|pfx|jks|ppk)(\.[a-z0-9]+)?$' "$A" full true)"
mut "$T" "the ssh row drops the backup suffix" \
  "$(row '(^|/)id_(rsa|dsa|ecdsa|ed25519)(_sk)?(\.(bak|old|orig|backup|save|tmp|[0-9]+))?$' "$A" full true)" "$(row '(^|/)id_(rsa|dsa|ecdsa|ed25519)(_sk)?$' "$A" full true)"

# ── review round 5: derived acronyms, explicit seams, batched match, generator ─
mut "$R" "no acronym is derived" \
  '_alts="${BASH_REMATCH[2]}${BASH_REMATCH[3]}"' \
  '_alts=""'
mut "$R" "only bare acronyms are derived, not (a|b) groups" \
  '_alts="${BASH_REMATCH[2]}${BASH_REMATCH[3]}"' \
  '_alts="${BASH_REMATCH[3]}"'
mut "$R" "4-letter acronyms are not derived (totp, rbac)" \
  'case "${#_a}" in 2|3|4) ;;' \
  'case "${#_a}" in 2|3) ;;'
mut "$R" "no explicit acronym seams" \
  'seam_form "$_m"; hump_form "$_SEAM"' \
  'seam_form "$_m"; hump_form "$_m"'
mut "$R" "a run's last capital never starts the next word (URLSearch)" \
  '    case "$c1" in [a-z]) case "$c2" in [a-z]) e=$((b-1)) ;; esac ;; esac' \
  '    :'
mut "$R" "a version marker starts a word (KMSv2)" \
  '    case "$c1" in [a-z]) case "$c2" in [a-z]) e=$((b-1)) ;; esac ;; esac' \
  '    case "$c1" in [a-z]) e=$((b-1)) ;; esac'
mut "$R" "a row's hit is recorded against the wrong file" \
  'then HITS[$_k]="${HITS[$_k]-} $_i"; fi' \
  'then HITS[$((_k+1))]="${HITS[$((_k+1))]-} $_i"; fi'
mut "$R" "docs precedence maps to the wrong file" \
  'then DOCF[$_k]=1; fi' \
  'then DOCF[$((_k+1))]=1; fi'
G=tests/route-keys.test.sh
mut "$G" "generator: the ACRONYM prefix is never generated" \
  'for _p in "" aws Aws AWS 2; do' \
  'for _p in "" aws Aws 2; do'
mut "$G" "generator: the URLSearch shape is expected positive" \
  'elif [ "$_case" = U ] && [ "$_glued" = 1 ] && [ "$_s" = client ]; then' \
  'elif false; then'
mut "$G" "generator: the derived token set drops 4-letter acronyms" \
  "awk 'length(\$0) >= 2 && length(\$0) <= 4'" \
  "awk 'length(\$0) >= 2 && length(\$0) <= 3'"

# ── the two fixes made in passing ────────────────────────────────────────────
mut "$R" "the canon table drops a last row without a newline" \
  'while IFS=$'"'"'\t'"'"' read -r rx rt rg cx || [ -n "$rx" ]; do' \
  'while IFS=$'"'"'\t'"'"' read -r rx rt rg cx; do'
mut "$R" "the matcher reads a leading-dash pattern as a grep option" \
  'printf '"'"'%s'"'"' "$2" | grep -qiE -e "$1"; return ;;' \
  'printf '"'"'%s'"'"' "$2" | grep -qiE "$1"; return ;;'

# ── #677: in-hunk ---/+++ lines cannot spoof the AUTH-CRITICAL content scan ──
# Each mutant reverts ONE check of route-from-diff 1.7's diff scanner, and the
# #677 block of route-from-diff.test.sh (RFD_SECTION=677) must go red for it.
# MUT_SECTION=677 runs only these (the route-keys suite takes minutes per mutant).
SUITE=rfd677
if [ -z "${MUT_DRY:-}" ]; then
  fresh_copy; b677=$(run_suite "$SP/hooks")
  if [ "$b677" != 0 ]; then
    echo "FAIL: the #677 block is not GREEN on an unmutated copy (failures: ${b677:-no result}) — its mutants certify nothing"
    exit 1
  fi
fi
mut "$R" "#677 an in-hunk --- line is read as a header" \
  '    inh && /^--- / { o = substr' \
  '    /^--- / { o = substr'
mut "$R" "#677 an in-hunk +++ line is read as a header" \
  '    inh && /^\+\+\+ / { n = substr' \
  '    /^\+\+\+ / { n = substr'
mut "$R" "#677 the first @@ does not end the file header" \
  '    /^@@/ { inh = 0 }' \
  '    /^@@/ { }'
mut "$R" "#677 a line before the first diff --git is ignored" \
  '    !seen && $0 !~ /^\r?$/ { bad = 1; exit }' \
  '    !seen && 0 { bad = 1; exit }'
mut "$R" "#677 input with no diff --git line at all is scanned" \
  'END { if (bad || !seen) exit 3;' \
  'END { if (bad) exit 3;'
mut "$R" "#677 per-file state is not reset on diff --git" \
  '{ seen = 1; inh = 1; esc = 0; o = ""; n = ""; sq = 0; next }' \
  '{ seen = 1; inh = 1; esc = 0; next }'
mut "$R" "#677 not-a-git-diff is not an exit" \
  '    3) die "ROUTE_DIFF_FILE is not a git diff' \
  '    3) : "ROUTE_DIFF_FILE is not a git diff'
SUITE=rk

echo
echo "route-keys mutants: $dead killed, $alive alive, $missed missed"
[ "$alive" -eq 0 ] && [ "$missed" -eq 0 ]
