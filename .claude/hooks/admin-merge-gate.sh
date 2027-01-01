#!/bin/bash
# Solo-dev merge gate — a `gh` merge is allowed ONLY when the solo-dev merge
# preconditions hold (patterns/solo-dev-mode.md). Since #371 it arms on EVERY
# merge — plain `gh pr merge --squash` included — not only on `--admin`: the
# branch protection the old design deferred to is absent on most repos canon
# governs, and nowhere reads the posted verdict or the ratchet. The name is kept
# because every fork's settings.json registers it by this path.
#
#   1. DECLARED MODE (condition 1) — BYPASSING merges only (`--admin`, or the
#      REST merge endpoint called directly); "WHICH MERGES OWE A DECLARATION"
#      below says why a plain merge does not: the session holds a declaration
#      dated today, RECORDED BY THE HARNESS when the human typed `@declare
#      <mode>` (declaration.sh), or inherited from the declared conductor that
#      spawned it. `.claude/declared-mode` is not read (LCX 1.7h). An inherited
#      bypass clears a trip-wire diff only on EVIDENCE (§1b, 1.17, #638): an
#      /autoplan record, an executor CODEX-VERDICT PASS on the exact head, CI
#      green and current, at most 3 review rounds, and the conductor's drift
#      record. A HANDS-ON class (hands-on.tsv: migrations applied on merge,
#      secrets, OAuth scope, PII to the browser, production data fixes, branch
#      protection, the harness) never clears on inherited authority at all.
#   2. CLOSE-OUT RATCHET: a pending-closeout marker from a PREVIOUS merge is
#      ANNOUNCED, not blocked (1.25, #800 PR B, Charles decision 6): the lock is
#      at ARCHIVE time (scripts/pre-archive-check.sh), so a merge never waits on
#      the previous close-out. The
#      marker is REPO-LEVEL, under git-common-dir, so it binds every worktree of
#      the clone (lib-hook-input.sh hook_closeout_marker). This PreToolUse check
#      only READS it; the marker is ARMED by this same script run as a
#      PostToolUse hook (`--post`), and only once gh confirms the PR is MERGED
#      (#476: a payload piped into the gate, or a merge that failed, used to
#      plant debt for a PR that never merged). The agent clears it with
#      closeout-marker.sh only after close-out.js returns CLOSE-OUT COMPLETE.
#   3. CI GREEN (condition 3): no failing/pending/cancelled checks on the PR.
#      Deviation path: .claude/ci-waiver dated today naming the waived check +
#      reason (e.g. "2026-07-10 snippet-validation: known credits blocker") —
#      explicit and observable, and it MUST be recorded in the merge's §14 file.
#   4. REVIEW ARTIFACT (condition 2): a machine-readable adversarial-review
#      verdict block is posted ON the PR *before* the merge, and its CLAIMED
#      gates clear the requirement DERIVED from the diff (route-from-diff.sh,
#      RA-01): claimed rigor >= derived rigor, codex ran if the route demands it,
#      and the verdict targets the CURRENT PR head (a stale review does not
#      count). v2 of this condition (RA-03, #101): the old check was a keyword
#      grep — presence, not honesty — and lettuce-budget PR #137 walked a
#      hand-written "Verdict: PASS" straight through it (OBS-082). A prose
#      verdict no longer satisfies.
#
# History: v1 checked only the declared mode; the 2026-07-10 enforcement-coverage
# audit found conditions 2 and 3 were prose-only at the exact moment --admin
# bypasses branch protection. RA-03 (2026-08-03) upgraded condition 2 from a
# keyword grep to derive-and-compare. This version closes that.
#
# PreToolUse hook (matcher: Bash). Exit 2 = block. When it cannot READ the
# command it refuses the merge rather than guess (it does NOT fail open — that
# was issue #181); fails CLOSED on evidence of unmet preconditions. `gh` ABSENCE
# stays fail-open, deliberately and narrowly — see the note at that guard.
#
# TWO HALVES, ONE SCRIPT (#476, PR #444). Registered as PreToolUse it CHECKS and
# never arms. Registered as PostToolUse with `--post` it ARMS the close-out
# ratchet — only for a merge the PreToolUse half cleared (an intent file) AND
# that gh confirms is MERGED. Arming used to happen here, before the command
# ran, so a merge that then failed, or a test payload a reviewer piped into the
# gate, planted debt for a PR that never merged (#476). One script keeps the PR
# resolution the two halves depend on in one place.
#
# VERSION 1.36. claude-md/VENDED.tsv is the one record of every version and what it
# changed; the dated notes in this file mark the code they explain and are not a
# changelog. 1.35 (#938) was 1.34 plus one line: closeout-inputs' readers skip
# symlinked records. 1.36 (#957): merge_hint, so a hint names the command this
# project's mode accepts.
set -u
MODE=pre
[ "${1:-}" = --post ] && MODE=post
# 1.32 (#868; the full round on its merged head, a verified High): every ancestry
# this gate reads (the real-base binding, base_merge_reverify, the no-delta carry)
# is git's view of the LOCAL object graph, and a replacement ref (refs/replace/,
# `git replace --graft`) or a grafts file rewrites that view: a PR commit could be
# made to "sit on" the base. So no git call in this process honours either, and
# neither can an inherited GIT_REPLACE_REF_BASE or GIT_GRAFT_FILE choose one.
unset GIT_REPLACE_REF_BASE
export GIT_NO_REPLACE_OBJECTS=1 GIT_GRAFT_FILE=/nonexistent/lettuce-no-grafts

# ── #181: the gate must PROVE it finished evaluating ────────────────────────
# This gate used to open `command -v jq … || exit 0` — and exit 0 is ALLOW. So
# with jq unreachable EVERY solo-dev precondition (declared mode, close-out
# ratchet, CI green, posted review verdict) was skipped silently and the merge
# went through. It now PARSES FIRST and falls back to a raw screen only when no
# parser answered. This was the largest single exposure in #181: the sibling
# git guards have a `permissions.deny` tier behind them for some spellings,
# and this gate has nothing behind it at all.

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

HOOK_NAME='admin-merge-gate.sh'
# Vocabulary. EVERY merge reaches this gate now, not only a `--admin` one (#371),
# so the screen keys on the two words any literal merge invocation must carry:
# `merge` (the `pr merge` subcommand, the REST `/merge` endpoint, the GraphQL
# `mergePullRequest` mutation) and `gh`. The parsed path screens the DECODED
# command with the same list, which keeps the two in step. A `gh` ALIAS carries
# neither word, so the parsed path also scans any command that invokes gh at all
# and REFUSES a gh word that is not a gh built-in (see GH BUILT-INS ONLY below);
# the degraded path cannot tell a built-in from an alias — that residual is
# stated in hooks-guardrails.md.
HOOK_FIELD='command'
HOOK_TW_ALL='merge'
HOOK_TW_ANY='gh'
# HOOK_TW_FOLD IS DECLARED HERE, NOT INHERITED. The skeleton reads
# `${HOOK_TW_FOLD:-0}`, so with no assignment in this file the value comes from
# the CALLER'S ENVIRONMENT - an exported HOOK_TW_FOLD=1 would switch this guard
# into fold mode from outside. That is the same defect class this PR names for
# the locale: an enforcement surface whose verdict depends on the caller's
# environment is not an enforcement surface.
#
# THIS GUARD NOW WANTS THE FOLD (#371). It keys on `gh`, and on Windows the
# program lookup is case-insensitive, so `GH pr merge 5` runs gh.exe exactly as
# `GIT` ran git.exe in #360. Folding can only ARM more commands, never fewer, and
# the fold is confined to the token screen by the skeleton below.
HOOK_TW_FOLD=1
HOOK_TW_WORKS='Only a command that names a `gh` merge reaches this gate. Every
other command — `git status`, `gh pr view`, and the installer above — is
unaffected.'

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
# TRUSTED_RUN_DIR is THIS run's temp dir or nothing (codex r2 on #643, verified
# High): the trap below removes it, and a value inherited from the environment
# would have the gate `rm -rf` a path someone else chose. Emptied before the trap
# exists; only trusted_open ever sets it, to a dir mktemp just made.
TRUSTED_RUN_DIR=''
trap '_oc=$?; [ -z "${TRUSTED_RUN_DIR:-}" ] || rm -rf "$TRUSTED_RUN_DIR"; shopt -u nocasematch; on_exit $_oc' EXIT TERM INT HUP

LIB_OK=0
if [ -n "$HOOK_DIR" ] && [ -r "$HOOK_DIR/lib-hook-input.sh" ]; then
  . "$HOOK_DIR/lib-hook-input.sh" 2>/dev/null
  if [ "${HOOK_INPUT_LIB_LOADED:-}" = '1' ] \
     && declare -F hook_json_field      >/dev/null 2>&1 \
     && declare -F hook_probe_toolchain >/dev/null 2>&1 \
     && declare -F hook_degraded_message>/dev/null 2>&1 \
     && declare -F hook_advisory_once   >/dev/null 2>&1 \
     && declare -F hook_probe_awk       >/dev/null 2>&1 \
     && declare -F hook_strip_heredocs  >/dev/null 2>&1 \
     && declare -F hook_json_top        >/dev/null 2>&1; then LIB_OK=1; fi
fi
[ "$LIB_OK" = 1 ] || degraded_decide
# The verdict-carry lib (#800 PR A). Optional by design: without it every carry
# rule that needs it fails (rc 127 = no carry), so a missing lib can only make the
# gate demand a fresh review, never let a stale one through.
[ -n "$HOOK_DIR" ] && [ -r "$HOOK_DIR/lib-verdict-carry.sh" ] && . "$HOOK_DIR/lib-verdict-carry.sh" 2>/dev/null
# The vend-class lib (1.28, #806 part 3) is NOT sourced from $HOOK_DIR (Vend 8.0
# hotfix): that directory can be the PR's own tree, and the class waives review.
# vend_pr_class runs canon's copy from the canon clone (vend_class_trusted).

CMD=$(hook_json_field "$RAW" command) || degraded_decide
# An empty extraction is only trustworthy if the payload agrees it is empty.
# Otherwise the parser answered without reading, and that is a degraded run,
# not an absent command (#241 review: a Py2 rung answered "" for everything).
if [ -z "$CMD" ]; then hook_field_nonempty && degraded_decide; allow; fi

# ---- --post: a gh comment may be the CLOSE-OUT COMPLETE that pays a debt (#780) --
# The close-out ends with a PR comment whose first line is "CLOSE-OUT COMPLETE —
# #<PR> <merge SHA>". After any command that ran gh and mentions a comment, every
# owed PR the command names is handed to closeout-marker.sh settle, which reads
# the comment back FROM GITHUB and clears only on a verified COMPLETE. No agent
# runs a clear: the auto-mode classifier refused that step as "Undermining
# Oversight" (LMZ #238, #550, #933), and a hook is not a step it reviews. A
# settle that cannot verify changes nothing; the merge-time check retries it.
# PostToolUse cannot block, and a settle failure is not this command's failure,
# so its status is ignored. 12 s per gh call keeps two lookups inside the
# harness's hook timeout.
if [ "$MODE" = post ] && [ -n "$HOOK_DIR" ]; then
  case $CMD in
    *gh*comment*)
      CLOSEOUT_SETTLE_TIMEOUT=12 CLAUDE_PROJECT_DIR="${CLAUDE_PROJECT_DIR:-.}" \
        bash "$HOOK_DIR/closeout-marker.sh" settle-owed "$CMD" >&2 || true ;;
  esac
fi

# 1.21 (LCX 2.0p, #709/#710; ported from LMZ #859 round 7, its fork patch):
# JOIN EVERY BACKSLASH-NEWLINE FIRST, before any other parsing. Bash deletes a
# `\` + newline pair before it recognizes operators and words, so `cat <\` +
# newline + `<EOF` is a heredoc and `pulls/5/mer\` + newline + `ge` is the merge
# endpoint; round 6 found the split `<<` walking past `case $CMD in *'<<'*)`, the
# tag parser and the mirrored lib rule. From here on CMD IS the joined string:
# the bound, the arming screens, the any-mention body rule, the lib strip and
# the scanner all read it (the lib stays canon; the join is gate-local, before it
# is called). Backslashes pair left to right as bash pairs them (`\\` + newline
# keeps its newline). It joins inside single quotes and heredoc bodies too, where
# bash keeps the pair: quote boundaries do not move, and a body can only get
# longer, which the any-mention body rule then reads (fail closed). The ONE place
# bash does not join and joining would hide code is a comment (`# note \` +
# newline + `gh pr merge 5` runs the merge). So a join on a logical line that may
# hold a comment start (a `#` at the line start or after a blank or ; & | ( ) < >
# `) marks the command AMBIGUOUS, refused below once it arms. Over 4096 joins is
# ambiguous too. Skipped over the 1 MB bound, which refuses on its own below.
_bsnl_amb=0
if [ "${#CMD}" -le 1048576 ]; then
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
    *) _bsnl_amb=1 ;;   # the join could not run: keep the raw command, refuse once it arms
  esac
fi
# The screen needs `merge` AND `gh`. It is also run over a copy of the command
# with every quote and backslash removed, because the shell removes them before
# gh ever runs: `g''h pr merge 5`, `g\h pr merge 5` and `'gh' pm 5` all run gh,
# and none contains the literal `gh` the raw screen looks for (#371 review).
# A `gh` ALIAS (`gh pm 5`, where pm expands to `pr merge`) carries no `merge`
# at all, so a command that invokes gh with any word is also let through to
# the scanner, which refuses a gh word that is not a built-in (GH BUILT-INS ONLY).
# Pure bash here, and Bash-3.2-safe (no ${x,,}: macOS still ships 3.2), because
# this runs on every shell call.
# Continuations FIRST (#371 round 3): bash deletes backslash-newline and joins
# the words, so `g\<newline>h` runs gh; deleting only the backslash left `g`,
# a newline and `h`, and the command exited here before the lexer saw it.
# PowerShell's backtick is its escape and continuation character, so it goes too.
# A RAW BOUND before anything else touches the payload (round 3): the passes
# below are linear, but a multi-megabyte command naming gh could still outlive
# the harness timeout, and a killed hook reads as ALLOW.
# Unconditional (round 4): it first applied only to a command containing `gh`,
# and a quote-split `g''h` walked past that test into the passes it guards.
if [ "${#CMD}" -gt 1048576 ]; then
  echo "BLOCKED: this command is ${#CMD} bytes long — over the merge gate's 1 MB bound. Split it, or move its data into a file." >&2
  trap - EXIT; exit 2
fi
CMD_UNQ=${CMD//\\$'\r\n'/}; CMD_UNQ=${CMD_UNQ//\\$'\n'/}
CMD_UNQ=${CMD_UNQ//\`$'\r\n'/}; CMD_UNQ=${CMD_UNQ//\`$'\n'/}
CMD_UNQ=${CMD_UNQ//\'/}; CMD_UNQ=${CMD_UNQ//\"/}; CMD_UNQ=${CMD_UNQ//\\/}; CMD_UNQ=${CMD_UNQ//\`/}
# A FOLDED copy for expansion syntax (round 4): bash expands `{g,}h` and
# `g{h,}` to gh and `$'h'` to h before gh runs, so braces, commas and `$` are
# dropped here too. Only ever used to ARM the gate, never to decide it.
CMD_FOLD=${CMD_UNQ//[\{\},\$]/}
gh_invoked() {
  case $CMD_UNQ in
    # gh followed by anything that cannot continue a name or a path — a blank, a
    # glued redirection (`gh>out pm 81`), or the punctuation of an argv list in
    # another language (`subprocess.run(['gh','pm','81'])`) — or ending the text.
    *[gG][hH][!A-Za-z0-9_./-]*|*[gG][hH]|*[gG][hH].[eE][xX][eE][[:space:]]*|*[gG][hH].[eE][xX][eE][\<\>]*) return 0 ;;
  esac
  return 1
}
# ANSI-C / locale quoting is never early-allowed (final codex pass): `$'\x67\x68'`
# decodes to gh only when bash runs it, so no copy of the text here names gh,
# and the refusal further down was unreachable behind this line.
_esc=0; case $CMD in *"\$'"*|*'$"'*) _esc=1 ;; esac
# 1.21 (LCX 2.0p, #709/#710; LMZ #859 round 6): FAIL-CLOSED ON ANY MENTION in a heredoc or here-string body,
# superseding opener parsing. Rounds 3 to 5 each found one more spelling of a
# substitution opener that a parser missed (the last: `$\` + newline + `(`, which
# bash joins into `$(`). So every line hook_strip_heredocs drops (exactly its tag
# rule: a quoted delimiter too, since `bash <<'EOF'` runs its body, and the lines
# it drops after a misread `<<<word`) and the rest of every line holding `<<<` is
# normalized (backslash-newline joined, then every backslash and quote dropped)
# and checked as written, with expansions collapsed (`g${x}h`, `g$(true)h`,
# `$x` removed) and with { } , $ dropped (`{g,}h`). A merge mention refuses:
# the whole words gh ... pr ... merge in order, or the REST/GraphQL merge words
# (pulls/<n>/merge, mergePullRequest). Placed BEFORE the early allow,
# because a body holding `curl .../pulls/5/merge` names no gh. Run only when the
# command holds `<<`. KNOWN COST: a body that only MENTIONS a merge (a PR body, an
# issue, a commit message, a §14 record) is refused too. Pass such text with
# --body-file <file> or git commit -F <file>, never through a heredoc.
case $CMD in
  *'<<'*)
    _hd_mention=$(printf '%s' "$CMD" | awk '
      function mtok(t) {
        t = tolower(t)
        if (t ~ /pulls\/[^ \t\n]*\/merge|mergepullrequest/) return 1
        gsub(/\.exe/, "", t); gsub(/[^a-z0-9_]+/, " ", t); t = " " t " "
        return (t ~ / gh (.* )?pr (.* )?merge /)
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
      BEGIN { intag = ""; hit = 0 }
      intag != "" {
        line = $0; sub(/^[ 	]+/, "", line); sub(/[ 	]+$/, "", line)
        if (line == intag) { if (mention(body)) hit = 1; intag = ""; body = ""; next }
        body = body $0 "\n"; next
      }
      {
        if ((k = index($0, "<<<")) > 0 && mention(substr($0, k + 3))) hit = 1
        if (match($0, /<<-?[ 	]*'"'"'?"?[A-Za-z_][A-Za-z0-9_]*'"'"'?"?/)) {
          t = substr($0, RSTART, RLENGTH)
          gsub(/^<<-?[ 	]*/, "", t); gsub(/['"'"'"]/, "", t)
          intag = t; body = ""
        }
      }
      END { if (intag != "" && mention(body)) hit = 1; print (hit ? "M" : "-") }') || _hd_mention=''
    case $_hd_mention in
      -) ;;
      M)
        cat >&2 <<'EOF'
BLOCKED: a heredoc or here-string body in this command names a merge (gh pr merge,
or the REST/GraphQL merge endpoint). This gate is FAIL-CLOSED on any such mention
(#709): bash runs a body's substitutions, and `bash <<'EOF'` runs a quoted body,
and a text matcher cannot tell every spelling of "runs" from "only mentions".
If this is a merge, run it directly: gh pr merge <number> --squash. If it is prose
(a PR body, an issue, a commit message, an audit record), put the text in a file
and pass it with --body-file <file> or git commit -F <file>.
In a merge-queue project (mode=queue) the merge is an enqueue: gh pr merge <number> --auto --match-head-commit <head sha>
EOF
        trap - EXIT; exit 2 ;;
      *)
        echo "BLOCKED — merge gate degraded: it could not scan this command's heredoc bodies (awk failed). Repair awk on PATH, then retry." >&2
        trap - EXIT; exit 2 ;;
    esac ;;
esac
# A COMMAND WORD THE GATE CANNOT READ IS REFUSED WHEN THE COMMAND COULD REACH A
# MERGE (#809, fail closed by construction; Charles via the conductor, after five
# codex rounds, then one sweep against the bash grammar after round 6). The lexer
# reads gh only where it is spelled; after a literal gh it already refuses any
# word it cannot read. So the hole is a COMMAND word whose text is decided at run
# time. Earlier cuts tried to work out what such a word expands to (paren, quote
# and case tracking) and every fix opened the next spelling. This one does not
# parse. It over-approximates where a command word can start and refuses any such
# word that is not literal text.
# UNREADABLE (gunr): $ in any form ($X ${..} $(..) $'..' $".."), a glob ? * [ ]
# (POSIX [:class:] too), a brace { }, a leading ~, (bash) a backslash, a word
# glued to an OPENING backtick (g`printf h`), an extglob ?( *( +( @( !(, and a
# process substitution <( ) >( ) in a program or wrapped position.
# COMMAND POSITION: the start; after ; & | && || newline ( and a backtick; after
# then do else elif if while until ! { } (so a function body f() { }, function
# f { } and a group); after ) only when the text holds a case (a case arm);
# after an assignment and a redirect (2>f, {fd}>f, >f); every word after a
# wrapper (time coproc trap env command builtin exec sudo nice nohup timeout
# stdbuf xargs eval source . watch flock chroot ... and find -exec), its options
# and NAME=val included; and the -c string of a shell (bash -c, sh -ec, pwsh -c).
# The words [ [[ ] ]] { } and a word ) closes at once (a case pattern) are exempt.
# COULD REACH A MERGE: a substitution ($( or a backtick) is left once the
# allowances are applied; ANSI-C or locale quoting; the text names merge or
# graphql (quotes and backslashes removed); a glob, brace or extglob word could
# expand to merge (gglobm, read fail closed); an expansion glued to a word char.
# Refused: an unreadable word in command position on such a line; also, with no
# merge named, an unreadable program word followed by an unreadable argument
# ($X pr $Y 5 after printf -v); a brace or extglob ARGUMENT on a merge line
# (gh {pr,} merge, m@(e)rge); xargs -I/-i/-J/--replace, alias, hash and enable on
# a merge line; an encoded PowerShell command (pwsh -e ...) anywhere.
# Allowances, the only ones (each must be the WHOLE word or value, quoted where
# word splitting could inject arguments, and hold no $ ( ) backtick or backslash):
#   (a) NAME=$(...) or NAME="$(...)"   (b) --body / --body-file / --subject / -F
#   followed by "$(...)"   (c) $(git rev-parse --show-toplevel)/ as a path prefix
#   (d) a whole arithmetic $(( ... )) of names, digits, operators and simple $(...).
# A backtick glued to NAME= is an assignment value, not a command word.
# Single quotes are NOT read (no quote tracking): a $ or glob char inside an inline
# bash -c '...' or a printf-built script on a merge-reaching line is refused.
# STATE (round 7, then an audit of every place the scan clears a flag): with a
# quote on the line a separator may be quoted text, so it adds a command
# position but clears no wrapper, shell or xargs state; command names and
# options are compared as bash runs them (quotes and backslashes removed, path
# and .exe dropped); a ( saves the state it opens inside and its ) restores
# it, so the rest of a word after $(...) keeps the position the word had; a <(
# opens no redirect target; an allowed body-flag substitution that a wrapper
# makes the program word is unreadable (strace -F "$(...)").
# A lexical gate on the client cannot be complete: server-side enforcement of
# the review verdict is #800 PR F.
# Residuals, stated: a program word read from a file (./m.sh, bash script.sh,
# variables from a sourced file used as the whole command); an interpreter that
# is not a shell (python -c, node -e) running code it builds; a gh alias.
# An allowed substitution's $ is read as a literal char; its body is still scanned.
# Both collapse() copies below (arming, and the collapsed scan) call it.
_GLUE_AWK='
  BEGIN { E3 = sprintf("%c", 3); E4 = sprintf("%c", 4); E5 = sprintf("%c", 5); E6 = sprintf("%c", 6) }
  # an allowed substitution: the $ of the first $( in each match becomes E3
  function gallow(t, re,   out, s, m, nc, d) {
    out = ""; s = t
    while (match(s, re)) {
      m = substr(s, RSTART, RLENGTH); nc = substr(s, RSTART + RLENGTH, 1)
      if (nc == "" || nc ~ /[ \t\n;&|)]/) { d = index(m, "$("); if (d) m = substr(m, 1, d - 1) E3 substr(m, d + 1) }
      out = out substr(s, 1, RSTART - 1) m; s = substr(s, RSTART + RLENGTH)
    }
    return out s
  }
  # (d) a WHOLE arithmetic $(( ... )) built only of names, digits, operators,
  # $name and simple $(...): its $(( and each inner $( read as literal chars, the
  # inner bodies still scanned. Bash reads a $(( that closes with )) as
  # arithmetic, whose value is a number; BP001 $((printf g) )h and BP002
  # $((printf g);(true))h hold a ( ) or a ; and never match. The outer $ becomes
  # E5, which gfail refuses in a command word: an arithmetic value run as a
  # command (or glued into one) is never a canon shape.
  function garith(t,   out, s, m) {
    out = ""; s = t
    while (match(s, "[$][(][(]([ \t]|[A-Za-z0-9_+*/%<>=!&|^~?:,.-]|[$][A-Za-z_][A-Za-z0-9_]*|[$][(][^()$`\\\\]*[)])*[)][)]")) {
      m = substr(s, RSTART, RLENGTH); m = E5 substr(m, 2); gsub(/[$][(]/, E3 "(", m)
      out = out substr(s, 1, RSTART - 1) m; s = substr(s, RSTART + RLENGTH)
    }
    return out s
  }
  # gglobm(w): could the word expand to the word merge, or end in a path
  # component that is merge? Read FAIL CLOSED: ? is any char, a [...] class
  # (POSIX [:lower:] classes and a leading ] included) any one char, and *, a
  # {...} brace and an extglob ?( *( +( @( !( any run of chars, except a plain
  # list {a,b,} of word chars, which is its alternatives. A word char is
  # itself; any other char ends a candidate (merge holds none). A candidate may
  # also start at a wildcard. The regex built here holds only word chars, ., .*
  # and (a|b) or (a|b)? groups of word chars, so it is always valid.
  function gglobm(w,   n, T, i, j, c, d, L, r, s, sp, lit, B) {
    n = 0; L = length(w)
    for (i = 1; i <= L; i++) {
      c = substr(w, i, 1)
      if (c ~ /[A-Za-z0-9_]/) { T[++n] = c; continue }
      if (c ~ /[?*+@!]/ && substr(w, i + 1, 1) == "(") {
        d = 0; for (j = i + 1; j <= L; j++) { s = substr(w, j, 1); if (s == "(") d++; else if (s == ")" && --d == 0) break }
        if (j <= L) { T[++n] = ".*"; i = j; continue }
      }
      if (c == "?") { T[++n] = "."; continue }
      if (c == "*") { T[++n] = ".*"; continue }
      if (c == "[") {
        j = i + 1; if (substr(w, j, 1) ~ /[!^]/) j++; if (substr(w, j, 1) == "]") j++
        while (j <= L) {
          if (substr(w, j, 2) == "[:") { s = index(substr(w, j + 2), ":]"); if (!s) break; j += s + 3; continue }
          if (substr(w, j, 1) == "]") break
          j++
        }
        if (j <= L) { T[++n] = "."; i = j; continue }
      }
      if (c == "{") {
        d = 0; for (j = i; j <= L; j++) { s = substr(w, j, 1); if (s == "{") d++; else if (s == "}" && --d == 0) break }
        if (j <= L) {
          # a plain list {a,b,} of word chars is its alternatives (bash makes
          # each one); a range, a nested brace or anything else is any run.
          s = substr(w, i + 1, j - i - 1)
          if (s ~ /^[A-Za-z0-9_,]*$/ && index(s, ",")) {
            d = split(s, B, ","); r = ""; sp = 0
            for (c = 1; c <= d; c++) { if (B[c] == "") sp = 1; else r = r (r == "" ? "" : "|") B[c] }
            if (r != "") T[++n] = "(" r ")" (sp ? "?" : "")
            i = j; continue
          }
          T[++n] = ".*"; i = j; continue
        }
      }
      T[++n] = "|"
    }
    # A candidate of wildcards alone (the .* of a sed regex s/^.*/) is skipped
    # when the word also holds a separator: it is a pattern argument, not a file
    # name. A word that is ALL wildcards (*, ?????) still counts.
    sp = 0; for (i = 1; i <= n; i++) if (T[i] == "|") sp = 1
    for (i = 1; i <= n; i++) {
      if (T[i] == "|") continue
      if (i > 1 && T[i - 1] != "|" && T[i] != ".*" && T[i] != ".") continue
      r = ""; lit = 0; for (j = i; j <= n && T[j] != "|"; j++) { r = r T[j]; if (T[j] ~ /[a-z0-9_]/) lit = 1 }
      if (sp && !lit) continue
      if ("merge" ~ ("^" r "$")) return 1
    }
    return 0
  }
  # gunr(w): a word the gate cannot read: an expansion ($, an E5 arithmetic), a
  # glob (? * [ ]), a brace ({ }), a leading tilde, or (bash) a backslash.
  function gunr(w) {
    if (w ~ /[$?*[{}]/ || index(w, "]") || index(w, E5) || w ~ /^~/) return 1
    if (PSV != 1 && index(w, "\\")) return 1
    return 0
  }
  # gbrace(w): a brace expansion ({a,b} or {a..b}, never ${...}) in a word
  function gbrace(w) { return (w ~ /(^|[^$])[{][^{}]*(,|[.][.])[^{}]*[}]/) }
  function gfail(b,   t, L, i, c, pc, pn, w, wcp, wgl, wrt, cp, wrap, rt, reach, lw, g, nw, ww, k, bn, hc, u, ucw, wx, lc, j, bto, shf, psf, qs, wo, d, SG, SW, SU, SX, SS, SP, pw, ew) {
    t = b
    # PowerShell: a backtick is an escape (the char after it is literal), a
    # backslash a path char. Bash: backslash-newline joins the line.
    if (PSV == 1) gsub(/`/, "", t); else gsub(/\\\n/, "", t)
    while (match(t, /[$][(]git rev-parse --show-toplevel[)]"?\//)) t = substr(t, 1, RSTART - 1) E6 substr(t, RSTART + 1)
    t = gallow(t, "(--body-file|--body|--subject|-F)( +|=)\"[$][(][^()$`\\\\]*[)]\"")
    t = gallow(t, "(^|[ \t\n;&|(])[A-Za-z_][A-Za-z0-9_]*=(\"[$][(][^()$`\\\\]*[)]\"|[$][(][^()$`\\\\]*[)])")
    t = garith(t)
    # COULD REACH A MERGE: a substitution is left, the text names merge or
    # graphql (quotes and backslashes removed), ANSI-C or locale quoting, an
    # expansion glued to a word char, or a glob/brace/extglob word matches merge.
    reach = (index(t, "$(") > 0) || (PSV != 1 && index(t, "`") > 0) || (index(t, "$\047") > 0) || (index(t, "$\"") > 0)
    lw = tolower(t); gsub("[\"\047\\\\]", "", lw)
    if (index(lw, "merge") || index(lw, "graphql")) reach = 1
    g = t; gsub("[\"\047]", E4, g)
    if (g ~ ("[A-Za-z0-9_]" E4 "*[$][A-Za-z_{]") || g ~ ("[$][{][^}]*[}]" E4 "*[A-Za-z0-9_]") || g ~ ("[$][A-Za-z_][A-Za-z0-9_]*" E4 "+[A-Za-z0-9_]")) reach = 1
    if (!reach) {
      nw = split(lw, ww, /[ \t\n;&|<>`]+/)
      for (k = 1; k <= nw; k++) if (ww[k] ~ /[][?*{}()]/ && gglobm(ww[k])) { reach = 1; break }
    }
    # Only a case pattern puts a command right after a ): (a) ends a subshell, a
    # $( ) or <( ) a word piece. So ) starts a command word only when the text
    # holds the reserved word case, which is never quoted or escaped.
    hc = ((" " t " ") ~ /[^A-Za-z0-9_]case[ \t\n]/)
    # QUOTED SEPARATORS (#809 round 7). The scan reads no quotes, so with a quote
    # on the line any ; & | ( ) or backtick may be quoted text. Every state change
    # must then fail closed: a separator still ADDS a command position, but it
    # no longer CLEARS wrap, wx, shf or psf (xargs -E ";" $X), and every word
    # glued to a backtick is read as glued to an opening one. ucw still clears:
    # a separator inside an argument of $X becomes part of that argument and
    # breaks the gh parse, and keeping it would refuse every grep -E "a|b?".
    # A ) that the scan pairs with a ( still excuses the word it closes: a quoted
    # ) inside a program word needs a directory whose name holds it, and a
    # command that can make one can as well link gh under any name (the stated
    # residual). A PowerShell backtick escapes a separator too.
    qs = (index(b, "\"") > 0) || (index(b, "\047") > 0) || (PSV == 1 && index(b, "`") > 0)
    # The scan. cp: the next word is in command position. wrap: every word is,
    # until the next separator (after a wrapper). ucw: the program word of this
    # simple command is unreadable, so an unreadable argument refuses even with no
    # merge named ($X pr $Y 5). wx: the wrapper was xargs.
    L = length(t); cp = 1; wrap = 0; rt = 0; w = ""; pc = ""; pn = ""; ucw = 0; wx = 0; bto = 0; shf = 0; psf = 0; d = 0; pw = ""; ew = ""
    for (i = 1; i <= L + 1; i++) {
      c = (i <= L) ? substr(t, i, 1) : " "
      # bash: a backslash makes the next char part of the word (\; does not end it)
      if (PSV != 1 && c == "\\" && i < L) {
        if (w == "") { wcp = cp || wrap; wgl = (pc == ")" || pc == "`"); wrt = rt; rt = 0 }
        w = w c substr(t, i + 1, 1); i++; pc = substr(t, i, 1); pn = pc; continue
      }
      if (c ~ /[ \t\n;&|<>()]/ || (PSV != 1 && c == "`")) {
        if (w != "") {
          lc = substr(w, length(w))
          wo = tolower(w); gsub("[\"\047]", "", wo); if (PSV != 1) gsub(/\\/, "", wo)
          # 2>file and {fd}>file: the word is the fd of the redirect, not a command
          if (c ~ /[<>]/ && pc == lc && w ~ /^([0-9]+|[{][A-Za-z_][A-Za-z0-9_]*[}])$/) { }
          else if (wrt && !qs) { }
          else if (wcp) {
            if (w ~ /^[A-Za-z_][A-Za-z0-9_]*[+]?=/) { }
            else {
              u = 0
              # a word that ) closes at once runs with no arguments, so it cannot
              # merge; that is also every case pattern (*), a|b), (c))
              if (w != "[" && w != "[[" && w != "]" && w != "]]" && w != "{" && w != "}" && !(c == ")" && (d > 0 || hc))) {
                if (gunr(w)) u = 1
                # glued to an OPENING backtick: g`printf h` (backticks do not nest
                # unescaped, so they pair in order; bto counts them)
                if (PSV != 1 && c == "`" && pc == lc && (!bto || qs) && w !~ /^(esac|fi|done|[}]|]])$/) u = 1
                # an allowed $( ) (the value of a body or subject flag) where a wrapper
                # makes it the program word: strace -F "$(printf /usr/bin/gh)"
                if (wrap && index(w, E3) && pw !~ /^--(body|body-file|subject)$/) u = 1
                # an extglob: ? * + @ ! glued to a ( (g@(h), g+(h), g!(x)); any
                # other word glued to ( is a function name or a syntax error
                if (c == "(" && pc == lc && lc ~ /[?*+@!]/) u = 1
                if (wgl) { bn = w; gsub("[\"\047]", "", bn); sub("^.*[/\\\\]", "", bn); bn = tolower(bn); if (bn == "gh" || bn == "gh.exe") return 1 }
              }
              if (u && (reach || ucw)) return 1
              if (u) ucw = 1
              k = tolower(w); gsub("[\"\047]", "", k); if (PSV != 1) gsub(/\\/, "", k)
              sub(/^.*[\/\\]/, "", k); sub(/[.]exe$/, "", k)
              # a command that defines what a name runs (alias m=gh; hash -p)
              if (reach && k ~ /^(alias|hash|enable)$/) return 1
              if (k ~ /^(then|do|else|elif|if|while|until|!|[{}])$/) { }
              else if (k ~ /^(time|coproc|trap|env|command|exec|sudo|doas|nice|nohup|timeout|stdbuf|builtin|setsid|xargs|ionice|taskset|chrt|unbuffer|flock|watch|nsenter|chroot|strace|ltrace|runuser|su|\.|source|eval|npx|bunx|uvx|invoke-expression|iex|start-process|saps|invoke-command|icm)$/) { wrap = 1; if (k == "xargs") wx = 1 }
              else {
                # a shell runs its -c string as commands (bash script.sh runs a
                # file: the stated residual, and the canon loaders run bash "$rc")
                if (k ~ /^(bash|sh|zsh|dash|ksh|mksh|busybox|pwsh|powershell)$/) shf = 1
                if (k ~ /^(pwsh|powershell)$/) psf = 1
                if (!wrap) cp = 0
              }
            }
          }
          else {
            # an argument word. After an unreadable program word, an argument
            # that is an expansion, a brace, or a glob that could be merge
            # refuses with no merge named ($X pr $Y 5 after printf -v)
            if (ucw && (w ~ /[$`]/ || index(w, E5) || gbrace(w) || (w ~ /[][?*{}()]/ && gglobm(tolower(w))))) return 1
            # a shell: the word after -c (bash -c, sh -ec) and what follows are
            # commands; an encoded PowerShell command cannot be read at all
            if (psf && wo ~ /^-e(c|n[a-z]*)?$/) return 1
            if (shf && wo ~ /^-([a-z]*c[a-z]*|command)$/) { wrap = 1; cp = 1 }
            if (reach && gbrace(w)) return 1
            # an extglob argument: m@(e)rge
            if (reach && c == "(" && pc == lc && lc ~ /[?*+@!]/) return 1
          }
          # { and } open and close a group or a function body: a command follows
          if (w == "{" || w == "}") cp = 1
          # xargs -I/-i/-J/--replace makes its input the program word
          if (wx && reach && wo ~ /^(-[iij]|--replace)/) return 1
          if (wo ~ /^-(exec|execdir|ok|okdir)$/) { wrap = 1; cp = 1 }
          pw = wo; ew = w; w = ""
        }
        # a process substitution <( ) >( ) yields a path: as a program word, or
        # a wrapped one (source <(...)), it runs what the gate cannot read
        if (c == "(" && (pc == "<" || pc == ">") && (cp || wrap || shf) && reach) return 1
        # PowerShell & ( ... ) or . ( ... ) calls whatever the expression yields
        if (PSV == 1 && c == "(" && (pn == "&" || pn == ".")) return 1
        # ( saves the state it opens inside, ) restores it: after $(...) the
        # rest of the word keeps the position the word had ("$(git rev-parse
        # --show-toplevel)"/g[h] is still a program word), and the flags of
        # the command around it come back. A <( opens no redirect target.
        if (c == "(") { d++; SG[d] = (pc != "" && pc !~ /[ \t\n;&|<>()]/ && ew !~ /^[A-Za-z_][A-Za-z0-9_]*[+]?=/) ? wcp : 0; SW[d] = wrap; SU[d] = ucw; SX[d] = wx; SS[d] = shf; SP[d] = psf; rt = 0 }
        if (c ~ /[;&|\n(]/ && !(c == "(" && (pc == "<" || pc == ">"))) { cp = 1; ucw = 0; if (!qs) { wrap = 0; wx = 0; shf = 0; psf = 0 } }
        else if (c == "(") cp = 1
        else if (c == ")") {
          if (d > 0) { cp = hc || SG[d]; wrap = SW[d] || (qs && wrap); ucw = SU[d]; wx = SX[d] || (qs && wx); shf = SS[d] || (qs && shf); psf = SP[d] || (qs && psf); d-- }
          else cp = 1
        }
        else if (c ~ /[<>]/) rt = 1
        # a backtick glued to NAME= opens the value of an assignment, not a command
        else if (c == "`") { if (cp && !(pc == "=" && ew ~ /^[A-Za-z_][A-Za-z0-9_]*[+]?=$/) && reach) return 1; cp = 1; bto = !bto }
        pc = c; if (c !~ /[ \t]/) pn = c
        continue
      }
      if (w == "") { wcp = cp || wrap; wgl = (pc == ")" || pc == "`"); wrt = rt; rt = 0 }
      w = w c; pc = c; pn = c
    }
    return 0
  }
'
# THE ARMING SCREEN OVER-ARMS, NEVER UNDER-ARMS (1.21, LCX 2.0p; probes on main +
# codex cxr-f4d7bca1): arming only decides whether the lexer runs, so a false arm
# costs milliseconds and a missed arm is a bypass. `g${x}h pr merge 5`,
# `g$((0))h …` and `g$(true)h …` folded to gxh and never armed. So the screen
# also reads a COLLAPSED copy (every spliced expansion removed, as bash removes
# an empty one; bounded, a collapse that cannot finish arms), and arms on any
# `mer` beside any expansion or quote character. The lexer and the collapsed
# scan below decide.
# Only a command holding `$` or a backtick can splice anything, so only then is
# the collapsed copy built (the other arming rules stay the only ones that
# answer for the rest, and a mutant of any of them stays observable).
CMD_COLL=''
case $CMD in *'$'*|*'`'*)
CMD_COLL=$(printf '%s' "$CMD" | LC_ALL=C awk "$_GLUE_AWK"'
  # collapse(): the text with every expansion SPLICED into a word removed, the
  # way an empty expansion disappears when bash runs it: ${...} innermost first
  # (nested ${x:-${y}} too), $((...)), $name, and a $(...) or backtick pair glued
  # to word characters on BOTH sides (g$(true)h). An unglued $(...) keeps its
  # text, so the commands inside it are still read. Bounded: past 4096 steps CLX
  # is set and the caller fails closed (LCX 2.0p, codex cxr-f4d7bca1 + probes).
  # A one-sided glue that could spell a merge sets CLX = 2 (#809, see _GLUE_AWK).
  function collapse(b,   n, p, GR) {
    if (gfail(b)) { CLX = 2; return b }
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
  END { c = collapse(b); if (CLX) printf "\001"; else printf "%s", c }') || CMD_COLL=$'\001' ;;
esac
_coll_arm=0
case $CMD_COLL in $'\001'*) _coll_arm=1 ;; esac
CMD_COLL_U=${CMD_COLL//\\$'\n'/}; CMD_COLL_U=${CMD_COLL_U//\'/}; CMD_COLL_U=${CMD_COLL_U//\"/}; CMD_COLL_U=${CMD_COLL_U//\\/}
case $CMD_COLL_U in *[gG][hH][!A-Za-z0-9_./-]*|*[gG][hH]) _coll_arm=1 ;; esac
hook_armed "$CMD_COLL_U" && _coll_arm=1
case $CMD in *[Mm][Ee][Rr]*) case $CMD in *'$'*|*'`'*|*\\*|*"'"*|*'"'*) _coll_arm=1 ;; esac ;; esac
# a glob can spell gh or merge with no $ at all (/usr/bin/g[h] pr m?rge): arm, and
# let the collapsed scan's gfail() decide (#809)
case $CMD in *'['*|*'?'*|*'*'*) _coll_arm=1 ;; esac
# braces, a tilde, a backslash, an extglob or a process substitution make a word
# the gate cannot read too, and merge/graphql named anywhere arms (#809 sweep)
case $CMD in *'{'*|*'}'*|*'~'*|*\\*|*'@('*|*'+('*|*'!('*|*'<('*|*'>('*|*[Mm][Ee][Rr][Gg][Ee]*|*[Gg][Rr][Aa][Pp][Hh][Qq][Ll]*|*[Pp][Ww][Ss][Hh]*|*[Pp][Oo][Ww][Ee][Rr][Ss][Hh][Ee][Ll][Ll]*) _coll_arm=1 ;; esac
hook_armed "$CMD" || hook_armed "$CMD_UNQ" || hook_armed "$CMD_FOLD" || gh_invoked || [ "$_esc" = 1 ] || [ "$_coll_arm" = 1 ] || allow
# #709 round 7: an armed command whose join met a possible `#` comment (or could
# not run) is refused: bash does not join inside a comment, so the gate cannot
# tell which line runs.
if [ "$_bsnl_amb" = 1 ]; then
  echo "BLOCKED: this command continues a line (backslash-newline) that may hold a # comment, and bash does not continue a comment, so the merge gate cannot tell which line runs (#709). Run the merge on its own line: gh pr merge <number> --squash. In a merge-queue project (mode=queue) the merge is an enqueue: gh pr merge <number> --auto --match-head-commit <head sha>" >&2
  trap - EXIT; exit 2
fi

# awk is probed too (#371): the heredoc stripper and the merge scanner below are
# both awk programs, and an awk that prints nothing would read as "no merge in
# this command" — the whole gate skipped, not merely one condition.
BROKEN_TOOL=$(hook_probe_toolchain && hook_probe_awk) || {
  printf '%s\n' \
    "BLOCKED — merge gate degraded. This is NOT a verdict on your merge." \
    "" \
    "$HOOK_NAME cannot trust its own matchers: '$BROKEN_TOOL' failed a" \
    "known-answer probe, and the target resolution and every precondition check" \
    "are '$BROKEN_TOOL' invocations — so they would silently find nothing and" \
    "this merge would be permitted with no precondition checked at all." \
    "" \
    "Repair '$BROKEN_TOOL' on PATH, then retry." >&2
  trap - EXIT; exit 2
}
# Round-4 catch: `gh pr merge` was matched as an ADJACENT token sequence, but
# -R/--repo is valid on the `gh pr` group and may sit BEFORE the subcommand
# (`gh pr --repo o/r merge 77 --admin`), which slipped past the matcher and
# bypassed all four preconditions. Match gh/pr/merge in ORDER, not adjacently.

# ── STRIP HEREDOC BODIES BEFORE DECIDING ANYTHING (#306) ──────────────────────
# A heredoc body is DATA the command writes, never a command the shell runs. The
# trigger scan below matched the pattern anywhere in the payload, so WRITING
# DOCUMENTATION ABOUT A PRIVILEGED MERGE was read as performing one.
#
# Three live occurrences, all in one session, none of them a merge attempt:
#   (1) a valid merge whose later `echo` mentioned the word (refused)
#   (2) close-out.js writing its own §14 audit record, which is prose about a
#      merge (refused — the executor had to route around its own gate)
#   (3) `gh issue create` filing the bug report for 1 and 2, whose body quoted the
#      command form (refused — the gate suppressed its own paper trail)
# A fourth occurred while reproducing them for this fix.
#
# This repo's product IS documentation about enforcement. Every §14 record, every
# DECISIONS entry about a merge, every revision row describing --admin behaviour
# is prose containing these exact tokens. The corpus most likely to trip this
# gate is the corpus this repo exists to produce.
#
# SAFETY: stripping is NOT a widening. A command carrying heredoc prose AND a
# real invocation still triggers — pinned by a case — so an invocation cannot be
# hidden behind a heredoc. Handles <<TAG, <<'TAG' and <<-TAG.
# THE STRIPPER NOW LIVES IN THE LIBRARY (#326). It was inline here, and the
# sibling guard carried no copy at all — which is how worktree-hygiene-guard
# kept reading heredoc prose as commands for as long as it did. One primitive,
# two callers, and the suite pins that both strip identically.
# An awk stage that FAILED prints nothing, and nothing reads as "no merge here".
# Every scan stage below therefore refuses on its own failure instead of letting
# an empty result allow the command.
refuse_unscannable() {
  printf '%s\n' \
    "BLOCKED — merge gate degraded. This is NOT a verdict on your command." \
    "" \
    "$HOOK_NAME could not scan this command for a merge invocation (the '$1'" \
    "stage failed), and an empty scan would read as 'no merge here'. It refuses" \
    "rather than guess. Repair awk/tr on PATH, then retry." >&2
  trap - EXIT; exit 2
}
CMD_SCAN=$(hook_strip_heredocs "$CMD") || refuse_unscannable "heredoc strip"
[ -n "$CMD_SCAN" ] || refuse_unscannable "heredoc strip"

# 1.21 (#708/#709; LMZ #859 /codex-review r4): an UNQUOTED heredoc body
# is not all data. Bash runs its $(…), its backticks and (5.3) its `${ cmd; }` /
# `${| cmd; }`, so `cat <<EOF` + `$(gh pr merge …)` merged with nothing checked.
# A body the stripper dropped whose tag is unquoted and which holds one of those
# openers goes back into the scanned text, whole, as lines of their own: the scan
# below then sees the merge, and the extra commands refuse it as not ONE plain
# command. Same tag rule as hook_strip_heredocs (the lib stays canon); a tag
# written with a quote is quoted, anything else (a backslash, a split) is read
# as unquoted, which can only refuse more.
_hd_runs=$(printf '%s' "$CMD" | awk '
  BEGIN { intag = "" }
  intag != "" {
    line = $0; sub(/^[ 	]+/, "", line); sub(/[ 	]+$/, "", line)
    if (line == intag) { if (hs || (!hq && body ~ /\$\(|`|\$\{[ 	\n|]/)) printf "%s", body; intag = ""; body = ""; next }
    body = body $0 "\n"; next
  }
  {
    if (match($0, /<<-?[ 	]*'"'"'?"?[A-Za-z_][A-Za-z0-9_]*'"'"'?"?/)) {
      t = substr($0, RSTART, RLENGTH)
      hq = (t ~ /['"'"'"]/)
      # A `<<<word` here-string is not a heredoc, but the stripper reads its
      # `<<word` as one and drops the lines after it, which bash RUNS: they all
      # go back, whatever they hold.
      hs = (RSTART > 1 && substr($0, RSTART - 1, 1) == "<")
      gsub(/^<<-?[ 	]*/, "", t); gsub(/['"'"'"]/, "", t)
      intag = t; body = ""
    }
  }
  END { if (intag != "" && (hs || (!hq && body ~ /\$\(|`|\$\{[ 	\n|]/))) printf "%s", body }') || refuse_unscannable "heredoc substitutions"
[ -n "$_hd_runs" ] && CMD_SCAN="$CMD_SCAN"$'\n'"$_hd_runs"

# A HEREDOC FED TO AN INTERPRETER IS CODE, NOT DATA. The strip above drops every
# heredoc body, which is right for `cat > doc.md <<EOF` and exactly wrong for
# `bash <<EOF`, `pwsh <<EOF` or `cat <<EOF | sh`, which RUN it: a merge written
# there passed with every precondition unchecked (on main too, behind --admin).
# The library stripper is shared, so the gate refuses the shape here instead: a
# heredoc read by a shell or interpreter, in a command that names gh anywhere.
# Round 4: matched on the command WITHOUT the heredoc bodies (a body that only
# MENTIONS `bash <<EOF` is prose, and was refused), with quotes removed and `\`
# read as `/`, on the interpreter BASENAME — `/bin/bash <<EOF`, `'bash' <<EOF`,
# `ba''sh <<EOF`, `sudo bash <<EOF` and `cat <<EOF | /bin/sh` all walked past a
# pattern that wanted a bare, unquoted name.
# Round 4: an ALLOWLIST OF INTERPRETERS was the wrong shape — `awk -f - <<EOF`,
# php, ssh and every name not on it ran a heredoc of gh commands unseen. So the
# test is now the other way round: a heredoc consumed by anything that is not a
# plain data sink (cat, tee, gh itself, git, a pager) is refused when the command
# names gh as a WORD — not the letters `gh` inside "through" or "high", which
# refused ordinary commands. Quoted spans with spaces are prose and are blanked
# (a PR title reading "bash <<EOF" is not a consumer); a quoted single word is
# unwrapped (`'bash'`, `ba''sh`), and `\` reads as `/`.
# After refuse-not-resolve (codex, Charles: refuse, do not model): EVERY heredoc
# opener on a line is checked, not the first — `cat <<A; bash <<B` hid a merge in
# B behind the sink `cat` — and the check also arms on ANSI-C / locale quoting
# anywhere in the command, because a `bash <<EOF` body spelling gh entirely in
# `$'\x67\x68'` escapes names no gh this screen can see, and with the body
# stripped nothing later saw a merge to refuse.
if [ "$_esc" = 1 ] || printf '%s' "$CMD_UNQ" | grep -Eiq '(^|[^A-Za-z0-9_.-])gh(\.exe)?([^A-Za-z0-9_-]|$)'; then
  _hd=$(printf '%s\n' "$CMD_SCAN" | awk '{
    line = $0
    while (match(line, /"[^" ]*"/))     line = substr(line, 1, RSTART - 1) substr(line, RSTART + 1, RLENGTH - 2) substr(line, RSTART + RLENGTH)
    while (match(line, /\047[^\047 ]*\047/)) line = substr(line, 1, RSTART - 1) substr(line, RSTART + 1, RLENGTH - 2) substr(line, RSTART + RLENGTH)
    gsub(/"[^"]*"/, "_", line); gsub(/\047[^\047]*\047/, "_", line); gsub(/\\/, "/", line)
    print line }')
  _consumer=$(printf '%s\n' "$_hd" | awk '
    function base(w) { sub(/^.*\//, "", w); w = tolower(w); sub(/\.exe$/, "", w); return w }
    function sink(w) { return (w ~ /^(cat|tee|gh|git|head|tail|wc|sort|type|more|less)$/) }
    function firstcmd(seg,  n, a, i) {
      n = split(seg, a, /[ \t]+/)
      for (i = 1; i <= n; i++) {
        if (a[i] == "" || a[i] ~ /^[A-Za-z_][A-Za-z0-9_]*=/ || a[i] ~ /^[0-9]*[<>]/) continue
        return a[i]
      }
      return ""
    }
    {
      rest = $0
      while ((at = index(rest, "<<")) > 0) {
        if (substr(rest, at + 2, 1) == "<") { rest = substr(rest, at + 3); continue }   # a here-string
        pre = substr(rest, 1, at - 1); post = substr(rest, at + 2)
        n = split(pre, p, /[;&|(]/); c = firstcmd(p[n])
        if (c == "") { t = post; sub(/^-?[ \t]*[^ \t;&|]*/, "", t); m = split(t, q, /[;&|]/); c = firstcmd(q[1]) }
        if (c != "" && !sink(base(c))) { print c; exit }
        t = post; sub(/^-?[ \t]*[^ \t;&|]*/, "", t)
        if (t ~ /^[^;&]*\|/) { c2 = firstcmd(substr(t, index(t, "|") + 1)); if (c2 != "" && !sink(base(c2))) { print c2; exit } }
        rest = post
      }
    }')
  if [ -n "$_consumer" ]; then
    cat >&2 <<EOF
BLOCKED: this command feeds a heredoc to '$_consumer', which is not a plain data
sink (cat, tee, gh, git, a pager), so the heredoc body may be CODE that runs —
and the command names gh or uses ANSI-C / locale quoting. The merge gate reads
heredoc bodies as data and cannot validate a merge inside one. If this is a
merge, run gh pr merge directly, as its own command: gh pr merge <number> --squash
In a merge-queue project (mode=queue) the merge is an enqueue: gh pr merge <number> --auto --match-head-commit <head sha>
EOF
    trap - EXIT; exit 2
  fi
fi

# EXPANSION SYNTAX IN A MERGE-SHAPED COMMAND IS REFUSED (round 4). bash turns
# `{g,}h`, `g{h,}`, `m{erge,}` and `$'\x67h'` into gh and merge after this hook
# has read the text, and `$'--admin'` or `{--admin,}` into flags. The lexer does
# not evaluate the shell, and a merge never needs any of it — so a brace-comma
# group or an ANSI-C / locale quote, in a command whose FOLDED text still names
# a merge or `gh … api`, is refused outright.
_ex=""
case $CMD in *"\$'"*|*'$"'*) _ex="ANSI-C or locale quoting (\$'…' / \$\"…\")" ;; esac
if [ -z "$_ex" ] && printf '%s' "$CMD_SCAN" | grep -Eq '\{[^{}[:space:]]*,[^{}[:space:]]*\}'; then _ex="a brace expansion ({a,b})"; fi
if [ -n "$_ex" ] && printf '%s' "$CMD_FOLD" | grep -Eiq 'merge|(^|[^a-z0-9_])gh(\.exe)?[[:space:]].*api'; then
  cat >&2 <<EOF
BLOCKED: this command combines $_ex with a gh merge or gh api. bash expands
that syntax AFTER the merge gate has read the command, so what runs is not what
was checked. A merge never needs it: run gh pr merge <number> --squash with
literal words.
In a merge-queue project (mode=queue) the merge is an enqueue: gh pr merge <number> --auto --match-head-commit <head sha>
EOF
  trap - EXIT; exit 2
fi

# ── #371: EVERY MERGE ARMS THIS GATE, NOT ONLY `--admin` ──────────────────────
# This line used to read `grep … merge … --admin || allow`, and its comment said
# "not a bypassing merge: nothing this gate covers". The premise was that branch
# protection covers the rest. It does not, on most repos this canon governs:
#
#   lettuce-codex main          no classic protection (404), 0 rulesets
#   liquid-acre-marketplace     none
#   wallet / manzana            rulesets: pull_request + required_status_checks
#   wallet-admin                classic: 1 required check + reviews
#
# and even where protection exists, NONE of it reads the posted review verdict
# (condition 2) or the close-out ratchet. Marketplace merged nine PRs (#73-78,
# #80-82) by plain squash with no verdict block, and nothing refused (#371). So
# conditions 2 and 3 and the ratchet now apply to EVERY merge; condition 1 (the
# declared mode) still applies only to a BYPASSING merge — see "WHICH MERGES OWE
# A DECLARATION" below for why.
#
# That is also what makes a plain-squash fork safe WITHOUT `--admin`. Some forks
# forbid the flag outright ("Plain squash, never --admin"); before this change
# they had no blocking gate at all. Nothing this gate prints tells anyone to add
# `--admin` — the fix for every refusal is on the PR, never the flag.
#
# A HARD SIZE BOUND, so the time bound is absolute. The awk walk the scanner
# replaced spun for 2.5-3 HOURS on long commands (two live processes,
# 2026-09-26), and a hook killed at the harness timeout reads as ALLOW. The
# degraded path already refuses a payload over 64 KB for the same reason; a
# command that names gh and is still over 64 KB once heredoc bodies are gone is
# refused here too, rather than scanned against the clock.
if [ "${#CMD_SCAN}" -gt 65536 ]; then
  printf '%s\n' \
    "BLOCKED: this command names gh and is ${#CMD_SCAN} bytes long even with its heredoc" \
    "bodies removed — over the merge gate's 64 KB scan bound. A merge command is" \
    "never that long, and scanning one that is risks the harness timeout, which" \
    "reads as ALLOW. Split the command, or move its data into a file." >&2
  trap - EXIT; exit 2
fi

# ── THE MERGE SCANNER: a shell LEXER, not a regex ─────────────────────────────
# A regex over the command line cannot see what the shell sees. The first cut
# of this scanner split words on blanks and segments on `;&|()`` without regard
# to quoting, and the #371 review found what that costs:
#   gh pr merge --body "a;b" 999 --squash   the `;` INSIDE the quotes cut the
#                                           tail, the positional was lost, and
#                                           the gate validated the CURRENT
#                                           branch's PR while gh merged 999
#   g''h pr merge 5 / gh pr '-R' o/r merge  quote removal happens BEFORE gh
#                                           runs, so these are gh and -R
#   gh -R o/r pr merge 5                    a flag's VALUE was read as gh's
#                                           command word, and nothing merged
# So this reads the command the way bash does: quotes are removed, `\` escapes
# the next character (a backslash-newline is a continuation, #182), blanks and
# TABs split words (#342), and `; & | ( ) \`` and newline end a simple command
# ONLY outside quotes. Inside double quotes `$(` and a backtick still start a
# command substitution, and are treated as boundaries.
#
# QUOTED STRINGS ARE ALSO CODE. `bash -c "gh pr merge 5"` runs the string, so
# the contents of every quoted string are lexed again, up to three levels deep.
# A merge found ONLY inside a quoted string is reported as Q and refused: the
# gate cannot tell a `bash -c` from prose in a --body, and a merge has no reason
# to be spelled inside quotes. Prose belongs in a heredoc or --body-file, which
# is data and is stripped above.
#
# Then, on each simple command (a "segment"), the first non-flag word after a
# `gh` word is gh's command — skipping -R/--repo AND their values — and the
# first non-flag word after `pr` is the subcommand. Output, one line each:
#   P <tail words, \034-separated>   a `pr merge`
#   A <pr> <owner/repo> <write>      the REST merge endpoint; a GET is a read
#   G                                a GraphQL merge mutation (node id: refused)
#   O <text>                         an opaque merge: an unexpanded, globbed
#                                    or splatted subcommand, a variable REST
#                                    endpoint, a substituted program word
#   B <endpoint>                     the branch Merges API (no PR at all)
#   Q <text>                         a merge found only inside a quoted string
#   C <why>                          a cross-repo / cross-host marker
#   N <word>                         gh run with a word that is not a built-in
#                                    (an alias or an extension): refused
#   I                                gh named inside a string an interpreter
#                                    may execute (bash -c, eval, | sh): refused
#
# BOUNDED AND LINEAR. The input is capped above; each character is lexed once
# per quoting level (at most four levels); words and queued strings are capped
# at 16 KB; every inner walk stops at the first non-flag word; and the scan
# EXITS at its second invocation, since a refusal is then certain.
#
# -v ps=1 reads PowerShell rules instead (the backtick escapes and continues, a
# backslash is literal). Which one applies is decided by the TOOL that will run
# the command, below — never by comparing the two readings.
#
# NOT caught, and stated in hooks-guardrails.md rather than implied: a program
# name assembled at run time (`$x`, `eval`), a GraphQL query read from a file,
# an installed gh EXTENSION (it can do anything), and anything not typed into
# this session's shell (curl, the web UI, another machine).
merge_scan() {
  awk -v ps="${1:-0}" 'BEGIN { RS = "\001"; MUT = "mergePullRequest|enablePullRequestAutoMerge|enqueuePullRequest" }
  # At the second invocation a refusal is certain, so the scan stops — but it
  # still reports how many simple commands it had seen, or a missing S would read
  # as zero and let one refusal stand in for another.
  function hit() { if (++found >= 2) { print "S\t" nseg + 0; exit } }
  function isgh(t,  s) { s = t; sub(/^.*[\/\\]/, "", s); s = tolower(s); return (s == "gh" || s == "gh.exe") }
  function opaque(t) { return (t ~ /[$`]/) }
  function out(kind, text) {
    gsub(/[\t\n]/, " ", text)
    if (CUR_Q) print "Q\t" text; else print kind "\t" text
    hit()
  }
  function cross(why) { if (!CUR_Q) { gsub(/[\t\n]/, " ", why); print "C\t" why } }
  # GH BUILT-INS ONLY (#371, after the sixth review). The gate used to RESOLVE an
  # unknown gh word through `gh alias list` and re-scan the expansion; two holes
  # survived that (an alias inside `bash -c "..."` was never looked up, and the
  # arguments of a `!` alias were spliced where gh passes them as $1…, so the gate read
  # a different PR than gh merged). It now REFUSES instead: gh run with any word
  # that is not one of its built-ins is refused, and so is gh named inside a
  # string an interpreter may execute. Nothing is resolved, so nothing is misread.
  # A program that only READS its arguments may carry gh as data (`grep -rn gh
  # src`) — unless the command also runs an interpreter (`echo gh pm 81 | bash`).
  function datap(t,  s) {
    s = t; sub(/^.*[\/\\]/, "", s); s = tolower(s); sub(/\.exe$/, "", s)
    return (s ~ /^(echo|printf|grep|egrep|fgrep|rg|ag|ack|git|ls|cat|head|tail|wc|sort|uniq|touch|mkdir|cd|test|\[|which|type|where|man|less|more|file|stat)$/)
  }
  # A program that EXECUTES a string, or reads code from its input. `.` and
  # `source` count only as the program word (`grep gh .` is not a script).
  function interp(t, m,  s) {
    s = t; sub(/^.*[\/\\]/, "", s); s = tolower(s); sub(/\.exe$/, "", s)
    if (m == 1 && (s == "." || s == "source")) return 1
    return (s ~ /^(bash|sh|zsh|dash|ksh|mksh|ash|yash|fish|csh|tcsh|busybox|pwsh|powershell|cmd|eval|trap|iex|invoke-expression|start-process|python[0-9.]*|py|perl|ruby|node|bun|deno|php|lua|tclsh|osascript|wsl|su|runuser|script|expect|watch|xargs|parallel)$/)
  }
  # gh as a TOKEN inside a longer string: not part of a longer name, and not a
  # directory (`gh/` is a path segment, not the program).
  function ghtok(t) { return (tolower(t) ~ /(^|[^a-z0-9_.-])gh(\.exe)?([^a-z0-9_.\/\\-]|$)/) }
  function builtin(t) {
    return (t ~ /^(agent-task|alias|api|attestation|auth|browse|cache|codespace|completion|config|copilot|extension|ext|gist|gpg-key|help|issue|label|org|pr|preview|project|release|repo|ruleset|run|search|secret|ssh-key|status|variable|workflow|version|accessibility|licenses)$/)
  }
  # The value-taking flags of merge. cobra lets the flags of a subcommand come BEFORE its
  # name (`gh pr --body x merge 5`, even `gh --subject x pr merge 5`), so a flag
  # run anywhere between gh and merge must skip their VALUES — round 3 read the
  # value as the subcommand and saw no merge at all.
  function valflag(t) { return (t ~ /^(-t|--subject|-b|--body|-F|--body-file|-A|--author-email|--match-head-commit)$/) }
  # index of the first non-flag word after p (0 if none), marking -R/--repo and
  # skipping flag values; a skipped value is never a program word (vskip).
  function flagrun(p,  k, t) {
    k = p + 1
    while (k <= nw) {
      t = w[k]
      if (t == "-R" || t == "--repo") { cross(t " " w[k+1]); vskip[k+1] = 1; k += 2; continue }
      if (valflag(t)) { vskip[k+1] = 1; k += 2; continue }
      if (t ~ /^-R./ || t ~ /^--repo=/) { cross(t); k++; continue }
      if (t ~ /^-/) { k++; continue }
      return k
    }
    return 0
  }
  # every word after gh except the `pr` and `merge` words themselves, so flags
  # written BEFORE the subcommand (`gh pr --admin merge 5`) reach the flag walk:
  # round 3 read only the words after `merge`, and condition 1 was skipped.
  function tailw(i, j, k,  m, r, n) { r = ""; n = 0; for (m = i + 1; m <= nw; m++) { if (m == j || m == k) continue; gsub(/[\t\n\034]/, " ", w[m]); r = r (n++ ? "\034" : "") w[m] } return r }
  function api(j, first,  m, t, ep, meth, fields, write, pr, repo, last, gq, gopq) {
    ep = ""; meth = ""; fields = 0; gq = 0; gopq = 0
    # On the LEXED words, not the raw text (a quote-split mutation name is one
    # word to the shell), in a pass of its own because the flag walk below skips
    # flag values — and `-f query=…` is where a mutation lives. A query the gate
    # cannot READ — expanded (`query="$Q"`), from a file (`query=@m.graphql`) or
    # from stdin (`--input`) — is refused rather than assumed to be a read.
    for (m = j + 1; m <= nw; m++) {
      if (w[m] ~ MUT) gq = 1
      t = w[m]; sub(/^(-[fF]|--field=|--raw-field=)/, "", t)   # -Fquery=@f, --field=query=…
      # An EMPTY value is a substitution that ended the word (`"query=$(cat m)"`).
      if (t ~ /^query=/ && (wx[m] || t ~ /^query=@/ || t == "query=")) gopq = 1
      if (w[m] == "--input" || w[m] ~ /^--input=/) gopq = 1
    }
    for (m = j + 1; m <= nw; m++) {
      t = w[m]
      if (t == "-X" || t == "--method") { meth = toupper(w[m+1]); m++; continue }
      if (t ~ /^--method=/) { meth = toupper(substr(t, 10)); continue }
      if (t ~ /^-X./)       { meth = toupper(substr(t, 3)); continue }
      if (t ~ /^(-f|-F|--field|--raw-field|--input)$/) { fields = 1; m++; continue }
      if (t ~ /^(--field|--raw-field|--input)=/ || t ~ /^-[fF]./) { fields = 1; continue }
      if (t == "--hostname") { cross(t " " w[m+1]); m++; continue }
      if (t ~ /^--hostname=/) { cross(t); continue }
      if (t ~ /^(-H|--header|-q|--jq|-t|--template|--cache|-p|--preview)$/) { m++; continue }
      if (t ~ /^-/) continue
      if (ep == "") ep = t
    }
    # An explicit method decides; otherwise gh sends POST when fields are given.
    if (meth != "") write = (meth != "GET" || opaque(meth)); else write = fields
    if (ep == "graphql" || ep ~ /(^|\/)graphql([?#].*)?$/ || gq) {
      if (gq) out("G", "graphql")
      else if (gopq) out("O", "a GraphQL query the gate cannot read (expanded, @file or --input)")
      else if (CUR_Q) { if (CURTEXT ~ MUT) out("Q", "a GraphQL merge mutation") }
      else sawgql = 1
      return
    }
    # The REST merge endpoint, with or without a query string or fragment.
    if (ep ~ /pulls\/[^\/?#]*\/merge\/?([?#].*)?$/) {
      pr = ep; sub(/\/merge\/?([?#].*)?$/, "", pr); sub(/^.*\/pulls\//, "", pr)
      if (pr !~ /^[0-9]+$/) pr = "?"
      repo = ""
      if (match(ep, /repos\/[^\/]+\/[^\/]+\/pulls\//)) repo = substr(ep, RSTART + 6, RLENGTH - 13)
      if (CUR_Q) { if (write) out("Q", "a REST merge") }
      else { printf "A\t%s\t%s\t%d\t%d\n", pr, repo, write, first; if (write) hit() }
      return
    }
    if (!write) return
    # A WRITE with no readable endpoint: a `$(…)` supplied it and ended the word
    # (`gh api -X PUT "$(printf … /pulls/81/merge)"`, round 4). Refused, not read
    # as "not a merge endpoint".
    if (ep == "") { out("O", "gh api write whose endpoint is supplied at run time"); return }
    if (ep ~ /(^|\/)repos\/[^\/]+\/[^\/]+\/merges\/?([?#].*)?$/) { out("B", ep); return }
    # A WRITE to an endpoint the gate cannot read: refused when it names a merge
    # or its last path segment is itself unexpanded (`"$EP"`).
    if (opaque(ep)) { last = ep; sub(/^.*\//, "", last); if (ep ~ /merge/ || opaque(last)) out("O", "gh api to " ep) }
  }
  function scan(  i, j, k, m, t, cmdw, prog) {
    # Once per simple command, not once per gh word: the per-word loop here was
    # quadratic in the number of gh words (round 3).
    prog = ""
    for (m = 1; m <= nw; m++) {
      if (w[m] ~ /^GH_(REPO|HOST)=/) cross(w[m])
      if (prog == "" && w[m] !~ /^[A-Za-z_][A-Za-z0-9_]*=/) prog = w[m]
      if (interp(w[m], (w[m] == prog))) sawinterp = 1
    }
    for (i = 1; i <= nw; i++) {
      # A program word that is a substitution — `$(echo gh) pr merge 5`, or `pr`
      # opening the segment right after one — cannot be read, and is refused when
      # what follows it is `pr … merge`.
      if (w[i] == "pr" && ((i > 1 && opaque(w[i-1])) || (i == 1 && afters))) {
        k = flagrun(i); if (k && w[k] == "merge") out("O", "a substituted program word followed by pr merge")
      }
      if (vskip[i] || !isgh(w[i])) continue
      j = flagrun(i)
      # A command word CUT OFF by a substitution (`gh \`printf pr\` merge 81`): the
      # segment ended at a backtick or `$(`, so whatever follows gh is decided at
      # run time. Refused (final codex pass) — a backtick leaves no opaque `$`.
      if (!j) { if (bt) out("O", "gh with its command word supplied by a substitution"); continue }
      cmdw = w[j]
      if (opaque(cmdw)) { out("O", "gh " cmdw); continue }
      if (cmdw == "pr") {
        k = flagrun(j)
        if (!k) { if (bt) out("O", "gh pr with its subcommand supplied by a substitution"); continue }
        t = w[k]
        if (t == "merge") {
          if (CUR_Q) out("Q", "gh pr merge"); else { print "P\t" (i == 1 ? 1 : 0) "\t" tailw(i, j, k); hit() }
        } else if (opaque(t) || t ~ /[*?[]/ || t ~ /^@/) {
          out("O", "gh pr " t)
        }
      } else if (cmdw == "api") {
        # gh api owns the rest of its simple command: a later gh word there is an
        # ARGUMENT, and re-walking the tail per gh word was quadratic.
        api(j, (i == 1 ? 1 : 0)); i = nw
      } else if (CUR_Q) {
        continue    # a quoted string that an interpreter runs is refused as I below
      } else if (!builtin(cmdw) || ((cmdw == "extension" || cmdw == "ext") && w[flagrun(j)] == "exec")) {
        # An alias, an extension, or `gh extension exec`: gh decides at run time
        # what it does, so the gate cannot validate it.
        if (datap(prog) && prog != w[i]) { if (!ndat) ndatw = cmdw; ndat++ }
        else { if (!nbad) nbadw = cmdw; nbad++ }
      }
    }
  }
  function addc(c) { if (length(word) < 16384) word = word c; else trunc = 1; inword = 1 }
  # The WHOLE word is what the shell passes on, quoted and unquoted parts joined.
  # Round 3 re-lexed each quoted FRAGMENT on its own, so `bash -c g"h pr merge 81"`
  # rescanned `h pr merge 81`. A word that had any quoting and names gh or merge
  # is re-lexed as code, up to three levels deep.
  function enq(t,  u) {
    u = tolower(t)
    if (u ~ /gh/ || u ~ /merge/) {
      if (CUR_D < 3) { qn++; qtext[qn] = t; qdepth[qn] = CUR_D + 1 }
      else trunc = 1                   # too deep to follow: reported, never dropped
    }
  }
  # A REDIRECTION is not a word: bash allows one anywhere in a simple command, so
  # `gh 2>/dev/null pr merge 81` runs a merge while round 3 read `2>/dev/null` as
  # the command word of gh. An unquoted word opening with [n]< [n]> or &> is dropped,
  # and when it is a bare operator (`>`, `2>`, `<<`) so is the target after it.
  function endword() {
    if (inword) {
      if (rnext) rnext = 0
      else if (!wq && word ~ /^[0-9]*(<|>|&>)/) { if (word ~ /^[0-9]*(<<-?|<<<|<>|<|>>|>|&>>|&>|>&|<&)$/) rnext = 1 }
      else { w[++nw] = word; wx[nw] = wexp }
      # gh inside a string, not as a plain program word: refused below when the
      # command runs an interpreter. A git inline SHELL alias (`-c alias.x=!…`)
      # is itself run by sh.
      if ((wq || CUR_Q || word ~ /[ \t\n;&|()<>]/) && ghtok(word)) qgh = 1
      if (word ~ /alias\.[^=]*=[ \t]*!/) sawinterp = 1
      if (wq) enq(word)
    }
    word = ""; inword = 0; wq = 0; wexp = 0
  }
  # bt: this segment is being ended by a backtick or `$(` (set just before the
  # call), so a command word missing from it is supplied by a substitution.
  function endseg(cl) { endword(); rnext = 0; if (nw) { if (!CUR_Q) nseg++; scan() } nw = 0; afters = cl; bt = 0; split("", vskip); split("", wx) }
  # ANSI-C quoting, decoded the way bash decodes it (final codex pass): a merge
  # whose program name is spelled in hex escapes is still a merge.
  function hexv(h,  v, i, d) { v = 0; for (i = 1; i <= length(h); i++) { d = index("0123456789abcdef", tolower(substr(h, i, 1))) - 1; if (d < 0) break; v = v * 16 + d } return v }
  function octv(o,  v, i) { v = 0; for (i = 1; i <= length(o); i++) v = v * 8 + (substr(o, i, 1) + 0); return v }
  function putc(v) { if (v > 0 && v < 128) addc(sprintf("%c", v)); else { trunc = 1; addc("?") } }
  function ansiesc(s, i,  n2, h, k) {
    n2 = substr(s, i + 1, 1)
    if (n2 == "x") { h = ""; for (k = i + 2; k <= i + 3 && substr(s, k, 1) ~ /[0-9A-Fa-f]/; k++) h = h substr(s, k, 1); putc(hexv(h)); return k - 1 }
    if (n2 == "u" || n2 == "U") { h = ""; for (k = i + 2; k <= i + (n2 == "u" ? 5 : 9) && substr(s, k, 1) ~ /[0-9A-Fa-f]/; k++) h = h substr(s, k, 1); putc(hexv(h)); return k - 1 }
    if (n2 ~ /[0-7]/) { h = ""; for (k = i + 1; k <= i + 3 && substr(s, k, 1) ~ /[0-7]/; k++) h = h substr(s, k, 1); putc(octv(h)); return k - 1 }
    if (n2 == "n") { addc("\n"); return i + 1 }
    if (n2 == "t") { addc("\t"); return i + 1 }
    if (n2 == "c") { trunc = 1; return i + 2 }
    if (n2 ~ /[abefrvE]/) return i + 1
    addc(n2); return i + 1               # backslash, quotes, ? and the rest: the character itself
  }
  function lex(s, depth, isq,   L, i, c, n2, mode) {
    CUR_Q = isq; CUR_D = depth; CURTEXT = s
    mode = 0; nw = 0; word = ""; inword = 0; wq = 0; wexp = 0; rnext = 0; afters = 0
    L = length(s)
    for (i = 1; i <= L; i++) {
      c = substr(s, i, 1)
      if (mode == 1) {                               # single quotes: literal
        if (c == "\047") { mode = 0; continue }
        addc(c); continue
      }
      if (mode == 3) {                               # bash ANSI-C quotes: escapes decoded
        if (c == "\047") { mode = 0; continue }
        if (c == "\\") { i = ansiesc(s, i); continue }
        addc(c); continue
      }
      if (mode == 2) {                               # double quotes
        if (c == "\"") { mode = 0; continue }
        if (ps && c == "`") {                        # PowerShell: backtick escapes, even in quotes
          n2 = substr(s, i + 1, 1); i++
          if (n2 != "\n" && n2 != "") addc(n2)
          continue
        }
        if (!ps && c == "\\") {                      # bash: \ escapes only $ ` " \ newline here
          n2 = substr(s, i + 1, 1)
          if (n2 == "\n") { i++; continue }
          if (n2 == "$" || n2 == "`" || n2 == "\"" || n2 == "\\") { addc(n2); i++; continue }
          addc(c); continue
        }
        if (c == "`" || (c == "$" && substr(s, i + 1, 1) == "(")) {
          mode = 0; bt = 1; endseg(0); if (c == "$") i++; continue
        }
        if (c == "$") wexp = 1
        addc(c); continue
      }
      if (c == " " || c == "\t" || c == "\r") { endword(); continue }
      # A `#` that STARTS a word opens a comment to the end of the line.
      if (c == "#" && !inword) { while (i < L && substr(s, i + 1, 1) != "\n") i++; continue }
      # bash: `\` escapes the next char; backslash-newline is a continuation.
      # PowerShell: a backslash is an ordinary character (a Windows path), and its
      # escape and continuation character is the backtick instead.
      if (c == "\\" && !ps) {
        n2 = substr(s, i + 1, 1)
        if (n2 == "\r" && substr(s, i + 2, 1) == "\n") { i += 2; continue }
        i++; if (n2 == "\n" || n2 == "") continue
        addc(n2); continue
      }
      if (c == "`" && ps) {
        n2 = substr(s, i + 1, 1)
        if (n2 == "\n") { i++; continue }
        if (n2 == "\r" && substr(s, i + 2, 1) == "\n") { i += 2; continue }
        if (n2 != "") { addc(n2); i++; continue }
      }
      # bash: a dollar before a single quote opens ANSI-C quoting, and before a
      # double quote locale quoting; the dollar is part of the quote, not an expansion.
      if (!ps && c == "$" && substr(s, i + 1, 1) == "\047") { i++; mode = 3; inword = 1; wq = 1; continue }
      if (!ps && c == "$" && substr(s, i + 1, 1) == "\"")   { i++; mode = 2; inword = 1; wq = 1; continue }
      if (c == "\047") { mode = 1; inword = 1; wq = 1; continue }
      if (c == "\"")   { mode = 2; inword = 1; wq = 1; continue }
      if (c == "`") { bt = 1; endseg(1); continue }
      if (c == ")") { endseg(1); continue }
      # `2>&1`, `&>f`, `>&2` are redirections, not command separators.
      if (c == "&" && (substr(s, i - 1, 1) == ">" || substr(s, i + 1, 1) == ">")) { addc(c); continue }
      if (c == ";" || c == "&" || c == "|" || c == "(" || c == "\n") { endseg(0); continue }
      if (c == "$") wexp = 1
      # A redirection GLUED to a word (`merge>/dev/null`, `gh>out`) still splits
      # it: the word ends here and the redirection token begins (round 4). An fd
      # number (`2>`) or an operator already being built (`>>`, `&>`) continues.
      if ((c == "<" || c == ">") && inword && !wq && word !~ /^[0-9]*[<>&]*$/) endword()
      addc(c)
    }
    endseg(0)
  }
  {
    lex($0, 0, 0)
    top = $0
    for (qi = 1; qi <= qn; qi++) lex(qtext[qi], qdepth[qi], 1)
    if (sawgql && top ~ MUT) { print "G"; hit() }
    if (nbad) print "N\t" nbadw
    else if (ndat && sawinterp) print "N\t" ndatw
    if (qgh && sawinterp) print "I"
    print "S\t" nseg + 0              # top-level simple commands, for the one-command rule
    if (trunc) print "T"
  }'
}
# Invocation lines only (a REST READ is not a merge; C, N, I are markers).
# FIELD HELPERS IN AWK, NOT cut/tr (round 3). The decision path used `cut` and
# `tr`, which nothing probes: a missing cut emptied the invocation KIND and
# skipped every refusal keyed on it, and a missing tr lost the cross-repo
# markers. awk is probed above, so every field split goes through it.
fld()  { printf '%s' "$1" | awk -F'\t' -v n="$2" 'NR == 1 { print $n; exit }'; }
fldr() { printf '%s' "$1" | awk -F'\t' -v n="$2" 'NR == 1 { r = ""; for (i = n; i <= NF; i++) r = r (i > n ? "\t" : "") $i; print r; exit }'; }
lc()   { printf '%s' "$1" | awk '{ printf "%s", tolower($0) }'; }
# Invocation lines only (a REST READ is not a merge; C, N, I, S, T are markers).
inv_of() { printf '%s\n' "$1" | awk -F'\t' '$1 ~ /^[PGOBQ]$/ { print; next } $1 == "A" && $4 == "1" { print }'; }
# READ THE COMMAND WITH THE SHELL THAT WILL RUN IT (#371 round 4). The payload
# names the tool: the PowerShell tool runs PowerShell (backtick escapes and
# continues, a backslash is a path character); every other executor runs bash.
# Round 2 scanned both readings and took the one that found more; round 3 made
# them agree or refused — which then refused every ordinary bash line
# continuation, because PowerShell reads that backslash literally. The tool is
# not a guess, so neither is the reading. `tool_name` is matched at a JSON KEY
# position: inside any string value its quotes are escaped, so it cannot be
# forged from the command or the description.
VIEW=0
printf '%s' "$RAW" | grep -Eq '(^|[{,])[[:space:]]*"tool_name"[[:space:]]*:[[:space:]]*"PowerShell"' && VIEW=1
MERGE_SCAN=$(printf '%s' "$CMD_SCAN" | merge_scan "$VIEW") || refuse_unscannable "merge scan"

# ── WHAT WAS FOUND ────────────────────────────────────────────────────────────
INVOCATIONS=$(printf '%s\n' "$MERGE_SCAN" | awk -F'\t' '
  $1 ~ /^[PGOBQ]$/           { print; next }
  $1 == "A" && $4 == "1"     { print }')
NSEG=$(printf '%s\n' "$MERGE_SCAN" | awk -F'\t' '$1 == "S" && $2 + 0 > m { m = $2 + 0 } END { print m + 0 }')
if printf '%s\n' "$MERGE_SCAN" | grep -q '^T'; then
  cat >&2 <<'EOF'
BLOCKED: part of this command names gh inside a word or quoted string longer than
16 KB, or nested more than three quoting levels deep, so the gate could not read
all of it. It refuses rather than scan a fragment. Simplify the command.
EOF
  trap - EXIT; exit 2
fi
# ── GH BUILT-INS ONLY ─────────────────────────────────────────────────────────
# Refused whether or not the command merges, because the gate cannot tell: an
# alias or extension is defined outside this command, and a string an
# interpreter runs is code the gate would have to execute to read.
_nw=$(printf '%s\n' "$MERGE_SCAN" | awk -F'\t' '$1 == "N" { print $2; exit }')
if printf '%s\n' "$MERGE_SCAN" | grep -q '^N'; then
  cat >&2 <<EOF
BLOCKED: this command runs gh with '$_nw', which is not a gh built-in command —
an alias or an extension. The gate does not resolve those (#371): an alias can
merge a different PR than the one it names, and an extension can do anything.
If this is a merge, run gh pr merge directly: gh pr merge <number> --squash
Otherwise spell out the built-in command the alias stands for.
In a merge-queue project (mode=queue) the merge is an enqueue: gh pr merge <number> --auto --match-head-commit <head sha>
EOF
  trap - EXIT; exit 2
fi
if printf '%s\n' "$MERGE_SCAN" | grep -q '^I'; then
  cat >&2 <<'EOF'
BLOCKED: this command names gh inside a string that an interpreter may execute
(bash -c / sh -c, eval, pwsh, python -c, a pipe into a shell, a git shell alias),
so the gate cannot read the gh command it runs.
If this is a merge, run gh pr merge directly, as its own command:
  gh pr merge <number> --squash
If the text is prose, keep it out of a command that runs an interpreter, or put
it in a file.
In a merge-queue project (mode=queue) the merge is an enqueue: gh pr merge <number> --auto --match-head-commit <head sha>
EOF
  trap - EXIT; exit 2
fi
# A MERGE SPLICED TOGETHER FROM EXPANSIONS IS REFUSED (1.21, LCX 2.0p): the
# lexer reads `g${x}h`, `p${x:-${y}}r` or `g$((0))h` as words that are not gh or
# pr, so the scan is run again on the collapsed text (spliced expansions removed,
# as bash removes an empty one). A merge found only there is refused, never
# resolved: what runs depends on values the gate cannot see.
# The glued-substitution refusal (\002, #809) runs on EVERY command, found merge
# or not: guarded by the no-invocation test, a harmless gh pr view in front of
# $(printf g)\h pr merge hid the glue from the only copy that refuses (codex
# cxr-be3f7790570a434e50b5). The rest of this block still needs no invocation.
_cs=$(printf '%s' "$CMD_SCAN" | LC_ALL=C awk -v PSV="$VIEW" "$_GLUE_AWK"'
    # collapse(): the text with every expansion SPLICED into a word removed, the
    # way an empty expansion disappears when bash runs it: ${...} innermost first
    # (nested ${x:-${y}} too), $((...)), $name, and a $(...) or backtick pair glued
    # to word characters on BOTH sides (g$(true)h). An unglued $(...) keeps its
    # text, so the commands inside it are still read. Bounded: past 4096 steps CLX
    # is set and the caller fails closed (LCX 2.0p, codex cxr-f4d7bca1 + probes).
    # A one-sided glue that could spell a merge sets CLX = 2 (#809, see _GLUE_AWK).
    function collapse(b,   n, p, GR) {
      if (gfail(b)) { CLX = 2; return b }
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
    END { c = collapse(b); if (CLX == 2) printf "\002"; else if (CLX) printf "\001"; else printf "%s", c }') || _cs=$'\001'
case $_cs in
  $'\002'*)
      cat >&2 <<'EOF'
BLOCKED: this command runs a program whose name the merge gate cannot read: a
command word built from a substitution, a variable, a glob or a backslash
($(printf g)h, `printf g`h, $X, /usr/bin/g[h]), in a command that could reach a
merge (#809). What runs is decided at run time, so the gate refuses it.
If this is a merge, run it with literal words: gh pr merge <number> --squash.
Otherwise name the program literally, or move the substitution into an
assignment (X=$(...)) and use $X only as an argument.
In a merge-queue project (mode=queue) the merge is an enqueue: gh pr merge <number> --auto --match-head-commit <head sha>
EOF
      trap - EXIT; exit 2 ;;
esac
if [ -z "$INVOCATIONS" ]; then
  case $_cs in
    $'\001'*) _cinv=collapse ;;
    *) _cinv=$(printf '%s' "$_cs" | merge_scan "$VIEW" | awk -F'\t' '$1 ~ /^[PGOBQ]$/ || ($1 == "A" && $4 == "1") { print; exit }') || _cinv=scan ;;
  esac
  if [ "$_cinv" = collapse ] || [ "$_cinv" = scan ]; then
    echo "BLOCKED: this command holds more spliced expansions (or deeper nesting) than the merge gate collapses (4096 steps), and it names a merge word, so the gate cannot tell whether a merge is spelled in it (#709). Split the command, or move its data into a file." >&2
    trap - EXIT; exit 2
  fi
  if [ -n "$_cinv" ]; then
    cat >&2 <<'EOF'
BLOCKED: this command spells a merge with expansions spliced into its words
(g${x}h, p${x:-${y}}r, g$((0))h, g$(true)h): bash removes an empty expansion and
runs gh pr merge, which the merge gate cannot validate from the text (#709). If
this is a merge, run it with literal words: gh pr merge <number> --squash
In a merge-queue project (mode=queue) the merge is an enqueue: gh pr merge <number> --auto --match-head-commit <head sha>
EOF
    trap - EXIT; exit 2
  fi
fi
[ -n "$INVOCATIONS" ] || allow     # no merge anywhere in this command: nothing this gate covers
# A merge the lexer only found by DECODING ANSI-C / locale quoting is refused like
# any other expansion syntax in a merge (final codex pass): what bash runs is
# not what anyone reading the command sees, and a merge never needs it.
if [ "$_esc" = 1 ]; then
  cat >&2 <<'EOF'
BLOCKED: this command reaches a gh merge through ANSI-C or locale quoting
($'...' / $"..."), which bash decodes AFTER the merge gate has read the command.
A merge never needs it: run gh pr merge <number> --squash with literal words.
In a merge-queue project (mode=queue) the merge is an enqueue: gh pr merge <number> --auto --match-head-commit <head sha>
EOF
  trap - EXIT; exit 2
fi
N_INV=$(printf '%s\n' "$INVOCATIONS" | grep -c .)

# ONE MERGE PER COMMAND. This gate validates one PR per call, and it used to
# resolve the FIRST of `merge 77 --admin && merge 88 --admin` — which left 88
# entirely ungated (#306 fixed the LAST-wins half and pinned first-wins as the
# answer). With every merge gated that is a one-token bypass of all of it.
if [ "$N_INV" -gt 1 ]; then
  cat >&2 <<EOF
BLOCKED: this command carries $N_INV merge invocations. The merge gate validates
ONE pull request per command — its CI, its posted review verdict, the close-out
ratchet — and a second merge in the same command would land with none of that
checked. Run each merge as its own command.
EOF
  trap - EXIT; exit 2
fi

INV_KIND=$(fld "$INVOCATIONS" 1)
INV_TEXT=$(fldr "$INVOCATIONS" 2 | awk '{ gsub(/[\034\t]/, " "); printf "%s", $0 }')
case $INV_KIND in
  O)
    cat >&2 <<EOF
BLOCKED: the merge target cannot be read from this command
  ($INV_TEXT)
Part of it is decided at run time — an unexpanded variable or substitution, a
glob, a splat, or an alias the shell evaluates — so this gate cannot tell
whether it merges, or which PR. Its whole job is to validate the SPECIFIC PR
being merged. Spell it literally:
  gh pr merge <number> --squash
In a merge-queue project (mode=queue) the merge is an enqueue: gh pr merge <number> --auto --match-head-commit <head sha>
EOF
    trap - EXIT; exit 2 ;;
  G)
    cat >&2 <<'EOF'
BLOCKED: a GraphQL merge mutation (mergePullRequest / enablePullRequestAutoMerge /
enqueuePullRequest) names its pull request by NODE ID, so this gate cannot tell
which PR it merges, and it validates the specific PR being merged. Merge through
the gated path:
  gh pr merge <number> --squash
In a merge-queue project (mode=queue) the merge is an enqueue: gh pr merge <number> --auto --match-head-commit <head sha>
EOF
    trap - EXIT; exit 2 ;;
  Q)
    cat >&2 <<EOF
BLOCKED: a merge ($INV_TEXT) appears inside a QUOTED string in this command.
A quoted string may be executed (bash -c, eval, ssh), so this gate cannot tell
code from prose there, and it cannot validate a merge it cannot read. If this is
a merge, run it directly: gh pr merge <number> --squash. If it is prose (a PR
body, an issue, a commit message), put the text in a heredoc or a file
(--body-file / -F), which the gate reads as data.
In a merge-queue project (mode=queue) the merge is an enqueue: gh pr merge <number> --auto --match-head-commit <head sha>
EOF
    trap - EXIT; exit 2 ;;
  B)
    cat >&2 <<EOF
BLOCKED: a write to the repository Merges API ($INV_TEXT) merges one branch into
another with no pull request at all, so there is no PR for this gate to validate
(CI, review verdict, close-out). Open a PR and merge it: gh pr merge <number> --squash
In a merge-queue project (mode=queue) the merge is an enqueue: gh pr merge <number> --auto --match-head-commit <head sha>
EOF
    trap - EXIT; exit 2 ;;
esac
CROSS_MARKS=$(printf '%s\n' "$MERGE_SCAN" | awk -F'\t' '$1 == "C" && n < 3 { printf "%s;", $2; n++ }')

PROJ="${CLAUDE_PROJECT_DIR:-.}"
TODAY=$(date +%F 2>/dev/null || echo '')
# A DATE THAT DID NOT RUN MUST NOT READ AS "every marker is current". The
# freshness checks below are `grep -q "$TODAY" <file>`, and an empty TODAY makes
# that `grep -q ""`, which succeeds on ANY non-empty file — so a year-old
# declared-mode marker or a stale ci-waiver would satisfy them. Verified: `grep
# -q "" <non-empty file>` exits 0. Refusing is safe here because this point is
# only reachable on a command the scanner above identified as a merge (#371:
# every merge, no longer only one that bypasses branch protection).
case $TODAY in
  [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;;
  *)
    cat >&2 <<'NO_DATE'
BLOCKED: this gate could not determine today's date, so it cannot check whether
the declared-mode marker or any CI waiver is CURRENT.
An empty date would make its freshness tests match every marker, including an
expired one — so it refuses instead. Repair `date` on PATH and retry.
NO_DATE
    trap - EXIT; exit 2 ;;
esac
# route-from-diff.sh (RA-01) lives NEXT TO this hook, not under CLAUDE_PROJECT_DIR
# (which in tests is a throwaway marker dir). Resolve it from THIS script's own
# location so the derive-and-compare step (§4) finds it in prod and in tests.
# HOOK_DIR is set ONCE, near the top, by parameter expansion. It used to be
# re-derived here as `$(cd "$(dirname …)" && pwd)`, which with `dirname` absent
# yields an empty substitution, and `cd "" && pwd` succeeds returning the SESSION
# CWD — so $ROUTER, which is EXECUTED below, would have been resolved against
# whatever directory the agent happened to be in. Of the places this form
# appeared it was the most dangerous, because the resolved path is run rather
# than read. Do not reintroduce a second assignment here.
ROUTER="$HOOK_DIR/route-from-diff.sh"

# Strictness rank for rigor levels — the derived requirement is a FLOOR: a
# review that CLAIMS a weaker rigor than the diff demands does not clear the gate.
# MUST MATCH route-from-diff.sh's rigor_rank EXACTLY — three copies of this
# vocabulary now exist (there, here, and build-rules-digest.sh's validator) and
# they are compared ACROSS the boundary: DERIVED comes from the router, CLAIMED
# from a posted verdict block, and §4b ranks both with THIS function. If the two
# rankings disagree the floor silently mis-compares.
#
# `none` ranks 1 and UNKNOWN stays 0 (#324). Collapsing them would let a corrupted
# or unrecognised rigor token compare EQUAL to a deliberate `none`, and `none` is
# the one level that EXEMPTS a PR from carrying a verdict at all — so the tie
# would turn a typo into an exemption.
rigor_rank() { case "$1" in full) echo 4;; standard) echo 3;; light) echo 2;; none) echo 1;; *) echo 0;; esac; }
# codex's model_reasoning_effort values, lowest to highest, as the API names them
# (an invalid value is answered with this list). Unknown or absent ranks 0, below
# every floor (#521). `none` is a real setting there, and it ranks 0 too.
effort_rank() { case "$1" in minimal) echo 1;; low) echo 2;; medium) echo 3;; high) echo 4;; xhigh) echo 5;; max) echo 6;; *) echo 0;; esac; }

# ---- A gh CALL THAT FAILED IS NOT AN EMPTY ANSWER (LCX 1.8a) -------------------
# This gate read its evidence as `X=$(gh … 2>/dev/null || echo "")`, and an empty
# X then meant "nothing found": no verdict comments, no checks, no head to compare
# against. So one 502, one rate limit or one dropped connection SKIPPED the check
# it fed. Harry's sweep found the shape in a fork's copy (LMZ #136), and canon had
# it in four places at once: the comments fetch (the whole of §4), the checks
# fetch, the workflow probe behind it, and both head-SHA reads (the stale-review
# guard). A comment whose body was the error sentinel itself did the same.
#
# THE #101 CONTRACT, MADE PRECISE. gh ABSENT still fails open, at the one guard
# before §3, because the merge it guards cannot run without gh either. gh PRESENT
# and erroring is not that case: there the merge CAN run while the condition goes
# blind. Unauthenticated is treated as erroring, not absent, on purpose: the hook
# and the shell that runs the merge need not share an environment (a GH_TOKEN
# exported by the shell profile reaches the merge and not this hook), so "gh is
# not logged in HERE" is not evidence that the merge cannot run.
#
# gh_call runs one gh command and keeps all three things it said, apart:
#   GH_OUT  stdout (trailing newlines stripped, as $(…) does)
#   GH_RC   the exit status; 99 when the capture itself came back unparseable
#   GH_ERR  stderr, which is how `gh pr checks` reports "no checks" (exit 1)
# No temp file: stderr travels through fd 3 into the outer capture, ahead of a
# \034-separated status and stdout. Anything that does not split into exactly
# that shape reads as a FAILED call, never as an answer.
GH_OUT=''; GH_RC=0; GH_ERR=''
gh_call() {
  local _all _rest
  _all=$( { _o=$(gh "$@" 2>&3); _r=$?; printf '\034%s\034%s' "$_r" "$_o"; } 3>&1 )
  case $_all in
    *$'\034'*$'\034'*) ;;
    *) GH_OUT=''; GH_ERR=$_all; GH_RC=99; return 99 ;;
  esac
  GH_ERR=${_all%%$'\034'*}
  _rest=${_all#*$'\034'}
  GH_RC=${_rest%%$'\034'*}
  GH_OUT=${_rest#*$'\034'}
  case $GH_RC in ''|*[!0-9]*) GH_RC=99 ;; esac
  return "$GH_RC"
}
# The first line of the last call's stderr, for a message. Computed here, not
# inside a heredoc, where $'…' quoting is not recognized.
gh_err_line() { printf '%s' "${GH_ERR%%$'\n'*}" | tr -d '\r' | cut -c1-200; }
# gh_fail <what was being read> — refuse on the gh_call that just failed.
gh_fail() {
  local _e
  _e=$(gh_err_line)
  cat >&2 <<EOF
BLOCKED: PR ${PR_ARG:-?}: this gate could not read $1 — gh failed (exit $GH_RC${_e:+: $_e}).
A lookup that FAILED is not an empty answer, so this gate decides nothing on it
(LCX 1.8a). An API error, a rate limit or a dropped connection used to read as
"no verdict", "no checks" or "no head to compare", and each of those skipped the
condition it fed. gh IS installed, so this is not the missing-toolchain case
that fails open (#101). Check 'gh auth status' and the network, then retry.
EOF
  trap - EXIT; exit 2
}

# need_fns <fn>... — refuse unless every named check function is DEFINED (1.17).
# This script does not run under errexit, so a call to a function that does not
# exist answers "command not found" (rc 127) and the gate carries on as if the
# check had passed. 1.17's first cut did exactly that: auth_critical_check sat
# below its call site and every AUTH-CRITICAL PR merged unreviewed. Every check
# the evidence path and the AUTH-CRITICAL review call goes through this first, so
# a missing, renamed or truncated check fails CLOSED (the conductor, 2026-10-23).
need_fns() {
  local _f
  for _f in "$@"; do
    declare -F "$_f" >/dev/null 2>&1 && continue
    cat >&2 <<EOF
BLOCKED: PR ${PR_ARG:-?}: the merge gate's check '$_f' is not defined, so the check
it performs cannot run, and a check that cannot run is never a pass (fail closed).
The gate is truncated or mis-vended: re-vend .claude/hooks/admin-merge-gate.sh.
EOF
    trap - EXIT; exit 2
  done
}

# THE PR'S CHANGED PATHS — BOTH SIDES OF EVERY RENAME (#479). The one file list
# every diff-derived decision in this gate reads: the inherited-bypass trip-wire
# (§1b), the rigor:none exemption and the rigor floor (§4b). It used to be
# `gh pr diff --name-only`, which names only a rename's NEW path, so moving
# supabase/migrations/x.sql to docs/x.sql read as a docs change: it slipped past
# the trip-wire and lowered the derived rigor to none. A rename is judged by
# where the file WAS as well as where it went, so both paths are listed.
#
# Prints one path per line and returns 0 ONLY when the list is provably whole:
#   - the REST files endpoint, paginated (a bare call stops at 100 files, #478);
#   - its row count must equal the PR's own changed_files — the endpoint stops
#     at 3000 files without saying so, and a short list must never read as all;
#   - a path holding a control character or a backslash is refused rather than
#     escaped: @tsv would rewrite it, and a rewritten path is a different path.
# Every other outcome — gh failing, a non-numeric PR, zero files, a count that
# does not match — returns 1 with nothing printed, and every caller treats that
# as "cannot decide", never as "no files" (#394: `|| echo ""` made the two one).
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

# THE VEND CLASS (1.28, #806 part 3; design approved by Charles 2026-12-10). A PR
# whose every changed file is canon's blob at a canon-main commit (scripts/vend.sh's
# PR) owes no review: the same bytes were reviewed in canon. lib-vend-class.sh
# decides it on BLOB IDS against the canon clone ($CODEX_LOCAL_CLONE), anchored at
# the head's .claude/vend-record.tsv; paths alone never qualify. Both views of the
# change must qualify: git's (merge base of the PR's base and its head, to the
# head) and GitHub's (pr_changed_paths, both sides of every rename). The base and
# head are fetched when this clone lacks them. Returns 0 only on an affirmative
# class; every failure to decide returns 1 with VEND_WHY, and the review stays owed.
vend_pr_class() {
  local files base mb lf rc
  VEND_WHY=''
  need_fns vend_class_trusted
  # Cheap first, and local only: a head this clone lacks, or one with no vend
  # record, is an ordinary PR, decided with no gh call and no fetch. vend.sh runs
  # this gate in the clone that built the head; anyone else fetches it first.
  [ -n "$(git -C "$PROJ" ls-tree --name-only "$HEAD_SHA" -- .claude/vend-record.tsv 2>/dev/null)" ] \
    || { VEND_WHY="the head has no .claude/vend-record.tsv (or is not in this clone: git fetch origin)"; return 1; }
  [ -n "${CODEX_LOCAL_CLONE:-}" ] || { VEND_WHY="CODEX_LOCAL_CLONE is not set, so no canon clone anchors the blobs"; return 1; }
  # §4a-ter already listed them (EX_FILES); list again only if it could not.
  files=${EX_FILES:-}
  [ -n "$files" ] || files=$(pr_changed_paths "$PR_ARG") || { VEND_WHY="the PR's changed files could not be listed"; return 1; }
  base=$(gh pr view "$PR_ARG" --json baseRefOid -q .baseRefOid 2>/dev/null | tr -d '\r\n') || base=''
  printf '%s' "$base" | grep -Eq '^([0-9a-f]{40}|[0-9a-f]{64})$' || { VEND_WHY="the PR's base commit could not be read"; return 1; }
  git -C "$PROJ" cat-file -e "$base^{commit}" 2>/dev/null || git -C "$PROJ" fetch --quiet origin "$base" 2>/dev/null
  mb=$(git -C "$PROJ" merge-base "$base" "$HEAD_SHA" 2>/dev/null) || { VEND_WHY="the PR's base and head are not both in this clone (git fetch origin)"; return 1; }
  lf=$(mktemp 2>/dev/null) || { VEND_WHY="mktemp failed"; return 1; }
  printf '%s\n' "$files" > "$lf"
  vend_class_trusted "$PROJ" "$mb" "$HEAD_SHA" "$CODEX_LOCAL_CLONE" "$lf"; rc=$?
  rm -f "$lf"
  return $rc
}

# NO-DELTA CARRY (LC-8) — shared by BOTH stale guards. Returns 0 when the PR's own
# contribution is byte-identical at $1 (the reviewed SHA) and $2 (the head): a pure
# branch update moved the head without changing anything the review examined. It can
# only ever RELAX re-attestation on a provable no-op. Every ref must resolve locally
# and both diffs must SUCCEED — an unreadable ref or a failing `git diff` blocks, and
# the diffs are compared DIRECTLY (hashing them added a `shasum` dependency whose
# absence made both digests empty and equal, i.e. a fail-open).
#
# TWO RULES, tried in order; $NO_DELTA_RULE names the one that carried, so the
# CARRIED line says which (auditable), and is empty whenever nothing carried.
#   byte-identical  the two diffs are the same bytes.
#   patch-id        (MERGE-GATE-REREVIEW-01) the diffs differ, but only in where
#                   the hunks sit. `update-branch` merges base in, and when base
#                   inserted lines ABOVE the PR's hunks in a shared file, every
#                   `@@ -a,b +c,d @@` header shifts while the PR's own lines don't
#                   change. The byte rule reads that as a change and the verdict
#                   goes stale. Downstream that cost one codex run and one CI run
#                   per update-branch. `git patch-id` hashes the diff WITHOUT line
#                   numbers but WITH every +/- line and every context line, so any
#                   change to reviewed content or its 3 lines of context still
#                   breaks the carry.
# Why `--verbatim` and not `--stable`: both ignore line numbers and file order.
# `--stable` ALSO ignores whitespace. MEASURED: re-indenting a reviewed `+` line
# leaves the `--stable` id unchanged, and in Python, YAML or a Makefile that is a
# behaviour change nobody reviewed. `--verbatim` hashes whitespace. It also needs a
# git new enough to hash binary blob ids and mode lines (the same release series).
# An older git rejects the flag, and that is a no-carry, not a guess.
# The patch-id rule also requires a PURE update, because patch-id ignores
# POSITION: a reviewed line moved to another spot with identical context
# (repeated boilerplate, twin YAML blocks) keeps the same id. So:
#   - every commit in reviewed..head that base lacks must be a merge;
#   - every such merge must have exactly 2 parents, its 2nd parent must be in
#     base, and `git merge-tree --write-tree` of its parents must reproduce its
#     tree EXACTLY. A merge is itself a commit that can hold any tree. Review of
#     8ec476d reproduced the hole: an evil merge moved `admin: true` from one
#     YAML block to its twin and the id still matched. Only a merge git would
#     have made unaided carries; a hand-resolved conflict does not, since a
#     conflict resolution is exactly what a reviewer should see.
#     merge-tree --write-tree needs git 2.38+; older git fails, so no carry.
#   - reviewed must be an ancestor of head. Defence in depth: the rev-list
#     check already rejects a rebased head, so no case isolates this one.
# A rebase-style update fails and falls back to the byte rule, which is where
# it stood before this rule existed. `--` ends each rev-list: without it git
# stats the range as a possible path, and on a long Windows path that fails
# ("Filename too long"), which silently disabled the rule (measured in review).
# HUNK-HEADER TEXT. patch-id strips the whole `@@ … @@ <function context>` line,
# so the text git prints after the second @@ (the enclosing block: `svc: alpha`,
# a function name) is invisible to it. codex review of #436 reproduced the cost:
# base renames the block OUTSIDE the context window, the byte rule blocks (the
# header text changed), and patch-id alone carried. So the sequence of header
# texts must also match. It is compared in pure bash: this gate does not depend
# on sed, and an absent filter must not leave two empty strings to compare equal.
# THE DIFF FORMAT IS PINNED, for both rules: -U3 --no-color --no-ext-diff
# --no-textconv --ignore-submodules=none --submodule=short. It used to come from
# the caller's git config. diff.context=0 removed the context lines this whole
# argument rests on, and diff.ignoreSubmodules=all (or `ignore = all` in
# .gitmodules) hid a submodule-pointer change, so even the BYTE rule, which
# predates this PR, carried a verdict across an unreviewed pointer move. Both
# found by codex review of #436. 1.19 (#664, codex r6 on #689) adds
# --no-renames: whether git pairs a delete with an add as a rename is a
# similarity guess and diff.renames is config, so each side shows every moved
# file as a delete plus a whole-file add.
# Residual, and the PRICE of the patch-id rule, stated so nobody reads more
# into it: a base change outside the context window that leaves the header text
# unchanged is invisible to both rules. It is NOT quite "as it always was". The
# byte rule used to block that case whenever base ALSO shifted line numbers in
# the same file, by coincidence: the shift changed the @@ numbers, not because
# it saw the change. The patch-id rule ignores line shifts on purpose, since
# that shift is the whole case it exists to carry, so that coincidental block
# is gone. Keeping it would mean requiring unchanged line numbers, which is the
# byte rule again. The base commits involved are reviewed code already on the
# base branch, and neither rule ever claimed to cover context outside the diff.
# (Codex review of #436, round 4, severity refuted to MEDIUM.)
# EMPTY NEVER CARRIES, under either rule. Two empty diffs are byte-equal, and two
# empty patch-ids compare equal. That is the shasum fail-open again, reached
# through a different door.
NO_DELTA_RULE=""; ND_BASE=""; ND_WHY=""
# THE RULES DID NOT MOVE (1.19, #664, codex r6 on #689; Charles 2026-11-11). No
# verdict carries when what the head picked up from the base (merge-base(base,
# reviewed) to merge-base(base, head)) changes a file the gate's trusted router
# reads: the router, either route table, either hands-on table. The review ran
# under one set of routing rules, and the merge would be judged under another,
# so a base change could redefine the class of what it judges. rules_unmoved is 0
# when no such file changed, or when the base did not move at all. Every failure
# to decide is a move.
# 1.24 (#800 PR A): the records-only extension (.claude/records-only.local.tsv)
# joins the list. It widens which files the clean-merge rule carries, so a base
# change to it between the review and the head is a rule move like the others.
# #863 (lib-verdict-carry.sh 1.3): so does the re-derivable list, for the same reason.
TRUSTED_RULE_PATHS=(.claude/hooks/route-from-diff.sh .claude/hooks/route-table.tsv
  .claude/route-table.local.tsv .claude/hooks/hands-on.tsv .claude/hands-on.local.tsv
  .claude/records-only.local.tsv .claude/derived-carry.local.tsv)
# The body lives in lib-verdict-carry.sh (vc_rules_unmoved, unchanged), shared with
# pr-create-gate.sh (#800 PR A, adopted from the liquid-referrals pilot). If that
# lib did not load, vc_rules_unmoved is undefined, the call is rc 127, and 127
# reads as "moved": no carry (fail closed). TRUSTED_RULE_PATHS above stays as the
# documented list; the lib's VC_RULE_PATHS must name the same six paths
# (verdict-carry.test.sh pins it).
rules_unmoved() { vc_rules_unmoved "$PROJ" "$1" "$2" "refs/remotes/origin/$3"; }
# The hunk-header comparison and the patch-id rule moved to lib-verdict-carry.sh
# (_vc_hunk_texts, vc_patch_id; unchanged) with the rest of the decision (1.24).
# pure_merge_update <reviewed> <head> <base-branch> — 0 when head is reviewed plus
# ONLY merges git would have made unaided: reviewed is an ancestor of head, every
# commit in reviewed..head that the base lacks is a 2-parent merge whose 2nd
# parent is in the base, and `git merge-tree` of its parents reproduces its tree.
# The patch-id rule below needs it (position-blind ids), and since 1.19 (#664)
# strict_carry needs it on EVERY rule: the byte rule alone also carries a
# rebased, amended or cherry-picked copy, and a copy is not the commit reviewed.
# Body in lib-verdict-carry.sh (vc_pure_merge_update, unchanged); a missing lib is
# rc 127, i.e. "not a pure update", i.e. no carry.
pure_merge_update() { vc_pure_merge_update "$PROJ" "$1" "$2" "refs/remotes/origin/$3"; }
# 1.24 (#800 PR A; conductor ruling 2026-12-11): THE DECISION IS
# lib-verdict-carry.sh vc_carry, the same code pr-create-gate.sh covers() runs, so
# the two gates can never disagree on whether a review covers a moved head. The
# rules and their order are unchanged (rules unmoved, byte-identical, pure merge +
# patch-id, clean-merge); this wrapper resolves the PR's base from gh and words
# the refusal as before. A missing lib is rc 127: no carry (fail closed), reported
# like a rule move, as rules_unmoved's own 127 always was.
no_delta_carry() {
  local reviewed="$1" head="$2" base rc
  NO_DELTA_RULE=""; ND_BASE=""; ND_WHY=""
  base=$(gh pr view "$PR_ARG" --json baseRefName -q .baseRefName 2>/dev/null) || return 1
  [ -n "$base" ] && [ -n "$reviewed" ] || return 1
  ND_BASE=$base
  vc_carry "$PROJ" "$reviewed" "$head" "refs/remotes/origin/$base"; rc=$?
  if [ "$rc" -eq 0 ]; then NO_DELTA_RULE=$VC_RULE; return 0; fi
  [ "$rc" -eq 127 ] && VC_WHY_KIND=rules
  case ${VC_WHY_KIND:-io} in
    rules) ND_WHY="what the head picked up from $base changes the gate's routing rules (route-from-diff.sh, a route table or a hands-on table), or that could not be checked; the review ran under the old rules (#664)" ;;
    diff)  ND_WHY="the PR's own diff changed: ${VC_WHY:-the clean-merge rule could not run (lib-verdict-carry.sh not loaded)}" ;;
  esac
  return 1
}

# ---- Resolve the PR this merge targets --------------------------------------
# gh accepts a POSITIONAL selector (number, branch, or URL) or none (current
# branch). Two adversarial-review rounds shaped this block: round 1 caught a
# draft that only read a number immediately after 'merge'; round 2 caught the
# "fixed" version grabbing digits out of quoted flag VALUES (--subject "Fix
# issue 42 flake" validated PR 42 and armed the ratchet for a PR that was
# never merged). So: strip quoted segments, then walk tokens skipping flags
# AND the values of value-taking flags — only a true positional counts.
# Unresolvable target = BLOCK (fail closed): this gate exists to validate the
# specific PR being merged; guessing defeats it.
# PORTABILITY (2026-08-03): the previous form used `\b` word-boundaries
# (`s/.*\bmerge\b +//`). `\b` is a GNU sed extension — BSD sed (macOS) does NOT
# honor it and silently leaves the string unchanged, so MERGE_TAIL stayed the
# WHOLE command, no positional ever resolved, and every `--admin` merge on a Mac
# died with "could not resolve which PR". The POSIX form below — anchor on
# start-or-space before `merge`, require a trailing space — behaves identically
# to the old `\b` form on GNU (greedy `.*` still strips to the LAST `merge`) and
# now also works on BSD. Do NOT use `[[:<:]]`/`[[:>:]]` (those are BSD-only).
# FIRST invocation, and STOP AT A SEPARATOR (#306). The greedy `.*` stripped to
# the LAST occurrence of the word, so anything later in the command line won the
# target — and that is not merely a false block, it is a FALSE ALLOW AGAINST THE
# WRONG PR. Measured on this repo before the fix:
#
#   merge 291 --admin --body "do not merge 99"   -> resolved 99
#
# The gate then validated PR 99's CI, verdict and ratchet while the shell merged
# 291. Every precondition this file exists to enforce was checked against a PR
# that was not being merged. A chained `merge 77 --admin && merge 88 --admin`
# resolved 88 for the same reason, so the first merge went entirely ungated.
#
# The scanner's tail is exactly the words after `merge` in the one segment that
# holds the invocation, already lexed — quotes removed, one token per shell word
# — and a SECOND invocation is refused above rather than left ungated (the old
# answer here was "resolve the first"). Tokens are \034-separated, so a quoted
# multi-word flag value stays ONE token and the skip-next walk below consumes it
# whole: the round-2 `--subject "Fix issue 42 flake"` case and the round-4
# quoted-positional case (`gh pr merge "55"`) both fall out of the lexer, where
# they used to need three sed passes that the #371 review showed a `;` inside the
# quotes could still defeat.
MERGE_TAIL=""; API_PR=""; API_REPO=""; TOKS=(); INV_FIRST=0
case $INV_KIND in
  P) INV_FIRST=$(fld "$INVOCATIONS" 2)
     _tail=$(fldr "$INVOCATIONS" 3)
     [ -n "$_tail" ] && IFS="$(printf '\034')" read -r -a TOKS <<<"$_tail"
     MERGE_TAIL=$(printf '%s' "$_tail" | awk '{ gsub(/\034/, " "); printf "%s", $0 }') ;;
  A) API_PR=$(fld "$INVOCATIONS" 2)
     API_REPO=$(fld "$INVOCATIONS" 3)
     INV_FIRST=$(fld "$INVOCATIONS" 5) ;;
esac

# ONE WALK over the invocation's words, the same walk that finds the target, so
# the flags this gate acts on are read exactly the way the positional is: values
# of value-taking flags skipped (pflag consumes the next word even when it starts
# with a dash, so `--body --admin` is a body, not the flag).
#   POS_TOK  the first true positional — the PR selector
#   ADMIN    `--admin`, or `--admin=<anything but a false value>`
#   NOOP     `--help`/`-h` (gh prints usage) or `--disable-auto` (gh turns
#            auto-merge OFF and returns before merging). A lexed token is a
#            whole shell word, so `--body "see -h"` is one token, never `-h`.
#   MATCH_HEAD  the value of `--match-head-commit` (LCX 1.8b), empty when absent;
#            MATCH_HEAD_N counts the times it was given
POS_TOK=""; ADMIN=0; NOOP=0; AUTO=0; CROSS_TAIL=""; MATCH_HEAD=""; MATCH_HEAD_N=0
SKIP_NEXT=0; MH_NEXT=0
for TOK in "${TOKS[@]+"${TOKS[@]}"}"; do
  if [ "$MH_NEXT" -eq 1 ]; then MH_NEXT=0; SKIP_NEXT=0; MATCH_HEAD=$TOK; continue; fi
  if [ "$SKIP_NEXT" -eq 1 ]; then SKIP_NEXT=0; continue; fi
  case "$TOK" in
    '') ;;
    --match-head-commit) MH_NEXT=1; MATCH_HEAD_N=$((MATCH_HEAD_N + 1)) ;;
    --match-head-commit=*) MATCH_HEAD=${TOK#--match-head-commit=}; MATCH_HEAD_N=$((MATCH_HEAD_N + 1)) ;;
    -t|--subject|-b|--body|-F|--body-file|-A|--author-email)
      SKIP_NEXT=1 ;;                      # value-taking flag: skip its value
    --admin) ADMIN=1 ;;
    --admin=false|--admin=False|--admin=FALSE|--admin=f|--admin=F|--admin=0) ;;
    --admin=*) ADMIN=1 ;;
    --auto) AUTO=1 ;;
    --auto=false|--auto=False|--auto=FALSE|--auto=f|--auto=F|--auto=0) ;;
    --auto=*) AUTO=1 ;;
    --help|-h|--disable-auto) NOOP=1 ;;
    # -R/--repo AFTER the subcommand reaches another repository exactly as before
    # it. Round 2 dropped the whole-command grep that caught this and the lexer
    # marked only the flags BEFORE `merge` — a regression the review caught.
    -R|--repo) CROSS_TAIL="$TOK"; SKIP_NEXT=1 ;;
    -R?*|--repo=*) CROSS_TAIL="$TOK" ;;
    --*=*|-*) ;;                          # inline-value or boolean flag
    *) [ -z "$POS_TOK" ] && POS_TOK="$TOK" ;;   # first true positional
  esac
done
# --auto IS REFUSED OUTRIGHT (Charles, #450 scope add). Auto-merge lands LATER,
# on GitHub, after pushes this gate never sees: the verdict and CI it checked
# belong to the head that existed when auto-merge was switched on. Until #454
# gives auto-merge its own policy, a merge runs directly, where it is gated.
# Checked before the no-op allow, so `--auto --disable-auto` cannot pass as one.
#
# 1.26 (#800 PR C): EXCEPT ENQUEUE IN mode=queue. Where `.claude/merge-mode.conf`
# on origin's DEFAULT branch says mode=queue, `gh pr merge <N> --auto` puts the PR
# in GitHub's merge queue, and every check below (verdict on the CURRENT head, CI,
# declaration, one PR per command, same repo) runs on it exactly as on a direct
# merge. What closes the #450 hole is the queue itself: it tests and merges the
# head that was enqueued, and a push removes the PR from the queue. Also refused
# here, in queue mode: a method flag (the ruleset's merge_queue rule chooses the
# method, METHOD_FROM_RULESET), --admin (never with a queue), and --disable-auto
# alongside --auto. Whether the queue is really live is checked once the PR's
# base is known (QUEUE_NOT_ENABLED, below): without it --auto would be plain
# auto-merge, the #450 risk itself. In mode=off or mode=slot --auto stays refused.
#
# THE QUEUE IS THE ONLY WAY IN (review High + Harry's acceptance criterion 5, "no
# out-of-turn merges"). In queue mode a direct merge, an --admin bypass and the
# REST merge endpoint are refused: each would land a PR ahead of the queue. The
# enqueue must name its head (--match-head-commit <sha>, checked below against the
# PR head), and the --post half confirms GitHub really queued it (NOT_ENQUEUED).
AUTO_QUEUE=0
GATE_FIX_BYPASS=0   # 1 only when a FROZEN queue took this enqueue as [fix] (#871)
# 1.33 (#890, P1; LiquidManzana codex cxr-c3899e1cb6809a86ea62): A LIB THAT DID NOT
# LOAD IS NOT mode=off. This block used to run only when lib-pr-slot.sh loaded, and
# had no other branch: with mode=queue on the default branch and the lib missing,
# unreadable or unparseable, a direct merge skipped "the queue is the only way in"
# without a word. Now, when the lib does not load (or loads but is too old to set
# PRSLOT_MERGE_MODE, i.e. it cannot read merge-mode.conf), the gate looks for a
# conf on the default branch itself, exactly as pr-create-gate.sh does: any conf
# there means the mode may be queue, so it is CONF_BAD and nothing merges. With no
# conf the project is mode=off, which is what the lib would also have said.
PRSLOT_LOADED=0
if { [ "$INV_KIND" = P ] || [ "$INV_KIND" = A ]; }; then
  unset PRSLOT_MERGE_MODE
  if [ -n "$HOOK_DIR" ] && [ -r "$HOOK_DIR/lib-pr-slot.sh" ] \
     && . "$HOOK_DIR/lib-pr-slot.sh" 2>/dev/null && declare -F prslot_conf >/dev/null 2>&1; then
    prslot_conf "$PROJ"
    [ -n "${PRSLOT_MERGE_MODE:-}" ] && PRSLOT_LOADED=1
  fi
  if [ "$PRSLOT_LOADED" = 0 ]; then
    PRSLOT_MERGE_MODE=off; PRSLOT_CONF_FILE=''; PRSLOT_CONF_ERR=''
    for _r in refs/remotes/origin/HEAD refs/remotes/origin/main refs/remotes/origin/master; do
      for _cf in .claude/merge-mode.conf .claude/pr-slot.conf; do
        # #908 (P1; Liquid Manzana fork patch F14): the `<oid>:<path>` read is excluded
        # from MSYS argument conversion, as every such read in this gate is (t_show,
        # LMZ OBS-105). Git Bash may rewrite a `a:b/c` argument as a Windows path list;
        # the read then fails, the conf reads as ABSENT, and this fallback would call
        # a queue project mode=off, the fail-open #890 exists to refuse.
        _s=$(git -C "$PROJ" rev-parse -q --verify "$_r^{commit}" 2>/dev/null) && MSYS2_ARG_CONV_EXCL="$_s:" git -C "$PROJ" cat-file -e "$_s:$_cf" 2>/dev/null \
          && { PRSLOT_MERGE_MODE=bad; PRSLOT_CONF_FILE=$_cf; PRSLOT_CONF_ERR="the project has $_cf but .claude/hooks/lib-pr-slot.sh did not load (missing, unreadable, unparseable, or older than 1.3), so the merge mode cannot be read (vend lib-pr-slot.sh)"; break 2; }
      done
    done
  fi
fi
if { [ "$INV_KIND" = P ] || [ "$INV_KIND" = A ]; }; then
  # 1.27 (#800 codex cxr-80f0242055606f4afb4a): A CONF THAT EXISTS BUT CANNOT BE
  # READ IS NOT mode=off. merge-mode.conf (or the legacy pr-slot.conf) on the
  # default branch is malformed, unreadable, or names another repo: the project
  # may be a queue project, so a direct merge could land ahead of its queue. The
  # PR-open gate refuses the same state; so does the merge. `--disable-auto` and
  # usage text still pass (they merge nothing).
  if [ "${PRSLOT_MERGE_MODE:-}" = bad ] && [ "$NOOP" = 0 ]; then
    printf 'BLOCKED [CONF_BAD]: %s on the default branch could not be read: %s.\nThe merge mode is unknown, so no merge is allowed. Fix the file on the default branch (bash scripts/pr-slot.sh doctor names the problem).\n' \
      "${PRSLOT_CONF_FILE:-.claude/merge-mode.conf}" "${PRSLOT_CONF_ERR:-unknown error}" >&2
    trap - EXIT; exit 2
  fi
  if [ "${PRSLOT_MERGE_MODE:-}" = queue ]; then
    _qbad=''
    if [ "$INV_KIND" = A ]; then
      _qbad="QUEUE_ONLY: the REST merge endpoint merges ahead of the merge queue"
    elif [ "$AUTO" = 1 ]; then
      # The same value-skipping walk as above, so `--body --squash` is a body.
      _qskip=0
      for TOK in "${TOKS[@]+"${TOKS[@]}"}"; do
        if [ "$_qskip" = 1 ]; then _qskip=0; continue; fi
        case $TOK in
          -t|--subject|-b|--body|-F|--body-file|-A|--author-email|--match-head-commit|-R|--repo) _qskip=1 ;;
          --squash|-s|--merge|-m|--rebase|-r|--squash=*|--merge=*|--rebase=*) _qbad="METHOD_FROM_RULESET: '$TOK' — the ruleset's merge_queue rule sets the merge method; enqueue with no method flag" ;;
        esac
      done
      [ "$MATCH_HEAD_N" -ge 1 ] || _qbad="--match-head-commit <head sha> is required with --auto, so GitHub queues exactly the head this gate checked"
      [ "$ADMIN" = 1 ] && _qbad="--admin cannot enqueue: a bypass merge skips the queue and every check it runs"
      [ "$NOOP" = 1 ] && _qbad="--auto with --disable-auto (or --help) is not an enqueue"
    elif [ "$NOOP" = 0 ]; then
      _qbad="QUEUE_ONLY: a direct merge$( [ "$ADMIN" = 1 ] && printf ' (--admin)') in queue mode lands ahead of the merge queue"
    fi
    if [ -n "$_qbad" ]; then
      printf 'BLOCKED [queue]: %s.\nEnqueue as: gh pr merge <number> --auto --match-head-commit <head sha>\n' "$_qbad" >&2
      trap - EXIT; exit 2
    fi
    [ "$AUTO" = 1 ] && AUTO_QUEUE=1
  fi
fi
# THE MERGE COMMAND TO SUGGEST, IN THIS PROJECT'S MODE (1.36, #957; Liquid Referrals
# at canon ffe5a1e5). An agent runs the hint it is shown. The hints below this
# point used to print `--squash` in every mode, and in mode=queue the gate itself
# refuses that command (QUEUE_ONLY, METHOD_FROM_RULESET): the hint cost a round.
# From here on the mode is known, so a hint is the command this gate accepts:
#   mode=queue   gh pr merge <N> --auto --match-head-commit <head>   (the enqueue;
#                always pinned, and never with a method flag)
#   otherwise    gh pr merge <N> --squash [--match-head-commit <head>]
# The refusals ABOVE this point are printed before the conf is read, so they name
# both forms in words. vend-class.test.sh G10 feeds the queue hint back to the gate.
#   merge_hint <PR number | '<number>'> [<head sha>]
merge_hint() {
  if [ "${PRSLOT_MERGE_MODE:-}" = queue ]; then
    printf 'gh pr merge %s --auto --match-head-commit %s' "$1" "${2:-<head sha>}"
  else
    printf 'gh pr merge %s --squash%s' "$1" "${2:+ --match-head-commit $2}"
  fi
}
if [ "$INV_KIND" = P ] && [ "$AUTO" = 1 ] && [ "$AUTO_QUEUE" = 0 ]; then
  cat >&2 <<'EOF'
BLOCKED: --auto is refused until #454 lands; merge directly.
Auto-merge completes later, on GitHub, after commits this gate never checks, so
the review verdict and CI it validated would not cover what lands. Wait for the
checks, then run: gh pr merge <number> --squash
EOF
  trap - EXIT; exit 2
fi
[ "$INV_KIND" = P ] && [ "$NOOP" = 1 ] && allow   # usage text, or auto-merge switched OFF: nothing merges
# A WORD BASH EXPANDS AT RUN TIME IS NOT A WORD THE GATE READ (round 4): `$X`,
# `${X:- --admin}` or a backtick in a merge token becomes flags or a target the
# walk above never saw — `--admin` skipping condition 1, `-R` skipping the
# cross-repo refusal. A merge's words are literal; anything else is refused.
for TOK in "${TOKS[@]+"${TOKS[@]}"}"; do
  case $TOK in *'$'*|*'`'*)
    cat >&2 <<EOF
BLOCKED: a word of this merge ('$TOK') is expanded by the shell at run time, so it
may become a flag or a target this gate never read (--admin, -R, a PR number).
Spell every word of the merge literally: $(merge_hint '<number>')
EOF
    exit 2 ;;
  esac
done

# ---- 1. Declared mode — on a BYPASSING merge only (#371) ---------------------
# WHICH MERGES OWE A DECLARATION. Conditions 2, 3 and the ratchet now bind every
# merge. Condition 1 deliberately does not, and the evidence is recorded because
# the other answer looks stricter and is wrong:
#
#   · The declaration authorizes SELF-merge. This gate cannot tell a self-merge
#     from the lead merging a PR they reviewed — both are `gh pr merge` — so
#     requiring it on every merge would refuse the lead in normal flow, which
#     canon says is the DEFAULT flow.
#   · Plain-squash forks whose children never declared (because the gate never
#     asked a plain merge) would all block on the next merge, for a marker that
#     changes nothing about the diff, the CI or the review.
#   · The marker proves little today: the desktop app copies `.claude/` into
#     every new worktree at creation, so a declared-mode file there can be a
#     copy of someone else's declaration. LCX 1.7h replaces it with
#     session-bound declaration records. Widening the one condition whose
#     evidence is weakest is the wrong way round.
#
# A plain merge on an UNPROTECTED base is NOT treated as a bypass. It bypasses
# nothing, because there is nothing to bypass — and after this change the gate
# enforces conditions 2 and 3 and the ratchet on it anyway, which is more than
# protection would. What it enforces is the EVIDENCE; who may press the button
# is condition 1's question, and a flag is the only honest signal this hook has.
#
# BYPASSING means: `--admin` on `gh pr merge`, or the REST merge endpoint called
# directly, which merges as the caller with no client-side mergeability check.
BYPASS=0
[ "$ADMIN" = 1 ] && BYPASS=1
[ "$INV_KIND" = A ] && BYPASS=1
# THE DECLARATION IS HARNESS-RECORDED, NEVER A FILE (LCX 1.7h, 2026-09-26). This
# read `.claude/declared-mode`: a file the AGENT wrote, and one the desktop app
# copies into every worktree it creates, so every chip a declared session spawned
# was born holding condition 1 with no human having declared anything in it. THAT
# FILE IS NO LONGER READ. The declaration is a record the UserPromptSubmit hook
# writes when the human types `@declare <mode>` — keyed by the harness's
# session_id and re-verified against that session's transcript — or, for a
# session a declared conductor spawned, the conductor's record, found through the
# desktop app's own `spawnedFrom` link (declaration.sh). Looked up only for a
# bypass, so a plain merge pays nothing for it.
DECL_RC=1; DECL_SOURCE=''; DECL_AUTH=''; DECL_WHY=''
# The --post half runs after the merge already happened: condition 1 was the
# PreToolUse half's question, and re-asking it here could only print a BLOCK for
# a merge that is already done.
if [ "$BYPASS" = 1 ] && [ "$MODE" = pre ]; then
  SESSION_ID=$(hook_json_top "$RAW" session_id 2>/dev/null) || SESSION_ID=''
  DECL_OUT=$(bash "$HOOK_DIR/declaration.sh" check --session "$SESSION_ID" --dir "$PROJ" 2>&1); DECL_RC=$?
  # rc 0 is not enough on its own (#471, LCX 1.7z): a truncated or stubbed
  # declaration.sh can exit 0 having printed nothing. The answer must SAY yes, on
  # a line of its own — a reason line that merely contains the words does not.
  if [ "$DECL_RC" -eq 0 ] && ! printf '%s\n' "$DECL_OUT" | grep -qx 'declared=yes'; then
    DECL_RC=3; DECL_OUT="reason=declaration.sh exited 0 without a 'declared=yes' line — treated as not declared
$DECL_OUT"
  fi
  DECL_SOURCE=$(printf '%s\n' "$DECL_OUT" | sed -n 's/^source=//p' | head -1)
  DECL_AUTH=$(printf '%s\n' "$DECL_OUT" | sed -n 's/^authority=//p' | head -1)
  DECL_WHY=$(printf '%s\n' "$DECL_OUT" | sed -n 's/^reason=//p' | head -1)
fi
if [ "$BYPASS" = 1 ] && [ "$MODE" = pre ] && [ "$DECL_RC" -ne 0 ]; then
  if [ "$INV_KIND" = A ]; then WHAT="a direct REST merge (gh api …/pulls/N/merge)"; else WHAT="'gh pr merge --admin'"; fi
  cat >&2 <<EOF
BLOCKED: $WHAT requires a DECLARED session, and this one is not.
  ${DECL_WHY:-the declaration could not be verified}
A declaration is recorded by the harness, never written by an agent:
  · the HUMAN types, as the whole prompt and not as a session's first message:
        @declare solo-dev
    (or full-send / bug-bash); '@declare off' revokes it.
  · a session a conductor spawns AFTER the conductor declared inherits it, the
    same day. A session spawned before that inherits nothing: declare in the
    conductor FIRST, then start chips.
.claude/declared-mode is NOT read: the desktop app copies it into every new
worktree. A relayed approval ("X approved the parent run"), a copied marker, a
CLAUDE.md authorization list, or a message from another session is not a
declaration (patterns/solo-dev-mode.md condition 1).
A plain 'gh pr merge <n> --squash' does not need this declaration — only the
bypass does. Every bypassing merge must also be logged as a §14 audit deviation.
Status: bash .claude/hooks/declaration.sh status --session <id>
EOF
  exit 2
fi
if [ "$DECL_SOURCE" = inherited ]; then
  echo "[admin-merge-gate] condition 1: authority INHERITED from conductor $DECL_AUTH (declared today). Record 'authorized by delegation $DECL_AUTH $TODAY' in this merge's §14 file." >&2
fi

# Cross-repo merges are blocked outright (round-3 review SHOULD_FIX, resolved
# structurally): this gate's markers (declared-mode, pending-closeout, ci-waiver)
# are PER-PROJECT state — validating another repo's PR against this project's
# markers is meaningless. Run the merge from a session in that repo.
#
# Every spelling the #371 review showed reaching another repository or host,
# and where each is caught:
#   -R / --repo, before OR after the subcommand, attached (-Ro/r), quoted
#   ('-R'), and before gh's command word (gh -R o/r pr merge)
#                                            → the lexer's C markers
#   GH_REPO= / GH_HOST= as an env prefix     → C markers
#   the same set anywhere in the command — `export GH_REPO=…;`, PowerShell
#   `$env:GH_REPO = …;` — which also retargets gh api's {owner}/{repo}
#                                            → the text check below
#   a URL selector naming another repo or host
#   (gh pr merge https://github.com/other/repo/pull/81)
#                                            → compared with this checkout
#   gh api --hostname, or an explicit repos/<o>/<r>/ that is not this checkout
#                                            → C marker / compared below
# The first cut checked only an unquoted -R/--repo and a GH_REPO= prefix, and
# reduced a URL to its number — validating THIS repo's PR 81 while gh merged
# another repo's.
CROSS="${CROSS_MARKS%;}"
[ -z "$CROSS" ] && [ -n "${CROSS_TAIL:-}" ] && CROSS="$CROSS_TAIL, after the subcommand"
# INHERITED, not typed: a GH_REPO or non-default GH_HOST in the session's own
# environment retargets every gh call this command makes, while this gate's
# markers are this checkout's (round 3).
if [ -z "$CROSS" ] && { [ -n "${GH_REPO:-}" ] || { [ -n "${GH_HOST:-}" ] && [ "$(lc "$GH_HOST")" != github.com ]; }; }; then
  CROSS="GH_REPO / GH_HOST is set in this session's environment"
fi
_nq=$(printf '%s\n' "$CMD_SCAN" | awk '{ gsub(/\047[^\047]*\047/, "_"); gsub(/"[^"]*"/, "_"); print }')
if [ -z "$CROSS" ] && printf '%s' "$_nq" | grep -Eq 'GH_(REPO|HOST)[[:space:]]*='; then
  CROSS="GH_REPO / GH_HOST is set in the command"
fi
if [ -z "$CROSS" ] && command -v gh >/dev/null 2>&1; then
  _want_host=$(lc "${GH_HOST:-github.com}")
  _other=""
  if [ "$INV_KIND" = P ]; then
    case $POS_TOK in
      */pull/*)
        _u=${POS_TOK#*://}; _host=${_u%%/*}; _path=${_u#*/}
        _own=${_path%%/*}; _p2=${_path#*/}; _rep=${_p2%%/*}
        _other="$_own/$_rep"
        [ "$(lc "$_host")" = "$_want_host" ] || CROSS="a PR URL on host $_host" ;;
    esac
  else
    case $API_REPO in ''|'{owner}/{repo}'|':owner/:repo') ;; *) _other=$API_REPO ;; esac
  fi
  if [ -z "$CROSS" ] && [ -n "$_other" ]; then
    # A failed lookup leaves _nwo empty, and empty is refused just below.
    _nwo=$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null) || _nwo=""
    if [ -z "$_nwo" ] || [ "$(lc "$_other")" != "$(lc "$_nwo")" ]; then
      CROSS="$_other (this checkout: ${_nwo:-unresolved})"
    fi
  fi
fi
if [ -n "$CROSS" ]; then
  cat >&2 <<EOF
BLOCKED: a cross-repo merge ($CROSS) is not allowed through this gate. Its
preconditions (close-out ratchet, ci-waiver, declared mode) are per-project
marker files that do not apply to another repository. Open a session in the
target repo and merge from there, through its own gate.
EOF
  exit 2
fi

# ---- ONE PLAIN COMMAND (#371 round 3) ------------------------------------------
# Everything above validates the PR as THIS checkout sees it. Anything around the
# merge in the same command can change which PR, or which repository, it actually
# lands in, and two review rounds found the ways, one per round:
#   cd ../other && gh pr merge 84            another repository's PR 84
#   echo 84 | xargs gh pr merge              a target the gate never saw
#   gh pr merge $(pick-a-pr)                 a target decided at run time
#   git remote set-url origin …; gh pr merge 84
# Resolving each is an unbounded chase through the shell. So a merge must run as
# ONE plain simple command with gh as its first word — no separators, pipes,
# substitutions, env prefixes or wrappers — and then the gate validates exactly
# what runs. A merge command never needs more; the fix for every refusal here is
# to run the merge on its own. Redirections (`2>&1`) and a heredoc fed to gh
# itself (`--body-file - <<EOF`) are part of a simple command and stay allowed.
if [ "$NSEG" -ne 1 ] || [ "${INV_FIRST:-0}" != 1 ]; then
  if [ "$NSEG" -ne 1 ]; then _why="it holds $NSEG simple commands (separators, pipes, a subshell or a substitution)"
  else _why="gh is not its first word (an env prefix or a wrapper such as timeout, xargs or env comes first)"; fi
  cat >&2 <<EOF
BLOCKED: a merge must run as ONE plain command with gh as its first word:
  $(merge_hint '<number>')$( [ "${PRSLOT_MERGE_MODE:-}" = queue ] || printf ' [--delete-branch]')
and this command is not one — $_why.
This gate validates the pull request as THIS checkout sees it; anything else in
the command (a cd, a pipe into xargs, a \$(…) target, a remote change) can change
which PR or which repository the merge actually lands in. Run the merge on its
own; do the rest in separate commands.
EOF
  exit 2
fi
# Round-4: the hook sees the command BEFORE the shell expands it, so the very
# form an agent naturally writes — `gh pr merge "$PR" --admin` — yields a
# selector the gate cannot resolve. Never guess (and never let it fall through
# to the current-branch PR): an opaque target means the gate is blind, so block.
case "$POS_TOK" in
  *'$'*|*'`'*|*'*'*|*'?'*)
    cat >&2 <<EOF
BLOCKED: the merge target is an unexpanded shell expression ('$POS_TOK'), so
this gate cannot tell which PR is being merged — and its whole job is to
validate the SPECIFIC PR (CI state, posted review verdict, close-out ratchet).
Re-run with a literal PR number: gh pr merge <number> ...
EOF
    exit 2 ;;
esac
PR_ARG=""
if [ "$INV_KIND" = A ]; then
  # The REST path names the PR itself; the scanner reports `?` when that segment
  # is not a literal number (`pulls/$N/merge`), which is refused just below.
  case $API_PR in *[!0-9]*|'') PR_ARG="" ;; *) PR_ARG="$API_PR" ;; esac
  MERGE_TAIL="(REST) repos/${API_REPO:-?}/pulls/$API_PR/merge"
elif printf '%s' "$POS_TOK" | grep -Eq '^[0-9]+$'; then
  PR_ARG="$POS_TOK"
elif printf '%s' "$POS_TOK" | grep -Eq 'pull/[0-9]+'; then
  PR_ARG=$(printf '%s' "$POS_TOK" | grep -Eo 'pull/[0-9]+' | grep -Eo '[0-9]+')
elif [ -n "$POS_TOK" ] && command -v gh >/dev/null 2>&1; then
  PR_ARG=$(gh pr view "$POS_TOK" --json number -q .number 2>/dev/null) || PR_ARG=""
elif [ -z "$POS_TOK" ] && command -v gh >/dev/null 2>&1; then
  PR_ARG=$(gh pr view --json number -q .number 2>/dev/null) || PR_ARG=""
fi
# A failed lookup is an UNRESOLVED target (refused just below), and so is an
# answer that is not a PR number at all.
case $PR_ARG in *[!0-9]*) PR_ARG="" ;; esac
if [ -z "$PR_ARG" ]; then
  cat >&2 <<EOF
BLOCKED: could not resolve which PR this merge targets (command form:
'$MERGE_TAIL'). This gate validates the SPECIFIC PR being merged — CI state,
posted review verdict, close-out ratchet — and guessing the target defeats it.
Re-run with an explicit PR number: gh pr merge <number> ...
EOF
  exit 2
fi

# ---- 1.26 (#800 PR C): an enqueue needs a LIVE merge queue ----------------------
# mode=queue in the conf is a claim; the ruleset is the fact. Without a
# merge_queue rule on the PR's base, `--auto` is plain auto-merge, which lands
# after pushes nothing checked (#450). Refuse rather than fall back: the fix is
# the ruleset (a human applies it) or mode=off. Only the PreToolUse half asks.
if [ "$MODE" = pre ] && [ "${AUTO_QUEUE:-0}" = 1 ] && [ "$INV_KIND" = P ]; then
  _qslug=$(prslot_slug "$(git -C "$PROJ" config --get remote.origin.url 2>/dev/null)")
  _qowner=$(printf '%s' "$_qslug" | cut -d' ' -f2); _qrepo=$(printf '%s' "$_qslug" | cut -d' ' -f3)
  gh_call pr view "$PR_ARG" --json baseRefName -q .baseRefName || gh_fail "PR $PR_ARG's base branch (to check its merge queue)"
  _qbase=$GH_OUT
  if [ -z "$_qowner" ] || [ -z "$_qrepo" ] || [ -z "$_qbase" ]; then
    echo "BLOCKED [QUEUE_NOT_ENABLED]: cannot name this checkout's repository or PR $PR_ARG's base, so the merge queue cannot be confirmed; --auto is refused." >&2
    trap - EXIT; exit 2
  fi
  # The rule must also SERIALISE: one PR built and merged at a time (the pilot's
  # mq_mode proves the same two parameters, [MQ-1] PR B #349). A wider group tests
  # PRs together, so a PR can land on a combination no single check saw. The merge
  # METHOD is the project's choice (canon's template says merge; liquid-referrals
  # runs squash) and is not checked here.
  # And the queue must have something to wait FOR: at least one required check,
  # every one PINNED to GitHub Actions (integration_id 15368; the pilot's codex
  # pass). A check matched by NAME alone is satisfied by any token that can post a
  # commit status under that name. The query is lib-pr-slot.sh's PRSLOT_MQ_JQ
  # (shared with `pr-slot.sh doctor`); queue mode itself comes from that lib, so
  # it is loaded here, and an empty query refuses rather than reads nothing.
  if [ -z "${PRSLOT_MQ_JQ:-}" ]; then
    echo "BLOCKED [QUEUE_NOT_ENABLED]: lib-pr-slot.sh has no PRSLOT_MQ_JQ (an older lib beside a newer gate), so the merge queue cannot be confirmed; vend lib-pr-slot.sh 1.3 with this gate." >&2
    trap - EXIT; exit 2
  fi
  gh_call api "repos/$_qowner/$_qrepo/rules/branches/$_qbase" --jq "$PRSLOT_MQ_JQ" \
    || gh_fail "the rules on $_qowner/$_qrepo:$_qbase (to confirm the merge queue)"
  case $GH_OUT in
    '1 1 pinned') ;;
    '1 1 nochecks')
      cat >&2 <<EOF
BLOCKED [QUEUE_NOT_ENABLED]: the merge queue on $_qowner/$_qrepo:$_qbase requires no
status check, so it would merge without running CI at all. A human adds the
project's required checks to the ruleset, each pinned to GitHub Actions
(integration_id 15368; templates/merge-queue/main-merge-queue.ruleset.json).
EOF
      trap - EXIT; exit 2 ;;
    '1 1 unpinned:'*)
      cat >&2 <<EOF
BLOCKED [QUEUE_NOT_ENABLED]: a required check on $_qowner/$_qrepo:$_qbase is matched
by NAME only, not pinned to GitHub Actions (integration_id 15368): ${GH_OUT#1 1 unpinned:}
Any token that can post a commit status under that name would satisfy it. A human
pins each required check to integration_id 15368 in the ruleset
(templates/merge-queue/main-merge-queue.ruleset.json).
EOF
      trap - EXIT; exit 2 ;;
    '1 1 noverdict')
      cat >&2 <<EOF
BLOCKED [QUEUE_NOT_ENABLED]: the merge queue on $_qowner/$_qrepo:$_qbase does not
require the \`Review verdict\` check (1.27). Without it, a PR enqueued from GitHub's
web page never meets this gate. A human lands templates/merge-queue/review-verdict.sh
and review-verdict.workflow.yml on the base branch, then adds \`Review verdict\`
(integration_id 15368) to the ruleset's required checks (patterns/conductor-mesh.md
§10 step 3b).
EOF
      trap - EXIT; exit 2 ;;
    none|'')
      cat >&2 <<EOF
BLOCKED [QUEUE_NOT_ENABLED]: .claude/merge-mode.conf says mode=queue, but
$_qowner/$_qrepo:$_qbase has no merge_queue rule. --auto there would be plain
auto-merge, which lands after pushes this gate never sees (#450).
Either a human applies the ruleset (templates/merge-queue/main-merge-queue.ruleset.json,
patterns/conductor-mesh.md §10), or commit mode=off and merge directly.
EOF
      trap - EXIT; exit 2 ;;
    *)
      cat >&2 <<EOF
BLOCKED [QUEUE_NOT_ENABLED]: the merge queue on $_qowner/$_qrepo:$_qbase does not
merge one PR at a time (max_entries_to_build and max_entries_to_merge, got: $GH_OUT;
both must be 1). A wider group tests PRs together, so one could land on a
combination no single check saw. A human sets both to 1
(templates/merge-queue/main-merge-queue.ruleset.json).
EOF
      trap - EXIT; exit 2 ;;
  esac
  # 1.34 (#871; Referrals, Harry, 2026-12-17): THE MQ-1 FREEZE IS ENFORCED HERE. After
  # a `RELEASE … uat=red` on the live-claim ledger (the conf's issue=), the queue
  # takes only a fix until a green release or an `OVERRIDE unfreeze`. Only
  # pr-slot.sh knew FROZEN, and only at claim time, so a PR could be enqueued onto a
  # red main. The freeze is lib-pr-slot.sh's own replay (prslot_fetch +
  # prslot_replay, never a second reading). The fix marker is ONE thing: the PR's
  # title starts with `[fix]`. Queue-mode PRs never CLAIM the slot, so a ledger
  # `CLAIM … fix` cannot name one. A ledger that cannot be fetched or replayed, or
  # a title that cannot be read, refuses. No issue= means no ledger, and with no
  # ledger there is no release to freeze on; the gate SAYS so, so a project that
  # believes it has a freeze can see that it has none. Pausing the queue itself
  # stays the human's (conductor-mesh §10 "A red deploy"): this stops what the
  # gate sees, not a web-page enqueue.
  # THE [fix] PASS IS A SELF-ASSERTION (the conductor's ruling on #871; DECISIONS
  # 2026-11-17 "The PR SLOT", #699, fix-only check 2: "a self-assertion that code
  # cannot verify; stated, humans check"). Code cannot tell a fix from any other PR, so the pass
  # is made auditable instead: the gate prints it, and post_enqueue_marker writes
  # it into the ENQUEUE-GATE comment (GATE_FIX_BYPASS). The match is exact: the
  # title's first five characters are `[fix]`, never a substring, never `[FIX]`.
  if [ -z "${PRSLOT_ISSUE:-}" ]; then
    echo "[admin-merge-gate] mode=queue: ${PRSLOT_CONF_FILE:-.claude/merge-mode.conf} names no issue=, so there is no live-claim ledger and NO FREEZE after a uat=red release is enforced at this enqueue (#871). A human pauses the queue on a red deploy." >&2
  else
    _fzwhy=''; _fz=''
    if ! declare -F prslot_fetch >/dev/null 2>&1 || ! declare -F prslot_replay >/dev/null 2>&1; then
      _fzwhy="lib-pr-slot.sh has no prslot_fetch/prslot_replay"
    elif [ -z "$(printf '%s' "$_qslug" | cut -d' ' -f1)" ]; then
      _fzwhy="this checkout's origin host cannot be read"
    elif ! _fzc=$(prslot_fetch "$(printf '%s' "$_qslug" | cut -d' ' -f1)" "$_qowner" "$_qrepo" "$PRSLOT_ISSUE" 30); then
      _fzwhy="its comments could not be fetched (gh failed, timed out or answered malformed)"
    else
      _fz=$(printf '%s\n' "$_fzc" | sed '/^$/d' | prslot_replay 2>/dev/null | jq -r 'if (.frozen | type) == "boolean" then (.frozen | tostring) else "unreadable" end' 2>/dev/null | tr -d '\r')
      case $_fz in true|false) ;; *) _fzwhy="its replay did not say whether it is frozen" ;; esac
    fi
    if [ -n "$_fzwhy" ]; then
      cat >&2 <<EOF
BLOCKED [FREEZE_UNREADABLE]: the live-claim ledger (issue #$PRSLOT_ISSUE in $PRSLOT_CONF_FILE)
cannot be read, so whether the queue is frozen after a uat=red release cannot be
ruled out: $_fzwhy. Nothing is enqueued on a freeze that cannot be checked (#871).
Check it: bash scripts/pr-slot.sh status. Then enqueue again.
EOF
      trap - EXIT; exit 2
    fi
    if [ "$_fz" = true ]; then
      gh_call pr view "$PR_ARG" --json title -q .title || gh_fail "PR $PR_ARG's title (to see whether it is a [fix] while the queue is frozen)"
      case $(printf '%s' "$GH_OUT" | tr -d '\r') in
        '[fix]'*) GATE_FIX_BYPASS=1
                  echo "[admin-merge-gate] FROZEN (uat=red on ledger #$PRSLOT_ISSUE): enqueue of PR $PR_ARG allowed as [fix] — a SELF-ASSERTION, humans check (#871; DECISIONS 2026-11-17 "The PR SLOT", #699). The gate cannot verify that this PR is the fix; the ENQUEUE-GATE comment records the pass." >&2 ;;
        *) cat >&2 <<EOF
BLOCKED [FROZEN]: the queue is frozen after a uat=red release on the live-claim ledger
(issue #$PRSLOT_ISSUE), so it takes only a fix (MQ-1, #871). PR $PR_ARG's title does
not start with [fix]. If this PR IS the revert or fix, retitle it '[fix] …' and
enqueue again. Otherwise wait for a uat=green release, or the human's
'OVERRIDE unfreeze <reason>' on the ledger.
EOF
           trap - EXIT; exit 2 ;;
      esac
    fi
  fi
  echo "[admin-merge-gate] mode=queue: $_qowner/$_qrepo:$_qbase has a live merge queue; enqueueing PR $PR_ARG is held to every check a direct merge is, on the head it has now. GitHub merges it once the queue's checks pass." >&2
  # #800 PR F: the base tip this run judges against, read ONCE (the pilot's codex
  # cxr-df132f62). post_enqueue_marker names it, and refuses if it moved meanwhile.
  GATE_MQ_BASE=$_qbase
  GATE_BASE_SHA=$(git -C "$PROJ" rev-parse -q --verify "refs/remotes/origin/$_qbase^{commit}" 2>/dev/null | tr -d '\r')
fi

# ---- Close-out ratchet: where it lives, and how a line is added ----------------
# Both halves need these, so they are defined before the halves part ways.
# The marker is REPO-LEVEL (liquid-acre-wallet CLAUDE.md, solo-dev 5(b)): one
# path under git-common-dir, shared by every worktree of this clone, defined ONCE
# in lib-hook-input.sh. If that cannot be resolved, both halves DEGRADE onto the
# legacy per-worktree path and SAY SO — never a silent skip. That is a degraded
# fallback, not fail-closed: with no git-common-dir there is no shared state this
# project belongs to, and the legacy path is exactly what main used to check.
resolve_pending() {
  PENDING_LEGACY=$(hook_closeout_legacy_marker "$PROJ")
  ALL_LEGACY=""
  PENDING_DIR=1
  if ! PENDING=$(hook_closeout_marker "$PROJ"); then
    PENDING="$PENDING_LEGACY"; PENDING_DIR=0
    cat >&2 <<EOF
NOTICE: admin-merge-gate could not resolve this repo's git-common-dir from
'$PROJ', so it cannot read the REPO-LEVEL close-out ratchet that every worktree
shares. Falling back to the per-worktree marker ($PENDING_LEGACY) for both the
check and the arm. Debt armed from another worktree is NOT visible to this check.
EOF
  else
    # A legacy marker an OLDER gate left in ANY worktree is still debt (PR #444
    # review): it was armed wherever that merge ran, not necessarily here.
    ALL_LEGACY=$(hook_closeout_legacy_markers_all "$PROJ")
  fi
  INTENT="${PENDING%/*}/arm-intent-$PR_ARG"
}
# ONE FILE PER PR (PR #444 final review, verified High). A shared marker needed
# a read-modify-write to clear one PR's line, and a concurrent arm of another
# PR in that window was lost. Now arming CREATES `PR-<n>` in the marker
# directory and clearing deletes only its own file, so no two writers ever
# touch the same bytes. An existing file for this PR is left as is (a retry).
# The legacy fallback, a single per-worktree file, keeps its one-line-per-PR
# append. Returns nonzero if the write failed.
arm_marker() {
  if [ "${PENDING_DIR:-0}" = 1 ]; then
    mkdir -p "$PENDING" 2>/dev/null
    [ -f "$PENDING/PR-$1" ] && return 0
    printf 'PR %s %s awaiting close-out\n' "$1" "$TODAY" > "$PENDING/PR-$1" 2>/dev/null
  else
    mkdir -p "${PENDING%/*}" 2>/dev/null
    if [ -f "$PENDING" ] && grep -Eq "^PR $1( |\$)" "$PENDING" 2>/dev/null; then return 0; fi
    printf 'PR %s %s awaiting close-out\n' "$1" "$TODAY" >> "$PENDING" 2>/dev/null
  fi
}

# ---- THE --post HALF: arm only a CONFIRMED merge (#476) -----------------------
# Reached only as a PostToolUse hook, i.e. after the command RAN. It arms when
# (a) the PreToolUse half cleared this PR and asked for an arm (its intent file —
# absent for a merge that owes no close-out, such as a rigor:none plain merge),
# and (b) gh says the PR is MERGED. A merge that failed, an `--auto` merge still
# queued, or a payload piped into the PreToolUse half by a test never reaches
# (a)+(b), so it plants no debt. If gh cannot answer, the debt is recorded
# anyway and the message says why: a lost close-out is the worse error.
# PostToolUse cannot un-run a command, so a failure here is reported (exit 2
# shows stderr to the agent), never a block.
if [ "$MODE" = post ]; then
  resolve_pending 2>/dev/null
  # 1.26 (#800 PR C, review High): AN ENQUEUE MUST BE AN ENQUEUE. When GitHub
  # cannot queue the PR at once (a required check not reported on the PR, an
  # unresolved review thread), `gh pr merge --auto` only ARMS auto-merge, which
  # lands later on whatever head is then current: the #450 hole. So after the
  # command, a queue-mode --auto must show a merge-queue entry. If it shows only
  # an auto-merge request, this half turns auto-merge OFF and says why. An entry
  # leaves the queue when the head changes, so a queued head is the gated head.
  # 1.27 (#800 codex cxr-80f0242055606f4afb4a, High): AN UNCONFIRMED ENQUEUE IS
  # UNDONE TOO. Only "queued", a closed state and "none" (nothing armed) are
  # known-safe. Any other answer -- gh failed, printed nothing, printed something
  # else, or is not on PATH -- may be an armed auto-merge, so it is turned off the
  # same way and reported. Turning it off on a PR that WAS queued only takes it
  # out of the queue: enqueue again. The safe error, not the silent one.
  # 1.30 (#855, Referrals #364): NEVER DECIDE ON ONE READ. Right after the enqueue,
  # GitHub can still report the PR as not queued (the entry lags the command), and
  # the gate turned auto-merge off on that first read; the queue merged the PR
  # anyway. So an answer that is not known-safe is read again, with backoff
  # (ADMIN_GATE_ENQUEUE_RETRY_SECS, default "1 2 4 8": up to 15 s), and only the
  # LAST answer decides. A safe answer on any read ends the wait. The knob can only
  # SHORTEN the wait (codex cxr-a2901affa48891b527fe): at most four re-reads and at
  # most 15 s in all, else it is malformed. An empty or malformed value means no
  # retry, which is the old single read, and that fails in the safe direction
  # (auto-merge off), never a longer hold of an unconfirmed auto-merge.
  # 1.34 (#859; Referrals #366, #367, #386, #391, #392): THE QUEUE STATE IS READ
  # THROUGH GRAPHQL. The read was `gh pr view --json state,mergeQueueEntry,...`, and
  # gh 2.103.3 rejects that field ("Unknown JSON field"). stderr was dropped, so EVERY
  # real enqueue read as "nothing": ENQUEUE_UNCONFIRMED, a VOID of a good marker, and
  # `--disable-auto` on a PR GitHub HAD queued (#386). Which JSON fields `gh pr view`
  # offers is gh's choice per version; the GraphQL schema is GitHub's. So the PR is
  # named by its URL (a field every gh has), read once, and its state comes from
  # `resource(url:)`. The shape check is strict, so an API change cannot read as
  # "none" (nothing armed, which turns nothing off): the three fields must be
  # present and isInMergeQueue a boolean, else the answer is "unreadable", which
  # is ENQUEUE_UNCONFIRMED and fails closed as before. A URL that cannot be read is
  # the same: an empty answer.
  if [ "${AUTO_QUEUE:-0}" = 1 ]; then
    _qurl=''
    enqueue_state() {
      _qs=''
      command -v gh >/dev/null 2>&1 || return 0
      if [ -z "$_qurl" ]; then
        _qurl=$(gh pr view "$PR_ARG" --json url -q .url 2>/dev/null | tr -d '\r\n')
        printf '%s' "$_qurl" | grep -Eqx 'https://[A-Za-z0-9.-]+/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+/pull/[0-9]+' || { _qurl=''; return 0; }
      fi
      _qs=$(gh api graphql --hostname "$(printf '%s' "$_qurl" | cut -d/ -f3)" -f query='query($u: URI!) { resource(url: $u) { ... on PullRequest { state isInMergeQueue mergeQueueEntry { state } autoMergeRequest { enabledAt } } } }' \
        -f u="$_qurl" \
        -q '.data.resource | if type != "object" or (has("state") and has("isInMergeQueue") and has("mergeQueueEntry") and has("autoMergeRequest") | not) or (.isInMergeQueue | type) != "boolean" then "unreadable" elif .state != "OPEN" then .state elif .isInMergeQueue or .mergeQueueEntry != null then "queued" elif .autoMergeRequest != null then "auto" else "none" end' 2>/dev/null | tr -d '\r')
    }
    enqueue_state
    _qwait="${ADMIN_GATE_ENQUEUE_RETRY_SECS-1 2 4 8}"
    case $_qwait in *[!0-9\ ]*) _qwait='' ;; esac
    _qn=0; _qsum=0
    for _qw in $_qwait; do
      case $_qw in ?????*) _qwait=''; break ;; esac   # 5+ digits: over the cap anyway
      _qn=$((_qn + 1)); _qsum=$((_qsum + 10#$_qw))
    done
    { [ "$_qn" -le 4 ] && [ "$_qsum" -le 15 ]; } || _qwait=''
    for _qw in $_qwait; do
      case $_qs in queued|MERGED|CLOSED) break ;; esac
      sleep "$_qw" 2>/dev/null
      enqueue_state
    done
    # 1.31 (#849): A FAILED ENQUEUE VOIDS ITS MARKER. The PreToolUse half posted the
    # ENQUEUE-GATE marker before the command ran; it attests "the gate allowed THIS
    # enqueue", and when the enqueue did not take there is nothing for it to attest.
    # Left standing, anyone with write access could enqueue the same head later from
    # GitHub's web page and pass `Review verdict` with no gate run. So every outcome
    # that is not queued / MERGED (CLOSED included) posts an ENQUEUE-GATE-VOID for the head,
    # and review-verdict.sh 1.2 lets the newest writer comment of either kind decide.
    # A VOID that cannot be posted is said loudly. (Not covered: a marker whose
    # command never ran at all -- a test payload, a denied command -- has no --post;
    # binding the marker to the enqueue event closes that, a follow-up of #849.)
    gate_void_marker() {
      local _vh _vb
      _vh=$(lc "$MATCH_HEAD")
      printf '%s' "$_vh" | grep -Eq '^[0-9a-f]{40}$' || _vh=0000000000000000000000000000000000000000
      _vb="<!-- ENQUEUE-GATE-VOID v1 pr=$PR_ARG head=$_vh -->"
      if command -v gh >/dev/null 2>&1 && gh pr comment "$PR_ARG" --body "$_vb" >/dev/null 2>&1; then
        echo "[admin-merge-gate] ENQUEUE-GATE-VOID posted on PR $PR_ARG: the gate's marker for ${_vh:0:12} no longer admits an enqueue; run the gate again to enqueue." >&2
        return 0
      fi
      echo "[admin-merge-gate] WARNING: the ENQUEUE-GATE-VOID could NOT be posted on PR $PR_ARG, so its marker for ${_vh:0:12} still admits an enqueue from GitHub's web page. Post it by hand: gh pr comment $PR_ARG --body '$_vb'" >&2
      return 1
    }
    case $_qs in
      queued) ;;
      # CLOSED is not an enqueue either (codex fix-only cxr-e351946d93eb6da7b295,
      # MEDIUM): a PR closed around the enqueue and REOPENED later still carried a
      # marker for the same head, which admitted a web-page enqueue with no gate run.
      # A VOID that cannot be posted is said loudly (exit 2), as for `none`
      # (codex fix-only cxr-e6451aea7b91816c0ac8, advisory MEDIUM).
      CLOSED) gate_void_marker || { trap - EXIT; exit 2; }
              echo "[admin-merge-gate] PR $PR_ARG is CLOSED: its ENQUEUE-GATE marker is voided; if it is reopened, run the gate again to enqueue." >&2 ;;
      MERGED)
        # 1.31 (#849 item 1): WHICH HEAD MERGED. A PR whose auto-merge landed while the
        # enqueue state was re-read reads MERGED, and MERGED used to be accepted as-is.
        # The enqueue named its head (--match-head-commit, required in queue mode), so
        # the merged head must be that one. A mismatch, or a head gh cannot name, is
        # reported loudly. The close-out ratchet is armed FIRST: a merged PR owes its
        # close-out whichever head landed.
        _qh=$(gh pr view "$PR_ARG" --json headRefOid -q .headRefOid 2>/dev/null | tr -d '\r\n')
        _qh=$(lc "$_qh"); _qm=$(lc "$MATCH_HEAD")
        if ! printf '%s' "$_qh" | grep -Eq '^([0-9a-f]{40}|[0-9a-f]{64})$' || [ "$_qh" != "$_qm" ]; then
          _qa='no close-out was owed'
          if [ -f "$INTENT" ]; then
            if arm_marker "$PR_ARG"; then rm -f "$INTENT" 2>/dev/null; _qa="close-out ratchet armed at $PENDING"
            else _qa="the close-out ratchet could NOT be armed: bash .claude/hooks/closeout-marker.sh arm $PR_ARG"; fi
          fi
          cat >&2 <<EOF
MERGED HEAD MISMATCH [#849]: PR $PR_ARG merged, but its head as GitHub reports it
('${_qh:-unreadable}') is not the head this enqueue named ('${_qm:-none}').
The commits after the gated head were merged without a gate run, and maybe
without review. Review them now (/codex-review on the merged range), and say so
on the PR. ($_qa.)
EOF
          trap - EXIT; exit 2
        fi ;;
      none)
        echo "[admin-merge-gate] NOTICE: PR $PR_ARG is not in the merge queue and has no auto-merge armed: the enqueue did not take. Check: gh api graphql -f query='{ resource(url: \"$_qurl\") { ... on PullRequest { state isInMergeQueue autoMergeRequest { enabledAt } } } }'" >&2
        gate_void_marker || { trap - EXIT; exit 2; } ;;
      *)
        gate_void_marker
        _qcode=ENQUEUE_UNCONFIRMED
        _qwhy="could not confirm PR $PR_ARG is in the merge queue (gh answered '${_qs:-nothing}', read again over ${_qwait:-no} second(s) of backoff), so an armed auto-merge cannot be ruled out; it would land a later head no review covers (#450)."
        [ "$_qs" = auto ] && { _qcode=NOT_ENQUEUED; _qwhy="PR $PR_ARG was not put in the merge queue; GitHub only armed
auto-merge, which would land a later head no review covers (#450)."; }
        _da=127
        command -v gh >/dev/null 2>&1 && { gh pr merge "$PR_ARG" --disable-auto >/dev/null 2>&1; _da=$?; }
        cat >&2 <<EOF
BLOCKED [$_qcode]: $_qwhy
Auto-merge was turned OFF$( [ "$_da" -ne 0 ] && printf ' -- FAILED (exit %s): turn it off by hand: gh pr merge %s --disable-auto' "$_da" "$PR_ARG").
Usually a required check has not reported on the PR, or a review thread is
unresolved. Fix that, then enqueue again: gh pr merge $PR_ARG --auto --match-head-commit <head sha>
EOF
        trap - EXIT; exit 2 ;;
    esac
  fi
  [ -f "$INTENT" ] || allow
  STATE=''
  command -v gh >/dev/null 2>&1 && STATE=$(gh pr view "$PR_ARG" --json state -q .state 2>/dev/null)
  case $STATE in
    MERGED|'')
      if arm_marker "$PR_ARG"; then
        rm -f "$INTENT" 2>/dev/null
        if [ -z "$STATE" ]; then
          echo "[admin-merge-gate] could not confirm PR $PR_ARG merged (gh did not answer); close-out ratchet ARMED anyway at $PENDING — if the merge did not happen, clear it: bash .claude/hooks/closeout-marker.sh clear $PR_ARG" >&2
        else
          echo "[admin-merge-gate] PR $PR_ARG merged — close-out ratchet armed at $PENDING. Run close-out in mode \"post\" and post its 'CLOSE-OUT COMPLETE — #$PR_ARG <merge SHA>' comment; the gate clears the marker itself once that comment is on the PR (#780) — no clear command." >&2
        fi
        allow
      fi
      cat >&2 <<EOF
PR $PR_ARG MERGED, but the close-out ratchet could NOT be armed at $PENDING.
The debt is not recorded, so nothing will refuse this PR's archive before its
close-out (#800). Fix the path, then record it: bash .claude/hooks/closeout-marker.sh arm $PR_ARG
EOF
      trap - EXIT; exit 2 ;;
    CLOSED)
      rm -f "$INTENT" 2>/dev/null
      echo "[admin-merge-gate] PR $PR_ARG is CLOSED, not merged — close-out ratchet NOT armed." >&2
      allow ;;
    *)
      # OPEN is NOT "the merge failed" (PR #444 review, round 5, verified High).
      # A merge queue, a queued --auto merge, or GitHub's API lag all report OPEN
      # for a merge that WILL land, and no hook fires when it does. So the intent
      # is KEPT, and sweep_intents() — run by every later gate check — arms the
      # debt once gh reports the PR MERGED (or drops it once CLOSED).
      echo "[admin-merge-gate] PR $PR_ARG is still ${STATE:-OPEN} (a merge queue, --auto, API lag, or a merge that failed) — close-out ratchet NOT armed yet. Its intent is kept: the next merge through this gate arms the debt once gh reports PR $PR_ARG MERGED." >&2
      allow ;;
  esac
fi

# ---- LEFTOVER INTENTS: debt that landed after its own --post ran ---------------
# An intent whose PR later MERGED is close-out debt the --post half could not
# see: a queued or --auto merge, API lag, or a command that exited nonzero AFTER
# the merge landed (so PostToolUse reported a failure). Every gate check
# resolves them before reading the marker, so that debt still binds. The
# current PR's own intent is skipped: that is this attempt. An intent is only
# ever written for a PR that was NOT already merged (see the PreToolUse arm), so
# a test payload naming an old merged PR cannot plant debt through this sweep.
sweep_intents() {
  local f n st
  command -v gh >/dev/null 2>&1 || return 0
  for f in "${PENDING%/*}"/arm-intent-*; do
    [ -f "$f" ] || continue
    n=${f##*/arm-intent-}
    case $n in ''|*[!0-9]*) continue ;; esac
    [ "$n" = "$PR_ARG" ] && continue
    # A FAILED state lookup is not "still open" (LCX 1.8a). `|| continue` skipped
    # the intent, so a PR that HAD merged left its debt unrecorded and the ratchet
    # check below let this merge through on one gh error.
    if ! gh_call pr view "$n" --json state -q .state; then
      cat >&2 <<SWEEP_GH
BLOCKED: PR #$n has an unconfirmed merge intent ($f), and gh could not say
whether it merged (exit $GH_RC: $(gh_err_line)).
If it merged it owes a close-out, and that debt must be recorded before another
merge. Check 'gh auth status' and the network, then retry. (If PR #$n no longer
exists, remove that intent file by hand.)
SWEEP_GH
      trap - EXIT; exit 2
    fi
    st=$GH_OUT
    case $st in
      MERGED)
        # FAIL CLOSED (PR #444 final review, verified High). PR $n's debt is
        # KNOWN; if it cannot be written, the ratchet check below reads a marker
        # without it and would let this merge through. Refuse instead, exactly as
        # the arm does when it cannot write.
        if ! arm_marker "$n"; then
          cat >&2 <<SWEEP_FAIL
BLOCKED: PR #$n merged after its merge command returned, so it owes a close-out,
but that debt could not be recorded at $PENDING.
Letting this merge through would skip a known, unrecorded close-out. Fix the
path (permissions / read-only mount), then retry.
SWEEP_FAIL
          trap - EXIT; exit 2
        fi
        rm -f "$f" 2>/dev/null
        echo "[admin-merge-gate] PR $n merged after its merge command returned — close-out ratchet armed for it now." >&2 ;;
      CLOSED) rm -f "$f" 2>/dev/null ;;
    esac
  done
}

# ---- 1b. Inherited authority never reaches a trip-wire (DOCTRINE §6) ---------
# A child running on its conductor's declaration may merge ordinary work, never a
# diff the canon routes to a stop-and-ask: auth/RLS/JWT, secrets and .env, and
# migrations. Those come back to the human as "needs you: trip-wire", whatever
# was declared. The session's OWN declaration is unaffected — condition 4 covers
# it — because that is the human deciding in the session doing the work.
#
# Each file is judged on its OWN route. route-from-diff reports only the union's
# strictest route, so a migration beside a payment file comes back MONEY and a
# union check would miss it. The route table's two trip-wire rows pre-select the
# candidates (a superset: the table without the router's docs precedence), and
# the router then decides each candidate alone, so the table stays the single
# source of truth. Every failure to decide is a trip-wire: FAIL CLOSED.
# WHAT INHERITANCE GRANTS is the bypass (condition 1) and nothing more — every
# merge is already held to conditions 2, 3 and the ratchet (#371) — so this runs
# on an inherited BYPASS. A plain merge by a child used no delegated authority.
# Pinning the merge to the checked head is the follow-up issue (#442's split).
# tw_scan — sets TW_HIT to every changed file of PR $PR_ARG that is a trip-wire
# (empty = none). Shared by the inherited bypass below and by the ludicrous
# path in §4 (#495), so both judge a diff by the same rules.
tw_scan() {
  TW_TABLE="$HOOK_DIR/route-table.tsv"
  # Both sides of every rename (#479): pr_changed_paths, never `gh pr diff
  # --name-only`, which named only the new path — a migration renamed to docs/
  # cleared this check. A failure leaves TW_FILES empty, and empty is a hit below.
  TW_FILES=$(pr_changed_paths "$PR_ARG") || TW_FILES=""
  TW_HIT=""
  TW_RX=''
  TW_ROWS=''
  if [ -r "$TW_TABLE" ]; then
    TW_RX=$(awk -F'\t' '!/^#/ && ($2 == "AUTH/SECURITY" || $2 == "SCHEMA/MIGRATION") && $1 != "" { print $1 }' "$TW_TABLE")
    # BOTH trip-wire routes must be present (#479). One relabelled row family
    # would leave a non-empty rule set that silently stopped seeing migrations.
    TW_ROWS=$(awk -F'\t' '!/^#/ && $1 != "" && ($2 == "AUTH/SECURITY" || $2 == "SCHEMA/MIGRATION") { s[$2] = 1 } END { print (("AUTH/SECURITY" in s) && ("SCHEMA/MIGRATION" in s)) ? "both" : "" }' "$TW_TABLE")
  fi
  if [ -z "$TW_FILES" ] || [ ! -r "$ROUTER" ] || [ -z "$TW_RX" ] || [ "$TW_ROWS" != both ]; then
    # An EMPTY rule set is a failure to decide, not an absence of trip-wires: a
    # relabelled, truncated or unreadable table must never read as "all clear".
    TW_HIT="$TW_HIT
  (the changed files could not be read and routed, so none can be cleared)"
  else
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      # THE GATE NEVER JUDGES A CHANGE TO ITSELF. The trip-wire's own inputs —
      # this gate, the declaration hook, the library, the router and its tables,
      # the hands-on tables, the codex-review executor whose verdict the evidence
      # path reads (1.17), and the hook registration — are read from the working
      # tree, so a PR that
      # relabels the AUTH rows would otherwise be judged by the rules it rewrites.
      # EVERY file the gate sources or runs is here (Vend 8.0 hotfix, audited
      # by its `.`/`bash` calls): lib-vend-class.sh and lib-pr-slot.sh were
      # missing, and so were the scripts behind them, per-pr-reviewer.sh and
      # the two resolvers it runs, the close-out marker, the queue's merge-mode
      # and deviation records, and the queue's own Review verdict check.
      case $f in
        .claude/hooks/admin-merge-gate.sh|.claude/hooks/declaration.sh|.claude/hooks/lib-hook-input.sh|\
        .claude/hooks/route-from-diff.sh|.claude/hooks/route-table.tsv|.claude/settings.json|.claude/settings.local.json|\
        .claude/hooks/settings-fragment.json|.claude/hooks/hands-on.tsv|.claude/hands-on.local.tsv|\
        .claude/route-table.local.tsv|.claude/workflows/codex-review.js|\
        .claude/hooks/lib-verdict-carry.sh|.claude/records-only.local.tsv|\
        .claude/hooks/lib-vend-class.sh|.claude/hooks/lib-pr-slot.sh|.claude/hooks/closeout-marker.sh|\
        .claude/hooks/per-pr-reviewer.sh|.claude/hooks/integration-mode.sh|.claude/hooks/launch-state.sh|\
        scripts/pr-slot.sh|scripts/pre-archive-check.sh|.claude/merge-mode.conf|.claude/vend-deviations.tsv|\
        .github/scripts/review-verdict.sh|.github/workflows/review-verdict.yml)
          TW_HIT="$TW_HIT
  $f  (the enforcement machinery this gate itself runs on)"; continue ;;
      esac
      cand=0
      while IFS= read -r rx; do
        [ -n "$rx" ] || continue
        # grep's rc 2 (a pattern it cannot compile, or any other error) is
        # UNDECIDED, not "no match", and undecided is a trip-wire (#479).
        printf '%s' "$f" | LC_ALL=C grep -qiE -- "$rx" 2>/dev/null; g_rc=$?
        case $g_rc in 0) cand=1; break ;; 1) ;; *) cand=2; break ;; esac
      done <<EOF
$TW_RX
EOF
      if [ "$cand" = 2 ]; then
        TW_HIT="$TW_HIT
  $f  (a trip-wire rule could not be evaluated against it)"; continue
      fi
      [ "$cand" = 1 ] || continue
      f_json=$(printf '%s\n' "$f" | bash "$ROUTER" --stdin 2>/dev/null) || { TW_HIT="$TW_HIT
  $f  (router could not resolve it)"; continue; }
      case $f_json in
        *'"route":"AUTH/SECURITY"'*|*'"route":"SCHEMA/MIGRATION"'*|*'"unresolved":true'*)
          TW_HIT="$TW_HIT
  $f  ($(printf '%s' "$f_json" | sed -nE 's/.*"route":"([^"]*)".*/\1/p'))" ;;
        *'"route":"'?*'"'*) ;;   # a route was named, and it is not a trip-wire
        *)  # exit 0 but no route named — empty or malformed: a failure to decide
          TW_HIT="$TW_HIT
  $f  (the router answered without naming a route)" ;;
      esac
    done <<EOF
$TW_FILES
EOF
  fi
}
# ---- THE TRUSTED RULES: the PR's BASE commit, pinned once per run (#639) ------
# Everything this gate decides about a PR from a RULE FILE the PR could edit —
# the UI rows (ui_scan), the AUTH-CRITICAL class, the hands-on table — is read
# from the PR's BASE commit, never the working tree. 1.16 read the local
# origin/main and fell back to the WORKING TREE when that ref was missing or
# partial: the exact hole it had closed, reopened (#639 (b), LAMP #163 codex),
# and a stale local origin/main judged the PR by old rules (#639 (a)). Now:
#   - the base is the PR's baseRefOid, read from GitHub; a commit this clone
#     lacks is fetched (`git fetch origin <oid>`), and one that still cannot be
#     read leaves the rules UNREAD;
#   - ONE read per run (#639 (c)): router, route table, the fork's local route
#     table and both hands-on tables all come from that one commit, held in
#     variables, so no two decisions in a run can see different rules;
#   - UNREAD is never "use the PR's": route_trusted answers "unresolved" (the
#     strictest route), ho_scan treats every file as hands-on, and the
#     AUTH-CRITICAL check owes the security review. No working-tree fallback.
# A PR whose base LACKS the router or the route table (the PR introducing them)
# is unresolved too: that PR is a HARNESS change, and the human merges it.
# Every `<oid>:<path>` argument goes through MSYS2_ARG_CONV_EXCL (LMZ OBS-105).
TRUSTED_DONE=0; TRUSTED_OK=0; TRUSTED_SHA=''; TRUSTED_WHY=''; TRUSTED_RUN_DIR=''
T_ROUTER=''; T_TABLE=''; T_LOCAL=''; T_HO=''; T_HO_LOCAL=''; T_HO_STATE=absent
# t_show <path> <var> -> 0 and the blob in <var>, or 1. A listed blob that
# cannot be read is a failure, never an absence (codex review r2 of #632).
t_show() {
  local _v
  _v=$(MSYS2_ARG_CONV_EXCL="$TRUSTED_SHA:" git -C "$PROJ" show "$TRUSTED_SHA:$1" 2>/dev/null) || return 1
  printf -v "$2" '%s' "$_v"
}
trusted_prepare() {
  [ "$TRUSTED_DONE" = 1 ] && return 0
  TRUSTED_DONE=1
  local oid lt
  case $PR_ARG in ''|*[!0-9]*) TRUSTED_WHY="no PR number to read a base from"; return 0 ;; esac
  if ! gh_call pr view "$PR_ARG" --json baseRefOid -q .baseRefOid; then
    TRUSTED_WHY="the PR's base commit could not be read (gh pr view --json baseRefOid, exit $GH_RC)"; return 0
  fi
  oid=$(lc "$(printf '%s' "$GH_OUT" | tr -d '\r\n')")
  if ! printf '%s' "$oid" | grep -Eq '^([0-9a-f]{40}|[0-9a-f]{64})$'; then
    TRUSTED_WHY="gh answered '$(printf '%s' "$oid" | cut -c1-80)' for the PR's base, which is not a whole commit id"; return 0
  fi
  if ! git -C "$PROJ" cat-file -e "$oid^{commit}" 2>/dev/null; then
    git -C "$PROJ" fetch -q --no-tags origin "$oid" >/dev/null 2>&1
    git -C "$PROJ" cat-file -e "$oid^{commit}" 2>/dev/null \
      || { TRUSTED_WHY="the PR's base commit $oid is not in this clone and could not be fetched"; return 0; }
  fi
  TRUSTED_SHA=$oid
  lt=$(git -C "$PROJ" ls-tree --full-tree --name-only "$oid" -- .claude/hooks/route-from-diff.sh .claude/hooks/route-table.tsv \
        .claude/route-table.local.tsv .claude/hooks/hands-on.tsv .claude/hands-on.local.tsv 2>/dev/null) \
    || { TRUSTED_WHY="the tree of base commit $oid could not be listed"; return 0; }
  lt=$'\n'"$lt"$'\n'
  case $lt in *$'\n.claude/hooks/route-from-diff.sh\n'*) ;; *) TRUSTED_WHY="base commit $oid has no .claude/hooks/route-from-diff.sh"; return 0 ;; esac
  case $lt in *$'\n.claude/hooks/route-table.tsv\n'*) ;; *) TRUSTED_WHY="base commit $oid has no .claude/hooks/route-table.tsv"; return 0 ;; esac
  t_show .claude/hooks/route-from-diff.sh T_ROUTER && [ -n "$T_ROUTER" ] || { TRUSTED_WHY="the router at base $oid could not be read"; return 0; }
  t_show .claude/hooks/route-table.tsv T_TABLE && [ -n "$T_TABLE" ] || { TRUSTED_WHY="the route table at base $oid could not be read"; return 0; }
  case $lt in *$'\n.claude/route-table.local.tsv\n'*)
    t_show .claude/route-table.local.tsv T_LOCAL || { TRUSTED_WHY="the local route table base $oid lists could not be read"; return 0; } ;;
  esac
  # The hands-on tables do not decide routing, so their absence does not unseat
  # the router: it makes every file hands-on (ho_scan), and only that.
  case $lt in *$'\n.claude/hooks/hands-on.tsv\n'*)
    if t_show .claude/hooks/hands-on.tsv T_HO; then T_HO_STATE=main; else T_HO_STATE=unreadable; fi ;;
  esac
  case $lt in *$'\n.claude/hands-on.local.tsv\n'*)
    t_show .claude/hands-on.local.tsv T_HO_LOCAL || T_HO_STATE=unreadable ;;
  esac
  TRUSTED_OK=1
}
# trusted_materialize -> prints a fresh temp dir holding the base's router and
# tables, or fails. The router runs THERE with both tables named explicitly
# (#582), so nothing in the working tree is read.
trusted_materialize() {
  local d
  [ "$TRUSTED_OK" = 1 ] || return 1
  d=$(mktemp -d 2>/dev/null) && mkdir -p "$d/hooks" || return 1
  { printf '%s\n' "$T_ROUTER" > "$d/hooks/router.sh" \
    && printf '%s\n' "$T_TABLE" > "$d/table.tsv" \
    && if [ -n "$T_LOCAL" ]; then printf '%s\n' "$T_LOCAL" > "$d/local.tsv"; else : > "$d/local.tsv"; fi; } \
    || { rm -rf "$d"; return 1; }
  printf '%s' "$d"
}
# trusted_open / trusted_close — one materialized dir for a whole scan (#639 (d)).
# The EXIT trap removes one a refusal leaves behind.
trusted_open() { [ -z "$TRUSTED_RUN_DIR" ] && TRUSTED_RUN_DIR=$(trusted_materialize) || :; }
trusted_close() { [ -z "$TRUSTED_RUN_DIR" ] || rm -rf "$TRUSTED_RUN_DIR"; TRUSTED_RUN_DIR=''; }
# route_trusted — stdin: changed paths -> the BASE router's JSON. ROUTE_DIFF_FILE,
# when the caller exports it, reaches the router (the AUTH-CRITICAL content rule).
route_trusted() {
  local d out rc own=0
  local unres='{"route":"UNRESOLVED (the trusted routing rules at the PR base could not be read)","requires":{"rigor":"full","codex":true},"auth_critical":true,"auth_critical_files":[],"unresolved":true}'
  if [ "$TRUSTED_OK" != 1 ]; then cat >/dev/null; printf '%s' "$unres"; return 0; fi
  d=$TRUSTED_RUN_DIR
  if [ -z "$d" ]; then
    d=$(trusted_materialize) || { cat >/dev/null; printf '%s' "$unres"; return 0; }
    own=1
  fi
  out=$(ROUTE_TABLE="$d/table.tsv" ROUTE_TABLE_LOCAL="$d/local.tsv" bash "$d/hooks/router.sh" --stdin 2>/dev/null); rc=$?
  [ "$own" = 1 ] && rm -rf "$d"
  printf '%s' "$out"; return $rc
}

# ---- HANDS-ON: the classes inherited authority never merges (#638 §1 (d)(e)) ---
# The design is LCX 1.9w's (#635): canon's hands-on.tsv plus a fork's
# .claude/hands-on.local.tsv, read from the TRUSTED base, never the working tree,
# with a self-referential HARNESS row so the PR it judges cannot weaken it.
# Every failure to decide is HANDS-ON: an absent or unreadable table, a malformed
# row, an unknown class, a canon table missing any class, a rule grep cannot
# compile, a file list that could not be read.
HO_CLASSES='MIGRATION SECRETS OAUTH-SCOPE PII-TO-BROWSER PROD-DATA-FIX BRANCH-PROTECTION HARNESS'
HO_RULES=''; HO_HAVE=' '
# ho_rows <table-text> — appends its rows to HO_RULES and their classes to HO_HAVE.
ho_rows() {
  local row rx cls rest
  HO_HAVE=' '
  while IFS= read -r row; do
    row=${row%$'\r'}
    case $row in ''|'#'*) continue ;; esac
    IFS=$'\t' read -r rx cls rest <<EOF
$row
EOF
    [ -n "$rx" ] && [ -z "$rest" ] || return 1
    case " $HO_CLASSES " in *" $cls "*) ;; *) return 1 ;; esac
    printf 'x' | LC_ALL=C grep -qiE -- "$rx" 2>/dev/null; [ $? -le 1 ] || return 1
    HO_HAVE="$HO_HAVE$cls "
    HO_RULES="$HO_RULES$rx"$'\t'"$cls"$'\n'
  done <<EOF
$1
EOF
  return 0
}
# ho_rules — HO_RULES from the trusted base's two tables, or return 1 with HO_WHY.
ho_rules() {
  local c
  HO_RULES=''; HO_WHY=''
  trusted_prepare
  [ "$TRUSTED_OK" = 1 ] || { HO_WHY="the rules at the PR base could not be read: $TRUSTED_WHY"; return 1; }
  case $T_HO_STATE in
    main) ;;
    absent) HO_WHY="the PR base ($TRUSTED_SHA) has no .claude/hooks/hands-on.tsv"; return 1 ;;
    *) HO_WHY="a hands-on table at the PR base ($TRUSTED_SHA) could not be read"; return 1 ;;
  esac
  ho_rows "$T_HO" || { HO_WHY="the canon hands-on table at the PR base has a malformed row"; return 1; }
  for c in $HO_CLASSES; do
    case $HO_HAVE in *" $c "*) ;; *) HO_WHY="the canon hands-on table at the PR base has no $c row"; return 1 ;; esac
  done
  ho_rows "$T_HO_LOCAL" || { HO_WHY="the fork's hands-on.local.tsv at the PR base has a malformed row"; return 1; }
  return 0
}
# HO_BENIGN — words that merely CONTAIN a hands-on keyword (codex r5 on #660).
# The keyword rows are substrings, which fails closed (clientsecret.ts and
# KYCFORM.tsx are hands-on), and ho_scan replaces each of these exact words with
# '_' before matching, so AdobeCard.tsx and secretary-notes.md are not. WHOLE
# words, anchored on a separator or a lower-to-upper seam (codex r7 on #660: the
# unanchored list turned clientsecretary.ts into client_.ts), never a prefix:
# secretar[a-z]* would eat secretarysecret.ts. A collision missing here costs a
# human yes, never a pass. NO GROUPS in the list: the strip below counts its
# capture groups, and a group here shifted them (codex r7 on #660 caught
# secretary-notes.md becoming _ynotes.md).
HO_BENIGN='adobe|secretary|secretaries|secretarial|secretariat|dobby'
HO_TAB=$(printf '\t')
# ho_scan — HO_HIT: every changed file in a hands-on class, and HO_CLS: the
# classes, space-separated (both empty = none). Reads TW_FILES (tw_scan).
ho_scan() {
  local f rx cls g fb
  HO_HIT=''; HO_CLS=''
  if [ -z "$TW_FILES" ]; then
    HO_HIT="
  (the changed files could not be read, so none can be shown not to be hands-on)"; HO_CLS='UNDECIDED'; return 0
  fi
  if ! ho_rules; then
    HO_HIT="
  (every file: $HO_WHY, so none can be cleared)"; HO_CLS='UNDECIDED'; return 0
  fi
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    # A TAB marks each lower-to-upper seam (AdobeCard -> Adobe<TAB>Card; a TAB is
    # never in a changed-path row), the path is lowercased, each benign word that
    # is a WHOLE word between separators or seams becomes '_' (a separator, so
    # the letters either side never join into a keyword), and the TABs go. The
    # keyword rows then see every original letter: a '-' at the seams would have
    # split backFill/ away from the backfills? row. See HO_BENIGN.
    fb=$(printf '%s' "$f" | LC_ALL=C sed -E "s/([a-z0-9])([A-Z])/\1$HO_TAB\2/g" | LC_ALL=C tr 'A-Z' 'a-z' \
      | LC_ALL=C sed -E "s#(^|[/_.$HO_TAB-])($HO_BENIGN)([/_.$HO_TAB-]|\$)#\1_\3#g; s#(^|[/_.$HO_TAB-])($HO_BENIGN)([/_.$HO_TAB-]|\$)#\1_\3#g" \
      | LC_ALL=C tr -d '\t')
    while IFS=$'\t' read -r rx cls; do
      [ -n "$rx" ] || continue
      printf '%s\n' "$fb" | LC_ALL=C grep -qiE -- "$rx" 2>/dev/null; g=$?
      case $g in
        0) ;;
        1) continue ;;
        *) cls=UNDECIDED ;;
      esac
      HO_HIT="$HO_HIT
  $f  ($cls)"
      case " $HO_CLS " in *" $cls "*) ;; *) HO_CLS="${HO_CLS:+$HO_CLS }$cls" ;; esac
      break
    done <<EOF
$HO_RULES
EOF
  done <<EOF
$TW_FILES
EOF
  return 0
}

# ---- 1b, since 1.17: EVIDENCE, not a click (#638 §1, §3; DOCTRINE §6) ----------
# An inherited bypass of a trip-wire PR used to refuse outright. Charles,
# 2026-10-23: money and auth get heavier evidence, not a human click. So:
#   · a trip-wire PR that also touches a HANDS-ON file (above) is not eligible:
#     "needs Charles: <class>". The human's own declaration in the chip still
#     merges it (condition 1 is then own, and none of this section runs);
#   · any other trip-wire PR takes the EVIDENCE PATH (§4-ev): it clears only
#     when every item there holds, and each missing one is named.
# A PR with no trip-wire file is unchanged: an inherited bypass merges it on the
# ordinary conditions, as before.
# The chip's inherited authority itself is the G1 evidence: a chip exists only
# because the human clicked its card, and declaration.sh has just verified the
# lineage (spawned from the declared conductor, after it declared, today).
EVIDENCE_PATH=0
if [ "$BYPASS" = 1 ] && [ "$DECL_SOURCE" = inherited ]; then
  need_fns tw_scan ho_scan ho_rules ho_rows trusted_prepare
  tw_scan
  HO_HIT=''
  [ -n "$TW_HIT" ] && ho_scan
  if [ -n "$HO_HIT" ]; then
    cat >&2 <<EOF
BLOCKED — needs Charles: $(printf '%s' "$HO_CLS" | sed 's/ /, /g').
This session's merge authority is INHERITED from its conductor ($DECL_AUTH). PR
$PR_ARG touches a stop-and-ask trip-wire:$TW_HIT
and a HUMAN-ONLY class (.claude/hooks/hands-on.tsv, read from the PR base):$HO_HIT
No evidence clears these on inherited authority (#638 §1 (d), (e)): a merged
migration, a secret, an OAuth scope, PII reaching the browser, a production data
fix, branch protection, or the harness itself cannot be taken back by a review.
It merges by the human's own '@declare <mode>' typed in THIS chip.
Report this to your conductor as: "needs Charles: $(printf '%s' "$HO_CLS" | sed 's/ /, /g') — PR $PR_ARG", and wait.
EOF
    exit 2
  fi
  if [ -n "$TW_HIT" ]; then
    EVIDENCE_PATH=1
    echo "[admin-merge-gate] trip-wire on INHERITED authority: PR $PR_ARG takes the EVIDENCE PATH (#638): it touches:$TW_HIT" >&2
  fi
fi

# ---- 2. Close-out ratchet ----------------------------------------------------
# It used to be "$PROJ/.claude/pending-closeout", and PROJ is the session's
# WORKTREE — so session B's merge never saw the debt session A left in its own
# worktree, and the ratchet bound only within one worktree. A marker armed from
# ANOTHER worktree blocking this merge is the point, not a false positive: the
# remedy is that PR's close-out, which is canon.
#
# BOTH locations are checked (resolve_pending, above). A legacy per-worktree
# marker armed by an older gate is still close-out debt, and ignoring it on
# upgrade would silently forgive it. The marker may hold SEVERAL lines, one per
# PR owed (arm_marker appends); any line naming a PR other than this one blocks.
resolve_pending
sweep_intents
CLEAR_HINT="bash .claude/hooks/closeout-marker.sh clear"
[ -n "$HOOK_DIR" ] && CLEAR_HINT="bash '$HOOK_DIR/closeout-marker.sh' clear"
# A plain list, not a heredoc-fed read: a heredoc needs a temp file, and a loop
# that silently read NOTHING when that write failed would skip the ratchet.
# In the fallback both names are the same file; checking it twice is harmless.
# Split on NEWLINES only, with globbing off: worktree paths contain spaces.
# The repo-level ratchet is a DIRECTORY of per-PR files; expand it first, while
# globbing is still on.
PENDING_FILES=$PENDING
if [ "$PENDING_DIR" = 1 ]; then
  PENDING_FILES=''
  for _pf in "$PENDING"/PR-*; do
    [ -f "$_pf" ] && PENDING_FILES="$PENDING_FILES
$_pf"
  done
fi
_CO_IFS=$IFS; IFS='
'; set -f
for MARKER in $PENDING_FILES $PENDING_LEGACY $ALL_LEGACY; do
  [ -f "$MARKER" ] || continue
  IFS=$_CO_IFS; set +f   # restored for the body; the list is already split
  OWED=$(grep -Eo 'PR [0-9]+' "$MARKER" | grep -Eo '[0-9]+' | sort -u || echo "")
  # A same-PR line is this merge's own (a retry after a failed or --auto merge).
  PREV_PR=$(printf '%s\n' "$OWED" | grep -vx "$PR_ARG" | head -1)
  # 1.25 (#800 PR B, Charles decision 6, 2026-12-10): DEBT IS ANNOUNCED, NEVER A
  # BLOCK. A merge no longer waits for the previous merge's close-out: under a
  # merge queue that would stall the queue, and in every mode it held merges
  # behind paperwork. The lock moved to ARCHIVE time: scripts/pre-archive-check.sh
  # refuses to archive a worktree whose PR still owes its close-out, and the
  # daily digest lists debt older than 24 h (conductor-mesh §4.3). Settling is
  # unchanged (#780): posting the CLOSE-OUT COMPLETE comment settles the marker
  # (the --post half runs settle-owed on that comment). The settle-before-block
  # loop is gone with the block, so a merge no longer spends a gh call per owed PR.
  if [ -z "$OWED" ]; then
    cat >&2 <<EOF
NOTICE: a close-out ratchet marker exists but names no PR ($(cat "$MARKER")).
Marker: $MARKER
This merge is not held for it (#800). Resolve the previous merge's close-out
state by hand, then remove that file by the absolute path above.
EOF
    continue
  fi
  if [ -n "$PREV_PR" ]; then
    if [ "$MARKER" != "$PENDING" ] && [ "${MARKER%/*}" != "$PENDING" ]; then
      SCOPE="This is a PER-WORKTREE marker (written by a gate older than the
repo-level ratchet, or by this gate's fallback), possibly in ANOTHER worktree."
    else
      SCOPE="The marker is REPO-LEVEL — shared by every worktree of this clone — so it may
have been armed by a session in ANOTHER worktree."
    fi
    cat >&2 <<EOF
NOTICE: close-out for PR #$PREV_PR is still pending ($(cat "$MARKER")).
Marker: $MARKER
$SCOPE This merge is NOT held for it (#800): close-out runs alongside the next
PR. Archiving PR #$PREV_PR's worktree is refused (pre-archive-check.sh) until
close-out in mode "post" for PR #$PREV_PR posts its comment whose first line is
  CLOSE-OUT COMPLETE — #$PREV_PR <merge SHA>
Posting it settles the marker (#780). Posted from another clone? Run:
  bash .claude/hooks/closeout-marker.sh settle $PREV_PR
(If PR #$PREV_PR was never actually merged, a HUMAN verifies with
'gh pr view $PREV_PR' and clears the stale marker: $CLEAR_HINT $PREV_PR)
EOF
  fi
done
IFS=$_CO_IFS; set +f

# ---- 3 + 4 need gh -----------------------------------------------------------
# gh NOT FOUND HERE REFUSES (LCX 1.8b). It used to fail OPEN (#101), on the
# argument that without `gh` the merge being guarded cannot run either. That
# argument assumed this hook and the merge resolve `gh` the SAME way, and they
# do not. Reproduced against 6d1fb8b (Liquid Manzana's triage, LMZ #222):
#   "/c/Program Files/GitHub CLI/gh.exe" pr merge 5 --squash
# names gh by PATH, and the lexer reads it as a gh merge, so the gate runs. Its
# `command -v gh` searches only THIS process's PATH, finds nothing, and allowed
# the merge with CI and the verdict unchecked, while the shell ran gh.exe from
# that path. A bare `gh` can have the same hole by another door (reasoned from
# how the environments are built, not reproduced): the Bash tool's
# shell is initialised from the user's profile and the PowerShell tool from its
# own, and a hook inherits neither, so a gh that only the merge's shell can see
# reads as "not installed" here.
# Every command reaching this line invokes gh (that is what armed the gate), so
# "refuse whenever any gh invocation form is present" is: refuse. Nothing is
# lost. Where gh is truly absent the merge fails anyway; where it is not, this
# gate cannot check it. A gh that is PRESENT but unauthenticated, rate-limited
# or offline already refuses through gh_call / gh_fail (LCX 1.8a).
if ! command -v gh >/dev/null 2>&1; then
  cat >&2 <<EOF
BLOCKED: gh cannot be found from this hook's environment, so CI (condition 3)
and the review verdict (condition 4) for PR $PR_ARG cannot be checked.
This used to fail OPEN, on the premise that a merge cannot run without gh
either (#101). That premise is false here (LCX 1.8b): a merge naming gh by path
("/c/Program Files/GitHub CLI/gh.exe" pr merge …), or a gh that only the merge's
shell profile puts on PATH, runs while this hook sees no gh at all.
Put gh on the PATH the hooks inherit (the environment Claude Code starts with),
then retry with a bare: $(merge_hint "$PR_ARG")
EOF
  exit 2
fi

# ---- THE HEAD, READ FIRST, ONCE (LCX 1.8b) -------------------------------------
# Every check below is ABOUT A COMMIT: the CI rows, the verdict's targetSHA, the
# no-delta carry. Each used to read "whatever the PR's head is right now", and
# the head was read in §4, AFTER CI. A push between the two reads let the CI
# rows of one commit stand beside the verdict check of another, and a push after
# the gate cleared merged a commit nothing here had looked at. So the head is
# read here, BEFORE any evidence, and:
#   · every comparison below is to this one HEAD_SHA;
#   · head_recheck() reads it again after the last piece of evidence, and a head
#     that moved refuses (the CI rows cannot be pinned to a SHA by `gh pr
#     checks`, so "the head was H before and after the read" is what binds them);
#   · `--match-head-commit <sha>` makes GitHub itself refuse the merge if the
#     head moves after this gate. When given, it must name THIS head, whole.
# The id must be a whole commit id: an answer that is not one is no head.
gh_call pr view "$PR_ARG" --json headRefOid -q .headRefOid
[ "$GH_RC" -eq 0 ] || gh_fail "its head commit (gh pr view --json headRefOid), which every check is bound to"
HEAD_SHA=$(lc "$(printf '%s' "$GH_OUT" | tr -d '\r\n')")
if ! printf '%s' "$HEAD_SHA" | grep -Eq '^([0-9a-f]{40}|[0-9a-f]{64})$'; then
  GH_ERR="gh answered '$(printf '%s' "$HEAD_SHA" | cut -c1-80)', which is not a full commit id"; GH_RC=0
  gh_fail "its head commit (gh pr view --json headRefOid)"
fi
if [ "$MATCH_HEAD_N" -gt 0 ]; then
  _mh=$(lc "$MATCH_HEAD")
  if [ "$MATCH_HEAD_N" -gt 1 ] || [ "$_mh" != "$HEAD_SHA" ]; then
    cat >&2 <<EOF
BLOCKED: --match-head-commit does not name PR $PR_ARG's head as this gate read it.
  --match-head-commit: '$(printf '%s' "$MATCH_HEAD" | cut -c1-80)'$( [ "$MATCH_HEAD_N" -gt 1 ] && printf ' (given %s times)' "$MATCH_HEAD_N")
  PR head:             $HEAD_SHA
Every check here was made against that head. Give it once, as the whole id:
  $(merge_hint "$PR_ARG" "$HEAD_SHA")
EOF
    exit 2
  fi
fi
# head_recheck — refuse if the head moved since HEAD_SHA was read. Called after
# the last piece of evidence and before anything is written (the ludicrous
# ledger, the arm intent), so a refused merge leaves no record behind.
head_recheck() {
  local _h
  gh_call pr view "$PR_ARG" --json headRefOid -q .headRefOid
  [ "$GH_RC" -eq 0 ] || gh_fail "its head commit a second time (gh pr view --json headRefOid), to confirm the checks above are still about it"
  _h=$(lc "$(printf '%s' "$GH_OUT" | tr -d '\r\n')")
  [ "$_h" = "$HEAD_SHA" ] && return 0
  cat >&2 <<EOF
BLOCKED: PR $PR_ARG's head MOVED while this gate was checking it.
  checked: $HEAD_SHA
  now:     $(printf '%s' "$_h" | cut -c1-80)
The CI rows and the review verdict this gate read belong to the first commit,
and a merge now would land the second, unchecked (LCX 1.8b). Wait for CI on the
new head, re-review it if its diff changed, and retry. To make GitHub refuse
a merge whose head moves after the gate clears, add:
  --match-head-commit <the head you checked>
EOF
  trap - EXIT; exit 2
}

# ---- 3. CI green -------------------------------------------------------------
# Round-3 review catch, fixed per Charlie's option-A authorization: the waiver
# is CHECK-SCOPED — it suppresses ONLY failures of the check it names. A first
# draft skipped the entire CI query when any same-day waiver existed, silently
# waiving every check on every PR for the rest of the day.
WAIVER="$PROJ/.claude/ci-waiver"
WAIVED_CHECK=""
if [ -f "$WAIVER" ] && grep -q "$TODAY" "$WAIVER"; then
  # Waiver line format: "<YYYY-MM-DD> <check-name>: <reason>"
  WAIVED_CHECK=$(grep "$TODAY" "$WAIVER" | head -1 | sed -E "s/^$TODAY +//; s/:.*$//")
fi
# A FAILED checks call is not "no checks" (LCX 1.8a). It used to be `|| echo ""`,
# and an empty list then went to 3a, whose probe failure was itself an allow, so
# one gh error skipped condition 3. Exactly one failure IS an answer: gh reports a
# PR with zero checks as exit 1 and "no checks reported on the '<branch>' branch"
# (measured, gh 2.96, `--json` included). That one is read as an empty list and
# handed to 3a; every other failure refuses.
gh_call pr checks "$PR_ARG" --json bucket,name -q '.[] | .bucket + "\t" + .name'
CHECKS_RC=$GH_RC
if [ "$CHECKS_RC" -eq 0 ]; then
  ROWS=$GH_OUT
elif printf '%s\n' "$GH_ERR" | grep -q '^no checks reported on the '; then
  ROWS=''
else
  gh_fail "its CI checks (gh pr checks)"
fi
# CI_GREEN: 1 only when checks REPORTED and every one passed, with no waiver
# used. The ludicrous path (§4, #495) takes green CI in place of a review, so it
# reads this, never a waiver or 3a's zero-workflow allow.
CI_GREEN=0
# ---- 3a. ZERO CHECKS REPORTED (OBS-128) --------------------------------------
# An EMPTY result is an ABSENCE OF EVIDENCE, not evidence of green. The old code
# went straight to `if [ -n "$ROWS" ]`, so a PR reporting NO checks skipped
# condition 3 entirely — the gate that exists to require CI clearing a PR that
# has none. Not exotic: observed live on PR #186 for ~40 minutes, through an
# ordinary sequence. A sibling canon PR merged first, this PR went CONFLICTING,
# and GitHub creates no pull_request runs for a PR whose merge ref it cannot
# compute — so `gh pr checks` reported nothing and the condition silently passed.
#
# DIRECTION MATTERS, so the empty result is DISAMBIGUATED before it blocks:
#   · repo HAS workflows, PR reports zero checks → BLOCK. CI exists and has not
#     reported here; that is evidence, and the gate never fails open on evidence.
#   · repo has ZERO workflows → allow. Condition 3 is vacuous where no CI exists;
#     blocking would brick a CI-less fork on every merge and train waiver-habit,
#     which is its own decay (OBS-129).
#   · the probe itself fails → BLOCK (LCX 1.8a). It used to allow, as "gh/API
#     unavailable", but gh is known to be installed by this point: a probe that
#     RAN and failed is an error, and allowing on it let one gh hiccup, on any
#     PR whose checks had not reported, skip condition 3 entirely.
if [ -z "$ROWS" ] && [ "$WAIVED_CHECK" != "NO-CHECKS-REPORTED" ]; then
  gh_call repo view --json nameWithOwner -q .nameWithOwner
  { [ "$GH_RC" -eq 0 ] && [ -n "$GH_OUT" ]; } \
    || gh_fail "this repository's name (gh repo view), which the no-checks probe needs to count its workflows"
  NWO=$GH_OUT
  WF_COUNT=""
  # ACTIVE workflows only, ACROSS ALL PAGES. Two rounds of the #196 review shaped
  # this one line, in opposite directions:
  #   · `.total_count` (round 1) is the API's FULL count and is pagination-immune,
  #     but it counts DISABLED workflows — a repo whose CI was switched off would
  #     block forever on a count of things that cannot run.
  #   · a page-local `[.workflows[] | select(.state=="active")] | length` (round 2)
  #     fixed that and REOPENED THE FAIL-OPEN: `gh api` returns 30 per page without
  #     --paginate, workflows come back OLDEST FIRST, and disabled ones skew old
  #     (deprecated, plus GitHub's own disabled_inactivity auto-disable). A repo
  #     whose first 30 are all inactive counted 0 active and fell straight through
  #     to the allow path — the precise hole OBS-128 exists to close. Verified
  #     against live repos: nodejs/node 55 workflows → 30 returned, kibana 72 → 30.
  # So: paginate, and count LINES rather than asking jq for a length, because
  # `--jq` runs PER PAGE and a per-page `| length` would emit one number per page
  # ("0\n5"), which the numeric-shape guard below rejects — failing open again by
  # a third route. Counting ids is stable however many pages come back.
  # gh SUCCEEDED → count them (zero is a legitimate answer: no active CI).
  # gh FAILED → refuse (LCX 1.8a); this used to leave WF_COUNT empty, which the
  # numeric guard below read as "no workflows" and allowed.
  gh_call api --paginate "repos/$NWO/actions/workflows" --jq '.workflows[] | select(.state == "active") | .id'
  [ "$GH_RC" -eq 0 ] || gh_fail "this repository's workflow list (gh api …/actions/workflows), needed because the PR reports no checks"
  WF_COUNT=$(printf '%s\n' "$GH_OUT" | grep -c '[^[:space:]]')
  case $WF_COUNT in ''|*[!0-9]*) GH_RC=99; GH_ERR="the workflow ids could not be counted"; gh_fail "this repository's workflow count" ;; esac
  # THE ESCAPE HATCH MUST ACTUALLY EXIST. The first cut of 3a exited before the
  # waiver was ever consulted, while its own message told the operator to write
  # one — a gate shipping a false instruction, proven inert by the #196 review
  # against three waiver spellings. There is no reported check NAME to scope to
  # here (that is the whole condition), so 3a takes one distinguished token.
  # Deliberately NOT a wildcard: a waiver naming any real check still does not
  # clear 3a, so this cannot become a blanket CI bypass by accident. The waiver
  # is read BEFORE the probes (the condition on this block), so a waived merge
  # does not need them to answer.
  if [ "$WF_COUNT" -gt 0 ]; then
    cat >&2 <<EOF
BLOCKED: PR $PR_ARG reports NO CI checks at all, while this repository has
$WF_COUNT ACTIVE workflow(s) — so CI exists and has simply not reported here.
An empty check list is an ABSENCE OF EVIDENCE, not evidence of green (OBS-128).
Solo-dev condition 3 requires ALL CI green; there is nothing green to read yet.

FIRST, AND USUALLY THE ANSWER: the PR is CONFLICTING. GitHub creates no
pull_request runs for a PR whose merge ref it cannot compute, so checks never
appear at all. Check with:
  gh pr view $PR_ARG --json mergeable,mergeStateStatus
If it reports CONFLICTING, bring the base branch in and push — checks fire within
seconds of the PR becoming MERGEABLE. Otherwise CI has not started yet: wait.

A CHECK-SCOPED waiver CANNOT clear this block, and that is deliberate: there is no
reported check name to scope to. If this repo's CI legitimately never reports on
pull requests (workflows that are push/tag/schedule-only, or whose paths: filter
this PR does not match), that is the one case a waiver applies, and it needs the
distinguished token — recorded in the §14 file and cleared at close-out:
  echo "$TODAY NO-CHECKS-REPORTED: <why this repo reports no PR checks>" > .claude/ci-waiver
Do not reach for that to skip CI that merely has not run yet. It is for a repo
where no PR check will EVER appear, not for one where the checks are late.
EOF
    exit 2
  fi
fi
if [ -z "$ROWS" ] && [ "$WAIVED_CHECK" = "NO-CHECKS-REPORTED" ]; then
  echo "[admin-merge-gate] condition 3a WAIVED: a same-day .claude/ci-waiver names NO-CHECKS-REPORTED. PR $PR_ARG is merging with no CI having reported at all — record this in the §14 file and clear the waiver at close-out." >&2
fi
if [ -n "$ROWS" ]; then
  # GREEN IS AN ALLOWLIST (LCX 1.8b). This was `grep -E '^(fail|pending|cancel)'`,
  # a DENYLIST: any row whose bucket was not one of those three read as green.
  # gh's buckets today are pass, fail, pending, skipping and cancel, but a bucket
  # gh adds later, a row this gate mis-splits, or an empty bucket is not evidence
  # of green. Only `pass` and `skipping`, as the whole first field, are green;
  # every other row blocks (and a check-scoped waiver still clears it by name).
  BAD=$(printf '%s\n' "$ROWS" | grep -Ev '^(pass|skipping)'"$(printf '\t')" || true)
  UNWAIVED="$BAD"
  if [ -n "$BAD" ] && [ -n "$WAIVED_CHECK" ]; then
    # Round-4 catch: grep -vF is a SUBSTRING match over the whole "bucket\tname"
    # row, so a waiver for "build" also suppressed "build-admin"/"rebuild". The
    # waiver is documented as check-SCOPED — compare the NAME field exactly.
    UNWAIVED=$(printf '%s\n' "$BAD" | awk -F'\t' -v w="$WAIVED_CHECK" '$2 != w' || true)
  fi
  # AT LEAST ONE CHECK MUST PASS (LCX 1.8b; liquid-acre-marketplace #132 codex
  # r2, which patched its vended copy locally). `skipping` is not a failure, but
  # a list made ONLY of skipped checks is no evidence that anything passed: it is
  # 3a's empty list by another name. CI_GREEN (the ludicrous path's stand-in for
  # a review) needs a pass, always. Condition 3 refuses a list where EVERY row
  # is skipped, and only 3a's NO-CHECKS-REPORTED token clears that, since no
  # check ran. A list whose only failure carries a check-scoped waiver is NOT
  # refused here: that is the documented, human-approved blocker path (the
  # credits-blocked job), and the waiver names the check it excuses.
  HAS_PASS=0; ALL_SKIP=0
  printf '%s\n' "$ROWS" | grep -Eq '^pass'"$(printf '\t')" && HAS_PASS=1
  printf '%s\n' "$ROWS" | grep -Evq '^skipping'"$(printf '\t')" || ALL_SKIP=1
  [ -z "$BAD" ] && [ "$HAS_PASS" = 1 ] && CI_GREEN=1
  if [ "$ALL_SKIP" = 1 ] && [ "$WAIVED_CHECK" != "NO-CHECKS-REPORTED" ]; then
    cat >&2 <<EOF
BLOCKED: PR $PR_ARG reports checks, but NONE of them passed — every one was
skipped:
$ROWS
An all-skipped check list is no evidence that CI passed, any more than an empty
one (OBS-128). Solo-dev condition 3 needs at least one check to PASS.
If this repo's CI legitimately runs nothing on this PR (every job skipped by an
'if:' or a paths filter), that is the no-checks case, and it takes the same
distinguished, same-day waiver, recorded in the §14 file and cleared at close-out:
  echo "$TODAY NO-CHECKS-REPORTED: <why no check runs on this PR>" > .claude/ci-waiver
EOF
    exit 2
  fi
  if [ -n "$UNWAIVED" ]; then
    cat >&2 <<EOF
BLOCKED: PR $PR_ARG has failing, pending, or cancelled checks, or checks in a
bucket this gate does not count as green (only pass and skipping are):
$UNWAIVED
Solo-dev condition 3 (patterns/solo-dev-mode.md): ALL CI green is a merge
precondition on EVERY merge, and this hook is the check — branch protection is
absent or partial on most repos, and --admin bypasses it where it exists.
Wait for pending checks or fix failures. For a KNOWN, discussed-with-the-human
blocker (e.g. the credits-blocked AI job), record an explicit same-day waiver
naming THAT CHECK (waivers are check-scoped — other failing checks still block):
  echo "$TODAY <check-name>: <reason>" > .claude/ci-waiver
and record the waiver in this merge's §14 audit file. Clear it at close-out.
EOF
    exit 2
  fi
fi

# ---- 4-lud. THE LUDICROUS PATH (#495, LCX 1.7x) -------------------------------
# A declared LUDICROUS session ships without review rounds: this path accepts a
# valid ludicrous declaration PLUS green CI in place of the verdict block §4
# otherwise requires. It is reached ONLY from §4's "no verdict block posted"
# branch, ONLY for a PR whose title starts with `[ludicrous]`, and it clears
# condition 2 only when EVERY one of these holds — each refused on its own line:
#
#   (a) the command is ONE bare `gh pr merge <n> --squash` (no --admin, no other
#      flag, no REST call): the path waives a review, so it bypasses nothing else
#   (b) the session holds a VALID `ludicrous` declaration today, own or inherited
#      (declaration.sh: harness-recorded, transcript-verified, same day, #490's
#      spawn-time rule). `.claude/declared-mode` is NOT read
#   (c) the body has a non-empty "Review owed:" section — what the sweep must do
#   (d) the body has a non-empty "How to test in the UI" section, or a
#      "No UI surface" line — the human's review gate under ludicrous
#   (d2) the body records the two reviews ludicrous KEEPS (#626, #534;
#      lud_review_records below): a "Plan review:" section holding an /autoplan
#      RUN RECORD, always, and a "Design review:" section holding a
#      /design-review run record when the diff touches UI (ui_scan: origin/main's
#      route-from-diff rules, no second classifier). Since 1.16 a record is a
#      positive shape, skill + closed result word + run reference (#631), and a
#      UI diff needs the "How to test in the UI" section itself (#630).
#      LAWAP #36 and #37 merged with an "inline" plan review and no design review
#      while both were prose-only requirements.
#   (e) CI is green ON ITS OWN: checks reported, none failing/pending/cancelled,
#      no waiver used (CI_GREEN, §3)
#   (f) no changed file is a trip-wire — for an OWN declaration too, not only an
#      inherited one: a waived review never reaches a stop-and-ask diff
#   (g) the debt is LEDGERED (declaration.sh ledger-add); a failed write refuses,
#      exactly as a failed close-out ratchet write does
#
# A PR that carries a verdict block is judged by that block as always: a review
# that ran is evidence, and ludicrous never overrides it. Everything else this
# gate checks — one merge per command, cross-repo, --auto, the close-out
# ratchet, CI — has already run by the time this is reached.
lud_refuse() {
  cat >&2 <<EOF
BLOCKED: PR $PR_ARG is titled [ludicrous] and carries no review verdict, and the
ludicrous merge path (#495, patterns/ludicrous-mode.md) does not clear it:
  $1
The ludicrous path needs ALL of: a valid '@declare ludicrous' for this session
today (own, or inherited from the conductor that spawned it after declaring);
a "Review owed:" section and a "How to test in the UI" section (or, with no UI
file, a "No UI surface" line) in the PR body; a "Plan review:" section holding
the /autoplan run record, and, when the diff touches UI, a "Design review:"
section holding the /design-review run record (patterns/ludicrous-mode.md
§"What the gate accepts"); green CI with no
waiver; no trip-wire file; and the merge run as exactly: gh pr merge $PR_ARG --squash
A PR that does not qualify merges the ordinary way: run /codex-review on its
head and post the CODEX-VERDICT.
EOF
  trap - EXIT; exit 2
}
# md_section <body> <phrase-lowercase> -> the text under a "<phrase>" label: the
# rest of its line, then following lines up to the next heading or bold label.
# Prints nothing when the label is absent. Case-insensitive; markdown decoration
# (#, >, *, _, -, list bullets) around the label is ignored.
md_section() {
  printf '%s\n' "$1" | tr -d '\r' | awk -v ph="$2" '
    function strip(x) { gsub(/^[[:space:]>#*_-]+/, "", x); return x }
    !found {
      l = tolower($0); t = strip(l)
      nx = substr(t, length(ph) + 1, 1)
      if (index(t, ph) == 1 && (nx == "" || nx ~ /[:*_[:space:]]/)) {
        found = 1
        rest = substr(strip($0), length(ph) + 1)
        gsub(/^[[:space:]:*_]+/, "", rest)
        out = rest
      }
      next
    }
    # A section ends at a heading, at a LABEL (bold text ending in a colon, a
    # bullet allowed in front: "- **Notes:**"), or at either of the two gate
    # labels however it is decorated. Plain bold in a bullet is content.
    # The gate labels are the four sections it reads (#626 added "Plan review"
    # and "Design review") and the "No UI surface" line.
    # (No apostrophes in this awk program: it sits inside single quotes.)
    /^[[:space:]]*#/ || /^[[:space:]>*_-]*(\*\*|__)[^*_]+:[[:space:]]*(\*\*|__)/ || /^[[:space:]>*_-]*(\*\*|__)[^*_]+(\*\*|__)[[:space:]]*:/ { exit }
    { t2 = strip(tolower($0)); if (index(t2, "review owed") == 1 || index(t2, "how to test in the ui") == 1 || index(t2, "no ui surface") == 1) exit }
    # A LABEL, not prose: "Design review of the checkout flow" inside another
    # section is content (codex review r3 of #628), so a colon or the end of
    # the line must follow, emphasis allowed between.
    { if (t2 ~ /^(plan|design) review[*_[:space:]]*(:|$)/) exit }
    { out = out "\n" $0 }
    END { if (found) printf "%s", out }'
}
has_text() { printf '%s' "$1" | grep -q '[[:alnum:]]'; }
# THE RUN RECORD (#631, 1.16). A review section passes on a POSITIVE record of a
# run, never because no refusal word was found: 1.15 refused listed words
# (outcome_refused), and "/autoplan: we skipped it" passed because "we" is not
# on the list (ConsumerSurge #469, verified High). A record line is exactly
#   <skill> <result> <run reference>
# with REVIEW_SEP between the parts and nothing after the reference:
#   result     a word from the skill's CLOSED set (REC_PLAN, REC_DESIGN below)
#   reference  an http(s) URL, or "run <id>": letters, digits, dots and hyphens
#              with at least one digit (a gstack RUN_ID such as 143052-12345)
# Every non-blank line of the section must be a record line (review_record), so
# skip or failure wording anywhere in it refuses by shape, with no word list.
REVIEW_SEP='([[:space:]]+|[[:space:]]*(—|–|-|:|;|,)[[:space:]]*)'
REVIEW_REF='(https?://[^[:space:]]+|run[[:space:]]+([0-9][a-z0-9.-]*|[a-z][a-z0-9.-]*[0-9][a-z0-9.-]*))'
# /autoplan may narrow a card and never widen it (§"The two reviews ludicrous
# keeps"): clean = the plan stood, narrowed = scope cut, revised = changed within
# scope. A widening stops and goes to the conductor, so it has no word here.
REC_PLAN="^/autoplan${REVIEW_SEP}(clean|narrowed|revised)${REVIEW_SEP}${REVIEW_REF}\$"
# A failed /autoplan takes the entry-skill fallback, whose link is an http(s)
# URL, a #<n> reference or a path (letters, digits, . _ - segments joined by
# "/"), and again nothing after it.
REC_FALLBACK="^entry-skill fallback:[[:space:]]*/autoplan unavailable${REVIEW_SEP}(https?://[^[:space:]]+|#[0-9]+|[a-z0-9._-]+(/[a-z0-9._-]+)+)\$"
# /design-review runs again until a run on the final UI finds nothing left to
# fix, and a finding it cannot fix stops the PR, so "clean" is the one result a
# merging PR can record.
REC_DESIGN="^/design-review${REVIEW_SEP}clean${REVIEW_SEP}${REVIEW_REF}\$"
# review_record <section-text> <record-ERE> -> 0 when the section has a line and
# EVERY non-blank line matches the ERE. A line is lower-cased and read after a
# list marker and a number ("1.") are removed, then markdown emphasis (` * _) is
# removed only where it WRAPS a word: at a word's start, or at its end before
# trailing : ; , punctuation. Emphasis inside a word stays, so "c*l*ean" or
# "/auto_plan" is not "clean" or "/autoplan" (codex review r1 of #632), and the
# reference is checked as written. Otherwise exit 1 with REC_BAD set to the
# first line that is not a record (empty when the section has no line).
review_record() {
  local norm
  norm=$(printf '%s\n' "$1" | tr -d '\r' | LC_ALL=C awk '
    { l = tolower($0)
      sub(/^[[:space:]>+-]*([0-9]+[.)])?[[:space:]]*/, "", l)
      n = split(l, w, /[[:space:]]+/); l = ""
      for (i = 1; i <= n; i++) {
        f = w[i]; sub(/^[`*_]+/, "", f)
        if (match(f, /[`*_]+[:;,]*$/)) { t = substr(f, RSTART); gsub(/[`*_]/, "", t); f = substr(f, 1, RSTART - 1) t }
        if (f != "") l = (l == "" ? f : l " " f)
      }
      if (l != "") print l }')
  REC_BAD=$(printf '%s\n' "$norm" | LC_ALL=C grep -Ev -- "$2" | head -1)
  [ -n "$norm" ] && [ -z "$REC_BAD" ]
}
# ui_scan — sets UI_HIT to why PR $PR_ARG touches UI (empty = it does not).
# "Touches UI" is route-from-diff's answer, never a second classifier (#626):
# the PR touches UI when any changed file, judged on its OWN, derives the route
# UI FEATURE (patterns/ludicrous-mode.md §"The two reviews ludicrous keeps",
# rule 1). ONE union call decides it in the common case: the union's route is
# the highest-RANKED route of any file (route-from-diff's best_route; ranks are
# distinct, AUTH 5 > SCHEMA 4 > UI 3 > STANDARD 2 > TYPO 1), so a union of
# UI FEATURE means some file is UI, and a union of TYPO/DOC or STANDARD FEATURE
# means none is. Only a union that ranks ABOVE UI (a trip-wire route) or cannot
# be read is settled file by file. Every failure to decide is UI: FAIL CLOSED,
# because a false positive costs one /design-review and a false negative ships an
# unreviewed screen (ludicrous-mode.md rule 3).
# The path list of ludicrous-mode.md rule 2 (.vue, assets, UI roots the table
# does not cover) stays procedural: the gate reads the table only.
# The table is the PR BASE's, through route_trusted (#631, #639): a PR is never
# judged UI-free by a table it edits itself. The rules are read ONCE per run
# (trusted_prepare) and written to ONE temp dir for the whole scan, not per file
# (#639 (d)).
ui_scan() {
  local files uj ur f fj
  UI_HIT=""
  files=$(pr_changed_paths "$PR_ARG") || files=""
  if [ -z "$files" ] || [ ! -r "$ROUTER" ]; then
    UI_HIT="
  (the changed files could not be read and routed, so none can be cleared of UI)"; return
  fi
  trusted_prepare
  trusted_open
  ur=""
  if uj=$(printf '%s\n' "$files" | route_trusted 2>/dev/null); then
    case $uj in
      *'"unresolved":true'*) ;;
      *) ur=$(printf '%s' "$uj" | sed -nE 's/^\{"route":"([^"]*)".*/\1/p') ;;
    esac
  fi
  case $ur in
    "UI FEATURE")
      UI_HIT="
  $(printf '%s' "$uj" | sed -nE 's/.*"matched":\[(.*)\].*/\1/p' | tr -d '"' | sed 's/,/, /g')  (route-from-diff: UI FEATURE)"
      trusted_close; return ;;
    "TYPO/DOC"|"STANDARD FEATURE") trusted_close; return ;;
  esac
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    fj=$(printf '%s\n' "$f" | route_trusted 2>/dev/null) || { UI_HIT="$UI_HIT
  $f  (router could not resolve it)"; continue; }
    case $fj in
      *'"unresolved":true'*) UI_HIT="$UI_HIT
  $f  (router could not resolve it)" ;;
      *'"route":"UI FEATURE"'*) UI_HIT="$UI_HIT
  $f  (route-from-diff: UI FEATURE)" ;;
      *'"route":"'?*'"'*) ;;   # a route was named, and it is not UI
      *) UI_HIT="$UI_HIT
  $f  (the router answered without naming a route)" ;;
    esac
  done <<EOF
$files
EOF
  trusted_close
}
# lud_ui_test <body> [ui-hit] — row 4 (d): a non-empty "How to test in the UI"
# section, or a "No UI surface" line, or refuse. With <ui-hit> (ui_scan found UI)
# only the section counts: "No UI surface" on a UI diff is not the human's test
# (#630). One check for both callers, §4-lud and the rigor-none branch.
lud_ui_test() {
  local ui
  ui=$(md_section "$1" 'how to test in the ui')
  has_text "$ui" && return 0
  [ -z "${2:-}" ] || lud_refuse "the diff touches UI and the PR body has no non-empty \"How to test in the UI\" section (\"No UI surface\" is for a diff with no UI file). UI:$2"
  printf '%s\n' "$1" | tr -d '\r' | awk '{ l = tolower($0); gsub(/^[[:space:]>#*_-]+/, "", l); if (index(l, "no ui surface") == 1) f = 1 } END { exit !f }' \
    || lud_refuse "the PR body has no non-empty \"How to test in the UI\" section and no \"No UI surface\" line (the human's review gate under ludicrous)"
}
# lud_review_records <body> — the two reviews ludicrous KEEPS are recorded in
# the body (#626, #534; patterns/ludicrous-mode.md §"What the gate accepts"), or
# refuse. The accepted shapes, exactly (#631, the run record above):
#   Plan review:   a non-empty "Plan review:" section whose every line is a
#                  REC_PLAN record ("/autoplan: clean — <ref>") or the REC_FALLBACK
#                  line ("ENTRY-SKILL FALLBACK: /autoplan unavailable — <link>").
#   Design review: owed ONLY when ui_scan finds UI. Then every line of the
#                  "Design review:" section is a REC_DESIGN record
#                  ("/design-review: clean — <ref>"), and the "How to test in the
#                  UI" section is non-empty (lud_ui_test, #630). With no UI
#                  neither is checked.
# This proves a well-formed record is written, not that the run happened: the
# same residual "Review owed:" carries, and the #137 hand-posted-verdict class.
# The conductor's drift checklist (conductor-mesh.md §4.1, line 5) reads the
# record against the chip's transcript.
lud_review_records() {
  local body="$1" plan dsec pbad
  plan=$(md_section "$body" 'plan review')
  has_text "$plan" || lud_refuse "the PR body has no non-empty \"Plan review:\" section (ludicrous keeps /autoplan on every card: write '/autoplan: <clean|narrowed|revised> — <run URL or run <id>>')"
  # Records OR the fallback, never both: a section claiming a run and a failed
  # run at once is not a record of either (codex review r1 of #632). On a refusal
  # the line quoted is the record attempt's.
  review_record "$plan" "$REC_PLAN" || { pbad=$REC_BAD; review_record "$plan" "$REC_FALLBACK"; } \
    || lud_refuse "the \"Plan review:\" section is not a run record ('$(printf '%s' "$pbad" | cut -c1-80)'): every line reads '/autoplan: <clean|narrowed|revised> — <run URL or run <id>>', or on a tool fault 'ENTRY-SKILL FALLBACK: /autoplan unavailable — <link>' (patterns/ludicrous-mode.md §\"What the gate accepts\")"
  ui_scan
  [ -n "$UI_HIT" ] || return 0
  dsec=$(md_section "$body" 'design review')
  review_record "$dsec" "$REC_DESIGN" \
    || lud_refuse "the diff touches UI and the \"Design review:\" section is not a run record ('$(printf '%s' "$REC_BAD" | cut -c1-80)'): every line reads '/design-review: clean — <run URL or run <id>>', a run on the final UI (\"No UI surface\" is for a diff with no UI file). UI:$UI_HIT"
  lud_ui_test "$body" "$UI_HIT"
}
ludicrous_path() {
  local ntok=0 tok sid dout drc dmode dsrc dauth body owed head lout mhv=0
  # (a) one bare squash merge, optionally pinned to the head this gate checked
  #     with --match-head-commit (LCX 1.8b): GitHub then refuses the merge if
  #     the head moves after the gate clears. Its value was already compared to
  #     HEAD_SHA, whole, before §3; a mismatch never reaches this line.
  [ "$INV_KIND" = P ] || lud_refuse "the merge is a direct REST call, not 'gh pr merge $PR_ARG --squash'"
  [ "$ADMIN" = 0 ] || lud_refuse "--admin is never part of a ludicrous merge: it waives the review, it bypasses nothing else"
  for tok in "${TOKS[@]+"${TOKS[@]}"}"; do
    if [ "$mhv" = 1 ]; then mhv=0; continue; fi   # the value of --match-head-commit
    [ -n "$tok" ] || continue
    case $tok in
      --match-head-commit) mhv=1; continue ;;
      --match-head-commit=*) continue ;;
    esac
    ntok=$((ntok + 1))
    case $tok in
      --squash) ;;
      "$POS_TOK") printf '%s' "$tok" | grep -Eq '^[0-9]+$' || lud_refuse "the PR is named by '$tok', not by its number" ;;
      *) lud_refuse "'$tok' is not part of a bare ludicrous merge — run exactly: gh pr merge $PR_ARG --squash [--match-head-commit <head>]" ;;
    esac
  done
  [ "$ntok" = 2 ] && printf '%s\n' "${TOKS[@]}" | grep -qx -- '--squash' \
    || lud_refuse "the command is not exactly: gh pr merge $PR_ARG --squash [--match-head-commit <head>]"
  # (b) a valid ludicrous declaration, today
  sid=$(hook_json_top "$RAW" session_id 2>/dev/null) || sid=''
  dout=$(bash "$HOOK_DIR/declaration.sh" check --session "$sid" --dir "$PROJ" 2>&1); drc=$?
  # Same contract as condition 1: rc 0 must come with a `declared=yes` line.
  if [ "$drc" -eq 0 ] && ! printf '%s\n' "$dout" | grep -qx 'declared=yes'; then
    drc=3; dout="reason=declaration.sh exited 0 without a 'declared=yes' line — treated as not declared
$dout"
  fi
  dmode=$(printf '%s\n' "$dout" | sed -n 's/^mode=//p' | head -1)
  dsrc=$(printf '%s\n' "$dout" | sed -n 's/^source=//p' | head -1)
  dauth=$(printf '%s\n' "$dout" | sed -n 's/^authority=//p' | head -1)
  if [ "$drc" -ne 0 ]; then
    lud_refuse "this session holds no valid declaration: $(printf '%s\n' "$dout" | sed -n 's/^reason=//p' | head -1)"
  fi
  [ "$dmode" = ludicrous ] || lud_refuse "this session is declared '$dmode', not 'ludicrous' — only '@declare ludicrous' waives the review"
  # (c) + (d) the body says what review is owed, and how the human tests it
  body=$(gh pr view "$PR_ARG" --json body -q .body 2>/dev/null) || lud_refuse "the PR body could not be read"
  owed=$(md_section "$body" 'review owed')
  has_text "$owed" || lud_refuse "the PR body has no non-empty \"Review owed:\" section (what the review sweep must do for this PR)"
  lud_ui_test "$body"
  # (d2) the two reviews ludicrous keeps are recorded (#626), and on a UI diff
  #      the UI-test section itself, not "No UI surface" (#630)
  lud_review_records "$body"
  # (e) CI green on its own
  [ "${CI_GREEN:-0}" = 1 ] || lud_refuse "CI is not green on its own: green CI REPLACES the review here, so no reported checks, a ci-waiver, or an unreadable check list does not count"
  # (f) no trip-wire, whoever declared
  tw_scan
  if [ -n "$TW_HIT" ]; then
    cat >&2 <<EOF
BLOCKED — needs you: trip-wire.
PR $PR_ARG is a [ludicrous] PR, and a waived review never reaches a stop-and-ask
diff (DOCTRINE §6, #495), whoever declared. It touches:$TW_HIT
Report this to the human as: "needs you: trip-wire". It merges only with its
review: run /codex-review and post the CODEX-VERDICT, then merge.
EOF
    trap - EXIT; exit 2
  fi
  # (g) ledger the debt, or refuse
  # The head read before §3 and validated there (a failed read refused), so the
  # debt is never ledgered against an empty head (LCX 1.8a). It is re-read first:
  # green CI stands in for the review here, so CI read about one commit must not
  # ledger, or merge, another (LCX 1.8b).
  # AUTH-CRITICAL first (#654): a waived review is never the deep security review,
  # so an auth-critical ludicrous PR refuses before any debt is ledgered.
  need_fns auth_critical_check sec_review_on_head route_trusted trusted_prepare trusted_materialize
  auth_critical_check
  head_recheck
  head=$HEAD_SHA
  lout=$(bash "$HOOK_DIR/declaration.sh" ledger-add --pr "$PR_ARG" --dir "$PROJ" --session "$sid" \
           --authority "$dauth" --head "$head" --owed "$(printf '%s' "$owed" | tr '\n' ' ' | cut -c1-500)" 2>&1) \
    || lud_refuse "the review debt could not be ledgered ($lout), and an unledgered ludicrous merge is a review nobody will ever run"
  echo "[admin-merge-gate] §14 DEVIATION — LUDICROUS MERGE: PR $PR_ARG merges with its review SKIPPED under a '$dsrc' ludicrous declaration (authority $dauth, $TODAY), green CI in place of the CODEX-VERDICT. Review owed: $(printf '%s' "$owed" | tr '\n' ' ' | cut -c1-200). Ledgered for the review sweep (bash .claude/hooks/declaration.sh sweep). Record this line in the merge's §14 file." >&2
  LUDICROUS_OK=1
}

# ---- AUTH-CRITICAL: ONE deep security review on the final head (#638 §2) -------
# DEFINED HERE, ABOVE §4, BECAUSE IT IS CALLED FROM §4. Its first cut sat below
# its call site: bash answered "command not found" (rc 127), this script does not
# run under errexit, and every AUTH-CRITICAL PR merged with no security review.
# evidence-gate.test.sh caught it; a function a gate calls is defined before §4.
# route-from-diff 1.5 marks the narrow AUTH-CRITICAL class (session/token
# handling, the auth gate/proxy/middleware, RBAC/permission logic, crypto/
# hashing/secrets handling, RLS / SECURITY DEFINER), from the PR's paths and,
# for RLS and SECURITY DEFINER, the added lines of its .sql files. For that class
# a CODEX-VERDICT must also carry `security_review: <effort>` at xhigh or above:
# codex-review.js 1.4 runs the security pass, PIPED (never `/codex challenge`,
# which fails in the Windows sandbox, openai/codex#35871), only on a head whose
# main pass came back clean, so it runs once per final head, never per round.
# The class is read with the BASE's rules (route_trusted, #639): a PR cannot
# drop the row that would have owed it a review. Every failure to decide owes
# the review: no file list, no diff, no trusted rules, a router failure, or an
# answer with no auth_critical field (a router older than 1.5).
# CALLED ON EVERY MERGE PATH (#654): the CODEX-VERDICT path, the REVIEW-VERDICT
# path, the no-verdict rigor:none path and the ludicrous path. 1.17 called it only
# inside the CODEX-VERDICT branch, so an AUTH-CRITICAL file whose ordinary route
# owes no codex pass (components/SessionProvider.tsx) merged on a clean
# REVIEW-VERDICT, or on no verdict at all, with no security review. AC_DONE=1
# once it has passed, so a path that called it early is not read twice.
AC_DONE=0
# ---- STRICT CARRY (1.19, LCX 2.0g, #664) --------------------------------------
# The order Charles set on 2026-11-10: /codex-review on the LOCAL branch first,
# then merge the base in, push, open the PR, post the saved block, and merge
# after CI. When the base moved in between, the head the PR carries is a merge
# of the base into the reviewed commit, so the review is on the commit BEFORE
# the head. The main verdict already carries across that off the evidence path
# (no_delta_carry, LC-8). The evidence path's item (4) did not carry at all.
# strict_carry is its carry, for the MAIN verdict only. The AUTH-CRITICAL
# security review NEVER carries (sec_review_on_head; Charles, 2026-11-11, after
# codex r6 on #689): a PR that owes one needs a fresh run on its final head.
# strict_carry holds when:
#   (1) no_delta_carry holds: the PR's own diff is unchanged (byte or patch-id,
#       with every pure-update condition that rule already enforces), and the
#       base delta changed none of the gate's routing rules (rules_unmoved);
#   (2) what the head picked up from the base, every path changed between
#       merge-base(base, reviewed) and merge-base(base, head) with both sides of
#       every rename, touches NONE of the PR's files (LMZ's condition, #664);
#   (3) that picked-up delta is itself NOT AUTH-CRITICAL, judged by the PR
#       base's trusted router (#639) with the delta's diff as ROUTE_DIFF_FILE,
#       so base auth code changing under reviewed auth code still re-reviews.
# Every failure to decide is no carry: a merge-base that does not resolve, an
# old merge-base that is not an ancestor of the new one, a path git had to
# quote, a file list that cannot be read, unread trusted rules, or a router
# answer that is not a literal "auth_critical":false. SC_WHY says which.
SC_WHY=''
strict_carry() {
  local reviewed="$1" head="$2" mo mn delta files hit df aj
  SC_WHY=''
  if ! no_delta_carry "$reviewed" "$head"; then SC_WHY=${ND_WHY:-"the PR's own diff changed between the two commits (the no-delta carry does not hold)"}; return 1; fi
  # ONLY a clean merge of the base carries (codex r2 of the 2.0g local review):
  # the byte rule alone also takes a rebased or cherry-picked copy.
  pure_merge_update "$reviewed" "$head" "$ND_BASE" || { SC_WHY="the head is not the reviewed commit plus clean merges of $ND_BASE (a rebase, amend, cherry-pick, hand-resolved conflict or extra commit)"; return 1; }
  if ! mo=$(git -C "$PROJ" merge-base "origin/$ND_BASE" "$reviewed" 2>/dev/null) || [ -z "$mo" ] \
     || ! mn=$(git -C "$PROJ" merge-base "origin/$ND_BASE" "$head" 2>/dev/null) || [ -z "$mn" ]; then
    SC_WHY="the merge-bases with origin/$ND_BASE could not be read"; return 1
  fi
  git -C "$PROJ" merge-base --is-ancestor "$mo" "$mn" 2>/dev/null || { SC_WHY="the reviewed commit's merge-base is not an ancestor of the head's"; return 1; }
  # Submodules PINNED visible, as in no_delta_carry (codex r2 of the 2.0g local
  # review, verified High): diff.ignoreSubmodules=all would hide a gitlink move.
  if ! delta=$(git -C "$PROJ" -c core.quotepath=off diff --name-only --no-renames --no-ext-diff --ignore-submodules=none "$mo" "$mn" -- 2>/dev/null); then
    SC_WHY="the paths the head picked up from $ND_BASE could not be listed"; return 1
  fi
  case $'\n'"$delta" in *$'\n"'*) SC_WHY="a path the head picked up from $ND_BASE is one git had to quote, so it cannot be compared"; return 1 ;; esac
  [ -n "$delta" ] || return 0
  files=$(pr_changed_paths "$PR_ARG") || files=''
  [ -n "$files" ] || { SC_WHY="the PR's changed files could not be listed"; return 1; }
  hit=$(printf '%s\n' "$delta" | awk 'NR == FNR { if ($0 != "") pr[$0] = 1; next } ($0 in pr)' <(printf '%s\n' "$files") - | head -3 | tr '\n' ' ')
  [ -z "$hit" ] || { SC_WHY="what the head picked up from $ND_BASE touches the PR's own files: $hit"; return 1; }
  trusted_prepare
  [ "$TRUSTED_OK" = 1 ] || { SC_WHY="the routing rules at the PR base could not be read: $TRUSTED_WHY"; return 1; }
  df=$(mktemp 2>/dev/null) || { SC_WHY="a temp file could not be made"; return 1; }
  # --text: a `-diff` attribute must not hide an added SECURITY DEFINER / RLS line
  # from the router's content rule (codex r3 of the 2.0g review, verified High).
  # --no-renames: an exact rename prints only "rename from/to", so a SECURITY
  # DEFINER file moved into an applied directory showed the router no content
  # (codex r6 on #689, verified High). As delete + add, every line is seen.
  if ! git -C "$PROJ" diff -U3 --text --no-renames --no-color --no-ext-diff --no-textconv --ignore-submodules=none --submodule=short "$mo" "$mn" -- > "$df" 2>/dev/null; then
    rm -f "$df"; SC_WHY="the diff the head picked up from $ND_BASE could not be read"; return 1
  fi
  aj=$(printf '%s\n' "$delta" | ROUTE_DIFF_FILE="$df" route_trusted 2>/dev/null) || aj=''
  rm -f "$df"
  # PARSED, not substring-matched (codex advisory on the 2.0g local review): an
  # answer holding several records, or both values, is not a "false". Exactly
  # ONE JSON object, unresolved not true, auth_critical the literal false.
  case $(printf '%s' "$aj" | jq -rs 'if length != 1 or (.[0] | type) != "object" then "ambiguous"
      elif .[0].unresolved == true then "unresolved"
      elif .[0].auth_critical == false then "false"
      elif .[0].auth_critical == true then "true" else "none" end' 2>/dev/null | tr -d '\r') in
    false) return 0 ;;
    true) SC_WHY="what the head picked up from $ND_BASE is itself AUTH-CRITICAL"; return 1 ;;
    unresolved) SC_WHY="the base router could not resolve what the head picked up from $ND_BASE"; return 1 ;;
  esac
  SC_WHY="the base router gave no single AUTH-CRITICAL answer for what the head picked up from $ND_BASE"; return 1
}
# sec_review_on_head — 0 when the NEWEST counted block (a writer's, LCX 1.8a) on
# the head that SPEAKS TO SECURITY is a PASS whose security_review is xhigh or
# above. A block speaks to security when it carries a security_review other than
# none, PASS or BLOCK: the security pass ran and this is its outcome. A block
# without one (a REVIEW-VERDICT, a main-pass BLOCK, a codex run that did not run)
# is the main verdict's business, which select_verdict rules on, so it never
# erases an xhigh review of the same head. NEWEST WINS (codex r7 on #660): the
# first cut returned on ANY xhigh PASS, so an old PASS outlived a newer security
# pass of the same head that found a High. Else 1, with SR_SEEN the effort that
# newest block claims and SR_OTHER a commit that DOES carry such a PASS (for the
# message: a stale one).
# NEVER CARRIED (1.19, #664; Charles 2026-11-11, "Drop carry"): a security
# review counts only on the exact head. The local review's strict carry for it
# was cut after codex r6 on #689: a base change outside the auth paths (a helper
# the reviewed auth code calls) can change what that code does, and no rule over
# paths can see it. Only a review of the final head does.
sec_review_on_head() {
  local i e s v last=-1
  SR_SEEN=''; SR_OTHER=''
  # ON THE EVIDENCE PATH only the deciding CODEX-VERDICT counts (codex r1 on #660):
  # evidence_check proves provenance (executor, run id, exact shape) for $CBLOCK
  # alone, so an older hand-typed block on the same head would attest a security
  # review no executor ran. Off it, a writer could already hand-type the deciding
  # block itself, so any counted block is no weaker.
  if [ "${EVIDENCE_PATH:-0}" = 1 ]; then
    e=$(lc "$(printf '%s\n' "$CBLOCK" | sed -nE 's/^[[:space:]]*security_review:[[:space:]]*([A-Za-z]+).*/\1/p' | head -1)")
    s=$(lc "$(printf '%s\n' "$CBLOCK" | sed -nE 's/^[[:space:]]*targetSHA:[[:space:]]*([0-9A-Fa-f]+)[[:space:]]*$/\1/p' | head -1)")
    v=$(printf '%s\n' "$CBLOCK" | sed -nE 's/^[[:space:]]*verdict:[[:space:]]*([A-Za-z]+).*/\1/p' | head -1)
    if [ -n "$s" ] && [ "$s" = "$(lc "$HEAD_SHA")" ] && [ "$v" = PASS ]; then
      [ "$(effort_rank "$e")" -ge "$(effort_rank xhigh)" ] && return 0
      SR_SEEN=$e
    elif [ "$v" = PASS ] && [ "$(effort_rank "$e")" -ge "$(effort_rank xhigh)" ]; then
      SR_OTHER=$s
    fi
    return 1
  fi
  for ((i = 0; i < ${#T_TYPE[@]}; i++)); do
    e=$(lc "$(printf '%s' "${T_BLK[$i]}" | tr '\034' '\n' | sed -nE 's/^[[:space:]]*security_review:[[:space:]]*([A-Za-z]+).*/\1/p' | head -1)")
    if [ "${T_SHA[$i]}" = "$HEAD_SHA" ]; then
      if [ -n "$e" ] && [ "$e" != none ]; then last=$i; fi
    elif [ "${T_VER[$i]}" = PASS ] && [ "$(effort_rank "$e")" -ge "$(effort_rank xhigh)" ]; then
      # a PASS on ANOTHER head only: a BLOCK's review is no stale review (codex r3 on #660)
      SR_OTHER=${T_SHA[$i]}
    fi
  done
  [ "$last" -ge 0 ] || return 1
  e=$(lc "$(printf '%s' "${T_BLK[$last]}" | tr '\034' '\n' | sed -nE 's/^[[:space:]]*security_review:[[:space:]]*([A-Za-z]+).*/\1/p' | head -1)")
  SR_SEEN=$e
  [ "${T_VER[$last]}" = PASS ] && [ "$(effort_rank "$e")" -ge "$(effort_rank xhigh)" ] && return 0
  return 1
}
# rename_content <diff> — RENAMES HIDE CONTENT (1.19, #664, codex r6 on #689,
# verified High). GitHub's diff, like git's default, prints an exact rename or copy
# as "rename from / rename to" and no lines, so a SECURITY DEFINER .sql moved into
# an applied directory showed the router's content rule nothing. For every path
# such a header names, this prints the hardened --no-renames diff of
# merge-base(PR base, head)..head, so each moved file is seen as a delete plus a
# whole-file add. Empty output: no rename. Status 1: a rename whose content cannot
# be read locally (a quoted path, a head that cannot be fetched, no merge-base),
# which the caller treats as "cannot be ruled out". --literal-pathspecs: a path
# is a path, never pathspec magic.
# ATTRIBUTES HIDE CONTENT TOO (codex on the main port of #689, verified High):
# GitHub's diff honours the head's own .gitattributes, so an ordinary added or
# modified file under `*.sql -diff` prints "Binary files ... differ" and no lines.
# Any such line means the WHOLE diff of merge-base..head is printed again with
# every attribute source neutralised (`git --attr-source=<empty tree>` and
# core.attributesFile=/dev/null) and WITHOUT --text: a `-diff` text file prints
# its lines, while a real binary (a NUL byte) stays "Binary files ... differ", so
# no raw bytes reach the router (the fix-only check on cbc177d, a verified High:
# --text put every PNG's bytes in). No path parsing: "a/x and b/y" is ambiguous
# when a name holds " and ". It covers every rename as well. A git without
# --attr-source (older than 2.40) cannot neutralise them: status 1, fail closed.
# Left: $GIT_DIR/info/attributes still applies; it is local, never the PR's.
GATE_EMPTY_TREE=4b825dc642cb6eb9a060e54bf8d69288fbee4904
rename_content() {
  local rn mb bin=0
  local -a rp
  rn=$(printf '%s\n' "$1" | sed -nE 's/^(rename|copy) (from|to) //p')
  case $'\n'"$1" in *$'\nBinary files '*) bin=1 ;; esac
  [ -n "$rn" ] || [ "$bin" = 1 ] || return 0
  [ "$bin" = 1 ] || case $'\n'"$rn" in *$'\n"'*) return 1 ;; esac
  git -C "$PROJ" cat-file -e "${HEAD_SHA}^{commit}" 2>/dev/null \
    || git -C "$PROJ" fetch -q --no-tags origin "$HEAD_SHA" >/dev/null 2>&1
  git -C "$PROJ" cat-file -e "${HEAD_SHA}^{commit}" 2>/dev/null || return 1
  mb=$(git -C "$PROJ" merge-base "$TRUSTED_SHA" "$HEAD_SHA" 2>/dev/null) && [ -n "$mb" ] || return 1
  if [ "$bin" = 1 ]; then
    git -C "$PROJ" --attr-source="$GATE_EMPTY_TREE" -c core.attributesFile=/dev/null \
      diff --quiet "$GATE_EMPTY_TREE" "$GATE_EMPTY_TREE" >/dev/null 2>&1 || return 1
    git -C "$PROJ" --attr-source="$GATE_EMPTY_TREE" -c core.attributesFile=/dev/null \
      diff -U3 --no-renames --no-color --no-ext-diff --no-textconv \
      --ignore-submodules=none --submodule=short "$mb" "$HEAD_SHA" 2>/dev/null
    return
  fi
  mapfile -t rp <<< "$rn"
  git --literal-pathspecs -C "$PROJ" diff -U3 --text --no-renames --no-color --no-ext-diff --no-textconv \
    --ignore-submodules=none --submodule=short "$mb" "$HEAD_SHA" -- "${rp[@]}" 2>/dev/null
}
auth_critical_check() {
  local files diff_f diff_t rn_t aj why='' ac sr
  [ "$AC_DONE" = 1 ] && return 0
  # Class vend (1.28): canon's own blobs, reviewed in canon. No security pass owed.
  [ "${VEND_CLASS:-}" = 1 ] && { AC_DONE=1; return 0; }
  AC_FILES=''
  files=$(pr_changed_paths "$PR_ARG") || files=''
  if [ -z "$files" ]; then why="its changed files could not be listed"
  elif ! gh_call pr diff "$PR_ARG"; then why="its diff could not be read (gh pr diff, exit $GH_RC), so SECURITY DEFINER / RLS lines cannot be ruled out"
  else
    # Kept BEFORE trusted_prepare, whose own gh_call overwrites GH_OUT: the first
    # cut wrote the base sha to the diff file and the content rule saw nothing.
    diff_t=$GH_OUT
    trusted_prepare
    if [ "$TRUSTED_OK" != 1 ]; then why="the routing rules at the PR base could not be read: $TRUSTED_WHY"
    elif ! rn_t=$(rename_content "$diff_t"); then why="its diff renames or copies a file whose content could not be read locally at the head $HEAD_SHA, so SECURITY DEFINER / RLS lines in the moved or attribute-hidden file cannot be ruled out (a 'Binary files ... differ' line counts, and reading it needs git >= 2.40 for --attr-source)"
    elif ! diff_f=$(mktemp 2>/dev/null) || ! { printf '%s\n' "$diff_t"; [ -z "$rn_t" ] || printf '%s\n' "$rn_t"; } > "$diff_f"; then why="the diff could not be written to a temp file"
    else
      aj=$(printf '%s\n' "$files" | ROUTE_DIFF_FILE="$diff_f" route_trusted 2>/dev/null) || why="the base router failed on its files"
      rm -f "$diff_f"
      if [ -z "$why" ]; then
        case $aj in
          *'"unresolved":true'*) why="the base router could not resolve its files" ;;
          *'"auth_critical":false'*) AC_DONE=1; return 0 ;;
          *'"auth_critical":true'*) AC_FILES=$(printf '%s' "$aj" | sed -nE 's/.*"auth_critical_files":\[([^]]*)\].*/\1/p' | tr -d '"' | sed 's/,/, /g') ;;
          *) why="the base router (older than route-from-diff 1.5?) does not report the AUTH-CRITICAL class" ;;
        esac
      fi
    fi
  fi
  # ON THE EVIDENCE PATH an underivable class refuses outright (codex r6 on #643;
  # the conductor's option C): no merge without the human proceeds unpinned.
  if [ -n "$why" ] && [ "${EVIDENCE_PATH:-0}" = 1 ]; then
    echo "BLOCKED — needs Charles: route underivable. PR $PR_ARG's AUTH-CRITICAL class cannot be derived ($why), so the evidence path cannot pin its security review to the head, and fails closed (#639's rule). Report this to your conductor as: \"needs Charles: route underivable — PR $PR_ARG\"." >&2
    exit 2
  fi
  # ON THE FINAL HEAD, exactly (codex r5 on #643; DOCTRINE §6 "once per PR, on the
  # final head"): the security review is never carried across a branch update the
  # way the main verdict is (LC-8), because base code merged in can change what the
  # auth code under review does. 1.19 (#664) briefly carried it under strict_carry;
  # Charles dropped that on 2026-11-11 (codex r6 on #689). PINNED ALWAYS (#654): 1.17 left it unpinned when
  # the class could not be derived, so a gh or trusted-read failure turned an old
  # head's security review into a pass for the new one. Read from EVERY counted
  # block, not only the deciding CODEX-VERDICT (#654): this check runs on the
  # REVIEW-VERDICT path too, where no codex block decides.
  sec_review_on_head && { AC_DONE=1; return 0; }
  sr=$SR_SEEN
  if [ -n "$SR_OTHER" ]; then
    cat >&2 <<EOF
BLOCKED: PR $PR_ARG is AUTH-CRITICAL, and its security review covers $SR_OTHER, not the
head $HEAD_SHA. The main verdict may carry across a pure branch update (LC-8); the
deep security review does not (#638 §2: once per PR, on the FINAL head). Re-run
/codex-review on the head.
EOF
    exit 2
  fi
  if [ -n "$why" ]; then ac="cannot be ruled out: $why"; else ac="AUTH-CRITICAL files: $AC_FILES"; fi
  cat >&2 <<EOF
BLOCKED: PR $PR_ARG is AUTH-CRITICAL and no verdict on it records a deep security
review of its head $HEAD_SHA (#638 §2).
  $ac
  CLAIMED by its verdict blocks on that head: security_review: ${sr:-<absent>}  (needs xhigh or above, in a PASS)
Re-run /codex-review (1.4 or later) on the final head: when the main pass comes
back clean on an AUTH-CRITICAL diff it runs ONE security-focused codex pass at
xhigh, piped, and stamps 'security_review: xhigh' into the block it emits.
EOF
  exit 2
}

# ---- 4. Review verdict: CLAIMED gates vs DERIVED requirement (RA-03, #101) ----
# The old check was `grep -Eiq 'verdict|MUST_FIX|…'` — presence of a keyword in
# ANY comment. That is exactly as strong as the artifact's honesty and no
# stronger: lettuce-budget PR #137 skipped a mandatory SCHEMA review, posted a
# hand-written "Verdict: PASS", and the grep waved it through (OBS-082). This
# version DERIVES the requirement from the diff (route-from-diff.sh, RA-01) and
# COMPARES it against a machine-readable block the review workflow emits into the
# comment. A prose verdict no longer satisfies; a review of stale code no longer
# satisfies; claiming less rigor than the diff demands no longer satisfies.
#
# Fail-open contract (issue #101), MADE PRECISE (LCX 1.8a): fail OPEN only when gh
# is NOT INSTALLED (the guard before §3), NEVER because a gh call failed and never
# on evidence of a mismatch. This section used to start
#   COMMENTS=$(gh pr view … --json comments … 2>/dev/null || echo "__GH_ERR__")
#   if [ "$COMMENTS" != "__GH_ERR__" ]; then …all of §4…; fi
# with no else, so ONE 502 or rate limit skipped every verdict check below, and so
# did a PR comment whose whole body was that sentinel. §4 now always runs, and the
# two reads it rests on refuse when they fail.
#
# THE HEAD: HEAD_SHA, read once BEFORE §3 (LCX 1.8b; see "THE HEAD, READ FIRST").
# Both stale-review guards compare against it, and each used to fetch it
# `|| echo ""` and SKIP the guard when it came back empty (LCX 1.8a).

# THE COMMENTS, WITH THEIR AUTHORS. One output line per BODY LINE, tagged with the
# comment's index, its author and that author's association with the repository:
#   <index> TAB <login> TAB <authorAssociation> TAB <the line, @tsv-escaped>
# @tsv escapes a tab, CR, newline and backslash inside a value, so the line is one
# field and no body text can forge another comment's author. Blocks are parsed
# per COMMENT: an opener in one comment no longer runs on into the next.
gh_call pr view "$PR_ARG" --json comments -q '.comments | to_entries[] | .key as $i | .value | (.author.login // "") as $a | (.authorAssociation // "") as $s | (.body // "") | split("\n")[] | [$i, $a, $s, .] | @tsv'
[ "$GH_RC" -eq 0 ] || gh_fail "its comments (gh pr view --json comments), where the review verdict is posted"
COMMENT_LINES=$GH_OUT

# Every verdict block, in comment order, one record each (empty fields as `-`):
#   <R|C> TAB <login> TAB <association> TAB <targetSHA> TAB <verdict> TAB <comment index> TAB <block, lines joined by \034>
# The targetSHA and verdict here only CHOOSE which block decides (below); the
# chosen block is then parsed by the same per-field reads as always. A tab inside
# a block line becomes a space: the field reads treat both as [[:space:]].
VERDICT_RECORDS=$(printf '%s\n' "$COMMENT_LINES" | awk -F'\t' '
  # Undo @tsv: split on escaped backslashes, then only \n \t \r escapes remain.
  function unesc(s,   n, P, i, o) {
    n = split(s, P, /\\\\/); o = ""
    for (i = 1; i <= n; i++) {
      gsub(/\\n/, "\n", P[i]); gsub(/\\t/, "\t", P[i]); gsub(/\\r/, "\r", P[i])
      o = o (i > 1 ? "\\" : "") P[i]
    }
    return o
  }
  function d(x) { return x == "" ? "-" : x }
  { sub(/\r$/, "") }
  NF < 4 { next }
  $1 != cur { cur = $1; inb = 0 }
  {
    line = unesc($4)
    if (line ~ /<!-- REVIEW-VERDICT([[:space:]]|$)/) { inb = 1; typ = "R"; buf = ""; sha = ""; ver = "" }
    else if (line ~ /<!-- CODEX-VERDICT([[:space:]]|$)/) { inb = 1; typ = "C"; buf = ""; sha = ""; ver = "" }
    if (!inb) next
    l2 = line; gsub(/\t/, " ", l2); buf = buf l2 "\034"
    if (sha == "" && line ~ /^[[:space:]]*targetSHA:[[:space:]]*[0-9a-fA-F]/) {
      v = line; sub(/^[[:space:]]*targetSHA:[[:space:]]*/, "", v); match(v, /^[0-9a-fA-F]+/); sha = tolower(substr(v, 1, RLENGTH)) }
    if (ver == "" && line ~ /^[[:space:]]*verdict:[[:space:]]*[A-Za-z]/) {
      v = line; sub(/^[[:space:]]*verdict:[[:space:]]*/, "", v); match(v, /^[A-Za-z]+/); ver = substr(v, 1, RLENGTH) }
    if (line ~ /-->/) { inb = 0; printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\n", typ, d($2), d($3), d(sha), d(ver), $1, buf }
  }')

# ONLY A BLOCK FROM SOMEONE WHO CAN PUSH HERE COUNTS (LCX 1.8a). Any account can
# comment on a PR, and every block used to count, so a stranger's well-formed PASS
# was as good as the reviewer's. A block counts when its author is associated with
# the repository (OWNER, MEMBER or COLLABORATOR, from the same read) AND GitHub
# reports that account's permission on it as admin, maintain or write. Any other
# author is ignored without a lookup, so a stranger cannot make the gate depend on
# a call about them. A lookup that FAILS refuses (gh_fail): an author we could not
# check is not an author we checked. Bot and app accounts (a login with `[bot]`)
# never count; no verdict producer posts as one.
AUTH_OK=' '; AUTH_NO=' '
author_trusted() { # author_trusted <login> <association> -> 0 counts, 1 ignored
  case $2 in OWNER|MEMBER|COLLABORATOR) ;; *) return 1 ;; esac
  case $1 in ''|-|-*|*[!A-Za-z0-9-]*) return 1 ;; esac
  case $AUTH_OK in *" $1 "*) return 0 ;; esac
  case $AUTH_NO in *" $1 "*) return 1 ;; esac
  gh_call api "repos/{owner}/{repo}/collaborators/$1/permission" --jq .permission
  [ "$GH_RC" -eq 0 ] || gh_fail "the repository permission of '$1', who posted a review verdict block (gh api …/collaborators/$1/permission)"
  case $(printf '%s' "$GH_OUT" | tr -d '\r\n') in
    admin|maintain|write) AUTH_OK="$AUTH_OK$1 "; return 0 ;;
  esac
  AUTH_NO="$AUTH_NO$1 "; return 1
}
T_TYPE=(); T_SHA=(); T_VER=(); T_BLK=(); T_IDX=(); IGNORED=''
while IFS="$(printf '\t')" read -r _vt _vlogin _vassoc _vsha _vver _vidx _vblk; do
  [ -n "$_vt" ] || continue
  if author_trusted "$_vlogin" "$_vassoc"; then
    T_TYPE+=("$_vt"); T_SHA+=("$_vsha"); T_VER+=("$_vver"); T_BLK+=("$_vblk"); T_IDX+=("$_vidx")
  else
    IGNORED="$IGNORED $_vlogin($_vassoc)"
  fi
done <<EOF
$VERDICT_RECORDS
EOF
if [ -n "$IGNORED" ]; then
  echo "[admin-merge-gate] IGNORED verdict block(s) on PR $PR_ARG from author(s) without write access:$IGNORED. Only a block posted by an account that can push to this repository counts (LCX 1.8a)." >&2
fi

# WHICH BLOCK DECIDES (LCX 1.8a). It used to be "the last REVIEW-VERDICT if there
# is one, else the last CODEX-VERDICT", so an OLD adversarial block beat a NEWER
# codex block on the current head and the merge was refused as stale. Now:
#   (a) a block whose targetSHA IS the head beats any block about another commit,
#      and among those the NEWEST REVIEW-VERDICT decides if there is one, else
#      the newest CODEX-VERDICT. For the same code the REVIEW-VERDICT is the
#      stronger artifact (canon: it is always accepted), so a codex block never
#      overrules it, a PASS or an honest BLOCK; re-running the adversarial
#      review is what supersedes one;
#   (b) if none targets the head, the newest counted block decides (and its own
#      stale / no-delta-carry check below rules on it);
#   (c) when the route needs the adversarial review, or the requirement could not
#      be read, and a REVIEW-VERDICT exists, only REVIEW-VERDICTs are candidates
#      (a codex block cannot stand in for the review the route selected).
# Sets VBLOCK (the deciding REVIEW-VERDICT) or CBLOCK (the deciding CODEX-VERDICT).
select_verdict() {
  local i n=${#T_TYPE[@]} only='' pick=-1 t
  VBLOCK=''; CBLOCK=''; PICK_IDX=''
  if [ "${REQUIRED:-}" = review-adversarial ] || [ -n "${REQ_HARD:-}" ]; then
    for ((i = 0; i < n; i++)); do [ "${T_TYPE[$i]}" = R ] && only=R; done
  fi
  for t in R C; do
    [ -n "$only" ] && [ "$t" != "$only" ] && continue
    for ((i = 0; i < n; i++)); do
      [ "${T_TYPE[$i]}" = "$t" ] && [ "${T_SHA[$i]}" = "$HEAD_SHA" ] && pick=$i
    done
    [ "$pick" -ge 0 ] && break
  done
  if [ "$pick" -lt 0 ]; then
    for ((i = 0; i < n; i++)); do
      [ -n "$only" ] && [ "${T_TYPE[$i]}" != "$only" ] && continue
      pick=$i
    done
  fi
  [ "$pick" -ge 0 ] || return 0
  PICK_IDX=${T_IDX[$pick]}
  if [ "${T_TYPE[$pick]}" = R ]; then
    VBLOCK=$(printf '%s' "${T_BLK[$pick]}" | tr '\034' '\n')
  else
    CBLOCK=$(printf '%s' "${T_BLK[$pick]}" | tr '\034' '\n')
  fi
}

# A targetSHA MUST BE A WHOLE COMMIT ID (LCX 1.8a). It was parsed as `[0-9a-fA-F]+`
# and matched as a PREFIX of the head (`"$CLAIMED_SHA"*`), so `targetSHA: d`
# matched every head starting with d, one time in sixteen. Both producers stamp
# the full id (codex-review.js and review-adversarial.js: headRefOid, or
# `git rev-parse --verify …^{commit}`), so nothing legitimate is short: a 40-hex
# (sha1) or 64-hex (sha256) id, compared WHOLE and case-insensitively. Sets
# FULL_SHA to the id lowercased, or refuses. Not run in a $(…): an exit there
# would leave only the subshell.
# ---- ONE FULL ROUND, THEN A FIX-ONLY CHECK (1.20, LCX 2.0k, #420) -----------
# The review loop (Charles, 2026-11-12): ONE full /codex-review round reads the
# whole change; its Critical/High are fixed; a FIX-ONLY check reviews only the
# fix commits (range:<full-round head>..HEAD). A re-read of the whole diff after
# the fixes finds new things every time (AI review is not repeatable), so the
# loop never settled: on liquid-manzana 2 rounds took 11.2 h against 2.9 h for 1.
# codex-review.js 1.9 stamps every block with
#   mode: full | fix-only    reviewed-from: <commit the reviewed diff starts at>
#   full-run: <the full round's run id, or none>    resolves: <n>
# A block without a mode predates 1.9 and reads as a full round's.
#
# cx_field <block> <name> — a block field's first value, one token, CR dropped.
cx_field() { printf '%s\n' "$1" | tr -d '\r' | sed -nE "s/^[[:space:]]*$2:[[:space:]]*([^[:space:]]+)[[:space:]]*\$/\1/p" | head -1; }
# owner_override <what> — 0 when the HUMAN declared in THIS session today
# (declaration.sh: declared=yes, source=own). The override every gate here
# takes: hands-on classes need it too (hands-on.tsv). An inherited declaration,
# a relayed message or a conductor's say-so is not the owner in this session.
owner_override() {
  local sid out rc
  sid=$(hook_json_top "$RAW" session_id 2>/dev/null) || sid=''
  out=$(bash "$HOOK_DIR/declaration.sh" check --session "$sid" --dir "$PROJ" 2>&1); rc=$?
  [ "$rc" -eq 0 ] && printf '%s\n' "$out" | tr -d '\r' | grep -qx 'declared=yes' \
    && printf '%s\n' "$out" | tr -d '\r' | grep -qx 'source=own' || return 1
  echo "[admin-merge-gate] OWNER OVERRIDE (#420): $1 on PR $PR_ARG, taken on the human's own declaration in this session ($TODAY). Record this line in the merge's §14 file." >&2
  return 0
}
# pr_base_read — the PR's base, read from GITHUB once per run: BMR_BASE (its name)
# and BMR_OID (baseRefOid, the base tip GitHub holds, present locally as a commit).
# 1.32 (#868; fix-only check 5 on #868, a verified High): the first cut cached the
# name in a variable it never cleared and checked against the LOCAL
# refs/remotes/origin/<base>, so a BMR_BASE inherited from the environment, or a
# remote-tracking ref moved by hand, chose what counted as "the base". Both are
# reset here at load, before any check runs, and every #868 check reads the oid
# GitHub reports. Anything unreadable (gh, the oid, the commit not fetched) is 1,
# and every caller treats 1 as fail-closed.
BMR_BASE=''; BMR_OID=''; BMR_READ=0
pr_base_read() {
  if [ "$BMR_READ" != 1 ]; then
    BMR_READ=1
    BMR_BASE=$(gh pr view "$PR_ARG" --json baseRefName -q .baseRefName 2>/dev/null | tr -d '\r\n') || BMR_BASE=''
    BMR_OID=$(lc "$(gh pr view "$PR_ARG" --json baseRefOid -q .baseRefOid 2>/dev/null | tr -d '\r\n')") || BMR_OID=''
    printf '%s' "$BMR_OID" | grep -Eqx '[0-9a-f]{40}|[0-9a-f]{64}' && [ -n "$BMR_BASE" ] \
      && git -C "$PROJ" cat-file -e "$BMR_OID^{commit}" 2>/dev/null || { BMR_BASE=''; BMR_OID=''; }
  fi
  [ -n "$BMR_OID" ]
}
# fixonly_chain — the deciding CODEX-VERDICT is a FIX-ONLY check. It clears only
# as the second half of a chain: a full round's block, by a writer, on this PR,
# whose targetSHA IS the check's reviewed-from and whose run id IS its full-run,
# and the check was asked to confirm at least as many Critical/High as that
# round confirmed (resolves). Whether the check reaches the head is the stale
# guard's question, asked next, exactly as for any block: its targetSHA must be
# the head, or carry to it with the PR's own diff unchanged (LC-8). A check
# whose range starts anywhere else (a fix-only head, a commit nobody reviewed in
# full) refuses: a fix-only check covers the fixes and nothing before them.
fixonly_chain() {
  local from fr res i blk m r crit high fd ad mb anchor=-1
  from=$(lc "$(cx_field "$CBLOCK" reviewed-from)")
  fr=$(cx_field "$CBLOCK" full-run)
  res=$(cx_field "$CBLOCK" resolves)
  if ! printf '%s' "$from" | grep -Eq '^([0-9a-f]{40}|[0-9a-f]{64})$' \
     || ! printf '%s' "$fr" | grep -Eq '^cxr-[0-9a-f]{8,64}$' \
     || ! printf '%s' "$res" | grep -Eq '^[0-9]+$'; then
    cat >&2 <<EOF
BLOCKED: the FIX-ONLY CODEX-VERDICT on PR $PR_ARG is malformed (#420): it needs
'reviewed-from: <the full round's head, whole id>', 'full-run: <that round's run
id>' and 'resolves: <n>', as codex-review.js 1.9 stamps them.
  reviewed-from: ${from:-<absent>}   full-run: ${fr:-<absent>}   resolves: ${res:-<absent>}
EOF
    exit 2
  fi
  if [ "$from" = "$CX_SHA" ]; then
    echo "BLOCKED: the FIX-ONLY CODEX-VERDICT on PR $PR_ARG reviewed an empty range ($from..$CX_SHA): it checked no fix (#420)." >&2
    exit 2
  fi
  for ((i = 0; i < ${#T_TYPE[@]}; i++)); do
    [ "${T_TYPE[$i]}" = C ] && [ "${T_SHA[$i]}" = "$from" ] || continue
    blk=$(printf '%s' "${T_BLK[$i]}" | tr '\034' '\n')
    m=$(cx_field "$blk" mode)
    [ "$m" = full ] || continue   # only a 1.9 full round (it stamps findings-digest)
    # 1.21 (#706; LMZ #859 /codex-review r1, a verified High): a full round where
    # codex did NOT run reviewed nothing, so it anchors nothing. Without this a
    # codex:false round + a trivial commit + a clean fix-only check cleared a
    # head whose own change no review ever read. A BLOCK anchor stays allowed:
    # resolving a BLOCK round is what a fix-only check is for.
    [ "$(cx_field "$blk" codex)" = true ] || continue
    # run_ids's own normalisation (defined with the evidence path, further down)
    r=$(printf '%s\n' "$blk" | tr -d '\r' | sed -nE 's/^[[:space:]]*run:[[:space:]]*([A-Za-z0-9._-]+)[[:space:]]*$/\1/p' | head -1)
    [ "$r" = "$fr" ] && anchor=$i
  done
  if [ "$anchor" -lt 0 ]; then
    cat >&2 <<EOF
BLOCKED: the FIX-ONLY CODEX-VERDICT on PR $PR_ARG does not start at a full round (#420).
  its range starts at (reviewed-from): $from
  the full round it names (full-run):  $fr
No CODEX-VERDICT from a full round in which codex ran (codex: true), posted on
this PR by a writer, has that targetSHA AND that run id. A fix-only check covers
only the commits after a full
round's head, so it counts only chained to that round's block. Post the full
round's block (saved at review time) unchanged, or run the fix-only check from
the full round's head: /codex-review with fullRun:<its run id> and target
range:<its head>..HEAD.
EOF
    exit 2
  fi
  blk=$(printf '%s' "${T_BLK[$anchor]}" | tr '\034' '\n')
  crit=$(printf '%s\n' "$blk" | sed -nE 's/^[[:space:]]*critical:[[:space:]]*([0-9]+).*/\1/p' | head -1)
  high=$(printf '%s\n' "$blk" | sed -nE 's/^[[:space:]]*high:[[:space:]]*([0-9]+).*/\1/p' | head -1)
  if [ -z "$crit" ] || [ -z "$high" ] || [ $((10#$crit + 10#$high)) -gt $((10#$res)) ]; then
    cat >&2 <<EOF
BLOCKED: the FIX-ONLY CODEX-VERDICT on PR $PR_ARG confirms fewer findings than its
full round found (#420).
  full round $fr on $from: critical=${crit:-?} high=${high:-?}
  fix-only check: resolves=$res
Re-run the fix-only check with fullFindings listing every Critical/High the full
round confirmed, so codex checks each one is fixed.
EOF
    exit 2
  fi
  # WHAT, not how many (codex on the 2.0k full round, a verified Critical): the
  # count alone let a fix-only check confirm any N findings, not the round's. Both
  # blocks stamp findings-digest (codex-review.js cxFindingsDigest): the full
  # round over its confirmed and deferred Critical/High, the fix-only check over
  # the fullFindings it was asked to confirm. They must be equal, so the check
  # verified exactly the round's findings. A full round without the field (before
  # it existed) cannot anchor a fix-only check.
  fd=$(cx_field "$CBLOCK" findings-digest); ad=$(cx_field "$blk" findings-digest)
  if [ -z "$fd" ] || [ -z "$ad" ] || [ "$fd" != "$ad" ]; then
    cat >&2 <<EOF
BLOCKED: the FIX-ONLY CODEX-VERDICT on PR $PR_ARG did not check the full round's
findings (#420): its findings-digest is not the full round's.
  full round $fr on $from: findings-digest ${ad:-<absent>}
  fix-only check:          findings-digest ${fd:-<absent>}
Re-run the fix-only check with the full round's fixOnlyArgs, verbatim
(fullRun, fullFindings, target). A full round from before codex-review.js
stamped findings-digest cannot anchor one: run the full round with 1.9.
EOF
    exit 2
  fi
  # 1.32 (#868; fix-only check 2 on #868, a verified High): a codex-review.js 2.6
  # check after a base merge reviewed only <the full-round head with the base merged
  # in>..<head>, leaving out the base's commits up to its `merged-base:`. The executor
  # took that base from its caller, so the gate checks it: on the PR's REAL base
  # branch (origin/<baseRefName>), and not holding the full-round head. A side branch
  # or a PR commit named as base would otherwise leave unreviewed code out. Anything
  # that cannot be read refuses.
  # (the full round on its merged head, a Medium) "does not hold the full-round
  # head" passes on is-ancestor's exit 1 ONLY: 128 (an object missing) is unread,
  # not "no". A shallow clone is refused: its cut history answers "no" falsely.
  mb=$(lc "$(cx_field "$CBLOCK" merged-base)")
  if [ -n "$mb" ]; then
    local holds=0
    if printf '%s' "$mb" | grep -Eqx '[0-9a-f]{40}|[0-9a-f]{64}'; then
      git -C "$PROJ" merge-base --is-ancestor "$from" "$mb" 2>/dev/null || holds=$?
    fi
    if ! printf '%s' "$mb" | grep -Eqx '[0-9a-f]{40}|[0-9a-f]{64}' || ! pr_base_read \
       || [ "$(git -C "$PROJ" rev-parse --is-shallow-repository 2>/dev/null)" != false ] \
       || ! git -C "$PROJ" merge-base --is-ancestor "$mb" "$BMR_OID" 2>/dev/null \
       || [ "$holds" != 1 ]; then
      cat >&2 <<EOF
BLOCKED: the FIX-ONLY CODEX-VERDICT on PR $PR_ARG left out commits that are not on
the PR's base (#868). Its review started from the full-round head with the base
merged in up to merged-base $mb, but that commit is not on the base GitHub reports
(${BMR_BASE:-<unreadable>} at ${BMR_OID:-<unreadable or not fetched>}), or holds the
full-round head $from, or could not be checked. git fetch origin, then re-run the
fix-only check with base: origin/<the PR's base branch>.
EOF
      exit 2
    fi
    echo "[admin-merge-gate] FIX-ONLY CHAIN (#868): the check reviewed the PR's own change after a base merge; its merged base ${mb:0:12} is on $BMR_BASE at ${BMR_OID:0:12} (GitHub's baseRefOid)." >&2
  fi
  echo "[admin-merge-gate] FIX-ONLY CHAIN (#420): full round $fr on $from + a fix-only check on $CX_SHA (resolves $res of critical=$crit high=$high, findings-digest $fd)." >&2
}
# full_round_cap — ONE full round per PR (#420). Counts the distinct heads that
# carry a writer's CODEX-VERDICT stamped 'mode: full', in posting order; a head
# that is only the base merged into the previous one (no_delta_carry: the PR's
# own diff unchanged) re-verifies that round and is not a new one, as in the
# evidence path's cap (#638 §3). A head whose relation cannot be shown counts.
# Blocks without a mode (before codex-review.js 1.9) are not counted: a PR
# already in its second round on the day this vends is not stopped by a rule
# it could not have followed. A second full round refuses unless the owner
# overrides (owner_override). After a full round the next review is a fix-only
# check from its head, whatever moved the head: fixes, or a hand-resolved merge.
# 1.32 (#868; liquid-referrals #386, 2026-12-18): a full round AFTER A BASE MERGE
# re-verifies too (base_merge_reverify). The PR took newer base commits in since
# the previous round (merge-base(base, prev) is a strict ancestor of merge-base(base,
# head)), and the new round reviewed the PR's own diff on that new base: its
# reviewed-from IS merge-base(base, head), i.e. a round over origin/<base>...HEAD.
# Before, #386's fix-only check was refused over the size cap (the range held
# main), its full round on origin/main...HEAD then counted as a second round, and
# only the owner could clear it. #420's protection holds where it matters: a
# second full round on the SAME base (no base merge between) still needs the
# owner, as does one whose range starts anywhere but the new merge-base. Anything
# that cannot be read (the base name, a merge-base, the ancestry) counts as a round.
# ONE PER PR (codex r1 on this PR, a verified High): git cannot show WHEN the base
# moved, only that the head's merge-base advanced. With main already at B2, a PR on
# B0 could merge B1, take a full round, merge B2, take another: each step "advanced"
# while main never moved. So only the FIRST base-merge re-verification in posting
# order is free (both caps keep a `bmr` flag); any later one is a round. #386 needed
# exactly one. A PR that truly sees several base moves takes fix-only checks, which
# since codex-review.js 2.6 review only its own change; a second full round is the
# owner's.
base_merge_reverify() { # base_merge_reverify <prev head> <head> <head's block>
  local prev="$1" head="$2" blk="$3" from mp mh
  [ "$(cx_field "$blk" mode)" = full ] && [ "$(cx_field "$blk" codex)" = true ] || return 1
  pr_base_read || return 1
  # A shallow clone's merge-bases stop at its cut, so they cannot show a base move.
  [ "$(git -C "$PROJ" rev-parse --is-shallow-repository 2>/dev/null)" = false ] || return 1
  mp=$(git -C "$PROJ" merge-base "$BMR_OID" "$prev" 2>/dev/null | tr -d '\r') || return 1
  mh=$(git -C "$PROJ" merge-base "$BMR_OID" "$head" 2>/dev/null | tr -d '\r') || return 1
  printf '%s' "$mp" | grep -Eqx '[0-9a-f]{40}|[0-9a-f]{64}' && printf '%s' "$mh" | grep -Eqx '[0-9a-f]{40}|[0-9a-f]{64}' || return 1
  [ "$mp" != "$mh" ] || return 1
  git -C "$PROJ" merge-base --is-ancestor "$mp" "$mh" 2>/dev/null || return 1
  from=$(lc "$(cx_field "$blk" reviewed-from)")
  [ "$from" = "$mh" ] || return 1
  echo "[admin-merge-gate] BASE-MERGE RE-VERIFICATION (#868): the full round on ${head:0:12} reviewed the PR's own diff on its new base ${mh:0:12} (the base moved from ${mp:0:12} and was merged in); not a second full round." >&2
  return 0
}
# 1.34 (#904; liquid-referrals #386 merged its base TWICE, 2026-12-18/19): EACH REAL
# BASE MOVE EARNS ONE RE-VERIFICATION. #868's one-per-PR limit exists because git
# cannot show WHEN the base moved, so stepping through base commits that were
# already on the base bought a free re-roll each. #386 kept current with a base
# that really moved twice, and its second re-verification needed the owner. This
# test frees a full round on <head> when it is a re-verification of a PASS on
# unchanged content against a base that moved AFTER that PASS:
#   (a) the CODEX-VERDICT just before it (a writer's, codex ran) is a PASS on c;
#   (b) head is c plus ONLY merges of base commits, each one either git's own
#       merge (merge-tree, every attribute source neutralised, reproduces its tree)
#       or one whose only conflict is the root CHANGELOG.md, resolved as its union
#       (codex-review.js 2.6's rule): no new PR content, no hand-resolved conflict.
#       A round that reviews new content stays under #420's cap;
#   (c) the base moved forward and the round reviewed the PR's own diff on it
#       (base_merge_reverify's anchors: merge-base(base, c) a strict ancestor of
#       mh = merge-base(base, head), reviewed-from = mh);
#   (d) mh sits on the base's FIRST-PARENT line at GitHub's baseRefOid, and its
#       committer time is after c's PASS was posted. A first-parent commit of a
#       protected base was made by GitHub when it landed, so its time is when the
#       base moved; a commit that was already on the base when the PASS was
#       posted (the stale-step re-roll #868 r1 found) is not a move after it, and
#       a second-parent commit (an author-dated PR commit) is not on that line.
# Each re-verification re-verifies a PASS, so none can turn a BLOCK into a pass.
# Anything unreadable (the posting time, a merge, the first-parent line) is 1.
# CX_AT is read once per run and reset at load (no inherited value counts).
CX_AT_READ=0; CX_AT=''
cx_posted_at() { # cx_posted_at <comment index> -> its createdAt, epoch seconds
  if [ "$CX_AT_READ" != 1 ]; then
    CX_AT_READ=1
    # A SECOND read of the comments, keyed by index. A comment deleted between the
    # two reads shifts later indices DOWN, so an index can only name a LATER comment
    # (a later time: a stricter test); one past the end is unreadable.
    CX_AT=$(gh pr view "$PR_ARG" --json comments -q '.comments | to_entries[] | "\(.key)\t\((.value.createdAt // "") | try (fromdateiso8601 | floor | tostring) catch "-")"' 2>/dev/null | tr -d '\r') || CX_AT=''
  fi
  printf '%s\n' "$CX_AT" | awk -F'\t' -v k="$1" '$1 == k && $2 ~ /^[0-9]+$/ { print $2; f = 1; exit } END { exit !f }'
}
# bmr_merge_only <c> <head> — 0 when head is c plus only merges of base commits
# (BMR_OID), each git's own or with a CHANGELOG.md-only conflict taken as its union.
bmr_merge_only() {
  local c="$1" head="$2" extra merges m r st t mb x u ia
  git -C "$PROJ" merge-base --is-ancestor "$c" "$head" 2>/dev/null || return 1
  extra=$(git -C "$PROJ" rev-list --no-merges "$c..$head" "^$BMR_OID" -- 2>/dev/null) || return 1
  [ -z "$extra" ] || return 1
  merges=$(git -C "$PROJ" rev-list --merges "$c..$head" "^$BMR_OID" -- 2>/dev/null) || return 1
  [ -n "$merges" ] || return 1
  # No attribute source may resolve a conflict: a merge driver (`merge=union` in
  # .gitattributes, which the PR writes) turns a conflict into a "clean" merge.
  ia=$(git -C "$PROJ" rev-parse --git-path info/attributes 2>/dev/null) || return 1
  case $ia in /*|[A-Za-z]:*) ;; *) ia="$PROJ/$ia" ;; esac
  [ ! -s "$ia" ] || return 1
  for m in $merges; do
    git -C "$PROJ" rev-parse -q --verify "${m}^3" >/dev/null 2>&1 && return 1
    git -C "$PROJ" merge-base --is-ancestor "${m}^2" "$BMR_OID" 2>/dev/null || return 1
    r=$(git -C "$PROJ" --attr-source="$GATE_EMPTY_TREE" -c core.attributesFile=/dev/null \
      merge-tree --write-tree --name-only --no-messages "${m}^1" "${m}^2" 2>/dev/null); st=$?
    [ "$st" = 0 ] || [ "$st" = 1 ] || return 1
    t=$(printf '%s\n' "$r" | head -n 1)
    git -C "$PROJ" cat-file -e "$t^{tree}" 2>/dev/null || return 1
    if [ "$st" = 1 ]; then
      [ "$(printf '%s\n' "$r" | sed 1d | sed '/^$/d' | sort -u)" = CHANGELOG.md ] || return 1
      mb=$(git -C "$PROJ" merge-base --all "${m}^1" "${m}^2" 2>/dev/null) || return 1
      [ "$(printf '%s\n' "$mb" | grep -c .)" = 1 ] || return 1
      for x in "$mb" "${m}^1" "${m}^2"; do
        [ "$(git -C "$PROJ" ls-tree "$x" -- CHANGELOG.md 2>/dev/null | awk '{ print $1, $2 }')" = "100644 blob" ] || return 1
      done
      # Each `<rev>:<path>` read is excluded from MSYS argument conversion (#908).
      u=$(git -C "$PROJ" merge-file --object-id --union "$(MSYS2_ARG_CONV_EXCL="${m}^1:" git -C "$PROJ" rev-parse --verify "${m}^1:CHANGELOG.md")" \
        "$(MSYS2_ARG_CONV_EXCL="$mb:" git -C "$PROJ" rev-parse --verify "$mb:CHANGELOG.md")" "$(MSYS2_ARG_CONV_EXCL="${m}^2:" git -C "$PROJ" rev-parse --verify "${m}^2:CHANGELOG.md")" 2>/dev/null) || return 1
      t=$( { git -C "$PROJ" ls-tree "$t" | awk -F '\t' '$2 != "CHANGELOG.md"'; printf '100644 blob %s\tCHANGELOG.md\n' "$u"; } | git -C "$PROJ" mktree 2>/dev/null) || return 1
    fi
    [ -n "$t" ] && [ "$t" = "$(git -C "$PROJ" rev-parse "${m}^{tree}" 2>/dev/null)" ] || return 1
  done
}
base_move_reverify() { # base_move_reverify <index of head's block in T_*> <head> <head's block>
  local i="$1" head="$2" blk="$3" j c tc mp mh mt from
  [ "$(cx_field "$blk" mode)" = full ] && [ "$(cx_field "$blk" codex)" = true ] || return 1
  for ((j = i - 1; j >= 0; j--)); do
    [ "${T_TYPE[$j]}" = C ] || continue
    [ "$(cx_field "$(printf '%s' "${T_BLK[$j]}" | tr '\034' '\n')" codex)" = true ] && break
  done
  [ "$j" -ge 0 ] && [ "${T_VER[$j]}" = PASS ] || return 1
  c=${T_SHA[$j]}
  printf '%s' "$c" | grep -Eqx '[0-9a-f]{40}|[0-9a-f]{64}' && [ "$c" != "$head" ] || return 1
  pr_base_read || return 1
  [ "$(git -C "$PROJ" rev-parse --is-shallow-repository 2>/dev/null)" = false ] || return 1
  mp=$(git -C "$PROJ" merge-base "$BMR_OID" "$c" 2>/dev/null | tr -d '\r') || return 1
  mh=$(git -C "$PROJ" merge-base "$BMR_OID" "$head" 2>/dev/null | tr -d '\r') || return 1
  printf '%s' "$mp" | grep -Eqx '[0-9a-f]{40}|[0-9a-f]{64}' && printf '%s' "$mh" | grep -Eqx '[0-9a-f]{40}|[0-9a-f]{64}' || return 1
  [ "$mp" != "$mh" ] && git -C "$PROJ" merge-base --is-ancestor "$mp" "$mh" 2>/dev/null || return 1
  from=$(lc "$(cx_field "$blk" reviewed-from)")
  [ "$mh" = "$from" ] || return 1
  git -C "$PROJ" rev-list --first-parent "$BMR_OID" 2>/dev/null | tr -d '\r' | grep -qxF -- "$mh" || return 1
  tc=$(cx_posted_at "${T_IDX[$j]}") || return 1
  mt=$(git -C "$PROJ" log -1 --format=%ct "$mh" 2>/dev/null | tr -d '\r\n')
  case $mt in ''|*[!0-9]*) return 1 ;; esac
  [ "$mt" -gt "$tc" ] || return 1
  bmr_merge_only "$c" "$head" || return 1
  echo "[admin-merge-gate] BASE-MERGE RE-VERIFICATION (#904): the full round on ${head:0:12} re-verified the PASS on ${c:0:12} against base ${mh:0:12}, which landed after that PASS was posted and was merged in cleanly; not a second full round." >&2
  return 0
}
full_round_cap() {
  local i s m prev='' shas='' rounds=0 reverify=0 blk bmr=0
  for ((i = 0; i < ${#T_TYPE[@]}; i++)); do
    [ "${T_TYPE[$i]}" = C ] || continue
    s=${T_SHA[$i]}
    case $s in -|'') continue ;; esac
    blk=$(printf '%s' "${T_BLK[$i]}" | tr '\034' '\n')
    m=$(cx_field "$blk" mode)
    [ "$m" = full ] || continue
    # 1.21 (#706 (a)): a full round in which codex did not run reviewed nothing
    # and anchors nothing (fixonly_chain), so it is not a round: the full retry it
    # forces is the PR's first full round, not a second one.
    [ "$(cx_field "$blk" codex)" = true ] || continue
    case " $shas " in *" $s "*) continue ;; esac
    shas="$shas $s"
    if [ -n "$prev" ] && no_delta_carry "$prev" "$s"; then reverify=$((reverify + 1))
    elif [ -n "$prev" ] && base_move_reverify "$i" "$s" "$blk"; then reverify=$((reverify + 1))
    elif [ -n "$prev" ] && [ "$bmr" = 0 ] && base_merge_reverify "$prev" "$s" "$blk"; then reverify=$((reverify + 1)); bmr=1
    else rounds=$((rounds + 1)); fi
    prev=$s
  done
  [ "$rounds" -le 1 ] && return 0
  owner_override "a second full review round ($rounds full rounds)" && return 0
  cat >&2 <<EOF
BLOCKED — needs the owner: a second FULL review round on PR $PR_ARG (#420).
PR $PR_ARG carries $rounds full /codex-review rounds on heads with its own changes
($reverify base-merge re-verification(s) not counted). The loop is ONE full round,
then a FIX-ONLY check: /codex-review with fullRun:<the full round's run id> and
target range:<the full round's head>..HEAD, which reviews only the commits since
(codex-review.js 2.6+: after a base merge, only the PR's own change, #868).
The gate accepts that chain. ONE full round after a BASE MERGE, over
origin/<base>...HEAD, is a re-verification and is not counted here; this PR's
extra round(s) came with no base merge since the previous one, did not start at
the new merge-base, or followed the PR's one free re-verification (#868).
After EACH base move, a full round that re-verifies a PASS is free too (#904)
when the head is that PASS's commit plus only clean base merges (a conflict in
CHANGELOG.md alone may take the union), and the merged base landed after the
PASS was posted. A round with new commits, a hand-resolved conflict, or a base
that was already there is a round. A second full round re-reads the whole diff and
finds new things every time, so it never settles (#420). If one is really
needed, the owner takes it: only the human's own '@declare <mode>' typed in the
session that merges overrides this. Report it to your conductor as:
"needs the owner: second full round — PR $PR_ARG".
EOF
  exit 2
}

FULL_SHA=''
sha_floor() { # sha_floor <block name> <targetSHA as parsed>
  FULL_SHA=''
  if printf '%s' "$2" | grep -Eq '^([0-9a-fA-F]{40}|[0-9a-fA-F]{64})$'; then FULL_SHA=$(lc "$2"); return 0; fi
  cat >&2 <<EOF
BLOCKED: the $1 block on PR $PR_ARG is not for a whole commit id:
targetSHA '$(printf '%s' "$2" | cut -c1-80)'. A verdict counts only for the commit it names, and a short
prefix names many: 'd' matched every head that starts with d. The review
workflows stamp the full 40-character id of the head they reviewed; post their
block verbatim, or re-run the review on the current head.
EOF
  exit 2
}

  # -- 4a. A structured verdict block must be present AND well-formed. Two block
  #        types are accepted (#133 §3): a REVIEW-VERDICT block from
  #        /review-adversarial (the full adversarial review — used by the
  #        pre-cutover sweep, by the codex-unavailable fallback, and as
  #        lettuce-codex's own per-PR reviewer) OR a CODEX-VERDICT block from
  #        /codex-review (the per-PR codex reviewer for projects that adopted the
  #        relocation). An old-style prose verdict (NEITHER block) is the #137
  #        artifact — refuse it. Each block is parsed from a SINGLE, co-located
  #        block (the LAST one, opener to the next `-->`), NOT scraped globally:
  #        global per-field `tail -1` let a later bare `targetSHA: <newhead>`
  #        comment splice past the stale-review guard without a fresh review
  #        (round-1 review SHOULD_FIX). Block-scoping ties the claim to one run.
  #        Which block that is: select_verdict, above, called once the required
  #        reviewer is known (below).
  # -- 4a-bis. THE VERDICT MUST BE THE CLASS THE ROUTE REQUIRED (#322). --------
  #
  # Until now this gate asked only "is there a clean, well-formed verdict?" It
  # could not ask "is it the RIGHT verdict?", and that is how liquid-acre-wallet
  # #986 merged: a real CODEX-VERDICT, correctly formatted, posted after the
  # newest commit, CLEAN — on a ticketless PR that DECISIONS.md §two-shapes
  # gives the full adversarial review. Five rounds of the weaker reviewer, and
  # the physical enforcement layer had nothing to say, because a correct
  # artifact recording the WRONG reviewer is still a correct artifact.
  #
  # per-pr-reviewer.sh (#321) now states the requirement, so the gate can
  # compare. The rule is ONE-WAY, and canon already says so: "a REVIEW-VERDICT
  # is ALWAYS accepted as the stronger artifact". The converse does not hold.
  #
  #   required=codex-review        REVIEW-VERDICT ok (stronger) · CODEX-VERDICT ok
  #   required=review-adversarial  REVIEW-VERDICT ok            · CODEX-VERDICT REFUSED
  #
  # DEGRADED PATH — AND IT IS OPEN FOR EXACTLY ONE EXIT CODE, NOT FOR FAILURE.
  #
  # The first cut of this block collapsed EVERY nonzero resolver exit into one
  # permissive skip. The cross-model pass of #322's own review caught it and a
  # verifier reproduced it against this branch's head:
  #
  #   markers declared            -> exit 2  BLOCKED        (the check works)
  #   MALFORMED integration-mode  -> exit 0  MERGE ALLOWED  <- the defect
  #   MALFORMED launch-state      -> exit 0  MERGE ALLOWED  <- the defect
  #   no markers at all           -> exit 0  merge allowed  (intended)
  #
  # per-pr-reviewer.sh draws a line this block had erased:
  #
  #   exit 3  CANNOT SEE — no marker declared, or gh cannot answer
  #   exit 4  MALFORMED MARKER — a claim was made and it is unreadable
  #   exit 2  usage — this gate could not even ask the question
  #
  # Only exit 3 earns the skip. The bricking argument — "refusing freezes every
  # fork that has not declared" — is TRUE of exit 3 and FALSE of exit 4: a fork
  # at exit 4 DID declare, so refusing bricks nobody who was working before.
  #
  # Canon already states this asymmetry and this block had contradicted it:
  # hooks-guardrails.md:23 — "an ABSENT marker resolves to direct at exit 0, a
  # MALFORMED one fails CLOSED at exit 4 (a present marker is a claim, and an
  # unreadable claim is not a licence to pick the cheaper path)."
  #
  # The comment above this code said the right thing and the code did the
  # opposite, in the same hunk: "a resolver that is PRESENT and cannot answer
  # ... is stop-and-ask, not tooling." That is now what it does.
  RESOLVER="$HOOK_DIR/per-pr-reviewer.sh"
  REQUIRED=""
  REQ_OUT=""    # every path below interpolates it; `set -u` is in force.
  REQ_SKIP=""   # non-empty: could not see. Skip loudly — the justified path.
  REQ_HARD=""   # non-empty: a PRESENT claim we could not read. Refuse.
  if [ -n "$HOOK_DIR" ] && [ -r "$RESOLVER" ]; then
    REQ_OUT=$(bash "$RESOLVER" --pr "$PR_ARG" --root "$PROJ" 2>&1); REQ_RC=$?
    REQUIRED=$(printf '%s\n' "$REQ_OUT" | sed -n 's/^per-pr-reviewer=\([a-z-]*\).*/\1/p' | head -1)
    if [ "$REQ_RC" -eq 0 ] && [ -n "$REQUIRED" ]; then
      :
    elif [ "$REQ_RC" -eq 3 ] && { [ -f "$PROJ/.claude/integration-mode" ] || [ -f "$PROJ/.claude/launch-state" ]; }; then
      # EXIT 3 WITH A POSTURE DECLARED is gh failing, not "no marker" (LCX 1.8a).
      # The resolver says exit 3 for both, and the skip took both, so one gh
      # error under a declared posture switched the class check off. A declared
      # posture the resolver could not read is the case below, not the skip.
      REQ_HARD="exit 3 with a posture declared (the resolver could not reach gh)"
      REQUIRED=""
    elif [ "$REQ_RC" -eq 3 ]; then
      REQ_SKIP="exit 3 — no marker declared"
      REQUIRED=""
    else
      # Exit 4 (malformed), exit 2 (this gate could not ask), or an exit code
      # this contract does not define. None of them is "cannot see"; all of
      # them are a check that DID NOT RUN on a repo that claimed a posture.
      # An exit 0 that names no reviewer lands here too: a resolver reporting
      # success while answering nothing is the instrument-that-lies shape, and
      # trusting it is worse than trusting a failure.
      REQ_HARD="exit $REQ_RC"
      REQUIRED=""
    fi
  elif [ -f "$PROJ/.claude/integration-mode" ] || [ -f "$PROJ/.claude/launch-state" ]; then
    # THE RESOLVER IS GONE AND A POSTURE IS DECLARED: REFUSE, DO NOT SKIP.
    #
    # The first cut set REQ_SKIP here unconditionally, which meant DELETING
    # per-pr-reviewer.sh turned the class check off and allowed the merge — and
    # took the exit-4 refusal above with it, since that is keyed on the
    # resolver answering at all. Confirmed MUST_FIX, reproduced by removing the
    # file against test case 60s fixture: exit 2 -> exit 0.
    #
    # "Anyone who can delete the resolver can delete the gate" is NOT the
    # argument here, and canon has already rejected it for the sibling —
    # check-solo-dev-setup.sh: "Prefer the resolver; fall back to an EQUIVALENT
    # regex when a fork has not re-synced its hooks yet, SO THE GATE CANNOT BE
    # SATISFIED BY DELETING THE THING THAT CHECKS IT." The realistic vector is
    # not malice: per-pr-reviewer.sh is new (#321), and a partial vend leaves
    # the gate present and the resolver absent. check-solo-dev-setup.sh does
    # not list it among the hooks it verifies, so such a fork scores READY with
    # class enforcement silently off.
    #
    # THE MARKER TEST IS WHAT KEEPS THIS FROM BRICKING. A fork that has
    # declared NOTHING still takes the skip below — that was always the real
    # justification, and it is untouched. A fork that HAS declared a posture
    # has lost the only thing that can read it, and a lone CODEX-VERDICT is
    # exactly what that loss would buy.
    REQ_HARD="per-pr-reviewer.sh not found, but a posture IS declared"
  else
    REQ_SKIP="per-pr-reviewer.sh not found and no posture is declared"
  fi

  # A PRESENT CLAIM THAT CANNOT BE READ IS NOT A LICENCE TO TAKE THE CHEAPER
  # REVIEWER. Narrowed to the case where it can actually change the outcome: a
  # REVIEW-VERDICT is the strictly stronger artifact and satisfies any
  # requirement, so an unreadable marker beside one changes nothing. Only a
  # lone CODEX-VERDICT is relying on a requirement nobody could establish.
  # This narrowing is why the refusal reds none of the 28 existing verdict
  # cases: they declare no marker, so they land on exit 3 and skip.
  select_verdict
  if [ -n "$REQ_HARD" ] && [ -z "$VBLOCK" ] && [ -n "$CBLOCK" ]; then
    cat >&2 <<EOF
BLOCKED: THE REQUIRED REVIEWER COULD NOT BE ESTABLISHED, AND A CODEX-VERDICT
CANNOT BE ACCEPTED ON A REQUIREMENT NOBODY COULD READ.

  per-pr-reviewer.sh  $REQ_HARD
  found               CODEX-VERDICT (no REVIEW-VERDICT)

${REQ_OUT:-}

THIS IS NOT THE UNDECLARED-FORK PATH. A project that has declared nothing takes
the skip and merges; that exemption is intact. You are here because this
project DID declare a posture and the thing that reads it could not answer:

  exit 4                      a marker is present and unreadable
  exit 2 / other              the resolver could not be asked
  resolver missing + markers  the checker was removed, the claim remains

hooks-guardrails.md:23 settles the direction for all three: "a present marker
is a claim, and an unreadable claim is not a licence to pick the cheaper path."

Two ways out. Fix or vend what the line above names — or post a REVIEW-VERDICT,
which is the strictly stronger artifact and satisfies any requirement, so it
clears this without touching the marker at all.
EOF
    exit 2
  fi

  # SKIP LOUDLY, NEVER SILENTLY. A skipped check that prints nothing is the
  # instrument-that-lies shape this repo tracks; one that says which check did
  # not run, and why, is a report.
  if [ -n "$REQ_SKIP" ]; then
    echo "admin-merge-gate: the verdict CLASS check DID NOT RUN for PR $PR_ARG ($REQ_SKIP)." >&2
    echo "  This gate cannot tell whether the posted verdict is the one the route required." >&2
    [ -n "${REQ_OUT:-}" ] && printf '%s\n' "$REQ_OUT" | sed 's/^/    /' >&2
    case "$REQ_SKIP" in
      "per-pr-reviewer.sh not found")
        echo "  Vend it: cp lettuce-codex/.claude/hooks/per-pr-reviewer.sh .claude/hooks/" >&2 ;;
    esac
  fi

  if [ "$REQUIRED" = "review-adversarial" ] && [ -z "$VBLOCK" ] && [ -n "$CBLOCK" ]; then
    cat >&2 <<EOF
BLOCKED: WRONG REVIEWER. PR $PR_ARG carries a CODEX-VERDICT, but this PR requires
the full adversarial review.

  required   review-adversarial   (per-pr-reviewer.sh --pr $PR_ARG)
  found      CODEX-VERDICT

$REQ_OUT

A REVIEW-VERDICT would satisfy a codex requirement, because it is the strictly
stronger artifact. The converse does not hold: a codex pass does not stand in
for the adversarial review the route selected.

This is not a formatting problem. The block is valid; it records the wrong
reviewer. Run /review-adversarial and post its REVIEW-VERDICT.
EOF
    exit 2
  fi

  # -- 4a-ter. THE rigor=none EXEMPTION (#324). ---------------------------------
  #
  # WHY THIS EXISTS. Until now this gate demanded a verdict block on EVERY PR,
  # with no docs-only carve-out, while feature-mode-workflow.md:206 tells a
  # TYPO/DOC PR to skip /review entirely. Those two individually-correct controls
  # contradict, and the contradiction does not present to an agent as ambiguity:
  # it presents as a route instruction that cannot be followed if the PR is also
  # to land. So it resolves toward the expensive side every time, silently.
  # MEASURED (liquid-acre-wallet PR #1012, 2026-09-13): one docs-only PR took TWO
  # independent /review-adversarial runs eight hours apart, and BOTH agents had
  # derived the route correctly. The router was never the broken part — this gate
  # was. Relabelling TYPO/DOC from `light` to `none` without changing the gate
  # would only change which instruction the agent disobeys.
  #
  # IT KEYS ON THE RIGOR VALUE, NEVER ON THE ROUTE NAME. There is exactly one
  # authoritative field. Keying on the route would create a second source of
  # truth that drifts the moment a route's rigor is retuned in the table — and
  # route_rank()'s `*) echo 0` catch-all means an unrecognised route name is
  # indistinguishable from a low-ranked one.
  #
  # FAIL-CLOSED, AND THE FAILURE MODES ARE ENUMERATED BECAUSE THIS IS THE ONE
  # PLACE A BUG BECOMES A MERGE BYPASS. The exemption fires ONLY on an
  # affirmative `rigor:none` from a router that exited 0. Every other outcome
  # leaves the verdict requirement STANDING:
  #
  #   router unreadable / absent          -> stands   (never "no requirement")
  #   gh cannot produce a file list       -> stands
  #   empty diff                          -> stands
  #   router exit != 0, NO payload        -> stands   (the empty-diff/git-failure shape)
  #   router exit != 0, WITH payload      -> stands   (the undecodable-path shape, which
  #                                                    emits AUTH/SECURITY+full+unresolved
  #                                                    precisely so "cannot resolve" reads
  #                                                    as MAXIMUM, not as nothing)
  #   jq absent / JSON unparseable        -> stands   (empty capture is not `none`)
  #   unresolved:true on any payload      -> stands   (belt-and-braces with the above)
  #
  # The exit status is tested EXPLICITLY rather than inferred from a non-empty
  # payload. A router that ever printed a rigor while exiting non-zero would
  # otherwise be trusted, and "the swallow is in the consumer, not the router" is
  # exactly how a fail-closed producer becomes a fail-open gate (#253).
  NO_REVIEW_EXEMPT=""; EX_ROUTE=""
  if [ -r "$ROUTER" ]; then
    # Both sides of every rename (#479): a file renamed OUT of auth/ must not
    # derive rigor:none. A failed list is empty, and empty leaves it standing.
    EX_FILES=$(pr_changed_paths "$PR_ARG") || EX_FILES=""
    if [ -n "$EX_FILES" ]; then
      if EX_JSON=$(printf '%s\n' "$EX_FILES" | bash "$ROUTER" --stdin 2>/dev/null); then
        EX_RIGOR=$(printf '%s' "$EX_JSON" | jq -r '.requires.rigor // empty' 2>/dev/null || echo "")
        EX_UNRES=$(printf '%s' "$EX_JSON" | jq -r '.unresolved // false'      2>/dev/null || echo "true")
        # AND a LITERAL auth_critical:false (#654): route-from-diff 1.5 gives
        # components/SessionProvider.tsx rigor:none AND auth_critical:true, and
        # this exemption never asked, so the security review it owes was waived.
        # An absent field (a router older than 1.5), null or anything else is not
        # false, and leaves the requirement standing.
        EX_AC=$(printf '%s' "$EX_JSON" | jq -r 'if .auth_critical == false then "false" else "not-false" end' 2>/dev/null || echo "not-false")
        if [ "$EX_RIGOR" = "none" ] && [ "$EX_UNRES" != "true" ] && [ "$(printf '%s' "$EX_AC" | tr -d '\r')" = "false" ]; then
          NO_REVIEW_EXEMPT=1
          EX_ROUTE=$(printf '%s' "$EX_JSON" | jq -r '.route // "?"' 2>/dev/null || echo "?")
        fi
      fi
    fi
  fi
  # -- 4a-quater. THE VEND CLASS (1.28, #806 part 3). ---------------------------
  # A vend PR is canon's blobs at a canon-main commit, so it owes no review and
  # no AUTH-CRITICAL security pass: the same bytes were reviewed in canon. It
  # takes the rigor:none path below (no block owed, no effort floor, no close-out
  # debt, and in queue mode the ENQUEUE-GATE marker the `Review verdict` check
  # reads). CI is still required (§3, above). Only an affirmative class counts;
  # vend_pr_class says why when it is not one, and that is printed so a vend PR
  # that falls back to review says what failed.
  VEND_CLASS=''
  if [ -z "$NO_REVIEW_EXEMPT" ]; then
    if vend_pr_class; then
      NO_REVIEW_EXEMPT=1; VEND_CLASS=1; EX_ROUTE="VEND (canon $(printf '%s' "${VEND_CANON_SHA:-}" | cut -c1-12), $VEND_N file(s))"
      # THE CLASS OUTRANKS ANY POSTED BLOCK (codex r1 advisory): a stale or
      # failed verdict left on a vend PR must not send it down the review path
      # it does not owe. The blocks are set aside, not judged.
      if [ -n "${VBLOCK:-}${CBLOCK:-}" ]; then
        echo "[admin-merge-gate] PR $PR_ARG is class vend: the verdict block(s) posted on it are set aside, since no review is owed." >&2
      fi
      VBLOCK=''; CBLOCK=''
    else
      case ${VEND_WHY:-} in
        *"is not a path canon vends"*|"the head has no .claude/vend-record.tsv"*) ;;   # an ordinary PR: say nothing
        *) echo "[admin-merge-gate] PR $PR_ARG is not class vend: $VEND_WHY" >&2 ;;
      esac
    fi
  fi

  if [ -n "$VBLOCK" ]; then
  # ===== REVIEW-VERDICT path (full adversarial review) — unchanged behavior =====
  CLAIMED_RIGOR=$(printf '%s\n' "$VBLOCK" | sed -nE 's/^[[:space:]]*rigor:[[:space:]]*([A-Za-z]+).*/\1/p' | head -1)
  CLAIMED_CODEX=$(printf '%s\n' "$VBLOCK" | sed -nE 's/^[[:space:]]*codex:[[:space:]]*(true|false).*/\1/p' | head -1)
  CLAIMED_SHA=$(printf '%s\n'   "$VBLOCK" | sed -nE 's/^[[:space:]]*targetSHA:[[:space:]]*([0-9a-fA-F]+).*/\1/p' | head -1)
  CLAIMED_VERDICT=$(printf '%s\n' "$VBLOCK" | sed -nE 's/^[[:space:]]*verdict:[[:space:]]*([A-Za-z]+).*/\1/p' | head -1)
  if [ -z "$CLAIMED_RIGOR" ] || [ -z "$CLAIMED_SHA" ] || [ -z "$CLAIMED_VERDICT" ]; then
    cat >&2 <<EOF
BLOCKED: the machine-readable REVIEW-VERDICT block on PR $PR_ARG is malformed
(a required field — rigor / targetSHA / verdict — is missing).
Solo-dev condition 2 (patterns/solo-dev-mode.md): the merge precondition is a
/review-adversarial run whose STRUCTURED verdict block is posted as a PR comment
BEFORE the merge. A prose "Verdict: PASS" comment no longer satisfies this gate —
that is exactly the lettuce-budget PR #137 bypass (OBS-082): a hand-written PASS
with no run behind it. The block review-adversarial.js emits looks like:
  <!-- REVIEW-VERDICT v1
  route: <route>   rigor: <light|standard|full>   codex: <true|false>
  dimensions: …    agents: <n>    targetSHA: <PR head SHA>    verdict: PASS -->
Post that verdict comment (gh pr comment) before merging.
EOF
    exit 2
  fi
  sha_floor REVIEW-VERDICT "$CLAIMED_SHA"; CLAIMED_SHA=$FULL_SHA

  # -- 4b. Derive the requirement from the DIFF (RA-01). Fail OPEN (skip the
  #        rigor/codex comparison) only if gh diff or the router is unavailable.
  #        Guard on -r (readable), NOT -x: the router is invoked via `bash
  #        "$ROUTER"`, which needs only readability. A forked repo commonly loses
  #        the +x bit (zip export, Windows checkout, restrictive umask) while the
  #        file is still perfectly runnable by bash — and there the anti-bypass
  #        floor MUST still run. -x would silently no-op §4b and degrade the gate
  #        to "any fresh PASS block," re-opening the #137 class (#111 review R3).
  #
  #        #479 CLOSED THE gh HALF OF THAT FAIL-OPEN. The list is both sides of
  #        every rename (pr_changed_paths), and when the router IS readable, a
  #        list that cannot be produced, or a router that exits 0 with nothing
  #        usable, now BLOCKS: a floor that is skipped whenever gh hiccups is a
  #        floor an unlucky (or arranged) failure removes. A router exit != 0
  #        WITH a payload is its "cannot resolve" shape, which names the maximum
  #        on purpose, so that payload is used rather than discarded.
  DERIVED_JSON=""
  if [ -r "$ROUTER" ]; then
    DIFF_FILES=$(pr_changed_paths "$PR_ARG") || DIFF_FILES=""
    DERIVED_WHY=""
    if [ -z "$DIFF_FILES" ]; then
      DERIVED_WHY="the PR's changed files (both sides of every rename) could not be listed"
    else
      DERIVED_JSON=$(printf '%s\n' "$DIFF_FILES" | bash "$ROUTER" --stdin 2>/dev/null); DERIVED_RC=$?
      if ! printf '%s' "$DERIVED_JSON" | jq -e '.requires.rigor | type == "string" and . != ""' >/dev/null 2>&1; then
        DERIVED_WHY="route-from-diff produced no readable rigor for them"; DERIVED_JSON=""
      elif [ "$DERIVED_RC" != 0 ] && ! printf '%s' "$DERIVED_JSON" | jq -e '.unresolved == true' >/dev/null 2>&1; then
        # A failed router is trusted only in its one designed failure shape.
        DERIVED_WHY="route-from-diff failed (exit $DERIVED_RC) without its 'cannot resolve' answer"; DERIVED_JSON=""
      fi
    fi
    if [ -n "$DERIVED_WHY" ]; then
      cat >&2 <<EOF
BLOCKED: cannot derive the review rigor PR $PR_ARG requires — $DERIVED_WHY.
The rigor floor (RA-01) is computed from the diff, and a floor that is skipped
whenever it cannot be computed is no floor (#479). Check that
'gh api repos/{owner}/{repo}/pulls/$PR_ARG/files' works here, then retry.
EOF
      exit 2
    fi
  fi
  if [ -n "$DERIVED_JSON" ]; then
    # Each read's status is CHECKED (LCX 1.8a): an empty DERIVED_CODEX from a jq
    # that failed here read as "codex not required" and skipped that check.
    if ! { DERIVED_RIGOR=$(printf '%s' "$DERIVED_JSON" | jq -r '.requires.rigor // empty' 2>/dev/null) \
        && DERIVED_CODEX=$(printf '%s' "$DERIVED_JSON" | jq -r '.requires.codex // false' 2>/dev/null) \
        && DERIVED_ROUTE=$(printf '%s' "$DERIVED_JSON" | jq -r '.route // "?"' 2>/dev/null); }; then
      echo "BLOCKED: the derived review requirement for PR $PR_ARG could not be read back (jq failed on route-from-diff's answer). Retry; if it repeats, check jq." >&2
      exit 2
    fi
    # rigor is a FLOOR: claimed must be >= derived.
    if [ -n "$DERIVED_RIGOR" ] && [ "$(rigor_rank "$CLAIMED_RIGOR")" -lt "$(rigor_rank "$DERIVED_RIGOR")" ]; then
      cat >&2 <<EOF
BLOCKED: review rigor on PR $PR_ARG is below what the diff requires.
  DERIVED from the changed files (route $DERIVED_ROUTE): rigor=$DERIVED_RIGOR
  CLAIMED by the posted verdict block:                   rigor=$CLAIMED_RIGOR
route-from-diff.sh (RA-01) computes the requirement from the diff itself, which
an agent cannot mislabel or argue past. Re-run /review-adversarial at rigor
'$DERIVED_RIGOR' on the CURRENT head, post the new verdict block, then merge.
EOF
      exit 2
    fi
    # codex: required by the route but not run = block.
    if [ "$DERIVED_CODEX" = "true" ] && [ "$CLAIMED_CODEX" != "true" ]; then
      cat >&2 <<EOF
BLOCKED: the diff on PR $PR_ARG requires a /codex cross-model pass; the verdict
block does not claim one ran.
  DERIVED (route $DERIVED_ROUTE): codex=true (mandatory)
  CLAIMED by the posted verdict block: codex=${CLAIMED_CODEX:-<absent>}
Run the codex challenge lane (review-adversarial at rigor=full runs it; or a
standalone /codex artifact), post the updated verdict block, then merge.
EOF
      exit 2
    fi
  fi

  # -- 4c. Stale-review guard: the verdict must target the CURRENT PR head. A
  #        later fix commit invalidates an earlier PASS. HEAD_SHA was read once
  #        at the top of §4, and a failed read refused there: this guard used to
  #        re-fetch it `|| echo ""` and SKIP itself on an empty answer (LCX 1.8a).
    case "$HEAD_SHA" in
      "$CLAIMED_SHA") : ;;   # both whole ids, lowercased: the review covers the head
      *)
        # NO-DELTA CARRY (LC-8). Updating the branch (merging base in to clear a
        # "behind" state) moves the head WITHOUT changing anything the review
        # examined, so a perfectly valid verdict reads as stale and re-attestation
        # is demanded for a diff nobody touched — done by hand 11× in the field,
        # which is how a gate teaches people to route around it. Carry the verdict
        # ONLY when the PR's OWN contribution is unchanged: compare
        # `merge-base(base,X)..X` at the reviewed SHA and at the head, byte for
        # byte or by patch-id (see no_delta_carry for the two rules). This can only
        # ever RELAX re-attestation on a provable no-op; any real content change
        # alters that diff and still blocks. Requires both commits present locally —
        # if either is unfetchable we do NOT guess, we block exactly as before.
        if no_delta_carry "$CLAIMED_SHA" "$HEAD_SHA"; then
          echo "[admin-merge-gate] verdict CARRIED (LC-8, rule: $NO_DELTA_RULE): head moved $CLAIMED_SHA → $HEAD_SHA but the PR's own diff vs its base is unchanged (branch update, no content change). Re-attestation not required." >&2
        else
        if [ -n "$ND_WHY" ]; then echo "[admin-merge-gate] no carry: $ND_WHY" >&2; fi
        cat >&2 <<EOF
BLOCKED: the posted review on PR $PR_ARG is STALE — it reviewed a different commit.
  Verdict block targetSHA: $CLAIMED_SHA
  Current PR head:         $HEAD_SHA
A verdict only counts for the commit it reviewed; a fix pushed after the review
invalidates it. Re-run /review-adversarial on the current head, post a fresh
verdict block (with the new targetSHA), then merge.
(If this was only a branch update with no content change, the gate carries the
verdict automatically — it did not here, so the PR's own diff DID change, or one
of the two commits is not fetched locally.)
EOF
        exit 2
        fi ;;
    esac

  # -- 4d. The review must have PASSED. `verdict:` is PASS iff the run found no
  #        unresolved MUST_FIX (review-adversarial.js sets it: `verdictPass =
  #        mustFix.length === 0`). A review that ran at the required rigor+codex
  #        on the CURRENT head but HONESTLY found a defect emits `verdict: BLOCK`
  #        — and 4a/4b/4c read rigor/codex/SHA but never this field, so pasting
  #        that BLOCK block verbatim (the documented flow) still cleared the gate
  #        (#111 review finding 1/2). A faked PASS is no weaker than the pre-RA-01
  #        label problem; what this stops is the realistic case — an agent pasting
  #        the tool's own honest BLOCK output and merging over it.
  if [ "$CLAIMED_VERDICT" != "PASS" ]; then
    cat >&2 <<EOF
BLOCKED: the review on PR $PR_ARG did not PASS.
  Verdict block: verdict=$CLAIMED_VERDICT  (a run is PASS only with zero unresolved MUST_FIX)
Resolve the MUST_FIX findings the review raised, re-run /review-adversarial on the
current head, and post a fresh verdict block whose verdict is PASS before merging.
EOF
    exit 2
  fi

  elif [ -n "$CBLOCK" ]; then
  # ===== CODEX-VERDICT path (#133 §3 — the per-PR codex reviewer) ==============
  # Only reached when NO REVIEW-VERDICT block was posted. codex is the ONLY per-PR
  # reviewer under the relocation, on EVERY route (no per-route carve-out, §5.1);
  # the full adversarial review is relocated to the pre-cutover sweep
  # (workflows/pre-cutover-sweep.md). Clear the gate iff the block is well-formed,
  # codex actually RAN (the control), NO verified Critical/High survived the filter
  # (verdict:PASS AND critical=0 AND high=0 — belt-and-suspenders, the #111
  # verdict-field-load-bearing lesson), and the block targets the CURRENT head.
  CX_CODEX=$(printf '%s\n' "$CBLOCK" | sed -nE 's/^[[:space:]]*codex:[[:space:]]*(true|false).*/\1/p' | head -1)
  CX_CRIT=$(printf '%s\n'  "$CBLOCK" | sed -nE 's/^[[:space:]]*critical:[[:space:]]*([0-9]+).*/\1/p' | head -1)
  CX_HIGH=$(printf '%s\n'  "$CBLOCK" | sed -nE 's/^[[:space:]]*high:[[:space:]]*([0-9]+).*/\1/p' | head -1)
  CX_SHA=$(printf '%s\n'   "$CBLOCK" | sed -nE 's/^[[:space:]]*targetSHA:[[:space:]]*([0-9a-fA-F]+).*/\1/p' | head -1)
  CX_VERDICT=$(printf '%s\n' "$CBLOCK" | sed -nE 's/^[[:space:]]*verdict:[[:space:]]*([A-Za-z]+).*/\1/p' | head -1)
  if [ -z "$CX_CODEX" ] || [ -z "$CX_CRIT" ] || [ -z "$CX_HIGH" ] || [ -z "$CX_SHA" ] || [ -z "$CX_VERDICT" ]; then
    cat >&2 <<EOF
BLOCKED: the machine-readable CODEX-VERDICT block on PR $PR_ARG is malformed
(a required field — codex / critical / high / targetSHA / verdict — is missing).
Solo-dev condition 2 (patterns/solo-dev-mode.md): the per-PR reviewer is
/codex-review, whose STRUCTURED block is posted before merge. codex-review.js emits:
  <!-- CODEX-VERDICT v1
  route: <route>   codex: true   critical: <n>   high: <n>
  verifiers: <n>   targetSHA: <PR head SHA>   verdict: PASS -->
EOF
    exit 2
  fi
  # The per-PR control must have actually run — codex:false = no review happened.
  if [ "$CX_CODEX" != "true" ]; then
    cat >&2 <<EOF
BLOCKED: the CODEX-VERDICT block on PR $PR_ARG says codex did NOT run (codex=$CX_CODEX).
There was no per-PR review. Run /codex-review on a machine with the codex CLI, or run
/review-adversarial and post its REVIEW-VERDICT block (the sanctioned fallback — this
gate accepts a clean REVIEW-VERDICT block as a stronger substitute).
EOF
    exit 2
  fi
  sha_floor CODEX-VERDICT "$CX_SHA"; CX_SHA=$FULL_SHA
  # ONE FULL ROUND, THEN A FIX-ONLY CHECK (1.20, #420): the chain, then the cap.
  need_fns fixonly_chain full_round_cap owner_override cx_field no_delta_carry base_merge_reverify pr_base_read base_move_reverify bmr_merge_only cx_posted_at
  CX_MODE=$(cx_field "$CBLOCK" mode)
  case $CX_MODE in
    ''|full) ;;
    fix-only) fixonly_chain ;;
    *) echo "BLOCKED: the CODEX-VERDICT on PR $PR_ARG has an unknown mode '$(printf '%s' "$CX_MODE" | cut -c1-40)' (codex-review.js 1.9 stamps full or fix-only; #420)." >&2; exit 2 ;;
  esac
  full_round_cap
  # Stale-review guard: the codex review must target the CURRENT PR head, read
  # once at the top of §4 (it was re-fetched here `|| echo ""`, and an empty head
  # SKIPPED this guard, LCX 1.8a).
    case "$HEAD_SHA" in
      "$CX_SHA") : ;;
      *)
        if no_delta_carry "$CX_SHA" "$HEAD_SHA"; then
          echo "[admin-merge-gate] codex verdict CARRIED (LC-8, rule: $NO_DELTA_RULE): head moved $CX_SHA → $HEAD_SHA but the PR's own diff is unchanged (branch update, no content change)." >&2
        else
        if [ -n "$ND_WHY" ]; then echo "[admin-merge-gate] no carry: $ND_WHY" >&2; fi
        cat >&2 <<EOF
BLOCKED: the posted codex review on PR $PR_ARG is STALE — it reviewed a different commit.
  CODEX-VERDICT targetSHA: $CX_SHA
  Current PR head:         $HEAD_SHA
Re-run /codex-review on the current head and post a fresh block before merging.
(If this was only a branch update with no content change, the gate carries the
verdict automatically — it did not here, so the diff DID change or a ref is
not fetched locally.)
EOF
        exit 2
        fi ;;
    esac
  # CLEAN gate (#133 §5.2): zero VERIFIED Critical/High. verdict:PASS is load-bearing;
  # critical/high are cross-checked so a tampered "PASS" over nonzero counts still blocks.
  if [ "$CX_VERDICT" != "PASS" ] || [ "$CX_CRIT" != "0" ] || [ "$CX_HIGH" != "0" ]; then
    cat >&2 <<EOF
BLOCKED: the codex review on PR $PR_ARG is not CLEAN.
  verdict=$CX_VERDICT  verified critical=$CX_CRIT  verified high=$CX_HIGH
Solo-dev condition 2 (#133 §5.2): a merge needs zero VERIFIED Critical/High codex
findings. Fix them, re-run /codex-review on the current head, and post a fresh
CODEX-VERDICT block whose verdict is PASS (critical:0 high:0) before merging.
EOF
    exit 2
  fi

  # THE EFFORT FLOOR (#521, LCX 1.8b). Checked last on this path, so a stale or
  # not-CLEAN block is refused for that first: those messages say what to do. codex-review.js ran codex at
  # model_reasoning_effort="high" on every route, so an AUTH/SECURITY review ran
  # below the depth its route requires and the block did not say so. It now
  # stamps `effort: <value>`, and the floor is derived HERE from the PR's own
  # files (the rigor floor's rule: an agent cannot argue past the diff):
  #   AUTH/SECURITY, SCHEMA/MIGRATION, MONEY (requires.codex)   -> xhigh
  #   any other route                                           -> high
  #   the route cannot be derived (no router, no file list, a
  #   router failure, or its "unresolved" answer)                -> xhigh
  # An absent or unrecognised effort ranks 0 and is refused: every block posted
  # before 1.8b lacks the field, and none of them can say what depth it ran at.
  # A PR that owes no review (rigor:none, #324) has no floor to meet.
  if [ -z "$NO_REVIEW_EXEMPT" ]; then
    CX_EFFORT=$(lc "$(printf '%s\n' "$CBLOCK" | sed -nE 's/^[[:space:]]*effort:[[:space:]]*([A-Za-z]+).*/\1/p' | head -1)")
    CX_FLOOR=xhigh; CX_FLOOR_WHY="the route could not be derived from the PR's files, so the high-risk floor applies"
    if [ -r "$ROUTER" ]; then
      EF_FILES=$(pr_changed_paths "$PR_ARG") || EF_FILES=""
      if [ -n "$EF_FILES" ] && EF_JSON=$(printf '%s\n' "$EF_FILES" | bash "$ROUTER" --stdin 2>/dev/null) \
         && EF_ROUTE=$(printf '%s' "$EF_JSON" | jq -er '.route | select(type == "string" and . != "")' 2>/dev/null) \
         && EF_CODEX=$(printf '%s' "$EF_JSON" | jq -r '.requires.codex // false' 2>/dev/null) \
         && EF_UNRES=$(printf '%s' "$EF_JSON" | jq -r '.unresolved // false' 2>/dev/null); then
        EF_ROUTE=$(printf '%s' "$EF_ROUTE" | tr -d '\r')
        case $(lc "$EF_ROUTE") in
          *auth*|*security*|*schema*|*migration*) CX_FLOOR_WHY="route $EF_ROUTE" ;;
          *)
            if [ "$(printf '%s' "$EF_CODEX" | tr -d '\r')" = true ]; then CX_FLOOR_WHY="route $EF_ROUTE with a mandatory codex pass (MONEY)"
            elif [ "$(printf '%s' "$EF_UNRES" | tr -d '\r')" = true ]; then CX_FLOOR_WHY="route $EF_ROUTE, unresolved"
            else CX_FLOOR=high; CX_FLOOR_WHY="route $EF_ROUTE"; fi ;;
        esac
      fi
    fi
    if [ "$(effort_rank "$CX_EFFORT")" -lt "$(effort_rank "$CX_FLOOR")" ]; then
      cat >&2 <<EOF
BLOCKED: the codex review on PR $PR_ARG ran below the reasoning effort its route
requires (#521).
  REQUIRED, derived from the PR's files ($CX_FLOOR_WHY): effort >= $CX_FLOOR
  CLAIMED by the CODEX-VERDICT block:                    effort: ${CX_EFFORT:-<absent>}
A block without an effort field predates LCX 1.8b, when codex-review.js ran every
route at "high" and did not say so. Re-run /codex-review (1.3 or later) on the
current head: it derives the effort from the same files and stamps it. If the
codex CLI refuses that effort, the run BLOCKS rather than reviewing lower; run
/review-adversarial as the fallback.
EOF
      exit 2
    fi
  fi

  elif [ -n "$NO_REVIEW_EXEMPT" ]; then
  # ===== No block, and none is owed (#324). ===================================
  # Reached ONLY when the router affirmatively derived rigor=none at exit 0. This
  # is the docs/UI-only case, and it is announced rather than passed in silence:
  # a gate that skips a check quietly is the instrument-that-lies shape this repo
  # tracks, and a reader must be able to tell "no review was required" apart from
  # "the check did not run".
  #
  # A [ludicrous] PR still owes its plan and design review records here (#626).
  # A UI-only diff derives rigor none, so without this a pure-UI ludicrous PR
  # never reached §4-lud and merged with neither /autoplan nor /design-review
  # recorded: exactly the screen the design review exists for. Only the review
  # records are checked, with row 4 (d) since 1.16 (#630: a pure-UI PR owes the
  # human its UI-test steps too): no verdict is owed, so nothing is waived or
  # ledgered.
    gh_call pr view "$PR_ARG" --json title -q .title
    [ "$GH_RC" -eq 0 ] || gh_fail "the PR title (gh pr view --json title), which says whether a [ludicrous] PR owes its plan and design review records"
    case $(printf '%s' "$GH_OUT" | tr -d '\r') in
      '[ludicrous]'*)
        gh_call pr view "$PR_ARG" --json body -q .body
        [ "$GH_RC" -eq 0 ] || lud_refuse "the PR body could not be read"
        lud_ui_test "$GH_OUT"
        lud_review_records "$GH_OUT" ;;
    esac
    if [ -n "$VEND_CLASS" ]; then
    echo "[admin-merge-gate] review verdict NOT REQUIRED on PR $PR_ARG — class vend: every" >&2
    echo "  changed file is canon's blob at canon main ${VEND_CANON_SHA:-} (#806; checked on" >&2
    echo "  blob ids by lib-vend-class.sh). The same bytes were reviewed in canon." >&2
    else
    echo "[admin-merge-gate] review verdict NOT REQUIRED on PR $PR_ARG — the diff derives" >&2
    echo "  route '$EX_ROUTE' at rigor 'none' (#324: the adversarial review runs iff rigor" >&2
    echo "  is 'full'; nothing heavier than the implementing agent's own route-hat" >&2
    echo "  self-review is owed here). Verdict-block check SKIPPED, deliberately." >&2
    fi

  else
  # ===== Neither block present — the #137 prose-verdict class, refused. ========
  # ...UNLESS the PR is a [ludicrous] PR that clears the ludicrous path (#495).
  # The title decides whether the ludicrous path is even considered, so a failed
  # read refuses rather than reading as "not ludicrous" (LCX 1.8a). It used to
  # be `gh … | tr` with `||` on tr's status, which could not see gh fail at all.
  gh_call pr view "$PR_ARG" --json title -q .title
  [ "$GH_RC" -eq 0 ] || gh_fail "its title (gh pr view --json title), which says whether the ludicrous path applies"
  LUD_TITLE=$(printf '%s' "$GH_OUT" | tr -d '\r')
  case $LUD_TITLE in '[ludicrous]'*) ludicrous_path ;; esac
  if [ "${LUDICROUS_OK:-0}" != 1 ]; then
    cat >&2 <<EOF
BLOCKED: no machine-readable review verdict block on PR $PR_ARG.
Solo-dev condition 2 (patterns/solo-dev-mode.md): the merge precondition is a
posted, STRUCTURED verdict block — a CODEX-VERDICT block from /codex-review (the
per-PR reviewer) OR a REVIEW-VERDICT block from /review-adversarial (the sweep /
codex-unavailable fallback). A prose "Verdict: PASS" comment does not satisfy this
gate — that is the lettuce-budget PR #137 bypass (OBS-082): a hand-written PASS
with no run behind it.
THE FIX: run /codex-review on this PR's current head. It posts the CODEX-VERDICT
block this gate reads; then retry the merge. (A docs- or UI-only diff owes no
review at all. If this PR is one, the gate could not derive its rigor — check
that 'gh api repos/{owner}/{repo}/pulls/$PR_ARG/files' works — and it fails closed.)
${IGNORED:+A block WAS posted, by an account without write access here, and was ignored:$IGNORED}
EOF
    exit 2
  fi
  fi

  # AUTH-CRITICAL, on EVERY path that reached here (#654; auth_critical_check says
  # why). The ludicrous path already ran it, before its ledger write.
  need_fns auth_critical_check sec_review_on_head route_trusted trusted_prepare trusted_materialize
  auth_critical_check

# ---- 4-ev. THE EVIDENCE PATH (#638 §1, §3; 1.17) ------------------------------
# Reached only on an INHERITED bypass of a trip-wire PR with no hands-on file
# (§1b). It clears when EVERY item holds, and refuses naming each missing one:
#   (1) authority inherited today from the declared conductor: §1b's lineage
#       check (the chip spawn is the card-click evidence, G1)
#   (2) a POSITIVE /autoplan run record: the PR body's "Plan review:" section,
#       every line '/autoplan: <clean|narrowed|revised> — <run URL or run <id>>'
#       (1.16's parser, #631). The entry-skill fallback line is not a run, so it
#       does not count here
#   (3) an EXECUTOR-EMITTED CODEX-VERDICT PASS (provenance, #523 #538 #614): the
#       deciding block was posted by a writer (LCX 1.8a), as a comment that is
#       EXACTLY that one block (#538: no prose, no fence), with exactly the
#       field set codex-review.js 1.4 emits, in its order, an `executor:` line
#       naming it, and a `run:` id no other block on the PR carries (a copy of a
#       block is not a run). 0 Critical / 0 High, verdict PASS
#   (4) its targetSHA IS the head, or (1.19, #664) a commit that strict_carry
#       carries to the head: the review ran on the local branch before the base
#       was merged in. The looser no-delta carry alone never clears this item
#   (5) CI green on its own (no waiver), the head is the branch's tip, and the
#       branch is not behind its base
#   (6) at most 3 review ROUNDS (#638 §3): the distinct heads carrying a
#       writer's CODEX-VERDICT, in posting order, where a head that is only a
#       merge of the base into the previously reviewed head (no_delta_carry: the
#       PR's own diff unchanged) is a RE-VERIFICATION, not a round. Main moves
#       several times a day, so a PR re-reviewed after each base merge must not
#       reach the cap with no new findings (the conductor, 2026-10-23). A head
#       whose relation cannot be shown (a commit not fetched) counts: the
#       escalating direction. A fourth round is "needs Charles: review cap"
#   (7) the conductor's DRIFT RECORD for this head: an assistant Bash tool_use
#       in the CONDUCTOR's own transcript (the lineage declaration.sh reported),
#       whose command is exactly
#           echo DRIFT-CLEAN <owner/repo> #<PR> <head sha>
#       run after its §4.1 drift checklist came back clean. A user or peer turn
#       never counts, so a chip's SendMessage cannot write one. The residual is
#       the declarations' own: a process that appends raw lines to another
#       session's transcript file (declaration.sh, "what is closed").
# Provenance is a SHAPE check, stated as such: a writer who types the exact
# block, with a fresh run id, by hand still passes (#528's residual). What it
# closes is the observed class: hand-assembled blocks with prose, other fields
# or another reviewer's layout (LMZ #210), and copied blocks.
EV_FIELDS='route codex critical high verifiers effort security_review executor run targetSHA verdict'
# codex-review.js 1.9 (#420) adds the review's range: mode, reviewed-from,
# full-run, resolves. Either exact shape is a run of the executor.
EV_FIELDS_19='route codex critical high verifiers effort security_review executor run mode reviewed-from full-run resolves findings-digest targetSHA verdict'
# 1.32 (#868): codex-review.js 2.6's fix-only check after a base merge adds ONE
# line, `merged-base:`, which fixonly_chain checks is on the PR's base.
EV_FIELDS_26='route codex critical high verifiers effort security_review executor run mode reviewed-from full-run resolves findings-digest merged-base targetSHA verdict'
# run_ids — stdin: a block's lines -> the id of each run line, one per line, CR,
# leading and trailing whitespace dropped. The deciding block's id and every copy
# counted against it go through this one function (#654).
run_ids() { tr -d '\r' | sed -nE 's/^[[:space:]]*run:[[:space:]]*([A-Za-z0-9._-]+)[[:space:]]*$/\1/p'; }
evidence_check() {
  local miss='' body plan head_ref cross base_ref tip behind rounds i s prev shas='' reverify=0 run nwo lin id tx found=0 root want cmt shape bare carried=''
  # (2) /autoplan
  if gh_call pr view "$PR_ARG" --json body -q .body; then
    body=$GH_OUT
    plan=$(md_section "$body" 'plan review')
    if ! has_text "$plan"; then miss="$miss
  - /autoplan: the PR body has no \"Plan review:\" section ('/autoplan: <clean|narrowed|revised> — <run URL or run <id>>')"
    elif ! review_record "$plan" "$REC_PLAN"; then miss="$miss
  - /autoplan: the \"Plan review:\" section is not a positive run record ('$(printf '%s' "$REC_BAD" | cut -c1-80)')"
    fi
  else miss="$miss
  - /autoplan: the PR body could not be read (gh exit $GH_RC)"
  fi
  # (3) + (4) the deciding block: executor-emitted, on this exact head
  if [ -z "$CBLOCK" ]; then miss="$miss
  - CODEX-VERDICT: the deciding verdict is not a CODEX-VERDICT from /codex-review (a REVIEW-VERDICT or no block)"
  else
    if [ "$CX_SHA" != "$HEAD_SHA" ]; then
      if strict_carry "$CX_SHA" "$HEAD_SHA"; then
        carried=" (reviewed $CX_SHA, strictly carried, rule $NO_DELTA_RULE)"
        echo "[admin-merge-gate] evidence (4): CODEX-VERDICT CARRIED (strict, #664) from $CX_SHA to the head $HEAD_SHA." >&2
      else miss="$miss
  - CODEX-VERDICT: its targetSHA $CX_SHA is not the head $HEAD_SHA, and the strict carry does not hold (${SC_WHY:-no reason given}): re-run /codex-review on the head"
      fi
    fi
    [ "$CX_VERDICT" = PASS ] && [ "$CX_CRIT" = 0 ] && [ "$CX_HIGH" = 0 ] || miss="$miss
  - CODEX-VERDICT: not a PASS with 0 Critical / 0 High"
    shape=$(printf '%s\n' "$CBLOCK" | tr -d '\r' | awk '
      NR == 1 { if ($0 !~ /^<!-- CODEX-VERDICT v[0-9]+[[:space:]]*$/) bad = 1; next }
      /^-->[[:space:]]*$/ { done = 1; next }
      done { bad = 1; next }
      { k = $0; sub(/:.*/, "", k); keys = keys (keys == "" ? "" : " ") k }
      END { if (bad || !done) print "BAD"; else print keys }')
    [ "$shape" = "$EV_FIELDS" ] || [ "$shape" = "$EV_FIELDS_19" ] || { [ "$shape" = "$EV_FIELDS_26" ] && [ "$(cx_field "$CBLOCK" mode)" = fix-only ]; } || miss="$miss
  - CODEX-VERDICT provenance: the block's fields are not exactly codex-review.js 1.4's ($EV_FIELDS) or 1.9's ($EV_FIELDS_19), one per line, in that order"
    # 1.4 or later (codex r4 on #643): the first executor that stamps this shape.
    # A patch version (1.5.1) is a version too (#654): the first cut's regex took
    # only major.minor, so a patch release of the executor read as no executor.
    printf '%s\n' "$CBLOCK" | grep -Eq '^executor: codex-review\.js (1\.([4-9]|[1-9][0-9]+)|[2-9]\.[0-9]+|[1-9][0-9]+\.[0-9]+)(\.[0-9]+)?[[:space:]]*$' || miss="$miss
  - CODEX-VERDICT provenance: no 'executor: codex-review.js <version>' line of 1.4 or later (the first executor that emits this block)"
    # ONE normalisation for the id and for the copies counted against it (#654):
    # the parser took 'run: <id> ' with trailing whitespace while the counter
    # wanted the exact line 'run: <id>', so two copies of a block with a trailing
    # space both parsed and neither was counted. run_ids reads every run line of
    # a block the same way for both.
    run=$(printf '%s\n' "$CBLOCK" | run_ids | head -1)
    case $run in ????????*) ;; *) run='' ;; esac
    if [ -z "$run" ]; then miss="$miss
  - CODEX-VERDICT provenance: no 'run: <id>' line"
    else
      cmt=0
      for ((i = 0; i < ${#T_TYPE[@]}; i++)); do
        [ "${T_TYPE[$i]}" = C ] || continue
        printf '%s' "${T_BLK[$i]}" | tr '\034' '\n' | run_ids | grep -qxF -- "$run" && cmt=$((cmt + 1))
      done
      [ "$cmt" -le 1 ] || miss="$miss
  - CODEX-VERDICT provenance: run $run appears in $cmt blocks on this PR (a copied block is not a run)"
    fi
    bare=$(printf '%s\n' "$COMMENT_LINES" | awk -F'\t' -v want="$PICK_IDX" '
      function unesc(s,   n, P, i, o) {
        n = split(s, P, /\\\\/); o = ""
        for (i = 1; i <= n; i++) { gsub(/\\n/, "\n", P[i]); gsub(/\\t/, "\t", P[i]); gsub(/\\r/, "\r", P[i]); o = o (i > 1 ? "\\" : "") P[i] }
        return o }
      { sub(/\r$/, "") }
      $1 != want { next }
      { l = unesc($4); sub(/\r$/, "", l)
        if (l ~ /^[[:space:]]*$/) next
        if (!opened) { if (l ~ /^<!-- CODEX-VERDICT/) { opened = 1; next } bad = 1; next }
        if (closed) { bad = 1; next }
        if (l ~ /-->/) { closed = 1; if (l !~ /^-->[[:space:]]*$/) bad = 1 } }
      END { print (opened && closed && !bad) ? "bare" : "not" }')
    [ "$bare" = bare ] || miss="$miss
  - CODEX-VERDICT provenance: its comment is not the block alone (#538: post codex-review's verdictBlock as its own comment, nothing else in it)"
  fi
  # (5) CI, tip, up to date, and PINNED (#654): every check here is about
  # HEAD_SHA, and a hook cannot stop a push that lands after it returns. Only
  # --match-head-commit makes GitHub itself refuse the merge if the head moved
  # (its value was compared to HEAD_SHA, whole, before §3).
  [ "${CI_GREEN:-0}" = 1 ] || miss="$miss
  - CI: not green on its own (checks reported, all pass/skipping, at least one pass, no waiver)"
  [ "$INV_KIND" = P ] && [ "$MATCH_HEAD_N" = 1 ] || miss="$miss
  - pin: the merge is not pinned to the head it was checked at; run: gh pr merge $PR_ARG --admin --match-head-commit $HEAD_SHA"
  if gh_call pr view "$PR_ARG" --json headRefName,baseRefName,isCrossRepository -q '[.headRefName, .baseRefName, (.isCrossRepository | tostring)] | @tsv'; then
    IFS=$'\t' read -r head_ref base_ref cross <<EOF
$(printf '%s' "$GH_OUT" | tr -d '\r')
EOF
    if [ "$cross" != false ] || [ -z "$head_ref" ] || [ -z "$base_ref" ]; then miss="$miss
  - branch: the PR's head branch is not a branch of this repository, so its tip cannot be checked"
    else
      if gh_call api "repos/{owner}/{repo}/git/ref/heads/$head_ref" --jq .object.sha; then
        tip=$(lc "$(printf '%s' "$GH_OUT" | tr -d '\r\n')")
        [ "$tip" = "$HEAD_SHA" ] || miss="$miss
  - branch: the PR head $HEAD_SHA is not the tip of $head_ref ($(printf '%s' "$tip" | cut -c1-40))"
      else miss="$miss
  - branch: the tip of $head_ref could not be read (gh exit $GH_RC)"
      fi
      if gh_call api "repos/{owner}/{repo}/compare/$base_ref...$HEAD_SHA" --jq .behind_by; then
        behind=$(printf '%s' "$GH_OUT" | tr -d '\r\n')
        [ "$behind" = 0 ] || miss="$miss
  - up to date: the head is ${behind:-?} commit(s) behind $base_ref (merge $base_ref in, then re-review that head)"
      else miss="$miss
  - up to date: the comparison with $base_ref could not be read (gh exit $GH_RC)"
      fi
    fi
  else miss="$miss
  - branch: the PR's branch names could not be read (gh exit $GH_RC)"
  fi
  # (6) the review cap: rounds that carry the PR's own changes.
  # A verdict comment that was EDITED after posting refuses (codex r5 on #643): the
  # cap and the run-id check read the comments as they are now, so an edited block
  # could rewrite its round. GitHub keeps the edit flag (includesCreatedEdit).
  # RESIDUAL, stated: a DELETED comment leaves no trace these reads can see. Only a
  # writer can delete one, and a writer can already hand-type a PASS (#528); the
  # cap inherits that trust level until verdicts move to an append-only record.
  if gh_call pr view "$PR_ARG" --json comments -q '[.comments[] | select(.includesCreatedEdit == true) | select((.body // "") | test("<!-- (CODEX|REVIEW)-VERDICT"))] | length'; then
    case $(printf '%s' "$GH_OUT" | tr -d '\r\n') in
      0) ;;
      *) cat >&2 <<EOF
BLOCKED — needs Charles: an edited verdict.
A CODEX-VERDICT or REVIEW-VERDICT comment on PR $PR_ARG was edited after it was
posted, so the review rounds and run ids this gate reads cannot be trusted as
posted (#638 §3). Report this to your conductor as: "needs Charles: edited verdict — PR $PR_ARG".
EOF
         exit 2 ;;
    esac
  else miss="$miss
  - review cap: whether a verdict comment was edited could not be read (gh exit $GH_RC)"
  fi
  rounds=0; prev=''; bmr=0
  for ((i = 0; i < ${#T_TYPE[@]}; i++)); do
    [ "${T_TYPE[$i]}" = C ] || continue
    s=${T_SHA[$i]}
    case $s in -|'') continue ;; esac
    case " $shas " in *" $s "*) continue ;; esac
    shas="$shas $s"
    # 1.34 (#904): and each re-verification of a PASS after a real base move, by the
    # same test as the #420 cap (base_move_reverify), before #868's one free one.
    # 1.32 (#868): a full round on the PR's own diff after a base merge re-verifies
    # here too, by the same test as the #420 cap (base_merge_reverify), and ONCE.
    if [ -n "$prev" ] && no_delta_carry "$prev" "$s"; then reverify=$((reverify + 1))
    elif [ -n "$prev" ] && base_move_reverify "$i" "$s" "$(printf '%s' "${T_BLK[$i]}" | tr '\034' '\n')"; then reverify=$((reverify + 1))
    elif [ -n "$prev" ] && [ "$bmr" = 0 ] && base_merge_reverify "$prev" "$s" "$(printf '%s' "${T_BLK[$i]}" | tr '\034' '\n')"; then reverify=$((reverify + 1)); bmr=1
    else rounds=$((rounds + 1)); fi
    prev=$s
  done
  # (7) the drift record, in the conductor's own transcript
  nwo=''
  if gh_call repo view --json nameWithOwner -q .nameWithOwner; then nwo=$(printf '%s' "$GH_OUT" | tr -d '\r\n'); fi
  lin=$(printf '%s\n' "$DECL_OUT" | sed -n 's/^conductor_lineage=//p' | head -1)
  want="echo DRIFT-CLEAN $nwo #$PR_ARG $HEAD_SHA"
  root="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects"
  if [ -z "$nwo" ]; then miss="$miss
  - drift record: this repository's name could not be read, so no record can be matched"
  elif [ -z "$lin" ] || [ ! -d "$root" ]; then miss="$miss
  - drift record: the conductor's transcripts could not be found (lineage '${lin:-none}', $root)"
  else
    for id in $(printf '%s' "$lin" | tr ',' ' '); do
      case $id in ''|*[!A-Za-z0-9-]*) continue ;; esac
      tx=$(find "$root" -maxdepth 2 -name "$id.jsonl" -type f 2>/dev/null | head -1)
      [ -n "$tx" ] || continue
      if jq -e --arg w "$want" 'select(.type == "assistant") | .message.content[]? | select(type == "object" and .type == "tool_use" and .name == "Bash")
            | .input.command | select(type == "string") | gsub("^\\s+|\\s+$"; "") | select(. == $w)' "$tx" >/dev/null 2>&1; then
        found=1; break
      fi
    done
    [ "$found" = 1 ] || miss="$miss
  - drift record: the conductor has not recorded a clean drift checklist for this head. In the CONDUCTOR, after its §4.1 checklist is clean, run exactly:
      $want"
  fi
  if [ "${rounds:-0}" -gt 3 ]; then
    cat >&2 <<EOF
BLOCKED — needs Charles: review cap.
PR $PR_ARG has had $rounds CODEX-VERDICT review rounds on heads carrying its own
changes ($reverify base-merge re-verification(s) not counted), and a trip-wire PR
merges on evidence only within 3 (#638 §3). Past that, the human
decides. Report this to your conductor as: "needs Charles: review cap — PR $PR_ARG".
EOF
    exit 2
  fi
  if [ -n "$miss" ]; then
    cat >&2 <<EOF
BLOCKED — trip-wire evidence incomplete. PR $PR_ARG touches a stop-and-ask
trip-wire and this session's authority is INHERITED, so it merges only on the
evidence #638 lists, and this is missing:$miss
Supply each item and retry. Nothing here is waived by a human click: a trip-wire
merge either has all the evidence or goes to Charles.
EOF
    exit 2
  fi
  echo "[admin-merge-gate] §14 — TRIP-WIRE MERGED ON EVIDENCE (#638): PR $PR_ARG, head $HEAD_SHA, authority inherited from $DECL_AUTH ($TODAY): /autoplan record, codex-review run $run PASS on the head${carried}, CI green, tip and up to date, $rounds review round(s) + $reverify re-verification(s), conductor drift record. Record this line in the merge's §14 file and in the conductor's daily digest." >&2
}

if [ "$EVIDENCE_PATH" = 1 ]; then need_fns evidence_check md_section has_text review_record no_delta_carry rules_unmoved pure_merge_update strict_carry base_move_reverify bmr_merge_only cx_posted_at; evidence_check; fi

# ---- The head did not move under the checks (LCX 1.8b) -----------------------
# The last piece of evidence has been read. Before anything is allowed or
# written, the head must still be the one every check above was made against.
head_recheck

# ---- MERGE QUEUE MODE: the ENQUEUE-GATE marker, posted LAST (#800 PR F) --------
# Adopted from the liquid-referrals pilot ([MQ-1] PR B #349). The marker is the one
# comment the required merge_group check `Review verdict`
# (templates/merge-queue/review-verdict.sh) reads: it names the head every check
# above was made against and the base tip they judged. A push after this moves
# the head, the marker no longer matches, and the queue refuses the merge until
# this gate runs again. That closes the web-UI door: an enqueue from GitHub's page
# never ran this gate, so its head carries no marker and the queue ejects it.
# Called just before each final allow, after every check and every close-out
# write, so a marker never outlives a refused run (the pilot's codex
# cxr-2bc92a64). A marker that cannot be posted refuses the enqueue: the queue
# would refuse it anyway.
post_enqueue_marker() {
  [ "${AUTO_QUEUE:-0}" = 1 ] && [ "$INV_KIND" = P ] || return 0
  local mb mk
  mb=$(git -C "$PROJ" rev-parse -q --verify "refs/remotes/origin/${GATE_MQ_BASE:-}^{commit}" 2>/dev/null | tr -d '\r')
  printf '%s' "$mb" | grep -Eq '^([0-9a-f]{40}|[0-9a-f]{64})$' \
    || { echo "BLOCKED: PR $PR_ARG: origin/${GATE_MQ_BASE:-<base>} does not resolve here, so the ENQUEUE-GATE marker cannot name the base it was judged against. Run: git fetch origin, then retry." >&2; trap - EXIT; exit 2; }
  [ "$mb" = "${GATE_BASE_SHA:-}" ] \
    || { echo "BLOCKED: PR $PR_ARG: origin/$GATE_MQ_BASE moved while this gate ran (${GATE_BASE_SHA:-unread} -> $mb), so the checks above judged a different base than the marker would name. Retry the same command." >&2; trap - EXIT; exit 2; }
  mk="<!-- ENQUEUE-GATE v1 pr=$PR_ARG head=$HEAD_SHA base=$mb -->"
  # #871: a [fix] pass through a frozen queue is RECORDED in the same comment, on
  # its own lines after the marker, so it can be audited after the fact. The
  # marker line itself is unchanged: review-verdict.sh finds it by a search of the
  # body, so the record cannot change what the queue's check reads.
  if [ "${GATE_FIX_BYPASS:-0}" = 1 ]; then
    mk="$mk
<!-- ENQUEUE-GATE-FIX v1 pr=$PR_ARG head=$HEAD_SHA ledger=${PRSLOT_ISSUE:-} -->
Enqueued through a FROZEN queue (uat=red on ledger #${PRSLOT_ISSUE:-}) as \`[fix]\`: the title is a self-assertion the merge gate cannot verify. A human checks that this PR is the fix or the revert (#871)."
  fi
  if ! gh pr comment "$PR_ARG" --body "$mk" >/dev/null 2>&1; then
    cat >&2 <<EOF
BLOCKED: every check passed, but the ENQUEUE-GATE marker could not be posted on PR $PR_ARG.
The required merge_group check (Review verdict) merges only a head this gate has
marked, so without it the queue would eject the PR anyway. Check 'gh auth status'
and retry the same command.
EOF
    trap - EXIT; exit 2
  fi
  echo "[admin-merge-gate] mode=queue: ENQUEUE-GATE marker posted for $HEAD_SHA (base $mb). GitHub runs the required checks, Review verdict included, and merges; watch with: gh pr view $PR_ARG --json state,autoMergeRequest, or the merge queue page (gh 2.103 has no --json mergeQueueEntry, #859)" >&2
}

# ---- Which merges arm the ratchet (#371) -------------------------------------
# Every BYPASSING merge arms it, exactly as before. A plain merge arms it unless
# its diff affirmatively derives rigor:none — and that exemption is not a
# courtesy, it is what stops a regress. The close-out executor's own records land
# as a docs-only PR AFTER it reports COMPLETE and the marker is cleared; if that
# merge re-armed the ratchet, it would demand a close-out of the close-out, and
# every agent would learn to delete the marker by hand, which kills the ratchet
# for the merges it exists for. Fail-closed like §4a-ter: anything short of an
# affirmative `none` from a router that exited 0 arms it.
if [ "$BYPASS" = 0 ] && [ -n "${NO_REVIEW_EXEMPT:-}" ]; then
  echo "[admin-merge-gate] close-out ratchet NOT armed for PR $PR_ARG — a plain merge of a diff that derives rigor 'none' owes no close-out debt of its own." >&2
  post_enqueue_marker
  allow
fi

# ---- All preconditions hold: ask the --post half to arm, allow the merge ------
# PR_ARG is guaranteed non-empty here (unresolvable targets blocked above).
#
# THE ARM HAPPENS AFTER THE MERGE, NOT HERE (#476). Writing the marker at this
# point recorded debt for a merge that had not happened yet — and might never:
# the command could still fail, or the "command" could be a test payload a
# reviewer piped straight into this hook, which is how marketplace PR #94's own
# review planted debt for PR 81 and blocked the real merge. So this half writes
# an INTENT beside the marker, and the --post half (PostToolUse) turns it into
# debt only once gh confirms the PR is MERGED. An intent blocks nothing.
#
# The write is still LOAD-BEARING, and still checked (#181: on a read-only
# .claude the write failed, the status was discarded, and the gate allowed an
# irreversible merge while silently dropping the debt). No intent means the
# --post half arms nothing, so a gate that cannot write one refuses.
#
# NOT WIRED = ARM NOW. A fork that updates this script without registering the
# --post half would otherwise never arm anything, silently. So when the project
# settings do not register `admin-merge-gate.sh --post`, this half arms before
# the merge exactly as it used to, and says so. Registering it twice (project
# and user settings) is harmless: arm_marker adds one line per PR.
post_wired() {
  grep -Eqs 'admin-merge-gate\.sh"?[[:space:]]+--post' \
    "$PROJ/.claude/settings.json" "$PROJ/.claude/settings.local.json"
}
ratchet_fail() {
  cat >&2 <<RATCHET_FAIL
BLOCKED: every merge precondition passed, but the close-out ratchet could not be
$1 at $2.
That record is what refuses this PR's archive until its close-out reports
COMPLETE (#800), so allowing this merge would silently drop the close-out debt.
Fix the path (permissions / read-only mount / missing .claude), then retry.
RATCHET_FAIL
  trap - EXIT; exit 2
}
mkdir -p "${PENDING%/*}" 2>/dev/null
if post_wired; then
  # An intent is written only for a PR that is NOT already merged. Merging a
  # merged PR changes nothing and owes nothing, and it is the shape a test
  # payload naming an old PR takes: an intent for it would be armed by
  # sweep_intents() at the next merge, which is #476 again by another door.
  # If gh cannot answer, the intent is written: a lost close-out is the worse error.
  _pre_state=$(gh pr view "$PR_ARG" --json state -q .state 2>/dev/null) || _pre_state=''
  if [ "$_pre_state" = MERGED ]; then
    echo "[admin-merge-gate] PR $PR_ARG is already MERGED — this command owes no new close-out; no arm intent written." >&2
  else
    printf 'PR %s %s awaiting merge confirmation\n' "$PR_ARG" "$TODAY" > "$INTENT" 2>/dev/null \
      || ratchet_fail "prepared (intent)" "$INTENT"
  fi
else
  echo "[admin-merge-gate] NOTICE: 'admin-merge-gate.sh --post' is not registered as a PostToolUse hook in $PROJ/.claude/settings.json, so the close-out ratchet is armed NOW, before the merge runs — a merge that then fails, or a test payload, still leaves debt (#476). Merge .claude/hooks/settings-fragment.json to fix." >&2
  arm_marker "$PR_ARG" || ratchet_fail "armed" "$PENDING"
fi
post_enqueue_marker
allow
