#!/usr/bin/env bash
# codex-lane.sh — the codex review lane's fixed setup steps, as plain allow-listed commands.
#
# Usage:
#   bash scripts/codex-lane.sh probe            is codex installed and authenticated? (prints codex=<path> auth=yes)
#   bash scripts/codex-lane.sh nonce            16 hex characters from the OS
#   bash scripts/codex-lane.sh toplevel         the repository root, as a literal path
#   bash scripts/codex-lane.sh rundir <sha12>   creates a private run dir and prints it as a literal path
#
# WHY (LCX 2.0t; #712 field cases, #713). A workflow lane is a background sub-agent.
# When one of its Bash calls needs approval, the prompt is raised where nobody is
# looking, and the call never returns: LMZ lost 3 of ~9 codex runs in 24h that way,
# each hanging on its first compound command (`mktemp -d "${TMPDIR:-/tmp}/…"`,
# `[ -n "$CODEX_API_KEY" ] || …`, `-C "$(git rev-parse …)"`). An allow rule cannot
# match a command built from `$(…)`, `${…}` or `||` chains, so the only reliable cure
# is a fixed script whose one command shape IS allow-listed. Each step here is the
# exact logic codex-review.js used to spell inline; the expansions now happen inside
# the script, where no permission check applies.
#
# Takes no free-form input: `rundir` accepts 12 hex characters and nothing else.
# Exit: 0 ok · 1 the probed thing is missing · 2 bad usage.
set -u
usage() { echo "usage: bash scripts/codex-lane.sh probe | nonce | toplevel | rundir <sha12>" >&2; exit 2; }
[ $# -ge 1 ] || usage
CMD=$1; shift
case $CMD in
  probe)
    [ $# -eq 0 ] || usage
    P=$(command -v codex 2>/dev/null) || { echo "codex=missing auth=unknown"; exit 1; }
    if [ -n "${CODEX_API_KEY:-}" ] || [ -n "${OPENAI_API_KEY:-}" ] || [ -f "$HOME/.codex/auth.json" ]; then
      echo "codex=$P auth=yes"; exit 0
    fi
    echo "codex=$P auth=missing"; exit 1 ;;
  nonce)
    [ $# -eq 0 ] || usage
    N=$(od -An -N8 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n')
    [[ $N =~ ^[0-9a-f]{16}$ ]] || { echo "codex-lane: could not read 8 random bytes" >&2; exit 1; }
    echo "$N" ;;
  toplevel)
    [ $# -eq 0 ] || usage
    git rev-parse --show-toplevel || exit 1 ;;
  rundir)
    [ $# -eq 1 ] || usage
    [[ $1 =~ ^[0-9a-f]{12}$ ]] || usage
    D=$(mktemp -d "${TMPDIR:-/tmp}/codexlane-$1-XXXXXXXX") || { echo "codex-lane: mktemp failed" >&2; exit 1; }
    chmod 700 "$D" 2>/dev/null
    echo "$D" ;;
  *) usage ;;
esac
