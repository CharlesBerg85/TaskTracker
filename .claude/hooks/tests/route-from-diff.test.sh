#!/usr/bin/env bash
# Regression suite for .claude/hooks/route-from-diff.sh (RA-01, issue #99).
# Offline — drives the script via --stdin (a path list), never a real git repo,
# so it needs no fixtures and runs deterministically in CI. Every case maps to
# an acceptance criterion or an OBS the derivation exists to prevent.
#
# Usage: bash route-from-diff.test.sh   (exit 0 = all pass)
set -u

# THE HARNESS'S OWN TOOLS MUST BE BYTE-ORIENTED TOO. Every helper below extracts
# fields from the router's JSON with `sed -E`, and under a UTF-8 locale BSD sed
# aborts with "RE error: illegal byte sequence" on a string holding an invalid
# UTF-8 byte — which is exactly what the invalid-UTF-8 cases feed it. The field
# comes back EMPTY and the case reports a failure that is the instrument's, not
# the router's. Measured: identical tree, 130/0 from an interactive shell and
# 125/5 under a different environment, five phantom failures and a wall of
# `sed: RE error` on stderr.
#
# That is the same class as the defect these cases exist to pin (a locale-
# dependent tool silently changing a security-relevant answer), reproduced one
# layer up in the test that pins it. `locale_case` still varies LC_ALL per
# INVOCATION of the router, which is the thing under test; this pins the
# HARNESS.
export LC_ALL=C

SCRIPT="$(cd "$(dirname "$0")/.." && pwd)/route-from-diff.sh"
pass=0; fail=0

# case: name  expected_exit  expected_route|-  expected_rigor|-  expected_codex|-  paths...
check() {
  # RFD_SECTION=555 runs only the #555 block at the end (the mutation battery's
  # fast path: the matrix below forks per case and takes many minutes on Windows).
  [ "${RFD_SECTION:-}" = "555" ] && return 0
  local name="$1" want_exit="$2" want_route="$3" want_rigor="$4" want_codex="$5"; shift 5
  local out got route rigor codex
  out=$(printf '%s\n' "$@" | bash "$SCRIPT" --stdin 2>/dev/null); got=$?
  if [ "$got" -ne "$want_exit" ]; then
    fail=$((fail+1)); echo "FAIL: $name (want exit $want_exit, got $got)"; return
  fi
  [ "$want_exit" -ne 0 ] && { pass=$((pass+1)); return; }
  route=$(printf '%s' "$out" | sed -E 's/.*"route":"([^"]*)".*/\1/')
  rigor=$(printf '%s' "$out" | sed -E 's/.*"rigor":"([^"]*)".*/\1/')
  codex=$(printf '%s' "$out" | sed -E 's/.*"codex":(true|false).*/\1/')
  if [ "$route" = "$want_route" ] && [ "$rigor" = "$want_rigor" ] && [ "$codex" = "$want_codex" ]; then
    pass=$((pass+1))
  else
    fail=$((fail+1)); echo "FAIL: $name (got route=$route rigor=$rigor codex=$codex; want $want_route/$want_rigor/$want_codex)"
  fi
}

# ── #677: in-hunk ---/+++ lines cannot spoof the AUTH-CRITICAL content scan ──
# route-from-diff 1.6 read ANY "--- " / "+++ " line as a file header, so a hunk
# that removes the SQL comment "-- a/x.txt" and adds "++ b/x.txt" renamed the
# file mid-hunk and the policy line below it was never scanned (verified High,
# LMZ #775). 1.7 counts headers only between "diff --git" and the first "@@",
# resets per-file state on every "diff --git", and refuses input that is not a
# git diff (exit 2, "cannot derive"). RFD_SECTION=677 runs only this block: it
# is what mutants-route-keys.sh drives for its #677 mutants.
# ac_case <name> <want_rc> <want_ac|-> <want_files|-> <diff-printf-format> <paths...>
ac_case() {
  local name="$1" want_rc="$2" want_ac="$3" want_files="$4" fmt="$5" df out rc ac files; shift 5
  df=$(mktemp) || { fail=$((fail+1)); echo "FAIL: #677 $name (mktemp)"; return; }
  # shellcheck disable=SC2059  # the diff text IS the format: printf turns \n into lines
  printf -- "$fmt" > "$df"
  out=$(printf '%s\n' "$@" | ROUTE_DIFF_FILE="$df" bash "$SCRIPT" --stdin 2>/dev/null); rc=$?
  rm -f "$df"
  if [ "$rc" -ne "$want_rc" ]; then fail=$((fail+1)); echo "FAIL: #677 $name (want exit $want_rc, got $rc: $out)"; return; fi
  if [ "$want_rc" -ne 0 ]; then
    if [ -z "$out" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #677 $name (a refusal must print no JSON: $out)"; fi
    return
  fi
  ac=$(printf '%s' "$out" | sed -nE 's/.*"auth_critical":(true|false).*/\1/p')
  files=$(printf '%s' "$out" | sed -nE 's/.*"auth_critical_files":(\[[^]]*\]).*/\1/p')
  if [ "$ac" = "$want_ac" ] && [ "$files" = "$want_files" ]; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #677 $name (got auth_critical=$ac files=$files; want $want_ac $want_files)"; fi
}
if [ "${RFD_SECTION:-}" != 555 ]; then
  _pol='+create policy p on t using (true);\n'
  # CONTROL (passes on 1.6 too): the honest diff.
  ac_case "honest diff is auth-critical" 0 true '["db/pol.sql"]' \
    'diff --git a/db/pol.sql b/db/pol.sql\n--- a/db/pol.sql\n+++ b/db/pol.sql\n@@ -1,2 +1,3 @@\n select 1;\n'"$_pol"' select 2;\n' db/pol.sql
  # THE #677 REPRO, byte for byte: 1.6 says false. The exact file list also pins
  # each guard alone: an in-hunk "---" or "+++" read as a header adds x.txt.
  ac_case "spoofed diff (#677) is still auth-critical" 0 true '["db/pol.sql"]' \
    'diff --git a/db/pol.sql b/db/pol.sql\n--- a/db/pol.sql\n+++ b/db/pol.sql\n@@ -1,3 +1,4 @@\n select 1;\n--- a/x.txt\n+++ b/x.txt\n'"$_pol"' select 2;\n' db/pol.sql
  # The same spoof in a LATER hunk of the file: the guard is per hunk, not per file.
  ac_case "spoof in a second hunk is still auth-critical" 0 true '["db/pol.sql"]' \
    'diff --git a/db/pol.sql b/db/pol.sql\n--- a/db/pol.sql\n+++ b/db/pol.sql\n@@ -1,1 +1,1 @@\n-a\n+b\n@@ -9,2 +9,3 @@\n--- a/x.txt\n+++ b/x.txt\n'"$_pol"' z\n' db/pol.sql
  # NOT A GIT DIFF: exit 2, no JSON. 1.6 scanned all three and answered.
  ac_case "a plain diff -u (no diff --git) exits 2" 2 - - \
    '--- a/db/pol.sql\n+++ b/db/pol.sql\n@@ -1,2 +1,3 @@\n'"$_pol"'' db/pol.sql
  ac_case "an empty diff file exits 2" 2 - - '' db/pol.sql
  ac_case "a stray line before the first diff --git exits 2" 2 - - \
    '90aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\ndiff --git a/db/pol.sql b/db/pol.sql\n--- a/db/pol.sql\n+++ b/db/pol.sql\n@@ -1,1 +1,2 @@\n x\n'"$_pol"'' db/pol.sql
  # CONTROL (passes on 1.6 too): header-only files (a rename, a mode change) and
  # then a .sql file. The .sql content is scanned, nothing else is named.
  ac_case "header-only rename + mode change, then a .sql file" 0 true '["db/pol.sql"]' \
    'diff --git a/db/a.sql b/docs/a.md\nsimilarity index 100%%\nrename from db/a.sql\nrename to docs/a.md\ndiff --git a/db/b.sql b/db/b.sql\nold mode 100644\nnew mode 100755\ndiff --git a/db/pol.sql b/db/pol.sql\n--- a/db/pol.sql\n+++ b/db/pol.sql\n@@ -1,1 +1,2 @@\n x\n'"$_pol"'' db/pol.sql
  # NO STALE PATH: a .sql file, a header-only rename, then a section with only a
  # "+++" header (the shape the gate tests' fake gh emits). 1.6 kept db/a.sql as
  # the old side, so src/x.ts read as SQL and BOTH were named. Fails closed, but
  # names a file that has no such line: per-file state resets on "diff --git".
  ac_case "header-only file leaves no stale path for the next one" 0 false '[]' \
    'diff --git a/db/a.sql b/db/a.sql\n--- a/db/a.sql\n+++ b/db/a.sql\n@@ -1,1 +1,1 @@\n-x\n+y\ndiff --git a/db/b.sql b/docs/b.md\nsimilarity index 100%%\nrename from db/b.sql\nrename to docs/b.md\ndiff --git a/src/x.ts b/src/x.ts\n+++ b/src/x.ts\n+  using (true)\n' src/x.ts
  if [ "${RFD_SECTION:-}" = 677 ]; then echo "route-from-diff: $pass passed, $fail failed"; [ "$fail" -eq 0 ]; exit; fi
fi

# ── #659 item 5: path-only AUTH-CRITICAL, LAMP #167 r3 + r4 (route-table 1.10) ──
# acp: name  want_route  want_rigor  want_codex  want_auth_critical  path
# One path per case, no ROUTE_DIFF_FILE, so auth_critical comes from the PATH rows
# alone. r3 (table 1.8): signature-verification and token-provider names derived
# false; table 1.9 fixed them and these pin it. r4 (table 1.9): the basename rows
# took ONE extension, so auth.server.ts / auth.client.ts / middleware.server.ts
# outside an auth/ dir matched NO row (STANDARD, no codex, no security pass).
acp() {
  case "${RFD_SECTION:-}" in 555|677) return 0 ;; esac
  local name="$1" wr="$2" wg="$3" wc="$4" wa="$5" p="$6" out route rigor codex ac
  out=$(printf '%s\n' "$p" | bash "$SCRIPT" --stdin 2>/dev/null) || { fail=$((fail+1)); echo "FAIL: #659 $name (router exited non-zero)"; return; }
  route=$(printf '%s' "$out" | sed -E 's/.*"route":"([^"]*)".*/\1/')
  rigor=$(printf '%s' "$out" | sed -E 's/.*"rigor":"([^"]*)".*/\1/')
  codex=$(printf '%s' "$out" | sed -E 's/.*"codex":(true|false).*/\1/')
  ac=$(printf '%s' "$out" | sed -nE 's/.*"auth_critical":(true|false).*/\1/p')
  if [ "$route|$rigor|$codex|$ac" = "$wr|$wg|$wc|$wa" ]; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #659 $name (got $route/$rigor/$codex ac=$ac; want $wr/$wg/$wc ac=$wa)"; fi
}
_A="AUTH/SECURITY"
# r3 (pinned; fixed by table 1.9): AUTH-CRITICAL without changing the route.
acp "r3: webhooks/verify-signature.ts"      "STANDARD FEATURE" standard false true "src/webhooks/verify-signature.ts"
acp "r3: providers/TokenProvider.tsx"       "UI FEATURE" none false true "src/providers/TokenProvider.tsx"
acp "r3: root TokenProvider.tsx"            "UI FEATURE" none false true "TokenProvider.tsx"
# r4: the LAMP examples, outside any auth/ directory.
acp "r4: app/auth.server.ts"                "$_A" full true true "app/auth.server.ts"
acp "r4: app/auth.client.ts"                "$_A" full true true "app/auth.client.ts"
acp "r4: app/middleware.server.ts"          "$_A" full true true "app/middleware.server.ts"
# r4 multi-extension variants.
acp "r4: auth.server.tsx"                   "$_A" full true true "app/auth.server.tsx"
acp "r4: auth.client.js"                    "$_A" full true true "src/lib/auth.client.js"
acp "r4: auth.edge.ts"                      "$_A" full true true "app/auth.edge.ts"
acp "r4: root auth.server.ts"               "$_A" full true true "auth.server.ts"
acp "r4: Auth.Server.TS (case-insensitive)" "$_A" full true true "app/Auth.Server.TS"
acp "r4: middleware.edge.ts"                "$_A" full true true "src/middleware.edge.ts"
acp "r4: middleware.server.tsx"             "$_A" full true true "app/middleware.server.tsx"
acp "r4: plain auth.ts outside auth/ is AUTH" "$_A" full true true "src/lib/auth.ts"
acp "r4: plain middleware.ts unchanged"     "$_A" full true true "apps/web/middleware.ts"
# The same one-extension defect on the sibling basename rows r4 cites (~831-840).
acp "r4: proxy.edge.ts"                     "$_A" full true true "src/proxy.edge.ts"
acp "r4: proxy.edge.tsx (codex r1)"         "$_A" full true true "src/proxy.edge.tsx"
acp "accepted: middleware.config.json"      "$_A" full true true "app/middleware.config.json"
acp "r4: token.server.ts"                   "STANDARD FEATURE" standard false true "src/lib/token.server.ts"
acp "r4: tokens.client.js"                  "STANDARD FEATURE" standard false true "src/tokens.client.js"
# FALSE-POSITIVE CONTROLS: not auth, and must stay off both the route and the class.
acp "NM: authors.ts"                        "STANDARD FEATURE" standard false false "src/authors.ts"
acp "NM: author.ts"                         "STANDARD FEATURE" standard false false "author.ts"
acp "NM: authority.server.ts"               "STANDARD FEATURE" standard false false "src/authority.server.ts"
acp "NM: tokenizer.ts"                      "STANDARD FEATURE" standard false false "src/tokenizer.ts"
acp "NM: tokenizer.server.ts"               "STANDARD FEATURE" standard false false "src/tokenizer.server.ts"
acp "NM: proxy-agent.ts"                    "STANDARD FEATURE" standard false false "src/lib/http/proxy-agent.ts"
acp "NM: proxy.json config"                 "STANDARD FEATURE" standard false false "config/proxy.json"
acp "NM: auth.json config"                  "STANDARD FEATURE" standard false false "config/auth.json"
acp "NM: middlewares.ts (plural, not the gate file)" "STANDARD FEATURE" standard false false "src/middlewares.ts"
# Exempt from the CLASS but still routed: a test of the auth file, its docs, its styles.
acp "NM class: auth.server.test.ts"         "$_A" full true false "app/auth.server.test.ts"
acp "NM class: auth.client.stories.tsx"     "$_A" full true false "app/auth.client.stories.tsx"
acp "NM: docs/auth.server.md"               "TYPO/DOC" none false false "docs/auth.server.md"
acp "NM: auth.css"                          "UI FEATURE" none false false "app/auth.css"
# ACCEPTED OVER-ESCALATION (documented in route-table.tsv): a signature-capture
# screen matches the 1.9 signature row; no component is exempt from the class.
acp "accepted: signature-pad.tsx"           "UI FEATURE" none false true "src/signature-pad.tsx"
acp "accepted: auth.d.ts type declarations" "$_A" full true true "src/types/auth.d.ts"
# RESIDUAL (router-coverage chip, #659/#634): `oauth` is not the `auth` basename.
acp "residual: oauth.server.ts not matched" "STANDARD FEATURE" standard false false "src/oauth.server.ts"

# ── #659 r3: the CLASS, table-driven (codex r2 on 2.0h, verified High) ──
# `.mts` / `.cts` auth files bypassed both gates because each basename row had
# hand-picked its own extension list. route-table 1.10 gives every basename gate
# row ONE shared INFIX + SET. (1) pins that against the table itself, so a row
# that drifts fails here; (2) runs every base x every SET extension x {plain, one
# infix, two infixes} through the router, plus false-positive controls. Batched:
# one router call per batch, judged per path from auth_critical_files / matched.
if [ "${RFD_SECTION:-}" != 555 ] && [ "${RFD_SECTION:-}" != 677 ]; then
  _TBL="$(dirname "$SCRIPT")/route-table.tsv"
  _SET='(ts|tsx|mts|cts|js|jsx|mjs|cjs|vue|svelte|py|go|rb|rs|java|kt|php|cs|swift)'
  _INF='(\.[a-z0-9_-]+)*'
  # (1a) the exact shared rows: auth + proxy on both routes, token critical,
  # middleware (INFIX, any final extension) on both. ENVIRON, not -v: awk -v
  # processes backslash escapes and would compare a different string.
  _cnt() { RX="$1" RT="$2" awk -F'\t' '!/^#/ && $1==ENVIRON["RX"] && $2==ENVIRON["RT"] {n++} END {print n+0}' "$_TBL"; }
  for _row in "auth|AUTH/SECURITY" "auth|AUTH-CRITICAL" "proxy|AUTH/SECURITY" "proxy|AUTH-CRITICAL" "tokens?|AUTH-CRITICAL"; do
    _b="${_row%%|*}"; _r="${_row#*|}"
    if [ "$(_cnt "(^|/)$_b$_INF\\.$_SET\$" "$_r")" = 1 ]; then pass=$((pass+1))
    else fail=$((fail+1)); echo "FAIL: #659 r3 shared-set row missing or drifted: $_b [$_r] must be exactly (^|/)$_b$_INF\\.$_SET\$"; fi
  done
  for _r in "AUTH/SECURITY" "AUTH-CRITICAL"; do
    if [ "$(_cnt "(^|/)[_+]?middleware$_INF\$" "$_r")" = 1 ]; then pass=$((pass+1))
    else fail=$((fail+1)); echo "FAIL: #659 r3 middleware row [$_r] must be exactly (^|/)[_+]?middleware$_INF\$"; fi
  done
  # (1b) NO HAND-PICKED JS/TS LIST: every AUTH / AUTH-CRITICAL row whose pattern
  # has an extension group naming ts or js carries all eight JS/TS extensions.
  # The policy row alone omits tsx/jsx, by design (legal pages are not gates).
  _short_of() { awk -F'\t' '!/^#/ && ($2=="AUTH/SECURITY" || $2=="AUTH-CRITICAL") {
      rx=$1; s=rx
      while (match(s, /\([a-z|]+\)/)) {
        g=substr(s, RSTART+1, RLENGTH-2); s=substr(s, RSTART+RLENGTH)
        n=split(g, a, "|"); has=0; delete h
        for (i=1;i<=n;i++) { h[a[i]]=1; if (a[i]=="ts"||a[i]=="js") has=1 }
        if (!has) continue
        need="ts tsx mts cts js jsx mjs cjs"
        if (rx ~ /polic\(y\|ies\)/) need="ts mts cts js mjs cjs"
        m=split(need, w, " ")
        for (i=1;i<=m;i++) if (!(w[i] in h)) print $2 " row " rx " lacks ." w[i]
      } }' "$1"; }
  _short=$(_short_of "$_TBL")
  if [ -z "$_short" ]; then pass=$((pass+1))
  else fail=$((fail+1)); printf 'FAIL: #659 r3 hand-picked extension list: %s\n' "$_short"; fi
  # Prove (1b) can fail: the same check over a copy whose actions row lost .mts
  # must name that row. A checker that cannot fail would pass every table.
  _mut=$(mktemp); sed 's/actions\\.(ts|tsx|mts|/actions\\.(ts|tsx|/' "$_TBL" > "$_mut"
  case "$(_short_of "$_mut")" in
    *"actions"*"lacks .mts"*) pass=$((pass+1)) ;;
    *) fail=$((fail+1)); echo "FAIL: #659 r3 (1b) did not flag an actions row missing .mts, so it proves nothing" ;;
  esac
  rm -f "$_mut"
  # (2) the matrix.
  _exts="ts tsx mts cts js jsx mjs cjs vue svelte py go rb rs java kt php cs swift"
  _infs=". .server. .client.edge."
  _pos=(); _rpos=(); _neg=()
  for _b in auth token tokens proxy middleware _middleware +middleware; do
    for _e in $_exts; do
      for _i in $_infs; do
        _p="app/lib/$_b$_i$_e"; _pos+=("$_p")
        case "$_b" in auth|proxy|*middleware) _rpos+=("$_p") ;; esac
      done
    done
  done
  # the infix class takes - and _ (`auth.server-only.ts`, `proxy.react_server.mts`).
  _pos+=("app/auth.server-only.ts" "app/proxy.react_server.mts"); _rpos+=("app/auth.server-only.ts" "app/proxy.react_server.mts")
  # FALSE-POSITIVE CONTROLS across the same extensions and infixes.
  for _b in authors author authority tokenizer proxies proxy-agent middlewares oauth; do
    for _e in ts mts cts tsx py; do
      for _i in $_infs; do _neg+=("src/lib/$_b$_i$_e"); done
    done
  done
  _ac_out=$(printf '%s\n' "${_pos[@]}" "${_neg[@]}" | bash "$SCRIPT" --stdin 2>/dev/null)
  _ac_files=$(printf '%s' "$_ac_out" | sed -nE 's/.*"auth_critical_files":(\[[^]]*\]).*/\1/p')
  if [ -z "$_ac_files" ]; then fail=$((fail+1)); echo "FAIL: #659 r3 matrix: the router gave no auth_critical_files ($_ac_out)"
  else
    for _p in "${_pos[@]}"; do
      case "$_ac_files" in *"\"$_p\""*) pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL: #659 r3 matrix: $_p is not AUTH-CRITICAL" ;; esac
    done
    for _p in "${_neg[@]}"; do
      case "$_ac_files" in *"\"$_p\""*) fail=$((fail+1)); echo "FAIL: #659 r3 control: $_p is AUTH-CRITICAL" ;; *) pass=$((pass+1)) ;; esac
    done
  fi
  # Route: the auth / proxy / middleware files are AUTH/SECURITY. `matched` lists
  # every file that reached the winning route, so it is per-file evidence.
  _rt_out=$(printf '%s\n' "${_rpos[@]}" "${_neg[@]}" | bash "$SCRIPT" --stdin 2>/dev/null)
  _rt=$(printf '%s' "$_rt_out" | sed -E 's/.*"route":"([^"]*)".*/\1/')
  _mt=$(printf '%s' "$_rt_out" | sed -nE 's/.*"matched":(\[.*\])\}$/\1/p')
  if [ "$_rt" != "AUTH/SECURITY" ] || [ -z "$_mt" ]; then fail=$((fail+1)); echo "FAIL: #659 r3 route matrix: got route '$_rt' ($_rt_out)"
  else
    for _p in "${_rpos[@]}"; do
      case "$_mt" in *"\"$_p\""*) pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL: #659 r3 route matrix: $_p is not AUTH/SECURITY" ;; esac
    done
    for _p in "${_neg[@]}"; do
      case "$_mt" in *"\"$_p\""*) fail=$((fail+1)); echo "FAIL: #659 r3 route control: $_p routes AUTH/SECURITY" ;; *) pass=$((pass+1)) ;; esac
    done
  fi
fi

# ── one clean case per route ──
check "schema migration"      0 "SCHEMA/MIGRATION" full     false "supabase/migrations/0001_init.sql"
check "bare .sql is schema"     0 "SCHEMA/MIGRATION" full     false "db/schema.sql"
check "api route is auth"       0 "AUTH/SECURITY"    full     true  "apps/web/app/api/x/route.ts"
check "middleware is auth"      0 "AUTH/SECURITY"    full     true  "apps/web/middleware.ts"
check "rls file is auth"        0 "AUTH/SECURITY"    full     true  "db/policies/users_rls.sql"
check "env file is auth"        0 "AUTH/SECURITY"    full     true  ".env.production"
check "ui tsx"                  0 "UI FEATURE"       none     false "apps/web/components/Btn.tsx"
check "plain ts is standard"    0 "STANDARD FEATURE" standard false "apps/web/lib/util.ts"
check "docs-only is typo/doc"   0 "TYPO/DOC"         none     false "docs/guide.md"
check "changelog is typo/doc"   0 "TYPO/DOC"         none     false "CHANGELOG.md" "README.md"

# ── money: complexity-gated codex, route stays STANDARD, rigor full ──
check "money path -> codex"     0 "STANDARD FEATURE" full     true  "apps/web/lib/money/total.ts"
check "wallet path -> codex"    0 "STANDARD FEATURE" full     true  "apps/web/features/wallet/send.ts"

# ── the enforcement points (label can't lie about the path) ──
# OBS-064: a UI-labelled PR that touches api/ MUST still derive AUTH.
check "ui+api -> auth wins"     0 "AUTH/SECURITY"    full     true  "apps/web/components/Btn.tsx" "apps/web/app/api/pay/route.ts"
# multi-route union: strictest route + max rigor.
check "migration+ui -> schema"  0 "SCHEMA/MIGRATION" full     false "supabase/migrations/2.sql" "apps/web/components/X.tsx"
check "api+money -> auth+codex" 0 "AUTH/SECURITY"    full     true  "apps/web/app/api/pay/route.ts" "apps/web/lib/money/x.ts"

# ── NEVER silently TYPO/DOC: any non-doc file outranks docs ──
check "docs+code -> standard"   0 "STANDARD FEATURE" standard false "README.md" "apps/web/lib/util.ts"
check "docs+migration -> schema" 0 "SCHEMA/MIGRATION" full    false "docs/adr.md" "supabase/migrations/3.sql"

# ── DOCS PRECEDENCE: a doc whose PATH contains a risky word is still a doc ──
# (round-1 NOTE) — docs/api/overview.md must NOT inherit AUTH/codex from `api`.
check "doc under api dir -> typo/doc" 0 "TYPO/DOC" none false "docs/api/overview.md"
check "doc-under-api + real api -> auth" 0 "AUTH/SECURITY" full true "docs/api/overview.md" "apps/web/app/api/x/route.ts"

# ── THE TABLE'S DOC ROWS MUST ACTUALLY FIRE (2026-08-31) ─────────────────────
# route-table.tsv declares four TYPO/DOC patterns, but the matcher opened with
#   [ "${RT[$i]}" = "TYPO/DOC" ] && continue   # doc rows handled above
# and the "above" branch matches only (\.mdx?$)|LICENSE. So `(^|/)docs/` and
# `\.txt$` were DEAD ROWS: measured before the fix, docs/guide.html -> standard
# and docs/notes.txt -> standard, while README.md -> light. Every close-out PR
# here touches docs/manual/index.html, so every one derived standard instead of
# light — 3 dimensions at full effort instead of 2 at low, indefinitely.
#
# The file's own comment claimed those patterns "still classify as TYPO/DOC on
# their OWN (via the table's normal path)". The `continue` made that false. A
# pattern with no test is how three declared rows stayed dead unnoticed.
check "docs/ .html is typo/doc"  0 "TYPO/DOC" none false "docs/guide.html"
check "docs/ .txt is typo/doc"   0 "TYPO/DOC" none false "docs/notes.txt"
check "the manual is typo/doc"   0 "TYPO/DOC" none false "docs/manual/index.html"
check "LICENSE stays typo/doc"   0 "TYPO/DOC" none false "LICENSE"
# THE SECURITY PROPERTY THE REMOVED `continue` WAS GUARDING. docs/ and .txt get
# NO precedence override — they join the normal rank union, so a risky file that
# merely lives under docs/ still escalates. An agent controls the path, so this
# is the direction that must not regress.
check "server route under docs/ still auth"   0 "AUTH/SECURITY"    full true  "docs/app/api/login.ts"
check "auth dir under docs/ still auth"       0 "AUTH/SECURITY"    full true  "docs/deep/auth/token.ts"
check "migration under docs/ still schema"    0 "SCHEMA/MIGRATION" full false "docs/src/db/migrations/2.sql"
check ".env under docs/ still auth"           0 "AUTH/SECURITY"    full true  "docs/examples/.env.sample"
# ...and mixing a real doc with a risky file still takes the strictest.
check "docs .html + migration -> schema"      0 "SCHEMA/MIGRATION" full false "docs/guide.html" "supabase/migrations/4.sql"
# The paragraph in route-from-diff.sh claims docs/app/api/login.ts escalates
# while docs/src/api/route.ts does not. BOTH directions are pinned, because a
# one-sided test lets the comment drift back into asserting what is not true:
# #130 narrowed the api rule to SERVER-anchored roots, so the client-style
# src/api/ path matches no risky row and is plain documentation.
check "client src/api under docs/ does NOT escalate" 0 "TYPO/DOC" none false "docs/src/api/route.ts"

# EACH RESTORED ROW NEEDS A CASE ONLY IT CAN SATISFY. Found by review: every
# .txt case above also matches (^|/)docs/, and every LICENSE case above is
# satisfied by the EXTENSION-PRECEDENCE branch rather than the table row — so
# both rows could be deleted outright with the suite fully green. That is the
# identical "a declared row nobody notices is dead" condition this file exists
# to close, reproduced one level up in the tests. These two isolate them:
#   scripts/notes.txt   — matches \.txt$ and NOTHING else (no docs/ segment)
#   LICENSES/Apache-2.0 — the REUSE-spec layout; precedence needs LICENSE to be
#                         followed by [.-] or end-of-name, so the S excludes it
#                         and only the table's (^|/)LICENSE row can classify it
check ".txt outside docs/ is typo/doc (isolates the \\.txt$ row)" 0 "TYPO/DOC" none false "scripts/notes.txt"
# ...but a MANIFEST is not prose. Removing the `continue` took the \.txt$ row
# live, which downgraded dependency pins and build definitions from standard to
# light with no codex gate — an exposure created by the dead-row fix, so it is
# closed in the same change. Confirmed by review round 4.
check "requirements.txt is not prose"      0 "STANDARD FEATURE" standard false "requirements.txt"
check "requirements-dev.txt is not prose"  0 "STANDARD FEATURE" standard false "requirements-dev.txt"
check "constraints.txt is not prose"       0 "STANDARD FEATURE" standard false "constraints.txt"
check "CMakeLists.txt is not prose"        0 "STANDARD FEATURE" standard false "src/CMakeLists.txt"
check "a genuine .txt is still prose"      0 "TYPO/DOC" none false "scripts/release-notes.txt"
# THE NAME MUST MATCH ANYWHERE IN THE BASENAME. The first manifest row anchored
# `requirements` to the START of it, so four conventional spellings still derived
# TYPO/DOC + light — each a FRESH downgrade, since all were STANDARD FEATURE
# before the \.txt$ row went live. The suite did not see it because every pinned
# case satisfied the anchor: a test set drawn from the same intuition as the
# pattern shares its blind spot. These are the forms that intuition missed.
check "dev- prefix is a manifest"          0 "STANDARD FEATURE" standard false "dev-requirements.txt"
check "test- prefix is a manifest"         0 "STANDARD FEATURE" standard false "test-requirements.txt"
check "pip- prefix is a manifest"          0 "STANDARD FEATURE" standard false "pip-requirements.txt"
# The pip-tools DIRECTORY layout: [^/]* cannot cross a separator, so a wider
# basename pattern can never reach these — they need a row of their own.
check "requirements/ dir layout"           0 "STANDARD FEATURE" standard false "requirements/base.txt"
check "requirements/ dir, second file"     0 "STANDARD FEATURE" standard false "requirements/prod.txt"
check "constraints/ dir layout"            0 "STANDARD FEATURE" standard false "constraints/dev.txt"
check "conanfile.txt is a manifest"        0 "STANDARD FEATURE" standard false "conanfile.txt"
# THE OVER-REACH IS A DECISION, AND IT IS PINNED AS ONE.
# `dev-requirements.txt` (a real pin) and `docs/product-requirements.txt` (prose)
# are INDISTINGUISHABLE BY NAME, so the widening cannot be narrowed to exclude the
# second without losing the first. This table's own doctrine settles which way to
# err: "over-enforcement is LOUD and merely costs tokens" while under-enforcement
# is silent. So prose whose basename contains a manifest word ESCALATES, and that
# is asserted here rather than left inferable from the regex.
#
# The first cut of this block pinned scripts/release-notes.txt, LICENSE.txt and
# docs/notes.txt — none of which contains `requirements` or `constraints`, so all
# three passed identically under the OLD anchored pattern and could not detect
# over-reach at all. Two were byte-identical duplicates of cases already in this
# file, and LICENSE.txt is classified by the extension-precedence branch, which
# this change does not touch. Mutation-proven blind, then replaced.
check "prose containing a manifest word escalates (deliberate)" 0 "STANDARD FEATURE" standard false "docs/product-requirements.txt"
check "prose containing 'constraints' escalates (deliberate)"   0 "STANDARD FEATURE" standard false "docs/design-constraints.txt"
# ...and the row must not widen FURTHER. Singular `requirement` is not a manifest
# word; if someone loosens the alternation to a stem, this reds.
check "singular 'requirement' is still prose"  0 "TYPO/DOC" none false "docs/requirement.txt"
# The nested pin layout, which the directory row's own `[^/]*` could not reach
# until this change — the limitation its comment named, reproduced in itself.
check "nested requirements/<env>/ is a manifest" 0 "STANDARD FEATURE" standard false "requirements/dev/base.txt"
check "nested constraints/<env>/ is a manifest"  0 "STANDARD FEATURE" standard false "constraints/prod/pins.txt"
# ...and the directory row's `(^|/)` must work AWAY FROM THE ROOT. Every directory
# case above sits at the repo root, so the row could be narrowed to `^` with the
# suite fully green — and the monorepo shape below is the one `(^|/)` exists for.
# Row 1 cannot cover it either: the basename `base.txt` holds no manifest word.
# Found by review; it is the same "a case only this row can satisfy" rule this
# file states forty lines above and I missed here.
check "sub-package requirements/ dir is a manifest" 0 "STANDARD FEATURE" standard false "services/api/requirements/base.txt"
check "REUSE LICENSES/ dir is typo/doc (isolates the LICENSE row)" 0 "TYPO/DOC" none false "LICENSES/Apache-2.0"

# ── ORDER-INDEPENDENCE: UI must win over the STANDARD default in BOTH orders ──
# (round-2 MUST_FIX) — a component + plain-.ts diff must always report UI FEATURE,
# never drop the design-review obligation to git's alphabetical file ordering.
check "ui+standard order A -> ui" 0 "UI FEATURE" standard false "apps/web/components/Btn.tsx" "apps/web/lib/util.ts"
check "ui+standard order B -> ui" 0 "UI FEATURE" standard false "apps/web/actions/save.ts" "apps/web/components/Card.tsx"

# ── DOCS PRECEDENCE IS EXTENSION-ONLY: an agent-controlled path can't lower ──
# the gate (round-3 NOTE). A .txt under api/ or a route.ts under a docs/ package
# is NOT documentation — it must still derive its risky route. (Paths use a
# server-anchored app/api/ segment after #130 narrowed the bare (^|/)api/ rule.)
check "txt under api is NOT doc -> auth" 0 "AUTH/SECURITY" full true "apps/web/app/api/pay/handler.txt"
check "code under docs pkg -> auth"      0 "AUTH/SECURITY" full true "packages/docs/app/api/route.ts"

# ── #130: the api rule is SERVER-ANCHORED — a frontend src/api/ URL-constants ──
# module must NOT escalate to AUTH/SECURITY. A bare (^|/)api/ over-matched it,
# pinning whole admin-UI parents at full+codex (a 4.3M-token review on .tsx/.scss).
# Server api roots (app/api, pages/api, apps/api, root api/) still derive AUTH.
check "frontend src/api is NOT auth"  0 "STANDARD FEATURE" standard false "frontend/apps/admin/src/api/constant.ts"
check "backend app/api IS auth"       0 "AUTH/SECURITY"    full     true  "backend/admin-back/app/api/v1/tenants.py"
check "pages/api IS auth"             0 "AUTH/SECURITY"    full     true  "apps/web/pages/api/login.ts"
check "root api/ IS auth"             0 "AUTH/SECURITY"    full     true  "api/webhook.ts"
check "monorepo apps/api IS auth"     0 "AUTH/SECURITY"    full     true  "apps/api/src/routes/handler.ts"
# the exact filed pair in one diff: the frontend constant must not lower the gate;
# the backend route still wins → AUTH, proving no coverage lost.
check "filed pair -> auth wins"       0 "AUTH/SECURITY"    full     true  "frontend/apps/admin/src/api/constant.ts" "backend/admin-back/app/api/v1/tenants.py"

# ── GIT-RANGE MODE: the production entry point (RA-03/RA-06 invoke this), ──
# plus the exit-3 git-failure branch — untested by --stdin (round-3 SHOULD_FIX).
if command -v git >/dev/null 2>&1; then
  GR=$(mktemp -d)
  ( cd "$GR" && git init -q && git config user.email t@t.co && git config user.name t \
    && mkdir -p supabase/migrations && printf 'create table x();\n' > supabase/migrations/1.sql \
    && printf '# doc\n' > README.md && git add -A && git commit -qm base \
    && printf 'alter table x add col int;\n' >> supabase/migrations/1.sql \
    && printf 'more\n' >> README.md && git add -A && git commit -qm change ) >/dev/null 2>&1
  out=$(cd "$GR" && bash "$SCRIPT" 'HEAD~1..HEAD' 2>/dev/null); got=$?
  route=$(printf '%s' "$out" | sed -E 's/.*"route":"([^"]*)".*/\1/')
  if [ "$got" -eq 0 ] && [ "$route" = "SCHEMA/MIGRATION" ]; then pass=$((pass+1)); else
    fail=$((fail+1)); echo "FAIL: git-range mode migration+readme -> SCHEMA (got exit=$got route=$route)"; fi
  ( cd "$GR" && bash "$SCRIPT" 'nope..alsonope' >/dev/null 2>&1 ); got=$?
  if [ "$got" -eq 3 ]; then pass=$((pass+1)); else
    fail=$((fail+1)); echo "FAIL: git bad-range should exit 3 (got $got)"; fi
  rm -rf "$GR"
else
  echo "note: git not found — git-range cases skipped"
fi

# ── #131: a CRLF checkout of the table must NOT silently disable the codex gate ──
# The trailing `codex` field parses as "true\r" on CRLF and never equals "true".
# The parser strips CR at load, so codex:true still derives; a value still unknown
# AFTER stripping fails LOUD (exit 2) rather than defaulting to codex:false.
if command -v mktemp >/dev/null 2>&1; then
  TBL_SRC="$(cd "$(dirname "$0")/.." && pwd)/route-table.tsv"
  CRLF_TBL=$(mktemp); awk '{ printf "%s\r\n", $0 }' "$TBL_SRC" > "$CRLF_TBL"
  out=$(printf '%s\n' "apps/web/app/api/pay/route.ts" | ROUTE_TABLE="$CRLF_TBL" bash "$SCRIPT" --stdin 2>/dev/null)
  codex=$(printf '%s' "$out" | sed -E 's/.*"codex":(true|false).*/\1/')
  if [ "$codex" = "true" ]; then pass=$((pass+1)); else
    fail=$((fail+1)); echo "FAIL: #131 CRLF table still derives codex:true (got codex=$codex)"; fi
  # a corrupted codex flag fails LOUD (exit 2), never silently codex:false
  BAD_CX=$(mktemp); printf '(^|/)api/\tAUTH/SECURITY\tfull\tyes\n' > "$BAD_CX"
  printf '%s\n' "apps/web/app/api/x/route.ts" | ROUTE_TABLE="$BAD_CX" bash "$SCRIPT" --stdin >/dev/null 2>&1; got=$?
  if [ "$got" -eq 2 ]; then pass=$((pass+1)); else
    fail=$((fail+1)); echo "FAIL: #131 malformed codex flag should exit 2 loud (got $got)"; fi
  # a corrupted rigor also fails loud
  BAD_RG=$(mktemp); printf '(^|/)api/\tAUTH/SECURITY\thard\ttrue\n' > "$BAD_RG"
  printf '%s\n' "apps/web/app/api/x/route.ts" | ROUTE_TABLE="$BAD_RG" bash "$SCRIPT" --stdin >/dev/null 2>&1; got=$?
  if [ "$got" -eq 2 ]; then pass=$((pass+1)); else
    fail=$((fail+1)); echo "FAIL: #131 malformed rigor should exit 2 loud (got $got)"; fi
  rm -f "$CRLF_TBL" "$BAD_CX" "$BAD_RG"
fi

# ── #131: a CRLF-delimited PATH LIST on --stdin must also be tolerated ──
# End-anchored patterns (\.sql$, (^|/)middleware…$) fail on a trailing CR, silently
# dropping the risky route (SCHEMA→STANDARD full→standard; AUTH→STANDARD codex off) —
# the mandatory /codex gate disabled by a line ending. add_files strips CR per path.
# ($'…\r' embeds a real CR; check's `printf '%s\n'` then makes the line CRLF.)
check "crlf stdin .sql -> schema"      0 "SCHEMA/MIGRATION" full     false $'db/schema.sql\r'
check "crlf stdin middleware -> auth"  0 "AUTH/SECURITY"    full     true  $'apps/web/middleware.ts\r'

# ── unresolvable inputs exit non-zero, never a default route ──
check "empty stdin -> exit 3"   3 - - - ""
check "blank lines -> exit 3"   3 - - - "" "   " ""

# ── #180: git's QUOTED PATH FORM must not defeat the anchored security rows ──
# With core.quotepath at its default (true) git emits any path holding a
# non-ASCII byte as "db/sch\303\251ma.sql". The leading `"` breaks every
# ^-anchor and the trailing `"` every $-anchor, so the ANCHORED rows — which are
# precisely the security rows — all missed and the route degraded at EXIT 0,
# with `matched` echoing the filename back so the output looked classified.
# Measured before the fix: the two below derived STANDARD FEATURE / standard,
# and the api one lost codex entirely. Same silent-under-enforcement class as
# #131, reached through the path parser instead of the table parser.
check "quoted .sql still schema"        0 "SCHEMA/MIGRATION" full     false '"db/sch\303\251ma.sql"'
check "quoted root api/ still auth"     0 "AUTH/SECURITY"    full     true  '"api/handl\303\251r.ts"'
check "quoted app/api/ still auth"      0 "AUTH/SECURITY"    full     true  '"apps/web/app/api/caf\303\251/route.ts"'
# the accent sits in a DIFFERENT segment: (^|/)middleware(\.[a-z]+)?$ needs the
# word itself intact, so this pins the $-anchor surviving the trailing quote.
check "quoted path, middleware auth"    0 "AUTH/SECURITY"    full     true  '"apps/w\303\251b/middleware.ts"'
check "quoted migrations/ still schema" 0 "SCHEMA/MIGRATION" full     false '"supabase/migrations/0002_caf\303\251.sql"'
check "quoted .tsx still ui"            0 "UI FEATURE"       none     false '"apps/web/components/Bout\303\266n.tsx"'
check "quoted doc is still typo/doc"    0 "TYPO/DOC"         none     false '"docs/caf\303\251.md"'
# ...and the union still works when only SOME paths arrive quoted — the shape a
# real i18n/fixture diff has. A plain component must not lower the quoted route.
check "plain ui + quoted api -> auth"   0 "AUTH/SECURITY"    full     true  "apps/web/components/Card.tsx" '"apps/web/app/api/r\303\251gler/route.ts"'
# A path git quoted only because it contains a literal `"` (no octal at all).
check "quoted-for-a-dquote path"        0 "STANDARD FEATURE" standard false '"apps/web/lib/say-\"hi\".ts"'
# An UNQUOTED path holding a backslash is passed through verbatim — the decoder
# must not fire on a token that never opened a quote.
check "unquoted backslash untouched"    0 "STANDARD FEATURE" standard false 'apps/web/lib/back\slash.ts'

# ── #180: an UNDECODABLE path FAILS LOUD (exit 3), it never degrades ──
# #131's precedent: a security requirement must not resolve to "not required"
# because of a parse artifact. These are the shapes the decoder refuses rather
# than guess at; each returns exit 3 (cannot resolve), never a route.
check "unterminated quote -> exit 3"    3 - - - '"db/unterminated.sql'
check "unknown escape -> exit 3"        3 - - - '"db/bad\zescape.sql"'
check "octal NUL -> exit 3"             3 - - - '"db/nul\000.sql"'
check "lone trailing backslash -> exit 3" 3 - - - '"db/dangling\"'
check "short octal run -> exit 3"       3 - - - '"db/sh\30.sql"'
# ...and the refusal must not be reachable by an ORDINARY path, or every diff in
# a repo with an accented filename would hard-fail. A quoted path that decodes
# cleanly and matches no risky row takes the documented STANDARD default like any
# other unmatched path — the decode SUCCEEDED, so there is no artifact to fail on.
check "clean quoted path, no rule -> standard" 0 "STANDARD FEATURE" standard false '"apps/web/lib/util\303\251.ts"'

# THE OCTAL IS ACTUALLY DECODED, not merely stripped of its wrapper. Stripping
# the quotes alone repairs the anchoring, so every case above passes under a
# decoder that does nothing else — these two are the only ones that can tell the
# difference, by reading `matched` (which is also the field #180 called out as
# deceptive: it echoed the raw token back and read like a classification).
out=$(printf '%s\n' '"db/sch\303\251ma.sql"' | bash "$SCRIPT" --stdin 2>/dev/null)
if printf '%s' "$out" | grep -q '"matched":\["db/schéma.sql"\]'; then pass=$((pass+1)); else
  fail=$((fail+1)); echo "FAIL: #180 matched must report the DECODED path, got: $out"; fi
out=$(printf '%s\n' '"apps/web/lib/say-\"hi\".ts"' | bash "$SCRIPT" --stdin 2>/dev/null)
if printf '%s' "$out" | grep -q '"matched":\["apps/web/lib/say-\\"hi\\".ts"\]'; then pass=$((pass+1)); else
  fail=$((fail+1)); echo "FAIL: #180 escaped dquote must decode and re-escape for JSON, got: $out"; fi

# ── #180: the GIT-RANGE entry point end-to-end, on a repo git really quotes ──
# The --stdin cases above feed the quoted form by hand. This one makes git
# produce it: RA-03 and RA-06 both call the range form, so the production path
# needs its own case (the round-3 SHOULD_FIX reasoning, applied to #180).
if command -v git >/dev/null 2>&1; then
  QG=$(mktemp -d)
  # `core.quotepath true` is set in the FIXTURE's own config, so the quoting is a
  # property of the fixture and not of the developer's machine. The first cut
  # only ran when the ambient git happened to quote, and printed a note
  # otherwise — so on any machine configured with `core.quotepath=false` it
  # dropped these assertions and still reported `0 failed`. This block uniquely
  # owns the "git list piped through --stdin" case (how RA-02 feeds it), so a
  # skip here was a real hole, not a duplicate.
  ( cd "$QG" && git init -q && git config user.email t@t.co && git config user.name t \
    && git config core.quotepath true \
    && mkdir -p db && printf 'create table x();\n' > "db/schéma.sql" && git add -A && git commit -qm base \
    && printf 'alter table x add c int;\n' >> "db/schéma.sql" && git commit -qam change ) >/dev/null 2>&1
  QRAW=$( cd "$QG" && git diff --name-only HEAD~1..HEAD )
  case "$QRAW" in
    '"'*) out=$(cd "$QG" && bash "$SCRIPT" 'HEAD~1..HEAD' 2>/dev/null); got=$?
          route=$(printf '%s' "$out" | sed -E 's/.*"route":"([^"]*)".*/\1/')
          rigor=$(printf '%s' "$out" | sed -E 's/.*"rigor":"([^"]*)".*/\1/')
          if [ "$got" -eq 0 ] && [ "$route" = "SCHEMA/MIGRATION" ] && [ "$rigor" = "full" ]; then pass=$((pass+1)); else
            fail=$((fail+1)); echo "FAIL: #180 git-range on a quoted path -> SCHEMA/full (got exit=$got route=$route rigor=$rigor)"; fi
          # ...and the same list piped through --stdin, which is how RA-02 feeds it
          out=$(cd "$QG" && git diff --name-only HEAD~1..HEAD | bash "$SCRIPT" --stdin 2>/dev/null); got=$?
          route=$(printf '%s' "$out" | sed -E 's/.*"route":"([^"]*)".*/\1/')
          if [ "$got" -eq 0 ] && [ "$route" = "SCHEMA/MIGRATION" ]; then pass=$((pass+1)); else
            fail=$((fail+1)); echo "FAIL: #180 quoted git list via --stdin -> SCHEMA (got exit=$got route=$route)"; fi ;;
    *) fail=$((fail+1)); echo "FAIL: the fixture forces core.quotepath=true, yet git emitted '$QRAW' — a skip here would test less while reporting green" ;;
  esac
  rm -rf "$QG"
fi

# ── THE OUTPUT MUST BE PARSEABLE JSON — a GATE property, not cosmetics ──────
# admin-merge-gate.sh §4b reads `.requires.rigor` and `.requires.codex` out of
# this JSON with jq and then guards on `[ -n "$DERIVED_RIGOR" ]` and
# `[ "$DERIVED_CODEX" = "true" ]`. When jq cannot parse the document BOTH come
# back empty, both guards go false, and the rigor floor AND the mandatory codex
# check are SILENTLY SKIPPED while every surface still reports success.
#
# Escaping only `\` and `"` was not enough: a raw control byte is illegal inside
# a JSON string, so ONE changed file named with a TAB disarmed the comparison for
# the whole PR — and a branch author picks filenames. Reachable two ways, both
# pinned below: a raw tab straight off --stdin (pre-dates #180) and `\011` in a
# git-quoted path (added by #180's decoder). Found by attacking the fix, not by
# reading it.
json_case() {
  local name="$1" want_rigor="$2"; shift 2
  local out
  out=$(printf '%s\n' "$@" | bash "$SCRIPT" --stdin 2>/dev/null)
  # (a) no RAW control byte survived into the document
  if printf '%s' "$out" | LC_ALL=C grep -q '[[:cntrl:]]'; then
    fail=$((fail+1)); echo "FAIL: $name — a raw control byte reached the JSON: $out"; return
  fi
  # (b) jq — the EXACT reader admin-merge-gate.sh §4b uses — gets the gate fields
  # back. Gated behind `command -v jq` in the first cut, which made every
  # parseability assertion in this file vanish on a jq-less machine while the
  # suite still printed green — and the `hooks` suite declares only `bun` as its
  # required runtime, so nothing upstream caught that either. scripts/test.sh's
  # own rule settles it: an absent runtime is a FAILURE, never a skip, because a
  # skipped suite that prints green is the silent-pass mode this repo exists to
  # eliminate. CI has jq (the `verdict` suite already requires it).
  local got
  if ! command -v jq >/dev/null 2>&1; then
    fail=$((fail+1)); echo "FAIL: $name — jq is absent, so the JSON contract with the merge gate is UNCHECKED (not skipped: see scripts/test.sh's fail-closed-on-missing-tools rule)"; return
  fi
  got=$(printf '%s' "$out" | jq -r '.requires.rigor // "PARSE-FAILED"' 2>/dev/null)
  if [ "$got" != "$want_rigor" ]; then
    fail=$((fail+1)); echo "FAIL: $name — jq read rigor='$got', wanted '$want_rigor' (out: $out)"; return
  fi
  pass=$((pass+1))
}
json_case "raw TAB in a path stays parseable"      full $'db/a\tb.sql'
json_case "octal TAB decodes and stays parseable"  full '"db/a\011b.sql"'
json_case "a raw SOH byte is \\u-escaped"          full $'db/a\001b.sql'
json_case "backslash and dquote still escape"      full 'db/a\b"c.sql'
json_case "an accented decoded path is clean"      full '"db/sch\303\251ma.sql"'
json_case "an ordinary path is unaffected"         standard 'apps/web/lib/helper.ts'
# INVALID UTF-8 — the direction json_case never covered, though every locale_case
# feeds exactly these bytes. `json_esc`'s [[:cntrl:]] guard under LC_ALL=C covers
# 0x00-0x1F and 0x7F, so 0x80-0xFF pass through raw. RFC 8259 requires JSON text
# to be valid UTF-8, so strictly this document is not, and the function's contract
# is stronger than what it delivers. Every consumer tolerates it today (jq
# substitutes U+FFFD), which is a property of the parsers rather than a guarantee
# of ours — so the case pins the behaviour the CONSUMERS depend on (the gate
# fields still read back) rather than claiming validity we do not provide.
json_case "invalid UTF-8 still reads back"        full     '"src/\303(/auth/token.ts"'
json_case "a raw \377 byte still reads back"      full     '"db/a\377b.sql"'
# ...and the ESCAPES ARE THE RIGHT ONES, not merely absent bytes. Deleting the
# control-byte handling entirely would also pass (a) and (b) above if the byte
# were simply dropped, so these read the rendered form.
# `case` rather than grep: the pattern here is dense in backslashes, and getting
# the grep escaping wrong produces a test that cannot fail — which is the defect
# this repo has a whole CI job for.
out=$(printf '%s\n' $'db/a\tb.sql' | bash "$SCRIPT" --stdin 2>/dev/null)
case "$out" in
  *'"matched":["db/a\tb.sql"]'*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: a raw tab must render as the two characters backslash-t, got: $out" ;;
esac
out=$(printf '%s\n' $'db/a\001b.sql' | bash "$SCRIPT" --stdin 2>/dev/null)
case "$out" in
  *'"matched":["db/a\u0001b.sql"]'*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: a raw SOH must render as a \u escape, got: $out" ;;
esac
# A path git quoted because the NAME ITSELF contains double quotes: the decode is
# correct (the quotes are part of the filename) and the re-escaping is correct.
# Its route is STANDARD FEATURE, which is a property of `\.sql$` not matching a
# name that ends in `"` — a table property, not a parser one, so only the decoded
# value is asserted here.
out=$(printf '%s\n' '"\"db/schema.sql\""' | bash "$SCRIPT" --stdin 2>/dev/null)
case "$out" in
  *'"matched":["\"db/schema.sql\""]'*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: a name containing dquotes must round-trip, got: $out" ;;
esac

# ── THE VERDICT MUST NOT DEPEND ON THE CALLER'S LOCALE ──────────────────────
# Every rule is matched with `grep -qiE`, and under a UTF-8 locale grep refuses
# to match ASCII anchors against a string holding an INVALID UTF-8 byte sequence.
# A path is a byte string and an agent controls filenames, so one invalid byte
# silently downgraded every ANCHORED rule — which is every SECURITY rule.
# Measured before the fix, same input, only the locale changed:
#   LC_ALL=C            "src/\303(/auth/token.ts" -> AUTH/SECURITY full codex=true
#   LC_ALL=en_US.UTF-8  "src/\303(/auth/token.ts" -> STANDARD FEATURE   codex=false
# It did NOT reproduce on the developing machine (LANG and LC_ALL both unset);
# CI images normally set C.UTF-8, which does. Found by the cross-model pass.
# These run the script under each locale explicitly rather than trusting the
# environment the suite happens to inherit — the whole point is that the answer
# must not vary with it.
# THE LOCALES MUST ACTUALLY EXIST, or this whole block is theatre. Setting
# LC_ALL to an absent locale makes libc silently fall back to "C" — so the loop
# would test the C locale three times, pass, and certify nothing about the bug it
# exists for, which lives only in the UTF-8 direction. Found by review as the
# same silently-tests-less class this file fixes for the git fixture. Probed once
# here; a machine with NO usable UTF-8 locale FAILS rather than skips, per
# scripts/test.sh's own rule that an absent runtime is a failure and never a skip.
UTF8_LOCALES=""
for _L in en_US.UTF-8 C.UTF-8 en_US.utf8 C.utf8; do
  case "$(LC_ALL="$_L" locale charmap 2>/dev/null)" in
    UTF-8|utf8|UTF8) UTF8_LOCALES="$UTF8_LOCALES $_L" ;;
  esac
done
if [ -n "$UTF8_LOCALES" ]; then pass=$((pass+1)); else
  fail=$((fail+1)); echo "FAIL: no usable UTF-8 locale on this machine — the locale cases below would silently test the C locale three times and certify nothing"; fi

locale_case() {
  local name="$1" want_route="$2" want_codex="$3" path="$4" L out route codex
  for L in C $UTF8_LOCALES; do
    out=$(printf '%s\n' "$path" | LC_ALL="$L" bash "$SCRIPT" --stdin 2>/dev/null)
    route=$(printf '%s' "$out" | sed -E 's/.*"route":"([^"]*)".*/\1/')
    codex=$(printf '%s' "$out" | sed -E 's/.*"codex":(true|false).*/\1/')
    if [ "$route" != "$want_route" ] || [ "$codex" != "$want_codex" ]; then
      fail=$((fail+1)); echo "FAIL: $name under LC_ALL=$L (got $route/codex=$codex, want $want_route/codex=$want_codex)"; return
    fi
  done
  pass=$((pass+1))
}
locale_case "invalid UTF-8 keeps auth/ AUTH"   "AUTH/SECURITY"    true  '"src/\303(/auth/token.ts"'
locale_case "invalid UTF-8 keeps .sql SCHEMA"  "SCHEMA/MIGRATION" false '"db/schema\303(.sql"'
locale_case "invalid UTF-8 keeps .env AUTH"    "AUTH/SECURITY"    true  '"src/\303(/.env"'
locale_case "invalid UTF-8 keeps migrations"   "SCHEMA/MIGRATION" false '"supabase/\303(/migrations/1.sql"'
# ...and a VALID accented path is unchanged in every locale, so the pin above is
# not just asserting "C locale wins" over a case that never worked anyway.
locale_case "valid accented path is stable"    "SCHEMA/MIGRATION" false '"db/sch\303\251ma.sql"'

# ── OCTAL ABOVE \377 IS NOT A BYTE, AND MUST NOT SILENTLY VANISH ────────────
# bash printf yields an EMPTY string for \400+, so the decoder produced a path
# QUIETLY DIFFERENT from its input: measured, `"db/a\400b.sql"` decoded to
# `db/ab.sql` and exited 0. A classifier that answers about a path it invented
# is worse than one that refuses. Cross-model finding.
check "octal above \\377 -> exit 3"   3 - - - '"db/a\400b.sql"'
check "octal \\777 -> exit 3"         3 - - - '"db/a\777b.sql"'
# ...and the boundary still DECODES on the valid side, or the guard would just be
# a stricter version of "reject everything octal".
check "octal \\377 still decodes"     0 "SCHEMA/MIGRATION" full false '"db/a\377b.sql"'
check "octal \\055 still decodes"     0 "SCHEMA/MIGRATION" full false '"db/a\055b.sql"'

# ── THE DECODER IS BOUNDED ─────────────────────────────────────────────────
# It walks one character at a time with string slicing, which is quadratic in
# bash, and `--stdin` is caller-controlled: a 50 KB token was still running after
# a minute in the cross-model pass. PATH_MAX is 4096 (Linux) / 1024 (macOS), so
# the 8192 cap cannot reject anything git could hand us.
LONGP=$(printf '"%s.sql"' "$(printf 'a%.0s' $(seq 1 9000))")
printf '%s\n' "$LONGP" | bash "$SCRIPT" --stdin >/dev/null 2>&1; got=$?
if [ "$got" -eq 3 ]; then pass=$((pass+1)); else
  fail=$((fail+1)); echo "FAIL: an over-long quoted token must exit 3, got $got"; fi
# ...and a token just under the cap is still decoded, so the cap is a bound and
# not a blanket refusal.
OKP=$(printf '"%s.sql"' "$(printf 'a%.0s' $(seq 1 8000))")
out=$(printf '%s\n' "$OKP" | bash "$SCRIPT" --stdin 2>/dev/null); got=$?
route=$(printf '%s' "$out" | sed -E 's/.*"route":"([^"]*)".*/\1/')
if [ "$got" -eq 0 ] && [ "$route" = "SCHEMA/MIGRATION" ]; then pass=$((pass+1)); else
  fail=$((fail+1)); echo "FAIL: an 8000-char quoted path must still decode (got exit=$got route=$route)"; fi

# ── AN UNDECODABLE PATH FAILS **CLOSED** AS WELL AS LOUD ───────────────────
# Exit 3 alone is not enough. admin-merge-gate.sh §4b reads this script as
#     DERIVED_JSON=$(… | bash "$ROUTER" --stdin 2>/dev/null || echo "")
# so the `|| echo ""` swallows the exit code; an exit-3-with-no-stdout arrives as
# EMPTY JSON and BOTH of the gate's guards (`[ -n "$DERIVED_RIGOR" ]` and
# `[ "$DERIVED_CODEX" = "true" ]`) go false, skipping the rigor floor and the
# mandatory codex check entirely. That would have made this PR's refusal WORSE at
# the gate than the degrade it replaced, which at least yielded `standard`.
# Found by the cross-model pass. These drive the gate's OWN expression, not the
# script directly — the bug lives in the composition, so the test must compose.
gate_expr_case() {
  local name="$1" want_rigor="$2" want_codex="$3" path="$4" dj r c
  dj=$(printf '%s\n' "$path" | bash "$SCRIPT" --stdin 2>/dev/null || echo "")
  if command -v jq >/dev/null 2>&1; then
    r=$(printf '%s' "$dj" | jq -r '.requires.rigor // empty' 2>/dev/null)
    c=$(printf '%s' "$dj" | jq -r '.requires.codex // false' 2>/dev/null)
  else
    r=$(printf '%s' "$dj" | sed -nE 's/.*"rigor":"([a-z]*)".*/\1/p')
    c=$(printf '%s' "$dj" | sed -nE 's/.*"codex":(true|false).*/\1/p')
  fi
  if [ "${r:-<empty>}" = "$want_rigor" ] && [ "${c:-<empty>}" = "$want_codex" ]; then pass=$((pass+1)); else
    fail=$((fail+1)); echo "FAIL: $name — through the gate expression got rigor='${r:-<empty>}' codex='${c:-<empty>}', want $want_rigor/$want_codex"; fi
}
gate_expr_case "undecodable escape enforces max"  full     true  '"api/bad\zescape.ts"'
gate_expr_case "out-of-range octal enforces max"  full     true  '"api/a\400b.ts"'
gate_expr_case "unterminated quote enforces max"  full     true  '"db/unterminated.sql'
# ...and a RESOLVABLE path is untouched by the fail-closed path, in both
# directions — otherwise the payload would just be "always demand full".
gate_expr_case "a real auth path is unchanged"    full     true  'apps/web/app/api/pay/route.ts'
gate_expr_case "an ordinary path is unchanged"    standard false 'apps/web/lib/util.ts'
# The payload MARKS ITSELF as a placeholder rather than a derivation, so a reader
# cannot mistake it for a real classification of a file.
out=$(printf '%s\n' '"api/bad\zescape.ts"' | bash "$SCRIPT" --stdin 2>/dev/null)
case "$out" in
  *'"matched":[]'*'"unresolved":true'*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: the fail-closed payload must carry empty matched + unresolved:true, got: $out" ;;
esac
# ...and the OTHER exit-3 cases must NOT invent a requirement: there is no file to
# over-classify, and a full+codex demand on an empty diff is noise, not safety.
out=$(printf '\n' | bash "$SCRIPT" --stdin 2>/dev/null)
if [ -z "$out" ]; then pass=$((pass+1)); else
  fail=$((fail+1)); echo "FAIL: an empty diff must print nothing on stdout, got: $out"; fi

# ── EVERY NAMED ESCAPE BRANCH GETS A CASE ONLY IT CAN SATISFY ──────────────
# The decoder accepts nine escapes; the first cut covered two. Review proved the
# gap by mutation: deleting ALL SEVEN named branches (\a \b \f \n \r \t \v) left
# the suite fully green — and the confirmed control-byte-into-JSON defect lived
# in exactly that untested set. Each case below dies if its own branch is
# removed, because an unknown escape makes unquote_path refuse (exit 3).
# The expected `matched` rendering is asserted too, since a branch that decoded
# to the WRONG byte would still produce a route.
esc_case() {
  local name="$1" input="$2" want_matched="$3" out
  out=$(printf '%s\n' "$input" | bash "$SCRIPT" --stdin 2>/dev/null)
  case "$out" in
    *"\"matched\":[\"$want_matched\"]"*) pass=$((pass+1)) ;;
    *) fail=$((fail+1)); echo "FAIL: $name — wanted matched=[$want_matched], got: $out" ;;
  esac
}
esc_case "\\t decodes to a tab"          '"db/a\tb.sql"'  'db/a\tb.sql'
esc_case "\\a decodes to BEL"            '"db/a\ab.sql"'  'db/a\u0007b.sql'
esc_case "\\b decodes to backspace"      '"db/a\bb.sql"'  'db/a\bb.sql'
esc_case "\\f decodes to form feed"      '"db/a\fb.sql"'  'db/a\fb.sql'
esc_case "\\v decodes to vertical tab"   '"db/a\vb.sql"'  'db/a\u000bb.sql'
esc_case "\\\\ decodes to a backslash"    '"db/a\\\\b.sql"' 'db/a\\\\b.sql'
# \n and \r decode successfully and are then REFUSED, which is a different branch
# from "unknown escape" and had zero coverage of its own. Its comment says a
# "successful" decode there would silently mis-anchor, because grep would see two
# lines — the exact failure class this PR exists to close.
check "decoded newline -> exit 3"    3 - - - '"db/a\nb.sql"'
check "decoded CR -> exit 3"         3 - - - '"db/a\rb.sql"'
check "decoded octal newline -> 3"   3 - - - '"db/a\012b.sql"'
check "decoded octal CR -> exit 3"   3 - - - '"db/a\015b.sql"'
# ...and the empty-decode branch (`[ -n "$out" ] || return 1`), likewise uncovered.
check "an empty quoted token -> 3"   3 - - - '""'
# \057 IS three valid octal digits and DOES decode to a path separator. The
# decoder's comment used to claim it could not; it now says so plainly. Pinned so
# the false invariant cannot come back, and because the resulting path is a real
# reclassification: this ESCALATES, which is the safe direction.
check "octal \\057 decodes to a slash" 0 "AUTH/SECURITY" full true '"api\057handler.ts"'

# (The former duplicate fixture block that lived here is gone: the block above
# now forces `core.quotepath true` in its own repo, so it cannot skip, and it
# additionally owns the pipe-through-`--stdin` assertion this one never had.
# Two fixtures claiming the same ground is how one of them stops being read.)

# `-c core.quotepath=false` on the range read is DEFENCE IN DEPTH and is NOT
# behaviourally discriminable while the decoder is correct: with it, git hands us
# a raw path; without it, git hands us a quoted one and the decoder recovers the
# same path. Both produce identical output, so no input can tell them apart —
# which is the point of a second layer. Pinned STRUCTURALLY, with that reasoning
# stated, rather than left with no assertion at all and no explanation why.
if grep -q "git -c core.quotepath=false diff --no-renames --name-only" "$SCRIPT"; then pass=$((pass+1)); else
  fail=$((fail+1)); echo "FAIL: the git-range read must pass -c core.quotepath=false (defence in depth, #180)"; fi

# ── LEADING/TRAILING WHITESPACE MUST NOT DEFEAT THE ANCHORS ────────────────
# The same evasion #180 closes for quotes, except **git emits these UNQUOTED**,
# so it is reachable through the production git-range path and not only through
# --stdin. Measured before the fix, exit 0 every time:
#   "apps/web/middleware.ts " -> STANDARD FEATURE standard codex=false
#   "db/schema.sql "          -> STANDARD FEATURE standard
#   " api/handler.ts"         -> STANDARD FEATURE (misses ^api/)
# Round-2 review finding, CONFIRMED against real git before it was fixed.
check "trailing space keeps middleware AUTH"  0 "AUTH/SECURITY"    full     true  'apps/web/middleware.ts '
check "trailing space keeps .sql SCHEMA"      0 "SCHEMA/MIGRATION" full     false 'db/schema.sql '
check "leading space keeps ^api/ AUTH"        0 "AUTH/SECURITY"    full     true  ' api/handler.ts'
check "trailing tab keeps .sql SCHEMA"        0 "SCHEMA/MIGRATION" full     false $'db/schema.sql\t'
# ...and through the DECODER, which is the second way in.
check "decoded trailing tab keeps SCHEMA"     0 "SCHEMA/MIGRATION" full     false '"db/schema.sql\011"'
# The trim is for MATCHING ONLY. `matched` must still report the path exactly as
# it arrived, or the output would claim a file the caller never sent — which is
# the deceptive-`matched` complaint #180 opens with, inverted.
out=$(printf '%s\n' 'apps/web/middleware.ts ' | bash "$SCRIPT" --stdin 2>/dev/null)
case "$out" in
  *'"matched":["apps/web/middleware.ts "]'*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: matched must report the UNTRIMMED path, got: $out" ;;
esac
# ...and trimming must not manufacture a route for an ordinary path.
check "a plain .ts is unaffected by trimming" 0 "STANDARD FEATURE" standard false 'apps/web/lib/util.ts'
check "an inner space is NOT trimmed"         0 "STANDARD FEATURE" standard false 'apps/web/lib/my util.ts'

# ── THE RANGE ARGUMENT IS NOT ALLOWED TO BE A GIT OPTION ───────────────────
# `review-adversarial.js` and `codex-review.js` pass `target.slice(6)` straight
# through, so whatever follows `range:` lands as git's first positional argument.
# Without the guard a leading `-` is read as an OPTION, and `git diff
# --output=<path>` truncates and writes an arbitrary file — from a hook whose
# header calls it a pure function with no side effects. Round-2 review finding,
# on a line this change rewrote.
INJ=$(mktemp); printf 'sentinel\n' > "$INJ"
bash "$SCRIPT" "--output=$INJ" >/dev/null 2>&1; got=$?
if [ "$got" -eq 2 ]; then pass=$((pass+1)); else
  fail=$((fail+1)); echo "FAIL: an option-shaped range must be refused with exit 2, got $got"; fi
# ...and the refusal is only worth anything if the file was NOT touched.
if [ "$(cat "$INJ" 2>/dev/null)" = "sentinel" ]; then pass=$((pass+1)); else
  fail=$((fail+1)); echo "FAIL: --output=<file> as a range TRUNCATED the file — the guard did not hold"; fi
rm -f "$INJ"
if bash "$SCRIPT" "-p" >/dev/null 2>&1; then
  fail=$((fail+1)); echo "FAIL: '-p' as a range must not be accepted"; else pass=$((pass+1)); fi
# ...and a legitimate range is untouched by the guard.
if command -v git >/dev/null 2>&1; then
  RG2=$(mktemp -d)
  ( cd "$RG2" && git init -q && git config user.email t@t.co && git config user.name t \
    && mkdir -p db && printf 'x\n' > db/schema.sql && git add -A && git commit -qm base \
    && printf 'y\n' >> db/schema.sql && git commit -qam change ) >/dev/null 2>&1
  out=$(cd "$RG2" && bash "$SCRIPT" 'HEAD~1..HEAD' 2>/dev/null); got=$?
  route=$(printf '%s' "$out" | sed -E 's/.*"route":"([^"]*)".*/\1/')
  if [ "$got" -eq 0 ] && [ "$route" = "SCHEMA/MIGRATION" ]; then pass=$((pass+1)); else
    fail=$((fail+1)); echo "FAIL: an ordinary range must still resolve (got exit=$got route=$route)"; fi
  rm -rf "$RG2"
fi

# ── THE DOCS-PRECEDENCE BRANCH READS THE TRIMMED FORM, AND THAT IS TESTED ──
# Round-3 review proved this line was decorative: reverting the docs-precedence
# grep from `$m` back to `$f` left the suite at 143 passed, 0 failed while
# changing real output. It survived because for `README.md ` BOTH readings end
# at TYPO/DOC — via the precedence branch on `$m`, or via the table's own
# `\.mdx?$` row on `$f`. The two readings only diverge where precedence and the
# table DISAGREE, which is exactly what precedence exists for: a prose doc whose
# PATH contains a risky word.
#   $m (shipped): docs/app/api/login.md  -> TYPO/DOC     (it is markdown)
#   $f (mutant):  docs/app/api/login.md  -> AUTH/SECURITY (the table wins)
check "trailing-space .md under app/api is still a doc" 0 "TYPO/DOC" none false 'docs/app/api/login.md '
check "trailing-space LICENSE is still a doc"           0 "TYPO/DOC" none false 'apps/api/LICENSE '
# ...and the security property precedence must NOT lower is unchanged: a real
# server route under docs/ still escalates, trailing byte or not.
check "trailing-space route under docs/ still auth"     0 "AUTH/SECURITY" full true 'docs/app/api/login.ts '

# ── THE TRIM IS LEADING/TRAILING ONLY, AND THAT IS TESTED TOO ───────────────
# `check "an inner space is NOT trimmed"` above cannot detect over-trimming: its
# expectation is satisfied identically whether the trim is leading/trailing-only
# or strips every space in the path. This one CAN — stripping all whitespace
# would splice `app/ api/` into `app/api/` and escalate it to AUTH/SECURITY.
check "an inner space must NOT splice app/api" 0 "STANDARD FEATURE" standard false 'apps/web/app/ api/x.ts'

# ── THE TRIM IS BYTE-CLASS, NOT THE ASCII SPACE CLASS ──────────────────────
# The first cut trimmed `[[:space:]]`, which under LC_ALL=C is ASCII-only — so a
# trailing NBSP walked back through the hole the trim exists to close. Round-3
# MUST_FIX. `[[:graph:]]` is 0x21-0x7E, so "not graph" is one class covering
# space, every control byte, and every byte >= 0x80.
check "trailing NBSP keeps .sql SCHEMA"      0 "SCHEMA/MIGRATION" full     false $'db/schema.sql\xc2\xa0'
check "trailing NBSP keeps middleware AUTH"  0 "AUTH/SECURITY"    full     true  $'apps/web/middleware.ts\xc2\xa0'
check "trailing EM SPACE keeps .sql SCHEMA"  0 "SCHEMA/MIGRATION" full     false $'db/schema.sql\xe2\x80\x83'
check "trailing control byte keeps SCHEMA"   0 "SCHEMA/MIGRATION" full     false $'db/schema.sql\x01'
check "leading NBSP keeps ^api/ AUTH"        0 "AUTH/SECURITY"    full     true  $'\xc2\xa0api/handler.ts'
# ...and a path whose name legitimately ENDS in a non-ASCII character is not
# mangled into a different route — no rule ends in a non-ASCII byte, so trimming
# one can only expose an ASCII suffix, never hide one.
check "a name ending in an accent is stable" 0 "STANDARD FEATURE" standard false $'db/caf\xc3\xa9'

# ── THE ENFORCEMENT TIER (#250, #287) ──────────────────────────────────────
# Before these rows a diff touching nothing but the guards derived
# STANDARD FEATURE / standard / codex:false — the depth a copy change gets.
check "a hook is full rigor + codex"          0 "STANDARD FEATURE" full true '.claude/hooks/admin-merge-gate.sh'
check "an executable workflow likewise"       0 "STANDARD FEATURE" full true '.claude/workflows/review-adversarial.js'
check "the ci dir likewise"                   0 "STANDARD FEATURE" full true '.claude/ci/check-something.sh'

# THE HEADLINE CASE. The classifier was not on its own list, so a change that
# broke classification was reviewed under the classification it had just
# broken — the derived route is read by admin-merge-gate condition 4, by
# review-adversarial.js (#119) and by build-rules-digest.sh.
check "THE CLASSIFIER IS ON ITS OWN LIST"     0 "STANDARD FEATURE" full true '.claude/hooks/route-from-diff.sh' '.claude/hooks/route-table.tsv'

# THE ROUTE STAYS STANDARD FEATURE — the money-row shape. If a later edit
# "upgrades" these rows to AUTH/SECURITY this case fails, which is the point:
# AUTH/SECURITY additionally forbids scoped re-review (rounds 2+ re-review the
# FULL range every round), and that cost was weighed and declined in #250.
check "the ROUTE is not escalated to AUTH"    0 "STANDARD FEATURE" full true '.claude/hooks/git-doctrine-guard.sh'

# UNION, both directions. A hook beside a doc keeps full+codex (max rigor
# wins); a hook beside real auth code still RANKS AUTH/SECURITY (rank wins).
check "hook + doc keeps full+codex"           0 "STANDARD FEATURE" full true '.claude/hooks/admin-merge-gate.sh' 'docs/manual/index.html'
check "hook + auth still ranks AUTH/SECURITY" 0 "AUTH/SECURITY"    full true '.claude/hooks/admin-merge-gate.sh' 'src/auth/login.ts'

# THE DOT IS ESCAPED, AND THESE ARE THE CASES THAT PROVE IT. Written first as
# `(^|/).claude/hooks/`, where the bare dot matches ANY character.
#
# THE FIRST LOOKALIKE WRITTEN HERE DID NOT DISCRIMINATE, and a mutation run
# caught it rather than review. `vendor/myclaude/hooks/x.sh` derives standard
# under BOTH spellings: the bare dot needs a slash, then EXACTLY ONE character,
# then `claude/` — and `my` is two. The case looked like it pinned the escape
# and pinned nothing. It is kept below precisely because it is the near-miss.
#
# A ONE-character prefix is what the bare dot actually admits, so these two
# fail if the backslash is ever dropped:
check "one-char prefix does NOT escalate"     0 "STANDARD FEATURE" standard false 'vendor/xclaude/hooks/y.sh'
check "...nor at the start of the path"       0 "STANDARD FEATURE" standard false 'Xclaude/hooks/z.sh'
# ...and the two-char near-miss, kept as the documented non-discriminator:
check "a longer lookalike also does not"      0 "STANDARD FEATURE" standard false 'vendor/myclaude/hooks/x.sh'

# THE EXCLUSIONS ARE A DECISION, PINNED SO WIDENING THEM IS DELIBERATE.
# scripts/ and .github/workflows/ were weighed in #250 and left ordinary:
# a CI-job deletion is consequential, but both are edited in nearly every
# infrastructure PR here and no pattern separates the enforcement half of
# scripts/ without enumerating. If a later change includes them, these two
# cases fail and someone re-reads the reasoning instead of inheriting it.
check "scripts/ stays ordinary (by decision)" 0 "STANDARD FEATURE" standard false 'scripts/check-vend-manifest.ts'
check ".github/ stays ordinary (by decision)" 0 "STANDARD FEATURE" standard false '.github/workflows/validate.yml'

# ── #390: THE REST OF THE ENFORCEMENT TIER ───────────────────────────────────
# The three rows above (hooks/, workflows/, ci/) are now ONE anchored prefix,
# because enumerating the subdirectories is what left the rest out. Found
# downstream in liquid-acre-wallet; every path below derived standard/no-codex
# before the row, and the first three are the ones that pick the reviewer:
# settings.json REGISTERS EVERY HOOK, launch-state selects the review MODEL,
# integration-mode selects WHERE the deep review runs.
check "settings.json is enforcement"          0 "STANDARD FEATURE" full true '.claude/settings.json'
check "the launch-state marker likewise"      0 "STANDARD FEATURE" full true '.claude/launch-state'
check "the integration-mode marker likewise"  0 "STANDARD FEATURE" full true '.claude/integration-mode'
check "the lane driver likewise"              0 "STANDARD FEATURE" full true '.claude/sandcastle/lane-dispatch.js'
# ...and the three collapsed rows still behave exactly as before.
check "hooks/ unchanged by the collapse"      0 "STANDARD FEATURE" full true '.claude/hooks/admin-merge-gate.sh'
check "workflows/ unchanged by the collapse"  0 "STANDARD FEATURE" full true '.claude/workflows/review-adversarial.js'
check "ci/ unchanged by the collapse"         0 "STANDARD FEATURE" full true '.claude/ci/check-something.sh'

# ── #390: DOCS PRECEDENCE DOES NOT REACH EXECUTABLE POLICY ───────────────────
# A SKILL.md is not prose about a skill, it IS the skill. Docs precedence
# returns BEFORE the table loop, so these derived TYPO/DOC / `none` no matter
# what rows exist — a PR rewriting what /deep-review does owed no review at all.
# THE ROW ALONE DOES NOT FIX THIS, which is why both halves ship together: if
# the exemption in route-from-diff.sh is reverted, these two fail while every
# non-.md case above still passes.
check "a SKILL.md is executable policy"       0 "STANDARD FEATURE" full true '.claude/skills/deep-review/SKILL.md'
check "an agent contract likewise"            0 "STANDARD FEATURE" full true '.claude/agents/lane-implementer.md'

# THE EXEMPTION IS SCOPED, AND THESE ARE THE CASES THAT PROVE IT. It covers
# skills/ and agents/ ONLY — the directories whose .md files are LOADED AND
# EXECUTED AS INSTRUCTIONS. Prose about the machinery stays documentation.
# Measured over 300 commits: the narrow form newly escalates 4 commits and zero
# genuine docs; a blanket (^|/)\.claude/ form escalates 6 and sweeps in the
# README below. Cheaper AND more accurate, so there was no trade to make.
check "a README in the tier is still a doc"   0 "TYPO/DOC"         none  false '.claude/workflows/README.md'
# The case docs precedence was WRITTEN for must not regress: a doc under an
# api/ path must not inherit AUTH/codex from the word `api`.
check "docs/api/ still does not inherit AUTH" 0 "TYPO/DOC"         none  false 'docs/api/overview.md'
# ...and the anchoring still holds for the .md path, exactly as for the .sh one:
# a one-character prefix is what a bare dot would admit.
check "one-char prefix .md does NOT escalate" 0 "TYPO/DOC"         none  false 'vendor/xclaude/skills/a.md'
check "a lookalike agents/ .md does not"      0 "TYPO/DOC"         none  false 'vendor/myclaude/agents/x.md'
# UNION: a SKILL.md beside a plain doc keeps full+codex (max rigor wins).
check "SKILL.md + doc keeps full+codex"       0 "STANDARD FEATURE" full  true  '.claude/skills/hardhat/SKILL.md' 'README.md'

# ── #324: `none`, and the union property that keeps it from spreading ─────────
#
# The danger of adding a level BELOW the old floor is not that docs derive it —
# that is the feature — but that it LEAKS onto diffs that should still be
# reviewed. The union takes the MAX, so every case below asks the same question
# from a different direction: can a docs or UI file DRAG a diff down?
check "docs-only derives none"        0 "TYPO/DOC"         none     false "docs/guide.md"
check "ui-only derives none"          0 "UI FEATURE"       none     false "apps/web/components/Btn.tsx"
check "docs+ui is still none"         0 "UI FEATURE"       none     false "README.md" "apps/web/components/Btn.tsx"
# A file matching NO row is the catch-all, and its `standard` floor must survive
# the rank renumber that inserted `none` at the bottom. This is the case that
# would break if the floor were pinned to a literal rank instead of rigor_rank.
check "docs+unmatched -> standard"    0 "STANDARD FEATURE" standard false "README.md" "apps/web/lib/util.ts"
check "ui+unmatched -> standard"      0 "UI FEATURE"       standard false "apps/web/components/Btn.tsx" "apps/web/lib/util.ts"
# ...and the two directions that must still reach the top of the scale.
check "docs+api -> full+codex"        0 "AUTH/SECURITY"    full     true  "README.md" "apps/api/v1/login.ts"
check "docs+sql -> full"              0 "SCHEMA/MIGRATION" full     false "README.md" "db/schema.sql"
check "docs+money -> full+codex"      0 "STANDARD FEATURE" full     true  "README.md" "src/payouts/compute.ts"
check "ui+hooks -> full+codex"        0 "UI FEATURE"       full     true  "apps/web/components/Btn.tsx" ".claude/hooks/route-from-diff.sh"
# A doc under a money-named path is still a doc (docs precedence), but it must
# not pull the WHOLE diff down when a real money file is present.
check "money doc alone is none"       0 "TYPO/DOC"         none     false "docs/payments/overview.md"

# ── #594: payout and issuance words (Liquid Manzana field finding) ───────────
# The three field paths: each derived STANDARD FEATURE / standard / no codex.
check "#594 distribution service is money"   0 "STANDARD FEATURE" full true "backend/admin-back/app/services/distribution_service.py"
check "#594 tranche distributions is money"  0 "STANDARD FEATURE" full true "backend/admin-back/app/services/tranche_distributions.py"
check "#594 tranche alone is money"          0 "STANDARD FEATURE" full true "backend/app/models/tranche.py"
check "#594 dividend is money"               0 "STANDARD FEATURE" full true "backend/app/services/dividend_calc.py"
check "#594 redemption is money"             0 "STANDARD FEATURE" full true "backend/app/services/redemption_queue.py"
check "#594 redeem (camelCase) is money"     0 "STANDARD FEATURE" full true "src/lib/redeemVoucher.ts"
check "#594 issuance is money"               0 "STANDARD FEATURE" full true "backend/app/services/issuance_readiness.py"
# `ledger` lost its segment-start anchor: these two matched nothing before.
check "#594 ledger inside a basename"        0 "STANDARD FEATURE" full true "backend/app/services/account_ledger.py"
check "#594 ledger inside a compound"        0 "STANDARD FEATURE" full true "backend/app/dao/tx_ledger_dao.py"
check "#594 ledger at a segment start (as before)" 0 "STANDARD FEATURE" full true "backend/app/ledger/post.py"
# `mint` is bounded: it and mints / minted / minting / mintable stand alone between non-letters.
check "#594 mint_status is money"            0 "STANDARD FEATURE" full true "backend/app/services/mint_status.py"
check "#594 asset-mint dir is money"         0 "STANDARD FEATURE" full true "contracts/asset-mint/deploy.py"
check "#594 mints table is money"            0 "STANDARD FEATURE" full true "backend/app/models/mints.py"
check "#594 minting is money"                0 "STANDARD FEATURE" full true "backend/app/services/minting_worker.py"
check "#594 minted (camelCase) is money"     0 "STANDARD FEATURE" full true "src/lib/assetMinted.ts"
# camelCase is covered by the humped form the router also matches.
check "#594 assetMint (camelCase) is money"  0 "STANDARD FEATURE" full true "src/lib/assetMint.ts"
check "#594 mintAsset (camelCase) is money"  0 "STANDARD FEATURE" full true "src/lib/mintAsset.ts"
# THE CONTROL THE BOUND EXISTS FOR: a bare `mint` matched every admin + capital-T
# name, case-insensitively. These must stay ordinary work.
check "#594 adminTools is NOT money"         0 "STANDARD FEATURE" standard false "apps/web/lib/adminTools.ts"
check "#594 adminTypes is NOT money"         0 "STANDARD FEATURE" standard false "frontend/src/adminTypes.ts"
# adMINTABLE: `mintable` was unbounded in the first cut of the row, and this is one
# of the commonest file names there is. .ts and .tsx, because the routes differ.
check "#594 adminTable.tsx is NOT money"     0 "UI FEATURE"       none     false "frontend/src/adminTable.tsx"
check "#594 adminTable.ts is NOT money"      0 "STANDARD FEATURE" standard false "frontend/src/adminTable.ts"
check "#594 mintable alone is money"         0 "STANDARD FEATURE" full     true  "contracts/mintable.py"
check "#594 isMintable (camelCase) is money" 0 "STANDARD FEATURE" full     true  "src/lib/isMintable.ts"
# The same cross-seam match in two other rows: knowLEDGERepo and shaREDEMPTyState.
check "#594 knowledgeRepo is NOT money"      0 "STANDARD FEATURE" standard false "src/lib/knowledgeRepo.ts"
check "#594 acknowledgeRequest is NOT money" 0 "STANDARD FEATURE" standard false "src/lib/acknowledgeRequest.ts"
check "#594 sharedEmptyState is NOT money"   0 "UI FEATURE"       none     false "apps/web/lib/sharedEmptyState.tsx"
check "#594 filteredEmpty is NOT money"      0 "STANDARD FEATURE" standard false "src/lib/filteredEmpty.ts"
# ...and what the ledger exclusion must keep: a run-on, a w before it, both seams.
check "#594 subledger run-on is money"       0 "STANDARD FEATURE" full     true  "backend/app/subledger.py"
check "#594 cashflowledger run-on is money"  0 "STANDARD FEATURE" full     true  "backend/app/cashflowledger.py"
check "#594 newledger run-on is money"       0 "STANDARD FEATURE" full     true  "backend/app/newledger.py"
check "#594 nowLedger (camelCase) is money"  0 "STANDARD FEATURE" full     true  "src/lib/nowLedger.ts"
check "#594 minTime is NOT money"            0 "STANDARD FEATURE" standard false "apps/web/lib/minTime.ts"
check "#594 varmint is NOT money"            0 "STANDARD FEATURE" standard false "apps/web/lib/varmint.ts"
# The stated dead zone of the bound, pinned so it is a decision and not a surprise.
check "#594 lowercase run-on assetmint is the known miss" 0 "STANDARD FEATURE" standard false "src/lib/assetmint.py"
# Accepted over-match, pinned so loosening or tightening it is a visible choice.
check "#594 distributed_cache escalates (accepted)"   0 "STANDARD FEATURE" full true "backend/app/infra/distributed_cache.py"
check "#594 redistribute_layout escalates (accepted)" 0 "UI FEATURE"       full true "frontend/src/redistribute_layout.tsx"
check "#594 minTable escalates (accepted)"            0 "STANDARD FEATURE" full true "src/lib/minTable.ts"
check "#594 pledgeRoute escalates (accepted)"         0 "STANDARD FEATURE" full true "src/lib/pledgeRoute.ts"
# Docs precedence is unchanged: a doc under a payout-named path is still a doc.
check "#594 distribution doc alone is none"  0 "TYPO/DOC" none false "docs/distributions/overview.md"
# A neighbour that shares no word stays where it was (lifecycle_service.py is
# project-specific and stays a local row, per the issue).
check "#594 lifecycle_service stays standard" 0 "STANDARD FEATURE" standard false "backend/admin-back/app/services/lifecycle_service.py"

# ── #349: MONEY scope ─────────────────────────────────────────────────────────
#
# The cases above already pin the DEFAULT — canon declares no MONEY-SCOPE, so the
# money vocabulary fires everywhere exactly as before. That is the property that
# matters most here: a fork must not lose money enforcement by upgrading, so the
# whole suite passing UNCHANGED is the control on this feature being inert until
# opted into.
#
# These cases drive a FIXTURE table via $ROUTE_TABLE to exercise the opted-in path.
scope_tbl="$(mktemp -d)/rt.tsv"
printf '%s\t%s\t%s\t%s\n' \
  '^(backend|supporting)/' 'MONEY-SCOPE' 'none'     'false' \
  'wallet'                 'MONEY'       'full'     'true'  \
  '(^|/)payment'           'MONEY'       'full'     'true'  \
  'paymaster'              'MONEY'       'full'     'true'  \
  '\.tsx$'                 'UI FEATURE'  'none'     'false' \
  '(^|/)auth/'             'AUTH/SECURITY' 'full'   'true'  \
  > "$scope_tbl"

scheck() { # name expected_route expected_rigor expected_codex paths...
  local name="$1" wr="$2" wg="$3" wc="$4"; shift 4
  local out route rigor codex
  out=$(printf '%s\n' "$@" | ROUTE_TABLE="$scope_tbl" bash "$SCRIPT" --stdin 2>/dev/null)
  route=$(printf '%s' "$out" | sed -E 's/.*"route":"([^"]*)".*/\1/')
  rigor=$(printf '%s' "$out" | sed -E 's/.*"rigor":"([^"]*)".*/\1/')
  codex=$(printf '%s' "$out" | sed -E 's/.*"codex":(true|false).*/\1/')
  if [ "$route" = "$wr" ] && [ "$rigor" = "$wg" ] && [ "$codex" = "$wc" ]; then pass=$((pass+1)); else
    fail=$((fail+1)); echo "FAIL: $name (got $route/$rigor/$codex; want $wr/$wg/$wc)"; fi
}

# THE DISCRIMINATING PAIR (#349's own acceptance test). Both must move, and they
# must move in OPPOSITE directions — if they still route identically the change
# did nothing, and if the money handler drops below full it is a regression.
scheck "scope: frontend wallet slice is NOT money"  "STANDARD FEATURE" standard false "frontend/apps/marketplace/src/redux/wallet/index.ts"
scheck "scope: backend wallet_service IS money"     "STANDARD FEATURE" full     true  "backend/paymaster/app/services/wallet_service.py"
# The UNDER-match direction: a fork adds its own vocabulary row and its payment
# service routes as money — the manzana `paymaster` case.
scheck "scope: paymaster row closes the under-match" "STANDARD FEATURE" full    true  "backend/paymaster/app/dao/nft_dao.py"
# Scope must not leak into unrelated routes.
scheck "scope: frontend tsx unaffected"             "UI FEATURE"       none     false "frontend/src/Btn.tsx"
scheck "scope: auth still escalates out of scope"   "AUTH/SECURITY"    full     true  "frontend/src/auth/login.ts"
# A cosmetic file under a money-named dir OUTSIDE scope must not pull codex...
scheck "scope: css under frontend wallet/ is cheap" "STANDARD FEATURE" standard false "frontend/app/dashboard/wallet/page.module.css"
# ...while the SAME basename inside scope still does.
scheck "scope: same file inside scope is money"     "STANDARD FEATURE" full     true  "backend/app/dashboard/wallet/page.module.css"
# UNION: one in-scope money file drags the whole diff to full+codex.
scheck "scope: union — one money file wins"         "UI FEATURE"       full     true  "frontend/src/Btn.tsx" "backend/svc/wallet.py"

# ── #255: the `rls` row, measured against a REAL corpus ──────────────────────
#
# #150 anchored this row from bare `rls` to `(^|[/_.-])rls`, and the residual was
# documented from ONE hand-authored example plus four produced by an outside model.
# None of it was measured against real RLS code, because the 68,395-path corpus that
# justified the anchor was three node_modules trees — which contain ZERO RLS policy
# code, so it could only ever prove the false-positive half.
#
# #255 built the missing half: 5,314 tracked paths from five real Supabase projects
# (liquid-acre-wallet, liquid-manzana, liquid-acre-marketplace, liquid-referrals,
# liquidlabs-wallet). RLS-defining files were found by CONTENT — grepping for
# `ROW LEVEL SECURITY` / `CREATE POLICY` / `ENABLE ROW LEVEL` / `DROP POLICY` — and
# NOT by grepping paths for `rls`, because selecting true positives with the pattern
# under test can only ever find what that pattern already matches.
#
# RESULT: 29 real RLS-defining files, every one a .sql migration.
#   matched by anchored (^|[/_.-])rls :  3
#   matched by BARE rls (pre-#150)    :  3   <- IDENTICAL
#   matched by neither                : 26
# The anchor costs ZERO true positives on real RLS code. #150 was right.

# FALSE POSITIVES — the 22 that motivated #150 were prose in a comment and pinned by
# NOTHING. These are the shapes from that measurement; each must stay out of AUTH.
check "rls FP: urls.ts is not auth"          0 "STANDARD FEATURE" standard false "src/utils/urls.ts"
check "rls FP: whirls.css is not auth"       0 "UI FEATURE"       none     false "styles/whirls.css"
check "rls FP: URLSearchParams is not auth"  0 "STANDARD FEATURE" standard false "lib/URLSearchParams.js"
check "rls FP: data-urls dir is not auth"    0 "STANDARD FEATURE" standard false "vendor/data-urls/index.js"
# THE VITE CONTENT HASH, which is the sharpest of the 22: matching is case-insensitive,
# so `index.BDwrLSGN.js` contains `rLS` and bare `rls` escalated an ordinary build
# artifact to the most expensive review canon has.
check "rls FP: a Vite content hash"          0 "STANDARD FEATURE" standard false "dist/assets/index.BDwrLSGN.js"

# TRUE POSITIVES — real filenames from the corpus, not invented.
check "rls TP: real users_rls migration"     0 "AUTH/SECURITY" full true "supabase/migrations/20260514134453_users_rls_write_policies.sql"
check "rls TP: real insert_rls_policy"       0 "AUTH/SECURITY" full true "supabase/migrations/20260608140244_transactions_add_insert_rls_policy.sql"
check "rls TP: real rls_policies migration"  0 "AUTH/SECURITY" full true "supabase/migrations/20260720190000_rls_policies.sql"

# ⚠️ THE MEASURED RESIDUAL, PINNED AS CURRENT BEHAVIOUR SO IT IS VISIBLE (#255 AC4).
# 26 of 29 real RLS-defining files carry no `rls` token anywhere in the path — they are
# named for the TABLE they create, and the policy is in the body. No filename pattern
# reaches them, anchored or bare. They are not unreviewed: `\.sql$` and
# `(^|/)migrations/` give them SCHEMA/MIGRATION at FULL rigor, so #324's rule runs the
# adversarial review. What they do not get is the mandatory cross-model pass, because
# SCHEMA/MIGRATION carries codex=false by design and the `rls` row is what would add it.
# These cases exist so that stays a stated decision rather than a discovery.
check "rls residual: real RLS migration, no rls in name" 0 "SCHEMA/MIGRATION" full false "supabase/migrations/20260512194829_create_users.sql"
check "rls residual: another, policy is in the body"     0 "SCHEMA/MIGRATION" full false "supabase/migrations/20260701160000_create_reserves.sql"

# camelCase RLS — #255's four motivating cases. They were pinned STANDARD (a known
# residual) while the only fix on offer was WIDENING THE ROW toward shapes no corpus
# project used. #541 (/codex-review of #562) changed the mechanism instead: the router
# also matches every path with `-` at each lower->Upper hump (HUMPFORM in
# route-from-diff.sh), so a capital is a boundary for every [/_.-]-bounded row. That
# changed 0 derivations over 7,822 real paths, so it costs nothing measured, and it
# can only add review. These four now derive AUTH, which is what an RLS file should
# get. Re-pinned with the conductor's sign-off (Lettuce Codex 5.0, 2026-10-07).
check "rls camelCase: userRlsPolicy"          0 "AUTH/SECURITY" full true "src/db/userRlsPolicy.ts"
check "rls camelCase: tenantRLS"              0 "AUTH/SECURITY" full true "src/db/tenantRLS.ts"
check "rls camelCase: withRls"                0 "AUTH/SECURITY" full true "src/db/withRls.ts"
check "rls camelCase: enableRls"              0 "AUTH/SECURITY" full true "src/db/enableRls.ts"
# The hump form must not manufacture an rls token from an interior: `Urls` splits
# nowhere (no lower->Upper seam before the r), so it stays out.
check "rls NM: getUrls is not rls"            0 "STANDARD FEATURE" standard false "src/lib/getUrlsHelper.ts"

# ── AUTH BOUNDARIES THE FRAMEWORK NAMES (2026-09-26, Liquid Acre Admin AUTH-03) ──
# Every TRUE POSITIVE below is a real path from the eight-repo LiquidTeams corpus the
# route-table comment measures, not an invented one (OBS-162); the near-misses are the
# collisions each row was argued against. Before this change the reported file derived
# STANDARD FEATURE / standard / codex:false: `(^|/)auth/` cannot see `(auth)/`.
A="AUTH/SECURITY"
check "auth grp: THE REPORTED FILE (session-issuing action)" 0 "$A" full true "src/app/(auth)/login/actions.ts"
check "auth grp: its page.tsx (was UI/none)"      0 "$A" full true "src/app/(auth)/login/page.tsx"
check "auth grp: mfa action under the group"      0 "$A" full true "src/app/(auth)/login/mfa/actions.ts"
check "auth grp: no-access page"                  0 "$A" full true "src/app/(auth)/no-access/page.tsx"
check "auth grp: monorepo (auth)/signin form"     0 "$A" full true "apps/admin/app/(auth)/signin/signin-form.tsx"
check "auth grp: manzana (login)/verify_email"    0 "$A" full true "frontend/apps/marketplace/src/app/(login)/verify_email/content.tsx"
check "auth grp: manzana (login)/restore"         0 "$A" full true "frontend/apps/marketplace/src/app/(login)/restore/page.tsx"
check "auth grp: (sign-up) group"                 0 "$A" full true "src/app/(sign-up)/page.tsx"
check "auth grp: (signin) group"                  0 "$A" full true "src/app/(signin)/page.tsx"
check "auth grp: (authentication) group"          0 "$A" full true "src/app/(authentication)/page.tsx"
check "auth grp: actions.js variant"              0 "$A" full true "src/app/(auth)/login/actions.js"
check "auth grp: actions.mjs variant"             0 "$A" full true "src/app/(auth)/login/actions.mjs"
check "auth grp: actions/ directory"              0 "$A" full true "src/app/(auth)/login/actions/index.ts"
check "auth grp: case-insensitive (Auth)"         0 "$A" full true "src/app/(Auth)/login/actions.ts"
# near-misses: the parentheses ARE the anchor, so a group whose name merely STARTS
# with auth, and a word containing it, must not escalate.
check "auth grp NM: (marketing)/author/actions"   0 "STANDARD FEATURE" standard false "src/app/(marketing)/author/actions.ts"
check "auth grp NM: (authors) group page"         0 "UI FEATURE" none false "src/app/(authors)/page.tsx"
check "auth grp NM: (auth-flow) group page"       0 "UI FEATURE" none false "src/app/(auth-flow)/page.tsx"
check "auth grp NM: oauthor.ts"                   0 "STANDARD FEATURE" standard false "src/lib/oauthor.ts"
check "auth grp NM: docs note is still a doc"     0 "TYPO/DOC" none false "docs/auth-notes.md"
check "auth grp NM: behind-auth group CONTENTS"   0 "UI FEATURE" none false "src/app/(protected)/dashboard/page.tsx"
check "auth grp NM: manzana (privat) portfolio"   0 "UI FEATURE" none false "frontend/apps/marketplace/src/app/(privat)/portfolio/page.tsx"
check "auth grp NM: (account) group settings"     0 "UI FEATURE" none false "src/app/(account)/settings/page.tsx"
# union: the reported path beside UI and docs still derives AUTH.
check "auth grp union: action + ui + doc"         0 "$A" full true "src/app/(auth)/login/actions.ts" "src/components/Btn.tsx" "README.md"
check "auth grp union: page + plain lib"          0 "$A" full true "src/app/(auth)/login/page.tsx" "src/lib/util.ts"

# ② auth-flow SEGMENTS under a routing root, no group.
check "auth seg: referrals app/login/actions.ts"  0 "$A" full true "apps/admin/app/login/actions.ts"
check "auth seg: app/forgot-password page"        0 "$A" full true "apps/marketplace/app/forgot-password/page.tsx"
check "auth seg: app/reset-password page"         0 "$A" full true "apps/marketplace/app/reset-password/page.tsx"
check "auth seg: app/signup page"                 0 "$A" full true "apps/marketplace/app/signup/page.tsx"
check "auth seg: pages router login.tsx file"     0 "$A" full true "src/pages/login.tsx"
check "auth seg: pages router sign-in.js file"    0 "$A" full true "pages/sign-in.js"
check "auth seg: remix flat route"                0 "$A" full true "app/routes/_auth.login.tsx"
# /codex-review on #439 round 2 (HIGH): flat-route CHILDREN of a login segment.
check "auth seg: remix flat child _index"         0 "$A" full true "app/routes/_auth.login._index.tsx"
check "auth seg: remix flat child profile"        0 "$A" full true "app/routes/_auth.login.profile.tsx"
check "auth seg: remix pathless _auth layout"     0 "$A" full true "app/routes/_auth.tsx"
check "auth seg: pages/auth.tsx file form"        0 "$A" full true "pages/auth.tsx"
check "auth seg NM: pages/author.tsx"             0 "UI FEATURE" none false "pages/author.tsx"
check "auth seg NM: remix _authors route"         0 "UI FEATURE" none false "app/routes/_authors.tsx"
# round 3: the dotted form is a routes/ convention, not every app/ descendant.
check "auth seg NM: app helper form.login.test"   0 "UI FEATURE" none false "src/app/components/form.login.test.ts"
check "auth seg NM: app/editor/callback.ts"       0 "STANDARD FEATURE" standard false "src/app/editor/callback.ts"
check "auth seg: express routes/login.ts"         0 "$A" full true "src/routes/login.ts"
check "auth seg: sveltekit server load"       0 "$A" full true "src/routes/login/+page.server.ts"
check "auth seg: app/callback route handler"      0 "$A" full true "src/app/callback/route.ts"
check "auth seg: settings/mfa page"               0 "$A" full true "src/app/settings/mfa/page.tsx"
check "auth seg: logout route"                    0 "$A" full true "src/app/logout/route.ts"
# near-misses: real paths from the corpus that carry the word but are not the segment.
check "auth seg NM: signup-destination (real)"    0 "STANDARD FEATURE" standard false "apps/admin/lib/leads/signup-destination.ts"
check "auth seg NM: login_banner model (real)"    0 "STANDARD FEATURE" standard false "backend/admin-back/app/models/login_banner.py"
check "auth seg NM: KYC verify page (real)"       0 "UI FEATURE" none false "apps/marketplace/app/dashboard/verify/email/page.tsx"
check "auth seg NM: LoginButton component"        0 "UI FEATURE" none false "src/components/LoginButton.tsx"
check "auth seg NM: register-interest page"       0 "UI FEATURE" none false "src/app/register-interest/page.tsx"
check "auth seg NM: referral lead action (real)"  0 "STANDARD FEATURE" standard false "apps/admin/app/join/[code]/actions.ts"
check "auth seg NM: settings action (real)"       0 "STANDARD FEATURE" standard false "apps/marketplace/lib/settings/actions.ts"
check "auth seg NM: login view outside app/ (real)" 0 "UI FEATURE" none false "frontend/apps/admin/src/views/Login/index.tsx"

# ③ a route group's ROOT layout, whatever the group is called — measured by content.
check "grp layout: manzana (privat) gate (real)"  0 "$A" full true "frontend/apps/marketplace/src/app/(privat)/layout.tsx"
check "grp layout: admin (panel) gate (real)"     0 "$A" full true "src/app/(panel)/layout.tsx"
check "grp layout: referrals (admin) gate (real)" 0 "$A" full true "apps/admin/app/(admin)/layout.tsx"
check "grp layout: .js variant"                   0 "$A" full true "app/(dashboard)/layout.js"
# the accepted over-match, pinned so nobody reads it as a group-NAME match:
check "grp layout: (authors) layout escalates"    0 "$A" full true "src/app/(authors)/layout.tsx"
check "grp layout NM: nested page in the group"   0 "UI FEATURE" none false "src/app/(panel)/settings/page.tsx"
check "grp layout NM: non-group layout"           0 "UI FEATURE" none false "src/app/dashboard/layout.tsx"
check "grp layout NM: root app layout"            0 "UI FEATURE" none false "src/app/layout.tsx"
# /codex-review on #439: a parenthesised dir outside app/ is not a route group.
check "grp layout NM: (legacy) fixture outside app/" 0 "UI FEATURE" none false "packages/ui/fixtures/(legacy)/layout.tsx"

# ④ Next 16 proxy.* — the successor to middleware.ts.
check "proxy: admin src/proxy.ts (real)"          0 "$A" full true "src/proxy.ts"
check "proxy: monorepo apps/x/proxy.ts (real)"    0 "$A" full true "apps/marketplace/proxy.ts"
check "proxy: root proxy.js"                      0 "$A" full true "proxy.js"
check "proxy NM: proxy-agent helper"              0 "STANDARD FEATURE" standard false "src/lib/http/proxy-agent.ts"
check "proxy NM: importDeferProxy (npm, real)"    0 "STANDARD FEATURE" standard false "node_modules/@babel/runtime/helpers/importDeferProxy.js"
check "proxy NM: proxy.json config"               0 "STANDARD FEATURE" standard false "config/proxy.json"

# ⑤ the app-root actions file (the admin repo's is signOut()).
check "root actions: admin signOut (real)"        0 "$A" full true "src/app/actions.ts"
check "root actions NM: actions/ directory"       0 "STANDARD FEATURE" standard false "src/app/actions/orders.ts"
check "root actions NM: nested actions.ts"        0 "STANDARD FEATURE" standard false "apps/admin/app/(admin)/links/actions.ts"

# ⑥ security / authn vocabulary.
check "security dir: lib/security/csp.ts (real)"  0 "$A" full true "apps/marketplace/lib/security/csp.ts"
check "security dir: rateLimit (real)"            0 "$A" full true "packages/lib/src/security/rateLimit.ts"
check "security dir NM: docs stay docs (real)"    0 "TYPO/DOC" none false "docs/security/threat-model.md"
check "security dir NM: securityHeaders.ts"       0 "STANDARD FEATURE" standard false "src/lib/securityHeaders.ts"
check "mfa: mfa-section (real)"                   0 "$A" full true "apps/marketplace/components/settings/mfa-section.tsx"
check "mfa: MFASettings at a / boundary (real)"   0 "$A" full true "frontend/apps/marketplace/src/components/security/MFASettings.tsx"
check "totp: totp_verification.py (real)"         0 "$A" full true "backend/user-back/app/services/verification_service/totp_verification.py"
check "jwt: jwt_tools.py (real)"                  0 "$A" full true "backend/user-back/utils/jwt_tools.py"
check "mfa NM: formfactor interior"               0 "STANDARD FEATURE" standard false "src/utils/formfactor.ts"
# A camel seam IS a boundary since #541 (HUMPFORM): `parseJwtLike` reads
# `parse-Jwt-Like`, a file that parses JWTs, and derives AUTH. The interior case
# the old near-miss was protecting is a token with NO seam, kept below.
check "jwt: camel seam is a boundary (#541)"      0 "$A" full true "src/lib/parseJwtLike.ts"
check "jwt NM: interior with no seam"             0 "STANDARD FEATURE" standard false "src/lib/adjwtrack.ts"
check "turnstile: server verify (real)"           0 "$A" full true "src/server/turnstile.ts"
check "captcha: recaptcha widget"                 0 "$A" full true "src/components/ReCaptcha.tsx"

# ⑦ authorization gates.
check "authz: src/lib/rbac/ (admin AUTH-05)"      0 "$A" full true "src/lib/rbac/requireScope.ts"
check "authz: rbac.ts file"                       0 "$A" full true "src/server/rbac.ts"
check "authz: requireAuthz camel (authz is bare)" 0 "$A" full true "src/lib/requireAuthz.ts"
check "authz: role.py ORM model (real)"           0 "$A" full true "backend/user-back/app/models/role.py"
check "authz: permissions.ts"                     0 "$A" full true "src/lib/permissions.ts"
check "authz: policies/ dir logic"                0 "$A" full true "src/server/policies/orders.ts"
check "authz: access-control dir"                 0 "$A" full true "src/access-control/index.ts"
# /codex-review on #439 (HIGH): a .tsx server-component gate fell through to UI/none.
check "authz: RequireRole.tsx gate (codex #439)"  0 "$A" full true "src/access-control/RequireRole.tsx"
check "authz: permissions/Guard.jsx"              0 "$A" full true "app/permissions/Guard.jsx"
check "authz RESIDUAL: gate named only by file"    0 "UI FEATURE" none false "src/components/RequireRole.tsx"
check "authz: payments/authorization.ts (pinned)" 0 "$A" full true "src/payments/authorization.ts"
# `rbac` is anchored because bare `rbac` matched playwright's browserBackend.js.
check "authz NM: browserBackend (npm, real)"      0 "STANDARD FEATURE" standard false "node_modules/playwright/lib/mcp/test/browserBackend.js"
check "authz NM: userBackend camel seam"          0 "STANDARD FEATURE" standard false "src/api-client/userBackend.ts"
check "authz NM: headerBackground component"      0 "UI FEATURE" none false "src/components/headerBackground.tsx"
check "authz NM: roles.json fixture"              0 "STANDARD FEATURE" standard false "tests/fixtures/roles.json"
check "authz NM: permissions.json fixture"        0 "STANDARD FEATURE" standard false "tests/fixtures/permissions.json"
check "authz NM: legal policies page"             0 "UI FEATURE" none false "src/app/policies/privacy/page.tsx"
check "authz NM: payment authorize hook (real)"   0 "STANDARD FEATURE" standard false "apps/web/lib/query/hooks/use-card-authorize.ts"
check "authz NM: retry-policy.ts"                 0 "STANDARD FEATURE" standard false "src/lib/retry-policy.ts"
check "authz NM: authz doc is a doc"              0 "TYPO/DOC" none false "docs/rbac-model.md"

# ⑧ audit-trail writers: full + codex, route stays STANDARD FEATURE (not AUTH).
S="STANDARD FEATURE"
check "audit: admin src/server/audit.ts (real)"   0 "$S" full true "src/server/audit.ts"
check "audit: audit-queries.ts (real)"            0 "$S" full true "src/server/audit-queries.ts"
check "audit: src/lib/audit/ (admin AUTH-05)"     0 "$S" full true "src/lib/audit/writer.ts"
check "audit: packages audit/emit.ts (real)"      0 "$S" full true "packages/lib/src/audit/emit.ts"
check "audit: proposal_audit_log.py (real)"       0 "$S" full true "backend/admin-back/app/models/proposal_audit_log.py"
check "audit: audit-events.ts (real)"             0 "$S" full true "packages/lib/src/admin/audit-events.ts"
check "audit: viewer page is UI + full + codex"   0 "UI FEATURE" full true "src/app/(panel)/audit/page.tsx"
check "audit: dot-delimited audit.writer.ts"      0 "$S" full true "src/server/audit.writer.ts"
check "audit: dot-delimited audit.log.ts"         0 "$S" full true "src/server/audit.log.ts"
check "audit: camel createAuditLog (round 3)"     0 "$S" full true "src/server/createAuditLog.ts"
check "audit: camel writeAuditEvent"              0 "$S" full true "src/lib/writeAuditEvent.ts"
check "audit NM: annual_audit finance (real)"     0 "STANDARD FEATURE" standard false "backend/admin-back/app/models/annual_audit.py"
check "audit NM: auditor model (real)"            0 "STANDARD FEATURE" standard false "backend/paymaster/app/models/auditor.py"
check "audit NM: auditorium/"                     0 "STANDARD FEATURE" standard false "src/venues/auditorium/seats.ts"
check "audit NM: audit docs stay docs"            0 "TYPO/DOC" none false "docs/audit/process.md"
# audit + authz union: the AUTH route wins, codex once.
check "audit+rbac union -> auth"                  0 "$A" full true "src/lib/audit/writer.ts" "src/lib/rbac/requireScope.ts"

# ── #555: no hang, and no fork per rule ──────────────────────────────────────
# `--stdin` hung twice on Windows in close-out runs, and a 6-file range took 53 s
# there (a `printf | grep` per file per rule). Each case below runs under a
# wall-clock bound, so a regression shows up as a FAIL, not as a suite that
# never finishes.
_t0=$SECONDS
out=$(bash "$SCRIPT" --stdin </dev/null 2>&1); rc=$?
if [ "$rc" -eq 3 ] && [ $((SECONDS - _t0)) -lt 20 ] && printf '%s' "$out" | grep -q 'no changed files'; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #555 stdin CLOSED must finish at once as 'no changed files' (exit 3); got rc=$rc in $((SECONDS - _t0))s: $out"; fi

# Open but silent: the writer holds the pipe for 5 s and writes nothing. The
# router must refuse, naming the cause, after its 2 s budget, well before the
# writer lets go. `exec sleep` keeps the writer to one process.
_t0=$SECONDS
out=$( (exec sleep 5) | ROUTE_FROM_DIFF_STDIN_TIMEOUT=2 bash "$SCRIPT" --stdin 2>&1); rc=$?
_el=$((SECONDS - _t0))
if [ "$rc" -eq 3 ] && printf '%s' "$out" | grep -q 'no input for 2s'; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #555 stdin OPEN and silent must fail fast with a named error (exit 3); got rc=$rc in ${_el}s: $out"; fi
# The pipeline as a whole waits for the writer; the ROUTER's answer is what
# must not wait. Its stdout says when it gave up, so the bound is on its exit.
# A slow line that does arrive inside the budget is still read (per-line clock).
out=$( { sleep 1; printf 'db/schema.sql\n'; } | ROUTE_FROM_DIFF_STDIN_TIMEOUT=3 bash "$SCRIPT" --stdin 2>/dev/null); rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q '"rigor":"full"'; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #555 a line arriving inside the stdin budget must be read; got rc=$rc: $out"; fi
# An unterminated last line is still a path (grep used to supply the newline).
out=$(printf 'db/schema.sql' | bash "$SCRIPT" --stdin 2>/dev/null); rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q 'SCHEMA/MIGRATION'; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #555 an unterminated last line must still classify; got rc=$rc: $out"; fi
out=$(printf 'x.ts\n' | ROUTE_FROM_DIFF_STDIN_TIMEOUT=abc bash "$SCRIPT" --stdin 2>&1); rc=$?
if [ "$rc" -eq 2 ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #555 a non-numeric stdin budget must be a usage error; got rc=$rc"; fi

# Speed: 40 files, a mix that reaches every branch, inside a generous bound. The
# old code forked ~2 processes per file per rule (~5000 here); the new code a
# handful in total, so even a loaded Windows box finishes in well under 30 s.
_many=(); for _i in $(seq 1 8); do _many+=("src/a$_i/util.ts" "docs/n$_i.md" "apps/web/components/C$_i.tsx" "db/m$_i.sql" "lib/wallet/w$_i.ts"); done
_t0=$SECONDS
out=$(printf '%s\n' "${_many[@]}" | bash "$SCRIPT" --stdin 2>/dev/null); rc=$?
_el=$((SECONDS - _t0))
if [ "$rc" -eq 0 ] && [ "$_el" -lt 30 ] && printf '%s' "$out" | grep -q 'SCHEMA/MIGRATION'; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #555 40 files must classify in under 30s; got rc=$rc in ${_el}s"; fi

# PARITY: the in-process matcher must give grep's answer for every rule. One grep
# per RULE over the whole corpus (not one per path), so this stays cheap.
_slice=$(awk '/^# RX-MATCH-START/{f=1;next} /^# RX-MATCH-END/{f=0} f' "$SCRIPT")
if [ -z "$_slice" ]; then fail=$((fail+1)); echo "FAIL: #555 parity: RX-MATCH region not found in the router"
else
  eval "$_slice"
  _corpus=$(mktemp); _rules=$(mktemp)
  {
    printf '%s\n' "${_many[@]}"
    printf '%s\n' 'DB/SCHEMA.SQL' 'Apps/Web/App/API/x/route.ts' 'README.MD' 'docs/LICENSE' 'LICENSE-MIT' \
      '.claude/skills/x/SKILL.md' '.CLAUDE/SKILLS/x/SKILL.md' 'src/(auth)/login/page.tsx' 'app/(marketing)/layout.tsx' \
      'src/middleware.TS' 'src/lib/RBAC/x.ts' 'a b/c d.sql' 'x.sql.bak' 'pages/api/a.js' "$(printf 'db/sch\303\251ma.sql')" \
      "$(printf 'src/\303(/auth/token.ts')" 'requirements-dev.txt' 'CMakeLists.txt' 'policies/rule.rego'
    git -C "$(dirname "$SCRIPT")" ls-files 2>/dev/null | head -3000
  } | grep -v "$(printf '\r')" > "$_corpus"
  { grep -vE '^(#|$)' "$(dirname "$SCRIPT")/route-table.tsv" | cut -f1 | tr -d '\r'
    printf '%s\n' '(\.mdx?$)|((^|/)LICENSE([.-]|$))'; } > "$_rules"
  _bad=0; _nrules=0
  while IFS= read -r _rx; do
    _nrules=$((_nrules+1))
    _want=$(grep -inE "$_rx" "$_corpus" | cut -d: -f1 | tr '\n' ' ')
    _got=""; _ln=0
    while IFS= read -r _p; do _ln=$((_ln+1)); rx_match "$_rx" "$_p" && _got="$_got$_ln "; done < "$_corpus"
    [ "$_want" = "$_got" ] || { _bad=$((_bad+1)); echo "FAIL: #555 parity: rule '$_rx' — grep lines [$_want] vs in-process [$_got]"; }
  done < "$_rules"
  # The one case-SENSITIVE site.
  _rx='(^|/)\.claude/(skills|agents)/'
  _want=$(grep -nE "$_rx" "$_corpus" | cut -d: -f1 | tr '\n' ' '); _got=""; _ln=0
  while IFS= read -r _p; do _ln=$((_ln+1)); rx_match_cs "$_rx" "$_p" && _got="$_got$_ln "; done < "$_corpus"
  [ "$_want" = "$_got" ] || { _bad=$((_bad+1)); echo "FAIL: #555 parity: case-sensitive rule — grep [$_want] vs in-process [$_got]"; }
  # A GNU backslash-letter rule takes the grep path, so it keeps grep's meaning.
  if rx_match 'a\bb' 'a b'; then _bad=$((_bad+1)); echo "FAIL: #555 parity: a \\b rule must keep grep's meaning"; fi
  if ! rx_match '\bauth\b' 'src/auth/x.ts'; then _bad=$((_bad+1)); echo "FAIL: #555 parity: \\bauth\\b must match through the grep path"; fi
  # ...and it really is the grep PATH, not an answer that happens to agree. On glibc
  # and on Git Bash, bash's own regex also understands \b, so no answer can show the
  # fallback missing; on BSD/macOS it does not. So the routing itself is pinned: a
  # logging grep, asserted to resolve first, must be called for a backslash-letter
  # rule and must NOT be called for a plain one (that path is the no-fork fix).
  _gd=$(mktemp -d); _glog="$_gd/calls"; _realgrep=$(command -v grep)
  printf '#!/usr/bin/env bash\necho call >> "%s"\nexec "%s" "$@"\n' "$_glog" "$_realgrep" > "$_gd/grep"; chmod +x "$_gd/grep"
  _oldpath=$PATH; PATH="$_gd:$PATH"; hash -r
  if [ "$(command -v grep)" != "$_gd/grep" ]; then _bad=$((_bad+1)); echo "FAIL: #555 parity: the logging grep does not resolve first"
  else
    : > "$_glog"; rx_match '(^|/)auth/' 'src/auth/x.ts'
    [ -s "$_glog" ] && { _bad=$((_bad+1)); echo "FAIL: #555 a plain ERE rule forked grep — the per-rule fork is back"; }
    : > "$_glog"; rx_match '\bauth\b' 'src/auth/x.ts'
    [ -s "$_glog" ] || { _bad=$((_bad+1)); echo "FAIL: #555 a backslash-letter rule did not go through grep, so it can mean something else on BSD regex"; }
    # codex r1 on #577: the four non-letter GNU escapes too; a literal \. or \+ stays in-process.
    for _rx in '\<auth' 'auth\>' '\`src' "x\\'"; do
      : > "$_glog"; rx_match "$_rx" 'src/auth/x.ts'
      [ -s "$_glog" ] || { _bad=$((_bad+1)); echo "FAIL: #555 rule '$_rx' did not go through grep"; }
    done
    : > "$_glog"; rx_match 'x\.ts$' 'src/auth/x.ts'
    [ -s "$_glog" ] && { _bad=$((_bad+1)); echo "FAIL: #555 a literal-escape rule (\\.) forked grep"; }
  fi
  PATH=$_oldpath; hash -r; rm -rf "$_gd"
  if [ "$_nrules" -lt 50 ]; then _bad=$((_bad+1)); echo "FAIL: #555 parity read only $_nrules rules — the table read is broken, so parity proved nothing"; fi
  rm -f "$_corpus" "$_rules"
  if [ "$_bad" -eq 0 ]; then pass=$((pass+1)); else fail=$((fail+1)); fi
fi

echo "route-from-diff: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
