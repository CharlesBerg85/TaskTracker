#!/usr/bin/env bash
# gh-read.sh — a READ-ONLY GitHub API call, in one fixed, allow-listable shape.
#
# Usage: bash scripts/gh-read.sh <api path> [--paginate] [--jq <expr>] [--content]
#   <api path>  repos/<owner>/<repo>[/...], user, users/<u>[/...], orgs/<o>[/...]
#               ({owner} and {repo} placeholders are fine; gh fills them in)
#   --content   for a contents/ path: print the decoded file (the canon-read fallback)
#
# WHY (LCX 2.0t, #648 + #713). `Bash(gh api:*)` was allow-listed so routine reads
# (canon contents, compare, PR files, comments, commit status, billing usage) never
# prompted. It also passed `gh api … -F body=@<file>` (read any file, post it) and
# `gh api -X PUT …/merge` (write anywhere) with no prompt and no classifier. The
# rule is gone. This script is the read half, kept click-free:
#   - the request is always `gh api -X GET <path>` — no -f/-F/--input/-H/--hostname,
#     so it can neither send a body nor read a local file;
#   - the path is a GitHub API path (no scheme, no host, no `..`, no leading `-`);
#   - a --jq expression may not read the environment (`env`, `$ENV`) or other
#     inputs (`input`, `inputs`, `import`, `include`, `$__loc__`, `$__prog_args`):
#     gh's jq would otherwise print GH_TOKEN into the transcript.
# Writes (a comment PATCH, a sub-issue POST, graphql) are NOT here on purpose: they
# are egress, and stay with the classifier / a prompt.
#
# Exit: gh's exit code · 1 refused · 2 bad usage.
set -u
# An exported GH_REPO / GH_HOST would point gh at another repository or host (the fresh full round found
# closeout-clear.sh without this check; post-verdict.sh had it). Refused, never silently unset.
if [ -n "${GH_REPO:-}" ] || [ -n "${GH_HOST:-}" ]; then
  echo "gh-read: REFUSED: GH_REPO / GH_HOST is set; this reads from github.com for only the current repository" >&2; exit 1
fi
die() { echo "gh-read: REFUSED: $1" >&2; exit 1; }
usage() { echo "usage: bash scripts/gh-read.sh <api path> [--paginate] [--jq <expr>] [--content]" >&2; exit 2; }

[ $# -ge 1 ] || usage
P=$1; shift
PAG=0 JQ='' CONTENT=0 HASJQ=0
while [ $# -gt 0 ]; do
  case $1 in
    --paginate) PAG=1 ;;
    --content) CONTENT=1 ;;
    --jq) [ $# -ge 2 ] || usage; JQ=$2; HASJQ=1; shift ;;
    *) usage ;;
  esac
  shift
done

P=${P#/}
case $P in
  # a `..` SEGMENT climbs out of repos/<o>/<r>; compare's `a...b` is not one
  ''|-*|..|../*|*/..|*/../*|*/..\?*|*://*|*' '*|*\\*) die "'$P' is not a GitHub API path" ;;
esac
[[ $P =~ ^(repos/[A-Za-z0-9._{}-]+/[A-Za-z0-9._{}-]+(/[A-Za-z0-9._,:@/{}=\&?%+-]*)?|user|users/[A-Za-z0-9-]+(/[A-Za-z0-9._/?=\&-]*)?|orgs/[A-Za-z0-9-]+(/[A-Za-z0-9._/?=\&-]*)?)$ ]] \
  || die "'$P' is not a repos/, user, users/ or orgs/ API path"
if [ "$HASJQ" = 1 ]; then
  [ -n "$JQ" ] || usage
  if printf '%s' "$JQ" | grep -Eq '(^|[^A-Za-z0-9_])(env|input|inputs|import|include|input_filename)([^A-Za-z0-9_]|$)|\$ENV|\$__loc__|\$__prog'; then
    die "the --jq expression reads the environment or another input"
  fi
fi
if [ "$CONTENT" = 1 ]; then
  [ "$HASJQ" = 0 ] && [ "$PAG" = 0 ] || die "--content takes no --jq or --paginate"
  case $P in repos/*/contents/*) ;; *) die "--content needs a repos/<o>/<r>/contents/<path> path" ;; esac
  B=$(gh api -X GET "$P" --jq .content) || exit $?
  printf '%s' "$B" | tr -d '\n\r' | base64 -d
  exit $?
fi

set -- -X GET "$P"
[ "$PAG" = 1 ] && set -- "$@" --paginate
[ "$HASJQ" = 1 ] && set -- "$@" --jq "$JQ"
exec gh api "$@"
