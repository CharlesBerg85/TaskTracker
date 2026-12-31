// closeout-no-require.e2e.cjs — the WHOLE close-out.js executor, run end to end in a
// context with NO require and NO process: the production workflow runtime (OBS-254,
// #375). OBS-286's lesson is that a suite certifying the probe arm certifies nothing
// when the probe arm never runs in production; this drives the arm that DOES run —
// the inputs bundle judged by code — through a stub agent, including agents whose
// status fields lie. Usage: node closeout-no-require.e2e.cjs <path to close-out.js>.
// Exit 0 = every case passed; 1 = a case failed; 2 = the executor threw.
//
// LCX 1.9h: the agent no longer retypes ten command outputs; it returns the two-line
// output of closeout-inputs.sh in `evidence.inputs`, and the carry's bytes arrive in
// args.carry. The cases below still describe each situation in the old per-field
// vocabulary (prView, comments, carry, …) because that is how the situations read;
// `bundle()` turns each into the exact bundle the helper would print, hashed with
// node's OWN crypto — an oracle independent of the script's hand-written SHA-256.
const vm = require('vm')
const fs = require('fs')
const crypto = require('crypto')
const src = fs.readFileSync(process.argv[2], 'utf8').replace(/^export const meta/m, 'const meta')
const script = new vm.Script('(async function(){\n' + src + '\n})()')
// #801: the version the script under test says it is — what a matching checkout copy holds.
const RUNNING = (/^const CLOSEOUT_EXECUTOR_VERSION = '([0-9.]+)'/m.exec(src) || [])[1] || '<none>'
// The pure args region, sliced as run.sh slices it, for the argument cases.
const PURE = (/\/\/ CLOSEOUT-ARGS-PURE-START[^\n]*\n([\s\S]*?)\n\/\/ CLOSEOUT-ARGS-PURE-END/.exec(src) || [])[1] || ''
const normalizeArgs = vm.runInNewContext(PURE + '\nnormalizeCloseoutArgs', { JSON, Object, Array, String, Number, Math, RegExp, Set, Map, Error })

const sha = (s) => crypto.createHash('sha256').update(s, 'utf8').digest('hex')
const canon = (t) => String(t).replace(/\r/g, '').replace(/\n+$/, '')
const isFailed = (v) => typeof v === 'string' && /^<failed/.test(v.trim())
const PREFILTER = /close-out:|<!--\s*(REVIEW|CODEX)-VERDICT/i
const keep = (t) => String(t || '').replace(/\r/g, '').split('\n').filter((l) => PREFILTER.test(l))
const lines = (t) => String(t || '').split('\n').map((l) => l.replace(/\r$/, '')).filter((l) => l.trim())

// LCX 1.9r: bundles are v2 — line 2 is BASE64 of the JSON, line 1 its sha256 and byte
// count, and CARRIED facts travel as [id, outcome] pairs. ORACLE_CARRIED is this suite's
// own copy of the grammar (independent of the script's), applied the way the helper does.
// opt.v === 1 builds the 1.0 shape (full CARRIED lines, the JSON on line 2) for the
// migration-window cases.
const ORACLE_CARRIED = /^CARRIED (C(\d+)-\d+) \(from PR #(\d+)\): [\s\S]*?[^ \t][ \t]+(?:—|-)[ \t]+(RESOLVED|PARKED): [^ \t]/
const pairsOf = (text) => {
  const m = new Map()
  for (const l of String(text || '').split('\n')) { const x = ORACLE_CARRIED.exec(l.replace(/\r$/, '')); if (x && x[2] === x[3]) m.set(x[1], x[4]) }
  return [...m]
}
// A v2 copy that changed one character of the JSON: re-encoded, so it is valid base64
// whose bytes no longer hash to line 1 — what a mangled relay looks like.
const mangle = (inputs, from, to) => {
  const [h, l2] = inputs.replace(/\r/g, '').split('\n')
  const j = Buffer.from(l2, 'base64').toString('utf8')
  if (!j.includes(from)) throw new Error('mangle: no ' + from)
  return h + '\n' + Buffer.from(j.replace(from, to), 'utf8').toString('base64') + '\n'
}
// The old per-field evidence -> { inputs, carryArg }. `carryArg` is what the caller
// would pass as args.carry (undefined when the queue is absent or unreadable).
const bundle = (mode, pr, ev, opt) => {
  const v1 = !!(opt && opt.v === 1)
  const errors = {}
  const data = { v: v1 ? 1 : 2, mode, pr }
  if (opt && opt.noPr) { data.pr = null; data.noPr = true; data.head = opt.head; data.base = opt.base }
  let view = null
  try { view = JSON.parse(ev.prView) } catch (_) { view = null }
  if (!view) errors.view = 'gh pr view failed'
  const body = view && typeof view.body === 'string' ? view.body : ''
  if (mode === 'post') {
    data.view = view && { state: view.state, headRefName: view.headRefName || '', mergeCommit: (view.mergeCommit && view.mergeCommit.oid) || '',
      // GitHub always reports mergedAt for a merged PR; a fixture that leaves it out gets one
      // (#726: it dates queued findings). An explicit '' is the "no merge date" case.
      mergedAt: view.mergedAt === undefined ? '2026-09-27T12:00:00Z' : view.mergedAt,
      mergedBy: (view.mergedBy && view.mergedBy.login) || '', files: (view.files || []).map((f) => f.path) }
    // closeout-inputs.sh relays headRefOid; 2.4 (#856) relays the vend fact beside it.
    if (data.view && typeof view.headRefOid === 'string') data.view.headRefOid = view.headRefOid
    if (ev.vend !== undefined) data.vend = ev.vend
    data.bodyLines = keep(body)
    if (isFailed(ev.comments)) { data.commentLines = null; errors.commentLines = 'gh failed' } else data.commentLines = keep(ev.comments)
    if (ev.router) data.router = ev.router
    else if (isFailed(ev.routerOutput)) data.router = { ok: false, error: ev.routerOutput.trim() }
    else { const j = JSON.parse(ev.routerOutput); data.router = { ok: true, rigor: j.requires.rigor, unresolved: !!j.unresolved } }
    const m = /per-pr-reviewer=([a-z-]+)/.exec(ev.reviewerOutput || '')
    data.reviewer = m ? m[1] : ''
  } else {
    data.view = view && { state: view.state, headRefName: view.headRefName, baseRefName: view.baseRefName }
    data.bodyLines = keep(body)
    for (const k of ['headBranch', 'toplevel', 'commonDir', 'sessionCommonDir']) {
      if (isFailed(ev[k])) { data[k] = null; errors[k] = ev[k] } else data[k] = String(ev[k]).replace(/\n+$/, '').trim()
    }
    data.baseCarried = v1 ? lines(ev.baseCarried).filter((l) => l.startsWith('CARRIED ')) : pairsOf(ev.baseCarried)
    data.branchCarried = v1 ? lines(ev.branchCarried).filter((l) => l.startsWith('CARRIED ')) : pairsOf(ev.branchCarried)
    if (!v1) { data.headSha = 'a'.repeat(40); data.baseTipSha = 'b'.repeat(40); data.mergeBaseSha = 'c'.repeat(40) }
    if (isFailed(ev.branchDiff)) { data.branchDiff = null; errors.branchDiff = ev.branchDiff } else data.branchDiff = lines(ev.branchDiff)
    if (isFailed(ev.porcelain)) { data.porcelain = null; errors.porcelain = ev.porcelain } else data.porcelain = lines(ev.porcelain)
    data.handoff = ev.handoff || { exists: true, sha256: 'h' }
    // #862: closeout-inputs.sh 2.5 relays the frozen-history list; [] = a records-only branch
    if (ev.frozenTouched === null) { data.frozenTouched = null; errors.frozenTouched = 'unreadable' } else data.frozenTouched = ev.frozenTouched || []
  }
  // The carry FACT. Its path comes from the common dir, as the helper resolves it.
  const cd = String(ev.commonDir || '').replace(/\n+$/, '')
  let carryArg
  if (isFailed(ev.commonDir) || !cd.trim()) { data.carry = null; errors.carry = 'git rev-parse --git-common-dir failed, so the carry path is unknown' }
  else if (isFailed(ev.carry)) { data.carry = null; errors.carry = ev.carry.trim() }
  else {
    const path = cd.replace(/[\\/]+$/, '') + '/lettuce/closeout-carry'
    if (ev.carry === '<absent>') data.carry = { path, absent: true }
    else {
      const t = canon(ev.carry)
      data.carry = { path, absent: false, bytes: Buffer.byteLength(t), sha256: sha(t) }
      // As closeout-inputs.sh 2.0 relays it: the queue's ids (its QID_RE), and `bad` for a
      // line it cannot read or an id reused for other content; post also relays this PR's
      // queued lines. legacyCarryFact = a bundle from before the ids rode in it.
      if (!ev.legacyCarryFact) {
        const ids = [], firsts = new Map(); let bad = 0
        for (const l of t.split('\n').filter((x) => x.trim())) {
          const m = /^\{[ \t]*"id"[ \t]*:[ \t]*"(C(\d+)-\d+)"[ \t]*,[ \t]*"pr"[ \t]*:[ \t]*(\d+)[ \t]*,/.exec(l)
          if (!m || m[2] !== m[3] || !l.endsWith('}')) { bad++; continue }
          if (firsts.has(m[1])) { if (firsts.get(m[1]) !== l) bad++; continue }
          firsts.set(m[1], l); ids.push(m[1])
          if (mode === 'post' && m[2] === String(pr)) (data.prCarryLines = data.prCarryLines || []).push(l)
        }
        data.carry.ids = ids; data.carry.bad = bad
      }
      carryArg = { closeoutCarry: 1, path, absent: false, bytes: Buffer.byteLength(t), sha256: sha(t), text: ev.carry }
    }
  }
  // #801: the records PR (post) and the executor on disk (both modes), as helper 2.3 relays
  // them. A fixture's own `executor` wins; `executor: null` leaves the fact out (helper < 2.3).
  if (mode === 'post' && view) data.view.baseRefName = view.baseRefName === undefined ? 'main' : view.baseRefName
  if (ev.recordsPr !== undefined) { data.recordsPr = ev.recordsPr; data.recordsView = ev.recordsView === undefined ? null : ev.recordsView }
  if (ev.recordsError) errors.recordsView = ev.recordsError
  if (ev.executor !== null) data.executor = ev.executor || { path: '/repo/.claude/workflows/close-out.js', version: RUNNING }
  if (ev.fetchError) errors.fetch = ev.fetchError
  if (ev.budgetError) errors.budget = ev.budgetError
  if (ev.prCarryIds) data.prCarryIds = ev.prCarryIds
  if (ev.prCarryLines) data.prCarryLines = ev.prCarryLines
  data.errors = errors
  const line = JSON.stringify(data)
  if (v1) return { inputs: `closeout-inputs v1 sha256=${sha(line)}\n${line}\n`, carryArg }
  return { inputs: `closeout-inputs v2 sha256=${sha(line)} bytes=${Buffer.byteLength(line, 'utf8')}\n${Buffer.from(line, 'utf8').toString('base64')}\n`, carryArg }
}

// run(args, reply): reply returns { steps, evidence } in the old vocabulary, or
// { steps, raw } to hand the script an exact evidence object. Unless the case says
// noCarryArg, the caller passes the queue as args.carry, as the canon now tells it to.
const run = async (args, agentReply, opt) => {
  const o = opt || {}
  const logs = []
  let prompt = ''
  const first = agentReply('', {})
  let ev = first.raw
  const a = Object.assign({}, args)
  if (!ev && first.evidence) {
    const b = a.noPr
      ? bundle('prep', null, first.evidence, { noPr: true, head: a.head || 'feat/x', base: a.base })
      : bundle(a.mode || 'post', a.pr, first.evidence, o.v1 ? { v: 1 } : undefined)
    ev = { inputs: b.inputs }
    if (b.carryArg && !o.noCarryArg && a.carry === undefined) a.carry = b.carryArg
  }
  const ctx = vm.createContext({
    args: a, JSON, Object, Array, String, Number, Math, Date, RegExp, Set, Map, Error, Promise,
    log: (m) => logs.push(m), phase: () => {},
    agent: async (p) => { prompt = p; return { steps: first.steps, evidence: ev } },
  })
  const res = await script.runInContext(ctx)
  return { res, logs, prompt, args: a }
}
const tryRun = async (args, reply, opt) => { try { return await run(args, reply, opt) } catch (e) { return { threw: String(e && e.message) } } }

const out = []
const check = (name, cond, extra) => out.push(`${cond ? 'PASS' : 'FAIL'} ${name}${cond ? '' : ' :: ' + JSON.stringify(extra).slice(0, 600)}`)

const postEvidence = (o) => Object.assign({
  prView: JSON.stringify({ state: 'MERGED', body: 'x', files: [{ path: 'a.js' }, { path: 'docs/audits/solo-dev-selfmerge-2026-09-27-pr77.md' }, { path: 'docs/orchestration/DECISIONS.md' }, { path: 'docs/orchestration/HANDOFF.md' }],
    mergeCommit: { oid: 'abc' }, mergedAt: '2026-09-27T12:00:00Z', mergedBy: { login: 'c' } }),
  comments: 'hello\n<!-- CODEX-VERDICT\n codex: ran critical: 0 high: 0 targetSHA: abc verdict: PASS -->',
  routerOutput: JSON.stringify({ requires: { rigor: 'full' } }),
  reviewerOutput: 'per-pr-reviewer=codex-review\n',
  commonDir: '/repo/.git\n',
  carry: '<absent>',
}, o)
const postSteps = [
  { name: 'REVIEW COMMENT', status: 'DONE', evidence: 'x' },
  { name: 'ARTIFACTS', status: 'DONE', evidence: 'x' },
  { name: 'GALLERY DEPOSIT', status: 'DEVIATION_LOGGED', evidence: 'withheld by policy — standing hold' },
  { name: 'PM-TOOL FLIP', status: 'SKIPPED_PER_CANON', evidence: 'no ticket' },
  { name: 'QUEUE', status: 'DONE', evidence: 'x' },
]

;(async () => {
  // 1. post, clean: COMPLETE, no require needed, nothing to append.
  let r = await run({ pr: 77 }, () => ({ steps: postSteps, evidence: postEvidence() }))
  check('post-clean-complete', r.res.verdict === 'CLOSE-OUT COMPLETE', r.res)
  check('post-runtime-logged', r.logs.some((l) => /NO require/.test(l)), r.logs)
  check('post-prompt-evidence', /EVIDENCE \(required/.test(r.prompt) && /bash \.claude\/hooks\/closeout-inputs\.sh post --pr 77/.test(r.prompt) &&
    /character for character/.test(r.prompt) && !/routerOutput/.test(r.prompt), '')
  check('post-no-append', r.res.carryAppend === null, r.res.carryAppend)

  // 2. post, no verdict on a full-rigor PR: review FAILED -> INCOMPLETE, finding queued for the caller.
  r = await run({ pr: 77 }, () => ({ steps: postSteps, evidence: postEvidence({ comments: 'no verdict here' }) }))
  check('post-noverdict-incomplete', /^INCOMPLETE/.test(r.res.verdict), r.res.verdict)
  check('post-noverdict-queued', r.res.carryAppend && /"id":"C77-1"/.test(r.res.carryAppend.text) && r.res.carryAppend.path === '/repo/.git/lettuce/closeout-carry', r.res.carryAppend)
  // #726: no args.runDate. The merge date stamps the finding (new Date() is forbidden in the
  // runtime and used to crash here); with no merge date either, QUEUE fails by name, no throw.
  check('post-nodate-merge-day', r.res.carryAppend && /"date":"2026-09-27"/.test(r.res.carryAppend.text), r.res.carryAppend)
  { const nd = await tryRun({ pr: 77 }, () => ({ steps: postSteps, evidence: postEvidence({ comments: 'no verdict here',
      prView: JSON.stringify({ state: 'MERGED', body: 'x', files: [{ path: 'a.js' }], mergeCommit: { oid: 'abc' }, mergedAt: '', mergedBy: { login: 'c' } }) }) }))
    check('post-nodate-refuses', !nd.threw && /^INCOMPLETE/.test(nd.res.verdict) &&
      nd.res.failed.some((s) => /QUEUE/.test(s.name) && /pass args\.runDate/.test(s.evidence)), nd.threw || nd.res) }

  // 3. post, the agent LIES in its status fields but the bundle shows a missing §14: computed wins.
  r = await run({ pr: 77 }, () => ({ steps: postSteps, evidence: postEvidence({ prView: JSON.stringify({ state: 'MERGED', body: '', files: [{ path: 'a.js' }] }) }) }))
  const art = r.res.steps.find((s) => s.name === 'ARTIFACTS')
  check('post-artifacts-computed', art && art.status === 'QUEUED' && /COMPUTED/.test(art.evidence), art)
  // codex r2 (#451): the runtime cannot write the carry, so QUEUE is NOT done — and the
  // verdict NOT complete — until a re-run SEES the entries in the carry.
  const q = r.res.steps.find((s) => s.name === 'QUEUE')
  check('post-queue-not-done-before-persist', /^INCOMPLETE/.test(r.res.verdict) && q && q.status === 'FAILED' &&
    r.res.carryAppend && (r.res.carryAppend.text.match(/\n/g) || []).length === 3 && /RE-RUN/.test(r.res.nextSteps), r.res)
  const appended = r.res.carryAppend.text
  r = await run({ pr: 77 }, () => ({ steps: postSteps, evidence: postEvidence({ prView: JSON.stringify({ state: 'MERGED', body: '', files: [{ path: 'a.js' }] }), carry: appended }) }))
  check('post-rerun-after-append-completes', r.res.verdict === 'CLOSE-OUT COMPLETE' && r.res.carryAppend === null, r.res)

  // 4. post, evidence missing entirely: fails closed.
  r = await run({ pr: 77 }, () => ({ steps: postSteps, raw: {} }))
  check('post-no-evidence-fails', /^INCOMPLETE/.test(r.res.verdict) && r.res.failed.some((s) => s.name === 'EVIDENCE' && /missing evidence\.inputs/.test(s.evidence)), r.res)
  // the comments could not be read: the gate sees no verdict, never an assumed one
  r = await run({ pr: 77 }, () => ({ steps: postSteps, evidence: postEvidence({ comments: '<failed: 502>' }) }))
  check('post-comments-unread-fails', r.res.failed.some((s) => /REVIEW/.test(s.name)), r.res.failed)

  // 5. post, a SUMMARY instead of the helper's output, and a copy off by one character: both fail closed (#477).
  r = await run({ pr: 77 }, () => ({ steps: postSteps, raw: { inputs: 'the PR is merged and has the files; verdict present' } }))
  check('post-paraphrase-fails', r.res.failed.some((s) => s.name === 'EVIDENCE' && /not the output of/.test(s.evidence)), r.res.failed)
  { const good = bundle('post', 77, postEvidence()).inputs
    const mangled = mangle(good, '"state":"MERGED"', '"state": "MERGED"')
    r = await run({ pr: 77 }, () => ({ steps: postSteps, raw: { inputs: mangled } }))
    check('post-bundle-mangled-fails', /^INCOMPLETE/.test(r.res.verdict) && r.res.failed.some((s) => s.name === 'EVIDENCE' && /NOT copied verbatim/.test(s.evidence)), r.res.failed)
    // CRLF and a lost final newline are the transport, not the content: still accepted
    r = await run({ pr: 77 }, () => ({ steps: postSteps, raw: { inputs: good.replace(/\n/g, '\r\n').replace(/\r\n$/, '') } }))
    check('post-bundle-crlf-ok', r.res.verdict === 'CLOSE-OUT COMPLETE', r.res.failed)
    // a bundle gathered for ANOTHER PR is not this run's evidence
    r = await run({ pr: 77 }, () => ({ steps: postSteps, raw: { inputs: bundle('post', 76, postEvidence()).inputs } }))
    check('post-bundle-other-pr-fails', r.res.failed.some((s) => s.name === 'EVIDENCE' && /PR #76/.test(s.evidence)), r.res.failed) }

  // 6. post, existing carry: fresh ids avoid collision, and nothing is removed.
  r = await run({ pr: 77, postMergeFindings: [{ text: 'deploy failed' }] }, () => ({ steps: postSteps,
    evidence: postEvidence({ carry: '{"id":"C77-1","pr":77,"date":"d","finding":"old"}\n' }) }))
  check('post-fresh-id', r.res.carryAppend && /"id":"C77-2"/.test(r.res.carryAppend.text) && !/"C77-1"/.test(r.res.carryAppend.text), r.res.carryAppend)

  // 7. post, unreadable carry with findings: QUEUE FAILED, not silently dropped.
  r = await run({ pr: 77, postMergeFindings: [{ text: 'deploy failed' }] }, () => ({ steps: postSteps, evidence: postEvidence({ carry: '<failed: permission denied>' }) }))
  check('post-carry-unreadable', r.res.failed.some((s) => s.name === 'QUEUE'), r.res.failed)
  // a NON-EMPTY queue, no args.carry, and a bundle WITHOUT the queue's ids (pre-fix
  // helper): the queue cannot be read, so findings cannot be queued
  r = await run({ pr: 77, postMergeFindings: [{ text: 'deploy failed' }] }, () => ({ steps: postSteps,
    evidence: postEvidence({ carry: '{"id":"C77-1","pr":77,"date":"d","finding":"old"}\n', legacyCarryFact: true }) }), { noCarryArg: true })
  check('post-carry-not-passed', r.res.failed.some((s) => s.name === 'QUEUE' && /passed no args\.carry/.test(s.evidence)), r.res.failed)
  // LMZ 12.0 on #597 (2026-10-26): NO args.carry is the default now. The bundle's ids and
  // this PR's queued lines are enough: a fresh id above the queued one, the queued text
  // not queued twice, and a 47 KB queue of OTHER PRs' entries never copied by anyone.
  { const others = Array.from({ length: 140 }, (_, i) => JSON.stringify({ id: `C${500 + i}-1`, pr: 500 + i, date: 'd', finding: 'x'.repeat(320) })).join('\n') + '\n'
    const q77 = '{"id":"C77-1","pr":77,"date":"d","finding":"old"}\n'
    const big = others + q77
    r = await run({ pr: 77, postMergeFindings: [{ text: 'deploy failed' }, { text: 'old' }] }, () => ({ steps: postSteps,
      evidence: postEvidence({ carry: big }) }), { noCarryArg: true })
    check('post-carry-from-bundle', big.length > 47000 && r.res.carryAppend && /"id":"C77-2"/.test(r.res.carryAppend.text) &&
      (r.res.carryAppend.text.match(/\n/g) || []).length === 1 && !/"finding":"old"/.test(r.res.carryAppend.text), { n: big.length, a: r.res.carryAppend })
    // ...and the re-run after the append completes, still with no args.carry.
    const appended2 = r.res.carryAppend.text
    r = await run({ pr: 77, postMergeFindings: [{ text: 'deploy failed' }, { text: 'old' }] }, () => ({ steps: postSteps,
      evidence: postEvidence({ carry: big + appended2 }) }), { noCarryArg: true })
    check('post-carry-from-bundle-rerun-completes', r.res.verdict === 'CLOSE-OUT COMPLETE' && r.res.carryAppend === null, r.res)
    // a line the helper could not read as an entry is never read as absent
    r = await run({ pr: 77, postMergeFindings: [{ text: 'deploy failed' }] }, () => ({ steps: postSteps,
      evidence: postEvidence({ carry: q77 + '{"pr":77,"id":"C77-9","finding":"reordered"}\n' }) }), { noCarryArg: true })
    check('post-carry-bundle-bad-line', r.res.failed.some((s) => s.name === 'QUEUE' && /not a well-formed/.test(s.evidence)), r.res.failed) }

  // 8. LMZ #222/#228/#235: an 11 KB+ PR body. Only the lines a judge reads travel, so the
  // bundle stays small, and the record line deep inside the body is still found.
  { const big = 'Summary\n' + ('Long prose about the change, with `code` and "quotes" — and more.\n').repeat(220) +
      '\nClose-out: no decisions or observations\n' + ('trailing paragraph\n').repeat(40)
    const ev = postEvidence({ prView: JSON.stringify({ state: 'MERGED', body: big, files: [{ path: 'docs/audits/x-pr77.md' }, { path: 'docs/orchestration/HANDOFF.md' }] }) })
    r = await run({ pr: 77 }, () => ({ steps: postSteps, evidence: ev }))
    check('post-big-body-complete', big.length > 11000 && r.res.verdict === 'CLOSE-OUT COMPLETE', { len: big.length, v: r.res.verdict, f: r.res.failed })
    check('post-big-body-bundle-small', bundle('post', 77, ev).inputs.length < 2000, bundle('post', 77, ev).inputs.length) }

  // 9. An inline verdict in the PR BODY satisfies step 1 (LMZ #228).
  r = await run({ pr: 77 }, () => ({ steps: postSteps, evidence: postEvidence({ comments: 'no verdict in comments',
    prView: JSON.stringify({ state: 'MERGED', body: 'Body\n<!-- CODEX-VERDICT v1\n codex: ran verdict: PASS -->\n',
      files: [{ path: 'docs/audits/x-pr77.md' }, { path: 'docs/orchestration/DECISIONS.md' }, { path: 'docs/orchestration/HANDOFF.md' }] }) }) }))
  check('post-inline-body-verdict', r.res.verdict === 'CLOSE-OUT COMPLETE' &&
    (r.res.steps.find((s) => /REVIEW/.test(s.name)) || {}).status === 'ALREADY_DONE', r.res.steps)
  // #862: a merged PR whose records are per-PR files (no shared file touched) is complete,
  // and a records/ README alone is not a record.
  r = await run({ pr: 77 }, () => ({ steps: postSteps, evidence: postEvidence({ comments: 'no verdict in comments',
    prView: JSON.stringify({ state: 'MERGED', body: 'Body\n<!-- CODEX-VERDICT v1\n codex: ran verdict: PASS -->\n',
      files: [{ path: 'docs/audits/x-pr77.md' }, { path: 'docs/orchestration/records/decisions/claude-x.md' }, { path: 'docs/orchestration/records/handoff/claude-x.md' }] }) }) }))
  check('post-per-pr-records-complete', r.res.verdict === 'CLOSE-OUT COMPLETE', r.res.steps)
  r = await run({ pr: 77 }, () => ({ steps: postSteps, evidence: postEvidence({ comments: 'no verdict in comments',
    prView: JSON.stringify({ state: 'MERGED', body: 'Body\n<!-- CODEX-VERDICT v1\n codex: ran verdict: PASS -->\n',
      files: [{ path: 'docs/audits/x-pr77.md' }, { path: 'docs/orchestration/records/decisions/claude-x.md' }, { path: 'docs/orchestration/records/handoff/README.md' }] }) }) }))
  check('post-records-readme-not-handoff', /^INCOMPLETE/.test(r.res.verdict), r.res.verdict)
  // ...and a SELF-REVIEW marker in the body does not.
  r = await run({ pr: 77 }, () => ({ steps: postSteps, evidence: postEvidence({ comments: 'none',
    prView: JSON.stringify({ state: 'MERGED', body: '<!-- SELF-REVIEW-VERDICT x -->', files: [{ path: 'docs/audits/x-pr77.md' }, { path: 'docs/orchestration/DECISIONS.md' }, { path: 'docs/orchestration/HANDOFF.md' }] }) }) }))
  check('post-body-selfreview-not-verdict', /^INCOMPLETE/.test(r.res.verdict), r.res.verdict)

  // 10. #555: a derivation that FAILED is reported as its error, not "undetermined", and
  // the queued finding does not claim a requirement nobody computed.
  r = await run({ pr: 77 }, () => ({ steps: postSteps, evidence: postEvidence({ comments: 'no verdict',
    router: { ok: false, error: 'route-from-diff.sh timed out after 120s' } }) }))
  { const rv = r.res.steps.find((s) => /REVIEW/.test(s.name)) || {}
    check('post-router-error-named', rv.status === 'FAILED' && /route-from-diff\.sh timed out after 120s/.test(rv.evidence) && !/undetermined/.test(rv.evidence), rv)
    check('post-router-error-finding', r.res.carryAppend && /could not be derived \(derivation failed: route-from-diff\.sh timed out/.test(r.res.carryAppend.text) &&
      !/merged without the review its route requires/.test(r.res.carryAppend.text), r.res.carryAppend) }
  // ...and with a verdict present, the named failure does not block.
  r = await run({ pr: 77 }, () => ({ steps: postSteps, evidence: postEvidence({ router: { ok: false, error: 'route-from-diff.sh exit 3: no changed files' } }) }))
  check('post-router-error-verdict-ok', r.res.verdict === 'CLOSE-OUT COMPLETE', r.res.failed)

  // 11. Step 7 is once per close-out (LAMP #148): the prompt carries the key and the
  // look-before-posting rule, and a re-run that finds its update reports ALREADY_DONE.
  { const pmSteps = postSteps.map((s) => /PM/.test(s.name) ? { name: 'PM-TOOL FLIP', status: 'ALREADY_DONE', evidence: 'update 123 already posted' } : s)
    r = await run({ pr: 77, ticketId: 'A-3' }, () => ({ steps: pmSteps, evidence: postEvidence() }))
    check('post-pm-once-prompt', /FIRST LINE is exactly "close-out post — PR #77"/.test(r.prompt) && /do NOT post another/.test(r.prompt), '')
    check('post-pm-rerun-complete', r.res.verdict === 'CLOSE-OUT COMPLETE', r.res.failed) }

  // 12. CLASS VEND (#856, executor 4.4). Referrals #364: a vend PR merged on the gate's
  // vend class, with no verdict and no records by design, and post FAILED step 1 and
  // queued an LC-15 review recovery plus DECISIONS/HANDOFF carries. A judged vend fact
  // from the helper now owes nothing; anything short of one changes nothing.
  { const VH = 'e'.repeat(40), VM = '2026-12-15T18:31:14Z', VS = 'd'.repeat(40)
    const vendView = JSON.stringify({ state: 'MERGED', body: 'chore(vend): canon', headRefOid: VH, mergedAt: VM,
      files: [{ path: 'CLAUDE.md' }, { path: '.claude/vend-record.tsv' }, { path: '.claude/hooks/admin-merge-gate.sh' }],
      mergeCommit: { oid: 'f'.repeat(40) }, mergedBy: { login: 'q' } })
    const vfact = (o) => Object.assign({ ok: true, canonSha: VS, n: 19, head: VH, mergedAt: VM }, o)
    const vendEv = (o) => postEvidence(Object.assign({ prView: vendView, comments: 'no verdict here', carry: '<absent>' }, o))
    const reviewOf = (res) => res.steps.find((x) => /REVIEW/.test(x.name)) || {}
    const artOf = (res) => res.steps.find((x) => /ARTIFACT/.test(x.name)) || {}
    const LINE = `vend: no review owed (canon ${VS}, n=19)`
    r = await run({ pr: 364 }, () => ({ steps: postSteps, evidence: vendEv({ vend: vfact() }) }))
    check('vend-closes-out-clean', r.res.verdict === 'CLOSE-OUT COMPLETE' && r.res.carryAppend === null &&
      reviewOf(r.res).status === 'SKIPPED_PER_CANON' && artOf(r.res).status === 'SKIPPED_PER_CANON', r.res)
    check('vend-records-no-review-owed', r.res.vend === LINE && r.res.nextSteps.includes(`"${LINE}"`) &&
      reviewOf(r.res).evidence.startsWith(LINE), { vend: r.res.vend, next: r.res.nextSteps })
    check('vend-queues-nothing', !(r.res.steps.find((x) => x.name === 'QUEUE') || {}).evidence.match(/LC-15|DECISIONS|HANDOFF/), r.res.steps)
    // The class outranks a stale block left on the PR, as in the gate.
    r = await run({ pr: 364 }, () => ({ steps: postSteps, evidence: vendEv({ vend: vfact(), comments: '<!-- CODEX-VERDICT\n verdict: BLOCK -->' }) }))
    check('vend-outranks-stale-block', r.res.verdict === 'CLOSE-OUT COMPLETE' && reviewOf(r.res).status === 'SKIPPED_PER_CANON', r.res.failed)
    // MUTANT CONTROL: the SAME PR with no vend fact (an ordinary PR, merged without
    // review) still FAILS step 1 and queues the LC-15 recovery and the missing records.
    r = await run({ pr: 364 }, () => ({ steps: postSteps, evidence: vendEv({}) }))
    check('nonvend-unreviewed-still-lc15', /^INCOMPLETE/.test(r.res.verdict) && reviewOf(r.res).status === 'FAILED' &&
      r.res.carryAppend && /merged without the review its route requires .*LC-15/.test(r.res.carryAppend.text) &&
      /HANDOFF/.test(r.res.carryAppend.text) && r.res.vend === null, r.res)
    // ...and with a refused fact, the same, and step 1 says why it is not a vend.
    r = await run({ pr: 364 }, () => ({ steps: postSteps, evidence: vendEv({ vend: { ok: false, why: 'the vend record row for x lies' } }) }))
    check('refused-vend-still-lc15', reviewOf(r.res).status === 'FAILED' && /row for x lies/.test(reviewOf(r.res).evidence) &&
      r.res.carryAppend && /LC-15/.test(r.res.carryAppend.text), r.res)
    // Every malformed or unbound fact is NOT a vend (fail closed).
    const bad = {
      'n-zero': vfact({ n: 0 }), 'n-string': vfact({ n: '19' }), 'n-string-00': vfact({ n: '00' }), 'n-fraction': vfact({ n: 1.5 }),
      'n-negative': vfact({ n: -1 }), 'n-missing': vfact({ n: undefined }), 'ok-string': vfact({ ok: 'true' }),
      'sha-short': vfact({ canonSha: 'd'.repeat(12) }), 'sha-upper': vfact({ canonSha: 'D'.repeat(40) }),
      'head-other': vfact({ head: 'a'.repeat(40) }), 'merged-other': vfact({ mergedAt: '2026-12-15T18:31:15Z' }),
      'array': [vfact()], 'string': 'vend',
    }
    for (const [k, v] of Object.entries(bad)) {
      r = await run({ pr: 364 }, () => ({ steps: postSteps, evidence: vendEv({ vend: v }) }))
      check('vend-fact-refused-' + k, reviewOf(r.res).status === 'FAILED' && r.res.carryAppend && /LC-15/.test(r.res.carryAppend.text) && r.res.vend === null, reviewOf(r.res))
    }
    // An unmerged PR's fact is never a vend at post.
    r = await run({ pr: 364 }, () => ({ steps: postSteps, evidence: vendEv({ vend: vfact(), prView: vendView.replace('"MERGED"', '"OPEN"') }) }))
    check('vend-fact-unmerged-refused', reviewOf(r.res).status !== 'SKIPPED_PER_CANON' && r.res.vend === null, reviewOf(r.res)) }

  // PREP ---------------------------------------------------------------
  const prepSteps = [
    { name: 'CARRY', status: 'DONE', evidence: 'x' }, { name: '§14 AUDIT FILE', status: 'DONE', evidence: 'x' },
    { name: 'DECISIONS', status: 'DONE', evidence: 'x' }, { name: 'OBSERVATIONS', status: 'DONE', evidence: 'x' },
    { name: 'HANDOFF', status: 'DONE', evidence: 'x' }, { name: 'COMMIT', status: 'DONE', evidence: 'x' },
  ]
  const prepEvidence = (o) => Object.assign({
    headBranch: 'feat/x\n', toplevel: '/c/dev/wt\n', prView: JSON.stringify({ state: 'OPEN', headRefName: 'feat/x', baseRefName: 'main', body: '' }),
    commonDir: '/repo/.git', sessionCommonDir: '/repo/.git\n', carry: '<absent>', baseCarried: '', branchCarried: '',
    branchDiff: 'a.js\ndocs/audits/solo-dev-selfmerge-2026-09-27-pr78.md\ndocs/orchestration/records/observations/feat-x.md\ndocs/orchestration/records/handoff/feat-x.md\n',
    porcelain: '',
  }, o)
  const queued = '{"id":"C77-1","pr":77,"date":"d","finding":"deploy failed"}\n'
  r = await run({ pr: 78, mode: 'prep' }, () => ({ steps: prepSteps, evidence: prepEvidence() }))
  check('prep-clean-complete', r.res.verdict === 'PREP COMPLETE', r.res)
  // #681 codex r1: EACH supplied kind needs its own file. The fixture diff carries the
  // observations log and NOT DECISIONS.md, and the body even has the "none" line.
  {
    const dec1 = [{ title: 't', body: 'b' }], obs1 = [{ severity: 'ok', text: 'x', id: 'OBS-1' }]
    const withNone = prepEvidence({ prView: JSON.stringify({ state: 'OPEN', headRefName: 'feat/x', baseRefName: 'main', body: 'Close-out: no decisions or observations' }) })
    const t1 = await run({ pr: 78, mode: 'prep', decisions: dec1, observations: obs1 }, () => ({ steps: prepSteps, evidence: withNone }))
    const s1 = t1.res.steps.find((x) => x.name === 'PREP RECORDS ON BRANCH')
    check('prep-supplied-decisions-need-their-file', /^INCOMPLETE/.test(t1.res.verdict) && s1 && s1.status === 'FAILED' &&
      /records\/decisions\/<branch-slug>\.md: this prep was given decisions/.test(s1.evidence) && !/given observations/.test(s1.evidence), t1.res.steps)
    const t2 = await run({ pr: 78, mode: 'prep', decisions: [], observations: obs1 }, () => ({ steps: prepSteps, evidence: withNone }))
    check('prep-supplied-obs-only-completes', t2.res.verdict === 'PREP COMPLETE', t2.res.failed)
    const t3 = await run(Object.assign({ mode: 'prep', noPr: true, base: 'origin/main', head: 'feat/x' }, { decisions: dec1, observations: obs1 }), () => ({ steps: prepSteps,
      evidence: prepEvidence({ prView: JSON.stringify({ state: 'NO_PR', headRefName: 'feat/x', baseRefName: 'main', body: '' }),
        branchDiff: 'a.js\ndocs/audits/solo-dev-selfmerge-2026-10-13-feat-x-abc1234.md\ndocs/orchestration/records/decisions/feat-x.md\ndocs/orchestration/records/handoff/feat-x.md\n' }) }))
    const s3 = t3.res.steps.find((x) => x.name === 'PREP RECORDS ON BRANCH')
    check('nopr-supplied-obs-need-their-file', /^INCOMPLETE/.test(t3.res.verdict) && s3 && /records\/observations\/<branch-slug>\.md: this prep was given observations/.test(s3.evidence), t3.res.steps)
  }
  // #477: without args.carry the agent is told NOT to read the queue itself.
  check('prep-prompt-no-self-read', /passed no args\.carry/.test(r.prompt) && /Do NOT read/.test(r.prompt), '')
  // codex final round (#451): a queue at an UNRESOLVED path was never read — not an empty one.
  for (const cd of ['<failed: not a git repository>', '', '\n']) {
    r = await run({ pr: 78, mode: 'prep' }, () => ({ steps: prepSteps, evidence: prepEvidence({ commonDir: cd, carry: '<absent>' }) }))
    check('prep-carry-path-unresolved:' + JSON.stringify(cd), /^INCOMPLETE/.test(r.res.verdict) &&
      r.res.failed.some((s) => s.name === 'CARRY' && /never read/.test(s.evidence)), r.res.failed)
  }

  r = await run({ pr: 78, mode: 'prep' }, () => ({ steps: prepSteps, evidence: prepEvidence({ carry: queued }) }))
  check('prep-unfiled-refuses', /^INCOMPLETE/.test(r.res.verdict) && r.res.failed.some((s) => s.name === 'CARRY' && /C77-1/.test(s.evidence)), r.res.failed)
  check('prep-prompt-lists-queue', /read by code and checked against its sha256/.test(r.prompt) && /C77-1 \(from PR #77\): deploy failed/.test(r.prompt), '')

  r = await run({ pr: 78, mode: 'prep', carryFiled: [{ id: 'C77-1', outcome: 'parked', note: 'held by Charles' }] },
    () => ({ steps: prepSteps, evidence: prepEvidence({ carry: queued }) }))
  check('prep-filed-but-no-line', r.res.failed.some((s) => s.name === 'PREP RECORDS ON BRANCH' && /CARRIED <id>/.test(s.evidence)), r.res.failed)

  r = await run({ pr: 78, mode: 'prep', carryFiled: [{ id: 'C77-1', outcome: 'parked', note: 'held by Charles' }] },
    () => ({ steps: prepSteps, evidence: prepEvidence({ carry: queued, branchCarried: 'CARRIED C77-1 (from PR #77): deploy failed — PARKED: held\n' }) }))
  check('prep-filed-complete', r.res.verdict === 'PREP COMPLETE', r.res)

  // #477 / LAMP #148: a 2 KB, backtick-heavy carry line ROUND-TRIPS — through args.carry,
  // its hash, the parse, the prompt and the CARRIED check — where retyping mangled it.
  { const finding = ('PR #450 merged WITHOUT a PASS verdict: `admin-merge-gate` refused at `3344232`; ' +
      'see ```bash\ngh pr view 450 --json comments -q ".comments[].body"\n``` and $HOME/`whoami` — "quoted" \\ back\\slash, é€ — ').repeat(12)
    const long = JSON.stringify({ id: 'C450-1', pr: 450, date: '2026-09-28', finding }) + '\n' + JSON.stringify({ id: 'C450-2', pr: 450, date: 'd', finding: 'short' }) + '\n'
    const ok1 = long.split('\n')[0].length >= 2048
    r = await run({ pr: 78, mode: 'prep', carryFiled: [{ id: 'C450-1', outcome: 'resolved', note: 'n' }, { id: 'C450-2', outcome: 'parked', note: 'm' }] },
      () => ({ steps: prepSteps, evidence: prepEvidence({ carry: long, branchCarried: 'CARRIED C450-1 (from PR #450): x — RESOLVED: n\nCARRIED C450-2 (from PR #450): short — PARKED: m\n' }) }))
    check('carry-2kb-backtick-roundtrip', ok1 && r.res.verdict === 'PREP COMPLETE' && r.prompt.includes(finding.slice(0, 300)), { ok1, v: r.res.verdict, f: r.res.failed })
    // ...and ONE character retyped in it is refused at launch, before any agent runs.
    const b = bundle('prep', 78, prepEvidence({ carry: long }))
    const mangledArg = Object.assign({}, b.carryArg, { text: b.carryArg.text.replace('`3344232`', '`334423`') })
    r = await tryRun({ pr: 78, mode: 'prep', carry: mangledArg }, () => ({ steps: prepSteps, evidence: prepEvidence({ carry: long }) }))
    check('carry-hash-mismatch-refused', r.threw && /NOT passed verbatim/.test(r.threw), r.threw || r.res)
    // ...a faithful copy of a DIFFERENT queue than the one on disk is refused after the run.
    const other = '{"id":"C9-1","pr":9,"date":"d","finding":"x"}\n'
    r = await run({ pr: 78, mode: 'prep', carry: { text: other, sha256: sha(canon(other)) } }, () => ({ steps: prepSteps, evidence: prepEvidence({ carry: long }) }))
    check('carry-stale-arg-refused', r.res.failed.some((s) => s.name === 'CARRY' && /not the queue on disk/.test(s.evidence)), r.res.failed)
    // ...a non-empty queue with NO args.carry and a pre-fix bundle (no ids) fails, naming the command.
    r = await run({ pr: 78, mode: 'prep' }, () => ({ steps: prepSteps, evidence: prepEvidence({ carry: long, legacyCarryFact: true }) }), { noCarryArg: true })
    check('carry-needed-not-passed', r.res.failed.some((s) => s.name === 'CARRY' && /closeout-inputs\.sh carry/.test(s.evidence)), r.res.failed)
    // ...but with the bundle's ids (the default since LMZ 12.0 on #597) no args.carry is needed:
    const filed2 = [{ id: 'C450-1', outcome: 'resolved', note: 'n' }, { id: 'C450-2', outcome: 'parked', note: 'm' }]
    const lines2 = 'CARRIED C450-1 (from PR #450): x — RESOLVED: n\nCARRIED C450-2 (from PR #450): short — PARKED: m\n'
    r = await run({ pr: 78, mode: 'prep', carryFiled: filed2 }, () => ({ steps: prepSteps, evidence: prepEvidence({ carry: long, branchCarried: lines2 }) }), { noCarryArg: true })
    check('prep-carry-from-bundle', r.res.verdict === 'PREP COMPLETE' && /C450-1 — RESOLVED: n/.test(r.prompt) && /carry --no-drain/.test(r.prompt), { v: r.res.verdict, f: r.res.failed })
    // ...an id the caller did not file still refuses, named...
    r = await run({ pr: 78, mode: 'prep', carryFiled: [filed2[1]] }, () => ({ steps: prepSteps, evidence: prepEvidence({ carry: long, branchCarried: lines2 }) }), { noCarryArg: true })
    check('prep-carry-from-bundle-unfiled', /^INCOMPLETE/.test(r.res.verdict) && r.res.failed.some((s) => s.name === 'CARRY' && /C450-1/.test(s.evidence)), r.res.failed)
    // ...and an id reused for different content is refused, never folded.
    r = await run({ pr: 78, mode: 'prep', carryFiled: filed2 }, () => ({ steps: prepSteps,
      evidence: prepEvidence({ carry: long + '{"id":"C450-2","pr":450,"date":"d","finding":"different"}\n', branchCarried: lines2 }) }), { noCarryArg: true })
    check('prep-carry-bundle-reused-id', r.res.failed.some((s) => s.name === 'CARRY' && /reuse an id/.test(s.evidence)), r.res.failed) }

  // codex r3 (#451): a CARRIED line files a finding only in the full form, with the
  // outcome the caller SUPPLIED — not a bare id, not the other outcome.
  r = await run({ pr: 78, mode: 'prep', carryFiled: [{ id: 'C77-1', outcome: 'parked', note: 'held by Charles' }] },
    () => ({ steps: prepSteps, evidence: prepEvidence({ carry: queued, branchCarried: 'CARRIED C77-1 garbage\n' }) }))
  check('prep-carried-malformed', r.res.failed.some((s) => s.name === 'PREP RECORDS ON BRANCH' && /well-formed/.test(s.evidence)), r.res.failed)
  r = await run({ pr: 78, mode: 'prep', carryFiled: [{ id: 'C77-1', outcome: 'parked', note: 'held by Charles' }] },
    () => ({ steps: prepSteps, evidence: prepEvidence({ carry: queued, branchCarried: 'CARRIED C77-1 (from PR #77): deploy failed — RESOLVED: fixed\n' }) }))
  check('prep-carried-wrong-outcome', r.res.failed.some((s) => s.name === 'PREP RECORDS ON BRANCH' && /supplied PARKED/.test(s.evidence)), r.res.failed)

  r = await run({ pr: 78, mode: 'prep' }, () => ({ steps: prepSteps, evidence: prepEvidence({ carry: queued, baseCarried: 'CARRIED C77-1 (from PR #77): x — RESOLVED: y\n' }) }))
  check('prep-already-filed-on-base', r.res.verdict === 'PREP COMPLETE', r.res)

  r = await run({ pr: 78, mode: 'prep' }, () => ({ steps: prepSteps, evidence: prepEvidence({ headBranch: 'main' }) }))
  check('prep-wrong-branch', r.res.failed.some((s) => s.name === 'TARGET'), r.res.failed)

  r = await run({ pr: 78, mode: 'prep' }, () => ({ steps: prepSteps, evidence: prepEvidence({ porcelain: ' M docs/orchestration/records/handoff/feat-x.md\n' }) }))
  check('prep-uncommitted', r.res.failed.some((s) => s.name === 'PREP RECORDS ON BRANCH' && /uncommitted/.test(s.evidence)), r.res.failed)

  r = await run({ pr: 78, mode: 'prep' }, () => ({ steps: prepSteps, evidence: prepEvidence({ prView: JSON.stringify({ state: 'MERGED', headRefName: 'feat/x' }) }) }))
  check('prep-merged-refuses', r.res.failed.some((s) => s.name === 'TARGET' && /not OPEN/.test(s.evidence)), r.res.failed)

  // A NAMED target used to BLOCK every production run (its pre-check needs git). It now
  // stands down with a notice, and the branch the helper read still decides.
  r = await run({ pr: 78, mode: 'prep', targetWorktree: '/c/dev/wt', targetBranch: 'feat/x' }, () => ({ steps: prepSteps, evidence: prepEvidence() }))
  check('prep-named-target-runs', r.res.verdict === 'PREP COMPLETE' && r.logs.some((l) => /cannot run git before the agent/.test(l)), { v: r.res.verdict, logs: r.logs })
  r = await run({ pr: 78, mode: 'prep', targetWorktree: '/c/dev/wt', targetBranch: 'feat/x' }, () => ({ steps: prepSteps, evidence: prepEvidence({ headBranch: 'feat/other' }) }))
  check('prep-named-target-judged', r.res.failed.some((s) => s.name === 'TARGET'), r.res.failed)
  // codex round 1 (#451): with the pre-check stood down, the NAMED target must still be
  // enforced from the bundle — the branch against targetBranch, the root against targetWorktree.
  r = await run({ pr: 78, mode: 'prep', targetBranch: 'feat/y' }, () => ({ steps: prepSteps,
    evidence: prepEvidence({ headBranch: 'feat/x', prView: JSON.stringify({ state: 'OPEN', headRefName: 'feat/x', baseRefName: 'main', body: '' }) }) }))
  check('prep-named-branch-mismatch', r.res.failed.some((s) => s.name === 'TARGET' && /named target branch/.test(s.evidence)), r.res.failed)
  r = await run({ pr: 78, mode: 'prep', targetWorktree: '/c/dev/wt' }, () => ({ steps: prepSteps, evidence: prepEvidence({ toplevel: '/c/dev/other\n' }) }))
  check('prep-named-worktree-mismatch', r.res.failed.some((s) => s.name === 'TARGET' && /named target worktree/.test(s.evidence)), r.res.failed)
  r = await run({ pr: 78, mode: 'prep', targetWorktree: '/c/dev/wt' }, () => ({ steps: prepSteps, evidence: prepEvidence({ toplevel: 'C:/dev/wt\n' }) }))
  check('prep-named-worktree-win-spelling', r.res.verdict === 'PREP COMPLETE', r.res)
  check('prep-evidence-scoped', r.prompt.includes('bash .claude/hooks/closeout-inputs.sh prep --pr 78 --worktree "/c/dev/wt"'), '')
  // #462: in THIS runtime there is no `process`, so the platform cannot be asked. A
  // Windows target path used to take the POSIX absolute-path rule and throw before prep
  // ran — on every Windows machine — while the unit suite stayed green because it
  // injects 'win32'. Nothing is injected here: the path's own shape must carry it.
  for (const [wt, top] of [['C:\\dev\\wt', 'C:/dev/wt\n'], ['C:/dev/wt', 'C:/dev/wt\n'], ['c:\\Dev\\WT', 'C:/dev/wt\n'],
    ['\\\\srv\\share\\wt', '//srv/share/wt\n']]) {
    r = await tryRun({ pr: 78, mode: 'prep', targetWorktree: wt, targetBranch: 'feat/x' }, () => ({ steps: prepSteps, evidence: prepEvidence({ toplevel: top }) }))
    check('prep-win-target-no-process:' + JSON.stringify(wt), !r.threw && r.res.verdict === 'PREP COMPLETE', r.threw || r.res)
  }
  r = await tryRun({ pr: 78, mode: 'prep', targetWorktree: 'C:\\dev\\wt' }, () => ({ steps: prepSteps, evidence: prepEvidence({ toplevel: 'C:/dev/other\n' }) }))
  check('prep-win-target-mismatch-no-process', !r.threw && r.res.failed.some((s) => s.name === 'TARGET' && /named target worktree/.test(s.evidence)), r.threw || r.res.failed)
  // Git Bash's `/c/…` spelling of the same root is the same directory on Windows.
  r = await tryRun({ pr: 78, mode: 'prep', targetWorktree: 'C:\\dev\\wt' }, () => ({ steps: prepSteps, evidence: prepEvidence({ toplevel: '/c/dev/wt\n' }) }))
  check('prep-win-target-gitbash-root-no-process', !r.threw && r.res.verdict === 'PREP COMPLETE', r.threw || r.res)
  r = await tryRun({ pr: 78, mode: 'prep', targetWorktree: 'C:\\dev\\wt' }, () => ({ steps: prepSteps, evidence: prepEvidence({ toplevel: 'C:/dev/wt\n' }) }))
  check('prep-win-target-prompt-scoped', !r.threw && r.prompt.includes('--worktree "C:\\\\dev\\\\wt"'), r.threw || '')
  // The same inference on a POSIX box: the drive/UNC target passes the argument check,
  // and the bundle then refuses it — git reports a `/…` root, or could not enter it.
  for (const [wt, top] of [['C:\\dev\\wt', '/home/u/dev/wt\n'], ['\\\\srv\\share\\wt', '<failed: cannot change to \'\\\\srv\\share\\wt\'>']]) {
    r = await tryRun({ pr: 78, mode: 'prep', targetWorktree: wt }, () => ({ steps: prepSteps, evidence: prepEvidence({ toplevel: top }) }))
    check('prep-win-target-on-posix-refused:' + JSON.stringify(wt), !r.threw && r.res.failed.some((s) => s.name === 'TARGET'), r.threw || r.res.failed)
  }
  // Relative stays refused: shape inference widens WHICH absolute spellings pass, not whether one must be absolute.
  for (const wt of ['dev\\wt', 'C:dev\\wt', 'dev/wt']) {
    r = await tryRun({ pr: 78, mode: 'prep', targetWorktree: wt }, () => ({ steps: prepSteps, evidence: prepEvidence() }))
    check('prep-relative-target-refused-no-process:' + JSON.stringify(wt), r.threw && /ABSOLUTE path/.test(r.threw), r.threw || r.res)
  }

  // codex r2 (#451): the named worktree must be THIS repository — same git common dir as
  // the repo gh read the PR from — not a same-branch checkout of another one.
  r = await run({ pr: 78, mode: 'prep', targetWorktree: '/c/dev/wt' }, () => ({ steps: prepSteps,
    evidence: prepEvidence({ commonDir: '/elsewhere/.git\n' }) }))
  check('prep-named-worktree-other-repo', r.res.failed.some((s) => s.name === 'TARGET' && /DIFFERENT repository/.test(s.evidence)), r.res.failed)
  r = await run({ pr: 78, mode: 'prep', targetWorktree: '/c/dev/wt' }, () => ({ steps: prepSteps,
    evidence: prepEvidence({ commonDir: '<failed: not a git repository>' }) }))
  check('prep-named-worktree-commondir-failed', r.res.failed.some((s) => s.name === 'TARGET'), r.res.failed)
  // codex r2: a FAILED git status is "could not see", never "clean".
  r = await run({ pr: 78, mode: 'prep' }, () => ({ steps: prepSteps, evidence: prepEvidence({ porcelain: '<failed: index.lock exists>' }) }))
  check('prep-porcelain-failed-unverified', r.res.failed.some((s) => s.name === 'PREP RECORDS ON BRANCH' && /UNVERIFIED/.test(s.evidence)), r.res.failed)
  // codex r2: post requires the HANDOFF refresh prep requires.
  r = await run({ pr: 77 }, () => ({ steps: postSteps, evidence: postEvidence({ prView: JSON.stringify({ state: 'MERGED', body: '',
    files: [{ path: 'docs/audits/solo-dev-selfmerge-2026-09-27-pr77.md' }, { path: 'docs/orchestration/DECISIONS.md' }] }) }) }))
  check('post-requires-handoff', (r.res.steps.find((s) => s.name === 'ARTIFACTS') || {}).status === 'QUEUED' && /HANDOFF/.test(r.res.carryAppend && r.res.carryAppend.text), r.res.steps)

  // THE HANDOFF (LCX 1.9h item 3; LMZ 1.38a's ~111 KB file). The whole file inline is
  // refused by name; a PATH is copied and must arrive byte-identical; a DELTA is
  // appended and must end the file. The hashes are the helper's; see closeout-inputs.test.sh.
  r = await tryRun({ pr: 78, mode: 'prep', handoff: 'x'.repeat(120000) }, () => ({ steps: prepSteps, evidence: prepEvidence() }))
  check('prep-handoff-inline-refused', r.threw && /no longer takes the whole HANDOFF\.md inline/.test(r.threw), r.threw || '')
  { const H = 'H'.repeat(10)
    r = await run({ pr: 78, mode: 'prep', handoffPath: '/c/dev/composed/HANDOFF.md' }, () => ({ steps: prepSteps, evidence: prepEvidence({ handoff: { exists: true, sha256: sha(H), rawSha256: sha(H + '\n'), sourceRawSha256: sha(H + '\n') } }) }))
    check('prep-handoff-path-ok', r.res.verdict === 'PREP COMPLETE' && /cp "\/c\/dev\/composed\/HANDOFF\.md" docs\/orchestration\/records\/handoff\/<branch-slug>\.md/.test(r.prompt) && /NEVER append to docs\/orchestration\/DECISIONS\.md/.test(r.prompt) &&
      r.prompt.includes('--handoff-source "/c/dev/composed/HANDOFF.md"') && !r.prompt.includes(H + H), r.res.failed)
    r = await run({ pr: 78, mode: 'prep', handoffPath: '/c/dev/composed/HANDOFF.md' }, () => ({ steps: prepSteps, evidence: prepEvidence({ handoff: { exists: true, sha256: sha(H), rawSha256: sha(H + '\r\n'), sourceRawSha256: sha(H + '\n') } }) }))
    check('prep-handoff-path-mismatch', r.res.failed.some((s) => s.name === 'HANDOFF' && /NOT the file at/.test(s.evidence)), r.res.failed)
    const delta = '## PR #78 — in review\n\nThe new section, with `code`.\n'
    const len = Buffer.byteLength(canon(delta))
    r = await run({ pr: 78, mode: 'prep', handoffDelta: delta }, () => ({ steps: prepSteps, evidence: prepEvidence({ handoff: { exists: true, sha256: 'x', tailBytes: len, tailSha256: sha(canon(delta)), basePrefixOk: true } }) }))
    check('prep-handoff-delta-ok', r.res.verdict === 'PREP COMPLETE' && r.prompt.includes(`--handoff-tail ${len}`) && /as the whole content of docs\/orchestration\/records\/handoff\//.test(r.prompt), r.res.failed)
    r = await run({ pr: 78, mode: 'prep', handoffDelta: delta }, () => ({ steps: prepSteps, evidence: prepEvidence({ handoff: { exists: true, sha256: 'x', tailBytes: len, tailSha256: sha('something else'), basePrefixOk: true } }) }))
    // codex r2 on #577: a file overwritten with JUST the delta ends with it too — the base prefix must hold
    r = await run({ pr: 78, mode: 'prep', handoffDelta: delta }, () => ({ steps: prepSteps, evidence: prepEvidence({ handoff: { exists: true, sha256: 'x', tailBytes: len, tailSha256: sha(canon(delta)), basePrefixOk: false } }) }))
    check('prep-handoff-delta-truncated', r.res.failed.some((s) => s.name === 'HANDOFF' && /does not start with the merge base's copy/.test(s.evidence)), r.res.failed)
    // #862: a prep whose branch changed frozen history does not pass, and an unread check is not clean.
    r = await run({ pr: 78, mode: 'prep' }, () => ({ steps: prepSteps, evidence: prepEvidence({ frozenTouched: ['docs/orchestration/DECISIONS.md'] }) }))
    check('prep-frozen-touched-fails', r.res.failed.some((s) => s.name === 'PREP RECORDS ON BRANCH' && /frozen history alone: it changes docs\/orchestration\/DECISIONS\.md/.test(s.evidence)), r.res.failed)
    r = await run({ pr: 78, mode: 'prep' }, () => ({ steps: prepSteps, evidence: prepEvidence({ frozenTouched: null }) }))
    r = await run({ pr: 78, mode: 'prep' }, () => ({ steps: prepSteps, evidence: prepEvidence({ branchDiff: 'a.js\ndocs/audits/solo-dev-selfmerge-2026-09-27-pr78.md\ndocs/orchestration/records/observations/feat-x.md\ndocs/orchestration/records/handoff/other-branch.md\n' }) }))
    check('prep-other-branch-handoff-refused', r.res.failed.some((s) => s.name === 'PREP RECORDS ON BRANCH' && /records\/handoff\/feat-x\.md/.test(s.evidence)), r.res.failed)
    r = await run({ pr: 78, mode: 'prep' }, () => ({ steps: prepSteps, evidence: prepEvidence({ frozenTouched: null }) }))
    check('prep-frozen-unread-fails',r.res.failed.some((s) => s.name === 'PREP RECORDS ON BRANCH' && /frozen-history check/.test(s.evidence)), r.res.failed)
    r = await run({ pr: 78, mode: 'prep', handoffDelta: delta }, () => ({ steps: prepSteps, evidence: prepEvidence({ handoff: { exists: true, sha256: 'x', tailBytes: len, tailSha256: sha('something else'), basePrefixOk: true } }) }))
    check('prep-handoff-delta-mismatch', r.res.failed.some((s) => s.name === 'HANDOFF' && /does NOT end with the supplied section/.test(s.evidence)), r.res.failed) }

  // codex r1 on #577: a FAILED base fetch taints the base's CARRIED lines and the branch
  // diff — both computed against a ref that may be stale — so prep must not pass on them.
  r = await run({ pr: 78, mode: 'prep' }, () => ({ steps: prepSteps, evidence: prepEvidence({ fetchError: 'git fetch origin main failed' }) }))
  check('prep-fetch-failed-taints-base', /^INCOMPLETE/.test(r.res.verdict) && r.res.failed.some((s) => s.name === 'PREP RECORDS ON BRANCH' && /could not read the branch diff/.test(s.evidence)), r.res.failed)

  // "NONE" versus "ALREADY FILED" (#477 item 2): filed-elsewhere input never yields the
  // false "no decisions or observations" line, and its true line satisfies verification.
  { const fe = { decisions: { filedElsewhere: "LMZ PR #246's §14 file" }, observations: [] }
    const diffNoRecords = 'a.js\ndocs/audits/solo-dev-selfmerge-2026-09-27-pr78.md\ndocs/orchestration/records/handoff/feat-x.md\n'
    r = await run(Object.assign({ pr: 78, mode: 'prep' }, fe), () => ({ steps: prepSteps, evidence: prepEvidence({ branchDiff: diffNoRecords,
      prView: JSON.stringify({ state: 'OPEN', headRefName: 'feat/x', baseRefName: 'main',
        body: "Body\n\nClose-out: decisions and observations filed elsewhere — decisions: LMZ PR #246's §14 file; observations: none\n" }) }) }))
    check('prep-filed-elsewhere-no-false-claim', !/Close-out: no decisions or observations/.test(r.prompt) &&
      r.prompt.includes("Close-out: decisions and observations filed elsewhere — decisions: LMZ PR #246's §14 file; observations: none") &&
      /NOTHING TO APPEND/.test(r.prompt), '')
    check('prep-filed-elsewhere-verifies', r.res.verdict === 'PREP COMPLETE', r.res.failed)
    r = await run(Object.assign({ pr: 78, mode: 'prep' }, fe), () => ({ steps: prepSteps, evidence: prepEvidence({ branchDiff: diffNoRecords,
      prView: JSON.stringify({ state: 'OPEN', headRefName: 'feat/x', baseRefName: 'main', body: 'Close-out: decisions and observations filed elsewhere — x' }) }) }))
    check('prep-filed-line-needs-where', r.res.failed.some((s) => s.name === 'PREP RECORDS ON BRANCH'), r.res.failed)
    r = await run(Object.assign({ pr: 78, mode: 'prep' }, fe), () => ({ steps: prepSteps, evidence: prepEvidence({ branchDiff: diffNoRecords }) }))
    check('prep-filed-elsewhere-line-owed', r.res.failed.some((s) => s.name === 'PREP RECORDS ON BRANCH'), r.res.failed)
    // the body append never retypes the body, and edits only after a clean read + miss
    r = await run({ pr: 78, mode: 'prep', decisions: [], observations: [] }, () => ({ steps: prepSteps, evidence: prepEvidence() }))
    check('prep-body-append-safe', /\( set -e\n/.test(r.prompt) && /gh pr view 78 --json body -q \.body > "\$f\.raw"\n/.test(r.prompt) && /\[ "\$rc" -eq 1 \]\n/.test(r.prompt) && /cmp -s - "\$f\.body"/.test(r.prompt) &&
      !/--json body`, then/.test(r.prompt), '') }

  // ── LCX 1.9r (#597, #602) ───────────────────────────────────────────────────
  // THE v1 WINDOW: a 1.0 helper's bundle is still judged, with a note naming the vend.
  r = await run({ pr: 77 }, () => ({ steps: postSteps, evidence: postEvidence() }), { v1: true })
  check('v1-bundle-judged-with-note', r.res.verdict === 'CLOSE-OUT COMPLETE' &&
    r.res.steps.some((s) => s.name === 'INPUTS VERSION' && /Vend .*closeout-inputs\.sh 2\.0 together with close-out\.js 4\.0/.test(s.evidence)), r.res.steps)
  r = await run({ pr: 78, mode: 'prep' }, () => ({ steps: prepSteps, evidence: prepEvidence({
    baseCarried: 'CARRIED C77-1 (from PR #77): deploy failed — RESOLVED: redeployed\n', carry: queued }) }), { v1: true })
  check('v1-prep-carried-lines-still-read', r.res.verdict === 'PREP COMPLETE' && r.res.steps.some((s) => s.name === 'CARRY' && /no queued/.test(s.evidence)), r.res)
  { const good = bundle('post', 77, postEvidence()).inputs
    r = await run({ pr: 77 }, () => ({ steps: postSteps, raw: { inputs: good.replace('closeout-inputs v2 ', 'closeout-inputs v3 ') } }))
    check('v3-bundle-refused', r.res.failed.some((s) => s.name === 'EVIDENCE' && /v3 bundle/.test(s.evidence)), r.res.failed)
    // the relay size is in the run log, against the budget symbol
    r = await run({ pr: 77 }, () => ({ steps: postSteps, raw: { inputs: good } }))
    check('relay-size-logged', r.logs.some((l) => /^inputs: \d+ bytes of 8192 \(base64\)$/.test(l)), r.logs)
    // HTML-escaping the relay (LMZ #403) cannot happen to base64; a copy that wraps it is accepted
    const [h, l2] = good.split('\n')
    r = await run({ pr: 77 }, () => ({ steps: postSteps, raw: { inputs: h + '\r\n' + l2.slice(0, 50) + '\n' + l2.slice(50) + '\n' } }))
    check('v2-wrapped-copy-accepted', r.res.verdict === 'CLOSE-OUT COMPLETE', r.res.failed) }

  // OVER BUDGET: the helper relayed a pointer; nothing is judged, nothing certified.
  r = await run({ pr: 77 }, () => ({ steps: postSteps, evidence: postEvidence({ budgetError: 'relay 9000 bytes > budget 8192; … ⚠️ FALLBACK (close-out evidence over the relay budget, #597 class): full inputs at /x sha256 ab (1 B) — and file it: gh issue create …' }) }))
  check('budget-over-fails-closed', /^INCOMPLETE/.test(r.res.verdict) && r.res.failed.some((s) => s.name === 'EVIDENCE' && /over the relay budget/.test(s.evidence) && /FALLBACK/.test(s.evidence)), r.res.failed)

  // ALREADY_DONE: carryFiled names an id the drain removed (it is CARRIED on the base).
  r = await run({ pr: 78, mode: 'prep', carryFiled: [{ id: 'C77-1', outcome: 'resolved', note: 'redeployed' }] }, () => ({ steps: prepSteps,
    evidence: prepEvidence({ baseCarried: 'CARRIED C77-1 (from PR #77): deploy failed — RESOLVED: redeployed\n', carry: '<absent>' }) }))
  check('carryfiled-already-carried-is-already-done', r.res.verdict === 'PREP COMPLETE' &&
    r.res.steps.some((s) => s.name === 'CARRY' && s.status === 'ALREADY_DONE' && /already CARRIED on the base/.test(s.evidence)) &&
    r.prompt.includes('--carry-filed C77-1'), r.res.steps)
  r = await run({ pr: 78, mode: 'prep', carryFiled: [{ id: 'C77-9', outcome: 'resolved', note: 'typo' }] }, () => ({ steps: prepSteps, evidence: prepEvidence() }))
  check('carryfiled-unknown-still-refused', r.res.failed.some((s) => s.name === 'CARRY' && /"C77-9"/.test(s.evidence)), r.res.failed)

  // THE HIGH-WATER: post's own entries were drained; a re-run allocates ABOVE them and
  // does not re-queue a text it already queued (the 1.9r CEO-review critical).
  r = await run({ pr: 77, postMergeFindings: [{ text: 'deploy failed' }, { text: 'gallery push failed' }] }, () => ({ steps: postSteps,
    evidence: postEvidence({ carry: '<absent>', prCarryIds: ['C77-1', 'C77-2'], prCarryLines: ['{"id":"C77-1","pr":77,"date":"d","finding":"deploy failed"}'] }) }))
  check('post-high-water-after-drain', r.res.carryAppend && /"id":"C77-3"/.test(r.res.carryAppend.text) && !/deploy failed/.test(r.res.carryAppend.text) &&
    /append --from/.test(r.res.nextSteps), r.res.carryAppend)

  // #592: post accepts the §14 file a NO-PR prep named by the head branch.
  r = await run({ pr: 77 }, () => ({ steps: postSteps, evidence: postEvidence({ prView: JSON.stringify({ state: 'MERGED', headRefName: 'feat/x', body: '',
    files: [{ path: 'docs/audits/solo-dev-selfmerge-2026-10-13-feat-x-abc1234.md' }, { path: 'docs/orchestration/DECISIONS.md' }, { path: 'docs/orchestration/HANDOFF.md' }] }) }) }))
  check('post-accepts-slug-record', r.res.verdict === 'CLOSE-OUT COMPLETE', r.res.failed)
  r = await run({ pr: 77 }, () => ({ steps: postSteps, evidence: postEvidence({ prView: JSON.stringify({ state: 'MERGED', headRefName: 'feat/other', body: '',
    files: [{ path: 'docs/audits/solo-dev-selfmerge-2026-10-13-feat-x-abc1234.md' }, { path: 'docs/orchestration/DECISIONS.md' }, { path: 'docs/orchestration/HANDOFF.md' }] }) }) }))
  check('post-refuses-other-branch-slug', /^INCOMPLETE/.test(r.res.verdict), r.res.verdict)

  // NO-PR PREP (#602): the args, the prompt, the judge, the result.
  const npArgs = { mode: 'prep', noPr: true, base: 'origin/main', head: 'feat/x' }
  for (const [name, a, re] of [
    ['nopr-bare-base', { mode: 'prep', noPr: true, base: 'main' }, /did you mean "origin\/main"/],
    ['nopr-head-injection', { mode: 'prep', noPr: true, base: 'origin/main', head: 'x$(id)' }, /plain branch name/],
    ['nopr-base-is-head', { mode: 'prep', noPr: true, base: 'origin/feat/x', head: 'FEAT/x' }, /names the head branch itself/],
    ['nopr-with-post', { mode: 'post', noPr: true, base: 'origin/main' }, /prep-only/],
    ['nopr-with-pr', { mode: 'prep', noPr: true, base: 'origin/main', pr: 5 }, /pr OR noPr/],
    ['base-without-nopr', { mode: 'prep', pr: 5, base: 'origin/main' }, /belong to a no-PR prep/],
  ]) {
    const t = await tryRun(a, () => ({ steps: prepSteps, evidence: prepEvidence() }))
    check(name, t.threw && re.test(t.threw), t.threw || t.res)
  }
  const npEv = (o) => prepEvidence(Object.assign({ prView: JSON.stringify({ state: 'NO_PR', headRefName: 'feat/x', baseRefName: 'main', body: '' }),
    branchDiff: 'a.js\ndocs/audits/solo-dev-selfmerge-2026-10-13-feat-x-abc1234.md\ndocs/orchestration/records/handoff/feat-x.md\n' }, o))
  // #671: the "no decisions or observations" line is a CLAIM, so it is made only from an
  // explicit [] / [] — the control case. Omitted or non-empty entries never defer.
  const npNone = Object.assign({}, npArgs, { decisions: [], observations: [] })
  r = await run(npNone, () => ({ steps: prepSteps, evidence: npEv() }))
  check('nopr-prep-complete', r.res.verdict === 'PREP COMPLETE' && r.res.pr === null && r.res.head === 'feat/x' &&
    r.res.preparedAtHead === 'a'.repeat(40) && r.res.prBodyLine === 'Close-out: no decisions or observations' &&
    new RegExp('open the PR on exactly ' + 'a'.repeat(40)).test(r.res.nextSteps), r.res)
  check('nopr-none-deferred', (() => { const s = r.res.steps.find((x) => x.name === 'PREP RECORDS ON BRANCH'); return s && s.status === 'DONE' && /DEFERRED/.test(s.evidence) })(), r.res.steps)
  // THE HIGH (LAWAP 3.0 / LMZ 1.99m): entries supplied, neither records file in the diff.
  // Before #671 this was PREP COMPLETE with prBodyLine "no decisions or observations".
  for (const [name, extra] of [
    ['nopr-supplied-dec-fails', { decisions: [{ title: 't', body: 'b' }], observations: [] }],
    ['nopr-supplied-obs-fails', { decisions: [], observations: [{ severity: 'ok', text: 'x', id: 'OBS-1' }] }],
    ['nopr-supplied-both-fails', { decisions: [{ title: 't', body: 'b' }], observations: [{ severity: 'ok', text: 'x', id: 'OBS-1' }] }],
    ['nopr-omitted-fails', {}],
  ]) {
    const t = await run(Object.assign({}, npArgs, extra), () => ({ steps: prepSteps, evidence: npEv() }))
    const s = t.res.steps.find((x) => x.name === 'PREP RECORDS ON BRANCH')
    check(name, /^INCOMPLETE/.test(t.res.verdict) && s && s.status === 'FAILED' && /never deferred/.test(s.evidence) &&
      t.res.prBodyLine === undefined && !/no decisions or observations/.test(t.res.nextSteps), t.res)
  }
  // ...and supplied entries that DID land in the diff still complete, with no body line.
  r = await run(Object.assign({}, npArgs, { decisions: [{ title: 't', body: 'b' }], observations: [] }), () => ({ steps: prepSteps,
    evidence: npEv({ branchDiff: 'a.js\ndocs/audits/solo-dev-selfmerge-2026-10-13-feat-x-abc1234.md\ndocs/orchestration/records/decisions/feat-x.md\ndocs/orchestration/records/handoff/feat-x.md\n' }) }))
  check('nopr-supplied-written-completes', r.res.verdict === 'PREP COMPLETE' && r.res.prBodyLine === undefined, r.res)
  // filedElsewhere is a TRUE line and still defers.
  r = await run(Object.assign({}, npArgs, { decisions: { filedElsewhere: 'wiki/x' }, observations: [] }), () => ({ steps: prepSteps, evidence: npEv() }))
  check('nopr-filed-elsewhere-defers', r.res.verdict === 'PREP COMPLETE' && /filed elsewhere — decisions: wiki\/x/.test(r.res.prBodyLine || ''), r.res)
  r = await run(npNone, () => ({ steps: prepSteps, evidence: npEv() }))
  check('nopr-prompt', /NO-PR PREP/.test(r.prompt) && r.prompt.includes('bash .claude/hooks/closeout-inputs.sh prep --no-pr --base origin/main --head feat/x --check') &&
    /solo-dev-selfmerge-.+?-feat-x-<pre7>\.md/.test(r.prompt) && /NO PR YET: do NOT edit any PR body/.test(r.prompt) && !/gh pr edit/.test(r.prompt) &&
    !/PR #null|PR #undefined/.test(r.prompt), r.prompt.slice(0, 400))
  r = await run(npArgs, () => ({ steps: prepSteps, evidence: npEv({ branchDiff: 'a.js\ndocs/audits/solo-dev-selfmerge-2026-10-13-feat-x-abc1234.md\ndocs/orchestration/records/decisions/feat-x.md\ndocs/orchestration/records/handoff/feat-x.md\n' }) }))
  check('nopr-no-body-line-when-records-in-diff', r.res.verdict === 'PREP COMPLETE' && r.res.prBodyLine === undefined, r.res)
  r = await run(npArgs, () => ({ steps: prepSteps, evidence: npEv({ branchDiff: 'a.js\ndocs/audits/solo-dev-selfmerge-2026-10-13-pr78.md\ndocs/orchestration/records/handoff/feat-x.md\n' }) }))
  check('nopr-needs-slug-record', r.res.failed.some((s) => s.name === 'PREP RECORDS ON BRANCH' && /feat-x-<7 hex>/.test(s.evidence)), r.res.failed)
  r = await run(npArgs, () => ({ steps: prepSteps, raw: { inputs: bundle('prep', 78, npEv()).inputs } }))
  check('nopr-refuses-pr-bundle', r.res.failed.some((s) => s.name === 'EVIDENCE' && /not for a no-PR prep/.test(s.evidence)), r.res.failed)
  r = await run(npArgs, () => ({ steps: prepSteps, raw: { inputs: bundle('prep', null, npEv(), { noPr: true, head: 'feat/x', base: 'origin/other' }).inputs } }))
  check('nopr-refuses-other-base', r.res.failed.some((s) => s.name === 'EVIDENCE' && /against origin\/other/.test(s.evidence)), r.res.failed)

  // #671 (LAWAP 3.0): the probe arm's queue append ALLOCATES UNDER THE LOCK. The arm needs
  // `require`, so the function is lifted from the source and run in node directly. A
  // writer appends C77-1 AFTER the run's earlier read; the append must see it and take C77-2.
  {
    const m = /\nconst closeoutLockedAppend = \(carryPath, build\) => \{[\s\S]*?\n\}\n/.exec(src)
    check('locked-append-build-signature', !!m, 'closeoutLockedAppend no longer takes (carryPath, build)')
    if (m) {
      const os = require('os'), path = require('path')
      const lockedAppend = vm.runInNewContext('(' + m[0].replace(/^\nconst closeoutLockedAppend = /, '').replace(/\n$/, '') + ')',
        { require, process, Atomics, SharedArrayBuffer, Int32Array, Math, Date, JSON })
      const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'co-lock-'))
      const q = path.join(dir, 'closeout-carry')
      const earlier = ''                                  // what the run read before the lock
      fs.writeFileSync(q, '{"id":"C77-1","pr":77,"date":"d","finding":"other run"}\n') // a concurrent append
      let seen = null
      const res = lockedAppend(q, (cur) => {
        seen = cur
        const n = Math.max(0, ...cur.split('\n').map((l) => (/"id":"C77-(\d+)"/.exec(l) || [0, 0])[1]).map(Number)) + 1
        const e = { id: `C77-${n}`, pr: 77, date: 'd', finding: 'mine' }
        return { text: JSON.stringify(e) + '\n', added: [e] }
      })
      const after = fs.readFileSync(q, 'utf8')
      check('locked-append-allocates-under-lock', res && res.added[0].id === 'C77-2' && seen !== earlier && /"C77-1"/.test(seen) &&
        (after.match(/"id":"C77-1"/g) || []).length === 1 && /"id":"C77-2"/.test(after) && !fs.existsSync(q + '.lock'), { res, after })
      // a build that cannot read the queue writes NOTHING and releases the lock
      const before = fs.readFileSync(q, 'utf8')
      check('locked-append-null-build-writes-nothing', lockedAppend(q, () => null) === null && fs.readFileSync(q, 'utf8') === before && !fs.existsSync(q + '.lock'), '')
    }
  }

  // #671 (LMZ 1.99m): the probe arm's §14 check needs the head branch to accept a no-PR
  // slug record. The arm never runs here, so the wire is checked as source: the view asks
  // for headRefName AND the probe's closeoutArtifactCheck call passes it on.
  check('probe-view-has-headrefname', /closeoutSh\(`gh pr view \$\{opts\.pr\} --json state,files,body,headRefName,headRefOid,baseRefName,mergedAt`\)/.test(src) &&
    /artifacts = closeoutArtifactCheck\(\{ ok: true, pr: opts\.pr, state: view\.state,[^}]*headRefName: typeof view\.headRefName === 'string'/.test(src),
    'the probe arm no longer reads or passes headRefName to the §14 matcher')
  // #801: ...and the probe arm reads the records PR and hands it, and the work PR's base, to the check.
  check('probe-reads-records-pr', /closeoutSh\(`gh pr view \$\{opts\.recordsPr\} --json state,files,body,title,baseRefName,mergedAt`\)/.test(src) &&
    /baseRefName: typeof view\.baseRefName === 'string' \? view\.baseRefName : '', recordsPr: opts\.recordsPr, records: probeRecords/.test(src),
    'the probe arm no longer reads the records PR or passes it on')

  // ── #801: RECORDS IN A SEPARATE MERGED PR (LAW #1361 → #1362) ───────────────
  // The work PR merged before prep; its records merged in a follow-up PR. Post used to
  // queue them as missing (C1361-1/2). With artifacts.filedElsewhere naming that PR, and
  // GitHub showing it MERGED into the same base, naming the work PR, and carrying the
  // records, step 2 is DONE and nothing is queued; anything less is today's QUEUED.
  {
    const workOnly = JSON.stringify({ state: 'MERGED', baseRefName: 'main', body: 'test-only change', files: [{ path: 'app/api/x.test.ts' }],
      mergeCommit: { oid: 'abc' }, mergedAt: '2026-12-10T17:30:52Z', mergedBy: { login: 'c' } })
    const recFiles = ['docs/orchestration/DECISIONS.md', 'docs/orchestration/HANDOFF.md', 'docs/orchestration/_observations-log.md']
    const rec = (o) => Object.assign({ state: 'MERGED', baseRefName: 'main', mergedAt: '2026-12-10T18:28:50Z', mergeCommit: 'def', mentionsPr: true, files: recFiles }, o)
    const args = { pr: 1361, metaChore: true, artifacts: { filedElsewhere: '#1362' } }
    const runRec = (rv, extra) => run(Object.assign({}, args, extra && extra.args), () => ({ steps: postSteps,
      evidence: postEvidence(Object.assign({ prView: workOnly, recordsPr: 1362, recordsView: rv }, extra && extra.ev)) }))
    const artOf = (x) => x.res.steps.find((s) => s.name === 'ARTIFACTS') || {}

    // a) the LAW #1361 shape: reaches COMPLETE, nothing queued, and the evidence names both PRs.
    r = await runRec(rec())
    check('records-pr-merged-complete', r.res.verdict === 'CLOSE-OUT COMPLETE' && r.res.carryAppend === null &&
      artOf(r).status === 'DONE' && /landed in PR #1362/.test(artOf(r).evidence), r.res)
    check('records-pr-prompt-asks-helper', /closeout-inputs\.sh post --pr 1361 --records-pr 1362/.test(r.prompt) &&
      /merged in PR #1362 \(artifacts\.filedElsewhere\)/.test(r.prompt), r.prompt.slice(0, 400))
    // ...the same with a §14 owed (not meta/chore): the records PR must carry the §14 too.
    r = await runRec(rec({ files: recFiles.concat('docs/audits/solo-dev-selfmerge-2026-12-10-pr1361.md') }), { args: { metaChore: false } })
    check('records-pr-with-14-complete', r.res.verdict === 'CLOSE-OUT COMPLETE', r.res.failed)
    r = await runRec(rec(), { args: { metaChore: false } })
    // A refused pointer is TODAY'S behavior in full: every missing record is queued, not just the §14.
    check('records-pr-missing-14-queued', artOf(r).status === 'QUEUED' && /does not carry its §14 record/.test(artOf(r).evidence) &&
      r.res.carryAppend && (r.res.carryAppend.text.match(/\n/g) || []).length === 3, { a: artOf(r), c: r.res.carryAppend })

    // b) an UNMERGED records PR is refused: QUEUED as without the pointer, and says why.
    r = await runRec(rec({ state: 'OPEN', mergedAt: '' }))
    check('records-pr-unmerged-refused', /^INCOMPLETE/.test(r.res.verdict) && artOf(r).status === 'QUEUED' &&
      /pointer was NOT accepted: PR #1362 .* is OPEN, not MERGED/.test(artOf(r).evidence) && r.res.carryAppend !== null, artOf(r))
    // c) a WRONG PR: merged, but without the records / into another base / not naming #1361.
    r = await runRec(rec({ files: ['docs/orchestration/DECISIONS.md'] }))
    check('records-pr-missing-handoff-refused', artOf(r).status === 'QUEUED' && /does not carry its HANDOFF record/.test(artOf(r).evidence), artOf(r))
    r = await runRec(rec({ baseRefName: 'release' }))
    check('records-pr-other-base-refused', artOf(r).status === 'QUEUED' && /merged into `release`, not PR #1361's base `main`/.test(artOf(r).evidence), artOf(r))
    r = await runRec(rec({ mentionsPr: false }))
    check('records-pr-unnamed-refused', artOf(r).status === 'QUEUED' && /does not name #1361/.test(artOf(r).evidence), artOf(r))
    // #801 review: a PR that merged BEFORE the work PR cannot hold its records ("blocks #1361"),
    // and an unreadable merge time is unknown, never "after".
    r = await runRec(rec({ mergedAt: '2026-12-10T17:00:00Z' }))
    check('records-pr-merged-before-refused', artOf(r).status === 'QUEUED' && /merged at 2026-12-10T17:00:00Z, BEFORE PR #1361/.test(artOf(r).evidence), artOf(r))
    r = await runRec(rec({ mergedAt: '' }))
    check('records-pr-mergedat-unknown-refused', artOf(r).status === 'QUEUED' && /merge time of PR #1361 or PR #1362 could not be read/.test(artOf(r).evidence), artOf(r))
    // d) the bundle must be for THIS pointer: another records PR, none at all, or an unreadable one is not evidence.
    r = await runRec(rec(), { ev: { recordsPr: 1999 } })
    check('records-pr-bundle-other-refused', artOf(r).status === 'QUEUED' && /gathered for records PR #1999, not #1362/.test(artOf(r).evidence), artOf(r))
    r = await run(args, () => ({ steps: postSteps, evidence: postEvidence({ prView: workOnly }) }))
    check('records-pr-bundle-missing-refused', artOf(r).status === 'QUEUED' && /carries no records PR/.test(artOf(r).evidence), artOf(r))
    r = await runRec(null, { ev: { recordsError: 'gh pr view 1362 failed: HTTP 404' } })
    check('records-pr-unreadable-refused', artOf(r).status === 'QUEUED' && /could not be read from GitHub \(gh pr view 1362 failed/.test(artOf(r).evidence), artOf(r))
    // e) no pointer: the records PR in the bundle changes nothing (today's behavior).
    r = await run({ pr: 1361, metaChore: true }, () => ({ steps: postSteps, evidence: postEvidence({ prView: workOnly, recordsPr: 1362, recordsView: rec() }) }))
    check('records-pr-no-pointer-unchanged', artOf(r).status === 'QUEUED' && !/pointer/.test(artOf(r).evidence), artOf(r))
    // f) the argument: post only, exactly { filedElsewhere: "#<n>" }, never the work PR itself.
    const thr = (a, re) => { try { normalizeArgs(a); return false } catch (e) { return re.test(e.message) } }
    check('records-arg-grammar', thr({ pr: 1361, artifacts: { filedElsewhere: '1362' } }, /must be \{ filedElsewhere: "#/) &&
      thr({ pr: 1361, artifacts: { filedElsewhere: '#1362; rm -rf /' } }, /must be \{ filedElsewhere/) &&
      thr({ pr: 1361, artifacts: { filedElsewhere: '#1362', why: 'x' } }, /must be \{ filedElsewhere/) &&
      thr({ pr: 1361, artifacts: { filedElsewhere: '#1361' } }, /names PR #1361 itself/) &&
      thr({ pr: 1361, mode: 'prep', artifacts: { filedElsewhere: '#1362' } }, /is POST content/) &&
      normalizeArgs({ pr: 1361, artifacts: { filedElsewhere: ' #1362 ' } }).recordsPr === 1362, '')
  }

  // ── #801: THE EXECUTOR ON DISK (OBS-1361-C) ─────────────────────────────────
  // Workflow({ name }) loaded an older executor than the checkout's own copy. The bundle
  // carries the version the checkout's close-out.js holds; a run whose version differs
  // cannot certify anything, and says to launch by scriptPath.
  {
    const exOf = (x) => x.res.steps.find((s) => s.name === 'EXECUTOR')
    r = await run({ pr: 77 }, () => ({ steps: postSteps, evidence: postEvidence() }))
    check('executor-match-complete', r.res.verdict === 'CLOSE-OUT COMPLETE' && !exOf(r) && r.res.executorVersion === RUNNING &&
      /BEFORE ANYTHING ELSE/.test(r.prompt) && /closeout-inputs\.sh executor 2>\/dev\/null/.test(r.prompt) && r.logs.some((l) => /^executor: OK/.test(l)), r.res)
    r = await run({ pr: 77 }, () => ({ steps: postSteps, evidence: postEvidence({ executor: { path: '/wt/.claude/workflows/close-out.js', version: '9.9' } }) }))
    check('executor-stale-refused', /^INCOMPLETE/.test(r.res.verdict) && exOf(r) && exOf(r).status === 'FAILED' &&
      /STALE EXECUTOR: this run is close-out\.js [0-9.]+, but the checkout's own copy at \/wt\/\.claude\/workflows\/close-out\.js is 9\.9/.test(exOf(r).evidence) &&
      /scriptPath: "\/wt\/\.claude\/workflows\/close-out\.js"/.test(exOf(r).evidence), exOf(r) || r.res)
    // an older checkout copy, from before the constant existed, is a mismatch too
    r = await run({ pr: 77 }, () => ({ steps: postSteps, evidence: postEvidence({ executor: { path: '/wt/.claude/workflows/close-out.js', version: '' } }) }))
    check('executor-preconstant-refused', exOf(r) && /older than the executor check/.test(exOf(r).evidence), exOf(r) || r.res)
    // a helper older than 2.3 says nothing: unconfirmed is refused, not assumed
    r = await run({ pr: 77 }, () => ({ steps: postSteps, evidence: postEvidence({ executor: null }) }))
    check('executor-fact-missing-refused', /^INCOMPLETE/.test(r.res.verdict) && exOf(r) && /older than 2\.3/.test(exOf(r).evidence), exOf(r) || r.res)
    // no close-out.js in the checkout: nothing to prefer, so nothing refused
    r = await run({ pr: 77 }, () => ({ steps: postSteps, evidence: postEvidence({ executor: { path: '/wt/.claude/workflows/close-out.js', absent: true } }) }))
    check('executor-absent-ok', r.res.verdict === 'CLOSE-OUT COMPLETE' && !exOf(r), r.res)
    // prep is held to it too, and the preflight names the target worktree
    r = await run({ pr: 78, mode: 'prep', targetWorktree: '/wt' }, () => ({ steps: [], evidence: { prView: '{"state":"OPEN","headRefName":"feat/x","baseRefName":"main","body":""}',
      headBranch: 'feat/x', toplevel: '/wt', commonDir: '/repo/.git', sessionCommonDir: '/repo/.git', baseCarried: '', branchCarried: '', branchDiff: '', porcelain: '',
      carry: '<absent>', executor: { path: '/wt/.claude/workflows/close-out.js', version: '1.0' } } }))
    check('executor-stale-prep-refused', /^INCOMPLETE/.test(r.res.verdict) && exOf(r) && /STALE EXECUTOR/.test(exOf(r).evidence) &&
      /closeout-inputs\.sh executor --worktree "\/wt"/.test(r.prompt), exOf(r) || r.res.failed)
    // the usage text every refusal carries names the launch-by-path rule
    check('executor-usage-names-scriptpath', (() => { try { normalizeArgs({ pr: 1, nope: 1 }); return false } catch (e) { return /LAUNCH BY PATH: Workflow\(\{ scriptPath:/.test(e.message) && /unknown arg/.test(e.message) } })(), '')
  }

  // #656 review: the probe arm never runs here, so its shell strings are checked as
  // source. JSON.stringify is not shell quoting; a PR file named `$(cmd)` expanded.
  check('no-stringify-into-shell', !/closeoutSh\(`[^`]*\$\{JSON\.stringify/.test(src) &&
    /closeoutSh\(`bash \$\{routerPath\} --stdin`, files\.out/.test(src), 'a closeoutSh command interpolates JSON.stringify, or the router no longer reads stdin')

  console.log(out.join('\n'))
  if (out.some((l) => l.startsWith('FAIL'))) process.exit(1)
})().catch((e) => { console.log('THREW ' + (e && e.stack)); process.exit(2) })
