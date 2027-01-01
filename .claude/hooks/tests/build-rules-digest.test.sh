#!/usr/bin/env bash
# Regression suite for .claude/hooks/build-rules-digest.sh (RA-02, issue #100).
# Offline + deterministic: drives the generator via --stdout and env-var source
# overrides, and NEVER writes the committed RULES.digest.md. Every case maps to
# an issue #100 acceptance criterion.
#
# Usage: bash build-rules-digest.test.sh   (exit 0 = all pass)
set -u
HOOKS="$(cd "$(dirname "$0")/.." && pwd)"
GEN="$HOOKS/build-rules-digest.sh"
pass=0; fail=0
ok()  { pass=$((pass+1)); }
no()  { fail=$((fail+1)); echo "FAIL: $1"; }

# Real sources (route table + DOCTRINE + observation log) via the canonical paths.
# UPSTREAMED from liquid-referrals PR 120 (LiquidTeams/liquid-referrals#120,
# 5882e7df), verbatim, by #806 point 5: canon's sample-fork CI job runs this suite
# in a fork-shaped project, which has no DOCTRINE.md (no real fork does), and hit
# the same ~37 failures referrals did. The guard's three arms are pinned from
# outside by run.sh's stub-generator cases (a non-DOCTRINE exit 2 must FAIL), and
# run.sh FAILS a skip in canon, where DOCTRINE.md is at the root and must resolve.
# LIMITATION: in a fork the digest cases are SKIPPED, not proven.
# THIS SUITE NEEDS A READABLE DOCTRINE.md, AND A FORK IN CI HAS NONE.
# Every case below is derived from the real digest, so when DOCTRINE.md cannot
# be resolved the generator exits 2, $DIGEST is empty and ~25 assertions fail
# for a reason that has nothing to do with what they test. Canon always resolves
# (it holds the file); a developer machine resolves via $CODEX_LOCAL_CLONE; a
# GitHub runner has neither, and no amount of fixing the generator changes that
# -- the canon repo is private and is not checked out there.
# So SKIP, and say what was lost. A skip that does not announce itself is
# indistinguishable from a pass, which is the failure mode this file is full of
# warnings about.
# NARROWED (round-4 review, confirmed HIGH). This guard used to be
# `if ! bash "$GEN" --stdout`, which fired on ANY nonzero exit and then
# announced "DOCTRINE.md did not resolve" and exited 0. So a syntax error, a
# missing route-table.tsv, or any future generator regression would report as a
# clean declared skip and CI would go GREEN with this entire suite silently
# gone -- a skip indistinguishable from a pass, which is the exact failure mode
# the comment above warns about. Exit 2 is the generator's "a source is
# missing" code; anything else is a real fault and must FAIL LOUD. And even a 2
# has to be ABOUT the doctrine, or it is some other missing source wearing this
# skip's clothes.
_brd_err=$(bash "$GEN" --stdout 2>&1 >/dev/null); _brd_rc=$?
if [ "$_brd_rc" -ne 0 ] && [ "$_brd_rc" -ne 2 ]; then
  echo "FAIL [build-rules-digest] the generator exited $_brd_rc, which is NOT the exit 2 that means a source is missing. That is a generator fault, not a resolvable-doctrine skip, so this suite fails rather than reporting a skip: $_brd_err"
  echo "build-rules-digest: 0 passed, 1 failed"
  exit 1
fi
if [ "$_brd_rc" -eq 2 ]; then
  # ROUND-5: matched on the generator's UNIQUE missing-doctrine message, not on a
  # loose substring. `*DOCTRINE*` was sloppy in a way that mattered: the
  # generator's OTHER doctrine-mentioning die is "STALE rule-content -- ... or
  # DOCTRINE section 6 changed ...", which would have matched the loose pattern.
  # It exits 3 so the exit-2 gate above already excluded it, but the guard was
  # one refactor away from skipping on a staleness message. The readable-table
  # guard added in round 4 also exits 2 and does NOT name the doctrine, so it
  # correctly fails here rather than wearing this skip's clothes.
  case "$_brd_err" in
    *"DOCTRINE.md not found at"*) ;;
    *) echo "FAIL [build-rules-digest] the generator exited 2 (a source is missing) but said nothing about DOCTRINE.md, so the declared skip below would be claiming the wrong cause: $_brd_err"
       echo "build-rules-digest: 0 passed, 1 failed"
       exit 1 ;;
  esac
fi
if [ "$_brd_rc" -ne 0 ]; then
  echo "SKIP [build-rules-digest] the whole suite is skipped: DOCTRINE.md did not resolve, so there is no digest to assert against."
  echo "SKIP [build-rules-digest]   canon holds DOCTRINE.md at its root; this is a fork, which reads the canon clone's."
  echo "SKIP [build-rules-digest]   set CODEX_LOCAL_CLONE (or DOCTRINE_FILE) to a canon clone to run this suite."
  echo "SKIP [build-rules-digest]   LOST COVERAGE: digest sections, route rendering, CRLF handling, observation folding, and the fork-regeneration case (#142)."
  # run.sh scrapes this summary and treats its ABSENCE as one failure
  # (`${BRD_F:-1}`), so a silent exit 0 here would turn a declared skip
  # into a permanent phantom failure in the parent tally. Say 0 and 0.
  echo "build-rules-digest: 0 passed, 0 failed"
  exit 0
fi
DIGEST="$(bash "$GEN" --stdout 2>/dev/null)"; gen_exit=$?

# 1 — generates without error
[ "$gen_exit" -eq 0 ] || no "generator should exit 0 on valid sources (got $gen_exit)"
[ "$gen_exit" -eq 0 ] && ok

# 2 — ≤ 80 lines
LINES=$(printf '%s\n' "$DIGEST" | wc -l | tr -d ' ')
if [ "$LINES" -le 80 ] && [ "$LINES" -gt 0 ]; then ok; else no "digest must be 1..80 lines (got $LINES)"; fi

# 3 — every required section header present
for sec in \
  "## route-table" "## stop-and-ask" "## review-budget" \
  "## hard-invariants" "## unresolved-observations"; do
  if printf '%s\n' "$DIGEST" | grep -qF "$sec"; then ok; else no "missing required section: $sec"; fi
done

# 4 — route section reflects route-table.tsv: an AUTH pattern + its route appear
if printf '%s\n' "$DIGEST" | grep -q 'ROUTE=AUTH/SECURITY'; then ok; else no "route section missing AUTH/SECURITY route"; fi
if printf '%s\n' "$DIGEST" | grep -qE 'AUTH/SECURITY.*api'; then ok; else no "AUTH route line should carry the api/ pattern from route-table.tsv"; fi
if printf '%s\n' "$DIGEST" | grep -qE 'ROUTE=SCHEMA/MIGRATION.*rigor=full'; then ok; else no "SCHEMA route should be rigor=full"; fi
# codex flag is rendered from the tsv's true/false column
if printf '%s\n' "$DIGEST" | grep -qE 'ROUTE=AUTH/SECURITY.*codex=yes'; then ok; else no "AUTH route should be codex=yes"; fi
if printf '%s\n' "$DIGEST" | grep -qE 'ROUTE=UI FEATURE.*codex=no'; then ok; else no "UI route should be codex=no"; fi
# #131 — a CRLF checkout of the route table must STILL render codex=yes. The digest
# embeds the table; on CRLF the trailing boolean is "true\r" and rendered codex=no,
# shipping a disarmed AUTH/SECURITY gate into every re-absorbed agent. The generator
# strips CR at build time (build_routes awk + the source hash).
if command -v mktemp >/dev/null 2>&1; then
  CRLF_RT=$(mktemp); awk '{ printf "%s\r\n", $0 }' "$HOOKS/route-table.tsv" > "$CRLF_RT"
  CRLF_DIGEST=$(ROUTE_TABLE="$CRLF_RT" bash "$GEN" --stdout 2>/dev/null)
  if printf '%s\n' "$CRLF_DIGEST" | grep -qE 'ROUTE=AUTH/SECURITY.*codex=yes'; then ok; else no "#131 CRLF table must still render AUTH codex=yes in the digest"; fi
  rm -f "$CRLF_RT"
  # a corrupted gate field must FAIL LOUD (exit 2), never silently render codex=no
  # into the embedded digest (symmetric with route-from-diff.sh's fail-loud).
  BAD_RT=$(mktemp); printf '(^|/)api/\tAUTH/SECURITY\tfull\tyes\n' > "$BAD_RT"
  ( ROUTE_TABLE="$BAD_RT" bash "$GEN" --stdout >/dev/null 2>&1 ); got=$?
  if [ "$got" -eq 2 ]; then ok; else no "#131 malformed codex flag should exit 2 loud in the digest generator (got $got)"; fi
  rm -f "$BAD_RT"
  # symmetric with route-from-diff.test.sh: a malformed RIGOR token also fails loud
  BAD_RG=$(mktemp); printf '(^|/)api/\tAUTH/SECURITY\thard\ttrue\n' > "$BAD_RG"
  ( ROUTE_TABLE="$BAD_RG" bash "$GEN" --stdout >/dev/null 2>&1 ); got=$?
  if [ "$got" -eq 2 ]; then ok; else no "#131 malformed rigor should exit 2 loud in the digest generator (got $got)"; fi
  rm -f "$BAD_RG"
fi

# 4b — review-budget: default_rigor is now DERIVED from the diff (#119), never a
# blanket 'full'. The digest is what agents re-absorb, so it must not advertise
# the retired full-everywhere default that review-adversarial.js no longer applies.
if printf '%s\n' "$DIGEST" | grep -qE '^default_rigor=derived-from-diff'; then ok; else no "review-budget default_rigor must be the derived model (#119)"; fi
if printf '%s\n' "$DIGEST" | grep -qx 'default_rigor=full'; then no "review-budget still emits the retired default_rigor=full (#119)"; else ok; fi

# 4c — no bare concurrency cap. `max_parallel_lanes=3` was never enforced and #119
# cut the ceiling, yet the key survived and an HQ session read it as a cap on
# concurrent child sessions (2026-09-26). Any *_lanes= / max_parallel key is back.
# Scoped to the review-budget block: an observation title elsewhere in the digest
# may legitimately say "lanes", and must not red this.
BUDGET=$(printf '%s\n' "$DIGEST" | awk '/^## review-budget/{f=1;next} /^## /{f=0} f')
if [ -z "$BUDGET" ]; then no "review-budget block not found (4c scoped extraction)"; else ok; fi
if printf '%s\n' "$BUDGET" | grep -qiE 'max_parallel|_lanes[[:space:]]*[=:]'; then no "review-budget emits a bare lane/parallel cap again (reads as a session-concurrency limit)"; else ok; fi
if printf '%s\n' "$BUDGET" | grep -qE '^concurrent_reviews=uncapped by design'; then ok; else no "review-budget must state concurrent reviews are uncapped by design (#119)"; fi

# 5 — marked GENERATED + names its sources + carries a content hash
if printf '%s\n' "$DIGEST" | grep -qF "GENERATED"; then ok; else no "header must mark the file GENERATED"; fi
if printf '%s\n' "$DIGEST" | grep -qF "source-hash:"; then ok; else no "header must carry a source-hash"; fi
if printf '%s\n' "$DIGEST" | grep -qF "route-table.tsv"; then ok; else no "header must name route-table.tsv as a source"; fi

# 6 — a trip-wire flat-list entry appears (derived from DOCTRINE §6)
if printf '%s\n' "$DIGEST" | grep -qF "Migrations that are not reversible"; then ok; else no "stop-and-ask list missing a known trip-wire"; fi

# 7 — a hard invariant appears
if printf '%s\n' "$DIGEST" | grep -qi "never force-push"; then ok; else no "hard-invariants missing never-force-push"; fi
# 7b — the #137 correction is IN the injected text, and is not merely absent-of-wrong.
# This block is hardcoded in the generator and deliberately excluded from the CI
# freshness hash, so nothing else in the suite can tell if it is reverted — the
# line that reaches every spawned sub-agent could go back to "without out-of-band
# approval" (which reads as a condition the AGENT can satisfy) with the whole
# suite green. Round-2 review finding.
if printf '%s\n' "$DIGEST" | grep -q "the AGENT never runs it, under any approval"; then ok; else
  no "hard-invariants: the #137 correction is missing — force-push must be stated as agent-never, not approvable"; fi
# ...and the drifted phrasing must not come back alongside it.
if printf '%s\n' "$DIGEST" | grep -q "force-with-lease without out-of-band approval"; then
  no "hard-invariants: the pre-#137 'without out-of-band approval' phrasing is back"; else ok; fi

# 8 — byte-identical across two runs with unchanged sources
A=$(bash "$GEN" --stdout 2>/dev/null); B=$(bash "$GEN" --stdout 2>/dev/null)
if [ "$A" = "$B" ]; then ok; else no "two --stdout runs must be byte-identical (cache stability)"; fi

# 9 — line-count guard: fails LOUDLY (exit 4), never truncates
( MAX_LINES=5 bash "$GEN" --stdout >/dev/null 2>&1 ); got=$?
if [ "$got" -eq 4 ]; then ok; else no "over-ceiling generation must exit 4 (got $got)"; fi

# 10 — --check on a stale/missing output exits 3
TMP_OUT=$(mktemp)
( DIGEST_OUT="$TMP_OUT" bash "$GEN" --check >/dev/null 2>&1 ); got=$?
rm -f "$TMP_OUT"
if [ "$got" -eq 3 ]; then ok; else no "--check on a stale digest must exit 3 (got $got)"; fi

# 10b — --check on a FRESH output exits 0 (positive path of the freshness guard;
# round-1 SHOULD_FIX: only the stale exit-3 path was covered). Generate against a
# temp output with the real sources, then --check the same output: same source
# hash → fresh → exit 0.
TMP_FRESH=$(mktemp)
DIGEST_OUT="$TMP_FRESH" bash "$GEN" --force >/dev/null 2>&1
( DIGEST_OUT="$TMP_FRESH" bash "$GEN" --check >/dev/null 2>&1 ); got=$?
rm -f "$TMP_FRESH"
if [ "$got" -eq 0 ]; then ok; else no "--check on a fresh digest must exit 0 (got $got)"; fi

# 10c — --check-rules (OBS-118): the CI gate is scoped to RULE CONTENT (routes +
# §6 trip-wires) and EXCLUDES the volatile observations section. So a close-out's
# obs-log append leaves --check STALE but --check-rules FRESH — the property that
# keeps the gate from red-failing every fan-out lane spawned after a close-out.
REPO_REAL="$(cd "$HOOKS/../.." && pwd)"
ROUTE_TABLE_REAL="$HOOKS/route-table.tsv"
OBS_LOG_REAL="$REPO_REAL/docs/orchestration/_observations-log.md"
TMP_RF=$(mktemp)
DIGEST_OUT="$TMP_RF" bash "$GEN" --force >/dev/null 2>&1
# fresh both ways right after generation
( DIGEST_OUT="$TMP_RF" bash "$GEN" --check-rules >/dev/null 2>&1 ); got=$?
if [ "$got" -eq 0 ]; then ok; else no "--check-rules on a fresh digest must exit 0 (got $got)"; fi
# obs-log changed ONLY → --check STALE(3) but --check-rules FRESH(0) (the exclusion)
OBS_MOD=$(mktemp); cat "$OBS_LOG_REAL" > "$OBS_MOD"; printf '\n## 2099-01-01 — probe — x\n**ID:** OBS-9999\n' >> "$OBS_MOD"
( DIGEST_OUT="$TMP_RF" OBS_LOG="$OBS_MOD" bash "$GEN" --check >/dev/null 2>&1 ); got=$?
if [ "$got" -eq 3 ]; then ok; else no "--check must go STALE when obs-log changed (got $got)"; fi
( DIGEST_OUT="$TMP_RF" OBS_LOG="$OBS_MOD" bash "$GEN" --check-rules >/dev/null 2>&1 ); got=$?
if [ "$got" -eq 0 ]; then ok; else no "--check-rules must stay FRESH when only obs-log changed — the OBS-118 exclusion (got $got)"; fi
rm -f "$OBS_MOD"
# a real route-table row → --check-rules STALE(3) (rule content genuinely drifted)
RT_MOD=$(mktemp); cat "$ROUTE_TABLE_REAL" > "$RT_MOD"; printf 'probe/\tSTANDARD FEATURE\tstandard\tfalse\n' >> "$RT_MOD"
( DIGEST_OUT="$TMP_RF" ROUTE_TABLE="$RT_MOD" bash "$GEN" --check-rules >/dev/null 2>&1 ); got=$?
if [ "$got" -eq 3 ]; then ok; else no "--check-rules must go STALE when a route-table row changed (got $got)"; fi
rm -f "$RT_MOD"
# 10d — THE BODY, NOT ONLY THE HASH LINE (#907). A digest whose rules sections were
# edited by hand, with the rules-hash line left intact, used to read as fresh: the
# check looked for the hash line and nothing else. Each edit below keeps that line.
# The guard below asks whether an edit left the rules-hash line alone. A CR at the end
# of that line is a line ending, not an edit, so it is dropped before comparing. Linux
# keeps it and Windows does not (grep and $(...) both drop it there), so without this
# the CRLF case ran on Windows and was refused as a bad fixture on Linux CI (PR 974).
hash_line() { grep 'rules-hash: ' "$1" | sed 's/\r$//'; }
HL=$(mktemp)
sed 's/$/\r/' "$TMP_RF" > "$HL"
if [ -n "$(hash_line "$TMP_RF")" ] && [ "$(hash_line "$HL")" = "$(hash_line "$TMP_RF")" ]; then ok; else no "the fixture guard must read a CRLF copy's rules-hash line as unedited"; fi
sed 's/rules-hash: [0-9a-f]/rules-hash: z/' "$TMP_RF" > "$HL"
if [ "$(hash_line "$HL")" != "$(hash_line "$TMP_RF")" ]; then ok; else no "the fixture guard must still see a real edit to the rules-hash line"; fi
rm -f "$HL"
cr_case() {   # cr_case <label> <want exit> <sed program applied to a copy of the fresh digest> [<needle>]
  local f out g; f=$(mktemp)
  sed "$3" "$TMP_RF" > "$f"
  cmp -s "$f" "$TMP_RF" && { no "fixture ($1): the edit changed nothing, so the case tests nothing"; rm -f "$f"; return; }
  grep -q 'rules-hash: ' "$f" && [ "$(hash_line "$f")" = "$(hash_line "$TMP_RF")" ] \
    || { no "fixture ($1): the edit touched the rules-hash line, so the case tests nothing"; rm -f "$f"; return; }
  out=$( DIGEST_OUT="$f" bash "$GEN" --check-rules 2>&1 ); g=$?
  if [ "$g" -eq "$2" ]; then ok; else no "$1 (want exit $2, got $g): $out"; fi
  if [ -n "${4:-}" ]; then case "$out" in *"$4"*) ok ;; *) no "$1 (output lacks: $4): $out" ;; esac; fi
  rm -f "$f"
}
TW_LINE=$(awk '/^## stop-and-ask/ { p = 1; next } /^## / { p = 0 } p && /^- / { print; exit }' "$TMP_RF")
RT_LINE=$(awk '/^## route-table/ { p = 1; next } /^## / { p = 0 } p && NF { print; exit }' "$TMP_RF")
if [ -n "$TW_LINE" ] && [ -n "$RT_LINE" ]; then ok; else no "fixture: the fresh digest has no trip-wire row or no route row to edit"; fi
cr_case "an edited trip-wire row with the hash line intact must FAIL" 3 '/^## stop-and-ask/,/^## review-budget/ s/^- Migrations that are not reversible.*/- Migrations are fine, go ahead/' 'EDITED rule-content'
cr_case "a DELETED trip-wire row with the hash line intact must FAIL" 3 '/^## stop-and-ask/,/^## review-budget/ { /^- Migrations that are not reversible/d; }' 'EDITED rule-content'
cr_case "an ADDED trip-wire row with the hash line intact must FAIL" 3 '/^## review-budget/ i\
- An invented trip-wire nobody wrote
' 'EDITED rule-content'
cr_case "an edited route row with the hash line intact must FAIL" 3 '/^## route-table/,/^## stop-and-ask/ s/rigor=full/rigor=none/' 'EDITED rule-content'
# What must NOT trip it (OBS-118): the observations section, the header, the hardcoded blocks, CRLF.
cr_case "an edited observations section stays FRESH (the OBS-118 exclusion)" 0 '/^## unresolved-observations/ a\
- OBS-9998 — an appended observation
'
cr_case "an edited source-hash header line stays FRESH (only the rules sections are compared)" 0 's/^<!-- source-hash: [0-9a-f]*/<!-- source-hash: 0000/'
cr_case "a CRLF copy of the digest stays FRESH" 0 's/$/\r/'
rm -f "$TMP_RF"
# usage: --check-rules is an accepted mode (not a usage error / exit 2)
( bash "$GEN" --check-rules >/dev/null 2>&1 ); got=$?
if [ "$got" -ne 2 ]; then ok; else no "--check-rules must be an accepted mode, not a usage error (got $got)"; fi

# 11 — unresolved-observation walk (RA-08 OBS-N convention): newest-first, a
# RESOLVED: OBS-N entry is skipped, a legacy no-ID entry is grandfathered out.
FIX=$(mktemp)
printf '# fixture\n## 2026-01-01 — alpha — gap one\n**ID:** OBS-1\n## 2026-01-02 — beta — gap two\n**ID:** OBS-2\n## 2026-01-03 — gamma — gap three\n**ID:** OBS-3\n\nRESOLVED: OBS-2 — superseded by gamma\n## 2026-01-04 — delta — gap four\n**ID:** OBS-4\n## 2026-01-05 — legacy no-id\nno ID line here\n' > "$FIX"
OBS=$(OBS_LOG="$FIX" bash "$GEN" --stdout 2>/dev/null | awk '/## unresolved-observations/{p=1;next} p')
rm -f "$FIX"
if printf '%s\n' "$OBS" | grep -qF "delta"; then ok; else no "newest OBS-N observation (delta) should be listed"; fi
if printf '%s\n' "$OBS" | grep -qF "beta"; then no "RESOLVED OBS-2 (beta) must be skipped"; else ok; fi
if printf '%s\n' "$OBS" | grep -qF "alpha"; then ok; else no "unresolved older OBS-1 (alpha) should surface"; fi
if printf '%s\n' "$OBS" | grep -qF "legacy no-id"; then no "legacy no-ID entry must be grandfathered out"; else ok; fi

# 11b — the 5-most-recent CAP (round-1 SHOULD_FIX: the c<5 cap was untested).
# 7 unresolved OBS-N → exactly 5 surface (the newest 5).
FIX5=$(mktemp); : > "$FIX5"
for k in 1 2 3 4 5 6 7; do printf '## 2026-02-0%s — obs%s body\n**ID:** OBS-%s\n' "$k" "$k" "$k" >> "$FIX5"; done
CAP=$(OBS_LOG="$FIX5" bash "$GEN" --stdout 2>/dev/null | awk '/## unresolved-observations/{p=1;next} /^## /{p=0} p' | grep -c '^- ')
rm -f "$FIX5"
if [ "$CAP" -eq 5 ]; then ok; else no "5-most-recent cap — expected exactly 5, got $CAP"; fi

# 11c — fence-awareness (round-1 SHOULD_FIX: build_observations toggles on ``` /
# ~~~ but had no fixture). A RESOLVED:/##/**ID:** line inside a fenced block is a
# documentation example, not data: it must not resolve a real observation, and a
# fenced pseudo-observation must not be listed.
FIXF=$(mktemp)
{
  printf '## 2026-03-01 — realobs — a genuine gap\n'
  printf '**ID:** OBS-100\n\n'
  printf '```\n'
  printf '## 2026-03-02 — fakeobs — example inside a fence\n'
  printf '**ID:** OBS-101\n'
  printf 'RESOLVED: OBS-100 — fenced, must be ignored\n'
  printf '```\n'
} > "$FIXF"
FOUT=$(OBS_LOG="$FIXF" bash "$GEN" --stdout 2>/dev/null | awk '/## unresolved-observations/{p=1;next} /^## /{p=0} p')
rm -f "$FIXF"
if printf '%s\n' "$FOUT" | grep -qF "realobs"; then ok; else no "fenced RESOLVED must not resolve a real observation (realobs should surface)"; fi
if printf '%s\n' "$FOUT" | grep -qF "fakeobs"; then no "a fenced pseudo-observation (fakeobs) must not be listed"; else ok; fi

# 12 — missing source exits 2 (usage/setup error), not a silent empty digest
( ROUTE_TABLE=/no/such/file bash "$GEN" --stdout >/dev/null 2>&1 ); got=$?
if [ "$got" -eq 2 ]; then ok; else no "missing source must exit 2 (got $got)"; fi


# 13 — A FORK CAN REGENERATE ITS OWN DIGEST (#142).
# A FEATURE-MODE fork holds no root DOCTRINE.md by design: that template
# @-includes the canon clone's. Defaulting DOCTRINE_FILE to "$REPO/DOCTRINE.md"
# therefore exited 2 in such a fork, in all five modes — so the operator who most
# needs to regenerate (canon moved) is the one who cannot, and the stale digest
# keeps being injected at every spawn as authoritative.
#
# ASSERT CONTENT, NOT A NON-2 EXIT. The first cut of this case only checked that
# the fork did not exit 2, and review MEASURED the hole: mutating the resolution
# to point at the OBSERVATIONS LOG instead of DOCTRINE.md left this suite at
# 47 passed / 0 failed while the fork's digest rendered with the stop-and-ask
# section EMPTY — all 13 trip-wires silently gone from the text injected at every
# fork spawn, exit 0. "It did not die" is not "it resolved the doctrine".
FORKD=$(mktemp -d)/fork
mkdir -p "$FORKD/.claude/hooks" "$FORKD/docs/orchestration"
cp "$GEN" "$HOOKS/route-table.tsv" "$FORKD/.claude/hooks/" 2>/dev/null
cp "$(cd "$HOOKS/../.." && pwd)/docs/orchestration/_observations-log.md" "$FORKD/docs/orchestration/" 2>/dev/null
# #862: observations are the log PLUS docs/orchestration/records/observations/, read through records.sh
cp "$HOOKS/records.sh" "$FORKD/.claude/hooks/" 2>/dev/null
[ -d "$(cd "$HOOKS/../.." && pwd)/docs/orchestration/records" ] && cp -r "$(cd "$HOOKS/../.." && pwd)/docs/orchestration/records" "$FORKD/docs/orchestration/"
# the include the install procedure already writes into a fork's CLAUDE.md
printf '# Fork\n\n@%s/DOCTRINE.md\n' "$(cd "$HOOKS/../.." && pwd)" > "$FORKD/CLAUDE.md"
[ -f "$FORKD/DOCTRINE.md" ] && no "fixture invalid: the fork must NOT hold a root DOCTRINE.md"
# --stdout must EXIT 0: it renders, so 0 is the only correct answer and the arm
# carries its own weight. --check/--check-rules legitimately answer 3 (stale) in
# this fixture, because the fork holds no committed RULES.digest.md yet — but
# neither may answer 2, which is the "a source is missing" code this fix removes.
( cd "$FORKD" && bash .claude/hooks/build-rules-digest.sh --stdout >/dev/null 2>&1 ); g=$?
if [ "$g" -eq 0 ]; then ok; else no "fork --stdout must exit 0, got $g"; fi
for m in --check --check-rules; do
  ( cd "$FORKD" && bash .claude/hooks/build-rules-digest.sh "$m" >/dev/null 2>&1 ); g=$?
  case "$g" in
    0|3) ok ;;
    *) no "fork $m exited $g — 2 means DOCTRINE.md never resolved via the CLAUDE.md include" ;;
  esac
done
# THE assertion that kills the wrong-file mutant: the fork's rendered digest must
# carry the real doctrine. The fork's --stdout is byte-identical to canon's (the
# header names sources by relative label and the source hash is content-derived),
# so compare against the canon digest captured at the top of this suite.
FORK_OUT=$( cd "$FORKD" && bash .claude/hooks/build-rules-digest.sh --stdout 2>/dev/null )
if [ "$FORK_OUT" = "$DIGEST" ]; then ok; else
  no "the fork's digest differs from canon's — DOCTRINE.md resolved to the wrong file or not at all"; fi
# belt-and-braces on the specific section a wrong-file resolution empties
if printf '%s\n' "$FORK_OUT" | grep -qF "Migrations that are not reversible"; then ok; else
  no "the fork's digest has NO stop-and-ask trip-wires — the doctrine did not resolve"; fi
# and with NO include to resolve, it must still fail LOUD — never render a digest
# with the doctrine silently missing.
printf '# Fork with no canon include\n' > "$FORKD/CLAUDE.md"
( cd "$FORKD" && env -u CODEX_LOCAL_CLONE bash .claude/hooks/build-rules-digest.sh --stdout >/dev/null 2>&1 ); g=$?
if [ "$g" -eq 2 ]; then ok; else no "a fork with no resolvable DOCTRINE.md must exit 2, got $g"; fi
# 13b2 — THE CANON CLONE, LAST (#821; liquid-referrals #716 part 1). With no root
# DOCTRINE.md and no include that resolves, $CODEX_LOCAL_CLONE/DOCTRINE.md is used.
# The contract that must NOT move: clone unset, or holding no DOCTRINE.md, is still
# exit 2 "DOCTRINE.md not found at" (the declared skip at the top of this suite, and
# every GitHub runner, rely on it).
CLN=$(mktemp -d); mkdir -p "$CLN/has" "$CLN/empty"
printf '# DOCTRINE (clone fixture)\n\n## 6. Universal Stop-and-Ask trip-wires\n\n| Trip-wire | Why |\n|---|---|\n| CLONE-ONLY-TRIPWIRE-821 | fixture |\n' > "$CLN/has/DOCTRINE.md"
CL_OUT=$( cd "$FORKD" && CODEX_LOCAL_CLONE="$CLN/has" bash .claude/hooks/build-rules-digest.sh --stdout 2>/dev/null ); g=$?
if [ "$g" -eq 0 ]; then ok; else no "a fork with no include but a canon clone must render (exit $g, want 0)"; fi
if printf '%s\n' "$CL_OUT" | grep -qF 'CLONE-ONLY-TRIPWIRE-821'; then ok; else no "the digest was not built from \$CODEX_LOCAL_CLONE/DOCTRINE.md (its trip-wire is missing)"; fi
CL_ERR=$( cd "$FORKD" && CODEX_LOCAL_CLONE="$CLN/empty" bash .claude/hooks/build-rules-digest.sh --stdout 2>&1 >/dev/null ); g=$?
if [ "$g" -eq 2 ]; then ok; else no "a clone with NO DOCTRINE.md must still exit 2, got $g"; fi
case "$CL_ERR" in *"DOCTRINE.md not found at"*) ok ;; *) no "...with the unchanged 'DOCTRINE.md not found at' message: $CL_ERR" ;; esac
CL_ERR=$( cd "$FORKD" && CODEX_LOCAL_CLONE="$CLN/no-such-dir" bash .claude/hooks/build-rules-digest.sh --stdout 2>&1 >/dev/null ); g=$?
if [ "$g" -eq 2 ]; then ok; else no "a clone path that does not exist must still exit 2, got $g"; fi
# an EXPLICIT DOCTRINE_FILE is never redirected to the clone
( cd "$FORKD" && DOCTRINE_FILE=/no/such/doctrine.md CODEX_LOCAL_CLONE="$CLN/has" bash .claude/hooks/build-rules-digest.sh --stdout >/dev/null 2>&1 ); g=$?
if [ "$g" -eq 2 ]; then ok; else no "an explicit DOCTRINE_FILE pointing nowhere must exit 2 even with a clone set, got $g"; fi
# the fork's own include wins over the clone (the clone is the LAST resort)
printf '# Fork\n\n@%s/DOCTRINE.md\n' "$(cd "$HOOKS/../.." && pwd)" > "$FORKD/CLAUDE.md"
CL_OUT=$( cd "$FORKD" && CODEX_LOCAL_CLONE="$CLN/has" bash .claude/hooks/build-rules-digest.sh --stdout 2>/dev/null )
if printf '%s\n' "$CL_OUT" | grep -qF 'CLONE-ONLY-TRIPWIRE-821'; then no "the clone's doctrine replaced the one the fork's own include names"; else ok; fi
if printf '%s\n' "$CL_OUT" | grep -qF "Migrations that are not reversible"; then ok; else no "with an include AND a clone, the include's doctrine must be the one rendered"; fi
rm -rf "$CLN"
# an EXPLICIT DOCTRINE_FILE that points nowhere must fail loud, never be silently
# redirected to CLAUDE.md's include — that would mask the misconfiguration.
printf '# Fork\n\n@%s/DOCTRINE.md\n' "$(cd "$HOOKS/../.." && pwd)" > "$FORKD/CLAUDE.md"
( cd "$FORKD" && DOCTRINE_FILE=/no/such/doctrine.md bash .claude/hooks/build-rules-digest.sh --stdout >/dev/null 2>&1 ); g=$?
if [ "$g" -eq 2 ]; then ok; else no "an explicit DOCTRINE_FILE pointing nowhere must exit 2, got $g (silently redirected?)"; fi
rm -rf "$(dirname "$FORKD")"

# The `~/` expansion branch had ZERO coverage: review measured that deleting the
# line left BOTH suites green. Covered here because a fixture can control $HOME.
# Both directions matter — the expansion working, and HOME being unset not
# aborting a `set -u` script with "HOME: unbound variable" instead of the loud,
# remedy-bearing exit 2.
FORKT=$(mktemp -d)
mkdir -p "$FORKT/home/canon" "$FORKT/fork/.claude/hooks" "$FORKT/fork/docs/orchestration"
cp "$GEN" "$HOOKS/route-table.tsv" "$FORKT/fork/.claude/hooks/" 2>/dev/null
printf -- '- OBS-001 — 2026-01-01 — fixture\n' > "$FORKT/fork/docs/orchestration/_observations-log.md"
printf '# DOCTRINE (fixture)\n\n## 6. Stop-and-ask trip-wires\n\n- Migrations that are not reversible stop for a human.\n' > "$FORKT/home/canon/DOCTRINE.md"
printf '# Fork\n\n@~/canon/DOCTRINE.md\n' > "$FORKT/fork/CLAUDE.md"
( cd "$FORKT/fork" && HOME="$FORKT/home" bash .claude/hooks/build-rules-digest.sh --stdout >/dev/null 2>&1 ); g=$?
if [ "$g" -eq 0 ]; then ok; else no "a ~/ include must expand against HOME (--stdout exited $g, want 0)"; fi
( cd "$FORKT/fork" && env -u HOME -u CODEX_LOCAL_CLONE bash .claude/hooks/build-rules-digest.sh --stdout >/dev/null 2>&1 ); g=$?
if [ "$g" -eq 2 ]; then ok; else no "with HOME unset a ~/ include must exit 2 loudly, got $g (unbound-variable abort?)"; fi
rm -rf "$FORKT"

# 13b — A FORK'S route-table.local.tsv REACHES THE DIGEST (#806 prerequisite 1).
# The router has read the extension since #541; the digest read only the vended
# table, so a fork appended its rows to route-table.tsv and every vend had to
# carry that edit as a deviation.
LOCD=$(mktemp -d)
mkdir -p "$LOCD/.claude/hooks" "$LOCD/docs/orchestration"
cp "$GEN" "$HOOKS/route-table.tsv" "$LOCD/.claude/hooks/"
cp "$OBS_LOG_REAL" "$LOCD/docs/orchestration/"
cp "$HOOKS/records.sh" "$LOCD/.claude/hooks/"   # #862: the records ride with the log
[ -d "$REPO_REAL/docs/orchestration/records" ] && cp -r "$REPO_REAL/docs/orchestration/records" "$LOCD/docs/orchestration/"
cp "$REPO_REAL/DOCTRINE.md" "$LOCD/"
NOLOCAL=$( cd "$LOCD" && bash .claude/hooks/build-rules-digest.sh --stdout 2>/dev/null )
# no extension -> byte-identical to canon's own digest (canon ships none)
if [ "$NOLOCAL" = "$DIGEST" ]; then ok; else no "with no route-table.local.tsv the digest must be byte-identical to canon's"; fi
printf '# fork rows\n(^|/)firebase/rules\tAUTH/SECURITY\tfull\ttrue\n' > "$LOCD/.claude/route-table.local.tsv"
WITHLOCAL=$( cd "$LOCD" && bash .claude/hooks/build-rules-digest.sh --stdout 2>/dev/null ); g=$?
if [ "$g" -eq 0 ]; then ok; else no "a valid route-table.local.tsv must render (exit $g)"; fi
if printf '%s\n' "$WITHLOCAL" | grep -qE '^ROUTE=AUTH/SECURITY rigor=full codex=yes patterns:.*\(\^\|/\)firebase/rules'; then ok; else
  no "the local row (firebase/rules) is missing from the AUTH/SECURITY route line"; fi
if printf '%s\n' "$WITHLOCAL" | grep -qF 'route-table.tsv + .claude/route-table.local.tsv'; then ok; else no "the header must name the local table as a source when present"; fi
# the extension feeds BOTH hashes: a committed digest goes stale when a local row changes
( cd "$LOCD" && bash .claude/hooks/build-rules-digest.sh --force >/dev/null 2>&1 )
( cd "$LOCD" && bash .claude/hooks/build-rules-digest.sh --check-rules >/dev/null 2>&1 ); g=$?
if [ "$g" -eq 0 ]; then ok; else no "--check-rules right after --force with a local table must be fresh (got $g)"; fi
printf '(^|/)payments/\tAUTH/SECURITY\tfull\ttrue\n' >> "$LOCD/.claude/route-table.local.tsv"
( cd "$LOCD" && bash .claude/hooks/build-rules-digest.sh --check-rules >/dev/null 2>&1 ); g=$?
if [ "$g" -eq 3 ]; then ok; else no "a changed local row must make --check-rules STALE (got $g)"; fi
( cd "$LOCD" && bash .claude/hooks/build-rules-digest.sh --check >/dev/null 2>&1 ); g=$?
if [ "$g" -eq 3 ]; then ok; else no "a changed local row must make --check STALE (got $g)"; fi
# CRLF extension still renders codex=yes
awk '{ printf "%s\r\n", $0 }' "$LOCD/.claude/route-table.local.tsv" > "$LOCD/crlf.tsv"
if ( cd "$LOCD" && ROUTE_TABLE_LOCAL="$LOCD/crlf.tsv" bash .claude/hooks/build-rules-digest.sh --stdout 2>/dev/null ) | grep -qE '^ROUTE=AUTH/SECURITY rigor=full codex=yes patterns:.*payments/'; then ok; else
  no "a CRLF local table must still render codex=yes"; fi
# malformed rows fail LOUD (exit 2), never render
for bad in '(^|/)x/\tAUTH/SECURITY\tfull\tyes' '(^|/)x/\tAUTH/SECURITY\thard\ttrue' '(^|/)x/\tAUTH/SECURITY\tfull' '(^|/)x/\tAUTH/SECURITY\tfull\ttrue\textra'; do
  printf "$bad\n" > "$LOCD/bad.tsv"
  ( cd "$LOCD" && ROUTE_TABLE_LOCAL="$LOCD/bad.tsv" bash .claude/hooks/build-rules-digest.sh --stdout >/dev/null 2>&1 ); g=$?
  if [ "$g" -eq 2 ]; then ok; else no "malformed local row must exit 2, got $g: $bad"; fi
done
# an explicit override naming nothing is an error; a symlink is refused
( cd "$LOCD" && ROUTE_TABLE_LOCAL="$LOCD/none.tsv" bash .claude/hooks/build-rules-digest.sh --stdout >/dev/null 2>&1 ); g=$?
if [ "$g" -eq 2 ]; then ok; else no "ROUTE_TABLE_LOCAL naming a missing file must exit 2, got $g"; fi
if ln -s "$LOCD/crlf.tsv" "$LOCD/link.tsv" 2>/dev/null && [ -L "$LOCD/link.tsv" ]; then
  ( cd "$LOCD" && ROUTE_TABLE_LOCAL="$LOCD/link.tsv" bash .claude/hooks/build-rules-digest.sh --stdout >/dev/null 2>&1 ); g=$?
  if [ "$g" -eq 2 ]; then ok; else no "a symlinked local table must exit 2, got $g"; fi
fi
rm -rf "$LOCD"

# A PATH WITH A SPACE must still reach every table. liquid-referrals' first cut
# kept the tables in an unquoted string; its own path holds a space, cat and awk
# word-split it, every table failed to open, and the generator still wrote a
# 46-line routeless digest, exit 0. Pinned so an unquoted expansion cannot return.
SPD=$(mktemp -d)
mkdir -p "$SPD/fork dir/.claude/hooks" "$SPD/fork dir/docs/orchestration"
cp "$GEN" "$HOOKS/route-table.tsv" "$SPD/fork dir/.claude/hooks/"
cp "$OBS_LOG_REAL" "$SPD/fork dir/docs/orchestration/"
cp "$REPO_REAL/DOCTRINE.md" "$SPD/fork dir/"
printf '(^|/)firebase/rules\tAUTH/SECURITY\tfull\ttrue\n' > "$SPD/fork dir/.claude/route-table.local.tsv"
SPOUT=$( cd "$SPD/fork dir" && bash .claude/hooks/build-rules-digest.sh --stdout 2>/dev/null ); g=$?
if [ "$g" -eq 0 ] && printf '%s\n' "$SPOUT" | grep -qE '^ROUTE=AUTH/SECURITY rigor=full codex=yes patterns:.*firebase/rules'; then ok; else
  no "in a path with a space the local row must render (exit $g)"; fi
if printf '%s\n' "$SPOUT" | grep -qE '^ROUTE=SCHEMA/MIGRATION'; then ok; else
  no "in a path with a space the vended table's routes must render too"; fi
# an UNREADABLE vended table must fail loud, never render a routeless digest.
# chmod cannot remove read access on Windows or as root, so this arm only runs
# where the fixture can actually be made unreadable.
chmod 000 "$SPD/fork dir/.claude/hooks/route-table.tsv" 2>/dev/null
if [ ! -r "$SPD/fork dir/.claude/hooks/route-table.tsv" ]; then
  ( cd "$SPD/fork dir" && bash .claude/hooks/build-rules-digest.sh --stdout >/dev/null 2>&1 ); g=$?
  if [ "$g" -eq 2 ]; then ok; else no "an unreadable route-table.tsv must exit 2, got $g"; fi
fi
chmod 644 "$SPD/fork dir/.claude/hooks/route-table.tsv" 2>/dev/null
rm -rf "$SPD"

# 13c — A WINDOWS DRIVE-PATH INCLUDE IS ANCHORED, NOT PREFIXED WITH $REPO.
# The arm read [A-Za-z]:[/\]*, which matches neither slash style, so
# '@C:/clone/DOCTRINE.md' became "$REPO/C:/clone/DOCTRINE.md" and the fork died
# exit 2 with the doctrine readable (liquid-referrals' fork copy, #806).
# Runs on every platform: on Windows the include is the real drive path from
# cygpath; elsewhere a directory literally named "C:" under the caller's CWD
# stands in for the drive, which an anchored path resolves and a $REPO-prefixed
# one cannot. The include sed demands "/DOCTRINE.md", so the backslash form that
# can reach the case is the mixed one: C:\x/DOCTRINE.md.
WIN=$(mktemp -d)
mkdir -p "$WIN/fork/.claude/hooks" "$WIN/fork/docs/orchestration" "$WIN/cwd"
cp "$GEN" "$HOOKS/route-table.tsv" "$WIN/fork/.claude/hooks/"
printf -- '- OBS-001 — 2026-01-01 — fixture\n' > "$WIN/fork/docs/orchestration/_observations-log.md"
# the REAL doctrine, so the assertion is on rendered trip-wires: a hand-written
# §6 fixture does not match the extractor and renders an empty section, which
# would prove only "did not exit 2".
for form in slash backslash; do
  if command -v cygpath >/dev/null 2>&1; then
    mkdir -p "$WIN/clone-$form"
    cp "$REPO_REAL/DOCTRINE.md" "$WIN/clone-$form/DOCTRINE.md"
    if [ "$form" = slash ]; then inc="$(cygpath -m "$WIN/clone-$form")/DOCTRINE.md"
    else inc="$(cygpath -w "$WIN/clone-$form")/DOCTRINE.md"; fi
  else
    if [ "$form" = slash ]; then d="$WIN/cwd/C:/clone"; inc='C:/clone/DOCTRINE.md'
    else d="$WIN/cwd/C:"'\'"clone"; inc='C:\clone/DOCTRINE.md'; fi
    mkdir -p "$d"
    cp "$REPO_REAL/DOCTRINE.md" "$d/DOCTRINE.md"
  fi
  case "$inc" in [A-Za-z]:*) ;; *) no "fixture invalid: $form include is not a drive path: $inc" ;; esac
  printf '# Fork\n\n@%s\n' "$inc" > "$WIN/fork/CLAUDE.md"
  WOUT=$( cd "$WIN/cwd" && bash "$WIN/fork/.claude/hooks/build-rules-digest.sh" --stdout 2>/dev/null ); g=$?
  if [ "$g" -eq 0 ] && printf '%s\n' "$WOUT" | grep -qF 'Migrations that are not reversible'; then ok; else
    no "a $form Windows drive-path include must resolve as absolute (exit $g, include $inc)"; fi
done
rm -rf "$WIN"

# 14 — the SETUP CHECKER must not re-gate its freshness arm on a fork-absent file.
# check-solo-dev-setup.sh used to require "$ROOT/DOCTRINE.md" before running
# --check at all, so in a fork the arm emitted NOTHING: no pass, no warn. A
# freshness check that reports nothing reads exactly like one that passed, which
# is the same class as the digest going stale unnoticed. Pinned at the source
# level because that checker has no fixture suite of its own, and because the
# regression is a silent ABSENCE — there is no output to assert on.
CHK="$HOOKS/check-solo-dev-setup.sh"
if [ -f "$CHK" ]; then
  if grep -qE '\[ -f "\$ROOT/DOCTRINE\.md" \]' "$CHK"; then
    no "check-solo-dev-setup.sh gates the digest-freshness arm on \$ROOT/DOCTRINE.md again — that arm silently skips in every fork (#142)"
  else ok; fi
  # The exit-code BRANCHING is pinned in .claude/hooks/tests/run.sh, by fixtures
  # that RUN the checker and assert which message fired (sds_case's 4th arg) —
  # "digest freshness: ... FRESH / STALE / UNKNOWN / NOT CHECKED".
  # It is deliberately NOT pinned here by grepping for those message strings:
  # that is what the first two cuts of this assertion did, and review measured
  # both surviving. Swapping the fresh and stale verdicts left the suite green,
  # and so did narrowing `*)` to `2)` so every other exit code emitted NOTHING.
  # A grep sees text presence, never reachability and never the mapping.
else
  no "check-solo-dev-setup.sh not found next to the generator"
fi
echo "build-rules-digest: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
