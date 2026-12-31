#!/bin/bash
# pickup-declaration gate — the ENTRY half of the enforcement tier (#295, #301).
#
# THE GAP THIS FILLS. Every other PreToolUse matcher in this repo is `Bash` or
# `Skill`, so the tier governs merge, git destructive ops, secrets and
# Skill-invocation-when-gstack-is-missing. NOTHING fires between "agent is
# briefed on a ticket" and "agent edits code" — GATE 0 and GATE 1 are prose-only
# at the exact moment they are load-bearing. That is the same finding the
# 2026-07-10 enforcement-coverage audit made about conditions 2 and 3
# ("prose-only at the precise moment --admin bypasses branch protection"),
# applied to the END of the workflow and never to the front.
#
# Three sessions in one day skipped the entire chain — a brief carrying its own
# loop, a terse "finish it", and a go-ahead on already-written code. gstack was
# healthy in all three. They did not abandon the chain; the route that indexes it
# was never named, so the chain was never looked up.
#
# ── SHADOW MODE, AND WHY IT SHIPS THIS WAY FIRST ───────────────────────────
# This hook DOES NOT BLOCK. It exits 0 on every path and writes an observation
# to stderr when it sees a code edit with no pickup declaration on disk.
#
# That is deliberate, not unfinished. A wrong checker misses a defect; a wrong
# PreToolUse arm on Edit/Write stops EVERY file edit in the session — including
# the edit that would fix this hook. So the blocking version has to hold the full
# degraded-mode contract in lib-hook-input.sh (a guard must not report a verdict
# it did not earn, and must not brick the harness), and that version deserves a
# real review. An OBSERVER needs none of it: with no verdict to give, an
# unparseable payload simply produces no observation, which is already correct.
#
# Flip to blocking by setting PICKUP_GATE_ENFORCE=1 in the environment — the
# decision below is already written; only the exit code is withheld. Do that
# after a session's worth of real output shows the scope heuristic is right.
set -u

# Drain stdin BEFORE any exit — leaving it unread gives the harness EPIPE on its
# write. Join across NUL the way the sibling guards do: valid JSON cannot contain
# a raw NUL, so joining is lossless for real payloads and safer for malformed
# ones (a lone leading NUL used to truncate the whole thing to empty).
RAW=''; _seg=''
while IFS= read -r -d '' _seg; do RAW="$RAW$_seg"; done
RAW="$RAW$_seg"
[ -n "$RAW" ] || exit 0

PROJ="${CLAUDE_PROJECT_DIR:-.}"
MARKER="$PROJ/.claude/current-ticket"
TODAY=$(date +%F 2>/dev/null || echo '')

# FAST PATH, and it is the overwhelmingly common one: a declaration is on disk
# and current. Costs one stat and one grep per edit and then gets out of the way.
# An edit-time hook is paid on the most frequent tool call in any session, and
# #290 already records that a synchronous guard's cost is charged to every call.
# THE MARKER MUST NAME A REAL ROUTE, not merely carry today's date. Without
# this the two halves of the mechanism are not wired: the doors specify
# ROUTE / CHAIN / GATES and the gate would accept a file containing the letter
# "x", so the format the docs demand would be decorative and an agent could
# satisfy the control with anything. That is the self-certifying shape this repo
# already refuses for .claude/declared-mode. The route set is the seven, matched
# case-insensitively and anywhere on the line, because the declaration is prose
# an agent writes rather than a fixed field.
ROUTES='TYPO/DOC|BUG FIX|UI FEATURE|SCHEMA/MIGRATION|AUTH/SECURITY|ARCHITECTURE|STANDARD FEATURE'
marker_is_current() {
  [ -f "$MARKER" ] || return 1
  [ -n "$TODAY" ] || return 1
  grep -q "$TODAY" "$MARKER" 2>/dev/null || return 1
  LC_ALL=C grep -Eqi "$ROUTES" "$MARKER" 2>/dev/null || return 1
  return 0
}

if marker_is_current; then
  exit 0
fi

# ── which file is being written? ───────────────────────────────────────────
# Extract file_path's own JSON string value. Deliberately NOT a whole-payload
# scan: the payload carries `cwd`, `transcript_path` (which embeds the
# dash-encoded cwd) and an agent-written `description`, so screening the blob
# reports on a developer whose repos merely live under a path that looks like
# code. The key is matched WITH its colon because JSON is whitespace-insensitive
# there and a colon-glued `"file_path":"` misses `"file_path": "`.
#
# WALK EVERY OCCURRENCE until one is a KEY. Taking the first match is the hole
# that bypassed all four sibling guards: `description` is free text the agent
# writes on EVERY call, so {"description":"file_path", …, "file_path":"src/x.ts"}
# made the scan read the decoy, find no colon, and give up — going SILENT on a
# real code edit. Found here by mutation, before the blocking version could
# inherit it. A key is followed by optional whitespace and a colon; a value is
# not.
FP=''
_rest="$RAW"
while :; do
  case $_rest in *'"file_path"'*) ;; *) break ;; esac
  _rest=${_rest#*'"file_path"'}
  _ws=${_rest%%[!$' \t\n\r']*}
  case ${_rest#"$_ws"} in
    :*) ;;
    *) continue ;;                     # a VALUE, not a key — keep walking
  esac
  _rest=${_rest#"$_ws"}; _rest=${_rest#:}
  _rest=${_rest#"${_rest%%[!$' \t\n\r']*}"}
  case $_rest in
    '"'*) _rest=${_rest#'"'}; FP=${_rest%%'"'*}; break ;;
    *) continue ;;
  esac
done

# No readable path = no observation. An observer that cannot see the target has
# nothing useful to say, and guessing here is what would make the blocking
# version dangerous.
[ -n "$FP" ] || exit 0

# Normalise Windows separators so one heuristic covers both platforms — the
# exact class that made check-canon-claims' exclusions dead letters (#283).
FP_N=${FP//\\//}

# ── scope: only work that is plausibly TICKETED CODE ───────────────────────
# Fire narrowly. Docs, records, scratch and dotfile config are edited constantly
# outside any ticket, and an observation on those is noise that trains the reader
# to ignore the channel — the erosion hooks-guardrails 2.16(a) warns about.
case $FP_N in
  */docs/*|docs/*|*.md|*.mdx)                       exit 0 ;;  # docs + every record
  */.claude/*|.claude/*)                            exit 0 ;;  # markers, hooks, workflows
  */scratchpad/*|*/tmp/*|/tmp/*|*/AppData/Local/Temp/*) exit 0 ;;  # scratch
  # Lockfiles and free text are never ticketed code. NOTE what is deliberately
  # NOT excluded here: .json / .yml / .tsv. A first cut lumped them in as
  # "config" and that was wrong — a route table, a CI workflow or a schema is
  # exactly the consequential change a route is supposed to govern, and
  # route-table.tsv in this repo IS the security classifier. Excluding them
  # would have made the gate silent on the highest-stakes edits it can see.
  *.lock|*.txt|*.log)                               exit 0 ;;
  # In scope. The data formats are here DELIBERATELY and it took two passes to
  # get right: a first cut excluded .tsv/.json/.yml as "config", which would
  # have made the gate silent on route-table.tsv — the file that decides how
  # risky every other change is — and on CI workflows and schemas. Dropping
  # them from the exclusion list was NOT enough; anything not named here falls
  # to the catch-all and stays quiet, so they have to be listed.
  #
  # Some of these will be noise (package.json, tsconfig.json are edited
  # routinely and outside any ticket). That is precisely what shadow mode is
  # for: the cost of a wrong observation is one line in a log, and the cost of
  # silence is no evidence at all. The trail decides which stay.
  *.ts|*.tsx|*.js|*.jsx|*.mjs|*.cjs|*.py|*.rb|*.go|*.rs|*.java|*.kt|*.swift|*.sh|*.bash|*.sql|*.css|*.scss) ;;
  *.tsv|*.json|*.yml|*.yaml|*.toml) ;;
  Makefile|*/Makefile|Dockerfile|*/Dockerfile|*.tf|*.proto) ;;
  *)                                                exit 0 ;;  # unknown = quiet
esac

# ── the observation ────────────────────────────────────────────────────────
# THREE states, not two. Adding the route requirement split "not current" into
# two different causes, and reporting the wrong one is the #284 class — a label
# that names something other than what actually happened, which sends the reader
# to fix the wrong thing.
if [ ! -f "$MARKER" ]; then
  REASON=absent
  WHY="no .claude/current-ticket declaration exists"
elif [ -n "$TODAY" ] && ! grep -q "$TODAY" "$MARKER" 2>/dev/null; then
  REASON=stale
  WHY="the declaration at .claude/current-ticket is STALE (does not name $TODAY)"
else
  REASON=malformed
  WHY="the declaration at .claude/current-ticket names no route — it must name one of the seven (TYPO/DOC, BUG FIX, UI FEATURE, SCHEMA/MIGRATION, AUTH/SECURITY, ARCHITECTURE, STANDARD FEATURE)"
fi

# A MACHINE-READABLE TRAIL, not just prose. Shadow mode exists to produce
# evidence for the flip decision, and "zero false positives across a real
# session" is unfalsifiable if the only output is stderr a human skimmed. One
# JSON line per observation makes the question a query: how many, on which
# paths, and — the column that matters — which of them were WRONG. Appended
# best-effort: a trail that cannot be written must never change what the hook
# does, because this file's whole posture is that it never blocks.
TRAIL="$PROJ/.claude/pickup-observations.jsonl"
{
  printf '{"ts":"%s","file":"%s","reason":"%s","branch":"%s"}\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo unknown)" \
    "$FP_N" \
    "$REASON" \
    "$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo unknown)" \
    >> "$TRAIL"
} 2>/dev/null || true

cat >&2 <<OBSERVE
[pickup-declaration] SHADOW MODE — observing only, nothing was blocked.

A code file is being written and $WHY.

  file: $FP

The pickup declaration is the FIRST output of either entry door, before any
tool call that writes code:

  ROUTE:  <one of the 7>
  CHAIN:  <the exact skills for that route, in order>
  GATES:  <which apply, and which are already satisfied WITH EVIDENCE>

An agent that cannot state the route has not picked up the ticket yet — and
the route is what indexes the chain, so a route that is never named means a
chain that is never looked up. That is how three sessions in one day skipped
/autoplan and /design-review with gstack healthy, and none of them noticed.

To record it (the AGENT writes the file; the DEVELOPER decides the route):

  echo "<TICKET> <ROUTE> $TODAY" > .claude/current-ticket

If the code already exists — an unlanded branch, a stale epic, an earlier
session's work — it is still a ticket with a route. What changes is which
gates are already satisfied, and that is established by CHECKING with
evidence. Inherited work carries inherited gaps.
OBSERVE

# ENFORCEMENT IS ONE LINE, WITHHELD ON PURPOSE. The decision above is complete;
# only the refusal is held back until the scope heuristic has been watched
# against real sessions. Set PICKUP_GATE_ENFORCE=1 to arm it.
if [ "${PICKUP_GATE_ENFORCE:-0}" = "1" ]; then
  exit 2
fi
exit 0
