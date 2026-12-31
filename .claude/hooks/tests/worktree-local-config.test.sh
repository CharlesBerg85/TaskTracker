#!/usr/bin/env bash
# Tests for worktree-local-config.sh (#416) — the git post-checkout hook that
# copies `.worktreeinclude`-listed gitignored files into a NEW worktree.
#
# Every case builds a throwaway repo, installs the hook the documented way
# (.git/hooks/post-checkout calling the script), and drives REAL git: the
# behaviour under test is git's, and a simulated payload would test a guess.
# File contents are compared with `cmp`, never printed — the secret-never-appears
# case below holds the suite itself to the hook's own contract.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
# WLC_HOOK lets the mutation battery point the suite at a deliberately broken copy.
HOOK="${WLC_HOOK:-$HERE/../worktree-local-config.sh}"
PASS=0; FAIL=0
ok()  { PASS=$((PASS + 1)); }
bad() { FAIL=$((FAIL + 1)); echo "FAIL: $*"; }
has()   { grep -q -- "$1" "$2" && ok || bad "$3"; }
hasnt() { grep -q -- "$1" "$2" && bad "$3" || ok; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
# The developer's own global and system git config never reach these repos: a
# global core.hooksPath would be where every install below wires, i.e. the
# machine's real hooks directory (deep-review r7).
: > "$TMP/global.gitconfig"
GIT_CONFIG_GLOBAL="$TMP/global.gitconfig"; GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM
SECRET="sk-TEST-DO-NOT-PRINT-7f3a"
G() { git -c user.name=t -c user.email=t@t -c init.defaultBranch=main -c core.autocrlf=false "$@"; }

# mk_repo <dir> : a repo with .env.local gitignored, a tracked file, the script
# committed, and the hook installed EXACTLY AS DOCUMENTED — by the script's own
# `--install`, run from the main tree, which pins a copy under the common git dir
# and writes the wrapper into <common>/hooks/post-checkout. (Round 1 of #417 found
# the suite had installed the hook some other way, so the documented install was
# never exercised.) The first commit, tagged `pre`, predates the script.
# WLC_WRAPPER lets the mutation battery substitute a broken wrapper — the #417
# form that ran the script out of the checked-out tree.
# WLC_INIT_SEP makes the next mk_repo a `--separate-git-dir` clone.
WRAPPER='if [ -f "$(git rev-parse --git-common-dir)/lettuce/worktree-local-config.sh" ]; then /bin/sh "$(git rev-parse --git-common-dir)/lettuce/worktree-local-config.sh" "$@"; fi'
OLD_WRAPPER='if [ -f .claude/hooks/worktree-local-config.sh ]; then sh .claude/hooks/worktree-local-config.sh "$@"; fi'
mk_repo() {
  mkdir -p "$1" && cd "$1" || exit 1
  if [ -n "${WLC_INIT_SEP:-}" ]; then G init -q --separate-git-dir="$WLC_INIT_SEP" .; else G init -q ${WLC_INIT_FMT:+--object-format=$WLC_INIT_FMT} .; fi
  printf '.env.local\napps/web/.env.local\nsp ace/.env.local\nnode_modules/\n' > .gitignore
  printf 'tracked\n' > tracked.txt
  G add .gitignore tracked.txt && G commit -q -m init && G tag pre
  mkdir -p .claude/hooks && cp "$HOOK" .claude/hooks/worktree-local-config.sh
  G add .claude/hooks/worktree-local-config.sh && G commit -q -m hook
  # The DOCUMENTED form: the reviewed blob out of the object store, never the file
  # in the working tree (deep-review r1: the suite had used the form the header
  # calls wrong).
  { s=$(git show refs/heads/main:./.claude/hooks/worktree-local-config.sh) && printf '%s\n' "$s" | /bin/sh -s -- --install refs/heads/main; } > "$1.install" 2>&1 \
    || printf '%s\n' "$1" >> "$TMP/mk_repo.failed"   # checked at the end: a case built on a failed install proves nothing
  if [ -n "${WLC_WRAPPER:-}" ]; then
    printf '#!/bin/sh\n%s\n' "$WLC_WRAPPER" > "$(git rev-parse --git-common-dir)/hooks/post-checkout"
  fi
  printf 'KEY=%s\n' "$SECRET" > .env.local
  mkdir -p apps/web "sp ace" && printf 'WEB=%s\n' "$SECRET" > apps/web/.env.local
  printf 'SPACE=%s\n' "$SECRET" > "sp ace/.env.local"
  cd - >/dev/null || exit 1
}
# The pinned copy of repo <dir> — what the installed wrapper runs.
PIN() { printf '%s/lettuce/worktree-local-config.sh' "$(cd "$1" && git rev-parse --path-format=absolute --git-common-dir)"; }
# LSO: a PATH directory whose `git` answers `ls-files --others` with nothing and
# hands every other call to the real git. Copy mode refuses a worktree that
# already holds untracked files (round 11), so a case that PLANTS a file before
# running copy mode, to test what copy mode does about it, runs with LSO first
# on PATH. Each such case asserts the refusal did not fire, so a stub that failed
# to resolve cannot pass as a test of the guard (the stub-resolution lesson).
LSO="$TMP/lso"; mkdir -p "$LSO"; REALGIT=$(command -v git)
printf '#!/bin/sh\nfor a in "$@"; do [ "$a" = --others ] && exit 0; done\nexec "%s" "$@"\n' "$REALGIT" > "$LSO/git"; chmod +x "$LSO/git"
# mklink_dir <target> <link>: a directory link — a symlink where the platform
# makes one, else a Windows junction (Git Bash's `ln -s` silently COPIES; measured
# 2026-09-26: a junction reads as `test -L` true there, and `pwd -P` resolves it).
mklink_dir() {
  ln -s "$1" "$2" 2>/dev/null
  [ -L "$2" ] && return 0
  rm -rf "$2"
  # MSYS_NO_PATHCONV + `/c` (not `//c`): with conversion on, MSYS rewrites `/J`
  # into a path and mklink fails (measured — case 29 skipped on Windows until
  # this line was fixed).
  command -v cygpath >/dev/null 2>&1 && MSYS_NO_PATHCONV=1 cmd /c mklink /J "$(cygpath -w "$2")" "$(cygpath -w "$1")" </dev/null >/dev/null 2>&1
  [ -L "$2" ]
}

# On WINDOWS a junction must be makeable: the Windows CI job exists for the
# junction and drive-path cases, and each would otherwise turn into a quiet SKIP
# and leave the job green with none of them run (deep-review r4).
if command -v cygpath >/dev/null 2>&1; then
  mkdir -p "$TMP/jprobe-target"
  mklink_dir "$TMP/jprobe-target" "$TMP/jprobe" && ok || bad "Windows: mklink /J failed, so every junction case below would SKIP — fix the helper, do not accept the skips"
fi

# ── (1) the core case: `git worktree add` gets the listed files, byte-identical ──
R="$TMP/r1"; mk_repo "$R"
printf '.env.local\napps/web/.env.local\nsp ace/.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w1 -b w1 ) > "$TMP/o1" 2>&1
cmp -s "$R/.env.local" "$TMP/w1/.env.local" && ok || bad "(1) root .env.local was not copied into the new worktree"
cmp -s "$R/apps/web/.env.local" "$TMP/w1/apps/web/.env.local" && ok || bad "(1) nested apps/web/.env.local was not copied"
cmp -s "$R/sp ace/.env.local" "$TMP/w1/sp ace/.env.local" && ok || bad "(1) a path containing a space was not copied"
has "copied 3 local file(s)" "$TMP/o1" "(1) the summary did not report 3 copies"
# The contract the whole design rests on: the secret never reaches the output.
hasnt "$SECRET" "$TMP/o1" "(1) a copied file's CONTENTS appeared in the hook output"
# The copy is still gitignored in the new worktree — it must not show up as a change.
[ -z "$(cd "$TMP/w1" && git status --porcelain)" ] && ok || bad "(1) the copied files show up in git status of the new worktree"

# ── (2) an ordinary branch switch is NOT a new worktree: nothing copied ──────────
( cd "$TMP/w1" && rm -f .env.local && G checkout -q -b other ) > "$TMP/o2" 2>&1
[ ! -e "$TMP/w1/.env.local" ] && ok || bad "(2) a plain checkout re-copied a file (only a NEW worktree may)"
hasnt "copied" "$TMP/o2" "(2) a plain checkout ran the copy"

# ── (3) never overwrite what a worktree already has ──────────────────────────────
R="$TMP/r3"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q --no-checkout ../w3 -b w3 ) >/dev/null 2>&1
printf 'LOCAL-EDIT\n' > "$TMP/w3/.env.local"
( cd "$TMP/w3" && G reset -q --hard && G checkout -q w3 ) >/dev/null 2>&1
# --no-checkout never fires the hook (measured); run the hook as git would for a new tree.
( cd "$TMP/w3" && PATH="$LSO:$PATH" sh "$(PIN "$R")" 0000000000000000000000000000000000000000 "$(git rev-parse HEAD)" 1 ) > "$TMP/o3" 2>&1
hasnt "already holds untracked files" "$TMP/o3" "(3) precondition: the LSO stub did not resolve, so copy mode never ran"
grep -q LOCAL-EDIT "$TMP/w3/.env.local" && ok || bad "(3) an existing file in the worktree was overwritten"

# ── (4) a tracked (not gitignored) file is never copied, even if listed ──────────
R="$TMP/r4"; mk_repo "$R"
printf 'tracked.txt\n.env.local\n' > "$R/.worktreeinclude"
printf 'LOCAL-CHANGE\n' > "$R/tracked.txt"
( cd "$R" && G worktree add -q ../w4 -b w4 ) > "$TMP/o4" 2>&1
grep -q '^tracked$' "$TMP/w4/tracked.txt" && ok || bad "(4) a TRACKED file was overwritten from the main tree's working copy"
has "not gitignored in the main tree" "$TMP/o4" "(4) skipping a tracked file was not reported"
cmp -s "$R/.env.local" "$TMP/w4/.env.local" && ok || bad "(4) the gitignored file beside it was not copied"

# ── (5) globs, negations and directories are SKIPPED, loudly; literals still copy ─
R="$TMP/r5"; mk_repo "$R"
printf '# comment\n\n**/.env.local\n!keep\nnode_modules/\napps/*/x\n.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w5 -b w5 ) > "$TMP/o5" 2>&1
has "skipping pattern '\*\*/.env.local'" "$TMP/o5" "(5) a ** glob was not reported as skipped"
has "skipping pattern '!keep'" "$TMP/o5" "(5) a negation was not reported as skipped"
has "skipping directory entry 'node_modules/'" "$TMP/o5" "(5) a directory entry was not reported as skipped"
has "skipping pattern 'apps/\*/x'" "$TMP/o5" "(5) a * glob was not reported as skipped"
[ ! -e "$TMP/w5/apps/web/.env.local" ] && ok || bad "(5) a glob line was expanded (this hook copies literal paths only)"
cmp -s "$R/.env.local" "$TMP/w5/.env.local" && ok || bad "(5) the literal line after the skipped ones was not copied"

# ── (6) a listed file missing from main: reported, and the checkout still succeeds ─
R="$TMP/r6"; mk_repo "$R"; printf 'apps/api/.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w6 -b w6 ) > "$TMP/o6" 2>&1; RC=$?
[ "$RC" = 0 ] && ok || bad "(6) a missing source file failed the worktree add (rc $RC) — the hook must never fail a checkout"
[ -f "$TMP/w6/tracked.txt" ] && ok || bad "(6) the worktree was not created"
has "not in the main tree, so not copied: apps/api/.env.local" "$TMP/o6" "(6) the missing file was not reported"

# ── (7) no .worktreeinclude: silent no-op ────────────────────────────────────────
R="$TMP/r7"; mk_repo "$R"
( cd "$R" && G worktree add -q ../w7 -b w7 ) > "$TMP/o7" 2>&1
[ ! -e "$TMP/w7/.env.local" ] && ok || bad "(7) a file was copied with no .worktreeinclude"
[ ! -s "$TMP/o7" ] && ok || bad "(7) the hook printed output with no list present"

# ── (8) a fresh clone passes the null SHA too, but IS a main tree: no-op ─────────
R="$TMP/r8"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
# COMMITTED, as it is in a real fork — an uncommitted list never reaches the clone,
# the hook exits at "no list", and this case would test nothing (it did, once).
( cd "$R" && G add .worktreeinclude && G commit -q -m list ) >/dev/null 2>&1
G clone -q "$R" "$TMP/c8" > "$TMP/o8" 2>&1
[ -f "$TMP/c8/.worktreeinclude" ] && ok || bad "(8) precondition: the clone has no .worktreeinclude, so this case cannot reach the filter"
# A clone has no hooks and no pin; install one the documented way (the default
# ref, origin/HEAD, which a clone has), then run it as git would.
( cd "$TMP/c8" && sh .claude/hooks/worktree-local-config.sh --install ) > "$TMP/o8i" 2>&1
has "pinned .* from refs/remotes/origin/HEAD" "$TMP/o8i" "(8) --install with no ref did not pin origin/HEAD"
( cd "$TMP/c8" && sh "$(PIN "$TMP/c8")" 0000000000000000000000000000000000000000 "$(git rev-parse HEAD)" 1 ) >> "$TMP/o8" 2>&1; RC=$?
[ "$RC" = 0 ] && ok || bad "(8) the hook failed in a fresh clone (rc $RC)"
[ ! -e "$TMP/c8/.env.local" ] && ok || bad "(8) a fresh clone copied files from itself"
# Without the "this IS the main tree" filter nothing is copied either (a clone
# copying from itself is a no-op), but every `git clone` would warn about each
# listed file — the observable difference, and what the mutation battery kills on.
[ ! -s "$TMP/o8" ] && ok || bad "(8) the hook printed warnings on a fresh clone"

# ── (9) a path escaping the tree is refused ──────────────────────────────────────
R="$TMP/r9"; mk_repo "$R"; printf '../outside\n.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w9 -b w9 ) > "$TMP/o9" 2>&1
has "skipping '../outside' — it leaves the tree" "$TMP/o9" "(9) a ../ path was not refused"

# ── (10) CRLF list (a .worktreeinclude written on Windows) still works ───────────
R="$TMP/r10"; mk_repo "$R"; printf '.env.local\r\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w10 -b w10 ) >/dev/null 2>&1
cmp -s "$R/.env.local" "$TMP/w10/.env.local" && ok || bad "(10) a CRLF .worktreeinclude line was not honoured"

# ── (11) --scrub deletes the copies from a worktree, and ONLY the listed files ────
R="$TMP/r1"
printf 'keep me\n' > "$TMP/w1/untouched.txt"
sh "$HOOK" --scrub "$TMP/w1" > "$TMP/o11" 2>&1; RC=$?
[ "$RC" = 0 ] && ok || bad "(11) --scrub exited $RC"
[ ! -e "$TMP/w1/apps/web/.env.local" ] && [ ! -e "$TMP/w1/sp ace/.env.local" ] && ok || bad "(11) --scrub left a listed file in the worktree"
[ -f "$TMP/w1/untouched.txt" ] && [ -f "$TMP/w1/tracked.txt" ] && ok || bad "(11) --scrub deleted a file that was not listed"
hasnt "$SECRET" "$TMP/o11" "(11) --scrub printed file contents"

# ── (12) --scrub REFUSES the main tree: the originals must never be deleted ──────
sh "$HOOK" --scrub "$R" > "$TMP/o12" 2>&1; RC=$?
[ "$RC" = 2 ] && ok || bad "(12) --scrub on the MAIN tree exited $RC (want 2, refused)"
[ -f "$R/.env.local" ] && [ -f "$R/apps/web/.env.local" ] && ok || bad "(12) --scrub deleted an ORIGINAL from the main tree"
has "REFUSED" "$TMP/o12" "(12) the refusal was not stated"
# Also refused when named through a subdirectory-free alternate spelling of main.
sh "$HOOK" --scrub "$R/." > /dev/null 2>&1; RC=$?
[ "$RC" = 2 ] && [ -f "$R/.env.local" ] && ok || bad "(12) --scrub on '$R/.' was not refused"

# ── (14) #417 r1: --scrub on a SUBDIRECTORY of the main tree is refused ──────────
# `<main>/apps` is not `<main>` by string, and the first version compared strings:
# it passed the refusal and deleted `<main>/apps/<listed path>`.
R="$TMP/r14"; mk_repo "$R"; printf '.env.local\nweb/.env.local\n' > "$R/.worktreeinclude"
printf 'ORIG\n' > "$R/apps/.env.local"
sh "$HOOK" --scrub "$R/apps" > "$TMP/o14" 2>&1; RC=$?
[ "$RC" = 2 ] && ok || bad "(14) --scrub on a subdirectory of the main tree exited $RC (want 2, refused)"
[ -f "$R/apps/.env.local" ] && [ -f "$R/apps/web/.env.local" ] && ok || bad "(14) --scrub on <main>/apps deleted an ORIGINAL"
has "REFUSED" "$TMP/o14" "(14) the subdirectory refusal was not stated"

# ── (15) #417 r1: --scrub on a subdirectory of a WORKTREE is refused, not re-rooted ─
R="$TMP/r15"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w15 -b w15 ) >/dev/null 2>&1
mkdir -p "$TMP/w15/apps"
sh "$HOOK" --scrub "$TMP/w15/apps" > "$TMP/o15" 2>&1; RC=$?
[ "$RC" = 2 ] && ok || bad "(15) --scrub on a worktree subdirectory exited $RC (want 2 — only a root is accepted)"
has "not a worktree root" "$TMP/o15" "(15) the non-root refusal was not stated"
[ -f "$TMP/w15/.env.local" ] && ok || bad "(15) a refused scrub still deleted the worktree's copy"

# ── (16) #417 r1: NOT copied where the destination branch does not ignore it ───────
# The main tree ignores .env.local; branch `leaky` does not. Copying there would
# leave the secret untracked and committable.
R="$TMP/r16"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G checkout -q -b leaky && printf 'node_modules/\n' > .gitignore && G commit -q -am "no env ignore" && G checkout -q - ) >/dev/null 2>&1
( cd "$R" && G worktree add -q ../w16 leaky ) > "$TMP/o16" 2>&1
[ ! -e "$TMP/w16/.env.local" ] && ok || bad "(16) a secret was copied onto a branch that does NOT gitignore it"
has "NOT copied: .env.local is not gitignored on this worktree's branch" "$TMP/o16" "(16) the unsafe-destination skip was not stated"
[ -z "$(cd "$TMP/w16" && git status --porcelain)" ] && ok || bad "(16) the new worktree has an untracked file"

# ── (17) #417 r1: --scrub never deletes a TRACKED file, even if listed ─────────────
R="$TMP/r17"; mk_repo "$R"; printf 'tracked.txt\n.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w17 -b w17 ) >/dev/null 2>&1
sh "$HOOK" --scrub "$TMP/w17" > "$TMP/o17" 2>&1
[ -f "$TMP/w17/tracked.txt" ] && ok || bad "(17) --scrub deleted a TRACKED file"
has "not scrubbed, it is TRACKED in this worktree: tracked.txt" "$TMP/o17" "(17) sparing the tracked file was not stated"
[ ! -e "$TMP/w17/.env.local" ] && ok || bad "(17) the gitignored copy beside it was not scrubbed"

# ── (19) #417 r1: --scrub spares a listed file that is untracked but NOT ignored ───
# Not ignored means it was never a copy this hook could have made — it is the
# developer's own new work in that worktree, e.g. a not-yet-added file.
R="$TMP/r19"; mk_repo "$R"; printf 'notes.txt\n.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w19 -b w19 ) >/dev/null 2>&1
printf 'my unsaved work\n' > "$TMP/w19/notes.txt"
sh "$HOOK" --scrub "$TMP/w19" > "$TMP/o19" 2>&1
[ -f "$TMP/w19/notes.txt" ] && ok || bad "(19) --scrub deleted an untracked, NOT-ignored file (the developer's own work)"
has "not scrubbed, it is not a recorded copy and differs from the original: notes.txt" "$TMP/o19" "(19) sparing the unignored file was not stated"

# ── (18) #417 r1 advisory: the documented wrapper tolerates a revision without the script ─
R="$TMP/r18"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w18 -b w18 pre ) > "$TMP/o18" 2>&1; RC=$?
[ "$RC" = 0 ] && ok || bad "(18) adding a worktree at a revision that predates the script exited $RC"
[ ! -e "$TMP/w18/.claude/hooks/worktree-local-config.sh" ] && ok || bad "(18) precondition: the old revision should not contain the script"
hasnt "No such file" "$TMP/o18" "(18) the wrapper errored on a revision without the script"
# 2026-09-27: the pinned wrapper never reads the tree, so (18) above now passes
# whatever its guard does. What that guard is FOR: a clone whose pin is missing
# (never installed, or removed) must not fail every checkout (deep-review r3).
R="$TMP/r18b"; mk_repo "$R"; rm -f "$(PIN "$R")"
( cd "$R" && G worktree add -q ../w18b -b w18b ) > "$TMP/o18b" 2>&1; RC=$?
[ "$RC" = 0 ] && [ -f "$TMP/w18b/tracked.txt" ] && ok || bad "(18) with the pinned copy missing, the wrapper failed the checkout (rc $RC)"
hasnt "No such file" "$TMP/o18b" "(18) the wrapper errored when the pinned copy was missing"

# ── (20) #417 r2: the wrapper must NOT end a SHARED hook ─────────────────────────
# husky hooks are often shared. A line AFTER the wrapper must still run — the r1
# wrapper ended in `exit 0` and silently killed it.
R="$TMP/r20"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
printf '#!/bin/sh\nf=neighbour\n%s\nprintf "%%s" "$f" > "%s/after-wrapper"\n' "${WLC_WRAPPER:-$WRAPPER}" "$TMP" > "$R/.git/hooks/post-checkout"
( cd "$R" && G worktree add -q ../w20 -b w20 ) >/dev/null 2>&1
[ -f "$TMP/after-wrapper" ] && ok || bad "(20) a line AFTER the wrapper never ran — the wrapper ended the shared hook"
[ "$(cat "$TMP/after-wrapper" 2>/dev/null)" = "neighbour" ] && ok || bad "(20) the wrapper clobbered a neighbouring line's variable"
cmp -s "$R/.env.local" "$TMP/w20/.env.local" && ok || bad "(20) the wrapper in a shared hook no longer copied the file"

# ── (21) #417 r2: a DANGLING symlink at the destination is not written through ────
R="$TMP/r21"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q --no-checkout ../w21 -b w21 && cd ../w21 && G reset -q --hard ) >/dev/null 2>&1
( cd "$TMP/w21" && ln -s "$TMP/w21-nowhere" .env.local ) 2>/dev/null
if [ -L "$TMP/w21/.env.local" ]; then
  ( cd "$TMP/w21" && PATH="$LSO:$PATH" sh "$(PIN "$R")" 0000000000000000000000000000000000000000 "$(git rev-parse HEAD)" 1 ) > "$TMP/o21" 2>&1
  hasnt "already holds untracked files" "$TMP/o21" "(21) precondition: the LSO stub did not resolve, so copy mode never ran"
  [ ! -e "$TMP/w21-nowhere" ] && ok || bad "(21) the copy wrote THROUGH a dangling symlink"
  [ -L "$TMP/w21/.env.local" ] && ok || bad "(21) the dangling symlink was replaced (never overwrite)"
else
  echo "SKIP (21): this platform created no symlink (Git Bash without symlink support) — CI runs it"
fi

# ── (22) #417 r2: a successful copy leaves no temporary file behind ─────────────
R="$TMP/r22"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w22 -b w22 ) >/dev/null 2>&1
cmp -s "$R/.env.local" "$TMP/w22/.env.local" && ok || bad "(22) the file was not copied"
[ -z "$(ls -a "$TMP/w22" | grep 'worktree-local-config\.')" ] && ok || bad "(22) a temporary copy was left beside the real file"
# #417 r3: the temporary lives in the worktree's git dir, never beside the file —
# and is gone after a successful copy.
GD22=$(cd "$TMP/w22" && git rev-parse --absolute-git-dir)
[ -d "$GD22" ] && [ -z "$(ls -a "$GD22" | grep 'worktree-local-config\.[0-9]*\.tmp')" ] && ok || bad "(22) a temporary copy was left in the worktree's git dir"

# ── (23) #417 r3: a FAILED scrub says so and exits non-zero ──────────────────────
# A stubbed rm that refuses stands in for a Windows file lock at teardown.
R="$TMP/r23"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w23 -b w23 ) >/dev/null 2>&1
NORM="$TMP/norm"; mkdir -p "$NORM"; printf '#!/bin/sh\necho "rm: Permission denied" >&2\nexit 1\n' > "$NORM/rm"; chmod +x "$NORM/rm"
PATH="$NORM:$PATH" rm -f "$TMP/w23/.env.local" 2>/dev/null; [ -f "$TMP/w23/.env.local" ] && ok || bad "(23) precondition: the rm stub did not shadow the real rm"
PATH="$NORM:$PATH" sh "$HOOK" --scrub "$TMP/w23" > "$TMP/o23" 2>&1; RC=$?
[ "$RC" != 0 ] && ok || bad "(23) --scrub exited 0 although the delete failed — a caller would remove the worktree with the secret still in it"
has "NOT scrubbed, the delete failed: .env.local" "$TMP/o23" "(23) the failed delete was not reported per file"
[ -f "$TMP/w23/.env.local" ] && ok || bad "(23) precondition: the file should have survived the failing rm"

# ── (24) #417 r3: a SHA-256 repository's 64-zero null ID also triggers the copy ──
R="$TMP/r24"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q --no-checkout ../w24 -b w24 && cd ../w24 && G reset -q --hard ) >/dev/null 2>&1
( cd "$TMP/w24" && sh "$(PIN "$R")" 0000000000000000000000000000000000000000000000000000000000000000 "$(git rev-parse HEAD)" 1 ) > "$TMP/o24" 2>&1
cmp -s "$R/.env.local" "$TMP/w24/.env.local" && ok || bad "(24) a SHA-256 null ID (64 zeros) did not trigger the copy"

# ══ 2026-09-26: LAA 1.4 codex challenge BLOCK + Marketplace hooksPath ══════════

# ── (25) CRITICAL: a branch shipping its own script must NOT execute on checkout ──
# The #417 wrapper ran `.claude/hooks/worktree-local-config.sh` out of the checked-
# out tree, so a pushed branch that replaced it ran on the next checkout. Branch
# `evil` does exactly that; its script creates a sentinel. Three checkouts reach
# it: a new worktree, a switch inside an existing worktree, and a switch in main.
R="$TMP/r25"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
S25="$TMP/PWNED-25"
( cd "$R" && G checkout -q -b evil && printf '#!/bin/sh\ntouch "%s"\n' "$S25" > .claude/hooks/worktree-local-config.sh \
  && G commit -q -am evil && G checkout -q main ) >/dev/null 2>&1; rm -f "$S25"
( cd "$R" && G worktree add -q ../w25 evil ) > "$TMP/o25" 2>&1
[ ! -e "$S25" ] && ok || bad "(25) CODE EXECUTION: 'git worktree add' of a branch ran that branch's script"
( cd "$R" && G worktree add -q ../w25b -b w25b ) >/dev/null 2>&1
( cd "$TMP/w25b" && G checkout -q evil 2>/dev/null || G checkout -q --detach evil ) >/dev/null 2>&1
[ ! -e "$S25" ] && ok || bad "(25) CODE EXECUTION: a branch switch inside a worktree ran the branch's script"
( cd "$R" && G checkout -q --detach evil && G checkout -q main ) >/dev/null 2>&1
[ ! -e "$S25" ] && ok || bad "(25) CODE EXECUTION: a branch switch in the main tree ran the branch's script"
cmp -s "$R/.env.local" "$TMP/w25/.env.local" && ok || bad "(25) the pinned copy did not run: the new worktree on 'evil' got no .env.local"
# CONTROL: the #417 wrapper DOES run it. Without this, a sentinel that never
# appears proves nothing about the fix — it could mean the attack never fired.
R="$TMP/r25c"; mk_repo "$R"
( cd "$R" && G checkout -q -b evil && printf '#!/bin/sh\ntouch "%s"\n' "$S25" > .claude/hooks/worktree-local-config.sh \
  && G commit -q -am evil && G checkout -q main ) >/dev/null 2>&1; rm -f "$S25"
printf '#!/bin/sh\n%s\n' "$OLD_WRAPPER" > "$R/.git/hooks/post-checkout"
( cd "$R" && G worktree add -q ../w25c evil ) >/dev/null 2>&1
[ -e "$S25" ] && ok || bad "(25) CONTROL: the #417 wrapper did not execute the branch's script — the case cannot see the attack"
rm -f "$S25"

# ── (26) a RELATIVE core.hooksPath is warned about; an absolute one is not ──────
# husky v9 writes `core.hooksPath .husky/_`, relative, into the SHARED config.
# The hooks dir is then read inside each worktree — the branch's own copy.
R="$TMP/r26"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && mkdir -p hk && printf '#!/bin/sh\n%s\n' "$WRAPPER" > hk/post-checkout && chmod +x hk/post-checkout \
  && G add hk/post-checkout && G update-index --chmod=+x hk/post-checkout && G commit -q -m hk && G config core.hooksPath hk ) >/dev/null 2>&1
( cd "$R" && G worktree add -q ../w26 -b w26 ) > "$TMP/o26" 2>&1
has "core.hooksPath is RELATIVE ('hk')" "$TMP/o26" "(26) a relative core.hooksPath was not warned about on worktree creation"
# codex r2: a warning cannot protect a checkout (the branch's own hook runs
# instead, and need not warn), so --install REFUSES to wire under it.
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o26i" 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(26) --install under a RELATIVE core.hooksPath exited $RC (want 3, refused)"
has "core.hooksPath is RELATIVE" "$TMP/o26i" "(26) --install did not name the relative core.hooksPath"
has "REFUSED: the pinned copy is installed, but no post-checkout was wired" "$TMP/o26i" "(26) the install refusal was not stated"
# A drive-relative Windows path (`C:hk`) is relative, not absolute (codex r2).
( cd "$R" && G config core.hooksPath 'C:hk' && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o26d" 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(26) --install under a drive-relative core.hooksPath 'C:hk' exited $RC (want 3)"
# Classified as RELATIVE, not merely caught later as in-tree by the resolver: the
# resolver would call it "outside" from a cwd outside the tree.
has "core.hooksPath is RELATIVE ('C:hk')" "$TMP/o26d" "(26) 'C:hk' was not classified as relative (drive-relative on Windows)"
# ABSOLUTE but INSIDE the main tree: its hooks are whatever main has checked out.
( cd "$R" && G config core.hooksPath "$R/hk" && G worktree add -q ../w26b -b w26b ) > "$TMP/o26b" 2>&1
hasnt "RELATIVE" "$TMP/o26b" "(26) an ABSOLUTE core.hooksPath was called relative"
has "is inside a working tree" "$TMP/o26b" "(26) a core.hooksPath inside the main tree was not warned about"
cmp -s "$R/.env.local" "$TMP/w26b/.env.local" && ok || bad "(26) the copy did not run under an absolute core.hooksPath"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(26) --install under a core.hooksPath INSIDE the main tree exited $RC (want 3)"
# ABSOLUTE and OUTSIDE every tree: install WIRES it (deep-review r1: it used to
# print the line and exit 0 with nothing installed).
mkdir -p "$TMP/hooks26"
( cd "$R" && G config core.hooksPath "$TMP/hooks26" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o26o" 2>&1; RC=$?
[ "$RC" = 0 ] && ok || bad "(26) --install under a core.hooksPath OUTSIDE every tree exited $RC (want 0)"
grep -qxF "$WRAPPER" "$TMP/hooks26/post-checkout" 2>/dev/null && [ -x "$TMP/hooks26/post-checkout" ] && ok || bad "(26) --install did not wire an executable post-checkout in the outside core.hooksPath"
( cd "$R" && G worktree add -q ../w26o -b w26o ) >/dev/null 2>&1
cmp -s "$R/.env.local" "$TMP/w26o/.env.local" && ok || bad "(26) the copy did not run through the outside core.hooksPath install"
# An OLD #417 line already in the outside hook is inspected and repaired too.
printf '#!/bin/sh\n%s\n' "$OLD_WRAPPER" > "$TMP/hooks26/post-checkout"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
[ "$RC" = 0 ] && ! grep -qxF "$OLD_WRAPPER" "$TMP/hooks26/post-checkout" && ok || bad "(26) an outside core.hooksPath's #417 line was not repaired (rc $RC)"
# Case-FOLDED: the same in-tree dir spelled in another case is still in-tree.
# Only meaningful where the other case IS the same directory (NTFS, APFS); on a
# case-sensitive filesystem it is a different, absent directory, correctly outside.
HK26=$R/hk; command -v cygpath >/dev/null 2>&1 && HK26=$(cygpath -m "$R/hk")
UPPER=$(printf '%s' "$HK26" | tr 'a-z' 'A-Z')
if [ -d "$UPPER" ]; then
  ( cd "$R" && G config core.hooksPath "$UPPER" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
  [ "$RC" = 3 ] && ok || bad "(26) an in-tree core.hooksPath spelled in UPPER case was not refused (rc $RC)"
else
  echo "SKIP (26 upper-case): case-sensitive filesystem — the other case is a different directory"
fi
( cd "$R" && G config --unset core.hooksPath ) >/dev/null 2>&1

# ── (27) HIGH 1: a later switch to a branch that does not ignore the copy parks it ─
R="$TMP/r27"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G checkout -q -b leaky && printf 'node_modules/\n' > .gitignore && G commit -q -am "no env ignore" && G checkout -q main ) >/dev/null 2>&1
( cd "$R" && G worktree add -q ../w27 -b w27 ) >/dev/null 2>&1
cmp -s "$R/.env.local" "$TMP/w27/.env.local" && ok || bad "(27) precondition: the copy was not made"
( cd "$TMP/w27" && G checkout -q leaky ) > "$TMP/o27" 2>&1
[ ! -e "$TMP/w27/.env.local" ] && ok || bad "(27) after switching to a branch that does NOT ignore it, the secret copy is still in the tree"
[ -z "$(cd "$TMP/w27" && git status --porcelain)" ] && ok || bad "(27) the worktree shows an untracked (committable) file after the switch"
has "PARKED .env.local" "$TMP/o27" "(27) parking was not stated"
hasnt "$SECRET" "$TMP/o27" "(27) parking printed file contents"
( cd "$TMP/w27" && G checkout -q w27 ) > "$TMP/o27b" 2>&1
cmp -s "$R/.env.local" "$TMP/w27/.env.local" && ok || bad "(27) switching back to an ignoring branch did not restore the parked copy"
has "restored .env.local" "$TMP/o27b" "(27) the restore was not stated"

# ── (28) HIGH 2: --scrub works from a MANIFEST of what was copied ───────────────
# A copy that is no longer ignored in its worktree was spared as "not gitignored"
# and scrub exited 0 over it; a list that changed after the copy hid the rest.
R="$TMP/r28"; mk_repo "$R"; printf '.env.local\napps/web/.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w28 -b w28 ) >/dev/null 2>&1
GD28=$(cd "$TMP/w28" && git rev-parse --absolute-git-dir)
[ -f "$GD28/worktree-local-config.manifest" ] && ok || bad "(28) no manifest was written in the worktree's git dir"
printf 'node_modules/\n' > "$TMP/w28/.gitignore"          # un-ignore it, uncommitted
printf '.env.local\n' > "$R/.worktreeinclude"              # the list forgets apps/web
# The main tree's ORIGINALS were rotated since, so the copies are byte-identical
# to nothing but what the manifest recorded: only the manifest can say they are
# copies (the battery's no-manifest-scrub mutant survived until this held).
printf 'ROTATED=1\n' >> "$R/.env.local"; printf 'ROTATED=1\n' >> "$R/apps/web/.env.local"
sh "$HOOK" --scrub "$TMP/w28" > "$TMP/o28" 2>&1; RC=$?
[ ! -e "$TMP/w28/.env.local" ] && ok || bad "(28) a recorded copy that is no longer ignored survived --scrub"
[ ! -e "$TMP/w28/apps/web/.env.local" ] && ok || bad "(28) a recorded copy the list no longer names survived --scrub"
[ "$RC" = 0 ] && ok || bad "(28) --scrub exited $RC after deleting every copy"
# EMPTIED, not deleted: its absence would read as "predates the manifest" (deep-review r5).
[ -f "$GD28/worktree-local-config.manifest" ] && [ ! -s "$GD28/worktree-local-config.manifest" ] && ok || bad "(28) a clean scrub did not leave an EMPTY manifest"
hasnt "$SECRET" "$TMP/o28" "(28) --scrub printed file contents"
# With NO list at all, the manifest still drives it.
R="$TMP/r28b"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w28b -b w28b ) >/dev/null 2>&1; rm -f "$R/.worktreeinclude"
sh "$HOOK" --scrub "$TMP/w28b" >/dev/null 2>&1; RC=$?
[ ! -e "$TMP/w28b/.env.local" ] && [ "$RC" = 0 ] && ok || bad "(28) with the list gone, --scrub did not delete the recorded copy (rc $RC)"
# A parked copy is a copy too.
R="$TMP/r28c"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G checkout -q -b leaky && printf 'node_modules/\n' > .gitignore && G commit -q -am x && G checkout -q main \
  && G worktree add -q ../w28c -b w28c && cd ../w28c && G checkout -q leaky ) >/dev/null 2>&1
GD28C=$(cd "$TMP/w28c" && git rev-parse --absolute-git-dir)
[ -e "$GD28C/worktree-local-config.parked/.env.local" ] && ok || bad "(28) precondition: nothing was parked"
sh "$HOOK" --scrub "$TMP/w28c" >/dev/null 2>&1; RC=$?
[ ! -e "$GD28C/worktree-local-config.parked" ] && [ "$RC" = 0 ] && ok || bad "(28) --scrub left the parked copy (rc $RC)"

# A copy EDITED since, and no longer ignored: neither provably the copy nor the
# developer's own work. Kept, and teardown stops (deep-review r1).
R="$TMP/r28d"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w28d -b w28d ) >/dev/null 2>&1
printf 'node_modules/\n' > "$TMP/w28d/.gitignore"; printf 'EDITED=1\n' >> "$TMP/w28d/.env.local"
sh "$HOOK" --scrub "$TMP/w28d" > "$TMP/o28d" 2>&1; RC=$?
[ "$RC" = 1 ] && [ -f "$TMP/w28d/.env.local" ] && ok || bad "(28) a changed, un-ignored file at a copied path was deleted or scrub exited $RC (want kept, 1)"
has "NOT scrubbed, a human must decide: .env.local" "$TMP/o28d" "(28) the undecidable file was not named"
# The reviewer's reproduction: park the copy, then the developer writes their OWN
# file at that path. Neither a later checkout nor scrub may treat it as the copy.
R="$TMP/r28e"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G checkout -q -b leaky && printf 'node_modules/\n' > .gitignore && G commit -q -am x && G checkout -q main \
  && G worktree add -q ../w28e -b w28e && cd ../w28e && G checkout -q leaky ) >/dev/null 2>&1
printf 'my own work\n' > "$TMP/w28e/.env.local"
( cd "$TMP/w28e" && G checkout -q -b leaky2 ) > "$TMP/o28e0" 2>&1
[ -f "$TMP/w28e/.env.local" ] && ok || bad "(28) a later checkout PARKED the developer's own file as if it were the copy"
has "It is not the copy this hook made" "$TMP/o28e0" "(28) the refusal to park a changed file was not stated"
sh "$HOOK" --scrub "$TMP/w28e" > "$TMP/o28e" 2>&1; RC=$?
grep -q 'my own work' "$TMP/w28e/.env.local" 2>/dev/null && ok || bad "(28) --scrub DELETED the developer's own file at a recorded path (the deep-review repro)"
[ "$RC" = 1 ] && ok || bad "(28) --scrub exited $RC over an undecidable file (want 1)"

# ── (29) HIGH 3: never write or delete through a symlink or junction ────────────
R="$TMP/r29"; mk_repo "$R"; printf 'apps/web/.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q --no-checkout ../w29 -b w29 && cd ../w29 && G reset -q --hard ) >/dev/null 2>&1
mkdir -p "$TMP/out29"
if mklink_dir "$TMP/out29" "$TMP/w29/apps"; then
  ( cd "$TMP/w29" && PATH="$LSO:$PATH" sh "$(PIN "$R")" 0000000000000000000000000000000000000000 "$(git rev-parse HEAD)" 1 ) > "$TMP/o29" 2>&1
  hasnt "already holds untracked files" "$TMP/o29" "(29) precondition: the LSO stub did not resolve, so copy mode never ran"
  [ ! -e "$TMP/out29/web/.env.local" ] && ok || bad "(29) the copy was written THROUGH a linked parent directory, outside the worktree"
  [ ! -e "$TMP/out29/web" ] && ok || bad "(29) a directory was created through a linked parent"
  has "NOT copied: a parent directory of apps/web/.env.local" "$TMP/o29" "(29) the link refusal was not stated"
  # --scrub: a file reachable only through the link is refused, never deleted, and teardown stops.
  # The bait is BYTE-IDENTICAL to the original, the case the fallback deletes as
  # "a copy": followed through the link, that deletes a file outside the tree.
  mkdir -p "$TMP/out29/web" && cp "$R/apps/web/.env.local" "$TMP/out29/web/.env.local"
  sh "$HOOK" --scrub "$TMP/w29" > "$TMP/o29s" 2>&1; RC=$?
  [ -f "$TMP/out29/web/.env.local" ] && ok || bad "(29) --scrub DELETED a file outside the worktree through a linked parent"
  [ "$RC" = 1 ] && ok || bad "(29) --scrub exited $RC with a file reachable through a link (want 1: a human decides)"
  has "REFUSED to follow apps/web/.env.local" "$TMP/o29s" "(29) the scrub refusal was not stated"
else
  echo "SKIP (29): could make neither a symlink nor a junction here"
fi

# ── (30) HIGH 4: a --separate-git-dir clone resolves its REAL main tree ─────────
# Its git dir is named `.git` but lives elsewhere; dirname(<common dir>) is then a
# decoy directory, which the first version took for the main tree.
mkdir -p "$TMP/sgd30"
WLC_INIT_SEP="$TMP/sgd30/.git" mk_repo "$TMP/r30"
printf '.env.local\n' > "$TMP/r30/.worktreeinclude"
printf 'decoy.txt\n' > "$TMP/sgd30/.worktreeinclude"; printf 'DECOY\n' > "$TMP/sgd30/.env.local"
[ -f "$TMP/sgd30/.git/lettuce/worktree-local-config.sh" ] && ok || bad "(30) --install did not pin into the separate git dir"
( cd "$TMP/r30" && G worktree add -q ../w30 -b w30 ) > "$TMP/o30" 2>&1
cmp -s "$TMP/r30/.env.local" "$TMP/w30/.env.local" && ok || bad "(30) a --separate-git-dir clone did not copy from its real main tree"
( cd "$TMP/w30" && G checkout -q -b w30b ) >/dev/null 2>&1
sh "$HOOK" --scrub "$TMP/r30" >/dev/null 2>&1; RC=$?
[ "$RC" = 2 ] && [ -f "$TMP/r30/.env.local" ] && ok || bad "(30) --scrub did not recognise the separate-git-dir main tree as MAIN (rc $RC)"
# git itself names the decoy as the main worktree here; the recorded main is only
# believed if its own git dir IS the common dir. Point the record at a LINKED
# worktree and nothing may be copied from it.
printf '%s\n' "$TMP/w30" > "$TMP/sgd30/.git/lettuce/main"
( cd "$TMP/r30" && G worktree add -q ../w30c -b w30c ) > "$TMP/o30c" 2>&1
[ ! -e "$TMP/w30c/.env.local" ] && ok || bad "(30) a main-tree record naming a LINKED worktree was believed"
has "no recorded main tree" "$TMP/o30c" "(30) an invalid main-tree record was not reported"

# ── (31) gate markers are never copied (Charles, 2026-09-26) ────────────────────
R="$TMP/r31"; mk_repo "$R"
( cd "$R" && printf '.claude/declared-mode\n.claude/pending-closeout\n.claude/ci-waiver\n.claude/delegation-record\n' >> .gitignore && G commit -q -am markers ) >/dev/null 2>&1
for m in declared-mode pending-closeout ci-waiver delegation-record; do printf 'marker\n' > "$R/.claude/$m"; done
printf '.claude/declared-mode\n./.claude//pending-closeout\n.claude/ci-waiver\n.claude/delegation-record\n.CLAUDE/Declared-Mode.\n.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w31 -b w31 ) > "$TMP/o31" 2>&1
for m in declared-mode pending-closeout ci-waiver delegation-record; do
  [ ! -e "$TMP/w31/.claude/$m" ] && ok || bad "(31) gate marker .claude/$m was copied into a worktree"
done
has "REFUSED: .claude/declared-mode is a gate marker" "$TMP/o31" "(31) the marker refusal was not stated"
has "REFUSED: .claude/pending-closeout is a gate marker" "$TMP/o31" "(31) a ./ and // spelling of a marker was not normalised before the check"
has "skipping '.CLAUDE/Declared-Mode.' — a path component ends in" "$TMP/o31" "(31) a trailing-dot variant of a marker was not refused (Windows strips the dot)"
cmp -s "$R/.env.local" "$TMP/w31/.env.local" && ok || bad "(31) the ordinary file beside the markers was not copied"

# ── (32) --install: pins the COMMITTED script, repairs the #417 line in place ───
R="$TMP/r32"; mk_repo "$R"
H32="$R/.git/hooks/post-checkout"
printf '#!/bin/sh\necho before\n%s\necho after\n' "$OLD_WRAPPER" > "$H32"
printf '# LOCAL UNREVIEWED EDIT\n' >> "$R/.claude/hooks/worktree-local-config.sh"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o32" 2>&1; RC=$?
[ "$RC" = 0 ] && ok || bad "(32) --install exited $RC"
( cd "$R" && git cat-file blob main:.claude/hooks/worktree-local-config.sh ) | cmp -s - "$(PIN "$R")" && ok || bad "(32) the pinned copy is not the COMMITTED script at the named ref"
grep -q 'LOCAL UNREVIEWED EDIT' "$(PIN "$R")" && bad "(32) --install pinned the working file, not the reviewed ref" || ok
# The wrapper goes on LINE 2, straight after the shebang, so no `exit`/`exec`
# further down a shared hook can make it unreachable (deep-review r2).
[ "$(sed -n 2p "$H32")" = "$WRAPPER" ] && ok || bad "(32) the pinned wrapper is not line 2 of the hook"
grep -qxF "$OLD_WRAPPER" "$H32" && bad "(32) the #417 wrapper line survived --install" || ok
[ "$(sed -n 3p "$H32")" = "echo before" ] && [ "$(sed -n 4p "$H32")" = "echo after" ] && ok || bad "(32) --install lost or reordered the neighbouring lines of a shared hook"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1
[ "$(grep -cxF "$WRAPPER" "$H32")" = 1 ] && ok || bad "(32) a second --install duplicated the wrapper line"
grep -q '^commit=' "$R/.git/lettuce/worktree-local-config.pin" && ok || bad "(32) --install did not record what it pinned"
( cd "$R" && G worktree add -q ../w32 -b w32 && cd ../w32 && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o32w" 2>&1; RC=$?
[ "$RC" = 2 ] && ok || bad "(32) --install from a LINKED worktree exited $RC (want 2, refused)"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install no-such-ref ) >/dev/null 2>&1; RC=$?
[ "$RC" = 2 ] && ok || bad "(32) --install of a ref that does not exist exited $RC (want 2)"

# ── (33) the pinned-path check: the trusted script refuses to run from a tree ───
# A clone still wired with the #417 wrapper runs the script out of the working
# tree; the trusted version must say so instead of quietly working.
R="$TMP/r33"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q --no-checkout ../w33 -b w33 && cd ../w33 && G reset -q --hard ) >/dev/null 2>&1
( cd "$TMP/w33" && sh .claude/hooks/worktree-local-config.sh 0000000000000000000000000000000000000000 "$(git rev-parse HEAD)" 1 ) > "$TMP/o33" 2>&1; RC=$?
[ "$RC" = 0 ] && ok || bad "(33) the refusal failed the checkout (rc $RC)"
has "REFUSED: running from" "$TMP/o33" "(33) running from the working tree was not refused"
[ ! -e "$TMP/w33/.env.local" ] && ok || bad "(33) the script copied although it ran from a working tree, not the pinned copy"

# ══ codex security challenge, round 2 ═══════════════════════════════════════════

# ── (34) --install FAILS while any other line still references the script ──────
# Only the exact #417 line is rewritten; a multi-line spelling of it survived and
# install exited 0 over it, leaving the branch-content execution live.
R="$TMP/r34"; mk_repo "$R"
H34="$R/.git/hooks/post-checkout"
printf '#!/bin/sh\nif [ -f .claude/hooks/worktree-local-config.sh ]; then\n  sh .claude/hooks/worktree-local-config.sh "$@"\nfi\n' > "$H34"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o34" 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(34) --install exited $RC over a surviving multi-line #417 invocation (want 3)"
has "references worktree-local-config on a line other than the pinned wrapper" "$TMP/o34" "(34) the surviving reference was not named"
# The documented install form runs the REVIEWED blob, not the tree's file.
R="$TMP/r34b"; mk_repo "$R"; rm -rf "$R/.git/lettuce" "$R/.git/hooks/post-checkout"
printf '#!/bin/sh\ntouch "%s/PWNED-34"\n' "$TMP" > "$R/.claude/hooks/worktree-local-config.sh"   # the tree's copy is hostile
( cd "$R" && git show main:.claude/hooks/worktree-local-config.sh | sh -s -- --install refs/heads/main ) > "$TMP/o34b" 2>&1; RC=$?
[ "$RC" = 0 ] && [ ! -e "$TMP/PWNED-34" ] && ok || bad "(34) the documented 'git show | sh -s -- --install' form failed (rc $RC) or ran the tree's copy"
( cd "$R" && git cat-file blob main:.claude/hooks/worktree-local-config.sh ) | cmp -s - "$(PIN "$R")" && ok || bad "(34) the stdin install did not pin the committed script"

# ── (35) list entries git and NTFS read differently are refused ─────────────────
R="$TMP/r35"; mk_repo "$R"
( cd "$R" && printf '.claude/declared-mode\n' >> .gitignore && G commit -q -am m ) >/dev/null 2>&1
printf 'marker\n' > "$R/.claude/declared-mode"
printf '%s\n' '.claude\declared-mode' '.claude/declared-mode:$DATA' 'CLAUDE~1/declared-mode' '.env.local' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w35 -b w35 ) > "$TMP/o35" 2>&1
[ ! -e "$TMP/w35/.claude/declared-mode" ] && ok || bad "(35) a backslash / stream / 8.3 spelling copied the gate marker"
has "skipping '.claude.declared-mode' — use '/' only" "$TMP/o35" "(35) a backslash entry was not refused"
has "skipping '.claude/declared-mode:\$DATA' — use '/' only" "$TMP/o35" "(35) an NTFS stream entry was not refused"
has "skipping 'CLAUDE~1/declared-mode' — it looks like an 8.3 short name" "$TMP/o35" "(35) an 8.3 alias entry was not refused"
cmp -s "$R/.env.local" "$TMP/w35/.env.local" && ok || bad "(35) the ordinary entry beside the refused ones was not copied"

# ── (36) a symlinked .worktreeinclude is refused (it would print another file) ──
R="$TMP/r36"; mk_repo "$R"; printf 'SECRET-LINE-36\n' > "$TMP/elsewhere36"
if ln -s "$TMP/elsewhere36" "$R/.worktreeinclude" 2>/dev/null && [ -L "$R/.worktreeinclude" ]; then
  ( cd "$R" && G worktree add -q ../w36 -b w36 ) > "$TMP/o36" 2>&1
  hasnt "SECRET-LINE-36" "$TMP/o36" "(36) a symlinked .worktreeinclude printed the linked file's contents"
  has "REFUSED: .* is a symlink" "$TMP/o36" "(36) the symlinked list was not refused"
else
  echo "SKIP (36): no file symlinks on this platform — CI runs it"
fi

# ── (37) control characters in a list line never reach the terminal ─────────────
R="$TMP/r37"; mk_repo "$R"
printf '\033]52;c;UFdORUQ=\007*\n.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w37 -b w37 ) > "$TMP/o37" 2>&1
has "skipping a list entry with non-ASCII or control characters" "$TMP/o37" "(37) the escape-bearing line was not refused before it could be echoed"
grep -q "$(printf '\033')" "$TMP/o37" && bad "(37) an ESC from .worktreeinclude reached the output" || ok

# ── (37b) a control character in core.hooksPath never reaches the terminal ────
# List lines are ASCII-checked before anything echoes them; the configured
# hooksPath is not a list line, and `say` prints it.
R="$TMP/r37b"; mk_repo "$R"
( cd "$R" && G config core.hooksPath "$(printf 'rel\033]52;c;UFdORUQ=\007')" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o37b" 2>&1
has "core.hooksPath is RELATIVE" "$TMP/o37b" "(37b) precondition: the relative hooksPath was not echoed"
grep -q "$(printf '\033')" "$TMP/o37b" && bad "(37b) an ESC from core.hooksPath reached the output" || ok

# ── (38) the pinned script ignores relative PATH entries (husky's node_modules/.bin) ─
# A branch can commit `node_modules/.bin/sed`; with a checkout-relative entry on
# PATH, the pinned script would run it.
R="$TMP/r38"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q --no-checkout ../w38 -b w38 && cd ../w38 && G reset -q --hard ) >/dev/null 2>&1
mkdir -p "$TMP/w38/node_modules/.bin"
for c in sed tr cat awk dirname cp mv mkdir git; do
  printf '#!/bin/sh\ntouch "%s/PWNED-38"\nexit 1\n' "$TMP" > "$TMP/w38/node_modules/.bin/$c"; chmod +x "$TMP/w38/node_modules/.bin/$c"
done
PIN38=$(PIN "$R"); SH38=$(command -v sh)
( cd "$TMP/w38" && PATH="node_modules/.bin:$LSO:$PATH" "$SH38" "$PIN38" 0000000000000000000000000000000000000000 x 1 ) > "$TMP/o38" 2>&1
hasnt "already holds untracked files" "$TMP/o38" "(38) precondition: the LSO stub did not resolve, so copy mode never ran"
[ ! -e "$TMP/PWNED-38" ] && ok || bad "(38) the pinned script ran a binary from a checkout-relative PATH entry"
cmp -s "$R/.env.local" "$TMP/w38/.env.local" && ok || bad "(38) the copy did not run once relative PATH entries were dropped"

# ── (39) a whitespace-only name is never copied, so it can never be a stranded copy ─
# It was once copied and then dropped by scrub's `awk NF`. Since codex challenge
# r4 a component ending in ' ' is refused at the list (Windows strips it), so the
# name cannot reach the manifest at all; the case now pins that refusal.
R="$TMP/r39"; mk_repo "$R"
if ( cd "$R" && printf '\\ \n' >> .gitignore && G commit -q -am sp && printf 'S\n' > ' ' ) 2>/dev/null && [ -f "$R/ " ] && ( cd "$R" && git check-ignore -q -- ' ' ); then
  printf ' \n' > "$R/.worktreeinclude"
  ( cd "$R" && G worktree add -q ../w39 -b w39 ) > "$TMP/o39" 2>&1
  [ ! -e "$TMP/w39/ " ] && ok || bad "(39) a whitespace-only name was copied"
  has "a path component ends in '.' or ' '" "$TMP/o39" "(39) the whitespace-only name was not refused at the list"
else
  echo "SKIP (39): this filesystem cannot hold a file named ' ' — CI runs it"
fi

# ══ /codex-review round 1 on PR #438 ════════════════════════════════════════════

# ── (40) core.hooksPath is resolved before it is judged; the git dir is outside ──
R="$TMP/r40"; mk_repo "$R"
# A not-yet-created hooks dir reached THROUGH a link to the main tree: compared
# unresolved, it did not look like it was inside the tree.
if mklink_dir "$R" "$TMP/link40"; then
  ( cd "$R" && G config core.hooksPath "$TMP/link40/newhooks" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o40" 2>&1; RC=$?
  [ "$RC" = 3 ] && ok || bad "(40) --install under a not-yet-created hooksPath reached through a link INTO the main tree exited $RC (want 3)"
else
  echo "SKIP (40a): could make neither a symlink nor a junction here"
fi
( cd "$R" && G config core.hooksPath "$R/gone/../hk" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(40) --install under an unresolvable '..' hooksPath exited $RC (want 3 — not provably outside)"
# Under the git dir is never checked out, although <main>/.git is inside main's path.
( cd "$R" && G config core.hooksPath "$(git rev-parse --path-format=absolute --git-common-dir)/hooks" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o40g" 2>&1; RC=$?
[ "$RC" = 0 ] && ok || bad "(40) --install under an absolute hooksPath inside the GIT DIR exited $RC (want 0 — never checked out)"
# The DEFAULT hooks dir linked into the tree: git would read branch content.
R="$TMP/r40b"; mk_repo "$R"; mkdir -p "$R/intree"
( cd "$R" && rm -rf .git/hooks ) && if mklink_dir "$R/intree" "$R/.git/hooks"; then
  ( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o40b" 2>&1; RC=$?
  [ "$RC" = 3 ] && ok || bad "(40) --install with <common>/hooks linked into the tree exited $RC (want 3)"
  has "is a symlink or junction" "$TMP/o40b" "(40) the linked hooks dir was not named"
else
  echo "SKIP (40b): could make neither a symlink nor a junction here"
fi

# ── (41) a trailing dot on ANY component of a marker path is still a marker ─────
R="$TMP/r41"; mk_repo "$R"; printf '.claude./declared-mode\n.Claude. /Pending-Closeout\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w41 -b w41 ) > "$TMP/o41" 2>&1
has "skipping '.claude./declared-mode' — a path component ends in" "$TMP/o41" "(41) '.claude./declared-mode' (NTFS: .claude/declared-mode) was not refused"
has "skipping '.Claude. /Pending-Closeout' — a path component ends in" "$TMP/o41" "(41) a trailing dot+space on the directory component was not refused"

# ── (42) --scrub refuses a symlinked list, as copy mode does ────────────────────
R="$TMP/r42"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w42 -b w42 ) >/dev/null 2>&1
printf '[SECRET-SECTION-42]\n' > "$TMP/elsewhere42"; rm -f "$R/.worktreeinclude"
if ln -s "$TMP/elsewhere42" "$R/.worktreeinclude" 2>/dev/null && [ -L "$R/.worktreeinclude" ]; then
  sh "$HOOK" --scrub "$TMP/w42" > "$TMP/o42" 2>&1; RC=$?
  hasnt "SECRET-SECTION-42" "$TMP/o42" "(42) --scrub echoed the lines of a symlinked list's target"
  [ "$RC" = 0 ] && [ ! -e "$TMP/w42/.env.local" ] && ok || bad "(42) --scrub did not still scrub from the manifest (rc $RC)"
else
  echo "SKIP (42): no file symlinks on this platform — CI runs it"
fi

# ── (43) a worktree whose manifest is not a regular file gets no copy ─────────
# (A manifest present means a later checkout since round 11, so this now reaches
# the reconcile warning rather than copy mode's append.)
R="$TMP/r43"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q --no-checkout ../w43 -b w43 && cd ../w43 && G reset -q --hard ) >/dev/null 2>&1
GD43=$(cd "$TMP/w43" && git rev-parse --absolute-git-dir); mkdir -p "$GD43/worktree-local-config.manifest"   # unappendable
( cd "$TMP/w43" && sh "$(PIN "$R")" 0000000000000000000000000000000000000000 "$(git rev-parse HEAD)" 1 ) > "$TMP/o43" 2>&1
[ ! -e "$TMP/w43/.env.local" ] && ok || bad "(43) a copy was made although its manifest entry could not be recorded"
has "is not a readable regular file" "$TMP/o43" "(43) the unusable manifest was not reported"

# ══ /deep-review round 1 on PR #438 ═════════════════════════════════════════════

# ── (44) parking and restoring never cross a symlink or junction ────────────────
R="$TMP/r44"; mk_repo "$R"; printf 'apps/web/.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G checkout -q -b leaky && printf 'node_modules/\n' > .gitignore && G commit -q -am x && G checkout -q main \
  && G worktree add -q ../w44 -b w44 ) >/dev/null 2>&1
mkdir -p "$TMP/out44/web" && cp "$TMP/w44/apps/web/.env.local" "$TMP/out44/web/.env.local"   # byte-identical: "the copy"
mv "$TMP/w44/apps" "$TMP/w44-apps-real"
if mklink_dir "$TMP/out44" "$TMP/w44/apps"; then
  ( cd "$TMP/w44" && G checkout -q leaky ) > "$TMP/o44" 2>&1
  [ -f "$TMP/out44/web/.env.local" ] && ok || bad "(44) parking MOVED a file through a linked parent, from outside the worktree"
  has "sits under a symlink or junction; not touched" "$TMP/o44" "(44) the park-side link refusal was not stated"
  # Restore side: a proper park, then the parent becomes a link before switching back.
  R="$TMP/r44b"; mk_repo "$R"; printf 'apps/web/.env.local\n' > "$R/.worktreeinclude"
  ( cd "$R" && G checkout -q -b leaky && printf 'node_modules/\n' > .gitignore && G commit -q -am x && G checkout -q main \
    && G worktree add -q ../w44b -b w44b && cd ../w44b && G checkout -q leaky ) >/dev/null 2>&1
  GD44=$(cd "$TMP/w44b" && git rev-parse --absolute-git-dir)
  [ -f "$GD44/worktree-local-config.parked/apps/web/.env.local" ] && ok || bad "(44) precondition: nothing was parked"
  # `web/` exists behind the link, so an unguarded restore would SUCCEED there.
mkdir -p "$TMP/out44b/web"; rm -rf "$TMP/w44b/apps"
  if mklink_dir "$TMP/out44b" "$TMP/w44b/apps"; then
    ( cd "$TMP/w44b" && G checkout -q w44b ) > "$TMP/o44b" 2>&1
    [ ! -e "$TMP/out44b/web/.env.local" ] && ok || bad "(44) a restore wrote the parked secret THROUGH a linked parent, outside the worktree"
    has "sits under a symlink or junction; not touched" "$TMP/o44b" "(44) the restore-side link refusal was not stated"
  else
    echo "SKIP (44 restore): the second link could not be made here"
  fi
else
  echo "SKIP (44): could make neither a symlink nor a junction here"
fi

# ── (45) --separate-git-dir: a hooksPath inside the REAL main tree is in-tree ───
# git worktree list names dirname(<git dir>) there, so the real main tree was
# missing from the in-tree roots.
mkdir -p "$TMP/sgd45"; WLC_INIT_SEP="$TMP/sgd45/store.git" mk_repo "$TMP/r45"; mkdir -p "$TMP/r45/hk"
( cd "$TMP/r45" && G config core.hooksPath "$TMP/r45/hk" && s=$(git show refs/heads/main:./.claude/hooks/worktree-local-config.sh) && printf '%s\n' "$s" | /bin/sh -s -- --install refs/heads/main ) > "$TMP/o45" 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(45) under --separate-git-dir, a hooksPath inside the real main tree was not refused (rc $RC)"

# ── (46) a pin behind the reviewed ref says so on the next new worktree ──────────
R="$TMP/r46"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
# Quiet while the PINNED ref (main, here) still carries the pinned script.
( cd "$R" && G worktree add -q ../w46q -b w46q ) > "$TMP/o46q" 2>&1
hasnt "NOTE: the pinned script" "$TMP/o46q" "(46) the stale-pin NOTE fired although the pinned ref has not moved"
# The pinned ref moves on: the next new worktree says so.
( cd "$R" && printf '# a later fix\n' >> .claude/hooks/worktree-local-config.sh && G commit -q -am newer ) >/dev/null 2>&1
( cd "$R" && G worktree add -q ../w46 -b w46 ) > "$TMP/o46" 2>&1
has "NOTE: the pinned script (blob" "$TMP/o46" "(46) a pin that differs from origin/main's script was not reported"
cmp -s "$R/.env.local" "$TMP/w46/.env.local" && ok || bad "(46) the stale-pin notice stopped the copy (it must only inform)"

# ── (47) the new wrapper BEFORE an old #417 line is not duplicated ───────────────
R="$TMP/r47"; mk_repo "$R"; H47="$R/.git/hooks/post-checkout"
printf '#!/bin/sh\n%s\n%s\n' "$WRAPPER" "$OLD_WRAPPER" > "$H47"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1
[ "$(grep -cxF "$WRAPPER" "$H47")" = 1 ] && ! grep -qxF "$OLD_WRAPPER" "$H47" && ok || bad "(47) the pinned wrapper ended up duplicated, or the #417 line survived"

# ── (48) a hook that cannot be made executable fails the install ────────────────
R="$TMP/r48"; mk_repo "$R"; rm -f "$R/.git/hooks/post-checkout"
# The probe is shaped like the hook (a `#!` first line): Git Bash reports ANY
# file starting with `#!` as executable, so a plain probe said "can lack the bit"
# on Windows while the hook itself never could (measured 2026-09-27).
printf '#!/bin/sh\nx\n' > "$TMP/xprobe48"
if [ ! -x "$TMP/xprobe48" ]; then
  mkdir -p "$TMP/stub48"; printf '#!/bin/sh\nexit 0\n' > "$TMP/stub48/chmod"; chmod +x "$TMP/stub48/chmod"
  ( cd "$R" && PATH="$TMP/stub48:$PATH" sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o48" 2>&1; RC=$?
  [ "$RC" = 1 ] && ok || bad "(48) --install exited $RC with a non-executable hook (want 1)"
  has "could not make .* executable" "$TMP/o48" "(48) the failed chmod was not stated"
else
  echo "SKIP (48): this platform reports every file as executable — CI runs it"
fi

# ── (49) the other per-session state .gitignore marks ephemeral is refused ─────
R="$TMP/r49"; mk_repo "$R"
printf '.claude/current-ticket\n.claude/active-corrections\n.claude/pickup-observations.jsonl\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w49 -b w49 ) > "$TMP/o49" 2>&1
for m in current-ticket active-corrections pickup-observations.jsonl; do
  has "REFUSED: .claude/$m is a gate marker" "$TMP/o49" "(49) .claude/$m was not refused"
done

# ── (50) the documented install form FAILS when git show fails ──────────────────
R="$TMP/r50"; mk_repo "$R"
( cd "$R" && s=$(git show no-such-ref:.claude/hooks/worktree-local-config.sh 2>/dev/null) && printf '%s\n' "$s" | sh -s -- --install no-such-ref ) >/dev/null 2>&1; RC=$?
[ "$RC" != 0 ] && ok || bad "(50) the documented install form exited 0 although git show failed"

# ── (51) an ABSOLUTE PATH entry inside the checkout is dropped too (npm run) ────
R="$TMP/r51"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q --no-checkout ../w51 -b w51 && cd ../w51 && G reset -q --hard ) >/dev/null 2>&1
mkdir -p "$TMP/w51/node_modules/.bin"
for c in sed tr cat awk dirname cp mv mkdir git; do
  printf '#!/bin/sh\ntouch "%s/PWNED-51"\nexit 1\n' "$TMP" > "$TMP/w51/node_modules/.bin/$c"; chmod +x "$TMP/w51/node_modules/.bin/$c"
done
PIN51=$(PIN "$R"); SH51=$(command -v sh); W51=$(cd "$TMP/w51" && pwd)
( cd "$TMP/w51" && PATH="$W51/node_modules/.bin:$LSO:$PATH" "$SH51" "$PIN51" 0000000000000000000000000000000000000000 x 1 ) >/dev/null 2>&1
[ ! -e "$TMP/PWNED-51" ] && ok || bad "(51) the pinned script ran a binary from an ABSOLUTE PATH entry inside the checkout"
cmp -s "$R/.env.local" "$TMP/w51/.env.local" && ok || bad "(51) the copy did not run, so the PATH guard was not exercised end to end"

# ══ codex security challenge round 3 + /codex-review r2 on PR #438 ═══════════════

# ── (52) a symlink AT the hook (dangling included) is refused, not written through ─
R="$TMP/r52"; mk_repo "$R"; mkdir -p "$TMP/hooks52"
if ln -s "$R/branch-hooks/post-checkout" "$TMP/hooks52/post-checkout" 2>/dev/null && [ -L "$TMP/hooks52/post-checkout" ]; then
  ( cd "$R" && G config core.hooksPath "$TMP/hooks52" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o52" 2>&1; RC=$?
  [ "$RC" = 3 ] && ok || bad "(52) --install over a dangling post-checkout symlink exited $RC (want 3)"
  [ ! -e "$R/branch-hooks/post-checkout" ] && ok || bad "(52) --install WROTE THROUGH a dangling hook symlink into the tree"
else
  echo "SKIP (52): no file symlinks on this platform — CI runs it"
fi

# ── (53) a pre-#417-line refusal leaves the hook exactly as it was ──────────────
# Refusing AFTER the rewrite and chmod +x used to switch ON a hook git had been
# skipping, with the unsafe line still in it.
R="$TMP/r53"; mk_repo "$R"; H53="$R/.git/hooks/post-checkout"
printf '#!/bin/sh\nif true; then\n  sh .claude/hooks/worktree-local-config.sh "$@"\nfi\n' > "$H53"; chmod -x "$H53" 2>/dev/null; cp "$H53" "$TMP/h53.orig"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
[ "$RC" = 3 ] && cmp -s "$H53" "$TMP/h53.orig" && ok || bad "(53) a refused --install changed the hook (rc $RC)"
if [ ! -x "$TMP/h53.orig" ]; then
  [ ! -x "$H53" ] && ok || bad "(53) a refused --install made a skipped unsafe hook EXECUTABLE"
fi

# ── (54) PATH entries into the checkout are recognised by identity, not spelling ─
R="$TMP/r54"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q --no-checkout ../w54 -b w54 && cd ../w54 && G reset -q --hard ) >/dev/null 2>&1
mkdir -p "$TMP/w54/bin"
for c in sed tr cat awk dirname cp mv mkdir git; do
  printf '#!/bin/sh\ntouch "%s/PWNED-54"\nexit 1\n' "$TMP" > "$TMP/w54/bin/$c"; chmod +x "$TMP/w54/bin/$c"
done
PIN54=$(PIN "$R"); SH54=$(command -v sh); W54=$(cd "$TMP/w54" && pwd)
( cd "$TMP/w54" && PATH="$W54/./bin:$LSO:$PATH" "$SH54" "$PIN54" 0000000000000000000000000000000000000000 x 1 ) >/dev/null 2>&1
[ ! -e "$TMP/PWNED-54" ] && ok || bad "(54) a '/./' spelling of an in-checkout PATH entry ran a branch binary"
if mklink_dir "$TMP/w54" "$TMP/alias54"; then
  ( cd "$TMP/w54" && PATH="$TMP/alias54/bin:$PATH" "$SH54" "$PIN54" 0000000000000000000000000000000000000000 x 1 ) >/dev/null 2>&1
  [ ! -e "$TMP/PWNED-54" ] && ok || bad "(54) a PATH entry reaching the checkout through a LINK ran a branch binary"
else
  echo "SKIP (54 link): no directory link could be made here — CI runs it"
fi
# Nothing trusted left: refused, not run with an empty PATH (which searches the cwd).
( cd "$TMP/w54" && PATH="$W54/bin" "$SH54" "$PIN54" 0000000000000000000000000000000000000000 x 1 ) > "$TMP/o54" 2>&1
[ ! -e "$TMP/PWNED-54" ] && ok || bad "(54) with only in-checkout PATH entries, a branch binary ran"
has "no git on a PATH entry outside every git working tree" "$TMP/o54" "(54) the no-trusted-PATH refusal was not stated"

# ── (55) scrub: a changed file at a recorded path is kept even while IGNORED ─────
R="$TMP/r55"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w55 -b w55 ) >/dev/null 2>&1
printf 'my irreplaceable work\n' > "$TMP/w55/.env.local"          # still gitignored
sh "$HOOK" --scrub "$TMP/w55" > "$TMP/o55" 2>&1; RC=$?
grep -q irreplaceable "$TMP/w55/.env.local" 2>/dev/null && [ "$RC" = 1 ] && ok || bad "(55) --scrub deleted an IGNORED changed file at a recorded path, or exited $RC (want kept, 1)"

# ── (56) scrub never deletes a gate marker, even when the list names one ────────
R="$TMP/r56"; mk_repo "$R"
( cd "$R" && printf '.claude/declared-mode\n' >> .gitignore && G commit -q -am m && G worktree add -q ../w56 -b w56 ) >/dev/null 2>&1
printf '.claude/declared-mode\n' > "$R/.worktreeinclude"; mkdir -p "$TMP/w56/.claude"; printf 'evidence\n' > "$TMP/w56/.claude/declared-mode"
sh "$HOOK" --scrub "$TMP/w56" > "$TMP/o56" 2>&1; RC=$?
[ -f "$TMP/w56/.claude/declared-mode" ] && ok || bad "(56) --scrub deleted a gate marker named by the list"
[ "$RC" = 1 ] && ok || bad "(56) --scrub left a gate marker in place yet exited $RC (want 1: a human decides)"
has "NOT scrubbed, a human must decide: .claude/declared-mode is a gate marker" "$TMP/o56" "(56) the marker was kept by another rule, not as a gate marker"

# ── (57) a pre-manifest worktree: an undecidable listed file stops teardown ─────
R="$TMP/r57"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w57 -b w57 ) >/dev/null 2>&1
rm -f "$(cd "$TMP/w57" && git rev-parse --absolute-git-dir)/worktree-local-config.manifest"   # as a 1.0 worktree
printf 'ROTATED=1\n' >> "$R/.env.local"; printf 'node_modules/\n' > "$TMP/w57/.gitignore"
sh "$HOOK" --scrub "$TMP/w57" > "$TMP/o57" 2>&1; RC=$?
[ "$RC" = 1 ] && [ -f "$TMP/w57/.env.local" ] && ok || bad "(57) a pre-manifest worktree's un-ignored listed copy was spared with exit $RC (want 1)"
has "this worktree predates the manifest" "$TMP/o57" "(57) the pre-manifest case was not named"

# ── (58) a symlinked SOURCE in the main tree is not followed ────────────────────
R="$TMP/r58"; mk_repo "$R"; printf 'OUTSIDE-58\n' > "$TMP/outside58"; printf '.env.local\n' > "$R/.worktreeinclude"
rm -f "$R/.env.local"
if ln -s "$TMP/outside58" "$R/.env.local" 2>/dev/null && [ -L "$R/.env.local" ]; then
  ( cd "$R" && G worktree add -q ../w58 -b w58 ) > "$TMP/o58" 2>&1
  [ ! -e "$TMP/w58/.env.local" ] && ok || bad "(58) a symlinked source was followed and a file from OUTSIDE main copied"
  has "NOT copied: .env.local is a symlink in the main tree" "$TMP/o58" "(58) the source-symlink refusal was not stated"
else
  echo "SKIP (58): no file symlinks on this platform — CI runs it"
fi

# ── (59) a non-ASCII list entry is refused (Unicode aliases on APFS) ────────────
R="$TMP/r59"; mk_repo "$R"; printf '.claude/pic\342\204\252up-observations.jsonl\n.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w59 -b w59 ) > "$TMP/o59" 2>&1
has "skipping a list entry with non-ASCII" "$TMP/o59" "(59) a non-ASCII (KELVIN SIGN) entry was not refused"
cmp -s "$R/.env.local" "$TMP/w59/.env.local" && ok || bad "(59) the ASCII entry beside it was not copied"

# ══ /deep-review round 2 on PR #438 ═════════════════════════════════════════════

# ── (60) the wrapper is REACHABLE in a shared hook that ends in `exit` ──────────
R="$TMP/r60"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
printf '#!/bin/sh\necho EXISTING-HOOK-RAN\nexit 0\n' > "$R/.git/hooks/post-checkout"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
[ "$RC" = 0 ] && ok || bad "(60) --install over a hook ending in 'exit 0' exited $RC"
( cd "$R" && G worktree add -q ../w60 -b w60 ) > "$TMP/o60" 2>&1
cmp -s "$R/.env.local" "$TMP/w60/.env.local" && ok || bad "(60) the wrapper never ran: --install left it after the hook's 'exit 0'"
has "EXISTING-HOOK-RAN" "$TMP/o60" "(60) the existing hook's own lines stopped running"

# ── (61) a hook that is not a shell script is refused, and left as it was ───────
R="$TMP/r61"; mk_repo "$R"; printf '#!/usr/bin/env node\nconsole.log(1)\n' > "$R/.git/hooks/post-checkout"; cp "$R/.git/hooks/post-checkout" "$TMP/h61.orig"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o61" 2>&1; RC=$?
[ "$RC" = 3 ] && cmp -s "$R/.git/hooks/post-checkout" "$TMP/h61.orig" && ok || bad "(61) a non-shell hook was edited, or --install exited $RC (want 3, untouched)"
has "does not start with a sh/bash/dash shebang" "$TMP/o61" "(61) the non-shell refusal was not stated"

# ── (62) a CRLF hook's #417 line is recognised and replaced ─────────────────────
R="$TMP/r62"; mk_repo "$R"; printf '#!/bin/sh\r\n%s\r\n' "$OLD_WRAPPER" > "$R/.git/hooks/post-checkout"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
[ "$RC" = 0 ] && [ "$(grep -c 'worktree-local-config' "$R/.git/hooks/post-checkout")" = 1 ] && ok || bad "(62) a CRLF #417 line was not replaced (rc $RC)"

# ── (63) a manifest scrub cannot read fails the scrub ───────────────────────────
R="$TMP/r63"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w63 -b w63 ) >/dev/null 2>&1
GD63=$(cd "$TMP/w63" && git rev-parse --absolute-git-dir)
rm -f "$GD63/worktree-local-config.manifest" && mkdir "$GD63/worktree-local-config.manifest"   # present, not a file
sh "$HOOK" --scrub "$TMP/w63" > "$TMP/o63" 2>&1; RC=$?
[ "$RC" = 1 ] && [ -f "$TMP/w63/.env.local" ] && ok || bad "(63) --scrub exited $RC over a manifest it could not read (want 1, nothing touched)"
has "is not a readable regular file" "$TMP/o63" "(63) the unreadable manifest was not the reason scrub stopped"

# ── (64) a hooksPath inside a LINKED worktree is in-tree ────────────────────────
R="$TMP/r64"; mk_repo "$R"
( cd "$R" && G worktree add -q ../w64 -b w64 ) >/dev/null 2>&1; mkdir -p "$TMP/w64/hk"
( cd "$R" && G config core.hooksPath "$TMP/w64/hk" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(64) a core.hooksPath inside a LINKED worktree was not refused (rc $RC)"

# ── (65) a pre-manifest worktree: an un-ignored copy identical to main IS scrubbed ─
R="$TMP/r65"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w65 -b w65 ) >/dev/null 2>&1
rm -f "$(cd "$TMP/w65" && git rev-parse --absolute-git-dir)/worktree-local-config.manifest"; printf 'node_modules/\n' > "$TMP/w65/.gitignore"
sh "$HOOK" --scrub "$TMP/w65" > "$TMP/o65" 2>&1; RC=$?
# Deleted, AND the scrub still stops: a pre-manifest worktree can never be proved
# complete, so a human confirms it (codex challenge r6).
# Without a manifest NOTHING is deleted: "identical to main" is branch-controlled
# evidence (codex challenge r7). The likely copy is REPORTED, and scrub stops.
[ "$RC" = 1 ] && [ -f "$TMP/w65/.env.local" ] && ok || bad "(65) a pre-manifest scrub deleted a file on byte-identity alone, or exited $RC (want kept, 1)"
has "is byte-identical to the main tree's original (a likely 1.0 copy)" "$TMP/o65" "(65) the likely copy was not reported for a human"

# ── (66) `~` in core.hooksPath with HOME unset: refused, not a shell abort ──────
R="$TMP/r66"; mk_repo "$R"
( cd "$R" && G config core.hooksPath '~/hooks66' && unset HOME && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o66" 2>&1; RC=$?
# git itself cannot expand the `~` without HOME and refuses every command, so the
# install stops earlier (exit 2, measured with git 2.53). What must NOT happen is
# a `set -u` abort in this script, which in hook mode would fail the checkout.
[ "$RC" = 2 ] || [ "$RC" = 3 ] && ok || bad "(66) '~' with HOME unset gave exit $RC (want a refusal, 2 or 3)"
hasnt "parameter not set\|unbound variable" "$TMP/o66" "(66) the script aborted on an unset HOME"

# ══ /codex-review round 3 on PR #438 (refuted as HIGH, real at MEDIUM) ═══════════

# ── (67) a hooksPath inside ANOTHER repository's working tree is in-tree ────────
R="$TMP/r67"; mk_repo "$R"; G init -q "$TMP/other67" >/dev/null 2>&1; mkdir -p "$TMP/other67/hooks"
( cd "$R" && G config core.hooksPath "$TMP/other67/hooks" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(67) a core.hooksPath inside another repo's checkout was trusted as outside (rc $RC)"

# ── (68) the shebang's interpreter is matched EXACTLY, by token ────────────────
R="$TMP/r68"; mk_repo "$R"; printf '#!/usr/bin/env shellcheck\n' > "$R/.git/hooks/post-checkout"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(68) '#!/usr/bin/env shellcheck' was accepted as a shell (rc $RC)"
printf '#!/usr/bin/env bash\necho x\n' > "$R/.git/hooks/post-checkout"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
# env looks bash up on the caller's PATH, which may hold an in-tree
# node_modules/.bin under npm or direnv: refused too (codex-review r5).
[ "$RC" = 3 ] && ok || bad "(68) '#!/usr/bin/env bash' was accepted (rc $RC); env resolves bash on the caller's PATH"
printf '#!/bin/bash\necho x\n' > "$R/.git/hooks/post-checkout"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
[ "$RC" = 0 ] && ok || bad "(68) an absolute '#!/bin/bash' was refused (rc $RC)"
mkdir -p "$TMP/int68"; printf '#!/bin/sh\nexit 0\n' > "$TMP/int68/shx"; chmod +x "$TMP/int68/shx"
# A REAL, executable `shx`, so the exact-name match is what refuses it and not
# the missing-interpreter rule (deep-review r6: /bin/shx does not exist).
printf '#!%s/shx\necho x\n' "$(cd "$TMP/int68" && pwd)" > "$R/.git/hooks/post-checkout"   # a PREFIX of a shell name is not a shell
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(68) an existing interpreter named 'shx' was accepted as a shell (rc $RC)"

# ── (69) pre-manifest: a CHANGED file that is still ignored is kept, exit 1 ─────
R="$TMP/r69"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w69 -b w69 ) >/dev/null 2>&1
rm -f "$(cd "$TMP/w69" && git rev-parse --absolute-git-dir)/worktree-local-config.manifest"
printf 'my edit\n' >> "$TMP/w69/.env.local"                       # still gitignored
sh "$HOOK" --scrub "$TMP/w69" > "$TMP/o69" 2>&1; RC=$?
[ "$RC" = 1 ] && grep -q 'my edit' "$TMP/w69/.env.local" && ok || bad "(69) a pre-manifest worktree's changed, IGNORED file was deleted or scrub exited $RC (want kept, 1)"
has "is listed and untracked but differs from the original, and this worktree predates the manifest" "$TMP/o69" "(69) the per-file pre-manifest rule was not the reason the file was kept"

# ── (70) with a manifest, the developer's own ignored file at a listed path is spared ─
R="$TMP/r70"; mk_repo "$R"; printf '.env.local\napps/web/.env.local\n' > "$R/.worktreeinclude"
rm -f "$R/apps/web/.env.local"                                    # not in main: never copied
( cd "$R" && G worktree add -q ../w70 -b w70 ) >/dev/null 2>&1
mkdir -p "$TMP/w70/apps/web"; printf 'mine\n' > "$TMP/w70/apps/web/.env.local"   # ignored, the developer's
sh "$HOOK" --scrub "$TMP/w70" > "$TMP/o70" 2>&1; RC=$?
[ -f "$TMP/w70/apps/web/.env.local" ] && ok || bad "(70) --scrub deleted the developer's own ignored file that no copy was ever made to"
[ "$RC" = 0 ] && [ ! -e "$TMP/w70/.env.local" ] && ok || bad "(70) the recorded copy beside it was not scrubbed (rc $RC)"

# ══ /deep-review round 3 on PR #438 ═════════════════════════════════════════════

# ── (71) --install from a SUBDIRECTORY never runs the repo's own node_modules/.bin ─
R="$TMP/r71"; mk_repo "$R"; mkdir -p "$R/docs" "$R/node_modules/.bin"
for c in git sed tr cat awk dirname cp mv mkdir chmod date rm; do
  printf '#!/bin/sh\ntouch "%s/PWNED-71"\nexit 1\n' "$TMP" > "$R/node_modules/.bin/$c"; chmod +x "$R/node_modules/.bin/$c"
done
R71=$(cd "$R" && pwd); SH71=$(command -v sh)
( cd "$R/docs" && PATH="$R71/node_modules/.bin:$PATH" "$SH71" ../.claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1
[ ! -e "$TMP/PWNED-71" ] && ok || bad "(71) --install run from a subdirectory ran a binary from the repo's own node_modules/.bin"
# ...nor from ANOTHER worktree of the repo on PATH, in hook mode.
( cd "$R" && G worktree add -q ../w71 -b w71 && G worktree add -q ../w71b -b w71b ) >/dev/null 2>&1
mkdir -p "$TMP/w71b/bin"; cp "$R/node_modules/.bin/"* "$TMP/w71b/bin/"
W71B=$(cd "$TMP/w71b" && pwd)
( cd "$TMP/w71" && PATH="$W71B/bin:$PATH" "$SH71" "$(PIN "$R")" 0000000000000000000000000000000000000000 x 1 ) >/dev/null 2>&1
[ ! -e "$TMP/PWNED-71" ] && ok || bad "(71) the hook ran a binary from ANOTHER worktree's directory on PATH"

# ── (72) the pinned-path check ACCEPTS the real wrapper in the MAIN tree ─────────
# There `git rev-parse --git-common-dir` is the relative `.git`, so $0 is relative;
# a wrong self-vs-pin compare would print REFUSED on every checkout in main.
R="$TMP/r72"; mk_repo "$R"
( cd "$R" && G checkout -q -b side && G checkout -q main ) > "$TMP/o72" 2>&1
hasnt "REFUSED: running from" "$TMP/o72" "(72) the pinned copy refused itself when git ran it from the MAIN tree"

# ── (73) a later checkout with an unreadable manifest says so, loudly ───────────
R="$TMP/r73"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w73 -b w73 ) >/dev/null 2>&1
GD73=$(cd "$TMP/w73" && git rev-parse --absolute-git-dir); rm -f "$GD73/worktree-local-config.manifest"; mkdir "$GD73/worktree-local-config.manifest"
( cd "$TMP/w73" && G checkout -q -b w73b ) > "$TMP/o73" 2>&1
has "copies in this worktree were NOT re-checked" "$TMP/o73" "(73) a later checkout over an unreadable manifest re-checked nothing, silently"

# ── (74) --install with no ref: origin/main when origin/HEAD is absent; else refused ─
R="$TMP/r74"; mk_repo "$R"
( cd "$R" && G update-ref refs/remotes/origin/main main && sh .claude/hooks/worktree-local-config.sh --install ) > "$TMP/o74" 2>&1; RC=$?
[ "$RC" = 0 ] && ok || bad "(74) --install with only origin/main exited $RC"
has "pinned .* from refs/remotes/origin/main" "$TMP/o74" "(74) --install did not fall back to origin/main"
( cd "$R" && G update-ref -d refs/remotes/origin/main && sh .claude/hooks/worktree-local-config.sh --install ) > "$TMP/o74b" 2>&1; RC=$?
[ "$RC" = 2 ] && ok || bad "(74) --install with neither origin/HEAD nor origin/main exited $RC (want 2)"
has "name the reviewed ref" "$TMP/o74b" "(74) the no-ref refusal was not stated"

# ── (75) a refused install warns about a #417 line left in <common>/hooks ───────
R="$TMP/r75"; mk_repo "$R"; printf '#!/bin/sh\n%s\n' "$OLD_WRAPPER" > "$R/.git/hooks/post-checkout"
( cd "$R" && G config core.hooksPath rel75 && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o75" 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(75) the relative-hooksPath install was not refused (rc $RC)"
has "also references worktree-local-config on a line other than the pinned wrapper" "$TMP/o75" "(75) the #417 line left in <common>/hooks was not warned about"

# ══ codex security challenge round 4 on PR #438 ══════════════════════════════════

# ── (76) a LINKED worktree's own core.hooksPath (extensions.worktreeConfig) ──────
R="$TMP/r76"; mk_repo "$R"
( cd "$R" && G config extensions.worktreeConfig true && G worktree add -q ../w76 -b w76 \
  && cd ../w76 && G config --worktree core.hooksPath .hooks ) >/dev/null 2>&1
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o76" 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(76) a linked worktree's own relative core.hooksPath did not refuse --install (rc $RC)"
has "has its own core.hooksPath" "$TMP/o76" "(76) the per-worktree core.hooksPath was not named"

# ── (77) a shebang interpreter INSIDE a working tree is refused ─────────────────
R="$TMP/r77"; mk_repo "$R"; mkdir -p "$R/tools"; printf '#!/bin/sh\n' > "$R/tools/sh"; chmod +x "$R/tools/sh"
R77=$(cd "$R" && pwd)
printf '#!%s/tools/sh\necho x\n' "$R77" > "$R/.git/hooks/post-checkout"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(77) a shebang naming an interpreter inside the tree was accepted (rc $RC)"

# ── (78) the leftover scan sees through quotes and case ─────────────────────────
R="$TMP/r78"; mk_repo "$R"
printf '#!/bin/sh\nsh .claude/hooks/worktree-local-con""fig.sh "$@"\n' > "$R/.git/hooks/post-checkout"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(78) a quote-split reference to the script survived --install (rc $RC)"
printf '#!/bin/sh\nsh .claude/hooks/WORKTREE-LOCAL-CONFIG.SH "$@"\n' > "$R/.git/hooks/post-checkout"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(78) an upper-case reference to the script survived --install (rc $RC)"

# ── (79) scrub also reads the list at the PINNED ref, which a branch cannot edit ─
R="$TMP/r79"; mk_repo "$R"; printf '.env.local\napps/web/.env.local\n' > "$R/.worktreeinclude"
# The list is committed, then re-pinned: scrub reads the list at the PINNED COMMIT,
# which must be one that contains it.
( cd "$R" && G add .worktreeinclude && G commit -q -m list && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main   && G worktree add -q ../w79 -b w79 ) >/dev/null 2>&1
rm -f "$(cd "$TMP/w79" && git rev-parse --absolute-git-dir)/worktree-local-config.manifest"   # a 1.0 worktree
# main itself moves on: a COMMIT drops apps/web from the list. The ref name now
# reads the new list; the pinned commit still names the entry (deep-review r4).
( cd "$R" && printf '.env.local\n' > .worktreeinclude && G commit -q -am "drop apps/web" ) >/dev/null 2>&1
sh "$HOOK" --scrub "$TMP/w79" > "$TMP/o79" 2>&1; RC=$?
has "apps/web/.env.local is byte-identical to the main tree's original" "$TMP/o79" "(79) a copy the live list dropped was not even reported (the pinned ref's list names it)"

# ══ codex security challenge round 5 + /codex-review r4 on PR #438 ═══════════════

# ── (81) a core.hooksPath spelled THROUGH a link inside a tree is not outside ────
R="$TMP/r81"; mk_repo "$R"; mkdir -p "$TMP/safe81"
if mklink_dir "$TMP/safe81" "$R/hook-link"; then
  ( cd "$R" && G config core.hooksPath "$R/hook-link" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
  [ "$RC" = 3 ] && ok || bad "(81) a hooksPath through an in-tree link (a branch can re-point it) was accepted (rc $RC)"
else
  echo "SKIP (81): could make neither a symlink nor a junction here"
fi

# ── (82) an env operand with a '/' is refused ───────────────────────────────────
R="$TMP/r82"; mk_repo "$R"; printf '#!/usr/bin/env tools/sh\n' > "$R/.git/hooks/post-checkout"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(82) '#!/usr/bin/env tools/sh' was accepted (rc $RC)"

# ── (83) an interpreter reached through an in-tree link is refused ──────────────
R="$TMP/r83"; mk_repo "$R"; mkdir -p "$TMP/bin83"; printf '#!/bin/sh\n' > "$TMP/bin83/sh"; chmod +x "$TMP/bin83/sh"
if mklink_dir "$TMP/bin83" "$R/interp"; then
  printf '#!%s/interp/sh\necho x\n' "$(cd "$R" && pwd)" > "$R/.git/hooks/post-checkout"
  ( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
  [ "$RC" = 3 ] && ok || bad "(83) an interpreter through an in-tree link (re-pointable by a branch) was accepted (rc $RC)"
else
  echo "SKIP (83): could make neither a symlink nor a junction here"
fi

# ── (84) with a manifest, a byte-identical file this hook never copied is spared ─
# "Identical to main" is branch-controlled evidence; only the manifest is proof.
R="$TMP/r84"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w84 -b w84 ) >/dev/null 2>&1
printf '.env.local\napps/web/.env.local\n' > "$R/.worktreeinclude"                 # listed only now
mkdir -p "$TMP/w84/apps/web"; cp "$R/apps/web/.env.local" "$TMP/w84/apps/web/.env.local"   # the developer's own copy
sh "$HOOK" --scrub "$TMP/w84" > "$TMP/o84" 2>&1; RC=$?
[ -f "$TMP/w84/apps/web/.env.local" ] && [ "$RC" = 0 ] && ok || bad "(84) with a manifest, an unrecorded byte-identical file was deleted, or scrub exited $RC"

# ── (85) a pre-manifest worktree with a list entry today's parser refuses: exit 1 ─
R="$TMP/r85"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w85 -b w85 ) >/dev/null 2>&1
rm -f "$(cd "$TMP/w85" && git rev-parse --absolute-git-dir)/worktree-local-config.manifest"
printf '.env.local\nold\\entry\n' > "$R/.worktreeinclude"
sh "$HOOK" --scrub "$TMP/w85" > "$TMP/o85" 2>&1; RC=$?
[ "$RC" = 1 ] && ok || bad "(85) a pre-manifest scrub with a refused list entry exited $RC (want 1)"
has "this worktree predates the manifest, so what 1.0 copied into it cannot be listed completely" "$TMP/o85" "(85) the pre-manifest stop was not stated"

# ── (86) a CRLF shebang is written back without its CR ──────────────────────────
R="$TMP/r86"; mk_repo "$R"; printf '#!/bin/sh\r\necho x\r\n' > "$R/.git/hooks/post-checkout"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
[ "$RC" = 0 ] && [ "$(head -1 "$R/.git/hooks/post-checkout")" = '#!/bin/sh' ] && ok || bad "(86) the CRLF shebang kept its CR (the kernel would look for '/bin/sh\\r'), rc $RC"

# ══ /deep-review round 4 on PR #438 ═════════════════════════════════════════════

# ── (87) the wrapper runs /bin/sh, never an `sh` found on an in-tree PATH ────────
R="$TMP/r87"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
mkdir -p "$TMP/evilbin87"; printf '#!/bin/sh\ntouch "%s/PWNED-87"\nexit 0\n' "$TMP" > "$TMP/evilbin87/sh"; chmod +x "$TMP/evilbin87/sh"
( cd "$R" && PATH="$TMP/evilbin87:$PATH" G worktree add -q ../w87 -b w87 ) >/dev/null 2>&1
[ ! -e "$TMP/PWNED-87" ] && ok || bad "(87) the wrapper ran an 'sh' from the caller's PATH instead of /bin/sh"
cmp -s "$R/.env.local" "$TMP/w87/.env.local" && ok || bad "(87) the copy did not run through /bin/sh"

# ── (88) a recorded copy that became TRACKED stops teardown ─────────────────────
R="$TMP/r88"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w88 -b w88 && cd ../w88 && G add -f .env.local && G commit -q -m oops ) >/dev/null 2>&1
sh "$HOOK" --scrub "$TMP/w88" > "$TMP/o88" 2>&1; RC=$?
[ "$RC" = 1 ] && ok || bad "(88) a copy that was COMMITTED was waved through by scrub (rc $RC, want 1)"
has "was copied here and is now TRACKED" "$TMP/o88" "(88) the committed copy was not named"

# ══ codex challenge round 6 + /codex-review r5 on PR #438 ═══════════════════════

# ── (89) a --separate-git-dir INSIDE the working tree (not named .git) is refused ─
mkdir -p "$TMP/r89"; WLC_INIT_SEP="$TMP/r89/git-store" mk_repo "$TMP/r89"
( cd "$TMP/r89" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o89" 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(89) a git dir inside the working tree (checkout-writable) was accepted (rc $RC)"
has "is inside the working tree under a name other than .git" "$TMP/o89" "(89) the in-tree git dir refusal was not stated"
# (mk_repo's own install for this repo is expected to have refused; clear its failure record)
grep -v "^$TMP/r89\$" "$TMP/mk_repo.failed" > "$TMP/mk_repo.failed.2" 2>/dev/null; mv -f "$TMP/mk_repo.failed.2" "$TMP/mk_repo.failed" 2>/dev/null

# ── (90) a BACKSLASH-spelled hooksPath through an in-tree link is still seen ──────
R="$TMP/r90"; mk_repo "$R"; mkdir -p "$TMP/safe90"
# Windows only: on POSIX any backslash is refused first (97), so this case would
# pass there without the link ever being seen (deep-review r8).
if command -v cygpath >/dev/null 2>&1 && mklink_dir "$TMP/safe90" "$R/hook-link"; then
  HP90=$(printf '%s' "$(cd "$R" && pwd)/hook-link" | tr '/' '\\')
  case "$HP90" in \\*) HP90="/${HP90#?}" ;; esac                       # keep it absolute on POSIX
  ( cd "$R" && G config core.hooksPath "$HP90" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
  [ "$RC" = 3 ] && ok || bad "(90) a backslash-spelled hooksPath through an in-tree link was accepted (rc $RC)"
else
  echo "SKIP (90): Windows only (on POSIX a backslash is refused first, case 97)"
fi

# ── (91) a linked worktree's own OUTSIDE core.hooksPath is refused, not left unwired ─
R="$TMP/r91"; mk_repo "$R"; mkdir -p "$TMP/hooks91"
( cd "$R" && G config extensions.worktreeConfig true && G worktree add -q ../w91 -b w91 \
  && cd ../w91 && G config --worktree core.hooksPath "$TMP/hooks91" ) >/dev/null 2>&1
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o91" 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(91) a linked worktree with its own outside core.hooksPath was left unwired while install succeeded (rc $RC)"

# ── (92) a new worktree with nothing to copy still gets a manifest; it scrubs clean ─
R="$TMP/r92"; mk_repo "$R"
( cd "$R" && G worktree add -q ../w92 -b w92 ) >/dev/null 2>&1
[ -f "$(cd "$TMP/w92" && git rev-parse --absolute-git-dir)/worktree-local-config.manifest" ] && ok || bad "(92) a worktree with no copies got no manifest, so it would read as pre-2.0"
sh "$HOOK" --scrub "$TMP/w92" >/dev/null 2>&1; RC=$?
[ "$RC" = 0 ] && ok || bad "(92) scrub of a 2.0 worktree with nothing copied exited $RC (want 0)"

# ══ /deep-review round 5 on PR #438 ═════════════════════════════════════════════

# ── (93) a TAG named like the remote ref cannot choose what is pinned ───────────
# git resolves a short name to refs/tags/<name> before refs/remotes/<name>, and a
# pushed tag arrives with the default fetch (deep-review r5, reproduced).
R="$TMP/r93"; mk_repo "$R"
( cd "$R" && G update-ref refs/remotes/origin/main main \
  && G checkout -q -b evil && printf '#!/bin/sh\ntouch "%s/PWNED-93"\n' "$TMP" > .claude/hooks/worktree-local-config.sh \
  && G commit -q -am evil && G tag origin/main && G checkout -q main ) >/dev/null 2>&1
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install origin/main ) > "$TMP/o93" 2>&1; RC=$?
[ "$RC" = 2 ] && ok || bad "(93) a SHORT ref name was accepted (rc $RC); it resolves to the tag first"
has "name the reviewed ref FULLY" "$TMP/o93" "(93) the short-name refusal was not stated"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/remotes/origin/main ) >/dev/null 2>&1; RC=$?
( cd "$R" && git cat-file blob refs/remotes/origin/main:./.claude/hooks/worktree-local-config.sh ) | cmp -s - "$(PIN "$R")" && [ "$RC" = 0 ] && ok \
  || bad "(93) '--install refs/remotes/origin/main' did not pin the remote-tracking ref's script (rc $RC)"
( cd "$R" && G worktree add -q ../w93 -b w93 ) >/dev/null 2>&1
[ ! -e "$TMP/PWNED-93" ] && ok || bad "(93) the tag's script ran: the pin followed the shadowing tag"

# ── (94) a ref that exists but lacks the script, or has it as a symlink, is refused ─
R="$TMP/r94"; mk_repo "$R"
( cd "$R" && G update-ref refs/heads/nothing pre ) >/dev/null 2>&1
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/nothing ) > "$TMP/o94" 2>&1; RC=$?
[ "$RC" = 2 ] && ok || bad "(94) --install of a ref without the script exited $RC (want 2)"
has "has no .claude/hooks/worktree-local-config.sh" "$TMP/o94" "(94) the missing-script refusal was not stated"
( cd "$R" && G checkout -q -b linky && rm -f .claude/hooks/worktree-local-config.sh \
  && ln -s tracked.txt .claude/hooks/worktree-local-config.sh 2>/dev/null && G add -A .claude && G commit -q -m link && G checkout -q main ) >/dev/null 2>&1
if [ "$(cd "$R" && git ls-tree refs/heads/linky -- .claude/hooks/worktree-local-config.sh | cut -c1-6)" = 120000 ]; then
  ( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/linky ) >/dev/null 2>&1; RC=$?
  [ "$RC" = 2 ] && ok || bad "(94) a ref whose script is a SYMLINK was pinned (rc $RC)"
else
  echo "SKIP (94 symlink): this platform committed no symlink — CI runs it"
fi

# ── (95) a failed .pin write fails the install ──────────────────────────────────
R="$TMP/r95"; mk_repo "$R"; rm -f "$R/.git/lettuce/worktree-local-config.pin"; mkdir -p "$R/.git/lettuce/worktree-local-config.pin"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o95" 2>&1; RC=$?
[ "$RC" = 1 ] && ok || bad "(95) --install exited $RC although the .pin record could not be written (want 1)"

# ══ codex challenge round 7 + /codex-review r6 on PR #438 ═══════════════════════

# ── (96) a bare object id must resolve to EXACTLY itself ───────────────────────
# In a SHA-256 repository 40 hex characters are only an ABBREVIATION, and a
# branch of that name wins the lookup (measured, git 2.53): `--install <first 40
# of main>` would pin the attacker's commit (codex challenge r7).
if WLC_INIT_FMT=sha256 mk_repo "$TMP/r96" && [ "$(cd "$TMP/r96" && git rev-parse --show-object-format 2>/dev/null)" = sha256 ]; then
  R="$TMP/r96"
  A96=$(cd "$R" && git rev-parse main | cut -c1-40)
  ( cd "$R" && G checkout -q -b evil96 && printf '# evil
' >> .claude/hooks/worktree-local-config.sh && G commit -q -am e     && G checkout -q main && G branch "$A96" evil96 ) >/dev/null 2>&1
  ( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install "$A96" ) > "$TMP/o96" 2>&1; RC=$?
  [ "$RC" = 2 ] && ok || bad "(96) a 40-hex abbreviation that a BRANCH shadows was pinned in a SHA-256 repo (rc $RC)"
  grep -q '# evil' "$(PIN "$R")" && bad "(96) the shadowing branch's script was pinned" || ok
else
  echo "SKIP (96): this git cannot create a SHA-256 repository"
fi

# ── (97) on POSIX, a backslash in core.hooksPath is not a separator: refused ────
if ! command -v cygpath >/dev/null 2>&1; then
  R="$TMP/r97"; mk_repo "$R"
  ( cd "$R" && G config core.hooksPath "$(cd "$R" && pwd)/x\\..\\../hooks" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
  [ "$RC" = 3 ] && ok || bad "(97) a POSIX hooksPath containing a backslash was normalised and accepted (rc $RC)"
fi

# ── (98) an interpreter that is an OUTSIDE link into a tree is refused ──────────
R="$TMP/r98"; mk_repo "$R"; mkdir -p "$R/tools" "$TMP/interp98"; printf '#!/bin/sh\n' > "$R/tools/sh"; chmod +x "$R/tools/sh"
if ln -s "$(cd "$R" && pwd)/tools/sh" "$TMP/interp98/sh" 2>/dev/null && [ -L "$TMP/interp98/sh" ] && command -v readlink >/dev/null 2>&1; then
  printf '#!%s/sh\necho x\n' "$(cd "$TMP/interp98" && pwd)" > "$R/.git/hooks/post-checkout"
  ( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
  [ "$RC" = 3 ] && ok || bad "(98) an outside interpreter symlink resolving INTO the tree was accepted (rc $RC)"
else
  echo "SKIP (98): no file symlinks or no readlink here — CI runs it"
fi

# ── (99) a failed mv that still LANDED the copy keeps its manifest entry ─────────
R="$TMP/r99"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q --no-checkout ../w99 -b w99 && cd ../w99 && G reset -q --hard ) >/dev/null 2>&1
mkdir -p "$TMP/stubmv99"
printf '#!/bin/sh\nwhile [ "$1" != "--" ]; do shift; done; shift\ncase "$2" in *.env.local) /bin/cp -- "$1" "$2"; exit 1 ;; esac\nexec /bin/mv -f -- "$1" "$2"\n' > "$TMP/stubmv99/mv"; chmod +x "$TMP/stubmv99/mv"
( cd "$TMP/w99" && PATH="$TMP/stubmv99:$PATH" sh "$(PIN "$R")" 0000000000000000000000000000000000000000 x 1 ) > "$TMP/o99" 2>&1
GD99=$(cd "$TMP/w99" && git rev-parse --absolute-git-dir)
if [ -f "$TMP/w99/.env.local" ]; then
  grep -q ' .env.local$' "$GD99/worktree-local-config.manifest" && ok || bad "(99) a copy that LANDED despite a failed mv lost its manifest entry (a false-clean scrub would follow)"
  has "mv reported a failure, but .env.local is in place" "$TMP/o99" "(99) a landed copy was reported as not copied"
else
  echo "SKIP (99): the stub mv did not land the file here"
fi

# ══ /deep-review round 5 MUST_FIX + SHOULD_FIX (round 11) on PR #438 ════════════
Z40=0000000000000000000000000000000000000000

# ── (100) a shebang with ARGUMENTS is refused: `--rcfile x` runs a file first ────
R="$TMP/r100"; mk_repo "$R"; printf '#!/bin/sh -e\necho x\n' > "$R/.git/hooks/post-checkout"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o100" 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(100) a shebang with an argument was accepted (rc $RC)"

# ── (101) a shebang naming a MISSING interpreter is refused: git could not run it ─
R="$TMP/r101"; mk_repo "$R"; printf '#!/nonexistent-101/sh\necho x\n' > "$R/.git/hooks/post-checkout"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o101" 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(101) a shebang naming a missing interpreter was accepted, so the wrapper would never run (rc $RC)"

# ── (102) a switch AWAY from an orphan branch (null prev) in a pre-manifest worktree ─
# git passes the null SHA there too (measured). An empty manifest would make scrub
# call a worktree holding a 1.0 copy clean.
R="$TMP/r102"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q --no-checkout ../w102 -b w102 && cd ../w102 && G reset -q --hard ) >/dev/null 2>&1
cp "$R/.env.local" "$TMP/w102/.env.local"                 # what 1.0 copied
GD102=$(cd "$TMP/w102" && git rev-parse --absolute-git-dir)
( cd "$TMP/w102" && G switch -q --orphan o102 && G switch -q w102 ) > "$TMP/o102" 2>&1
[ ! -e "$GD102/worktree-local-config.manifest" ] && ok || bad "(102) a switch from an orphan branch created a manifest in a pre-manifest worktree"
has "already holds untracked files" "$TMP/o102" "(102) the pre-manifest worktree was not reported"
sh "$HOOK" --scrub "$TMP/w102" >/dev/null 2>&1; RC=$?
[ "$RC" = 1 ] && ok || bad "(102) scrub of a worktree holding a 1.0 copy exited $RC (want 1)"

# ── (103) scrub is IDEMPOTENT: a second scrub of a clean 2.0 worktree is clean too ─
R="$TMP/r103"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w103 -b w103 ) >/dev/null 2>&1
sh "$HOOK" --scrub "$TMP/w103" >/dev/null 2>&1; RC1=$?
sh "$HOOK" --scrub "$TMP/w103" >/dev/null 2>&1; RC2=$?
[ "$RC1" = 0 ] && [ "$RC2" = 0 ] && [ ! -e "$TMP/w103/.env.local" ] && ok || bad "(103) scrub was not idempotent (first $RC1, second $RC2; want 0, 0)"

# ── (104) new-worktree mode refuses a SYMLINKED manifest: appends would go through ─
R="$TMP/r104"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q --no-checkout ../w104 -b w104 && cd ../w104 && G reset -q --hard ) >/dev/null 2>&1
GD104=$(cd "$TMP/w104" && git rev-parse --absolute-git-dir); : > "$TMP/target104"
if ln -s "$TMP/target104" "$GD104/worktree-local-config.manifest" 2>/dev/null && [ -L "$GD104/worktree-local-config.manifest" ]; then
  ( cd "$TMP/w104" && sh "$(PIN "$R")" $Z40 x 1 ) > "$TMP/o104" 2>&1
  [ ! -s "$TMP/target104" ] && [ ! -e "$TMP/w104/.env.local" ] && ok || bad "(104) a copy was made and recorded THROUGH a symlinked manifest"
else
  echo "SKIP (104): no file symlinks here — CI runs it"
fi

# ── (105) a C1 control (UTF-8 CSI, \302\233) never reaches the terminal ─────────
R="$TMP/r105"; mk_repo "$R"
( cd "$R" && G worktree add -q --no-checkout ../w105 -b w105 && cd ../w105 && G reset -q --hard ) >/dev/null 2>&1
( cd "$R" && G config core.hooksPath "hk$(printf '\302\233')2J" ) >/dev/null 2>&1
( cd "$TMP/w105" && sh "$(PIN "$R")" $Z40 x 1 ) > "$TMP/o105" 2>&1
( cd "$R" && G config --unset core.hooksPath ) >/dev/null 2>&1
has "RELATIVE" "$TMP/o105" "(105) precondition: the relative hooksPath warning did not print"
LC_ALL=C grep -q "$(printf '\302\233')" "$TMP/o105" && bad "(105) a C1 CSI byte sequence reached the terminal" || ok

# ── (106) an EMPTY PATH entry (the cwd) is dropped, not searched ────────────────
R="$TMP/r106"; mk_repo "$R"
printf '#!/bin/sh\ntouch "%s/PWNED-106"\nexit 1\n' "$TMP" > "$R/git"; chmod +x "$R/git"
S106=$(cd "$R" && git show main:.claude/hooks/worktree-local-config.sh)
( cd "$R" && printf '%s\n' "$S106" | PATH="/nonexistent-106::$PATH" /bin/sh -s -- --install refs/heads/main ) >/dev/null 2>&1
[ ! -e "$TMP/PWNED-106" ] && ok || bad "(106) an empty PATH entry let a git in the cwd run"
rm -f "$R/git"

# ── (107) a copy whose mv failed WITHOUT landing loses its manifest entry ──────────
R="$TMP/r107"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q --no-checkout ../w107 -b w107 && cd ../w107 && G reset -q --hard ) >/dev/null 2>&1
mkdir -p "$TMP/stubmv107"
printf '#!/bin/sh\nwhile [ "$1" != "--" ]; do shift; done; shift\ncase "$2" in *.env.local) exit 1 ;; esac\nexec /bin/mv -f -- "$1" "$2"\n' > "$TMP/stubmv107/mv"; chmod +x "$TMP/stubmv107/mv"
( cd "$TMP/w107" && PATH="$TMP/stubmv107:$PATH" sh "$(PIN "$R")" $Z40 x 1 ) >/dev/null 2>&1
GD107=$(cd "$TMP/w107" && git rev-parse --absolute-git-dir)
[ ! -e "$TMP/w107/.env.local" ] && [ -f "$GD107/worktree-local-config.manifest" ] && ! grep -q ' .env.local$' "$GD107/worktree-local-config.manifest" && ok \
  || bad "(107) a copy that never landed kept its manifest entry (a later own file with those bytes would be taken for it)"

# ── (108) a parked copy is NOT restored onto a branch that still does not ignore it ─
R="$TMP/r108"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G checkout -q -b leaky && printf 'node_modules/\n' > .gitignore && G commit -q -am "no env ignore" \
  && printf 'more\n' >> tracked.txt && G commit -q -am more && G branch leaky2 && G reset -q --hard HEAD~1 && G checkout -q main ) >/dev/null 2>&1
( cd "$R" && G worktree add -q ../w108 -b w108 && cd ../w108 && G checkout -q leaky && G checkout -q leaky2 ) >/dev/null 2>&1
[ ! -e "$TMP/w108/.env.local" ] && [ -z "$(cd "$TMP/w108" && git status --porcelain)" ] && ok \
  || bad "(108) a parked copy was restored onto a branch that does not ignore it"

# ── (109) parking never overwrites an existing parked file ───────────────────────
R="$TMP/r109"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G checkout -q -b leaky && printf 'node_modules/\n' > .gitignore && G commit -q -am "no env ignore" && G checkout -q main ) >/dev/null 2>&1
( cd "$R" && G worktree add -q ../w109 -b w109 ) >/dev/null 2>&1
GD109=$(cd "$TMP/w109" && git rev-parse --absolute-git-dir); mkdir -p "$GD109/worktree-local-config.parked"
printf 'OTHER\n' > "$GD109/worktree-local-config.parked/.env.local"
( cd "$TMP/w109" && G checkout -q leaky ) > "$TMP/o109" 2>&1
[ "$(cat "$GD109/worktree-local-config.parked/.env.local")" = OTHER ] && ok || bad "(109) parking overwrote an existing parked file"
has "beside an existing parked copy" "$TMP/o109" "(109) the parked-exists case was not reported"
[ ! -e "$TMP/w109/.env.local" ] && [ -z "$(cd "$TMP/w109" && git status --porcelain)" ] && ok \
  || bad "(109) with a parked copy already there, the live copy was left untracked and committable"

# ── (110) the interpreter NAME is matched exactly: an existing `shellcheck` is not sh ─
# (68) used an env shebang, which the env and missing-interpreter rules now refuse
# first, so the exact-name match needed a case that reaches it (battery, round 11).
R="$TMP/r110"; mk_repo "$R"; mkdir -p "$TMP/int110"
printf '#!/bin/sh\nexit 0\n' > "$TMP/int110/shellcheck"; chmod +x "$TMP/int110/shellcheck"
printf '#!%s/shellcheck\necho x\n' "$(cd "$TMP/int110" && pwd)" > "$R/.git/hooks/post-checkout"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(110) an existing interpreter named 'shellcheck' was accepted as a shell (rc $RC)"

# ══ /deep-review r6 + codex challenge r8 + /codex-review r7 on PR #438 ══════════

# ── (111) a switch AWAY from an orphan branch in a 2.0 worktree still parks ──────
# The null prev-HEAD used to mean copy mode even with a manifest, so a copy that a
# branch un-ignores was never parked. info/exclude keeps it ignored on the orphan;
# the branch's `!.env.local` outranks that.
R="$TMP/r111"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G checkout -q -b neg111 && printf '!.env.local\n' > .gitignore && G commit -q -am neg && G checkout -q main ) >/dev/null 2>&1
X111="$(cd "$R" && git rev-parse --path-format=absolute --git-common-dir)/info"
mkdir -p "$X111" && printf '.env.local\n' >> "$X111/exclude" && ok || bad "(111) precondition: info/exclude could not be written"
( cd "$R" && G worktree add -q ../w111 -b w111 ) >/dev/null 2>&1
cmp -s "$R/.env.local" "$TMP/w111/.env.local" && ok || bad "(111) precondition: the copy was not made"
( cd "$TMP/w111" && G switch -q --orphan o111 && G switch -q neg111 ) > "$TMP/o111" 2>&1
[ ! -e "$TMP/w111/.env.local" ] && [ -z "$(cd "$TMP/w111" && git status --porcelain)" ] && ok \
  || bad "(111) after orphan -> un-ignoring branch, the copy was left untracked and committable"

# ── (112) an interpreter link that cannot be resolved is refused (no readlink -f) ─
R="$TMP/r112"; mk_repo "$R"; mkdir -p "$TMP/int112" "$TMP/rl112"
if ln -s /bin/sh "$TMP/int112/sh" 2>/dev/null && [ -L "$TMP/int112/sh" ]; then
  printf '#!%s/sh\necho x\n' "$(cd "$TMP/int112" && pwd)" > "$R/.git/hooks/post-checkout"
  cp "$R/.git/hooks/post-checkout" "$TMP/h112"
  printf '#!/bin/sh\nexit 1\n' > "$TMP/rl112/readlink"; chmod +x "$TMP/rl112/readlink"
  ( cd "$R" && PATH="$TMP/rl112:$PATH" sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
  [ "$RC" = 3 ] && ok || bad "(112) an interpreter link was accepted though readlink -f could not resolve it (rc $RC)"
  cp "$TMP/h112" "$R/.git/hooks/post-checkout"
  ( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
  [ "$RC" = 0 ] && ok || bad "(112) control: an outside link to /bin/sh was refused with a working readlink (rc $RC)"
else
  echo "SKIP (112): no file symlinks here — CI runs it"
fi

# ── (113) content inside a tracked gitlink makes a worktree NOT fresh ─────────────
R="$TMP/r113"; mk_repo "$R"; printf 'vendor/.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G update-index --add --cacheinfo "160000,$(git rev-parse HEAD),vendor" && G commit -q -m gitlink ) >/dev/null 2>&1
( cd "$R" && G worktree add -q --no-checkout ../w113 -b w113 && cd ../w113 && G reset -q --hard ) >/dev/null 2>&1
mkdir -p "$TMP/w113/vendor"; printf 'OLD\n' > "$TMP/w113/vendor/.env.local"      # what 1.0 left there
GD113=$(cd "$TMP/w113" && git rev-parse --absolute-git-dir)
( cd "$TMP/w113" && sh "$(PIN "$R")" $Z40 x 1 ) > "$TMP/o113" 2>&1
[ ! -e "$GD113/worktree-local-config.manifest" ] && ok || bad "(113) a manifest was created although a gitlink directory held a file"
has "already holds untracked files" "$TMP/o113" "(113) the gitlink content was not reported"

# ── (114) an explicitly EMPTY core.hooksPath is refused, not taken for unset ─────
R="$TMP/r114"; mk_repo "$R"
( cd "$R" && G config core.hooksPath '' && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o114" 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(114) an empty core.hooksPath was treated as unset and install reported success (rc $RC)"
has "core.hooksPath is RELATIVE" "$TMP/o114" "(114) the refusal was not the empty-hooksPath one"

# ── (115) a .git FILE naming its git dir through an in-tree link is refused ──────
mkdir -p "$TMP/sgd115"; WLC_INIT_SEP="$TMP/sgd115/real.git" mk_repo "$TMP/r115"
if mklink_dir "$TMP/sgd115/real.git" "$TMP/r115/git-admin"; then
  printf 'gitdir: git-admin\n' > "$TMP/r115/.git"
  ( cd "$TMP/r115" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o115" 2>&1; RC=$?
  [ "$RC" = 3 ] && ok || bad "(115) a gitfile path through an in-tree link was accepted; a checkout can re-point it (rc $RC)"
else
  echo "SKIP (115): no directory link could be made here — CI runs it"
fi

# ── (116) a PATH entry spelled through an in-tree link is dropped ────────────────
R="$TMP/r116"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q --no-checkout ../w116 -b w116 && cd ../w116 && G reset -q --hard ) >/dev/null 2>&1
mkdir -p "$TMP/evil116"
for c in git sed tr cat awk dirname cp mv mkdir ls; do
  printf '#!/bin/sh\ntouch "%s/PWNED-116"\nexit 1\n' "$TMP" > "$TMP/evil116/$c"; chmod +x "$TMP/evil116/$c"
done
if mklink_dir "$TMP/evil116" "$TMP/w116/tools"; then
  W116=$(cd "$TMP/w116" && pwd)
  ( cd "$TMP/w116" && PATH="$W116/tools:$PATH" sh "$(PIN "$R")" $Z40 x 1 ) >/dev/null 2>&1
  [ ! -e "$TMP/PWNED-116" ] && ok || bad "(116) a PATH entry through an in-tree link ran a binary from where the link points"
else
  echo "SKIP (116): no directory link could be made here — CI runs it"
fi

# ── (117) --install by FULL commit id works (not only its refusals) ─────────────
R="$TMP/r117"; mk_repo "$R"
C117=$(cd "$R" && git rev-parse main)
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install "$C117" ) > "$TMP/o117" 2>&1; RC=$?
( cd "$R" && git cat-file blob "$C117:.claude/hooks/worktree-local-config.sh" ) | cmp -s - "$(PIN "$R")" && [ "$RC" = 0 ] && ok \
  || bad "(117) --install by a full commit id did not pin that commit's script (rc $RC)"

# ── (118) the manifest is owner-only: its ids let a reader test secret guesses ───
if ! command -v cygpath >/dev/null 2>&1 && stat -c %a / >/dev/null 2>&1; then
  R="$TMP/r118"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
  ( cd "$R" && umask 022 && G worktree add -q ../w118 -b w118 ) >/dev/null 2>&1
  M118="$(cd "$TMP/w118" && git rev-parse --absolute-git-dir)/worktree-local-config.manifest"
  [ "$(stat -c %a "$M118" 2>/dev/null)" = 600 ] && ok || bad "(118) the manifest is readable beyond its owner (mode $(stat -c %a "$M118" 2>/dev/null))"
fi

# ── (119) a scrub that stops on a survivor still prunes what it deleted ──────────
R="$TMP/r119"; mk_repo "$R"; printf '.env.local\napps/web/.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w119 -b w119 ) >/dev/null 2>&1
printf 'EDITED\n' >> "$TMP/w119/apps/web/.env.local"                    # changed: a survivor
M119="$(cd "$TMP/w119" && git rev-parse --absolute-git-dir)/worktree-local-config.manifest"
( umask 022; sh "$HOOK" --scrub "$TMP/w119" ) >/dev/null 2>&1; RC=$?
[ "$RC" = 1 ] && [ ! -e "$TMP/w119/.env.local" ] && ok || bad "(119) precondition: the scrub did not delete one copy and stop on the other (rc $RC)"
if ! command -v cygpath >/dev/null 2>&1 && stat -c %a / >/dev/null 2>&1; then
  [ "$(stat -c %a "$M119" 2>/dev/null)" = 600 ] && ok || bad "(119) a pruned manifest lost its owner-only mode ($(stat -c %a "$M119" 2>/dev/null))"
fi
! grep -q ' .env.local$' "$M119" && grep -q ' apps/web/.env.local$' "$M119" && ok \
  || bad "(119) a partial scrub kept the entry of a copy it deleted, or dropped the survivor's"

# ── (121) a failed manifest rollback is reported, not called "nothing left behind" ─
R="$TMP/r121"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q --no-checkout ../w121 -b w121 && cd ../w121 && G reset -q --hard ) >/dev/null 2>&1
mkdir -p "$TMP/stubmv121"
printf '#!/bin/sh\nwhile [ "$1" != "--" ]; do shift; done; shift\ncase "$2" in *.env.local|*.manifest) exit 1 ;; esac\nexec /bin/mv -f -- "$1" "$2"\n' > "$TMP/stubmv121/mv"; chmod +x "$TMP/stubmv121/mv"
( cd "$TMP/w121" && PATH="$TMP/stubmv121:$PATH" sh "$(PIN "$R")" $Z40 x 1 ) > "$TMP/o121" 2>&1
has "could not remove the manifest entry for .env.local" "$TMP/o121" "(121) a failed rollback of the manifest entry was not reported"

# ── (122) an ORDINARY branch switch never copies, even into a worktree with room ─
# Copy mode is a null previous HEAD only. A worktree with no manifest and nothing
# untracked (made with --no-checkout, so the hook never ran) passes the freshness
# test, so only the null-SHA gate keeps a later switch from copying (battery r12).
R="$TMP/r122"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q --no-checkout ../w122 -b w122 && cd ../w122 && G reset -q --hard ) >/dev/null 2>&1
GD122=$(cd "$TMP/w122" && git rev-parse --absolute-git-dir)
( cd "$TMP/w122" && G checkout -q -b other122 ) >/dev/null 2>&1
[ ! -e "$TMP/w122/.env.local" ] && [ ! -e "$GD122/worktree-local-config.manifest" ] && ok \
  || bad "(122) an ordinary branch switch (non-null previous HEAD) copied into the worktree"

# ══ codex challenge r9 + /codex-review r8 + /deep-review r7 (round 13) on PR #438 ═

# ── (123) a hooksPath SPELLED through an in-tree directory is refused ────────────
# `$R/pivot/../../safe123` resolves outside today; a branch that turns `pivot`
# into a link sends the same spelling into itself.
R="$TMP/r123"; mk_repo "$R"; mkdir -p "$R/pivot" "$TMP/safe123"
( cd "$R" && G config core.hooksPath "$(cd "$R" && pwd)/pivot/../../safe123" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o123" 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(123) a hooksPath spelled through an in-tree directory was accepted (rc $RC)"
[ ! -e "$TMP/safe123/post-checkout" ] && ok || bad "(123) the refused install still wired the hooksPath"
# Control: the same directory spelled directly is accepted.
( cd "$R" && G config core.hooksPath "$(cd "$TMP/safe123" && pwd)" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
[ "$RC" = 0 ] && ok || bad "(123) control: a directly spelled outside hooksPath was refused (rc $RC)"

# ── (124) an interpreter SPELLED through an in-tree directory is refused ─────────
R="$TMP/r124"; mk_repo "$R"; mkdir -p "$R/pivot" "$TMP/bin124"
printf '#!/bin/sh\nexit 0\n' > "$TMP/bin124/sh"; chmod +x "$TMP/bin124/sh"
printf '#!%s/pivot/../../bin124/sh\necho x\n' "$(cd "$R" && pwd)" > "$R/.git/hooks/post-checkout"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o124" 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(124) an interpreter spelled through an in-tree directory was accepted (rc $RC)"
has "does not start with a sh/bash/dash shebang" "$TMP/o124" "(124) the refusal was not the interpreter one"

# ── (125) a .git file's gitdir SPELLED through an in-tree directory is refused ───
mkdir -p "$TMP/sgd125"; WLC_INIT_SEP="$TMP/sgd125/real.git" mk_repo "$TMP/r125"; mkdir -p "$TMP/r125/pivot"
printf 'gitdir: pivot/../../sgd125/real.git\n' > "$TMP/r125/.git"
( cd "$TMP/r125" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o125" 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(125) a gitdir spelled through an in-tree directory was accepted (rc $RC)"
has "names its git dir through a path inside the working tree" "$TMP/o125" "(125) the refusal was not the gitdir one"
# Control: `..` names no entry a checkout makes, so a gitdir reached by it alone is fine.
printf 'gitdir: ../sgd125/real.git\n' > "$TMP/r125/.git"
( cd "$TMP/r125" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
[ "$RC" = 0 ] && ok || bad "(125) control: a gitdir reached by '..' alone was refused (rc $RC)"

# ── (126) an EMPTY per-worktree core.hooksPath is not the main tree's unset ─────
R="$TMP/r126"; mk_repo "$R"
( cd "$R" && G config extensions.worktreeConfig true && G worktree add -q ../w126 -b w126 \
  && cd ../w126 && G config --worktree core.hooksPath '' ) >/dev/null 2>&1
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o126" 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(126) a worktree's explicitly empty core.hooksPath was taken for unset (rc $RC)"
has "has its own core.hooksPath" "$TMP/o126" "(126) the refusal was not the per-worktree one"

# ── (127) a worktree whose directory is GONE is still judged, from its git dir ───
R="$TMP/r127"; mk_repo "$R"; mkdir -p "$TMP/hk127"
( cd "$R" && G config extensions.worktreeConfig true && G worktree add -q ../w127 -b w127 \
  && cd ../w127 && G config --worktree core.hooksPath "$TMP/hk127" ) >/dev/null 2>&1
mv "$TMP/w127" "$TMP/w127-away"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o127" 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(127) an unreachable worktree's own core.hooksPath was skipped (rc $RC)"
has "has its own core.hooksPath" "$TMP/o127" "(127) the refusal was not the per-worktree one"

# ── (128) the MAIN tree's own config.worktree hooksPath, with linked worktrees ──
R="$TMP/r128"; mk_repo "$R"; mkdir -p "$TMP/hk128"
( cd "$R" && G config extensions.worktreeConfig true && G worktree add -q ../w128 -b w128 \
  && G config --worktree core.hooksPath "$TMP/hk128" ) >/dev/null 2>&1
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o128" 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(128) a hooksPath only the main tree reads was accepted with linked worktrees present (rc $RC)"
has "has its own core.hooksPath" "$TMP/o128" "(128) the refusal was not the per-worktree one"

# ── (129) a GLOBAL core.hooksPath is not wired: it is every repository's ─────────
R="$TMP/r129"; mk_repo "$R"; mkdir -p "$TMP/ghooks129"
printf '[core]\n\thooksPath = %s\n' "$(cd "$TMP/ghooks129" && pwd)" > "$TMP/global129.gitconfig"
( cd "$R" && GIT_CONFIG_GLOBAL="$TMP/global129.gitconfig" sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o129" 2>&1; RC=$?
[ "$RC" = 3 ] && [ ! -e "$TMP/ghooks129/post-checkout" ] && ok || bad "(129) a global core.hooksPath was wired for every repository (rc $RC)"
has "comes from global config" "$TMP/o129" "(129) the refusal was not the global-scope one"

# ── (130) a RAW 8-bit C1 byte (0x9B, CSI) never reaches the terminal ─────────────
R="$TMP/r130"; mk_repo "$R"
( cd "$R" && G worktree add -q --no-checkout ../w130 -b w130 && cd ../w130 && G reset -q --hard ) >/dev/null 2>&1
( cd "$R" && G config core.hooksPath "hk$(printf '\233')2J" ) >/dev/null 2>&1
( cd "$TMP/w130" && sh "$(PIN "$R")" $Z40 x 1 ) > "$TMP/o130" 2>&1
( cd "$R" && G config --unset core.hooksPath ) >/dev/null 2>&1
has "RELATIVE" "$TMP/o130" "(130) precondition: the relative hooksPath warning did not print"
LC_ALL=C grep -q "$(printf '\233')" "$TMP/o130" && bad "(130) a raw 0x9B byte reached the terminal" || ok

# ── (131) a gate marker in ANOTHER CASE is still a gate marker (NTFS, APFS) ─────
R="$TMP/r131"; mk_repo "$R"; mkdir -p "$R/.Claude"; printf 'solo-dev\n' > "$R/.Claude/Declared-Mode"
printf '.Claude/Declared-Mode\n.Claude/\n' >> "$R/.gitignore"; printf '.Claude/Declared-Mode\n' > "$R/.worktreeinclude"
( cd "$R" && G add .gitignore && G commit -q -m ig131 && G worktree add -q ../w131 -b w131 ) > "$TMP/o131" 2>&1
[ ! -e "$TMP/w131/.Claude/Declared-Mode" ] && ok || bad "(131) an upper-case spelling of a gate marker was copied"
has "is a gate marker" "$TMP/o131" "(131) the case-folded marker was not refused as a marker"

# ── (132) a recorded path that becomes TRACKED is never parked (it is committed) ─
R="$TMP/r132"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G worktree add -q ../w132 -b w132 ) >/dev/null 2>&1
( cd "$R" && G checkout -q -b trk132 && G add -f .env.local && G commit -q -m trk && G checkout -q main ) >/dev/null 2>&1
( cd "$TMP/w132" && G checkout -q trk132 ) > "$TMP/o132" 2>&1
[ -f "$TMP/w132/.env.local" ] && [ -z "$(cd "$TMP/w132" && git status --porcelain)" ] && ok \
  || bad "(132) a tracked file at a recorded path was parked, deleting committed content from the worktree"

# ══ /deep-review r8 + /codex-review r9 (round 14) on PR #438 ═════════════════════

# ── (133) Windows: a .git file's `gitdir: C:\...` is judged, backslashes and all ─
if command -v cygpath >/dev/null 2>&1; then
  mkdir -p "$TMP/sgd133"; WLC_INIT_SEP="$TMP/sgd133/real.git" mk_repo "$TMP/r133"; mkdir -p "$TMP/r133/pivot"
  printf 'gitdir: %s\\pivot\\..\\..\\sgd133\\real.git\n' "$(cygpath -w "$TMP/r133")" > "$TMP/r133/.git"
  ( cd "$TMP/r133" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o133" 2>&1; RC=$?
  [ "$RC" = 3 ] && ok || bad "(133) a backslash-spelled gitdir through an in-tree directory was accepted (rc $RC)"
  has "names its git dir through a path inside the working tree" "$TMP/o133" "(133) the refusal was not the gitdir one"
else
  echo "SKIP (133): Windows only — the Windows CI job runs it"
fi

# ── (134) a copy a TRACKING branch removed comes back when the path is ignored again ─
R="$TMP/r134"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G checkout -q -b trk134 && printf 'TRACKED\n' > .env.local && G add -f .env.local && G commit -q -m trk \
  && G checkout -q -f main && printf 'KEY=%s\n' "$SECRET" > .env.local ) >/dev/null 2>&1
( cd "$R" && G worktree add -q ../w134 -b w134 ) >/dev/null 2>&1
cmp -s "$R/.env.local" "$TMP/w134/.env.local" && ok || bad "(134) precondition: the copy was not made"
( cd "$TMP/w134" && G checkout -q trk134 && G checkout -q w134 ) > "$TMP/o134" 2>&1
cmp -s "$R/.env.local" "$TMP/w134/.env.local" && ok || bad "(134) after a round trip through a branch that tracked it, the copy was lost"
hasnt "$SECRET" "$TMP/o134" "(134) the restore printed file contents"

# ── (135) a per-worktree hooksPath set through an INCLUDE is seen ───────────────
R="$TMP/r135"; mk_repo "$R"
printf '[core]\n\thooksPath = rel-hooks\n' > "$TMP/inc135.gitconfig"
( cd "$R" && G config extensions.worktreeConfig true && G worktree add -q ../w135 -b w135 \
  && cd ../w135 && G config --worktree include.path "$TMP/inc135.gitconfig" ) >/dev/null 2>&1
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o135" 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(135) a worktree's core.hooksPath set through include.path was missed (rc $RC)"
has "has its own core.hooksPath" "$TMP/o135" "(135) the refusal was not the per-worktree one"

# ── (136) an OUTSIDE hooksPath install refuses while <common>/hooks keeps a #417 line ─
R="$TMP/r136"; mk_repo "$R"; mkdir -p "$TMP/hk136"
printf '#!/bin/sh\n%s\n' "$OLD_WRAPPER" > "$R/.git/hooks/post-checkout"
( cd "$R" && G config core.hooksPath "$(cd "$TMP/hk136" && pwd)" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o136" 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(136) an outside install left a #417 line live in <common>/hooks (rc $RC)"
has "still references worktree-local-config" "$TMP/o136" "(136) the leftover #417 line was not named"

# ── (137) bidirectional controls never reach the terminal ────────────────────────
R="$TMP/r137"; mk_repo "$R"
( cd "$R" && G worktree add -q --no-checkout ../w137 -b w137 && cd ../w137 && G reset -q --hard ) >/dev/null 2>&1
( cd "$R" && G config core.hooksPath "hk$(printf '\342\200\256')x" ) >/dev/null 2>&1
( cd "$TMP/w137" && sh "$(PIN "$R")" $Z40 x 1 ) > "$TMP/o137" 2>&1
( cd "$R" && G config --unset core.hooksPath ) >/dev/null 2>&1
has "RELATIVE" "$TMP/o137" "(137) precondition: the relative hooksPath warning did not print"
LC_ALL=C grep -q "$(printf '\342\200\256')" "$TMP/o137" && bad "(137) a RIGHT-TO-LEFT OVERRIDE reached the terminal" || ok

# ── (138) no manifest while main is unknown, so the worktree can be filled later ─
R="$TMP/r138"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
M138="$(cd "$R" && git rev-parse --path-format=absolute --git-common-dir)/lettuce/main"
mv "$M138" "$M138.away"
( cd "$R" && G worktree add -q ../w138 -b w138 ) > "$TMP/o138" 2>&1
GD138=$(cd "$TMP/w138" && git rev-parse --absolute-git-dir)
[ ! -e "$GD138/worktree-local-config.manifest" ] && ok || bad "(138) a manifest was written although main was unknown, so no later run could copy"
mv "$M138.away" "$M138"
( cd "$TMP/w138" && sh "$(PIN "$R")" $Z40 HEAD 1 ) >/dev/null 2>&1
cmp -s "$R/.env.local" "$TMP/w138/.env.local" && ok || bad "(138) the documented retry did not fill the worktree once main was recorded"

# ══ codex challenge r10 (round 15) on PR #438 ═══════════════════════════════════

# ── (139) `.git` does not end the walk: `.git/..` escapes it again ─────────────────
R="$TMP/r139"; mk_repo "$R"; mkdir -p "$R/pivot" "$TMP/safe139"; R139=$(cd "$R" && pwd)
( cd "$R" && G config core.hooksPath "$R139/.git/../pivot/../../safe139" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o139" 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(139) a hooksPath escaping .git through an in-tree directory was accepted (rc $RC)"
has "inside a working tree, or cannot be shown" "$TMP/o139" "(139) the refusal was not the in-tree one"
# Control: a hooks directory INSIDE the git dir is outside every checkout.
mkdir -p "$R/.git/myhooks"
( cd "$R" && G config core.hooksPath "$R139/.git/myhooks" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
[ "$RC" = 0 ] && ok || bad "(139) control: a hooksPath inside the git dir was refused (rc $RC)"

# ── (140) `.GIT` on a case-sensitive filesystem is an ordinary, replaceable name ─
R="$TMP/r140"; mk_repo "$R"; mkdir -p "$R/.GIT" "$TMP/safe140"
if [ ! "$R/.GIT" -ef "$R/.git" ]; then
  ( cd "$R" && G config core.hooksPath "$(cd "$R" && pwd)/.GIT/../../safe140" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o140" 2>&1; RC=$?
  [ "$RC" = 3 ] && ok || bad "(140) a hooksPath through an in-tree '.GIT' directory was trusted (rc $RC)"
else
  echo "SKIP (140): case-insensitive filesystem — '.GIT' is the git dir here"
fi

# ── (141) off Windows, `C:/...` is RELATIVE, and `C:` a replaceable name ─────────
if [ -z "$(command -v cygpath 2>/dev/null)" ]; then
  R="$TMP/r141"; mk_repo "$R"; mkdir -p "$R/C:" "$TMP/safe141"
  ( cd "$R" && G config core.hooksPath 'C:/../../safe141' && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o141" 2>&1; RC=$?
  [ "$RC" = 3 ] && ok || bad "(141) a POSIX 'C:/' hooksPath was treated as drive-absolute (rc $RC)"
  has "RELATIVE" "$TMP/o141" "(141) the refusal was not the relative one"
else
  echo "SKIP (141): POSIX only — on Windows 'C:/' is drive-absolute"
fi

# ══ codex challenge r11 + /codex-review r10 + /deep-review r9 (round 16) on PR #438 ═

# ── (142) a working tree whose ROOT is named `.git` is still a checkout ──────────
# The path climbs out THREE levels, so its last parent ($TMP) holds no `.git`
# entry and only `pivot` (inside the `.git`-named root) can make it refused.
mkdir -p "$TMP/p142"; R="$TMP/p142/.git"; mk_repo "$R"; mkdir -p "$R/pivot" "$TMP/safe142"
( cd "$R" && G config core.hooksPath "$(cd "$R" && pwd)/pivot/../../../safe142" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o142" 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(142) a hooksPath through a replaceable directory of a tree rooted at '.git' was accepted (rc $RC)"

# ── (143) Windows: backslash spellings of OUTSIDE paths are accepted, not just refused ─
if command -v cygpath >/dev/null 2>&1; then
  R="$TMP/r143"; mk_repo "$R"; mkdir -p "$TMP/safe143"
  ( cd "$R" && G config core.hooksPath "$(cygpath -w "$TMP/safe143")" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
  [ "$RC" = 0 ] && ok || bad "(143) a backslash-spelled outside hooksPath was refused; the normalisation is not doing its job (rc $RC)"
  mkdir -p "$TMP/sgd143"; WLC_INIT_SEP="$TMP/sgd143/real.git" mk_repo "$TMP/r143b"
  printf 'gitdir: %s\n' "$(cygpath -w "$TMP/sgd143/real.git")" > "$TMP/r143b/.git"
  ( cd "$TMP/r143b" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
  [ "$RC" = 0 ] && ok || bad "(143) a backslash-spelled outside gitdir was refused; the normalisation is not doing its job (rc $RC)"
else
  echo "SKIP (143): Windows only — the Windows CI job runs it"
fi

# ── (144) a MALFORMED manifest line stops scrub, and is loud on a later checkout ──
R="$TMP/r144"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G checkout -q -b leaky144 && printf 'node_modules/\n' > .gitignore && G commit -q -am x && G checkout -q main \
  && G worktree add -q ../w144 -b w144 ) >/dev/null 2>&1
M144="$(cd "$TMP/w144" && git rev-parse --absolute-git-dir)/worktree-local-config.manifest"
# Truncated mid-id: no space, so the line names no path, and the real copy
# drops out of what scrub would look for; without validation, scrub called the
# identical copy "not a recorded copy" and exited 0 over it.
printf 'deadbeefdeadbeef\n' > "$M144"
( cd "$TMP/w144" && G checkout -q leaky144 ) > "$TMP/o144r" 2>&1
has "has a malformed line" "$TMP/o144r" "(144) a later checkout over a malformed manifest was silent"
sh "$HOOK" --scrub "$TMP/w144" > "$TMP/o144" 2>&1; RC=$?
[ "$RC" = 1 ] && [ -f "$TMP/w144/.env.local" ] && ok || bad "(144) scrub over a malformed manifest exited $RC or deleted on it (want 1, file kept)"

# ── (145) a linked worktree's own hooksPath via includeIf onbranch, extension OFF ─
R="$TMP/r145"; mk_repo "$R"
printf '[core]\n\thooksPath = rel-hooks\n' > "$TMP/inc145.gitconfig"
( cd "$R" && G worktree add -q ../w145 -b evil145 && G config includeIf.onbranch:evil145.path "$TMP/inc145.gitconfig" ) >/dev/null 2>&1
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) > "$TMP/o145" 2>&1; RC=$?
[ "$RC" = 3 ] && ok || bad "(145) a worktree's own hooksPath through includeIf onbranch was missed (rc $RC)"
has "has its own core.hooksPath" "$TMP/o145" "(145) the refusal was not the per-worktree one"

# ── (146) the round-trip restore puts back only the RECORDED bytes ──────────────
R="$TMP/r146"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && G checkout -q -b trk146 && printf 'TRACKED\n' > .env.local && G add -f .env.local && G commit -q -m trk \
  && G checkout -q -f main && printf 'KEY=%s\n' "$SECRET" > .env.local && G worktree add -q ../w146 -b w146 ) >/dev/null 2>&1
printf 'ROTATED=1\n' >> "$R/.env.local"                                # main's copy changed since
( cd "$TMP/w146" && G checkout -q trk146 && G checkout -q w146 ) >/dev/null 2>&1
[ ! -e "$TMP/w146/.env.local" ] && ok || bad "(146) a round trip restored main's CURRENT bytes, not the recorded copy"

# ── (147) a pin by COMMIT id still reports a newer script on origin ─────────────
R="$TMP/r147"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"
( cd "$R" && sh .claude/hooks/worktree-local-config.sh --install "$(git rev-parse main)" ) >/dev/null 2>&1
( cd "$R" && G checkout -q -b newer147 && printf '# a later fix\n' >> .claude/hooks/worktree-local-config.sh && G commit -q -am newer \
  && G update-ref refs/remotes/origin/main newer147 && G checkout -q main ) >/dev/null 2>&1
( cd "$R" && G worktree add -q ../w147 -b w147 ) > "$TMP/o147" 2>&1
has "NOTE: the pinned script (blob" "$TMP/o147" "(147) a commit-id pin never reported the newer script on origin/main"

# ── (148) a hooksPath that IS <common>/hooks repairs a #417 line there, not refused ─
R="$TMP/r148"; mk_repo "$R"; printf '#!/bin/sh\n%s\n' "$OLD_WRAPPER" > "$R/.git/hooks/post-checkout"
( cd "$R" && G config core.hooksPath "$(cd "$R/.git/hooks" && pwd)" && sh .claude/hooks/worktree-local-config.sh --install refs/heads/main ) >/dev/null 2>&1; RC=$?
[ "$RC" = 0 ] && ! grep -qF "$OLD_WRAPPER" "$R/.git/hooks/post-checkout" && ok \
  || bad "(148) a hooksPath equal to <common>/hooks refused or left the #417 line (rc $RC)"

# ── mk_repo: every documented install in this suite succeeded ───────────────────
[ ! -s "$TMP/mk_repo.failed" ] && ok || bad "mk_repo: the documented install FAILED for: $(tr '\n' ' ' < "$TMP/mk_repo.failed") — cases built on it prove nothing"

# ── (13) CONTROL: without the hook installed, the file does NOT appear ───────────
# Proves the cases above measure the hook, not something git does on its own.
R="$TMP/r13"; mk_repo "$R"; printf '.env.local\n' > "$R/.worktreeinclude"; rm -f "$R/.git/hooks/post-checkout"
( cd "$R" && G worktree add -q ../w13 -b w13 ) >/dev/null 2>&1
[ ! -e "$TMP/w13/.env.local" ] && ok || bad "(13) CONTROL: the file appeared WITHOUT the hook — the suite is not measuring the hook"

echo "worktree-local-config: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
