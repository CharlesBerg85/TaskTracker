#!/usr/bin/env bash
# Mutation battery for LCX 1.9h (#477 / #555): close-out reads its own inputs with
# code, and route-from-diff.sh neither hangs nor forks per rule. Each mutant reverts
# ONE decision; the suite named beside it must go RED. An ALIVE line is a decision
# no case pins. LCX 1.9r (#597, #602, #592) adds the drain, the v2 envelope and its
# budget, the CARRIED grammar's two copies, the id high-water and no-PR prep.
# The queue's ids in the bundle (args.carry optional, LMZ 12.0 on #597) add four.
#
# NOT MUTATED, and why (1.9r): close-out.js's probe-arm queue lock
# (closeoutLockedAppend). It runs only where `require` exists, which no suite here
# drives for post's QUEUE step; the helper's lock, which every production writer
# takes, is mutated below. #671 (LCX 2.0d) lifts the function into node from the e2e,
# so its allocate-under-the-lock contract IS mutated (locked-append-builds-from-stale-read);
# the post caller that wires it in still is not.
#
# MUTANTS RUN AGAINST COPIES, NEVER THE LIVE FILES (#491, OBS-195). Each mutation is
# applied to a fresh copy of the WHOLE .claude/hooks and .claude/workflows
# directories (a partial copy runs degraded: guard-copies-run-degraded), and the
# suite runs from that copy. The anchors live in THIS file, written with the file
# tool rather than typed through a shell, because a shell eats backslashes
# (bash-tool-eats-backslashes) and a mutant identical to its original tests nothing:
# every mutant is checked to DIFFER from the original and to still parse.
#
# Suites: e2e  = closeout-no-require.e2e.cjs (the production arm, end to end)
#         inp  = closeout-inputs.test.sh   (the real helper, a git fixture, a stub gh)
#         rfd  = route-from-diff.test.sh with RFD_SECTION=555 (the #555 block)
#
# NOT MUTATED, and why: the `--stdin` refusal of a TERMINAL stdin. No suite here can
# hand the router a tty without a pty helper this repo does not ship; the silent-
# open-pipe case pins the read timeout, which is the failure #555 actually saw.
set -u
# Git Bash rewrites path-looking ENV values on the way to a native program, and an
# anchor such as `s=${s//\\/…}` looks like one: node then sees a different string
# and the mutant MISSES (found on this battery's first Windows run). So the anchors
# travel as env values with conversion OFF for that one call, and the file path as
# an argument, where the conversion is what makes `/tmp/…` reachable to node.
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)" || exit 1
SP=$(mktemp -d)
trap 'rm -rf "$SP"' EXIT
trap 'exit 130' INT TERM HUP
dead=0; alive=0; missed=0

fresh_copy() {
  rm -rf "$SP/.claude"; mkdir -p "$SP/.claude"
  cp -r .claude/hooks "$SP/.claude/hooks"; cp -r .claude/workflows "$SP/.claude/workflows"
}
# run_suite <suite> -> its failure count, or empty for NO RESULT (OBS-301)
run_suite() {
  case "$1" in
    e2e) node "$SP/.claude/hooks/tests/closeout-no-require.e2e.cjs" "$SP/.claude/workflows/close-out.js" 2>&1 \
           | awk '/^(FAIL|THREW)/{f++} /^PASS /{p++} END{ if (p+f>0) print f+0 }' ;;
    inp) bash "$SP/.claude/hooks/tests/closeout-inputs.test.sh" 2>&1 \
           | sed -nE 's/^closeout-inputs: [0-9]+ passed, ([0-9]+) failed$/\1/p' | tail -1 ;;
    rfd) RFD_SECTION=555 bash "$SP/.claude/hooks/tests/route-from-diff.test.sh" 2>&1 \
           | sed -nE 's/^route-from-diff: [0-9]+ passed, ([0-9]+) failed$/\1/p' | tail -1 ;;
  esac
}

for s in e2e inp rfd; do
  fresh_copy
  base=$(run_suite "$s")
  if [ "$base" != 0 ]; then
    echo "FAIL: suite $s is not GREEN on an unmutated copy (failures: ${base:-no result}) — the battery certifies nothing"
    exit 1
  fi
done

mut() { # mut <suite> <file under .claude> <name> <old> <new> — <old> must occur exactly once
  local suite="$1" file="$2" name="$3" f
  fresh_copy
  OLD="$4" NEW="$5" MSYS2_ENV_CONV_EXCL='*' node -e '
    const fs=require("fs");
    const dst=process.argv[1];
    const s=fs.readFileSync(dst,"utf8");
    const n=s.split(process.env.OLD).length-1;
    if(n!==1){process.exit(3);}
    const out=s.split(process.env.OLD).join(process.env.NEW);
    if(out===s){process.exit(4);}
    fs.writeFileSync(dst,out);
  ' "$SP/.claude/$file"
  if [ $? -ne 0 ]; then
    echo "  MISS  $name  (anchor matched 0 or >1 times, or the mutant equals the original)"; missed=$((missed+1)); return
  fi
  if cmp -s ".claude/$file" "$SP/.claude/$file"; then
    echo "  MISS  $name  (the mutant file is byte-identical to the original)"; missed=$((missed+1)); return
  fi
  case "$file" in
    *.sh) bash -n "$SP/.claude/$file" 2>/dev/null ;;
    *.js) node -e 'const s=require("fs").readFileSync(process.argv[1],"utf8").replace(/^export const meta/m,"const meta");new Function("return (async function(){"+s+"})")' "$SP/.claude/$file" 2>/dev/null ;;
  esac
  if [ $? -ne 0 ]; then echo "  MISS  $name  (the mutant does not parse — it would test nothing)"; missed=$((missed+1)); return; fi
  f=$(run_suite "$suite")
  if [ -z "$f" ]; then echo "  NO RESULT $name  — the $suite suite printed no tally"; missed=$((missed+1))
  elif [ "$f" -gt 0 ]; then echo "  KILLED $name  ($suite: $f failing)"; dead=$((dead+1))
  else echo "  ALIVE $name  ($suite stayed green)"; alive=$((alive+1)); fi
}

W=workflows/close-out.js
H=hooks/closeout-inputs.sh
R=hooks/route-from-diff.sh

echo "close-out.js — the bundle and the carry are checked by hash"
mut e2e $W bundle-hash-unchecked \
  'if (closeoutUtf8Len(json) !== Number(m[2]) || closeoutSha256(json) !== m[1]) {' 'if (false) {'
mut e2e $W bundle-not-bound-to-run \
  '} else if (d.noPr === true || d.pr !== want.pr) {' '} else if (false) {'
mut e2e $W nopr-bundle-base-unbound \
  'if (d.base !== want.base) return' 'if (false) return'
mut e2e $W budget-error-ignored \
  "if (typeof errs.budget === 'string') return" 'if (false) return'
mut e2e $W v1-window-closed \
  "} else if (ver && ver[1] === '1') {" "} else if (false) {"
mut e2e $W carry-arg-hash-unchecked \
  'if (sha !== c.sha256.toLowerCase()) {' 'if (false) {'
mut e2e $W carry-arg-not-matched-to-disk \
  "if (ca.sha256 !== String(fact.sha256 || '').toLowerCase()) {" 'if (false) {'
mut e2e $W carry-needs-arg-dropped \
  'if (!ca.supplied || ca.absent) {' 'if (false) {'
mut e2e $W sha256-constant-broken \
  '0x428a2f98, 0x71374491' '0x428a2f99, 0x71374491'

echo "close-out.js — the PR: body verdict, named derivation failure"
mut e2e $W body-verdict-ignored \
  "comments: lines(d.commentLines).concat(lines(d.bodyLines)).join('\n')," "comments: lines(d.commentLines).join('\n'),"
mut e2e $W router-error-not-named \
  "const required = err ? \`derivation failed: \${err}\` : 'undetermined'" "const required = 'undetermined'"
mut e2e $W finding-claims-requirement \
  '? [/^derivation failed: |^undetermined$/.test(reviewGate.required)' '? [false'

echo "close-out.js — HANDOFF by delta or path, never inline"
mut e2e $W inline-handoff-accepted \
  'if (o.handoff !== undefined) {' 'if (false) {'
mut e2e $W handoff-path-unchecked \
  'return h.sourceRawSha256 && h.sourceRawSha256 === h.rawSha256' 'return !!h.sourceRawSha256'
mut e2e $W handoff-delta-unchecked \
  'return h.tailSha256 === want' 'return true'

echo "close-out.js — none versus filed elsewhere; step 7 once"
mut e2e $W filed-elsewhere-claims-none \
  'return `Close-out: decisions and observations filed elsewhere — decisions: ${fe(d) || '"'"'none'"'"'}; observations: ${fe(ob) || '"'"'none'"'"'}`' \
  "return 'Close-out: no decisions or observations'"
mut e2e $W filed-line-not-accepted \
  "CLOSEOUT_NONE_LINE.test(body || '') || CLOSEOUT_FILED_LINE.test(body || '')" "CLOSEOUT_NONE_LINE.test(body || '')"
mut e2e $W pm-once-dropped \
  'Evidence = the update id + verified-rendered confirmation.\n` + closeoutPmOnce(o)' 'Evidence = the update id + verified-rendered confirmation.\n`'

echo "close-out.js + helper — the codex r1 fixes on #577"
mut e2e $W fetch-failure-ignored \
  "const baseTainted = new Set(typeof errs.fetch === 'string' ? ['baseCarried', 'branchDiff'] : [])" 'const baseTainted = new Set([])'
mut e2e $W filed-line-prefix-only \
  'filed elsewhere\s+—\s+decisions:\s*\S[^;\n]*;\s*observations:\s*\S/im' 'filed elsewhere\b/im'
mut e2e $W handoff-base-prefix-unchecked \
  'if (h.basePrefixOk !== true) {' 'if (false) {'
mut inp $W body-append-not-set-e \
  '`f=$(mktemp) && ( set -e\n` +' '`f=$(mktemp) && (\n` +'
mut inp $H carry-not-reread-at-end \
  '    if [ -z "$CARRY_ERR" ] && { [ "$now_absent" != "$CARRY_ABSENT" ] || { [ -z "$now_absent" ] && [ "$now_sha" != "$CARRY_SHA" ]; }; }; then' '    if false; then'

echo "closeout-inputs.sh — the helper prints what it read"
mut inp $H json-backslash-unescaped \
  's=${s//\\/\\\\}; s=${s//\"/\\\"}' 's=${s//\"/\\\"}'
mut inp $H failed-field-named-not-null \
  'else err "$f" "gh ${1:-} ${2:-} failed: $(tail -n 1 "$TMPE" 2>/dev/null)"; _j=null; fi' \
  'else _j=null; err "$f" "gh ${1:-} ${2:-} failed: $(tail -n 1 "$TMPE" 2>/dev/null)"; fi'
mut inp $H header-hash-over-other-bytes \
  "sha=\$(printf '%s' \"\$relay\" | sha256); bytes=\${#relay}" \
  "sha=\$(printf '%s\n' \"\$relay\" | sha256); bytes=\${#relay}"
mut inp $H handoff-tail-off-by-one \
  'tail -c "$HTAIL"' 'tail -c "$((HTAIL+1))"'
mut inp $H carried-pairs-unfiltered \
  '    case "$CARRY_IDS" in *" $id "*) ;; *) continue ;; esac' '    :'

echo "closeout-inputs.sh 2.0 — the drain deletes only what is filed on main, safely"
mut inp $H drain-grammar-separator-dropped \
  'if [[ $prefix =~ $SEP_RE ]] && [[ $after =~ $NEXT_RE ]]; then' 'if [[ $after =~ $NEXT_RE ]]; then'
mut inp $H drain-grammar-pr-unchecked \
  '    [ "${BASH_REMATCH[2]}" = "${BASH_REMATCH[3]}" ] || continue' '    :'
mut inp $H queue-identity-pr-unchecked \
  '  [ "${BASH_REMATCH[2]}" = "${BASH_REMATCH[3]}" ] || return 0' '  :'
mut inp $H drain-no-rehash \
  'if [ "$sha0" != "$sha1" ] || ! mv -f "$tmp" "$CARRY_PATH" 2>/dev/null; then' 'if ! mv -f "$tmp" "$CARRY_PATH" 2>/dev/null; then'
mut inp $H drain-on-failed-fetch \
  '      if [ -z "$OFFLINE" ]; then' '      if false; then'
mut inp $H lock-breaks-live-owner \
  '&& ! kill -0 "$pid" 2>/dev/null; then' '; then'
mut inp $H final-newline-not-tracked \
  '  [ "$lastkept" -eq "$ln" ] || last_nl=1' '  :'
mut inp $H budget-unchecked \
  'if [ "${#b64}" -gt "$CLOSEOUT_RELAY_BUDGET" ]; then' 'if false; then'
mut inp $H relay-unfiltered \
  'relay_path() { case "$1" in docs/audits/*|docs/orchestration/*) return 0 ;; esac; return 1; }' 'relay_path() { return 0; }'
mut inp $H slug-keeps-slash \
  "sed 's/[^a-z0-9._-]/-/g'" "sed 's/[^a-z0-9._/-]/-/g'"
mut inp $H rename-old-path-dropped \
  '_st="$_tok"; case "$_st" in R*|C*) _need=2 ;; *) _need=1 ;; esac; continue' '_st="$_tok"; _need=1; continue'
mut inp $H nopr-base-may-be-head \
  '    && die "--base '"'"'$BASE_ARG'"'"' names this branch itself' '    && : "--base '"'"'$BASE_ARG'"'"' names this branch itself'

echo "close-out.js 4.0 — the JS grammar copy, the high-water, ALREADY_DONE"
mut inp $W js-grammar-pr-unchecked \
  'if (!h || h[2] !== h[3]) continue' 'if (!h) continue'
mut e2e $W high-water-ignored \
  'const ids = new Set([...(entries || []).map((e) => e.id), ...(h.ids || [])])' 'const ids = new Set([...(entries || []).map((e) => e.id)])'
mut e2e $W filed-on-base-refused \
  '!pendingIds.has(id) && filedOnBase && filedOnBase.has(id))' '!pendingIds.has(id) && false)'
mut e2e $W nopr-body-check-not-deferred \
  'const bodyDeferred = x.noPr === true && !dec && !obs' 'const bodyDeferred = false'

echo "#671 (LCX 2.0d) — the two Highs: consent grants only on a bare 'on'; supplied records never defer"
mut inp $W consent-space-ends-on \
  'const GALLERY_CONSENT_GRANT = /^gallery-consent\s+on\s*(?:#.*)?$/' 'const GALLERY_CONSENT_GRANT = /^gallery-consent\s+on(?:\s|#|$)/'
mut e2e $W nopr-supplied-entries-deferred \
  " && typeof x.recordLine === 'string' && x.recordLine !== ''" ''
mut e2e $W nopr-record-line-not-passed \
  'body: judged.pv.body, recordLine: closeoutRecordLine(opts),' 'body: judged.pv.body,'
mut e2e $W prep-supplied-decisions-not-required \
  "  if (x.decSupplied === true && !dec) missing.push(" "  if (false) missing.push("
mut e2e $W prep-supplied-observations-not-required \
  "  if (x.obsSupplied === true && !obs) missing.push(" "  if (false) missing.push("
mut inp $H mode-allowlist-dropped \
  '  case "$_ok" in *" $_f "*) ;; *) die "$MODE does not take $_f' '  case "$_ok" in *) ;; *) die "$MODE does not take $_f'
mut e2e $W nopr-body-line-false-fallback \
  "? (closeoutRecordLine(opts) || undefined) : undefined" "? (closeoutRecordLine(opts) || 'Close-out: no decisions or observations') : undefined"

echo "#671 (LCX 2.0d) — the Mediums"
mut inp $W carryfiled-id-unchecked \
  "if (!/^C[0-9]+-[0-9]+\$/.test(c.id.trim())) fail(" 'if (false) fail('
mut e2e $W locked-append-builds-from-stale-read \
  '      const b = build(cur)' "      const b = build('')"
mut e2e $W probe-view-no-headrefname \
  '--json state,files,body,headRefName,headRefOid,baseRefName,mergedAt`)' '--json state,files,body,headRefOid,baseRefName,mergedAt`)'
mut inp $H carry-drains-by-default \
  'if { [ "$MODE" = carry ] && [ -n "$DRAIN" ]; } || { [ "$MODE" = post ] && [ -z "$NODRAIN" ]; }; then' 'if [ "$MODE" = carry ] || { [ "$MODE" = post ] && [ -z "$NODRAIN" ]; }; then'
mut inp $H carry-offline-without-drain \
  '[ "$MODE" = carry ] && [ -n "$OFFLINE" ] && [ -z "$DRAIN" ] && die' '[ "$MODE" = carry ] && false && die'
mut inp $H drain-and-no-drain-together \
  '[ -n "$DRAIN$NODRAIN" ] && [ "$DRAIN" = "$NODRAIN" ] && die' '[ -n "$DRAIN$NODRAIN" ] && false && die'
mut inp $H fetch-head-any-branch \
  '    if [ -z "$fhok" ]; then' '    if false; then'
mut inp $H explicit-drain-partial-exits-0 \
  '[ -n "$DRAIN_PARTIAL" ] && { printf '"'"'%s\n'"'"' "$DRAIN_PARTIAL"; exit 4; }' '[ -n "$DRAIN_PARTIAL" ] && { printf '"'"'%s\n'"'"' "$DRAIN_PARTIAL"; exit 0; }'
mut inp $H lock-owner-write-unchecked \
  $'        return 1\n      fi\n      return 0' $'      fi\n      return 0'
mut inp $H diff-exit-ignored \
  '    if [ "$_drc" -ne 0 ]; then err branchDiff' '    if false; then err branchDiff'
mut inp $H diff-truncation-ignored \
  '    elif [ "$_need" -ne 0 ]; then err branchDiff' '    elif false; then err branchDiff'

echo "no args.carry (LMZ 12.0 on #597) — the bundle relays the queue's ids"
mut e2e $W bundle-ids-ignored \
  'if (Array.isArray(fact.ids) && Number.isInteger(fact.bad)) {' 'if (false) {'
mut e2e $W bundle-bad-lines-ignored \
  '      if (fact.bad > 0) {' '      if (false) {'
mut inp $H unread-queue-line-not-counted \
  '      if [ -z "$q" ]; then bad=$((bad+1)); continue; fi' '      if [ -z "$q" ]; then continue; fi'
mut inp $H queued-pr-lines-not-relayed \
  'HIST_IDS="$HIST_IDS$_qid "; jesc "$_l"; HIST_LINES="$HIST_LINES,$_j" ;; esac; done <<< "$CARRY_TEXT"' 'HIST_IDS="$HIST_IDS$_qid " ;; esac; done <<< "$CARRY_TEXT"'

echo "route-from-diff.sh — no hang, no fork per rule, same answers"
mut rfd $R stdin-read-untimed \
  'IFS= read -r -t "$_wait" line; _rc=$?' 'IFS= read -r line; _rc=$?'
mut rfd $R stdin-timeout-exit-0 \
  'Pipe the path list and close the pipe." 3' 'Pipe the path list and close the pipe." 0'
mut rfd $R unterminated-last-line-dropped \
  '[ -n "$line" ] && add_one "$line"' '[ "$_rc" -eq 0 ] && [ -n "$line" ] && add_one "$line"'
mut rfd $R match-case-sensitive \
  '  shopt -s nocasematch' '  :'
mut rfd $R gnu-escapes-not-grepped \
  '*\\[A-Za-z0-9\<\>\`\'"'"']*) printf '"'"'%s'"'"' "$2" | grep -qiE -e "$1"; return ;;' '*\\[A-Za-z0-9\<\>\`\'"'"']*) ;;'
mut rfd $R cs-match-folds-case \
  $'  [[ $2 =~ $1 ]]\n}' $'  shopt -s nocasematch; [[ $2 =~ $1 ]]; local r=$?; shopt -u nocasematch; return $r\n}'

echo "mutants-closeout-inputs: $dead killed, $alive alive, $missed missed"
[ "$alive" -eq 0 ] && [ "$missed" -eq 0 ]
