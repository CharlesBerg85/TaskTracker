#!/usr/bin/env bash
# Regression suite for .claude/hooks/check-vend-freshness.sh (#391).
#
# THE CASE THAT MATTERS IS `BEHIND`, and it is the one the first cut got wrong.
# Every fixture here is built from a hash canon ACTUALLY PUBLISHED, read out of
# VENDED.tsv's own git history — never from a hash this suite invents. A fixture
# whose "stale" version never existed upstream would be indistinguishable from a
# fork edit, so it would pass against a checker that had no history at all. That
# is precisely the bug that shipped in the first cut: `git -C` under
# MSYS2_ARG_CONV_EXCL='*' failed, the history came back empty, and every stale
# artifact silently reported DIVERGED-UNDECLARED instead. It failed SAFE, so the
# only symptom was that BEHIND never fired — which looks exactly like a fork that
# is up to date.
#
# So this suite asserts the DISCRIMINATION, not just the exit code: a stale file
# and a locally-edited file must land in DIFFERENT buckets.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
CHECK="$ROOT/.claude/hooks/check-vend-freshness.sh"
# WHERE CANON IS (#806 point 5). The checker under test is this repo's copy; the
# canon it is compared against -- VENDED.tsv and its git history -- is this repo
# only when this repo IS canon. A fork has no claude-md/VENDED.tsv and reaches
# canon through CODEX_LOCAL_CLONE alone (canon-read-path Rule 2). Reading it from
# $ROOT unconditionally made all 8 fixture cases fail in every fork, on a missing
# file rather than on the checker.
if [ -f "$ROOT/claude-md/VENDED.tsv" ]; then
  CANON="$ROOT"
elif [ -n "${CODEX_LOCAL_CLONE:-}" ] && [ -f "$CODEX_LOCAL_CLONE/claude-md/VENDED.tsv" ]; then
  CANON="$(cd "$CODEX_LOCAL_CLONE" && pwd)"
else
  # NOT a silent pass: the suite announces that it compared nothing and why. A
  # fork that wants this suite to run sets CODEX_LOCAL_CLONE to a canon checkout.
  echo "SKIP [check-vend-freshness] every case: this repo is not canon and CODEX_LOCAL_CLONE ('${CODEX_LOCAL_CLONE:-unset}') holds no claude-md/VENDED.tsv, so there is no canon to compare against. NOTHING WAS TESTED. Set CODEX_LOCAL_CLONE to a lettuce-codex checkout to run it."
  echo "check-vend-freshness: SKIPPED (no canon reachable)"
  exit 0
fi
PASS=0; FAIL=0
# THE FIXTURE MUST HASH THE WAY PRODUCTION HASHES. The first cut hardcoded
# sha256sum while check-vend-freshness.sh falls back to shasum, and scripts/test.sh
# declares no prerequisite for this suite — so on a shasum-only host the headline
# BEHIND fixture could not be built, the case was silently skipped, and the suite
# still counted it PASS. A suite that cannot build its own fixture must SAY so.
if command -v sha256sum >/dev/null 2>&1; then _t_sha() { sha256sum | cut -c1-16; }
elif command -v shasum >/dev/null 2>&1; then _t_sha() { shasum -a 256 | cut -c1-16; }
else
  echo "FAIL [check-vend-freshness] no sha256sum or shasum — the fixtures cannot be built, so this suite proves NOTHING. Not skipping silently."
  exit 1
fi
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

ok()   { PASS=$((PASS+1)); }
bad()  { FAIL=$((FAIL+1)); echo "FAIL [check-vend-freshness] $1"; }
has()  { grep -q "$1" "$2" && ok || bad "$3 (expected /$1/ in output)"; }
hasnt(){ grep -q "$1" "$2" && bad "$3 (did NOT expect /$1/)" || ok; }

[ -x "$CHECK" ] || { echo "FAIL [check-vend-freshness] script missing or not executable: $CHECK"; exit 1; }

# ---- THE CANON CLONE IS A FIXTURE, AT ONE KNOWN COMMIT (#936) ----------------
# The checker reads canon from the clone's refs/remotes/origin/main, as git
# objects. This repo's own origin/main is wherever its last fetch left it, and its
# working tree may hold uncommitted work, so neither can be the reference a test
# asserts against. CL is a local clone of $CANON whose origin/main is set to
# $CANON's HEAD commit, with a fresh FETCH_HEAD, and the fork below is that same
# commit's files. An identical fork can then be held to exit 0, which the old
# suite (reading $CANON's working tree) could never assert.
CANON_HEAD=$(git -C "$CANON" rev-parse --verify -q 'HEAD^{commit}') || { echo "FAIL [check-vend-freshness] $CANON has no HEAD commit, so no fixture clone can be built"; exit 1; }
CL="$TMP/clone"
# No checkout until core.autocrlf is off IN THE CLONE: a machine whose own git
# config converts line endings would write CRLF files, turning the conversion off
# afterwards would make every file read as modified, and the clone could then
# never move to another commit (cases 8-10 move it).
git clone -q --no-checkout -c core.autocrlf=false "$CANON" "$CL" || { echo "FAIL [check-vend-freshness] could not clone $CANON for the fixture"; exit 1; }
git -C "$CL" config core.autocrlf false
git -C "$CL" checkout -q --detach "$CANON_HEAD" 2>/dev/null || { echo "FAIL [check-vend-freshness] the fixture clone cannot check out $CANON_HEAD"; exit 1; }
[ -z "$(git -C "$CL" status --porcelain 2>/dev/null)" ] || { echo "FAIL [check-vend-freshness] the fixture clone is not clean after its checkout, so it cannot be moved between commits"; exit 1; }
git -C "$CL" update-ref refs/remotes/origin/main "$CANON_HEAD"
: > "$CL/.git/FETCH_HEAD"

# ---- a fork that is byte-identical to canon at that commit -------------------
FORK="$TMP/fork"
while IFS= read -r line; do
  case "$line" in ''|'#'*) continue ;; esac
  p=$(printf '%s' "$line" | tr -d '\r' | cut -f1)
  [ -n "$p" ] || continue
  [ -f "$CL/$p" ] || continue
  mkdir -p "$FORK/$(dirname "$p")"
  cp "$CL/$p" "$FORK/$p"
done < "$CL/claude-md/VENDED.tsv"

run() { CODEX_LOCAL_CLONE="${3:-$CL}" bash "$CHECK" --root "$1" > "$2" 2>&1; echo $?; }

# (1) IDENTICAL FORK. Canon's own tree may legitimately carry uncommitted work,
# so this asserts the shape rather than a bare exit 0: nothing may be BEHIND and
# nothing may be MISSING when every file was copied from canon a moment ago.
O="$TMP/o1"; RC=$(run "$FORK" "$O")
hasnt "^  BEHIND" "$O" "an identical fork reports something BEHIND"
hasnt "^  MISSING" "$O" "an identical fork reports something MISSING"
hasnt "^  DIVERGED" "$O" "an identical fork reports something DIVERGED"
[ "$RC" = "0" ] && ok || { bad "an identical fork against a current clone exited $RC (want 0)"; sed 's/^/    /' "$O" | tail -15; }
has "canon manifest from clone:.*@${CANON_HEAD:0:12} (origin/main)" "$O" "the run does not name the commit it read canon from"

# (2) BEHIND — the headline case, built from a REAL published hash.
# Find a path + an older hash that canon actually published, then find the commit
# whose content hashes to it. If canon has no prior version of anything yet, the
# case is UNREACHABLE and says so rather than passing vacuously.
OLDP=""; OLDREV=""; OLDVER=""
CUR_T="$TMP/cur.tsv"
awk -F'\t' 'NF>=3 && $1 !~ /^#/ {print $1"\t"$2"\t"$3}' "$CL/claude-md/VENDED.tsv" | tr -d '\r' > "$CUR_T"
for rev in $(git -C "$CANON" log --format=%H "$CANON_HEAD" -- claude-md/VENDED.tsv 2>/dev/null); do
  while IFS=$(printf '\t') read -r p v h; do
    [ -n "${h:-}" ] || continue
    cur=$(awk -F'\t' -v p="$p" '$1==p {print $3; exit}' "$CUR_T")
    [ -n "$cur" ] && [ "$cur" != "$h" ] || continue
    for r2 in $(git -C "$CANON" log --format=%H "$CANON_HEAD" -- "$p" 2>/dev/null); do
      a=$( ( cd "$CANON" && MSYS2_ARG_CONV_EXCL='*' git show "$r2:$p" 2>/dev/null ) | tr -d '\r' | _t_sha )
      if [ "$a" = "$h" ]; then OLDP="$p"; OLDREV="$r2"; OLDVER="$v"; break; fi
    done
    [ -n "$OLDP" ] && break
  done < <( ( cd "$CANON" && MSYS2_ARG_CONV_EXCL='*' git show "$rev:claude-md/VENDED.tsv" 2>/dev/null ) | tr -d '\r' | awk -F'\t' 'NF>=3 && $1 !~ /^#/ {print $1"\t"$2"\t"$3}' )
  [ -n "$OLDP" ] && break
done

if [ -n "$OLDP" ]; then
  B="$TMP/behind"; cp -r "$FORK" "$B"
  ( cd "$CANON" && MSYS2_ARG_CONV_EXCL='*' git show "$OLDREV:$OLDP" 2>/dev/null ) > "$B/$OLDP"
  O="$TMP/o2"; RC=$(run "$B" "$O")
  has "^  BEHIND  *$OLDP" "$O" "a genuinely stale $OLDP is not reported BEHIND"
  # DISCRIMINATION: stale must NOT be reported as a fork edit. This is the
  # assertion an empty history silently breaks.
  grep -E "^  DIVERGED-UNDECLARED  *$OLDP" "$O" >/dev/null \
    && bad "stale $OLDP reported as DIVERGED-UNDECLARED — history lookup is dead, so stale reads as hardened" || ok
  has "provably stale" "$O" "BEHIND does not name the direction"
  [ "$RC" = "1" ] || [ "$RC" = "2" ] || bad "a fork with a stale artifact exited $RC (want 1, or 2 if something also diverged)"
  [ "$RC" = "1" ] || [ "$RC" = "2" ] && ok
else
  echo "note: canon has published no superseded hash yet — the BEHIND case is unreachable here (counted, precondition asserted)"
  PASS=$((PASS+1))
fi

# (3) DIVERGED-UNDECLARED — a local edit matches no hash canon ever published.
D="$TMP/div"; cp -r "$FORK" "$D"
TARGET=".claude/hooks/launch-state.sh"
printf '\n# fork-local edit that canon has never seen\n' >> "$D/$TARGET"
O="$TMP/o3"; RC=$(run "$D" "$O")
has "^  DIVERGED-UNDECLARED  *$TARGET" "$O" "a fork-local edit is not reported DIVERGED-UNDECLARED"
hasnt "^  BEHIND  *$TARGET" "$O" "a fork-local edit was reported BEHIND — direction is inverted"
[ "$RC" = "2" ] && ok || bad "an undeclared divergence exited $RC (want 2)"

# (4) DIVERGED-DECLARED — the #353 shape stops it reading as staleness, so a
# fork carrying hardening is never listed for a blind pull (#192's disaster).
C="$TMP/dec"; cp -r "$C" "$C" 2>/dev/null || cp -r "$D" "$C"
mkdir -p "$C/.claude"
printf '%s\t%s\t%s\t%s\n' "$TARGET" "#192" "hardening canon lacks" "2026-09-17" > "$C/.claude/vend-deviations.tsv"
O="$TMP/o4"; run "$C" "$O" >/dev/null
has "^  DIVERGED-DECLARED  *$TARGET" "$O" "a declared deviation is not reported as declared"
hasnt "^  DIVERGED-UNDECLARED  *$TARGET" "$O" "a declared deviation still reads as undeclared"

# (5) MISSING — an artifact the fork does not have at all.
M="$TMP/miss"; cp -r "$FORK" "$M"; rm -f "$M/$TARGET"
O="$TMP/o5"; run "$M" "$O" >/dev/null
has "^  MISSING  *$TARGET" "$O" "an absent artifact is not reported MISSING"

# (6) CANON UNREACHABLE must never read as green. Absence of evidence is not
# evidence of green (OBS-128) — the failure mode this whole checker exists for.
O="$TMP/o6"
# PATH=/usr/bin:/bin DID NOT HIDE gh — it is commonly installed there, so this
# case could reach the real API and pass or fail depending on the machine. A test
# for "canon is unreachable" that can silently reach canon proves nothing.
#
# Narrowing PATH to a hand-listed set of binaries was the first attempt and it
# exited 127: the script needs more than the list, and enumerating them is the
# blind-enumeration trap. So keep a NORMAL PATH and shadow gh with a stub that
# fails — bash resolves an extensionless stub, unlike execFileSync (#119).
NOGH="$TMP/nogh"; mkdir -p "$NOGH"
printf '#!/bin/bash
exit 1
' > "$NOGH/gh"; chmod +x "$NOGH/gh"
# CONTROL: the stub must actually be what runs, or this case proves nothing.
PATH="$NOGH:$PATH" gh --version >/dev/null 2>&1 && bad "the gh stub did not shadow the real gh — the unreachable-canon case is not testing what it claims" || ok
env -u CODEX_LOCAL_CLONE PATH="$NOGH:$PATH" bash "$CHECK" --root "$FORK" > "$O" 2>&1; RC=$?
[ "$RC" = "3" ] && ok || bad "unreachable canon exited $RC (want 3)"
has "NOTHING WAS COMPARED" "$O" "unreachable canon does not say that nothing was compared"
hasnt "current=" "$O" "unreachable canon still printed a current= tally, which reads as a result"

# (7) NO HISTORY: direction must be declared UNKNOWN, never guessed.
O="$TMP/o7"
CODEX_LOCAL_CLONE="$TMP/does-not-exist" bash "$CHECK" --root "$D" --manifest "$CL/claude-md/VENDED.tsv" > "$O" 2>&1; RC=$?
has "DIFFERS-UNKNOWN-DIRECTION" "$O" "without history the checker still claimed a direction"
hasnt "^  BEHIND" "$O" "without history the checker claimed BEHIND, which it cannot know"
[ "$RC" = "1" ] && ok || bad "undetermined direction exited $RC (want 1 — not 0, which would read as clean)"

# ---- (8)-(13) CANON IS A COMMIT, NEVER A CHECKOUT (#936) ----------------------
# The field failure, 2026-12-22: a project vended canon's current main through a
# clone whose HEAD sat 29 commits back. The check read the manifest from that
# working tree and the history from that HEAD, and printed 23 false
# DIVERGED-UNDECLARED rows: the fork was ahead of the checker's own reference.
# OLDC is an older canon commit whose manifest differs from the current one.
OLDC=""
for rev in $(git -C "$CL" rev-list --full-history "$CANON_HEAD" -- claude-md/VENDED.tsv 2>/dev/null | sed -n '2,40p'); do
  oid=$(git -C "$CL" ls-tree "$rev" -- claude-md/VENDED.tsv | awk '{ print $3 }')
  [ -n "$oid" ] || continue
  # a revision that names, for some path the current manifest still lists, another hash
  if git -C "$CL" cat-file blob "$oid" | tr -d '\r' | awk -F'\t' 'NR == FNR { if (NF >= 3 && $1 !~ /^#/) cur[$1] = $3; next } NF >= 3 && $1 !~ /^#/ && ($1 in cur) && cur[$1] != $3 { f = 1 } END { exit !f }' "$CUR_T" -; then
    OLDC="$rev"; break
  fi
done
if [ -n "$OLDC" ]; then
  # ONE clone, moved between cases and put back each time (a copy per case would
  # copy canon's whole history five times).
  # (8) THE FIELD CASE. The clone's CHECKOUT is old; its origin/main is current.
  git -C "$CL" checkout -q --detach "$OLDC" 2>/dev/null || bad "fixture: the clone cannot check out $OLDC"
  [ "$(git -C "$CL" rev-parse HEAD)" = "$OLDC" ] && [ "$(git -C "$CL" rev-parse refs/remotes/origin/main)" = "$CANON_HEAD" ] && ok \
    || bad "fixture: the clone is not HEAD=old, origin/main=current, so case (8) tests nothing"
  git -C "$CL" diff --quiet "$OLDC" "$CANON_HEAD" -- claude-md/VENDED.tsv && bad "fixture: the old checkout's manifest equals the current one, so case (8) tests nothing" || ok
  O="$TMP/o8"; RC=$(run "$FORK" "$O")
  hasnt "^  DIVERGED-UNDECLARED" "$O" "a clone whose CHECKOUT is behind made a current fork read DIVERGED-UNDECLARED (#936)"
  hasnt "^  BEHIND\|^  MISSING" "$O" "a clone whose checkout is behind made a current fork read BEHIND or MISSING"
  [ "$RC" = "0" ] && ok || { bad "a current fork against a clone whose checkout is behind exited $RC (want 0: its origin/main is current)"; sed 's/^/    /' "$O" | tail -12; }
  has "checkout (HEAD ${OLDC:0:12}) is not what is compared" "$O" "the run does not say the checkout is not what it read"
  git -C "$CL" checkout -q --detach "$CANON_HEAD"
  # (9) An UNCOMMITTED edit to the clone's manifest changes nothing: it is not canon.
  printf 'no/such/file.sh\t9.9\t0123456789abcdef\njunk with no tab\n' >> "$CL/claude-md/VENDED.tsv"
  O="$TMP/o9"; RC=$(run "$FORK" "$O")
  hasnt "no/such/file.sh\|MALFORMED" "$O" "an uncommitted edit to the clone's manifest was read as canon"
  [ "$RC" = "0" ] && ok || bad "an uncommitted manifest edit in the clone changed the result (exit $RC, want 0)"
  git -C "$CL" checkout -q -- claude-md/VENDED.tsv
  # (10) The clone's origin/main REF is stale, but it holds the commit this project
  # records as vended: that commit is the reference, and the run still does not
  # exit 0 (the clone cannot show anything newer).
  git -C "$CL" update-ref refs/remotes/origin/main "$OLDC"
  FV="$TMP/fork-vended"; cp -r "$FORK" "$FV"; mkdir -p "$FV/.claude"
  printf '# canon-sha: %s\n' "$CANON_HEAD" > "$FV/.claude/vend-record.tsv"
  O="$TMP/o10"; RC=$(run "$FV" "$O")
  hasnt "^  DIVERGED-UNDECLARED\|^  DIFFERS" "$O" "a fork at the commit it records was reported as differing when the clone HOLDS that commit"
  has "is BEHIND canon ${CANON_HEAD:0:12}, which this project was last vended from" "$O" "a stale origin/main behind the vended commit is not said"
  [ "$RC" = "1" ] && ok || bad "a clone whose origin/main is behind the vend exited $RC (want 1: not clean, and not a divergence)"
  # CONTROL for (10): the same stale clone with NO vend record measures against the
  # old manifest, as it must, and the newer files do not match it.
  O="$TMP/o10c"; RC=$(run "$FORK" "$O")
  grep -q "^  DIVERGED-UNDECLARED\|^  BEHIND\|^  MISSING" "$O" && ok || bad "CONTROL: a stale clone with no vend record reported a current fork as clean, so (10) proves nothing"
  git -C "$CL" update-ref refs/remotes/origin/main "$CANON_HEAD"
else
  echo "note: canon's history holds no earlier manifest that differs for a current path, so cases (8)-(10) are unreachable here (counted, precondition asserted)"
  PASS=$((PASS+1))
fi
# (11) THE CLONE IS BEHIND THE VEND: the project records a canon commit the clone
# does not hold. A file that matches nothing the clone knows is then "direction
# not determined", never a fork edit, and the run exits 1, not the STOP exit 2.
FA="$TMP/fork-ahead"; cp -r "$D" "$FA"; mkdir -p "$FA/.claude"
printf '# canon-sha: %s\n' "1234567890abcdef1234567890abcdef12345678" > "$FA/.claude/vend-record.tsv"
O="$TMP/o11"; RC=$(run "$FA" "$O")
has "^  DIFFERS-CLONE-BEHIND-VEND  *$TARGET" "$O" "a row the clone cannot judge (it is behind the vend) is not reported as undetermined"
hasnt "^  DIVERGED-UNDECLARED" "$O" "a clone behind the vend still called a row a fork edit (#936)"
has "does not hold that commit" "$O" "the run does not say the clone lacks the vended commit"
has "Fetch the clone" "$O" "the run does not say to fetch the clone"
[ "$RC" = "1" ] && ok || bad "a clone behind the vend exited $RC (want 1, never the STOP exit 2)"
# CONTROL for (11): the same fork edit with a record the clone CAN place is still
# a divergence. The new bucket must not swallow real fork edits.
FB="$TMP/fork-placed"; cp -r "$D" "$FB"; mkdir -p "$FB/.claude"
printf '# canon-sha: %s\n' "$CANON_HEAD" > "$FB/.claude/vend-record.tsv"
O="$TMP/o11c"; RC=$(run "$FB" "$O")
has "^  DIVERGED-UNDECLARED  *$TARGET" "$O" "CONTROL: a fork edit with a placeable vend record is no longer DIVERGED-UNDECLARED"
[ "$RC" = "2" ] && ok || bad "CONTROL: a fork edit with a placeable vend record exited $RC (want 2)"
# (12) origin/main does not resolve: HEAD is read, said so, and never exit 0.
git -C "$CL" update-ref -d refs/remotes/origin/main
O="$TMP/o12"; RC=$(run "$FORK" "$O")
has "origin/main does not resolve" "$O" "an unresolvable origin/main is not reported"
[ "$RC" = "1" ] && ok || bad "a clone with no origin/main exited $RC (want 1: nothing is known to be current)"
git -C "$CL" update-ref refs/remotes/origin/main "$CANON_HEAD"
# (13) no FETCH_HEAD: the clone cannot prove when it last saw canon.
rm -f "$CL/.git/FETCH_HEAD"
O="$TMP/o13"; RC=$(run "$FORK" "$O")
has "no FETCH_HEAD" "$O" "a clone with no FETCH_HEAD is not reported"
[ "$RC" = "1" ] && ok || bad "a clone with no FETCH_HEAD exited $RC (want 1)"
: > "$CL/.git/FETCH_HEAD"

echo "check-vend-freshness: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
