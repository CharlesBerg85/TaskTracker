#!/usr/bin/env bash
# records.test.sh 1.0 — per-PR record files (#862), on real git fixtures.
#
# The issue's "done when", as cases:
#   · two PRs, each with a FULL close-out prep (§14 file, decisions, observations with a
#     CARRIED line, handoff, a reserved number), cut from the same main, merge one after
#     the other with no conflict, and the second needs no base merge (its head never
#     moves, so nothing is re-frozen or re-reviewed);
#   · the SAME scenario with the old append pattern conflicts (the case discriminates);
#   · two PRs that reserve the same number still conflict (add/add);
#   · frozen-check refuses a change to frozen history, allows the freezing change itself,
#     catches a branch cut before the freeze, and fails CLOSED on an unreadable base.
# Runs in canon and in the sample fork: it reads only .claude/hooks/records.sh.
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REC="$HERE/../records.sh"
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); }
bad() { FAIL=$((FAIL+1)); echo "FAIL: $*"; }
want() { # want <expected rc> <actual rc> <label>
  if [ "$1" = "$2" ]; then ok; else bad "$3 (want rc $1, got $2)"; fi
}
has() { case "$2" in *"$1"*) ok ;; *) bad "$3 — missing '$1' in: $2" ;; esac; }
hasnt() { case "$2" in *"$1"*) bad "$3 — unexpected '$1' in: $2" ;; *) ok ;; esac; }

[ -f "$REC" ] || { echo "FAIL: $REC not found"; echo "records: 0 passed, 1 failed"; exit 1; }
W=$(mktemp -d 2>/dev/null || echo "${TMPDIR:-/tmp}/records-test.$$"); mkdir -p "$W"
trap 'rm -rf "$W"' EXIT
MARK='<!-- lettuce:frozen-history #862 -->'
gitq() { git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.autocrlf=false "$@"; }

# ── a fork-shaped repo with the three logs, then the freezing commit ─────────────
R="$W/repo"; mkdir -p "$R"; cd "$R" || exit 1
gitq init -q -b main . 2>/dev/null || { gitq init -q . && gitq checkout -q -b main; }
mkdir -p docs/orchestration docs/audits
printf '# DECISIONS.md\n\n## 2026-01-01 — first\n\nold decision\n' > docs/orchestration/DECISIONS.md
printf '# HANDOFF\n\nold handoff\n' > docs/orchestration/HANDOFF.md
printf '# _observations-log.md\n\n## 2026-01-01 — old\n\n**ID:** OBS-1\n\nold obs\n' > docs/orchestration/_observations-log.md
printf '# Reserved numbers\n\n- 0001 old\n' > reserved-numbers.md
gitq add -A && gitq commit -qm base
PRE=$(git rev-parse HEAD)
# a branch cut BEFORE the freeze that appends the old way
gitq checkout -qb stale
printf '\n## 2026-02-01 — stale append\n\nx\n' >> docs/orchestration/DECISIONS.md
gitq commit -qam "stale append"
gitq checkout -q main
# the freezing commit: every old file gets the marker
gitq checkout -qb freeze
for f in docs/orchestration/DECISIONS.md docs/orchestration/HANDOFF.md docs/orchestration/_observations-log.md reserved-numbers.md; do
  { head -n 1 "$f"; printf '\n%s\n' "$MARK"; tail -n +2 "$f"; } > "$f.t" && mv "$f.t" "$f"
done
gitq commit -qam freeze
bash "$REC" frozen-check main freeze >/dev/null 2>&1; want 0 $? "the freezing change itself passes (the base has no marker yet)"
gitq checkout -q main && gitq merge -q --no-ff freeze -m "merge freeze" && gitq branch -qD freeze
MAIN0=$(git rev-parse HEAD)

# ── path / slug ─────────────────────────────────────────────────────────────────
out=$(bash "$REC" path decisions "claude/Foo_Bar 1a"); want "docs/orchestration/records/decisions/claude-foo_bar-1a.md" "$out" "path slugifies the branch like close-out.js"
bash "$REC" path reserved "../x" >/dev/null 2>&1; want 2 $? "path refuses a reserved number with a slash"
bash "$REC" path reserved ".." >/dev/null 2>&1; want 2 $? "path refuses .."
bash "$REC" path nonsense x >/dev/null 2>&1; want 2 $? "path refuses an unknown kind"
out=$(bash "$REC" --version); has "records.sh 1." "$out" "--version"

# ── full close-out prep on two branches ────────────────────────────────────────
prep() { # prep <branch> <pr> <reserve-number> <obs-id>
  local b="$1" n="$2" num="$3" id="$4" s
  gitq checkout -q -b "$b" "$MAIN0"
  s=$(bash "$REC" path decisions "$b"); s="${s##*/}"; s="${s%.md}"
  mkdir -p docs/audits docs/orchestration/records/decisions docs/orchestration/records/observations docs/orchestration/records/handoff
  printf '# §14 PR %s\n' "$n" > "docs/audits/solo-dev-selfmerge-2026-12-16-pr$n.md"
  printf '## 2026-12-16 — %s decision\n\nbody %s\n' "$b" "$n" > "$(bash "$REC" path decisions "$b")"
  printf '## 2026-12-16 — %s obs\n\n**ID:** %s\n\ntext\n\nCARRIED C9%s-1 (from PR #9%s): x — PARKED: y\n' "$b" "$id" "$n" "$n" > "$(bash "$REC" path observations "$b")"
  printf '## %s in review\n\nhandoff %s\n' "$b" "$n" > "$(bash "$REC" path handoff "$b")"
  bash "$REC" reserve "$num" "for $b" >/dev/null || bad "reserve $num on $b"
  printf 'work %s\n' "$n" > "work-$n.txt"
  gitq add -A && gitq commit -qm "work + close-out prep $n"
  bash "$REC" frozen-check main "$b" >/dev/null 2>&1; want 0 $? "a full per-PR prep on $b touches no frozen file"
  PREP_HEAD=$(git rev-parse HEAD)
}
prep claude/pr-a 101 0042 OBS-2
prep claude/pr-b 102 0043 OBS-3; HB=$PREP_HEAD
gitq checkout -q main
gitq merge -q --no-ff claude/pr-a -m "Merge PR A" >/dev/null 2>&1; want 0 $? "PR A merges"
gitq merge -q --no-ff claude/pr-b -m "Merge PR B" >/dev/null 2>&1; want 0 $? "PR B merges on top of A with NO conflict (no union driver anywhere)"
want "$HB" "$(git rev-parse claude/pr-b)" "PR B's head never moved: no base merge, so nothing to re-freeze or re-review"
[ ! -e .gitattributes ] && ok || bad "the fixture must have no .gitattributes (GitHub ignores merge drivers)"
out=$(bash "$REC" cat decisions); has "old decision" "$out" "cat decisions reads the frozen history"; has "claude/pr-a decision" "$out" "cat decisions reads A's record"; has "claude/pr-b decision" "$out" "cat decisions reads B's record"
out=$(bash "$REC" cat observations --rev main); has "CARRIED C9101-1" "$out" "cat --rev reads A's CARRIED line"; has "CARRIED C9102-1" "$out" "cat --rev reads B's CARRIED line"; has "**ID:** OBS-1" "$out" "cat --rev reads the frozen log"
out=$(bash "$REC" list reserved); has "records/reserved/0042.md" "$out" "list reserved"; has "records/reserved/0043.md" "$out" "list reserved (B)"
bash "$REC" cat nonsense >/dev/null 2>&1; want 2 $? "cat refuses an unknown kind"
bash "$REC" cat decisions --rev no-such-ref >/dev/null 2>&1; want 3 $? "cat --rev on a bad ref fails closed (exit 3)"

# ordering: by the first date in each record, then the name (oldest first, so "most recent" is last)
gitq checkout -q -b order main
printf '## 2025-01-01 — oldest\n' > docs/orchestration/records/decisions/zzz.md
printf '## 2027-01-01 — newest\n' > docs/orchestration/records/decisions/aaa.md
out=$(bash "$REC" list decisions | tr '\n' ' ')
case "$out" in *zzz.md*claude-pr-a.md*claude-pr-b.md*aaa.md*) ok ;; *) bad "list orders by first date, then name: $out" ;; esac
printf 'README\n' > docs/orchestration/records/decisions/README.md
out=$(bash "$REC" list decisions); hasnt "README.md" "$out" "list skips a README"
gitq checkout -q -- . 2>/dev/null; rm -f docs/orchestration/records/decisions/zzz.md docs/orchestration/records/decisions/aaa.md docs/orchestration/records/decisions/README.md
gitq checkout -q main && gitq branch -qD order

# ── the old append pattern, same two PRs: conflicts (the case above discriminates) ──
gitq checkout -q -b old-a "$PRE"
printf '\n## 2026-12-16 — A\n\na\n' >> docs/orchestration/DECISIONS.md; gitq commit -qam "old A"
gitq checkout -q -b old-b "$PRE"
printf '\n## 2026-12-16 — B\n\nb\n' >> docs/orchestration/DECISIONS.md; gitq commit -qam "old B"
gitq checkout -q -b old-main "$PRE"
gitq merge -q --no-ff old-a -m "old A" >/dev/null 2>&1; want 0 $? "old pattern: A merges"
gitq merge -q --no-ff old-b -m "old B" >/dev/null 2>&1; rc=$?
[ "$rc" != 0 ] && ok || bad "old pattern: B must conflict on DECISIONS.md (the bug #862 fixes)"
gitq merge --abort >/dev/null 2>&1; gitq checkout -q main

# ── the same reserved number on two branches: still conflicts ───────────────────
gitq checkout -q -b claude/dup-a main
bash "$REC" reserve 0050 "dup a" >/dev/null; want 0 $? "reserve 0050 on dup-a"
bash "$REC" reserve 0050 "again" >/dev/null 2>&1; want 1 $? "reserve refuses a number already reserved here"
gitq add -A && gitq commit -qm "reserve 0050 a"
gitq checkout -q -b claude/dup-b main
bash "$REC" reserve 0050 "dup b" >/dev/null; want 0 $? "reserve 0050 on dup-b (it cannot see dup-a)"
gitq add -A && gitq commit -qm "reserve 0050 b"
gitq checkout -q main
gitq merge -q --no-ff claude/dup-a -m "dup a" >/dev/null 2>&1; want 0 $? "the first reservation of 0050 merges"
gitq merge -q --no-ff claude/dup-b -m "dup b" >/dev/null 2>&1; rc=$?
[ "$rc" != 0 ] && ok || bad "the second reservation of 0050 must conflict (add/add)"
st=$(git status --porcelain 2>/dev/null); has "AA docs/orchestration/records/reserved/0050.md" "$st" "the conflict is add/add on the number's file"
gitq merge --abort >/dev/null 2>&1
bash "$REC" reserve "../evil" >/dev/null 2>&1; want 2 $? "reserve refuses a path-shaped number"
# a number the FROZEN reserved-numbers.md already holds (0001) is taken; a longer one is not
gitq checkout -q -b claude/legacy-num main
err=$(bash "$REC" reserve 0001 "again" 2>&1); want 1 $? "reserve refuses a number the frozen history reserves"
has "frozen history" "$err" "the refusal names the frozen history"
bash "$REC" reserve 00011 "longer" >/dev/null 2>&1; want 0 $? "a number that only CONTAINS a frozen one is free (whole-token match)"
gitq checkout -q -- . 2>/dev/null; rm -rf docs/orchestration/records/reserved/00011.md; gitq checkout -q main

# ── frozen-check ────────────────────────────────────────────────────────────────
gitq checkout -q -b claude/append main
printf '\nappend\n' >> docs/orchestration/DECISIONS.md; gitq commit -qam append
err=$(bash "$REC" frozen-check main claude/append 2>&1); want 1 $? "an append to frozen DECISIONS.md is refused"
has "docs/orchestration/DECISIONS.md" "$err" "the refusal names the file"
has "records.sh path" "$err" "the refusal names the fix"
gitq checkout -q -b claude/res main
printf -- '- 0099 new\n' >> reserved-numbers.md; gitq commit -qam res
bash "$REC" frozen-check main claude/res >/dev/null 2>&1; want 1 $? "an append to frozen reserved-numbers.md is refused"
gitq checkout -q -b claude/del main
gitq rm -q docs/orchestration/HANDOFF.md; gitq commit -qm del
bash "$REC" frozen-check main claude/del >/dev/null 2>&1; want 1 $? "deleting a frozen file is refused"
gitq checkout -q -b claude/unmark main
sed -i.bak "/lettuce:frozen-history/d" docs/orchestration/_observations-log.md && rm -f docs/orchestration/_observations-log.md.bak
gitq commit -qam unmark
bash "$REC" frozen-check main claude/unmark >/dev/null 2>&1; want 1 $? "removing the marker (thawing) is refused"
bash "$REC" frozen-check main stale >/dev/null 2>&1; want 1 $? "a branch cut BEFORE the freeze that appends is refused (the base tip is frozen)"
bash "$REC" frozen-check main claude/pr-b >/dev/null 2>&1; want 0 $? "a records-only branch passes"
bash "$REC" frozen-check no-such-base HEAD >/dev/null 2>&1; want 3 $? "an unreadable base fails closed (exit 3)"
bash "$REC" frozen-check main no-such-head >/dev/null 2>&1; want 3 $? "an unreadable head fails closed (exit 3)"
bash "$REC" frozen-check >/dev/null 2>&1; want 2 $? "frozen-check with no base is a usage error"
# #867: the marker freezes a file only as a WHOLE LINE. canon's CHANGELOG.md and
# VENDED.tsv QUOTE it, and matching it anywhere refused every PR touching them.
gitq checkout -q main
printf '# Changes\n\n- records.sh freezes a file that carries `%s` on its own line.\n' "$MARK" > CHANGES.md
printf '# Crlf\r\n%s\r\nold\r\n' "$MARK" > docs/crlf-frozen.md
gitq add CHANGES.md docs/crlf-frozen.md; gitq commit -qm "quote and crlf"
gitq checkout -q -b claude/quote main
printf -- '- a new entry\n' >> CHANGES.md; gitq commit -qam quote
bash "$REC" frozen-check main claude/quote >/dev/null 2>&1; want 0 $? "a file that only QUOTES the marker is not frozen (#867)"
gitq checkout -q -b claude/crlf main
printf 'new\r\n' >> docs/crlf-frozen.md; gitq commit -qam crlf
bash "$REC" frozen-check main claude/crlf >/dev/null 2>&1; want 1 $? "a marker line ending in CRLF still freezes the file"
# #958: THE SHAPE THE PULL_REQUEST EVENT RUNS IT IN. actions/checkout leaves HEAD on
# GitHub's test merge of the PR into its base, and the required check passes the
# base branch and HEAD. A DOCS-ONLY PR (it owes no close-out prep, so nothing else
# looks) that appends to frozen DECISIONS.md must be refused there. The base has
# moved on since the PR was cut, as it has for any PR that waits its turn.
gitq checkout -q -b claude/docs-only main
printf '\n## 2026-12-23 — a docs PR appends\n\nten lines\n' >> docs/orchestration/DECISIONS.md
printf 'guide\n' > docs/guide.md; gitq add -A; gitq commit -qm "docs only, with an append"
gitq checkout -q -b claude/docs-clean main
printf 'guide two\n' > docs/guide-two.md; gitq add -A; gitq commit -qm "docs only, no append"
gitq checkout -q main; printf 'moved\n' > base-moved.txt; gitq add -A; gitq commit -qm "the base moves on"
gitq checkout -q --detach main; gitq merge -q --no-ff claude/docs-only -m "test merge of the PR" >/dev/null 2>&1; want 0 $? "#958 fixture: the PR's test merge is clean"
err=$(bash "$REC" frozen-check main HEAD 2>&1); want 1 $? "#958: a docs-only PR that appends to frozen DECISIONS.md is refused on its test merge (base branch vs HEAD)"
has "docs/orchestration/DECISIONS.md" "$err" "#958: the refusal names the file"
hasnt "base-moved.txt" "$err" "#958: the base's own later commit is not blamed on the PR"
gitq checkout -q --detach main; gitq merge -q --no-ff claude/docs-clean -m "test merge of the clean PR" >/dev/null 2>&1
bash "$REC" frozen-check main HEAD >/dev/null 2>&1; want 0 $? "#958 control: a docs-only PR that appends nothing passes on its test merge"
gitq checkout -q main
# ── INDEX ROWS (records.sh 1.1): docs/README.md's table, then each PR's rows ──────
gitq checkout -q main
mkdir -p docs/orchestration/records/index
printf '# docs\n\n| Doc | What |\n|---|---|\n| `old.md` | the old row |\n' > docs/README.md
gitq add -A && gitq commit -qm "the doc index"
IDX0=$(git rev-parse HEAD)
irow() { # irow <branch> <date> <row>: a PR that adds one index row as its own record
  gitq checkout -q -b "$1" "$IDX0"; mkdir -p docs/orchestration/records/index
  printf '<!-- %s -->\n| `%s.md` | %s |\n' "$2" "$3" "$3" > "$(bash "$REC" path index "$1")"
  gitq add -A && gitq commit -qm "index row $3"
}
irow claude/idx-b 2026-12-19 second; irow claude/idx-a 2026-12-18 first
gitq checkout -q main
gitq merge -q --no-ff claude/idx-b -m "idx b" >/dev/null 2>&1; want 0 $? "index: the first PR's row merges"
gitq merge -q --no-ff claude/idx-a -m "idx a" >/dev/null 2>&1; want 0 $? "index: the second PR's row merges with NO conflict (two PRs, two files)"
out=$(bash "$REC" path index "claude/Idx A"); want "docs/orchestration/records/index/claude-idx-a.md" "$out" "path index slugifies like every kind"
out=$(bash "$REC" cat index | tr '\n' ' ')
case "$out" in *'the old row'*'`first.md`'*'`second.md`'*) ok ;; *) bad "cat index: docs/README.md's table first, then the rows by their first date (first before second): $out" ;; esac
out=$(bash "$REC" cat index --rev main | tr '\n' ' ')
case "$out" in *'the old row'*'`first.md`'*'`second.md`'*) ok ;; *) bad "cat index --rev reads the same rollup at a commit: $out" ;; esac
# docs/README.md is NOT frozen: a row appended there passes (it only risks a conflict).
gitq checkout -q -b claude/readme-row main
printf '| `direct.md` | appended the old way |\n' >> docs/README.md; gitq commit -qam "a direct README row"
bash "$REC" frozen-check main claude/readme-row >/dev/null 2>&1; want 0 $? "docs/README.md is not frozen history: frozen-check passes a row appended to it"
gitq checkout -q main
# ── SYMLINKED RECORDS ARE SKIPPED, in the tree and at a commit (records.sh 1.1) ────
printf 'SECRET-OUTSIDE\n' > "$W/outside.md"
gitq checkout -q -b claude/link main
# at a commit: a 120000 entry whose target is a file outside the records folder
lb=$(printf '../../../../outside.md' | git hash-object -w --stdin)
gitq update-index --add --cacheinfo "120000,$lb,docs/orchestration/records/decisions/linked.md"
gitq commit -qm "a symlinked record"
out=$(bash "$REC" list decisions --rev claude/link); hasnt "linked.md" "$out" "list --rev skips a symlinked record (mode 120000)"
out=$(bash "$REC" cat decisions --rev claude/link); hasnt "outside.md" "$out" "cat --rev never prints a symlink's target text as a record"
# in the tree: a real link where the platform makes one (Git Bash copies unless told not to)
rm -f docs/orchestration/records/decisions/linked.md
MSYS=winsymlinks:nativestrict ln -s "$W/outside.md" docs/orchestration/records/decisions/linked.md 2>/dev/null
if [ -L docs/orchestration/records/decisions/linked.md ]; then
  out=$(bash "$REC" list decisions); hasnt "linked.md" "$out" "list skips a symlinked record in the tree"
  out=$(bash "$REC" cat decisions); hasnt "SECRET-OUTSIDE" "$out" "cat never follows a symlinked record out of the tree"
else
  echo "SKIP [records] this platform made no symlink: the in-tree symlink cases are proven on Linux CI only"
fi
rm -f docs/orchestration/records/decisions/linked.md; gitq checkout -q -f main 2>/dev/null; gitq branch -qD claude/link

# #862 follow-up 1 (records.sh 1.1): a candidate that cannot be READ is not absent.
# A throwaway clone whose frozen file's blob at the base is gone: the tree still
# lists it, and `cat-file -e` used to read the failure as "absent" and pass.
U="$W/unread"; git clone -q --no-local "$R" "$U" >/dev/null 2>&1
( cd "$U" && git checkout -q -b claude/u origin/main && printf 'x\n' >> docs/orchestration/DECISIONS.md \
  && git -c user.name=t -c user.email=t@t commit -qam u ) >/dev/null 2>&1
ub=$(git -C "$U" rev-parse origin/main:docs/orchestration/DECISIONS.md)
# Every object loose (a --no-local clone arrives packed), then the one blob removed.
mkdir -p "$W/unread-packs"
for pk in "$U"/.git/objects/pack/*.pack; do
  [ -f "$pk" ] || continue
  mv "$pk" "${pk%.pack}.idx" "$W/unread-packs/" 2>/dev/null
  git -C "$U" unpack-objects -q < "$W/unread-packs/${pk##*/}"
done
rm -f "$U/.git/objects/${ub:0:2}/${ub:2}"
git -C "$U" cat-file -e "$ub" 2>/dev/null && bad "setup: the frozen blob is still readable (the unread case tests nothing)" || ok
err=$(cd "$U" && bash "$REC" frozen-check origin/main claude/u 2>&1 </dev/null; echo "rc=$?")
case $err in *rc=3) ok ;; *) bad "an unreadable frozen-history candidate fails closed (exit 3), never passes as absent: $err" ;; esac
has "UNVERIFIED" "$err" "the unread refusal says UNVERIFIED"

echo "records: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
