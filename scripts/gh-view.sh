#!/usr/bin/env bash
# gh-view.sh — READ-ONLY gh pr / gh issue views, in allow-listable shapes.
#
# Usage: bash scripts/gh-view.sh pr-view    [N] [--json f,g] [--jq <expr>] [--comments]
#        bash scripts/gh-view.sh pr-checks  [N] [--required]
#        bash scripts/gh-view.sh pr-diff    [N] [--name-only]
#        bash scripts/gh-view.sh pr-list    [--state open|closed|merged|all] [--limit N]
#                                           [--base B] [--head B] [--json f,g] [--jq <expr>]
#        bash scripts/gh-view.sh issue-view N [--json f,g] [--jq <expr>] [--comments]
#
# WHY (LCX 2.0t, fix-only check 4). `Bash(gh pr view:*)` and its siblings ran any
# flags with no prompt. `--jq 'env'` (or a `--template`) prints GH_TOKEN and every
# other variable into the transcript; `-R`/`--repo` points the read at any repo;
# `--web` opens a browser. A deny on the flag's spelling loses to quoting
# (`--j''q`), because the rule sees the command TEXT and gh sees the joined word.
# This script sees the joined argv and passes gh only the flags above, always
# against the current repo; a --jq expression may not read the environment or
# any other input (the same check as gh-read.sh). The bare forms (`gh pr view`,
# `gh pr checks`, `gh pr diff`, `gh pr list`) stay exact allow rules.
#
# Exit: gh's exit code · 1 refused · 2 bad usage.
set -u
# An exported GH_REPO / GH_HOST would point gh at another repository or host (the fresh full round found
# closeout-clear.sh without this check; post-verdict.sh had it). Refused, never silently unset.
if [ -n "${GH_REPO:-}" ] || [ -n "${GH_HOST:-}" ]; then
  echo "gh-view: REFUSED: GH_REPO / GH_HOST is set; this reads only the current repository" >&2; exit 1
fi
die() { echo "gh-view: REFUSED: $1" >&2; exit 1; }
usage() { sed -n '4,9p' "$0" | sed 's/^# //' >&2; exit 2; }

jq_ok() {
  [ -n "$1" ] || usage
  if printf '%s' "$1" | grep -Eq '(^|[^A-Za-z0-9_])(env|input|inputs|import|include|input_filename)([^A-Za-z0-9_]|$)|\$ENV|\$__loc__|\$__prog'; then
    die "the --jq expression reads the environment or another input"
  fi
}
num_ok() { [[ $1 =~ ^[1-9][0-9]{0,6}$ ]] || die "'$1' is not a PR or issue number"; }
branch_ok() { [[ $1 =~ ^[A-Za-z0-9_][A-Za-z0-9._/-]{0,199}$ ]] && [[ $1 != *..* ]] || die "'$1' is not a plain branch name"; }

[ $# -ge 1 ] || usage
SUB=$1; shift
case $SUB in
  pr-view) CMD=(pr view); FLAGS=' --json --jq --comments ' ;;
  pr-checks) CMD=(pr checks); FLAGS=' --required ' ;;
  pr-diff) CMD=(pr diff); FLAGS=' --name-only ' ;;
  pr-list) CMD=(pr list); FLAGS=' --state --limit --base --head --json --jq ' ;;
  issue-view) CMD=(issue view); FLAGS=' --json --jq --comments ' ;;
  *) usage ;;
esac

ARGS=() N=''
while [ $# -gt 0 ]; do
  a=$1
  case $a in
    -*) case $FLAGS in *" $a "*) ;; *) die "flag '$a' is not on gh-view's $SUB list" ;; esac ;;
  esac
  case $a in
    --comments|--required|--name-only) ARGS+=("$a") ;;
    --json) [ $# -ge 2 ] || usage; [[ $2 =~ ^[A-Za-z]+(,[A-Za-z]+)*$ ]] || die "--json takes field names only"; ARGS+=(--json "$2"); shift ;;
    --jq) [ $# -ge 2 ] || usage; jq_ok "$2"; ARGS+=(--jq "$2"); shift ;;
    --state) [ $# -ge 2 ] || usage; case $2 in open|closed|merged|all) ;; *) die "--state is open, closed, merged or all" ;; esac; ARGS+=(--state "$2"); shift ;;
    --limit) [ $# -ge 2 ] || usage; [[ $2 =~ ^[1-9][0-9]{0,2}$ ]] || die "--limit is 1-999"; ARGS+=(--limit "$2"); shift ;;
    --base|--head) [ $# -ge 2 ] || usage; branch_ok "$2"; ARGS+=("$a" "$2"); shift ;;
    -*) usage ;;
    *) [ "$SUB" != pr-list ] && [ -z "$N" ] || usage; num_ok "$a"; N=$a ;;
  esac
  shift
done
[ "$SUB" = issue-view ] && [ -z "$N" ] && usage
[ -n "$N" ] && set -- "$N" || set --
exec gh "${CMD[@]}" "$@" "${ARGS[@]}"
