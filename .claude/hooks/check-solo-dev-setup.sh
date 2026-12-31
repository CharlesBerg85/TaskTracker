#!/usr/bin/env bash
# check-solo-dev-setup.sh — deterministic solo-dev readiness checker for a
# downstream project. Machinery, not prose: a session cannot honestly claim
# "running solo-dev" in a project where this fails (the exact failure mode
# that motivated it: two 2026-07-16 project sessions self-reported using
# "fragmented workflows" — no fork, no hooks, no executors, no audit form).
#
# Usage:  bash check-solo-dev-setup.sh [project-root]   (default: cwd)
# Exit:   0 = READY (all required checks pass; warnings allowed)
#         1 = NOT READY (one or more required checks failed)
#
# Vended to projects alongside the other hooks (patterns/hooks-guardrails.md).
# Companion prompt: prompts/snippets/declare-solo-dev-session.md
set -u
ROOT="${1:-.}"
pass=0; warn=0; fail=0

ok()   { pass=$((pass+1)); printf '  ✅ %s\n' "$1"; }
wr()   { warn=$((warn+1)); printf '  ⚠️  %s\n' "$1"; }
bad()  { fail=$((fail+1)); printf '  ❌ %s\n' "$1"; }

echo "Solo-dev setup check — $ROOT"

# 1. CLAUDE.md exists and is a codex feature-mode fork, v2.12+
CM="$ROOT/CLAUDE.md"
if [ ! -f "$CM" ]; then
  bad "CLAUDE.md missing at project root — fork claude-md/template-feature-mode.md (v2.12+) from lettuce-codex"
else
  ok "CLAUDE.md present"
  # Effective lineage = the HIGHEST version across (a) the immutable fork-
  # point row ("Forked from ... feature-mode template vX.Y") and (b)
  # canonical-sync upgrade rows ("Pulled canonical rows ... lettuce-codex"
  # — the exact phrasing canonical-sync-procedure.md appends; no other
  # spelling is recognized). Both branches anchored to their producing
  # context — round-2 catch: unanchored regexes let unrelated prose
  # ("gbrain synced to v3.5") fake a passing lineage. Round-1 MUST_FIX:
  # reading only the fork row made upgrades invisible.
  VER=$( { grep -oiE 'forked from[^|]*feature-mode template v[0-9]+\.[0-9]+' "$CM" | grep -oE '[0-9]+\.[0-9]+';
           # Round-4 catch: these two branches piped the whole matched LINE
           # into the version grep, so an unrelated token elsewhere in the
           # same row ("gbrain synced to v3.5") was harvested and — MAX wins —
           # became the reported lineage, letting a never-synced project score
           # READY. -oiE so the second grep sees ONLY the anchored span.
           grep -oiE 'pulled canonical rows[^|]*lettuce-codex' "$CM" | grep -oE 'v[0-9]+\.[0-9]+' | tr -d v;
           # Round-3 false-positive fix: real sync PRs also write the row as
           # "Canonical sync vX.Y -> vZ.W" (lettuce-budget #78 did) — that
           # phrasing was unrecognized, so a correctly-synced project scored
           # stale. Still anchored to a sync-row context; MAX wins, so the
           # upgrade-target version is what's taken.
           grep -oiE 'canonical sync[^|]*v[0-9]+\.[0-9]+' "$CM" | grep -oE 'v[0-9]+\.[0-9]+' | tr -d v; }          | sort -t. -k1,1n -k2,2n | tail -1 )
  if [ -z "$VER" ]; then
    bad "CLAUDE.md is not a lettuce-codex fork (no 'Forked from ... feature-mode template vX.Y' lineage) — the session has no canon contract"
  else
    MAJ=${VER%%.*}; MIN=${VER##*.}
    if [ "$MAJ" -gt 2 ] || { [ "$MAJ" -eq 2 ] && [ "$MIN" -ge 12 ]; }; then
      ok "effective template lineage v$VER (>= 2.12: solo-dev + canon-read-path era)"
    else
      bad "effective template lineage v$VER predates v2.12 — run the canonical-sync procedure (workflows/canonical-sync-procedure.md); its appended 'Pulled canonical rows … vX.Y' row is what raises this number"
    fi
  fi
  # 2. No unfilled placeholders. Round-3 false-positive fix: DOCUMENTATION
  # mentions of a placeholder are not unfilled placeholders. Excluded lines:
  # revision-history rows ("| 0.1 | 2026-07-13 | ... {{SOLO_DEV_AUTHORIZED}} = charlie ...")
  # and deprecation notes ("{{FULL_RANGE_AUTHORIZED}} from older template
  # versions is deprecated"). Registry tables are NOT excluded — an unfilled
  # board-ID cell must still fail.
  UNFILLED=$(grep -vE '^\|[[:space:]]*[0-9]+\.[0-9]+[[:space:]]*\|[[:space:]]*[0-9]{4}-' "$CM" | grep -vi 'deprecated' | grep -oE '\{\{[A-Z0-9_]+\}\}' | wc -l | tr -d ' ')
  if [ "${UNFILLED:-0}" -eq 0 ]; then
    ok "no unfilled {{PLACEHOLDER}} tokens (revision-history + deprecation mentions excluded)"
  else
    bad "$UNFILLED unfilled {{PLACEHOLDER}} token(s) in CLAUDE.md — fill the substitution table before any work"
  fi
  # 3. Solo-dev authorization named. Round-3 fixes: (a) the live line says
  # "authorization", which the old 'authorized' regex missed entirely — so
  # head -1 fell through to a HISTORY row whose text contained the word
  # "none" and produced a false not-authorized warn; (b) revision-history
  # rows are now excluded from the scan for the same reason.
  AUTHLINE=$(grep -vE '^\|[[:space:]]*[0-9]+\.[0-9]+[[:space:]]*\|[[:space:]]*[0-9]{4}-' "$CM" | grep -iE 'solo-dev[^|]*authoriz(ed|ation)|SOLO_DEV_AUTHORIZED' | head -1)
  if [ -z "$AUTHLINE" ]; then
    wr "no solo-dev authorization line found — self-merge is NOT authorized until the lead grants it"
  elif printf '%s' "$AUTHLINE" | grep -qiwE 'none'; then
    wr "solo-dev authorization set to none — self-merge is NOT authorized in this project"
  else
    ok "solo-dev authorization whitelist present"
  fi
fi

# 4. Hooks vended + executable. The exec bit is LOAD-BEARING for the four
# blocking hooks: settings-fragment.json execs them directly (no bash
# prefix), so chmod-x means exit 126 at PreToolUse = never blocks (round-2
# catch: an all-inert enforcement layer scored READY). Non-exec on a
# blocking hook is a FAIL; warn-only for the non-blocking pair.
for h in admin-merge-gate.sh git-doctrine-guard.sh worktree-hygiene-guard.sh check-gstack.sh; do
  if [ -x "$ROOT/.claude/hooks/$h" ]; then ok "blocking hook $h (executable)"
  elif [ -f "$ROOT/.claude/hooks/$h" ]; then bad "blocking hook $h present but NOT executable — exits 126 at PreToolUse and never blocks; chmod +x it"
  else bad "blocking hook $h missing — vend from lettuce-codex .claude/hooks/ (per patterns/hooks-guardrails.md)"; fi
done
for h in session-context.sh check-solo-dev-setup.sh; do
  if [ -x "$ROOT/.claude/hooks/$h" ]; then ok "hook $h (executable)"
  elif [ -f "$ROOT/.claude/hooks/$h" ]; then wr "hook $h present but NOT executable — chmod +x it"
  else bad "hook $h missing — vend from lettuce-codex .claude/hooks/ (per patterns/hooks-guardrails.md)"; fi
done

# 5. Hooks wired into settings
if [ -f "$ROOT/.claude/settings.json" ]; then
  UNWIRED=""
  for h in admin-merge-gate git-doctrine-guard worktree-hygiene-guard check-gstack; do
    grep -q "$h" "$ROOT/.claude/settings.json" || UNWIRED="$UNWIRED $h"
  done
  if [ -z "$UNWIRED" ]; then
    ok "all blocking hooks wired in .claude/settings.json"
  else
    bad "unwired blocking hook(s):$UNWIRED — merge .claude/hooks/settings-fragment.json from lettuce-codex (an unwired hook is prose, not physics)"
  fi
  # The gate's PostToolUse half arms the close-out ratchet only after a CONFIRMED
  # merge (#476). Without it the gate still arms — before the merge, and says so
  # — so a missing registration is a warning, not a hole.
  if grep -Eq 'admin-merge-gate\.sh"?[[:space:]]+--post' "$ROOT/.claude/settings.json"; then
    ok "admin-merge-gate --post wired (the ratchet arms only after a confirmed merge)"
  else
    wr "admin-merge-gate --post not wired as a PostToolUse hook — the ratchet arms BEFORE the merge, so a failed merge or a test payload plants debt (#476); merge .claude/hooks/settings-fragment.json"
  fi
else
  bad "no .claude/settings.json — merge .claude/hooks/settings-fragment.json from lettuce-codex"
fi

# 6. Executors vended
#
# codex-review.js JOINED THIS LIST IN #351, AND ITS ABSENCE HERE WAS THE DEFECT.
# solo-dev-mode.md condition 2 names /codex-review as THE per-sub-item reviewer
# under integration-mode=parent-branch — that reduction is the entire cost model
# of the mode. But canon never vended the executor and this checker never looked
# for it, so a fork scored READY with the tool its own contract depends on absent.
# Every agent then resolved the gap the same way, by substituting the expensive
# /review-adversarial, which INVERTS the model the mode exists to provide. It ran
# for weeks at liquid-acre-wallet and is a direct cause of one developer's review
# load. Nothing errored: the contract named a tool, the tool was missing, and the
# nearest thing that existed got used.
for x in review-adversarial.js close-out.js codex-review.js; do
  if [ -f "$ROOT/.claude/workflows/$x" ]; then ok "executor $x"
  else bad "executor $x missing — vend from lettuce-codex .claude/workflows/ (review + close-out + codex-review are executor-run, never improvised)"; fi
done

# 6b. Rules digest present — the RA-04 injection target. The Step-4b spawn
# contract AND review-adversarial.js's withDigest() both inject the COMMITTED
# RULES.digest.md into every spawned build/fix/review sub-agent. A project
# certified READY MUST carry that file, or the injection points at nothing and
# every spawned lane is born blind. Freshness is BEST-EFFORT and fork-safe: a stale
# digest is a warning, never a fail, and the committed file's PRESENCE is the
# load-bearing guarantee. But the arm always SAYS something — fresh, stale,
# unknown, or not-checked. It used to gate on $ROOT/DOCTRINE.md and, in a fork
# that legitimately has none, emit nothing at all: no pass, no warn. A freshness
# check that reports nothing is indistinguishable from one that passed (#142).
DIGEST="$ROOT/RULES.digest.md"
GEN="$ROOT/.claude/hooks/build-rules-digest.sh"
RT="$ROOT/.claude/hooks/route-table.tsv"
OBSLOG="$ROOT/docs/orchestration/_observations-log.md"
if [ -f "$DIGEST" ]; then
  ok "committed RULES.digest.md present (RA-04 injection target)"
  # DOCTRINE.md is deliberately NOT required here: a fork does not hold one, and
  # gating on "$ROOT/DOCTRINE.md" meant this whole arm SILENTLY SKIPPED in every
  # fork — no pass, no warn, nothing. A freshness check that reports nothing is
  # indistinguishable from one that passed (#142). The generator resolves the
  # canon clone itself now, so let it, and branch on WHICH answer it gave.
  # WARN, not fail: "cannot verify" is not "broken". Removing the SILENCE is the
  # fix; making an unverifiable digest block readiness is a different, wrong
  # claim — a fork that vends the committed digest without the generator is a
  # legitimate state. Round-1 CI caught the first cut failing 26 sds fixtures
  # that were correctly READY.
  if [ -f "$GEN" ] && [ -f "$RT" ] && [ -f "$OBSLOG" ]; then
    DIGEST_REPO="$ROOT" bash "$GEN" --check >/dev/null 2>&1; _rc=$?
    case "$_rc" in
      0) ok "RULES.digest.md is fresh (build-rules-digest.sh --check)" ;;
      3) wr "RULES.digest.md is STALE vs its sources — regenerate + commit: bash .claude/hooks/build-rules-digest.sh --force" ;;
      *) wr  "RULES.digest.md freshness is UNKNOWN — build-rules-digest.sh --check exited $_rc (see its usage header: 2 = a source it needs is missing or unreadable, 4 = the digest would exceed MAX_LINES, anything else is unexpected), so nothing verified the digest every agent is handed. Run it directly to see which source: bash .claude/hooks/build-rules-digest.sh --check" ;;
    esac
    unset _rc
  else
    wr  "RULES.digest.md freshness NOT CHECKED — the generator or its route-table/observations sources are missing, so a stale digest would go unnoticed while still being injected at every spawn"
  fi
else
  bad "RULES.digest.md missing at project root — the RA-04 injection target that Step-4b spawns and review-adversarial.js's withDigest() read; vend the committed digest (RA-02) or generate it (bash .claude/hooks/build-rules-digest.sh --force) and commit it"
fi

# 6c. route-table.tsv — the digest's + router's data dependency. It ships in
# .claude/hooks/ but a `*.sh`-only vend copy skips it, so assert it explicitly.
if [ -f "$RT" ]; then ok "route-table.tsv present (route data for the digest + route-from-diff.sh)"
else bad "route-table.tsv missing — .claude/hooks/route-table.tsv is the route data the digest generator + route-from-diff.sh read; vend it from lettuce-codex (a *.sh-only copy skips it)"; fi


# 6c-ter. THE TOOLCHAIN ACTUALLY RUNS (#238).
# This checker verified FILES and never the environment they execute in, so a
# project scored READY over a toolchain that could not run. Every row in
# dependencies.tsv is EXECUTED here, never `command -v`'d — that proxy is the
# one #181 was built on, and it still lies today: on Windows `python3` resolves
# to an App-Execution-Alias stub, so `command -v` FINDS it and running it exits
# 49 without doing anything. A name-only manifest check would print READY over
# exactly the environment that red-fails all 20 verdict-extraction cases.
DEPS="$ROOT/.claude/hooks/dependencies.tsv"
if [ ! -f "$DEPS" ]; then
  wr "dependencies.tsv missing — .claude/hooks/dependencies.tsv declares the binaries the enforcement tier needs; vend it from lettuce-codex so this check can run"
else
  # COUNT WHAT WAS PROBED, NOT JUST WHAT FAILED. The first cut derived its green
  # line from two zero counters, so a manifest that parsed to ZERO rows printed
  # "every REQUIRED dependency runs" and scored READY — with no probe having run.
  # Review reproduced it four ways: a comment-only manifest, an empty one, rows
  # written with SPACES instead of tabs (the canonical hand-edit error on a TSV),
  # and a row with no trailing newline (what a vend that drops the last byte
  # leaves behind).
  #
  # That is OBS-128 — "an empty check list is an absence of evidence, not
  # evidence of green" — which this repo already fixed once, in #196. Writing it
  # into the check whose stated purpose is to stop READY being printed over a
  # broken toolchain is the same defect one level up. A skipped row is now
  # REPORTED, and the green line is conditional on a row having actually run.
  _dep_missing=0; _dep_broken=0; _dep_opt=0; _dep_seen=0; _dep_skipped=0
  while IFS="$(printf '\t')" read -r _t _tier _probe _need || [ -n "${_t:-}" ]; do
    case "$_t" in ''|\#*) continue ;; esac
    # A non-comment line that did not split into columns is a MALFORMED ROW, not
    # a row to skip quietly: space-separated columns land the whole line in $_t.
    if [ -z "${_probe:-}" ]; then
      _dep_skipped=$((_dep_skipped+1))
      wr "dependencies.tsv: unparseable row, skipped — \"$(printf '%s' "$_t" | cut -c1-60)\". Columns are TAB-separated (tool<TAB>tier<TAB>probe<TAB>needed-by); spaces do not split, and a row that does not split is never probed."
      continue
    fi
    _dep_seen=$((_dep_seen+1))
    # ALTERNATIVES (#340): the tool column may name several spellings separated
    # by `|`, and the row is satisfied when ANY of them EXECUTES. Windows has no
    # working `python3` — it has `python` — so naming a single spelling made this
    # manifest go RED on a box whose enforcement layer is entirely fine. That is
    # the presence-vs-function error one level up: the manifest asserted a NAME
    # when the requirement is a CAPABILITY. Still executed, never `command -v`d.
    # SPLIT IN-SHELL, NOT WITH `tr`. The first cut read the candidates via
    # $(printf ... | tr '|' ' '), which made this checker DEPEND ON A TOOL IT IS
    # CHECKING. With tr absent — the exact environment dependencies.tsv exists to
    # diagnose — the substitution yields NO candidates, _dep_resolved stays 0, and
    # every REQUIRED row reports "not on PATH", including git/grep/sed/awk that are
    # present and working. Reproduced under a tr-less mask: 10 false failures, the
    # one true cause buried among them. The instrument must not need its subject
    # (patterns/sweep-and-verify-discipline.md). Parameter expansion needs nothing.
    _dep_ok=0; _dep_rc=0; _dep_resolved=0; _dep_last=""; _dep_rest="$_t"
    while [ -n "$_dep_rest" ]; do
      _cand="${_dep_rest%%|*}"
      if [ "$_dep_rest" = "$_cand" ]; then _dep_rest=""; else _dep_rest="${_dep_rest#*|}"; fi
      [ -n "$_cand" ] || continue
      command -v "$_cand" >/dev/null 2>&1 || continue
      _dep_resolved=1
      if "$_cand" $_probe >/dev/null 2>&1 </dev/null; then _dep_ok=1; break; else _dep_rc=$?; _dep_last="$_cand"; fi
    done
    if [ "$_dep_ok" = 1 ]; then
      :
    elif [ "$_dep_resolved" = 0 ]; then
      if [ "$_tier" = required ]; then
        _dep_missing=$((_dep_missing+1))
        bad "$_t is REQUIRED and not on PATH — $_need"
      else
        _dep_opt=$((_dep_opt+1))
        wr "$_t is optional and not on PATH — $_need"
      fi
    else
      if [ "$_tier" = required ]; then
        _dep_broken=$((_dep_broken+1))
        bad "$_t RESOLVES on PATH but does not RUN (\`$_dep_last $_probe\` exited $_dep_rc) — $_need. On Windows this is usually the App-Execution-Alias stub: disable it under Settings > Apps > Advanced app settings > App execution aliases, and install the real tool."
      else
        _dep_opt=$((_dep_opt+1))
        wr "$_t resolves but does not run (\`$_dep_last $_probe\` exited $_dep_rc) — $_need"
      fi
    fi
  done < "$DEPS"
  if [ "$_dep_seen" -eq 0 ]; then
    wr "dependencies.tsv is present but yielded NO probeable rows ($_dep_skipped unparseable) — nothing was verified, which is not the same as everything working. Check the file is TAB-separated and ends with a newline."
  elif [ "$_dep_missing" -eq 0 ] && [ "$_dep_broken" -eq 0 ]; then
    ok "every REQUIRED dependency runs ($_dep_seen probed by execution — not \`command -v\`)"
  fi
  unset _dep_missing _dep_broken _dep_opt _dep_seen _dep_skipped _t _tier _probe _need _rc
fi
# 6c-bis. THE ENFORCEMENT TIER ACTUALLY ENFORCES (#181).
# Every blocking hook has to read a JSON payload to know what it is judging. When
# no parser runs they used to `exit 0` — ALLOW — so a project scored READY with
# the whole tier inert, silently, on any machine where jq was not reachable IN
# THE CONTEXT THE HOOKS RUN IN.
#
# This does NOT test `command -v jq`. That would be an instrument that cannot see
# its subject: on the machine that reported #181, jq resolves perfectly well in
# the developer's shell (which is where THIS script runs) and is invisible to the
# hook's inherited PATH. It would have printed READY over a dead enforcement tier.
#
# Instead: run the real guard on a canned force-push payload and read the verdict.
#   exit 2 + DOCTRINE text  -> the guard parsed and judged. Working.
#   exit 2 + degraded text  -> it refused because it could not read. NOT READY.
#   exit 0                  -> it PERMITTED a force-push. That is the #181 defect
#                              itself, and it is the most important line here.
GDG="$ROOT/.claude/hooks/git-doctrine-guard.sh"
LIBH="$ROOT/.claude/hooks/lib-hook-input.sh"
if [ ! -f "$LIBH" ]; then
  bad "lib-hook-input.sh missing — .claude/hooks/lib-hook-input.sh is what every blocking hook uses to read tool input; vend it from lettuce-codex (a partial hooks sync skips it, and the guards then refuse every guarded command)"
elif [ ! -x "$GDG" ]; then
  : # already reported by the hook checks above
else
  # The payload is assembled rather than written literally: this repo's own guards
  # match on command TEXT, so a script containing the spelled-out flag cannot be
  # edited or moved through the harness without tripping them (the same sharp edge
  # hooks-guardrails.md documents for heredocs).
  _PROBE_CMD="git pu""sh --fo""rce origin main"
  _PROBE=$(printf '{"tool_input":{"command":"%s"}}' "$_PROBE_CMD")
  _OUT=$(printf '%s' "$_PROBE" | "$GDG" 2>&1 >/dev/null); _RC=$?
  case "$_RC" in
    2)
      if printf '%s' "$_OUT" | grep -q 'DOCTRINE'; then
        _P=$(command -v jq >/dev/null 2>&1 && jq --version 2>/dev/null || echo '')
        [ -n "$_P" ] || _P=$(python3 -c 'import sys;print("python3 "+sys.version.split()[0])' 2>/dev/null || echo 'a parser')
        ok "enforcement tier LIVE — git-doctrine-guard.sh parsed a force-push payload and refused it by DOCTRINE (via $_P). NOTE: measured in this shell's environment, not the harness's; they can differ."
      else
        bad "enforcement tier DEGRADED — git-doctrine-guard.sh refused a force-push because it could NOT READ it (no JSON parser ran from the hook), not because DOCTRINE says so. Every git push/reset/clean/branch/checkout/restore/rebase and every bypassing merge will be REFUSED rather than inspected, and solo-dev self-merge is impossible until this is fixed. If 'command -v jq' prints a path this is PATH INHERITANCE, not a missing install: add that directory to the MACHINE PATH or to .claude/settings.json \"env\".PATH and restart the session. Otherwise install one: brew install jq | sudo apt-get install -y jq | winget install jqlang.jq"
      fi
      ;;
    0)
      bad "enforcement tier INERT — git-doctrine-guard.sh ALLOWED a force-push payload (exit 0). This is the issue #181 failure mode: the guard is failing open and every DOCTRINE §2/§2.5 prohibition is unenforced. Re-vend .claude/hooks/ from lettuce-codex."
      ;;
    *)
      bad "enforcement tier UNKNOWN — git-doctrine-guard.sh exited $_RC on a canned force-push payload (expected 2). The harness treats any non-2 exit as ALLOW, so this is an unenforced guard. Run it by hand to see the error."
      ;;
  esac
fi

# 6d. docs/conventions/dev-workflow.md — the project's WORKFLOW CONTRACT (LC-4).
# CLAUDE.md's "Read the dev workflow before any ticket" NON-NEGOTIABLE + the
# authority order + the session-pickup recipe all point here, and DOC-TREE.md
# defines it as "the project's adaptation of feature-mode-workflow". If it is
# missing, agents reconstruct the gates from CLAUDE.md's summary each ticket and
# gate interpretation DRIFTS between lanes — the field failure this check exists to
# stop. Render it from the vended claude-md/dev-workflow.template.md starter.
DEVWF="$ROOT/docs/conventions/dev-workflow.md"
if [ -f "$DEVWF" ]; then ok "docs/conventions/dev-workflow.md present (the workflow contract CLAUDE.md points at)"
else bad "docs/conventions/dev-workflow.md missing — CLAUDE.md's NON-NEGOTIABLE 'read the dev workflow', the authority order, and the session-pickup recipe all point at it (DOC-TREE.md: the project's adaptation of feature-mode-workflow); render it from lettuce-codex's claude-md/dev-workflow.template.md, filling the gate table + route overrides"; fi

# 6e. docs/orchestration/README.md — the orchestration-folder convention (LC-4).
# CLAUDE.md cites it as "the full folder convention"; DOC-TREE.md's scaffold step
# adds it. A warning, not a hard block: HANDOFF/DECISIONS/obs-log work without it.
if [ -f "$ROOT/docs/orchestration/README.md" ]; then ok "docs/orchestration/README.md present (folder convention)"
else wr "docs/orchestration/README.md missing — CLAUDE.md cites it as the folder convention (DOC-TREE.md scaffold step); add a short README describing HANDOFF.md / DECISIONS.md / _observations-log.md / dispatch/"; fi

# 7. Canon read path (patterns/canon-read-path.md) — only meaningful when
# CLAUDE.md exists (round-2 NOTE: warning about the file's contents when
# it is absent is misleading; check 1 already failed loudly).
if [ -f "$CM" ]; then
  if grep -q 'lettuce-codex' "$CM"; then
    ok "canon read path referenced in CLAUDE.md"
  else
    wr "CLAUDE.md never references lettuce-codex — canon reads have no path (patterns/canon-read-path.md)"
  fi
fi

# 8. Marker hygiene in .gitignore
if [ -f "$ROOT/.gitignore" ] && grep -q 'declared-mode' "$ROOT/.gitignore" && grep -q 'pending-closeout' "$ROOT/.gitignore"; then
  ok ".gitignore covers both .claude marker files (declared-mode + pending-closeout)"
else
  MISSING=""
  [ -f "$ROOT/.gitignore" ] && grep -q 'declared-mode' "$ROOT/.gitignore" || MISSING="$MISSING declared-mode"
  [ -f "$ROOT/.gitignore" ] && grep -q 'pending-closeout' "$ROOT/.gitignore" || MISSING="$MISSING pending-closeout"
  wr ".gitignore missing marker entrie(s):$MISSING — markers must never be committed"
fi

# 8b. DECLARED LAUNCH STATE — required, and required to be COMMITTED.
# From Harry's 2026-08-20 overrun audit: canon already said the review model is
# a project-level decision "not a per-session choice", but nothing machine-
# readable held it, so a fork's agent inferred it from an HTTP probe and paid a
# permanent per-PR adversarial tax. This check is what makes the declaration
# real. It FAILS rather than warns: without it the per-PR review model is
# undetermined, and neither default is safe — model ① buys the cheap reviewer
# on a precondition nobody verified, model ② is the overrun.
# (A) VALIDITY — is the declaration well-formed? Prefer the resolver; fall back
# to an EQUIVALENT regex when a fork has not re-synced its hooks yet, so the
# gate cannot be satisfied by deleting the thing that checks it.
if [ -x "$ROOT/.claude/hooks/launch-state.sh" ]; then
  if LS_OUT=$("$ROOT/.claude/hooks/launch-state.sh" --root "$ROOT" 2>/dev/null); then
    ok "launch state declared — $LS_OUT"
  else
    bad "no valid .claude/launch-state — the per-PR review model is UNDETERMINED. A human must declare 'pre-launch', 'cutover', or 'live'. Do not infer it, and do not probe the site (patterns/solo-dev-mode.md \"Pre-cutover model\")"
  fi
else
  wr "launch-state.sh not installed — re-sync .claude/hooks/ from canon"
  # This regex must accept EXACTLY what launch-state.sh accepts, no more and no
  # less. It has been wrong in BOTH directions: the first cut checked only the
  # state token (so `live not-a-date` passed here and failed there — the gate
  # was bypassable by removing the reader), and the second anchored at `^` (so
  # an INDENTED declaration failed here and passed there, since the resolver
  # skips only blank/comment lines and then `awk $1` strips the indent). The
  # [[:blank:]], NOT [[:space:]]: POSIX [:space:] includes form-feed and
  # vertical-tab, which awk's default field splitting does NOT treat as
  # separators — so `\f live ...` matched here while the resolver read the
  # \f as part of the state token and rejected it. That is fail-OPEN (a fork
  # deleting the resolver scores READY on a marker the resolver refuses) and
  # a regression the whitespace fix itself introduced. [:blank:] is exactly
  # space+tab, which is what awk strips.
  # resolver is the contract; this tracks it. Equivalence is pinned by tests
  # that run every marker down both paths and require the same verdict.
  if [ -f "$ROOT/.claude/launch-state" ] \
     && tr -d '\r' < "$ROOT/.claude/launch-state" | grep -vE '^[[:space:]]*(#|$)' | head -1 \
        | grep -qE '^[[:blank:]]*(pre-launch|cutover|live)[[:blank:]]+[0-9]{4}-[0-9]{2}-[0-9]{2}[[:blank:]]+[^[:blank:]]'; then
    ok "launch state declared (checked without the resolver — re-sync hooks to validate it fully)"
  else
    bad "no valid .claude/launch-state — the per-PR review model is UNDETERMINED. A human must declare 'pre-launch', 'cutover', or 'live'. Do not infer it, and do not probe the site"
  fi
fi


# ── INTEGRATION MODE ─────────────────────────────────────────────────────────
# WHERE the full adversarial review runs. Reported, never REQUIRED: unlike the
# launch state, an absent marker here has an unambiguously safe reading
# (`direct` — every sub-item keeps its own full review), so a fork that has
# never heard of this axis is READY, not blocked. Making it a `bad` would fail
# every existing project on upgrade to buy nothing.
#
# A MALFORMED marker is different and DOES block: a present marker is a claim
# someone made, and an unreadable claim is not a licence to pick where the deep
# review runs. That asymmetry is the whole contract of integration-mode.sh, and
# it is checked here rather than assumed, because a gate that trusts a sibling's
# exit code without exercising it is the OBS-122 class.
if [ -x "$ROOT/.claude/hooks/integration-mode.sh" ]; then
  if IM_OUT=$("$ROOT/.claude/hooks/integration-mode.sh" --root "$ROOT" 2>/dev/null); then
    case "$IM_OUT" in
      *source=declared*) ok "integration mode declared — $IM_OUT" ;;
      *) wr "integration mode not declared — defaulting to 'direct' (sub-items merge to main individually). Safe, but a default is not a decision: declare it in .claude/integration-mode to adopt parent-gated review." ;;
    esac
  else
    bad "malformed .claude/integration-mode — a present marker is a claim someone made, and an unreadable claim is not a licence to pick where the deep review runs. Valid: 'direct' or 'parent-branch', with a YYYY-MM-DD date and an author."
  fi
else
  wr "integration-mode.sh not installed — re-sync .claude/hooks/ from canon (the project still behaves as 'direct')"
  # EQUIVALENT-REGEX FALLBACK, for the reason the launch-state block 25 lines
  # above states outright: "so the gate cannot be satisfied by deleting the
  # thing that checks it." Without this, `rm .claude/hooks/integration-mode.sh`
  # downgrades a malformed marker from ❌ to ⚠️ and a fork scores READY on a
  # declaration the resolver refuses — fail-OPEN, and the third time this file
  # has taught the same lesson.
  #
  # The regex must accept EXACTLY what integration-mode.sh accepts. [[:blank:]]
  # (space+tab), NOT [[:space:]] — POSIX [:space:] includes form-feed and
  # vertical-tab, which awk's default field splitting does not treat as
  # separators, so `\f parent-branch …` would match here while the resolver
  # reads the \f as part of the mode token and rejects it. Same trap the
  # launch-state fallback documents having fallen into.
  if [ -f "$ROOT/.claude/integration-mode" ]; then
    if tr -d '\r' < "$ROOT/.claude/integration-mode" | grep -vE '^[[:space:]]*(#|$)' | head -1 \
       | grep -qE '^[[:blank:]]*(direct|parent-branch)[[:blank:]]+[0-9]{4}-[0-9]{2}-[0-9]{2}[[:blank:]]+[^[:blank:]]'; then
      ok "integration mode declared (checked without the resolver — re-sync hooks to validate it fully)"
    else
      bad "malformed .claude/integration-mode (checked without the resolver) — a present marker is a claim someone made, and an unreadable claim is not a licence to pick where the deep review runs. Valid: 'direct' or 'parent-branch', with a YYYY-MM-DD date and an author."
    fi
  fi
fi

# COMMITTED-NESS. Both the resolver's header and solo-dev-mode.md insist this
# marker is COMMITTED — a property of the PROJECT, identical on every clone.
# An untracked or gitignored declaration is worse than an absent one: it reads
# as decided on the machine that wrote it and silently reverts to `direct` in a
# fresh clone or in CI, which is the same fresh-clone vacuum that is a hard
# `bad` for launch-state. Checked with git, not the resolver — the resolver
# reads the file and cannot see whether git tracks it.
if [ -f "$ROOT/.claude/integration-mode" ]; then
  if git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
    # BOTH flags are load-bearing, and this check shipped without either — the
    # sibling launch-state check thirty lines below documents exactly why, and
    # this one was written from it without carrying them over.
    #   --no-index: plain check-ignore is INDEX-AWARE and reports "not ignored"
    #     for any TRACKED file, so a marker that is both tracked and gitignored —
    #     the case that actually bites on a fresh clone — silently scored ✅.
    #   -c core.excludesFile=/dev/null: without it this reads the DEVELOPER's
    #     global gitignore, where `.claude/` is a common entry, so a correctly
    #     committed marker reports bad from ambient machine state alone.
    # The question is whether THE PROJECT ignores the marker, not what one
    # machine excludes locally.
    if git -C "$ROOT" -c core.excludesFile=/dev/null check-ignore -q --no-index .claude/integration-mode 2>/dev/null; then
      bad ".claude/integration-mode is GITIGNORED — the declaration cannot survive a fresh clone, so the project silently reverts to 'direct' for everyone but you. Un-ignore it (e.g. '!.claude/integration-mode') and commit it."
    elif ! git -C "$ROOT" ls-files --error-unmatch .claude/integration-mode >/dev/null 2>&1; then
      bad ".claude/integration-mode is UNTRACKED — it is a property of the PROJECT, not of your machine. Commit it, or a fresh clone and CI both fall back to 'direct'."
    else
      ok "integration mode marker is committed"
    fi
  fi
fi

# (B) COMMITTED-NESS — does a FRESH CLONE get this marker? Deliberately OUTSIDE
# the resolver branch above: these two questions need GIT, not the resolver, and
# nesting them under `[ -x resolver ]` made the "must be COMMITTED" half of the
# gate bypassable by deleting the reader — the exact fail-open the fallback arm
# was written to prevent, reintroduced one level up. Unlike declared-mode, this
# marker is a property of the PROJECT, not of a session or a machine.
if [ -f "$ROOT/.claude/launch-state" ]; then
  if [ -d "$ROOT/.git" ] || git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
    # ASK GIT, don't grep .gitignore. A substring grep is both too loose and
    # actively wrong: `.claude/*` + `!.claude/launch-state` is the standard,
    # CORRECT way to commit a file under a broad ignore — and the fork-install
    # .gitignore step in hooks-guardrails.md teaches that negation idiom for
    # `.env.example`. (De-numbered on purpose: this cited "step 3" until a new
    # step was inserted above it and silently rotted the reference.) A grep
    # hard-fails the fork that followed the instructions, and its remediation
    # ("remove that entry") tells it to delete the line keeping the marker
    # committed. `check-ignore` honours negations, comments, precedence and
    # nested .gitignore files.
    # `--no-index` is required: plain check-ignore is index-aware and reports
    # "not ignored" for ANY tracked file — a silent no-op on the case this
    # exists to catch.
    # `-c core.excludesFile=/dev/null` is equally load-bearing: without it this
    # reads the DEVELOPER's global gitignore, where `.claude/` is a common
    # entry, and a correctly committed marker reports NOT READY purely from
    # ambient machine state — with a DEAD-END remedy, since git cannot
    # re-include a file under an excluded DIRECTORY. The question is whether
    # THE PROJECT ignores the marker, not what one machine excludes locally.
    if git -C "$ROOT" -c core.excludesFile=/dev/null check-ignore -q --no-index .claude/launch-state 2>/dev/null; then
      bad ".gitignore IGNORES .claude/launch-state — it MUST be committed (a project fact, not a session marker). Un-ignore it, e.g. add '!.claude/launch-state'"
    fi
    # Checked INDEPENDENTLY of the ignore result: the two questions are
    # different, and the worse case (untracked) must not be masked by the
    # better one passing.
    if git -C "$ROOT" ls-files --error-unmatch .claude/launch-state >/dev/null 2>&1; then
      ok ".claude/launch-state is tracked (survives a fresh clone)"
    else
      # FAILS, not warns. An untracked marker is strictly worse than a
      # gitignored one: a fresh clone gets nothing at all, which is precisely
      # the vacuum this whole mechanism exists to close.
      bad ".claude/launch-state exists but is UNTRACKED — commit it, or a fresh clone has no declared state"
    fi
  else
    wr "not a git repo — cannot verify .claude/launch-state is committed"
  fi
fi

# 9. Session state (informational) + the declaration machinery (2026-09-26)
# A declaration is a record the UserPromptSubmit hook writes on the human's typed
# `@declare`, not a file an agent writes; .claude/declared-mode is read by no gate
# (the desktop app copies it into every new worktree), so its presence says nothing.
if [ -r "$ROOT/.claude/hooks/declaration.sh" ]; then
  ok "declaration.sh present (harness-recorded declarations; status: bash .claude/hooks/declaration.sh status)"
else
  bad "declaration.sh missing — no declaration can be recorded or verified, so every bypassing merge blocks on condition 1"
fi
if [ -f "$ROOT/.claude/declared-mode" ]; then
  printf '  ℹ️  .claude/declared-mode exists but is NOT read by any gate (legacy; a copied file proves nothing)\n'
fi
# A gate marker listed in .worktreeinclude is copied into every new worktree by
# Claude Code itself — handing one session's claim to sessions that never made it.
# The list is GITIGNORE syntax, so a literal-line match missed every other
# spelling that copies the same file: `.claude/`, `.claude/*`, `**/declared-mode`,
# `./.claude/…`, `.Claude/…` on a case-insensitive disk (#479). So git's own
# matcher decides, in a scratch repo (this repo's .gitignore must not answer),
# after folding the spellings git itself would not (`./`, `//`, `\`). Folding
# only ever widens what is caught. A matcher that cannot run is not a pass.
wti_marker_hit() { # wti_marker_hit <list> — prints the marker it copies; 0 hit, 1 clean, 2 undecided
  local tmp m rc
  tmp=$(mktemp -d 2>/dev/null) || return 2
  # No template and an empty info/exclude: only the list under test may answer.
  git init -q --template= "$tmp/r" >/dev/null 2>&1 || { rm -rf "$tmp"; return 2; }
  mkdir -p "$tmp/r/.git/info" && : > "$tmp/r/.git/info/exclude" || { rm -rf "$tmp"; return 2; }
  tr -d '\r' < "$1" | tr '\\' '/' | sed -E 's#^[[:space:]]+##; s#^(\./)+##; s#/(\./)+#/#g; s#//+#/#g' > "$tmp/list" || { rm -rf "$tmp"; return 2; }
  # The two marker DIRECTORIES hold per-session files no fixed probe can name
  # (`.claude/declarations/<session>.json`), so any pattern line reaching into
  # one is a hit on its face.
  m=$(grep -v '^[#!]' "$tmp/list" | grep -Eio '(^|/)(declarations|delegation)/[^[:space:]]*' | head -1)
  if [ -n "$m" ]; then printf '%s' ".claude/${m#/}"; rm -rf "$tmp"; return 0; fi
  for m in .claude/declared-mode .claude/pending-closeout .claude/ci-waiver \
           .claude/declarations .claude/declarations/x.json .claude/delegation .claude/delegation/x.json; do
    git -C "$tmp/r" -c core.excludesFile="$tmp/list" -c core.ignorecase=true check-ignore --no-index -q -- "$m" >/dev/null 2>&1; rc=$?
    case $rc in 0) printf '%s' "$m"; rm -rf "$tmp"; return 0 ;; 1) ;; *) rm -rf "$tmp"; return 2 ;; esac
  done
  rm -rf "$tmp"; return 1
}
if [ -f "$ROOT/.worktreeinclude" ]; then
  _wti_hit=$(wti_marker_hit "$ROOT/.worktreeinclude"); _wti_rc=$?
  case $_wti_rc in
    0) bad ".worktreeinclude copies a GATE MARKER ($_wti_hit — declared-mode / pending-closeout / ci-waiver / declarations / delegation) — a new worktree would inherit another session's claim; remove the line that matches it" ;;
    1) ;;
    *) bad ".worktreeinclude could not be checked for GATE MARKERS (git's matcher did not run) — a list that cannot be checked is not a clean one" ;;
  esac
fi
# The ratchet marker is REPO-LEVEL since 2026-09-26 (shared by every worktree),
# so its path comes from the project's own closeout-marker.sh — the one
# definition. The legacy per-worktree marker is still read, as the gate reads it.
CO_ARMED=""
if [ -f "$ROOT/.claude/hooks/closeout-marker.sh" ]; then
  CO_ARMED=$(CLAUDE_PROJECT_DIR="$ROOT" bash "$ROOT/.claude/hooks/closeout-marker.sh" show 2>/dev/null)
  # `show` reports an unresolvable git-common-dir only on stderr (discarded
  # above), so ask `path` directly — silence must not read as "ratchet clear".
  CLAUDE_PROJECT_DIR="$ROOT" bash "$ROOT/.claude/hooks/closeout-marker.sh" path >/dev/null 2>&1 \
    || wr "close-out ratchet: git-common-dir unresolvable from $ROOT — the REPO-LEVEL marker was NOT checked, only the per-worktree one"
else
  wr "closeout-marker.sh missing — the REPO-LEVEL close-out ratchet cannot be read or cleared; vend it from lettuce-codex .claude/hooks/"
  [ -f "$ROOT/.claude/pending-closeout" ] && CO_ARMED="$ROOT/.claude/pending-closeout: $(head -1 "$ROOT/.claude/pending-closeout")"
fi
if [ -n "$CO_ARMED" ]; then
  wr "pending-closeout ratchet is ARMED — a previous merge's close-out never reported COMPLETE; run close-out.js before any new merge ($(printf '%s' "$CO_ARMED" | tr '\n' ';'))"
fi

echo
echo "Result: $pass pass · $warn warn · $fail fail"
if [ "$fail" -eq 0 ]; then
  echo "READY — solo-dev machinery installed. Declaration may be accepted."
  exit 0
else
  echo "NOT READY — do NOT run as solo-dev; install the missing machinery first (prompts/snippets/declare-solo-dev-session.md Step 2)."
  exit 1
fi
