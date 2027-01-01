#!/usr/bin/env bash
# levels.sh — who is Admin, Senior, Dev or Beginner in this project (#748 PR 1).
# Version 1.0.
#
# REPORT ONLY: nothing reads a level to refuse anything yet (the merge and PR gates
# start in #748 PR 2). The file, its rules and the fail-closed defaults live in
# .claude/hooks/lib-levels.sh; this is its CLI.
#
# USAGE  bash scripts/levels.sh [command] [flags]
#   show                  (default) your level: the login `gh api user` names,
#                         looked up in .claude/levels.conf on origin's default
#                         branch, read through gh. Then the whole table.
#   check <login>         that login's level (same as: show --login <login>).
#   stricter <a> <b>      the level a merge of <a>'s PR by <b> is judged at: the
#                         stricter of the two logins' levels.
#   mode <name>           may you (or --login) use mode <name>, e.g. ludicrous?
#                         An Admin may use every mode; anyone else only when
#                         levels.conf grants it (mode.<name>=<logins>).
#   Flags:
#   --login <login>       look up this login instead of yours (show, mode).
#   --local               read the fetched origin/HEAD commit instead of GitHub,
#                         offline. ADVISORY: a local ref is not proof.
#   --dir <path>          the checkout to read origin from (default: this one).
#
# OUTPUT (stdout) key=value lines: login=, level=, why=, conf=ok|missing|bad|error,
# can=, cannot= (what the level allows and withholds; report only), source=,
# then (show) the table and any mode.<name>= grants; (mode) mode= and
# allowed=yes|no. Every failure to read or parse the file, and an
# unknown login, prints level=beginner with why=fail-closed: … (never an error
# that leaves the level unsaid).
# EXIT 0 the file was read and parsed · 3 it was not (the level printed is the
# fail-closed beginner) · 2 usage.
set -u

usage() { sed -n '2,/^set -u$/p' "$0" | sed '$d; s/^# \{0,1\}//'; }
die_usage() { echo "levels: $1 (bash scripts/levels.sh --help)" >&2; exit 2; }

HERE=$(cd "$(dirname "$0")" && pwd)
LIB="$HERE/../.claude/hooks/lib-levels.sh"
[ -r "$LIB" ] || { echo "levels: $LIB is missing; every login is Beginner until it is vended" >&2; echo "level=beginner"; echo "why=fail-closed: lib-levels.sh is missing"; exit 3; }
# shellcheck source=../.claude/hooks/lib-levels.sh
. "$LIB"

CMD=show
case ${1:-} in
  -h|--help|help) usage; exit 0 ;;
  show|check|stricter|mode) CMD=$1; shift ;;
esac
LOGIN=''; LOCAL=0; DIR=.; ARGS=()
while [ $# -gt 0 ]; do
  case $1 in
    --login) [ $# -ge 2 ] || die_usage "--login needs a value"; LOGIN=$2; shift ;;
    --dir) [ $# -ge 2 ] || die_usage "--dir needs a value"; DIR=$2; shift ;;
    --local) LOCAL=1 ;;
    -h|--help) usage; exit 0 ;;
    --*) die_usage "unknown flag '$1'" ;;
    *) ARGS+=("$1") ;;
  esac
  shift
done
case $CMD in
  show) [ ${#ARGS[@]} -eq 0 ] || die_usage "show takes no arguments (did you mean: check <login>?)" ;;
  check) [ ${#ARGS[@]} -eq 1 ] || die_usage "check takes one login"; [ -z "$LOGIN" ] || die_usage "check takes its login as an argument, not --login"; LOGIN=${ARGS[0]} ;;
  stricter) [ ${#ARGS[@]} -eq 2 ] || die_usage "stricter takes two logins"; [ -z "$LOGIN" ] || die_usage "stricter takes no --login" ;;
  mode) [ ${#ARGS[@]} -eq 1 ] || die_usage "mode takes one mode name (e.g. mode ludicrous)" ;;
esac

if [ "$LOCAL" = 1 ]; then levels_read_local "$DIR"; else levels_read_remote "$DIR"; fi
RC=0; [ "$LEVELS_STATE" = ok ] || RC=3
SRC=${LEVELS_SRC:-unread}

if [ "$CMD" = stricter ]; then
  levels_level_of "${ARGS[0]}"; LA=$LEVELS_LEVEL; WA=$LEVELS_WHY
  levels_level_of "${ARGS[1]}"; LB=$LEVELS_LEVEL; WB=$LEVELS_WHY
  # Every echoed argument goes through levels__show (no control characters, so
  # no newline can forge a key=value line), and one field per line.
  echo "author=$(levels__show "$(levels__lower "${ARGS[0]}")")"
  echo "author_level=$LA"
  echo "merger=$(levels__show "$(levels__lower "${ARGS[1]}")")"
  echo "merger_level=$LB"
  echo "level=$(levels_stricter "$LA" "$LB")"
  echo "why=the stricter of the author's ($WA) and the merger's ($WB)"
  echo "conf=$LEVELS_STATE"
  echo "source=$SRC"
  [ -z "$LEVELS_SRC_ERR" ] || echo "error=$LEVELS_SRC_ERR"
  exit "$RC"
fi

if [ -z "$LOGIN" ]; then
  if [ "$LOCAL" = 1 ]; then LOGIN=$(levels_login_local); else LOGIN=$(levels_login_remote); fi
fi
levels_level_of "$LOGIN"
_shown=$(levels__show "$LOGIN")
echo "login=${_shown:-unknown}"
echo "level=$LEVELS_LEVEL"
echo "why=$LEVELS_WHY"
echo "can=$(levels_can "$LEVELS_LEVEL")"
echo "cannot=$(levels_cannot "$LEVELS_LEVEL")"
if [ "$CMD" = mode ]; then
  levels_mode_allowed "$LOGIN" "${ARGS[0]}"
  echo "mode=$(levels__show "${ARGS[0]}")"
  echo "allowed=$LEVELS_MODE_OK"
  echo "mode_why=$LEVELS_MODE_WHY"
fi
echo "conf=$LEVELS_STATE"
echo "source=$SRC"
[ -z "$LEVELS_SRC_ERR" ] || echo "error=$LEVELS_SRC_ERR"
if [ "$CMD" = show ] && [ "$LEVELS_STATE" = ok ]; then
  echo "admin=$(printf '%s' "$LEVELS_ADMIN" | tr ' ' ',')"
  echo "senior=$(printf '%s' "$LEVELS_SENIOR" | tr ' ' ',')"
  echo "dev=$(printf '%s' "$LEVELS_DEV" | tr ' ' ',')"
  echo "beginner=$(printf '%s' "$LEVELS_BEGINNER" | tr ' ' ',')"
  echo "approvers=$(printf '%s' "$LEVELS_APPROVERS" | tr ' ' ',')"
  while IFS= read -r _m; do
    [ -n "$_m" ] || continue
    _n=${_m%% *}; _l=''; case $_m in *' '*) _l=${_m#* } ;; esac
    echo "mode.$_n=$(printf '%s' "$_l" | tr ' ' ',')"
  done <<EOF
$LEVELS_MODES
EOF
  echo "unlisted=beginner"
  echo "modes=Admin-only unless granted"
fi
echo "enforced=no (report only until #748 PR 2)"
exit "$RC"
