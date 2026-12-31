#!/bin/bash
# Post-compaction session-contract re-injection — the anti-degradation hook.
# The liquid-manzana compliance matrix measured the failure this targets: prose
# disciplines degrade as context accumulates, and compaction is the sharpest
# cliff — a summary that drops the declared mode silently de-authorizes (or
# worse, re-authorizes) the session, and a dropped close-out note contradicts
# the physical marker the merge gate will enforce.
#
# Mechanism (corrected by this PR's own adversarial review, MUST_FIX): PreCompact
# hook stdout is NOT injected into context in Claude Code — only SessionStart and
# UserPromptSubmit stdout is. So this hook registers on SessionStart with the
# "compact" matcher: it fires immediately AFTER a compaction, re-reads the
# session-contract facts from their ground-truth disk markers, and injects them
# fresh — nothing depends on what the summarizer chose to keep. Disk beats
# summary; that is the whole design.
# Advisory, fail-open, FAST (no network calls, no gh, no doctor runs). Exit 0 always.
set -u
D=""

emit() { D="$D
- $1"; }

# 1. Declared session mode — re-read from the HARNESS-RECORDED declaration the
#    merge gate checks (declaration.sh), never from .claude/declared-mode: the
#    desktop app copies that file into every new worktree, so it proves nothing
#    and no gate reads it (2026-09-26). Needs the session id from stdin; without
#    one this line is omitted rather than guessed.
_PC_RAW=''
if [ ! -t 0 ]; then IFS= read -r -t 2 -d '' _PC_RAW || true; fi
_PC_HD="${BASH_SOURCE[0]%/*}"; case $_PC_HD in "${BASH_SOURCE[0]}") _PC_HD='.' ;; esac
_PC_SID=''
if [ -n "$_PC_RAW" ] && [ -r "$_PC_HD/lib-hook-input.sh" ] && [ -r "$_PC_HD/declaration.sh" ]; then
  . "$_PC_HD/lib-hook-input.sh" 2>/dev/null
  declare -F hook_json_top >/dev/null 2>&1 && _PC_SID=$(hook_json_top "$_PC_RAW" session_id 2>/dev/null) || _PC_SID=''
fi
if [ -n "$_PC_SID" ]; then
  _PC_D=$(bash "$_PC_HD/declaration.sh" check --session "$_PC_SID" --dir "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null)
  if printf '%s\n' "$_PC_D" | grep -q '^declared=yes'; then
    emit "DECLARED MODE (harness-recorded, in force until @declare off): '$(printf '%s\n' "$_PC_D" | sed -n 's/^mode=//p')' — $(printf '%s\n' "$_PC_D" | sed -n 's/^source=//p') authority from session $(printf '%s\n' "$_PC_D" | sed -n 's/^authority=//p')"
  else
    emit "NOT DECLARED (harness record check): $(printf '%s\n' "$_PC_D" | sed -n 's/^reason=//p'). A .claude/declared-mode file is not a declaration."
  fi
fi

# 2. Close-out ratchet + CI waiver markers — pending obligations, never droppable.
#    The ratchet marker is REPO-LEVEL (shared by every worktree), so its path
#    comes from closeout-marker.sh — the one definition — never spelled here.
#    Without the helper, the legacy per-worktree path is still read, and the
#    line says the repo-level one went unchecked rather than implying "clear".
CO_HELPER="$_PC_HD/closeout-marker.sh"
if [ -f "$CO_HELPER" ]; then
  while IFS= read -r co_line; do
    [ -n "$co_line" ] && emit "PENDING CLOSE-OUT (blocks the next merge in ANY worktree of this clone until CLOSE-OUT COMPLETE): $co_line"
  done <<CO
$(bash "$CO_HELPER" show 2>/dev/null)
CO
  # `show` reports an unresolvable git-common-dir only on stderr, which is
  # discarded above — so ask `path` directly, or silence reads as "all clear".
  bash "$CO_HELPER" path >/dev/null 2>&1 \
    || emit "close-out ratchet: git-common-dir could not be resolved, so the REPO-LEVEL marker was NOT checked — only the per-worktree one was."
else
  CO_FILE="${CLAUDE_PROJECT_DIR:-.}/.claude/pending-closeout"
  [ -f "$CO_FILE" ] && emit "PENDING CLOSE-OUT (blocks the next merge until CLOSE-OUT COMPLETE): $(head -1 "$CO_FILE")"
  emit "close-out ratchet: closeout-marker.sh is missing, so the REPO-LEVEL marker was NOT checked — vend it from lettuce-codex."
fi
WAIVER="${CLAUDE_PROJECT_DIR:-.}/.claude/ci-waiver"
[ -f "$WAIVER" ] && emit "ACTIVE CI WAIVER (check-scoped, must be §14-recorded and cleared at close-out): $(head -2 "$WAIVER" | tr '\n' ' ')"

# 3. Git position — branch, dirty count, unpushed commits (local-only checks).
BR=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo '')
if [ "$BR" = "HEAD" ]; then BR="detached at $(git rev-parse --short HEAD 2>/dev/null)"; fi
if [ -n "$BR" ]; then
  DIRTY=$(git status --porcelain 2>/dev/null | wc -l | tr -d ' ')
  AHEAD=$(git rev-list --count @{upstream}..HEAD 2>/dev/null || echo '?')
  emit "GIT POSITION: branch '$BR', ${DIRTY} uncommitted file(s), ${AHEAD} unpushed commit(s)."
fi

if [ -n "$D" ]; then
  cat <<EOF
[hooks] SESSION-CONTRACT RE-INJECTION after compaction (postcompact-contract.sh — patterns/hooks-guardrails.md):
Context was just compacted. The facts below are re-read from their ground-truth disk markers and OVERRIDE anything the summary lost or garbled:$D
Re-establish before continuing: current workflow position (phase / gate / active ticket or PR numbers), the exact scope of any gate approvals already granted this session, and any stop-and-ask trip-wire that fired. If the summary conflicts with a marker above, the marker wins.
EOF
fi
exit 0
