#!/usr/bin/env bash
# Mutation battery for declaration.sh 1.4 (LCX 1.7z). Each mutation reverts ONE
# decision 1.4 added — the reminder strip, origin strictness, the lineage, the
# generation decision, the grant, the snapshot, the read-only guard, the CLI
# contract, the gate's `declared=yes` line — and declaration.test.sh must go
# RED for every one. An ALIVE line is a decision no case pins.
#
# MUTANTS RUN AGAINST COPIES, NEVER THE LIVE HOOKS (#491). Each mutation is
# applied to a fresh copy of the WHOLE hooks directory (a partial copy loses
# lib-hook-input.sh and takes the degraded path: guard-copies-run-degraded), and
# the suite is pointed at that copy with DECL_HOOKS_DIR. Each mutant runs only
# the suite section that must kill it (DECL_SECTIONS), so the battery is
# minutes, not hours, on Windows; the unmutated baseline runs every section.
set -u
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)" || exit 1
HOOKS=.claude/hooks
SUITE="$HOOKS/tests/declaration.test.sh"
SP=$(mktemp -d)
trap 'rm -rf "$SP"' EXIT
trap 'exit 130' INT TERM HUP
dead=0; alive=0; missed=0

# run_suite <hooks-copy> [sections] -> the suite's own failure count, or empty for NO RESULT
run_suite() {
  DECL_HOOKS_DIR="$1" DECL_SECTIONS="${2:-}" bash "$SUITE" 2>&1 | grep -E '^declaration tests: [0-9]+ passed, [0-9]+ failed$' | tail -1 \
    | sed -E 's/.* ([0-9]+) failed$/\1/'
}
fresh_copy() { rm -rf "$SP/hooks"; mkdir -p "$SP/hooks"; cp -r "$HOOKS/." "$SP/hooks/"; }

fresh_copy
base=$(run_suite "$SP/hooks")
if [ "$base" != 0 ]; then
  echo "FAIL: the suite is not GREEN on an unmutated copy (failures: ${base:-no result}) — the battery certifies nothing"
  exit 1
fi

mut() { # mut <file-under-hooks> <sections> <name> <old> <new> — <old> must occur exactly once
  local file="$1" secs="$2" name="$3" f
  fresh_copy
  OLD="$4" NEW="$5" DST="$SP/hooks/$file" node -e '
    const fs=require("fs");
    const s=fs.readFileSync(process.env.DST,"utf8");
    const n=s.split(process.env.OLD).length-1;
    if(n!==1){process.exit(3);}
    const out=s.split(process.env.OLD).join(process.env.NEW);
    if(out===s){process.exit(4);}
    fs.writeFileSync(process.env.DST,out);
  '
  if [ $? -ne 0 ]; then
    echo "  MISS  $name  (anchor matched 0 or >1 times, or was a no-op)"; missed=$((missed+1)); return
  fi
  # A shell file must still parse; a JSON file (the settings fragment) must still be JSON.
  if case $file in *.sh) ! bash -n "$SP/hooks/$file" 2>/dev/null ;; *.json) ! jq -e . "$SP/hooks/$file" >/dev/null 2>&1 ;; *) false ;; esac; then
    echo "  MISS  $name  (the mutant does not parse — it would test nothing)"; missed=$((missed+1)); return
  fi
  # KILLED needs a RESULT (OBS-301): a run that printed no tally is NO RESULT.
  f=$(run_suite "$SP/hooks" "$secs")
  if [ -z "$f" ]; then echo "  NO RESULT $name  — the suite printed no tally"; missed=$((missed+1))
  elif [ "$f" -gt 0 ]; then dead=$((dead+1)); echo "  killed $name ($f failing)"
  else echo "  ALIVE $name  — the suite stayed GREEN; this decision is pinned by no case"; alive=$((alive+1)); fi
}
D=declaration.sh
G=admin-merge-gate.sh

# ── the recorder ─────────────────────────────────────────────────────────────
mut "$D" 1 "the recorder no longer strips harness reminders (the 16:02Z silent miss)" \
  '((.prompt | s) | strip_reminders | gsub("\r"; "")' \
  '((.prompt | s) | gsub("\r"; "")'
mut "$D" 1 "a turn with no origin counts as human again" \
  'and (.isMeta // false) != true and ((.origin.kind // .turnOrigin // "") == "human")' \
  'and (.isMeta // false) != true and ((.origin.kind // .turnOrigin // "human") == "human")'
mut "$D" 1 "a malformed @declare line exits silently" \
  '  if ! [[ $norm =~ $decl_rx ]]; then' \
  '  if ! [[ $norm =~ $decl_rx ]]; then return 0; fi; if false; then'

# ── the CLI contract ─────────────────────────────────────────────────────────
mut "$D" 2 "an unknown option is ignored" \
  "*) echo \"declaration.sh: unknown option '\$1'\" >&2; usage; return 64 ;; esac" \
  "*) shift 2; continue ;; esac"
mut "$D" 2 "a bare check with no session says a misleading no" \
  "      emit_unknown no_session \"no session to check:" \
  "      printf 'declared=no\\n'; return 1; emit_unknown no_session \"no session to check:"

# ── the lineage and the decision (#499) ──────────────────────────────────────
mut "$D" 3 "the conductor's lineage is ignored (current CLI id only — #499 itself)" \
  'local p_lineage=$AL_LINEAGE' \
  'local p_lineage=${AL_LINEAGE%%,*}'
mut "$D" 3 "a blind tombstone no longer revokes" \
  '*) D_STATE=revoked; D_CODE=revoked_blind;' \
  '*) :;'
mut "$D" 3 "a generation tie is ordered anyway" \
  'if [ "$tie" = 1 ]; then' \
  'if false; then'
mut "$D" 3 "an invalid newest record is treated as declared (resurrection)" \
  'D_STATE=invalid; D_WHY="the latest declaration' \
  'D_STATE=declared; D_WHY="the latest declaration'
# RETIRED (CI, after codex r6): "a record naming another desktop session still
# grants" mutated inherit_ok's desktop_session check. Since r6, decide() takes
# the conductor's desktop session as its OWNER and refuses a foreign declaration
# before inherit_ok is ever asked, so that check cannot fire: the mutant is
# EQUIVALENT, and its decision is pinned by "a lineage borrows another desktop
# session's declaration" below. The check stays in inherit_ok as defence in depth.

# ── the adapter ──────────────────────────────────────────────────────────────
mut "$D" 4 "two desktop sessions claiming one id are not ambiguous" \
  'if [ "$matches" -gt 1 ]; then AL_OUT=ambiguous;' \
  'if false; then AL_OUT=ambiguous;'
mut "$D" 4 "an unrecognised desktop shape is skipped quietly" \
  'if [ -n "$bad" ]; then AL_OUT=malformed;' \
  'if false; then AL_OUT=malformed;'

# ── +children (#504) ─────────────────────────────────────────────────────────
# RETIRED (#560, LCX 1.9l): "a grant reaches a chip not created today". The
# grant reaching a chip from an earlier day is now the FEATURE; the decisions
# that bound it are the live and lineage filters, pinned by the five below.
mut "$D" 5 "#560 the recorder grants an ARCHIVED chip (live filter, record side)" \
  'select(.[0] != "" and (.[2] // "") == "live") | .[0]' \
  'select(.[0] != "") | .[0]'
mut "$D" 5 "#560 a granted chip archived since is still covered (live filter, check side)" \
  '    case $clive in' \
  '    case live in'
mut "$D" 5 "#560 an unknown archive state reads as live" \
  'def live_word: if . == false then "live" elif' \
  'def live_word: if . != true then "live" elif'
mut "$D" 5 "#560 +children records over a chip whose archive state is unreadable" \
  "    if [ \"\$scope\" = children ] && [ \"\${kids_line##*\$'\\037'}\" = true ]; then" \
  '    if false; then'
mut "$D" 5 "#560 the chip list ignores the spawn link (lineage filter: other conductors', adopted, grandchildren)" \
  '(if (.spawnedFrom.sessionId // "") == $p and .sessionId != $p then' \
  '(if .sessionId != $p then'
mut "$D" 5 "codex r1 (#565) an unvalidated spawnedFrom can shift the live column" \
  'test("\\A(local_[A-Za-z0-9-]+)?\\z") | not) then "malformed' \
  'test("") | not) then "malformed'
mut "$D" 5 "codex r1 (#565) a child row is trusted whatever its sessionId holds" \
  ' and (.sessionId | test("\\Alocal_[A-Za-z0-9-]+\\z")) then' \
  ' then'
mut "$D" 4 "codex r2 (#565) prior CLI ids are anchored with \$ again" \
  'all(.[]; type == "string" and test("\\A[A-Za-z0-9-]+\\z"));' \
  'all(.[]; type == "string" and test("^[A-Za-z0-9-]+$"));'
mut "$D" 4 "codex r2 (#565) the desktop sessionId is anchored with \$ again" \
  '($l | test("\\Alocal_[A-Za-z0-9-]+\\z") | not)' \
  '($l | test("^local_[A-Za-z0-9-]+$") | not)'
mut "$D" 5 "codex r2 (#565) spawnedFrom is anchored with \$ again (a trailing newline passes)" \
  'test("\\A(local_[A-Za-z0-9-]+)?\\z") | not) then "malformed' \
  'test("^(local_[A-Za-z0-9-]+)?$") | not) then "malformed'
mut "$D" 5 "codex r2 (#565) a child sessionId is anchored with \$ again (a trailing newline passes)" \
  ' and (.sessionId | test("\\Alocal_[A-Za-z0-9-]+\\z")) then' \
  ' and (.sessionId | test("^local_[A-Za-z0-9-]+$")) then'
# Anchored with the next line: lineage_check (round 7) repeats this line verbatim.
mut "$D" 5 "the transcript's +children is not compared to the record's scope" \
  '[ "$scope" = children ] && want="$want +children"
  [ "$n" = "$today"' \
  ':
  [ "$n" = "$today"'
mut "$D" 5 "a re-declare no longer lists LOST INHERITANCE" \
  '[ "$old_ok" = yes ] && [ "$new_ok" = no ] && lost=' \
  'false && lost='

# ── the snapshot (#494) ──────────────────────────────────────────────────────
mut "$D" 6 "a chip in the snapshot inherits by spawn time (clock rollback)" \
  'if [ "$in_snap" = true ]; then' \
  'if false; then'
mut "$D" 6 "an untrusted snapshot still grants by spawn time" \
  '[ "$sok" = true ] || { echo "the conductor'"'"'s children could not be snapshotted' \
  'true || { echo "the conductor'"'"'s children could not be snapshotted'
mut "$D" 6 "+children records over an incomplete chip list" \
  '    elif [ "$scope" = children ]; then
      say "NOT RECORDED: this session'"'"'s chips could not be listed' \
  '    elif false; then
      say "NOT RECORDED: this session'"'"'s chips could not be listed'

# ── the guard (#471) ─────────────────────────────────────────────────────────
mut "$D" 7 "metacharacters no longer make a command a write" \
  "  case \$c in *';'*|*'&'*|*'|'*|*'<'*|*'>'*|*'\`'*|*'('*|*')'*|*'{'*|*'}'*) return 1 ;; esac" \
  "  :"
mut "$D" 7 "rg is a reader (rg --pre runs a program)" \
  'ls|dir|cat|type|head|tail|wc|stat|grep|jq|' \
  'ls|dir|cat|type|head|tail|wc|stat|grep|rg|jq|'
mut "$D" 7 "every heredoc body is treated as data again" \
  '        || stripped=$cmd' \
  '        || :'
mut "$D" 7 "a heredoc piped onward is data if its first command is a sink" \
  "| grep -Eq '[|;&" \
  "| grep -Eq '["
mut "$D" 7 "the guard no longer covers the desktop metadata" \
  "GUARD_RX='lettuce[\\\\/]+(declarations|ludicrous-ledger)|claude-code-sessions'" \
  "GUARD_RX='lettuce[\\\\/]+(declarations|ludicrous-ledger)'"

# ── the merge gate's contract (ENG-13) ───────────────────────────────────────
mut "$G" 8 "the gate trusts rc 0 without a declared=yes line" \
  "  if [ \"\$DECL_RC\" -eq 0 ] && ! printf '%s\\n' \"\$DECL_OUT\" | grep -qx 'declared=yes'; then" \
  "  if false; then"

# ── one clock (#507) ─────────────────────────────────────────────────────────
# RETIRED (2.2, #545): "a record's day is judged in the CHECKER's zone again",
# "a chip's spawn day is judged in the checker's zone", "a record whose day
# cannot be placed is skipped as stale" and "staleness is judged on .date
# again" mutated the same-day rule, which now binds only pre-2.2 (v1/v2)
# records — the 2.2 recorder writes none, so the suite's records are v3. The
# v3 successors are in the 2.2 block below: a v3 record is bound to ITS OWN day
# (the transcript turn at the declarer's offset, "the @declare turn's day is
# taken in UTC" still pins that), never to today.
mut "$D" 10 "the writer takes its day from an exported TZ" \
  "  SYS_OFF=\$(env -u TZ date +%z 2>/dev/null) || SYS_OFF=''" \
  "  SYS_OFF=\$(date +%z 2>/dev/null) || SYS_OFF=''"
mut "$D" 10 "the @declare turn's day is taken in UTC" \
  'fromdateiso8601 + $off | strftime' \
  'fromdateiso8601 | strftime'
mut "$D" 10 "tz_offset need not agree with recorded_at" \
  '  [ -z "$2" ] || [ "$2" = "$o" ] || return 1' \
  '  :'

# ── a declaration typed mid-turn ─────────────────────────────────────────────
mut "$D" 11 "a mid-turn (queued_command) prompt is not read as a human turn" \
  '  elif .type == "attachment" and (.isMeta // false) != true' \
  '  elif false'
mut "$D" 11 "a queued PEER message passes as typed" \
  '       and ((.attachment.origin.kind // "") == "human")' \
  '       and true'
mut "$D" 11 "a queued non-prompt passes as typed" \
  'and ((.attachment.commandMode // "") == "prompt")' \
  'and true'

mut "$D" 11 "a queued first turn is subtracted only within 30 seconds" \
  '      if [ "$k_last" = queued ]; then count=$((count - 1))' \
  '      if false; then count=$((count - 1))'
mut "$D" 4 "an absurd createdAt reaches shell arithmetic" \
  '           (.createdAt | if type == "number" and . > 0 and . < 100000000000000 then (floor | tostring) else "" end),
           (.spawnedFrom.sessionId' \
  '           (.createdAt | if type == "number" and . > 0 then (floor | tostring) else "" end),
           (.spawnedFrom.sessionId'

mut "$D" 11 "the writer records a queued prompt whatever its origin" \
  '    if [ -n "$own_o" ] && [ "$own_o" != human ]; then' \
  '    if false; then'

mut "$D" 3 "a lineage borrows another desktop session's declaration (codex r6)" \
  '        *) [ -n "$owner" ] && [ "$dsess" = "$owner" ] || { foreign="$foreign $id"; continue; } ;;' \
  '        *) : ;;'

mut "$D" "3 16" "an unreadable record wedges the lineage even after a newer declaration (2.2)" \
  '      for m in $unread_mt; do case $m in x) sup=0 ;; *) [ "$m" -lt "$bep" ] || sup=0 ;; esac; done' \
  '      sup=0'
mut "$D" 16 "an unreadable record is superseded whenever it was written (2.2)" \
  '*) [ "$m" -lt "$bep" ] || sup=0 ;; esac; done' \
  '*) : ;; esac; done'
# RETIRED (#560): "+children records a grant that silently left a chip out"
# mutated the no-spawn-time refusal, which #560 removed (the grant no longer
# reads days). Its successor is "#560 +children records over a chip whose
# archive state is unreadable" above: the one fact the grant cannot do without.

mut "$D" 3 "a revocation whose tombstone write failed falls through to the conductor" \
  '  if own_off "$sid"; then' \
  '  if false; then'

mut "$D" 7 "an unquoted heredoc's body is data (codex r9)" \
  "        && ! printf '%s' \"\$one\" | grep -Eq \"<<-?" \
  "        && ! false && printf '%s' \"\$one\" | grep -Eq \"NEVER<<-?"

# RETIRED (codex fix-only check 6): "a conductor's unrecorded off after a fork does not reach its chips". Since lineage_check reads EVERY
# transcript of the lineage, the current transcript's own check is a second
# layer over the same decision; disabling it alone changes no outcome. The
# decision stays pinned by the lineage_check mutants below.
# RETIRED (codex fix-only check 6): "a session's unrecorded off after a fork does not override its pre-fork record". Since lineage_check reads EVERY
# transcript of the lineage, the current transcript's own check is a second
# layer over the same decision; disabling it alone changes no outcome. The
# decision stays pinned by the lineage_check mutants below.

# ── a recorder the harness kills, siblings, and the 1.6 fast path (#578) ────
mut "$D" 12 "the recorder leaves no pending marker before its slow work" \
  '  raw_top "$raw" session_id && pending_set "$RT"' \
  '  :'
mut "$D" 12 "a marker found on the next prompt is ignored" \
  '  [ -f "$f" ] || return 0' \
  '  return 0'
mut "$D" 12 "a recorder that returns normally keeps its marker" \
  '  record) shift 2>/dev/null; cmd_record "$@"; pending_clear; exit 0 ;;' \
  '  record) shift 2>/dev/null; cmd_record "$@"; exit 0 ;;'
mut "$D" 12 "the notice ignores the harness's hook_cancelled" \
  '  if [ -n "$how" ]; then' \
  '  if false; then'
mut "$D" 12 "the marker is never consumed (the notice repeats forever)" \
  "  read -r at < \"\$f\" 2>/dev/null || at=''
  rm -f \"\$f\" 2>/dev/null" \
  "  read -r at < \"\$f\" 2>/dev/null || at=''"
mut "$D" 12 "the recorder keys a record by the environment's session id (LMZ 1.40a)" \
  "  sid=\${pl%%\$'\\037'*}; pl=\${pl#*\$'\\037'}" \
  "  sid=\${CLAUDE_CODE_SESSION_ID:-\${pl%%\$'\\037'*}}; pl=\${pl#*\$'\\037'}"
mut "$D" 12 "runs of blanks inside a declaration no longer collapse" \
  "  while [[ \$norm == *'  '* ]]; do norm=\${norm//'  '/' '}; done" \
  '  :'
mut "$D" 12 "the chips' batch read takes a file's last value" \
  '      [ "$bn" = 1 ] || { ok=0; break; }' \
  '      :'
mut "$D" 12 "an older hook_cancelled is attributed to a later kill" \
  'catch 0) >= $at)' \
  'catch 0) >= 0)'
mut "$D" 12 "the marker is written through a symlink" \
  '  [ -L "$PENDING_FILE" ] && { PENDING_FILE='"''"'; return 0; }' \
  '  :'
mut "$D" 12 "a symlinked marker directory is used" \
  'pending_dir_ok() { [ -d "$PENDING_DIR" ] && [ ! -L "$PENDING_DIR" ] && [ -O "$PENDING_DIR" ]; }' \
  'pending_dir_ok() { [ -d "$PENDING_DIR" ]; }'
mut settings-fragment.json 12 "the vended wiring drops the recorder's 120 s backstop" \
  '/.claude/hooks/declaration.sh record",
            "timeout": 120' \
  '/.claude/hooks/declaration.sh record",
            "timeout": 30'
mut "$D" 1 "check decides structurally, without the transcript" \
  '  if [ "${DECIDE_STRUCTURAL:-0}" = 1 ]; then' \
  '  if [ "${DECIDE_STRUCTURAL:-1}" = 1 ]; then'
mut "$D" 13 "the packaged app's LOCALAPPDATA root is not searched (#616)" \
  '      [ -d "$r" ] && DR_ROOTS+=("$r")
    done' \
  '      :
    done'
mut "$D" 13 "only the first claude_* package is searched: first-match (#616)" \
  '      [ -d "$r" ] && DR_ROOTS+=("$r")
    done' \
  '      [ -d "$r" ] && { DR_ROOTS+=("$r"); break; }
    done'
mut "$D" 13 "an unreadable claude_* package is silently skipped, not a scan error (codex advisory, #617; CI only — chmod is a no-op on Windows shells)" \
  '      if [ ! -r "$p" ] || [ ! -x "$p" ]; then DR_SCAN_ERR=1; continue; fi' \
  '      :'
mut "$D" 13 "failglob is left on around the package glob (codex advisory, #617)" \
  '    shopt -q failglob && { fg=1; shopt -u failglob; }' \
  '    :'
mut "$D" 13 "noglob (set -f) is left on around the package glob (codex advisory, #617)" \
  '    case $- in *f*) nf=1; set +f ;; esac' \
  '    :'

# ── a jq that writes CRLF (#619, 1.9) ────────────────────────────────────────
# The 1.8 form fails only where bash leaves $'\r' unexpanded in a quoted pattern
# inside an array compound assignment: Cygwin bash 5.3.15 does (measured on
# Charles's machine, 2026-10-20); Linux bash 5.2.37 and 5.3.20 do not (measured
# in the bash:5.2 / bash:5.3 images), so on CI that mutant is equivalent to the
# fix and is skipped, said aloud. The no-strip mutant below pins the line there.
_g=$'a\r'; _a=(); _a+=("${_g%$'\r'}")
if [ "${_a[0]}" != a ]; then
  mut "$D" 14 "the chips' batch read strips CR with \$'\\r' in an array assignment again (1.8: strips nothing under this bash)" \
    "do bl+=(\"\${f%\"\$CR\"}\"); done" \
    "do bl+=(\"\${f%\$'\\r'}\"); done"
else
  echo "  SKIP  the 1.8 \$'\\r' array-assignment form: this bash ($BASH_VERSION) expands it, so it equals the fix here"
fi
mut "$D" 14 "the chips' batch read keeps the CR (no strip at all)" \
  "do bl+=(\"\${f%\"\$CR\"}\"); done" \
  "do bl+=(\"\$f\"); done"
mut "$D" 14 "the per-file chip read keeps the CR (CI only: Cygwin bash's \$(…) drops a final CRLF)" \
  "|| out='!'
    crlf_undo out" \
  "|| out='!'"
mut "$D" 14 "the transcript's human turns keep their CRs (no declaration verifies; a missed @declare off)" \
  "  crlf_undo ht" \
  "  :"
# ── 2.0 (#670): a chip's sdk opening prompt is turn 1; a full-width ＠ is loud ──
mut "$D" 15 "the recorder no longer counts a chip's sdk opening prompt as a prior turn" \
  '        (prior_entry | select((.sid // $sid) == $sid) | (.c) as $c' \
  '        (human_entry | select((.sid // $sid) == $sid) | (.c) as $c'
mut "$D" 15 "the gate no longer counts a chip's sdk opening prompt as the first turn" \
  '  turns=$(human_turns "$transcript" "$sid" "$offs" prior)' \
  '  turns=$(human_turns "$transcript" "$sid" "$offs")'
mut "$D" 15 "a full-width ＠declare is ignored in silence again" \
  '      say "NOT RECORDED: that' \
  '      : "NOT RECORDED: that'

# ── 2.2 (#545, #532): persistence, '@declare keep', the reminder, the carry ──
SC=session-context.sh
mut "$D" 16 "a v3 record lapses at midnight again (decide)" \
  '  [ "$v" -ge "$DECL_PERSIST_V" ] && return 0
  local why' \
  '  local why'
mut "$D" 16 "a v3 record's transcript turn is judged against today, not its own day" \
  '    today=$r_date
  else' \
  '    :
  else'
mut "$D" 16 "a pre-2.2 (v2) record persists too (a vend would resurrect last week's declarations)" \
  '  case $v in '"''"'|*[!0-9]*) v=1 ;; esac
  [ "$v" -ge "$DECL_PERSIST_V" ] && return 0' \
  '  return 0'
mut "$D" 16 "a v3 declaration reaches only chips spawned the same day" \
  '[ "$rv" -ge "$DECL_PERSIST_V" ] && persist=1 ;; esac' \
  'false && persist=1 ;; esac'
mut "$D" 16 "a future-dated v3 record is accepted (OBS-161)" \
  '    [ -n "$today" ] && { [ "$r_date" = "$today" ] || [[ "$r_date" < "$today" ]]; } ||' \
  '    true ||'
mut "$D" 10 "a v3 record's .date need not be its recorded_at's day" \
  '    [ "${r_rat%%T*}" = "$r_date" ] ||' \
  '    true ||'
mut "$D" 16 "an unrecorded '@declare off' revokes only on its own day again" \
  '  [ "${OS_LAST#*$'"'"'\t'"'"'}" = '"'"'@declare off'"'"' ] && [ -n "$OS_LAST" ]' \
  '  [ "$OS_LAST" = "$TODAY"$'"'"'\t'"'"''"'"'@declare off'"'"' ]'
mut "$D" 16 "'@declare keep' counts as a declaration turn (a keep would un-verify the declaration it keeps)" \
  '  last_line=$(printf '"'"'%s\n'"'"' "$turns" | grep -nE $'"'"'\t'"'"'"@declare ((${DECL_MODES})( \\+children)?|off)\$" | tail -1)' \
  '  last_line=$(printf '"'"'%s\n'"'"' "$turns" | grep -nE $'"'"'\t'"'"'"@declare ((${DECL_MODES})( \\+children)?|off|keep)\$" | tail -1)'
mut "$D" 16 "the confirmation is never due" \
  '  [ "$CI_AGE" -ge "$CONFIRM_DAYS" ] 2>/dev/null && CI_DUE=yes' \
  '  false && CI_DUE=yes'
mut "$D" 16 "a keep older than the declaration lifts last_confirmed past it" \
  '  [ -n "$k" ] && [[ "$k" > "$CI_LAST" ]] && CI_LAST=$k' \
  '  [ -n "$k" ] && CI_LAST=$k'
mut "$D" 16 "'@declare keep' is accepted with nothing in force" \
  '    if [ "$D_MODE" = off ] || [ -z "$D_MODE" ]; then' \
  '    if false; then'
mut "$D" 16 "'@declare keep' goes on to write a record" \
  'Check: bash .claude/hooks/declaration.sh check"
    return 0
  fi' \
  'Check: bash .claude/hooks/declaration.sh check"
  fi'
mut "$D" 16 "has_conductor always reads no (every chip would be told to ask)" \
  "  if [ -n \"\$own_parent\" ]; then echo 'has_conductor=yes'" \
  "  if false; then echo 'has_conductor=yes'"
mut "$SC" 16 "the session-start hook never asks 'keep it?'" \
  '      if [ "$(_SC_KV confirm_due)" = yes ]; then' \
  '      if false; then'
mut "$SC" 16 "the session-start hook asks every undeclared session, chips too, to declare" \
  '      if [ "$(_SC_KV has_conductor)" = no ] && case' \
  '      if true && case'
mut "$SC" 16 "the 7-day reminder no longer shows the ludicrous sweep state" \
  '        _SC_SW=$(bash "$_SC_HD/declaration.sh" sweep-summary --dir "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null)' \
  "        _SC_SW=''"
mut "$D" 16 "sweep-summary counts nothing owed" \
  '    1) echo '"'"'sweep=owed'"'"' ;;' \
  '    1) echo '"'"'sweep=clear'"'"' ;;'
mut "$D" 16 "a leftover pre-2.2 record reads undeclared with no word of why (the vend looks broken)" \
  '  echo "it is a pre-2.2 (v$v) record, which lapses at midnight — $why;' \
  '  echo "$why;'
# codex on #545 (verified High) and its class: nothing is dropped before it is ordered.
mut "$D" 16 "a malformed schema version reads as legacy v1 again" \
  "    case \$v in ''|0*|*[!0-9]*) unreadable=" \
  "    case \$v in NEVER) unreadable="
# RETIRED (codex fix-only check 6): "an unrecorded mode change after a fork leaves the earlier mode in force (own)". Since lineage_check reads EVERY
# transcript of the lineage, the current transcript's own check is a second
# layer over the same decision; disabling it alone changes no outcome. The
# decision stays pinned by the lineage_check mutants below.
mut "$D" 16 "an unrecorded mode change in the conductor still reaches its chips" \
  "  pmm=0; mode_matches_latest \"\${p_lineage%%,*}\" \"\$D_MODE\" \"\$D_SCOPE\" \"\$D_SID\" || pmm=\$?" \
  '  pmm=0'
# codex fix-only check 4 (two verified Highs) and their class: a missing or
# unreadable input never resolves to allowed.
mut "$D" 16 "pre22_record is 'none' again, so a chip with a mixed own lineage inherits its conductor" \
  '    D_STATE=unknown; D_CODE=pre22_record' \
  '    D_STATE=none; D_CODE=pre22_record'
mut "$D" 16 "after a fork an unreadable current transcript 'matches' again (fail open)" \
  '  if ! own_scan "$1"; then' \
  '  if false; then'
# RETIRED (codex fix-only check 6): "the unrecorded-change check ignores the scope". Since lineage_check reads EVERY
# transcript of the lineage, the current transcript's own check is a second
# layer over the same decision; disabling it alone changes no outcome. The
# decision stays pinned by the lineage_check mutants below.
mut "$D" 16 "a chip inherits though its own transcript cannot be read" \
  '  if ! own_scan "$sid"; then' \
  '  if false; then'
mut "$D" 16 "a chip inherits though its own record's transcript is missing" \
  '  if [ "$own_code" = transcript_missing ]; then' \
  '  if false; then'
mut "$D" 16 "a v3 record beside a pre-2.2 one is decided by generation again (no pre22 refusal)" \
  '  if [ "$has_v3" = 1 ] && [ -n "$legacy" ]; then' \
  '  if false; then'
mut "$D" 16 "the recorder no longer sets the lineage's pre-2.2 records aside (no way out)" \
  '    [ "$pv" -lt "$DECL_PERSIST_V" ] || continue' \
  '    continue'
mut "$D" 16 "a zero-padded schema version ('00') reads as legacy again" \
  "    case \$v in ''|0*|*[!0-9]*) unreadable=" \
  "    case \$v in ''|0|*[!0-9]*) unreadable="
mut "$D" 16 "the recorder's generation skips lapsed records again" \
  "    case \$g in ''|*[!0-9]*) continue ;; esac
    [ \"\$g\" -gt \"\$gen\" ] && gen=\$g" \
  "    rec_in_force \"\$gv\" \"\$gd\" \"\$grat\" \"\$gtzo\" >/dev/null || continue
    case \$g in ''|*[!0-9]*) continue ;; esac
    [ \"\$g\" -gt \"\$gen\" ] && gen=\$g"
mut "$D" 16 "'@declare keep' trusts the store past an unrecorded off" \
  '    if [ -n "$k_last" ] && ! printf' \
  '    if false && ! printf'
mut "$D" 16 "an unreadable record is superseded on any recorded_epoch, however inflated" \
  'if $e != null and $r != null and ($e - $r) <= 2 and ($r - $e) <= 2 then' \
  'if $e != null then'
mut "$D" 16 "a chip inherits over its own unrecorded declaration (fail open)" \
  '  if [ -n "$OS_LAST" ]; then' \
  '  if false; then'
mut "$D" 16 "tx_find trusts the first of two transcripts for one id" \
  "  case \$t in *\$'\\n'*) return 2 ;; esac" \
  "  t=\${t%%\$'\\n'*}"
mut "$D" 16 "the lineage check ignores the scope" \
  "    bad=\$(printf '%s\\n' \"\$turns\" | grep -vxF -e \"\$want\" -e '')" \
  "    bad=\$(printf '%s\\n' \"\$turns\" | sed 's/ +children\$//' | grep -vxF -e \"\${want% +children}\" -e '')"
mut "$D" 16 "only the current transcript is read for an unrecorded change (own)" \
  '  [ "$D_STATE" = declared ] && { lineage_check' \
  '  false && { lineage_check'
mut "$D" 16 "only the conductor's current transcript is read for an unrecorded change" \
  '  lineage_check "$D_SID" "$D_REC" "$D_MODE" "$D_SCOPE" ${p_lineage//,/ } || plc=$?' \
  '  : || plc=$?'
mut "$D" 16 "a missing NEWER lineage transcript is skipped (fail open)" \
  '      if [ "$older" = 1 ]; then continue; fi' \
  '      continue'
mut "$D" 16 "every lineage transcript is skipped, whatever its time" \
  '    case $mt in '"''"'|*[!0-9]*) ;; *) [ "$mt" -lt "$ep" ] && continue ;; esac' \
  '    continue'
mut "$D" 16 "the same-id exception covers a duplicate again" \
  '    [ "$4" = "$1" ] && [ "$OS_DUP" = 0 ] && return 0' \
  '    [ "$4" = "$1" ] && return 0'
mut "$D" 16 "a chip's earlier CLI ids are not read" \
  '    [ "$oid" = "$sid" ] && continue' \
  '    continue'
mut "$SC" 16 "the ask-once fires right after the human revoked" \
  'revoked|revoked_blind|revoked_unrecorded) false ;;' \
  'NEVER) false ;;'
# RETIRED (Charles, 2026-11-18): every #532-carry and legacy-ordering mutant —
# that code was dropped for the simpler rule below (a v3 record beside a
# pre-2.2 one fails closed, and one re-declare sets the pre-2.2 records aside).

echo "----------------------------------------"
echo "declaration mutants: $dead killed, $alive alive, $missed missed"
[ "$alive" -eq 0 ] && [ "$missed" -eq 0 ]
