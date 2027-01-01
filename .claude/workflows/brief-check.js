// KNOWN BUG (2026-07-06, https://github.com/anthropics/claude-code/issues/75128):
// Workflow({ name: "brief-check", ... }) can fail invocation with a harness-side
// schema-validation error unrelated to this file's content. WORKAROUND until
// fixed: read this file's full content and pass it inline via
// Workflow({ script: "<contents>", args: {...} }) instead of `name` — the same
// path proven end-to-end for review-adversarial.js. If a project's harness does
// not reproduce the bug, invoking by `name` is fine.
//
// Executor: BRIEF CHECK — the missing gate (rule-reabsorption-design.md §3 node
// "BRIEF CHECK", §4; issue #103 / OBS-075). It runs AFTER brief composition and
// BEFORE any sub-agent is spawned. Every other quality gate in the workflow sits
// DOWNSTREAM of the brief and none of them read it: a wrong brief is implemented
// faithfully, passes tests + typecheck + build, and is caught only by an
// expensive downstream review — if one runs at all. This check reads the brief
// alongside the artifacts that would expose a design flaw in it (the digest, the
// parent ticket, the sub-item ticket) and blocks a flawed brief before it becomes
// code.
//
// BOUNDED BY DESIGN — this is the load-bearing constraint (issue #98's entire
// cost story is review over-fanning; one audited run fired 39 adversarial
// reviews). This is ONE agent at effort:'low'. It is NOT the adversarial review:
// no dimension fan-out, no per-finding refutation pass, no pipeline/parallel.
// The ONLY multiplier here is the revise→re-check LOOP, and that loop is capped
// (DEFAULT_MAX_ROUNDS, mirroring DOCTRINE §13's sweep cap and the adversarial
// escalation cap) with a hard ESCALATE-to-human terminal — it never iterates
// forever. If you find yourself adding a second agent to this file, you are
// rebuilding the thing #98 exists to prevent.
//
// THE THREE CHECKS (issue #103 acceptance criteria — the brief is read AGAINST
// the digest + parent ticket + sub-item ticket, never in isolation):
//   (a) contradicts-rule       — does the described approach contradict a rule
//                                 in the injected digest (route rigor, a
//                                 stop-and-ask trip-wire, a hard invariant, an
//                                 unresolved observation it re-triggers)?
//   (b) unverified-assumption  — does it assume something about the codebase
//                                 that was never verified (a convention, a
//                                 signature, a data shape, a call site)?
//   (c) unnamed-consumer       — does it change the meaning of a value, field,
//                                 or contract WITHOUT naming EVERY consumer that
//                                 reads it and confirming each shares the
//                                 assumption? This is the OBS-075 check (below).
//
// REGRESSION — MANDATORY (issue #103 / OBS-075, lettuce-budget PR #138). The
// PR #138 brief specified a value-signing convention — display one way, store
// another — reasoned out against SOME of the code that reads that value. Three
// of four consumers did not share the convention. The sub-agent implemented the
// brief exactly and correctly; 319 tests passed; typecheck and build were clean.
// The adversarial review then confirmed 4 MUST_FIX, every one tracing to the
// brief (worst case: a stored negative displayed as positive, and flipping an
// unrelated dropdown moved a saved money total by twice the amount). The
// REGRESSION fixture below encodes that brief and the finding this check MUST
// produce for it: an `unnamed-consumer` MUST_FIX, verdict NOT clean. It is not
// executed here (this is an agent-driven check with no offline oracle) — it is
// the worked example the agent is handed, and the offline test
// (.claude/hooks/tests/brief-check.test.sh) asserts it is present and wired to
// the consumer-enumeration check.
//
// args (all optional; the orchestrator injects the first four as TEXT):
//   { brief:        "<the composed sub-agent kickoff brief>",
//     digest:       "<RULES.digest.md contents — build-rules-digest.sh --stdout>",
//     parentTicket: "<parent ticket description>",
//     subItem:      "<sub-item ticket description>",
//     round:        1,            // which revise→re-check round this is (1-based)
//     maxRounds:    3,            // loop cap; >= this with findings → ESCALATE
//     subItemId:    "REC-02",     // label only
//     runDate:      "YYYY-MM-DD" }
export const meta = {
  name: 'brief-check',
  description: 'Bounded single-agent review of a sub-agent BRIEF before spawn: does the approach contradict a rule, assume unverified codebase facts, or change a value/contract without naming every consumer (OBS-075)',
  whenToUse: 'After brief composition, BEFORE sub-agent spawn (orchestrator fan-out). ONE low-effort agent, revise-loop capped, escalates to the human — NOT a fan-out. Do not use to review implementation output; that is review-adversarial.',
  phases: [
    { title: 'Check', detail: 'one low-effort agent reads digest + parent + sub-item + brief and returns blocking findings under three lenses' },
  ],
}

// The revise→re-check loop cap. Mirrors DOCTRINE §13's sweep cap and
// review-adversarial's 3-round escalation cap, and the digest's
// escalation_cap_rounds=3. A round that still finds a blocking flaw at or past
// this number does NOT loop again — it ESCALATEs to the human with everything
// found. Never iterate forever.
const DEFAULT_MAX_ROUNDS = 3

// --- PURE, OFFLINE-TESTABLE CORE ------------------------------------------------
// The two pieces of real, deterministic logic — the verdict decision and the
// missing-context input guard — are extracted as dependency-free pure functions
// so the offline test (.claude/hooks/tests/brief-check.test.sh) can slice this
// exact block out of the SHIPPING source (between the BRIEF-CHECK-PURE markers)
// and EXECUTE it: table-test the verdict, and assert the guard actually throws.
// That catches regressions a string-presence grep cannot — `>=`→`>` (never
// escalates), a swapped ESCALATE/REVISE branch, an inverted !blocking, or a
// deleted throw. Keep these two functions self-contained (no outer-scope refs)
// and keep the marker comments verbatim — the test keys off them.
// BRIEF-CHECK-PURE-START
function computeVerdict(blocking, round, maxRounds) {
  // no blocking MUST_FIX -> spawn; blocking under the cap -> revise + re-check;
  // blocking at/over the cap -> stop and ESCALATE to the human. Never loops forever.
  if (!blocking) return 'PROCEED'
  return round >= maxRounds ? 'ESCALATE' : 'REVISE'
}
function validateInputs(a) {
  // Fail LOUD, not cheap (issue #103): a check handed no brief, or no artifacts
  // to check it against, would "pass" everything — the exact false-clean this
  // gate exists to prevent. The brief is read AGAINST the digest + parent +
  // sub-item, never in isolation, so all four are required.
  const brief = (a && a.brief) || ''
  if (!String(brief).trim()) {
    throw new Error(
      'brief-check: no brief supplied. This gate reads the composed brief before spawn; ' +
      'with nothing to check it cannot clear the gate. Pass args.brief.'
    )
  }
  const missing = []
  if (!String((a && a.digest) || '').trim()) missing.push('digest (build-rules-digest.sh --stdout)')
  if (!String((a && a.parentTicket) || '').trim()) missing.push('parentTicket')
  if (!String((a && a.subItem) || '').trim()) missing.push('subItem')
  if (missing.length) {
    throw new Error(
      'brief-check: the brief must be checked AGAINST its context, not in isolation (issue #103). ' +
      'Missing: ' + missing.join(', ') + '. A brief read alone cannot surface a rule contradiction, an ' +
      'unverified assumption, or an unnamed consumer — supply all three context artifacts.'
    )
  }
}
// BRIEF-CHECK-PURE-END

// REGRESSION FIXTURE (issue #103 / OBS-075) — the lettuce-budget PR #138 brief
// as-written, and the finding this check MUST produce for it. Handed to the
// agent as the worked example for check (c). Plain const (NOT exported: the
// harness/parse-wrap only strips `export const meta`, so a second top-level
// export would break the offline parse check). See header REGRESSION note.
const REGRESSION = {
  id: 'OBS-075',
  source: 'lettuce-budget PR #138',
  brief:
    'Store the signed amount with the sign INVERTED from how it is displayed: an ' +
    'expense shows as a positive figure in the UI but is stored negative, so the ' +
    'ledger sums to zero. The write path and the summary card were checked and ' +
    'agree with this convention.',
  // The brief reasoned the convention against SOME consumers, not all. Four read
  // the stored value; only the two the brief checked shared the inverted-sign
  // assumption. The other two treat stored == displayed.
  consumersThatRead: ['write path', 'summary card', 'category breakdown chart', 'CSV export'],
  consumersTheBriefVerified: ['write path', 'summary card'],
  // What the check MUST return for this brief.
  catchingCheck: 'unnamed-consumer', // check (c)
  expectedSeverity: 'MUST_FIX',
  expectedClean: false, // a flawed brief is NOT clean — it loops back / escalates
  whyItMatters:
    'The sub-agent implemented this brief exactly and correctly — 319 tests ' +
    'passed, typecheck + build clean — because the defect was in the DESIGN, not ' +
    'the code. A stored negative displayed as positive; flipping an unrelated ' +
    'dropdown moved a saved money total by twice the amount, user never touching ' +
    'the field. Every gate downstream of the brief passed it. This is the gate ' +
    'that reads the brief.',
}

let opts = args
if (typeof opts === 'string') { try { opts = JSON.parse(opts) } catch { opts = undefined } }
const brief = (opts && opts.brief) || ''
const digest = (opts && opts.digest) || ''
const parentTicket = (opts && opts.parentTicket) || ''
const subItem = (opts && opts.subItem) || ''
const subItemId = (opts && opts.subItemId) || 'sub-item'
const round = (opts && Number(opts.round)) || 1
const maxRounds = (opts && Number(opts.maxRounds)) || DEFAULT_MAX_ROUNDS

// Fail LOUD, not cheap — the brief is never checked in isolation (issue #103).
// The throwing logic lives ONLY in validateInputs (the pure block above) so the
// offline test can execute it and prove the guard actually throws.
validateInputs(opts)

const CHECK_SCHEMA = {
  type: 'object', required: ['clean', 'findings'],
  properties: {
    clean: { type: 'boolean' }, // true iff there are NO MUST_FIX findings
    findings: {
      type: 'array',
      items: {
        type: 'object', required: ['category', 'severity', 'issue', 'evidence'],
        properties: {
          category: { type: 'string', enum: ['contradicts-rule', 'unverified-assumption', 'unnamed-consumer'] },
          severity: { type: 'string', enum: ['MUST_FIX', 'SHOULD_FIX', 'NOTE'] },
          issue: { type: 'string' },
          evidence: { type: 'string' },   // quote the brief line, and the rule/consumer/assumption it collides with
          suggestion: { type: 'string' }, // what the revised brief should say instead
        },
      },
    },
  },
}

phase('Check')
const result = await agent(
  `You are the BRIEF CHECK — a single, bounded reviewer that reads a sub-agent's kickoff BRIEF ` +
    `BEFORE any code is written, and blocks it if the DESIGN in the brief is flawed. You are NOT reviewing ` +
    `code (none exists yet) and you are NOT the adversarial review — do not fan out, do not over-reach. ` +
    `Read the brief AGAINST the three context artifacts below; a design flaw is only visible in that context, ` +
    `never in the brief alone.\n\n` +
    `=== RULES DIGEST (the injected, script-checkable rule subset) ===\n${digest}\n\n` +
    `=== PARENT TICKET ===\n${parentTicket}\n\n` +
    `=== SUB-ITEM TICKET (${subItemId}) ===\n${subItem}\n\n` +
    `=== THE BRIEF UNDER REVIEW ===\n${brief}\n\n` +
    `Apply EXACTLY these three lenses. Report a finding ONLY with concrete, quotable evidence — quote the brief ` +
    `line AND the rule / assumption / consumer it collides with. No finding without evidence; an empty findings ` +
    `array is a valid, welcome result.\n` +
    `  (a) contradicts-rule — does the brief's approach contradict a rule in the DIGEST? A route's required ` +
    `rigor or codex obligation, a stop-and-ask trip-wire it walks past, a hard invariant, or an unresolved ` +
    `observation it re-triggers. Severity MUST_FIX if shipping the brief as-written would violate the rule.\n` +
    `  (b) unverified-assumption — does the brief assume a codebase fact that was never verified? A naming or ` +
    `formatting convention, a function signature, a data shape, an existing call site, "the X already does Y". ` +
    `If the brief asserts it without a citation to code the composer actually read, it is an assumption, not a ` +
    `fact. MUST_FIX if the whole approach rests on it.\n` +
    `  (c) unnamed-consumer — THE OBS-075 CHECK. If the brief changes the MEANING of a value, field, column, ` +
    `or contract (e.g. a sign/encoding/units/nullability convention), it must NAME EVERY consumer that reads ` +
    `that value and confirm each one shares the new assumption. A brief that reasons the change against SOME ` +
    `readers but not all is the exact OBS-075 defect. WORKED EXAMPLE (lettuce-budget PR #138): brief = ` +
    `${JSON.stringify(REGRESSION.brief)} — it verified ${JSON.stringify(REGRESSION.consumersTheBriefVerified)} ` +
    `but ${JSON.stringify(REGRESSION.consumersThatRead)} all read the stored value; the unnamed two treat ` +
    `stored == displayed, so a stored negative renders positive and an unrelated dropdown flips the sign of a ` +
    `saved money total. That brief MUST be caught here as an unnamed-consumer MUST_FIX. Whenever the brief ` +
    `touches a stored/shared value's convention, ENUMERATE its consumers and flag any the brief did not name ` +
    `and verify.\n\n` +
    `Set clean=true iff there are NO MUST_FIX findings (SHOULD_FIX / NOTE do not block the spawn, but list them ` +
    `so the revised brief can absorb them). Set clean=false if any MUST_FIX exists — that brief does not proceed ` +
    `to a sub-agent until it is revised and re-checked.`,
  { label: 'brief-check', schema: CHECK_SCHEMA, effort: 'low' }
)

const findings = (result && Array.isArray(result.findings)) ? result.findings : []
const mustFix = findings.filter(f => f.severity === 'MUST_FIX')
const blocking = mustFix.length > 0

// Verdict — the loop control the orchestrator reads:
//   PROCEED  — no MUST_FIX → spawn the sub-agent (digest + brief injected).
//   REVISE   — MUST_FIX found, still under the cap → loop back to brief
//              composition with these findings; the REVISED brief is re-checked
//              (round+1). This is the ONLY multiplier in this workflow.
//   ESCALATE — MUST_FIX found AND round >= maxRounds → STOP. Do not spawn, do
//              not revise-and-retry silently. Hand the human everything found.
//              (Mirrors the adversarial 3-round escalation cap — never forever.)
// Decision extracted to the pure computeVerdict (above) so it is table-tested
// against the shipping source, not just grepped.
const verdict = computeVerdict(blocking, round, maxRounds)

log(
  `BRIEF CHECK ${subItemId} round ${round}/${maxRounds}: ${verdict} — ` +
  `${mustFix.length} MUST_FIX (${findings.filter(f => f.severity === 'SHOULD_FIX').length} SHOULD_FIX, ` +
  `${findings.filter(f => f.severity === 'NOTE').length} NOTE)`
)

return {
  subItemId,
  round,
  maxRounds,
  runDate: (opts && opts.runDate) || null,
  verdict, // PROCEED | REVISE | ESCALATE
  clean: !blocking,
  mustFix,
  shouldFix: findings.filter(f => f.severity === 'SHOULD_FIX'),
  notes: findings.filter(f => f.severity === 'NOTE'),
  nextSteps:
    verdict === 'PROCEED'
      ? 'Brief is clean of MUST_FIX design flaws. Proceed to spawn the sub-agent (Step 5) with the digest + ' +
        'this brief injected. Fold any SHOULD_FIX / NOTE into the brief first.'
      : verdict === 'REVISE'
        ? `Brief has ${mustFix.length} MUST_FIX design flaw(s) — do NOT spawn. Return the findings to the ` +
          `orchestrator, REVISE the brief, and re-run brief-check with round=${round + 1}. The revised brief ` +
          `is re-checked, not trusted.`
        : `Loop cap reached (round ${round} of ${maxRounds}) with ${mustFix.length} MUST_FIX still open. STOP ` +
          `and ESCALATE to the human with every finding — the brief could not be made clean within the cap; a ` +
          `human decides whether the approach itself is wrong (mirrors DOCTRINE §13 sweep cap). Do NOT spawn.`,
}
