#!/usr/bin/env bash
# post-verdict.sh — post the CODEX-VERDICT block that /codex-review produced,
# as its own comment on a PR in THIS repo, through one fixed command shape.
#
# Usage: bash scripts/post-verdict.sh <PR number> <verdict file>
#
# WHY THIS EXISTS (#601, LCX 2.0t). The auto-mode classifier refused a chip's
# `gh pr comment <n> --body-file <verdict>` as "CI Bypass" / "External System
# Writes": it cannot tell canon's review machinery from an agent approving its
# own work. The merge gate REQUIRES that comment, so the PR stalled until
# Charles clicked Allow in the chip. This script is a named, allow-listed shape
# (patterns/allow-listed-wrappers.md) that puts a mechanical check where the
# classifier's guess was:
#
#   - the file is exactly ONE `<!-- CODEX-VERDICT v1 ... -->` block: known
#     field names only, each once, plain values, nothing before or after it.
#     So this command can post a verdict block and nothing else; it is not a
#     general egress channel (#648);
#   - its targetSHA is a commit of THAT PR (the head, or the pre-merge head a
#     range review saved, which the gate carries forward);
#   - its run id is not already posted on the PR (the gate refuses a second
#     copy anyway; this refuses before the noise);
#   - the PR is OPEN, in the current repo (no -R: the shape is fixed).
#
# It does NOT judge the verdict. The merge gate (admin-merge-gate.sh) does:
# executor fingerprint, freshness, PASS. A hand-written block passes this
# script and still fails the gate, exactly as it would if posted by hand.
#
# Exit: 0 posted · 1 refused (reason on stderr) · 2 bad usage · 3 gh failed.
set -u

GH=gh   # no override: a stub comes first on PATH in the tests, never from an env var
# The block goes to THIS repo only: an exported GH_REPO / GH_HOST would redirect gh (codex r1 advisory).
if [ -n "${GH_REPO:-}" ] || [ -n "${GH_HOST:-}" ]; then
  echo "post-verdict: REFUSED: GH_REPO / GH_HOST is set; this posts only to the current repository" >&2; exit 1
fi
die() { echo "post-verdict: REFUSED: $1" >&2; exit 1; }
usage() { echo "usage: bash scripts/post-verdict.sh <PR number> <verdict file>" >&2; exit 2; }

[ $# -eq 2 ] || usage
PR=$1 FILE=$2
case $PR in ''|*[!0-9]*|0*) usage ;; esac
[ ${#PR} -le 7 ] || usage
# A secret-named path is refused before it is opened (#648): this command runs
# with no prompt, so it must not be a way to read one. And from here on no
# message quotes the file: a refusal names the rule, never the content.
case /$FILE in */.ssh/*|*/.aws/*|*/.config/gh/*|*/.gnupg/*|*/.docker/config.json|*/.claude/.credentials.json|*/.codex/auth.json)
  die "'$FILE' is inside a credential store; a verdict file never is" ;; esac
case ${FILE##*/} in .env|.env.*|.envrc|.envrc.*|*.pem|*.key|id_rsa*|id_ed25519*|id_ecdsa*|.netrc|.npmrc|.pypirc|.git-credentials|credentials*|*.p12|*.pfx)
  die "'${FILE##*/}' is a secret-file name; a verdict file never is" ;; esac
[ -f "$FILE" ] && [ ! -L "$FILE" ] || die "'$FILE' is not a regular file"
SIZE=$(wc -c < "$FILE" | tr -d ' ')
[ "$SIZE" -le 4096 ] || die "'$FILE' is $SIZE bytes; a verdict block is under 4096"

# The block, CR-stripped (a Windows editor may have saved CRLF).
BODY=$(tr -d '\r' < "$FILE")
FIRST=$(printf '%s\n' "$BODY" | sed -n 1p)
LAST=$(printf '%s\n' "$BODY" | sed -n '$p')
[ "$FIRST" = '<!-- CODEX-VERDICT v1' ] || die "line 1 must be exactly '<!-- CODEX-VERDICT v1'"
[ "$LAST" = '-->' ] || die "the last line must be exactly '-->'"
NL=$(printf '%s\n' "$BODY" | wc -l | tr -d ' ')
[ "$NL" -ge 4 ] && [ "$NL" -le 30 ] || die "a verdict block has 4-30 lines"

# Every field codex-review.js writes, in its order: a second copy of its verdictBlock template, held to it by
# test-allow-wrappers.sh. It fell behind twice (2.0/2.2's sweep lines, 2.6's merged-base), and PR 970's passing
# final-head verdict was refused here though both gates read it.
KNOWN=' route codex critical high verifiers effort security_review executor run mode reviewed-from full-run resolves findings-digest merged-base targetSHA sweep-of fixed-by scope chunks coverage attribution seeds inherited verdict '
SEEN=' '
TARGET='' RUN='' VERDICT='' MODE='' MBASE=''
while IFS= read -r line; do
  case $line in '<!-- CODEX-VERDICT v1'|'-->') continue ;; esac
  [[ $line =~ ^([A-Za-z_-]+):\ ([A-Za-z0-9._:#/+\ -]{1,120})$ ]] || die "line is not a 'field: value' line of plain characters"
  k=${BASH_REMATCH[1]} v=${BASH_REMATCH[2]}
  case $KNOWN in *" $k "*) ;; *) die "a line names a field a CODEX-VERDICT block does not have" ;; esac
  case $SEEN in *" $k "*) die "a field appears twice" ;; esac
  SEEN="$SEEN$k "
  case $k in targetSHA) TARGET=$v ;; run) RUN=$v ;; verdict) VERDICT=$v ;; mode) MODE=$v ;; merged-base) MBASE=$v ;; esac
done < <(printf '%s\n' "$BODY" | sed '1d;$d')

[[ $TARGET =~ ^[0-9a-f]{40}$ ]] || die "targetSHA must be a full 40-hex SHA"
[[ $RUN =~ ^[A-Za-z0-9-]{4,80}$ ]] || die "run must be a run id"
case $VERDICT in PASS|BLOCK) ;; *) die "verdict must be PASS or BLOCK" ;; esac
# merged-base (codex-review.js 2.6, #868): the shape both gates require, a full id, and only on a fix-only check
# (the merge gate accepts the field on no other mode). Whether that commit is on the PR's base is the gates' check.
if [ -n "$MBASE" ]; then
  [[ $MBASE =~ ^([0-9a-f]{40}|[0-9a-f]{64})$ ]] || die "merged-base must be a full 40- or 64-hex commit id"
  [ "$MODE" = fix-only ] || die "only a fix-only block carries a merged-base"
fi
# A value shaped like a credential is never posted, whatever field carries it.
if printf '%s\n' "$BODY" | grep -Eq '(sk-[A-Za-z0-9_-]{16,}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_|AKIA[0-9A-Z]{16}|xox[abprs]-|-----BEGIN|AIza[0-9A-Za-z_-]{30,})'; then
  die "the block carries a credential-shaped value"
fi

# One gh read: state, commits, existing comments.
INFO=$("$GH" pr view "$PR" --json state,commits,comments \
  -q '.state + "\n" + ([.commits[].oid] | join(" ")) + "\n" + ([.comments[].body | select(test("CODEX-VERDICT v1")) | (capture("(?m)^run: (?<r>\\S+)").r)?] | join(" "))' 2>/dev/null) \
  || { echo "post-verdict: gh pr view $PR failed; nothing posted" >&2; exit 3; }
STATE=$(printf '%s\n' "$INFO" | sed -n 1p)
OIDS=" $(printf '%s\n' "$INFO" | sed -n 2p) "
RUNS=" $(printf '%s\n' "$INFO" | sed -n 3p) "
[ "$STATE" = OPEN ] || die "PR #$PR is $STATE, not OPEN"
case $OIDS in *" $TARGET "*) ;; *) die "targetSHA ${TARGET:0:12} is not a commit of PR #$PR" ;; esac
case $RUNS in *" $RUN "*) die "run $RUN is already posted on PR #$PR (post a block once)" ;; esac

# Post the CR-stripped block, never the caller's file bytes as-is.
TMP=$(mktemp) || exit 3
trap 'rm -f "$TMP"' EXIT
printf '%s\n' "$BODY" > "$TMP"
if "$GH" pr comment "$PR" --body-file "$TMP"; then
  echo "post-verdict: POSTED run $RUN (verdict $VERDICT, target ${TARGET:0:12}) on PR #$PR"
else
  echo "post-verdict: gh pr comment failed; nothing posted" >&2; exit 3
fi
