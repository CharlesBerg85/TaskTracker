# lib-pr-slot.sh — the PR SLOT ledger: config, fetch, replay (LCX 2.0q, #699).
# Sourced, never run. Used by pr-create-gate.sh (the gate), scripts/pr-slot.sh
# (the CLI) and scripts/pre-archive-check.sh. Version 1.5 (#766: prslot_same_change; #776: its cost; #800: merge-mode.conf; #908: MSYS-excluded `<rev>:<path>` reads; #898: a default branch that is neither main nor master, with no origin/HEAD).
#
# THE LEDGER is the comment stream of the project's PR SLOT issue
# (patterns/conductor-mesh.md §10). The FIRST LINE of each comment is its ledger
# line; the rest of the comment is free commentary. The issue body's "current
# line" table is DISPLAY ONLY: it is rebuilt from this replay by
# `pr-slot.sh render`, and nothing that decides anything reads it.
#
#   PROTOCOL 1                                         cutover: replay starts here
#   QUEUE    <branch> head=<sha> verdict=<run|none-owed> by <conductor> (<human>)
#   CLAIM    <branch> head=<sha> [queued=<sha>] [fix] by <conductor> (<human>)
#   CLAIM    live:<label> by <conductor> (<human>)     a live-environment change
#   RELEASE  <branch|live:label> [#<PR>] uat=green|red|none [merge=<sha>] [run=<id>] (<human>)
#   RELEASE  <branch> [#<PR>] ci=red (<human>)         red CI past 30 min
#   LEAVE    <branch> (<human>)
#   OVERRIDE next=<branch>|drop=<branch>|free|unfreeze <reason …>
#
# REPLAY is a pure function of the ordered comments (prslot_replay): no clock, no
# network. A line that names a verb but breaks a rule is kept in `ignored` with
# its reason, so `status` can say why it did not count. Rules:
#   - only comments by OWNER / MEMBER / COLLABORATOR count;
#   - an EDITED comment (updated_at != created_at) never counts: re-post instead;
#   - only events after the LATEST `PROTOCOL 1` count. The legacy MERGE SLOT
#     dialects before it (734 free-form lines on liquid-manzana#216 alone) are not
#     replayed; `pr-slot.sh init` posts the cutover line when the slot is free;
#   - QUEUE: same branch + same head = no-op; a changed head goes to the back;
#   - CLAIM (branch): the slot is free, the head is a full sha, and the branch is
#     first in line, or the line is empty, or an OVERRIDE next= names it, or its
#     TURN has come: with the slot free since F, line entry k (0-based) may claim
#     from F + 1800·k seconds (a holder that never shows up costs the line 30
#     minutes per entry, not forever). F resets on every release;
#   - a queued branch's CLAIM is for its queued head, or names it (queued=<sha>):
#     pr-slot.sh writes queued= only when the new head is the SAME CHANGE (a base
#     merge while waiting), so a spot is never carried to a different change;
#   - while FROZEN (a RELEASE uat=red), only a CLAIM carrying `fix` counts;
#   - CLAIM live:<label> needs a free slot (and `fix` while frozen), not a turn:
#     a live change is short and §10 already serialises it;
#   - CLAIM, RELEASE, LEAVE and a changed-head QUEUE count only from the login
#     that owns the entry; another login changes it only through OVERRIDE;
#   - legacy `CLAIM #N` / `RELEASE #N` after the cutover are ignored.
#
# THE CONFIG (.claude/pr-slot.conf) is read from origin's DEFAULT branch, never
# the working tree or the PR branch, so a branch cannot edit itself out of the
# slot: `mode=shared repo=<owner>/<repo> issue=<N> version=1` (repo= must be this
# checkout's origin, so a conf copied into another project refuses), or `mode=solo`. A missing file is solo
# with a notice; anything else malformed refuses.

#
# 1.3 (#800): the file is `.claude/merge-mode.conf` (the old name is still read)
# and says HOW merges are serialised: `mode=off` (none; the default), `mode=queue
# repo=<owner>/<repo> version=2` (GitHub's merge queue), or `mode=slot repo=…
# issue=<N> version=2` (this ledger; deprecated). See prslot__parse.

PRSLOT_LIB_VERSION=1.5
PRSLOT_TURN_SECONDS=1800

# PRSLOT_MQ_JQ (#800 PR C) — the ONE reading of `gh api repos/<o>/<r>/rules/branches/<base>`
# that decides whether a merge queue is ready to take an enqueue; admin-merge-gate
# (QUEUE_NOT_ENABLED) and `pr-slot.sh doctor` both use it, so they cannot drift.
# It prints "none" when the base has no merge_queue rule, else
# "<max_entries_to_build> <max_entries_to_merge> <checks>", where <checks> is
# "pinned" (at least one required status check, EVERY one pinned to GitHub
# Actions, integration_id 15368), "nochecks", or "unpinned:<names>". Ready is
# exactly "1 1 pinned": one PR at a time (the pilot's mq_mode), and no check
# matched by NAME alone, which any token able to post a commit status under that
# name could satisfy (the pilot's codex pass). Required checks are read from
# every ruleset on the branch (rules/branches returns them merged).
# "noverdict" (#800 codex cxr-80f0242055606f4afb4a): every check is pinned but
# none is `Review verdict` (templates/merge-queue/review-verdict.workflow.yml). That
# check is what stops an enqueue from GitHub's web page, which never runs this
# gate; without it the queue is not ready (conductor-mesh §10 step 3b).
PRSLOT_MQ_JQ='([.[] | select(.type == "merge_queue") | .parameters]) as $q | ([.[] | select(.type == "required_status_checks") | (.parameters.required_status_checks // [])[]]) as $c | if ($q | length) == 0 then "none" else ($q[0] | "\(.max_entries_to_build) \(.max_entries_to_merge)") + " " + (if ($c | length) == 0 then "nochecks" elif ([$c[] | select(.integration_id != 15368)] | length) > 0 then "unpinned:" + ([$c[] | select(.integration_id != 15368) | .context] | join(",")) elif ([$c[] | select(.context == "Review verdict")] | length) == 0 then "noverdict" else "pinned" end) end'

# prslot_conf <dir> — sets PRSLOT_MODE (shared|solo|off|queue|missing|bad),
# PRSLOT_MERGE_MODE (off|queue|slot|bad: the normalised mode), PRSLOT_ISSUE,
# PRSLOT_CONF_FILE, PRSLOT_CONF_REF and PRSLOT_CONF_ERR from origin's default
# branch. PRSLOT_MODE=shared is the slot, under its old name, so every caller
# that tests `= shared` keeps meaning the slot.
prslot_conf() {
  local d=$1 ref='' txt k
  PRSLOT_MODE=missing; PRSLOT_MERGE_MODE=off; PRSLOT_ISSUE=''; PRSLOT_CONF_REF=''; PRSLOT_CONF_ERR=''
  PRSLOT_CONF_FILE=.claude/merge-mode.conf
  ref=$(git -C "$d" symbolic-ref -q refs/remotes/origin/HEAD 2>/dev/null) || ref=''
  if [ -z "$ref" ]; then
    for k in main master; do
      git -C "$d" rev-parse -q --verify "refs/remotes/origin/$k^{commit}" >/dev/null 2>&1 && { ref="refs/remotes/origin/$k"; break; }
    done
  fi
  # 1.5 (#898): NO origin/HEAD AND NEITHER main NOR master IS NOT "no conf". A
  # project whose default branch has another name (develop, trunk) read as
  # mode=missing here, i.e. no slot and no queue, whatever its conf says. When the
  # checkout has origin branches but none of those three names, the REMOTE is
  # asked which branch its HEAD is (one ls-remote, ten-second deadline, no
  # credential prompt). Its answer is used only when that branch is fetched here;
  # no answer, or a branch that is not here, is mode=bad, which every caller
  # refuses on. A checkout with no origin branch at all is still "missing": there
  # is nothing to read a conf from and no PR to open. Residual, stated: with no
  # origin/HEAD and a stale origin/main beside the real default branch, main is
  # still read; `git remote set-head origin -a` settles it for good.
  if [ -z "$ref" ] && [ -n "$(git -C "$d" for-each-ref --count=1 --format='%(refname)' refs/remotes/origin/ 2>/dev/null)" ]; then
    k=$(GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=Never prslot_deadline 10 git -C "$d" ls-remote --symref origin HEAD 2>/dev/null \
        | tr -d '\r' | awk '$1 == "ref:" && $3 == "HEAD" && $2 ~ /^refs\/heads\// { sub(/^refs\/heads\//, "", $2); print $2; exit }')
    case $k in
      ''|-*|*[!A-Za-z0-9._/-]*)
        PRSLOT_MODE=bad; PRSLOT_MERGE_MODE=bad
        PRSLOT_CONF_ERR="origin/HEAD is not set, origin has neither main nor master, and the remote did not say which branch is its default: run 'git remote set-head origin -a' (the merge mode cannot be read until the default branch is known)"
        return 0 ;;
    esac
    git -C "$d" rev-parse -q --verify "refs/remotes/origin/$k^{commit}" >/dev/null 2>&1 || {
      PRSLOT_MODE=bad; PRSLOT_MERGE_MODE=bad
      PRSLOT_CONF_ERR="origin's default branch is '$k' and it is not fetched here: git fetch origin $k, then git remote set-head origin -a"
      return 0; }
    ref="refs/remotes/origin/$k"
  fi
  [ -n "$ref" ] || { PRSLOT_CONF_ERR="origin's default branch does not resolve here (git fetch origin)"; return 0; }
  PRSLOT_CONF_REF=${ref#refs/remotes/}
  # Read through the bare COMMIT sha, never "<ref>:<path>": Git Bash rewrites an
  # argument shaped like a/b:c/d as a Windows path list (a\b;c\d), the read fails,
  # and a shared project would read as solo (found by lettuce-sim pr-slot).
  local sha
  sha=$(git -C "$d" rev-parse -q --verify "$ref^{commit}" 2>/dev/null) || { PRSLOT_MODE=bad; PRSLOT_MERGE_MODE=bad; PRSLOT_CONF_ERR="$PRSLOT_CONF_REF does not resolve to a commit"; return 0; }
  # 1.3 (#800): .claude/merge-mode.conf wins; the old name is still read, so no
  # project breaks on the vend. Both come from the default branch only.
  # 1.4 (#908): and each `<sha>:<path>` read is also excluded from MSYS argument
  # conversion, so the read does not rest on which shapes MSYS happens to rewrite.
  if MSYS2_ARG_CONV_EXCL="$sha:" git -C "$d" cat-file -e "$sha:.claude/merge-mode.conf" 2>/dev/null; then PRSLOT_CONF_FILE=.claude/merge-mode.conf
  elif MSYS2_ARG_CONV_EXCL="$sha:" git -C "$d" cat-file -e "$sha:.claude/pr-slot.conf" 2>/dev/null; then PRSLOT_CONF_FILE=.claude/pr-slot.conf
  else return 0; fi
  txt=$(MSYS2_ARG_CONV_EXCL="$sha:" git -C "$d" show "$sha:$PRSLOT_CONF_FILE" 2>/dev/null) || { PRSLOT_MODE=bad; PRSLOT_MERGE_MODE=bad; PRSLOT_CONF_ERR="$PRSLOT_CONF_FILE exists on $PRSLOT_CONF_REF but could not be read"; return 0; }
  prslot__parse "$d" "$txt"
  case $PRSLOT_MODE in bad) PRSLOT_MERGE_MODE=bad ;; esac
}
# prslot__parse <dir> <conf text> — the body of prslot_conf, split out (1.3) so a
# failed parse sets PRSLOT_MODE=bad and returns, and prslot_conf can derive the
# merge mode after it.
prslot__parse() {
  local d=$1 txt=$2 k v line
  local mode='' issue='' ver='' repo='' kv mine
  while IFS= read -r line; do
    line=${line%$'\r'}; line=${line%%#*}
    for kv in $line; do
      k=${kv%%=*}; v=${kv#*=}
      [ "$k" != "$kv" ] || { PRSLOT_MODE=bad; PRSLOT_CONF_ERR="'$kv' is not key=value"; return 0; }
      case $k in
        mode) mode=$v ;; issue) issue=$v ;; version) ver=$v ;; repo) repo=$v ;;
        *) PRSLOT_MODE=bad; PRSLOT_CONF_ERR="unknown key '$k'"; return 0 ;;
      esac
    done
  done <<EOF
$txt
EOF
  # repo= binds the conf to its project: a conf copied into a fork would
  # otherwise read issue #N of the FORK's repository, some unrelated issue.
  mine=$(prslot_slug "$(git -C "$d" config --get remote.origin.url 2>/dev/null)")
  mine=${mine#* }; mine=${mine/ //}
  # THE MERGE MODE (1.3, #800, Charles 2026-12-10). Three values, plus the legacy
  # spellings of the old file:
  #   off    no serialization at all; merge when the review passes. The default
  #          for every project (a missing file, legacy `mode=solo`).
  #   queue  GitHub's native merge queue (LiquidTeams, Enterprise). repo= and
  #          version=2; issue= optional, naming the live-claim ledger only.
  #   slot   the PR slot, DEPRECATED: kept working until the vend has moved every
  #          project off it (legacy `mode=shared`). repo=, issue=, version 1 or 2.
  case $mode in
    off|solo)
      case $issue in '') ;; 0*|*[!0-9]*) PRSLOT_MODE=bad; PRSLOT_CONF_ERR="issue= must be a number (got '${issue}')"; return 0 ;; esac
      PRSLOT_MODE=$mode; PRSLOT_MERGE_MODE=off; PRSLOT_ISSUE=$issue ;;
    queue)
      [ "$ver" = 2 ] || { PRSLOT_MODE=bad; PRSLOT_CONF_ERR="mode=queue needs version=2 (got '${ver}')"; return 0; }
      [ -n "$repo" ] || { PRSLOT_MODE=bad; PRSLOT_CONF_ERR="mode=queue needs repo=<owner>/<repo> (this checkout's origin is ${mine:-unknown})"; return 0; }
      [ "$(printf '%s' "$repo" | tr 'A-Z' 'a-z')" = "$(printf '%s' "$mine" | tr 'A-Z' 'a-z')" ] \
        || { PRSLOT_MODE=bad; PRSLOT_CONF_ERR="the conf names repo=$repo but this checkout's origin is ${mine:-unknown} (a conf copied from another project?)"; return 0; }
      case $issue in '') ;; 0*|*[!0-9]*) PRSLOT_MODE=bad; PRSLOT_CONF_ERR="issue= must be a number (got '${issue}')"; return 0 ;; esac
      PRSLOT_MODE=queue; PRSLOT_MERGE_MODE=queue; PRSLOT_ISSUE=$issue ;;
    shared|slot)
      case $issue in ''|0*|*[!0-9]*) PRSLOT_MODE=bad; PRSLOT_CONF_ERR="mode=$mode needs issue=<number> (got '${issue}')"; return 0 ;; esac
      case $ver in 1|2) ;; *) PRSLOT_MODE=bad; PRSLOT_CONF_ERR="mode=$mode needs version=1 or 2 (got '${ver}'); this lib speaks ledger protocol 1"; return 0 ;; esac
      [ -n "$repo" ] || { PRSLOT_MODE=bad; PRSLOT_CONF_ERR="mode=$mode needs repo=<owner>/<repo> (this checkout's origin is ${mine:-unknown})"; return 0; }
      [ "$(printf '%s' "$repo" | tr 'A-Z' 'a-z')" = "$(printf '%s' "$mine" | tr 'A-Z' 'a-z')" ] \
        || { PRSLOT_MODE=bad; PRSLOT_CONF_ERR="the conf names repo=$repo but this checkout's origin is ${mine:-unknown} (a conf copied from another project?)"; return 0; }
      PRSLOT_MODE=shared; PRSLOT_MERGE_MODE=slot; PRSLOT_ISSUE=$issue ;;
    *) PRSLOT_MODE=bad; PRSLOT_CONF_ERR="mode must be off, queue or slot (legacy: solo, shared); got '${mode}'" ;;
  esac
}

# prslot_npath <path> — a path native tools (Windows jq.exe, gh.exe) can open even
# when MSYS argument conversion is off (MSYS2_ARG_CONV_EXCL); unchanged elsewhere.
prslot_npath() { cygpath -m "$1" 2>/dev/null || printf '%s' "$1"; }

# prslot_slug <origin url> -> host owner repo (space-separated), or nothing.
prslot_slug() {
  printf '%s' "$1" | tr -d '\r' | awk '{
    s = $0; sub(/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//, "", s); sub(/^[^@\/]*@/, "", s); sub(/\.git\/?$/, "", s); sub(/\/+$/, "", s)
    if (s ~ /^[^\/]*:/) { h = s; sub(/:.*/, "", h); r = s; sub(/^[^:]*:/, "", r); s = h "/" r }
    n = split(s, P, "/"); if (n != 3 || P[1] == "" || P[2] == "" || P[3] == "") exit
    print tolower(P[1]) " " P[2] " " P[3] }'
}

# prslot_gh <seconds> <args…> — gh with a hard deadline; GH_REPO / GH_HOST never
# steer it (the caller passes --hostname and a full repos/<o>/<r> path).
prslot_gh() { local s=$1; shift; prslot_deadline "$s" env -u GH_REPO -u GH_HOST gh "$@"; }

# prslot_deadline <seconds> <cmd…> — run <cmd> with a hard deadline; 124 when it
# expires. GNU timeout where it exists, otherwise prslot_watchdog: stock macOS has
# no timeout, and a deadline that silently disappears is the fail-open OBS-339
# describes (codex full round cxr-263a05af, advisory).
prslot_deadline() {
  [ "$1" -ge 1 ] 2>/dev/null || return 124
  if command -v timeout >/dev/null 2>&1; then timeout "$@"; else prslot_watchdog "$@"; fi
}
# prslot_watchdog <seconds> <cmd…> — the portable deadline: run <cmd> in the
# background and TERM it at the deadline, then KILL it two seconds later. The watchdog's own output goes nowhere,
# so a sleeping watchdog never holds the caller's command substitution open.
prslot_watchdog() {
  local s=$1 p w rc; shift
  "$@" & p=$!
  ( sleep "$s"; kill -TERM "$p" 2>/dev/null; sleep 2; kill -KILL "$p" 2>/dev/null ) >/dev/null 2>&1 & w=$!
  wait "$p"; rc=$?
  kill "$w" 2>/dev/null; wait "$w" 2>/dev/null
  case $rc in 143|137) return 124 ;; esac
  return "$rc"
}

# prslot_fetch <host> <owner> <repo> <issue> <seconds> — every comment, in order,
# one compact JSON object per line {id,login,assoc,created,updated,line}.
# Non-zero on any gh error, timeout or malformed page.
prslot_fetch() {
  local out rc
  out=$(prslot_gh "$5" api --hostname "$1" --paginate "repos/$2/$3/issues/$4/comments?per_page=100" \
        --jq '.[] | {id, login: .user.login, assoc: .author_association, created: .created_at, updated: .updated_at, line: ((.body // "") | split("\n")[0])}' 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ] || return "$rc"
  # every line must pass the shape check, not just one
  [ -z "$out" ] || [ "$(printf '%s\n' "$out" | jq -c 'select((.id|type)=="number" and (.login|type)=="string" and (.created|type)=="string" and (.updated|type)=="string" and (.line|type)=="string")' 2>/dev/null | wc -l)" -eq "$(printf '%s\n' "$out" | wc -l)" ] || return 65
  printf '%s\n' "$out"
}

PRSLOT_JQ='
def trimws: sub("^[ \t]+"; "") | sub("[ \t]+$"; "");
def toks: [splits("[ \t]+")] | map(select(length > 0));
def kv: reduce (.[] | select(test("^[a-z-]+=")) | capture("^(?<k>[a-z-]+)=(?<v>.*)$")) as $x ({}; .[$x.k] = ($x.v | ascii_downcase));
# (<human>) is the LAST parenthesised group (a conductor title has its own, as in
# "Lettuce Codex 5.0 (CONDUCTOR)"); the title is everything between " by " and it.
def human: ([scan("\\(([^()]+)\\)")] | last | .[0]?) // null;
def by: (capture(" by (?<b>.+) \\([^()]+\\)[ \t]*$") | .b) // null;
def kindof: if test("^#[0-9]+$") then "legacy"
  elif test("^live:[A-Za-z0-9._/-]+$") then "live"
  elif test("^[A-Za-z0-9._/][A-Za-z0-9._/-]*$") then "branch"
  else null end;
def fixflag: .[2:] | (index(["by"]) // length) as $e | .[0:$e] | index(["fix"]) != null;
def fullsha: type == "string" and test("^[0-9a-f]{40}$");
def ign($c; $l; $why): .ignored += [{id: $c.id, login: $c.login, created: $c.created, line: $l, reason: $why}];
def idx($b): ([.line | to_entries[] | select(.value.branch == $b) | .key] | first) // null;
def eligible_at($k): (.free_since // 0) + ($k * $turn);

reduce inputs as $c (
  {protocol: 0, holder: null, frozen: false, free_since: null, line: [], ignored: [], override_next: null, last_release: null};
  ($c.line | gsub("\r"; "") | trimws) as $l
  | ($l | toks) as $t
  | ($t[0] // "") as $kw
  | if ($kw | IN("PROTOCOL","QUEUE","CLAIM","RELEASE","LEAVE","OVERRIDE") | not) then .
    elif $kw != "PROTOCOL" and .protocol < 1 then .
    elif (($c.assoc // "") | IN("OWNER","MEMBER","COLLABORATOR") | not) then ign($c; $l; "author is not a collaborator")
    elif $c.updated != $c.created then ign($c; $l; "edited; post a new line instead")
    elif $kw == "PROTOCOL" then
      if ($t[1] // "") == "1" then
        {protocol: 1, holder: null, frozen: false, free_since: ($c.created | fromdateiso8601), line: [], ignored: [], override_next: null, last_release: null}
      else ign($c; $l; "unknown protocol version") end
    else
      ($c.created | fromdateiso8601) as $ts
      | ($t[1] // "") as $key
      | ($key | kindof) as $kind
      | ($t[2:] | kv) as $f
      | ($l | human) as $hu
      | ($l | by) as $by
      | if $kw == "QUEUE" then
          if $kind != "branch" then ign($c; $l; "QUEUE needs a branch name")
          elif ($f.head | fullsha | not) then ign($c; $l; "QUEUE needs head=<40-hex sha>")
          elif (($f.verdict // "") == "") then ign($c; $l; "QUEUE needs verdict=<run id|none-owed>")
          elif (.holder != null and .holder.kind == "branch" and .holder.key == $key) then ign($c; $l; "this branch holds the slot")
          else idx($key) as $i
            | if $i != null and .line[$i].login != $c.login then ign($c; $l; "queued by another login; only an OVERRIDE changes it")
              elif $i != null and .line[$i].head == $f.head then .
              else (if $i != null then .line |= del(.[$i]) else . end)
                | .line += [{branch: $key, head: $f.head, verdict: $f.verdict, login: $c.login, human: $hu, by: $by, queued_at: $ts}]
              end
          end
        elif $kw == "CLAIM" then
          if $kind == "legacy" then ign($c; $l; "legacy CLAIM #N after PROTOCOL 1; use scripts/pr-slot.sh")
          elif $kind == null then ign($c; $l; "CLAIM needs a branch name or live:<label>")
          elif .holder != null then ign($c; $l; "slot held by \(.holder.key)")
          elif .frozen and ($t | fixflag | not) then ign($c; $l; "slot frozen after uat=red; only a CLAIM … fix counts")
          elif $kind == "live" then
            .holder = {kind: "live", key: $key, head: null, login: $c.login, human: $hu, by: $by, since: $ts, fix: ($t | fixflag)}
          elif ($f.head | fullsha | not) then ign($c; $l; "CLAIM needs head=<40-hex sha>")
          else idx($key) as $i
            | if $i != null and .line[$i].login != $c.login then ign($c; $l; "queued by another login; only an OVERRIDE changes it")
              elif $i != null and .line[$i].head != $f.head and ($f.queued // "") != .line[$i].head then
                ign($c; $l; "the CLAIM head is not the queued head; a claim for a different head names the queued one (queued=<sha>), which pr-slot.sh writes only for the same change")
              elif (.override_next == $key) or (.line | length) == 0 or $i == 0
                   or ($i != null and $ts >= eligible_at($i)) then
                # the queued head is read BEFORE the entry leaves the line
                (if $i != null then .line[$i].head else null end) as $qh
                | (if $i != null then .line |= del(.[$i]) else . end)
                | (if .override_next == $key then .override_next = null else . end)
                | .holder = {kind: "branch", key: $key, head: $f.head, queued: $qh, login: $c.login, human: $hu, by: $by, since: $ts, fix: ($t | fixflag)}
              elif $i == null then ign($c; $l; "not in line; QUEUE first")
              else ign($c; $l; "not this branch'"'"'s turn: position \($i + 1), eligible from \(eligible_at($i) | todate)")
              end
          end
        elif $kw == "RELEASE" then
          if .holder == null then ign($c; $l; "the slot is not held")
          elif .holder.key != $key then ign($c; $l; "the slot is held by \(.holder.key), not \($key)")
          elif .holder.login != $c.login then ign($c; $l; "only the holder'"'"'s login releases; another login uses OVERRIDE free")
          elif (($f.uat // "") | IN("", "green", "red", "none") | not) then ign($c; $l; "uat= must be green, red or none")
          elif ($f.uat // "") == "" and ($f.ci // "") != "red" then ign($c; $l; "RELEASE needs uat=green|red|none or ci=red")
          else .last_release = {key: $key, at: $ts, uat: ($f.uat // null), ci: ($f.ci // null), login: $c.login}
            | (if $f.uat == "red" then .frozen = true elif $f.uat == "green" then .frozen = false else . end)
            | .holder = null | .free_since = $ts
          end
        elif $kw == "LEAVE" then
          idx($key) as $i
          | if $i == null then ign($c; $l; "not in line")
            elif .line[$i].login != $c.login then ign($c; $l; "queued by another login; only an OVERRIDE changes it")
            else .line |= del(.[$i]) end
        else # OVERRIDE
          if ($t | length) < 3 then ign($c; $l; "OVERRIDE needs a reason")
          elif ($key | test("^next=")) then
            ($key | sub("^next="; "")) as $b
            | if ($b | kindof) == "branch" then .override_next = $b else ign($c; $l; "OVERRIDE next= needs a branch") end
          elif ($key | test("^drop=")) then
            ($key | sub("^drop="; "")) as $b | idx($b) as $i
            | if $i == null then ign($c; $l; "OVERRIDE drop: not in line") else .line |= del(.[$i]) end
          elif $key == "free" then
            if .holder == null then ign($c; $l; "OVERRIDE free: the slot is not held")
            else .last_release = {key: .holder.key, at: $ts, uat: null, ci: null, login: $c.login, override: true}
              | .holder = null | .free_since = $ts end
          elif $key == "unfreeze" then .frozen = false
          else ign($c; $l; "OVERRIDE must be next=<branch>, drop=<branch>, free or unfreeze") end
        end
    end
)
| . as $s
| .line |= [to_entries[] | .value + {position: (.key + 1), eligible_at: (if $s.holder == null then (($s.free_since // 0) + (.key * $turn)) else null end)}]
'

# prslot_replay — NDJSON comments on stdin -> the state as one JSON object.
prslot_replay() {
  jq -n -c --argjson turn "$PRSLOT_TURN_SECONDS" "$PRSLOT_JQ"
}

# ── THE SAME CHANGE (1.1, #766) ─────────────────────────────────────────────
# prslot_same_change <dir> <base-ref> <a> <b> — 0 when <b>'s OWN change against
# <base-ref> is <a>'s own change: what a review of <a> examined, and what a spot
# in the line was given for. The slot's carry (pr-slot.sh same_change, the
# gate's HEAD_MOVED checks) and the gate's verdict coverage (covers) all ask
# this one question, so it lives here once.
#
# WHY NOT BYTES. 1.0 compared the two -U3 own diffs byte for byte. A required
# base merge (branches must be up to date) into a file the branch also changed
# moves that file's hunk positions and, for an append at the same spot, its
# context lines, so the same change read as a different one: HEAD_MOVED after
# every claim whose turn came after main moved (liquid-referrals RPT-6, their
# #179: four record files, pure-insertion conflicts, resolved by hand). patch-id
# does not carry that case either (its context lines differ), nor does a union
# merge (the resolver added a blank line); all three were measured on it.
#
# THE RULE. Let m = merge-base(base, a) and mh = merge-base(base, b). For every
# file in either own diff (-U0, pinned format):
#   1. the file's diff header (modes, new/deleted, minus the blob ids) and its
#      hunks — count, order, line counts and every +/-/\ line — are identical;
#   2. each hunk sits where git's line mapping through the BASE's own change
#      (m -> mh, -U0) puts it. A hunk boundary outside every base hunk maps to
#      one exact line. A boundary inside or touching a base hunk (where a merge
#      conflicts) may sit at that base hunk's start or its end in mh: the
#      resolution chose which side's block goes first, and nothing else.
# So a lane that edits a line, adds or removes one, or MOVES a reviewed line
# after its claim is a different change. No file is exempt by name: an
# exclusion list would be a bypass surface, and the record files carry because
# their merge is a pure insertion, not because of what they are called.
# Residual, stated: inside a region the base itself changed, the own block may
# go before or after the base's block. That ordering is the merge's, not the
# review's: the reviewed change never saw the base's lines either way, and the
# merge gate's strict carry still refuses a hand-resolved conflict at merge time.
# Hunk SHAPE can differ for the same change when the base edits text next to it
# (the diff slides a hunk differently); that refuses, i.e. it fails closed.
# Empty never carries; every git call must succeed; any doubt is "different".
prslot__own() { # prslot__own <dir> <from> <to> [path] — the pinned -U0 diff
  ( unset GIT_DIFF_OPTS GIT_EXTERNAL_DIFF; export GIT_LITERAL_PATHSPECS=1
    git -C "$1" -c core.quotePath=true diff -U0 --inter-hunk-context=0 --text --no-renames --no-color \
      --no-textconv --no-ext-diff --ignore-submodules=none --submodule=short --no-relative \
      --src-prefix=a/ --dst-prefix=b/ --diff-algorithm=myers --no-indent-heuristic "$2" "$3" -- ${4+"$4"} )
}
PRSLOT_SAME_AWK='
function num(t, w,   a, n) { n = split(substr(t, 2), a, ","); if (w == 1) return a[1] + 0; return (n < 2) ? 1 : a[2] + 0 }
# inmap <file> <boundary in m> <boundary in mh> — git line mapping through the base hunks.
function inmap(k, p, q,   j, d) {
  d = 0
  for (j = 1; j <= nb[k]; j++) {
    if (p < bS[k, j]) return q == p + d
    if (p <= bE[k, j]) return q == bS2[k, j] || q == bE2[k, j]
    d = bE2[k, j] - bE[k, j]
  }
  return q == p + d
}
{ fi = (FILENAME == ARGV[1]) ? 1 : (FILENAME == ARGV[2]) ? 2 : 3 }
FNR == 1 { key = ""; inh = 0 }
/^diff --git / { key = $0; inh = 0
  if (fi < 3) { seen[fi, key] = 1; all[key] = 1; if (!((fi, key) in nh)) nh[fi, key] = 0 }
  next }
key == "" { if (fi < 3) bad = 1; next }
/^@@ / {
  split($0, f, " "); os = num(f[2], 1); oc = num(f[2], 2); ns = num(f[3], 1); nc = num(f[3], 2)
  if (fi < 3) { n = ++nh[fi, key]; cnt[fi, key, n] = oc "," nc; pos[fi, key, n] = (oc == 0) ? os : os - 1; body[fi, key, n] = "" }
  else if (key in all) { j = ++nb[key]; bS[key, j] = (oc == 0) ? os : os - 1; bE[key, j] = bS[key, j] + oc
                         bS2[key, j] = (nc == 0) ? ns : ns - 1; bE2[key, j] = bS2[key, j] + nc }
  inh = 1; next }
fi == 3 { next }
inh { body[fi, key, nh[fi, key]] = body[fi, key, nh[fi, key]] $0 "\n"; next }
/^index / { split($0, f, " "); $0 = "index" ((f[3] != "") ? " " f[3] : "") }
{ hdr[fi, key] = hdr[fi, key] $0 "\n" }
# Prints each file that does not compare, then END (BAD when the input did not
# parse or held no file): output cut short is never read as a clean answer.
END {
  nk = 0
  for (k in all) {
    nk++
    if (!((1, k) in seen) || !((2, k) in seen)) { print k; continue }
    if (hdr[1, k] != hdr[2, k] || nh[1, k] != nh[2, k]) { print k; continue }
    for (i = 1; i <= nh[1, k]; i++) {
      if (cnt[1, k, i] != cnt[2, k, i] || body[1, k, i] != body[2, k, i]) { print k; break }
      split(cnt[1, k, i], c, ","); s1 = pos[1, k, i]; s2 = pos[2, k, i]
      if (!inmap(k, s1, s2) || !inmap(k, s1 + c[1], s2 + c[1])) { print k; break }
    }
  }
  print (bad || nk == 0) ? "BAD" : "END"
}'
# prslot__merged <dir> <m> <a> <mh> <b> <diff --git line> — the per-file FALLBACK
# for a file whose hunks do not compare: 0 when <b>'s blob is exactly what git's
# own clean 3-way merge of the reviewed file (<a>) and the base's (<mh>), from
# <m>, produces: the merge gate's "a merge git would make unaided", per file. It
# carries a hunk the base made the diff SHAPE differently (an edit beside a
# deleted block) and a file the base already changed the same way (it leaves
# the own diff). A conflict, a hand edit, a mode or type change the merge would
# not make, an added or deleted file, a quoted path: no carry.
prslot__merged() {
  local d=$1 m=$2 a=$3 mh=$4 b=$5 k=$6 p n e r c='' t x ok=1
  case $k in 'diff --git a/'*' b/'*) ;; *) return 1 ;; esac
  case $k in *'"'*) return 1 ;; esac
  n=$(( (${#k} - 16) / 2 )); p=${k:13:n}
  [ "$k" = "diff --git a/$p b/$p" ] || return 1
  for r in "$m" "$a" "$mh" "$b"; do
    e=$(git -C "$d" ls-tree --full-tree "$r" -- "$p" 2>/dev/null) || return 1
    case $e in '100644 blob '*|'100755 blob '*) ;; *) return 1 ;; esac
    c="$c ${e%% *}"
  done
  # shellcheck disable=SC2086
  set -- $c
  # The mode the merge would take: the side that changed it, or both alike.
  if [ "$1" = "$2" ]; then [ "$4" = "$3" ] || return 1
  elif [ "$1" = "$3" ]; then [ "$4" = "$2" ] || return 1
  else [ "$2" = "$3" ] && [ "$4" = "$2" ] || return 1; fi
  t=$(mktemp -d 2>/dev/null) && [ -n "$t" ] && [ -d "$t" ] || return 1
  t=$(prslot_npath "$t")   # git.exe reads these paths; MSYS may not convert them
  # Each `<rev>:<path>` read is excluded from MSYS argument conversion (1.4, #908).
  if MSYS2_ARG_CONV_EXCL="$m:" git -C "$d" cat-file blob "$m:$p" > "$t/base" 2>/dev/null && MSYS2_ARG_CONV_EXCL="$a:" git -C "$d" cat-file blob "$a:$p" > "$t/ours" 2>/dev/null \
     && MSYS2_ARG_CONV_EXCL="$mh:" git -C "$d" cat-file blob "$mh:$p" > "$t/theirs" 2>/dev/null \
     && e=$(MSYS2_ARG_CONV_EXCL="$b:" git -C "$d" rev-parse -q --verify "$b:$p" 2>/dev/null) && [ -n "$e" ]; then
    # git's own merge may diff with histogram; either clean result is git's. The
    # plain form first: --diff-algorithm needs git 2.44+, and an older git that
    # rejects it simply gets no second try (no carry, never a guess).
    for x in plain --diff-algorithm=histogram; do
      # merge-file exits with its conflict count: only a clean merge counts.
      if [ "$x" = plain ]; then git -C "$d" merge-file -p "$t/theirs" "$t/base" "$t/ours" > "$t/out" 2>/dev/null || continue
      else git -C "$d" merge-file -p "$x" "$t/theirs" "$t/base" "$t/ours" > "$t/out" 2>/dev/null || continue; fi
      r=$(git -C "$d" hash-object --no-filters -- "$t/out" 2>/dev/null) || continue
      [ -n "$r" ] && [ "$r" = "$e" ] && { ok=0; break; }
    done
  fi
  rm -rf "$t"
  return $ok
}
# THE COST (1.2, #776). The gate asks this once per saved verdict, per head, and
# a checkout holds dozens of saved verdicts (43 in canon's; a field checkout's 31
# took 5m49s). So each sha's merge-base and changed-path list are read ONCE per
# run (prslot__sha), each pair's answer is kept (prslot__pair), and a pair is
# refused before any full diff when <b> changes a path <a> does not. That early
# refusal is the rule itself, not a shortcut around it: a path only in <b>'s own
# diff fails the hunk compare, and its fallback merge has an unchanged <a> side,
# so the merge yields the base's blob, which <b> differs from (it is in <b>'s own
# diff). A path list that cannot be read decides nothing: the full compare runs.
# The caches are plain arrays (bash 3.2) keyed by dir, base and sha; they live
# for one process, which is one hook run or one CLI command.
PRSLOT__SK=(); PRSLOT__SM=(); PRSLOT__SF=(); PRSLOT__PK=(); PRSLOT__PR=()
# prslot__sha <dir> <base> <sha> — sets PRSLOT__I to <sha>'s cache slot: its
# merge-base with <base> (empty when there is none or it is not a commit) and
# "<git exit>:<changed paths>" of its own change.
prslot__sha() {
  local k="$1|$2|$3" i m='' f rc
  for ((i = 0; i < ${#PRSLOT__SK[@]}; i++)); do
    [ "${PRSLOT__SK[$i]}" = "$k" ] && { PRSLOT__I=$i; return 0; }
  done
  if git -C "$1" cat-file -e "$3^{commit}" 2>/dev/null; then
    m=$(git -C "$1" merge-base "$2" "$3" 2>/dev/null) || m=''
  fi
  f=1:
  if [ -n "$m" ]; then
    f=$( ( unset GIT_DIFF_OPTS GIT_EXTERNAL_DIFF
           git -C "$1" -c core.quotePath=true diff --name-only --no-renames --no-ext-diff --no-textconv \
             --ignore-submodules=none --no-relative "$m" "$3" -- ) 2>/dev/null ); rc=$?
    f="$rc:$f"
  fi
  PRSLOT__I=${#PRSLOT__SK[@]}
  PRSLOT__SK+=("$k"); PRSLOT__SM+=("$m"); PRSLOT__SF+=("$f")
}
prslot_same_change() {
  local d=$1 base=$2 a=$3 b=$4 m mh t rc out k i ia ib fa fb pk
  [ -n "$a" ] && [ -n "$b" ] || return 1
  [ "$a" = "$b" ] && return 0
  pk="$d|$base|$a|$b"
  for ((i = 0; i < ${#PRSLOT__PK[@]}; i++)); do
    [ "${PRSLOT__PK[$i]}" = "$pk" ] && return "${PRSLOT__PR[$i]}"
  done
  prslot__sha "$d" "$base" "$a"; ia=$PRSLOT__I
  prslot__sha "$d" "$base" "$b"; ib=$PRSLOT__I
  m=${PRSLOT__SM[$ia]}; mh=${PRSLOT__SM[$ib]}
  [ -n "$m" ] && [ -n "$mh" ] || { prslot__keep "$pk" 1; return 1; }
  fa=${PRSLOT__SF[$ia]}; fb=${PRSLOT__SF[$ib]}
  case $fa in 0:*)
    case $fb in 0:*)
      while IFS= read -r k; do
        [ -n "$k" ] || continue
        case $'\n'"${fa#0:}"$'\n' in *$'\n'"$k"$'\n'*) ;; *) prslot__keep "$pk" 1; return 1 ;; esac
      done <<< "${fb#0:}" ;;
    esac ;;
  esac
  t=$(mktemp -d 2>/dev/null) && [ -n "$t" ] && [ -d "$t" ] || return 1
  t=$(prslot_npath "$t")   # git.exe reads these paths; MSYS may not convert them
  rc=1
  if prslot__own "$d" "$m" "$a" > "$t/o" 2>/dev/null && [ -s "$t/o" ] \
     && prslot__own "$d" "$mh" "$b" > "$t/n" 2>/dev/null && [ -s "$t/n" ] \
     && { if [ "$m" = "$mh" ]; then : > "$t/b"; else prslot__own "$d" "$m" "$mh" > "$t/b" 2>/dev/null; fi; } \
     && prslot__nul_ok "$d" "$m" "$a" "$mh" "$b" "$t" "$fa" "$fb"; then
    # A file that does not compare may still carry by the per-file fallback.
    if out=$(awk "$PRSLOT_SAME_AWK" "$t/o" "$t/n" "$t/b") && [ "${out##*$'\n'}" = END ]; then
      rc=0
      while IFS= read -r k; do
        [ "$k" = END ] && break
        prslot__merged "$d" "$m" "$a" "$mh" "$b" "$k" || { rc=1; break; }
      done <<< "$out"
    fi
  fi
  rm -rf "$t"
  prslot__keep "$pk" "$rc"
  [ "$rc" -eq 0 ]
}
# prslot__nul_ok <dir> <m> <a> <mh> <b> <tmp> <a's paths> <b's paths> — 0 unless
# a NUL byte in an own diff could hide a difference from the hunk compare (1.2,
# codex cxr-4058d7d3, a verified High). The compare reads -U0 --text diffs as AWK
# strings, and an AWK may cut a line at a NUL, so `B\0safe` and `B\0evil` could
# read alike. A NUL is the only such byte, binary or not, so the rule is about
# NULs: when either own diff holds one, every path whose own diff holds one
# carries only as the SAME blob and mode in <a> and <b>; any doubt is "different".
prslot__has_nul() { [ "$(LC_ALL=C tr -d '\000' < "$1" | wc -c)" -ne "$(wc -c < "$1")" ]; }
prslot__nul_ok() {
  local d=$1 m=$2 a=$3 mh=$4 b=$5 t=$6 fa=$7 fb=$8 p ea eb
  prslot__has_nul "$t/o" || prslot__has_nul "$t/n" || return 0
  case $fa in 0:*) ;; *) return 1 ;; esac
  case $fb in 0:*) ;; *) return 1 ;; esac
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    case $p in '"'*) return 1 ;; esac   # a quoted path cannot be named back to git here
    prslot__own "$d" "$m" "$a" "$p" > "$t/p1" 2>/dev/null || return 1
    prslot__own "$d" "$mh" "$b" "$p" > "$t/p2" 2>/dev/null || return 1
    if prslot__has_nul "$t/p1" || prslot__has_nul "$t/p2"; then
      ea=$(GIT_LITERAL_PATHSPECS=1 git -C "$d" ls-tree --full-tree "$a" -- "$p" 2>/dev/null) || return 1
      eb=$(GIT_LITERAL_PATHSPECS=1 git -C "$d" ls-tree --full-tree "$b" -- "$p" 2>/dev/null) || return 1
      [ "$ea" = "$eb" ] || return 1
    fi
  done <<< "${fa#0:}"$'\n'"${fb#0:}"
  return 0
}
# prslot__keep <pair key> <0|1> — remember one pair's answer for this process.
prslot__keep() { PRSLOT__PK+=("$1"); PRSLOT__PR+=("$2"); }
