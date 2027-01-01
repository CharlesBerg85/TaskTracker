#!/bin/bash
# closeout-marker.sh — read, clear or record the close-out ratchet marker that
# admin-merge-gate.sh arms after every confirmed merge.
#
#   closeout-marker.sh path          print the REPO-LEVEL ratchet directory
#   closeout-marker.sh show          print every armed PR, with its file path
#   closeout-marker.sh settle <PR>   clear PR <PR>'s debt (a marker, or an arm intent
#                                    alone: 1.3, #956) ONLY if GitHub shows it MERGED
#                                    with its verified CLOSE-OUT COMPLETE comment
#   closeout-marker.sh settle-owed [<text>]   settle every PR owed here (with
#                                    <text>, only the PRs it names); the hooks call this
#   closeout-marker.sh owes <PR>     read-only: `armed`, `intent`, `unknown: <marker>`, or exit 1 (1.2, #800)
#   closeout-marker.sh clear <PR>    remove PR <PR>'s debt by hand (a human's tool)
#   closeout-marker.sh arm <PR>      record PR <PR>'s debt by hand
#
# WHY THIS EXISTS. The marker moved from the session's worktree
# (.claude/pending-closeout) to the repo (<git-common-dir>/lettuce/
# pending-closeout.d/), so every worktree of a clone shares one ratchet
# (liquid-acre-wallet CLAUDE.md, solo-dev 5(b)). "rm .claude/pending-closeout"
# stopped being the instruction, and N places spelling the new path by hand
# would be N copies to drift. The path is defined ONCE, in lib-hook-input.sh
# (hook_closeout_marker); this is the command line for it.
#
# ONE FILE PER PR OWED (PR-<n> in that directory). Two merges in parallel
# worktrees each get their own file, and `clear <PR>` deletes ONLY that PR's
# file, so there is no shared read-modify-write for a concurrent arm to race.
# It REFUSES when the PR is owed nowhere while other debt is: the debt in front
# of you may be another worktree's, and clearing it by accident would forgive a
# close-out nobody ran. A marker naming no PR at all is refused with its
# absolute path, so a human decides.
#
# `arm <PR>` exists for the cases the gate cannot arm itself: a merge that
# landed outside any gate, and a merge whose confirmation write failed.
#
# The legacy per-worktree marker is read and cleared as well, in every worktree:
# a gate older than the move armed it wherever that merge ran, and the gate
# still blocks on it.
#
# Exit: 0 done (or nothing armed); 1 refused; 2 usage; 3 library unavailable
# or the repo-level path unresolvable (`path` only — the others fall back to the
# legacy marker, as the gate does, and say so).
set -u

DIR="${BASH_SOURCE[0]%/*}"
case $DIR in "${BASH_SOURCE[0]}") DIR='.' ;; esac
# shellcheck source=lib-hook-input.sh
. "$DIR/lib-hook-input.sh" 2>/dev/null
if [ "${HOOK_INPUT_LIB_LOADED:-}" != 1 ] || ! declare -F hook_closeout_marker >/dev/null 2>&1; then
  echo "closeout-marker.sh: cannot load hook_closeout_marker from $DIR/lib-hook-input.sh — vend the library alongside this script." >&2
  exit 3
fi

PROJ="${CLAUDE_PROJECT_DIR:-.}"
LEGACY=$(hook_closeout_legacy_marker "$PROJ")
if COMMON=$(hook_closeout_marker "$PROJ"); then :; else
  COMMON=''
fi

# Every marker the gate checks: the repo-level one, this worktree's legacy one,
# and (when git can list them) every OTHER worktree's legacy one, deduplicated
# by FILE IDENTITY (-ef), because git spells paths C:/... where bash says /c/...
markers() {
  local m s seen='' all='' files='' _ifs=$IFS
  # The repo-level ratchet is a DIRECTORY with one PR-<n> file per PR owed;
  # expand it while globbing is still on.
  if [ -n "$COMMON" ]; then
    all=$(hook_closeout_legacy_markers_all "$PROJ")
    for m in "$COMMON"/PR-*; do [ -f "$m" ] && files="$files
$m"; done
  fi
  IFS='
'; set -f
  for m in $files $LEGACY $all; do
    [ -f "$m" ] || continue
    for s in $seen; do [ "$m" -ef "$s" ] && continue 2; done
    seen="$seen
$m"; printf '%s\n' "$m"
  done
  IFS=$_ifs; set +f
}

fallback_note() {
  [ -n "$COMMON" ] && return 0
  echo "NOTICE: cannot resolve git-common-dir from '$PROJ'; only the per-worktree marker ($LEGACY) is visible." >&2
}

pr_arg() {
  case "${1:-}" in ''|*[!0-9]*) echo "usage: closeout-marker.sh $2 <PR number>" >&2; exit 2 ;; esac
}

# owed_prs: every PR number any visible marker owes, one per line, sorted, unique.
owed_prs() {
  local MS m _ifs=$IFS
  MS=$(markers); IFS='
'; set -f
  for m in $MS; do [ -f "$m" ] && grep -Eo 'PR [0-9]+' "$m" | grep -Eo '[0-9]+'; done | sort -un
  IFS=$_ifs; set +f
}

# clear_pr <PR>: remove PR <PR>'s marker(s) and its arm intent. Returns the
# exit status `clear` reports (0 done or nothing armed, 1 refused).
clear_pr() {
  local PR=$1 rc=0 did=0 others='' i MS m owed rest _ifs=$IFS
  # A leftover arm INTENT for this PR (a queued or --auto merge the gate is
  # still waiting to confirm) is the same debt, not yet written down. Once the
  # close-out is done it must go too, or the gate's sweep re-arms paid debt
  # at the next merge (PR #444 final review).
  for i in "${COMMON:+${COMMON%/*}/arm-intent-$PR}" "${LEGACY%/*}/arm-intent-$PR"; do
    [ -n "$i" ] && [ -f "$i" ] && rm -f "$i" && { echo "cleared: $i"; did=1; }
  done
  MS=$(markers); IFS='
'; set -f
  for m in $MS; do
    [ -f "$m" ] || continue
    owed=$(grep -Eo 'PR [0-9]+' "$m" | grep -Eo '[0-9]+' | sort -u)
    if [ -z "$owed" ]; then
      echo "REFUSED: $m names no PR ($(head -1 "$m")). Inspect it, then remove it by that path." >&2; rc=1; continue
    fi
    if ! printf '%s\n' "$owed" | grep -qx "$PR"; then
      others="$others $m: PR #$(printf '%s' "$owed" | tr '\n' ' ' | sed 's/ $//; s/ / #/g');"; continue
    fi
    rest=$(grep -Ev "^PR $PR( |\$)" "$m")
    if [ -z "$rest" ]; then
      rm -f "$m" && { echo "cleared: $m"; did=1; } || { echo "could not remove $m" >&2; rc=1; }
    elif printf '%s\n' "$rest" > "$m.tmp.$$" 2>/dev/null && mv -f "$m.tmp.$$" "$m"; then
      echo "cleared PR #$PR from $m; still owed there: $(printf '%s' "$rest" | grep -Eo 'PR [0-9]+' | tr '\n' ' ')"; did=1
    else
      rm -f "$m.tmp.$$"; echo "could not rewrite $m" >&2; rc=1
    fi
  done
  IFS=$_ifs; set +f
  if [ "$did" = 0 ] && [ -n "$others" ]; then
    # Nothing here is PR #$PR's, but debt IS owed: clearing the wrong PR's
    # line would forgive a close-out nobody ran, so say whose it is.
    echo "REFUSED: no marker names PR #$PR. Still owed:$others It may belong to another worktree's session — run that close-out first." >&2; rc=1
  elif [ -n "$others" ]; then
    echo "still owed elsewhere:$others"
  fi
  [ "$did" = 1 ] || [ "$rc" = 1 ] || echo "nothing armed for PR #$PR"
  return "$rc"
}

# ── SETTLE: the marker clears itself on a VERIFIED COMPLETE (#780, #666) ─────
# The old ending told the chip to run `closeout-marker.sh clear <PR>` after
# close-out post said COMPLETE. Claude Code's auto-mode classifier refused that
# command as "Undermining Oversight" (LMZ #238, #550, #933), and an allow rule
# (auto-mode-allow-rules rule 6) did not stop it, so Charles cleared every
# marker by hand. The workflow runtime cannot clear it either: it has no shell,
# and its agent returns before the verdict exists (#550).
#
# So no agent clears it. The evidence the close-out already leaves is the
# PR comment whose first line is "CLOSE-OUT COMPLETE — #<PR> <merge SHA>"
# (conductor-mesh §9.1). `settle` reads that comment FROM GITHUB and clears only
# when all of these hold:
#   · the PR is MERGED, and its merge commit is known;
#   · a comment's FIRST line is exactly that shape, naming THIS PR, with a sha
#     of at least 7 hex digits that the merge commit starts with;
#   · its author is a writer: OWNER/MEMBER/COLLABORATOR association AND an
#     admin/maintain/write permission (the merge gate's and the sweep's rule,
#     so a stranger's comment settles nothing).
# Anything else — INCOMPLETE, no comment, another PR's or sha's comment, gh
# failing, a permission lookup failing — leaves the marker armed and says why.
# The merge gate's hooks call it (after a gh comment command that names an owed
# PR, and before blocking a merge on one), so it runs outside the classifier,
# and it settles debt armed in ANOTHER clone the same way (#666 comment 1).
#
# THE RESIDUAL, STATED: a writer can post that line without having run the
# close-out. That is the same trust the hand-run `clear` gave the chip, now on a
# public, timestamped comment a conductor checks anyway (§9.1 check 2).
CO_COMPLETE_RE='^CLOSE-OUT COMPLETE (—|–|--|-) #([0-9]+) `?([0-9a-fA-F]{7,40})`?([[:space:]]|$)'
# co_gh: the ONLY way this script calls gh. It refuses (status 1, gh never runs) when
# GH_REPO or a non-github.com GH_HOST would retarget the call — the merge gate's CROSS
# rule — so no gh call added here later can read another repository (codex
# cxr-3117023d; the class, not the instance). complete_verified checks the same first,
# to say why.
co_cross() {
  [ -z "${GH_REPO:-}" ] || return 0
  case $(printf '%s' "${GH_HOST:-github.com}" | tr 'A-Z' 'a-z') in github.com) return 1 ;; esac
  return 0
}
co_gh() {
  co_cross && return 1
  if command -v timeout >/dev/null 2>&1; then timeout "${CLOSEOUT_SETTLE_TIMEOUT:-20}" gh "$@"; else gh "$@"; fi
}
# complete_verified <PR> -> 0 verified; 1 not (VERIFY_WHY says why).
complete_verified() {
  local pr=$1 out kind a b c st='' oid='' nS=0 seen=0 sha perm looked=' ' nlook=0
  VERIFY_WHY=''
  command -v gh >/dev/null 2>&1 || { VERIFY_WHY='gh is not on PATH, so the comment cannot be read'; return 1; }
  # THIS REPOSITORY, OR NOTHING (codex cxr-3117023d, High). GH_REPO overrides the
  # `cd "$PROJ"` below for every gh call, `pr view` and the {owner}/{repo} of the
  # permission lookup alike, so another repository's PR #<n> and its COMPLETE comment
  # would settle THIS repository's debt; a non-github.com GH_HOST does the same to
  # the host. The merge gate refuses both in the environment (its CROSS rule), and
  # so does this: unknown is not paid.
  if [ -n "${GH_REPO:-}" ]; then VERIFY_WHY="GH_REPO is set ($GH_REPO), so gh would read another repository's PR"; return 1; fi
  case $(printf '%s' "${GH_HOST:-github.com}" | tr 'A-Z' 'a-z') in
    github.com) ;;
    *) VERIFY_WHY="GH_HOST is set to $GH_HOST, so gh would read another host's PR"; return 1 ;;
  esac
  out=$(cd "$PROJ" 2>/dev/null && co_gh pr view "$pr" --json state,mergeCommit,comments \
    --jq '"S\t\(.state)\t\(.mergeCommit.oid // "")", (.comments[] | "C\t\(.author.login // "")\t\(.authorAssociation // "")\t\((.body // "") | gsub("\r"; "") | split("\n") | (.[0] // ""))")' 2>/dev/null) \
    || { VERIFY_WHY="gh pr view $pr failed or timed out"; return 1; }
  while IFS=$'\t' read -r kind a b c; do
    case $kind in
      S) nS=$((nS+1)); st=$a; oid=$(printf '%s' "$b" | tr 'A-F' 'a-f') ;;
      C) # The PR's state gates every comment: a COMPLETE line on a PR that is not
         # MERGED, or whose merge commit is unreadable, settles nothing.
         [ "$nS" = 1 ] && [ "$st" = MERGED ] || continue
         [[ $oid =~ ^[0-9a-f]{40}$ ]] || continue
         [[ $c =~ $CO_COMPLETE_RE ]] || continue
         [ "${BASH_REMATCH[2]}" = "$pr" ] || continue
         seen=1
         sha=$(printf '%s' "${BASH_REMATCH[3]}" | tr 'A-F' 'a-f')
         case $oid in "$sha"*) ;; *) VERIFY_WHY="a CLOSE-OUT COMPLETE comment names ${sha}, not the merge commit ${oid:-<none>}"; continue ;; esac
         case $b in OWNER|MEMBER|COLLABORATOR) ;; *) VERIFY_WHY="the CLOSE-OUT COMPLETE comment's author '$a' is not a repository member ($b)"; continue ;; esac
         case $a in ''|-*|*[!A-Za-z0-9-]*) VERIFY_WHY="the CLOSE-OUT COMPLETE comment's author '$a' is not a plain login"; continue ;; esac
         # One lookup per login, at most 3 logins (codex advisory): a PR with many
         # matching comments must not run the hook past its timeout.
         case $looked in *" $a "*) continue ;; esac
         [ "$nlook" -lt 3 ] || { VERIFY_WHY="more than 3 authors posted a CLOSE-OUT COMPLETE line; only the first 3 were checked"; continue; }
         looked="$looked$a "; nlook=$((nlook+1))
         perm=$(cd "$PROJ" 2>/dev/null && co_gh api "repos/{owner}/{repo}/collaborators/$a/permission" --jq .permission 2>/dev/null) \
           || { VERIFY_WHY="the write permission of '$a' could not be checked"; continue; }
         case $(printf '%s' "$perm" | tr -d '\r\n') in
           admin|maintain|write) VERIFY_EVIDENCE="PR #$pr MERGED at $oid; CLOSE-OUT COMPLETE comment by $a ($b, $perm)"; return 0 ;;
           *) VERIFY_WHY="the CLOSE-OUT COMPLETE comment's author '$a' has permission '$perm', not write" ;;
         esac ;;
    esac
  done <<< "$out"
  if [ "$nS" != 1 ]; then VERIFY_WHY="gh pr view $pr did not answer in the expected shape"; return 1; fi
  if [ "$st" != MERGED ]; then VERIFY_WHY="PR #$pr is ${st:-in an unknown state}, not MERGED"; return 1; fi
  [[ $oid =~ ^[0-9a-f]{40}$ ]] || { VERIFY_WHY="PR #$pr has no readable merge commit"; return 1; }
  [ "$seen" = 1 ] || VERIFY_WHY="PR #$pr has no comment whose first line is \"CLOSE-OUT COMPLETE — #$pr <merge SHA>\""
  return 1
}
# AN ARM INTENT IS DEBT NOT YET WRITTEN DOWN, AND IT SETTLES THE SAME WAY (1.3,
# #956). A merge-queue or --auto merge lands after its merge command returned, so
# the gate's --post half saw the PR OPEN and kept only the intent
# (<state dir>/arm-intent-<PR>); nothing turns it into a marker until the sweep of
# a LATER merge command. `settle` read markers only, so in queue mode it answered
# "nothing armed" and the CLOSE-OUT COMPLETE comment settled nothing, while
# pre-archive-check.sh went on refusing the archive for a close-out that had run
# (Liquid Referrals PR 400). The intent is now settled by the SAME evidence as a
# marker: complete_verified, which needs the PR MERGED and a writer's COMPLETE
# line naming its merge commit. Anything less leaves the intent exactly where it
# is, for the gate's sweep and the archive check to act on.
# intent_prs: every PR number an arm intent names, one per line.
intent_prs() {
  local d f n
  for d in "${COMMON:+${COMMON%/*}}" "${LEGACY%/*}"; do
    [ -n "$d" ] || continue
    for f in "$d"/arm-intent-*; do
      [ -f "$f" ] || continue
      n=${f##*/arm-intent-}
      case $n in ''|*[!0-9]*) continue ;; esac
      printf '%s\n' "$n"
    done
  done
}
# settle_pr <PR>: 0 cleared (or nothing owed), 1 left armed.
settle_pr() {
  local PR=$1 intent=0
  if ! owed_prs | grep -qx "$PR"; then
    if intent_prs | grep -qx "$PR"; then intent=1; else echo "nothing armed for PR #$PR"; return 0; fi
  fi
  if complete_verified "$PR"; then
    echo "settled PR #$PR: $VERIFY_EVIDENCE"
    clear_pr "$PR"; return $?
  fi
  if [ "$intent" = 1 ]; then
    echo "NOT SETTLED: PR #$PR — $VERIFY_WHY. Its arm intent stays (a queued or --auto merge the gate has not seen land): it settles once the PR is MERGED and close-out in mode \"post\" has posted its CLOSE-OUT COMPLETE comment." >&2
    return 1
  fi
  echo "NOT SETTLED: PR #$PR — $VERIFY_WHY. The marker stays armed: run close-out in mode \"post\" to CLOSE-OUT COMPLETE and post its comment." >&2
  return 1
}

case "${1:-}" in
  path)
    [ -n "$COMMON" ] || { fallback_note; exit 3; }
    printf '%s\n' "$COMMON" ;;
  show)
    fallback_note
    MS=$(markers); IFS='
'; set -f
    for m in $MS; do
      while IFS= read -r line; do
        [ -n "$line" ] && printf '%s: %s\n' "$m" "$line"
      done < "$m"
    done ;;
  arm)
    PR="${2:-}"; pr_arg "$PR" arm
    fallback_note
    if [ -n "$COMMON" ]; then
      # One file per PR: create PR-<n>, leave an existing one as is.
      M="$COMMON/PR-$PR"
      mkdir -p "$COMMON" 2>/dev/null
      [ -f "$M" ] && { echo "already armed: $M"; exit 0; }
      w() { printf 'PR %s %s awaiting close-out\n' "$PR" "$(date +%F)" > "$M"; }
    else
      # Fallback: the legacy single per-worktree file, one line per PR.
      M=$LEGACY
      mkdir -p "${M%/*}" 2>/dev/null
      if [ -f "$M" ] && grep -Eq "^PR $PR( |\$)" "$M" 2>/dev/null; then echo "already armed: $M: PR $PR"; exit 0; fi
      w() { printf 'PR %s %s awaiting close-out\n' "$PR" "$(date +%F)" >> "$M"; }
    fi
    if w 2>/dev/null; then echo "armed: $M: PR $PR"; else echo "could not write $M" >&2; exit 1; fi ;;
  clear)
    # A HUMAN's tool since #780: an agent's close-out settles through `settle`.
    PR="${2:-}"; pr_arg "$PR" clear
    fallback_note
    clear_pr "$PR"; exit $? ;;
  owes)
    # 1.2 (#800 PR B): read-only. Prints `armed` when a marker owes PR <PR>,
    # `intent` when only an arm intent names it (a queued or --auto merge the
    # gate has not seen land; the caller decides by the PR's state), and exits
    # 0; exits 1, printing nothing, when nothing is owed. pre-archive-check.sh
    # asks this before it lets a worktree be archived: the close-out lock lives
    # at archive time now, not at the next merge.
    PR="${2:-}"; pr_arg "$PR" owes
    if owed_prs | grep -qx "$PR"; then echo armed; exit 0; fi
    # 1.2 (#800 codex cxr-80f0242055606f4afb4a): a marker this cannot read, or
    # one that names no PR (truncated, hand-edited), may be THIS PR's debt.
    # Archive time is the only lock left, so `unknown` (exit 0): the caller fails
    # closed and names the file. Fix or remove it, then ask again.
    # markers() globs PR-*, so list BEFORE set -f (as owed_prs does).
    _ms=$(markers); _ifs=$IFS; IFS='
'; set -f
    for m in $_ms; do
      if [ ! -r "$m" ] || ! grep -Eq 'PR [0-9]+' "$m"; then IFS=$_ifs; set +f; echo "unknown: $m"; exit 0; fi
    done
    IFS=$_ifs; set +f
    for i in "${COMMON:+${COMMON%/*}/arm-intent-$PR}" "${LEGACY%/*}/arm-intent-$PR"; do
      [ -n "$i" ] && [ -f "$i" ] && { echo intent; exit 0; }
    done
    exit 1 ;;
  settle)
    PR="${2:-}"; pr_arg "$PR" settle
    fallback_note
    settle_pr "$PR"; exit $? ;;
  settle-owed)
    # Every PR owed here; with a <text> (the merge gate passes the command it
    # just ran), only the PRs that text names as a whole number, so a gh comment
    # on one PR costs one lookup, not one per owed PR. Exit 1 if any stays armed.
    # 1.3 (#956): a PR that has only an arm intent is in the list too, so the
    # COMPLETE comment on a queue-merged PR settles it here.
    rc=0
    for n in $( { owed_prs; intent_prs; } | sort -un ); do
      if [ "$#" -ge 2 ]; then
        printf '%s' "$2" | grep -Eq "(^|[^0-9])$n([^0-9]|\$)" || continue
      fi
      settle_pr "$n" || rc=1
    done
    exit "$rc" ;;
  *)
    sed -n '5,14p' "${BASH_SOURCE[0]}" | sed 's/^# *//' >&2
    exit 2 ;;
esac
