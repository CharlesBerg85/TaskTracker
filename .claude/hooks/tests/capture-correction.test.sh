#!/usr/bin/env bash
# Regression suite for .claude/hooks/capture-correction.sh (RA-07, issue #105 — the
# OVERLAY redesign; PR #116's fold-into-the-committed-digest attempt was closed unmerged).
# Offline + deterministic: drives the hook via the $CC_PROMPT seam (and, for the
# extraction path, real JSON on stdin) against a throwaway $CORRECTIONS_STORE. The hook
# writes ONLY that gitignored store — it touches NO tracked file — so the committed
# RULES.digest.md is never in the blast radius (asserted explicitly in case 12). The
# INJECTION half (renderCorrections() in review-adversarial.js, and the spawn/orchestrate
# snippet contracts) is exercised separately in run.sh's RA-04 node-slice section.
# Every case maps to an issue #105 acceptance criterion.
#
# Usage: bash capture-correction.test.sh   (exit 0 = all pass)
set -u
HOOKS="$(cd "$(dirname "$0")/.." && pwd)"
# Shared PATH-mask fixture helpers + the rules that govern them (OBS-126).
. "$(dirname "$0")/lib-mask.sh"
HOOK="$HOOKS/capture-correction.sh"
REPO="$(cd "$HOOKS/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { pass=$((pass+1)); }
no() { fail=$((fail+1)); echo "FAIL: $1"; }

STORE="$TMP/active-corrections"
# Convenience: run the hook with a marked/typed prompt against the throwaway store.
# The overlay is the ONLY thing this hook writes — no digest arg exists in the redesign.
run() { CC_PROMPT="$1" CORRECTIONS_STORE="$STORE" bash "$HOOK" 2>/dev/null; }
active_n() { [ -f "$STORE" ] || { echo 0; return; }; grep -vcE '^[[:space:]]*#|^[[:space:]]*$' "$STORE" 2>/dev/null; }
nth_text() { [ -f "$STORE" ] || return 0; grep -vE '^[[:space:]]*#|^[[:space:]]*$' "$STORE" 2>/dev/null | awk -F'\t' -v n="$1" 'NR==n{print (NF>=2?$2:$1); exit}'; }
reset() { rm -f "$STORE"; }

# 1 — a NON-marker prompt (task instruction) is passed through: no store, no output.
reset
OUT="$(run 'now build the settings page and wire the form')"
[ -f "$STORE" ] && no "task instruction must not create a correction store" || ok
[ -z "$OUT" ] && ok || no "task instruction must be silent (got: $OUT)"

# 2 — human-MARKED correction is captured into the overlay store THIS turn (same-turn).
reset
OUT="$(run '@correction: stop over-running adversarial reviews; cap at budget')"
[ "$(active_n)" = "1" ] && ok || no "marked correction should add exactly one active line (got $(active_n))"
printf '%s' "$OUT" | grep -qi 'captured' && ok || no "capture should confirm to the agent's context"

# 3 — the stored line is `<ISO-ts>\t<text>` and the text is EXACT (this is what the
#     injection layer reads back verbatim — no mangling, no leading marker residue).
if grep -qE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]+Z	stop over-running adversarial reviews; cap at budget$' "$STORE"; then ok; else
  no "stored line must be '<ISO-ts>TAB<exact text>' (got: $(cat "$STORE" | grep -v '^#'))"; fi
[ "$(nth_text 1)" = "stop over-running adversarial reviews; cap at budget" ] && ok || no "readback text must equal the correction verbatim"

# 4 — a correction with the marker but NO text is rejected (no empty entry pollutes).
reset
OUT="$(run '@correction:')"
[ "$(active_n)" = "0" ] && ok || no "empty @correction: must not create an entry"
printf '%s' "$OUT" | grep -qi 'needs text' && ok || no "empty correction should explain it needs text"

# 5 — DISTINGUISHES behavioural correction from task instruction by the MARKER, not
#     inference: a prompt that merely CONTAINS the word 'stop' but has no marker is
#     NOT captured (a false positive would pollute the injected context — #105 out-of-scope).
reset
run 'please stop the running server, then now build the reconciliation view' >/dev/null
[ "$(active_n)" = "0" ] && ok || no "un-marked 'stop ...' must NOT be captured (human-marked only)"

# 6 — list: reports active corrections, adds nothing.
reset
run '@correction: keep PRs under 400 lines' >/dev/null
before="$(active_n)"
OUT="$(run '@corrections list')"
printf '%s' "$OUT" | grep -qF 'keep PRs under 400 lines' && ok || no "list must show the active correction"
[ "$(active_n)" = "$before" ] && ok || no "list must not mutate the store"

# 7 — clear all: empties the active store (comments may remain; data lines must be gone).
reset
run '@correction: alpha rule' >/dev/null
run '@correction: beta rule'  >/dev/null
[ "$(active_n)" = "2" ] && ok || no "two captures should yield two active lines (got $(active_n))"
run '@corrections clear' >/dev/null
[ "$(active_n)" = "0" ] && ok || no "clear (all) must empty the store"

# 8 — clear <n>: removes only that one (they must not accumulate forever, granularly).
reset
run '@correction: first correction'  >/dev/null   # #1
run '@correction: second correction' >/dev/null   # #2
run '@correction: third correction'  >/dev/null   # #3
run '@corrections clear 2' >/dev/null
[ "$(active_n)" = "2" ] && ok || no "clear <n> should remove exactly one (got $(active_n))"
if grep -qF 'second correction' "$STORE"; then no "clear 2 should have removed 'second correction'"; else ok; fi
grep -qF 'first correction' "$STORE"  && ok || no "clear 2 must keep 'first correction'"
grep -qF 'third correction' "$STORE"  && ok || no "clear 2 must keep 'third correction'"

# 9 — promote <n>: prints the reviewed-change path and does NOT auto-edit canon.
reset
run '@correction: never merge without a green suite' >/dev/null
OUT="$(run '@corrections promote 1')"
printf '%s' "$OUT" | grep -qi 'REVIEWED change' && ok || no "promote must state it is a reviewed change"
printf '%s' "$OUT" | grep -qi 'will NOT auto-edit' && ok || no "promote must state it does not auto-edit canon"
[ "$(active_n)" = "1" ] && ok || no "promote must not clear/mutate the correction itself"

# 10 — durability across compaction/resume: the store is a plain on-disk file, so a
#      fresh hook invocation (a resumed session) still sees the correction.
reset
run '@correction: survive the compaction' >/dev/null
OUT="$(CC_PROMPT='@corrections list' CORRECTIONS_STORE="$STORE" bash "$HOOK" 2>/dev/null)"  # brand-new process
printf '%s' "$OUT" | grep -qF 'survive the compaction' && ok || no "a correction must survive a fresh (resumed) hook invocation"

# 11 — the JSON stdin extraction path (the real UserPromptSubmit shape): a payload
#      whose .prompt carries the marker is captured; one without it is passed through.
reset
printf '{"prompt":"@correction: from the json path","transcript_path":"/x"}' \
  | CORRECTIONS_STORE="$STORE" bash "$HOOK" >/dev/null 2>&1
grep -qF 'from the json path' "$STORE" 2>/dev/null && ok || no "JSON .prompt marker must be captured"
reset
printf '{"prompt":"just build the thing","transcript_path":"/x"}' \
  | CORRECTIONS_STORE="$STORE" bash "$HOOK" >/dev/null 2>&1
[ -f "$STORE" ] && no "JSON payload with no marker must be passed through (no store)" || ok

# 12 — THE OVERLAY INVARIANT (the #116 failure, guarded): capturing a correction must
#      NEVER modify the committed RULES.digest.md — nor ANY tracked file. The hook writes
#      the gitignored store and nothing else, so no clean-tree preflight collision arises
#      and no snippet carve-out is needed anywhere. Snapshot the real committed digest,
#      capture against a throwaway store, assert byte-identical.
reset
DIGEST_REAL="$REPO/RULES.digest.md"
if [ -f "$DIGEST_REAL" ]; then
  H_BEFORE="$(cksum < "$DIGEST_REAL")"
  run '@correction: this must not touch the committed digest' >/dev/null
  H_AFTER="$(cksum < "$DIGEST_REAL")"
  [ "$H_BEFORE" = "$H_AFTER" ] && ok || no "capture MUST NOT modify the committed RULES.digest.md (the #116 failure)"
else
  no "test setup: committed RULES.digest.md not found at $DIGEST_REAL"
fi

# 13 — many corrections accumulate cleanly in list order (oldest→newest); no ceiling,
#      no truncation, no digest ≤80-line interaction (the overlay lives outside the digest).
reset
for i in 1 2 3 4 5 6 7 8 9 10; do run "@correction: correction number $i" >/dev/null; done
[ "$(active_n)" = "10" ] && ok || no "ten captures should yield ten active lines (got $(active_n))"
[ "$(nth_text 1)" = "correction number 1" ] && [ "$(nth_text 10)" = "correction number 10" ] && ok \
  || no "corrections must be stored oldest→newest in list order"

# 14 — fork-safety: the hook depends on NOTHING (no generator, no route data). With a
#      bogus ROUTE_TABLE / DOCTRINE_FILE in the environment it STILL captures and exits 0.
reset
CC_PROMPT='@correction: fork-safe capture' CORRECTIONS_STORE="$STORE" \
  ROUTE_TABLE="/no/such/route.tsv" DOCTRINE_FILE="/no/such/doctrine.md" bash "$HOOK" >/dev/null 2>&1; got=$?
[ "$got" -eq 0 ] && ok || no "capture must exit 0 regardless of digest-source env (got $got)"
grep -qF 'fork-safe capture' "$STORE" 2>/dev/null && ok || no "correction must be stored even in a source-less fork"

# 15 — LAST-RESORT sed extractor (jq AND python all absent — the minimal-container
#      fork case) must extract .prompt NON-GREEDILY. The real UserPromptSubmit shape
#      is {"prompt":"...","transcript_path":"..."}: a greedy `\(.*\)` would swallow the
#      trailing keys into the stored correction and inject that pollution into every
#      downstream sub-agent. Force the sed branch by running with a curated PATH that
#      contains the coreutils the hook needs but NOT jq/python*, then assert the stored
#      text is clean. Mutation-proof: fails with the old greedy `\(.*\)`, passes with
#      the non-greedy `\([^"]*\)`.
#
#      THE MASK IS BUILT FROM `#!/bin/sh` EXEC-WRAPPERS, NEVER `ln -s` (OBS-126,
#      Windows/Git Bash). The rule, the reasoning, and the probe that enforces it all
#      live in lib-mask.sh — read RULE 1 and RULE 2 there rather than restating them.
MASK_TOOLS="bash sh sed grep awk date mktemp mv cp cat tr dirname mkdir head wc rm cut sort uniq comm shasum sha256sum cksum env"
MASK="$TMP/maskbin"
mask_build "$MASK" $MASK_TOOLS && ok || no "sed-branch setup: mask_build failed — its non-zero status must not be discarded, or a half-built mask feeds a vacuous case (OBS-126)"

# sanity A — the fixture is REAL: non-empty, built the portable way (#!/bin/sh
# exec-wrappers, never `ln -s`), and every entry actually RUNS. One call, so the
# regression case below pins this exact decision in the opposite direction.
mask_absent_note "sed-branch"
mask_bad="$(mask_problems "$MASK" "$MASK")"
[ -z "$mask_bad" ] && ok || no "sed-branch setup: the mask fixture is not usable:$mask_bad — the case cannot drive the hook at all (OBS-126)"
# sanity C — the mask really hides jq + every python name (else the case proves
# nothing). Both instruments, because the hook's own predicate is `command -v`: a
# name must neither RUN nor RESOLVE under the mask.
mask_visible=""
for tool in jq python3 python py; do
  mask_runs "$MASK" "$tool" && mask_visible="$mask_visible $tool(runs)"
  [ -z "$( PATH="$MASK"; hash -r 2>/dev/null; command -v "$tool" 2>/dev/null )" ] \
    || mask_visible="$mask_visible $tool(resolves)"
done
[ -z "$mask_visible" ] && ok || no "sed-branch setup: still visible under the masked PATH:$mask_visible — case is inconclusive"
reset
printf '%s' '{"prompt":"@correction: masked sed path","transcript_path":"/tmp/x.jsonl"}' \
  | PATH="$MASK" CORRECTIONS_STORE="$STORE" bash "$HOOK" >/dev/null 2>&1
STORED="$(grep -vE '^[[:space:]]*#|^[[:space:]]*$' "$STORE" 2>/dev/null | cut -f2-)"
[ "$STORED" = "masked sed path" ] && ok || no "sed-branch: stored text must be the clean correction, got: [$STORED]"
if printf '%s' "$STORED" | grep -q 'transcript_path'; then no "sed-branch: greedy extractor leaked trailing JSON keys into the stored correction"; else ok; fi

# 15a — REGRESSION for the GUARD ITSELF (OBS-126). A mask directory can be populated
#       and still resolve nothing — that is exactly what Git Bash produced, and case
#       15's ORIGINAL guard scored it "masked, proceed". These cases pin the guard's
#       DECISION, not just the helper's return value, so reverting sanity A to the old
#       `if <probe>; then inconclusive; else ok` polarity turns them red.
#
#       Modelled WITHOUT symlinks — a present, non-executable, non-`#!` file — so the
#       fixture is portable to the very platform it defends: an entry with no `#!` and
#       no `MZ` header is non-executable under Cygwin's `noacl` sniff too, which is the
#       one platform where this file also warns that `chmod` may be inert.
UNUSABLE="$TMP/unusable-mask"; mkdir -p "$UNUSABLE"
printf 'not an executable\n' > "$UNUSABLE/sed"; chmod 0644 "$UNUSABLE/sed" 2>/dev/null || true
[ -f "$UNUSABLE/sed" ] && ok || no "guard regression: fixture entry was not created"
# POSITIVE CONTROL, first: the guard must say OK for the real mask. Without it every
# assertion below passes vacuously if `mask_runs`/`mask_problems` were renamed or
# gutted — the shell's own 127 would read as "the probe says unusable", which is the
# fail-open shape (OBS-122) this change exists to remove. Verified: neutering the
# probe turns this red.
mask_runs "$MASK" sed && ok || no "guard regression: the probe must report the REAL mask as runnable — a probe that answers 'unusable' for everything proves nothing"
# THE SAME CALL sanity A makes, over the Git-Bash-shaped fixture, must complain.
# This pins the guard's DECISION, not merely the helper's return value: reverting
# sanity A's polarity, or gutting mask_problems, turns this case red by name.
[ -n "$(mask_problems "$UNUSABLE" "$UNUSABLE")" ] && ok || no "guard regression: a populated-but-UNRUNNABLE mask must be reported as a problem — case 15's setup would otherwise score this fixture masked-and-ready, then fail opaquely (OBS-126)"
# and an EMPTY mask dir — what Git Bash leaves when `ln -s` is refused outright — must
# also be a problem, not a silent pass. An empty mask masks nothing.
EMPTYMASK="$TMP/empty-mask"; mkdir -p "$EMPTYMASK"
[ -n "$(mask_problems "$EMPTYMASK" "$EMPTYMASK")" ] && ok || no "guard regression: an EMPTY mask directory must be reported as a problem (OBS-126)"
# BOTH instruments on the same fixture, since RULE 2's rationale rests on the contrast:
# the truthful one first — executing it says it cannot run …
mask_runs "$UNUSABLE" sed && no "guard regression: the execution probe must report the non-executable entry as unrunnable" || ok
# … and the instrument that LIES about it stays documented: `command -v` names the very
# entry that cannot execute. If that ever stops being true, mask_runs's rationale —
# and the canon bullet quoting it — need rewriting, so pin it.
[ -n "$( PATH="$UNUSABLE"; hash -r 2>/dev/null; command -v sed 2>/dev/null )" ] && ok \
  || no "guard regression: expected \`command -v\` to (mis)report the non-executable entry — if it no longer does, mask_runs's rationale needs rewriting"

# 15b — EVERY ARM of mask_problems has a failing-direction fixture. Round 2 of the
#       adversarial review found that 15a's negative fixture (a plain non-`#!` file)
#       is always decided by the STATIC shape arm, so the two arms that carry the
#       actual portability claim were never the deciding branch: deleting either left
#       the suite green. A guard whose branches are unpinned is the same silence this
#       whole change exists to remove, one level in.
#
#       (a) RULE 1's symlink arm — a REAL symlink mask, exactly what `ln -s` builds.
#           On macOS/Linux these links RESOLVE and RUN, so only the shape check can
#           reject them; this is the pin that makes the canon sentence "an `ln -s`
#           revert goes red where CI runs" true rather than aspirational.
SYMMASK="$TMP/symlink-mask"; mkdir -p "$SYMMASK"
# The link must point at a REAL WRAPPER, not at `command -v sed`. A link to a binary is
# already caught by the `#!` shape test, so the `-L` predicate — which IS the "never
# `ln -s`" prohibition — was never the deciding branch and could be deleted with the
# suite fully green (round 6: the same arm-conflation round 2 found, one sub-predicate
# down). Pointing at a wrapper makes `-L` the ONLY thing that can reject it.
mask_tool "$SYMMASK" _realwrapper "$(command -v sed)"
ln -sf "$SYMMASK/_realwrapper" "$SYMMASK/sed" 2>/dev/null || true
if [ -L "$SYMMASK/sed" ]; then
  [ "$(head -c 2 "$SYMMASK/sed")" = '#!' ] && ok || no "RULE 1 pin: the symlink fixture must resolve to a WRAPPER, or the shape arm decides it and -L stays unpinned"
  case "$(mask_problems "$SYMMASK" "$SYMMASK")" in
    *sed\(not-a-wrapper\)*) ok ;;
    *) no "RULE 1 unpinned: a SYMLINK must be rejected even when it resolves to a valid wrapper and RUNS — that predicate is the \`never ln -s\` prohibition itself (OBS-126)" ;;
  esac
  mask_runs "$SYMMASK" sed && ok || no "RULE 1 pin: the symlink fixture must still RUN — the point is that a mask can work locally and be forbidden anyway"
else
  # COUNT-STABLE skip. check-manual-stats.ts pins the manual's hook-test number to
  # `passed + failed` off the summary line, so a skip that shrinks the tally makes that
  # claim platform-dependent — on Git Bash, the platform this rule defends (round 6).
  # Count-stable AND evidence-backed: prove the filesystem really refuses symlinks
  # rather than passing on assumption. If it refuses them, a symlink-built mask cannot
  # exist here either, so RULE 1's `-L` hazard is genuinely unreachable — that is why
  # these count as passes. A vacuous `ok` on Git Bash, the platform this rule defends,
  # would be the very shape this change removes.
  echo "note: this filesystem refused a symlink — RULE 1 -L hazard is unreachable here (counted, precondition asserted)"
  ln -sf "$TMP" "$TMP/_symprobe" 2>/dev/null || true
  [ -L "$TMP/_symprobe" ] && no "RULE 1 -L pin took the unreachable branch, but this filesystem CAN make symlinks — the fixture failed for another reason and the pin is silently vacuous" || ok
  ok; ok
fi

#       (c) RULE 1's OTHER prohibition — never `cp`. A copied binary is runnable and is
#           not a symlink, so ONLY the `#!` shape test rejects it. Unconditional, unlike
#           the symlink fixture above: on Git Bash without symlink permission that one
#           self-skips, which would leave the shape arm unpinned on the exact platform
#           this rule defends. (`cp` is forbidden for its own reason: a copied macOS SIP
#           binary loses its signature and is killed, exit 137.)
CPMASK="$TMP/cp-mask"; mkdir -p "$CPMASK"
# Build the "copied binary" from bytes WE control instead of copying `command -v sed`:
# on a host where sed is itself a shim SCRIPT (Nix profiles, asdf, some toolboxes) the
# copy starts with `#!`, mask_problems correctly returns empty, and this case fires a
# spurious FAIL blaming the wrong thing (round 6). A leading \177ELF is a binary by any
# reading, and it is exactly what the `#!` test exists to reject.
printf '\177ELF not-a-script\n' > "$CPMASK/sed"; chmod +x "$CPMASK/sed" 2>/dev/null || true
# AFFIRM the fixture, do not merely fail to disconfirm it: on a missing file `head`
# errors and `"" != '#!'` is TRUE, so the negative form passes vacuously and the next
# assertion then blames the LIBRARY for a fixture that was never written. Assert the
# byte it is built to have. (RULE 2, applied to this file's own fixtures.)
[ -s "$CPMASK/sed" ] && [ "$(head -c 1 "$CPMASK/sed")" = "$(printf '\177')" ] && ok \
  || no "RULE 1 pin (cp half): the fixture must exist and start with \177 (a binary), or it tests nothing"
case "$(mask_problems "$CPMASK" "$CPMASK")" in
  *sed\(not-a-wrapper\)*) ok ;;
  *) no "RULE 1 unpinned (cp half): a mask built by COPYING binaries must be rejected as not-a-wrapper — it is not a symlink, so only the \`#!\` shape test can catch it" ;;
esac

#       (e) mask_tool REPLACES an entry, never writes THROUGH it. A bare `>` follows an
#           existing symlink and truncates its TARGET — a real system binary — which the
#           `ln -sf` form this helper replaced could not do. Unreachable in this suite
#           (every mask dir is a fresh mktemp), which is exactly why it needs a fixture:
#           lib-mask.sh is vended to forks, and an unasserted hazard in a shared helper
#           is the same silence as an unasserted guard.
WTMASK="$TMP/writethrough-mask"; mkdir -p "$WTMASK/real"
printf 'SENTINEL\n' > "$WTMASK/real/victim"
ln -sf "$WTMASK/real/victim" "$WTMASK/sed" 2>/dev/null || true
if [ -L "$WTMASK/sed" ]; then
  mask_tool "$WTMASK" sed "$(command -v sed)"
  [ "$(cat "$WTMASK/real/victim")" = "SENTINEL" ] && ok || no "mask_tool wrote THROUGH a symlink and truncated its target — it must rm -f the entry first (lib-mask.sh, OBS-126)"
  [ ! -L "$WTMASK/sed" ] && ok || no "mask_tool must REPLACE a symlink entry with a real wrapper file"
else
  echo "note: this filesystem refused a symlink — write-through hazard is unreachable here (counted, precondition asserted)"
  # Probe INLINE, exactly as (a) does. Reading (a)'s probe made this guard vacuous in
  # precisely the divergent case it exists to catch: symlinks work, so (a) took its
  # `if` branch and never created the probe, while (e)'s own `ln -sf` failed for an
  # unrelated reason — `[ -L ]` false, pin silently `ok`. A guard must not depend on a
  # side effect of a branch that, in the scenario it guards against, was not taken.
  ln -sf "$TMP" "$TMP/_symprobe_e" 2>/dev/null || true
  [ -L "$TMP/_symprobe_e" ] && no "mask_tool write-through pin took the unreachable branch, but this filesystem CAN make symlinks — the fixture failed for another reason and the pin is silently vacuous" || ok
  ok
fi
#       (f) mask_tool must QUOTE the target so the wrapper execs the path it was given.
#           A target holding `$`, a backtick, a backslash or a quote is re-expanded when
#           the wrapper RUNS if it was written inside double quotes — exec'ing the wrong
#           path, or failing. Not reachable via `command -v` on coreutils; asserted
#           because lib-mask.sh is vended to forks, which is §(e)'s rationale exactly.
QDIR="$TMP/q\$dir \`x\` 'y' \\z"
mkdir -p "$QDIR" 2>/dev/null || true
if [ -d "$QDIR" ]; then
  printf '#!/bin/sh\nprintf QUOTED-TARGET-RAN\n' > "$QDIR/tool"; chmod +x "$QDIR/tool" 2>/dev/null || true
  QMASK="$TMP/quote-mask"; mkdir -p "$QMASK"
  mask_tool "$QMASK" qtool "$QDIR/tool"
  [ "$( PATH="$QMASK"; hash -r 2>/dev/null; qtool 2>/dev/null )" = "QUOTED-TARGET-RAN" ] && ok \
    || no "mask_tool must quote the target: a wrapper for a path containing \$ \` \\ or a quote did not exec it (lib-mask.sh, OBS-126)"
  mask_runs "$QMASK" qtool && ok || no "mask_tool quoting: the wrapper for a hostile target path must still be runnable"
else
  echo "note: this filesystem refused a hostile directory name — quoting hazard is unreachable here (counted, precondition asserted)"
  mkdir -p "$TMP/_plaindir" 2>/dev/null || true
  [ -d "$TMP/_plaindir" ] && ok || no "quoting pin took the unreachable branch, but mkdir works here — the hostile-name fixture failed for another reason"
  ok
fi
#       (b) RULE 2's execution arm — a WELL-FORMED `#!/bin/sh` wrapper whose exec
#           target does not exist. It passes every static check and can only be caught
#           by running it. This is the Git-Bash shape in its purest form.
DEADEXEC="$TMP/deadexec-mask"; mkdir -p "$DEADEXEC"
mask_tool "$DEADEXEC" sed "$TMP/no-such-tool/sed"
[ "$(head -c 2 "$DEADEXEC/sed")" = '#!' ] && ok || no "RULE 2 pin: fixture must be a well-formed wrapper, or it tests the shape arm instead"
case "$(mask_problems "$DEADEXEC" "$DEADEXEC")" in
  *sed\(cannot-run\)*) ok ;;
  *) no "RULE 2 unpinned: a well-formed wrapper whose target does not exist must be reported as cannot-run — deleting the execution check would otherwise leave the suite green (OBS-126)" ;;
esac

#       (d) mask_runs's SECOND probe. A tool whose own `--version` handling exits 127
#           (a strict POSIX `env` treats `--version` as the utility to run) must still
#           be called runnable — that is why 126/127 from probe one is inconclusive
#           rather than a verdict. Nothing else exercises this branch; delete the
#           fallback and both suites stay green on every platform CI runs.
ENVSHAPE="$TMP/envshape-mask"; mkdir -p "$ENVSHAPE"
printf '#!/bin/sh\ncase "$1" in --version) exit 127 ;; esac\nexit 0\n' > "$ENVSHAPE/faketool"
chmod +x "$ENVSHAPE/faketool" 2>/dev/null || true
mask_runs "$ENVSHAPE" faketool && ok || no "mask_runs fallback unpinned: a tool that exits 127 from its OWN \`--version\` must still count as runnable (the POSIX \`env\` shape) — otherwise the guard fails a healthy fixture"
#           and the fallback must not whitewash a genuinely absent tool: both probes
#           127 is still unrunnable.
mask_runs "$ENVSHAPE" nosuchtool && no "mask_runs fallback: an absent tool must stay unrunnable after BOTH probes" || ok

#       (g) SHADOWING — the probe must report on the MASK ENTRY, never on a same-named
#           shell builtin or function that would answer first. Over an EMPTY mask both
#           must come back unrunnable: a `printf` that "runs" certifies a mask holding
#           no such entry, which is the fail-open the guard exists to prevent, and it is
#           reachable straight from the shipped API (`mask_requires … printf`). These
#           are the names a fork's tool list plausibly carries — run.sh drops `printf`
#           from its own lists precisely because it is a builtin.
for _b in printf echo test pwd true; do
  mask_runs "$EMPTYMASK" "$_b" \
    && no "shadowing: builtin \`$_b\` answered for an ABSENT mask entry — mask_runs must \`enable -n\` it, or the guard certifies a mask that contains nothing (lib-mask.sh RULE 2)" \
    || ok
done
#           and the function half, which `command` suppresses — so no `unset -f` line
#           ships: unassertable belt-and-braces is what this whole change is against.
sed() { return 0; }
mask_runs "$EMPTYMASK" sed \
  && no "shadowing: a shell FUNCTION answered for an absent mask entry — mask_runs must invoke through \`command\`" \
  || ok
unset -f sed

#       (h) MASK_ABSENT / mask_absent_note are shipped API and were untested in BOTH
#           directions — either could be gutted with the suites green. A requested name
#           the host has no path for (a builtin) must be recorded and reported; a
#           healthy build must stay silent, or the note becomes noise nobody reads.
ABSMASK="$TMP/absent-mask"
mask_build "$ABSMASK" sed printf
case " $MASK_ABSENT " in *" printf "*) ok ;; *) no "MASK_ABSENT must record a requested name the host has no path for (printf is a builtin) — got: [$MASK_ABSENT]" ;; esac
case " $MASK_ABSENT " in *" sed "*) no "MASK_ABSENT must NOT record a tool that WAS wrapped (sed) — got: [$MASK_ABSENT]" ;; *) ok ;; esac
[ -n "$(mask_absent_note abs-test)" ] && ok || no "mask_absent_note must REPORT a non-empty MASK_ABSENT — a silent note is the silence it exists to remove"
mask_build "$ABSMASK" sed
[ -z "$(mask_absent_note abs-test)" ] && ok || no "mask_absent_note must stay SILENT when nothing was absent, or it is noise"

#       (i) THE GUARDS MUST WORK IN THIS SUITE'S IDIOM TOO. mask_guard/mask_requires/
#           mask_forbids mutate $PASS/$FAIL — run.sh's counters, not this file's
#           `pass`/`fail`. The `${FAIL:-0}` default keeps `set -u` from aborting, but a
#           default ALONE is fail-open: the FAIL line prints, a brand-new global absorbs
#           the count, and the suite exits 0 over a broken mask. So they also return a
#           STATUS, and THIS suite — the one with the other idiom — is where that has to
#           be proven. Asserted here in both directions, from `no`/`ok`, never counters.
mask_guard "$DEADEXEC" "$DEADEXEC" "idiom-test" >/dev/null 2>&1 \
  && no "guard status: mask_guard must RETURN non-zero on a broken mask — a caller whose counters are not named PASS/FAIL has only the status to branch on (lib-mask.sh, OBS-126)" \
  || ok
mask_guard "$MASK" "$MASK" "idiom-test" >/dev/null 2>&1 && ok \
  || no "guard status: mask_guard must RETURN zero on a good mask"
mask_requires "$MASK" "idiom-test" jq >/dev/null 2>&1 \
  && no "guard status: mask_requires must RETURN non-zero when a depended-on tool is absent" || ok
mask_requires "$MASK" "idiom-test" sed >/dev/null 2>&1 && ok \
  || no "guard status: mask_requires must RETURN zero when it is present"
mask_forbids "$MASK" "idiom-test" sed >/dev/null 2>&1 \
  && no "guard status: mask_forbids must RETURN non-zero when a forbidden tool is present" || ok
mask_forbids "$MASK" "idiom-test" jq >/dev/null 2>&1 && ok \
  || no "guard status: mask_forbids must RETURN zero when it is absent"

# 16 — CASE-INSENSITIVE marker (chat/mobile auto-capitalizes the first letter):
#      `@Correction:` is captured with the marker STRIPPED and the text kept in its
#      ORIGINAL case (no marker residue leaking into the injected context — the
#      "worse than a miss" outcome the header warns against); and the capitalized
#      management verbs `@Corrections list` / `clear` actually list / clear.
reset
run '@Correction: Keep The Original Case' >/dev/null
[ "$(active_n)" = "1" ] && ok || no "capitalized @Correction: must be captured (got $(active_n))"
[ "$(nth_text 1)" = "Keep The Original Case" ] && ok || no "capitalized marker must be STRIPPED and text kept verbatim (got: [$(nth_text 1)])"
OUT="$(run '@Corrections list')"
printf '%s' "$OUT" | grep -qF 'Keep The Original Case' && ok || no "@Corrections list (capitalized verb line) must list"
run '@Corrections clear' >/dev/null
[ "$(active_n)" = "0" ] && ok || no "@Corrections clear (capitalized) must clear, not silently no-op"

# 17 — clear <n> BOUNDS / out-of-range rejection (the off-by-one guard): clear 0 and
#      clear <total+1> must reject with "no correction #" and mutate nothing. Guards a
#      `-gt`→`-ge` weakening or a dropped bound that would delete a valid/last entry.
reset
run '@correction: only one' >/dev/null
run '@correction: two of two' >/dev/null
OUT="$(run '@corrections clear 3')"   # total is 2 → out of range
[ "$(active_n)" = "2" ] && ok || no "clear <total+1> must not delete anything (got $(active_n))"
printf '%s' "$OUT" | grep -qi 'no correction #' && ok || no "clear <total+1> must report 'no correction #'"
OUT="$(run '@corrections clear 0')"   # below range
[ "$(active_n)" = "2" ] && ok || no "clear 0 must not delete anything (got $(active_n))"
printf '%s' "$OUT" | grep -qi 'no correction #' && ok || no "clear 0 must report 'no correction #'"

# 18 — the empty/absent-store branches: list and clear against NO store are graceful.
reset
OUT="$(run '@corrections list')"
printf '%s' "$OUT" | grep -qi 'no active corrections' && ok || no "list on an absent store must say 'no active corrections'"
[ -f "$STORE" ] && no "list must not create the store" || ok
OUT="$(run '@corrections clear')"
printf '%s' "$OUT" | grep -qi 'no active corrections' && ok || no "clear on an absent store must be graceful"

# 19 — embedded-tab text is reconstructed by the HOOK'S reader preserving fields 2..NF
#      (matching JS t.slice(1).join('\t')), not truncated at the first tab. Asserted via
#      the hook's own `@corrections list` output (do_list), not the test's local helper.
reset
run "$(printf '@correction: alpha\tbeta gamma')" >/dev/null
OUT="$(run '@corrections list')"
printf '%s' "$OUT" | grep -qF "$(printf 'alpha\tbeta gamma')" && ok \
  || no "embedded tab must survive the hook's list readback (got: $OUT)"

# 20 — CANONICAL STORE LOCATION (the RA-07 unification, the scoped-snippet-validation
#      fix): with NO $CORRECTIONS_STORE override, the hook writes the store to the repo's
#      MAIN working tree (dirname(git-common-dir)) even when invoked FROM A LINKED
#      worktree — so every reader (review-adversarial.js, the spawn/orchestrate snippets),
#      which resolves the same `dirname(git-common-dir)` from ITS worktree, finds the file
#      the hook wrote. A per-checkout store would sit where a lane/orchestrator worktree
#      could not locate it. Requires git worktree support; skipped (never failed) without it.
GITOK=""; command -v git >/dev/null 2>&1 && git --version >/dev/null 2>&1 && GITOK=1
if [ -n "$GITOK" ]; then
  RR="$TMP/uni"; MAIN="$RR/main"; LINK="$RR/linked"
  mkdir -p "$MAIN/.claude/hooks"
  cp "$HOOK" "$MAIN/.claude/hooks/capture-correction.sh"
  # core.excludesFile isolation: a developer whose GLOBAL gitignore contains
  # `.claude/` (a common entry) makes this plain `git add` refuse the path, so
  # the commit and the worktree never happen and case 20 fails as a "setup"
  # error that looks like a real defect. Ambient machine config must not decide
  # whether a test runs. An EMPTY FILE, not /dev/null: Git for Windows maps
  # /dev/null to `nul` and refuses it ("cannot use nul as an exclude file").
  : > "$RR/empty-excludes"
  ( cd "$MAIN" \
    && git init -q \
    && git config core.excludesFile "$RR/empty-excludes" \
    && git -c user.email=t@t -c user.name=t add .claude/hooks/capture-correction.sh \
    && git -c user.email=t@t -c user.name=t commit -q -m init \
    && git worktree add -q "$LINK" >/dev/null 2>&1 ) >/dev/null 2>&1
  if [ -x "$LINK/.claude/hooks/capture-correction.sh" ] || [ -r "$LINK/.claude/hooks/capture-correction.sh" ]; then
    # Invoke the LINKED worktree's copy (mimics $CLAUDE_PROJECT_DIR = the linked session
    # checkout), from inside the linked worktree, with NO store override.
    ( cd "$LINK" && CC_PROMPT='@correction: unify to the main worktree' \
        bash "$LINK/.claude/hooks/capture-correction.sh" >/dev/null 2>&1 )
    if grep -qF 'unify to the main worktree' "$MAIN/.claude/active-corrections" 2>/dev/null; then ok; else
      no "hook invoked from a linked worktree must write the store to the MAIN worktree"; fi
    [ -e "$LINK/.claude/active-corrections" ] \
      && no "hook must NOT write the store into the linked (lane) worktree" || ok
  else
    no "unification test setup: git worktree add did not produce the linked hook copy"
  fi
else
  echo "note: no git — canonical-store-location unification case (20) skipped"
fi

# 21 — REFERENCE-FORK model (the codex's real deployment, per Charlie): the hook SCRIPT
#      lives in the lettuce-codex CLONE while the session is the CONSUMING project. The
#      store must land in the PROJECT (the session cwd's repo), which is where the readers
#      (review-adversarial.js, the snippets — all resolving git-common-dir from the
#      project session) look — NOT in the clone where the script file sits. Proven by
#      running repoA's hook copy with cwd inside a DIFFERENT repoB and asserting the store
#      lands in repoB. This is why the resolution is cwd-based, not `-C "$SCRIPT_DIR"`.
if [ -n "$GITOK" ]; then
  RA="$TMP/forkA"; RB="$TMP/forkB"      # A = the "lettuce clone" (holds the hook); B = the "project"
  mkdir -p "$RA/.claude/hooks" "$RB/.claude"
  cp "$HOOK" "$RA/.claude/hooks/capture-correction.sh"
  ( cd "$RA" && git init -q && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init ) >/dev/null 2>&1
  ( cd "$RB" && git init -q && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init ) >/dev/null 2>&1
  # Invoke repoA's hook (SCRIPT_DIR is in A) from INSIDE repoB (cwd = B), no store override.
  ( cd "$RB" && CC_PROMPT='@correction: land in the project, not the clone' \
      bash "$RA/.claude/hooks/capture-correction.sh" >/dev/null 2>&1 )
  grep -qF 'land in the project, not the clone' "$RB/.claude/active-corrections" 2>/dev/null && ok \
    || no "reference-fork: store must land in the SESSION project (cwd's repo), not the hook's clone"
  [ -e "$RA/.claude/active-corrections" ] \
    && no "reference-fork: store must NOT land in the clone that holds the hook script" || ok
else
  echo "note: no git — reference-fork canonical-store case (21) skipped"
fi

echo "capture-correction: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
