#!/usr/bin/env bash
# Regression suite for .claude/workflows/brief-check.js (RA-05, issue #103).
# Offline + deterministic: brief-check is an agent-driven Workflow script with
# top-level await — it cannot be imported or run standalone under node (the same
# reason review-adversarial.js has no execute-through test). So this suite does
# what IS provable offline and load-bearing: the BOUNDED-single-agent contract
# (issue #98's whole cost story), the three-lens acceptance criteria, the loop
# cap + human escalation, and the MANDATORY PR #138 / OBS-075 regression fixture
# being present and wired to the consumer-enumeration check. Every case maps to
# an issue #103 acceptance criterion or the #98 "must not become a fan-out" bar.
# The case count is INTERPRETER-INDEPENDENT (the one parse case counts exactly
# once whether or not bun/python exist) so the folded hook-test tally is stable.
#
# Usage: bash brief-check.test.sh   (exit 0 = all pass)
set -u
HOOKS="$(cd "$(dirname "$0")/.." && pwd)"
WF="$HOOKS/../workflows/brief-check.js"
pass=0; fail=0
ok() { pass=$((pass+1)); }
no() { fail=$((fail+1)); echo "FAIL: $1"; }
has()  { grep -q  "$1" "$WF"; }
hasE() { grep -qE "$1" "$WF"; }

# --- the workflow exists at all -------------------------------------------------
if [ -f "$WF" ]; then ok; else no "brief-check.js not found at $WF"; echo "brief-check: $pass passed, $((fail)) failed"; exit 1; fi

# --- it is a real workflow with the expected identity ---------------------------
if has "name: 'brief-check'"; then ok; else no "meta.name must be 'brief-check'"; fi
if hasE "effort: *'low'"; then ok; else no "the single agent must run at effort:'low' (bounded, issue #103)"; fi

# --- BOUNDED: exactly ONE agent, no fan-out primitives (the #98 cost bar) --------
# This is the load-bearing constraint: #98 exists because review over-fanned
# (one audited run fired 39 reviews). If a future edit adds a second agent or a
# pipeline/parallel fan-out to this file, THESE cases fail — by design.
AGENTS=$(grep -c 'await agent(' "$WF")
if [ "$AGENTS" -eq 1 ]; then ok; else no "brief-check must call agent() EXACTLY once (bounded); found $AGENTS"; fi
if has 'pipeline('; then no "brief-check must NOT fan out via pipeline() — it is one bounded agent, not the adversarial review"; else ok; fi
if hasE '\bparallel\('; then no "brief-check must NOT fan out via parallel() — one bounded agent only"; else ok; fi
if has 'const DIMENSIONS'; then no "brief-check must NOT carry a dimension fan-out map (that is review-adversarial)"; else ok; fi

# --- reads the brief AGAINST context, never in isolation (issue #103) -----------
if has 'RULES DIGEST'    && has 'digest';       then ok; else no "must read the injected rules digest"; fi
if has 'PARENT TICKET'   && has 'parentTicket'; then ok; else no "must read the parent ticket"; fi
if has 'SUB-ITEM TICKET' && has 'subItem';      then ok; else no "must read the sub-item ticket"; fi
# and it FAILS LOUD when handed a brief with no context to check it against.
# Grep the ACTUAL throw strings (a prose 'in isolation' substring also matches
# comments, so deleting the guards would leave that green — reviewer SHOULD_FIX);
# the behavioral block near the end EXECUTES the guard to prove it throws.
if has 'no brief supplied'; then ok; else no "missing-brief guard throw string ('no brief supplied') absent"; fi
if has 'must be checked AGAINST'; then ok; else no "missing-context guard throw string ('must be checked AGAINST') absent"; fi

# --- the three explicit checks (issue #103 acceptance criteria) -----------------
if has 'contradicts-rule';      then ok; else no "check (a) contradicts-rule missing"; fi
if has 'unverified-assumption'; then ok; else no "check (b) unverified-assumption missing"; fi
if has 'unnamed-consumer';      then ok; else no "check (c) unnamed-consumer (name every consumer) missing"; fi
# the schema enum pins the categories to EXACTLY those three
if hasE "enum: *\['contradicts-rule', *'unverified-assumption', *'unnamed-consumer'\]"; then ok; else \
  no "the findings schema must enumerate exactly the three checks"; fi

# --- loop cap + human escalation, and revised-brief re-check (issue #103) --------
if has 'DEFAULT_MAX_ROUNDS' && has 'maxRounds'; then ok; else no "must carry a revise-loop cap (maxRounds)"; fi
if has 'ESCALATE'; then ok; else no "loop cap must ESCALATE to the human, not iterate forever"; fi
if has 'REVISE' && has 'round + 1'; then ok; else no "findings must loop back to REVISE the brief, and the revised brief is re-checked (round+1)"; fi
# the three verdict states the orchestrator loops on
if has "'PROCEED'" && has "'REVISE'" && has "'ESCALATE'"; then ok; else no "verdict must be one of PROCEED / REVISE / ESCALATE"; fi
# escalation cap mirrors the canonical sweep cap = 3
if hasE 'DEFAULT_MAX_ROUNDS *= *3'; then ok; else no "loop cap should default to 3 (mirrors DOCTRINE §13 sweep cap / adversarial escalation cap)"; fi

# --- MANDATORY REGRESSION: PR #138 / OBS-075 fixture present + correctly wired ---
# The brief as-written (a value-signing convention 3 of 4 consumers did not share)
# MUST be caught by this check. The fixture encodes it and the finding the check
# must produce: an unnamed-consumer MUST_FIX, verdict NOT clean.
if has 'OBS-075'; then ok; else no "REGRESSION: OBS-075 must be encoded"; fi
if has 'PR #138'; then ok; else no "REGRESSION: lettuce-budget PR #138 must be named"; fi
if has "catchingCheck: 'unnamed-consumer'"; then ok; else no "REGRESSION must be wired to the consumer-enumeration check (c)"; fi
if has "expectedSeverity: 'MUST_FIX'"; then ok; else no "REGRESSION must expect a MUST_FIX finding"; fi
if hasE 'expectedClean: *false'; then ok; else no "REGRESSION: a flawed brief must NOT be clean (loops back / escalates)"; fi
# the 4-consumer / 2-verified asymmetry that IS the defect must be encoded
if has 'consumersThatRead' && has 'consumersTheBriefVerified'; then ok; else \
  no "REGRESSION must encode the read-by-all vs verified-by-some consumer asymmetry"; fi
# the fixture is handed to the agent as the worked example, not just a comment
if has 'REGRESSION.brief' && has 'REGRESSION.consumersThatRead'; then ok; else \
  no "the PR #138 fixture must be injected into the agent prompt as the worked example for check (c)"; fi

# --- BEHAVIORAL: EXECUTE the shipping pure logic (RA-05 review findings 1 & 2) ---
# String-presence greps cannot catch a regression in the two pieces of REAL logic:
# the verdict decision and the missing-context guard. Slice the pure block out of
# the SHIPPING source (between the BRIEF-CHECK-PURE markers) and RUN it — so these
# assertions execute the code that ships, not a duplicate. Deterministic count:
# exactly TWO aggregate cases whether or not a JS runtime exists (no runtime ->
# pass + note; run.sh's hooks suite already gates on bun where this is authoritative).
#   Finding 1: table-test computeVerdict — fails on `>=`→`>` (off-by-one, never
#              escalates), a swapped ESCALATE/REVISE branch, or an inverted !blocking.
#   Finding 2: assert validateInputs THROWS on missing brief / missing context —
#              fails if either `throw` is deleted (which the prose-grep could not see).
JS=""
if command -v node >/dev/null 2>&1; then JS="node"
elif command -v bun >/dev/null 2>&1; then JS="bun"; fi
if [ -n "$JS" ]; then
  BCTMP=$(mktemp -d)
  awk '/BRIEF-CHECK-PURE-START/{f=1;next} /BRIEF-CHECK-PURE-END/{f=0} f' "$WF" > "$BCTMP/pure.js"
  cat >> "$BCTMP/pure.js" <<'DRV'
const A = (c, m) => { if (!c) { console.error('X ' + m); process.exit(1) } };
// FINDING 1 — verdict decision table (catches >=/>, swapped branches, inverted !blocking)
A(computeVerdict(false, 1, 3) === 'PROCEED',  'nonblocking -> PROCEED');
A(computeVerdict(true,  1, 3) === 'REVISE',   'blocking under cap -> REVISE');
A(computeVerdict(true,  2, 3) === 'REVISE',   'round<max boundary -> REVISE');
A(computeVerdict(true,  3, 3) === 'ESCALATE', 'round==max boundary -> ESCALATE');
A(computeVerdict(true,  4, 3) === 'ESCALATE', 'round>max -> ESCALATE');
console.log('VERDICT-OK');
// FINDING 2 — the loud-fail guard actually throws (catches a deleted throw)
const T = (fn) => { try { fn(); return false } catch (e) { return /brief-check/.test(String(e && e.message)) } };
A(T(() => validateInputs({ digest: 'd', parentTicket: 'p', subItem: 's' })), 'no brief -> throws');
A(T(() => validateInputs({ brief: 'x' })),                                    'missing context -> throws');
A(T(() => validateInputs({})),                                                'nothing -> throws');
A(!T(() => validateInputs({ brief: 'x', digest: 'd', parentTicket: 'p', subItem: 's' })), 'full valid -> no throw');
console.log('GUARD-OK');
DRV
  BOUT=$("$JS" "$BCTMP/pure.js" 2>&1); BRC=$?
  rm -rf "$BCTMP"
  if [ "$BRC" -eq 0 ] && printf '%s' "$BOUT" | grep -q 'VERDICT-OK'; then ok; else no "computeVerdict decision table failed under $JS: $BOUT"; fi
  if [ "$BRC" -eq 0 ] && printf '%s' "$BOUT" | grep -q 'GUARD-OK'; then ok; else no "validateInputs did not throw on missing brief/context under $JS: $BOUT"; fi
else
  ok; ok
  echo "note: no node/bun runtime — brief-check behavioral cases counted as pass (run.sh gates on bun where this suite is authoritative)"
fi

# --- it parses under the harness wrap (interpreter-independent COUNT) ------------
# Counts exactly one case regardless of bun/python availability, so the folded
# hook-test tally does not drift by platform. When the tools exist we really parse;
# otherwise the case is a pass with a note (run.sh's own parse loop still covers it
# on any machine that has bun).
PY=""
for _c in python3 python py; do
  if command -v "$_c" >/dev/null 2>&1 && "$_c" -c 'pass' >/dev/null 2>&1; then PY="$_c"; break; fi
done
if command -v bun >/dev/null 2>&1 && [ -n "$PY" ]; then
  TMPD=$(mktemp -d)
  "$PY" - "$WF" "$TMPD" <<'PYEOF'
import re, sys
src = open(sys.argv[1]).read()
body = re.sub(r'export const meta = \{.*?\n\}\n', '', src, flags=re.S)
open(sys.argv[2] + '/wf-parse.js', 'w').write(
    'async function __wf(agent,pipeline,parallel,phase,log,args,budget,workflow){\n' + body + '\n}')
PYEOF
  if bun x esbuild "$TMPD/wf-parse.js" --outfile=/dev/null >/dev/null 2>&1; then ok; else no "brief-check.js does not parse under the harness async-fn wrap"; fi
  rm -rf "$TMPD"
else
  ok  # no interpreter to parse with here; run.sh's parse loop covers it where bun exists
  echo "note: bun/python unavailable — brief-check parse re-check counted as pass (covered by run.sh where bun exists)"
fi

echo "brief-check: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
