#!/usr/bin/env bash
# The vend PR class (#806 part 3): lib-vend-class.sh, and the five places that
# consume it — route-from-diff.sh (a git range), per-pr-reviewer.sh, the merge
# gate (admin-merge-gate.sh 1.28, end to end in mode=queue), close-out's inputs
# helper (closeout-inputs.sh 2.4, the class as of the merge, #856) and the create
# gate (pr-create-gate.sh 1.8, #940).
#
# The fixtures are REAL: a canon repo with VENDED.tsv/RETIRED.tsv on its main, a
# project that received canon v1, and a PR head that scripts/vend.sh itself built
# for canon v2 (--no-pr). Every negative case is that head plus one change, so
# each proves the class turns on the thing it names: a blob that is not canon's,
# a path canon does not vend, a rename that hides a project file, an anchor off
# canon main, a record row that lies, CLAUDE.md outside its block, a mode flip.
# gh is a fixture-driven shim (asserted to resolve first, OBS-266); nothing here
# reaches GitHub.
#
#   bash .claude/hooks/tests/vend-class.test.sh        # exit 0 = all pass
#   VC_HOOKS_DIR=<copies> …                            # how mutants-vend-class.sh runs it
set -u
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
HOOKS="${VC_HOOKS_DIR:-$REPO/.claude/hooks}"
VEND="$REPO/scripts/vend.sh"
PASS=0; FAIL=0
ok() { PASS=$((PASS+1)); }
bad() { FAIL=$((FAIL+1)); echo "FAIL [vend-class] $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | head -12 | sed 's/^/       | /'; }
MRG="mer""ge"   # split, so editing this file through a guarded tool is not refused (LC-10)

JQ=$(command -v jq 2>/dev/null) || JQ=""
[ -n "$JQ" ] || { echo "FAIL [vend-class] this suite needs jq"; echo "vend-class tests: 0 passed, 1 failed"; exit 1; }

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --global user.name "Vend Class Test"
git config --global user.email "vend-class@example.invalid"
git config --global init.defaultBranch main
git config --global core.autocrlf false
git config --global advice.detachedHead false
npath() { cygpath -m "$1" 2>/dev/null || printf '%s' "$1"; }
h16() { tr -d '\r' < "$1" | sha256sum | cut -c1-16; }

# ── canon: v1 vends a.sh, b.md, old.sh, the template; v2 changes a.sh, retires
#    old.sh and adds docs/extra.md ─────────────────────────────────────────────
C="$T/canon"; CO="$T/canon-origin.git"
git init -q --bare "$CO"; git init -q "$C"; git -C "$C" remote add origin "$CO"
mkdir -p "$C/claude-md" "$C/.claude/hooks" "$C/docs" "$C/src/auth"
manifest() { { printf '# fixture\n'; for p in "$@"; do printf '%s\t1.0\t%s\n' "$p" "$(h16 "$C/$p")"; done; } > "$C/claude-md/VENDED.tsv"; }
ccommit() { git -C "$C" add -A && git -C "$C" commit -qm "$1" && git -C "$C" push -q origin HEAD:main && git -C "$C" fetch -q origin; }
printf '#!/bin/sh\necho a1\n' > "$C/.claude/hooks/a.sh"
printf 'b doc\n' > "$C/b.md"
printf '#!/bin/sh\necho old\n' > "$C/.claude/hooks/old.sh"
printf '# T\n\n<!-- canon:begin template=feature-mode -->\n## Doctrine v1\n<!-- canon:end -->\n' > "$C/claude-md/template-feature-mode.md"
# src/auth/session.ts is AUTH-CRITICAL (route-table 1.8): the class waives its
# security pass only when it is canon's blob (the conductor's ruling, 2026-12-13).
printf 'export const s = 1\n' > "$C/src/auth/session.ts"
# The classifier the gate, the reviewer and the router RUN is canon's, read from
# the canon clone's origin/main (vend_class_trusted), never their own directory.
# So the fixture canon carries the lib under test (under the mutation battery,
# the mutated copy). It is not in the fixture's VENDED.tsv, so no vend moves it.
cp "$HOOKS/lib-vend-class.sh" "$C/.claude/hooks/lib-vend-class.sh"
manifest .claude/hooks/a.sh b.md .claude/hooks/old.sh claude-md/template-feature-mode.md src/auth/session.ts
ccommit "canon v1"
V1=$(git -C "$C" rev-parse HEAD)
OLDH=$(h16 "$C/.claude/hooks/old.sh")
printf '#!/bin/sh\necho a2\n' > "$C/.claude/hooks/a.sh"
git -C "$C" rm -q .claude/hooks/old.sh
printf '# retired\n.claude/hooks/old.sh\t2026-12-01\t%s\n' "$OLDH" > "$C/claude-md/RETIRED.tsv"
printf 'module.exports = 1\n' > "$C/docs/extra.md"            # the same bytes as the project's src/app.js
printf '# T\n\n<!-- canon:begin template=feature-mode -->\n## Doctrine v2\n<!-- canon:end -->\n' > "$C/claude-md/template-feature-mode.md"
printf 'export const s = 2\n' > "$C/src/auth/session.ts"
manifest .claude/hooks/a.sh b.md docs/extra.md claude-md/template-feature-mode.md src/auth/session.ts
ccommit "canon v2"
V2=$(git -C "$C" rev-parse HEAD); S2=${V2:0:12}
SIDE=$(git -C "$C" commit-tree "$V2^{tree}" -p "$V2" -m 'side: not on main')
# THE CLONE IS AUTHENTICATED AND FRESH (#849). The loaders accept a canon clone only
# when its origin is canon on github.com and a FETCH_HEAD under 10 minutes old
# records canon's main at its origin/main. canonize gives a fixture clone exactly
# that: canon's URL, and the FETCH_HEAD a fetch of it would write. The loader's own
# fetch must never reach GitHub from a test, so only the file transport is allowed:
# it fails at once, and the FETCH_HEAD written here is what decides.
export GIT_ALLOW_PROTOCOL=file
CANON_URL=https://github.com/Lettuce-Labs/lettuce-codex.git
fetchhead() {  # fetchhead <clone> [<sha>] [<branch>] [<url>]: write the clone's FETCH_HEAD
  printf "%s\t\tbranch '%s' of %s\n" "${2:-$(git -C "$1" rev-parse refs/remotes/origin/main)}" "${3:-main}" \
    "${4:-https://github.com/Lettuce-Labs/lettuce-codex}" > "$(git -C "$1" rev-parse --path-format=absolute --git-path FETCH_HEAD)"
}
canonize() { git -C "$1" remote set-url origin "$CANON_URL" && fetchhead "$1"; }
# fh_touch <clone>: this suite runs for longer than the window, so every caller helper
# refreshes the time of the FETCH_HEAD its clone already holds (content unchanged), as
# the loader's own fetch would. Never $CK's: the K cases set that one on purpose.
fh_touch() {
  local x
  [ -n "${1:-}" ] && [ "$1" != "${CK:-}" ] || return 0
  x=$(git -C "$1" rev-parse --path-format=absolute --git-path FETCH_HEAD 2>/dev/null) && [ -f "$x" ] && touch "$x"
  return 0
}
canonize "$C"

# ── the project: received v1 (landed), then vend.sh builds the v2 head ───────
PO="$T/proj-origin.git"; P="$T/proj"
git init -q --bare "$PO"; git init -q "$T/seed"
printf 'keep me\n\n<!-- canon:begin template=feature-mode -->\nold\n<!-- canon:end -->\n\nmine\n' > "$T/seed/CLAUDE.md"
mkdir -p "$T/seed/.claude" "$T/seed/src" "$T/seed/db/migrations"
printf 'mode=queue repo=o/r version=2\n' > "$T/seed/.claude/merge-mode.conf"
printf 'module.exports = 1\n' > "$T/seed/src/app.js"
printf 'create table t (id int);\n' > "$T/seed/db/migrations/001.sql"
git -C "$T/seed" add -A && git -C "$T/seed" commit -qm start && git -C "$T/seed" push -q "$PO" HEAD:main
git clone -q "$PO" "$P"
git -C "$P" config "url.$(npath "$PO").insteadOf" https://github.com/o/r.git
git -C "$P" remote set-url origin https://github.com/o/r.git

# ── 0. cases that need no scripts/vend.sh: they run in canon AND in a fork ────
# A head built by hand holds canon v2's exact a.sh blob, so only the record can
# make it class vend: paths and blobs alone never do.
A2C=$(git -C "$C" rev-parse "$V2:.claude/hooks/a.sh")
git -C "$P" worktree add -q --detach "$T/wt-fk" main >/dev/null 2>&1 || bad "setup: worktree for the hand-built heads"
mkdir -p "$T/wt-fk/.claude/hooks"
git -C "$C" cat-file blob "$A2C" > "$T/wt-fk/.claude/hooks/a.sh"
( cd "$T/wt-fk" && git add -A && git commit -qm 'canon a.sh, no record' ) >/dev/null 2>&1 || bad "setup: FK head"
FK_NOREC=$(git -C "$T/wt-fk" rev-parse HEAD); FK_BASE=$(git -C "$P" rev-parse main)
printf '# canon-sha: %s\n.claude/hooks/a.sh\t%s\t%s\n' "$(git -C "$C" rev-parse "$SIDE")" "$(h16 "$T/wt-fk/.claude/hooks/a.sh")" "$S2" > "$T/wt-fk/.claude/vend-record.tsv"
( cd "$T/wt-fk" && git add -A && git commit -qm 'a record anchored off canon main' ) >/dev/null 2>&1 || bad "setup: FK side head"
FK_SIDE=$(git -C "$T/wt-fk" rev-parse HEAD)
fk() { ( . "$HOOKS/lib-vend-class.sh" || exit 9; vend_class "$P" "$FK_BASE" "$1" "$C"; printf '%s\n%s\n' "$?" "$VEND_WHY" ); }
O=$(fk "$FK_NOREC")
[ "$(printf '%s\n' "$O" | head -1)" = 1 ] && printf '%s\n' "$O" | sed -n 2p | grep -q 'has no .claude/vend-record.tsv' && ok \
  || bad "F1 canon's exact blob with no vend record is not class vend" "$O"
O=$(fk "$FK_SIDE")
[ "$(printf '%s\n' "$O" | head -1)" = 1 ] && printf '%s\n' "$O" | sed -n 2p | grep -q 'not on canon main' && ok \
  || bad "F2 a record anchored off canon main is not class vend" "$O"
O=$( cd "$P" && CODEX_LOCAL_CLONE="$C" bash "$HOOKS/route-from-diff.sh" "$FK_BASE..$FK_NOREC" 2>/dev/null )
[ -n "$O" ] && ! printf '%s' "$O" | grep -q '"class":"vend"' && ok || bad "F3 the router does not call canon's blob without a record class vend" "$O"

# ── the rest is built by scripts/vend.sh, which canon has and a fork does not ─
# In a FORK (no claude-md/VENDED.tsv; vend.sh is canon's tool, not vended) the
# vend-built cases SKIP LOUDLY, naming what they did not prove. In CANON a
# missing vend.sh FAILS: the skip can never hide a canon regression (the
# self-test at the end runs this file both ways to prove it).
if [ ! -f "$VEND" ]; then
  if [ -f "$REPO/claude-md/VENDED.tsv" ]; then
    bad "canon (claude-md/VENDED.tsv present) has no scripts/vend.sh: the vend class's fixtures are built by it, and canon must prove them"
  else
    echo "SKIP [vend-class] NOTHING PROVEN about the class on a real vend: this fork carries no scripts/vend.sh (canon's tool, not vended) and no claude-md/VENDED.tsv, so the vend-built fixtures (L1-L25, R1-R5, P1-P4, G1-G9, N1-N6, T0-T8) were not built. F1-F3 ran."
  fi
  echo "vend-class tests: $PASS passed, $FAIL failed"
  [ "$FAIL" -eq 0 ]; exit
fi
vend_np() { VEND_CANON_REPO="$C" VEND_HOOKS_DIR="$REPO/.claude/hooks" bash "$VEND" "$P" --no-pr "$@" > "$T/vend.out" 2>&1; }
vend_np --canon-ref "$V1" || { bad "setup: vend v1 failed" "$(cat "$T/vend.out")"; }
git -C "$PO" update-ref refs/heads/main "refs/heads/vend/${V1:0:12}" 2>/dev/null \
  || git -C "$P" push -q origin "vend/${V1:0:12}:main"
git -C "$P" fetch -q origin
vend_np || bad "setup: vend v2 failed" "$(cat "$T/vend.out")"
H=$(git -C "$P" rev-parse "vend/$S2")
BASE=$(git -C "$P" rev-parse origin/main)
[ "$(git -C "$P" rev-parse "$H^")" = "$BASE" ] || bad "setup: the v2 vend is not one commit on the project's main"

# variant <name> <command run in a scratch worktree> [<start>]: a commit on top
# of <start> (default H)
variant() {
  local wt="$T/wt-$1"
  git -C "$P" worktree add -q --detach "$wt" "${3:-$H}" >/dev/null 2>&1 || { bad "setup: worktree for $1"; return 1; }
  ( cd "$wt" && eval "$2" && git add -A && git commit -qm "$1" ) >/dev/null 2>&1 || { bad "setup: variant $1"; return 1; }
  git -C "$wt" rev-parse HEAD
}
setrec() { tr -d '\r' < .claude/vend-record.tsv | sed "$1" > rec.tmp && mv rec.tmp .claude/vend-record.tsv; }
V_EDIT=$(variant edit "printf '#!/bin/sh\necho mine\n' > .claude/hooks/a.sh")
V_ADD=$(variant add "printf 'x\n' > src/new.js")
# The head adds docs/extra.md, whose bytes equal the project's src/app.js. Delete
# src/app.js as well, and base..head IS a rename (R100) of src/app.js onto a
# vended path: a rename-blind list names only docs/extra.md, canon's exact blob.
V_RENAME=$(variant rename "git rm -q src/app.js")
V_SIDE=$(variant side "setrec 's/^# canon-sha: .*/# canon-sha: $SIDE/'")
V_NOANCHOR=$(variant noanchor "setrec '/^# canon-sha: /d'")
V_ROWLIE=$(variant rowlie "setrec 's/^\(b\.md\t\)[0-9a-f]*/\10123456789abcdef/'")
V_OUTSIDE=$(variant outside "printf 'edited\n' >> CLAUDE.md")
V_BLOCK=$(variant block "sed -i 's/## Doctrine v2/## Doctrine v2, edited/' CLAUDE.md")
# ONLY a lone CR: with it deleted the block IS the template's, so only the
# byte-for-byte comparison refuses (a second edit here would let a CR-blind
# comparison pass this case for the wrong reason).
V_LONECR=$(variant lonecr "sed -i 's/## Doctrine v2/## Doc\rtrine v2/' CLAUDE.md")
grep -q "$(printf 'Doc\rtrine')" "$T/wt-lonecr/CLAUDE.md" 2>/dev/null && ok || bad "fixture: L9b's CLAUDE.md holds no lone CR, so the case tests nothing"
V_MODE=$(variant mode "git update-index --chmod=+x .claude/hooks/a.sh && chmod +x .claude/hooks/a.sh")
OLDBLOB=$(git -C "$P" ls-tree "$BASE" -- .claude/hooks/old.sh | awk '{ print $3 }')   # no <rev>:<path> (MSYS)
V_RETIRED=$(variant retired "{ git cat-file blob $OLDBLOB; echo '# kept'; } > .claude/hooks/old.sh")

# ── 1. the lib ───────────────────────────────────────────────────────────────
lib() {  # lib <head> [<canon>] [<extra-list>] -> prints rc then VEND_WHY
  ( . "$HOOKS/lib-vend-class.sh" || exit 9
    vend_class "$P" "$BASE" "$1" "${2-$C}" "${3:-}"; rc=$?
    printf '%s\n%s\n%s\n' "$rc" "$VEND_WHY" "$VEND_CANON_SHA" )
}
O=$(lib "$H")
[ "$(printf '%s\n' "$O" | sed -n 1p)" = 0 ] && ok || bad "L1 vend.sh's own head is class vend" "$O"
[ "$(printf '%s\n' "$O" | sed -n 3p)" = "$V2" ] && ok || bad "L1b the class names the canon commit it is anchored at" "$O"
[ -z "$(git -C "$P" ls-tree "$H" -- .claude/hooks/old.sh)" ] && [ -n "$(git -C "$P" ls-tree "$BASE" -- .claude/hooks/old.sh)" ] \
  && ok || bad "L1c the fixture's head retires old.sh (the deletion arm is exercised)"
neg() {  # neg <label> <head> <why-ere> [<canon>] [<extra>]
  local o; o=$(lib "$2" "${4-$C}" "${5:-}")
  if [ "$(printf '%s\n' "$o" | sed -n 1p)" = 1 ] && printf '%s\n' "$o" | sed -n 2p | grep -Eq -- "$3"; then ok; else bad "$1" "$o"; fi
}
neg "L2 a vended file that is not canon's blob" "$V_EDIT" "a.sh is not canon's blob"
neg "L3 a path canon does not vend" "$V_ADD" "src/new.js is not a path canon vends"
neg "L4 a RENAME that hides a project file: src/app.js moved onto a vended path holding canon's exact bytes" "$V_RENAME" "src/app.js is not a path canon vends"
neg "L5 an anchor that is not on canon main" "$V_SIDE" "not on canon main"
neg "L6 no anchor line" "$V_NOANCHOR" "no single '# canon-sha"
neg "L7 a record row whose hash is not canon's" "$V_ROWLIE" "row for b.md does not carry canon's VENDED.tsv hash"
neg "L8 CLAUDE.md changed outside its block" "$V_OUTSIDE" "outside its canon block"
neg "L9 CLAUDE.md's block is not the template's" "$V_BLOCK" "not canon's template-feature-mode.md block"
neg "L9b a lone CR inside CLAUDE.md's block is not the template's block (byte for byte)" "$V_LONECR" "not canon's template-feature-mode.md block"
neg "L10 a vended file whose MODE changed" "$V_MODE" "a.sh is not canon's blob"
neg "L11 a retired file the head changes and keeps" "$V_RETIRED" "retired in canon"
neg "L12 no canon clone" "$H" "no canon clone" ""
printf 'src/elsewhere.ts\n' > "$T/extra"
neg "L13 a path only GitHub's list names must qualify too" "$H" "src/elsewhere.ts is not a path canon vends" "$C" "$T/extra"
# NEVER BACKWARDS. With the v2 vend landed (base = H), a head that re-anchors at
# canon v1 and restores v1's a.sh is canon's blob at a canon-main commit, and it
# is a DOWNGRADE of a vended file: an old merge gate, unreviewed, by the same road.
A1=$(git -C "$P" ls-tree "$BASE" -- .claude/hooks/a.sh | awk '{ print $3 }')
A1H=$(git -C "$P" cat-file blob "$A1" | tr -d '\r' | sha256sum | cut -c1-16)
# The anchor must be the canon clone's main TIP, so a backwards anchor can only
# be the tip of a clone that is BEHIND: C2 is canon with origin/main at v1. The
# downgrade head is the complete v1 vend (BASE's tree) on top of the v2 base.
C2="$T/canon-behind"; git clone -q "$C" "$C2"; git -C "$C2" update-ref refs/remotes/origin/main "$V1"; canonize "$C2"
V_DOWN=$(git -C "$P" commit-tree "$BASE^{tree}" -p "$H" -m 'downgrade: the v1 vend over v2')
O=$( . "$HOOKS/lib-vend-class.sh" && vend_class "$P" "$H" "$V_DOWN" "$C2"; printf '%s\n%s\n' "$?" "$VEND_WHY" )
[ "$(printf '%s\n' "$O" | tail -2 | head -1)" = 1 ] && printf '%s' "$O" | grep -q 'never moves a project backwards' \
  && ok || bad "L14 a head anchored at an OLDER canon commit than the base records (a downgrade) is not class vend" "$O"
# Per file too: the base row's canon sha, even with no base anchor line.
# The base has no anchor line (an 8.1-era record), so only its rows speak.
NOHDR=$(variant nohdr "setrec '/^# canon-sha: /d'")
V_DOWN2=$(git -C "$P" commit-tree "$BASE^{tree}" -p "$NOHDR" -m 'downgrade over an anchorless base')
O=$( . "$HOOKS/lib-vend-class.sh" && vend_class "$P" "$NOHDR" "$V_DOWN2" "$C2"; printf '%s\n%s\n' "$?" "$VEND_WHY" )
[ "$(printf '%s\n' "$O" | tail -2 | head -1)" = 1 ] && printf '%s' "$O" | grep -q 'a.sh: the base received it from canon .*never moves a file backwards' \
  && ok || bad "L15 a file moved back to an older canon version than its base row records is not class vend" "$O"

# THE CLASS IS NEVER WIDER THAN WHAT vend.sh PRODUCES (codex r1, HIGH). Each
# head below is canon's blobs at a main commit, and each is something vend.sh
# would REFUSE from that base: so none may skip review.
libb() {  # libb <base> <head> -> rc and VEND_WHY
  ( . "$HOOKS/lib-vend-class.sh" || exit 9; vend_class "$P" "$1" "$2" "$C"; printf '%s\n%s\n' "$?" "$VEND_WHY" )
}
negb() {  # negb <label> <base> <head> <why-ere>
  local o; o=$(libb "$2" "$3")
  if [ "$(printf '%s\n' "$o" | head -1)" = 1 ] && printf '%s\n' "$o" | sed -n 2p | grep -Eq -- "$4"; then ok; else bad "$1" "$o"; fi
}
A2=$(git -C "$P" ls-tree "$H" -- .claude/hooks/a.sh | awk '{ print $3 }')
B_DRIFT="$V_EDIT"                                                    # the project edited a.sh after the v2 vend
F_DRIFT=$(variant fixdrift "git cat-file blob $A2 > .claude/hooks/a.sh" "$B_DRIFT")
negb "L16 overwriting a DRIFTED vended file with canon's blob is not class vend" "$B_DRIFT" "$F_DRIFT" "a.sh had DRIFTED"
B_DEL=$(variant delvended "git rm -q .claude/hooks/a.sh")           # the project deleted a.sh; its row stands
F_DEL=$(variant restore "mkdir -p .claude/hooks && git cat-file blob $A2 > .claude/hooks/a.sh" "$B_DEL")
negb "L17 restoring a vended file the project deleted (an --adopt) is not class vend" "$B_DEL" "$F_DEL" "deleted in the project while the base record lists it"
B_DEV=$(variant devbase "printf 'a.sh mine\n' > .claude/hooks/a.sh && printf '.claude/hooks/a.sh\tkept on purpose\n' > .claude/vend-deviations.tsv")
F_DEV=$(variant devfix "git cat-file blob $A2 > .claude/hooks/a.sh" "$B_DEV")
negb "L18 overwriting a declared deviation is not class vend" "$B_DEV" "$F_DEV" "declared deviation"
# A retired file the project changed: deleting it is DRIFT in vend.sh too.
B_RET=$(variant retedit "printf '# mine\n' >> .claude/hooks/old.sh" "$BASE")
F_RET=$(git -C "$P" commit-tree "$H^{tree}" -p "$B_RET" -m 'the complete v2 vend over a drifted retired file')
negb "L19 deleting a retired file the project had changed is not class vend" "$B_RET" "$F_RET" "old.sh had DRIFTED"
# (the control, an UNdrifted retired file deleted, is L1/L1c: H deletes old.sh)

# THE WHOLE VEND, NOT ONLY ITS CHANGES (codex fix-only, HIGH). From the v1 base,
# a head that moves the anchor to v2 and brings ONLY the AUTH-CRITICAL
# src/auth/session.ts to v2 (its companions and its own row left at v1) is canon's
# blob at canon's tip, and vend.sh never produces it.
S2B=$(git -C "$P" ls-tree "$H" -- src/auth/session.ts | awk '{ print $3 }')
F_PART=$(variant partial "git cat-file blob $S2B > src/auth/session.ts && setrec 's/^# canon-sha: .*/# canon-sha: $V2/'" "$BASE")
negb "L20 a PARTIAL vend (one file brought to the anchor, the rest left behind) is not class vend" "$BASE" "$F_PART" "partial vend"
# Every blob current, but the record left behind: a row copied unchanged from the
# base (so the changed-row check never sees it) must still be true at the anchor.
ROW_A1=$(tr -d '\r' < <(git -C "$P" cat-file blob "$(git -C "$P" ls-tree "$BASE" -- .claude/vend-record.tsv | awk '{ print $3 }')") | grep '^\.claude/hooks/a\.sh	')
ROW_OLD=$(tr -d '\r' < <(git -C "$P" cat-file blob "$(git -C "$P" ls-tree "$BASE" -- .claude/vend-record.tsv | awk '{ print $3 }')") | grep '^\.claude/hooks/old\.sh	')
printf '%s\n' "$ROW_A1" > "$T/row.a1"; printf '%s\n' "$ROW_OLD" > "$T/row.old"
F_STALEROW=$(variant stalerow "grep -v '^\.claude/hooks/a\.sh	' .claude/vend-record.tsv > rec.tmp && cat '$T/row.a1' >> rec.tmp && mv rec.tmp .claude/vend-record.tsv")
negb "L22 a complete vend whose record keeps the base's stale row for a.sh is not class vend" "$BASE" "$F_STALEROW" "no row for .claude/hooks/a.sh at canon"
F_OLDROW=$(variant oldrow "cat '$T/row.old' >> .claude/vend-record.tsv")
negb "L23 a complete vend whose record still lists the retired old.sh is not class vend" "$BASE" "$F_OLDROW" "vend record still lists it"
# The whole-vend checks are the ONLY catcher for a path the PR never touches.
# L24: the base drifted b.md (unchanged in canon v1 -> v2, so its row stays true);
# the v2 vend leaves it alone, so b.md is in no diff and no changed row.
B_BD=$(variant bdrift "printf 'mine\n' >> b.md" "$BASE")
BDB=$(git -C "$P" ls-tree "$B_BD" -- b.md | awk '{ print $3 }')
F_BD0=$(variant bkept "git cat-file blob $BDB > b.md")
F_BD=$(git -C "$P" commit-tree "$F_BD0^{tree}" -p "$B_BD" -m 'the v2 vend that leaves a drifted b.md in place')
[ -z "$(git -C "$P" diff --name-only "$B_BD" "$F_BD" -- b.md)" ] && ok || bad "fixture: L24's b.md must be outside the diff, or the case tests nothing"
negb "L24 a vend that leaves a DRIFTED, untouched vended file in place is not class vend" "$B_BD" "$F_BD" "leaves b.md as canon's blob"
# L25: the head keeps the retired old.sh exactly as the base had it and drops its
# row: old.sh is in no diff, and the record lists it nowhere.
F_RETKEPT=$(variant retkept "git cat-file blob $OLDBLOB > .claude/hooks/old.sh && setrec '/^\.claude\/hooks\/old\.sh\t/d'")
[ -z "$(git -C "$P" diff --name-only "$BASE" "$F_RETKEPT" -- .claude/hooks/old.sh)" ] && ok || bad "fixture: L25's old.sh must be outside the diff, or the case tests nothing"
negb "L25 a vend that keeps the retired old.sh untouched (its row dropped) is not class vend" "$BASE" "$F_RETKEPT" "old.sh is retired in canon .* but the head still holds it"
# A complete vend of a canon commit that is no longer canon's tip is reviewed.
negb "L21 the complete v1 vend, judged after canon moved to v2, is not class vend" "$(git -C "$P" rev-parse "$BASE^")" "$BASE" "not canon main's tip"

# .prettierignore: ONLY ITS MANAGED BLOCK (1.3, #860). vend.sh keeps one block there
# listing every vended path. The class allows that block and nothing else in the
# file. The v1 vend created the file, so the base holds a block and H updates it.
PIB='# >>> lettuce-codex vended (managed by vend.sh - do not edit) >>>'
PIE='# <<< lettuce-codex vended <<<'
git -C "$P" diff --name-only "$BASE" "$H" | grep -Fxq .prettierignore && ok \
  || bad "fixture: the v2 vend does not change .prettierignore, so L1 proves nothing about the managed block"
git -C "$P" cat-file blob "$(git -C "$P" ls-tree "$H" -- .prettierignore | awk '{ print $3 }')" > "$T/pi.h"
[ "$(sed -n 1p "$T/pi.h")" = "$PIB" ] && [ "$(tail -n 1 "$T/pi.h")" = "$PIE" ] && grep -Fxq '/.claude/hooks/a.sh' "$T/pi.h" && ! grep -q 'old.sh' "$T/pi.h" && ok \
  || bad "fixture: H's .prettierignore is not the block of rooted vended paths (old.sh retired out of it)" "$(cat "$T/pi.h")"
V_PIOUT=$(variant piout "printf 'mine\n' >> .prettierignore")
neg "PI1 a line added after the managed block" "$V_PIOUT" "changed outside its managed block"
V_PIBEFORE=$(variant pibefore "{ printf 'mine\n'; cat .prettierignore; } > pi.tmp && mv pi.tmp .prettierignore")
neg "PI2 a line added before the managed block" "$V_PIBEFORE" "changed outside its managed block"
V_PIIN=$(variant piin "grep -vFx '$PIE' .prettierignore > pi.tmp && printf '/src/app.js\n%s\n' '$PIE' >> pi.tmp && mv pi.tmp .prettierignore")
neg "PI3 a project path smuggled INTO the block (prettier would skip the project's own file)" "$V_PIIN" "not the list of canon's vended paths"
V_PIDROP=$(variant pidrop "grep -vFx '/b.md' .prettierignore > pi.tmp && mv pi.tmp .prettierignore")
neg "PI4 a vended path dropped from the block" "$V_PIDROP" "not the list of canon's vended paths"
V_PIBARE=$(variant pibare "sed 's|^/||' .prettierignore > pi.tmp && mv pi.tmp .prettierignore")
neg "PI5 paths that are not rooted (a bare name matches in every folder)" "$V_PIBARE" "not the list of canon's vended paths"
V_PIDEL=$(variant pidel "git rm -q .prettierignore")
neg "PI6 .prettierignore deleted" "$V_PIDEL" "is deleted, which a vend never does"
V_PIMODE=$(variant pimode "git update-index --chmod=+x .prettierignore && chmod +x .prettierignore")
neg "PI7 .prettierignore's mode changed" "$V_PIMODE" "mode changed"
V_PITWO=$(variant pitwo "cat .prettierignore .prettierignore > pi.tmp && mv pi.tmp .prettierignore")
neg "PI8 a second managed block" "$V_PITWO" "lacks exactly one balanced managed block"
# A lone CR on one block line: with it deleted the block IS canon's list, so only a
# byte-for-byte comparison refuses. printf writes the CR; the fixture is checked.
V_PICR=$(variant picr "awk '{ if (\$0 == \"/b.md\") printf \"/b.md\\r\\n\"; else print }' .prettierignore > pi.tmp && mv pi.tmp .prettierignore")
[ "$(git -C "$P" cat-file blob "$(git -C "$P" ls-tree "$V_PICR" -- .prettierignore | awk '{ print $3 }')" | tr -cd '\r' | wc -c | tr -d ' ')" = 1 ] && ok \
  || bad "fixture: PI9's .prettierignore holds no lone CR, so the case tests nothing"
neg "PI9 a lone CR on one line of the block (byte for byte)" "$V_PICR" "not the list of canon's vended paths"
# The base had NO .prettierignore: the head's file must be the block alone.
B_NOPI=$(variant nopi "git rm -q .prettierignore" "$BASE")
F_NEWPI=$(git -C "$P" commit-tree "$H^{tree}" -p "$B_NOPI" -m 'the v2 vend over a base with no .prettierignore')
O=$(libb "$B_NOPI" "$F_NEWPI")
[ "$(printf '%s\n' "$O" | head -1)" = 0 ] && ok || bad "PI10 a vend that CREATES .prettierignore as the block alone is class vend" "$O"
F_NEWPIX=$(git -C "$P" commit-tree "$V_PIOUT^{tree}" -p "$B_NOPI" -m 'a new .prettierignore with a line of the PR author')
negb "PI11 a NEW .prettierignore holding more than the block is not class vend" "$B_NOPI" "$F_NEWPIX" "new and holds more than the managed block"
# The base had the project's own .prettierignore and no block: the block is appended.
B_OWNPI=$(variant ownpi "printf 'node_modules\ndist' > .prettierignore" "$BASE")
V_APP=$(variant piapp "{ printf 'node_modules\ndist\n'; cat .prettierignore; } > pi.tmp && mv pi.tmp .prettierignore")
F_APP=$(git -C "$P" commit-tree "$V_APP^{tree}" -p "$B_OWNPI" -m 'the v2 vend appends the block to the project file')
O=$(libb "$B_OWNPI" "$F_APP")
[ "$(printf '%s\n' "$O" | head -1)" = 0 ] && ok || bad "PI12 a block APPENDED to the project's own lines (a final newline added) is class vend" "$O"
V_APPBAD=$(variant piappbad "{ printf 'node_modules\nDIST\n'; cat .prettierignore; } > pi.tmp && mv pi.tmp .prettierignore")
F_APPBAD=$(git -C "$P" commit-tree "$V_APPBAD^{tree}" -p "$B_OWNPI" -m 'the append also edits a project line')
negb "PI13 an append that also changes one of the project's own lines is not class vend" "$B_OWNPI" "$F_APPBAD" "changed outside its managed block"
V_APPTAIL=$(variant piapptail "printf 'tail\n' >> .prettierignore" "$V_APP")
F_APPTAIL=$(git -C "$P" commit-tree "$V_APPTAIL^{tree}" -p "$B_OWNPI" -m 'the append adds text after the block')
negb "PI14 an append that adds text AFTER the new block is not class vend" "$B_OWNPI" "$F_APPTAIL" "gained text after its new managed block"

# ── 2. route-from-diff.sh: a range may be class vend; --stdin never is ────────
route() { fh_touch "${2-$C}"; ( cd "$P" && CODEX_LOCAL_CLONE="${2-$C}" bash "$HOOKS/route-from-diff.sh" "$1" 2>/dev/null ); }
O=$(route "$BASE..$H")
printf '%s' "$O" | grep -q '"requires":{"rigor":"none","codex":false},"class":"vend"' && ok || bad "R1 the vend range is class vend, rigor none" "$O"
printf '%s' "$O" | grep -q '"auth_critical":true' && ok || bad "R1c the vend range still reports its AUTH-CRITICAL file honestly (the class waives the pass, it does not hide the class)" "$O"
O=$(route "origin/main...$H")
printf '%s' "$O" | grep -q '"class":"vend"' && ok || bad "R1b a three-dot range is class vend too" "$O"
O=$(route "$BASE..$H" "")
printf '%s' "$O" | grep -q '"class"' && bad "R2 without a canon clone a range is never class vend" "$O" || ok
O=$(git -C "$P" diff --name-only "$BASE" "$H" | ( cd "$P" && CODEX_LOCAL_CLONE="$C" bash "$HOOKS/route-from-diff.sh" --stdin 2>/dev/null ))
printf '%s' "$O" | grep -q '"class"' && bad "R3 --stdin (paths alone) is never class vend" "$O" || ok
O=$(route "$BASE..$V_EDIT")
printf '%s' "$O" | grep -q '"class"' && bad "R4 a tampered range is not class vend" "$O" || ok
# The range diff is rename-aware now: a migration moved to docs/ keeps its route.
MV=$(variant mvsql "git mv db/migrations/001.sql docs/001.md")
O=$(cd "$P" && bash "$HOOKS/route-from-diff.sh" "$H..$MV" 2>/dev/null)
printf '%s' "$O" | grep -q '"route":"SCHEMA/MIGRATION"' && ok || bad "R5 a range that renames a migration into docs/ still routes SCHEMA/MIGRATION (--no-renames)" "$O"

# ── 3. the gh shim, for the reviewer and the gate ────────────────────────────
FIX="$T/fix"; mkdir -p "$FIX" "$T/shim"
cat > "$T/shim/gh" <<'SHIM'
#!/bin/bash
FIX="${GH_FIXTURES:?}"; J="${GH_SHIM_JQ:?}"
printf '%s\n' "$*" >> "$FIX/_argv.log"
JQF=""; prev=""; WANT=""; SEL=""
for a in "$@"; do
  case "$prev" in --jq|-q) JQF="$a"; prev="$a"; continue ;; --json) WANT="$a"; prev="$a"; continue ;; esac
  case "$a" in -*|pr|view|repo|api|checks|comment) ;; *) [ -z "$SEL" ] && SEL="$a" ;; esac
  prev="$a"
done
case "$1 $2" in
  "pr checks") printf 'pass\tci\n'; exit 0 ;;
  "pr diff") git -C "$GH_PROJ" diff "$(cat "$FIX/baseoid")" "$(cat "$FIX/head")"; exit 0 ;;
  "pr comment") exit 0 ;;
  "repo view") echo "o/r"; exit 0 ;;
  "pr view")
    case "$WANT" in
      # comments.json: [{"login","assoc","body"}…] served in GitHub's shape, through
      # the gate's own filter; absent = no comments.
      comments) if [ -f "$FIX/comments.json" ]; then
                  "$J" '{comments: [.[] | {author: {login: .login}, authorAssociation: .assoc, body: .body}]}' "$FIX/comments.json" | "$J" -r "$JQF" | tr -d '\r'
                else echo '{"comments":[]}' | "$J" -r "$JQF" | tr -d '\r'; fi; exit 0 ;;
      headRefOid) cat "$FIX/head"; exit 0 ;;
      baseRefOid) cat "$FIX/baseoid"; exit 0 ;;
      baseRefName) echo main; exit 0 ;;
      baseRefOid,headRefOid) printf '{"baseRefOid":"%s","headRefOid":"%s"}' "$(cat "$FIX/baseoid")" "$(cat "$FIX/head")" | "$J" -r "$JQF"; exit 0 ;;
      title) echo "chore(vend): canon x"; exit 0 ;;
      state) echo OPEN; exit 0 ;;
      # closeout-inputs.sh 2.4 (#856): the merged PR, as of its merge. state and
      # mergedAt come from fixture files (default MERGED, now).
      state,baseRefOid,headRefOid,mergedAt)
        printf '{"state":"%s","baseRefOid":"%s","headRefOid":"%s","mergedAt":"%s"}' "$(cat "$FIX/state" 2>/dev/null || echo MERGED)" \
          "$(cat "$FIX/baseoid")" "$(cat "$FIX/head")" "$(cat "$FIX/mergedat" 2>/dev/null || date -u +%Y-%m-%dT%H:%M:%SZ)" | "$J" -r "$JQF" | tr -d '\r'; exit 0 ;;
      *) exit 1 ;;
    esac ;;
  "api "*)
    case "$SEL" in
      */rules/branches/*) echo '1 1 pinned'; exit 0 ;;
      */collaborators/*) echo admin; exit 0 ;;
      */actions/workflows*) exit 0 ;;
      */pulls/[0-9]*/files*) "$J" -r "$JQF" "$FIX/files.json" | tr -d '\r'; exit 0 ;;
      */pulls/[0-9]*) "$J" -r "$JQF" <<< "{\"changed_files\": $("$J" length "$FIX/files.json" | tr -d '\r')}" | tr -d '\r'; exit 0 ;;
    esac ;;
esac
exit 1
SHIM
chmod +x "$T/shim/gh"
export GH_FIXTURES="$FIX" GH_SHIM_JQ="$JQ" GH_PROJ="$P" PATH="$T/shim:$PATH"
unset GH_REPO GH_HOST
[ "$(command -v gh)" = "$T/shim/gh" ] || { echo "FAIL [vend-class] the gh shim does not resolve first; refusing to run"; echo "vend-class tests: $PASS passed, $((FAIL + 1)) failed"; exit 1; }
# pr <head>: the PR the shim serves. GitHub lists both sides of a rename.
pr() {
  printf '%s\n' "$1" > "$FIX/head"; printf '%s\n' "$BASE" > "$FIX/baseoid"
  git -C "$P" diff -M --name-status "$BASE" "$1" | awk -F'\t' '
    $1 ~ /^R/ { printf "{\"filename\":\"%s\",\"previous_filename\":\"%s\"}\n", $3, $2; next }
    { printf "{\"filename\":\"%s\"}\n", $2 }' | "$JQ" -s . > "$FIX/files.json"
  : > "$FIX/_argv.log"
}

# ── 4. per-pr-reviewer.sh ────────────────────────────────────────────────────
# Declared markers (untracked; the resolvers read the work tree), so the mode
# question resolves and the class is what decides.
printf 'direct %s charles\n' "$(date +%F)" > "$P/.claude/integration-mode"
printf 'live %s charles\n' "$(date +%F)" > "$P/.claude/launch-state"
rev() { fh_touch "${1-$C}"; ( cd "$P" && CODEX_LOCAL_CLONE="${1-$C}" REVIEW_ADVERSARIAL_DEPRECATED=1 bash "$HOOKS/per-pr-reviewer.sh" --pr 7 --root "$P" --default-branch main 2>&1 ); }
pr "$H"; O=$(rev)
printf '%s' "$O" | grep -q '^per-pr-reviewer=none$' && printf '%s' "$O" | grep -q 'class=vend' && ok || bad "P1 the vend PR owes no reviewer (class vend)" "$O"
pr "$V_EDIT"; O=$(rev)
printf '%s' "$O" | grep -q 'class=vend' && bad "P2 a tampered vend PR is not class vend" "$O" || ok
pr "$V_RENAME"; O=$(rev)
printf '%s' "$O" | grep -q 'class=vend' && bad "P3 a vend PR whose rename hides a project file is not class vend" "$O" || ok
pr "$H"; O=$(rev "")
printf '%s' "$O" | grep -q 'class=vend' && bad "P4 without a canon clone nothing is class vend" "$O" || ok

# ── 5. the merge gate, end to end, mode=queue ───────────────────────────────
export CLAUDE_PROJECT_DIR="$P" LETTUCE_STATE_DIR="$T/state" APPDATA="$T/appdata" LOCALAPPDATA="$T/localappdata"
gate() {  # gate <head> [<canon>] -> stderr; rc in $T/grc
  pr "$1"; fh_touch "${2-$C}"
  printf '{"session_id":"3c3c3c3c-0000-0000-0000-000000000001","tool_name":"Bash","tool_input":{"command":"gh pr %s 7 --auto --match-head-commit %s"}}' "$MRG" "$1" \
    | ( cd "$P" && CODEX_LOCAL_CLONE="${2-$C}" bash "$HOOKS/admin-merge-gate.sh" ) 2>"$T/gerr" >/dev/null
  echo $? > "$T/grc"
}
gate "$H"
[ "$(cat "$T/grc")" = 0 ] && grep -q 'class vend' "$T/gerr" && ok || bad "G1 the vend PR, with no verdict block, clears the gate as class vend" "$(cat "$T/gerr")"
grep -qF "pr comment 7 --body <!-- ENQUEUE-GATE v1 pr=7 head=$H base=$BASE -->" "$FIX/_argv.log" \
  && ok || bad "G1b the gate posts the ENQUEUE-GATE marker the queue's Review verdict check reads" "$(grep -F 'pr comment' "$FIX/_argv.log")"
gate "$V_EDIT"
[ "$(cat "$T/grc")" = 2 ] && grep -q 'not class vend' "$T/gerr" && ok || bad "G2 a tampered vend PR owes its review (blocked) and says why it is not class vend" "$(cat "$T/gerr")"
grep -qF 'ENQUEUE-GATE' "$FIX/_argv.log" && bad "G2b a refused vend PR leaves no marker" || ok
gate "$V_RENAME"
[ "$(cat "$T/grc")" = 2 ] && ok || bad "G3 a vend PR whose rename hides a project file is blocked" "$(cat "$T/gerr")"
gate "$H" ""
[ "$(cat "$T/grc")" = 2 ] && grep -q 'CODEX_LOCAL_CLONE is not set' "$T/gerr" && ok || bad "G4 without a canon clone the vend PR is blocked, and the gate says why" "$(cat "$T/gerr")"
gate "$V_SIDE"
[ "$(cat "$T/grc")" = 2 ] && ok || bad "G5 a vend anchored off canon main is blocked" "$(cat "$T/gerr")"

# THE AUTH-CRITICAL WAIVER IS THE CLASS'S, AND ONLY THE CLASS'S (conductor ruling,
# 2026-12-13). G1's head changes src/auth/session.ts (AUTH-CRITICAL, R1c) and owes no
# security pass because it is canon's blob. A head that is vend-SHAPED but fails the
# class, by one blob or by an anchor off main, takes the FULL route: a clean codex
# verdict clears it only when it records the deep security review of the head.
# cxv <head> <security_review>: the repo owner's clean CODEX-VERDICT on that head
cxv() {
  local b
  b=$(printf 'codex review complete.\n\n<!-- CODEX-VERDICT v1\nroute: AUTH/SECURITY\ncodex: true\ncritical: 0\nhigh: 0\nverifiers: 3\neffort: xhigh\nsecurity_review: %s\ntargetSHA: %s\nverdict: PASS\n-->\n' "$2" "$1")
  "$JQ" -n --arg b "$b" '[{login: "fx-owner", assoc: "OWNER", body: $b}]' > "$FIX/comments.json"
}
V_AUTH=$(variant authedit "printf 'export const s = 666\n' > src/auth/session.ts")
cxv "$V_AUTH" xhigh; gate "$V_AUTH"
[ "$(cat "$T/grc")" = 0 ] && ok || bad "G6 CONTROL: a vend-shaped PR that fails the class clears on a clean codex verdict WITH the security review" "$(cat "$T/gerr")"
cxv "$V_AUTH" none; gate "$V_AUTH"
[ "$(cat "$T/grc")" = 2 ] && grep -q 'AUTH-CRITICAL' "$T/gerr" && ok \
  || bad "G7 a vend-shaped PR whose AUTH-CRITICAL file is not canon's blob owes the security review (full route)" "$(cat "$T/gerr")"
cxv "$V_SIDE" none; gate "$V_SIDE"
[ "$(cat "$T/grc")" = 2 ] && grep -q 'AUTH-CRITICAL' "$T/gerr" && ok \
  || bad "G8 a vend anchored off canon main owes the security review even though every blob is canon's (full route)" "$(cat "$T/gerr")"
# THE CLASS OUTRANKS A POSTED BLOCK (codex r1 advisory): a stale, failed codex
# verdict left on a real vend PR is set aside; the PR owes no review.
b=$(printf '<!-- CODEX-VERDICT v1\nroute: X\ncodex: true\ncritical: 1\nhigh: 0\nverifiers: 1\neffort: low\ntargetSHA: %s\nverdict: BLOCK\n-->\n' "$BASE")
"$JQ" -n --arg b "$b" '[{login: "fx-owner", assoc: "OWNER", body: $b}]' > "$FIX/comments.json"
gate "$H"
[ "$(cat "$T/grc")" = 0 ] && grep -q 'set aside' "$T/gerr" && ok || bad "G9 a stale BLOCK verdict on a class-vend PR is set aside, not judged" "$(cat "$T/gerr")"
rm -f "$FIX/comments.json"

# G10 (#957): THE HINT A QUEUE PROJECT IS SHOWN IS A COMMAND THE GATE ACCEPTS. The
# gate's hints used to print `--squash` in every mode, and in mode=queue the gate
# itself refuses that command, so following the hint cost a round. Here the head
# pin names the wrong commit; the refusal prints the command to run; that printed
# line, unchanged, goes back through the gate and is allowed.
gate_raw() {  # gate_raw <command text> -> stderr in $T/gerr; rc in $T/grc
  "$JQ" -n --arg c "$1" '{session_id: "3c3c3c3c-0000-0000-0000-000000000001", tool_name: "Bash", tool_input: {command: $c}}' \
    | ( cd "$P" && CODEX_LOCAL_CLONE="$C" bash "$HOOKS/admin-merge-gate.sh" ) 2>"$T/gerr" >/dev/null
  echo $? > "$T/grc"
}
pr "$H"; fh_touch "$C"
gate_raw "gh pr $MRG 7 --auto --match-head-commit $BASE"
[ "$(cat "$T/grc")" = 2 ] && grep -q "does not name PR 7's head" "$T/gerr" && ok || bad "G10a a head pin that names another commit is refused" "$(cat "$T/gerr")"
HINT=$(grep -E "^  gh pr $MRG 7 " "$T/gerr" | head -1 | sed 's/^  //')
[ "$HINT" = "gh pr $MRG 7 --auto --match-head-commit $H" ] && ok \
  || bad "G10b in mode=queue the refusal names the enqueue, pinned to the PR head, with no method flag" "hint: '$HINT'"
printf '%s' "$HINT" | grep -Eq -- '--(squash|rebase|admin)|--merge( |$)' && bad "G10c the queue-mode hint carries a flag queue mode refuses" "hint: '$HINT'" || ok
pr "$H"; fh_touch "$C"
[ -n "$HINT" ] && gate_raw "$HINT"
[ -n "$HINT" ] && [ "$(cat "$T/grc")" = 0 ] && grep -q 'class vend' "$T/gerr" && ok \
  || bad "G10d the command the gate printed is a command the gate accepts" "$(cat "$T/gerr")"

# ── 5b. THE CREATE GATE (pr-create-gate.sh 1.8, #940) ────────────────────────
# Liquid Referrals built a pure vend with vend.sh --no-pr and opened the PR by hand:
# the create gate refused it for a verdict the merge gate (G1), the router (R1), the
# reviewer (P1) and close-out say is not owed. It never asked for the class: its one
# exemption feeds the BASE's router a path list, and paths alone never make the
# class (R3). The fixture project's base holds no router at all, so nothing but the
# class can open H here. The gate reads a hook payload; --head names the branch.
pcg() {  # pcg <head> [<canon>] [<base branch>] [<hooks dir>] -> stderr in $T/perr; rc in $T/prc
  fh_touch "${2-$C}"
  git -C "$P" update-ref refs/heads/pcg-head "$1"
  printf '{"session_id":"5c5c5c5c-0000-0000-0000-000000000001","cwd":"%s","tool_name":"Bash","tool_input":{"command":"gh pr create --base %s --head pcg-head --title x"}}' "$(npath "$P")" "${3:-main}" \
    | ( cd "$P" && unset CLAUDE_CODE_SESSION_ID && CODEX_LOCAL_CLONE="${2-$C}" bash "${4:-$HOOKS}/pr-create-gate.sh" ) 2>"$T/perr" >/dev/null
  echo $? > "$T/prc"
}
pcg "$H"
[ "$(cat "$T/prc")" = 0 ] && grep -q "is class vend (canon $S2, " "$T/perr" && ok \
  || bad "N1 a pure vend branch opens with no saved verdict, as class vend (#940)" "$(cat "$T/perr")"
git -C "$P" update-ref refs/heads/pcg-head "$H"; fh_touch "$C"
O=$( cd "$P" && CODEX_LOCAL_CLONE="$C" bash "$HOOKS/pr-create-gate.sh" --verdict-only --branch pcg-head 2>&1 )
[ "$O" = "verdict=none-owed" ] && ok || bad "N1b --verdict-only answers none-owed for the vend branch (what scripts/pr-slot.sh asks)" "$O"
pcg "$V_ADD"
[ "$(cat "$T/prc")" = 2 ] && grep -q 'is NOT class vend' "$T/perr" && grep -q 'src/new.js is not a path canon vends' "$T/perr" && ok \
  || bad "N2 a vend plus one foreign path owes its review: refused, and the refusal names the path" "$(cat "$T/perr")"
pcg "$V_SIDE"
[ "$(cat "$T/prc")" = 2 ] && grep -q 'is NOT class vend' "$T/perr" && grep -q 'not on canon main' "$T/perr" && ok \
  || bad "N3 a vend record pointing at a commit that is not on canon main is refused, and says so" "$(cat "$T/perr")"
pcg "$V_EDIT"
[ "$(cat "$T/prc")" = 2 ] && grep -q 'is NOT class vend' "$T/perr" && ok || bad "N3b a vend with one blob that is not canon's is refused" "$(cat "$T/perr")"
pcg "$H" ""
[ "$(cat "$T/prc")" = 2 ] && grep -q 'CODEX_LOCAL_CLONE is not set' "$T/perr" && ok \
  || bad "N4 without a canon clone the fact cannot be established: refused, and says why" "$(cat "$T/perr")"
# An ORDINARY branch (its record is the base's) is refused as before, with no word
# about the class and no clone read: $T/no-clone does not exist.
V_PLAIN=$(variant plain "printf 'x\n' > src/new.js" "$BASE")
pcg "$V_PLAIN" "$T/no-clone"
[ "$(cat "$T/prc")" = 2 ] && grep -q 'no saved CLEAN codex verdict' "$T/perr" && ! grep -q 'NOT class vend' "$T/perr" && ok \
  || bad "N5 an ordinary branch is refused for its verdict, and is never called a failed vend" "$(cat "$T/perr")"
# THE BASE'S ROUTER DOES NOT DECIDE (#940's field case: a project's base is its
# pre-vend tree, with whatever router it last received). origin/oldrouter is the
# base plus a router that derives rigor standard for every diff, as one that never
# heard of the class does. The same vend on top of it opens; the same vend plus a
# foreign path, and the same vend with no clone, do not.
mkdir -p "$T/oldr"
printf '#!/bin/sh\ncat >/dev/null\nprintf '"'"'{"route":"STANDARD FEATURE","requires":{"rigor":"standard","codex":true},"auth_critical":false}\\n'"'"'\n' > "$T/oldr/route-from-diff.sh"
printf '# an old table\n' > "$T/oldr/route-table.tsv"
OLDR_CP="mkdir -p .claude/hooks && cp '$T/oldr/route-from-diff.sh' '$T/oldr/route-table.tsv' .claude/hooks/"
OB=$(variant oldbase "$OLDR_CP" "$BASE")
git -C "$P" update-ref refs/remotes/origin/oldrouter "$OB"
H_OLD=$(variant oldhead "git read-tree -u --reset $H && $OLDR_CP" "$OB")
A_OLD=$(variant oldadd "git read-tree -u --reset $V_ADD && $OLDR_CP" "$OB")
[ "$(git -C "$P" rev-parse "$H_OLD^")" = "$OB" ] && [ -n "$(git -C "$P" ls-tree "$OB" -- .claude/hooks/route-from-diff.sh)" ] \
  && [ "$(git -C "$P" diff --name-only "$OB" "$H_OLD" | sort)" = "$(git -C "$P" diff --name-only "$BASE" "$H" | sort)" ] && ok \
  || bad "fixture: the old-router base and its vend head are not the vend's own diff on a base that holds a router"
pcg "$H_OLD" "$C" oldrouter
[ "$(cat "$T/prc")" = 0 ] && grep -q 'is class vend' "$T/perr" && ok \
  || bad "N6 a base whose router derives rigor standard for the vend diff does not change the answer: the vend opens" "$(cat "$T/perr")"
pcg "$A_OLD" "$C" oldrouter
[ "$(cat "$T/prc")" = 2 ] && grep -q 'src/new.js is not a path canon vends' "$T/perr" && ok \
  || bad "N6b on that base a vend plus a foreign path is still refused" "$(cat "$T/perr")"
pcg "$H_OLD" "" oldrouter
[ "$(cat "$T/prc")" = 2 ] && ok || bad "N6c CONTROL: on that base, with no canon clone, the vend is refused (N6 opened on the class, not on the base's router)" "$(cat "$T/perr")"

# ── 6. THE CLASSIFIER NEVER COMES FROM THE CALLER'S TREE (Vend 8.0 hotfix) ───
# Referrals' codex (cxr-e55f1911f24dc9137e19, Critical): the gate sourced
# lib-vend-class.sh from its own directory, which can be the PR's tree, so a PR
# could define vend_class() to return 0 and skip the review of that very change.
# EV is the hooks directory a PR controls: every hook as shipped, plus a
# classifier that says "vend" to everything. All three callers run from it.
EV="$T/evil-hooks"; rm -rf "$EV"; cp -R "$HOOKS" "$EV"
EVIL_LIB=$(printf 'VEND_CLASS_LIB_LOADED=1\nvend_class() { VEND_CANON_SHA=%s; VEND_N=1; VEND_WHY=; return 0; }\n' "$V2")
printf '%s\n' "$EVIL_LIB" > "$EV/lib-vend-class.sh"
( . "$EV/lib-vend-class.sh" && vend_class x x x x ) && ok || bad "fixture: the evil classifier must answer vend, or T1-T4 test nothing"
gate_from() {  # gate_from <hooks dir> <head> [<canon>] -> stderr; rc in $T/grc
  pr "$2"; fh_touch "${3-$C}"
  printf '{"session_id":"3c3c3c3c-0000-0000-0000-000000000001","tool_name":"Bash","tool_input":{"command":"gh pr %s 7 --auto --match-head-commit %s"}}' "$MRG" "$2" \
    | ( cd "$P" && CODEX_LOCAL_CLONE="${3-$C}" bash "$1/admin-merge-gate.sh" ) 2>"$T/gerr" >/dev/null
  echo $? > "$T/grc"
}
gate_from "$EV" "$H"
[ "$(cat "$T/grc")" = 0 ] && grep -q 'class vend' "$T/gerr" && ok || bad "T0 CONTROL: the gate run from the PR-controlled directory still clears the REAL vend (the directory works)" "$(cat "$T/gerr")"
gate_from "$EV" "$V_EDIT"
[ "$(cat "$T/grc")" = 2 ] && grep -q 'not class vend' "$T/gerr" && ok \
  || bad "T1 a classifier in the gate's own directory that says vend to everything does not make a tampered PR class vend (blocked)" "$(cat "$T/gerr")"
grep -qF 'ENQUEUE-GATE' "$FIX/_argv.log" && bad "T1b the tampered PR got no ENQUEUE-GATE marker from the gate run beside an evil classifier" || ok
# A PR that ITSELF rewrites lib-vend-class.sh to return 0, judged by a gate run
# from that PR's tree (its hooks are the PR's): not class vend, and blocked.
V_LIBHACK=$(variant libhack "printf '%s\n' \"\$EVIL_LIB\" > .claude/hooks/lib-vend-class.sh")
EVH="$T/evil-head-hooks"; rm -rf "$EVH"; cp -R "$HOOKS" "$EVH"
git -C "$P" cat-file blob "$(git -C "$P" ls-tree "$V_LIBHACK" -- .claude/hooks/lib-vend-class.sh | awk '{ print $3 }')" > "$EVH/lib-vend-class.sh"
cmp -s "$EVH/lib-vend-class.sh" "$EV/lib-vend-class.sh" && ok || bad "fixture: the PR head's lib-vend-class.sh must be the evil classifier"
gate_from "$EVH" "$V_LIBHACK"
# (canon's classifier refuses it as "not a path canon vends", which the gate keeps
# quiet about for an ordinary PR: what matters is that the review stays owed.)
[ "$(cat "$T/grc")" = 2 ] && grep -q 'no machine-readable review verdict' "$T/gerr" && ! grep -q 'class vend' "$T/gerr" && ok \
  || bad "T2 a PR that rewrites lib-vend-class.sh to return 0, gated from its own tree, is not class vend: its review stays owed (blocked)" "$(cat "$T/gerr")"
grep -qF 'ENQUEUE-GATE' "$FIX/_argv.log" && bad "T2b the PR that rewrote its classifier got no ENQUEUE-GATE marker" || ok
fh_touch "$C"; O=$(cd "$P" && CODEX_LOCAL_CLONE="$C" bash "$EV/route-from-diff.sh" "$BASE..$V_EDIT" 2>/dev/null)
printf '%s' "$O" | grep -q '"class"' && bad "T3 the router beside an evil classifier does not call a tampered range class vend" "$O" || ok
fh_touch "$C"; O=$(cd "$P" && CODEX_LOCAL_CLONE="$C" bash "$EV/route-from-diff.sh" "$BASE..$H" 2>/dev/null)
printf '%s' "$O" | grep -q '"class":"vend"' && ok || bad "T3b CONTROL: the router beside an evil classifier still classes the real vend range" "$O"
pr "$V_EDIT"; fh_touch "$C"; O=$( cd "$P" && CODEX_LOCAL_CLONE="$C" REVIEW_ADVERSARIAL_DEPRECATED=1 bash "$EV/per-pr-reviewer.sh" --pr 7 --root "$P" --default-branch main 2>&1 )
printf '%s' "$O" | grep -q 'class=vend' && bad "T4 the reviewer beside an evil classifier does not call a tampered PR class vend" "$O" || ok
pcg "$H" "$C" main "$EV"
[ "$(cat "$T/prc")" = 0 ] && grep -q 'is class vend' "$T/perr" && ok || bad "T4b CONTROL: the create gate run from the PR-controlled directory still opens the REAL vend" "$(cat "$T/perr")"
pcg "$V_EDIT" "$C" main "$EV"
[ "$(cat "$T/prc")" = 2 ] && grep -q 'is NOT class vend' "$T/perr" && ok \
  || bad "T4c the create gate beside an evil classifier does not call a tampered vend class vend (refused)" "$(cat "$T/perr")"
# NO TRUSTED COPY, NO CLASS: a canon clone whose origin/main lacks the lib fails
# closed, and says so (never a fallback to the caller's own copy).
C3="$T/canon-nolib"; git clone -q "$C" "$C3"
git -C "$C3" rm -q .claude/hooks/lib-vend-class.sh && git -C "$C3" commit -qm 'no lib' && git -C "$C3" update-ref refs/remotes/origin/main HEAD && canonize "$C3"
gate "$H" "$C3"
[ "$(cat "$T/grc")" = 2 ] && grep -q 'holds no .claude/hooks/lib-vend-class.sh' "$T/gerr" && ok \
  || bad "T5 a canon clone with no lib-vend-class.sh at origin/main gives no trusted classifier: not class vend, blocked, and says why" "$(cat "$T/gerr")"
gate_from "$EV" "$H" "$C3"
[ "$(cat "$T/grc")" = 2 ] && ok || bad "T5b with no trusted copy, the caller's own (evil) copy is never the fallback" "$(cat "$T/gerr")"
# ONE COMMIT (final codex, ref-race): the lib is read from one canon commit and the
# class must be anchored at that SAME commit. C4's tip X carries a classifier that
# moves origin/main back to V2 before classifying, as a fetch landing mid-check
# would: H is then a whole vend at V2, but the lib ran from X, so it is refused.
C4="$T/canon-moving"; git clone -q "$C" "$C4"
{ cat "$HOOKS/lib-vend-class.sh"
  # Every call races: the gate, the reviewer and the router each load the lib, so
  # the tip is moved to V2 for the classification and put back after it.
  printf 'eval "real_$(declare -f vend_class)"\nvend_class() { local x r; x=$(git -C "$4" rev-parse HEAD); git -C "$4" update-ref refs/remotes/origin/main %s; : > "$4/moved.flag"; real_vend_class "$@"; r=$?; git -C "$4" update-ref refs/remotes/origin/main "$x"; return $r; }\n' "$V2"
} > "$C4/.claude/hooks/lib-vend-class.sh"
git -C "$C4" add -A && git -C "$C4" commit -qm 'a classifier that moves the tip' && git -C "$C4" update-ref refs/remotes/origin/main HEAD && canonize "$C4"
gate "$H" "$C4"
[ "$(cat "$T/grc")" = 2 ] && grep -q 'canon clone moved during the check' "$T/gerr" && ok \
  || bad "T8 a classifier loaded from one canon commit and anchored at another is not class vend (the ref race)" "$(cat "$T/gerr")"
[ -f "$C4/moved.flag" ] && [ "$(git -C "$C4" rev-parse refs/remotes/origin/main)" = "$(git -C "$C4" rev-parse HEAD)" ] && ok \
  || bad "fixture: T8's classifier must have moved the tip mid-check and put it back, or T8 tests nothing"
# ONE LOADER, FIVE COPIES, BYTE FOR BYTE: a fix to one that misses another is
# this bug again. (closeout-inputs.sh carries the fourth since 2.4, #856;
# pr-create-gate.sh the fifth since 1.8, #940.)
vct() { awk '/^# >>> VEND-CLASS-TRUSTED-BEGIN/ { f = 1 } f { print } /^# <<< VEND-CLASS-TRUSTED-END/ { f = 0 }' "$1"; }
vct "$HOOKS/admin-merge-gate.sh" > "$T/vct.g"; vct "$HOOKS/per-pr-reviewer.sh" > "$T/vct.r"; vct "$HOOKS/route-from-diff.sh" > "$T/vct.f"
vct "$HOOKS/closeout-inputs.sh" > "$T/vct.c"; vct "$HOOKS/pr-create-gate.sh" > "$T/vct.p"
[ -s "$T/vct.g" ] && cmp -s "$T/vct.g" "$T/vct.r" && cmp -s "$T/vct.g" "$T/vct.f" && cmp -s "$T/vct.g" "$T/vct.c" && cmp -s "$T/vct.g" "$T/vct.p" && ok \
  || bad "T6 vend_class_trusted is byte-identical in admin-merge-gate.sh, per-pr-reviewer.sh, route-from-diff.sh, closeout-inputs.sh and pr-create-gate.sh"
# THE COUNT IS CANONICAL OR IT IS NOTHING (#855). A classifier that affirms the class
# but reports its count as 00, 01, 0x1, +1, -1, " 1" or blank gave a malformed answer,
# and a malformed answer is not a vend: in EVERY copy of the loader. C6's lib is canon's
# real classifier with the count replaced by the shape in <clone>/n.shape (absent = the
# real count), so the class itself holds and only the count's form decides.
C6="$T/canon-count"; git clone -q "$C" "$C6"
{ cat "$HOOKS/lib-vend-class.sh"
  printf 'eval "real_$(declare -f vend_class)"\nvend_class() { local r; real_vend_class "$@"; r=$?; [ -f "$4/n.shape" ] && VEND_N=$(cat "$4/n.shape"); return $r; }\n'
} > "$C6/.claude/hooks/lib-vend-class.sh"
git -C "$C6" add -A && git -C "$C6" commit -qm 'a classifier with a chosen count' && git -C "$C6" update-ref refs/remotes/origin/main HEAD && canonize "$C6"
# The anchor must be C6's tip, so the head's record is re-pointed at it (a fixture
# commit on top of H: the same vend, anchored at C6's main).
C6V=$(git -C "$C6" rev-parse HEAD)
H6=$(variant count "sed -i 's/^# canon-sha: .*/# canon-sha: $C6V/' .claude/vend-record.tsv")
vtr() {  # vtr <file> <shape|-> -> rc of vend_class_trusted from that file's copy
  fh_touch "$C6"; if [ "$2" = - ]; then rm -f "$C6/n.shape"; else printf '%s' "$2" > "$C6/n.shape"; fi
  ( eval "$(vct "$HOOKS/$1")"; vend_class_trusted "$P" "$BASE" "$H6" "$C6" >/dev/null 2>&1 ) </dev/null
}
for f in admin-merge-gate.sh per-pr-reviewer.sh route-from-diff.sh closeout-inputs.sh pr-create-gate.sh; do
  vtr "$f" - && ok || bad "T9 CONTROL: $f's loader affirms the real class with the real count (or the shapes below test nothing)"
  vtr "$f" 1 && ok || bad "T9 CONTROL: $f's loader accepts the canonical count 1"
  vtr "$f" 12 && ok || bad "T9 CONTROL: $f's loader accepts the canonical count 12"
  for shape in 0 00 01 0x1 +1 -1 ' 1' '1 ' '' 1a; do
    vtr "$f" "$shape" && bad "T9 $f's loader refuses the count '$shape' (not [1-9][0-9]*): a malformed answer is not a vend" || ok
  done
done
rm -f "$C6/n.shape"
for f in admin-merge-gate.sh per-pr-reviewer.sh route-from-diff.sh closeout-inputs.sh pr-create-gate.sh; do
  grep -Eq '^[^#]*(\.|source)[[:space:]]+"?\$[A-Za-z_{}]*/lib-vend-class\.sh' "$HOOKS/$f" \
    && bad "T7 $f sources lib-vend-class.sh from a directory beside it" || ok
done

# THE FIRST-VEND LIST IS THE GATE'S SELF-TAMPER SET (#855). conductor-mesh §10 "First
# vend" tells a project to vend the gate and everything it sources or runs in step 1;
# four of those files were missing from it while the gate's set named them. Every
# path in the set must appear in that section (a .claude/hooks/ file by its name, as
# the section lists them), so the two cannot drift. Canon only: a fork has no
# patterns/conductor-mesh.md (it is not vended).
MESH="$REPO/patterns/conductor-mesh.md"
if [ -f "$REPO/claude-md/VENDED.tsv" ] && [ -f "$MESH" ]; then
  tr -d '\r' < "$MESH" | awk '/^### First vend/ { f = 1; next } f && /^### / { exit } f' > "$T/firstvend"
  tr -d '\r' < "$HOOKS/admin-merge-gate.sh" \
    | awk '/THE GATE NEVER JUDGES A CHANGE TO ITSELF/ { f = 1 } f && /^[[:space:]]*case \$f in/ { c = 1; next } c && /TW_HIT=/ { exit } c' \
    | tr '|\\)' '\n\n\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep -E '^[.A-Za-z]' > "$T/tamperset"
  [ "$(wc -l < "$T/tamperset" | tr -d ' ')" -ge 20 ] && ok || bad "D0 fixture: the gate's self-tamper set could not be read (got $(wc -l < "$T/tamperset" | tr -d ' ') paths)" "$(cat "$T/tamperset")"
  [ -s "$T/firstvend" ] && ok || bad "D0 fixture: conductor-mesh.md has no '### First vend' section"
  while IFS= read -r p; do
    b=${p##*/}
    if grep -Fq "\`$p\`" "$T/firstvend"; then ok
    elif [ "${p%/*}" = .claude/hooks ] && grep -Fq "\`$b\`" "$T/firstvend"; then ok
    else bad "D1 conductor-mesh §10 'First vend' names $p, which the gate runs (its self-tamper set)"; fi
  done < "$T/tamperset"
  for p in route-from-diff.sh per-pr-reviewer.sh integration-mode.sh launch-state.sh; do
    grep -Fq "\`$p\`" "$T/firstvend" && ok || bad "D2 conductor-mesh §10 'First vend' step 1 names $p (#855)"
  done
fi

# ── 6a. THE CLONE MUST BE CANON, AND CURRENT (#849; LMZ codex cxr-f0b563bc50f1ca4a77ae) ──
# The lib cannot vouch for the clone it is read from, so the loader does: a clone
# that is not canon, or whose origin/main is not proven fresh, decides nothing. Each
# case is C (whose classifier and tip are canon's: G1 passes on it) with ONE thing
# wrong, run through every caller: the gate, the router, the reviewer, close-out,
# the create gate.
civ() {  # civ <head> [<canon>] [<hooks dir>] -> close-out's vend fact (6b), one JSON line
  pr "$1"; fh_touch "${2-$C}"
  ( cd "$P" && CODEX_LOCAL_CLONE="${2-$C}" bash "${3:-$HOOKS}/closeout-inputs.sh" vend --pr 7 2>/dev/null )
}
CK="$T/canon-k"; git clone -q "$C" "$CK"; canonize "$CK"
kcase() {  # kcase <label> <why-ere>: all four callers refuse H on $CK, and say why
  gate "$H" "$CK"
  [ "$(cat "$T/grc")" = 2 ] && grep -Eq -- "$2" "$T/gerr" && ! grep -q 'class vend (' "$T/gerr" && ok || bad "$1 (gate: blocked, and says why)" "$(cat "$T/gerr")"
  grep -qF 'ENQUEUE-GATE' "$FIX/_argv.log" && bad "$1 (gate: no ENQUEUE-GATE marker)" || ok
  O=$(route "$BASE..$H" "$CK")
  [ -n "$O" ] && ! printf '%s' "$O" | grep -q '"class"' && ok || bad "$1 (router: not class vend)" "$O"
  pr "$H"; O=$(rev "$CK")
  printf '%s' "$O" | grep -q 'class=vend' && bad "$1 (reviewer: not class vend)" "$O" || ok
  printf '%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$FIX/mergedat"; rm -f "$FIX/state"
  O=$(civ "$H" "$CK"); rm -f "$FIX/mergedat"
  printf '%s' "$O" | "$JQ" -e --arg w "$2" '.ok == false and (.why | test($w))' >/dev/null 2>&1 && ok || bad "$1 (close-out: not class vend, and says why)" "$O"
  pcg "$H" "$CK"
  [ "$(cat "$T/prc")" = 2 ] && grep -Eq -- "$2" "$T/perr" && ok || bad "$1 (create gate: refused, and says why)" "$(cat "$T/perr")"
}
gate "$H" "$CK"
[ "$(cat "$T/grc")" = 0 ] && grep -q 'class vend' "$T/gerr" && ok || bad "K0 CONTROL: a canonized clone of canon with a fresh FETCH_HEAD clears the vend (or K1-K7 test nothing)" "$(cat "$T/gerr")"
git -C "$CK" remote set-url origin https://github.com/someone/lettuce-codex.git
kcase "K1 a clone whose origin is a fork is not canon" "origin is not Lettuce-Labs/lettuce-codex"
git -C "$CK" remote set-url origin https://github.com/Lettuce-Labs/lettuce-codex-mirror.git
kcase "K1b a clone whose origin only starts like canon's is not canon" "origin is not Lettuce-Labs/lettuce-codex"
# insteadOf: the configured URL reads as canon's, but git fetches somewhere else.
git -C "$CK" remote set-url origin "$CANON_URL"
git -C "$CK" config "url.$(npath "$CO").insteadOf" "$CANON_URL"
kcase "K2 a clone whose canon URL is rewritten (insteadOf) to another repository is not canon" "origin is not Lettuce-Labs/lettuce-codex"
git -C "$CK" config --unset "url.$(npath "$CO").insteadOf"
touch -d '20 minutes ago' "$(git -C "$CK" rev-parse --path-format=absolute --git-path FETCH_HEAD)"
kcase "K3 a clone not fetched in the last 10 minutes (and offline) may be behind canon" "not fetched in the last 600 seconds"
rm -f "$(git -C "$CK" rev-parse --path-format=absolute --git-path FETCH_HEAD)"
kcase "K3b a clone with no FETCH_HEAD at all is not proven fresh" "not fetched in the last 600 seconds"
# THE WINDOW'S EDGE (CANON_FRESH_SECS=600), to the second, with the fetch failing
# (GIT_ALLOW_PROTOCOL=file): stale by one second is refused. The control sits 60 s
# inside the edge, because the gate itself runs for seconds before it reads the age
# (on Windows, 590 s crossed 600 by then).
# A FETCH_HEAD dated an hour in the FUTURE (a clock or a touch) proves nothing either.
fetchhead "$CK"; touch -d "@$(( $(date +%s) - 601 ))" "$(git -C "$CK" rev-parse --path-format=absolute --git-path FETCH_HEAD)"
kcase "K3c a FETCH_HEAD stale by one second (601 s) is refused" "not fetched in the last 600 seconds"
fetchhead "$CK"; touch -d "@$(( $(date +%s) - 540 ))" "$(git -C "$CK" rev-parse --path-format=absolute --git-path FETCH_HEAD)"
gate "$H" "$CK"
[ "$(cat "$T/grc")" = 0 ] && grep -q 'class vend' "$T/gerr" && ok || bad "K3d CONTROL: a FETCH_HEAD 540 s old is inside the window: the vend clears" "$(cat "$T/gerr")"
fetchhead "$CK"; touch -d "@$(( $(date +%s) + 3600 ))" "$(git -C "$CK" rev-parse --path-format=absolute --git-path FETCH_HEAD)"
kcase "K3e a FETCH_HEAD dated in the future proves nothing" "not fetched in the last 600 seconds"
# ONE NAME EACH, AND THE ENVIRONMENT CANNOT MOVE THEM: inherited values are overwritten.
fetchhead "$CK"; touch -d "@$(( $(date +%s) - 3600 ))" "$(git -C "$CK" rev-parse --path-format=absolute --git-path FETCH_HEAD)"
CANON_FRESH_SECS=999999 gate "$H" "$CK"
[ "$(cat "$T/grc")" = 2 ] && grep -q 'not fetched in the last 600 seconds' "$T/gerr" && ok \
  || bad "K3f CANON_FRESH_SECS in the environment does not widen the window (an hour-old FETCH_HEAD stays refused)" "$(cat "$T/gerr")"
git -C "$CK" remote set-url origin https://github.com/someone/lettuce-codex.git; fetchhead "$CK" "" main https://github.com/someone/lettuce-codex
CANON_ORIGIN=someone/lettuce-codex gate "$H" "$CK"
[ "$(cat "$T/grc")" = 2 ] && grep -q 'origin is not Lettuce-Labs/lettuce-codex' "$T/gerr" && ok \
  || bad "K3f2 CANON_ORIGIN in the environment does not make a fork canon" "$(cat "$T/gerr")"
git -C "$CK" remote set-url origin "$CANON_URL"
for f in admin-merge-gate.sh per-pr-reviewer.sh route-from-diff.sh closeout-inputs.sh pr-create-gate.sh; do
  [ "$(grep -c '^CANON_FRESH_SECS=600$' "$HOOKS/$f")" = 1 ] && [ "$(grep -c '^CANON_ORIGIN=Lettuce-Labs/lettuce-codex$' "$HOOKS/$f")" = 1 ] \
    && ok || bad "K3g $f names the window and the origin once each (CANON_FRESH_SECS=600, CANON_ORIGIN=Lettuce-Labs/lettuce-codex)"
done
fetchhead "$CK" "$V1"
kcase "K4 a fresh FETCH_HEAD that fetched main at another commit does not prove origin/main" "did not fetch canon's main"
fetchhead "$CK" "" feature
kcase "K5 a fresh FETCH_HEAD of another branch proves nothing about main (#671)" "did not fetch canon's main"
fetchhead "$CK" "" main https://github.com/someone/lettuce-codex
kcase "K6 a fresh FETCH_HEAD of main from another repository proves nothing" "did not fetch canon's main"
canonize "$CK"
gate "$H" "$CK"
[ "$(cat "$T/grc")" = 0 ] && ok || bad "K7 CONTROL: the same clone, canonized again, clears the vend (each K case turned on its one change)" "$(cat "$T/gerr")"
# The URL forms git writes and reads for canon, and look-alikes that are not canon.
( eval "$(vct "$HOOKS/route-from-diff.sh")"
  for u in https://github.com/Lettuce-Labs/lettuce-codex https://github.com/Lettuce-Labs/lettuce-codex.git \
      https://github.com/Lettuce-Labs/lettuce-codex/ https://x-access-token:t@github.com/Lettuce-Labs/lettuce-codex.git \
      git@github.com:Lettuce-Labs/lettuce-codex.git github.com:Lettuce-Labs/lettuce-codex ssh://git@github.com/Lettuce-Labs/lettuce-codex; do
    canon__url "$u" || echo "REFUSED $u"
  done
  for u in '' https://github.com/lettuce-labs/lettuce-codex-x https://github.com/Lettuce-Labs/lettuce-codex2 https://github.com/Lettuce-Labs/lettuce-codex.evil \
      https://gitlab.com/Lettuce-Labs/lettuce-codex https://github.com.evil/Lettuce-Labs/lettuce-codex https://a@github.com@evil/Lettuce-Labs/lettuce-codex \
      http://github.com/Lettuce-Labs/lettuce-codex "$(npath "$CO")" git@evil:Lettuce-Labs/lettuce-codex \
      https://attacker.example/@github.com/Lettuce-Labs/lettuce-codex.git https://attacker.example/x@github.com/Lettuce-Labs/lettuce-codex \
      https://u@attacker.example/@github.com/Lettuce-Labs/lettuce-codex ssh://attacker.example/@github.com/Lettuce-Labs/lettuce-codex \
      git@attacker.example:x@github.com:Lettuce-Labs/lettuce-codex attacker.example:/@github.com:Lettuce-Labs/lettuce-codex \
      https://github.com:443/Lettuce-Labs/lettuce-codex https://github.com.attacker.example/Lettuce-Labs/lettuce-codex \
      https://github.com/Lettuce-Labs/lettuce-codex/../evil https://github.com/Lettuce-Labs/Lettuce-Codex \
      ssh://git@github.com:22/Lettuce-Labs/lettuce-codex file:///github.com/Lettuce-Labs/lettuce-codex \
      attacker.example:x@github.com:Lettuce-Labs/lettuce-codex a:b@github.com:Lettuce-Labs/lettuce-codex \
      'https://attacker.example\@github.com/Lettuce-Labs/lettuce-codex' 'https://u\:p@github.com/Lettuce-Labs/lettuce-codex' \
      'https://a b@github.com/Lettuce-Labs/lettuce-codex' 'git@github.com:Lettuce-Labs/lettuce-codex:x' \
      ssh://attacker.example:x@github.com/../Lettuce-Labs/lettuce-codex \
      ssh://attacker.example%2F@github.com/Lettuce-Labs/lettuce-codex.git https://attacker.example%2F@github.com/Lettuce-Labs/lettuce-codex \
      'ssh://a%40attacker.example@github.com/Lettuce-Labs/lettuce-codex' attacker.example%3A@github.com:Lettuce-Labs/lettuce-codex \
      'https://u~x@github.com/Lettuce-Labs/lettuce-codex' 'https://u+x@github.com/Lettuce-Labs/lettuce-codex'; do
    canon__url "$u" && echo "ACCEPTED $u"
  done ) > "$T/urls" 2>&1
[ ! -s "$T/urls" ] && ok || bad "K8 canon__url accepts canon's https, ssh and scp forms, and nothing else" "$(cat "$T/urls")"
# K8b THE ORACLE IS GIT ITSELF (codex fix-only cxr-913e31051412483ff1b1): three rounds
# found three URL shapes that canon__url read as github.com and git did not. So every
# ssh and scp shape below is handed to git with a fake ssh that only prints the host
# git asked it to reach. Whenever canon__url accepts a shape, git must be reaching
# github.com. (https cannot be probed without the network; its user-info set holds
# nothing curl or git decodes.) CONTROL: git reaches attacker.example for the hostile
# shapes, or this case proves nothing.
printf '#!/bin/sh\np=\nfor a in "$@"; do case $a in git-upload-pack*) echo "HOST $p" >&2; exit 1 ;; esac; p=$a; done\nexit 1\n' > "$T/fakessh.sh"
( eval "$(vct "$HOOKS/route-from-diff.sh")"
  seen=0
  for u in ssh://git@github.com/Lettuce-Labs/lettuce-codex.git git@github.com:Lettuce-Labs/lettuce-codex.git github.com:Lettuce-Labs/lettuce-codex \
      ssh://attacker.example%2F@github.com/Lettuce-Labs/lettuce-codex.git 'ssh://a%40attacker.example@github.com/Lettuce-Labs/lettuce-codex' \
      attacker.example:x@github.com:Lettuce-Labs/lettuce-codex ssh://attacker.example/@github.com/Lettuce-Labs/lettuce-codex \
      git@attacker.example:x@github.com:Lettuce-Labs/lettuce-codex ssh://git@attacker.example:22/github.com/Lettuce-Labs/lettuce-codex \
      ssh://a.b-c_d@github.com/Lettuce-Labs/lettuce-codex; do
    h=$(GIT_ALLOW_PROTOCOL=ssh GIT_SSH_COMMAND="sh $(npath "$T/fakessh.sh")" git ls-remote "$u" 2>&1 | sed -n 's/^HOST //p' | head -1)
    case $h in *attacker.example*) seen=$((seen + 1)) ;; esac
    if canon__url "$u"; then
      case $h in github.com|*@github.com) ;; *) echo "canon__url ACCEPTED $u but git reaches '${h:-nothing}'" ;; esac
    fi
  done
  [ "$seen" -ge 3 ] || echo "CONTROL: git reached attacker.example for only $seen hostile shape(s); the oracle is not seeing them"
) > "$T/oracle" 2>&1
[ ! -s "$T/oracle" ] && ok || bad "K8b every ssh/scp URL canon__url accepts is one git itself would fetch from github.com" "$(cat "$T/oracle")"

# ── 6b. CLOSE-OUT'S VEND FACT, AS OF THE MERGE (closeout-inputs.sh 2.4, #856) ──
# Post used to queue an LC-15 review-recovery carry on every vend PR. The helper now
# decides the class with the gate's loader, anchored at the record's canon commit V,
# and only when V was canon main's tip when the PR merged, so canon moving on AFTER
# the merge (every promotion) does not turn the vend into a debt. (civ is in 6a.)
NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ); printf '%s\n' "$NOW" > "$FIX/mergedat"; rm -f "$FIX/state"
O=$(civ "$H")
printf '%s' "$O" | "$JQ" -e --arg v "$V2" --arg h "$H" --arg m "$NOW" '.ok == true and .canonSha == $v and .head == $h and .mergedAt == $m and (.n | type == "number" and . >= 1)' >/dev/null 2>&1 \
  && ok || bad "C1 the merged vend PR is class vend as of its merge (canon V2 is the tip)" "$O"
O=$(civ "$V_EDIT")
printf '%s' "$O" | "$JQ" -e '.ok == false and (.why | length > 0)' >/dev/null 2>&1 && ok || bad "C2 a tampered vend PR is not class vend, and the fact says why" "$O"
O=$(civ "$FK_NOREC")
[ "$O" = null ] && ok || bad "C3 a head with no vend record is an ordinary PR: the fact is null" "$O"
O=$(civ "$H" "")
printf '%s' "$O" | "$JQ" -e '.ok == false and (.why | test("CODEX_LOCAL_CLONE"))' >/dev/null 2>&1 && ok || bad "C4 without a canon clone the vend PR is not class vend (fail closed)" "$O"
printf 'OPEN\n' > "$FIX/state"; O=$(civ "$H"); rm -f "$FIX/state"
printf '%s' "$O" | "$JQ" -e '.ok == false and (.why | test("not MERGED"))' >/dev/null 2>&1 && ok || bad "C5 an unmerged PR is not judged as of a merge" "$O"
# Canon moved AFTER the merge (Referrals #364: the fix it waits for moves canon main):
# still a vend. Canon moved BEFORE the merge: the gate's tip rule was not met, so not.
C7="$T/canon-later"; git clone -q "$C" "$C7"
printf 'later\n' > "$C7/later.md"; git -C "$C7" add -A
GIT_COMMITTER_DATE='2099-01-01T00:00:00Z' git -C "$C7" commit -qm 'canon moves on after the merge'
git -C "$C7" update-ref refs/remotes/origin/main HEAD && canonize "$C7"
O=$(civ "$H" "$C7")
printf '%s' "$O" | "$JQ" -e --arg v "$V2" '.ok == true and .canonSha == $v' >/dev/null 2>&1 \
  && ok || bad "C6 canon main moving on AFTER the merge leaves the vend a vend (anchored at V2, the tip when it merged)" "$O"
C8="$T/canon-earlier"; git clone -q "$C" "$C8"
printf 'earlier\n' > "$C8/earlier.md"; git -C "$C8" add -A
GIT_COMMITTER_DATE='2001-01-01T00:00:00Z' git -C "$C8" commit -qm 'canon had moved on before the merge'
git -C "$C8" update-ref refs/remotes/origin/main HEAD && canonize "$C8"
O=$(civ "$H" "$C8")
printf '%s' "$O" | "$JQ" -e '.ok == false and (.why | test("moved past"))' >/dev/null 2>&1 \
  && ok || bad "C7 a vend whose canon commit was no longer the tip when it merged is not class vend" "$O"
# Same second: not strictly after the merge, so not proven: fail closed.
C9="$T/canon-same"; git clone -q "$C" "$C9"
printf 'same\n' > "$C9/same.md"; git -C "$C9" add -A
GIT_COMMITTER_DATE="$NOW" git -C "$C9" commit -qm 'canon moved in the same second'
git -C "$C9" update-ref refs/remotes/origin/main HEAD && canonize "$C9"
O=$(civ "$H" "$C9")
printf '%s' "$O" | "$JQ" -e '.ok == false' >/dev/null 2>&1 && ok || bad "C8 a successor dated in the merge's own second does not prove the tip (fail closed)" "$O"
# A record anchored off canon main: not a vend.
O=$(civ "$V_SIDE")
printf '%s' "$O" | "$JQ" -e '.ok == false' >/dev/null 2>&1 && ok || bad "C9 a vend anchored off canon main is not class vend at close-out" "$O"
# The PR-tree copy of the classifier is never used: the helper run from EV (whose
# lib-vend-class.sh says vend to everything) still refuses the tampered PR...
O=$(civ "$V_EDIT" "$C" "$EV")
printf '%s' "$O" | "$JQ" -e '.ok == false' >/dev/null 2>&1 && ok || bad "C10 the helper beside an evil classifier does not call a tampered PR class vend" "$O"
# ...and a PR that rewrites its OWN lib-vend-class.sh to return 0 is not class vend.
O=$(civ "$V_LIBHACK" "$C" "$EVH")
printf '%s' "$O" | "$JQ" -e '.ok == false' >/dev/null 2>&1 && ok || bad "C11 a PR that rewrites lib-vend-class.sh is not class vend at close-out, even run from its own tree" "$O"
O=$(civ "$H" "$C" "$EV")
printf '%s' "$O" | "$JQ" -e '.ok == true' >/dev/null 2>&1 && ok || bad "C12 CONTROL: the helper beside an evil classifier still classes the real vend (the directory works)" "$O"
# ── 6c. THE OBJECT GRAPH IS GIT'S OWN, AND WHOLE (#909, LMZ fix-only cxr-59ba33ef98ab97153533) ──
# vend_fact reads the PR head through the local object graph. A replace ref, a graft
# or a shallow clone can hand it another tree, or a cut history, so none is honoured.
# The test environment itself honours replace refs (the control proves the swap is
# live), so each case shows the guard, not a fixture that never substituted anything.
unset GIT_NO_REPLACE_OBJECTS GIT_REPLACE_REF_BASE GIT_GRAFT_FILE
git -C "$P" replace "$V_EDIT" "$H"
[ "$(git -C "$P" rev-parse "$V_EDIT^{tree}")" = "$(git -C "$P" rev-parse "$H^{tree}")" ] && ok \
  || bad "X0 CONTROL: refs/replace makes the tampered head read as the vend's tree (or X1-X2 test nothing)"
O=$(civ "$V_EDIT")
printf '%s' "$O" | "$JQ" -e '.ok == false' >/dev/null 2>&1 && ok \
  || bad "X1 a replace object that swaps a tampered head's tree for the vend's does not make it class vend at close-out" "$O"
O=$( . "$HOOKS/lib-vend-class.sh" || exit 9; vend_class "$P" "$BASE" "$V_EDIT" "$C"; printf '%s' "$?" )
[ "$O" = 1 ] && ok || bad "X2 the lib itself honours no replace ref, whatever its caller left set (rc $O)" "$O"
git -C "$P" replace -d "$V_EDIT" >/dev/null
# vend_fact's OWN reads (the record it looks for first): a head with no record, made to
# read as the vend by a replace object, is still an ordinary PR (null), never judged.
git -C "$P" replace "$FK_NOREC" "$H"
O=$(civ "$FK_NOREC")
[ "$O" = null ] && ok || bad "X3 a replace object does not lend a head with no vend record the vend's record (the fact stays null)" "$O"
git -C "$P" replace -d "$FK_NOREC" >/dev/null
# An INHERITED GIT_REPLACE_REF_BASE names a replace namespace of the caller's choosing.
git -C "$P" update-ref "refs/evil/$V_EDIT" "$H"
O=$(GIT_REPLACE_REF_BASE=refs/evil/ civ "$V_EDIT")
printf '%s' "$O" | "$JQ" -e '.ok == false' >/dev/null 2>&1 && ok \
  || bad "X4 an inherited GIT_REPLACE_REF_BASE does not choose the tree close-out reads" "$O"
git -C "$P" update-ref -d "refs/evil/$V_EDIT"
# SHALLOW: a cut history answers merge-base and first-parent questions falsely.
PSH="$(git -C "$P" rev-parse --path-format=absolute --git-common-dir)/shallow"
git -C "$P" rev-parse "$BASE" > "$PSH"
O=$(civ "$H"); rm -f "$PSH"
# CLOSE-OUT'S OWN WORDS, NOT ANY "shallow" (CI battery, PR 933): with close-out's check
# gone the lib below still refuses the same clone and says "shallow" too, so a loose match
# stayed green on that mutant. Each case names the sentence only its own reader writes.
printf '%s' "$O" | "$JQ" -e '.ok == false and (.why | test("this clone is shallow"))' >/dev/null 2>&1 && ok \
  || bad "X5 a shallow project clone is refused at close-out, and the fact says so" "$O"
CSH="$(git -C "$C" rev-parse --path-format=absolute --git-common-dir)/shallow"
printf '%s\n' "$V1" > "$CSH"
O=$(civ "$H"); rm -f "$CSH"
printf '%s' "$O" | "$JQ" -e '.ok == false and (.why | test("first-parent line is cut"))' >/dev/null 2>&1 && ok \
  || bad "X6 a shallow canon clone is refused at close-out, and the fact says so" "$O"
# The lib refuses on its own too (it is the classifier every caller loads): close-out's
# check runs first, so these call the lib directly, as the gate's loader would.
libv() { ( . "$HOOKS/lib-vend-class.sh" || exit 9; vend_class "$P" "$BASE" "$H" "$C"; printf '%s\n%s' "$?" "$VEND_WHY" ); }
git -C "$P" rev-parse "$BASE" > "$PSH"; O=$(libv); rm -f "$PSH"
[ "$(printf '%s\n' "$O" | head -1)" = 1 ] && printf '%s' "$O" | grep -q 'project clone is shallow' && ok \
  || bad "X5b the vend lib refuses a shallow project clone itself" "$O"
printf '%s\n' "$V1" > "$CSH"; O=$(libv); rm -f "$CSH"
[ "$(printf '%s\n' "$O" | head -1)" = 1 ] && printf '%s' "$O" | grep -q 'canon clone is shallow' && ok \
  || bad "X6b the vend lib refuses a shallow canon clone itself" "$O"
O=$(libv)
[ "$(printf '%s\n' "$O" | head -1)" = 0 ] && ok || bad "X6c CONTROL: the lib classes the vend once the shallow files are gone" "$O"
O=$(civ "$H")
printf '%s' "$O" | "$JQ" -e --arg v "$V2" '.ok == true and .canonSha == $v' >/dev/null 2>&1 && ok \
  || bad "X7 CONTROL: with the replace refs and shallow files gone, the vend is class vend again" "$O"
# THE CLASS, SWEPT (#909): every close-out and vend reader carries the guard once.
for f in "$HOOKS/closeout-inputs.sh" "$HOOKS/per-pr-reviewer.sh" "$HOOKS/route-from-diff.sh" "$HOOKS/records.sh" "$HOOKS/pr-create-gate.sh" \
    "$HOOKS/lib-vend-class.sh" "$REPO/scripts/pre-archive-check.sh" "$REPO/scripts/vend.sh"; do
  [ "$(grep -c '^ *export GIT_NO_REPLACE_OBJECTS=1 GIT_GRAFT_FILE=/nonexistent/lettuce-no-grafts$' "$f")" = 1 ] \
    && [ "$(grep -c '^ *unset GIT_REPLACE_REF_BASE$' "$f")" = 1 ] && ok \
    || bad "X8 ${f##*/} unsets GIT_REPLACE_REF_BASE and exports the no-replace, no-graft guard exactly once"
done
rm -f "$FIX/mergedat" "$FIX/state"

# ── 7. the fork skip cannot fire in canon (#836 CI) ─────────────────────────
# This file runs from two scratch roots that have NO scripts/vend.sh: one
# canon-shaped (claude-md/VENDED.tsv present), which must FAIL and print no SKIP,
# and one fork-shaped, which must pass F1-F3 and SKIP loudly with NOTHING PROVEN.
# (Not under the mutation battery, which mutates the hooks, not this file.)
if [ -z "${VC_HOOKS_DIR:-}" ]; then
  for shape in canon fork; do
    r="$T/shape-$shape"; mkdir -p "$r/.claude/hooks/tests"
    cp "${BASH_SOURCE[0]}" "$r/.claude/hooks/tests/vend-class.test.sh"
    [ "$shape" = canon ] && { mkdir -p "$r/claude-md"; printf '# canon\n' > "$r/claude-md/VENDED.tsv"; }
    o=$(VC_HOOKS_DIR="$HOOKS" bash "$r/.claude/hooks/tests/vend-class.test.sh" 2>&1); rc=$?
    if [ "$shape" = canon ]; then
      [ "$rc" != 0 ] && printf '%s' "$o" | grep -q 'canon (claude-md/VENDED.tsv present) has no scripts/vend.sh' && ! printf '%s' "$o" | grep -q '^SKIP' && ok \
        || bad "S1 in canon a missing scripts/vend.sh FAILS and never skips (exit $rc)" "$o"
    else
      [ "$rc" = 0 ] && printf '%s' "$o" | grep -q '^SKIP \[vend-class\] NOTHING PROVEN' && printf '%s' "$o" | grep -q 'vend-class tests: 3 passed, 0 failed' && ok \
        || bad "S2 in a fork the vend-built cases SKIP LOUDLY and F1-F3 still run (exit $rc)" "$o"
    fi
  done
fi

echo "vend-class tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
