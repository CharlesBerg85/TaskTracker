#!/usr/bin/env bash
# launch-state.sh — resolve a project's DECLARED launch state, which selects the
# per-PR review model (patterns/solo-dev-mode.md §"Pre-cutover model").
#
# Why this exists (Harry's 2026-08-20 liquid-acre-wallet overrun audit):
# canon already said the review model is "a project-level decision recorded in
# the project's CLAUDE.md, not a per-session choice" — but nothing machine-
# readable held it, so an agent improvised. It probed production, got HTTP 200
# with live assets, concluded the pre-launch gate was already open, and switched
# the project to model ② — turning a ONE-TIME pre-cutover sweep cost into a
# PERMANENT per-PR adversarial tax (a 38-agent run, 762k generated tokens).
#
# The root error was category, not diligence: the precondition asks a BUSINESS
# question ("do real users reach a defect that lands on main?") and the agent
# answered it with a NETWORK question ("does the origin serve 200?"). Those come
# apart constantly and in both directions — a staging box serves 200 to nobody,
# and a soft-launched app 404s its marketing route while real money moves. A
# reachable origin is not a user, and a closed one is not a guarantee.
#
# So the state is DECLARED by a human and merely READ here. This script cannot
# and must not infer it. There is deliberately no network call in this file.
#
# Marker: .claude/launch-state — COMMITTED, unlike .claude/declared-mode.
# declared-mode is a per-session, per-machine assertion and is gitignored; the
# launch state is a property of the PROJECT, identical for every dev and every
# machine, and must survive a fresh clone. A gitignored launch state would be
# absent exactly when a new agent most needs it — which is the vacuum this
# closes.
#
# Format (first non-comment, non-blank line):  <state> <YYYY-MM-DD> <who>
#   pre-launch   a pre-launch gate exists; a defect on main reaches NO real
#                user. Model ① (codex per PR) is available; the pre-cutover
#                sweep is the backstop that makes it safe.
#   cutover      the sweep is running / the gate is coming down. Model ② —
#                cutover is when the backstop is being SPENT, not a window in
#                which to keep skipping depth.
#   live         real users. Model ② per PR, permanently.
#
# Usage:
#   launch-state.sh [--root DIR]    # resolve and print
# Output (stdout, single line):
#   state=<state> declared=<YYYY-MM-DD> by=<who> model=<1|2>
# Exit:
#   0  a valid declared state was read
#   3  NO marker — fail CLOSED. The caller STOPS and asks a human. It must NOT
#      default to a model: defaulting to ① silently buys the cheap reviewer
#      without the precondition anyone verified, and defaulting to ② is how the
#      overrun happened. Neither default is safe, so there is no default.
#   4  marker present but MALFORMED / unknown state — same stop, different
#      cause. Never degrades to a guess.
#   2  usage error
set -u

ROOT="."
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || { echo "launch-state.sh: --root needs a value" >&2; exit 2; }
            ROOT="$2"; shift 2 ;;
    -h|--help) sed -n '2,51p' "$0"; exit 0 ;;
    *) echo "launch-state.sh: unknown argument '$1'" >&2; exit 2 ;;
  esac
done

MARKER="$ROOT/.claude/launch-state"

if [ ! -f "$MARKER" ]; then
  echo "launch-state: NO DECLARED LAUNCH STATE at $MARKER." >&2
  echo "STOP and ask the human which state this project is in — do not infer it," >&2
  echo "and do NOT probe the site to find out. See patterns/solo-dev-mode.md" >&2
  echo '§"Pre-cutover model". Then write one line: `<pre-launch|cutover|live> '"$(date +%Y-%m-%d)"' <who>`' >&2
  exit 3
fi

# Strip CR before parsing. The #131 class: on a CRLF checkout the LAST field
# carries a trailing \r, so `charlie` != `charlie\r`. Here the STATE is first,
# so a naive parse would survive CRLF and only the `by` field would rot — which
# is precisely the kind of half-broken-but-quiet failure that made #131 invisible
# for weeks. Strip unconditionally rather than relying on field position.
LINE=$(tr -d '\r' < "$MARKER" | grep -vE '^[[:space:]]*(#|$)' | head -1)

if [ -z "$LINE" ]; then
  echo "launch-state: $MARKER exists but contains no declaration (only blanks/comments)." >&2
  echo "An empty marker is NOT a state. STOP and ask the human." >&2
  exit 4
fi

STATE=$(printf '%s\n' "$LINE" | awk '{print $1}')
WHEN=$(printf '%s\n' "$LINE"  | awk '{print $2}')
WHO=$(printf  '%s\n' "$LINE"  | awk '{$1=""; $2=""; sub(/^[[:space:]]+/, ""); print}')

case "$STATE" in
  pre-launch) MODEL=1 ;;
  cutover|live) MODEL=2 ;;
  *)
    echo "launch-state: unknown state '$STATE' in $MARKER." >&2
    echo "Valid: pre-launch | cutover | live. STOP and ask the human — an" >&2
    echo "unrecognised value is not a licence to pick a model." >&2
    exit 4 ;;
esac

# A declaration with no date cannot be aged, and one with no author cannot be
# questioned. Both are required — a half-filled marker is a malformed one.
case "$WHEN" in
  [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9])
    # SHAPE IS NOT ENOUGH — THE DATE MUST NOT BE IN THE FUTURE (OBS-161).
    # The date field exists for exactly one reason: so a declaration can be AGED,
    # so a reader can ask "who decided this, and how long ago?". A future date
    # answers that question with a lie and passes every shape check, while the
    # readiness banner reports the declaration as properly made. Found when a
    # parent-close review caught a marker dated one day ahead — a typo, not an
    # attack, which is the point: the failure mode is ordinary.
    #
    # ISO-8601 dates compare lexicographically, so this needs no date library and
    # no arithmetic. Today PASSES; tomorrow does not.
    #
    # `date` failing is treated as unreadable rather than as permission: without a
    # today to compare against, this check cannot run, and a check that cannot run
    # must not report success. Same fail-closed posture as a malformed marker.
    _TODAY=$(date +%Y-%m-%d 2>/dev/null || true)
    if [ -z "$_TODAY" ]; then
      echo "launch-state: cannot read today's date, so the declaration's date cannot be checked." >&2
      echo "A check that cannot run is not a check that passed. STOP and ask the human." >&2
      exit 4
    fi
    if [[ "$WHEN" > "$_TODAY" ]]; then
      echo "launch-state: '$STATE' is dated $WHEN, which is in the FUTURE (today is $_TODAY)." >&2
      echo "The date exists so a declaration can be AGED — a future one defeats that" >&2
      echo "silently while every banner reports the declaration as properly made." >&2
      echo "Fix the date to the day it was actually decided. STOP and ask the human." >&2
      exit 4
    fi
    ;;
  *)
    echo "launch-state: '$STATE' declared without a valid YYYY-MM-DD date (got '${WHEN:-<empty>}')." >&2
    echo "STOP and ask the human." >&2
    exit 4 ;;
esac

if [ -z "$WHO" ]; then
  echo "launch-state: '$STATE' declared with no author. STOP and ask the human." >&2
  exit 4
fi

echo "state=$STATE declared=$WHEN by=$WHO model=$MODEL"
