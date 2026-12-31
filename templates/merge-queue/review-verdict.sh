#!/usr/bin/env bash
# review-verdict.sh 1.4 — the merge queue's required `Review verdict` check (#800 PR F).
# A project in mode=queue copies this to .github/scripts/review-verdict.sh and
# review-verdict.workflow.yml to .github/workflows/review-verdict.yml, and a HUMAN
# adds "Review verdict" (GitHub Actions, integration_id 15368) to the ruleset's
# required checks (patterns/conductor-mesh.md §10). Adopted from the
# liquid-referrals pilot ([MQ-1] PR B #349), where it is live.
#
# Usage: review-verdict.sh <event.json> <base checkout dir>
#   <event.json>   $GITHUB_EVENT_PATH
#   <base dir>     a checkout of the merge group's BASE commit with full history:
#                  the trusted copy of this script and of .claude/hooks/
#                  lib-verdict-carry.sh, which the workflow runs. A PR cannot change
#                  the copy that judges it. (The workflow YAML itself runs from the
#                  queue commit; see the residual in conductor-mesh §10.)
#
# WHAT IT DECIDES. Every merge is tied to a full pass of the local merge gate
# (admin-merge-gate.sh) on EXACTLY the commit that lands. When the gate allows an
# enqueue it posts, last, one PR comment:
#     <!-- ENQUEUE-GATE v1 pr=<N> head=<sha> base=<sha> -->
# This check passes only when the NEWEST such marker from a WRITER names the PR's
# current head. A writer is OWNER/MEMBER/COLLABORATOR, not a bot, and holds write,
# maintain or admin now (the gate's own author proofs). An edited comment never
# counts. An enqueue from GitHub's web page never ran the gate, so it has no
# marker and is ejected here: that is the door this check closes. A push after the
# enqueue moves the head, the marker no longer matches, and the queue refuses the
# merge until the gate runs again.
#
# A VOID CANCELS A MARKER (1.2, #849). The gate posts its marker BEFORE the enqueue
# runs. When its PostToolUse half finds the enqueue did not take, it posts
#     <!-- ENQUEUE-GATE-VOID v1 pr=<N> head=<sha> -->
# and the NEWEST writer comment of either kind decides: a VOID newer than the last
# marker fails this check, so a failed enqueue's marker cannot admit a later
# enqueue from GitHub's web page. The writer rules below apply to a VOID too (a
# stranger's VOID would otherwise eject any PR).
#
# A NEWER GROUP BASE (a PR ahead of this one merged) is accepted only on the terms
# the gate carries a verdict across a pull of main (lib-verdict-carry.sh): the new
# base descends from the marker's base; no routing-rule file (the lib's
# VC_RULE_PATHS) and none of the gate's own policy code (admin-merge-gate.sh,
# lib-verdict-carry.sh) changed in between; and every one of the PR's own files the
# base picked up passes vc_file_carries between the change as the gate judged it
# (<marker base>...<head>) and as the group lands it (<group base>..<group head>):
# byte-identical for code, the union-separator rule for records-only .md files.
# The queue is never laxer than the gate. Anything else costs a fresh gate run.
#
# THE GROUP IS ONE PR, AND IT IS THIS PR (1.4, #846). Two things used to be
# trusted, not checked. (1) That the group holds one PR: the ruleset says group
# size 1, and nothing here refused a group of two, where the second PR would merge
# on the first one's marker. Step 1b now requires the group head to sit directly
# on the group base (head^1 == base), as liquid-acre-wallet-admin's fork does. (2)
# That the group commit is the PR head the marker names: the marker was compared
# with the PR's head, never with merge_group.head_sha. Step 2b now requires the
# group commit to be that head applied to the group base: for a merge-commit
# queue its second parent IS the head; for a squash queue its tree is the tree of
# merging the head into the base. Both fail closed when a commit is not fetched.
# A rebase-method queue is refused by design (several commits per PR).
# Also 1.4: a marker counts only when it OPENS its comment (a marker quoted inside
# a writer's prose is no marker), the gate's own policy files are compared before
# the base's lib-verdict-carry.sh is sourced, and both file lists are read NUL-
# separated, so git never quotes a name into one the PR's list cannot match.
#
# NOT HERE, by decision: the pilot also refuses while a live claim or uat=red
# freeze is on the ledger. Canon does not (Charles, decisions 2 and 3 on #800): a
# HUMAN pauses the merge queue on a red deploy, and live claims stand alone.
#
# On pull_request it passes with a notice: the decision is made in the queue.
# Exit 0 = pass, 1 = fail (red check), with problem / cause / fix lines.
set -u
# Every value read from gh or jq passes through nocr: a jq that ends lines with
# CRLF (jq on Windows) left a \r on each PR file name, the PR's files matched none
# of the base's, and the newer-base comparison passed having compared nothing
# (caught by test-review-verdict.sh, 2026-12-11). Line endings must never turn a
# refusal into a pass.
nocr() { tr -d '\r'; }
EV=${1:?usage: review-verdict.sh <event.json> <base checkout dir>}
DIR=${2:?usage: review-verdict.sh <event.json> <base checkout dir>}
fail() { echo "::error::Review verdict: $1"; [ -n "${2:-}" ] && echo "cause: $2"; [ -n "${3:-}" ] && echo "fix:   $3"; exit 1; }
command -v jq >/dev/null 2>&1 || fail "jq is not available on the runner" "" "use a runner image with jq"
command -v gh >/dev/null 2>&1 || fail "gh is not available on the runner" "" "use a runner image with the GitHub CLI"
REPO=${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is not set}

NAME=$(jq -r 'if .merge_group then "merge_group" elif .pull_request then "pull_request" else "other" end' "$EV" 2>/dev/null | nocr) \
  || fail "the event payload could not be read ($EV)"
if [ "$NAME" = pull_request ]; then
  echo "::notice::Review verdict is decided when this PR reaches the merge queue: the local merge gate refuses an enqueue without a clean verdict, and the queue refuses a head the gate has not marked."
  exit 0
fi
[ "$NAME" = merge_group ] || fail "unexpected event (neither merge_group nor pull_request)"

# 1. Which PR is this group? GitHub names the queue branch
#    gh-readonly-queue/<base>/pr-<N>-<sha>. Only N is taken from it; the head is
#    read from the PR itself, never from the ref name. The ruleset's group size
#    is 1 (the merge gate's QUEUE_NOT_ENABLED requires it); step 1b enforces it.
REF=$(jq -r '.merge_group.head_ref // ""' "$EV" | nocr); REF=${REF#refs/heads/}
N=$(printf '%s' "$REF" | sed -nE 's#^gh-readonly-queue/.+/pr-([0-9]+)-[0-9a-f]{40}$#\1#p')
[ -n "$N" ] || fail "the queue ref '$REF' does not name one PR" "merge_group.head_ref is not gh-readonly-queue/<base>/pr-<N>-<sha>" "the queue's group size must be 1 (bash scripts/pr-slot.sh doctor)"
REENQ="re-run the merge gate: gh pr merge $N --auto --match-head-commit <head sha>"

# 1b. ENFORCE that the group holds exactly this one PR rather than trusting the
#     ruleset (#846; liquid-acre-wallet-admin MQ-1 codex cxr-352623675fa20061068f). The
#     queue builds each group entry on top of the one before it, so a group of one
#     has its head commit sitting directly on the group base: head^1 == base (a
#     squash or merge-commit queue merge). A second PR ahead in the group makes
#     head^1 that PR's queue commit, and is refused here. A rebase-method queue
#     (several commits per PR) is refused too. Fails closed when either commit
#     cannot be read.
GHEAD1=$(jq -r '.merge_group.head_sha // ""' "$EV" | nocr)
GBASE1=$(jq -r '.merge_group.base_sha // ""' "$EV" | nocr)
printf '%s\n%s\n' "$GHEAD1" "$GBASE1" | grep -Eqv '^[0-9a-f]{40}$' \
  && fail "the merge group has no readable head or base sha" "" "$REENQ"
PARENT=$(set -o pipefail; git -C "$DIR" rev-parse --verify -q "$GHEAD1^1" 2>/dev/null | nocr) \
  || fail "the merge group's head ${GHEAD1:0:12} is not fetched in the base checkout, so the group size cannot be checked" "" "re-run the check; if it persists, the workflow must fetch the gh-readonly-queue/* branches (fetch-depth: 0)"
[ "$PARENT" = "$GBASE1" ] || fail "the merge group holds more than PR #$N (its head ${GHEAD1:0:12} does not sit directly on the group base ${GBASE1:0:12})" "the queue ruleset's group size is not 1, or it merges by rebase" "set the merge queue to group size 1 with the squash or merge method, then $REENQ"
echo "group: PR #$N is the only PR in the group (head ${GHEAD1:0:12} sits on base ${GBASE1:0:12})"

HEAD=$(set -o pipefail; gh api "repos/$REPO/pulls/$N" --jq '.head.sha' 2>/dev/null | nocr) \
  || fail "PR #$N could not be read" "a GitHub API error" "$REENQ"
printf '%s' "$HEAD" | grep -Eq '^[0-9a-f]{40}$' || fail "PR #$N has no readable head sha"

# 2b. THE GROUP COMMIT IS THIS PR'S HEAD ON THE GROUP BASE (1.4, #846; LiquidAcre
#     Wallet Mobile's step-1 codex review). The marker below is compared with the
#     PR's head as GitHub reports it now. What the queue MERGES is the group commit,
#     and nothing tied the two together. Step 1b proved the group commit's first
#     parent is the group base, so the group commit is base + one change. That
#     change must be this head:
#       two parents (a merge-commit queue): the second parent IS the head;
#       one parent (a squash queue): its tree is the tree git builds by merging
#         the head into the group base, with no conflict.
#     Anything else (three parents, a commit that is not fetched, a merge that
#     cannot be built) refuses: the check never passes on what it could not read.
git -C "$DIR" cat-file -e "$HEAD^{commit}" 2>/dev/null \
  || fail "PR #$N's head ${HEAD:0:12} is not fetched in the base checkout, so the merge group cannot be tied to it" "the checkout fetches this repository's branches only: a PR from a fork, or a head branch deleted after the enqueue" "$REENQ (a PR from a fork cannot pass this check: push the branch to this repository)"
GPARENTS=$(set -o pipefail; git -C "$DIR" rev-list --parents -n 1 "$GHEAD1" 2>/dev/null | nocr) \
  || fail "the parents of the merge group's head ${GHEAD1:0:12} could not be read" "" "$REENQ"
# shellcheck disable=SC2086
set -- $GPARENTS
case $# in
  3) [ "$3" = "$HEAD" ] || fail "the merge group does not merge PR #$N's head" "the group commit ${GHEAD1:0:12} merges ${3:0:12}, and the PR head is ${HEAD:0:12} (a push after the enqueue, or a group built from another commit)" "review the new commits (/codex-review), then $REENQ"
     echo "group: the group commit merges PR #$N's head ${HEAD:0:12} (a merge-commit queue)" ;;
  2) GTREE=$(set -o pipefail; git -C "$DIR" rev-parse --verify -q "$GHEAD1^{tree}" 2>/dev/null | nocr) \
       || fail "the tree of the merge group's head ${GHEAD1:0:12} could not be read" "" "$REENQ"
     WTREE=$(set -o pipefail; git -C "$DIR" merge-tree --write-tree "$GBASE1" "$HEAD" 2>/dev/null | sed -n 1p | nocr) \
       || fail "PR #$N's head ${HEAD:0:12} could not be merged into the group base ${GBASE1:0:12} to compare it with the group commit" "the merge conflicts, or this runner's git has no 'merge-tree --write-tree' (git 2.38 or newer)" "merge the base branch into the PR branch, review that (/codex-review), then $REENQ"
     printf '%s' "$WTREE" | grep -Eq '^[0-9a-f]{40}$' || fail "the merge of PR #$N's head into the group base gave no tree" "" "$REENQ"
     [ "$GTREE" = "$WTREE" ] || fail "the merge group's content is not PR #$N's head ${HEAD:0:12} applied to the group base" "the group commit ${GHEAD1:0:12} holds tree ${GTREE:0:12}; merging the head into the base ${GBASE1:0:12} gives ${WTREE:0:12} (a push after the enqueue, or a group built from another commit)" "merge the base branch into the PR branch, review the new commits (/codex-review), then $REENQ"
     echo "group: the group commit's content is PR #$N's head ${HEAD:0:12} applied to the base (a squash queue)" ;;
  *) fail "the merge group's head ${GHEAD1:0:12} has $(( $# - 1 )) parents; a queue commit has one (squash) or two (merge)" "" "$REENQ" ;;
esac

# 2. The newest marker from a writer.
COMMENTS=$(set -o pipefail; gh api --paginate "repos/$REPO/issues/$N/comments?per_page=100" \
  --jq '.[] | {login: .user.login, type: .user.type, assoc: .author_association, created: .created_at, updated: .updated_at, body: (.body // "")}' 2>/dev/null | nocr) \
  || fail "the comments of PR #$N could not be read" "a GitHub API error" "$REENQ"
# ANCHORED TO THE COMMENT (1.4, #846): the gate posts the marker as the FIRST line
# of its own comment (a [fix] record may follow it, #871) and a VOID as the whole
# comment. A marker quoted inside other text, in a reply or a review note, is not
# the gate's comment and counts for nothing. \A and \z are the body's own start
# and end (^ and $ would match at any line).
MARKERS=$(printf '%s\n' "$COMMENTS" | jq -c --arg n "$N" '
  if (.body | test("\\A<!-- ENQUEUE-GATE v1 pr=" + $n + " head=[0-9a-f]{40} base=[0-9a-f]{40} -->(\\r?\\n|\\z)")) then
    (.body | capture("\\A<!-- ENQUEUE-GATE v1 pr=" + $n + " head=(?<h>[0-9a-f]{40}) base=(?<b>[0-9a-f]{40}) -->")) as $c
    | {kind: "mark", login, type, assoc, edited: (.created != .updated), head: $c.h, base: $c.b}
  elif (.body | test("\\A<!-- ENQUEUE-GATE-VOID v1 pr=" + $n + " head=[0-9a-f]{40} -->[ \\t\\r\\n]*\\z")) then
    (.body | capture("\\A<!-- ENQUEUE-GATE-VOID v1 pr=" + $n + " head=(?<h>[0-9a-f]{40}) -->")) as $c
    | {kind: "void", login, type, assoc, edited: (.created != .updated), head: $c.h, base: ""}
  else empty end' 2>/dev/null | nocr)
MARK=''; MBASE=''; VOID=''; WHY='no ENQUEUE-GATE marker on the PR'
jf() { printf '%s' "$1" | jq -r "$2" | nocr; }
while IFS= read -r m; do
  [ -n "$m" ] || continue
  login=$(jf "$m" .login)
  [ "$(jf "$m" .edited)" = false ] || { WHY="the newest marker by $login was edited; markers are posted, never edited"; continue; }
  [ "$(jf "$m" .type)" != Bot ] || { WHY="a marker by the bot $login does not count"; continue; }
  case $(jf "$m" .assoc) in OWNER|MEMBER|COLLABORATOR) ;; *) WHY="a marker by $login (not a collaborator) does not count"; continue ;; esac
  perm=$(set -o pipefail; gh api "repos/$REPO/collaborators/$login/permission" --jq .permission 2>/dev/null | nocr) \
    || fail "the repository permission of $login could not be read" "a GitHub API error" "$REENQ"
  case $perm in
    admin|maintain|write)
      if [ "$(jf "$m" .kind)" = void ]; then VOID=$(jf "$m" .head); else MARK=$(jf "$m" .head); MBASE=$(jf "$m" .base); fi
      break ;;
    *) WHY="a marker by $login (permission $perm) does not count" ;;
  esac
done <<EOF
$(printf '%s\n' "$MARKERS" | sed '/^$/d' | awk '{ l[NR] = $0 } END { for (i = NR; i >= 1; i--) print l[i] }')
EOF
[ -z "$VOID" ] || fail "the merge gate VOIDED its last enqueue of PR #$N (head ${VOID:0:12}): that enqueue did not take" "the newest gate comment by a writer is an ENQUEUE-GATE-VOID; a marker from a failed enqueue admits nothing" "$REENQ"
# 1.3 (#868 (c); liquid-referrals #386, 2026-12-18): NO MARKER AT ALL is almost
# always a "Merge when ready" click on GitHub. Say so in words a human acts on: in
# queue mode that button can never pass this check, because only the merge gate's
# CLI enqueue posts the marker. The check itself is unchanged.
if [ -z "$MARK" ] && [ "$WHY" = 'no ENQUEUE-GATE marker on the PR' ]; then
  fail "PR #$N was enqueued without the local merge gate: it has no ENQUEUE-GATE marker. In queue mode GitHub's \"Merge when ready\" button (or any enqueue from the web page or the API) can never pass this check" \
    "only the merge gate's own enqueue, run from a Claude session in this project, posts the ENQUEUE-GATE marker this check reads; the web page never runs the gate" \
    "remove PR #$N from the merge queue, then in a Claude session in this project run: gh pr merge $N --auto --match-head-commit $HEAD (the gate checks the PR, posts the marker and enqueues it)"
fi
[ -n "$MARK" ] || fail "PR #$N's head $HEAD was never passed by the local merge gate" "$WHY" "$REENQ (an enqueue from GitHub's web page skips the gate)"
[ "$MARK" = "$HEAD" ] || fail "PR #$N's head moved after the merge gate checked it" "the newest ENQUEUE-GATE marker names ${MARK:0:12}, the PR head is ${HEAD:0:12} (a push after the enqueue)" "review the new commits (/codex-review), then $REENQ"
echo "marker: the merge gate passed PR #$N at $HEAD (base ${MBASE:0:12})"

# 3. The group's base: the marker's base, or one that carries the gate's judgement.
GBASE=$(jq -r '.merge_group.base_sha // ""' "$EV" | nocr)
printf '%s' "$GBASE" | grep -Eq '^[0-9a-f]{40}$' || fail "the merge group has no base sha"
if [ "$GBASE" != "$MBASE" ]; then
  git -C "$DIR" cat-file -e "$MBASE^{commit}" 2>/dev/null && git -C "$DIR" merge-base --is-ancestor "$MBASE" "$GBASE" 2>/dev/null \
    || fail "the group's base ${GBASE:0:12} does not descend from the base the merge gate judged (${MBASE:0:12})" "the base was rewritten, or the gate ran against a stale base" "$REENQ"
  # The merge gate's own policy code: a marker attests one gate run under the gate
  # as it was (the pilot's codex cxr-065d949a).
  # Every file the gate sources, runs or reads as policy (Vend 8.0 hotfix): the
  # SAME set as admin-merge-gate.sh's tw_scan self-tamper list, which
  # test-review-verdict.sh holds this list to, so the two cannot drift.
  # COMPARED BEFORE THE LIB IS SOURCED (1.4, #846): lib-verdict-carry.sh is in this
  # list, so a base that changed it is refused before a line of it runs here. The
  # routing rules the lib names (VC_RULE_PATHS) are compared straight after it loads.
  RULES=(.claude/hooks/admin-merge-gate.sh .claude/hooks/lib-verdict-carry.sh
    .claude/hooks/lib-hook-input.sh .claude/hooks/lib-vend-class.sh .claude/hooks/lib-pr-slot.sh
    .claude/hooks/declaration.sh .claude/hooks/closeout-marker.sh .claude/hooks/per-pr-reviewer.sh
    .claude/hooks/integration-mode.sh .claude/hooks/launch-state.sh scripts/pr-slot.sh scripts/pre-archive-check.sh
    .claude/merge-mode.conf .claude/vend-deviations.tsv .claude/settings.json .claude/settings.local.json
    .claude/hooks/settings-fragment.json .claude/workflows/codex-review.js
    .github/scripts/review-verdict.sh .github/workflows/review-verdict.yml)
  # moved [<paths...>]: the paths (all, or the named ones) that differ between the
  # two bases, one per line. -z, so git never quotes a name (1.4, #846): a quoted
  # name is a different string, and the lists below are compared as strings.
  moved() { (set -o pipefail; git -C "$DIR" -c core.quotepath=off diff -z --name-only --no-renames --ignore-submodules=none "$MBASE" "$GBASE" -- "$@" 2>/dev/null | tr '\0' '\n'); }
  MOVED=$(moved "${RULES[@]}") \
    || fail "the gate's policy files between ${MBASE:0:12} and ${GBASE:0:12} could not be compared"
  [ -z "$MOVED" ] || fail "the routing rules or the gate's policy changed on the base after the merge gate judged PR #$N: $(printf '%s' "$MOVED" | tr '\n' ' ')" "the route, rigor and policy the verdict was checked under may no longer hold" "$REENQ (it re-derives the route; re-review if it asks)"
  # shellcheck source=../../.claude/hooks/lib-verdict-carry.sh
  . "$DIR/.claude/hooks/lib-verdict-carry.sh" 2>/dev/null && declare -F vc_file_carries >/dev/null 2>&1 \
    || fail "the base copy of .claude/hooks/lib-verdict-carry.sh could not be loaded (older than #800 PR F?)" "" "$REENQ"
  [ "${#VC_RULE_PATHS[@]}" -gt 0 ] 2>/dev/null || fail "the base copy of .claude/hooks/lib-verdict-carry.sh names no routing-rule files (VC_RULE_PATHS)" "" "$REENQ"
  MOVED=$(moved "${VC_RULE_PATHS[@]}") \
    || fail "the routing-rule files between ${MBASE:0:12} and ${GBASE:0:12} could not be compared"
  [ -z "$MOVED" ] || fail "the routing rules or the gate's policy changed on the base after the merge gate judged PR #$N: $(printf '%s' "$MOVED" | tr '\n' ' ')" "the route, rigor and policy the verdict was checked under may no longer hold" "$REENQ (it re-derives the route; re-review if it asks)"
  vc_load_local "$DIR" "$MBASE" || fail "the records-only list could not be read at ${MBASE:0:12}"
  DELTA=$(moved) \
    || fail "what the base picked up between ${MBASE:0:12} and ${GBASE:0:12} could not be listed"
  # THE LIST MUST BE PROVABLY WHOLE (Vend 8.0 hotfix, #846 §3). GitHub's files
  # endpoint stops at 3000 files without saying so, and a file it never lists is a
  # file this check never compares: a short list read as "the base changed none
  # of the PR's files" and passed. So the rows must number exactly the PR's own
  # changed_files, below the cap, and a name holding a control character or a
  # backslash refuses the list (@tsv would rewrite it, and a rewritten name is a
  # different file). One row per file, both sides of a rename on it.
  WANT=$(set -o pipefail; gh api "repos/$REPO/pulls/$N" --jq '.changed_files' 2>/dev/null | nocr) \
    || fail "PR #$N's changed-file count could not be read" "a GitHub API error" "$REENQ"
  case $WANT in ''|*[!0-9]*|0) fail "PR #$N reports no usable changed-file count ('$WANT')" "" "$REENQ" ;; esac
  [ "$WANT" -lt 3000 ] || fail "PR #$N changes $WANT files; GitHub lists at most 3000, so its file list cannot be proven whole" "the files endpoint stops at 3000 without saying so" "split the PR"
  ROWS=$(set -o pipefail; gh api --paginate "repos/$REPO/pulls/$N/files?per_page=100" --jq \
    '.[] | [.filename, (.previous_filename // "")] | if any(.[]; explode | any(. < 32 or . == 127 or . == 92)) then error("unsafe file name") else @tsv end' \
    2>/dev/null | nocr) \
    || fail "the files of PR #$N could not be read, or one holds a control character or a backslash" "a GitHub API error, or an unsafe file name" "$REENQ (rename the file if its name is unsafe)"
  NROWS=$(printf '%s' "$ROWS" | awk 'END { print NR }')
  [ "$NROWS" = "$WANT" ] || fail "PR #$N lists $NROWS files but changes $WANT, so its file list is not whole" "a truncated or paginated-short listing" "$REENQ"
  [ "$NROWS" -lt 3000 ] || fail "PR #$N's file listing reached GitHub's 3000-file cap" "" "split the PR"
  PRFILES=$(printf '%s\n' "$ROWS" | awk -F'\t' '{ for (i = 1; i <= NF; i++) if ($i != "") print $i }')
  [ -n "$PRFILES" ] || fail "PR #$N lists no files"
  GHEAD=$GHEAD1
  HIT=''; WHYS=''; CMP=0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    CMP=$((CMP + 1))
    printf '%s' "$GHEAD" | grep -Eq '^[0-9a-f]{40}$' && git -C "$DIR" cat-file -e "$GHEAD^{commit}" 2>/dev/null \
      && git -C "$DIR" cat-file -e "$HEAD^{commit}" 2>/dev/null \
      || fail "the base changed PR #$N's file $f, and the group or PR head is not fetched to compare it" "" "$REENQ"
    vc_file_carries "$DIR" "$MBASE...$HEAD" "$GBASE..$GHEAD" "$f" || { HIT="$HIT$f "; WHYS="$WHYS $VC_WHY;"; }
  done < <(printf '%s\n' "$DELTA" | awk 'NR == FNR { if ($0 != "") pr[$0] = 1; next } ($0 in pr)' <(printf '%s\n' "$PRFILES") -)
  [ -z "$HIT" ] || fail "the base changed PR #$N's own files after the merge gate judged it, and the gate would not carry the verdict: $HIT" "${WHYS# }" "pull the base, re-review what changed (/codex-review), then $REENQ"
  echo "base: the group base ${GBASE:0:12} descends from ${MBASE:0:12}; no routing or gate-policy change; compared $CMP of the PR's own files the base changed, and they carry as the gate would carry them"
fi
echo "PASS: PR #$N at $HEAD"
