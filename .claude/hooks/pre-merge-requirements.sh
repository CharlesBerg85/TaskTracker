#!/bin/bash
# pre-merge-requirements.sh — ADVISORY, NON-BLOCKING re-statement of what THIS
# diff requires, printed immediately before a merge is attempted (RA-06B, #104).
#
# Why: merging is the ONLY irreversible step — everything before it is
# recoverable. It is also exactly where the audited run failed (lettuce-budget
# PR #137): the blocking gate stopped that merge attempt three times for
# mechanical reasons but NEVER ONCE re-stated what the diff actually required.
# Had it printed the two lines below, the agent would have had to argue with a
# fact (the derived requirement) rather than with its own decayed memory.
#
#   this diff → SCHEMA/MIGRATION
#     requires: rigor=full, codex=false
#     posted:   none
#
# RA-06B and RA-03 are deliberately COMPLEMENTARY and live in DISTINCT files:
#   · admin-merge-gate.sh (RA-03) is the BLOCK — it fails a merge whose posted
#     verdict does not clear the derived requirement. Since #371 that is EVERY
#     `gh pr merge`, not only a `--admin` one; this hook's contract is unchanged.
#   · THIS hook is the REMINDER — it fires on EVERY merge attempt (with or
#     without --admin), even when the gate would PASS, so the re-statement is
#     never read as "only appears when something is wrong."
# An honest agent should not need to be blocked; a drifting one must be. Both.
#
# HARD CONTRACT: this hook NEVER blocks a merge. It ALWAYS exits 0 — on a
# resolved PR, an unresolvable one, a missing gh/jq, an unmet or unposted
# requirement, anything. It only prints (to stderr, like worktree-hygiene's
# advisory). If it cannot derive, it says so and still exits 0. The reminder
# must never become the thing that stops a merge — that is RA-03's job.
#
# PreToolUse hook (matcher: Bash). Output is bounded to <=5 lines (a signpost,
# not a document, per #104 acceptance). Reuses route-from-diff.sh (RA-01) for
# the derived requirement — the one artifact an agent cannot mislabel.
set -u

# ── #181 ────────────────────────────────────────────────────────────────────
# This hook is NOT inverted like its four siblings, and that is a decision, not
# an omission: the hard contract above says it never blocks. It refuses nothing,
# so it cannot fail open as a guard. Its #181 defect is that with no parser it
# printed NOTHING — the surface whose entire job is to re-state what a merge
# requires went silent exactly when the machinery around it had gone blind.
#
# So the fail-open is made AUDIBLE instead of closed. And the notice is gated
# behind a raw screen for the merge vocabulary, because the old parser guard sat
# ABOVE the merge matcher: an ungated notice would print on every Bash call in
# the session, which is how an advisory becomes wallpaper.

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

# Same exact-or-arm extraction the sibling guards use, for the same reason: the
# payload also carries `cwd`, `transcript_path` and an agent-written
# `description`, so screening the whole blob would fire this notice on commands
# that merely mention merging.
pmr_scan_region() {
  local after value
  case $RAW in *'"command"'*) ;; *) printf '%s' "$RAW"; return 0 ;; esac
  after=${RAW#*'"command"'}
  case $after in *'"'*) ;; *) printf '%s' "$RAW"; return 0 ;; esac
  after=${after#*'"'}
  value=${after%%'"'*}
  case $value in *'\') printf '%s' "$RAW"; return 0 ;; esac
  printf '%s' "$value"
}

HOOK_DIR="${BASH_SOURCE[0]%/*}"
# No '.' fallback: '.' is the agent's cwd, and this value resolves both the
# library and $ROUTER. An unresolvable directory degrades instead.
case $HOOK_DIR in "${BASH_SOURCE[0]}") HOOK_DIR='' ;; esac

PMR_LIB_OK=0
if [ -n "$HOOK_DIR" ] && [ -r "$HOOK_DIR/lib-hook-input.sh" ]; then
  . "$HOOK_DIR/lib-hook-input.sh" 2>/dev/null
  [ "${HOOK_INPUT_LIB_LOADED:-}" = '1' ] && declare -F hook_json_field >/dev/null 2>&1 \
    && PMR_LIB_OK=1
fi

if [ "$PMR_LIB_OK" = 1 ] && CMD=$(hook_json_field "$RAW" command); then
  :
else
  # Degraded. Say so — but only on something that looks like a merge, and only
  # once per session. Then exit 0, because that is this hook's contract.
  region=$(pmr_scan_region)
  case $region in
    *merge*|*'\u'*)
      # `mkdir` is the lock, NOT a file write — the same primitive and the same
      # reason as lib-hook-input.sh's hook_advisory_once, which this block failed
      # to copy. `: > "$stamp"` FOLLOWS a symlink, and `[ ! -f "$stamp" ]` follows
      # one too, so a planted link at this path both created an empty file at the
      # attacker's chosen target and permanently suppressed the notice — silently
      # restoring the fail-open this block exists to make audible. Reproduced
      # end-to-end in #241's review. mkdir is atomic, refuses an existing entry,
      # and cannot create a file at a link target.
      #
      # And the key must not collapse. `tr` is ABSENT on exactly the empty-PATH
      # machine this path serves, so `$(… | tr …)` failed and `|| printf 'default'`
      # supplied the WHOLE key — one constant path for every project and session
      # on the box, which is what made pre-planting practical and made the notice
      # fire once per machine, ever. $PPID needs no PATH; CLAUDE_SESSION_ID is not
      # exported to hooks, so it cannot be relied on alone.
      pmr_key="${CLAUDE_SESSION_ID:-${PPID:-0}}"
      case $pmr_key in *[!A-Za-z0-9_-]*) pmr_key="p${PPID:-0}" ;; esac
      stamp="${TMPDIR:-/tmp}/.lettuce-pmr-degraded-$pmr_key"
      # mkdir stops the symlink-follow WRITE, but on its own it also lets any
      # pre-planted entry SUPPRESS the notice — which is the same silence #181
      # exists to remove, obtained by a cheaper route. So a failed mkdir is only
      # honoured as "already told this session" when what is there is a real
      # DIRECTORY we could have made. Anything else (a file, a symlink, even a
      # symlink to a directory) is not our marker, so the notice prints anyway.
      if mkdir "$stamp" 2>/dev/null || ! { [ -d "$stamp" ] && [ ! -L "$stamp" ]; }; then
        printf '%s\n' \
          "[pre-merge-requirements] DEGRADED — this merge's requirements were NOT derived." \
          "  No JSON parser (jq/python3) runs from this hook, so the route, rigor and" \
          "  codex requirement for this diff could not be computed. Install jq or python3," \
          "  or run: bash .claude/hooks/check-solo-dev-setup.sh" >&2
      fi
      ;;
  esac
  exit 0
fi
# Fire on EVERY `gh pr merge` attempt. Match gh/pr/merge in ORDER (not
# adjacently) so -R/--repo or other flags sitting between the tokens do not dodge
# the reminder — the same order-not-adjacency lesson admin-merge-gate learned.
# No `--admin` requirement here: the reminder is for every merge, not only the
# self-merge path.
printf '%s' "$CMD" | grep -Eq 'gh +[^|;&]*\bpr\b[^|;&]*\bmerge\b' || exit 0

# HOOK_DIR is resolved above by parameter expansion rather than `dirname`: with
# `dirname` absent, `$(dirname …)` is empty and `cd "" && pwd` returns the SESSION
# CWD, so the old form would resolve ROUTER (and the library) against whatever
# directory the agent happened to be in.
ROUTER="$HOOK_DIR/route-from-diff.sh"

# ── Resolve the PR this merge targets (best-effort; a miss just prints
#    "unresolved" — it NEVER blocks). Positional selector wins; else the
#    current-branch PR. Quoted tokens are normalized in TWO passes, then
#    value-taking flags skip exactly ONE following token, so a number inside a
#    flag value (--subject "…42…") is never mistaken for the target:
#      pass 1 — UNWRAP a quoted token that contains NO spaces (a quoted selector
#               like "55" is still a selector → becomes 55, surviving as the
#               positional; a single-word quoted flag value is still skipped by
#               the SKIP_NEXT walk below).
#      pass 2 — COLLAPSE any remaining (multi-word) quoted segment to a SINGLE
#               placeholder token `_`, NOT delete it. Deleting it (the pre-fix
#               `s/"[^"]*"//g`) erased `"release 42"` wholesale, so `--subject`'s
#               SKIP_NEXT then consumed the REAL positional (`40`) and the target
#               fell back to the wrong current-branch PR (SHOULD_FIX #1). The
#               placeholder is the token SKIP_NEXT consumes, so the positional
#               after it survives.
MERGE_TAIL=$(printf '%s' "$CMD" | sed -E 's/.*(^| )merge +//')
CLEAN_TAIL=$(printf '%s' "$MERGE_TAIL" \
  | sed -E 's/"([^" ]*)"/\1/g' \
  | sed -E "s/'([^' ]*)'/\1/g" \
  | sed -E "s/\"[^\"]*\"/_/g; s/'[^']*'/_/g")
POS_TOK=""; SKIP_NEXT=0
for TOK in $CLEAN_TAIL; do
  if [ "$SKIP_NEXT" -eq 1 ]; then SKIP_NEXT=0; continue; fi
  case "$TOK" in
    -t|--subject|-b|--body|-F|--body-file|-A|--author-email|--match-head-commit) SKIP_NEXT=1 ;;
    --*=*|-*) ;;
    *) POS_TOK="$TOK"; break ;;
  esac
done
# An unexpanded shell expression as the selector can't be resolved — don't guess.
case "$POS_TOK" in *'$'*|*'`'*|*'*'*|*'?'*) POS_TOK="" ;; esac

PR_ARG=""
if printf '%s' "$POS_TOK" | grep -Eq '^[0-9]+$'; then
  PR_ARG="$POS_TOK"
elif printf '%s' "$POS_TOK" | grep -Eq 'pull/[0-9]+'; then
  PR_ARG=$(printf '%s' "$POS_TOK" | grep -Eo 'pull/[0-9]+' | grep -Eo '[0-9]+')
elif command -v gh >/dev/null 2>&1; then
  if [ -n "$POS_TOK" ]; then
    PR_ARG=$(gh pr view "$POS_TOK" --json number -q .number 2>/dev/null || echo "")
  else
    PR_ARG=$(gh pr view --json number -q .number 2>/dev/null || echo "")
  fi
fi

# ── Derive the requirement from the DIFF (RA-01). Advisory: on any failure the
#    derived fields stay "?" and we still print + exit 0.
D_ROUTE="?"; D_RIGOR="?"; D_CODEX="?"; D_EG=""
if command -v gh >/dev/null 2>&1 && [ -n "$PR_ARG" ] && [ -r "$ROUTER" ]; then
  DIFF_FILES=$(gh pr diff "$PR_ARG" --name-only 2>/dev/null || echo "")
  if [ -n "$DIFF_FILES" ]; then
    DERIVED_JSON=$(printf '%s\n' "$DIFF_FILES" | bash "$ROUTER" --stdin 2>/dev/null || echo "")
    if [ -n "$DERIVED_JSON" ]; then
      D_ROUTE=$(printf '%s' "$DERIVED_JSON" | jq -r '.route // "?"'            2>/dev/null || echo "?")
      D_RIGOR=$(printf '%s' "$DERIVED_JSON" | jq -r '.requires.rigor // "?"'   2>/dev/null || echo "?")
      D_CODEX=$(printf '%s' "$DERIVED_JSON" | jq -r '.requires.codex // false' 2>/dev/null || echo "?")
      D_EG=$(printf '%s'    "$DERIVED_JSON" | jq -r '.matched[0] // empty'     2>/dev/null || echo "")
    fi
  fi
fi

# ── What has been POSTED: parse the LAST machine-readable REVIEW-VERDICT block
#    on the PR (the same artifact admin-merge-gate reads). Absent → "none".
POSTED="none"
if command -v gh >/dev/null 2>&1 && [ -n "$PR_ARG" ]; then
  COMMENTS=$(gh pr view "$PR_ARG" --json comments -q '.comments[].body' 2>/dev/null || echo "")
  if [ -n "$COMMENTS" ]; then
    VBLOCK=$(printf '%s\n' "$COMMENTS" | awk '
      /<!-- REVIEW-VERDICT([[:space:]]|$)/ { inb=1; buf=""; }
      inb { buf = buf $0 "\n" }
      inb && /-->/ { inb=0; last=buf }
      END { printf "%s", last }')
    if [ -n "$VBLOCK" ]; then
      P_RIGOR=$(printf '%s\n' "$VBLOCK" | sed -nE 's/^[[:space:]]*rigor:[[:space:]]*([A-Za-z]+).*/\1/p' | head -1)
      P_CODEX=$(printf '%s\n' "$VBLOCK" | sed -nE 's/^[[:space:]]*codex:[[:space:]]*(true|false).*/\1/p' | head -1)
      P_VERD=$(printf '%s\n'  "$VBLOCK" | sed -nE 's/^[[:space:]]*verdict:[[:space:]]*([A-Za-z]+).*/\1/p' | head -1)
      POSTED="rigor=${P_RIGOR:-?}, codex=${P_CODEX:-?}, verdict=${P_VERD:-?}"
    fi
  fi
fi

# ── SELF-DISCLOSED DEVIATIONS (LC-8). A PR that documents its own skipped gate in
#    the docs it SHIPS is disclosing, not hiding — but disclosure buried in a file
#    nobody re-reads at merge time is indistinguishable from silence. Field case:
#    liquid-acre-wallet #929 (an AUTH route) stated in its own shipped doc that it
#    "should not merge on the strength of the automated gate alone" — and merged
#    anyway; the skipped gate had a real, live money-path defect behind it. A
#    sibling PR shipped a doc whose Deviations section read "None" while six
#    workflow steps had been skipped.
#    So: lift any `## Deviations` heading out of the markdown this PR ADDS and put
#    it in front of the person merging, at the moment of merging. Advisory only —
#    this hook never blocks (see the HARD CONTRACT above); its job is to make the
#    PR's own words unmissable, so a deviation has to be declined on purpose.
DEV_NOTE=""
if command -v gh >/dev/null 2>&1 && [ -n "$PR_ARG" ]; then
  # Added markdown only: a Deviations section in a file this PR did not touch is
  # not this PR's disclosure.
  # Unquote before the suffix test: a quoted path ends `.md"`, not `.md`, so the
  # precondition itself would reject a genuine markdown disclosure — the same
  # quoted-path bug as the file-header rule below, one layer up.
  ADDED_MD=$(gh pr diff "$PR_ARG" --name-only 2>/dev/null | sed 's/^"//; s/"$//' | grep -E '\.md$' | head -20)
  if [ -n "$ADDED_MD" ]; then
    # Walk the UNIFIED diff and stay inside markdown files. Reading added lines
    # globally would surface a `## Deviations` heading that merely appears inside
    # a shell comment, a JS template string, or a YAML block — and because the
    # section end is detected by the next heading, a section at the end of one
    # file would absorb unrelated added lines from the next. So: track the current
    # file from `+++ b/<path>`, only collect inside a .md file, and close the
    # section at a hunk boundary (@@) as well as at the next heading.
    DEV_BODY=$(gh pr diff "$PR_ARG" 2>/dev/null \
      | awk '
          # Reset on ANY file header, not just one that matches the expected
          # shape. Git QUOTES a path containing non-ASCII/tab/backslash/quote
          # (`+++ "b/docs/caf\303\251.md"`), and GitHub quotes server-side no
          # matter the local core.quotePath — so an unmatched header used to leave
          # `md` holding the PREVIOUS file value. That broke BOTH directions: a
          # code file inheriting md=1 had its content surfaced as a disclosure, and
          # — worse — a genuine `## Deviations` in a quoted-path .md file was
          # silently DROPPED, a false negative on the entire purpose of this hook.
          # An unclassifiable header must fail to md=0, never inherit.
          /^\+\+\+ / {
            f=$0; sub(/^\+\+\+ [[:space:]]*/, "", f)
            if (f ~ /^"/) { sub(/^"/, "", f); sub(/"$/, "", f) }   # unquote
            sub(/^b\//, "", f)
            md=(f ~ /\.md$/); inb=0; next
          }
          /^@@/         { inb=0; next }
          !md           { next }
          /^\+/ {
            line=substr($0,2)
            if (tolower(line) ~ /^#+[[:space:]]*deviations/) { inb=1; next }
            if (inb && line ~ /^#+[[:space:]]/)              { inb=0; next }
            if (inb && line ~ /[^[:space:]]/)                { print line }
          }' \
      | grep -viE '^[[:space:]]*(none|n\/a|-[[:space:]]*(none|n\/a))[[:space:]]*\.?[[:space:]]*$' \
      | head -4)
    [ -n "$DEV_BODY" ] && DEV_NOTE="$DEV_BODY"
  fi
fi

# ── Print the reminder (<=5 lines, plus any self-disclosed deviations) and ALWAYS
#    exit 0. Header first so it is never read as a block; the derived requirement
#    is the fact to argue with.
EG_NOTE=""; [ -n "$D_EG" ] && EG_NOTE="  (e.g. $D_EG)"
{
  echo "[pre-merge] RA-06B advisory — a REMINDER, not a gate (admin-merge-gate/RA-03 is the block). What this diff requires:"
  echo "  this diff → ${D_ROUTE}${EG_NOTE}"
  echo "  requires: rigor=${D_RIGOR}, codex=${D_CODEX}"
  echo "  posted:   ${POSTED}"
  if [ -n "$DEV_NOTE" ]; then
    echo "  ⚠ THIS PR DOCUMENTS ITS OWN DEVIATIONS (LC-8) — merging accepts them:"
    printf '%s\n' "$DEV_NOTE" | sed 's/^/      /'
  fi
} >&2
exit 0
