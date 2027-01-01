// codex-security-pass.harness.cjs — runs the WHOLE codex-review.js executor
// (2.4, #802) under node with stubbed Workflow globals, in a fixture repo.
//
//   node codex-security-pass.harness.cjs <emitter> <fixture repo> <target> <stub bin dir>
//
// The executor runs as the Workflow sandbox runs it: an async function body, no
// require() in its scope. agent() is a FAITHFUL STUB LANE: it does not judge, it
// runs the exact shell commands each lane prompt hands it, in the fixture repo:
//   · "prep": the RESOLVE, MANIFEST, NAMES and BYTES commands (the pinned
//     review-chunks.sh read from the fixture's base), outputs copied verbatim.
//   · "codex" (the main lane): HEAD SHA, BASE, AUTH-CRITICAL (the real router
//     from the fixture's base) and FROM, then a clean main pass at the effort the
//     prompt fixes. The main pass is not under test; the security pass it unlocks
//     is. Its codex prompt is recorded.
//   · "security": HEAD SHA and BASE, then the codex command line from step 3 with
//     the prompt between BEGIN-CODEX-PROMPT and END-CODEX-PROMPT put in for
//     <PROMPT> and the fixture root in for <ROOT>, run with the stub bin dir first
//     on PATH. Exit 0 with output is ran:true; anything else is ran:false with the
//     last stderr line as the reason (the lane's own rule for exit 8).
//   · "save-verdict" (2.5, #717): the one SAVE command line, run as given.
// No live codex and no network: codex is the stub in <stub bin dir>.
// Prints one JSON object: the executor's result plus what each lane saw.
'use strict'
const fs = require('fs')
const path = require('path')
const cp = require('child_process')

const [emitter, repo, target, stubBin] = process.argv.slice(2)
const src = fs.readFileSync(emitter, 'utf8').replace(/^export const meta\b/m, 'const meta')
const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor
// The executor reads CORRECTIONS_STORE from this process: point it at nothing.
process.env.CORRECTIONS_STORE = path.join(repo, '.no-corrections')
const env = Object.assign({}, process.env, { PATH: stubBin + path.delimiter + process.env.PATH })
const sh = (cmd) => {
  const r = cp.spawnSync('bash', ['-c', cmd], { cwd: repo, env, encoding: 'utf8', timeout: 120000 })
  return { rc: r.status, out: r.stdout || '', err: r.stderr || '' }
}
const grab = (rx, s, what) => {
  const m = rx.exec(s)
  if (!m) throw new Error(`stub lane: the prompt has no ${what}`)
  return m[1]
}
const opt = (rx, s) => { const m = rx.exec(s); return m ? m[1] : '' }
const seen = { lanes: [], securityCommand: null, securityPrompt: null, securityRc: null, securityErr: null, mainPrompt: null }
let RANGE = ''

const agent = async (prompt, opts) => {
  const label = (opts && opts.label) || ''
  seen.lanes.push(label)
  // 'prep:whole' (a fix-only check's second prep, over the whole PR) is the same conduit.
  if (label === 'prep' || label === 'prep:whole') {
    const m = /1\. RESOLVE: run `([^`]+)` and `([^`]+)`/.exec(prompt)
    if (!m) throw new Error('stub lane: the prep prompt has no RESOLVE step')
    const b = sh(m[1]), h = sh(m[2])
    if (b.rc !== 0 || h.rc !== 0) return { ok: false, reason: (b.err + h.err).trim(), base: '', head: '', state: '', planExit: 0, manifest: '', names: '', bytes: 0 }
    const base = b.out.trim().toLowerCase(), head = h.out.trim().toLowerCase()
    const sep = /RANGE below is `<base>\.\.\.<head>`/.test(prompt) ? '...' : '..'
    RANGE = base + sep + head
    // 2.6/2.7: a fix-only check's prep also derives the interdiff base (step 1b).
    let interdiff, mergedBase
    const ib = /1b\. INTERDIFF: run `([^`]+)`, with <head> written out/.exec(prompt)
    if (ib) {
      const i = sh(ib[1].split('<head>').join(head))
      const mbCmd = grab(/Then run `(git merge-base [^`]+)` \(the same <head>\)/, prompt, 'merge-base step')
      const m = sh(mbCmd.split('<head>').join(head))
      if (i.rc !== 0 || m.rc !== 0) return { ok: false, reason: (i.err + m.err).trim(), base: '', head: '', state: '', planExit: 0, manifest: '', names: '', bytes: 0 }
      interdiff = i.out.trim().toLowerCase(); mergedBase = m.out.trim().toLowerCase()
      RANGE = interdiff + '..' + head
    }
    // prep:whole reads the pinned helper from `<base>`, the id step 1 resolved.
    const fill = (c) => c.split('<RANGE>').join(RANGE).split('<base>').join(base)
    const plan = sh(fill(grab(/2\. MANIFEST: run `([^`]+)`\. Return/, prompt, 'MANIFEST step')))
    const names = sh(fill(grab(/3\. NAMES: run `([^`]+)` and return/, prompt, 'NAMES step')))
    const bytes = sh(fill(grab(/4\. BYTES: run `([^`]+)` and return/, prompt, 'BYTES step')))
    seen.prepPlanExit = plan.rc
    seen.prepErr = (plan.err + names.err + bytes.err).trim().slice(-400)
    const r = { ok: true, reason: '', base, head, state: '', planExit: plan.rc, manifest: plan.rc === 0 ? plan.out : '', names: names.out, bytes: Number(bytes.out.trim()) }
    if (ib) Object.assign(r, { interdiff, mergedBase })
    return r
  }
  if (label === 'codex' || label === 'security') {
    const effort = grab(/THE EFFORT IS FIXED at "([a-z]+)"/, prompt, 'effort')
    const head = sh(grab(/HEAD SHA: run `([^`]+)`/, prompt, 'HEAD SHA command')).out.trim()
    const baseCmd = opt(/BASE: also run `([^`]+)`/, prompt)
    const baseSHA = baseCmd ? sh(baseCmd).out.trim() : ''
    // Anchored to its own line: the instruction above it names the markers too.
    const codexPrompt = grab(/\n {3}BEGIN-CODEX-PROMPT (.*) END-CODEX-PROMPT\n/, prompt, 'BEGIN/END-CODEX-PROMPT line')
    if (/["$`\\!]/.test(codexPrompt)) throw new Error('stub lane: the codex prompt is not safe inside double quotes')
    if (label === 'codex') {
      seen.mainPrompt = codexPrompt
      const ac = sh(grab(/2b\. AUTH-CRITICAL: run `([^`]+)`\. If it exits 0/, prompt, 'AUTH-CRITICAL command'))
      let authCritical = null
      try { const j = JSON.parse(ac.out); if (ac.rc === 0 && j.unresolved !== true && typeof j.auth_critical === 'boolean') authCritical = j.auth_critical } catch (_) {}
      seen.mainAuthCritical = authCritical
      seen.mainAcErr = ac.err.split('\n').filter(Boolean).slice(-2).join(' | ')
      const fromCmd = opt(/2d\. FROM: run `([^`]+)`/, prompt)
      const fromSHA = fromCmd ? sh(fromCmd).out.trim() : ''
      return { ran: true, reason: 'ran', headSHA: head, baseSHA, effort, authCritical, nonce: '0123456789abcdef', fromSHA, findings: [] }
    }
    const line = grab(/\n {3}(f=\$\(mktemp\) \|\| exit 1; [^\n]*)\n/, prompt, 'codex command line')
    const cmd = line.split('<PROMPT>').join(codexPrompt).split('<ROOT>').join(repo.replace(/'/g, "'\\''"))
    seen.securityCommand = line
    seen.securityPrompt = codexPrompt
    const r = sh(cmd)
    seen.securityRc = r.rc
    seen.securityErr = r.err
    const lastErr = r.err.split('\n').map((l) => l.trim()).filter(Boolean).slice(-1)[0] || `exit ${r.rc}`
    // 2.7 (#894): HARNESS_SEC_FINDINGS is what codex "found" (the lane maps its
    // output to findings; here the stub's findings are given).
    if (r.rc === 0 && r.out.trim() !== '') return { ran: true, reason: 'ran', headSHA: head, baseSHA, effort, findings: process.env.HARNESS_SEC_FINDINGS ? JSON.parse(process.env.HARNESS_SEC_FINDINGS) : [] }
    return { ran: false, reason: lastErr, headSHA: head, baseSHA, effort, findings: [] }
  }
  if (label === 'save-verdict') {
    // 2.5 (#717): the SAVE lane runs the one command line the prompt gives, as is.
    // HARNESS_SAVE=skip models a lane that ran nothing (the save is then reported
    // failed, never fatal).
    const line = grab(/\n {3}(\( set -e; [^\n]*)\n/, prompt, 'SAVE command line')
    seen.saveCommand = line
    if (process.env.HARNESS_SAVE === 'skip') return { exit: 1, out: '' }
    const r = sh(line)
    seen.saveRc = r.rc
    seen.saveErr = r.err
    return { exit: r.rc, out: r.out }
  }
  // 2.7 (#894): the verifiers. A per-finding security verifier refutes, unless
  // HARNESS_NOVEL=confirm and the finding says NOVEL (a real new defect). The
  // carry lane refutes every numbered repeat it is handed; HARNESS_CARRY=dead is a
  // lane that died, =lie answers REFUTED with no severity (unadjudicated).
  if (label.startsWith('sec-refute:') || label.startsWith('refute:')) {
    ;(seen.verifierPrompts = seen.verifierPrompts || []).push(prompt)
    if (process.env.HARNESS_NOVEL === 'confirm' && /ISSUE: [^\n]*NOVEL/.test(prompt)) return { confirmed: true, reason: 'real', severity: 'HIGH' }
    return { confirmed: false, reason: 'REFUTED: stub evidence at this head', severity: 'NONE' }
  }
  // The batch lane (out-of-range findings past the cap) refutes them all, unless
  // HARNESS_BATCH=confirm (each is a real High).
  if (label.startsWith('batch:')) {
    ;(seen.batchPrompts = seen.batchPrompts || []).push(prompt)
    const n = (prompt.match(/^\[\d+\] SEVERITY: /gm) || []).length
    const results = []
    for (let i = 0; i < n; i++) {
      results.push(process.env.HARNESS_BATCH === 'confirm'
        ? { i, confirmed: true, reason: 'real', severity: 'HIGH' }
        : { i, confirmed: false, reason: 'REFUTED: checked at this head', severity: 'NONE' })
    }
    return { results }
  }
  if (label.startsWith('carry:')) {
    ;(seen.carryPrompts = seen.carryPrompts || []).push(prompt)
    if (process.env.HARNESS_CARRY === 'dead') return null
    const n = (prompt.match(/^\[\d+\] SEVERITY: /gm) || []).length
    const results = []
    for (let i = 0; i < n; i++) {
      results.push(process.env.HARNESS_CARRY === 'lie'
        ? { i, confirmed: false, reason: 'REFUTED: as before', severity: '' }
        : { i, confirmed: false, reason: 'REFUTED: re-checked at this head, as before', severity: 'NONE' })
    }
    return { results }
  }
  return null
}
const parallel = async (fns) => Promise.all(fns.map((f) => f()))
const phase = () => {}
const log = (s) => { (seen.log = seen.log || []).push(String(s)) }

;(async () => {
  // Refuse to run unless `codex` resolves to the stub: a real codex first on
  // PATH would make a live call. The stub answers --stub-id; a real one cannot.
  seen.codexResolves = sh('command -v codex').out.trim()
  if (sh('codex --stub-id').out.trim() !== 'STUB-CODEX-802') throw new Error(`codex does not resolve to the stub (got ${seen.codexResolves}); refusing a live call`)
  const run = new AsyncFunction('args', 'agent', 'parallel', 'phase', 'log', src)
  // HARNESS_ARGS (2.7, #894): extra executor args, e.g. a fix-only check's.
  const extra = process.env.HARNESS_ARGS ? JSON.parse(process.env.HARNESS_ARGS) : {}
  const result = await run(Object.assign({ target, route: 'AUTH/SECURITY' }, extra), agent, parallel, phase, log)
  process.stdout.write(JSON.stringify({ result, seen }))
})().catch((e) => { process.stdout.write(JSON.stringify({ error: String(e && e.stack || e), seen })); process.exit(1) })
