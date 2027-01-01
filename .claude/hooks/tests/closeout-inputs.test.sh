#!/usr/bin/env bash
# closeout-inputs.test.sh — the REAL helper, on a REAL git fixture, with a stub `gh`,
# judged by close-out.js's OWN pure functions (LCX 1.9h, #477 / #555; 2.0: LCX 1.9r,
# #597, #602, #592).
#
# The e2e (closeout-no-require.e2e.cjs) builds bundles in node. That proves the
# script judges a well-formed bundle; it cannot prove the bash helper PRINTS one.
# This drives the bash end: carry bytes with backticks and multibyte text through
# the helper's JSON escaping and its sha256sum, a 120 KB HANDOFF hashed as a copy and
# as an appended delta, a 12 KB PR body reduced to the lines a judge reads, and a gh
# failure recorded rather than dropped — each then parsed by closeoutCarryArg /
# closeoutParseInputs / closeoutJudgeEvidence / closeoutHandoffCheck.
#
# 2.0 adds: the DRAIN (what it removes, what it must keep byte for byte, the lock, a
# failed fetch, undo, append), the CARRIED grammar's bash ≡ JS parity corpus, the v2
# base64 envelope under its budget (a 47-id queue, 100 KB of inputs, an over-budget
# bundle), post's REST file list with rename OLD paths (#592) and its id high-water,
# and no-PR prep (#602): every refusal, its bundle, and its equality with PR-mode prep.
#
# Usage: bash closeout-inputs.test.sh   (exit 0 = all pass). Needs git and node.
set -u
export LC_ALL=C
HOOKS="$(cd "$(dirname "$0")/.." && pwd)"
HELPER="$HOOKS/closeout-inputs.sh"
EMITTER="$HOOKS/../workflows/close-out.js"
pass=0; fail=0
ok()  { pass=$((pass+1)); }
bad() { fail=$((fail+1)); echo "FAIL: $1"; }
# chk <name> <command…>: pass when the command succeeds
chk() { local n="$1"; shift; if "$@"; then ok; else bad "$n"; fi; }

NODE=""
for _c in node nodejs; do command -v "$_c" >/dev/null 2>&1 && { NODE="$_c"; break; }; done
[ -n "$NODE" ] || { echo "closeout-inputs: 0 passed, 1 failed"; echo "FAIL: no node interpreter"; exit 1; }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
# The judges, sliced from the emitter exactly as run.sh slices them.
awk '/CLOSEOUT-ARGS-PURE-START/{f=1;next} /CLOSEOUT-ARGS-PURE-END/{f=0} f' "$EMITTER" > "$T/judge.cjs"
cat >> "$T/judge.cjs" <<'JEOF'
const fs = require('fs')
const crypto = require('crypto')
const [what, a1, a2, a3, a4] = process.argv.slice(2)
const say = (b, m) => console.log((b ? 'OK ' : 'NO ') + m)
const line2 = (raw) => raw.replace(/\r/g, '').split('\n')[1] || ''
const decode = (raw) => JSON.parse(Buffer.from(line2(raw), 'base64').toString('utf8'))
if (what === 'carry') {            // a1 = helper stdout file, a2 = the original carry file
  const j = JSON.parse(fs.readFileSync(a1, 'utf8'))
  const c = closeoutCarryArg(j)
  const p = c.ok ? parseCarry(c.text) : { ok: false }
  const orig = fs.readFileSync(a2, 'utf8').split('\n').filter(Boolean).map((l) => JSON.parse(l))
  say(c.ok && p.ok && JSON.stringify(p.entries) === JSON.stringify(orig), 'carry-roundtrip ' + (c.error || p.error || ''))
  const m = Object.assign({}, j, { text: j.text.replace('`', "'") })
  say(!closeoutCarryArg(m).ok && /NOT passed verbatim/.test(closeoutCarryArg(m).error), 'carry-mangled-refused')
} else if (what === 'absent') {
  const c = closeoutCarryArg(JSON.parse(fs.readFileSync(a1, 'utf8')))
  say(c.ok && c.absent === true, 'carry-absent')
} else if (what === 'p671') {       // #671: the consent grant and the carryFiled id grammar
  // Here as well as in run.sh, so the mutation battery (whose lanes are e2e/inp) sees them.
  const g = (l) => galleryConsentGranted({ exists: true, firstLine: l })
  say(!g('gallery-consent on hold') && !g('gallery-consent on false') && !g('gallery-consent onward') && !g('gallery-consent on\tpending'), 'p671-consent-denies')
  say(g('gallery-consent on') && g('gallery-consent on  # note') && g('  gallery-consent on  '), 'p671-consent-grants')
  const thr = (id) => { try { normalizeCloseoutArgs({ pr: 1, mode: 'prep', carryFiled: [{ id, outcome: 'resolved', note: 'n' }] }); return false } catch (e) { return /queue id like C230-1/.test(e.message) } }
  say(thr('C1-1$(id)') && thr('C1-1;id') && thr('C1-1 C2-1') && thr('a') && !thr(' C1-1 '), 'p671-carryfiled-grammar')
} else if (what === 'drained-arg') { // a1 = carry json printed after a drain
  const c = closeoutCarryArg(JSON.parse(fs.readFileSync(a1, 'utf8')))
  say(c.ok && c.drained.join(',') === a2, 'carry-arg-drained ' + JSON.stringify(c).slice(0, 200))
} else if (what === 'post') {      // a1 = bundle file, a2 = carry json file, a3 = pr
  const raw = fs.readFileSync(a1, 'utf8')
  const carry = closeoutCarryArg(JSON.parse(fs.readFileSync(a2, 'utf8')))
  const p = closeoutParseInputs(raw, 'post', Number(a3))
  const j = closeoutJudgeEvidence('post', { pr: Number(a3) }, { inputs: raw }, carry)
  say(p.ok, 'post-bundle-verifies ' + (p.error || ''))
  say(j.ok && j.routerOk && j.rigor === 'full' && j.files.includes('docs/orchestration/HANDOFF.md') && !j.files.includes('db/schema.sql'), 'post-router-and-files ' + JSON.stringify(j).slice(0, 300))
  say(j.ok && closeoutRecordAccounted(j.pv.body) && /<!-- CODEX-VERDICT/.test(j.comments), 'post-big-body-lines ' + JSON.stringify(j.pv && j.pv.body).slice(0, 200))
  say(j.ok && j.carry.ok && j.carry.entries.length === 1, 'post-carry-matches ' + JSON.stringify(j.carry).slice(0, 200))
  say(raw.length < 4000 && /^closeout-inputs v2 sha256=[0-9a-f]{64} bytes=\d+$/.test(raw.split('\n')[0]) && /^[A-Za-z0-9+/=]+$/.test(line2(raw)), 'post-bundle-small-and-safe ' + raw.length)
  const l2 = line2(raw); const flip = l2.slice(0, 10) + (l2[10] === 'A' ? 'B' : 'A') + l2.slice(11)
  say(!closeoutParseInputs(raw.replace(l2, flip), 'post', Number(a3)).ok, 'post-mangled-refused')
  // A copy that wraps line 2 and gains CRs is the same bytes; an HTML-escaped one is not.
  const wrapped = raw.split('\n')[0] + '\r\n' + l2.slice(0, 40) + '\r\n' + l2.slice(40, 90) + ' \n' + l2.slice(90) + '\n'
  say(closeoutParseInputs(wrapped, 'post', Number(a3)).ok, 'post-wrapped-line2-accepted')
  say(!closeoutParseInputs(raw, 'post', Number(a3) + 1).ok, 'post-other-pr-refused')
  say(!closeoutParseInputs(raw, 'prep', Number(a3)).ok, 'post-as-prep-refused')
  // Both decode paths give the same JSON: the hand-written one and atob/TextDecoder.
  say(closeoutB64Decode(l2, true) === closeoutB64Decode(l2) && closeoutB64Decode(l2) === Buffer.from(l2, 'base64').toString('utf8'), 'post-decoders-agree')
} else if (what === 'ghfail') {
  const raw = fs.readFileSync(a1, 'utf8')
  const j = closeoutJudgeEvidence('post', { pr: Number(a3) }, { inputs: raw }, { ok: true, supplied: false })
  say(closeoutParseInputs(raw, 'post', Number(a3)).ok && j.ok === false && /could not read PR/.test(j.evidence), 'ghfail-recorded-not-dropped ' + JSON.stringify(j).slice(0, 200))
} else if (what === 'router') {   // a1 = bundle, a2 = expected rigor or 'error:<regex>'
  const d = decode(fs.readFileSync(a1, 'utf8'))
  if (a2.startsWith('error:')) say(d.router && d.router.ok === false && new RegExp(a2.slice(6)).test(d.router.error), 'router-' + a3 + ' ' + JSON.stringify(d.router))
  else say(d.router && d.router.ok === true && d.router.rigor === a2, 'router-' + a3 + ' ' + JSON.stringify(d.router))
} else if (what === 'prep') {      // a1 = bundle, a2 = carry json, a3 = JSON of { pr, handoffPath?, handoffDelta? }
  const raw = fs.readFileSync(a1, 'utf8')
  const o = JSON.parse(a3)
  const j = closeoutJudgeEvidence('prep', o, { inputs: raw }, closeoutCarryArg(JSON.parse(fs.readFileSync(a2, 'utf8'))))
  const hc = closeoutHandoffCheck(o, j)
  console.log('HANDOFF ' + (hc && hc.ok ? 'ok' : 'bad') + ' ' + (hc ? hc.evidence : 'none'))
  say(j.ok && j.target.ok, 'prep-target ' + JSON.stringify(j.target || j.evidence))
  say(j.ok && j.baseCarried.get('C450-1') === 'RESOLVED' && !j.baseCarried.has('C1-1') && j.files.includes('docs/orchestration/records/handoff/feat-x.md'), 'prep-carried-and-diff')
  // #862: the frozen-history list rides, and a records-only branch touched none of it
  say(j.ok && Array.isArray(j.frozenTouched) && j.frozenTouched.length === 0, 'prep-frozen-none ' + JSON.stringify(j.frozenTouched))
  say(j.ok && /^[0-9a-f]{40}$/.test(j.headSha) && /^[0-9a-f]{40}$/.test(j.mergeBaseSha), 'prep-identity-shas')
} else if (what === 'frozen') {    // a1 = a prep bundle whose branch appended to frozen HANDOFF.md (#862)
  const raw = fs.readFileSync(a1, 'utf8')
  const j = closeoutJudgeEvidence('prep', { pr: 78 }, { inputs: raw }, { ok: true, supplied: false })
  const v = closeoutPrepVerify({ ok: true, files: j.files, dirty: [], body: 'Close-out: no decisions or observations', pr: 78, metaChore: true, frozenTouched: j.frozenTouched })
  // #867: docs/quote.md only QUOTES the marker (as canon's CHANGELOG.md does) and is not frozen
  say(j.ok && Array.isArray(j.frozenTouched) && j.frozenTouched.includes('docs/orchestration/HANDOFF.md') &&
    !j.frozenTouched.includes('docs/quote.md') && v.status === 'FAILED' && /frozen history/.test(v.evidence), 'frozen-touched ' + JSON.stringify(j.frozenTouched) + ' ' + v.evidence)
} else if (what === 'parity') {    // a1 = bundle (prep), a2 = the corpus log, a3 = csv of ids
  const d = decode(fs.readFileSync(a1, 'utf8'))
  const bash = new Map(d.baseCarried)
  const js = carriedIds(fs.readFileSync(a2, 'utf8'))
  const ids = a3.split(',')
  const bad = ids.filter((id) => bash.get(id) !== js.get(id)).map((id) => `${id}: bash=${bash.get(id)} js=${js.get(id)}`)
  say(bad.length === 0, 'grammar-parity ' + bad.join('; '))
  const want = JSON.parse(a4)
  const off = Object.keys(want).filter((id) => (js.get(id) || null) !== want[id]).map((id) => `${id}: want ${want[id]} got ${js.get(id)}`)
  say(off.length === 0, 'grammar-expected ' + off.join('; '))
} else if (what === 'noprep') {    // a1 = bundle, a2 = carry json, a3 = JSON args
  const raw = fs.readFileSync(a1, 'utf8')
  const o = JSON.parse(a3)
  const j = closeoutJudgeEvidence('prep', o, { inputs: raw }, closeoutCarryArg(JSON.parse(fs.readFileSync(a2, 'utf8'))))
  say(j.ok && j.target.ok, 'noprep-target ' + JSON.stringify(j.target || j.evidence))
  say(!closeoutParseInputs(raw, 'prep', { pr: 5 }).ok, 'noprep-bundle-not-a-pr-bundle')
  say(!closeoutParseInputs(raw, 'prep', Object.assign({}, o, { base: 'origin/other' })).ok, 'noprep-other-base-refused')
  // #671: the deferral needs the TRUE line the caller's args give (here: none, from [] / []).
  const v = closeoutPrepVerify({ ok: true, pr: null, noPr: true, head: o.head, metaChore: false, files: j.files, dirty: j.dirty, body: '',
    recordLine: closeoutRecordLine({ decisions: [], observations: [] }), pendingIds: [], branchCarried: new Map(), frozenTouched: j.frozenTouched })
  say(v.status === 'DONE' && /DEFERRED/.test(v.evidence), 'noprep-verify-slug-and-deferred-body ' + JSON.stringify(v))
  // ...and entries SUPPLIED (no line exists for them) that are not in the diff FAIL, never defer.
  const vs = closeoutPrepVerify({ ok: true, pr: null, noPr: true, head: o.head, metaChore: false, files: j.files, dirty: j.dirty, body: '',
    recordLine: closeoutRecordLine({ decisions: [{ title: 't', body: 'b' }], observations: [] }), pendingIds: [], branchCarried: new Map() })
  say(vs.status === 'FAILED' && /never deferred/.test(vs.evidence), 'noprep-supplied-entries-fail ' + JSON.stringify(vs))
  // ...and the PR-mode re-run, once the PR exists, accepts the same slug-named record (DX-15).
  const v2 = closeoutPrepVerify({ ok: true, pr: 9, head: o.head, metaChore: false, files: j.files, dirty: j.dirty,
    body: 'Close-out: no decisions or observations', pendingIds: [], branchCarried: new Map(), frozenTouched: j.frozenTouched })
  say(v2.status === 'DONE', 'pr-mode-accepts-noprep-record ' + JSON.stringify(v2))
  // post accepts it from the merged PR's own file list.
  const a = closeoutArtifactCheck({ ok: true, pr: 9, state: 'MERGED', headRefName: o.head, body: 'Close-out: no decisions or observations', files: j.files })
  say(a.status === 'DONE', 'post-accepts-noprep-record ' + JSON.stringify(a).slice(0, 200))
} else if (what === 'same-facts') { // a1 = PR-mode bundle, a2 = no-PR bundle: the facts are identical
  const x = decode(fs.readFileSync(a1, 'utf8')), y = decode(fs.readFileSync(a2, 'utf8'))
  const keys = ['headBranch', 'headSha', 'baseTipSha', 'mergeBaseSha', 'baseCarried', 'branchCarried', 'branchDiff', 'branchDiffCount', 'branchDiffSha256', 'porcelain', 'handoff', 'carry', 'errors']
  const diff = keys.filter((k) => JSON.stringify(x[k]) !== JSON.stringify(y[k]))
  say(diff.length === 0, 'noprep-equals-pr-mode-facts ' + diff.map((k) => `${k}: ${JSON.stringify(x[k])} vs ${JSON.stringify(y[k])}`).join('; ').slice(0, 400))
} else if (what === 'hist') {      // a1 = post bundle, a2 = carry json, a3 = pr
  const raw = fs.readFileSync(a1, 'utf8')
  const j = closeoutJudgeEvidence('post', { pr: Number(a3) }, { inputs: raw }, closeoutCarryArg(JSON.parse(fs.readFileSync(a2, 'utf8'))))
  const added = j.ok ? carryNewEntries(j.carry.entries, Number(a3), ['old drained finding', 'brand new'], 'D', j.history) : []
  say(j.ok && j.history.ids.includes('C77-1') && j.history.findings.includes('old drained finding'), 'post-history-read ' + JSON.stringify(j.history || j.evidence))
  say(added.length === 1 && added[0].finding === 'brand new' && added[0].id === 'C77-2', 'post-high-water-fresh-id ' + JSON.stringify(added))
} else if (what === 'noarg') {     // a1 = bundle, a2 = mode, a3 = pr, a4 = csv of the queue's ids
  // LMZ 12.0 on #597: NO args.carry. The bundle's own ids are the queue, under its sha256.
  const j = closeoutJudgeEvidence(a2, { pr: Number(a3) }, { inputs: fs.readFileSync(a1, 'utf8') }, closeoutCarryArg(undefined))
  say(j.ok && j.carry.ok && j.carry.fromBundle === true && j.carry.entries.map((e) => e.id).join(',') === a4, 'noarg-' + a2 + '-ids ' + JSON.stringify(j.carry || j.evidence).slice(0, 300))
} else if (what === 'noarg-hist') { // a1 = post bundle, a2 = pr: this PR's QUEUED text is seen without args.carry
  const j = closeoutJudgeEvidence('post', { pr: Number(a2) }, { inputs: fs.readFileSync(a1, 'utf8') }, closeoutCarryArg(undefined))
  const added = j.ok ? carryNewEntries(j.carry.entries, Number(a2), ['queued text', 'brand new'], 'D', j.history) : []
  say(added.length === 1 && added[0].finding === 'brand new' && added[0].id === 'C77-2', 'noarg-post-skips-queued-text ' + JSON.stringify(added.length ? added : j))
} else if (what === 'noarg-bad') { // a1 = prep bundle whose queue has a line the helper cannot read
  const j = closeoutJudgeEvidence('prep', { pr: 78 }, { inputs: fs.readFileSync(a1, 'utf8') }, closeoutCarryArg(undefined))
  say(j.ok && !j.carry.ok && /1 line\(s\) that are not a well-formed/.test(j.carry.error), 'noarg-bad-line-refused ' + JSON.stringify(j.carry || j.evidence).slice(0, 300))
} else if (what === 'budget-over') { // a1 = bundle
  const raw = fs.readFileSync(a1, 'utf8')
  const p = closeoutParseInputs(raw, 'prep', { pr: 78 })
  say(line2(raw).length <= CLOSEOUT_RELAY_BUDGET, 'budget-relay-still-bounded ' + line2(raw).length)
  say(!p.ok && /over the relay budget/.test(p.error) && /FALLBACK/.test(p.error) && /gh issue create/.test(p.error) && !/may proceed/.test(p.error), 'budget-over-fails-closed ' + (p.error || '').slice(0, 300))
} else if (what === 'under') {     // a1 = bundle, a2 = label
  const raw = fs.readFileSync(a1, 'utf8')
  say(line2(raw).length <= CLOSEOUT_RELAY_BUDGET && closeoutParseInputs(raw, 'prep', { pr: 78 }).ok, 'under-budget-' + a2 + ' ' + line2(raw).length)
} else if (what === 'versions') {  // a1 = a v2 bundle: rebuild it as v1 and as v3
  const raw = fs.readFileSync(a1, 'utf8')
  const d = decode(raw); d.v = 1
  d.baseCarried = (d.baseCarried || []).map(([id, oc]) => `CARRIED ${id} (from PR #${id.slice(1).split('-')[0]}): f — ${oc}: n`)
  d.branchCarried = []
  const j1 = JSON.stringify(d)
  const v1 = `closeout-inputs v1 sha256=${crypto.createHash('sha256').update(j1, 'utf8').digest('hex')}\n${j1}\n`
  const p1 = closeoutParseInputs(v1, 'prep', { pr: 78 })
  say(p1.ok && /v1 inputs bundle/.test(p1.note) && p1.data.baseCarried.length === 1, 'v1-accepted-with-note ' + JSON.stringify(p1).slice(0, 200))
  const v3 = raw.replace('closeout-inputs v2 ', 'closeout-inputs v3 ')
  const p3 = closeoutParseInputs(v3, 'prep', { pr: 78 })
  say(!p3.ok && /v3 bundle/.test(p3.error) && /v1 and v2/.test(p3.error), 'v3-refused ' + (p3.error || ''))
} else if (what === 'records') {   // a1 = post bundle, a2 = pr, a3 = records pr, a4 = expect DONE|QUEUED
  const raw = fs.readFileSync(a1, 'utf8')
  const o = normalizeCloseoutArgs({ pr: Number(a2), metaChore: true, artifacts: { filedElsewhere: '#' + a3 } })
  const j = closeoutJudgeEvidence('post', o, { inputs: raw }, closeoutCarryArg(undefined))
  const a = j.ok ? closeoutArtifactCheck({ ok: true, pr: o.pr, state: j.pv.state, body: j.pv.body, metaChore: true, files: j.files,
    headRefName: j.pv.headRefName, baseRefName: j.pv.baseRefName, recordsPr: o.recordsPr, records: j.records,
    mergedAt: typeof j.pv.mergedAt === 'string' ? j.pv.mergedAt : '' }) : { status: 'NOJUDGE', evidence: j.evidence }
  say(a.status === a4, 'records-' + a4 + ' ' + JSON.stringify({ a, r: j.records }).slice(0, 500))
} else if (what === 'exec') {      // a1 = bundle, a2 = mode, a3 = pr, a4 = expected: ok | stale | absent
  const j = closeoutJudgeEvidence(a2, { pr: Number(a3) }, { inputs: fs.readFileSync(a1, 'utf8') }, closeoutCarryArg(undefined))
  const c = j.ok ? closeoutExecutorCheck(CLOSEOUT_EXECUTOR_VERSION, j.executor) : { ok: null, evidence: j.evidence }
  const want = a4 === 'stale' ? (c.ok === false && /STALE EXECUTOR/.test(c.evidence) && /scriptPath/.test(c.evidence))
    : a4 === 'absent' ? (c.ok === true && j.executor.absent === true) : (c.ok === true && j.executor.version === CLOSEOUT_EXECUTOR_VERSION)
  say(want, 'exec-' + a2 + '-' + a4 + ' ' + JSON.stringify({ c, e: j.executor }).slice(0, 400))
} else if (what === 'slug') {      // a1 = branch name, a2 = the helper's key file name
  say(a2 === closeoutSlug(a1) + '-' + a3 + '.json', 'slug-parity ' + a2 + ' vs ' + closeoutSlug(a1))
}
JEOF

# ── a stub gh, first on PATH, asserted to be the one that runs (memory: a stub that
# loses to the real binary runs real calls) ─────────────────────────────────────
mkdir -p "$T/bin"
cat > "$T/bin/gh" <<'GHEOF'
#!/usr/bin/env bash
# Answers what closeout-inputs.sh asks, from files under $GHSTUB. The --jq the
# helper passes is gh's; here the SAME projection is done from fixture files, and
# the body/comment line filter is applied with the helper's own pattern.
case " $* " in
  *" --version "*) echo "gh stub"; exit 0 ;;
esac
[ -n "${GHSTUB_FAIL:-}" ] && { echo "HTTP 502: stub outage" >&2; exit 1; }
# Reads fail, writes succeed: a script that edits after a failed read is then SEEN.
[ -n "${GHSTUB_FAIL_READ:-}" ] && case "$*" in "pr view"*) echo "HTTP 502: read outage" >&2; exit 1 ;; esac
# Another worktree appending to the queue WHILE the helper runs (codex r1 on #577).
[ -n "${GHSTUB_APPEND:-}" ] && printf '%s\n' '{"id":"C999-1","pr":999,"date":"d","finding":"appended mid-run"}' >> "$GHSTUB_APPEND"
# filt <file>: the judged lines, folded the way the helper's gh jq folds them: unique, then " <dropped>".
filt() { tr -d '\r' < "$1" | grep -iE 'close-out:|<!--[[:space:]]*(REVIEW|CODEX)-VERDICT' | node -e 'const l=require("fs").readFileSync(0,"utf8").split("\n").filter(Boolean);const u=[...new Set(l)].sort();process.stdout.write(JSON.stringify(u)+" "+(l.length-u.length)+"\n")'; }
case "$*" in
  "api repos/{owner}/{repo}/pulls/"*" --jq .changed_files")
    [ -n "${GHSTUB_FILES_FAIL:-}" ] && { echo "HTTP 404: no such PR" >&2; exit 1; }
    ff="$GHSTUB/files.tsv"; case "$*" in *"/pulls/1362 "*) ff="$GHSTUB/files-1362.tsv" ;; esac
    awk -v k="${GHSTUB_COUNT_SKEW:-0}" 'END { print NR + k }' "$ff" ;;
  "api --paginate repos/{owner}/{repo}/pulls/"*"/files?per_page=100 --jq "*)
    echo "warning: a stub stderr line that must never become a path" >&2
    case "$*" in *"/pulls/1362/"*) cat "$GHSTUB/files-1362.tsv" ;; *) cat "$GHSTUB/files.tsv" ;; esac ;;
  # #801: the records PR's view, projected by the helper's OWN --jq (real jq), so the
  # "names #<pr>" regex is what is tested, not a copy of it.
  "pr view 1362 --json state,baseRefName,mergedAt,mergeCommit,title,body --jq "*)
    [ -n "${GHSTUB_RECORDS_FAIL:-}" ] && { echo "HTTP 404: records stub outage" >&2; exit 1; }
    q=""; prev=""; for a in "$@"; do [ "$prev" = --jq ] && q="$a"; prev="$a"; done
    jq -r "$q" "$GHSTUB/records-raw.json" ;;
  *"--json body -q .body"*) cat "$GHSTUB/body.txt" ;;
  "pr edit "*" --body-file "*) cp "${@: -1}" "$GHSTUB/edited" ;;
  *"--json body"*)          filt "$GHSTUB/body.txt" ;;
  *"--json comments"*)      filt "$GHSTUB/comments.txt" ;;
  *"--json state,mergeCommit"*) cat "$GHSTUB/view-post.json" ;;
  *"--json state,headRefName"*) cat "$GHSTUB/view-prep.json" ;;
  *) echo "gh stub: unhandled: $*" >&2; exit 1 ;;
esac
GHEOF
chmod +x "$T/bin/gh"
export PATH="$T/bin:$PATH"
if [ "$(command -v gh)" = "$T/bin/gh" ] && gh --version | grep -q 'gh stub'; then ok; else
  bad "the stub gh does not resolve first ($(command -v gh)) — refusing to run the helper against the real gh"; echo "closeout-inputs: $pass passed, $fail failed"; exit 1; fi
export GHSTUB="$T/gh"; mkdir -p "$GHSTUB"

# ── a real repo: origin with main, a clone on feat/x ─────────────────────────
git init -q --bare "$T/origin.git"
git -c init.defaultBranch=main init -q "$T/w"
cd "$T/w" || exit 1
git config user.email t@t; git config user.name t; git config core.autocrlf false
mkdir -p docs/orchestration
printf 'log\nCARRIED C450-1 (from PR #450): x — RESOLVED: done\nCARRIED C1-1 (from PR #1): old — PARKED: y\n' > docs/orchestration/_observations-log.md
# A 120 KB HANDOFF on main, as LMZ's ~111 KB one. The branch's composed file EXTENDS it,
# so a delta appended to it still starts with the base (codex r2 on #577).
"$NODE" -e 'let s="# HANDOFF\n";while(Buffer.byteLength(s)<120*1024)s+="- line with `code`, \"quotes\", é and $VARS — "+s.length+"\n";process.stdout.write(s)' > docs/orchestration/HANDOFF.md
git add -A; git commit -qm base; git branch -M main
git remote add origin "$T/origin.git"; git push -q origin main; git fetch -q origin; git remote set-head origin main
git checkout -qb feat/x
# #862: the branch's HANDOFF is its OWN record file, never the shared HANDOFF.md.
RECH=docs/orchestration/records/handoff/feat-x.md; mkdir -p docs/orchestration/records/handoff
{ cat docs/orchestration/HANDOFF.md; printf '\n- this PR, composed by the session (path mode)\n'; } > "$T/composed-HANDOFF.md"
cp "$T/composed-HANDOFF.md" "$RECH"
git add -A; git commit -qm 'prep records'
Q=.git/lettuce/closeout-carry

# The carry: a 2 KB, backtick-heavy line (#477, LAMP #148) and a short one.
mkdir -p .git/lettuce
"$NODE" -e '
const f=("PR #450 merged WITHOUT a PASS verdict: `admin-merge-gate` refused at `3344232`; ```bash\ngh pr view 450 -q \".x\"\n``` $HOME/`whoami` \\ é€ — ").repeat(16)
process.stdout.write(JSON.stringify({id:"C450-1",pr:450,date:"2026-09-28",finding:f})+"\n"+JSON.stringify({id:"C450-2",pr:450,date:"d",finding:"short"})+"\n")' > $Q
[ "$(head -n 1 $Q | wc -c)" -ge 2048 ] && ok || bad "fixture: the long carry line is under 2 KB"
cp $Q "$T/carry.orig"

# 1. carry --no-drain: the bytes survive the helper's escaping and hash (and one retyped char does not).
bash "$HELPER" carry --no-drain > "$T/carry.json"; rc=$?
[ "$rc" -eq 0 ] && ok || bad "carry mode exited $rc"
J=$("$NODE" "$T/judge.cjs" carry "$T/carry.json" $Q)
printf '%s\n' "$J" | grep -q '^OK carry-roundtrip' && ok || bad "carry round trip: $J"
printf '%s\n' "$J" | grep -q '^OK carry-mangled-refused' && ok || bad "a retyped carry was not refused: $J"
chk "carry --no-drain left the queue byte-identical" cmp -s $Q "$T/carry.orig"

# 2. THE DRAIN. C450-1 is CARRIED on origin/main; C450-2 is not.
OUT=$(bash "$HELPER" drain --dry-run); rc=$?
chk "drain --dry-run exits 0 ($rc)" [ "$rc" -eq 0 ]
printf '%s\n' "$OUT" | grep -q '^would drain 1: C450-1; remaining 1 (dry run' && ok || bad "dry run output: $OUT"
chk "drain --dry-run changed nothing" cmp -s $Q "$T/carry.orig"
chk "drain --dry-run wrote no undo log" [ ! -e .git/lettuce/closeout-carry.drained ]
OUT=$(bash "$HELPER" drain); rc=$?
printf '%s\n' "$OUT" | grep -q '^drained 1: C450-1; remaining 1 (undo log: ' && ok || bad "drain output (rc=$rc): $OUT"
chk "drain kept C450-2 byte for byte" cmp -s $Q <(tail -n 1 "$T/carry.orig")
"$NODE" -e 'const fs=require("fs");const r=JSON.parse(fs.readFileSync(process.argv[1],"utf8").trim());const o=fs.readFileSync(process.argv[2],"utf8").split("\n")[0];process.exit(r.line===o&&/^[0-9a-f]{40}$/.test(r.ref)&&r.txn?0:1)' .git/lettuce/closeout-carry.drained "$T/carry.orig" && ok || bad "the undo log does not hold the drained line verbatim: $(head -c 200 .git/lettuce/closeout-carry.drained)"
OUT=$(bash "$HELPER" undrain C450-1); rc=$?
chk "undrain restores (rc=$rc: $OUT)" [ "$rc" -eq 0 ]
chk "undrain restored the line byte for byte" cmp -s <(sort $Q) <(sort "$T/carry.orig")
OUT=$(bash "$HELPER" undrain C450-1); printf '%s\n' "$OUT" | grep -q '^already queued: C450-1' && ok || bad "undrain is not idempotent: $OUT"
bash "$HELPER" undrain C999-1 >/dev/null 2>&1; chk "undrain of an unknown id exits 6" [ $? -eq 6 ]
# #656 review: the queue grammar admits spaces, so a drained SPACED line must restore.
printf '%s\n' '{"txn":"t9","drainedAt":"x","ref":"0000000000000000000000000000000000000000","line":"{ \"id\": \"C450-9\", \"pr\": 450, \"date\": \"d\", \"finding\": \"spaced\" }"}' >> .git/lettuce/closeout-carry.drained
OUT=$(bash "$HELPER" undrain C450-9); rc=$?
grep -qxF '{ "id": "C450-9", "pr": 450, "date": "d", "finding": "spaced" }' $Q && [ "$rc" -eq 0 ] && ok || bad "undrain of a spaced line (rc=$rc): $OUT"
cp "$T/carry.orig" $Q

# 2b. what the drain must NEVER touch: an unparsable line, an id whose PR is not its pr,
# a CRLF line and a missing final newline — each kept byte for byte. A line hand-typed
# with blanks inside its JSON (LMZ's C238-1) is the same entry and does drain.
git checkout -q main
printf 'CARRIED C5-1 (from PR #5): f — RESOLVED: n\nCARRIED C6-1 (from PR #6): f — RESOLVED: n\nCARRIED C7-1 (from PR #7): f — PARKED: n\n' >> docs/orchestration/_observations-log.md
git commit -qam 'more filed'; git push -q origin main; git fetch -q origin; git checkout -q feat/x
{ printf '%s\n' 'not json at all C5-1'
  printf '%s\n' '{"id":"C5-1","pr":6,"date":"d","finding":"id names PR 5, pr says 6"}'
  printf '%s\r\n' '{"id":"C9-1","pr":9,"date":"d","finding":"crlf, unfiled"}'
  printf '%s\n' '{"id": "C7-1", "pr": 7, "date": "d", "finding": "hand-typed blanks, filed"}'
  printf '%s' '{"id":"C6-1","pr":6,"date":"d","finding":"filed, last line, no newline"}'
} > $Q
cp $Q "$T/q2.orig"
OUT=$(bash "$HELPER" drain)
printf '%s\n' "$OUT" | grep -q '^drained 2: C7-1 C6-1; remaining 3' && ok || bad "drain of the edge queue: $OUT"
chk "the kept lines are byte-identical (CRLF and all)" cmp -s $Q <(head -n 3 "$T/q2.orig")
cp "$T/carry.orig" $Q; rm -f .git/lettuce/closeout-carry.drained

# 2c. THE LOCK. A live owner on this host is never broken; a dead one is, with a note.
mkdir .git/lettuce/closeout-carry.lock
printf '%s %s drain %s tok\n' "$$" "${HOSTNAME:-$(hostname)}" "$(date +%s)" > .git/lettuce/closeout-carry.lock/owner
OUT=$(bash "$HELPER" drain 2>&1); rc=$?
chk "a drain under a live lock exits 5 ($rc: $OUT)" [ "$rc" -eq 5 ]
printf '%s\n' "$OUT" | grep -q 'held by:' && ok || bad "the held-lock message names no owner: $OUT"
chk "a drain under a live lock changed nothing" cmp -s $Q "$T/carry.orig"
sleep 0 & DEADPID=$!; wait $DEADPID 2>/dev/null
printf '%s %s drain %s tok\n' "$DEADPID" "${HOSTNAME:-$(hostname)}" "$(date +%s)" > .git/lettuce/closeout-carry.lock/owner
OUT=$(bash "$HELPER" drain 2>&1); rc=$?
printf '%s\n' "$OUT" | grep -q 'broke a stale queue lock left by dead pid' && printf '%s\n' "$OUT" | grep -q '^drained 1: C450-1' && ok || bad "a dead owner's lock was not broken (rc=$rc): $OUT"
chk "the drain released its own lock" [ ! -e .git/lettuce/closeout-carry.lock ]
mkdir .git/lettuce/closeout-carry.lock; printf '1 elsewhere drain 0 tok\n' > .git/lettuce/closeout-carry.lock/owner
bash "$HELPER" drain >/dev/null 2>&1; chk "another host's lock is never auto-broken" [ $? -eq 5 ]
OUT=$(bash "$HELPER" unlock --force); printf '%s\n' "$OUT" | grep -q 'owner was: 1 elsewhere' && ok || bad "unlock --force: $OUT"
bash "$HELPER" unlock >/dev/null 2>&1; chk "unlock without --force is a usage error" [ $? -eq 2 ]
cp "$T/carry.orig" $Q; rm -f .git/lettuce/closeout-carry.drained

# 2c'. THE RE-HASH (R3): a queue that changes between the drain's read and its replace
# is NOT overwritten. A sha256sum stub appends a line on its 2nd call — the re-hash,
# after the drain read the queue — then hashes what is there; the drain must abort with
# exit 5 and the appended line must survive.
REALSHA=$(command -v sha256sum || true)
if [ -n "$REALSHA" ]; then
  mkdir -p "$T/shabin"
  cat > "$T/shabin/sha256sum" <<SHAEOF
#!/usr/bin/env bash
n=\$(( \$(cat "$T/shacount" 2>/dev/null || echo 0) + 1 )); echo "\$n" > "$T/shacount"
[ "\$n" -eq 2 ] && printf '%s\n' '{"id":"C998-1","pr":998,"date":"d","finding":"appended between read and replace"}' >> "$T/w/$Q"
exec "$REALSHA" "\$@"
SHAEOF
  chmod +x "$T/shabin/sha256sum"; rm -f "$T/shacount"
  OUT=$(PATH="$T/shabin:$PATH" bash "$HELPER" drain --offline 2>&1); rc=$?
  [ "$rc" -eq 5 ] && grep -q '"C998-1"' $Q && grep -q '"C450-1"' $Q && ok || bad "a queue changed mid-drain was replaced (rc=$rc): $OUT"
  grep -q '"aborted":true' .git/lettuce/closeout-carry.drained && ok || bad "the aborted drain left no abort record in the undo log"
else ok; ok; fi
cp "$T/carry.orig" $Q; rm -f .git/lettuce/closeout-carry.drained

# 2d. A FAILED FETCH drains nothing (a stale ref may predate a revert) unless --offline.
git remote set-url origin "$T/nowhere.git"
OUT=$(bash "$HELPER" drain 2>&1); rc=$?
printf '%s\n' "$OUT" | grep -q '^PARTIAL: fetch of origin/main failed' && [ "$rc" -eq 4 ] && cmp -s $Q "$T/carry.orig" && ok || bad "a failed fetch drained, did not say PARTIAL, or did not exit 4 (#671: it exited 0) (rc=$rc): $OUT"
J=$(bash "$HELPER" carry --drain 2>/dev/null)
printf '%s\n' "$J" | grep -q '"drainError":"PARTIAL: fetch' && ok || bad "carry did not record the skipped drain: $(printf '%s' "$J" | tail -c 300)"
OUT=$(bash "$HELPER" drain --offline 2>&1)
printf '%s\n' "$OUT" | grep -q '^drained 1: C450-1' && ok || bad "--offline did not drain against the local ref: $OUT"
git remote set-url origin "$T/origin.git"
cp "$T/carry.orig" $Q; rm -f .git/lettuce/closeout-carry.drained

# 2e. carry is READ-ONLY (#671, LMZ OBS-306): with no flags it changes nothing, though
# C450-1 is CARRIED on main and 2.0's carry would have drained it.
bash "$HELPER" carry > "$T/carry-ro.json" 2>"$T/carry-ro.err"; rc=$?
[ "$rc" -eq 0 ] && cmp -s $Q "$T/carry.orig" && [ ! -e .git/lettuce/closeout-carry.drained ] && ! grep -q '"drained"' "$T/carry-ro.json" && ! grep -q 'drained' "$T/carry-ro.err" \
  && ok || bad "carry with no flags mutated the queue or drained (rc=$rc): $(cat "$T/carry-ro.err")"
bash "$HELPER" carry --no-drain > /dev/null 2>&1 && cmp -s $Q "$T/carry.orig" && ok || bad "carry --no-drain (now a no-op) failed or mutated"
# ...and --drain is the opt-in: it DRAINS, and says so in its JSON (DX-7).
bash "$HELPER" carry --drain > "$T/carry-drained.json" 2>"$T/carry.err"
J=$("$NODE" "$T/judge.cjs" drained-arg "$T/carry-drained.json" C450-1)
printf '%s\n' "$J" | grep -q '^OK carry-arg-drained' && ok || bad "$J"
grep -q 'drained 1 id(s): C450-1 (undo log: ' "$T/carry.err" && ok || bad "carry --drain did not disclose its drain on stderr: $(cat "$T/carry.err")"
cp "$T/carry.orig" $Q; rm -f .git/lettuce/closeout-carry.drained

# 2e'. flags a mode does not act on are REFUSED, never silently dropped (#671, LAWAP 3.0).
for a in "post --pr 77 --offline" "post --pr 77 --dry-run" "post --pr 77 --from x" "post --pr 77 --force" "post --pr 77 --drain" \
         "prep --pr 78 --no-drain" "prep --pr 78 --offline" "carry --offline" "carry --dry-run" "carry --drain --no-drain" \
         "drain --drain" "carry --force" \
         "drain --no-drain" "drain --from x" "drain --force" "append --from x --dry-run" "append --from x --offline" \
         "unlock --force --dry-run" "undrain C450-1 --force" "undrain C450-1 --dry-run"; do
  # shellcheck disable=SC2086
  bash "$HELPER" $a >/dev/null 2>&1; rc=$?
  [ "$rc" -eq 2 ] && cmp -s $Q "$T/carry.orig" && ok || bad "'$a' was not refused as a usage error (rc=$rc)"
done
bash "$HELPER" carry --drain --offline >/dev/null 2>&1 && ok || bad "carry --drain --offline is valid and was refused"
cp "$T/carry.orig" $Q; rm -f .git/lettuce/closeout-carry.drained

# 2e''. lock_take checks its OWNER write (#671, LAWAP 3.0). A mkdir stub makes the lock,
# then plants `owner` as a DIRECTORY so the write fails. 2.0 drained anyway and left an
# ownerless lock nobody could drop; 2.1 releases it and writes nothing.
REALMKDIR=$(command -v mkdir); mkdir -p "$T/mkbin"
printf '#!/usr/bin/env bash\n"%s" "$@" || exit $?\nfor a in "$@"; do case "$a" in *.lock) "%s" "$a/owner" ;; esac; done\n' "$REALMKDIR" "$REALMKDIR" > "$T/mkbin/mkdir"
chmod +x "$T/mkbin/mkdir"
if [ "$(PATH="$T/mkbin:$PATH" command -v mkdir)" = "$T/mkbin/mkdir" ]; then ok; else bad "the mkdir stub does not resolve first"; fi
OUT=$(PATH="$T/mkbin:$PATH" bash "$HELPER" drain 2>&1); rc=$?
[ "$rc" -eq 5 ] && printf '%s\n' "$OUT" | grep -q 'could not write its owner file' && cmp -s $Q "$T/carry.orig" && [ ! -e .git/lettuce/closeout-carry.lock ] \
  && ok || bad "an unwritable lock owner was not refused and released (rc=$rc, lock left: $([ -e .git/lettuce/closeout-carry.lock ] && echo yes || echo no)): $OUT"
rm -rf .git/lettuce/closeout-carry.lock; cp "$T/carry.orig" $Q; rm -f .git/lettuce/closeout-carry.drained

# 2e'''. post's freshness check is about origin/<default>, not ANY fetch (#671, LAW 1.0).
# A fetch of another branch a moment ago must not let post drain against a stale main.
git push -q origin feat/x:refs/heads/other-branch
git fetch -q origin other-branch
printf '%s\n' '{"state":"MERGED","headRefName":"feat/x","mergeCommit":"abc","mergedAt":"t","mergedBy":"c"}' > "$GHSTUB/view-post-fh.json"
cp "$GHSTUB/view-post-fh.json" "$GHSTUB/view-post.json"
printf 'docs/orchestration/HANDOFF.md\t\n' > "$GHSTUB/files.tsv"; printf 'b\n' > "$GHSTUB/body.txt"; printf 'c\n' > "$GHSTUB/comments.txt"
bash "$HELPER" post --pr 77 > "$T/post-fh.txt" 2>"$T/post-fh.err"
cmp -s $Q "$T/carry.orig" && grep -q 'did not fetch origin/main' "$T/post-fh.err" && ok || bad "post drained on another branch's FETCH_HEAD: $(cat "$T/post-fh.err")"
git fetch -q origin main
bash "$HELPER" post --pr 77 > "$T/post-fh2.txt" 2>"$T/post-fh2.err"
! grep -q '"C450-1"' $Q && grep -q 'drained 1 id(s): C450-1' "$T/post-fh2.err" && ok || bad "post did not drain after a fetch of origin/main: $(cat "$T/post-fh2.err")"
git push -q origin --delete other-branch
cp "$T/carry.orig" $Q; rm -f .git/lettuce/closeout-carry.drained

# 2f. APPEND validates and refuses a conflicting id; a repeat is a no-op.
printf '%s\n' '{"id":"C460-1","pr":460,"date":"d","finding":"new"}' > "$T/add.jsonl"
OUT=$(bash "$HELPER" append --from "$T/add.jsonl"); chk "append adds a new entry ($OUT)" grep -q '"C460-1"' $Q
OUT=$(bash "$HELPER" append --from "$T/add.jsonl"); printf '%s\n' "$OUT" | grep -q 'nothing new' && [ "$(grep -c '"C460-1"' $Q)" -eq 1 ] && ok || bad "a repeated append duplicated the entry: $OUT"
printf '%s\n' '{"id":"C460-1","pr":460,"date":"d","finding":"DIFFERENT"}' > "$T/conflict.jsonl"
bash "$HELPER" append --from "$T/conflict.jsonl" >/dev/null 2>&1; chk "append refuses an id already queued differently" [ $? -eq 7 ]
printf '%s\n' '{"id":"C460-2","pr":461,"date":"d","finding":"pr mismatch"}' > "$T/badpr.jsonl"
bash "$HELPER" append --from "$T/badpr.jsonl" >/dev/null 2>&1; chk "append refuses an id whose PR is not its pr" [ $? -eq 7 ]
cp "$T/carry.orig" $Q

# 3. post: the PR view, a 12 KB body reduced to its record and verdict lines, the
# REST file list (#592: a rename OUT of an AUTH path still routes AUTH), the router.
printf 'docs/session.md\tauth/session.ts\ndb/schema.sql\t\ndocs/orchestration/HANDOFF.md\t\n' > "$GHSTUB/files.tsv"
"$NODE" -e 'let s="Summary\n";while(s.length<12000)s+="prose with `code` and \"quotes\" — and more words\n";s+="\nClose-out: no decisions or observations\n<!-- CODEX-VERDICT v1\n<!-- CODEX-VERDICT v1\n";process.stdout.write(s)' > "$GHSTUB/body.txt"
printf 'hello\nno verdict here\n' > "$GHSTUB/comments.txt"
printf '%s\n' '{"headRefName":"feat/x","mergeCommit":"abc","mergedAt":"t","mergedBy":"c","state":"MERGED"}' > "$GHSTUB/view-post.json"
[ "$(wc -c < "$GHSTUB/body.txt")" -gt 11000 ] && ok || bad "fixture: the PR body is not over 11 KB"
bash "$HELPER" carry --drain > "$T/carry-post.json" 2>/dev/null
bash "$HELPER" post --pr 77 > "$T/post.txt" 2>"$T/post.err"; rc=$?
[ "$rc" -eq 0 ] && ok || bad "post mode exited $rc"
# #683/#780: the success path prints NOTHING to stderr. A 'relay: N bytes' line used
# to, and an agent's shell merges stderr into what it reads, so the line raced the
# bundle to line 1 and the run was rejected (LAW #1318, liquid-referrals #129).
[ ! -s "$T/post.err" ] && ok || bad "post wrote to stderr on success: $(head -c 300 "$T/post.err")"
# #613: the ludicrous ledger entry rides in the bundle verbatim; none is null.
sed -n 2p "$T/post.txt" | base64 -d 2>/dev/null | grep -q '"ludicrous":null' && ok || bad "post without a ledger entry did not relay ludicrous:null"
mkdir -p .git/lettuce/ludicrous-ledger
printf '{"v":1,"pr":77,"head_at_merge":"%s"}\n' "$(printf 'ab%.0s' $(seq 20))" > .git/lettuce/ludicrous-ledger/PR-77
LETTUCE_STATE_DIR= bash "$HELPER" post --pr 77 > "$T/post-lud.txt" 2>/dev/null
sed -n 2p "$T/post-lud.txt" | base64 -d 2>/dev/null | grep -q '"ludicrous":{"path":"[^"]*ludicrous-ledger/PR-77","text":"{\\"v\\":1,\\"pr\\":77,' && ok || bad "post did not relay the ledger entry: $(sed -n 2p "$T/post-lud.txt" | base64 -d 2>/dev/null | grep -o '"ludicrous":[^}]*}' | head -c 300)"
printf 'x%.0s' $(seq 5000) > .git/lettuce/ludicrous-ledger/PR-77
LETTUCE_STATE_DIR= bash "$HELPER" post --pr 77 > "$T/post-lud2.txt" 2>/dev/null
sed -n 2p "$T/post-lud2.txt" | base64 -d 2>/dev/null | grep -q '"ludicrous":{"error":' && ok || bad "an oversized ledger entry was not relayed as an error"
rm -rf .git/lettuce/ludicrous-ledger
J=$("$NODE" "$T/judge.cjs" post "$T/post.txt" "$T/carry-post.json" 77)
for c in post-bundle-verifies post-router-and-files post-big-body-lines post-carry-matches post-bundle-small-and-safe post-mangled-refused post-wrapped-line2-accepted post-other-pr-refused post-as-prep-refused post-decoders-agree; do
  printf '%s\n' "$J" | grep -q "^OK $c" && ok || bad "$c: $(printf '%s\n' "$J" | grep " $c" || echo "$J")"
done
J=$("$NODE" "$T/judge.cjs" router "$T/post.txt" full rename-out-of-auth); printf '%s\n' "$J" | grep -q '^OK' && ok || bad "$J"
! sed -n 2p "$T/post.txt" | base64 -d 2>/dev/null | grep -q 'warning: a stub stderr' && ok || bad "a gh stderr line leaked into the file list"
GHSTUB_COUNT_SKEW=1 bash "$HELPER" post --pr 77 > "$T/post-skew.txt" 2>/dev/null
J=$("$NODE" "$T/judge.cjs" router "$T/post-skew.txt" 'error:changed_files' count-mismatch); printf '%s\n' "$J" | grep -q '^OK' && ok || bad "$J"
GHSTUB_FILES_FAIL=1 bash "$HELPER" post --pr 77 > "$T/post-ffail.txt" 2>/dev/null
J=$("$NODE" "$T/judge.cjs" router "$T/post-ffail.txt" 'error:gh api pulls/77 failed' api-failure); printf '%s\n' "$J" | grep -q '^OK' && ok || bad "$J"
cp "$T/carry.orig" $Q; rm -f .git/lettuce/closeout-carry.drained

# 3b. a queue that CHANGED while the inputs were read is not the one judged (codex r1 on #577).
GHSTUB_APPEND="$PWD/$Q" bash "$HELPER" post --pr 77 --no-drain > "$T/post-moved.txt" 2>/dev/null
sed -n 2p "$T/post-moved.txt" | base64 -d | grep -q 'changed while the inputs were read' && sed -n 2p "$T/post-moved.txt" | base64 -d | grep -q '"carry":null' && ok || bad "a carry appended mid-run was not refused"
cp "$T/carry.orig" $Q
bash "$HELPER" post --pr 77 --no-drain > "$T/post-still.txt" 2>/dev/null
sed -n 2p "$T/post-still.txt" | base64 -d | grep -q '"carry":{' && ok || bad "an unchanged carry failed the end-of-run re-read"

# 3c. post's HIGH-WATER: an id drained from the queue still counts (R13).
printf '%s\n' '{"txn":"t1","drainedAt":"x","ref":"0000000000000000000000000000000000000000","line":"{\"id\":\"C77-1\",\"pr\":77,\"date\":\"d\",\"finding\":\"old drained finding\"}"}' > .git/lettuce/closeout-carry.drained
bash "$HELPER" carry --no-drain > "$T/carry-h.json" 2>/dev/null
bash "$HELPER" post --pr 77 --no-drain > "$T/post-h.txt" 2>/dev/null
J=$("$NODE" "$T/judge.cjs" hist "$T/post-h.txt" "$T/carry-h.json" 77)
for c in post-history-read post-high-water-fresh-id; do printf '%s\n' "$J" | grep -q "^OK $c" && ok || bad "hist $c: $J"; done
# The same drained id, SPACED (#656 review): the high-water still sees it, so C77-1 is never reused.
printf '%s\n' '{"txn":"t1","drainedAt":"x","ref":"0000000000000000000000000000000000000000","line":"{ \"id\": \"C77-1\", \"pr\": 77, \"date\": \"d\", \"finding\": \"old drained finding\" }"}' > .git/lettuce/closeout-carry.drained
bash "$HELPER" post --pr 77 --no-drain > "$T/post-hs.txt" 2>/dev/null
J=$("$NODE" "$T/judge.cjs" hist "$T/post-hs.txt" "$T/carry-h.json" 77)
for c in post-history-read post-high-water-fresh-id; do printf '%s\n' "$J" | grep -q "^OK $c" && ok || bad "hist-spaced $c: $J"; done
rm -f .git/lettuce/closeout-carry.drained

# 3d. NO args.carry (LMZ 12.0 on #597, 2026-10-26: a 47 KB carry pasted by hand failed
# post step 8). The bundle relays the queue's ids, and post relays this PR's queued lines.
printf '%s\n' '{"id":"C77-1","pr":77,"date":"d","finding":"queued text"}' >> $Q
bash "$HELPER" post --pr 77 --no-drain > "$T/post-na.txt" 2>/dev/null
J=$("$NODE" "$T/judge.cjs" noarg "$T/post-na.txt" post 77 C450-1,C450-2,C77-1); printf '%s\n' "$J" | grep -q '^OK noarg-post-ids' && ok || bad "$J"
J=$("$NODE" "$T/judge.cjs" noarg-hist "$T/post-na.txt" 77); printf '%s\n' "$J" | grep -q '^OK noarg-post-skips-queued-text' && ok || bad "$J"
cp "$T/carry.orig" $Q

# 4. a gh failure is RECORDED in the bundle (errors), never an omitted field.
GHSTUB_FAIL=1 bash "$HELPER" post --pr 77 --no-drain > "$T/ghfail.txt" 2>/dev/null; rc=$?
[ "$rc" -eq 0 ] && sed -n 2p "$T/ghfail.txt" | base64 -d | grep -q '"view":null' && sed -n 2p "$T/ghfail.txt" | base64 -d | grep -q 'stub outage' && ok || bad "gh failure not recorded (rc=$rc)"
J=$("$NODE" "$T/judge.cjs" ghfail "$T/ghfail.txt" x 77)
printf '%s\n' "$J" | grep -q '^OK ghfail-recorded-not-dropped' && ok || bad "a recorded gh failure did not fail the judge closed: $J"

# 4b. #801: RECORDS IN A SEPARATE MERGED PR (LAW #1361 → #1362). post --records-pr reads
# that PR exactly as it reads the work PR (state, base, REST file list) and asks jq whether
# its title or body names #77; close-out.js then counts the records, or refuses the pointer.
printf 'app/api/x.test.ts\t\n' > "$GHSTUB/files.tsv"
printf '%s\n' '{"headRefName":"feat/x","baseRefName":"main","mergeCommit":"abc","mergedAt":"2026-12-10T17:30:52Z","mergedBy":"c","state":"MERGED"}' > "$GHSTUB/view-post.json"
printf 'docs/orchestration/DECISIONS.md\t\ndocs/orchestration/HANDOFF.md\t\ndocs/orchestration/_observations-log.md\t\nsrc/ignored.ts\t\n' > "$GHSTUB/files-1362.tsv"
recraw() { printf '{"state":"%s","baseRefName":"%s","mergedAt":"2026-12-10T18:28:50Z","mergeCommit":{"oid":"def"},"title":"%s","body":"%s"}\n' "$1" "$2" "$3" "$4" > "$GHSTUB/records-raw.json"; }
recraw MERGED main 'docs(close-out): records for #77' 'Close-out records.'
bash "$HELPER" post --pr 77 --no-drain --records-pr 1362 > "$T/post-rec.txt" 2>"$T/post-rec.err"; rc=$?
[ "$rc" -eq 0 ] && [ ! -s "$T/post-rec.err" ] && ok || bad "post --records-pr exited $rc or wrote stderr: $(head -c 300 "$T/post-rec.err")"
sed -n 2p "$T/post-rec.txt" | base64 -d 2>/dev/null | grep -q '"recordsPr":1362,"recordsView":{"state":"MERGED","baseRefName":"main",[^}]*"mentionsPr":true,"files":\["docs/orchestration/DECISIONS.md","docs/orchestration/HANDOFF.md","docs/orchestration/_observations-log.md"\]}' \
  && ok || bad "the records PR was not relayed (prefiltered files, mentionsPr): $(sed -n 2p "$T/post-rec.txt" | base64 -d 2>/dev/null | grep -o '"recordsPr".*' | head -c 400)"
J=$("$NODE" "$T/judge.cjs" records "$T/post-rec.txt" 77 1362 DONE); printf '%s\n' "$J" | grep -q '^OK records-DONE' && ok || bad "$J"
# #770 must not read as #77, and a body that names #77 counts as much as a title
recraw MERGED main 'records for #770' 'nothing here'
bash "$HELPER" post --pr 77 --no-drain --records-pr 1362 > "$T/post-rec2.txt" 2>/dev/null
J=$("$NODE" "$T/judge.cjs" records "$T/post-rec2.txt" 77 1362 QUEUED); printf '%s\n' "$J" | grep -q '^OK records-QUEUED' && printf '%s\n' "$J" | grep -q 'does not name #77' && ok || bad "a records PR naming #770 was taken for #77: $J"
# #801 review: ##77, C#77 and another repo's org/repo#77 are not this PR's #77
for _m in '##77 records' 'C#77 records' 'see other/repo#77'; do
  recraw MERGED main "$_m" ''
  bash "$HELPER" post --pr 77 --no-drain --records-pr 1362 > "$T/post-recm.txt" 2>/dev/null
  J=$("$NODE" "$T/judge.cjs" records "$T/post-recm.txt" 77 1362 QUEUED); printf '%s\n' "$J" | grep -q 'does not name #77' && ok || bad "'$_m' was taken for #77: $J"
done
recraw MERGED main 'records' 'Close-out records for #77 (abc).'
bash "$HELPER" post --pr 77 --no-drain --records-pr 1362 > "$T/post-rec3.txt" 2>/dev/null
J=$("$NODE" "$T/judge.cjs" records "$T/post-rec3.txt" 77 1362 DONE); printf '%s\n' "$J" | grep -q '^OK records-DONE' && ok || bad "a records PR naming #77 in its body was refused: $J"
# unmerged, and unreadable: today's QUEUED
recraw OPEN main 'records for #77' ''
bash "$HELPER" post --pr 77 --no-drain --records-pr 1362 > "$T/post-rec4.txt" 2>/dev/null
J=$("$NODE" "$T/judge.cjs" records "$T/post-rec4.txt" 77 1362 QUEUED); printf '%s\n' "$J" | grep -q '^OK records-QUEUED' && printf '%s\n' "$J" | grep -q 'is OPEN, not MERGED' && ok || bad "an unmerged records PR was not refused: $J"
GHSTUB_RECORDS_FAIL=1 bash "$HELPER" post --pr 77 --no-drain --records-pr 1362 > "$T/post-rec5.txt" 2>/dev/null
J=$("$NODE" "$T/judge.cjs" records "$T/post-rec5.txt" 77 1362 QUEUED); printf '%s\n' "$J" | grep -q '^OK records-QUEUED' && printf '%s\n' "$J" | grep -q 'records stub outage' && ok || bad "an unreadable records PR was not refused by name: $J"
# argv: post only, digits only, never the work PR
bash "$HELPER" post --pr 77 --records-pr 77 >/dev/null 2>&1; [ $? -eq 2 ] && ok || bad "--records-pr equal to --pr must be a usage error"
bash "$HELPER" post --pr 77 --records-pr '12;id' >/dev/null 2>&1; [ $? -eq 2 ] && ok || bad "--records-pr with a non-digit must be a usage error"
bash "$HELPER" prep --pr 78 --records-pr 12 >/dev/null 2>&1; [ $? -eq 2 ] && ok || bad "prep --records-pr must be a usage error"

# 4c. #801 / OBS-1361-C: WHICH close-out.js the checkout carries. The helper reads the
# checkout's OWN copy (the --worktree, else where it runs), never the executor that is running.
OUT=$(bash "$HELPER" executor); [ "$OUT" = "close-out.js absent $(git rev-parse --show-toplevel)/.claude/workflows/close-out.js" ] && ok || bad "executor with no close-out.js: $OUT"
J=$("$NODE" "$T/judge.cjs" exec "$T/post-rec.txt" post 77 absent); printf '%s\n' "$J" | grep -q '^OK' && ok || bad "$J"
mkdir -p .claude/workflows
printf "// an old vended copy\nconst CLOSEOUT_EXECUTOR_VERSION = '4.0'\nconst CLOSEOUT_EXECUTOR_VERSION = '9.9'\n" > .claude/workflows/close-out.js
OUT=$(bash "$HELPER" executor); [ "$OUT" = "close-out.js 4.0 $(git rev-parse --show-toplevel)/.claude/workflows/close-out.js" ] && ok || bad "executor did not read the checkout's copy (first assignment): $OUT"
bash "$HELPER" post --pr 77 --no-drain > "$T/post-ex.txt" 2>/dev/null
J=$("$NODE" "$T/judge.cjs" exec "$T/post-ex.txt" post 77 stale); printf '%s\n' "$J" | grep -q '^OK' && ok || bad "a stale checkout copy was not refused: $J"
cp "$EMITTER" .claude/workflows/close-out.js
bash "$HELPER" post --pr 77 --no-drain > "$T/post-ex2.txt" 2>/dev/null
J=$("$NODE" "$T/judge.cjs" exec "$T/post-ex2.txt" post 77 ok); printf '%s\n' "$J" | grep -q '^OK' && ok || bad "the checkout's own copy was not accepted: $J"
# --worktree points the read at ANOTHER checkout: that one's copy is the one compared.
git worktree add -q "$T/wt-old" -b wt-old >/dev/null 2>&1
mkdir -p "$T/wt-old/.claude/workflows"; printf "const CLOSEOUT_EXECUTOR_VERSION = '3.1'\n" > "$T/wt-old/.claude/workflows/close-out.js"
OUT=$(bash "$HELPER" executor --worktree "$T/wt-old"); case "$OUT" in "close-out.js 3.1 "*wt-old/.claude/workflows/close-out.js) ok ;; *) bad "executor --worktree did not read that worktree's copy: $OUT" ;; esac
printf '// a copy from before the constant\n' > "$T/wt-old/.claude/workflows/close-out.js"
OUT=$(bash "$HELPER" executor --worktree "$T/wt-old"); case "$OUT" in "close-out.js none "*) ok ;; *) bad "a pre-constant copy did not read as none: $OUT" ;; esac
rm -rf "$T/wt-old/.claude"; git worktree remove "$T/wt-old" >/dev/null 2>&1; git branch -q -d wt-old >/dev/null 2>&1
rm -rf .claude
bash "$HELPER" executor --pr 3 >/dev/null 2>&1; [ $? -eq 2 ] && ok || bad "executor --pr must be a usage error"

# 5. prep: a 120 KB HANDOFF by PATH (cp) and by DELTA (appended), both hash-checked.
printf '%s\n' '{"state":"OPEN","headRefName":"feat/x","baseRefName":"main"}' > "$GHSTUB/view-prep.json"
printf 'Body\n' > "$GHSTUB/body.txt"
bash "$HELPER" carry --no-drain > "$T/carry.json" 2>/dev/null
bash "$HELPER" prep --pr 78 --handoff-source "$T/composed-HANDOFF.md" > "$T/prep-path.txt" 2>/dev/null
J=$("$NODE" "$T/judge.cjs" prep "$T/prep-path.txt" "$T/carry.json" "{\"pr\":78,\"handoffPath\":\"$T/composed-HANDOFF.md\"}")
printf '%s\n' "$J" | grep -q '^HANDOFF ok' && ok || bad "120 KB HANDOFF by path not verified: $J"
for c in prep-target prep-carried-and-diff prep-frozen-none prep-identity-shas; do printf '%s\n' "$J" | grep -q "^OK $c" && ok || bad "prep-path $c: $J"; done
# NO args.carry: prep judges the bundle's ids, and a line the helper cannot read refuses.
EXP=$(grep -o '^{"id":"C[0-9]*-[0-9]*"' $Q | cut -d'"' -f4 | tr '\n' ',' | sed 's/,$//')
[ -n "$EXP" ] && ok || bad "fixture: the prep queue is empty, so the no-arg case proves nothing"
J=$("$NODE" "$T/judge.cjs" noarg "$T/prep-path.txt" prep 78 "$EXP"); printf '%s\n' "$J" | grep -q '^OK noarg-prep-ids' && ok || bad "$J"
cp $Q "$T/q.keep"; printf '%s\n' '{"pr":78,"id":"C78-9","finding":"keys reordered"}' >> $Q
bash "$HELPER" prep --pr 78 > "$T/prep-badq.txt" 2>/dev/null
J=$("$NODE" "$T/judge.cjs" noarg-bad "$T/prep-badq.txt"); printf '%s\n' "$J" | grep -q '^OK noarg-bad-line-refused' && ok || bad "$J"
cp "$T/q.keep" $Q
J=$("$NODE" "$T/judge.cjs" versions "$T/prep-path.txt")
for c in v1-accepted-with-note v3-refused; do printf '%s\n' "$J" | grep -q "^OK $c" && ok || bad "versions $c: $J"; done
# one byte changed in the branch copy -> refused
printf 'X' >> "$RECH"; git commit -qam 'drift'
bash "$HELPER" prep --pr 78 --handoff-source "$T/composed-HANDOFF.md" > "$T/prep-drift.txt" 2>/dev/null
J=$("$NODE" "$T/judge.cjs" prep "$T/prep-drift.txt" "$T/carry.json" "{\"pr\":78,\"handoffPath\":\"$T/composed-HANDOFF.md\"}")
printf '%s\n' "$J" | grep -q '^HANDOFF bad' && ok || bad "a drifted HANDOFF copy was not refused: $J"
# a DELTA appended at the end of the 120 KB file
git reset -q --hard HEAD~1
DELTA=$'## PR #78 — in review\n\nThe section, with `code` and é.\n'
printf '\n%s' "$DELTA" >> "$RECH"; git commit -qam 'delta'
DBYTES=$(printf '%s' "${DELTA%$'\n'}" | wc -c | tr -d ' ')
bash "$HELPER" prep --pr 78 --handoff-tail "$DBYTES" > "$T/prep-delta.txt" 2>/dev/null
DJ=$("$NODE" -e 'process.stdout.write(JSON.stringify({pr:78,handoffDelta:process.argv[1]}))' "$DELTA")
J=$("$NODE" "$T/judge.cjs" prep "$T/prep-delta.txt" "$T/carry.json" "$DJ")
printf '%s\n' "$J" | grep -q '^HANDOFF ok' && ok || bad "120 KB HANDOFF delta not verified: $J"
J=$("$NODE" "$T/judge.cjs" prep "$T/prep-delta.txt" "$T/carry.json" "$("$NODE" -e 'process.stdout.write(JSON.stringify({pr:78,handoffDelta:"## another section\n"}))')")
printf '%s\n' "$J" | grep -q '^HANDOFF bad' && ok || bad "a delta the file does not end with was not refused: $J"
# #862: the record is this PR's OWN file, absent at the merge base, so a record that is
# JUST the delta is the normal case and passes (the base prefix is empty).
printf '%s' "$DELTA" > "$RECH"; git commit -qam 'record is just the delta'
bash "$HELPER" prep --pr 78 --handoff-tail "$DBYTES" > "$T/prep-trunc.txt" 2>/dev/null
J=$("$NODE" "$T/judge.cjs" prep "$T/prep-trunc.txt" "$T/carry.json" "$DJ")
printf '%s\n' "$J" | grep -q '^HANDOFF ok' && ok || bad "a record holding just the delta was not accepted: $J"
# ...and an append to the FROZEN HANDOFF.md is reported in frozenTouched (#862).
git checkout -q main
"$NODE" -e 'const fs=require("fs");const f="docs/orchestration/HANDOFF.md";fs.writeFileSync(f,"<!-- lettuce:frozen-history #862 -->\n"+fs.readFileSync(f,"utf8"))'
printf '# Quote\n\nA frozen file carries `<!-- lettuce:frozen-history #862 -->` on its own line.\n' > docs/quote.md; git add docs/quote.md
git commit -qam 'freeze'; git push -q origin main; git fetch -q origin; git checkout -q feat/x
printf '\nappended the old way\n' >> docs/orchestration/HANDOFF.md
git checkout -q origin/main -- docs/quote.md; printf -- '- a new line\n' >> docs/quote.md; git add docs/quote.md
git commit -qam 'append to frozen'
bash "$HELPER" prep --pr 78 --handoff-tail "$DBYTES" > "$T/prep-frozen.txt" 2>/dev/null
J=$("$NODE" "$T/judge.cjs" frozen "$T/prep-frozen.txt")
printf '%s\n' "$J" | grep -q '^OK frozen-touched' && ok || bad "an append to frozen HANDOFF.md was not reported: $J"
git reset -q --hard HEAD~2
git checkout -q main; git reset -q --hard HEAD~1; git push -q -f origin main; git fetch -q origin; git checkout -q feat/x

# 6. THE CARRIED GRAMMAR, bash ≡ JS, on one corpus (R1). The ids reach the bundle via
# --carry-filed, so every case is relayed whether or not the queue holds it.
git checkout -q main
NB=$(printf '\302\240')
{ printf 'CARRIED C11-1 (from PR #11): finding — RESOLVED: n\n'
  printf 'CARRIED C12-1 (from PR #12): f - PARKED: held\n'
  printf 'CARRIED C13-1 (from PR #13): — RESOLVED: y\n'
  printf 'CARRIED C14-1 (from PR #14): f\n— RESOLVED: x\n'
  printf 'CARRIED C15-1 (from PR #15): f%s— RESOLVED: x\n' "$NB"
  printf 'CARRIED C16-1 (from PR #16): a — PARKED: b — RESOLVED: c\n'
  printf 'CARRIED C17-1 (from PR #17): f — RESOLVED: first\n'
  printf 'CARRIED C17-1 (from PR #17): f — PARKED: then parked\n'
  printf 'CARRIED C18-1 (from PR #19): f — RESOLVED: x\n'
  printf ' CARRIED C20-1 (from PR #20): f — RESOLVED: x\n'
  printf 'CARRIED C21-1 (from PR #21): f — RESOLVED:x\n'
  printf 'CARRIED C22-1 (from PR #22): the RESOLVED: word — PARKED: z\n'
  printf 'CARRIED C23-1 (from PR #23): f \t—  RESOLVED: x\n'
  printf 'CARRIED C24-1 (from PR #24): f — RESOLVED: x\r\n'
  printf 'CARRIED C25-1 (from PR #25): f%s — RESOLVED: x\n' "$NB"
  printf 'CARRIED C26-1 (from PR #26): f — RESOLVED: \n'
} > "$T/corpus.md"
cat "$T/corpus.md" >> docs/orchestration/_observations-log.md
git commit -qam corpus; git push -q origin main; git fetch -q origin; git checkout -q feat/x
IDS=C11-1,C12-1,C13-1,C14-1,C15-1,C16-1,C17-1,C18-1,C20-1,C21-1,C22-1,C23-1,C24-1,C25-1,C26-1
bash "$HELPER" prep --pr 78 --carry-filed "$IDS" > "$T/prep-corpus.txt" 2>/dev/null
WANT='{"C11-1":"RESOLVED","C12-1":"PARKED","C13-1":null,"C14-1":null,"C15-1":null,"C16-1":"PARKED","C17-1":"PARKED","C18-1":null,"C20-1":null,"C21-1":null,"C22-1":"PARKED","C23-1":"RESOLVED","C24-1":"RESOLVED","C25-1":"RESOLVED","C26-1":null}'
J=$("$NODE" "$T/judge.cjs" parity "$T/prep-corpus.txt" "$T/corpus.md" "$IDS" "$WANT")
for c in grammar-parity grammar-expected; do printf '%s\n' "$J" | grep -q "^OK $c" && ok || bad "grammar $c: $J"; done
bash "$HELPER" prep --pr 78 --carry-filed 'C1-1,$(id)' >/dev/null 2>&1; chk "--carry-filed refuses a non-id" [ $? -eq 2 ]
# 6b. A SYMLINKED OBSERVATIONS RECORD IS NOT A RECORD (#862; codex r1 on #909's PR). A
# 120000 entry's "content" is its target path; a CARRIED line spelled there files
# nothing, while a regular record beside it does. The entry is made in the index only,
# so the case is the same on every platform.
git checkout -q main
mkdir -p docs/orchestration/records/observations
printf 'CARRIED C32-1 (from PR #32): f — RESOLVED: n\n' > docs/orchestration/records/observations/real.md
git add docs/orchestration/records/observations/real.md
LB=$(printf 'CARRIED C31-1 (from PR #31): f — RESOLVED: n' | git hash-object -w --stdin)
git update-index --add --cacheinfo "120000,$LB,docs/orchestration/records/observations/linked.md"
git commit -qm 'a real record and a symlinked one'; git push -q origin main; git fetch -q origin
[ "$(git ls-tree origin/main -- docs/orchestration/records/observations/linked.md | cut -c1-6)" = 120000 ] && ok || bad "6b fixture: origin/main holds the linked record as a symlink entry"
git checkout -q -f feat/x
bash "$HELPER" prep --pr 78 --carry-filed C31-1,C32-1 > "$T/prep-link.txt" 2>/dev/null
LJ=$(sed -n 2p "$T/prep-link.txt" | base64 -d 2>/dev/null)
case $LJ in *'"baseCarried":['*'["C32-1","RESOLVED"]'*) ok ;; *) bad "6b a regular observations record on the base files its CARRIED line" ;; esac
case $LJ in *'"C31-1","RESOLVED"'*) bad "6b a symlinked observations record on the base filed a CARRIED line" ;; *) ok ;; esac
git checkout -q -f main; git reset -q --hard HEAD~1; git push -q -f origin main; git fetch -q origin; git checkout -q feat/x

# 7. THE BUDGET. A 47-id queue (all CARRIED on main, LMZ's shape) and 100 KB of other
# inputs stay under it; an over-budget bundle is refused with the copy-paste remedy.
git checkout -q main
"$NODE" -e 'let o="";for(let i=1;i<=47;i++)o+=`CARRIED C5${String(i).padStart(2,"0")}-1 (from PR #5${String(i).padStart(2,"0")}): PR #5${String(i).padStart(2,"0")} merged without its §14 record (docs/audits/…) — prep was skipped or incomplete; write it in this PR — RESOLVED: §14 record docs/audits/deviation-2026-10-03-pr5${i}.md (commit f12f3c49).\n`;process.stdout.write(o)' >> docs/orchestration/_observations-log.md
git commit -qam 'forty-seven filed'; git push -q origin main; git fetch -q origin; git checkout -q feat/x
"$NODE" -e 'let o="";for(let i=1;i<=47;i++){const p="5"+String(i).padStart(2,"0");o+=JSON.stringify({id:`C${p}-1`,pr:Number(p),date:"2026-10-06",finding:`PR #${p} merged without its §14 record (docs/audits/…pr${p}.md) — prep was skipped or incomplete; write it in this PR`})+"\n"}process.stdout.write(o)' > $Q
[ "$(wc -c < $Q)" -gt 6000 ] && ok || bad "fixture: the 47-id queue is not LMZ-sized ($(wc -c < $Q) B)"
bash "$HELPER" prep --pr 78 > "$T/prep-47.txt" 2>/dev/null
J=$("$NODE" "$T/judge.cjs" under "$T/prep-47.txt" 47-ids-undrained); printf '%s\n' "$J" | grep -q '^OK' && ok || bad "$J"
OUT=$(bash "$HELPER" drain); printf '%s\n' "$OUT" | grep -q '^drained 47: .*; remaining 0' && ok || bad "the 47-id queue did not drain to 0: $OUT"
# 100 KB of changed paths on the branch (committed, so the branch diff carries them all).
mkdir -p src; "$NODE" -e 'const fs=require("fs");for(let i=0;i<1300;i++)fs.writeFileSync(`src/a-changed-file-with-a-long-name-to-make-a-hundred-kilobytes-of-inputs-${String(i).padStart(4,"0")}.ts`,"")'
git add -A; git commit -qm 'a hundred kilobytes of paths'
[ "$(git diff --name-only HEAD~1 HEAD | wc -c)" -gt 100000 ] && ok || bad "fixture: the changed paths are not 100 KB"
bash "$HELPER" prep --pr 78 > "$T/prep-100k.txt" 2>/dev/null
J=$("$NODE" "$T/judge.cjs" under "$T/prep-100k.txt" 100kb-inputs); printf '%s\n' "$J" | grep -q '^OK' && ok || bad "$J"
FULL=$(ls .git/lettuce/closeout-inputs/pr78.json 2>/dev/null)
[ -n "$FULL" ] && [ "$(wc -c < "$FULL")" -gt 100000 ] && ok || bad "the unfiltered facts did not go to the debug file"
git reset -q --hard HEAD~1; mkdir -p docs/audits
"$NODE" -e 'const fs=require("fs");for(let i=0;i<400;i++)fs.writeFileSync(`docs/audits/a-relay-path-the-judges-read-${String(i).padStart(4,"0")}.md`,"")'
git add -A; git commit -qm 'four hundred judged paths'
bash "$HELPER" prep --pr 78 > "$T/prep-over.txt" 2>/dev/null
J=$("$NODE" "$T/judge.cjs" budget-over "$T/prep-over.txt"); for c in budget-relay-still-bounded budget-over-fails-closed; do printf '%s\n' "$J" | grep -q "^OK $c" && ok || bad "budget $c: $J"; done
git reset -q --hard HEAD~1; cp "$T/carry.orig" $Q
grep -q '^CLOSEOUT_RELAY_BUDGET=8192$' "$HELPER" && grep -q '^const CLOSEOUT_RELAY_BUDGET = 8192$' "$EMITTER" && ok || bad "the relay budget differs between the helper and close-out.js"

# 8. NO-PR PREP (#602). Every refusal names its own cause; --check is read-only.
bash "$HELPER" prep --no-pr --base origin/main --check > "$T/chk.out" 2>&1; rc=$?
[ "$rc" -eq 0 ] && grep -q '^ok: prep --no-pr on feat/x against origin/main' "$T/chk.out" && ok || bad "--check on a good branch (rc=$rc): $(cat "$T/chk.out")"
REFUSALS=""
refuse() { # refuse <name> <expected substring> <args…>
  local n="$1" want="$2" o rc; shift 2
  o=$(bash "$HELPER" "$@" 2>&1); rc=$?
  if [ "$rc" -eq 2 ] && printf '%s' "$o" | grep -qF -- "$want"; then ok; REFUSALS="$REFUSALS$o"$'\n'; else bad "$n (rc=$rc): $o"; fi
}
refuse bare-base 'did you mean origin/main?' prep --no-pr --base main --check
refuse base-is-head 'names this branch itself' prep --no-pr --base origin/feat/x --check
refuse base-is-head-casefold 'names this branch itself' prep --no-pr --base origin/FEAT/x --check
refuse unfetched-base 'could not be fetched' prep --no-pr --base origin/no-such-branch --check
refuse base-head-alias "origin's HEAD alias" prep --no-pr --base origin/HEAD --check
refuse base-bad-chars 'not a valid ref name' prep --no-pr --base 'origin/a..b' --check
refuse head-mismatch 'check out main first' prep --no-pr --base origin/main --head main --check
refuse head-bad-chars 'characters outside' prep --no-pr --base origin/main --head 'x$(id)' --check
refuse no-base 'needs --base origin/<branch>' prep --no-pr --check
refuse pr-and-nopr 'exclusive' prep --no-pr --pr 5 --base origin/main
refuse base-without-nopr 'go with --no-pr only' prep --pr 5 --base origin/main
git checkout -q --detach
refuse detached 'git switch <branch>' prep --no-pr --base origin/main --check
git checkout -q feat/x
N=$(printf '%s' "$REFUSALS" | grep -c . ); U=$(printf '%s' "$REFUSALS" | sort -u | grep -c .)
[ "$N" -eq "$U" ] && ok || bad "two refusals print the same message ($N lines, $U distinct)"

# 8b. the no-PR bundle: judged with its args, the slug-named §14 accepted (and by post).
PRE7=$(git rev-parse --short=7 HEAD)
mkdir -p docs/audits; printf '# §14\n' > "docs/audits/solo-dev-selfmerge-2026-10-13-feat-x-$PRE7.md"
git add -A; git commit -qm 'no-pr §14'
bash "$HELPER" carry --no-drain > "$T/carry-np.json" 2>/dev/null
bash "$HELPER" prep --no-pr --base origin/main > "$T/noprep.txt" 2>/dev/null; rc=$?
[ "$rc" -eq 0 ] && ok || bad "no-PR prep exited $rc"
J=$("$NODE" "$T/judge.cjs" noprep "$T/noprep.txt" "$T/carry-np.json" '{"mode":"prep","noPr":true,"base":"origin/main","head":"feat/x"}')
for c in noprep-target noprep-bundle-not-a-pr-bundle noprep-other-base-refused noprep-verify-slug-and-deferred-body noprep-supplied-entries-fail pr-mode-accepts-noprep-record post-accepts-noprep-record; do
  printf '%s\n' "$J" | grep -q "^OK $c" && ok || bad "noprep $c: $J"
done
bash "$HELPER" prep --pr 78 > "$T/prmode.txt" 2>/dev/null
J=$("$NODE" "$T/judge.cjs" same-facts "$T/prmode.txt" "$T/noprep.txt"); printf '%s\n' "$J" | grep -q '^OK' && ok || bad "$J"
KEYF=$(cd .git/lettuce/closeout-inputs && ls feat-x-*.json 2>/dev/null | head -n 1)
J=$("$NODE" "$T/judge.cjs" slug 'feat/x' "$KEYF" "$(git rev-parse --short=7 HEAD)"); printf '%s\n' "$J" | grep -q '^OK' && ok || bad "$J"

# 8c. a rename OUT of a trip-wire path is carried: its OLD path is in the branch diff.
git checkout -q main; mkdir -p auth; printf 'export const session = 1\n' > auth/session.ts; git add -A; git commit -qm 'auth file'
git push -q origin main; git fetch -q origin; git checkout -q feat/x; git merge -q --no-edit origin/main
git mv auth/session.ts docs/session.md; git commit -qm 'rename out of auth'
bash "$HELPER" prep --no-pr --base origin/main > "$T/noprep-ren.txt" 2>/dev/null
F=.git/lettuce/closeout-inputs/feat-x-$(git rev-parse --short=7 HEAD).json
grep -q '"auth/session.ts"' "$F" && grep -q '"docs/session.md"' "$F" && ok || bad "the rename's old path is not in the branch diff: $(grep -o '"branchDiff":[^]]*]' "$F" | head -c 300)"

# 9. the PR-body append (closeoutBodyAppendCmd), RUN against the stub gh: it appends
# the line once, skips it when present, and never edits after a failed read (codex r2).
"$NODE" -e '
const src = require("fs").readFileSync(process.argv[1], "utf8").split("\n")
let on = false; const r = []
for (const l of src) { if (l.includes("CLOSEOUT-ARGS-PURE-START")) { on = true; continue } if (l.includes("CLOSEOUT-ARGS-PURE-END")) on = false; else if (on) r.push(l) }
eval(r.join("\n") + "\nglobalThis.C = closeoutBodyAppendCmd")
process.stdout.write(C(77, "Close-out: no decisions or observations").replace(/^```\n|```\n$/g, ""))' "$EMITTER" > "$T/append.sh"
printf 'Body line one\nBody line two\n' > "$GHSTUB/body.txt"; rm -f "$GHSTUB/edited"
bash "$T/append.sh" && [ -f "$GHSTUB/edited" ] && head -n 2 "$GHSTUB/edited" | cmp -s - "$GHSTUB/body.txt" && tail -n 1 "$GHSTUB/edited" | grep -qx 'Close-out: no decisions or observations' && ok || bad "body append did not append the line after the intact body: $(cat "$GHSTUB/edited" 2>/dev/null)"
cp "$GHSTUB/edited" "$GHSTUB/body.txt"; rm -f "$GHSTUB/edited"
bash "$T/append.sh"; [ ! -f "$GHSTUB/edited" ] && ok || bad "body append edited a body that already had the line"
printf 'Body\n' > "$GHSTUB/body.txt"; rm -f "$GHSTUB/edited"
GHSTUB_FAIL_READ=1 bash "$T/append.sh" 2>/dev/null; [ ! -f "$GHSTUB/edited" ] && ok || bad "body append EDITED after a failed read: $(cat "$GHSTUB/edited" 2>/dev/null)"

# 9a. #671's pure checks, judged by the sliced emitter (also pinned in run.sh).
J=$("$NODE" "$T/judge.cjs" p671)
for c in p671-consent-denies p671-consent-grants p671-carryfiled-grammar; do printf '%s\n' "$J" | grep -q "^OK $c" && ok || bad "$c: $J"; done

# 9b. a FAILED or TRUNCATED `git diff -z` is never a complete file list (#671, LMZ 1.99m /
# LAWAP 3.0). 2.0 read the diff through `<(git diff …; printf 'END\0')`: a failure read as
# an empty list, and a record cut mid-path read "<path>END" as a changed file.
REALGIT=$(command -v git); mkdir -p "$T/gitbin"
cat > "$T/gitbin/git" <<GITEOF
#!/usr/bin/env bash
case " \$* " in *" diff -z --name-status "*)
  if [ "\${GITSTUB_DIFF:-}" = fail ]; then exit 128; fi
  if [ "\${GITSTUB_DIFF:-}" = cut ]; then "$REALGIT" "\$@" > "$T/gitbin/full"; n=\$(wc -c < "$T/gitbin/full"); head -c \$((n-3)) "$T/gitbin/full"; exit 0; fi ;;
esac
exec "$REALGIT" "\$@"
GITEOF
chmod +x "$T/gitbin/git"
if [ "$(PATH="$T/gitbin:$PATH" command -v git)" = "$T/gitbin/git" ]; then ok; else bad "the git stub does not resolve first"; fi
GITSTUB_DIFF=fail PATH="$T/gitbin:$PATH" bash "$HELPER" prep --pr 78 > "$T/prep-dfail.txt" 2>/dev/null
sed -n 2p "$T/prep-dfail.txt" | base64 -d 2>/dev/null | grep -q '"branchDiff":"git diff --name-status against the merge base failed (exit 128)' \
  && sed -n 2p "$T/prep-dfail.txt" | base64 -d 2>/dev/null | grep -q '"branchDiff":null' && ok || bad "a failed git diff read as a file list: $(sed -n 2p "$T/prep-dfail.txt" | base64 -d 2>/dev/null | head -c 400)"
GITSTUB_DIFF=cut PATH="$T/gitbin:$PATH" bash "$HELPER" prep --pr 78 > "$T/prep-dcut.txt" 2>/dev/null
sed -n 2p "$T/prep-dcut.txt" | base64 -d 2>/dev/null | grep -q '"branchDiff":"git diff --name-status ended mid-record' && ! sed -n 2p "$T/prep-dcut.txt" | base64 -d 2>/dev/null | grep -q 'END"' \
  && ok || bad "a truncated git diff read as a complete list: $(sed -n 2p "$T/prep-dcut.txt" | base64 -d 2>/dev/null | head -c 400)"
# the control: the same stub, passing through, gives a list and no branchDiff error
PATH="$T/gitbin:$PATH" bash "$HELPER" prep --pr 78 > "$T/prep-dok.txt" 2>/dev/null
! sed -n 2p "$T/prep-dok.txt" | base64 -d 2>/dev/null | grep -q '"branchDiff":"' && ok || bad "the pass-through git stub broke the diff: $(sed -n 2p "$T/prep-dok.txt" | base64 -d 2>/dev/null | head -c 300)"

# 10. absent carry; usage, --version.
rm -f $Q
bash "$HELPER" carry > "$T/absent.json" 2>/dev/null
J=$("$NODE" "$T/judge.cjs" absent "$T/absent.json")
printf '%s\n' "$J" | grep -q '^OK carry-absent' && ok || bad "absent carry: $J ($(cat "$T/absent.json"))"
OUT=$(bash "$HELPER" drain); printf '%s\n' "$OUT" | grep -q '^drained 0: none; remaining 0' && ok || bad "drain of an absent queue: $OUT"
bash "$HELPER" post >/dev/null 2>&1; [ $? -eq 2 ] && ok || bad "post without --pr must be a usage error"
bash "$HELPER" post --pr 1 --worktree /x >/dev/null 2>&1; [ $? -eq 2 ] && ok || bad "post with --worktree must be a usage error"
U=$(bash "$HELPER" 2>&1); for m in carry drain undrain append unlock post prep; do printf '%s\n' "$U" | grep -q "^  $m " && ok || bad "the usage block does not list $m"; done
[ "$(bash "$HELPER" --version)" = 'closeout-inputs 2.7 envelope v2' ] && ok || bad "--version: $(bash "$HELPER" --version 2>&1)"

echo "closeout-inputs: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
