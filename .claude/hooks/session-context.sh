#!/bin/bash
# Session-start context injection — git position awareness + gbrain freshness tripwire
# (gbrain-sync-automation Rule 3, enforced at the harness instead of by convention).
# SessionStart hook: stdout is added to the agent's context. Always exits 0; must be
# FAST (no network calls, no doctor runs — freshness is inferred from the nightly
# sync log's mtime).
set -u
OUT=""

BR=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo '')
if [ -n "$BR" ]; then
  DIRTY=$(git status --porcelain 2>/dev/null | wc -l | tr -d ' ')
  BEHIND=$(git rev-list --count HEAD..origin/main 2>/dev/null || echo '?')
  OUT="[hooks] git position: branch='$BR', ${DIRTY} uncommitted change(s), ${BEHIND} commit(s) behind origin/main (as of last fetch)."
  case "$BR" in
    main|master) OUT="$OUT NOTE: you are on $BR — create a task branch/worktree before making changes (worktree hygiene)." ;;
  esac
fi

# ── Enforcement-tier reachability (#181) ────────────────────────────────────
# The highest-value surface in the whole #181 change, because it fires BEFORE the
# first blocked command rather than after it, and SessionStart stdout goes into
# the agent's context — which the guards' own stderr, on the allow path, does not.
# So it carries the full repair text rather than a pointer: on a degraded machine
# the agent needs to know the state before it is stuck, not while it is.
#
# Probes by EXECUTING a parser, never `command -v` — for a present-but-unrunnable
# entry `command -v` names the path while exec returns 126 (OBS-126), and a
# Windows App-Execution-Alias python3 resolves and does nothing.
# ...AND IT MUST TRY THE SAME NAMES THE LIBRARY TRIES. This probed `python3`
# alone while hook_json_field falls through python3 -> python -> py, so on the
# exact box this text is written for (jq absent, `python3` the alias stub,
# `python` working) the guards parsed correctly and the banner still announced
# ENFORCEMENT DEGRADED. A false alarm here is not harmless: it tells an agent
# the guards have stopped inspecting, which invites working around them. The
# probe and the thing probed must name the same set.
_SC_PARSER=0
printf '{}' | jq -e . >/dev/null 2>&1 && _SC_PARSER=1
if [ "$_SC_PARSER" = 0 ]; then
  for _sc_py in python3 python py; do
    if printf '{}' | "$_sc_py" -c 'import sys,json; json.load(sys.stdin)' >/dev/null 2>&1; then
      _SC_PARSER=1; break
    fi
  done
fi
if [ "$_SC_PARSER" = 0 ]; then
  OUT="$OUT
[hooks] 🔴 ENFORCEMENT DEGRADED — no JSON parser (jq/python3/python/py) runs from this
  session's hooks, so every git and merge guard REFUSES instead of inspecting.
  git push / checkout / branch / rebase / reset / commit and bypassing merges
  will be BLOCKED until this is fixed. git status, reads, tests and package
  installs are unaffected, so you can run the fix yourself.
  If 'command -v jq' prints a path this is PATH INHERITANCE, not a missing
  install: add that directory to the MACHINE PATH or to .claude/settings.json
  \"env\".PATH, then RESTART THE SESSION (hooks inherit the environment they
  were started with). Otherwise: brew install jq | sudo apt-get install -y jq |
  winget install jqlang.jq. Verify with: bash .claude/hooks/check-solo-dev-setup.sh"
fi

# ── Declared launch state (Harry's 2026-08-20 overrun audit) ────────────────
# Surface the review model at session start so no agent has to work it out —
# working it out is exactly what went wrong: a fork's agent probed production,
# read HTTP 200 as "the gate is open", and switched to per-PR adversarial
# review permanently. Reading a declared marker is cheap; inferring is not.
# Fail-open for the BANNER (a hook must never kill the session — the #131 and
# LC-12 `set -u` lesson), but the message on a missing/broken marker is a
# STOP instruction, not a shrug: the resolver refuses to name a model and so
# does this line.
# INTEGRATION MODE — where the full adversarial review runs. Composes with the
# launch state rather than replacing it: the launch state answers "does a defect
# on main reach a user" (and so whether a pre-cutover sweep is still owed); the
# integration mode answers "how does a sub-item's work reach main at all".
#
# Under `parent-branch` the deep review RELOCATES to parent close, and that is
# safe for the same reason model ① is safe pre-launch: a gate stands between the
# merge and a real user. Here the gate is the parent branch, and it recurs once
# per parent instead of once per project.
#
# Trailing-field extraction (`##*deep-review=`), never a substring match — the
# `*model=1*` bug in the block above matched anywhere in the line, so a human's
# author field could route a live project to the wrong banner.
_IM_SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/integration-mode.sh"
# A marker the resolver cannot read must STOP the agent whether or not the
# resolver is installed. Without this arm, deleting integration-mode.sh made a
# malformed declaration silent — the banner vanished with its reader.
# It must also RECOVER THE MODE, not merely detect a bad one. A first cut set
# only _IM_BAD, so a MALFORMED marker survived the resolver's deletion while a
# VALID `parent-branch` declaration went silent — the failure path was rescued
# and the success path was not, under a comment promising the declaration
# "must never go SILENT". Deleting a reader must not delete the instruction.
if [ ! -x "$_IM_SCRIPT" ] && [ -f "${CLAUDE_PROJECT_DIR:-.}/.claude/integration-mode" ]; then
  _IM_LINE=$(tr -d '\r' < "${CLAUDE_PROJECT_DIR:-.}/.claude/integration-mode" 2>/dev/null \
             | grep -vE '^[[:space:]]*(#|$)' | head -1)
  if printf '%s\n' "$_IM_LINE" \
     | grep -qE '^[[:blank:]]*(direct|parent-branch)[[:blank:]]+[0-9]{4}-[0-9]{2}-[0-9]{2}[[:blank:]]+[^[:blank:]]'; then
    # Mirrors integration-mode.sh's own parse: first field, indent-stripped.
    _IM_MODE=$(printf '%s\n' "$_IM_LINE" | awk '{print $1}')
    _IM_SRC=declared
    if [ "$_IM_MODE" = "parent-branch" ]; then _IM_DEEP=parent-close; else _IM_DEEP=per-pr; fi
  else
    _IM_BAD=1
  fi
# ...and the ABSENT reading needs recovering too. The arm above only fires when
# a marker EXISTS, so with the resolver removed and no marker — the state of
# every existing fork on upgrade, i.e. the most common case there is — nothing
# set `source=default` and the "not declared → 'direct'. Safe default, but a
# default is not a decision" banner vanished. That is the same
# rescued-the-failure-path-not-the-success-path shape this block's own comment
# describes two paragraphs above, one reading further along.
elif [ ! -x "$_IM_SCRIPT" ]; then
  _IM_SRC=default
  _IM_DEEP=per-pr
fi
if [ -x "$_IM_SCRIPT" ]; then
  if _IM_OUT=$("$_IM_SCRIPT" --root "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null); then
    _IM_MODE=${_IM_OUT#mode=}; _IM_MODE=${_IM_MODE%% *}
    # Take the FIELD, not the tail. `##*deep-review=` alone assumes deep-review
    # is the LAST field, which made this consumer break the moment the resolver
    # moved `by=` to the end (so a human's author text can never precede a
    # machine field). Trimming at the first space is position-independent, so a
    # future field can be added at either end without silently disabling the
    # parent-branch banner — which is how this broke: 8 assertions went red
    # because `_IM_DEEP` became 'parent-close by=charlie'.
    _IM_DEEP=${_IM_OUT##*deep-review=}
    _IM_DEEP=${_IM_DEEP%% *}
    _IM_SRC=${_IM_OUT#*source=}; _IM_SRC=${_IM_SRC%% *}
  else
    _IM_BAD=1
  fi
fi

_LS_SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/launch-state.sh"
if [ -x "$_LS_SCRIPT" ]; then
  if _LS_OUT=$("$_LS_SCRIPT" --root "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null); then
    _LS_STATE=${_LS_OUT#state=}; _LS_STATE=${_LS_STATE%% *}
    # Take the TRAILING model= field, not a substring match. `*model=1*` matched
    # anywhere in the line, so an author field containing "model=1" would route a
    # LIVE project to the "skip adversarial review" banner — the exact wrong
    # direction, and reachable from data a human types.
    _LS_MODEL=${_LS_OUT##*model=}
    # FOUR combinations, because the two axes are INDEPENDENT — canon asserts
    # that in three places (solo-dev-mode.md §"Integration mode", this
    # resolver's header, the CHANGELOG entry). A first cut consulted the
    # integration mode ONLY inside the model ② arm, so `pre-launch` +
    # `parent-branch` printed the model ① banner and never mentioned the parent
    # branch at all: the agent was told the deep review belongs to the
    # pre-cutover sweep and NOT told that sub-items merge to a parent branch.
    # Asserting independence in prose while implementing 2 of 4 combinations is
    # the same prose-vs-behaviour gap this whole marker exists to close.
    # FAIL CLOSED WHEN THE SECOND MARKER IS UNREADABLE. A malformed
    # integration-mode marker used to leave this block untouched, so the banner
    # still printed a CONCRETE instruction — "review model ② (per-PR
    # /review-adversarial)" — and the STOP arrived several lines later. An agent
    # reading top-down has already been told what to do by then. That is the
    # unresolved-contradiction shape the composition below exists to prevent,
    # and the marker's whole contract is that a present-but-unreadable claim is
    # not a licence to pick where the deep review runs. So: name the state, name
    # NO model, and let the STOP stand alone.
    # THE BANNER MUST AGREE WITH THE RESOLVER, and the only way to guarantee that
    # is to read the same variable with the same test. per-pr-reviewer.sh
    # substitutes only when the value is exactly `1`, so anything else - the
    # default when unset, or a truthy spelling like `true` - means NOT deprecated
    # THERE, and it must mean NOT deprecated HERE.
    #
    # Getting this wrong was #381's own review finding: the banner announced the
    # suspension unconditionally, so at REVIEW_ADVERSARIAL_DEPRECATED=0 the
    # resolver restored /review-adversarial while every session still said
    # /codex-review. The agent follows the banner, posts a CODEX-VERDICT, and
    # admin-merge-gate refuses it as the WRONG REVIEWER. "Reversal is one value"
    # is only true if every surface that states the posture reads that value.
    _RA_DEP=0; [ "${REVIEW_ADVERSARIAL_DEPRECATED:-1}" = 1 ] && _RA_DEP=1
    _RA_SUSP=''
    [ "$_RA_DEP" = 1 ] && _RA_SUSP=' ADVERSARIAL REVIEW IS SUSPENDED (2026-09-16): /codex-review is the reviewer here, and the deprecated routing resumes only at REVIEW_ADVERSARIAL_DEPRECATED=0. /review-adversarial still runs when invoked BY NAME.'
    # The CORE of three banners changes with the posture, not just a suffix: at
    # parent close the deep review either runs or it does not, and a suffix
    # cannot carry that. Both spellings live here so the reversal restores the
    # ORIGINAL instruction rather than a suffix-stripped version of the new one.
    if [ "$_RA_DEP" = 1 ]; then
      _RA_PC='PARENT CLOSE also takes /codex-review, not the adversarial review.'
      _RA_PC2='PARENT CLOSE takes /codex-review over the whole parent before it reaches main. NOTE: there is no deep-review backstop while the suspension stands - coverage is REDUCED, not relocated.'
      _RA_M2D='but routed to /codex-review.'
      _RA_SILENT='/codex-review per sub-item, and PARENT CLOSE also takes /codex-review.'
    else
      _RA_PC='The full /review-adversarial is NOT per-PR: it runs at PARENT CLOSE over the whole parent.'
      _RA_PC2='the full /review-adversarial is OWED at FULL rigor, but runs ONCE at PARENT CLOSE over the whole parent, before it reaches main.'
      _RA_M2D='per-PR /review-adversarial.'
      _RA_SILENT='/codex-review per sub-item; the full /review-adversarial runs ONCE at parent close.'
    fi
    if [ "${_IM_BAD:-0}" = "1" ]; then
      OUT="$OUT
[hooks] launch state: DECLARED '$_LS_STATE' — but NO review model is named here, and none should be acted on. .claude/integration-mode is present and unreadable, and it is the axis that decides WHERE the deep review runs, so the posture is UNDETERMINED until a human fixes the marker. See the STOP below."
    else
    case "$_LS_MODEL" in
      1) if [ "${_IM_DEEP:-per-pr}" = "parent-close" ]; then
           OUT="$OUT
[hooks] review posture: launch state '$_LS_STATE' (model ①) + integration mode 'parent-branch' → sub-items merge to a PARENT BRANCH, never to main, and take /codex-review each. $_RA_PC The pre-cutover sweep (workflows/pre-cutover-sweep.md) remains owed as the pre-launch backstop.$_RA_SUSP"
         else
           OUT="$OUT
[hooks] launch state: DECLARED '$_LS_STATE' → review model ① (codex per PR; the pre-cutover sweep, workflows/pre-cutover-sweep.md, remains owed). Do NOT run per-PR /review-adversarial on this project.$_RA_SUSP"
         fi ;;
      *) if [ "${_IM_DEEP:-per-pr}" = "parent-close" ]; then
           # Model ② still holds — the deep review is still owed, at full rigor.
           # The declared integration mode moves WHERE it runs, and the parent
           # branch is what makes that safe. Emitted as ONE instruction: two
           # lines saying "adversarial per PR" and "not per PR" is the
           # unresolved-contradiction shape that caused the 2026-08-20 overrun.
           OUT="$OUT
[hooks] review posture: launch state '$_LS_STATE' (model ②) + integration mode 'parent-branch' → $_RA_PC2 Per sub-item: /codex-review. Sub-items merge to the parent branch, never to main.$_RA_SUSP"
         else
           OUT="$OUT
[hooks] launch state: DECLARED '$_LS_STATE' → review model ②, $_RA_M2D$_RA_SUSP"
         fi ;;
    esac
    fi
  else
    OUT="$OUT
[hooks] launch state: NOT DECLARED (or malformed) — .claude/launch-state is missing/unreadable. The per-PR review model is therefore UNDETERMINED. STOP and ask the human which state this project is in; do not infer it, and do not probe the site to find out (patterns/solo-dev-mode.md §\"Pre-cutover model\")."
  fi
fi

# A declared `parent-branch` must never go SILENT. When launch-state.sh is not
# installed the block above emits nothing at all, and before this the
# declaration vanished with it — the marker exists precisely so the instruction
# survives a fork that has not re-synced every hook.
# This block fires when launch-state.sh produced NOTHING, so the posture
# variables above were never set. Resolve them here too - same test, same
# fallbacks - or the fallback banner interpolates empty strings and silently
# stops naming a reviewer at all.
if [ -z "${_RA_SUSP+x}" ]; then
  _RA_DEP=0; [ "${REVIEW_ADVERSARIAL_DEPRECATED:-1}" = 1 ] && _RA_DEP=1
  _RA_SUSP=''
  [ "$_RA_DEP" = 1 ] && _RA_SUSP=' ADVERSARIAL REVIEW IS SUSPENDED (2026-09-16): /codex-review is the reviewer here, and the deprecated routing resumes only at REVIEW_ADVERSARIAL_DEPRECATED=0. /review-adversarial still runs when invoked BY NAME.'
  if [ "$_RA_DEP" = 1 ]; then
    _RA_SILENT='/codex-review per sub-item, and PARENT CLOSE also takes /codex-review.'
  else
    _RA_SILENT='/codex-review per sub-item; the full /review-adversarial runs ONCE at parent close.'
  fi
fi
if [ "${_IM_BAD:-0}" != "1" ] && [ "${_IM_SRC:-}" = "declared" ] \
   && [ "${_IM_DEEP:-per-pr}" = "parent-close" ] && [ -z "${_LS_OUT:-}" ]; then
  OUT="$OUT
[hooks] integration mode: DECLARED 'parent-branch' → sub-items merge to a PARENT BRANCH, never to main; $_RA_SILENT (The launch state could not be resolved, so the per-PR review model is UNDETERMINED — STOP and ask the human about that half.)$_RA_SUSP"
fi

if [ "${_IM_BAD:-0}" = "1" ]; then
  OUT="$OUT
[hooks] integration mode: MALFORMED .claude/integration-mode — a present marker is a claim someone made, and an unreadable claim is not a licence to pick where the deep review runs. STOP and ask the human (patterns/solo-dev-mode.md §\"Integration mode\")."
elif [ "${_IM_SRC:-}" = "default" ]; then
  OUT="$OUT
[hooks] integration mode: not declared → 'direct' (sub-items merge to main individually). Safe default, but a default is not a decision."
fi

SYNC_LOG="$HOME/.gbrain/logs/sync-nightly.log"
if [ -f "$SYNC_LOG" ]; then
  NOW=$(date +%s)
  MTIME=$(stat -f %m "$SYNC_LOG" 2>/dev/null || stat -c %Y "$SYNC_LOG" 2>/dev/null || echo "$NOW")
  AGE_H=$(( (NOW - MTIME) / 3600 ))
  if [ "$AGE_H" -gt 48 ]; then
    OUT="$OUT
[hooks] gbrain STALENESS WARNING: last nightly sync ran ${AGE_H}h ago (>48h). Per patterns/gbrain-sync-automation.md Rule 3, announce this in your session-start summary and do not silently trust retrieval. Deep check: gbrain doctor --fast"
  else
    OUT="$OUT
[hooks] gbrain freshness: last nightly sync ${AGE_H}h ago (OK)."
  fi
elif command -v gbrain >/dev/null 2>&1; then
  OUT="$OUT
[hooks] gbrain present but no nightly sync log found — the sync automation may not be installed on this machine (patterns/gbrain-sync-automation.md Rule 1)."
fi

# ── Canon clone (#517) ───────────────────────────────────────────────────────
# Fork CLAUDE.md files name $CODEX_LOCAL_CLONE, set per machine in
# ~/.claude/settings.json `env`, never a literal path: two developers share these
# repos and their clones live at different paths, so any literal path is wrong
# for one of them, and LMZ's was rewritten three times as a "correction". Say at
# session start whether it resolves, so a wrong or missing clone is seen now and
# not weeks later. Offline: two local git reads, no network. A `.git` that exists
# is not enough: an empty one, or a clone of another repo, must not be announced
# as canon (codex r2), and GIT_CEILING_DIRECTORIES stops git answering for a
# parent repository.
if [ -n "${CODEX_LOCAL_CLONE:-}" ]; then
  _CC_URL=$(GIT_CEILING_DIRECTORIES="$(dirname "$CODEX_LOCAL_CLONE")" git -C "$CODEX_LOCAL_CLONE" config --get remote.origin.url 2>/dev/null)
  # EXACT repo path, not a substring: lettuce-codex-fork or not-lettuce-codex
  # must not pass (codex r3). Case-folded; https and ssh forms; optional .git.
  _CC_N=$(printf '%s' "$_CC_URL" | tr '[:upper:]' '[:lower:]'); _CC_N=${_CC_N%/}; _CC_N=${_CC_N%.git}
  _CC_OK=; case "$_CC_N" in *[/:]lettuce-labs/lettuce-codex) _CC_OK=1 ;; esac
  if [ -e "$CODEX_LOCAL_CLONE/.git" ] && [ -n "$_CC_OK" ]; then
    OUT="$OUT
[hooks] canon clone: \$CODEX_LOCAL_CLONE=$CODEX_LOCAL_CLONE (resolves; read canon from it, patterns/canon-read-path.md Rule 2)."
  elif [ -e "$CODEX_LOCAL_CLONE/.git" ]; then
    OUT="$OUT
[hooks] canon clone: \$CODEX_LOCAL_CLONE=$CODEX_LOCAL_CLONE is not a lettuce-codex clone (origin: $(printf '%s' "${_CC_URL:-none}" | sed -E 's#(://)[^/@]+@#\1***@#')) — read canon via gh api and SAY SO; the human fixes the path in ~/.claude/settings.json env (patterns/canon-read-path.md)."
  else
    OUT="$OUT
[hooks] canon clone: \$CODEX_LOCAL_CLONE=$CODEX_LOCAL_CLONE but it holds no .git — read canon via gh api and SAY SO; the human fixes the path in ~/.claude/settings.json env (patterns/canon-read-path.md)."
  fi
else
  OUT="$OUT
[hooks] canon clone: \$CODEX_LOCAL_CLONE is not set on this machine — read canon via gh api and SAY SO; the human sets it in ~/.claude/settings.json env (patterns/canon-read-path.md)."
fi

# ── Unresolved observations (RA-08, issue #106) ──────────────────────────────
# Give the continuous-audit log a READER: surface the most-recent UNRESOLVED
# observations at session start so findings get consumed, not just written
# (patterns/continuous-audit-discipline.md). Deterministic rule, shared verbatim
# with the RA-02 digest: an observation is UNRESOLVED iff its `**ID:** OBS-N`
# never appears on a later `RESOLVED: OBS-N` line. Append-only is preserved —
# resolution is a NEW appended line, never an edit of the original entry.
# Bounded: ≤5 non-critical (does not grow with the log), and EVERY unresolved
# 🔴 Critical is always shown. Fast, offline, fail-open.
#
# Log location: honours $OBS_LOG if set (also the test seam); otherwise searches
# the in-repo path and the workspace-level path above the repo — the LB layout
# keeps orchestration docs one level up, so the reader must find the log even
# when it lives outside the repo (issue #106 / OBS-084).
OBS_LOG_FILE="${OBS_LOG:-}"
if [ -z "$OBS_LOG_FILE" ]; then
  _root=$(git rev-parse --show-toplevel 2>/dev/null || echo ".")
  for _cand in \
    "${CLAUDE_PROJECT_DIR:-$_root}/docs/orchestration/_observations-log.md" \
    "$_root/docs/orchestration/_observations-log.md" \
    "$_root/../docs/orchestration/_observations-log.md"; do
    if [ -f "$_cand" ]; then OBS_LOG_FILE="$_cand"; break; fi
  done
fi
# The recurrence threshold, validated BEFORE awk sees it. Passed as an awk
# command-line assignment it gets strnum treatment, so a non-numeric value stays
# a string and `ccount[c] >= thresh` degrades to a STRING compare -- suppressing
# every class, including a 20-occurrence one. 0 has the opposite failure: every
# single occurrence prints as "recurring". Anything not a positive integer falls
# back to the default rather than silently mis-configuring the surface.
# PER-PR RECORDS (#862): the observations are the frozen log PLUS every
# docs/orchestration/records/observations/*.md, in records.sh's order (oldest first), so
# "most recent" still means the end of the stream. Fail-open: no records.sh, no records.
OBS_RECS=()
if [ -n "$OBS_LOG_FILE" ] && [ -z "${OBS_LOG:-}" ] && [ -f "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"/records.sh ]; then
  _obs_root="${OBS_LOG_FILE%/docs/orchestration/_observations-log.md}"
  while IFS= read -r _p; do [ -n "$_p" ] && [ -f "$_obs_root/$_p" ] && OBS_RECS+=("$_obs_root/$_p"); done \
    < <(bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"/records.sh list observations --root "$_obs_root" 2>/dev/null)
fi
case "${OBS_RECURRENCE_THRESHOLD:-}" in
  ''|*[!0-9]*) OBS_THRESH=3 ;;
  *[!0]*)      OBS_THRESH="$OBS_RECURRENCE_THRESHOLD" ;;
  *)           OBS_THRESH=3 ;;
esac

if [ -n "$OBS_LOG_FILE" ] && [ -f "$OBS_LOG_FILE" ] && command -v awk >/dev/null 2>&1; then
  OBS_OUT=$(awk '
    # Fence-aware: a code fence (``` or ~~~) toggles a skip state, so a
    # RESOLVED:/##/**ID:** line that only DOCUMENTS the format inside a fenced
    # example is not parsed as real data (round-1 review NOTE — RA-02 inherits
    # this same rule, so it is fixed at the convention source).
    /^(```|~~~)/ { infence = !infence; next }
    infence { next }
    /^RESOLVED:[[:space:]]+OBS-[0-9]+/ {
      if (match($0, /OBS-[0-9]+/)) resolved[substr($0, RSTART, RLENGTH)] = 1
      next
    }
    /^## / { n++; h = $0; sub(/^## /, "", h); head[n] = h; oid[n] = ""; crit[n] = (index($0, "🔴") ? 1 : 0); next }
    /^\*\*ID:\*\*[[:space:]]*OBS-[0-9]+/ {
      if (n > 0 && match($0, /OBS-[0-9]+/)) oid[n] = substr($0, RSTART, RLENGTH)
      next
    }
    # LC-12: an optional stable failure-CLASS tag. IDs make an observation
    # addressable; a class makes "have we hit this before" a QUERY instead of an
    # act of memory — which is the whole reason repeat findings kept getting
    # re-logged instead of repaired.
    /^\*\*Class:\*\*/ {
      if (n > 0) {
        c = $0; sub(/^\*\*Class:\*\*[[:space:]]*/, "", c); sub(/[[:space:]]+$/, "", c)
        # NORMALIZE to the kebab slug the convention already promises. The tag is
        # hand-typed by agents across sessions, so keying on the verbatim string
        # splits one real class into spelling variants and each may fall UNDER
        # the threshold -- a silent under-count of exactly the signal this
        # surface exists to escalate. tolower/gsub are POSIX (fork-safe).
        # Fold to the slug alphabet outright: anything that is not [a-z0-9]
        # becomes a separator, runs collapse, and edge dashes are trimmed. The
        # first cut only lower-cased and mapped whitespace runs, which STILL
        # split `gate3 - skipped` (-> gate3---skipped, a name appearing nowhere
        # in the log) from `gate3-skipped`, and `gate3-skipped.` from both.
        c = tolower(c); gsub(/[^a-z0-9]+/, "-", c); gsub(/^-+/, "", c); gsub(/-+$/, "", c)
        ocls[n] = c
      }
      next
    }
    /^\*\*Severity:\*\*/ { if (n > 0 && index($0, "🔴")) crit[n] = 1; next }
    END {
      limit = 5; nsel = 0; totunres = 0
      for (i = 1; i <= n; i++) if (oid[i] != "" && !(oid[i] in resolved)) totunres++
      # Every unresolved Critical is surfaced first (newest-first), then the
      # newest non-criticals fill up to the bound.
      for (i = n; i >= 1; i--) if (oid[i] != "" && !(oid[i] in resolved) && crit[i]) sel[++nsel] = i
      for (i = n; i >= 1 && nsel < limit; i--) if (oid[i] != "" && !(oid[i] in resolved) && !crit[i]) sel[++nsel] = i
      if (nsel > 0) {
      print "[hooks] UNRESOLVED observations (continuous-audit log — open findings to check; resolve by appending a `RESOLVED: OBS-N` line, never editing the entry):"
      for (j = 1; j <= nsel; j++) { i = sel[j]; mark = (crit[i] ? "🔴" : "•"); print "  " mark " " oid[i] " — " head[i] }
      hidden = totunres - nsel
      if (hidden > 0) print "  …and " hidden " more unresolved (see " logname ")."
      }
      # LC-12 RECURRENCE: a failure CLASS that keeps coming back is a statement
      # about the mechanism, not about whoever hit it this time. At the threshold
      # the correct move stops being "log it again" and becomes "file a ticket to
      # make it impossible" — the log in this repo shows the failure mode: a rule
      # was proposed at occurrence 3 and five occurrences were logged with no
      # rule adopted. Counted over UNRESOLVED entries only: a class whose
      # instances were all resolved is a class that got repaired.
      # `ocls[i] != ""` covers BOTH an absent tag and one that normalized to
      # empty (e.g. `**Class:** ***`). Treating the malformed case as absent is
      # deliberate: the tag is optional free text, so the alternative is a
      # blank-named class in a banner that gates nothing. Both paths pinned.
      for (i = 1; i <= n; i++) {
        if (oid[i] != "" && !(oid[i] in resolved) && ocls[i] != "") ccount[ocls[i]]++
      }
      # Collect, then SORT BY COUNT DESCENDING and bound — mirroring the
      # UNRESOLVED surface above. `for (c in ccount)` is hash order in POSIX awk
      # (unspecified, and it differs across BSD/gawk/mawk), so the worst class
      # could print LAST: measured, a 20-occurrence class appeared below a
      # 3-occurrence one. The most entrenched mechanism failure is exactly what
      # this surface exists to escalate, so it must lead. Insertion sort keeps it
      # POSIX — asorti/PROCINFO are gawk-only and this hook is vended to forks.
      nrec = 0
      for (c in ccount) if (ccount[c] >= thresh) { rk[++nrec] = c }
      for (a = 2; a <= nrec; a++) {
        key = rk[a]; b = a - 1
        # Ties break by NAME: strict `<` alone leaves equal counts in for-in hash
        # order, i.e. the very nondeterminism this sort removes -- and a tie
        # straddling the cap would drop a different class per awk flavor.
        while (b >= 1 && (ccount[rk[b]] < ccount[key] || \
               (ccount[rk[b]] == ccount[key] && (rk[b] "") > (key "")))) { rk[b+1] = rk[b]; b-- }
        rk[b+1] = key
      }
      rlimit = 5
      for (a = 1; a <= nrec && a <= rlimit; a++) {
        if (a == 1) print "[hooks] RECURRING failure classes (LC-12) — at " thresh+0 "+ unresolved the fix is a TICKET that makes it impossible, not another log entry:"
        print "  ↻ " rk[a] " — " ccount[rk[a]] " unresolved occurrence" (ccount[rk[a]] == 1 ? "" : "s")
      }
      if (nrec > rlimit) print "  …and " (nrec - rlimit) " more recurring class(es)."
    }
  ' logname="$OBS_LOG_FILE" thresh="$OBS_THRESH" "$OBS_LOG_FILE" ${OBS_RECS[@]+"${OBS_RECS[@]}"} 2>/dev/null)
  if [ -n "$OBS_OUT" ]; then
    if [ -n "$OUT" ]; then OUT="$OUT
$OBS_OUT"; else OUT="$OBS_OUT"; fi
  fi
fi

# ── Declaration status (conductor delegation, 2026-09-26) ───────────────────
# Tells THIS session, from harness-written records, whether it holds a solo-dev
# declaration: its own, one inherited from the conductor that spawned it, or
# none. This line is how a child learns its authority — never from a peer's
# message. Read with a timeout: the harness always closes stdin, but a caller
# that leaves it open must not hang a session start.
_SC_RAW=''
if [ ! -t 0 ]; then IFS= read -r -t 2 -d '' _SC_RAW || true; fi
_SC_HD="${BASH_SOURCE[0]%/*}"; case $_SC_HD in "${BASH_SOURCE[0]}") _SC_HD='.' ;; esac
_SC_SID=''
if [ -n "$_SC_RAW" ] && [ -r "$_SC_HD/lib-hook-input.sh" ] && [ -r "$_SC_HD/declaration.sh" ]; then
  . "$_SC_HD/lib-hook-input.sh" 2>/dev/null
  declare -F hook_json_top >/dev/null 2>&1 && _SC_SID=$(hook_json_top "$_SC_RAW" session_id 2>/dev/null) || _SC_SID=''
fi
if [ -n "$_SC_SID" ]; then
  _SC_D=$(bash "$_SC_HD/declaration.sh" check --session "$_SC_SID" --dir "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null)
  _SC_MODE=$(printf '%s\n' "$_SC_D" | sed -n 's/^mode=//p'); _SC_SRC=$(printf '%s\n' "$_SC_D" | sed -n 's/^source=//p')
  _SC_AUTH=$(printf '%s\n' "$_SC_D" | sed -n 's/^authority=//p')
  # declaration.sh 1.4: `unknown` (the desktop metadata or a record could not be
  # read) is not "not declared" — say so, with the reason, so nobody re-declares
  # into a problem a re-declare cannot fix.
  printf '%s\n' "$_SC_D" | grep -qx 'declared=unknown' && _SC_SRC=unknown
  # declaration.sh 2.2 (#545): a declaration persists until '@declare off'.
  # Its dates, and whether the 7-day "keep it?" is due, come from check.
  _SC_KV() { printf '%s\n' "$_SC_D" | sed -n "s/^$1=//p" | head -1; }
  _SC_SCOPE=$(_SC_KV scope); _SC_MS=$_SC_MODE; [ "$_SC_SCOPE" = children ] && _SC_MS="$_SC_MODE +children"
  _SC_SINCE=$(_SC_KV declared_since); _SC_LC=$(_SC_KV last_confirmed)
  if [ "$(_SC_KV persists)" = no ]; then _SC_PER="a pre-2.2 declaration that lapses at midnight: the human types '@declare $_SC_MS' once more to make it persist"
  else _SC_PER="in force until the human types '@declare off'"; fi
  case $_SC_SRC in
    unknown) _SC_L="[hooks] declaration: UNKNOWN — $(printf '%s\n' "$_SC_D" | sed -n 's/^reason=//p' | head -1). Treated as NOT declared until it resolves (bash .claude/hooks/declaration.sh status --session <id>)." ;;
    own) _SC_L="[hooks] declaration: this session DECLARED '$_SC_MS' since ${_SC_SINCE:-?} (last confirmed ${_SC_LC:-?}; harness-recorded from the human's typed '@declare'), $_SC_PER."
      # THE 7-DAY REMINDER (#545). The conductor asks; it never answers for the
      # human, never relays, and a missing answer changes nothing.
      if [ "$(_SC_KV confirm_due)" = yes ]; then
        # With it, the ludicrous review debt (conductor, 2026-11-18): an
        # open-ended declaration must not pile up debt nobody sees. Weekly, so
        # the ledger read (short budget; an empty ledger asks GitHub nothing) is
        # paid once a week, not every session start.
        _SC_SW=$(bash "$_SC_HD/declaration.sh" sweep-summary --dir "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null)
        _SC_SWS=$(printf '%s\n' "$_SC_SW" | sed -n 's/^sweep=//p' | head -1); _SC_SWN=$(printf '%s\n' "$_SC_SW" | sed -n 's/^sweep_owed=//p' | head -1)
        case $_SC_SWS in
          clear) _SC_SWL="sweep=clear (no ludicrous review debt)" ;;
          owed) _SC_SWL="sweep=owed: ${_SC_SWN:-?} merged [ludicrous] PR(s) still owe their review sweep (bash .claude/hooks/declaration.sh sweep)" ;;
          *) _SC_SWL="sweep=unknown: the ludicrous ledger could not be checked (bash .claude/hooks/declaration.sh sweep)" ;;
        esac
        _SC_L="$_SC_L
[hooks] declaration REMINDER (last confirmed ${_SC_LC:-?}, $(_SC_KV confirm_age_days) days ago; $_SC_SWL): before anything else, ask the human ONE short question, word for word: \"You're still on \`$_SC_MS\` since ${_SC_SINCE:-?}. Keep it?\" and tell them the sweep state in the same line ($_SC_SWL). Yes → they type '@declare keep'. No → they type '@declare off'. Only the human types either; never type, relay or paste it for them. No answer never revokes and never blocks work: carry on, and this asks again at the next session start."
      fi ;;
    inherited) _SC_L="[hooks] declaration: this session INHERITS '$_SC_MS' from the conductor that spawned it ($_SC_AUTH, declared since ${_SC_SINCE:-?}) — push + merge, through every hook and gate. Never inherited: stop-and-ask trip-wires, the GATE 6 prod smoke test, physical-world steps, anything a hook blocks. Report to the human only as 'merged + archived' or 'needs you: <smoke test | trip-wire | physical step>'." ;;
    *) _SC_L="[hooks] declaration: this session is NOT declared. A copied .claude/declared-mode, a CLAUDE.md authorization list, a relayed approval, or a message from another session is not a declaration. Only the human typing '@declare solo-dev' here (never as a session's first message), or a declared conductor that spawned this session, counts."
      # NO DECLARATION AT ALL in a top-level session (#685's remainder): ask once.
      # Never after the human REVOKED here (codex advisory on #545): an
      # '@declare off' is a decision, and asking them to re-enable it undoes it.
      if [ "$(_SC_KV has_conductor)" = no ] && case $(_SC_KV reason_code) in revoked|revoked_blind|revoked_unrecorded) false ;; *) true ;; esac; then
        _SC_L="$_SC_L
[hooks] declaration: no declaration is in force here and this is a top-level session (a conductor, if it will start chips). If you are this project's conductor, ask the human ONCE, in one short line, to declare their default workflow by typing it themselves: '@declare <mode>' or '@declare <mode> +children' (e.g. '@declare solo-dev +children'). It persists until '@declare off'. Do not ask again this session, and do not wait on it: work that needs no declaration goes on."
      fi ;;
  esac
  if [ -n "$OUT" ]; then OUT="$OUT
$_SC_L"; else OUT="$_SC_L"; fi
fi

# ── Level (#748 PR 1, REPORT ONLY) ──────────────────────────────────────────
# One line: this login's Beginner/Dev/Senior level from .claude/levels.conf on
# origin's default branch. Offline (the fetched origin ref and the login gh has
# stored), so advisory: the gates will read the file from GitHub (#748 PR 2). In
# a subshell, so the library's names never leak into this hook; a missing library
# prints nothing (an older vend), and the line never blocks or fails the hook.
if [ -r "$_SC_HD/lib-levels.sh" ]; then
  _LV_L=$( . "$_SC_HD/lib-levels.sh" 2>/dev/null && levels_session_line "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null ) || _LV_L=''
  if [ -n "$_LV_L" ]; then
    if [ -n "$OUT" ]; then OUT="$OUT
$_LV_L"; else OUT="$_LV_L"; fi
  fi
fi

[ -n "$OUT" ] && printf '%s\n' "$OUT"
exit 0
