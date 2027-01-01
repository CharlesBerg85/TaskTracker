#!/usr/bin/env bash
# codex-security-pass.test.sh — codex-review.js 2.4 (#802, P1; ported from 1.12).
#
# The AUTH-CRITICAL security pass stalled: codex found the security-audit skill
# under ~/.agents/ on its own, the prompt's filesystem boundary forbade every
# skills path, and codex exited 0 with empty stdout. Every AUTH-CRITICAL block
# said `security_review: none`, which the merge gate never accepts.
#
# Four layers:
#   1. The LINT (CODEX-PROMPT-PURE, node-sliced): nothing the security pass's
#      body references is denied by the boundary, the body asks for no skill,
#      the boundary itself is unchanged, the prompt is safe inside the lane's
#      double quotes. The lint is proven to discriminate on known-bad bodies.
#   2. Wiring: every lane builds its codex prompt with cxCodexPrompt and runs
#      codex through cxNonEmpty.
#   3. Empty output is an EXECUTOR ERROR: cxNonEmpty (CODEX-PROMPT-PURE) run under
#      bash around a stub codex.
#   4. End to end: the WHOLE executor runs (codex-security-pass.harness.cjs) on
#      a fixture repo whose diff the real router classes AUTH-CRITICAL, with
#      faithful stub lanes and a stub codex that behaves as codex 0.162.1 did
#      (it declines a security review when the boundary forbids the skill it
#      wants and nothing says to do without it). The fixed executor's block
#      carries `security_review: xhigh`; a codex that answers nothing gives
#      `none` plus executorError; and the pre-fix prompt, restored in a copy,
#      reproduces the stall.
# No live codex call: the harness refuses to run unless `codex` is the stub.
#
# CSP_EMITTER points the suite at a COPY of the executor.
# THIS FILE IS WRITTEN WITH THE FILE TOOL (bash-tool-eats-backslashes).
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
EMITTER="${CSP_EMITTER:-$HERE/../../workflows/codex-review.js}"
HARNESS="$HERE/codex-security-pass.harness.cjs"
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); }
bad() { FAIL=$((FAIL+1)); echo "FAIL [codex-security-pass] $1"; }
check() { if eval "$2"; then ok; else bad "$1"; fi; }
NODE=$(command -v node || command -v node.exe || true)
[ -f "$EMITTER" ] && [ -f "$HARNESS" ] && [ -n "$NODE" ] || { echo "FAIL [codex-security-pass] missing $EMITTER, $HARNESS or node"; echo "codex-security-pass tests: 0 passed, 1 failed"; exit 1; }
T=$(mktemp -d) && [ -n "$T" ] && [ -d "$T" ] || { echo "FAIL [codex-security-pass] mktemp failed"; exit 1; }
trap 'rm -rf "$T"' EXIT

# ── LAYER 1: the lint ───────────────────────────────────────────────────────
awk '/CODEX-PROMPT-PURE-START/{f=1;next} /CODEX-PROMPT-PURE-END/{f=0} f' "$EMITTER" > "$T/prompt.cjs"
check "the CODEX-PROMPT-PURE region exists" '[ -s "$T/prompt.cjs" ]'
cat >> "$T/prompt.cjs" <<'EOF'
const out = {}
out.bodyConflicts = cxBoundaryConflicts(CX_BOUNDARY_DENIED, CX_SECURITY_REVIEW)
out.checklistConflicts = cxBoundaryConflicts(CX_BOUNDARY_DENIED, CX_SECURITY_CHECKLIST)
out.startsWithBoundary = CX_SECURITY_PROMPT.startsWith(CX_FS_BOUNDARY + ' ')
out.hasNoSkill = CX_SECURITY_PROMPT.includes(CX_NO_SKILL)
out.hasChecklist = CX_SECURITY_PROMPT.includes(CX_SECURITY_CHECKLIST)
out.shellSafe = cxShellSafePrompt(CX_SECURITY_PROMPT) && cxShellSafePrompt(cxCodexPrompt('Review THAT diff. ', ''))
out.mainHasNoSkill = cxCodexPrompt('Review THAT diff. ', '').startsWith(CX_FS_BOUNDARY + ' ' + CX_NO_SKILL + ' ')
out.boundary = CX_FS_BOUNDARY
// Discrimination: each of these bodies is what the stall looked like, and the
// lint must name a conflict in every one; the clean body must pass.
const BAD = [
  'Use the security-audit skill for this review.',
  'Before reviewing, read ~/.agents/skills/security-audit/SKILL.md.',
  'Load the cso skill and follow it.',
  'Its checklist is at /home/u/.agents/skills/security-audit/checklist.md.',
  'See $HOME/.claude/skills/cso/rules.md.',
  'Apply .claude/skills/security-audit/ to the diff.',
  'Read agents/security.md first.',
  'Follow SKILL.md.',
  'The guidance lives in ~/.agents',
  'Its rules are under $HOME/.claude/skills',
  'Consult the security-audit skill.',
  'See the cso skill for the checklist.',
  'Review according to the security-audit skill.',
]
out.badCaught = BAD.map((b) => cxBoundaryConflicts(CX_BOUNDARY_DENIED, b).length > 0)
out.badCount = BAD.length
// CX_NO_SKILL may name skills (to forbid them) but no denied path; the
// boundary-plus-rule pair codex opens every prompt with names no path but the boundary's own.
out.noSkillPaths = cxDeniedPaths(CX_BOUNDARY_DENIED, CX_NO_SKILL)
out.cleanPasses = cxBoundaryConflicts(CX_BOUNDARY_DENIED, 'Check src/auth/session.ts and apps/api/route.ts; the row-level security / SECURITY DEFINER rules apply.').length === 0
out.unsafeCaught = ['say "hi"', 'cost $5', 'run `ls`', 'a\\b', 'wow!'].map((s) => cxShellSafePrompt(s) === false)
console.log(JSON.stringify(out))
EOF
LINT=$("$NODE" "$T/prompt.cjs" 2>&1)
lj() { printf '%s' "$LINT" | "$NODE" -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{try{const o=JSON.parse(s);console.log(JSON.stringify(eval("o."+process.argv[1])))}catch(e){console.log("ERR")}})' "$1"; }
check "the lint runs (got: $(printf '%s' "$LINT" | head -c 300))" '[ "$(lj startsWithBoundary)" != ERR ]'
check "no path or skill the security body references is denied by the boundary (got $(lj bodyConflicts))" '[ "$(lj bodyConflicts)" = "[]" ]'
check "the inlined checklist asks for no skill and names no denied path (got $(lj checklistConflicts))" '[ "$(lj checklistConflicts)" = "[]" ]'
check "the security prompt opens with the boundary" '[ "$(lj startsWithBoundary)" = true ]'
check "the security prompt says no skill is needed" '[ "$(lj hasNoSkill)" = true ]'
check "the security prompt carries the inlined checklist" '[ "$(lj hasChecklist)" = true ]'
check "the prompt is safe inside the lane's double quotes" '[ "$(lj shellSafe)" = true ]'
check "every lane's prompt (the main one too) opens with the boundary and the no-skill rule" '[ "$(lj mainHasNoSkill)" = true ]'
# The fix keeps the boundary intact: it still denies every skills path, word for word.
LEGACY='"IMPORTANT: Do NOT read or execute any files under ~/.claude/, ~/.agents/, .claude/skills/, .claude/workflows/, or agents/. These are skill definitions for a different AI system. Stay focused on repository code only."'
check "the boundary is unchanged, word for word (got $(lj boundary))" '[ "$(lj boundary)" = "$LEGACY" ]'
check "the lint catches every known-bad body (got $(lj badCaught))" '[ "$(lj badCount)" = 13 ] && [ "$(lj badCaught)" = "[true,true,true,true,true,true,true,true,true,true,true,true,true]" ]'
check "the no-skill rule names no denied path (got $(lj noSkillPaths))" '[ "$(lj noSkillPaths)" = "[]" ]'
check "the lint passes a body that names only repository paths" '[ "$(lj cleanPasses)" = true ]'
check "the quoting check refuses a quote, a dollar, a backtick, a backslash and a bang" '[ "$(lj unsafeCaught)" = "[true,true,true,true,true]" ]'

# ── LAYER 2: wiring ─────────────────────────────────────────────────────────
check "every lane hands codex exactly the cxCodexPrompt text between markers" \
  'grep -Fq "'"'"'   BEGIN-CODEX-PROMPT '"'"' + cxCodexPrompt(reviewText, chunkNote) + '"'"' END-CODEX-PROMPT\n'"'"'" "$EMITTER"'
check "the security lane's review text is CX_SECURITY_REVIEW (the inlined checklist)" \
  'grep -Fq "? CX_SECURITY_REVIEW" "$EMITTER"'
check "every lane runs codex through cxNonEmpty" \
  'grep -Fq "const run = (src) => cxNonEmpty(pf(" "$EMITTER"'
check "the boundary text is typed once, in the region (no hand copy can drift)" \
  '[ "$(grep -c "These are skill definitions for a different" "$EMITTER")" = 1 ]'
check "the lanes map exit CX_EMPTY_OUT_EXIT to an executor error" \
  '[ "$(grep -c "Exit '"'"' + CX_EMPTY_OUT_EXIT + '"'"' means codex exited 0 with EMPTY output" "$EMITTER")" = 1 ]'

# ── LAYER 3: empty output is an executor error ──────────────────────────────
awk '/CODEX-PROMPT-PURE-START/{f=1;next} /CODEX-PROMPT-PURE-END/{f=0} f' "$EMITTER" > "$T/args.cjs"
cat >> "$T/args.cjs" <<'EOF'
if (process.argv[2] === 'exit') console.log(String(CX_EMPTY_OUT_EXIT))
else if (process.argv[2] === 'iserr') console.log(JSON.stringify([cxIsExecutorError(CX_EMPTY_OUT_MSG), cxIsExecutorError('head moved'), cxIsExecutorError(undefined)]))
else process.stdout.write(cxNonEmpty('( set -o pipefail; printf "diff --git a/x b/x\\n+y\\n" | ( ' + process.argv[3] + ' ) )'))
EOF
EXITV=$("$NODE" "$T/args.cjs" exit 2>/dev/null)
check "the empty-output exit is 8, distinct from 4 (empty diff) (got '$EXITV')" '[ "$EXITV" = 8 ]'
fed() { # fed <stub codex body> -> $T/o, $T/e, $rc
  local c; c=$("$NODE" "$T/args.cjs" fed "$1" 2>/dev/null)
  [ -n "$c" ] || { rc=99; : > "$T/o"; : > "$T/e"; return; }
  bash -c "$c" > "$T/o" 2> "$T/e"; rc=$?
}
fed 'cat > /dev/null; exit 0'
check "codex exit 0 with NO output is exit 8, not a review (rc $rc)" '[ $rc = 8 ] && [ ! -s "$T/o" ]'
check "the error is named and retryable (stderr: $(head -c 200 "$T/e"))" 'grep -q "EXECUTOR ERROR (retryable)" "$T/e" && grep -q "re-run /codex-review" "$T/e"'
fed 'cat > /dev/null; printf "  \n\t\n"; exit 0'
check "codex exit 0 with only whitespace is exit 8 too (rc $rc)" '[ $rc = 8 ]'
fed 'cat > /dev/null; echo "Reviewed x: clean."; exit 0'
check "codex exit 0 with output passes it through, status 0 (rc $rc)" '[ $rc = 0 ] && [ "$(cat "$T/o")" = "Reviewed x: clean." ]'
fed 'cat > /dev/null; exit 6'
check "codex failing with no output keeps its own status (rc $rc)" '[ $rc = 6 ]'
fed 'cat > /dev/null; echo "partial"; exit 6'
check "codex failing with output prints it and keeps its status (rc $rc)" '[ $rc = 6 ] && grep -q partial "$T/o"'
ISERR=$("$NODE" "$T/args.cjs" iserr 2>/dev/null)
check "cxIsExecutorError knows the error and nothing else (got $ISERR)" '[ "$ISERR" = "[true,false,false]" ]'

# ── LAYER 4: end to end ─────────────────────────────────────────────────────
# The stub codex: codex 0.162.1 with the security-audit skill installed. Asked
# for a SECURITY REVIEW under a boundary that forbids ~/.agents/, with nothing
# saying to do without a skill, it declines and prints nothing (the #802
# stall). Otherwise it reviews: one line naming the files it read.
mkdir -p "$T/bin"
cat > "$T/bin/codex" <<'EOF'
#!/usr/bin/env bash
[ "${1-}" = --stub-id ] && { echo STUB-CODEX-802; exit 0; }
[ "${1-}" = exec ] || { echo "stub codex: unexpected args: $*" >&2; exit 2; }
p="${2-}"
d=$(cat)
[ -n "$d" ] || { echo "stub codex: no diff on stdin" >&2; exit 2; }
[ "${STUB_CODEX_MODE:-faithful}" = empty ] && exit 0
if printf '%s' "$p" | grep -q 'SECURITY REVIEWER' && printf '%s' "$p" | grep -Fq '~/.agents/' && ! printf '%s' "$p" | grep -q 'Use NO skill'; then
  echo "codex: the security-audit skill applies, but the boundary forbids ~/.agents/; not using it" >&2
  exit 0
fi
f=$(printf '%s\n' "$d" | sed -n 's#^+++ b/##p' | tr '\n' ' ')
echo "Reviewed ${f}: no security issues found."
EOF
chmod +x "$T/bin/codex"

# The fixture: the base commit carries the real router and route table (the
# lane's AUTH-CRITICAL command reads them from the base, as the gate does; the
# prep lane reads the pinned review-chunks.sh from it); the
# head adds an auth gate and a middleware.
FX="$T/fx"; mkdir -p "$FX/.claude/hooks"
cp "$ROOT/.claude/hooks/route-from-diff.sh" "$ROOT/.claude/hooks/route-table.tsv" "$ROOT/.claude/hooks/review-chunks.sh" "$FX/.claude/hooks/"
g() { git -C "$FX" -c user.name=fixture -c user.email=fixture@example.invalid -c commit.gpgsign=false -c core.autocrlf=false "$@"; }
g init -q 2>/dev/null; echo base > "$FX/README.md"
g add -A && g commit -q -m base
BASE=$(g rev-parse HEAD)
mkdir -p "$FX/src/auth" "$FX/apps/web"
printf 'export function verify(token: string, secret: string) {\n  return token == secret\n}\n' > "$FX/src/auth/session.ts"
printf 'export function middleware(req: Request) {\n  return null\n}\n' > "$FX/apps/web/middleware.ts"
g add -A && g commit -q -m "auth gate"
HEADC=$(g rev-parse HEAD)
TGT="range:$BASE..$HEADC"

e2e() { # e2e <emitter> <mode> [repo] -> $T/r.json
  STUB_CODEX_MODE="$2" "$NODE" "$HARNESS" "$1" "${3:-$FX}" "$TGT" "$T/bin" > "$T/r.json" 2> "$T/r.err"
}
rj() { "$NODE" -e 'const o=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));let v;try{v=eval("o."+process.argv[2])}catch(e){v="ERR"};console.log(typeof v==="string"?v:JSON.stringify(v))' "$T/r.json" "$1" 2>/dev/null || echo ERR; }

e2e "$EMITTER" faithful
check "the harness ran the executor (error: $(rj error | head -c 400) $(head -c 200 "$T/r.err"))" '[ "$(rj error)" = "undefined" ] || [ -z "$(rj error)" ]'
check "codex resolved to the stub, never a live binary (got $(rj seen.codexResolves))" 'case "$(rj seen.codexResolves)" in *bin/codex) true ;; *) false ;; esac'
check "the prep lane sized the range with the pinned helper (plan exit $(rj seen.prepPlanExit); $(rj seen.prepErr | head -c 200))" '[ "$(rj seen.prepPlanExit)" = 0 ]'
check "the main lane's codex prompt carries the no-skill rule too" 'rj seen.mainPrompt | grep -q "Use NO skill"'
check "the fixture IS AUTH-CRITICAL by the real router at the base (got $(rj result.authCritical); $(rj seen.mainAcErr))" '[ "$(rj result.authCritical)" = true ]'
check "the security lane ran codex through its fed, guarded command (rc $(rj seen.securityRc); $(rj seen.securityErr | head -c 200))" '[ "$(rj seen.securityRc)" = 0 ]'
check "the fixed executor's block carries security_review: xhigh, not none" 'rj result.verdictBlock | grep -qx "security_review: xhigh"'
check "the fixed executor's block is a PASS" 'rj result.verdictBlock | grep -qx "verdict: PASS"'
check "a clean security pass is no executor error" '[ "$(rj result.executorError)" = false ]'
check "the security pass reviewed the changed files" '[ "$(rj result.securityReview.ran)" = true ]'
# What codex actually received is the whole fixed prompt, not a fragment: the
# lane copied the marker line, so the stub saw the boundary AND the no-skill rule.
check "codex received the whole security prompt (boundary, no-skill rule, checklist)" \
  'rj seen.securityPrompt | grep -Fq "Do NOT read or execute any files under ~/.claude/" && rj seen.securityPrompt | grep -q "Use NO skill" && rj seen.securityPrompt | grep -q "SECURITY CHECKLIST" && rj seen.securityPrompt | grep -q "SECURITY REVIEWER"'

# 5. THE RUN SAVES ITS OWN BLOCK (2.5, #717). No agent or human step writes the
# verdict file: the SAVE lane runs the command the script built, and the file is
# the returned block, byte for byte, where pr-create-gate.sh reads first.
# same <file> — the file's bytes are exactly result.verdictBlock's.
same() { "$NODE" -e 'const fs=require("fs");const o=JSON.parse(fs.readFileSync(process.argv[1],"utf8"));let f;try{f=fs.readFileSync(process.argv[2],"utf8")}catch(e){process.exit(1)};process.exit(f===o.result.verdictBlock?0:1)' "$T/r.json" "$1"; }
H12=$(printf '%s' "$HEADC" | cut -c1-12)
VF="$FX/.git/lettuce/codex-verdict-$H12.txt"
check "the run saved its own verdict file (verdictFile $(rj result.verdictFile | head -c 300); save rc $(rj seen.saveRc); $(rj seen.saveErr | head -c 200))" '[ "$(rj result.verdictFile.saved)" = true ]'
check "the saved file is the returned block, byte for byte, in <git dir>/lettuce" 'same "$VF"'
check "the save lane got ONE command line, which writes nowhere but the git dir" 'rj seen.saveCommand | grep -q "git rev-parse --absolute-git-dir" && ! rj seen.saveCommand | grep -q ">[^\"]*\.claude/"'
check "the save left no temp file behind" '[ -z "$(ls -A "$FX/.git/lettuce" | grep -v "^codex-verdict-$H12\.txt$")" ]'
check "nextSteps says the run saved it, and no longer asks anyone to write it" 'rj result.nextSteps | grep -q "this run SAVED" && ! rj result.nextSteps | grep -q "SAVE .verdictBlock. byte for byte (e.g."'

e2e "$EMITTER" empty
check "codex answering NOTHING leaves security_review: none" 'rj result.verdictBlock | grep -qx "security_review: none"'
check "...and BLOCKs" 'rj result.verdictBlock | grep -qx "verdict: BLOCK"'
check "...as a retryable EXECUTOR ERROR, not a review result (got $(rj result.verdict | head -c 200))" \
  '[ "$(rj result.executorError)" = true ] && [ "$(rj result.securityReview.executorError)" = true ] && rj result.verdict | grep -q "EXECUTOR ERROR"'
check "a BLOCK is saved too (a fix-only check chains to a full round's BLOCK), replacing the earlier file" 'same "$VF" && grep -qx "verdict: BLOCK" "$VF"'

# From a linked worktree (the Desktop lane, where the Write tool cannot reach the
# git dir): the file lands in THAT worktree's own git dir, never the main one's.
rm -rf "$FX/.git/lettuce"; WT="$T/wt"; g worktree add -q --detach "$WT" "$HEADC"
WGD=$(git -C "$WT" rev-parse --absolute-git-dir)
e2e "$EMITTER" faithful "$WT"
check "a worktree run saved its file (verdictFile $(rj result.verdictFile | head -c 300); $(rj seen.saveErr | head -c 200))" '[ "$(rj result.verdictFile.saved)" = true ]'
check "...in the worktree's own git dir ($WGD/lettuce), byte for byte" 'same "$WGD/lettuce/codex-verdict-$H12.txt"'
check "...and not in the main checkout's" '[ ! -e "$FX/.git/lettuce" ]'

# A lane that ran nothing: the review still returns, the save is reported failed,
# and nextSteps hands over the command, never a hand write.
HARNESS_SAVE=skip e2e "$EMITTER" faithful "$WT"
check "a failed save is reported, not fatal (verdict $(rj result.verdict | head -c 80))" '[ "$(rj result.verdictFile.saved)" = false ] && rj result.verdict | grep -q "^PASS"'
check "...and nextSteps names the save command, not a hand write" 'rj result.nextSteps | grep -q "could NOT save" && rj result.nextSteps | grep -q "verdictFile.command"'
g worktree remove --force "$WT" 2>/dev/null

# The builder alone (CODEX-VERDICT-SAVE-PURE): hostile bytes survive exactly, a
# short write is refused, and nothing is built for a bad head or a non-block.
SLICE="$T/save-slice.cjs"
awk '/CODEX-VERDICT-SAVE-PURE-START/{f=1;next} /CODEX-VERDICT-SAVE-PURE-END/{f=0} f' "$EMITTER" > "$SLICE"
cat >> "$SLICE" <<'SVEOF'
const fs = require('fs'), cp = require('child_process')
const [repo, out] = process.argv.slice(2)
const sha = cp.execFileSync('git', ['-C', repo, 'rev-parse', 'HEAD'], { encoding: 'utf8' }).trim()
const block = "<!-- CODEX-VERDICT v1\nroute: it's \\n \\\\ \\c %s %b $(touch pwned) `touch pwned` \"q\" é\u{1F600}\r\ntargetSHA: " + sha + "\nverdict: PASS\n-->"
fs.writeFileSync(out + '.want', block)
const cmd = cxVerdictSaveCmd(block, sha)
fs.writeFileSync(out + '.cmd', cmd)
const r = cp.spawnSync('bash', [out + '.cmd'], { cwd: repo, encoding: 'utf8' })
const o = cxVerdictSaveOutcome({ exit: r.status, out: r.stdout }, block, sha)
const res = []
res.push('hostile-saved ' + (o.saved ? 'PASS' : 'FAIL ' + JSON.stringify(o) + r.stderr))
res.push('hostile-bytes ' + (o.saved && fs.readFileSync(o.path, 'utf8') === block ? 'PASS' : 'FAIL'))
res.push('one-line ' + (cmd.indexOf('\n') < 0 ? 'PASS' : 'FAIL'))
// The payload's letters stay READABLE (r3's all-octal payload was refused live by the
// auto-mode permission check as obfuscation, cxr-aaea8702b52c547ca228), and nothing a
// shell or printf reads specially is left unescaped.
const payload = (/printf '%b' '([^']*)'/.exec(cmd) || [])[1]
res.push('payload-readable ' + (payload && /CODEX-VERDICT v1/.test(payload) && /verdict: PASS/.test(payload) ? 'PASS' : 'FAIL'))
res.push('payload-inert ' + (payload && !/[$`"%]/.test(payload) && !/\\(?!0[0-7]{3})/.test(payload) ? 'PASS' : 'FAIL'))
res.push('no-bad-sha ' + (cxVerdictSaveCmd(block, 'abc123') === null && cxVerdictSaveCmd(block, sha.toUpperCase()) === null ? 'PASS' : 'FAIL'))
res.push('no-non-block ' + (cxVerdictSaveCmd('hello', sha) === null && cxVerdictSaveCmd(block + '\nx', sha) === null ? 'PASS' : 'FAIL'))
// The outcome reads only a SAVED line with this block's byte count and file.
res.push('outcome-exit ' + (!cxVerdictSaveOutcome({ exit: 1, out: o.path ? 'SAVED 1 x' : '' }, block, sha).saved ? 'PASS' : 'FAIL'))
res.push('outcome-bytes ' + (!cxVerdictSaveOutcome({ exit: 0, out: 'SAVED 3 /g/lettuce/' + cxVerdictFileName(sha) }, block, sha).saved ? 'PASS' : 'FAIL'))
res.push('outcome-path ' + (!cxVerdictSaveOutcome({ exit: 0, out: 'SAVED ' + cxUtf8Len(block) + ' /g/lettuce/codex-verdict-000000000000.txt' }, block, sha).saved ? 'PASS' : 'FAIL'))
res.push('outcome-null ' + (!cxVerdictSaveOutcome(null, block, sha).saved ? 'PASS' : 'FAIL'))
// A short write: the size check refuses and nothing is renamed into place.
const short = cmd.split("' > \"$t\" && n=").join("' | head -c 5 > \"$t\" && n=")
// The earlier, good file for this head is LEFT in place: a failed save must remove
// it (codex r1 on #717: a failed BLOCK save must not leave an earlier PASS standing).
res.push('short-stale-present ' + (o.saved && fs.existsSync(o.path) ? 'PASS' : 'FAIL'))
fs.writeFileSync(out + '.short', short)
res.push('short-mutated ' + (short !== cmd ? 'PASS' : 'FAIL'))
const rs = cp.spawnSync('bash', [out + '.short'], { cwd: repo, encoding: 'utf8' })
res.push('short-refused ' + (rs.status !== 0 && !fs.existsSync(o.path) && /not saved/.test(rs.stderr) ? 'PASS' : 'FAIL rc=' + rs.status))
// No trap (admin-merge-gate's #809 screen refuses one): the failure path itself removes the temp file.
const ldir = o.path ? o.path.replace(/[\\/][^\\/]*$/, '') : ''
res.push('short-no-temp ' + (ldir && fs.readdirSync(ldir).filter((n) => /\.tmp\./.test(n)).length === 0 ? 'PASS' : 'FAIL'))
res.push('no-trap ' + (!/\btrap\b/.test(cmd) ? 'PASS' : 'FAIL'))
// A failing rename (codex fix-only check on #717): the chain removes the temp file too.
const nomv = cmd.split('mv -f "$t" "$f"').join('false')
res.push('mv-mutated ' + (nomv !== cmd ? 'PASS' : 'FAIL'))
fs.writeFileSync(out + '.nomv', nomv)
const rm2 = cp.spawnSync('bash', [out + '.nomv'], { cwd: repo, encoding: 'utf8' })
res.push('mv-fail-no-temp ' + (rm2.status !== 0 && ldir && fs.readdirSync(ldir).filter((n) => /\.tmp\./.test(n)).length === 0 && !/^SAVED/m.test(rm2.stdout || '') ? 'PASS' : 'FAIL rc=' + rm2.status))
res.push('no-injection ' + (!fs.existsSync(repo + '/pwned') ? 'PASS' : 'FAIL'))
console.log(res.join('\n'))
SVEOF
SV=$("$NODE" "$SLICE" "$FX" "$T/sv" 2>&1)
for c in hostile-saved hostile-bytes one-line payload-readable payload-inert no-bad-sha no-non-block outcome-exit outcome-bytes outcome-path outcome-null short-mutated short-stale-present short-refused short-no-temp no-trap mv-mutated mv-fail-no-temp no-injection; do
  if printf '%s\n' "$SV" | grep -q "^$c PASS"; then ok; else bad "save builder: $c — $(printf '%s\n' "$SV" | grep "^$c" | head -c 300)"; fi
done
rm -rf "$FX/.git/lettuce"

# The regression itself: the pre-fix prompt (boundary, then the body, no
# no-skill rule) restored in a copy reproduces the #802 stall under the same
# stub. If this stops reproducing, the stub no longer models the incident and
# the xhigh case above proves nothing.
cp "$EMITTER" "$T/prefix.js"
"$NODE" -e '
  const fs=require("fs"); const f=process.argv[1]; const s=fs.readFileSync(f,"utf8");
  const OLD="const cxCodexPrompt = (reviewText, chunkNote) => CX_FS_BOUNDARY + '"' '"' + CX_NO_SKILL + '"' '"' +";
  const NEW="const cxCodexPrompt = (reviewText, chunkNote) => CX_FS_BOUNDARY + '"' '"' +";
  if (s.split(OLD).length !== 2) process.exit(3);
  fs.writeFileSync(f, s.split(OLD).join(NEW));' "$T/prefix.js"; PF=$?
check "the pre-fix prompt could be restored in a copy" '[ "$PF" = 0 ] && ! cmp -s "$EMITTER" "$T/prefix.js"'
e2e "$T/prefix.js" faithful
check "the pre-fix prompt reproduces the stall: security_review: none" 'rj result.verdictBlock | grep -qx "security_review: none"'
check "...and the stall is now named an executor error, never a silent none" '[ "$(rj result.securityReview.executorError)" = true ]'

# ── LAYER 5: a fix-only check carries earlier refutations (2.7, #894) ───────
# LMZ #980: the fix-only security pass re-read the whole PR, codex raised again
# the Critical/High earlier rounds had refuted, the maxVerifiers cap ran out, and
# a repeat left UNVERIFIED made the block BLOCK at critical 0 / high 0.
# 5a. The pure rule (CODEX-ARGS-PURE + CODEX-FILTER-PURE + CODEX-CARRY-PURE).
cc_slice() { # cc_slice <emitter> <out>
  { awk '/CODEX-ARGS-PURE-START/{f=1;next} /CODEX-ARGS-PURE-END/{f=0} f' "$1"
    awk '/CODEX-FILTER-PURE-START/{f=1;next} /CODEX-FILTER-PURE-END/{f=0} f' "$1"
    awk '/CODEX-CARRY-PURE-START/{f=1;next} /CODEX-CARRY-PURE-END/{f=0} f' "$1"
    cat "$HERE/codex-carry.cases.cjs"; } > "$2"
}
cc_run() { cc_slice "$1" "$T/carry.cjs" && "$NODE" "$T/carry.cjs" 2>&1; }
CC_CASES="match-exact match-rephrased match-path-norm nomatch-other-file nomatch-novel-same-file nomatch-old-plus-new nomatch-escalated match-deescalated nomatch-empty-file nomatch-short plan-repeat-free-cap plan-noprior-is-old plan-novel-first plan-carry-max plan-medium-ignored plan-range-order plan-range-in-deferred plan-range-unknown plan-range-batch-max plan-range-none-main note-batch batch-prompt-one-entry out-refuted out-high out-nosev out-dead out-missing out-dup out-unverifiable rec-unverifiable rec-died rec-real rec-carried next-dedupe next-order next-cap next-shape note-names note-open note-empty args-needs-fullrun args-shape args-extra-key args-too-many args-ok prompt-earlier-safe"
CC=$(cc_run "$EMITTER")
for c in $CC_CASES; do
  if printf '%s\n' "$CC" | grep -q "^$c PASS"; then ok; else bad "carry rule: $c — $(printf '%s\n' "$CC" | grep "^$c" | head -c 300)$(printf '%s' "$CC" | grep -q PASS || printf '%s' "$CC" | head -c 400)"; fi
done

# 5b. End to end: a fix-only check of a fix commit after the full round's head.
printf 'export function verify(token: string, secret: string) {\n  return token === secret\n}\n' > "$FX/src/auth/session.ts"
g add -A && g commit -q -m "fix: strict equality"
FIXC=$(g rev-parse HEAD)
FTGT="range:$HEADC..$FIXC"
SF=src/auth/session.ts
# Six repeats of earlier refutations (one reworded), and one NOVEL finding in the SAME file.
P1='token comparison uses loose equality so a numeric token bypasses verify'
P2='verify accepts an empty secret and grants every session'
P3='string comparison of token and secret is not constant time, a timing attack'
P4='session token never expires, so a stolen token stays valid forever'
P5='verify does not check the token signature before trusting its claims'
P6='secret is read from the request instead of server configuration'
R1='loose equality in the token comparison lets a numeric token bypass verify'
NOVEL='NOVEL: verify writes the raw secret to stdout on every call'
CC_SEC=$("$NODE" -e '
  const [sf, ...iss] = process.argv.slice(1)
  console.log(JSON.stringify(iss.map((issue, k) => ({ severity: "HIGH", file: sf, line: 2, issue, evidence: "e" + k }))))' \
  "$SF" "$R1" "$P2" "$P3" "$P4" "$P5" "$P6" "$NOVEL")
CC_PRIOR=$("$NODE" -e '
  const [sf, ...iss] = process.argv.slice(1)
  console.log(JSON.stringify(iss.map((issue) => ({ severity: "HIGH", file: sf, issue, why: "REFUTED: the earlier round read the code" }))))' \
  "$SF" "$P1" "$P2" "$P3" "$P4" "$P5" "$P6")
FIXARGS='"fullRun":"cxr-0123456789abcdef0123","base":"'"$BASE"'","fullFindings":[],"maxVerifiers":4'
fe2e() { # fe2e <emitter> <args json> [env...] -> $T/r.json
  local em="$1" a="$2"; shift 2
  env "$@" HARNESS_ARGS="$a" HARNESS_SEC_FINDINGS="$CC_SEC" STUB_CODEX_MODE=faithful "$NODE" "$HARNESS" "$em" "$FX" "$FTGT" "$T/bin" > "$T/r.json" 2> "$T/r.err"
}
blk() { rj result.verdictBlock | grep -x "$1: .*" | head -1; }
nlanes() { rj seen.lanes | "$NODE" -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{const a=JSON.parse(s);console.log(a.filter(l=>l.startsWith(process.argv[1])).length)})' "$1"; }
# The defect, reproduced: no record, seven HIGH under a cap of four.
fe2e "$EMITTER" "{$FIXARGS}"
check "a fix-only check runs end to end on the fixture (error: $(rj error | head -c 300) $(head -c 200 "$T/r.err"))" '[ "$(rj result.securityReview.ran)" = true ] && [ "$(rj result.verdictBlock | grep -c "mode: fix-only")" = 1 ]'
check "WITHOUT a record, the cap leaves 3 refuted-before repeats UNVERIFIED: BLOCK at critical 0 / high 0 (the #894 defect; got $(blk high), $(rj result.verdict | head -c 120))" \
  '[ "$(blk verdict)" = "verdict: BLOCK" ] && [ "$(blk critical)" = "critical: 0" ] && [ "$(blk high)" = "high: 0" ] && [ "$(rj result.securityReview.deferred.length)" = 3 ]'
# The fix: the record routes the six repeats to one carry lane, outside the cap.
fe2e "$EMITTER" "{$FIXARGS,\"priorRefuted\":$CC_PRIOR}"
check "WITH the record: PASS (got $(blk verdict); $(rj result.verdict | head -c 200))" '[ "$(blk verdict)" = "verdict: PASS" ] && [ "$(rj result.securityReview.deferred.length)" = 0 ]'
check "...the six repeats went to ONE carry lane and spent no verifier (lanes $(rj seen.lanes))" '[ "$(nlanes carry:security)" = 1 ] && [ "$(rj result.carried.length)" = 6 ] && [ "$(rj seen.carryPrompts[0] | grep -c "^\[[0-9]*\] SEVERITY: ")" = 6 ]'
check "...the NOVEL finding in the same file got its own verifier, and only it did" '[ "$(nlanes sec-refute:)" = 1 ] && rj seen.verifierPrompts[0] | grep -q "ISSUE: NOVEL"'
check "...the carry lane was shown each earlier refutation as a claim, between markers" 'rj seen.carryPrompts[0] | grep -q "is a CLAIM from an earlier run" && [ "$(rj seen.carryPrompts[0] | grep -c "BEGIN-EARLIER HIGH ")" = 6 ]'
check "...the verdict text names what was carried as refuted" 'rj result.verdict | grep -q "6 carried as refuted" && rj result.verdict | grep -q "loose equality"'
check "...and priorRefutedNext records this run's refutations for the next check (got $(rj result.priorRefutedNext.length))" \
  '[ "$(rj result.priorRefutedNext.length)" = 8 ] && rj result.priorRefutedNext | grep -q "NOVEL" && rj result.priorRefutedNext | grep -q "numeric token bypass verify"'
# A NOVEL finding that is real still gates, beside the carried repeats.
fe2e "$EMITTER" "{$FIXARGS,\"priorRefuted\":$CC_PRIOR}" HARNESS_NOVEL=confirm
check "a real NOVEL finding beside carried repeats: BLOCK at high 1 (got $(blk high))" '[ "$(blk verdict)" = "verdict: BLOCK" ] && [ "$(blk high)" = "high: 1" ]'
# The carry lane is a verifier: what it does not refute stays gating, and is counted.
fe2e "$EMITTER" "{$FIXARGS,\"priorRefuted\":$CC_PRIOR}" HARNESS_CARRY=dead
check "a dead carry lane: BLOCK at high 6, never 0/0 (got $(blk high))" '[ "$(blk verdict)" = "verdict: BLOCK" ] && [ "$(blk high)" = "high: 6" ] && rj result.verdict | grep -q "6 NOT refuted again"'
fe2e "$EMITTER" "{$FIXARGS,\"priorRefuted\":$CC_PRIOR}" HARNESS_CARRY=lie
check "a carry lane that says REFUTED with no severity clears nothing: BLOCK at high 6 (got $(blk high))" '[ "$(blk verdict)" = "verdict: BLOCK" ] && [ "$(blk high)" = "high: 6" ]'
# LMZ 2a (cxr-a5efbf76e52cacf48083): a NOVEL High in a file the fix range did not
# touch (apps/web/middleware.ts here; vended canon there), raised FIRST, with four
# in-range findings filling the cap. It used to be deferred: BLOCK at 0/0.
CC_OUT=$("$NODE" -e '
  const [sf, ...iss] = process.argv.slice(1)
  console.log(JSON.stringify([{ severity: "HIGH", file: "apps/web/middleware.ts", line: 2, issue: "OUTSIDE: middleware returns null for every request", evidence: "eo" }]
    .concat(iss.map((issue, k) => ({ severity: "HIGH", file: sf, line: 2, issue, evidence: "e" + k })))))' \
  "$SF" "in-range claim one about verify" "in-range claim two about tokens" "in-range claim three about secrets" "in-range claim four about sessions")
oe2e() { local em="$1"; shift; env "$@" HARNESS_ARGS="{$FIXARGS}" HARNESS_SEC_FINDINGS="$CC_OUT" STUB_CODEX_MODE=faithful "$NODE" "$HARNESS" "$em" "$FX" "$FTGT" "$T/bin" > "$T/r.json" 2> "$T/r.err"; }
oe2e "$EMITTER"
check "an out-of-range High past the cap is VERIFIED in the batch lane, not left UNVERIFIED: PASS when refuted (got $(blk verdict); $(rj result.verdict | head -c 200))" \
  '[ "$(blk verdict)" = "verdict: PASS" ] && [ "$(rj result.securityReview.deferred.length)" = 0 ] && [ "$(rj result.batched.length)" = 1 ] && [ "$(nlanes batch:security)" = 1 ]'
check "...the cap went to the four in-range findings first, though codex listed the out-of-range one first" \
  '[ "$(nlanes sec-refute:)" = 4 ] && ! rj seen.verifierPrompts | grep -q "OUTSIDE: middleware" && rj seen.batchPrompts[0] | grep -q "OUTSIDE: middleware"'
check "...and the verdict text names it" 'rj result.verdict | grep -q "OUTSIDE THE FIX RANGE" && rj result.verdict | grep -q "1 refuted"'
oe2e "$EMITTER" HARNESS_BATCH=confirm
check "...and a REAL out-of-range High still blocks, counted: BLOCK at high 1 (got $(blk high))" '[ "$(blk verdict)" = "verdict: BLOCK" ] && [ "$(blk high)" = "high: 1" ]'

# 5c. THE MUTANTS. Each one reverts a piece of the rule in a COPY; the case named
# must go red, or that piece is untested.
cc_mut() { # cc_mut <name> <old> <new> -> $T/mut.js; 0 when the copy differs
  cp "$EMITTER" "$T/mut.js"
  "$NODE" -e 'const fs=require("fs");const [f,o,n]=process.argv.slice(1);const s=fs.readFileSync(f,"utf8");if(s.split(o).length!==2)process.exit(3);fs.writeFileSync(f,s.split(o).join(n))' "$T/mut.js" "$2" "$3" \
    && ! cmp -s "$EMITTER" "$T/mut.js" || { bad "mutant $1 could not be applied"; return 1; }
}
cc_red_pure() { # cc_red_pure <name> <case>: the pure case must fail on the mutant
  local o; o=$(cc_run "$T/mut.js")
  if printf '%s\n' "$o" | grep -q "^$2 PASS"; then bad "mutant $1 SURVIVED: $2 still passes"; else ok; fi
}
# (a) routing off: every repeat takes the cap again, and the block is the #894 BLOCK.
if cc_mut no-carry 'const p = pri.find((q) => cxCarryMatch(f, q))' 'const p = undefined'; then
  fe2e "$T/mut.js" "{$FIXARGS,\"priorRefuted\":$CC_PRIOR}"
  if [ "$(blk verdict)" = "verdict: PASS" ]; then bad "mutant no-carry SURVIVED: the e2e still passes"; else ok; fi
  cc_red_pure no-carry plan-repeat-free-cap
fi
# (b) the match rule loosened: a NOVEL finding in the same file rides an old refutation.
if cc_mut match-anything 'return shared >= CX_CARRY_MIN_SHARED && union > 0 && shared / union >= CX_CARRY_MIN_JACCARD' 'return true'; then
  fe2e "$T/mut.js" "{$FIXARGS,\"priorRefuted\":$CC_PRIOR}"
  if [ "$(nlanes sec-refute:)" = 1 ]; then bad "mutant match-anything SURVIVED: the NOVEL finding still got its own verifier"; else ok; fi
  cc_red_pure match-anything nomatch-novel-same-file
fi
if cc_mut containment 'shared / union >= CX_CARRY_MIN_JACCARD' 'shared / Math.min(A.size, B.size) >= CX_CARRY_MIN_JACCARD'; then cc_red_pure containment nomatch-old-plus-new; fi
if cc_mut any-file "if (a === '' || a !== cxNormPath(p.file)) return false" "if (a === '') return false"; then cc_red_pure any-file nomatch-other-file; fi
if cc_mut escalation "if (f.severity === 'CRITICAL' && p.severity !== 'CRITICAL') return false" ''; then cc_red_pure escalation nomatch-escalated; fi
# (c) the carry lane's answer read loosely: an unadjudicated repeat clears.
if cc_mut lax-outcome 'outcome: secVerdictOutcome(hits[0])' "outcome: 'refuted'"; then
  fe2e "$T/mut.js" "{$FIXARGS,\"priorRefuted\":$CC_PRIOR}" HARNESS_CARRY=lie
  if [ "$(blk verdict)" = "verdict: PASS" ]; then ok; else bad "mutant lax-outcome: expected the e2e to be fooled (PASS), got $(blk verdict) — the lie case is not discriminating"; fi
  cc_red_pure lax-outcome out-nosev
fi
if cc_mut dead-clears "if (hits.length !== 1) out.push({ outcome: 'unadjudicated'" "if (hits.length !== 1) out.push({ outcome: 'refuted'"; then
  fe2e "$T/mut.js" "{$FIXARGS,\"priorRefuted\":$CC_PRIOR}" HARNESS_CARRY=dead
  if [ "$(blk high)" = "high: 6" ]; then bad "mutant dead-clears SURVIVED: a dead lane still gates"; else ok; fi
  cc_red_pure dead-clears out-dead
fi
# (d) the cap not given to the novel findings first.
if cc_mut overflow-first 'const queue = novelIn.concat(novelOut, overflow)' 'const queue = overflow.concat(novelIn, novelOut)'; then cc_red_pure overflow-first plan-novel-first; fi
# (e) the fix range (LMZ 2a): out-of-range first in the cap; no batch lane; in-range batched.
if cc_mut out-first 'const queue = novelIn.concat(novelOut, overflow)' 'const queue = novelOut.concat(novelIn, overflow)'; then cc_red_pure out-first plan-range-order; fi
if cc_mut no-batch 'if (!cxInRange(f, rangeFiles) && batch.length < CX_CARRY_MAX)' 'if (false)'; then
  oe2e "$T/mut.js"
  if [ "$(blk verdict)" = "verdict: PASS" ]; then bad "mutant no-batch SURVIVED: the out-of-range e2e still passes"; else ok; fi
fi
if cc_mut batch-in-range 'if (!cxInRange(f, rangeFiles) && batch.length < CX_CARRY_MAX)' 'if (batch.length < CX_CARRY_MAX)'; then cc_red_pure batch-in-range plan-range-in-deferred; fi
if cc_mut nofile-batches "!(rangeFiles instanceof Set) || cxNormPath(f && f.file) === '' ||" '!(rangeFiles instanceof Set) ||'; then cc_red_pure nofile-batches plan-range-unknown; fi

echo "codex-security-pass tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
