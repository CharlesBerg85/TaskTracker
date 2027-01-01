// Executor for workflows/prompt-validation-workflow.md (spec wins on disagreement).
// Validates prompts/snippets/*.md against current canonical. Stages: inventory ->
// per-snippet validation (Steps 1-2) -> adversarial verify of failures -> cross-snippet
// sweep (Step 6). Step 3 actual-runs for high-risk snippets and all file edits (Steps 4-5)
// remain outside: this workflow REPORTS; the developer approves updates at the gate after.
//
// args (all optional):
//   { snippets: ["escalate-blocker.md", ...],  // slice: validate only these
//     canonicalVersion: "v2.2",                // skip inventory's version lookup
//     runDate: "2026-07-04" }                  // stamped into the report
export const meta = {
  name: 'validate-prompts',
  description: 'Validate every prompt snippet against current canonical; adversarially verify failures; cross-snippet sweep',
  whenToUse: 'After a canonical/template version bump, or for the quarterly snippet audit. Slice first via args.snippets on any new edit of this script.',
  phases: [
    { title: 'Inventory', detail: 'list snippets + footers + canonical version' },
    { title: 'Validate', detail: 'one agent per snippet, Steps 1-2 of the spec' },
    { title: 'Verify', detail: 'adversarial refutation of every non-PASS finding' },
    { title: 'Sweep', detail: 'cross-snippet contradiction check (Step 6)' },
  ],
}

const HIGH_RISK = ['auth-ticket-prep.md', 'migration-safety-review.md', 'spawn-sub-agent-from-orchestrator.md']

// Inventory agents may return bare names or full repo-relative paths; args may arrive
// as a JSON string depending on the caller. Normalize both (2026-07-04 first-run lesson:
// the slice filter silently matched nothing and the run went full-corpus).
const base = p => p.split('/').pop().toLowerCase()
let opts = args
if (typeof opts === 'string') { try { opts = JSON.parse(opts) } catch { opts = undefined } }

const INVENTORY_SCHEMA = {
  type: 'object',
  required: ['canonicalVersion', 'snippets'],
  properties: {
    canonicalVersion: { type: 'string' },
    snippets: {
      type: 'array',
      items: {
        type: 'object',
        required: ['file', 'lastTestedVersion'],
        properties: {
          file: { type: 'string' },
          lastTestedVersion: { type: 'string' },
          lastTestedDate: { type: 'string' },
        },
      },
    },
  },
}

const VERDICT_SCHEMA = {
  type: 'object',
  required: ['file', 'status', 'findings'],
  properties: {
    file: { type: 'string' },
    status: { type: 'string', enum: ['PASS', 'UPDATE', 'REWRITE'] },
    findings: {
      type: 'array',
      items: {
        type: 'object',
        required: ['severity', 'issue', 'evidence'],
        properties: {
          severity: { type: 'string', enum: ['FAILURE', 'DRIFT', 'IMPROVEMENT'] },
          issue: { type: 'string' },
          evidence: { type: 'string' },
          proposedFix: { type: 'string' },
        },
      },
    },
  },
}

const REFUTE_SCHEMA = {
  type: 'object',
  required: ['upheld', 'reason'],
  properties: { upheld: { type: 'boolean' }, reason: { type: 'string' } },
}

const SWEEP_SCHEMA = {
  type: 'object',
  required: ['contradictions'],
  properties: {
    contradictions: {
      type: 'array',
      items: {
        type: 'object',
        required: ['snippets', 'sharedRule', 'disagreement'],
        properties: {
          snippets: { type: 'array', items: { type: 'string' } },
          sharedRule: { type: 'string' },
          disagreement: { type: 'string' },
        },
      },
    },
  },
}

const REPO_HINT =
  'Work inside the lettuce-codex repository: the directory containing prompts/snippets/ and DOCTRINE.md. ' +
  'Check the current working directory first; if not there, look for a lettuce-codex/ subdirectory.'

phase('Inventory')
const inv = await agent(
  `${REPO_HINT}\n` +
    'List every .md file in prompts/snippets/ EXCEPT README.md. For each, extract the "Last tested against:" ' +
    'footer (version like v2.1, and date if present). Also determine the current canonical version: the highest ' +
    'template version named in CHANGELOG.md (e.g. "feature-mode v2.1 -> v2.2" means v2.2). ' +
    (opts && opts.canonicalVersion ? `Canonical version override provided: use ${opts.canonicalVersion}. ` : '') +
    'Return ALL snippets — do not sample.',
  { label: 'inventory', schema: INVENTORY_SCHEMA, effort: 'low' }
)

let targets = inv.snippets
if (opts && Array.isArray(opts.snippets) && opts.snippets.length > 0) {
  const want = new Set(opts.snippets.map(base))
  targets = inv.snippets.filter(s => want.has(base(s.file)))
  if (targets.length !== opts.snippets.length) {
    log(`WARNING: slice requested ${opts.snippets.length} snippets but matched ${targets.length} — check names`)
  }
  if (targets.length === 0) throw new Error('Slice matched zero snippets — refusing to fall through to a full-corpus run')
  log(`Slice mode: ${targets.length}/${inv.snippets.length} snippets (args.snippets)`)
} else {
  log(`Full run: ${targets.length} snippets against canonical ${inv.canonicalVersion}`)
}

const results = await pipeline(
  targets,
  s =>
    agent(
      `${REPO_HINT}\n` +
        `Validate the prompt snippet prompts/snippets/${s.file} against current canonical (${inv.canonicalVersion}), ` +
        'per Steps 1-2 of workflows/prompt-validation-workflow.md:\n' +
        '1. Read the snippet end-to-end. Check: placeholder set still correct; "Expected agent response shape" still ' +
        'matches current workflow; test scenario still valid; every outputs/ template path it references exists; every ' +
        'skill-chain reference matches gstack/per-ticket-skill-routing.md; every gate/route/rule it cites matches ' +
        'workflows/feature-mode-workflow.md and DOCTRINE.md.\n' +
        '2. Mental dry-run: walk through what an agent would do with this prompt today. Any discrepancy with current ' +
        'canonical is a finding.\n' +
        'Severity per the spec: FAILURE = would cause wrong behavior (update required before next use); DRIFT = stale ' +
        'naming/reference, not behavior-breaking; IMPROVEMENT = could reference newer canonical, nice-to-have.\n' +
        'Every finding needs evidence: quote the snippet line AND the canonical line that contradicts it. ' +
        'status: PASS if zero FAILURE/DRIFT findings, UPDATE if fixable findings, REWRITE only if the snippet’s ' +
        'core flow no longer exists in canonical.',
      { label: `validate:${s.file}`, phase: 'Validate', schema: VERDICT_SCHEMA }
    ),
  (verdict, s) => {
    if (!verdict || verdict.status === 'PASS') return verdict
    const real = verdict.findings.filter(f => f.severity !== 'IMPROVEMENT')
    if (real.length === 0) return verdict
    return parallel(
      real.map(f => () =>
        agent(
          `${REPO_HINT}\n` +
            `A validation agent claims prompts/snippets/${s.file} has this issue:\n` +
            `ISSUE: ${f.issue}\nEVIDENCE: ${f.evidence}\n` +
            'Adversarially verify: read the snippet and the cited canonical docs yourself and try to REFUTE the claim. ' +
            'It is refuted if the snippet already agrees with canonical, the cited canonical rule does not exist or says ' +
            'something else, or the evidence misreads either document. upheld=false when refuted. If you cannot check ' +
            'the claim, upheld=false with reason starting "UNVERIFIABLE:".',
          { label: `verify:${s.file}`, phase: 'Verify', schema: REFUTE_SCHEMA }
        )
      )
    ).then(votes => {
      const checked = real.map((f, i) => ({ ...f, upheld: votes[i] ? votes[i].upheld : false, verifyReason: votes[i] ? votes[i].reason : 'verifier died' }))
      const upheldReal = checked.filter(f => f.upheld)
      const improvements = verdict.findings.filter(f => f.severity === 'IMPROVEMENT')
      return {
        ...verdict,
        findings: [...checked, ...improvements],
        status: upheldReal.length === 0 ? 'PASS' : verdict.status,
        verifiedDown: upheldReal.length < real.length,
      }
    })
  }
)

phase('Sweep')
const clean = results.filter(Boolean)
const failing = clean.filter(r => r.status !== 'PASS')
const sweep = await agent(
  `${REPO_HINT}\n` +
    'Cross-snippet sweep per Step 6 of workflows/prompt-validation-workflow.md: grep across prompts/snippets/ for every ' +
    'skill name, gate identifier, route classification, and NON-NEGOTIABLE referenced by any snippet. Cross-reference ' +
    'each against workflows/feature-mode-workflow.md, gstack/per-ticket-skill-routing.md, and DOCTRINE.md. Where two ' +
    'snippets state the same shared rule differently, or a snippet disagrees with canonical on a shared rule, report a ' +
    'contradiction with the exact snippets and lines involved. Per-snippet findings already reported: ' +
    JSON.stringify(failing.map(f => ({ file: f.file, issues: f.findings.map(x => x.issue) }))) +
    ' — do not repeat these; report only CROSS-snippet or corpus-level contradictions they miss.',
  { label: 'cross-snippet-sweep', schema: SWEEP_SCHEMA, effort: 'high' }
)

const highRiskDue = targets.filter(s => HIGH_RISK.includes(base(s.file))).map(s => s.file)
return {
  canonicalVersion: inv.canonicalVersion,
  runDate: (opts && opts.runDate) || null,
  scope: { validated: clean.length, requested: targets.length, totalSnippets: inv.snippets.length, sliceMode: clean.length < inv.snippets.length },
  passed: clean.filter(r => r.status === 'PASS').map(r => r.file),
  needsUpdate: failing.filter(r => r.status === 'UPDATE'),
  needsRewrite: failing.filter(r => r.status === 'REWRITE'),
  crossSnippetContradictions: sweep ? sweep.contradictions : [],
  highRiskRequiringActualRun: highRiskDue,
  agentsThatDied: results.filter(r => !r).length,
  nextSteps:
    'Developer gate: review needsUpdate/needsRewrite diffs and contradictions, apply fixes (Steps 4-5 of the spec: edit, ' +
    'bump revision history, update Last-tested footers — footers update for PASSED snippets too), run Step 3 actual-run ' +
    'for any high-risk snippets listed, then commit via PR.',
}
