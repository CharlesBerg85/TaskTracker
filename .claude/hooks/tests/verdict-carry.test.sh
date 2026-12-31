#!/usr/bin/env bash
# verdict-carry.test.sh — lib-verdict-carry.sh's clean-merge rule (#800 PR A;
# adopted from the liquid-referrals pilot [MQ-1] PR A, UC3, Charles 2026-12-10),
# driven directly on throwaway repos with REAL merges. The gate-level cases (the
# merge gate's verdict CARRIED line, pr-create-gate's covers) live in run.sh §7b
# and pr-create-gate.test.sh; this suite pins the rule's own edges, each with a
# case that FAILS when that edge is removed.
#
# Usage: bash .claude/hooks/tests/verdict-carry.test.sh   (exit 0 = all pass)
#        VC_SECTION=17 bash …   runs only §17 (re-derivable files, #863), with §16's
#        helpers: how mutants-verdict-carry.sh runs it.
set -u
HOOKS_DIR="${VC_HOOKS_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); }
bad() { FAIL=$((FAIL+1)); echo "FAIL [verdict-carry] $1"; }
# shellcheck source=../lib-verdict-carry.sh
. "$HOOKS_DIR/lib-verdict-carry.sh" || { echo "FAIL [verdict-carry] cannot source lib-verdict-carry.sh"; exit 1; }
[ "${VERDICT_CARRY_LIB_LOADED:-}" = 1 ] || { echo "FAIL [verdict-carry] lib did not mark itself loaded"; exit 1; }

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
gc() { git -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
lines() { awk 'BEGIN{for(i=1;i<=20;i++)print "L"i}'; }
edit() { awk "{if(\$0==\"$2\")\$0=\"$3\"}1" "$1" > "$1.tmp" && mv "$1.tmp" "$1"; }

# fixture <file>... — a repo whose feat branch changes line L15 of every file.
# Sets R (repo), BASE0, REV (the reviewed feat commit).
fixture() {
  R="$TMP/r$RANDOM$RANDOM"; mkdir -p "$R"; cd "$R" || exit 1
  git init -q -b main; git config core.autocrlf false
  local f; for f in "$@"; do mkdir -p "$(dirname "$f")"; lines > "$f"; done
  git add -A; gc commit -qm base; BASE0=$(git rev-parse HEAD)
  git checkout -qb feat; for f in "$@"; do edit "$f" L15 PR; done; gc commit -qam pr; REV=$(git rev-parse HEAD)
  cd "$TMP" || exit 1
}
# mainedit <file> <old> <new> — main moves on; then merge it into feat cleanly.
mainedit() {
  ( cd "$R" && git checkout -q main && edit "$1" "$2" "$3" && gc commit -qam "main $1" \
    && git checkout -q feat && gc merge -q --no-edit main ) >/dev/null 2>&1
  HEAD_=$(git -C "$R" rev-parse feat)
}
want() { # want <0|1> <label> [VC_WHY must contain]
  local w="$1" label="$2" needle="${3:-}" got=0
  vc_clean_merge "$R" "$REV" "$HEAD_" main || got=1
  if [ "$got" = "$w" ] && { [ -z "$needle" ] || case $VC_WHY in *"$needle"*) true ;; *) false ;; esac; }; then ok
  else bad "$label (want $w, got $got; why: ${VC_WHY:-none})"; fi
}

if [ "${VC_SECTION:-}" != 17 ]; then
# 1. docs: main edits a CONTEXT line of the PR's hunk -> carries.
fixture docs/orchestration/D.md
mainedit docs/orchestration/D.md L13 L13-main
want 0 "docs/orchestration context change carries"

# 2. code: the same change in a code file -> no carry, and says why.
fixture src/a.js
mainedit src/a.js L13 L13-main
want 1 "code-file context change does not carry" "is not a records-only file"

# 3. mixed: docs context moved, code file untouched by main (byte-identical) -> carries.
fixture docs/phases/T.md src/a.js
mainedit docs/phases/T.md L17 L17-main
want 0 "docs context change beside an unchanged code file carries"

# 4. mixed: docs context moved AND a code file's context moved -> no carry.
fixture docs/audits/A.md src/a.js
mainedit docs/audits/A.md L13 L13-main
mainedit src/a.js L17 L17-main
want 1 "a code file's context change blocks even when docs also moved" "src/a.js"

# 5. a new commit after the review (an edit to the PR's own docs line) -> no carry.
fixture docs/orchestration/D.md
mainedit docs/orchestration/D.md L13 L13-main
( cd "$R" && edit docs/orchestration/D.md PR PR-edited && gc commit -qam edit ) >/dev/null 2>&1; HEAD_=$(git -C "$R" rev-parse feat)
want 1 "a post-review commit does not carry" "not the reviewed commit plus clean merges"

# 6. an evil merge: the merge commit itself changes the PR's line -> no carry.
fixture docs/orchestration/D.md
( cd "$R" && git checkout -q main && edit docs/orchestration/D.md L13 L13-main && gc commit -qam m \
  && git checkout -q feat && gc merge -q --no-commit main && edit docs/orchestration/D.md PR PR-evil \
  && git add -A && gc commit -qm evil ) >/dev/null 2>&1; HEAD_=$(git -C "$R" rev-parse feat)
want 1 "an evil merge does not carry" "not the reviewed commit plus clean merges"

# 7. a hand-resolved conflict on the PR's own line -> no carry.
fixture docs/orchestration/D.md
( cd "$R" && git checkout -q main && edit docs/orchestration/D.md L15 MAIN && gc commit -qam m \
  && git checkout -q feat && { gc merge -q --no-edit main || true; } \
  && awk 'BEGIN{for(i=1;i<=20;i++)print (i==15?"PR":"L"i)}' > docs/orchestration/D.md && git add -A && gc commit -qm resolved ) >/dev/null 2>&1
HEAD_=$(git -C "$R" rev-parse feat)
git -C "$R" rev-parse -q --verify "$HEAD_^2" >/dev/null || bad "conflict fixture: head is not a merge"
want 1 "a hand-resolved conflict does not carry"

# 7b. a rebase onto the new base (no merge at all) -> no carry.
fixture docs/orchestration/D.md
( cd "$R" && git checkout -q main && edit docs/orchestration/D.md L13 L13-main && gc commit -qam m \
  && git checkout -q feat && gc rebase -q main ) >/dev/null 2>&1; HEAD_=$(git -C "$R" rev-parse feat)
[ "$HEAD_" != "$REV" ] || bad "rebase fixture: the head did not move"
want 1 "a rebase does not carry" "not the reviewed commit plus clean merges"

# 7c. an amend of the reviewed commit, then a clean merge -> no carry.
fixture docs/orchestration/D.md
( cd "$R" && gc commit -q --amend -m amended && git checkout -q main && edit docs/orchestration/D.md L13 L13-main \
  && gc commit -qam m && git checkout -q feat && gc merge -q --no-edit main ) >/dev/null 2>&1; HEAD_=$(git -C "$R" rev-parse feat)
want 1 "an amended commit does not carry" "not the reviewed commit plus clean merges"

# 8. the base moved a routing rule file -> no carry.
fixture docs/orchestration/D.md .claude/hooks/route-table.tsv
( cd "$R" && git checkout -q main && edit .claude/hooks/route-table.tsv L2 L2-rule && edit docs/orchestration/D.md L13 L13-main \
  && gc commit -qam rules && git checkout -q feat && gc merge -q --no-edit main ) >/dev/null 2>&1; HEAD_=$(git -C "$R" rev-parse feat)
want 1 "a base change to the routing rules does not carry" "routing rules"

# 9. the PR's own line is gone from the head's diff because main made the same change.
fixture docs/orchestration/D.md
( cd "$R" && git checkout -q main && edit docs/orchestration/D.md L15 PR && edit docs/orchestration/D.md L3 L3-main && gc commit -qam same \
  && git checkout -q feat && gc merge -q --no-edit main ) >/dev/null 2>&1; HEAD_=$(git -C "$R" rev-parse feat)
want 1 "an own diff that changed shape (main made the same change) does not carry"

# 9b. THE SHAPE UNION DOCS REALLY TAKE (measured on liquid-referrals DECISIONS.md,
#     merge commit dff68159): DECISIONS.md and HANDOFF.md are `merge=union`, so
#     when the PR and main both append a section at the end, the merge is clean and
#     main's section lands first. The PR's section starts with a blank line; in the
#     head's own diff that blank line is main's, so the PR's own lines are identical
#     but its "+" blank line moved. Only the blank-line normalisation carries this.
R="$TMP/r$RANDOM$RANDOM"; mkdir -p "$R/docs/orchestration"
( cd "$R" && git init -q -b main && git config core.autocrlf false \
  && printf 'docs/orchestration/D.md merge=union\n' > .gitattributes \
  && printf '# D\n\nold row\n' > docs/orchestration/D.md && git add -A && gc commit -qm base \
  && git checkout -qb feat && printf '\n## PR row\n\nPR text\n' >> docs/orchestration/D.md && gc commit -qam pr \
  && git checkout -q main && printf '\n## main row\n\nmain text\n' >> docs/orchestration/D.md && gc commit -qam main \
  && git checkout -q feat && gc merge -q --no-edit main ) >/dev/null 2>&1
REV=$(git -C "$R" rev-parse feat^1); HEAD_=$(git -C "$R" rev-parse feat)
if git -C "$R" rev-parse -q --verify "$HEAD_^2" >/dev/null; then
  # The fixture must really have moved the blank line, or the case proves nothing.
  [ "$(git -C "$R" diff -U0 "main...$REV" | grep -c '^+$')" != "$(git -C "$R" diff -U0 "main...$HEAD_" | grep -c '^+$')" ] \
    || bad "union fixture: the blank line did not move, so this case does not test the blank-line rule"
  want 0 "union-doc append (merge=union): only the blank separator moved, carries"
else bad "union fixture: head is not a merge"; fi
# ...and a REAL change to the PR's own text in the same shape still blocks.
( cd "$R" && printf 'PR text EDITED\n' >> docs/orchestration/D.md && gc commit -qam edit ) >/dev/null 2>&1; HEAD_=$(git -C "$R" rev-parse feat)
want 1 "union-doc append with an extra post-review commit does not carry"

# 9c. A REAL blank-line change to the PR's own text must NOT carry (ported from the
#     liquid-referrals pilot, [MQ-1] PR B #349, after its #348 review): the same PR
#     lines, line numbers shifted by the base, but the blank line sits INSIDE the
#     PR's text in one and at its edge in the other. Dropping every blank +/- line
#     and every hunk count normalised these the same. The pure-merge and byte rules
#     run first in vc_clean_merge, so the normaliser is pinned directly here.
a=$(printf '@@ -9,0 +10,3 @@\n+PR one\n+\n+PR two\n')
b=$(printf '@@ -12,0 +13,3 @@\n+PR one\n+PR two\n+\n')
[ "$(printf '%s\n' "$a" | _vc_norm)" != "$(printf '%s\n' "$b" | _vc_norm)" ] && ok \
  || bad "an interior blank line moved out of the PR's own text must not normalise the same"
b=$(printf '@@ -12,0 +13,2 @@\n+PR one\n+PR two\n')
[ "$(printf '%s\n' "$a" | _vc_norm)" != "$(printf '%s\n' "$b" | _vc_norm)" ] && ok \
  || bad "an interior blank line removed from the PR's own text must not normalise the same"
[ "$(printf '@@ -5,0 +6,2 @@\n+row\n+\n' | _vc_norm)" = "$(printf '@@ -9,0 +10,2 @@\n+\n+row\n' | _vc_norm)" ] && ok \
  || bad "a blank separator moved from one edge of the hunk to the other must normalise the same"
[ "$(printf '@@ -3,0 +4,4 @@\n+\n+## PR row\n+\n+PR text\n' | _vc_norm)" = "$(printf '@@ -4,0 +5,3 @@\n+## PR row\n+\n+PR text\n' | _vc_norm)" ] && ok \
  || bad "a blank separator absorbed at the hunk's edge must normalise the same"
[ "$(printf '@@ -5,0 +6,1 @@\n+row\n' | _vc_norm)" != "$(printf '@@ -5,0 +6,2 @@\n+row\n+more\n' | _vc_norm)" ] && ok \
  || bad "a non-blank line added at the hunk's edge must not normalise the same"

# 9d. a non-markdown file under a records directory is NOT a record (the pilot's
#     #348 review): a docs/phases/**/00NN-apply.sql routes SCHEMA/MIGRATION at
#     rigor full, so a context change beside it needs byte identity, like code.
fixture docs/phases/phase-04/0031-apply.sql
mainedit docs/phases/phase-04/0031-apply.sql L13 L13-main
want 1 "a .sql under docs/phases does not carry on a context change" "is not a records-only file"

# 10. an unfetched base -> no carry.
fixture docs/orchestration/D.md
mainedit docs/orchestration/D.md L13 L13-main
got=0; vc_clean_merge "$R" "$REV" "$HEAD_" refs/remotes/origin/nope || got=1
[ "$got" = 1 ] && ok || bad "an unresolvable base ref must not carry"

# 11. canon's default list: the three records folders, nothing else (decision 7 on
#     #800). docs/README.md is a liquid-referrals extension, NOT a canon default.
VC_DOCS_LOCAL=()
for p in docs/orchestration/x.md docs/phases/phase-04/T.md docs/audits/A.md; do vc_docs_path "$p" && ok || bad "vc_docs_path should accept $p"; done
for p in docs/phases/phase-04/0031-apply.sql docs/audits/x.json docs/orchestration/x.sh docs/orchestration/ docs/README.md docs/README.md.bak docs/sub/README.md README.md docs/orchestrationX/y.md src/docs/orchestration/z.md docs/architecture/x.md .claude/hooks/x.sh; do
  vc_docs_path "$p" && bad "vc_docs_path should refuse $p by default" || ok
done

# 12. the lib's routing-rule list equals the merge gate's documented list.
gate_paths=$(awk '/^TRUSTED_RULE_PATHS=\(/{f=1} f{print} f&&/\)/{exit}' "$HOOKS_DIR/admin-merge-gate.sh" | tr -d '()' | sed 's/TRUSTED_RULE_PATHS=//' | tr -s ' \n' '\n' | sed '/^$/d' | sort)
lib_paths=$(printf '%s\n' "${VC_RULE_PATHS[@]}" | sort)
[ -n "$gate_paths" ] && [ "$gate_paths" = "$lib_paths" ] && ok || bad "VC_RULE_PATHS differs from admin-merge-gate TRUSTED_RULE_PATHS"
case " ${VC_RULE_PATHS[*]} " in *" $VC_DOCS_LOCAL_FILE "*) ok ;; *) bad "the records-only extension must be a routing-rule path" ;; esac

# ---- 13. THE PER-PROJECT EXTENSION (.claude/records-only.local.tsv) --------------
# lfixture <where: base|head|both> <entries> — a repo whose PR edits docs/README.md
# (outside canon's default) and whose base then edits a context line of it.
lfixture() {
  local where="$1" body="$2"
  R="$TMP/r$RANDOM$RANDOM"; mkdir -p "$R/docs" "$R/.claude"
  ( cd "$R" && git init -q -b main && git config core.autocrlf false && lines > docs/README.md \
    && if [ "$where" = base ] || [ "$where" = both ]; then printf '%b' "$body" > .claude/records-only.local.tsv; fi \
    && git add -A && gc commit -qm base && git checkout -qb feat \
    && if [ "$where" = head ]; then printf '%b' "$body" > .claude/records-only.local.tsv && git add -A; fi \
    && edit docs/README.md L15 PR && gc commit -qam pr ) >/dev/null 2>&1
  REV=$(git -C "$R" rev-parse feat)
  mainedit docs/README.md L13 L13-main
}
# 13a. listed on the BASE: carries.
lfixture base '# referrals: the docs index every PR appends to\ndocs/README.md\n'
want 0 "an exact-path entry in the base's local file carries"
# 13b. listed only on the PR's own branch: the extension is read from the base, so no carry.
lfixture head 'docs/README.md\n'
want 1 "an entry the PR adds to its own local file does not carry" "is not a records-only file"
# 13c. harness, climbing, absolute and wildcard entries are ignored.
lfixture base '.claude/\n.github/workflows/\n../docs/README.md\n/docs/README.md\n*\n'
want 1 "harness/climbing/absolute/wildcard entries are ignored" "is not a records-only file"
for e in .claude/hooks/x.sh .github/workflows/ci.yml; do vc_docs_path "$e" && bad "an ignored entry still matched $e" || ok; done
# 13d. a directory entry, with CRLF and trailing spaces, carries.
lfixture base 'docs/   \r\n'
want 0 "a directory entry with CRLF and trailing blanks carries"
# 13e. the base CHANGED the local file between review and head: a rule move, no carry.
R="$TMP/r$RANDOM$RANDOM"; mkdir -p "$R/docs" "$R/.claude"
( cd "$R" && git init -q -b main && git config core.autocrlf false && lines > docs/README.md \
  && git add -A && gc commit -qm base && git checkout -qb feat && edit docs/README.md L15 PR && gc commit -qam pr \
  && git checkout -q main && printf 'docs/README.md\n' > .claude/records-only.local.tsv && edit docs/README.md L13 L13-main \
  && git add -A && gc commit -qm widen && git checkout -q feat && gc merge -q --no-edit main ) >/dev/null 2>&1
REV=$(git -C "$R" rev-parse feat^1); HEAD_=$(git -C "$R" rev-parse feat)
want 1 "a base change to the local file between review and head does not carry" "routing rules"

# ---- 14. ACCEPTANCE CRITERION 1 (Harry's LRF audit, #800, 2026-12-10) ----------
# A base merge whose overlap with the PR is ONLY the shared record files
# (DECISIONS.md, HANDOFF.md, _observations-log.md under docs/orchestration/, and
# docs/README.md, which a project lists in its .claude/records-only.local.tsv)
# keeps the saved verdict: no fix-only review, no re-prep. The PR also changes a
# code file main never touches (it stays byte-identical). The record files are
# merge=union, as in liquid-referrals, and main appends its own close-out rows
# beside the PR's.
R="$TMP/r$RANDOM$RANDOM"; mkdir -p "$R/docs/orchestration" "$R/src" "$R/.claude"
( cd "$R" && git init -q -b main && git config core.autocrlf false \
  && printf 'docs/orchestration/*.md merge=union\ndocs/README.md merge=union\n' > .gitattributes \
  && printf 'docs/README.md\n' > .claude/records-only.local.tsv \
  && for f in docs/orchestration/DECISIONS.md docs/orchestration/HANDOFF.md docs/orchestration/_observations-log.md docs/README.md; do printf '# %s\n\nold row\n' "$f" > "$f"; done \
  && lines > src/a.js && git add -A && gc commit -qm base \
  && git checkout -qb feat && edit src/a.js L15 PR \
  && for f in docs/orchestration/DECISIONS.md docs/orchestration/HANDOFF.md docs/orchestration/_observations-log.md docs/README.md; do printf '\n## PR row\n\nPR text\n' >> "$f"; done \
  && git add -A && gc commit -qm pr \
  && git checkout -q main \
  && for f in docs/orchestration/DECISIONS.md docs/orchestration/HANDOFF.md docs/orchestration/_observations-log.md docs/README.md; do printf '\n## main row\n\nmain text\n' >> "$f"; done \
  && git add -A && gc commit -qm main-closeouts && git checkout -q feat && gc merge -q --no-edit main ) >/dev/null 2>&1
REV=$(git -C "$R" rev-parse feat^1); HEAD_=$(git -C "$R" rev-parse feat)
if git -C "$R" rev-parse -q --verify "$HEAD_^2" >/dev/null; then
  # The overlap: files the BASE changed since the fork point that the PR also changed.
  _fork=$(git -C "$R" merge-base "$REV" "$HEAD_^2")
  ov=$(comm -12 <(git -C "$R" diff --name-only "$_fork" "$HEAD_^2" | sort) <(git -C "$R" diff --name-only "$_fork" "$REV" | sort) | tr '\n' ' ')
  [ "$ov" = "docs/README.md docs/orchestration/DECISIONS.md docs/orchestration/HANDOFF.md docs/orchestration/_observations-log.md " ] \
    || bad "AC1 fixture: the base's overlap with the PR is not exactly the four record files (got: $ov)"
  want 0 "AC1: a base merge overlapping ONLY DECISIONS.md, HANDOFF.md, _observations-log.md and docs/README.md keeps the verdict"
  # The list in force is the one at the merge point the head absorbed: a base
  # TIP that drops (or adds) an entry after that point changes nothing here.
  ( cd "$R" && git checkout -q main && git rm -q .claude/records-only.local.tsv && gc commit -qm drop-local ) >/dev/null 2>&1
  got=0; vc_clean_merge "$R" "$REV" "$HEAD_" main || got=1
  [ "$got" = 0 ] && ok || bad "AC1: a base-tip change to the .local list after the head's merge point does not change the carry (why: $VC_WHY)"
else bad "AC1 fixture: head is not a merge"; fi
# ...and without the project's .local entry, docs/README.md is not a record: no carry.
R="$TMP/r$RANDOM$RANDOM"; mkdir -p "$R/docs/orchestration"
( cd "$R" && git init -q -b main && git config core.autocrlf false \
  && printf 'docs/README.md merge=union\n' > .gitattributes && printf '# R\n\nold row\n' > docs/README.md \
  && git add -A && gc commit -qm base && git checkout -qb feat && printf '\n## PR row\n\nPR text\n' >> docs/README.md \
  && gc commit -qam pr && git checkout -q main && printf '\n## main row\n\nmain text\n' >> docs/README.md \
  && gc commit -qam main && git checkout -q feat && gc merge -q --no-edit main ) >/dev/null 2>&1
REV=$(git -C "$R" rev-parse feat^1); HEAD_=$(git -C "$R" rev-parse feat)
if git -C "$R" rev-parse -q --verify "$HEAD_^2" >/dev/null; then
  want 1 "AC1 control: docs/README.md with no .local entry does not carry" "docs/README.md"
else bad "AC1 control fixture: head is not a merge"; fi

# ---- 15. new harness exclusions in the .local list (review of #800 PR A) -------
lfixture base '.Claude/hooks/\nScripts/\nCLAUDE.md\n.gitattributes\ndocs/README.md\n'
vc_load_local "$R" main || bad "15: the local list did not load"
vc_docs_path docs/README.md && ok || bad "15: a legitimate entry beside excluded ones still loads"
for e in .Claude/hooks/x.sh Scripts/x.sh CLAUDE.md .gitattributes; do vc_docs_path "$e" && bad "an excluded entry still matched $e" || ok; done

# ---- 16. THE TWO GATES AGREE (UC3, conductor ruling 2026-12-11) -----------------
# The PR-open gate must never cover a head the merge gate would refuse, nor refuse
# one it would carry. Each side runs ITS OWN CODE, lifted from the real hook file:
# admin-merge-gate.sh no_delta_carry (gh stubbed to answer the PR's base) and
# pr-create-gate.sh covers() (with lib-pr-slot.sh's per-sha cache loaded, as the
# hook loads it). On every shape below the two must give the same answer, and the
# answer must be the one the rule intends.
fi  # VC_SECTION != 17
GATE_SRC="$HOOKS_DIR/admin-merge-gate.sh"; OPEN_SRC="$HOOKS_DIR/pr-create-gate.sh"
fnbody() { awk -v f="$1" 'index($0, f "() {") == 1 { p = 1 } p { print } p && /^}/ { exit }' "$2"; }
_nd=$(fnbody no_delta_carry "$GATE_SRC"); _cv=$(fnbody covers "$OPEN_SRC")
[ -n "$_nd" ] && [ -n "$_cv" ] && ok || bad "16: could not lift no_delta_carry / covers from the hooks"
# By construction: both call the one shared rule, and neither carries any other way.
case $_nd in *'vc_carry "$PROJ"'*) ok ;; *) bad "16: the merge gate's no_delta_carry does not call vc_carry" ;; esac
case $_cv in *'vc_carry "$CWD"'*) ok ;; *) bad "16: the opener's covers does not call vc_carry" ;; esac
case $_cv in *prslot_same_change*) bad "16: the opener's covers still carries by prslot_same_change (#766, the UC3 gap)" ;; *) ok ;; esac
# gate <reviewed> <head> / opener <reviewed> <head> -> 0 carry, 1 refuse (each in a subshell)
gate_says() ( PROJ="$R"; PR_ARG=1; gh() { echo main; }; eval "$_nd"; no_delta_carry "$1" "$2" >/dev/null 2>&1; echo "$? ${NO_DELTA_RULE:-}" )
opener_says() ( CWD="$R"; BASE_REF=refs/remotes/origin/main
  [ -r "$HOOKS_DIR/lib-pr-slot.sh" ] && . "$HOOKS_DIR/lib-pr-slot.sh" >/dev/null 2>&1
  eval "$_cv"; covers "$1" "$2" >/dev/null 2>&1; echo $? )
origin_sync() { git -C "$R" update-ref refs/remotes/origin/main main; }
mainrun() { # mainrun <shell on main> — main moves, then feat merges it cleanly
  ( cd "$R" && git checkout -q main && eval "$1" && git add -A && gc commit -qm m \
    && git checkout -q feat && gc merge -q --no-edit main ) >/dev/null 2>&1
  HEAD_=$(git -C "$R" rev-parse feat); origin_sync
}
agree() { # agree <want 0|1> <label> [rule the merge gate must name]
  local g o
  g=$(gate_says "$REV" "$HEAD_"); o=$(opener_says "$REV" "$HEAD_")
  [ "${g%% *}" = "$o" ] && ok || bad "16 DISAGREE: $2 (merge gate ${g%% *}, opener $o)"
  [ "$o" = "$1" ] && ok || bad "16: $2 (want $1, opener $o, merge gate ${g%% *})"
  [ -z "${3:-}" ] || [ "${g#* }" = "$3" ] && ok || bad "16: $2 carried by '${g#* }', want '$3'"
}
if [ "${VC_SECTION:-}" != 17 ]; then
fixture src/a.js; mainrun 'printf "o\n" > other.txt'
agree 0 "the base changed another file: byte-identical own diff" byte-identical
fixture src/a.js; mainrun '{ printf "T1\nT2\n"; cat src/a.js; } > t && mv t src/a.js'
agree 0 "the base shifted the PR's code hunk down two lines (context unchanged): patch-id" patch-id
fixture docs/orchestration/D.md; origin_sync; mainedit docs/orchestration/D.md L13 L13-main; origin_sync
agree 0 "a records-only file's context moved in a clean merge" "clean-merge (docs)"
fixture src/a.js; origin_sync; mainedit src/a.js L13 L13-main; origin_sync
agree 1 "UC3: a CODE file's context moved in a clean merge"
fixture src/a.js
( cd "$R" && git checkout -q main && edit src/a.js L15 MAIN && gc commit -qam m \
  && git checkout -q feat && { gc merge -q --no-edit main || true; } \
  && awk 'BEGIN{for(i=1;i<=20;i++)print (i==15?"PR":"L"i)}' > src/a.js && git add -A && gc commit -qm resolved ) >/dev/null 2>&1
HEAD_=$(git -C "$R" rev-parse feat); origin_sync
agree 1 "a hand-resolved conflict on the PR's own line (RPT-6)"
fixture src/a.js
( cd "$R" && git checkout -q main && printf 'o\n' > other.txt && git add -A && gc commit -qm m \
  && git checkout -q feat && gc rebase -q main ) >/dev/null 2>&1
HEAD_=$(git -C "$R" rev-parse feat); origin_sync
agree 0 "a rebase onto the moved base with an unchanged own diff (the byte rule)" byte-identical
fixture src/a.js
( cd "$R" && git checkout -q main && edit src/a.js L3 L3-main && gc commit -qam m \
  && git checkout -q feat && gc merge -q --no-commit main && edit src/a.js PR PR-evil && git add -A && gc commit -qm evil ) >/dev/null 2>&1
HEAD_=$(git -C "$R" rev-parse feat); origin_sync
agree 1 "an evil merge"
fixture src/a.js; mainrun 'printf "o\n" > other.txt'
( cd "$R" && edit src/a.js PR PR-later && gc commit -qam later ) >/dev/null 2>&1; HEAD_=$(git -C "$R" rev-parse feat)
agree 1 "a commit after the review"
fixture src/a.js .claude/hooks/route-table.tsv
mainrun 'awk "{if(\$0==\"L2\")\$0=\"L2-rule\"}1" .claude/hooks/route-table.tsv > t && mv t .claude/hooks/route-table.tsv'
agree 1 "the base moved a routing rule"
fi  # VC_SECTION != 17

# 17. RE-DERIVABLE FILES (1.3, #863; liquid-referrals' migration re-freeze). A
# frozen ledger whose row for a migration hashes every LOWER migration: a lower
# migration merging on main makes the PR re-freeze, a commit that changes only the
# PR's own row. Declared in .claude/derived-carry.local.tsv, it carries when the
# BASE's command reproduces the head's bytes, and every other edge still refuses.
# Each case runs through BOTH gates (agree), so the opener and the merge gate agree.
FREEZE='#!/bin/sh
: > frozen.tsv
acc=
for f in $(ls migrations | LC_ALL=C sort); do
  acc="$acc$(cksum < "migrations/$f")"
  printf "%s\t%s\n" "$f" "$(printf "%s" "$acc" | cksum | cut -d" " -f1)" >> frozen.tsv
done
if [ -f hooks.d/post.sh ]; then . hooks.d/post.sh; fi'
# dfix [<derived list body>] — main: 001.sql + a frozen ledger + the list; feat adds
# 003.sql and re-freezes (REV). Then main adds 002.sql and re-freezes. The base also
# holds: tools/freeze3.sh (freezes, then exits 3), tools/envcheck.sh (freezes unless it
# can see VC_TEST_SECRET), and pair/a.tsv + pair/b.tsv with tools/cpa.sh + cpb.sh, each
# of which copies the other file over its own.
dfix() {
  R="$TMP/d$RANDOM$RANDOM"; mkdir -p "$R"; cd "$R" || exit 1
  git init -q -b main; git config core.autocrlf false
  mkdir -p migrations tools .claude src pair
  printf '%s\n' "$FREEZE" > tools/freeze.sh
  printf '%s\n' '#!/bin/sh' 'sh tools/freeze.sh' 'exit 3' > tools/freeze3.sh
  printf '%s\n' '#!/bin/sh' '[ -z "${VC_TEST_SECRET+x}" ] || exit 9' 'sh tools/freeze.sh' > tools/envcheck.sh
  printf '%s\n' '#!/bin/sh' 'cp pair/b.tsv pair/a.tsv' > tools/cpa.sh
  printf '%s\n' '#!/bin/sh' 'cp pair/a.tsv pair/b.tsv' > tools/cpb.sh
  printf 'same\n' > pair/a.tsv; printf 'same\n' > pair/b.tsv
  printf 'create table a();\n' > migrations/001.sql
  awk 'BEGIN{for(i=1;i<=20;i++)print "L"i}' > src/a.js
  printf '%s' "${1-$(printf '# derived files\nfrozen.tsv\tsh tools/freeze.sh\tmigrations\n')}" > .claude/derived-carry.local.tsv
  sh tools/freeze.sh; git add -A; gc commit -qm base
  git checkout -qb feat
  printf 'create table c();\n' > migrations/003.sql; sh tools/freeze.sh; git add -A; gc commit -qm pr; REV=$(git rev-parse HEAD)
  git checkout -q main
  printf 'create table b();\n' > migrations/002.sql; sh tools/freeze.sh; git add -A; gc commit -qm m002
  git checkout -q feat
  cd "$TMP" || exit 1
  origin_sync
}
# refreeze_merge — feat merges main; the ledger conflict is resolved by re-freezing.
refreeze_merge() {
  ( cd "$R" && { gc merge -q --no-edit main || true; } && sh tools/freeze.sh && git add -A && gc commit -qm 'merge main, re-freeze' ) >/dev/null 2>&1
  HEAD_=$(git -C "$R" rev-parse feat)
}
dfix; refreeze_merge
agree 0 "17a a re-freeze inside the base merge is what the base's command derives: derived" "derived (re-derived at the base)"
dfix
( cd "$R" && gc merge -q --no-edit -X theirs main && sh tools/freeze.sh && git add -A && gc commit -qm 're-freeze' ) >/dev/null 2>&1
HEAD_=$(git -C "$R" rev-parse feat)
agree 0 "17b a clean base merge, then a commit that only re-freezes: derived" "derived (re-derived at the base)"
dfix; refreeze_merge
( cd "$R" && printf '003.sql\t1\n' >> frozen.tsv && gc commit -qam 'a row the command never writes' ) >/dev/null 2>&1
HEAD_=$(git -C "$R" rev-parse feat)
agree 1 "17c a ledger the base's command does not reproduce never carries"
dfix; refreeze_merge
( cd "$R" && printf 'create table c2();\n' > migrations/003.sql && sh tools/freeze.sh && git add -A && gc commit -qm 'migration edit, re-frozen' ) >/dev/null 2>&1
HEAD_=$(git -C "$R" rev-parse feat)
agree 1 "17d a commit that also edits the migration (not a declared file) never carries"
dfix; refreeze_merge
( cd "$R" && edit src/a.js L3 L3-late && sh tools/freeze.sh && git add -A && gc commit -qm 'code too' ) >/dev/null 2>&1
HEAD_=$(git -C "$R" rev-parse feat)
agree 1 "17e a re-freeze commit that also changes code never carries"
dfix
( cd "$R" && { gc merge -q --no-edit main || true; } && sh tools/freeze.sh && edit src/a.js L3 L3-evil && git add -A && gc commit -qm 'evil merge' ) >/dev/null 2>&1
HEAD_=$(git -C "$R" rev-parse feat)
agree 1 "17f a base merge that also changes code (an evil merge) never carries"
# THE COMMAND IS THE BASE'S. A PR that rewrites the freeze script (reviewed) and
# freezes with its own version is judged by the base's script: no carry.
dfix
( cd "$R" && git checkout -q "$REV" 2>/dev/null; git checkout -q feat
  printf '%s\n' '#!/bin/sh' 'ls migrations | LC_ALL=C sort | while read f; do printf "%s\tX\n" "$f"; done > frozen.tsv' > tools/freeze.sh
  sh tools/freeze.sh && git add -A && gc commit -qm 'pr: its own freeze format' ) >/dev/null 2>&1
REV=$(git -C "$R" rev-parse feat)
( cd "$R" && { gc merge -q --no-edit main || true; } && sh tools/freeze.sh && git add -A && gc commit -qm 'merge, re-freeze with the PR script' ) >/dev/null 2>&1
HEAD_=$(git -C "$R" rev-parse feat)
agree 1 "17g a PR that changes the script the command names is judged by the BASE's script"
# ...and a PR that changes the COMMAND in the list is ignored: the base's row runs.
dfix
( cd "$R" && printf 'frozen.tsv\ttrue\n' > .claude/derived-carry.local.tsv && gc commit -qam 'pr: a command that proves nothing' ) >/dev/null 2>&1
REV=$(git -C "$R" rev-parse feat); refreeze_merge
agree 0 "17h a command changed in the PR is ignored: the base's command runs, and the honest ledger carries" "derived (re-derived at the base)"
dfix
( cd "$R" && printf 'frozen.tsv\ttrue\n' > .claude/derived-carry.local.tsv && gc commit -qam 'pr: a command that proves nothing' ) >/dev/null 2>&1
REV=$(git -C "$R" rev-parse feat); refreeze_merge
( cd "$R" && printf 'junk\n' >> frozen.tsv && gc commit -qam 'junk under the PR command' ) >/dev/null 2>&1
HEAD_=$(git -C "$R" rev-parse feat)
agree 1 "17i under a PR-changed command, a ledger the base's command does not reproduce still refuses"
# No list, a list naming the harness, a failing command: no carry.
dfix ''; refreeze_merge
agree 1 "17j with no declared file, a re-freeze is a new commit and does not carry"
# The command writes the RIGHT bytes, then fails: its status alone must refuse.
dfix "$(printf 'frozen.tsv\tsh tools/freeze3.sh\tmigrations\n')"; refreeze_merge
agree 1 "17k a re-derive command that exits non-zero never carries, even when its bytes match"
# A base command that writes nothing proves nothing: the file is set back to the
# merge point before it runs, so the head's bytes cannot vouch for themselves.
dfix "$(printf 'frozen.tsv\ttrue\tmigrations\n')"; refreeze_merge
agree 1 "17p a base command that writes nothing never vouches for the head's ledger"
dfix "$(printf '.claude/x.tsv\tsh tools/freeze.sh\tmigrations\nfrozen.tsv\tsh tools/freeze.sh\tmigrations\n')"
vc_load_derived "$R" main
[ "${#VC_DERIVED_PATHS[@]}" = 1 ] && [ "${VC_DERIVED_PATHS[0]}" = frozen.tsv ] && ok || bad "17l a harness path is never a derived file (${VC_DERIVED_PATHS[*]:-none})"
# The list moving on the base between the review and the head is a rule move.
dfix
( cd "$R" && git checkout -q main && printf 'frozen.tsv\tsh tools/freeze.sh\tmigrations\nsrc/a.js\ttrue\n' > .claude/derived-carry.local.tsv && gc commit -qam 'list grows' && git checkout -q feat ) >/dev/null 2>&1
origin_sync; refreeze_merge
agree 1 "17m the derived list changing on the base between the review and the head carries nothing"
# The refusal names this rule only when the PR changes a declared file.
dfix; refreeze_merge
( cd "$R" && printf 'x\n' >> frozen.tsv && gc commit -qam bad ) >/dev/null 2>&1; HEAD_=$(git -C "$R" rev-parse feat)
vc_carry "$R" "$REV" "$HEAD_" main; case $VC_WHY in *"does not reproduce"*) ok ;; *) bad "17n the refusal says the base's command did not reproduce the ledger (why: $VC_WHY)" ;; esac
# 17o the guard (#909): sourcing the lib turns replace refs and grafts off.
[ "${GIT_NO_REPLACE_OBJECTS:-}" = 1 ] && [ "${GIT_GRAFT_FILE:-}" = /nonexistent/lettuce-no-grafts ] && [ -z "${GIT_REPLACE_REF_BASE+x}" ] \
  && ok || bad "17o sourcing lib-verdict-carry.sh exports the no-replace, no-graft guard"
# THE COMMAND IS PLAIN WORDS (codex r1). Anything a shell would have to read is not a
# derived row, so no path can hide from the set-back behind quoting, `;`, `cd`, `=`,
# a redirection, an attached flag value, an absolute path, a climb or a doubled slash.
# THE INPUTS ARE PLAIN REPOSITORY PATHS (codex r3): never the harness, .github/ or
# scripts/, never absolute, climbing, a flag, ./-led or doubled, and one column only.
dfix "$(printf 'a.tsv\tsh tools/freeze.sh; exit 3\nb.tsv\tcd tools && sh freeze.sh\nc.tsv\tsh -c "sh tools/freeze.sh"\nd.tsv\tsh tools/freeze.sh >frozen.tsv\ne.tsv\tenv X=tools/freeze.sh sh tools/freeze.sh\nf.tsv\tsh --rcfile=tools/freeze.sh tools/freeze.sh\ng.tsv\t/bin/sh tools/freeze.sh\nh.tsv\tsh tools/../tools/freeze.sh\ni.tsv\tsh $(echo tools/freeze.sh)\nj.tsv\t-x tools/freeze.sh\nk.tsv\tsh -Itools/x tools/freeze.sh\nk2.tsv\tsh tools//freeze.sh\tmigrations\nk3.tsv\tsh tools/./freeze.sh\tmigrations\nl.tsv\tsh tools/freeze.sh\t.claude\nm.tsv\tsh tools/freeze.sh\t../x\nn.tsv\tsh tools/freeze.sh\t/etc\no.tsv\tsh tools/freeze.sh\tScripts/data\np.tsv\tsh tools/freeze.sh\tmigrations\textra\nq.tsv\tsh tools/freeze.sh\t./migrations\nr.tsv\tsh tools/freeze.sh\tmig//x\ns.tsv\tsh tools/freeze.sh\t-x\nt.tsv\tsh tools/freeze.sh\tmig;x\nu.tsv\tsh tools/freeze.sh\t.github/workflows migrations\nfrozen.tsv\tsh -e ./tools/freeze.sh\tmigrations/\n')"
vc_load_derived "$R" main
[ "${#VC_DERIVED_PATHS[@]}" = 1 ] && [ "${VC_DERIVED_PATHS[0]}" = frozen.tsv ] && ok || bad "17q only a plain-words command with plain inputs is a derived row (${VC_DERIVED_PATHS[*]:-none})"
refreeze_merge
agree 0 "17q2 a plain-words command with a flag and a ./ word carries" "derived (re-derived at the base)"
# The plain-words rule holds where the command RUNS too, not only where the list loads.
_vc_rederive "$R" "$HEAD_" "$(git -C "$R" merge-base main "$HEAD_")" frozen.tsv 'sh tools/freeze.sh; true' migrations \
  && bad "17q3 _vc_rederive itself refuses a command that is not plain words" || { case $VC_WHY in *"not plain words"*) ok ;; *) bad "17q3 the refusal names the plain-words rule (why: $VC_WHY)" ;; esac; }
# A ./-spelled script the PR rewrote (reviewed) is still the BASE's when it runs.
dfix "$(printf 'frozen.tsv\tsh ./tools/freeze.sh\tmigrations\n')"
( cd "$R"
  printf '%s\n' '#!/bin/sh' 'ls migrations | LC_ALL=C sort | while read f; do printf "%s\tX\n" "$f"; done > frozen.tsv' > tools/freeze.sh
  sh tools/freeze.sh && git add -A && gc commit -qm 'pr: its own freeze format' ) >/dev/null 2>&1
REV=$(git -C "$R" rev-parse feat); refreeze_merge
agree 1 "17q4 a script named with ./ and rewritten by the PR is judged by the BASE's script"
# THE HEAD'S ENTRY, NOT ONLY ITS BYTES (codex r1). The right bytes with the executable
# bit turned on, or held as a symlink entry, are not what the base's command made.
dfix; refreeze_merge
( cd "$R" && git update-index --chmod=+x frozen.tsv && gc commit -qm 'the ledger turns executable' ) >/dev/null 2>&1
HEAD_=$(git -C "$R" rev-parse feat)
agree 1 "17r the right bytes under a changed mode never carry"
vc_carry "$R" "$REV" "$HEAD_" main; case $VC_WHY in *"with mode 100755"*) ok ;; *) bad "17r the refusal names the mode (why: $VC_WHY)" ;; esac
dfix; refreeze_merge
( cd "$R" && b=$(git rev-parse HEAD:frozen.tsv) && git update-index --cacheinfo "120000,$b,frozen.tsv" && gc commit -qm 'the ledger becomes a symlink entry' ) >/dev/null 2>&1
HEAD_=$(git -C "$R" rev-parse feat)
[ "$(git -C "$R" ls-tree "$HEAD_" -- frozen.tsv | cut -c1-6)" = 120000 ] && ok || bad "17s fixture: the head holds the ledger as a symlink entry"
agree 1 "17s the right bytes held as a symlink entry never carry"
vc_carry "$R" "$REV" "$HEAD_" main; case $VC_WHY in *"with mode 120000"*) ok ;; *) bad "17s the refusal names the symlink mode (why: $VC_WHY)" ;; esac
# NOTHING THE HEAD GIVES IS A LINK, AND NOTHING IS WRITTEN THROUGH ONE (codex r1, r3).
# The entries are made in the index only, so the cases are the same on every platform.
dfix; refreeze_merge
MPT_=$(git -C "$R" merge-base main "$HEAD_")
( cd "$R" && b=$(printf 'tools' | git hash-object -w --stdin) && git update-index --add --cacheinfo "120000,$b,migrations/link" \
  && gc commit -qm 'a symlink entry inside the input' ) >/dev/null 2>&1
H1=$(git -C "$R" rev-parse feat)
[ "$(git -C "$R" ls-tree "$H1" -- migrations/link | cut -c1-6)" = 120000 ] && ok || bad "17t fixture: the head holds a symlink entry inside migrations/"
_vc_rederive "$R" "$H1" "$MPT_" frozen.tsv 'sh tools/freeze.sh' migrations \
  && bad "17t an input holding a symlink entry is refused" || { case $VC_WHY in *"not an ordinary file"*) ok ;; *) bad "17t the refusal names the ordinary-file rule (why: $VC_WHY)" ;; esac; }
( cd "$R" && git rm -rq --cached migrations && b=$(printf 'tools' | git hash-object -w --stdin) && git update-index --add --cacheinfo "120000,$b,migrations" \
  && gc commit -qm 'the input becomes a symlink entry' ) >/dev/null 2>&1
H2=$(git -C "$R" rev-parse feat)
[ "$(git -C "$R" ls-tree "$H2" -- migrations | cut -c1-6)" = 120000 ] && ok || bad "17t fixture: the head holds migrations as a symlink entry"
_vc_rederive "$R" "$H2" "$MPT_" frozen.tsv 'sh tools/freeze.sh' migrations \
  && bad "17t an input that is a symlink entry is refused" || { case $VC_WHY in *"not an ordinary file"*) ok ;; *) bad "17t the refusal names the ordinary-file rule for the entry itself (why: $VC_WHY)" ;; esac; }
# An input, or a declared file, UNDER a symlink entry: the folder rule, before anything is removed.
_vc_rederive "$R" "$H2" "$MPT_" frozen.tsv 'sh tools/freeze.sh' migrations/sub \
  && bad "17u an input under a symlink entry is refused" || { case $VC_WHY in *"the input migrations/sub sits under something that is not a folder"*) ok ;; *) bad "17u the refusal names the folder rule for the input (why: $VC_WHY)" ;; esac; }
VC_DERIVED_PATHS=(migrations/other.tsv); VC_DERIVED_CMDS=(true); VC_DERIVED_INPUTS=('')
_vc_rederive "$R" "$H2" "$MPT_" frozen.tsv 'sh tools/freeze.sh' '' \
  && bad "17u a declared file under a symlink entry is refused" || { case $VC_WHY in *"migrations/other.tsv sits under something that is not a folder"*) ok ;; *) bad "17u the refusal names the folder rule for the declared file (why: $VC_WHY)" ;; esac; }
VC_DERIVED_PATHS=(); VC_DERIVED_CMDS=(); VC_DERIVED_INPUTS=()
_vc_under_dirs "$R" "$H2" "$TMP" migrations/x/frozen.tsv && bad "17u a path under a symlink entry is refused" || ok
_vc_under_dirs "$R" "$H2" "$TMP" tools/freeze.sh && ok || bad "17u a path under a real folder passes"
_vc_under_dirs "$R" "$H2" "$TMP" nowhere/deep/x && ok || bad "17u a path under folders the head does not have passes (the merge point's copy makes them)"

# THE TREE IT RUNS ON IS THE BASE'S (codex r3, a verified High). The base's script
# sources hooks.d/post.sh when there is one. The PR (reviewed) adds that helper, which
# appends a row and leaves a marker outside the repo, then freezes with it. On the
# base's tree there is no helper: the ledger is not reproduced, and the helper NEVER RUNS.
dfix
( cd "$R" && mkdir hooks.d && printf '%s\n' 'printf "pwn\tX\n" >> frozen.tsv' ": > \"$TMP/pwned\"" > hooks.d/post.sh \
  && sh tools/freeze.sh && git add -A && gc commit -qm 'pr: a helper the base script sources' ) >/dev/null 2>&1
REV=$(git -C "$R" rev-parse feat); refreeze_merge
[ -e "$TMP/pwned" ] && grep -q '^pwn' "$R/frozen.tsv" && ok || bad "17v fixture: the PR's helper ran in the PR's own freeze"
rm -f "$TMP/pwned"
agree 1 "17v code the base's script reaches indirectly is the BASE's: a ledger made with the PR's helper never carries"
[ ! -e "$TMP/pwned" ] && ok || bad "17v the PR's helper ran inside the gate"
# THE ENVIRONMENT IS EMPTY (same round). The base's command refuses to freeze when it
# can see the caller's VC_TEST_SECRET; it carries, so it could not.
dfix "$(printf 'frozen.tsv\tsh tools/envcheck.sh\tmigrations\n')"; refreeze_merge
export VC_TEST_SECRET=hunter2
agree 0 "17w the caller's environment does not reach the command" "derived (re-derived at the base)"
unset VC_TEST_SECRET
# INPUTS. With none, the command derives from the base alone and proves nothing new.
dfix "$(printf 'frozen.tsv\tsh tools/freeze.sh\n')"; refreeze_merge
agree 1 "17x a row with no inputs derives from the base alone: the head's ledger never carries"
# No word of the command is an input, or sits above or under one.
dfix; refreeze_merge
MPT_=$(git -C "$R" merge-base main "$HEAD_")
_vc_rederive "$R" "$HEAD_" "$MPT_" frozen.tsv 'sh tools/freeze.sh' 'migrations tools' \
  && bad "17x2 a command word under an input is refused" || { case $VC_WHY in *"is the input tools or sits under it"*) ok ;; *) bad "17x2 the refusal names the input (why: $VC_WHY)" ;; esac; }
_vc_rederive "$R" "$HEAD_" "$MPT_" frozen.tsv 'sh tools/freeze.sh Migrations' 'migrations/sub' \
  && bad "17x3 a command word that holds an input is refused, whatever its case" || { case $VC_WHY in *"which holds the input migrations/sub"*) ok ;; *) bad "17x3 the refusal names the input (why: $VC_WHY)" ;; esac; }
_vc_rederive "$R" "$HEAD_" "$MPT_" frozen.tsv 'sh tools/freeze.sh' '.claude/hooks' \
  && bad "17x4 _vc_rederive itself refuses a harness input" || { case $VC_WHY in *"inputs are not plain repository paths"*) ok ;; *) bad "17x4 the refusal names the inputs rule (why: $VC_WHY)" ;; esac; }
_vc_rederive "$R" "$HEAD_" "$MPT_" frozen.tsv 'sh tools/freeze.sh' migrations \
  && ok || bad "17x5 the same call with the honest row derives (why: $VC_WHY)"
# EVERY DECLARED FILE IS SET BACK (same round). Two declared files inside one input,
# each made by copying the other: a commit that changes both to the same bytes would
# have each vouch for the other. Both are the merge point's when either command runs.
dfix "$(printf 'frozen.tsv\tsh tools/freeze.sh\tmigrations\npair/a.tsv\tsh tools/cpa.sh\tpair\npair/b.tsv\tsh tools/cpb.sh\tpair\n')"; refreeze_merge
( cd "$R" && printf 'evil\n' > pair/a.tsv && printf 'evil\n' > pair/b.tsv && gc commit -qam 'two declared files, each the copy of the other' ) >/dev/null 2>&1
HEAD_=$(git -C "$R" rev-parse feat)
agree 1 "17y two declared files never vouch for each other"
# ...and a declared file inside its own input does not vouch for itself.
dfix "$(printf 'frozen.tsv\tsh tools/freeze.sh\tmigrations\npair/a.tsv\ttrue\tpair\n')"; refreeze_merge
( cd "$R" && printf 'evil\n' > pair/a.tsv && gc commit -qam 'a declared file under its own input' ) >/dev/null 2>&1
HEAD_=$(git -C "$R" rev-parse feat)
agree 1 "17z a declared file inside its own input is still set back before the command runs"

echo "verdict-carry tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
