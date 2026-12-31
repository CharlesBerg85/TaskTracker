# lib-mask.sh — shared PATH-mask fixture helpers for the hook test suites (OBS-126).
#
# Several suites force a hook down a degraded branch (jq absent, gh absent, no JSON
# parser at all) by building a directory of tools and running the hook with `PATH` set
# to it. Two rules govern how that directory is built and how it is trusted, and both
# were learned the hard way. They are canon: patterns/hooks-guardrails.md §"Windows
# surface", revision 2.13.
#
# RULE 1 — BUILD FROM `#!/bin/sh` EXEC-WRAPPERS. NOT `ln -s`, and NOT `cp`.
#   `ln -s "$(command -v sed)"` breaks on Git Bash. `command -v sed` there reports
#   `/usr/bin/sed` while the only file on disk is `sed.exe` — Cygwin's `.exe` magic
#   lives in the MSYS *path layer*, not in the filesystem — so the link dangles: `ln`
#   succeeds, the directory looks fully populated, and nothing in it can execute.
#   (Where native symlinks are not permitted, `ln -s` fails outright and the directory
#   is simply empty — same end state.) A wrapper's `exec` goes back THROUGH the MSYS
#   path layer, so `.exe` resolution applies and the tool runs. A wrapper is also
#   executable on a `noacl` Git Bash mount whatever `chmod` did, because Cygwin sniffs
#   the leading `#!`.
#   `cp` is wrong for a different, older reason, recorded in run.sh: a copied macOS SIP
#   binary loses its signature and is killed (exit 137). A wrapper copies nothing.
#
# SHELL REQUIREMENT: bash. `mask_runs` relies on `enable -n` to stop a shell BUILTIN
# answering for a mask entry that does not exist, and `enable` is a bashism. Both suites
# that source this file are `#!/usr/bin/env bash`. A fork sourcing it from a POSIX `sh`
# would lose that defence SILENTLY (`|| true`), so the guard is asserted, not assumed —
# §(g) in capture-correction.test.sh fails if builtin shadowing ever answers.
#
# COUNTER IDIOM: mask_guard / mask_requires / mask_forbids increment $PASS/$FAIL (the
# run.sh idiom) AND return a status — 0 clean, 1 problem. The STATUS is the portable
# channel: this tree already carries two idioms (run.sh's PASS/FAIL, this suite's
# pass/fail), so a caller using the other one must be able to write
# `mask_guard … || no "…"` and have it work. The counters are defaulted so `set -u`
# does not abort, but a default alone would be FAIL-OPEN — the line prints, a brand-new
# global absorbs the count, and the suite exits 0 over a broken mask. That is rule (4)
# of hooks-guardrails rev 2.13 ("the helper enforcing the rules needs the same treatment
# as the rules") applied to this file.
#
# RULE 2 — A FIXTURE MUST ASSERT IT WAS BUILT, BY EXECUTING SOMETHING IN IT.
#   `command -v` is NOT an executability check: for a present-but-non-executable entry
#   bash's `command -v` NAMES the path while `exec` returns 126. Only running the tool
#   and reading the shell's own 127 (not found) / 126 (not executable) answers "can this
#   run?". And the assertion must AFFIRM: a guard shaped `if <probe>; then inconclusive;
#   else ok` reports a fixture whose probe could not run AT ALL as valid, which is how
#   the original defect stayed invisible. See patterns/sweep-and-verify-discipline.md
#   §"The instrument must see what it certifies".

# mask_tool <dir> <name> <target> — write ONE exec-wrapper into <dir>.
mask_tool() {
  # REPLACE the entry, never write THROUGH it. A bare `>` follows an existing symlink
  # and truncates its TARGET — the real system binary — while leaving the mask entry a
  # symlink. The `ln -sf` form this helper replaces used `-f` (unlink-and-replace) and
  # could not do that, so the migration would have introduced the hazard silently. Every
  # mask dir today is a fresh `mktemp -d`, but this is a shared helper vended to forks.
  rm -f "$1/$2" 2>/dev/null
  # SINGLE-quote the target in the generated wrapper. Inside DOUBLE quotes the shell
  # re-expands `$`, a backtick and `\` when the wrapper RUNS, so a target path holding
  # any of them would exec the wrong path or fail outright — and a `"` would end the
  # quoting entirely. Unreachable via `command -v` on standard coreutils, but this is
  # the helper vended to forks, and §(f) below asserts it rather than assuming it.
  # Embedded single quotes are closed-escaped-reopened, the POSIX '\'' idiom.
  local _t; _t=$(printf '%s' "$3" | sed "s/'/'\\\\''/g")
  printf "#!/bin/sh\nexec '%s' \"\$@\"\n" "$_t" > "$1/$2" || return 1
  # `chmod` can be inert on a `noacl` Git Bash mount — that is FINE there, because
  # Cygwin derives the x-bit from the leading `#!`. So a failed chmod is not an error
  # here; whether the entry can actually run is RULE 2's question, answered by
  # mask_problems executing it, not by this writer trusting its own chmod.
  chmod +x "$1/$2" 2>/dev/null || true
  [ -s "$1/$2" ]
}

# mask_build <dir> <tool>... — create <dir> and wrap each tool as resolved from the
# CURRENT PATH. Sets $MASK_ABSENT to the requested names this host has no path for
# (a missing coreutil, or a shell BUILTIN like `printf`, which needs no entry because
# the builtin wins under any PATH). Callers should surface $MASK_ABSENT as a note —
# it must be visible, but it is not a fixture defect: a tool absent from the host
# cannot be masked in, and a hook needing it would fail here mask or no mask.
mask_build() {
  local dir="$1" tool p; shift
  MASK_ABSENT=""
  mkdir -p "$dir" || return 1
  for tool in "$@"; do
    p="$(command -v "$tool" 2>/dev/null)"
    case "$p" in
      /*) mask_tool "$dir" "$tool" "$p" || return 1 ;;
      *)  MASK_ABSENT="$MASK_ABSENT $tool" ;;
    esac
  done
}

# mask_runs <PATH-value> <tool> — can <tool> actually RUN under this exact PATH?
# EXECUTES it and reads the shell's own not-found (127) / not-executable (126) codes;
# any other status means the binary ran. See RULE 2 — this must not be `command -v`.
#
# TWO probes, because 126/127 are not exclusively the shell's. A tool can exit 127 for
# its own reasons — a strict POSIX `env --version` treats `--version` as the UTILITY to
# run and exits 127 when no such utility exists — which would report a healthy fixture
# as unrunnable. So a 126/127 from the first probe is treated as INCONCLUSIVE, not as a
# verdict, and re-probed with a bare invocation (stdin closed, so nothing can block).
# Only when BOTH probes come back 126/127 is the tool called unrunnable. The fallback
# runs essentially never — on every platform in scope `--version` is answered by the
# tool itself — so its one side effect (a bare `mktemp` would create a temp file) is
# confined to a path that a healthy mask does not take.
mask_runs() (
  PATH="$1"; hash -r 2>/dev/null
  # Probe the PATH ENTRY, not a same-named shell builtin or a function the sourcing
  # suite happens to define (`ok`, `no`, `run`, `cmd`, `reset` all exist in the suites
  # that source this file). A bare-name invocation resolves those FIRST and reports
  # "the builtin ran" — a fail-open in the very guard this library installs, and one a
  # fork reaches directly: `mask_requires <path> <label> printf` would come back green
  # over a mask holding no such entry (run.sh drops `printf` from its lists for exactly
  # this reason). Measured over an EMPTY mask: without `enable -n`, printf/echo/test/
  # pwd/true all report RUNNABLE. Functions need no separate line — `command` already
  # suppresses function lookup (also measured). Both halves are pinned by §(g).
  enable -n "$2" 2>/dev/null || true
  # stdin is closed on BOTH probes: a tool that does not recognise `--version` may fall
  # through to reading standard input, and every masked tool (grep, awk, sed, cat, sort,
  # wc, tr, cut, uniq, comm, head) does exactly that with no file operand — inherited
  # stdin would hang the whole suite instead of returning a verdict.
  command "$2" --version </dev/null >/dev/null 2>&1
  rc=$?
  [ "$rc" -ne 127 ] && [ "$rc" -ne 126 ] && return 0
  command "$2" </dev/null >/dev/null 2>&1
  rc=$?
  [ "$rc" -ne 127 ] && [ "$rc" -ne 126 ]
)

# mask_problems <dir> <PATH-value> — THE decision every mask fixture makes, in one
# place so that both polarities are pinned by the SAME call: case 15 requires empty
# output, its regression case requires non-empty for a Git-Bash-shaped fixture.
# Echoes a complaint, or nothing. Checks, in order:
#   (a) the directory has entries at all — Git Bash where `ln -s` refuses outright
#       leaves it EMPTY, and an empty mask silently masks nothing;
#   (b) every entry is a real `#!/bin/sh` wrapper, not a symlink or a copy (RULE 1) —
#       this is the PORTABLE pin: it goes red on macOS and Linux the moment a fixture
#       is rebuilt with `ln -s`, instead of waiting for a Git Bash box to notice;
#   (c) every entry actually RUNS under <PATH-value> (RULE 2).
# Scoped to what is IN the directory, not to what was requested — see mask_build.
mask_problems() {
  local dir="$1" pathval="$2" entry name out="" n=0
  for entry in "$dir"/*; do
    { [ -e "$entry" ] || [ -L "$entry" ]; } || continue
    n=$((n+1)); name="${entry##*/}"
    if [ -L "$entry" ] || [ ! -f "$entry" ] || [ "$(head -c 2 "$entry" 2>/dev/null)" != '#!' ]; then
      out="$out $name(not-a-wrapper)"
    elif ! mask_runs "$pathval" "$name"; then
      out="$out $name(cannot-run)"
    fi
  done
  [ "$n" -gt 0 ] || out=" <empty — nothing was built, so nothing is masked>"
  printf '%s' "$out"
}

# mask_guard <dir> <PATH-value> <label> — mask_problems in the run.sh idiom
# (PASS/FAIL counters). Every mask must clear this before any case trusts it: a
# fixture that cannot run its tools makes the case it feeds VACUOUS, and a fail-open
# hook test is exactly where that is invisible — the hook is SUPPOSED to exit 0 there,
# so a mask that runs nothing still "passes".
mask_guard() {
  local problems; problems="$(mask_problems "$1" "$2")"
  if [ -n "$problems" ]; then
    FAIL=$(( ${FAIL:-0} + 1 )); echo "FAIL [mask fixture] $3:$problems (lib-mask.sh, OBS-126)"
    return 1
  fi
  PASS=$(( ${PASS:-0} + 1 ))
  return 0
}

# mask_absent_note <label> — surface what mask_build could NOT wrap. A missing name is
# not a fixture defect (a builtin needs no entry; an absent coreutil cannot be masked
# in), but it must be VISIBLE: silence here is how a case quietly changes meaning on a
# host that lacks a tool. $MASK_ABSENT is a single GLOBAL that every mask_build resets,
# so call this immediately after the build whose absences you mean to report — a
# build in between silently makes the note describe the wrong fixture (run.sh hit
# exactly that, and it is why the self-tests now run before any real mask is built).
mask_absent_note() {
  [ -z "${MASK_ABSENT:-}" ] || echo "note: [$1] no path on this host for:$MASK_ABSENT — not masked (builtins and absent coreutils)"
}

# mask_requires <PATH-value> <label> <tool>... — assert a tool the case DEPENDS ON is
# actually in the mask. mask_problems is scoped to what is IN the directory, so it can
# only judge entries that exist; it cannot know that a case needs one. Without this, a
# host missing `jq` silently degenerates the "gh absent, jq PRESENT" case into the
# "jq absent" case one block above — both expect exit 0, so the suite stays green while
# testing the same path twice.
mask_requires() {
  local pathval="$1" label="$2" tool missing=""; shift 2
  for tool in "$@"; do
    mask_runs "$pathval" "$tool" || missing="$missing $tool"
  done
  # $PASS/$FAIL are the caller's counters (run.sh idiom) and are defaulted, not assumed:
  # under `set -u` an unbound expansion aborts the script instead of reporting a failure.
  if [ -n "$missing" ]; then
    FAIL=$(( ${FAIL:-0} + 1 )); echo "FAIL [mask fixture] $label: the case DEPENDS on these, and the mask cannot run them:$missing — the case would silently test a different path (OBS-126)"
    return 1
  fi
  PASS=$(( ${PASS:-0} + 1 ))
  return 0
}

# mask_forbids <PATH-value> <label> <tool>... — the MIRROR of mask_requires: assert a
# tool the case depends on being ABSENT really is absent. Without it, a
# "jq unavailable" case whose mask gains jq silently becomes the "jq present" case one
# block over — both expect exit 0, so the suite stays green while testing the same path
# twice. That is the same vacuity mask_requires closes, in the other direction.
# Checks BOTH instruments because the hooks' own predicate is `command -v`: a forbidden
# name must neither RUN nor RESOLVE under the mask.
mask_forbids() {
  local pathval="$1" label="$2" tool present=""; shift 2
  for tool in "$@"; do
    mask_runs "$pathval" "$tool" && present="$present $tool(runs)"
    [ -z "$( PATH="$pathval"; hash -r 2>/dev/null; command -v "$tool" 2>/dev/null )" ] \
      || present="$present $tool(resolves)"
  done
  if [ -n "$present" ]; then
    FAIL=$(( ${FAIL:-0} + 1 )); echo "FAIL [mask fixture] $label: the case depends on these being ABSENT, and they are visible:$present — it would silently exercise a different path (OBS-126)"
    return 1
  fi
  PASS=$(( ${PASS:-0} + 1 ))
  return 0
}
