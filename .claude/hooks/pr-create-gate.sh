#!/bin/bash
# pr-create-gate.sh — no pull request opens before the codex review ran (#420).
#
# THE ORDER (#664, Charles 2026-11-10): /codex-review runs on the LOCAL branch
# (range:origin/<base>...HEAD), its block is saved, the base is merged in, and
# only then is the PR opened and the saved block posted. Until this hook that
# order was prose: admin-merge-gate.sh arms only on `gh pr merge`, and
# declaration.sh passes `pr create` through, so a PR could open with no review
# at all and the merge gate was the first thing to notice (lettuce-sim's first
# dry run, scenario review-order, step 1; the scope addition on #420).
#
# WHAT IT REFUSES. A PreToolUse Bash command that opens a pull request:
#   gh pr create | gh pr new, gh api …/repos/<o>/<r>/pulls with POST (an explicit
#   -X/--method POST, or any -f/-F/--field/--raw-field/--input, which make gh
#   POST), gh api graphql with createPullRequest, a gh alias that expands to one
#   of those, hub pull-request, and curl/wget/http POSTing to …/pulls,
# found in every simple command of the line: after ; && || | & newlines, inside
# $(…) and backticks, inside bash/sh -c and eval strings, behind env
# assignments and wrappers (env, command, exec, nohup, time, sudo, timeout…).
# Quoted text is data, never commands, so a commit message
# that mentions `gh pr create` is not one.
#
# 1.1 (LCX 2.0p, #706-#710): TEXT THE GATE DOES NOT PARSE IS REFUSED ON ANY
# MENTION. Seven review rounds on LMZ #859 each found one more spelling of a
# substitution hidden where this scanner reads data. The structural rule: (1)
# every backslash-newline in the command is JOINED first, as bash joins it
# before it reads anything, and a join on a line that may hold a `#` comment
# (where bash does not join) is ambiguous and refused; (2) every heredoc body
# (quoted delimiter or not), the text after a `<<<`, and every ${…} / $((…))
# span kept in a word is normalized (backslashes and quotes dropped, glued
# expansions collapsed) and refused when it names a PR create. An unquoted
# body's substitutions, bash 5.3's `${ cmd; }` / `${| cmd; }`, and nested
# substitutions are also read as commands, but the any-mention rule decides
# without them. KNOWN COST: a heredoc that only mentions a PR create is
# refused; pass prose with --body-file <file> or git commit -F <file>. Every
# spelling found so far is a row of tests/evasion-corpus.txt (#710).
#
# WHEN IT ALLOWS. The branch head has a SAVED clean codex verdict for its own
# changes against the base (`range:<base>...HEAD`): a CODEX-VERDICT block in a
# file .git/lettuce/codex-verdict-*.txt (the git dir, or the common dir of a
# worktree). Since codex-review.js 2.5 (#717) the review run writes that file
# ITSELF, to the git dir of the checkout it ran in; no agent or human copies a
# block by hand. (1.6 changes only the text that says so: what this hook accepts,
# and at what trust, is unchanged.) It counts when it
# says codex: true, critical 0, high 0, verdict PASS, and its targetSHA is the
# head, or a commit whose own diff against the base is byte for byte the head's
# (the base was merged in, the change did not move). A FIX-ONLY block
# (codex-review.js 1.9) counts only chained to a saved full-round block, exactly
# as the merge gate chains them: that block's targetSHA is the check's
# reviewed-from, its run id is the check's full-run, and the check resolves at
# least the Critical/High the round found.
#
# EXEMPT: a diff the base's router derives as rigor none and not AUTH-CRITICAL,
# the docs- and UI-only class that owes no review at all (#324, #398). The
# router and its tables are read from the merge-base commit, never the branch,
# which could have edited them.
#
# EXEMPT TOO (1.8, #940): a pure canon VEND, the commit scripts/vend.sh builds.
# Every changed file is canon's blob at canon main's tip, so the bytes were
# reviewed in canon and no review is owed here: the class the merge gate
# (vend_pr_class), per-pr-reviewer.sh, route-from-diff.sh (a range) and
# close-out's vend fact already read. Until 1.8 this hook never asked: its only
# exemption fed the router a PATH LIST (--stdin), and paths alone never make the
# class (route-from-diff.sh §5), whatever router the base holds. So a vend PR
# opened by hand was refused for a verdict the other readers say is not owed
# (Liquid Referrals, 2026-12-22). The answer is the SAME reader's, not a second
# definition: canon's lib-vend-class.sh, loaded from the canon clone
# ($CODEX_LOCAL_CLONE) by the VEND-CLASS-TRUSTED block, a byte-identical fifth
# copy of the one the other four carry. Asked only for a head that changes
# .claude/vend-record.tsv (a vend always does), so an ordinary PR pays one
# ls-tree. Anything the class cannot affirm (no clone, a stale or foreign clone,
# an anchor off canon main's tip, one path canon does not vend, a blob that is
# not canon's) is NOT a vend: the review stays owed and the refusal says why.
# The PR does not exist yet, so only git's view of the change is judged here;
# the merge gate judges GitHub's file list as well before anything merges.
#
# EXEMPT TOO (1.10, #853): an EMPTY change, the back-merge after a promotion. The
# head brings commits and every one of them has the merge-base's tree, so there
# is nothing to review and nothing was discarded (pc_empty; an empty DIFF alone
# is not the test, since `merge -s ours` makes one while dropping commits).
#
# OVERRIDE: the owner's. Only the human's own '@declare <mode>' typed in this
# session (declaration.sh check: declared=yes, source=own) opens a PR without a
# verdict, and the hook says so on stderr. An inherited declaration does not.
#
# WHAT IT IS NOT. The merge gate stays the hard backstop: a PR this hook missed
# (a form it does not model, a GitHub web click, another machine) still cannot
# merge without a verdict. This hook enforces the ORDER on the ordinary path, so
# a review is never an afterthought to an open PR. It also cannot see a PR opened
# for another repository than the session's checkout (-R): it checks the
# checkout's branch, which is what a session opens a PR from.
# RELEASED RESIDUAL CLASS (Charles, 2026-11-13, past the stop-bar cap: the
# human decision): a PR opened by a script file or stdin it cannot read
# (`bash /tmp/open-pr.sh`), an executor not on its list, a gh alias carrying
# -R (an attached -Rother/repo after the action is read since 2026-11-14),
# a command built wholly from
# variables (`$g $p $a`), clustered curl flags (`-sd@body.json`), a stale
# origin/<branch> copy, or a saved file hand-typed in the executor's exact
# shape (#528's trust level) opens EARLY.
# Added (Charles, 2026-11-14, fix-only check 8): a head or repository that
# only a crafted command can move — a branch switch on the same line
# (`git switch unrev && gh pr create`), a head carried by an alias, an HTTP
# body or a GraphQL mutation, `git remote set-url … && gh pr create` (ORIGIN
# is read before the command runs), or a GraphQL repositoryId target. An
# attached head or base (-Hfeat, -H=feat, -dHfeat, -Bmain, --field=head=,
# -fhead=) is read, as gh reads it, and is not in this class; so is the base
# gh takes when none is named (the branch's gh-merge-base, then origin/HEAD).
# Fix-only check 9 found the same for the checkout itself: PowerShell's
# Push-Location / Pop-Location and git's GIT_DIR / GIT_WORK_TREE now refuse
# like cd does; they are plain commands, not in this class. Fix-only check 10:
# a $(…) or backtick inside a gh command (`--title "$(git log -1 …)"`) no
# longer ends gh's arguments, so a -R/--head/--base after it is read; env -S
# is scanned as a line; an alias name is matched literally, never run as sed.
# Further pr-create-gate spelling findings after check 10 are released
# (Charles 2026-11-14); the lock is the merge gate's verdict-on-exact-head
# check, and the CI-side check in #699.
# It cannot merge early: that is the merge gate's job, and a bypass of the
# merge gate or of the fix-only chain is never in this class.
# patterns/hooks-guardrails.md §"What the guards do NOT catch".
#
# THE PR SLOT (1.2, LCX 2.0q, #699; patterns/conductor-mesh.md §10). Where
# .claude/pr-slot.conf on origin's DEFAULT branch says `mode=shared repo=<owner>/<repo>
# issue=<N> version=1` (repo= is this checkout's origin), a PR opens only from the branch that holds the project's slot: the
# slot issue's comments are replayed by lib-pr-slot.sh (never the issue body's
# table), the replayed holder must be this branch with a CLAIM head that is the
# PR head or the same change (covers), and no other non-bot PR may be open. It
# runs for every target, docs-only included (they still run CI; Charles, G1
# 2026-11-17). The owner override waives the VERDICT only: in a shared project a
# verdict refusal is overridden and the slot is still checked, and a target the
# hook cannot resolve is refused outright. One 20-second deadline covers every gh
# call; an error, a stall or a malformed page refuses (OBS-339: a hook killed on
# its timeout fails silently). mode=solo, or no conf (plus a notice), is the 1.1
# behaviour. scripts/pr-slot.sh asks this hook which verdict covers a branch with
# `--verdict-only`, an argv mode no hook payload can reach.
# 1.10 (Wave 1 bundle 4): (#939) the "no other open PR" count leaves out a
# PROMOTION, an open PR from this PR's own base branch into the repository's
# default branch (slot_check); (#897) a lib-pr-slot.sh older than 1.3 refuses as
# BAD_CONF and says to vend the lib (the gate died on it before, or, with
# PRSLOT_CONF_FILE exported, read a merge-mode.conf project as no conf); (#898)
# with no origin/HEAD the default base is the branch lib-pr-slot.sh 1.5 resolved,
# before the old guess of main.
#
# PreToolUse hook (matcher: Bash). Exit 2 = block. The #181 contract: when it
# cannot READ the command it refuses only what its raw screen arms on.
set -u
# 1.7 (#868; the full round on its merged head, a verified High): the merged-base
# check reads git's view of the LOCAL object graph, which a replacement ref or a
# grafts file rewrites. No git call in this process honours either (as in
# admin-merge-gate.sh 1.32).
unset GIT_REPLACE_REF_BASE
export GIT_NO_REPLACE_OBJECTS=1 GIT_GRAFT_FILE=/nonexistent/lettuce-no-grafts

# 1.2 (LCX 2.0q, #699): `--verdict-only [--branch B]` is how scripts/pr-slot.sh
# asks which saved verdict covers a branch before it takes a spot in the line,
# instead of a second copy of the checks below. It prints `verdict=<run id>` or
# `verdict=none-owed` (docs/UI-only) and exits 0, or prints why not and exits 1.
# ARGV ONLY: settings-fragment.json registers this hook with no arguments, so no
# hook payload can reach this mode, and it never allows anything.
VERDICT_ONLY=0
if [ "${1:-}" = --verdict-only ]; then
  VERDICT_ONLY=1; _vb=''
  [ "${2:-}" = --branch ] && _vb=${3:-}
  case $_vb in -*|*[!A-Za-z0-9._/-]*) echo "pr-create-gate --verdict-only: '$_vb' is not a branch name" >&2; exit 1 ;; esac
  _vc=$(pwd -W 2>/dev/null) || _vc=$PWD
  RAW=$(jq -nc --arg d "$_vc" --arg c "gh pr create${_vb:+ --head $_vb}" '{cwd: $d, tool_input: {command: $c}}') || exit 1
else
RAW=''; _seg=''
while IFS= read -r -d '' _seg; do RAW="$RAW$_seg"; done
RAW="$RAW$_seg"
fi
[ -n "$RAW" ] || exit 0

HOOK_NAME='pr-create-gate.sh'
HOOK_FIELD='command'
# The raw screen arms on the words a PR-opening command must carry. Wider than
# the exact scan (it arms on `gh repo create`, too), which is the degraded
# path's job: refuse only what might be the guarded thing.
HOOK_TW_ALL=''
HOOK_TW_ANY='create pulls pull-request createPullRequest new'
HOOK_TW_FOLD=0
HOOK_TW_WORKS='This gate only refuses commands that open a pull request. Every other
command, including git and the installers above, is unaffected.'

HOOK_DIR="${BASH_SOURCE[0]%/*}"
case $HOOK_DIR in "${BASH_SOURCE[0]}") HOOK_DIR='' ;; esac

# ── local primitives — these NEVER live in the library ──────────────────────

# >>> HOOK-SKELETON-BEGIN (byte-identical across the inverted guards; suite-pinned)
# ── HOOK SKELETON (lib-independent) ────────────────────────────────────────
# Byte-identical across the four inverted guards apart from the vocabulary set
# above; the suite asserts that, because four hand-maintained copies drift. It
# is duplicated rather than shared DELIBERATELY: this is the code that has to
# survive lib-hook-input.sh being absent, so it cannot live inside it.

# Isolate $HOOK_FIELD's own JSON string value, EXACTLY or not at all. The payload is
# not the command — a live capture shows `cwd`, `transcript_path` (which embeds
# the dash-encoded cwd) and an agent-written `description` that usually
# paraphrases the command. Screening the whole blob means a developer whose
# repos live under ~/git/, or a description reading "check git status before the
# push", arms on every call — which on a degraded machine is the blanket brick
# this design exists to avoid.
#
# The marker is the KEY ALONE: JSON is whitespace-insensitive around the colon,
# so a colon-glued `"command":"` misses `"command": "` and silently leaves the
# region as the whole payload. Caught exactly that way here.
#
# Truncating a value at the first `"` would LOSE text when the command contains
# an escaped quote, and lost text means a missed token means a bypass. So the
# truncation is detected instead of tolerated: a value that ends in a backslash
# was cut at an ESCAPED quote and is therefore incomplete — arm. Anything else
# is the complete string content and can be screened precisely.
hook_any_armed() {
  local rest="$RAW" value _k seen=0
  # Oversized payloads ARM rather than being screened. The scan is linear per
  # token over the whole payload, so it degrades badly on very large commands
  # (measured: 400 KB ≈ 2.8s per guard, 1 MB > 200s) — and a hook that outlives
  # the harness timeout is killed, which the harness reads as ALLOW. Refusing a
  # huge command on an already-degraded machine is the cheap, safe direction;
  # with a parser present this path is never reached.
  [ "${#RAW}" -gt 65536 ] && return 0
  while :; do
    case $rest in *"\"$HOOK_FIELD\""*) ;; *) break ;; esac
    rest=${rest#*"\"$HOOK_FIELD\""}
    # ONLY a KEY counts. The same bytes appear as any string VALUE equal to the
    # field name — and `description` is free text the agent writes on EVERY call,
    # so {"description":"command","command":"<dangerous>"} made the screen read
    # the decoy and report not-armed. Reproduced on all four guards, and on every
    # path that funnels into degraded_decide (no parser, unreadable library,
    # truncated script, set -u abort). A key is followed by optional whitespace
    # and a colon; a value is not.
    _k=${rest%%[!$' \t\n\r']*}
    case ${rest#"$_k"} in
      :*) ;;
      *) continue ;;              # not a key — keep walking
    esac
    rest=${rest#"$_k"}; rest=${rest#:}
    case $rest in *'"'*) ;; *) break ;; esac
    rest=${rest#*'"'}            # past the opening quote of this occurrence
    value=${rest%%'"'*}
    seen=1
    # Cut at an ESCAPED quote: this value is incomplete, so screen the whole
    # payload rather than a fragment of it.
    case $value in *'\') hook_armed "$RAW"; return $? ;; esac
    hook_armed "$value" && return 0
    rest=${rest#"$value"}
  done
  # No occurrence at all -> nothing to narrow to; screen everything.
  [ "$seen" = 1 ] || { hook_armed "$RAW"; return $?; }
  return 1
}

# Does the RAW payload plainly carry a NON-EMPTY value for this field? Used to
# cross-check a parser that answered "empty". A parser whose extraction silently
# fails returns the empty string, and "there is no command" is a perfectly
# ordinary answer that must ALLOW — so on its own, empty is not distinguishable
# from broken. This is not hypothetical: #241's review found a Python-2 rung whose
# type check silently produced "" for every command, and the answer-sentinel added
# for it only catches a rung that emits NOTHING, not one that emits an empty
# value. If the payload plainly holds text here and the parser says empty, the two
# disagree, and a guard does not get to pick the convenient reading.
hook_field_nonempty() {
  local rest="$RAW" value _k
  # ANY occurrence, for the same duplicate-key reason as hook_any_armed: a parser
  # takes the last, so checking only the first would let a decoy empty value
  # excuse a parser that answered empty for a real command.
  while :; do
    case $rest in *"\"$HOOK_FIELD\""*) ;; *) return 1 ;; esac
    rest=${rest#*"\"$HOOK_FIELD\""}
    _k=${rest%%[!$' \t\n\r']*}
    case ${rest#"$_k"} in :*) ;; *) continue ;; esac
    rest=${rest#"$_k"}; rest=${rest#:}
    case $rest in *'"'*) ;; *) return 1 ;; esac
    rest=${rest#*'"'}
    value=${rest%%'"'*}
    [ -n "$value" ] && return 0
    rest=${rest#"$value"}
  done
}

# Raw screen. Pure bash builtins — no grep, no sed — so it still runs on the
# empty PATH that is the reported failure environment.
hook_armed() {
  local r="$1" _fw=0 _rc _lcs=0 _lco
  # Any \uXXXX escape can spell any byte, so no substring screen can see through
  # it. Legal JSON, and jq decodes it. Arm unconditionally rather than pretend.
  case $r in *'\u'*) return 0 ;; esac
  # ── CASE FOLDING IS SCOPED TO THE TOKEN SCREEN. NEVER SET IT GLOBALLY. ─────
  # A guard whose vocabulary must match regardless of spelling (#360: `GIT`,
  # `git.exe`) sets HOOK_TW_FOLD=1 beside its vocabulary. The fold is enabled
  # around hook_tw_screen ONLY, and restored immediately afterwards.
  #
  # THE FILE-SCOPE VERSION OF THIS SHIPPED AND WAS A FAIL-OPEN (#370).
  # `nocasematch` is process-global and governs `case` but NOT ${var#pattern}.
  # The JSON walks above guard with a `case` and advance with ${rest#...}, so a
  # global fold made the two disagree: a case-variant key matched the guard
  # forever and never advanced. Infinite loop, hook killed at the harness
  # timeout, and a killed hook reads as ALLOW. The round-2 review then showed
  # that compensating inside the walks was ALSO incomplete — an exact-case decoy
  # after the variant key skipped the compensation entirely.
  #
  # So the fold does not reach the walks at all. hook_tw_screen does no parsing:
  # it is a pure substring screen over the vocabulary, with no ${var#pattern}
  # anywhere, so guard and advance cannot disagree because there is no advance.
  # The hazard is removed by construction rather than caught after the fact.
  # THE LOCALE IS PINNED WITH THE FOLD, and that is load-bearing (#370 round 3).
  # bash's case-insensitive match is LOCALE-SENSITIVE, and it takes the wide-char
  # path only when the SUBJECT contains a multibyte character. In a dotless-i
  # locale towlower('I') is U+0131, so `GIT` stops matching `git` the moment the
  # command also carries any non-ASCII byte. Measured on the real guard:
  #   {"command":"GIT commit -m ä"}   LC_ALL=C          -> exit 2 (blocked)
  #                                   LC_ALL=tr_TR.utf8 -> exit 0 (ALLOWED)
  #   {"command":"git commit -m ä"}   LC_ALL=tr_TR.utf8 -> exit 2 (control holds)
  # That is #360's uppercase-program bypass, restored by the developer's ambient
  # LANG. route-from-diff.sh pins LC_ALL=C for this same class and says why: an
  # enforcement surface whose verdict depends on the caller's environment is not
  # an enforcement surface. An ASCII-ONLY regression case cannot see this — it
  # matches via the single-byte path and passes in every locale.
  #
  # `LC_ALL=C` is a shell assignment, not an external binary, so the empty-PATH
  # contract that ruled out `tr` is untouched. Saved and restored around the
  # screen so the guard does not mutate the environment it was called in.
  if [ "${HOOK_TW_FOLD:-0}" = 1 ]; then
    shopt -q nocasematch && _fw=1; shopt -s nocasematch
    [ -n "${LC_ALL+x}" ] && { _lcs=1; _lco=$LC_ALL; }
    LC_ALL=C
  fi
  hook_tw_screen "$r"; _rc=$?
  if [ "${HOOK_TW_FOLD:-0}" = 1 ]; then
    if [ "$_lcs" = 1 ]; then LC_ALL=$_lco; else unset LC_ALL; fi
    [ "$_fw" = 0 ] && shopt -u nocasematch
  fi
  return $_rc
}

# The vocabulary screen itself, unchanged in logic from the pre-#360 form. Split
# out so the fold above can wrap exactly this and nothing else.
hook_tw_screen() {
  local r="$1" t
  for t in $HOOK_TW_ALL; do case $r in *"$t"*) ;; *) return 1 ;; esac; done
  for t in $HOOK_TW_ANY; do case $r in *"$t"*) return 0 ;; esac; done
  # An EMPTY "any" set means the "all" set alone decides (admin-merge-gate keys on
  # one literal flag). Falling through to `return 1` there would report NOT ARMED
  # after every required token matched — a fail-open produced by an empty list.
  [ -n "$HOOK_TW_ANY" ] || return 0
  return 1
}

# The ONLY exit-0 path. Disarming the trap is what makes reaching it a claim.
allow() { trap - EXIT; exit 0; }

# Reached whenever the hook did not finish a real evaluation — no parser, a
# broken library, a truncated script, a `set -u` abort. Decides on the raw
# screen: refuse what it cannot clear, allow what it can still classify as
# outside the guarded set.
degraded_decide() {
  if hook_any_armed; then
    if [ "${LIB_OK:-0}" = 1 ]; then
      hook_degraded_message "$HOOK_NAME" "$HOOK_TW_WORKS"
    else
      # Distinct diagnosis on purpose: installing jq will NEVER fix this one, and
      # a message that says "install jq" sends the reader down a road with no end.
      printf '%s\n' \
        "BLOCKED — guard degraded. This is NOT a verdict on your command." \
        "" \
        "$HOOK_NAME could not load .claude/hooks/lib-hook-input.sh, so it cannot" \
        "read the command it was asked to check, and refuses rather than guess." \
        "Installing jq will NOT fix this." \
        "" \
        "  missing / unreadable -> vend it: cp lettuce-codex/.claude/hooks/lib-hook-input.sh .claude/hooks/" \
        "  present but failed   -> check for CRLF line endings (issue #131);" \
        "                          .gitattributes must pin .claude/hooks/*.sh to eol=lf" \
        "" \
        "$HOOK_TW_WORKS" >&2
    fi
    trap - EXIT; exit 2
  fi
  [ "${LIB_OK:-0}" = 1 ] && hook_advisory_once "$HOOK_NAME"
  trap - EXIT; exit 0
}

# Exit 2 passes straight through: a rule already blocked and printed its own
# message, and re-printing the degraded text on top of all 23 real block sites
# would corrupt every message assertion in the suite. Everything else means we
# did not finish, so the raw screen decides.
on_exit() { [ "${1:-0}" = 2 ] && exit 2; degraded_decide; }
# TERM/INT/HUP as well as EXIT: a killed hook exits 143 WITHOUT running an
# EXIT trap, and the harness reads any non-2 status as ALLOW — so a guard that
# outlives the hook timeout used to fail open. Routing signals through the same
# handler makes a killed guard decide on the raw screen like any other
# unfinished run.
trap 'on_exit $?' EXIT TERM INT HUP
# <<< HOOK-SKELETON-END

# The fold must not survive a signal (the sibling guards' reason, check-gstack.sh).
trap '_oc=$?; shopt -u nocasematch; on_exit $_oc' EXIT TERM INT HUP

LIB_OK=0
if [ -n "$HOOK_DIR" ] && [ -r "$HOOK_DIR/lib-hook-input.sh" ]; then
  . "$HOOK_DIR/lib-hook-input.sh" 2>/dev/null
  if [ "${HOOK_INPUT_LIB_LOADED:-}" = '1' ] \
     && declare -F hook_json_field      >/dev/null 2>&1 \
     && declare -F hook_json_top        >/dev/null 2>&1 \
     && declare -F hook_degraded_message>/dev/null 2>&1 \
     && declare -F hook_advisory_once   >/dev/null 2>&1; then LIB_OK=1; fi
fi
[ "$LIB_OK" = 1 ] || degraded_decide

CMD=$(hook_json_field "$RAW" command) || degraded_decide
if [ -z "$CMD" ]; then hook_field_nonempty && degraded_decide; allow; fi

# 1.1 (LCX 2.0p, #709/#710; ported from LMZ #859 round 7, its fork patch):
# JOIN EVERY BACKSLASH-NEWLINE FIRST, before any other parsing. Bash deletes a
# `\` + newline pair before it recognizes operators and words, so `cat <\` +
# newline + `<EOF` is a heredoc and `gh pr cre\` + newline + `ate` is gh pr create;
# round 6 found the split `<<` walking past the heredoc parser. Every later step
# (the screen, operator and heredoc detection, the body rule) reads ONLY the joined
# string. Backslashes pair left to right as bash pairs them (`\\` + newline keeps
# its newline). It joins inside single quotes and heredoc bodies too, where bash
# keeps the pair: quote boundaries do not move, and a body can only get longer,
# which the any-mention body rule then reads (fail closed). The ONE place bash
# does not join and joining would hide code is a comment (`# note \` + newline +
# `gh pr create` runs gh). So a join on a logical line that may hold a comment
# start (a `#` at the line start or after a blank or ; & | ( ) < > `) marks the
# command AMBIGUOUS, and an ambiguous command that names a PR create is refused
# below. Over 4096 joins is ambiguous too. The lib stays canon; this is gate-local.
_bsnl_amb=0
_bsnl=$(printf '%s' "$CMD" | LC_ALL=C awk '
  function app(t) {
    o = o t
    if (match(t, /\n[^\n]*$/)) { t = substr(t, RSTART + 1); hc = 0; cl = "" }
    if (t == "") return
    if (substr(t, 1, 1) == "#" && (cl == "" || cl ~ /[ \t;&|()<>`]/)) hc = 1
    if (t ~ /[ \t;&|()<>`]#/) hc = 1
    cl = substr(t, length(t), 1)
  }
  { buf = buf (NR > 1 ? "\n" : "") $0 }
  END {
    m = split(buf, P, /\\/); o = ""; hc = 0; cl = ""; amb = 0; nj = 0
    app(P[1]); k = 2
    while (k <= m) {
      if (P[k] == "" && k < m) { app("\\\\" P[k + 1]); k += 2; continue }
      if (substr(P[k], 1, 1) == "\n" || substr(P[k], 1, 2) == "\r\n") {
        if (hc || ++nj > 4096) amb = 1
        app(substr(P[k], substr(P[k], 1, 1) == "\n" ? 2 : 3)); k++; continue
      }
      app("\\" P[k]); k++
    }
    printf "%s%s", (amb ? "A" : "J"), o
  }') || _bsnl=''
case $_bsnl in
  J*) CMD=${_bsnl#J} ;;
  A*) CMD=${_bsnl#A}; _bsnl_amb=1 ;;
  *) _bsnl_amb=1 ;;   # the join could not run: read the raw command, refuse if it names a PR create
esac

# The whole command, normalised for the word checks that do not trust the
# tokenizer: quotes and backslashes dropped (`g'h'`, `g\h` read as gh), lowercase
# (`GH.EXE PR CREATE` on Windows), whitespace runs collapsed.
# Line continuations are JOINED first, the way bash joins them: a `\` + newline
# pair is deleted, not read as a space (fix-only check 6: `g\<newline>h pr
# create` runs gh, and read as `g h pr create` it slipped the screen). Escaped
# backslash pairs go first, left to right as bash pairs them, so `x\\<newline>gh`
# keeps its newline (a separator) and is not spliced into `x\gh`. The tokenizer
# (pc_segments) already consumes the pair; this makes the screen agree with it.
PC_J=${CMD//\\\\/}
PC_J=${PC_J//\\$'\n'/}
NORM=$(printf '%s' "$PC_J" | LC_ALL=C tr -d "\"'\\\\" | LC_ALL=C tr '[:upper:]\t\r\n' '[:lower:]   ' | tr -s ' ')
# Cheap screen, on the normalised text: a PR-opening command names a PR tool, a
# PR word, or something this hook cannot read (an expansion, an interpreter).
case $NORM in *gh*|*hub*|*curl*|*wget*|*http*|*xh*|*pull*|*'$'*|*'`'*|*pwsh*|*powershell*|*bash*|*sh|*sh\ *|*eval*|*source*|*python*|*node*|*perl*|*ruby*) ;; *) allow ;; esac
# pc_prpair <lowercased text> [anywhere] — 0 when the words pr ... create|new appear IN
# ORDER with any words between (gh takes -R, --repo, -B … there). By default the
# ordered form must follow a gh word, so prose such as "the pr will create" after
# an interpreter is not one; the adjacent pair still counts anywhere, as before.
# With a second argument the ordered form counts anywhere: an alias expansion or an
# unexpanded command, where no gh word is visible (LCX 2.0p fix-only class, H2).
pc_prpair() {
  local rx_any='(^|[^a-z0-9_])pr[^a-z0-9_](.*[^a-z0-9_])?(create|new)([^a-z0-9_]|$)'
  local rx_gh='(^|[^a-z0-9_])gh(\.exe)?[^a-z0-9_](.*[^a-z0-9_])?pr[^a-z0-9_](.*[^a-z0-9_])?(create|new)([^a-z0-9_]|$)'
  case $1 in *'pr create'*|*'pr new'*) return 0 ;; esac
  # 1.3 (#735): the pair as code writes an argument list, joined by a comma
  # (`['gh','pr','create']` reads `pr,create` once quotes are dropped). Only
  # commas and spaces may sit between: prose ("the pr will create") and a branch
  # name (`pr-new-x`) are still not a pair.
  [[ $1 =~ (^|[^a-z0-9_-])pr[[:space:]]*,[[:space:],]*(create|new)([^a-z0-9_-]|$) ]] && return 0
  if [ -n "${2:-}" ]; then [[ $1 =~ $rx_any ]]; else [[ $1 =~ $rx_gh ]]; fi
}
# pc_collapse <text> — the text with spliced expansions removed (the awk collapse()
# copied in pc_segments); prints \001 when the bounded collapse cannot finish.
pc_collapse() {
  printf '%s' "$1" | LC_ALL=C awk '
    # collapse(): the text with every expansion SPLICED into a word removed, the
    # way an empty expansion disappears when bash runs it: ${...} innermost first
    # (nested ${x:-${y}} too), $((...)), $name, and a $(...) or backtick pair glued
    # to word characters on BOTH sides (g$(true)h). An unglued $(...) keeps its
    # text, so the commands inside it are still read. Bounded: past 4096 steps CLX
    # is set and the caller fails closed (LCX 2.0p, codex cxr-f4d7bca1 + probes).
    function collapse(b,   n, p) {
      n = 0
      do {
        p = b
        gsub(/[$][{][^{}]*[}]/, "", b)
        gsub(/[$][(][(][^()]*[)][)]/, "", b)
        while (match(b, /[A-Za-z0-9_]([$][(][^()]*[)]|`[^`]*`)[A-Za-z0-9_]/)) {
          b = substr(b, 1, RSTART) substr(b, RSTART + RLENGTH - 1)
          if (++n > 4096) { CLX = 1; return b }
        }
        if (++n > 4096) { CLX = 1; return b }
      } while (b != p)
      gsub(/[$][A-Za-z_][A-Za-z0-9_]*|[$][0-9@*#?!$-]/, "", b)
      return b
    }
    { b = b (NR > 1 ? "\n" : "") $0 }
    END { c = collapse(b); if (CLX) printf "\001"; else printf "%s", tolower(c) }'
}
pc_prwords() { pc_prpair "$NORM" && return 0; case $NORM in *createpullrequest*|*pull-request*|*/pulls*|*' pulls'*) return 0 ;; esac; return 1; }

# ── the scan ────────────────────────────────────────────────────────────────
# pc_segments <text> — every SIMPLE COMMAND in a shell line, one per output line,
# its words separated by \037. Each word is printed as <lowercased>\003<as written>,
# quotes removed; a word with any quoted part is prefixed \002. Quoted text stays
# inside its word, so nothing quoted is ever a command word. $(…) and backticks
# open a new command, inside double quotes too. A heredoc body (<<WORD, <<-WORD,
# <<'WORD') is skipped up to its delimiter line: it is data, unless an
# interpreter reads it (pc_words). `#` at a word start comments to the line end.
# awk, not a bash char loop: ${s:i:1} is O(n) per step.
pc_segments() {
  printf '%s' "$1" | LC_ALL=C awk '
    # 1.1 (LCX 2.0p, a field false positive from the LMZ wave): one simple command
    # is ONE output line, so a newline INSIDE a quoted word (a multi-line script
    # after python -c, bash -c or node -e, or a commit -m message) is written as \005 and
    # pc_scan turns it back. Printed raw, it split the word into fake commands,
    # and the line holding the closing quote read as an empty program word.
    function fw(   e) { if (inw) { e = w; gsub(/\n/, "\005", e); nw++; W[nw] = (qw ? "\002" : "") tolower(e) "\003" e }; w = ""; inw = 0; qw = 0 }
    function fs(   j, o) { fw(); if (nw) { o = W[1]; for (j = 2; j <= nw; j++) o = o "\037" W[j]; print o }; nw = 0 }
    # A $(…) or backtick substitution is its own command, but it does not end
    # the command around it (fix-only check 10: `gh pr create --title "$(x)"
    # -R other` lost the -R). push saves the outer command half-read; pop prints
    # the inner one and resumes the outer, the substitution left in its word as
    # "$()" so an expansion stays visible there.
    function push(t,   j) { sp++; ST[sp] = t; SN[sp] = nw; for (j = 1; j <= nw; j++) SW[sp, j] = W[j]; SV[sp] = w; SI[sp] = inw; SQ[sp] = qw; nw = 0; w = ""; inw = 0; qw = 0 }
    function pop(   j) { fs(); nw = SN[sp]; for (j = 1; j <= nw; j++) W[j] = SW[sp, j]; w = SV[sp] "$()"; inw = 1; qw = SQ[sp]; sp-- }
    # 1.1 (#708; LMZ #859 /codex-review r2, a verified High): an UNQUOTED heredoc body
    # is not data to bash. Its $(…) and backticks run, like inside double quotes.
    # For each unescaped $( or backtick in such a body, the text from there to the
    # body end is printed as ONE line "\004<text>", newlines written as \005, and
    # pc_scan reads it as commands one level deeper. To the body end, not to a
    # matching ")": a quote, a case arm or a nested heredoc cannot cut it short,
    # and a hit in the literal text after it only refuses. Over 32 in one body
    # prints "\006", a hit (this hook does not read that many).
    #
    # 1.1 (#709; LMZ #859 /codex-review r4, a verified High): bash 5.3 also runs
    # `${ cmd; }` and `${| cmd; }`, a `${` followed by a space, tab, newline or
    # `|` (fs3 below). hsubs reads those too, and it is also run over every span
    # the scanner keeps in a word as data (a ${…} parameter expansion, a $((…))),
    # because a substitution nested there runs: `${x:-$(cmd)}`. The optional lim
    # bounds where an opener may START (the span); the printed text still runs to
    # the end of b. Without lim, the whole of b.
    function fs3(b, k,   d) { if (substr(b, k, 2) != "${") return 0; d = substr(b, k + 2, 1); if (d == "|") return 3; return (d == " " || d == "\t" || d == "\n") ? 2 : 0 }
    function hsubs(b, lim,   k, m, ch, t, cnt, o) {
      m = length(b); if (lim == "" || lim > m) lim = m; k = 1; cnt = 0
      while (k <= lim) {
        ch = substr(b, k, 1)
        if (ch == "\\") { k += 2; continue }
        o = 0
        if (ch == "$" && substr(b, k + 1, 1) == "(") o = 2; else if (ch == "`") o = 1; else if (ch == "$") o = fs3(b, k)
        if (o) {
          if (++cnt > 32) { print "\006"; return }
          t = substr(b, k + o); gsub(/\n/, "\005", t); print "\004" t
        }
        k++
      }
    }
    # 1.1 (#709/#710; LMZ #859 round 6): FAIL-CLOSED ON ANY MENTION, superseding
    # opener parsing as the deciding rule (the rescans stay, as a second reader).
    # Rounds 3 to 5 each found one more way to spell a substitution opener that the
    # rescans above missed (a split delimiter, a funsub, a backslash-newline in
    # `$\` + newline + `(`). So every heredoc body, QUOTED DELIMITER OR NOT
    # (`bash <<"EOF"` runs one), and the text after a `<<<` is normalized and
    # refused (a "\007" line) when it names a PR create, whether or not it would
    # run. mention(): backslash-newline pairs joined, then every backslash and
    # quote dropped; checked as written, with expansions collapsed (`g${x}h`,
    # `g$(true)h`, `` g`true`h ``, `$x` are removed) and with { } , $ dropped
    # (`{g,}h`). mtok() matches WHOLE WORDS in order: gh ... pr ... create, gh ...
    # pr new, hub ... pull-request, createPullRequest, or /pulls (the REST create).
    # KNOWN COST: a body that only MENTIONS a PR create (a commit message, a PR or
    # issue body) is refused too. Pass such text with --body-file <file> or
    # git commit -F <file> instead of a heredoc.
    function mtok(t) {
      t = tolower(t)
      if (t ~ /createpullrequest|\/pulls/) return 1
      if (t ~ /(^|[^a-z0-9_])hub([^a-z0-9_].*)?pull-request/) return 1
      gsub(/\.exe/, "", t); gsub(/[^a-z0-9_]+/, " ", t); t = " " t " "
      # pr ... new takes options between, as create does (fix-only, codex cxr-151a2342 H2).
      return (t ~ / gh (.* )?pr (.* )?create / || t ~ / gh (.* )?pr (.* )?new /)
    }
    function glue(b,   n) {
      # An expansion GLUED to a word character is removed (`g${x}h`, `g$(true)h`,
      # `g`true`h`, `g$x`), so a splice reads as the word it builds. An unglued
      # $(...) keeps its text: the as-written check reads the words inside it.
      # The bound fails CLOSED (LCX 2.0p fix-only, codex cxr-151a2342 H1): past 4096
      # glued expansions the text is NOT normalized, so GLX is set and mention()
      # reports a hit. A partial result read as no mention: g$x$x...h hid gh.
      n = 0
      while (match(b, /[A-Za-z0-9_]([$][{][^}]*[}]|[$][(][^)]*[)]|`[^`]*`|[$][A-Za-z0-9_@*#?!$-]+)/)) {
        if (++n > 4096) { GLX = 1; return b }
        b = substr(b, 1, RSTART) substr(b, RSTART + RLENGTH)
      }
      return b
    }
    # collapse(): the text with every expansion SPLICED into a word removed, the
    # way an empty expansion disappears when bash runs it: ${...} innermost first
    # (nested ${x:-${y}} too), $((...)), $name, and a $(...) or backtick pair glued
    # to word characters on BOTH sides (g$(true)h). An unglued $(...) keeps its
    # text, so the commands inside it are still read. Bounded: past 4096 steps CLX
    # is set and the caller fails closed (LCX 2.0p, codex cxr-f4d7bca1 + probes).
    function collapse(b,   n, p) {
      n = 0
      do {
        p = b
        gsub(/[$][{][^{}]*[}]/, "", b)
        gsub(/[$][(][(][^()]*[)][)]/, "", b)
        while (match(b, /[A-Za-z0-9_]([$][(][^()]*[)]|`[^`]*`)[A-Za-z0-9_]/)) {
          b = substr(b, 1, RSTART) substr(b, RSTART + RLENGTH - 1)
          if (++n > 4096) { CLX = 1; return b }
        }
        if (++n > 4096) { CLX = 1; return b }
      } while (b != p)
      gsub(/[$][A-Za-z_][A-Za-z0-9_]*|[$][0-9@*#?!$-]/, "", b)
      return b
    }
    function mention(b,   c, f) {
      gsub(/\\\r?\n/, "", b); gsub("[\\\\\047\"]", "", b)
      if (mtok(b)) return 1
      c = glue(b)
      if (GLX) { GLX = 0; return 1 }
      if (mtok(c)) return 1
      c = collapse(b)
      if (CLX) { CLX = 0; return 1 }
      if (mtok(c)) return 1
      f = b; gsub(/[{},$]/, "", f)
      return mtok(f)
    }
    { buf = buf (NR > 1 ? "\n" : "") $0 }
    END {
      s = buf; n = length(s); i = 1; q = ""; sp = 0; nh = 0; nw = 0; w = ""; inw = 0; qw = 0
      while (i <= n) {
        c = substr(s, i, 1)
        if (q == "\047") { if (c == "\047") q = ""; else w = w c; i++; continue }
        if (q == "\"") {
          if (c == "\\") { d = substr(s, i + 1, 1); if (d ~ /[\\"$`]/) { w = w d; i += 2; continue } if (d == "\n") { i += 2; continue } w = w c; i++; continue }
          if (c == "\"") { q = ""; i++; continue }
          if (c == "$" && (o = fs3(s, i))) { push("{\""); q = ""; i += o; continue }
          if (c == "$" && substr(s, i + 1, 2) == "((") { e = index(substr(s, i), "))"); if (e) { if (mention(substr(s, i, e + 1))) print "\007"; hsubs(substr(s, i + 3), e - 3); w = w substr(s, i, e + 1); i += e + 1; continue } }
          if (c == "$" && substr(s, i + 1, 1) == "(") { push("\""); q = ""; i += 2; continue }
          if (c == "`") { push("`\""); q = ""; i++; continue }
          w = w c; i++; continue
        }
        if (c == "\\") { d = substr(s, i + 1, 1); if (d == "\n") { i += 2; continue } w = w d; inw = 1; i += 2; continue }
        if (c == "\047" || c == "\"") { q = c; inw = 1; qw = 1; i++; continue }
        if (c == " " || c == "\t" || c == "\r") { fw(); i++; continue }
        if (c == "#" && !inw) { while (i <= n && substr(s, i, 1) != "\n") i++; continue }
        # #709: `${ cmd; }` / `${| cmd; }` (bash 5.3) is a command, closed by a `}`
        # at a word start; any other ${…} stays in its word, its substitutions
        # read by hsubs.
        # 1.1 (LCX 2.0p, #709/#710): a ${…} or $((…)) span the scanner keeps in a
        # word is text it does not parse (an operand, `${x:-gh pr create}`, can
        # become words, and a substitution can sit in it in any spelling), so,
        # like a heredoc body, it is refused when it MENTIONS a PR create ("\007"),
        # whatever its openers look like. hsubs still reads its substitutions.
        if (c == "$" && (o = fs3(s, i))) { push("{"); i += o; continue }
        if (c == "$" && substr(s, i + 1, 1) == "{") { e = index(substr(s, i), "}"); if (e) { if (mention(substr(s, i, e))) print "\007"; hsubs(substr(s, i + 2), e - 2); w = w substr(s, i, e); inw = 1; i += e; continue } }
        # $((…)) is arithmetic, not a command: it stays in its word, as ${…} does.
        if (c == "$" && substr(s, i + 1, 2) == "((") { e = index(substr(s, i), "))"); if (e) { if (mention(substr(s, i, e + 1))) print "\007"; hsubs(substr(s, i + 3), e - 3); w = w substr(s, i, e + 1); inw = 1; i += e + 1; continue } }
        if (c == "$" && substr(s, i + 1, 1) == "(") { push(""); i += 2; continue }
        if (c == "`") {
          if (sp && (ST[sp] == "`" || ST[sp] == "`\"")) { t = ST[sp]; pop(); if (t == "`\"") q = "\"" } else push("`")
          i++; continue
        }
        if (c == ")") { if (sp && (ST[sp] == "" || ST[sp] == "\"")) { t = ST[sp]; pop(); if (t == "\"") q = "\"" } else fs(); i++; continue }
        # A here-string: the rest of the text is checked (#709 r6), then it is read as before.
        if (c == "<" && substr(s, i + 1, 2) == "<<") { if (mention(substr(s, i + 3))) print "\007"; fw(); i += 3; continue }
        if (c == "<" && substr(s, i + 1, 1) == "<") {
          fw(); i += 2; strip = 0
          if (substr(s, i, 1) == "-") { strip = 1; i++ }
          while (i <= n && substr(s, i, 1) ~ /[ \t]/) i++
          dl = ""; hq = 0
          while (i <= n) {
            d = substr(s, i, 1)
            # F11 (/codex-review r3 on #859): a backslash-newline is a line
            # continuation, removed before bash reads the word: it neither
            # quotes the delimiter nor ends it (`<<EO\<newline>F` is EOF, unquoted).
            if (d == "\\" && substr(s, i + 1, 1) == "\n") { i += 2; continue }
            if (d ~ /[ \t\n;&|<>()]/) break
            if (d != "\047" && d != "\"" && d != "\\") dl = dl d; else hq = 1
            i++
          }
          if (dl != "") { nh++; HD[nh] = dl; HS[nh] = strip; HQ[nh] = hq }
          continue
        }
        # { and } group commands only at a word start; inside a word they are a
        # brace expansion (cr{e,}ate), which must stay in the word to be seen.
        if (c == "}" && !inw && sp && substr(ST[sp], 1, 1) == "{") { t = ST[sp]; pop(); if (t == "{\"") q = "\""; i++; continue }
        if ((c == "{" || c == "}") && inw) { w = w c; i++; continue }
        if (c == "\n" || c == ";" || c == "&" || c == "|" || c == "(" || c == "{" || c == "}") {
          fs(); i++
          if (c == "\n" && nh) {
            for (h = 1; h <= nh; h++) {
              body = ""; rb = ""
              while (i <= n) {
                e = index(substr(s, i), "\n"); if (e == 0) { ln = substr(s, i); i = n + 1 } else { ln = substr(s, i, e - 1); i += e }
                if (HS[h]) sub(/^\t+/, "", ln)
                if (ln == HD[h]) break
                rb = rb ln "\n"
                if (!HQ[h]) body = body ln "\n"
              }
              if (mention(rb)) print "\007"
              if (!HQ[h]) hsubs(body)
            }
            nh = 0
          }
          continue
        }
        w = w c; inw = 1; i++
      }
      while (sp) pop()
      fs()
    }'
}

PC_HIT=''; PC_WHAT=''; PC_CD=0; PC_REPOS=''; PC_INTERP=0; PC_OPAQUE=0
# EACH PR command's own head and base (the fix-only check on 3597667): a line
# can open several PRs (`gh pr create --head a; gh pr create --head b`), so each
# one that names its head/base records a target, and every target is checked.
# A hit that records none (an alias, an HTTP client, a script it cannot read)
# is checked at the defaults: this checkout's branch against origin's default.
PC_NHIT=0; PC_THEAD=(); PC_TBASE=()
# PC_NSEG: every simple command the scanner reads, at every depth (substitutions,
# heredoc substitutions, -c strings). The PR slot (1.2) needs it: in a shared
# project the PR create must be the ONLY command on its line.
PC_NSEG=0
pc_hit() { PC_NHIT=$((PC_NHIT + 1)); [ -n "$PC_HIT" ] || { PC_HIT=1; PC_WHAT=$1; }; }
pc_target() { PC_THEAD+=("$1"); PC_TBASE+=("$2"); }
# #709 round 7: the join above found a backslash-newline on a line that may hold a
# `#` comment. Bash does not join inside a comment, so which line runs cannot be
# told from the text: past the screen, that is a hit (fail closed).
[ "$_bsnl_amb" = 1 ] && pc_hit 'a backslash-newline on a line that may hold a # comment (bash does not join inside a comment; #709)'

# pc_cluster <-word> <boolean letters> — read a short-flag word the way gh's
# flag parser does: leading boolean letters, then the first letter that takes
# a value, with the rest of the word (less one leading =) as that value. Sets
# PC_CF (the letter) and PC_CV (the attached value; empty = the next word).
# Returns 1 when every letter is a boolean (nothing to read).
pc_cluster() {
  local w=${1#-} c
  PC_CF=; PC_CV=
  while [ -n "$w" ]; do
    c=${w:0:1}; w=${w:1}
    case $2 in *"$c"*) continue ;; esac
    PC_CF=$c; PC_CV=${w#=}; return 0
  done
  return 1
}

# pc_field <name=value> — one gh api field, as written: one this hook cannot
# read (a file, an expansion, an empty value) is opaque; head= and base= are
# the PR's target. Sets the caller's opaque/th/tb.
pc_field() {
  case $1 in *=@*|*'$'*|*'`'*|*=|'') opaque=1 ;; esac
  case $1 in base=*) tb=${1#base=} ;; head=*) th=${1#head=} ;; esac
}

# pc_gh_alias <name> — 0 when the gh alias expands to a PR-opening command. A
# list that cannot be read counts as one: an unknown gh subcommand might be. The
# expansion is compared lowercased with its whitespace collapsed, as gh splits it.
pc_gh_alias() {
  local out exp
  out=$(gh alias list 2>/dev/null) || return 0
  # The name is compared as a literal prefix, never built into a program: a
  # sed script made from it ran code inside the hook (fix-only check 10,
  # `gh 'x//p;e touch f;#'`). ENVIRON, not awk -v, which would unescape it.
  exp=$(printf '%s\n' "$out" | tr -d '\r' | PC_ANAME="$1:" LC_ALL=C awk 'BEGIN { p = ENVIRON["PC_ANAME"] } index($0, p) == 1 { s = substr($0, length(p) + 1); sub(/^[ \t]+/, "", s); print s; exit }')
  [ -n "$exp" ] || return 1
  exp=$(printf '%s' "$exp" | tr -d "\"'\\\\" | tr '[:upper:]\t' '[:lower:] ' | tr -s ' ')
  pc_prpair "$exp" any && return 0
  case $exp in *pulls*|*createpullrequest*|*pull-request*) return 0 ;; esac
  # An alias onto `api graphql` whose mutation arrives as a file or a field
  # (fix-only check 7): the expansion, plus the words gh appends to it from the
  # command line ($2), carry --input or a -f/-F/--field/--raw-field.
  case $exp in api' '*graphql*)
    case " $exp $2 " in *' --input'*|*' -f'*|*' --field'*|*' --raw-field'*) return 0 ;; esac ;;
  esac
  # A shell alias (!…) can run anything: scan its text as a line of its own.
  case $exp in '!'*) pc_scan "${exp#!}" "$((PC_DEPTH + 1))"; [ -n "$PC_HIT" ] && return 0 ;; esac
  return 1
}

# The programs that only print or read their words: PR words among their
# UNQUOTED arguments are data (`echo gh pr create`), not a command.
PC_DATA=' echo printf grep egrep fgrep rg cat head tail wc sort uniq jq less more man test [ [[ : true false git '
PC_INTERPS=' bash sh zsh dash ksh mksh busybox pwsh powershell python3 python py node perl ruby source . '

# pc_words <word>... — one simple command. Each word is <lower>\003<as written>,
# \002-prefixed when quoted.
pc_words() {
  local -a L=() O=() Q=()
  local x i=0 n k v m='' fields=0 ep='' sub w0 ow post pulls th='' tb='' act=0 wr=
  for x in "$@"; do
    case $x in $'\002'*) Q+=(1); x=${x#?} ;; *) Q+=(0) ;; esac
    L+=("${x%%$'\003'*}"); O+=("${x#*$'\003'}")
  done
  n=${#L[@]}
  # the word-bag rule: an UNQUOTED `pr create|new` pair in a command this hook
  # cannot read as gh (`$(printf gh) pr create` leaves the pair on its own).
  for ((k = 0; k + 1 < n; k++)); do
    if [ "${L[$k]}" = pr ]; then
      case ${L[$((k + 1))]} in create|new) PC_PAIR=1 ;; esac
    fi
  done
  # leading assignments and wrappers
  while [ "$i" -lt "$n" ]; do
    case ${O[$i]} in
      [A-Za-z_]*=*)
        case ${O[$i]%%=*} in *[!A-Za-z0-9_]*) break ;; GIT_DIR|GIT_WORK_TREE) PC_CD=1 ;; GH_REPO) case ${O[$i]#*=} in ''|*'$'*|*'`'*) PC_REPOS="$PC_REPOS -unreadable-GH_REPO-" ;; *) PC_REPOS="$PC_REPOS ${O[$i]#*=}" ;; esac ;; esac
        i=$((i + 1)); continue ;;
    esac
    case ${L[$i]} in
      # Reserved words that lead a command inside a compound (`do bash`, `then gh
      # …`, `! bash`) are not its program: skip to the word that is (LCX 2.0p).
      do|then|else|elif|'!') i=$((i + 1)); continue ;;
      command|builtin|exec|nohup|time|nice|sudo|doas|stdbuf|env|xargs|setsid|caffeinate|winpty|export)
        wr=${L[$i]}; i=$((i + 1))
        # env -S STRING splits STRING into words and runs them with the rest
        # (fix-only check 10): scan it, and what follows, as a line of its own.
        if [ "$wr" = env ]; then
          for ((k = i; k < n; k++)); do
            case ${O[$k]} in
              -S|--split-string) pc_scan "${O[*]:$((k + 1))}" "$((PC_DEPTH + 1))"; return 0 ;;
              --split-string=*) pc_scan "${O[$k]#--split-string=} ${O[*]:$((k + 1))}" "$((PC_DEPTH + 1))"; return 0 ;;
              -S*) pc_scan "${O[$k]#-S} ${O[*]:$((k + 1))}" "$((PC_DEPTH + 1))"; return 0 ;;
              --) break ;;
              -u|-C|--unset|--chdir) k=$((k + 1)) ;;
              -*) ;;
              *) break ;;
            esac
          done
        fi
        while [ "$i" -lt "$n" ]; do case ${O[$i]} in --) i=$((i + 1)); break ;; -C|--chdir) PC_CD=1; i=$((i + 2)) ;; -C*|--chdir=*) PC_CD=1; i=$((i + 1)) ;; -u|-g|-n|-P|-s|-I|-L|-E) i=$((i + 2)) ;; -*) i=$((i + 1)) ;; *) break ;; esac; done
        continue ;;
      timeout) i=$((i + 1)); while [ "$i" -lt "$n" ]; do case ${O[$i]} in -s|-k|--signal|--kill-after) i=$((i + 2)) ;; -*) i=$((i + 1)) ;; *) i=$((i + 1)); break ;; esac; done; continue ;;
    esac
    break
  done
  if [ "$i" -ge "$n" ]; then PC_PAIR=0; return 0; fi
  w0=${L[$i]##*/}; w0=${w0##*\\}; w0=${w0%.exe}
  # A printing command's PR words are data, unless a substitution sits among
  # them (`echo $(echo gh) pr create | xargs`): then they are built to be run.
  case " $PC_DATA " in *" $w0 "*) case " ${O[*]} " in *'$()'*) ;; *) PC_PAIR=0 ;; esac ;; esac
  case $w0 in gh) PC_PAIR=0 ;; esac
  [ "${PC_PAIR:-0}" = 1 ] && pc_hit "'pr create' in a command this hook cannot read as gh (${O[$i]})"
  PC_PAIR=0
  # 1.1: an EMPTY program word (a path ending in / or \, or an empty quoted word)
  # names no program, and must never match a list: " $PC_INTERPS " holds a double
  # space, so an empty w0 read as an interpreter and refused with no name.
  [ -n "$w0" ] || return 0
  case $w0 in
    cd|pushd|popd|chdir|set-location|sl|push-location|pop-location) PC_CD=1; return 0 ;;
  esac
  case $w0 in
    pwsh|powershell)
      for ((k = i + 1; k < n; k++)); do
        case ${L[$k]} in
          -e|-ec|-en|-enc|-enco*|-encodedcommand) pc_hit "$w0 ${O[$k]} (an encoded command this hook cannot read)"; return 0 ;;
          -c|-command|-comm*) [ $((k + 1)) -lt "$n" ] && pc_scan "${O[*]:$((k + 1))}" "$((PC_DEPTH + 1))"; return 0 ;;
        esac
      done
      PC_INTERP=1; return 0 ;;
  esac
  case " $PC_INTERPS " in
    *" $w0 "*)
      # 1.1 (LCX 2.0p, field false positive #2; Charles 2026-11-16: revert the
      # fed-stdin tracking, keep ONE token allowance). An interpreter whose ONLY
      # arguments are version/help flags prints and exits without reading a
      # script, so it is allowed, piped into or not. A pure token check on the
      # words as written, per interpreter, because -v and -h are not version and
      # help everywhere: `bash -v` (verbose) and `bash -h` (hashall), `python -v`
      # and `ruby -v` all go on to run stdin. Any other word, a `<` included,
      # disqualifies. Everything else keeps main's rule below.
      if [ $((i + 1)) -lt "$n" ]; then
        local vo=1
        for ((k = i + 1; k < n; k++)); do
          case "$w0:${O[$k]}" in
            *:--version|*:--help) ;;
            python*:-V|python*:-h|py:-V|py:-h|node:-v|node:-h|perl:-v|perl:-h) ;;
            *) vo=0; break ;;
          esac
        done
        [ "$vo" = 1 ] && return 0
      fi
      for ((k = i + 1; k < n; k++)); do
        # A `<` redirect feeds stdin; it is never the script's name (python < f.py).
        case ${O[$k]} in '<'|[0-9]'<') k=$((k + 1)); continue ;; '<'*|[0-9]'<'*) continue ;; esac
        case ${L[$k]} in
          # 1.3 (#735): a SHELL's -c string is shell, and is scanned as a line of
          # its own. Python, node, perl and ruby code is not shell: scanning it as
          # shell read `subprocess.run(['gh','pr','create'])` as quoted data and
          # allowed it. Their inline code is opaque, exactly like a script file
          # (PC_INTERP: PR words anywhere in the line refuse). Read-only inline code
          # stays allowed, as the 2.0p corpus rows pin (PCA029–PCA038). Stated
          # residual (row PCA063): code that BUILDS the PR words at runtime
          # (`'g'+'h'`, chr(), base64) names nothing here and is allowed, exactly
          # as a script file is (hooks-guardrails.md, the residuals table).
          -*c*) case $w0 in
                  python*|py|node|perl|ruby) PC_INTERP=1 ;;
                  *) [ $((k + 1)) -lt "$n" ] && pc_scan "${O[$((k + 1))]}" "$((PC_DEPTH + 1))" ;;
                esac
                return 0 ;;
          -*) ;;
          *) PC_INTERP=1; return 0 ;;
        esac
      done
      # No -c and no script file: it reads STDIN. A heredoc in the line is
      # visible text, and PR words anywhere in it count (PC_INTERP). Anything
      # else piped in (`base64 -d x | bash`) cannot be read: refused.
      case $CMD in *'<<'*) PC_INTERP=1 ;; *) PC_OPAQUE=1; pc_hit "$w0 reading a script from stdin (this hook cannot read it)" ;; esac
      return 0 ;;
  esac
  case $w0 in
    eval) pc_scan "${O[*]:$((i + 1))}" "$((PC_DEPTH + 1))"; return 0 ;;
    hub) for ((k = i + 1; k < n; k++)); do [ "${L[$k]}" = pull-request ] && pc_hit 'hub pull-request'; done; return 0 ;;
    curl|wget|http|https|xh|xhs)
      post=0; pulls=0; readm=0
      for ((k = i + 1; k < n; k++)); do
        v=${L[$k]}
        case $v in
          *createpullrequest*) pc_hit "$w0 createPullRequest" ;;
        esac
        case ${O[$k]} in -K*|--config*|-e|--execute*|-i|--input-file*) pc_hit "$w0 ${O[$k]} (a request config this hook cannot read)" ;; esac
        case $v in
          *post*|-d*|--data*|-f*|--form*|--json*|--post-*|--body-*|--upload-file*|-t) post=1 ;;
        esac
        # HTTPie / xh: a data item (field=value, field:=json, field@file) is a POST
        case $w0 in http|https|xh|xhs) case $v in *://*) ;; [a-z0-9_-]*=*|[a-z0-9_-]*:=*|[a-z0-9_-]*@*|--raw*) post=1 ;; get|head|options) readm=1 ;; esac ;; esac
        # A: the repository the URL names is checked against origin like -R
        case $v in *://*/repos/*/pulls*) PC_REPOS="$PC_REPOS ${O[$k]%%/pulls*}" ;; esac
        printf '%s' "$v" | grep -Eq '/pulls/?([?#].*)?$' && pulls=1
        case $v in *'$'*) pulls=1 ;; esac
      done
      # HTTPie/xh send a POST whenever a body arrives (data items, --raw, or piped
      # stdin, which this hook cannot see): to …/pulls, only an explicit GET reads.
      case $w0 in http|https|xh|xhs) [ "$readm" = 1 ] || post=1 ;; esac
      [ "$post" = 1 ] && [ "$pulls" = 1 ] && pc_hit "$w0 POST …/pulls"
      return 0 ;;
    gh) ;;
    \$*|*'$'*|*'`'*)
      # An unexpanded command word: what it runs cannot be read, so PR words in
      # it count (fail closed).
      # The words with their splices collapsed (g${x:-${y}}h p${x}r cr${x}eate reads
      # gh pr create; LCX 2.0p, codex cxr-f4d7bca1 High); a collapse that cannot
      # finish is a hit.
      _pc_c=$(pc_collapse " ${L[*]} ") || _pc_c=$'\001'
      case $_pc_c in $'\001'*) pc_hit "${O[$i]} (an unexpanded command whose expansions cannot be collapsed)"; return 0 ;; esac
      if pc_prpair " ${L[*]} " any || pc_prpair " $_pc_c " any; then pc_hit "${O[$i]} (an unexpanded command)"
      else case " ${L[*]} " in *pulls*|*createpullrequest*|*pull-request*) pc_hit "${O[$i]} (an unexpanded command)" ;; esac; fi
      return 0 ;;
    *) return 0 ;;
  esac
  ow=${O[$i]}
  # gh: global flags, then the subcommand
  i=$((i + 1))
  while [ "$i" -lt "$n" ]; do
    case ${L[$i]} in
      -r|--repo) PC_REPOS="$PC_REPOS ${O[$((i + 1))]:-}"; i=$((i + 2)) ;;
      -r*) PC_REPOS="$PC_REPOS ${O[$i]#-R}"; i=$((i + 1)) ;;
      --repo=*) PC_REPOS="$PC_REPOS ${O[$i]#*=}"; i=$((i + 1)) ;;
      --hostname) i=$((i + 2)) ;;
      -*) i=$((i + 1)) ;;
      *) break ;;
    esac
  done
  # Nothing after gh's flags: a $(…) or backtick may supply the subcommand (the
  # tokenizer cut it off), so it cannot be read (the fix-only check on 08881ca).
  [ "$i" -lt "$n" ] || { case $CMD in *'$('*|*'`'*) pc_hit "$ow with no subcommand this hook can read" ;; esac; return 0; }
  sub=${L[$i]}
  if [ -z "$sub" ]; then case $CMD in *'$('*|*'`'*) pc_hit "$ow with no subcommand this hook can read" ;; esac; return 0; fi
  case $sub in *'$'*|*'`'*|*[{}*?[]*) pc_hit "$ow ${O[$i]} (a subcommand this hook cannot read)"; return 0 ;; esac
  case $sub in
    pr)
      for ((k = i + 1; k < n; k++)); do
        case ${L[$k]} in
          -r|--repo) PC_REPOS="$PC_REPOS ${O[$((k + 1))]:-}"; k=$((k + 1)) ;;
          -*) ;;
          create|new) pc_hit "gh pr ${L[$k]}"; act=1; break ;;
          # an empty word where the action goes: a substitution inside quotes
          # cut it off (`gh pr "$(printf create)"`)
          '') case $CMD in *'$('*|*'`'*) pc_hit "gh pr with no action this hook can read" ;; esac; return 0 ;;
          *'$'*|*'`'*|*[{}*?[]*) pc_hit "gh pr ${O[$k]} (a subcommand this hook cannot read)"; return 0 ;;
          *) return 0 ;;
        esac
      done
      # `gh pr "$(printf create)"`: the action was cut off by a substitution.
      # (this command's own action, never an earlier command's hit)
      [ "$act" = 1 ] || { case $CMD in *'$('*|*'`'*) pc_hit "gh pr with no action this hook can read" ;; esac; return 0; }
      # Short flags are case-sensitive, as gh reads them: -B base, -H head,
      # -R repo, while -b is --body, -h --help and -r --reviewer. A short
      # flag may carry its value attached (-Hfeat, -H=feat) or end a cluster
      # of booleans (-dHfeat); fix-only check 8 found -Hunreviewed unread.
      for ((k = i + 1; k < n; k++)); do
        v=${O[$k]}
        case $v in
          --base) tb=${O[$((k + 1))]:-}; k=$((k + 1)) ;;
          --base=*) tb=${v#*=} ;;
          --head) th=${O[$((k + 1))]:-}; k=$((k + 1)) ;;
          --head=*) th=${v#*=} ;;
          --repo) PC_REPOS="$PC_REPOS ${O[$((k + 1))]:-}"; k=$((k + 1)) ;;
          --repo=*) PC_REPOS="$PC_REPOS ${v#*=}" ;;
          --*|-) ;;
          -?*)
            pc_cluster "$v" dfwe || continue
            [ -n "$PC_CV" ] || { PC_CV=${O[$((k + 1))]:-}; k=$((k + 1)); }
            case $PC_CF in
              B) tb=$PC_CV ;;
              H) th=$PC_CV ;;
              R) PC_REPOS="$PC_REPOS $PC_CV" ;;
            esac ;;
        esac
      done
      pc_target "$th" "$tb" ;;
    api)
      for ((k = i + 1; k < n; k++)); do case ${L[$k]} in *createpullrequest*) pc_hit 'gh api graphql createPullRequest' ;; esac; done
      # xp: an expansion this hook cannot read among the arguments (fix-only
      # check 7: `opt=--input; gh api graphql $opt mutation.json` hid --input).
      # Any word with $ or a backtick counts, except a QUOTED value of a flag
      # that takes one (-H, -q, -t, …): quoted, it cannot become a flag.
      local gq=0 opaque=0 xp=0
      for ((k = i + 1; k < n; k++)); do
        v=${L[$k]}
        case $v in
          -h|--header|-q|--jq|-t|--template|--cache|-p|--preview|--hostname)
            case ${L[$((k + 1))]:-} in *'$'*|*'`'*) [ "${Q[$((k + 1))]:-0}" = 1 ] || xp=1 ;; esac ;;
          *'$'*|*'`'*) xp=1 ;;
        esac
        # A short-flag cluster longer than one letter (-fhead=x, -iFhead=x,
        # -XPOST): read it as gh does, value attached or in the next word.
        case ${O[$k]} in
          --*|-|-?) ;;
          -*)
            pc_cluster "${O[$k]}" i || continue
            [ -n "$PC_CV" ] || { PC_CV=${O[$((k + 1))]:-}; k=$((k + 1)); }
            case $PC_CF in
              f|F) fields=1; pc_field "$PC_CV" ;;
              X|x) m=$PC_CV ;;
            esac
            continue ;;
        esac
        case $v in
          -x|--method) m=${L[$((k + 1))]:-}; k=$((k + 1)) ;;
          -x*) m=${v#-x} ;;
          --method=*) m=${v#--method=} ;;
          -f|--field|--raw-field)
            fields=1; pc_field "${O[$((k + 1))]:-}"; k=$((k + 1)) ;;
          --field=*|--raw-field=*) fields=1; pc_field "${O[$k]#*=}" ;;
          --input) fields=1; opaque=1; k=$((k + 1)) ;;
          --input=*) fields=1; opaque=1 ;;
          -h|--header|-q|--jq|-t|--template|--cache|-p|--preview|--hostname) k=$((k + 1)) ;;
          -*) ;;
          *) [ -z "$ep" ] && ep=${O[$k]} ;;
        esac
      done
      m=$(printf '%s' "$m" | tr '[:lower:]' '[:upper:]')
      [ -n "$m" ] || { [ "$fields" = 1 ] && m=POST; }
      ep=${ep#/}; ep=${ep%%[?#]*}
      case $(printf '%s' "$ep" | tr '[:upper:]' '[:lower:]') in graphql|*/graphql) gq=1 ;; esac
      if [ "$gq" = 1 ] && [ "$opaque" = 1 ]; then pc_hit 'gh api graphql with a query from a file (this hook cannot read it)'
      elif [ "$gq" = 1 ] && [ "$xp" = 1 ]; then pc_hit 'gh api graphql with an argument this hook cannot read (an expansion)'; fi
      case "$ep $m" in *'$'*|*'`'*|*[{}*?[]*) if [ "$fields" = 1 ] || [ -n "$m" ]; then pc_hit "gh api $ep (an endpoint or method this hook cannot read)"; fi ;; esac
      if [ -z "$ep" ] && { [ "$fields" = 1 ] || [ -n "$m" ]; }; then pc_hit 'gh api with no endpoint this hook can read'; fi
      if [ "$m" = POST ] && printf '%s' "$ep" | grep -Eiq '^repos/[^/]+/[^/]+/pulls/?$'; then
        pc_hit "gh api POST $ep"; pc_target "$th" "$tb"
        v=${ep#*/}; PC_REPOS="$PC_REPOS ${v%/pulls*}"
      fi ;;
    issue|repo|run|workflow|auth|release|gist|browse|search|status|label|secret|variable|cache|codespace|extension|ext|config|completion|help|project|ruleset|attestation|org|ssh-key|gpg-key|alias|version|copilot|agent-task|preview|accessibility|licenses) ;;
    *) pc_gh_alias "${O[$i]}" "${L[*]:$((i + 1))}" && pc_hit "gh ${O[$i]} (an alias that opens a PR)" ;;
  esac
  return 0
}

# pc_scan <text> [depth] — every simple command in <text>; sets PC_HIT.
PC_DEPTH=0; PC_PAIR=0
pc_scan() {
  local text="$1" seg d=${2:-0} od=$PC_DEPTH
  local -a ws
  [ "$d" -le 4 ] || { pc_hit 'nesting too deep to read'; return 0; }
  PC_DEPTH=$d
  while IFS= read -r seg; do
    [ -n "$seg" ] || continue
    PC_NSEG=$((PC_NSEG + 1))
    # 1.1 (#708): a substitution in an unquoted heredoc body (pc_segments' hsubs).
    case $seg in
      $'\006') pc_hit 'more command substitutions in an unquoted heredoc than this hook reads'; continue ;;
      $'\007') pc_hit 'a heredoc or here-string body, or a ${…} / $((…)) span, that names a PR create (fail-closed on any mention, #709; pass prose with --body-file <file>)'; continue ;;
      $'\004'*) seg=${seg#?}; pc_scan "${seg//$'\005'/$'\n'}" $((d + 1)); continue ;;
    esac
    IFS=$'\037' read -r -a ws <<< "$seg"
    ws=("${ws[@]//$'\005'/$'\n'}")   # a quoted word's own newlines (pc_segments' fw)
    pc_words "${ws[@]}"
  done <<EOF
$(pc_segments "$text")
EOF
  PC_DEPTH=$od
}

pc_scan "$CMD" 0
[ "$PC_INTERP" = 1 ] && pc_prwords && pc_hit 'an interpreter running code this hook cannot read (inline -c/-e code, a heredoc or a script file) on a line that names a PR command'
[ -n "$PC_HIT" ] || allow

# ── the verdict ─────────────────────────────────────────────────────────────
CWD=$(hook_json_top "$RAW" cwd 2>/dev/null) || CWD=''
[ -n "$CWD" ] && [ -d "$CWD" ] || CWD=$PWD
DIFF_HARD='--text --no-renames --no-color --no-textconv --no-ext-diff --ignore-submodules=none --submodule=short'
G() { git -C "$CWD" "$@"; }
HEAD_SHA=''; BASE_REF=''; MB=''
# THE PR SLOT (1.2, LCX 2.0q, #699). Read once, here, before anything can refuse:
# whether this project is SHARED decides what the owner override may skip. The
# conf comes from origin's default branch (lib-pr-slot.sh prslot_conf), never the
# branch being opened, which could otherwise delete itself out of the line.
SLOT_MODE=missing; SLOT_ERR=''; SLOT_REF=''; PC_PHASE=resolve; PC_OVR=0; OKRUN=''
# The verdict-carry lib (1.4, #800 PR A); optional: without it covers() has no
# clean-merge rule and is exactly what it was before.
[ -n "$HOOK_DIR" ] && [ -r "$HOOK_DIR/lib-verdict-carry.sh" ] && . "$HOOK_DIR/lib-verdict-carry.sh" 2>/dev/null
# 1.10 (#897): unset first, so only the lib's own answer is read below, never a
# value the environment carried in.
unset PRSLOT_MERGE_MODE PRSLOT_CONF_FILE
if [ -n "$HOOK_DIR" ] && [ -r "$HOOK_DIR/lib-pr-slot.sh" ] && . "$HOOK_DIR/lib-pr-slot.sh" 2>/dev/null \
   && declare -F prslot_conf >/dev/null 2>&1; then
  prslot_conf "$CWD"; SLOT_MODE=${PRSLOT_MODE:-bad}; SLOT_ERR=${PRSLOT_CONF_ERR:-}; SLOT_REF=${PRSLOT_CONF_REF:-}; SLOT_FILE=${PRSLOT_CONF_FILE:-.claude/pr-slot.conf}
  # 1.10 (#897): A LIB TOO OLD TO READ merge-mode.conf IS NOT mode=off. A pre-1.3
  # lib reads only the legacy .claude/pr-slot.conf and never sets
  # PRSLOT_MERGE_MODE. Beside this gate (a partial vend), a default branch that
  # carries .claude/merge-mode.conf read as "no conf": no slot, no word. The file
  # may say slot or queue, and this lib cannot tell. So an old lib refuses
  # (BAD_CONF) until the lib is vended, whatever conf the project has: the merge
  # gate's rule for the same skew (#890). This widens nothing. Under `set -u` the
  # gate already died on the old lib's unset PRSLOT_CONF_FILE and refused every PR;
  # the one way through was an EXPORTED PRSLOT_CONF_FILE, which the unset above
  # closes. What changes is that the refusal now says what to do.
  if [ -z "${PRSLOT_MERGE_MODE:-}" ]; then
    SLOT_MODE=bad; SLOT_FILE=.claude/merge-mode.conf
    SLOT_ERR=".claude/hooks/lib-pr-slot.sh (${PRSLOT_LIB_VERSION:-version unknown}) is older than 1.3 and cannot read .claude/merge-mode.conf, so the merge mode is unknown (vend lib-pr-slot.sh)"
  fi
else
  # No lib: refuse when ANY default-branch candidate carries a conf (it may say shared).
  # Each `<sha>:<path>` read is excluded from MSYS argument conversion (#908's class):
  # a read Git Bash rewrote would fail, and the conf would read as absent.
  SLOT_FILE=.claude/merge-mode.conf
  for _r in refs/remotes/origin/HEAD refs/remotes/origin/main refs/remotes/origin/master; do
    for _cf in .claude/merge-mode.conf .claude/pr-slot.conf; do
      _s=$(G rev-parse -q --verify "$_r^{commit}" 2>/dev/null) && MSYS2_ARG_CONV_EXCL="$_s:" G cat-file -e "$_s:$_cf" 2>/dev/null && { SLOT_MODE=bad; SLOT_FILE=$_cf; SLOT_ERR="the project has $_cf but .claude/hooks/lib-pr-slot.sh is missing (vend it)"; break 2; }
    done
  done
fi
# 1.5 (#800): the merge MODE, not only the slot. mode=off (solo, or no file) and
# mode=queue (GitHub's merge queue) open a PR with the verdict check alone: the
# queue serialises at merge time, on GitHub, so there is no line to hold here.
# Only mode=slot (legacy shared) keeps the slot checks below. Every slot check
# tests SLOT_MODE = shared, so queue and off skip them by construction.
case $SLOT_MODE in solo|missing|off|queue) SLOT_NOSLOT=1 ;; *) SLOT_NOSLOT=0 ;; esac
refuse_or_override() {
  local sid out rc
  [ "$VERDICT_ONLY" = 1 ] && { echo "$1" >&2; trap - EXIT; exit 1; }
  sid=$(hook_json_top "$RAW" session_id 2>/dev/null) || sid=''
  if [ -n "$HOOK_DIR" ] && [ -r "$HOOK_DIR/declaration.sh" ]; then
    out=$(bash "$HOOK_DIR/declaration.sh" check --session "$sid" --dir "$CWD" 2>&1); rc=$?
    if [ "$rc" -eq 0 ] && printf '%s\n' "$out" | tr -d '\r' | grep -qx 'declared=yes' \
       && printf '%s\n' "$out" | tr -d '\r' | grep -qx 'source=own'; then
      # In a SHARED project the override waives the VERDICT only (Charles, G1
      # 2026-11-17): the slot check still runs, so it needs a resolved target.
      # A resolution failure there cannot be overridden; a verdict failure can.
      if [ "$SLOT_NOSLOT" = 1 ]; then
        echo "[pr-create-gate] OWNER OVERRIDE (#420): $PC_WHAT opens a PR with no saved codex verdict ($1), on the human's own declaration in this session. Record it in the PR's §14 file." >&2
        allow
      elif [ "$PC_PHASE" = verdict ]; then
        echo "[pr-create-gate] OWNER OVERRIDE (#420): no saved codex verdict ($1), waived on the human's own declaration in this session. The PR slot is still checked (#699). Record it in the PR's §14 file." >&2
        PC_OVR=1; return 0
      fi
    fi
  fi
  cat >&2 <<EOF
BLOCKED: '$PC_WHAT' would open a pull request before the codex review ran (#664, #420).
  $1
The order: run /codex-review on the LOCAL branch (target range:origin/<base>...HEAD)
in this checkout; the run saves its own block to <git dir>/lettuce (its result's
verdictFile; codex-review.js 2.5, #717). Fix any Critical/High (then a fix-only
check with the full round's fixOnlyArgs, which saves itself beside it), merge the
base in, push, and open the PR, as ONE plain command run in the branch's own
checkout. Post the saved block(s) unchanged as their own comments. If a run says
verdictFile.saved: false, re-run its verdictFile.command; never hand-write the file.
A docs- or UI-only diff (rigor none, not AUTH-CRITICAL) owes no review and is not
refused. Neither is a pure canon vend (class vend: the commit scripts/vend.sh
builds, every changed file canon's blob at canon main's tip, checked against the
canon clone in CODEX_LOCAL_CLONE), with nothing else on top of it; where the
merge queue is set up, vend.sh opens that PR itself. The owner can override: only the human's own '@declare <mode>' typed
in this session does.
EOF
  # 1.3 (#735): an interpreter fed from stdin is refused because this hook cannot
  # see the code, not because it was read as a PR command. Say so, and say how
  # to run the same read without the refusal.
  [ "${PC_OPAQUE:-0}" = 1 ] && echo "Not opening a PR? This interpreter reads its code from stdin, which the hook cannot see, so it cannot rule out a PR command in it. To read a file, use the Read tool or jq; to run code, pass it inline (python -c, node -e) or as a script file, either of which is allowed when the line names no PR command." >&2
  [ "$SLOT_MODE" = shared ] && [ "$PC_PHASE" != verdict ] && echo "This project shares a PR slot (#699): the override waives the verdict only, and the slot cannot be checked for a target this hook could not resolve." >&2
  [ "$SLOT_MODE" = bad ] && echo "Merge-mode config: $SLOT_ERR (${SLOT_REF:-the default branch}:$SLOT_FILE)." >&2
  trap - EXIT; exit 2
}
# slot_refuse <CODE> <why> [next] — a PR-slot refusal. The owner's @declare does
# not waive it; jumping the line is a visible `OVERRIDE next=<branch> <reason>`
# comment in the ledger, then `scripts/pr-slot.sh claim`.
slot_refuse() {
  [ "$VERDICT_ONLY" = 1 ] && { echo "$2" >&2; trap - EXIT; exit 1; }
  cat >&2 <<EOF
BLOCKED [$1]: '$PC_WHAT' would open a pull request without holding the project's PR slot (#699).
  $2
One open PR per project, across both developers: a finished branch waits in the
line and opens its PR only when it holds the slot (patterns/conductor-mesh.md §10).
  ledger: ${SLOT_URL:-the PR SLOT issue}
  next:   ${3:-bash scripts/pr-slot.sh ready}
The owner's @declare does not skip the line; an 'OVERRIDE next=<branch> <reason>'
comment in the ledger does, visibly to both developers.
EOF
  trap - EXIT; exit 2
}
# 1.2 (codex full round cxr-263a05af, a security High; fix-only check 1
# cxr-6b4959e2 verified that a denylist of ledger-writing words could not close
# it): the hook reads the slot BEFORE the command runs, so ANY other command on
# the line (a ledger write by any spelling: curl, a script, a variable, a $(…) in
# an argument) runs after the read and before the PR opens. In a shared project
# the PR create must therefore be the ONLY simple command the scanner finds, at
# every depth, and no interpreter may read a script. Stated cost: no
# --title "$(…)"; pass literal text or --body-file. The named forms keep their
# own, clearer refusal below.
if [ "$SLOT_MODE" = shared ] && [ "$VERDICT_ONLY" = 0 ] && { [ "$PC_NSEG" -ne 1 ] || [ "$PC_INTERP" = 1 ]; }; then
  case $(printf '%s' "$CMD" | tr 'A-Z' 'a-z') in
    *pr-slot*|*'issue comment'*|*'issue edit'*|*'issue create'*|*'issues/'*) ;;
    *) slot_refuse ONE_COMMAND "in a project that shares a PR slot, the PR create must be the only command on its line (this one runs $PC_NSEG); anything else would run after the hook read the slot and before the PR opens" "run 'gh pr create …' on its own, with a literal --title and --body-file instead of \$(…)" ;;
  esac
fi
if [ "$SLOT_MODE" = shared ] && [ "$VERDICT_ONLY" = 0 ]; then
  _lc=$(printf '%s' "$CMD" | tr 'A-Z' 'a-z'); _lc=${_lc//\\/}; _lc=${_lc//\'/}; _lc=${_lc//\"/}
  case $_lc in
    *pr-slot*|*'issue comment'*|*'issue edit'*|*'issue create'*|*'issues/'*)
      slot_refuse LEDGER_IN_COMMAND "this command also changes the PR SLOT ledger (scripts/pr-slot.sh, gh issue comment/edit/create, or an issues/ API call), and the hook reads the slot before the command runs" "run the ledger step as its own command, then 'gh pr create' as its own command" ;;
  esac
fi
[ "$SLOT_MODE" = bad ] && [ "$VERDICT_ONLY" = 0 ] && slot_refuse BAD_CONF "${SLOT_REF:-the default branch}:$SLOT_FILE: $SLOT_ERR" "fix $SLOT_FILE on the default branch (mode=off, mode=queue repo=<owner>/<repo> version=2, or the deprecated mode=slot repo=<owner>/<repo> issue=<N> version=2)"

G rev-parse --git-dir >/dev/null 2>&1 || refuse_or_override "the working directory $CWD is not a git checkout, so the branch's review cannot be checked"
# WHICH REPOSITORY (codex on the 2.0k full round). The verdict is read from the
# checkout the session is in, so the PR must open from it: no cd/pushd in the
# command, and every repository it names (-R, --repo, GH_REPO, an api endpoint,
# a fork's owner: in --head) must be this checkout's origin.
[ "$PC_CD" = 0 ] || refuse_or_override "the command changes directory (cd, pushd, Push-Location, Set-Location, or git's GIT_DIR / GIT_WORK_TREE), so the repository it opens a PR in is not the checkout this hook reads; run it on its own, from that checkout"
# slug_of <url|host/o/r|o/r|scp form|api url> -> host/owner/repo, lowercase; a bare
# owner/repo is github.com's, api.github.com is github.com, an api URL's repo is
# the one after /repos/. The host is kept: evil.example/acme/widget is not
# github.com/acme/widget (the fix-only check on c2e2447).
slug_of() {
  printf '%s' "$1" | tr -d '\r' | tr '[:upper:]' '[:lower:]' | awk '{
    s = $0; sub(/^[a-z][a-z0-9+.-]*:\/\//, "", s); sub(/^[^@\/]*@/, "", s); sub(/\.git\/?$/, "", s); sub(/\/+$/, "", s)
    if (s !~ /\//) { print ""; exit }
    n = split(s, P, "/")
    if (P[1] ~ /:/) { h = P[1]; sub(/:.*/, "", h); o = P[1]; sub(/^[^:]*:/, "", o); print h "/" o "/" P[2]; exit }
    if (n == 2) { print "github.com/" P[1] "/" P[2]; exit }
    h = P[1]; if (h == "api.github.com") h = "github.com"
    for (i = 2; i + 2 <= n; i++) if (P[i] == "repos") { print h "/" P[i + 1] "/" P[i + 2]; exit }
    print h "/" P[n - 1] "/" P[n] }'
}
ORIGIN=$(slug_of "$(G remote get-url origin 2>/dev/null)")
[ -n "${GH_REPO:-}" ] && PC_REPOS="$PC_REPOS $GH_REPO"
for _r in $PC_REPOS; do
  _s=$(slug_of "$_r")
  [ -n "$ORIGIN" ] && [ "$_s" = "$ORIGIN" ] || refuse_or_override "the command opens the PR in '$_r', not this checkout's origin (${ORIGIN:-unknown}), so this checkout's review says nothing about it"
done
PC_BASE=''; PC_HEADREF=''
# pc_resolve <head> <base> — one PR command's target: sets BR, HEADS, PC_BASE and
# BASE_REF, or refuses.
pc_resolve() {
  PC_HEADREF=$1; PC_BASE=$2
  case $PC_HEADREF in
    *:*) _o=$(printf '%s' "${PC_HEADREF%%:*}" | tr '[:upper:]' '[:lower:]')
         _oo=${ORIGIN#*/}; [ -n "$ORIGIN" ] && [ "$_o" = "${_oo%%/*}" ] || refuse_or_override "--head '$PC_HEADREF' names another owner's branch, which this checkout's review does not cover"
         PC_HEADREF=${PC_HEADREF#*:} ;;
  esac
  # WHICH HEAD. The PR opens at the branch GitHub has, so both the local branch
  # and its remote-tracking copy (when there is one) must be covered.
  if [ -n "$PC_HEADREF" ]; then BR=$PC_HEADREF; else BR=$(G symbolic-ref -q --short HEAD 2>/dev/null) || BR=''; fi
  case $BR in -*|*[!A-Za-z0-9._/-]*) refuse_or_override "the head branch '$BR' is not a branch name this hook can read" ;; esac
  HEADS=''
  if [ -n "$BR" ]; then
    _l=$(G rev-parse -q --verify "refs/heads/$BR^{commit}" 2>/dev/null) && HEADS="$HEADS $_l"
    _t=$(G rev-parse -q --verify "refs/remotes/origin/$BR^{commit}" 2>/dev/null) && HEADS="$HEADS $_t"
  else
    _l=$(G rev-parse -q --verify 'HEAD^{commit}' 2>/dev/null) && HEADS="$HEADS $_l"
  fi
  HEADS=$(printf '%s\n' $HEADS | tr 'A-F' 'a-f' | sort -u | tr '\n' ' ')
  [ -n "${HEADS// /}" ] || refuse_or_override "the head branch '${BR:-HEAD}' does not resolve to a commit here"
  # No base named: gh takes the branch's gh-merge-base setting first, then the
  # repository's default branch (the class audit after fix-only check 8).
  if [ -z "$PC_BASE" ] && [ -n "$BR" ]; then
    PC_BASE=$(G config --get "branch.$BR.gh-merge-base" 2>/dev/null) || PC_BASE=''
    PC_BASE=${PC_BASE#refs/heads/}
  fi
  if [ -z "$PC_BASE" ]; then
    # 1.10 (#898): with no origin/HEAD, the default branch the lib resolved (it asks
    # the remote when neither main nor master is here) before the old guess, main.
    PC_BASE=$(G symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null) && PC_BASE=${PC_BASE#origin/} || { PC_BASE=${SLOT_REF#origin/}; PC_BASE=${PC_BASE:-main}; }
  fi
  case $PC_BASE in ''|-*|*[!A-Za-z0-9._/-]*) refuse_or_override "the base '$PC_BASE' is not a branch name this hook can read" ;; esac
  # The base is origin's branch only: a local branch of the same name could carry
  # any router (codex on the 2.0k full round).
  G rev-parse -q --verify "refs/remotes/origin/$PC_BASE^{commit}" >/dev/null 2>&1 \
    || refuse_or_override "the base 'origin/$PC_BASE' does not resolve here (git fetch origin $PC_BASE)"
  BASE_REF="refs/remotes/origin/$PC_BASE"
}

# EXEMPT: an EMPTY change (1.10, #853). pc_empty <merge-base> <head> -> 0 only
# when the head brings commits and EVERY one of them has the merge-base's tree.
# The case it exists for: the back-merge after a promotion (the default branch
# merged into the test branch that is already inside it). The PR has commits and
# no diff, /codex-review has nothing to read (codex: false), and until 1.10 no
# verdict could be saved for it, so the PR could not open and, through
# --verdict-only, the branch could not take the slot either.
# WHY NOT "the diff is empty". `git merge -s ours <default>` also leaves an empty
# diff, while recording the default branch's commits as merged: the next
# promotion would then quietly drop them. So an empty diff is not the test. Every
# commit the PR brings (merge-base..head) must have the merge-base's own tree:
# nothing was added at any point, so nothing was discarded either. A change and
# its revert are two commits with a different tree between them: not exempt.
# A head with no commit of its own is not exempt (there is no PR to open). A
# shallow clone can cut the commit list short, so nothing is exempt there.
# Replacement refs and grafts are already off for every git call in this process.
PC_EMPTY=0
pc_empty() {
  local mt ts
  [ "$(G rev-parse --is-shallow-repository 2>/dev/null)" = false ] || return 1   # pc_empty
  mt=$(G rev-parse -q --verify "$1^{tree}" 2>/dev/null) && [ -n "$mt" ] || return 1
  ts=$(G log --no-show-signature --format=%T "$1..$2" -- 2>/dev/null) || return 1
  [ "$(printf '%s\n' "$ts" | sort -u)" = "$mt" ]
}

# EXEMPT: docs/UI-only, by the merge-base's own router and tables (#324, #398).
pc_exempt() { # pc_exempt <head sha>
  local t rc j mb
  mb=$(G merge-base "$BASE_REF" "$1" 2>/dev/null) && [ -n "$mb" ] || return 1
  t=$(mktemp -d 2>/dev/null) || return 1
  if G show "$mb:.claude/hooks/route-from-diff.sh" > "$t/r.sh" 2>/dev/null \
     && G show "$mb:.claude/hooks/route-table.tsv" > "$t/t.tsv" 2>/dev/null; then
    if G cat-file -e "$mb:.claude/route-table.local.tsv" 2>/dev/null; then G show "$mb:.claude/route-table.local.tsv" > "$t/l.tsv" 2>/dev/null || { rm -rf "$t"; return 1; }
    else : > "$t/l.tsv"; fi
    # shellcheck disable=SC2086
    if G diff $DIFF_HARD "$mb" "$1" > "$t/d" 2>/dev/null \
       && G -c core.quotepath=false diff --name-only --no-renames --no-ext-diff --ignore-submodules=none "$mb" "$1" > "$t/n" 2>/dev/null; then
      # 1.10 (#853): both diffs ran and neither holds anything. The router has no
      # path to derive from, so the question is pc_empty's, not the route table's.
      if [ ! -s "$t/n" ] && [ ! -s "$t/d" ]; then
        rm -rf "$t"
        pc_empty "$mb" "$1" && { PC_EMPTY=1; return 0; }
        return 1
      fi
    else
      rm -rf "$t"; return 1
    fi
    if [ -s "$t/n" ] && ! grep -q '^"' "$t/n"; then
      j=$(ROUTE_DIFF_FILE="$t/d" ROUTE_TABLE="$t/t.tsv" ROUTE_TABLE_LOCAL="$t/l.tsv" bash "$t/r.sh" --stdin < "$t/n" 2>/dev/null); rc=$?
      rm -rf "$t"
      [ "$rc" -eq 0 ] || return 1
      j=$(printf '%s' "$j" | tr -d '\r\n')
      case $j in *'"unresolved":true'*) return 1 ;; esac
      case $j in *'"rigor":"none"'*) ;; *) return 1 ;; esac
      case $j in *'"auth_critical":false'*) return 0 ;; esac
      return 1
    fi
  fi
  rm -rf "$t"; return 1
}

# The loader below is the fifth byte-identical copy (1.8, #940; its first line
# names the four that carried it before this one). vend-class.test.sh T6 pins all
# five, and mutants-vend-class.sh mutates all five together.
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

# EXEMPT: class vend (1.8, #940). pc_vend <head sha> -> 0 only when the trusted
# classifier affirms that merge-base..head is a whole, pure vend of canon main's
# tip. PC_VEND_LINE then says which canon commit and how many files. On 1 with
# PC_VEND_WHY set, the head changed the vend record and still is not the class:
# the refusal prints it. On 1 with PC_VEND_WHY empty the head is an ordinary PR.
PC_VEND_WHY=''; PC_VEND_LINE=''
pc_vend() {
  local mb a b
  PC_VEND_LINE=''
  mb=$(G merge-base "$BASE_REF" "$1" 2>/dev/null) && [ -n "$mb" ] || return 1
  # Cheap first, and local only: a vend always rewrites its record (the canon-sha
  # line at least), so a head whose record is the merge base's is an ordinary PR,
  # decided with no clone read and no fetch.
  a=$(G ls-tree --full-tree "$mb" -- .claude/vend-record.tsv 2>/dev/null)
  b=$(G ls-tree --full-tree "$1" -- .claude/vend-record.tsv 2>/dev/null)
  [ -n "$b" ] && [ "$a" != "$b" ] || return 1
  [ -n "${CODEX_LOCAL_CLONE:-}" ] || { PC_VEND_WHY="CODEX_LOCAL_CLONE is not set, so no canon clone anchors the blobs"; return 1; }
  if vend_class_trusted "$CWD" "$mb" "$1" "$CODEX_LOCAL_CLONE"; then
    PC_VEND_LINE="canon ${VEND_CANON_SHA:0:12}, $VEND_N file(s)"; return 0
  fi
  PC_VEND_WHY=${VEND_WHY:-the trusted classifier did not affirm the class}
  return 1
}

# THE SAVED BLOCKS: <git dir>/lettuce and, in a worktree, <common dir>/lettuce.
# A block counts only in the EXACT shape codex-review.js emits (1.4–1.8's field
# set, or 1.9's), with its executor line and a run id; anything else in the file,
# or a hand-assembled layout, is skipped. A writer who types the exact shape still
# passes: the merge gate's #528 residual, at the same trust level.
GD=$(G rev-parse --absolute-git-dir 2>/dev/null) || GD=''
CD=$(G rev-parse --git-common-dir 2>/dev/null) || CD=''
case $CD in ''|/*|[A-Za-z]:*) ;; *) CD="$CWD/$CD" ;; esac
EV_14='route codex critical high verifiers effort security_review executor run targetSHA verdict'
EV_19='route codex critical high verifiers effort security_review executor run mode reviewed-from full-run resolves findings-digest targetSHA verdict'
# 1.7 (#868): codex-review.js 2.6's fix-only check after a base merge adds ONE line,
# `merged-base: <id>` (the base commit its interdiff excludes up to), before
# targetSHA. head_ok checks that id is on the PR's base (fix-only check 2 on #868).
EV_26='route codex critical high verifiers effort security_review executor run mode reviewed-from full-run resolves findings-digest merged-base targetSHA verdict'
V_FILE=(); V_MODE=(); V_SHA=(); V_RUN=(); V_FROM=(); V_FR=(); V_RES=(); V_OK=(); V_CH=(); V_FD=(); V_CX=(); V_MB=()
# fld <block> <field> — the value of the FIRST line that is exactly `<field>: <one
# word>`, or nothing. 1.10 (#942): read in bash. It was `printf | sed -nE | head
# -1`, three processes a call and about eighteen calls a saved block: measured on
# Windows with 98 saved blocks, 96 seconds for one --verdict-only, nearly all of
# it here. The rule is the same one (the same POSIX class, anchored at both ends,
# first match wins); which blocks count is unchanged.
fld() {
  local _l _re="^$2: ([^[:space:]]+)\$"
  while IFS= read -r _l; do
    [[ $_l =~ $_re ]] && { printf '%s\n' "${BASH_REMATCH[1]}"; return 0; }
  done <<EOF_FLD
$1
EOF_FLD
  return 0
}
for _d in "$GD/lettuce" "$CD/lettuce"; do
  [ -d "$_d" ] || continue
  for _f in "$_d"/codex-verdict-*.txt; do
    [ -f "$_f" ] || continue
    case " ${V_FILE[*]:-} " in *" $_f "*) continue ;; esac
    _b=$(tr -d '\r' < "$_f" | awk '
      /^[[:space:]]*$/ && !open { next }
      !open { if ($0 ~ /^<!-- CODEX-VERDICT v[0-9]+[[:space:]]*$/) { open = 1; next } bad = 1; exit }
      done { if ($0 !~ /^[[:space:]]*$/) bad = 1; next }
      /^-->[[:space:]]*$/ { done = 1; next }
      { body = body $0 "\n" }
      END { if (!bad && done) printf "%s", body }')
    [ -n "$_b" ] || continue
    _keys=$(printf '%s' "$_b" | sed 's/:.*//' | tr '\n' ' ' | sed 's/ $//')
    case $_keys in "$EV_14"|"$EV_19") ;; "$EV_26") [ "$(fld "$_b" mode)" = fix-only ] || continue ;; *) continue ;; esac
    printf '%s\n' "$_b" | grep -Eq '^executor: codex-review\.js (1\.([4-9]|[1-9][0-9]+)|[2-9]\.[0-9]+|[1-9][0-9]+\.[0-9]+)(\.[0-9]+)?$' || continue
    printf '%s' "$(fld "$_b" run)" | grep -Eq '^cxr-[0-9a-f]{8,64}$' || continue
    _sha=$(fld "$_b" targetSHA)
    printf '%s' "$_sha" | grep -Eq '^([0-9a-f]{40}|[0-9a-f]{64})$' || continue
    _ok=0
    [ "$(fld "$_b" codex)" = true ] && [ "$(fld "$_b" critical)" = 0 ] && [ "$(fld "$_b" high)" = 0 ] && [ "$(fld "$_b" verdict)" = PASS ] && _ok=1
    _c=$(fld "$_b" critical); _h=$(fld "$_b" high)
    case $_c in ''|*[!0-9]*) continue ;; esac
    case $_h in ''|*[!0-9]*) continue ;; esac
    V_FILE+=("$_f"); V_SHA+=("$_sha"); V_OK+=("$_ok"); V_MODE+=("$(fld "$_b" mode)")
    V_RUN+=("$(fld "$_b" run)"); V_FROM+=("$(fld "$_b" reviewed-from)")
    V_FR+=("$(fld "$_b" full-run)"); V_RES+=("$(fld "$_b" resolves)"); V_FD+=("$(fld "$_b" findings-digest)"); V_CX+=("$(fld "$_b" codex)")
    V_MB+=("$(fld "$_b" merged-base)")
    V_CH+=("$((10#$_c + 10#$_h))")
  done
done

# covers <sha> <head> — the review of <sha> is a review of <head>'s own change.
# It decides the verdict coverage AND both HEAD_MOVED checks.
#
# 1.4 (#800 PR A; conductor ruling 2026-12-11): THE SAME RULE AS THE MERGE GATE,
# BY CONSTRUCTION. Beyond "the same commit", covers is lib-verdict-carry.sh
# vc_carry, the function admin-merge-gate.sh's no_delta_carry runs: the routing
# rules did not move, and the own diff is byte-identical, or a pure merge update
# with the same patch-id, or a clean merge that moved only records-only context.
# The two gates can no longer disagree. 1.3 (#766) carried more here: a CODE file
# whose context moved in a hand-resolved base merge (lib-pr-slot.sh
# prslot_same_change, liquid-referrals RPT-6), which the merge gate refused (UC3),
# so a PR could open on a review the merge would later reject. That rule now only
# serves the slot ledger's own claim (pr-slot.sh). Without lib-verdict-carry.sh
# vc_carry is rc 127: no cover (fail closed).
#
# One cheap test goes first: every rule needs the two OWN changed-path lists to be
# the same set (a byte- or patch-id-equal diff names the same files, and
# vc_clean_merge refuses a path whose own diff exists on one side only). The lib's
# per-sha cache (lib-pr-slot.sh prslot__sha) holds both lists, read once per run,
# so a saved verdict for another change costs no further git call (#776's budget,
# pr-slot.test.sh T2c). A list that could not be read decides nothing.
covers() {
  [ "$1" = "$2" ] && return 0
  declare -F vc_carry >/dev/null 2>&1 || return 1
  if declare -F prslot__sha >/dev/null 2>&1; then
    local fa fb
    prslot__sha "$CWD" "$BASE_REF" "$1"; fa=${PRSLOT__SF[$PRSLOT__I]}
    prslot__sha "$CWD" "$BASE_REF" "$2"; fb=${PRSLOT__SF[$PRSLOT__I]}
    case $fa in 0:*) case $fb in 0:*)
      [ "$(printf '%s\n' "${fa#0:}" | sort -u)" = "$(printf '%s\n' "${fb#0:}" | sort -u)" ] || return 1 ;;
    esac ;; esac
  fi
  vc_carry "$CWD" "$1" "$2" "$BASE_REF" 2>/dev/null
}
# head_ok <head> — 0 when <head> is exempt or a saved verdict (chain) covers it.
SEEN=''
# 1.3 (#776): a verdict whose targetSHA IS the head is tried first, so the common
# case never pays for comparing the other saved verdicts (covers is memoized per
# pair in the lib; which verdicts count is unchanged, only the order they are tried).
head_ok() {
  local h=$1 i j
  local -a ord=()
  pc_exempt "$h" && { EXEMPT_SEEN=1; OKRUN=${OKRUN:-none-owed}; return 0; }
  pc_vend "$h" && { VEND_SEEN="$VEND_SEEN; ${h:0:12} is class vend ($PC_VEND_LINE)"; OKRUN=${OKRUN:-none-owed}; return 0; }
  for ((i = 0; i < ${#V_FILE[@]}; i++)); do [ "${V_SHA[$i]}" = "$h" ] && ord+=("$i"); done
  for ((i = 0; i < ${#V_FILE[@]}; i++)); do [ "${V_SHA[$i]}" = "$h" ] || ord+=("$i"); done
  for i in ${ord[@]+"${ord[@]}"}; do
    [ "${V_OK[$i]}" = 1 ] || continue
    covers "${V_SHA[$i]}" "$h" || { SEEN="$SEEN ${V_SHA[$i]:0:12}"; continue; }
    case ${V_MODE[$i]} in
      ''|full) OKLINE="run ${V_RUN[$i]} (${V_MODE[$i]:-full}) PASS on ${V_SHA[$i]:0:12}"; OKRUN=${V_RUN[$i]}; return 0 ;;
      fix-only)
        [ "${V_FROM[$i]}" != "${V_SHA[$i]}" ] || { SEEN="$SEEN ${V_SHA[$i]:0:12}(fix-only, empty range)"; continue; }
        # 1.7 (#868): an interdiff check excluded the base's commits up to its
        # merged-base. That commit must be on the PR's base and must not hold the
        # full-round head, or the check left out code nobody reviewed.
        # "Does not hold" passes on is-ancestor's exit 1 ONLY (128, an object
        # missing, is unread), and never in a shallow clone, whose cut history
        # answers "no" falsely (the full round on #868's merged head, a Medium).
        if [ -n "${V_MB[$i]}" ]; then
          pc_holds=0
          if printf '%s' "${V_MB[$i]}" | grep -Eq '^([0-9a-f]{40}|[0-9a-f]{64})$'; then
            G merge-base --is-ancestor "${V_FROM[$i]}" "${V_MB[$i]}" 2>/dev/null || pc_holds=$?
          fi
          [ "$pc_holds" = 1 ] \
            && [ "$(G rev-parse --is-shallow-repository 2>/dev/null)" = false ] \
            && G merge-base --is-ancestor "${V_MB[$i]}" "$BASE_REF" 2>/dev/null \
            || { SEEN="$SEEN ${V_SHA[$i]:0:12}(fix-only, merged-base ${V_MB[$i]:0:12} is not on $BASE_REF)"; continue; }
        fi
        for ((j = 0; j < ${#V_FILE[@]}; j++)); do
          [ "${V_MODE[$j]}" = full ] || continue
          # 1.1 (#706; LMZ #859 /codex-review r1, a verified High): a full round in
          # which codex did not run reviewed nothing, so it anchors no fix-only
          # check.
          [ "${V_CX[$j]}" = true ] || continue
          [ "${V_SHA[$j]}" = "${V_FROM[$i]}" ] && [ "${V_RUN[$j]}" = "${V_FR[$i]}" ] || continue
          printf '%s' "${V_RES[$i]}" | grep -Eq '^[0-9]+$' || continue
          [ "${V_CH[$j]}" -le "$((10#${V_RES[$i]}))" ] || continue
          [ -n "${V_FD[$i]}" ] && [ "${V_FD[$i]}" = "${V_FD[$j]}" ] || continue
          OKLINE="full round ${V_RUN[$j]} on ${V_SHA[$j]:0:12} + a clean fix-only check ${V_RUN[$i]} on ${V_SHA[$i]:0:12}"
          OKRUN=${V_RUN[$i]}
          return 0
        done
        SEEN="$SEEN ${V_SHA[$i]:0:12}(fix-only, no saved full round with codex: true ${V_FR[$i]:-?} on ${V_FROM[$i]:0:12} with its findings-digest)" ;;
    esac
  done
  return 1
}
EXEMPT_SEEN=0; OKLINES=''; VEND_SEEN=''
# Every PR command's own target; a hit that recorded none adds the defaults.
[ "$PC_NHIT" -gt "${#PC_THEAD[@]}" ] && pc_target '' ''
# slot_check <branch> <heads> — this branch must hold the slot with a CLAIM whose
# head is each opened head or the same change (covers), and no other PR may be
# open. The ledger is read and replayed (lib-pr-slot.sh), never the issue-body
# table. Every gh call shares one 20-second deadline (OBS-339: a hook the
# harness kills on its timeout fails silently), and any read error refuses.
# 1.3 (#776): the 20 seconds start when the ledger read starts, inside slot_check.
# Set at the top level, the verdict scan that runs first spent them: a checkout
# with 31 saved verdicts took 5m49s to scan, so every ledger read was refused as
# gh exit 124 before gh ever ran.
SLOT_STATE=''; SLOT_OPEN=''; SLOT_T0=''; SLOT_URL=''; SLOT_LINES=''
slot_left() { echo $((20 - (SECONDS - SLOT_T0))); }
slot_check() {
  local br=$1 heads=$2 h hk hh nd rc o
  if [ -z "$SLOT_STATE" ]; then
    SLOT_T0=$SECONDS
    read -r SL_HOST SL_OWNER SL_REPO <<EOF
$(prslot_slug "$(G config --get remote.origin.url 2>/dev/null)")
EOF
    [ -n "${SL_REPO:-}" ] || slot_refuse GH_ERROR "origin is not a host/owner/repo remote, so the ledger cannot be read"
    SLOT_URL="https://$SL_HOST/$SL_OWNER/$SL_REPO/issues/$PRSLOT_ISSUE"
    nd=$(prslot_fetch "$SL_HOST" "$SL_OWNER" "$SL_REPO" "$PRSLOT_ISSUE" "$(slot_left)"); rc=$?
    [ "$rc" -eq 0 ] || slot_refuse GH_ERROR "could not read the ledger (gh exit $rc; 124 = the 20-second deadline)" "gh auth status, then re-run"
    SLOT_STATE=$(printf '%s' "$nd" | sed '/^$/d' | prslot_replay 2>/dev/null) && [ -n "$SLOT_STATE" ] || slot_refuse GH_ERROR "the ledger did not replay"
    [ "$(printf '%s' "$SLOT_STATE" | jq -r .protocol)" = 1 ] || slot_refuse NOT_INITIALISED "the ledger has no PROTOCOL 1 line" "bash scripts/pr-slot.sh init --issue $PRSLOT_ISSUE"
    SLOT_OPEN=$(prslot_gh "$(slot_left)" api --hostname "$SL_HOST" --paginate "repos/$SL_OWNER/$SL_REPO/pulls?state=open&per_page=100" \
                --jq '.[] | select(.user.type != "Bot") | "\(.number) \(.head.label) \(.base.ref // "-") \(.head.ref // "-") \(if (.head.repo.full_name // "") != "" and .head.repo.full_name == .base.repo.full_name then "same" else "other" end) \(.base.repo.default_branch // "-") ."' 2>/dev/null); rc=$?
    [ "$rc" -eq 0 ] || slot_refuse GH_ERROR "could not list the open PRs (gh exit $rc)" "gh auth status, then re-run"
    SLOT_LINES=$(printf '%s' "$SLOT_STATE" | jq -r '"holder: \(.holder.key // "none")\(if .frozen then " (FROZEN)" else "" end); line: \(if (.line | length) == 0 then "empty" else ([.line[] | .branch] | join(", ")) end)"')
  fi
  hk=$(printf '%s' "$SLOT_STATE" | jq -r 'if .holder.kind == "branch" then .holder.key else "" end')
  [ "$hk" = "$br" ] || slot_refuse NOT_HOLDER "'$br' does not hold the slot ($SLOT_LINES)"
  hh=$(printf '%s' "$SLOT_STATE" | jq -r .holder.head)
  # The head the branch QUEUED with, when it claimed from the line. A CLAIM may name
  # a newer head (queued=<sha>) after a base merge; the ledger cannot prove that is
  # the same change, so the gate does: the PR head must be the same change as the
  # queued head too (fix-only check 2 cxr-d99a93c2, a deferred High).
  hq=$(printf '%s' "$SLOT_STATE" | jq -r '.holder.queued // empty')
  for h in $heads; do
    covers "$hh" "$h" || slot_refuse HEAD_MOVED "the CLAIM is for ${hh:0:12}, a different change than the head ${h:0:12}" "bash scripts/pr-slot.sh status  (re-review, then release and re-queue)"
    [ -z "$hq" ] || covers "$hq" "$h" || slot_refuse HEAD_MOVED "the branch queued with ${hq:0:12}, a different change than the head ${h:0:12}; a spot in the line is for the change that queued" "bash scripts/pr-slot.sh release --ci-red, then bash scripts/pr-slot.sh ready (back of the line)"
  done
  # 1.10 (#939): A PROMOTION DOES NOT BLOCK THE BRANCH IT PROMOTES. An open PR whose
  # head is THIS PR's base branch, in this same repository, and whose base is the
  # repository's default branch, is not "the one open PR": its head is the base
  # itself, and what it carries was reviewed on the way in. Until 1.10 an open
  # promotion refused every feature PR into the test branch (canon closed #918 to
  # let two field fixes open). Each field comes from the same pulls listing
  # (base.repo.default_branch is GitHub's answer, not a guess), a missing one reads
  # as "-" and matches nothing, and the trailing "." keeps a stray CR off the last
  # field that is compared. Nothing else is exempt: not a fork's branch of the same
  # name, not a PR into another branch, not a second feature PR, not a back-merge
  # (a branch-name test would be a way round the slot). The slot itself is
  # untouched: this branch must still hold it, so the exemption only ever applies
  # to a promotion that does not hold the slot (one a human opened).
  while read -r _n o _b _hr _same _def _; do
    [ -n "$_n" ] || continue
    if [ "${_same:-}" = same ] && [ "${_def:--}" != - ] && [ "${_b:-}" = "$_def" ] && [ "${_hr:-}" = "$PC_BASE" ] && [ "$PC_BASE" != "$_def" ]; then
      echo "[pr-create-gate] PR #$_n ($o into $_b) is open and does not count against the slot: its head is this PR's base branch (#939). When this PR merges, that PR's head moves: its checks run again, and a merge pinned to its old head (--match-head-commit) fails until it is issued again." >&2
      continue
    fi
    slot_refuse OPEN_PR "PR #$_n ($o) is already open; one open PR per project, this branch's own included (a second PR into another base runs CI twice)" "wait for #$_n to merge or close (§10 2a–2d)"
  done <<EOF
$SLOT_OPEN
EOF
}
for ((_ti = 0; _ti < ${#PC_THEAD[@]}; _ti++)); do
  PC_PHASE=resolve
  pc_resolve "${PC_THEAD[$_ti]}" "${PC_TBASE[$_ti]}"
  for _h in $HEADS; do
    OKLINE=''
    PC_PHASE=verdict
    PC_VEND_WHY=''
    head_ok "$_h" || refuse_or_override "no saved CLEAN codex verdict covers the head ${_h:0:12} against $PC_BASE (well-formed saved blocks: ${#V_FILE[@]};${SEEN:- none clean})${PC_VEND_WHY:+. The head changes .claude/vend-record.tsv but is NOT class vend, so its review is owed: $PC_VEND_WHY}"
    PC_PHASE=resolve
    [ -n "$OKLINE" ] && OKLINES="$OKLINES; $OKLINE covers ${_h:0:12}"
  done
  # Docs-only is NOT exempt from the slot (Charles, G1 2026-11-17): it still opens
  # a PR and still runs CI.
  [ "$SLOT_MODE" = shared ] && [ "$VERDICT_ONLY" = 0 ] && slot_check "$BR" "$HEADS"
done
if [ "$VERDICT_ONLY" = 1 ]; then echo "verdict=${OKRUN:-none-owed}"; trap - EXIT; exit 0; fi
case $SLOT_MODE in
  shared) echo "[pr-create-gate] PR slot held by this branch ($SLOT_URL). mode=slot is DEPRECATED (#800): move to mode=queue (LiquidTeams) or mode=off." >&2 ;;
  queue) echo "[pr-create-gate] mode=queue (#800): GitHub's merge queue serialises at merge time. Once the PR is green, enqueue it with: gh pr merge <N> --auto --match-head-commit <head sha> (the head pin is required; no method flag)" >&2 ;;
  missing) echo "[pr-create-gate] no .claude/merge-mode.conf on ${SLOT_REF:-the default branch}${SLOT_ERR:+ ($SLOT_ERR)}: mode=off, no serialization (#800); merge when the review passes." >&2 ;;
esac
if [ "$PC_OVR" = 1 ]; then
  echo "[pr-create-gate] opening on the owner's override of the verdict${OKLINES:+ (verdicts on file:${OKLINES#;})}." >&2
elif [ -z "$OKLINES" ] && [ -n "$VEND_SEEN" ] && [ "$EXEMPT_SEEN" = 0 ]; then
  echo "[pr-create-gate] no codex verdict owed:${VEND_SEEN#;}: every changed file is canon's blob, reviewed in canon (#940). CI and the merge gate still apply. Opening the PR." >&2
elif [ -z "$OKLINES" ] && [ -n "$VEND_SEEN" ]; then
  echo "[pr-create-gate] no codex verdict owed:${VEND_SEEN#;} (#940); the other head derives rigor none and is not AUTH-CRITICAL (docs/UI-only, #324). Opening the PR." >&2
elif [ -z "$OKLINES" ] && [ "$PC_EMPTY" = 1 ]; then
  echo "[pr-create-gate] no codex verdict owed: the head brings no change against ${PC_BASE:-the base}: every commit it adds has the merge-base's tree (an empty back-merge, #853). Opening the PR." >&2
elif [ -z "$OKLINES" ]; then
  echo "[pr-create-gate] no codex verdict owed: the diff against ${PC_BASE:-the base} derives rigor none and is not AUTH-CRITICAL (docs/UI-only, #324). Opening the PR." >&2
else
  echo "[pr-create-gate] codex verdict on file:${OKLINES#;}. Post the saved block(s) unchanged after the PR opens." >&2
fi
allow
