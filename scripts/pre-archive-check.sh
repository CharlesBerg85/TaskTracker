#!/usr/bin/env bash
# pre-archive-check.sh — is this worktree safe to archive and remove? (#505)
#
# WHY THIS EXISTS. Archiving a chip left residue every time (2026-10-01: three
# registered worktrees, locked directories, merged branches), and Liquid Manzana
# nearly lost a hand-written private doc that lived under a git-ignored
# directory. A checklist in prose is a checklist an agent skims. This prints each
# item WITH ITS EVIDENCE and exits non-zero on any failure; the conductor
# archives only on exit 0 (patterns/conductor-mesh.md §9.1).
#
# IT READS AND NEVER WRITES: no stash is popped or dropped, no file is moved, no
# branch touched. The side effects are `git fetch --prune origin`, so "pushed"
# is judged against what origin holds now and not a stale picture, and (1.3,
# #905) the unreferenced objects `git merge-tree --write-tree` leaves in the
# object store when the merge check has to redo a merge; no ref points at them.
#
# Usage (run from the main checkout or any other worktree of the same repo):
#   bash scripts/pre-archive-check.sh <worktree> [--pr N | --no-pr [--base REF]]
#        [--residuals "N M ..."] [--stash-tag TAG]... [--repo DIR]
#
#   --pr N          the PR this worktree's work went into (default: looked up by
#                   the worktree's branch; zero or several matches FAIL). The PR
#                   must be this worktree's: its head branch is this branch, or
#                   its head COMMIT is HEAD (a chip whose local branch name differs
#                   from the PR's head branch, LCX 1.9d). A different name AND a
#                   different commit FAILs.
#   --no-pr         the session made no work of its own: HEAD must be contained
#                   in origin's default branch
#   --base origin/parent/<TICKET>-<slug>
#                   with --no-pr only (#548): judge "no work of its own" against
#                   that PARENT branch instead of the default branch, for a chip
#                   in a parent-branch project that sits on its parent. Refused
#                   (exit 1, a FAIL naming the rule) unless ALL of these hold:
#                   HEAD is on a branch; the value is origin/X or
#                   refs/remotes/origin/X with X in [A-Za-z0-9._/-], a valid ref
#                   name, starting parent/ (orchestrate-parent-ticket.md names
#                   them parent/<TICKET>-<slug>) and not this worktree's own
#                   branch; the MAIN checkout's .claude/integration-mode is
#                   committed, unmodified and declares parent-branch; origin's
#                   refs/heads/X fetches; and HEAD has no commit outside it.
#                   A PASS proves CONTAINMENT in that parent, not that it is the
#                   parent the chip was dispatched from. There is deliberately
#                   NO override flag or environment variable (OBS-286, OBS-263):
#                   a refused chip archives through --pr N, or a human decides.
#                   Bad usage (no value, an empty or dash value, --base twice,
#                   --base without --no-pr) exits 2. Copy-paste, after
#                   `git -C "$CODEX_LOCAL_CLONE" pull --ff-only`:
#                     bash "$CODEX_LOCAL_CLONE/scripts/pre-archive-check.sh" <wt> --no-pr --base origin/parent/<TICKET>-<slug> --before-archive
#                     bash "$CODEX_LOCAL_CLONE/scripts/remove-worktree.sh" <wt> --no-pr --base origin/parent/<TICKET>-<slug>
#   --residuals     for a PR CLOSED unmerged: the issue/PR numbers its residuals
#                   were filed as; each must exist
#   --stash-tag     a tag the session put in its stash messages (repeatable);
#                   stashes are also matched by branch name and by parent SHA
#   --before-archive  the conductor's run BEFORE archive_session: a process whose
#                   ONLY tie is a cwd inside the folder (the idle chip's own
#                   session, visible on Linux) is reported as DEFERRED, not a
#                   failure. A process naming the folder still fails. remove-
#                   worktree.sh never passes this flag: its own run after the
#                   archive excuses nothing.
#
# Exit: 0 every item PASS · 1 at least one FAIL (a refused --base value is a
#       FAIL, not a "has work" verdict; read the merge line) · 2 refused
#       (unsafe path, usage)
#
# Checks, in order:
#   path        the target passes lib-worktree-safety.sh (under .claude/worktrees/,
#               registered, not the main checkout)
#   clean       git status --porcelain --untracked-files=all is empty
#   unpushed    every commit on HEAD is on an origin ref — or its content landed
#               in the PR's merge commit, by the merge check's three tests
#               (squash-merged, branch deleted)
#   stashes     no entry on the SHARED stash stack belongs to this worktree
#   ignored     every git-ignored file is build output, a byte-identical copy of
#               the main checkout's file, or (FAIL) listed for a human to handle
#   ratchet     no legacy per-worktree .claude/pending-closeout
#   closeout    this worktree's PR owes no close-out in the repo-level ratchet
#               (closeout-marker.sh owes; #800: the close-out lock moved from the
#               next merge to archive time)
#   processes   no process names the folder (and on Linux, none has its cwd there)
#   merge       PR MERGED and this branch's work is in the merge commit: HEAD's
#               tree equals its tree; or every file the branch changed is
#               identical there; or (1.3, #905: a merge queue landed it on top of
#               other merges) merging HEAD onto the merge commit's first parent
#               gives exactly its tree. Or CLOSED with residuals
#               filed; or --no-pr with no commits of its own (against --base
#               when given; a refused --base is reported here)
set -u
# #909: no git read in this process honours a replacement ref (refs/replace/,
# `git replace --graft`), a grafts file, or an inherited GIT_REPLACE_REF_BASE or
# GIT_GRAFT_FILE. Each rewrites the LOCAL object graph, so a substituted tree or a
# rewired parent could change what this script decides about a commit (the guard
# admin-merge-gate.sh 1.32 carries, #868). Exported, so every child git inherits it.
unset GIT_REPLACE_REF_BASE
export GIT_NO_REPLACE_OBJECTS=1 GIT_GRAFT_FILE=/nonexistent/lettuce-no-grafts

HERE=$(cd -P -- "$(dirname -- "$0")" && pwd -P)
# A LIB THAT DOES NOT PARSE IS NAMED, NOT STUMBLED OVER (#896, the #890 follow-up).
# This script sources two libs and runs two helpers. `. file` on a file bash cannot
# parse prints the parser's complaint and CARRIES ON: the functions the lib should
# have defined are missing, and the run ended in "command not found" or an unbound
# variable, with no line saying which file was broken. Each one is now parsed first
# (`bash -n`, which runs nothing), and a file that fails is a clean FAIL naming it.
#   lib_parses <file>: 0 when bash can parse it; otherwise 1, and LIB_ERR holds the
#   parser's first line with control bytes removed (it is printed).
lib_parses() {
  local _e
  if _e=$(bash -n "$1" 2>&1); then LIB_ERR=''; return 0; fi
  LIB_ERR=$(printf '%s' "$_e" | sed -n 1p | tr -d '\000-\037\177' | cut -c1-200)
  [ -n "$LIB_ERR" ] || LIB_ERR='bash -n failed and printed nothing'
  return 1
}
# lib-worktree-safety.sh decides which path may be checked at all, so without it
# nothing can be checked: one FAIL line and the NOT CLEAN result, exit 1.
if [ ! -r "$HERE/lib-worktree-safety.sh" ]; then
  printf 'FAIL  %-9s %s\n' lib "$HERE/lib-worktree-safety.sh is missing or unreadable, so no path can be checked"
  echo; echo "RESULT: NOT CLEAN — the check could not start; do not archive or remove anything"; exit 1
elif ! lib_parses "$HERE/lib-worktree-safety.sh"; then
  printf 'FAIL  %-9s %s\n' lib "$HERE/lib-worktree-safety.sh does not parse ($LIB_ERR), so no path can be checked. Restore it from canon"
  echo; echo "RESULT: NOT CLEAN — the check could not start; do not archive or remove anything"; exit 1
fi
# shellcheck source=lib-worktree-safety.sh
. "$HERE/lib-worktree-safety.sh"

TARGET= PR= NO_PR= RESIDUALS= REPO=. TAGS= BEFORE_ARCHIVE= BASE= BASE_SET=
while [ $# -gt 0 ]; do
  case "$1" in
    --pr) [ $# -ge 2 ] || { echo "pre-archive-check: --pr needs a number" >&2; exit 2; }; PR=$2; shift 2 ;;
    --no-pr) NO_PR=1; shift ;;
    # "Given" is BASE_SET, never -n "$BASE": an empty value must not read as
    # "not given" and slip past the refusals below (spec review r3).
    --base)
      [ -z "$BASE_SET" ] || { echo "pre-archive-check: --base given twice" >&2; exit 2; }
      [ $# -ge 2 ] || { echo "pre-archive-check: --base needs a value: origin/parent/<TICKET>-<slug>" >&2; exit 2; }
      case "$2" in
        '') echo "pre-archive-check: --base needs a non-empty value: origin/parent/<TICKET>-<slug>" >&2; exit 2 ;;
        -*) echo "pre-archive-check: --base needs a value, not the option '$2'" >&2; exit 2 ;;
      esac
      BASE=$2; BASE_SET=1; shift 2 ;;
    --before-archive) BEFORE_ARCHIVE=1; shift ;;
    --residuals) [ $# -ge 2 ] || { echo "pre-archive-check: --residuals needs a value" >&2; exit 2; }; RESIDUALS=$2; shift 2 ;;
    --stash-tag) [ $# -ge 2 ] || { echo "pre-archive-check: --stash-tag needs a value" >&2; exit 2; }; TAGS="$TAGS
$2"; shift 2 ;;
    --repo) [ $# -ge 2 ] || { echo "pre-archive-check: --repo needs a value" >&2; exit 2; }; REPO=$2; shift 2 ;;
    # The whole leading comment block, however long it grows: a fixed sed range
    # had already truncated it twice.
    -h|--help) awk 'NR == 1 { next } /^#/ { print; next } { exit }' "$0"; exit 0 ;;
    -*) echo "pre-archive-check: unknown option '$1'" >&2; exit 2 ;;
    *) [ -z "$TARGET" ] || { echo "pre-archive-check: one worktree at a time" >&2; exit 2; }; TARGET=$1; shift ;;
  esac
done
[ -n "$TARGET" ] || { echo "usage: pre-archive-check.sh <worktree> [--pr N | --no-pr [--base origin/parent/<TICKET>-<slug>]] [--residuals \"N ...\"] [--stash-tag T]" >&2; exit 2; }
[ -n "$PR" ] && [ -n "$NO_PR" ] && { echo "pre-archive-check: --pr and --no-pr are exclusive" >&2; exit 2; }
[ -n "$BASE_SET" ] && [ -z "$NO_PR" ] && { echo "pre-archive-check: --base applies only with --no-pr (a chip with no work of its own); a chip with a PR passes --pr N" >&2; exit 2; }
case "$PR" in ''|*[!0-9]*) [ -z "$PR" ] || { echo "pre-archive-check: --pr must be a number" >&2; exit 2; } ;; esac

wt_resolve "$REPO" "$TARGET" || exit 2
if [ "$WT_REGISTERED" != 1 ]; then
  echo "REFUSED: '$WT_ABS' is not a registered worktree of $WT_MAIN; there is nothing for git to check." >&2
  echo "  A folder left behind by an earlier removal is handled by remove-worktree.sh's leftover rules." >&2
  exit 2
fi

FAILS=0 PASSES=0 DEFERRED=0
pass() { PASSES=$((PASSES+1)); printf 'PASS  %-9s %s\n' "$1" "$2"; }
fail() { FAILS=$((FAILS+1)); printf 'FAIL  %-9s %s\n' "$1" "$2"; }
detail() { printf '        %s\n' "$@"; }
G() { git -c core.longpaths=true -C "$WT_ABS" "$@"; }

echo "pre-archive-check: $WT_ABS"
echo "  repo main checkout: $WT_MAIN"
echo "  branch: ${WT_BRANCH:-(detached at $(G rev-parse --short HEAD))}"
pass path "registered worktree directly under $WT_MAIN/.claude/worktrees/ (not the main checkout)"
# A locked worktree cannot be removed (remove-worktree.sh refuses it), so it is not
# ready to archive either: archiving it would leave the folder behind (codex r2).
if [ -n "$WT_LOCKED" ]; then fail lock "the worktree is LOCKED ($WT_LOCKED); a human unlocks it (git worktree unlock) before the archive"
else pass lock "not locked"; fi

# ── fetch first: every "is it on origin" answer below depends on it ───────────
FETCH_OK=1
if ! git -C "$WT_MAIN" fetch --quiet --prune origin 2>/dev/null; then FETCH_OK=; fi
# origin's default branch, RESOLVED or empty. A guessed origin/main that does not
# exist made `rev-list HEAD --not origin/main` error, the error was discarded,
# and a pushed feature branch read as "no work of its own" (codex r1).
DEFAULT_REF=$(git -C "$WT_MAIN" symbolic-ref --quiet refs/remotes/origin/HEAD 2>/dev/null) || DEFAULT_REF=
if [ -n "$DEFAULT_REF" ] && ! git -C "$WT_MAIN" rev-parse --verify --quiet "$DEFAULT_REF^{commit}" >/dev/null; then DEFAULT_REF=; fi
if [ -z "$DEFAULT_REF" ] && git -C "$WT_MAIN" rev-parse --verify --quiet "refs/remotes/origin/main^{commit}" >/dev/null \
   && ! git -C "$WT_MAIN" for-each-ref --format=x refs/remotes/origin/master refs/remotes/origin/trunk | grep -q x; then
  DEFAULT_REF=refs/remotes/origin/main
fi
HEAD_SHA=$(G rev-parse HEAD)
HEAD_TREE=$(G rev-parse 'HEAD^{tree}')

# ── --base (#548): ONE verdict, computed before the stash and merge checks ─────
# Each step's first failure is the verdict and nothing falls back to "contained"
# (this script's fail-open history: OBS-286, OBS-263). The stash check and the
# merge check both read BASE_OK/BASE_OID, so there is one predicate, not two
# that can disagree (eng review F6). Steps, in order:
#   0a branch   0b spelling: origin/X or refs/remotes/origin/X, X not HEAD,
#               X in [A-Za-z0-9._/-], a valid ref name   0c X starts parent/
#   1 X is not this worktree's own branch (case-folded: a case-insensitive
#     filesystem resolves origin/Fix/x to origin/fix/x)
#   2 the main checkout's .claude/integration-mode is committed, unmodified and
#     declares parent-branch (read by canon's own reader, beside this script)
#   3 origin's refs/heads/X fetches by an explicit refspec (a single-branch
#     refspec never updates the tracking ref, so the global fetch proves nothing)
#   4 the fetched ref resolves; that OID, not the movable ref, is used from here
# Containment (HEAD has no commit outside BASE_OID) is judged in the merge check.
BASE_OK= BASE_OID= BASE_MSG= BASE_X=
IM_READER="$HERE/../.claude/hooks/integration-mode.sh"
BASE_CHARS='abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._/-'
# sanitize: one line of a tool's stderr, safe to print (no control characters, no
# URL credentials, at most 200 bytes).
sanitize() { printf '%s' "$1" | head -n 1 | tr -d '\000-\010\013-\037\177' | sed 's#://[^/@]*@#://***@#' | cut -c1-200; }
base_verdict() {
  local v=$BASE x mk im imrc ef imerr rc
  if [ -z "$WT_BRANCH" ]; then BASE_MSG="--base: needs a branch; HEAD is detached"; return 1; fi
  case "$v" in
    refs/remotes/origin/*) x=${v#refs/remotes/origin/} ;;
    origin/*) x=${v#origin/} ;;
    *) BASE_MSG="--base: '$v' is not under refs/remotes/origin (spell it origin/parent/<TICKET>-<slug>)"; return 1 ;;
  esac
  if [ -z "$x" ]; then BASE_MSG="--base: '$v' is not under refs/remotes/origin (it names no branch)"; return 1; fi
  if [ "$x" = HEAD ]; then BASE_MSG="--base: '$v' names origin's HEAD alias, not a branch"; return 1; fi
  case "$x" in *[!$BASE_CHARS]*) BASE_MSG="--base: '$v' has characters outside [A-Za-z0-9._/-]"; return 1 ;; esac
  if ! git check-ref-format "refs/remotes/origin/$x"; then BASE_MSG="--base: '$v' is not a valid ref name"; return 1; fi
  case "$x" in
    parent/?*) ;;
    *) BASE_MSG="--base: '$v' names no parent branch (canon names them parent/<TICKET>-<slug>, prompts/snippets/orchestrate-parent-ticket.md)"; return 1 ;;
  esac
  if [ "$(printf '%s' "$x" | tr 'A-Z' 'a-z')" = "$(printf '%s' "$WT_BRANCH" | tr 'A-Z' 'a-z')" ]; then
    BASE_MSG="--base: '$v' names this worktree's own branch; name the PARENT branch the chip forked from"; return 1
  fi
  mk="$WT_MAIN/.claude/integration-mode"
  if [ ! -f "$IM_READER" ]; then BASE_MSG="--base: integration-mode reader not found at $IM_READER; fix the canon clone"; return 1; fi
  # The marker is an authority, so a working-tree edit must not unlock --base:
  # a session could write one line and grant itself the relaxation (eng F4).
  # The file's CONTENT is hashed against HEAD's blob, not asked of `git diff`:
  # an assume-unchanged or skip-worktree bit makes diff skip the working tree
  # (codex review of #588). `hash-object --path` applies the same clean/eol
  # conversion a commit would, so a CRLF checkout of an LF blob still matches.
  # A symlink is refused outright: its blob is the link text, not the marker.
  if [ -e "$mk" ] || [ -L "$mk" ]; then
    local mkblob mkhead mkidx
    mkblob=$(git -C "$WT_MAIN" hash-object --path=.claude/integration-mode -- "$mk" 2>/dev/null) || mkblob=
    mkhead=$(git -C "$WT_MAIN" rev-parse -q --verify "HEAD:.claude/integration-mode" 2>/dev/null) || mkhead=
    # The INDEX entry must be HEAD's too: a staged edit with the working copy
    # restored would otherwise pass as "committed" (codex r2 of #588).
    mkidx=$(git -C "$WT_MAIN" rev-parse -q --verify ":.claude/integration-mode" 2>/dev/null) || mkidx=
    if [ -L "$mk" ] || [ -z "$mkblob" ] || [ -z "$mkhead" ] || [ "$mkblob" != "$mkhead" ] \
       || [ "$mkidx" != "$mkhead" ]; then
      BASE_MSG="--base: $mk is not committed (an uncommitted marker cannot unlock --base); commit it in the main checkout"; return 1
    fi
  fi
  ef=$(mktemp)
  im=$(bash "$IM_READER" --root "$WT_MAIN" 2>"$ef"); imrc=$?
  imerr=$(sanitize "$(cat "$ef" 2>/dev/null)"); rm -f "$ef"
  if [ $imrc -ne 0 ]; then
    BASE_MSG="--base: integration-mode.sh exited $imrc reading $mk: ${imerr:-no message}; fix the marker"; return 1
  fi
  case " $im " in
    *" source=default "*) BASE_MSG="--base: no integration mode is declared at $mk (source=default); declare 'parent-branch <YYYY-MM-DD> <who>' there and commit it"; return 1 ;;
  esac
  case " $im " in
    *" mode=parent-branch "*) ;;
    *) BASE_MSG="--base: $mk declares '$(sanitize "$im")', not parent-branch; --base applies only to a parent-branch project, so ask the human"; return 1 ;;
  esac
  case " $im " in
    *" source=declared "*) ;;
    *) BASE_MSG="--base: integration-mode.sh did not report a declared mode ('$(sanitize "$im")')"; return 1 ;;
  esac
  ef=$(mktemp)
  GIT_TERMINAL_PROMPT=0 git -C "$WT_MAIN" fetch --quiet --no-tags origin "+refs/heads/$x:refs/remotes/origin/$x" 2>"$ef"; rc=$?
  if [ $rc -ne 0 ]; then
    BASE_MSG="--base: git fetch of origin's refs/heads/$x failed (exit $rc): $(sanitize "$(cat "$ef" 2>/dev/null)")"; rm -f "$ef"; return 1
  fi
  rm -f "$ef"
  BASE_OID=$(git -C "$WT_MAIN" rev-parse --verify --quiet "refs/remotes/origin/$x^{commit}") || BASE_OID=
  if [ -z "$BASE_OID" ]; then BASE_MSG="--base: origin/$x cannot be resolved after fetching it"; return 1; fi
  BASE_X=$x
  return 0
}
[ -n "$BASE_SET" ] && base_verdict && BASE_OK=1

# base_hint: on the default-branch "has work" FAIL, a parent-branch project gets
# the parents HEAD sits on, as ADVISORY lines. It never changes the verdict, and
# a candidate is printed only if its name is plain [A-Za-z0-9._/-]: anyone who
# can push could otherwise plant a shell command for an agent to copy (eng F1).
base_hint() {
  local im c n=0 cands
  [ -f "$IM_READER" ] || return 0
  im=$(bash "$IM_READER" --root "$WT_MAIN" 2>/dev/null) || return 0
  case " $im " in *" mode=parent-branch "*) ;; *) return 0 ;; esac
  cands=$(G for-each-ref --contains HEAD --format='%(refname:short)' refs/remotes/origin/parent/ 2>/dev/null) || return 0
  detail "this project is declared parent-branch: a chip that sits on its parent branch passes --base (there is no override)"
  while IFS= read -r c; do
    c=${c%$'\r'}
    case "$c" in origin/parent/?*) ;; *) continue ;; esac
    case "$c" in *[!$BASE_CHARS]*) continue ;; esac
    n=$((n+1)); [ $n -le 5 ] || break
    detail "candidate (unverified until you run it): --base '$c'"
  done <<< "$cands"
  [ $n -gt 0 ] || detail "shape: --base 'origin/parent/<TICKET>-<slug>'"
}

# ── merge state is computed first because "unpushed" may lean on it ───────────
MERGE_STATE= MERGE_SHA= MERGE_MSG= TREE_EQ= LANDED_HOW=
if [ -n "$NO_PR" ]; then
  MERGE_STATE=NO_PR
else
  if ! command -v gh >/dev/null 2>&1; then
    MERGE_STATE=ERROR; MERGE_MSG="gh is not installed: the PR state cannot be read (pass --no-pr only for a session with no work)"
  else
    if [ -z "$PR" ]; then
      if [ -z "$WT_BRANCH" ]; then
        MERGE_STATE=ERROR; MERGE_MSG="detached HEAD and no --pr: cannot find the PR; pass --pr N or --no-pr"
      else
        _nums=$(cd "$WT_MAIN" && gh pr list --head "$WT_BRANCH" --state all --json number --jq '.[].number' 2>/dev/null); _rc=$?
        if [ $_rc -ne 0 ]; then MERGE_STATE=ERROR; MERGE_MSG="gh pr list failed (exit $_rc): PR state unknown, so this fails closed"
        else
          _n=$(printf '%s\n' "$_nums" | grep -c '[0-9]')
          if [ "$_n" -eq 1 ]; then PR=$(printf '%s\n' "$_nums" | grep '[0-9]')
          elif [ "$_n" -eq 0 ]; then MERGE_STATE=ERROR; MERGE_MSG="no PR has head branch '$WT_BRANCH'; pass --pr N, or --no-pr for a session with no work"
          else MERGE_STATE=ERROR; MERGE_MSG="$_n PRs have head branch '$WT_BRANCH' ($(echo $_nums)); pass --pr N"
          fi
        fi
      fi
    fi
    if [ -n "$PR" ] && [ -z "$MERGE_STATE" ]; then
      _json=$(cd "$WT_MAIN" && gh pr view "$PR" --json state,mergeCommit,headRefName,headRefOid --jq '.state + "|" + (.mergeCommit.oid // "") + "|" + .headRefName + "|" + (.headRefOid // "")' 2>/dev/null); _rc=$?
      if [ $_rc -ne 0 ] || [ -z "$_json" ]; then MERGE_STATE=ERROR; MERGE_MSG="gh pr view $PR failed (exit $_rc): PR state unknown, so this fails closed"
      else
        MERGE_STATE=${_json%%|*}; _rest=${_json#*|}; MERGE_SHA=${_rest%%|*}; _rest=${_rest#*|}
        # The head commit is the LAST field and the branch is everything between:
        # git allows `|` in a branch name, a commit id never holds one (codex r3
        # of #588; splitting at the first `|` cut such a name short). A reply
        # without the fourth field leaves _proid = the branch name, which never
        # equals a commit id, so the identity check below fails closed.
        _prhead=${_rest%|*}; _proid=${_rest##*|}
        # An explicit --pr must be THIS worktree's PR (codex r3): a wrong number
        # would let another PR's state stand in for this branch's. The PR is this
        # worktree's when its head branch is this branch OR its head COMMIT is
        # HEAD: a chip whose local branch is named differently from the PR's head
        # branch, with HEAD at the PR head, is the same work (LAMP 1.19, LCX 1.9d).
        # A DETACHED HEAD has no branch to match, so only the head commit can name
        # it: any PR used to stand in for a detached worktree (codex review of #588).
        if [ "$_proid" != "$HEAD_SHA" ] && { [ -z "$WT_BRANCH" ] || [ "$_prhead" != "$WT_BRANCH" ]; }; then
          MERGE_STATE=ERROR; MERGE_MSG="PR #$PR's head branch is '$_prhead', not this worktree's '${WT_BRANCH:-(detached HEAD)}', and its head commit '$(printf '%.12s' "$_proid")' is not HEAD $(printf '%.12s' "$HEAD_SHA")"
        fi
      fi
    fi
  fi
fi
if [ "$MERGE_STATE" = MERGED ] && [ -n "$MERGE_SHA" ]; then
  G cat-file -e "$MERGE_SHA^{commit}" 2>/dev/null || git -C "$WT_MAIN" fetch --quiet origin "$MERGE_SHA" 2>/dev/null || true
  if _mt=$(G rev-parse "$MERGE_SHA^{tree}" 2>/dev/null); then
    if [ "$_mt" = "$HEAD_TREE" ]; then TREE_EQ=1; LANDED_HOW="HEAD's tree $HEAD_TREE equals the merge commit's tree"
    else
      # MAIN MAY HAVE MOVED BEFORE THE MERGE (codex r9). A squash of a branch that
      # was behind holds other people's changes too, so whole trees differ while
      # every line of this branch landed. Second test: each file this branch
      # changed since its merge-base with the merge commit is byte-identical (or
      # deleted in both) in the merge commit. A conflict resolution that altered
      # one of them fails it: the safe direction.
      # EXACT, AND CLOSED ON ANY DOUBT (LiquidAcre wallet codex High on canon
      # d0d1f52a). It read `diff --name-only`, which QUOTES a path holding a
      # tab, newline, quote or backslash; both `rev-parse tree:<quoted>` lookups
      # failed, empty equalled empty, and unmerged work counted as landed. It
      # also compared object ids only, so a chmod or a file<->symlink swap the
      # merge left out counted as landed. Now no path is ever passed back to git
      # as an argument (Git for Windows mangles such argv too): two NUL-separated
      # tree diffs, (1) merge-base -> HEAD, the files this branch changed, and
      # (2) merge commit -> HEAD, every path whose mode, type, object id or
      # presence differs. A changed file found in (2) did not land. A path
      # deleted in both is in neither (2) nor a miss. Paths are compared as
      # `printf %q` encodings, which hold no raw newline, so one newline-framed
      # string is the set (bash 3.2 has no associative arrays). Each list ends
      # with an empty record printf adds only after git succeeded (no path is
      # empty): a list cut short is a FAIL, never a pass.
      # THE MERGE'S OWN FILES COUNT TOO (1.3, #905). List (1) alone misses a commit
      # made AFTER the merge that puts a file back to its base text: that file is
      # no longer in merge-base -> HEAD, so nothing compared it, and work after
      # the merge passed. So the set also holds (3) first parent -> merge commit,
      # every file the merge itself changed: what landed and what HEAD holds must
      # agree on each. The first parent is the base the PR landed on (a squash
      # has only that parent; a merge commit's second parent is the PR head). No
      # readable first parent (a shallow clone) is a FAIL, never a shorter set.
      TREE_EQ=0
      _p1=$(G rev-parse --verify --quiet "$MERGE_SHA^1^{commit}" 2>/dev/null) || _p1=
      if [ -z "$_p1" ]; then
        LANDED_HOW="the merge commit's first parent cannot be read (a shallow clone?), so the files the merge changed cannot be listed"
      elif _mb=$(G merge-base HEAD "$MERGE_SHA" 2>/dev/null); then
        _nl=$'\n' _set=$'\n' _miss= _nchg=0 _done= _done2= _done3=
        while IFS= read -r -d '' _p; do
          if [ -z "$_p" ]; then _done=1; continue; fi
          _nchg=$((_nchg+1)); printf -v _q '%q' "$_p"; _set="$_set$_q$_nl"
        done < <(G -c core.quotepath=false diff-tree -r -z --name-only --no-renames "$_mb" "$HEAD_SHA" 2>/dev/null && printf '\0')
        while IFS= read -r -d '' _p; do
          if [ -z "$_p" ]; then _done3=1; continue; fi
          printf -v _q '%q' "$_p"
          case "$_set" in *"$_nl$_q$_nl"*) ;; *) _nchg=$((_nchg+1)); _set="$_set$_q$_nl" ;; esac
        done < <(G -c core.quotepath=false diff-tree -r -z --name-only --no-renames "$_p1" "$MERGE_SHA" 2>/dev/null && printf '\0')
        while IFS= read -r -d '' _p; do
          if [ -z "$_p" ]; then _done2=1; continue; fi
          printf -v _q '%q' "$_p"
          case "$_set" in *"$_nl$_q$_nl"*) _miss="$_miss $_p" ;; esac
        done < <(G -c core.quotepath=false diff-tree -r -z --name-only --no-renames "$MERGE_SHA" "$HEAD_SHA" 2>/dev/null && printf '\0')
        if [ -z "$_done" ] || [ -z "$_done2" ] || [ -z "$_done3" ]; then
          LANDED_HOW="could not list the files this branch changed since $(printf '%.7s' "$_mb"), the files the merge commit changed, or how they differ in the merge commit"
        elif [ -z "$_miss" ] && [ "$_nchg" -gt 0 ]; then
          TREE_EQ=1; LANDED_HOW="main moved before the merge, but all $_nchg file(s) this branch changed since $(printf '%.7s' "$_mb"), or the merge commit changed, are identical (mode and content) in the merge commit and HEAD"
        else
          # THIRD TEST (1.3, #905): THE BRANCH'S OWN CHANGE, NOT WHOLE FILES. A merge
          # queue lands a PR on top of other merges, so any file another PR also
          # changed differs from HEAD's copy though none of this branch's lines is
          # missing (Liquid Referrals 386, 391, 400: the records files, then
          # docs/README.md). A merge COMMIT onto a moved base reaches here the same
          # way (its merge-base with HEAD is HEAD, so list (1) alone was empty and
          # an empty list never passed).
          # The question asked is exact: does merging THIS HEAD onto the merge
          # commit's first parent (what the base was when it landed) give the
          # merge commit's tree, with no conflict? That is the merge GitHub made,
          # done again with the HEAD in front of us. A commit or edit made after
          # the merge gives another tree, and so does a merge that left a line
          # out: both stay a FAIL. "HEAD's diff adds nothing to the merge commit"
          # was NOT used: it passes an edit after the merge that takes one of the
          # branch's own lines back to the base text.
          # CLOSED ON ANY DOUBT: a conflict, an error (git older than 2.38 has no
          # `merge-tree --write-tree`), or output that is not exactly the merge
          # commit's tree id leaves TREE_EQ at 0.
          LANDED_HOW="differs in:$(printf '%s' "$_miss" | tr '\000-\037\177' '?' | cut -c1-300)"
          _rt=$(G merge-tree --write-tree --no-messages "$_p1" "$HEAD_SHA" 2>/dev/null); _rrc=$?
          if [ $_rrc -eq 0 ] && [ -n "$_rt" ] && [ "$_rt" = "$_mt" ]; then
            TREE_EQ=1; LANDED_HOW="main moved before the merge and other changes share this branch's files, but merging HEAD onto the merge commit's first parent $(printf '%.7s' "$_p1") gives exactly the merge commit's tree, so nothing on this branch is missing from it"
          elif [ $_rrc -eq 0 ]; then
            LANDED_HOW="$LANDED_HOW; and merging HEAD onto the merge commit's first parent $(printf '%.7s' "$_p1") does not give the merge commit's tree"
          elif [ $_rrc -eq 1 ]; then
            LANDED_HOW="$LANDED_HOW; and merging HEAD onto the merge commit's first parent $(printf '%.7s' "$_p1") conflicts"
          else
            LANDED_HOW="$LANDED_HOW; and merging HEAD onto the merge commit's first parent $(printf '%.7s' "$_p1") could not be tried (git merge-tree --write-tree exit $_rrc; it needs git 2.38 or later)"
          fi
        fi
      fi
    fi
  fi
fi

# ── clean ──────────────────────────────────────────────────────────────────────
_st=$(G status --porcelain=v1 --untracked-files=all 2>&1); _rc=$?
if [ $_rc -ne 0 ]; then fail clean "git status failed (exit $_rc): $_st"
elif [ -z "$_st" ]; then pass clean "git status --porcelain --untracked-files=all: 0 entries"
else
  fail clean "git status shows $(printf '%s\n' "$_st" | wc -l | tr -d ' ') modified/untracked entr(y/ies):"
  printf '%s\n' "$_st" | head -20 | while IFS= read -r l; do detail "$l"; done
fi

# ── unpushed ──────────────────────────────────────────────────────────────────
if [ -z "$FETCH_OK" ]; then
  fail unpushed "git fetch origin failed: cannot tell pushed from unpushed against a stale picture"
else
  _un=$(G rev-list HEAD --not --remotes=origin 2>/dev/null); _urc=$?; _unc=$(printf '%s' "$_un" | grep -c . || true)
  if [ $_urc -ne 0 ]; then fail unpushed "git rev-list HEAD --not --remotes=origin failed (exit $_urc): unpushed work cannot be ruled out"
  elif [ "$_unc" -eq 0 ]; then pass unpushed "git rev-list HEAD --not --remotes=origin: 0 commits ($HEAD_SHA is on origin)"
  elif [ "$TREE_EQ" = 1 ]; then pass unpushed "$_unc commit(s) on no origin ref, but its content landed in PR #$PR's merge commit $MERGE_SHA (squash-merged, branch deleted on origin: $LANDED_HOW)"
  else
    fail unpushed "$_unc commit(s) on HEAD are on no origin ref:"
    G log --oneline -n 10 HEAD --not --remotes=origin | while IFS= read -r l; do detail "$l"; done
  fi
fi

# ── stashes (shared stack: match, report, never pop) ──────────────────────────
_own=
# With a --base that passed every check, the chip's own commits are the ones not
# in its PARENT: a parent commit is the parent's, and a stash on it is not this
# chip's (CEO review; it was the likeliest field blocker for a parent-branch
# PASS). Any refused --base keeps the default branch, the stricter set.
# OWN_OK: the set could be computed. A failed rev-list, or no default branch to
# subtract, left _own empty and the parent test below silently matched nothing,
# so a stash on one of this branch's commits passed (#867, the same fail-open
# class). Without the set, any stash not matched another way is unattributable,
# and an unattributable stash fails the check.
_own_ok=
if [ -n "$BASE_OK" ]; then _own=$(G rev-list HEAD --not "$BASE_OID" 2>/dev/null) && _own_ok=1
elif [ -n "$DEFAULT_REF" ]; then _own=$(G rev-list HEAD --not "$DEFAULT_REF" 2>/dev/null) && _own_ok=1
fi
_stl=$(git -C "$WT_MAIN" stash list --format='%H%x09%gd%x09%gs' 2>/dev/null); _strc=$?
_total=$(printf '%s' "$_stl" | grep -c . || true)
_hits=
while IFS= read -r _e; do
  [ -n "$_e" ] || continue
  _h=$(printf '%s' "$_e" | cut -f1); _gs=$(printf '%s' "$_e" | cut -f3-)
  _m=
  if [ -n "$WT_BRANCH" ]; then
    case "$_gs" in "On $WT_BRANCH: "*|"WIP on $WT_BRANCH: "*) _m="branch $WT_BRANCH" ;; esac
  fi
  while IFS= read -r _t; do
    [ -n "$_t" ] || continue
    case "$_gs" in *"$_t"*) _m="tag '$_t'" ;; esac
  done <<< "$TAGS"
  if [ -z "$_m" ] && [ -z "$_own_ok" ]; then
    _m="unattributable: this branch's own commits could not be listed (no default branch resolved, or rev-list failed)"
  fi
  if [ -z "$_m" ]; then
    _par=$(git -C "$WT_MAIN" rev-parse --verify --quiet "$_h^1" 2>/dev/null) || _m="unattributable: its parent commit cannot be read"
    # Only a parent that is one of this branch's OWN commits (not on the default
    # branch) identifies the stash. "Parent is HEAD" does not: every worktree
    # sitting on origin/main shares that HEAD with every stash made on main.
    if [ -n "$_own" ] && printf '%s\n' "$_own" | grep -qxF "$_par"; then _m="parent $(printf '%.7s' "$_par") is this branch's own commit"
    fi
  fi
  [ -n "$_m" ] && _hits="$_hits$_e (matched: $_m)
"
done <<< "$_stl"
if [ $_strc -ne 0 ]; then fail stashes "git stash list failed (exit $_strc): a stash of this worktree cannot be ruled out"
elif [ -z "$_hits" ]; then pass stashes "0 of $_total stash entr(y/ies) match this worktree (branch name, tags, parent SHA)"
else
  fail stashes "stash entries belong to this worktree — NOT popped; apply by SHA where the work belongs, then a human drops them:"
  printf '%s' "$_hits" | while IFS= read -r l; do [ -n "$l" ] && detail "$l"; done
fi

# ── ignored files ─────────────────────────────────────────────────────────────
# ENUMERATION MUST SUCCEED. A listing that errored, or warned (a directory git or
# find could not open), is partial, and a partial list of ignored files is not
# evidence that none is hand-written (codex r1).
_errf=$(mktemp); ENUM_ERR=
_ign=$(G ls-files --others --ignored --exclude-standard --directory 2>"$_errf"); _rc=$?
if [ $_rc -ne 0 ] || [ -s "$_errf" ]; then ENUM_ERR="git ls-files (exit $_rc): $(head -c 300 "$_errf" | tr '\n' ' ')"; fi
_build=0 _copies=0 _state=0 _links=0 _tool=0 _hand=
# TOOL LEFTOVERS (#621, #780): files a tool regenerates or writes as diagnostics,
# which Charles deleted by hand before EVERY archive (LAWAP 1.7–1.11). EXACT paths
# at the worktree root only: the same name anywhere else is still hand-written.
#   .claude/hooks/audit.log           the product hooks' session log (diagnostic)
#   next-env.d.ts                     Next.js's generated type stub (rewritten by next dev/build)
#   .claude/handoff-threshold-tokens  the per-machine copy .worktreeinclude plants
#   .gstack/.gitignore, .gstack/browse-audit.jsonl, .gstack/browse-<name>.log
#                                     the gstack browser daemon's runtime output
_tool_leftover() {
  case "$1" in
    .claude/hooks/audit.log|next-env.d.ts|.claude/handoff-threshold-tokens|.gstack/.gitignore|.gstack/browse-audit.jsonl) return 0 ;;
    .gstack/*/*) return 1 ;;
    .gstack/browse-*.log) return 0 ;;
  esac
  return 1
}
_classify() {   # <relpath of a file>
  _f=$1
  if wt_is_build "$_f"; then _build=$((_build+1)); return; fi
  # A LINK is disposable only as a copy: the main checkout holds a link at the
  # same path with the same text (#867). Any other ignored link was made by
  # hand, and deleting it loses what it pointed at, so it is listed.
  if [ -L "$WT_ABS/$_f" ]; then
    if [ -L "$WT_MAIN/$_f" ] && _lw=$(readlink "$WT_ABS/$_f" 2>/dev/null) && _lm=$(readlink "$WT_MAIN/$_f" 2>/dev/null) \
       && [ -n "$_lw" ] && [ "$_lw" = "$_lm" ]; then _links=$((_links+1)); return; fi
    _hand="$_hand$_f (a link to $(readlink "$WT_ABS/$_f" 2>/dev/null || echo '?'))
"
    return
  fi
  case "$_f" in
    .claude/declared-mode|.claude/current-ticket|.claude/pickup-observations.jsonl|.claude/ci-waiver|.claude/active-corrections)
      _state=$((_state+1)); return ;;
  esac
  if _tool_leftover "$_f"; then _tool=$((_tool+1)); return; fi
  if [ -f "$WT_MAIN/$_f" ] && cmp -s "$WT_ABS/$_f" "$WT_MAIN/$_f"; then _copies=$((_copies+1)); return; fi
  _hand="$_hand$_f
"
}
_prune=()
for _b in $WT_BUILD_DIRS; do _prune+=(-name "$_b" -o); done
unset '_prune[${#_prune[@]}-1]'
while IFS= read -r _e; do
  [ -n "$_e" ] || continue
  case "$_e" in
    */)
      if wt_is_build "$_e"; then _build=$((_build+1)); continue; fi
      # A wholly ignored directory: expand it, pruning build trees inside it.
      _found=$(cd "$WT_ABS" && find "${_e%/}" \( "${_prune[@]}" \) -prune -o \( -type f -o -type l \) -print 2>"$_errf"); _rc=$?
      if [ $_rc -ne 0 ] || [ -s "$_errf" ]; then ENUM_ERR="${ENUM_ERR:+$ENUM_ERR; }find ${_e%/} (exit $_rc): $(head -c 300 "$_errf" | tr '\n' ' ')"; fi
      while IFS= read -r _f; do
        [ -n "$_f" ] && _classify "$_f"
      done <<< "$_found" ;;
    *) _classify "$_e" ;;
  esac
done <<< "$_ign"
rm -f "$_errf"
if [ -n "$ENUM_ERR" ]; then
  fail ignored "could not list every git-ignored file, so none can be vouched for: $ENUM_ERR"
  [ -n "$_hand" ] && printf '%s' "$_hand" | while IFS= read -r l; do [ -n "$l" ] && detail "also hand-written: $l"; done
elif [ -z "$_hand" ]; then
  pass ignored "no hand-written ignored files (build output: $_build, copies of the main tree: $_copies, session markers: $_state, tool leftovers: $_tool, links: $_links)"
else
  fail ignored "git-ignored files that exist nowhere else — move, commit, or have a HUMAN delete each, then re-run:"
  # A whole ignored build/ or out/ tree is listed file by file since #867, so the
  # list is capped; the count says how much more there is.
  _hn=$(printf '%s' "$_hand" | grep -c . || true)
  printf '%s' "$_hand" | head -40 | while IFS= read -r l; do [ -n "$l" ] && detail "$l"; done
  [ "$_hn" -le 40 ] || detail "… and $((_hn-40)) more"
fi

# ── legacy per-worktree close-out ratchet ─────────────────────────────────────
if [ -e "$WT_ABS/.claude/pending-closeout" ]; then
  fail ratchet ".claude/pending-closeout exists in the worktree: a close-out is still owed ($(head -c 200 "$WT_ABS/.claude/pending-closeout" 2>/dev/null | tr '\n' ' '))"
else
  pass ratchet "no per-worktree .claude/pending-closeout"
fi

# ── close-out owed: THE LOCK IS HERE NOW (#800 PR B, Charles decision 6) ────────
# The merge gate stopped holding the next merge for the previous close-out; this
# check is what keeps the debt from being lost. A worktree whose PR is armed in
# the repo-level ratchet (or has an arm intent and has MERGED: a queued or
# --auto merge the gate never saw land) is not archived until close-out "post"
# posts its CLOSE-OUT COMPLETE comment, which settles the marker (#780) and,
# since closeout-marker.sh 1.3, an arm intent on its own (#956).
# Read-only: `closeout-marker.sh owes` never writes.
CO_HELPER="$HERE/../.claude/hooks/closeout-marker.sh"
if [ -z "$PR" ] || [ "$MERGE_STATE" = NO_PR ]; then
  pass closeout "no PR of this worktree's own, so no close-out owed by it"
elif [ ! -r "$CO_HELPER" ]; then
  fail closeout "$CO_HELPER is missing, so whether PR #$PR owes a close-out cannot be checked"
elif ! lib_parses "$CO_HELPER"; then
  fail closeout "$CO_HELPER does not parse ($LIB_ERR), so whether PR #$PR owes a close-out cannot be checked. Restore it from the last vend"
elif [ -r "${CO_HELPER%/*}/lib-hook-input.sh" ] && ! lib_parses "${CO_HELPER%/*}/lib-hook-input.sh"; then
  fail closeout "${CO_HELPER%/*}/lib-hook-input.sh does not parse ($LIB_ERR); closeout-marker.sh sources it, so whether PR #$PR owes a close-out cannot be checked. Restore it from the last vend"
else
  _co=$(CLAUDE_PROJECT_DIR="$WT_ABS" bash "$CO_HELPER" owes "$PR" 2>/dev/null); _corc=$?
  case "$_corc:$_co" in
    1:) pass closeout "PR #$PR owes no close-out (no marker, no arm intent)" ;;
    0:armed) fail closeout "PR #$PR still owes its close-out. Run close-out in mode \"post\" for PR #$PR; its 'CLOSE-OUT COMPLETE — #$PR <merge SHA>' comment settles the marker. Posted from another clone? bash .claude/hooks/closeout-marker.sh settle $PR" ;;
    0:intent)
      if [ "$MERGE_STATE" = MERGED ]; then
        fail closeout "PR #$PR merged after its merge command returned (a queue or --auto merge) and owes its close-out. Run close-out in mode \"post\" for PR #$PR; its 'CLOSE-OUT COMPLETE — #$PR <merge SHA>' comment settles it. Comment already on the PR (posted from another clone, or by a helper older than 1.3)? bash .claude/hooks/closeout-marker.sh settle $PR, then re-run this check"
      elif [ "$MERGE_STATE" = OPEN ]; then
        fail closeout "PR #$PR is queued to merge (an arm intent is waiting): archive after it lands and its close-out is posted"
      else pass closeout "PR #$PR has a stale arm intent but did not merge ($MERGE_STATE); no close-out owed"
      fi ;;
    "0:unknown: "*) fail closeout "a close-out marker cannot be read or names no PR (${_co#unknown: }); it may be PR #$PR's debt, so this fails closed. Fix or remove that file, then re-run this check" ;;
    *) fail closeout "closeout-marker.sh owes $PR answered '$_co' (exit $_corc): cannot tell, so this fails closed" ;;
  esac
fi

# ── processes ─────────────────────────────────────────────────────────────────
_herr=$(mktemp)
_ho=$(wt_holders "$WT_ABS" 2>"$_herr"); _rc=$?
_hwhy=$(head -c 400 "$_herr" 2>/dev/null | tr '\n' ' '); rm -f "$_herr"
if [ $_rc -ne 0 ]; then fail processes "cannot see every process that may hold the folder; a blind check is not a pass${_hwhy:+ ($_hwhy)}"
  [ -n "$_ho" ] && printf '%s\n' "$_ho" | head -10 | while IFS= read -r l; do detail "also holding: $l"; done
elif [ -z "$_ho" ]; then
  if [ -n "$WT_IS_WIN" ]; then pass processes "no process command line names the folder (Windows: a process whose only tie is its cwd is invisible here; remove-worktree.sh reports it if the folder stays locked)"
  else pass processes "no process has its cwd in, or names, the folder"
  fi
  # A pass can carry a WARN: this user's processes Linux will not let it read
  # (non-dumpable). Named, never silently dropped (#873).
  case "$_hwhy" in *WARN*) printf 'WARN  %-9s %s\n' processes "$_hwhy" ;; esac
else
  _cmdh=$(printf '%s\n' "$_ho" | awk -F'\t' '$2!="cwd"')
  if [ -n "$BEFORE_ARCHIVE" ] && [ -z "$_cmdh" ]; then
    DEFERRED=$((DEFERRED+1))
    printf 'DEFER %-9s %s\n' processes "only cwd holders (the idle session's own shell, before its archive); remove-worktree.sh re-checks after the archive and excuses nothing:"
    printf '%s\n' "$_ho" | head -10 | while IFS= read -r l; do detail "$l"; done
  else
    fail processes "processes are using the folder — stop them (TaskStop leaves bash children on Windows):"
    printf '%s\n' "$_ho" | head -10 | while IFS= read -r l; do detail "$l"; done
    # A TEST RUN'S LEFTOVERS ARE NAMED AS SUCH (#938). A suite run that was stopped
    # or timed out leaves bash children behind on Windows, and a chip read this
    # FAIL as "wait for the run" when nobody needed its result. A holder whose
    # command line names a suite file is one of those. It is still a FAIL, and
    # this script still stops nothing: it only says what the holder is.
    # The command line only: the scan's own "[open: …]" and "[cwd …]" notes are
    # cut first, so an editor holding a test file open is not called a test run.
    # A suite path counts whether it is absolute or relative (a run started as
    # `bash .claude/hooks/tests/run.sh` from the folder is a cwd holder on Linux).
    _tp=$(printf '%s\n' "$_ho" | sed 's/ \[open: [^]]*\]//g; s/ \[cwd [^]]*\]//g' | grep -E '(^|[[:space:]"/\\])(\.claude[/\\]hooks[/\\]tests|scripts[/\\]tests)[/\\]|(^|[[:space:]"/\\])scripts[/\\]test(-sample-fork)?\.sh' | cut -f1 | head -20 | tr '\n' ' ')
    if [ -n "${_tp% }" ]; then
      detail "TEST RUN: pid(s) ${_tp% } are a test suite's processes (the command line names a file under .claude/hooks/tests/ or scripts/tests/, or scripts/test.sh)."
      detail "The archive does not wait on a test run. If nobody needs that run's result, stop those pids (Windows: taskkill //PID <pid> //T //F; elsewhere: kill <pid>), then re-run this check."
    fi
  fi
fi

# ── merge ─────────────────────────────────────────────────────────────────────
case "$MERGE_STATE" in
  NO_PR)
    if [ -n "$BASE_SET" ]; then
      if [ -z "$BASE_OK" ]; then fail merge "$BASE_MSG"
      else
        _bl=$(G rev-list HEAD --not "$BASE_OID" 2>/dev/null); _brc=$?; _bmine=$(printf '%s' "$_bl" | grep -c . || true)
        if [ $_brc -ne 0 ]; then fail merge "--base: git rev-list HEAD --not origin/$BASE_X failed (exit $_brc)"
        elif [ "$_bmine" -eq 0 ]; then pass merge "--no-pr --base: HEAD $HEAD_SHA is contained in origin/$BASE_X at $BASE_OID (no work of its own; this proves containment, not which parent dispatched the chip)"
        else fail merge "--base: HEAD has $_bmine commit(s) not in origin/$BASE_X: this session has work; name its PR"
        fi
      fi
    else
    _mine=; _mrc=1
    if [ -n "$DEFAULT_REF" ]; then _ml=$(G rev-list HEAD --not "$DEFAULT_REF" 2>/dev/null); _mrc=$?; _mine=$(printf '%s' "$_ml" | grep -c . || true); fi
    if [ -z "$DEFAULT_REF" ]; then fail merge "--no-pr, but origin's default branch cannot be resolved (no origin/HEAD; set it with: git remote set-head origin --auto)"
    elif [ $_mrc -ne 0 ]; then fail merge "--no-pr, but git rev-list against ${DEFAULT_REF#refs/remotes/} failed (exit $_mrc)"
    elif [ -z "$FETCH_OK" ]; then fail merge "--no-pr, but git fetch failed, so ${DEFAULT_REF#refs/remotes/} may be stale"
    elif [ "$_mine" -eq 0 ]; then pass merge "--no-pr: HEAD $HEAD_SHA is contained in ${DEFAULT_REF#refs/remotes/} (no work of its own)"
    else fail merge "--no-pr, but HEAD has $_mine commit(s) not in ${DEFAULT_REF#refs/remotes/}: this session has work; name its PR"
      base_hint
    fi
    fi ;;
  MERGED)
    if [ -z "$MERGE_SHA" ]; then fail merge "PR #$PR is MERGED but reports no merge commit"
    elif [ "$TREE_EQ" = 1 ]; then pass merge "PR #$PR MERGED at $MERGE_SHA; $LANDED_HOW"
    elif [ "$TREE_EQ" = 0 ]; then
      fail merge "PR #$PR MERGED at $MERGE_SHA, but HEAD's tree differs from the merge commit's and this branch's own change is not shown to be in it — work after the merge, or a merge that left some of it out:"
      [ -z "$LANDED_HOW" ] || detail "$LANDED_HOW"
      G diff --stat "$MERGE_SHA" HEAD | tail -5 | while IFS= read -r l; do detail "$l"; done
    else fail merge "PR #$PR MERGED at $MERGE_SHA, but that commit is not reachable here even after a fetch"
    fi ;;
  CLOSED)
    if [ -z "$RESIDUALS" ]; then fail merge "PR #$PR CLOSED unmerged: name its filed residuals with --residuals \"N ...\" (conductor-mesh §9.1)"
    else
      _bad= _okn=0
      for _r in $RESIDUALS; do
        _r=${_r#\#}
        case "$_r" in ''|*[!0-9]*) _bad="$_bad $_r(not a number)"; continue ;; esac
        if (cd "$WT_MAIN" && gh api "repos/{owner}/{repo}/issues/$_r" --jq .number >/dev/null 2>&1); then _okn=$((_okn+1)); else _bad="$_bad #$_r"; fi
      done
      # At least one VALIDATED residual: a value of only spaces runs the loop zero
      # times and must not read as "all residuals exist" (codex r2).
      [ "$_okn" -gt 0 ] || _bad="${_bad:- (no residual number given)}"
      if [ -z "$_bad" ]; then pass merge "PR #$PR CLOSED unmerged; residuals exist on GitHub: $RESIDUALS"
      else fail merge "PR #$PR CLOSED unmerged; residuals not found:$_bad"
      fi
    fi ;;
  OPEN) fail merge "PR #$PR is still OPEN" ;;
  ERROR) fail merge "$MERGE_MSG" ;;
  *) fail merge "PR #$PR is in state '$MERGE_STATE'" ;;
esac

# ── the PR slot (LCX 2.0q, #699): an archived chip must not strand the line ───
# A branch (or head commit) that holds the slot or waits in line would block or
# waste everyone's turn once its session is gone. A ledger read error FAILs.
SLOT_LIB="$HERE/../.claude/hooks/lib-pr-slot.sh"
if [ ! -r "$SLOT_LIB" ]; then
  if _cs=$(git -C "$WT_MAIN" rev-parse -q --verify "${DEFAULT_REF:-refs/remotes/origin/main}^{commit}" 2>/dev/null) && { MSYS2_ARG_CONV_EXCL="$_cs:" git -C "$WT_MAIN" cat-file -e "$_cs:.claude/pr-slot.conf" 2>/dev/null || MSYS2_ARG_CONV_EXCL="$_cs:" git -C "$WT_MAIN" cat-file -e "$_cs:.claude/merge-mode.conf" 2>/dev/null; }; then   # #908: MSYS2_ARG_CONV_EXCL keeps <rev>:<path> verbatim on Git Bash
    fail slot "the project has a merge-mode conf but $SLOT_LIB is missing, so the line cannot be checked"
  else pass slot "no PR slot here (no lib, no conf)"; fi
elif ! lib_parses "$SLOT_LIB"; then
  fail slot "$SLOT_LIB does not parse ($LIB_ERR), so the merge mode and the line cannot be checked. Restore it from the last vend"
# shellcheck source=../.claude/hooks/lib-pr-slot.sh
elif ! { . "$SLOT_LIB"; declare -F prslot_conf >/dev/null 2>&1; }; then
  fail slot "$SLOT_LIB parsed but did not load (it defines no prslot_conf), so the merge mode and the line cannot be checked. Restore it from the last vend"
else
  prslot_conf "$WT_MAIN"
  case $PRSLOT_MODE in
    solo|missing|off|queue) pass slot "no PR slot here (merge mode $PRSLOT_MERGE_MODE${PRSLOT_CONF_FILE:+, $PRSLOT_CONF_FILE})" ;;
    bad) fail slot "$PRSLOT_CONF_FILE on $PRSLOT_CONF_REF: $PRSLOT_CONF_ERR" ;;
    shared)
      read -r _sh _so _sr <<EOF
$(prslot_slug "$(git -C "$WT_MAIN" config --get remote.origin.url 2>/dev/null)")
EOF
      if [ -z "${_sr:-}" ] || ! _nd=$(prslot_fetch "$_sh" "$_so" "$_sr" "$PRSLOT_ISSUE" 20) \
         || ! _st=$(printf '%s' "$_nd" | sed '/^$/d' | prslot_replay 2>/dev/null) || [ -z "$_st" ]; then
        fail slot "could not read the PR slot ledger (issue #$PRSLOT_ISSUE); the line cannot be checked"
      else
        _why=$(printf '%s' "$_st" | jq -r --arg b "${WT_BRANCH:-}" --arg h "$HEAD_SHA" '
          if .holder != null and .holder.kind == "branch" and ((.holder.key == $b and $b != "") or .holder.head == $h)
            then "holds the slot (\(.holder.key)): release first (bash scripts/pr-slot.sh release …)"
          elif any(.line[]; (.branch == $b and $b != "") or .head == $h)
            then "is in the line (\([.line[] | select((.branch == $b and $b != "") or .head == $h) | "\(.branch) at position \(.position)"] | join(", "))): bash scripts/pr-slot.sh leave first"
          else "" end')
        if [ -n "$_why" ]; then fail slot "this worktree's branch $_why"
        else pass slot "not holding the PR slot and not in its line (issue #$PRSLOT_ISSUE)"; fi
      fi ;;
  esac
fi

echo
if [ "$FAILS" -eq 0 ] && [ "$DEFERRED" -gt 0 ]; then
  echo "RESULT: CLEAN BEFORE ARCHIVE — $PASSES checks pass, $DEFERRED deferred to remove-worktree.sh after the archive, for $WT_ABS"
  exit 0
fi
if [ "$FAILS" -eq 0 ]; then
  echo "RESULT: CLEAN — $PASSES/$PASSES checks pass for $WT_ABS"
  exit 0
fi
echo "RESULT: NOT CLEAN — $FAILS check(s) failed; do not archive or remove $WT_ABS"
exit 1
