#!/bin/bash
# DOCTRINE §2 git guards — blocks destructive git operations at the harness level.
# PreToolUse hook (matcher: Bash). Exit 2 = block; the stderr message reaches the agent.
# When it cannot READ the command (no JSON parser, a broken library, a broken
# matcher) it refuses the commands it cannot clear and allows everything it can
# still classify as outside the guarded set — so the harness is never bricked and
# the repair commands keep working. It does NOT fail open; that was issue #181.
#
# The rules match dangerous git SUBCOMMANDS + flags on ARGV POSITION, not raw
# substring: they run against $SCAN, a copy of the command with quoted strings
# blanked to `_`. This kills the false-positive class where a banned token appears
# only inside a commit MESSAGE body — `git commit -m "... git push --force ..."`,
# `git commit -m "why git branch -D is banned"` — which used to trip rules 1/5 and
# forced authors to route messages through --body-file. A real dangerous flag is an
# UNQUOTED argv token (`--force`, `-D`, `--hard`) and survives blanking; only quoted
# content (messages, refspecs, paths) is neutralized. Same technique the sibling
# worktree-hygiene-guard.sh uses for the same reason. Branch-context checks read the
# live repo (git rev-parse), not $SCAN, so they are unaffected. Limitation (shared
# with the sibling guard, and acceptable for a footgun guard vs. a deliberate
# evader): a flag someone QUOTES (`git push "--force"`) is not matched, and mixed
# nested quotes can mis-pair — neither is an accidental-mistake shape.
set -u
set -f  # noglob: rule 7 iterates command tokens — a literal '*' target must stay literal, not expand against the cwd

# ── #181: the guard must PROVE it finished evaluating ───────────────────────
# This hook used to open `command -v jq … || exit 0`. Exit 0 is ALLOW, so with jq
# unreachable it permitted every force-push, silently, forever. It now PARSES
# FIRST and falls back to a raw screen only when no parser answered — see
# lib-hook-input.sh for the two rules (never report an unearned verdict; never
# brick the harness) and why neither one alone is sufficient.
#
# ORDER MATTERS: the raw screen gates ONLY the degraded path. An earlier draft
# pre-screened before parsing, which was an enforcement REGRESSION on healthy
# machines — a `\u`-escaped force-push (legal JSON, which jq decodes and this
# guard blocks today) contains none of the raw tokens, so it would have exited 0
# before jq was ever invoked. Verified by execution, not assumed.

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

HOOK_NAME='git-doctrine-guard.sh'
# The degraded screen's vocabulary. Every rule below requires the literal `git`
# plus one of these substrings, so a payload holding none of them cannot decode
# to a command any rule matches. THE PARSED PATH USES THE SAME LIST against the
# DECODED command, which is what keeps the two in step: a rule added without its
# token here is allowed by the fast path, so THAT RULE'S OWN TEST CASE FAILS
# immediately. The binding is automatic — it does not depend on anyone
# remembering to update a second place.
HOOK_FIELD='command'
# Screened CASE-INSENSITIVELY — `hook_armed` compares with `case`, and this file
# OVERRIDES `hook_armed` after the HOOK-SKELETON block to fold case for exactly
# that comparison (#366; see the override for why the fold is scoped there and
# not set file-globally). Without the fold this one lowercase literal was the
# whole under-block: `GIT push --force` contains no `git`, so it never armed, and
# every rule below was unreachable for it. The token stays spelled once and in
# lower case because the fold, not the spelling, is what makes it match — writing
# `GIT` here too would be an enumeration, and `HOOK_TW_ALL` is an AND-list, so it
# could not express the alternation anyway.
HOOK_TW_ALL='git'
# `alias.` joins the set because an inline alias definition hides the subcommand
# entirely — `git --config-env=alias.p=X p` contains NO guarded keyword and so
# exited at the fast path before rule 5b could see it. Arming only decides which
# commands get EVALUATED; the rules still decide the verdict, and `alias.` (with
# the dot) is specific enough not to match inside ordinary flags.
# The last token is a LINE CONTINUATION, spelled as the four bytes it occupies in
# the raw JSON (backslash backslash backslash n). A continuation can split ANY
# keyword across the join — `git che\<nl>ckout` is `checkout` to the shell and to
# no substring screen — so without it the DEGRADED path (no jq) exited 0 on a
# command it could not read, which is the one thing that contract forbids. It
# belongs HERE and not in hook_armed: that function is inside the HOOK-SKELETON
# block pinned byte-identical across all four hooks, and editing it there reds
# the drift check and drags the two PARKED merge-gate hooks into this PR.
# Per-hook vocabulary is the sanctioned way to say this.
HOOK_TW_ANY='push reset clean branch checkout restore rebase gpgsign gpg-sign alias. \\\n'
# HOOK_TW_FOLD IS DECLARED HERE, NOT INHERITED. The skeleton reads
# `${HOOK_TW_FOLD:-0}`, so with no assignment in this file the value comes from
# the CALLER'S ENVIRONMENT - an exported HOOK_TW_FOLD=1 would switch this guard
# into fold mode from outside. That is the same defect class this PR names for
# the locale: an enforcement surface whose verdict depends on the caller's
# environment is not an enforcement surface. This guard does not want the fold,
# and now says so in a way the environment cannot override.
HOOK_TW_FOLD=0
HOOK_TW_WORKS='Only commands containing `git` AND one of
push|reset|clean|branch|checkout|restore|rebase|gpgsign|gpg-sign reach this
guard. Package installs, tests, greps, reads, `gh`, `git status`, `git diff` and
`git switch` are unaffected — so you can run the installer yourself.'

# HOOK_DIR by pure parameter expansion, NOT `dirname`. With `dirname` absent (the
# empty-PATH case this change exists for) `$(dirname …)` is empty and
# `cd "" && pwd` succeeds, returning the SESSION CWD — so the old form would
# source lib-hook-input.sh from whatever directory the agent happened to be in.
# That is arbitrary-code execution on every Bash call, on exactly the degraded
# path being fixed. Parameter expansion has no PATH dependency at all.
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

# ── #366: the arming VOCABULARY folds case; the JSON KEY WALK must not ──────
# `hook_armed` is the screen that decides whether a command is evaluated at all,
# and it compares with `case $r in *"git"*` — case-sensitively. That is where the
# capitalisation half of #366 actually lived: `GIT push --force` contains no
# `git`, so it never armed and no rule was ever reached. `hook_armed` is inside
# the HOOK-SKELETON block pinned byte-identical across four guards, so the fold
# has to come from outside it, and this override is that.
#
# THE FIRST CUT OF THIS FIX SET `shopt -s nocasematch` FILE-GLOBALLY, AND THAT WAS
# A FAIL-OPEN STRICTLY WORSE THAN THE DEFECT IT CLOSED. Bash folds `case` under
# that option and does NOT fold `${var#pattern}`, and the skeleton pairs the two
# in both payload walks:
#     case $rest in *"\"$HOOK_FIELD\""*) ;; *) break ;; esac
#     rest=${rest#*"\"$HOOK_FIELD\""}
# A payload carrying a CASE-VARIANT of the key — `{"command":"ls","description":
# "Command"}`, or a bare `{"Command":…}` — then matched the loop guard forever
# while the strip never advanced. Measured on this tree, against the same payload
# the pre-change guard answered in milliseconds:
#     baseline rc=0 (fast)   |   global-nocasematch rc=137 after a 12s spin
# and SIGTERM did not stop it, because `trap … EXIT TERM INT HUP` routes the
# signal straight back into `degraded_decide` → `hook_any_armed` → the same loop.
# Only SIGKILL ends it, and the harness reads any non-2 exit as ALLOW — so the
# option turned the one path whose stated contract is "never fail open" into a
# fail-open that also hangs the session. Found by this PR's own adversarial
# review; the audit that missed it checked every `case` for whether it could
# MISMATCH and never asked whether a folded `case` was paired with an unfolded
# ADVANCE.
#
# So the fold is scoped to the one function that needs it and has no advance in
# it: `hook_armed` is pure `case` tests over a string it never consumes. The key
# walk keeps its exact-case comparison, which is also correct on the merits —
# JSON object keys ARE case-sensitive, so `"Command"` is genuinely not the
# `command` field and must not be read as one.
#
# The body is a copy of the skeleton's, which is a drift risk taken deliberately
# and then closed mechanically. tests/run.sh does NOT assert the two are byte-equal
# — they are not, and cannot be: this copy drops the skeleton's explanatory
# comments and the `shopt` pairs change the brace shape, so a text comparison would
# be a pin that has to be rewritten every time either side is touched, which is a
# pin nobody keeps. It asserts the property that actually matters instead, over a
# corpus: the override ARMS WHENEVER THE SKELETON WOULD, and additionally arms on
# case variants. Monotonic superset, so this override can only ever cause more
# commands to be evaluated, never fewer — and a future edit that makes it narrower
# than the skeleton reds the suite.
hook_armed() {
  local r="$1" t _lcs=0 _lco=''
  # THE LOCALE IS PINNED WITH THE FOLD, and it has to be pinned HERE (#370).
  # bash's case-insensitive match is locale-sensitive and takes the wide-char
  # path only when the SUBJECT holds a multibyte character. In a dotless-i locale
  # towlower('I') is U+0131, so `GIT` stops matching `git` the moment the command
  # also carries any non-ASCII byte. Measured before this pin existed, on this
  # very function: an uppercase program name plus one accented argument was
  # ALLOWED past the force-push rules under LC_ALL=tr_TR.utf8, while every
  # lower-case and every ASCII control still refused. That is #360's bypass,
  # reachable from nothing more exotic than a developer's ambient LANG.
  #
  # The skeleton's hook_armed pins it too, but THIS definition SHADOWS the
  # skeleton's — it is the second of two in this file, and bash takes the last —
  # so the skeleton's pin never runs here and cannot cover this.
  #
  # Saved and restored on every exit path, beside the `shopt` it pairs with, so
  # the guard does not mutate the environment it was called in. `_lco` is
  # initialised to '' because `set -u` is on and the restore reads it on the path
  # where LC_ALL was never set. If a signal lands mid-screen the EXIT trap clears
  # the fold and LC_ALL is left at C, which is the fail-CLOSED direction.
  #
  # `LC_ALL=C` is a shell assignment, not an external binary, so the empty-PATH
  # contract this guard runs under is untouched.
  [ -n "${LC_ALL+x}" ] && { _lcs=1; _lco=$LC_ALL; }
  LC_ALL=C
  shopt -s nocasematch
  case $r in *'\u'*) shopt -u nocasematch; LC_ALL=$_lco; [ "$_lcs" = 1 ] || unset LC_ALL; return 0 ;; esac
  for t in $HOOK_TW_ALL; do case $r in *"$t"*) ;; *) shopt -u nocasematch; LC_ALL=$_lco; [ "$_lcs" = 1 ] || unset LC_ALL; return 1 ;; esac; done
  for t in $HOOK_TW_ANY; do case $r in *"$t"*) shopt -u nocasematch; LC_ALL=$_lco; [ "$_lcs" = 1 ] || unset LC_ALL; return 0 ;; esac; done
  [ -n "$HOOK_TW_ANY" ] || { shopt -u nocasematch; LC_ALL=$_lco; [ "$_lcs" = 1 ] || unset LC_ALL; return 0; }
  shopt -u nocasematch
  LC_ALL=$_lco; [ "$_lcs" = 1 ] || unset LC_ALL
  return 1
}

# ── the option must also be cleared on the SIGNAL path (#366 round 4) ───────
# `shopt` state is process-global, and the restores above are ordinary statements.
# A TERM/INT/HUP arriving between `shopt -s` and whichever restore would have run
# enters the trap with folding STILL ON — and the skeleton's trap calls
# `degraded_decide` -> `hook_any_armed`, which is the folded-`case`/unfolded-
# `${rest#…}` walk. So a signal in that window reopens the exact non-terminating
# fail-open round 1 was about, without any code being wrong at rest. Confirmed by
# reproduction: bash runs a trapped handler with the option still set.
# The skeleton's `trap` is inside the byte-identical block, so this RE-REGISTERS
# it here rather than editing it, which keeps all four guards' skeletons equal.
# `$?` IS CAPTURED FIRST, and that is load-bearing rather than tidy: `shopt -u`
# succeeds and would otherwise overwrite the status, turning every rule's exit 2
# into `on_exit 0` — i.e. every real BLOCK would be re-decided as a degraded run
# and the block message replaced. That would have been a far worse bug than the
# race it fixes, so the passthrough is asserted in tests/run.sh.
trap '_oc=$?; shopt -u nocasematch; on_exit $_oc' EXIT TERM INT HUP

# ── library ────────────────────────────────────────────────────────────────
# Verified by an EOF SENTINEL plus `declare -F` for EVERY function used — not
# one. PR #179's review found the single-function form: the guard checked
# `hook_command` while the code below called `hook_scan_text`, so a library
# truncated between the two passed the check and force-push exited 0.
LIB_OK=0
if [ -n "$HOOK_DIR" ] && [ -r "$HOOK_DIR/lib-hook-input.sh" ]; then
  . "$HOOK_DIR/lib-hook-input.sh" 2>/dev/null
  if [ "${HOOK_INPUT_LIB_LOADED:-}" = '1' ] \
     && declare -F hook_json_field      >/dev/null 2>&1 \
     && declare -F hook_probe_toolchain >/dev/null 2>&1 \
     && declare -F hook_degraded_message>/dev/null 2>&1 \
     && declare -F hook_advisory_once   >/dev/null 2>&1; then LIB_OK=1; fi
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

# Fast path on the DECODED command, where the superset claim is genuinely
# provable: $SCAN is $CMD with quoted spans replaced by `_`, replacement only
# removes characters, and every token is [a-z-] so it cannot contain `_`;
# therefore a token matched in $SCAN is present verbatim in $CMD. No escape
# question arises — this string is already decoded. Costs zero subprocesses, so
# the common case is now cheaper than before this change.
# The fast path screened the UN-NORMALISED command, so a guarded keyword split
# by a shell line continuation — `git cle\<newline>an -fd`, which the shell runs
# as `git clean -fd` — did not look guarded and exited 0 here, before any rule
# and before the normalisation below ever happened. Arm on the deleted-join copy
# as well whenever a continuation is present. This only ever ARMS MORE: a
# command already armed on $CMD takes the first branch unchanged.
if ! hook_armed "$CMD"; then
  case $CMD in
    *\\$'\n'*) hook_armed "${CMD//\\$'\n'/}" || allow ;;
    *)          allow ;;
  esac
fi

# The command MIGHT be in the guarded set, so the matchers below have to be
# trustworthy. A broken `grep` evaluates every rule FALSE and a broken `sed`
# empties $SCAN — both are silent allows, and the EXIT trap does NOT catch them
# (measured: with `set -u` and no `set -e` a failed command does not abort; the
# script continues). Known-answer probes, executed, only on this path — so a
# broken sed refuses `git push` and still allows `ls`.
BROKEN_TOOL=$(hook_probe_toolchain) || {
  printf '%s\n' \
    "BLOCKED — guard degraded. This is NOT a verdict on your command." \
    "" \
    "$HOOK_NAME cannot trust its own matchers: '$BROKEN_TOOL' did not return the" \
    "right answer to a known-answer probe, and every rule in this guard is a" \
    "'$BROKEN_TOOL' invocation — so they would all silently evaluate to 'no match'" \
    "and this command would be ALLOWED without ever being checked." \
    "" \
    "Repair '$BROKEN_TOOL' on PATH, then retry." \
    "" \
    "$HOOK_TW_WORKS" >&2
  trap - EXIT; exit 2
}

# Blank quoted strings so the rules below see argv structure, not message text
# (double-quoted first, then single — matching worktree-hygiene-guard.sh's blank()).
# A backslash-newline is a CONTINUATION (one command); a bare newline is a
# SEPARATOR. Both were mishandled. Rule 7's per-segment walk reads line by line,
# so `git checkout \<newline>  -- .` put the verb on one line and the target on
# the next, the target line had no `git`, and a mass discard the OLD guard
# refused was ALLOWED -- a monotonicity regression this change introduced and its
# own differential corpus was blind to (it contained no multi-line command).
# Joining continuations also newly blocks `git push \<newline> --force`.
# The bare newline becomes `;` rather than a space DELIBERATELY: every rule below
# is bounded by `[^|;&]*`, so `;` stops a match at the command boundary. Using a
# space would let `git push<newline>echo --force` match rule 1 across two
# unrelated commands.
CMDJ=${CMD//\\$'\n'/ }
CMDJ=${CMDJ//$'\n'/;}
SCAN=$(printf '%s' "$CMDJ" | sed -E 's/"[^"]*"/_/g' | sed -E "s/'[^']*'/_/g")

# ── git's GLOBAL OPTIONS hid the subcommand from every rule below ───────────
# Measured on this tree, all ALLOWED before this change:
#   git -C /tmp/x push --force origin main      git --no-pager clean -fd
#   git -c core.pager=cat push --force          git -C /tmp/x branch -D feat
#   git -C /tmp/x reset --hard origin/main
# Every rule anchored on `git +<subcommand>`, and git's grammar allows a run of
# global options in between (git(1) SYNOPSIS). One `-C` — the most ordinary
# spelling there is when driving another worktree — defeated all six destructive
# rules at once. This is #175's defect class in the sibling guard, found by
# sweeping rather than by report, and it is wider there than in #175 itself.
#
# The fix is a SECOND scan with the global-option run collapsed, NOT a rewrite of
# the anchors — and the rules test BOTH copies. That union is what makes this
# change monotonically safe: collapsing text can only bring `git` closer to its
# subcommand, but it can also DELETE a token a rule needs. Rule 6 is the live
# proof — `git -c commit.gpgsign=false commit -m x` matches on $SCAN and would
# NOT match on the collapsed copy, because the collapse removes the very `-c`
# it keys on. Testing both means no input that blocked before can pass now.
#
# The option list is ENUMERATED, not `--[a-z-]+`: a wildcard would let the
# collapse skip over a subcommand and match a rule across it.
# `--git-dir` IS included, and the first cut's comment claiming otherwise was
# simply wrong about this file: it said rule 6 and the sibling guard read it
# where it stands, but `grep -n 'git-dir'` in THIS file returns nothing — only
# worktree-hygiene-guard.sh reads it, and that guard keeps its own copy out of
# its collapse for exactly that reason. Excluding it here bought nothing and
# cost a hole: `git --git-dir=/x push --force` left `push` non-adjacent.
# A global option's VALUE may carry a BACKSLASH-ESCAPED SPACE — `git -C /tmp/my\\ dir
# push --force` is an ordinary spelling for a path with a space in it. A value
# class that stops at the first whitespace lexes that as ending at `my\\`, so the
# collapse ate `-C /tmp/my\\ ` and left `git dir push --force`: `push` is not
# adjacent to `git` on EITHER copy, and all six destructive rules silently
# reopened. That is a fail-OPEN with no cap refusal and no degraded message —
# one backslash from this PR's own headline example. The class therefore
# consumes `\\<char>` pairs as single units. POSIX leftmost-longest picks the
# whole value, and the union matcher keeps this monotonic: a collapse that eats
# MORE can only add blocks, never remove one, because every rule still sees $SCAN.
# ── the PROGRAM NAME token (#366) ───────────────────────────────────────────
# Every rule in this file used to spell the program as the three bytes `git`,
# case-sensitive and unanchored. That is wrong in BOTH directions at once, and
# fixing either half alone makes the other worse:
#   under-block  GIT / Git / git.exe / git.cmd / git.bat  ran every prohibited
#                operation and exited 0
#   over-block   digit / legit / mygit / 4git inherited every git rule, so
#                `legit push --force` — not git at all — was REFUSED
# So the token is stated as the PROPERTY rather than enumerated as spellings,
# once, here, and every rule below composes it. That is deliberate: #349's money
# vocabulary has the identical shape (`wallet` over-matches, `(^|/)payment`
# under-matches) for the identical reason — patterns authored by listing examples.
#
# `\b` is NOT used. It is a GNU extension: BSD sed reads it as a literal `b`, the
# substitution silently no-ops, and the rule reports "no match" having never
# looked — the same dialect trap already recorded at collapse_gopts below, and
# this token has to work in `sed -E` as well as `grep -E`. A negated class is
# POSIX ERE and says the same thing: the character before the program name cannot
# be part of a word. `/usr/bin/git` and `$(git …)` still resolve to git, because
# `/` and `(` are not word characters; `mygit` and `4git` do not, because `y` and
# `4` are. The class CONSUMES that character, which is harmless — no rule takes a
# backreference across it.
_PROG='[Gg][Ii][Tt](\.([Ee][Xx][Ee]|[Cc][Mm][Dd]|[Bb][Aa][Tt]))?'
# `_` IS A BOUNDARY HERE, and it is the one character that must not be read as a
# word character in THIS file. Line ~398 blanks every quoted string to a literal
# `_` before any rule runs (`SCAN`, and identically `SCAN_D` and `SCAN7`), so the
# underscore is not ordinary text — it is this guard's own sentinel for "a quoted
# span stood here". The first cut of #366 wrote `[^[:alnum:]_]`, copying the word
# characters `\b` uses, and thereby made every destructive rule blind to a git
# invocation with a quote adjacent to it. `""git push --force` is an ORDINARY bash
# command — the empty quotes are removed during quote removal, and `""git
# --version` prints `git` — but it reaches the rules as `_git push --force`, and
# `_` was excluded, so nothing matched. Measured against the merge base: every
# destructive rule went 2 -> 0 at once (push --force, clean -fd, branch -D,
# reset --hard, checkout ., restore ., rebase -i, the alias definition), and the
# `''git` spelling with it. A strict narrowing, in precisely the under-block
# direction #366 exists to close, introduced by the fix for it. Found by this
# PR's adversarial review.
# The trade is deliberate and SMALLER THAN IT LOOKS: a program genuinely named
# `my_git` or `_git` blocks. Measured, it blocked on the merge base too — the old
# unanchored substring caught it — so this is not a regression against main, only
# a cost against the narrower class rejected above. It is the fail-CLOSED side, it
# is vanishingly rare next to quoting, and for a guard whose contract is never to
# fail open it is the correct direction to be wrong in. Pinned in both directions
# in tests/run.sh so the next edit reverses it on purpose rather than by accident.
_NW='(^|[^[:alnum:]])'
_G="${_NW}${_PROG}"

VAL='((\\.)|[^[:space:];&|])+'
VAL_OPT='((\\.)|[^[:space:];&|])*'
GOPT="-c[[:space:]]+$VAL|-C[[:space:]]+$VAL|--git-dir([= ]$VAL)|--exec-path(=[^[:space:]]*)?|--(work-tree|namespace|super-prefix|config-env|attr-source)([[:space:]]+$VAL|=$VAL_OPT)|--no-pager|--paginate|-p|-P|--no-replace-objects|--bare|--literal-pathspecs|--glob-pathspecs|--noglob-pathspecs|--icase-pathspecs|--no-optional-locks|--no-lazy-fetch|--no-advice"
# A RUN must collapse — `git -c a.b=c -c d.e=f -C /p commit` needs three passes,
# and #175's own reproduction table has exactly that row. The loop is in BASH,
# not sed: `sed -E ":a; …; ta"` is a GNU-ism, and BSD sed (macOS) reads the whole
# rest of the expression as a LABEL NAME, errors to stderr, and emits the input
# UNCHANGED. Caught here by execution — the first cut used it, every collapse
# silently no-op'd, SCAN_G equalled SCAN, and the union degraded back to exactly
# the six holes this block exists to close, with the suite none the wiser. Same
# portability trap as the `\b` one recorded at admin-merge-gate.sh's MERGE_TAIL.
collapse_gopts() {
  local s="$1" prev='' i=0
  # Each pass removes at least one option, so this terminates on its own; the
  # cap only bounds a pathological input. It used to be 16 and to FAIL OPEN when
  # reached: 17 repetitions of `-c a.b=c` left one option uncollapsed, the
  # subcommand stayed non-adjacent, and `git <17 options> push --force` was
  # ALLOWED. Demonstrated by the cross-model security pass, exit 0 at 17 and
  # exit 2 at 16 — a cliff, which is the signature of a cap that decides.
  # Now: a much higher bound, AND reaching it is a REFUSAL, not a shrug. A
  # command the guard could not finish normalising is one it cannot clear.
  while [ "$s" != "$prev" ] && [ "$i" -lt 128 ]; do
    prev="$s"
    # The class ADMITS `;`, `&` and `|`. A separator is a command boundary, so
    # the `git` after one starts a command exactly as a space-separated one does
    # — and this guard's own newline→`;` conversion produces `;git` with no
    # space, so excluding separators made the collapse blind to every multi-line
    # command whose git call was not on the first line.
    # The class admits every COMMAND BOUNDARY, and a backtick is one. Omitting it
    # left `echo `git -C <path> push --force`` allowed while `$(...)` was already
    # covered, because `(` happened to be in the class — the same defect as the
    # `;git` case one character over. The rule this class encodes is "a boundary",
    # so it is spelled that way rather than enumerated again.
    # #366: the boundary class used to be ENUMERATED — space, `;`, `&`, `|`, `(`,
    # backtick — and the program name was the literal lowercase `git`. Both halves
    # leaked. `/usr/bin/git -C /tmp/x push --force` was ALLOWED on this tree: `/`
    # was not in the list, so the run never collapsed, `push` never became adjacent
    # to `git`, and all six destructive rules missed at once — the #175 class again,
    # reached by a spelling of the program rather than a spelling of the option.
    # `$_NW` states the boundary instead of listing it, and is a strict SUPERSET of
    # the old list, so nothing that collapsed before stops collapsing.
    # The matched token is carried through as `\2` rather than rewritten to a
    # lowercase literal, so the collapsed copy stays a faithful normalisation of
    # the command rather than a differently-spelled one.
    s=$(printf '%s' "$s" | sed -E "s/$_NW($_PROG)[[:space:]]+($GOPT)[[:space:]]+/\1\2 /")
    i=$((i+1))
  done
  printf '%s' "$s"
  [ "$s" = "$prev" ]        # nonzero when the cap stopped a still-changing collapse
}
# KNOWN-ANSWER PROBE for the collapse itself, executed. `hook_probe_toolchain`
# proves sed can substitute at all; it cannot prove sed accepts THIS expression,
# which is precisely what differed between GNU and BSD above. A collapse that
# silently returns its input is indistinguishable from a command that had no
# global options — the guard would report "not a force-push" having never looked.
# So the guard proves the mechanism works before trusting it, and refuses if not.
# #366 added the second and third rows. A probe proves only what it exercises:
# the first row passes against a collapse that is blind to `GIT`, to `git.exe`,
# and to a program named by PATH — and those were live holes, not hypotheticals.
# The third row is also the one that fails if `$_NW` is ever narrowed back to an
# enumerated boundary list, which is how `/usr/bin/git -C /tmp/x push --force`
# came to be allowed in the first place.
if [ "$(collapse_gopts 'git -c a.b=c -C /p push')"    != 'git push' ] \
   || [ "$(collapse_gopts 'GIT.EXE -C /p push')"      != 'GIT.EXE push' ] \
   || [ "$(collapse_gopts '/usr/bin/git -C /p push')" != '/usr/bin/git push' ] \
   || [ "$(collapse_gopts 'legit -C /p push')"        != 'legit -C /p push' ]; then
  printf '%s\n' \
    "BLOCKED — guard degraded. This is NOT a verdict on your command." \
    "" \
    "$HOOK_NAME could not collapse git's global-option run: its own known-answer" \
    "probe came back wrong, so 'git -C <path> push --force' and every other" \
    "global-option spelling would be ALLOWED without being checked." \
    "" \
    "This is a sed-dialect problem. Repair or replace 'sed' on PATH, then retry." \
    "" \
    "$HOOK_TW_WORKS" >&2
  trap - EXIT; exit 2
fi
SCAN_G=$(collapse_gopts "$SCAN") || {
  printf '%s\n' \
    "BLOCKED — guard degraded. This is NOT a verdict on your command." \
    "" \
    "$HOOK_NAME could not finish normalising this command: git's global-option" \
    "run did not collapse within the iteration bound, so the destructive rules" \
    "below would be matched against a partially normalised string." \
    "" \
    "If this command really carries that many global options, split it." \
    "" \
    "$HOOK_TW_WORKS" >&2
  trap - EXIT; exit 2
}

# Does this token address the TREE rather than a named file? RESOLVE the path
# instead of pattern-matching its spelling. `.git/..` carries letters, so a
# dots-and-slashes test passes it through — and it IS the repo root: in a scratch
# repo `git checkout .git/..` discarded every uncommitted change. So do `src/..`,
# `docs/../`, `a/b/../..`. Enumerating spellings lost here twice and a character
# class lost once; counting depth is what that class actually meant.
addresses_tree() {
  local _t="$1" _seg _depth=0 _last='' _oifs=$IFS
  case "$_t" in /*) return 1 ;; esac      # absolute: not a repo-relative tree target
  IFS='/'
  for _seg in $_t; do
    case "$_seg" in
      ''|.)  : ;;                          # no movement
      ..)    _depth=$((_depth-1)) ;;       # up one
      *)     _depth=$((_depth+1)) ;;       # into a named component
    esac
    _last=$_seg
  done
  IFS=$_oifs
  # Depth ALONE was wrong, and it over-blocked: `../notes.txt` is -1 then +1 = 0,
  # so the first cut refused an ordinary restore of a NAMED FILE one directory up.
  # A guard that refuses honest work is not a stricter guard, it is a broken one.
  # The question rule 7 actually asks is "does this token resolve to a DIRECTORY
  # at or above the cwd" — so the final component must itself be a directory
  # reference (`.`, `..`, or empty from a trailing slash), AND the walk must end
  # at or above where it started. `src/.` is depth 1: a named subdirectory, and
  # `git restore src` was always allowed, so it stays allowed.
  case "$_last" in ''|.|..) ;; *) return 1 ;; esac
  [ "$_depth" -le 0 ]                      # ends at or above the cwd => the tree
}

# A shell line-continuation DELETES the backslash and the newline and JOINS the
# adjacent words; the normalisation above replaces the pair with a SPACE, which
# is right when the continuation sits between tokens and WRONG when it splits
# one. `git push --for\<newline>ce origin main` runs as `--force` and was
# ALLOWED, because the guard saw `--for ce`. Rather than change the existing
# transform — which would risk dropping a block the space form currently makes —
# the DELETED-join is carried as an ADDITIONAL scan and `m()` tests it too, so
# this can only add blocks. It is computed only when a continuation is actually
# present, so the common case pays nothing.
SCAN_D=''; SCAN_DG=''
case $CMD in
  *\\$'\n'*)
    CMDD=${CMD//\\$'\n'/}
    CMDD=${CMDD//$'\n'/;}
    SCAN_D=$(printf '%s' "$CMDD" | sed -E 's/"[^"]*"/_/g' | sed -E "s/'[^']*'/_/g")
    SCAN_DG=$(collapse_gopts "$SCAN_D") || {
      echo "BLOCKED — guard degraded: the continuation-joined copy did not collapse." >&2
      trap - EXIT; exit 2
    }
    ;;
esac

# ── a CONFIG-POSITION quote is unwrapped, narrowly (#366 round 4) ───────────
# Quoting the config argument defeated rules 5b and 6 outright: `git -c
# 'alias.p=push --force' p` and `git -c commit.gpgsign="false" commit` both run
# the prohibited operation while the scan sees `-c _`. Measured base=0 head=0, so
# pre-existing — but rule 5b's whole purpose is that an inline alias is an
# UNBOUNDED bypass of every other rule, and a defense a pair of quotes turns off
# is not one.
#
# The unwrap is by POSITION, never by content, and that is what keeps #195 intact.
# #195 parks quoted content because unwrapping it indiscriminately re-opens the
# false-block class that forced authors onto --body-file: `git commit -m "... git
# push --force ..."` must stay allowed. So only a quote sitting where a CONFIG
# VALUE goes is opened — immediately after `-c`, after `--config-env=`, or after a
# bare `key=`. A quote after `-m` is message text and is left blanked, which is
# why `git commit -m "commit.gpgsign=false is prohibited"` still passes.
# This is rule 7's precedent one artefact over: it already unwraps an EXACT
# dangerous set (`"."`, `":/"`) on its own private copy for the same reason.
# Carried as an ADDITIONAL scan that only rules 5b and 6 consult, so it can add
# blocks to those two and cannot perturb any other rule.
CMDC=$(printf '%s' "$CMDJ" \
  | sed -E "s/(-c[[:space:]]+)'([^']*)'/\1\2/g"        | sed -E 's/(-c[[:space:]]+)"([^"]*)"/\1\2/g' \
  | sed -E "s/(--config-env[[:space:]]*=[[:space:]]*)'([^']*)'/\1\2/g" | sed -E 's/(--config-env[[:space:]]*=[[:space:]]*)"([^"]*)"/\1\2/g' \
  | sed -E "s/(([Cc][Oo][Mm][Mm][Ii][Tt]\.[Gg][Pp][Gg][Ss][Ii][Gg][Nn]|[Aa][Ll][Ii][Aa][Ss]\.[^=[:space:]]*)=)'([^']*)'/\1\3/g" \
  | sed -E 's/(([Cc][Oo][Mm][Mm][Ii][Tt]\.[Gg][Pp][Gg][Ss][Ii][Gg][Nn]|[Aa][Ll][Ii][Aa][Ss]\.[^=[:space:]]*)=)"([^"]*)"/\1\3/g')
# The bare-`key=` arm is restricted to the TWO KEYS these rules are about, and the
# first cut of it was not: `[A-Za-z][A-Za-z0-9.-]*=` matches the tail of a LONG
# OPTION, so `git commit --message="commit.gpgsign=false is prohibited"` had its
# message unwrapped and was then REFUSED — base=0 head=2, a #195 false-block
# introduced by the fix that was supposed to preserve #195. The `-m` spelling was
# fine, which is exactly why the three rows guarding this passed: all of them used
# `-m`, the one message form whose quote is never preceded by `key=`.
SCAN_C=$(printf '%s' "$CMDC" | sed -E 's/"[^"]*"/_/g' | sed -E "s/'[^']*'/_/g")
SCAN_CG=$(collapse_gopts "$SCAN_C") || SCAN_CG="$SCAN_C"
# `mc` = the union above PLUS the config-unwrapped copies. Only rules 5b and 6
# call it; every other rule keeps `m` and is unaffected by the unwrap.
mc() {
  m "$1" && return 0
  printf '%s' "$SCAN_C"  | grep -Eq -- "$1" && return 0
  printf '%s' "$SCAN_CG" | grep -Eq -- "$1"
}

# Every rule matches against the raw scan OR the collapsed one OR, when a line
# continuation is present, the deleted-join copies. Never one alone.
# `grep -Eq --` so a PATTERN beginning with `-` is a pattern, not an option.
m() {
  printf '%s' "$SCAN"   | grep -Eq -- "$1" && return 0
  printf '%s' "$SCAN_G" | grep -Eq -- "$1" && return 0
  [ -n "$SCAN_D" ] || return 1
  printf '%s' "$SCAN_D"  | grep -Eq -- "$1" && return 0
  printf '%s' "$SCAN_DG" | grep -Eq -- "$1"
}

# exit 2 flows through on_exit's passthrough, so this needs no trap handling.
block() { echo "BLOCKED by DOCTRINE §2 hook: $1" >&2; exit 2; }

# 1. Force-push — prohibited in any form (incl. --force-with-lease: shared-branch
#    history rewrite risk). If genuinely required, the human runs it out-of-band.
#    #191: `-f\b` cannot see inside a SHORT-FLAG CLUSTER. In `-fu` the character
#    after `f` is a word character, so `\b` does not match; and requiring a space
#    immediately before `-f` missed a cluster ENDING in f. `git push -fu` — force
#    plus set-upstream, exactly the rebase-and-republish spelling §2.5 is written
#    about — was ALLOWED. The cluster form below is the idiom rules 3 and 5 in
#    this same file already use, not a new invention. Controls that must stay
#    allowed: `git push -u`, `git push --follow-tags` (`--` never enters the
#    single-dash alternative).
if m "$_G"'[[:space:]]+push[^|;&]*([[:space:]]--force|[[:space:]]-[a-zA-Z0-9]*f[a-zA-Z0-9]*([^a-zA-Z0-9]|$)|--force-with-lease|[[:space:]]\+[^[:space:]]+)'; then
  block "force-push is prohibited (DOCTRINE §2 / patterns/git-discipline.md §5). If genuinely required, the HUMAN runs it out-of-band after explicit discussion."
fi

# 2. reset --hard on main/master, or to origin/main|master from anywhere
if m "$_G"'[[:space:]]+reset[^|;&]*--hard'; then
  # THE BRANCH MUST COME FROM THE COMMAND'S TARGET, NOT THE HOOK'S CWD. Every
  # other rule here matches text; this one asks the live repo a question, and it
  # was asking the WRONG repo. `git -C <path> reset --hard` acts on <path>, and
  # `collapse_gopts` has already deleted the `-C <path>` run by the time the rule
  # matches — so the guard read the branch of the directory the agent happened to
  # be standing in. Measured from a feature-branch worktree, both directions wrong:
  #   git -C <a checkout on main> reset --hard HEAD~3   ALLOWED  (under-block:
  #        a hard reset on main, which is the whole subject of this rule)
  #   git -C <a feature worktree> reset --hard HEAD~3   BLOCKED from main, naming
  #        the wrong branch in the refusal message.
  # So resolve the TARGET. The path is read from $SCAN (quotes blanked), and the
  # three options that can redirect a git command at another repo are enumerated
  # from git(1)'s own list, the same one $GOPT normalises.
  # THE TARGET MUST COME FROM THE RESET'S OWN SEGMENT. The first cut of this
  # resolver read `-C` off the WHOLE `$SCAN` with a leading greedy `.*`, so it
  # took the LAST such option anywhere in the payload — a different command, a
  # non-git program, or a trailing comment. Measured, every one base=2 head=0:
  #   git -C <main> reset --hard HEAD; git -C <feat> status
  #   git -C <main> reset --hard HEAD && echo -C <feat>
  #   git -C <main> reset --hard HEAD | tee -C <feat>
  #   git -C <main> reset --hard HEAD # -C <feat>
  # A fail-open introduced by the fix for a fail-open, which is the shape OBS-212
  # already records — and flipping greedy to first-match only inverts it, because
  # the decoy then goes in FRONT. The target has to be bound to the command being
  # judged, so this splits on command boundaries exactly as rule 7 does, strips
  # the comment tail exactly as rule 7 does, and reads the option from the segment
  # that actually carries the `reset --hard`.
  _S2=${SCAN//&&/$'\n'}; _S2=${_S2//||/$'\n'}
  _S2=${_S2//;/$'\n'};   _S2=${_S2//&/$'\n'};  _S2=${_S2//|/$'\n'}
  _S2=${_S2//\`/$'\n'};  _S2=${_S2//(/$'\n'};  _S2=${_S2//)/$'\n'}
  _RSEG=''
  _O2=$IFS; IFS=$'\n'; set -- $_S2; IFS=$_O2
  for _SEG2 in "$@"; do
    _SEG2=$(printf '%s' "$_SEG2" | sed -E 's/(^|[[:space:]])#.*$//')
    # `git` is NOT adjacent to `reset` here, and assuming it was is what made the
    # first cut of this loop never match at all: the rule above fires on $SCAN_G,
    # where collapse_gopts has already removed the `-C <path>` run, but the
    # segment being searched is UNCOLLAPSED — it still carries the very option
    # this loop exists to read. So the anchor allows the global-option run between
    # them, and the option is then read off the uncollapsed text where it survives.
    if printf '%s' "$_SEG2" | grep -Eq "$_G"'[[:space:]].*reset[^|;&]*--hard'; then _RSEG=$_SEG2; break; fi
  done
  # If the segment cannot be located the rule fell back from a COLLAPSED or
  # continuation-joined copy, where the text differs. Use the hook's cwd then —
  # that is the pre-#366 behaviour, so this path can never be worse than base.
  if [ -n "$_RSEG" ]; then
    _RT=$(printf '%s' "$_RSEG" | sed -nE 's/.*(^|[^[:alnum:]])-C[[:space:]]+([^[:space:];&|]+).*/\2/p' | head -1)
    [ -n "$_RT" ] || _RT=$(printf '%s' "$_RSEG" | sed -nE 's/.*--git-dir[=[:space:]]+([^[:space:];&|]+).*/\1/p' | head -1)
    [ -n "$_RT" ] || _RT=$(printf '%s' "$_RSEG" | sed -nE 's/.*--work-tree[=[:space:]]+([^[:space:];&|]+).*/\1/p' | head -1)
  else
    _RT=''
  fi
  if [ -z "$_RT" ]; then
    BR=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo '')
  elif [ "$_RT" = '_' ]; then
    # The path was QUOTED, so it is `_` here and cannot be resolved. A rule that
    # cannot tell which branch it is about does not get to say "not main".
    block "git reset --hard carries a QUOTED repository path, so this guard cannot resolve which branch it targets (DOCTRINE §2). Run it with an unquoted path, or use git revert."
  else
    BR=$(git -C "$_RT" rev-parse --abbrev-ref HEAD 2>/dev/null || echo '')
    # An unresolvable target is not a cleared one.
    [ -n "$BR" ] || block "git reset --hard targets a repository this guard could not read ($_RT), so it cannot tell whether that repo is on main (DOCTRINE §2). Use git revert."
  fi
  case "$BR" in
    main|master) block "git reset --hard on $BR is prohibited (DOCTRINE §2). Use git revert." ;;
  esac
  if m 'origin/(main|master)'; then
    block "git reset --hard to origin/main|master is prohibited (DOCTRINE §2). Use git revert."
  fi
fi

# 3. git clean -f variants — deletes untracked work irrecoverably
if m "$_G"'[[:space:]]+clean[^|;&]*([[:space:]]-[a-zA-Z0-9]*f|--force)'; then
  block "git clean -f is prohibited (DOCTRINE §2). Preview with 'git clean -n' and delete files explicitly instead."
fi

# 4. push --no-verify — skips hooks/checks; enumerated in DOCTRINE §2.5.
#    (2026-07-10 enforcement-coverage audit: §2.5 named this prohibited but no
#    hook covered it — prose-only until now.)
if m "$_G"'[[:space:]]+push[^|;&]*--no-verify'; then
  block "git push --no-verify is prohibited (DOCTRINE §2.5). Fix what the hooks/checks are failing on instead of skipping them."
fi

# 5. branch -D (force-delete) — destroys unmerged work; §2.5 destructive op.
#    Lowercase -d (safe delete, refuses unmerged) stays allowed.
#    The composition used to be THREE INDEPENDENT whole-command searches: does
#    the command mention `git branch`, does it mention a d-flag anywhere, does it
#    mention an f-flag anywhere. Any `-f` in an UNRELATED command then supplied
#    the second half — `git branch -d feat/x && grep -f patterns.txt file.txt`
#    was BLOCKED, and so was `git branch -d feat/x; ls -f`. A guard that refuses
#    ordinary work is broken, not stricter, so the evidence is now scoped to the
#    branch segment with `[^|;&]*` exactly as the `-D` arm always was.
_BR="$_G"'[[:space:]]+branch[^|;&]*'
#    Each flag token carries its OWN leading separator: a trailing delimiter is
#    consumed, and `-d -f` then has no space left for the second half to anchor
#    on. The long forms need their own alternative because `[a-zA-Z0-9]*` cannot
#    cross the second dash of `--force`.
_D='([[:space:]]-[a-zA-Z0-9]*d[a-zA-Z0-9]*|[[:space:]]--delete)'
_F='([[:space:]]-[a-zA-Z0-9]*f[a-zA-Z0-9]*|[[:space:]]--force)'
if { m "${_BR}[[:space:]]-[a-zA-Z0-9]*D" \
     || m "${_BR}[[:space:]]-[a-zA-Z0-9]*(d[a-zA-Z0-9]*f|f[a-zA-Z0-9]*d)[a-zA-Z0-9]*([^a-zA-Z0-9]|$)" \
     || m "${_BR}${_D}[^|;&]*${_F}" \
     || m "${_BR}${_F}[^|;&]*${_D}"; }; then
  block "git branch -D is prohibited (DOCTRINE §2.5). Use 'git branch -d' (refuses to delete unmerged work); if it refuses, that refusal is information — surface it to the developer."
fi

# 5b. An INLINE ALIAS DEFINITION makes the subcommand opaque to every rule here.
#     `git -c alias.p='push --force' p origin main` runs a force-push while the
#     visible subcommand is `p`; the alias BODY is quoted, so quote-blanking
#     removes it before any rule sees it, and the global-option collapse then
#     deletes the `-c` itself. Nothing downstream can recover what `p` means, so
#     this is not one missed spelling — it is an unbounded bypass of ALL of the
#     rules above and below. Blocking the DEFINITION is the only point where the
#     evasion is still visible.
#     Precedent, not new policy: rule 6 already refuses a specific `-c` config
#     (`commit.gpgsign=false`) on exactly this reasoning. Scoped to `-c`/`--config-env`
#     alias definitions, so a repo's own configured aliases (`git lg`) are
#     untouched — only defining one INLINE, in the same command that runs it.
#     THE CONFIG KEY IS CASE-INSENSITIVE AND THIS RULE WAS NOT (#366 round 3,
#     found by the cross-model lane). Git folds config SECTION and KEY names, so
#     `-c ALIAS.p=push` defines the same alias as `-c alias.p=push` — verified
#     against real git: `git -c ALIAS.zz=version zz` prints a git version, i.e.
#     the alias resolved. The rule matched the literal lowercase `alias\.`, so
#     `ALIAS.`/`Alias.` walked past it, and then `collapse_gopts` DELETED the
#     `-c ALIAS.p=push` run, leaving `git p --force …` where no rule anchors —
#     the unbounded bypass this rule exists to make visible, reopened by a
#     spelling. Measured base=0 head=0: pre-existing, neither introduced nor
#     widened by this PR, and fixed here because it is the same missing property
#     (#366: state what is matched, do not enumerate one spelling of it).
#     Only the KEY folds. The FLAGS stay byte-exact, because git's flags are
#     case-SENSITIVE — `git --NO-PAGER` is rejected, and `-c` and `-C` are two
#     different options, so folding a flag would be actively wrong.
_ALIASK='[Aa][Ll][Ii][Aa][Ss]\.'
if mc "$_G"'[[:space:]]+[^|;&]*(-c[[:space:]]+'"$_ALIASK"'|--config-env[[:space:]]*=[[:space:]]*'"$_ALIASK"')'; then
  block "defining a git alias inline (-c alias.*=...) is refused: the alias body is invisible to the DOCTRINE §2/§2.5 checks, so it can carry any prohibited operation. Run the command you actually mean, spelled out."
fi

# 6. GPG-signature skips — §2.5 "skips signature requirement"
#    Same defect as 5b and WIDER THAN CASE (#366 round 3). The rule matched the
#    literal `commit.gpgsign=false`, but git folds the key AND accepts a whole
#    family of boolean-false spellings. Measured against real git 2.55 — every one
#    of these reads back as `false` from `config --bool`:
#        false  FALSE  False  off  OFF  no  NO  0  <empty>
#    and measured against the guard, SIX of seven bypassed it on base and head
#    alike: only the literal lowercase `false` was ever caught. `-c
#    commit.gpgsign=0 commit` skips the signature exactly as `=false` does.
#    So the value is matched as the PROPERTY "a git boolean meaning false",
#    case-folded, and terminated by a non-alphanumeric or end-of-string so `=true`
#    cannot match through the empty-value alternative and `=nope` cannot match
#    through `no`. `--no-gpg-sign` stays byte-exact: it is a FLAG, and git's flags
#    are case-sensitive.
#    THE TERMINATOR STATES A PROPERTY; THE FIRST TWO CUTS ENUMERATED SEPARATORS
#    AND EACH WAS WRONG IN A DIFFERENT DIRECTION — the same authoring defect this
#    whole issue is about, committed twice inside the fix for it.
#      cut 1  `[^[:alnum:]]`          OVER-blocked. It matches the quote-blank
#             sentinel `_`, so `-c commit.gpgsign="true"` — which ENABLES signing
#             — arrived as `...=_` and was refused through the empty-value arm.
#      cut 2  `[[:space:];&|]`        UNDER-blocked, and this one was a FAIL-OPEN
#             the merge base did not have. Enumerating "the separators I thought
#             of" omitted the REDIRECTION operators, which are shell word
#             terminators too. Measured base=2 head=0 on `>log`, `<in`, `>>log`
#             and `>&2`; `|tee` survived only because `|` happened to be listed.
#             Not lexical: `bash -c 'printf "[%s]" -c commit.gpgsign=false>argv
#             commit -m msg'` delivers argv `[-c][commit.gpgsign=false][commit]
#             [-m][msg]`, and real git honours it — `config --bool` reads back
#             `false`. And `collapse_gopts` cannot save it, because `VAL` admits
#             `>`, so the whole `-c …=false>log` run is deleted and the collapsed
#             copy carries no `gpgsign` at all.
#      cut 3  `[^[:alnum:]_]`         still UNDER-blocked, one case over, and this
#             is the one that shows a single class cannot do the job. Excluding
#             `_` to protect the quoted value also blinds the rule to
#             `-c commit.gpgsign=false""`, which blanks to `...=false_`. Base
#             matched the bare literal and refused it; measured base=2 head=0.
#             Adjacent empty quotes are removed during quote removal, so git
#             really is handed `commit.gpgsign=false` and really does skip the
#             signature. This is round 2's leading-quote defect (`""git`) reopened
#             on the config VALUE — the same adjacency, the other end of the token.
#
#    THE QUESTION IS NOT "WHAT TERMINATES A TOKEN" BUT "WAS A VALUE VISIBLE", and
#    the two cases need different terminators, which is why one class kept failing:
#      a VISIBLE false value  -> any non-alphanumeric ends it, `_` INCLUDED
#                                (`false""` is the word `false` plus empty quotes)
#      NO visible value       -> only a non-alphanumeric that is NOT `_`
#                                (`="false"` and `="true"` are both `=_`; matching
#                                 there would be guessing which one it was)
#
#    WHY `_` IS A BOUNDARY BEFORE THE PROGRAM NAME AND BOTH THINGS HERE. It looks
#    contradictory against `_NW` above and is not. `_` means "a quoted span stood
#    here", and what matters is whether the span ATE the thing being matched.
#    Before the program name it did not — `""git` leaves `git` fully visible.
#    After a value it depends: in `false""` the value survives and the `_` is
#    trailing punctuation; in `="false"` the span WAS the value and nothing is
#    left to read. #195 parks that second case: quoted content is neutralised, and
#    refusing both spellings to catch one is the wrong side of the trade.
#
#    SUPERSEDED IN PART, and the correction belongs here rather than only in the
#    newer block: the config-position unwrap above (`CMDC`/`mc`) opens a quote
#    sitting where a config VALUE goes, BEFORE blanking. So in `-c
#    commit.gpgsign="false"` the value is visible after all and this rule blocks
#    it; `="true"` is equally visible and still runs. What survives of the
#    paragraph above is the TERMINATOR's job — `_` must not end an empty value —
#    which still matters for any quoted span the unwrap does not reach. The
#    "no rule can tell these apart" claim was true when written and is not now.
_GPGKEY='[Cc][Oo][Mm][Mm][Ii][Tt]\.[Gg][Pp][Gg][Ss][Ii][Gg][Nn]'
_FALSEV='([Ff][Aa][Ll][Ss][Ee]|[Oo][Ff][Ff]|[Nn][Oo]|0)'
_FALSE='('"$_FALSEV"'([^[:alnum:]]|$)|([^[:alnum:]_]|$))'
if mc "$_G"'[[:space:]]+[^|;&]*(--no-gpg-sign|'"$_GPGKEY"'='"$_FALSE"')'; then
  block "skipping commit signatures is prohibited (DOCTRINE §2.5 / patterns/git-discipline.md). If signing is broken, surface it to the developer instead of bypassing it."
fi

# 7. Mass working-tree discard (§2.5) — block the SEMANTIC CLASS, not spellings.
#    Round 1 of the PR #28 review caught a draft that only matched 'checkout -- .';
#    round 3 caught the fix missing './', ':/', and 'HEAD -- *'. Enumerating
#    exact spellings loses, so: for any checkout/restore, ANY target token that
#    addresses "everything" blocks — dot-forms (., ./, .., ../), pathspec magic
#    (any ':'-prefixed token: ':/', ':(top)', ':.'), and bare globs (*, ./*, */...).
#    Allowed: branch switches, -b creation, named-file forms, and unstage-only
#    restore ('--staged'/'-S' without '--worktree'/'-W').
if m "$_G"'[[:space:]]+checkout[^|;&]*[[:space:]](-[a-zA-Z0-9]*f[a-zA-Z0-9]*|--force)($|[^a-zA-Z0-9])'; then
  block "git checkout --force discards uncommitted changes (DOCTRINE §2.5). Commit or stash first, then switch without force."
fi
# `\b` REPLACED (#366 round 4). This line is the SOLE gate on rule 7's entire
# segment walk, and `\b` is the GNU extension this file's own `_NW` comment argues
# against — a grep that does not honour it reads a literal `b`, the gate never
# matches, the walk never runs, and `git checkout .` / `git restore .` / `:/` are
# ALLOWED with only the separate force rule surviving. Demonstrated by emulation:
# changing these two bytes to a literal `b` takes those from rc=2 to rc=0.
# Pre-existing rather than introduced here, but this PR is the one that made
# "state the property, do not use `\b`" the file's rule, and leaving `\b` in the
# gate while arguing that elsewhere is the inconsistency, not a separate issue.
# The class is deliberately LOOSE — this is a gate, and the per-token walk behind
# it decides; a gate wider than its matcher cannot create a miss.
if m "$_G"'[[:space:]]+(checkout|restore)([^[:alnum:]]|$)'; then
  # A QUOTED dangerous target is still a dangerous target. `git restore "."` and
  # `git checkout ":/"` were ALLOWED, because quote-blanking turned the operand
  # into `_` before the walk ever saw it. Unlike the general quoting limitation
  # (#195, parked), this is safe to close NARROWLY: only an EXACT match on the
  # dangerous set is unwrapped, so `git checkout "my notes.txt"` still blanks to
  # `_` and is still allowed. Nobody has a file named `.` or `:/`.
  # This rule walks SEGMENTS split on `;`, so the deleted-join copy is appended
  # as one more segment rather than replacing the space-joined one: both forms
  # get walked, and nothing the space form catches can be lost. Without it
  # `git che\<newline>ckout .` — an ordinary-looking wrapped line that the shell
  # runs as `git checkout .` — reached this rule as `git che ckout .` and was
  # allowed, while every other rule already saw it through $SCAN_D.
  CMD7SRC=$CMDJ
  [ -n "$SCAN_D" ] && CMD7SRC="$CMDJ;$CMDD"
  CMD7=$(printf '%s' "$CMD7SRC" \
    | sed -E 's/"(\.|\.\/|\.\.|\.\.\/|\*|\*\/\*|\.\/\*|:[^" ]*)"/\1/g' \
    | sed -E "s/'(\.|\.\/|\.\.|\.\.\/|\*|\*\/\*|\.\/\*|:[^' ]*)'/\1/g")
  SCAN7=$(printf '%s' "$CMD7" | sed -E 's/"[^"]*"/_/g' | sed -E "s/'[^']*'/_/g")
  # On a collapse that hits the iteration cap, fall back to the UNCOLLAPSED
  # copy — not to $SCAN_G. $SCAN_G derives from $SCAN, where a quoted dangerous
  # target was already blanked to `_`, so falling back there silently discarded
  # the unwrap this block exists for and `git restore "."` went invisible again
  # — a fail-open on the one path, inside a rule made fail-closed everywhere
  # else. The uncollapsed copy keeps the unwrap and merely loses the
  # global-option normalisation, which is the strictly smaller loss.
  SCAN7_RAW="$SCAN7"
  SCAN7=$(collapse_gopts "$SCAN7") || SCAN7="$SCAN7_RAW"
  # PER SEGMENT, because `.*` is greedy and anchors on the LAST occurrence.
  # Pre-existing, verified against 6e8752e: `git checkout . ; git checkout main`
  # was ALLOWED — the anchor skipped to the second `checkout`, so the discard in
  # the FIRST command was never examined. Splitting first means every occurrence
  # is walked and the greedy anchor is then correct, because each segment holds
  # at most one. Pure parameter expansion: no `tr`, and BSD sed cannot emit a
  # newline from a substitution anyway. Two-character separators first, or `&&`
  # would be split by the `&` rule into two empty segments.
  S7=${SCAN7//&&/$'\n'}; S7=${S7//||/$'\n'}
  S7=${S7//;/$'\n'};      S7=${S7//&/$'\n'};  S7=${S7//|/$'\n'}
  # A BACKTICK is a command boundary too, and here it also matters as a token
  # terminator: without it the closing backtick clings to the target, so the
  # token was `.` + backtick rather than `.` and the resolver saw a named
  # component. Splitting on it fixes both at once.
  S7=${S7//\`/$'\n'}
  # PARENTHESES are the same thing one character over, and the round-10 backtick
  # fix missed them: `(cd sub && git checkout .)` — the ordinary idiom for driving
  # a subdirectory without moving the parent shell — was ALLOWED, because the
  # closing paren clung to the target and the resolver saw `.)` as a NAMED
  # component. So were `(git checkout .)`, `x=$(git restore .)` and
  # `$(git checkout ./)`. The collapse anchor above already admits `(` as a
  # boundary; this splitter did not, which is why the two disagreed.
  S7=${S7//(/$'\n'};     S7=${S7//)/$'\n'}
  # Split with `set --`, NOT a `<<<` here-string. A here-string is backed by a
  # TEMP FILE, so on a read-only or full $TMPDIR the redirection fails, the loop
  # body never runs, and rule 7 falls through to allow — a fail-open in the one
  # rule that walks rather than matches, reachable without touching the command
  # at all. Positional parameters need no filesystem. `set -f` is already on
  # (line 23), so a literal `*` target stays literal here.
  _O7=$IFS; IFS=$'\n'; set -- $S7; IFS=$_O7
  for SEG7 in "$@"; do
    # The class is written out rather than left to a shell option. An earlier cut
    # of #366 folded case FILE-GLOBALLY and this prefilter silently depended on it;
    # when that option was withdrawn (it was a fail-open — see the hook_armed
    # override above), `GIT checkout .` and `GIT restore .` went back to being
    # ALLOWED, in all four capitalisations, and nothing but the probe corpus said
    # so. A glob class is local, needs no option, and cannot be removed from
    # somewhere else in the file.
    # It stays deliberately LOOSE — the grep on the next line is the one that
    # decides, and a prefilter wider than the matcher behind it cannot create a
    # miss. `git.exe` and `/usr/bin/git` both contain the three bytes.
    # A `#` COMMENT IS NOT A COMMAND, and treating it as one was wrong in BOTH
    # directions — the same double failure as the program token, in the walk.
    # `.*` in SUB_TAIL below is greedy, so it anchors on the LAST checkout/restore
    # in the segment. Measured on the merge base and unchanged until here:
    #   git checkout . # git checkout safe-branch   ALLOWED — the tail read was
    #        `safe-branch`, so the real discard in front of the comment was never
    #        examined. A mass discard, permitted by a comment after it.
    #   git checkout main # git checkout .          BLOCKED — the tail read was
    #        `.`, so a comment MENTIONING a discard refused a branch switch.
    # Truncating at the comment fixes both at once, and is what the shell does.
    # It must happen HERE rather than in the splitter above: splitting on `#` would
    # keep the comment as its own segment and leave the over-block standing.
    # Quoted spans are already `_` by this point, so a surviving `#` is a real
    # comment — and only at a word start, so `git checkout feat#1` keeps its token.
    SEG7=$(printf '%s' "$SEG7" | sed -E 's/(^|[[:space:]])#.*$//')
    case "$SEG7" in *[Gg][Ii][Tt]*) ;; *) continue ;; esac
    printf '%s' "$SEG7" | grep -Eq "$_G"'[[:space:]]+(checkout|restore)[[:space:]]+' || continue
    # The unstage-only exemption is PER SEGMENT too. It used to be evaluated over
    # the WHOLE command, so `git restore --staged file ; git restore .` skipped
    # the walk entirely: one segment's harmless `--staged` excused another
    # segment's mass discard. Same shape as the greedy anchor — a property of one
    # command read off the whole line.
    # The program token goes on the EXEMPTION too, not only on the blocking rules.
    # An exemption that fails to recognise `GIT restore --staged .` does not
    # under-block — it OVER-blocks, refusing an unstage that the lowercase spelling
    # is allowed. Both directions of #366 are live in this one file.
    # Same `\b` removal as the gate above. A grep that reads it literally fails to
    # recognise `restore` here, the unstage-only exemption never applies, and the
    # walk then refuses `git restore --staged .` — an OVER-block rather than a
    # bypass, but wrong in the same portability-dependent way.
    if printf '%s' "$SEG7" | grep -Eq "$_G"'[[:space:]]+restore([^[:alnum:]]|$)' \
       && printf '%s' "$SEG7" | grep -Eq '[[:space:]](--staged|-S)($|[[:space:]])' \
       && ! printf '%s' "$SEG7" | grep -Eq '[[:space:]](--worktree|-W)($|[[:space:]])'; then
      continue
    fi
    SUB_TAIL=$(printf '%s' "$SEG7" | sed -E "s/.*$_G"'[[:space:]]+(checkout|restore)[[:space:]]+//')
    for TOK in $SUB_TAIL; do
      case "$TOK" in
        '--') continue ;;
        # pathspec magic and bare globs, checked FIRST because a glob token also
        # contains characters the dot-form test below would pass through.
        # `**` and `**/*` fell THROUGH this list to the resolver, which counted
        # them as one named component and allowed them — a hole in a class canon
        # already advertised as closed ("bare globs"). `\*\**` is two-or-more
        # leading asterisks, so it covers `**`, `**/*` and `***`.
        :*|\*|\*\**|\*/*|./\*|\*.\*)
          block "mass working-tree discard via '$TOK' on git checkout/restore (DOCTRINE §2.5) — dot-targets, pathspec magic, and bare globs wipe every uncommitted change. Name specific files (or use restore --staged to only unstage)." ;;
        # Ask the RESOLVER, not the spelling: a token that ends at or above the
        # cwd addresses the tree however it is written — `.`, `./.`, and equally
        # `.git/..` and `src/../`, which carry letters and are still the root.
        *)
          addresses_tree "$TOK" &&
          block "mass working-tree discard via '$TOK' on git checkout/restore (DOCTRINE §2.5) — dot-targets, pathspec magic, and bare globs wipe every uncommitted change. Name specific files (or use restore --staged to only unstage)." ;;
      esac
    done
  done
fi

# 8. Interactive rebase — an interactive flow the agent cannot supervise (§2.5);
#    the harness doesn't support interactive editors anyway, so this fails fast
#    with the doctrine reason instead of a confusing editor error.
if m "$_G"'[[:space:]]+rebase[^|;&]*[[:space:]](-[a-zA-Z0-9]*i[a-zA-Z0-9]*([^a-zA-Z0-9]|$)|--interactive)'; then
  block "git rebase -i is prohibited in agent sessions (DOCTRINE §2.5). Use non-interactive rebase, or let /ship's filter-squash handle history cleanup."
fi

# Every rule ran and none fired. This is the one place the hook is entitled to
# say "allowed", and disarming the trap is what makes saying it a claim.
allow
