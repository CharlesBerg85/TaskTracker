#!/usr/bin/env bash
# closeout-inputs.sh 2.7 — close-out reads its OWN inputs with code (LCX 1.9h, #477,
# #555; v2 relay, queue drain and no-PR prep: LCX 1.9r, #597, #602, #592; the records
# PR and the executor on disk: #801; the vend class as of the merge: #856; per-PR
# record files: #862; the canon clone authenticated and fresh: #849).
#
# 2.6 (#849): the vend fact trusts the canon clone only once canon_clone_ok (the
# VEND-CLASS-TRUSTED block) has proven its origin is canon and its origin/main fresh, so
# a clone left at V no longer reads as "V was the tip at the merge".
#
# 2.5 (#862): observations are the frozen _observations-log.md PLUS every
# docs/orchestration/records/observations/*.md (drain, the id high-water, base and branch
# CARRIED lines); the HANDOFF judged is the branch's own record,
# docs/orchestration/records/handoff/<branch-slug>.md; and prep relays frozenTouched, the
# changed paths whose merge-base or base-tip copy carries the frozen-history marker.
#
# WHY THIS EXISTS. The workflow runtime close-out.js runs in has no filesystem,
# no `require` and no child_process (OBS-254, #375). So every input it judged —
# the carry queue, `gh pr view`, the router's answer — reached it as text an
# AGENT retyped into a schema field. Agents retype badly at size:
#   · LAMP #148, LMZ #238: a valid JSONL carry refused as "line N is not JSON",
#     with N moving between runs. The file was fine; the copy was mangled.
#   · LMZ #222/#228/#235: an 11 KB PR body came back as "<PR #235 body, long;
#     see full gh output>", and the run reported a spurious "merged without the
#     review its route requires (undetermined)".
# A copy cannot be made verbatim by asking harder. What CAN be done is to (1) shrink
# what has to be copied to the few facts code judges, and (2) make every copy
# carry a sha256 computed HERE, from the real bytes, so close-out.js can tell a
# faithful copy from a mangled one and fail closed on the second.
#
# 2.0 (LCX 1.9r). Five LMZ repros on #597 showed (1) was not enough: the relay still
# GREW, because the carry queue was append-only and never drained (49 ids, 48 of them
# already CARRIED on main), and every prep repeated each queued id's full CARRIED line
# twice. Line 2 reached ~49 KB and came back truncated, re-hashed, or HTML-escaped
# (`&lt;`). So 2.0:
#   · DRAINS the queue: an id whose well-formed CARRIED line is on origin's DEFAULT
#     branch leaves the queue (never a PR base: a parent branch may never merge). Every
#     removed line is first APPENDED to `<common>/lettuce/closeout-carry.drained`, so
#     the drain is undoable and post's id allocation can see ids it no longer queues
#     (re-using one would make a NEW finding look already CARRIED — the bug the 1.9r
#     reviews caught before it shipped).
#   · relays CARRIED facts as [id, outcome] pairs, file lists prefiltered to the paths
#     a judge reads, and repeated marker lines folded, under one size budget;
#   · relays line 2 as BASE64 of the JSON (no < > & " ' \ survives to be escaped), with
#     the JSON's sha256 and byte count on line 1. The unfiltered facts go to
#     `<common>/lettuce/closeout-inputs/<key>.json` — a debugging artifact; no judge
#     reads it.
#
# Usage (exit codes in the table below; the quickstart is in .claude/workflows/README.md):
#   closeout-inputs.sh carry [--worktree <dir>] [--drain [--offline]]
#       READ-ONLY since 2.1 (#671, LMZ OBS-306): prints the queue and changes nothing.
#       `--drain` drains first (as 2.0's carry always did); `--no-drain` is accepted, a no-op.
#       It prints the queue for the caller to pass as args.carry, verbatim:
#       {"closeoutCarry":1,"path":…,"absent":false,"bytes":N,"sha256":…,"text":…[,"drained":[…]][,"drainError":…]}
#   closeout-inputs.sh drain [--worktree <dir>] [--dry-run] [--offline]
#       e.g. `closeout-inputs.sh drain --dry-run`, then `closeout-inputs.sh drain`
#   closeout-inputs.sh undrain <id> [--worktree <dir>]      e.g. `undrain C230-1`
#   closeout-inputs.sh append --from <file> [--worktree <dir>]
#   closeout-inputs.sh unlock --force [--worktree <dir>]
#   closeout-inputs.sh post --pr <n> [--no-drain] [--records-pr <n>]
#       --records-pr (2.3, #801): the PR the work PR's records merged in, when the work PR
#       merged before prep. Its state, base, file list and whether it names #<pr> ride too.
#   closeout-inputs.sh vend --pr <n>
#       2.4 (#856): is the merged PR class vend, as of its merge? One JSON line: null (the
#       head carries no .claude/vend-record.tsv: an ordinary PR), {"ok":true,"canonSha":…,
#       "n":N,"head":…,"mergedAt":…}, or {"ok":false,"why":…}. post bundles carry the same
#       fact as "vend"; close-out.js's probe arm reads this mode.
#   closeout-inputs.sh executor [--worktree <dir>]
#       2.3 (#801, OBS-1361-C): prints "close-out.js <version>|none|absent <path>" for the
#       checkout's OWN .claude/workflows/close-out.js. post/prep bundles carry the same fact,
#       and close-out.js refuses to certify a run whose version differs from it.
#   closeout-inputs.sh prep --pr <n> [--worktree <dir>] [--handoff-source <path>] [--handoff-tail <bytes>] [--carry-filed <ids>]
#   closeout-inputs.sh prep --no-pr --base origin/<branch> [--head <branch>] [--check] [same options as prep]
#   closeout-inputs.sh --version
#   post/prep print the INPUTS BUNDLE the close-out agent runs LAST and returns verbatim
#   in evidence.inputs. Two lines:
#         closeout-inputs v2 sha256=<sha256 of the JSON> bytes=<UTF-8 bytes of the JSON>
#         <base64 of the JSON: the facts close-out.js judges>
#
# CANONICAL TEXT. The carry's hash is over the content with every CR removed and the
# trailing newlines dropped — exactly what bash's `$(…)` yields after `tr -d '\r'`,
# and what close-out.js's closeoutCanonText computes.
#
# EXIT CODES
#   0  done (post/prep: always, once arguments parse — a failed command is RECORDED in
#      the bundle's "errors", never left out, because an omitted fact reads as empty)
#   2  usage, or a refused --no-pr/--base/--head (each prints its own reason and fix)
#   3  the queue exists but cannot be read
#   4  drain: origin's default branch, or its observations log, cannot be read, or its
#      fetch failed (PARTIAL: nothing drained; exit 0 until 2.1, #671)
#   5  the queue lock is held, or the queue changed during a drain/append (re-run)
#   6  undrain: no drained line for that id
#   7  append: refused input (a malformed line, or an id already queued differently)
#
# THE CARRIED GRAMMAR lives here AND in close-out.js (carriedIds); the parity corpus in
# closeout-inputs.test.sh pins them equal. A line files id C<P>-k only when it starts
# `CARRIED C<P>-k (from PR #P): ` and the rest holds a non-space, then [ \t]+(—|-)[ \t]+,
# then `RESOLVED: ` or `PARKED: ` and a non-space; the LEFTMOST such separator gives the
# outcome, and of several lines for one id the LAST wins. Whitespace is [ \t] only, so
# nothing matches across a line, in either copy.
#
# RESIDUALS, stated rather than implied away:
#   · a 3.x executor's caller appends with `>>`, outside the lock: an append landing
#     between a drain's re-hash and its `mv` is lost (a millisecond window, migration only);
#   · post's id high-water reads THIS clone's queue, drain log and local default ref; a
#     post re-run from another clone with a stale origin/main could reuse an id;
#   · `.drained` grows by one line per drained finding; nothing rotates it;
#   · post's FETCH_HEAD check (2.1, #671) matches origin/<default>'s line to the ref's commit,
#     but FETCH_HEAD carries no per-line time: after `git fetch --append` of another branch,
#     an OLD default-branch line still sits in a freshly-touched file (#681 codex r1, advisory).
#     The ref and the line then agree on a commit that may predate a revert; `drain` fetches;
#   · a sibling worktree draining between this lane's `carry` and its bundle changes the
#     queue's sha: the judge refuses ("re-read it") and a fresh `carry` resolves it.
set -u
# #909: no git read in this process honours a replacement ref (refs/replace/,
# `git replace --graft`), a grafts file, or an inherited GIT_REPLACE_REF_BASE or
# GIT_GRAFT_FILE. Each rewrites the LOCAL object graph, so a substituted tree or a
# rewired parent could change what this script decides about a commit (the guard
# admin-merge-gate.sh 1.32 carries, #868). Exported, so every child git inherits it.
unset GIT_REPLACE_REF_BASE
export GIT_NO_REPLACE_OBJECTS=1 GIT_GRAFT_FILE=/nonexistent/lettuce-no-grafts
export LC_ALL=C

CLOSEOUT_INPUTS_VERSION=2.7
# The relay budget: bytes of line 2 (the base64 text). close-out.js holds the same
# constant (a test pins them equal). Set from measurement (LCX 1.9r, 2026-10-13): the
# largest relays seen were post on lettuce-codex #577 (1536 B), LMZ's real queue after the
# drain (no-PR prep, 1256 B) and an UNdrained 47-id prep (2864 B, the test fixture); LMZ's
# judged PR lines stay under 0.5 KB. 2 × 2864, rounded up to a power of two, is 8192.
CLOSEOUT_RELAY_BUDGET=8192

case "${BASH_SOURCE[0]}" in
  */*) HERE="${BASH_SOURCE[0]%/*}" ;;
  *)   HERE=. ;;
esac

die() { printf 'closeout-inputs: %s\n' "$1" >&2; exit "${2:-2}"; }
note() { printf 'closeout-inputs: %s\n' "$1" >&2; }

# ── JSON, built without a process per value ──────────────────────────────────
# Same escaping as route-from-diff.sh's emitter: backslash first, then the named
# escapes, then \u00XX for any other control byte (DEL included). Bytes >= 0x80
# pass through, so UTF-8 text stays UTF-8.
jesc() {
  local s="$1" out="" n i c
  s=${s//\\/\\\\}; s=${s//\"/\\\"}
  s=${s//$'\b'/\\b}; s=${s//$'\f'/\\f}; s=${s//$'\n'/\\n}
  s=${s//$'\r'/\\r}; s=${s//$'\t'/\\t}
  case "$s" in
    *[[:cntrl:]]*)
      n=${#s}; i=0
      while [ "$i" -lt "$n" ]; do
        c="${s:$i:1}"; i=$((i+1))
        case "$c" in [[:cntrl:]]) printf -v c '\\u%04x' "'$c" ;; esac
        out="$out$c"
      done
      s="$out" ;;
  esac
  _j="\"$s\""
}
# jdec: the inverse of jesc for ONE string literal's inside (no surrounding quotes).
# Handles exactly what jesc emits: \" \\ \/ \b \f \n \r \t and \u00XX.
jdec() {
  local s="$1" out="" c h
  while [ -n "$s" ]; do
    c="${s:0:1}"
    if [ "$c" = '\' ]; then
      case "${s:1:1}" in
        '"') out="$out\""; s="${s:2}" ;;
        '\') out="$out\\"; s="${s:2}" ;;
        '/') out="$out/"; s="${s:2}" ;;
        b) out="$out"$'\b'; s="${s:2}" ;;
        f) out="$out"$'\f'; s="${s:2}" ;;
        n) out="$out"$'\n'; s="${s:2}" ;;
        r) out="$out"$'\r'; s="${s:2}" ;;
        t) out="$out"$'\t'; s="${s:2}" ;;
        u) h="${s:2:4}"; printf -v c "\\x${h:2:2}"; out="$out$c"; s="${s:6}" ;;
        *) out="$out$c"; s="${s:1}" ;;
      esac
    else
      out="$out$c"; s="${s:1}"
    fi
  done
  _d="$out"
}
jarr() {   # jarr <items…> -> _j = a JSON array of strings
  local out="" p
  for p in "$@"; do jesc "$p"; out="$out,$_j"; done
  _j="[${out#,}]"
}
ERRORS=""
# err builds with jesc, so it CLOBBERS _j: a caller that records an error sets its own
# _j AFTER calling err. (The first cut set _j=null first, and every failed field came
# out as its own name — "view":"view" — found by closeout-inputs.test.sh's gh outage.)
err() { jesc "$2"; local v="$_j"; jesc "$1"; ERRORS="$ERRORS,$_j:$v"; }

sha256() {   # stdin -> 64 hex chars
  if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -c1-64
  else shasum -a 256 | cut -c1-64; fi
}

with_timeout() {   # with_timeout <secs> <cmd…>; `timeout` is absent on stock macOS
  local s="$1"; shift
  if command -v timeout >/dev/null 2>&1; then timeout "$s" "$@"; else "$@"; fi
}

slugify() {   # slugify <name> -> _s: lowercase, anything outside [a-z0-9._-] -> '-'
  _s=$(printf '%s' "$1" | tr 'A-Z' 'a-z' | sed 's/[^a-z0-9._-]/-/g')
}

# A branch name this script will put in argv or a path: [A-Za-z0-9._/+-] and git's
# ref rules this class leaves reachable (close-out.js applies the same check to
# args.head/args.base, so a name that reaches here has passed both).
ref_name_ok() {
  case "$1" in ''|-*|*..*|*.|*//*|/*|*/) return 1 ;; esac
  case "$1" in *[!A-Za-z0-9._/+-]*) return 1 ;; esac
  local c rest="$1/"
  while [ -n "$rest" ]; do
    c="${rest%%/*}"; rest="${rest#*/}"
    case "$c" in ''|.*|*.lock) return 1 ;; esac
  done
  return 0
}

# ── arguments ────────────────────────────────────────────────────────────────
MODE="${1:-}"; [ $# -gt 0 ] && shift
PR=""; WT=""; HSRC=""; HTAIL=""; NOPR=""; BASE_ARG=""; HEAD_ARG=""; CHECK=""
NODRAIN=""; DRAIN=""; OFFLINE=""; DRYRUN=""; FROM=""; FORCE=""; CARRY_FILED=""; UNDRAIN_ID=""; RECPR=""
USAGE='usage: closeout-inputs.sh carry|drain|undrain <id>|append --from <file>|unlock --force|executor|post --pr <n> [--records-pr <n>]|prep (--pr <n> | --no-pr --base origin/<branch> [--head <branch>] [--check]) [options] | --version
  carry   [--worktree <dir>] [--drain [--offline]]      print the queue (read-only; --drain drains first)
  drain   [--worktree <dir>] [--dry-run] [--offline]    drop ids CARRIED on origin'"'"'s default branch
  undrain <id> [--worktree <dir>]                       restore a drained id from the undo log
  append  --from <file> [--worktree <dir>]              add queue lines under the lock
  unlock  --force [--worktree <dir>]                    remove a stuck queue lock
  executor [--worktree <dir>]                          which close-out.js the checkout carries (#801)
  vend    --pr <n>                                     is the merged PR class vend, as of its merge (#856)
  post    --pr <n> [--no-drain] [--records-pr <n>]     the inputs bundle after a merge
  prep    --pr <n> | --no-pr --base origin/<b> [--head <b>] [--check]
          [--worktree <dir>] [--handoff-source <path>] [--handoff-tail <bytes>] [--carry-filed <ids>]
Quickstart and exit codes: .claude/workflows/README.md, "Close-out quickstart".'
need() { [ $# -ge 2 ] && case "$2" in -*|'') false ;; esac || die "$1 needs a value"; }
while [ $# -gt 0 ]; do
  case "$1" in
    --pr)             need "$@"; PR="$2"; shift 2 ;;
    --worktree)       need "$@"; WT="$2"; shift 2 ;;
    --handoff-source) need "$@"; HSRC="$2"; shift 2 ;;
    --handoff-tail)   need "$@"; HTAIL="$2"; shift 2 ;;
    --carry-filed)    need "$@"; CARRY_FILED="$2"; shift 2 ;;
    --base)           need "$@"; BASE_ARG="$2"; shift 2 ;;
    --head)           need "$@"; HEAD_ARG="$2"; shift 2 ;;
    --from)           need "$@"; FROM="$2"; shift 2 ;;
    --records-pr)     need "$@"; RECPR="$2"; shift 2 ;;
    --no-pr)   NOPR=1; shift ;;
    --check)   CHECK=1; shift ;;
    --no-drain) NODRAIN=1; shift ;;
    --drain)   DRAIN=1; shift ;;
    --offline) OFFLINE=1; shift ;;
    --dry-run) DRYRUN=1; shift ;;
    --force)   FORCE=1; shift ;;
    -*) die "unknown argument '$1'"$'\n'"$USAGE" ;;
    *)  if [ "$MODE" = undrain ] && [ -z "$UNDRAIN_ID" ]; then UNDRAIN_ID="$1"; shift
        else die "unknown argument '$1'"$'\n'"$USAGE"; fi ;;
  esac
done
case "$MODE" in
  --version) printf 'closeout-inputs %s envelope v2\n' "$CLOSEOUT_INPUTS_VERSION"; exit 0 ;;
  carry|drain|append|unlock|executor) ;;
  undrain) case "$UNDRAIN_ID" in C[0-9]*-[0-9]*) case "$UNDRAIN_ID" in *[!C0-9-]*) die "undrain takes one id like C230-1, not '$UNDRAIN_ID'" ;; esac ;; *) die "undrain takes one id like C230-1"$'\n'"$USAGE" ;; esac ;;
  vend) case "$PR" in ''|*[!0-9]*) die "vend needs --pr <number>"$'\n'"$USAGE" ;; esac ;;
  post) case "$PR" in ''|*[!0-9]*) die "post needs --pr <number>"$'\n'"$USAGE" ;; esac
        # #801: the PR the work PR's records merged in. Digits only (it reaches argv and a jq regex).
        case "$RECPR" in '') ;; *[!0-9]*|0*) die "--records-pr takes a PR number, not '$RECPR'" ;; esac
        [ -n "$RECPR" ] && [ "$RECPR" = "$PR" ] && die "--records-pr names the work PR itself (#$PR): name the OTHER PR its records merged in" ;;
  prep)
    if [ -n "$NOPR" ]; then
      [ -z "$PR" ] || die "--pr and --no-pr are exclusive: a prep with a PR passes --pr <n> only"
      [ -n "$BASE_ARG" ] || die "--no-pr needs --base origin/<branch>: the remote-tracking branch this branch merges into (e.g. --base origin/main)"
    else
      case "$PR" in ''|*[!0-9]*) die "prep needs --pr <number>, or --no-pr --base origin/<branch> before the PR exists"$'\n'"$USAGE" ;; esac
      [ -z "$BASE_ARG$HEAD_ARG$CHECK" ] || die "--base, --head and --check go with --no-pr only; a prep with a PR reads them from the PR"
    fi ;;
  '') die "$USAGE" ;;
  *) die "unknown mode '$MODE'"$'\n'"$USAGE" ;;
esac
case "$HTAIL" in ''|*[!0-9]*) [ -z "$HTAIL" ] || die "--handoff-tail takes a byte count" ;; esac
[ "$MODE" = post ] && [ -n "$WT$HSRC$HTAIL$CARRY_FILED" ] && die "post takes --pr (and --no-drain) only: it writes no repo file, so it has no target"
# #671 (LMZ OBS-306): `carry` is READ-ONLY. It used to drain first, so a read for prep
# deleted 123 ids on a clone with only a stderr note. Draining is `drain`, or opt-in `--drain`.
# These two are about flag COMBINATIONS, which the per-mode allowlist below cannot see.
[ -n "$DRAIN$NODRAIN" ] && [ "$DRAIN" = "$NODRAIN" ] && die "--drain and --no-drain are exclusive"
[ "$MODE" = carry ] && [ -n "$OFFLINE" ] && [ -z "$DRAIN" ] && die "carry is read-only: --offline goes with --drain"
# ONE ALLOWLIST PER MODE (#671 LAWAP: `post --offline` was accepted and ignored; #681 codex
# r1, a verified High: `drain --no-drain` still drained and `unlock --dry-run --force` still
# unlocked). The first cut named the flags each mode was KNOWN to ignore — a deny-list,
# which always has a next case (OBS-368). Every mode now states what it TAKES; anything
# else is refused, never silently dropped.
case "$MODE" in
  carry)   _ok=" --worktree --drain --offline --no-drain " ;;
  drain)   _ok=" --worktree --dry-run --offline " ;;
  undrain) _ok=" --worktree " ;;
  append)  _ok=" --worktree --from " ;;
  unlock)  _ok=" --worktree --force " ;;
  post)    _ok=" --pr --no-drain --records-pr " ;;
  executor) _ok=" --worktree " ;;
  vend)    _ok=" --pr " ;;
  prep)    _ok=" --pr --no-pr --base --head --check --worktree --handoff-source --handoff-tail --carry-filed " ;;
  *)       _ok=" " ;;
esac
for _fv in "--pr:$PR" "--worktree:$WT" "--handoff-source:$HSRC" "--handoff-tail:$HTAIL" "--carry-filed:$CARRY_FILED" \
           "--base:$BASE_ARG" "--head:$HEAD_ARG" "--from:$FROM" "--no-pr:$NOPR" "--check:$CHECK" "--no-drain:$NODRAIN" \
           "--drain:$DRAIN" "--offline:$OFFLINE" "--dry-run:$DRYRUN" "--force:$FORCE" "--records-pr:$RECPR"; do
  _f="${_fv%%:*}"; _v="${_fv#*:}"
  [ -n "$_v" ] || continue
  case "$_ok" in *" $_f "*) ;; *) die "$MODE does not take $_f: it would be ignored, not obeyed"$'\n'"$USAGE" ;; esac
done
case "$MODE" in carry|drain|undrain|append|unlock|executor) [ -n "$HSRC$HTAIL$PR$NOPR$BASE_ARG$HEAD_ARG$CARRY_FILED" ] && die "$MODE takes no --pr/--no-pr/--base/--head/--handoff-*/--carry-filed" ;; esac
[ "$MODE" = append ] && [ -z "$FROM" ] && die "append needs --from <file> (one queue line per line)"
[ "$MODE" = unlock ] && [ -z "$FORCE" ] && die "unlock removes a lock another run may hold; pass --force to confirm"
CARRY_FILED_IDS=" "
if [ -n "$CARRY_FILED" ]; then
  _rest="$CARRY_FILED,"
  while [ -n "$_rest" ]; do
    _c="${_rest%%,*}"; _rest="${_rest#*,}"
    [ -z "$_c" ] && continue
    case "$_c" in C[0-9]*-[0-9]*) case "$_c" in *[!C0-9-]*) die "--carry-filed takes ids like C230-1,C230-2; got '$_c'" ;; esac ;; *) die "--carry-filed takes ids like C230-1,C230-2; got '$_c'" ;; esac
    CARRY_FILED_IDS="$CARRY_FILED_IDS$_c "
  done
fi

GIT=(git)
[ -n "$WT" ] && GIT=(git -C "$WT")

# THE EXECUTOR ON DISK (#801, OBS-1361-C). `Workflow({ name: 'close-out' })` loads the
# MAIN checkout's close-out.js, which can be older than the checkout the close-out is
# for. This reads the CLOSEOUT_EXECUTOR_VERSION constant out of the checkout's own copy
# (the --worktree, else the checkout this runs in) so close-out.js can compare it with
# the version that is running. -> _j = {"path":…,"version":"4.3"} | {"path":…,"absent":true}
# | {"path":…,"error":…}; EXEC_LINE = the one-line form the `executor` mode prints.
executor_fact() {
  local top f v
  EXEC_LINE=""
  if ! top=$("${GIT[@]}" rev-parse --show-toplevel 2>/dev/null) || [ -z "$top" ]; then
    jesc "git rev-parse --show-toplevel failed, so the checkout's close-out.js could not be located"; local e="$_j"
    _j="{\"path\":\"\",\"error\":$e}"; EXEC_LINE="close-out.js error <no checkout>"; return
  fi
  f="${top%/}/.claude/workflows/close-out.js"
  jesc "$f"; local pj="$_j"
  if [ ! -e "$f" ]; then _j="{\"path\":$pj,\"absent\":true}"; EXEC_LINE="close-out.js absent $f"; return; fi
  if [ ! -r "$f" ]; then
    jesc "not readable"; _j="{\"path\":$pj,\"error\":$_j}"; EXEC_LINE="close-out.js error $f"; return
  fi
  # The first assignment only; [0-9.] only, so nothing from the file reaches JSON unescaped.
  v=$(sed -n "s/^const CLOSEOUT_EXECUTOR_VERSION = '\([0-9][0-9.]*\)'.*/\1/p" "$f" 2>/dev/null | head -n 1)
  _j="{\"path\":$pj,\"version\":\"$v\"}"
  EXEC_LINE="close-out.js ${v:-none} $f"
}
# executor touches no state: answered before the queue is located or read.
if [ "$MODE" = executor ]; then executor_fact; printf '%s\n' "$EXEC_LINE"; exit 0; fi

# ── where the queue lives ────────────────────────────────────────────────────
COMMON=""; LDIR=""; CARRY_PATH=""; DRAINED_PATH=""; LOCK=""
if COMMON=$("${GIT[@]}" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) && [ -n "$COMMON" ]; then
  LDIR="${COMMON%/}/lettuce"
  CARRY_PATH="$LDIR/closeout-carry"; DRAINED_PATH="$LDIR/closeout-carry.drained"; LOCK="$LDIR/closeout-carry.lock"
fi

TMPE=$(mktemp 2>/dev/null || echo "${TMPDIR:-/tmp}/closeout-inputs.$$")
LOCK_TOKEN=""
cleanup() { rm -f "$TMPE"; lock_drop; }
trap cleanup EXIT

# ── THE LOCK (one for every queue writer; close-out.js's probe arm takes it too) ──
# mkdir is atomic everywhere this runs (Git Bash, macOS, Linux). The owner file names
# who holds it. A lock is broken ONLY when its owner is on THIS host and that pid is
# gone; another host's, or an unreadable owner, is never broken here — `unlock --force`.
LOCK_BROKEN=""; LOCK_ERR=""
lock_take() {   # lock_take <op> <tries> -> 0 held, 1 not (LOCK_ERR says why)
  local op="$1" tries="$2" t=0 o pid host start
  [ -n "$LOCK" ] || { LOCK_ERR="the git common dir is unknown, so the queue lock cannot be taken"; return 1; }
  mkdir -p "$LDIR" 2>/dev/null || { LOCK_ERR="cannot create $LDIR"; return 1; }
  while :; do
    if mkdir "$LOCK" 2>/dev/null; then
      LOCK_TOKEN="$$-$RANDOM$RANDOM-$(date +%s)"
      # #671 (LAWAP 3.0): the owner write was unchecked. A lock with no owner file can't be
      # dropped by lock_drop (no token to match) nor broken as stale (no pid), so every
      # later writer waited on it until `unlock --force`. A failed write releases the lock.
      if ! printf '%s %s %s %s %s\n' "$$" "${HOSTNAME:-$(hostname 2>/dev/null)}" "$op" "$(date +%s)" "$LOCK_TOKEN" > "$LOCK/owner" 2>/dev/null; then
        rm -rf "$LOCK" 2>/dev/null; LOCK_TOKEN=""
        LOCK_ERR="took the queue lock $LOCK but could not write its owner file, so it was released: nothing written"
        return 1
      fi
      return 0
    fi
    o=$(cat "$LOCK/owner" 2>/dev/null); pid=""; host=""; start=""
    [ -n "$o" ] && { set -- $o; pid="${1:-}"; host="${2:-}"; start="${4:-}"; }
    if [ -n "$pid" ] && [ "$host" = "${HOSTNAME:-$(hostname 2>/dev/null)}" ] && case "$pid" in *[!0-9]*) false ;; esac && ! kill -0 "$pid" 2>/dev/null; then
      rm -rf "$LOCK" 2>/dev/null
      LOCK_BROKEN="broke a stale queue lock left by dead pid $pid ($o)"
      note "$LOCK_BROKEN"
      continue
    fi
    t=$((t+1))
    if [ "$t" -ge "$tries" ]; then
      LOCK_ERR="the queue lock $LOCK is held by: ${o:-an unreadable owner} — retry when that run finishes; if no run holds it, \`closeout-inputs.sh unlock --force\`"
      return 1
    fi
    sleep 0.5 2>/dev/null || sleep 1
  done
}
lock_drop() {
  [ -n "$LOCK_TOKEN" ] || return 0
  case "$(cat "$LOCK/owner" 2>/dev/null)" in *" $LOCK_TOKEN") rm -rf "$LOCK" 2>/dev/null ;; esac
  LOCK_TOKEN=""
}

if [ "$MODE" = unlock ]; then
  [ -n "$LOCK" ] || die "git rev-parse --git-common-dir failed, so there is no lock path" 3
  if [ -d "$LOCK" ]; then
    o=$(cat "$LOCK/owner" 2>/dev/null)
    rm -rf "$LOCK" || die "could not remove $LOCK" 5
    printf 'unlocked %s (owner was: %s)\n' "$LOCK" "${o:-unreadable}"
  else
    printf 'no lock at %s\n' "$LOCK"
  fi
  exit 0
fi

# ── THE CARRIED GRAMMAR (see the header; close-out.js carriedIds is the other copy) ──
CARRIED_RE='^CARRIED (C([0-9]+)-[0-9]+) \(from PR #([0-9]+)\): (.*)$'
SEP_RE='^(.*[^ 	])[ 	]+(—|-)[ 	]+$'
NEXT_RE='^[^ 	]'
carried_outcome() {   # carried_outcome <rest of the line> -> _o = RESOLVED|PARKED|''
  local r="$1" off=0 s t ir ip i kw prefix after
  _o=""
  while :; do
    s="${r:$off}"; ir=-1; ip=-1
    case "$s" in *"RESOLVED: "*) t="${s%%RESOLVED: *}"; ir=${#t} ;; esac
    case "$s" in *"PARKED: "*) t="${s%%PARKED: *}"; ip=${#t} ;; esac
    if [ "$ir" -lt 0 ] && [ "$ip" -lt 0 ]; then return; fi
    if [ "$ip" -lt 0 ] || { [ "$ir" -ge 0 ] && [ "$ir" -lt "$ip" ]; }; then i=$((off+ir)); kw=RESOLVED
    else i=$((off+ip)); kw=PARKED; fi
    prefix="${r:0:$i}"; after="${r:$((i+${#kw}+2))}"
    if [[ $prefix =~ $SEP_RE ]] && [[ $after =~ $NEXT_RE ]]; then _o="$kw"; return; fi
    off=$((i+1))
  done
}
# carried_scan: stdin = a log -> stdout "id outcome" per filing line, in log order
# (a consumer that keeps the LAST line per id gets close-out.js's Map semantics).
carried_scan() {
  local l
  while IFS= read -r l || [ -n "$l" ]; do
    l="${l%$'\r'}"
    case "$l" in "CARRIED "*) ;; *) continue ;; esac
    [[ $l =~ $CARRIED_RE ]] || continue
    [ "${BASH_REMATCH[2]}" = "${BASH_REMATCH[3]}" ] || continue
    local id="${BASH_REMATCH[1]}"
    carried_outcome "${BASH_REMATCH[4]}"
    [ -n "$_o" ] && printf '%s %s\n' "$id" "$_o"
  done
}
# OBSERVATIONS AT A COMMIT (#862): the frozen log plus every records/observations/*.md.
# obs_at <rev> -> _obs; returns 1 when the log exists but cannot be read, or the records
# cannot be listed or read (a partial set is not the set). An absent log is empty.
OBS_LOG_REL="docs/orchestration/_observations-log.md"
OBS_REC_DIR="docs/orchestration/records/observations"
FROZEN_MARK='<!-- lettuce:frozen-history #862 -->'
obs_at() {
  local rev="$1" p t ls
  _obs=""
  if MSYS2_ARG_CONV_EXCL="$rev:" "${GIT[@]}" cat-file -e "$rev:$OBS_LOG_REL" 2>/dev/null; then   # #908
    _obs=$(MSYS2_ARG_CONV_EXCL="$rev:" "${GIT[@]}" show "$rev:$OBS_LOG_REL" 2>/dev/null) || return 1
  fi
  # Regular blobs only (100644/100755), as records.sh reads them: a symlink entry
  # (120000) is not a record, and its "content" is a path (codex r1 on #909's PR).
  ls=$("${GIT[@]}" -c core.quotepath=false ls-tree -r "$rev" -- "$OBS_REC_DIR/" 2>/dev/null) || return 1
  while IFS= read -r p; do
    case "$p" in '100644 blob '*|'100755 blob '*) ;; *) continue ;; esac
    p=${p#*$'\t'}
    case "$p" in */README.md) continue ;; "$OBS_REC_DIR"/*.md) ;; *) continue ;; esac
    t=$(MSYS2_ARG_CONV_EXCL="$rev:" "${GIT[@]}" show "$rev:$p" 2>/dev/null) || return 1
    _obs="$_obs"$'\n'"$t"
  done <<< "$ls"
  return 0
}
# obs_tree <root> -> stdout: the same, from the working tree (the branch as written)
obs_tree() {
  local f
  [ -f "$1/$OBS_LOG_REL" ] && cat "$1/$OBS_LOG_REL"
  for f in "$1/$OBS_REC_DIR"/*.md; do
    [ -f "$f" ] && [ ! -L "$f" ] || continue; case "$f" in */README.md) continue ;; esac
    printf '\n'; cat "$f"
  done
}
# Queue-line identity: serializeCarry's leading shape — "id" first, "pr" second, the
# id's PR equal to pr, the line closed by `}` — with optional blanks around the
# punctuation, because LMZ's queue holds hand-appended `{"id": "C238-1", "pr": 238, …}`
# lines that are the same entry. Anything else is never touched by a drain.
QID_RE='^\{[ 	]*"id"[ 	]*:[ 	]*"(C([0-9]+)-[0-9]+)"[ 	]*,[ 	]*"pr"[ 	]*:[ 	]*([0-9]+)[ 	]*,'
queue_line_id() {   # -> _qid (empty when the line is not one we may touch)
  _qid=""
  local l="${1%$'\r'}"
  [[ $l =~ $QID_RE ]] || return 0
  [ "${BASH_REMATCH[2]}" = "${BASH_REMATCH[3]}" ] || return 0
  case "$l" in *'}') _qid="${BASH_REMATCH[1]}" ;; esac
}

# ── origin's default branch (the ONLY ref a drain trusts) ────────────────────
DEFAULT_REF=""; DEFAULT_BRANCH=""
resolve_default() {
  local r
  if r=$("${GIT[@]}" symbolic-ref -q refs/remotes/origin/HEAD 2>/dev/null) && [ -n "$r" ]; then
    DEFAULT_BRANCH="${r#refs/remotes/origin/}"
  elif "${GIT[@]}" rev-parse -q --verify refs/remotes/origin/main >/dev/null 2>&1; then DEFAULT_BRANCH=main
  elif "${GIT[@]}" rev-parse -q --verify refs/remotes/origin/master >/dev/null 2>&1; then DEFAULT_BRANCH=master
  else return 1; fi
  DEFAULT_REF="refs/remotes/origin/$DEFAULT_BRANCH"
}

# ── THE DRAIN ────────────────────────────────────────────────────────────────
# drain_queue <fetch: 1|0> <require-fresh: 1|0> -> 0 ok (DRAINED_IDS, DRAIN_REMAIN),
# 3 unreadable, 4 ref/log unavailable (or PARTIAL), 5 lock/changed. DRAIN_MSG says why.
# ORDER (R3): log the removed lines to .drained FIRST, then replace the queue. So the
# drain log is always a superset of what left the queue: a crash or an abort between
# the two leaves extra lines there, which only makes post's high-water higher and
# undrain a no-op for ids still queued. The queue stays the authority.
DRAINED_IDS=""; DRAIN_REMAIN=0; DRAIN_MSG=""; DRAIN_PARTIAL=""
drain_queue() {
  local fetch="$1" fresh="$2" log filed="" line qid kept=() removed=() last_nl=1 sha0 sha1 txn now refsha fh tmp k
  DRAINED_IDS=""; DRAIN_REMAIN=0; DRAIN_MSG=""; DRAIN_PARTIAL=""
  [ -n "$CARRY_PATH" ] || { DRAIN_MSG="git rev-parse --git-common-dir failed, so the queue path is unknown"; return 3; }
  [ -e "$CARRY_PATH" ] || return 0
  { [ -f "$CARRY_PATH" ] && [ -r "$CARRY_PATH" ]; } || { DRAIN_MSG="the queue at $CARRY_PATH exists but is not a readable file"; return 3; }
  resolve_default || { DRAIN_MSG="origin's default branch cannot be resolved (no refs/remotes/origin/HEAD, main or master): nothing drained"; return 4; }
  if [ "$fetch" = 1 ]; then
    if ! with_timeout 120 "${GIT[@]}" fetch -q origin "$DEFAULT_BRANCH" >/dev/null 2>"$TMPE"; then
      if [ -z "$OFFLINE" ]; then
        DRAIN_PARTIAL="PARTIAL: fetch of origin/$DEFAULT_BRANCH failed ($(tail -n 1 "$TMPE" 2>/dev/null)); nothing drained — re-run online, or pass --offline to drain against the local ref (a revert or force-push since the last fetch would be missed)"
        DRAIN_MSG="$DRAIN_PARTIAL"; return 4
      fi
      note "fetch of origin/$DEFAULT_BRANCH failed; --offline: draining against the local ref"
    fi
  fi
  refsha=$("${GIT[@]}" rev-parse -q --verify "$DEFAULT_REF^{commit}" 2>/dev/null) || { DRAIN_MSG="origin/$DEFAULT_BRANCH does not resolve: nothing drained"; return 4; }
  if [ "$fetch" != 1 ] && [ "$fresh" = 1 ]; then
    # post never fetches. It drains only against a ref fetched in the last 10 minutes,
    # so a stale ref deletes nothing. #671 (LAW 1.0): ANY recent FETCH_HEAD used to pass —
    # a `git fetch origin some-feature` a minute ago "proved" main fresh. The FETCH_HEAD
    # must now record THIS branch, at the commit the ref resolves to.
    fh=$("${GIT[@]}" rev-parse --path-format=absolute --git-path FETCH_HEAD 2>/dev/null)
    if [ -z "$fh" ] || [ -z "$(find "$fh" -mmin -10 2>/dev/null)" ]; then
      DRAIN_MSG="origin/$DEFAULT_BRANCH was not fetched in the last 10 minutes, so post did not drain (run \`closeout-inputs.sh drain\`)"
      return 4
    fi
    local fhok="" fl fsha frest
    while IFS= read -r fl || [ -n "$fl" ]; do
      fl="${fl%$'\r'}"; fsha="${fl%%$'\t'*}"; frest="${fl#*$'\t'}"; frest="${frest#*$'\t'}"
      [ "$fsha" = "$refsha" ] || continue
      case "$frest" in "branch '$DEFAULT_BRANCH' of "*) fhok=1; break ;; esac
    done < "$fh"
    if [ -z "$fhok" ]; then
      DRAIN_MSG="the last fetch (FETCH_HEAD) did not fetch origin/$DEFAULT_BRANCH at ${refsha:0:12}, so post did not drain (run \`closeout-inputs.sh drain\`)"
      return 4
    fi
  fi
  # The frozen log plus the per-PR observation records (#862); absent = nothing filed.
  if ! obs_at "$refsha"; then
    DRAIN_MSG="origin/$DEFAULT_BRANCH's observations (the log or records/observations/) cannot be read: nothing drained"; return 4
  fi
  log="$_obs"
  filed=" $(printf '%s\n' "$log" | carried_scan | cut -d' ' -f1 | tr '\n' ' ')"
  if [ -z "$DRYRUN" ]; then
    lock_take drain 1 || { DRAIN_MSG="$LOCK_ERR"; return 5; }
  fi
  sha0=$(sha256 < "$CARRY_PATH") || { DRAIN_MSG="reading $CARRY_PATH failed"; return 3; }
  [ -s "$CARRY_PATH" ] && [ "$(tail -c 1 "$CARRY_PATH" | od -An -tx1 | tr -d ' \n')" != 0a ] && last_nl=0
  # A missing final newline is the LAST line's property: kept only if that line is kept.
  local ln=0 lastkept=0
  while IFS= read -r line || [ -n "$line" ]; do
    ln=$((ln+1))
    queue_line_id "$line"; qid="$_qid"
    if [ -n "$qid" ]; then case "$filed" in *" $qid "*) removed+=("$line"); continue ;; esac; fi
    kept+=("$line"); lastkept=$ln
  done < "$CARRY_PATH"
  [ "$lastkept" -eq "$ln" ] || last_nl=1
  for k in ${removed[@]+"${removed[@]}"}; do queue_line_id "$k"; DRAINED_IDS="$DRAINED_IDS $_qid"; done
  DRAINED_IDS="${DRAINED_IDS# }"
  DRAIN_REMAIN=0; for k in ${kept[@]+"${kept[@]}"}; do [ -n "${k%$'\r'}" ] && DRAIN_REMAIN=$((DRAIN_REMAIN+1)); done
  [ -n "$DRYRUN" ] && return 0
  [ "${#removed[@]}" -eq 0 ] && { lock_drop; return 0; }
  txn="$(date +%s)-$$-$RANDOM"; now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  for k in "${removed[@]}"; do
    jesc "$k"
    printf '{"txn":"%s","drainedAt":"%s","ref":"%s","line":%s}\n' "$txn" "$now" "$refsha" "$_j" >> "$DRAINED_PATH" \
      || { lock_drop; DRAIN_MSG="appending to $DRAINED_PATH failed: nothing drained"; return 5; }
  done
  tmp="$CARRY_PATH.tmp.$$"
  {
    local n=${#kept[@]} j=0
    for k in ${kept[@]+"${kept[@]}"}; do
      j=$((j+1))
      if [ "$j" -eq "$n" ] && [ "$last_nl" = 0 ]; then printf '%s' "$k"; else printf '%s\n' "$k"; fi
    done
  } > "$tmp" || { rm -f "$tmp"; printf '{"txn":"%s","aborted":true}\n' "$txn" >> "$DRAINED_PATH"; lock_drop; DRAIN_MSG="writing $tmp failed: nothing drained"; return 5; }
  sha1=$(sha256 < "$CARRY_PATH")
  if [ "$sha0" != "$sha1" ] || ! mv -f "$tmp" "$CARRY_PATH" 2>/dev/null; then
    rm -f "$tmp"; printf '{"txn":"%s","aborted":true}\n' "$txn" >> "$DRAINED_PATH"; lock_drop
    DRAIN_MSG="the queue changed during the drain, or could not be replaced (held open?): nothing drained — re-run"
    DRAINED_IDS=""; return 5
  fi
  lock_drop
  return 0
}

# ── append / undrain: the other two writers, under the same lock ─────────────
queue_replace_with() {   # queue_replace_with <file holding the new full queue> <sha0>
  local new="$1" sha0="$2" tmp="$CARRY_PATH.tmp.$$"
  cp "$new" "$tmp" 2>/dev/null || { rm -f "$tmp"; return 1; }
  if [ -e "$CARRY_PATH" ]; then [ "$(sha256 < "$CARRY_PATH")" = "$sha0" ] || { rm -f "$tmp"; return 1; }
  else [ -z "$sha0" ] || { rm -f "$tmp"; return 1; }; fi
  mv -f "$tmp" "$CARRY_PATH" 2>/dev/null || { rm -f "$tmp"; return 1; }
}
if [ "$MODE" = append ] || [ "$MODE" = undrain ]; then
  [ -n "$CARRY_PATH" ] || die "git rev-parse --git-common-dir failed, so the queue path is unknown" 3
  mkdir -p "$LDIR" 2>/dev/null || die "cannot create $LDIR" 3
  lock_take "$MODE" 10 || die "$LOCK_ERR" 5
  if [ -e "$CARRY_PATH" ]; then
    { [ -f "$CARRY_PATH" ] && [ -r "$CARRY_PATH" ]; } || die "the queue at $CARRY_PATH exists but is not a readable file" 3
    SHA0=$(sha256 < "$CARRY_PATH")
  else SHA0=""; fi
  NEWQ="$TMPE.newq"; : > "$NEWQ"
  QIDS=" "; QLINES=""
  if [ -s "$CARRY_PATH" ]; then
    cat "$CARRY_PATH" > "$NEWQ"
    [ "$(tail -c 1 "$NEWQ" | od -An -tx1 | tr -d ' \n')" = 0a ] || printf '\n' >> "$NEWQ"
    while IFS= read -r line || [ -n "$line" ]; do
      queue_line_id "$line"; [ -n "$_qid" ] && QIDS="$QIDS$_qid "
      QLINES="$QLINES${line%$'\r'}"$'\n'
    done < "$CARRY_PATH"
  fi
  ADDED=""
  if [ "$MODE" = undrain ]; then
    case "$QIDS" in *" $UNDRAIN_ID "*) rm -f "$NEWQ"; printf 'already queued: %s\n' "$UNDRAIN_ID"; exit 0 ;; esac
    [ -r "$DRAINED_PATH" ] || { rm -f "$NEWQ"; die "no drain log at $DRAINED_PATH, so $UNDRAIN_ID cannot be restored" 6; }
    # Matched by DECODING, not by the compact spelling: the queue grammar (QID_RE)
    # admits `{ "id": "C77-1", …`, and a drained spaced line must still restore (#656).
    _hit=""
    while IFS= read -r rec; do
      lit="${rec#*\"line\":\"}"; lit="${lit%\"\}}"
      jdec "$lit"; queue_line_id "$_d"
      [ "$_qid" = "$UNDRAIN_ID" ] && _hit="${_d%$'\r'}"
    done < <(grep -F '"line":"' "$DRAINED_PATH" | grep -F "$UNDRAIN_ID")
    [ -n "$_hit" ] || { rm -f "$NEWQ"; die "no drained line for $UNDRAIN_ID in $DRAINED_PATH" 6; }
    printf '%s\n' "$_hit" >> "$NEWQ"; ADDED="$UNDRAIN_ID"
  else
    [ -r "$FROM" ] || { rm -f "$NEWQ"; die "--from $FROM is not a readable file" 7; }
    while IFS= read -r line || [ -n "$line" ]; do
      line="${line%$'\r'}"
      [ -z "$line" ] && continue
      queue_line_id "$line"
      [ -n "$_qid" ] || { rm -f "$NEWQ"; die "append refused: not a queue entry {\"id\":\"C<pr>-<n>\",\"pr\":<pr>,…}: ${line:0:120}" 7; }
      case "$QIDS" in
        *" $_qid "*)
          case $'\n'"$QLINES" in *$'\n'"$line"$'\n'*) continue ;; esac
          rm -f "$NEWQ"; die "append refused: $_qid is already queued with a different line" 7 ;;
      esac
      printf '%s\n' "$line" >> "$NEWQ"; QIDS="$QIDS$_qid "; QLINES="$QLINES$line"$'\n'; ADDED="$ADDED $_qid"
    done < "$FROM"
  fi
  if [ -n "$ADDED" ]; then
    queue_replace_with "$NEWQ" "$SHA0" || { rm -f "$NEWQ"; die "the queue changed while appending, or could not be replaced: nothing written — re-run" 5; }
  fi
  rm -f "$NEWQ"
  printf '%s: %s\n' "$( [ "$MODE" = undrain ] && echo restored || echo appended)" "${ADDED# }"
  [ -z "$ADDED" ] && printf '(nothing new: every line was already queued)\n'
  exit 0
fi

if [ "$MODE" = drain ]; then
  if [ -n "$DRYRUN" ]; then drain_queue 0 0; else drain_queue 1 0; fi; rc=$?
  # #671 (LAWAP 3.0): an explicit drain whose fetch FAILED drained nothing, and exited 0 —
  # a caller checking the exit code (`drain && …`) read it as done. It is exit 4 now.
  [ -n "$DRAIN_PARTIAL" ] && { printf '%s\n' "$DRAIN_PARTIAL"; exit 4; }
  [ "$rc" -eq 0 ] || die "$DRAIN_MSG" "$rc"
  n=0; for _x in $DRAINED_IDS; do n=$((n+1)); done
  if [ -n "$DRYRUN" ]; then printf 'would drain %s: %s; remaining %s (dry run: nothing changed)\n' "$n" "${DRAINED_IDS:-none}" "$DRAIN_REMAIN"
  else printf 'drained %s: %s; remaining %s%s\n' "$n" "${DRAINED_IDS:-none}" "$DRAIN_REMAIN" "$( [ "$n" -gt 0 ] && printf ' (undo log: %s)' "$DRAINED_PATH")"; fi
  exit 0
fi

# ── carry --drain / post: drain first (non-fatal), disclosed ────────────────
# carry drains ONLY when asked (#671, LMZ OBS-306): a read never mutates the queue.
DRAIN_J=""; DRAINERR_J=""
if { [ "$MODE" = carry ] && [ -n "$DRAIN" ]; } || { [ "$MODE" = post ] && [ -z "$NODRAIN" ]; }; then
  if [ "$MODE" = carry ]; then drain_queue 1 0; else drain_queue 0 1; fi
  if [ -n "$DRAINED_IDS" ]; then
    # shellcheck disable=SC2086
    jarr $DRAINED_IDS; DRAIN_J="$_j"
    _dn=0; for _x in $DRAINED_IDS; do _dn=$((_dn+1)); done
    note "drained $_dn id(s): $DRAINED_IDS (undo log: $DRAINED_PATH)"
  fi
  if [ -n "$DRAIN_MSG" ]; then jesc "$DRAIN_MSG"; DRAINERR_J="$_j"; note "drain skipped: $DRAIN_MSG"; fi
fi
[ -n "$LOCK_BROKEN" ] && note "$LOCK_BROKEN"

# ── the carry ────────────────────────────────────────────────────────────────
CARRY_ABSENT=""; CARRY_TEXT=""; CARRY_SHA=""; CARRY_BYTES=0; CARRY_ERR=""
read_carry() {
  [ -n "$CARRY_PATH" ] || { CARRY_ERR="git rev-parse --git-common-dir failed, so the carry path is unknown"; return; }
  if [ ! -e "$CARRY_PATH" ]; then CARRY_ABSENT=1; return; fi
  if [ ! -f "$CARRY_PATH" ] || [ ! -r "$CARRY_PATH" ]; then CARRY_ERR="the carry at $CARRY_PATH exists but is not a readable file"; return; fi
  CARRY_TEXT=$(tr -d '\r' < "$CARRY_PATH") || { CARRY_ERR="reading $CARRY_PATH failed"; return; }
  CARRY_BYTES=${#CARRY_TEXT}
  CARRY_SHA=$(printf '%s' "$CARRY_TEXT" | sha256)
}
carry_json() {   # -> _j, the bundle's carry fact (no text: that travels in args.carry)
  # RE-READ AT THE END (codex r1 on #577). The queue was read before minutes of gh,
  # router and git calls; another worktree can append to it meanwhile. A queue that
  # changed during the run was not the one this bundle judged, so it is an error.
  if [ -z "$CARRY_ERR" ] && [ -n "$CARRY_PATH" ]; then
    local now_sha="" now_absent="" now_text
    # A re-read that FAILS is "could not see", never an unchanged (empty) queue (codex r2).
    if [ -e "$CARRY_PATH" ]; then
      if ! now_text=$(tr -d '\r' < "$CARRY_PATH"); then
        CARRY_ERR="re-reading $CARRY_PATH at the end of the run failed, so whether it changed is unknown — re-run"
      fi
      now_sha=$(printf '%s' "$now_text" | sha256)
    else now_absent=1; fi
    if [ -z "$CARRY_ERR" ] && { [ "$now_absent" != "$CARRY_ABSENT" ] || { [ -z "$now_absent" ] && [ "$now_sha" != "$CARRY_SHA" ]; }; }; then
      CARRY_ERR="the carry at $CARRY_PATH changed while the inputs were read (another worktree appended to or drained it?) — re-run"
    fi
  fi
  if [ -n "$CARRY_ERR" ]; then err carry "$CARRY_ERR"; _j=null; return; fi
  local p; jesc "$CARRY_PATH"; p="$_j"
  if [ -n "$CARRY_ABSENT" ]; then _j="{\"path\":$p,\"absent\":true}"
  else
    # THE QUEUE'S IDS RIDE IN THE BUNDLE (LMZ 12.0 on #597, 2026-10-26). args.carry made
    # the CALLER transcribe the whole queue (47 KB on LMZ) into the Workflow args, and one
    # slip failed post step 8's hash. The judges need only the ids (prep: which are
    # pending; post: the high-water and this PR's texts, in prCarryLines), so they travel
    # here under the bundle's sha256. `bad` counts lines this grammar cannot read as an
    # entry, or an id repeated with different content: close-out.js refuses those rather
    # than treating a line it could not read as absent.
    # Indexed arrays only: macOS ships bash 3.2, which has no `declare -A`.
    local ids=() firsts=() seen=" " bad=0 l q i
    while IFS= read -r l; do
      [ -n "${l//[[:space:]]/}" ] || continue
      queue_line_id "$l"; q="$_qid"
      if [ -z "$q" ]; then bad=$((bad+1)); continue; fi
      case "$seen" in
        *" $q "*) for (( i=0; i<${#ids[@]}; i++ )); do [ "${ids[$i]}" = "$q" ] && { [ "${firsts[$i]}" = "$l" ] || bad=$((bad+1)); break; }; done ;;
        *) seen="$seen$q "; ids+=("$q"); firsts+=("$l") ;;
      esac
    done <<< "$CARRY_TEXT"
    if [ "${#ids[@]}" -gt 0 ]; then jarr "${ids[@]}"; else _j='[]'; fi
    _j="{\"path\":$p,\"absent\":false,\"bytes\":$CARRY_BYTES,\"sha256\":\"$CARRY_SHA\",\"ids\":$_j,\"bad\":$bad}"
  fi
}

read_carry
if [ "$MODE" = carry ]; then
  [ -z "$CARRY_ERR" ] || die "$CARRY_ERR" 3
  jesc "$CARRY_PATH"; p="$_j"
  extra=""
  [ -n "$DRAIN_J" ] && extra="$extra,\"drained\":$DRAIN_J"
  [ -n "$DRAINERR_J" ] && extra="$extra,\"drainError\":$DRAINERR_J"
  if [ -n "$CARRY_ABSENT" ]; then
    printf '{"closeoutCarry":1,"path":%s,"absent":true%s}\n' "$p" "$extra"
  else
    jesc "$CARRY_TEXT"
    printf '{"closeoutCarry":1,"path":%s,"absent":false,"bytes":%s,"sha256":"%s","text":%s%s}\n' "$p" "$CARRY_BYTES" "$CARRY_SHA" "$_j" "$extra"
  fi
  exit 0
fi

# ── no-PR prep: the base and head are checked BEFORE anything else reads them ──
# Each refusal names its own cause and fix (R10's `--check` runs exactly this, then stops).
HEAD_BRANCH=""; BASE_X=""
if [ -n "$NOPR" ]; then
  HEAD_BRANCH=$("${GIT[@]}" symbolic-ref -q --short HEAD 2>/dev/null) \
    || die "--no-pr: HEAD is detached, so there is no branch for the PR to open from — check out the branch first: git switch <branch>"
  ref_name_ok "$HEAD_BRANCH" || die "--no-pr: the checked-out branch '$HEAD_BRANCH' has characters outside [A-Za-z0-9._/+-] or breaks git's ref rules; close-out only binds plain branch names"
  if [ -n "$HEAD_ARG" ]; then
    ref_name_ok "$HEAD_ARG" || die "--head '$HEAD_ARG' has characters outside [A-Za-z0-9._/+-] or breaks git's ref rules"
    [ "$HEAD_ARG" = "$HEAD_BRANCH" ] || die "--head says '$HEAD_ARG' but the checkout is on '$HEAD_BRANCH'; prep writes on the checked-out branch, so check out $HEAD_ARG first (--head is an assertion, not a switch)"
  fi
  case "$BASE_ARG" in
    origin/*) BASE_X="${BASE_ARG#origin/}" ;;
    */*) die "--base '$BASE_ARG' is not a branch on origin; name the remote-tracking branch as origin/<branch>" ;;
    *) die "--base '$BASE_ARG' names a local branch; close-out judges against origin — did you mean origin/$BASE_ARG?" ;;
  esac
  case "$BASE_X" in ''|HEAD) die "--base '$BASE_ARG' names origin's HEAD alias or nothing, not a branch; name it, e.g. origin/main" ;; esac
  { ref_name_ok "$BASE_X" && "${GIT[@]}" check-ref-format "refs/remotes/origin/$BASE_X" 2>/dev/null; } \
    || die "--base '$BASE_ARG' has characters outside [A-Za-z0-9._/+-] or is not a valid ref name"
  [ "$(printf '%s' "$BASE_X" | tr 'A-Z' 'a-z')" = "$(printf '%s' "$HEAD_BRANCH" | tr 'A-Z' 'a-z')" ] \
    && die "--base '$BASE_ARG' names this branch itself ('$HEAD_BRANCH'); pass the branch it merges INTO, e.g. origin/main or origin/parent/<TICKET>-<slug>"
  with_timeout 120 "${GIT[@]}" fetch -q origin "refs/heads/$BASE_X:refs/remotes/origin/$BASE_X" >/dev/null 2>"$TMPE" \
    || die "--base '$BASE_ARG' could not be fetched ($(tail -n 1 "$TMPE" 2>/dev/null)); an unfetched base would judge against a stale tree — fix the remote or the name and re-run"
  "${GIT[@]}" rev-parse -q --verify "refs/remotes/origin/$BASE_X^{commit}" >/dev/null 2>&1 \
    || die "--base '$BASE_ARG' does not resolve after fetching it; check that origin has a branch '$BASE_X'"
  if [ -n "$CHECK" ]; then printf 'ok: prep --no-pr on %s against %s\n' "$HEAD_BRANCH" "$BASE_ARG"; exit 0; fi
fi

# The ids the queue holds plus the ones the caller files (--carry-filed): only CARRIED
# facts for THESE ids are relayed (a log can hold hundreds of old ones).
CARRY_IDS="$CARRY_FILED_IDS"
if [ -n "$CARRY_TEXT" ]; then
  while IFS= read -r _l; do
    queue_line_id "$_l"; [ -n "$_qid" ] && CARRY_IDS="$CARRY_IDS$_qid "
  done <<< "$CARRY_TEXT"
fi
carried_pairs() {   # stdin: a log -> _j = [[id,outcome],…] for queued/filed ids, last line wins
  local id oc seen=" " out=() i
  while read -r id oc; do
    case "$CARRY_IDS" in *" $id "*) ;; *) continue ;; esac
    out+=("$id $oc")
  done < <(carried_scan)
  local res="" k kid
  # last wins: walk backwards, keep the first sighting of each id, then restore order
  for (( i=${#out[@]}-1; i>=0; i-- )); do
    kid="${out[$i]%% *}"
    case "$seen" in *" $kid "*) continue ;; esac
    seen="$seen$kid "; res="[\"$kid\",\"${out[$i]#* }\"],$res"
  done
  _j="[${res%,}]"
}

# ── the PR, read by gh's own jq (no external jq needed) ──────────────────────
# Only the LINES of the body and comments that a judge reads are carried: the
# "Close-out: …" record line and the verdict markers. The prefilter is a broad,
# case-insensitive SUPERSET; close-out.js applies the exact patterns.
LINES_JQ='gsub("\r";"") | split("\n")[] | select(test("close-out:|<!--\\s*(REVIEW|CODEX)-VERDICT";"i"))'
gh_json() {   # gh_json <field> <gh args…> -> _j (raw JSON from gh), or null + an error
  # stderr goes to a file, never into the value: a gh warning mixed into stdout
  # would make the bundle unparseable and read as a transcription fault.
  local f="$1" out; shift
  if out=$(with_timeout 120 gh "$@" 2>"$TMPE") && [ -n "$out" ]; then _j="$out"
  else err "$f" "gh ${1:-} ${2:-} failed: $(tail -n 1 "$TMPE" 2>/dev/null)"; _j=null; fi
}
# Relay prefilter: the judges read only these paths (the §14 record, DECISIONS, the
# observations log, HANDOFF). A broad SUPERSET; close-out.js applies the exact rules.
relay_path() { case "$1" in docs/audits/*|docs/orchestration/*) return 0 ;; esac; return 1; }
# gh_lines <field> <gh --json name> <jq selecting a stream of bodies> -> _j (a JSON
# array of the judged lines, identical ones folded) and FOLDED (how many were dropped).
# The review gate and the record-line check test PRESENCE, so a repeated identical line
# carries nothing a single one does not; gh's own jq folds them (no bash re-parse).
FOLDED=0
gh_lines() {
  local f="$1" jf="$2" sel="$3" out nl=$'\n'
  FOLDED=0
  gh_json "$f" pr view "$PR" --json "$jf" --jq "[$sel | $LINES_JQ] | (unique | tojson) + \" \" + ((length - (unique | length)) | tostring)"
  [ "$_j" = null ] && return
  out="${_j%%$nl*}"
  # "<JSON array> <count>": split on the LAST space only when what follows is a count
  # and what precedes closes the array; anything else is taken whole, count 0.
  case "${out##* }" in
    ''|*[!0-9]*) _j="$out"; FOLDED=0 ;;
    *) case "${out% *}" in *']') _j="${out% *}"; FOLDED="${out##* }" ;; *) _j="$out"; FOLDED=0 ;; esac ;;
  esac
}

FULLDIR=""; [ -n "$LDIR" ] && FULLDIR="$LDIR/closeout-inputs"
# write_full <key> <json> -> FULL_J (pointer) ; atomic, then prune (7 days AND beyond 20 newest)
FULL_J=null
write_full() {
  local key="$1" json="$2" f t n=0 i=0 old
  [ -n "$FULLDIR" ] || return 0
  mkdir -p "$FULLDIR" 2>/dev/null || return 0
  f="$FULLDIR/$key.json"; t="$f.tmp.$$"
  printf '%s\n' "$json" > "$t" 2>/dev/null && mv -f "$t" "$f" 2>/dev/null || { rm -f "$t"; return 0; }
  local fs fb; fs=$(printf '%s' "$json" | sha256); fb=${#json}
  jesc "$f"; FULL_J="{\"path\":$_j,\"sha256\":\"$fs\",\"bytes\":$fb}"
  while IFS= read -r old; do
    i=$((i+1)); [ "$i" -le 20 ] && continue
    [ -n "$(find "$FULLDIR/$old" -mtime +7 2>/dev/null)" ] && rm -f "$FULLDIR/$old" && n=$((n+1))
  done < <(ls -t "$FULLDIR" 2>/dev/null | grep '\.json$')
  [ "$n" -gt 0 ] && note "pruned $n debug bundle(s) older than 7 days from $FULLDIR"
}

# emit <relay JSON> <full JSON> <key> <minimal JSON head (without errors/full)> <sizes>
emit() {
  local relay="$1" full="$2" key="$3" mini="$4" sizes="$5" b64 sha bytes
  write_full "$key" "$full"
  b64=$(printf '%s' "$relay" | base64 | tr -d '\n\r')
  if [ "${#b64}" -gt "$CLOSEOUT_RELAY_BUDGET" ]; then
    local fp="(no debug file)" fs=""
    [[ $FULL_J =~ \"path\":\"([^\"]*)\",\"sha256\":\"([0-9a-f]+)\",\"bytes\":([0-9]+) ]] && { fp="${BASH_REMATCH[1]}"; fs="${BASH_REMATCH[2]}"; }
    jesc "relay ${#b64} bytes > budget $CLOSEOUT_RELAY_BUDGET; largest fields: $sizes; full bundle at $fp sha256 $fs. The facts were NOT judged. Record in the §14 file: ⚠️ FALLBACK (close-out evidence over the relay budget, #597 class): full inputs at $fp sha256 $fs (${#full} B) — and file it: gh issue create -R Lettuce-Labs/lettuce-codex --title \"close-out relay over budget (${#b64} B)\""
    relay="$mini,\"errors\":{\"budget\":$_j},\"full\":$FULL_J}"
    b64=$(printf '%s' "$relay" | base64 | tr -d '\n\r')
  fi
  sha=$(printf '%s' "$relay" | sha256); bytes=${#relay}
  # NOTHING ON STDERR ON THE SUCCESS PATH (#683, #780). A 'relay: N bytes' line used
  # to print here on every run; an agent's Bash tool merges stderr into stdout, and
  # whether that line landed before the bundle was a scheduling race, so the bundle's
  # first line was sometimes 'relay: …' and the run was rejected (LAW #1318,
  # liquid-referrals #129, 2 of 3 runs). close-out.js logs the size from the bundle.
  printf 'closeout-inputs v2 sha256=%s bytes=%s\n%s\n' "$sha" "$bytes" "$b64"
}

# THE FILES (#592): the REST files endpoint, paginated, with each rename's OLD path
# too — the idiom admin-merge-gate.sh's pr_changed_paths uses, count-checked against
# changed_files. A control character or backslash in a path refuses the list (a
# rewritten path is a different path). Old paths feed the ROUTER only; the record
# check reads the files the PR left (new names).
# pr_files <n> -> FILES_OK (1 or ''), NEWP / ALLP (arrays), FERR (why not). A function
# since 2.3, so the records PR (#801) is read exactly as the work PR is.
pr_files() {
  local n_pr="$1" want out n nw old
  FILES_OK=""; NEWP=(); ALLP=(); FERR=""
  if want=$(with_timeout 120 gh api "repos/{owner}/{repo}/pulls/$n_pr" --jq '.changed_files' 2>"$TMPE") \
     && case $want in ''|*[!0-9]*) false ;; *) true ;; esac; then
    if out=$(with_timeout 120 gh api --paginate "repos/{owner}/{repo}/pulls/$n_pr/files?per_page=100" --jq \
        '.[] | [.filename, (.previous_filename // "")]
             | if any(.[]; explode | any(. < 32 or . == 127 or . == 92)) then error("unsafe path") else @tsv end' 2>"$TMPE"); then
      n=$(printf '%s' "$out" | awk 'END { print NR }')
      if [ "$n" = "$want" ]; then
        FILES_OK=1
        while IFS=$'\t' read -r nw old; do
          [ -n "$nw" ] && { NEWP+=("$nw"); ALLP+=("$nw"); }
          [ -n "$old" ] && ALLP+=("$old")
        done <<< "$out"
      else FERR="the PR's file list has $n rows but changed_files is $want (the endpoint stops at 3000 files without saying so)"; fi
    else FERR="gh api pulls/$n_pr/files failed: $(tail -n 1 "$TMPE" 2>/dev/null)"; fi
  else FERR="gh api pulls/$n_pr failed: $(tail -n 1 "$TMPE" 2>/dev/null)"; fi
}

# >>> VEND-CLASS-TRUSTED-BEGIN (byte-identical in admin-merge-gate.sh, per-pr-reviewer.sh, route-from-diff.sh and closeout-inputs.sh; vend-class.test.sh pins it)
# THE VEND CLASSIFIER NEVER COMES FROM A TREE THE PR CONTROLS (Vend 8.0 hotfix,
# Referrals codex cxr-e55f1911f24dc9137e19, Critical). Each caller used to source
# lib-vend-class.sh from ITS OWN directory, and that directory can be the PR's
# tree (a session root on the PR branch, a copy of the gate run from a checkout of
# it). A PR could then define vend_class() to return 0, and the class waives the
# review that would have read that very change. So the classifier is canon's
# lib-vend-class.sh at the canon clone's refs/remotes/origin/main: the SAME commit
# the class already demands as its anchor (vend_class refuses a record whose
# canon-sha is not that tip), held in a clone the project's PRs cannot write.
# The base ref's blob was the other candidate and is weaker: a project owns its
# base, can declare a deviation over the lib, and on a FIRST vend has none at all.
# The lib runs in a child bash (--noprofile --norc, BASH_ENV and ENV cleared), so
# no function the caller merely defined can stand in for one it calls, and its
# globals never reach the caller. (An EXPORTED function still reaches the child.
# That is the stated residual: whoever controls the caller's directory controls
# the caller itself, so the trust root is the directory the hooks run from, the
# session root on merged main, which the self-tamper trip-wire guards.) Only an affirmative answer counts: the child's
# status line must read exactly 0, anchored at the very commit the lib was read
# from, with a count in canonical form ([1-9][0-9]*: never 0, 00, 01, 0x1, +1 or
# blank, #855).
# Anything else (no clone, no lib at origin/main, an unreadable blob, a lib that
# does not load, a malformed answer) is NOT a vend, and VEND_WHY says which.
#
# THE CLONE ITSELF IS AUTHENTICATED AND FRESH (#849, LMZ codex cxr-f0b563bc50f1ca4a77ae).
# Both the classifier and the anchor come from the clone, so a clone that is not
# canon (a fork, a project's own clone) or is BEHIND canon (an anchor canon has
# since moved past still reads as "the tip") would decide the class. The lib
# cannot check this for itself: it is read FROM the clone. So before the lib is
# read, canon_clone_ok demands:
#   - the clone's origin is canon on github.com, as git will actually fetch it
#     (`git remote get-url`, after any insteadOf rewrite): https, ssh:// or scp
#     form of Lettuce-Labs/lettuce-codex, credentials and a .git suffix aside;
#   - its origin/main is FRESH: canon_clone_ok fetches main from that origin
#     (bounded), and then, fetched or not, FETCH_HEAD must be younger than
#     CANON_FRESH_SECS (10 minutes) and record "branch 'main' of" that same canon
#     URL at the very commit origin/main resolves to (the #671 rule drain_queue
#     uses: a recent fetch of some other branch, or repository, proves nothing).
# Offline, a clone fetched in the last 10 minutes still classifies; one older is
# NOT a vend, and the review stays owed (fail closed). CANON_TIP is the commit.
#   canon_clone_ok <clone> -> 0 (CANON_TIP) | 1 (CANON_WHY)
# The two policy values, one name each. Assigned here unconditionally, so an
# inherited environment variable of the same name changes nothing.
#   CANON_ORIGIN       canon's <owner>/<repo> on github.com, matched EXACTLY (case
#                      included) in each URL form git writes;
#   CANON_FRESH_SECS   the oldest FETCH_HEAD that still proves origin/main current,
#                      in seconds: an age of CANON_FRESH_SECS or more is stale. A
#                      FETCH_HEAD dated more than 60 s in the FUTURE proves nothing.
CANON_ORIGIN=Lettuce-Labs/lettuce-codex
CANON_FRESH_SECS=600
# canon__url <url>: 0 only for canon on github.com. ANCHORED, NEVER STRIPPED (codex
# cxr-1ab17d0f1c2c2c7d8418, Critical): the first cut deleted everything up to the
# first '@' ANYWHERE, so https://attacker.example/@github.com/<canon> read as canon
# while git fetched it from attacker.example. Now user-info is matched only where a
# URL can hold it, straight after the scheme (or at the start of the scp form), from
# a SAFE character set only ([A-Za-z0-9._-]: no '/', '@', ':', '\', space, and no
# '%': git percent-DECODES user-info before it splits off the host, so
# ssh://attacker.example%2F@github.com/<canon> connects to attacker.example, codex
# fix-only cxr-913e31051412483ff1b1, Critical; vend-class.test.sh K8b asks git itself).
# The host must then be github.com exactly (no port), and what follows must be
# CANON_ORIGIN exactly. The two forms are parsed the way git parses them:
#   URL  scheme://[user[:password]@]host/path   user-info ends at the first '/'
#   scp  [user@]host:path                       git splits at the FIRST ':', so a
#        user part holding ':' names another host (attacker.example:x@github.com:…,
#        codex fix-only cxr-1df7df186c4f7e96d593, Critical): no password here.
canon__url() {
  local u="$1" ch='[A-Za-z0-9._-]' re
  u=${u%/}; u=${u%.git}
  re="^(https|ssh)://(${ch}+(:${ch}*)?@)?github\.com/(.+)$"
  if [[ $u =~ $re ]]; then [ "${BASH_REMATCH[4]}" = "$CANON_ORIGIN" ]; return; fi
  re="^(${ch}+@)?github\.com:(.+)$"
  if [[ $u =~ $re ]]; then [ "${BASH_REMATCH[2]}" = "$CANON_ORIGIN" ]; return; fi
  return 1
}
# canon__age <file> -> its age in whole seconds (GNU stat, else BSD stat), or nothing
canon__age() {
  local m n
  m=$(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null) || return 1
  n=$(date +%s 2>/dev/null) || return 1
  case $m$n in ''|*[!0-9]*) return 1 ;; esac
  printf '%s' "$((n - m))"
}
canon_clone_ok() {
  local _c="${1:-}" _u _t _fh _l _s _r _a _ok='' _p="branch 'main' of "
  CANON_TIP=''; CANON_WHY=''
  [ -n "$_c" ] || { CANON_WHY="no canon clone is set (CODEX_LOCAL_CLONE)"; return 1; }
  git -C "$_c" rev-parse -q --git-dir >/dev/null 2>&1 || { CANON_WHY="the canon clone at $_c is not a git repository"; return 1; }
  _u=$(git -C "$_c" remote get-url origin 2>/dev/null | tr -d '\r')
  canon__url "$_u" || { CANON_WHY="the canon clone's origin is not $CANON_ORIGIN on github.com, so it cannot vouch for canon"; return 1; }
  _t=''; command -v timeout >/dev/null 2>&1 && _t='timeout 30'
  GIT_TERMINAL_PROMPT=0 $_t git -C "$_c" fetch -q --no-tags origin '+refs/heads/main:refs/remotes/origin/main' >/dev/null 2>&1 || :
  CANON_TIP=$(git -C "$_c" rev-parse -q --verify 'refs/remotes/origin/main^{commit}' 2>/dev/null | tr -d '\r')
  printf '%s' "$CANON_TIP" | grep -Eq '^([0-9a-f]{40}|[0-9a-f]{64})$' \
    || { CANON_TIP=''; CANON_WHY="the canon clone has no origin/main (git -C <clone> fetch origin)"; return 1; }
  _fh=$(git -C "$_c" rev-parse --path-format=absolute --git-path FETCH_HEAD 2>/dev/null | tr -d '\r')
  _a=''; [ -n "$_fh" ] && [ -f "$_fh" ] && _a=$(canon__age "$_fh")
  if [ -z "$_a" ] || [ "$_a" -ge "$CANON_FRESH_SECS" ] || [ "$_a" -lt -60 ]; then
    CANON_TIP=''; CANON_WHY="the canon clone's origin/main was not fetched in the last $CANON_FRESH_SECS seconds and could not be fetched now, so it may be behind canon (git -C <clone> fetch origin)"; return 1
  fi
  while IFS= read -r _l || [ -n "$_l" ]; do
    _l=${_l%$'\r'}; _s=${_l%%$'\t'*}; _r=${_l#*$'\t'}; _r=${_r#*$'\t'}
    [ "$_s" = "$CANON_TIP" ] || continue
    case $_r in "$_p"*) canon__url "${_r#"$_p"}" && { _ok=1; break; } ;; esac
  done < "$_fh"
  [ -n "$_ok" ] || { CANON_WHY="the canon clone's last fetch (FETCH_HEAD) did not fetch canon's main at ${CANON_TIP:0:12}, so its origin/main is not proven current (git -C <clone> fetch origin)"; CANON_TIP=''; return 1; }
  return 0
}
#   vend_class_trusted <project> <base> <head> <canon-clone> [<paths-file>]
vend_class_trusted() {
  VEND_WHY=''; VEND_CANON_SHA=''; VEND_N=0
  [ -n "${4:-}" ] || { VEND_WHY="no canon clone is set (CODEX_LOCAL_CLONE), so no trusted classifier exists and nothing anchors the blobs"; return 1; }
  canon_clone_ok "$4" || { VEND_WHY="$CANON_WHY: not class vend"; return 1; }
  vend_class_trusted_at "$CANON_TIP" "$@"
}
# vend_class_trusted_at <tip> <project> <base> <head> <canon-view> [<paths-file>]:
# the loader, at a tip the CALLER has already authenticated (canon_clone_ok).
# vend_class_trusted is the only entry for a live clone; close-out's vend_fact
# calls this directly, on its as-of-merge view of a clone it authenticated first.
vend_class_trusted_at() {
  local _m _c="${5:-}" _e _o _d _b _out _rc _sha _n
  VEND_WHY=''; VEND_CANON_SHA=''; VEND_N=0
  [ -n "$_c" ] || { VEND_WHY="no canon clone is set (CODEX_LOCAL_CLONE), so no trusted classifier exists and nothing anchors the blobs"; return 1; }
  # ONE COMMIT, read once (final codex, ref-race): the lib is loaded from this
  # commit, and the class must be anchored at this same commit. A fetch landing
  # between the two reads would otherwise pair one commit's classifier with
  # another's anchor; now it is refused.
  _m=$(git -C "$_c" rev-parse -q --verify 'refs/remotes/origin/main^{commit}' 2>/dev/null | tr -d '\r')
  printf '%s' "$_m" | grep -Eq '^([0-9a-f]{40}|[0-9a-f]{64})$' \
    || { VEND_WHY="the canon clone has no origin/main, so no trusted classifier exists (git -C <clone> fetch origin)"; return 1; }
  [ "$_m" = "$1" ] || { VEND_WHY="the canon clone's origin/main moved after it was authenticated (${1:0:12} -> ${_m:0:12}): retry"; return 1; }
  shift
  _e=$(git -C "$_c" ls-tree --full-tree "$_m" -- .claude/hooks/lib-vend-class.sh 2>/dev/null | tr -d '\r')
  case $_e in
    '100644 blob '*|'100755 blob '*) ;;
    *) VEND_WHY="the canon clone's origin/main holds no .claude/hooks/lib-vend-class.sh, so no trusted classifier exists (git -C <clone> fetch origin)"; return 1 ;;
  esac
  _o=${_e#* blob }; _o=${_o%%$'\t'*}
  case $_o in ''|*[!0-9a-f]*) VEND_WHY="the canon clone listed an unreadable blob id for lib-vend-class.sh"; return 1 ;; esac
  [ "${#_o}" = 40 ] || [ "${#_o}" = 64 ] || { VEND_WHY="the canon clone listed an unreadable blob id for lib-vend-class.sh"; return 1; }
  _d=$(mktemp -d 2>/dev/null) && [ -d "$_d" ] || { VEND_WHY="mktemp failed, so the trusted classifier could not be staged"; return 1; }
  if ! git -C "$_c" cat-file blob "$_o" > "$_d/lib-vend-class.sh" 2>/dev/null || [ ! -s "$_d/lib-vend-class.sh" ]; then
    rm -rf "$_d"; VEND_WHY="canon's lib-vend-class.sh (blob $_o) could not be read from the canon clone"; return 1
  fi
  _b=${BASH:-}; [ -n "$_b" ] && [ -x "$_b" ] || _b=bash
  _out=$(BASH_ENV='' ENV='' "$_b" --noprofile --norc -c '
    if ! . "$1" 2>/dev/null || [ "${VEND_CLASS_LIB_LOADED:-}" != 1 ] || ! declare -F vend_class >/dev/null 2>&1; then
      printf "x\n\n0\ncanon'"'"'s lib-vend-class.sh did not load\nEND"; exit 0
    fi
    shift; vend_class "$@"; r=$?
    printf "%s\n%s\n%s\n%s\nEND" "$r" "${VEND_CANON_SHA:-}" "${VEND_N:-0}" "${VEND_WHY:-}"' \
    vend-class-trusted "$_d/lib-vend-class.sh" "$1" "$2" "$3" "$_c" ${5:+"$5"} 2>/dev/null)
  rm -rf "$_d"
  # The answer ends in an END line: $(…) strips trailing newlines, so without it an
  # empty VEND_WHY would cost the answer its last separator.
  case $_out in *$'\n'*$'\n'*$'\n'*$'\nEND') _out=${_out%$'\nEND'} ;; *) VEND_WHY="the trusted classifier gave no readable answer"; return 1 ;; esac
  _rc=${_out%%$'\n'*}; _out=${_out#*$'\n'}
  _sha=${_out%%$'\n'*}; _out=${_out#*$'\n'}
  _n=${_out%%$'\n'*}; VEND_WHY=$(printf '%s' "${_out#*$'\n'}" | tr -d '\000-\037\177')
  if [ "$_rc" = 0 ] && [ "$_sha" = "$_m" ] && case $_n in ''|*[!0-9]*|0*) false ;; *) true ;; esac; then
    VEND_CANON_SHA=$_sha; VEND_N=$_n; VEND_WHY=''; return 0
  fi
  if [ "$_rc" = 0 ] && [ "$_sha" != "$_m" ]; then
    VEND_WHY="the classifier was loaded from canon $_m but anchored the class at ${_sha:-nothing}: the canon clone moved during the check (retry)"
  fi
  [ -n "$VEND_WHY" ] || VEND_WHY="the trusted classifier did not affirm the class"
  return 1
}
# <<< VEND-CLASS-TRUSTED-END

# THE VEND CLASS, AS OF THE MERGE (2.4, #856). A vend PR (scripts/vend.sh's PR) owes no
# review, and the merge gate let it through on that class; post used to derive rigor from
# the paths alone and queue an LC-15 review-recovery carry for every vend (Referrals #364).
# The class is decided by the gate's own loader above (canon's lib-vend-class.sh from the
# canon clone, never from this directory, which a PR's tree can be), on GitHub's file list
# and the PR's merge base, exactly as the gate decided it.
#
# AS OF THE MERGE, NOT AS OF NOW. The lib refuses any anchor but canon main's TIP, and
# close-out runs after the merge: by then canon may have moved on (it does, every time a
# fix is promoted), and the vend would read as a debt. So the classifier runs against a
# VIEW of the canon clone (a bare repo that borrows its objects) whose origin/main is V,
# the canon commit the head's record names, and only when V was canon main's tip at the
# PR's merge: V is on canon main's first-parent line, and the commit after V on that line
# (if any) was committed after the PR's mergedAt. The lib that runs is then canon's own at
# V: the classifier the gate ran. Every way of not knowing is NOT a vend (fail closed):
# no clone, V off the first-parent line, a successor dated at or before the merge, a stale
# gate clone that let a vend through after canon had moved (residual: that PR is then
# treated as unreviewed, and recovering its review is the safe direction).
# vend_fact <pr> -> VEND_J. Reads FILES_OK / ALLP (pr_files <pr>) for GitHub's list.
vend_hex() { case $1 in ''|*[!0-9a-f]*) return 1 ;; esac; [ "${#1}" = 40 ] || [ "${#1}" = 64 ]; }
vend_no() { jesc "$1"; VEND_J="{\"ok\":false,\"why\":$_j}"; }
vend_fact() {
  local pr="$1" refs st base head merged rec v main succ sdate od vd lf mb top rc
  VEND_J=null
  if ! refs=$(with_timeout 120 gh pr view "$pr" --json state,baseRefOid,headRefOid,mergedAt \
      --jq '[.state, (.baseRefOid // ""), (.headRefOid // ""), (.mergedAt // "")] | join(" ")' 2>"$TMPE"); then
    vend_no "gh pr view $pr failed: $(tail -n 1 "$TMPE" 2>/dev/null)"; return
  fi
  refs=$(printf '%s' "$refs" | tr -d '\r')
  read -r st base head merged <<< "$refs"
  vend_hex "$head" || { vend_no "PR #$pr's head commit could not be read"; return; }
  # 2.7 (#909): a shallow clone answers merge-base and first-parent questions from a cut
  # graph, so it is refused before any of them is asked (as #868 refuses it). The
  # replace/graft guard at the top of this script covers the rest of the class.
  [ "$(git rev-parse --is-shallow-repository 2>/dev/null)" = false ] \
    || { vend_no "this clone is shallow (or its depth could not be read), so the vend class cannot be read from it (git fetch --unshallow)"; return; }
  git cat-file -e "$head^{commit}" 2>/dev/null || with_timeout 120 git fetch --quiet origin "$head" >/dev/null 2>&1
  git cat-file -e "$head^{commit}" 2>/dev/null || { vend_no "PR #$pr's head $head is not in this clone (git fetch origin)"; return; }
  rec=$(git ls-tree --full-tree "$head" -- .claude/vend-record.tsv 2>/dev/null | tr -d '\r')
  [ -n "$rec" ] || return 0   # no vend record: an ordinary PR, and nothing to say
  [ "$st" = MERGED ] || { vend_no "PR #$pr is ${st:-in an unknown state}, not MERGED"; return; }
  printf '%s' "$merged" | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$' \
    || { vend_no "PR #$pr's merge time could not be read"; return; }
  vend_hex "$base" || { vend_no "PR #$pr's base commit could not be read"; return; }
  git cat-file -e "$base^{commit}" 2>/dev/null || with_timeout 120 git fetch --quiet origin "$base" >/dev/null 2>&1
  mb=$(git merge-base "$base" "$head" 2>/dev/null) || { vend_no "PR #$pr's base and head are not both in this clone (git fetch origin)"; return; }
  [ -n "$FILES_OK" ] || { vend_no "PR #$pr's changed files could not be listed: $FERR"; return; }
  [ -n "${CODEX_LOCAL_CLONE:-}" ] || { vend_no "CODEX_LOCAL_CLONE is not set, so no canon clone anchors the class"; return; }
  # V: the canon commit the head's record names (exactly one line, as the lib demands).
  set -- $rec
  [ "${2:-}" = blob ] && vend_hex "${3:-}" || { vend_no "the head's .claude/vend-record.tsv is not a file"; return; }
  v=$(git cat-file blob "$3" 2>/dev/null | tr -d '\r' | sed -n 's/^# canon-sha: \([0-9a-f]\{40\}\)$/\1/p')
  [ -n "$v" ] && [ "$(printf '%s\n' "$v" | wc -l | tr -d ' ')" = 1 ] \
    || { vend_no "the head's vend record has no single '# canon-sha: <40 hex>' line"; return; }
  # AUTHENTICATED AND FRESH FIRST (#849 item 2): "V is the tip now" below is only true of
  # a clone that is canon and current. A clone left at V would read V as the tip at the
  # merge however far canon has moved since. canon_clone_ok (the loader block above)
  # checks the origin, fetches, and proves the fetch; CANON_TIP is the commit it proved.
  canon_clone_ok "$CODEX_LOCAL_CLONE" || { vend_no "$CANON_WHY: not class vend"; return; }
  main=$CANON_TIP
  [ "$(git -C "$CODEX_LOCAL_CLONE" rev-parse --is-shallow-repository 2>/dev/null)" = false ] \
    || { vend_no "the canon clone is shallow (or its depth could not be read), so canon main's first-parent line is cut (git -C <clone> fetch --unshallow)"; return; }
  vend_hex "$main" || { vend_no "the canon clone has no origin/main (git -C <clone> fetch origin)"; return; }
  # Was V canon main's tip when the PR merged? "at " = V is the tip now; "at <c>" = c
  # followed V on the first-parent line; "none" = V is not on that line.
  succ=$(git -C "$CODEX_LOCAL_CLONE" rev-list --first-parent "$main" 2>/dev/null | tr -d '\r' \
    | awk -v v="$v" '$0 == v { print "at " p; f = 1; exit } { p = $0 } END { if (!f) print "none" }')
  case $succ in
    'at ') ;;
    'at '*)
      succ=${succ#at }
      sdate=$(TZ=UTC git -C "$CODEX_LOCAL_CLONE" show -s --format=%cd --date=format-local:%Y-%m-%dT%H:%M:%SZ "$succ" 2>/dev/null | tr -d '\r')
      printf '%s' "$sdate" | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$' \
        || { vend_no "the date canon main moved past $v could not be read"; return; }
      [[ "$sdate" > "$merged" ]] \
        || { vend_no "canon main moved past $v at $sdate (${succ:0:12}), and PR #$pr merged at $merged: the vend was not of canon main's tip when it merged"; return; } ;;
    *) vend_no "canon commit $v is not on canon main's first-parent line in the canon clone (git -C <clone> fetch origin)"; return ;;
  esac
  od=$(git -C "$CODEX_LOCAL_CLONE" rev-parse --path-format=absolute --git-common-dir 2>/dev/null | tr -d '\r')
  [ -n "$od" ] && [ -d "$od/objects" ] || { vend_no "the canon clone's object store could not be located"; return; }
  vd=$(mktemp -d 2>/dev/null) && [ -d "$vd" ] || { vend_no "mktemp failed"; return; }
  if ! git init -q --bare "$vd/canon" >/dev/null 2>&1 || ! mkdir -p "$vd/canon/objects/info" \
     || ! printf '%s/objects\n' "$od" > "$vd/canon/objects/info/alternates" \
     || ! git -C "$vd/canon" update-ref refs/remotes/origin/main "$v" >/dev/null 2>&1; then
    rm -rf "$vd"; vend_no "the as-of-merge view of the canon clone could not be built"; return
  fi
  lf="$vd/paths"; printf '%s\n' ${ALLP[@]+"${ALLP[@]}"} > "$lf"
  top=$(git rev-parse --show-toplevel 2>/dev/null | tr -d '\r'); [ -n "$top" ] || top=.
  # The view has no origin and no FETCH_HEAD by design: its "origin/main" is V. The clone
  # it borrows from was authenticated above, so the loader runs at V directly.
  vend_class_trusted_at "$v" "$top" "$mb" "$head" "$vd/canon" "$lf"; rc=$?
  rm -rf "$vd"
  if [ "$rc" = 0 ] && [ "$VEND_CANON_SHA" = "$v" ]; then
    VEND_J="{\"ok\":true,\"canonSha\":\"$v\",\"n\":$VEND_N,\"head\":\"$head\",\"mergedAt\":\"$merged\"}"
  else
    vend_no "${VEND_WHY:-the trusted classifier did not affirm the class}"
  fi
}

if [ "$MODE" = vend ]; then
  pr_files "$PR"; vend_fact "$PR"; printf '%s\n' "$VEND_J"; exit 0
fi

if [ "$MODE" = post ]; then
  gh_json view pr view "$PR" --json state,mergeCommit,mergedAt,mergedBy,headRefName,headRefOid,title,baseRefName \
    --jq '{state, headRefName, baseRefName: (.baseRefName // ""), headRefOid: (.headRefOid // ""), title: (.title // ""), mergeCommit: (.mergeCommit.oid // ""), mergedAt: (.mergedAt // ""), mergedBy: (.mergedBy.login // "")} | tojson'
  VIEW="$_j"
  gh_lines bodyLines body '.body'; BODY="$_j"; BFOLD=$FOLDED
  gh_lines commentLines comments '.comments[].body'; COMMENTS="$_j"; CFOLD=$FOLDED

  # THE RECORDS PR (#801, LAW #1361/#1362): the work PR merged before prep and its
  # records merged in another PR. Its state, base, whether its title or body names #PR,
  # and the record paths of its file list ride under the same sha256; close-out.js
  # decides whether they count. Read BEFORE the work PR's files, which reuse the globals.
  RECORDS_J=""
  if [ -n "$RECPR" ]; then
    gh_json recordsView pr view "$RECPR" --json state,baseRefName,mergedAt,mergeCommit,title,body \
      --jq "{state, baseRefName: (.baseRefName // \"\"), mergedAt: (.mergedAt // \"\"), mergeCommit: (.mergeCommit.oid // \"\"), mentionsPr: (((.title // \"\") + \"\\n\" + (.body // \"\")) | test(\"(^|[^#/A-Za-z0-9_])#$PR([^0-9]|\$)\"))} | tojson"
    RV="$_j"
    if [ "$RV" != null ]; then
      pr_files "$RECPR"
      if [ -n "$FILES_OK" ]; then
        _a=(); for _p in ${NEWP[@]+"${NEWP[@]}"}; do relay_path "$_p" && _a+=("$_p"); done
        if [ "${#_a[@]}" -gt 0 ]; then jarr "${_a[@]}"; else _j='[]'; fi
        RV="${RV%\}},\"files\":$_j}"
      else err recordsFiles "$FERR"; fi
    fi
    RECORDS_J=",\"recordsPr\":$RECPR,\"recordsView\":$RV"
  fi

  pr_files "$PR"

  # THE ROUTE (#555): a derivation that fails is reported AS ITS ERROR.
  ROUTER='{"ok":false,"error":"not run"}'
  if [ -n "$FILES_OK" ]; then
    rout=$(printf '%s\n' ${ALLP[@]+"${ALLP[@]}"} | with_timeout 120 bash "$HERE/route-from-diff.sh" --stdin 2>"$TMPE"); rrc=$?
    rmsg=$(tail -n 1 "$TMPE" 2>/dev/null)
    if [ "$rrc" -eq 124 ]; then jesc "route-from-diff.sh timed out after 120s"; ROUTER="{\"ok\":false,\"error\":$_j}"
    elif [ "$rrc" -ne 0 ]; then jesc "route-from-diff.sh exit $rrc: ${rmsg:-no message}"; ROUTER="{\"ok\":false,\"error\":$_j}"
    elif [[ $rout =~ \"rigor\":\"([a-z]+)\" ]]; then
      rig="${BASH_REMATCH[1]}"; unres=false
      case "$rout" in *'"unresolved":true'*) unres=true ;; esac
      ROUTER="{\"ok\":true,\"rigor\":\"$rig\",\"unresolved\":$unres}"
    else jesc "route-from-diff.sh printed no rigor: $rout"; ROUTER="{\"ok\":false,\"error\":$_j}"; fi
  else
    jesc "$FERR"; ROUTER="{\"ok\":false,\"error\":$_j}"
  fi

  # THE VEND CLASS, as of the merge (2.4, #856): null, or the judged fact close-out.js reads.
  vend_fact "$PR"

  REVIEWER='""'
  if rv=$(with_timeout 120 bash "$HERE/per-pr-reviewer.sh" --pr "$PR" 2>/dev/null) && [[ $rv =~ per-pr-reviewer=([a-z-]+) ]]; then
    REVIEWER="\"${BASH_REMATCH[1]}\""
  else err reviewer "per-pr-reviewer.sh --pr $PR printed no per-pr-reviewer= line"; fi

  # THE FILES THE JUDGE READS: full list to the debug file, the superset to the relay.
  FILES_FULL=null; FILES_RELAY=null; FCOUNT=0; FSHA=""
  if [ -n "$FILES_OK" ]; then
    if [ "${#NEWP[@]}" -gt 0 ]; then jarr "${NEWP[@]}"; else _j='[]'; fi; FILES_FULL="$_j"
    FCOUNT=${#NEWP[@]}; FSHA=$(printf '%s\n' ${NEWP[@]+"${NEWP[@]}"} | sha256)
    _a=(); for _p in ${NEWP[@]+"${NEWP[@]}"}; do relay_path "$_p" && _a+=("$_p"); done
    if [ "${#_a[@]}" -gt 0 ]; then jarr "${_a[@]}"; else _j='[]'; fi; FILES_RELAY="$_j"
  else err files "$FERR"; fi

  # THE ID HIGH-WATER (R13). post allocates ids for this merge's findings; it must see
  # every C<pr>-n this clone has ever held — the queue, the drain log, the CARRIED lines
  # on the local default branch — and the texts it already queued, or a re-run after a
  # drain reuses an id the log already marks CARRIED and the finding vanishes.
  HIST_IDS=" "; HIST_LINES=""
  if [ -n "$CARRY_TEXT" ]; then
    # This PR's QUEUED lines ride too, so a re-run without args.carry still sees the
    # findings it already queued (carryNewEntries skips a text it has seen).
    while IFS= read -r _l; do queue_line_id "$_l"; case "$_qid" in "C$PR-"*) HIST_IDS="$HIST_IDS$_qid "; jesc "$_l"; HIST_LINES="$HIST_LINES,$_j" ;; esac; done <<< "$CARRY_TEXT"
  fi
  if [ -r "$DRAINED_PATH" ]; then
    while IFS= read -r rec; do
      lit="${rec#*\"line\":\"}"; lit="${lit%\"\}}"
      jdec "$lit"; queue_line_id "$_d"
      case "$_qid" in "C$PR-"*) HIST_IDS="$HIST_IDS$_qid "; jesc "${_d%$'\r'}"; HIST_LINES="$HIST_LINES,$_j" ;; esac
    done < <(grep -F '"line":"' "$DRAINED_PATH" 2>/dev/null | grep -F "C$PR-")   # decoded + matched above, any spacing (#656)
  fi
  if resolve_default 2>/dev/null && obs_at "$DEFAULT_REF"; then
    _log="$_obs"
    while read -r _id _oc; do case "$_id" in "C$PR-"*) HIST_IDS="$HIST_IDS$_id " ;; esac; done < <(printf '%s\n' "$_log" | carried_scan)
  fi
  # shellcheck disable=SC2086
  set -- $HIST_IDS; if [ $# -gt 0 ]; then jarr "$@"; else _j='[]'; fi; HIST_J="$_j"


  # THE LUDICROUS LEDGER ENTRY (#613, #780). A [ludicrous] merge skips its review by
  # design, and the merge gate records that debt in <state>/ludicrous-ledger/PR-<n>
  # (declaration.sh ledger-add), where declaration.sh sweep collects it. close-out
  # step 1 accepts that entry in place of a verdict ONLY when it names this PR and
  # this PR's merged head; the raw file rides here and close-out.js judges it.
  # null = no entry; {error} = an entry that could not be read (never "no entry").
  LUD=null
  _lst="${LETTUCE_STATE_DIR:-$LDIR}"
  if [ -n "$_lst" ] && [ -e "$_lst/ludicrous-ledger/PR-$PR" ]; then
    _lf="$_lst/ludicrous-ledger/PR-$PR"
    if [ -f "$_lf" ] && [ -r "$_lf" ] && [ "$(wc -c < "$_lf" 2>/dev/null | tr -d ' ')" -le 4096 ] 2>/dev/null; then
      jesc "$(cat "$_lf")"; _lt="$_j"; jesc "$_lf"; LUD="{\"path\":$_j,\"text\":$_lt}"
    else
      jesc "$_lf is not a readable file of at most 4096 bytes"; LUD="{\"error\":$_j}"
    fi
  fi

  carry_json; CJ="$_j"
  executor_fact; EXEC_FACT="$_j"
  EXTRA=""
  [ -n "$DRAIN_J" ] && EXTRA="$EXTRA,\"drained\":$DRAIN_J"
  [ -n "$DRAINERR_J" ] && EXTRA="$EXTRA,\"drainError\":$DRAINERR_J"
  COMMON_J="\"router\":$ROUTER,\"reviewer\":$REVIEWER,\"vend\":$VEND_J,\"ludicrous\":$LUD,\"carry\":$CJ,\"prCarryIds\":$HIST_J,\"prCarryLines\":[${HIST_LINES#,}]$EXTRA$RECORDS_J,\"executor\":$EXEC_FACT,\"errors\":{${ERRORS#,}}"
  VIEW_R="$VIEW"; VIEW_F="$VIEW"
  if [ "$VIEW" != null ]; then
    VIEW_R="${VIEW%\}},\"files\":$FILES_RELAY,\"filesCount\":$FCOUNT,\"filesSha256\":\"$FSHA\"}"
    VIEW_F="${VIEW%\}},\"files\":$FILES_FULL}"
  fi
  RELAY="{\"v\":2,\"mode\":\"post\",\"pr\":$PR,\"view\":$VIEW_R,\"bodyLines\":$BODY,\"commentLines\":$COMMENTS,\"folded\":$((CFOLD+BFOLD)),$COMMON_J}"
  FULL="{\"v\":2,\"mode\":\"post\",\"pr\":$PR,\"view\":$VIEW_F,\"bodyLines\":$BODY,\"commentLines\":$COMMENTS,$COMMON_J}"
  SIZES="view=${#VIEW_R},commentLines=${#COMMENTS},bodyLines=${#BODY},prCarryLines=${#HIST_LINES}"
  emit "$RELAY" "$FULL" "pr$PR" "{\"v\":2,\"mode\":\"post\",\"pr\":$PR" "$SIZES"
  exit 0
fi

# ── prep ─────────────────────────────────────────────────────────────────────
if [ -n "$NOPR" ]; then
  jesc "$HEAD_BRANCH"; _hb="$_j"; jesc "$BASE_X"; _bx="$_j"
  VIEW="{\"state\":\"NO_PR\",\"headRefName\":$_hb,\"baseRefName\":$_bx}"
  BODY='[]'
  BASE="$BASE_X"; FETCHED=1
else
  gh_json view pr view "$PR" --json state,headRefName,baseRefName --jq '{state, headRefName, baseRefName} | tojson'
  VIEW="$_j"
  gh_lines bodyLines body '.body'; BODY="$_j"
  BASE=""; FETCHED=""
  [[ $VIEW =~ \"baseRefName\":\"([^\"]+)\" ]] && BASE="${BASH_REMATCH[1]}"
fi
str_or_err() {   # str_or_err <field> <cmd…> -> _j
  local f="$1" out; shift
  if out=$("$@" 2>/dev/null); then jesc "$out"; else err "$f" "$* failed"; _j=null; fi
}
str_or_err headBranch "${GIT[@]}" rev-parse --abbrev-ref HEAD; HEAD_J="$_j"
str_or_err headSha "${GIT[@]}" rev-parse HEAD; HEADSHA_J="$_j"
str_or_err toplevel "${GIT[@]}" rev-parse --show-toplevel; TOP_J="$_j"
str_or_err commonDir "${GIT[@]}" rev-parse --path-format=absolute --git-common-dir; COMMON_J="$_j"
# Unscoped on purpose: the caller's own checkout is the repository gh read the PR
# from, and a named worktree must share it.
str_or_err sessionCommonDir git rev-parse --path-format=absolute --git-common-dir; SCOMMON_J="$_j"

BASE_J=null; FROZEN_J=null; DIFF_R=null; DIFF_F=null; DCOUNT=0; DSHA=""; BASETIP_J=null; MB_J=null; mb=""
if [ -n "$BASE" ]; then
  if [ -z "$FETCHED" ]; then
    with_timeout 120 "${GIT[@]}" fetch -q origin "$BASE" >/dev/null 2>&1 || err fetch "git fetch origin $BASE failed; the base below may be stale"
  fi
  if tip=$("${GIT[@]}" rev-parse -q --verify "refs/remotes/origin/$BASE^{commit}" 2>/dev/null); then jesc "$tip"; BASETIP_J="$_j"; fi
  if obs_at "origin/$BASE"; then carried_pairs <<< "$_obs"; BASE_J="$_j"
  else err baseCarried "origin/$BASE's observations (the log or records/observations/) cannot be read"; fi
  if mb=$("${GIT[@]}" merge-base "origin/$BASE" HEAD 2>/dev/null); then
    jesc "$mb"; MB_J="$_j"
    # NUL-delimited, renames with BOTH paths (#592's idiom, here for prep). A path with
    # a control character fails the list closed: it cannot be relayed faithfully.
    _a=(); _st=""; _bad=""; _need=0
    # #671 (LMZ 1.99m, LAWAP 3.0): the diff fed the loop through `<(git diff …; printf
    # 'END\0')`, so its exit status was lost, a failed or truncated diff read as a complete
    # (shorter) list, and a record cut mid-way took END as a path. Now the diff goes to a
    # file, its exit status is checked, and the last record must be whole.
    _dz="$TMPE.diffz"; _drc=0
    "${GIT[@]}" -c core.quotepath=false diff -z --name-status -M "$mb" HEAD > "$_dz" 2>/dev/null || _drc=$?
    while IFS= read -r -d '' _tok; do
      if [ "$_need" -eq 0 ]; then
        _st="$_tok"; case "$_st" in R*|C*) _need=2 ;; *) _need=1 ;; esac; continue
      fi
      case "$_tok" in *[[:cntrl:]]*) _bad=1 ;; esac
      _a+=("$_tok"); _need=$((_need-1))
    done < "$_dz"
    # a trailing record with no NUL after it (cut off mid-path) is unread by `read -d ''`
    [ -s "$_dz" ] && [ "$(tail -c 1 "$_dz" | od -An -tx1 | tr -d ' \n')" != 00 ] && _need=1
    rm -f "$_dz"
    if [ "$_drc" -ne 0 ]; then err branchDiff "git diff --name-status against the merge base failed (exit $_drc), so the file list is unknown"
    elif [ "$_need" -ne 0 ]; then err branchDiff "git diff --name-status ended mid-record (truncated), so the file list is incomplete"
    elif [ -n "$_bad" ]; then err branchDiff "a changed path holds a control character, so the file list cannot be relayed faithfully"
    else
      if [ "${#_a[@]}" -gt 0 ]; then jarr "${_a[@]}"; else _j='[]'; fi; DIFF_F="$_j"
      DCOUNT=${#_a[@]}; DSHA=$(printf '%s\n' ${_a[@]+"${_a[@]}"} | sha256)
      _r=(); for _p in ${_a[@]+"${_a[@]}"}; do relay_path "$_p" && _r+=("$_p"); done
      # FROZEN HISTORY (#862): a changed path whose merge-base or base-tip copy carries
      # the marker. Any read failure leaves FROZEN_J null (unverified), never [].
      _fz=(); _fzok=1
      for _p in ${_a[@]+"${_a[@]}"}; do
        case "$_p" in *.md) ;; *) continue ;; esac   # the frozen files are all markdown
        for _rv in "$mb" "origin/$BASE"; do
          # 2.7 (#862 follow-up 1): "absent" must be an ANSWER, never a read error.
          # `cat-file -e` is 1 for both, so an unreadable candidate used to read as
          # absent and the frozen check passed (fail open). ls-tree errors non-zero
          # and lists nothing for a path that is not there.
          _fe=$("${GIT[@]}" ls-tree --full-tree "$_rv" -- "$_p" 2>/dev/null) || { _fzok=""; break; }
          case "$_fe" in '100644 blob '*|'100755 blob '*) ;; *) continue ;; esac
          _fb=$(MSYS2_ARG_CONV_EXCL="$_rv:" "${GIT[@]}" show "$_rv:$_p" 2>/dev/null) || { _fzok=""; break; }
          # A WHOLE LINE only, as records.sh frozen-check reads it: CHANGELOG.md
          # quotes the marker in its #862 entry and is not frozen (#867).
          _fb=$'\n'"${_fb//$'\r'/}"$'\n'
          case "$_fb" in *$'\n'"$FROZEN_MARK"$'\n'*) _fz+=("$_p"); break ;; esac
        done
      done
      if [ -n "$_fzok" ]; then if [ "${#_fz[@]}" -gt 0 ]; then jarr "${_fz[@]}"; else _j='[]'; fi; FROZEN_J="$_j"
      else err frozenTouched "a frozen-history candidate could not be read at the merge base or base tip"; fi
      if [ "${#_r[@]}" -gt 0 ]; then jarr "${_r[@]}"; else _j='[]'; fi; DIFF_R="$_j"
    fi
  else err branchDiff "git merge-base/diff against origin/$BASE failed"; fi
else
  err baseCarried "the PR's base branch is unknown"; err branchDiff "the PR's base branch is unknown"
fi

ROOT=$("${GIT[@]}" rev-parse --show-toplevel 2>/dev/null) || ROOT="${WT:-.}"
carried_pairs < <(obs_tree "$ROOT"); BR_J="$_j"

PORC_R=null; PORC_F=null
if st=$("${GIT[@]}" status --porcelain 2>/dev/null); then
  _a=(); _r=()
  while IFS= read -r _l; do
    [ -n "$_l" ] || continue
    _a+=("$_l"); case "$_l" in *docs/audits/*|*docs/orchestration/*) _r+=("$_l") ;; esac
  done <<< "$st"
  if [ "${#_a[@]}" -gt 0 ]; then jarr "${_a[@]}"; else _j='[]'; fi; PORC_F="$_j"
  if [ "${#_r[@]}" -gt 0 ]; then jarr "${_r[@]}"; else _j='[]'; fi; PORC_R="$_j"
else err porcelain "git status --porcelain failed"; fi

# THE HANDOFF (item 3): the branch's HANDOFF.md, hashed, and — when the caller
# named how it was produced — the hash that proves it: the source file's for a
# path, or the last <bytes> of the file's for an appended delta.
# 2.5 (#862): the branch's OWN record, docs/orchestration/records/handoff/<branch-slug>.md,
# where <branch-slug> is the PR's head branch (the no-PR head) slugified as close-out.js does.
_hbn=""; [[ $VIEW =~ \"headRefName\":\"([^\"]+)\" ]] && _hbn="${BASH_REMATCH[1]}"
[ -n "$_hbn" ] || _hbn=$("${GIT[@]}" rev-parse --abbrev-ref HEAD 2>/dev/null)
slugify "$_hbn"; HREL="docs/orchestration/records/handoff/$_s.md"
HF="$ROOT/$HREL"
jesc "$HREL"; HPATH_J="$_j"
HJ="{\"exists\":false,\"path\":$HPATH_J}"
if [ -f "$HF" ] && [ ! -L "$HF" ]; then   # a symlinked record is not a record (#862)
  _h=$(tr -d '\r' < "$HF"); _hs=$(printf '%s' "$_h" | sha256)
  # rawSha256 is over the file's exact bytes: a path is COPIED, so it must match
  # its source byte for byte (codex r1 on #577); the canonical hash serves the delta.
  HJ="{\"exists\":true,\"path\":$HPATH_J,\"sha256\":\"$_hs\",\"rawSha256\":\"$(sha256 < "$HF")\""
  if [ -n "$HSRC" ]; then
    if [ -f "$HSRC" ]; then HJ="$HJ,\"sourceRawSha256\":\"$(sha256 < "$HSRC")\""
    else err handoffSource "--handoff-source $HSRC is not a readable file"; fi
  fi
  if [ -n "$HTAIL" ]; then
    HJ="$HJ,\"tailBytes\":$HTAIL,\"tailSha256\":\"$(printf '%s' "$_h" | tail -c "$HTAIL" | sha256)\""
    # ...and the file must START with the merge base's HANDOFF (codex r2 on #577): a
    # delta is ADDED, so a file overwritten with just the delta also ends with it and
    # must not pass. Absent at the merge base = an empty prefix.
    if [ -n "${mb:-}" ]; then
      if MSYS2_ARG_CONV_EXCL="$mb:" "${GIT[@]}" cat-file -e "$mb:$HREL" 2>/dev/null; then   # #908
        _b=$(MSYS2_ARG_CONV_EXCL="$mb:" "${GIT[@]}" show "$mb:$HREL" 2>/dev/null | tr -d '\r')
      else _b=""; fi
      if [ "$(printf '%s' "$_h" | head -c "${#_b}" | sha256)" = "$(printf '%s' "$_b" | sha256)" ]; then HJ="$HJ,\"basePrefixOk\":true"
      else HJ="$HJ,\"basePrefixOk\":false"; fi
    else
      err handoffBase "the merge base is unknown, so whether $HREL still starts with the base's version is unknown"
    fi
  fi
  HJ="$HJ}"
fi

carry_json; CJ="$_j"
executor_fact; EXEC_FACT="$_j"
if [ -n "$NOPR" ]; then
  slugify "$HEAD_BRANCH"; KEY="$_s-$(printf '%s' "$("${GIT[@]}" rev-parse HEAD 2>/dev/null)" | cut -c1-7)"
  jesc "$HEAD_BRANCH"; _hb="$_j"; jesc "origin/$BASE_X"; _bo="$_j"
  ID_J="\"pr\":null,\"noPr\":true,\"head\":$_hb,\"base\":$_bo"
else
  KEY="pr$PR"; ID_J="\"pr\":$PR"
fi
SHARED="\"headBranch\":$HEAD_J,\"headSha\":$HEADSHA_J,\"baseTipSha\":$BASETIP_J,\"mergeBaseSha\":$MB_J,\"toplevel\":$TOP_J,\"commonDir\":$COMMON_J,\"sessionCommonDir\":$SCOMMON_J,\"baseCarried\":$BASE_J,\"branchCarried\":$BR_J,\"frozenTouched\":$FROZEN_J"
TAIL="\"handoff\":$HJ,\"carry\":$CJ,\"executor\":$EXEC_FACT,\"errors\":{${ERRORS#,}}"
RELAY="{\"v\":2,\"mode\":\"prep\",$ID_J,\"view\":$VIEW,\"bodyLines\":$BODY,$SHARED,\"branchDiff\":$DIFF_R,\"branchDiffCount\":$DCOUNT,\"branchDiffSha256\":\"$DSHA\",\"porcelain\":$PORC_R,$TAIL}"
FULL="{\"v\":2,\"mode\":\"prep\",$ID_J,\"view\":$VIEW,\"bodyLines\":$BODY,$SHARED,\"branchDiff\":$DIFF_F,\"porcelain\":$PORC_F,$TAIL}"
SIZES="bodyLines=${#BODY},baseCarried=${#BASE_J},branchCarried=${#BR_J},branchDiff=${#DIFF_R},porcelain=${#PORC_R}"
emit "$RELAY" "$FULL" "$KEY" "{\"v\":2,\"mode\":\"prep\",$ID_J" "$SIZES"
