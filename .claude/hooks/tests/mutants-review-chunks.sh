#!/usr/bin/env bash
# Mutation battery for review-chunks.test.sh (#690, LCX 2.0i; #721, LCX 2.0v).
# Each mutation reverts ONE decision in review-chunks.sh, sweep-hunks.sh or
# codex-review.js's 2.0-2.2 code: a coverage check dropped, the hunk attribution
# loosened (deletions dropped, a rename not followed, a failure read as
# inherited), a seed allowed to clear without its evidence. review-chunks.test.sh
# must go RED for every one. An ALIVE line is a decision no case pins.
#
# MUTANTS RUN AGAINST COPIES, NEVER THE LIVE FILES (#491, OBS-195): each one is
# applied to a fresh copy of the hooks directory and of the executor, and the
# suite is pointed at them with RC_HOOKS_DIR and RC_EMITTER.
#
# THIS FILE IS WRITTEN WITH THE FILE TOOL (bash-tool-eats-backslashes). Every
# mutation asserts its anchor occurs EXACTLY once and the mutated file DIFFERS,
# so an anchor that lost a byte reads as MISS, not as a kill.
set -u
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)" || exit 1
HOOKS=.claude/hooks
EMIT=.claude/workflows/codex-review.js
SP=$(mktemp -d) && [ -n "$SP" ] && [ -d "$SP" ] || { echo "FAIL: mktemp failed"; exit 1; }
trap 'rm -rf "$SP"' EXIT
trap 'exit 130' INT TERM HUP
dead=0; alive=0; missed=0

# RC_PINNED_HELPER: the LIVE helper the executor's RC_SHA256 names. The suite's
# pin checks read it, so a hooks mutant (a mutated COPY of review-chunks.sh)
# dies only on the behaviour it reverts, never on a hash mismatch.
run_suite() {
  RC_PINNED_HELPER="$PWD/$HOOKS/review-chunks.sh" SH_PINNED_HELPER="$PWD/$HOOKS/sweep-hunks.sh" RC_HOOKS_DIR="$SP/hooks" RC_EMITTER="$SP/codex-review.js" bash "$SP/hooks/tests/review-chunks.test.sh" 2>&1 \
    | grep -E '^review-chunks tests: [0-9]+ passed, [0-9]+ failed$' | tail -1 | sed -E 's/.* ([0-9]+) failed$/\1/'
}
fresh_copy() { rm -rf "$SP/hooks" "$SP/codex-review.js"; mkdir -p "$SP/hooks"; cp -r "$HOOKS/." "$SP/hooks/"; cp "$EMIT" "$SP/codex-review.js"; }

fresh_copy
if [ -n "${MUT_DRY:-}" ]; then base=0; else base=$(run_suite); fi
if [ "$base" != 0 ]; then
  echo "FAIL: the suite is not GREEN on an unmutated copy (failures: ${base:-no result}) — the battery certifies nothing"
  exit 1
fi

mut() { # mut <hooks|sweephunks|emitter> <name> <old> <new> — <old> must occur exactly once
  local where="$1" name="$2" dst orig f
  fresh_copy
  if [ "$where" = emitter ]; then dst="$SP/codex-review.js"; orig="$EMIT"
  elif [ "$where" = sweephunks ]; then dst="$SP/hooks/sweep-hunks.sh"; orig="$HOOKS/sweep-hunks.sh"
  else dst="$SP/hooks/review-chunks.sh"; orig="$HOOKS/review-chunks.sh"; fi
  printf '%s' "$3" > "$SP/old.txt"; printf '%s' "$4" > "$SP/new.txt"
  node -e '
    const fs=require("fs"); const [dst,o,w]=process.argv.slice(1);
    const s=fs.readFileSync(dst,"utf8"), OLD=fs.readFileSync(o,"utf8"), NEW=fs.readFileSync(w,"utf8");
    if(s.split(OLD).length-1!==1){process.exit(3);}
    const out=s.split(OLD).join(NEW);
    if(out===s){process.exit(4);}
    fs.writeFileSync(dst,out);
  ' "$dst" "$SP/old.txt" "$SP/new.txt"
  if [ $? -ne 0 ]; then echo "  MISS  $name  (anchor matched 0 or >1 times, or was a no-op)"; missed=$((missed+1)); return; fi
  if cmp -s "$orig" "$dst"; then echo "  MISS  $name  (the mutated copy is identical)"; missed=$((missed+1)); return; fi
  if [ "$where" != emitter ] && ! bash -n "$dst" 2>/dev/null; then echo "  MISS  $name  (the mutant does not parse)"; missed=$((missed+1)); return; fi
  if [ -n "${MUT_DRY:-}" ]; then echo "  applies $name"; return; fi
  f=$(run_suite)
  if [ -n "$f" ] && [ "$f" -gt 0 ]; then echo "  dead  $name  ($f failing)"; dead=$((dead+1))
  else echo "  ALIVE $name  (failures: ${f:-no result})"; alive=$((alive+1)); fi
}

echo "review-chunks.sh:"
mut hooks rc-renames-dropped 'HARD=(--text --no-renames --no-color' 'HARD=(--text --no-color'
mut hooks rc-header-name-unchecked 'if (p > nn || $0 != "diff --git a/" name[p] " b/" name[p])' 'if (p > nn)'
mut hooks rc-range-loose '[[ $RANGE =~ ^$H(\^1)?\.\.\.?$H$ ]]' '[[ -n $RANGE ]]'
mut hooks rc-line-cap-unchecked 'if (L > cap) { print "LINEOVER\t" FNR "\t" L; bad = 1; exit }' ''
mut hooks rc-no-file-boundary 'if (cb > 0 && cb + sec[q] > cap) close_chunk(FNR - 1)' ''
mut hooks rc-emit-other-chunk "awk -F'\t' -v k=\"\$K\" '\$1 == k { print \"chunk\t\" \$0 }'" "awk -F'\t' -v k=\"\$K\" '\$1 == 1 { print \"chunk\t\" \$0 }'"
# No mutant for the empty-diff guard (`[ -s "$W" ]`): it is one of three checks
# that refuse an empty range (no names -> exit 3; awk's count vs wc -> exit 3), so
# removing it alone changes the message, never the exit. Measured ALIVE, retired.

echo "codex-review.js:"
mut emitter cx-tiles-start "    if (it.s !== next) return \`\${idx}=\${it[idx]} starts at line \${it.s}, expected \${next}\`" ''
mut emitter cx-tiles-end "  if (next !== last + 1) return \`the last ends at line \${next - 1}, the diff has \${last}\`" ''
mut emitter cx-cap-unchecked "  const over = m.chunks.find((c) => c.bytes < 1 || c.bytes > want.cap)" "  const over = null"
mut emitter cx-sum-unchecked "  if (sum !== m.whole.bytes) return" "  if (false) return"
mut emitter cx-independent-bytes "  if (want.bytes !== m.whole.bytes) return" "  if (false) return"
mut emitter cx-names-order "  const off = m.paths.findIndex((p, j) => p.name !== names[j])" "  const off = -1"
mut emitter cx-names-count "  if (names.length !== m.paths.length) return" "  if (false) return"
mut emitter cx-range-unchecked "  if (m.range !== want.range) return" "  if (false) return"
mut emitter cx-report-whole-only "  return got.length === 2 && got[0] === want[0] && got[1] === want[1]" "  return got.length === 2 && got[0] === want[0]"
mut emitter cx-lane-report-ignored "    if (x.k && !chunkReportOk(MANIFEST, x.k, r.chunkReport))" "    if (false)"
mut emitter cx-expect-head "  if (!why && expect && head !== expect)" "  if (false)"
mut emitter cx-split-heads "  if (!why && heads.size !== 1)" "  if (false)"
mut emitter cx-open-pr-chunks "  if (!eligible) return { mode: 'refuse'" "  if (false) return { mode: 'refuse'"
mut emitter cx-open-pr-over-cap-whole "  if (!eligible) return { mode: 'refuse'" "  if (!eligible) return { mode: 'single'"
mut emitter cx-size-before-proof "  if (coverageWhy) return { mode: 'refuse', why:" "  if (coverageWhy && bytes > cap) return { mode: 'refuse', why:"
mut emitter cx-segs-unbounded "    if (utf8Bytes(next) > CX_SEGS_MAX) return" "    if (false) return"
mut emitter cx-segs-chars "    if (utf8Bytes(next) > CX_SEGS_MAX) return" "    if (next.length > CX_SEGS_MAX) return"
mut emitter cx-plain-range-unsized "const PLAIN = TGT.kind === 'range' && !SWEEP" "const PLAIN = false"
mut emitter cx-plain-unpinned "RANGE_HEAD = h; EXPECT_BASE = b; diffCmd = reviewDiffCmd(REVIEW_RANGE, b)" "RANGE_HEAD = h; EXPECT_BASE = b"
mut emitter cx-plain-head-unchecked "(SWEEP ? SWEEP_M : RANGE_HEAD)" "(SWEEP ? SWEEP_M : '')"
mut emitter cx-base-unchecked "    if (expectBase && String(r.baseSHA" "    if (false && String(r.baseSHA"
# 2.1 (main port of #696): a fix-only check's security pass reads, and is held to, the WHOLE PR.
mut emitter cx-fix-whole-unsized "else if (!PREP_WHY) {
  const [wl, wr] = rangeSidesOf(WHOLE_TGT.arg)" "else if (false) {
  const [wl, wr] = rangeSidesOf(WHOLE_TGT.arg)"
mut emitter cx-fix-whole-unproved ": planUnits(wp.bytes, CHUNK_BYTES, false, cov)" ": planUnits(wp.bytes, CHUNK_BYTES, false, '')"
mut emitter cx-fix-whole-tip-unchecked "    else if (h !== RANGE_HEAD) why =" "    else if (false) why ="
mut emitter cx-fix-sec-reads-fixes "  const laneDiff = sec ? secDiffCmd : diffCmd" "  const laneDiff = diffCmd"
mut emitter cx-fix-sec-base-cmd "  const laneBaseCmd = sec ? SEC_BASE_CMD : BASE_CMD" "  const laneBaseCmd = BASE_CMD"
mut emitter cx-fix-sec-expect-base "  const expectBase = sec ? SEC_EXPECT_BASE : EXPECT_BASE" "  const expectBase = EXPECT_BASE"
mut emitter cx-sec-unpinned "if (!FIX) secDiffCmd = diffCmd" "if (!FIX) secDiffCmd = secDiffCmd"
mut emitter cx-pr-base-unexpected "PR_STATE = prep.state; EXPECT_BASE = b;" "PR_STATE = prep.state;"
mut emitter cx-chunk-max-no-reserve "CX_CHUNK_MAX = CX_CODEX_INPUT_CAP - CX_PROMPT_RESERVE" "CX_CHUNK_MAX = CX_CODEX_INPUT_CAP"
mut emitter cx-pr-gh-diff "const diffCmdFor = (tgt, sweep) => tgt.kind === 'pr'
  ? prDiffCmdFor(tgt.arg)" "const diffCmdFor = (tgt, sweep) => tgt.kind === 'pr'
  ? \`gh pr diff \${tgt.arg}\`"
# The chunk emit's own tail (it ends in a literal \n inside the template string):
# fedRun has the same `; r=$?; rm -f "$f"; exit $r` without it, so the shorter
# anchor matched twice and both mutants were MISSes (found by the #800 anchor sweep).
mut emitter cx-chunk-rm-masks-status '; r=$?; rm -f "$f"; exit $r\n' '; rm -f "$f"\n'
mut emitter cx-chunk-tmp-kept '; r=$?; rm -f "$f"; exit $r\n' '; r=$?; exit $r\n'
mut emitter cx-chunk-min "  if (out.chunkBytes !== undefined && (out.chunkBytes < CX_CHUNK_MIN || out.chunkBytes > CX_CHUNK_MAX)) {" "  if (out.chunkBytes !== undefined && (out.chunkBytes > CX_CHUNK_MAX)) {"
# 2.2 (#721): attribution from #A's own diff hunks, and the seeds.
mut emitter cx-hunks-drop-deletions "      const own = s.hunks.map((h) => h.nc > 0 ? [h.ns, h.ns + h.nc - 1] : [Math.max(1, h.ns), h.ns + 1])" "      const own = s.hunks.filter((h) => h.nc > 0).map((h) => [h.ns, h.ns + h.nc - 1])"
mut emitter cx-hunks-no-rename-follow "      for (const r of own) add(m.newPath, mapRange(m.hunks, r[0], r[1]))" "      for (const r of own) add(s.newPath, mapRange(m.hunks, r[0], r[1]))"
mut emitter cx-hunks-unmapped-open "  if (!R || R.ok !== true || R.unmapped !== false || !(R.ranges" "  if (!R || R.ok !== true || !(R.ranges"
mut emitter cx-hunks-window-0 "const CX_HUNK_WINDOW = 25" "const CX_HUNK_WINDOW = 0"
mut emitter cx-hunks-exit-ignored "    else if (h.exit !== 0) why =" "    else if (false) why ="
mut emitter cx-hunks-unknown-path-inherits "  if (known instanceof Set && !known.has(p)) return true" ""
mut emitter cx-hunks-no-line-inherits "  if (!f || !Number.isInteger(f.line) || f.line < 1) return true" "  if (!f) return true"
mut emitter cx-hunks-whole-file-ignored "  if (R.wholeFiles.has(p)) return true" ""
mut emitter cx-hunks-done-unchecked "  if (done !== byCommit.size) return no(\`done says \${done} commits" "  if (false) return no(\`done says \${done} commits"
mut emitter cx-hunks-missing-commit-ok "  for (const c of want) if (!byCommit.has(c)) return no('own commit ' + c.slice(0, 12) + ' has no section')" "  for (const c of want) if (false) return no('own commit ' + c.slice(0, 12) + ' has no section')"
mut emitter cx-counts-done-unchecked "  if (done !== byCommit.size) return no(\`done says \${done}, " "  if (false) return no(\`done says \${done}, "
mut emitter cx-counts-missing-commit-ok "  for (const c of want) if (!byCommit.has(c)) return no('own commit ' + c.slice(0, 12) + ' has no count')" "  for (const c of want) if (false) return no('own commit ' + c.slice(0, 12) + ' has no count')"
mut emitter cx-security-attributed "  const secFindings = sec.findings" "  const secFindings = sec.findings.filter((f) => !ATTRIB || isOwnHunk(f, HUNKS, CX_HUNK_WINDOW, KNOWN))"
mut emitter cx-no-attribution "if (ATTRIB && ran) {
  const gating = rawFindings.filter(isGating)" "if (false) {
  const gating = rawFindings.filter(isGating)"
mut emitter cx-rebased-partial-ok "  return (got.size > 0 && got.size < want.size) ? null : out" "  return out"
mut emitter cx-rebased-author-only "    const k = key(p[1], p[2])
    if (k && want.has(k)) { out.push(p[0]); got.add(k) }" "    const k = key(p[1], p[2])
    if (k) { out.push(p[0]); got.add(k) }"
mut emitter cx-rebased-own-ignored "    const rebasedOwn = rebasedCommitsOf(prep.ownPrCommits, prep.ownBaseLog)" "    const rebasedOwn = []"
mut emitter cx-rebased-fix-ignored "    if (OWN_SET && rebasedFix && rebasedOwn) for (const c of [...rebasedFix, ...rebasedOwn]) OWN_SET.add(c.toLowerCase())" ""
mut emitter cx-own-needs-merges "  return (set.has(amerge) && set.has(fmerge)) ? set : null" "  return set"
mut emitter cx-floor-latest "    if (n !== null && (best === null || n > best)) best = n" "    if (n !== null) best = n"
mut emitter cx-floor-any-commenter 'select(.author_association == "OWNER" or .author_association == "MEMBER" or .author_association == "COLLABORATOR") | ' ''
mut emitter cx-floor-other-head "  if (!sha || sha.toLowerCase() !== head) return null" "  if (!sha) return null"
mut emitter cx-floor-codex-false "  if (!/^[ \\t]*codex:[ \\t]*true[ \\t]*\$/m.test(block.replace(/\\r/g, ''))) return null" ""
mut emitter cx-seed-floor "    else if (opts.ownFindings.length < SEED_FLOOR)" "    else if (false)"
mut emitter cx-crit-floor-ignored "    else if (critSeeds < SEED_CRIT_FLOOR)" "    else if (false)"
mut emitter cx-crit-floor-total "    SEED_CRIT_FLOOR = seedFloorOf(prep.ownHeadBlocks, SWEEP_H, (c) => c.critical)" "    SEED_CRIT_FLOOR = 0"
mut emitter cx-seed-no-quote " && /\`[^\`\\n]*\\S[^\`\\n]*\`/.test(v.reason)) return 'fixed'" ") return 'fixed'"
mut emitter cx-seed-prefix "typeof v.reason === 'string' && /^\\s*FIXED:\\s*\\S/.test(v.reason) && " "typeof v.reason === 'string' && "
mut emitter cx-seeds-not-gating "const mainClean = codexClean(ran, verifiedCritical, verifiedHigh, deferredGating.length) && seedsOk" "const mainClean = codexClean(ran, verifiedCritical, verifiedHigh, deferredGating.length)"
mut emitter cx-seeds-not-counted " + seedsOpen.filter((s) => s.severity === 'HIGH').length" ""
mut emitter cx-seed-dup-allowed "      if (seen.has(k)) fail(" "      if (false) fail("
mut emitter cx-seed-key-raw "const cxSeedKey = (s) => cxNormPath(s.file) + ':' + s.line" "const cxSeedKey = (s) => s.file + ':' + s.line"
mut emitter cx-norm-keeps-dot "    if (seg === '' || seg === '.') continue" "    if (seg === '') continue"
mut emitter cx-seed-line-optional "      if (!Number.isInteger(f.line) || f.line < 1) fail(" "      if (f.line !== undefined && (!Number.isInteger(f.line) || f.line < 1)) fail("
mut emitter cx-own-findings-any-severity "      if (f.severity !== 'CRITICAL' && f.severity !== 'HIGH')" "      if (false)"
mut emitter cx-own-findings-no-sweep "    if (out.sweepOf === undefined) fail('ownFindings belongs" "    if (false) fail('ownFindings belongs"

# Codex r1 on 2.2: the independent count, the seed proof, the commit-list shape.
mut emitter cx-hunk-count-dropped "    if (!why) why = checkHunkCounts(ps, parseHunkCounts(hc.counts, own))" "    if (!why) why = ''"
mut emitter cx-own-empty-section-ok "    if (x.own.length === 0) return notOk(" "    if (false) return notOk("
mut emitter cx-hunkless-skipped "      if (own.length === 0) { whole(at); continue }" "      if (own.length === 0) continue"
mut emitter cx-seed-quote-unchecked "(s.outcome === 'fixed' && !seedProvedAtM(proof, i, SWEEP_M, s.file))" "(s.outcome === 'fixed' && false)"
mut emitter cx-seed-prompt-issue-raw "ISSUE: \${cxSeedSafe(s.issue)}" "ISSUE: \${s.issue}"
mut emitter cx-seed-prompt-file-raw "FILE: \${cxSeedSafe(s.file)}" "FILE: \${s.file}"
mut emitter cx-rebased-empty-ok "  if (want.size === 0) return null" ""
mut emitter cx-rebased-malformed-skipped "    if (!k) return null
    want.add(k)" "    if (k) want.add(k)"
mut emitter cx-own-count-unchecked "  if (set.size !== Number(n[0]) + Number(n[1])) return null" ""
# Fix-only check 1 on 2.2: the exact bytes, and the seed file.
mut emitter cx-hunk-bytes-unchecked "    else if (!sameHunkOutput(h.out, hc.out)) why =" "    else if (false) why ="
mut emitter cx-hunk-same-always "  return n(a) !== '' && n(a) === n(b)" "  return n(a) !== ''"
mut emitter cx-seed-proved-any-file "    if (!mm || mm[1] !== m || cxNormPath(mm[2]) !== want) return false" "    if (!mm || mm[1] !== m) return false"
mut emitter cx-hunks-helper-from-worktree 'MSYS2_ARG_CONV_EXCL='"'"'*'"'"' git show "$1:.claude/hooks/sweep-hunks.sh" > "$sx"' 'cp "$(git rev-parse --show-toplevel)/.claude/hooks/sweep-hunks.sh" "$sx"'
# The pin on sweep-hunks.sh (#721, the class of #741's checks 3 and 4).
mut emitter cx-hunks-helper-unpinned '[ "$h" = "${SH_SHA256}" ]; }' '[ -n "$h" ]; }'
mut emitter cx-hunks-pin-drift "const SH_SHA256 = '05c1d98c" "const SH_SHA256 = '15c1d98c"
mut emitter cx-hunks-no-head-fallback 'lh "${rev}" || lh HEAD ||' 'lh "${rev}" ||'
mut emitter cx-seed-file-any-name "  if (typeof file !== 'string' || !CX_SEED_FILE_RX.test(file)) return null" "  if (typeof file !== 'string' || file === '') return null"

echo "sweep-hunks.sh:"
mut sweephunks sh-rename-not-followed "        if grep -Fxq -- \"\$old\" \"\$T/own\"; then printf '%s\\n' \"\$new\" >> \"\$T/spec\"; fi ;;" "        : ;;"
mut sweephunks sh-deletion-hunks-dropped '      print pfx "\t@@ -" oa[1] "," oa[2] " +" na[1] "," na[2] " @@"' '      if (na[2] + 0 > 0) print pfx "\t@@ -" oa[1] "," oa[2] " +" na[1] "," na[2] " @@"'
mut sweephunks sh-content-read-as-header '      state = (mi > 0 || pl > 0) ? "hunk" : "body"' '      state = "head"'
mut sweephunks sh-count-map-is-own "    printf 'count\\t%s\\t%s\\t%s\\n' \"\$C\" \"\$OS\" \"\$MS\"" "    printf 'count\\t%s\\t%s\\t%s\\n' \"\$C\" \"\$OS\" \"\$OS\""
# No mutant for the root-commit guard (`$C^1^{commit}`): `git diff C^1 C` fails
# on a root commit too, so dropping it alone changes the message, never the exit.

# 2.1 (fix-only check 2 on #741): the helper is read from a trusted commit; file names are data.
mut emitter cx-helper-from-worktree 'MSYS2_ARG_CONV_EXCL='"'"'*'"'"' git show "$1:.claude/hooks/review-chunks.sh" > "$rc"' 'cp "$(git rev-parse --show-toplevel)/.claude/hooks/review-chunks.sh" "$rc"'
mut emitter cx-prep-rev-head "const RC_PREP_REV = TGT.kind === 'pr' ? '<base>' : SWEEP ? RC_SWEEP_REV : (FIX ? FIX.base : '<base>')" "const RC_PREP_REV = TGT.kind === 'pr' ? '<head>' : SWEEP ? RC_SWEEP_REV : (FIX ? FIX.base : '<head>')"
mut emitter cx-file-names-raw "chunkSegments(m, k).map((s) => \`\${cxFileSafe(s.name)}" "chunkSegments(m, k).map((s) => \`\${s.name}"
mut emitter cx-file-markers-kept "const cxFileSafe = (s) => cxPromptSafe(s).replace(/(BEGIN|END)[\\s_-]*FILES/gi, ' ')" "const cxFileSafe = (s) => cxPromptSafe(s)"

# 2.1 (fix-only check 3 on #741): the helper is pinned by content; a sweep reads it
# from HEAD, never from M inside the range; every lane pipeline runs under pipefail.
# No mutant for rcRun's own `set -o pipefail`: a failed hash pipe leaves $h empty,
# which the pin compare already refuses, so dropping it changes nothing observable.
mut emitter cx-helper-unpinned '[ "$h" = "${RC_SHA256}" ]; }' '[ -n "$h" ]; }'
# check 4 on #741: the HEAD fallback (a base older than the helper still reviews).
mut emitter cx-no-head-fallback 'ld "${rev}" || ld HEAD ||' 'ld "${rev}" ||'
mut emitter cx-pin-drift "const RC_SHA256 = 'dff8c696" "const RC_SHA256 = '0ff8c696"
mut emitter cx-sweep-prep-from-m "SWEEP ? RC_SWEEP_REV : (FIX ? FIX.base" "SWEEP ? SWEEP_M : (FIX ? FIX.base"
mut emitter cx-sweep-emit-from-m "rcRun(SWEEP ? RC_SWEEP_REV : EXPECT_BASE" "rcRun(SWEEP ? SWEEP_M : EXPECT_BASE"
mut emitter cx-lane-no-pipefail 'const run = (src) => cxNonEmpty(pf(`${src} | codex exec' 'const run = (src) => cxNonEmpty((`${src} | codex exec'
mut emitter cx-pf-identity 'const pf = (cmd) => `( set -o pipefail; ${cmd} )`' 'const pf = (cmd) => `( ${cmd} )`'
# 2.6 (#868/#757): the fix-only check after a base merge reviews only the PR's own change.
mut emitter cx-interdiff-ignored "      else if (c !== b) {" "      else if (false) {"
mut emitter cx-interdiff-merged-base-unstamped "  (INTERDIFF ? \`merged-base: \${INTERDIFF_MB}\\n\` : '') +" "  '' +"
mut emitter cx-interdiff-merged-base-unchecked "        if (!CX_SHA_RX.test(mb)) PREP_WHY =" "        if (false) PREP_WHY ="
mut emitter cx-interdiff-unchecked "      if (!CX_SHA_RX.test(c)) PREP_WHY = \`prep did not derive" "      if (false) PREP_WHY = \`prep did not derive"
mut emitter cx-interdiff-always-merge "  'if [ \"\$mo\" = \"\$mn\" ]; then echo \"\$o\"; exit 0; fi; ' +" "  '' +"
mut emitter cx-interdiff-never-merge "  'if [ \"\$mo\" = \"\$mn\" ]; then echo \"\$o\"; exit 0; fi; ' +" "  'echo \"\$o\"; exit 0; ' +"
mut emitter cx-interdiff-conflict-tolerated "  'if [ \"\$s\" = 1 ]; then ' +" "  'if false; then ' +"
mut emitter cx-interdiff-commit-tree "| git hash-object -t commit -w --stdin )" "| git commit-tree -p \"\$o\" -p \"\$mn\" -m x \"\$t\" )"
mut emitter cx-interdiff-replace-objects "  '( set -o pipefail; unset GIT_REPLACE_REF_BASE; export GIT_NO_REPLACE_OBJECTS=1 GIT_GRAFT_FILE=/nonexistent/lettuce-no-grafts; ' +" "  '( set -o pipefail; ' +"
mut emitter cx-interdiff-shallow "  '[ \"\$(git rev-parse --is-shallow-repository)\" = false ] || exit 1; ' +" "  '' +"
mut emitter cx-interdiff-union-any-file "sort -u)\" = \"CHANGELOG.md\" ]" "sort -u)\" != \"\" ]"
mut emitter cx-interdiff-union-not-applied "'t=\$( { git ls-tree" "'true \$( { git ls-tree"
mut emitter cx-interdiff-repo-attributes "--attr-source=\"\$e\" merge-tree" "merge-tree"
mut emitter cx-interdiff-info-attributes "[ ! -s \"\$a\" ] && " "true && "
mut emitter cx-interdiff-backwards-base "  'git merge-base --is-ancestor \"\$mo\" \"\$mn\" || exit 1; ' +" "  '' +"
mut emitter cx-interdiff-lane-trusts-prep "&& [ \"\$c\" = \"\${id}\" ] && " "&& true && "
mut emitter cx-interdiff-lane-any-merged-base "[ \"\$(git rev-parse --verify \"\$c^2\")\" = \"\${mb}\" ] || " "true || "

# 1.1 / 2.8 (#757): codex is fed UTF-8 text; a real binary is one line; content
# that is not text at a path that is no binary type refuses the range.
echo "review-chunks.sh 1.1 (#757):"
mut hooks rc-nul-is-text '    if (index(s, "\001")) return 1' ''
mut hooks rc-invalid-utf8-is-text '    return s ~ /[\200-\377]/' '    return 0'
mut hooks rc-overlong-accepted 'gsub(/[\302-\337][\200-\277]/, "X", s)' 'gsub(/[\300-\337][\200-\277]/, "X", s)'
mut hooks rc-surrogate-accepted 'gsub(/\355[\200-\237][\200-\277]/, "X", s)' 'gsub(/\355[\200-\277][\200-\277]/, "X", s)'
mut hooks rc-past-10ffff-accepted 'gsub(/\364[\200-\217][\200-\277][\200-\277]/, "X", s)' 'gsub(/\364[\200-\277][\200-\277][\200-\277]/, "X", s)'
mut hooks rc-any-name-skipped '(nontext(hdr[i]) || tolower(hdr[i]) !~ ("\\.(" binext ")$"))' '(nontext(hdr[i]))'
mut hooks rc-binary-bytes-kept '    if (shown) next' ''
mut hooks rc-nottext-not-refused 'if [ -s "$T/nottext" ]; then' 'if false; then'
mut hooks rc-diff-mode-raw '  cat "$W" || die 3 "cannot print the diff"' '  cat "$RAW" || die 3 "cannot print the diff"'
mut hooks rc-dev-null-side-lost '    if (substr($0, 1, 17) == "deleted file mode") dst = "/dev/null"' ''
mut hooks rc-blob-ids-lost '    if (substr($0, 1, 6) == "index ") { split($0, a, " "); idx = a[2] }' ''
echo "codex-review.js 2.8 (#757):"
mut emitter cx-pr-lane-raw-diff "PR_STATE = prep.state; EXPECT_BASE = b; diffCmd = reviewDiffCmd(REVIEW_RANGE, b)" "PR_STATE = prep.state; EXPECT_BASE = b; diffCmd = pinnedDiffCmd(REVIEW_RANGE)"
mut emitter cx-plain-lane-raw-diff "RANGE_HEAD = h; EXPECT_BASE = b; diffCmd = reviewDiffCmd(REVIEW_RANGE, b)" "RANGE_HEAD = h; EXPECT_BASE = b; diffCmd = pinnedDiffCmd(REVIEW_RANGE)"
mut emitter cx-interdiff-lane-raw-diff "mb, (r) => reviewDiffCmd(r, b))" "mb, pinnedDiffCmd)"
mut emitter cx-sec-whole-raw-diff "secDiffCmd = reviewDiffCmd(WHOLE_RANGE, b)" "secDiffCmd = pinnedDiffCmd(WHOLE_RANGE)"
mut emitter cx-sweep-single-raw-diff "  if (!PREP_WHY && SWEEP) diffCmd = reviewDiffCmd(REVIEW_RANGE, RC_SWEEP_REV)" ""
mut emitter cx-bytes-raw "\${reviewDiffCmd('<RANGE>', RC_PREP_REV)} | LC_ALL=C wc -m" "\${pinnedDiffCmd('<RANGE>')} | LC_ALL=C wc -m"
mut emitter cx-whole-bytes-raw "\${reviewDiffCmd('<RANGE>', '<base>')} | LC_ALL=C wc -m" "\${pinnedDiffCmd('<RANGE>')} | LC_ALL=C wc -m"
# The commands must pass admin-merge-gate.sh (the first real 2.8 run never reached codex):
mut emitter cx-codex-short-cd "codex exec \"<PROMPT>\" --cd '<ROOT>'" "codex exec \"<PROMPT>\" -C '<ROOT>'"
mut emitter cx-codex-short-config "-s read-only --config 'model_reasoning_effort" "-s read-only -c 'model_reasoning_effort"
mut emitter cx-bytes-wc-c "\${reviewDiffCmd('<RANGE>', RC_PREP_REV)} | LC_ALL=C wc -m" "\${reviewDiffCmd('<RANGE>', RC_PREP_REV)} | wc -c"
mut emitter cx-whole-bytes-wc-c "\${reviewDiffCmd('<RANGE>', '<base>')} | LC_ALL=C wc -m" "\${reviewDiffCmd('<RANGE>', '<base>')} | wc -c"
mut emitter cx-save-tmp-dollar-quote 't="$f.$$.tmp"; rm -f' 't="$f.tmp.$$"; rm -f'
mut emitter cx-plan-error-dropped "(typeof err === 'string' && err.trim() !== '' ? " "(false ? "
mut emitter cx-refused-plan-masked "UNITS = prep.planExit !== 0 ? cxUnproved(coverageWhy) : planUnits(" "UNITS = planUnits("
mut emitter cx-fallback-advice-main "          : CX_NO_REVIEW_ADVICE)" "          : 'run /review-adversarial as the fallback')"
mut emitter cx-fallback-advice-fixonly "(#868). Otherwise: \${CX_NO_REVIEW_ADVICE}\`" "(#868). Otherwise run /review-adversarial as the fallback\`"
mut emitter cx-fallback-advice-nextsteps "CX_NO_REVIEW_ADVICE + '. ') +" "'run /review-adversarial instead. ') +"
mut emitter cx-fallback-advice-executor-error "not a review: \${notRanReason}. retry: re-run /codex-review. \${CX_NO_REVIEW_ADVICE}\`" "not a review: \${notRanReason}. retry: re-run /codex-review, and if it repeats run /review-adversarial as the fallback\`"
mut emitter cx-binaries-not-in-verdict "(ran ? cxBinariesNote(SUMMARISED) : '')," "'',"
mut emitter cx-binaries-not-read "else SUMMARISED = cxBinariesOf(prep.binaries)" "else SUMMARISED = []"
mut emitter cx-binaries-not-in-nextsteps "(ran && SUMMARISED.length" "(false"
mut emitter cx-binaries-deleted-side-lost "p = mid.slice(2, -14)" "p = ''"
mut emitter cx-binaries-cmd-unfiltered "| { LC_ALL=C grep -a '^Binary files ' || true; }\`)" "\`)"

echo "review-chunks mutants: $dead dead, $alive alive, $missed missed"
[ "$alive" -eq 0 ] && [ "$missed" -eq 0 ]
