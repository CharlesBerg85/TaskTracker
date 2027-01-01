#!/bin/sh
# worktree-local-config.sh — a GIT post-checkout hook body (#416). NOT a Claude
# Code hook: it is never registered in settings.json, and git runs it, not an agent.
#
# WHAT IT FIXES. A new worktree is a copy of what is COMMITTED, so it arrives
# without the gitignored files the app needs to run — above all `.env.local`.
# An agent cannot supply them, and must not: a fork's secret-read-guard refuses
# any command that names a dotenv path (measured: liquid-acre-wallet audit.log,
# 2026-09-17, worktree d26-phone — the copy was refused, then two existence
# checks, and the agent waited on a human). So every new worktree cost a human a
# hand-copy. Here GIT does the copy: no agent tool call, no secret in any
# transcript, and the guard stays exactly as strict.
#
# THE LIST IS `.worktreeinclude` at the MAIN working tree's root — the same file
# Claude Code reads for the worktrees IT creates (desktop sessions, `--worktree`,
# isolation:"worktree" subagents). One list, two readers: Claude Code covers its
# own worktrees, this hook covers plain `git worktree add` (which canon's own
# orchestrator and spawn workflows use, and which Claude Code does not see).
#
# LITERAL PATHS ONLY, deliberately. `.worktreeinclude` is gitignore syntax, and
# resolving globs means `git ls-files --others --ignored`, which walks every
# untracked directory: measured on liquid-acre-wallet, 5.5 s and 364 warnings
# through node_modules to find ONE file, versus 54 ms for a literal path. This
# runs on every worktree creation. So a glob or `!` line is SKIPPED with a warning
# (Claude Code's own copy still honours it) — list the files you need literally.
#
# SAME SAFETY RULE AS CLAUDE CODE: a file is copied only if it is gitignored in
# the main tree (`git check-ignore`). A tracked file is never copied — the
# worktree already has its committed version. GATE MARKERS are never copied at
# all (.claude/declared-mode, pending-closeout, ci-waiver, any delegation record):
# they are per-session evidence, and a copy carries one session's approval into
# another branch (Charles, 2026-09-26).
#
# ── TRUST: THIS SCRIPT RUNS FROM A PINNED COPY, NEVER FROM A WORKING TREE ────────
# The first install (#417) ran `sh .claude/hooks/worktree-local-config.sh` from the
# checked-out tree, so `git checkout` / `git worktree add` of ANY branch that
# ships its own copy of this file EXECUTED THAT BRANCH'S CODE. Anyone who can push
# a branch had code execution on the next checkout (LAA 1.4 codex challenge BLOCK,
# 2026-09-26). The hook now runs a copy pinned OUTSIDE every working tree:
#   <git-common-dir>/lettuce/worktree-local-config.sh
# written only by `--install`, which a HUMAN runs from the main tree. It takes the
# script from a named, reviewed REF (default origin/HEAD, else origin/main) out of
# the object store, never from the working file, so what is pinned is exactly what
# was reviewed and merged, and updating it is a deliberate act. It records what it
# pinned in <git-common-dir>/lettuce/worktree-local-config.pin.
#
# INSTALL / RE-INSTALL (per clone; one install covers every worktree of it). From
# the MAIN working tree, after pulling a reviewed main:
#   s=$(git show <ref>:./.claude/hooks/worktree-local-config.sh) && printf '%s\n' "$s" | /bin/sh -s -- --install <ref>
# (at the main tree's ROOT: `:./` is relative to the current directory, and Git
# Bash rewrites a bare `refs/...:.claude/...` argument as a Windows path list.)
# (`s=$(…) &&` and not a bare pipe: in `git show … | sh -s`, a failing git show
# hands sh an empty script, which exits 0 — a failed install that reports success.)
# <ref> FULLY QUALIFIED, e.g. refs/remotes/origin/main (a short name can resolve
# to a TAG of the same name). Run it THAT way, not as `sh .claude/hooks/...`: the
# copy in the working tree is whatever is checked out, and running it to do the
# pinning would run branch content before any check (codex r2). With no <ref>,
# --install pins origin/HEAD, else origin/main.
# With no core.hooksPath, it also writes (or repairs) <git-common-dir>/hooks/
# post-checkout, which is outside every working tree, so no branch can change it.
# It REPLACES the old #417 wrapper line in place, because that line is the hole.
# With core.hooksPath set, git reads hooks from THAT directory instead, so install
# writes nothing there and prints the line to add:
#   if [ -f "$(git rev-parse --git-common-dir)/lettuce/worktree-local-config.sh" ]; then sh ...; fi
# (the full line is $WRAPPER below). NO `exit` and NO variable in it (#417 round
# 2): a hook file is often SHARED, an `exit` ends the lines after it, and a
# variable can clobber a neighbour's.
#
# A RELATIVE core.hooksPath DEFEATS ALL OF THIS, and is WARNED about. git resolves
# a relative hooksPath against the directory the hook runs in, which is each
# worktree's own root (git-config(1) core.hooksPath; githooks(5)). So every
# worktree runs every hook from its own checked-out branch. husky v9 writes exactly
# that (`git config core.hooksPath .husky/_`, index.js v9.0.1 and v9.1.7) on every
# `prepare`, including a `pnpm install` inside a worktree, into the SHARED config.
# See patterns/git-discipline.md §"husky and core.hooksPath".
#
# TEARDOWN — `--scrub <worktree>`. Git has no hook for `git worktree remove`, and
# on Windows the directory often SURVIVES removal (node_modules paths too long to
# delete), leaving an orphaned copy of the secrets that no `git worktree list`
# shows. Run the PINNED copy with `--scrub <worktree>` BEFORE removing a worktree.
# It deletes each file that still IS a recorded copy (the MANIFEST, <worktree git
# dir>/worktree-local-config.manifest, holds each copy's git object id), plus
# anything parked. In a worktree from before the manifest it deletes NOTHING and
# reports likely copies (byte-identical to the main tree's original). A
# file at a copied path that has changed since, or an undecidable file in a
# worktree from before the manifest, is kept and makes it exit 1. It refuses the
# main tree, and EXITS 1 WHEN ANY COPY SURVIVES, so a caller never removes a
# worktree over a secret it failed to delete.
#
# BRANCH SWITCH. A later `git checkout` onto a branch whose .gitignore does NOT
# cover a copied file would leave the secret untracked and committable. On every
# post-checkout in a linked worktree, each manifest entry that is no longer
# ignored is PARKED in the worktree's git dir (never tracked, under any rule), and
# restored when a later checkout makes it ignored again.
#
# CONTRACT: never fails a checkout (exit 0 on every path of the hook mode); never
# prints, reads into a variable, or diffs a copied file's CONTENTS — names only
# (`cmp -s` compares without printing). Never writes or deletes through a symlink
# or a Windows junction, in any mode: every parent directory must be a real
# directory that resolves inside the worktree root.
set -u
# The path loops below split on NEWLINE only (paths may hold spaces or tabs) and
# with globbing OFF — an unquoted `for` would otherwise glob-expand a path against
# the cwd, the defect #402 round 12 found in the gbrain wrapper.
set -f
NL='
'
IFS=$NL
# Windows (Git Bash, MSYS, Cygwin) or not, decided ONCE and before PATH is
# trusted, so `uname` is found by absolute path only. `C:/x` is drive-absolute
# there and RELATIVE on POSIX, where `C:` is an ordinary name a branch can
# replace (codex challenge r10: it was absolute everywhere).
IS_WIN=
for _u in /usr/bin/uname /bin/uname; do
  [ -x "$_u" ] || continue
  case "$("$_u" -s 2>/dev/null)" in MINGW*|MSYS*|CYGWIN*) IS_WIN=1 ;; esac
  break
done

# Only ABSOLUTE PATH entries. An empty or relative entry (`.`, `node_modules/.bin`,
# which husky's runner prepends) resolves against the cwd, which is the worktree
# being checked out, so the branch would choose which `sed` or `git` this runs
# (codex challenge r2). What resolved `sh` and `git` in the WRAPPER line itself,
# before this line ran, is the caller's PATH, and a residual (git-discipline.md).
#
# first_root_above <dir> <root>...: walk up from <dir> one `cd -P ..` at a time
# and print the first <root> that some level IS — by identity (`-ef`: same device
# and inode), never by spelling. A string prefix missed `/x/./wt`, another case,
# a `subst` drive, a bind mount and an 8.3 alias of the same directory (codex
# challenge r3). Builtins only (cd, [, printf) in one subshell, so it can run
# before PATH is trusted.
first_root_above() {
  [ -n "$1" ] || return 1
  ( cd -P "$1" 2>/dev/null || exit 1; shift
    while :; do
      for _r in "$@"; do [ -d "$_r" ] && [ . -ef "$_r" ] && { printf '%s\n' "$_r"; exit 0; }; done
      _o=$PWD; cd -P .. 2>/dev/null || exit 1; [ "$PWD" = "$_o" ] && exit 1
    done )
}
# in_checkout <dir>: <dir> is inside some git working tree's CHECKOUT, i.e. a
# level at or above it holds a `.git` entry, and no level on the way up IS a
# directory named `.git`: a git dir's contents are never checked out. Builtins
# only. A directory that cannot be entered is not judged in a checkout: nothing
# below a missing name exists, and a checkout cannot create one inside a git dir.
in_checkout() {
  [ -n "$1" ] || return 1
  ( cd -P "$1" 2>/dev/null || exit 1
    while :; do
      # The marker FIRST: a working tree whose root is itself named `.git`
      # (holding `.git/.git`) is a checkout (codex challenge r11).
      [ -e .git ] && exit 0
      [ "${PWD##*/}" = .git ] && exit 1
      _o=$PWD; cd -P .. 2>/dev/null || exit 1; [ "$PWD" = "$_o" ] && exit 1
    done )
}
# through_tree <abs path>: the path AS SPELLED passes through a component a
# checkout can replace, i.e. a name (a link, a directory, or nothing yet) whose
# parent directory is inside some working tree's checkout. Resolving proves only
# where a path points today: `repo/pivot/../../safe` resolves outside while
# `pivot` is a directory, and a branch that turns `pivot` into a link sends the
# same spelling into itself (codex challenge r9; until then only links that
# already existed counted, r5). Every component is judged, to the end: `.git`
# no longer ends the walk, because `repo/.git/../pivot` escapes it again (codex
# challenge r10). Only a component spelled EXACTLY `.git` is passed over, since
# git never writes an entry of that name; `.GIT` is an ordinary name on a
# case-sensitive filesystem. `.` and `..` name no new entry. A system link
# (`/bin -> usr/bin`) has a parent outside every checkout and is fine. A path
# that is not absolute (and `C:/...` off Windows) cannot be judged, so it counts
# as through a tree.
through_tree() (
  _tp=$1
  case "$_tp" in
    /*) _acc=; _tp=${_tp#/} ;;
    [A-Za-z]:/*) [ -n "$IS_WIN" ] || exit 0; _acc=${_tp%%/*}; _tp=${_tp#*/} ;;
    *) exit 0 ;;
  esac
  set -f; IFS=/
  for _c in $_tp; do
    case "$_c" in
      ''|.|..|.git) ;;
      *) _par=$_acc
         case "$_par" in ''|[A-Za-z]:) _par="$_par/" ;; esac
         in_checkout "$_par" && exit 0 ;;
    esac
    _acc="$_acc/$_c"
  done
  exit 1
)

# in_any_worktree <dir>: <dir> is inside SOME git working tree — a level at or
# above it holds a `.git` entry. Builtins only (cd -P, [, $PWD).
in_any_worktree() {
  [ -n "$1" ] || return 1
  ( cd -P "$1" 2>/dev/null || exit 1
    while :; do
      [ -e .git ] && exit 0
      _o=$PWD; cd -P .. 2>/dev/null || exit 1; [ "$PWD" = "$_o" ] && exit 1
    done )
}
# A PATH entry inside ANY git working tree is branch content: npm run and direnv
# prepend ABSOLUTE in-tree entries, and the tree may be this checkout, another
# worktree of this repo, or the main tree reached from a subdirectory. The first
# version compared entries with $PWD only, so `--install` run from `repo/docs`
# kept `repo/node_modules/.bin` and ran a branch-supplied `git` (deep-review r3,
# reproduced). Nothing here can ask git which trees are this repo's: git is what
# is being protected. So every working tree is excluded, which can only drop
# candidates (a tool installed inside a git checkout, e.g. Homebrew's prefix) and
# fails closed below. If nothing trusted is left, stop: an empty PATH searches
# the cwd (codex-review r2).
_p=
IFS=:
for _e in $PATH; do
  case "$_e" in /*) ;; [A-Za-z]:/*|[A-Za-z]:\\*) [ -n "$IS_WIN" ] || continue ;; *) continue ;; esac
  in_any_worktree "$_e" && continue
  # Judged as SPELLED too: `cd -P` above resolves `repo/tools -> /elsewhere` and
  # sees /elsewhere, but a checkout can re-point that link (deep-review r6), or
  # turn a directory in the spelling into one (codex challenge r9).
  through_tree "$_e" && continue
  _p="${_p:+$_p:}$_e"
done
IFS=$NL
_nogit=
[ -n "$_p" ] && { PATH=$_p; export PATH; command -v git >/dev/null 2>&1 || _nogit=1; }
if [ -z "$_p" ] || [ -n "$_nogit" ]; then
  printf 'worktree-local-config: REFUSED: no git on a PATH entry outside every git working tree (entries inside one are branch content, and an empty PATH would search the cwd); nothing done\n' >&2
  case "${1:-}" in --install|--scrub) exit 1 ;; esac
  exit 0
fi

NULL_SHA=0000000000000000000000000000000000000000
# SHA-256 repositories use a 64-zero null ID; matching only the SHA-1 form meant
# copy mode never fired there (#417 round 3 advisory).
NULL_SHA256=0000000000000000000000000000000000000000000000000000000000000000
SCRIPT_REL=.claude/hooks/worktree-local-config.sh
PIN_REL=lettuce/worktree-local-config.sh
# The wrapper line every install writes. It names the PINNED copy by way of git,
# so it holds no path a branch can supply.
# `/bin/sh` by ABSOLUTE path: a bare `sh` resolved through the caller's PATH, so
# under `npm run` or direnv an in-tree node_modules/.bin/sh a branch ships ran on
# checkout (deep-review r4, reproduced). `git` is left bare on purpose: git puts
# its own exec-path first on a hook's PATH, so it finds itself (measured, Git for
# Windows 2.55). /bin/sh exists on Linux, macOS and Git Bash alike.
WRAPPER='if [ -f "$(git rev-parse --git-common-dir)/lettuce/worktree-local-config.sh" ]; then /bin/sh "$(git rev-parse --git-common-dir)/lettuce/worktree-local-config.sh" "$@"; fi'
# The #417 wrapper — it ran the script out of the checked-out tree. --install
# replaces it wherever it finds it.
WRAPPER_OLD='if [ -f .claude/hooks/worktree-local-config.sh ]; then sh .claude/hooks/worktree-local-config.sh "$@"; fi'
# Control characters are stripped: list lines are printed in warnings, and an
# ESC in one would reach the terminal (clipboard writes, spoofed output). The C1
# controls go too: U+009B, UTF-8 `\302\233`, is a one-byte CSI to terminals that
# honour C1 (deep-review r5), and a RAW 0x9B is CSI to one in 8-bit mode
# (deep-review r7). Invalid UTF-8, which every raw C1 byte is, is dropped by
# `iconv -c`; the encoded form becomes `?`. So do the bidirectional controls
# (U+200E/200F, U+202A-202E, U+2066-2069, U+061C), which reorder what a terminal
# shows (deep-review r8). Other valid non-ASCII text (this script's own dashes)
# is kept. Without iconv, every byte above ASCII becomes `?`.
say_bytes() {
  if command -v iconv >/dev/null 2>&1; then iconv -f UTF-8 -t UTF-8 -c 2>/dev/null
  else LC_ALL=C tr '\200-\377' '?'
  fi | LC_ALL=C awk '{ gsub(/\302[\200-\237]|\342\200[\216\217\252-\256]|\342\201[\246-\251]|\330\234/, "?"); printf "%s", $0 }'
}
say() { { printf 'worktree-local-config: %s' "$*" | LC_ALL=C tr -d '\000-\037\177' | say_bytes; printf '\n'; } >&2; }

# git exports GIT_DIR / GIT_WORK_TREE / GIT_INDEX_FILE into hooks, and an exported
# GIT_DIR overrides `-C` discovery — so a `git -C "$main" …` issued with them set
# would silently query the NEW worktree instead of the main one.
git_clean() { ( unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR; git "$@" ); }
main_git() { git_clean -C "$main" "$@"; }
top_git()  { git_clean -C "$top" "$@"; }

# Resolve a directory to an absolute, symlink-free path (POSIX: cd + pwd -P).
# Git Bash resolves a Windows junction here too (measured 2026-09-26).
absdir() { ( cd "$1" 2>/dev/null && pwd -P ); }

# The clone's common git dir, absolute and symlink-free.
common_dir() {
  _c=$(cd "$1" 2>/dev/null && git_clean rev-parse --git-common-dir 2>/dev/null) || return 1
  case "$_c" in /*|[A-Za-z]:*) ;; *) _c="$1/$_c" ;; esac
  absdir "$_c"
}

# own_gitdir <dir>: the absolute, symlink-free git dir of the worktree at <dir>.
# A LINKED worktree is exactly one whose own git dir is not the common dir
# (<common>/worktrees/<name>). That is structural, and needs no idea of where the
# main tree is, so it is how every "is this the main tree?" question is decided.
own_gitdir() {
  _g=$(git_clean -C "$1" rev-parse --absolute-git-dir 2>/dev/null) || return 1
  absdir "$_g"
}

# Resolve MAIN (the primary working tree, the source of every copy) from the
# RECORD `--install` wrote, re-validated on every read. It cannot be derived:
# under `--separate-git-dir` the git dir has no pointer back to its working tree,
# and git's own `git worktree list` then reports dirname(<git dir>) — measured,
# git 2.53: for a git dir at /x/sgd/.git it names /x/sgd, a directory that is not
# the working tree at all. The first version made the same inference and would
# have read .worktreeinclude, and copied, from there (codex challenge HIGH 4). The
# record is only believed if that directory's own git dir IS the common dir,
# i.e. it is a non-linked working tree of this very repository.
resolve_main() {
  _mf="$common/lettuce/main"
  [ -f "$_mf" ] || return 1
  _m=; { IFS= read -r _m < "$_mf"; } 2>/dev/null || [ -n "$_m" ] || return 1
  main=$(absdir "$_m") || return 1
  [ "$(own_gitdir "$main")" = "$common" ]
}

# safe_parent <root> <relpath> <create 0|1>: succeed only if every ancestor of
# <relpath> under <root> is a REAL directory (not a symlink, not a junction) and
# the deepest one resolves inside <root>. With create=1, missing directories are
# made one level at a time, so none is ever made through a link. An absent
# ancestor with create=0 is fine: nothing beneath it exists to touch. <root> must
# already be absdir-resolved. Codex challenge HIGH 3: `mkdir -p` and `rm` both
# followed a planted `apps -> /elsewhere` and wrote or deleted outside the tree.
safe_parent() {
  _root=$1; _rest=$(dirname -- "$2"); _mk=$3; _cur=$_root
  [ "$_rest" = . ] && return 0
  while [ -n "$_rest" ]; do
    case "$_rest" in */*) _c=${_rest%%/*}; _rest=${_rest#*/} ;; *) _c=$_rest; _rest= ;; esac
    _cur="$_cur/$_c"
    [ -L "$_cur" ] && return 1
    if [ -e "$_cur" ]; then [ -d "$_cur" ] || return 1
    elif [ "$_mk" = 1 ]; then mkdir -- "$_cur" 2>/dev/null || return 1
    else return 0
    fi
  done
  _real=$(absdir "$_cur") || return 1
  case "$_real" in "$_root"/*) return 0 ;; *) return 1 ;; esac
}

# The MANIFEST records `<git object id> <path>` per copy. A path alone is not
# proof: after a copy is parked, the developer can put their OWN file at that path,
# and scrub deleted it as "the copy" (deep-review r1, reproduced). A file is the
# recorded copy only while its object id still matches. The id is computed by git
# from the file; the contents never pass through this script.
# Hashed in the repository the copy belongs to ($OIDREPO), never the caller's cwd:
# the object format (SHA-1 or SHA-256) is per repository (deep-review r4).
OIDREPO=.
file_oid() { git_clean -C "$OIDREPO" hash-object --no-filters -- "$1" 2>/dev/null; }
manifest_paths() { [ -f "$manifest" ] && sed 's/^[^ ]* //' "$manifest"; }
# manifest_valid: every line is `<object id> <path>`, the id 40 or 64 lowercase
# hex, the path non-empty. A truncated or garbled line would become a bogus path
# while the real one dropped out, and scrub then called the worktree clean
# (codex-review r10). No regex intervals: older mawk has none.
manifest_valid() {
  awk '{ i = index($0, " "); o = substr($0, 1, i - 1); q = substr($0, i + 1)
         if (i == 0 || (length(o) != 40 && length(o) != 64) || o ~ /[^0-9a-f]/ || q == "") bad = 1 }
       END { exit bad }' "$manifest"
}
in_manifest() { [ -f "$manifest" ] && manifest_paths | grep -Fxq -- "$1"; }
# is_recorded_copy <root> <path>: the file at <root>/<path> is byte-for-byte the
# copy the manifest recorded for <path>.
is_recorded_copy() {
  [ -f "$manifest" ] && [ -f "$1/$2" ] && [ ! -L "$1/$2" ] || return 1
  _o=$(file_oid "$1/$2") && [ -n "$_o" ] || return 1
  awk -v p="$2" -v o="$_o" '{ i = index($0, " "); if (substr($0, i + 1) == p && substr($0, 1, i - 1) == o) f = 1 } END { exit !f }' "$manifest"
}

# A gate marker is never copied (Charles, 2026-09-26). Matched case-insensitively
# and with trailing dots/spaces dropped from EVERY component, because NTFS treats
# `.Claude./Declared-Mode.` as `.claude/declared-mode` (codex-review r1: only the
# last component was stripped).
is_gate_marker() {
  _m=$(printf '%s' "$1" | tr 'A-Z' 'a-z' | sed 's#[. ]*/#/#g; s/[. ]*$//; s#//*#/#g')
  case "$_m" in
    .claude/declared-mode|.claude/pending-closeout|.claude/ci-waiver|.claude/*deleg*) return 0 ;;
    # The rest of the per-session state .gitignore marks ephemeral (deep-review r1).
    .claude/current-ticket|.claude/pickup-observations.jsonl|.claude/active-corrections) return 0 ;;
  esac
  return 1
}

# hookspath_state <top>: sets HP (the configured value) and HP_STATE:
#   unset    — git reads <common>/hooks, outside every working tree
#   relative — resolved inside EACH worktree: every hook is branch content
#              (git-config(1)). `C:foo` is drive-relative on Windows, and `~user`
#              is not expanded here, so both count as relative (codex r2).
#   in-tree  — absolute, but inside a working tree of this repo: the hooks are
#              whatever that tree has checked out, which a checkout replaces
#   outside  — absolute and outside every working tree
# (A symlink or junction AT the hooks dir or its post-checkout, whichever dir git
# reads, is refused by --install itself, where the hook is written.)
# Everything that is not provably outside counts as in-tree: a path is resolved
# through its deepest EXISTING ancestor (a not-yet-created directory used to be
# compared unresolved, so `/x/sgd/../main/hk` or another spelling of the tree
# passed as "outside" — codex-review r1), and a path with a `.`/`..` component
# after that ancestor is not resolved at all.
realpath_loose() {
  _rp=$1; _rest=; RPL_ANC=; RPL_OUT=
  while [ ! -d "$_rp" ]; do
    _b=$(basename -- "$_rp"); _d=$(dirname -- "$_rp")
    case "$_b" in .|..) return 1 ;; esac
    [ "$_d" = "$_rp" ] && return 1
    _rest="/$_b$_rest"; _rp=$_d
  done
  RPL_ANC=$_rp
  _rp=$(absdir "$_rp") || return 1
  # `/` + `/x` would be `//x`, which matches no root prefix.
  [ "$_rp" = / ] && _rp=
  # Results in variables, not stdout: a caller needs BOTH, from ONE call, in its
  # own shell (a second call used to set RPL_ANC, and its failure went unseen).
  RPL_OUT="$_rp$_rest"
}
hookspath_state() {
  _hc=$(common_dir "$1") || _hc=/nonexistent
  HP=$(git_clean -C "$1" config --get core.hooksPath 2>/dev/null); _hr=$?
  if [ "$_hr" = 1 ]; then
    HP=; HP_STATE=unset
    return 0
  fi
  # Only status 1 means "not set". Any other failure is a config git could not
  # read, which proves nothing about where hooks come from (codex-review r10).
  [ "$_hr" = 0 ] || { HP=; HP_STATE=in-tree; return 0; }
  # Set but EMPTY is not unset: git still replaces the `hooks` prefix with it,
  # so <common>/hooks is never read and install would report a wiring git
  # ignores (codex challenge r8). Treated like a relative value: refused.
  if [ -z "$HP" ]; then
    HP_STATE=relative
    return 0
  fi
  case "$HP" in
    '~'|'~/'*) [ -n "${HOME:-}" ] || { HP_STATE=relative; return 0; }; _hpa="$HOME${HP#\~}" ;;
    /*) _hpa=$HP ;;
    # Drive-absolute on Windows only; on POSIX `C:` is a relative name.
    [A-Za-z]:/*|[A-Za-z]:\\*) [ -n "$IS_WIN" ] || { HP_STATE=relative; return 0; }; _hpa=$HP ;;
    *) HP_STATE=relative; return 0 ;;
  esac
  # One separator: `C:\repo\hook-link` has no '/' for the component walk below to
  # split on, so a link inside it went unseen (codex challenge r6).
  case "$IS_WIN" in
    1) _hpa=$(printf '%s' "$_hpa" | tr '\\' '/') ;;
    # On POSIX `\` is an ordinary filename character, so normalising it would
    # judge a different directory than git uses (codex challenge r7). A path
    # with one cannot be proved outside by the walk below: refused.
    *) case "$_hpa" in *\\*) HP_STATE=in-tree; return 0 ;; esac ;;
  esac
  realpath_loose "$_hpa" || { HP_STATE=in-tree; return 0; }
  # A component of the path as configured that a checkout can replace (a link
  # to re-point, or a directory to turn into one) means the resolved answer
  # would not stay true (codex challenge r5, r9).
  through_tree "$_hpa" && { HP_STATE=in-tree; return 0; }
  HP_ABS=$RPL_OUT
  # The roots: every `git worktree list` entry, AND this tree AND the recorded
  # main — under --separate-git-dir, worktree list names the wrong directory for
  # main (see resolve_main), so the real main tree was missing (deep-review r1).
  # Matched by IDENTITY walking up from the deepest existing ancestor, so a
  # different spelling of the same directory (case, `.`, junction, subst drive,
  # bind mount, 8.3 alias) cannot pass as outside (codex challenge r3). The git
  # dir is a root too: the first root met walking up decides, and under
  # <main>/.git that is the git dir, which is never checked out.
  _mrec=; [ -f "$_hc/lettuce/main" ] && IFS= read -r _mrec < "$_hc/lettuce/main"
  # Fail CLOSED: roots that cannot be listed, or an ancestor that cannot be
  # entered, prove nothing about "outside" (deep-review r2).
  _wl=$(git_clean -C "$1" worktree list --porcelain 2>/dev/null) || { HP_STATE=in-tree; return 0; }
  ( cd -P "$RPL_ANC" ) 2>/dev/null || { HP_STATE=in-tree; return 0; }
  _hit=$(first_root_above "$RPL_ANC" "$_hc" "$1" ${_mrec:+"$_mrec"} $(printf '%s\n' "$_wl" | sed -n 's/^worktree //p')) || _hit=
  if [ "$_hit" = "$_hc" ]; then HP_STATE=outside
  elif [ -n "$_hit" ]; then HP_STATE=in-tree
  # Inside ANOTHER repository's working tree is no better: a checkout there
  # replaces the hook this repo runs (codex-review r3). git answers that for any
  # repo, and never for a path inside a git dir, which is not a working tree.
  elif git_clean -C "$RPL_ANC" rev-parse --show-toplevel >/dev/null 2>&1; then HP_STATE=in-tree
  else HP_STATE=outside
  fi
}
HOOKSPATH_HELP='see patterns/git-discipline.md §"husky and core.hooksPath"'
warn_hookspath() {
  hookspath_state "$1"
  case "$HP_STATE" in
    relative) say "WARNING: core.hooksPath is RELATIVE ('$HP'). git resolves it inside EACH worktree, so every checkout runs every hook from the branch being checked out — code execution by anyone who can push a branch. husky v9 writes this on every install; $HOOKSPATH_HELP." ;;
    in-tree) say "WARNING: core.hooksPath ('$HP') is inside a working tree, or cannot be shown to be outside one, so its hooks are whatever that tree has checked out; $HOOKSPATH_HELP." ;;
  esac
}

# Every non-blank, non-comment line of the list, as a clean relative path.
# Prints nothing for a glob/negation/directory line, after warning about it.
list_paths() {
  while IFS= read -r _line || [ -n "$_line" ]; do
    _line=$(printf '%s' "$_line" | tr -d '\r')
    case "$_line" in ''|'#'*) continue ;; esac
    # Printable ASCII only, and FIRST, before any message below echoes the line:
    # APFS resolves Unicode-equivalent spellings (U+212A KELVIN SIGN is K) to one
    # file, which the ASCII marker match cannot see (codex challenge r3), and a
    # C1 byte echoed in a warning reaches the terminal (codex-review r3).
    if [ -n "$(printf '%s' "$_line" | LC_ALL=C tr -d '\040-\176')" ]; then
      say "skipping a list entry with non-ASCII or control characters — list the path in plain ASCII"; continue
    fi
    case "$_line" in
      '!'*|*'*'*|*'?'*|*'['*) say "skipping pattern '$_line' — only literal paths are copied here (Claude Code's own copy still honours it)"; continue ;;
      */|*/.|.) say "skipping directory entry '$_line' — list the files inside it"; continue ;;
    esac
    # One spelling per path, so the marker and manifest checks see what git sees.
    while :; do
      case "$_line" in
        /*) _line=${_line#/} ;;
        ./*) _line=${_line#./} ;;
        *//*) _line="${_line%%//*}/${_line#*//}" ;;
        */./*) _line="${_line%%/./*}/${_line#*/./}" ;;
        *) break ;;
      esac
    done
    case "$_line" in ..|../*|*/../*|*/..) say "skipping '$_line' — it leaves the tree"; continue ;; esac
    # Windows strips a trailing '.' or ' ' from every component, so such a path
    # names a different file than the one every check here compared; a component
    # of only spaces even collapses away (codex challenge r4). Refused.
    case "$_line" in
      *[.\ ]/*|*[.\ ]) say "skipping '$_line' — a path component ends in '.' or ' ', which Windows strips"; continue ;;
    esac
    # One separator grammar only. Windows tools also split on `\`, NTFS reads `:`
    # as a stream separator, and `NAME~1` is an 8.3 alias for another name, so
    # each would let a path mean something the marker and link checks never saw
    # (codex r2). Such paths are refused, not translated.
    case "$_line" in
      *\\*|*:*) say "skipping '$_line' — use '/' only; '\\' and ':' are refused"; continue ;;
      *'~'[0-9]*) say "skipping '$_line' — it looks like an 8.3 short name; list the long name"; continue ;;
    esac
    printf '%s\n' "$_line"
  done < "$1"
}

# ── --install [<ref>]: pin a reviewed copy and wire the wrapper (HUMAN-run) ──────
if [ "${1:-}" = "--install" ]; then
  top=$(git_clean rev-parse --show-toplevel 2>/dev/null) || { say "not inside a git working tree"; exit 2; }
  top=$(absdir "$top") || exit 2
  common=$(common_dir "$top") || { say "cannot resolve the common git dir"; exit 1; }
  # git protects only a `.git` path component from checkout. A --separate-git-dir
  # placed inside the working tree under any other name is ordinary content a
  # branch can overwrite, pin and hooks included (codex challenge r6).
  # By IDENTITY, not spelling: a `subst` drive or other alias of the tree passed a
  # string-prefix check (codex challenge r7). The first root met walking up from
  # the git dir decides: <top>/.git is fine, <top> itself is not.
  _gdroots="$top"; [ -d "$top/.git" ] && _gdroots="$top/.git$NL$top"
  _gdhit=$(first_root_above "$common" $_gdroots) || _gdhit=
  if [ -n "$_gdhit" ] && [ "$_gdhit" = "$top" ]; then
    say "REFUSED: the git dir ($common) is inside the working tree under a name other than .git, where a checkout can write into it; move it (git init --separate-git-dir) and re-run --install"; exit 3
  fi
  # The git dir as SPELLED in a `.git` FILE, not only where it resolves: with
  # `gitdir: git-admin` and `git-admin -> ../real.git`, the resolved dir is
  # outside, but a checkout can replace `git-admin`, and the wrapper's own
  # `git rev-parse --git-common-dir` then finds a branch-supplied lettuce/ copy
  # (codex challenge r8).
  if [ -f "$top/.git" ] && [ ! -L "$top/.git" ]; then
    _gf=; { IFS= read -r _gf < "$top/.git"; } 2>/dev/null || [ -n "$_gf" ] || _gf=
    _gf=$(printf '%s' "$_gf" | tr -d '\r'); _gf=${_gf#gitdir: }
    # Windows writes `gitdir: C:\...` too, and the walk splits on '/' only
    # (codex challenge r9). On POSIX `\` is an ordinary filename character.
    [ -n "$IS_WIN" ] && _gf=$(printf '%s' "$_gf" | tr '\\' '/')
    case "$_gf" in /*) ;; [A-Za-z]:/*) [ -n "$IS_WIN" ] || _gf="$top/$_gf" ;; *) _gf="$top/$_gf" ;; esac
    if through_tree "$_gf"; then
      say "REFUSED: $top/.git names its git dir through a path inside the working tree ($_gf), which a checkout can replace; name the git dir by a path outside every working tree and re-run --install"; exit 3
    fi
  fi
  [ "$(own_gitdir "$top")" = "$common" ] || { say "REFUSED: run --install from the MAIN working tree, not a linked worktree — a worktree's branch is not what was reviewed"; exit 2; }
  ref=${2:-}
  if [ -z "$ref" ]; then
    for _r in refs/remotes/origin/HEAD refs/remotes/origin/main; do
      top_git rev-parse -q --verify "$_r^{commit}" >/dev/null 2>&1 && { ref=$_r; break; }
    done
    [ -n "$ref" ] || { say "REFUSED: no origin/HEAD or origin/main here — name the reviewed ref: --install refs/remotes/origin/main"; exit 2; }
  fi
  # A FULLY QUALIFIED ref (refs/…) or a full commit id, nothing shorter. git
  # resolves a short name to a TAG before a remote-tracking ref, and a tag named
  # `origin/main` is as easy to push as a branch; the default fetch follows it,
  # and the "ambiguous" warning goes to stderr (deep-review r5, reproduced).
  case "$ref" in
    refs/*) top_git show-ref --verify --quiet -- "$ref" 2>/dev/null || { say "REFUSED: '$ref' does not exist"; exit 2; } ;;
    *) case "$ref" in
         *[!0-9a-f]*) _full=no ;;
         ????????????????????????????????????????|????????????????????????????????????????????????????????????????) _full=yes ;;
         *) _full=no ;;
       esac
       [ "$_full" = yes ] || { say "REFUSED: name the reviewed ref FULLY (e.g. refs/remotes/origin/main) or by full commit id; a short name like '$ref' can resolve to a tag of the same name"; exit 2; } ;;
  esac
  commit=$(top_git rev-parse -q --verify "$ref^{commit}" 2>/dev/null) || { say "REFUSED: '$ref' is not a commit"; exit 2; }
  # A bare object id must be FULL in THIS repository's format and must resolve to
  # exactly itself: 40 hex in a SHA-256 repo is an abbreviation, and a branch of
  # that name wins the lookup (codex challenge r7).
  case "$ref" in
    refs/*) ;;
    *) [ "$commit" = "$ref" ] || { say "REFUSED: '$ref' is not a full commit id in this repository ($(top_git rev-parse --show-object-format 2>/dev/null)); it resolved to $commit"; exit 2; } ;;
  esac
  blob=$(MSYS2_ARG_CONV_EXCL="$commit:" top_git rev-parse -q --verify "$commit:$SCRIPT_REL" 2>/dev/null) || { say "REFUSED: $ref ($commit) has no $SCRIPT_REL"; exit 2; }
  # A regular file in that tree, not a symlink: `cat-file blob` on a link pins the
  # link's TARGET TEXT, not a script (deep-review r5).
  _mode=$(top_git ls-tree "$commit" -- "$SCRIPT_REL" 2>/dev/null | cut -c1-6)
  case "$_mode" in 100644|100755) ;; *) say "REFUSED: $SCRIPT_REL at $ref is not a regular file (mode '$_mode')"; exit 2 ;; esac
  mkdir -p "$common/lettuce" || exit 1
  _tmp="$common/lettuce/.worktree-local-config.$$.tmp"
  # From the OBJECT STORE, never the working file: an uncommitted edit in the main
  # tree is not what was reviewed.
  # The pin is replaced BEFORE the hooks directory is checked or wired, on purpose:
  # what is pinned is the reviewed ref the human named, and the wrapper line is
  # the same in every version, so a new pin behind an old or refused wiring runs
  # reviewed code or nothing. Install is not transactional, and need not be
  # (codex-review r7).
  if top_git cat-file blob "$blob" > "$_tmp" && mv -f -- "$_tmp" "$common/$PIN_REL"; then
    # The .pin record drives the stale-pin NOTE; an unwritten one would silence it.
    printf 'ref=%s\ncommit=%s\nblob=%s\npinned=%s\n' "$ref" "$commit" "$blob" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$common/lettuce/worktree-local-config.pin" \
      || { say "FAILED to write $common/lettuce/worktree-local-config.pin"; exit 1; }
    # Record the main tree HERE, where it is known for certain: this is the one
    # moment a human is standing in it (see resolve_main). Only after the pin
    # succeeded, and by rename, so a hook never reads a half-written record.
    printf '%s\n' "$top" > "$common/lettuce/.main.$$" && mv -f -- "$common/lettuce/.main.$$" "$common/lettuce/main" || exit 1
    say "pinned $common/$PIN_REL from $ref @ $commit (blob $blob)"
  else
    rm -f -- "$_tmp"; say "FAILED to write the pinned copy"; exit 1
  fi
  # A hooks directory a checkout can replace makes the pin worthless: the branch
  # supplies post-checkout itself and never calls it. Refuse, don't warn (codex r2).
  # Every worktree is checked, not only this one: with extensions.worktreeConfig
  # a LINKED worktree can carry its own core.hooksPath (config.worktree), and a
  # relative one there runs that worktree's branch hooks while this install
  # reported success (codex challenge r4).
  # Install wires ONE hooks directory. A linked worktree whose own core.hooksPath
  # differs is either replaceable by a checkout there (relative or in-tree) or
  # simply never wired, so the copy and the re-check never run in it (codex-review
  # r5, challenge r6). Either way it is refused rather than half-installed.
  # Each worktree's EFFECTIVE value, read by git itself through that worktree's
  # GIT DIR (`--git-dir=<common>/worktrees/<id>`): its config.worktree, the
  # shared config, and every include/includeIf applied as git applies them
  # (deep-review r8: `config --file` skips includes, so an included hooksPath
  # read as unset). The git dir is enough, so a worktree whose directory is
  # missing or unreachable is judged too, and "set to empty" is not "unset"
  # (codex-review r8).
  # Always, not only under extensions.worktreeConfig: `includeIf "onbranch:"` or
  # `"gitdir:"` gives a worktree its own value without it (deep-review r9).
  if :; then
    if _mhp=$(top_git config --get core.hooksPath 2>/dev/null); then _mhp="set:$_mhp"; else _mhp=unset; fi
    # Globbing is off for the whole script (set -f above); on for this one list.
    set +f; _wgs=$(for _x in "$common"/worktrees/*/; do printf '%s\n' "${_x%/}"; done); set -f
    _ifs=$IFS; IFS=$NL
    for _wg in $_wgs; do
      [ -d "$_wg" ] || continue
      if _whp=$(git_clean --git-dir="$_wg" config --get core.hooksPath 2>/dev/null); then
        _whp="set:$_whp"
      else
        # 1 = not set anywhere that worktree reads; anything else = unreadable.
        [ "$?" = 1 ] || { say "REFUSED: the config of the worktree registered at $_wg could not be read, so its core.hooksPath cannot be checked"; exit 3; }
        _whp=unset
      fi
      if [ "$_whp" != "$_mhp" ]; then
        say "REFUSED: the worktree registered at $_wg has its own core.hooksPath ('${_whp#set:}'), different from the main tree's, so this install would leave it unprotected or replaceable. Remove it from that worktree's config.worktree (or what it includes) and re-run --install."
        exit 3
      fi
    done
    IFS=$_ifs
  fi
  hookspath_state "$top"
  case "$HP_STATE" in
    relative|in-tree)
      warn_hookspath "$top"
      say "REFUSED: the pinned copy is installed, but no post-checkout was wired: with this core.hooksPath a branch supplies its own hooks, so the pin would protect nothing. Unset core.hooksPath or point it outside every working tree of this repository, then re-run --install."
      # git ignores <common>/hooks while core.hooksPath is set, but it is read the
      # moment that is unset, so a #417 line left there would come back to life.
      if [ -f "$common/hooks/post-checkout" ] && awk -v new="$WRAPPER" '{ l = $0; sub(/\r$/, "", l) } { n = tolower(l); gsub(/["\047\\]/, "", n) } index(n, "worktree-local-config") && l != new { bad = 1 } END { exit !bad }' "$common/hooks/post-checkout"; then
        say "WARNING: $common/hooks/post-checkout also references worktree-local-config on a line other than the pinned wrapper; re-run --install after unsetting core.hooksPath and it will be repaired or refused"
      fi
      exit 3 ;;
  esac
  # An outside core.hooksPath is where git reads hooks, and it is outside every
  # tree, so it is wired exactly like <common>/hooks, never handed to a human to
  # paste (deep-review r1: exit 0 there used to mean "nothing was installed").
  # One from global or system config is every repository's hooks directory: the
  # wrapper written there would run in repos this install never checked (a git
  # dir a checkout can write into, say). Only this clone's own config counts
  # (deep-review r7).
  if [ "$HP_STATE" = outside ]; then
    # <common>/hooks is not read while core.hooksPath is set, but a #417 line left
    # there comes back to life the moment it is unset (deep-review r8: only the
    # refused branch looked). Refused before anything is wired. Not when the
    # hooksPath IS <common>/hooks: that hook is the one this install repairs.
    if [ "$(absdir "$HP_ABS")" != "$(absdir "$common/hooks")" ] \
       && [ -f "$common/hooks/post-checkout" ] && awk -v new="$WRAPPER" '{ l = $0; sub(/\r$/, "", l) } { n = tolower(l); gsub(/["\047\\]/, "", n) } index(n, "worktree-local-config") && l != new { bad = 1 } END { exit !bad }' "$common/hooks/post-checkout"; then
      say "REFUSED: $common/hooks/post-checkout still references worktree-local-config on a line other than the pinned wrapper. git skips it while core.hooksPath is set, and runs it again the moment that is unset. Remove that line, then re-run --install."
      exit 3
    fi
    _hps=$(top_git config --show-scope --get core.hooksPath 2>/dev/null | cut -f1) || _hps=
    case "$_hps" in
      local|worktree) ;;
      *) say "REFUSED: core.hooksPath comes from ${_hps:-an unknown} config, not this repository's, so wiring it would install the wrapper for every repository that uses it. Set core.hooksPath in this repository (git config core.hooksPath <dir>) or unset it, then re-run --install."
         exit 3 ;;
    esac
  fi
  if [ "$HP_STATE" = outside ]; then hookdir=$HP_ABS; else hookdir="$common/hooks"; fi
  hook="$hookdir/post-checkout"
  mkdir -p "$hookdir" || exit 1
  # A link AT the hook — dangling included, since `[ -f ]` is false for one and
  # `>` writes through it — may point into a tree, where a branch supplies it
  # (codex challenge r3: an outside hooksPath was never checked for this).
  if [ -L "$hookdir" ] || [ -L "$hook" ]; then
    say "REFUSED: $hook (or its directory) is a symlink or junction; git would run whatever it points at. Replace it with a regular file and re-run --install."
    exit 3
  fi
  if [ ! -f "$hook" ]; then
    printf '#!/bin/sh\n%s\n' "$WRAPPER" > "$hook" || exit 1
    say "wrote $hook"
  else
    # The wrapper must be REACHABLE. Appended to a shared hook it sat after any
    # `exit` or `exec`, and install reported success over a wrapper that never
    # ran (deep-review r2, reproduced). So it goes straight after the shebang,
    # and the shebang must be a shell: the wrapper is shell syntax.
    IFS= read -r _sb < "$hook" || [ -n "${_sb:-}" ] || _sb=
    _sb=$(printf '%s' "$_sb" | tr -d '\r')
    # Parsed by TOKEN, the interpreter's basename compared exactly: a prefix
    # match let `#!/usr/bin/env shellcheck` or `bash-custom` through (codex-review r3).
    _int=; case "$_sb" in '#!'*) _int=${_sb#??} ;; esac
    _ifs=$IFS; IFS=' 	'; set -- $_int; IFS=$_ifs
    _ip=${1:-}; _i=${_ip##*/}
    # No `env` shebangs at all: env looks its operand up on the caller's PATH, so
    # `#!/usr/bin/env bash` runs an in-tree node_modules/.bin/bash under npm or
    # direnv before the wrapper line is reached (codex-review r5, challenge r6).
    # The interpreter here is the FIRST token only, so an env shebang's basename
    # is `env`, which the exact sh|bash|dash match below refuses.
    # The interpreter FILE must sit outside every working tree too: a shebang of
    # `#!/repo/tools/sh` names a program a branch can replace (codex challenge r4).
    case "$_ip" in /*) ;; [A-Za-z]:/*) [ -n "$IS_WIN" ] || _i= ;; *) _i=; ;; esac
    if [ -n "$_i" ] && in_any_worktree "$(dirname -- "$_ip")"; then _i=; fi
    # ...and no link in the path as spelled: `#!/repo/interp/sh` with `interp -> /bin`
    # resolves outside today and wherever a branch points it tomorrow (codex r5).
    if [ -n "$_i" ] && through_tree "$_ip"; then _i=; fi
    # ...and where it finally RESOLVES: `/tmp/interp/sh -> /repo/tools/sh` is an
    # outside link to branch content (codex challenge r7). `readlink -f` runs
    # from the sanitised PATH; where it is missing, the interpreter is refused.
    if [ -n "$_i" ] && [ -L "$_ip" ]; then
      _ipr=$(readlink -f -- "$_ip" 2>/dev/null) || _ipr=
      # Unresolvable (no `readlink -f`, as on older macOS) is refused, not
      # trusted: the link's final target is exactly what is unknown (deep-review r6).
      if [ -z "$_ipr" ] || in_any_worktree "$(dirname -- "$_ipr")"; then _i=; fi
    fi
    # No ARGUMENTS: `#!/bin/bash --rcfile tools/rc` or `--init-file` runs a
    # branch file before line 2 (deep-review r5). And the interpreter must EXIST
    # and be executable, or git cannot start the hook and the wrapper never runs
    # while install reports success.
    [ "$#" -le 1 ] || _i=
    if [ -n "$_i" ] && { [ ! -f "$_ip" ] || [ ! -x "$_ip" ]; }; then _i=; fi
    case "$_i" in sh|bash|dash) ;;
      *) say "REFUSED: $hook does not start with a sh/bash/dash shebang that has no arguments and names an existing interpreter outside every working tree ('$_sb'), so the shell wrapper cannot be placed in it safely. Make its first line #!/bin/sh (or call it from one) and re-run --install."
         exit 3 ;;
    esac
    # Every old #417 line and every existing copy of the wrapper is removed, and
    # ONE wrapper is written as line 2. Compared with any CR stripped, so a hook
    # saved with CRLF endings is recognised too. Literal comparison, never a regex.
    awk -v old="$WRAPPER_OLD" -v new="$WRAPPER" '
      { l = $0; sub(/\r$/, "", l) }
      NR == 1 { print l; print new; next }
      l == old || l == new { next }
      { print }' "$hook" > "$hook.wlc.$$" || { rm -f -- "$hook.wlc.$$"; exit 1; }
    # Checked on the REWRITE, before it replaces the hook or gains an execute
    # bit: refusing afterwards could have just switched ON a hook git had been
    # skipping, with the unsafe line still in it (codex-review r2).
    if awk -v new="$WRAPPER" '{ l = $0; sub(/\r$/, "", l) } { n = tolower(l); gsub(/["\047\\]/, "", n) } index(n, "worktree-local-config") && l != new { bad = 1 } END { exit !bad }' "$hook.wlc.$$"; then
      rm -f -- "$hook.wlc.$$"
      say "REFUSED: $hook references worktree-local-config on a line other than the pinned wrapper or the exact #417 line. Such a line may run the script from a working tree, which is branch content. Remove it and re-run --install; the hook was left as it was."
      exit 3
    fi
    mv -f -- "$hook.wlc.$$" "$hook" || { rm -f -- "$hook.wlc.$$"; exit 1; }
    say "updated $hook"
  fi
  # A hook without its execute bit is silently skipped by git, so the install
  # would report success with no protection active (deep-review r1).
  chmod +x "$hook" 2>/dev/null; [ -x "$hook" ] || { say "FAILED: could not make $hook executable; git would skip it"; exit 1; }
  exit 0
fi

# ── --scrub <worktree>: delete every copy from a worktree before removal ─────────
if [ "${1:-}" = "--scrub" ]; then
  wt=${2:-}
  [ -n "$wt" ] || { say "usage: --scrub <worktree-path>"; exit 2; }
  wt_abs=$(absdir "$wt") || { say "no such directory: $wt"; exit 2; }
  # Compare TOP LEVELS, never the path as given (#417 round 1). A subdirectory of
  # the main tree is not the main tree by string, so `--scrub <main>/apps` passed
  # the refusal and deleted `<main>/apps/<listed>` — an original. Resolve the
  # worktree's own root, and refuse anything that is not exactly a root.
  wt_top=$(git_clean -C "$wt_abs" rev-parse --show-toplevel 2>/dev/null) \
    || { say "$wt is not inside a git worktree; nothing scrubbed"; exit 2; }
  wt_top=$(absdir "$wt_top")
  common=$(common_dir "$wt_top") || { say "cannot resolve $wt's common git dir; nothing scrubbed"; exit 2; }
  wt_gd=$(own_gitdir "$wt_top") || { say "cannot resolve $wt's git dir; nothing scrubbed"; exit 2; }
  # Structural, not a path comparison: the main tree is the worktree whose own
  # git dir IS the common dir, in every layout (HIGH 4).
  if [ "$wt_gd" = "$common" ]; then
    say "REFUSED: $wt is in the MAIN working tree — its files are the originals, not copies"; exit 2
  fi
  if [ "$wt_abs" != "$wt_top" ]; then
    say "REFUSED: $wt is not a worktree root (its root is $wt_top) — pass the root"; exit 2
  fi
  wt_git() { git_clean -C "$wt_top" "$@"; }
  OIDREPO=$wt_top
  manifest="$wt_gd/worktree-local-config.manifest"
  # A manifest that exists but cannot be read (or is a link, or not a file) is a
  # record of copies this scrub cannot see; exiting 0 over it was the defect
  # (deep-review r2).
  if [ -e "$manifest" ] || [ -L "$manifest" ]; then
    if [ -L "$manifest" ] || [ ! -f "$manifest" ] || [ ! -r "$manifest" ]; then
      say "FAILED: $manifest exists but is not a readable regular file; the copies it records cannot be found. Nothing scrubbed."
      exit 1
    fi
    if ! manifest_valid; then
      say "FAILED: $manifest has a malformed line, so what was copied cannot be listed; nothing scrubbed. Check this worktree for gitignored secrets by hand."
      exit 1
    fi
  fi
  parked="$wt_gd/worktree-local-config.parked"
  # Without a recorded main, the manifest alone drives the scrub: the list and
  # the byte-identical fallback both need the main tree, and a guessed main is
  # the HIGH 4 defect.
  if resolve_main; then list="$main/.worktreeinclude"
    # Same rule as copy mode: a symlinked list would echo another file's lines.
    [ -L "$list" ] && { say "REFUSED to read $list: it is a symlink; scrubbing from the manifest only"; list=/nonexistent; }
  else main=/nonexistent; list=/nonexistent; say "no recorded main tree (run --install); scrubbing from the manifest only"
  fi
  # The MANIFEST is what was copied; the list is a fallback for worktrees made
  # before it existed. Either alone missed copies (codex challenge HIGH 2): the
  # list can change after the copy, and a copy that later stopped being ignored
  # was spared as "not gitignored" while scrub exited 0 over it.
  # And the list at the PINNED ref: the live list is whatever branch main has
  # checked out, which can drop an entry and hide an old copy from a worktree
  # that predates the manifest (codex challenge r4).
  # The COMMIT recorded at install, not the ref name, which moves on every fetch
  # (deep-review r4).
  _pinref=$(sed -n 's/^commit=//p' "$common/lettuce/worktree-local-config.pin" 2>/dev/null)
  _rlist="$wt_gd/worktree-local-config.reviewed-list.$$"
  { [ -n "$_pinref" ] && MSYS2_ARG_CONV_EXCL="$_pinref:" wt_git show "$_pinref:.worktreeinclude" > "$_rlist" 2>/dev/null; } || : > "$_rlist"
  n=0; survived=0
  cands=$( { manifest_paths; [ -f "$list" ] && list_paths "$list"; [ -s "$_rlist" ] && list_paths "$_rlist"; } | awk 'length($0) && !seen[$0]++')
  # A worktree from before the manifest was filled from a list the 1.0 parser
  # read more loosely. An entry today's parser refuses may name a copy nothing
  # here can see, so it is not scrub's to wave through (codex challenge r5).
  # 2.0 writes a manifest for EVERY worktree it creates, even an empty one, so no
  # manifest means a worktree made before 2.0 or without the hook. What 1.0
  # copied there cannot be listed from anything that survives: the live list and
  # the pinned one can both have dropped the entry. Scrub cleans what it can see
  # and then STOPS, every time, for a human to confirm (codex challenge r5-r6:
  # each narrower completeness rule was found incomplete in turn).
  if [ ! -f "$manifest" ]; then
    say "NOT confirmed clean: this worktree predates the manifest, so what 1.0 copied into it cannot be listed completely. Check it for gitignored secrets by hand before removing it."
    survived=$((survived + 1))
  fi
  rm -f -- "$_rlist"
  for f in $cands; do
    if ! safe_parent "$wt_top" "$f" 0; then
      # Never delete through a link. Nothing is there to worry about unless a file
      # is reachable through it; if one is, a human decides, and teardown stops.
      if [ -e "$wt_top/$f" ] || [ -L "$wt_top/$f" ]; then
        say "REFUSED to follow $f: a parent directory is a symlink or junction, or leaves the worktree — check it by hand"
        survived=$((survived + 1))
      fi
      continue
    fi
    [ -f "$wt_top/$f" ] || [ -L "$wt_top/$f" ] || continue
    # This hook never copies a gate marker, so it never deletes one either: a
    # list naming one would otherwise delete a session's evidence (codex r3).
    if is_gate_marker "$f"; then
      # Never deleted, and never silently left either: teardown stops so a human
      # decides what that session's evidence should become (codex challenge r4).
      say "NOT scrubbed, a human must decide: $f is a gate marker"; survived=$((survived + 1)); continue
    fi
    # A tracked file is committed content, never a copy (#417 r1).
    if wt_git ls-files --error-unmatch -- "$f" >/dev/null 2>&1; then
      if in_manifest "$f"; then
        # A copy was made here and the path is now TRACKED: the secret may have
        # been committed. Nothing to delete, and nothing to wave through either.
        say "NOT scrubbed, a human must decide: $f was copied here and is now TRACKED — check whether the secret was committed"
        survived=$((survived + 1)); continue
      fi
      say "not scrubbed, it is TRACKED in this worktree: $f"; continue
    fi
    why=
    if is_recorded_copy "$wt_top" "$f"; then why=manifest
    elif [ ! -f "$manifest" ] && [ ! -L "$main/$f" ] && safe_parent "$main" "$f" 0 \
         && [ -f "$main/$f" ] && cmp -s -- "$main/$f" "$wt_top/$f"; then
      # Without a manifest, NOTHING is deleted: the live list and the main tree's
      # content are both branch-controlled, so a branch in main could name and
      # match a developer's file and have it destroyed (codex challenge r5, r7).
      # A likely copy is reported for a human, and teardown stops.
      say "NOT scrubbed, a human must decide: $f is byte-identical to the main tree's original (a likely 1.0 copy); delete it by hand if it is"
      survived=$((survived + 1)); continue
    elif in_manifest "$f"; then
      # A copy WAS made here, and this file is neither that copy nor the original
      # nor ignored: an edited secret, or the developer's own file written after
      # the copy was parked. Deleting could destroy work; keeping could keep a
      # secret. A human decides, and teardown stops (deep-review r1).
      # Decided BEFORE the ignored rule: an ignored file here is just as likely
      # the developer's own (codex challenge r3: the ignored rule used to win).
      say "NOT scrubbed, a human must decide: $f is at a path a copy was made to, but it has changed since"
      survived=$((survived + 1)); continue
    elif [ ! -f "$manifest" ]; then
      # A worktree from before the manifest: a listed file that is not the
      # original may be a copy whose original has since rotated, or the
      # developer's own edit, ignored or not. It cannot be told apart, so a human
      # decides (codex r3; codex-review r3: an ignored one used to be deleted).
      say "NOT scrubbed, a human must decide: $f is listed and untracked but differs from the original, and this worktree predates the manifest"
      survived=$((survived + 1)); continue
    else
      # With a manifest, every copy this hook made is IN it. A listed file that is
      # not recorded and not the original was never copied here: the developer's
      # own (ignored or not). The old "delete anything ignored" rule would have
      # destroyed it, so it is gone (codex-review r3).
      say "not scrubbed, it is not a recorded copy and differs from the original: $f"; continue
    fi
    # A failed delete must NOT read as success (#417 round 3).
    if rm -f -- "$wt_top/$f" && [ ! -e "$wt_top/$f" ] && [ ! -L "$wt_top/$f" ]; then
      n=$((n + 1)); say "scrubbed $f ($why)"
      # Pruned now, not only when everything is clean: a scrub that stops on a
      # survivor would otherwise keep claiming this path (codex-review r7).
      if [ -f "$manifest" ]; then
        (umask 077 && awk -v p="$f" '{ i = index($0, " "); if (substr($0, i + 1) != p) print }' "$manifest" > "$manifest.$$") && mv -f -- "$manifest.$$" "$manifest" \
          || { rm -f -- "$manifest.$$"; say "WARNING: could not prune the manifest entry for $f"; }
      fi
    else
      survived=$((survived + 1)); say "NOT scrubbed, the delete failed: $f"
    fi
  done
  if [ -e "$parked" ]; then
    rm -rf -- "$parked"
    if [ -e "$parked" ]; then survived=$((survived + 1)); say "NOT scrubbed: the parked copies in $parked"; else say "scrubbed the parked copies"; fi
  fi
  say "scrubbed $n file(s) from $wt_top"
  [ "$survived" -eq 0 ] || { say "FAILED: $survived copy(ies) survived — do NOT remove this worktree until they are gone"; exit 1; }
  # A manifest left behind claims copies after they are gone; a later file at a
  # recorded path could be taken for one (codex-review r6). EMPTIED, not deleted:
  # its absence means "predates the manifest", so deleting it made a second scrub
  # of a clean worktree fail (deep-review r5).
  if [ -f "$manifest" ]; then
    : > "$manifest" 2>/dev/null
    if [ -s "$manifest" ]; then say "FAILED: could not empty $manifest after scrubbing; empty it by hand"; exit 1; fi
  fi
  exit 0
fi

# ── post-checkout mode: git passes <prev-head> <new-head> <branch-flag> ─────────
top=$(git rev-parse --show-toplevel 2>/dev/null) || exit 0
top=$(absdir "$top") || exit 0
common=$(common_dir "$top") || exit 0

# The pinned-path check. The trusted script refuses to run from anywhere but its
# pinned location, so a clone still wired with the #417 wrapper — which runs this
# file out of the checked-out tree — is told so instead of silently working. (A
# MALICIOUS branch copy will not carry this check; the fix for that is the
# wrapper, and this is what makes an un-migrated clone visible.)
self=$(absdir "$(dirname -- "$0")")/$(basename -- "$0")
pin=$(absdir "$common/lettuce" 2>/dev/null)/worktree-local-config.sh
if [ "$self" != "$pin" ]; then
  say "REFUSED: running from $self, not the pinned copy $common/$PIN_REL. A post-checkout that runs this script out of a working tree executes whatever the checked-out branch ships. Re-install from the main tree's ROOT, running the REVIEWED script rather than the tree's: s=\$(git show refs/remotes/origin/main:./$SCRIPT_REL) && printf '%s\\n' \"\$s\" | /bin/sh -s -- --install refs/remotes/origin/main"
  exit 0
fi

gitdir=$(own_gitdir "$top") || exit 0
[ "$gitdir" = "$common" ] && exit 0     # the main tree, or a fresh clone: no copies
manifest="$gitdir/worktree-local-config.manifest"
OIDREPO=$top
parked="$gitdir/worktree-local-config.parked"

# Copy mode is a null previous HEAD AND no manifest. `git worktree add` passes
# 0000… (measured; `--no-checkout` never fires the hook), but so does a switch
# AWAY from an orphan branch, in a worktree that may already hold copies. With a
# manifest there, that switch is a later checkout like any other, and its copies
# are re-checked (deep-review r6, codex challenge r8: copy mode skipped parking).
if { [ "${1:-}" != "$NULL_SHA" ] && [ "${1:-}" != "$NULL_SHA256" ]; } || [ -e "$manifest" ] || [ -L "$manifest" ]; then
  # ── any later checkout: re-check every copy against THIS branch's ignores ──────
  # Codex challenge HIGH 1: the copy was checked against the branch it was made
  # on, and nothing looked again, so a switch to a branch that does not ignore it
  # left the secret untracked and committable.
  if [ -L "$manifest" ] || { [ -e "$manifest" ] && { [ ! -f "$manifest" ] || [ ! -r "$manifest" ]; }; }; then
    # A checkout cannot be failed from here, so this is loud instead: the copies
    # this worktree holds cannot be re-checked against the new branch (deep-review r3).
    say "WARNING: $manifest is not a readable regular file, so the copies in this worktree were NOT re-checked against this branch's ignores; one may now be committable. Run --scrub with the pinned copy."
    exit 0
  fi
  [ -f "$manifest" ] || exit 0
  if ! manifest_valid; then
    say "WARNING: $manifest has a malformed line, so the copies in this worktree were NOT re-checked against this branch's ignores; one may now be committable. Run --scrub with the pinned copy."
    exit 0
  fi
  for f in $(manifest_paths); do
    safe_parent "$top" "$f" 0 || { say "WARNING: $f sits under a symlink or junction; not touched"; continue; }
    top_git ls-files --error-unmatch -- "$f" >/dev/null 2>&1 && continue
    if [ -f "$top/$f" ] || [ -L "$top/$f" ]; then
      top_git check-ignore -q -- "$f" && continue
      if ! is_recorded_copy "$top" "$f"; then
        say "WARNING: $f is NOT gitignored on this branch and is UNTRACKED — it can be committed. It is not the copy this hook made (it changed since), so it was not moved; deal with it by hand"
        continue
      fi
      if [ -e "$parked/$f" ] || [ -L "$parked/$f" ]; then
        # Never over the parked file, and never left committable either: parked
        # BESIDE it, under a name no restore reads (deep-review r7). Scrub removes
        # the whole parked directory.
        _pu="$parked/$f.$$.$(date +%s 2>/dev/null)"
        if mv -f -- "$top/$f" "$_pu"; then
          say "PARKED $f beside an existing parked copy, as $(basename -- "$_pu"): it is not gitignored on this branch, so it could be committed. The existing parked copy is the one a later checkout restores."
        else
          say "WARNING: could not park $f — it is UNTRACKED and NOT gitignored on this branch, so it can be committed"
        fi
        continue
      fi
      if (umask 077 && mkdir -p "$(dirname -- "$parked/$f")") && mv -f -- "$top/$f" "$parked/$f"; then
        say "PARKED $f in this worktree's git dir: it is not gitignored on this branch, so it could be committed (restored when a checkout makes it ignored again)"
      else
        say "WARNING: could not park $f — it is UNTRACKED and NOT gitignored on this branch, so it can be committed"
      fi
    elif [ -f "$parked/$f" ] && top_git check-ignore -q -- "$f" && safe_parent "$top" "$f" 1; then
      # The link check for BOTH park and restore is the loop's first line; the
      # create=1 walk here only makes missing parents, one real level at a time.
      mv -f -- "$parked/$f" "$top/$f" && say "restored $f from the parked copy"
    elif [ ! -e "$parked/$f" ] && [ ! -L "$parked/$f" ] && top_git check-ignore -q -- "$f" \
         && [ -n "$(top_git ls-tree --name-only "${1:-}" -- "$f" 2>/dev/null)" ] \
         && resolve_main && [ -f "$main/$f" ] && [ ! -L "$main/$f" ] && safe_parent "$main" "$f" 0 \
         && _mo=$(file_oid "$main/$f") && [ -n "$_mo" ] && grep -qxF -- "$_mo $f" "$manifest" \
         && safe_parent "$top" "$f" 1; then
      # Gone, not parked, ignored again, and the commit just LEFT tracked it: that
      # branch overwrote the copy and this switch removed it (codex-review r9). A
      # copy the developer deleted by hand is not the checkout's doing and stays
      # deleted (case 2). Put back only
      # the RECORDED bytes, still the main tree's, never whatever main holds now.
      _tmp="$gitdir/worktree-local-config.$$.tmp"
      if cp -p -- "$main/$f" "$_tmp" && mv -f -- "$_tmp" "$top/$f"; then
        say "restored $f: a checkout of a branch that tracked it had removed the copy"
      else
        rm -f -- "$_tmp"
      fi
    fi
  done
  exit 0
fi

warn_hookspath "$top"
# The manifest exists for EVERY worktree 2.0 creates, empty if nothing is copied,
# so that its absence reliably means "made before 2.0" (see --scrub).
# But a null previous HEAD is not only a new worktree: a switch AWAY from an
# orphan branch passes it too (measured), in a worktree that may hold 1.0 copies.
# An empty manifest there would tell scrub "nothing was copied" (deep-review r5).
# A worktree that `git worktree add` just checked out holds no untracked file at
# all, and one with none cannot hold an unrecorded copy, so that is the test. A
# failed listing counts as "not fresh".
# (No manifest exists here: copy mode requires that.)
_u=$(top_git ls-files --others --directory 2>/dev/null) || _u=error
# `ls-files --others` does not look inside a tracked gitlink, so a submodule
# directory with anything in it counts as untracked content too (codex challenge
# r8). A fresh worktree leaves every submodule directory empty. A quoted
# (unusual) gitlink name cannot be checked, so it counts as not fresh.
if [ -z "$_u" ]; then
  # git's own exit status, not the pipeline's: a failed listing is not fresh.
  if _ls=$(top_git ls-files -s 2>/dev/null); then
    _gl=$(printf '%s\n' "$_ls" | awk -F '\t' '{ split($1, a, " "); if (a[1] == "160000") print $2 }') || _gl=error
  else
    _gl=error
  fi
  _ifs=$IFS; IFS=$NL
  for _g in $_gl; do
    case "$_g" in '"'*|error) _u=gitlink; break ;; esac
    [ -n "$(ls -A -- "$top/$_g" 2>/dev/null)" ] && { _u=gitlink; break; }
  done
  IFS=$_ifs
fi
if [ -n "$_u" ]; then
  say "NOT copied: this worktree already holds untracked files and has no manifest, so it predates 2.0; copying now would mix recorded and unrecorded copies. --scrub will ask for a hand check."
  exit 0
fi
# The pin never updates itself, by design. Say so when the reviewed ref now
# carries a different script, so a later security fix is not silently missed
# (deep-review r1: the .pin record was written and never read).
_pinblob=$(sed -n 's/^blob=//p' "$common/lettuce/worktree-local-config.pin" 2>/dev/null)
# Against the ref that was PINNED (a tag or release branch stays quiet while it
# does not move); origin/HEAD, else origin/main, only when none was recorded.
_pinref=$(sed -n 's/^ref=//p' "$common/lettuce/worktree-local-config.pin" 2>/dev/null)
# A pin by COMMIT id never moves, so it would always match itself and the NOTE
# could never fire; the remote refs are checked instead (deep-review r9).
case "$_pinref" in refs/*) ;; *) _pinref= ;; esac
for _r in ${_pinref:+"$_pinref"} refs/remotes/origin/HEAD refs/remotes/origin/main; do
  # Commit id first: Git Bash (MSYS) rewrites a `refs/...:.claude/...` argument as
  # a path list, so the one-step lookup failed on Windows and the NOTE never fired.
  _c=$(top_git rev-parse -q --verify "$_r^{commit}" 2>/dev/null) || continue
  _cur=$(MSYS2_ARG_CONV_EXCL="$_c:" top_git rev-parse -q --verify "$_c:$SCRIPT_REL" 2>/dev/null) || continue
  [ -n "$_pinblob" ] && [ "$_cur" != "$_pinblob" ] && say "NOTE: the pinned script (blob $_pinblob) differs from ${_r#refs/remotes/}'s ($_cur), the ref it was pinned from or origin's. Review that change, then re-install from the main tree."
  break
done
# Before the manifest: with none, this worktree can still be filled later, once
# main is recorded (codex-review r9: a manifest written first turned every later
# run into a re-check, so a passing failure here was permanent).
resolve_main || { say "no recorded main tree, so nothing copied. Re-run --install from the main tree, then, in this worktree: /bin/sh \"$common/$PIN_REL\" $NULL_SHA HEAD 1"; exit 0; }
# Owner-only: its object ids let a local reader test guesses at a secret's
# content offline (deep-review r6).
(umask 077 && : > "$manifest") || exit 0
list="$main/.worktreeinclude"
[ -f "$list" ] || exit 0
# Not a symlink: `-f` follows one, and the list's lines are echoed in warnings, so
# a branch committing `.worktreeinclude -> .git/config` (or an SSH key) would
# print that file into the terminal and any agent transcript (codex r2).
[ -L "$list" ] && { say "REFUSED: $list is a symlink; the list must be a regular file"; exit 0; }

copied=0; missing=0
for f in $(list_paths "$list"); do
  if is_gate_marker "$f"; then
    say "REFUSED: $f is a gate marker — per-session evidence is never copied into a worktree"; continue
  fi
  # Order matters: the gitignore test comes BEFORE "already present", because a
  # TRACKED file is always already present in a new worktree — checking presence
  # first skipped a misconfigured list entry silently instead of saying so.
  if ! safe_parent "$main" "$f" 0; then
    say "NOT copied: $f crosses a symlink or junction in the main tree"; continue
  fi
  # The source's own final component too: `-f` and `cp` both follow a symlink,
  # which would copy a file from outside the main tree (codex challenge r3).
  if [ -L "$main/$f" ]; then
    say "NOT copied: $f is a symlink in the main tree"; continue
  fi
  if [ ! -f "$main/$f" ]; then
    say "not in the main tree, so not copied: $f"; missing=$((missing + 1)); continue
  fi
  if ! main_git check-ignore -q -- "$f"; then
    say "not gitignored in the main tree, so not copied: $f"; continue
  fi
  # Every parent must be a real directory inside this worktree. The branch being
  # checked out controls what is there, so `apps` can be a committed symlink or a
  # junction pointing anywhere (codex challenge HIGH 3). Checked BEFORE git's own
  # check-ignore, which on Linux also refuses a path "beyond a symbolic link" but
  # says only "not gitignored", naming the wrong reason, and which is not ours to
  # rely on for a Windows junction.
  if ! safe_parent "$top" "$f" 0; then
    say "NOT copied: a parent directory of $f is a symlink or junction, or leaves this worktree"; continue
  fi
  # AND ignored in the DESTINATION (#417 round 1). The new worktree may be on a
  # branch whose .gitignore does not cover this path; a secret copied there shows
  # up as UNTRACKED and one `git add -A` from committed. Ignored in both, or not
  # copied at all.
  if ! top_git check-ignore -q -- "$f"; then
    say "NOT copied: $f is not gitignored on this worktree's branch, so it could be committed"; continue
  fi
  # Never overwrite — and a DANGLING symlink counts as present: `[ -e ]` is false
  # for one, so the first version would have written THROUGH it (#417 round 2).
  { [ -e "$top/$f" ] || [ -L "$top/$f" ]; } && continue
  # Make the missing parents one level at a time, re-checking each, so nothing is
  # created through a link that appeared since the check above.
  if ! safe_parent "$top" "$f" 1; then
    say "NOT copied: could not create a real parent directory for $f inside this worktree"; continue
  fi
  # Copy to a temporary name in THIS WORKTREE'S GIT DIR, then rename into place
  # (#417 rounds 2-3): a half-written file never sits at the real path, and a
  # killed copy never leaves `.env.local.<suffix>` beside it, which an exact
  # `.env.local` ignore rule does not match.
  _tmp="$gitdir/worktree-local-config.$$.tmp"
  # The MANIFEST entry is written BEFORE the rename, and a failed append fails the
  # copy: a copy that reached the tree unrecorded is never parked or scrubbed by
  # manifest (codex-review r1). An entry whose rename then fails names a file that
  # is not there, which parking and scrub both skip.
  if cp -p -- "$main/$f" "$_tmp" && _oid=$(file_oid "$_tmp") && [ -n "$_oid" ] \
     && printf '%s %s\n' "$_oid" "$f" >> "$manifest" && mv -f -- "$_tmp" "$top/$f"; then
    copied=$((copied + 1)); say "copied $f"
  else
    rm -f -- "$_tmp"
    # An entry whose copy never landed is removed again: a developer's own file
    # later written at that path with the same bytes would otherwise be taken for
    # the copy (codex-review r5).
    # ...unless the file DID land (a cross-filesystem mv copies, then fails on
    # cleanup): then it is a copy, and it stays recorded (codex challenge r7).
    if [ -e "$top/$f" ] || [ -L "$top/$f" ]; then
      say "mv reported a failure, but $f is in place; it is recorded as a copy"
    else
      if [ -n "${_oid:-}" ] && [ -f "$manifest" ]; then
        if ! { (umask 077 && awk -v e="$_oid $f" '$0 == e && !d { d = 1; next } { print }' "$manifest" > "$manifest.$$") && mv -f -- "$manifest.$$" "$manifest"; }; then
          rm -f -- "$manifest.$$"
          say "WARNING: could not remove the manifest entry for $f, which was not copied; a later file at that path with the original's exact bytes would be taken for a copy"
        fi
      fi
      say "could not copy $f (nothing left behind). A later checkout does not retry; to fill it, remove this worktree and add it again."
    fi
  fi
  _oid=
done
[ "$copied" -gt 0 ] && say "copied $copied local file(s) into this worktree from $main (contents not read)"
exit 0
