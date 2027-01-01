# lib-worktree-safety.sh — the one definition of "a worktree this tooling may
# touch", sourced by pre-archive-check.sh and remove-worktree.sh (#505).
#
# WHY ONE FILE. Two scripts that each decided for themselves which paths are
# safe would drift, and the first drift would be a deletion. The refusal rules
# live here once; both callers read the same answer.
#
# THE RULES (every one must hold, or the caller refuses and touches nothing):
#   1. The repo is the one the CALLER runs in (cwd, or --repo). Its main checkout
#      is the directory holding the common .git dir. A bare repo is refused.
#   2. The target is EXACTLY <main>/.claude/worktrees/<one name>, compared by
#      PHYSICAL path (cd -P), so `..`, a symlinked or junctioned component, or
#      another spelling of the main checkout cannot pass as a worktree.
#   3. The target is never the main checkout, and never contains the caller's cwd.
#   4. A REGISTERED target must answer git with this repo's common dir, so a
#      nested independent repo dropped into .claude/worktrees/ is not taken for
#      one of ours. An UNREGISTERED target is the caller's problem to vet
#      (remove-worktree.sh's leftover rules); this file only reports it.
#
# Callers source this file and call wt_resolve <repo> <target>. On success it
# sets WT_MAIN, WT_ABS (forward-slash absolute), WT_NAME, WT_REGISTERED (1/0),
# WT_LOCKED (reason text, empty when not locked) and WT_BRANCH (short name, or
# empty when detached/unregistered) and returns 0. On refusal it prints
# "REFUSED: <reason>" to stderr and returns 1.

# IS_WIN decides path spelling and how processes and folders are handled.
WT_IS_WIN=
case "$(uname -s 2>/dev/null)" in MINGW*|MSYS*|CYGWIN*) WT_IS_WIN=1 ;; esac

# wt_norm <path>: absolute, forward slashes, no trailing slash. Physical (cd -P)
# when the path exists; otherwise the textual absolute form.
wt_norm() {
  _p=$1
  if [ -d "$_p" ]; then
    _p=$(cd -P -- "$_p" 2>/dev/null && pwd -P) || return 1
  fi
  if [ -n "$WT_IS_WIN" ] && command -v cygpath >/dev/null 2>&1; then
    _p=$(cygpath -m -a -- "$_p") || return 1
  else
    case "$_p" in /*) ;; *) _p="$PWD/$_p" ;; esac
  fi
  while :; do case "$_p" in */) [ "$_p" = / ] && break; _p=${_p%/} ;; *) break ;; esac; done
  printf '%s\n' "$_p"
}

# wt_same <a> <b>: path equality, case-insensitive on Windows (its filesystems are).
wt_same() {
  if [ -n "$WT_IS_WIN" ]; then
    [ "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" = "$(printf '%s' "$2" | tr '[:upper:]' '[:lower:]')" ]
  else
    [ "$1" = "$2" ]
  fi
}

# wt_inside <child> <parent>: child equals parent or lies beneath it.
wt_inside() {
  _c=$1; _pa=$2
  if [ -n "$WT_IS_WIN" ]; then
    _c=$(printf '%s' "$_c" | tr '[:upper:]' '[:lower:]'); _pa=$(printf '%s' "$_pa" | tr '[:upper:]' '[:lower:]')
  fi
  [ "$_c" = "$_pa" ] && return 0
  case "$_c" in "$_pa"/*) return 0 ;; esac
  return 1
}

wt_refuse() { echo "REFUSED: $*" >&2; return 1; }

# wt_registered_paths <main>: one normalised path per registered worktree.
# Also fills WT__LOCKS with "path<TAB>reason" lines for locked ones.
# A registry that could not be READ is not an empty registry (codex r6): it
# returns 1 with no rows, and every caller treats that as "cannot see".
wt_registered_paths() {
  WT__LOCKS=
  _cur=
  _wl=$(git -C "$1" worktree list --porcelain 2>/dev/null) || return 1
  [ -n "$_wl" ] || return 1
  printf '%s\n' "$_wl" | while IFS= read -r _l; do
    case "$_l" in
      "worktree "*) _cur=${_l#worktree }; printf 'W\t%s\n' "$_cur" ;;
      locked*) _r=${_l#locked}; _r=${_r# }; printf 'L\t%s\t%s\n' "$_cur" "${_r:-locked}" ;;
    esac
  done
}

wt_resolve() {
  _repo=$1; _target=$2
  [ -n "$_target" ] || { wt_refuse "no worktree path given"; return 1; }
  _common=$(git -C "$_repo" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) \
    || { wt_refuse "'$_repo' is not inside a git repository"; return 1; }
  _common=$(wt_norm "$_common") || { wt_refuse "cannot resolve the git common dir"; return 1; }
  case "$_common" in */.git) ;; *) wt_refuse "the repository's common dir '$_common' is not a '.git' directory (bare repo?): no main checkout to anchor on"; return 1 ;; esac
  WT_MAIN=${_common%/.git}
  [ -d "$WT_MAIN" ] || { wt_refuse "main checkout '$WT_MAIN' does not exist"; return 1; }

  # The anchor directory must itself be a real directory inside the main checkout
  # (no symlinked .claude or worktrees redirecting the delete elsewhere).
  _wtroot="$WT_MAIN/.claude/worktrees"
  [ -d "$_wtroot" ] || { wt_refuse "'$_wtroot' does not exist, so nothing can be a worktree under it"; return 1; }
  _wtroot_phys=$(wt_norm "$_wtroot") || { wt_refuse "cannot resolve '$_wtroot'"; return 1; }
  wt_same "$_wtroot_phys" "$WT_MAIN/.claude/worktrees" \
    || { wt_refuse "'$_wtroot' resolves to '$_wtroot_phys': a link redirects the worktrees directory"; return 1; }

  WT_ABS=$(wt_norm "$_target") || { wt_refuse "cannot resolve '$_target'"; return 1; }
  [ -d "$_target" ] || { wt_refuse "'$_target' is not an existing directory"; return 1; }

  if wt_same "$WT_ABS" "$WT_MAIN"; then wt_refuse "'$_target' is the MAIN checkout — never touched"; return 1; fi
  if wt_inside "$WT_MAIN" "$WT_ABS"; then wt_refuse "'$_target' contains the main checkout"; return 1; fi

  # Exactly one level below the worktrees directory, by physical path. A link at
  # the target itself resolves elsewhere and fails here.
  _parent=${WT_ABS%/*}; WT_NAME=${WT_ABS##*/}
  case "$WT_NAME" in ''|.|..) wt_refuse "'$_target' has no worktree name"; return 1 ;; esac
  wt_same "$_parent" "$WT_MAIN/.claude/worktrees" \
    || { wt_refuse "'$_target' (physically '$WT_ABS') is not directly under '$WT_MAIN/.claude/worktrees/'"; return 1; }
  if [ -L "$_target" ] || [ -L "$WT_MAIN/.claude/worktrees/$WT_NAME" ]; then
    wt_refuse "'$_target' is a symlink or junction, not a worktree directory"; return 1
  fi

  _cwd=$(wt_norm "$PWD")
  if wt_inside "$_cwd" "$WT_ABS"; then wt_refuse "the current directory '$_cwd' is inside '$WT_ABS'; run from the main checkout or another worktree"; return 1; fi

  WT_REGISTERED=0; WT_LOCKED=; WT_BRANCH=
  _reg=$(wt_registered_paths "$WT_MAIN") || { wt_refuse "cannot read git worktree list for $WT_MAIN: registered or not is unknown"; return 1; }
  _nl='
'
  _oldifs=$IFS; IFS=$_nl
  for _line in $_reg; do
    _kind=$(printf '%s' "$_line" | cut -f1)
    _path=$(printf '%s' "$_line" | cut -f2)
    _np=$(wt_norm "$_path" 2>/dev/null) || _np=$_path
    wt_same "$_np" "$WT_ABS" || continue
    case "$_kind" in
      W) WT_REGISTERED=1 ;;
      L) WT_LOCKED=$(printf '%s' "$_line" | cut -f3-) ;;
    esac
  done
  IFS=$_oldifs

  if [ "$WT_REGISTERED" = 1 ]; then
    _tc=$(git -C "$WT_ABS" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) \
      || { wt_refuse "'$WT_ABS' is registered but does not answer git"; return 1; }
    _tc=$(wt_norm "$_tc")
    wt_same "$_tc" "$_common" || { wt_refuse "'$WT_ABS' belongs to another repository ($_tc)"; return 1; }
    _tl=$(git -C "$WT_ABS" rev-parse --show-toplevel 2>/dev/null); _tl=$(wt_norm "$_tl")
    wt_same "$_tl" "$WT_ABS" || { wt_refuse "'$WT_ABS' is not the top of its worktree ($_tl)"; return 1; }
    WT_BRANCH=$(git -C "$WT_ABS" symbolic-ref --quiet --short HEAD 2>/dev/null || true)
  fi
  return 0
}

# WHAT IS DISPOSABLE (#867, decided on purpose). A git-ignored path counts as
# build output, and may be deleted with the worktree unread, only when a
# component of it is a directory name a TOOL owns: the tool creates it, rewrites
# it wholesale, and no common convention keeps hand-written files there. Losing
# it costs a reinstall or a rebuild, never work.
#   NOT on the list, on purpose: dist, build, out, target, .agents. Each is a
#   plain word a person also uses for a folder of their own (release notes in
#   build/, exports in out/, agent skills and prompts in .agents/), and a
#   project's ignore rules cannot tell the two apart. Files under them are
#   classified one by one like any other ignored file: a byte-identical copy of
#   the main checkout's file passes, anything else is listed for a human
#   (LMZ codex cxr-f0b563bc50f1ca4a77ae rated the old, wider list High).
#   A SYMLINK is build output only by the same rule, its own path naming a
#   tool-owned directory (a linked node_modules, pnpm's links inside one):
#   removing a link loses the link, never what it points at. Any other ignored
#   link is disposable only when the main checkout holds the same link (same
#   text); callers list the rest.
# Two lists must never exist: remove-worktree.sh prunes with this one.
WT_BUILD_DIRS="node_modules .next .nuxt .svelte-kit .turbo .vercel .cache .parcel-cache coverage __pycache__ .pytest_cache .mypy_cache .ruff_cache .venv venv .gradle .expo"
WT_BUILD_FILES=".DS_Store Thumbs.db desktop.ini ehthumbs.db"

# wt_is_build <relpath>: 0 when the path is build output by the lists above.
# IFS-independent on purpose: the first cut set IFS=/ to split the path and then
# split the space-separated list under that IFS, so no build directory ever
# matched (codex r3). Membership is a case pattern over the padded list.
wt_is_build() {
  _rp=${1%/}
  while IFS= read -r _seg; do
    [ -n "$_seg" ] || continue
    case " $WT_BUILD_DIRS " in *" $_seg "*) return 0 ;; esac
  done <<< "$(printf '%s\n' "$_rp" | tr '/' '\n')"
  _base=${_rp##*/}
  for _b in $WT_BUILD_FILES; do [ "$_base" = "$_b" ] && return 0; done
  case "$_base" in *.pyc|*.tsbuildinfo) return 0 ;; esac
  return 1
}

# wt_holders <abs path>: print "pid<TAB>kind<TAB>description" for each process
# using the path. kind is `cmd` when its command line names the path, `cwd` when
# its only tie is a working directory inside it (Linux; invisible on Windows).
# pre-archive-check.sh --before-archive excuses `cwd` holders only. Excludes
# this tooling's own processes. Returns 2 when processes cannot be listed at all,
# so a caller fails closed instead of reading "none" from a blind instrument.
#
# PARTIAL VISIBILITY FAILS CLOSED (#867, LMZ codex cxr-f0b563bc50f1ca4a77ae).
# A listing that could not inspect a process that may hold the folder is blind
# for that process, and a blind instrument does not vouch for "none": it returns
# 2 and says on stderr which processes it could not read. The boundary, decided
# on purpose:
#   * Every live process is read where the system allows it (its cwd, its
#     command line and every open descriptor, Linux /proc), and every holder
#     found counts, whoever owns it. A process that exited mid-scan, or a
#     zombie, holds nothing.
#   * A process is THIS USER'S when its real AND effective uid are both ours
#     (every process, when run as root), read from /proc/<pid>/status. A
#     setuid or sudo process (real uid ours, effective uid root) is not: like
#     another user's, it is outside an unprivileged instrument's reach.
#   * A process whose owner cannot be told (a live process whose status cannot
#     be read; status is readable for every process) makes the answer 2.
#   * A process of this user that holds the folder by its cwd but whose
#     descriptors cannot be read makes the answer 2: --before-archive defers
#     a cwd-only holder, and its open files are unknown.
#   * A process of this user that cannot be read at all and shows no tie to
#     the folder (a non-dumpable process: systemd --user, (sd-pam), ssh-agent,
#     gpg-agent) is NAMED on stderr in a WARN line and the scan still answers
#     0. Linux hides a non-dumpable process's cwd and descriptors from its own
#     owner, and no field it leaves readable says where they point, so no sound
#     test exists; refusing on them refused every archive on every systemd
#     Linux host, CI included (#873, ruled by LettuceCodex 9.0). RESIDUAL: on
#     Linux nothing else covers such a process if it does hold the folder (a
#     rename succeeds with open handles; only Windows refuses it). Nothing is
#     excused by its name.
#   * Another user's processes that cannot be read are outside reach too:
#     root's daemons are never readable, and the worktree's files belong to
#     this user. hidepid, which hides even the list, still answers 2.
#   * lsof exiting non-zero used to be read as "a partial view, fine" (codex
#     r5). It is not: on a non-zero full listing, this user's own processes are
#     listed again by uid, and that listing must exit 0.
#   * Windows reads command lines only (Get-CimInstance); a process tied by its
#     cwd or an open handle is invisible here. The backstop there is real:
#     remove-worktree.sh moves the folder aside first, and Windows refuses that
#     rename while any handle is open inside it.
wt_holders() {
  _hp=$1
  if [ -n "$WT_IS_WIN" ]; then
    _ps=
    for _cand in powershell.exe pwsh; do command -v "$_cand" >/dev/null 2>&1 && { _ps=$_cand; break; }; done
    [ -n "$_ps" ] || return 2
    # Three spellings: C:/x (git), C:\x (Windows programs), /c/x (MSYS programs,
    # whose own argv reaches the Windows command line unconverted).
    _back=$(printf '%s' "$_hp" | tr '/' '\\')
    _posix=$(cygpath -u -- "$_hp" 2>/dev/null) || _posix=$_hp
    _list=$(MSYS2_ARG_CONV_EXCL='*' "$_ps" -NoProfile -NonInteractive -Command \
      'Get-CimInstance Win32_Process | ForEach-Object { "{0}`t{1}" -f $_.ProcessId, ($_.CommandLine -replace "[`r`n]", " ") }' 2>/dev/null) || return 2
    [ -n "$_list" ] || return 2
    printf '%s\n' "$_list" | tr -d '\r' | grep -iF -e "$_hp" -e "$_back" -e "$_posix" \
      | grep -v -e 'pre-archive-check\.sh' -e 'remove-worktree\.sh' -e 'Get-CimInstance Win32_Process' -e 'test-remove-worktree\.sh' \
      | sed 's/\t/\tcmd\t/' || true
    return 0
  fi
  if [ -d /proc/self ]; then
    # hidepid hides other users' processes, so the scan below cannot vouch for
    # them: report "cannot see" rather than "none" (codex r3).
    if grep -qE '^proc /proc proc [^ ]*hidepid=(1|2|invisible|noaccess)' /proc/mounts 2>/dev/null; then return 2; fi
    wt__proc_scan /proc "$_hp"
    return $?
  fi
  if command -v lsof >/dev/null 2>&1; then
    wt__lsof_scan "$_hp"
    return $?
  fi
  return 2
}

# wt__mine <proc dir>: 0 when the process is this user's (real AND effective
# uid ours; every process, when this is root), 1 when it is not (or it exited),
# 2 when its owner cannot be told. The OWNER of /proc/<pid> does not say: Linux
# makes the entry of a NON-DUMPABLE process root-owned whatever its uid (codex
# cxr-ec49a65228ee13508304, High). The uids come from /proc/<pid>/status
# ("Uid: real effective saved fs"), which is readable for every process. A
# sudo or setuid process has our real uid and root's effective uid: not ours
# (#873). A status that cannot be read for a process still there is 2.
wt__mine() {
  _me=$(id -u 2>/dev/null) || return 2
  _uids=$(sed -n 's/^Uid:[[:space:]]*//p' "$1/status" 2>/dev/null | head -1)
  if [ -z "$_uids" ]; then [ -d "$1" ] && return 2; return 1; fi
  [ "$_me" = 0 ] && return 0
  set -- $_uids
  [ "${1:-}" = "$_me" ] && [ "${2:-}" = "$_me" ] && return 0
  return 1
}

# wt__proc_scan <proc root> <abs path>: the Linux scan. The root is an argument,
# never an environment variable, so the suite can hand it a fixture and nothing
# a caller's environment sets can point the real check at an empty directory.
wt__proc_scan() {
  _pr=$1; _hp=$2; _blind=; _warn=
  for _d in "$_pr"/[0-9]*; do
    [ -d "$_d" ] || continue
    _pid=${_d##*/}
    [ "$_pid" = "$$" ] && continue
    # A zombie holds no cwd and no file; its /proc entry refuses both reads.
    _stat=$(cat "$_d/stat" 2>/dev/null) || _stat=
    case "${_stat##*) }" in Z*|X*) continue ;; esac
    _seen=1
    _cwd=$(readlink "$_d/cwd" 2>/dev/null) || { _cwd=; [ -d "$_d" ] && _seen=; }
    _cmd=$(tr '\0' ' ' 2>/dev/null < "$_d/cmdline") || _cmd=
    case "$_cmd" in *pre-archive-check.sh*|*remove-worktree.sh*|*test-remove-worktree.sh*) continue ;; esac
    _hit=
    if [ -n "$_cwd" ] && wt_inside "$_cwd" "$_hp"; then _hit=cwd; fi
    case "$_cmd" in *"$_hp"*) _hit=cmd ;; esac
    # An OPEN FILE inside the folder is a real use even when cwd and argv point
    # elsewhere: rm -rf would unlink it under the process (codex r5).
    if [ "$_hit" != cmd ]; then
      # A descriptor table that cannot be listed is blind, not empty (#867).
      if [ -n "$_seen" ] && ! { [ -r "$_d/fd" ] && [ -x "$_d/fd" ]; }; then
        [ -d "$_d" ] && _seen=
      fi
      for _fd in "$_d"/fd/*; do
        [ -e "$_fd" ] || [ -L "$_fd" ] || continue
        if ! _t=$(readlink "$_fd" 2>/dev/null); then
          [ -L "$_fd" ] && _seen=
          continue
        fi
        if wt_inside "$_t" "$_hp"; then _hit=cmd; _cmd="${_cmd:-?} [open: $_t]"; break; fi
      done
    fi
    [ -n "$_hit" ] && printf '%s\t%s\t%s\n' "$_pid" "$_hit" "${_cmd:-(cwd $_cwd)} [cwd $_cwd]"
    # A command-line holder is reported whatever else could not be read: it
    # fails the check anyway. For a process not read in full (the boundary is
    # stated above wt_holders): an unknown owner is blind; this user's CWD
    # holder is blind (--before-archive defers a cwd-only holder, and its
    # descriptors were unread: codex cxr-ec49a65228ee13508304); this user's
    # process with no tie seen is named in a WARN; another user's is skipped.
    if [ "$_hit" != cmd ] && [ -z "$_seen" ]; then
      wt__mine "$_d"; _own=$?
      if [ $_own -eq 2 ] || { [ $_own -eq 0 ] && [ -n "$_hit" ]; }; then
        _blind="$_blind $_pid(${_cmd:-?})"
      elif [ $_own -eq 0 ]; then
        _warn="$_warn $_pid(${_cmd:-?})"
      fi
    fi
  done
  if [ -n "$_blind" ]; then
    echo "wt_holders: cannot read every process that may hold the folder; these may:$(printf '%s' "$_blind" | cut -c1-300)" >&2
    return 2
  fi
  if [ -n "$_warn" ]; then
    echo "wt_holders: WARN: these processes of this user cannot be read (non-dumpable), so whether they hold the folder is unknown:$(printf '%s' "$_warn" | cut -c1-300)" >&2
  fi
  return 0
}

# wt__lsof_scan <abs path>: the macOS scan. lsof's f field names the descriptor;
# an entry whose descriptor is `cwd` is a working directory and nothing more, so
# it is a `cwd` holder that --before-archive may defer. Every other open file
# inside the folder is a real use (`cmd`). Labelling all of them `cmd` deadlocked
# the archive flow on macOS: the idle chip's cwd could never be deferred (codex
# r4). A listing that failed and printed nothing is blindness, not "no holders"
# (codex r5): lsof always lists at least itself. A non-zero exit WITH output is
# a partial view (#867): this user's own processes are then listed again by
# uid, and that listing must exit 0 with output, or the scan is blind.
wt__lsof_scan() {
  _hp=$1
  _lo=$(lsof -Fpfn 2>/dev/null); _lrc=$?
  if [ -z "$_lo" ]; then return 2; fi
  if [ $_lrc -ne 0 ]; then
    _uid=$(id -u 2>/dev/null) || _uid=
    if [ -z "$_uid" ] || [ "$_uid" = 0 ]; then
      echo "wt_holders: lsof exited $_lrc: the listing is partial" >&2; return 2
    fi
    _lo2=$(lsof -u "$_uid" -Fpfn 2>/dev/null); _lrc2=$?
    if [ $_lrc2 -ne 0 ] || [ -z "$_lo2" ]; then
      echo "wt_holders: lsof exited $_lrc, and listing this user's own processes exited $_lrc2: the listing is partial" >&2
      return 2
    fi
    _lo="$_lo
$_lo2"
  fi
  printf '%s\n' "$_lo" | awk -v p="$_hp" '
    /^p/ { pid = substr($0, 2) }
    /^f/ { fd = substr($0, 2) }
    /^n/ { n = substr($0, 2)
           if (n == p || index(n, p "/") == 1) print pid "\t" (fd == "cwd" ? "cwd" : "cmd") "\t" n }' | sort -u
  return 0
}
