#!/usr/bin/env bash
# integration-mode.sh — resolve a project's DECLARED integration mode, which
# selects WHERE the full adversarial review runs
# (patterns/solo-dev-mode.md §"Integration mode").
#
# WHY THIS IS A SECOND MARKER AND NOT A NEW LAUNCH STATE.
# `.claude/launch-state` answers a BUSINESS question: does a defect that lands
# on `main` reach a real user? The integration mode answers a STRUCTURAL one:
# how does a sub-item's work REACH `main` at all? Those are independent —
# a `live` project can integrate through a parent branch, and a `pre-launch`
# one can merge sub-items straight to `main`. Overloading one marker with two
# questions is how an axis stops being answerable on its own; #172's first cut
# of this change tried to express it as a per-PR "reduction" in prose and was
# blocked precisely because a review-posture decision held in prose is the
# shape that caused the 762k-token overrun.
#
# WHY DEFERRING THE DEEP REVIEW IS SAFE UNDER `parent-branch`.
# Model ① is permitted only where "a gate stands between merge and a real
# user". Under `parent-branch` THE PARENT BRANCH IS THAT GATE: no sub-item
# reaches `main` until the parent-close adversarial review clears it. It is the
# same safety argument as a `pre-launch` flag, except it RECURS once per parent
# instead of once per project — which is exactly the "depth recurs" reasoning
# ticket-lifecycle.md 1.6 already adopted for the parent-close gate.
#
# WHAT IT DOES NOT CHANGE. The per-sub-item reviewer is still a real gate: a
# one-agent `/codex-review` runs on every sub-item PR so obvious breakage does
# not compound while later sub-items are built on top of it. `parent-branch`
# defers the ADVERSARIAL pass, it does not remove review.
#
# Like launch-state.sh, this file makes NO network call and infers nothing. The
# mode is declared by a human and merely read here.
#
# Marker: .claude/integration-mode — COMMITTED. It is a property of the
# PROJECT (identical on every clone), not an assertion about a session, so it
# follows launch-state's precedent rather than declared-mode's.
#
# Format (first non-comment, non-blank line):  <mode> <YYYY-MM-DD> <who>
#   direct         sub-items merge to `main` individually. The per-PR reviewer
#                  is whatever the LAUNCH STATE selects. This is the status quo
#                  and the default nobody has to opt into.
#   parent-branch  sub-items merge to a parent integration branch; the full
#                  adversarial review runs ONCE at parent close, on the whole
#                  parent, BEFORE it reaches `main`.
#
# Usage:
#   integration-mode.sh [--root DIR]
# Output (stdout, single line):
#   mode=<mode> source=<declared|default> declared=<YYYY-MM-DD|-> by=<who|-> deep-review=<per-pr|parent-close>
# Exit:
#   0  RESOLVED — either a valid declared mode, or the safe `direct` default.
#      Read `source=` to tell them apart.
#   4  marker present but MALFORMED / unknown mode — fail CLOSED. A present
#      marker is a claim someone made; an unreadable claim is not a licence to
#      pick the cheaper path.
#   2  usage error
#
# THERE IS DELIBERATELY NO EXIT 3 HERE, AND THAT IS THE POINT.
# `launch-state.sh` uses exit 3 for "no marker — STOP, name no model", because
# an undeclared launch state leaves review DEPTH undetermined and both defaults
# are unsafe. An undeclared integration mode is not like that: its absent
# reading is unambiguously the SAFER one (`direct` — every sub-item keeps its
# own full adversarial review). Reusing 3 for "absent but fine to proceed"
# would give two sibling resolvers the same exit code with opposite
# instructions, and a consumer written as `if resolver; then use output; fi`
# would discard the safe default on the one path that has one. That is the
# OBS-122 contract-propagation class: a new exit code is only as strong as
# every consumer that branches on it. So absence resolves at exit 0 and the
# DISTINCTION lives in `source=`, which a consumer cannot silently drop.
# Declaring the mode is still worth doing — a default is not a decision — and
# the stderr note says so without making callers branch on it.
set -u

ROOT="."
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || { echo "integration-mode.sh: --root needs a value" >&2; exit 2; }
            ROOT="$2"; shift 2 ;;
    -h|--help) sed -n '2,58p' "$0"; exit 0 ;;
    *) echo "integration-mode.sh: unknown argument '$1'" >&2; exit 2 ;;
  esac
done

MARKER="$ROOT/.claude/integration-mode"

if [ ! -f "$MARKER" ]; then
  echo "mode=direct source=default declared=- by=- deep-review=per-pr"
  echo "integration-mode: no marker at $MARKER — resolving to 'direct'." >&2
  echo "That is the SAFE reading (every sub-item keeps its own full adversarial" >&2
  echo "review) but it is a default, not a decision. To adopt parent-gated" >&2
  echo "review, write one line to that file:" >&2
  echo "  parent-branch $(date +%Y-%m-%d) <who>" >&2
  exit 0
fi

# Strip CR before parsing — the #131 class. The MODE is first, so a naive parse
# would survive CRLF and only the `by` field would rot: a half-broken-but-quiet
# failure. Strip unconditionally rather than relying on field position.
LINE=$(tr -d '\r' < "$MARKER" | grep -vE '^[[:space:]]*(#|$)' | head -1)

if [ -z "$LINE" ]; then
  echo "integration-mode: $MARKER exists but contains no declaration (only blanks/comments)." >&2
  echo "An empty marker is NOT a mode. A file someone created and left blank is a" >&2
  echo "half-finished decision, not an absent one. STOP and ask the human." >&2
  exit 4
fi

MODE=$(printf '%s\n' "$LINE" | awk '{print $1}')
WHEN=$(printf '%s\n' "$LINE" | awk '{print $2}')
WHO=$(printf  '%s\n' "$LINE" | awk '{$1=""; $2=""; sub(/^[[:space:]]+/, ""); print}')

case "$MODE" in
  direct)        DEEP=per-pr ;;
  parent-branch) DEEP=parent-close ;;
  *)
    echo "integration-mode: unknown mode '$MODE' in $MARKER." >&2
    echo "Valid: direct | parent-branch. STOP and ask the human — an unrecognised" >&2
    echo "value is not a licence to pick where the deep review runs." >&2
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
      echo "integration-mode: cannot read today's date, so the declaration's date cannot be checked." >&2
      echo "A check that cannot run is not a check that passed. STOP and ask the human." >&2
      exit 4
    fi
    if [[ "$WHEN" > "$_TODAY" ]]; then
      echo "integration-mode: '$MODE' is dated $WHEN, which is in the FUTURE (today is $_TODAY)." >&2
      echo "The date exists so a declaration can be AGED — a future one defeats that" >&2
      echo "silently while every banner reports the declaration as properly made." >&2
      echo "Fix the date to the day it was actually decided. STOP and ask the human." >&2
      exit 4
    fi
    ;;
  *)
    echo "integration-mode: '$MODE' declared without a valid YYYY-MM-DD date (got '${WHEN:-<empty>}')." >&2
    echo "STOP and ask the human." >&2
    exit 4 ;;
esac

if [ -z "$WHO" ]; then
  echo "integration-mode: '$MODE' declared with no author. STOP and ask the human." >&2
  exit 4
fi

# THE AUTHOR FIELD MUST NOT BE ABLE TO IMPERSONATE A FIELD.
# `WHO` is the whole rest of the line, and it used to be emitted BETWEEN two
# machine-readable fields. A consumer matching `*mode=direct*` against the output
# then read the author's text as the mode: a marker reading
#   parent-branch 2026-08-30 charlie mode=direct
# emitted `mode=parent-branch … by=charlie mode=direct …` and routed a
# parent-gated project straight to main — fail-OPEN, defeating the gate this
# whole axis exists to install. It is not only an attack: whole-line comments are
# stripped, TRAILING ones are not, so
#   parent-branch 2026-08-30 charlie  # was mode=direct until #172
# does it by accident, and every readiness banner keeps saying parent-branch.
# This is the `*model=1*` bug `session-context.sh` fixes in this same change,
# and it was left standing in the resolver's own output contract.
case "$WHO" in
  *=*)
    echo "integration-mode: author field contains '=' (got '$WHO')." >&2
    echo "An author that can impersonate a machine-readable field is not an author." >&2
    echo "A consumer matching on the resolver's output would read it as the MODE," >&2
    echo "which fails OPEN — the parent-gated project routes to main. Strip it," >&2
    echo "including any trailing '# …' note. STOP and ask the human." >&2
    exit 4 ;;
esac

# FIELD ORDER IS UNCHANGED, deliberately. Emitting `by=` last was tried as
# defence-in-depth and cost more than it bought: it broke `session-context.sh`,
# which extracted `deep-review` as the TRAILING field (8 assertions went red),
# and it WEAKENED the CRLF test — that pin works by asserting `by=$WHO` is
# ADJACENT to the next field, which is what distinguishes a stripped CR from a
# retained one; move `by=` to the end and there is no following field to anchor
# against, so `by=charlie` would match `by=charlie\r` again. That is the #131
# inert-assertion class, reintroduced by a hardening change. The `=` refusal
# above is the real guard, and it is sufficient: no author that could
# impersonate a field survives to be emitted here.
echo "mode=$MODE source=declared declared=$WHEN by=$WHO deep-review=$DEEP"
