#!/usr/bin/env bash
# declaration.sh 2.2 — who DECLARED a solo-dev session, recorded by the harness,
# never by an agent (conductor-delegated approvals, 2026-09-26, per Charles).
# 2.2 (#545, #532, LCX 2.0u): A DECLARATION NO LONGER EXPIRES AT MIDNIGHT. A
# record the 2.2 recorder writes (v3) stays in force across days and restarts
# until the human types '@declare off' or declares another mode (Charles,
# 2026-11-18: "never expires until we decide to undeclare it"). It is still typed
# by the human only, still never relayed, still per conductor session, and still
# re-verified against the declaring transcript on every check: the latest
# declaration-grammar turn there must BE it, on the record's own day. A chip the
# conductor starts on ANY later day inherits (spawned after recorded_at).
# Records written before 2.2 (v1, v2) keep their same-day rule, so nothing a
# human declared last week comes back when this file is vended: every conductor
# re-declares once. '@declare keep' (human-typed, never a record) re-confirms the
# declaration in force; check derives last_confirmed from it and says
# confirm_due=yes 7 days on, and the session-start hook has the conductor ask
# the human "keep it?". A missing answer never revokes and never blocks. A 2.2
# record beside a pre-2.2 one in the same lineage is never ordered: it fails
# closed (pre22_record) until the human re-declares once, when the recorder
# sets the lineage's pre-2.2 records aside (Charles, 2026-11-18). #532 (a
# same-mode re-declare keeping its chips) is deferred: '+children' covers them.
# 2.1 (#676, LCX 2.0b): the sweep's batch can no longer be forged by a field. A
# changed path holding `<LF>94<TAB>meta<TAB>CLOSED` wrote PR 94's state and
# cleared its debt (LAWAP #58 codex, verified High). Every free-text field is
# @tsv-escaped, a path with a control character is refused and its entry owed,
# and each record is bound to the entry that asked for it (its `number`, the
# batch's own PR list, one meta per PR). DECL_VERSION follows the header again
# (2.0 left it at 1.9).
# 2.0 (#670, LCX 2.0a): the ludicrous sweep `record` runs fits the hook's budget
# (one GraphQL query per 25 entries, a lazy effort floor, a 60 s budget that
# fails closed as NOT RECORDED); a merged head with a real defect clears by the
# FIXED-BY rule (§"A DEFECTIVE MERGED HEAD CAN CLEAR"); a chip's opening prompt,
# now recorded as turnOrigin "sdk", counts as turn 1 and still never declares;
# a full-width ＠declare is NOT RECORDED with a hint instead of ignored. The batch
# is an answer only when gh exits 0 with no GitHub error, every node whole; the
# fixed-by rule holds only where #A's merge commit's parent is its base (a merge
# commit, a squash, a one-commit rebase; never a multi-commit rebase).
# 1.9 (#619): a Windows jq writes CRLF, and 1.8's children lister kept the \r
# (bash 5.3 does not expand $'\r' in an array compound assignment), so every
# non-chip candidate read as unparseable and `+children` came back NOT RECORDED.
# Every jq / command output this file compares, splits or reads is now undone
# through ONE helper, crlf_undo, with CR as a plain variable (§"CRLF", below).
# 1.8 (#616): the desktop adapter also searches the Windows packaged app's root,
# %LOCALAPPDATA%\Claude-Data\claude_*\claude-code-sessions. Without it, every
# desktop session on such a machine read as a bare CLI session: `+children`
# came back NOT RECORDED and no chip could inherit (§"The roots", below).
# 1.7 (#578): the recorder starts far fewer processes, and one the harness
# kills at its hook timeout is reported on the session's next prompt (§"a
# recorder the harness KILLED"); patterns/hooks-guardrails.md 2.52.
#
# WHAT WAS WRONG. Solo-dev condition 1 was a file, `.claude/declared-mode`, that
# the AGENT wrote after the human "declared in chat", and the merge gate read
# only its date and its mode word. Two field facts made that worthless as proof:
#
#   1. The Claude desktop app COPIES the main checkout's gitignored `.claude/`
#      files into every worktree it creates. Measured 2026-09-26: this very
#      worktree received `solo-dev 2026-09-26 charles` one second after it was
#      created, byte-identical to main's. So every chip a declared session spawns
#      is born holding condition 1, with no human having declared anything in it.
#   2. A chips first prompt is written by the conductor, and the harness records
#      it EXACTLY as it records a prompt the human typed (promptSource=sdk,
#      turnOrigin=human, origin.kind=human — compared field by field). Declaration-
#      shaped text in it ("Charles approved the parent run") reads as the human.
#
# WHAT THIS DOES INSTEAD.
#   record  (UserPromptSubmit) — the human types `@declare <mode>` (optionally
#           `@declare <mode> +children`) as the WHOLE prompt, on any turn but the
#           session's FIRST. Harness <system-reminder> blocks are stripped first,
#           exactly as the transcript reader strips them (1.4: a reminder the
#           harness prepended used to make a typed declaration record NOTHING,
#           silently — measured 2026-10-01 16:02Z in conductor 3.0). The hook —
#           not the agent — writes a record keyed by the harness's session_id into
#           the repo's shared state dir (hook_state_dir: <git-common-dir>/lettuce,
#           which nothing copies). `@declare off` writes a tombstone. Any prompt
#           with a line starting `@declare` that is not a declaration is refused
#           LOUDLY, never silently.
#           (2.2: a v3 record persists until revoked — read "today" below as
#           "the record's own day" for v3, and as today for v1/v2 records.)
#   check   — does session S hold a declaration NOW? Either its OWN, or (one
#           hop) its CONDUCTOR'S. Since 1.4 a session is its DESKTOP session
#           (`local_…`), not one CLI id: a conductor restart or rewind FORKS a new
#           CLI id under the same desktop session, which keeps the old ones in
#           `priorCliSessionIds` (measured 2026-10-01, #499). The LINEAGE —
#           current CLI id plus priors, all written by the desktop app in the same
#           file `spawnedFrom` comes from — is searched as ONE identity, and the
#           record with the highest generation (`gen`, allocated by the writer under
#           a lock) decides: no clock, no array order. An invalid newest record is
#           a failure, never a fall-through to an older one; a tombstone the newest
#           record never saw still revokes.
#           Inheritance (one hop, same day) needs the conductor's deciding record
#           to name the child's own conductor (`desktop_session`), and EITHER the
#           child is in that record's `children_grant` (frozen ids, from `+children`,
#           #504: since 1.6 EVERY live chip the conductor spawned, whatever day it
#           started, and the chip must still be live — `isArchived` false — when
#           checked, #560) OR the child is ABSENT from `children_snapshot` (every child that
#           existed when the conductor declared — ordering without wall clocks,
#           #494) AND was spawned after `recorded_at` (#490, kept as defence in
#           depth). Each record is re-verified against the declaring CLI session's
#           TRANSCRIPT, fail-closed: the exact phrase as a human-origin, non-meta
#           turn, dated today, not the session's first human turn, not revoked.
#   status  — read-only report for humans and agents.
#   guard   (PreToolUse) — refuses tool calls that WRITE the declarations dir, the
#           ludicrous ledger or the desktop session metadata; a plain read-only
#           command naming them passes (#471).
#   ledger-add / sweep — the LUDICROUS SWEEP LEDGER (#495, LCX 1.7x), below.
#
# WHAT THIS CANNOT DO — stated so nobody reads more into it. Every file here,
# the transcripts and the desktop metadata included, is writable by any process
# running as this OS user. A deliberate forger with a shell can write a record,
# a transcript line and a metadata file. What is closed is the ORDINARY path:
# no agent writes a declaration in the course of normal work, a copied marker is
# ignored, a relayed approval is not an input, and forging now takes a
# multi-file, guard-evading act that leaves a trail. True unforgeability needs a
# separate OS identity for agent sessions; that is out of scope. The lineage and
# children come from the desktop app's undocumented metadata format: every read
# goes through ONE adapter, and a shape it does not recognise is reported as
# `declared=unknown`, never as a quiet "no".
#
# Exit codes (check): 0 declared · 1 not declared (reason printed) · 3 unknown /
# cannot verify · 64 usage. Callers treat 1 and 3 alike: not declared. record,
# status and guard-allow always exit 0 (a UserPromptSubmit hook must never brick
# a prompt). guard exits 2 to refuse.
set -u

DECL_VERSION='2.2'
# The record schema whose declarations persist (2.2). Older records are judged
# by the same-day rule they were written under.
DECL_PERSIST_V=3
CONFIRM_DAYS=7
HOOK_DIR="${BASH_SOURCE[0]%/*}"
case $HOOK_DIR in "${BASH_SOURCE[0]}") HOOK_DIR='.' ;; esac
LIB_OK=0
if [ -r "$HOOK_DIR/lib-hook-input.sh" ]; then
  . "$HOOK_DIR/lib-hook-input.sh" 2>/dev/null
  if [ "${HOOK_INPUT_LIB_LOADED:-}" = 1 ] && declare -F hook_state_dir >/dev/null 2>&1 \
     && declare -F hook_json_top >/dev/null 2>&1 && declare -F hook_json_field >/dev/null 2>&1 \
     && declare -F hook_strip_heredocs >/dev/null 2>&1; then
    LIB_OK=1
  fi
fi

# The mode words the merge gate has always accepted, plus `ludicrous` (#495,
# LCX 1.7x: the merge gate's ludicrous path — patterns/ludicrous-mode.md), plus
# `off`. Recording, expiry, verification and inheritance are mode-agnostic, so
# ludicrous gets all of them unchanged, #490's spawn-time rule included.
DECL_MODES='solo-dev|full-send|bug-bash|e2e|end-to-end|ludicrous'
DOC='patterns/solo-dev-mode.md §"Conductor delegation"'

have_jq() { jq -n 'true' >/dev/null 2>&1; }

# CRLF (1.9, #619). A Windows text-mode jq writes every LF as CRLF. `$(…)` drops
# only a FINAL \r\n, and only under some bash builds, so a multi-line output keeps
# a \r on every other line, and a single-line one keeps it under a bash that does
# not drop it. CR is a PLAIN variable on purpose: bash 5.3 leaves $'\r' unexpanded
# inside a quoted pattern in an array compound assignment — `arr+=("${f%$'\r'}")`
# stripped nothing, and that was the bug. crlf_undo <var> undoes text mode in
# place: each CRLF back to LF (exactly once: the inverse of what text mode did,
# so a \r that was data stays), and a trailing CR dropped. No process, bash 3.2+.
CR=$'\r'
crlf_undo() {
  local _cu=${!1}
  _cu=${_cu//"$CR"$'\n'/$'\n'}
  printf -v "$1" '%s' "${_cu%"$CR"}"
}

# ONE CLOCK (#507). "Today" used to be whatever zone the reading process had:
# jq's localtime and bash `date` both honour TZ (measured 2026-10-02, Windows
# Git Bash: TZ unset reads the system zone, -0700; TZ=UTC moves both), so a
# record written at 18:00 -0700 read as "yesterday" to any checker running
# under TZ=UTC. Now a day is always the calendar day at a FIXED UTC offset,
# computed from an epoch with jq's gmtime, which no TZ can move:
#   · a record carries its declarer's offset — the +HHMM suffix of recorded_at,
#     mirrored in tz_offset beside recorded_epoch (v2); a v1 record has the
#     suffix alone;
#   · every "today" a record is judged against — its own date, its @declare
#     turn's day, a chip's spawn or grant day — is evaluated at THAT offset;
#   · the declarer's offset is the machine's zone as `env -u TZ date` reads it,
#     so a TZ exported in some shell cannot move the declarer's day either.
#
# THE CLOCK IS READ LAZILY, IN THREE PROCESSES (1.7, #578). It used to be read at
# load time in eight, so EVERY prompt paid for it before record's fast path,
# and on a loaded Windows box a process costs 0.3–1 s (measured 2026-10-07: a
# real `@declare ludicrous` replay took 46 s against the harness's 30 s hook
# timeout, which cancelled it silently). decl_clock sets NOW_S, SYS_OFF, TODAY,
# YDAY, TMRW and NOW_STAMP; every command calls it before reading any of them.
NOW_S=''; SYS_OFF=''; TODAY=''; YDAY=''; TMRW=''; NOW_STAMP=''
# off_secs <+HHMM> -> the signed offset in seconds; fails on anything else.
off_secs() {
  case $1 in [+-][01][0-9][0-5][0-9]) ;; *) return 1 ;; esac
  local secs=$(( 10#${1:1:2} * 3600 + 10#${1:3:2} * 60 ))
  [ "${1:0:1}" = - ] && secs=$(( -secs ))
  echo "$secs"
}
# day_at <epoch-seconds> <+HHMM> -> YYYY-MM-DD at that offset.
day_at() {
  local o; o=$(off_secs "$2") || return 1
  case $1 in ''|*[!0-9]*) return 1 ;; esac
  local d
  d=$(jq -rn --argjson s "$1" --argjson o "$o" '($s + $o) | strftime("%Y-%m-%d")' 2>/dev/null) || return 1
  crlf_undo d
  printf '%s\n' "$d"
}
today_in() {
  # The machine's own offset is answered from the clock already read: no process.
  [ "$1" = "$SYS_OFF" ] && [ -n "$TODAY" ] && { printf '%s\n' "$TODAY"; return 0; }
  day_at "$NOW_S" "$1"
}
# now_stamp -> the writer's recorded_at: local time at SYS_OFF, with the offset.
now_stamp() { [ -n "$NOW_STAMP" ] && printf '%s\n' "$NOW_STAMP"; }
decl_clock() {
  local offs line
  # The epoch (no TZ can move it) and the machine's zone as `env -u TZ` reads
  # it: the same two readings, spelled exactly as before (#507's suite stands in
  # for the machine's zone with a `date` that answers `+%z`).
  NOW_S=$(date +%s 2>/dev/null) || NOW_S=''
  SYS_OFF=$(env -u TZ date +%z 2>/dev/null) || SYS_OFF=''
  case $NOW_S in ''|*[!0-9]*) NOW_S='' ;; esac
  offs=$(off_secs "$SYS_OFF") || { SYS_OFF=''; offs=''; }
  [ -n "$NOW_S" ] && [ -n "$offs" ] || return 0
  # ONE jq for today, yesterday, tomorrow and the record's recorded_at stamp.
  line=$(jq -rn --argjson s "$NOW_S" --argjson o "$offs" --arg z "$SYS_OFF" \
    '[(($s + $o) | strftime("%Y-%m-%d")), (($s - 86400 + $o) | strftime("%Y-%m-%d")),
      (($s + 86400 + $o) | strftime("%Y-%m-%d")), ((($s + $o) | strftime("%Y-%m-%dT%H:%M:%S")) + $z)] | join(" ")' 2>/dev/null) || line=''
  crlf_undo line
  read -r TODAY YDAY TMRW NOW_STAMP <<EOF
$line
EOF
  case $TODAY in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;; *) TODAY='' ;; esac
}

# The ONE definition of a harness reminder block. The recorder and the transcript
# reader both strip it with this text, so they can never disagree again (the
# 16:02Z silent miss was exactly that disagreement).
STRIP_JQ='def strip_reminders: gsub("<system-reminder>[\\s\\S]*?</system-reminder>"; "");'

# The ONE definition of "a turn the human typed", as {sid, ts, c}. Two shapes
# (measured 2026-10-02 23:42 -0700, this chip's own transcript):
#   · a prompt typed while the session is idle: a type "user" entry;
#   · a prompt typed while the session is MID-TURN: NO user entry at all, but a
#     type "attachment" entry, attachment.type "queued_command", carrying the
#     prompt and its own origin. The recorder fires on it like any prompt, so a
#     reader that knew only the first shape wrote RECORDED and then verified
#     declared=no. Peer messages and subagent hand-backs arrive in the SAME
#     shape with origin.kind "peer", so the origin must say human here too.
HUMAN_JQ='def human_entry:
  if .type == "user" and (.isMeta // false) != true and ((.origin.kind // .turnOrigin // "") == "human")
    then {k: "user", sid: .sessionId, ts: (.timestamp // ""), c: .message.content}
  elif .type == "attachment" and (.isMeta // false) != true
       and ((.attachment.type // "") == "queued_command") and ((.attachment.commandMode // "") == "prompt")
       and ((.attachment.origin.kind // "") == "human")
    then {k: "queued", sid: .sessionId, ts: (.attachment.timestamp // .timestamp // ""), c: .attachment.prompt}
  else empty end;'
# A PRIOR TURN, for the first-turn rule only (2.0, #670): a human turn, or the
# prompt a session was STARTED with. The desktop app now records a chip's
# opening prompt as turnOrigin "sdk" (measured 2026-11-04 on this very lane),
# so it was no turn at all, and the human's first `@declare` in every spawned
# chip read as the session's FIRST turn and was refused. It still never
# declares: the declaration itself must be a human turn (human_entry).
PRIOR_JQ='def prior_entry:
  if .type == "user" and (.isMeta // false) != true and ((.origin.kind // .turnOrigin // "") == "sdk")
    then {k: "sdk", sid: .sessionId, ts: (.timestamp // ""), c: .message.content}
  else human_entry end;'

# The origin of every turn-shaped entry, typed or not, with its normalised text:
# "<origin>\t<text>". The recorder asks it of THIS prompt's own entry, which the
# harness has already written for a queued (mid-turn) prompt. meta / non-prompt
# entries report as such, so nothing but a human-typed prompt reads "human".
ORIGIN_JQ='def turn_origin:
  if .type == "user" then
    {o: (if (.isMeta // false) == true then "meta" else (.origin.kind // .turnOrigin // "none") end), c: .message.content}
  elif .type == "attachment" and ((.attachment.type // "") == "queued_command") then
    {o: (if (.attachment.commandMode // "") != "prompt" then "non-prompt" elif (.isMeta // false) == true then "meta"
         else (.attachment.origin.kind // "none") end), c: .attachment.prompt}
  else empty end;'

# A title is agent-writable: it is printed for the human's eyes only, one line,
# no control characters, bounded, and never read for authority.
safe_title() { printf '%s' "$1" | tr -d '\000-\037\177' | cut -c1-60; }

# Where declarations live: hook_state_dir's repo-level dir. `LETTUCE_STATE_DIR`
# overrides it for the suite, and is kept HERE rather than in the shared helper
# so that helper stays exactly its agreed contract. It carries the trust
# CLAUDE_PROJECT_DIR already carries for every other marker: a hook's
# environment comes from the harness, never from the agent's shell.
decl_state_dir() {
  if [ -n "${LETTUCE_STATE_DIR:-}" ]; then printf '%s\n' "$LETTUCE_STATE_DIR"; return 0; fi
  hook_state_dir "$1"
}
valid_sid() { case $1 in ''|*[!A-Za-z0-9-]*) return 1 ;; esac; return 0; }

# ── the DESKTOP ADAPTER (1.4) ────────────────────────────────────────────────
# Every read of the desktop app's session metadata goes through here. Outcomes
# are explicit, because the format is the app's, undocumented, and measured on
# a handful of files: found · not_found · malformed · ambiguous · scan_error.
# Only `found` and `not_found` are answers; everything else is reported loudly.
#
# The roots (1.8, #616): the Windows packaged (MSIX) app keeps its records under
# %LOCALAPPDATA%\Claude-Data\claude_<package-id>\claude-code-sessions, and the
# Roaming root is gone on such a machine (measured 2026-10-20: claude_pzs8sxrjxfjjc).
# Every root is kept and every one is searched: a session id held under two
# roots, or under two claude_* packages, is AMBIGUOUS, never first-match.
# desktop_root_list fills DR_ROOTS in-process (no subshell, per 1.7's budget).
# The package is a glob with a QUOTED prefix, expanded only when LOCALAPPDATA is
# set (an empty one would glob from /); an unmatched glob stays a literal path
# that `-d` rejects (nullglob, if set, gives nothing: just as good). The two
# shell options that would change that are pinned around the glob and restored
# (codex advisory on #617): failglob would abort the hook on a machine with no
# package, and noglob (set -f) would hide every package as a literal path.
# A Claude-Data or claude_* directory that EXISTS but cannot be listed or
# entered sets DR_SCAN_ERR=1 (codex advisory on #617): an unmatched glob there
# is "could not look", never "nothing there", and every reader of DR_ROOTS turns
# it into scan_error rather than a quiet not_found.
desktop_root_list() {
  local r p cdd fg=0 nf=0
  DR_ROOTS=(); DR_SCAN_ERR=0
  for r in "${APPDATA:+$APPDATA/Claude/claude-code-sessions}" \
           "${HOME:+$HOME/Library/Application Support/Claude/claude-code-sessions}" \
           "${XDG_CONFIG_HOME:-${HOME:-/nonexistent}/.config}/Claude/claude-code-sessions"; do
    [ -n "$r" ] && [ -d "$r" ] && DR_ROOTS+=("$r")
  done
  if [ -n "${LOCALAPPDATA:-}" ]; then
    shopt -q failglob && { fg=1; shopt -u failglob; }
    case $- in *f*) nf=1; set +f ;; esac
    cdd="$LOCALAPPDATA/Claude-Data"
    if [ -d "$cdd" ] && { [ ! -r "$cdd" ] || [ ! -x "$cdd" ]; }; then DR_SCAN_ERR=1; fi
    for p in "$cdd"/claude_*; do
      [ -d "$p" ] || continue
      if [ ! -r "$p" ] || [ ! -x "$p" ]; then DR_SCAN_ERR=1; continue; fi
      r="$p/claude-code-sessions"
      [ -d "$r" ] && DR_ROOTS+=("$r")
    done
    [ "$fg" = 1 ] && shopt -s failglob
    [ "$nf" = 1 ] && set -f
  fi
  return 0
}

# adapter_candidates <needle> -> every desktop file containing the literal
# needle, one per line, across ALL roots; a line `__SCAN_ERROR__` if find failed.
adapter_candidates() {
  local needle="$1" root out line bad=0
  # The roots in-process and no temp file (1.7, #578): a scan was mktemp, a roots
  # subshell, find, grep and rm, and the recorder scans three times; under load
  # mktemp and rm alone cost ~4 s. grep -l exits 1 on "no match", which find
  # passes on as a status, so only stderr tells a real failure (an unreadable
  # directory or file). It is merged into the output here: every match is a
  # path under the root find was given, so any other line is an error message.
  desktop_root_list
  [ "$DR_SCAN_ERR" = 1 ] && bad=1
  for root in ${DR_ROOTS[@]+"${DR_ROOTS[@]}"}; do
    out=$(find "$root" -maxdepth 3 -name 'local_*.json' -type f -exec grep -lF -- "$needle" {} + 2>&1)
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      case $line in "$root"/*) printf '%s\n' "$line" ;; *) bad=1 ;; esac
    done <<EOF
$out
EOF
  done
  [ "$bad" = 1 ] && echo '__SCAN_ERROR__'
  return 0
}

# LIVE (#560): a desktop session is live iff the app's own `isArchived` is the
# boolean false. `true` is archived; anything else (absent, null, a string) is
# '' = UNKNOWN, and every consumer fails closed on it. Measured 2026-10-07: every
# local_*.json on this machine carries `isArchived` as a boolean.
LIVE_JQ='def live_word: if . == false then "live" elif . == true then "archived" else "" end;'

# Every id regex is anchored \A ... \z, never ^ ... $: jq's $ also matches before a
# final newline, so "local_cond\n" passed (codex r2 on #565), and a newline cuts the
# U+001F record that `read -r` parses.
#
# One parse per candidate. A file MATCHES the CLI id when its cliSessionId or one
# of its priorCliSessionIds is that id; mentioning it in text is not a match.
ADAPTER_JQ=$LIVE_JQ'
  def ids_ok: type == "array" and all(.[]; type == "string" and test("\\A[A-Za-z0-9-]+\\z"));
  if type != "object" then "malformed\tnot a JSON object"
  elif (.cliSessionId | type) != "string" or (.sessionId | type) != "string" then "malformed\tno sessionId/cliSessionId"
  else
    .cliSessionId as $c | .sessionId as $l | (.priorCliSessionIds // []) as $p
    | if ($p | ids_ok | not) then "malformed\tpriorCliSessionIds is not a list of ids"
      elif ($c == $s or ($p | index($s)) != null) | not then "nomatch"
      elif ($c | test("\\A[A-Za-z0-9-]+\\z") | not) or ($l | test("\\Alocal_[A-Za-z0-9-]+\\z") | not) then "malformed\tids are not ids"
      elif (.spawnedFrom.sessionId // "" | tostring | test("\\A(local_[A-Za-z0-9-]+)?\\z") | not) then "malformed\tspawnedFrom.sessionId is not a desktop session id"
      elif ($p | index($c)) != null then "malformed\tpriorCliSessionIds repeats the current id"
      else
        ([$c] + ($p | reverse) | reduce .[] as $x ([]; if any(.[]; . == $x) then . else . + [$x] end)) as $lin
        | ["match", $l, ($lin | join(",")),
           (.createdAt | if type == "number" and . > 0 and . < 100000000000000 then (floor | tostring) else "" end),
           (.spawnedFrom.sessionId // "" | tostring), (.isArchived | live_word),
           (.title // "" | tostring | gsub("[[:cntrl:]\u001f]"; " ") | .[0:60])] | join("\u001f")
      end
  end'

# adapter_lookup <cli-id> -> sets AL_OUT (outcome), AL_WHY, AL_FILE, AL_LOCAL,
# AL_LINEAGE (csv, current first), AL_CREATED (ms or ''), AL_PARENT, AL_LIVE
# (live | archived | '' = unknown, #560), AL_TITLE.
adapter_lookup() {
  local sid="$1" try cands f out matches bad mline
  AL_OUT=''; AL_WHY=''; AL_FILE=''; AL_LOCAL=''; AL_LINEAGE=''; AL_CREATED=''; AL_PARENT=''; AL_LIVE=''; AL_TITLE=''
  for try in 1 2; do
    matches=0; bad=''; mline=''
    cands=$(adapter_candidates "\"$sid\"")
    case $cands in *__SCAN_ERROR__*) AL_OUT=scan_error; AL_WHY="the desktop session metadata could not be scanned"; return 0 ;; esac
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      out=$(jq -r --arg s "$sid" "$ADAPTER_JQ" "$f" 2>/dev/null) || out=''
      crlf_undo out
      [ -n "$out" ] || out=$'malformed\tunparseable JSON'
      case $out in
        match$'\037'*) matches=$((matches + 1)); mline=$out; AL_FILE=$f ;;
        nomatch) ;;
        *) bad="$bad ${f##*/} (${out#*$'\t'});" ;;
      esac
    done <<EOF
$cands
EOF
    # A half-written file is transient: look once more before calling it malformed.
    [ -z "$bad" ] && break
    [ "$try" = 1 ] && sleep 1
  done
  if [ "$matches" -gt 1 ]; then AL_OUT=ambiguous; AL_WHY="$matches desktop sessions claim CLI id $sid"; return 0; fi
  if [ -n "$bad" ]; then AL_OUT=malformed; AL_WHY="desktop metadata shape unrecognized:$bad"; return 0; fi
  if [ "$matches" -eq 0 ]; then AL_OUT=not_found; return 0; fi
  IFS=$'\037' read -r _ AL_LOCAL AL_LINEAGE AL_CREATED AL_PARENT AL_LIVE AL_TITLE <<EOF
$mline
EOF
  AL_OUT=found
}

# adapter_by_local <local_id> -> the same fields for the desktop session whose
# own sessionId is <local_id> (a conductor found through a child's spawnedFrom).
adapter_by_local() {
  local lid="$1" root f n=0 cli errf
  AL_OUT=''; AL_WHY=''
  case $lid in local_*) ;; *) AL_OUT=malformed; AL_WHY="spawnedFrom '$lid' is not a desktop session id"; return 0 ;; esac
  case ${lid#local_} in ''|*[!A-Za-z0-9-]*) AL_OUT=malformed; AL_WHY="spawnedFrom '$lid' is not a desktop session id"; return 0 ;; esac
  # A find that FAILS (an unreadable root) is a scan error, never "not found"
  # (codex r7): adapter_candidates already reads stderr this way.
  errf=$(mktemp 2>/dev/null) || { AL_OUT=scan_error; AL_WHY="the desktop session metadata could not be scanned"; return 0; }
  desktop_root_list
  for root in ${DR_ROOTS[@]+"${DR_ROOTS[@]}"}; do
    while IFS= read -r f; do [ -n "$f" ] && { n=$((n + 1)); AL_FILE=$f; }; done <<EOF
$(find "$root" -maxdepth 3 -name "$lid.json" -type f 2>>"$errf")
EOF
  done
  if [ -s "$errf" ] || [ "$DR_SCAN_ERR" = 1 ]; then rm -f "$errf" 2>/dev/null; AL_OUT=scan_error; AL_WHY="the desktop session metadata could not be scanned for $lid"; return 0; fi
  rm -f "$errf" 2>/dev/null
  [ "$n" -eq 0 ] && { AL_OUT=not_found; return 0; }
  [ "$n" -gt 1 ] && { AL_OUT=ambiguous; AL_WHY="$n desktop files are named $lid.json"; return 0; }
  cli=$(jq -r '.cliSessionId // empty' "$AL_FILE" 2>/dev/null); crlf_undo cli
  valid_sid "$cli" || { AL_OUT=malformed; AL_WHY="desktop metadata shape unrecognized: $lid has no usable cliSessionId"; return 0; }
  adapter_lookup "$cli"
  [ "$AL_OUT" = found ] && [ "$AL_LOCAL" != "$lid" ] && { AL_OUT=ambiguous; AL_WHY="CLI id $cli is claimed by $AL_LOCAL, not $lid"; }
  return 0
}

# adapter_children's reading of ONE desktop file (run as "$LIVE_JQ$CHILD_JQ"):
# "<child>\037<ms>\037<live>\037<title>" when it is a child of $p, "-" when it
# is not, "!" when it has no usable shape.
CHILD_JQ='if type == "object" and (.sessionId | type) == "string" and (.sessionId | test("\\Alocal_[A-Za-z0-9-]+\\z")) then
    (if (.spawnedFrom.sessionId // "") == $p and .sessionId != $p then
       [.sessionId, (.createdAt | if type == "number" and . > 0 and . < 100000000000000 then (floor | tostring) else "" end),
        (.isArchived | live_word), (.title // "" | tostring | gsub("[[:cntrl:]\u001f]"; " ") | .[0:60])] | join("\u001f")
     else "-" end)
  else "!" end'

# adapter_children <local_id> -> prints "<child_local>\t<createdAt-ms>\t<live>\t<title>"
# (<live> as AL_LIVE: live | archived | '' = unknown, #560)
# per child, across ALL roots; returns 1 when the snapshot cannot be trusted
# (a candidate that does not parse, or a listing that changed between two reads).
adapter_children() {
  local lid="$1" a b f out rc=0 list=''
  a=$(adapter_candidates "\"$lid\"" | sort)
  case $a in *__SCAN_ERROR__*) return 1 ;; esac
  # ONE jq over every candidate (1.7, #578): a conductor's chips each cost a jq,
  # and twenty chips under load cost more than the whole hook timeout. Each
  # output line carries its input_filename, and the batch is used ONLY when every
  # candidate, in order, produced exactly one line and nothing is left over;
  # anything else — a file that does not parse stops jq, a file holding two
  # values, a name jq spells differently — falls through to the one-file-at-a-
  # time reading below, unchanged, which judges each file exactly as before.
  local bl=() bi=0 bn bres fl=() ok=1
  while IFS= read -r f; do [ -n "$f" ] && fl+=("$f"); done <<EOF
$a
EOF
  if [ "${#fl[@]}" -gt 0 ] && out=$(jq -r --arg p "$lid" "$LIVE_JQ$CHILD_JQ"' | input_filename + "\u001f" + .' "${fl[@]}" 2>/dev/null); then
    # 1.9 (#619): `bl+=("${f%$'\r'}")` stripped NOTHING under bash 5.3 (no
    # ANSI-C expansion in a quoted pattern inside an array compound assignment),
    # so every non-chip line read as `-\r` and failed the snapshot. Each line is
    # stripped through the plain CR (a title's own control characters are
    # already blanked by CHILD_JQ, so the only \r a line can end in is text mode's).
    while IFS= read -r f; do bl+=("${f%"$CR"}"); done <<EOF
$out
EOF
    for f in "${fl[@]}"; do
      bn=0
      while [ "$bi" -lt "${#bl[@]}" ] && [ "${bl[$bi]%%$'\037'*}" = "$f" ]; do
        bn=$((bn + 1)); bres=${bl[$bi]#*$'\037'}; bi=$((bi + 1))
      done
      [ "$bn" = 1 ] || { ok=0; break; }
      case $bres in
        '!'|'') rc=1 ;;
        -) ;;
        local_*) list="$list$bres"$'\n' ;;
        *) rc=1 ;;
      esac
    done
    [ "$bi" -eq "${#bl[@]}" ] || ok=0
    if [ "$ok" = 1 ]; then
      b=$(adapter_candidates "\"$lid\"" | sort)
      [ "$a" = "$b" ] || rc=1
      printf '%s' "$list"
      return $rc
    fi
    rc=0; list=''
  fi
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    out=$(jq -r --arg p "$lid" "$LIVE_JQ$CHILD_JQ" "$f" 2>/dev/null) || out='!'
    crlf_undo out
    case $out in
      '!'|'') rc=1 ;;
      -) ;;
      local_*) list="$list$out"$'\n' ;;
      *) rc=1 ;;
    esac
  done <<EOF
$a
EOF
  b=$(adapter_candidates "\"$lid\"" | sort)
  [ "$a" = "$b" ] || rc=1
  printf '%s' "$list"
  return $rc
}

# ── records ──────────────────────────────────────────────────────────────────
# rec_read <file> -> one line, fields joined by \037: v sid mode scope date gen
# transcript desktop_session lineage(csv) snapshot_ok recorded_at tz_offset.
# Empty when the file does not parse.
rec_read() {
  local r
  r=$(jq -r '[(.v // 1 | tostring), (.sid // ""), (.mode // ""), (.scope // "plain"), (.date // ""),
          (.gen // 0 | tostring), (.transcript // ""), (.desktop_session // "" | tostring),
          ((.lineage // []) | map(tostring) | join(",")), (.snapshot_ok // false | tostring),
          (.recorded_at // "" | tostring), (.tz_offset // "" | tostring)]
         | map(if type == "string" and (test("[\u001f\n]") | not) then . else "" end) | join("\u001f")' "$1" 2>/dev/null) || r=''
  crlf_undo r
  [ -n "$r" ] && printf '%s\n' "$r"
  return 0
}

# rec_v <file> -> the record's schema version (1 when absent), CRLF undone.
rec_v() { local r; r=$(jq -r '.v // 1 | tostring' "$1" 2>/dev/null); crlf_undo r; printf '%s\n' "$r"; }

# rec_off <recorded_at> <tz_offset> -> the declarer's +HHMM, or fail (#507):
# recorded_at must be the writer's own format, and a tz_offset, when the record
# carries one, must agree with its suffix.
rec_off() {
  case $1 in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9][+-][0-9][0-9][0-9][0-9]) ;; *) return 1 ;; esac
  local o="${1:19:5}"
  [ -z "$2" ] || [ "$2" = "$o" ] || return 1
  off_secs "$o" >/dev/null || return 1
  echo "$o"
}
# rec_is_today <date> <recorded_at> <tz_offset> -> 0 iff the record is a
# candidate for TODAY; prints, on 1, why it is stale. The ONE predicate decide()
# and the recorder's generation count share.
#   · a usable offset: the day of recorded_at — the writer's clock reading — at
#     that offset must be today. NOT .date (codex r5): a newest record whose
#     .date is corrupt but whose recorded_at is today stays a candidate, and
#     verify_record refuses it; filtering on .date skipped it and let an older
#     record (and an older +children grant) decide.
#   · no usable offset (#507): its day cannot be placed, so a .date within a day
#     of today here keeps it a candidate (any zone's today is within a day of
#     this machine's); verify_record refuses it.
# 2.2 (#545): rec_in_force <v> <date> <recorded_at> <tz_offset>. A record at
# schema DECL_PERSIST_V or later is ALWAYS a candidate: it persists until a newer
# record (a re-declare or a tombstone) outranks it. A malformed one stays a
# candidate too, so verify_record refuses it rather than letting an older record
# decide. An older record keeps the same-day rule it was written under.
rec_in_force() {
  local v="$1"; shift
  case $v in ''|*[!0-9]*) v=1 ;; esac
  [ "$v" -ge "$DECL_PERSIST_V" ] && return 0
  local why
  why=$(rec_is_today "$@") && return 0
  # Said in so many words (conductor, 2026-11-18): a record left over from before
  # the vend reads as undeclared, and the reason must say why, so nobody thinks
  # the vend broke their declaration.
  echo "it is a pre-2.2 (v$v) record, which lapses at midnight — $why; the human re-declares once ('@declare <mode>'), and a 2.2 declaration persists"
  return 1
}
rec_is_today() {
  local date="$1" rat="$2" tzo="$3" off today
  if off=$(rec_off "$rat" "$tzo"); then
    today=$(today_in "$off")
    [ "${rat%%T*}" = "$today" ] && return 0
    echo "it was recorded at '$rat', not today ($today at its declarer's offset)"; return 1
  fi
  case $date in "$TODAY"|"$YDAY"|"$TMRW") return 0 ;; esac
  echo "it is dated '$date' with no usable offset, not today"; return 1
}

# spawned_after <record-file> <spawned-ms> -> 0 iff the child was spawned TODAY
# and AFTER the declaration was recorded (#490). Prints the reason either way.
# Every missing or unreadable input is "no".
spawned_after() {
  local rec="$1" ms="$2" at tzo rv off offs today decl_s spawn_s spawn_day spawn_hms jout persist=0
  jout=$(jq -r '[(.recorded_at // "" | tostring), (.tz_offset // "" | tostring), (.v // 1 | tostring)] | join("\u001f")' "$rec" 2>/dev/null)
  crlf_undo jout
  IFS=$'\037' read -r at tzo rv <<EOF
$jout
EOF
  # 2.2 (#545): a persistent (v3) declaration reaches a chip started on ANY day
  # after it; spawn time must still postdate recorded_at, to the second.
  case $rv in ''|*[!0-9]*) ;; *) [ "$rv" -ge "$DECL_PERSIST_V" ] && persist=1 ;; esac
  # The writer's own format, and nothing looser: local time with a numeric offset.
  case $at in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9][+-][0-9][0-9][0-9][0-9]) ;;
    *) echo "the conductor's declaration carries no usable recorded_at ('$at'), so this session's spawn cannot be placed after it (fail closed)"; return 1 ;;
  esac
  off=$(rec_off "$at" "$tzo") && offs=$(off_secs "$off") || { echo "the conductor's declaration carries no usable UTC offset ('$at', tz_offset '$tzo'), so its day cannot be placed (fail closed, #507)"; return 1; }
  today=$(today_in "$off")
  [ "$persist" = 1 ] || [ "${at%%T*}" = "$today" ] || { echo "the conductor's declaration was recorded at $at, not today ($today at its offset $off)"; return 1; }
  [ -n "$ms" ] || { echo "the desktop app recorded no spawn time (createdAt) for this session, so it cannot be shown to postdate the conductor's declaration (fail closed)"; return 1; }
  # UTC = the local clock reading minus its offset.
  decl_s=$(jq -rn --arg a "$at" '($a[0:19] + "Z" | fromdateiso8601)
      - ((if $a[19:20] == "-" then -1 else 1 end) * (($a[20:22] | tonumber) * 3600 + ($a[22:24] | tonumber) * 60))' 2>/dev/null)
  crlf_undo decl_s
  jout=$(jq -rn --arg ms "$ms" --argjson o "$offs" '(($ms | tonumber / 1000 | floor) + $o) as $t | [($t | strftime("%Y-%m-%d")), ($t | strftime("%H:%M:%S"))] | join("\u001f")' 2>/dev/null)
  crlf_undo jout
  IFS=$'\037' read -r spawn_day spawn_hms <<EOF
$jout
EOF
  case $decl_s in ''|*[!0-9]*) echo "the conductor's recorded_at '$at' could not be parsed (fail closed)"; return 1 ;; esac
  case $spawn_day in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;; *) echo "this session's spawn time ($ms) could not be parsed (fail closed)"; return 1 ;; esac
  [ "$persist" = 1 ] || [ "$spawn_day" = "$today" ] || { echo "this session was spawned on $spawn_day, not today: a legacy (pre-2.2) declaration reaches only the chips it starts the day it declares (the human re-declares once to make it persist)"; return 1; }
  # A spawn dated after today has not happened yet: whatever the schema, a
  # createdAt in the future is clock skew or a forgery, never an order (fail closed).
  [[ "$spawn_day" > "$today" ]] && { echo "this session's spawn time is dated $spawn_day, after today ($today at the conductor's offset $off): a spawn cannot lie in the future (clock skew fails closed)"; return 1; }
  # Whole seconds on both sides, and strictly after: a spawn in the same second
  # as the record cannot be ordered, so it does not inherit.
  spawn_s=$((ms / 1000))
  [ "$spawn_s" -gt "$decl_s" ] || { echo "this session was spawned at $spawn_hms, not after the conductor declared at ${at#*T} (spawned before the conductor declared): if this chip should be covered, the human types '@declare <mode> +children' in the conductor to grant every live chip it already started, whatever day ($DOC)"; return 1; }
  echo "spawned at $spawn_hms, after the conductor declared at ${at#*T}"
  return 0
}

# human_turns <transcript> <sid> [offset-seconds] — the human-origin, non-meta
# user turns of a transcript, oldest first, one per line as "<date>\t<text>",
# the date taken at the given UTC offset (default 0; #507). System-reminder blocks the harness splices into
# a turn are removed first; a turn carrying a tool_result is not a prompt.
# Peer messages (origin.kind=peer, isMeta) are excluded — they were never typed.
# 1.4: a turn counts as human only when its origin SAYS human. A missing origin
# used to default to human, which let any channel that omits it (a scheduled
# prompt, a harness notice) pass as typed — the trust boundary the reminder strip
# would otherwise have widened (eng review, 2026-10-01).
human_turns() {
  local transcript="$1" sid="$2" offs="${3:-0}" pr="${4:-}" ht
  # Captured, undone (#619) and re-printed: a line's trailing \r hides its
  # @declare turn from the anchored greps in transcript_declares (no declaration
  # verifies) and own_off_today (a missed revocation: the fail-OPEN direction).
  # With "prior" (4th arg, 2.0), a session-start prompt is a line too, as a
  # placeholder that can never match the declaration grammar: it numbers the
  # turns for the first-turn rule and declares nothing.
  ht=$(jq -r --arg sid "$sid" --argjson off "$offs" --arg pr "$pr" "$STRIP_JQ$HUMAN_JQ$PRIOR_JQ"'
    (if $pr == "prior" then prior_entry else human_entry end)
    | select((.sid // $sid) == $sid)
    | . as $e
    | (.c) as $c
    | select(($c | type) == "string"
             or ([ $c[]? | select(type == "object" and .type == "tool_result") ] | length) == 0)
    | (if ($c | type) == "string" then $c
       else ([ $c[]? | select(type == "object" and .type == "text") | .text ] | join("\n")) end)
    | strip_reminders
    | gsub("^\\s+|\\s+$"; "") | gsub("\\s+"; " ") as $t
    # An EMPTY turn (nothing left once system-reminders are stripped) is not a
    # human turn: counted, it would sit in front of a chips first real prompt and
    # let that prompt pass as "not the first" (codex review, 2026-09-28).
    | select($t != "")
    | (($e.ts // "") | if . == "" then "" else
         (sub("[.][0-9]+Z$"; "Z") | fromdateiso8601 + $off | strftime("%Y-%m-%d")) end) as $d
    | "\($d)\t" + (if $e.k == "sdk" then "(the prompt this session was started with)" else $t end)' "$transcript" 2>/dev/null) || return 1
  crlf_undo ht
  [ -n "$ht" ] && printf '%s\n' "$ht"
  return 0
}

# transcript_declares <transcript> <sid> <mode> <scope> <+HHMM> -> 0 iff the
# transcript itself shows the human declaring <mode> (with +children iff
# scope=children) today at the declarer's offset, on a turn that was not the
# first, and not revoked since.
# 2.2: <day> (6th) is the day the declaring turn must carry — the record's own
# day for a persistent record; today when omitted. Only the turn's text and day
# bind it: no later declaration-grammar turn may follow it (keep is not one).
transcript_declares() {
  local transcript="$1" sid="$2" mode="$3" scope="${4:-plain}" off="$5" offs today turns n last_idx last_line want
  [ -r "$transcript" ] || { echo "transcript unreadable: $transcript"; return 1; }
  offs=$(off_secs "$off") || { echo "no usable UTC offset '$off'"; return 1; }
  if [ -n "${6:-}" ]; then today=$6; else today=$(today_in "$off"); fi
  turns=$(human_turns "$transcript" "$sid" "$offs" prior) || { echo "transcript unparseable"; return 1; }
  [ -n "$turns" ] || { echo "transcript holds no human turns"; return 1; }
  # The LAST turn that IS a declaration decides (so a later `@declare off`
  # revokes). Only a turn matching the grammar exactly counts — the same test the
  # writer applies — so a later message that merely MENTIONS the phrase ("type
  # @declare off to stop") neither declares nor silently revokes.
  last_line=$(printf '%s\n' "$turns" | grep -nE $'\t'"@declare ((${DECL_MODES})( \\+children)?|off)\$" | tail -1)
  [ -n "$last_line" ] || { echo "transcript shows no @declare turn"; return 1; }
  last_idx=${last_line%%:*}
  [ "$last_idx" -gt 1 ] || { echo "the @declare turn was the session's FIRST turn (a chip prompt looks identical to a typed one there)"; return 1; }
  n=${last_line#*:}
  want="@declare $mode"; [ "$scope" = children ] && want="$want +children"
  [ "$n" = "$today"$'\t'"$want" ] || { echo "latest @declare turn is '${n#*$'\t'}' dated ${n%%$'\t'*}, not '$want' on $today (at $off)"; return 1; }
  return 0
}

# verify_record <state-dir> <sid> -> prints "<mode>\t<scope>" and returns 0 iff
# sid holds a valid declaration today; prints a reason and returns 1 otherwise.
verify_record() {
  local state="$1" sid="$2" rec r_v r_sid r_mode r_scope r_date r_gen r_tx r_ds r_lin r_sok r_rat r_tzo off today why
  rec="$state/declarations/$sid.json"
  [ -f "$rec" ] || { echo "no declaration record for session $sid"; return 1; }
  # One parse, every field — every merge pays for this, so no process per field.
  # Joined on the ASCII unit separator, NOT @tsv: @tsv escapes backslashes, and
  # a Windows transcript path (C:\Users\…) would come back doubled and unreadable,
  # failing every real declaration while forward-slash test fixtures stayed green.
  IFS=$'\037' read -r r_v r_sid r_mode r_scope r_date r_gen r_tx r_ds r_lin r_sok r_rat r_tzo <<EOF
$(rec_read "$rec")
EOF
  [ "$r_sid" = "$sid" ] || { echo "record names session '$r_sid', not $sid"; return 1; }
  # The harness names a session's transcript after the session. A record pointing
  # anywhere else is pointing at a transcript someone else chose (deep review).
  case ${r_tx##*[\\/]} in "$sid.jsonl") ;; *) echo "record's transcript is not this session's own (<id>.jsonl)"; return 1 ;; esac
  # The record's day, at the DECLARER'S offset (#507): its date must be the day
  # of its own recorded_at, and that day must be today at that offset — in
  # whatever zone the reading process runs.
  off=$(rec_off "$r_rat" "$r_tzo") || { echo "record carries no usable recorded_at / tz_offset ('$r_rat' / '$r_tzo'), so its day cannot be placed (#507)"; return 1; }
  today=$(today_in "$off")
  # An absent .v is a genuine v1 (rec_read reads it as 1); any other non-version
  # is refused, never read as legacy (codex on #545).
  case $r_v in ''|0|*[!0-9]*) echo "record schema version '$r_v' is not a version"; return 1 ;; esac
  if [ "$r_v" -ge "$DECL_PERSIST_V" ]; then
    # 2.2 (#545): a persistent record is bound to ITS OWN day, not to today:
    # .date must be the day of its recorded_at, that day cannot lie in the
    # future (OBS-161), and the transcript's declaring turn must carry it.
    case $r_date in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;; *) echo "record is dated '$r_date', not a date"; return 1 ;; esac
    [ "${r_rat%%T*}" = "$r_date" ] || { echo "record is dated '$r_date' but was recorded at '$r_rat' (the two must be one day at the declarer's offset $off)"; return 1; }
    [ -n "$today" ] && { [ "$r_date" = "$today" ] || [[ "$r_date" < "$today" ]]; } || { echo "record is dated '$r_date', after today ($today at the declarer's offset $off): a declaration cannot be dated in the future"; return 1; }
    today=$r_date
  else
    [ "$r_date" = "$today" ] || { echo "record is dated '$r_date', not today ($today at the declarer's offset $off) — a pre-2.2 (v$r_v) record lapses at midnight; the human re-declares once to make it persist"; return 1; }
    [ "${r_rat%%T*}" = "$today" ] || { echo "record was recorded at '$r_rat', not today ($today at the declarer's offset $off)"; return 1; }
  fi
  printf '%s' "$r_mode" | grep -Eqx "$DECL_MODES|off" || { echo "record mode '$r_mode' is not a declared mode"; return 1; }
  case $r_scope in plain|children) ;; *) echo "record scope '$r_scope' is not plain or children"; return 1 ;; esac
  [ "$r_mode" = off ] && [ "$r_scope" = children ] && { echo "a tombstone cannot carry +children"; return 1; }
  why=$(transcript_declares "$r_tx" "$sid" "$r_mode" "$r_scope" "$off" "$today") || { echo "transcript check failed: $why"; return 1; }
  printf '%s\t%s\n' "$r_mode" "$r_scope"
}

# decide <state-dir> <owner-local> <self-cli> <cli-id>... -> the ONE decision
# over a lineage (1.4). Sets D_STATE (declared | revoked | none | invalid |
# unknown), D_SID, D_REC, D_MODE, D_SCOPE, D_WHY, D_CODE.
#   · OWNERSHIP (codex r6): a lineage is whatever the desktop metadata lists, so
#     a session B that lists A's CLI id among its priors would otherwise decide
#     on A's records as its own. A DECLARATION counts only when it names the
#     owner desktop session (<owner-local>); one naming no desktop session counts
#     only for the CLI id that wrote it (<self-cli>). A TOMBSTONE counts whoever
#     wrote it: revoking is the safe direction (and keeps revoked_blind working).
#   · every record dated today for an id in the lineage is a candidate;
#   · the HIGHEST gen decides (the writer allocates gen under a lock, so it is
#     the order the human declared in — no clock, no array order); a tie cannot
#     be ordered and fails closed;
#   · the deciding record a tombstone → revoked, no verification needed;
#   · a same-day tombstone the deciding record never SAW (its sid is not in that
#     record's frozen lineage) still revokes: it was written blind, perhaps with
#     the desktop metadata unreadable, and revoking is the safe direction;
#   · the deciding record must verify. If it does not, the lineage is NOT
#     declared — never fall through to an older record: that resurrected a grant
#     a newer declaration had dropped (eng review, 2026-10-01).
decide() {
  local state="$1" owner="$2" self="$3"; shift 3
  local id f line v rsid mode scope date gen tx dsess lin sok rat tzo
  local best_gen=-1 best='' tie=0 cnt=0 tombs='' unreadable='' unread_mt='' stale='' foreign='' why has_v3=0 legacy=''
  D_STATE=none; D_SID=''; D_REC=''; D_MODE=''; D_SCOPE=''; D_WHY=''; D_CODE=no_record
  for id in "$@"; do
    valid_sid "$id" || continue
    f="$state/declarations/$id.json"
    [ -f "$f" ] || continue
    line=$(rec_read "$f")
    if [ -z "$line" ]; then
      # Unparseable: neither its day nor its generation can be read from it, and
      # since 2.2 a declaration has no day to lapse on. It is set aside with its
      # mtime, and judged after the loop: a corrupt record from an old CLI id must
      # not leave the lineage unknown forever, since a re-declare rewrites only
      # the CURRENT id's record (codex r7) — so one last written BEFORE the
      # deciding record was recorded is superseded by it; anything else is unknown.
      local mt
      mt=$(stat -c %Y "$f" 2>/dev/null || stat -f %m "$f" 2>/dev/null || echo '')
      case $mt in ''|*[!0-9]*) mt=x ;; esac
      unreadable="$unreadable $id"; unread_mt="$unread_mt $mt"; continue
    fi
    IFS=$'\037' read -r v rsid mode scope date gen tx dsess lin sok rat tzo <<EOF
$line
EOF
    if [ "$mode" != off ]; then
      case $dsess in
        '') [ "$id" = "$self" ] || { foreign="$foreign $id"; continue; } ;;
        *) [ -n "$owner" ] && [ "$dsess" = "$owner" ] || { foreign="$foreign $id"; continue; } ;;
      esac
    fi
    # A candidate stays one even when it cannot verify: the newest record
    # decides, and an invalid newest record is refused, never skipped
    # (rec_is_today; codex r1, r5).
    # 2.2 (codex on #545, verified High): NOTHING IS DROPPED BEFORE IT IS ORDERED.
    # A schema version that is not a positive whole number is not "legacy v1":
    # read as v1, it was skipped as stale and let an older v3 record decide. An
    # absent .v is a genuine v1 (rec_read reads it as 1); anything else is
    # unreadable, which fails closed. The generation is read first, too.
    case $v in ''|0*|*[!0-9]*) unreadable="$unreadable $id"; unread_mt="$unread_mt x"; continue ;; esac
    case $gen in ''|*[!0-9]*) unreadable="$unreadable $id"; unread_mt="$unread_mt x"; continue ;; esac
    # Which schemas this lineage holds, in force or lapsed: a 2.2 (v3) record
    # beside ANY pre-2.2 one is refused below, never ordered (Charles, 2026-11-18).
    if [ "$v" -ge "$DECL_PERSIST_V" ]; then has_v3=1; else legacy="$legacy $id"; fi
    why=$(rec_in_force "$v" "$date" "$rat" "$tzo") || { stale="$stale the record for $id: $why;"; continue; }
    cnt=$((cnt + 1))
    [ "$mode" = off ] && tombs="$tombs $id"
    if [ "$gen" -gt "$best_gen" ]; then best_gen=$gen; best=$id; tie=0
    elif [ "$gen" -eq "$best_gen" ]; then tie=1; fi
  done
  if [ -n "$unreadable" ]; then
    # 2.2: an unreadable record is SUPERSEDED only when every one of them was last
    # written strictly before the deciding readable record was recorded — the
    # human's newer act decides, whatever the unreadable one held. A missing or
    # unplaceable time on either side is unknown, as before (fail closed).
    local bep='' m sup=0
    if [ "$cnt" -gt 0 ] && [ "$tie" = 0 ]; then
      # The deciding record's recorded_epoch is trusted only when it is the same
      # instant as its own recorded_at (to 2 s, at the offset it carries) and not
      # in the future (codex advisory on #545: an inflated epoch alone must not
      # bury a later unreadable revocation).
      bep=$(rec_epoch "$state/declarations/$best.json") && sup=1
    fi
    if [ "$sup" = 1 ]; then
      for m in $unread_mt; do case $m in x) sup=0 ;; *) [ "$m" -lt "$bep" ] || sup=0 ;; esac; done
    fi
    if [ "$sup" = 0 ]; then
      D_STATE=unknown; D_CODE=record_unreadable
      # The recovery must be one that WORKS (codex r8): a re-declare writes a
      # newer record, and a record written after the unreadable one supersedes it.
      D_WHY="the declaration record for${unreadable} cannot be read (in $state/declarations). The human re-declares ('@declare <mode>', or '@declare off') here: a record written after the unreadable one supersedes it ($DOC)"; return 0
    fi
    stale="$stale the unreadable record(s) for${unreadable} predate the deciding record;"
  fi
  # A 2.2 (v3) RECORD BESIDE A PRE-2.2 ONE IS NEVER ORDERED: IT FAILS CLOSED
  # (Charles, 2026-11-18, after three codex rounds found holes in every ordering
  # rule). A pre-2.2 recorder numbered generations from 1 each day, so neither
  # generation nor time orders the two schemas safely. The way out is one
  # re-declare: the 2.2 recorder sets every pre-2.2 record of the lineage aside
  # when the human declares (renamed <id>.json.pre22, never deleted), so a mixed
  # lineage can only come from a pre-2.2 recorder writing AFTER that (a rollback).
  # It is UNKNOWN, not "none" (codex fix-only check 4, verified High): "none" is
  # the ordinary no-own-declaration state, and a chip in it falls through to its
  # conductor's authority — a mixed lineage must never borrow a wider grant.
  if [ "$has_v3" = 1 ] && [ -n "$legacy" ]; then
    D_STATE=unknown; D_CODE=pre22_record
    D_WHY="a pre-2.2 record exists in this lineage (session(s)${legacy}) beside a 2.2 declaration, and the two are never ordered: re-declare once ('@declare <mode>' here); the recorder then sets the pre-2.2 record aside ($DOC)"
    return 0
  fi
  if [ "$cnt" -eq 0 ]; then
    D_STATE=none; D_CODE=no_record
    if [ -n "$stale" ]; then D_CODE=stale_record; D_WHY="no declaration in force:${stale%;}"
    elif [ -n "$foreign" ]; then D_CODE=foreign_record; D_WHY="the declaration record(s) for${foreign} belong to another desktop session (or to another CLI id), not ${owner:-this session}: a lineage never borrows another session's declaration"
    elif [ "$#" -gt 1 ]; then D_WHY="no declaration record in force for any CLI id of this desktop session ($(printf '%s ' "$@" | sed 's/ $//'))"
    else D_WHY="no declaration record for session $1"; fi
    return 0
  fi
  if [ "$tie" = 1 ]; then
    D_STATE=unknown; D_CODE=concurrent_declares
    D_WHY="two declarations share generation $best_gen (concurrent declares): the human re-declares in the current session to order them"; return 0
  fi
  f="$state/declarations/$best.json"
  IFS=$'\037' read -r v rsid mode scope date gen tx dsess lin sok rat tzo <<EOF
$(rec_read "$f")
EOF
  D_SID=$best; D_REC=$f; D_MODE=$mode; D_SCOPE=$scope
  if [ "$mode" = off ]; then D_STATE=revoked; D_CODE=revoked; D_WHY="revoked (@declare off, session $best)"; return 0; fi
  for id in $tombs; do
    [ "$id" = "$best" ] && continue
    case ",${lin:-$best}," in
      *",$id,"*) ;;
      *) D_STATE=revoked; D_CODE=revoked_blind; D_WHY="revoked (@declare off in session $id, which the later declaration in $best never saw)"; return 0 ;;
    esac
  done
  # The recorder asks only WHICH record is in force (DECIDE_STRUCTURAL=1, 1.7,
  # #578): it accepts declared and invalid alike, so verifying the transcript
  # changed nothing it did and cost a full pass over it. check never sets this.
  if [ "${DECIDE_STRUCTURAL:-0}" = 1 ]; then
    D_STATE=invalid; D_CODE=unverified; D_WHY="not verified (structural decision, for the recorder's LOST list)"; return 0
  fi
  if why=$(verify_record "$state" "$best"); then
    D_STATE=declared; D_CODE=declared; D_WHY=''; return 0
  fi
  D_STATE=invalid; D_WHY="the latest declaration (session $best, generation $gen) does not verify: $why"
  case $why in
    *'transcript unreadable'*) D_CODE=transcript_missing; D_WHY="$D_WHY — the human re-declares in the current session" ;;
    *) D_CODE=latest_record_invalid ;;
  esac
  return 0
}

# inherit_ok <record-file> <conductor-local> <child-local> <child-created-ms>
# <child-live> -> 0 iff the conductor record (already DECIDED and verified)
# reaches this child. Structural only, so the recorder can ask it of a record it
# has not yet written (LOST INHERITANCE). Prints the reason either way.
inherit_ok() {
  local rec="$1" plocal="$2" clocal="$3" cms="$4" clive="${5:-}" v dsess sok in_grant in_snap when jout
  jout=$(jq -r --arg c "$clocal" '[(.v // 1 | tostring), (.desktop_session // "" | tostring), (.snapshot_ok // false | tostring),
      ((.children_grant // []) | index($c) != null | tostring), ((.children_snapshot // []) | index($c) != null | tostring)]
    | join("\u001f")' "$rec" 2>/dev/null)
  crlf_undo jout
  IFS=$'\037' read -r v dsess sok in_grant in_snap <<EOF
$jout
EOF
  if [ "$v" = 1 ]; then
    when=$(spawned_after "$rec" "$cms") || { echo "$when"; return 1; }
    echo "$when (legacy v1 record: spawn-time rule only)"; return 0
  fi
  [ -n "$dsess" ] || { echo "the conductor declared with no desktop session record, so its declaration covers its own session only"; return 1; }
  [ "$dsess" = "$plocal" ] || { echo "the conductor's record names desktop session $dsess, not this session's conductor $plocal"; return 1; }
  if [ "$in_grant" = true ]; then
    # #560: a grant reaches a live chip whatever day it started; the record's
    # own day (decide) is what keeps the authority to today. An archived chip,
    # or one whose archive state cannot be read, is never covered.
    case $clive in
      live) echo "named in the conductor's +children grant (live)"; return 0 ;;
      archived) echo "named in the conductor's +children grant, but archived now: an archived chip is never covered"; return 1 ;;
      *) echo "named in the conductor's +children grant, but its archive state cannot be read from the desktop metadata (fail closed, #560)"; return 1 ;;
    esac
  fi
  [ "$sok" = true ] || { echo "the conductor's children could not be snapshotted when it declared, so only its +children grant reaches chips (re-declare to retake the snapshot)"; return 1; }
  if [ "$in_snap" = true ]; then
    echo "this session already existed when the conductor declared, and is not in its +children grant: the human types '@declare <mode> +children' in the conductor to cover every live chip it already started, whatever day ($DOC)"; return 1
  fi
  when=$(spawned_after "$rec" "$cms") || { echo "$when"; return 1; }
  echo "$when"; return 0
}

# own_off_today <cli-id> -> 0 iff THIS session's own transcript shows the human's
# latest @declare turn today as '@declare off' (conductor, from marketplace #105's
# review): a revocation whose tombstone could not be WRITTEN — a full disk, a
# permission error, an interrupted hook — must still revoke, and never fall
# through to the conductor's authority. Only the CURRENT CLI id's transcript is
# read: a fork's transcript copies the earlier turns, so its latest @declare is
# the true latest. The day is this machine's (no record carries an offset here).
# 2.2 (#545): a revocation has no day either — the human's latest declaration
# turn being '@declare off', on ANY day, revokes until they declare again (the
# safe direction: it can only refuse more). '@declare keep' is not a declaration
# turn: it neither declares nor revokes.
#
# own_scan <cli-id> -> ONE pass over that session's current transcript, cached
# per id: OS_LAST = its latest declaration-grammar turn ("<day>\t<text>", or ''),
# OS_KEEP = the day of its latest '@declare keep' turn (or ''). Returns 1 when
# the transcript cannot be found or read.
OS_ID=''; OS_RC=1; OS_LAST=''; OS_KEEP=''; OS_DUP=0
# tx_find <cli-id> -> TF_PATH = that session's ONE transcript under the projects
# dir. Returns 1 when there is none, 2 when there are two or more: find's order
# would pick which copy hides a revocation (codex fix-only check 5, Medium), so
# a duplicate is never trusted, whichever copy a record names.
tx_find() {
  local t root="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects"
  TF_PATH=''
  [ -d "$root" ] && valid_sid "$1" || return 1
  t=$(find "$root" -maxdepth 2 -name "$1.jsonl" -type f 2>/dev/null | head -2)
  [ -n "$t" ] || return 1
  case $t in *$'\n'*) return 2 ;; esac
  TF_PATH=$t
}
own_scan() {
  local id="$1" t offs turns rc
  [ "$id" = "$OS_ID" ] && return "$OS_RC"
  OS_ID=$id; OS_RC=1; OS_LAST=''; OS_KEEP=''; OS_DUP=0
  offs=$(off_secs "$SYS_OFF") || return 1
  tx_find "$id"; rc=$?
  [ "$rc" = 2 ] && OS_DUP=1
  [ "$rc" = 0 ] || return 1
  t=$TF_PATH
  turns=$(human_turns "$t" "$id" "$offs") || return 1
  OS_LAST=$(printf '%s\n' "$turns" | grep -E $'\t'"@declare ((${DECL_MODES})( \\+children)?|off)\$" | tail -1)
  OS_KEEP=$(printf '%s\n' "$turns" | grep -E $'\t''@declare keep$' | tail -1)
  OS_KEEP=${OS_KEEP%%$'\t'*}
  case $OS_KEEP in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;; *) OS_KEEP='' ;; esac
  OS_RC=0; return 0
}
# tx_decl_turns <transcript> <after-epoch> -> the declaration-grammar turns
# (never '@declare keep') the human typed in that transcript after the epoch,
# oldest first, normalized as the recorder normalizes; a turn whose time cannot
# be read is INCLUDED (the stricter reading). Returns 1 when the transcript
# cannot be read. Used by the recorder (2.2, codex on #545) so the store's
# record in force is never trusted past a declaration whose record never landed.
#
# With a third argument (the record's own declaration, normalized) and a fourth
# (own|older), turns are placed against the RECORD, not just its second (#791
# CI: recorded_epoch and turn stamps are whole seconds, so on a fast machine the
# '@declare off' typed just before a re-declaration shares the record's second
# and read as later):
#   - own: the transcript of the id that wrote the record, or of a NEWER id (a
#     fork, which copies the record's turn with its stamp). The record's own
#     turn is the LAST turn with that text stamped within 2 s of the epoch;
#     when it is found, every turn after it in the transcript is later (the
#     transcript is in order), and nothing at or before it is.
#   - older: an id that was the session's CLI id BEFORE the declaring one. It
#     cannot hold the record's turn, so a same-text turn there is an EARLIER
#     declaration and is never taken for it (#791 CI, the #499 fork case: the
#     old id's first declaration shared the record's second). A turn there is
#     later only when its second is after the record's; the same holds in an
#     own transcript whose record turn is not found.
tx_decl_turns() {
  local t="$1" after="$2" want="${3-}" place="${4-older}" out
  [ -n "$t" ] && [ -r "$t" ] || return 1
  case $after in ''|*[!0-9]*) return 1 ;; esac
  out=$(jq -r -s --argjson after "$after" --arg want "$want" --arg place "$place" "$STRIP_JQ$HUMAN_JQ"'
      [ .[] | human_entry | . as $h | ($h.c) as $c
        | select(($c | type) == "string"
                 or ([ $c[]? | select(type == "object" and .type == "tool_result") ] | length) == 0)
        | {e: ((($h.ts // "") | tostring) | try (sub("[.][0-9]+Z$"; "Z") | fromdateiso8601) catch null),
           s: ((if ($c | type) == "string" then $c
                else ([ $c[]? | select(type == "object" and .type == "text") | .text ] | join("\n")) end)
               | strip_reminders | gsub("^\\s+|\\s+$"; "") | gsub("\\s+"; " "))} ] as $all
      | (if $want == "" or $place != "own" then null
         else ([ range(0; $all | length)
                 | select($all[.].s == $want and $all[.].e != null
                          and $all[.].e >= ($after - 2) and $all[.].e <= ($after + 2)) ] | last)
         end) as $own
      | range(0; $all | length) as $i | $all[$i]
      | select(if $want == "" then (.e == null or .e >= $after)
               elif $own != null then $i > $own
               else (.e == null or .e > $after) end)
      | .s' "$t" 2>/dev/null) || return 1
  crlf_undo out
  printf '%s\n' "$out" | grep -E "^@declare ((${DECL_MODES})( \\+children)?|off)\$"
  return 0
}
# mode_matches_latest <cli-id> <mode> <scope> <deciding-sid> -> whether the
# human's latest declaration turn in that session's CURRENT transcript is the
# deciding record's own declaration, mode AND scope:
#   0  it is; or it is '@declare off' (own_off answers that); or the transcript
#      holds no declaration turn (a resumed transcript can start from a summary);
#      or the transcript cannot be read but the deciding record IS this id's own
#      (verify_record just read that transcript and checked its latest turn) —
#      never when the id has TWO transcripts: verify_record read only the copy
#      the record names (codex fix-only check 6, Medium).
#   1  it is ANOTHER declaration — another mode, or the same mode with the other
#      scope (sets MM_LAST): a later declaration whose record never landed.
#   3  the transcript cannot be found or read, and the deciding record belongs
#      to an EARLIER CLI id (after a fork): nothing shows the human did not
#      change it since, so it is unknown (codex fix-only check 4, verified High:
#      this returned "matches", the fail-OPEN direction).
MM_LAST=''
mode_matches_latest() {
  local m want
  MM_LAST=''
  if ! own_scan "$1"; then
    [ "$4" = "$1" ] && [ "$OS_DUP" = 0 ] && return 0
    return 3
  fi
  [ -n "$OS_LAST" ] || return 0
  m=${OS_LAST#*$'\t'}
  [ "$m" = '@declare off' ] && return 0
  want="@declare $2"; [ "$3" = children ] && want="$want +children"
  [ "$m" = "$want" ] && return 0
  MM_LAST=$m
  return 1
}
own_off() {
  own_scan "$1" || return 1
  [ "${OS_LAST#*$'\t'}" = '@declare off' ] && [ -n "$OS_LAST" ]
}

# rec_epoch <record> [legacy-ok] -> its recorded_epoch, trusted only when it is
# the same instant as its own recorded_at (to 2 s, at the offset it carries) and
# not in the future (codex advisory on #545: an inflated epoch must not bury a
# later act). Returns 1 when it cannot be trusted. With legacy-ok, a pre-2.2
# record that carries NO recorded_epoch (a v1 record never did) is placed by its
# recorded_at alone; a v3 record without one is never trusted.
rec_epoch() {
  local e
  e=$(jq -r --argjson pv "$DECL_PERSIST_V" --arg lok "${2:-}" '(.recorded_epoch | if type == "number" and . > 0 then floor else null end) as $e
      | (.recorded_at // "" | tostring) as $a
      | (try (($a[0:19] + "Z" | fromdateiso8601)
              - ((if $a[19:20] == "-" then -1 else 1 end) * (($a[20:22] | tonumber) * 3600 + ($a[22:24] | tonumber) * 60)))
         catch null) as $r
      | (.v // 1) as $v
      | if $e != null and $r != null and ($e - $r) <= 2 and ($r - $e) <= 2 then ($e | tostring)
        elif $lok != "" and .recorded_epoch == null and ($v | type) == "number" and $v < $pv and $r != null then ($r | floor | tostring)
        else "" end' \
      "$1" 2>/dev/null) || return 1
  crlf_undo e
  case $e in ''|*[!0-9]*) return 1 ;; esac
  [ -n "$NOW_S" ] && [ "$e" -le "$NOW_S" ] || return 1
  printf '%s' "$e"
}

# lineage_check <deciding-sid> <record> <mode> <scope> <cli-id>... -> whether any
# transcript of the LINEAGE holds a declaration turn, after the deciding record
# was recorded, that is not that record's own declaration (codex fix-only check
# 6, verified High). The current transcript alone is not enough: '@declare off'
# typed in an earlier CLI id whose tombstone write failed is invisible to a later
# id restarted or rewound from before it, and with a declaration that no longer
# lapses the record would hold again for good. Turns are compared by time
# against the record's recorded_epoch, across every id:
#   0  none (a same-text turn is the record's own declaration, or a re-typing of it)
#   1  one exists: LC_ID, LC_LAST ('@declare off' when any is a revocation)
#   3  the order cannot be set: the record's time cannot be trusted, or a
#      transcript that could hold a later turn cannot be found or read, or an id
#      has two (LC_ID, LC_WHY). Fail closed.
# An id listed AFTER the deciding id (the lineage is newest first) was the
# session's CLI id before the declaring one; when its transcript is gone it is
# skipped, since it ended before the declaration was typed. Any transcript that
# exists is read, whatever its place, unless it was last written before the record.
LC_ID=''; LC_LAST=''; LC_WHY=''
lineage_check() {
  local dsid="$1" rec="$2" mode="$3" scope="$4"; shift 4
  local want ep id t mt turns bad older=0 rc place
  LC_ID=''; LC_LAST=''; LC_WHY=''
  want="@declare $mode"; [ "$scope" = children ] && want="$want +children"
  ep=$(rec_epoch "$rec" legacy-ok) || { LC_ID=$dsid; LC_WHY="the deciding record's recorded_epoch cannot be trusted, so no later turn can be ordered against it"; return 3; }
  for id in "$@"; do
    valid_sid "$id" || continue
    tx_find "$id"; rc=$?
    if [ "$rc" = 2 ]; then LC_ID=$id; LC_WHY="session $id has two transcripts ($id.jsonl), and neither is trusted"; return 3; fi
    if [ "$rc" != 0 ]; then
      if [ "$older" = 1 ]; then continue; fi
      LC_ID=$id; LC_WHY="the transcript of session $id ($id.jsonl), which could hold a declaration typed after the record, cannot be found"; return 3
    fi
    t=$TF_PATH
    place=own; [ "$older" = 1 ] && place=older
    [ "$id" = "$dsid" ] && older=1
    # A transcript last written before the record was recorded holds no later turn.
    mt=$(stat -c %Y "$t" 2>/dev/null || stat -f %m "$t" 2>/dev/null || echo '')
    case $mt in ''|*[!0-9]*) ;; *) [ "$mt" -lt "$ep" ] && continue ;; esac
    turns=$(tx_decl_turns "$t" "$ep" "$want" "$place") || { LC_ID=$id; LC_WHY="the transcript of session $id ($id.jsonl) cannot be read"; return 3; }
    bad=$(printf '%s\n' "$turns" | grep -vxF -e "$want" -e '')
    [ -n "$bad" ] || continue
    LC_ID=$id
    if printf '%s\n' "$bad" | grep -qxF '@declare off'; then LC_LAST='@declare off'; else LC_LAST=$(printf '%s\n' "$bad" | tail -1); fi
    return 1
  done
  return 0
}

# confirm_info <declared-since> <cli-id> -> sets CI_LAST (last_confirmed: the
# later of declared_since and the newest '@declare keep' day in that session's
# current transcript), CI_AGE (whole days from it to today, or ''), CI_DUE (yes
# when CI_AGE >= CONFIRM_DAYS, else no). INFORMATION ONLY — it never grants or
# refuses anything: a keep only quiets the reminder, so a keep typed before the
# declaration (an earlier day) cannot lift last_confirmed past declared_since.
confirm_info() {
  local since="$1" id="$2" k=''
  CI_LAST=$since; CI_AGE=''; CI_DUE=no
  own_scan "$id" && k=$OS_KEEP
  [ -n "$k" ] && [[ "$k" > "$CI_LAST" ]] && CI_LAST=$k
  case $CI_LAST in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;; *) CI_LAST=''; return 0 ;; esac
  [ -n "$TODAY" ] || return 0
  CI_AGE=$(jq -rn --arg t "$TODAY" --arg l "$CI_LAST" \
    '((($t + "T00:00:00Z") | fromdateiso8601) - (($l + "T00:00:00Z") | fromdateiso8601)) / 86400 | floor | tostring' 2>/dev/null) || CI_AGE=''
  crlf_undo CI_AGE
  case $CI_AGE in ''|*[!0-9-]*) CI_AGE=''; return 0 ;; esac
  [ "$CI_AGE" -ge "$CONFIRM_DAYS" ] 2>/dev/null && CI_DUE=yes
  return 0
}

# inheritance_ready_for <record-file> <own-local> -> "yes" or "no <reason>":
# whether chips this declared session starts can inherit (DX review: a green
# RECORDED used to say nothing about that). The record must name THIS desktop
# session — a non-empty desktop_session alone said yes for someone else's (codex r6).
inheritance_ready_for() {
  local v dsess sok jout
  jout=$(jq -r '[(.v // 1 | tostring), (.desktop_session // "" | tostring), (.snapshot_ok // false | tostring)] | join("\u001f")' "$1" 2>/dev/null)
  crlf_undo jout
  IFS=$'\037' read -r v dsess sok <<EOF
$jout
EOF
  [ "$v" = 1 ] && { echo yes; return 0; }
  [ -n "$dsess" ] || { echo "no this session has no desktop session record (a CLI session, or a session opened outside the desktop app): chips cannot find it"; return 0; }
  [ "$dsess" = "${2:-}" ] || { echo "no the declaration names desktop session $dsess, not this one (${2:-none}): its chips point at their own conductor, not here"; return 0; }
  [ "$sok" = true ] || { echo "no its children could not be snapshotted when it declared: re-declare to retake it"; return 0; }
  echo yes
}

# ── the LUDICROUS SWEEP LEDGER (#495, LCX 1.7x) ──────────────────────────────
# A `[ludicrous]` PR merges with NO review: the merge gate accepts a valid
# ludicrous declaration plus green CI in place of a verdict. That is review
# DEBT, and #495 says it is time-boxed and ledgered, never abandoned. So:
#
#   ledger-add  the merge gate calls it when it clears a merge on the ludicrous
#               path. One file per PR, `PR-<n>`, under <state>/ludicrous-ledger
#               (git-common-dir, next to the declarations; nothing copies it).
#               It records the debt and NEVER a verdict.
#   sweep       is any ledgered PR merged and still unreviewed? Exit 0 nothing
#               owed · 1 debt owed (listed) · 3 cannot check.
#   record      `@declare <anything but ludicrous or off>` runs the sweep first
#               and REFUSES while debt is owed (#495's design: refuse, not warn).
#
# WHAT CLEARS A DEBT, AND WHY IT IS NOT IN THE LEDGER. A sweep is cleared only
# by evidence on GitHub: a PASS verdict block posted on the MERGED PR whose
# targetSHA is the PR's final head — the commit that merged. The ledger holds
# no verdict field, so nothing written INTO it can clear anything: a forged
# `swept: true`, a `PR-<n>.swept` file or a verdict line is not read. Deleting
# an entry is what an agent would have to do, and the guard refuses any tool
# call that names the ledger dir — the same text screen, and the same stated
# limit, as the declarations dir. Keeping the clearance on GitHub also means a
# transcript cleaned up after 30 days cannot resurrect a paid debt.
#
# WHOSE BLOCK COUNTS (1.5, LCX 1.8b). Any account can comment on a PR, and the
# sweep used to read every comment's body, so a stranger's well-formed PASS paid
# the debt (liquid-manzana #222's codex review, verified High). Now a block counts
# only when its author passes the merge gate's own rule (LCX 1.8a): an OWNER,
# MEMBER or COLLABORATOR association AND a repository permission of admin,
# maintain or write. A permission lookup that FAILS leaves the entry owed: an
# author we could not check is not one we checked.
#
# THE RESIDUAL, STATED: a block hand-posted by a WRITER still clears a sweep
# exactly as it clears a merge today (the #137 class, #528). The sweep is no
# weaker than the gate.
#
# WHICH ENTRIES ARE OWED. gh decides, per entry, in ONE call: MERGED and no
# clearing verdict → owed. CLOSED (never merged) → not owed: a payload piped
# into the gate, or a merge that failed, must not plant debt (#476). OPEN → not
# owed YET (it is re-read at every sweep). gh unable to answer, a malformed
# entry, or a merged PR with no readable head → OWED: unknown is not paid.
ledger_dir() { printf '%s/ludicrous-ledger\n' "$1"; }

# verdict_clears <comment-lines> <head-sha> <repo-dir> <effort-floor> -> 0 iff the review of
# record is a PASS on <head-sha>; 1 if not; 2 if a verdict author's write
# permission could not be checked (owed: unknown is not paid).
# <comment-lines> is the gate's shape (LCX 1.8a), one line per BODY line:
#   <comment index> TAB <login> TAB <authorAssociation> TAB <the line, @tsv-escaped>
# so a block is parsed within ONE comment (an unclosed block can no longer run on
# into the next comment and close at someone else's `-->`), and its author is
# known.
# THE CANDIDATES ARE THE MERGED HEAD'S OWN BLOCKS, FROM TRUSTED AUTHORS (1.5, LCX
# 1.8b). A block about ANOTHER commit is ignored outright. It used to take part
# in the precedence below, so an OLD REVIEW-VERDICT on an earlier commit, or a
# stale block re-posted after the head's PASS, left a valid sweep owed
# (liquid-acre-marketplace #132's codex review). That is the gate's head-first
# rule (select_verdict). Among the head's blocks, TWO conditions, both required
# (codex review of #498, round 1: judging each block type on its own let a stale
# PASS of one type clear a NEWER BLOCK of the other):
#   1. the LAST of them, of EITHER type, passes — a later BLOCK always outranks
#      an earlier PASS;
#   2. if any of them is a REVIEW-VERDICT, the last one passes — the merge gate's
#      own precedence (a REVIEW-VERDICT on the head decides over a CODEX-VERDICT
#      beside it), so a codex PASS cannot shadow an adversarial BLOCK here either.
# A block passes only on: verdict PASS; a targetSHA that is a WHOLE id equal to
# the merged head; and, for a CODEX-VERDICT, codex:true with
# critical 0 and high 0; for a REVIEW-VERDICT, rigor:full and codex:true. The
# REVIEW-VERDICT bar is the gate's floor for the route a sweep exists for: a
# review skipped on a ludicrous merge is owed at full depth, and a weaker
# (light-rigor, codex:false) run does not pay it.
block_passes() { # block_passes <kind> <block-text> <head-sha>
  # The targetSHA is NOT judged here (1.5): verdict_clears hands this function
  # only blocks whose targetSHA is a whole id equal to the merged head, so the
  # commit is decided in ONE place (a second, redundant check is one a mutation
  # battery cannot pin).
  # A CODEX-VERDICT must also meet the PR's EFFORT FLOOR (<floor>, 4th arg; LCX
  # 1.8b codex review r1, verified High): the merge gate refuses a codex block
  # below the effort its route requires (#521), and a sweep that took one would
  # pay a debt with the review the gate refuses.
  local kind="$1" blk="$2" floor="${4:-xhigh}" v='' cx='' cr='' hi='' rg='' ef='' er l
  # ONE pass over the block, in bash (2.0, #670): each field's FIRST value, as
  # 1.x's `sed | head -1` per field read it, which was ten processes a block.
  # A sweep runs this per entry, and a process costs tens of ms on Windows.
  local re='^[[:space:]]*(verdict|codex|critical|high|rigor|effort):[[:space:]]*([A-Za-z0-9]+)'
  while IFS= read -r l; do
    [[ $l =~ $re ]] || continue
    case ${BASH_REMATCH[1]} in
      verdict)  [ -n "$v" ]  || v=${BASH_REMATCH[2]} ;;
      codex)    [ -n "$cx" ] || cx=${BASH_REMATCH[2]} ;;
      critical) [ -n "$cr" ] || cr=${BASH_REMATCH[2]} ;;
      high)     [ -n "$hi" ] || hi=${BASH_REMATCH[2]} ;;
      rigor)    [ -n "$rg" ] || rg=${BASH_REMATCH[2]} ;;
      effort)   [ -n "$ef" ] || ef=${BASH_REMATCH[2]} ;;
    esac
  done <<EOF
$blk
EOF
  [ "$v" = PASS ] || return 1
  [ "$cx" = true ] || return 1
  if [ "$kind" = CODEX-VERDICT ]; then
    [ "$cr" = 0 ] && [ "$hi" = 0 ] || return 1
    sw_rank "$ef"; er=$RK
    # A LAZY floor (2.0, #670): every floor is high or xhigh, so only an effort
    # of exactly `high` needs the PR's route derived. Below high fails and xhigh
    # or above passes whatever the route is, so xhigh stands in for both, and the
    # comparison below is unchanged. Deriving it for every entry was a files call
    # and a router run per entry, the bulk of a 37-entry sweep's 135 s.
    if [ "$floor" = lazy ]; then
      floor=xhigh
      if [ "$er" -eq 4 ]; then
        [ -n "$SW_FLOOR" ] || SW_FLOOR=$(sweep_effort_floor "$SW_F_REPO" "$SW_F_PR" "$SW_F_FILES")
        floor=$SW_FLOOR
      fi
    fi
    sw_rank "$floor"; [ "$er" -ge "$RK" ] || return 1
  else
    [ "$rg" = full ] || return 1
  fi
  return 0
}
# codex's model_reasoning_effort values, lowest to highest (the merge gate's
# effort_rank), read case-insensitively; absent or unknown ranks 0, below every
# floor. Sets RK, so no subshell (bash 3.2 has no ${x,,}).
RK=0
sw_rank() {
  case $1 in
    [Mm][Ii][Nn][Ii][Mm][Aa][Ll]) RK=1 ;; [Ll][Oo][Ww]) RK=2 ;; [Mm][Ee][Dd][Ii][Uu][Mm]) RK=3 ;;
    [Hh][Ii][Gg][Hh]) RK=4 ;; [Xx][Hh][Ii][Gg][Hh]) RK=5 ;; [Mm][Aa][Xx]) RK=6 ;; *) RK=0 ;;
  esac
}
# sweep_effort_floor <repo-dir> <pr> -> the codex effort the PR's route requires,
# derived from its OWN files exactly as the merge gate derives it (#521): xhigh
# for AUTH/SECURITY, SCHEMA/MIGRATION, a mandatory codex pass (MONEY) or an
# unresolved route; high otherwise. Anything that cannot be derived — no file
# list, no router, a router failure — is the high-risk floor, never the cheap one.
sweep_effort_floor() { # <repo-dir> <pr> [<file of paths the batch already read>]
  local files json route cx unres
  if [ -n "${3:-}" ] && [ -r "$3" ]; then files=$(cat "$3")
  else
  files=$(cd "$1" 2>/dev/null && sw_gh api --paginate "repos/{owner}/{repo}/pulls/$2/files" --jq '.[] | .filename, (.previous_filename // empty) | if test("[\u0000-\u001f\u007f]") then "//control//" else . end' 2>/dev/null) || { echo xhigh; return; }
  fi
  # A path with a control character (2.1, #676) would reach the router as two
  # lines, so its route is unknown: the high-risk floor. (`//` is in no real
  # path: git has no empty path component.)
  case $files in *//control//*) echo xhigh; return ;; esac
  { [ -n "$files" ] && [ -r "$HOOK_DIR/route-from-diff.sh" ]; } || { echo xhigh; return; }
  json=$(printf '%s\n' "$files" | bash "$HOOK_DIR/route-from-diff.sh" --stdin 2>/dev/null) || { echo xhigh; return; }
  route=$(printf '%s' "$json" | jq -er '.route | select(type == "string" and . != "")' 2>/dev/null | tr -d '\r') || { echo xhigh; return; }
  cx=$(printf '%s' "$json" | jq -r '.requires.codex // false' 2>/dev/null | tr -d '\r')
  unres=$(printf '%s' "$json" | jq -r '.unresolved // false' 2>/dev/null | tr -d '\r')
  case $(printf '%s' "$route" | tr 'A-Z' 'a-z') in *auth*|*security*|*schema*|*migration*) echo xhigh; return ;; esac
  if [ "$cx" != false ] || [ "$unres" != false ]; then echo xhigh; return; fi
  echo high
}
# sweep_author_trusted <repo-dir> <login> <association> -> 0 counts, 1 does not,
# 2 the permission lookup failed. The merge gate's author_trusted (LCX 1.8a): any
# association but OWNER/MEMBER/COLLABORATOR, and any login that is not a plain
# GitHub login (a bot's `[bot]` included), is ignored WITHOUT a lookup, so a
# stranger cannot make the sweep depend on a call about them. Answers are cached
# for one sweep in SW_AUTH_OK / SW_AUTH_NO.
SW_AUTH_OK=' '; SW_AUTH_NO=' '
sweep_author_trusted() {
  local perm
  case $3 in OWNER|MEMBER|COLLABORATOR) ;; *) return 1 ;; esac
  case $2 in ''|-|-*|*[!A-Za-z0-9-]*) return 1 ;; esac
  case $SW_AUTH_OK in *" $2 "*) return 0 ;; esac
  case $SW_AUTH_NO in *" $2 "*) return 1 ;; esac
  perm=$(cd "$1" 2>/dev/null && sw_gh api "repos/{owner}/{repo}/collaborators/$2/permission" --jq .permission 2>/dev/null) || return 2
  case $(printf '%s' "$perm" | tr -d '\r\n') in
    admin|maintain|write) SW_AUTH_OK="$SW_AUTH_OK$2 "; return 0 ;;
  esac
  SW_AUTH_NO="$SW_AUTH_NO$2 "; return 1
}
verdict_clears() {
  local lines="$1" head="$2" repo="$3" floor="${4:-xhigh}" records t login assoc sha blk last_blk='' last_kind rv_blk=''
  case $head in *[A-F]*) head=$(printf '%s' "$head" | tr 'A-F' 'a-f') ;; esac
  records=$(sweep_records "$lines"); SW_RECORDS=$records   # the fixed-by path reads them too
  # Keep the HEAD's blocks from trusted authors; a block about another commit is
  # ignored before any lookup. The head is a WHOLE object id matched EXACTLY
  # (1.4, with the merge gate in LCX 1.8a): both verdict producers stamp the full
  # 40/64-hex id, and a 7-character prefix can name a different commit once the
  # repository grows. Hex is case-insensitive and GitHub reports headRefOid in
  # lowercase, so both sides are lowered (codex review of #498, round 2).
  # The last kept block, and the last kept REVIEW-VERDICT, in bash (2.0): 1.x
  # built a list and cut it with sed, tail and grep, per entry.
  while IFS=$'\t' read -r login assoc t sha blk; do
    [ -n "$t" ] || continue
    case ${#sha} in 40|64) ;; *) continue ;; esac
    [ "$sha" = "$head" ] || continue
    sweep_author_trusted "$repo" "$login" "$assoc"
    case $? in
      0) last_blk="$t$SW_US$blk"; [ "$t" = REVIEW-VERDICT ] && rv_blk=$last_blk ;;
      2) return 2 ;;
    esac
  done <<EOF
$records
EOF
  [ -n "$last_blk" ] || return 1
  last_kind=${last_blk%%"$SW_US"*}
  blk=${last_blk#*"$SW_US"}; blk=${blk//"$SW_RS"/$SW_NL}
  block_passes "$last_kind" "$blk" "$head" "$floor" || return 1
  if [ -n "$rv_blk" ]; then
    blk=${rv_blk#*"$SW_US"}; blk=${blk//"$SW_RS"/$SW_NL}
    block_passes REVIEW-VERDICT "$blk" "$head" "$floor" || return 1
  fi
  return 0
}
SW_US=$'\037'; SW_RS=$'\036'; SW_NL=$'\n'
# sweep_records <comment-lines> -> every complete block, per comment, in comment
# order, one record each:
#   <login> TAB <association> TAB <kind> TAB <targetSHA, lowercased> TAB <text, \036 for newlines>
sweep_records() {
  printf '%s\n' "$1" | awk -F'\t' '
    # Undo @tsv: split on escaped backslashes, then only \n \t \r escapes remain.
    function unesc(s,   n, P, i, o) {
      n = split(s, P, /\\\\/); o = ""
      for (i = 1; i <= n; i++) {
        gsub(/\\n/, "\n", P[i]); gsub(/\\t/, "\t", P[i]); gsub(/\\r/, "\r", P[i])
        o = o (i > 1 ? "\\" : "") P[i]
      }
      return o
    }
    { sub(/\r$/, "") }
    NF < 4 { next }
    $1 != cur { cur = $1; inb = 0 }
    {
      line = unesc($4)
      if (line ~ /<!-- CODEX-VERDICT([[:space:]]|$)/) { inb = 1; kind = "CODEX-VERDICT"; buf = ""; sha = "" }
      else if (line ~ /<!-- REVIEW-VERDICT([[:space:]]|$)/) { inb = 1; kind = "REVIEW-VERDICT"; buf = ""; sha = "" }
      if (!inb) next
      l2 = line; gsub(/[\t\036]/, " ", l2); buf = buf l2 "\036"
      if (sha == "" && line ~ /^[[:space:]]*targetSHA:[[:space:]]*[0-9a-fA-F]/) {
        v = line; sub(/^[[:space:]]*targetSHA:[[:space:]]*/, "", v); match(v, /^[0-9a-fA-F]+/); sha = tolower(substr(v, 1, RLENGTH)) }
      if (line ~ /-->/) { inb = 0; printf "%s\t%s\t%s\t%s\t%s\n", $2, $3, kind, (sha == "" ? "-" : sha), buf }
    }'
}

# ── A DEFECTIVE MERGED HEAD CAN CLEAR (2.0, #670 group C) ───────────────────
# A head that merged with a real defect re-BLOCKs on every re-sweep, and the fix
# PR that landed later never touched its entry, so the debt could never clear.
# The FIXED-BY RULE: an entry for PR #A (merged head H) also clears with a
# trusted CODEX-VERDICT PASS posted ON #A that carries
#   targetSHA: M            a commit on #A's base branch, descended from #A's merge
#   sweep-of: H             the whole merged head, exactly
#   fixed-by: #B <sha>      B merged, <sha> is its merge commit, A's merge <= sha <= M
#   scope: merge-parent #A <AM>  the review covered the WHOLE range <AM>^1..M,
#                           and <AM> is #A's merge commit (codex r1 on #672:
#                           a path-scoped review lost content moved after #A)
# with the same bar as any sweep PASS: codex:true, 0 Critical / 0 High and the
# route's effort floor (derived from #A's files). Among the trusted blocks that
# name `sweep-of: H`, the LAST decides, as on the head. A PASS on the fix PR
# alone pays nothing: only #A's comments are read, and it reviewed #B's diff.
# WHY #A's MERGE COMMIT AND NOT H. A `[ludicrous]` PR merges as a bare squash, so
# its head H is never an ancestor of the base branch: the squash commit GitHub
# reports as #A's mergeCommit is what landed. Ancestry is anchored there (for a
# true merge commit, H is its parent, so this is the stricter reading anyway).
# Ancestry is ALWAYS GitHub's compare API: a local graph can be rewritten by
# replace refs, grafts or a shallow clone (codex r2 and r3 on #672). "M is on the base branch"
# is ALWAYS GitHub's answer: a local origin/<base> ref is one any process can
# move. Memoised per sweep, so a backlog swept at one M asks GitHub about M once.
# The scope line is the executor's claim, exactly as targetSHA is: it is
# trusted for the reason the block is, its author's write access. Its lower
# bound is checked against GitHub's answer for #A's merge commit.
SW_ANC=' '; SW_BASE_OK=' '; SW_FIXPR=' '
sw_ancestor() { # sw_ancestor <x> <y> -> 0 x is y or an ancestor of it · 1 not · 2 unknown (GitHub only)
  # GITHUB'S ANSWER, ALWAYS (codex r2 + r3 on #672, verified Highs): a local
  # graph can be rewritten by replace refs, grafts or a shallow clone, and each
  # guard against one of them was itself a new gap. The compare API is the
  # authority; memoised per sweep, so a backlog swept at one M asks once per pair.
  local x="$1" y="$2" s
  [ "$x" = "$y" ] && return 0
  case $SW_ANC in *" $x>$y=0 "*) return 0 ;; *" $x>$y=1 "*) return 1 ;; esac
  s=$(cd "$SW_F_REPO" 2>/dev/null && sw_gh api "repos/{owner}/{repo}/compare/$x...$y" --jq .status 2>/dev/null) || return 2
  case $(printf '%s' "$s" | tr -d '\r\n') in
    ahead|identical) SW_ANC="$SW_ANC$x>$y=0 "; return 0 ;;
    behind|diverged) SW_ANC="$SW_ANC$x>$y=1 "; return 1 ;;
  esac
  return 2
}
sw_on_base() { # sw_on_base <base-branch> <sha> -> 0 the sha is on it · 1 not · 2 unknown (GitHub only)
  local s
  case $1 in ''|-*|*[!A-Za-z0-9._/-]*) return 2 ;; esac
  case $SW_BASE_OK in *" $1@$2 "*) return 0 ;; esac
  s=$(cd "$SW_F_REPO" 2>/dev/null && sw_gh api "repos/{owner}/{repo}/compare/$1...$2" --jq .status 2>/dev/null) || return 2
  case $(printf '%s' "$s" | tr -d '\r\n') in
    behind|identical) SW_BASE_OK="$SW_BASE_OK$1@$2 "; return 0 ;;
    ahead|diverged) return 1 ;;
  esac
  return 2
}
SW_FM=''
sw_fix_merge() { # sw_fix_merge <pr> -> SW_FM = PR #<pr>'s merge commit, lowercased; 0 it MERGED · 1 not merged · 2 unknown
  local s st
  SW_FM=''
  case $SW_FIXPR in *" $1="*) s=${SW_FIXPR#*" $1="}; s=${s%% *}; [ "$s" = - ] && return 1; SW_FM=$s; return 0 ;; esac
  s=$(cd "$SW_F_REPO" 2>/dev/null && sw_gh pr view "$1" --json state,mergeCommit -q '.state + " " + (.mergeCommit.oid // "")' 2>/dev/null) || return 2
  crlf_undo s; s=${s%"$SW_NL"}
  st=${s%% *}; s=${s#* }
  case $st in
    MERGED) case $s in *[A-F]*) s=$(printf '%s' "$s" | tr 'A-F' 'a-f') ;; esac
            case ${#s} in 40|64) ;; *) return 2 ;; esac
            case $s in *[!0-9a-f]*) return 2 ;; esac
            SW_FIXPR="$SW_FIXPR$1=$s "; SW_FM=$s; return 0 ;;
    OPEN|CLOSED) SW_FIXPR="$SW_FIXPR$1=- "; return 1 ;;
  esac
  return 2
}
# sw_merge_shape <pr> <merge> -> 0 <merge>^1 is #<pr>'s base · 1 it is not · 2 unknown
# The review range <AM>^1..M covers ALL of #A only when AM's first parent is the
# base #A merged onto (codex r4 on #672, verified High). That holds for a true
# merge commit (2 parents, the first is the base), a squash (1 parent: the base)
# and a one-commit rebase (the same thing). A MULTI-commit rebase merge reports
# its LAST rebased commit as the merge commit, whose parent is #A's own previous
# commit, so the range would miss the rest of #A. GitHub names no merge method,
# so the squash/rebase line is drawn from what a rebase cannot change: it keeps
# every commit's author and author date, so a rebase's parent carries the author
# and date of one of #A's commits, and a squash's parent (the base tip) carries
# neither. A match is a rebase and stays owed; so does any answer GitHub cannot
# give in full (over 100 commits, an error, a merge commit that is not AM).
sw_merge_shape() {
  local s
  s=$(cd "$SW_F_REPO" 2>/dev/null && sw_gh api graphql -F owner='{owner}' -F name='{repo}' \
    -f query="query(\$owner: String!, \$name: String!) { repository(owner: \$owner, name: \$name) { pullRequest(number: $1) { mergeCommit { oid parents(first: 3) { totalCount nodes { authoredDate author { email } } } } commits(first: 100) { totalCount nodes { commit { authoredDate author { email } } } } } } }" 2>/dev/null) || return 2
  s=$(printf '%s' "$s" | jq -r --arg m "$2" 'if (.errors // null) != null then "unknown" else
      (.data.repository.pullRequest // {}) as $p | ($p.mergeCommit // {}) as $c
      | if (($c.oid // "") | ascii_downcase) != $m then "unknown"
        elif $c.parents.totalCount == 2 then "base"
        elif $c.parents.totalCount != 1 then "other"
        elif $p.commits.totalCount == 1 then "base"
        elif ($p.commits.totalCount // 1e9) > ($p.commits.nodes | length) or ($c.parents.nodes | length) != 1 then "unknown"
        else ($c.parents.nodes[0] | [.authoredDate, ((.author.email // "") | ascii_downcase)]) as $k
          | if any($p.commits.nodes[]; [.commit.authoredDate, ((.commit.author.email // "") | ascii_downcase)] == $k)
            then "other" else "base" end
        end end' 2>/dev/null) || return 2
  crlf_undo s; s=${s%"$SW_NL"}
  case $s in base) return 0 ;; other) return 1 ;; esac
  return 2
}
# fixed_by_clears <records> <head> <pr> <base-branch> -> 0 the fixed-by rule
# clears it (SW_FIX_WHY says how) · 1 it does not · 2 an author's permission
# could not be checked · 3 an ancestry or base-branch answer was unknown.
SW_FIX_WHY=''
fixed_by_clears() {
  local records="$1" head="$2" pr="$3" base="$4" amerge="$5" login assoc t sha blk last='' txt so fbn='' fbs='' m sc='' mrg l out
  local re_so='^[[:space:]]*sweep-of:[[:space:]]*([0-9a-fA-F]+)[[:space:]]*$'
  local re_fb='^[[:space:]]*fixed-by:[[:space:]]*#([0-9]+)[[:space:]]+([0-9a-fA-F]+)[[:space:]]*$'
  local re_sc='^[[:space:]]*scope:[[:space:]]*merge-parent[[:space:]]+#([0-9]+)[[:space:]]+([0-9a-fA-F]+)[[:space:]]*$' scm=''
  case $records in *sweep-of:*) ;; *) return 1 ;; esac   # the common case: no process at all
  while IFS=$'\t' read -r login assoc t sha blk; do
    [ "$t" = CODEX-VERDICT ] || continue
    so=''
    while IFS= read -r l; do [[ $l =~ $re_so ]] && { so=${BASH_REMATCH[1]}; break; }; done <<EOF
${blk//"$SW_RS"/$SW_NL}
EOF
    case $so in *[A-F]*) so=$(printf '%s' "$so" | tr 'A-F' 'a-f') ;; esac
    [ "$so" = "$head" ] || continue
    sweep_author_trusted "$SW_F_REPO" "$login" "$assoc"
    case $? in 0) last="$sha$SW_US$blk" ;; 2) return 2 ;; esac
  done <<EOF
$records
EOF
  [ -n "$last" ] || return 1
  m=${last%%"$SW_US"*}
  case ${#m} in 40|64) ;; *) return 1 ;; esac
  txt=${last#*"$SW_US"}; txt=${txt//"$SW_RS"/$SW_NL}
  block_passes CODEX-VERDICT "$txt" "$m" lazy || return 1
  while IFS= read -r l; do
    if [ -z "$fbn" ] && [[ $l =~ $re_fb ]]; then fbn=${BASH_REMATCH[1]}; fbs=${BASH_REMATCH[2]}; fi
    if [ -z "$sc" ] && [[ $l =~ $re_sc ]]; then sc=${BASH_REMATCH[1]}; scm=${BASH_REMATCH[2]}; fi
  done <<EOF
$txt
EOF
  [ -n "$fbn" ] || return 1
  case $fbs in *[A-F]*) fbs=$(printf '%s' "$fbs" | tr 'A-F' 'a-f') ;; esac
  case ${#fbs} in 40|64) ;; *) return 1 ;; esac
  [ "$sc" = "$pr" ] || return 1
  # The base branch and #A's merge commit, when the batch did not already say them.
  if [ -z "$base" ] || [ -z "$amerge" ]; then
    out=$(cd "$SW_F_REPO" 2>/dev/null && sw_gh pr view "$pr" --json baseRefName,mergeCommit -q '.baseRefName + " " + (.mergeCommit.oid // "")' 2>/dev/null) || out=''
    crlf_undo out
    base=${out%% *}; amerge=${out#* }; [ "$amerge" = "$out" ] && amerge=''
    case $amerge in *[A-F]*) amerge=$(printf '%s' "$amerge" | tr 'A-F' 'a-f') ;; esac
  fi
  case ${#amerge} in 40|64) ;; *) return 3 ;; esac
  case $amerge in *[!0-9a-f]*) return 3 ;; esac
  # The review's lower bound IS #A's merge parent (codex r1 on #672): the block
  # says which range it covered, and only the range from #A's merge pays #A.
  case $scm in *[A-F]*) scm=$(printf '%s' "$scm" | tr 'A-F' 'a-f') ;; esac
  [ "$scm" = "$amerge" ] || return 1
  sw_merge_shape "$pr" "$amerge"; case $? in 0) ;; 1) return 1 ;; *) return 3 ;; esac
  sw_ancestor "$amerge" "$m";  case $? in 0) ;; 1) return 1 ;; *) return 3 ;; esac
  sw_on_base "$base" "$m";     case $? in 0) ;; 1) return 1 ;; *) return 3 ;; esac
  sw_fix_merge "$fbn";         case $? in 0) ;; 1) return 1 ;; *) return 3 ;; esac
  [ "$SW_FM" = "$fbs" ] || return 1
  # A fix is a LATER PR (codex r2 advisory): #A cannot be its own fix.
  { [ "$fbn" != "$pr" ] && [ "$fbs" != "$amerge" ]; } || return 1
  sw_ancestor "$fbs" "$m";     case $? in 0) ;; 1) return 1 ;; *) return 3 ;; esac
  sw_ancestor "$amerge" "$fbs"; case $? in 0) ;; 1) return 1 ;; *) return 3 ;; esac
  SW_FIX_WHY="swept at ${m:0:12} on $base: sweep-of its merged head ${head:0:12}, fixed by #$fbn"
  return 0
}

# ── THE SWEEP INSIDE THE RECORDER'S BUDGET (2.0, #670) ───────────────────────
# `record` runs the sweep synchronously, under the harness's 120 s hook timeout.
# 1.x asked gh about every entry one at a time (a `pr view`, a files call, a
# router run), and a 37-entry ledger took 129-135 s on a field machine: every
# `@declare` died as a harness timeout, silently. Now:
#   · ONE GraphQL query per 25 entries reads each PR's state, merged head, base
#     branch, comments and files (sw_batch). A PR it cannot answer completely
#     (over 100 comments or files, a rename, gh failing) falls back to 1.x's
#     per-entry call, so the batch can only make the sweep faster, never laxer;
#   · the effort floor is derived only when a block's effort is exactly `high`
#     (block_passes, "lazy");
#   · a hard BUDGET (SW_BUDGET seconds; record passes DECL_SWEEP_BUDGET, default
#     60) bounds the whole sweep, and each gh call gets only the time left.
#     Running out is its own answer (exit 4, a `timeout` line) and record turns
#     it into a NOT RECORDED that says so: fail closed, never a clear. Without
#     GNU timeout (stock macOS) a single gh call that HANGS is not cut off, so
#     the harness may still kill the hook: the declaration is not recorded, the
#     next prompt says so (#578), and nothing is cleared.
# Nothing is cached across sweeps: every clearance is re-read from GitHub.
SW_DEADLINE=0; SW_TIMEOUT_BIN=''; SW_FLOOR=''; SW_F_REPO=.; SW_F_PR=''; SW_F_FILES=''; SW_RECORDS=''
# sw_now -> SW_NOW, epoch seconds: no process on bash 5 (EPOCHSECONDS), one on
# stock macOS bash 3.2, which has neither it nor printf's %(…)T.
SW_NOW=0
sw_now() { SW_NOW=${EPOCHSECONDS:-$(date +%s 2>/dev/null)}; case $SW_NOW in ''|*[!0-9]*) SW_NOW=0 ;; esac; }
sw_gh() {
  local left
  if [ "$SW_DEADLINE" -gt 0 ]; then
    sw_now; left=$((SW_DEADLINE - SW_NOW))
    [ "$left" -gt 0 ] || return 124
    if [ "$SW_TIMEOUT_BIN" = yes ]; then timeout "$left" gh "$@"; return; fi
  fi
  gh "$@"
}
sw_over() { [ "$SW_DEADLINE" -gt 0 ] || return 1; sw_now; [ "$SW_NOW" -ge "$SW_DEADLINE" ]; }
# sw_batch <repo> <dir> <pr>... -> <dir>/pr-<n>.meta ("state TAB head TAB base
# TAB merge"), .comments (the gate's comment-line shape) and .files (one path per
# line), each only when GitHub answered it completely; .refused when a changed
# path carries a control character (2.1, #676).
#
# NO FIELD CAN FORGE A RECORD (2.1, #676; LAWAP #58 codex, verified High). The
# batch reaches awk as lines, so a raw newline inside a field used to start a
# record of its own: a changed path `x<LF>94<TAB>meta<TAB>CLOSED` wrote PR 94's
# state as CLOSED and its ledger debt cleared. Now:
#   · every free-text field is @tsv-escaped (a newline, tab, CR or backslash
#     becomes a two-character escape), so one jq record is exactly one line;
#   · a changed PATH is never escaped, it is REFUSED: a path with any control
#     character writes only <n>.refused, and that entry is owed (fail closed for
#     the entry; the sweep itself goes on). The route of a path the router would
#     read as two lines cannot be derived, and unknown is not paid;
#   · each record is BOUND to the entry that asked for it: jq keeps a reply only
#     when its `number` is the alias's own, and awk takes a line only for a PR
#     this batch asked about, with at most one meta per PR. Anything else is a
#     corrupt reply, and every PR in the batch takes the per-entry call. (The
#     refusal and the escaping close #676; the binding is the second wall, and
#     the mutation battery pins each wall with the first one down.)
sw_batch() {
  local repo="$1" dir="$2" q i out want; shift 2
  while [ $# -gt 0 ]; do
    q=''; i=0; want=' '
    while [ $# -gt 0 ] && [ "$i" -lt 25 ]; do q="$q p$1: pullRequest(number: $1) { ...F }"; want="$want$1 "; shift; i=$((i + 1)); done
    out=$(cd "$repo" 2>/dev/null && sw_gh api graphql -F owner='{owner}' -F name='{repo}' \
      -f query="query(\$owner: String!, \$name: String!) { repository(owner: \$owner, name: \$name) { $q } } fragment F on PullRequest { number state headRefOid baseRefName mergeCommit { oid } comments(last: 100) { totalCount nodes { author { login } authorAssociation body } } files(first: 100) { totalCount nodes { path changeType } } }" 2>/dev/null) || continue
    # An answer only when gh exited 0 AND GitHub reported no error (codex r4 on
    # #672, verified High): a partial reply can null out a comment node, and a
    # trusted BLOCK read as nothing would leave an earlier PASS the last block.
    # Anything less and every PR in this batch takes the per-entry call.
    printf '%s' "$out" | jq -r 'select((.errors // null) == null) | .data.repository // {} | to_entries[]
        | select(.value != null and (.key | test("^p[0-9]+$"))) | (.key[1:]) as $n | .value as $p
        | select(($p.number | type) == "number" and ($p.number | tostring) == $n)
        | ("\($n)\tmeta\t" + ([$p.state // "", $p.headRefOid // "", $p.baseRefName // "", $p.mergeCommit.oid // ""] | map(tostring) | @tsv)),
          (if ($p.comments.nodes | type) == "array" and ($p.comments.totalCount // 1e9) <= ($p.comments.nodes | length)
              and ($p.comments.nodes | all(type == "object" and (.body | type) == "string"))
           then "\($n)\tcomments\t", ($p.comments.nodes | to_entries[] | .key as $i | .value
                 | (.author.login // "" | tostring) as $a | (.authorAssociation // "" | tostring) as $s
                 | (.body // "") | split("\n")[] | "\($n)\tcomments\t" + ([$i, $a, $s, .] | @tsv))
           else empty end),
          (if ($p.files.nodes | type) == "array"
              and ([$p.files.nodes[] | objects | .path | strings | select(test("[\u0000-\u001f\u007f]"))] | length) > 0
           then "\($n)\trefused\t"
           elif ($p.files.nodes | type) == "array" and ($p.files.totalCount // 1e9) <= ($p.files.nodes | length)
              and ($p.files.nodes | all(type == "object" and (.path | type) == "string"))
              and ([$p.files.nodes[] | select(.changeType == "RENAMED")] | length) == 0
           then "\($n)\tfiles\t", ($p.files.nodes[] | "\($n)\tfiles\t\(.path)") else empty end)' 2>/dev/null \
      | awk -F'\t' -v d="$dir" -v want="$want" '{ sub(/\r$/, "") }
          $1 !~ /^[0-9]+$/ || index(want, " " $1 " ") == 0 { exit 3 }
          $2 == "meta" && ($1 in met) { exit 3 }
          $2 == "meta" { met[$1] = 1 }
          { f = d "/pr-" $1 "." $2; r = substr($0, length($1) + length($2) + 3) }
          f != cur { if (cur != "") close(cur); cur = f }
          !(f in seen) { seen[f] = 1; printf "" > f; if ($2 != "meta") next }
          { print r > f }'
    # A parse or write failure, or a record bound to no entry this batch asked
    # about, is no partial answer either (codex r3 advisory; #676): drop every
    # file, and the per-entry call answers each PR instead.
    [ "${PIPESTATUS[1]}${PIPESTATUS[2]}" = 00 ] || rm -f "$dir"/pr-* 2>/dev/null
  done
}

# sweep_report <state-dir> <repo-dir> -> one line per ledger entry,
# "<owed|clear|pending>\t<pr>\t<why>"; returns 1 when an entry is owed, and 4
# (after a "timeout\t<checked>\t<total>" line) when SW_BUDGET ran out first.
sweep_report() {
  local state="$1" repo="$2" f nums=() now tmp rc
  SW_DEADLINE=0; SW_TIMEOUT_BIN=''; SW_F_REPO=$repo
  case ${SW_BUDGET:-0} in ''|*[!0-9]*|0) ;;
    *) sw_now; SW_DEADLINE=$((SW_NOW + SW_BUDGET))
       timeout 5 true >/dev/null 2>&1 && SW_TIMEOUT_BIN=yes ;;
  esac
  for f in "$(ledger_dir "$state")"/PR-*; do
    [ -e "$f" ] || continue
    f=${f##*/PR-}; case $f in ''|*[!0-9]*) continue ;; esac
    nums+=("$f")
  done
  [ "${#nums[@]}" -gt 0 ] || return 0
  tmp=$(mktemp -d 2>/dev/null) || tmp=''
  [ -n "$tmp" ] && sw_batch "$repo" "$tmp" "${nums[@]}"
  sweep_entries "$state" "$repo" "$tmp" "${#nums[@]}"; rc=$?
  [ -n "$tmp" ] && rm -rf "$tmp"
  return $rc
}
sweep_entries() {
  local state="$1" repo="$2" tmp="$3" total="$4" f n rec_pr out st head base amerge comments rc=0 checked=0 vc
  for f in "$(ledger_dir "$state")"/*; do
    [ -e "$f" ] || continue
    n=${f##*/}
    case $n in
      PR-*) n=${n#PR-} ;;
      *) continue ;;   # not an entry the writer makes (a forged `.swept` file lands here: ignored)
    esac
    case $n in ''|*[!0-9]*) continue ;; esac
    # The budget (2.0, #670): an entry not reached in time is not checked, and
    # unchecked is not paid. The caller hears it as a timeout, never as clear.
    if sw_over; then printf 'timeout\t%s\t%s\n' "$checked" "$total"; return 4; fi
    checked=$((checked + 1))
    rec_pr=$(jq -r '.pr // empty | tostring' "$f" 2>/dev/null); crlf_undo rec_pr
    if [ "$rec_pr" != "$n" ]; then
      printf 'owed\t%s\tthe ledger entry is unreadable or names another PR (%s) — unknown is not paid\n' "$n" "${rec_pr:-none}"; rc=1; continue
    fi
    SW_FLOOR=''; SW_F_PR=$n; SW_F_FILES=''; base=''; amerge=''; st=''; head=''; comments=''; out=''
    # The batch's answer when it is complete (sw_batch); 1.x's one call otherwise.
    if [ -n "$tmp" ] && [ -f "$tmp/pr-$n.meta" ] && [ -f "$tmp/pr-$n.comments" ]; then
      IFS=$'\t' read -r st head base amerge < "$tmp/pr-$n.meta"
      IFS= read -r -d '' comments < "$tmp/pr-$n.comments" || :
      [ -f "$tmp/pr-$n.files" ] && SW_F_FILES="$tmp/pr-$n.files"
      case $st in MERGED|CLOSED|OPEN) ;; *) st='' ;; esac
    fi
    if [ -z "$st" ]; then
    out=$(cd "$repo" 2>/dev/null && sw_gh pr view "$n" --json state,headRefOid,comments 2>/dev/null) || out=''
    st=$(printf '%s' "$out" | jq -r '.state // empty' 2>/dev/null); crlf_undo st
    fi
    case $st in
      CLOSED) printf 'clear\t%s\tclosed without merging — no review debt\n' "$n"; continue ;;
      OPEN)   printf 'pending\t%s\tnot merged yet — owed once it merges\n' "$n"; continue ;;
      MERGED) ;;
      *) printf 'owed\t%s\tgh could not say whether it merged — unknown is not paid\n' "$n"; rc=1; continue ;;
    esac
    # A changed path with a control character (2.1, #676): the batch refused it,
    # and the entry stays owed whatever its comments say. The sweep goes on.
    if [ -n "$tmp" ] && [ -f "$tmp/pr-$n.refused" ]; then
      printf 'owed\t%s\ta changed path carries a control character (newline, tab, CR), so its route cannot be derived — unknown is not paid\n' "$n"; rc=1; continue
    fi
    if [ -n "$out" ]; then
    head=$(printf '%s' "$out" | jq -r '.headRefOid // empty' 2>/dev/null); crlf_undo head
    fi
    case $head in ''|*[!0-9a-fA-F]*) printf 'owed\t%s\tmerged, and its final head could not be read\n' "$n"; rc=1; continue ;; esac
    # The comments WITH their authors, one line per body line (the gate's shape).
    # A jq that fails here is unknown, and unknown is owed.
    if [ -n "$out" ] && ! comments=$(printf '%s' "$out" | jq -r '.comments // [] | to_entries[] | .key as $i | .value | (.author.login // "") as $a | (.authorAssociation // "") as $s | (.body // "") | split("\n")[] | [$i, $a, $s, .] | @tsv' 2>/dev/null); then
      printf 'owed\t%s\tits comments could not be read — unknown is not paid\n' "$n"; rc=1; continue
    fi
    out=''
    # The codex effort this PR's route requires, from its own files (#521),
    # derived only if a block needs it (block_passes, "lazy").
    verdict_clears "$comments" "$head" "$repo" lazy; vc=$?
    if [ "$vc" -eq 1 ]; then
      # The fixed-by rule (#670 group C).
      case $head in *[A-F]*) head=$(printf '%s' "$head" | tr 'A-F' 'a-f') ;; esac
      case $amerge in *[A-F]*) amerge=$(printf '%s' "$amerge" | tr 'A-F' 'a-f') ;; esac
      fixed_by_clears "$SW_RECORDS" "$head" "$n" "$base" "$amerge"
      case $? in 0) vc=10 ;; 2) vc=2 ;; 3) vc=3 ;; esac
    fi
    case $vc in
      0) printf 'clear\t%s\tswept: a PASS verdict from an account with write access is posted on its merged head %s\n' "$n" "${head:0:12}" ;;
      10) printf 'clear\t%s\t%s\n' "$n" "$SW_FIX_WHY" ;;
      2) printf 'owed\t%s\tthe write permission of a verdict author could not be checked — unknown is not paid\n' "$n"; rc=1 ;;
      3) printf 'owed\t%s\ta fixed-by verdict names commits whose ancestry, base branch or merge shape GitHub could not confirm — unknown is not paid\n' "$n"; rc=1 ;;
      *) printf 'owed\t%s\tmerged with its review skipped; no PASS verdict on its merged head %s from an account with write access yet\n' "$n" "${head:0:12}"; rc=1 ;;
    esac
  done
  if sw_over; then printf 'timeout\t%s\t%s\n' "$checked" "$total"; return 4; fi
  return $rc
}

# ── argument parsing (1.4) ───────────────────────────────────────────────────
# ONE parser for every subcommand: an unknown option or an option with no value
# is a usage error (exit 64), never silently ignored. A misspelled `--sesion`
# used to fall through to defaults, and a lone `--session` looped forever on a
# `shift 2` that could not shift (eng review, 2026-10-01).
usage() {
  cat >&2 <<'USAGE'
usage: declaration.sh <command> [options]
  check  [--session <id>] [--dir <d>]   is this session declared now? (rc 0 yes · 1 no · 3 unknown · 64 usage)
                                        with no --session, uses $CLAUDE_CODE_SESSION_ID (ADVISORY: the gates
                                        always pass the harness's own session id)
  status [--session <id>] [--dir <d>]   no flag: every record, verified · --session: full detail (always exit 0)
  record                                UserPromptSubmit hook (stdin = hook payload)
  guard                                 PreToolUse hook (stdin = hook payload)
  ledger-add --pr <n> [--dir <d>] [--session <id>] [--authority <id>] [--head <sha>] [--owed <text>]
  sweep  [--dir <d>]
  sweep-summary [--dir <d>]             sweep=clear|owed|unknown + sweep_owed=<n>, short budget, always exit 0
                                        (the 7-day reminder and status show it)
examples:
  bash .claude/hooks/declaration.sh check
  bash .claude/hooks/declaration.sh status --session "$CLAUDE_CODE_SESSION_ID"
the human declares by typing, as the whole prompt (never a session's first):
  @declare solo-dev            @declare solo-dev +children            @declare off
USAGE
}
# parse_args <allowed-flags-space-separated> -- "$@" : sets OPT_<name> and
# OPT_SET_<name>=1 per flag given. Returns 64 on a usage error.
parse_args() {
  local allowed="$1"; shift; [ "${1:-}" = -- ] && shift
  local flag name
  while [ $# -gt 0 ]; do
    case $1 in
      -h|--help) usage; return 64 ;;
      --*) flag=${1#--}
        case " $allowed " in *" $flag "*) ;; *) echo "declaration.sh: unknown option '$1'" >&2; usage; return 64 ;; esac
        [ $# -ge 2 ] || { echo "declaration.sh: option '$1' needs a value" >&2; usage; return 64; }
        name=$(printf '%s' "$flag" | tr -c 'A-Za-z0-9\n' '_')
        printf -v "OPT_$name" '%s' "$2"; printf -v "OPT_SET_$name" '%s' 1
        shift 2 ;;
      *) echo "declaration.sh: unexpected argument '$1'" >&2; usage; return 64 ;;
    esac
  done
  return 0
}

# ── ledger-add (called by the merge gate) ────────────────────────────────────
# Adds debt and nothing else. Anyone may call it — adding debt is the safe
# direction, and it is how a PR merged before this ledger existed is backfilled —
# but nothing here removes an entry, or records a verdict.
cmd_ledger_add() {
  local OPT_pr='' OPT_dir='.' OPT_session='' OPT_authority='' OPT_head='' OPT_owed='' state led f tmp
  parse_args 'pr dir session authority head owed' -- "$@" || return 64
  local pr="$OPT_pr" dir="$OPT_dir" sid="$OPT_session" auth="$OPT_authority" head="$OPT_head" owed="$OPT_owed"
  case $pr in ''|*[!0-9]*) echo "ledger-add: --pr <number> is required" >&2; return 64 ;; esac
  [ "$LIB_OK" = 1 ] && have_jq || { echo "ledger-add: lib-hook-input.sh or jq unavailable" >&2; return 3; }
  state=$(decl_state_dir "$dir") || { echo "ledger-add: cannot resolve the repo state dir from $dir" >&2; return 3; }
  led=$(ledger_dir "$state"); f="$led/PR-$pr"
  mkdir -p "$led" 2>/dev/null || { echo "ledger-add: cannot create $led" >&2; return 1; }
  tmp="$f.tmp.$$"
  if jq -n --argjson pr "$pr" --arg date "$TODAY" --arg sid "$sid" --arg auth "$auth" \
        --arg head "$head" --arg owed "$owed" --arg at "$(now_stamp)" \
        '{v:1, pr:$pr, date:$date, session:$sid, authority:$auth, head_at_merge:$head,
          review_owed:$owed, recorded_at:$at, writer:"declaration.sh ledger-add (admin-merge-gate ludicrous path)"}' \
        > "$tmp" 2>/dev/null && mv -f "$tmp" "$f" 2>/dev/null; then
    echo "ledger-add: PR $pr ledgered at $f"; return 0
  fi
  rm -f "$tmp" 2>/dev/null
  echo "ledger-add: could not write $f" >&2; return 1
}

# ── sweep ────────────────────────────────────────────────────────────────────
cmd_sweep() {
  local OPT_dir='.' state rep rc
  parse_args 'dir' -- "$@" || return 64
  local dir="$OPT_dir"
  [ "$LIB_OK" = 1 ] && have_jq || { echo "sweep=unknown"; echo "reason=lib-hook-input.sh or jq unavailable — the ledger cannot be read"; return 3; }
  state=$(decl_state_dir "$dir") || { echo "sweep=unknown"; echo "reason=cannot resolve the repo state dir from $dir"; return 3; }
  rep=$(sweep_report "$state" "$dir"); rc=$?
  if [ "$rc" -eq 0 ]; then echo "sweep=clear"; else echo "sweep=owed"; fi
  echo "ledger=$(ledger_dir "$state")"
  [ -n "$rep" ] && printf '%s\n' "$rep" | sed 's/^/  /'
  [ "$rc" -eq 0 ] || echo "clear each owed PR: run /codex-review on it (its merged head) and post the CODEX-VERDICT on that PR (patterns/ludicrous-mode.md §\"The review sweep\")"
  return $rc
}

# ── sweep-summary (2.2, #545) ────────────────────────────────────────────────
# A declaration persists now, so an open-ended ludicrous could pile up review
# debt without anyone looking. The 7-day "keep it?" and `status` show the
# ledger's state with it: two key=value lines, `sweep=clear|owed|unknown` and
# `sweep_owed=<n>`, under a short budget (an empty ledger asks GitHub nothing).
# INFORMATION ONLY: nothing grants or refuses on it; record's refusal is unchanged.
sweep_summary() { # sweep_summary <state> <repo>
  local out rc=0 n
  out=$(SW_BUDGET="${DECL_SUMMARY_BUDGET:-20}" sweep_report "$1" "$2") || rc=$?
  n=$(printf '%s\n' "$out" | awk -F'\t' '$1 == "owed" { c++ } END { print c + 0 }')
  case $rc in
    0) echo 'sweep=clear' ;;
    1) echo 'sweep=owed' ;;
    4) echo 'sweep=unknown'; echo 'sweep_note=the ledger check ran out of time; run: bash .claude/hooks/declaration.sh sweep' ;;
    *) echo 'sweep=unknown'; echo 'sweep_note=the ledger could not be checked; run: bash .claude/hooks/declaration.sh sweep' ;;
  esac
  echo "sweep_owed=$n"
  return 0
}
cmd_sweep_summary() {
  local OPT_dir='.' state
  parse_args 'dir' -- "$@" || return 64
  [ "$LIB_OK" = 1 ] && have_jq || { printf 'sweep=unknown\nsweep_note=lib-hook-input.sh or jq unavailable\nsweep_owed=0\n'; return 0; }
  state=$(decl_state_dir "$OPT_dir") || { printf 'sweep=unknown\nsweep_note=not inside a git repository\nsweep_owed=0\n'; return 0; }
  sweep_summary "$state" "$OPT_dir"
}

# ── check ────────────────────────────────────────────────────────────────────
# Output: key=value lines. Always `declared=` (yes|no|unknown), `reason_code=`,
# and `reason=` when not yes. 1.4 adds `session_source`, `lineage`, `conductor`,
# `inheritance_ready` (declared own) and `legacy_record=v1` when one was used.
emit_unknown() { printf 'declared=unknown\nreason_code=%s\nreason=%s\n' "$1" "$2"; return 3; }
# decl_dates <record> <cli-id whose transcript holds the keeps> <own|inherited>
# (2.2, #545) — the dates a declared answer carries. INFORMATION, never authority:
#   persists=yes|no      no for a pre-2.2 record, which lapses at midnight
#   declared_since=<day> the record's own day (the day the human declared)
#   last_confirmed=<day> the later of that and the newest '@declare keep'
#   confirm_age_days=<n> days from last_confirmed to today
#   confirm_due=yes|no   (own only) yes at CONFIRM_DAYS or more: the session-start
#                        hook then has the conductor ask the human "keep it?"
decl_dates() {
  local rec="$1" id="$2" how="$3" v since
  v=$(rec_v "$rec"); case $v in ''|*[!0-9]*) v=1 ;; esac
  [ "$v" = 1 ] && echo 'legacy_record=v1'
  since=$(jq -r '.date // "" | tostring' "$rec" 2>/dev/null); crlf_undo since
  if [ "$v" -ge "$DECL_PERSIST_V" ]; then echo 'persists=yes'
  else printf 'persists=no\nexpires=end of %s (a pre-2.2 record: the human re-declares once to make it persist)\n' "$since"; fi
  printf 'declared_since=%s\n' "$since"
  confirm_info "$since" "$id"
  printf 'last_confirmed=%s\n' "$CI_LAST"
  [ -n "$CI_AGE" ] && printf 'confirm_age_days=%s\n' "$CI_AGE"
  if [ "$how" = own ]; then
    [ "$v" -ge "$DECL_PERSIST_V" ] || CI_DUE=no
    printf 'confirm_due=%s\n' "$CI_DUE"
  fi
  return 0
}
cmd_check() {
  local OPT_session='' OPT_dir='.' OPT_SET_session='' sid src='flag' dir state lineage own_why own_code
  parse_args 'session dir' -- "$@" || return 64
  dir="$OPT_dir"
  if [ "$OPT_SET_session" = 1 ]; then sid=$OPT_session
  else sid=${CLAUDE_CODE_SESSION_ID:-}; src=env; fi
  [ "$LIB_OK" = 1 ] || { emit_unknown no_library "lib-hook-input.sh unavailable — cannot verify"; return 3; }
  have_jq || { emit_unknown no_jq "jq unavailable — a declaration cannot be verified without it"; return 3; }
  case $TODAY in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;; *) emit_unknown no_date "date unavailable"; return 3 ;; esac
  if ! valid_sid "$sid"; then
    if [ "$src" = env ] && [ -z "$sid" ]; then
      emit_unknown no_session "no session to check: pass --session <id> (the harness's session id), or run inside a Claude Code session where \$CLAUDE_CODE_SESSION_ID is set"; return 3
    fi
    emit_unknown no_session "no usable session id ('$sid') — pass --session <id> with the harness's session id"; return 3
  fi
  state=$(decl_state_dir "$dir") || { emit_unknown no_state_dir "cannot resolve the repo state dir from $dir"; return 3; }
  printf 'session=%s\nsession_source=%s\n' "$sid" "$src"

  # OWN: this desktop session's whole CLI lineage.
  adapter_lookup "$sid"
  case $AL_OUT in
    found) lineage=$AL_LINEAGE ;;
    not_found) lineage=$sid ;;
    *) emit_unknown "desktop_$AL_OUT" "$AL_WHY — do not start chips; re-vend the hooks or restart the desktop app, then run 'declaration.sh status --session $sid'; if it persists, file an issue (patterns/hooks-guardrails.md)"; return 3 ;;
  esac
  local own_local=$AL_LOCAL own_parent=$AL_PARENT own_created=$AL_CREATED own_live=$AL_LIVE
  printf 'lineage=%s\n' "$lineage"
  # 2.2: whether the desktop app records a conductor for this session. A session
  # with none is a top-level session — a conductor, or a plain session — and the
  # session-start hook asks such a session's human, once, to declare (#685).
  if [ -n "$own_parent" ]; then echo 'has_conductor=yes'; else echo 'has_conductor=no'; fi
  # shellcheck disable=SC2086
  decide "$state" "$own_local" "$sid" $(printf '%s' "$lineage" | tr ',' ' ')
  # After a FORK the deciding record can live under an earlier CLI id and read an
  # earlier transcript, which ends before an '@declare off' typed in this one; if
  # that tombstone's write failed, the old record still verifies. This session's
  # CURRENT transcript holds the human's true latest declaration (codex final round).
  if [ "$D_STATE" = declared ] && own_off "$sid"; then
    printf 'declared=no\nreason_code=revoked_unrecorded\nreason=this session'"'"'s own transcript shows '"'"'@declare off'"'"' as the human'"'"'s latest declaration, with no tombstone recording it (the write failed or was interrupted); the revocation is honoured, over the earlier declaration (session %s) it revokes\n' "$D_SID"
    return 1
  fi
  # The same for a MODE CHANGE whose record failed to write (codex fix-only
  # check 3, verified High): with a declaration that no longer lapses, the
  # earlier mode would hold for good. The human's latest declaration turn in
  # this session's current transcript must be the deciding record's mode.
  local mm=0 pmm=0
  [ "$D_STATE" = declared ] && { mode_matches_latest "$sid" "$D_MODE" "$D_SCOPE" "$D_SID"; mm=$?; }
  if [ "$mm" = 3 ]; then
    emit_unknown transcript_unreadable "own: the record in force belongs to session $D_SID (an earlier CLI id of this desktop session), and this session's CURRENT transcript ($sid.jsonl) cannot be found or read, so nothing shows the human did not revoke or change it since. Fail closed: run the check again once this session has a transcript, or the human re-declares here ($DOC)"
    return 3
  fi
  if [ "$mm" = 1 ]; then
    printf 'declared=no\nreason_code=superseded_unrecorded\nreason=this session'"'"'s own transcript shows '"'"'%s'"'"' as the human'"'"'s latest declaration, but the record in force (session %s) is '"'"'%s'"'"' — that later declaration was never recorded (the write failed or was refused). Fail closed: the human types the declaration they mean again here, so the record agrees\n' "$MM_LAST" "$D_SID" "$D_MODE"
    return 1
  fi
  # …and in EVERY transcript of the lineage, not only the current one (codex
  # fix-only check 6, verified High): a restart or rewind from before an
  # unrecorded '@declare off' must not bring the record back.
  local lc=0
  # shellcheck disable=SC2086
  [ "$D_STATE" = declared ] && { lineage_check "$D_SID" "$D_REC" "$D_MODE" "$D_SCOPE" ${lineage//,/ }; lc=$?; }
  if [ "$lc" = 3 ]; then
    emit_unknown lineage_transcript_unreadable "own: the record in force (session $D_SID) cannot be ordered against every transcript of this desktop session's CLI lineage: $LC_WHY. Nothing shows the human did not revoke or change it in that session. Fail closed: the human re-declares here ($DOC)"
    return 3
  fi
  if [ "$lc" = 1 ]; then
    if [ "$LC_LAST" = '@declare off' ]; then
      printf 'declared=no\nreason_code=revoked_unrecorded\nreason=the transcript of session %s (a CLI id of this desktop session) shows '"'"'@declare off'"'"' typed after the record in force (session %s) was recorded, with no tombstone recording it; the revocation is honoured\n' "$LC_ID" "$D_SID"
    else
      printf 'declared=no\nreason_code=superseded_unrecorded\nreason=the transcript of session %s (a CLI id of this desktop session) shows '"'"'%s'"'"' typed after the record in force (session %s, '"'"'%s'"'"') was recorded, and it was never recorded. Fail closed: the human types the declaration they mean again here\n' "$LC_ID" "$LC_LAST" "$D_SID" "$D_MODE"
    fi
    return 1
  fi
  case $D_STATE in
    declared)
      printf 'declared=yes\nsource=own\nmode=%s\nscope=%s\nauthority=%s\nreason_code=declared\n' "$D_MODE" "$D_SCOPE" "$D_SID"
      [ -n "$own_local" ] && printf 'desktop_session=%s\n' "$own_local"
      decl_dates "$D_REC" "$sid" own
      local ir; ir=$(inheritance_ready_for "$D_REC" "$own_local")
      if [ "$ir" = yes ]; then echo 'inheritance_ready=yes'; else printf 'inheritance_ready=no\ninheritance_reason=%s\n' "${ir#no }"; fi
      return 0 ;;
    revoked) printf 'declared=no\nreason_code=%s\nreason=revoked in this session: %s; a revocation is honoured without verification, and this session is not declared until the human declares again here, whatever its conductor declared\n' "$D_CODE" "$D_WHY"; return 1 ;;
    unknown) emit_unknown "$D_CODE" "own: $D_WHY"; return 3 ;;
  esac
  own_why=$D_WHY; own_code=$D_CODE
  # A revocation the store never received is still a revocation: nothing below
  # (the conductor's authority) applies to a session whose human typed
  # '@declare off' as its latest declaration.
  if own_off "$sid"; then
    printf 'declared=no\nreason_code=revoked_unrecorded\nreason=this session'"'"'s own transcript shows '"'"'@declare off'"'"' as the human'"'"'s latest declaration, with no tombstone recording it (the write failed or was interrupted); the revocation is honoured from the transcript, and no conductor'"'"'s authority is inherited (own: %s)\n' "$own_why"
    return 1
  fi

  # INHERITED: one hop, through the desktop app's own spawnedFrom link.
  if [ -z "$own_local" ] || [ -z "$own_parent" ]; then
    printf 'declared=no\nreason_code=%s\nreason=own: %s; no conductor recorded for this session by the desktop app\n' "$own_code" "$own_why"; return 1
  fi
  # Inheriting needs this session's OWN state to be READ, not assumed (2.2, the
  # fail-open class of codex fix-only check 4): an own record whose transcript
  # cannot be read, or an own transcript that cannot be read at all, leaves its
  # human's latest declaration unknown — perhaps an '@declare off' whose tombstone
  # never landed, or a narrower mode — so the conductor's authority is not borrowed.
  if [ "$own_code" = transcript_missing ]; then
    emit_unknown own_transcript_missing "own: $own_why; the conductor's authority is not inherited while this session's own declaration cannot be read"; return 3
  fi
  if ! own_scan "$sid"; then
    emit_unknown own_transcript_unreadable "own: $own_why; this session's own transcript ($sid.jsonl) cannot be found or read, so an '@declare off' typed here cannot be ruled out: the conductor's authority is not inherited until it can be read ($DOC)"; return 3
  fi
  # A declaration the human typed HERE whose record is not in force (its write
  # failed or was refused, or the record no longer verifies) is this session's
  # latest intent, and it may be NARROWER than the conductor's: inheriting would
  # grant a mode the human did not choose for this session (codex fix-only
  # check 5, verified High). Fail closed and grant nothing; the human retypes it.
  # ('@declare off' was answered above; OS_LAST holds only declaration turns.)
  if [ -n "$OS_LAST" ]; then
    printf 'declared=no\nreason_code=own_declaration_unrecorded\nreason=this session'"'"'s own transcript shows '"'"'%s'"'"' as the human'"'"'s latest declaration, but no record of it is in force here (own: %s). The conductor'"'"'s authority is not inherited over it: the human types the declaration they mean again here, so it is recorded\n' "${OS_LAST#*$'\t'}" "$own_why"
    return 1
  fi
  # The same for every EARLIER CLI id of this session (codex fix-only check 6,
  # the class sweep): a declaration or '@declare off' typed there, whose record
  # never landed, is hidden from a transcript restarted or rewound from before
  # it. Each must be found and read; any declaration turn in it refuses.
  local oid ot orc
  for oid in ${lineage//,/ }; do
    [ "$oid" = "$sid" ] && continue
    valid_sid "$oid" || continue
    tx_find "$oid"; orc=$?
    if [ "$orc" != 0 ]; then
      emit_unknown own_transcript_unreadable "own: $own_why; the transcript of session $oid (an earlier CLI id of this session) cannot be found, or there are two, so a declaration typed there cannot be ruled out: the conductor's authority is not inherited ($DOC)"; return 3
    fi
    ot=$(tx_decl_turns "$TF_PATH" 0) || { emit_unknown own_transcript_unreadable "own: $own_why; the transcript of session $oid (an earlier CLI id of this session) cannot be read: the conductor's authority is not inherited ($DOC)"; return 3; }
    ot=$(printf '%s\n' "$ot" | grep -v '^$' | tail -1)
    if [ -n "$ot" ]; then
      printf 'declared=no\nreason_code=own_declaration_unrecorded\nreason=the transcript of session %s (an earlier CLI id of this session) shows '"'"'%s'"'"' as a declaration the human typed, and no record of it is in force here (own: %s). The conductor'"'"'s authority is not inherited over it: the human types the declaration they mean again here\n' "$oid" "$ot" "$own_why"
      return 1
    fi
  done
  adapter_by_local "$own_parent"
  case $AL_OUT in
    found) ;;
    not_found) printf 'declared=no\nreason_code=conductor_not_found\nreason=own: %s; the conductor %s that spawned this session has no desktop record\n' "$own_why" "$own_parent"; return 1 ;;
    *) emit_unknown "desktop_$AL_OUT" "own: $own_why; conductor $own_parent: $AL_WHY"; return 3 ;;
  esac
  local p_lineage=$AL_LINEAGE
  printf 'conductor=%s\nconductor_lineage=%s\n' "$own_parent" "$p_lineage"
  # shellcheck disable=SC2086
  # The conductor's lineage is the CONDUCTOR's: its desktop session owns it, and
  # its current CLI id (first in the lineage) is the one a desktop-less record
  # could belong to.
  decide "$state" "$own_parent" "${p_lineage%%,*}" $(printf '%s' "$p_lineage" | tr ',' ' ')
  case $D_STATE in
    declared) ;;
    revoked) printf 'declared=no\nreason_code=conductor_revoked\nreason=own: %s; conductor %s revoked its declaration: %s\n' "$own_why" "$own_parent" "$D_WHY"; return 1 ;;
    unknown) emit_unknown "conductor_$D_CODE" "own: $own_why; conductor $own_parent: $D_WHY"; return 3 ;;
    *) printf 'declared=no\nreason_code=conductor_%s\nreason=own: %s; conductor %s: %s\n' "$D_CODE" "$own_why" "$own_parent" "$D_WHY"; return 1 ;;
  esac
  # The conductor's own unrecorded revocation, on its CURRENT CLI id (first in its
  # lineage): a chip never inherits past the human's '@declare off' typed in the
  # conductor, even when the tombstone write failed after a fork (codex final round).
  if own_off "${p_lineage%%,*}"; then
    printf 'declared=no\nreason_code=conductor_revoked_unrecorded\nreason=own: %s; conductor %s'"'"'s own transcript shows '"'"'@declare off'"'"' as the human'"'"'s latest declaration, with no tombstone recording it; the revocation is honoured, and nothing is inherited\n' "$own_why" "$own_parent"
    return 1
  fi
  pmm=0; mode_matches_latest "${p_lineage%%,*}" "$D_MODE" "$D_SCOPE" "$D_SID" || pmm=$?
  if [ "$pmm" = 3 ]; then
    emit_unknown conductor_transcript_unreadable "own: $own_why; conductor $own_parent's record in force belongs to an earlier CLI id ($D_SID), and its CURRENT transcript (${p_lineage%%,*}.jsonl) cannot be found or read, so nothing shows its human did not revoke or change it since: nothing is inherited until it can be read"
    return 3
  fi
  if [ "$pmm" = 1 ]; then
    printf 'declared=no\nreason_code=conductor_superseded_unrecorded\nreason=own: %s; conductor %s'"'"'s own transcript shows '"'"'%s'"'"' as the human'"'"'s latest declaration, but its record in force is '"'"'%s'"'"' — never recorded; nothing is inherited until the human types it again in the conductor\n' "$own_why" "$own_parent" "$MM_LAST" "$D_MODE"
    return 1
  fi
  # …in EVERY transcript of the conductor's lineage (codex fix-only check 6).
  local plc=0
  # shellcheck disable=SC2086
  lineage_check "$D_SID" "$D_REC" "$D_MODE" "$D_SCOPE" ${p_lineage//,/ } || plc=$?
  if [ "$plc" = 3 ]; then
    emit_unknown conductor_lineage_transcript_unreadable "own: $own_why; conductor $own_parent's record in force (session $D_SID) cannot be ordered against every transcript of its CLI lineage: $LC_WHY. Nothing is inherited until it can be"
    return 3
  fi
  if [ "$plc" = 1 ]; then
    if [ "$LC_LAST" = '@declare off' ]; then
      printf 'declared=no\nreason_code=conductor_revoked_unrecorded\nreason=own: %s; the transcript of session %s (a CLI id of conductor %s) shows '"'"'@declare off'"'"' typed after its record in force was recorded, with no tombstone recording it; the revocation is honoured, and nothing is inherited\n' "$own_why" "$LC_ID" "$own_parent"
    else
      printf 'declared=no\nreason_code=conductor_superseded_unrecorded\nreason=own: %s; the transcript of session %s (a CLI id of conductor %s) shows '"'"'%s'"'"' typed after its record in force ('"'"'%s'"'"') was recorded, and it was never recorded; nothing is inherited until the human types it again in the conductor\n' "$own_why" "$LC_ID" "$own_parent" "$LC_LAST" "$D_MODE"
    fi
    return 1
  fi
  local how
  if ! how=$(inherit_ok "$D_REC" "$own_parent" "$own_local" "$own_created" "$own_live"); then
    printf 'declared=no\nreason_code=not_inherited\nreason=own: %s; conductor %s is declared (%s) but this session does not inherit it: %s\n' "$own_why" "$own_parent" "$D_MODE" "$how"; return 1
  fi
  printf 'declared=yes\nsource=inherited\nmode=%s\nscope=%s\nauthority=%s\nspawn=%s\nreason_code=inherited\n' "$D_MODE" "$D_SCOPE" "$D_SID" "$how"
  decl_dates "$D_REC" "${p_lineage%%,*}" inherited
  return 0
}

# ── record (UserPromptSubmit) ────────────────────────────────────────────────
say() { printf '[declaration] %s\n' "$*"; }
GRAMMAR="the whole prompt must be exactly '@declare <solo-dev|full-send|bug-bash|e2e|end-to-end|ludicrous>', '@declare <mode> +children', '@declare off', or '@declare keep' (re-confirms the declaration in force)"

# diag <state> <sid> <reason_code> <raw-prompt> — one shape-only line per
# non-recording exit, so the NEXT silent miss is measured, not inferred. No
# prompt text is ever stored: time, reason, length, a short hash and two flags.
diag() {
  local state="$1" sid="$2" code="$3" raw="$4" f h rem lines
  valid_sid "$sid" || return 0
  [ -n "$state" ] && [ -d "$state" ] || return 0
  mkdir -p "$state/declarations" 2>/dev/null || return 0
  f="$state/declarations/$sid.record-diagnostics"
  h=$(printf '%s' "$raw" | git hash-object --stdin 2>/dev/null | cut -c1-12)
  case $raw in *'<system-reminder>'*) rem=true ;; *) rem=false ;; esac
  lines=$(printf '%s\n' "$raw" | wc -l | tr -d ' ')
  printf '{"at":"%s","reason_code":"%s","length":%s,"hash":"%s","has_reminder":%s,"lines":%s}\n' \
    "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$code" "${#raw}" "${h:-none}" "$rem" "${lines:-0}" >> "$f" 2>/dev/null
  tail -n 50 "$f" > "$f.tmp.$$" 2>/dev/null && mv -f "$f.tmp.$$" "$f" 2>/dev/null
  rm -f "$f.tmp.$$" 2>/dev/null
  return 0
}

# ── a recorder the harness KILLED is reported on the next prompt (1.7, #578) ──
# The harness cancels a UserPromptSubmit hook that runs past its timeout and
# shows the human NOTHING: no RECORDED, no NOT RECORDED (field cases 2026-10-07:
# LCX 1.9d, LMZ 1.40a and the LAMP conductor, each a `hook_cancelled` attachment
# for `declaration.sh record` at 30.8–39.6 s). A killed process runs no cleanup,
# so record leaves a PENDING marker before its slow work and clears it however it
# returns; a marker found on the next prompt of that session is a recorder that
# never finished. The marker is information for the human, never authority:
# deleting one only loses a notice, and forging one only prints a false
# NOT RECORDED. It lives outside git (no process to find the repo) and is keyed
# by the payload's session_id, read with a bash regex: zero processes on the
# path every prompt takes.
# PER USER, AND ONLY IF IT IS OURS (codex-review of #581): a shared /tmp name
# could be pre-created by another local user with a symlink at a session's
# marker, and the redirect below would truncate whatever it points at. So the
# directory carries the uid ($UID: no process), is created 0700, and is used
# only when it is a real directory this user owns; a marker that is a symlink
# is never written through or read.
if [ -n "${LETTUCE_STATE_DIR:-}" ]; then PENDING_DIR="$LETTUCE_STATE_DIR/record-pending"
else PENDING_DIR="${TMPDIR:-/tmp}/lettuce-declaration-pending-${UID:-0}"; fi
pending_dir_ok() { [ -d "$PENDING_DIR" ] && [ ! -L "$PENDING_DIR" ] && [ -O "$PENDING_DIR" ]; }
PENDING_FILE=''
# raw_top <raw-json> <key> -> RT, a top-level string value by regex, no process
# (a $(…) is a fork). Only ever used for the marker's key and the notice's
# detail; every decision reads the payload through jq. A JSON string cannot hold
# an unescaped quote, so the pattern can only match a real key.
raw_top() {
  local re="\"$2\"[[:space:]]*:[[:space:]]*\"(([^\"\\\\]|\\\\.)*)\""
  RT=''
  [[ $1 =~ $re ]] || return 1
  RT=${BASH_REMATCH[1]}
}
pending_set() {
  local sid="$1"
  valid_sid "$sid" || return 0
  # umask, not `mkdir -m 700`: on Windows Git Bash that creates the directory
  # and then exits 1 ("cannot change permissions"). The checks after it are
  # the guard; 0700 is where the platform honours it.
  [ -e "$PENDING_DIR" ] || [ -L "$PENDING_DIR" ] || ( umask 077; mkdir -p "$PENDING_DIR" ) 2>/dev/null
  pending_dir_ok || return 0
  PENDING_FILE="$PENDING_DIR/$sid"
  [ -L "$PENDING_FILE" ] && { PENDING_FILE=''; return 0; }
  # EPOCHSECONDS is bash 5; older bash (stock macOS 3.2) pays one process here,
  # or the marker would carry no time and correlate with every old cancellation.
  printf '%s\n' "${EPOCHSECONDS:-$(date +%s 2>/dev/null)}" > "$PENDING_FILE" 2>/dev/null || PENDING_FILE=''
}
pending_clear() { [ -n "$PENDING_FILE" ] && rm -f "$PENDING_FILE" 2>/dev/null; PENDING_FILE=''; return 0; }
# pending_report <raw-json> — prints the notice when this session's previous
# record never finished, and consumes the marker. The transcript says HOW it
# ended: a `hook_cancelled` attachment for declaration.sh record is the harness's
# timeout (its durationMs is quoted); none means it was interrupted some other way.
pending_report() {
  local raw="$1" sid tx f at how='' ms
  raw_top "$raw" session_id && sid=$RT && valid_sid "$sid" || return 0
  f="$PENDING_DIR/$sid"
  [ -f "$f" ] || return 0
  pending_dir_ok && [ ! -L "$f" ] || return 0
  read -r at < "$f" 2>/dev/null || at=''
  rm -f "$f" 2>/dev/null
  case $at in ''|*[!0-9]*) at='' ;; esac
  tx=''; raw_top "$raw" transcript_path && tx=$RT
  tx=${tx//\\\\/\\}; tx=${tx//\\\//\/}
  # Only a cancellation of THIS attempt is quoted (codex-review of #581): the
  # attachment must be stamped at or after the marker, so an older timeout in
  # the session is never attributed to a later interruption. A cheap grep
  # first; jq only when the transcript holds any cancellation of the recorder.
  if [ -n "$tx" ] && [ -r "$tx" ] && grep -q 'hook_cancelled' "$tx" 2>/dev/null; then
    how=$(jq -r --argjson at "${at:-0}" '
        select(.type == "attachment" and (.attachment.type // "") == "hook_cancelled"
               and ((.attachment.command // "") | tostring | contains("declaration.sh record")))
        | select(((.timestamp // "") | tostring | try (sub("[.][0-9]+Z$"; "Z") | fromdateiso8601) catch 0) >= $at)
        | (.attachment.durationMs // "" | tostring)' "$tx" 2>/dev/null | tail -1)
    crlf_undo how
  fi
  if [ -n "$how" ]; then
    ms=''; case $how in *[!0-9]*) ;; *) ms=$how ;; esac
    say "NOT RECORDED: the recorder timed out; type @declare again while idle."
    say "  (the harness cancelled 'declaration.sh record' on this session's last @declare${ms:+ after $((ms / 1000)) s}, before it could print. Nothing was recorded unless 'bash .claude/hooks/declaration.sh status --session $sid' shows a record from then.)"
  else
    say "NOT RECORDED: the recorder did not finish (timed out or was interrupted); type @declare again while idle."
    say "  (this session's last @declare never reached RECORDED or NOT RECORDED${at:+; it started at epoch $at}. Check: bash .claude/hooks/declaration.sh status --session $sid)"
  fi
  return 0
}

# lock_take <dir> — mkdir lock with stale recovery (30 s). 0 held, 1 not.
lock_take() {
  local d="$1" i age now
  for i in 1 2 3 4 5 6; do
    mkdir "$d" 2>/dev/null && return 0
    now=$(date +%s 2>/dev/null || echo 0)
    age=$(( now - $(stat -c %Y "$d" 2>/dev/null || stat -f %m "$d" 2>/dev/null || echo "$now") ))
    if [ "$age" -gt 30 ]; then rmdir "$d" 2>/dev/null; say "note: broke a stale declaration lock ($d, ${age}s old)"; continue; fi
    sleep 1
  done
  return 1
}

cmd_record() {
  local raw='' _seg='' prompt sid tx cwd state lines norm mode scope count last rec tmp sha
  while IFS= read -r -d '' _seg; do raw="$raw$_seg"; done; raw="$raw$_seg"
  [ -n "$raw" ] || return 0
  # A recorder the harness killed on this session's previous prompt is reported
  # here, on whatever prompt comes next (#578). No process unless a marker exists.
  pending_report "$raw"
  # Fast path: the overwhelming majority of prompts never mention the token.
  # (2.0: a full-width ＠, raw or JSON-escaped, reaches the hint below.)
  case $raw in *@declare*|*＠declare*|*'\uff20declare'*|*'\uFF20declare'*) ;; *) return 0 ;; esac
  # From here on the harness may kill this process (a loaded box, #578): leave
  # the marker first, so the next prompt can say so. The dispatcher clears it on
  # every return.
  raw_top "$raw" session_id && pending_set "$RT"
  decl_clock
  # From here on, nothing that mentions @declare exits silently when it might be
  # a declaration — best effort without the library or jq, where the prompt
  # cannot even be extracted.
  [ "$LIB_OK" = 1 ] || { say "NOT RECORDED: lib-hook-input.sh is unavailable, so a declaration cannot be read or recorded. Re-vend the hooks."; return 0; }
  # ONE jq reads the whole payload (1.7, #578: it was four hook_json_top calls
  # plus a fifth jq for the stripped prompt, each a process or three): a
  # sentinel, session_id, transcript_path, cwd, the reminder-stripped prompt with
  # line boundaries kept, and the raw prompt last. Every field is type-pinned to
  # a string as hook_json_top pins it; a payload that is not a JSON object fails
  # here exactly as it failed there. A unit separator inside the stripped prompt
  # becomes U+FFFD, which no declaration contains, so it can neither split the
  # fields nor normalize into a declaration.
  local pl prev
  pl=$(jq -rj "$STRIP_JQ"' def s: if type == "string" then . else "" end;
        "\u0001" + ([(.session_id | s), (.transcript_path | s), (.cwd | s)] | map(gsub("[\u001f\r\n]"; "")) | join("\u001f"))
        + "\u001f" + ((.prompt | s) | strip_reminders | gsub("\r"; "") | gsub("\u001f"; "\ufffd"))
        + "\u001f" + (.prompt | s)' 2>/dev/null <<<"$raw") || pl=''
  # Windows text-mode jq writes every LF as CRLF: undone to a fixpoint, exactly
  # as hook_undo_textmode does, inline because a $(…) here is one more process.
  while prev=$pl; pl=${pl//$'\r'$'\n'/$'\n'}; [ "$pl" != "$prev" ]; do :; done
  case $pl in
    $'\001'*) ;;
    *) if have_jq; then say "NOT RECORDED: the hook payload could not be read as JSON."
       else say "NOT RECORDED: jq is unavailable, so a declaration cannot be read, recorded or later verified."; fi
       return 0 ;;
  esac
  pl=${pl#$'\001'}
  sid=${pl%%$'\037'*}; pl=${pl#*$'\037'}
  tx=${pl%%$'\037'*}; pl=${pl#*$'\037'}
  cwd=${pl%%$'\037'*}; pl=${pl#*$'\037'}
  lines=${pl%%$'\037'*}; prompt=${pl#*$'\037'}
  # The declarer's day is placed by this machine's UTC offset (#507); without it
  # a record could not say which day it belongs to.
  [ -n "$SYS_OFF" ] && [ -n "$TODAY" ] || { say "NOT RECORDED: this machine's date or UTC offset could not be read ('env -u TZ date +%z' gave '$(env -u TZ date +%z 2>&1)'), so the declaration's day cannot be placed."; return 0; }
  state=$(decl_state_dir "${cwd:-${CLAUDE_PROJECT_DIR:-.}}" 2>/dev/null) || state=''

  # TWO forms of the reminder-stripped prompt (eng review): with line boundaries,
  # to detect intent (any line that starts with @declare), and fully normalized,
  # for the exact grammar. Both in bash (1.7): they were grep, tr, sed and grep.
  # [[:space:]] spans newlines here, which matches no more than the per-line grep
  # did: any match still has a line that starts with blanks and then @declare.
  if ! [[ $'\n'$lines =~ $'\n'[[:space:]]*@declare([[:space:]]|$) ]]; then
    # A FULL-WIDTH ＠ (U+FF20, an IME's at sign) is not the token, and used to be
    # ignored in silence (#670): say so, rather than leave the human waiting.
    if [[ $'\n'$lines =~ $'\n'[[:space:]]*＠declare([[:space:]]|$) ]]; then
      say "NOT RECORDED: that '＠declare' starts with a full-width ＠ (U+FF20), not '@'. Retype it with a plain ASCII @ (switch the keyboard to half-width input)."
      diag "$state" "$sid" fullwidth_at "$prompt"
    fi
    return 0   # merely MENTIONS it: declares nothing
  fi
  norm=${lines//[$'\r\n\t']/ }
  norm=${norm#"${norm%%[! ]*}"}; norm=${norm%"${norm##*[! ]}"}
  while [[ $norm == *'  '* ]]; do norm=${norm//'  '/' '}; done
  local decl_rx="^@declare ((${DECL_MODES})( \\+children)?|off|keep)\$"
  if ! [[ $norm =~ $decl_rx ]]; then
    say "NOT RECORDED: '$(printf '%.80s' "$norm")' is not a declaration — $GRAMMAR. Type it again on its own line as the whole message ($DOC)."
    diag "$state" "$sid" grammar "$prompt"; return 0
  fi
  case $prompt in *'<cross-session-message'*) say "NOT RECORDED: a message from another session is never a declaration."; diag "$state" "$sid" cross_session "$prompt"; return 0 ;; esac
  # THIS PROMPT'S OWN ENTRY, when the harness has already written it (a queued,
  # mid-turn prompt always has), must say a human typed it. A peer message or a
  # subagent hand-back queued in the same shape, without the cross-session
  # wrapper, used to be RECORDED here and then refused by check — the very
  # RECORDED-then-declared=no split this version ends (codex r2). The newest
  # entry carrying exactly this text decides; none yet (the hook fired before the
  # append) defers to check, which reads the transcript itself.
  #
  # ONE PASS over the transcript (1.7, #578) answers everything record asks of
  # it, which used to be three jq passes, a date jq and a grep/tail per answer —
  # a conductor's transcript runs to tens of MB, and each process costs up to a
  # second on a loaded box. Per entry, tagged:
  #   O <origin>          an entry carrying exactly this prompt (the newest decides)
  #   K <kind> <epoch>    a human entry, any session (the newest is the one the
  #                       30-second window below examines)
  #   H <text>            a prior turn of THIS session: a human turn, as human_turns
  #                       counts them, or the prompt the session was started with (2.0)
  # and awk keeps the last O, the last K, the last H and the number of Hs.
  local own_o='' scan h_last='' k_last='' k_at=''
  count=0
  if [ -n "$tx" ] && [ -r "$tx" ]; then
    scan=$(jq -r --arg n "$norm" --arg sid "$sid" "$STRIP_JQ$HUMAN_JQ$PRIOR_JQ$ORIGIN_JQ"'
        def txt: if type == "string" then . elif type == "array"
                 then ([ .[]? | select(type == "object" and .type == "text") | .text ] | join("\n")) else "" end;
        def nrm: strip_reminders | gsub("^\\s+|\\s+$"; "") | gsub("\\s+"; " ");
        (turn_origin | .o as $o | (.c | txt | nrm) | select(. == $n) | "O\t\($o)"),
        (human_entry | "K\t\(.k)\t" + ((.ts // "" | tostring) as $t
           | try ($t | sub("[.][0-9]+Z$"; "Z") | fromdateiso8601 | tostring) catch "")),
        (prior_entry | select((.sid // $sid) == $sid) | (.c) as $c
           | select(($c | type) == "string"
                    or ([ $c[]? | select(type == "object" and .type == "tool_result") ] | length) == 0)
           | (if ($c | type) == "string" then $c
              else ([ $c[]? | select(type == "object" and .type == "text") | .text ] | join("\n")) end)
           | nrm | select(. != "") | "H\t" + .)' "$tx" 2>/dev/null \
      | awk '{ sub(/\r$/, "") }
             /^O\t/ { o = substr($0, 3) }
             /^K\t/ { split(substr($0, 3), a, "\t"); k = a[1]; kt = a[2] }
             /^H\t/ { n++; h = substr($0, 3) }
             END { printf "%s\037%d\037%s\037%s\037%s", o, n, k, kt, h }')
    own_o=${scan%%$'\037'*}; scan=${scan#*$'\037'}
    count=${scan%%$'\037'*}; scan=${scan#*$'\037'}
    k_last=${scan%%$'\037'*}; scan=${scan#*$'\037'}
    k_at=${scan%%$'\037'*}; h_last=${scan#*$'\037'}
    case $count in ''|*[!0-9]*) count=0 ;; esac
    if [ -n "$own_o" ] && [ "$own_o" != human ]; then
      say "NOT RECORDED: this prompt reached the session as a '$own_o' message, not one the human typed. Only the human typing '$norm' here declares; if you did type it, type it again (the newest matching entry was not yours)."
      diag "$state" "$sid" "origin_$own_o" "$prompt"; return 0
    fi
  fi
  mode=${norm#@declare }; scope=plain
  case $mode in *' +children') mode=${mode% +children}; scope=children ;; esac
  valid_sid "$sid" || { say "NOT RECORDED: the harness supplied no usable session id."; return 0; }
  [ -n "$state" ] || { say "NOT RECORDED: not inside a git repository."; return 0; }

  # NEVER ON THE FIRST TURN. A chip's first prompt is conductor-written and the
  # harness records it exactly as it records a typed one, so the first turn is
  # the one place a declaration cannot be told apart from a relay.
  # A REFUSED FIRST TURN IS ITSELF A PRIOR TURN (#479). Retyped within 30 seconds
  # and seen before the harness appends it, the retry matches the refused turn,
  # which the window below subtracts as "this prompt" — so the retry the refusal
  # asked for was refused too. This hook saw that earlier prompt (hooks fire once
  # per prompt), so it leaves a note when it refuses, and with the note present a
  # matching turn in the transcript is the refused one: prior, not this prompt.
  # It only stops a subtraction; it never supplies a turn the transcript lacks,
  # and the gate still re-checks "not the first turn" from the transcript.
  local refused="$state/declarations/$sid.first-turn-refused" now_at
  if [ -n "$tx" ] && [ -r "$tx" ]; then
    # count and h_last come from the one pass above.
    # The transcript may already hold THIS prompt; it does not count as prior.
    # Text alone cannot say so: when the hook fires BEFORE the append, a retyped
    # declaration matches the PREVIOUS (refused) one, and subtracting it refused
    # every retry forever (codex review, 2026-09-28). So only a matching turn
    # written in the last 30 seconds is taken to be this one. The gate re-checks
    # "not the first turn" from the transcript itself, so this cannot widen it.
    # A QUEUED (mid-turn) entry is always this prompt: the harness writes it when
    # the prompt is typed, and fires this hook only when the prompt is dequeued,
    # after the current tool round — often well past 30 seconds (codex r1: the
    # age test let a queued FIRST turn read as prior, so it was RECORDED and then
    # refused by the gate).
    if [ "$h_last" = "$norm" ] && [ ! -f "$refused" ]; then
      # The clock read when the hook STARTED (codex-review of #581): this
      # prompt's entry was written before then, and with a 120 s timeout a slow
      # transcript scan could otherwise age it past the window, count it as a
      # PRIOR turn, and record a first-turn declaration the gate then refuses.
      # An earlier clock only subtracts more often: the stricter reading.
      now_at=${NOW_S:-${EPOCHSECONDS:-0}}
      if [ "$k_last" = queued ]; then count=$((count - 1))
      else
        case $k_at in ''|*[!0-9]*) count=$((count - 1)) ;;   # unknown age: assume it is this prompt (the stricter reading)
          *) [ $((now_at - k_at)) -le 30 ] && count=$((count - 1)) ;;
        esac
      fi
    fi
  fi
  if [ "$count" -lt 1 ]; then
    mkdir -p "$state/declarations" 2>/dev/null && : > "$refused" 2>/dev/null
    say "NOT RECORDED: a declaration is never accepted on a session's FIRST turn — a conductor-written chip prompt is indistinguishable from a typed one there. Type '$norm' again as a later message."
    diag "$state" "$sid" first_turn "$prompt"; return 0
  fi

  # '@declare keep' (2.2, #545): the human re-confirms the declaration in force,
  # answering the conductor's 7-day "keep it?". It WRITES NOTHING: the turn
  # itself, typed by the human and read back from this session's transcript by
  # check, is the confirmation (last_confirmed), so it carries no authority and
  # nothing in the store can fake it. It never changes the mode, the scope, the
  # chips covered or the generation. It is answered here only so the human sees
  # that it landed, and refused loudly when there is nothing to keep.
  if [ "$mode" = keep ]; then
    local k_local='' k_lin="$sid" k_s=''
    adapter_lookup "$sid"
    case $AL_OUT in
      found) k_local=$AL_LOCAL; k_lin=$AL_LINEAGE ;;
      not_found) ;;
      *) say "NOT RECORDED: $AL_WHY. '@declare keep' could not find this session's declaration; type it again in a moment."
         diag "$state" "$sid" "desktop_$AL_OUT" "$prompt"; return 0 ;;
    esac
    # shellcheck disable=SC2086
    DECIDE_STRUCTURAL=1 decide "$state" "$k_local" "$sid" ${k_lin//,/ }
    case $D_STATE in
      declared|invalid) ;;
      *) D_MODE=off ;;
    esac
    if [ "$D_MODE" = off ] || [ -z "$D_MODE" ]; then
      say "NOT RECORDED: '@declare keep' re-confirms a declaration in force, and this session has none of its own (${D_WHY:-no declaration}). Type '@declare <mode>' (or '@declare <mode> +children') to declare; a chip's authority is kept by the human in the CONDUCTOR that declared."
      diag "$state" "$sid" keep_nothing "$prompt"; return 0
    fi
    # The store may have missed the human's last word (codex on #545): when the
    # latest declaration turn in this transcript is '@declare off', or another
    # mode, its record failed to write, and there is nothing to keep.
    local k_last
    k_last=$(tx_decl_turns "$tx" 0 2>/dev/null | tail -1)
    if [ -n "$k_last" ] && ! printf '%s\n' "$k_last" | grep -qxE "@declare ${D_MODE}( \\+children)?"; then
      say "NOT RECORDED: '@declare keep' keeps nothing here: your latest declaration in this session is '$k_last', and the store never recorded it. Type '$k_last' again so the record agrees ('@declare <mode>' to declare)."
      diag "$state" "$sid" keep_superseded "$prompt"; return 0
    fi
    [ "$D_SCOPE" = children ] && k_s=' +children'
    pending_clear
    say "KEPT: '$D_MODE$k_s' stays in force (declared $(jq -r '.date // "?"' "$D_REC" 2>/dev/null | tr -d '\r'); confirmed $TODAY). It persists until '@declare off'; the next 'keep it?' comes $CONFIRM_DAYS days from now. Nothing was rewritten: chips covered and the generation are unchanged. Check: bash .claude/hooks/declaration.sh check"
    return 0
  fi

  # THE REVIEW SWEEP IS MECHANICAL (#495). Leaving ludicrous for any other mode
  # REFUSES while a merged [ludicrous] PR still lacks its sweep verdict, so the
  # debt cannot sit in the ledger forever. Staying in ludicrous, and `off`, are
  # never refused: neither one leaves the mode's debt behind unexamined, and
  # revoking is always the safe direction.
  case $mode in
    ludicrous|off) ;;
    *)
      local sweep_out sweep_rc=0
      sweep_out=$(SW_BUDGET="${DECL_SWEEP_BUDGET:-60}" sweep_report "$state" "${cwd:-${CLAUDE_PROJECT_DIR:-.}}") || sweep_rc=$?
      # Out of time is its own refusal (2.0, #670): never a harness kill, never clear.
      if [ "$sweep_rc" -eq 4 ]; then
        local sw_t; sw_t=$(printf '%s\n' "$sweep_out" | awk -F'\t' '$1 == "timeout" { print $2 " of " $3 }' | tail -1)
        say "NOT RECORDED: the ludicrous sweep could not finish in time (${sw_t:-some} ledger entries checked in ${DECL_SWEEP_BUDGET:-60} s), so '@declare $mode' cannot be checked against the review debt. Run \`bash .claude/hooks/declaration.sh sweep\` and retry."
        diag "$state" "$sid" sweep_timeout "$prompt"; return 0
      fi
      if [ "$sweep_rc" -ne 0 ]; then
        say "NOT RECORDED: '@declare $mode' is refused while ludicrous-mode review debt is owed (#495, patterns/ludicrous-mode.md). Merged [ludicrous] PRs still lacking a sweep verdict:"
        printf '%s\n' "$sweep_out" | awk -F'\t' '$1 == "owed" { printf "[declaration]   PR #%s — %s\n", $2, $3 }'
        say "Clear each one: run /codex-review on it and post its CODEX-VERDICT on that PR (a PASS on its merged head). Then type '@declare $mode' again. '@declare ludicrous' (stay in the mode) and '@declare off' are not refused. Status: bash .claude/hooks/declaration.sh sweep"
        diag "$state" "$sid" sweep_owed "$prompt"; return 0
      fi ;;
  esac

  # WHO IS DECLARING: this session's desktop identity, its lineage, its children.
  local dlocal='' lineage="$sid" snap='[]' grant='[]' sok=false children='' kids_rc=0
  adapter_lookup "$sid"
  case $AL_OUT in
    found) dlocal=$AL_LOCAL; lineage=$AL_LINEAGE ;;
    not_found)
      if [ "$scope" = children ]; then
        say "NOT RECORDED: '+children' needs this session's desktop record, and the desktop app has none for it (a CLI session, or a session opened outside the desktop app). A plain '@declare $mode' covers chips started after it; a chip can also be declared directly."
        diag "$state" "$sid" children_no_desktop "$prompt"; return 0
      fi ;;
    *)
      say "NOT RECORDED: $AL_WHY. Do not start chips: re-vend the hooks or restart the desktop app, then type the declaration again. If it persists, file an issue (patterns/hooks-guardrails.md)."
      diag "$state" "$sid" "desktop_$AL_OUT" "$prompt"; return 0 ;;
  esac

  mkdir -p "$state/declarations" 2>/dev/null
  local lockd="$state/declarations/.lock-${dlocal:-$sid}"
  lock_take "$lockd" || { say "NOT RECORDED: another declaration for this session is being recorded right now. Type it again in a moment."; diag "$state" "$sid" locked "$prompt"; return 0; }
  # shellcheck disable=SC2064
  trap "rmdir '$lockd' 2>/dev/null" EXIT

  if [ -n "$dlocal" ]; then
    children=$(adapter_children "$dlocal"); kids_rc=$?
  fi
  if [ -n "$dlocal" ] && [ "$mode" != off ]; then
    if [ "$kids_rc" -eq 0 ]; then sok=true
    elif [ "$scope" = children ]; then
      say "NOT RECORDED: this session's chips could not be listed completely just now (a desktop file was unreadable or changing), so a '+children' grant would be incomplete. Type it again in a moment."
      diag "$state" "$sid" children_scan "$prompt"; return 0
    fi
    # ONE jq (#578; it was awk, jq, jq, then awk and a jq pair for the grant):
    #   snapshot  every child listed (each non-empty line's first field);
    #   grant     every LIVE child, whatever day it started (#560);
    #   unknown   a child whose archive state cannot be read.
    local kids_line
    kids_line=$(printf '%s\n' "$children" | jq -Rnr '
        [inputs | select(. != "") | split("\u001f")] as $k
        | [($k | map(.[0]) | tojson),
           ([$k[] | select(.[0] != "" and (.[2] // "") == "live") | .[0]] | tojson),
           ([$k[] | select((.[2] // "") as $a | $a != "live" and $a != "archived")] | length > 0 | tostring)]
        | join("\u001f")' 2>/dev/null) || kids_line=''
    crlf_undo kids_line
    case $kids_line in
      *$'\037'*$'\037'*) ;;
      *) say "NOT RECORDED: this session's chips could not be read just now. Type it again in a moment."
         diag "$state" "$sid" children_scan "$prompt"; return 0 ;;
    esac
    snap=${kids_line%%$'\037'*}
    # A chip must not vanish from the grant silently while RECORDED claims a
    # complete one (codex r7). Until #560 the grant was "chips created today",
    # so a chip with no spawn time was refused here; the grant is now "every
    # LIVE chip", so the fact it cannot do without is the archive state: a chip
    # whose archive state cannot be read refuses the whole grant, loudly.
    if [ "$scope" = children ] && [ "${kids_line##*$'\037'}" = true ]; then
      say "NOT RECORDED: a chip of this session has no readable archive state in the desktop app's metadata, so a '+children' grant could not tell whether it is live. Type it again in a moment; if it persists, file an issue (patterns/hooks-guardrails.md)."
      diag "$state" "$sid" children_no_live_state "$prompt"; return 0
    fi
    # The grant (#560): EVERY live chip this desktop session spawned, whatever
    # day it started. Archived chips are never granted. Lineage is the desktop
    # app's spawnedFrom link, already filtered by adapter_children.
    if [ "$scope" = children ]; then
      grant=${kids_line#*$'\037'}; grant=${grant%%$'\037'*}
    fi
  fi

  # GENERATION under the lock: 1 + the highest gen among EVERY readable record for
  # any CLI id of this desktop session — lapsed pre-2.2 records included (2.2,
  # codex on #545). The order the human declared in, no clock. Counting lapsed
  # records too is what lets decide() hold a lapsed record's place in the order:
  # a 2.2 record always outranks every record that existed when it was written,
  # so a pre-2.2 record that outranks a v3 one was written after it.
  local id g gen=0 gv gs gm gsc gd gtx gds gl gok grat gtzo
  for id in ${lineage//,/ }; do
    valid_sid "$id" || continue
    [ -f "$state/declarations/$id.json" ] || continue
    IFS=$'\037' read -r gv gs gm gsc gd g gtx gds gl gok grat gtzo <<EOF
$(rec_read "$state/declarations/$id.json")
EOF
    case $g in ''|*[!0-9]*) continue ;; esac
    [ "$g" -gt "$gen" ] && gen=$g
  done
  gen=$((gen + 1))

  # WHAT CHANGES FOR THE CHIPS that exist right now (eng review: computed, not
  # guessed). Evaluated before the record is replaced: who inherits under the
  # declaration in force, and who would under the new one.
  local old_rec='' lost='' granted_list='' archived_n=0
  # The record in force is judged structurally here, not re-verified: by the time
  # this hook runs the transcript may already hold THIS prompt, which is exactly
  # what makes the old record's transcript check fail. LOST is information for
  # the human, never authority; check() re-verifies everything.
  # shellcheck disable=SC2086
  DECIDE_STRUCTURAL=1 decide "$state" "$dlocal" "$sid" ${lineage//,/ }
  case $D_STATE in declared|invalid) [ "$D_MODE" != off ] && old_rec=$D_REC ;; esac

  rec="$state/declarations/$sid.json"
  sha=$(printf '%s' "$norm" | git hash-object --stdin 2>/dev/null || echo '')
  tmp="$rec.tmp.$$"
  if ! jq -n --arg sid "$sid" --arg mode "$mode" --arg scope "$scope" --arg date "$TODAY" --arg tx "$tx" \
        --arg cwd "$cwd" --arg sha "$sha" --arg at "$NOW_STAMP" --argjson gen "$gen" \
        --argjson epoch "$NOW_S" --arg tzo "$SYS_OFF" \
        --arg dlocal "$dlocal" --arg lineage "$lineage" --argjson snap "$snap" --argjson grant "$grant" \
        --argjson sok "$sok" --arg writer "declaration.sh $DECL_VERSION record (UserPromptSubmit)" \
        '{v:3, sid:$sid, mode:$mode, scope:$scope, date:$date, transcript:$tx, cwd:$cwd, prompt_sha:$sha,
          recorded_at:$at, recorded_epoch:$epoch, tz_offset:$tzo, gen:$gen, desktop_session:(if $dlocal == "" then null else $dlocal end),
          lineage:($lineage | split(",")), children_snapshot:$snap, children_grant:$grant,
          snapshot_ok:$sok, writer:$writer}' > "$tmp" 2>/dev/null; then
    rm -f "$tmp" 2>/dev/null
    if [ "$mode" = off ]; then
      say "NOT RECORDED: could not write the tombstone at $rec. The revocation STILL HOLDS: check reads '@declare off' from this session's own transcript and refuses this session (its own declaration and any inherited one) AND every chip that would inherit from it, until the human declares again. Fix the store and type '@declare off' again so the record agrees."
    else
      say "NOT RECORDED: could not write $rec."
    fi
    diag "$state" "$sid" write_failed "$prompt"; return 0
  fi
  # Per chip this costs several processes, so it runs only when it can print
  # something (#578): LOST needs a declaration in force, GRANTED a +children
  # scope; and the new record is asked only when its answer is read.
  if [ -n "$dlocal" ] && [ -n "$children" ] && { [ -n "$old_rec" ] || [ "$scope" = children ]; }; then
    local c ms a t old_ok new_ok
    while IFS=$'\037' read -r c ms a t; do
      [ -n "$c" ] || continue
      old_ok=no; new_ok=no
      [ -n "$old_rec" ] && inherit_ok "$old_rec" "$dlocal" "$c" "$ms" "$a" >/dev/null && old_ok=yes
      { [ "$old_ok" = yes ] || [ "$scope" = children ]; } \
        && [ "$mode" != off ] && inherit_ok "$tmp" "$dlocal" "$c" "$ms" "$a" >/dev/null && new_ok=yes
      [ "$old_ok" = yes ] && [ "$new_ok" = no ] && lost="$lost '$(safe_title "$t")' ($c);"
      [ "$scope" = children ] && [ "$new_ok" = yes ] && granted_list="$granted_list '$(safe_title "$t")' ($c);"
      [ "$scope" = children ] && [ "$a" = archived ] && archived_n=$((archived_n + 1))
    done <<EOF
$children
EOF
  fi
  if ! mv -f "$tmp" "$rec" 2>/dev/null; then
    sleep 1; mv -f "$tmp" "$rec" 2>/dev/null || { rm -f "$tmp" 2>/dev/null; say "NOT RECORDED: could not write $rec."; diag "$state" "$sid" write_failed "$prompt"; return 0; }
  fi
  # The record is in place: a kill from here on must not report NOT RECORDED
  # on the next prompt (codex-review of #581), so the marker goes now, not at return.
  pending_clear

  # PRE-2.2 RECORDS ARE SET ASIDE (2.2, Charles 2026-11-18). decide() refuses a
  # lineage holding a 2.2 record beside a pre-2.2 one, never ordering the two;
  # this human-typed declaration (or off) is the lineage's latest act by
  # construction, so every pre-2.2 record of the lineage is renamed
  # <id>.json.pre22 (kept for the record, read by nothing). A rename that fails
  # leaves the lineage refused, loudly, never silently declared.
  local pid pf pv pleft=''
  for pid in ${lineage//,/ }; do
    valid_sid "$pid" || continue
    pf="$state/declarations/$pid.json"
    [ -f "$pf" ] || continue
    pv=$(rec_v "$pf"); case $pv in ''|*[!0-9]*) continue ;; esac
    [ "$pv" -lt "$DECL_PERSIST_V" ] || continue
    if [ -e "$pf.pre22" ]; then mv -f "$pf" "$pf.pre22.$NOW_S" 2>/dev/null || pleft="$pleft $pid"
    else mv -f "$pf" "$pf.pre22" 2>/dev/null || pleft="$pleft $pid"; fi
  done
  [ -n "$pleft" ] && say "WARNING: the pre-2.2 record(s) of${pleft} could not be set aside, so this lineage reads as UNDECLARED (pre22_record) until they are: type the declaration again in a moment."

  if [ "$mode" = off ]; then
    say "REVOKED: this session is not declared until the human declares again here, whatever its conductor declared, and sessions it spawned inherit nothing from it."
    [ -n "$lost" ] && say "LOST INHERITANCE:$lost"
    return 0
  fi
  local s_scope=''; [ "$scope" = children ] && s_scope=' +children'
  if [ -z "$dlocal" ]; then
    say "RECORDED: '$mode' for this session ($sid), since $TODAY, generation $gen — in force until '@declare off' — OWN SESSION ONLY. CHILD INHERITANCE UNAVAILABLE: the desktop app has no record of this session, so chips cannot find it. To cover a chip, declare in that chip directly, or declare from a desktop conductor session."
  else
    say "RECORDED: '$mode$s_scope' for desktop session $dlocal (CLI $sid), since $TODAY, generation $gen. It stays in force across days and restarts until the human types '@declare off' (a 'keep it?' reminder every $CONFIRM_DAYS days). Chips this session starts from NOW ON, on any day, inherit push + merge authority — stop-and-ask trip-wires, the GATE 6 smoke test, physical steps and anything a hook blocks are never inherited."
    if [ "$scope" = children ]; then
      if [ -n "$granted_list" ]; then say "GRANTED (every live chip this session already started, whatever day):$granted_list"; else say "GRANTED: this session has no live chips yet."; fi
      [ "$archived_n" -gt 0 ] && say "NOT GRANTED: $archived_n archived chip(s) of this session — an archived chip is never covered."
    fi
    [ -n "$lost" ] && say "LOST INHERITANCE (these chips no longer inherit — a re-declare moves the declaration time; type '@declare $mode +children' to cover them):$lost"
    if [ "$sok" = true ]; then say "inheritance_ready=yes"
    else say "inheritance_ready=no — this session's chips could not be listed when it declared, so chips it starts will not inherit. Type the declaration again to retake the list."; fi
  fi
  return 0
}

# ── status ───────────────────────────────────────────────────────────────────
cmd_status() {
  local OPT_session='' OPT_dir='.' OPT_SET_session='' dir state f rsid why
  parse_args 'session dir' -- "$@" || return 64
  dir="$OPT_dir"
  if [ "$OPT_SET_session" = 1 ]; then
    cmd_check --session "$OPT_session" --dir "$dir"
    [ "$LIB_OK" = 1 ] && have_jq || return 0
    state=$(decl_state_dir "$dir") || return 0
    valid_sid "$OPT_session" || return 0
    echo "--- detail (declaration.sh $DECL_VERSION) ---"
    adapter_lookup "$OPT_session"
    echo "desktop: $AL_OUT${AL_LOCAL:+ $AL_LOCAL}${AL_WHY:+ — $AL_WHY}"
    local lin="${AL_LINEAGE:-$OPT_session}" id
    echo "lineage: $lin"
    for id in $(printf '%s' "$lin" | tr ',' ' '); do
      valid_sid "$id" || continue
      f="$state/declarations/$id.json"
      [ -f "$f" ] || { echo "  $id: no record"; continue; }
      jq -r --arg id "$id" '"  \($id): v\(.v // 1) gen=\(.gen // 0) mode=\(.mode) scope=\(.scope // "plain") date=\(.date) recorded_at=\(.recorded_at // "?") tz_offset=\(.tz_offset // "(v1: from recorded_at)") desktop_session=\(.desktop_session // "none") snapshot_ok=\(.snapshot_ok // "n/a") grant=\((.children_grant // []) | join(",")) snapshot=\((.children_snapshot // []) | join(",")) writer=\(.writer // "?")"' "$f" 2>/dev/null \
        || echo "  $id: record unreadable"
      [ -f "$state/declarations/$id.record-diagnostics" ] && { echo "  $id: last record-diagnostics:"; tail -n 3 "$state/declarations/$id.record-diagnostics" | sed 's/^/    /'; }
    done
    # 2.2 (#545): the ludicrous review debt beside the declaration it may outlive.
    echo "--- ludicrous sweep ledger ---"
    sweep_summary "$state" "$dir"
    return 0
  fi
  [ "$LIB_OK" = 1 ] && have_jq || { echo "declarations: cannot read (library or jq unavailable)"; return 0; }
  state=$(decl_state_dir "$dir") || { echo "declarations: not inside a git repository"; return 0; }
  # Each record is VERIFIED exactly as the gate verifies it, not echoed: a raw
  # listing showed records the gate would reject (codex review, 2026-09-28).
  # Inheritance and lineage are per session — `status --session <id>` answers that.
  echo "declarations recorded in $state/declarations (verified as the gate verifies them):"
  for f in "$state/declarations"/*.json; do
    [ -f "$f" ] || { echo "  (none)"; break; }
    rsid=${f##*/}; rsid=${rsid%.json}
    valid_sid "$rsid" || { echo "  $rsid  NOT VALID: not a session id"; continue; }
    if why=$(verify_record "$state" "$rsid"); then
      case $why in
        off*) echo "  $rsid  REVOKED (@declare off, $(jq -r '.date // "?"' "$f" 2>/dev/null | tr -d '\r'))" ;;
        *) echo "  $rsid  VALID: ${why%%$'\t'*}$( [ "${why#*$'\t'}" = children ] && echo ' +children'), $(jq -r '"since \(.date) (\(if (.v // 1) >= 3 then "persists until @declare off" else "pre-2.2: lapses at midnight" end)), gen \(.gen // 0)"' "$f" 2>/dev/null | tr -d '\r')" ;;
      esac
    else
      echo "  $rsid  NOT VALID: $why"
    fi
  done
  echo "ludicrous sweep ledger: $(sweep_summary "$state" "$dir" | tr '\n' ' ' | sed 's/ $//')"
  echo "(.claude/declared-mode is not read by any gate: the desktop app copies it into every new worktree.)"
  echo "(per-session detail, lineage and chips: bash .claude/hooks/declaration.sh status --session <id>)"
  return 0
}

# ── guard (PreToolUse) ───────────────────────────────────────────────────────
# Defense in depth, not the control: the control is `check`, which re-verifies
# every record against the transcript and fails CLOSED. This screen stops the
# ORDINARY path to a forged record — an agent writing, moving or deleting the
# declarations dir, the ludicrous ledger or the desktop session metadata — and
# since 1.4 it lets a plain READ through (#471): `ls` of the store, and a gh
# comment that merely names its path, were refused like writes, and the refusals
# pushed agents to route reads around the guard (OBS-309).
#
# READ-ONLY means, deliberately narrowly (no shell parser on a security
# boundary — CEO/eng review 2026-10-01):
#   · no shell metacharacter anywhere, quoted or not: ; & | < > backtick ( ) { }
#     newline, and no `$` unless it starts a plain variable name ($APPDATA);
#     backslash IS allowed, because Windows paths are made of it;
#   · and the first word is one of a closed list of readers, or the command is
#     `gh issue|pr view|comment|create|edit …`. `rg` (--pre runs a program) and
#     `file` (-C writes) are deliberately absent.
# Everything else that names a protected dir is refused, as before. The Read
# tool is not routed here at all. Same honest limit as always: a text screen —
# a program that assembles the path at runtime gets past it.
GUARD_RX='lettuce[\\/]+(declarations|ludicrous-ledger)|claude-code-sessions'
guard_readonly() {
  local c="$1" first rest w2 w3
  case $c in *';'*|*'&'*|*'|'*|*'<'*|*'>'*|*'`'*|*'('*|*')'*|*'{'*|*'}'*) return 1 ;; esac
  case $c in *$'\n'*|*$'\r'*) return 1 ;; esac
  printf '%s' "$c" | grep -Eq '\$([^A-Za-z_]|$)' && return 1
  c=$(printf '%s' "$c" | sed -E 's/^[[:space:]]+//')
  first=${c%%[[:space:]]*}; rest=${c#"$first"}
  case $(printf '%s' "$first" | tr 'A-Z' 'a-z') in
    ls|dir|cat|type|head|tail|wc|stat|grep|jq|get-childitem|gci|get-content|gc|select-string|test-path|get-item) return 0 ;;
    gh)
      read -r w2 w3 _ <<EOF
$rest
EOF
      case "$w2 $w3" in 'issue view'|'issue comment'|'issue create'|'issue edit'|'pr view'|'pr comment'|'pr create'|'pr edit') return 0 ;; esac
      return 1 ;;
  esac
  return 1
}
cmd_guard() {
  local raw='' _seg='' cmd stripped files
  while IFS= read -r -d '' _seg; do raw="$raw$_seg"; done; raw="$raw$_seg"
  [ -n "$raw" ] && [ "$LIB_OK" = 1 ] || return 0
  cmd=$(hook_json_field "$raw" command) || cmd=''
  files="$(hook_json_field "$raw" file_path) $(hook_json_field "$raw" notebook_path) $(hook_json_field "$raw" path)"
  # A heredoc BODY is data the command writes, never a command — the #306 lesson,
  # relearned here on this guard's first live day: writing the documentation for
  # this very mechanism named the path inside a heredoc and was refused. Strip
  # bodies first; a redirect target sits on the command line and is still seen.
  # 1.4 (#471 follow-up, codex r7): a heredoc body is DATA only when a lone,
  # recognised data sink consumes it — cat, tee, gh — in ONE simple command (no
  # pipe, ;, &, backtick or $(…)). Anything else may run it as program source:
  # a LIST of interpreters to screen was dodged by a path (/usr/bin/python <<),
  # by env, by `cat <<EOF | sh`. So every other heredoc's body is screened like
  # the command line. And the body is data only when EVERY delimiter is QUOTED
  # (<<'EOF', <<"EOF", <<\EOF): an unquoted heredoc EXPANDS its body, so a
  # $(…) in it runs even when cat merely prints the result (codex r9).
  stripped=$(hook_strip_heredocs "$cmd")
  if [ "$stripped" != "$cmd" ]; then
    local one=${stripped%"${stripped##*[![:space:]]}"}
    case $one in *$'\n'*) stripped=$cmd ;; esac
    if [ "$stripped" != "$cmd" ]; then
      printf '%s' "$one" | grep -Eq '^[[:space:]]*(cat|tee|gh)([[:space:]]|$)' \
        && ! printf '%s' "$one" | grep -Eq "<<-?[[:space:]]*[^'\"\\\\[:space:]]" \
        && ! printf '%s' "$one" | grep -Eq '[|;&`]|[$][(]' \
        || stripped=$cmd
    fi
  fi
  if printf '%s' "$files" | grep -Eiq "$GUARD_RX"; then :   # a file tool aimed at the store writes: refuse
  elif printf '%s' "$stripped" | grep -Eiq "$GUARD_RX"; then
    guard_readonly "$cmd" && return 0
  else
    return 0
  fi
  cat >&2 <<'MSG'
BLOCKED: the declarations directory is written ONLY by the declaration hook,
from a prompt the human typed. No agent writes, edits, moves or deletes a
declaration — not its own, and never another session's. The ludicrous ledger
beside it is written only by the merge gate, and the desktop app's session
metadata only by the app.
A READ passes when it is one plain command with no shell metacharacters
(no ; & | < > ` ( ) { } $(…), no newlines), starting with ls, cat, head, tail,
wc, stat, grep, jq, Get-ChildItem or Get-Content — e.g.  jq . <file>  rather
than  cat <file> | jq . — or a gh issue|pr view/comment/create/edit (for a long
comment body, write it to a file and pass --body-file).
  · what is declared:   bash .claude/hooks/declaration.sh status [--session <id>]
  · any file:           the Read tool
  · to declare:         the HUMAN types '@declare solo-dev' (not on a session's
                        first turn); '@declare off' revokes
A relayed approval, a copied .claude/declared-mode, or a peer message is not a
declaration (patterns/solo-dev-mode.md condition 1).
MSG
  return 2
}

case "${1:-record}" in
  record) ;;
  *) decl_clock ;;
esac
case "${1:-record}" in
  # The pending marker is cleared on EVERY way record returns; only a recorder
  # the harness killed leaves it behind (#578).
  record) shift 2>/dev/null; cmd_record "$@"; pending_clear; exit 0 ;;
  check)  shift; cmd_check "$@"; exit $? ;;
  status) shift; cmd_status "$@"; rc=$?; [ "$rc" = 64 ] && exit 64; exit 0 ;;
  guard)  shift; cmd_guard "$@"; exit $? ;;
  ledger-add) shift; cmd_ledger_add "$@"; exit $? ;;
  sweep)  shift; cmd_sweep "$@"; exit $? ;;
  sweep-summary) shift; cmd_sweep_summary "$@"; exit $? ;;
  -h|--help|help) usage; exit 0 ;;
  *) usage; exit 64 ;;
esac
