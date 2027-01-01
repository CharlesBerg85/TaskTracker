// KNOWN BUG (2026-07-06, https://github.com/anthropics/claude-code/issues/75128):
// Workflow({ name: "review-adversarial", ... }) can fail invocation with a
// harness-side schema-validation error unrelated to this file's content
// (confirmed in the field: CRLF, embedded control chars, BOM, and hidden
// Unicode all ruled out directly against the literal file). WORKAROUND until
// fixed: read this file's full content and pass it inline via
// Workflow({ script: "<contents>", args: {...} }) instead of `name` — proven
// end-to-end across multiple real PRs (`liquid-manzana`, 2026-07-06/07: real
// pipeline, real findings, including a 3-round fix-then-re-review cycle).
// Do not fall back to a manual multi-Agent-call substitute — the
// inline-script path IS the real workflow, just invoked differently. If a
// project's harness doesn't reproduce this bug, invoking by `name` is fine;
// treat the inline-script form as the fallback, not a replacement.
//
// Executor: adversarial multi-agent PR review. Spec: workflows/pr-review-workflow.md
// (spec wins on disagreement). The compensating control for solo-dev self-merge
// (patterns/solo-dev-mode.md): independent reviewers per dimension, then a skeptic
// tries to refute every finding — only confirmed findings block.
//
// TWO-DIAL RIGOR MODEL (canonized 2026-07-07 from a `liquid-manzana` field
// test — real subagent-token costs below):
//   Dial 1 — cost per pass — chosen BEFORE the review by the task's risk
//     class. An explicit args.rigor is a FLOOR-RAISER, never a softener: the
//     diff-derived level is ALWAYS computed and the STRICTER of the two applies.
//     When args.rigor is OMITTED, rigor
//     is DERIVED from the diff via route-from-diff.sh (RA-01) so review DEPTH
//     scales with task type (#119) — full on AUTH/SECURITY/SCHEMA, standard on
//     ordinary features, light on docs — with a 'standard' fallback (NEVER
//     'full') when the diff cannot be routed (source-less fork / route error).
//     This is the fix for over-heavy review volume: ordinary work no longer
//     pays full-rigor cost by default, while the AUTH/SECURITY/SCHEMA floor is
//     preserved because route-from-diff derives 'full' there (solo-dev-mode
//     condition 4's mandatory-full rule is unweakened).
//       'full'     — all applicable dimensions (cap 4+), default effort +
//                   cross-model Codex lane. Derived for compliance/regulated
//                   surfaces, shared-layer or transport changes, AUTH/SECURITY
//                   + complexity-gated routes (see pr-review-workflow.md
//                   §"Complexity-gated Codex"); or set explicitly.
//       'standard' — max 3 dimensions. Typical STANDARD-route features; also
//                   the fallback when the diff cannot be routed.
//       'light'    — max 2 dimensions, low reviewer/verifier effort. Docs,
//                   small bug fixes, test-only diffs.
//   Dial 2 — number of passes — never set by anyone: loop-until-clean.
//     MUST_FIX found → fix → run a FRESH pass (never a cache resume — the
//     diff changes under identical prompts, so resumes silently replay
//     reviews of pre-fix code; learned empirically on a 3-round field-test
//     cycle). A round with 0 confirmed MUST_FIX = done. ESCALATION CAP: 3
//     consecutive rounds each surfacing a NEW confirmed MUST_FIX → stop and
//     escalate to the developer with everything found (mirrors DOCTRINE
//     §13's sweep cap). Observed field-test costs: 1 light-ish round ≈ 450K
//     subagent tokens; a 3-round full-rigor cycle on a ~1,400-line feature
//     ≈ 4.7M tokens total. Needing many rounds is a symptom (change too
//     big / wrong approach / rotten shared layer), not extra polish — each
//     round also costs more than the last as the diff grows.
//
// CROSS-MODEL LANE (canonized 2026-07-10, per Charlie): Claude reviewing
// Claude shares one model family's blind spots — the opposite of what an
// adversarial process wants. At rigor:'full' (and only there, by default) an
// extra lane runs the diff through OpenAI Codex CLI (read-only sandbox, high
// reasoning) alongside the Claude dimension reviewers. Posture adapts: if the
// scope picked security or money, the lane runs Codex in adversarial
// challenge posture focused there; otherwise plain review posture. Codex
// findings feed the SAME skeptic verify phase as every other finding, and
// confirmed findings that NO Claude dimension surfaced are returned
// separately as crossModelOnly — that disagreement list is the lane's whole
// point. Degrades gracefully: no codex CLI / no auth on the machine → the
// lane reports unavailable, the run does NOT fail, and the verdict is
// annotated so the standalone /codex obligation (mandatory on AUTH/SECURITY
// regardless) is visibly undischarged.
//
// args (all optional):
//   { target: "pr:14" | "range:main..HEAD",   // default: "range:origin/main..HEAD"
//     rigor: "full" | "standard" | "light",    // Dial 1 OVERRIDE. When omitted,
//                                              // DERIVED from the diff via
//                                              // route-from-diff.sh (standard
//                                              // fallback, never full) — #119.
//     maxDimensions: 4,                        // FLOOR-RAISER: may only widen the rigor
//                                              // preset, never narrow it. Non-positive /
//                                              // non-integer values fall back.
//     maxAgents: 16,                           // TOTAL-agent ceiling (#133 §7). Bounds the
//                                              // WHOLE run — scope + reviewers + verifiers —
//                                              // not just dimensions. The verify stage spawns
//                                              // one skeptic per finding, so without this a
//                                              // 3-dimension run can balloon to 20+ agents.
//                                              // Findings are verified most-severe-FIRST across
//                                              // ALL lanes, so the cap sheds NOTEs before
//                                              // MUST_FIXes; anything past the cap is surfaced
//                                              // UNVERIFIED, never silently dropped. Omit =
//                                              // DEFAULT_MAX_AGENTS (12) — NOT "no cap"; an
//                                              // unbounded fleet is never the default.
//     crossModel: true | false | "external",   // default: true iff rigor='full'.
//                                              // "external" = a standalone /codex artifact
//                                              // from the same pre-push window covers it
//                                              // (cite its PR comment URL) — avoids paying
//                                              // for Codex twice on AUTH tickets.
//     priorFindings: [{severity,file,issue}],  // SCOPED RE-REVIEW (round 2+). When set, this
//                                              // is not a full re-read: pass `target` as the
//                                              // FIX-COMMIT RANGE since the last round
//                                              // (range:<prev-round-tip>..HEAD) so reviewers
//                                              // read only what changed, AND each listed prior
//                                              // finding is re-verified as resolved. Still a
//                                              // FRESH review (never a cache resume) — just
//                                              // scoped. CARVE-OUT: AUTH/SECURITY/SCHEMA routes
//                                              // do NOT scope — re-review the FULL range every
//                                              // round (omit priorFindings, keep full target).
//                                              // See patterns/token-efficiency.md.
//     route: "AUTH" | "SECURITY" | "SCHEMA…",   // the PR's route LABEL. The carve-out is
//                                              // ENFORCED IN CODE from the STRICTER of this
//                                              // label and the DIFF-DERIVED route: passing
//                                              // priorFindings throws when EITHER names an
//                                              // AUTH/SECURITY/SCHEMA/MIGRATION class, or the
//                                              // diff derives rigor full (a mislabel can only
//                                              // escalate). REQUIRED (a string) with
//                                              // priorFindings: a scoped round diffs only
//                                              // the fix range, which can refuse scoping
//                                              // but never vouch for the untouched PR.
//     repo: "owner/name",                      // CROSS-REPO: scopes every gh call (--repo).
//     repoPath: "C:/abs/path/to/checkout",     // CROSS-REPO: scopes every git call (-C) and
//                                              // every reviewer's file reads. REQUIRED
//                                              // TOGETHER with `repo`; either alone throws.
//                                              // Omit both to review the session repo —
//                                              // behaviour is then unchanged. On Windows
//                                              // pass the drive-letter form, not /c/….
//     runDate: "YYYY-MM-DD" }
export const meta = {
  name: 'review-adversarial',
  description: 'Multi-agent adversarial PR review: dimension reviewers + refutation pass; only confirmed findings block',
  whenToUse: 'DEPRECATED 2026-09-16 — nothing routes here automatically any more; /codex-review is the reviewer for every PR and for parent close. This executor is UNCHANGED and fully functional: invoke it BY NAME when a specific diff wants a stronger-than-single-agent review, or set REVIEW_ADVERSARIAL_DEPRECATED=0 to restore automatic routing. Slice first on new edits of this script.',
  phases: [
    { title: 'Scope', detail: 'read the diff, pick applicable review dimensions' },
    { title: 'Review', detail: 'one independent reviewer per dimension' },
    { title: 'Verify', detail: 'a skeptic tries to refute every finding' },
  ],
}

const DIMENSIONS = {
  correctness: 'logic errors, broken behavior, edge cases, off-by-ones, wrong conditionals',
  security: 'auth/RLS/JWT weaknesses, secret or PII exposure (incl. logs), injection, unsafe input handling',
  money: 'numeric handling (money stays a decimal STRING end-to-end), double-submit, idempotency of commits, rounding',
  state: 'state machines, race conditions, webhook signature/replay, cache invalidation, migration reversibility',
  tests: 'missing/weakened coverage for the changed behavior; tests that pass without testing the change',
  scope: 'off-scope files in the diff (PR scope hygiene), drive-by edits, accidental deletions or config changes',
}

// ── TARGET-PARSE-PURE-START — self-contained (no workflow globals / no I/O).
// ONE normalization, consumed everywhere. #264.
//
// THE PRIMITIVE THIS CLOSES. An agent-supplied target reached git unvalidated:
//   target = "range:--output=<path>"   ->  git diff --name-only --output=<path>
//                                          exits 0 and TRUNCATES <path> to 0 bytes
//   target = "range:origin/main..HEAD; curl evil"
//                                      ->  interpolated into diffCmd, which five
//                                          sub-agent prompts instruct an agent to RUN
//
// WHY A SHAPE ALLOWLIST AND NOT A LEADING-`-` CHECK. PR #252 added exactly that
// check, a round-4 review found FOUR defects in it, and it was reverted rather
// than fixed a fifth time. The two that decide this design:
//
//   * The guard normalized differently from the code it protected. It fell back
//     to the whole string when the target began with neither prefix, while every
//     consumer did `.slice(6)` UNCONDITIONALLY on the non-`pr:` branch. So
//     `RANGE:--output=<path>` — any 6-char prefix that is not literally `range:`
//     — passed the guard and truncated the file. That is why this function
//     returns the parsed `arg` and every consumer uses it: with ONE
//     normalization there is no second one to disagree with.
//   * A leading-character test is the wrong shape for a value that reaches a
//     SHELL. `;`, a backtick or `|` after a legal-looking prefix is command
//     execution, not truncation. The allowlist below admits no shell
//     metacharacter, no space, and no `=`.
function parseTarget(t) {
  const m = /^(pr|range):(.+)$/.exec(typeof t === 'string' ? t : '')
  if (!m) {
    throw new Error(`REVIEW DID NOT RUN — target must be pr:<n> or range:<rev-range>, got \`${t}\``)
  }
  const kind = m[1]
  const arg = m[2]
  const REV = /^[A-Za-z0-9][A-Za-z0-9._/~^-]*(\.\.\.?[A-Za-z0-9][A-Za-z0-9._/~^-]*)?$/
  const ok = kind === 'pr' ? /^[0-9]+$/.test(arg) : REV.test(arg)
  if (!ok) {
    throw new Error(`REVIEW DID NOT RUN — \`${arg}\` is not a usable ${kind} target`)
  }
  return { kind, arg }
}
// Resolve the range's RIGHT-hand endpoint: `A..B` and `A...B` both review B.
// Takes the PARSED arg, never the raw target — `rangeTip` doing its own
// `.slice(6)` was a third place the normalization could drift.
function rangeTipOf(arg) {
  const i = arg.indexOf('...')
  const rhs = i >= 0 ? arg.slice(i + 3) : (arg.includes('..') ? arg.slice(arg.indexOf('..') + 2) : '')
  return rhs.trim() || 'HEAD'
}
// ── TARGET-PARSE-PURE-END

// ── REPO-SCOPE-PURE-START — no workflow globals and no I/O; the only outside
// name it reads is rangeTipOf from TARGET-PARSE-PURE, and the offline suite
// slices the two together. The filesystem/remote probe is INJECTED, so every
// decision below is executed offline rather than grep-pinned.
//
// CROSS-REPO SCOPING (back-ported 2026-09-26 from liquid-acre-wallet, where it
// landed 2026-08-12). Every command this executor builds used to run against
// the SESSION repo: `gh pr diff <n>` with no --repo, `git diff` with no -C, the
// route lookup off `git rev-parse --show-toplevel`, and every reviewer told to
// read "the surrounding files" of whatever directory it woke up in. A session
// in repo X reviewing a change in repo Y therefore reviewed X.
//
// The dangerous shape is not the loud one. `pr:<n>` against the wrong repo
// usually 404s. The DEFAULT target is a `range:`, which resolves perfectly well
// in the session repo and hands every lane a valid, non-empty, WRONG diff — the
// empty-diff guard and the scope guard both pass it, and the run can certify
// PASS over code that is not the code under review.
//
// Two options, REQUIRED TOGETHER:
//   repo      owner/name    -> every gh call (--repo)
//   repoPath  absolute dir  -> every git call (-C), the route lookup's diff, and every
//                              reviewer's file reads (repoNote, below)
// Either alone is a half-scope, and the half left pointing at the session is
// the silent one: `repo` alone leaves a range: target diffing the session;
// `repoPath` alone leaves a pr: target resolving against the session's remote.
// So one without the other THROWS. When both are given they must also name the
// SAME repository wherever that can be checked — together-but-mismatched is the
// same wrong-code review with an extra step.
//
// Validation is an ALLOWLIST, parseTarget's #264 philosophy: both values are
// interpolated into command strings sub-agents are told to RUN, so `;`, `$(`, a
// backtick or a quote is command execution. Neither shape admits one.
//
// repo: GitHub's own alphabet. Stricter than a bare [A-Za-z0-9_.-]+ at the
// FRONT of each half, because a leading `-` is read as a flag once the value is
// an argv element (`--repo -x/y`). The name half may start with `.` — `org/.github`
// is a real repository — but may not BE `.` or `..`.
const REPO_SHAPE = /^[A-Za-z0-9][A-Za-z0-9_.-]*\/[A-Za-z0-9_.][A-Za-z0-9_.-]*$/
// repoPath: letters/digits in any script (a user directory named José is
// ordinary), space (this repo lives under "Lettuce Build"), and the path
// punctuation `_ . / \ : + @ , -`. Every character here is inert inside the
// double quotes the commands wrap it in. Backslashes are admitted on input and
// then NORMALIZED AWAY: a trailing `\` inside "…" escapes the closing quote.
const REPO_PATH_CHARS = /^[\p{L}\p{N} _./\\:+@,-]+$/u
const normalizeRepoPath = (p) => {
  const fwd = p.replace(/\\/g, '/')
  const trimmed = fwd.replace(/\/+$/, '')
  // Keep a root intact: `/` and `C:/` are directories, `` and `C:` are not.
  return trimmed === '' ? '/' : (/^[A-Za-z]:$/.test(trimmed) ? trimmed + '/' : trimmed)
}
const isAbsoluteRepoPath = (p) => p.charAt(0) === '/' || /^[A-Za-z]:\//.test(p)
// Does one `git remote -v` URL name owner/name? The host is not checked
// (GitHub Enterprise), but the PATH IS, EXACTLY (twelfth codex review of #437):
// the first cut matched any trailing owner/name, so
// `https://github.com/other/o/n.git` and `…/project.git?mirror=/o/n.git` both
// "named" o/n. The path is now the whole of what follows the authority (a
// scheme URL's host[:port]/, or scp-style `user@host:`), it must be exactly
// `owner/name` with an optional `.git` and trailing `/`. A query or fragment
// therefore disqualifies the URL with no separate test: REPO_SHAPE admits no
// `?` or `#`, so a path carrying one can never equal `repo` (a dedicated guard
// was written, and deleted when a mutation run showed no input could tell it
// from absent). Anything not in one of those two forms names nothing.
const remoteNamesRepo = (url, repo) => {
  const s = String(url || '').trim()
  const m = /^[a-z][a-z0-9+.-]*:\/\/(?:[^@/]+@)?[^/]+\/(.*)$/i.exec(s) || /^[^@/:\s]+@[^/:\s]+:(.*)$/.exec(s)
  if (!m) return false
  const path = m[1].replace(/\/+$/, '').replace(/\.git$/i, '')
  return path.toLowerCase() === repo.toLowerCase()
}
// probe: { isDir(path) -> true|false|null, remotes(path) -> string[]|null }.
// null means "could not tell" (e.g. no fs in this runtime — OBS-254 measured the
// workflow runtime without `require`). Could-not-tell does NOT refuse: the scope
// agent then runs `git -C` itself and is instructed to return zero dimensions on
// a missing or non-git directory, which assertScopeUsable turns into REVIEW DID
// NOT RUN. A DEFINITE false/mismatch refuses here, before anything spawns.
const parseRepoScope = (repo, repoPath, probe) => {
  // ABSENT means `undefined` and nothing else (third codex review of #437). A
  // present-but-empty or null value is what a caller interpolating two unset
  // env/config values produces, and reading that as "unscoped" silently reviews
  // the SESSION repo — the exact wrong-code failure this scoping exists to close.
  // So '' and null are GIVEN values, and fail the shape checks below.
  const given = (v) => v !== undefined
  if (!given(repo) && !given(repoPath)) return null
  const got = `Got repo=${JSON.stringify(repo)} repoPath=${JSON.stringify(repoPath)}.`
  if (!given(repo) || !given(repoPath)) {
    throw new Error(
      'REVIEW DID NOT RUN — opts.repo and opts.repoPath must be supplied TOGETHER. `repo` scopes ' +
      'every gh call; `repoPath` scopes every git call and every reviewer\'s file reads. One without ' +
      'the other leaves half the run pointed at the session repo, which produces a confident review ' +
      `of the wrong code. Omit both to review the session repo. ${got}`)
  }
  if (typeof repo !== 'string' || !REPO_SHAPE.test(repo) || /\/\.{1,2}$/.test(repo)) {
    throw new Error(`REVIEW DID NOT RUN — opts.repo must be owner/name (GitHub's alphabet, no leading '-'). ${got}`)
  }
  if (typeof repoPath !== 'string' || repoPath !== repoPath.trim() || !REPO_PATH_CHARS.test(repoPath)) {
    throw new Error(
      'REVIEW DID NOT RUN — opts.repoPath holds a character outside the allowlist (letters, digits, ' +
      `space, and _ . / \\ : + @ , -) or leading/trailing whitespace. ${got}`)
  }
  const norm = normalizeRepoPath(repoPath)
  if (!isAbsoluteRepoPath(norm)) {
    throw new Error(`REVIEW DID NOT RUN — opts.repoPath must be ABSOLUTE (/… or C:/…), since a relative path resolves against whatever directory each agent happens to run in. ${got}`)
  }
  const ask = (fn) => { try { return typeof fn === 'function' ? fn(norm) : null } catch (_) { return null } }
  const p = probe || {}
  const isDir = ask(p.isDir)
  if (isDir === false) {
    throw new Error(
      `REVIEW DID NOT RUN — opts.repoPath "${norm}" is not an existing directory. On Windows pass the ` +
      `drive-letter form (C:/…); the Git Bash /c/… form is not a path outside bash. ${got}`)
  }
  const remotes = isDir === true ? ask(p.remotes) : null
  // A DEFINITE "not a git work tree" is a no, not a could-not-tell (codex review
  // of #437): collapsing git's exit-128 answer into null let a plain directory
  // through on a pr: target, where no probe ever runs git against repoPath.
  if (remotes === NOT_A_WORK_TREE) {
    throw new Error(
      `REVIEW DID NOT RUN — opts.repoPath "${norm}" exists but is not a git work tree, so reviewers would ` +
      `read files that are not ${repo}'s. Pass the root of a checkout of ${repo}. ${got}`)
  }
  // ONLY A HOSTED REMOTE PROVES IDENTITY — and its absence REFUSES (Charles's
  // decision, 2026-09-26, after the ninth codex review of #437). A local-path
  // remote (`/tmp/o/n.git`, `../o/n.git`, `C:/x/o/n.git`, `file://…`) ends in
  // owner/name by accident of directory naming, not by being that repository.
  // The second review's fix let such a match through as "UNVERIFIED"; the ninth
  // showed that for a range: target a local clone of the WRONG repository then
  // agreed with every other check, because the diff, tip, root and HEAD all come
  // from that same checkout. So a local-only clone is refused for cross-repo
  // review, deterministically here and in the production fallback alike.
  const hosted = Array.isArray(remotes) ? remotes.filter((u) => remoteNamesRepo(u, repo) && remoteHostOf(u) !== '') : []
  if (Array.isArray(remotes) && hosted.length === 0) {
    const shown = remotes.length ? remotes.map(redactRemoteUrl).join(', ') : 'none'
    throw new Error(
      `REVIEW DID NOT RUN — opts.repoPath "${norm}" has no HOSTED remote (https/ssh) naming ${repo} ` +
      `(its remotes: ${shown}). A local-path remote proves nothing about which repository this is, and the ` +
      `diff would come from one repository and the files from another. Use a checkout with ${repo}'s real remote. ${got}`)
  }
  const matchedRemote = hosted.length ? hosted[0] : null
  // repoPath MUST BE THE CHECKOUT ROOT (third codex review of #437 — the one
  // verified High). git answers identically from any subdirectory, so
  // `/repo/sub` passed every guard above while every diff path (`src/a.js`) was
  // then read as `/repo/sub/src/a.js`: a confident review of files that are not
  // the change. The top level git reports must BE repoPath.
  const top = isDir === true ? ask(p.toplevel) : null
  if (typeof top === 'string' && top.trim() !== '' && !sameRepoPath(normalizeRepoPath(top.trim()), norm)) {
    throw new Error(
      `REVIEW DID NOT RUN — opts.repoPath "${norm}" is inside a checkout whose root is "${normalizeRepoPath(top.trim())}". ` +
      `Diff paths are relative to the root, so reviewers would read the wrong files. Pass the root. ${got}`)
  }
  // A checkout AT the right commit but carrying uncommitted TRACKED changes still
  // hands reviewers a working tree that is not the reviewed code (third codex
  // review, Medium). Untracked files are ignored — they are not what the diff's
  // paths resolve to unless they collide, and refusing on a stray build artifact
  // would make the option unusable.
  const dirty = isDir === true ? ask(p.dirty) : null
  if (dirty === true) {
    throw new Error(
      `REVIEW DID NOT RUN — "${norm}" has uncommitted changes to tracked files, so reviewers would read a working ` +
      'tree that is not the reviewed commit. Commit or stash them, or point repoPath at a clean worktree. ' + got)
  }
  return {
    repo, repoPath: norm, dirVerified: isDir === true, remoteVerified: matchedRemote !== null, matchedRemote,
    rootVerified: typeof top === 'string' && top.trim() !== '', cleanVerified: dirty === false,
  }
}
// Two normalized paths name the same directory. Windows paths are compared
// case-insensitively (the filesystem is); POSIX paths exactly.
const sameRepoPath = (a, b) => a === b || (/^[A-Za-z]:\//.test(a) && /^[A-Za-z]:\//.test(b) && a.toLowerCase() === b.toLowerCase())
// The probe's answer for "git says this is not a work tree" — distinct from null.
const NOT_A_WORK_TREE = 'not-a-git-work-tree'
// A remote URL can embed a credential (`https://user:TOKEN@host/…`), and remotes
// are quoted in the refusal above (ninth codex review of #437). Strip the
// userinfo of any scheme URL before it is shown. scp-style `git@host:` carries a
// username, not a secret, and is left alone.
// The twelfth review: a credential can also ride a QUERY (`?access_token=…`),
// so a query or fragment is replaced whole as well.
const redactRemoteUrl = (url) => String(url || '')
  .replace(/^([a-z][a-z0-9+.-]*:\/\/)[^@/]*@/i, '$1***@')
  .replace(/[?#].*$/, '?***')
// `git remote -v` output -> the URLs. Each line is `<name>\t<url> (fetch|push)`;
// the URL itself may contain spaces (a local-path remote under "Lettuce Build"),
// so splitting on whitespace truncated it and a valid checkout was refused as
// "not a remote" (seventh codex review of #437). Split on the TAB, strip the
// trailing ` (fetch)` / ` (push)` marker, de-duplicate.
const parseRemoteLines = (out) => {
  const urls = []
  for (const line of String(out || '').split(/\r?\n/)) {
    const tab = line.indexOf('\t')
    if (tab < 0) continue
    const url = line.slice(tab + 1).replace(/ \((?:fetch|push)\)\s*$/, '').trim()
    if (url && urls.indexOf(url) === -1) urls.push(url)
  }
  return urls
}
// The host of a remote URL (https / ssh:// / scp-style), lower-cased, or '' for
// a local path. `file://` is a local path too. A single letter before `:` is a
// Windows DRIVE (`C:/x/o/n.git`), not an scp host.
//
// HOSTED MEANS https OR ssh, AND NOTHING ELSE (tenth codex review of #437).
// "Hosted remote only" is Charles's identity rule, and the first cut of this
// parser accepted ANY scheme (`foo://host/o/n.git`) and read a Windows drive
// written with a double slash (`C://work/o/n.git`) as scheme `C`, host `work` —
// both "verified". So the only schemes are https and the ssh family, and
// scp-style needs an explicit `user@` (which is what excludes a drive letter).
// Those two rules alone reject every local form — a drive (`C:/…`, `C://…`,
// `C:\…`), a POSIX or relative path, `file://`, any other scheme. Separate
// guards for those were written and then DELETED: a mutation run showed no
// input could tell them from absent, and a line no case can assert is not a
// defence (the lib-mask.sh rule).
const HOSTED_SCHEME = /^(https|ssh|git\+ssh|ssh\+git):\/\/(?:[^@/]+@)?([^/:]+)/i
const remoteHostOf = (url) => {
  const s = String(url || '').trim()
  const m = HOSTED_SCHEME.exec(s)
  if (m) return m[2].toLowerCase()
  // No minimum host length: the mandatory `user@` already separates this from a
  // drive letter, and a one-character ssh alias (`Host g` -> `git@g:o/n.git`) is
  // a real remote the first cut refused (eleventh codex review of #437).
  const scp = /^[^@/:\s]+@([^/:\s]+):/.exec(s)
  return scp ? scp[1].toLowerCase() : ''
}
// remoteNamesRepo deliberately ignores the host (GitHub Enterprise remotes are
// legitimate). But `gh --repo owner/name` resolves on GH_HOST, or github.com when
// that is unset — so a checkout matched on a DIFFERENT host may be a same-named
// repo that is not the one gh diffs (codex review of #437). The comparison is
// against the host gh will actually use, so a GH_HOST naming some third host
// warns rather than silencing the check (the second review caught that the
// first cut treated any non-empty GH_HOST as a match). Warn — never refuse: a
// GHE or mirror checkout is the normal case for that shape.
const remoteHostWarning = (scope, ghHost) => {
  const host = scope && scope.matchedRemote ? remoteHostOf(scope.matchedRemote) : ''
  const ghUses = (typeof ghHost === 'string' && ghHost.trim() !== '') ? ghHost.trim().toLowerCase() : 'github.com'
  if (!host || host === ghUses) return null
  return `cross-repo scope: "${scope.repoPath}" matched ${scope.repo} on host ${host}, but gh will resolve ` +
    `${scope.repo} on ${ghUses}${ghUses === 'github.com' ? ' (GH_HOST is unset)' : ' (GH_HOST)'} — if those are ` +
    'different repositories, the diff and the files diverge. Set GH_HOST to the matching host, or confirm they are the same repository.'
}
// REVIEWED TIP vs CHECKOUT HEAD, for EVERY scoped target (codex review of #437).
// Reviewers read SURROUNDING files from repoPath's working tree, so a checkout
// that is not at the reviewed tip reads the right diff against the wrong context
// and can certify a false PASS. The tip is the PR head for pr:, and the range's
// right-hand endpoint for range: — the first cut checked only pr:, and the
// second review found range:release~2..release~1 reading whatever was checked
// out. 'mismatch' refuses; 'unknown' (a head could not be read, e.g. no
// `require` — OBS-254) falls back to the scope agent's check below.
const SHA40 = /^[0-9a-f]{40}$/i
const checkoutHeadCheck = (localHead, tipHead) => {
  const l = typeof localHead === 'string' ? localHead.trim() : ''
  const r = typeof tipHead === 'string' ? tipHead.trim() : ''
  if (!SHA40.test(l) || !SHA40.test(r)) return 'unknown'
  return l.toLowerCase() === r.toLowerCase() ? 'match' : 'mismatch'
}
//
// THE FALLBACK MUST CHECK EVERYTHING THE PROBE CHECKS (eighth codex review of
// #437, a verified Critical). Per OBS-254 the workflow runtime has no `require`,
// so the deterministic probe answers "could not tell" in PRODUCTION and this
// instruction is the real check, not a backstop. It verified HEAD, root and
// cleanliness but never the IDENTITY — and for a range: target the diff and the
// tip SHA both come from the supplied checkout, so a checkout of the WRONG
// repository agreed with every check and could certify PASS. It now asks for
// `git remote -v` and requires a URL naming the repository.
//
// NINTH REVIEW: a LOCAL-PATH remote must not satisfy it either — only a hosted
// (https / ssh / scp-style) URL proves identity, exactly as parseRepoScope now
// requires. The remotes are read through a sed that strips `user:token@`, so a
// credential embedded in a URL never reaches the agent's transcript.
const checkoutHeadInstruction = (scope) => !scope ? '' : (
  ` ALSO run \`git -C "${scope.repoPath}" remote -v | sed -E -e 's#://[^@/]*@#://***@#' -e 's|[?#][^ ]*|?***|'\`, ` +
  `\`git -C "${scope.repoPath}" rev-parse HEAD\`, \`git -C "${scope.repoPath}" rev-parse --show-toplevel\` and ` +
  `\`git -C "${scope.repoPath}" status --porcelain --untracked-files=no\`. Only a HOSTED remote counts: an https://, ` +
  'ssh:// or user@host: URL — a local path or file:// URL proves nothing about identity, whatever it ends in. The ' +
  `PATH after the host must be EXACTLY "${scope.repo}" (optionally with ".git"), case-insensitive: a longer path ` +
  `that merely ends in it, or any URL with a "?" or "#", does not count. If no hosted remote qualifies (otherwise it ` +
  `is not ${scope.repo} at all), or HEAD is not ` +
  `exactly the headSHA you return, or the top level is not "${scope.repoPath}" itself, or the status prints anything, ` +
  'the checkout is not the reviewed code — return dimensions: [] and say which check failed in the summary. ' +
  'Do not quote remote URLs in your summary. IN ALL CASES, return the EXACT outputs of those four commands, ' +
  'verbatim and unsummarised, as checkoutEvidence.remotes (the redacted remote -v output), checkoutEvidence.head, ' +
  'checkoutEvidence.toplevel and checkoutEvidence.trackedStatus (an empty string when it prints nothing) — the ' +
  'executor re-checks them itself, so a missing or paraphrased field stops the run.')
// Every command the SUB-AGENTS are told to run, plus the target probe, from ONE
// place. (The one other builder is routeFromDiff's own argv for the route
// lookup, scoped separately and tested with real repos.) Unscoped (scope null)
// each is byte-identical to what the executor built before K1 — the suite pins
// the strings, and every prompt interpolation of the note is '' when unscoped.
const scopedCommands = (tgt, scope) => {
  const R = scope ? ` --repo "${scope.repo}"` : ''
  const C = scope ? `-C "${scope.repoPath}" ` : ''
  const pr = tgt.kind === 'pr'
  return {
    diffCmd: pr ? `gh pr diff ${tgt.arg}${R}` : `git ${C}diff ${tgt.arg}`,
    // The scope agent's overview. `gh pr diff` has NO --stat flag — the prompt
    // appended one unconditionally (a pre-#437 defect, harmless until the scoped
    // note told the agent to stop on an erroring diff command; ninth codex
    // review). pr: gets --name-only, which gh supports; range: is unchanged.
    statCmd: pr ? `gh pr diff ${tgt.arg}${R} --name-only` : `git ${C}diff ${tgt.arg} --stat`,
    // Scoped ranges PEEL to the commit (`^{commit}`), matching the deterministic
    // checkout-head check: an annotated tag as the tip otherwise yields the TAG
    // OBJECT's SHA here and the commit's there (fourth codex review of #437).
    // Unscoped stays byte-identical to the pre-K1 command.
    shaCmd: pr ? `gh pr view ${tgt.arg}${R} --json headRefOid -q .headRefOid` : `git ${C}rev-parse ${rangeTipOf(tgt.arg)}${scope ? '^{commit}' : ''}`,
    probeBin: pr ? 'gh' : 'git',
    probeArgs: pr
      ? ['pr', 'diff', tgt.arg, '--name-only'].concat(scope ? ['--repo', scope.repo] : [])
      : (scope ? ['-C', scope.repoPath] : []).concat(['diff', '--name-only', tgt.arg]),
    // The cross-model lane's `codex exec -C <root>`: the REVIEWED checkout, not the session's.
    codexRoot: scope ? `"${scope.repoPath}"` : '"$(git rev-parse --show-toplevel)"',
  }
}
// Scoping the diff alone was not enough in the fork either: reviewers are told
// to read surrounding source, and would read the SESSION's files next to another
// repo's diff — right diff, wrong code. This note rides every prompt. It carves
// out the two session reads that are about the REVIEWER rather than the code —
// the rules digest, and the scope agent's OBS-137 self-check, which must read the
// executor that is RUNNING (a reviewed fork may carry an older copy of it).
// Unscoped it is '' — every prompt is then byte-identical to before.
const repoNote = (scope, role) => !scope ? '' : (
  `\n\nREPOSITORY UNDER REVIEW: the change lives in "${scope.repoPath}" (GitHub: ${scope.repo}), which is NOT ` +
  'this session\'s working directory. Run every git command for it as `git -C "' + scope.repoPath + '" …`, every ' +
  `gh command with \`--repo ${scope.repo}\`, and read its files by absolute path under "${scope.repoPath}". A file at ` +
  'the same relative path in the session directory belongs to a DIFFERENT codebase — never read it as evidence ' +
  'about this change. (The session-directory reads named elsewhere in this prompt — the rules digest' +
  (role === 'scope' ? ', and the executor self-check' : '') + ' — are about the reviewer, not the code, and stay ' +
  'where they are.)' +
  (role === 'scope'
    ? ` If "${scope.repoPath}" does not exist, is not a git work tree, or the diff command errors or prints ` +
      'nothing, return dimensions: [] — nothing can be reviewed, and an empty scope STOPS the run rather than certifying it.'
    : ''))
// ── THE AGENT TRANSCRIBES, CODE DECIDES (final codex review of #437, a verified
// High; Charles's decision). Per OBS-254 the production runtime has no
// `require`, so every deterministic probe above answers "could not tell" and the
// identity / tip / root / cleanliness checks lived ONLY in checkoutHeadInstruction's
// prose — an LLM asked to stop the run, with nothing structured the executor
// could verify it had done. That is an instrument certifying what it cannot see.
//
// So a scoped scope agent must TRANSCRIBE four command outputs into
// SCOPE_SCHEMA_SCOPED.checkoutEvidence, exactly the OBS-137 executorRevision
// pattern: copying a value is transcription, not judgement, and this function
// judges it with the SAME pure checks the deterministic path uses. Missing or
// malformed evidence refuses — "could not show it" is not "showed it".
// Returns null when the evidence proves the checkout, else the reason it does not.
const checkoutEvidenceFailure = (scope, ev, headSHA) => {
  if (!scope) return null
  if (!ev || typeof ev !== 'object') return 'the scope agent returned no checkoutEvidence'
  for (const k of ['remotes', 'head', 'toplevel', 'trackedStatus']) {
    if (typeof ev[k] !== 'string') return `checkoutEvidence.${k} is missing or not a string`
  }
  const urls = parseRemoteLines(ev.remotes)
  if (!urls.some((u) => remoteNamesRepo(u, scope.repo) && remoteHostOf(u) !== '')) {
    return `no HOSTED remote in the transcribed \`git remote -v\` names ${scope.repo} (it is not ${scope.repo}, or the output was not transcribed)`
  }
  const headState = checkoutHeadCheck(ev.head, headSHA)
  if (headState !== 'match') {
    return headState === 'mismatch'
      ? `the checkout HEAD (${String(ev.head).trim()}) is not the reviewed tip (${String(headSHA).trim()})`
      : 'the transcribed HEAD or the headSHA is not a 40-hex commit id'
  }
  const top = ev.toplevel.trim()
  if (top === '' || !sameRepoPath(normalizeRepoPath(top), scope.repoPath)) {
    return `the checkout root (${JSON.stringify(top)}) is not repoPath "${scope.repoPath}"`
  }
  if (ev.trackedStatus.trim() !== '') return 'the checkout has uncommitted changes to tracked files'
  return null
}
const assertCheckoutEvidence = (scope, ev, headSHA) => {
  const why = checkoutEvidenceFailure(scope, ev, headSHA)
  if (why) {
    throw new Error(
      `REVIEW DID NOT RUN — the cross-repo checkout could not be proven to be the reviewed code: ${why}. ` +
      'NO VERDICT WAS PRODUCED, and this is NOT a clean review. Point repoPath at the root of a clean checkout ' +
      `of ${scope.repo} (with its hosted remote) at the reviewed tip, then re-run.`)
  }
}
// ── REPO-SCOPE-PURE-END

let opts = args
if (typeof opts === 'string') { try { opts = JSON.parse(opts) } catch { opts = undefined } }
const target = (opts && opts.target) || 'range:origin/main..HEAD'
// Parse ONCE. Every consumer below reads TGT.arg — no residual .slice().
const TGT = parseTarget(target)
// K1: validate the cross-repo scope BEFORE anything reads a repo. The probe is
// the only I/O; `require` may be absent in this runtime (OBS-254), and then it
// answers null ("could not tell") rather than false — see parseRepoScope.
const REPO_PROBE = {
  isDir: (p) => {
    try { return require('fs').statSync(p).isDirectory() }
    catch (e) { return (e && (e.code === 'ENOENT' || e.code === 'ENOTDIR')) ? false : null }
  },
  remotes: (p) => {
    try {
      return parseRemoteLines(require('child_process').execFileSync('git', ['-C', p, 'remote', '-v'],
        { encoding: 'utf8', timeout: 30000, stdio: ['ignore', 'pipe', 'pipe'] }))
    } catch (e) {
      // git's own "not a git repository" is a definite answer; everything else
      // (no git, no require, a timeout) is could-not-tell.
      return (e && /not a git repository/i.test(String(e.stderr || ''))) ? NOT_A_WORK_TREE : null
    }
  },
  toplevel: (p) => {
    try {
      return require('child_process').execFileSync('git', ['-C', p, 'rev-parse', '--show-toplevel'],
        { encoding: 'utf8', timeout: 30000, stdio: ['ignore', 'pipe', 'pipe'] }).trim()
    } catch (_) { return null }
  },
  dirty: (p) => {
    try {
      return require('child_process').execFileSync('git', ['-C', p, 'status', '--porcelain', '--untracked-files=no'],
        { encoding: 'utf8', timeout: 30000, stdio: ['ignore', 'pipe', 'pipe'] }).trim() !== ''
    } catch (_) { return null }
  },
}
const SCOPE = parseRepoScope(opts && opts.repo, opts && opts.repoPath, REPO_PROBE)
if (SCOPE && !SCOPE.dirVerified) {
  log(`cross-repo scope: could not verify "${SCOPE.repoPath}" from this runtime; the scope agent checks it ` +
      'and stops the run on a missing or non-git directory.')
} else if (SCOPE && !SCOPE.remoteVerified) {
  // Silence here would read as "checked and matched". It was not checked.
  log(`cross-repo scope: "${SCOPE.repoPath}" exists, but its remotes could not be read or match only by a local ` +
      `path, so whether it IS ` +
      `${SCOPE.repo} is UNVERIFIED — confirm the pairing yourself before trusting this review.`)
}
const HOST_WARNING = remoteHostWarning(SCOPE, typeof process !== 'undefined' && process.env ? process.env.GH_HOST : undefined)
if (HOST_WARNING) log(HOST_WARNING)
// Scoped target — is the checkout AT the reviewed tip? Deterministic where the
// runtime can run git/gh; otherwise the scope agent checks (checkoutHeadInstruction).
if (SCOPE) {
  const readOut = (bin, argv) => {
    try {
      return require('child_process').execFileSync(bin, argv,
        { encoding: 'utf8', timeout: 60000, stdio: ['ignore', 'pipe', 'pipe'] }).trim()
    } catch (_) { return '' }
  }
  const localHead = readOut('git', ['-C', SCOPE.repoPath, 'rev-parse', 'HEAD'])
  const tipHead = TGT.kind === 'pr'
    ? readOut('gh', ['pr', 'view', TGT.arg, '--repo', SCOPE.repo, '--json', 'headRefOid', '-q', '.headRefOid'])
    : readOut('git', ['-C', SCOPE.repoPath, 'rev-parse', '--verify', '--end-of-options', rangeTipOf(TGT.arg) + '^{commit}'])
  const headState = checkoutHeadCheck(localHead, tipHead)
  if (headState === 'mismatch') {
    const tipName = TGT.kind === 'pr' ? `${SCOPE.repo} PR #${TGT.arg}` : rangeTipOf(TGT.arg)
    const howTo = TGT.kind === 'pr'
      ? `\`gh pr checkout ${TGT.arg} --repo ${SCOPE.repo}\` inside it`
      : `\`git -C "${SCOPE.repoPath}" checkout ${rangeTipOf(TGT.arg)}\``
    throw new Error(
      `REVIEW DID NOT RUN — "${SCOPE.repoPath}" is at ${localHead}, but the reviewed tip (${tipName}) is ${tipHead}. ` +
      'The diff would describe one commit while reviewers read surrounding files from another. ' +
      `Check the tip out there first (${howTo}), then re-run.`)
  }
  if (headState === 'unknown') {
    log('cross-repo scope: could not compare the checkout HEAD with the reviewed tip from this runtime; the scope agent checks it.')
  }
}
const CMDS = scopedCommands(TGT, SCOPE)
// ── RIGOR-BY-TASK-TYPE (#119): default rigor DERIVES from the diff ──────────
// Dial 1 (see header). An explicit opts.rigor may only ESCALATE — the derived
// level is ALWAYS computed and the stricter wins. Rigor is DERIVED from route-from-diff.sh on
// the SAME target diff the review keys off — light for docs, standard for
// typical features, full for AUTH/SECURITY/SCHEMA — so review DEPTH scales with
// task type instead of every review paying full cost. The fallback is
// 'standard', NEVER 'full' (#119 scope correction): a source-less fork or a
// route-from-diff error must not silently escalate ordinary work to the
// heaviest review. The AUTH/SECURITY/SCHEMA floor is preserved because
// route-from-diff derives 'full' there (route-table.tsv) AND an explicit rigor
// can no longer undercut it — condition 4's mandatory-full rule is unweakened
// whether the caller passes a rigor or omits one. Before 2026-08-20 it held only
// on the omitted path, which is exactly how the gap went unnoticed for a release.
// Dial 2 (maxDimensions) is floored the same way at its own site; crossModel is
// floored at the MERGE GATE, which compares the verdict's claimed codex against
// the diff-derived requirement and blocks a route that skipped it. rigorName (not the raw
// opts.rigor) is what gets logged/returned, so a typo like 'lite' can never
// make the verdict claim a level that did not run.
// RIGOR-DERIVE-PURE-START — self-contained (no workflow globals / no I/O); the
// route lookup is INJECTED as deriveFromDiff() so this region is node-sliceable
// and behaviorally tested in .claude/hooks/tests/run.sh. Keep it runnable in
// isolation: only const declarations + a pure function.
// MODEL TIERING (2026-08-31). Until now this workflow set no model ANYWHERE, so
// every agent — scope, reviewers, verifiers — inherited the session model. With
// an Opus session that meant a docs-only close-out spent 12 Opus agents, which
// was never a decision anyone made; it was the default nobody overrode.
//
// `reviewModel` is undefined above 'light', which means INHERIT the session
// model. Only the cheapest route is tiered down, and it is tied to the DERIVED
// rigor rather than to a caller argument — deliberately, because rigor is a
// FLOOR that an explicit value may only escalate. Deriving the model from it
// inherits that property: there is no way to ask for a cheap review of an
// AUTH/SECURITY diff, which is exactly the softening the floor exists to stop.
//
// VERIFIERS ARE NEVER TIERED DOWN, at any rigor. Their job is to REFUTE each
// finding, and only survivors block — that step is what makes findings
// trustworthy. In five review rounds on #179 it killed a "new sed dependency"
// that was pre-existing on main, a "blanking bypass" declared out of scope in
// the file header months earlier, and a .gitignore finding whose premise was
// factually wrong. Each would have sent the author editing correct code. A
// weaker verifier means more FALSE CONFIRMATIONS, and a false confirmation
// costs more than it saves: chase a phantom, edit working code, introduce a
// real defect, buy another round. There is direct evidence of that loop in this
// repo's history, so the saving is taken from discovery, never from adjudication.
const RIGOR_PRESETS = {
  full: { maxDims: 4, reviewEffort: undefined, verifyEffort: undefined },
  standard: { maxDims: 3, reviewEffort: undefined, verifyEffort: undefined },
  light: { maxDims: 2, reviewEffort: 'low', verifyEffort: 'low' },
}

// ── THE MODEL POLICY — one pure function, because three review rounds proved
// a grep cannot hold this invariant. ────────────────────────────────────────
//
// Earlier forms asserted, in shell, that a given CALL SITE did or did not name
// a model. That is a POSITIONAL question, and each round found a new way to
// answer it falsely while the suite stayed green:
//   round 1 — the pin read a single line, so wrapping the options object across
//             two lines and tiering the verifier down passed it;
//   round 2 — the pin read a region anchored at `label:`, so a `model:` key
//             placed on a line ABOVE `label:` in the same object was outside it;
//   round 2 — the scope/reviewer pins asserted the conditional spread EXISTED
//             but never that an unconditional `model:` did not sit beside it.
// Each fix relocated the gap rather than closing it — the LC-12 signature, and
// the same shape as a precondition that moved from `jq` to `awk`.
//
// So the policy stops being source text and becomes a VALUE. The tests assert
// behaviour — modelFor('verify', r) is undefined at every rigor — and the call
// sites carry no model literal at all, which leaves formatting nothing to hide
// behind. The one remaining structural check is global, not positional: exactly
// one `model:` key may exist in this file, the one inside modelOpt below.
//
// VERIFY IS UNDEFINED AT EVERY RIGOR, DELIBERATELY AND PERMANENTLY. Verifiers
// REFUTE, and only survivors block; a weaker verifier buys false confirmations,
// which cost more than they save — the author chases a phantom, edits working
// code, and buys another review round. There is direct evidence of that in this
// repo's history. This row is not a tuning knob.
//
// SCOPE IS UNDEFINED AT EVERY RIGOR, and the reason is stronger than the one
// first written here. The original note tiered scope down below `full` on the
// grounds that it was "a bounded classification that blocks nothing". That
// sentence was FALSE, and a live run proved it:
//
// SCOPE_SCHEMA requires `headSHA` AND `executorRevision` — the OBS-137 value the
// scope agent copies OFF DISK so the executor can prove it is not a stale copy
// of itself. That is not classification, it is a safety-critical mechanical
// transcription, and it is the one output no reviewer downstream re-derives.
//
// Tiered to sonnet, the agent emitted valid `dimensions` and `summary` five
// times running and OMITTED those two fields every time, exhausting the
// StructuredOutput retry cap and killing the entire workflow before a single
// reviewer spawned. Not a degraded review — NO review. The failure is also the
// worst shape available: it lands on the field whose whole purpose is proving
// the executor is current.
//
// The saving was never worth it. Scope is ONE agent out of twelve to twenty, so
// tiering it bought a few percent while making the run's single hard dependency
// the least reliable thing in it. And the original safety argument still stands
// on its own: `scope.dimensions` alone decides which reviewer lanes spawn, so a
// weaker model here can produce a review with no security lane and leave no
// trace, because a dimension never chosen appears nowhere in the output.
//
// The saving that survives is the reviewers at `light`: three agents, on the
// route where a finding is a typo, and none of them carrying a copied value.
//
// The policy is keyed by the DERIVED rigor, never by a caller argument, so it
// inherits the floor's one-way property: an explicit rigor may only ESCALATE,
// and therefore may only ever make the model STRONGER.
const MODEL_POLICY = {
  scope:  { full: undefined, standard: undefined, light: undefined },
  review: { full: undefined, standard: undefined, light: 'sonnet' },
  verify: { full: undefined, standard: undefined, light: undefined },
}
// Unknown role or rigor THROWS rather than returning undefined: "no model" and
// "I could not resolve one" must not be the same answer, or a typo silently
// buys the session model — the expensive direction here, but silence either way.
const modelFor = (role, rigorName) => {
  if (!Object.prototype.hasOwnProperty.call(MODEL_POLICY, role)) {
    throw new Error(`modelFor: unknown role ${JSON.stringify(role)}`)
  }
  if (!Object.prototype.hasOwnProperty.call(MODEL_POLICY[role], rigorName)) {
    throw new Error(`modelFor: unknown rigor ${JSON.stringify(rigorName)} for role ${role}`)
  }
  return MODEL_POLICY[role][rigorName]
}
// Spread helper: an undefined must never reach agent() as an explicit key —
// omitted means INHERIT, and the two must not be conflated.
const modelOpt = (role, rigorName) => {
  const m = modelFor(role, rigorName)
  return m ? { model: m } : {}
}
// RIGOR IS A FLOOR, NOT A PREFERENCE. An explicit rigor may only ESCALATE.
//
// The previous form returned `explicitRigor` outright and never called
// deriveFromDiff() at all, so `rigor: 'light'` on an AUTH/SECURITY diff
// silently produced a light review — while the comment here claimed the
// AUTH/SECURITY/SCHEMA floor was "preserved" and condition 4's mandatory-full
// rule "unweakened". That claim was false on exactly the path a caller
// controls, and it went unnoticed because the weaker review still reports PASS:
// a reviewer that can lower its own bar is the RA-01 self-reported-label
// surface wearing a different hat, and #133 §3 already solved the same problem
// for codex POSTURE by taking the stricter of derived-vs-passed. Rigor now does
// the same, so a mislabel can only ever cost more, never less. Field case that
// forced this (liquid-acre-wallet, 2026-08-20): a branch whose diff derives
// `full` was reviewed at `standard` because the caller passed it.
//
// Derivation is attempted whenever it could raise the bar, so an explicit rigor
// no longer buys a caller out of the route lookup. A derive failure cannot
// lower anything — it falls back to the explicit value (or 'standard').
const RIGOR_RANK = { light: 1, standard: 2, full: 3 }
// hasOwnProperty, not truthiness: RIGOR_PRESETS is a plain object, so a bare
// `RIGOR_PRESETS['constructor']` walks the prototype chain and returns Object —
// truthy. With a failed derivation that made `rigor:'constructor'` read as a
// valid preset whose .maxDims is undefined: ZERO review lanes, and a verdict
// block claiming `rigor: constructor` for admin-merge-gate to parse.
const isPreset = (x) => Object.prototype.hasOwnProperty.call(RIGOR_PRESETS, x)
const stricterRigor = (a, b) => {
  if (!isPreset(a)) return isPreset(b) ? b : null
  if (!isPreset(b)) return a
  return RIGOR_RANK[a] >= RIGOR_RANK[b] ? a : b
}
const deriveRigorName = (explicitRigor, deriveFromDiff) => {
  const explicit = isPreset(explicitRigor) ? explicitRigor : null
  let derived = null
  try { derived = deriveFromDiff() } catch (_) { derived = null }
  // `none` IS A REAL DERIVED LEVEL, NOT A FAILED DERIVATION (#324).
  //
  // It is deliberately NOT in RIGOR_PRESETS — there is no such thing as a
  // review configured to `none`, which is the whole point — so without this
  // branch it fell into `!isPreset(derived) -> null` and then the 'standard'
  // fallback, running the exact review the derivation had just said was not
  // owed. That is the failure mode #324 exists to remove, reproduced inside the
  // tool it was meant to stop calling.
  //
  // THE FLOOR-RAISER PROPERTY IS PRESERVED, and that is why `!explicit` is part
  // of the test: an explicit rigor may still ESCALATE a `none` diff into a real
  // review (a caller who genuinely wants one on a docs PR asks for it and gets
  // it). What can no longer happen is a review materialising by DEFAULT where
  // none is owed. Rigor remains one-way: explicit can only ever buy more.
  if (derived === 'none' && !explicit) return 'none'
  if (!isPreset(derived)) derived = null
  const applied = stricterRigor(explicit, derived)
  return applied || 'standard'
}
// A SCOPED ROUND IS NEVER `none` (K2 depth review). Its target is the fix range,
// and a docs-only fix derives `none` — which took the #324 NOT_REQUIRED exit
// BEFORE the carve-out and every priorFindings guard ran, so an AUTH PR's round
// 2 with outstanding MUST_FIX findings returned "no review owed" and never
// re-verified them. Outstanding findings are a review already in progress, so a
// scoped round with no explicit rigor gets a 'standard' FLOOR — passed as the
// explicit value, which deriveRigorName only ever escalates from. An explicit
// rigor is untouched; a full round (priorCount 0) is untouched.
//
// A CROSS-REPO RUN IS NEVER `none` EITHER (sixth codex review of #437). Its
// paths are classified by the SESSION's route table — deliberately, since the
// reviewed checkout's own router is untrusted code — and a foreign table's
// `none` means only "this vocabulary does not recognise these paths". A policy
// written for another repository may ESCALATE a review; it may not EXEMPT one.
// Same floor, same mechanism.
//
// THE FLOOR BEATS AN EXPLICIT `light` (seventh codex review of #437). The first
// cut returned any valid explicit preset untouched, so `rigor: 'light'` quietly
// undercut the documented minimum — a floor a caller can lower is not a floor.
// An explicit rigor ABOVE the floor (`full`) still escalates; outside a scoped or
// cross-repo run an explicit rigor is untouched, exactly as before.
const scopedRoundRigorFloor = (explicitRigor, priorCount, crossRepo) => {
  if (!(priorCount > 0 || crossRepo === true)) return explicitRigor
  return isPreset(explicitRigor) && RIGOR_RANK[explicitRigor] > RIGOR_RANK.standard ? explicitRigor : 'standard'
}
// DIAL 2 (maxDimensions) IS A FLOOR TOO, and it lives HERE — inside the
// sliceable region — for the same reason resolveCeiling was moved into
// VERIFY-PLAN-PURE. Round-5 review reproduced an evasion that renamed the
// binding, kept every pinned substring present, restored BOTH defects, and
// left the suite fully green: text pins are not coverage. A behavioural case
// over a pure function is.
// The defects it closes: `{ maxDimensions: 1 }` on a diff deriving 'full'
// produced a ONE-lane review while the verdict block still reported
// `rigor: full` for the merge gate to parse; and `-1` is truthy, so
// `slice(0, -1)` silently DROPPED the last dimension instead of failing.
const resolveMaxDims = (presetMaxDims, requested) => (
  Number.isInteger(requested) && requested > 0
    ? Math.max(presetMaxDims, requested)
    : presetMaxDims
)
// RIGOR-DERIVE-PURE-END
// Live route lookup: run route-from-diff.sh (the RA-01 enforcement surface) on
// the target diff and return its parsed {route, requires}, or null / a throw when
// the script/CLI is unavailable or errors (source-less fork, no gh, empty/bad
// range) — which deriveRoute() turns into "no derivation": deriveRigorName()'s
// 'standard' fallback, and a scoped re-review that must name its route (K2,
// ROUTE-RISK-PURE). Since K1 it also takes the repo scope. COST CHANGE (2026-08-20):
// this now runs on EVERY call, explicit-rigor callers included, because the
// derived level is what stops an explicit value undercutting the mandatory floor.
// Such a caller now pays one git/`gh pr diff` lookup it previously skipped —
// deliberate, and cheap beside a review it could otherwise have downgraded.
// RIGOR-GLUE-PURE-START — takes `target` as a PARAM (no closure) and resolves
// the route script via the $RFD_SCRIPT override (else git-common show-toplevel),
// so this region is node-sliceable and its pr:/range: branching + gh/--stdin
// wiring + JSON extraction are BEHAVIORALLY tested in .claude/hooks/tests/run.sh
// (a fake gh + the real route-from-diff.sh), not merely source-grep-pinned (the
// #119 round-1 tests SHOULD_FIX). No top-level I/O — the I/O runs only on call.
// The env seam matches the codebase idiom ($ROUTE_TABLE / $OBS_LOG /
// $CORRECTIONS_STORE); it is unset in production, where the script resolves off
// the repo root like every other RA-0x reader.
// Returns route-from-diff.sh's PARSED output ({route, requires:{rigor,codex}}),
// not just the rigor: the K2 carve-out needs the derived ROUTE too, and one
// lookup now feeds both (normalizeDerivation, in ROUTE-RISK-PURE, validates it).
// `scope` is K1's parsed repo scope, or null for the session repo.
const routeFromDiff = (target, scope) => {
  // Parse HERE, from this function's own param — the region is sliced and run
  // standalone, so it must not read a module-level binding (#264).
  const _t = parseTarget(target)
  const cp = require('child_process'), fs = require('fs')
  // The router is ALWAYS the SESSION's, scoped or not. A cross-repo review must
  // never EXECUTE a script from the checkout under review: that tree may be the
  // PR itself, and a router it ships can print `rigor: none` (no review owed) or
  // a benign route (carve-out cleared) — the self-authored label RA-01 exists to
  // take away, in executable form. The first cut preferred the reviewed repo's
  // router for its money vocabulary; the depth review of this change named the
  // hazard, and a vocabulary is not worth running untrusted code for. Scoping
  // changes only WHAT is diffed (gh --repo, and cwd for a range), never which
  // code classifies it.
  let script = (typeof process !== 'undefined' && process.env && process.env.RFD_SCRIPT) || null
  if (!script) {
    try {
      script = cp.execFileSync('git', ['rev-parse', '--show-toplevel'], { encoding: 'utf8' }).trim() +
        '/.claude/hooks/route-from-diff.sh'
    } catch (_) { return null }
  }
  if (!fs.existsSync(script)) return null
  let out
  if (target.startsWith('pr:')) {
    // PR → resolve the changed paths, feed them to route-from-diff via --stdin.
    // execFileSync + input (no shell string) so a path with spaces / an odd PR
    // selector cannot break the command line.
    const files = cp.execFileSync('gh', ['pr', 'diff', _t.arg, '--name-only'].concat(scope ? ['--repo', scope.repo] : []),
      { encoding: 'utf8', timeout: 60000 })
    out = cp.execFileSync('bash', [script, '--stdin'],
      { input: files, encoding: 'utf8', timeout: 60000 })
  } else {
    // range:a..b → hand the range to route-from-diff (it runs git diff --name-only
    // itself, in its cwd — which is why a scoped run sets cwd to the reviewed checkout)
    out = cp.execFileSync('bash', [script, _t.arg],
      { encoding: 'utf8', timeout: 60000, ...(scope ? { cwd: scope.repoPath } : {}) })
  }
  return JSON.parse(out)
}
// AN EMPTY DIFF IS NOT A CLEAN REVIEW, AND NEITHER IS A BROKEN ONE.
// Reachable in normal use: the parent-close gate (ticket-lifecycle.md) runs
// after every subitem has merged, so the DEFAULT target
// `range:origin/main..HEAD` evaluated from `main` is empty — the run would
// examine nothing and certify PASS.
//
// The first cut of this guard caught that case and then fail-OPENed on every
// other probe error, which review showed was worse than the hole it closed: a
// TYPO'D ref (`orgin/main..HEAD`) makes git exit 128, execSync throws, the
// catch swallowed it, and the run proceeded with the broken command
// interpolated verbatim into every downstream agent prompt. Reviewers ran an
// erroring `git diff`, saw nothing, and could report clean over nothing. The
// gate this change adds prescribes two hand-copied 40-char SHAs with a `^1`
// suffix — the highest-typo-risk target in the system — so that path was the
// likely one, not the exotic one.
//
// So the two failures are separated. The DECISION is pure and testable; only
// the probe itself does I/O.
// Classify on the CODE, not a bare status. A first cut treated `status === null`
// as "never ran", which review caught as re-opening the very hole: a probe
// killed by the 60s timeout gives `status=null code=ETIMEDOUT`, and one whose
// output overflows the buffer gives `status=null code=ENOBUFS` — both are
// commands that RAN. A hung `gh pr diff` would have failed open. (The first
// cut's own test pinned `null -> unprobeable`, locking the hole in place.)
//   ENOENT / status 127 / status undefined -> the tool never ran (no git, no gh,
//                             spawn failure) => fail OPEN, a source-less fork
//                             still gets its review
//   ENOBUFS                -> the tool ran and produced MORE output than the
//                             buffer holds, so the diff is definitively
//                             NON-EMPTY => fail OPEN, there is something to review
//   ETIMEDOUT / any other  -> the tool RAN and did not resolve the target
//                             => fail LOUD, this is mis-specified or hung
const classifyProbeFailure = (status, code) => (
  (code === 'ENOENT' || code === 'ENOBUFS' || status === 127 || status === undefined)
    ? 'unprobeable' : 'rejected'
)
// argv, NOT a shell string. `routeRigorFromDiff` ten lines above uses
// execFileSync deliberately — "no shell string, so a path with spaces / an odd
// PR selector cannot break the command line" — and a first cut of this guard
// silently departed from that precedent with execSync over an interpolated
// `target`. Review caught it: this gate exists precisely because the target is
// a hand-copied, high-typo-risk string, so a stray `;` or backtick reaching a
// shell is the wrong failure. It is not a live exploit (the target is
// operator-typed) but there is no reason to take the risk when the argv form
// is right there.
const assertUsableTarget = (bin, args, describe) => {
  let out = ''
  try {
    // require() locally: the module-level `cp` is function-scoped to
    // routeRigorFromDiff, so referencing it here would ReferenceError.
    out = require('child_process').execFileSync(bin, args, { encoding: 'utf8', timeout: 60000, stdio: ['ignore', 'pipe', 'pipe'] }).trim()
  } catch (err) {
    if (classifyProbeFailure(err && err.status, err && err.code) === 'unprobeable') return
    const detail = (err && err.stderr ? String(err.stderr).trim().split('\n')[0] : '') || `exit ${err && err.status}`
    throw new Error(
      `REVIEW DID NOT RUN — ${describe} could not be resolved: ${detail}. ` +
      'NO VERDICT WAS PRODUCED, and this is NOT a clean review: nothing was examined. ' +
      'Check the range — at parent close it is ' +
      '`range:<first-subitem-merge-sha>^1..<last-subitem-merge-sha>`, and an unfetched ' +
      'or mistyped SHA lands here. Under integration mode `parent-branch` NOTHING has ' +
      'merged to main yet, so that form does not apply — pass ' +
      '`range:origin/main...origin/<parent-branch>` (THREE dots: the merge-base, so main\'s own ' +
      'later commits are not read as the parent deleting them).')
  }
  if (out === '') {
    throw new Error(
      `REVIEW DID NOT RUN — ${describe} is EMPTY, so there is nothing to review. ` +
      'NO VERDICT WAS PRODUCED, and this is NOT a clean review. ' +
      'Under integration mode `direct`, every subitem is already merged at parent ' +
      'close, so the default `range:origin/main..HEAD` reviews nothing — pass the ' +
      'parent span explicitly, e.g. ' +
      '`range:<first-subitem-merge-sha>^1..<last-subitem-merge-sha>`. Under ' +
      '`parent-branch` nothing has merged yet — pass ' +
      '`range:origin/main...origin/<parent-branch>` (three dots). Which one applies is READ ' +
      'from `.claude/hooks/integration-mode.sh`, never guessed.')
  }
}
// RIGOR-GLUE-PURE-END
// ROUTE-RISK-PURE-START — self-contained (no workflow globals / no I/O); node-
// sliced and behaviourally tested in .claude/hooks/tests/run.sh. K2 of the
// 2026-09-26 liquid-acre-wallet back-port (LA PR #774 round 5).
//
// ONE DERIVATION, VALIDATED ONCE. The route lookup feeds two decisions — Dial 1
// rigor and the scoped-re-review carve-out — so it runs once and its shape is
// checked here. Anything that is not a non-empty route plus a KNOWN rigor level
// is "no derivation": a half-parsed answer must never read as a benign one.
const DERIVED_RIGORS = ['none', 'light', 'standard', 'full']
const normalizeDerivation = (parsed) => {
  if (!parsed || typeof parsed !== 'object') return null
  const route = typeof parsed.route === 'string' ? parsed.route.trim() : ''
  const rigor = (parsed.requires && parsed.requires.rigor) || ''
  if (route === '' || DERIVED_RIGORS.indexOf(rigor) === -1) return null
  return { route, rigor }
}
// null = no answer at all (threw, no script, not an object). A MALFORMED answer
// keeps only its route string, with rigor null: rigor then takes the 'standard'
// fallback, the carve-out treats the derivation as unavailable, and the route
// string can still escalate it (highRiskDecision) — never vouch for it.
const deriveRoute = (lookup) => {
  let parsed
  try { parsed = lookup() } catch (_) { return null }
  const ok = normalizeDerivation(parsed)
  if (ok) return ok
  // MALFORMED: keep each field that is individually valid, because each may
  // still ESCALATE. The first cut kept only the route, so an answer carrying a
  // valid `rigor: full` but no route was discarded whole and rigor fell to the
  // 'standard' fallback — a parse defect LOWERING the bar (fifth codex review of
  // #437), the one direction this may never go. The pair still fails
  // normalizeDerivation, so it never VOUCHES for a scoped round.
  const obj = parsed && typeof parsed === 'object' ? parsed : null
  const route = obj && typeof obj.route === 'string' ? obj.route.trim() : ''
  // Only a level ABOVE the 'standard' fallback may survive a malformed answer:
  // keeping a malformed `none` or `light` would lower the bar instead.
  // A malformed answer whose ROUTE names a high-risk class implies `full` too:
  // otherwise the route escalated only the scoped-round carve-out, never rigor,
  // and an AUTH route with a garbled rigor was reviewed at the 'standard'
  // fallback (eighth codex review of #437, taken as hardening).
  const rigor = (obj && obj.requires && obj.requires.rigor === 'full') || HIGH_RISK_ROUTE.test(route) ? 'full' : null
  return (route || rigor) ? { route, rigor } : null
}
// THE CARVE-OUT KEYED OFF AN OPTIONAL LABEL. Before this, the AUTH/SECURITY/
// SCHEMA no-scope rule — billed as "ENFORCED IN CODE (not left to caller
// memory)" — was `/AUTH|…/.test(opts.route || '')`. Omit `route`, or misspell
// it, and an AUTH-class round 2 scoped itself via priorFindings: the guarantee
// reduced to exactly the caller memory it claimed not to depend on. LA's round-5
// review found it in their fork; canon carried the identical line.
//
// So high-risk is now the STRICTER of three signals, the rule codex-review's
// choosePostureKey already applies to posture — a mislabel can only escalate
// (and see below: the derivation too can only escalate):
//   the passed label names AUTH/SECURITY/SCHEMA/MIGRATION,
//   the DIFF-DERIVED route does, or
//   the diff derives rigor `full` — which is how route-table.tsv marks MONEY
//   (reported as STANDARD FEATURE) and this repo's own enforcement layer.
//
// THE DERIVATION CAN ONLY ESCALATE, NEVER VOUCH — and the label is therefore
// REQUIRED on every scoped round. A scoped round's target is, by the guards
// below, the FIX RANGE (range:<prev-round-tip>..HEAD), so the diff-derived route
// describes the fix, not the PR. An AUTH PR whose round-2 fix touches only a
// non-auth helper derives STANDARD FEATURE — and the carve-out exists precisely
// for "untouched high-stakes code where fix↔existing-code interactions hide".
// The first cut of this back-port let a benign fix-range derivation stand in for
// the missing label, which reopened the very hole it closed; the depth review of
// this change reproduced it. (Same class as OBS-255/220: a fix for a finding
// containing a smaller instance of it.) So: any derivation that says high-risk
// refuses; otherwise the caller must NAME the PR's route, because nothing else
// in reach can speak for the untouched code.
//
// AND A DERIVATION THAT FAILED MUST NOT READ AS A BENIGN ONE (OBS-254). The
// lookup has been dead in the workflow runtime before — `require` absent, every
// call throwing into a catch — and it failed into a plausible default. Here a
// failed derivation contributes nothing, and the log says the decision rested on
// the label alone — never silently.
//
// A NON-STRING LABEL still ESCALATES (the pre-back-port code coerced it, so
// `route: ["AUTH"]` from JSON args counted, and dropping that would be a quiet
// regression), but it cannot VOUCH: on a scoped round it throws.
const HIGH_RISK_ROUTE = /AUTH|SECURITY|SCHEMA|MIGRATION/i
// The canonical routes that may VOUCH for a scoped round: the 7-route table
// minus the two the carve-out exists for. Matched after upper-casing and
// collapsing ASCII whitespace only — a zero-width or other invisible character
// is not whitespace here, so it cannot smuggle a non-route past the list.
const VOUCHING_ROUTES = ['TYPO/DOC', 'BUG FIX', 'UI FEATURE', 'ARCHITECTURE', 'STANDARD FEATURE']
// The ONLY aliases: the two short forms canon itself writes in the fork
// template's route quick reference ("UI → …", "STANDARD → …"), so a caller
// copying canon is not refused. Nothing guessed — `BUGFIX` stays a non-route.
const ROUTE_ALIASES = { UI: 'UI FEATURE', STANDARD: 'STANDARD FEATURE' }
const canonicalRouteLabel = (s) => {
  const c = String(s).toUpperCase().replace(/[ \t]+/g, ' ').trim()
  return Object.prototype.hasOwnProperty.call(ROUTE_ALIASES, c) ? ROUTE_ALIASES[c] : c
}
const highRiskDecision = (passedRoute, derived) => {
  const label = typeof passedRoute === 'string' ? passedRoute.trim() : ''
  let coerced = ''
  try { coerced = passedRoute === undefined || passedRoute === null ? '' : String(passedRoute).trim() } catch (_) { coerced = '' }
  const labelMalformed = passedRoute !== undefined && passedRoute !== null && typeof passedRoute !== 'string'
  const d = normalizeDerivation(derived && { route: derived.route, requires: { rigor: derived.rigor } })
  // A MALFORMED derivation is "unavailable" — it cannot vouch that a round is
  // safe to scope — but its route string may still ESCALATE. Discarding an
  // answer that says AUTH because its rigor field was garbled would let a
  // parse defect lower the bar, which is the one direction this may never go.
  const rawRoute = derived && typeof derived.route === 'string' ? derived.route : ''
  const basis = []
  if (HIGH_RISK_ROUTE.test(coerced)) basis.push(`route label "${coerced}"`)
  if (HIGH_RISK_ROUTE.test(rawRoute)) basis.push(`diff-derived route ${rawRoute.trim()}`)
  // Read off the RAW derivation, like the route above: a malformed answer's
  // `full` still escalates even though it cannot vouch.
  if (derived && derived.rigor === 'full') basis.push('diff-derived rigor full')
  return { highRisk: basis.length > 0, basis, derivationAvailable: !!d, derived: d, label, labelMalformed }
}
// priorCount = priorFindings.length. Zero = a full round, never refused here.
// Order matters: the carve-out's own refusal first (its message is the more
// useful one), then the label requirement.
const assertScopedReReviewAllowed = (passedRoute, derived, priorCount) => {
  const dec = highRiskDecision(passedRoute, derived)
  if (!(priorCount > 0)) return dec
  if (dec.highRisk) {
    throw new Error(
      `This change is AUTH/SECURITY/SCHEMA-class (${dec.basis.join(' + ')}) — it must re-review the FULL range ` +
      'every round (patterns/token-efficiency.md §2 carve-out). Do not pass priorFindings; pass the full target ' +
      '(range:origin/main..HEAD or pr:<N>). A label cannot lower this: the stricter of label and diff applies.')
  }
  if (dec.labelMalformed) {
    throw new Error(
      `Scoped re-review (priorFindings) needs route as a STRING naming the PR's route; got ${JSON.stringify(passedRoute)}. ` +
      'A malformed label may escalate the carve-out but cannot vouch for it.')
  }
  if (dec.label === '') {
    throw new Error(
      'Scoped re-review (priorFindings) with NO route. A scoped round\'s target is the FIX RANGE, so a route derived ' +
      'from it describes the fix, not the PR — it can escalate the AUTH/SECURITY/SCHEMA carve-out ' +
      '(patterns/token-efficiency.md §2) but never clear it' +
      (dec.derivationAvailable ? '' : ', and here the route could not be derived at all (OBS-254)') +
      '. Pass route: "<the PR\'s route>", or drop priorFindings for a full round.')
  }
  // A label VOUCHES, so it must BE a route. Round 2 of this change's depth review
  // reproduced the smaller instance: the empty check above closed "omit route"
  // and left "misspell route" open — `AUHT/SECURITY`, `x`, `none`, a zero-width
  // space all cleared the carve-out, because the only test was that SOMETHING
  // was typed. The high-risk routes already refused above, so what may vouch is
  // exactly the rest of the canonical 7 (feature-mode-workflow.md §"7-route").
  if (VOUCHING_ROUTES.indexOf(canonicalRouteLabel(dec.label)) === -1) {
    throw new Error(
      `Scoped re-review (priorFindings) route "${dec.label}" is not a canonical route, so it cannot vouch that this PR ` +
      `is outside the AUTH/SECURITY/SCHEMA carve-out. Pass one of: ${VOUCHING_ROUTES.join(', ')} — or, for an ` +
      'AUTH/SECURITY/SCHEMA-MIGRATION PR, drop priorFindings and re-review the full range.')
  }
  return dec
}
// The log line for an ALLOWED scoped round — pure so its honesty is tested: it
// must say the LABEL is what cleared the carve-out, and when there was no
// derivation to escalate with, that the label stood ALONE.
const scopedReReviewNote = (dec) => dec.derivationAvailable
  ? `scoped re-review allowed on route "${dec.label}"; the fix range derives ${dec.derived.route} ` +
    `(rigor ${dec.derived.rigor}), which did not escalate it. The fix range cannot vouch for the untouched PR — ` +
    'the label did.'
  : `scoped re-review allowed ON THE LABEL ALONE: the route could NOT be derived from the diff (OBS-254 class), ` +
    `so the carve-out rests on the caller's route "${dec.label}". If that label is wrong, this round is under-scoped.`
// ROUTE-RISK-PURE-END
// ONE lookup, K1-scoped, feeding both Dial 1 and the K2 carve-out.
const DERIVED = deriveRoute(() => routeFromDiff(target, SCOPE))
// SCOPED RE-REVIEW (round 2+): when priorFindings are supplied, this run is a
// FRESH review of the fix-commit range (the caller sets `target` to that range),
// PLUS a re-verification that each prior finding is resolved. Not a cache resume
// — the reviewers re-read, just over the smaller changed region. Empty/absent =
// a normal full-scope round. Defined HERE, above rigorName, because a scoped
// round takes a rigor floor (scopedRoundRigorFloor) so it can never exit at `none`.
const priorFindings = (opts && Array.isArray(opts.priorFindings)) ? opts.priorFindings : []
const rigorName = deriveRigorName(scopedRoundRigorFloor(opts && opts.rigor, priorFindings.length, SCOPE !== null), () => DERIVED && DERIVED.rigor)

// REFUSE AT `none` (#324). The adversarial review runs IF AND ONLY IF the diff
// derives rigor `full`; at `none` (docs-only / UI-only) nothing heavier than the
// implementing agent's own route-hat self-review is owed.
//
// It refuses rather than quietly running something small, because the cost this
// ticket exists to remove was never the review's SIZE — it was that the review
// ran at all. Measured (liquid-acre-wallet PR #1012): one docs-only PR took TWO
// independent adversarial runs eight hours apart, the second of them at `light`.
// A cheap review on a PR that owes none is still a review nobody needed, and it
// still produces a verdict block that makes the next reader think one was
// required.
//
// The exit is deliberately NOT an error: nothing went wrong. It names the escape
// hatch, because a caller who genuinely wants a review here is entitled to one —
// rigor is a floor-raiser and an explicit value still escalates.
if (rigorName === 'none') {
  log(`No adversarial review is owed for ${target}${SCOPE ? ` in ${SCOPE.repo}` : ''}: the diff derives rigor \`none\` ` +
      `(docs-only or UI-only). Per #324 the adversarial review runs iff rigor is \`full\`; ` +
      `everything below that takes the implementing agent's self-review with its route's hat.`)
  return {
    target,
    // K1: the same repo-scope disclosure the full return carries.
    ...(SCOPE ? { repo: SCOPE.repo, repoPath: SCOPE.repoPath, repoScopeVerified: { dir: SCOPE.dirVerified, remote: SCOPE.remoteVerified } } : {}),
    rigor: 'none',
    ran: false,
    reason: 'derived-rigor-none-no-adversarial-review-owed',
    verdict: 'NOT_REQUIRED',
    // No verdict BLOCK is emitted on purpose. admin-merge-gate §4a-ter derives
    // the same `none` itself and skips its verdict-block check; handing it a
    // block here would post an artifact asserting a review happened when the
    // correct record is that none was needed.
    note: 'To review anyway, pass an explicit rigor (e.g. rigor:"standard") — it escalates.',
  }
}

const rigor = RIGOR_PRESETS[rigorName]
// Dial 2 floor — resolveMaxDims is defined in RIGOR-DERIVE-PURE so it is
// reachable by the offline suite; see the comment there for what it closes.
const maxDims = resolveMaxDims(rigor.maxDims, opts && opts.maxDimensions)
// Every command is built by scopedCommands (REPO-SCOPE-PURE), so the K1 repo
// scope reaches all of them from one place and none can be missed.
const diffCmd = CMDS.diffCmd
assertUsableTarget(CMDS.probeBin, CMDS.probeArgs, `the review target \`${target}\`${SCOPE ? ` in ${SCOPE.repo}` : ''}`)
// The exact commit this review covers (RA-03, #101). Emitting it in the verdict
// block lets the merge gate reject the review once a later fix moves the head —
// a stale PASS must not clear the gate. Resolved from the same target the diff
// keys off, so it is the head actually reviewed, not whatever HEAD is at merge.
// The SHA must identify the tip that was actually DIFFED, not the shell's HEAD.
// `git rev-parse HEAD` was correct while every range ended at HEAD, and the
// parent-close range canon now prescribes does not: `range:origin/main...<parent
// -branch>` reviews a BRANCH the session is not sitting on. The verdict block's
// `targetSHA` is what `admin-merge-gate.sh` §4 compares against the PR head to
// refuse a stale review, so a targetSHA decoupled from the reviewed content
// makes that guard assert something it did not check — a review of branch X
// certified against whatever HEAD happened to be.
// The endpoint resolver now lives in TARGET-PARSE-PURE as rangeTipOf(arg) and
// takes the PARSED arg. It used to re-derive `.slice(6)` here, which was a THIRD
// normalization of the same value — the exact drift #264's reverted guard died of.
const shaCmd = CMDS.shaCmd

// SCOPED RE-REVIEW (round 2+): see priorFindings, defined above rigorName.
// Carve-out ENFORCED IN CODE (not left to caller memory — the exact "prose-
// remembered process" failure close-out.js was built to kill): AUTH/SECURITY/
// SCHEMA/MIGRATION routes re-review the FULL range every round. Scoping one is a
// caller error → fail closed, loudly, rather than silently skip a full re-read
// of untouched high-stakes code where fix↔existing-code interactions hide.
// The decision is assertScopedReReviewAllowed (ROUTE-RISK-PURE): the STRICTER of
// the label and the diff, and a scoped round that can decide neither throws.
const scopedReReview = assertScopedReReviewAllowed(opts && opts.route, DERIVED, priorFindings.length)
// Companion guard to the carve-out above, and the same principle: a contract
// left to caller memory is not enforced. `priorFindings` makes every reviewer
// prompt assert "the diff above is the FIX RANGE, not the whole PR" — but the
// diff command keys off `target` independently, so passing `pr:<N>` alongside
// priorFindings hands reviewers the FULL diff under a prompt telling them it is
// only the delta. They then skim code they were told was already reviewed and
// the round can report clean over lines no round ever read. Caught live on
// PR #87 round 2, where the reviewer diagnosed its own prompt as being in
// exactly this state.
// A prefix check is a SYNTAX check, not a fix-range check — the DEFAULT target
// 'range:origin/main..HEAD' is itself the whole-PR diff and would sail through
// one. So: demand an EXPLICIT target, and reject the ranges that mean "whole
// PR" by construction. (Round-3 catch on the round-2 fix: the first version of
// this guard closed the pr:<N> shape but left the likelier accident — simply
// omitting target — wide open.)
if (priorFindings.length && !(opts && opts.target)) {
  throw new Error(
    `priorFindings requires an EXPLICIT fix-range target. Omitting target falls back to ` +
    `'range:origin/main..HEAD', which IS the whole-PR diff — reviewers would be handed everything ` +
    `under a prompt asserting it is only the delta. Pass target: "range:<prev-round-tip>..HEAD".`
  )
}
if (priorFindings.length && !target.startsWith('range:')) {
  throw new Error(
    `priorFindings requires a FIX-RANGE target, got "${target}". A scoped re-review tells reviewers ` +
    `the diff is only the delta since the last round; pairing that with a whole-PR target silently ` +
    `under-scopes them. Pass target: "range:<prev-round-tip>..HEAD", or drop priorFindings for a full round.`
  )
}
// NOTE: this is a heuristic denylist and cannot be complete — `range:<merge-base-sha>..HEAD`
// is equally whole-PR and unmatchable by shape. It covers the forms a caller actually
// slips into: two-dot, three-dot (the standard PR-diff idiom), and an empty right side.
if (priorFindings.length && /^range:(origin\/)?(main|master)\.\.\.?(HEAD|origin\/HEAD)?$/.test(target)) {
  throw new Error(
    `Target "${target}" is the whole-PR range, so it cannot be a scoped re-review. Pass the range ` +
    `since the LAST ROUND's tip (range:<prev-round-tip>..HEAD), or drop priorFindings for a full round.`
  )
}
// Logged only once EVERY scoped-round guard above has passed, so it never
// announces a round that the next guard refuses.
if (priorFindings.length) log(scopedReReviewNote(scopedReReview))
const reReviewNote = priorFindings.length
  ? `\n\nRE-REVIEW ROUND: the diff above is the FIX RANGE since the last review round, not the whole PR. ` +
    `Two jobs: (a) review these changes for any NEW problem the fix introduced; (b) RE-VERIFY each prior finding below is ` +
    `actually resolved by the current code — if one is not fully fixed, re-flag it at its original severity with evidence. ` +
    `Prior findings: ${JSON.stringify(priorFindings.map(f => ({ severity: f.severity, file: f.file, issue: f.issue })))}`
  : ''
// K1: the repository note for every prompt below ('' when unscoped). The scope
// agent's variant also tells it to stop the run on an unreadable checkout.
const REPO_NOTE_SCOPE = repoNote(SCOPE, 'scope') + checkoutHeadInstruction(SCOPE)
const REPO_NOTE = repoNote(SCOPE, 'review')

// EXECUTOR_REVISION (OBS-137) — the running script's identity, compared against
// the copy ON DISK before any dimension agent spawns.
//
// WHY. `Workflow({name: "review-adversarial"})` resolved a STALE COPY of this
// file for most of the 2026-08-29 session. Five of eight saved run-scripts had
// zero occurrences of `verifierResult` / `laneResult` / `deadLaneNames` — the
// #186 LC-13 machinery — while the repo file had all of them. Measured
// consequence: PR #202's review returned PASS with FIVE DEAD AGENTS, their
// findings bucketed as `refuted` by the pre-#186 code; the identical target run
// via `scriptPath` returned BLOCK and surfaced a real MUST_FIX the stale run had
// buried. The fix was merged, its tests passed, hooks-guardrails described it —
// and it was not the code that ran.
//
// What caught it was a human noticing the SHAPE of a result was wrong. That is
// not a mechanism, so this is one.
//
// THE SUFFIX IS A CONTENT FINGERPRINT, NOT A HAND-TYPED TAG. #206's own review
// found that a revision a human must remember to bump leaves the guard passing
// vacuously on exactly the class it exists to catch — the check can only fire
// when the two values DIFFER, so an un-bumped revision means a stale copy
// reports itself as current. The suffix is therefore the first 8 hex of
// sha256(this file, with THIS line neutralized), per scripts/executor-fingerprint.sh,
// and the hook suite pins the two together. Any edit to this file reds the suite
// until the revision is refreshed. Regenerate with:
//     bash scripts/executor-fingerprint.sh .claude/workflows/review-adversarial.js
//
// The check costs no extra agent — the scope agent already reads the repo, so it
// reports the on-disk value and the pure region below compares.
const EXECUTOR_REVISION = 'ra-2026-09-27-dc5760bc'
const SCOPE_SCHEMA = {
  type: 'object', required: ['dimensions', 'summary', 'headSHA', 'executorRevision'],
  properties: {
    summary: { type: 'string' },
    dimensions: { type: 'array', items: { type: 'string', enum: Object.keys(DIMENSIONS) } },
    headSHA: { type: 'string' }, // the commit SHA this review covers (RA-03, #101)
    executorRevision: { type: 'string' }, // OBS-137: the EXECUTOR_REVISION found ON DISK
  },
}
// A SCOPED run's scope agent must also TRANSCRIBE the checkout evidence that
// checkoutEvidenceFailure judges (final codex review of #437). Unscoped runs use
// SCOPE_SCHEMA itself, unchanged.
const SCOPE_SCHEMA_SCOPED = {
  ...SCOPE_SCHEMA,
  required: SCOPE_SCHEMA.required.concat(['checkoutEvidence']),
  properties: {
    ...SCOPE_SCHEMA.properties,
    checkoutEvidence: {
      type: 'object', required: ['remotes', 'head', 'toplevel', 'trackedStatus'],
      properties: {
        remotes: { type: 'string' },       // exact output of the redacting `git remote -v` command
        head: { type: 'string' },          // exact output of `git -C … rev-parse HEAD`
        toplevel: { type: 'string' },      // exact output of `git -C … rev-parse --show-toplevel`
        trackedStatus: { type: 'string' }, // exact output of `git -C … status --porcelain --untracked-files=no` ('' when clean)
      },
    },
  },
}
const FINDINGS_SCHEMA = {
  type: 'object', required: ['findings'],
  properties: {
    findings: {
      type: 'array',
      items: {
        type: 'object', required: ['severity', 'file', 'issue', 'evidence'],
        properties: {
          severity: { type: 'string', enum: ['MUST_FIX', 'SHOULD_FIX', 'NOTE'] },
          file: { type: 'string' }, line: { type: 'number' },
          issue: { type: 'string' }, evidence: { type: 'string' }, suggestion: { type: 'string' },
        },
      },
    },
  },
}
// `outcome` (#389) makes the THIRD verify result expressible. `confirmed: false`
// used to carry two opposite meanings — "I refuted this" and "I could not tell" —
// and the pure region could not separate them, so an unadjudicated MUST_FIX
// certified PASS. Required, so a conforming run always states which it is;
// `verifierResult()` still reads the reason when an older runtime omits it.
const VERDICT_SCHEMA = {
  type: 'object', required: ['confirmed', 'reason', 'outcome'],
  properties: {
    confirmed: { type: 'boolean' },
    reason: { type: 'string' },
    outcome: { type: 'string', enum: ['confirmed', 'refuted', 'unverifiable'] },
  },
}
// Cross-model lane: FINDINGS_SCHEMA plus availability — a machine without the
// codex CLI must produce { ran:false, findings:[] }, never a failed run.
const CROSS_SCHEMA = {
  type: 'object', required: ['ran', 'reason', 'findings'],
  properties: {
    ran: { type: 'boolean' },
    reason: { type: 'string' },
    findings: FINDINGS_SCHEMA.properties.findings,
  },
}

// ── RA-04 (#102): mechanical digest injection at every sub-agent spawn ──────
// This executor spawns fresh sub-agents — the dimension reviewers, the
// refutation skeptics that gate a fix, and the cross-model conduit. Each is born
// blind: its prompt and nothing else. The #98 re-absorption design names this the
// WORST case — an agent judging or fixing a money-handling surface with LESS
// context than the agent that wrote the original code. So the rules digest is
// injected HERE, in code, on EVERY agent() spawn — never left to the
// orchestrator's memory or the caller's brief. This is the strongest enforceable
// form for the executor path: it is runnable code, so it fires by construction
// and cannot be forgotten, and a bare (un-wrapped) agent() spawn is caught by a
// contract test in .claude/hooks/tests/run.sh. Idempotent: a prompt that already
// references the digest is not re-injected (the acceptance-criterion guard). The
// digest itself is RA-02's generated RULES.digest.md (≤80 lines, prompt-cache
// friendly), read fresh at spawn so the sub-agent re-absorbs the LIVE rules.
// RA04-PURE-START — self-contained (no workflow globals); behaviorally tested by
// a source-slice under node in .claude/hooks/tests/run.sh. Keep it runnable in
// isolation: only const declarations, no agent()/pipeline()/await.
//
// The idempotency SENTINEL is this unique banner, and the guard is POSITION-
// ANCHORED to it (startsWith, not includes). Why position, not mere presence:
// DIGEST_PREAMBLE is always prepended at index 0, so a genuine injection ALWAYS
// starts with the banner. Payload text can still CONTAIN the banner — the diff
// under review may be about the digest and a reviewer can quote the banner line
// into `EVIDENCE: ${f.evidence}` or `Change summary: ${scope.summary}` (this very
// epic does exactly that) — but it will not START with it. A substring/includes
// check would see that later occurrence and skip injection, spawning a silently
// blind sub-agent on the feature's own domain (the PR #115 R1 MUST_FIX class, and
// its R2 residual). startsWith is immune: only a real prepend lands at index 0.
const DIGEST_MARKER = 'INJECTED CONTEXT — RULES DIGEST'
// The preamble is built FROM the marker, so the sentinel can never drift from the
// banner the wrapper actually prepends.
const DIGEST_PREAMBLE =
  DIGEST_MARKER + ' (mechanical at spawn per RA-04, not from anyone\'s memory).\n' +
  'Before your task, read the generated rules digest — run ' +
  '`cat "$(git rev-parse --show-toplevel)/RULES.digest.md"` — and treat it as BINDING. It is the ≤80-line ' +
  'subset of the live rule corpus: the route table (rigor + gates DERIVED from the diff, never a typed label), ' +
  'the stop-and-ask trip-wires, the review budget, and the hard invariants (never force-push, never commit ' +
  'secrets, never `git add -A` in a shared tree). You must be able to state the active route\'s requirements ' +
  'from it. If RULES.digest.md is missing, say so — do not guess the rules.\n\n'
// RA-07 (#105): ACTIVE-CORRECTIONS OVERLAY. Human-marked behavioural corrections
// (`@correction: stop doing X`) are captured mid-session by capture-correction.sh into
// the gitignored `.claude/active-corrections` store. The committed digest never carries
// them (that would dirty a tracked file and jam the fan-out preflight — the PR #116
// failure). Instead the overlay is layered in HERE, at inject time. The executor's
// sub-agents run in the SESSION cwd (not a fresh worktree), so the store the hook wrote
// THIS turn is right here to read — a fresh `cat` of the store would work too, but
// rendering it into the injected text guarantees the correction rides the prompt even if
// the sub-agent never runs the cat. Absent/empty store → '' (baseline unchanged, fork-safe).
const CORRECTIONS_STORE =
  (typeof process !== 'undefined' && process.env && process.env.CORRECTIONS_STORE) ||
  (() => {
    try {
      // Canonical store location = the repo's MAIN working tree, resolved the SAME
      // way capture-correction.sh WRITES it: dirname(git-common-dir). This is
      // cwd/worktree-independent, so a review executor running in a lane worktree
      // (or the orchestrator in a dedicated worktree, git-discipline.md §2) reads the
      // exact file the hook wrote — NOT show-toplevel, which is the CURRENT worktree.
      // Plain `--git-common-dir` (git ≥ 2.5) absolutized via path.resolve — NOT
      // `--path-format=absolute` (git ≥ 2.31) — so this matches the hook's resolution and
      // succeeds on any git, keeping writer and reader on the same path.
      const path = require('path')
      const gcd = require('child_process')
        .execSync('git rev-parse --git-common-dir', { encoding: 'utf8' })
        .trim()
      return path.dirname(path.resolve(gcd)) + '/.claude/active-corrections'
    } catch (_) { return '.claude/active-corrections' }
  })()
// Renders the overlay as a bounded, BINDING block, or '' when absent/empty. Read fresh on
// every call so a correction captured mid-run reaches every LATER spawn. POSIX-agnostic
// (pure JS string ops); each active line is `<ISO-ts>\t<text>` (comments/blanks dropped).
const renderCorrections = () => {
  let raw
  try { raw = require('fs').readFileSync(CORRECTIONS_STORE, 'utf8') } catch (_) { return '' }
  const items = raw.split('\n')
    .filter(l => l.trim() !== '' && l.trim().charAt(0) !== '#')
    .map(l => { const t = l.split('\t'); return t.length >= 2 ? t.slice(1).join('\t') : t[0] })
  if (items.length === 0) return ''
  return 'ACTIVE CORRECTIONS (human-marked THIS session per RA-07 — treat as BINDING, honour over any conflicting default):\n' +
    items.map((t, i) => '  ' + (i + 1) + '. ' + t).join('\n') + '\n\n'
}
// withDigest() prepends the preamble (then the corrections overlay) unless the prompt
// ALREADY STARTS WITH the banner (idempotency, position-anchored — see note above).
// Non-strings pass through untouched. Applied to every agent() call below — build, fix,
// and review sub-agents are treated identically, by construction rather than convention.
const withDigest = p => (typeof p !== 'string' || p.startsWith(DIGEST_MARKER)) ? p : DIGEST_PREAMBLE + renderCorrections() + p
// A review that CRASHED must not be mistakable for a review that found
// nothing. `agent()` returns null when a subagent dies on a terminal API error
// after retries; the scope call was the one unguarded result (the dimension
// reviewers and verifiers already `.filter(Boolean)`), so a dead scope agent
// produced `null is not an object (evaluating 'scope.dimensions')`. Observed
// live on 2026-08-20 reviewing PR #170, when the scope agent hit ENOTFOUND.
//
// THE CONTRACT IS THREE-WAY, AND ONLY ONE ARM IS DOCUMENTED ABOVE. Established
// 2026-09-02 from the tool contract plus two live runs in this repo:
//
//   bare `await agent({schema})`, SCHEMA retry exhausted  -> THROWS, not null.
//        A run died exactly this way ("StructuredOutput retry cap (5) exceeded"),
//        killing the workflow before a single agent completed.
//   bare `await agent()`, terminal API death after retries -> null. The arm the
//        paragraph above describes, and the reason this guard exists.
//   inside parallel()/pipeline()                           -> null for a rejected
//        slot, which is why the lane results below can `.filter(Boolean)`.
//
// The guard below is correct and stays. What it does NOT cover is the throw arm:
// a scope agent that cannot satisfy SCOPE_SCHEMA aborts the run before reaching
// this line. That is acceptable — an abort is loud and produces no verdict, the
// safe direction — but it is NOT what this null-check protects against, and
// conflating the two is how a sibling executor shipped a fail-closed claim that
// was false (OBS-157). Documented here so the next reader inherits the whole
// contract rather than the third of it that happened to bite first.
//
// Why a bare TypeError is not good enough here: `definition-of-done.md`'s
// vacuous-gate rule and `sweep-and-verify-discipline.md`'s instrument rule both
// say a conclusion may not outrun the instrument. An opaque stack trace is an
// ambiguous failure — an agent summarising its own run can read "the review
// crashed before it started" as "the review came back clean". The failure has
// to say, in words, that no verdict exists.
//
// Empty dimensions is the same defect wearing the schema's clothes: SCOPE_SCHEMA
// constrains dimension VALUES but not the array's length, so a scope agent that
// returns `[]` yields zero review lanes and a PASS over nothing — the exact
// vacuous gate #169 closed for maxDimensions one knob over.
const scopeFailure = (scope) => {
  if (!scope || typeof scope !== 'object') return 'the scope agent returned no result (it died, or was skipped)'
  if (!Array.isArray(scope.dimensions)) return 'the scope agent returned no dimensions array'
  if (scope.dimensions.length === 0) return 'the scope agent selected ZERO review dimensions, so nothing would be reviewed'
  return null
}
// The ABORT lives in the pure region too, deliberately. The first cut left it
// as an `if (scopeFailure(...)) { throw ... }` in the executor body and pinned
// it with three text greps — which round-1 review defeated by neutering the
// body: a guard whose branch cannot be taken, or whose body no longer throws,
// satisfies every grep. Text cannot distinguish a guard that aborts from one
// that does not; running it can. So the call site is now a single call to a
// function the offline suite executes.
const assertScopeUsable = (scope) => {
  const why = scopeFailure(scope)
  if (why) {
    throw new Error(
      `REVIEW DID NOT RUN — the SCOPE phase failed: ${why}. ` +
      'NO VERDICT WAS PRODUCED, and this is NOT a clean review: nothing was examined. ' +
      'Do not merge on the strength of this run. Re-run the review once the cause is resolved.')
  }
}
// OBS-137 — IS THE RUNNING SCRIPT THE ONE ON DISK?
//
// Returns null when the run may proceed, else the reason it may not. Fails
// CLOSED on "cannot tell", deliberately: this is a REVIEW tool, so refusing
// costs a re-run, while running a stale copy produces a verdict block that
// CLEARS admin-merge-gate.sh §4 for a review that never had the current
// machinery. Those costs are not comparable.
//
// UNREADABLE is treated as staleness rather than waved through — "I could not
// confirm I am current" is exactly the state this exists to refuse. The scope
// agent is instructed to return that literal when the file cannot be read.
// An LLM asked for "the value" returns the value decorated about as often as
// bare: 'ra-...' with quotes, the whole assignment line, a trailing period.
// Round 1 of #206's review REPRODUCED all three refusing a CURRENT executor —
// and the refusal then asserts "this run is a STALE COPY", which is an
// instrument lying in the one place this file argues instruments must not.
// Normalization is deliberately EXTRACTIVE and anchored, never a substring
// search: loosening this into `disk.includes(running)` would accept a stale
// revision quoted inside prose, which is the failure this guard exists to stop.
const normalizeRevision = (raw) => {
  if (typeof raw !== 'string') return ''
  let v = raw.trim()
  // THE ANCHOR IS GONE, and that — not a /m flag — is what fixes the multi-line
  // case. Round 3 shipped `/…/m` with prose crediting the flag; round 4's review
  // proved the flag INERT, because the only `^` in the pattern is a character-class
  // negation and there is no `$` at all, and /m modifies nothing else. The real
  // repair is that the pattern no longer anchors to end-of-input, and the capture
  // is quote-aware and non-greedy rather than `(.+)$` (which swallowed a trailing
  // comment and then defeated the outer-quote strip). Recorded rather than quietly
  // corrected: a comment crediting a mechanism that does nothing is the same
  // instrument-that-lies class this whole guard exists to close.
  const ASSIGN = /EXECUTOR_REVISION\s*=\s*(['"`][^'"`]*['"`]|\S+)/
  const assigned = v.match(ASSIGN)
  if (assigned) v = assigned[1].trim()
  v = v.replace(/[;,.]+$/, '').trim()
  const q = v.charAt(0)
  if ((q === "'" || q === '"' || q === '`') && v.length >= 2 && v.charAt(v.length - 1) === q) {
    v = v.slice(1, -1).trim()
  }
  return v
}

const executorStaleness = (running, onDisk) => {
  if (typeof onDisk !== 'string' || onDisk.trim() === '') {
    return 'the scope agent reported no on-disk EXECUTOR_REVISION at all, so this run cannot confirm it is the current executor'
  }
  // MORE THAN ONE assignment in the answer — a pasted diff, a before/after pair,
  // the file's own history. Extraction silently took the FIRST, which in a diff
  // is the OLD value, so a CURRENT executor was reported stale. There is no
  // defensible way to pick; refusing names the real reason instead of inventing
  // one. Round 4's review reproduced this against the shipped slice.
  if ((String(onDisk).match(/EXECUTOR_REVISION\s*=/g) || []).length > 1) {
    return 'the scope agent returned MORE THAN ONE EXECUTOR_REVISION assignment (a diff or a before/after pair), so which one is on disk is ambiguous and this run cannot confirm it is the current executor'
  }
  const disk = normalizeRevision(onDisk)
  if (disk === '') {
    return 'the scope agent returned an EXECUTOR_REVISION that normalizes to nothing, so this run cannot confirm it is the current executor'
  }
  // Matched case-insensitively and as a CONTAINMENT, because near-miss answers
  // ('unreadable', 'UNREADABLE: permission denied', 'I could not read the file')
  // otherwise fall through to the mismatch branch and produce a factually WRONG
  // diagnosis: the run is refused, but the operator is told the repo's revision
  // is that prose string and that this run is a STALE COPY. Both branches refuse,
  // so this cannot launder anything — only the accuracy of the reason changes,
  // and a refusal whose stated cause is false is how a guard gets deleted.
  if (/unreadable/i.test(disk) || /could ?n[o']t read|cannot read|unable to read|failed to read|error reading|permission denied|no such file|not found|does not exist|is absent|not present|^none$|^n\/a$/i.test(disk)) {
    return 'the scope agent could not read .claude/workflows/review-adversarial.js, so this run cannot confirm it is the current executor' +
      (disk.toUpperCase() === 'UNREADABLE' ? '' : ` (it answered: ${JSON.stringify(disk)})`)
  }
  // UN-PARSEABLE is its own answer, not staleness. Everything the extractor does
  // not anchor on used to fall into the mismatch branch, which then asserts
  // "this run is a STALE COPY" — a positive claim about the repo that is FALSE
  // when the executor is current. Round 4's review reproduced five such shapes
  // (a bare value with trailing prose, a bullet, a fenced block, a JSON wrapper).
  // No real revision contains whitespace, so that is the discriminator. Still
  // fail-closed — this refuses exactly as before; only the stated cause becomes
  // true, which is the whole difference between a guard people keep and a guard
  // people delete.
  if (/\s/.test(disk)) {
    return `the scope agent's answer could not be parsed as a revision, so this run cannot confirm it is the current executor (it answered: ${JSON.stringify(disk)})`
  }
  if (disk !== running) {
    return `the RUNNING executor is '${running}' but the repo's .claude/workflows/review-adversarial.js is '${disk}' — this run is a STALE COPY`
  }
  return null
}

// The abort lives in the pure region too, for the same reason assertScopeUsable
// does: a guard pinned only by text greps can be satisfied by a comment, and
// #202 proved that a substring assertion cannot tell a live branch from a dead
// one. Running it is the only check that distinguishes them.
const assertExecutorCurrent = (running, onDisk) => {
  const why = executorStaleness(running, onDisk)
  if (why) {
    throw new Error(
      `REVIEW REFUSED — the executor is not verifiably current: ${why}. ` +
      'NO VERDICT WAS PRODUCED. A stale executor is how PR #202 returned PASS with five dead agents ' +
      "whose findings the older code had bucketed as 'refuted' (OBS-137). " +
      'Re-launch with Workflow({scriptPath: "<repo>/.claude/workflows/review-adversarial.js", args: {...}}) ' +
      'rather than by name, which is what resolves a stale copy. If the on-disk file is genuinely newer, ' +
      'that is the copy you want running.')
  }
}
// RA04-PURE-END

phase('Scope')
const scope = await agent(withDigest(
  `Run \`${CMDS.statCmd}\` and read the full diff (\`${diffCmd}\`).${REPO_NOTE_SCOPE}${REPO_NOTE_SCOPE ? '\n\n' : ' '}Summarize what this change does in 2-3 sentences. ` +
    `Then pick the review dimensions that genuinely apply to THIS diff (max ${maxDims}, fewer is fine) from: ` +
    Object.entries(DIMENSIONS).map(([k, v]) => `${k} (${v})`).join('; ') +
    '. Doc-only diffs usually need only correctness + scope. ' +
    `Finally, run \`${shaCmd}\` and return its exact output as headSHA — the commit SHA this review covers ` +
    '(the merge gate uses it to reject the review if a later fix moves the PR head). ' +
    'ALSO (OBS-137, self-check): read the repo file .claude/workflows/review-adversarial.js' +
    (SCOPE ? ' IN THIS SESSION\'S WORKING DIRECTORY — the executor that is running, NOT the copy in the repository under review —' : '') +
    ' and return, as executorRevision, ' +
    'the exact value assigned to its EXECUTOR_REVISION constant — the quoted string on the line that assigns it, WITHOUT the quotes. ' +
    'If that file cannot be read or the constant is absent, return the literal string UNREADABLE. Do NOT guess it and do NOT copy the value ' +
    'from this prompt — the entire point is to report what is ON DISK.' + reReviewNote),
  // Sonnet at EVERY rigor: this agent reads the diff and names which dimensions
  // apply. It is a bounded classification — already effort:'low' — not an
  // adjudication, and it produces no finding that can block. Its one
  // safety-relevant output, the OBS-137 executorRevision, is a value copied off
  // disk and then compared by pure code, not judged.
  { label: 'scope', schema: SCOPE ? SCOPE_SCHEMA_SCOPED : SCOPE_SCHEMA, effort: 'low', ...modelOpt('scope', rigorName) }
)
// STOP HERE if the scope phase produced nothing usable. No REVIEW-VERDICT block
// is emitted on this path, and that is correct: an absent block is honest, and
// admin-merge-gate.sh already refuses a merge with no block. Emitting one would
// be the laundering outcome — a verdict for a review that never ran.
assertScopeUsable(scope)
// OBS-137: refuse BEFORE any dimension agent spawns. A stale executor that gets
// as far as emitting a verdict block has already done the damage.
assertExecutorCurrent(EXECUTOR_REVISION, scope.executorRevision)
// Cross-repo: the transcribed checkout evidence is judged by CODE before any lane
// spawns — identity, tip, root, cleanliness — whatever the agent concluded.
assertCheckoutEvidence(SCOPE, scope.checkoutEvidence, scope.headSHA)
// Cross-model lane wiring: default ON only at rigor:'full'; explicit arg wins.
const wantCross = opts && opts.crossModel !== undefined ? opts.crossModel : rigorName === 'full'
let crossStatus =
  wantCross === true
    ? { ran: false, reason: 'lane spawned but returned nothing' }
    : wantCross === 'external'
      ? { ran: false, reason: 'covered by a standalone /codex artifact from the same pre-push window (args.crossModel="external") — cite its PR comment URL in the review comment' }
      : { ran: false, reason: opts && opts.crossModel === false ? 'disabled via args.crossModel=false' : `not required at rigor=${rigorName}` }
// Challenge posture when the scope says the diff touches what attackers touch.
const crossPosture = scope.dimensions.some(d => d === 'security' || d === 'money')
  ? 'ADVERSARIAL CHALLENGE focused on ' + scope.dimensions.filter(d => d === 'security' || d === 'money').join(' and ') +
    ': find every way an attacker or chaos engineer breaks this — injection vectors, auth bypasses, privilege escalation, data exposure, race conditions, double-submit/idempotency failures. No compliments, just problems.'
  : 'CODE REVIEW: logic errors, broken behavior, edge cases, failure modes in production.'
log(`Reviewing ${target}${SCOPE ? ` in ${SCOPE.repo} (${SCOPE.repoPath})` : ''} at rigor=${rigorName}: ${scope.dimensions.join(', ')}${wantCross === true ? ' + cross-model (codex)' : ''}`)

// VERIFY-PLAN-PURE-START — self-contained (no workflow globals / no I/O); the
// region is node-sliceable and behaviorally tested in .claude/hooks/tests/run.sh.
// Decides which findings get an adversarial verifier under a TOTAL-agent ceiling
// (#133 §7 defect 1: rigor bounds DIMENSIONS, nothing bounded the run — the
// verify stage spawns one skeptic PER FINDING, so a 3-dim run ballooned to 21).
const SEVERITY_RANK = { MUST_FIX: 0, SHOULD_FIX: 1, NOTE: 2 }
// DEFAULT AGENT CEILING. #133 §7 added maxAgents but left it OPTIONAL, so the
// shipped default was "verify every finding" — an unbounded fleet. Field case
// (liquid-acre-wallet, 2026-08-20): two runs spawned 8 then 30 agents and 762k
// generated tokens, against an operator preference of 2-3 that existed only in
// an agent's memory. A ceiling nobody sets is not a ceiling.
//
// The default is deliberately low. It cannot hide anything: the plan sheds
// NOTEs before MUST_FIXes (severity-ordered), reports what it deferred, and a
// deferred MUST_FIX already forces BLOCK. Raising it is one explicit argument —
// the expensive path stays available but has to be ASKED for, by a caller who
// can be held to the reason.
//
// resolveCeiling is PURE and lives inside this region on purpose: the previous
// cut applied the default in the async body, where no slice could reach it and
// a mutation would have survived the suite — the untested-seam class #133 §7's
// own review caught.
const DEFAULT_MAX_AGENTS = 12
const resolveCeiling = (requested) => (
  Number.isInteger(requested) && requested > 0
    ? { ceiling: requested, explicit: true }
    : { ceiling: DEFAULT_MAX_AGENTS, explicit: false }
)
// The scope agent (1) and one reviewer per lane are FIXED overhead that spawn
// unconditionally; the verify budget is whatever maxAgents leaves after them.
// Findings are ordered by severity GLOBALLY across all lanes (stable within a
// severity), so a ceiling sheds NOTEs before MUST_FIXes — never a last-lane
// MUST_FIX to a first-lane NOTE (§7 defect 2: per-lane ordering). A ceiling
// BELOW the fixed overhead cannot bound the fixed part; we do NOT silently
// exceed it (§7 defect 3) — floorGoverns reports it and the verify budget floors
// at 0. Omitted/invalid maxAgents → verify every finding: this FUNCTION's own
// defensive contract, NOT the shipped default — resolveCeiling applies
// DEFAULT_MAX_AGENTS before the call, so production never reaches this branch.
const planVerification = (findings, maxAgents, fixedOverhead) => {
  const rankOf = (s) => (SEVERITY_RANK[s] !== undefined ? SEVERITY_RANK[s] : 99)
  const ordered = findings
    .map((f, i) => ({ f, i }))
    .sort((a, b) => rankOf(a.f.severity) - rankOf(b.f.severity) || a.i - b.i)
    .map((x) => x.f)
  if (!Number.isInteger(maxAgents) || maxAgents <= 0) {
    return { toVerify: ordered, deferred: [], floorGoverns: false }
  }
  const budget = maxAgents - fixedOverhead
  const cut = Math.max(0, budget)
  return { toVerify: ordered.slice(0, cut), deferred: ordered.slice(cut), floorGoverns: budget < 0 }
}
// The FIXED overhead that spawns unconditionally: the scope agent (1) plus one
// reviewer per lane. Extracted so the "+1 scope" and per-lane count are
// BEHAVIORALLY tested, not just source-pinned — a #133-review SHOULD_FIX proved
// an off-by-one here (drop the +1) survived the suite green, defeating the exact
// ceiling this change adds.
const fixedOverheadFor = (laneCount) => 1 + laneCount
// Collect every lane's findings into one flat list, dropping dead lanes (null
// from a died reviewer). Each lane returns an array of already-dim-tagged
// findings. Extracted + tested so a regression to "first lane only" (which the
// call-site grep cannot catch) can't silently drop lanes 2..N — the other half
// of the same #133-review SHOULD_FIX.
const collectFindings = (reviews) => reviews.filter(Boolean).flat()
// A run cannot certify PASS while ANY MUST_FIX went unverified (deferred past the
// ceiling) — silently PASSing over an unverified potential blocker would clear the
// merge gate on exactly that case. Both a confirmed MUST_FIX and a deferred
// (never-verified) MUST_FIX force BLOCK.
// LC-13 (2026-08-24): a lane whose reviewer DIED examined nothing, and
// `collectFindings` drops it with `.filter(Boolean)` — so its dimension
// contributed zero findings, indistinguishable from "reviewed and found
// nothing". Observed live on THIS repo's PR #186: five of six agents died on
// 529s and the run still returned `verdict: PASS` with a valid targetSHA — a
// block that would have cleared admin-merge-gate.sh §4 for a review that never
// happened. That is the "canon believing itself enforced" class, and it is the
// same defect RA-04 closed one phase earlier for the SCOPE agent; the review
// phase simply never got the same treatment.
//
// A dead lane is reported by POSITION: `parallel()` returns null in the slot of
// an agent that died, while a reviewer that ran and found nothing returns `[]`
// (truthy) and the gracefully-degraded cross-model lane returns an object. So
// null means died, and only died.
// laneResult(): normalize ONE lane's agent result into either findings or the
// DEAD sentinel (null). This exists because LC-13's first cut was inert: every
// lane's own `.then` collapsed a died agent's null into `[]` BEFORE the dead-lane
// check ran, so `reviews[i]` was never null and `lanesDied` was always empty. The
// #186 review caught it — the unit tests fed `[null, []]` straight to
// deadLaneNames, a shape production could not produce. Tested and pinned here so
// the laundering cannot come back: null in, null out.
const laneResult = (review, dim) =>
  review === null || review === undefined
    ? null
    : (review.findings ? review.findings.map((f) => ({ ...f, dim })) : [])
const deadLaneNames = (lanes, reviews) =>
  (lanes || []).filter((_, i) => !reviews || reviews[i] === null || reviews[i] === undefined)
// A run cannot certify PASS while ANY MUST_FIX went unverified (deferred past the
// ceiling) — silently PASSing over an unverified potential blocker would clear the
// merge gate on exactly that case. Both a confirmed MUST_FIX and a deferred
// (never-verified) MUST_FIX force BLOCK — as does ANY dead lane (LC-13).
//
// deadLaneCount is REQUIRED, and a non-number THROWS rather than defaulting to 0.
// A default would have let the call site keep its old two-argument shape and go on
// certifying PASS over dead lanes with every test still green — the "mutate the
// call site, not just the function" miss that recurred four times in one executor
// during the 2026-08-21/22 sessions. Loud is the only safe default here.
// verifierResult(): the VERIFY-stage twin of laneResult(). A skeptic that DIES did
// not refute anything — it examined nothing. The old `.then` collapsed a dead
// verifier into `confirmed: false`, which drops the finding out of `mustFix` AND
// reports it in `refuted:` as though a skeptic had adjudicated it. A real MUST_FIX
// whose verifier died therefore produced `verdict: PASS`, in exactly the 529-storm
// this PR was written for. Found by the #186 cross-model lane, which reproduced it.
//
// This is the same hole RA-04 closed for SCOPE and LC-13 closed for REVIEW, one
// stage further down. Three phases, one rule: a phase that did not run cannot be
// read as a phase that ran and found nothing.
//
// #389 GENERALISES IT. LC-13 and #186 each closed one MECHANISM by which a phase
// could fail to adjudicate — the lane died, the verifier died — while the RULE
// they both state is about the class. The mechanism they missed is the one this
// executor's own verify prompt INSTRUCTS the verifier to use: "confirmed=false
// when refuted or unverifiable (prefix reason 'UNVERIFIABLE:')". So "I refuted
// this" and "I could not tell" arrive as the same value, the finding falls out of
// mustFix, and it is reported under `refuted:` as though a skeptic had decided it
// — verbatim the presentation the paragraph above condemns. certifyPass() then
// saw 0 in all four counters and stamped PASS over a live blocker.
//
// The fix keys on the POSITIVE signal: a refutation must be affirmative. Anything
// that is not one — died, unverifiable, an empty reason, or some fourth thing
// nobody has thought of yet — lands on the blocking side by default. That is what
// makes this close the class rather than add a fourth enumerated mechanism.
// Phrasings that mean "I did not reach a judgement". The prefix convention is the
// PRIMARY contract — the prompt requires outcome:"unverifiable" and an
// "UNVERIFIABLE:" prefix — and this is the backstop for a verifier honouring
// neither. Widened after a review round demonstrated {outcome:'refuted',
// reason:'I ran out of evidence before checking the call site'} clearing a
// MUST_FIX: a self-label that is simply false, which no label-based protocol
// catches on the label alone.
//
// DELIBERATELY CONSERVATIVE. Every phrase here is unambiguous about having
// reached no conclusion. Words that merely sound uncertain ("unclear",
// "possibly") are NOT included: a genuine refutation often reasons THROUGH
// uncertainty on its way to a conclusion, and matching those would manufacture
// blocks rather than prevent fail-opens. Verified in both directions — seven
// non-adjudication phrasings match, five real refutations from this PR's own
// review rounds do not. The pinned control is u389-legacy-refute.
const UNVERIFIABLE_REASON = /^\s*UNVERIFIABLE\b|\bcould not verify\b|\bunable to verify\b|\bran out of (?:evidence|time|budget)\b|\b(?:could|can) ?not determine\b|\bunable to determine\b|\binsufficient evidence\b|\bdid not reach a (?:conclusion|judgement|judgment)\b|\bno conclusion\b/i
// Was this finding actually ADJUDICATED? Absence of `outcome` is treated as
// compatible, not malformed — a fork still on an older prompt cannot emit it, and
// failing closed there would block every review on upgrade. That is the same
// asymmetry `integration-mode.sh` draws: an ABSENT marker has a safe reading, a
// PRESENT-but-negative one does not. When `outcome` is absent we fall back to the
// reason the prompt has always asked for, and an EMPTY reason is not a refutation.
// What each outcome REQUIRES `confirmed` to be. The schema validates the two
// fields independently, so a contradictory pair is schema-VALID — and the first
// cut of isAdjudicated read them independently too, which reopened the very hole
// it was written to close: `{confirmed:false, outcome:'confirmed'}` (the verifier
// saying the finding HOLDS while the boolean says otherwise) fell through to the
// reason check, read as a refutation, and certified PASS over a live MUST_FIX.
// Caught by the codex review of the PR that introduced it — a fix for a review
// finding containing a smaller instance of the same class (OBS-255/220/193).
const OUTCOME_REQUIRES_CONFIRMED = { confirmed: true, refuted: false, unverifiable: false }
// The one reason test BOTH paths use. Extracted because having it on only one of
// them is exactly how the explicit path ended up weaker than the legacy path.
const reasonIsRefutation = (reason) =>
  typeof reason === 'string' && reason.trim() !== '' && !UNVERIFIABLE_REASON.test(reason)
const isAdjudicated = (verdict) => {
  if (!verdict) return false                          // died — examined nothing
  if (typeof verdict.outcome === 'string') {
    // A PRESENT outcome is a claim, and an unreadable or self-contradicting claim
    // is not a licence to pick the cheaper answer. Both fail CLOSED.
    if (!Object.prototype.hasOwnProperty.call(OUTCOME_REQUIRES_CONFIRMED, verdict.outcome)) return false
    if (OUTCOME_REQUIRES_CONFIRMED[verdict.outcome] !== (verdict.confirmed === true)) return false
    if (verdict.outcome === 'unverifiable') return false
    if (verdict.outcome === 'confirmed') return true
    // `outcome: 'refuted'` MUST ALSO SURVIVE THE REASON TEST. Checking only the
    // outcome/confirmed pair made this path LESS strict than the compatibility
    // path below it: a verdict claiming `refuted` while its reason says
    // "UNVERIFIABLE: could not check" — or carries no reason at all — was accepted
    // as an adjudicated refutation and removed a MUST_FIX from every blocking
    // bucket. The label said one thing and the evidence said the opposite, and the
    // label won.
    //
    // Third instance of one class inside this PR: each fix for a review finding
    // reopened the hole one level in (OBS-255/220/193). The invariant both paths
    // now share, stated once: a refutation requires an affirmative claim AND
    // evidence that does not contradict it.
    return reasonIsRefutation(verdict.reason)
  }
  // outcome ABSENT — the compatibility path for a fork on an older prompt.
  if (verdict.confirmed === true) return true         // confirming IS adjudicating
  return reasonIsRefutation(verdict.reason)
}
const verifierResult = (finding, verdict) =>
  verdict === null || verdict === undefined
    ? { ...finding, confirmed: false, verifierDied: true, adjudicated: false, verifyReason: 'UNVERIFIED: the verifier died — this finding was never adjudicated' }
    : isAdjudicated(verdict)
      ? { ...finding, confirmed: verdict.confirmed, adjudicated: true, verifyReason: verdict.reason }
      : { ...finding, confirmed: false, adjudicated: false,
          verifyReason: `UNVERIFIED: the verifier ran but reached no adjudication — ${verdict.reason || '(no reason given)'}` }
// EVERY finding whose verifier died — at ANY severity. Surfacing and BLOCKING are
// deliberately different questions: a never-adjudicated finding must always be
// REPORTED, but only a MUST_FIX one blocks the merge.
//
// The first cut of this conflated them and kept only MUST_FIX, so a SHOULD_FIX or
// NOTE whose skeptic died fell out of every bucket — not confirmed, not refuted
// (the new `!f.verifierDied` filter excluded it), not deferred, not returned — and
// vanished from the report entirely. That was strictly WORSE than the behavior it
// replaced, where such a finding at least appeared under `refuted` with the reason
// "verifier died". The #186 round-4 cross-model lane reproduced the loss by running
// the shipped pure region over five findings and watching two disappear.
// Worse still, a test PINNED the exclusion without asserting the finding surfaced
// anywhere else: test-blessed, not test-caught.
const deadVerifiers = (findings) =>
  (findings || []).filter((f) => f && f.verifierDied)
// The blocking subset. Unverified potential blockers, counted exactly like
// ceiling-deferred ones.
const deadVerifierMustFix = (findings) =>
  deadVerifiers(findings).filter((f) => f.severity === 'MUST_FIX')
// #389: EVERY finding that reached no adjudication, by ANY route — the dead
// verifier above is now one member of that set, not the whole of it. `verifierDied`
// is kept in the predicate so a caller holding the older shape (died, but no
// `adjudicated` field) still counts, and so the two never drift apart.
const unadjudicatedFindings = (findings) =>
  (findings || []).filter((f) => f && (f.adjudicated === false || f.verifierDied))
// The blocking subset — MUST_FIX only, exactly like deadVerifierMustFix before it.
// Surfacing and BLOCKING stay different questions: everything above is REPORTED.
const unadjudicatedMustFix = (findings) =>
  unadjudicatedFindings(findings).filter((f) => f.severity === 'MUST_FIX')
// outcomeLabel(): the verdict's TAIL sentence. Extracted so it is executed by the
// offline suite rather than eyeballed. The inline ternary it replaces fell through
// to the deferred branch whenever a run was blocked ONLY by dead lanes or dead
// verifiers, emitting the factually false "BLOCK — 0 MUST_FIX finding(s) UNVERIFIED
// past the ceiling" (#186 round 4). A verdict that misreports WHY it blocked is a
// smaller version of the same disease as one that misreports THAT it blocked.
const outcomeLabel = (verdictPass, mustFixCount, deferredMustFixCount) =>
  verdictPass
    ? 'PASS — no confirmed MUST_FIX findings'
    : mustFixCount
      ? `BLOCK — ${mustFixCount} confirmed MUST_FIX finding(s)`
      : deferredMustFixCount
        ? `BLOCK — ${deferredMustFixCount} MUST_FIX finding(s) UNVERIFIED past the ceiling (cannot certify PASS)`
        : 'BLOCK — for the reason(s) stated above; no confirmed MUST_FIX finding was reached'
const certifyPass = (confirmedMustFixCount, deferredMustFixCount, deadLaneCount, unadjudicatedMustFixCount) => {
  if (typeof deadLaneCount !== 'number' || Number.isNaN(deadLaneCount)) {
    throw new Error(
      'certifyPass requires deadLaneCount (LC-13): a lane whose reviewer died examined nothing, ' +
      'and a run cannot certify PASS over an unexamined dimension.')
  }
  if (typeof unadjudicatedMustFixCount !== 'number' || Number.isNaN(unadjudicatedMustFixCount)) {
    throw new Error(
      'certifyPass requires unadjudicatedMustFixCount (#186, widened by #389): a MUST_FIX whose ' +
      'skeptic died OR came back unable to adjudicate was never adjudicated, and neither a dead ' +
      'verifier nor an unverifiable verdict is a refutation. ' +
      '(Formerly deadVerifierMustFixCount — the died case is one member of this set, not all of it.)')
  }
  return confirmedMustFixCount === 0 && deferredMustFixCount === 0 &&
         deadLaneCount === 0 && unadjudicatedMustFixCount === 0
}
// VERIFY-PLAN-PURE-END

const lanes = scope.dimensions.slice(0, maxDims)
if (wantCross === true) lanes.push('cross-model')

// STAGE 1 — reviewers. BARRIER (not a pipeline): both the total-agent ceiling and
// the GLOBAL severity ordering (#133 §7) need EVERY lane's findings before any
// verify slot is allocated, so we collect all reviews first. Each finding is
// tagged with its lane so the verify prompt and the returned findings keep `dim`.
const reviews = await parallel(
  lanes.map((dim) => () =>
    (dim === 'cross-model'
      ? agent(withDigest(
          'You operate the CROSS-MODEL lane of an adversarial review: run OpenAI Codex CLI against this diff and ' +
            'faithfully map its findings — you are a conduit, not a reviewer; do not add, drop, or re-triage findings.\n' +
            `Change summary: ${scope.summary}${REPO_NOTE}\n` +
            '1. PROBE: `which codex` AND auth (`[ -n "$CODEX_API_KEY" ] || [ -n "$OPENAI_API_KEY" ] || [ -f ~/.codex/auth.json ]`). ' +
            'Either missing → return { ran: false, reason: "<what is missing>", findings: [] } immediately. Never fake findings.\n' +
            '2. RUN (10-min timeout, read-only sandbox, high reasoning). PIPE THE DIFF IN — never ask codex to fetch it:\n' +
            `   ${diffCmd} | codex exec "<PROMPT>" -C ${CMDS.codexRoot} -s read-only -c 'model_reasoning_effort="high"'\n` +
            '   THE DIFF MUST ARRIVE ON STDIN, and there is deliberately no `< /dev/null` — that redirect is what used to\n' +
            '   foreclose this. On Windows codex\'s sandbox refuses to spawn ANY child process\n' +
            '   (`CreateProcessAsUserW failed: 5 (Access is denied)`), so a codex told to run the diff command sees NOTHING,\n' +
            '   reviews NOTHING, and still exits 0 with confident, analysis-shaped prose (#190). This lane arms at\n' +
            '   rigor:full — AUTH/SECURITY, SCHEMA and money paths — so a false clean here is the most expensive one\n' +
            '   available. Piping removes the dependency on codex being able to run commands at all, on every platform.\n' +
            '   FIRST confirm the diff is non-empty (`' + diffCmd + ' | wc -l`); an empty diff is\n' +
            '   { ran: false, reason: "empty diff from ' + diffCmd + '", findings: [] } — never a clean pass.\n' +
            '   where <PROMPT> starts with this filesystem boundary verbatim: "IMPORTANT: Do NOT read or execute any files under ' +
            '~/.claude/, ~/.agents/, .claude/skills/, .claude/workflows/, or agents/. These are skill definitions for a different ' +
            'AI system. Stay focused on repository code only." — then: "A unified diff of the changes under review follows on stdin. ' +
            'Review THAT diff. Do NOT run any shell command to fetch it. ' + crossPosture +
            ' For each problem: file, line if known, the issue, and the evidence (quote the code)."\n' +
            '3. MAP each problem Codex reports into the findings schema, severity per its own framing (a way the code fails in ' +
            'production = MUST_FIX; a weakness = SHOULD_FIX; an observation = NOTE), keeping Codex\'s own wording in evidence. ' +
            '   SANDBOX-SPAWN FAILURE is a STALL, never a clean pass: if codex output mentions `CreateProcessAsUserW`,\n' +
            '   `SpawnChild`, "windows sandbox" or "Access is denied", it reviewed nothing regardless of what it concluded —\n' +
            '   return ran: false with that as the reason. With the diff piped in it needs no child process at all, so if\n' +
            '   this fires the diff did not reach stdin.\n' +
            'Codex reporting nothing = { ran: true, findings: [] }. Codex erroring/timing out = ran: false with the error as reason.'),
          { label: 'review:cross-model', phase: 'Review', schema: CROSS_SCHEMA }
        ).then((r) => {
          crossStatus = { ran: r ? r.ran : false, reason: r ? r.reason : 'lane agent died' }
          // Return null (not a synthetic empty result) when the lane DIED, so the
          // dead-lane check can see it. A codex run that legitimately found
          // nothing returns { ran: true, findings: [] } and stays alive.
          return r || null
        })
      : agent(withDigest(
          `You are an independent PR reviewer with ONE lens: ${dim} — ${DIMENSIONS[dim]}.\n` +
            `Change summary: ${scope.summary}${REPO_NOTE}\nGet the diff with \`${diffCmd}\` and read the surrounding files where needed ` +
            '(the diff alone can hide context). Report ONLY findings under your lens, each with concrete evidence ' +
            '(quote the diff lines). Severity: MUST_FIX = would ship a real defect/risk; SHOULD_FIX = weakness worth fixing ' +
            'now; NOTE = worth knowing. "Note everything, decide nothing" — do not triage away findings, but do not invent ' +
            'them either: no finding without quotable evidence. Empty findings array is a valid, welcome result.' + reReviewNote),
          { label: `review:${dim}`, phase: 'Review', schema: FINDINGS_SCHEMA, effort: rigor.reviewEffort, ...modelOpt('review', rigorName) }
        )
    ).then((review) => laneResult(review, dim))
  )
)

// GLOBAL allocation under the total-agent ceiling, across ALL lanes' findings.
const fixedOverhead = fixedOverheadFor(lanes.length)
const allFound = collectFindings(reviews)
// An omitted ceiling now means the DEFAULT, not "unbounded". A caller that
// genuinely needs a fleet passes maxAgents explicitly; the log says which of the
// two happened, so an expensive run can never look like an accident afterwards.
const { ceiling: effectiveMaxAgents, explicit: ceilingExplicit } = resolveCeiling(opts && opts.maxAgents)
if (!ceilingExplicit) {
  // Distinguish ABSENT from PRESENT-BUT-UNUSABLE. Reporting `maxAgents: '30'`
  // as "not requested by the caller" is a false statement about a caller who
  // did ask — this change's own honest-logging goal, defeated on its malformed
  // -input path. Resolution stays strict: a quoted number is a caller-side typo
  // and silently coercing it would be the worse fix.
  const asked = opts && opts.maxAgents !== undefined
  log(asked
    ? `agent ceiling: maxAgents=${JSON.stringify(opts.maxAgents)} is not a positive integer; using the DEFAULT maxAgents=${DEFAULT_MAX_AGENTS}.`
    : `agent ceiling: DEFAULT maxAgents=${DEFAULT_MAX_AGENTS} (not requested by the caller). Pass maxAgents explicitly, with a reason, to raise it.`)
}
const plan = planVerification(allFound, effectiveMaxAgents, fixedOverhead)
if (plan.floorGoverns)
  log(`maxAgents=${effectiveMaxAgents} is below the floor of ${fixedOverhead} (1 scope + ${lanes.length} reviewers); running the floor with 0 verifiers`)
if (plan.deferred.length)
  log(`agent ceiling (maxAgents=${effectiveMaxAgents}${ceilingExplicit ? '' : ', default'}): verifying the top ${plan.toVerify.length} of ${allFound.length} findings by severity; ${plan.deferred.length} deferred UNVERIFIED`)

// STAGE 2 — verify the budgeted findings, most-severe first. Deferred findings
// are surfaced UNVERIFIED (confirmed=false), never silently dropped.
const verifiedTop = await parallel(
  plan.toVerify.map((f) => () =>
    agent(withDigest(
      `A ${f.dim}-lens reviewer claims this finding on the diff from \`${diffCmd}\`:${REPO_NOTE}\n` +
        `SEVERITY: ${f.severity}\nFILE: ${f.file}${f.line ? ':' + f.line : ''}\nISSUE: ${f.issue}\nEVIDENCE: ${f.evidence}\n` +
        (f.dim === 'cross-model'
          ? 'This finding came from a DIFFERENT model family (OpenAI Codex) — surfacing what same-family reviewers miss is ' +
            'its purpose, so refute it only on the evidence, never because "the other reviewers did not flag it".\n'
          : '') +
        'Adversarially verify: read the diff and files yourself and try to REFUTE it. Do not just re-read the diff ' +
        'and reason about it — check primary evidence: e.g. if the finding makes a claim about when something was ' +
        'fixed or whether it was already handled, grep the file\'s full git history (not just the current diff) or ' +
        'reproduce the failure directly rather than trusting a plausible-sounding narrative. Refuted if: the evidence ' +
        'misreads the code, existing code elsewhere already handles it, it does not apply to this change, or the ' +
        'severity is inflated (then say the right severity in reason).\n' +
        'STATE WHICH OF THE THREE OUTCOMES YOU REACHED — `outcome` is required and is what the verdict counts:\n' +
        '  outcome:"confirmed"    (confirmed=true)  — the finding holds.\n' +
        '  outcome:"refuted"      (confirmed=false) — you checked and it is WRONG. An affirmative judgement, ' +
        'and the ONLY outcome that clears a MUST_FIX. Say in reason what refutes it.\n' +
        '  outcome:"unverifiable" (confirmed=false) — you could NOT reach a judgement: no access, ran out of ' +
        'evidence, the claim is untestable here. Prefix reason "UNVERIFIABLE:".\n' +
        'Do NOT report "unverifiable" as "refuted" to be helpful: a MUST_FIX you could not adjudicate BLOCKS the ' +
        'merge and gets re-run, which is the correct and intended outcome. Claiming a refutation you did not reach ' +
        'is what lets a live blocker ship (#389).'),
      { label: `verify:${f.dim}`, phase: 'Verify', schema: VERDICT_SCHEMA, effort: rigor.verifyEffort, ...modelOpt('verify', rigorName) }
    ).then((v) => verifierResult(f, v))
     // A REJECTION IS NOT A REFUTATION EITHER (#389 round 2, found downstream in
     // liquid-acre-wallet, whose fork carried this fix while canon did not). Without
     // this catch, a verify task that REJECTS — a thrown error, a transport failure,
     // a 529 — never reaches verifierResult at all. The slot comes back null, and
     // `filter(Boolean)` below then removed it from the array entirely, so the
     // finding landed in NO bucket: not confirmed, not unadjudicated, not deferred,
     // not refuted. It did not merely fail to block; it VANISHED, and certifyPass()
     // saw four zeros and stamped PASS over a live MUST_FIX.
     //
     // The catch routes it to the same place a dead verifier goes: examined nothing,
     // adjudicated nothing, blocks at MUST_FIX. `verifierResult(f, null)` keeps the
     // FINDING attached, which the bare null could not.
     .catch(() => verifierResult(f, null))
  )
)
// UNVERIFIED (deferred past the ceiling) — surfaced, never dropped; confirmed=false
// so they neither block nor count as confirmed, but the return lists them.
const deferredMarked = plan.deferred.map((f) => ({
  ...f,
  confirmed: false,
  verifyReason: `UNVERIFIED: deferred past the maxAgents=${effectiveMaxAgents} ceiling (severity-ordered — raise maxAgents and re-run to verify)`,
}))

// SECOND LAYER, because the catch above closes one ROUTE and this closes the CLASS.
// `filter(Boolean)` is the seam: whatever produces an empty slot — a rejection, a
// runtime that yields null for a dropped task, a future failure mode nobody has
// named — the finding silently left the report. Enumerating routes is what left
// LC-13, #186 and #389 each closing one mechanism while the rule they all state is
// about the class, so this recovers the finding POSITIONALLY instead: index i of
// the results is index i of plan.toVerify, so an empty slot still knows which
// finding it belonged to and becomes an unadjudicated one rather than a gap.
const verifiedReconciled = plan.toVerify.map((f, i) => {
  const r = verifiedTop && verifiedTop[i]
  return r || verifierResult(f, null)
})
const all = verifiedReconciled.concat(deferredMarked)
const confirmed = all.filter(f => f.confirmed)
const mustFix = confirmed.filter(f => f.severity === 'MUST_FIX')
// The disagreement surface: confirmed findings ONLY the other model caught.
const crossModelOnly = confirmed.filter(f => f.dim === 'cross-model')

// STRUCTURED VERDICT BLOCK (RA-03, #101) — the machine-readable artifact the
// merge gate (admin-merge-gate.sh §4) parses to compare CLAIMED gates against
// the requirement it DERIVES from the diff. Paste `verdictBlock` VERBATIM into
// the PR review comment: the gate reads the posted comment body, not this return
// value. `targetSHA` is the head reviewed (scope.headSHA) so a later fix commit
// invalidates a stale PASS; `codex` reflects whether the cross-model obligation
// was DISCHARGED — an inline lane run OR an external discharge (crossModel:
// "external": a same-window standalone /codex artifact cited in the comment, per
// solo-dev-mode.md's no-double-spend path). Reporting only the inline run made
// the documented external path emit codex:false, which the gate then refused on
// the exact AUTH/money routes external codex is used for (#111 review R3). A
// route that simply SKIPPED codex still reports false and cannot claim it.
// Additive — older consumers that ignore these fields are unaffected.
const headSHA = (scope && scope.headSHA) || ''
const codexRan = crossStatus.ran === true || wantCross === 'external'
// A MUST_FIX deferred past the ceiling was NEVER verified — it may be real. Since
// findings are verified most-severe-first, this only happens when #MUST_FIX
// exceeds the verify budget (an explicit low maxAgents), but silently emitting
// PASS over an unverified potential blocker would let the merge gate through on
// exactly that case (#133 review NOTE, hardened here). We cannot certify PASS.
const deferredMustFix = deferredMarked.filter((f) => f.severity === 'MUST_FIX')
// LC-13: lanes whose reviewer died. Named (not just counted) so the verdict can
// say WHICH dimension went unexamined instead of an opaque "incomplete".
const lanesDied = deadLaneNames(lanes, reviews)
const dimsReviewed = scope.dimensions.filter((d) => lanesDied.indexOf(d) === -1)
// #389: both buckets now key on ADJUDICATION, not on the one mechanism (a dead
// verifier) that used to stand in for it. `deadVerifierBlockers` is kept as the
// died-only subset so the returned shape stays additive for existing consumers.
const unadjudicated = unadjudicatedFindings(all)       // reported, every severity
const unadjudicatedBlockers = unadjudicatedMustFix(all)  // blocks, MUST_FIX only
const deadVerifierBlockers = deadVerifierMustFix(all)    // the died subset, reported
const verdictPass = certifyPass(mustFix.length, deferredMustFix.length, lanesDied.length, unadjudicatedBlockers.length)
// The REAL total that ran: scope (1) + one reviewer per lane + the verifiers
// actually spawned. `agents:` used to report only lanes.length, which hid the
// verify stage — the exact count #133 §7 is about. Informational (the gate
// parses rigor/codex/targetSHA/verdict, not agents), but now honest.
const totalAgents = 1 + lanes.length + verifiedTop.filter(Boolean).length
const deferred = deferredMarked.map((f) => ({ severity: f.severity, dim: f.dim, file: f.file, issue: f.issue }))
const verdictBlock =
  '<!-- REVIEW-VERDICT v1\n' +
  `route: ${(opts && opts.route) || 'unspecified'}\n` +
  `rigor: ${rigorName}\n` +
  `codex: ${codexRan}\n` +
  `dimensions: ${dimsReviewed.join(',')}\n` +
  `agents: ${totalAgents}\n` +
  `targetSHA: ${headSHA}\n` +
  `verdict: ${verdictPass ? 'PASS' : 'BLOCK'}\n` +
  '-->'
return {
  target,
  rigor: rigorName, // Dial 1 as APPLIED (normalized) — verdicts must show what actually ran, not what was requested
  runDate: (opts && opts.runDate) || null,
  // K1: which repository was reviewed — present only on a cross-repo run, so an
  // unscoped run's return shape is unchanged.
  ...(SCOPE ? { repo: SCOPE.repo, repoPath: SCOPE.repoPath, repoScopeVerified: { dir: SCOPE.dirVerified, remote: SCOPE.remoteVerified } } : {}),
  // K2: on a scoped re-review, what the carve-out decided and on what basis —
  // including whether the route was DERIVED or rested on the label alone.
  ...(priorFindings.length
    ? { scopedReReview: { derivationAvailable: scopedReReview.derivationAvailable, derivedRoute: DERIVED, label: scopedReReview.label } }
    : {}),
  headSHA,          // RA-03: the commit this review covers
  codexRan,         // RA-03: whether the cross-model lane ran (claimed codex gate)
  verdictBlock,     // RA-03: paste verbatim into the PR comment for the merge gate
  agentCount: totalAgents,
  summary: scope.summary,
  dimensionsReviewed: dimsReviewed,   // LC-13: what ACTUALLY reviewed, not what was planned
  lanesDied,          // LC-13: dimensions whose reviewer died — nothing was examined there
  // #186: EVERY never-adjudicated finding, any severity — reported so none is lost.
  // `deadVerifierBlockers` is the subset that actually forces BLOCK.
  unadjudicated: unadjudicated.map((f) => ({ severity: f.severity, dim: f.dim, file: f.file, issue: f.issue, why: f.verifyReason })),
  deadVerifierBlockers,
  unadjudicatedBlockers,
  verdict:
    (unadjudicatedBlockers.length
      ? `BLOCK — ${unadjudicatedBlockers.length} MUST_FIX finding(s) were NEVER ADJUDICATED` +
        (deadVerifierBlockers.length === unadjudicatedBlockers.length
          ? ': their verifier died. '
          : deadVerifierBlockers.length
            ? `: ${deadVerifierBlockers.length} verifier(s) died, the rest came back unable to adjudicate. `
            : ': their verifier ran but could not adjudicate them. ') +
        'Neither a dead verifier nor an unverifiable verdict is a refutation. Re-run so these are actually verified. '
      : '') +
    (lanesDied.length
      ? `BLOCK — REVIEW INCOMPLETE: ${lanesDied.length} lane(s) DIED and examined nothing (${lanesDied.join(', ')}). ` +
        'This is NOT a clean review. Do not merge on the strength of this run; re-run it (a fresh pass, never a cache resume).'
      : '') +
    outcomeLabel(verdictPass, mustFix.length, deferredMustFix.length) +
    (deferred.length ? ` (${deferred.length} finding(s) UNVERIFIED — deferred past the maxAgents=${effectiveMaxAgents} ceiling; raise it + re-run to verify them)` : '') +
    (wantCross === true && !crossStatus.ran ? ` (CROSS-MODEL LANE DID NOT RUN: ${crossStatus.reason})` : ''),
  crossModel: crossStatus,
  crossModelOnly,
  mustFix,
  shouldFix: confirmed.filter(f => f.severity === 'SHOULD_FIX'),
  notes: confirmed.filter(f => f.severity === 'NOTE'),
  // Deferred-past-the-ceiling findings never saw a verifier — surfaced here so
  // they are visible, not silently dropped. Distinct from `refuted` (which DID
  // get a skeptic and came back confirmed=false), so refuted reads only verified.
  deferred,
  // A dead verifier never adjudicated anything, so it is excluded here — reporting
  // it as "refuted" is what made an unexamined blocker look decided (#186). #389
  // widened the test from `!verifierDied` to `adjudicated`, because a verifier that
  // RAN and came back "UNVERIFIABLE" was landing here too, with the same effect:
  // `refuted` must read only findings a skeptic actually decided.
  refuted: verifiedReconciled.filter(f => !f.confirmed && f.adjudicated === true).map(f => ({ dim: f.dim, issue: f.issue, why: f.verifyReason })),
  nextSteps:
    'Post this as the PR review comment (outputs/self-review-comment.md framing), tagging cross-model findings ' +
    '`(codex)` per pr-review-workflow.md — under solo-dev mode this discharges both halves of the two-comment rule ' +
    '(patterns/solo-dev-mode.md condition 2). INCLUDE `verdictBlock` VERBATIM in that comment — the merge gate ' +
    '(admin-merge-gate.sh §4, RA-03) parses it to check claimed rigor/codex/head-SHA against what the diff derives; ' +
    'a comment without the block, or one whose targetSHA is no longer the head, will not clear the gate. ' +
    'MUST_FIX items block self-merge until fixed + re-reviewed (fresh pass, ' +
    'never a cache resume) — and a fix moves the head, so re-post a fresh verdict block afterward. ' +
    'Solo-dev mode: this run + all-green CI are the merge preconditions.' +
    (wantCross === true && !crossStatus.ran
      ? ' CROSS-MODEL GAP: the codex lane did not run — on AUTH/SECURITY or complexity-gated routes the standalone ' +
        '/codex obligation is NOT discharged; run it before merge (or retroactively within 48h per canon).'
      : ''),
}
