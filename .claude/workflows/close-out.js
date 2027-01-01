// Executor: the close-out, in TWO MODES since 2026-09-26 (LCX 1.7o) — `prep` BEFORE the
// final review round (the records ride IN the work PR) and `post` after merge (verify,
// gallery, PM flip, queue findings; writes no repo file). Spec: the close-out steps named across
// patterns/solo-dev-mode.md condition 5, patterns/audit-artifact-deployment.md §3
// (the §14 gallery deposit), CLAUDE.md NON-NEGOTIABLES (per-ticket doc, DECISIONS,
// observations, HANDOFF), and workflows/ticket-lifecycle.md — spec wins on
// disagreement.
//
// WHY THIS EXISTS (liquid-manzana field test, 2026-07-07): across 6 --admin merges
// in one session, the hard-enforced mechanisms (hooks, CI, worktree) held 6/6 while
// the prose-remembered close-out paperwork produced 7 confirmed misses — §14 files
// skipped, a review comment never posted, HANDOFF refreshed after the PM flip,
// observations batched late. Every miss lived in the ~90 seconds after a merge.
// This executor makes the sequence code: steps run IN ORDER, each returns evidence
// (a URL or file path), and the run fails loudly with the missing list instead of
// letting gaps ride on session memory.
//
// COST OPTIMIZATION (#139, 2026-08-10): a close-out was ~30 min / ~½M tokens because
// the executor spawned a FRESH agent that RE-DERIVED everything the working session
// already knew — re-reading the diff, the review verdicts, and the large DECISIONS.md
// / HANDOFF.md just to write a few entries (steps 4-6) — and BLOCKED minutes waiting
// for a Vercel deploy whose URL is deterministic (step 3). Two levers:
//   LEVER 1 — FILER MODE: the caller (the session that DID the work) pre-composes the
//     judgment content and passes it in (reviewVerdict / decisions / observations /
//     handoff). The executor then FILES it verbatim — no diff/verdict/DECISIONS
//     re-read — so the agent's context collapses (~½M → tens of K) and it runs at low
//     effort. Backward-compatible: any content NOT supplied falls back to the old
//     derive-behavior for that step (and the run notes the expensive path). The
//     anti-miss guarantee is UNCHANGED: ordered steps, evidence per step, ratchet.
//   LEVER 2 — ASYNC GALLERY DEPOSIT: the hosted URL is deterministic from the path
//     (audit-artifact-deployment.md §2), so step 3 pushes + verifies the PUSH, COMPUTES
//     the URL, and returns — it never waits for / polls the Vercel deploy. "Truth is
//     never gated on the deploy" was already canon (§3); this removes the wait.
//
// NO STALE HOSTED COPY (LC-9, 2026-08-19): the §14 file's volatile fields (merge tip
// SHA, verdict, and the deterministic hosted URL) are computed at RENDER time in step 2
// and written INTO the file BEFORE it is deposited — so the single step-3 deposit
// publishes a COMPLETE file. The old flow deposited at step 3 and then patched the
// hosted-URL line back via a follow-up commit in THIS repo, which never re-pushed the
// gallery, leaving the hosted copy permanently missing its own URL. Deposit-of-a-
// complete-file also keeps the publish strictly AFTER the step-1 review verification.
//
// args (required unless noted):
//   { pr: 74,                          // the just-merged PR number
//     ticketId: "ADMIN-03",            // PM ticket/subitem id (optional for meta/chore)
//     route: "STANDARD",               // the PR's route classification
//     metaChore: false,                // true = meta/chore/docs-only (skips §14 file + PM update per canon)
//     runDate: "YYYY-MM-DD",
//     // ── LEVER 1 — pre-composed content (FILER mode; all optional, backward-compatible) ──
//     reviewVerdict: { url, block },   // step 1: verify this comment URL, or post this verdict block — no searching
//     decisions: [{ title, body }],    // step 4: exact DECISIONS.md entries to append verbatim
//                                      //   …or { filedElsewhere: "<where>" } when they were filed in another record (LCX 1.9h)
//     observations: [{ severity, text, id }], // step 5: exact _observations-log.md entries to append verbatim (or { filedElsewhere })
//     handoffDelta: "<the section to add>",  // step 6: APPENDED to HANDOFF.md — never the whole file inline (LCX 1.9h)
//     handoffPath: "<abs path>",       // step 6: …or a composed HANDOFF.md the agent COPIES with cp (never retypes)
//     carry: { …as `closeout-inputs.sh carry` prints it }, // OPTIONAL since 4.0: the inputs bundle relays the queue's ids itself.
//                                      //   When passed, its bytes + sha256 are verified at launch (LCX 1.9h)
//     nonObviousCalls: ["..."],        // LEGACY alias of decisions (string titles the agent expands) — kept for old callers
//     // ── WHERE and TO WHAT (2026-09-26, liquid-acre-wallet close-outs; all optional) ──
//     pmTarget: { status, reason },    // step 7: the board status the ticket INTENTIONALLY stays at, instead of Done
//     targetWorktree: "<abs path>",    // step 0+: the worktree the close-out belongs in (every git/file op runs there)
//     targetBranch: "<branch>",        // step 0: the branch that worktree (or the session checkout) MUST be on, else BLOCKED
//     // ── WHICH HALF (2026-09-26, LCX 1.7o) ──
//     mode: "prep" | "post",           // default post. decisions/observations/handoffDelta/handoffPath/carryFiled are PREP-only;
//                                      // reviewVerdict/pmTarget/postMergeFindings are POST-only — the other half REFUSES them
//     carryFiled: [{ id, outcome, note }], // prep: how this PR files each queued post-merge finding (resolved|parked)
//     postMergeFindings: [{ text }],   // post: genuine post-merge findings (failed deploy, …) to queue for the next PR
//     artifacts: { filedElsewhere: "#<pr>" }, // post (#801): the work PR merged before prep; its records merged in
//                                      //   that PR — counted when it is MERGED, same base, names #<pr>, carries them
//     // ── NO-PR PREP (LCX 1.9r, #602): prep before the PR exists, so opening it moves no head ──
//     noPr: true, base: "origin/<branch>", head: "<branch>" } // prep only, with NO pr; head optional (= the checkout's branch)
export const meta = {
  name: 'close-out',
  description: 'Close-out in two modes (the records ride IN the work PR, 2026-09-26). prep, before the final review: carried findings → §14 file → DECISIONS → observations → HANDOFF → one commit. post, after merge: review gate → artifacts landed → gallery deposit → PM flip → queue findings; writes no repo file. Evidence per step; files caller-composed content (filer mode, #139).',
  whenToUse: 'mode "prep" on the OPEN work PR before its final review round, then mode "post" immediately after every solo-dev/full-send self-merge. For prep, COMPOSE the decisions/observations/handoff from THIS session and pass them in (filer mode) so the executor files instead of re-reading the whole session — the ~90 seconds this covers is where every field-test process miss lived.',
  phases: [{ title: 'Close-out', detail: 'ordered evidence-checked sequence' }],
}

// ── CLOSEOUT-ARGS-PURE (LC-11) ──────────────────────────────────────────────
// Self-contained (no workflow globals / no I/O); node-sliceable and behaviorally
// tested in .claude/hooks/tests/run.sh.
//
// WHY (Harry's TRACK-2.2 close-out audit, 2026-08-23): the SPEC — this file's own
// `whenToUse` plus patterns/token-efficiency.md §1 — tells the caller to COMPOSE
// the close-out content and pass it in. The executor's precondition named exactly
// one argument, `args.pr`, and said nothing else. Two launches failed and the
// whole close-out was filed BY HAND — the precise ~90-second window this executor
// exists to cover. Per patterns/executable-workflows.md the prose spec wins on
// disagreement, so the SCRIPT was the bug. Three fixes, all in this region:
//   1. ACCEPT the forms a caller actually produces. A slash-command launch hands
//      `args` over as TEXT, so `/close-out 66` arrived as the string "66", whose
//      `.pr` is undefined — the executor could not be invoked from its own
//      command surface at all. A bare number, "66", "#66" or "pr:66" now
//      normalizes to { pr: 66 }. Only EXACT selector forms are accepted; prose is
//      REFUSED rather than mined for a digit, because a guessed PR number is
//      worse than a refusal — it would file this merge's close-out against
//      somebody else's PR and arm the ratchet for it.
//   2. STATE THE WHOLE CONTRACT when refusing. The old message named `args.pr`
//      and nothing else, which is how a spec that says "pass composed content"
//      and a script that reads one field stayed in disagreement in the field.
//   3. FAIL LOUD on a malformed filer field instead of silently deriving. A
//      `decisions:` that is not an array, or a misspelled `handOff:`, used to
//      fall straight through to the expensive derive path with the caller's
//      composed content silently discarded — a silent downgrade of exactly the
//      class the #139 `mode`/`filed` report exists to expose.
// DELIBERATELY UNCHANGED: an EMPTY `decisions` array and an EMPTY `handoff`
// string keep their #139 meanings (asserts-nothing / not-filed). Those are
// legitimate caller states, reported through `filed`, not errors.
// CLOSEOUT-ARGS-PURE-START — keep runnable in isolation: only const + pure functions.
// THIS EXECUTOR'S VERSION (#801, OBS-1361-C). Equal to close-out.js's row in
// claude-md/VENDED.tsv (run.sh pins the two). `Workflow({ name: 'close-out' })`
// loads the MAIN checkout's copy, not the worktree's: a liquid-acre-wallet run got an
// older executor than the repo it ran for, which refused a valid noPr prep with
// "requires args.pr". closeout-inputs.sh reads the constant out of the checkout's OWN
// .claude/workflows/close-out.js, and closeoutExecutorCheck refuses to certify a run
// whose running version differs. Launch by path:
//   Workflow({ scriptPath: "<checkout>/.claude/workflows/close-out.js", args })
const CLOSEOUT_EXECUTOR_VERSION = '4.6'
const CLOSEOUT_KEYS = ['pr', 'ticketId', 'route', 'metaChore', 'runDate',
                       'reviewVerdict', 'decisions', 'observations', 'handoffDelta', 'handoffPath', 'nonObviousCalls',
                       'pmTarget', 'targetWorktree', 'targetBranch',
                       'mode', 'carryFiled', 'postMergeFindings', 'carry', 'noPr', 'base', 'head', 'artifacts']
const CLOSEOUT_USAGE = [
  `close-out.js ${CLOSEOUT_EXECUTOR_VERSION}. LAUNCH BY PATH: Workflow({ scriptPath: "<checkout>/.claude/workflows/close-out.js", args }).`,
  '  Workflow({ name: "close-out" }) loads the MAIN checkout\'s copy, which may be older than this checkout\'s (#801):',
  '  an arg refused below as unknown may simply be newer than the copy that is running.',
  'close-out args — an OBJECT (or a JSON string of one):',
  '  pr         REQUIRED — the work PR: OPEN for mode "prep", MERGED for mode "post" (prep with noPr takes none)',
  '  NO-PR PREP (#602): { mode: "prep", noPr: true, base: "origin/<branch>", head?: "<branch>" } — prep BEFORE the PR',
  '             exists; open the PR on the head prep leaves. base is the remote-tracking branch it merges into.',
  '  mode       "prep" | "post" (default "post"; the close-out rides IN the work PR, 2026-09-26):',
  '             prep = BEFORE the final review round, on the PR head branch: §14 / DECISIONS / observations',
  '                    for this PR, plus the HANDOFF refresh and carried findings from EARLIER merges; commits.',
  '             post = after merge: review gate, verify the artifacts landed, gallery, PM flip, queue findings.',
  '                    Writes NO repo file — there is no close-out PR.',
  '  ticketId / route / metaChore / runDate — the run identity',
  '             (metaChore:true skips the §14 file, the gallery deposit and the PM flip, per canon)',
  '  FILER MODE (#139 / patterns/token-efficiency.md §1) — compose these in the session that DID the work:',
  '    reviewVerdict: { url: "<comment url>" }  or  { block: "<verdict block>" }   (post only)',
  '    decisions:     [{ title, body }]         observations: [{ severity, text, id }]   (prep only)',
  '                   either may instead be { filedElsewhere: "<where they were filed>" } — never [] for "filed elsewhere"',
  '    handoffDelta:  "<the HANDOFF section to append>"                               (prep only)',
  '    handoffPath:   "<absolute path of a composed HANDOFF.md, copied with cp>"      (prep only)',
  '                   one or the other — never the whole HANDOFF.md inline (the old `handoff` arg is refused)',
  '  CARRY (the queue of post-merge findings, <git-common-dir>/lettuce/closeout-carry):',
  '    carry:             OPTIONAL — omit it. The inputs bundle relays the queue\'s ids under its own sha256, so',
  '                       nobody copies the queue. If passed, it must be `closeout-inputs.sh carry`\'s output, unchanged.',
  '    carryFiled:        [{ id, outcome: "resolved"|"parked", note }]  (prep only) — one per queued finding;',
  '                       prep REFUSES while any queued finding is unfiled (DOCTRINE §17).',
  '    postMergeFindings: [{ text }]                                    (post only) — e.g. a failed deploy.',
  '  RECORDS IN ANOTHER PR (#801; post only):',
  '    artifacts:         { filedElsewhere: "#<pr>" } — the work PR merged BEFORE prep, and its records merged in',
  '                       that PR instead. Counted as landed only if it is MERGED, AFTER the work PR, into the',
  '                       same base, names #<work pr> in its title or body, and its file list carries every missing record.',
  '                       Otherwise step 2 is QUEUED exactly as without it.',
  '  Whatever is NOT supplied falls back to the expensive derive path for that step.',
  '  PM TARGET (optional; needs ticketId; no effect with metaChore:true):',
  '    pmTarget:      { status: "<board status>", reason: "<why the ticket stays there>" }  — both non-empty;',
  '                   step 7 moves the ticket to that status instead of Done. Absent = Done.',
  '  WHERE (optional, PREP only — post writes no repo file; absent = the session checkout):',
  '    targetWorktree: "<absolute path>"  — every git/file operation runs against that worktree',
  '    targetBranch:   "<branch>"         — its HEAD MUST be this branch, or the run is BLOCKED (never switched)',
  'A slash-command launch carries text, not composed content — invoke the workflow with an args object.',
].join('\n')

// ── CLOSE-OUT READS ITS OWN INPUTS WITH CODE (LCX 1.9h, #477, #555) ──────────
// The runtime has no fs, no `require`, no child_process (OBS-254), so every input
// reaches this script as text something RETYPED: an agent's schema field, or the
// calling session's args. Retyping is where the field failures lived — a valid
// carry refused as "line N is not JSON" (LAMP #148, LMZ #238), an 11 KB PR body
// paraphrased into a placeholder (LMZ #222/#228/#235). Nothing in this runtime can
// pass a command's stdout through untouched, so the rule is: the bytes are READ by
// code (.claude/hooks/closeout-inputs.sh), every copy carries the sha256 that code
// computed, and this script recomputes it. A faithful copy passes; a mangled one
// FAILS CLOSED with a message that says so, instead of a parse error about a file
// that was never wrong.
//
// SHA-256 in plain JS, over the UTF-8 bytes of a string: the runtime has no crypto.
// Checked against sha256sum on fixed vectors in run.sh (sha-vectors).
const closeoutSha256 = (str) => {
  const s = String(str)
  const bytes = []
  for (let i = 0; i < s.length; i++) {
    let c = s.charCodeAt(i)
    if (c >= 0xd800 && c <= 0xdbff && i + 1 < s.length) {
      const d = s.charCodeAt(i + 1)
      if (d >= 0xdc00 && d <= 0xdfff) { c = 0x10000 + ((c - 0xd800) << 10) + (d - 0xdc00); i++ }
    }
    if (c < 0x80) bytes.push(c)
    else if (c < 0x800) bytes.push(0xc0 | (c >> 6), 0x80 | (c & 63))
    else if (c < 0x10000) bytes.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63))
    else bytes.push(0xf0 | (c >> 18), 0x80 | ((c >> 12) & 63), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63))
  }
  const K = [0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2]
  const H = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
  const bitLen = bytes.length * 8
  bytes.push(0x80)
  while (bytes.length % 64 !== 56) bytes.push(0)
  for (let i = 7; i >= 0; i--) bytes.push(i >= 4 ? Math.floor(bitLen / Math.pow(2, 8 * i)) & 0xff : (bitLen >>> (8 * i)) & 0xff)
  const rotr = (x, n) => (x >>> n) | (x << (32 - n))
  const W = new Array(64)
  for (let o = 0; o < bytes.length; o += 64) {
    for (let t = 0; t < 16; t++) W[t] = (bytes[o + 4 * t] << 24) | (bytes[o + 4 * t + 1] << 16) | (bytes[o + 4 * t + 2] << 8) | bytes[o + 4 * t + 3]
    for (let t = 16; t < 64; t++) {
      const s0 = rotr(W[t - 15], 7) ^ rotr(W[t - 15], 18) ^ (W[t - 15] >>> 3)
      const s1 = rotr(W[t - 2], 17) ^ rotr(W[t - 2], 19) ^ (W[t - 2] >>> 10)
      W[t] = (W[t - 16] + s0 + W[t - 7] + s1) | 0
    }
    let [a, b, c, d, e, f, g, h] = H
    for (let t = 0; t < 64; t++) {
      const t1 = (h + (rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)) + ((e & f) ^ (~e & g)) + K[t] + W[t]) | 0
      const t2 = ((rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)) + ((a & b) ^ (a & c) ^ (b & c))) | 0
      h = g; g = f; f = e; e = (d + t1) | 0; d = c; c = b; b = a; a = (t1 + t2) | 0
    }
    H[0] = (H[0] + a) | 0; H[1] = (H[1] + b) | 0; H[2] = (H[2] + c) | 0; H[3] = (H[3] + d) | 0
    H[4] = (H[4] + e) | 0; H[5] = (H[5] + f) | 0; H[6] = (H[6] + g) | 0; H[7] = (H[7] + h) | 0
  }
  return H.map((x) => (x >>> 0).toString(16).padStart(8, '0')).join('')
}
// The text a hash is over: every CR removed and the trailing newlines dropped —
// what `$(tr -d '\r' < file)` yields in closeout-inputs.sh. Losing a CR or the
// final newline in a copy is not a different queue; losing anything else is.
const closeoutCanonText = (t) => String(t).replace(/\r/g, '').replace(/\n+$/, '')
const closeoutUtf8Len = (s) => {
  let n = 0
  for (const ch of String(s)) { const c = ch.codePointAt(0); n += c < 0x80 ? 1 : c < 0x800 ? 2 : c < 0x10000 ? 3 : 4 }
  return n
}
const CLOSEOUT_INPUTS_SH = '.claude/hooks/closeout-inputs.sh'
// THE RELAY BUDGET (LCX 1.9r, #597): the bytes of the inputs bundle's line 2 (the
// base64 text). closeout-inputs.sh holds the same constant; a test pins them equal.
// Measured before it was fixed (2026-10-13): worst post relay 1536 B (#577), LMZ's real
// queue after the drain 1256 B, an undrained 47-id prep 2864 B — 2 × the worst, rounded
// up to a power of two. A contract, not a tunable: a bundle over it is refused, never
// judged on a part.
const CLOSEOUT_RELAY_BUDGET = 8192
// A branch name the helper puts in argv and a path: [A-Za-z0-9._/+-] plus the git ref
// rules that class leaves reachable (targetBranch's rule, #435).
const closeoutRefNameOk = (s) => typeof s === 'string' && /^[A-Za-z0-9._+\/-]+$/.test(s) &&
  !/^-|\.\.|\.$|^\/|\/$|\/\//.test(s) && !s.split('/').some((c) => c === '' || c.startsWith('.') || c.endsWith('.lock'))
// The slug a no-PR §14 file and debug bundle are named by — identical to the helper's
// slugify (lowercase; anything outside [a-z0-9._-] becomes '-'); a test pins the two.
const closeoutSlug = (s) => String(s).toLowerCase().replace(/[^a-z0-9._-]/g, '-')
// PER-PR RECORD FILES (#862, 4.5). Prep used to APPEND to DECISIONS.md, HANDOFF.md and
// _observations-log.md, so once one PR merged every other queued PR that touched them was
// DIRTY (GitHub ignores merge=union, #770) and was ejected, re-frozen and re-reviewed.
// Prep now writes each record as a NEW file, docs/orchestration/records/<kind>/<branch-slug>.md
// (.claude/hooks/records.sh holds the layout), and the old files are frozen history. A
// record "is in a file list" when the list holds the kind's new file OR its frozen file:
// the second keeps post honest about PRs that merged before the freeze.
const CLOSEOUT_REC_DIR = 'docs/orchestration/records'
const CLOSEOUT_LEGACY = { decisions: 'docs/orchestration/DECISIONS.md', observations: 'docs/orchestration/_observations-log.md', handoff: 'docs/orchestration/HANDOFF.md' }
const closeoutIsRec = (f, kind) => new RegExp(`^${CLOSEOUT_REC_DIR}/${kind}/[^/]+\\.md$`).test(String(f)) && !/\/README\.md$/.test(String(f))
const closeoutHasRec = (fl, kind) => Array.isArray(fl) && (fl.includes(CLOSEOUT_LEGACY[kind]) || fl.some((f) => closeoutIsRec(f, kind)))
// The path prep writes: exact when the branch is known, else the slug spelled out.
const closeoutRecPath = (o, kind) => `${CLOSEOUT_REC_DIR}/${kind}/${o && o.head ? closeoutSlug(o.head) : '<branch-slug>'}.md`
const CLOSEOUT_REC_HOW = 'Record files (#862): every record this prep writes is a NEW file of its own, ' +
  '`docs/orchestration/records/<kind>/<branch-slug>.md`, where <branch-slug> is the checked-out branch name lowercased with ' +
  'every character outside [a-z0-9._-] replaced by "-" (`bash .claude/hooks/records.sh path <kind> "$(git rev-parse --abbrev-ref HEAD)"` ' +
  'prints it). NEVER append to docs/orchestration/DECISIONS.md, HANDOFF.md or _observations-log.md: they are frozen history, and ' +
  'this prep FAILS when the branch changes them. If the record file already exists on this branch (a re-run), add to it; never create a second one.\n'
const closeoutReEscape = (s) => String(s).replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
// BASE64 → UTF-8 TEXT, for the v2 envelope. The runtime promises neither atob nor
// TextDecoder, so both are feature-detected and a hand-written path stands behind them;
// the suite drives both on the same inputs. All whitespace is stripped first: a copy
// that wraps line 2, or gains CRs, is still the same bytes. null = not base64 / UTF-8.
const closeoutB64Bytes = (s) => {
  const A = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
  const out = []
  for (let i = 0; i < s.length; i += 4) {
    const c = [0, 1, 2, 3].map((k) => (s[i + k] === '=' ? -1 : A.indexOf(s[i + k])))
    if (c[0] < 0 || c[1] < 0 || (c[2] < 0 && c[3] >= 0)) return null
    const n = (c[0] << 18) | (c[1] << 12) | ((c[2] < 0 ? 0 : c[2]) << 6) | (c[3] < 0 ? 0 : c[3])
    out.push((n >> 16) & 255)
    if (c[2] >= 0) out.push((n >> 8) & 255)
    if (c[3] >= 0) out.push(n & 255)
  }
  return out
}
// UTF-8 bytes → string, strictly: an invalid sequence is null, never U+FFFD, so a
// mangled copy cannot decode into "almost" the bundle.
const closeoutUtf8Decode = (bytes) => {
  let str = ''
  for (let i = 0; i < bytes.length;) {
    const b = bytes[i]
    let cp, n
    if (b < 0x80) { cp = b; n = 1 } else if ((b & 0xe0) === 0xc0) { cp = b & 0x1f; n = 2 }
    else if ((b & 0xf0) === 0xe0) { cp = b & 0x0f; n = 3 } else if ((b & 0xf8) === 0xf0) { cp = b & 0x07; n = 4 } else return null
    if (i + n > bytes.length) return null
    for (let k = 1; k < n; k++) { const c = bytes[i + k]; if ((c & 0xc0) !== 0x80) return null; cp = (cp << 6) | (c & 0x3f) }
    if ((n === 2 && cp < 0x80) || (n === 3 && cp < 0x800) || (n === 4 && (cp < 0x10000 || cp > 0x10ffff)) || (cp >= 0xd800 && cp <= 0xdfff)) return null
    str += String.fromCodePoint(cp); i += n
  }
  return str
}
const closeoutB64Decode = (b64, forceHand) => {
  const s = String(b64).replace(/\s+/g, '')
  if (s.length % 4 !== 0 || !/^[A-Za-z0-9+/]*={0,2}$/.test(s)) return null
  if (!forceHand && typeof atob === 'function' && typeof TextDecoder === 'function') {
    try {
      const bin = atob(s)
      const u8 = new Uint8Array(bin.length)
      for (let i = 0; i < bin.length; i++) u8[i] = bin.charCodeAt(i)
      return new TextDecoder('utf-8', { fatal: true }).decode(u8)
    } catch (_) { return null }
  }
  const bytes = closeoutB64Bytes(s)
  return bytes ? closeoutUtf8Decode(bytes) : null
}
// args.carry, as `closeout-inputs.sh carry` prints it. Verified HERE, at launch: a
// copy whose text does not hash to its sha256 was not passed verbatim, so the run
// refuses before any agent starts rather than judging a corrupted queue.
const closeoutCarryArg = (c) => {
  const bad = (why) => ({ ok: false, error: `close-out arg 'carry' ${why} Pass the output of \`bash ${CLOSEOUT_INPUTS_SH} carry\` as args.carry, unchanged.` })
  if (c === undefined) return { ok: true, supplied: false }
  if (!c || typeof c !== 'object' || Array.isArray(c)) return bad(`must be the object the helper prints; got ${JSON.stringify(c)}.`)
  // drained / drainError (2.0): what the helper's drain did just before it read the queue.
  const extra = Object.keys(c).filter((k) => !['closeoutCarry', 'path', 'absent', 'bytes', 'sha256', 'text', 'drained', 'drainError'].includes(k))
  if (extra.length) return bad(`got unknown field(s): ${extra.join(', ')}.`)
  const drain = { drained: Array.isArray(c.drained) ? c.drained.filter((x) => typeof x === 'string') : [],
    drainError: typeof c.drainError === 'string' ? c.drainError : '' }
  if (c.absent === true) return Object.assign({ ok: true, supplied: true, absent: true, text: null, sha256: '' }, drain)
  if (typeof c.text !== 'string' || typeof c.sha256 !== 'string' || !/^[0-9a-f]{64}$/i.test(c.sha256)) {
    return bad('needs { text, sha256 } (or { absent: true }).')
  }
  const text = closeoutCanonText(c.text)
  const sha = closeoutSha256(text)
  if (sha !== c.sha256.toLowerCase()) {
    return bad(`was NOT passed verbatim: its text hashes to ${sha.slice(0, 12)}…, not the ${c.sha256.slice(0, 12)}… the helper computed from the file. ` +
      'A retyped queue is the #477 failure; this refuses it instead of parsing a corrupted copy.')
  }
  return Object.assign({ ok: true, supplied: true, absent: false, text, sha256: sha }, drain)
}
// The inputs bundle: the helper's two lines, as the agent returned them. Parsed
// only when its sha256 matches, and bound to THIS run's mode and PR (or, for a no-PR
// prep, its head and base). `bind` is the run's args (or, as in 3.0, a bare PR number).
//
// TWO VERSIONS, ONE MODEL (LCX 1.9r). v2 (closeout-inputs.sh 2.0) relays line 2 as
// BASE64 of the JSON — the only alphabet the field showed surviving every copy (LMZ
// #403: an agent's copy came back HTML-escaped) — and its CARRIED facts as [id, outcome]
// pairs. v1 (1.0) is still read, with a deprecation note, so a fork that vended this
// file first keeps closing out; both are turned into the same shape here, so no judge
// below knows which arrived. Any other version is refused, naming both.
const closeoutParseInputs = (raw, mode, bind) => {
  const want = (bind && typeof bind === 'object') ? bind : { pr: bind }
  if (typeof raw !== 'string') return { ok: false, error: 'evidence.inputs is missing' }
  if (/^\s*<failed/.test(raw)) return { ok: false, error: `the helper did not run: ${raw.trim().slice(0, 200)}` }
  const s = raw.replace(/\r/g, '').replace(/^\s+/, '')
  const nl = s.indexOf('\n')
  const head = nl < 0 ? s : s.slice(0, nl)
  const rest = nl < 0 ? '' : s.slice(nl + 1).replace(/\n+$/, '')
  const ver = /^closeout-inputs v(\d+) /.exec(head + ' ')
  let d, note = ''
  if (ver && ver[1] === '2') {
    const m = /^closeout-inputs v2 sha256=([0-9a-f]{64}) bytes=(\d+)\s*$/.exec(head)
    if (!m) return { ok: false, error: `evidence.inputs has a malformed v2 header (${JSON.stringify(head.slice(0, 100))}). Copy both lines exactly as ${CLOSEOUT_INPUTS_SH} printed them.` }
    const json = closeoutB64Decode(rest)
    if (json === null) {
      return { ok: false, error: 'evidence.inputs line 2 is not the base64 the helper printed (it does not decode). Copy line 2 exactly as printed: it is base64, so nothing in it needs escaping, and line breaks inside it do not matter. Re-run close-out; the facts were not judged.' }
    }
    if (closeoutUtf8Len(json) !== Number(m[2]) || closeoutSha256(json) !== m[1]) {
      return { ok: false, error: `evidence.inputs was NOT copied verbatim: line 2 decodes to ${closeoutUtf8Len(json)} bytes hashing to ${closeoutSha256(json).slice(0, 12)}…, not the ${m[2]} bytes / ${m[1].slice(0, 12)}… the helper printed. Re-run close-out; the facts were not judged.` }
    }
    try { d = JSON.parse(json) } catch (_) { return { ok: false, error: 'evidence.inputs hashed correctly but its JSON does not parse (the helper is broken).' } }
    if (!d || typeof d !== 'object' || d.v !== 2) return { ok: false, error: 'evidence.inputs has a v2 header but is not a v2 bundle (the helper is broken).' }
  } else if (ver && ver[1] === '1') {
    const m = /^closeout-inputs v1 sha256=([0-9a-f]{64})\s*$/.exec(head)
    if (!m) return { ok: false, error: `evidence.inputs has a malformed v1 header (${JSON.stringify(head.slice(0, 100))}).` }
    if (closeoutSha256(rest) !== m[1]) {
      return { ok: false, error: `evidence.inputs was NOT copied verbatim: its JSON line hashes to ${closeoutSha256(rest).slice(0, 12)}…, not the ${m[1].slice(0, 12)}… the helper computed. Re-run close-out; the facts were not judged.` }
    }
    try { d = JSON.parse(rest) } catch (_) { return { ok: false, error: 'evidence.inputs hashed correctly but its JSON does not parse (the helper is broken).' } }
    if (!d || typeof d !== 'object' || d.v !== 1) return { ok: false, error: 'evidence.inputs is not a v1 bundle.' }
    // v1 relayed full CARRIED lines; the model holds [id, outcome] pairs.
    for (const k of ['baseCarried', 'branchCarried']) {
      if (Array.isArray(d[k])) d[k] = [...carriedIds(d[k].filter((x) => typeof x === 'string').join('\n'))]
    }
    note = `v1 inputs bundle: this close-out.js reads v2. Vend ${CLOSEOUT_INPUTS_SH} 2.0 together with close-out.js 4.0 (claude-md/VENDED.tsv); v1 is refused from close-out.js 5.0.`
  } else if (ver) {
    return { ok: false, error: `evidence.inputs is a v${ver[1]} bundle; this close-out.js reads v1 and v2. Vend close-out.js and ${CLOSEOUT_INPUTS_SH} together (claude-md/VENDED.tsv).` }
  } else {
    return { ok: false, error: `evidence.inputs is not the output of ${CLOSEOUT_INPUTS_SH} (first line ${JSON.stringify(head.slice(0, 80))}). A summary is not evidence.` }
  }
  if (d.mode !== mode) return { ok: false, error: `evidence.inputs was gathered for ${d.mode}, not ${mode}.` }
  if (want.noPr) {
    if (d.noPr !== true || d.pr !== null) return { ok: false, error: `evidence.inputs was gathered for PR #${d.pr}, not for a no-PR prep.` }
    if (d.base !== want.base) return { ok: false, error: `evidence.inputs was gathered against ${d.base}, not ${want.base}.` }
    if (want.head && d.head !== want.head) return { ok: false, error: `evidence.inputs was gathered on ${d.head}, not ${want.head}.` }
  } else if (d.noPr === true || d.pr !== want.pr) {
    return { ok: false, error: `evidence.inputs was gathered for ${d.noPr ? 'a no-PR prep' : `${d.mode} of PR #${d.pr}`}, not ${mode} of PR #${want.pr}.` }
  }
  // OVER BUDGET: the helper relayed only a pointer. Nothing was judged, so nothing is
  // certified — the text names the remedy (R6: fail closed, no override).
  const errs = (d.errors && typeof d.errors === 'object') ? d.errors : {}
  if (typeof errs.budget === 'string') return { ok: false, error: `the inputs bundle is over the relay budget, so its facts were not relayed: ${errs.budget}` }
  return { ok: true, data: d, note }
}

// A Windows ROOT spelling: a drive root (`C:\`, `C:/`) or a UNC root (`\\srv`). Used
// only where the platform cannot be asked — the workflow runtime has no `process`
// (#375, #462) — and never to override an answer the platform did give.
const closeoutWinShaped = (p) => /^(?:[A-Za-z]:[\\/]|\\\\)/.test(String(p))

// `platform` is injectable so the suite can pin both answers on one machine: a
// drive-letter path is absolute on Windows and RELATIVE on POSIX (#435 review).
// UNKNOWN platform (#462): the production runtime has no `process`, so `win` used to
// read false on every Windows machine and a `C:\…` target threw here, before prep ran.
// There, either absolute spelling passes. That widens which ABSOLUTE forms pass, not
// whether one must be absolute; a drive path on a POSIX box is then caught after the
// run, where prep's transcribed `--show-toplevel` must equal it and cannot.
const normalizeCloseoutArgs = (raw, platform) => {
  const plat = platform || (typeof process !== 'undefined' && process.platform) || ''
  const win = plat === 'win32'
  const fail = (msg) => { throw new Error(msg + '\n' + CLOSEOUT_USAGE) }
  let o = raw
  if (typeof o === 'string') {
    const t = o.trim()
    try { o = JSON.parse(t) } catch { o = t }
  }
  if (typeof o === 'number') o = { pr: o }
  if (typeof o === 'string') {
    const m = /^(?:pr[:#=\s]?)?#?(\d+)$/i.exec(o.trim())
    if (!m) fail(`close-out could not read its arguments from the text ${JSON.stringify(o)}.`)
    o = { pr: Number(m[1]) }
  }
  if (!o || typeof o !== 'object' || Array.isArray(o)) fail('close-out requires an args object.')

  // THE WHOLE HANDOFF INLINE IS GONE (LCX 1.9h). LMZ's HANDOFF.md is ~111 KB, and
  // passing it as an argument forced LMZ 1.38a to file prep by hand. Refused by
  // name, so a caller on the old contract learns the new one instead of reading
  // "unknown arg".
  if (o.handoff !== undefined) {
    fail("close-out no longer takes the whole HANDOFF.md inline ('handoff'). Pass handoffDelta (the section to append) " +
         'or handoffPath (the absolute path of a composed HANDOFF.md, which the agent copies with cp).')
  }

  const unknown = Object.keys(o).filter((k) => !CLOSEOUT_KEYS.includes(k))
  if (unknown.length) {
    fail(`close-out got unknown arg(s): ${unknown.join(', ')}. A misspelled filer key is composed ` +
         'content silently DISCARDED, so this refuses instead of quietly taking the derive path.')
  }

  // NO-PR PREP (LCX 1.9r, #602). A pipelined lane finishes prep before its PR opens, so
  // opening it later moves no head. base/head are spliced into the helper's argv and into
  // prompt text, so they take the plain-branch-name class only (codex P0 on the 1.9r
  // plan: a branch name holding `$(…)` would otherwise reach a shell).
  if (o.noPr !== undefined && o.noPr !== true) fail(`close-out arg 'noPr' must be true (or absent); got ${JSON.stringify(o.noPr)}.`)
  if (!o.noPr && (o.base !== undefined || o.head !== undefined)) {
    fail("close-out args 'base' and 'head' belong to a no-PR prep ({ mode: \"prep\", noPr: true, base: \"origin/<branch>\" }); a run with a PR reads them from the PR.")
  }
  let pr = null
  if (o.noPr) {
    if (o.mode !== 'prep') fail("close-out arg 'noPr' is prep-only: post runs after a merge, and a merge has a PR. Pass { mode: \"prep\", noPr: true, base }.")
    if (o.pr !== undefined) fail("close-out takes pr OR noPr, not both: with a PR open, run prep with { pr }.")
    if (typeof o.base !== 'string' || !o.base) fail(`close-out noPr prep needs args.base = "origin/<branch>" (the remote-tracking branch it merges into); got ${JSON.stringify(o.base)}.`)
    if (!/^origin\//.test(o.base)) fail(`close-out arg 'base' must name origin's branch as origin/<branch> — did you mean "origin/${o.base}"?`)
    const bx = o.base.slice('origin/'.length)
    if (!bx || bx === 'HEAD' || !closeoutRefNameOk(bx)) fail(`close-out arg 'base' must be origin/<a plain branch name>; got ${JSON.stringify(o.base)}.`)
    if (o.head !== undefined && (typeof o.head !== 'string' || !closeoutRefNameOk(o.head))) {
      fail(`close-out arg 'head' must be a plain branch name ([A-Za-z0-9._/+-], git's ref rules); got ${JSON.stringify(o.head)}.`)
    }
    if (o.head !== undefined && o.head.toLowerCase() === bx.toLowerCase()) fail(`close-out arg 'base' ${JSON.stringify(o.base)} names the head branch itself; pass the branch it merges INTO.`)
  } else {
    const prRaw = typeof o.pr === 'string' ? o.pr.trim().replace(/^#/, '') : o.pr
    pr = typeof prRaw === 'string' && /^\d+$/.test(prRaw) ? Number(prRaw) : prRaw
    if (typeof pr !== 'number' || !Number.isInteger(pr) || pr <= 0) {
      fail(`close-out requires args.pr (the just-merged PR number); got ${JSON.stringify(o.pr)}.`)
    }
  }

  const rv = o.reviewVerdict
  if (rv !== undefined) {
    if (!rv || typeof rv !== 'object' || Array.isArray(rv)) fail(`close-out arg 'reviewVerdict' must be { url } or { block }; got ${JSON.stringify(rv)}.`)
    const has = (v) => typeof v === 'string' && v.length > 0
    if (!has(rv.url) && !has(rv.block)) fail("close-out arg 'reviewVerdict' carries neither a non-empty url nor a non-empty block.")
  }
  // "NONE" VERSUS "ALREADY FILED" (LCX 1.9h, #477 item 2). An empty array asserts
  // there is nothing to record, and prep then writes "Close-out: no decisions or
  // observations" into the PR body. A caller that had filed them in another record
  // passed [] and that false line went into the permanent PR record. Filed-elsewhere
  // is therefore its own value, naming where.
  for (const k of ['decisions', 'observations']) {
    const v = o[k]
    if (v !== undefined && !Array.isArray(v)) {
      const fe = v && typeof v === 'object' && Object.keys(v).length === 1 && typeof v.filedElsewhere === 'string' && v.filedElsewhere.trim()
      if (!fe) fail(`close-out arg '${k}' must be an array, or { filedElsewhere: "<where they were filed>" }; got ${JSON.stringify(v)}.`)
      // It becomes one line of the PR body, appended through a quoted heredoc.
      // ...and carry no ';', which separates the line's two fields.
      if (/[\r\n;]|CLOSEOUT_LINE/.test(v.filedElsewhere)) fail(`close-out arg '${k}.filedElsewhere' must be one line with no ';'; got ${JSON.stringify(v.filedElsewhere)}.`)
    }
  }
  if (o.nonObviousCalls !== undefined && !Array.isArray(o.nonObviousCalls)) fail(`close-out arg 'nonObviousCalls' must be an array; got ${JSON.stringify(o.nonObviousCalls)}.`)
  for (const d of (Array.isArray(o.decisions) ? o.decisions : [])) {
    if (!d || typeof d !== 'object' || Array.isArray(d) || typeof d.title !== 'string') {
      fail(`close-out arg 'decisions' takes { title, body } entries; got ${JSON.stringify(d)}.`)
    }
  }
  for (const ob of (Array.isArray(o.observations) ? o.observations : [])) {
    if (!ob || typeof ob !== 'object' || Array.isArray(ob) || typeof ob.text !== 'string') {
      fail(`close-out arg 'observations' takes { severity, text, id } entries; got ${JSON.stringify(ob)}.`)
    }
  }
  if (o.handoffDelta !== undefined && (typeof o.handoffDelta !== 'string' || !o.handoffDelta.trim())) {
    fail(`close-out arg 'handoffDelta' must be the non-empty HANDOFF section to append; got ${JSON.stringify(o.handoffDelta)}.`)
  }
  if (o.handoffDelta !== undefined && o.handoffPath !== undefined) {
    fail("close-out takes handoffDelta OR handoffPath, not both — one HANDOFF refresh, one source.")
  }
  if (o.handoffPath !== undefined) {
    // Spliced into the cp command and the helper's argv, so the same shape rules as
    // targetWorktree: absolute, canonical, nothing a shell or a prompt could read.
    const hp = o.handoffPath
    if (typeof hp !== 'string' || !hp.trim() || hp !== hp.trim()) fail(`close-out arg 'handoffPath' must be a non-empty absolute path with no surrounding whitespace; got ${JSON.stringify(hp)}.`)
    if (!((!plat || win) ? /^(?:[A-Za-z]:[\\/]|\\\\|\/)/ : /^\//).test(hp)) fail(`close-out arg 'handoffPath' must be an ABSOLUTE path; got ${JSON.stringify(hp)}.`)
    if (/["`$\r\n\0]/.test(hp)) fail(`close-out arg 'handoffPath' contains a quote, backtick, '$' or newline; got ${JSON.stringify(hp)}.`)
    if (hp.split(/[\\/]/).some((seg) => seg === '.' || seg === '..')) fail(`close-out arg 'handoffPath' must be canonical, with no '.' or '..' segments; got ${JSON.stringify(hp)}.`)
  }
  const carryArg = closeoutCarryArg(o.carry)
  if (!carryArg.ok) fail(carryArg.error)
  if (o.metaChore !== undefined && typeof o.metaChore !== 'boolean') {
    fail(`close-out arg 'metaChore' must be true or false; got ${JSON.stringify(o.metaChore)}.`)
  }
  // ticketId: a string or a finite number, or absent / null (#435 review). Any other type
  // used to fall silently into "no ticket" and skip the PM step: a caller who
  // passed { id: 'A-1' } would have their ticket quietly left alone. A BLANK string
  // stays a legitimate "no ticket" (closeoutTicket); a wrong TYPE is refused.
  if (o.ticketId !== undefined && o.ticketId !== null && typeof o.ticketId !== 'string' &&
      !(typeof o.ticketId === 'number' && Number.isFinite(o.ticketId))) {
    fail(`close-out arg 'ticketId' must be the ticket id as a string or number; got ${JSON.stringify(o.ticketId) ?? String(o.ticketId)}.`)
  }
  // pmTarget (2026-09-26): the ticket INTENTIONALLY stays open at a named status.
  // Both fields are required and non-blank, because a target with no reason is a
  // flip nobody can audit afterwards, and a half-formed one silently falling back
  // to Done is the exact failure it exists to end. Unknown sub-keys are refused
  // for the same reason as unknown top-level keys.
  const pt = o.pmTarget
  if (pt !== undefined) {
    if (!pt || typeof pt !== 'object' || Array.isArray(pt)) {
      fail(`close-out arg 'pmTarget' must be { status, reason }; got ${JSON.stringify(pt)}.`)
    }
    const extra = Object.keys(pt).filter((k) => k !== 'status' && k !== 'reason')
    if (extra.length) fail(`close-out arg 'pmTarget' got unknown field(s): ${extra.join(', ')}. It takes { status, reason } only.`)
    const blank = (v) => typeof v !== 'string' || v.trim().length === 0
    if (blank(pt.status)) fail(`close-out arg 'pmTarget' needs a non-empty 'status' (the board status the ticket stays at); got ${JSON.stringify(pt.status)}.`)
    if (blank(pt.reason)) fail(`close-out arg 'pmTarget' needs a non-empty 'reason' (why the ticket stays at "${pt.status}"); got ${JSON.stringify(pt.reason)}.`)
    // metaChore:true has no PM flip, so pmTarget is inert there (documented). Without
    // metaChore it needs a ticket to move — otherwise it is composed content that
    // would be silently discarded, which is what the unknown-key refusal exists for.
    if (!o.metaChore && !closeoutTicket(o)) {
      fail("close-out arg 'pmTarget' was supplied without a 'ticketId' — there is no ticket to move to that status.")
    }
  }
  // targetWorktree / targetBranch (2026-09-26): WHERE the close-out lands. The path
  // is spliced into prompt text and handed to git as an argv element (never a
  // shell string), but it is still refused if it could read as markup or a shell
  // expansion to the agent composing commands from it.
  if (o.targetWorktree !== undefined) {
    const w = o.targetWorktree
    if (typeof w !== 'string' || !w.trim()) fail(`close-out arg 'targetWorktree' must be a non-empty absolute path; got ${JSON.stringify(w)}.`)
    if (w !== w.trim()) fail(`close-out arg 'targetWorktree' has leading or trailing whitespace, which is part of a POSIX path; got ${JSON.stringify(w)}.`)
    if (!((!plat || win) ? /^(?:[A-Za-z]:[\\/]|\\\\|\/)/ : /^\//).test(w)) fail(`close-out arg 'targetWorktree' must be an ABSOLUTE path (the session cwd is exactly what it overrides); got ${JSON.stringify(w)}.`)
    if (/["`$\r\n\0]/.test(w)) fail(`close-out arg 'targetWorktree' contains a quote, backtick, '$' or newline; got ${JSON.stringify(w)}.`)
    // CANONICAL, because git reports the root canonically and the root check compares
    // strings: `/work/repo/../repo` names a real worktree and would be refused as
    // "not a worktree root" (#435 review round 3). Refused here, with the reason.
    if (w.split(/[\\/]/).some((seg) => seg === '.' || seg === '..')) {
      fail(`close-out arg 'targetWorktree' must be a canonical path with no '.' or '..' segments; got ${JSON.stringify(w)}.`)
    }
  }
  if (o.targetBranch !== undefined) {
    const b = o.targetBranch
    // git check-ref-format's rules, the ones this character class leaves reachable:
    // no empty component, no component starting with '.' or ending with '.lock',
    // no '..', and no trailing '.' (#435 review: `foo.`, `foo/.bar`, `foo.lock/bar`).
    const badRef = (s) => /^-|\.\.|\.$/.test(s) ||
      s.split('/').some((c) => c === '' || c.startsWith('.') || c.endsWith('.lock'))
    if (typeof b !== 'string' || !/^[A-Za-z0-9._+\/-]+$/.test(b) || badRef(b)) {
      fail(`close-out arg 'targetBranch' must be a plain branch name; got ${JSON.stringify(b)}.`)
    }
    if (b === 'main' || b === 'master') {
      fail(`close-out arg 'targetBranch' is ${JSON.stringify(b)} — the close-out is a PR, never a direct commit to the trunk.`)
    }
  }
  // pmTarget is validated TRIMMED, so it is returned trimmed — otherwise ' In Review '
  // passes the check and the agent is told to move the ticket to a status with
  // spaces around it, which no board has (#435 review round 3).
  // mode (2026-09-26, LCX 1.7o): WHICH half of the close-out this run is. The
  // close-out now rides IN the work PR (patterns/solo-dev-mode.md §"Merge
  // discipline"): `prep` files this PR's records on its head branch BEFORE the
  // final review round, and `post` runs after merge and writes no repo file.
  // Content that belongs to the OTHER half is REFUSED, not ignored: filer content
  // handed to a post run has nowhere to land except a standalone docs PR — the
  // thing the rule abolished — so accepting it would silently discard it, which is
  // exactly what the unknown-key refusal above exists to prevent.
  if (o.mode !== undefined && o.mode !== 'prep' && o.mode !== 'post') {
    fail(`close-out arg 'mode' must be "prep" or "post"; got ${JSON.stringify(o.mode)}.`)
  }
  const mode = o.mode || 'post'
  const other = (k, belongs) => fail(`close-out arg '${k}' is ${belongs.toUpperCase()} content, and this is a ${mode} run. ` +
    (belongs === 'prep'
      ? 'Under the 2026-09-26 rule it is committed INSIDE the work PR before its final review; after merge it could only land in a standalone docs PR, which the rule abolished. Run mode:"prep" on the open PR instead.'
      : 'It belongs to the post-merge run; prep runs before the merge exists.'))
  for (const k of ['decisions', 'observations', 'handoffDelta', 'handoffPath', 'nonObviousCalls', 'carryFiled']) {
    if (o[k] !== undefined && mode !== 'prep') other(k, 'prep')
  }
  for (const k of ['reviewVerdict', 'pmTarget', 'postMergeFindings', 'artifacts']) {
    if (o[k] !== undefined && mode !== 'post') other(k, 'post')
  }
  // RECORDS IN A SEPARATE MERGED PR (#801, LAW #1361/#1362). A work PR merged before
  // prep has its records merged in a follow-up PR; post counted them missing and queued
  // them. The pointer is ONE PR number, nothing else: it reaches the helper's argv
  // (--records-pr) and the judge checks it against GitHub, so free text would be
  // something nobody could check.
  let recordsPr
  if (o.artifacts !== undefined) {
    const a = o.artifacts
    const fe = a && typeof a === 'object' && !Array.isArray(a) && Object.keys(a).length === 1 ? a.filedElsewhere : undefined
    const m = typeof fe === 'string' ? /^#([1-9][0-9]{0,9})$/.exec(fe.trim()) : null
    if (!m) fail(`close-out arg 'artifacts' must be { filedElsewhere: "#<the merged PR that holds this PR's records>" }; got ${JSON.stringify(a)}.`)
    recordsPr = Number(m[1])
    if (recordsPr === pr) fail(`close-out arg 'artifacts.filedElsewhere' names PR #${pr} itself; name the OTHER PR the records merged in, or omit it.`)
  }
  // A TARGET NAMES WHERE PREP WRITES; post writes no repo file (codex r3, #451). Left
  // accepted in post, it scoped post's git commands — the git common dir, and so the
  // carry — to a checkout whose repository nothing checked, one mode over from the
  // identity check prep gained in round 2. Refusing it removes the class: post's
  // commands always run in the repository `gh` reads the PR from.
  for (const k of ['targetWorktree', 'targetBranch']) {
    if (o[k] !== undefined && mode !== 'prep') {
      fail(`close-out arg '${k}' names where PREP writes; this is a ${mode} run, which writes no repo file. ` +
           'Run post from a checkout of the PR\'s repository, with no target.')
    }
  }
  const blankStr = (v) => typeof v !== 'string' || v.trim().length === 0
  if (o.carryFiled !== undefined) {
    if (!Array.isArray(o.carryFiled)) fail(`close-out arg 'carryFiled' must be an array; got ${JSON.stringify(o.carryFiled)}.`)
    const seen = new Set()
    for (const c of o.carryFiled) {
      if (!c || typeof c !== 'object' || Array.isArray(c)) fail(`close-out arg 'carryFiled' takes { id, outcome, note } entries; got ${JSON.stringify(c)}.`)
      const extra = Object.keys(c).filter((k) => !['id', 'outcome', 'note'].includes(k))
      if (extra.length) fail(`close-out arg 'carryFiled' entry got unknown field(s): ${extra.join(', ')}.`)
      if (blankStr(c.id)) fail(`close-out arg 'carryFiled' entry needs a non-empty 'id' (the queued finding it files); got ${JSON.stringify(c)}.`)
      // #671: the ids are joined into the helper's command line UNQUOTED (closeoutInputsCmd),
      // so only the queue's own id grammar may pass — the same one the helper enforces.
      if (!/^C[0-9]+-[0-9]+$/.test(c.id.trim())) fail(`close-out arg 'carryFiled' entry id ${JSON.stringify(c.id)} is not a queue id like C230-1.`)
      // §17 allows exactly two outcomes. "noted", "deferred", "follow-up" are the
      // backlog this rule exists to prevent, so they are refused by name, not mapped.
      if (c.outcome !== 'resolved' && c.outcome !== 'parked') {
        fail(`close-out arg 'carryFiled' entry ${JSON.stringify(c.id)} has outcome ${JSON.stringify(c.outcome)}; DOCTRINE §17 allows only "resolved" or "parked".`)
      }
      if (blankStr(c.note)) fail(`close-out arg 'carryFiled' entry ${JSON.stringify(c.id)} needs a non-empty 'note' (how it was resolved, or why it is parked and who holds it).`)
      if (seen.has(c.id.trim())) fail(`close-out arg 'carryFiled' files ${JSON.stringify(c.id)} twice.`)
      seen.add(c.id.trim())
    }
  }
  if (o.postMergeFindings !== undefined) {
    if (!Array.isArray(o.postMergeFindings)) fail(`close-out arg 'postMergeFindings' must be an array; got ${JSON.stringify(o.postMergeFindings)}.`)
    for (const f of o.postMergeFindings) {
      if (!f || typeof f !== 'object' || Array.isArray(f) || blankStr(f.text) || Object.keys(f).some((k) => k !== 'text')) {
        fail(`close-out arg 'postMergeFindings' takes { text } entries with non-empty text; got ${JSON.stringify(f)}.`)
      }
    }
  }
  const norm = { pr, mode }
  if (pt !== undefined) norm.pmTarget = { status: pt.status.trim(), reason: pt.reason.trim() }
  if (o.carryFiled !== undefined) norm.carryFiled = o.carryFiled.map((c) => ({ id: c.id.trim(), outcome: c.outcome, note: c.note.trim() }))
  if (o.postMergeFindings !== undefined) norm.postMergeFindings = o.postMergeFindings.map((f) => ({ text: f.text.trim() }))
  if (recordsPr !== undefined) norm.recordsPr = recordsPr
  return Object.assign({}, o, norm)
}
// FENCED(): a collision-checked code fence (#186 review NOTE). Caller-composed
// content — a HANDOFF that itself contains a fenced block, a verdict block pasted
// with its surrounding markdown — would otherwise CLOSE the fence early, and the
// remainder of that content would read to the spawned agent as INSTRUCTIONS rather
// than as the text it is meant to file. The fence is therefore always longer than
// the longest backtick run inside the payload. Caller-composed is not
// attacker-controlled, so this is a boundary-hygiene fix, not a trust boundary —
// but an instruction boundary with no escaping is worth closing regardless.
const fenced = (text) => {
  const body = String(text)
  const runs = body.match(/`{3,}/g) || []
  const bar = '`'.repeat(Math.max(3, ...runs.map((r) => r.length), 2) + (runs.length ? 1 : 0))
  return bar + '\n' + body + '\n' + bar + '\n'
}

// ── GALLERY CONSENT GATE (OBS-157) ──────────────────────────────────────────
// A decision that survives only in an agent's memory is not a control.
//
// DECISIONS.md 2026-08-25 (PR #186, decision 4) holds the gallery deposit until
// a per-fork opt-in ships — default OFF, plus disclosure at install — and its
// last sentence extends the hold to canon. Six close-outs honoured it. The
// seventh deposited to LiquidTeams/liquid-artifacts anyway, because step 3 was
// UNCONDITIONAL prompt text and the only thing that had ever stopped it was the
// operating agent happening to remember. Six clean runs were six coin flips.
//
// The gate is therefore STRUCTURAL, not advisory: when consent is not granted,
// the deposit instruction is NEVER COMPOSED. The agent is not told to deposit
// and then trusted to refuse — it is told to take the DEVIATION_LOGGED path,
// which is the sanctioned outcome. You cannot decline to follow an instruction
// you were never given.
//
// FAIL-CLOSED by construction: every path that is not an explicit, well-formed
// grant returns false — marker absent, unreadable, empty, wrong text, or a
// malformed probe object. "I could not tell" and "no" are the same answer here,
// because the expensive direction is publishing to a third-party repo.
//
// The predicate is deliberately TOTAL — it accepts null, undefined, arrays and
// missing fields — even though readGalleryConsent below can only hand it a
// well-formed object. That is defensive typing of a pure function, not a claim
// about a runtime failure mode; an earlier version of this comment DID make such
// a claim, about an agent that could die, and the claim was false.
const GALLERY_CONSENT_MARKER = '.claude/gallery-consent'
// The grant must END after `on` — whitespace, a comment, or end of line. `\b`
// was WRONG in the fail-OPEN direction: it treats any punctuation as a word
// boundary, so `gallery-consent on-hold pending the opt-in` — a natural thing
// to write WHILE the hold is in force — read as GRANTED, as did `on.hold`,
// `on/off` and `on=false`. The suite pinned only `onwards`, the one near-miss
// `\b` happens to catch, so the case list agreed with the bug: a test set drawn
// from the same intuition as the pattern shares its blind spot.
// #671 (LAW 1.0, wallet #1293): the fix above, `(?:\s|#|$)`, looked ONE character
// past `on`, so a SPACE ended it and `on hold` / `on false` GRANTED — the same class
// one level down. The grant is now `on`, optional whitespace, then end of line or a
// `#` comment: nothing else may follow.
const GALLERY_CONSENT_GRANT = /^gallery-consent\s+on\s*(?:#.*)?$/
const galleryConsentGranted = (probe) => {
  if (!probe || typeof probe !== 'object' || Array.isArray(probe)) return false
  if (probe.exists !== true) return false
  if (typeof probe.firstLine !== 'string') return false
  return GALLERY_CONSENT_GRANT.test(probe.firstLine.trim())
}
// The step-3 text. Consent false ⇒ the words "deposit", "commit + push" and the
// gallery repo name do not appear as an instruction at all.
//
// CLASS VEND (4.6, #953; Liquid Referrals' vend of canon ffe5a1e5, its PR 397). A
// vend PR holds no §14 file by design (#856), so there is nothing to deposit. The
// withheld-by-policy text below still told the agent to cite "the merged §14
// Hosted-at line", and that sentence went into the step's evidence and the PM
// comment: a pointer to a file that cannot exist. Three states of `o.classVend`:
//   true       the script probed the class before composing: the step is the vend
//              sentence and nothing else (no consent text, no deposit text);
//   false      probed, not a vend: the text is exactly what it was;
//   undefined  the runtime could not probe (no require): the agent is told to ask
//              the same helper first, and which words to use if it says vend.
// Either way the script overrides the step after the run from the vend fact it
// computed (closeoutGalleryVend), so the evidence never rests on the agent's word.
const CLOSEOUT_VEND_GALLERY = 'class vend: no §14 file, no gallery deposit owed'
const galleryStepText = (o, consent) => {
  const head = '3. GALLERY DEPOSIT: per patterns/audit-artifact-deployment.md §3 — '
  if (o && o.metaChore) {
    return head + 'no §14 file exists for meta/chore (condition-5 exemption), so there is nothing to deposit: SKIPPED_PER_CANON citing the pattern §3.\n'
  }
  if (o && o.classVend === true) {
    return head + `PR #${o.pr} is CLASS VEND (canon's files, byte for byte). A vend PR holds no §14 file by design, so there is ` +
      `nothing to deposit and no Hosted-at line to cite: mark this step SKIPPED_PER_CANON with evidence "${CLOSEOUT_VEND_GALLERY}". ` +
      'Use those same words in the step-7 completion comment where it asks for the gallery URL or a pending-deposit note. ' +
      'Change nothing in the repo and touch no other repository.\n'
  }
  const vendFirst = (o && o.classVend === false) ? ''
    : `CLASS VEND FIRST: run \`bash ${CLOSEOUT_INPUTS_SH} vend --pr ${o && o.pr}\`. If its JSON says "ok":true, this PR is a canon vend, ` +
      `which holds no §14 file by design: mark this step SKIPPED_PER_CANON with evidence "${CLOSEOUT_VEND_GALLERY}", use those same words ` +
      'in the step-7 completion comment in place of a gallery URL or pending-deposit note, and skip the rest of this step. Otherwise: '
  if (!consent) {
    return head + vendFirst +
      'DO NOT DEPOSIT. Gallery consent is NOT granted for this repository, so the deposit is WITHHELD BY POLICY, ' +
      'not blocked by a mechanical failure. The standing decision is DECISIONS.md 2026-08-25 (PR #186, decision 4): ' +
      'a declared per-fork opt-in marker, default OFF, PLUS disclosure at install — "Retry when the opt-in ships", ' +
      'and its closing sentence extends the hold to canon as well as forks. ' +
      'The merged §14 record already says so: prep rendered its **Hosted at** line as ' +
      '"pending deposit — gallery consent not declared (' + GALLERY_CONSENT_MARKER + ' absent)". Change NOTHING in the ' +
      'repo — this run writes no repo file. Mark this step DEVIATION_LOGGED with evidence "withheld by policy — standing ' +
      'hold, recorded in the merged §14 Hosted-at line". It is NOT queued to the carry: a standing hold is not a finding. ' +
      'Do NOT clone, stage, commit or push to the gallery repo, and do NOT describe the blocker as a permission or ' +
      'tooling failure — misnaming a policy hold as a mechanical one is what produced OBS-157. ' +
      'The deposit becomes available when ' + GALLERY_CONSENT_MARKER + ' declares it, never before.\n'
  }
  return head + vendFirst +
    `deposit the MERGED §14 file for PR #${o.pr} into the central gallery repo (LiquidTeams/liquid-artifacts) at ` +
    `artifacts/audits/<project>/pr${o.pr}/<same-filename>.md with frontmatter per the gallery README ` +
    `(title, project, parent = "PR #${o.pr}", type = "§14 self-merge record", date, source_repo, source_path), ` +
    'then commit + push the gallery main. Take the file EXACTLY as it merged (`git fetch origin`, then ' +
    '`git show origin/main:<its path>`): prep rendered it complete, with this hosted URL already in its ' +
    '**Hosted at** line and its merge facts held by reference to GitHub (LC-9: NO post-deposit patch-back — the file ' +
    'is complete before it is deposited, so the hosted copy is never stale), so DEPOSIT IT AS-IS. **ASYNC (#139): the hosted URL is DETERMINISTIC from the path ' +
    'per §2 (`<gallery>/audits/<project>/pr' + o.pr + '/<artifact>-<date>/`) — do NOT poll or wait for the ' +
    'Vercel deploy** (the build finishes on its own, out of the critical path). Carry the URL into the step-7 PM comment. ' +
    'Push approval per DOCTRINE §2: the declared solo-dev session covers this push. Evidence = the gallery commit SHA ' +
    '+ the computed URL (NOT a live 200-check of the deployed page — the push succeeding is the evidence). ' +
    'If the PUSH is BLOCKED (gallery unreachable, push fails, approval unavailable): the §14 markdown is NEVER gated on ' +
    'the deploy, and this run writes no repo file — change NOTHING in this repo and mark this step DEVIATION_LOGGED ' +
    'with the blocker as evidence. The script QUEUES it to the carry as a post-merge finding, for the next PR\'s prep ' +
    'to resolve (retry the deposit) or park. Never a silent skip.\n'
}

// POST MODE ONLY (2026-09-26): galleryStepText above now runs only after merge.
// The close-out rides IN the work PR, so the §14 record is MERGED and complete by
// the time the deposit runs, and its **Hosted at** line was decided at prep —
// here — through the same fail-closed consent probe, so the two can never disagree
// about whether this repository publishes. The old step-3 text told the agent to
// patch that line and append an observation AFTER merge, which could only land in
// a standalone docs PR: the thing the rule abolished.
const closeoutPrepHostedAt = (o, markerPath) =>
  (o && o.metaChore) ? ''
  : (o && o.noPr)
    ? '**Hosted at:** pending — this record was written before its PR existed (no-PR prep, #602), so its gallery path, which names the PR number, is computed at post from the merged PR'
  : galleryConsentGranted(readGalleryConsent(markerPath))
    // A TEMPLATE THE AGENT FILLS, flagged as such (codex r3 advisory): the lines around
    // it are written verbatim, and a verbatim copy of this one would commit angle
    // brackets to the merged record — a permanently wrong hosted URL, LC-9's failure.
    ? `**Hosted at:** FILL IN, do not copy — compute the URL from the §2 path, <gallery>/audits/<project>/pr${o.pr}/<artifact>-<date>/, and write it with every <…> part replaced (it is deterministic; the deposit itself runs after merge, from the merged file)`
    : `**Hosted at:** pending deposit — gallery consent not declared (${GALLERY_CONSENT_MARKER} absent). Withheld by policy (DECISIONS.md 2026-08-25), not blocked mechanically`

// Inside the PURE region on purpose: it takes an injectable path, so the slice
// drives it against real fixture files (granting / wrong-text / empty / absent /
// a directory) instead of asserting its existence by grep. The first cut left it
// outside, where the slice could not see it — its catch arm could be inverted to
// fail OPEN with the suite fully green. `require('fs')` in a region called PURE is
// a deliberate, narrow exception: the function is still runnable in isolation and
// total (every failure path returns the same not-granted shape), which is the
// property the region actually exists to preserve.
const readGalleryConsent = (markerPath) => {
  try {
    const raw = require('fs').readFileSync(markerPath || GALLERY_CONSENT_MARKER, 'utf8')
    return { exists: true, firstLine: (raw.split('\n')[0] || '') }
  } catch (_) {
    return { exists: false, firstLine: '' }
  }
}

// ── THE WIRING IS A FUNCTION, NOT A LINE (OBS-157, round-3 fix) ─────────────
// Rounds 1 and 2 pinned the wire with source-text greps. Round 3 evaded it in one
// token: `grep -qF` is a SUBSTRING match, so appending `|| true` to the wiring
// line still contains the pinned string, and the gate was hard-disabled with the
// suite fully green. That is the same escalation the model-tiering pins went
// through — rounds hiding behind POSITION, then behind SPELLING — and the answer
// there is the answer here: stop asking a question the source can rephrase.
//
// So the read, the predicate and the composition collapse into ONE pure function
// taking a PATH. A fixture file drives it end to end, so no spelling of the wire
// can pass: there is no wire left to spell. What remains for grep is a single
// global question — does anything OUTSIDE this region touch the parts directly? —
// which has no position to hide behind.
const galleryStepFor = (o, markerPath) =>
  galleryStepText(o, galleryConsentGranted(readGalleryConsent(markerPath)))

// THE GALLERY STEP ON A VEND PR, COMPUTED (4.6, #953). When the review gate itself
// settled on "none (class vend)" from an affirmed vend fact, step 3 is
// SKIPPED_PER_CANON with the vend words and the fact's own evidence line, whatever
// the agent reported. Null for every other PR: the step stays as it was judged.
const closeoutGalleryVend = (gate, vend) =>
  (vend && typeof vend === 'object' && vend.ok === true && typeof vend.evidence === 'string' &&
   gate && typeof gate === 'object' && gate.required === 'none (class vend)')
    ? { status: 'SKIPPED_PER_CANON', evidence: `${CLOSEOUT_VEND_GALLERY} (${vend.evidence})` }
    : null

// The close-out's own nextSteps text, same treatment. A consent-WITHHELD deviation
// reported as "pending retry" is precisely what produced OBS-157: the next session
// reads "retry when unblocked", finds nothing mechanically blocking it, deposits.
// A policy hold has no unblock condition a session can satisfy on its own.
// The consent FACT for the body's own decisions (whether a gallery deviation is a
// queued finding). The body may not touch the consent parts directly (OBS-157 pins),
// so it asks through this, which uses the same fail-closed probe as the deposit text.
const closeoutGalleryConsented = (markerPath) => galleryConsentGranted(readGalleryConsent(markerPath))
const galleryConsentLog = (markerPath) =>
  galleryConsentGranted(readGalleryConsent(markerPath))
    ? `gallery consent: GRANTED by ${GALLERY_CONSENT_MARKER} — step 3 will deposit.`
    : `gallery consent: NOT GRANTED (${GALLERY_CONSENT_MARKER} absent or not a grant) — step 3 is WITHHELD BY POLICY and takes the DEVIATION_LOGGED path. This is the standing hold from DECISIONS.md 2026-08-25, not a failure.`

const galleryDeviationNote = (markerPath) =>
  galleryConsentGranted(readGalleryConsent(markerPath))
    ? ' A logged gallery-deposit deviation is PENDING RETRY (see deviations) — it does not block the next pickup. It is QUEUED to the carry, so the next PR\'s prep must resolve it (retry the deposit of the merged file) or park it. The merged §14 file already carries the deterministic URL, so nothing in the repo is patched.'
    : ' The gallery-deposit deviation is WITHHELD BY POLICY, not pending retry: gallery consent is not declared (' + GALLERY_CONSENT_MARKER + ' absent), per DECISIONS.md 2026-08-25. Do NOT retry it, and do not treat the absence as a mechanical blocker to work around — it becomes depositable only when the opt-in ships and the marker declares it.'

// The nextSteps assembly, in the pure region for the same reason as the rest:
// left in the body it could be DEAD-ARMED (`false ? galleryDeviationNote() : ''`)
// with every pin green and no case observing it — a deviation that stops
// announcing itself, which is the silent-skip shape this executor exists to
// prevent. Round-4 mutation testing found that gap after the artifact pin
// closed the louder one. Driven by fixtures below, so suppression is visible.
//
// TWO MODES (2026-09-26). prep ends by PUSHING its commit and only THEN running the
// final review round — a record committed after the verdict moves the head and
// stales it (targetSHA ≠ head). post writes no repo file, so there is no close-out
// commit to push; its complete path clears the ratchet.
//
// THE LAST STEP IS THE ARCHIVE HANDSHAKE (2026-10-01, LCX 1.7y; conductor-mesh §9.1).
// This text used to open "Clear to pull the next subitem", which is wrong for a chip:
// refill belongs to the conductor. And with the app's auto-archive ON, children were
// archived at merge, before this ran. The complete path now ends with the one message
// that lets the conductor archive the session after checking it, so the instruction
// that ends a chip is in the output the chip reads last. It closes the complete-path text,
// after the gallery note, outside any conditional, so no deviation branch can drop it
// (the body may still append a queue note). The PRUNE sentence above it excludes the
// session's own worktree, which would otherwise be torn down before the handshake is
// sent (codex r1 on #502). next-post-handshake pins both; next-prep-no-
// handshake and next-blocked-no-handshake pin that no other path says it.
const CLOSEOUT_ARCHIVE_HANDSHAKE =
  ' LAST STEP: post this verdict as a PR comment (gh pr comment <PR> --body-file <file>) whose first line is exactly "CLOSE-OUT COMPLETE — #<PR> <merge SHA>", the full 40-character merge commit; posting it is what clears the ratchet. Then, if this session ' +
  'has a conductor, send it exactly "READY-TO-ARCHIVE #<PR> <merge SHA> close-out: <URL of that comment>" and STOP. Never archive ' +
  'this session yourself. The conductor checks the merge, the comment and that you are idle, and then archives it. With no ' +
  'conductor, tell the human the session is ready to archive.'
const closeoutNextSteps = (failedLen, missingLen, deviationsLen, markerPath, mode) =>
  (failedLen || missingLen)
    ? (mode === 'prep'
        ? 'Prep is NOT complete — do NOT request the final review yet. Resolve the failed/unreported steps above and re-run prep; a verdict taken over a head without these records would have to be retaken the moment they land.'
        : 'Do NOT start the next subitem until the failed/unreported steps above are resolved — this gap is exactly where the field-test misses lived. Do NOT send READY-TO-ARCHIVE: an INCOMPLETE close-out is not an ending (conductor-mesh §9.1). Post NO comment whose first line reads "CLOSE-OUT COMPLETE": that line is what clears the merge-gate ratchet (#780), and this close-out is not complete.')
    : mode === 'prep'
    ? 'Prep COMPLETE. The prep commit stays LOCAL for now (#768, Charles 2026-11-27): run the final review round on this head, so the verdict covers these records, and push the prep commit together with the reviewed head once /codex-review is clean (the full round plus any fix-only check). A head is never pushed unreviewed. Commit NOTHING to this PR after the verdict: a later commit moves the head and the merge gate rejects the verdict as stale (targetSHA ≠ head). If a review round forces a fix, land the fix and any §14 update together, re-run prep if the records changed, and take a FRESH review. After merge, run close-out in mode "post".'
    : 'Close-out COMPLETE. There is no close-out commit to push: post writes no repo file, because the records merged inside the work PR. Run NO clear command for the merge-gate ratchet (#780): the CLOSE-OUT COMPLETE comment of the LAST STEP below is what clears it — the admin-merge-gate hook reads that comment back from GitHub after your gh comment command and removes this PR\'s marker itself. Then confirm with the read-only bash .claude/hooks/closeout-marker.sh show; if this PR is still listed, say so in your report and leave the marker alone (a human decides), never rm it or run clear. Remove any same-day .claude/ci-waiver whose merge just landed (a lingering waiver weakens the CI gate of the next merge — waivers are per-merge, not per-day). PRUNE the just-merged worktree(s) — but NOT your own: a chip leaves its worktree standing and its conductor prunes it after archiving (conductor-mesh §9.1). Prune only from OUTSIDE the worktree being removed, per solo-dev-mode §"Merge discipline" (test PR STATE not ancestry, git worktree remove, no --force); a stale worktree per merged PR makes git worktree list useless for orientation. At parent close, generate outputs/process-compliance-matrix.md over all PRs in the run.'
      + (deviationsLen ? galleryDeviationNote(markerPath) : '')
      + CLOSEOUT_ARCHIVE_HANDSHAKE

// STEP 0 — NAME THE TARGET BRANCH BEFORE WRITING ANYTHING (#303).
//
// This executor commits its artifacts to whatever branch the checkout happens to
// be on, and never says which. Across five merges in one session that was
// `fix/238-dependency-manifest` — an unrelated, unreviewed feature PR — so the
// §14 records, DECISIONS entries, observations and HANDOFF for four PRs became
// hostage to that PR's fate: closing it rather than merging would have destroyed
// the whole process record. Three of the four commits were also unpushed.
//
// Nothing chose that. In a repo running seven-plus worktrees, "the current
// branch" is a residue of whatever was last worked on, not a decision. The fix is
// not cleverness about picking a branch — it is refusing to inherit one silently.
// Same shape as the declared-mode marker: state it, or do not proceed.
//
// In the PURE region because round 4 established that text left in the body can be
// dead-armed with every pin green. Fixture-driven, so suppression is visible.
//
// TARGET NAMED BY THE CALLER (2026-09-26, liquid-acre-wallet #1203). The guard
// above refuses a WRONG branch but gave the caller no way to name the RIGHT one,
// and workflow executors load from the main checkout — so the session cwd is often
// not where the close-out belongs at all. With `targetWorktree` / `targetBranch`
// the guard names the place and INSTRUCTS the agent to run every git/file operation
// there. It is INSTRUCTED + PRE-VERIFIED, NOT pinned and NOT post-verified: agent()
// has no working-directory option, and the SCRIPT checks the target's branch, worktree
// root and repository BEFORE the agent runs (closeoutTargetCheck), rather than letting
// the branch be inherited. Where the files actually land is not re-checked after the
// run. A post-run check was tried in #435 and removed: it keyed on what THIS run
// changed, so a retried close-out, whose files were already written, could never
// complete. That is defect A again. A state-based redesign is tracked in #440.
// With neither arg, the text below is byte-identical to before.
const closeoutHasTarget = (o) => !!(o && (o.targetWorktree || o.targetBranch))
const closeoutGitDisplay = (o) => (o && o.targetWorktree) ? `git -C ${JSON.stringify(o.targetWorktree)}` : 'git'
// The argv the script's own probes hand to git — an ARRAY, never a shell string,
// so a path with spaces (every Windows checkout under "Lettuce Build") needs no quoting.
const closeoutGitArgs = (o, ...rest) => (o && o.targetWorktree) ? ['-C', o.targetWorktree, ...rest] : rest
// MODE-AWARE (2026-09-26). The close-out rides IN the work PR, so the two modes
// need opposite step-0 answers. PREP writes, and the only right place is the work
// PR's own head branch, which the SCRIPT verifies before any agent exists
// (closeoutPrepPrCheck). The legacy guard below would refuse that branch for
// "having an open PR", which in prep is the whole point. POST writes nothing to
// the repo at all. The legacy text survives only for an un-normalized caller with
// no mode; normalizeCloseoutArgs always sets one.
const closeoutBranchGuard = (pr, o) =>
  (o && o.mode === 'post') ? closeoutPostGuard(pr)
  : (o && o.mode === 'prep') ? closeoutPrepGuard(pr, o)
  : closeoutHasTarget(o) ? closeoutTargetGuard(pr, o) :
  '\n0. TARGET BRANCH — resolve and STATE it before writing any file, and carry it in the run report.\n' +
  '   Run `git rev-parse --abbrev-ref HEAD`. That branch is where every artifact below will land.\n' +
  '   REFUSE to proceed, and report BLOCKED naming the branch, if ANY of these hold:\n' +
  '     · it is `main` or `master` — the close-out is a PR, never a direct commit to the trunk;\n' +
  '     · it has an OPEN pull request whose subject is not this close-out (check with `gh pr list --head <branch>`).\n' +
  `       A close-out for PR #${pr} committed onto someone else's open feature PR makes this record\n` +
  '       hostage to that PR being merged rather than closed, and contaminates its diff.\n' +
  '   If refused, the operator creates a branch off main for the close-out and re-runs. Do NOT switch\n' +
  '   branches yourself: the checkout may carry uncommitted work that is not yours.\n' +
  '   If it passes, say so — "target branch: <name>, no conflicting open PR" — and continue.\n'

const closeoutPostGuard = (pr) =>
  '\n0. WRITE NOTHING TO THIS REPOSITORY. This is the POST-MERGE half of the close-out for PR #' + pr + '.\n' +
  '   Its records (§14, DECISIONS, observations) merged INSIDE that PR — prep committed them before its final review —\n' +
  '   and the HANDOFF refresh rides in the NEXT PR\'s prep. So do not create, edit, stage or commit any file in any\n' +
  '   checkout of this repository, and do not open a PR: a post-merge docs PR is exactly what the 2026-09-26 rule\n' +
  '   abolished. This run\'s only writes are the gallery repo (step 3, only when consented) and the PM tool (step 7).\n' +
  '   The SCRIPT verifies the artifacts (step 2) and writes the carry queue (step 8) itself, before and after you.\n'

// How prep text names the PR: its number, or — before it exists — the branch it will open from.
const closeoutPrRef = (o) => (o && o.noPr) ? `the PR to be opened from \`${o.head || '<the checked-out branch>'}\`` : `PR #${o && o.pr}`
const closeoutPrepGuard = (pr, o) => {
  if (o && o.noPr) {
    const git = closeoutGitDisplay(o)
    return '\n0. TARGET — a NO-PR PREP (#602): this branch has no PR yet. Prep writes on the checked-out branch, so the PR can\n' +
      '   later open on the head prep leaves, with no new prep commit. BEFORE writing anything, run\n' +
      `     ${closeoutInputsCmd('prep', o)} --check\n` +
      '   It validates the base and the head (read-only). If it exits non-zero, report BLOCKED with what it printed and stop.\n' +
      `   Then run \`${git} rev-parse --short=7 HEAD\` and keep the 7 hex characters as <pre7> — the head BEFORE prep\n` +
      '   writes; the §14 file is named by it.\n' +
      (o.targetWorktree
        ? `   EVERY git command runs as \`${git} …\`, and EVERY repo path below is RELATIVE TO ${o.targetWorktree}.\n`
        : '') +
      '   Do NOT switch or create branches, do NOT push, and do NOT open the PR: the caller opens it on the head you leave.\n' +
      '   COMMIT everything below as ONE commit at the end.\n'
  }
  const git = closeoutGitDisplay(o)
  return '\n0. TARGET — PREP writes ON the work PR\'s own head branch, and nowhere else.\n' +
    `   The script already verified, before you started, that ${o && o.targetWorktree ? 'the target worktree' : 'this checkout'} is on the head\n` +
    `   branch of OPEN PR #${pr} (see DERIVED FACTS). Re-run \`${git} rev-parse --abbrev-ref HEAD\` before writing; if it no\n` +
    '   longer names that branch, report BLOCKED with what it printed and stop.\n' +
    (o && o.targetWorktree
      ? `   EVERY git command runs as \`${git} …\`, and EVERY repo path below is RELATIVE TO ${o.targetWorktree} — never your\n` +
        '   own working directory: workflow executors load from the main checkout.\n'
      : '') +
    '   Do NOT switch or create branches, and do NOT push: the operator pushes the prep commit and only THEN takes the\n' +
    '   final review, so the verdict covers these records. COMMIT everything below as ONE commit at the end.\n'
}

const closeoutTargetGuard = (pr, o) => {
  const git = closeoutGitDisplay(o)
  const wt = o.targetWorktree
  const br = o.targetBranch
  return '\n0. TARGET — the caller NAMED where this close-out belongs. Verify it before writing any file, and carry it in the run report.\n' +
    (wt ? `   target worktree: ${wt}\n` : '') +
    (br ? `   target branch:   ${br}\n` : '') +
    `   Run \`${git} rev-parse --abbrev-ref HEAD\`. ` +
    (br ? `It MUST print exactly \`${br}\`; the script already checked this before you started (DERIVED FACTS below),\n` +
          '   and if it now prints anything else — or the command fails — report BLOCKED naming what it printed, and stop.\n'
        : 'That branch is where every artifact below will land.\n') +
    '   REFUSE to proceed, and report BLOCKED naming the branch, if ANY of these hold:\n' +
    '     · it is `main` or `master` — the close-out is a PR, never a direct commit to the trunk;\n' +
    '     · it has an OPEN pull request whose subject is not this close-out (check with `gh pr list --head <branch>`).\n' +
    `       A close-out for PR #${pr} committed onto someone else's open feature PR makes this record\n` +
    '       hostage to that PR being merged rather than closed, and contaminates its diff.\n' +
    (wt ? `   EVERY git command in this sequence runs as \`${git} …\`, and EVERY repo path named below\n` +
          `   (docs/audits/…, docs/orchestration/…) is RELATIVE TO ${wt} — read and write it at its absolute\n` +
          '   path under that worktree, never under your own working directory. Your cwd is NOT this close-out\'s\n' +
          '   home: workflow executors load from the main checkout.\n'
        : '') +
    '   Do NOT switch branches (no checkout, no switch) and do NOT create one: if the target is wrong, the\n' +
    '   operator fixes it and re-runs. The checkout may carry uncommitted work that is not yours.\n' +
    `   If it passes, say so — "target: ${wt ? wt + ' @ ' : ''}<branch>, no conflicting open PR" — and continue.\n`
}

// The deterministic half of the target check, run by the SCRIPT before any agent
// exists: an instruction to verify, followed by trusting the agent's report, is
// the instrument #324 retired from step 1. `probe` is the result of
// `git [-C <worktree>] rev-parse --abbrev-ref HEAD` ({ ok, out }).
// No target named ⇒ ok, and nothing is checked (today's behaviour).
//
// WHICH directory, not just which branch (#435 review). `git -C <dir> rev-parse`
// succeeds from ANY directory inside a worktree, and from a DIFFERENT repository
// that happens to have a same-named branch — so a branch match alone would send
// the close-out's files to <worktree>/some/subdir/docs/… or into another repo. When
// a worktree is named, `ident` must also show it IS the worktree root
// (`--show-toplevel`) and shares this session's repository (`--git-common-dir`,
// absolute). Every probe failure fails CLOSED, same as the branch probe.
//   ident = { top, common, sessionCommon } — each a { ok, out } probe result.
//
// The comparison is decided by the PLATFORM, never by what the string looks like.
// Rounds 1-3 of #435's review each found a path shape the previous rule misread —
// a drive-letter heuristic missed UNC, and the UNC patch then case-folded POSIX
// `//srv/Repo` against `//srv/repo`, which are two directories on Linux. A shape
// rule has no end; the filesystem's own semantics do:
//   win32 — `\` and `/` are one separator, case is folded, and git.exe's `C:/…`
//           equals Git Bash's `/c/…` (drive AND UNC paths alike);
//   POSIX — exact, after only a trailing-slash strip.
// Dot segments are not resolved here; normalizeCloseoutArgs refuses them instead,
// so a non-canonical path never reaches this comparison.
//
// NOT trimmed (#435 review round 4): on POSIX `/repo/.git` and `/repo/.git ` are two
// directories. Only the line ending a command's output carries is dropped;
// normalizeCloseoutArgs refuses a caller path with surrounding whitespace.
const closeoutSamePath = (a, b, platform) => {
  const win = (platform || (typeof process !== 'undefined' && process.platform) || '') === 'win32'
  const n = (p) => {
    let s = String(p).replace(/\r?\n$/, '')
    if (win) s = s.replace(/\\/g, '/').replace(/^\/([A-Za-z])(\/|$)/, '$1:$2').toLowerCase()
    return s.length > 1 ? s.replace(/\/+$/, '') : s
  }
  return n(a) === n(b)
}
const closeoutTargetCheck = (o, probe, ident, platform) => {
  if (!closeoutHasTarget(o)) return { ok: true, evidence: '' }
  const where = o.targetWorktree ? `worktree ${o.targetWorktree}` : 'the session checkout'
  if (!probe || probe.ok !== true || typeof probe.out !== 'string' || !probe.out.trim()) {
    return { ok: false, evidence: `could not resolve the HEAD branch of ${where} (${closeoutGitDisplay(o)} rev-parse failed — not a worktree, or unreadable). Refusing to write a close-out to a place that cannot be read.` }
  }
  if (o.targetWorktree) {
    const good = (p) => p && p.ok === true && typeof p.out === 'string' && p.out.trim()
    const i = ident || {}
    if (!good(i.top) || !good(i.common) || !good(i.sessionCommon)) {
      return { ok: false, evidence: `could not confirm that ${where} is a worktree ROOT of this session's repository (--show-toplevel / --git-common-dir probe failed). Refusing rather than guessing.` }
    }
    if (!closeoutSamePath(i.top.out, o.targetWorktree, platform)) {
      return { ok: false, evidence: `${o.targetWorktree} is not a worktree root — its worktree root is ${i.top.out.trim()}. Name the root, or every repo path would resolve under the wrong directory.` }
    }
    if (!closeoutSamePath(i.common.out, i.sessionCommon.out, platform)) {
      return { ok: false, evidence: `${where} belongs to a DIFFERENT repository (git common dir ${i.common.out.trim()}, this session's is ${i.sessionCommon.out.trim()}). A same-named branch elsewhere is not this close-out's home.` }
    }
  }
  const b = probe.out.trim()
  if (o.targetBranch && b !== o.targetBranch) {
    return { ok: false, evidence: `${where} is on \`${b}\`, not the named target branch \`${o.targetBranch}\`. Nothing was written and nothing was switched — put the target on that branch (or name the right one) and re-run.` }
  }
  if (b === 'HEAD') return { ok: false, evidence: `${where} has a DETACHED HEAD — there is no branch for the close-out to land on.` }
  if (b === 'main' || b === 'master') return { ok: false, evidence: `${where} is on \`${b}\` — the close-out is a PR, never a direct commit to the trunk.` }
  return { ok: true, evidence: `${where} is on \`${b}\`${o.targetBranch ? ' (the named target branch)' : ''}.` }
}

// DERIVED FACTS text (#324), in the pure region so the target labels are testable.
// With no target named the output is byte-identical to the pre-2026-09-26 text.
const closeoutDerivedFacts = (o, branchProbe, headProbe, remoteProbe) => {
  const git = closeoutGitDisplay(o)
  const tgt = o && o.targetWorktree
  return '\nDERIVED FACTS — these were COMPUTED before you started. Use them; do NOT re-narrate them\n' +
  'from memory, and do NOT assert anything that contradicts them without first re-running the\n' +
  'command named beside it and quoting the output.\n' +
  (tgt ? `  · target worktree: ${o.targetWorktree} (every fact below was read THERE, not from the session cwd)\n` : '') +
  `  · ${tgt ? 'target worktree branch' : 'current branch'} (${git} rev-parse --abbrev-ref HEAD): ${branchProbe.ok ? branchProbe.out : 'UNKNOWN — the command failed'}\n` +
  (o && o.targetBranch ? `  · named target branch: ${o.targetBranch} — verified equal by the script before this run started\n` : '') +
  `  · HEAD sha (${git} rev-parse HEAD): ${headProbe.ok ? headProbe.out : 'UNKNOWN — the command failed'}\n` +
  `  · is HEAD on a remote (${git} branch -r --contains HEAD): ${
      !remoteProbe.ok ? 'UNKNOWN — the command failed; treat as NOT PROVEN pushed'
      : (remoteProbe.out ? `YES — reachable from: ${remoteProbe.out.split('\n').map(s => s.trim()).filter(Boolean).join(', ')}`
                         : 'NO — no remote ref contains it; the trail is local only')}\n`
}

// THE RUN'S IDENTITY LINE. `(meta/chore, no ticket)` used to be printed for ANY
// run without a ticketId — including a real-code merge that simply had no ticket
// attached (liquid-acre-wallet #1178), which then took canon exemptions it was
// not owed. The meta/chore label now appears only when metaChore says so.
// The ticket id, as the text will print it: a number is stringified, whitespace is
// trimmed, and a BLANK id is no id — `"   "` must not read as a ticket and render
// `flip     to Done` (#435 review round 2). Anything else is no ticket.
const closeoutTicket = (o) => {
  const t = o && o.ticketId
  if (typeof t === 'number' && Number.isFinite(t)) return String(t)
  return typeof t === 'string' ? t.trim() : ''
}
const closeoutIdentity = (o) =>
  closeoutTicket(o) ? ` (ticket ${closeoutTicket(o)}, route ${o.route || 'unclassified'})`
  : o.metaChore ? ' (meta/chore, no ticket)'
  : ` (no ticket attached, route ${o.route || 'unclassified'})`

// STEP 7 (2026-09-26, liquid-acre-wallet #1142/#1147/#1152/#1171/#1178/#1182/#1183).
// It used to be ONE sentence — `flip ${ticketId} to Done` — so a ticket that
// INTENTIONALLY stays open (a parent whose other subitems are still running, a
// ticket parked for QA) could only report FAILED, the verdict could only be
// INCOMPLETE, and .claude/pending-closeout could never clear legitimately. Six
// close-outs in one fork were finished by hand or had the marker removed by hand.
// And with no ticketId and metaChore false it rendered "flip undefined to Done".
const closeoutPmStep = (o) => {
  const head = '7. PM-TOOL FLIP: '
  if (o.metaChore) {
    return head + 'meta/chore with no attached subitem — no new PM update per ticket-lifecycle.md; fold a note into a related existing subitem thread if one applies. SKIPPED_PER_CANON or DONE accordingly.\n'
  }
  const tid = closeoutTicket(o)
  if (!tid) {
    return head + 'NO TICKET ATTACHED — this run was given no ticketId, so there is no PM item to move. ' +
      'Mark this step SKIPPED_PER_CANON with evidence "no ticket attached". Do NOT search the board for a ticket ' +
      'to move: a guessed ticket is worse than none, because it moves someone else\'s work.\n'
  }
  if (o.pmTarget) {
    return head + `move ${tid} to the status ${JSON.stringify(o.pmTarget.status)} — the caller's DECLARED target. ` +
      `The ticket INTENTIONALLY stays open there: ${JSON.stringify(o.pmTarget.reason)}. ` +
      'Post the completion comment INCLUDING that reason and the step-3 computed gallery URL (or its pending-deposit note), ' +
      `then QUERY IT BACK to verify the status reads ${JSON.stringify(o.pmTarget.status)} and the comment rendered ` +
      '(a success API response is not proof). Reaching the declared status IS this step\'s success: report DONE. ' +
      'Evidence = the update id + the queried-back status + verified-rendered confirmation.\n' + closeoutPmOnce(o)
  }
  return head + `flip ${tid} to Done with the completion comment INCLUDING the step-3 computed gallery URL (or its pending-deposit note), and QUERY IT BACK to verify it rendered (a success API response is not proof). Evidence = the update id + verified-rendered confirmation.\n` + closeoutPmOnce(o)
}
// ONE UPDATE PER CLOSE-OUT, HOWEVER MANY RUNS (LCX 1.9h item 5; LAMP #148). Post is
// re-run by design — after an INCOMPLETE, or to confirm a carry append — and each
// run posted another identical Monday update. The comment now opens with a fixed
// first line, and the step looks for it before posting. The script cannot read the
// PM tool (no network in this runtime), so this is an instruction with a checkable
// key, not a computed check; the key makes a duplicate visible to anyone who looks.
const closeoutPmKey = (o) => `close-out post — PR #${o.pr}`
const closeoutPmOnce = (o) =>
  `   ONCE PER CLOSE-OUT: the completion comment's FIRST LINE is exactly "${closeoutPmKey(o)}". BEFORE posting, read the ` +
  'item\'s existing updates. If one already starts with that line, this close-out already posted it (this is a re-run): ' +
  'do NOT post another. Move the status if it is not already right, and report this step ALREADY_DONE with that update\'s id.\n'

// ── THE CLOSE-OUT RIDES IN THE WORK PR (2026-09-26, LCX 1.7o) ────────────────
// Authoritative statement: patterns/solo-dev-mode.md §"Merge discipline". Source:
// Liquid Manzana #109/#112/#114/#116, and here #395/#407/#428 — a docs PR after
// nearly every merge, each taking the one-open-PR lane and mostly restating what
// GitHub and the PM tool already hold, and each one pushed AFTER the verdict,
// which moved the head and staled it. Four rules, and the pieces below enforce them:
//   1. prep commits this PR's §14 / DECISIONS / observations BEFORE the final review;
//   2. merge facts are a POINTER to GitHub, never a value or an "at merge" placeholder;
//   3. genuine post-merge findings are QUEUED (the carry) and the next PR's prep must
//      resolve or park each one (DOCTRINE §17), together with the HANDOFF refresh;
//   4. no standalone close-out PR.

// The step lists, one per mode. A step missing from the run report makes the
// verdict INCOMPLETE, so these are what "how many steps the close-out has" means
// (scripts/check-canon-claims.ts derives the counts from these two literals).
const CLOSEOUT_PREP_STEPS = ['CARRY', '§14', 'DECISIONS', 'OBSERVATIONS', 'HANDOFF']
const CLOSEOUT_POST_STEPS = ['REVIEW COMMENT', 'ARTIFACTS', 'GALLERY', 'PM-TOOL', 'QUEUE']
const closeoutRequiredSteps = (mode) => (mode === 'prep' ? CLOSEOUT_PREP_STEPS : CLOSEOUT_POST_STEPS).slice()

// THE CARRY. `<git-common-dir>/lettuce/closeout-carry` — the repo-level state
// directory every worktree of a clone shares (the same one #444's ratchet uses), so
// a finding queued from one worktree is seen by prep in any other. One JSON object
// per line: { id, pr, date, finding }.
//
// APPEND-ONLY, AND "FILED" IS STATE ON THE BASE BRANCH, NOT A FLAG IN THE FILE.
// The workflow runtime has no `require` (OBS-254, #375), so in production the SCRIPT
// cannot read or write this file at all. A design that needed the script to clear or
// claim entries would work only in tests — the OBS-286 shape. So nothing is ever
// deleted or rewritten: prep files a finding by committing a line that starts with
// `CARRIED <id>` to the observations log, and a finding is pending exactly while no
// such line exists on the base branch. A PR that closes unmerged therefore un-files
// its findings by construction. The only write is an APPEND of new findings, which
// post hands back for the calling session to make when the runtime cannot.
// The local file lives on one machine, so the PM completion comment carries a
// durable copy of the findings known BEFORE the flip (caller-supplied ones, such as a
// failed deploy). The ones code computes after the run (a missing verdict or record)
// exist only in the run report and the append, which the caller files — a stated limit.
const CLOSEOUT_CARRY_NAME = 'closeout-carry'
const closeoutCarryPath = (commonDir) => {
  const c = typeof commonDir === 'string' ? commonDir.replace(/(\r?\n)+$/, '') : ''
  return c ? c.replace(/[\\/]+$/, '') + '/lettuce/' + CLOSEOUT_CARRY_NAME : ''
}
// FAIL-CLOSED READ. An absent file is an empty queue; any OTHER read failure is
// "could not see the queue", which must not read as "nothing queued" — prep would
// then pass with findings still waiting. With no `require` it is always the latter.
const readCarry = (path) => {
  if (!path) return { read: false, text: null, error: 'the carry path could not be resolved (git common dir unknown)' }
  try {
    return { read: true, text: require('fs').readFileSync(path, 'utf8') }
  } catch (e) {
    return (e && e.code === 'ENOENT') ? { read: true, text: null }
      : { read: false, text: null, error: String((e && e.message) || e) }
  }
}
// A malformed line REFUSES the whole file rather than being skipped: a skipped line
// is a queued finding that silently stopped being required. An IDENTICAL repeated
// line is folded (an append re-run); the same id with different content refuses.
const parseCarry = (text) => {
  if (text === null || text === undefined) return { ok: true, entries: [] }
  if (typeof text !== 'string') return { ok: false, entries: [], error: 'the carry is not text' }
  const entries = []
  const seen = new Map()
  const lines = text.split('\n').map((l) => l.replace(/\r$/, '')).filter((l) => l.trim())
  for (let i = 0; i < lines.length; i++) {
    let e
    try { e = JSON.parse(lines[i]) } catch (_) { return { ok: false, entries: [], error: `line ${i + 1} is not JSON` } }
    const bad = !e || typeof e !== 'object' || Array.isArray(e) ||
      typeof e.id !== 'string' || !/^C\d+-\d+$/.test(e.id) || typeof e.finding !== 'string' || !e.finding.trim() ||
      !Number.isInteger(e.pr)
    if (bad) return { ok: false, entries: [], error: `line ${i + 1} is not a carry entry { id: "C<pr>-<n>", pr, date, finding }` }
    // The id NAMES its PR; one that claims another PR misattributes the finding and
    // corrupts id allocation for both.
    if (!e.id.startsWith(`C${e.pr}-`)) return { ok: false, entries: [], error: `line ${i + 1} has id ${JSON.stringify(e.id)} but pr ${e.pr}` }
    const canon = JSON.stringify([e.id, e.pr, e.finding])
    if (seen.has(e.id)) {
      if (seen.get(e.id) === canon) continue
      return { ok: false, entries: [], error: `line ${i + 1} reuses id ${JSON.stringify(e.id)} for a different finding` }
    }
    seen.set(e.id, canon)
    entries.push(e)
  }
  return { ok: true, entries }
}
const serializeCarry = (entries) => entries.map((e) => JSON.stringify(e)).join('\n') + (entries.length ? '\n' : '')
// The ids a branch has FILED: a `CARRIED <id>` line at the start of a line in its
// observations log. Anchored, so a sentence that merely mentions an id files nothing.
// STRICT FORM (codex r3, #451): the id alone would let `CARRIED C77-1 garbage` — or a
// line with no outcome — count as filed, and once on the base it drops the finding
// from every later prep. A line files a finding only in the full form the prompt
// prescribes, and the result maps id → the OUTCOME it recorded, so prep can check it
// against the outcome the caller supplied.
//
// ONE GRAMMAR, TWO COPIES, PINNED (LCX 1.9r). closeout-inputs.sh 2.0 DRAINS the queue on
// this grammar, so its bash copy and this one must agree to the byte: a looser bash copy
// deletes a finding JS would still call unfiled. Both are line-bounded and use [ \t] as
// their only whitespace (the 3.0 regex's \s crossed a newline, and its .*? started after
// "): " only by accident of the literal). The id's PR must be the "(from PR #P)" PR. The
// LEFTMOST separator gives the outcome; of several lines for one id, the LAST wins. The
// parity corpus in closeout-inputs.test.sh runs both copies on the same text.
const CARRIED_HEAD = /^CARRIED (C(\d+)-\d+) \(from PR #(\d+)\): ([\s\S]*)$/
const CARRIED_TAIL = /^[\s\S]*?[^ \t][ \t]+(?:—|-)[ \t]+(RESOLVED|PARKED): [^ \t]/
const carriedIds = (obsLogText) => {
  const m = new Map()
  for (const raw of String(obsLogText || '').split('\n')) {
    const h = CARRIED_HEAD.exec(raw.replace(/\r$/, ''))
    if (!h || h[2] !== h[3]) continue
    const t = CARRIED_TAIL.exec(h[4])
    if (t) m.set(h[1], t[1])
  }
  return m
}
// The v2 bundle's [id, outcome] pairs → the same Map. A malformed pair is dropped, so
// it can only make an id look UNFILED (the fail-closed direction).
const carriedPairsMap = (pairs) => new Map((Array.isArray(pairs) ? pairs : [])
  .filter((x) => Array.isArray(x) && x.length === 2 && /^C\d+-\d+$/.test(String(x[0])) && (x[1] === 'RESOLVED' || x[1] === 'PARKED'))
  .map((x) => [x[0], x[1]]))
// What THIS prep must file: every queued entry not yet filed on the base branch.
const carryPending = (entries, filedOnBase) => (entries || []).filter((e) => !(filedOnBase && filedOnBase.has(e.id)))
// filedOnBase (LCX 1.9r): an id the caller files that is ALREADY CARRIED on the base is
// done, not a typo — the queue drains, so a caller relaying an older carryFiled names ids
// that are no longer queued. It is reported ALREADY_DONE. One neither pending nor on the
// base still refuses: a mistyped id files nothing.
const carryPrepCheck = (pending, carryFiled, filedOnBase) => {
  const filed = new Map((carryFiled || []).map((c) => [c.id, c]))
  const pendingIds = new Set((pending || []).map((e) => e.id))
  const unfiled = (pending || []).filter((e) => !filed.has(e.id))
  const onBase = [...filed.keys()].filter((id) => !pendingIds.has(id) && filedOnBase && filedOnBase.has(id))
  const unknown = [...filed.keys()].filter((id) => !pendingIds.has(id) && !onBase.includes(id))
  if (unfiled.length) {
    return { ok: false, evidence: `${unfiled.length} queued post-merge finding(s) are not filed by this prep: ` +
      unfiled.map((e) => `${e.id} (from PR #${e.pr}: ${e.finding})`).join('; ') +
      '. DOCTRINE §17: pass carryFiled with outcome "resolved" (fixed in this PR) or "parked" (surfaced to the human, ' +
      'with who holds it) for each. Riding along is neither, so prep refuses.' }
  }
  if (unknown.length) {
    return { ok: false, evidence: `carryFiled names ${unknown.map((u) => JSON.stringify(u)).join(', ')}, which is not a queued ` +
      'finding this PR can file. A mistyped id files nothing, so prep refuses rather than report it filed.' }
  }
  const already = onBase.length ? `${onBase.length} already CARRIED on the base (ALREADY_DONE): ${onBase.join(', ')}` : ''
  return { ok: true, alreadyDone: !pending.length && onBase.length > 0, evidence: pending.length
    ? `${pending.length} queued finding(s) filed: ` + pending.map((e) => `${e.id} ${filed.get(e.id).outcome}`).join(', ') + (already ? `; ${already}` : '')
    : (already || 'no queued post-merge findings') }
}
// POST: this merge's own findings, as NEW entries with fresh ids. Nothing is removed —
// see the append-only note above.
// THE HIGH-WATER (LCX 1.9r). The queue now DRAINS, so it no longer holds every id this
// PR was ever given. `history` = { ids, findings } from the post bundle: the ids seen in
// the queue, the drain log and the CARRIED lines on the default branch, and the texts of
// this PR's drained entries. Without it a post re-run after a drain re-allocates
// C<pr>-1, which the log already marks CARRIED — so the next drain deletes the NEW
// finding unfiled. Ids are allocated above every id in either set; a text already seen
// is not queued again.
const carryNewEntries = (entries, pr, findings, date, history) => {
  const h = history || {}
  const ids = new Set([...(entries || []).map((e) => e.id), ...(h.ids || [])])
  const added = []
  let n = 0
  for (const id of ids) { const m = new RegExp(`^C${pr}-(\\d+)$`).exec(id); if (m && Number(m[1]) > n) n = Number(m[1]) }
  // RE-RUN SAFE: a finding this PR already queued (same text) is not queued twice —
  // otherwise a post re-run after a successful append files every incident again.
  // A bundle-read entry has no text (finding: null); its text is in history.findings.
  const already = new Set([...(entries || []).filter((e) => e.pr === pr && typeof e.finding === 'string').map((e) => e.finding), ...(h.findings || [])])
  for (const f of (findings || [])) {
    if (already.has(String(f))) continue
    already.add(String(f))
    let id
    do { n++; id = `C${pr}-${n}` } while (ids.has(id))
    ids.add(id)
    added.push({ id, pr, date: date || '', finding: String(f) })
  }
  return added
}

// POST STEP 2 — THE ARTIFACTS LANDED. Judged here from GitHub's own file list for
// the MERGED PR — probed by the script where the runtime can, otherwise TRANSCRIBED
// verbatim by the agent (closeoutJudgeEvidence) — never taken from a status field: CLOSE-OUT COMPLETE now means the
// records were IN the merged PR, so that is what is read. State-based, so a re-run
// reaches the same answer. A missing record does not BLOCK — the merge has
// happened and there is no PR left to put it in — it becomes a queued finding the
// next PR's prep must file (rule 3), and the step reports QUEUED.
const CLOSEOUT_NONE_LINE = /^[ \t>*_-]*close-out:\s*no decisions or observations\b/im
// The TRUE line when the records exist but live elsewhere (LCX 1.9h, #477 item 2).
// Either line satisfies "the records are accounted for"; only one of them is true.
// The FULL grammar closeoutRecordLine writes, both fields non-empty: a bare
// "…filed elsewhere" line says nothing about WHERE, so it accounts for nothing
// (codex r1 on #577: the prefix-only form let "— x" pass).
const CLOSEOUT_FILED_LINE = /^[ \t>*_-]*close-out:\s*decisions and observations filed elsewhere\s+—\s+decisions:\s*\S[^;\n]*;\s*observations:\s*\S/im
const closeoutRecordAccounted = (body) => CLOSEOUT_NONE_LINE.test(body || '') || CLOSEOUT_FILED_LINE.test(body || '')
// The PR-body line prep owes, from what the caller passed: '' when entries will be
// appended (the records file in the diff is the record), the "no …" line only when
// BOTH are empty arrays, and the filed-elsewhere line, naming where, otherwise.
const closeoutRecordLine = (o) => {
  const fe = (v) => (v && !Array.isArray(v) && typeof v === 'object' && typeof v.filedElsewhere === 'string') ? v.filedElsewhere.trim() : ''
  const empty = (v) => Array.isArray(v) && v.length === 0
  const d = o && o.decisions, ob = o && o.observations
  if (empty(d) && empty(ob)) return 'Close-out: no decisions or observations'
  if ((empty(d) || fe(d)) && (empty(ob) || fe(ob)) && (fe(d) || fe(ob))) {
    return `Close-out: decisions and observations filed elsewhere — decisions: ${fe(d) || 'none'}; observations: ${fe(ob) || 'none'}`
  }
  return ''
}
const closeoutAuditPath = (pr) => new RegExp(`^docs/audits/(?:[^/]*[-_])?pr${pr}\\.md$`)
// A NO-PR PREP NAMES ITS §14 FILE BY THE HEAD (LCX 1.9r, #602): the PR number does not
// exist yet. `…-<YYYY-MM-DD>-<slug(head)>-<7 hex>.md`, the hex being the head before
// prep wrote. Accepted ONLY from the merged PR's own file list (post) or the branch's
// own diff (prep), so a collision with another branch's file is harmless.
const closeoutAuditMatch = (pr, head) => (f) =>
  (pr != null && closeoutAuditPath(pr).test(f)) ||
  (!!head && new RegExp(`^docs/audits/(?:[^/]*[-_])?\\d{4}-\\d{2}-\\d{2}-${closeoutReEscape(closeoutSlug(head))}-[0-9a-f]{7}\\.md$`).test(f))
// The PR named as holding the records must name the work PR as a reference of its own:
// `#77` not preceded by '#', '/', or a word character (so `##77`, `C#77`, `org/repo#77`
// do not count) and not followed by a digit (`#770`). closeout-inputs.sh's jq holds the same rule.
const closeoutMentionsPr = (text, pr) => new RegExp(`(^|[^#/A-Za-z0-9_])#${Number(pr)}(?![0-9])`).test(String(text || ''))
const CLOSEOUT_ISO = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}/
const closeoutArtifactCheck = (i) => {
  const x = i || {}
  if (x.ok !== true || !Array.isArray(x.files)) {
    return { status: 'FAILED', findings: [],
      evidence: `could not read PR #${x.pr}'s state and file list from GitHub, so whether its records landed is UNVERIFIED. Refusing to certify it.` }
  }
  if (x.state !== 'MERGED') {
    return { status: 'FAILED', findings: [],
      evidence: `PR #${x.pr} is ${x.state || 'in an unknown state'}, not MERGED. Post runs after the merge; before it, run mode "prep".` }
  }
  // CLASS VEND (#856): the class admits only vended paths, CLAUDE.md's canon block and
  // .claude/vend-record.tsv, so a vend PR CANNOT carry a §14, DECISIONS or HANDOFF record
  // (one that did would not be a vend). Nothing is owed and nothing is queued.
  if (x.vend && x.vend.ok === true && typeof x.vend.evidence === 'string') {
    return { status: 'SKIPPED_PER_CANON', findings: [],
      evidence: `${x.vend.evidence}. PR #${x.pr} is MERGED and class vend, which holds no §14, DECISIONS or HANDOFF record by design; none is owed.` }
  }
  const files = x.files
  // Each owed record, as a test over a file list. The records PR (#801) is held to the
  // SAME tests, so "landed elsewhere" means exactly what "landed" means.
  const owed = []
  if (!x.metaChore) owed.push({ what: `its §14 record (docs/audits/…pr${x.pr}.md)`, has: (fl) => fl.some(closeoutAuditMatch(x.pr, x.headRefName)) })
  owed.push({ what: 'DECISIONS / observations entries, or the PR-body line "Close-out: no decisions or observations" / "Close-out: decisions and observations filed elsewhere — …"',
    has: (fl, body) => closeoutHasRec(fl, 'decisions') || closeoutHasRec(fl, 'observations') || closeoutRecordAccounted(body) })
  // Prep requires the HANDOFF refresh (rule 3 folds it into the work PR), so post
  // requires it too — the two halves must agree on what "the records landed" means (r2).
  owed.push({ what: 'its HANDOFF record (records/handoff/<slug>.md)', has: (fl) => closeoutHasRec(fl, 'handoff') })
  const missing = owed.filter((r) => !r.has(files, x.body))
  const dec = closeoutHasRec(files, 'decisions')
  const obs = closeoutHasRec(files, 'observations')
  // KNOWN LIMIT: a file list cannot tell THIS PR's entries from an unrelated edit to
  // the same records file; prep's branch check is where the content is judged.
  if (!missing.length) {
    return { status: 'DONE', findings: [],
      evidence: `PR #${x.pr} is MERGED and its file list carries the pre-merge records` +
        (x.metaChore ? ' (meta/chore: no §14 owed)' : '') + (dec || obs ? '' : CLOSEOUT_FILED_LINE.test(x.body || '') ? ' (PR body says its decisions and observations were filed elsewhere)' : ' (PR body declares no decisions or observations)') + '.' }
  }
  // THE RECORDS PR (#801). The work PR merged before prep and the caller named the PR
  // its records merged in. Counted only when GitHub shows that PR MERGED, into the
  // work PR's base, naming #<pr> in its title or body, with every missing record in
  // its own file list. Anything less is today's QUEUED, plus why the pointer failed.
  let refused = ''
  if (x.recordsPr != null) {
    const r = x.records || {}
    const rp = `PR #${x.recordsPr}`
    const still = r.ok === true && Array.isArray(r.files) ? missing.filter((m) => !m.has(r.files, '')) : missing
    refused = r.ok !== true || !Array.isArray(r.files) ? `${rp} (named as holding the records) could not be read from GitHub${r.error ? ` (${r.error})` : ''}`
      : r.state !== 'MERGED' ? `${rp} (named as holding the records) is ${r.state || 'in an unknown state'}, not MERGED`
      : (!x.baseRefName || !r.baseRefName) ? `the base branch of PR #${x.pr} or ${rp} could not be read, so whether the records landed where the work did is unknown`
      : r.baseRefName !== x.baseRefName ? `${rp} merged into \`${r.baseRefName}\`, not PR #${x.pr}'s base \`${x.baseRefName}\``
      : r.mentionsPr !== true ? `${rp} does not name #${x.pr} in its title or body, so nothing ties it to this PR`
      // ...and it merged AFTER the work PR (#801 review): an earlier PR that mentions #<pr>
      // ("blocks #77") cannot hold records of a merge that had not happened yet.
      : !(CLOSEOUT_ISO.test(x.mergedAt || '') && CLOSEOUT_ISO.test(r.mergedAt || '')) ? `the merge time of PR #${x.pr} or ${rp} could not be read, so whether the records merged after the work is unknown`
      : r.mergedAt < x.mergedAt ? `${rp} merged at ${r.mergedAt}, BEFORE PR #${x.pr} (${x.mergedAt}), so it cannot hold that merge's records`
      : still.length ? `${rp} is MERGED but its file list does not carry ${still.map((m) => m.what).join('; ')}`
      : ''
    if (!refused) {
      return { status: 'DONE', findings: [],
        evidence: `PR #${x.pr} merged before its records; they landed in ${rp} (MERGED into \`${r.baseRefName}\`, names #${x.pr}), ` +
          `whose file list carries ${missing.map((m) => m.what.replace(/^its /, 'the ')).join('; ')}` + (x.metaChore ? ' (meta/chore: no §14 owed)' : '') + '.' }
    }
  }
  return { status: 'QUEUED', findings: missing.map((m) => `PR #${x.pr} merged without ${m.what} — prep was skipped or incomplete; write it in this PR`),
    evidence: `PR #${x.pr} merged WITHOUT ${missing.map((m) => m.what).join('; ')}. ` +
      (refused ? `The records pointer was NOT accepted: ${refused}. ` : '') +
      'There is no PR left to put it in, so it is QUEUED to the carry for the next PR\'s prep (rule 3), not written here.' }
}

// PREP VERIFICATION — state-based, NOT delta-based. #435 learned that a check keyed
// on what THIS run changed can never pass a retry whose files the first attempt
// already wrote. So this reads what the BRANCH carries against its merge base with
// the PR's base, plus whether any of those records is still uncommitted.
//   i = { ok, files (git diff --name-only <merge-base> HEAD), dirty (porcelain paths),
//         body, pr, metaChore, pendingIds, branchCarried (Set of ids filed on the branch) }
const closeoutPrepVerify = (i) => {
  const x = i || {}
  if (x.ok !== true || !Array.isArray(x.files)) {
    return { status: 'FAILED', evidence: 'could not read the branch diff against its base, so whether the prep records are committed is UNVERIFIED.' }
  }
  if (x.dirty === null) {
    return { status: 'FAILED', evidence: 'could not read the working tree status, so whether the prep records are COMMITTED is UNVERIFIED.' }
  }
  const files = x.files
  const dirty = (x.dirty || []).filter((p) => /^docs\/(audits|orchestration)\//.test(p))
  const missing = []
  if (!x.metaChore && !files.some(closeoutAuditMatch(x.pr, x.head))) {
    missing.push(x.pr != null ? `the §14 record (docs/audits/…pr${x.pr}.md)` : `the §14 record (docs/audits/…-<date>-${closeoutSlug(x.head || '<head>')}-<7 hex>.md)`)
  }
  const dec = closeoutHasRec(files, 'decisions')
  const obs = closeoutHasRec(files, 'observations')
  // NO PR, NO BODY (#602): the record line cannot be checked yet. It is SKIPPED and
  // RECORDED — the result hands the caller the exact line for the PR body, and post's
  // artifact check enforces it on the merged PR (a missing line is queued, not silent).
  // #671 (LAWAP 3.0 and LMZ 1.99m, independently): the deferral used to ask only "is a
  // records file in the diff?", never "did the caller hand us entries to write?". A prep
  // given decisions or observations that never reached DECISIONS.md / the log deferred
  // anyway, and the result's prBodyLine fell back to "no decisions or observations" —
  // the entries lost and a false line handed out for the PR body. Now the deferral needs
  // the TRUE line closeoutRecordLine derived from the caller's args (x.recordLine):
  // entries supplied ⇒ no line exists ⇒ nothing to defer ⇒ they were written, or FAILED.
  const bodyDeferred = x.noPr === true && !dec && !obs && typeof x.recordLine === 'string' && x.recordLine !== ''
  if (!dec && !obs && !bodyDeferred && !closeoutRecordAccounted(x.body)) {
    missing.push(x.noPr === true
      ? 'the DECISIONS / observations entries this prep was given (neither a docs/orchestration/records/decisions/ nor a records/observations/ file is in the branch diff). ' +
        'Supplied entries are never deferred to a PR-body line; to declare none, pass decisions: [] and observations: []'
      : 'DECISIONS / observations entries, or the PR-body line "Close-out: no decisions or observations" / "Close-out: decisions and observations filed elsewhere — …"')
  }
  // EACH SUPPLIED KIND NEEDS ITS OWN FILE (#681 codex r1; refuted there as older than this
  // PR, fixed here because the comment above claims it). One combined "a records file is in
  // the diff" passed a prep that wrote the supplied decisions and dropped the supplied
  // observations, or the reverse — in either mode, and whatever the PR body said.
  if (x.decSupplied === true && !dec) missing.push('docs/orchestration/records/decisions/<branch-slug>.md: this prep was given decisions to write, and the branch diff does not add it')
  if (x.obsSupplied === true && !obs) missing.push('docs/orchestration/records/observations/<branch-slug>.md: this prep was given observations to write, and the branch diff does not add it')
  // THIS branch's record (codex cxr-ed4ff33b, advisory): with the head known, another
  // branch's handoff file in the diff is not this PR's refresh.
  const hWant = x.head ? closeoutRecPath({ head: x.head }, 'handoff') : ''
  if (!files.some((f) => closeoutIsRec(f, 'handoff') && (!hWant || f === hWant))) missing.push(`the HANDOFF record (${hWant || 'docs/orchestration/records/handoff/<branch-slug>.md'})`)
  // FROZEN HISTORY (#862): the old shared files are read-only. A prep that appended to one
  // brought back the conflict every queued PR paid for, so it does not pass. null = the
  // helper could not run the check (or predates 2.5): unverified, never clean.
  if (!Array.isArray(x.frozenTouched)) missing.push('a frozen-history check (the inputs bundle carries no frozenTouched list: closeout-inputs.sh 2.5 or later, with a readable merge base)')
  else if (x.frozenTouched.length) missing.push(`the branch to leave frozen history alone: it changes ${x.frozenTouched.join(', ')}. Move those entries into docs/orchestration/records/<kind>/<branch-slug>.md and restore the frozen file from the merge base (records.sh frozen-check)`)
  // Each pending finding needs its OWN `CARRIED <id>` line on the branch — "the log
  // was touched" would pass a prep that filed one finding of three.
  const unfiled = (x.pendingIds || []).filter((id) => !(x.branchCarried && x.branchCarried.has(id)))
  if (unfiled.length) missing.push(`a well-formed "CARRIED <id> (from PR #<n>): … — RESOLVED|PARKED: <note>" line for ${unfiled.join(', ')}`)
  // ...and the outcome the line records must be the one the caller supplied (r3).
  const exp = x.expectedOutcomes instanceof Map ? x.expectedOutcomes : new Map()
  const wrong = (x.pendingIds || []).filter((id) => x.branchCarried && x.branchCarried.has(id) && exp.has(id) &&
    x.branchCarried.get(id) !== String(exp.get(id)).toUpperCase())
  if (wrong.length) missing.push(`the supplied outcome on the CARRIED line for ${wrong.map((id) => `${id} (recorded ${x.branchCarried.get(id)}, supplied ${String(exp.get(id)).toUpperCase()})`).join(', ')}`)
  if (dirty.length) missing.push(`a COMMIT of ${dirty.join(', ')} (still uncommitted)`)
  return missing.length
    ? { status: 'FAILED', evidence: `the branch does not yet carry: ${missing.join('; ')}.` }
    : { status: 'DONE', evidence: `the branch carries the prep records against its base${dirty.length ? '' : ', all committed'}` +
        (bodyDeferred ? '; the PR-body record line is DEFERRED (no PR yet): put the prBodyLine from this result in the body when you open the PR' : '') + '.' }
}

// THE PREP PROMPT (steps 1, 2, 4, 5, 6, then the commit). Numbered to match post,
// so "step 2" is the §14 record in both halves' vocabulary.
// The command that appends ONE line to a PR body without anyone retyping the body
// (LCX 1.9h). The old instruction had the agent read the body and write it back with
// `gh pr edit --body-file`; on an 11 KB body that is the #477 retyping fault, aimed
// at the permanent PR record. gh writes the body to a file, the line is appended
// from a quoted heredoc (no expansion), and it runs only when the line is absent.
// The edit runs ONLY after a successful read AND a clean "not found" (grep exit 1):
// a failed read must never become an edit that replaces the body with one line.
// And EVERY local step must succeed (codex r2 on #577): the subshell runs under
// `set -e`, the new body is built in one pass, and it must START with the old body
// byte for byte (cmp) before gh is allowed to write it. A full disk or a failed
// write therefore aborts the edit instead of publishing a partial body.
const closeoutBodyAppendCmd = (pr, line) =>
  '```\n' +
  `f=$(mktemp) && ( set -e\n` +
  `  gh pr view ${pr} --json body -q .body > "$f.raw"\n` +
  `  tr -d '\\r' < "$f.raw" > "$f.body"\n` +
  `  cat > "$f.line" <<'CLOSEOUT_LINE'\n` +
  `${line}\n` +
  'CLOSEOUT_LINE\n' +
  `  rc=0; grep -qxF -f "$f.line" "$f.body" || rc=$?\n` +
  `  [ "$rc" -eq 0 ] && exit 0\n` +
  `  [ "$rc" -eq 1 ]\n` +
  `  { cat "$f.body"; printf '\\n'; cat "$f.line"; } > "$f"\n` +
  `  head -c "$(wc -c < "$f.body")" "$f" | cmp -s - "$f.body"\n` +
  `  gh pr edit ${pr} --body-file "$f"\n` +
  `); rm -f "$f" "$f.raw" "$f.body" "$f.line"\n` +
  '```\n'

// THE PREP PROMPT (steps 1, 2, 4, 5, 6, then the commit). Numbered to match post,
// so "step 2" is the §14 record in both halves' vocabulary.
// `queued` (LCX 1.9h): the entries of a hash-verified args.carry, when the caller
// passed one — the queue as code read it, so the agent never reads it itself.
const closeoutPrepText = (o, plan, pending, markerPath, queued) => {
  const filings = new Map((o.carryFiled || []).map((c) => [c.id, c]))
  const date = o.runDate || '<today, YYYY-MM-DD>'
  const recordLine = closeoutRecordLine(o)
  const carriedForm = '   For each one filed, add a line to ' + closeoutRecPath(o, 'observations') + ' that STARTS AT COLUMN 0 with ' +
    '"CARRIED <id> (from PR #<pr>): <finding> — RESOLVED: <note>" or "— PARKED: <note>", and name every PARKED one in ' +
    'the step-6 HANDOFF. A RESOLVED one must actually be resolved in this PR\'s diff.\n'
  return '\n' +
    // RE-RUN SAFE (found by this PR's own prep, 2026-09-27). Prep legitimately runs
    // more than once on one PR — after a review fix, or to clear an INCOMPLETE — and
    // an append that is not idempotent files every DECISIONS / observation / CARRIED
    // entry twice. And an observation id collision is the id space moving under the
    // caller (a sibling merged first), which the id checker owns: renumbering is the
    // correct outcome, so it must not be reported as a failure.
    CLOSEOUT_REC_HOW +
    'RE-RUN SAFE: prep may run more than once on this PR. Before writing ANY entry in steps 1, 4, 5 and 6, check whether ' +
    'the branch already carries it (a DECISIONS section with the same title, an observation with the same title, a ' +
    'CARRIED line for the same id, the HANDOFF record already holding the section). If it does, leave it — do NOT write a second copy — and report the step ALREADY_DONE. ' +
    'The §14 file is a whole file: rewrite it in place. If a supplied observation ID is already taken on the ' +
    'base branch, file it under the next free id and report the step DONE naming the new id: the id checker owns that ' +
    'space, and renumbering is the correct outcome, not a deviation.\n' +
    '1. CARRY: ' + (pending === null
      // The runtime cannot read the queue (no fs, OBS-254). It reaches this script only
      // as args.carry, whose sha256 the normalizer already checked — so it is listed
      // here as code read it. Without args.carry there is nothing trustworthy to list,
      // and the agent is NOT asked to read the file: its retyped copy is what #477 was.
      ? (Array.isArray(queued)
        ? (queued.length
          ? 'fold the queued post-merge findings from EARLIER merges into this PR (rule 3). The queue below was read by ' +
            'code and checked against its sha256 before you started; do NOT read the file yourself. An entry is PENDING ' +
            'unless the base branch already has a line starting `CARRIED <its id>` in its observations ' +
            '(check with `bash .claude/hooks/records.sh cat observations --rev origin/<baseRefName>`). File each pending entry ONLY with the ' +
            'outcome the caller supplied for its id. If a pending id has no supplied outcome, do NOT invent one — file nothing ' +
            'for it and report this step FAILED naming it (the script refuses such a prep anyway). Queue:\n' +
            fenced(queued.map((e) => `${e.id} (from PR #${e.pr}): ${e.finding}`).join('\n')) +
            '   Supplied outcomes:\n' +
            fenced(filings.size ? [...filings.values()].map((c) => `${c.id} — ${c.outcome.toUpperCase()}: ${c.note}`).join('\n') : '(none supplied)') +
            carriedForm
          : 'the queue is empty (read by code from args.carry before you started). Report DONE with evidence "none queued".\n')
        // No args.carry (the default since 4.0, LMZ 12.0 on #597): the script reads the
        // queue's ids from the inputs bundle after the agent returns, and judges them there.
        : 'the caller passed no args.carry: the script reads the queue\'s ids from the inputs bundle after you return and ' +
          'judges this step itself. Do NOT read `<git-common-dir>/lettuce/closeout-carry` into your report or evidence: a ' +
          'retyped queue is the fault this replaced (#477). File a CARRIED line ONLY for each id in the supplied outcomes ' +
          'below, with exactly that outcome, and skip an id the base branch already has a line starting `CARRIED <its id>` for ' +
          '(check with `bash .claude/hooks/records.sh cat observations --rev origin/<baseRefName>`). For the line\'s <finding>, ' +
          'copy that one entry\'s "finding" from `bash ' + CLOSEOUT_INPUTS_SH + ' carry --no-drain`. Supplied outcomes:\n' +
          fenced(filings.size ? [...filings.values()].map((c) => `${c.id} — ${c.outcome.toUpperCase()}: ${c.note}`).join('\n') : '(none supplied)') +
          carriedForm +
          '   Report this step DONE with evidence "computed by the script". A queued id with no supplied outcome fails this ' +
          'prep after you return, naming it.\n')
      : pending.length
      ? 'fold these queued post-merge findings from EARLIER merges into this PR (rule 3). The script already checked that ' +
        'each has a DOCTRINE §17 outcome. For EACH, add a line to ' + closeoutRecPath(o, 'observations') + ' that STARTS AT ' +
        'COLUMN 0 with "CARRIED <id> (from PR #<pr>): <finding> — RESOLVED: <note>" or "— PARKED: <note>", and name every ' +
        'PARKED one in the step-6 HANDOFF. A RESOLVED one must actually be resolved in this PR\'s diff; if it is not, report FAILED. Entries:\n' +
        fenced(pending.map((e) => `${e.id} (from PR #${e.pr}): ${e.finding} — ${filings.get(e.id).outcome.toUpperCase()}: ${filings.get(e.id).note}`).join('\n'))
      : 'no queued post-merge findings. Report DONE with evidence "none queued".\n') +
    '2. §14 AUDIT FILE: ' + (o.metaChore
      ? 'this PR is meta/chore/docs-only, so no individual file is required: mark SKIPPED_PER_CANON and cite condition 5.\n'
      : `write docs/audits/solo-dev-selfmerge-${date}-${o.noPr ? `${o.head ? closeoutSlug(o.head) : '<slug>'}-<pre7>` : `pr${o.pr}`}.md` +
        (o.noPr && !o.head ? ' (<slug> = the checked-out branch name lowercased, every character outside [a-z0-9._-] replaced by "-")' : '') +
        ` — route, rigor, the review owed, CI state as of now, the ` +
        'intended merge method (plain squash unless a branch-protection bypass is genuinely needed — then name what it bypasses), ' +
        'and any deviations. It is written BEFORE merge and before its own final review, so it must NOT contain values it ' +
        'cannot know yet, and NEVER an "at merge" placeholder to fill in later (that fill would need the post-merge docs PR ' +
        'this rule abolished). Instead write these lines verbatim — except a line marked FILL IN, which you complete ' +
        'with the computed value and never copy as a template:\n' +
        `   **Merge commit / time / actor / bypass:** held by GitHub on ${o.noPr ? `the PR opened from ${o.head || '<branch>'}` : `PR #${o.pr}`} — \`gh pr view ${o.noPr ? (o.head || '<branch>') : o.pr} --json mergeCommit,mergedAt,mergedBy\`. ` +
        'Recorded by reference: this record is written before the merge (patterns/audit-artifact-deployment.md §3 step 1).\n' +
        `   **Review verdict:** the CODEX-VERDICT / REVIEW-VERDICT comment on ${closeoutPrRef(o)}; its targetSHA names the head it covered.\n` +
        `   ${closeoutPrepHostedAt(o, markerPath)}\n` +
        'Evidence = the file path.\n') +
    '4. DECISIONS: ' +
    (o.decisions && !Array.isArray(o.decisions) && o.decisions.filedElsewhere
      // FILED ELSEWHERE (LCX 1.9h): the caller's answer is "they exist, in <where>".
      // Nothing is appended and nothing claims there were none.
      ? `NOTHING TO APPEND — the session filed this PR's decisions elsewhere: ${JSON.stringify(o.decisions.filedElsewhere)}. ` +
        'Do NOT add entries here and do NOT write that there were no decisions. Report DONE with evidence "filed elsewhere: <that reference>".\n'
      : plan.filed.decisions
      ? `FILE — write these pre-composed entries VERBATIM to ${closeoutRecPath(o, 'decisions')}, in order, each as its own ` +
        `dated section: ${JSON.stringify(o.decisions)}. Evidence = the record path. ` +
        '(If the array is empty, that asserts no decisions — do a ONE-LINE grep of the per-ticket doc for "decided" as a ' +
        'cheap sanity check and WARN in evidence if it hits, but do not block.)\n'
      : (o.nonObviousCalls && o.nonObviousCalls.length
          ? `DERIVE — write an entry for EACH of: ${JSON.stringify(o.nonObviousCalls)} to ${closeoutRecPath(o, 'decisions')}. Evidence = the record path.\n`
          : 'DERIVE — confirm no non-obvious calls were made in this PR (check the per-ticket doc for any "decided with Charles/lead" language — if found, an entry IS required). Evidence = what you checked.\n')) +
    '5. OBSERVATIONS: ' +
    (o.observations && !Array.isArray(o.observations) && o.observations.filedElsewhere
      ? `NOTHING TO APPEND — the session filed this PR's observations elsewhere: ${JSON.stringify(o.observations.filedElsewhere)}. ` +
        'Do NOT add entries here and do NOT write that there were none. Report DONE with evidence "filed elsewhere: <that reference>".\n'
      : plan.filed.observations
      ? `FILE — write these pre-composed observations VERBATIM to ${closeoutRecPath(o, 'observations')}, individually: ` +
        `${JSON.stringify(o.observations)}. Evidence = entry timestamps. Empty array = "none to log".\n`
      : 'DERIVE — any substantial session events from this PR (review-cycle anomalies, marker events, canon friction) ' +
        'go to ' + closeoutRecPath(o, 'observations') + ' NOW, individually. Evidence = entry timestamps, or "none to log" with the reason.\n') +
    (o.noPr
      ? (recordLine || !(plan.filed.decisions && plan.filed.observations)
          ? '   NO PR YET: do NOT edit any PR body. If steps 4 and 5 add no entry, the PR body owes the record line when the PR\n' +
            '   opens; the script returns it to the caller as prBodyLine. Post checks it on the merged PR.\n'
          : '')
    : recordLine
      // The line is decided by the SCRIPT from what was passed (closeoutRecordLine):
      // "no decisions or observations" only when both are empty arrays, the
      // filed-elsewhere line when the records live elsewhere — never the false one.
      ? `   Steps 4 and 5 add no entry to this PR, so its body must say why, in exactly this line, appended by this command ` +
        `(it skips the append if the line is already there; do NOT read and rewrite the body yourself):\n` +
        closeoutBodyAppendCmd(o.pr, recordLine) + '   Post reads that line as the record.\n'
      : (plan.filed.decisions && plan.filed.observations)
      ? ''
      // A DERIVE run can also legitimately conclude "nothing to record" — and without the
      // marker the verification could never pass for it (codex r2 advisory, #451).
      : `   If steps 4 and 5 end with NO new DECISIONS entry and NO new observation, append the line "Close-out: no ` +
        `decisions or observations" to PR #${o.pr}'s body with this command, or verification cannot pass (post reads that ` +
        'line as the record). If entries exist but were filed in another record, do NOT write that line: report steps 4/5 FAILED ' +
        'naming where, and let the caller re-run with { filedElsewhere }.\n' +
        closeoutBodyAppendCmd(o.pr, 'Close-out: no decisions or observations')) +
    '6. HANDOFF: ' +
    (o.handoffPath
      // A PATH (LCX 1.9h): the session wrote the whole file; the agent COPIES it. cp is
      // byte-exact, and the inputs bundle hashes both files so the script can tell.
      ? `FILE — the session already composed this PR's HANDOFF record at ${JSON.stringify(o.handoffPath)}. COPY it with ` +
        `\`cp ${JSON.stringify(o.handoffPath)} ${closeoutRecPath(o, 'handoff')}\` (a path relative to the checkout prep writes in; create the folder if needed). ` +
        'Do NOT open it and retype it, and do NOT re-derive it: the script compares the two files\' sha256 after you return. Evidence = the path.\n'
      : plan.filed.handoff
      // A DELTA (LCX 1.9h): the section to add, never the whole file. It is appended at
      // the END, so the bundle can hash the file's tail and prove it landed whole.
      ? 'FILE — the session composed this PR\'s HANDOFF section. Write it, exactly as given, as the whole content of ' +
        closeoutRecPath(o, 'handoff') + ' (create the file and its folder; do NOT read the repo to re-derive it, and do NOT touch ' +
        'docs/orchestration/HANDOFF.md). If the record already holds exactly this section, leave it and report ALREADY_DONE. The script ' +
        'checks the record\'s bytes against it after you return. Evidence = the path. Section:\n' + fenced(o.handoffDelta)
      : 'DERIVE — write ' + closeoutRecPath(o, 'handoff') + ': this PR\'s HANDOFF section, reflecting the EARLIER merges and any parked carried findings, ' +
        `with ${closeoutPrRef(o)} as in review (NOT merged — it has not merged; its own refresh rides in the NEXT PR's prep). Evidence = the path.\n`) +
    `9. COMMIT: stage exactly the files you wrote, by explicit path (never git add -A / git add .), and make ONE commit ` +
    `"docs(close-out): prep records for ${o.noPr ? (o.head || 'this branch') : `PR #${o.pr}`}" on the work branch. Do NOT push. Evidence = the commit SHA.\n`
}

// THE LUDICROUS LEDGER, JUDGED (#613, #780). A [ludicrous] merge skips its review by
// design; the merge gate cleared it on the ludicrous path and wrote the debt to
// <state>/ludicrous-ledger/PR-<n> for declaration.sh sweep. Step 1 used to FAIL
// such a merge for having no verdict (LAWAP #33, #36; lettuce-budget #172), so its
// close-out could never reach COMPLETE until the sweep's review ran, and step 8
// booked the same debt a second time. The entry stands in for the verdict ONLY when
//   · the bundle relayed it (closeout-inputs.sh reads the file; nothing the agent says),
//   · it parses and names THIS PR,
//   · its head_at_merge is a whole commit id equal to the PR's head, and
//   · the PR is MERGED and its title starts with "[ludicrous]", as the gate requires.
// Anything else is not a ledger entry, and step 1 judges as before (fail closed).
// The debt is NOT paid here: the sweep still owes the review, and says so.
// closeoutLudicrousLedger(fact, pr, pv) -> null (no entry) | { ok, evidence }.
// THE VEND CLASS, AS OF THE MERGE (#856, 4.4). A vend PR (scripts/vend.sh's PR: canon's
// blobs at a canon-main commit) owes no review, and the merge gate let it through on
// that class. Post used to derive rigor from the paths alone, FAIL step 1 and queue an
// LC-15 "recover the review" carry plus DECISIONS/HANDOFF carries a vend PR cannot hold
// (Referrals #364). closeout-inputs.sh 2.4 now decides the class with the gate's own
// trusted loader (vend_class_trusted: canon's lib-vend-class.sh read from the canon
// clone, never from a tree the PR controls), anchored at the canon commit V the head's
// record names, and ONLY when V was still canon main's tip when the PR merged (the gate
// demands the tip; canon moving on after the merge must not turn a vend into a debt).
// This judges the fact it relays. Fail closed: anything short of an affirmative,
// well-formed fact bound to THIS PR's merged head is not a vend, and step 1 judges as
// before.
// closeoutVendFact(fact, pr, pv) -> null (no vend record: an ordinary PR)
//   | { ok: false, evidence } | { ok: true, canonSha, n, evidence }
const CLOSEOUT_VEND_SHA = /^(?:[0-9a-f]{40}|[0-9a-f]{64})$/
const closeoutVendFact = (fact, pr, pv) => {
  if (fact === null || fact === undefined) return null
  if (typeof fact !== 'object' || Array.isArray(fact)) return { ok: false, evidence: 'the vend fact is malformed' }
  if (fact.ok !== true) {
    return { ok: false, evidence: 'not class vend: ' + (typeof fact.why === 'string' && fact.why.trim() ? fact.why.trim().slice(0, 400) : 'the helper did not affirm the class') }
  }
  const v = pv && typeof pv === 'object' ? pv : {}
  const sha = typeof fact.canonSha === 'string' ? fact.canonSha : ''
  const head = typeof v.headRefOid === 'string' ? v.headRefOid : ''
  if (!CLOSEOUT_VEND_SHA.test(sha)) return { ok: false, evidence: 'the vend fact names no canon commit' }
  // A canonical positive count only (#855): a JSON number, a safe integer, at least 1.
  if (typeof fact.n !== 'number' || !Number.isSafeInteger(fact.n) || fact.n < 1) {
    return { ok: false, evidence: `the vend fact's count (${JSON.stringify(fact.n)}) is not a positive integer` }
  }
  if (v.state !== 'MERGED') return { ok: false, evidence: `PR #${pr} is ${v.state || 'in an unknown state'}, not MERGED` }
  if (!CLOSEOUT_VEND_SHA.test(head) || fact.head !== head) {
    return { ok: false, evidence: `the vend fact classified head ${String(fact.head || 'none').slice(0, 64)}, not PR #${pr}'s head (${head || 'unread'})` }
  }
  if (typeof v.mergedAt !== 'string' || !v.mergedAt || fact.mergedAt !== v.mergedAt) {
    return { ok: false, evidence: `the vend fact was judged at merge time ${String(fact.mergedAt || 'none').slice(0, 40)}, not PR #${pr}'s (${v.mergedAt || 'unread'})` }
  }
  return { ok: true, canonSha: sha, n: fact.n, evidence: `vend: no review owed (canon ${sha}, n=${fact.n})` }
}

const closeoutLudicrousLedger = (fact, pr, pv) => {
  if (fact === null || fact === undefined) return null
  if (typeof fact !== 'object' || Array.isArray(fact)) return { ok: false, evidence: 'the ludicrous ledger fact is malformed' }
  if (typeof fact.error === 'string') return { ok: false, evidence: `the ludicrous ledger entry could not be read: ${fact.error}` }
  let j = null
  try { j = JSON.parse(String(fact.text || '')) } catch (_) { j = null }
  if (!j || typeof j !== 'object') return { ok: false, evidence: `the ludicrous ledger entry at ${fact.path || '?'} does not parse` }
  const v = pv || {}
  const head = String(j.head_at_merge || '').toLowerCase()
  const prHead = String(v.headRefOid || '').toLowerCase()
  if (j.pr !== pr) return { ok: false, evidence: `the ludicrous ledger entry names PR ${JSON.stringify(j.pr)}, not #${pr}` }
  if (!/^[0-9a-f]{40}$/.test(head) || head !== prHead) return { ok: false, evidence: `the ludicrous ledger entry's head_at_merge (${head || 'none'}) is not PR #${pr}'s head (${prHead || 'unread'})` }
  if (v.state !== 'MERGED') return { ok: false, evidence: `PR #${pr} is ${v.state || 'in an unknown state'}, not MERGED` }
  if (typeof v.title !== 'string' || !v.title.startsWith('[ludicrous]')) return { ok: false, evidence: `PR #${pr}'s title does not start with [ludicrous]` }
  return { ok: true, evidence: `PR #${pr} merged on the ludicrous path with its review waived; ledgered at ${fact.path} (head ${head.slice(0, 12)}, recorded ${j.recorded_at || j.date || '?'}, owed: ${String(j.review_owed || 'the sweep review').slice(0, 200)})` }
}

// ── EVIDENCE, READ BY CODE AND JUDGED BY CODE (2026-09-27; LCX 1.9h) ─────────
// The workflow runtime has no `require`, so in production the SCRIPT can run
// neither git nor gh. Charles's rule from #437 (DECISIONS 2026-09-27): when one arm
// of a check always runs in production, that arm IS the check, and it must be
// judged by code, not trusted as an instruction.
//
// Until LCX 1.9h the agent ran ten commands and RETYPED each output into its own
// schema field. That was the defect, not a residual: an agent abbreviates long
// text, so a valid carry read as "line N is not JSON" and an 11 KB PR body came
// back as a placeholder. Now the agent runs ONE command, closeout-inputs.sh, which
// reads every fact itself and prints them as one compact JSON line under its own
// sha256 — and returns that output in the single field `inputs`. A copy that is not
// byte-exact fails the hash and the run says so; the carry's bytes travel in
// args.carry under the same kind of hash, checked against the bundle's.
//
// THE HONEST LIMIT, stated rather than implied away: the judgment happens AFTER the
// agent returns, so in production a prep that should refuse (an unfiled queued
// finding, the wrong branch) has already written — it reports INCOMPLETE ("do not
// take the final review") instead of refusing up front. Nothing merges either way.
// And a hash proves the copy matches what the helper printed, not that the helper
// ran: an agent that fabricated a bundle and computed its sha256 would pass. The
// #437 rule accepts that residual; every fact in the bundle is checkable against
// GitHub and git by anyone.
const CLOSEOUT_EVIDENCE_FIELDS = { prep: ['inputs'], post: ['inputs'] }
// The helper command, scoped to a named target and carrying the HANDOFF check.
// The worktree is passed as an argv value of the helper, which runs every git
// command there; the session's own common dir is read unscoped, by the helper.
// base/head reach this argv only after normalizeCloseoutArgs's plain-branch-name check.
// --carry-filed names the ids the caller files, so the bundle relays their CARRIED facts
// even when the drain has already removed them from the queue (ALREADY_DONE, not a typo).
const closeoutInputsCmd = (mode, o) => {
  const parts = ['bash', CLOSEOUT_INPUTS_SH, mode]
  if (o.noPr) {
    parts.push('--no-pr', '--base', o.base)
    if (o.head) parts.push('--head', o.head)
  } else parts.push('--pr', String(o.pr))
  // An integer by normalizeCloseoutArgs's #<n> grammar before it reaches this argv.
  if (mode === 'post' && Number.isInteger(o.recordsPr)) parts.push('--records-pr', String(o.recordsPr))
  if (mode === 'prep') {
    if ((o.carryFiled || []).length) parts.push('--carry-filed', o.carryFiled.map((c) => c.id).join(','))
    if (o.targetWorktree) parts.push('--worktree', JSON.stringify(o.targetWorktree))
    if (o.handoffPath) parts.push('--handoff-source', JSON.stringify(o.handoffPath))
    if (typeof o.handoffDelta === 'string' && o.handoffDelta.trim()) parts.push('--handoff-tail', String(closeoutUtf8Len(closeoutCanonText(o.handoffDelta))))
  }
  return parts.join(' ')
}
// THE PREFLIGHT (#801). The judge refuses a stale run only AFTER the agent returns, by
// which time prep has committed. So the agent checks first, with the same helper, and
// stops before writing anything; the bundle's executor fact is what code then judges.
const closeoutExecutorPreflight = (o) => {
  const cmd = ['bash', CLOSEOUT_INPUTS_SH, 'executor']
  if (o && o.mode === 'prep' && o.targetWorktree) cmd.push('--worktree', JSON.stringify(o.targetWorktree))
  return '\nBEFORE ANYTHING ELSE — is this the checkout\'s own executor? Run, from your working directory:\n' +
    `     ${cmd.join(' ')} 2>/dev/null\n` +
    `   This run is close-out.js ${CLOSEOUT_EXECUTOR_VERSION}. If the output's first line is "close-out.js <version> <path>" with a version other than ` +
    `${CLOSEOUT_EXECUTOR_VERSION} (or "close-out.js none <path>"), STOP: write nothing, post nothing, report every step FAILED with ` +
    'evidence "STALE EXECUTOR: <that line>", and still return evidence.inputs as described at the end. If it prints nothing (the checkout\'s ' +
    'helper predates this executor), stop the same way. Continue only on exactly ' +
    `"close-out.js ${CLOSEOUT_EXECUTOR_VERSION} <path>" or "close-out.js absent <path>".\n`
}
const closeoutEvidenceText = (mode, o) =>
  '\nEVIDENCE (required in your returned `evidence` object — the script JUDGES it, it does not trust your step statuses):\n' +
  `   As the LAST thing you do — ${mode === 'prep' ? 'AFTER your commit' : 'AFTER posting any verdict block and the PM update'} — run, from YOUR working directory:\n` +
  `     ${closeoutInputsCmd(mode, o)} 2>/dev/null\n` +
  '   (keep the 2>/dev/null: your shell merges stderr into what you read, and a stray line ahead of the bundle fails the run, #683)\n' +
  '   and put its COMPLETE stdout in evidence.inputs: both lines, character for character, untrimmed. Do NOT summarize, ' +
  'shorten, re-indent or pretty-print it; its first line carries the sha256 and byte count of the JSON its second line ' +
  'encodes (base64, so nothing in it needs escaping, and line breaks inside it do not matter), and the script recomputes ' +
  'both — a copy that differs by one character fails the run. Report nothing about its contents yourself. If the command ' +
  'cannot run, or prints nothing, re-run it once without 2>/dev/null to read its error, and put exactly "<failed: that error>" in evidence.inputs.\n'
const closeoutLines = (t) => String(t || '').split('\n').map((l) => l.replace(/\r$/, '')).filter((l) => l.trim())
const closeoutPorcelainPaths = (t) => closeoutLines(t).filter((l) => l.length > 3)
  .map((l) => l.slice(3).split(' -> ').pop().replace(/^"|"$/g, ''))
// The queue, from the bundle's carry FACT (path, absent, sha256) and the caller's
// args.carry (the bytes, already hash-checked by the normalizer). The two must name
// the same bytes; an unreadable or unmatched queue is never an empty one.
const closeoutResolveCarry = (fact, failedMsg, carryArg) => {
  const ca = carryArg || { ok: true, supplied: false }
  if (failedMsg || !fact || typeof fact !== 'object') {
    return { carry: { ok: false, entries: [], error: failedMsg || 'the inputs bundle has no carry fact' }, carryPath: (fact && fact.path) || '' }
  }
  const carryPath = typeof fact.path === 'string' ? fact.path : ''
  if (fact.absent === true || fact.bytes === 0) {
    if (ca.supplied && !ca.absent && ca.text) return { carry: { ok: false, entries: [], error: `args.carry holds a queue, but ${carryPath} is ${fact.absent ? 'absent' : 'empty'} now — re-read it` }, carryPath }
    return { carry: { ok: true, entries: [] }, carryPath }
  }
  if (!ca.supplied || ca.absent) {
    // THE BUNDLE'S OWN IDS (LMZ 12.0 on #597, 2026-10-26): a 47 KB args.carry had to be
    // pasted by hand, and one slip failed post step 8. The ids arrived under the bundle's
    // sha256, so they ARE what the helper read; a line it could not read refuses, because
    // an unread entry is not an absent one. Entries carry no text (finding: null): prep
    // judges ids, and post reads this PR's texts from prCarryLines.
    if (Array.isArray(fact.ids) && Number.isInteger(fact.bad)) {
      if (fact.bad > 0) {
        return { carry: { ok: false, entries: [], error: `the queue at ${carryPath} holds ${fact.bad} line(s) that are not a well-formed { "id", "pr", … } entry, or reuse an id for different content. Repair them, or pass args.carry = the output of \`bash ${CLOSEOUT_INPUTS_SH} carry\`` }, carryPath }
      }
      const entries = []
      for (const id of fact.ids) {
        const m = typeof id === 'string' ? /^C(\d+)-\d+$/.exec(id) : null
        if (!m) return { carry: { ok: false, entries: [], error: `the inputs bundle lists a queue id ${JSON.stringify(id)} that is not C<pr>-<n>` }, carryPath }
        entries.push({ id, pr: Number(m[1]), finding: null })
      }
      return { carry: { ok: true, entries, fromBundle: true }, carryPath }
    }
    return { carry: { ok: false, entries: [], error: `the queue at ${carryPath} holds ${fact.bytes} bytes and the caller passed no args.carry. Re-run with args.carry = the output of \`bash ${CLOSEOUT_INPUTS_SH} carry\`` }, carryPath }
  }
  if (ca.sha256 !== String(fact.sha256 || '').toLowerCase()) {
    return { carry: { ok: false, entries: [], error: `args.carry is not the queue on disk now (sha256 ${ca.sha256.slice(0, 12)}… vs ${String(fact.sha256).slice(0, 12)}…): it changed, or it is another clone's. Re-read it` }, carryPath }
  }
  return { carry: parseCarry(ca.text), carryPath }
}
// Parses and shapes the bundle; the caller runs the judges on the result.
// { ok:false, evidence } when the bundle itself is missing or not verbatim.
const closeoutJudgeEvidence = (mode, o, ev, carryArg) => {
  const e = ev && typeof ev === 'object' && !Array.isArray(ev) ? ev : {}
  if (typeof e.inputs !== 'string') {
    return { ok: false, evidence: 'the run report is missing evidence.inputs (the output of ' + CLOSEOUT_INPUTS_SH + '). In this runtime the ' +
      'script cannot run git or gh itself, so without it nothing it would certify has been checked.' }
  }
  const parsed = closeoutParseInputs(e.inputs, mode, o.noPr ? { noPr: true, base: o.base, head: o.head } : { pr: o.pr })
  if (!parsed.ok) return { ok: false, evidence: parsed.error }
  const d = parsed.data
  const note = parsed.note || ''
  const prName = o.noPr ? `the no-PR prep of ${o.head || d.head}` : `PR #${o.pr}`
  const errs = (d.errors && typeof d.errors === 'object') ? d.errors : {}
  // A FAILED FETCH taints everything read from origin/<base> (codex r1 on #577): the
  // base's CARRIED lines and the branch diff were computed against a ref that may be
  // stale, and a stale base can make an upstream HANDOFF/records edit look like this
  // PR's. So a fetch error fails both, rather than being a note nobody reads.
  const baseTainted = new Set(typeof errs.fetch === 'string' ? ['baseCarried', 'branchDiff'] : [])
  const failed = (k) => typeof errs[k] === 'string' || baseTainted.has(k) || d[k] === null || d[k] === undefined
  const lines = (a) => Array.isArray(a) ? a.filter((x) => typeof x === 'string') : []
  const view = (d.view && typeof d.view === 'object') ? d.view : null
  if (!view || typeof view.state !== 'string') {
    return { ok: false, evidence: `the inputs bundle could not read ${prName} (${errs.view || 'no view'}), so nothing about it is verified.` }
  }
  const body = lines(d.bodyLines).join('\n')
  const pv = Object.assign({}, view, { body })
  const { carry, carryPath } = closeoutResolveCarry(d.carry, errs.carry, carryArg)
  if (mode === 'prep') {
    const head = failed('headBranch') ? '' : String(d.headBranch).trim()
    const top = failed('toplevel') ? '' : String(d.toplevel).replace(/(\r?\n)+$/, '')
    const common = failed('commonDir') ? '' : String(d.commonDir).replace(/(\r?\n)+$/, '')
    const sCommon = failed('sessionCommonDir') ? '' : String(d.sessionCommonDir).replace(/(\r?\n)+$/, '')
    // The platform cannot be asked in this runtime (no `process`). git prints a
    // Windows worktree root as `C:/…`, never a POSIX path, so that shape selects the
    // win32 comparison; so does a Windows-rooted TARGET (#462), because a UNC root
    // prints as `//srv/…`, which alone reads as POSIX. A drive or UNC target on a real
    // POSIX box still fails: its read root starts with a plain `/`, or git could not
    // enter the path at all. Anything else compares exactly.
    const topPlatform = (closeoutWinShaped(top) || closeoutWinShaped(o.targetWorktree || '')) ? 'win32' : 'linux'
    // NO PR (#602): there is no PR state to check; the head is the branch the helper read
    // (it refused anything else, and a base naming the head), and it must match args.head.
    const target = (o.noPr ? pv.state !== 'NO_PR' : pv.state !== 'OPEN')
      ? { ok: false, evidence: o.noPr ? `the bundle is not a no-PR prep bundle (state ${pv.state}).` : `PR #${o.pr} is ${pv.state}, not OPEN — prep runs BEFORE the merge; after it, run mode "post".` }
      : (!head || pv.headRefName !== head)
      ? { ok: false, evidence: `prep wrote on \`${head || 'an unreadable branch'}\`, not ${o.noPr ? 'the no-PR head' : `PR #${o.pr}'s head branch`} \`${pv.headRefName}\`.` }
      : (o.targetBranch && head !== o.targetBranch)
      ? { ok: false, evidence: `prep wrote on \`${head}\`, not the named target branch \`${o.targetBranch}\`.` }
      : (o.targetWorktree && (!top || !closeoutSamePath(top, o.targetWorktree, topPlatform)))
      ? { ok: false, evidence: `prep's checkout root is \`${top || 'unreadable'}\`, not the named target worktree \`${o.targetWorktree}\`.` }
      // A same-named branch in ANOTHER repository at the named path is not this PR's
      // home: the worktree must share the git common dir of the repo `gh` read (r2).
      : (o.targetWorktree && (!common || !sCommon || !closeoutSamePath(common, sCommon, topPlatform)))
      ? { ok: false, evidence: `the named target worktree belongs to a DIFFERENT repository (git common dir \`${common || 'unreadable'}\`, the PR's repository is \`${sCommon || 'unreadable'}\`).` }
      : { ok: true, evidence: `on ${o.noPr ? 'the no-PR head' : `PR #${o.pr}'s head`} branch \`${head}\`${o.targetWorktree ? ` in ${o.targetWorktree}` : ''} (read by ${CLOSEOUT_INPUTS_SH}).` }
    const sha = (k) => (typeof d[k] === 'string' && /^[0-9a-f]{40}$/.test(d[k])) ? d[k] : ''
    return { ok: true, pv, carry, carryPath, target, note, executor: closeoutExecutorFact(d),
      baseCarried: failed('baseCarried') ? null : carriedPairsMap(d.baseCarried),
      branchCarried: carriedPairsMap(d.branchCarried),
      headSha: sha('headSha'), baseTipSha: sha('baseTipSha'), mergeBaseSha: sha('mergeBaseSha'),
      files: failed('branchDiff') ? null : lines(d.branchDiff).map((l) => l.trim()),
      // A FAILED `git status` is "could not see", never "clean" (codex r2): null makes
      // closeoutPrepVerify refuse to certify the records as committed.
      dirty: failed('porcelain') ? null : closeoutPorcelainPaths(lines(d.porcelain).join('\n')),
      handoff: (d.handoff && typeof d.handoff === 'object') ? d.handoff : null,
      frozenTouched: failed('frozenTouched') || !Array.isArray(d.frozenTouched) ? null : lines(d.frozenTouched),
      handoffSourceError: typeof errs.handoffSource === 'string' ? errs.handoffSource : '' }
  }
  // THE RECORDS PR (#801): read by the helper under the same sha256, bound to the PR the
  // caller named. A bundle for another records PR (or none, from a helper older than
  // 2.3) is not evidence for this pointer: records is then { ok:false } and the artifact
  // check keeps today's QUEUED, naming why.
  let records = null
  if (o.recordsPr != null) {
    const rv = (d.recordsView && typeof d.recordsView === 'object') ? d.recordsView : null
    records = d.recordsPr !== o.recordsPr
      ? { ok: false, error: d.recordsPr == null ? `the inputs bundle carries no records PR (run the helper with --records-pr ${o.recordsPr}; closeout-inputs.sh 2.3 or later)` : `the inputs bundle was gathered for records PR #${d.recordsPr}, not #${o.recordsPr}` }
      : !rv || typeof rv.state !== 'string'
      ? { ok: false, error: String(errs.recordsView || 'no view') }
      : { ok: !Array.isArray(rv.files) ? false : true, error: Array.isArray(rv.files) ? '' : String(errs.recordsFiles || 'no file list'),
          state: rv.state, baseRefName: typeof rv.baseRefName === 'string' ? rv.baseRefName : '', mentionsPr: rv.mentionsPr === true,
          mergedAt: typeof rv.mergedAt === 'string' ? rv.mergedAt : '',
          files: Array.isArray(rv.files) ? rv.files.filter((p) => typeof p === 'string') : null }
  }
  const router = (d.router && typeof d.router === 'object') ? d.router : { ok: false, error: 'the bundle has no router result' }
  const routerOk = router.ok === true && typeof router.rigor === 'string' && router.rigor !== '' && router.unresolved !== true
  // THE HIGH-WATER (R13): every C<pr>-n this clone has held, and the texts of this PR's
  // drained entries. v1 bundles have neither (their queue never drained).
  const hist = { ids: lines(d.prCarryIds).filter((x) => /^C\d+-\d+$/.test(x)), findings: [] }
  for (const l of lines(d.prCarryLines)) {
    try { const j = JSON.parse(l); if (j && typeof j.finding === 'string') hist.findings.push(j.finding) } catch (_) { /* an unparsable line adds no text */ }
  }
  return { ok: true, pv, carry, carryPath, routerOk, note, history: hist,
    // #555: a derivation that failed is reported as ITS error, never as "undetermined".
    routerError: routerOk ? '' : (router.unresolved === true ? 'the router returned its fail-closed "unresolved" payload (an undecodable path)' : String(router.error || 'the router gave no rigor')),
    rigor: routerOk ? router.rigor : '', requiredReviewer: typeof d.reviewer === 'string' ? d.reviewer : '',
    // AN INLINE VERDICT IN THE PR BODY COUNTS (LCX 1.9h): the verdict-marker lines of the
    // body are judged with the comments' — the same markers, the same delimiter rule.
    comments: lines(d.commentLines).concat(lines(d.bodyLines)).join('\n'),
    ludicrous: closeoutLudicrousLedger(d.ludicrous, o.pr, pv),
    vend: closeoutVendFact(d.vend, o.pr, pv),
    records, executor: closeoutExecutorFact(d),
    files: Array.isArray(view.files) ? view.files.filter((p) => typeof p === 'string') : null }
}
// THE EXECUTOR ON DISK (#801, OBS-1361-C), as the helper read it out of the checkout's
// own .claude/workflows/close-out.js: { present:false } = the bundle has no such fact
// (a helper older than 2.3); { absent:true } = the checkout carries no close-out.js;
// { version } = the constant it holds ('' when it holds none: an older copy).
const closeoutExecutorFact = (d) => {
  const e = d && d.executor
  if (!e || typeof e !== 'object') return { present: false }
  return { present: true, path: typeof e.path === 'string' ? e.path : '', absent: e.absent === true,
    version: typeof e.version === 'string' ? e.version : '', error: typeof e.error === 'string' ? e.error : '' }
}
// Pure: the running version against the checkout's copy. ok:false fails the run.
const closeoutExecutorCheck = (running, fact) => {
  const relaunch = (p) => ` Re-launch with Workflow({ scriptPath: "${p || '<checkout>/.claude/workflows/close-out.js'}", args }) — ` +
    'Workflow({ name: "close-out" }) loads the MAIN checkout\'s copy, which can lag the checkout this close-out is for (#801).'
  const f = fact || { present: false }
  if (!f.present) {
    return { ok: false, evidence: `the inputs bundle does not say which close-out.js the checkout carries (its ${CLOSEOUT_INPUTS_SH} is older than ` +
      `2.3, the one vended with close-out.js ${running}), so this run cannot confirm it is the checkout's executor. Vend the pair together (claude-md/VENDED.tsv).` + relaunch('') }
  }
  if (f.error) return { ok: false, evidence: `the helper could not read the checkout's close-out.js at ${f.path || '<unknown>'}: ${f.error}.` + relaunch(f.path) }
  // No copy in the checkout: there is no "repo's own" executor to prefer, so nothing to compare.
  if (f.absent) return { ok: true, evidence: `the checkout carries no ${f.path || '.claude/workflows/close-out.js'}; ran close-out.js ${running}.` }
  if (f.version !== running) {
    return { ok: false, evidence: `STALE EXECUTOR: this run is close-out.js ${running}, but the checkout's own copy at ${f.path} is ` +
      `${f.version ? f.version : 'a version older than the executor check (no CLOSEOUT_EXECUTOR_VERSION)'}. Nothing this run judged is certified.` + relaunch(f.path) }
  }
  return { ok: true, evidence: `close-out.js ${running} is the checkout's own copy (${f.path}).` }
}
// THE HANDOFF, CHECKED (LCX 1.9h item 3). A path is copied with cp, so the branch
// file must hash like the source; a delta is appended, so the branch file must END
// with it. Pure: the bundle's hashes in, a verdict out. null = nothing to check.
const closeoutHandoffCheck = (o, judged) => {
  if (!o || (!o.handoffPath && !(typeof o.handoffDelta === 'string' && o.handoffDelta.trim()))) return null
  const h = judged && judged.handoff
  const hp = (h && typeof h.path === 'string' && h.path) || 'docs/orchestration/records/handoff/<branch-slug>.md'
  if (!h || h.exists !== true) return { ok: false, evidence: `${hp} does not exist on the branch, so the supplied HANDOFF was not filed.` }
  if (o.handoffPath) {
    if (judged.handoffSourceError) return { ok: false, evidence: `the HANDOFF source could not be read by the helper: ${judged.handoffSourceError}` }
    // RAW bytes, not the canonical text (codex r1 on #577): cp is byte-exact, so the
    // check can be too, and "byte-identical" is then what it says.
    return h.sourceRawSha256 && h.sourceRawSha256 === h.rawSha256
      ? { ok: true, evidence: `${hp} is byte-identical to ${o.handoffPath} (raw sha256 ${h.rawSha256.slice(0, 12)}…).` }
      : { ok: false, evidence: `${hp} on the branch is NOT the file at ${o.handoffPath} (raw sha256 ${String(h.rawSha256 || 'unread').slice(0, 12)}… vs ${String(h.sourceRawSha256 || 'unread').slice(0, 12)}…). Copy it with cp; never retype it.` }
  }
  const want = closeoutSha256(closeoutCanonText(o.handoffDelta))
  // ...and nothing before it was removed (codex r2 on #577): the file must still START
  // with the merge base's HANDOFF. A file overwritten with just the delta ends with it too.
  if (h.basePrefixOk !== true) {
    return { ok: false, evidence: `${hp} does not start with the merge base's copy of that record (or that could not be read): the section is ADDED, and nothing already there may change.` }
  }
  return h.tailSha256 === want
    ? { ok: true, evidence: `${hp} ends with the supplied section, byte for byte.` }
    : { ok: false, evidence: `${hp} does NOT end with the supplied section exactly (its last bytes hash differently). Write the section, unchanged, into the record.` }
}

// CLOSEOUT-ARGS-PURE-END

const opts = normalizeCloseoutArgs(args)

// ── CLOSEOUT-MODE-PURE (#139) ───────────────────────────────────────────────
// Self-contained (no workflow globals / no I/O); node-sliceable and behaviorally
// tested in .claude/hooks/tests/run.sh. Decides which steps FILE caller-composed
// content vs. DERIVE it, and the resulting reasoning effort. FILER MODE (decisions
// + handoff supplied) means the agent only appends provided text, so it runs at low
// effort; metaChore also runs low. Anything not supplied keeps the derive-path.
// CLOSEOUT-MODE-PURE-START — keep runnable in isolation: only const + a pure function.
const closeoutPlan = (o) => {
  const rv = o && o.reviewVerdict
  // POST (2026-09-26) files nothing: its records merged inside the work PR, so the
  // agent only runs the gallery step and the PM flip — mechanical, so low effort.
  if (o && o.mode === 'post') {
    return { filed: { review: !!(rv && (rv.url || rv.block)), decisions: false, observations: false, handoff: false },
             filerMode: false, effort: 'low', mode: 'post' }
  }
  // { filedElsewhere } counts as filed: the caller composed the answer ("they are in
  // <where>"), so there is nothing left to derive (LCX 1.9h).
  const given = (v) => Array.isArray(v) || !!(v && typeof v === 'object' && typeof v.filedElsewhere === 'string' && v.filedElsewhere.trim())
  const filed = {
    review: !!(rv && (rv.url || rv.block)),
    decisions: !!(o && given(o.decisions)),
    observations: !!(o && given(o.observations)),
    // A delta or a path (LCX 1.9h) — never the whole file inline.
    handoff: !!(o && ((typeof o.handoffDelta === 'string' && o.handoffDelta.trim().length > 0) ||
                      (typeof o.handoffPath === 'string' && o.handoffPath.length > 0))),
  }
  // Filer mode = the two heavy judgment steps (DECISIONS + HANDOFF) are supplied, so
  // there is no re-derivation left to reason about → low effort. metaChore is also low
  // (3 steps SKIPPED, the rest mechanical). Otherwise default effort (the judgment
  // there is worth the tokens).
  const filerMode = filed.decisions && filed.handoff
  const effort = ((o && o.metaChore) || filerMode) ? 'low' : undefined
  // The run's reported mode (in the pure region so it is testable, not just derived
  // inline at the return): 'filer' when the judgment was pre-composed, else 'meta-chore'
  // or 'derive' (the expensive path). Surfaces a silent fall-back to derive.
  const mode = filerMode ? 'filer' : ((o && o.metaChore) ? 'meta-chore' : 'derive')
  return { filed, filerMode, effort, mode }
}
// CLOSEOUT-MODE-PURE-END

// ── CLOSEOUT-REVIEWGATE-PURE (#324) ─────────────────────────────────────────
//
// STEP 1 WAS A SUBAGENT JUDGMENT, AND IT JUDGED IDENTICAL EVIDENCE BOTH WAYS.
// Measured on two consecutive PRs an hour apart with this file unchanged: same
// route (TYPO/DOC), same comment set (one SELF-REVIEW-VERDICT, zero
// REVIEW-VERDICT, zero CODEX-VERDICT) — one run FAILED the step, the other
// returned ALREADY_DONE. The passing run's own evidence string said there was
// "ZERO REVIEW-VERDICT and ZERO CODEX-VERDICT on this PR". It saw exactly what
// the other refused on, disclosed it, and passed the step anyway.
//
// The pass is the defect, not the reassuring result. A strict gate blocks work
// and you find out; an inconsistent one sometimes ADMITS WHAT IT SHOULD REFUSE.
//
// Root cause: the step emitted an instruction and accepted the agent's
// self-report. `status` and `evidence` are free-form fields in the returned
// schema and NOTHING validated either. So both the REQUIREMENT and its
// SATISFACTION move here: the requirement is derived from the diff, the
// satisfaction is computed from the comment text, and the agent's reported
// status for this step is OVERRIDDEN by this result rather than trusted.
// Route-deriving the requirement while leaving the CHECK to a subagent fixes
// half of it — the agent could still report ALREADY_DONE on a PR carrying
// nothing.
//
// Pure by construction: the I/O (gh, the router) happens in the caller and the
// results are passed in, so this is node-sliceable and offline-testable.
// CLOSEOUT-REVIEWGATE-PURE-START — keep runnable in isolation: only const + pure functions.

// THE MARKER CLASS, DELIMITED (#322). The token must be followed by whitespace
// or end-of-line, which is what separates the real artifact from two lookalikes
// that must NOT satisfy the step:
//   <!-- SELF-REVIEW-VERDICT …   a self-review, not the adversarial artifact
//   <!-- REVIEW-VERDICT-NOT-RUN  an explicit statement that it did NOT run
// Both appear in the field. An undelimited substring test accepts the second and
// (depending on anchoring) the first.
const CLOSEOUT_REVIEW_MARKER = /<!-- REVIEW-VERDICT(\s|$)/m
const CLOSEOUT_CODEX_MARKER  = /<!-- CODEX-VERDICT(\s|$)/m

// closeoutReviewGate({ routerOk, rigor, requiredReviewer, comments, ludicrous })
//   routerOk         — did the route derivation SUCCEED (exit 0, parseable)?
//   rigor            — the derived rigor, or '' when unknown
//   requiredReviewer — 'review-adversarial' | 'codex-review' | '' (unknown)
//   comments         — the PR's comment bodies, concatenated; '' when unreadable
// Returns { status, required, evidence, blocking }.
const closeoutReviewGate = (input) => {
  const i = input || {}
  const comments = typeof i.comments === 'string' ? i.comments : ''
  const hasReview = CLOSEOUT_REVIEW_MARKER.test(comments)
  const hasCodex  = CLOSEOUT_CODEX_MARKER.test(comments)
  const found = hasReview ? 'REVIEW-VERDICT' : (hasCodex ? 'CODEX-VERDICT' : 'none')

  // CLASS VEND (#856): an affirmative, judged vend fact (closeoutVendFact) owes no review.
  // It is decided FIRST, as the merge gate decides it: the class outranks any block left
  // on the PR. Anything else (no fact, a refused one) falls through to the rules below,
  // unchanged; a refused fact only adds its reason to a FAILED step's evidence.
  const vend = i.vend && typeof i.vend === 'object' ? i.vend : null
  if (vend && vend.ok === true && typeof vend.evidence === 'string') {
    return { status: 'SKIPPED_PER_CANON', required: 'none (class vend)', blocking: false,
             evidence: `${vend.evidence}. Every changed file is canon's blob at that canon commit, which was canon main's tip when the PR merged ` +
                       `(the merge gate's class, #806; decided again here by canon's classifier from the canon clone, #856). Nothing to verify; this is not a deviation.` }
  }
  const notVend = vend && vend.ok === false && typeof vend.evidence === 'string' ? ` (${vend.evidence}.)` : ''

  // A LEDGERED LUDICROUS MERGE (#613): no verdict, by design, and the debt is with the
  // sweep. Non-blocking, and never FAILED, so step 8 queues no second copy of it. A
  // verdict that IS present is judged below as usual; rigor none keeps its exemption.
  const led = i.ludicrous && typeof i.ludicrous === 'object' ? i.ludicrous : null
  if (!hasReview && !hasCodex && led && led.ok === true && !(i.routerOk && i.rigor === 'none')) {
    return { status: 'LEDGERED_FOR_SWEEP', required: 'the ludicrous sweep review', blocking: false,
             evidence: `${led.evidence}. No verdict is owed at close-out; the review is owed to declaration.sh sweep, which still lists this PR.` }
  }

  // FAIL-CLOSED. Every way of not knowing leaves the requirement standing. This
  // step is the close-out's proof that a review happened; "I could not tell"
  // must never read as "none was needed". Note the asymmetry with rigor=none
  // below: that is an AFFIRMATIVE derivation, this is its absence.
  //
  // NAMED, NOT "UNDETERMINED" (#555). When the derivation FAILED and its error is
  // known (a timeout, a router exit code, gh failing), that error is the requirement
  // field, so the run report and any queued finding say WHY the requirement is
  // unknown. "undetermined" is kept only for a caller that could not say.
  if (!i.routerOk || !i.rigor) {
    const err = typeof i.routerError === 'string' && i.routerError.trim() ? i.routerError.trim() : ''
    const required = err ? `derivation failed: ${err}` : 'undetermined'
    return hasReview || hasCodex
      ? { status: 'ALREADY_DONE', required, blocking: false,
          evidence: `route could NOT be derived${err ? ` (${err})` : ''}, so the requirement stands; a ${found} block is present and satisfies it.` }
      : { status: 'FAILED', required, blocking: true,
          evidence: `route could NOT be derived (${err || 'router/gh/jq unavailable or unparseable'}) AND no verdict block is present. ` +
                    'Refusing to treat an underivable requirement as no requirement — post a verdict, or fix the derivation.' + notVend +
                    (led ? ` (A ludicrous ledger entry was found but does not stand in: ${led.evidence}.)` : '') }
  }

  // THE EXEMPTION, AND IT IS DELIBERATELY KEYED ON `none` ALONE (#324).
  //
  // NOT on `standard`. #324's reviewer rule ("adversarial iff rigor:full") would
  // read as exempting standard too, and that is the one reading this must not
  // take: STANDARD FEATURE is the CATCH-ALL for every file matching no table row
  // — 27% of files by #324's own measurement, including packages/uphold and
  // .github/workflows — and admin-merge-gate still demands an artifact there.
  // Exempting it here would put close-out and the merge gate back into
  // disagreement, which is the DEADLOCK this change exists to remove, pointed
  // the other way. What runs at `standard` is a lighter reviewer, not no
  // reviewer, and the artifact is still owed.
  if (i.rigor === 'none') {
    return { status: 'SKIPPED_PER_CANON', required: 'none', blocking: false,
             evidence: 'the diff derives rigor `none` (docs-only / UI-only), so no adversarial or codex review is owed ' +
                       '(#324: adversarial runs iff rigor is `full`). Nothing to verify; this is not a deviation.' }
  }

  if (!hasReview && !hasCodex) {
    return { status: 'FAILED', required: i.requiredReviewer || 'a verdict block', blocking: true,
             evidence: `rigor \`${i.rigor}\` requires a posted verdict block and NONE is present on the PR ` +
                       '(matched neither `<!-- REVIEW-VERDICT` nor `<!-- CODEX-VERDICT`, delimited per #322). ' +
                       'A SELF-REVIEW-VERDICT does not satisfy this.' + notVend +
                       (led ? ` A ludicrous ledger entry was found but does not stand in: ${led.evidence}.` : '') }
  }

  // A REVIEW-VERDICT is ALWAYS accepted as the stronger artifact; the converse
  // does not hold. Same one-way rule admin-merge-gate §4a-bis enforces, and it is
  // stated in both places because the two must not drift.
  if (i.requiredReviewer === 'review-adversarial' && !hasReview) {
    return { status: 'FAILED', required: 'review-adversarial', blocking: true,
             evidence: 'the PR carries a CODEX-VERDICT but the route requires the full adversarial review. ' +
                       'A codex pass does not stand in for it (a REVIEW-VERDICT would satisfy a codex requirement).' }
  }

  return { status: 'ALREADY_DONE', required: i.requiredReviewer || `rigor ${i.rigor}`, blocking: false,
           evidence: `a ${found} block is present on the PR and satisfies the derived requirement (rigor \`${i.rigor}\`).` }
}
// CLOSEOUT-REVIEWGATE-PURE-END
const plan = closeoutPlan(opts)

phase('Close-out')

// CONSENT (OBS-157). Read the marker off disk. No agent.
//
// The first cut of this used a probe AGENT, on the belief that workflow scripts
// cannot touch the filesystem. That belief was wrong — `require('fs')` is used by
// two merged executors in this same directory (review-adversarial.js:678,
// codex-review.js:169) — and the mistake was not free. It put a bare
// `await agent({schema})` ahead of all seven close-out steps, and a bare schema
// call does NOT return null when it cannot satisfy its schema: it THROWS. Proven
// twice over — by disassembly of the installed CLI, and by a run in this repo that
// died on "StructuredOutput retry cap (5) exceeded" before a single agent finished.
// So the probe was a hard single point of failure guarding a step whose whole
// purpose is to do LESS, and the comment claiming it failed closed was false.
//
// A file read has none of that. It is deterministic, free, offline-testable, and
// cannot abort the run: every failure path — absent, unreadable, a directory,
// permission denied — lands in the catch and returns the same not-granted shape.
// ── DERIVED FACTS (#324) ────────────────────────────────────────────────────
//
// A STATUS FIELD IS WHERE A WRONG PREMISE HIDES; THE EVIDENCE FIELD IS WHERE IT
// IS VISIBLE. Measured in the field: a close-out run reported step 6 as
// "LOCAL ONLY … branch claude/vibrant-lewin-c5fc02 is 1 ahead of origin/main and
// has no remote ref". The commit it called local-only was the open PR's head,
// pushed before the run started, and the branch name it cited was not the
// branch. The run still reached the RIGHT verdict — which is why it survived:
// nobody audits the reasoning of a run that agreed with them. A sibling run on
// the same premise reached the OPPOSITE verdict an hour earlier.
//
// So facts about this repository are DERIVED here and handed to the executor as
// givens, rather than left for it to narrate. The branch name is read, not
// recalled; "is this trail on a remote" is `git branch -r --contains`, not a
// sentence.
// `input`, when given, is the command's stdin. Data from outside (a PR's file
// names) travels THERE, never into `cmd`: JSON.stringify is not shell quoting —
// a file named `$(cmd)` still expands inside its double quotes (#656 review).
const closeoutSh = (cmd, input) => {
  try {
    const out = require('child_process').execSync(cmd, {
      encoding: 'utf8', stdio: [input === undefined ? 'ignore' : 'pipe', 'pipe', 'ignore'],
      ...(input === undefined ? {} : { input }),
      // maxBuffer: execSync defaults to 1MB and THROWS past it. `gh pr view
      // --json comments` on a PR carrying several long review write-ups exceeds
      // that easily — this repo has single comments in the tens of KB and PRs
      // with dozens. At the default, such a PR throws, lands in the catch, and
      // step 1 reports FAILED *because the verdict was too long to read*.
      // Fail-closed is right when we cannot see; being unable to see because the
      // evidence was large is not that.
      maxBuffer: 16 * 1024 * 1024,
      // timeout: these run synchronously before the executor starts, so a hung
      // gh call hangs the whole close-out. A timeout throws -> ok:false ->
      // requirement stands, which is the safe direction.
      timeout: 60000,
    })
    return { ok: true, out: String(out).trim() }
  } catch (e) {
    // NOT a swallow. The failure is RECORDED as ok:false and every consumer
    // below treats it as "unknown", never as a convenient falsy "no". A
    // fail-closed producer plus a consumer that discards the status is still a
    // fail-open check (#253).
    return { ok: false, out: '' }
  }
}

// THE QUEUE LOCK, from the probe arm (tests / a future runtime with fs). The same
// mkdir lock and owner-file shape as closeout-inputs.sh, retried 10 × 0.5 s; a lock that
// stays held means NOT written, and the run hands the append back (carryAppend) instead.
// #671 (LAWAP 3.0): the ids are ALLOCATED UNDER THE LOCK. The old signature took the
// finished text, whose ids came from a read made before the lock — so a writer that
// appended C77-2 in between had it allocated again. `build(cur)` gets the queue as it is
// NOW, under the lock, and returns { text, added } (or null: unreadable, write nothing).
// Returns that { added } on success, null otherwise. An owner file that cannot be written
// releases the lock it just made, instead of leaving a lock nobody can identify.
const closeoutLockedAppend = (carryPath, build) => {
  const fs = require('fs'), path = require('path'), os = require('os')
  const lock = carryPath + '.lock'
  try { fs.mkdirSync(path.dirname(carryPath), { recursive: true }) } catch (_) { return null }
  for (let t = 0; t < 10; t++) {
    try { fs.mkdirSync(lock) } catch (e) {
      if (!e || e.code !== 'EEXIST') return null
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 500)
      continue
    }
    const token = `${process.pid}-${Math.random().toString(36).slice(2)}-${Math.floor(Date.now() / 1000)}`
    let owned = false
    try {
      fs.writeFileSync(path.join(lock, 'owner'), `${process.pid} ${os.hostname()} append ${Math.floor(Date.now() / 1000)} ${token}\n`)
      owned = true
      const cur = fs.existsSync(carryPath) ? fs.readFileSync(carryPath, 'utf8') : ''
      const b = build(cur)
      if (!b || typeof b.text !== 'string') return null
      if (b.text) fs.appendFileSync(carryPath, (cur && !cur.endsWith('\n') ? '\n' : '') + b.text, 'utf8')
      return { added: b.added || [] }
    } catch (_) { return null } finally {
      try {
        if (!owned || fs.readFileSync(path.join(lock, 'owner'), 'utf8').trim().endsWith(token)) fs.rmSync(lock, { recursive: true, force: true })
      } catch (_) { /* gone */ }
    }
  }
  return null
}

// git through an argv, never a shell string: the target worktree path is a caller
// value, and on this machine it contains a space. Same ok/out contract as closeoutSh.
// Only the trailing line ending(s) are dropped, never other whitespace: a path can
// end in a space on POSIX, and `git status --porcelain` lines START with one
// (#435 review round 4).
const closeoutGitRaw = (argv) => {
  try {
    const out = require('child_process').execFileSync('git', argv, {
      encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'], maxBuffer: 16 * 1024 * 1024, timeout: 60000,
    })
    return { ok: true, out: String(out).replace(/(\r?\n)+$/, '') }
  } catch (e) {
    return { ok: false, out: '' }
  }
}
// pinned to the target worktree when one is named, else the session checkout
const closeoutGit = (...a) => closeoutGitRaw(closeoutGitArgs(opts, ...a))

// These read the TARGET worktree when one is named (2026-09-26), the session
// checkout otherwise — the session cwd is often the main checkout, not the
// close-out's home, because workflow executors load from there.
const branchProbe = closeoutGit('rev-parse', '--abbrev-ref', 'HEAD')
const headProbe   = closeoutGit('rev-parse', 'HEAD')
const remoteProbe = headProbe.ok ? closeoutGit('branch', '-r', '--contains', headProbe.out) : { ok: false, out: '' }
const derivedFacts = closeoutDerivedFacts(opts, branchProbe, headProbe, remoteProbe)

// A NAMED target is verified HERE, by the script, before any agent is spawned. A
// mismatch is BLOCKED with nothing written — the close-out never lands on a branch
// the caller did not name, and nothing is switched to make it fit.
const targetIdent = opts.targetWorktree ? {
  top: closeoutGit('rev-parse', '--show-toplevel'),
  common: closeoutGit('rev-parse', '--path-format=absolute', '--git-common-dir'),
  // the SESSION's repository — deliberately not pinned to the target
  sessionCommon: closeoutGitRaw(['rev-parse', '--path-format=absolute', '--git-common-dir']),
} : undefined
// WHERE THE RUNTIME CANNOT PROBE (no `require`, OBS-254): the pre-agent target check
// needs a working `git rev-parse`, so in production a NAMED target was BLOCKED on
// every run — the same root cause as #375, one function over. There it stands down,
// and says so; prep's transcribed headBranch is judged against the PR's head after
// the run, and post writes no repo file, so nothing lands unverified.
const canProbeTarget = typeof require === 'function'
const targetCheck = canProbeTarget ? closeoutTargetCheck(opts, branchProbe, targetIdent)
  : { ok: true, evidence: closeoutHasTarget(opts)
      ? 'a target was named, but this runtime cannot run git before the agent (no require, OBS-254); it is instructed to the agent, and prep\'s transcribed branch is judged after the run.'
      : '' }
// A BLOCKED run, before any agent: nothing written.
const closeoutBlocked = (evidence, next) => ({
  pr: opts.pr,
  head: opts.noPr ? (opts.head || null) : undefined,
  runDate: (opts && opts.runDate) || null,
  stage: opts.mode,
  mode: plan.mode,
  filed: plan.filed,
  verdict: `BLOCKED — ${evidence}`,
  steps: [{ name: 'TARGET', status: 'FAILED', evidence }],
  failed: [{ name: 'TARGET', status: 'FAILED', evidence }],
  deviations: [],
  unreportedSteps: closeoutRequiredSteps(opts.mode),
  nextSteps: next,
})
if (!targetCheck.ok) {
  log(`step 0 target check: BLOCKED — ${targetCheck.evidence}`)
  return closeoutBlocked(targetCheck.evidence,
    'Nothing was written. Fix the target (put the worktree on the named branch, or name the right worktree/branch) and re-run the close-out. Do NOT clear .claude/pending-closeout — this merge\'s close-out has not happened.')
}
if (targetCheck.evidence) log(`step 0 target check: ${targetCheck.evidence}`)

// ── WHICH ARM RUNS (OBS-254, #375, OBS-286) ─────────────────────────────────
// The workflow runtime has no `require`, so in production the probes below all
// answer "could not tell" and the TRANSCRIBED-EVIDENCE arm is the check. Where
// `require` exists (tests, a future runtime) the probes run FIRST and can refuse
// before any agent writes; the transcript is judged either way.
const canProbe = typeof require === 'function'
log(canProbe
  ? 'runtime: require available — the probes run before the agent, and the inputs bundle is judged after.'
  : 'runtime: NO require (OBS-254) — the script cannot run git or gh; the agent runs closeout-inputs.sh, and code checks its sha256 and judges it after the run.')

const commonProbe = closeoutGitRaw(['rev-parse', '--path-format=absolute', '--git-common-dir'])
const probeCarryPath = commonProbe.ok ? closeoutCarryPath(commonProbe.out) : ''
const probeCarryRead = canProbe ? readCarry(probeCarryPath) : { read: false, text: null, error: 'no require in this runtime' }
const probeCarry = probeCarryRead.read ? parseCarry(probeCarryRead.text) : null

// args.carry (LCX 1.9h): the queue's bytes as `closeout-inputs.sh carry` read them,
// already checked against their sha256 by the normalizer. Its entries are what the
// prep prompt lists, so the agent never reads — or retypes — the queue itself. A
// copy that hashes correctly IS the file, so a parse failure here is a malformed
// queue on disk, refused before anything is written.
const carryArg = closeoutCarryArg(opts.carry)
let queued
if (carryArg.supplied) {
  const pc = carryArg.absent ? { ok: true, entries: [] } : parseCarry(carryArg.text)
  if (!pc.ok) {
    const why = `args.carry matches its sha256, so it IS the queue on disk — and that queue is malformed: ${pc.error}`
    log(`carry: BLOCKED — ${why}`)
    return closeoutBlocked(why, 'Nothing was written. Repair <git-common-dir>/lettuce/closeout-carry (append-only JSONL, one { id, pr, date, finding } per line), then re-run with a fresh args.carry.')
  }
  queued = pc.entries
  log(`carry: ${pc.entries.length} queued finding(s), read by code from args.carry (sha256 verified).`)
}

// ── PREP: refuse up front where the probes CAN see ──────────────────────────
let prepPending = null   // null = the script could not see the queue before the agent
if (opts.mode === 'prep' && canProbe) {
  let prInfo = null
  if (opts.noPr) {
    // No PR to read: the head is the checkout's branch, the base is args.base VERBATIM.
    prInfo = { state: 'OPEN', headRefName: opts.head || (branchProbe.ok ? branchProbe.out.trim() : ''), baseRef: opts.base }
  } else {
    const prProbe = closeoutSh(`gh pr view ${opts.pr} --json state,headRefName,baseRefName`)
    try { prInfo = prProbe.ok ? JSON.parse(prProbe.out) : null } catch (_) { prInfo = null }
    if (prInfo) prInfo.baseRef = `origin/${prInfo.baseRefName}`
  }
  const here = branchProbe.ok ? branchProbe.out.trim() : ''
  if (prInfo && (prInfo.state !== 'OPEN' || prInfo.headRefName !== here)) {
    const why = prInfo.state !== 'OPEN'
      ? `PR #${opts.pr} is ${prInfo.state}, not OPEN — prep runs BEFORE the merge; after it, run mode "post"`
      : `${opts.targetWorktree ? 'the target worktree' : 'this checkout'} is on \`${here || 'an unreadable branch'}\`, not ${closeoutPrRef(opts)}'s head branch \`${prInfo.headRefName}\``
    log(`prep: BLOCKED — ${why}`)
    return closeoutBlocked(why, 'Nothing was written. Prep writes on the work PR\'s own head branch: check it out there (or name that worktree with targetWorktree) and re-run.')
  }
  if (prInfo && probeCarry && probeCarry.ok) {
    const baseLog = closeoutObsAt(prInfo.baseRef)
    if (baseLog.ok) {
      const onBase = carriedIds(baseLog.out)
      prepPending = carryPending(probeCarry.entries, onBase)
      const carryCheck = carryPrepCheck(prepPending, opts.carryFiled, onBase)
      log(`prep carry check (probed): ${carryCheck.ok ? 'OK' : 'BLOCKED'} — ${carryCheck.evidence}`)
      if (!carryCheck.ok) return closeoutBlocked(carryCheck.evidence, 'Nothing was written. File every queued finding (carryFiled) and re-run prep.')
    }
  }
}

// THE BASE'S OBSERVATIONS (#862): the frozen log plus every records/observations/ file at
// <ref>. Not ok when the listing or any file fails to read: a partial set would call a
// filed id pending (or the reverse). An absent frozen log is empty, as it always was.
function closeoutObsAt (ref) {
  const parts = []
  const legacy = closeoutGit('show', `${ref}:${CLOSEOUT_LEGACY.observations}`)
  if (legacy.ok) parts.push(legacy.out)
  else if (closeoutGit('cat-file', '-e', `${ref}:${CLOSEOUT_LEGACY.observations}`).ok) return { ok: false, out: '' }
  const ls = closeoutGit('ls-tree', '-r', '--name-only', ref, '--', `${CLOSEOUT_REC_DIR}/observations/`)
  if (!ls.ok) return { ok: false, out: '' }
  for (const f of ls.out.split('\n').map((l) => l.trim()).filter((l) => closeoutIsRec(l, 'observations'))) {
    const r = closeoutGit('show', `${ref}:${f}`)
    if (!r.ok) return { ok: false, out: '' }
    parts.push(r.out)
  }
  return { ok: true, out: parts.join('\n') }
}

// ── POST: the probe arm, where it can run ───────────────────────────────────
// #375's hard failure lived here: `require('fs').existsSync(routerPath)` ran
// unguarded, so the executor died before step 1 in the real runtime. Every probe
// below is now behind `canProbe`.
let reviewGate = null
let artifacts = null
let probeVend = null
if (opts.mode === 'post' && canProbe) {
  const routerPath = '.claude/hooks/route-from-diff.sh'
  let rgRouterOk = false, rgRigor = '', rgRequired = '', rgError = 'route-from-diff.sh not found'
  if (require('fs').existsSync(routerPath)) {
    const files = closeoutSh(`gh api --paginate "repos/{owner}/{repo}/pulls/${opts.pr}/files?per_page=100" --jq '.[] | .filename, (.previous_filename // empty)'`)
    rgError = 'gh pr diff failed or listed no files'
    if (files.ok && files.out) {
      const routed = closeoutSh(`bash ${routerPath} --stdin`, files.out + '\n')
      rgError = 'route-from-diff.sh failed or timed out'
      if (routed.ok && routed.out) {
        try {
          const j = JSON.parse(routed.out)
          // `unresolved:true` is the router's fail-CLOSED payload — never an exemption.
          if (j && j.requires && !j.unresolved) { rgRouterOk = true; rgRigor = String(j.requires.rigor || ''); rgError = '' }
          else rgError = 'the router returned its fail-closed "unresolved" payload'
        } catch (e) { rgRouterOk = false; rgError = 'route-from-diff.sh printed unparseable output' }
      }
    }
  }
  const reviewerProbe = closeoutSh(`bash .claude/hooks/per-pr-reviewer.sh --pr ${opts.pr}`)
  if (reviewerProbe.ok) {
    const m = reviewerProbe.out.match(/^per-pr-reviewer=([a-z-]+)/m)
    if (m) rgRequired = m[1]
  }
  // headRefName (#671, LMZ 1.99m): the §14 matcher accepts a no-PR prep's slug record
  // only by the head branch, so a probe that did not ask for it reported that record missing.
  const viewProbe = closeoutSh(`gh pr view ${opts.pr} --json state,files,body,headRefName,headRefOid,baseRefName,mergedAt`)
  let view = null
  try { view = viewProbe.ok ? JSON.parse(viewProbe.out) : null } catch (_) { view = null }
  // #856: the vend class, as the bundle arm reads it (the helper's `vend` mode).
  { const vp = closeoutSh(`bash ${CLOSEOUT_INPUTS_SH} vend --pr ${opts.pr}`)
    let vj
    try { vj = vp.ok ? JSON.parse(vp.out) : { ok: false, why: `${CLOSEOUT_INPUTS_SH} vend failed` } } catch (_) { vj = { ok: false, why: `${CLOSEOUT_INPUTS_SH} vend printed unparseable output` } }
    probeVend = closeoutVendFact(vj, opts.pr, view)
    // #953: what the probe learned goes into the step-3 text (galleryStepText reads it).
    if (probeVend) opts.classVend = probeVend.ok === true
    if (probeVend) log(`vend class (probed): ${probeVend.ok ? 'VEND' : 'not vend'} — ${probeVend.evidence}`) }
  // #801: the PR the caller says holds the records, read the same way.
  let probeRecords = null
  if (opts.recordsPr != null) {
    const rp = closeoutSh(`gh pr view ${opts.recordsPr} --json state,files,body,title,baseRefName,mergedAt`)
    let rj = null
    try { rj = rp.ok ? JSON.parse(rp.out) : null } catch (_) { rj = null }
    probeRecords = rj ? { ok: Array.isArray(rj.files), state: rj.state, baseRefName: rj.baseRefName || '', mergedAt: rj.mergedAt || '',
      mentionsPr: closeoutMentionsPr(`${rj.title || ''}\n${rj.body || ''}`, opts.pr),
      files: Array.isArray(rj.files) ? rj.files.map((f) => f.path) : null } : { ok: false, error: `gh pr view ${opts.recordsPr} failed` }
  }
  const commentsProbe = closeoutSh(`gh pr view ${opts.pr} --json comments -q .comments[].body`)
  if (commentsProbe.ok) {
    // An inline verdict in the PR body counts (LCX 1.9h), as it does in the bundle arm.
    reviewGate = closeoutReviewGate({ routerOk: rgRouterOk, rigor: rgRigor, requiredReviewer: rgRequired, routerError: rgError, vend: probeVend,
      comments: commentsProbe.out + '\n' + ((view && typeof view.body === 'string') ? view.body : '') })
    log(`step 1 review gate (probed): status=${reviewGate.status} required=${reviewGate.required} — ${reviewGate.evidence}`)
  }
  if (view) {
    artifacts = closeoutArtifactCheck({ ok: true, pr: opts.pr, state: view.state, body: view.body, metaChore: !!opts.metaChore,
      headRefName: typeof view.headRefName === 'string' ? view.headRefName : '',
      baseRefName: typeof view.baseRefName === 'string' ? view.baseRefName : '', recordsPr: opts.recordsPr, records: probeRecords, vend: probeVend,
      mergedAt: typeof view.mergedAt === 'string' ? view.mergedAt : '',
      files: Array.isArray(view.files) ? view.files.map((f) => f.path) : null })
    log(`step 2 artifacts (probed): status=${artifacts.status} — ${artifacts.evidence}`)
  }
}

log(galleryConsentLog())

const EVIDENCE_FIELDS = CLOSEOUT_EVIDENCE_FIELDS[opts.mode]
const STEPS_SCHEMA = {
  type: 'object', required: ['steps', 'evidence'],
  properties: {
    steps: {
      type: 'array',
      items: {
        type: 'object', required: ['name', 'status', 'evidence'],
        properties: {
          name: { type: 'string' },
          // DEVIATION_LOGGED: the step's deliverable is blocked by an external
          // dependency (e.g. gallery unreachable) — sanctioned ONLY for the gallery
          // step, enforced below; FAILED blocks.
          status: { type: 'string', enum: ['DONE', 'ALREADY_DONE', 'SKIPPED_PER_CANON', 'DEVIATION_LOGGED', 'FAILED'] },
          evidence: { type: 'string' },
        },
      },
    },
    // The verbatim command outputs code judges (closeoutJudgeEvidence).
    evidence: {
      type: 'object', required: EVIDENCE_FIELDS,
      properties: Object.fromEntries(EVIDENCE_FIELDS.map((k) => [k, { type: 'string' }])),
    },
  },
}

const result = await agent(
  (opts.mode === 'prep'
    ? `Run the PRE-MERGE close-out (prep) for ${opts.noPr ? closeoutPrRef(opts) + ' (NO-PR PREP: the PR does not exist yet)' : `OPEN PR #${opts.pr}`}` + closeoutIdentity(opts) +
      '. The close-out rides IN the work PR (patterns/solo-dev-mode.md §"Merge discipline"): you write this PR\'s ' +
      'records on its own head branch so the final review covers them. Execute IN THIS ORDER and return concrete evidence ' +
      '(a repo file path or commit SHA) per step. "I did it" is not evidence.\n'
    : `Run the POST-MERGE close-out for PR #${opts.pr}` + closeoutIdentity(opts) +
      '. Its records merged inside the PR (prep), so this run only verifies, deposits, flips and queues. Execute IN THIS ' +
      'ORDER and return concrete evidence (URL or id) per step. "I did it" is not evidence.\n') +
    '\nFILER MODE (#139): where a step below says FILE, the working session has ALREADY composed the content and it is ' +
    'given to you inline — apply it EXACTLY and do NOT read the diff, the review, DECISIONS.md, or HANDOFF.md to ' +
    're-derive it. Only steps that say DERIVE take the read-and-reason path. Filing is an append/write, not a judgment.\n' +
    closeoutExecutorPreflight(opts) +
    closeoutBranchGuard(opts.pr, opts) +
    derivedFacts +
    (opts.mode === 'prep'
      ? closeoutPrepText(opts, plan, prepPending, undefined, queued)
      : '\n' +
        (reviewGate
          ? `1. REVIEW COMMENT: ALREADY COMPUTED — do not re-derive, do not re-judge.\n` +
            `     status:   ${reviewGate.status}\n     required: ${reviewGate.required}\n     evidence: ${reviewGate.evidence}\n` +
            `   Report step 1 with EXACTLY that status and evidence.\n`
          : `1. REVIEW COMMENT: the script COMPUTES this from the inputs bundle (comments, the PR body's verdict lines, the router\n` +
            `   and the reviewer, all read by ${CLOSEOUT_INPUTS_SH}) after you return. Report it DONE with evidence "computed by the script";\n` +
            `   your status is overwritten.\n`) +
        (opts.reviewVerdict && opts.reviewVerdict.block
          ? `   A verdict block WAS supplied to this run: if PR #${opts.pr} carries no \`<!-- REVIEW-VERDICT\` or \`<!-- CODEX-VERDICT\`\n` +
            `   block, post it as a comment NOW, BEFORE you run the inputs helper. Otherwise do not post it again.\n` +
            fenced(opts.reviewVerdict.block)
          : '') +
        (artifacts
          ? `2. ARTIFACTS: ALREADY COMPUTED from GitHub's file list — status ${artifacts.status}: ${artifacts.evidence}\n`
          : `2. ARTIFACTS: the script JUDGES this from the PR's file list in the inputs bundle after you return. Report it DONE with evidence "computed by the script".\n`) +
        (opts.recordsPr != null
          ? `   The caller says PR #${opts.pr}'s records merged in PR #${opts.recordsPr} (artifacts.filedElsewhere): the inputs command below reads that PR too. Do not judge it yourself.\n`
          : '') +
        '   Do NOT write any missing record now: there is no PR left to put it in.\n' +
        galleryStepFor(opts) +
        closeoutPmStep(opts) +
        `   ALSO put in that completion comment: the merge facts (commit, time, actor) from \`gh pr view ${opts.pr} --json mergeCommit,mergedAt,mergedBy\`, and ` +
        ((opts.postMergeFindings || []).length
          ? 'these post-merge findings, one per line, as the durable copy of the queue:\n' + fenced(opts.postMergeFindings.map((f) => f.text).join('\n'))
          : 'the line "post-merge findings, if any, are in the close-out run report".\n') +
        '8. QUEUE: done by the SCRIPT after you return. Report it DONE with evidence "computed by the script".\n') +
    closeoutEvidenceText(opts.mode, opts) +
    'Return the steps array and the evidence object. Any step you could not complete = FAILED with what blocked it — never silently omit.',
  // Cost dial (patterns/token-efficiency.md + #139): FILER MODE (caller supplied the
  // judgment content), meta/chore, and every POST run are LOW effort — there is no
  // re-derivation to reason about. A prep that still DERIVES its records keeps
  // default effort (the judgment there is worth the tokens). closeoutPlan() decides.
  { label: `close-out:${opts.mode}:${opts.noPr ? closeoutSlug(opts.head || 'no-pr') : `pr${opts.pr}`}`, schema: STEPS_SCHEMA, effort: plan.effort }
)

// DEVIATION_LOGGED is sanctioned ONLY for the GALLERY DEPOSIT step (the one
// step whose deliverable is external and never gates the markdown). The JSON
// schema can't express that scoping, so it's enforced here: on any other step
// the status is treated as FAILED.
const isGallery = s => s.name.toUpperCase().includes('GALLERY')
const steps = Array.isArray(result.steps) ? result.steps.filter((s) => s && typeof s.name === 'string') : []
// A COMPUTED step wins over whatever the executor reported for it, and is inserted
// if the executor omitted it — the answer is known, so an omission must not read
// as "unreported".
const overrideStep = (match, name, status, evidence) => {
  const i = steps.findIndex(match)
  if (i >= 0) {
    steps[i] = Object.assign({}, steps[i], { status,
      evidence: `${evidence} [status COMPUTED by close-out.js — not self-reported. Executor originally said: ${JSON.stringify(steps[i].status)}]` })
  } else {
    steps.push({ name, status, evidence: `${evidence} [COMPUTED by close-out.js; the executor omitted this step]` })
  }
}

// THE INPUTS BUNDLE, JUDGED (OBS-254 / #437's rule; LCX 1.9h).
const judged = closeoutJudgeEvidence(opts.mode, opts, result.evidence, carryArg)
if (!judged.ok) steps.push({ name: 'EVIDENCE', status: 'FAILED', evidence: judged.evidence })
log(`evidence: ${judged.ok ? 'present and parsed' : 'REJECTED — ' + judged.evidence}`)
{
  const raw = result && result.evidence && typeof result.evidence.inputs === 'string' ? result.evidence.inputs.replace(/\r/g, '') : ''
  const i = raw.replace(/^\s+/, '').indexOf('\n')
  if (i >= 0) log(`inputs: ${raw.replace(/^\s+/, '').slice(i + 1).replace(/\s+/g, '').length} bytes of ${CLOSEOUT_RELAY_BUDGET} (base64)`)
}
if (carryArg.supplied && carryArg.drained && carryArg.drained.length) log(`carry: the helper drained ${carryArg.drained.length} id(s) already CARRIED on origin's default branch: ${carryArg.drained.join(', ')}`)
if (carryArg.supplied && carryArg.drainError) log(`carry: the helper did not drain — ${carryArg.drainError}`)
if (judged.ok && judged.note) {
  log(`evidence: ${judged.note}`)
  steps.push({ name: 'INPUTS VERSION', status: 'DONE', evidence: `${judged.note} [COMPUTED by close-out.js]` })
}
// IS THIS THE CHECKOUT'S OWN EXECUTOR? (#801, OBS-1361-C). Judged from the bundle, in
// both modes; a mismatch fails the run, so neither verdict can certify a stale copy.
if (judged.ok) {
  const ex = closeoutExecutorCheck(CLOSEOUT_EXECUTOR_VERSION, judged.executor)
  log(`executor: ${ex.ok ? 'OK' : 'REFUSED'} — ${ex.evidence}`)
  if (!ex.ok) steps.push({ name: 'EXECUTOR', status: 'FAILED', evidence: `${ex.evidence} [COMPUTED by close-out.js]` })
}

let carryAppend = null
let carryNote = ''
if (opts.mode === 'post') {
  // STEP 1 — THE COMPUTED REVIEW RESULT WINS OVER WHAT THE EXECUTOR REPORTED (#324).
  if (!reviewGate) {
    reviewGate = closeoutReviewGate(judged.ok
      ? { routerOk: judged.routerOk, rigor: judged.rigor, requiredReviewer: judged.requiredReviewer, routerError: judged.routerError, comments: judged.comments, ludicrous: judged.ludicrous, vend: judged.vend }
      : { routerOk: false, rigor: '', requiredReviewer: '', routerError: 'the inputs bundle was rejected, so nothing was read', comments: '' })
  }
  overrideStep((s) => s.name.toUpperCase().includes('REVIEW') && !isGallery(s), 'REVIEW COMMENT', reviewGate.status, reviewGate.evidence)
  // STEP 2 — the records landed IN the merged PR.
  if (!artifacts) {
    artifacts = closeoutArtifactCheck(judged.ok
      ? { ok: judged.files !== null, pr: opts.pr, state: judged.pv.state, body: judged.pv.body, metaChore: !!opts.metaChore, files: judged.files,
          headRefName: typeof judged.pv.headRefName === 'string' ? judged.pv.headRefName : '',
          baseRefName: typeof judged.pv.baseRefName === 'string' ? judged.pv.baseRefName : '', recordsPr: opts.recordsPr, records: judged.records, vend: judged.vend,
          mergedAt: typeof judged.pv.mergedAt === 'string' ? judged.pv.mergedAt : '' }
      : { ok: false, pr: opts.pr })
  }
  overrideStep((s) => s.name.toUpperCase().includes('ARTIFACT'), 'ARTIFACTS', artifacts.status, artifacts.evidence)
  // STEP 3 on a class-vend PR (#953): no §14 file exists, so the step says so in the
  // vend's own words instead of pointing at a Hosted-at line.
  { const gv = closeoutGalleryVend(reviewGate, probeVend || (judged.ok ? judged.vend : null))
    if (gv) overrideStep(isGallery, 'GALLERY DEPOSIT', gv.status, gv.evidence) }
  // STEP 8 — QUEUE. A gallery PUSH that failed WHILE CONSENTED is a genuine finding
  // (retry the deposit); a consent-withheld deviation is a standing hold, never queued.
  const galleryStep = steps.find(isGallery)
  // Keyed on the consent state the SCRIPT read, not on words in the agent's evidence
  // (codex r3 advisory): only a consented deposit can have a push to retry.
  const galleryBlocked = !!(closeoutGalleryConsented() && galleryStep && galleryStep.status === 'DEVIATION_LOGGED')
  const findings = [].concat(
    (opts.postMergeFindings || []).map((f) => f.text),
    artifacts.findings,
    reviewGate.status === 'FAILED'
      // #555: when the requirement could not be DERIVED, the finding says so and names
      // why — "merged without the review its route requires" would assert a
      // requirement nobody computed.
      ? [/^derivation failed: |^undetermined$/.test(reviewGate.required)
          ? `PR #${opts.pr} carries no verdict block and its review requirement could not be derived (${reviewGate.required}) — derive the route by hand; if a review was owed, recover it on the original PR per LC-15, then file it`
          : `PR #${opts.pr} merged without the review its route requires (${reviewGate.required}) — recover it on the original PR per LC-15, then file it`]
      : [],
    // Deterministic text (the blocker detail is in the step's evidence), so a re-run
    // of post recognizes the finding as already queued instead of queuing it again.
    galleryBlocked ? [`gallery deposit for PR #${opts.pr} failed — retry the deposit of the merged file`] : [])
  const carry = probeCarry || (judged.ok ? judged.carry : null)
  const carryPath = probeCarryPath || (judged.ok ? judged.carryPath : '')
  if (!findings.length) {
    overrideStep((s) => s.name.toUpperCase().includes('QUEUE'), 'QUEUE', 'DONE', 'no post-merge findings to queue.')
  } else if (!opts.runDate && !(judged.ok && judged.pv && /^\d{4}-\d{2}-\d{2}/.test(String(judged.pv.mergedAt || '')))) {
    overrideStep((s) => s.name.toUpperCase().includes('QUEUE'), 'QUEUE', 'FAILED',
      `${findings.length} finding(s) could not be queued: no date to stamp them with (pass args.runDate "YYYY-MM-DD"; the bundle had no mergedAt). Findings: ${findings.join(' | ')}`)
  } else if (!carry || !carry.ok || !carryPath) {
    overrideStep((s) => s.name.toUpperCase().includes('QUEUE'), 'QUEUE', 'FAILED',
      `${findings.length} finding(s) could not be queued: the carry ${carryPath || '<path unresolved>'} could not be read ` +
      `(${carry ? carry.error : 'no evidence'}), so fresh ids cannot be allocated safely. Findings: ${findings.join(' | ')}`)
  } else {
    // NO new Date() HERE (#726): the Workflow runtime forbids it, and a post run with
    // no runDate crashed on the first finding. The merge date is a deterministic
    // stand-in from the bundle; with neither, QUEUE fails and names the argument.
    const mergedDay = judged.ok && judged.pv && typeof judged.pv.mergedAt === 'string' && /^\d{4}-\d{2}-\d{2}/.test(judged.pv.mergedAt)
      ? judged.pv.mergedAt.slice(0, 10) : ''
    const qDate = opts.runDate || mergedDay
    const qHistory = judged.ok ? judged.history : undefined
    let added = carryNewEntries(carry.entries, opts.pr, findings, qDate, qHistory)
    let wrote = false
    if (canProbe) {
      // Re-allocated from the queue as it is under the lock (#671), not from the read above.
      const res = closeoutLockedAppend(carryPath, (cur) => {
        const p = parseCarry(cur)
        if (!p.ok) return null
        const fresh = carryNewEntries(p.entries, opts.pr, findings, qDate, qHistory)
        return { text: serializeCarry(fresh), added: fresh }
      })
      if (res) { wrote = true; added = res.added }
    }
    // THE RUNTIME CANNOT WRITE A FILE (codex r2, #451): QUEUE is NOT done until the
    // entries are verifiably IN the carry. The append is handed back verbatim; the
    // caller makes it and RE-RUNS post, whose transcript then shows every finding
    // already queued (carryNewEntries skips them), and only then does QUEUE pass.
    // So CLOSE-OUT COMPLETE — and with it the ratchet — can never precede persistence.
    if (!added.length) {
      overrideStep((s) => s.name.toUpperCase().includes('QUEUE'), 'QUEUE', 'DONE',
        `all ${findings.length} post-merge finding(s) are already in the carry at ${carryPath} for the next PR's prep.`)
    } else if (wrote) {
      overrideStep((s) => s.name.toUpperCase().includes('QUEUE'), 'QUEUE', 'DONE',
        `queued ${added.length} finding(s) (${added.map((e) => e.id).join(', ')}) — appended to ${carryPath} for the next PR's prep.`)
    } else {
      carryAppend = { path: carryPath, text: serializeCarry(added) }
      overrideStep((s) => s.name.toUpperCase().includes('QUEUE'), 'QUEUE', 'FAILED',
        `${added.length} finding(s) (${added.map((e) => e.id).join(', ')}) are NOT yet persisted: this runtime cannot write ` +
        'files. Append carryAppend.text verbatim, then re-run post; the re-run sees them in the carry and completes.')
      carryNote = ` To finish: write carryAppend.text VERBATIM to a file and run \`bash ${CLOSEOUT_INPUTS_SH} append --from <that file>\` ` +
        '(it validates every line and appends under the queue lock — never append with >>, which races a drain), then RE-RUN ' +
        'close-out in mode "post" — it verifies the entries landed and only then reports CLOSE-OUT COMPLETE. Post no CLOSE-OUT COMPLETE comment before that: the comment is what clears the ratchet.'
    }
    if (added.length && wrote) carryNote = ` ${added.length} post-merge finding(s) are QUEUED (${added.map((e) => e.id).join(', ')}): the next PR's prep must resolve or park each one.`
  }
} else {
  // PREP — judged from the inputs bundle: right branch, every queued finding filed
  // with a §17 outcome, the records committed on the branch, and the HANDOFF as given.
  if (judged.ok) {
    if (!judged.target.ok) steps.push({ name: 'TARGET', status: 'FAILED', evidence: judged.target.evidence })
    // A QUEUE AT NO KNOWN PATH WAS NEVER READ (codex final round, #451). `<absent>`
    // parses as an empty queue, so without this a failed or empty commonDir plus an
    // "absent" carry passed as "no queued findings" — a real queue silently skipped.
    // The contents are trusted only when the path they were read from is known.
    const carryRead = judged.carry.ok && !!judged.carryPath
    if (!carryRead) {
      overrideStep((s) => s.name.toUpperCase().includes('CARRY'), 'CARRY', 'FAILED',
        !judged.carryPath
          ? 'the queue path could not be resolved (the helper could not read the git common dir), so the queue was never read. An unread queue is not an empty one.'
          : `the queue at ${judged.carryPath} could not be read (${judged.carry.error}). An unreadable queue is not an empty one.`)
    }
    // The base's CARRIED lines are what make an entry NOT pending. Unread, every entry
    // would look pending — never pass that off as a judgment.
    const baseRead = judged.baseCarried !== null
    if (carryRead && !baseRead && judged.carry.entries.length) {
      overrideStep((s) => s.name.toUpperCase().includes('CARRY'), 'CARRY', 'FAILED',
        'the base branch\'s observations log could not be read, so which queued findings are still pending is unknown.')
    }
    const pending = carryRead && baseRead ? carryPending(judged.carry.entries, judged.baseCarried) : []
    if (carryRead && (baseRead || !judged.carry.entries.length)) {
      const cc = carryPrepCheck(pending, opts.carryFiled, judged.baseCarried)
      overrideStep((s) => s.name.toUpperCase().includes('CARRY'), 'CARRY', cc.ok ? (cc.alreadyDone ? 'ALREADY_DONE' : 'DONE') : 'FAILED', cc.evidence)
    }
    const verify = closeoutPrepVerify({
      ok: judged.files !== null, pr: opts.noPr ? null : opts.pr, noPr: !!opts.noPr,
      head: opts.noPr ? (opts.head || judged.pv.headRefName) : judged.pv.headRefName,
      metaChore: !!opts.metaChore, files: judged.files, dirty: judged.dirty, frozenTouched: judged.frozenTouched,
      body: judged.pv.body, recordLine: closeoutRecordLine(opts),
      decSupplied: Array.isArray(opts.decisions) && opts.decisions.length > 0,
      obsSupplied: Array.isArray(opts.observations) && opts.observations.length > 0, pendingIds: pending.map((e) => e.id), branchCarried: judged.branchCarried,
      expectedOutcomes: new Map((opts.carryFiled || []).map((c) => [c.id, c.outcome])),
    })
    steps.push({ name: 'PREP RECORDS ON BRANCH', status: verify.status, evidence: `${verify.evidence} [COMPUTED by close-out.js from the branch diff in the inputs bundle]` })
    // THE HANDOFF AS GIVEN (LCX 1.9h item 3): a path must arrive byte-identical, a delta
    // must end the file. The agent's own step-6 status is overridden by the hash.
    const hc = closeoutHandoffCheck(opts, judged)
    if (hc) overrideStep((s) => s.name.toUpperCase().includes('HANDOFF'), 'HANDOFF', hc.ok ? 'DONE' : 'FAILED', hc.evidence)
  }
}

const deviations = steps.filter(s => s.status === 'DEVIATION_LOGGED' && isGallery(s))
const failed = steps.filter(s => s.status === 'FAILED' || (s.status === 'DEVIATION_LOGGED' && !isGallery(s)))
const missing = closeoutRequiredSteps(opts.mode)
  .filter(n => {
    const tok = n.replace('§14', '14')
    // The gallery step's name may legitimately mention the §14 file it
    // deposits — so the '14' token must be satisfied by a NON-gallery step,
    // or a run that omitted the §14-file step entirely would pass.
    return !steps.some(s => s.name.toUpperCase().includes(tok) && !(tok === '14' && isGallery(s)))
  })
// The PR-body record line a no-PR prep owes, decided from what the BRANCH carries: none
// when a DECISIONS or observations entry rides in the diff (that file is the record).
// #671: NO FALLBACK. closeoutRecordLine returns '' exactly when the caller supplied
// entries, and the old `|| 'Close-out: no decisions or observations'` turned that into
// a false attestation post's closeoutRecordAccounted would accept. '' ⇒ no line at all
// (and PREP RECORDS ON BRANCH is FAILED above, so this prep cannot read as complete).
const prBodyLine = (opts.noPr && judged.ok && Array.isArray(judged.files) &&
    !closeoutHasRec(judged.files, 'decisions') && !closeoutHasRec(judged.files, 'observations'))
  ? (closeoutRecordLine(opts) || undefined) : undefined
const noPrHead = opts.noPr && judged.ok ? judged.headSha : ''
// #856: a vend close-out records why no review was owed, in the comment that clears it.
const vendSeen = opts.mode === 'post' ? (probeVend || (judged.ok ? judged.vend : null)) : null
const vendLine = vendSeen && vendSeen.ok === true && reviewGate && reviewGate.required === 'none (class vend)' ? vendSeen.evidence : null
return {
  pr: opts.pr,
  head: opts.noPr ? (opts.head || (judged.ok ? judged.pv.headRefName : null)) : undefined,
  // NO-PR PREP (#602): open the PR on exactly this head, so the reviewed head is the one
  // prep left; and, when no DECISIONS/observations entry rides in the diff, put prBodyLine
  // in its body (post checks it on the merged PR).
  preparedAtHead: opts.noPr ? (noPrHead || null) : undefined,
  prBodyLine,
  runDate: (opts && opts.runDate) || null,
  // 2026-09-26: which half of the close-out ran. #801: and which executor ran it.
  stage: opts.mode,
  executorVersion: CLOSEOUT_EXECUTOR_VERSION,
  // #139: report which steps FILED caller-composed content vs. DERIVED — so a run
  // that silently fell back to the expensive derive-path is visible, not hidden.
  mode: plan.mode,
  filed: plan.filed,
  // Bare enum string on the complete path — canon consumers ("only on a
  // CLOSE-OUT COMPLETE verdict") may exact-match; deviation detail lives in
  // the deviations field and nextSteps, never in the verdict. Prep has its own
  // enum so a prep run can never be mistaken for the one that clears the ratchet.
  verdict: failed.length === 0 && missing.length === 0
    ? (opts.mode === 'prep' ? 'PREP COMPLETE' : 'CLOSE-OUT COMPLETE')
    : `INCOMPLETE — ${failed.length} failed, ${missing.length} unreported`,
  steps,
  failed,
  deviations,
  unreportedSteps: missing,
  // #856: "vend: no review owed (canon <sha>, n=<N>)" when the PR is class vend, else null.
  vend: vendLine,
  // Set only when the runtime could not write the queue itself.
  carryAppend,
  nextSteps: closeoutNextSteps(failed.length, missing.length, deviations.length, undefined, opts.mode) + carryNote +
    (vendLine && failed.length === 0 && missing.length === 0
      ? ` CLASS VEND: put the line "${vendLine}" in the CLOSE-OUT COMPLETE comment, after its first line.`
      : '') +
    (opts.noPr && failed.length === 0 && missing.length === 0
      ? ` NO-PR PREP: open the PR on exactly ${noPrHead || 'the head prep left'} (git rev-parse HEAD must print it)` +
        (prBodyLine ? `, with this line in its body: "${prBodyLine}"` : '') +
        '. If the head moves before the PR opens (a rebase or a merge of the base), re-run prep in PR mode: it re-verifies and rewrites the §14 file in place.'
      : ''),
}
