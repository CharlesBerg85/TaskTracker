#!/usr/bin/env bash
# Mutation battery for worktree-local-config.sh (#416). Each mutant removes ONE
# protection; the suite must FAIL against every one. A surviving mutant means the
# suite cannot see that defect — which is how case (8) was found testing nothing:
# the fresh-clone filter survived until the case committed its .worktreeinclude.
set -u
cd "$(dirname "$0")/../../.." || exit 1
H=".claude/hooks/worktree-local-config.sh"
T=".claude/hooks/tests/worktree-local-config.test.sh"
M="$(mktemp -d)"; trap 'rm -rf "$M"' EXIT
KILLED=0; SURVIVED=0
# A per-run ceiling: a mutant that makes the suite HANG would otherwise stall the
# battery and CI forever; the timeout turns it into NO RESULT, which fails
# (deep-review r4). Absent `timeout` (stock macOS), runs are unbounded.
TO=; command -v timeout >/dev/null 2>&1 && TO="timeout 900"

# score <name> <suite exit status> <suite output>: KILLED only on a real result
# line with failures from a run that ENDED on its own. A run that timed out or was
# killed (status 124 and up) is not a measurement even if it printed a result
# line first (codex-review r8, deep-review r8: the status was recorded, then not
# used), and an unmeasured mutant counts with the survivors, so it fails.
score() {
  out=$(printf '%s\n' "$3" | tail -1)
  if [ "$2" -ge 124 ]; then
    echo "MUTANT $1: NO RESULT — the suite timed out or was killed (exit $2; $out)"; SURVIVED=$((SURVIVED + 1)); return
  fi
  case "$out" in
    *", 0 failed") echo "MUTANT $1: SURVIVED ($out)"; SURVIVED=$((SURVIVED + 1)) ;;
    *" passed, "[0-9]*" failed") KILLED=$((KILLED + 1)) ;;
    *) echo "MUTANT $1: NO RESULT — the suite did not finish ($out)"; SURVIVED=$((SURVIVED + 1)) ;;
  esac
}

run() { # <name> <sed-expression>
  # `-i.bak` then delete, NOT bare `-i`: BSD/macOS sed reads the next argument as
  # a backup suffix, so a bare `-i` applies no mutation and every mutant reads as
  # a stale survivor there (#417 round 3 advisory). This spelling works on both.
  cp "$H" "$M/$1.sh"; sed -i.bak "$2" "$M/$1.sh" && rm -f "$M/$1.sh.bak"
  # A sed that matched nothing yields an unmutated copy that "survives" for the
  # wrong reason — refuse it as a broken mutant instead of counting it.
  if cmp -s "$H" "$M/$1.sh"; then echo "MUTANT $1: sed changed nothing — the battery is stale"; SURVIVED=$((SURVIVED + 1)); return; fi
  # The suite's OWN exit status, not a pipeline's (2026-09-27: an accidental kill
  # of one run would have scored it killed).
  full=$(WLC_HOOK="$M/$1.sh" $TO bash "$T" 2>&1)
  score "$1" "$?" "$full"
}

run no-null-sha-gate 's/^if { \[ "\${1:-}" != "\$NULL_SHA" \] \&\& \[ "\${1:-}" != "\$NULL_SHA256" \]; }/if { false; }/'
run no-main-refusal  's/^  if \[ "\$wt_gd" = "\$common" \]; then$/  if false; then/'
# The four protections #417 round 1 added — each must have a case that sees it go.
run no-root-check    's/^  if \[ "\$wt_abs" != "\$wt_top" \]; then$/  if false; then/'
run no-dest-ignore   's/^  if ! top_git check-ignore -q -- "\$f"; then$/  if false; then/'
run scrub-tracked    's/^    if wt_git ls-files --error-unmatch -- "\$f" >\/dev\/null 2>&1; then$/    if false; then/'
run no-ignore-check  's/^  if ! main_git check-ignore -q -- "\$f"; then$/  if false; then/'
run prints-contents  's/^    copied=\$((copied + 1)); say "copied \$f"$/    copied=$((copied + 1)); say "copied $f"; cat "$top\/$f" >\&2/'
run overwrites       's/^  { \[ -e "\$top\/\$f" \] || \[ -L "\$top\/\$f" \]; } \&\& continue$/  :/'
run globs-allowed    "s/^      '!'\\*|\\*'\\*'\\*|\\*'?'\\*|\\*'\\['\\*) .*/      '!'*) continue ;;/"
run no-clone-filter  's/^\[ "\$gitdir" = "\$common" \] \&\& exit 0 .*$/:/'

# #417 round 3 — a failed scrub must not exit 0, and SHA-256's null ID must fire.
run scrub-fail-silent 's/^  \[ "\$survived" -eq 0 \] || { say "FAILED: .*$/  :/'
run no-sha256        's/ \&\& \[ "\${1:-}" != "\$NULL_SHA256" \]; }/; }/'

# ── 2026-09-26: LAA 1.4 codex challenge BLOCK + Marketplace hooksPath ──────────
# The pinned-path check: the trusted script must refuse to run from a working tree.
run no-pinned-check  's/^if \[ "\$self" != "\$pin" \]; then$/if false; then/'
# --install must pin the COMMITTED blob at the named ref, not the working file.
run pin-working-file 's/^  if top_git cat-file blob "\$blob" > "\$_tmp" \&\& /  if cat "$top\/$SCRIPT_REL" > "$_tmp" \&\& /'
# --install must replace the #417 line, not leave it beside the new one.
run keep-old-wrapper 's/^      l == old || l == new { next }$/      l == new { next }/'
# HIGH 1: a later checkout must re-check every copy (park the un-ignored ones).
run no-reconcile     's/^  \[ -f "\$manifest" \] || exit 0$/  exit 0/'
# HIGH 2: --scrub must delete what the MANIFEST recorded.
run no-manifest-scrub 's/^    if is_recorded_copy "\$wt_top" "\$f"; then why=manifest$/    if false; then why=manifest/'
run scrub-no-parked  's/^  if \[ -e "\$parked" \]; then$/  if false; then/'
# HIGH 3: never write through a linked parent (copy) or delete through one (scrub).
run copy-follows-links 's/^  if ! safe_parent "\$top" "\$f" 0; then$/  if false; then/'
run scrub-follows-links 's/^    if ! safe_parent "\$wt_top" "\$f" 0; then$/    if false; then/'
# HIGH 4: main is the RECORD --install writes (<common>/lettuce/main), never derived.
run guessed-main     's/^  \[ -f "\$_mf" \] || return 1$/  main=$(dirname "$common"); return 0/'
run no-main-validate 's/^  \[ "\$(own_gitdir "\$main")" = "\$common" \]$/  :/'
# Gate markers are never copied.
run no-gate-marker   's/^  if is_gate_marker "\$f"; then$/  if false; then/'
run marker-no-normalise 's/^        \.\/\*) _line=\${_line#\.\/} ;;$/        .\/\*) break ;;/'
# A relative core.hooksPath is warned about when a worktree is created.
run no-hookspath-warn 's/^warn_hookspath "$top"$/:/'

# ── codex security challenge, round 2 ────────────────────────────────────────
# --install must REFUSE, not warn, under a hooks dir a checkout can replace.
run install-warns-only 's/^      exit 3 ;;$/      : ;;/'
run variant-survives 's/^    if awk -v new="\$WRAPPER" .{ l = \$0; sub.* "\$hook.wlc.\$\$"; then$/    if false; then/'
run no-sep-reject    's/^      \*\\\\\*|\*:\*) say /      ZZZ) say /'
run no-83-reject     "s/^      \\*'~'\\[0-9\\]\\*) say /      ZZZ) say /"
[ -L "$M/fprobe" ] || { ln -s "$M/nowhere-file" "$M/fprobe" 2>/dev/null; }
if [ -L "$M/fprobe" ]; then
  run list-symlink-ok  's/^\[ -L "\$list" \] \&\& { say/false \&\& { say/'
else
  echo "MUTANT list-symlink-ok: SKIPPED — no file symlinks on this platform (CI runs it)"
fi
run say-raw          "s/^say() { .*/say() { printf 'worktree-local-config: %s\\\\n' \"\\\$*\" >\\&2; }/"
run path-unsanitised 's/^\[ -n "\$_p" \] \&\& { PATH=\$_p; export PATH; command -v git/[ -n "$_p" ] \&\& { command -v git/'
# (scrub-drops-blank retired: since codex challenge r4 a whitespace-only name is
# refused at the list, so no such entry can reach the manifest for `awk NF` to drop.)
# A component ending in '.' or ' ' is refused at the list (case 39 on Linux, 31/41).
run trailing-dot-ok   's/^      \*\[.\\ \]\/\*|\*\[.\\ \]) say "skipping .*$/      ZZZ) continue ;;/'

# ── /codex-review round 1 on PR #438 ──────────────────────────────────────────
run gitdir-in-tree    's/^  if \[ "\$_hit" = "\$_hc" \]; then HP_STATE=outside$/  if false; then HP_STATE=outside/'
run manifest-after    's/^     \&\& printf .%s %s\\n. "\$_oid" "\$f" >> "\$manifest" \&\& mv -f -- "\$_tmp" "\$top\/\$f"; then$/     \&\& mv -f -- "$_tmp" "$top\/$f"; then/'
# Case (42) needs a FILE symlink, which Git Bash on Windows cannot make.
ln -s "$M/nowhere-file" "$M/fprobe" 2>/dev/null
if [ -L "$M/fprobe" ]; then
  run scrub-list-link 's/^    \[ -L "\$list" \] \&\& { say "REFUSED to read/    false \&\& { say "REFUSED to read/'
else
  echo "MUTANT scrub-list-link: SKIPPED — no file symlinks on this platform (CI runs it)"
fi

# ── /deep-review round 1 on PR #438 ───────────────────────────────────────────
run scrub-trusts-path   's/^    if is_recorded_copy "\$wt_top" "\$f"; then why=manifest$/    if in_manifest "$f"; then why=manifest/'
run park-trusts-path    's/^      if ! is_recorded_copy "\$top" "\$f"; then$/      if false; then/'
run undecidable-deleted 's/^    elif in_manifest "\$f"; then$/    elif false; then/'
run outside-printed     's/^  if \[ "\$HP_STATE" = outside \]; then hookdir=\$HP_ABS; else/  if [ "$HP_STATE" = outside ]; then exit 0; hookdir=$HP_ABS; else/'
run dup-wrapper         's/^      l == old || l == new { next }$/      l == old { next }/'
run no-pin-notice       's/^  \[ -n "\$_pinblob" \] \&\& \[ "\$_cur" != "\$_pinblob" \] \&\& say/  false \&\& say/'
run new-markers-missed  's/^    \.claude\/current-ticket|\.claude\/pickup-observations\.jsonl|\.claude\/active-corrections) return 0 ;;$/    ZZZ) return 0 ;;/'
run park-link-guard     's/^    safe_parent "\$top" "\$f" 0 || { say "WARNING: \$f sits under/    true || { say "WARNING: $f sits under/'
# Case (48) needs a filesystem where a file can lack its execute bit.
printf '#!/bin/sh\n' > "$M/xprobe"   # hook-shaped: Git Bash calls any #! file executable
if [ ! -x "$M/xprobe" ]; then
  run chmod-ignored     's/^  chmod +x "\$hook" 2>\/dev\/null; \[ -x "\$hook" \] || {/  chmod +x "$hook" 2>\/dev\/null; true || {/'
else
  echo "MUTANT chmod-ignored: SKIPPED — every file reads as executable on this platform (CI runs it)"
fi

# ── codex security challenge round 3 + /codex-review r2 on PR #438 ─────────────
run empty-path-ok        's/^if \[ -z "\$_p" \] || \[ -n "\$_nogit" \]; then$/if false; then/'
run scrub-marker-deleted 's/^    if is_gate_marker "\$f"; then$/    if false; then/'
run ignored-before-changed 's/^    elif in_manifest "\$f"; then$/    elif wt_git check-ignore -q -- "$f"; then why=ignored; elif in_manifest "$f"; then/'
run legacy-spared        's/^    elif \[ ! -f "\$manifest" \]; then$/    elif false; then/'
run nonascii-ok          "s/^    if \[ -n \"\\\$(printf '%s' \"\\\$_line\" | LC_ALL=C tr -d '\\\\040-\\\\176')\" \]; then\$/    if false; then/"
# Cases (52) and (58) need FILE symlinks.
[ -L "$M/fprobe" ] || { ln -s "$M/nowhere-file" "$M/fprobe" 2>/dev/null; }
if [ -L "$M/fprobe" ]; then
  run hook-link-ok       's/^  if \[ -L "\$hookdir" \] || \[ -L "\$hook" \]; then$/  if false; then/'
  run source-link-ok     's/^  if \[ -L "\$main\/\$f" \]; then$/  if false; then/'
else
  echo "MUTANT hook-link-ok, source-link-ok: SKIPPED — no file symlinks on this platform (CI runs them)"
fi

# ── /deep-review round 2 on PR #438 ───────────────────────────────────────────
run wrapper-appended     's/^      NR == 1 { print l; print new; next }$/      NR == 1 { print l; next } END { print new }/'
run shebang-any          's/^      \*) say "REFUSED: \$hook does not start with a sh\/bash\/dash shebang/      ZZZ) say "REFUSED: $hook does not start with a sh\/bash\/dash shebang/'
run crlf-blind           's/^      { l = \$0; sub(\/\\r\$\/, "", l) }$/      { l = $0 }/'
run manifest-unreadable-ok 's/^    if \[ -L "\$manifest" \] || \[ ! -f "\$manifest" \] || \[ ! -r "\$manifest" \]; then$/    if false; then/'
run pin-ref-ignored      's/^for _r in \${_pinref:+"\$_pinref"} refs\/remotes\/origin\/HEAD/for _r in refs\/remotes\/origin\/HEAD/'
run note-always          's/^  \[ -n "\$_pinblob" \] \&\& \[ "\$_cur" != "\$_pinblob" \] \&\& say/  say/'
run identical-off        's/^         \&\& \[ -f "\$main\/\$f" \] \&\& cmp -s -- "\$main\/\$f" "\$wt_top\/\$f"; then$/         \&\& false; then/'

# ── /codex-review round 3 on PR #438 ──────────────────────────────────────────
run shebang-prefix       's/^    case "\$_i" in sh|bash|dash) ;;$/    case "$_i" in sh*|bash*|dash*) ;;/'
run ignored-deletes      's/^      say "not scrubbed, it is not a recorded copy and differs from the original: \$f"; continue$/      why=ignored/'

# ── /deep-review round 3 on PR #438 ───────────────────────────────────────────
run reconcile-bad-silent 's/^  if \[ -L "\$manifest" \] || { \[ -e "\$manifest" \] \&\& { \[ ! -f "\$manifest" \] || \[ ! -r "\$manifest" \]; }; }; then$/  if false; then/'
run refused-leftover-quiet 's/^      if \[ -f "\$common\/hooks\/post-checkout" \] \&\& awk/      if false \&\& awk/'

# ── codex security challenge round 4 on PR #438 ───────────────────────────────
run per-worktree-skip    's/^  if :; then$/  if false; then/'
run leftover-raw         's/{ n = tolower(l); gsub(\/\["\\047\\\\\]\/, "", n) }/{ n = l }/g'
run reviewed-list-off    's/^  { \[ -n "\$_pinref" \] \&\& wt_git show/  { false \&\& wt_git show/'
run marker-not-survivor  's/is a gate marker"; survived=\$((survived + 1)); continue$/is a gate marker"; continue/'

# RETIRED 2026-09-27, with the reason, so a guard is never mistaken for a tested
# one (OBS-196): marker-last-only (the list now refuses any component ending in
# '.'/' ' before the marker match sees it), and hp-unresolved, sep-roots-missed,
# worktree-roots-missed, in-tree-missed. The last four mutate hookspath_state's
# identity ROOT walk, which is now belt-and-braces behind git's own discovery (`rev-parse
# --show-toplevel` from the hooks path: inside ANY working tree is in-tree), so
# no input reaches them alone. The walk still decides the one case git cannot:
# a hooks path inside our own git dir is OUTSIDE (gitdir-in-tree kills that).
# Also retired: sep-in-tree-ok (the prefix check it mutated was replaced by the
# identity check gitdir-prefix-ok mutates) and backslash-kept (its line is now the
# Windows-only branch, unreachable on the Linux battery; on POSIX through_tree
# refuses such a path first, and the Windows CI job runs the suite there).
# NOT COVERED HERE, deliberately: the Windows-only branches (the MSYS backslash
# normalisation of core.hooksPath and of a .git file's gitdir, junction detection).
# The battery runs on Linux, where those lines are unreachable, and a Windows
# battery is ~120 suite runs at ~10 minutes each. The Windows CI job runs the
# suite, whose Windows-only cases assert the refusal MESSAGE, not just the exit
# status, so a guard that stopped deciding would not pass there silently.
# Retired in round 15: drive-relative-ok (a `C:foo` taken as absolute still
# fails through_tree, which judges any non-absolute spelling as through a tree)
# and dotgit-walk-on (its `.git` early exit is gone; dotgit-ends-walk and
# dotgit-case-folded mutate what replaced it).
# Also round 15: posix-backslash-ok (a POSIX hooksPath holding `\` is one
# name whose parent is the checkout, which through_tree refuses first) and
# drive-posix-absolute (every caller settles `C:/` off Windows before calling
# through_tree; hp-drive-posix mutates the one that decides).
# Retired in round 13, when through_tree made them unreachable alone:
# path-in-tree-kept, pwd-only-path, empty-path-kept (PATH), interp-in-tree
# (interpreter) and other-repo-trusted (hooksPath). Every path inside ANY working
# tree has a component whose parent is in that tree, so through_tree refuses it
# first; the narrower checks stay as defense in depth, and path-link-kept,
# interp-link-ok, link-hookspath-ok and through-tree-dirs-ok mutate the rule
# that now decides.

# ── codex security challenge round 5 + /codex-review r4 on PR #438 ─────────────
run link-hookspath-ok    's/^  through_tree "\$_hpa" \&\& { HP_STATE=in-tree; return 0; }$/  :/'
run interp-link-ok       's/^    if \[ -n "\$_i" \] \&\& through_tree "\$_ip"; then _i=; fi$/    :/'
run identical-with-manifest 's/^    elif \[ ! -f "\$manifest" \] \&\& \[ ! -L "\$main\/\$f" \]/    elif [ ! -L "$main\/$f" ]/'
run crlf-shebang-kept    's/^      NR == 1 { print l; print new; next }$/      NR == 1 { print; print new; next }/'

# ── /deep-review round 4 on PR #438 ───────────────────────────────────────────
run bare-sh-wrapper      's/; then \/bin\/sh "\$(git rev-parse --git-common-dir)/; then sh "$(git rev-parse --git-common-dir)/'
run tracked-copy-quiet   's/^      if in_manifest "\$f"; then$/      if false; then/'
run pinref-name          "s/_pinref=\$(sed -n 's\/^commit=\/\/p'/_pinref=\$(sed -n 's\/^ref=\/\/p'/"

# ── codex challenge round 6 + /codex-review r5 on PR #438 ──────────────────────
# (env-slash-ok and legacy-refused-ok retired: `env` shebangs are now refused
# outright, and every pre-manifest scrub now stops, so neither narrower rule exists.)
run per-worktree-outside-ok 's/^      if \[ "\$_whp" != "\$_mhp" \]; then$/      if false; then/'
run manifest-not-created 's/^(umask 077 \&\& : > "\$manifest") || exit 0$/:/'
run pre-manifest-passes  's/^  if \[ ! -f "\$manifest" \]; then$/  if false; then/'

# ── /deep-review round 5 on PR #438 ───────────────────────────────────────────
run short-ref-ok         's/^       \[ "\$_full" = yes \] || { say.*$/       : ;;/'
run mode-ok              's/^  case "\$_mode" in 100644|100755) ;;/  case "$_mode" in *) ;;/'
run pin-write-unchecked  's/^      || { say "FAILED to write \$common\/lettuce\/worktree-local-config.pin"; exit 1; }$/      || :/'

# ── codex challenge round 7 + /codex-review r6 on PR #438 ──────────────────────
run gitdir-prefix-ok     's/^  if \[ -n "\$_gdhit" \] \&\& \[ "\$_gdhit" = "\$top" \]; then$/  if false; then/'
run oid-not-exact        's/^    \*) \[ "\$commit" = "\$ref" \] || { say/    *) true || { say/'
run interp-final-link-ok 's/^      if \[ -z "\$_ipr" \] || in_any_worktree "\$(dirname -- "\$_ipr")"; then _i=; fi$/      :/'
run landed-entry-removed 's/^    if \[ -e "\$top\/\$f" \] || \[ -L "\$top\/\$f" \]; then$/    if false; then/'

# ── /deep-review r5 MUST_FIX + SHOULD_FIX (round 11) on PR #438 ─────────────────
run shebang-args-ok      's/^    \[ "\$#" -le 1 \] || _i=$/    :/'
run interp-missing-ok    's/^    if \[ -n "\$_i" \] \&\& { \[ ! -f "\$_ip" \] || \[ ! -x "\$_ip" \]; }; then _i=; fi$/    :/'
run orphan-manifest      's/^if \[ -n "\$_u" \]; then$/if false; then/'
run scrub-deletes-manifest 's/^    : > "\$manifest" 2>\/dev\/null$/    rm -f -- "$manifest"/'
run c1-kept              's/\\302\[\\200-\\237\]/ZZZZ/'
run rollback-kept        's/^        if ! { (umask 077 \&\& awk -v e="\$_oid \$f" .*; }; then$/        if false; then/'
run restore-unignored    's/^    elif \[ -f "\$parked\/\$f" \] \&\& top_git check-ignore -q -- "\$f" \&\& /    elif [ -f "$parked\/$f" ] \&\& /'
run parked-overwritten   's/^      if \[ -e "\$parked\/\$f" \] || \[ -L "\$parked\/\$f" \]; then$/      if false; then/'

# ── /deep-review r6 + codex challenge r8 + /codex-review r7 (round 12) on PR #438 ─
run null-manifest-copies 's/; } || \[ -e "\$manifest" \] || \[ -L "\$manifest" \]; then$/; }; then/'
run path-link-kept       's/^  through_tree "\$_e" \&\& continue$/  :/'
run readlink-fail-open   's/^      if \[ -z "\$_ipr" \] || in_any_worktree/      if [ -n "$_ipr" ] \&\& in_any_worktree/'
run empty-hookspath-unset 's/^    HP_STATE=relative$/    HP_STATE=unset/'
run gitfile-link-ok      's/^    if through_tree "\$_gf"; then$/    if false; then/'
run gitlink-ignored      's/^    \[ -n "\$(ls -A -- "\$top\/\$_g" 2>\/dev\/null)" \] \&\& { _u=gitlink; break; }$/    :/'
run manifest-readable    's/^(umask 077 \&\& : > "\$manifest") || exit 0$/: > "$manifest" || exit 0/'
run scrub-no-prune       's/if (substr(\$0, i + 1) != p) print/print/'
run landed-called-failed 's/^      say "mv reported a failure, but \$f is in place; it is recorded as a copy"$/      say "could not copy $f (nothing left behind)"/'
run rollback-silent      's/^          say "WARNING: could not remove the manifest entry for \$f, .*$/          :/'

# ── codex challenge r9 + /codex-review r8 + /deep-review r7 (round 13) on PR #438 ─
run through-tree-dirs-ok 's/^         in_checkout "\$_par" \&\& exit 0 ;;$/         : ;;/'
run dotdot-checked       's/^      '"''"'|.|..|.git) ;;$/      '"''"'|.git) ;;/'
run wt-empty-is-unset    's/else _mhp=unset; fi$/else _mhp="set:"; fi/'
run wt-configs-unread    's/^    set +f; _wgs=.*$/    _wgs=/'
run global-hookspath-ok  's/^      local|worktree) ;;$/      *) ;;/'
run parked-beside-left   's/^        if mv -f -- "\$top\/\$f" "\$_pu"; then$/        if false; then/'
run prune-umask-dropped  's/(umask 077 \&\& awk -v p=/(awk -v p=/'
run raw-c1-kept          's/iconv -f UTF-8 -t UTF-8 -c 2>\/dev\/null/cat/'
run reconcile-tracked-parked 's/^    top_git ls-files --error-unmatch -- "\$f" >\/dev\/null 2>\&1 \&\& continue$/    :/'
run marker-case-kept     's/printf .%s. "\$1" | tr .A-Z. .a-z. | sed/printf "%s" "$1" | sed/'

# ── /deep-review r8 + /codex-review r9 (round 14) on PR #438 ────────────────────
run wt-included-missed   's/git_clean --git-dir="\$_wg" config --get core.hooksPath/git_clean config --file "$_wg\/config.worktree" --get core.hooksPath/'
run outside-leftover-ok  's/^       \&\& \[ -f "\$common\/hooks\/post-checkout" \] \&\& awk/       \&\& false \&\& awk/'
run bidi-kept            's/|\\342\\200\[\\216\\217\\252-\\256\]//'
run manifest-before-main 's/^resolve_main || { say "no recorded main tree/(umask 077 \&\& : > "$manifest"); resolve_main || { say "no recorded main tree/'
run tracked-roundtrip-lost 's/^    elif \[ ! -e "\$parked\/\$f" \] \&\& \[ ! -L "\$parked\/\$f" \] \&\& top_git check-ignore -q -- "\$f" \\$/    elif false \\/'
run roundtrip-any-deletion 's/^         \&\& \[ -n "\$(top_git ls-tree --name-only .*$/         \&\& true \\/'

# ── codex challenge r10 (round 15) on PR #438 ───────────────────────────────────
run dotgit-ends-walk     's/^      '"''"'|.|..|.git) ;;$/      .git) exit 1 ;; '"''"'|.|..) ;;/'
run dotgit-case-folded   's/^      '"''"'|.|..|.git) ;;$/      '"''"'|.|..|[.][Gg][Ii][Tt]) ;;/'
run gitdir-is-checkout   's/^      \[ "\${PWD##\*\/}" = .git \] \&\& exit 1$/      :/'
run hp-drive-posix       's/^    \[A-Za-z\]:\/\*|\[A-Za-z\]:\\\\\*) \[ -n "\$IS_WIN" \] || { HP_STATE=relative; return 0; }; _hpa=\$HP ;;$/    [A-Za-z]:\/*|[A-Za-z]:\\\\*) _hpa=$HP ;;/'

# ── codex challenge r11 + /codex-review r10 + /deep-review r9 (round 16) on PR #438 ─
run dotgit-root-first    's/^      \[ -e .git \] \&\& exit 0$/      [ "${PWD##*\/}" = .git ] \&\& exit 1; [ -e .git ] \&\& exit 0/'
run scrub-malformed-ok   's/^    if ! manifest_valid; then$/    if false; then/'
run reconcile-malformed-ok 's/^  if ! manifest_valid; then$/  if false; then/'
run per-worktree-gated   's/^  if :; then$/  if [ "$(top_git config --bool --get extensions.worktreeConfig 2>\/dev\/null)" = true ]; then/'
run restore-main-changed 's/grep -qxF -- "\$_mo \$f" "\$manifest"/true/'
run commit-pin-silent    's/^case "\$_pinref" in refs\/\*) ;; \*) _pinref= ;; esac$/:/'
run hooksdir-self-refused 's/^    if \[ "\$(absdir "\$HP_ABS")" != "\$(absdir "\$common\/hooks")" \] \\$/    if true \\/'

# #417 round 2 — the dangling-symlink guard. Case (21) needs real symlinks, which
# Git Bash on Windows often cannot make; there this mutant is SKIPPED, not counted
# as survived — CI (Linux) always runs it.
L="$M/lnprobe"; ln -s "$M/nowhere" "$L" 2>/dev/null
if [ -L "$L" ]; then
  run overwrite-symlink 's/^  { \[ -e "\$top\/\$f" \] || \[ -L "\$top\/\$f" \]; } \&\& continue$/  [ -e "$top\/$f" ] \&\& continue/'
else
  echo "MUTANT overwrite-symlink: SKIPPED — no symlink support on this platform (CI runs it)"
fi

# #417 round 2 — the WRAPPER mutant: the round-1 form, which ended a shared hook
# with `exit 0` and clobbered a neighbour's `f`. Case (20) must kill it.
full=$(WLC_WRAPPER='f=.claude/hooks/worktree-local-config.sh; [ -f "$f" ] && sh "$f" "$@"; exit 0' $TO bash "$T" 2>&1)
score r1-wrapper "$?" "$full"

# 2026-09-26 — the WRAPPER that runs branch content: the #417 line itself. Case
# (25) must see a malicious branch's script execute under it.
full=$(WLC_WRAPPER='if [ -f .claude/hooks/worktree-local-config.sh ]; then sh .claude/hooks/worktree-local-config.sh "$@"; fi' $TO bash "$T" 2>&1)
score tree-wrapper "$?" "$full"

echo "worktree-local-config mutants: $KILLED killed, $SURVIVED survived"
[ "$SURVIVED" -eq 0 ] || exit 1
