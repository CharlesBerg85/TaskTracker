#!/bin/bash
# Worktree hygiene guard — every task works in its own branch/worktree created
# from up-to-date main; direct commits on main/master are blocked (the
# ghost-merge / wrong-worktree failure class). PreToolUse hook (matcher: Bash).
# Exit 2 = block. When it cannot READ the command it refuses what it cannot clear
# and allows the rest (never fails open — that was #181). Merge commits server-side
# (gh pr merge) are unaffected — this only guards local commit-CREATING git ops.
#
# #127 (2026-08-06): the branch is resolved from the COMMAND'S TARGET, not the
# hook process's own cwd. The old hook ran `git rev-parse` in its OWN working
# directory (the session root) while the command committed somewhere else — two
# different repos/branches whenever the command changes directory or targets
# another path. Same root cause as the RA-03 merge-gate target-resolution bugs
# (#96): the hook reasoned about command TEXT while the effect happened elsewhere.
# Two failures fixed:
#   1. FALSE BLOCK (the daily one): under the parent-run fan-out model the
#      orchestrator sits at the repo root on main while lanes commit in
#      `cd <worktree> && git commit`. The old hook resolved 'main' from the
#      session root and blocked every lane commit, naming a branch that was not
#      the commit's target.
#   2. REAL MISS: `git -C <path> commit` never matched the old `git +commit`
#      spelling (the `-C <path>` sits between), and `cherry-pick/revert/rebase/
#      merge --continue` create commits the old matcher never saw — so a genuine
#      direct-commit-on-main sailed through.
#
# The resolution is SEGMENT-AWARE (the #127 adversarial review found that a naive
# "grab any cd/-C in the string" is BOTH directions wrong — it let a real
# commit-on-main pass when a later `cd <lane>` or an earlier `git -C <lane> read`
# sat elsewhere in the command). The command is split on UNQUOTED separators;
# `cd` updates the running cwd for subsequent segments (as a shell would); each
# commit-creating segment is resolved against the cwd/`-C`/`--git-dir` that
# actually GOVERNS it. Detection + splitting run on a quote-blanked copy so a
# token inside a quoted value (`git log --grep="rebase --continue"`) neither
# splits nor fires. The block message states the resolved `target → branch` so a
# false positive is legible on sight (the RA-03 gate prints derived-vs-claimed
# for the same reason). All sed/awk is POSIX (no `\b`, no `[[:<:]]`): BSD/macOS
# must behave identically.
set -u

# ── #181: the guard must PROVE it finished evaluating ───────────────────────
# This hook used to open `command -v jq … || exit 0`. Exit 0 is ALLOW, so with jq
# unreachable it permitted everything it exists to refuse, silently, forever. It
# now PARSES FIRST and falls back to a raw screen only when no parser answered —
# see lib-hook-input.sh for the two rules (never report an unearned verdict;
# never brick the harness) and why neither one alone is sufficient.
#
# ORDER MATTERS: the raw screen gates ONLY the degraded path. Pre-screening
# before parsing is an enforcement REGRESSION on healthy machines, because a
# `\u`-escaped command (legal JSON, which jq decodes and this guard acts on)
# contains none of the raw tokens. Verified by execution, not assumed.

# Payload read with a SHELL BUILTIN: this must work on the empty PATH that is the
# reported failure environment. Deliberately not `cat`-first — a `cat` that runs
# and then fails can consume part of stdin before failing, and the builtin would
# then read only the remainder, silently screening a truncated payload.
# Read the WHOLE stream, joining across any NUL. `read -d ''` stops at a NUL, so
# a single one truncated the payload and the guard then screened only the prefix:
#   printf 'x\0{"tool_input":{"command":"<dangerous>"}}'  -> exit 0
# and a leading NUL left RAW empty, exiting 0 before the trap was even armed.
# Valid JSON cannot contain a raw NUL, so joining is lossless for real payloads
# and strictly safer for malformed ones: the text reaches the screen either way,
# and a parser will reject the result rather than accept a prefix.
RAW=''; _seg=''
while IFS= read -r -d '' _seg; do RAW="$RAW$_seg"; done
RAW="$RAW$_seg"
[ -n "$RAW" ] || exit 0

HOOK_NAME='worktree-hygiene-guard.sh'
# The degraded screen's vocabulary. Both matchers below require the literal
# `git` plus one of these, so a payload holding none cannot decode to a command
# either matcher fires on. The PARSED path screens the DECODED command with the
# same list, so a matcher added without its token here is allowed by the fast
# path and THAT MATCHER'S OWN TEST CASE FAILS immediately — the binding is
# automatic rather than remembered.
HOOK_FIELD='command'
HOOK_TW_ALL='git'
HOOK_TW_ANY='commit --continue'
HOOK_TW_WORKS='Only commands containing `git` (any case, with or without .exe/.cmd)
AND one of commit|--continue reach this guard. Package installs, tests, greps,
reads, `gh`, `git status`, `git push` and `git checkout` are unaffected — so you can
run the installer yourself.'

# CASE-INSENSITIVE ARMING, VIA A SHELL BUILTIN (#360). The screen is a substring
# `case`, and it was case-SENSITIVE — so `GIT commit` and `git.exe commit` did not
# arm the hook AT ALL. It exited 0 before any matcher ran, and a commit landed on
# main. Two implementations were tried and REJECTED before this one; both are
# recorded because each looks correct:
#
#   1. case-fold inside hook_armed with `tr`. REJECTED: hook_armed lives in the
#      HOOK-SKELETON block pinned byte-identical across four guards, and `tr` is an
#      EXTERNAL binary. The skeleton's whole contract is surviving the empty PATH —
#      the RAW read above uses a shell builtin for exactly that reason. Measured:
#      with `tr` unreachable the folded version exited 127 instead of refusing,
#      converting a fail-closed guard into a broken one on the degraded path #181
#      exists to protect.
#
#   2. HOOK_TW_ALL='' so the ANY set alone decides. REJECTED, and this one SHIPPED
#      briefly before being caught. `degraded_decide` BLOCKS whatever arms, so on a
#      jq-less machine arming on `commit` alone refuses `pre-commit run --all`,
#      `npm run commit` and `cat commit-msg.txt` — none of which were refused
#      before. That is the blanket brick `hook_any_armed`'s own comment names as
#      the thing the arming design exists to avoid. It survived review here because
#      this guard's ANY list is narrow (2 tokens); the neighbouring guard's is 9
#      common English verbs, and the same lever refused 7 of 8 ordinary commands
#      there. Narrow ANY made it survivable, not free.
#
#   3. `shopt -s nocasematch` at FILE SCOPE. REJECTED, and this one shipped too.
#      `nocasematch` is a bash builtin, so the empty-PATH contract held — but it is
#      process-GLOBAL, and it governs `case` while NOT governing ${var#pattern}.
#      The skeleton's JSON walks guard with a `case` and advance with ${rest#...},
#      so the fold made the two disagree: a payload whose field key is spelled
#      "Command" matched the guard forever and never advanced. Infinite loop; the
#      hook outlived the harness timeout and was killed; a killed hook reads as
#      ALLOW. A fail-OPEN, reachable from the normal path too. Round-2 review then
#      showed that compensating INSIDE the walks was also incomplete — an
#      exact-case decoy placed after the variant key skipped the compensation.
#
# THE FOLD IS NOW SCOPED TO THE TOKEN SCREEN, and this flag is how a guard asks
# for it. `hook_armed` enables `nocasematch` around `hook_tw_screen` alone and
# restores it immediately; the screen is a pure substring test with no
# ${var#pattern} in it, so there is no advance to disagree with a guard. The walks
# never fold, which is what makes the hazard unreachable rather than caught.
#
# The other three guards leave this unset and screen case-sensitively, unchanged.
HOOK_TW_FOLD=1
# HOOK_DIR by pure parameter expansion, NOT `dirname`. With `dirname` absent (the
# empty-PATH case this change exists for) `$(dirname …)` is empty and
# `cd "" && pwd` succeeds, returning the SESSION CWD — so the old form would
# source lib-hook-input.sh from whatever directory the agent happened to be in.
# That is arbitrary-code execution on every call, on exactly the degraded path
# being fixed. Parameter expansion has no PATH dependency at all.
HOOK_DIR="${BASH_SOURCE[0]%/*}"
case $HOOK_DIR in "${BASH_SOURCE[0]}") HOOK_DIR='' ;; esac

# ── local primitives — these NEVER live in the library ──────────────────────
# If they did, a truncated or unvended library would take the degraded handler
# down with it and every armed command would block with a message about a missing
# file. They must survive the library's absence, because a per-row-approved
# canonical sync makes "guard pulled, library not yet" an EXPECTED fork state.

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

# THE FOLD MUST NOT SURVIVE A SIGNAL, and this is the only guard that turns it
# on (HOOK_TW_FOLD=1, above). hook_armed enables `nocasematch` around
# hook_tw_screen and clears it immediately after, but a TERM/INT/HUP landing
# inside that window jumps straight to the trap, which routes through
# degraded_decide -> hook_any_armed. Those walks guard with `case` and advance
# with ${rest#...}; `nocasematch` governs the first and not the second, so a
# case-variant key matches forever and never advances. That is #370's original
# hang reached by the signal path instead of by file scope, and a killed hook
# reads as ALLOW. Measured on this guard's own walk with the fold left on:
# rc=124 at an 8s bound, versus rc=1 immediately with it cleared.
#
# Re-registered HERE rather than edited in place: the skeleton's trap sits
# INSIDE the HOOK-SKELETON block, which is byte-identical across all four
# guards and suite-pinned, so it cannot carry a per-guard clear.
# git-doctrine-guard re-registers for exactly this reason.
#
# `_oc` captures $? FIRST. `shopt -u` succeeds, and would otherwise overwrite
# the status, turning every rule's exit 2 into `on_exit 0` — every real BLOCK
# silently re-decided as a degraded run.
trap '_oc=$?; shopt -u nocasematch; on_exit $_oc' EXIT TERM INT HUP

# ── library ────────────────────────────────────────────────────────────────
# Verified by an EOF SENTINEL plus `declare -F` for EVERY function used — not
# one. PR #179's review found the single-function form: the guard checked
# `hook_command` while the code below called `hook_scan_text`, so a library
# truncated between the two passed the check and the guard exited 0.
LIB_OK=0
if [ -n "$HOOK_DIR" ] && [ -r "$HOOK_DIR/lib-hook-input.sh" ]; then
  . "$HOOK_DIR/lib-hook-input.sh" 2>/dev/null
  if [ "${HOOK_INPUT_LIB_LOADED:-}" = '1' ] \
     && declare -F hook_json_field      >/dev/null 2>&1 \
     && declare -F hook_probe_toolchain >/dev/null 2>&1 \
     && declare -F hook_degraded_message>/dev/null 2>&1 \
     && declare -F hook_advisory_once   >/dev/null 2>&1 \
     && declare -F hook_strip_heredocs  >/dev/null 2>&1; then LIB_OK=1; fi
fi
[ "$LIB_OK" = 1 ] || degraded_decide

# ── parse ──────────────────────────────────────────────────────────────────
# Degradation is this call's STATUS — a parser that actually ran — never
# `command -v`, which names a path for an entry that cannot execute (OBS-126)
# and says nothing about a jq that is present but broken.
CMD=$(hook_json_field "$RAW" command) || degraded_decide
# An empty extraction is only trustworthy if the payload agrees it is empty.
# Otherwise the parser answered without reading, and that is a degraded run,
# not an absent command (#241 review: a Py2 rung answered "" for everything).
if [ -z "$CMD" ]; then hook_field_nonempty && degraded_decide; allow; fi

# A HEREDOC BODY IS DATA THE COMMAND WRITES, NEVER A COMMAND THE SHELL RUNS.
# #326: this guard refused a `cat` writing a markdown file because the FILE'S
# TEXT contained a `-C <path> commit` example — the placeholder was resolved as
# a real path, found not to be a worktree, and the guard blocked toward safety.
# Nothing was being committed. It then refused the probe written to TEST this
# fix, which is #315's self-obstruction verbatim: 'the gate suppressed its own
# paper trail'.
#
# The stripper is the SAME primitive admin-merge-gate.sh uses, now in the
# library rather than copied — two hand-maintained copies is exactly how one
# guard got the #315 fix and its sibling did not.
#
# NOT A WIDENING: prose followed by a real invocation still arms, pinned by its
# own case. And if the library ever lacks the function, LIB_OK is 0 and this
# guard degrades rather than scanning unstripped — the fail-closed direction.
CMD_SCAN=$(hook_strip_heredocs "$CMD")

# Fast path on the DECODED command, where the superset claim is provable: the
# rules below cannot match a command that lacks these literals. Zero subprocesses.
hook_armed "$CMD_SCAN" || allow

# The command MIGHT be in the guarded set, so the matchers below have to be
# trustworthy. A broken `grep` evaluates every rule FALSE and a broken `sed` or
# `awk` empties what they derive — all silent allows, and the EXIT trap does NOT
# catch them (measured: with `set -u` and no `set -e` a failed command does not
# abort; the script continues). Known-answer probes, executed, only on this path
# — so a broken sed refuses the guarded command and still allows `ls`.
BROKEN_TOOL=$(hook_probe_toolchain && hook_probe_awk) || {
  printf '%s\n' \
    "BLOCKED — guard degraded. This is NOT a verdict on your command." \
    "" \
    "$HOOK_NAME cannot trust its own matchers: '$BROKEN_TOOL' did not return the" \
    "right answer to a known-answer probe, and the rules in this guard are" \
    "'$BROKEN_TOOL' invocations — so they would all silently evaluate to 'no" \
    "match' and this command would be ALLOWED without ever being checked." \
    "" \
    "Repair '$BROKEN_TOOL' on PATH, then retry." \
    "" \
    "$HOOK_TW_WORKS" >&2
  trap - EXIT; exit 2
}


HOOK_CWD="$(pwd)"

# Split a command line into segments on UNQUOTED ; && || | & — one per line. A
# quote-state machine so a separator inside '...' or "..." does not split. Quote
# chars referenced as \047 / \042 to keep the awk program single-quote-clean.
split_segments() {
  awk '
  { n=length($0); seg=""; q=0; qc=""
    sq="\047"; dq="\042"
    for(i=1;i<=n;i++){
      c=substr($0,i,1); nx=substr($0,i+1,1)
      if(q){ seg=seg c; if(c==qc) q=0; continue }
      if(c==sq || c==dq){ q=1; qc=c; seg=seg c; continue }
      if(c=="&" && nx=="&"){ print seg; seg=""; i++; continue }
      if(c=="|" && nx=="|"){ print seg; seg=""; i++; continue }
      if(c==";" || c=="&" || c=="|"){ print seg; seg=""; continue }
      seg=seg c
    }
    print seg
  }'
}
blank() { printf '%s' "$1" | sed -E 's/"[^"]*"/_/g' | sed -E "s/'[^']*'/_/g"; }
resolve_dir() { local p="$1" _d=""
  # Expand a leading ~ / ~/ to $HOME as a shell would (#127 review SHOULD_FIX:
  # `cd ~/wt` was false-blocked because git -C sees a literal '~'). `~user` is
  # left as-is (bareword home-lookup is out of scope). Then: absolute as-is,
  # relative against the running cwd.
  case "$p" in "~") p="${HOME:-$1}";; "~/"*) p="${HOME:-~}/${p#\~/}";; esac
  # WINDOWS DRIVE PATHS ARE ABSOLUTE, AND THIS TEST DID NOT KNOW IT (#333/#292).
  # Git Bash accepts BOTH /c/Dev/x and C:/Dev/x for the same directory, and `cd`
  # takes either. Only /* and ~* counted as absolute, so C:/... fell to the
  # relative arm and was JOINED ONTO CWD:
  #   target: /c/Development/.../worktrees/322-gate/C:/Development/.../322-gate
  # It fails CLOSED — `:` is not legal in a Windows filename, so the joined path
  # never resolves and the guard blocks. But it blocks for the WRONG REASON, and
  # a guard that refuses the spelling the platform hands you is one people learn
  # to route around. Both spellings must normalise to the SAME string, or a
  # later text comparison reads one directory as two.
  case "$p" in
    [A-Za-z]:/*|[A-Za-z]:\\*)
      _d=$(printf %s "${p%%:*}" | tr A-Z a-z)
      p="/$_d/$(printf %s "${p#?:}" | sed "s#\\\\#/#g; s#^/##")" ;;
  esac
  case "$p" in /*|~*) printf '%s' "$p";; *) printf '%s/%s' "$2" "$p";; esac; }
# Path extractors read the RAW segment (quoted paths may contain spaces — this
# repo's own paths do: "Lettuce Labs"); quoted forms first, bareword last.
# THE VERB AND ITS OPTIONAL -Path PARAMETER (#360). `cd` plus the PowerShell
# directory cmdlets and aliases, matched case-insensitively per character because
# PowerShell is case-insensitive for both. `-Path` is optional and may be spelled
# `-Path`, `-path`, `-LiteralPath`; anything else beginning `-` is left alone so a
# real flag is not eaten as a directory.
#
# THE BAREWORD ARM STOPPING AT A SPACE IS CORRECT AND MUST STAY. An unquoted space
# IS an argument separator — `cd /c/Dev/Lettuce Build/x` is invalid shell and bash
# rejects it too, so truncating and then failing closed is right. This was briefly
# filed as a defect (#360) and withdrawn: the quoted arms above handle spaced paths,
# which is what a real command uses. Verified on a worktree whose own path contains
# a space: the quoted form resolves in full and is ALLOWED on a feature branch.
# The git executable as it is actually spelled on this platform: case-insensitive
# per character, optional .exe/.cmd. Used by the commit-verb match below and by the
# -C / --git-dir extractors, so all three agree on what "git" looks like.
_GIT='[Gg][Ii][Tt](\.([Ee][Xx][Ee]|[Cc][Mm][Dd]))?'
# THE VERB SET IS SHAPE-BASED, NOT A LIST (#360). A first cut enumerated
# cd/Set-Location/sl/chdir and a later measurement found it still allowed
# Push-Location, -LiteralPath, the abbreviated -Lit, and `cd -- <path>` onto main —
# the same exclude-list failure as the LICENSE-extension rows. So `*-Location`
# matches GENERICALLY (Set-, Push-, Pop-, and anything PowerShell adds later), and
# the optional parameter is any single `-Flag` or `--`, which covers -Path,
# -LiteralPath and every abbreviation PowerShell accepts without enumerating them.
_CDVERB='([Cc][Dd]|[Cc]hdir|[Ss][Ll]|[Pp]ushd|[Pp]opd|[A-Za-z]+-[Ll][Oo][Cc][Aa][Tt][Ii][Oo][Nn])'
_CDOPT='((--|-[A-Za-z]+)[[:space:]]+)?'
cd_path() { local s="$1" p
  p=$(printf '%s' "$s" | sed -nE "s/^[[:space:](]*${_CDVERB}[[:space:]]+${_CDOPT}\"([^\"]*)\".*/\4/p")
  [ -z "$p" ] && p=$(printf '%s' "$s" | sed -nE "s/^[[:space:](]*${_CDVERB}[[:space:]]+${_CDOPT}'([^']*)'.*/\4/p")
  [ -z "$p" ] && p=$(printf '%s' "$s" | sed -nE "s/^[[:space:](]*${_CDVERB}[[:space:]]+${_CDOPT}([^ ;&|]+).*/\4/p")
  printf '%s' "$p"; }
# git -C: the global -C must sit IMMEDIATELY after `git`, so `git commit -C
# <commit>` (reuse-message flag, -C AFTER the subcommand) is never taken as a dir.
gitC_path() { local s="$1" p
  # THE -C EXTRACTOR NEEDS THE SAME EXECUTABLE CLASS AS THE MATCHER (#360), and
  # missing it here is INVISIBLE rather than loud. Fixing only the arming screen and
  # the commit matcher left `GIT -C <main> commit` at exit 0: the hook armed, the
  # commit was detected, and then this extractor — still literal lowercase `git` —
  # found no target, so TDIR fell back to the RUNNING CWD and the guard resolved the
  # branch of whatever directory the session happened to be in. A feature-branch
  # session therefore ALLOWED a commit into main.
  #
  # Measured after fixing 407 and the arming screen but before fixing here:
  #   git -C <main-wt> commit       rc=2  blocked
  #   GIT -C <main-wt> commit       rc=0  ALLOWED     <- this
  #   git.exe -C <main-wt> commit   rc=0  ALLOWED     <- this
  #
  # Found by a second reader, not by my own probe: my cases all used `cd`, so every
  # one of them passed while this path stayed open. Capture group 4 because $_GIT
  # contributes two groups of its own.
  p=$(printf '%s' "$s" | sed -nE "s/.*(^|[[:space:]])${_GIT}[[:space:]]+-C[[:space:]]+\"([^\"]*)\".*/\4/p")
  [ -z "$p" ] && p=$(printf '%s' "$s" | sed -nE "s/.*(^|[[:space:]])${_GIT}[[:space:]]+-C[[:space:]]+'([^']*)'.*/\4/p")
  [ -z "$p" ] && p=$(printf '%s' "$s" | sed -nE "s/.*(^|[[:space:]])${_GIT}[[:space:]]+-C[[:space:]]+([^ ;&|]+).*/\4/p")
  printf '%s' "$p"; }
gitdir_path() { local s="$1" p
  p=$(printf '%s' "$s" | sed -nE 's/.*--git-dir[= ]+"([^"]*)".*/\1/p')
  [ -z "$p" ] && p=$(printf '%s' "$s" | sed -nE "s/.*--git-dir[= ]+'([^']*)'.*/\1/p")
  [ -z "$p" ] && p=$(printf '%s' "$s" | sed -nE 's/.*--git-dir[= ]+([^ ;&|]+).*/\1/p')
  printf '%s' "$p"; }

# ---- Walk the segments, tracking cwd; resolve each commit at its own target ---
CUR="$HOOK_CWD"
FOUND=0
ADV_KIND=""; ADV_TDIR=""; ADV_GD=""; ADV_BR=""
while IFS= read -r SEG; do
  SEGB=$(blank "$SEG")
  # A `cd` segment updates the running cwd for everything after it (like a shell).
  SEGT="${SEGB#"${SEGB%%[![:space:](]*}"}"
  # POWERSHELL DIRECTORY CMDLETS COUNT AS `cd` (#360). This case matched the literal
  # lowercase token only, so `Set-Location <main>; git commit` left the running cwd at
  # the SESSION directory and the guard resolved the branch of the wrong repo. Measured
  # on canon at 226cf45, one worktree on main and one on a feature branch:
  #
  #   cd <main-wt> && git commit                rc=2  blocked   <- the only form that worked
  #   Set-Location <main-wt>; git commit        rc=0  ALLOWED
  #   sl <main-wt>; git commit                  rc=0  ALLOWED
  #   Set-Location -Path <main-wt>; git commit  rc=0  ALLOWED
  #
  # Fails in the DANGEROUS direction — a commit that lands on main is passed — and this
  # session's shell is PowerShell-primary, so these are the ordinary spelling here, not
  # an exotic one.
  #
  # Cmdlet and parameter names are CASE-INSENSITIVE in PowerShell, so the alternation
  # carries both cases per character rather than folding the whole pattern: `case` is a
  # glob, and a blanket fold is what would also swallow tokens this guard must keep
  # distinguishing elsewhere.
  # The `case` is a GLOB, so it cannot use $_CDVERB (an ERE). It is kept in sync by
  # the cd-verb agreement case in the probe suite, which asserts every verb the ERE
  # accepts is also taken by this dispatch — the two drifting apart would mean a
  # segment is recognised as a cd for path extraction and not for cwd tracking, or
  # the reverse.
  if printf '%s' "$SEGT" | grep -Eq "^${_CDVERB}([[:space:]]|$)"; then
    P=$(cd_path "$SEG")
    if [ -n "$P" ]; then
      CUR=$(resolve_dir "$P" "$CUR")
    else
      # A RECOGNISED DIRECTORY CHANGE WHOSE TARGET WE COULD NOT READ MUST NOT LEAVE
      # THE CWD AT ITS OLD VALUE (#360). Silently keeping the session cwd is how
      # `Set-Location <main>` passed: the guard went on to resolve the branch of the
      # wrong directory and allowed a commit onto main. Canon already fails closed on
      # an unresolvable TARGET; this is the same principle one step earlier, on an
      # unreadable cd. Poisoning CUR makes the later resolve fail closed rather than
      # answer confidently about a directory the command never entered.
      CUR="__UNRESOLVABLE_CD__"
    fi
    continue
  fi
  # Is THIS segment a commit-creating git command? Detect on the blanked copy so
  # a token inside a quoted value can't fire. Guarded forms: `commit`,
  # `commit-tree`, and the `--continue` resume forms of cherry-pick/revert/
  # rebase/merge. `commit-graph` is excluded (the trailing class requires
  # space/end, and `-graph` is neither). NOTE: the BASE forms
  # (`git merge <branch>`, `git cherry-pick <sha>`, `git revert <ref>`, plain
  # `git rebase`) also create commits but are NOT yet caught — a pre-existing
  # gap (the old `git +commit` matcher missed them too), tracked in #132 because
  # closing it needs per-subcommand flag parsing.
  # THE EXECUTABLE TOKEN WAS BARE AND CASE-SENSITIVE (#360). `GIT commit` and
  # `git.exe commit` never reached this class at all, so both landed a commit on main
  # unblocked. Measured on canon at 226cf45 against a worktree on main:
  #   cd <main-wt> && git commit       rc=2  blocked
  #   cd <main-wt> && GIT commit       rc=0  ALLOWED
  #   cd <main-wt> && git.exe commit   rc=0  ALLOWED
  #
  # ⚠️ DELIBERATELY NOT `grep -i`. Case-folding the WHOLE pattern is the obvious fix
  # and it is wrong here: the sibling guard's branch rule matches ` -[a-zA-Z]*D` to
  # block force-delete while permitting the safe lowercase `-d`, and a blanket fold
  # collapses those into an over-block. The case classes go on the PROGRAM NAME ONLY,
  # with an optional Windows extension, leaving every flag and subcommand matched
  # exactly as before.
  if printf '%s' "$SEGB" | grep -Eq "(^|[[:space:](])${_GIT}[[:space:]]([^[:space:]]+[[:space:]])*commit(-tree)?([[:space:]]|$)" \
     || printf '%s' "$SEGB" | grep -Eq "(^|[[:space:](])${_GIT}[[:space:]].*(cherry-pick|revert|rebase|merge).*--continue"; then
    FOUND=1
    # The commit's dir: this segment's OWN -C/--git-dir override, else the
    # running cwd. -C/--git-dir are relative to the running cwd, as git resolves them.
    CF=$(gitC_path "$SEG"); GD=$(gitdir_path "$SEG")
    TGD=""; TDIR="$CUR"; TKIND="cwd"
    if [ -n "$CF" ]; then TDIR=$(resolve_dir "$CF" "$CUR"); TKIND="-C"
    elif [ -n "$GD" ]; then TGD=$(resolve_dir "$GD" "$CUR"); TKIND="git-dir"
    elif [ "$CUR" != "$HOOK_CWD" ]; then TKIND="cd"; fi
    # Run git against whichever target spelling governs THIS segment, so the
    # unborn-HEAD probes below cannot drift from the resolution above.
    git_at() { if [ -n "$TGD" ]; then git --git-dir="$TGD" "$@"; else git -C "$TDIR" "$@"; fi; }
    if [ -n "$TGD" ]; then DISP="$TGD"; else DISP="$TDIR"; fi
    BR=$(git_at rev-parse --abbrev-ref HEAD 2>/dev/null); RC=$?
    # UNBORN HEAD — a `git init`ed repo with nothing committed yet. `rev-parse
    # --abbrev-ref HEAD` exits 128 with empty output there, so a repo's GENESIS
    # commit used to fall through to the unresolvable handler below, whose
    # fail-direction keys on TKIND: waved through with no redirection (a hole —
    # the first commit of every new repo landed on main unchecked, the one thing
    # this guard exists to stop), and BLOCKED with a cd/-C (a false positive on
    # unavoidable work). One operation, two answers, decided by command SPELLING
    # rather than effect — the #127 class, re-entering through a path that
    # rework did not cover. `symbolic-ref --short HEAD` still names the branch on
    # an unborn HEAD, so the state is detected rather than guessed at.
    UNBORN=0
    if [ "$RC" -ne 0 ] || [ -z "$BR" ]; then
      if SBR=$(git_at symbolic-ref --short HEAD 2>/dev/null) && [ -n "$SBR" ] \
         && ! git_at rev-parse --verify -q HEAD >/dev/null 2>&1; then
        BR="$SBR"; RC=0; UNBORN=1
      fi
    fi
    if [ "$UNBORN" -eq 1 ]; then
      # An unborn HEAD is NOT the same thing as a repo's genesis, and #185's
      # review proved it: `git checkout --orphan <name>` (and `git worktree add
      # --orphan`) reproduce the identical signature — abbrev-ref rc=128,
      # symbolic-ref resolving, HEAD unverifiable — in a repo with full history.
      # Keying the escape hatch on "HEAD unresolvable" alone therefore NARROWED
      # the guard: an orphan checkout named `master` in a main-default repo went
      # from BLOCK to ALLOW under the -C/cd spellings. So genesis is the STRICTER
      # question: does this repo have ANY ref yet? Only a repo with none is at
      # its first commit. That also keeps the `git init` + `remote add` + `fetch`
      # case honest — remote history exists there, `git checkout -b <b>
      # origin/main` IS available, and the rule below should apply normally.
      # Scoped to refs/heads + refs/remotes on purpose: those are the refs the
      # block message's own remediation names (`git checkout main`, `origin/main`),
      # i.e. the ones you can actually branch FROM. An unqualified ref count also
      # counts tags and notes, so a genuine first-commit repo holding only a tag
      # would be blocked with a remediation that cannot work — reproducing this
      # PR's own bug in a narrower window (#185 round 2).
      if [ -z "$(git_at for-each-ref --count=1 --format='%(refname)' refs/heads refs/remotes 2>/dev/null)" ]; then
        # GENESIS — allowed deliberately and identically for every spelling. The
        # branch rule presupposes a main to branch FROM and there is none: with
        # no refs at all, `git checkout -b` only renames the unborn ref and there
        # is no base to open a PR against, so the flow this guard funnels work
        # into cannot apply and blocking would demand an impossible remediation.
        # Not recorded as an advisory target (no HEAD to count behind-ness from).
        continue
      fi
      # ORPHAN (or unborn-with-fetched-refs): fall through with BR set to the
      # symbolic name, so an orphan named main/master is blocked exactly like any
      # other commit on it — the pre-fix behaviour for the redirected spellings,
      # now applied to every spelling instead of depending on which was used.
    fi
    case "$BR" in
      main|master)
        cat >&2 <<EOF
BLOCKED: direct commit on '$BR' (worktree hygiene, patterns/hooks-guardrails.md).
  target: $DISP → $BR
Every task gets its own branch/worktree created from up-to-date main, unless the
human explicitly said otherwise. Create one first:
  git checkout main && git pull origin main && git checkout -b <type>/<id>-<kebab-title>
(If you meant to commit inside a worktree, run the commit AGAINST that worktree —
'cd <worktree> && …' or 'git -C <worktree> …' — so this guard resolves ITS branch.)
EOF
        exit 2 ;;
    esac
    if [ -z "$BR" ] || [ "$RC" -ne 0 ]; then
      # Unresolvable. Fail OPEN only for a plain commit whose cwd simply isn't a
      # repo (no explicit redirection — it will error on its own; blocking every
      # commit outside a repo would be wrong). An EXPLICIT cd/-C/--git-dir target
      # that did not resolve fails toward BLOCKING (a hygiene guard's safe side).
      if [ "$TKIND" = "cwd" ]; then :; else
        cat >&2 <<EOF
BLOCKED: could not resolve the branch for the commit target (worktree hygiene).
  target: $DISP  (from a '$TKIND' redirection) — not a resolvable git worktree
This guard blocks toward safety when it cannot confirm the target branch. If the
path is correct and intentional, verify it is a git worktree; otherwise drop the
-C/--git-dir/cd redirection so the guard can resolve the branch from your cwd.
EOF
        exit 2
      fi
    else
      ADV_KIND="$TKIND"; ADV_TDIR="$TDIR"; ADV_GD="$TGD"; ADV_BR="$BR"
    fi
  fi
done < <(printf '%s\n' "$CMD_SCAN" | split_segments)

[ "$FOUND" -eq 1 ] || allow   # no commit-creating segment: nothing this guard covers

# Advisory (non-blocking): warn when the last resolved commit target has drifted
# far behind main — a signal the work may be in a stale or wrong worktree.
if [ -n "$ADV_BR" ]; then
  if [ -n "$ADV_GD" ]; then BEHIND=$(git --git-dir="$ADV_GD" rev-list --count HEAD..origin/main 2>/dev/null || echo 0)
  else BEHIND=$(git -C "$ADV_TDIR" rev-list --count HEAD..origin/main 2>/dev/null || echo 0); fi
  if [ "${BEHIND:-0}" -gt 30 ] 2>/dev/null; then
    echo "[worktree-hygiene] ADVISORY: '${ADV_GD:-$ADV_TDIR}' ($ADV_BR) is $BEHIND commits behind origin/main — verify you are in the intended worktree/branch before continuing." >&2
  fi
fi
# Every commit-creating segment resolved to a non-main branch. This is the one
# place this guard may say "allowed"; disarming the trap makes it a claim.
allow
