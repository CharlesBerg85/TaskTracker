# lib-hook-input.sh — tool-input parsing + the degraded-mode contract for the
# PreToolUse guards (issue #181). SOURCED, never executed; not chmod +x.
#
# THE DEFECT THIS EXISTS TO REMOVE. Every blocking guard opened with
# `command -v jq >/dev/null 2>&1 || exit 0`. Exit 0 from a PreToolUse hook is
# ALLOW, so on any machine where jq was not reachable *in the context the hooks
# actually run in* — the reported case is a Windows per-user PATH entry
# (%LOCALAPPDATA%\Microsoft\WindowsApps) that a child process does not inherit —
# every guard silently permitted everything it exists to refuse. Reproduced on
# this tree: the same force-push payload gives exit 2 with jq present and exit 0,
# with no output at all, on a jq-less PATH. The readiness checker never verified
# the dependency, so a project scored READY with the whole tier inert.
#
# THE CONTRACT. Two rules, and they are the whole design:
#
#   1. A GUARD MUST NOT REPORT A VERDICT IT DID NOT EARN. If it cannot read the
#      command, it does not get to say "allowed". It says so and refuses.
#   2. A GUARD MUST NOT BRICK THE HARNESS. It refuses only what it cannot clear;
#      everything it can still classify as outside its guarded set is allowed —
#      so the very commands that repair the machine keep working.
#
# Rule 1 alone gives a blanket exit 2 that blocks `brew install jq` and cannot be
# fixed from inside the session. Rule 2 alone is the defect. Holding both is what
# the parse-first / degraded-screen split below buys.
#
# DEGRADATION IS MEASURED ONCE, BY RUNNING A PARSER — never by `command -v`.
# PR #179's review confirmed the failure of the other shape: three call sites
# re-derived "is jq available?" three different ways, so a jq that was PRESENT
# BUT BROKEN (the Windows execution-alias stub) sent the guards down the
# jq-present branch with no raw fallback and no warning — silent blind
# enforcement, the exact shape being removed. `command -v` also cannot answer the
# question it looks like it answers: for a present-but-non-executable entry bash
# NAMES the path while `exec` returns 126 (OBS-126, lib-mask.sh RULE 2). So the
# single source of truth for "are we degraded?" is the exit status of
# hook_json_field, which is the status of a parser that actually ran.
#
# NO HAND-ROLLED JSON DECODING LIVES HERE, DELIBERATELY. PR #179 carried a `sed`
# escape-decoder as its fallback; its own adversarial review found the decoder
# produced three of five confirmed findings — `\\` resolved last so `\\n`
# injected a newline the real command never had, and a raw re-append re-exposed
# text the quote-blanking had neutralised, turning a block into an allow. A
# best-effort regex decoder inside a security guard is the same class as the
# defect being fixed: a check reporting a verdict it did not earn. Either a real
# parser answers, or we say we could not read it.

HOOK_INPUT_LIB_VERSION=1

# PATH-RESOLVED NAMES ONLY. Absolute fallbacks (/usr/local/bin/jq, the Windows
# WindowsApps and scoop shim paths) were implemented and then REMOVED, and the
# reason is worth keeping: they would rescue a machine whose PATH cannot see an
# installed jq, but they also make the degraded path UNREACHABLE under this
# repo's PATH-mask fixtures — masking PATH cannot hide /usr/local/bin/jq, so
# `mask_forbids … jq` would report a jq-less fixture while the guard quietly
# found one anyway, and every degraded-mode assertion would go vacuous together.
# Measured here: with the absolute list in place, the "no parser at all" mask
# still returned a parsed command. Trading a verifiable safety property for an
# uncertain rescue is the exact trade that let #181 hide, so the rescue is
# delivered by the MESSAGE instead — it diagnoses PATH-inheritance specifically
# and names the two repairs — and by check-solo-dev-setup.sh reporting NOT READY.
# If absolute candidates are ever reintroduced they must be absolute and fixed:
# never `./jq`, never $PWD-, repo- or CLAUDE_PROJECT_DIR-relative. A guard that
# searches a repo-controlled directory for its own parser is a hostile-repo
# code-execution path on every Bash call — worse than the defect being fixed.
hook_parser_candidates() { printf '%s\n' jq; }
# `python3` ONLY — bare `python` was offered here and removed, and the reason is
# the whole point of the sentinel below. Under Python 2 `json.load` returns
# `unicode`, so a type pin written as `isinstance(v, str)` is False, the program
# writes nothing and exits 0, and a caller reading status-0-plus-empty as "the
# command is empty" ALLOWS. On a no-jq, no-python3, Py2-`python` host (RHEL 7,
# Amazon Linux 2) that silently restored the #181 fail-open inside the library
# written to remove it. Python 2 is also EOL, and the suite's masks forbid
# `python`, so the rung could never have been exercised by a test.
# WINDOWS HAS NO `python3`, AND THIS LIST NAMED ONLY `python3` (#340, found in
# passing). App Execution Aliases put a NON-FUNCTIONAL `python3` on PATH that
# exits 49 without running anything, while the WORKING interpreter is spelled
# `python`. The `-c pass` probe below correctly rejects the stub — and then had
# no second candidate to fall back to, so on a Windows box with no jq this
# library had NO parser at all and every guard took the degraded path. The probe
# was right; the list it drew from was one name long.
#
# Safe to widen: the parse body below is deliberately py2/py3 compatible
# (`basestring` then `str`), so a bare `python` of either major version answers
# correctly. Each candidate is still executed before it is trusted — presence
# never implies function, which is the whole lesson of the stub.
hook_python_candidates() { printf '%s\n' python3 python py; }

# Every rung must PROVE it produced the value, not merely exit 0. This byte is
# written before the extracted string and stripped by the caller; output that
# does not carry it means that rung did not answer, whatever its exit status
# said. Without it, "the parser produced nothing" and "the field is genuinely
# absent" are the same observation — and the first must degrade while the second
# must allow. An absent field is still representable: the sentinel, then nothing.
HOOK_ANSWER_SENTINEL=$'\001'

# hook_undo_textmode <string>
#   Undoes the CRLF that a child process's TEXT-MODE stdout writes on Windows.
#
#   WHY THIS IS NOT COSMETIC. On Windows, stdout is opened in text mode, so an
#   LF *inside the decoded string* is written out as CRLF — by BOTH rungs, not
#   just jq:
#
#       $ printf '{"tool_input":{"command":"a\nb"}}' | jq -r ... | od -c
#       0000000   a  \r  \n   b
#       $ ... | python -c 'json.load(...)'          | od -c
#       0000000   a  \r  \n   b
#
#   A multi-line command therefore reached every guard with a CR sitting exactly
#   where the guards look. `git-doctrine-guard.sh` walks shell line
#   continuations, and a backslash followed by CR is NOT a continuation — the
#   backslash escapes the CR. So a prohibited command split across a
#   continuation was ALLOWED on Windows (exit 0) while blocking correctly on
#   Linux (#286). Seven suite cases failed on exactly that, and CI could never
#   see it because the arbiter runs Linux.
#
#   NARROW ON PURPOSE: CRLF -> LF, never "delete every CR". Text mode produces a
#   CR only ever immediately before an LF, so this exactly undoes the encoding
#   and leaves a lone CR — which text mode cannot have produced, and which a
#   payload could only carry deliberately — untouched. A blanket `tr -d '\r'`
#   would silently rewrite that authored byte, and this library's whole contract
#   is to hand back what the JSON said.
#
#   WHAT IT CANNOT DISTINGUISH, stated rather than papered over: a command whose
#   JSON genuinely contained CRLF is indistinguishable from one where text mode
#   added the CR, and both come back LF-only. That is the right answer for a
#   guard whose vocabulary is line- and word-oriented under LC_ALL=C — the
#   command means the same thing either way — but it IS a normalization, not a
#   pure decode, and a future consumer that needs the original bytes must not
#   assume otherwise.
#
#   Pure parameter expansion: no tr, no sed. This library is the one that runs
#   when PATH is masked, so it must not acquire a tool dependency to do it.
hook_undo_textmode() {
  local s=$1 prev
  # A FIXPOINT, not one pass — and the difference is a live force-push bypass.
  #
  # Text mode rewrites every LF it emits as CRLF, INCLUDING an LF that already
  # had a CR in front of it. So a command whose JSON *authors* `\r\n` arrives as
  # CR CR LF, and a single `${s//$'\r'$'\n'/$'\n'}` matches non-overlapping,
  # left to right: it consumes the SECOND CR+LF and leaves the first CR sitting
  # against the new LF. CRLF in, CRLF out.
  #
  # Measured on the first cut of this fix, end to end through
  # git-doctrine-guard.sh:
  #     `git push \` + authored LF    -> exit 2   BLOCKED
  #     `git push \` + authored CRLF  -> exit 0   ALLOWED
  # Same bypass, one JSON escape away, on the patch written to remove it. Found
  # by the cross-model reviewer on #288 and reproduced before this loop existed.
  #
  # Looping to a fixpoint converges: every pass that changes anything strictly
  # shortens the string, so CR^n LF collapses to LF and terminates.
  while
    prev=$s
    s=${s//$'\r'$'\n'/$'\n'}
    [ "$s" != "$prev" ]
  do :; done
  printf '%s' "$s"
}

# hook_json_field <raw-payload> <field>
#   Prints the STRING value of .tool_input.<field> (empty when absent or not a
#   string) and returns 0 — meaning A REAL PARSER RAN AND ANSWERED.
#   Returns 1 when no parser could answer. That status is the ONLY definition of
#   "degraded" in this codebase; callers must never re-derive it.
#
#   Both rungs are forced to agree on TYPE: jq's `// ""` alternative would pass a
#   number or a boolean straight through `-r`, while Python's `.get()` would hand
#   back a non-str, so the two parsers would extract different text for the same
#   payload and a fork's verdict would depend on which one happened to be
#   installed. Both are pinned to "the string, or empty".
hook_json_field() {
  local raw="$1" field="$2" p out
  # `for` over a command substitution, NOT a here-doc: a here-doc needs a
  # writable temp dir, and on a read-only or noexec TMPDIR bash fails with
  # "cannot create temp file for here document" — which would send the guard
  # down the degraded path while a perfectly good jq sat on PATH. Candidate
  # names are bare words, so word-splitting is safe and needs no temp file.
  for p in $(hook_parser_candidates); do
    [ -n "$p" ] || continue
    if out=$(printf '%s' "$raw" | "$p" -r --arg f "$field" \
        '"\u0001" + (if (.tool_input[$f] | type) == "string" then .tool_input[$f] else "" end)' 2>/dev/null); then
      case $out in
        "$HOOK_ANSWER_SENTINEL"*) hook_undo_textmode "${out#"$HOOK_ANSWER_SENTINEL"}"; return 0 ;;
      esac
    fi
  done
  for p in $(hook_python_candidates); do
    [ -n "$p" ] || continue
    # `-c pass` first: a Windows App-Execution-Alias `python3` RESOLVES on PATH
    # and exits without running anything, so only executing it answers "can this
    # parse?" (the same instrument problem as `command -v`, one tool over).
    "$p" -c 'pass' >/dev/null 2>&1 || continue
    if out=$(printf '%s' "$raw" | "$p" -c 'import sys, json
try: _text = basestring          # py2: json yields unicode, and `str` would miss it
except NameError: _text = str    # py3
d = json.load(sys.stdin)
v = d.get("tool_input") or {}
v = v.get(sys.argv[1]) if isinstance(v, dict) else None
sys.stdout.write("\x01" + (v if isinstance(v, _text) else ""))' "$field" 2>/dev/null); then
      case $out in
        "$HOOK_ANSWER_SENTINEL"*) hook_undo_textmode "${out#"$HOOK_ANSWER_SENTINEL"}"; return 0 ;;
      esac
    fi
  done
  return 1
}

# hook_probe_toolchain — known-answer probes for the tools the RULES depend on.
# A broken `grep` makes every `if … grep -Eq` matcher evaluate FALSE and a broken
# `sed` empties the quote-blanked $SCAN, so every rule misses and the guard
# allows: the #181 defect one dependency over, and the EXIT trap does NOT catch
# it (measured: with `set -u` and no `set -e`, a failed command does not abort —
# the script continues and reaches the allow). So the tools are EXECUTED against
# a known answer and the answer is read, rather than looked up.
# Returns 1 and names the tool on stdout when one of them cannot be trusted.
hook_probe_toolchain() {
  printf 'x' | grep -q 'x' 2>/dev/null || { printf 'grep'; return 1; }
  [ "$(printf 'a' | sed 's/a/b/' 2>/dev/null)" = 'b' ] || { printf 'sed'; return 1; }
  return 0
}
hook_probe_awk() {
  [ "$(printf 'a\n' | awk '{print $1}' 2>/dev/null)" = 'a' ] || { printf 'awk'; return 1; }
  return 0
}

# hook_degraded_message <hook-name> <what-still-works>
# Printed on the BLOCK path. Two audiences: a human whose machine is misconfigured
# and an AI agent that must recover with no human present. The agent's whole
# recovery depends on knowing (a) that this is not a doctrine verdict on its
# command, (b) that other commands still work so it may run the installer, and
# (c) that the fix needs a session restart — without (c) it applies the correct
# fix, retries, is blocked again, and concludes the fix was wrong.
# "install jq" alone is the WRONG diagnosis for the reported machine, where jq is
# already installed and simply not on the hook's inherited PATH, so the two causes
# are separated and the evidence to tell them apart is printed.
hook_degraded_message() {
  # printf is a BUILTIN: this message exists for the case where PATH is the
  # problem, so it must not need a PATH lookup to be printed. Emitting it
  # through `cat` meant that on a genuinely empty PATH the guard refused with
  # no recovery text — the refusal survived and the teaching did not.
  printf '%s\n' \
    "BLOCKED — guard degraded. This is NOT a verdict on your command." \
    "" \
    "$1 could not read the command it was asked to check: no working JSON" \
    "parser was reachable from this hook, so it cannot tell a prohibited command from" \
    "a safe one. It refuses rather than guess. Before issue #181 it would have ALLOWED" \
    "this silently, which is the defect being fixed." \
    "" \
    "Parsers tried (each EXECUTED, not just looked up): jq, python3 — none ran." \
    "PATH as THIS HOOK received it:" \
    "  ${PATH:-<empty>}" \
    "" \
    "FIX A — installed, but this hook's PATH cannot see it. The common case on" \
    "Windows: per-user PATH entries (%LOCALAPPDATA%\\\\Microsoft\\\\WindowsApps, scoop" \
    "shims) are not inherited by hook child processes. Check first:" \
    "  command -v jq python3      # prints a path? then it IS installed and" \
    "                             # reinstalling will NOT fix this." \
    "Put that directory on the MACHINE PATH, or add it to .claude/settings.json:" \
    "  \"env\": { \"PATH\": \"<that directory>:\\${PATH}\" }" \
    "Then RESTART THE SESSION — hooks inherit the environment they were started with," \
    "so the change is inert until the harness restarts." \
    "" \
    "FIX B — nothing installed. EITHER parser satisfies this guard:" \
    "  macOS          brew install jq" \
    "  Debian/Ubuntu  sudo apt-get install -y jq" \
    "  Fedora/RHEL    sudo dnf install -y jq" \
    "  Alpine         apk add jq" \
    "  Windows        winget install jqlang.jq        (then restart the session)" \
    "" \
    "STILL WORKS — you do not need a human to run the fix above. $2" \
    "While degraded the screen is a RAW SUBSTRING test with no argv parsing, so text" \
    "that merely MENTIONS those words trips it (a commit message, a doc edit, a grep" \
    "pattern). Route the text through a file to avoid it, e.g. git commit -F <file>." \
    "" \
    "If the command is genuinely required and no parser can be installed, the HUMAN" \
    "runs it out-of-band. Do not edit, unwire, or chmod -x this hook." >&2
}

# hook_advisory_once <hook-name> — the ALLOW-path notice. Silence is what made
# #181 invisible, but a line on every Bash call is banner-blindness plus a fork
# per call, and on the allow path it never enters the agent's context anyway. So:
# once per session, best-effort, and STRUCTURALLY INCAPABLE of blocking — it runs
# only after the trap is disarmed, and every failure inside it degrades to
# "print the line again", never to an error. The session key cannot come from the
# payload: not being able to read the payload is the definition of this path.
hook_advisory_once() {
  local key stamp
  # Keyed on the PARENT PID as well as the session, because CLAUDE_SESSION_ID is
  # not exported to hooks (the session id arrives inside the payload, which on
  # this path is precisely what could not be read). Keyed on the project alone,
  # the stamp was written once and suppressed the notice in every later session —
  # "once per session" in the comment, once per project forever in fact.
  key="${CLAUDE_SESSION_ID:-${PPID:-0}-${CLAUDE_PROJECT_DIR:-.}}"
  stamp="${TMPDIR:-/tmp}/.lettuce-hook-degraded-$(printf '%s' "$key" | tr -c 'A-Za-z0-9_-' '_' 2>/dev/null || printf 'default')"
  # `mkdir` is the lock, not a file write: it is atomic, it FAILS on an existing
  # entry instead of following it, and it cannot be used to create a file at a
  # symlink's target. A pre-created path now costs one extra notice, not silence.
  # A failed mkdir means "already told this session" ONLY if what is there is a
  # real directory we could have made. A planted file or symlink is not our
  # marker, and honouring it would let anyone who can write $TMPDIR silence
  # this notice permanently — the same silence #181 removes, by a cheaper route.
  mkdir "$stamp" 2>/dev/null || { [ -d "$stamp" ] && [ ! -L "$stamp" ] && return 0; }
  printf '[%s] DEGRADED: no JSON parser (jq/python3) runs from this hook — guards REFUSE instead of inspect. See .claude/hooks/lib-hook-input.sh, or run: bash .claude/hooks/check-solo-dev-setup.sh\n' "$1" >&2
  return 0
}

# Sentinel — LAST LINE ON PURPOSE. A library truncated anywhere above this point
# leaves it unset, which is how callers detect a partial vend rather than trusting
# that the one function they happened to check is present. PR #179's second review
# confirmed exactly that hole: the guard verified `hook_command` while line 52
# called `hook_scan_text`, so a library truncated between the two passed the check
# and force-push exited 0.
# hook_strip_heredocs <command-text>
#   Prints the command with every HEREDOC BODY removed, so a guard's trigger
#   scan sees only what the shell would RUN — never what the command WRITES.
#
#   WHY THIS IS SHARED (#326). PR #315 taught admin-merge-gate.sh that a heredoc
#   body is data, after DOCUMENTATION ABOUT A PRIVILEGED MERGE was read as
#   performing one — four times in one session, including the gate refusing to
#   let the bug report about itself be filed. That fix landed in one guard and
#   not its sibling: worktree-hygiene-guard.sh carried none of it, and on
#   2026-09-10 it refused a `cat` writing a markdown file because the FILE'S
#   TEXT contained a commit example. Two hand-maintained copies is how they
#   diverged, so there is now one.
#
#   THE SAFETY DIRECTION IS DELIBERATE. If this function is missing — an old or
#   truncated library — a caller that cannot find it must scan the RAW command.
#   No stripping means heredoc bodies are still scanned, which is MORE blocking,
#   not less. The degraded direction is fail-closed, which is why this may live
#   in the library at all while the JSON skeleton may not.
#
#   STRIPPING IS NOT A WIDENING. A command carrying heredoc prose AND a real
#   invocation still triggers on the invocation — both guards pin that with
#   their own case, so nothing hides behind a heredoc.
#
#   Handles <<TAG, <<'TAG', <<"TAG" and <<-TAG. A <<-TAG terminator may be
#   indented, so the closing line is compared with surrounding whitespace
#   trimmed.
hook_strip_heredocs() {
  printf '%s' "$1" | awk '
    BEGIN { intag = "" }
    intag != "" {
      line = $0; sub(/^[ 	]+/, "", line); sub(/[ 	]+$/, "", line)
      if (line == intag) { intag = "" }
      next                                   # drop every body line
    }
    {
      print
      if (match($0, /<<-?[ 	]*'"'"'?"?[A-Za-z_][A-Za-z0-9_]*'"'"'?"?/)) {
        t = substr($0, RSTART, RLENGTH)
        gsub(/^<<-?[ 	]*/, "", t); gsub(/['"'"'"]/, "", t)
        intag = t
      }
    }'
}

# hook_json_top <raw-json> <field>
#   hook_json_field's twin for a TOP-LEVEL key (session_id, transcript_path, cwd,
#   prompt) — the harness puts those beside tool_input, not inside it. Same
#   contract, same rungs, same type pin: prints the string value (empty when
#   absent or not a string) and returns 0 iff a real parser answered; returns 1
#   when none could. A caller must read status 1 as "could not read", never as
#   "the field is empty".
hook_json_top() {
  local raw="$1" field="$2" p out
  for p in $(hook_parser_candidates); do
    [ -n "$p" ] || continue
    if out=$(printf '%s' "$raw" | "$p" -r --arg f "$field" \
        '"\u0001" + (if (.[$f] | type) == "string" then .[$f] else "" end)' 2>/dev/null); then
      case $out in
        "$HOOK_ANSWER_SENTINEL"*) hook_undo_textmode "${out#"$HOOK_ANSWER_SENTINEL"}"; return 0 ;;
      esac
    fi
  done
  for p in $(hook_python_candidates); do
    [ -n "$p" ] || continue
    "$p" -c 'pass' >/dev/null 2>&1 || continue
    if out=$(printf '%s' "$raw" | "$p" -c 'import sys, json
try: _text = basestring
except NameError: _text = str
d = json.load(sys.stdin)
v = d.get(sys.argv[1]) if isinstance(d, dict) else None
sys.stdout.write("\x01" + (v if isinstance(v, _text) else ""))' "$field" 2>/dev/null); then
      case $out in
        "$HOOK_ANSWER_SENTINEL"*) hook_undo_textmode "${out#"$HOOK_ANSWER_SENTINEL"}"; return 0 ;;
      esac
    fi
  done
  return 1
}

# hook_state_dir [proj] — the ONE definition of canon's REPO-LEVEL state
# directory: <git-common-dir>/lettuce, the one place every worktree of a clone
# shares. Echoes the absolute directory (it does not create it); status 1,
# printing nothing, when git-common-dir cannot be resolved. Callers must NOT
# substitute a guessed path on status 1. Shared by the close-out ratchet below
# and by the declaration records, so the directory is defined once, not twice.
#
# `cd` resolves the answer whether git printed it relative (".git", from the
# main tree, and relative to <proj> because of -C) or absolute, and on every
# git version — `--path-format=absolute` needs 2.31. `pwd -P` resolves symlinks,
# so a clone reached through a symlink and through its real path yields ONE
# directory, not two (PR #444 review: two spellings would split the ratchet).
hook_state_dir() {
  local proj="${1:-.}" gcd abs
  gcd=$(git -C "$proj" rev-parse --git-common-dir 2>/dev/null) || return 1
  [ -n "$gcd" ] || return 1
  abs=$(cd "$proj" 2>/dev/null && cd "$gcd" 2>/dev/null && pwd -P) || return 1
  [ -n "$abs" ] || return 1
  printf '%s/lettuce\n' "$abs"
}

# hook_closeout_marker [proj] — where the close-out ratchet lives: the
# DIRECTORY "$(hook_state_dir)/pending-closeout.d", holding ONE FILE PER PR
# owed (PR-<n>). Prints its absolute path; status 1, printing nothing, when
# hook_state_dir cannot resolve.
#
# ONE FILE PER PR, NOT ONE SHARED FILE (PR #444 final review, verified High).
# A shared marker needs a read-modify-write to clear one PR's line, and a
# concurrent arm appending another PR's line in that window was lost. With a
# file per PR, arming creates a file and clearing deletes only its own, so
# there is no shared read-modify-write left to race: the race is gone by
# construction, not by a lock (the OBS-306 lesson).
#
# REPO-LEVEL, NOT PER-WORKTREE (liquid-acre-wallet CLAUDE.md, solo-dev 5(b)).
# The marker used to be "$CLAUDE_PROJECT_DIR/.claude/pending-closeout", and
# CLAUDE_PROJECT_DIR is the session's WORKTREE — so every worktree had its own
# ratchet, and session B's merge never saw the close-out debt session A left in
# its worktree. Parallel worktrees are the normal case, so the ratchet ("don't
# pull the next subitem while a close-out is INCOMPLETE") bound almost nothing.
# git-common-dir is the one directory every worktree of a clone shares.
# A caller that gets status 1 must not skip the ratchet: it falls back to the
# legacy path below and SAYS that it fell back (a degraded fallback).
hook_closeout_marker() {
  local dir
  dir=$(hook_state_dir "${1:-.}") || return 1
  printf '%s/pending-closeout.d\n' "$dir"
}
# The pre-2026-09-26 per-worktree location. Still CHECKED (a marker armed by an
# older gate is still close-out debt) and used as the fallback when the
# repo-level path cannot be resolved; never armed while the repo-level one can be.
hook_closeout_legacy_marker() { printf '%s/.claude/pending-closeout\n' "${1:-.}"; }
# Every worktree's legacy marker, one path per line. An older gate armed the
# marker in whichever worktree ran the merge, so after an upgrade that debt is
# only visible to a gate that looks in EVERY worktree (PR #444 review). Empty,
# never an error, when git cannot list worktrees; the caller still checks its own.
hook_closeout_legacy_markers_all() {
  git -C "${1:-.}" worktree list --porcelain 2>/dev/null \
    | sed -n 's/^worktree //p' \
    | while IFS= read -r _w; do printf '%s/.claude/pending-closeout\n' "$_w"; done
}
HOOK_INPUT_LIB_LOADED=1
