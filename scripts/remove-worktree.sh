#!/usr/bin/env bash
# remove-worktree.sh — remove an archived chip's worktree so NOTHING is left on
# disk, Windows included, and prove it (#505).
#
# WHY THIS EXISTS. Archiving a session does not remove its worktree on Windows.
# `git worktree remove --force` unregisters it and then fails with "Result too
# large" / "Filename too long" on deep pnpm node_modules paths, leaving the
# folder; a folder still held by a leftover process says "Device or resource
# busy"; and a conductor's own improvised force-delete is (rightly) refused by
# the auto-mode classifier as an irreversible delete. Charles, 2026-10-05: "We
# don't need to have leftover work trees. That should be part of our canon."
# So the delete is ONE reviewed script with narrow refusals, and the human allows
# that script once (patterns/auto-mode-allow-rules.md) instead of every agent
# improvising its own `rm -rf`.
#
# Usage (from the main checkout or another worktree of the same repo; in a fork,
# run the canon copy: bash "$CODEX_LOCAL_CLONE/scripts/remove-worktree.sh" ...):
#   bash scripts/remove-worktree.sh <worktree> [pre-archive-check options]
#   bash scripts/remove-worktree.sh <worktree> --leftover
#
# A REGISTERED worktree is removed only after scripts/pre-archive-check.sh passes
# on it (the options after <worktree> are passed to the check: --pr N, --no-pr,
# --base, --residuals, --stash-tag). A worktree that is LOCKED is refused.
#
# --base origin/parent/<TICKET>-<slug> (#548), with --no-pr: a no-work chip in a
# parent-branch project that sits on its parent. Every rule is the check's (see
# pre-archive-check.sh --help); there is no override. It is refused here (exit 2,
# nothing touched) with no value, an empty or dash value, twice, or with
# --leftover, which runs no check. Pull the canon clone first
# (git -C "$CODEX_LOCAL_CLONE" pull --ff-only), then:
#   bash "$CODEX_LOCAL_CLONE/scripts/remove-worktree.sh" <wt> --no-pr --base origin/parent/<TICKET>-<slug>
#
# --leftover is for a folder an EARLIER removal unregistered and left behind (the
# field case). git can no longer check it, so the rule is stricter instead: the
# folder may hold only build output (node_modules, .next, … : lib-worktree-safety.sh's WT_BUILD_DIRS), empty directories,
# and a `.git` FILE that points into this repo's worktrees admin area. One other
# file, a `.git` directory, or a process using it → refused, and the files are
# listed for a human.
#
# QUARANTINE FIRST (codex r2). `git worktree remove` deletes git-IGNORED files
# without asking, so a hand-written ignored file created after the check would be
# lost. A registered worktree is therefore first MOVED aside (`git worktree move`
# to <name>.removing-<pid>, a name nothing writes to by path; on Windows the
# rename fails while any process holds a handle inside, which catches holders the
# command-line check cannot see), then the FULL check runs again on the moved
# folder, and only then does git delete anything. A failed re-check moves it back.
#
# THE DELETE, in order, stopping at the first that leaves nothing behind:
#   1. git -c core.longpaths=true worktree remove <path>        (never --force)
#   2. Windows: cmd /c rmdir /s /q "\\?\<abs>"   POSIX: rm -rf -- <abs>
#   3. Windows: robocopy <empty dir> <abs> /MIR /XJ, then step 2 again
#   then `git worktree prune`, and the result is VERIFIED: `test ! -e <path>` and
#   the path absent from `git worktree list`. A busy folder is retried; if it
#   survives, the holders that can be found are named and this exits 1. It never
#   reports success it did not measure.
#
# LINKS ARE NEVER FOLLOWED. A junction or symlink inside the worktree (pnpm makes
# them; worktree-local-config makes them) is removed as a link: rmdir /s and rm -rf
# do not descend into a link, and robocopy runs with /XJ. The test suite pins this
# with a link to a sentinel directory outside the worktree that must survive.
#
# Exit: 0 removed and verified · 1 removal attempted, folder or registration
#       survives (holders reported) · 2 refused, NOTHING was touched
#
# It never deletes a branch, a stash, or anything outside the one folder.
set -u

HERE=$(cd -P -- "$(dirname -- "$0")" && pwd -P)
# #896: a lib that is missing or does not parse is named and nothing is removed
# (sourcing it anyway carries on without the functions that decide what is safe).
if [ ! -r "$HERE/lib-worktree-safety.sh" ] || ! _lib_err=$(bash -n "$HERE/lib-worktree-safety.sh" 2>&1); then
  echo "remove-worktree: $HERE/lib-worktree-safety.sh is missing or does not parse ($(printf '%s' "${_lib_err:-not readable}" | sed -n 1p | tr -d '\000-\037\177' | cut -c1-200)). Nothing was removed. Restore it from canon." >&2
  exit 2
fi
# shellcheck source=lib-worktree-safety.sh
. "$HERE/lib-worktree-safety.sh"

TARGET= LEFTOVER= REPO=. BASE_SET=
CHECK_ARGS=()
RETRIES=${REMOVE_WORKTREE_RETRIES:-3}
RETRY_WAIT=${REMOVE_WORKTREE_RETRY_WAIT:-3}
while [ $# -gt 0 ]; do
  case "$1" in
    --leftover) LEFTOVER=1; shift ;;
    --repo) [ $# -ge 2 ] || { echo "remove-worktree: --repo needs a value" >&2; exit 2; }; REPO=$2; CHECK_ARGS+=(--repo "$2"); shift 2 ;;
    --pr|--residuals|--stash-tag)
      [ $# -ge 2 ] || { echo "remove-worktree: $1 needs a value" >&2; exit 2; }
      CHECK_ARGS+=("$1" "$2"); shift 2 ;;
    --no-pr) CHECK_ARGS+=(--no-pr); shift ;;
    # Its own arm, so this script refuses a bad --base by itself instead of
    # relying on the check to (spec review r3).
    --base)
      [ -z "$BASE_SET" ] || { echo "remove-worktree: --base given twice" >&2; exit 2; }
      [ $# -ge 2 ] || { echo "remove-worktree: --base needs a value: origin/parent/<TICKET>-<slug>" >&2; exit 2; }
      case "$2" in
        '') echo "remove-worktree: --base needs a non-empty value: origin/parent/<TICKET>-<slug>" >&2; exit 2 ;;
        -*) echo "remove-worktree: --base needs a value, not the option '$2'" >&2; exit 2 ;;
      esac
      BASE_SET=1; CHECK_ARGS+=(--base "$2"); shift 2 ;;
    --before-archive) echo "remove-worktree: --before-archive belongs to the check run BEFORE the archive; the removal's own check excuses nothing" >&2; exit 2 ;;
    -h|--help) awk 'NR == 1 { next } /^#/ { print; next } { exit }' "$0"; exit 0 ;;
    -*) echo "remove-worktree: unknown option '$1'" >&2; exit 2 ;;
    *) [ -z "$TARGET" ] || { echo "remove-worktree: one worktree at a time" >&2; exit 2; }; TARGET=$1; shift ;;
  esac
done
[ -n "$TARGET" ] || { echo "usage: remove-worktree.sh <worktree> [--pr N | --no-pr [--base origin/parent/<TICKET>-<slug>] | --leftover] [...]" >&2; exit 2; }
[ -n "$BASE_SET" ] && [ -n "$LEFTOVER" ] && { echo "remove-worktree: --base applies to a registered worktree's check, not --leftover (which runs no check); nothing was touched." >&2; exit 2; }

wt_resolve "$REPO" "$TARGET" || { echo "remove-worktree: nothing was touched." >&2; exit 2; }
ABS=$WT_ABS
echo "remove-worktree: $ABS"

refuse() { echo "REFUSED: $*" >&2; echo "remove-worktree: nothing was touched." >&2; exit 2; }

# leftover_vet: the content rule for a folder git no longer tracks. Prints each
# file that is not build output (the worktree's own .git pointer excepted) and
# returns 1 if there is any; returns 2 if the folder could not be fully listed,
# because a partial listing vouches for nothing (codex r1). Used for --leftover,
# and again after git worktree remove, before ANY fallback delete.
leftover_vet() {
  _lerr=$(mktemp)
  # The prune list IS lib-worktree-safety.sh's WT_BUILD_DIRS. A second copy here
  # would have kept pruning build/, out/, target/ and .agents/ unread after the
  # lib stopped calling them disposable (#867).
  local _pr=() _b
  for _b in $WT_BUILD_DIRS; do _pr+=(-name "$_b" -o); done
  unset '_pr[${#_pr[@]}-1]'
  _other=$(cd "$ABS" && find . -mindepth 1 \( -type d \( "${_pr[@]}" \) -prune \) -o \( ! -type d ! -path ./.git -print \) 2>"$_lerr"); _lrc=$?
  if [ $_lrc -ne 0 ] || [ -s "$_lerr" ]; then
    echo "(the folder could not be fully listed: find exit $_lrc $(head -c 300 "$_lerr" | tr '\n' ' '))"
    rm -f "$_lerr"; return 2
  fi
  rm -f "$_lerr"
  _bad=
  while IFS= read -r _f; do
    _f=${_f#./}
    [ -n "$_f" ] || continue
    wt_is_build "$_f" || _bad="$_bad$_f
"
  done <<< "$_other"
  [ -z "$_bad" ] && return 0
  printf '%s' "$_bad"
  return 1
}

if [ "$WT_REGISTERED" = 1 ]; then
  [ -z "$LEFTOVER" ] || refuse "'$ABS' is still a REGISTERED worktree; --leftover is only for a folder an earlier removal unregistered"
  [ -z "$WT_LOCKED" ] || refuse "the worktree is LOCKED ($WT_LOCKED). A human decides: \`git worktree unlock\` it, then re-run"
  echo "── pre-archive check ──"
  bash "$HERE/pre-archive-check.sh" "$ABS" "${CHECK_ARGS[@]}"; _rc=$?
  [ $_rc -eq 0 ] || refuse "pre-archive-check.sh exited $_rc; the worktree is not clean"
  # TEST-ONLY sync point: with REMOVE_WORKTREE_TEST_SYNC set to a directory, the
  # script announces that the check passed and waits (at most 60 s) for the test
  # to say go. It can only DELAY the removal, never skip a check; the suite uses
  # it to create a file between the check and the delete (codex r1).
  if [ -n "${REMOVE_WORKTREE_TEST_SYNC:-}" ] && [ -d "$REMOVE_WORKTREE_TEST_SYNC" ]; then
    : > "$REMOVE_WORKTREE_TEST_SYNC/checked"
    _w=0; while [ ! -e "$REMOVE_WORKTREE_TEST_SYNC/go" ] && [ $_w -lt 60 ]; do sleep 1; _w=$((_w+1)); done
  fi
  # Copies of gitignored secrets made by worktree-local-config.sh are scrubbed by
  # its PINNED copy first, so a removal that fails partway leaves no secret behind.
  _common=$(git -C "$WT_MAIN" rev-parse --path-format=absolute --git-common-dir)
  _pinned="$_common/lettuce/worktree-local-config.sh"
  if [ -f "$_pinned" ]; then
    echo "── scrub (worktree-local-config --scrub) ──"
    sh "$_pinned" --scrub "$ABS"; _rc=$?
    [ $_rc -eq 0 ] || refuse "worktree-local-config --scrub exited $_rc: a copied secret survives or changed; a human resolves it first"
  fi
else
  [ -n "$LEFTOVER" ] || refuse "'$ABS' is not a registered worktree. If an earlier removal left this folder behind, re-run with --leftover"
  echo "── leftover rules (unregistered folder) ──"
  if [ -d "$ABS/.git" ]; then refuse "'$ABS/.git' is a DIRECTORY: this is a repository, not a worktree leftover"; fi
  if [ -f "$ABS/.git" ]; then
    _gd=$(sed -n 's/^gitdir: //p' "$ABS/.git" | head -1)
    _gdn=$(wt_norm "$_gd" 2>/dev/null) || _gdn=$_gd
    wt_inside "$_gdn" "$WT_MAIN/.git/worktrees" || refuse "'$ABS/.git' points to '$_gd', not into $WT_MAIN/.git/worktrees/"
  fi
  _bad=$(leftover_vet); _vrc=$?
  if [ $_vrc -ne 0 ]; then
    echo "REFUSED: the leftover folder holds files that are not build output, or could not be fully listed — a human moves or deletes them:" >&2
    printf '%s\n' "$_bad" | head -30 | sed 's/^/        /' >&2
    echo "remove-worktree: nothing was touched." >&2
    exit 2
  fi
  echo "PASS  leftover  only build output, empty directories and the worktree's .git pointer remain"
  _herr=$(mktemp); _ho=$(wt_holders "$ABS" 2>"$_herr"); _rc=$?
  _hwhy=$(head -c 400 "$_herr" 2>/dev/null | tr '\n' ' '); rm -f "$_herr"
  [ $_rc -eq 0 ] || refuse "cannot see every process that may hold the folder; a blind check is not a pass${_hwhy:+ ($_hwhy)}"
  [ -z "$_ho" ] || refuse "processes are using the folder: $(printf '%s' "$_ho" | head -3 | tr '\n' ';')"
  echo "PASS  processes no process names the folder"
  case "$_hwhy" in *WARN*) echo "WARN  processes $_hwhy" ;; esac
fi

# ── the delete ────────────────────────────────────────────────────────────────
# Re-derive and re-assert the target immediately before any delete: the delete
# commands below must never receive an empty, relative, or main-checkout path.
_assert_target() {
  case "$ABS" in ''|/|.|..) echo "remove-worktree: internal error: target '$ABS'" >&2; exit 2 ;; esac
  wt_same "${ABS%/*}" "$WT_MAIN/.claude/worktrees" || { echo "remove-worktree: internal error: '$ABS' left .claude/worktrees" >&2; exit 2; }
  ! wt_same "$ABS" "$WT_MAIN" || { echo "remove-worktree: internal error: target is the main checkout" >&2; exit 2; }
}

_win_abs() { cygpath -w -a -- "$ABS"; }

delete_folder() {
  _assert_target
  [ -e "$ABS" ] || return 0
  if [ -n "$WT_IS_WIN" ]; then
    _w=$(_win_abs)
    case "$_w" in [A-Za-z]:\\*) ;; *) echo "remove-worktree: unexpected Windows path '$_w'" >&2; return 1 ;; esac
    MSYS2_ARG_CONV_EXCL='*' cmd /c rmdir /s /q "\\\\?\\$_w" >/dev/null 2>&1
    [ -e "$ABS" ] || { echo "        deleted with: cmd /c rmdir /s /q \"\\\\?\\$_w\""; return 0; }
    _empty=$(mktemp -d)
    _we=$(cygpath -w -a -- "$_empty")
    MSYS2_ARG_CONV_EXCL='*' robocopy "$_we" "$_w" /MIR /XJ /R:1 /W:1 /NFL /NDL /NJH /NJS /NP >/dev/null 2>&1
    rmdir "$_empty" 2>/dev/null
    MSYS2_ARG_CONV_EXCL='*' cmd /c rmdir /s /q "\\\\?\\$_w" >/dev/null 2>&1
    [ -e "$ABS" ] || { echo "        deleted with: robocopy <empty> /MIR /XJ, then cmd /c rmdir /s /q"; return 0; }
    return 1
  fi
  rm -rf -- "$ABS" 2>/dev/null
  [ -e "$ABS" ] || { echo "        deleted with: rm -rf"; return 0; }
  return 1
}

# Prints "yes" when ABS is registered, and also when the registry cannot be read:
# an unreadable registry must fail the final verify, never pass it (codex r6).
registered_now() {
  _rn=$(wt_registered_paths "$WT_MAIN") || { echo "yes (registry unreadable)"; return; }
  printf '%s\n' "$_rn" | while IFS= read -r _l; do
    case "$_l" in W*) _p=$(printf '%s' "$_l" | cut -f2-); _n=$(wt_norm "$_p" 2>/dev/null) || _n=$_p
      wt_same "$_n" "$ABS" && echo yes ;;
    esac
  done | head -1
}

ORIG=$ABS
if [ "$WT_REGISTERED" = 1 ]; then
  echo "── quarantine (git worktree move) ──"
  _q="$WT_MAIN/.claude/worktrees/$WT_NAME.removing-$$"
  [ ! -e "$_q" ] || refuse "'$_q' already exists"
  _out=$(git -C "$WT_MAIN" -c core.longpaths=true worktree move "$ABS" "$_q" 2>&1); _rc=$?
  if [ $_rc -ne 0 ] || [ -e "$ABS" ] || [ ! -d "$_q" ]; then
    echo "        git worktree move: exit $_rc $(printf '%s' "$_out" | head -2 | tr '\n' ' ')"
    echo "RESULT: NOT REMOVED — the worktree could not be moved aside (a process may hold a file inside it); nothing was deleted. $ORIG stays."
    exit 1
  fi
  ABS=$(wt_norm "$_q")
  echo "        moved to $ABS"
  echo "── re-check on the quarantined worktree ──"
  bash "$HERE/pre-archive-check.sh" "$ABS" "${CHECK_ARGS[@]}"; _qrc=$?
  if [ $_qrc -ne 0 ]; then
    _back=$(git -C "$WT_MAIN" -c core.longpaths=true worktree move "$ABS" "$ORIG" 2>&1); _brc=$?
    if [ $_brc -eq 0 ]; then
      echo "RESULT: NOT REMOVED — the worktree changed after the first check (re-check exit $_qrc); moved back to $ORIG; nothing was deleted."
    else
      echo "RESULT: NOT REMOVED — the worktree changed after the first check (re-check exit $_qrc), and moving it back failed ($_back). It is intact at $ABS; nothing was deleted."
    fi
    exit 1
  fi
fi

# TEST-ONLY second sync point (REMOVE_WORKTREE_TEST_SYNC2), after the quarantine
# re-check and before git deletes: the suite uses it to make git refuse, which is
# the only way to reach the post-git re-vet below. It can only delay.
if [ -n "${REMOVE_WORKTREE_TEST_SYNC2:-}" ] && [ -d "$REMOVE_WORKTREE_TEST_SYNC2" ]; then
  printf '%s\n' "$ABS" > "$REMOVE_WORKTREE_TEST_SYNC2/rechecked"
  _w=0; while [ ! -e "$REMOVE_WORKTREE_TEST_SYNC2/go" ] && [ $_w -lt 60 ]; do sleep 1; _w=$((_w+1)); done
fi

echo "── remove ──"
_assert_target
if [ "$WT_REGISTERED" = 1 ]; then
  _out=$(git -C "$WT_MAIN" -c core.longpaths=true worktree remove "$ABS" 2>&1); _rc=$?
  echo "        git -c core.longpaths=true worktree remove: exit $_rc${_out:+ ($(printf '%s' "$_out" | head -2 | tr '\n' ' '))}"
fi

# NOTHING IS FORCE-DELETED UNTIL IT IS RE-VETTED (codex r1). git may have refused
# for a reason that matters (the tree went dirty after the check, from a process
# the Windows holder check cannot see), or deleted part of the tree and stopped.
# Either way the folder that survives is judged again: still registered → the
# full check again; unregistered → the leftover content rule. A failure stops
# here with exit 1, and the folder stays for a human.
if [ -e "$ABS" ]; then
  if [ -n "$(registered_now)" ]; then
    echo "── re-check (git did not remove a registered worktree) ──"
    bash "$HERE/pre-archive-check.sh" "$ABS" "${CHECK_ARGS[@]}"; _rc=$?
    if [ $_rc -ne 0 ]; then
      echo "RESULT: NOT REMOVED — git refused and the re-check failed (exit $_rc); nothing further was deleted. $ABS stays for a human."
      exit 1
    fi
  else
    _bad=$(leftover_vet); _vrc=$?
    if [ $_vrc -ne 0 ]; then
      echo "RESULT: NOT REMOVED — git unregistered the worktree and left files that are not build output, or that could not be listed; nothing further was deleted:"
      printf '%s\n' "$_bad" | head -30 | sed 's/^/        /'
      exit 1
    fi
  fi
fi

_try=1
while [ -e "$ABS" ] && [ "$_try" -le "$RETRIES" ]; do
  echo "        folder survives; delete attempt $_try/$RETRIES"
  delete_folder && break
  _try=$((_try+1))
  [ "$_try" -le "$RETRIES" ] && sleep "$RETRY_WAIT"
done

git -C "$WT_MAIN" worktree prune 2>/dev/null
echo "        git worktree prune: done"

echo "── verify ──"
_gone=1
if [ -e "$ABS" ]; then _gone=; echo "FAIL  exists    test ! -e '$ABS' is FALSE: the folder is still on disk"
else echo "PASS  exists    test ! -e '$ABS' is true"; fi
if [ "$ORIG" != "$ABS" ]; then
  if [ -e "$ORIG" ]; then _gone=; echo "FAIL  exists    '$ORIG' exists again"
  else echo "PASS  exists    test ! -e '$ORIG' is true (the original path)"; fi
fi
if [ -n "$(registered_now)" ]; then _gone=; echo "FAIL  registry  '$ABS' is still in git worktree list"
else echo "PASS  registry  absent from git worktree list"; fi

if [ -n "$_gone" ]; then
  [ -n "$WT_BRANCH" ] && git -C "$WT_MAIN" show-ref --verify --quiet "refs/heads/$WT_BRANCH" \
    && echo "        note: local branch '$WT_BRANCH' remains; this script never deletes branches"
  echo "RESULT: REMOVED — $ABS"
  exit 0
fi

echo "── holders ──"
_ho=$(wt_holders "$ABS"); _rc=$?
if [ $_rc -ne 0 ]; then echo "        cannot see every process that may hold the folder"
elif [ -n "$_ho" ]; then printf '%s\n' "$_ho" | head -10 | sed 's/^/        /'
else echo "        no process names the folder; a process whose only tie is its cwd (often the archived session's own shell) is invisible to this check"
fi
for _h in handle64 handle; do
  if command -v "$_h" >/dev/null 2>&1; then
    MSYS2_ARG_CONV_EXCL='*' "$_h" -nobanner "$(_win_abs)" 2>/dev/null | head -10 | sed 's/^/        /'
    break
  fi
done
echo "RESULT: NOT REMOVED — $ABS survives $RETRIES attempt(s). Stop the holder (or close the app window that owns the session), then re-run with --leftover."
exit 1
