# lib-levels.sh — who is Admin, Senior, Dev or Beginner here (#748 PR 1). Sourced,
# never run. Version 1.1 (#931: the conf read keeps its <rev>:<path> argument
# from Git Bash's path conversion; nothing else changed). Used by scripts/levels.sh (the CLI) and session-context.sh
# (one report line). REPORT ONLY in 1.0: nothing reads a level to refuse anything
# yet. The merge and PR gates start enforcing it in #748 PR 2.
#
# FOUR LEVELS (Charles, 2026-12-10, #748 comment 7606124679; supersedes the
# three-level sign-off): Admin > Senior > Dev > Beginner. Admin can do everything;
# Senior merges itself but cannot approve a Beginner's PR or turn on a mode unless
# granted one; Beginner needs an Admin's approval on every PR.
#
# THE FILE is .claude/levels.conf, committed by an Admin (template:
# claude-md/levels.conf.template). `key=value` lines, `#` comments, CRLF tolerated:
#   version=1                        required, and exactly 1
#   admin=<login>[,<login>]          required, non-empty
#   senior= / dev= / beginner=       comma-separated GitHub logins (may be empty)
#   approvers=<login>[,<login>]      required: who may Approve a Beginner's PR;
#                                    each is listed under admin= (a Senior cannot)
#   mode.<name>=<login>[,<login>]    optional, one per mode: grants that mode
#                                    (e.g. mode.ludicrous) to non-Admin logins.
#                                    <name> is [a-z][a-z0-9-]*. Modes are Admin-only
#                                    unless granted. Empty = Admins only.
# Logins compare case-insensitively (GitHub's own rule). An unknown key, a key
# given twice, a value that is not a login list, a malformed mode.<name>, or one
# login under two levels (or twice under one list) makes the file MALFORMED.
#
# FAIL CLOSED. A missing file, a malformed file, a file that cannot be fetched,
# and a login gh cannot name all resolve to BEGINNER, with the reason. Not being
# listed is BEGINNER too (Charles's sign-off on #748, 2026-12-09): if someone is
# wrongly Beginner the cost is one Approve; wrongly Dev, an unknown person merges
# unreviewed.
#
# WHERE IT IS READ FROM. Never the working tree, so a branch cannot promote itself:
#   levels_read_remote — origin's DEFAULT branch through `gh api` (the contents
#     API at ref=<default branch>). Authoritative: the CLI uses it, and so will the
#     gates. A local origin/HEAD can be moved by anyone at the keyboard.
#   levels_read_local — the fetched origin/HEAD commit, offline, the way
#     lib-pr-slot.sh reads pr-slot.conf. ADVISORY only: session-context.sh uses it
#     because a session-start hook makes no network calls.
# WHICH REPO is still this checkout's remote.origin.url, and that is LOCAL config:
# in 1.0 the repo in `source=` is "which repo was asked", not proof. An origin set
# to a fork reads the fork's file. A gate (#748 PR 2) must name the repo from
# trusted input (the PR's base repository), not from remote.origin.url.
# IDENTITY is the GitHub login: `gh api user` (levels_login_remote), or offline
# the login gh has stored for the host (levels_login_local, advisory).
#
# THE STRICTER OF TWO. A merge is judged at the lower of the PR author's and the
# merging session's levels (#748 decision 3), so a Dev session cannot merge a
# Beginner's PR unapproved: levels_stricter.

LEVELS_LIB_VERSION=1.1
LEVELS_CONF_PATH=.claude/levels.conf

# lib-pr-slot.sh gives the origin-URL parser and the deadline-bounded gh. A missing
# sibling leaves those undefined; every reader below then fails closed.
if ! declare -F prslot_slug >/dev/null 2>&1; then
  _lv_here=${BASH_SOURCE[0]%/*}; [ "$_lv_here" = "${BASH_SOURCE[0]}" ] && _lv_here=.
  # shellcheck source=lib-pr-slot.sh
  [ -r "$_lv_here/lib-pr-slot.sh" ] && . "$_lv_here/lib-pr-slot.sh"
  unset _lv_here
fi

# levels__trim <text> — strip leading and trailing whitespace.
levels__trim() { local s=$1; s=${s#"${s%%[![:space:]]*}"}; s=${s%"${s##*[![:space:]]}"}; printf '%s' "$s"; }
levels__lower() { printf '%s' "$1" | tr 'A-Z' 'a-z'; }
# levels__is_login <s> — a GitHub login: 1-39 of [a-z0-9-], no leading/trailing '-'.
levels__is_login() {
  # The WHOLE string, in bash: grep matches line by line, so "alice<LF>x" would pass
  # on its first line. Spelled-out classes, never [a-z] (a locale range).
  local LC_ALL=C
  [ -n "$1" ] && [ ${#1} -le 39 ] || return 1
  case $1 in *[!abcdefghijklmnopqrstuvwxyz0123456789-]*|-*|*-) return 1 ;; esac
  return 0
}
# levels__is_mode <s> — a mode name: [a-z][a-z0-9-]{0,39}, the whole string.
levels__is_mode() {
  local LC_ALL=C
  [ -n "$1" ] && [ ${#1} -le 40 ] || return 1
  case $1 in [abcdefghijklmnopqrstuvwxyz]*) ;; *) return 1 ;; esac
  case $1 in *[!abcdefghijklmnopqrstuvwxyz0123456789-]*) return 1 ;; esac
  return 0
}
# levels__show <text> — file text made safe to quote in an error that reaches the
# session-start context: control characters dropped, cut at 60 characters.
levels__show() {
  local s
  s=$(printf '%s' "$1" | LC_ALL=C tr -d '\000-\037\177')
  [ ${#s} -le 60 ] || s="${s:0:60}…"
  printf '%s' "$s"
}

# levels__urlencode <text> — percent-encode for a URL query value (RFC 3986
# unreserved and '/' pass through; every other byte is %XX).
levels__urlencode() {
  local s=$1 out='' c i
  local LC_ALL=C
  for (( i = 0; i < ${#s}; i++ )); do
    c=${s:i:1}
    case $c in
      [A-Za-z0-9._~/-]) out+=$c ;;
      *) out+=$(printf '%%%02X' "'$c") ;;
    esac
  done
  printf '%s' "$out"
}

# levels__list <key> <value> — validate a comma-separated login list; sets
# LEVELS__OUT to it space-separated and lowercased. Runs in the caller's shell (no
# $(...)), so the LEVELS_ERR it sets on a bad list survives. Non-zero when bad.
levels__list() {
  local k=$1 v out='' item rest
  LEVELS__OUT=''
  v=$(levels__lower "$2")
  [ -n "$v" ] || return 0
  rest=$v,
  while [ -n "$rest" ]; do
    item=${rest%%,*}; rest=${rest#*,}
    # Spaces around a comma are fine; one INSIDE an entry is a missing comma, and
    # gluing "al ice" into "alice" would name a login nobody wrote.
    item=$(levels__trim "$item")
    [ -n "$item" ] || { LEVELS_ERR="$k= has an empty entry ('$(levels__show "$2")')"; return 1; }
    # A GitHub login: 1-39 of [a-z0-9-], not starting or ending with '-'.
    if ! levels__is_login "$item"; then
      LEVELS_ERR="$k= names '$(levels__show "$item")', which is not a GitHub login"; return 1
    fi
    out="$out $item"
  done
  LEVELS__OUT=${out# }
}

# levels__clear — empty every parsed list (each reader starts here: fail closed).
levels__clear() {
  LEVELS_ADMIN=''; LEVELS_APPROVERS=''; LEVELS_SENIOR=''; LEVELS_DEV=''; LEVELS_BEGINNER=''
  LEVELS_MODES=''
}

# levels_parse <text> — parse a levels.conf. Sets LEVELS_STATE=ok|bad, LEVELS_ERR,
# LEVELS_ADMIN, LEVELS_SENIOR, LEVELS_DEV, LEVELS_BEGINNER, LEVELS_APPROVERS (the
# lists space-separated, lowercased) and LEVELS_MODES (one "name login login…" line
# per mode.<name>= key). Any doubt is `bad` and every list is empty.
levels_parse() {
  local txt=$1 line k v n=0 seen=' ' ver='' adm='' apr='' sen='' dev='' beg='' modes='' had_ver=0 had_adm=0 had_apr=0 lst
  LEVELS_STATE=bad; LEVELS_ERR=''
  levels__clear
  # A UTF-8 byte-order mark (some Windows editors write one) is not part of key 1.
  txt=${txt#$'\xef\xbb\xbf'}
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    line=${line%$'\r'}; line=${line%%#*}
    line=$(levels__trim "$line")
    [ -n "$line" ] || continue
    case $line in *=*) ;; *) LEVELS_ERR="line $n: '$(levels__show "$line")' is not key=value"; return 1 ;; esac
    k=$(levels__trim "${line%%=*}"); v=$(levels__trim "${line#*=}")
    # Keys are case-sensitive: "Admin=" is a typo, and a typo fails closed.
    case $k in
      version|admin|approvers|senior|dev|beginner) ;;
      mode.*)
        # mode.<name>: a lowercase name, so a grant is never ambiguous.
        if ! levels__is_mode "${k#mode.}"; then
          LEVELS_ERR="line $n: '$(levels__show "$k")' is not a mode grant (mode.<name>, name [a-z][a-z0-9-]*)"; return 1
        fi ;;
      *) LEVELS_ERR="line $n: unknown key '$(levels__show "$k")'"; return 1 ;;
    esac
    case $seen in *" $k "*) LEVELS_ERR="line $n: key '$k' is given twice"; return 1 ;; esac
    seen="$seen$k "
    if [ "$k" = version ]; then ver=$v; had_ver=1; continue; fi
    levels__list "$k" "$v" || { LEVELS_ERR="line $n: $LEVELS_ERR"; return 1; }
    lst=$LEVELS__OUT
    case $k in
      admin) adm=$lst; had_adm=1 ;; approvers) apr=$lst; had_apr=1 ;;
      senior) sen=$lst ;; dev) dev=$lst ;; beginner) beg=$lst ;;
      mode.*)
        if [ -n "$lst" ] && [ -n "$(printf '%s\n' $lst | sort | uniq -d | head -1)" ]; then
          LEVELS_ERR="line $n: $k= names a login twice"; return 1
        fi
        modes="$modes${k#mode.}${lst:+ $lst}"$'\n' ;;
    esac
  done <<EOF
$txt
EOF
  [ "$had_ver" = 1 ] || { LEVELS_ERR="no version= line (this lib reads version=1)"; return 1; }
  [ "$ver" = 1 ] || { LEVELS_ERR="version=$ver, but this lib reads version=1 only"; return 1; }
  [ "$had_adm" = 1 ] && [ -n "$adm" ] || { LEVELS_ERR="admin= is missing or empty"; return 1; }
  [ "$had_apr" = 1 ] && [ -n "$apr" ] || { LEVELS_ERR="approvers= is missing or empty (nobody could approve a Beginner's PR)"; return 1; }
  # One login, one level, once.
  local all dup
  all=$(printf '%s\n' $adm $sen $dev $beg)
  dup=$(printf '%s\n' "$all" | sed '/^$/d' | sort | uniq -d | head -1)
  [ -z "$dup" ] || { LEVELS_ERR="'$dup' is listed more than once across admin=/senior=/dev=/beginner="; return 1; }
  dup=$(printf '%s\n' $apr | sort | uniq -d | head -1)
  [ -z "$dup" ] || { LEVELS_ERR="'$dup' is listed twice under approvers="; return 1; }
  local a
  for a in $apr; do
    case " $adm " in *" $a "*) ;; *) LEVELS_ERR="approver '$a' is not listed under admin= (only an Admin approves a Beginner's PR)"; return 1 ;; esac
  done
  LEVELS_ADMIN=$adm; LEVELS_APPROVERS=$apr; LEVELS_SENIOR=$sen; LEVELS_DEV=$dev; LEVELS_BEGINNER=$beg
  LEVELS_MODES=$modes
  LEVELS_STATE=ok
  return 0
}

# levels_mode_logins <name> — the logins mode.<name>= grants (space-separated),
# empty when the mode is not granted to anyone. Needs a clean parse.
levels_mode_logins() {
  local m=${1:-} line
  [ "${LEVELS_STATE:-}" = ok ] || return 0
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    [ "${line%% *}" = "$m" ] || continue
    case $line in *' '*) printf '%s' "${line#* }" ;; esac
    return 0
  done <<EOF
${LEVELS_MODES:-}
EOF
}

# levels_mode_allowed <login> <name> — sets LEVELS_MODE_OK (yes|no) and
# LEVELS_MODE_WHY. Admin: yes. A login named in mode.<name>=: yes. Else no; any
# doubt (unread file, bad login, bad name) is no.
levels_mode_allowed() {
  local who m=${2:-}
  LEVELS_MODE_OK=no
  levels_level_of "${1:-}"
  if ! levels__is_mode "$m"; then
    LEVELS_MODE_WHY="'$(levels__show "$m")' is not a mode name"; return 0
  fi
  case $LEVELS_WHY in fail-closed:*) LEVELS_MODE_WHY=$LEVELS_WHY; return 0 ;; esac
  if [ "$LEVELS_LEVEL" = admin ]; then LEVELS_MODE_OK=yes; LEVELS_MODE_WHY="an Admin may use every mode"; return 0; fi
  who=$(levels__lower "$(levels__trim "${1:-}")")
  case " $(levels_mode_logins "$m") " in
    *" $who "*) LEVELS_MODE_OK=yes; LEVELS_MODE_WHY="granted by mode.$m=" ;;
    *) LEVELS_MODE_WHY="modes are Admin-only unless mode.$m= names this login" ;;
  esac
}

# levels_level_of <login> — sets LEVELS_LEVEL (admin|senior|dev|beginner) and LEVELS_WHY
# from the parsed state. Anything but a clean parse and a named login is beginner.
levels_level_of() {
  local who
  who=$(levels__lower "$(levels__trim "${1:-}")")
  LEVELS_LEVEL=beginner
  if [ "${LEVELS_STATE:-}" != ok ]; then
    LEVELS_WHY="fail-closed: ${LEVELS_SRC_ERR:-${LEVELS_ERR:-the levels file was not read}}"; return 0
  fi
  if [ -z "$who" ]; then LEVELS_WHY="fail-closed: no GitHub login to look up"; return 0; fi
  # Only a real login is looked up: "alice bob" must not match a list holding both.
  levels__is_login "$who" || { LEVELS_WHY="fail-closed: '$(levels__show "$who")' is not a GitHub login"; return 0; }
  case " $LEVELS_ADMIN " in *" $who "*) LEVELS_LEVEL=admin; LEVELS_WHY="listed under admin="; return 0 ;; esac
  case " $LEVELS_SENIOR " in *" $who "*) LEVELS_LEVEL=senior; LEVELS_WHY="listed under senior="; return 0 ;; esac
  case " $LEVELS_DEV " in *" $who "*) LEVELS_LEVEL=dev; LEVELS_WHY="listed under dev="; return 0 ;; esac
  case " $LEVELS_BEGINNER " in *" $who "*) LEVELS_WHY="listed under beginner="; return 0 ;; esac
  LEVELS_WHY="not listed: an unlisted login is beginner"
}

# levels_rank <level> — 0 beginner, 1 dev, 2 senior, 3 admin; anything else is 0.
levels_rank() { case ${1:-} in admin) echo 3 ;; senior) echo 2 ;; dev) echo 1 ;; *) echo 0 ;; esac; }

# levels_stricter <level> <level> — the lower of the two (an unknown word is beginner).
levels_stricter() {
  local a b
  a=$(levels_rank "${1:-}"); b=$(levels_rank "${2:-}")
  [ "$b" -lt "$a" ] && a=$b
  case $a in 3) echo admin ;; 2) echo senior ;; 1) echo dev ;; *) echo beginner ;; esac
}

# levels_title <level> — Admin / Senior / Dev / Beginner for display.
levels_title() { case ${1:-} in admin) echo Admin ;; senior) echo Senior ;; dev) echo Dev ;; *) echo Beginner ;; esac; }

# levels_can <level> / levels_cannot <level> — what the level allows and withholds,
# in Charles's final split (2026-12-10, #748 comments 7606124679 + 7606149626).
# REPORT ONLY in 1.0: the gates enforce these from #748 PR 2. An unknown word is
# described as beginner (fail closed).
levels_can() {
  case ${1:-} in
    admin)  echo "everything: every bypass, approves Beginner PRs, turns on modes; the only level for migrations, branch rules, hook files and levels.conf" ;;
    senior) echo "merges its own PRs; opens a PR without a codex review in its own session; clears secrets, OAuth scope, PII and prod-data steps in its own session" ;;
    dev)    echo "merges its own PRs after a clean codex review and green CI" ;;
    *)      echo "the full workflow; every PR waits for an Admin's approval" ;;
  esac
}
levels_cannot() {
  case ${1:-} in
    admin)  echo "nothing" ;;
    senior) echo "migrations, branch rules, hook files or levels.conf; --admin; approving Beginner PRs; modes unless levels.conf grants one (mode.<name>=)" ;;
    dev)    echo "Senior's clearances; migrations, branch rules, hook files or levels.conf; --admin; approving Beginner PRs; modes unless granted" ;;
    *)      echo "merge without an Admin's approval; every Admin-only step; modes unless granted" ;;
  esac
}

# levels__origin <dir> — sets LEVELS_HOST, LEVELS_OWNER_REPO (owner/repo) from
# origin's URL. Non-zero when there is none it can read.
levels__origin() {
  local s
  LEVELS_HOST=''; LEVELS_OWNER_REPO=''
  declare -F prslot_slug >/dev/null 2>&1 || return 1
  s=$(prslot_slug "$(git -C "$1" config --get remote.origin.url 2>/dev/null)")
  [ -n "$s" ] || return 1
  LEVELS_HOST=${s%% *}; s=${s#* }; LEVELS_OWNER_REPO=${s/ //}
}

# levels_read_remote <dir> — fetch and parse the file from origin's default branch
# through gh. Sets LEVELS_STATE ok|missing|bad|error, LEVELS_SRC (where it was read)
# and LEVELS_SRC_ERR (why it was not usable). Returns 0 only for ok.
levels_read_remote() {
  local d=$1 t=${LEVELS_GH_TIMEOUT:-15} br out ef rc
  LEVELS_STATE=error; LEVELS_SRC=''; LEVELS_SRC_ERR=''; LEVELS_ERR=''
  levels__clear
  declare -F prslot_gh >/dev/null 2>&1 || { LEVELS_SRC_ERR="lib-pr-slot.sh is missing beside lib-levels.sh"; return 1; }
  levels__origin "$d" || { LEVELS_SRC_ERR="this checkout's origin is not a host/owner/repo URL"; return 1; }
  br=$(prslot_gh "$t" api --hostname "$LEVELS_HOST" "repos/$LEVELS_OWNER_REPO" --jq .default_branch 2>/dev/null) || br=''
  br=$(printf '%s' "$br" | tr -d '\r\n')
  # Any legal branch name (git's own rule: release+stable, v1@x, non-ASCII), sent
  # percent-encoded; anything git would refuse as a branch is an error.
  if [ -z "$br" ] || ! git check-ref-format "refs/heads/$br" >/dev/null 2>&1; then
    LEVELS_SRC_ERR="gh could not name $LEVELS_OWNER_REPO's default branch"; return 1
  fi
  local brq
  brq=$(levels__urlencode "$br")
  br=$(levels__show "$br")
  LEVELS_SRC="$LEVELS_OWNER_REPO@$br (gh api)"
  ef=$(mktemp 2>/dev/null) || { LEVELS_SRC_ERR="mktemp failed"; return 1; }
  # The blob sha on line 1, the decoded file after it: one call, one version.
  out=$(prslot_gh "$t" api --hostname "$LEVELS_HOST" "repos/$LEVELS_OWNER_REPO/contents/$LEVELS_CONF_PATH?ref=$brq" \
        --jq '.sha + "\n" + ((.content // "") | gsub("\n"; "") | @base64d)' 2>"$ef"); rc=$?
  if [ "$rc" -ne 0 ]; then
    if grep -q 'HTTP 404' "$ef" 2>/dev/null; then
      LEVELS_STATE=missing; LEVELS_SRC_ERR="no $LEVELS_CONF_PATH on $LEVELS_OWNER_REPO@$br (an Admin commits one from claude-md/levels.conf.template)"
    else
      LEVELS_SRC_ERR="gh could not read $LEVELS_CONF_PATH from $LEVELS_OWNER_REPO@$br (exit $rc)"
    fi
    rm -f "$ef"; return 1
  fi
  rm -f "$ef"
  # A Windows jq/gh build ends lines CRLF, so the sha line carries a CR (left on,
  # it reads as "no blob sha"). Strip ONLY line-end CRs: the parser already drops
  # them per line. Deleting every CR would glue "ad<CR>min=" into "admin=" and
  # accept a file the local reader rejects (codex cxr-db2972ca605895e8179a).
  local sha=${out%%$'\n'*} body=''
  sha=${sha%$'\r'}
  # $(...) dropped the newline after the sha when the file is empty.
  case $out in *$'\n'*) body=${out#*$'\n'} ;; esac
  case $sha in *[!0-9a-f]*|'') LEVELS_SRC_ERR="gh returned no blob sha for $LEVELS_CONF_PATH"; return 1 ;; esac
  LEVELS_SRC="$LEVELS_OWNER_REPO@$br $LEVELS_CONF_PATH (blob ${sha:0:7}, gh api)"
  if levels_parse "$body"; then return 0; fi
  LEVELS_STATE=bad; LEVELS_SRC_ERR="$LEVELS_CONF_PATH on $LEVELS_OWNER_REPO@$br is malformed: $LEVELS_ERR"
  return 1
}

# levels_read_local <dir> — the same file from the fetched origin/HEAD commit,
# offline. ADVISORY (a local ref is not proof); same outputs as levels_read_remote.
levels_read_local() {
  local d=$1 ref='' k sha txt
  LEVELS_STATE=error; LEVELS_SRC=''; LEVELS_SRC_ERR=''; LEVELS_ERR=''
  levels__clear
  ref=$(git -C "$d" symbolic-ref -q refs/remotes/origin/HEAD 2>/dev/null) || ref=''
  if [ -z "$ref" ]; then
    for k in main master; do
      git -C "$d" rev-parse -q --verify "refs/remotes/origin/$k^{commit}" >/dev/null 2>&1 && { ref="refs/remotes/origin/$k"; break; }
    done
  fi
  [ -n "$ref" ] || { LEVELS_SRC_ERR="origin's default branch does not resolve here (git fetch origin)"; return 1; }
  # The bare commit sha, never "<ref>:<path>" (Git Bash rewrites a/b:c/d as a path list).
  sha=$(git -C "$d" rev-parse -q --verify "$ref^{commit}" 2>/dev/null) || { LEVELS_SRC_ERR="${ref#refs/remotes/} does not resolve to a commit"; return 1; }
  LEVELS_SRC="${ref#refs/remotes/} @ ${sha:0:7} (local ref, advisory)"
  if ! MSYS2_ARG_CONV_EXCL="$sha:" git -C "$d" cat-file -e "$sha:$LEVELS_CONF_PATH" 2>/dev/null; then
    LEVELS_STATE=missing; LEVELS_SRC_ERR="no $LEVELS_CONF_PATH on ${ref#refs/remotes/} (an Admin commits one from claude-md/levels.conf.template)"; return 1
  fi
  txt=$(MSYS2_ARG_CONV_EXCL="$sha:" git -C "$d" cat-file blob "$sha:$LEVELS_CONF_PATH" 2>/dev/null) || { LEVELS_SRC_ERR="$LEVELS_CONF_PATH on ${ref#refs/remotes/} could not be read"; return 1; }
  if levels_parse "$txt"; then return 0; fi
  LEVELS_STATE=bad; LEVELS_SRC_ERR="$LEVELS_CONF_PATH on ${ref#refs/remotes/} is malformed: $LEVELS_ERR"
  return 1
}

# levels_login_remote [host] — the signed-in GitHub login (`gh api user`),
# lowercased; empty when gh cannot say. Never from anything the human typed.
levels_login_remote() {
  local h=${1:-${LEVELS_HOST:-github.com}} l
  declare -F prslot_gh >/dev/null 2>&1 || return 0
  l=$(prslot_gh "${LEVELS_GH_TIMEOUT:-15}" api --hostname "$h" user --jq .login 2>/dev/null) || l=''
  l=$(levels__lower "$(printf '%s' "$l" | tr -d '\r\n')")
  case $l in *[!a-z0-9-]*) l='' ;; esac
  printf '%s' "$l"
}

# levels_login_local [host] — the login gh has stored for the host, offline
# (ADVISORY: the session-start report only).
levels_login_local() {
  local h=${1:-${LEVELS_HOST:-github.com}} l
  declare -F prslot_deadline >/dev/null 2>&1 || return 0
  command -v gh >/dev/null 2>&1 || return 0
  l=$(prslot_deadline 3 env -u GH_HOST gh config get -h "$h" user 2>/dev/null) || l=''
  l=$(levels__lower "$(printf '%s' "$l" | tr -d '\r\n')")
  case $l in *[!a-z0-9-]*) l='' ;; esac
  printf '%s' "$l"
}

# levels_session_line <dir> — the one LEVEL line session-context.sh prints. Offline.
levels_session_line() {
  local d=$1 who lv
  levels__origin "$d" || true
  levels_read_local "$d" || true
  who=$(levels_login_local)
  levels_level_of "$who"
  lv=$(levels_title "$LEVELS_LEVEL")
  if [ "$LEVELS_STATE" = ok ]; then
    printf '[hooks] LEVEL: %s = %s (%s; .claude/levels.conf @ %s). REPORT ONLY: nothing enforces a level yet (#748). The gates will read it from GitHub; check with: bash scripts/levels.sh\n' \
      "${who:-unknown login}" "$lv" "$LEVELS_WHY" "$LEVELS_SRC"
  else
    printf '[hooks] LEVEL: %s = %s (%s). REPORT ONLY: nothing enforces a level yet (#748); check with: bash scripts/levels.sh\n' \
      "${who:-unknown login}" "$lv" "$LEVELS_WHY"
  fi
}
