#!/bin/bash
# gstack-presence gate — blocks gstack Skill invocations when gstack is not
# installed, per the CLAUDE.md template NON-NEGOTIABLE "gstack must be installed".
#
# HISTORY: the template claimed this hook existed ("The PreToolUse hook at
# .claude/hooks/check-gstack.sh blocks Skill tool use when gstack is missing")
# since v2.x — but no such file was ever vended. Found by the 2026-07-10
# enforcement-coverage audit as a claimed-but-nonexistent mechanism; this file
# makes the claim true.
#
# Scope heuristic: namespaced skills (containing ':', e.g. anthropic-skills:docx,
# understand-anything:understand) are NOT gstack and pass through. Bare skill
# names in a codex-pattern project are overwhelmingly gstack's; those are gated.
#
# PreToolUse hook (matcher: Skill). Exit 2 = block. When it cannot READ the skill
# name it refuses rather than guess (never fails open — that was issue #181), but
# only after the gstack-presence test below, which needs no parsing at all.
set -u

# ── #181: the guard must PROVE it finished evaluating ───────────────────────
# This hook used to open `command -v jq … || exit 0` — ALLOW — so with jq
# unreachable the gstack NON-NEGOTIABLE enforced nothing, silently.

# Read stdin BEFORE any early exit: exiting without draining it gives the harness
# EPIPE on its write.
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

# HOISTED above the parse (#181). If gstack IS installed there is nothing to
# gate, whoever the skill is — so the overwhelmingly common case now costs zero
# subprocesses and never needs a parser at all, which shrinks the degraded path
# to "no parser AND no gstack". The outcome set with a parser present is
# unchanged: every branch below either exits 0 earlier or arrives at this same
# test, so no input distinguishes the two orders. `${HOME:-}` because an unset
# HOME would abort under `set -u` on every Skill call.
[ -d "${HOME:-}/.claude/skills/gstack/bin" ] && exit 0

HOOK_NAME='check-gstack.sh'
# Vocabulary. Unlike the sibling guards there is no useful token screen for a
# skill name, so the degraded path arms on everything and is narrowed instead by
# the exact namespace extraction in degraded_decide below.
HOOK_FIELD='skill'
HOOK_TW_ALL=''
HOOK_TW_ANY=''
# HOOK_TW_FOLD IS DECLARED HERE, NOT INHERITED. The skeleton reads
# `${HOOK_TW_FOLD:-0}`, so with no assignment in this file the value comes from
# the CALLER'S ENVIRONMENT - an exported HOOK_TW_FOLD=1 would switch this guard
# into fold mode from outside. That is the same defect class this PR names for
# the locale: an enforcement surface whose verdict depends on the caller's
# environment is not an enforcement surface. This guard does not want the fold,
# and now says so in a way the environment cannot override.
HOOK_TW_FOLD=0
HOOK_TW_WORKS='This gate only sees Skill invocations. Every Bash command — including
the installer above and `git` — is unaffected.'

# HOOK_DIR by pure parameter expansion, NOT `dirname`: with `dirname` absent
# `$(dirname …)` is empty and `cd "" && pwd` returns the SESSION CWD, so the old
# form would source the library from wherever the agent happened to be — code
# execution on the very path this change exists to serve.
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

# THE FOLD MUST NOT SURVIVE A SIGNAL, in every guard - not only the ones that
# opt into it. hook_armed clears `nocasematch` on each ordinary exit, but a
# TERM/INT/HUP inside that window jumps to the trap, which routes through
# degraded_decide -> hook_any_armed: the folded-`case`/unfolded-${rest#...} walk
# that does not terminate. A killed hook reads as ALLOW.
#
# Required in ALL FOUR guards deliberately, rather than only where the fold is
# enabled. #370's review found the exemption logic was the weak point: the
# structural assertion gated the trap requirement on `^HOOK_TW_FOLD=1`, which
# silently excused git-doctrine-guard - whose override folds UNCONDITIONALLY and
# needs the trap most. An invariant with no exemptions cannot be exempted wrongly.
#
# Re-registered after the skeleton because the skeleton's trap is byte-identical
# across all four guards and cannot carry a per-guard clear. `_oc` captures $?
# first, or `shopt -u` would overwrite the status and re-decide every real BLOCK
# as a degraded run.
trap '_oc=$?; shopt -u nocasematch; on_exit $_oc' EXIT TERM INT HUP

# ── hook-specific arming rule (overrides the skeleton's token screen) ───────
# A skill name has no useful token vocabulary, so the generic screen would arm on
# nothing and ALLOW everything — a fail-open. What IS decidable without a parser
# is the one distinction this hook actually makes: a namespaced `plugin:skill`
# name is not gstack and was never gated, so it must keep passing even here (a
# fork that does not use gstack and has no parser would otherwise have EVERY
# Skill call refused, which the old code never did).
#
# Skill names carry no JSON escapes, so the extraction below is EXACT rather than
# best-effort — and where it cannot be exact (an escape present, a value cut at an
# escaped quote, no `"skill"` key at all) it ARMS instead of guessing. That is the
# opposite of the #179 decoder, which guessed and got three findings for it.
hook_armed() {
  local after value
  case $RAW in *'\u'*) return 0 ;; esac            # an escape could fake the colon
  case $RAW in *'"skill"'*) ;; *) return 0 ;; esac
  after=${RAW#*'"skill"'}
  case $after in *'"'*) ;; *) return 0 ;; esac
  after=${after#*'"'}
  value=${after%%'"'*}
  case $value in *'\') return 0 ;; esac            # cut at an escaped quote: inexact
  case $value in *:*) return 1 ;; esac              # namespaced -> not gstack -> allow
  return 0                                          # bare name, no gstack -> refuse
}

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

SKILL=$(hook_json_field "$RAW" skill) || degraded_decide
# An empty extraction is only trustworthy if the payload agrees it is empty.
# Otherwise the parser answered without reading, and that is a degraded run,
# not an absent command (#241 review: a Py2 rung answered "" for everything).
if [ -z "$SKILL" ]; then hook_field_nonempty && degraded_decide; allow; fi

# Namespaced (plugin) skills are not gstack — never gate them on gstack presence.
case "$SKILL" in *:*) allow ;; esac

cat >&2 <<'EOF'
BLOCKED: gstack is not installed, and this project's CLAUDE.md makes gstack a
NON-NEGOTIABLE for all AI-assisted work here (skill chains, gates, and reviews
all route through it). Do not work around this or silently degrade.
Tell the developer to install it:
  git clone --depth 1 https://github.com/garrytan/gstack.git ~/.claude/skills/gstack
  cd ~/.claude/skills/gstack && ./setup --team
Then restart the AI coding tool.
EOF
exit 2
