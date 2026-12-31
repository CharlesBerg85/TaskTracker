#!/usr/bin/env bash
# levels.test.sh (#748 PR 1) — the four-level resolver (Admin/Senior/Dev/Beginner,
# plus mode.<name> grants): lib-levels.sh's parser and
# lookups, scripts/levels.sh against a fake gh, and session-context.sh's one LEVEL
# line. Deterministic and offline: a fake gh that refuses any call it does not
# model, and throwaway git repos whose origin refs are set by hand.
#
# Usage: bash .claude/hooks/tests/levels.test.sh   (exit 0 = all pass)
set -u
HOOKS_DIR="${LEVELS_HOOKS_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
REPO_ROOT="$(cd "$HOOKS_DIR/../.." && pwd)"
CLI="$REPO_ROOT/scripts/levels.sh"
PASS=0; FAIL=0
command -v jq >/dev/null 2>&1 || { echo "FAIL [levels] this suite needs jq"; echo "levels tests: 0 passed, 1 failed"; exit 1; }
command -v git >/dev/null 2>&1 || { echo "FAIL [levels] this suite needs git"; echo "levels tests: 0 passed, 1 failed"; exit 1; }
native() { cygpath -m "$1" 2>/dev/null || printf '%s' "$1"; }
# The POSIX form, never C:/…: a drive colon in PATH splits the entry and the REAL
# gh runs instead of the fake (G0 asserts it does not).
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
ok()  { PASS=$((PASS+1)); }
bad() { FAIL=$((FAIL+1)); echo "FAIL [levels] $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | head -12 | sed 's/^/       | /'; }
check() { if [ "$2" = "$3" ]; then ok; else bad "$1 — want '$3', got '$2'"; fi; }
has() { case $2 in *"$3"*) ok ;; *) bad "$1 — output lacks '$3'" "$2" ;; esac; }
lacks() { case $2 in *"$3"*) bad "$1 — output has '$3'" "$2" ;; *) ok ;; esac; }
kv() { printf '%s\n' "$1" | sed -n "s/^$2=//p" | head -1; }

# shellcheck source=../lib-levels.sh
. "$HOOKS_DIR/lib-levels.sh"


# The revised shape (#748 comment 7606124679, Charles 2026-12-10): four levels, an
# Admin-only approver list, and one mode grant.
GOOD='version=1
admin=charlesberg85
senior=harry-s
dev=dana-dev
beginner=juan-b
approvers=charlesberg85
mode.ludicrous=harry-s'

# ════ 1. the parser (pure) ═══════════════════════════════════════════════════
lv() { levels_parse "$1" >/dev/null 2>&1; levels_level_of "$2"; printf '%s' "$LEVELS_LEVEL"; }
levels_parse "$GOOD"; check "P1 the revised four-level shape parses" "$LEVELS_STATE" "ok"
check "P2 admin" "$(lv "$GOOD" charlesberg85)" "admin"
levels_parse "$GOOD"; levels_level_of charlesberg85; check "P2b its reason" "$LEVELS_WHY" "listed under admin="
check "P2c senior" "$(lv "$GOOD" harry-s)" "senior"
check "P3 dev" "$(lv "$GOOD" dana-dev)" "dev"
check "P4 a listed beginner" "$(lv "$GOOD" juan-b)" "beginner"
levels_parse "$GOOD"; levels_level_of juan-b; check "P4b its reason" "$LEVELS_WHY" "listed under beginner="
check "P5 an UNLISTED login is beginner" "$(lv "$GOOD" stranger)" "beginner"
levels_parse "$GOOD"; levels_level_of stranger; check "P5b its reason" "$LEVELS_WHY" "not listed: an unlisted login is beginner"
check "P6 an empty login is beginner" "$(lv "$GOOD" '')" "beginner"
check "P7 logins compare case-insensitively (lookup)" "$(lv "$GOOD" CharlesBerg85)" "admin"
check "P8 logins compare case-insensitively (file)" "$(lv "$(printf '%s\n' "$GOOD" | sed 's/^admin=charlesberg85$/admin=CharlesBerg85/; s/^approvers=charlesberg85$/approvers=CHARLESBERG85/')" charlesberg85)" "admin"
CRLF=$(printf '%s\n' "$GOOD" | awk '{ printf "%s\r\n", $0 }')   # awk, not sed: BSD sed writes a literal r
case $CRLF in *$'\r'*) ok ;; *) bad "P9 setup: the CRLF fixture has no CR" ;; esac
check "P9 a CRLF file parses the same" "$(lv "$CRLF" dana-dev)" "dev"
SPACED='# a comment line
version = 1   # trailing comment

admin= charlesberg85
approvers =charlesberg85
senior = harry-s , other-senior
dev=
beginner='
check "P10 comments, blank lines, spaces and an empty list" "$(lv "$SPACED" other-senior)" "senior"
check "P11 a missing level key is an empty list" "$(lv "$(printf '%s\n' "$GOOD" | grep -v '^dev=')" dana-dev)" "beginner"
levels_parse "$(printf '%s\n' "$GOOD" | grep -v '^dev=')"; check "P11b ...and the file is still ok" "$LEVELS_STATE" "ok"
TWOADM=$(printf '%s\n' "$GOOD" | sed 's/^admin=.*/admin=charlesberg85,other-admin/; s/^approvers=.*/approvers=charlesberg85,other-admin/')
check "P12 two admins, both approvers" "$(lv "$TWOADM" other-admin)" "admin"
levels_parse "$TWOADM"; check "P12b ...the file is ok" "$LEVELS_STATE" "ok"
check "P15 no mode lines at all is fine" "$(lv "$(printf '%s\n' "$GOOD" | grep -v '^mode\.')" harry-s)" "senior"

# Every malformed shape: state bad, EVERY login (the admin included) is beginner,
# and nobody (not even the admin) may use a mode.
mal() { # mal <id> <name> <conf> <error substring>
  levels_parse "$3"; local st=$LEVELS_STATE err=$LEVELS_ERR
  check "$1 $2: malformed" "$st" "bad"
  has "$1 $2: the error says why" "$err" "$4"
  levels_level_of charlesberg85
  check "$1 $2: the admin fails closed to beginner" "$LEVELS_LEVEL" "beginner"
  has "$1 $2: the reason says fail-closed" "$LEVELS_WHY" "fail-closed"
  levels_mode_allowed charlesberg85 ludicrous
  check "$1 $2: and no mode for anyone" "$LEVELS_MODE_OK" "no"
}
mal M1 "no version" "$(printf '%s\n' "$GOOD" | grep -v '^version=')" "no version= line"
mal M2 "version=2" "${GOOD/version=1/version=2}" "version=2"
mal M3 "an unknown key" "$GOOD
admins=charlesberg85" "unknown key 'admins'"
mal M3b "a capitalised key (keys are lowercase)" "$GOOD
Dev=someone" "unknown key 'Dev'"
mal M4 "a key given twice" "$GOOD
dev=someone" "key 'dev' is given twice"
mal M5 "one login under two levels" "${GOOD/beginner=juan-b/beginner=juan-b,dana-dev}" "'dana-dev' is listed more than once"
mal M5b "the admin also under senior" "${GOOD/senior=harry-s/senior=harry-s,charlesberg85}" "listed more than once across admin=/senior=/dev=/beginner="
mal M6 "one login twice under one level" "${GOOD/dev=dana-dev/dev=dana-dev,DANA-DEV}" "'dana-dev' is listed more than once"
mal M7 "the retired owner= key" "$GOOD
owner=charlesberg85" "unknown key 'owner'"
mal M8 "a senior approver (only an Admin approves)" "${GOOD/approvers=charlesberg85/approvers=harry-s}" "approver 'harry-s' is not listed under admin="
mal M8b "a beginner approver" "${GOOD/approvers=charlesberg85/approvers=juan-b}" "approver 'juan-b' is not listed under admin="
mal M9 "an unlisted approver" "${GOOD/approvers=charlesberg85/approvers=nobody}" "approver 'nobody' is not listed"
mal M10 "empty approvers" "${GOOD/approvers=charlesberg85/approvers=}" "approvers= is missing or empty"
mal M11 "no admin" "$(printf '%s\n' "$GOOD" | grep -v '^admin=')" "admin= is missing or empty"
mal M12 "an empty admin" "${GOOD/admin=charlesberg85/admin=}" "admin= is missing or empty"
mal M13 "a value that is not a login" "${GOOD/beginner=juan-b/beginner=juan b!}" "not a GitHub login"
mal M14 "an empty list entry" "${GOOD/dev=dana-dev/dev=dana-dev,,x}" "empty entry"
mal M15 "a trailing comma" "${GOOD/dev=dana-dev/dev=dana-dev,}" "empty entry"
mal M16 "a line that is not key=value" "$GOOD
senior harry-s" "is not key=value"
mal M17 "an empty file" "" "no version= line"
mal M18 "a login starting with a dash" "${GOOD/beginner=juan-b/beginner=-juan}" "not a GitHub login"
mal M19 "a 40-character login" "${GOOD/beginner=juan-b/beginner=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}" "not a GitHub login"
mal M20 "twice under approvers" "${GOOD/approvers=charlesberg85/approvers=charlesberg85,charlesberg85}" "listed twice under approvers="
mal M22 "a space inside an entry (a missing comma)" "${GOOD/dev=dana-dev/dev=dana dev}" "not a GitHub login"
# Malformed mode grants: the whole file fails closed, not just the grant.
mal MG10 "mode. with no name" "$GOOD
mode.=harry-s" "is not a mode grant"
mal MG11 "an uppercase mode name" "$GOOD
mode.Design=harry-s" "is not a mode grant"
mal MG12 "a mode name with an underscore" "$GOOD
mode.green_field=harry-s" "is not a mode grant"
mal MG13 "a mode name starting with a digit" "$GOOD
mode.1x=harry-s" "is not a mode grant"
mal MG14 "a grant to a non-login" "${GOOD/mode.ludicrous=harry-s/mode.ludicrous=harry s}" "not a GitHub login"
mal MG15 "a mode granted twice" "$GOOD
mode.ludicrous=dana-dev" "key 'mode.ludicrous' is given twice"
mal MG16 "one login twice in a grant" "${GOOD/mode.ludicrous=harry-s/mode.ludicrous=harry-s,Harry-S}" "names a login twice"
mal MG17 "a grant with an empty entry" "${GOOD/mode.ludicrous=harry-s/mode.ludicrous=harry-s,}" "empty entry"
mal MG18 "mode without a dot" "$GOOD
modeludicrous=harry-s" "unknown key 'modeludicrous'"
# Quoted file text is cut short and stripped of control characters.
LONG=$(printf 'x%.0s' $(seq 1 200))
levels_parse "$GOOD
$LONG"; check "M23 a long bad line is cut in the error" "$([ ${#LEVELS_ERR} -lt 120 ] && echo short || echo "long ${#LEVELS_ERR}")" "short"
levels_parse "$GOOD
bad$(printf '\033')[31mline"; lacks "M24 a control character never reaches the error" "$LEVELS_ERR" "$(printf '\033')"
# A UTF-8 BOM (some Windows editors) is not part of the first key.
check "P13 a leading BOM is ignored" "$(lv "$(printf '\357\273\277')$GOOD" dana-dev)" "dev"
# Only a real login is looked up: "a b" must not match a list holding a and b.
check "P14 a two-word lookup is beginner" "$(lv "${GOOD/senior=harry-s/senior=harry-s,other}" 'harry-s other')" "beginner"
levels_parse "$GOOD"; levels_level_of 'harry-s other'; has "P14b ...not a login" "$LEVELS_WHY" "is not a GitHub login"
# Validators judge the WHOLE string (grep matched line by line, so a valid first
# line passed: found fixing codex cxr-db2972ca605895e8179a's argument advisory).
levels__is_login $'charlesberg85\nx' && bad "V1 a login with a newline passes is_login" || ok
levels__is_login 'charlesberg85' && ok || bad "V1b a plain login fails is_login"
levels__is_mode $'ludicrous\nallowed=yes' && bad "V2 a mode name with a newline passes is_mode" || ok
levels__is_mode 'ludicrous' && ok || bad "V2b a plain mode name fails is_mode"
levels__is_mode 'Ludicrous' && bad "V2c an uppercase mode name passes" || ok
levels__is_login 'Ab' && bad "V2d an uppercase login passes is_login (callers lowercase first)" || ok
check "V3 an admin login + newline is not the admin" "$(lv "$GOOD" $'charlesberg85\nx')" "beginner"
levels_parse "$GOOD"; levels_mode_allowed $'harry-s\nx' ludicrous; check "V4 a granted login + newline holds no mode" "$LEVELS_MODE_OK" "no"
levels_parse "$GOOD"; levels_mode_allowed harry-s $'ludicrous\nx'; check "V5 a granted mode name + newline is no mode" "$LEVELS_MODE_OK" "no"
levels_parse "$GOOD"; levels_mode_allowed harry-s $'ludicrous\nallowed=yes'; lacks "V5b ...and its reason carries no newline" "$LEVELS_MODE_WHY" $'\n'
# A parse after a bad one starts clean (no list carried over).
levels_parse "$GOOD" >/dev/null; levels_parse "version=1"; check "M21 a bad parse leaves no lists behind" "[$LEVELS_ADMIN|$LEVELS_SENIOR|$LEVELS_DEV|$LEVELS_BEGINNER|$LEVELS_MODES]" "[||||]"

# ════ 1b. mode grants ═══════════════════════════════════════════════════════
mok() { levels_parse "$1" >/dev/null 2>&1; levels_mode_allowed "$2" "$3"; printf '%s' "$LEVELS_MODE_OK"; }
levels_parse "$GOOD"; check "MG1 the grant parses" "$(levels_mode_logins ludicrous)" "harry-s"
check "MG1b an ungranted mode has no logins" "$(levels_mode_logins design)" ""
check "MG2 a granted senior may use the mode" "$(mok "$GOOD" harry-s ludicrous)" "yes"
levels_parse "$GOOD"; levels_mode_allowed harry-s ludicrous; check "MG2b its reason" "$LEVELS_MODE_WHY" "granted by mode.ludicrous="
check "MG3 the admin may use any mode, granted or not" "$(mok "$GOOD" charlesberg85 design)" "yes"
check "MG3b ...and a granted one too" "$(mok "$GOOD" CharlesBerg85 ludicrous)" "yes"
check "MG4 a senior may not use an ungranted mode" "$(mok "$GOOD" harry-s design)" "no"
levels_parse "$GOOD"; levels_mode_allowed harry-s design; has "MG4b its reason" "$LEVELS_MODE_WHY" "Admin-only unless mode.design="
check "MG5 an ungranted dev" "$(mok "$GOOD" dana-dev ludicrous)" "no"
check "MG6 a beginner" "$(mok "$GOOD" juan-b ludicrous)" "no"
check "MG7 an unlisted login" "$(mok "$GOOD" stranger ludicrous)" "no"
check "MG8 no login" "$(mok "$GOOD" '' ludicrous)" "no"
check "MG9 a grant is case-insensitive on the login" "$(mok "$GOOD" HARRY-S ludicrous)" "yes"
MULTI=$(printf '%s\n' "$GOOD" | sed 's/^mode\.ludicrous=.*/mode.ludicrous=harry-s, dana-dev/')
MULTI="$MULTI
mode.design="
check "MG20 a grant to two logins: the second" "$(mok "$MULTI" dana-dev ludicrous)" "yes"
check "MG21 an empty grant parses and grants nobody" "$(mok "$MULTI" harry-s design)" "no"
check "MG21b ...but the admin still may" "$(mok "$MULTI" charlesberg85 design)" "yes"
check "MG22 a bad mode name in a lookup is no" "$(mok "$GOOD" charlesberg85 'ludicrous x')" "no"
check "MG23 the grant names a mode, not a prefix" "$(mok "$GOOD" harry-s ludicrou)" "no"
# A granted mode does not change the login's level.
check "MG24 a grant is not a promotion" "$(lv "$GOOD" harry-s)" "senior"

# ════ 2. the stricter of two ═════════════════════════════════════════════════
check "S1 senior + dev = dev" "$(levels_stricter senior dev)" "dev"
check "S2 dev + senior = dev (order)" "$(levels_stricter dev senior)" "dev"
check "S3 dev + beginner = beginner" "$(levels_stricter dev beginner)" "beginner"
check "S4 beginner + senior = beginner" "$(levels_stricter beginner senior)" "beginner"
check "S5 senior + senior = senior" "$(levels_stricter senior senior)" "senior"
check "S6 an unknown word is beginner" "$(levels_stricter senior Senior)" "beginner"
check "S7 an empty level is beginner" "$(levels_stricter '' dev)" "beginner"
check "S8 admin + senior = senior" "$(levels_stricter admin senior)" "senior"
check "S9 admin + admin = admin" "$(levels_stricter admin admin)" "admin"
check "S10 beginner + admin = beginner" "$(levels_stricter beginner admin)" "beginner"
check "S11 'Admin' is not a level word" "$(levels_stricter Admin admin)" "beginner"
check "S12 titles" "$(levels_title admin)/$(levels_title senior)/$(levels_title dev)/$(levels_title beginner)/$(levels_title x)" "Admin/Senior/Dev/Beginner/Beginner"

# ════ fake gh ════════════════════════════════════════════════════════════════
GHS="$TMP/ghs"; mkdir -p "$TMP/shim" "$GHS"
cat > "$TMP/shim/gh" <<'SHIM'
#!/bin/bash
# fake gh: the repo's default branch, its levels.conf (contents API), the login.
S=${GHS:?}; echo "$*" >> "$S/calls"
[ "${GH_FAIL:-0}" = 1 ] && { echo "gh: Bad Gateway (HTTP 502)" >&2; exit 1; }
if [ "$1" = config ] && [ "$2" = get ]; then
  [ "${GH_USER_FAIL:-0}" = 1 ] && exit 1
  printf '%s\n' "${GH_LOGIN:-}"; exit 0
fi
[ "$1" = api ] || { echo "fake gh: unmodelled call: $*" >&2; exit 1; }
shift
[ "$1" = --hostname ] || { echo "fake gh: no --hostname: $*" >&2; exit 1; }
[ "$2" = github.com ] || { echo "fake gh: wrong host $2" >&2; exit 1; }
shift 2
path=$1; shift
[ "${1:-}" = --jq ] || { echo "fake gh: no --jq: $*" >&2; exit 1; }
q=$2
case $path in
  user) [ "${GH_USER_FAIL:-0}" = 1 ] && { echo "gh: HTTP 401" >&2; exit 1; }
        jq -nr --arg l "${GH_LOGIN:-}" '{login: $l}' | jq -r "$q" ;;
  repos/lettuce-labs/demo|repos/Lettuce-Labs/demo)
        jq -n --arg b "${GH_DEFAULT:-main}" '{default_branch: $b}' | jq -r "$q" ;;
  repos/Lettuce-Labs/demo/contents/.claude/levels.conf\?ref=*)
        [ "${path#*ref=}" = "${GH_DEFAULT_ENC:-${GH_DEFAULT:-main}}" ] || { echo "fake gh: read from ref ${path#*ref=}, not the (encoded) default branch" >&2; exit 1; }
        [ -f "$S/conf" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
        jq -n --arg c "$(base64 < "$S/conf")" --arg s "0123456789abcdef0123456789abcdef01234567" \
          '{sha: $s, encoding: "base64", content: $c}' | jq -r "$q" ;;
  *) echo "fake gh: unmodelled path: $path" >&2; exit 1 ;;
esac
SHIM
chmod +x "$TMP/shim/gh"
export GHS PATH="$TMP/shim:$PATH"
# THE STUB MUST BE THE gh THAT RUNS (a C:/ HOME can split PATH and run the real
# binary). Asserted, not assumed.
_g=$(command -v gh)
check "G0 the fake gh resolves first" "$(native "$_g")" "$(native "$TMP/shim/gh")"
check "G0b and it answers" "$(GH_LOGIN=probe gh config get -h github.com user)" "probe"
# ...through the same deadline wrapper the library uses (timeout + env, which
# search PATH themselves).
check "G0c and the library's wrapper reaches it" "$(GH_LOGIN=probe prslot_deadline 5 env -u GH_HOST gh config get -h github.com user)" "probe"

# A checkout whose origin is github.com/Lettuce-Labs/demo, origin/main set by hand.
mkrepo() { # mkrepo <dir> [conf text for origin/main]
  local d=$1
  git init -q -b main "$d" 2>/dev/null || { git init -q "$d"; git -C "$d" checkout -q -b main; }
  git -C "$d" config user.email t@t; git -C "$d" config user.name t
  git -C "$d" config commit.gpgsign false; git -C "$d" config core.autocrlf false
  git -C "$d" remote add origin https://github.com/Lettuce-Labs/demo.git
  echo x > "$d/README"; git -C "$d" add README
  if [ $# -ge 2 ]; then mkdir -p "$d/.claude"; printf '%s\n' "$2" > "$d/.claude/levels.conf"; git -C "$d" add .claude/levels.conf; fi
  git -C "$d" commit -q -m init
  git -C "$d" update-ref refs/remotes/origin/main "$(git -C "$d" rev-parse HEAD)"
  git -C "$d" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
}
R="$TMP/r1"; mkrepo "$R" "$GOOD"
setconf() { if [ $# -ge 1 ]; then printf '%s\n' "$1" > "$GHS/conf"; else rm -f "$GHS/conf"; fi; }
cli() { bash "$CLI" "$@" --dir "$R" 2>&1; }

# ════ 3. scripts/levels.sh, remote (gh api) ══════════════════════════════════
setconf "$GOOD"; : > "$GHS/calls"
o=$(GH_LOGIN=CharlesBerg85 cli); rc=$?
check "C1 show: exit 0 on a good file" "$rc" "0"
check "C1b show names the gh api user login" "$(kv "$o" login)" "charlesberg85"
check "C1c ...as admin" "$(kv "$o" level)" "admin"
check "C1d conf=ok" "$(kv "$o" conf)" "ok"
has "C1e source is gh api, default branch, blob" "$(kv "$o" source)" "Lettuce-Labs/demo@main .claude/levels.conf (blob 0123456, gh api)"
check "C1f the table: approvers" "$(kv "$o" approvers)" "charlesberg85"
check "C1g the table: unlisted" "$(kv "$o" unlisted)" "beginner"
has "C1h report only" "$o" "enforced=no"
has "C1i the login came from gh api user" "$(cat "$GHS/calls")" "api --hostname github.com user --jq .login"
check "C1j the table: admin" "$(kv "$o" admin)" "charlesberg85"
check "C1k the table: senior" "$(kv "$o" senior)" "harry-s"
check "C1l the table: the mode grant" "$(kv "$o" mode.ludicrous)" "harry-s"
lacks "C1m no owner= any more" "$o" "owner="
o=$(GH_LOGIN=harry-s cli); check "C2a a senior's own show" "$(kv "$o" level)" "senior"
o=$(GH_LOGIN=juan-b cli); check "C2 a beginner's own show" "$(kv "$o" level)" "beginner"
o=$(GH_LOGIN=stranger cli); check "C3 an unlisted login's show" "$(kv "$o" level)" "beginner"
has "C3b ...says unlisted" "$(kv "$o" why)" "not listed"
has "C3c ...and what a beginner cannot do" "$(kv "$o" cannot)" "merge without an Admin's approval"
# The level descriptions follow Charles's final Senior/Admin split (#748, 2026-12-10).
o=$(cli check harry-s)
has "D1 senior can: secrets, OAuth scope, PII, prod data" "$(kv "$o" can)" "clears secrets, OAuth scope, PII and prod-data steps"
has "D2 senior cannot: migrations, branch rules, hooks, levels.conf" "$(kv "$o" cannot)" "migrations, branch rules, hook files or levels.conf"
has "D3 senior cannot approve a Beginner's PR" "$(kv "$o" cannot)" "approving Beginner PRs"
o=$(cli check charlesberg85)
has "D4 admin: the only level for migrations and levels.conf" "$(kv "$o" can)" "the only level for migrations, branch rules, hook files and levels.conf"
check "D5 admin cannot: nothing" "$(kv "$o" cannot)" "nothing"
o=$(cli check dana-dev); has "D6 dev cannot clear Senior's steps" "$(kv "$o" cannot)" "Senior's clearances"
check "D7 an unknown level word is described as beginner" "$(levels_can Admin)" "$(levels_can beginner)"
o=$(cli check dana-dev); rc=$?; check "C4 check <login>" "$(kv "$o" level)" "dev"; check "C4b exit 0" "$rc" "0"
o=$(cli --login Dana-Dev); check "C5 --login, case folded" "$(kv "$o" level)" "dev"
o=$(GH_USER_FAIL=1 cli); rc=$?
check "C6 gh cannot name the login: beginner" "$(kv "$o" level)" "beginner"
check "C6b login=unknown" "$(kv "$o" login)" "unknown"
has "C6c reason" "$(kv "$o" why)" "fail-closed: no GitHub login"
check "C6d the file itself was fine (exit 0)" "$rc" "0"
# The stricter of two, end to end.
o=$(cli stricter juan-b charlesberg85); check "C7 a beginner's PR merged by the admin is judged beginner" "$(kv "$o" level)" "beginner"
o=$(cli stricter dana-dev charlesberg85); check "C8 a dev's PR merged by the admin is judged dev" "$(kv "$o" level)" "dev"
o=$(cli stricter charlesberg85 dana-dev); check "C9 the admin's PR merged by a dev session is judged dev" "$(kv "$o" level)" "dev"
o=$(cli stricter charlesberg85 charlesberg85); check "C10 admin by admin" "$(kv "$o" level)" "admin"
o=$(cli stricter harry-s charlesberg85); check "C10b a senior's PR merged by the admin is judged senior" "$(kv "$o" level)" "senior"
o=$(cli stricter charlesberg85 stranger); check "C11 an unlisted merger makes it beginner" "$(kv "$o" level)" "beginner"
# Mode grants, end to end.
o=$(cli mode ludicrous --login harry-s); rc=$?
check "CM1 a granted senior: allowed=yes" "$(kv "$o" allowed)" "yes"; check "CM1b exit 0" "$rc" "0"
check "CM1c mode= echoed" "$(kv "$o" mode)" "ludicrous"
o=$(cli mode ludicrous --login dana-dev); check "CM2 an ungranted dev: allowed=no" "$(kv "$o" allowed)" "no"
o=$(GH_LOGIN=charlesberg85 cli mode design); check "CM3 your own login (the admin), any mode" "$(kv "$o" allowed)" "yes"
o=$(cli mode ludicrous --login juan-b); check "CM4 a beginner: allowed=no" "$(kv "$o" allowed)" "no"
# Reads the DEFAULT branch the API names, not a hard-coded main.
: > "$GHS/calls"; o=$(GH_DEFAULT=proving-grounds GH_LOGIN=charlesberg85 cli); rc=$?
check "C12 a non-main default branch is read" "$(kv "$o" level)" "admin"
has "C12b ...at ref=<default>" "$(cat "$GHS/calls")" "contents/.claude/levels.conf?ref=proving-grounds"
# Any legal default-branch name is read, percent-encoded (codex cxr-db2972ca605895e8179a).
: > "$GHS/calls"; o=$(GH_DEFAULT='release+stable' GH_DEFAULT_ENC='release%2Bstable' GH_LOGIN=charlesberg85 cli)
check "R2 a default branch with '+' is read" "$(kv "$o" level)" "admin"
has "R2b ...at its encoded ref" "$(cat "$GHS/calls")" "?ref=release%2Bstable"
o=$(GH_DEFAULT='bad..name' GH_LOGIN=charlesberg85 cli); rc=$?
check "R3 a name git refuses as a branch: conf=error" "$(kv "$o" conf)/$rc" "error/3"
check "R4 urlencode keeps unreserved and /" "$(levels__urlencode 'a/b-c_d.e~f9')" "a/b-c_d.e~f9"
check "R4b ...encodes the rest byte by byte" "$(levels__urlencode "r+s@x=y $(printf '\303\251')")" "r%2Bs%40x%3Dy%20%C3%A9"
# Only LINE-END CRs are dropped: a CR inside a key or a login fails closed, as the
# local reader already did (codex cxr-db2972ca605895e8179a).
setconf "${GOOD/admin=charlesberg85/ad$'\r'min=charlesberg85}"; o=$(GH_LOGIN=charlesberg85 cli)
check "R1 a CR inside a key is malformed (remote)" "$(kv "$o" conf)" "bad"
check "R1b ...and the would-be admin is beginner" "$(kv "$o" level)" "beginner"
setconf "${GOOD/admin=charlesberg85/admin=charles$'\r'berg85}"; o=$(GH_LOGIN=charlesberg85 cli)
check "R1c a CR inside a login is malformed (remote)" "$(kv "$o" conf)" "bad"
levels_parse "${GOOD/admin=charlesberg85/admin=charles$'\r'berg85}"; check "R1d ...as the local reader's parser says" "$LEVELS_STATE" "bad"
setconf "$GOOD"
# No argument can forge an output field.
o=$(cli check $'nobody\nlevel=admin'); rc=$?
check "I1 a newline in a login forges no level= line" "$(printf '%s\n' "$o" | grep -c '^level=')" "1"
check "I1b ...and the one there is beginner" "$(kv "$o" level)" "beginner"
o=$(cli stricter $'juan-b\nlevel=admin' charlesberg85)
check "I2 stricter: one level= line" "$(printf '%s\n' "$o" | grep -c '^level=')" "1"
check "I2b author_level is its own line" "$(kv "$o" author_level)" "beginner"
check "I2c merger_level is its own line" "$(kv "$o" merger_level)" "admin"
o=$(cli mode $'ludicrous\nallowed=yes' --login juan-b)
check "I3 mode: no forged allowed= line" "$(printf '%s\n' "$o" | grep -c '^allowed=')" "1"
check "I3b ...and it is no" "$(kv "$o" allowed)" "no"
# Fail closed: missing, malformed, gh error.
setconf; o=$(GH_LOGIN=charlesberg85 cli); rc=$?
check "F1 no file on the default branch: exit 3" "$rc" "3"
check "F1b conf=missing" "$(kv "$o" conf)" "missing"
check "F1c the admin is beginner" "$(kv "$o" level)" "beginner"
has "F1d it says to commit one" "$(kv "$o" why)" "claude-md/levels.conf.template"
o=$(cli mode ludicrous --login charlesberg85); rc=$?
check "F1e no file: no mode, even for the admin" "$(kv "$o" allowed)" "no"; check "F1f ...exit 3" "$rc" "3"
setconf "${GOOD/version=1/version=9}"; o=$(GH_LOGIN=charlesberg85 cli); rc=$?
check "F2 a malformed remote file: exit 3" "$rc" "3"
check "F2b conf=bad" "$(kv "$o" conf)" "bad"
check "F2c the admin is beginner" "$(kv "$o" level)" "beginner"
has "F2d it names the bad line" "$(kv "$o" why)" "version=9"
setconf "$GOOD
mode.Bad=harry-s"; o=$(cli mode ludicrous --login harry-s); rc=$?
check "F2e a malformed grant: the good grant is void too" "$(kv "$o" allowed)" "no"
check "F2f ...conf=bad, exit 3" "$(kv "$o" conf)/$rc" "bad/3"
setconf ""; o=$(GH_LOGIN=charlesberg85 cli); check "F3 an empty remote file is malformed" "$(kv "$o" conf)" "bad"
check "F3b ...and beginner" "$(kv "$o" level)" "beginner"
setconf "$CRLF"; o=$(GH_LOGIN=charlesberg85 cli); check "F4 a CRLF remote file reads" "$(kv "$o" level)" "admin"
setconf "$GOOD"; o=$(GH_FAIL=1 GH_LOGIN=charlesberg85 cli); rc=$?
check "F5 gh errors: exit 3" "$rc" "3"
check "F5b conf=error" "$(kv "$o" conf)" "error"
check "F5c the admin is beginner" "$(kv "$o" level)" "beginner"
# A BRANCH CANNOT PROMOTE ITSELF: the working tree and the current branch say
# juan-b is admin; origin's default branch (gh) says beginner.
git -C "$R" checkout -q -b promote-me
printf '%s\n' "${GOOD/beginner=juan-b/beginner=}" | sed 's/^admin=charlesberg85$/admin=charlesberg85,juan-b/' > "$R/.claude/levels.conf"
git -C "$R" commit -q -am "promote juan"
grep -q 'admin=charlesberg85,juan-b' "$R/.claude/levels.conf" && ok || bad "B0 setup: the branch-side promotion is not in place"
o=$(GH_LOGIN=juan-b cli); check "B1 a branch-side edit is ignored (gh api)" "$(kv "$o" level)" "beginner"
o=$(GH_LOGIN=juan-b cli --local); check "B2 a branch-side edit is ignored (origin/HEAD)" "$(kv "$o" level)" "beginner"
has "B2b --local says it is advisory" "$(kv "$o" source)" "local ref, advisory"
# Usage.
bash "$CLI" --bogus >/dev/null 2>&1; check "U1 an unknown flag is usage (2)" "$?" "2"
bash "$CLI" check >/dev/null 2>&1; check "U2 check without a login is usage (2)" "$?" "2"
bash "$CLI" stricter a >/dev/null 2>&1; check "U3 stricter with one login is usage (2)" "$?" "2"
bash "$CLI" show extra >/dev/null 2>&1; check "U4 show with an argument is usage (2)" "$?" "2"
bash "$CLI" mode >/dev/null 2>&1; check "U5 mode without a name is usage (2)" "$?" "2"

# ════ 4. the local (advisory) reader ═════════════════════════════════════════
R2="$TMP/r2"; mkrepo "$R2"
levels_read_local "$R2"; check "L1 no file on origin/HEAD: missing" "$LEVELS_STATE" "missing"
R3="$TMP/r3"; git init -q "$R3"; echo x > "$R3/f"; git -C "$R3" -c core.autocrlf=false add f; git -C "$R3" -c core.autocrlf=false -c user.email=t@t -c user.name=t -c commit.gpgsign=false commit -q -m i
levels_read_local "$R3"; check "L2 no origin ref at all: error" "$LEVELS_STATE" "error"
levels_level_of charlesberg85; check "L2b ...and beginner" "$LEVELS_LEVEL" "beginner"
levels_read_remote "$R3"; check "L3 no origin URL: the remote reader errors" "$LEVELS_STATE" "error"

# ════ 5. session-context.sh (one report line) ════════════════════════════════
sc() { (cd "$1" && CLAUDE_PROJECT_DIR="$1" OBS_LOG=/nonexistent bash "$2/session-context.sh" </dev/null 2>&1); }
git -C "$R" checkout -q main
o=$(GH_LOGIN=CharlesBerg85 sc "$R" "$HOOKS_DIR"); rc=$?
check "H1 session-context exits 0" "$rc" "0"
has "H1b it prints the level" "$o" "[hooks] LEVEL: charlesberg85 = Admin (listed under admin="
has "H1c from origin/HEAD, labelled advisory" "$o" "local ref, advisory"
has "H1d and says report only" "$o" "REPORT ONLY"
o=$(GH_LOGIN=juan-b sc "$R2" "$HOOKS_DIR")
has "H2 no file: fail-closed Beginner" "$o" "[hooks] LEVEL: juan-b = Beginner (fail-closed: no .claude/levels.conf on origin/main"
o=$(GH_USER_FAIL=1 sc "$R" "$HOOKS_DIR")
has "H3 no stored login: unknown login = Beginner" "$o" "[hooks] LEVEL: unknown login = Beginner"
# No network at session start: only `gh config get`, never `gh api`.
: > "$GHS/calls"; GH_LOGIN=charlesberg85 sc "$R" "$HOOKS_DIR" >/dev/null
lacks "H4 session start makes no gh api call" "$(cat "$GHS/calls")" "api "
# An older vend without lib-levels.sh: no LEVEL line, the hook still runs.
OLD="$TMP/oldhooks"; mkdir -p "$OLD"; cp "$HOOKS_DIR/session-context.sh" "$OLD/"
o=$(GH_LOGIN=charlesberg85 sc "$R" "$OLD"); rc=$?
check "H5 without lib-levels.sh the hook exits 0" "$rc" "0"
lacks "H5b ...and prints no LEVEL line" "$o" "LEVEL:"
# A library that fails to load never kills the hook.
BRK="$TMP/brokenhooks"; mkdir -p "$BRK"; cp "$HOOKS_DIR/session-context.sh" "$BRK/"; printf 'exit 7\n' > "$BRK/lib-levels.sh"
o=$(GH_LOGIN=charlesberg85 sc "$R" "$BRK"); rc=$?
check "H6 a broken lib-levels.sh: the hook exits 0" "$rc" "0"
lacks "H6b ...and prints no LEVEL line" "$o" "LEVEL:"

echo "levels tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
