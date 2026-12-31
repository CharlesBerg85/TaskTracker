#!/usr/bin/env bash
# per-pr-reviewer.sh — say WHICH reviewer this PR requires, in one machine-
# readable line, so nobody has to assemble it from two commands and a paragraph.
#
# WHY THIS EXISTS (#321). The two resolvers already carry every input the
# decision needs and emit none of it:
#
#   integration-mode.sh  →  mode=parent-branch … deep-review=parent-close
#   launch-state.sh      →  state=live … model=2
#
# Neither says "run /review-adversarial on PR 986". So the last mile has always
# been an agent reading two outputs plus a paragraph of CLAUDE.md prose and
# composing the answer itself. EVERY reviewer deviation in the 2026-09-10
# decision audit happened in that composition step — and in both directions on
# the same day:
#
#   PR #986  ticketless, merged to main   required adversarial   ran codex x5
#   PR #988  docs only, rigor light       required nothing       ran adversarial
#
# The agent derived both routes correctly and obeyed neither. It had also
# already written into #986's own PR body that the ticket was ticketless — the
# deciding fact — and still chose from the mode marker. Its own words:
# "A precondition you are never prompted to check is one you can satisfy and
# still fail." This file is that prompt, moved into a command.
#
# THE RULE IS SPREAD ACROSS THREE PLACES, EACH READABLE ALONE:
#   CLAUDE.md condition 2   states the reviewer as a property of the MODE
#   DECISIONS.md §two-shapes states it as a property of the WORK
#   route-table.tsv          the codex column, a third encoding
# Condition 2 is a faithful summary of the shape rule in every respect except
# that it drops the shape test. It is not wrong about anything it says; it is
# SILENT about the ticketless case, and silence in a summary reads as "not
# applicable" rather than "go look".
#
# WHAT IS OBSERVABLE, AND WHY THE BASE REF IS THE RIGHT TEST. The written rule
# turns on "does the ticket have sub-items", which lives on a project board this
# script cannot read. But the rule's own SAFETY ARGUMENT does not turn on that —
# it turns on whether a parent branch gates the merge:
#
#   "It is only safe because the parent branch is a real gate: under
#    parent-branch no sub-item reaches main until the parent-close adversarial
#    clears it … If the parent branch is skipped and sub-items merge straight to
#    main, that safety argument is gone and the mode is wrong for the work."
#
# So: a PR whose base is the default branch reaches main with nothing deeper
# behind it, whatever a board says. That is derivable, and it is the property
# the reduction actually depends on.
#
# Usage:
#   per-pr-reviewer.sh --pr <N> [--root DIR] [--default-branch NAME]
# Output (stdout):
#   per-pr-reviewer=<none|review-adversarial|codex-review>
#   reason=<slug>
#   mode=<...> state=<...> base=<...> [rigor=none]
#   note=<slug>            (only when the mode and this PR's shape disagree)
#
# `none` (#324) means NO per-PR reviewer is owed — the diff derives rigor `none`
# (docs-only or UI-only), and the adversarial review runs iff rigor is `full`.
# It is a THIRD answer, not a failure: exit is still 0. A consumer that treats
# any non-`review-adversarial` value as "the cheap reviewer" will mis-read it;
# admin-merge-gate.sh only ever tests for equality with `review-adversarial`,
# and the merge-side consequence of `none` is handled by its own §4a-ter
# derivation rather than by trusting this string.
# Exit:
#   0  resolved
#   2  usage — including NO --pr. There is deliberately no PR-less answer: a
#      default here is the exact failure this file closes.
#   3  cannot see — no marker, or gh cannot answer. NOT a pass: a check that
#      cannot run has not run. admin-merge-gate skips the class check on exit 3
#      only when no posture is declared; with one declared, exit 3 is gh failing
#      and it refuses a lone CODEX-VERDICT (LCX 1.8a; it used to skip both).
#   4  malformed marker — inherited from the underlying resolver, never guessed.
set -u
# #909: no git read in this process honours a replacement ref (refs/replace/,
# `git replace --graft`), a grafts file, or an inherited GIT_REPLACE_REF_BASE or
# GIT_GRAFT_FILE. Each rewrites the LOCAL object graph, so a substituted tree or a
# rewired parent could change what this script decides about a commit (the guard
# admin-merge-gate.sh 1.32 carries, #868). Exported, so every child git inherits it.
unset GIT_REPLACE_REF_BASE
export GIT_NO_REPLACE_OBJECTS=1 GIT_GRAFT_FILE=/nonexistent/lettuce-no-grafts

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="."
PR=""
DEFAULT_BRANCH=""

while [ $# -gt 0 ]; do
  case "$1" in
    --pr) [ $# -ge 2 ] || { echo "per-pr-reviewer.sh: --pr needs a value" >&2; exit 2; }
          PR="$2"; shift 2 ;;
    --root) [ $# -ge 2 ] || { echo "per-pr-reviewer.sh: --root needs a value" >&2; exit 2; }
            ROOT="$2"; shift 2 ;;
    --default-branch) [ $# -ge 2 ] || { echo "per-pr-reviewer.sh: --default-branch needs a value" >&2; exit 2; }
            DEFAULT_BRANCH="$2"; shift 2 ;;
    -h|--help) sed -n '2,70p' "$0"; exit 0 ;;
    *) echo "per-pr-reviewer.sh: unknown argument '$1'" >&2; exit 2 ;;
  esac
done

# NO --pr IS NOT A QUESTION THIS FILE CAN ANSWER. The reviewer depends on the
# PR's base ref; without a PR there is no base, and the only thing left to do
# would be to guess from the mode alone — which is precisely the composition
# step that produced both deviations. So it refuses, and says what it needs.
if [ -z "$PR" ]; then
  echo "per-pr-reviewer.sh: --pr <N> is required." >&2
  echo "  The reviewer is a property of THIS PR (its base ref), not of the repo." >&2
  echo "  Resolving it from the mode marker alone is the #321 defect." >&2
  exit 2
fi

case "$PR" in
  ''|*[!0-9]*) echo "per-pr-reviewer.sh: --pr must be a number, got '$PR'" >&2; exit 2 ;;
esac

# ── the two declared markers, via their own resolvers (never reimplemented) ───
MODE_OUT=$(bash "$HERE/integration-mode.sh" --root "$ROOT" 2>&1); MODE_RC=$?
if [ "$MODE_RC" -ne 0 ]; then
  echo "per-pr-reviewer: integration-mode.sh exited $MODE_RC — the reviewer cannot be" >&2
  echo "  resolved without it, and this script does not supply a default." >&2
  printf '%s\n' "$MODE_OUT" >&2
  exit "$MODE_RC"
fi
# PORTABILITY (LCX 1.9q, #414): these four fields were read with
# `sed -n 's/.*\bmode=\(…\).*/\1/p'`. `\b` is a GNU extension; BSD sed (macOS)
# matches nothing, so MODE came back empty, this script exited 4, and the merge
# gate refused every CODEX-VERDICT-only merge from a Mac — while Linux CI stayed
# green. Same class as admin-merge-gate.sh's PORTABILITY note (2026-08-03).
#
# _field KEY VALUE_ERE prints the value of the ONE whitespace-delimited token
# `KEY=VALUE`, and nothing otherwise. Plain POSIX awk, the tool the resolvers
# themselves use to build these fields. It is STRICTER than the old form, on
# purpose (OBS-295: a parser that RESOLVES a wrong answer is the defect class):
#   - the key must be the WHOLE token prefix: `xmode=`, `deep-review=` and a
#     `mode=` inside another field's value never match (the old `\b` let `-` and
#     any other non-word byte stand in for a token start);
#   - the value must match VALUE_ERE in full (`model=12x` is not model 12);
#   - a key that occurs more than once is ambiguous and yields nothing — the old
#     greedy `.*` silently took the LAST one. launch-state.sh does not refuse an
#     `=` in its `by=` field, so a duplicate is reachable there.
# Nothing printed means an empty variable, which every caller below already
# refuses (exit 4 / 5). It is never defaulted.
_field() {
  awk -v k="$1=" -v re="^($2)\$" '
    { for (i = 1; i <= NF; i++) if (index($i, k) == 1) { n++; v = substr($i, length(k) + 1) } }
    END { if (n == 1 && v ~ re) print v }'
}
MODE=$(printf '%s\n' "$MODE_OUT" | _field mode '[a-z-]+')
MODE_SRC=$(printf '%s\n' "$MODE_OUT" | _field source '[a-z-]+')

# A DEFAULTED MODE IS NOT A CHOSEN ONE, AND THE RESOLVER SAYS SO ITSELF. With no
# marker, integration-mode.sh prints `mode=direct source=default` and exits 0,
# with stderr reading "That is the SAFE reading … but it is a default, not a
# decision." Trusting the exit code alone reads a non-decision as a decision —
# that is issue #258, and this script walked straight into it on its first run
# against a real fork.
#
# It is NOT refused, because `direct` genuinely is the safe reading: it yields
# the fuller reviewer, so the cost of the default is over-review, never
# under-review. But #322 will consume this output to REFUSE merges, and a gate
# enforcing a reviewer nobody chose is exactly #258's complaint. So it is
# carried forward as a note rather than swallowed.
MODE_NOTE=""
[ "$MODE_SRC" = "declared" ] || MODE_NOTE="integration-mode-was-defaulted-not-declared"

STATE=""; MODEL=""
# launch-state is consulted ONLY under `direct` — canon: "selects model 1/2 only
# under direct". Requiring it under parent-branch would invent a precondition.
if [ "$MODE" = "direct" ]; then
  LS_OUT=$(bash "$HERE/launch-state.sh" --root "$ROOT" 2>&1); LS_RC=$?
  if [ "$LS_RC" -ne 0 ]; then
    echo "per-pr-reviewer: mode is 'direct', so launch-state decides the model —" >&2
    echo "  and launch-state.sh exited $LS_RC. STOP and ask the human." >&2
    printf '%s\n' "$LS_OUT" >&2
    exit "$LS_RC"
  fi
  STATE=$(printf '%s\n' "$LS_OUT" | _field state '[a-z-]+')
  MODEL=$(printf '%s\n' "$LS_OUT" | _field model '[0-9]+')
fi

# ── the PR's base ref ────────────────────────────────────────────────────────
# RESOLVED IS NOT WORKING (#279). `command -v gh` succeeds for a gh that is
# installed but unauthenticated, and that gh answers nothing. So this RUNS it
# and reads the result, rather than asking whether the name is on PATH.
if ! command -v gh >/dev/null 2>&1; then
  echo "per-pr-reviewer: gh is not installed, so PR $PR's base ref cannot be read." >&2
  echo "  The reviewer is undetermined. This is exit 3 (cannot see), NOT a pass." >&2
  exit 3
fi

BASE=$(gh pr view "$PR" --json baseRefName -q .baseRefName 2>/dev/null || true)
if [ -z "$BASE" ]; then
  echo "per-pr-reviewer: gh could not report a base ref for PR $PR." >&2
  echo "  Most often: not authenticated ('gh auth status'), wrong repo, or no such PR." >&2
  echo "  A gh that is PRESENT but cannot answer is the #237 shape — refusing rather" >&2
  echo "  than treating silence as 'no parent branch'." >&2
  exit 3
fi

if [ -z "$DEFAULT_BRANCH" ]; then
  DEFAULT_BRANCH=$(gh repo view --json defaultBranchRef -q .defaultBranchRef.name 2>/dev/null || true)
fi
if [ -z "$DEFAULT_BRANCH" ]; then
  echo "per-pr-reviewer: could not determine the repository's default branch." >&2
  echo "  Without it, 'merges straight to main' is not a question that can be asked." >&2
  echo "  Pass --default-branch NAME, or fix gh access. Exit 3 (cannot see)." >&2
  exit 3
fi

# ── 0. THE RIGOR GATE, WHICH RUNS BEFORE THE MODE QUESTION (#324) ────────────
#
# THIS FILE ANSWERED HALF A QUESTION. It resolves WHO reviews — adversarial or
# codex — from the mode, the launch state and the base ref. It never asked AT
# WHAT RIGOR the review fires, and #324 decides that the adversarial review runs
# IF AND ONLY IF the diff derives rigor `full`. A session that consulted this
# script got a confident "review-adversarial" on a docs PR and read it as a
# mandate, because the answer was true about the reviewer and silent about
# whether any reviewer was owed at all.
#
# So: derive the rigor FIRST. At `none`, no per-PR reviewer is owed on any mode
# or launch state — the implementing agent's own route-hat self-review is the
# whole obligation. The mode/state branch below is not even reached, because the
# question it answers ("which of the two reviewers") does not arise.
#
# FAIL-CLOSED, for the same reason as admin-merge-gate's §4a-ter. This narrows an
# obligation, so every way of NOT knowing must leave the obligation in place:
# router unreadable, gh unable to produce a file list, router exit non-zero (with
# OR without a payload), jq absent, output unparseable, or `unresolved:true` all
# fall through to the normal mode-based resolution. Only an affirmative
# `rigor:none` at exit 0 short-circuits.
#
# BOTH SIDES OF EVERY RENAME (1.4, #806 part 3). The file list was
# `gh pr diff --name-only`, which names only a rename's NEW path, so moving
# supabase/migrations/x.sql to docs/x.sql read here as a docs change and this
# script answered "none". The merge gate fixed its own list in #479; this is the
# same function, copied BYTE FOR BYTE from admin-merge-gate.sh (the reviewer
# suite asserts the two are identical, so they cannot drift). It must run in the
# repository's directory: `{owner}/{repo}` is filled from the current checkout.
pr_changed_paths() {
  local pr="$1" want out n
  case $pr in ''|*[!0-9]*) return 1 ;; esac
  want=$(gh api "repos/{owner}/{repo}/pulls/$pr" --jq '.changed_files' 2>/dev/null) || return 1
  case $want in ''|*[!0-9]*|0) return 1 ;; esac
  out=$(gh api --paginate "repos/{owner}/{repo}/pulls/$pr/files?per_page=100" --jq \
    '.[] | [.filename, (.previous_filename // "")]
         | if any(.[]; explode | any(. < 32 or . == 127 or . == 92)) then error("unsafe path") else @tsv end' \
    2>/dev/null) || return 1
  n=$(printf '%s' "$out" | awk 'END { print NR }')
  [ "$n" = "$want" ] || return 1
  printf '%s\n' "$out" | awk -F'\t' '{ for (i = 1; i <= NF; i++) if ($i != "") print $i }'
}
RIGOR=""
RG_FILES=""
if [ -r "$HERE/route-from-diff.sh" ] && command -v gh >/dev/null 2>&1; then
  RG_FILES=$(pr_changed_paths "$PR") || RG_FILES=""
  if [ -n "$RG_FILES" ]; then
    if RG_JSON=$(printf '%s\n' "$RG_FILES" | bash "$HERE/route-from-diff.sh" --stdin 2>/dev/null); then
      if command -v jq >/dev/null 2>&1; then
        RG_UNRES=$(printf '%s' "$RG_JSON" | jq -r '.unresolved // false' 2>/dev/null || echo "true")
        [ "$RG_UNRES" = "true" ] || RIGOR=$(printf '%s' "$RG_JSON" | jq -r '.requires.rigor // empty' 2>/dev/null || echo "")
      fi
    fi
  fi
fi

# >>> VEND-CLASS-TRUSTED-BEGIN (byte-identical in admin-merge-gate.sh, per-pr-reviewer.sh, route-from-diff.sh and closeout-inputs.sh; vend-class.test.sh pins it)
# THE VEND CLASSIFIER NEVER COMES FROM A TREE THE PR CONTROLS (Vend 8.0 hotfix,
# Referrals codex cxr-e55f1911f24dc9137e19, Critical). Each caller used to source
# lib-vend-class.sh from ITS OWN directory, and that directory can be the PR's
# tree (a session root on the PR branch, a copy of the gate run from a checkout of
# it). A PR could then define vend_class() to return 0, and the class waives the
# review that would have read that very change. So the classifier is canon's
# lib-vend-class.sh at the canon clone's refs/remotes/origin/main: the SAME commit
# the class already demands as its anchor (vend_class refuses a record whose
# canon-sha is not that tip), held in a clone the project's PRs cannot write.
# The base ref's blob was the other candidate and is weaker: a project owns its
# base, can declare a deviation over the lib, and on a FIRST vend has none at all.
# The lib runs in a child bash (--noprofile --norc, BASH_ENV and ENV cleared), so
# no function the caller merely defined can stand in for one it calls, and its
# globals never reach the caller. (An EXPORTED function still reaches the child.
# That is the stated residual: whoever controls the caller's directory controls
# the caller itself, so the trust root is the directory the hooks run from, the
# session root on merged main, which the self-tamper trip-wire guards.) Only an affirmative answer counts: the child's
# status line must read exactly 0, anchored at the very commit the lib was read
# from, with a count in canonical form ([1-9][0-9]*: never 0, 00, 01, 0x1, +1 or
# blank, #855).
# Anything else (no clone, no lib at origin/main, an unreadable blob, a lib that
# does not load, a malformed answer) is NOT a vend, and VEND_WHY says which.
#
# THE CLONE ITSELF IS AUTHENTICATED AND FRESH (#849, LMZ codex cxr-f0b563bc50f1ca4a77ae).
# Both the classifier and the anchor come from the clone, so a clone that is not
# canon (a fork, a project's own clone) or is BEHIND canon (an anchor canon has
# since moved past still reads as "the tip") would decide the class. The lib
# cannot check this for itself: it is read FROM the clone. So before the lib is
# read, canon_clone_ok demands:
#   - the clone's origin is canon on github.com, as git will actually fetch it
#     (`git remote get-url`, after any insteadOf rewrite): https, ssh:// or scp
#     form of Lettuce-Labs/lettuce-codex, credentials and a .git suffix aside;
#   - its origin/main is FRESH: canon_clone_ok fetches main from that origin
#     (bounded), and then, fetched or not, FETCH_HEAD must be younger than
#     CANON_FRESH_SECS (10 minutes) and record "branch 'main' of" that same canon
#     URL at the very commit origin/main resolves to (the #671 rule drain_queue
#     uses: a recent fetch of some other branch, or repository, proves nothing).
# Offline, a clone fetched in the last 10 minutes still classifies; one older is
# NOT a vend, and the review stays owed (fail closed). CANON_TIP is the commit.
#   canon_clone_ok <clone> -> 0 (CANON_TIP) | 1 (CANON_WHY)
# The two policy values, one name each. Assigned here unconditionally, so an
# inherited environment variable of the same name changes nothing.
#   CANON_ORIGIN       canon's <owner>/<repo> on github.com, matched EXACTLY (case
#                      included) in each URL form git writes;
#   CANON_FRESH_SECS   the oldest FETCH_HEAD that still proves origin/main current,
#                      in seconds: an age of CANON_FRESH_SECS or more is stale. A
#                      FETCH_HEAD dated more than 60 s in the FUTURE proves nothing.
CANON_ORIGIN=Lettuce-Labs/lettuce-codex
CANON_FRESH_SECS=600
# canon__url <url>: 0 only for canon on github.com. ANCHORED, NEVER STRIPPED (codex
# cxr-1ab17d0f1c2c2c7d8418, Critical): the first cut deleted everything up to the
# first '@' ANYWHERE, so https://attacker.example/@github.com/<canon> read as canon
# while git fetched it from attacker.example. Now user-info is matched only where a
# URL can hold it, straight after the scheme (or at the start of the scp form), from
# a SAFE character set only ([A-Za-z0-9._-]: no '/', '@', ':', '\', space, and no
# '%': git percent-DECODES user-info before it splits off the host, so
# ssh://attacker.example%2F@github.com/<canon> connects to attacker.example, codex
# fix-only cxr-913e31051412483ff1b1, Critical; vend-class.test.sh K8b asks git itself).
# The host must then be github.com exactly (no port), and what follows must be
# CANON_ORIGIN exactly. The two forms are parsed the way git parses them:
#   URL  scheme://[user[:password]@]host/path   user-info ends at the first '/'
#   scp  [user@]host:path                       git splits at the FIRST ':', so a
#        user part holding ':' names another host (attacker.example:x@github.com:…,
#        codex fix-only cxr-1df7df186c4f7e96d593, Critical): no password here.
canon__url() {
  local u="$1" ch='[A-Za-z0-9._-]' re
  u=${u%/}; u=${u%.git}
  re="^(https|ssh)://(${ch}+(:${ch}*)?@)?github\.com/(.+)$"
  if [[ $u =~ $re ]]; then [ "${BASH_REMATCH[4]}" = "$CANON_ORIGIN" ]; return; fi
  re="^(${ch}+@)?github\.com:(.+)$"
  if [[ $u =~ $re ]]; then [ "${BASH_REMATCH[2]}" = "$CANON_ORIGIN" ]; return; fi
  return 1
}
# canon__age <file> -> its age in whole seconds (GNU stat, else BSD stat), or nothing
canon__age() {
  local m n
  m=$(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null) || return 1
  n=$(date +%s 2>/dev/null) || return 1
  case $m$n in ''|*[!0-9]*) return 1 ;; esac
  printf '%s' "$((n - m))"
}
canon_clone_ok() {
  local _c="${1:-}" _u _t _fh _l _s _r _a _ok='' _p="branch 'main' of "
  CANON_TIP=''; CANON_WHY=''
  [ -n "$_c" ] || { CANON_WHY="no canon clone is set (CODEX_LOCAL_CLONE)"; return 1; }
  git -C "$_c" rev-parse -q --git-dir >/dev/null 2>&1 || { CANON_WHY="the canon clone at $_c is not a git repository"; return 1; }
  _u=$(git -C "$_c" remote get-url origin 2>/dev/null | tr -d '\r')
  canon__url "$_u" || { CANON_WHY="the canon clone's origin is not $CANON_ORIGIN on github.com, so it cannot vouch for canon"; return 1; }
  _t=''; command -v timeout >/dev/null 2>&1 && _t='timeout 30'
  GIT_TERMINAL_PROMPT=0 $_t git -C "$_c" fetch -q --no-tags origin '+refs/heads/main:refs/remotes/origin/main' >/dev/null 2>&1 || :
  CANON_TIP=$(git -C "$_c" rev-parse -q --verify 'refs/remotes/origin/main^{commit}' 2>/dev/null | tr -d '\r')
  printf '%s' "$CANON_TIP" | grep -Eq '^([0-9a-f]{40}|[0-9a-f]{64})$' \
    || { CANON_TIP=''; CANON_WHY="the canon clone has no origin/main (git -C <clone> fetch origin)"; return 1; }
  _fh=$(git -C "$_c" rev-parse --path-format=absolute --git-path FETCH_HEAD 2>/dev/null | tr -d '\r')
  _a=''; [ -n "$_fh" ] && [ -f "$_fh" ] && _a=$(canon__age "$_fh")
  if [ -z "$_a" ] || [ "$_a" -ge "$CANON_FRESH_SECS" ] || [ "$_a" -lt -60 ]; then
    CANON_TIP=''; CANON_WHY="the canon clone's origin/main was not fetched in the last $CANON_FRESH_SECS seconds and could not be fetched now, so it may be behind canon (git -C <clone> fetch origin)"; return 1
  fi
  while IFS= read -r _l || [ -n "$_l" ]; do
    _l=${_l%$'\r'}; _s=${_l%%$'\t'*}; _r=${_l#*$'\t'}; _r=${_r#*$'\t'}
    [ "$_s" = "$CANON_TIP" ] || continue
    case $_r in "$_p"*) canon__url "${_r#"$_p"}" && { _ok=1; break; } ;; esac
  done < "$_fh"
  [ -n "$_ok" ] || { CANON_WHY="the canon clone's last fetch (FETCH_HEAD) did not fetch canon's main at ${CANON_TIP:0:12}, so its origin/main is not proven current (git -C <clone> fetch origin)"; CANON_TIP=''; return 1; }
  return 0
}
#   vend_class_trusted <project> <base> <head> <canon-clone> [<paths-file>]
vend_class_trusted() {
  VEND_WHY=''; VEND_CANON_SHA=''; VEND_N=0
  [ -n "${4:-}" ] || { VEND_WHY="no canon clone is set (CODEX_LOCAL_CLONE), so no trusted classifier exists and nothing anchors the blobs"; return 1; }
  canon_clone_ok "$4" || { VEND_WHY="$CANON_WHY: not class vend"; return 1; }
  vend_class_trusted_at "$CANON_TIP" "$@"
}
# vend_class_trusted_at <tip> <project> <base> <head> <canon-view> [<paths-file>]:
# the loader, at a tip the CALLER has already authenticated (canon_clone_ok).
# vend_class_trusted is the only entry for a live clone; close-out's vend_fact
# calls this directly, on its as-of-merge view of a clone it authenticated first.
vend_class_trusted_at() {
  local _m _c="${5:-}" _e _o _d _b _out _rc _sha _n
  VEND_WHY=''; VEND_CANON_SHA=''; VEND_N=0
  [ -n "$_c" ] || { VEND_WHY="no canon clone is set (CODEX_LOCAL_CLONE), so no trusted classifier exists and nothing anchors the blobs"; return 1; }
  # ONE COMMIT, read once (final codex, ref-race): the lib is loaded from this
  # commit, and the class must be anchored at this same commit. A fetch landing
  # between the two reads would otherwise pair one commit's classifier with
  # another's anchor; now it is refused.
  _m=$(git -C "$_c" rev-parse -q --verify 'refs/remotes/origin/main^{commit}' 2>/dev/null | tr -d '\r')
  printf '%s' "$_m" | grep -Eq '^([0-9a-f]{40}|[0-9a-f]{64})$' \
    || { VEND_WHY="the canon clone has no origin/main, so no trusted classifier exists (git -C <clone> fetch origin)"; return 1; }
  [ "$_m" = "$1" ] || { VEND_WHY="the canon clone's origin/main moved after it was authenticated (${1:0:12} -> ${_m:0:12}): retry"; return 1; }
  shift
  _e=$(git -C "$_c" ls-tree --full-tree "$_m" -- .claude/hooks/lib-vend-class.sh 2>/dev/null | tr -d '\r')
  case $_e in
    '100644 blob '*|'100755 blob '*) ;;
    *) VEND_WHY="the canon clone's origin/main holds no .claude/hooks/lib-vend-class.sh, so no trusted classifier exists (git -C <clone> fetch origin)"; return 1 ;;
  esac
  _o=${_e#* blob }; _o=${_o%%$'\t'*}
  case $_o in ''|*[!0-9a-f]*) VEND_WHY="the canon clone listed an unreadable blob id for lib-vend-class.sh"; return 1 ;; esac
  [ "${#_o}" = 40 ] || [ "${#_o}" = 64 ] || { VEND_WHY="the canon clone listed an unreadable blob id for lib-vend-class.sh"; return 1; }
  _d=$(mktemp -d 2>/dev/null) && [ -d "$_d" ] || { VEND_WHY="mktemp failed, so the trusted classifier could not be staged"; return 1; }
  if ! git -C "$_c" cat-file blob "$_o" > "$_d/lib-vend-class.sh" 2>/dev/null || [ ! -s "$_d/lib-vend-class.sh" ]; then
    rm -rf "$_d"; VEND_WHY="canon's lib-vend-class.sh (blob $_o) could not be read from the canon clone"; return 1
  fi
  _b=${BASH:-}; [ -n "$_b" ] && [ -x "$_b" ] || _b=bash
  _out=$(BASH_ENV='' ENV='' "$_b" --noprofile --norc -c '
    if ! . "$1" 2>/dev/null || [ "${VEND_CLASS_LIB_LOADED:-}" != 1 ] || ! declare -F vend_class >/dev/null 2>&1; then
      printf "x\n\n0\ncanon'"'"'s lib-vend-class.sh did not load\nEND"; exit 0
    fi
    shift; vend_class "$@"; r=$?
    printf "%s\n%s\n%s\n%s\nEND" "$r" "${VEND_CANON_SHA:-}" "${VEND_N:-0}" "${VEND_WHY:-}"' \
    vend-class-trusted "$_d/lib-vend-class.sh" "$1" "$2" "$3" "$_c" ${5:+"$5"} 2>/dev/null)
  rm -rf "$_d"
  # The answer ends in an END line: $(…) strips trailing newlines, so without it an
  # empty VEND_WHY would cost the answer its last separator.
  case $_out in *$'\n'*$'\n'*$'\n'*$'\nEND') _out=${_out%$'\nEND'} ;; *) VEND_WHY="the trusted classifier gave no readable answer"; return 1 ;; esac
  _rc=${_out%%$'\n'*}; _out=${_out#*$'\n'}
  _sha=${_out%%$'\n'*}; _out=${_out#*$'\n'}
  _n=${_out%%$'\n'*}; VEND_WHY=$(printf '%s' "${_out#*$'\n'}" | tr -d '\000-\037\177')
  if [ "$_rc" = 0 ] && [ "$_sha" = "$_m" ] && case $_n in ''|*[!0-9]*|0*) false ;; *) true ;; esac; then
    VEND_CANON_SHA=$_sha; VEND_N=$_n; VEND_WHY=''; return 0
  fi
  if [ "$_rc" = 0 ] && [ "$_sha" != "$_m" ]; then
    VEND_WHY="the classifier was loaded from canon $_m but anchored the class at ${_sha:-nothing}: the canon clone moved during the check (retry)"
  fi
  [ -n "$VEND_WHY" ] || VEND_WHY="the trusted classifier did not affirm the class"
  return 1
}
# <<< VEND-CLASS-TRUSTED-END

# ── 0b. THE VEND CLASS (1.4, #806 part 3) ──────────────────────────────────
# A PR whose every changed file is canon's blob at a canon-main commit
# (scripts/vend.sh's PR) owes no reviewer: lib-vend-class.sh decides it on blob
# ids against the canon clone ($CODEX_LOCAL_CLONE), anchored at the head's
# .claude/vend-record.tsv. The same fail-closed rule as above: only an
# affirmative class answers `none`; anything it cannot decide leaves the normal
# resolution in place. The merge gate decides the class again for itself.
# The classifier is canon's, from the canon clone (vend_class_trusted above),
# never $HERE/lib-vend-class.sh: $HERE can be the PR's own tree (Vend 8.0 hotfix).
if [ "$RIGOR" != "none" ] && [ -n "$RG_FILES" ] && [ -n "${CODEX_LOCAL_CLONE:-}" ]; then
  VC_REFS=$(gh pr view "$PR" --json baseRefOid,headRefOid -q '.baseRefOid + " " + .headRefOid' 2>/dev/null | tr -d '\r') || VC_REFS=""
  set -- $VC_REFS
  if [ $# -eq 2 ]; then
    # The head must be local already (no fetch for an ordinary PR); the base is
    # fetched only for a head that carries a vend record.
    if [ -n "$(git -C "$ROOT" ls-tree --name-only "$2" -- .claude/vend-record.tsv 2>/dev/null)" ]; then
      git -C "$ROOT" cat-file -e "$1^{commit}" 2>/dev/null || git -C "$ROOT" fetch --quiet origin "$1" 2>/dev/null
    fi
    if VC_MB=$(git -C "$ROOT" merge-base "$1" "$2" 2>/dev/null) && VC_LF=$(mktemp 2>/dev/null); then
      printf '%s\n' "$RG_FILES" > "$VC_LF"
      if vend_class_trusted "$ROOT" "$VC_MB" "$2" "$CODEX_LOCAL_CLONE" "$VC_LF"; then
        rm -f "$VC_LF"
        echo "per-pr-reviewer=none"
        echo "reason=class-vend-canon-blobs-at-$(printf '%s' "$VEND_CANON_SHA" | cut -c1-12)-no-per-pr-reviewer-owed"
        echo "mode=${MODE:-unknown} mode-source=${MODE_SRC:-unknown} state=${STATE:-n/a} base=$BASE default-branch=$DEFAULT_BRANCH rigor=none class=vend"
        echo "note=every-changed-file-is-canon's-blob-reviewed-in-canon-806"
        [ -n "$MODE_NOTE" ] && echo "note=$MODE_NOTE"
        exit 0
      fi
      rm -f "$VC_LF"
    fi
  fi
fi

if [ "$RIGOR" = "none" ]; then
  echo "per-pr-reviewer=none"
  echo "reason=derived-rigor-none-no-per-pr-reviewer-owed"
  echo "mode=${MODE:-unknown} mode-source=${MODE_SRC:-unknown} state=${STATE:-n/a} base=$BASE default-branch=$DEFAULT_BRANCH rigor=none"
  echo "note=self-review-with-the-route-hat-is-the-whole-obligation-per-324"
  [ -n "$MODE_NOTE" ] && echo "note=$MODE_NOTE"
  exit 0
fi

# ── the decision ─────────────────────────────────────────────────────────────
REVIEWER=""; REASON=""; NOTE=""; DEP_NOTE=""
if [ "$MODE" = "parent-branch" ]; then
  if [ "$BASE" = "$DEFAULT_BRANCH" ]; then
    # The reduction's precondition is absent: nothing gates this merge behind a
    # parent-close adversarial, so the per-PR reviewer is the full one.
    REVIEWER="review-adversarial"
    REASON="merges-directly-to-$DEFAULT_BRANCH-no-parent-gate"
    # SURFACED, NOT BLOCKED — and this is a deliberate departure from #321's
    # own acceptance criterion 3, which asked for stop-and-ask here. Stopping
    # would fire on EVERY standalone PR in a parent-branch project, which is
    # most of the work in flight, and the per-PR answer is not actually in
    # doubt: the shape rule gives it outright. What IS a human question is
    # whether the project-level mode still fits the work, and that is a
    # question about the marker, not about this PR. So: resolve to the safe
    # answer, and say the contradiction out loud where a person will read it.
    NOTE="mode-declares-parent-branch-but-this-pr-does-not-use-one"
  else
    REVIEWER="codex-review"
    REASON="sub-item-of-parent-run-base-$BASE"
  fi
elif [ "$MODE" = "direct" ]; then
  case "$MODEL" in
    1) REVIEWER="codex-review";      REASON="direct-mode-launch-state-$STATE-model-1" ;;
    2) REVIEWER="review-adversarial"; REASON="direct-mode-launch-state-$STATE-model-2" ;;
    *) echo "per-pr-reviewer: mode is 'direct' but launch-state named no model (got '${MODEL:-<empty>}')." >&2
       echo "  Neither model is a safe default. STOP and ask the human." >&2
       exit 4 ;;
  esac
else
  echo "per-pr-reviewer: unrecognised integration mode '${MODE:-<empty>}'." >&2
  echo "  Valid: parent-branch | direct. An unknown value is not a licence to pick." >&2
  exit 4
fi


# ── ADVERSARIAL REVIEW IS DEPRECATED, NOT REMOVED (2026-09-16, Charles) ──────
#
# Decision: for now, nothing routes to /review-adversarial. Per-PR review and
# parent-close review both run /codex-review, so the cost and latency of the
# multi-agent reviewer is paid only when a human asks for it by name. This is a
# TRIAL, explicitly reversible: set the flag below to 0 and every route returns
# to what it derived before. Nothing is deleted — review-adversarial.js, its
# meta block and its whole test surface stay exactly where they are, and a
# REVIEW-VERDICT remains the strictly stronger artifact that satisfies any
# requirement (admin-merge-gate.sh §4a's one-way rule is untouched).
#
# WHY A FLAG AND NOT A DELETED BRANCH. The derivation above is the record of
# WHY this PR would have wanted the deep reviewer, and that reasoning is worth
# keeping legible while the trial runs. So the branch still derives its answer
# in full, and the substitution is applied afterwards and DISCLOSED — the
# original derivation is carried out in the reason and the note. This file's own
# #351 doctrine is the standard being met: "The substitution may be legitimate
# ... but it must be a DECLARED substitution, not an inferred one. An
# undisclosed substitute recorded as a codex pass is a false verdict in the
# merge gate." A deprecation that silently rewrote the answer would be exactly
# the inferred substitution that paragraph refuses.
#
# WHAT THIS COSTS, STATED PLAINLY SO THE TRIAL IS JUDGED HONESTLY. The
# adversarial reviewer's distinguishing stage is not that it FINDS more — it is
# the refutation pass, where a skeptic tries to kill every finding and only
# survivors block. On 2026-09-16 that pass confirmed five findings and, in an
# earlier round on the same PR, refuted one whose framing was wrong and which
# would have sent the author "fixing" correct code into a false positive.
# /codex-review carries a lightweight Crit/High refutation filter, not that
# stage. The trade is the verification layer, not the detection layer.
REVIEW_ADVERSARIAL_DEPRECATED="${REVIEW_ADVERSARIAL_DEPRECATED:-1}"
if [ "$REVIEW_ADVERSARIAL_DEPRECATED" = 1 ] && [ "$REVIEWER" = "review-adversarial" ]; then
  DEPRECATED_FROM="$REASON"
  REVIEWER="codex-review"
  REASON="review-adversarial-deprecated-routed-to-codex-review"
  DEP_NOTE="review-adversarial-DEPRECATED-2026-09-16-would-otherwise-be-$DEPRECATED_FROM"
fi

# ── NAMING A TOOL THAT IS NOT THERE (#351) ───────────────────────────────────
#
# This script's whole job is to stop an agent composing the reviewer answer
# itself. It did that and then handed back the name of an executor nobody had
# checked was present — so on a fork that never received codex-review.js, the
# answer "run /codex-review" was unactionable, and every agent resolved it the
# same way: substitute /review-adversarial, the expensive tool, silently. That
# INVERTS the cost model of parent-branch mode, whose entire point is that
# sub-items are cheap. It ran for weeks at liquid-acre-wallet.
#
# DISCLOSED, NOT REFUSED, and the distinction is deliberate. Refusing would brick
# reviewer resolution on every fork mid-sync, which is a worse failure than the
# one being fixed. The substitution may be legitimate — canon already sanctions a
# REVIEW-VERDICT as the stronger artifact — but it must be a DECLARED
# substitution, not an inferred one. An undisclosed substitute recorded as a
# codex pass is a false verdict in the merge gate.
#
# Resolved by EXECUTION-adjacent evidence, not by name: the file is tested on
# disk, the way check-solo-dev-setup.sh §6 now does.
EXEC_NOTE=""
if [ "$REVIEWER" = "codex-review" ] && [ ! -f "$ROOT/.claude/workflows/codex-review.js" ]; then
  EXEC_NOTE="named-executor-codex-review.js-ABSENT-substitution-must-be-disclosed"
  echo "per-pr-reviewer: this PR requires /codex-review, and .claude/workflows/codex-review.js" >&2
  echo "  is NOT present in this project (#351). Vend it:" >&2
  echo "    cp lettuce-codex/.claude/workflows/codex-review.js .claude/workflows/" >&2
  echo "  Until then any reviewer you run is a SUBSTITUTE. A clean REVIEW-VERDICT is the" >&2
  echo "  sanctioned stronger artifact — but post it AS a review-adversarial verdict. Do NOT" >&2
  echo "  record a substituted run as a codex pass; that is a false verdict in the merge gate." >&2
fi

echo "per-pr-reviewer=$REVIEWER"
echo "reason=$REASON"
echo "mode=$MODE mode-source=${MODE_SRC:-unknown} state=${STATE:-n/a} base=$BASE default-branch=$DEFAULT_BRANCH"
[ -n "${DEP_NOTE:-}" ] && echo "note=$DEP_NOTE"
[ -n "$EXEC_NOTE" ] && echo "note=$EXEC_NOTE"
[ -n "$NOTE" ] && echo "note=$NOTE"
[ -n "$MODE_NOTE" ] && echo "note=$MODE_NOTE"
exit 0
