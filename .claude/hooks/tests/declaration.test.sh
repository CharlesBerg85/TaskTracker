#!/usr/bin/env bash
# declaration.sh 1.4 (LCX 1.7z) — the desktop-session lineage (#499), the
# `+children` grant (#504), the children snapshot (#494), the read-only guard
# (#471), the CLI contract (OBS-310) and the reminder-prefixed declaration that
# recorded nothing (2026-10-01 16:02Z). The older declaration cases stay in
# run.sh; this file holds what 1.4 added.
#
# Deterministic and offline: a throwaway declarations store (LETTUCE_STATE_DIR),
# a fixture desktop-metadata tree (APPDATA, with HOME and XDG_CONFIG_HOME moved
# off the developer's real ones, so no case can read real sessions — OBS-266),
# and fixture transcripts. Declarations are made THROUGH the real UserPromptSubmit
# writer, never by hand, except where a case is ABOUT a record the writer would
# not produce (a tampered field, a tie, a stale date).
#
# DECL_HOOKS_DIR points the suite at ANOTHER copy of the hooks: the mutation
# battery (mutants-declaration.sh) runs this file against mutated COPIES, never
# against the hooks guarding a live session (#491).
#
# Usage: bash .claude/hooks/tests/declaration.test.sh   (exit 0 = all pass)
set -u
HOOKS_DIR="${DECL_HOOKS_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
DECL="$HOOKS_DIR/declaration.sh"
GATE="$HOOKS_DIR/admin-merge-gate.sh"
PASS=0; FAIL=0
MRG="mer""ge"   # split, so editing this file through a guarded tool is not refused (LC-10)

PY=""
for _c in python3 python py; do
  if command -v "$_c" >/dev/null 2>&1 && "$_c" -c 'pass' >/dev/null 2>&1; then PY="$_c"; break; fi
done
JQ=$(command -v jq 2>/dev/null) || JQ=""
if [ -z "$PY" ] || [ -z "$JQ" ]; then
  echo "FAIL [declaration 1.4] this suite needs python and jq (python='$PY' jq='$JQ') — refusing to report green having tested nothing"
  echo "declaration tests: 0 passed, 1 failed"; exit 1
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export LETTUCE_STATE_DIR="$TMP/state"
export APPDATA="$TMP/appdata"
export HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/xdg"
# 1.8 (#616): the Windows packaged app's root, moved off the developer's real one
# too — on a Windows run LOCALAPPDATA is set, and its claude_* glob would reach
# real sessions (OBS-266). Section 13 fills it; every other section leaves it empty.
export LOCALAPPDATA="$TMP/localappdata"
PKG1="$LOCALAPPDATA/Claude-Data/claude_pkgone/claude-code-sessions/org0/acct0"
PKG2="$LOCALAPPDATA/Claude-Data/claude_pkgtwo/claude-code-sessions/org0/acct0"
# 2.2: transcripts live where the harness keeps them, under the projects dir,
# so the checker's own_scan finds a session's CURRENT transcript the way it does
# in a real session (inheriting now needs the chip's own transcript READ).
TX="$HOME/.claude/projects/ptx"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$TMP/proj/.claude" "$TX" "$TMP/shim"
export CLAUDE_PROJECT_DIR="$TMP/proj"
DESK="$APPDATA/Claude/claude-code-sessions/org0/acct0"; DESK2="$APPDATA/Claude/claude-code-sessions/org1/acct1"
mkdir -p "$DESK" "$DESK2"
# A gh that always fails: nothing here may reach GitHub.
printf '#!/bin/sh\nexit 1\n' > "$TMP/shim/gh"; chmod +x "$TMP/shim/gh"
export PATH="$TMP/shim:$PATH"
unset CLAUDE_CODE_SESSION_ID
TODAY=$(jq -rn 'now | floor | localtime | strftime("%Y-%m-%d")')

# DECL_SECTIONS="3 5" runs only those sections (the mutation battery points
# each mutant at the section that must kill it; CI runs everything).
want_sec() { [ -z "${DECL_SECTIONS:-}" ] && return 0; case " $DECL_SECTIONS " in *" $1 "*) return 0 ;; esac; return 1; }
ok()  { PASS=$((PASS+1)); }
bad() { FAIL=$((FAIL+1)); echo "FAIL [declaration 1.4] $*"; }

iso_now() { date -u +%Y-%m-%dT%H:%M:%S.000Z; }
now_ms() { "$PY" -c 'import time; print(int(time.time()*1000))'; }
# tx <sid> <text> [kind|-] [meta] — one user turn; kind '-' writes NO origin
tx() {
  "$PY" -c 'import json,sys
sid,text,kind,meta,ts=sys.argv[1:6]
d={"type":"user","sessionId":sid,"timestamp":ts,"isMeta":meta=="true","message":{"role":"user","content":text}}
if kind!="-": d["origin"]={"kind":kind}
print(json.dumps(d))' "$1" "$2" "${3:-human}" "${4:-false}" "${TX_TS:-$(iso_now)}" >> "$TX/$1.jsonl"
}
# tx_blocks <sid> <block>... — one human turn whose content is several text
# blocks (how the harness stores a typed prompt with a reminder prepended)
tx_blocks() {
  local sid="$1"; shift
  "$PY" -c 'import json,sys
print(json.dumps({"type":"user","sessionId":sys.argv[1],"timestamp":sys.argv[2],"origin":{"kind":"human"},
  "message":{"role":"user","content":[{"type":"text","text":t} for t in sys.argv[3:]]}}))' "$sid" "$(iso_now)" "$@" >> "$TX/$sid.jsonl"
}
# tx_queued <sid> <text> [kind] [mode] [iso-ts] — a prompt typed while the session was
# MID-TURN: the harness writes no user entry, only a queued_command attachment
# (measured 2026-10-02 23:42 -0700). kind 'peer' is how peer messages and
# subagent hand-backs arrive in the same shape.
tx_queued() {
  "$PY" -c 'import json,sys
sid,text,kind,mode,ts=sys.argv[1:6]
print(json.dumps({"type":"attachment","sessionId":sid,"timestamp":ts,
  "attachment":{"type":"queued_command","prompt":text,"commandMode":mode,"origin":{"kind":kind},"timestamp":ts,"humanTurn":kind=="human"}}))' \
    "$1" "$2" "${3:-human}" "${4:-prompt}" "${5:-$(iso_now)}" >> "$TX/$1.jsonl"
}
# rec <sid> <prompt> — run the REAL writer; prints its output
rec() {
  "$PY" -c 'import json,sys
print(json.dumps({"session_id":sys.argv[1],"transcript_path":sys.argv[2],"cwd":sys.argv[3],"prompt":sys.argv[4]}))' \
    "$1" "$TX/$1.jsonl" "$CLAUDE_PROJECT_DIR" "$2" | bash "$DECL" record 2>&1
}
# declare <sid> <prompt> — a prior turn, the typed turn, the writer
declare_s() { tx "$1" "work on the ticket"; tx "$1" "$2"; rec "$1" "$2"; }
# desk <local> <cli> [parent] [created-ms|none] [priors-csv] [title] [dir] [archived]
# archived: '' = false (every real file carries the boolean, measured 2026-10-07),
# 'none' = the key absent, anything else = that JSON value (true, null, "no").
desk() {
  local dir="${7:-$DESK}"
  "$PY" -c 'import json,sys
d={"sessionId":"local_"+sys.argv[1],"cliSessionId":sys.argv[2],"title":sys.argv[6] or ("session "+sys.argv[1])}
a=sys.argv[7]
if a=="": d["isArchived"]=False
elif a!="none": d["isArchived"]=json.loads(a)
if sys.argv[3]: d["spawnedFrom"]={"sessionId":"local_"+sys.argv[3],"taskId":"task_x"}
c=sys.argv[4]
if c=="": d["createdAt"]=int(time.time()*1000) if False else None
import time
if c=="": d["createdAt"]=int(time.time()*1000)+2000
elif c.isdigit(): d["createdAt"]=int(c)
elif c=="none": d.pop("createdAt",None)
if sys.argv[5]: d["priorCliSessionIds"]=sys.argv[5].split(",")
print(json.dumps(d))' "$1" "$2" "${3:-}" "${4:-}" "${5:-}" "${6:-}" "${8:-}" > "$dir/local_$1.json"
}
# chk <sid> <want-rc> <label> [ere...] — every ERE must match the output.
# CHK_TZ, when set, is the TZ the CHECKER runs under ('unset' = no TZ at all).
chk() {
  local sid="$1" want="$2" label="$3" out rc re; shift 3
  # A running session always has a transcript. One the case never typed into gets
  # one holding NO human turn (a harness line only), so it changes no first-turn
  # count and declares nothing. CHK_NO_TX=1 leaves it absent (cases ABOUT that).
  [ -n "${CHK_NO_TX:-}" ] || [ -f "$TX/$sid.jsonl" ] || \
    printf '{"type":"summary","summary":"(session started)"}\n' > "$TX/$sid.jsonl"
  case ${CHK_TZ:-} in
    '') out=$(bash "$DECL" check --session "$sid" --dir "$CLAUDE_PROJECT_DIR" 2>&1); rc=$? ;;
    unset) out=$(env -u TZ bash "$DECL" check --session "$sid" --dir "$CLAUDE_PROJECT_DIR" 2>&1); rc=$?; label="$label [checker TZ unset]" ;;
    *) out=$(env TZ="$CHK_TZ" bash "$DECL" check --session "$sid" --dir "$CLAUDE_PROJECT_DIR" 2>&1); rc=$?; label="$label [checker TZ=$CHK_TZ]" ;;
  esac
  [ "$rc" -eq "$want" ] || { bad "$label — want rc $want, got $rc"; printf '%s\n' "$out" | sed 's/^/       | /' | head -12; return; }
  for re in "$@"; do printf '%s\n' "$out" | grep -Eq -- "$re" || { bad "$label — output lacks /$re/"; printf '%s\n' "$out" | sed 's/^/       | /' | head -12; return; }; done
  ok
}
has() { # has <label> <text> <ere>...
  local label="$1" text="$2" re; shift 2
  for re in "$@"; do printf '%s\n' "$text" | grep -Eq -- "$re" || { bad "$label — lacks /$re/"; printf '%s\n' "$text" | sed 's/^/       | /' | head -8; return; }; done
  ok
}
lacks() { # lacks <label> <text> <ere>
  printf '%s\n' "$2" | grep -Eq -- "$3" && { bad "$1 — must not match /$3/"; printf '%s\n' "$2" | sed 's/^/       | /' | head -8; return; }; ok
}
recfile() { printf '%s/declarations/%s.json' "$LETTUCE_STATE_DIR" "$1"; }
reset() { rm -rf "$LETTUCE_STATE_DIR" "$TX"/* "$DESK"/* "$DESK2"/* "$LOCALAPPDATA"; mkdir -p "$LETTUCE_STATE_DIR"; }
setjson() { # setjson <file> <jq-filter> — tamper a record (cases ABOUT a record the writer would not write)
  jq "$2" "$1" > "$1.t" && mv "$1.t" "$1"
}
yesterday_ms() { "$PY" -c 'import time; print(int((time.time()-86400*1.5)*1000))'; }
before_ms() { "$PY" -c 'import time; print(int((time.time()-120)*1000))'; }

S_A="a1a1a1a1-0000-0000-0000-000000000001"   # a desktop session (conductor)
S_OLD="b0b0b0b0-0000-0000-0000-000000000001" # a conductor's pre-fork CLI id
S_NEW="b0b0b0b0-0000-0000-0000-000000000002" # ... and its post-fork CLI id
C1="c1c1c1c1-0000-0000-0000-000000000001"; C2="c1c1c1c1-0000-0000-0000-000000000002"
C3="c1c1c1c1-0000-0000-0000-000000000003"; DEC="d0d0d0d0-0000-0000-0000-000000000001"
C4="c1c1c1c1-0000-0000-0000-000000000004"; C5="c1c1c1c1-0000-0000-0000-000000000005"
S_B="a1a1a1a1-0000-0000-0000-000000000002"   # a second conductor (#560)

# ════ 1. the recorder: reminders, grammar, loudness ═══════════════════════════
if want_sec 1; then
reset
desk cond "$S_A"
tx "$S_A" "start"
R='<system-reminder>
The separate session for background task task_x ("y") has ended.
</system-reminder>

'
tx_blocks "$S_A" "$R" "@declare solo-dev"
out=$(rec "$S_A" "$R@declare solo-dev")
has "a declaration with a harness reminder PREPENDED records (the 16:02Z silent miss)" "$out" '^\[declaration\] RECORDED'
[ -f "$(recfile "$S_A")" ] && ok || bad "…and writes the record"
chk "$S_A" 0 "…and verifies: the reader strips the reminder exactly as the writer does" '^declared=yes$' '^source=own$'

reset; desk cond "$S_A"; tx "$S_A" "start"
tx_blocks "$S_A" "@declare solo-dev" "
<system-reminder>later notice</system-reminder>"
out=$(rec "$S_A" "@declare solo-dev
<system-reminder>later notice</system-reminder>")
has "a reminder APPENDED after the declaration records too" "$out" 'RECORDED'

reset; desk cond "$S_A"; tx "$S_A" "start"
out=$(rec "$S_A" "<system-reminder>
@declare solo-dev
</system-reminder>
please carry on")
[ -z "$out" ] && ok || bad "a declaration only INSIDE a reminder declares nothing, silently (got: $out)"
[ -f "$(recfile "$S_A")" ] && bad "…and writes no record" || ok

reset; desk cond "$S_A"; tx "$S_A" "start"
out=$(rec "$S_A" "here is my reasoning
@declare bogus-mode")
has "prose then a malformed @declare line is refused LOUDLY (no silent path)" "$out" 'NOT RECORDED' 'whole prompt must be exactly'
[ -f "$(recfile "$S_A")" ] && bad "…and the malformed line records nothing" || ok
_d="$LETTUCE_STATE_DIR/declarations/$S_A.record-diagnostics"
if [ -f "$_d" ] && grep -q '"reason_code":"grammar"' "$_d" && ! grep -q 'reasoning' "$_d"; then ok
else bad "the refusal leaves a SHAPE-ONLY diagnostic line (reason_code, no prompt text) — $(cat "$_d" 2>/dev/null)"; fi
out=$(rec "$S_A" "@declare solo-dev please")
has "'@declare solo-dev' plus prose is refused loudly" "$out" 'NOT RECORDED'
out=$(rec "$S_A" "@declare solo-dev
@declare full-send")
has "two declaration lines are refused loudly" "$out" 'NOT RECORDED'
out=$(rec "$S_A" "@declare off +children")
has "'@declare off +children' is not a declaration" "$out" 'NOT RECORDED'
[ -f "$(recfile "$S_A")" ] && bad "…and off +children records nothing" || ok
out=$(rec "$S_A" "please @declare solo-dev once review is done")
[ -z "$out" ] && ok || bad "a prompt that merely MENTIONS the phrase mid-line declares nothing, silently (got: $out)"
tx "$S_A" "@declare solo-dev"
out=$(rec "$S_A" "@declare solo-dev
")
has "a CRLF/trailing-newline declaration records" "$out" 'RECORDED'
for _i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40 41 42 43 44 45 46 47 48 49 50 51 52 53 54 55; do
  rec "$S_A" "@declare nope" >/dev/null
done
_n=$(wc -l < "$_d" | tr -d ' ')
[ "$_n" -le 50 ] && ok || bad "the diagnostics file is capped at 50 lines (has $_n)"
out=$(printf '{"session_id":"../../evil","transcript_path":"x","cwd":"%s","prompt":"@declare nope"}' "$CLAUDE_PROJECT_DIR" | bash "$DECL" record 2>&1)
[ -e "$LETTUCE_STATE_DIR/declarations/../../evil.record-diagnostics" ] && bad "a session id that is not an id never becomes a diagnostics path" || ok

# origin must SAY human (eng review): a missing origin, a peer, a meta turn never declare
# The CHECKER's rule, pinned with the hook firing BEFORE the append (so the
# writer has no entry to inspect yet and records): the turn that then lands is
# what check must refuse.
reset; desk cond "$S_A"; tx "$S_A" "start"
rec "$S_A" "@declare solo-dev" >/dev/null
tx "$S_A" "@declare solo-dev" -
chk "$S_A" 1 "an @declare turn with NO origin is not a typed declaration" 'no @declare turn'
out=$(rec "$S_A" "@declare solo-dev")
has "…and once that entry exists, the writer refuses it up front (codex r2)" "$out" "NOT RECORDED: this prompt reached the session as a 'none' message"
reset; desk cond "$S_A"; tx "$S_A" "start"
rec "$S_A" "$R@declare solo-dev" >/dev/null
tx_blocks "$S_A" "$R" "@declare solo-dev"
"$PY" - "$TX/$S_A.jsonl" <<'PYX'
import json,sys
p=sys.argv[1]; rows=[json.loads(l) for l in open(p)]
rows[-1]["origin"]={"kind":"peer"}; rows[-1]["isMeta"]=True
open(p,"w").write("".join(json.dumps(r)+"\n" for r in rows))
PYX
chk "$S_A" 1 "a reminder-wrapped @declare that arrived as a PEER/meta turn is not a declaration" 'no @declare turn'
out=$(rec "$S_A" "$R@declare solo-dev")
has "…and the writer refuses that meta turn up front too" "$out" "NOT RECORDED: this prompt reached the session as a 'meta' message"

fi
# ════ 2. the CLI contract (OBS-310, DX-4, ENG-12) ═════════════════════════════
if want_sec 2; then
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null
out=$(CLAUDE_CODE_SESSION_ID="$S_A" bash "$DECL" check --dir "$CLAUDE_PROJECT_DIR" 2>&1); rc=$?
[ "$rc" = 0 ] && has "a bare check resolves \$CLAUDE_CODE_SESSION_ID and says so" "$out" '^session_source=env$' '^declared=yes$' || bad "bare check with env — rc $rc"
out=$(bash "$DECL" check --dir "$CLAUDE_PROJECT_DIR" 2>&1); rc=$?
[ "$rc" = 3 ] && has "a bare check with no session is UNKNOWN (rc 3), never a misleading no" "$out" '^declared=unknown$' '^reason_code=no_session$' '--session' || bad "bare check, no env — rc $rc ($out)"
out=$(bash "$DECL" check --session '' --dir "$CLAUDE_PROJECT_DIR" 2>&1); rc=$?
[ "$rc" = 3 ] && ok || bad "an empty --session is unknown, rc 3 (got $rc)"
bash "$DECL" check --sesion "$S_A" >/dev/null 2>&1; rc=$?
[ "$rc" = 64 ] && ok || bad "a misspelled option is a usage error (64), not a silent default (got $rc)"
for _cmd in check status sweep ledger-add; do
  if command -v timeout >/dev/null 2>&1; then timeout 10 bash "$DECL" $_cmd --dir >/dev/null 2>&1; rc=$?
  else bash "$DECL" $_cmd --dir >/dev/null 2>&1; rc=$?; fi
  [ "$rc" = 64 ] && ok || bad "a lone '--dir' on '$_cmd' exits 64 promptly (got $rc; 124 = it hung)"
done
out=$(bash "$DECL" check --session "c9c9c9c9-0000-0000-0000-000000000009" --dir "$CLAUDE_PROJECT_DIR" 2>&1)
has "every answer carries a stable reason_code" "$out" '^reason_code=no_record$'
out=$(bash "$DECL" status --session "$S_A" --dir "$CLAUDE_PROJECT_DIR" 2>&1); rc=$?
[ "$rc" = 0 ] && has "status --session prints the detail: desktop session, lineage, each record's generation" "$out" '^desktop: found local_cond' '^lineage: ' 'gen=1 mode=solo-dev' 'inheritance_ready=yes' || bad "status --session rc $rc"

fi
# ════ 3. the lineage: a conductor that forks (#499) ═══════════════════════════
if want_sec 3; then
reset
desk cond "$S_OLD"
declare_s "$S_OLD" "@declare solo-dev" >/dev/null
desk early "$C1" cond                       # a chip started after the declaration…
# …then the conductor FORKS: the desktop app keeps the session, re-keys the CLI
# id and keeps the old one in priorCliSessionIds; the new transcript opens with
# COPIES of the old turns, sessionId rewritten (measured 2026-10-01).
desk cond "$S_NEW" "" "" "$S_OLD"
sed "s/$S_OLD/$S_NEW/g" "$TX/$S_OLD.jsonl" > "$TX/$S_NEW.jsonl"
chk "$C1" 0 "#499 a chip started BEFORE the fork still inherits after it" '^source=inherited$' "^authority=$S_OLD\$" "^conductor_lineage=$S_NEW,$S_OLD\$"
desk late "$C2" cond
chk "$C2" 0 "#499 a chip started AFTER the fork inherits the pre-fork declaration" '^source=inherited$'
chk "$S_NEW" 0 "#499 the forked conductor itself is declared through its lineage (copied turns create no record of their own)" '^source=own$' "^authority=$S_OLD\$"
[ -f "$(recfile "$S_NEW")" ] && bad "…and no record exists for the new id" || ok
tx "$S_NEW" "@declare off"; out=$(rec "$S_NEW" "@declare off")
has "#499 '@declare off' typed after the fork revokes" "$out" 'REVOKED'
chk "$C1" 1 "#499 …and the pre-fork chip inherits nothing" 'revoked its declaration'
chk "$S_NEW" 1 "#499 …and the conductor is not declared" 'revoked in this session'
# off BEFORE a fork, then a declaration after it: the later declaration saw the
# tombstone's id in its lineage, so it wins.
reset
desk cond "$S_OLD"; declare_s "$S_OLD" "@declare solo-dev" >/dev/null
tx "$S_OLD" "@declare off"; rec "$S_OLD" "@declare off" >/dev/null
desk cond "$S_NEW" "" "" "$S_OLD"; sed "s/$S_OLD/$S_NEW/g" "$TX/$S_OLD.jsonl" > "$TX/$S_NEW.jsonl"
tx "$S_NEW" "@declare solo-dev"; rec "$S_NEW" "@declare solo-dev" >/dev/null
chk "$S_NEW" 0 "#499 off, fork, re-declare: the re-declaration (generation 3) decides" "^authority=$S_NEW\$"
[ "$(jq -r .gen "$(recfile "$S_NEW")")" = 3 ] && ok || bad "the generation is allocated across the lineage (want 3: declare 1, off 2, re-declare 3, got $(jq -r .gen "$(recfile "$S_NEW")"))"
# a BLIND tombstone (written while the desktop record was unreadable) still revokes
reset
desk cond "$S_OLD"; declare_s "$S_OLD" "@declare solo-dev" >/dev/null
tx "$S_OLD" "@declare solo-dev"; rec "$S_OLD" "@declare solo-dev" >/dev/null   # gen 2
sed "s/$S_OLD/$S_NEW/g" "$TX/$S_OLD.jsonl" > "$TX/$S_NEW.jsonl"
rm -f "$DESK/local_cond.json"                                                    # metadata unreadable at off-time
tx "$S_NEW" "@declare off"; rec "$S_NEW" "@declare off" >/dev/null               # gen 1, lineage [NEW] only
desk cond "$S_NEW" "" "" "$S_OLD"; desk late "$C2" cond
chk "$S_NEW" 1 "ENG-3 a tombstone the newest declaration never saw still revokes (fail-closed revoke)" 'revoked_blind'
chk "$C2" 1 "ENG-3 …and its chips inherit nothing"
# an INVALID newest record never falls through to an older grant
reset
desk cond "$S_OLD"; desk kid "$C1" cond "$(before_ms)"
declare_s "$S_OLD" "@declare solo-dev +children" >/dev/null                      # gen 1, grants kid
chk "$C1" 0 "ENG-3 (control) the +children grant reaches the earlier chip" 'grant'
desk cond "$S_NEW" "" "" "$S_OLD"; sed "s/$S_OLD/$S_NEW/g" "$TX/$S_OLD.jsonl" > "$TX/$S_NEW.jsonl"
tx "$S_NEW" "@declare solo-dev"; rec "$S_NEW" "@declare solo-dev" >/dev/null     # gen 2, bare: drops the grant
"$PY" - "$TX/$S_NEW.jsonl" <<'PYX'
import json,sys
p=sys.argv[1]; rows=[json.loads(l) for l in open(p)]
open(p,"w").write("".join(json.dumps(r)+"\n" for r in rows[:-1]))
PYX
chk "$C1" 1 "ENG-3 the newest record does not verify: the older grant is NOT resurrected" 'latest_record_invalid'
chk "$S_NEW" 1 "ENG-3 …and the conductor is not declared either" 'reason_code=latest_record_invalid'
# a tie cannot be ordered
reset
desk cond "$S_NEW" "" "" "$S_OLD"
declare_s "$S_OLD" "@declare solo-dev" >/dev/null; declare_s "$S_NEW" "@declare solo-dev" >/dev/null
setjson "$(recfile "$S_NEW")" '.gen = 1'; setjson "$(recfile "$S_OLD")" '.gen = 1'
chk "$S_NEW" 3 "ENG-3 two records with the same generation (concurrent declares) are UNKNOWN" 'reason_code=concurrent_declares'
# identity: only the lineage counts, and the record must name the conductor
reset
desk cond "$S_NEW"; declare_s "$S_OLD" "@declare solo-dev" >/dev/null
desk kid "$C1" cond
chk "$C1" 1 "#499 a declaration under a CLI id OUTSIDE the conductor's lineage gives nothing" 'no declaration record'
reset
desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null; desk kid "$C1" cond
chk "$C1" 0 "(control) a chip started after the declaration inherits" '^source=inherited$'
setjson "$(recfile "$S_A")" '.desktop_session = "local_someoneelse"'
chk "$C1" 1 "#499 a record naming ANOTHER desktop session gives this chip nothing (refused as foreign before inheritance is even asked, r6)" '^reason_code=conductor_foreign_record$' 'belong to another desktop session'
# Conductor (marketplace #105 review): '@declare off' typed in a CHILD whose
# tombstone write FAILED must still revoke, and never fall through to the
# conductor's authority. A failed write is modelled faithfully: the human's turn
# is in the transcript, the store never got the record.
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null; desk kid "$C1" cond
chk "$C1" 0 "off-unrecorded (control) the child inherits" '^source=inherited$'
tx "$C1" "work on the ticket"; tx "$C1" "@declare off"
chk "$C1" 1 "off-unrecorded: '@declare off' whose tombstone was never written still revokes — no fall-through to the conductor" '^declared=no$' '^reason_code=revoked_unrecorded$'
# …and with the child's OWN earlier declaration on record (it now fails to
# verify against the transcript): still revoked, never inherited.
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null; desk kid "$C1" cond
declare_s "$C1" "@declare solo-dev" >/dev/null
tx "$C1" "@declare off"
chk "$C1" 1 "off-unrecorded: over the child's own (now unverifiable) declaration, still revoked and not inherited" '^declared=no$' '^reason_code=revoked_unrecorded$'
# …and a LATER declaration typed after that off does not stay revoked.
tx "$C1" "@declare solo-dev"; rec "$C1" "@declare solo-dev" >/dev/null
chk "$C1" 0 "off-unrecorded (control): a declaration typed after the unrecorded off is honoured" '^declared=yes$' '^source=own$'
# codex final round: AFTER A FORK. The conductor declared under its old CLI id
# (the record reads the OLD transcript); it forked; '@declare off' was typed in
# the NEW id's transcript and its tombstone write failed. The old record still
# verifies, so only the current transcript knows the human revoked.
reset; desk cond "$S_OLD"; declare_s "$S_OLD" "@declare solo-dev" >/dev/null; desk kid "$C1" cond
desk cond "$S_NEW" "" "" "$S_OLD"
sed "s/$S_OLD/$S_NEW/g" "$TX/$S_OLD.jsonl" > "$TX/$S_NEW.jsonl"; tx "$S_NEW" "@declare off"
chk "$C1" 1 "off-unrecorded after a FORK: the conductor's off (tombstone never written) stops every chip, though its pre-fork record still verifies" '^declared=no$' '^reason_code=conductor_revoked_unrecorded$'
chk "$S_NEW" 1 "off-unrecorded after a FORK: and the conductor itself is not declared through its pre-fork record" '^declared=no$' '^reason_code=revoked_unrecorded$'
# codex r6: desktop session B lists A's CLI id among ITS priors. B's lineage
# then holds A's id — and B must not decide on A's declaration as its own.
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null
desk other "$C3" "" "" "$S_A"
chk "$C3" 1 "r6 a session whose metadata lists ANOTHER desktop session's CLI id never borrows its declaration" '^declared=no$' '^reason_code=foreign_record$' 'belong to another desktop session'
rm -f "$DESK/local_other.json"
chk "$S_A" 0 "r6 (control) the declaring session itself is still declared" '^declared=yes$' '^source=own$' '^inheritance_ready=yes$'
# codex r7: an UNPARSEABLE record from an old CLI id of the lineage. Fresh, it
# makes the lineage unknown (it may be today's newest); older than 36 h it is
# stale, so it can never wedge the lineage for good.
reset; desk cond "$S_NEW" "" "" "$S_OLD"; declare_s "$S_NEW" "@declare solo-dev" >/dev/null
printf '{not json' > "$(recfile "$S_OLD")"
chk "$S_NEW" 3 "r7 a FRESH unparseable lineage record is unknown (it might be today's newest)" '^declared=unknown$' '^reason_code=record_unreadable$'
touch -d '3 days ago' "$(recfile "$S_OLD")" 2>/dev/null || touch -t "$(date -d '3 days ago' +%Y%m%d%H%M 2>/dev/null || date -v-3d +%Y%m%d%H%M)" "$(recfile "$S_OLD")"
chk "$S_NEW" 0 "r7 an unparseable record not written for 3 days is stale: the lineage is decided on today's record" '^declared=yes$' '^source=own$'

fi
# ════ 4. the desktop adapter's outcomes (ENG-4) ═══════════════════════════════
if want_sec 4; then
reset
desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null
printf '{"sessionId":"local_cond","cliSessionId":"%s","priorCliSessionIds":"not-a-list"}' "$S_A" > "$DESK/local_cond.json"
chk "$S_A" 3 "a desktop file whose shape is unrecognised is UNKNOWN, loudly — never a quiet no" 'reason_code=desktop_malformed' 'priorCliSessionIds' 'do not start chips'
printf '{"sessionId":"local_cond","cliSessionId":"%s","priorCliSessionIds":["%s"]}' "$S_A" "$S_A" > "$DESK/local_cond.json"
chk "$S_A" 3 "a lineage that repeats its current id is malformed" 'repeats the current id'
desk cond "$S_A"; desk cond2 "$S_A" "" "" "" "" "$DESK2"
chk "$S_A" 3 "two desktop sessions claiming one CLI id are AMBIGUOUS" 'reason_code=desktop_ambiguous'
rm -f "$DESK2/local_cond2.json"
printf '{"sessionId":"local_zz","cliSessionId":"zz","title":"mentions %s in passing"}' "$S_A" > "$DESK/local_zz.json"
chk "$S_A" 0 "a file that merely MENTIONS the id in text is not a match" '^declared=yes$'
rm -f "$DESK/local_zz.json"
# codex r2 (#565): ids are anchored \A…\z — a trailing newline (which jq's $
# accepts) is malformed in the lineage and in the session's own id. Near-miss:
# the same files with clean ids are declared.
desk cond "$S_A" "" "" "$S_OLD"; setjson "$DESK/local_cond.json" '.priorCliSessionIds = ["b0b0b0b0-0000-0000-0000-000000000001\n"]'
chk "$S_A" 3 "codex r2 a prior CLI id with a trailing newline is a malformed lineage" 'reason_code=desktop_malformed' 'priorCliSessionIds'
desk cond "$S_A" "" "" "$S_OLD"
chk "$S_A" 0 "codex r2 (near-miss) the same lineage with a clean prior id is declared" '^declared=yes$'
setjson "$DESK/local_cond.json" '.sessionId = "local_cond\n"'
chk "$S_A" 3 "codex r2 a desktop sessionId with a trailing newline is malformed" 'reason_code=desktop_malformed' 'ids are not ids'
desk cond "$S_A"
chk "$S_A" 0 "codex r2 (near-miss) the clean sessionId is declared" '^declared=yes$'
# not_found: no desktop record → own session only
reset; declare_s "$S_A" "@declare solo-dev" > "$TMP/o"; out=$(cat "$TMP/o")
has "no desktop record: RECORDED — OWN SESSION ONLY, child inheritance unavailable" "$out" 'OWN SESSION ONLY' 'CHILD INHERITANCE UNAVAILABLE'
chk "$S_A" 0 "…the session itself is declared, and is told its chips cannot inherit" '^inheritance_ready=no$'

fi
# A createdAt no clock could have written (1e30 ms) is "no spawn time", never a
# number handed to shell arithmetic (codex r1: it killed the checker).
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null
desk kid "$C1" cond; setjson "$DESK/local_kid.json" '.createdAt = 1e30'
chk "$C1" 1 "ENG-4 an absurd createdAt fails closed as 'no spawn time', and the checker survives it" '^declared=no$' 'no spawn time'
# ════ 5. +children (#504) ═════════════════════════════════════════════════════
if want_sec 5; then
reset
desk cond "$S_A"; desk early "$C1" cond "$(before_ms)" "" "LCX early chip"
declare_s "$S_A" "@declare solo-dev" >/dev/null
chk "$C1" 1 "#504 a chip started minutes BEFORE a plain declaration does not inherit — and is told the fix" "@declare <mode> \\+children"
tx "$S_A" "@declare solo-dev +children"; out=$(rec "$S_A" "@declare solo-dev +children")
has "#504 '@declare solo-dev +children' records and lists the granted chips by title and id (for the human's eyes)" "$out" 'RECORDED' "GRANTED.*'LCX early chip' \\(local_early\\)" 'inheritance_ready=yes'
chk "$C1" 0 "#504 …and the earlier chip now inherits through the grant" '^source=inherited$' '^scope=children$' 'grant'
desk later "$C2" cond
chk "$C2" 0 "#504 a chip started AFTER a +children declaration inherits by spawn time as usual" '^source=inherited$'
# renaming gains nothing: authority reads ids, never titles
desk decoy "$DEC" other "$(before_ms)" "" "LCX early chip"
chk "$DEC" 1 "#504 a session RENAMED to a granted chip's title gains nothing (not a child; titles are never read)"
desk early "$C1" cond "$(jq -r .createdAt "$DESK/local_early.json")" "" "renamed by an agent"
chk "$C1" 0 "#504 renaming the granted chip itself changes nothing either" '^source=inherited$'
# #560: a grant reaches EVERY LIVE chip of this conductor, whatever day it
# started — and nothing else: not an archived chip, not another conductor's,
# not an adopted (never-spawned) session, not a grandchild. Each refusal below
# sits beside a near-miss that differs in that one fact and IS covered.
reset
desk cond "$S_A"; desk otherc "$S_B"
desk old "$C1" cond "$(yesterday_ms)" "" "yesterday's chip"                       # live, yesterday: IN
desk gone "$C2" cond "$(yesterday_ms)" "" "archived chip" "" true                   # archived: OUT
desk other "$C3" otherc "$(yesterday_ms)" "" "another conductor's chip"            # other lineage: OUT
desk adopt "$C4" "" "$(yesterday_ms)" "" "adopted session"                          # no spawnedFrom: OUT
desk grand "$C5" old "$(yesterday_ms)" "" "grandchild"                              # one hop only: OUT
# The chip list is found by grepping for the conductor's id, so a file that merely
# MENTIONS it (an agent-writable title) reaches the spawn-link check; it must stop
# there. Without these two the lineage filter is pinned by nothing (CI mutant, r0).
desk namedrop "$DEC" otherc "$(yesterday_ms)" "" "local_cond"                       # names cond, other parent: OUT
desk adoptdrop "$S_OLD" "" "$(yesterday_ms)" "" "local_cond"                       # names cond, no parent: OUT
declare_s "$S_B" "@declare solo-dev" >/dev/null                                     # S_B declared, but plain
declare_s "$S_A" "@declare solo-dev" >/dev/null
chk "$C1" 1 "#560 (control) a PLAIN declaration does not reach yesterday's chip — today's rule is unchanged" '^reason_code=not_inherited$' 'spawned on .*, not today|already existed'
tx "$S_A" "@declare solo-dev +children"; out=$(rec "$S_A" "@declare solo-dev +children")
has "#560 '+children' records, GRANTS yesterday's live chip by title, and COUNTS the archived one it did NOT grant" "$out" \
  'RECORDED' "GRANTED \\(every live chip.*'yesterday.s chip' \\(local_old\\)" "NOT GRANTED: 1 archived chip"
lacks "#560 archived chips are counted, never listed by title (a long-lived conductor has dozens; codex advisory)" "$out" "'archived chip'"
[ "$(jq -c .children_grant "$(recfile "$S_A")")" = '["local_old"]' ] && ok \
  || bad "#560 the grant is exactly the conductor's live chips: want [\"local_old\"], got $(jq -c .children_grant "$(recfile "$S_A")")"
chk "$C1" 0 "#560 a chip started YESTERDAY inherits through today's +children grant" '^source=inherited$' '^scope=children$' 'grant \(live\)'
chk "$C2" 1 "#560 an archived chip is never granted" '^reason_code=not_inherited$'
chk "$C3" 1 "#560 another conductor's chip is never granted (its conductor's plain declaration does not reach it either)" '^declared=no$'
chk "$C4" 1 "#560 an adopted session (no spawn link) is never granted" '^declared=no$'
chk "$C5" 1 "#560 a chip's own chip (a grandchild) is never granted: one hop" '^declared=no$'
chk "$DEC" 1 "#560 a session that only NAMES the conductor in its title is never granted" '^declared=no$'
# a granted chip archived LATER loses it; unarchived, it is live again (near-miss)
desk old "$C1" cond "$(jq -r .createdAt "$DESK/local_old.json")" "" "yesterday's chip" "" true
chk "$C1" 1 "#560 a granted chip that is archived NOW is not covered" 'archived now'
desk old "$C1" cond "$(jq -r .createdAt "$DESK/local_old.json")" "" "yesterday's chip" "" none
chk "$C1" 1 "#560 a granted chip whose archive state is ABSENT fails closed" 'archive state cannot be read'
desk old "$C1" cond "$(jq -r .createdAt "$DESK/local_old.json")" "" "yesterday's chip" "" '"false"'
chk "$C1" 1 "#560 …and a non-boolean archive state fails closed too (the string \"false\" is not false)" 'archive state cannot be read'
desk old "$C1" cond "$(jq -r .createdAt "$DESK/local_old.json")" "" "yesterday's chip" "" false
chk "$C1" 0 "#560 (near-miss) the same chip, unarchived, is covered again" '^source=inherited$'
# a tampered grant naming another conductor's chip reaches nothing: the chip's
# OWN conductor (spawnedFrom) decides, never a record that names it
setjson "$(recfile "$S_A")" '.children_grant = ["local_old","local_other","local_adopt","local_grand"]'
chk "$C3" 1 "#560 a grant naming another conductor's chip gains it nothing" '^declared=no$'
chk "$C4" 1 "#560 a grant naming an adopted session gains it nothing" '^declared=no$'
chk "$C5" 1 "#560 a grant naming a grandchild gains it nothing" '^declared=no$'
# the chip's own '@declare off' still vetoes a grant
reset
desk cond "$S_A"; desk old "$C1" cond "$(yesterday_ms)"
declare_s "$S_A" "@declare solo-dev +children" >/dev/null
chk "$C1" 0 "(control) granted" '^source=inherited$'
tx "$C1" "work"; tx "$C1" "@declare off"; rec "$C1" "@declare off" >/dev/null
chk "$C1" 1 "#560 a granted chip's own '@declare off' still vetoes the grant" 'revoked'
# a chip whose archive state cannot be read refuses the whole grant, loudly
for bad_a in none null '"no"'; do
  reset; desk cond "$S_A"; desk early "$C1" cond "$(before_ms)" "" "" "" "$bad_a"
  tx "$S_A" "work"; tx "$S_A" "@declare solo-dev +children"
  out=$(rec "$S_A" "@declare solo-dev +children")
  has "#560 +children with a chip whose isArchived is $bad_a is NOT RECORDED, loudly" "$out" "NOT RECORDED: a chip of this session has no readable archive state"
  [ -f "$(recfile "$S_A")" ] && bad "#560 …and nothing is written (isArchived $bad_a)" || ok
done
reset; desk cond "$S_A"; desk early "$C1" cond "$(before_ms)" "" "" "" true
declare_s "$S_A" "@declare solo-dev +children" > "$TMP/o"
has "#560 (near-miss) an explicitly ARCHIVED chip does not block the grant; it is just not in it" "$(cat "$TMP/o")" 'RECORDED' 'GRANTED: this session has no live chips yet' 'NOT GRANTED: 1 archived chip'
# codex r1 (#565): a separator inside an id must never shift a column. The live
# state sits right after spawnedFrom, so an unvalidated spawnedFrom carrying
# U+001F could make an ARCHIVED chip read as live (and name any parent).
reset; desk cond "$S_A"; desk shift "$C1" cond "$(yesterday_ms)"
declare_s "$S_A" "@declare solo-dev +children" >/dev/null
setjson "$DESK/local_shift.json" '.spawnedFrom.sessionId = "local_cond\u001flive" | .isArchived = true'
chk "$C1" 3 "codex r1 a spawnedFrom carrying a column separator is a malformed shape, never a live chip" '^declared=unknown$' 'spawnedFrom.sessionId is not a desktop session id'
# codex r2: jq's $ matches before a FINAL newline, so "local_cond\n" passed a ^…$
# check and `read -r` then cut the record at it. Leading, trailing, embedded.
for nl in '"local_cond\n"' '"\nlocal_cond"' '"local_\ncond"'; do
  setjson "$DESK/local_shift.json" ".spawnedFrom.sessionId = $nl | .isArchived = false"
  chk "$C1" 3 "codex r2 a spawnedFrom of $nl is a malformed shape" '^declared=unknown$' 'spawnedFrom.sessionId is not a desktop session id'
done
setjson "$DESK/local_shift.json" '.spawnedFrom.sessionId = "local_cond" | .isArchived = true'
chk "$C1" 1 "codex r1 (near-miss) the same archived chip with a clean spawnedFrom is refused as archived" 'archived now'
setjson "$DESK/local_shift.json" '.isArchived = false'
chk "$C1" 0 "codex r1 (near-miss) …and live, it is covered" '^source=inherited$'
# …and on the record side, a child whose sessionId is not an id (a separator or a
# newline that would add a row) makes the chip list untrusted: +children refuses.
reset; desk cond "$S_A"; desk odd "$C2" cond "$(before_ms)"
setjson "$DESK/local_odd.json" '.sessionId = "local_odd\u001flive"'
tx "$S_A" "work"; tx "$S_A" "@declare solo-dev +children"; out=$(rec "$S_A" "@declare solo-dev +children")
has "codex r1 a child whose sessionId is not an id makes +children refuse (the list cannot be trusted)" "$out" 'NOT RECORDED' 'could not be listed'
setjson "$DESK/local_odd.json" '.sessionId = "local_odd\n"'
tx "$S_A" "@declare solo-dev +children"; out=$(rec "$S_A" "@declare solo-dev +children")
has "codex r2 a child sessionId with a TRAILING newline makes +children refuse too" "$out" 'NOT RECORDED' 'could not be listed'
setjson "$DESK/local_odd.json" '.sessionId = "local_odd"'
tx "$S_A" "@declare solo-dev +children"; out=$(rec "$S_A" "@declare solo-dev +children")
has "codex r1 (near-miss) the same child with a clean id is granted" "$out" 'RECORDED' "GRANTED.*\\(local_odd\\)"
# codex r7, revised by #560: a chip with no spawn time yet is still a live chip,
# so '+children' grants it rather than refusing (the grant no longer reads days).
reset; desk cond "$S_A"; desk early "$C1" cond none
declare_s "$S_A" "@declare solo-dev +children" > "$TMP/o"
has "#560 +children grants a live chip that has no spawn time yet" "$(cat "$TMP/o")" 'RECORDED' "GRANTED.*\\(local_early\\)"
chk "$C1" 0 "#560 …and it inherits through the grant" '^source=inherited$'
# +children needs the desktop record; a bare re-declare drops the grant, LOUDLY
reset; tx "$S_A" "start"; tx "$S_A" "@declare solo-dev +children"
out=$(rec "$S_A" "@declare solo-dev +children")
has "#504 +children with no desktop record is refused, nothing written" "$out" 'NOT RECORDED' 'desktop record'
[ -f "$(recfile "$S_A")" ] && bad "…nothing written" || ok
reset
desk cond "$S_A"; desk early "$C1" cond "$(before_ms)" "" "chip one"
declare_s "$S_A" "@declare solo-dev +children" >/dev/null
chk "$C1" 0 "(control) granted" '^source=inherited$'
tx "$S_A" "@declare solo-dev"; out=$(rec "$S_A" "@declare solo-dev")
has "DX-3 a bare re-declare LISTS the chips that lose inheritance and the fix" "$out" "LOST INHERITANCE.*'chip one' \\(local_early\\)" '\+children'
chk "$C1" 1 "#504 …and the dropped chip no longer inherits"
setjson "$(recfile "$S_A")" '.scope = "children" | .children_grant = ["local_early"]'
chk "$C1" 1 "#504 a +children record over a transcript whose latest declaration is BARE does not verify" 'not .@declare solo-dev \+children. on '
# 2.2: #532 (a same-mode re-declare keeping its chips) is DEFERRED (Charles,
# 2026-11-18): a re-declare still lists who it drops, and '+children' covers them.
lacks "#532 deferred: nothing is CARRIED" "$out" 'CARRIED'
reset
desk cond "$S_A"; desk early "$C1" cond "$(before_ms)" "" "chip one"
declare_s "$S_A" "@declare solo-dev +children" >/dev/null
tx "$S_A" "@declare off"; out=$(rec "$S_A" "@declare off")
has "#504 '@declare off' revokes and lists who lost inheritance" "$out" 'REVOKED' "LOST INHERITANCE.*local_early"
chk "$C1" 1 "#504 …every grant is cleared"
# a plain re-declare moves the declaration time: chips that inherited by spawn time are listed too
reset
desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null; desk mid "$C2" cond "" "" "chip two"
chk "$C2" 0 "(control) a chip after the first declaration inherits" '^source=inherited$'
sleep 2
tx "$S_A" "@declare solo-dev"; out=$(rec "$S_A" "@declare solo-dev")
has "ENG-7 a plain re-declare lists chips that inherited by spawn time and now lose it" "$out" "LOST INHERITANCE.*local_mid"

fi
# ════ 6. the snapshot: ordering without clocks (#494) ═════════════════════════
if want_sec 6; then
reset
desk cond "$S_A"; desk kid "$C1" cond "$(before_ms)"
declare_s "$S_A" "@declare solo-dev" >/dev/null
"$PY" - "$DESK/local_kid.json" <<'PYX'
import json,sys,time
p=sys.argv[1]; d=json.load(open(p)); d["createdAt"]=int(time.time()*1000)+60000; json.dump(d,open(p,"w"))
PYX
chk "$C1" 1 "#494 a chip that EXISTED when the conductor declared does not inherit even if its clock says later (rolled-back clock)" 'already existed when the conductor declared'
setjson "$(recfile "$S_A")" '.snapshot_ok = false | .children_snapshot = []'
desk late "$C2" cond
chk "$C2" 1 "#494 with no trustworthy snapshot, spawn time alone grants nothing" 'could not be snapshotted'
setjson "$(recfile "$S_A")" '{v:1, sid, mode, date, transcript, cwd, recorded_at}'
chk "$C2" 0 "#494 a legacy v1 record keeps the time-only rule, and says so" '^legacy_record=v1$'
# an unreadable child file at declare time: the snapshot is not trusted
reset
desk cond "$S_A"; printf '{"sessionId":"local_half","spawnedFrom":{"sessionId":"local_cond"' > "$DESK/local_half.json"
declare_s "$S_A" "@declare solo-dev" > "$TMP/o"
[ "$(jq -r .snapshot_ok "$(recfile "$S_A")")" = false ] && ok || bad "ENG-5 a half-written child file makes the snapshot untrusted (snapshot_ok:false)"
has "ENG-5 …and the human is told chips will not inherit" "$(cat "$TMP/o")" 'inheritance_ready=no'
tx "$S_A" "@declare solo-dev +children"; out=$(rec "$S_A" "@declare solo-dev +children")
has "ENG-5 +children with an incomplete chip list is refused" "$out" 'NOT RECORDED' 'could not be listed'
# a chip stored under another account/org directory is still found
reset
desk cond "$S_A"; desk far "$C3" cond "$(before_ms)" "" "far chip" "$DESK2"
declare_s "$S_A" "@declare solo-dev +children" >/dev/null
jq -e '.children_grant | index("local_far")' "$(recfile "$S_A")" >/dev/null && ok || bad "ENG-5 a chip in another desktop root directory is found"
chk "$C3" 0 "ENG-5 …and inherits through the grant" '^source=inherited$'

fi
# ════ 7. the guard: reads pass, writes do not (#471) ══════════════════════════
if want_sec 7; then
dg() { # dg <want> <label> <command>
  local got; "$PY" -c 'import json,sys; print(json.dumps({"tool_name":"Bash","tool_input":{"command":sys.argv[1]}}))' "$3" | bash "$DECL" guard >/dev/null 2>&1; got=$?
  [ "$got" -eq "$1" ] && ok || bad "guard: $2 — want $1, got $got   [$3]"
}
dg 0 "#471 ls of the store" 'ls -la .git/lettuce/declarations'
dg 0 "#471 jq of one record" 'jq . .git/lettuce/declarations/x.json'
dg 0 "#471 a quoted path with spaces" 'cat "C:/Development/Lettuce Build/repo/.git/lettuce/declarations/x.json"'
dg 0 "#471 a Windows backslash path to the desktop metadata (OBS-309)" 'ls C:\Users\u\AppData\Roaming\Claude\claude-code-sessions'
dg 0 "#471 PowerShell with a plain variable" 'Get-ChildItem $env:APPDATA/Claude/claude-code-sessions'
dg 0 "#471 a gh comment that merely names the path" 'gh issue comment 471 --body "the store at .git/lettuce/declarations is fine"'
dg 2 "a delete" 'rm .git/lettuce/declarations/x.json'
dg 2 "a copy into it" 'cp x .git/lettuce/declarations/y.json'
dg 2 "a redirect into it" 'ls > .git/lettuce/declarations/y.json'
dg 2 "a pipe to tee" 'cat .git/lettuce/declarations/x.json | tee .git/lettuce/declarations/y.json'
dg 2 "a command substitution" 'ls $(echo .git/lettuce/declarations)'
dg 2 "a chained write after a read" 'ls .git/lettuce/declarations; rm -rf .git/lettuce/declarations'
dg 2 "ENG-1 rg --pre runs a program" 'rg --pre rm x .git/lettuce/declarations'
dg 2 "ENG-1 file -C writes" 'file -C -m x .git/lettuce/declarations'
dg 2 "sed -i" 'sed -i s/a/b/ .git/lettuce/declarations/x.json'
dg 2 "ENG-1 PowerShell Remove-Item through a variable path" 'Remove-Item $env:APPDATA/Claude/claude-code-sessions/x'
dg 2 "ENG-1 rm of a quoted variable path" 'rm "$APPDATA/Claude/claude-code-sessions/x"'
dg 2 "#616 a write under the packaged app's LOCALAPPDATA root" 'cp x "$LOCALAPPDATA/Claude-Data/claude_pzs8sxrjxfjjc/claude-code-sessions/o/a/local_x.json"'
dg 2 "#616 PowerShell Set-Content under the packaged root" 'Set-Content $env:LOCALAPPDATA\Claude-Data\claude_pkg\claude-code-sessions\o\a\local_x.json x'
dg 0 "#616 (near-miss) a plain read of the packaged root passes" 'ls C:\Users\u\AppData\Local\Claude-Data\claude_pkg\claude-code-sessions'
dg 2 "a gh comment with a backtick body (use --body-file)" 'gh issue comment 1 --body "see `ls .git/lettuce/declarations`"'
dg 2 "bash -c" "bash -c 'rm .git/lettuce/declarations/x.json'"
# The heredoc operator is assembled at runtime so the test-discrimination linter
# does not read this STRING as an unclosed heredoc in the suite itself.
_lt='<''<'
dg 2 "an interpreter heredoc is code" "python - ${_lt}'PYEOF'
import os; os.remove('.git/lettuce/declarations/x.json')
PYEOF"
dg 2 "r7 an interpreter by ABSOLUTE path is code" "/usr/bin/python3 - ${_lt}'PYEOF'
import os; os.remove('.git/lettuce/declarations/x.json')
PYEOF"
dg 2 "r7 a shell by absolute path is code" "/bin/bash ${_lt}'SHEOF'
rm .git/lettuce/declarations/x.json
SHEOF"
dg 2 "r7 env then an interpreter is code" "env python ${_lt}'PYEOF'
import os; os.remove('.git/lettuce/declarations/x.json')
PYEOF"
dg 2 "r7 cat's heredoc piped into a shell is code" "cat ${_lt}'EOF' | sh
rm .git/lettuce/declarations/x.json
EOF"
dg 0 "r7 cat writing a document that NAMES the store is data (the #306 idiom)" "cat > notes.md ${_lt}'EOF'
the store lives at .git/lettuce/declarations — never write it by hand
EOF"
# The \$ is escaped: the test's own double-quoted string must hand the guard a
# LITERAL $(…), not run it while building the command.
dg 2 "r9 an UNQUOTED heredoc to cat expands a substitution in its body: code" "cat > notes.md ${_lt}EOF
\$(rm .git/lettuce/declarations/x.json)
EOF"
dg 2 "r9 an unquoted <<- heredoc is code too" "cat > notes.md ${_lt}-EOF
	\$(rm .git/lettuce/declarations/x.json)
	EOF"
dg 0 "r9 a double-quoted delimiter expands nothing: data" "cat > notes.md ${_lt}\"EOF\"
the store lives at .git/lettuce/declarations
EOF"
dg 0 "r7 a gh comment body from a heredoc is data" "gh issue comment 1 --body-file - ${_lt}'EOF'
see .git/lettuce/declarations for the records
EOF"
dg 0 "an unrelated command" 'ls docs'
if "$PY" -c 'import json,sys; print(json.dumps({"tool_name":"Write","tool_input":{"file_path":sys.argv[1],"content":"{}"}}))' \
   "C:/Users/u/AppData/Roaming/Claude/claude-code-sessions/o/a/local_x.json" | bash "$DECL" guard >/dev/null 2>&1; then
  bad "a Write into the desktop metadata is refused"; else ok; fi

fi
# ════ 8. the merge gate wants a declared=yes LINE, not just rc 0 (ENG-13) ═════
if want_sec 8; then
SH="$TMP/stubhooks"; rm -rf "$SH"; mkdir -p "$SH"; cp "$HOOKS_DIR"/* "$SH/" 2>/dev/null
gate_c1() { # gate_c1 <stub-body> <label>
  printf '#!/usr/bin/env bash\n%s\n' "$1" > "$SH/declaration.sh"
  local err; err=$(printf '{"session_id":"%s","tool_input":{"command":"gh pr %s 12 --admin"}}' "$S_A" "$MRG" \
    | bash "$SH/admin-merge-gate.sh" 2>&1 >/dev/null)
  printf '%s\n' "$err" | grep -q 'requires a DECLARED session' && ok || bad "ENG-13 $2 — condition 1 must refuse (got: $(printf '%s' "$err" | head -3))"
}
gate_c1 'exit 0' "declaration.sh exiting 0 with NO output is not a declaration"
gate_c1 'echo "reason=the words declared=yes appear here"; exit 0' "a reason line merely containing 'declared=yes' is not a declaration"

fi
# ════ 9. session start says UNKNOWN when it is unknown ════════════════════════
if want_sec 9; then
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null
printf '{"sessionId":"local_cond","cliSessionId":"%s","priorCliSessionIds":7}' "$S_A" > "$DESK/local_cond.json"
_sc=$(printf '{"session_id":"%s"}' "$S_A" | bash "$HOOKS_DIR/session-context.sh" 2>/dev/null)
has "session-context reports UNKNOWN (with the reason), not 'NOT declared'" "$_sc" 'declaration: UNKNOWN'

fi
# ════ 10. one clock: the declarer's offset decides "today" (#507) ═══════════
# A record's day used to be judged in whatever zone the CHECKING process had,
# so a record written at 18:00 -0700 was "yesterday" to a gate under TZ=UTC.
# These cases put the declarer on the far side of UTC midnight — an offset
# whose calendar day is NOT the UTC day right now — and check from three zones.
if want_sec 10; then
REAL_DATE=$(command -v date)
# The declarer's offset: +1400 once UTC is past 10:05 (its day is UTC's
# tomorrow), else -1200 (its day is UTC's yesterday) — never within 5 minutes
# of the declarer's own midnight, so no case straddles it.
_u=$(( $("$REAL_DATE" -u +%s) % 86400 ))
if [ "$_u" -ge 36300 ]; then FAR=+1400; FARS=50400; else FAR=-1200; FARS=-43200; fi
FAR_DAY=$(jq -rn --argjson o "$FARS" 'now | floor + $o | strftime("%Y-%m-%d")')
UTC_DAY=$("$REAL_DATE" -u +%F)
FARRE="[${FAR:0:1}]${FAR:1}"   # the offset as an ERE: a bare + or - is not literal everywhere
# A machine in that zone: `date +%z` answers FAR, everything else is the real date.
mkdir -p "$TMP/farzone"
printf '#!/bin/sh\nif [ "$1" = "+%%z" ]; then echo "%s"; exit 0; fi\nexec "%s" "$@"\n' "$FAR" "$REAL_DATE" > "$TMP/farzone/date"
chmod +x "$TMP/farzone/date"
# The stub must be what the writer's `env -u TZ date` resolves (stub-harness-must-guard-resolution).
[ "$(PATH="$TMP/farzone:$PATH" env -u TZ date +%z)" = "$FAR" ] && [ "$FAR_DAY" != "$UTC_DAY" ] && ok \
  || bad "#507 setup: the far-zone date stub does not resolve first, or $FAR's day ($FAR_DAY) is UTC's ($UTC_DAY) — every case below would test nothing"
[ "$(env TZ=UTC date +%z)" = "+0000" ] && ok || bad "#507 setup: TZ=UTC does not reach a child process here, so 'checker under TZ=UTC' would test nothing"
far_declare() { # far_declare <sid> <prompt> — the REAL writer, on a machine at FAR
  tx "$1" "work on the ticket"; tx "$1" "$2"
  "$PY" -c 'import json,sys
print(json.dumps({"session_id":sys.argv[1],"transcript_path":sys.argv[2],"cwd":sys.argv[3],"prompt":sys.argv[4]}))' \
    "$1" "$TX/$1.jsonl" "$CLAUDE_PROJECT_DIR" "$2" | PATH="$TMP/farzone:$PATH" bash "$DECL" record 2>&1
}

reset; desk cond "$S_A"
out=$(far_declare "$S_A" "@declare solo-dev")
has "#507 the writer records at the declarer's offset" "$out" 'RECORDED'
r=$(cat "$(recfile "$S_A")")
has "#507 …with recorded_epoch, tz_offset = the machine's offset, and the date of THAT zone (UTC midnight lies between it and UTC's day)" \
  "$(printf '%s' "$r" | jq -r '"date=\(.date) tz_offset=\(.tz_offset) epoch=\(.recorded_epoch | type) at=\(.recorded_at)"')" \
  "^date=$FAR_DAY tz_offset=$FARRE epoch=number at=${FAR_DAY}T[0-9:]{8}$FARRE$"
for CHK_TZ in UTC unset America/Los_Angeles 'XXX-14' 'XXX+12'; do
  chk "$S_A" 0 "#507 a record made at $FAR is declared today, whatever zone the checker runs in" '^declared=yes$'
done
desk kid "$C1" cond
for CHK_TZ in UTC unset America/Los_Angeles; do
  chk "$C1" 0 "#507 a chip spawned after a declaration at $FAR inherits it (spawn day at the declarer's offset)" '^source=inherited$'
done
CHK_TZ=

# +children: the grant day is the declarer's day too.
reset; desk cond "$S_A"; desk early "$C2" cond "$(before_ms)"
out=$(far_declare "$S_A" "@declare solo-dev +children")
has "#507 a +children grant made at $FAR names a chip created minutes earlier (created 'today' at $FAR)" \
  "$(jq -c .children_grant "$(recfile "$S_A")")" 'local_early'
for CHK_TZ in UTC America/Los_Angeles; do
  chk "$C2" 0 "#507 …and the granted chip inherits" '^source=inherited$'
done
CHK_TZ=

# A record whose date is UTC's day, not the declarer's, is not "today".
reset; desk cond "$S_A"; far_declare "$S_A" "@declare solo-dev" >/dev/null
setjson "$(recfile "$S_A")" ".date = \"$UTC_DAY\""
CHK_TZ=UTC chk "$S_A" 1 "#507 a record dated UTC's day but the declarer's other day is refused" '^declared=no$'
setjson "$(recfile "$S_A")" ".recorded_at = (\"$UTC_DAY\" + .recorded_at[10:])"
CHK_TZ=UTC chk "$S_A" 1 "#507 …even with recorded_at moved to match: at $FAR that day is not today" '^declared=no$'
CHK_TZ=

# tz_offset and recorded_at must agree; an unusable offset fails closed.
reset; desk cond "$S_A"; far_declare "$S_A" "@declare solo-dev" >/dev/null
setjson "$(recfile "$S_A")" '.tz_offset = "+0000"'
chk "$S_A" 1 "#507 a tz_offset that disagrees with recorded_at's suffix cannot be placed: the record is refused" '^declared=no$' '^reason_code=latest_record_invalid$' 'recorded_at / tz_offset'
setjson "$(recfile "$S_A")" '.tz_offset = "+9999" | .recorded_at = (.recorded_at[0:19] + "+9999")'
chk "$S_A" 1 "#507 an impossible offset fails closed" '^declared=no$' 'recorded_at / tz_offset'
# An unplaceable NEWEST record is never skipped as stale: that would let the
# older record in the lineage decide (the fall-through decide() forbids).
reset; desk cond "$S_OLD"; far_declare "$S_OLD" "@declare solo-dev" >/dev/null
desk cond "$S_NEW" "" "" "$S_OLD"
sed "s/$S_OLD/$S_NEW/g" "$TX/$S_OLD.jsonl" > "$TX/$S_NEW.jsonl"
far_declare "$S_NEW" "@declare solo-dev" >/dev/null
setjson "$(recfile "$S_NEW")" '.tz_offset = "+0000"'
chk "$S_NEW" 1 "#507 a tampered NEWEST record still decides, and is refused; the older valid record does NOT decide" '^declared=no$' "session $S_NEW, generation 2"
# codex r5: the newest record's .date corrupt, its recorded_at still today — a
# filter on .date skipped it and let generation 1 (and its grant) decide.
setjson "$(recfile "$S_NEW")" ".tz_offset = \"$FAR\" | .date = \"1999-01-01\""
chk "$S_NEW" 1 "#507 a NEWEST record with a corrupt .date (recorded_at today) is refused, never skipped for the older one" '^declared=no$' "session $S_NEW, generation 2" "dated '1999-01-01'"

# The writer reads the MACHINE's zone, not a TZ some shell exported.
reset; desk cond "$S_A"
tx "$S_A" "work on the ticket"; tx "$S_A" "@declare solo-dev"
"$PY" -c 'import json,sys
print(json.dumps({"session_id":sys.argv[1],"transcript_path":sys.argv[2],"cwd":sys.argv[3],"prompt":"@declare solo-dev"}))' \
  "$S_A" "$TX/$S_A.jsonl" "$CLAUDE_PROJECT_DIR" | TZ='XXX-14' bash "$DECL" record >/dev/null 2>&1
_sys=$(env -u TZ date +%z)
[ "$(jq -r .tz_offset "$(recfile "$S_A")")" = "$_sys" ] && ok \
  || bad "#507 a writer under TZ=XXX-14 must record the machine's offset $_sys, got '$(jq -r .tz_offset "$(recfile "$S_A")")'"
for CHK_TZ in UTC unset 'XXX-14'; do
  chk "$S_A" 0 "#507 …and that record is declared from any checker zone" '^declared=yes$'
done
CHK_TZ=

fi
# ════ 11. a declaration typed MID-TURN (queued_command) ═════════════════════
# Measured live 2026-10-02 23:42 -0700 in this chip: Charles typed
# '@declare solo-dev' while the session was working. The hook said RECORDED; the
# gate said declared=no, because the transcript held the prompt only as a
# queued_command attachment and the reader knew only "user" entries.
if want_sec 11; then
reset; desk cond "$S_A"
tx "$S_A" "work on the ticket"; tx_queued "$S_A" "@declare solo-dev"
out=$(rec "$S_A" "@declare solo-dev")
has "mid-turn: the writer records a declaration typed while the session was working" "$out" 'RECORDED'
chk "$S_A" 0 "mid-turn: …and the check VERIFIES it from the queued_command entry (no RECORDED-then-no split)" '^declared=yes$'
reset; desk cond "$S_A"
tx "$S_A" "work on the ticket"; tx_queued "$S_A" "@declare solo-dev" peer
rec "$S_A" "@declare solo-dev" >/dev/null
chk "$S_A" 1 "mid-turn: a PEER message queued in the same shape is never a typed declaration" '^declared=no$'
tx_queued "$S_A" "@declare solo-dev" peer
out=$(rec "$S_A" "@declare solo-dev")
has "mid-turn: …and the writer refuses it up front, naming the origin (no RECORDED-then-no split; codex r2)" "$out" "NOT RECORDED: this prompt reached the session as a 'peer' message"
lacks "mid-turn: …and writes no record for it" "$(cat "$(recfile "$S_A")" 2>/dev/null)" '"mode"'
reset; desk cond "$S_A"
tx "$S_A" "work on the ticket"; tx_queued "$S_A" "@declare solo-dev" human bash
rec "$S_A" "@declare solo-dev" >/dev/null
chk "$S_A" 1 "mid-turn: a queued entry that is not a prompt (commandMode bash) is not a declaration" '^declared=no$'
tx_queued "$S_A" "@declare solo-dev" human bash
out=$(rec "$S_A" "@declare solo-dev")
has "mid-turn: …and the writer refuses a queued non-prompt up front" "$out" "NOT RECORDED: this prompt reached the session as a 'non-prompt' message"
reset; desk cond "$S_A"
tx_queued "$S_A" "@declare solo-dev"
rec "$S_A" "@declare solo-dev" >/dev/null
chk "$S_A" 1 "mid-turn: a queued declaration that is the session's ONLY human turn is still its first turn" '^declared=no$'
# Typed minutes before its hook fires (the hook waits for the tool round to end):
# the queued entry is still THIS prompt, so the writer refuses it as the first
# turn rather than writing RECORDED for a declaration the gate will refuse (codex r1).
reset; desk cond "$S_A"
tx_queued "$S_A" "@declare solo-dev" human prompt "$(date -u -d '-5 minutes' +%Y-%m-%dT%H:%M:%S.000Z 2>/dev/null || "$PY" -c 'import datetime; print((datetime.datetime.utcnow()-datetime.timedelta(minutes=5)).strftime("%Y-%m-%dT%H:%M:%S.000Z"))')"
out=$(rec "$S_A" "@declare solo-dev")
has "mid-turn: a queued FIRST turn dequeued 5 minutes after it was typed is refused as the first turn, not RECORDED" "$out" "NOT RECORDED: a declaration is never accepted on a session's FIRST turn"
reset; desk cond "$S_A"
tx "$S_A" "work on the ticket"; tx_queued "$S_A" "@declare solo-dev"; rec "$S_A" "@declare solo-dev" >/dev/null
tx_queued "$S_A" "@declare off"; rec "$S_A" "@declare off" >/dev/null
chk "$S_A" 1 "mid-turn: '@declare off' typed mid-turn revokes" 'revoked'
# The CHECKER's rule for queued entries (CI battery: since r2 the writer refuses
# a peer/non-prompt entry up front, so no case reached the checker with one).
# The human declares; a queued PEER message — or a queued non-prompt — carrying
# another @declare lands later. Counted as the human's latest @declare, it would
# make the record stop verifying ("latest @declare turn is …, not …").
reset; desk cond "$S_A"
tx "$S_A" "work on the ticket"; tx_queued "$S_A" "@declare solo-dev"; rec "$S_A" "@declare solo-dev" >/dev/null
tx_queued "$S_A" "@declare bug-bash" peer
chk "$S_A" 0 "mid-turn: a later queued PEER @declare is not the human's latest declaration (the checker ignores it)" '^declared=yes$' '^mode=solo-dev$'
reset; desk cond "$S_A"
tx "$S_A" "work on the ticket"; tx_queued "$S_A" "@declare solo-dev"; rec "$S_A" "@declare solo-dev" >/dev/null
tx_queued "$S_A" "@declare bug-bash" human bash
chk "$S_A" 0 "mid-turn: a later queued NON-PROMPT @declare is not the human's latest declaration either" '^declared=yes$' '^mode=solo-dev$'

fi
# ════ 12. a recorder the harness KILLS, and sibling chips (#578, 1.7) ═════════
# Field cases 2026-10-07: on a loaded box the recorder ran past the harness's
# 30 s hook timeout and was cancelled with NOTHING shown. The kill is simulated
# the way the harness does it, from outside: the recorder is held inside its
# desktop scan by a `find` that never returns, and killed once its pending
# marker exists (waiting for the marker, not a fixed sleep, keeps this
# deterministic on a slow box).
if want_sec 12; then
# hook_cancelled <sid> [ms] — the attachment the harness writes when it kills the hook
hook_cancelled() {
  "$PY" -c 'import json,sys
print(json.dumps({"type":"attachment","sessionId":sys.argv[1],"timestamp":sys.argv[3],
  "attachment":{"type":"hook_cancelled","hookName":"UserPromptSubmit","hookEvent":"UserPromptSubmit",
  "command":"\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/declaration.sh record","durationMs":int(sys.argv[2]),"timedOut":True,"timeoutMs":30000}}))' \
    "$1" "${2:-31567}" "$(iso_now)" >> "$TX/$1.jsonl"
}
mkdir -p "$TMP/slow"; printf '#!/bin/sh\nexec sleep 30\n' > "$TMP/slow/find"; chmod +x "$TMP/slow/find"
# The stub must be the find that RUNS (stub-harness-must-guard-resolution).
[ "$(PATH="$TMP/slow:$PATH" command -v find)" = "$TMP/slow/find" ] && ok || bad "the slow find stub does not resolve first on PATH — the kill cases below would test nothing"
PEND="$LETTUCE_STATE_DIR/record-pending"
# The BACKSTOP: the vended wiring gives the recorder 120 s, not the harness's 30.
_t=$(jq -r '[.hooks.UserPromptSubmit[]?.hooks[]? | select((.command // "") | test("declaration\\.sh record")) | .timeout // 0] | min // 0' "$HOOKS_DIR/settings-fragment.json" 2>/dev/null | tr -d '\r')
case $_t in ''|*[!0-9]*) _t=0 ;; esac
[ "$_t" -ge 120 ] && ok || bad "settings-fragment.json gives 'declaration.sh record' a timeout of at least 120 s (got '$_t')"
# killed_rec <sid> <prompt> — start the real writer, wait for its marker, kill -9 it
killed_rec() {
  local p pid i=0
  p=$("$PY" -c 'import json,sys
print(json.dumps({"session_id":sys.argv[1],"transcript_path":sys.argv[2],"cwd":sys.argv[3],"prompt":sys.argv[4]}))' \
    "$1" "$TX/$1.jsonl" "$CLAUDE_PROJECT_DIR" "$2")
  PATH="$TMP/slow:$PATH" bash "$DECL" record >/dev/null 2>&1 <<<"$p" &
  pid=$!
  while [ ! -f "$PEND/$1" ] && [ "$i" -lt 600 ]; do sleep 0.1; i=$((i + 1)); done
  kill -9 "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
  [ -f "$PEND/$1" ] && ok || bad "the recorder left no pending marker before its slow work ($1)"
}

reset; desk cond "$S_A"; tx "$S_A" "start"; tx "$S_A" "@declare solo-dev"
killed_rec "$S_A" "@declare solo-dev"
hook_cancelled "$S_A" 31567
tx "$S_A" "carry on"
out=$(rec "$S_A" "carry on")
has "a recorder the harness timed out is reported on the NEXT prompt, whatever it says" "$out" \
  '^\[declaration\] NOT RECORDED: the recorder timed out; type @declare again while idle\.$' 'after 31 s'
[ -f "$(recfile "$S_A")" ] && bad "…and the killed recorder wrote no record" || ok
chk "$S_A" 1 "…and the session is not declared" '^declared=no$'
out=$(rec "$S_A" "and the next one")
[ -z "$out" ] && ok || bad "the notice is printed ONCE: the marker is consumed (got: $out)"

reset; desk cond "$S_A"; tx "$S_A" "start"; tx "$S_A" "@declare solo-dev"
killed_rec "$S_A" "@declare solo-dev"
out=$(rec "$S_A" "carry on")
has "a recorder killed with no hook_cancelled in the transcript is still reported" "$out" \
  'NOT RECORDED: the recorder did not finish \(timed out or was interrupted\); type @declare again while idle'
# The retry the notice asks for: the notice, then the declaration recorded.
reset; desk cond "$S_A"; tx "$S_A" "start"; tx "$S_A" "@declare solo-dev"
killed_rec "$S_A" "@declare solo-dev"
hook_cancelled "$S_A" 39619
tx "$S_A" "@declare solo-dev"
out=$(rec "$S_A" "@declare solo-dev")
has "typed again, the declaration is reported AND recorded" "$out" 'NOT RECORDED: the recorder timed out' 'after 39 s' "RECORDED: 'solo-dev'"
chk "$S_A" 0 "…and verifies" '^declared=yes$'

# Only a cancellation of THIS attempt is quoted (codex-review of #581): an
# older timeout in the session is not attributed to a later interruption.
reset; desk cond "$S_A"; tx "$S_A" "start"
hook_cancelled "$S_A" 45000
sleep 1
tx "$S_A" "@declare solo-dev"
killed_rec "$S_A" "@declare solo-dev"
out=$(rec "$S_A" "carry on")
has "an EARLIER hook_cancelled is not quoted for a later kill" "$out" 'NOT RECORDED: the recorder did not finish'
lacks "…and its duration is not reported" "$out" 'after 45 s'

# The marker is never written through a symlink (codex-review of #581: a
# predictable shared path could be pre-planted by another local user).
reset; desk cond "$S_A"; tx "$S_A" "start"; tx "$S_A" "@declare solo-dev"
mkdir -p "$PEND"; printf 'keep me\n' > "$TMP/victim"
ln -s "$TMP/victim" "$PEND/$S_A" 2>/dev/null
if [ -L "$PEND/$S_A" ]; then
  rec "$S_A" "@declare solo-dev" >/dev/null
  [ "$(cat "$TMP/victim")" = 'keep me' ] && ok || bad "a marker that is a symlink is written through (the target was truncated)"
  rm -f "$PEND/$S_A"
  # The recorder is HELD in its slow scan, because a normal return clears its
  # marker and would hide the write: up to 10 s for a marker to appear through
  # the link (the mutant writes it at once), then the recorder is killed.
  reset; mkdir -p "$TMP/elsewhere"; ln -s "$TMP/elsewhere" "$PEND" 2>/dev/null
  desk cond "$S_A"; tx "$S_A" "start"; tx "$S_A" "@declare solo-dev"
  _p=$("$PY" -c 'import json,sys
print(json.dumps({"session_id":sys.argv[1],"transcript_path":sys.argv[2],"cwd":sys.argv[3],"prompt":"@declare solo-dev"}))' \
    "$S_A" "$TX/$S_A.jsonl" "$CLAUDE_PROJECT_DIR")
  PATH="$TMP/slow:$PATH" bash "$DECL" record >/dev/null 2>&1 <<<"$_p" &
  _pid=$!; _i=0
  while [ ! -e "$TMP/elsewhere/$S_A" ] && [ "$_i" -lt 100 ]; do sleep 0.1; _i=$((_i + 1)); done
  [ -e "$TMP/elsewhere/$S_A" ] && bad "a marker DIRECTORY that is a symlink is used" || ok
  kill -9 "$_pid" 2>/dev/null; wait "$_pid" 2>/dev/null
  rm -f "$PEND"
else
  ok; ok   # no real symlinks here (Git Bash copies by default): Linux CI runs these
fi

reset; desk cond "$S_A"
out=$(declare_s "$S_A" "@declare solo-dev")
has "a recorder that finishes" "$out" 'RECORDED'
out=$(rec "$S_A" "carry on")
[ -z "$out" ] && ok || bad "…leaves no marker: the next prompt says nothing (got: $out)"
rec "$S_A" "@declare bogus" >/dev/null
out=$(rec "$S_A" "carry on")
[ -z "$out" ] && ok || bad "a refused declaration leaves no marker either (got: $out)"
hook_cancelled "$S_A" 31000
out=$(rec "$S_A" "carry on")
[ -z "$out" ] && ok || bad "a hook_cancelled with no marker behind it (another hook's timeout, a prompt with no @declare) is not reported (got: $out)"

# Normalization moved into bash (1.7): blanks inside and around still collapse.
reset; desk cond "$S_A"; tx "$S_A" "start"
tx "$S_A" "@declare solo-dev"
out=$(rec "$S_A" "  @declare	  solo-dev   ")
has "a declaration with tabs and runs of spaces records" "$out" "RECORDED: 'solo-dev'"

# The batch read of a conductor's chips (1.7) is used only when every file
# yields exactly one value; otherwise the per-file reading decides, exactly as
# before. A file holding a NON-child value and then a child value is refused by
# that reading; a batch that took a file's last value would accept it.
reset; desk cond "$S_A"; desk c1 "$C1" cond "$(before_ms)"
desk c2 "$C2" "" "$(before_ms)"; _nc=$(cat "$DESK/local_c2.json"); desk c2 "$C2" cond "$(before_ms)"
{ printf '%s\n' "$_nc"; cat "$DESK/local_c2.json"; } > "$DESK/local_c2.json.t"; mv "$DESK/local_c2.json.t" "$DESK/local_c2.json"
out=$(declare_s "$S_A" "@declare solo-dev +children")
has "a chip file holding a non-child and then a child value makes the chip list untrusted" "$out" 'NOT RECORDED: this session.s chips could not be listed completely'
reset; desk cond "$S_A"; desk c1 "$C1" cond "$(before_ms)"; desk c2 "$C2" cond "$(before_ms)"
out=$(declare_s "$S_A" "@declare solo-dev +children")
has "two well-formed chips are both granted through the batch read" "$out" 'GRANTED.*\(local_c1\)' 'GRANTED.*\(local_c2\)' 'inheritance_ready=yes'

# WRONG-SESSION RECORDING, ruled out (LMZ 1.40a): two sibling chips of one
# conductor declare seconds apart, the second from a hook environment whose
# CLAUDE_CODE_SESSION_ID still names its SIBLING. Each record is keyed, named
# and transcript-bound to the payload's own session, never the environment's.
reset
L_COND="46cb093a-2614-4fde-892c-ce94bd434a5d"; S_COND="e0e0e0e0-0000-0000-0000-000000000001"
L_139="7f1084cd-3b1a-4894-9283-a96133d0a62c"; S_139="6ba5e4bd-b2e4-45a0-a0bb-d216e4c115c9"
L_140="20d95f81-6669-43aa-98a3-09e0c20a9d5b"; S_140="3299810d-4c7c-4789-bdf6-f0d7be25109c"
desk "$L_COND" "$S_COND" "" "$(before_ms)" "" "Liquid Manzana 6.0 (CONDUCTOR)"
desk "$L_139" "$S_139" "$L_COND" "$(before_ms)" "" "LMZ 1.39a"
desk "$L_140" "$S_140" "$L_COND" "$(before_ms)" "" "LMZ 1.40a"
out=$(declare_s "$S_139" "@declare ludicrous")
has "sibling 1.39a records under its own ids" "$out" "RECORDED: 'ludicrous' for desktop session local_$L_139 \\(CLI $S_139\\)"
_r139=$(cat "$(recfile "$S_139")")
export CLAUDE_CODE_SESSION_ID="$S_139"
out=$(declare_s "$S_140" "@declare ludicrous")
unset CLAUDE_CODE_SESSION_ID
has "sibling 1.40a, seconds later and with a stale env id, records under ITS own ids" "$out" "RECORDED: 'ludicrous' for desktop session local_$L_140 \\(CLI $S_140\\)"
_w=$(jq -r '[.sid, .desktop_session, (.transcript | split("/") | last), (.lineage | join(","))] | join(" ")' "$(recfile "$S_140")" 2>/dev/null | tr -d '\r')
[ "$_w" = "$S_140 local_$L_140 $S_140.jsonl $S_140" ] && ok || bad "1.40a's record names 1.40a only: sid, desktop session, transcript, lineage (got: $_w)"
[ "$(cat "$(recfile "$S_139")")" = "$_r139" ] && ok || bad "1.39a's record is untouched by its sibling's declaration"
_n=$(ls "$LETTUCE_STATE_DIR/declarations/"*.json 2>/dev/null | wc -l | tr -d ' ')
[ "$_n" = 2 ] && ok || bad "exactly two records, one per sibling (got $_n)"
chk "$S_140" 0 "1.40a is declared on its own record" '^declared=yes$' '^source=own$' "^authority=$S_140\$"
chk "$S_139" 0 "1.39a is declared on its own record" '^declared=yes$' '^source=own$' "^authority=$S_139\$"
chk "$S_COND" 1 "and neither sibling's declaration reaches the conductor" '^declared=no$'
fi

# ════ 13. the Windows packaged app's root (#616, 1.8) ══════════════════════════
# Measured 2026-10-20: the packaged (MSIX) app keeps its records under
# %LOCALAPPDATA%\Claude-Data\claude_<pkg>\claude-code-sessions, and the Roaming
# root no longer exists. 1.7 searched Roaming only, so every desktop conductor
# read as a bare CLI session: +children NOT RECORDED, no chip inherited.
if want_sec 13; then
_appdata=$APPDATA
export APPDATA="$TMP/no-roaming"                 # the Roaming root is gone, as measured
reset; mkdir -p "$PKG1"
desk cond "$S_A" "" "" "" "" "$PKG1"; desk early "$C1" cond "$(before_ms)" "" "LCX early chip" "$PKG1"
out=$(declare_s "$S_A" "@declare solo-dev +children")
has "#616 packaged root only: '+children' RECORDS for the desktop session and grants its chip" "$out" \
  'RECORDED' "local_cond" "GRANTED.*\\(local_early\\)" 'inheritance_ready=yes'
lacks "#616 …and is NOT the bare-CLI 'own session only' answer" "$out" 'OWN SESSION ONLY'
chk "$S_A" 0 "#616 the conductor on the packaged root is declared on its own record" '^declared=yes$' '^source=own$'
chk "$C1" 0 "#616 a chip on the packaged root inherits through the spawn link" '^source=inherited$' '^scope=children$'
desk later "$C2" cond "" "" "" "$PKG1"
chk "$C2" 0 "#616 a chip spawned after the declaration inherits by spawn time" '^source=inherited$'
# Shell options the glob depends on (codex advisory on #617). bash imports
# SHELLOPTS / BASHOPTS from the environment, so a hook run under noglob or
# failglob is a real shape. noglob would hide the package as a literal path.
out=$(env SHELLOPTS=noglob bash "$DECL" check --session "$C1" --dir "$CLAUDE_PROJECT_DIR" 2>&1)
has "#617 under noglob (set -f) the packaged root is still found, and the chip still inherits" "$out" '^declared=yes$' '^source=inherited$'
# A package directory that EXISTS but cannot be entered is "could not look",
# never "nothing there" (codex advisory on #617): scan_error, loudly, not a
# quiet not_found that reads as a bare CLI session. chmod has no effect under
# some Windows shells and none for root, so the case says SKIP there rather
# than pass on a directory that stayed readable; Linux CI runs it.
_pk="$LOCALAPPDATA/Claude-Data/claude_pkgone"
chmod 000 "$_pk" 2>/dev/null
if [ ! -x "$_pk" ]; then
  chk "$S_A" 3 "#617 an unreadable claude_* package is a SCAN ERROR, never a quiet not_found" 'reason_code=desktop_scan_error'
  chk "$C1" 3 "#617 …and a chip of a conductor held there cannot inherit" 'scan'
else
  echo "SKIP [declaration 1.8] #617 unreadable-package cases: chmod 000 left the directory enterable here (Windows shell or root)"
fi
chmod 755 "$_pk" 2>/dev/null
chk "$C1" 0 "#617 (near-miss) the same package, readable again, resolves and the chip inherits" '^source=inherited$'

# Two claude_* packages that both hold the id: fail closed, never first-match.
mkdir -p "$PKG2"; desk cond "$S_A" "" "" "" "" "$PKG2"
chk "$S_A" 3 "#616 two claude_* packages holding one CLI id are AMBIGUOUS" 'reason_code=desktop_ambiguous'
chk "$C1" 3 "#616 …and a chip whose conductor is held by two packages cannot inherit" 'ambiguous'
rm -f "$PKG2/local_cond.json"
chk "$C1" 0 "#616 (near-miss) the second package without that record changes nothing" '^source=inherited$'

# A record under the packaged root AND the Roaming root is just as ambiguous.
export APPDATA="$_appdata"; desk cond "$S_A"
chk "$S_A" 3 "#616 the packaged root and the Roaming root both holding the id are AMBIGUOUS" 'reason_code=desktop_ambiguous'

# The Roaming layout still resolves on its own, with the packaged root absent.
reset
desk cond "$S_A"; desk early "$C1" cond "$(before_ms)" "" "LCX early chip"
out=$(declare_s "$S_A" "@declare solo-dev +children")
has "#616 (control) the Roaming layout alone still records +children" "$out" 'RECORDED' "GRANTED.*\\(local_early\\)"
chk "$C1" 0 "#616 (control) …and its chip still inherits" '^source=inherited$'

# Neither root present: today's bare-CLI behaviour, unchanged.
reset; export APPDATA="$TMP/no-roaming"
out=$(declare_s "$S_A" "@declare solo-dev")
has "#616 neither root: RECORDED — OWN SESSION ONLY, as before" "$out" 'OWN SESSION ONLY' 'CHILD INHERITANCE UNAVAILABLE'
chk "$S_A" 0 "#616 …and the session is declared, told its chips cannot inherit" '^inheritance_ready=no$'
# failglob with LOCALAPPDATA set and NO package (codex advisory on #617).
# Measured: in a script, an unmatched glob under failglob aborts the rest of
# the enclosing FUNCTION and prints "no match: …" — the answer survives, but
# root-list code after the glob would be skipped and the hook's stderr is noise.
mkdir -p "$LOCALAPPDATA/Claude-Data"
out=$(env BASHOPTS=failglob bash "$DECL" check --session "$S_A" --dir "$CLAUDE_PROJECT_DIR" 2>&1)
has "#617 under failglob, with no claude_* package, the check still answers" "$out" '^declared=yes$'
lacks "#617 …and the unmatched package glob is not a 'no match' error" "$out" 'no match'

# An unmatched glob is never searched as a literal path, and an EMPTY
# LOCALAPPDATA never globs from the filesystem root.
reset
out=$(LOCALAPPDATA='' declare_s "$S_A" "@declare solo-dev")
has "#616 an empty LOCALAPPDATA adds no root" "$out" 'OWN SESSION ONLY'
export APPDATA="$_appdata"
fi

# ════ 14. a jq that writes CRLF (#619, 1.9) ═══════════════════════════════════
# A Windows jq (WinGet jq-1.8.2) writes every LF as CRLF. CI's Linux jq writes
# plain LF, so a case run on the real jq passes there having proved nothing.
# These cases run the hook against a jq STUB that runs the real one and turns
# each newline it writes into CRLF, leaving an unterminated final line (-j) as
# it is, exactly as text mode does. Under CI's bash, $(…) keeps every \r, so
# every jq read in the hook is exercised; Cygwin bash drops a final \r\n, so
# fewer are there. The stub must be what resolves (OBS-266): asserted first.
if want_sec 14; then
mkdir -p "$TMP/crlf"
cat > "$TMP/crlf/jq" <<'STUB'
#!/usr/bin/env bash
# CRLF_JQ_NOBATCH: refuse the chips' batch read (its filter names input_filename),
# so the one-file-at-a-time arm decides, as it does when the batch cannot be used.
case "$*" in *input_filename*) [ -n "${CRLF_JQ_NOBATCH:-}" ] && exit 5 ;; esac
# A real jq that ALREADY writes CRLF (Windows) is normalised first: one CR per line, never two.
cr=$(printf '\r')
"$CRLF_REAL_JQ" "$@" | { while IFS= read -r l; do printf '%s\r\n' "${l%"$cr"}"; done; [ -n "$l" ] && printf '%s' "$l"; true; }
exit "${PIPESTATUS[0]}"
STUB
chmod +x "$TMP/crlf/jq"
export CRLF_REAL_JQ="$JQ"
_path=$PATH; export PATH="$TMP/crlf:$PATH"
if [ "$(command -v jq)" = "$TMP/crlf/jq" ] && [ "$(jq -rn '"x"' | od -An -c | tr -d ' \n')" = 'x\r\n' ]; then ok
else bad "#619 the CRLF jq stub does not resolve first on PATH, or does not write exactly one CR per line — every case below would test something else"; fi
# The chips' BATCH read is used only when jq spells each file's name as find
# did. A Windows jq rewrites a /tmp path as C:/…, which sends every case to the
# per-file arm and leaves the batch arm (the 1.8 bug's line) untested. So this
# section's desktop tree is spelled the way jq spells it back (cygpath -m where
# it exists; unchanged on Linux), and the precondition is asserted, not assumed.
_appdata=$APPDATA; _desk=$DESK
_t14=$(cygpath -m "$TMP" 2>/dev/null) || _t14=$TMP
export APPDATA="$_t14/appdata14"; DESK="$APPDATA/Claude/claude-code-sessions/org0/acct0"; mkdir -p "$DESK"
printf '{}\n' > "$DESK/probe.json"
_fn=$(jq -r 'input_filename' "$DESK/probe.json"); _fn=${_fn%"$(printf '\r')"}; rm -f "$DESK/probe.json"
[ "$_fn" = "$DESK/probe.json" ] && ok || bad "#619 jq spells the fixture path back as '$_fn', not '$DESK/probe.json': the batch arm would never be used here"
# peer <name> <text-mentioning-the-conductor> — a session that is NOT a chip of
# the conductor, but whose desktop file names it (a cross-session message): it
# is a candidate the chip lister must read and reject as "-".
peer() {
  printf '{"sessionId":"local_%s","cliSessionId":"%s","isArchived":false,"title":"peer %s","lastPeer":"%s"}\n' \
    "$1" "e1e1e1e1-0000-0000-0000-00000000000$2" "$1" "$3" > "$DESK/local_$1.json"
}

# The conductor's measured shape: its own record, its chips, and several other
# sessions that mention it. 1.8 read every "-" as "-\r" and refused the grant.
reset
desk cond "$S_A"; desk c1 "$C1" cond "$(before_ms)" "" "LCX chip one"; desk c2 "$C2" cond "$(before_ms)" "" "LCX chip two"
peer p1 1 local_cond; peer p2 2 local_cond; peer p3 3 local_cond
out=$(declare_s "$S_A" "@declare solo-dev +children")
has "#619 CRLF jq: '+children' with several non-chip candidates RECORDS and grants both chips (batch read)" "$out" \
  'RECORDED' 'GRANTED.*\(local_c1\)' 'GRANTED.*\(local_c2\)' 'inheritance_ready=yes'
lacks "#619 …and is not the 1.8 'could not be listed completely' refusal" "$out" 'could not be listed'
lacks "#619 …and grants no peer" "$out" 'local_p[123]'
chk "$S_A" 0 "#619 CRLF jq: the conductor verifies (records, transcript turns, clock all read through CRLF)" \
  '^declared=yes$' '^scope=children$' '^inheritance_ready=yes$'
chk "$C1" 0 "#619 CRLF jq: a granted chip inherits" '^source=inherited$'
desk c3 "$C3" cond "" "" "LCX chip three"
chk "$C3" 0 "#619 CRLF jq: a chip spawned after the declaration inherits by spawn time" '^source=inherited$'

# A plain declaration under CRLF: the snapshot is complete, so chips can inherit.
reset
desk cond "$S_A"; desk c1 "$C1" cond "$(before_ms)"; peer p1 1 local_cond; peer p2 2 local_cond
out=$(declare_s "$S_A" "@declare solo-dev")
has "#619 CRLF jq: a plain @declare records with inheritance_ready=yes (1.8 said no)" "$out" 'RECORDED' 'inheritance_ready=yes'

# The one-file-at-a-time arm, with the batch refused: it too lists the chips.
reset
desk cond "$S_A"; desk c1 "$C1" cond "$(before_ms)"; desk c2 "$C2" cond "$(before_ms)"
peer p1 1 local_cond; peer p2 2 local_cond
out=$(CRLF_JQ_NOBATCH=1 declare_s "$S_A" "@declare solo-dev +children")
has "#619 CRLF jq, per-file arm: '+children' RECORDS and grants both chips" "$out" \
  'RECORDED' 'GRANTED.*\(local_c1\)' 'GRANTED.*\(local_c2\)' 'inheritance_ready=yes'

# A REAL parse failure still fails closed, in both arms.
reset
desk cond "$S_A"; desk c1 "$C1" cond "$(before_ms)"; peer p1 1 local_cond
printf '{"sessionId":"local_broken","lastPeer":"local_cond",' > "$DESK/local_broken.json"
out=$(declare_s "$S_A" "@declare solo-dev +children")
has "#619 CRLF jq: a candidate that does not parse still refuses the grant (batch arm)" "$out" \
  'NOT RECORDED: this session.s chips could not be listed completely'
out=$(CRLF_JQ_NOBATCH=1 rec "$S_A" "@declare solo-dev +children")
has "#619 CRLF jq: …and in the per-file arm" "$out" 'NOT RECORDED: this session.s chips could not be listed completely'
export PATH=$_path APPDATA=$_appdata; DESK=$_desk
fi

# ════ 15. a chip's opening prompt is turn 1; a full-width ＠ says so (2.0, #670) ═
if want_sec 15; then
# tx_sdk <sid> <text> — the prompt a session was STARTED with, as the desktop app
# records it today: promptSource/turnOrigin "sdk", no origin (measured 2026-11-04).
tx_sdk() {
  "$PY" -c 'import json,sys
print(json.dumps({"type":"user","sessionId":sys.argv[1],"timestamp":sys.argv[3],"promptSource":"sdk","turnOrigin":"sdk",
  "message":{"role":"user","content":sys.argv[2]}}))' "$1" "$2" "$(iso_now)" >> "$TX/$1.jsonl"
}
reset
desk cond "$S_A"
tx_sdk "$S_A" "You are a lane: LCX 9.9a. Read the card and start."
tx "$S_A" "@declare solo-dev"
out=$(rec "$S_A" "@declare solo-dev")
has "#670 the human's first @declare after a chip's sdk opening prompt RECORDS (the prompt is turn 1)" "$out" '^\[declaration\] RECORDED'
chk "$S_A" 0 "#670 …and verifies: the gate counts the opening prompt as the first turn too" '^declared=yes$' '^source=own$'
reset
desk cond "$S_A"
tx_sdk "$S_A" "@declare solo-dev"
out=$(rec "$S_A" "@declare solo-dev")
lacks "#670 an sdk opening prompt that IS a declaration still declares nothing" "$out" '^\[declaration\] RECORDED'
chk "$S_A" 1 "#670 …and the gate agrees" '^declared=no$'
reset
desk cond "$S_A"
tx_sdk "$S_A" "start"; tx_sdk "$S_A" "@declare solo-dev"
out=$(rec "$S_A" "@declare solo-dev")
lacks "#670 an sdk prompt shaped as a declaration on a LATER turn is no declaration either" "$out" '^\[declaration\] RECORDED'
reset
desk cond "$S_A"
tx "$S_A" "start"
tx "$S_A" "＠declare solo-dev"
out=$(rec "$S_A" "＠declare solo-dev")
has "#670 a full-width ＠ (U+FF20) is NOT RECORDED, with a hint, never silence" "$out" 'NOT RECORDED: .*full-width' 'plain ASCII @'
out=$(rec "$S_A" "please do not type ＠declare like that")
lacks "#670 …but merely MENTIONING it mid-line stays silent" "$out" 'full-width'
fi

# ════ 16. a declaration persists until revoked; '@declare keep' (2.2, #545) ════
# A FAKE CLOCK: a `date` that answers `+%s` N days ahead and passes everything
# else (`+%z` included) to the real one. decl_clock reads exactly those two, so
# the hook sees "N days from now" while transcripts and the desktop metadata
# carry whatever times a case writes.
if want_sec 16; then
REAL_DATE16=$(command -v date)
SHIFTD="$TMP/shiftclock"; mkdir -p "$SHIFTD"
printf '#!/bin/sh\nif [ "$1" = "+%%s" ]; then echo $(( $("%s" +%%s) + ${DECL_TEST_SHIFT:-0} )); exit 0; fi\nexec "%s" "$@"\n' \
  "$REAL_DATE16" "$REAL_DATE16" > "$SHIFTD/date"
chmod +x "$SHIFTD/date"
_p16=$PATH
at_day() { export PATH="$SHIFTD:$_p16" DECL_TEST_SHIFT=$(( $1 * 86400 + ${2:-0} )); }
real_clock() { export PATH=$_p16; unset DECL_TEST_SHIFT; }
# The stub must be what the hook's `date` resolves, and it must shift (stub-harness-must-guard-resolution).
at_day 3
_s=$(date +%s); _r=$("$REAL_DATE16" +%s)
[ $(( _s - _r )) -ge 259190 ] && [ "$(env -u TZ date +%z)" = "$(env -u TZ "$REAL_DATE16" +%z)" ] && ok \
  || bad "#545 setup: the shifted date stub does not resolve first or does not shift — every case below would test nothing"
real_clock
day_of() { jq -rn --argjson d "$1" '(now | floor) + $d * 86400 | localtime | strftime("%Y-%m-%d")'; }
iso_at() { "$PY" -c 'import sys,time; t=time.time()+float(sys.argv[1])*86400+float(sys.argv[2]); print(time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime(t)))' "$1" "${2:-0}"; }
ms_at() { "$PY" -c 'import sys,time; print(int((time.time()+float(sys.argv[1])*86400+float(sys.argv[2]))*1000))' "$1" "${2:-0}"; }
# tx_at <sid> <text> <days> [secs] — a human turn typed N days from now
tx_at() {
  "$PY" -c 'import json,sys
print(json.dumps({"type":"user","sessionId":sys.argv[1],"timestamp":sys.argv[3],"origin":{"kind":"human"},"message":{"role":"user","content":sys.argv[2]}}))' \
    "$1" "$2" "$(iso_at "$3" "${4:-0}")" >> "$TX/$1.jsonl"
}
# $TX is already under the projects dir, where own_scan finds the CURRENT
# transcript; a second copy would be two transcripts for one id (unreadable).
pub() { :; }
# Every reset in this section also clears the published transcripts, so no case
# reads a keep or an off another case left behind.
eval "reset_base() $(declare -f reset | tail -n +2)"
reset() { reset_base; }
D0=$(day_of 0); D8=$(day_of 8)

# A. A declaration made today is still in force days later, and says since when.
reset; desk cond "$S_A"
out=$(declare_s "$S_A" "@declare solo-dev +children")
has "#545 RECORDED says it stays in force until '@declare off'" "$out" 'RECORDED' "until the human types '@declare off'"
[ "$(jq -r .v "$(recfile "$S_A")")" = 3 ] && ok || bad "#545 the 2.2 recorder writes a v3 (persistent) record"
pub "$S_A"
chk "$S_A" 0 "#545 (control) declared today" '^declared=yes$' '^persists=yes$' "^declared_since=$D0$" "^last_confirmed=$D0$" '^confirm_due=no$' '^has_conductor=no$'
for d in 1 3 6; do
  at_day "$d"; chk "$S_A" 0 "#545 still declared $d day(s) later — across midnight, no re-declare" '^declared=yes$' '^source=own$' "^declared_since=$D0$" "^confirm_age_days=$d$" '^confirm_due=no$'
done
real_clock
# B. A chip the conductor starts on a LATER day inherits.
desk kid "$C1" cond "$(ms_at 2)"
at_day 2 120; chk "$C1" 0 "#545 a chip spawned two days after the declaration inherits it" '^source=inherited$' "^declared_since=$D0$" '^has_conductor=yes$'
lacks "#545 …and an inherited answer carries no confirm_due (the reminder is the conductor's)" "$(bash "$DECL" check --session "$C1" --dir "$CLAUDE_PROJECT_DIR" 2>&1)" '^confirm_due='
real_clock
# C. The 7-day reminder, '@declare keep', and keep writing nothing.
at_day 8; chk "$S_A" 0 "#545 eight days on: still declared, and the confirmation is DUE" '^declared=yes$' '^confirm_due=yes$' '^confirm_age_days=8$' "^last_confirmed=$D0$"
_before=$(cat "$(recfile "$S_A")")
tx_at "$S_A" "@declare keep" 8; out=$(rec "$S_A" "@declare keep"); pub "$S_A"
has "#545 '@declare keep' is accepted and says what it kept" "$out" "KEPT: 'solo-dev \\+children' stays in force"
[ "$(cat "$(recfile "$S_A")")" = "$_before" ] && ok || bad "#545 '@declare keep' must rewrite nothing (record, generation, grant)"
chk "$S_A" 0 "#545 after keep: confirmed today, nothing due" '^declared=yes$' "^last_confirmed=$D8$" '^confirm_due=no$' '^confirm_age_days=0$'
at_day 14; chk "$S_A" 0 "#545 six days after the keep: not yet due" '^confirm_due=no$'
at_day 15; chk "$S_A" 0 "#545 seven days after the keep: due again" '^confirm_due=yes$' "^last_confirmed=$D8$"
at_day 40; chk "$S_A" 0 "#545 an UNANSWERED reminder never revokes and never blocks: declared 40 days on" '^declared=yes$' '^confirm_due=yes$'
real_clock
# A keep typed BEFORE the declaration (an older day) cannot lift last_confirmed past it.
reset; desk cond "$S_A"
tx_at "$S_A" "work" -3; tx_at "$S_A" "@declare keep" -2
declare_s "$S_A" "@declare solo-dev" >/dev/null; pub "$S_A"
chk "$S_A" 0 "#545 an older keep does not move last_confirmed before the declaration" "^last_confirmed=$D0$"
# D. keep's refusals.
reset; desk cond "$S_A"; tx "$S_A" "work"; tx "$S_A" "@declare keep"
out=$(rec "$S_A" "@declare keep")
has "#545 '@declare keep' with nothing declared is NOT RECORDED, loudly" "$out" 'NOT RECORDED: .@declare keep. re-confirms a declaration in force'
declare_s "$S_A" "@declare solo-dev" >/dev/null; tx "$S_A" "@declare off"; rec "$S_A" "@declare off" >/dev/null
tx "$S_A" "@declare keep"; out=$(rec "$S_A" "@declare keep")
has "#545 '@declare keep' after '@declare off' keeps nothing" "$out" 'NOT RECORDED: .@declare keep. re-confirms'
reset; desk cond "$S_A"; tx "$S_A" "@declare keep"
out=$(rec "$S_A" "@declare keep")
has "#545 '@declare keep' as a session's FIRST turn is refused like any declaration" "$out" "NOT RECORDED: a declaration is never accepted on a session's FIRST turn"
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null
tx_queued "$S_A" "@declare keep" peer; out=$(rec "$S_A" "@declare keep")
has "#545 a '@declare keep' that arrived as a peer message is refused" "$out" "NOT RECORDED: this prompt reached the session as a 'peer' message"
out=$(rec "$S_A" "@declare keep please")
has "#545 '@declare keep <anything>' is not the grammar" "$out" 'NOT RECORDED: .* is not a declaration'
# A keep is not a declaration turn: it neither declares nor revokes, so a
# declaration followed by keeps still verifies (the latest DECLARATION turn decides).
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null
tx "$S_A" "@declare keep"; tx "$S_A" "@declare keep"; pub "$S_A"
chk "$S_A" 0 "#545 keeps after the declaration leave it verifying" '^declared=yes$'
# E. '@declare off' revokes until the human declares again, on any day.
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev +children" >/dev/null
desk kid "$C1" cond "$(ms_at 1)"
at_day 9; tx_at "$S_A" "@declare off" 9; out=$(rec "$S_A" "@declare off"); pub "$S_A"
has "#545 '@declare off' nine days on is REVOKED until the human declares again" "$out" 'REVOKED: .*until the human declares again'
chk "$S_A" 1 "#545 …the conductor is not declared" '^declared=no$' '^reason_code=revoked$'
chk "$C1" 1 "#545 …and its chip inherits nothing" '^declared=no$' '^reason_code=conductor_revoked$'
at_day 30; chk "$S_A" 1 "#545 a revocation does not lapse either: still revoked 30 days on" '^declared=no$'
real_clock
# The conductor's off reaches a LIVE chip at once (conductor, 2026-11-18): the
# chip's very next check, the same day, reads no — not only future spawns.
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null; desk kid "$C1" cond
chk "$C1" 0 "#545 (control) a live chip spawned under a v3 declaration inherits" '^source=inherited$'
tx "$S_A" "@declare off"; rec "$S_A" "@declare off" >/dev/null
chk "$C1" 1 "#545 the conductor's '@declare off' revokes a LIVE chip immediately: its next check reads no" '^declared=no$' '^reason_code=conductor_revoked$'
# An UNRECORDED off (the tombstone write failed) on an earlier day still revokes.
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null
tx_at "$S_A" "@declare off" 1; pub "$S_A"
at_day 4; chk "$S_A" 1 "#545 an unrecorded '@declare off' three days old still revokes (fail-safe direction)" '^reason_code=revoked_unrecorded$'
real_clock
# F. A restart (a new CLI id under the same desktop session) on a later day.
reset; desk cond "$S_OLD"; declare_s "$S_OLD" "@declare solo-dev" >/dev/null
desk cond "$S_NEW" "" "" "$S_OLD"
sed "s/$S_OLD/$S_NEW/g" "$TX/$S_OLD.jsonl" > "$TX/$S_NEW.jsonl"; pub "$S_NEW"
at_day 2; chk "$S_NEW" 0 "#545 after a restart two days later the lineage is still declared" '^declared=yes$' "^authority=$S_OLD$"
tx_at "$S_NEW" "@declare keep" 2; out=$(rec "$S_NEW" "@declare keep"); pub "$S_NEW"
has "#545 '@declare keep' in the restarted session finds the lineage's declaration" "$out" 'KEPT'
chk "$S_NEW" 0 "#545 …and its keep counts (read from the CURRENT transcript)" "^last_confirmed=$(day_of 2)$"
real_clock
# G. A pre-2.2 (v2) record keeps its same-day rule: nothing comes back on vend.
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null
setjson "$(recfile "$S_A")" '.v = 2'
chk "$S_A" 0 "#545 a v2 record today is declared, and says it lapses" '^declared=yes$' '^persists=no$' '^confirm_due=no$'
at_day 1; chk "$S_A" 1 "#545 a v2 record does NOT persist past midnight (a vend resurrects nothing), and the reason SAYS it is a pre-2.2 record to re-declare once" \
  '^declared=no$' '^reason_code=stale_record$' 'pre-2.2 \(v2\) record, which lapses at midnight' 're-declares once'
real_clock
desk kid "$C1" cond "$(ms_at 1)"; at_day 1 60
chk "$C1" 1 "#545 …nor does it reach a chip started the next day" '^declared=no$'
real_clock
# H. A record dated in the FUTURE is refused (OBS-161).
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null
D2=$(day_of 2); setjson "$(recfile "$S_A")" ".date = \"$D2\" | .recorded_at = (\"$D2\" + .recorded_at[10:])"
chk "$S_A" 1 "#545 a persistent record dated in the future is refused" '^declared=no$' 'cannot be dated in the future'
# The declaring turn must carry the record's own day.
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null
DM1=$(day_of -1); setjson "$(recfile "$S_A")" ".date = \"$DM1\" | .recorded_at = (\"$DM1\" + .recorded_at[10:])"
chk "$S_A" 1 "#545 a persistent record moved to yesterday no longer matches its transcript turn" '^declared=no$' "not '@declare solo-dev' on $DM1"
# I. An unreadable record: superseded only by a record written AFTER it.
reset; desk cond "$S_NEW" "" "" "$S_OLD"
mkdir -p "$LETTUCE_STATE_DIR/declarations"; printf '{not json' > "$(recfile "$S_OLD")"
[ -s "$(recfile "$S_OLD")" ] && ok || bad "#545 setup: the unreadable record was not written — case I would test nothing"
chk "$S_NEW" 3 "#545 (control) an unreadable record with nothing newer is unknown, never 'no'" '^declared=unknown$' '^reason_code=record_unreadable$'
sleep 2
declare_s "$S_NEW" "@declare solo-dev" >/dev/null
chk "$S_NEW" 0 "#545 an unreadable earlier record is superseded by a declaration recorded after it" '^declared=yes$'
touch "$(recfile "$S_OLD")"
chk "$S_NEW" 3 "#545 …but one written (or rewritten) after the deciding record is unknown" '^declared=unknown$' '^reason_code=record_unreadable$'
# K. A 2.2 record beside a pre-2.2 one is NEVER ORDERED: it fails closed
# (Charles, 2026-11-18, after three codex rounds found holes in every ordering
# rule), and one re-declare is the way out: the recorder sets pre-2.2 records aside.
reset; desk cond "$S_OLD"; declare_s "$S_OLD" "@declare ludicrous" >/dev/null
desk cond "$S_NEW" "" "" "$S_OLD"; declare_s "$S_NEW" "@declare solo-dev" >/dev/null
chk "$S_NEW" 0 "(control) two 2.2 records: the newer decides" '^declared=yes$' '^mode=solo-dev$'
setjson "$(recfile "$S_NEW")" '.v = 2'
chk "$S_NEW" 3 "#545 a NEWER pre-2.2 record beside an older v3 one: unknown, never the older ludicrous" \
  '^declared=unknown$' '^reason_code=pre22_record$' 'a pre-2.2 record exists' 're-declare once'
at_day 1; chk "$S_NEW" 3 "#545 …and the next day too (never the older ludicrous once it lapses)" '^declared=unknown$' '^reason_code=pre22_record$'
real_clock
setjson "$(recfile "$S_NEW")" '.v = 3'; setjson "$(recfile "$S_OLD")" '.v = 2'
chk "$S_NEW" 3 "#545 an OLDER pre-2.2 record beside a newer v3 one fails closed too: no ordering at all" '^declared=unknown$' '^reason_code=pre22_record$'
desk kid "$C1" cond
chk "$C1" 3 "#545 …and a chip inherits nothing from such a lineage" '^declared=unknown$' '^reason_code=conductor_pre22_record$'
tx "$S_NEW" "@declare solo-dev"; out=$(rec "$S_NEW" "@declare solo-dev")
has "#545 one re-declare RECORDS" "$out" '^\[declaration\] RECORDED'
lacks "#545 …with no warning" "$out" 'could not be set aside'
[ ! -e "$(recfile "$S_OLD")" ] && [ -f "$(recfile "$S_OLD").pre22" ] && ok \
  || bad "#545 the re-declare sets the lineage's pre-2.2 record aside as <id>.json.pre22 (kept, never deleted)"
chk "$S_NEW" 0 "#545 …after which the lineage is declared again" '^declared=yes$' '^mode=solo-dev$'
# The same for an off: a 2.2 tombstone sets the pre-2.2 records aside as well.
reset; desk cond "$S_OLD"; declare_s "$S_OLD" "@declare ludicrous" >/dev/null; setjson "$(recfile "$S_OLD")" '.v = 2'
desk cond "$S_NEW" "" "" "$S_OLD"; tx "$S_NEW" "work"; tx "$S_NEW" "@declare off"; rec "$S_NEW" "@declare off" >/dev/null
[ -f "$(recfile "$S_OLD").pre22" ] && ok || bad "#545 a 2.2 '@declare off' sets the pre-2.2 record aside too"
chk "$S_NEW" 1 "#545 …and the lineage reads revoked" '^reason_code=revoked$'
# Vend day: a lineage holding ONLY pre-2.2 records keeps the old same-day rule.
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null; setjson "$(recfile "$S_A")" '.v = 2'
chk "$S_A" 0 "#545 (vend day) a lineage of pre-2.2 records only is still declared today" '^declared=yes$' '^persists=no$'
# #532 is DEFERRED: a same-mode re-declare carries nothing.
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null; desk mid "$C2" cond "" "" "chip two"
sleep 2; tx "$S_A" "@declare solo-dev"; out=$(rec "$S_A" "@declare solo-dev")
lacks "#532 deferred: nothing is carried" "$out" 'CARRIED'
has "#532 deferred: the chip is listed as lost, with the +children fix" "$out" 'LOST INHERITANCE.*local_mid' '\+children'
# After a fork, a MODE CHANGE whose record never landed fails closed, for the
# session and for its chips — the earlier mode must not hold for good (codex
# fix-only check 3, verified High).
reset; desk cond "$S_OLD"; declare_s "$S_OLD" "@declare ludicrous" >/dev/null
desk cond "$S_NEW" "" "" "$S_OLD"
sed "s/$S_OLD/$S_NEW/g" "$TX/$S_OLD.jsonl" > "$TX/$S_NEW.jsonl"; pub "$S_NEW"
desk kid "$C1" cond
chk "$S_NEW" 0 "(control) after a fork the lineage's ludicrous holds" '^declared=yes$' '^mode=ludicrous$'
chk "$C1" 0 "(control) …and the chip inherits it" '^source=inherited$'
tx "$S_NEW" "@declare solo-dev"; pub "$S_NEW"     # typed; its record never written
chk "$S_NEW" 1 "#545 an UNRECORDED mode change after a fork fails closed (never the earlier mode for good)" '^declared=no$' '^reason_code=superseded_unrecorded$'
chk "$C1" 1 "#545 …and the chip inherits nothing" '^declared=no$' '^reason_code=conductor_superseded_unrecorded$'
# The same check compares the SCOPE: a bare same-mode re-declare whose record
# never landed, over a +children record, fails closed too (codex fix-only check 4).
reset; desk cond "$S_OLD"; declare_s "$S_OLD" "@declare solo-dev +children" >/dev/null
desk cond "$S_NEW" "" "" "$S_OLD"
sed "s/$S_OLD/$S_NEW/g" "$TX/$S_OLD.jsonl" > "$TX/$S_NEW.jsonl"
chk "$S_NEW" 0 "(control) after a fork the lineage's +children declaration holds" '^declared=yes$' '^scope=children$'
tx "$S_NEW" "@declare solo-dev"     # typed; its record never written
chk "$S_NEW" 1 "#545 an UNRECORDED scope change after a fork fails closed too" '^declared=no$' '^reason_code=superseded_unrecorded$' "'@declare solo-dev'"
# After a fork, a CURRENT transcript that cannot be read is UNKNOWN, never
# "matches" (codex fix-only check 4, verified High: it failed OPEN).
reset; desk cond "$S_OLD"; declare_s "$S_OLD" "@declare ludicrous" >/dev/null
desk cond "$S_NEW" "" "" "$S_OLD"; desk kid "$C1" cond
sed "s/$S_OLD/$S_NEW/g" "$TX/$S_OLD.jsonl" > "$TX/$S_NEW.jsonl"
chk "$S_NEW" 0 "(control) the forked conductor, its current transcript readable, is declared" '^declared=yes$'
chk "$C1" 0 "(control) …and its chip inherits" '^source=inherited$'
rm -f "$TX/$S_NEW.jsonl"
CHK_NO_TX=1 chk "$S_NEW" 3 "#545 after a fork, a MISSING current transcript is unknown (an unrecorded downgrade cannot be ruled out)" '^declared=unknown$' '^reason_code=transcript_unreadable$'
chk "$C1" 3 "#545 …and the chip inherits nothing from that conductor" '^declared=unknown$' '^reason_code=conductor_transcript_unreadable$'
printf '{not json\n' > "$TX/$S_NEW.jsonl"
chk "$S_NEW" 3 "#545 …and so is an UNPARSEABLE current transcript" '^declared=unknown$' '^reason_code=transcript_unreadable$'
chk "$C1" 3 "#545 …for the chip too" '^declared=unknown$' '^reason_code=conductor_transcript_unreadable$'
# A chip whose OWN lineage is mixed never borrows its conductor's authority
# (codex fix-only check 4, verified High: pre22_record was "none", and "none"
# falls through to inheritance).
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null
desk kid "$C1" cond "" "$C2"; tx "$C2" "work"   # a restarted chip keeps its earlier transcript
chk "$C1" 0 "(control) a chip spawned after the declaration inherits" '^source=inherited$'
declare_s "$C1" "@declare solo-dev" >/dev/null
jq ".v = 2 | .sid = \"$C2\"" "$(recfile "$C1")" > "$(recfile "$C2")"
[ -s "$(recfile "$C2")" ] && ok || bad "#545 setup: the chip's pre-2.2 record was not written — the case would test nothing"
chk "$C1" 3 "#545 a chip whose own lineage holds a v3 and a pre-2.2 record is unknown: the conductor's authority is NOT inherited" '^declared=unknown$' '^reason_code=pre22_record$'
# Inheriting needs the chip's OWN state READ: the class of the two Highs above.
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null; desk kid "$C1" cond
chk "$C1" 0 "(control) the chip inherits" '^source=inherited$'
rm -f "$TX/$C1.jsonl"
CHK_NO_TX=1 chk "$C1" 3 "#545 a chip whose own transcript cannot be found inherits nothing (an unrecorded '@declare off' there cannot be ruled out)" '^declared=unknown$' '^reason_code=own_transcript_unreadable$'
printf '{not json\n' > "$TX/$C1.jsonl"
chk "$C1" 3 "#545 …nor one whose own transcript cannot be parsed" '^declared=unknown$' '^reason_code=own_transcript_unreadable$'
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null; desk kid "$C1" cond
declare_s "$C1" "@declare off" >/dev/null; setjson "$(recfile "$C1")" '.mode = "solo-dev"'
rm -f "$TX/$C1.jsonl"
CHK_NO_TX=1 chk "$C1" 3 "#545 a chip whose own record's transcript is missing inherits nothing" '^declared=unknown$' '^reason_code=own_transcript_missing$'
# A declaration the chip's human typed whose record never landed is its latest
# intent: the conductor's (perhaps broader) mode is never inherited over it
# (codex fix-only check 5, verified High). Fail closed, grant nothing.
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null; desk kid "$C1" cond
tx "$C1" "work"
chk "$C1" 0 "(control) a chip with a readable transcript and no declaration turn inherits" '^source=inherited$'
tx "$C1" "@declare bug-bash"
chk "$C1" 1 "#545 a chip whose own '@declare bug-bash' was never recorded does NOT inherit the conductor's solo-dev" '^declared=no$' '^reason_code=own_declaration_unrecorded$'
tx "$C1" "@declare solo-dev +children"
chk "$C1" 1 "#545 …nor when the unrecorded declaration names the conductor's own mode (grant nothing: the human retypes it)" '^declared=no$' '^reason_code=own_declaration_unrecorded$'
# Two transcripts for one id cannot be told apart, so neither is trusted.
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null; desk kid "$C1" cond
tx "$C1" "work"
mkdir -p "$TX/../ptx-dup"; cp "$TX/$C1.jsonl" "$TX/../ptx-dup/$C1.jsonl"
chk "$C1" 3 "#545 a chip whose id has TWO transcripts (find order would pick one) inherits nothing" '^declared=unknown$' '^reason_code=own_transcript_unreadable$'
rm -rf "$TX/../ptx-dup"
chk "$C1" 0 "(control) …and inherits once the duplicate is gone" '^source=inherited$'
# EVERY transcript of a lineage is read, not only the current one (codex fix-only
# check 6, verified High). The conductor declared under S_OLD; a fork (S_MID) took
# '@declare off', whose tombstone write failed; a restart or rewind from BEFORE the
# off (S_NEW) copies S_OLD's turns, so its own transcript shows the declaration.
S_MID="b0b0b0b0-0000-0000-0000-000000000003"; S_ANC="b0b0b0b0-0000-0000-0000-000000000004"
lin_setup() { # lin_setup <turn typed in S_MID, or ''>
  reset; desk cond "$S_OLD"; declare_s "$S_OLD" "@declare solo-dev +children" >/dev/null
  sed "s/$S_OLD/$S_MID/g" "$TX/$S_OLD.jsonl" > "$TX/$S_MID.jsonl"; tx "$S_MID" "work"
  [ -n "$1" ] && tx "$S_MID" "$1"
  sed "s/$S_OLD/$S_NEW/g" "$TX/$S_OLD.jsonl" > "$TX/$S_NEW.jsonl"; tx "$S_NEW" "go on"
  desk cond "$S_NEW" "" "" "$S_OLD,$S_MID"; desk kid "$C1" cond; tx "$C1" "work"   # priors oldest first
}
lin_setup ''
chk "$S_NEW" 0 "(control) a lineage whose fork typed no declaration holds" '^declared=yes$' '^source=own$'
chk "$C1" 0 "(control) …and the chip inherits it" '^source=inherited$'
lin_setup "@declare off"
chk "$S_NEW" 1 "#545 an UNRECORDED '@declare off' in an earlier fork is honoured after a rewind from before it" '^declared=no$' '^reason_code=revoked_unrecorded$' "$S_MID"
chk "$C1" 1 "#545 …and the chip inherits nothing" '^declared=no$' '^reason_code=conductor_revoked_unrecorded$' "$S_MID"
lin_setup "@declare bug-bash"
chk "$S_NEW" 1 "#545 an UNRECORDED mode change in an earlier fork fails closed after a rewind" '^declared=no$' '^reason_code=superseded_unrecorded$' "@declare bug-bash"
chk "$C1" 1 "#545 …and the chip inherits nothing" '^declared=no$' '^reason_code=conductor_superseded_unrecorded$'
lin_setup "@declare solo-dev +children"
chk "$S_NEW" 0 "(control) re-typing the record's own declaration in the fork changes nothing" '^declared=yes$'
lin_setup "@declare solo-dev"
chk "$S_NEW" 1 "#545 a bare same-mode declaration in an earlier fork, over a +children record, fails closed (the scope counts)" '^declared=no$' '^reason_code=superseded_unrecorded$'
lin_setup ''; rm -f "$TX/$S_MID.jsonl"
chk "$S_NEW" 3 "#545 a NEWER lineage transcript that is gone cannot be ordered: unknown" '^declared=unknown$' '^reason_code=lineage_transcript_unreadable$' "$S_MID"
chk "$C1" 3 "#545 …and the chip inherits nothing" '^declared=unknown$' '^reason_code=conductor_lineage_transcript_unreadable$'
lin_setup ''; mkdir -p "$TX/../ptx-dup"; cp "$TX/$S_MID.jsonl" "$TX/../ptx-dup/$S_MID.jsonl"
chk "$S_NEW" 3 "#545 a lineage id with TWO transcripts cannot be ordered: unknown" '^declared=unknown$' '^reason_code=lineage_transcript_unreadable$'
rm -rf "$TX/../ptx-dup"
# An id OLDER than the declaring one ended before the declaration was typed: its
# transcript may be gone (the harness cleans up), and that refuses nothing.
reset; desk cond "$S_OLD" "" "" "$S_ANC"; declare_s "$S_OLD" "@declare solo-dev" >/dev/null
chk "$S_OLD" 0 "(control) an OLDER lineage id whose transcript is gone refuses nothing" '^declared=yes$'
# …but one that still exists is read, wherever it sits (its time decides). The
# turn is stamped 3 s on, so a fast machine never puts it in the record's second.
TX_TS=$(iso_at 0 3) tx "$S_ANC" "@declare off"
chk "$S_OLD" 1 "#545 an older-listed transcript written AFTER the record is read: its unrecorded off revokes" '^declared=no$' '^reason_code=revoked_unrecorded$'
# ONE SECOND (#791 CI): recorded_epoch and turn stamps are whole seconds. On a fast
# machine the off typed just before a re-declaration shares the record's second; it
# is placed by the transcript's order, never read as later. Every turn is restamped
# to the record's own second, so this holds on any machine.
stamp_all() { "$PY" -c 'import json,sys,time
p,e=sys.argv[1],int(sys.argv[2]); rows=[json.loads(l) for l in open(p)]
for r in rows:
  if "timestamp" in r: r["timestamp"]=time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime(e))
open(p,"w").write("".join(json.dumps(r)+"\n" for r in rows))' "$1" "$2"; }
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null
tx "$S_A" "@declare off"; rec "$S_A" "@declare off" >/dev/null
tx "$S_A" "@declare solo-dev"; rec "$S_A" "@declare solo-dev" >/dev/null
stamp_all "$TX/$S_A.jsonl" "$(jq -r .recorded_epoch "$(recfile "$S_A")")"
chk "$S_A" 0 "#791 an off typed BEFORE a re-declaration in the same second does not revoke it" '^declared=yes$' '^source=own$'
desk kid "$C1" cond; tx "$C1" "work"
chk "$C1" 0 "#791 …and a chip started after the re-declaration inherits it" '^source=inherited$'
# near-miss: an off typed AFTER the re-declaration in that same second (its write
# failed) is later by the transcript's order, and revokes.
tx "$S_A" "@declare off"
stamp_all "$TX/$S_A.jsonl" "$(jq -r .recorded_epoch "$(recfile "$S_A")")"
chk "$S_A" 1 "#791 an unrecorded off AFTER the re-declaration in the same second still revokes" '^declared=no$' '^reason_code=revoked_unrecorded$'
# Another transcript of the lineage holds no copy of the record's turn, so it is
# placed by its second: the record's own second is earlier, the next one is later.
reset; desk cond "$S_OLD" "" "" "$S_ANC"; declare_s "$S_OLD" "@declare solo-dev" >/dev/null
E=$(jq -r .recorded_epoch "$(recfile "$S_OLD")")
tx "$S_ANC" "@declare off"; stamp_all "$TX/$S_ANC.jsonl" "$E"
chk "$S_OLD" 0 "#791 an off in ANOTHER lineage transcript stamped in the record's own second is earlier (a fork's copy)" '^declared=yes$'
stamp_all "$TX/$S_ANC.jsonl" "$((E + 1))"
chk "$S_OLD" 1 "#791 (near-miss) the same off one second later revokes" '^declared=no$' '^reason_code=revoked_unrecorded$'
# The #499 fork case in one second (#791 CI, job 147800903028): declare and off in
# S_OLD, a fork to S_NEW, a re-declaration there (gen 3). S_OLD is the OLDER id:
# its first '@declare solo-dev' shares the record's text and second, but an older
# id never holds the record's turn, so it is not taken for it and the off after it
# is earlier.
reset; desk cond "$S_OLD"; declare_s "$S_OLD" "@declare solo-dev" >/dev/null
tx "$S_OLD" "@declare off"; rec "$S_OLD" "@declare off" >/dev/null
desk cond "$S_NEW" "" "" "$S_OLD"; sed "s/$S_OLD/$S_NEW/g" "$TX/$S_OLD.jsonl" > "$TX/$S_NEW.jsonl"
tx "$S_NEW" "@declare solo-dev"; rec "$S_NEW" "@declare solo-dev" >/dev/null
E=$(jq -r .recorded_epoch "$(recfile "$S_NEW")")
stamp_all "$TX/$S_OLD.jsonl" "$E"; stamp_all "$TX/$S_NEW.jsonl" "$E"
chk "$S_NEW" 0 "#791 #499 in one second: the fork's re-declaration (gen 3) decides over the older id's declare + off" '^declared=yes$' "^authority=$S_NEW\$"
# near-miss: an unrecorded off in the older id one second AFTER the record revokes
tx "$S_OLD" "@declare off"; "$PY" - "$TX/$S_OLD.jsonl" "$((E + 1))" <<'PYX'
import json,sys,time
p,e=sys.argv[1],int(sys.argv[2]); rows=[json.loads(l) for l in open(p)]
rows[-1]["timestamp"]=time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime(e))
open(p,"w").write("".join(json.dumps(r)+"\n" for r in rows))
PYX
chk "$S_NEW" 1 "#791 #499 (near-miss) an off typed in the older id AFTER the re-declaration still revokes" '^declared=no$' '^reason_code=revoked_unrecorded$'
# The same-id exception never covers a duplicate (codex fix-only check 6, Medium):
# verify_record read only the copy the record names.
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null
mkdir -p "$TX/../ptx-dup"; cp "$TX/$S_A.jsonl" "$TX/../ptx-dup/$S_A.jsonl"
chk "$S_A" 3 "#545 a declared session whose own id has TWO transcripts is unknown" '^declared=unknown$' '^reason_code=transcript_unreadable$'
desk kid "$C1" cond; tx "$C1" "work"
chk "$C1" 3 "#545 …and its chip inherits nothing" '^declared=unknown$' '^reason_code=conductor_transcript_unreadable$'
rm -rf "$TX/../ptx-dup"
# A chip's EARLIER CLI ids are read too (the class sweep): an unrecorded
# declaration typed before a restart still refuses inheritance.
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null
desk kid "$C1" cond "" "$C2"; tx "$C1" "work"; tx "$C2" "work"
chk "$C1" 0 "(control) a restarted chip whose earlier id typed no declaration inherits" '^source=inherited$'
tx "$C2" "@declare bug-bash"
chk "$C1" 1 "#545 a chip whose EARLIER id holds an unrecorded '@declare bug-bash' inherits nothing" '^declared=no$' '^reason_code=own_declaration_unrecorded$' "$C2"
rm -f "$TX/$C2.jsonl"
chk "$C1" 3 "#545 …and one whose earlier id's transcript is gone inherits nothing" '^declared=unknown$' '^reason_code=own_transcript_unreadable$'
# A schema version that is not a version is never read as legacy v1.
reset; desk cond "$S_OLD"; declare_s "$S_OLD" "@declare ludicrous" >/dev/null
desk cond "$S_NEW" "" "" "$S_OLD"; sleep 2; declare_s "$S_NEW" "@declare solo-dev" >/dev/null
for _bv in '"x"' '0' '"3a"' '"00"' '"03"'; do
  setjson "$(recfile "$S_NEW")" ".v = $_bv"
  chk "$S_NEW" 3 "#545 a record whose .v is $_bv is unreadable (fail closed), never a lapsed v1 that lets the older v3 decide" '^declared=unknown$' '^reason_code=record_unreadable$'
done
# The recorder's generation counts lapsed records too.
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null
setjson "$(recfile "$S_A")" '.v = 2 | .gen = 5'
at_day 1; tx_at "$S_A" "@declare solo-dev" 1; out=$(rec "$S_A" "@declare solo-dev")
[ "$(jq -r .gen "$(recfile "$S_A")")" = 6 ] && ok || bad "#545 the generation counts a lapsed pre-2.2 record (want 6, got $(jq -r .gen "$(recfile "$S_A")"))"
real_clock
# keep after an unrecorded off keeps nothing.
reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null
tx "$S_A" "@declare off"; tx "$S_A" "@declare keep"; out=$(rec "$S_A" "@declare keep")
has "#545 '@declare keep' after an unrecorded off is refused, and says what to retype" "$out" "NOT RECORDED: .@declare keep. keeps nothing here: your latest declaration in this session is '@declare off'"
# An unreadable record is superseded only on a deciding record's TRUSTWORTHY time.
reset; desk cond "$S_NEW" "" "" "$S_OLD"
mkdir -p "$LETTUCE_STATE_DIR/declarations"; printf '{not json' > "$(recfile "$S_OLD")"
sleep 2; declare_s "$S_NEW" "@declare solo-dev" >/dev/null
chk "$S_NEW" 0 "(control) superseded on the record's own time" '^declared=yes$'
setjson "$(recfile "$S_NEW")" '.recorded_epoch = (.recorded_epoch + 100000)'
chk "$S_NEW" 3 "#545 an inflated recorded_epoch (it disagrees with recorded_at) supersedes nothing" '^declared=unknown$' '^reason_code=record_unreadable$'
# The epoch is trusted only when it agrees with recorded_at; the future-epoch
# refusal alone does not pin that. Here the epoch is NOT in the future and IS after
# the unreadable record was written: only the agreement check refuses it.
reset; desk cond "$S_NEW" "" "" "$S_OLD"
mkdir -p "$LETTUCE_STATE_DIR/declarations"; printf '{not json' > "$(recfile "$S_OLD")"
sleep 2; declare_s "$S_NEW" "@declare solo-dev" >/dev/null
_ra=$(jq -r .recorded_at "$(recfile "$S_NEW")")
_ra=$("$PY" -c 'import datetime,sys
t=datetime.datetime.strptime(sys.argv[1],"%Y-%m-%dT%H:%M:%S%z")-datetime.timedelta(seconds=10)
print(t.strftime("%Y-%m-%dT%H:%M:%S%z"))' "$_ra")
setjson "$(recfile "$S_NEW")" ".recorded_at = \"$_ra\""
chk "$S_NEW" 3 "#545 a recorded_epoch 10 s off its recorded_at (not future, after the unreadable record) supersedes nothing" '^declared=unknown$' '^reason_code=record_unreadable$'
# J. The session-start hook: the reminder and the ask-once.
SC="$HOOKS_DIR/session-context.sh"
if [ -r "$SC" ]; then
  sc() { printf '{"session_id":"%s","hook_event_name":"SessionStart","source":"startup"}' "$1" | bash "$SC" 2>/dev/null; }
  reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev +children" >/dev/null; pub "$S_A"
  out=$(sc "$S_A")
  has "#545 session start (declared, not due): says since when and that it persists" "$out" "DECLARED 'solo-dev \\+children' since $D0"
  lacks "#545 …and asks nothing" "$out" 'Keep it\?'
  at_day 8; out=$(sc "$S_A")
  has "#545 session start 8 days on: the conductor is told to ask ONE keep-it question" "$out" "You're still on .solo-dev \\+children. since $D0\\. Keep it\\?" '@declare keep' '@declare off' 'never revokes'
  has "#545 …and the reminder shows the ludicrous sweep state (an empty ledger: clear)" "$out" 'REMINDER .*sweep=clear'
  # A ledger entry this suite's gh cannot answer for is OWED (the sweep's rule: unknown is not paid), never clear.
  bash "$DECL" ledger-add --pr 5 --dir "$CLAUDE_PROJECT_DIR" >/dev/null 2>&1
  out=$(sc "$S_A")
  has "#545 …with an unanswered ledger entry the reminder says sweep=owed, with the count" "$out" 'REMINDER .*sweep=owed: 1 merged \[ludicrous\] PR'
  out=$(bash "$DECL" status --session "$S_A" --dir "$CLAUDE_PROJECT_DIR" 2>&1)
  has "#545 status --session shows the sweep state too" "$out" '^sweep=owed$' '^sweep_owed=1$'
  rm -rf "$LETTUCE_STATE_DIR/ludicrous-ledger"
  out=$(bash "$DECL" status --dir "$CLAUDE_PROJECT_DIR" 2>&1)
  has "#545 status (all records) shows the sweep state" "$out" 'ludicrous sweep ledger: sweep=clear sweep_owed=0'
  real_clock
  desk kid "$C1" cond "$(ms_at 0 60)"
  at_day 8; out=$(sc "$C1")
  lacks "#545 a chip never gets the keep-it question (it is the conductor's)" "$out" 'Keep it\?'
  real_clock
  reset; desk cond "$S_A"; tx "$S_A" "work"
  out=$(sc "$S_A")
  has "#685 a top-level session with NO declaration asks the human ONCE to declare their default workflow" "$out" 'NOT declared' 'ask the human ONCE' '@declare <mode>'
  desk kid "$C1" cond; tx "$C1" "work"
  out=$(sc "$C1")
  # The control first: a chip with no readable transcript reads unknown and never
  # reaches the ask-once branch, so 'lacks' alone would pass vacuously.
  has "#685 (control) an undeclared chip with a readable transcript reads NOT declared" "$out" 'NOT declared'
  lacks "#685 a chip (it has a conductor) is not told to ask" "$out" 'ask the human ONCE'
  reset; desk cond "$S_A"; declare_s "$S_A" "@declare solo-dev" >/dev/null
  tx "$S_A" "@declare off"; rec "$S_A" "@declare off" >/dev/null; pub "$S_A"
  out=$(sc "$S_A")
  has "#685 (control) after '@declare off' the session reads NOT declared" "$out" 'NOT declared'
  lacks "#685 …and is NOT told to ask the human to declare again (an off is a decision)" "$out" 'ask the human ONCE'
else
  bad "#545 session-context.sh not found beside declaration.sh ($SC)"
fi
real_clock
fi
echo "----------------------------------------"
echo "declaration tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
