#!/usr/bin/env bash
# route-keys.test.sh — #541 (LCX 1.9g): key, signer and custody code routes
# AUTH/SECURITY wherever it lives, Alembic revisions route SCHEMA/MIGRATION, and
# a fork's own rows load from .claude/route-table.local.tsv and fail CLOSED when
# malformed.
#
# A SUITE OF ITS OWN, not more cases in route-from-diff.test.sh, for two
# reasons. The mutation battery (mutants-route-keys.sh) runs this suite once per
# mutant, and the 300-case suite is too slow for that. And the Windows CI lane
# runs it: one router call spawns one grep per table row, which costs seconds
# per call on a Windows runner.
#
# Cases run in PARALLEL (RK_JOBS, default 8). Each writes one result line to its
# own file, and the tally reads those files. A case that never wrote is counted
# as a failure, not skipped.
#
# RK_HOOKS_DIR points the suite at a COPY of the hooks directory. The mutation
# battery uses it, so a mutant is never written into the live tree (#491).
#
# Usage: bash route-keys.test.sh   (exit 0 = all pass)
set -u
export LC_ALL=C   # the harness parses JSON with sed; see route-from-diff.test.sh

HOOKS="${RK_HOOKS_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
SCRIPT="$HOOKS/route-from-diff.sh"
[ -f "$SCRIPT" ] || { echo "route-keys: router not found at $SCRIPT"; echo "route-keys tests: 0 passed, 1 failed"; exit 1; }
# A failed mktemp must stop the suite: an empty WORK would turn every fixture
# path below into a path at the filesystem root.
WORK=$(mktemp -d) && [ -n "$WORK" ] && [ -d "$WORK" ] || { echo "route-keys: mktemp failed"; echo "route-keys tests: 0 passed, 1 failed"; exit 1; }
trap 'rm -rf "$WORK"' EXIT
# The suite must not see a fork's real extension file through the default path,
# or a fork-local row could turn a near-miss control red (or a case green).
# Pointing ROUTE_TABLE_LOCAL at an empty file isolates every case from it.
: > "$WORK/empty.local.tsv"
JOBS="${RK_JOBS:-8}"
n=0

# run_case <id> <name> <want_exit> <route|-> <rigor|-> <codex|-> <local-table|-> paths...
run_case() {
  local id="$1" name="$2" want_exit="$3" want_route="$4" want_rigor="$5" want_codex="$6" lt="$7"; shift 7
  local out got route rigor codex res
  [ "$lt" = "-" ] && lt="$WORK/empty.local.tsv"
  if [ "$lt" = "DEFAULT" ]; then
    out=$(printf '%s\n' "$@" | env -u ROUTE_TABLE_LOCAL bash "$SCRIPT" --stdin 2>/dev/null); got=$?
  else
    out=$(printf '%s\n' "$@" | ROUTE_TABLE_LOCAL="$lt" bash "$SCRIPT" --stdin 2>/dev/null); got=$?
  fi
  if [ "$got" -ne "$want_exit" ]; then
    res="FAIL: $name (want exit $want_exit, got $got; out=$out)"
  elif [ "$want_exit" -ne 0 ]; then
    # A refusal must not ALSO print a derivation: a consumer that reads stdout
    # would otherwise take that as an answer.
    if [ -n "$out" ]; then res="FAIL: $name (exit $got but printed a derivation: $out)"; else res="PASS"; fi
  else
    route=$(printf '%s' "$out" | sed -E 's/.*"route":"([^"]*)".*/\1/')
    rigor=$(printf '%s' "$out" | sed -E 's/.*"rigor":"([^"]*)".*/\1/')
    codex=$(printf '%s' "$out" | sed -E 's/.*"codex":(true|false).*/\1/')
    if [ "$route" = "$want_route" ] && [ "$rigor" = "$want_rigor" ] && [ "$codex" = "$want_codex" ]; then
      res="PASS"
    else
      res="FAIL: $name (got route=$route rigor=$rigor codex=$codex; want $want_route/$want_rigor/$want_codex)"
    fi
  fi
  printf '%s\n' "$res" > "$WORK/res.$id"
}

# check <name> <exit> <route> <rigor> <codex> <local-table|-|DEFAULT> paths...
check() {
  n=$((n+1))
  while [ "$(jobs -rp | wc -l)" -ge "$JOBS" ]; do wait -n 2>/dev/null || sleep 0.2; done
  run_case "$n" "$@" &
}

A="AUTH/SECURITY"; S="STANDARD FEATURE"; U="UI FEATURE"; M="SCHEMA/MIGRATION"

# ── 1. The issue's paths, and the second report's (LMZ 1.25a, #229 / OBS-98) ──
check "1.25a signer.ts under frontend/"         0 "$A" full true - "frontend/apps/admin/contracts/scripts/lib/signer.ts"
check "1.25a mainnet-key.ts under frontend/"    0 "$A" full true - "frontend/apps/admin/contracts/scripts/mainnet-key.ts"
check "1.25a whole diff, with a .tsx -> AUTH"   0 "$A" full true - \
  "frontend/apps/admin/contracts/scripts/lib/signer.ts" "frontend/apps/admin/contracts/scripts/mainnet-key.ts" \
  "backend/admin-back/utils/erc3643_driver.py" "frontend/apps/admin/components/KeyPanel.tsx"
check "signers/ directory"                      0 "$A" full true - "backend/admin-back/utils/signers/base.py"
check "signer as a dot-delimited token"         0 "$A" full true - "packages/lib/src/sumsub/signer.test.ts"
check "secrets_manager under signers/"          0 "$A" full true - "backend/admin-back/utils/signers/secrets_manager.py"
check "secretsManager alone (the secret row)"   0 "$A" full true - "src/lib/secretsManager.ts"
check "private_key"                             0 "$A" full true - "scripts/load_private_key.py"
check "privateKey camel"                        0 "$A" full true - "src/lib/privateKey.ts"
# Only the wallet-key row can make this AUTH. `wallet-key-loader.ts` also hit the
# key-loader row added in round 1, so deleting this row went unnoticed (CI's
# battery left that mutant ALIVE). A lower-case compound has no seam for the
# key-name rows to use.
check "wallet-key (beats the MONEY row)"        0 "$A" full true - "src/lib/walletkey.ts"
check "keystore"                                0 "$A" full true - "config/keystore.json"
check "keys/ directory beats .tsx UI"           0 "$A" full true - "frontend/apps/admin/app/(dashboard)/blockchain/keys/page.tsx"
check "key/ directory"                          0 "$A" full true - "infra/key/rotate.sh"
check "kms token"                               0 "$A" full true - "src/aws-kms.ts"
check "hsm token"                               0 "$A" full true - "src/hsm_client.py"
check "vault directory"                         0 "$A" full true - "services/vault/client.ts"
check "custody directory"                       0 "$A" full true - "app/services/custody/self_custody.py"
check "custodial basename"                      0 "$A" full true - "packages/host/src/webhook/custodial-id.ts"
check "fireblocks infra"                        0 "$A" full true - "infra/fireblocks-json-rpc/Dockerfile"
check "mnemonic"                                0 "$A" full true - "src/lib/mnemonic.ts"
check "seed phrase component beats .tsx UI"     0 "$A" full true - "src/components/SeedPhraseBackup.tsx"
check "ecs-task-definitions/"                   0 "$A" full true - "ecs-task-definitions/trust-policy.json"
check "task-def basename"                       0 "$A" full true - "deploy/paymaster-task-def.json"
check "render_task_def.py"                      0 "$A" full true - "scripts/render_task_def.py"
# /codex-review of #562 (verified High): a capital is a boundary, and key code
# can be named without any listed word. Each of these routed UI or STANDARD.
check "camel: VaultClient.tsx"                  0 "$A" full true - "src/lib/VaultClient.tsx"
check "camel: WalletSigner.tsx"                 0 "$A" full true - "src/components/WalletSigner.tsx"
check "camel: TaskDefinition.ts"                0 "$A" full true - "infra/TaskDefinition.ts"
check "camel: KeyManager.ts"                    0 "$A" full true - "src/crypto/KeyManager.ts"
check "key-manager.ts"                          0 "$A" full true - "crypto/key-manager.ts"
check "keypair.ts"                              0 "$A" full true - "src/lib/keypair.ts"
check "signing-key.ts"                          0 "$A" full true - "src/lib/signing-key.ts"
check "a .key file"                             0 "$A" full true - "certs/prod.key"
check "a .pem file"                             0 "$A" full true - "prod.pem"
check "a .p12 file"                             0 "$A" full true - "ios/dist.p12"
# Round 2: PKCS#8 and OpenSSH private keys. (The acronym cases moved to the
# generated matrix, section 1b. A word token next to an acronym stays here.)
check "acronym: AWSKMSSigner.ts"                0 "$A" full true - "src/lib/AWSKMSSigner.ts"
check "a .p8 key (APNs / App Store Connect)"    0 "$A" full true - "ios/AuthKey_ABC123.p8"
check "a .pk8 key"                              0 "$A" full true - "certs/service.pk8"
check "ssh id_ed25519"                          0 "$A" full true - "deploy/id_ed25519"
check "ssh id_rsa"                              0 "$A" full true - ".ssh/id_rsa"
check "ssh id_ecdsa_sk"                         0 "$A" full true - "keys-backup/id_ecdsa_sk"
# Round 3: a backed-up key is still a key. (Its acronym cases, AWSKMSClient and
# KMS2Client, are cells of the generated matrix now.)
check "a PuTTY .ppk key"                        0 "$A" full true - "putty/prod.ppk"
check "a backed-up ssh key"                     0 "$A" full true - "deploy/id_ed25519.bak"
check "a backed-up .p8 key"                     0 "$A" full true - "keys-old/prod.p8.old"
check "a numbered key backup"                   0 "$A" full true - "certs/server.key.2"
check "NM messages.key.ts is i18n, not a key"   0 "$S" standard false - "src/i18n/messages.key.ts"
check "NM polevault.ts (vault keeps both sides)" 0 "$S" standard false - "src/sports/polevault.ts"
check "NM Bookmarks.ts holds no kms"            0 "$S" standard false - "src/lib/Bookmarks.ts"
check "NM ssh public half stays out"           0 "$S" standard false - "deploy/id_ed25519.pub"
check "NM an acronym with no key word"          0 "$S" standard false - "src/lib/HTTPClient.ts"
check "alembic revision is a migration"        0 "$M" full false - "backend/admin-back/alembic/versions/20260413_01_add_erc3643_columns.py"

# ── 1b. THE GENERATED ACRONYM MATRIX (/codex-review rounds 2-4 of #562) ─────
# Four review rounds each found one more spelling of one class: a security
# acronym inside a camelCase or concatenated name (KmsClient, KMSClient,
# AWSKMSClient, AWSKMS2Client). Hand-picked cases kept missing the next shape,
# so the cases are now GENERATED from every combination, and the expectation
# comes from a stated rule, not from running the router:
#
#   token   every acronym the TABLE defines: 2-4 letters right after
#           `(^|[/_.-])`, bare or in an (a|b) group. Derived here independently
#           of the router's own derivation, and floored below.
#   casing  UPPER (KMS), Capitalised (Kms), lower (kms)
#   prefix  none, lower word, Upper word, ACRONYM run, digit
#   suffix  none, Upper word, lower word, digit, vN, ACRONYM
#   sep     none, -, _, ., /     (between prefix/token and token/suffix)
#
# Path: src/<prefix><sep><token><sep><suffix>.ts. Expected AUTH, except two
# shapes, both GENERATED near-misses:
#   (a) a lower-case token glued to a prefix (`awskms`, `2kms`): no case
#       information, so no boundary.
#   (b) an UPPER token glued to a prefix AND to a lower-case word
#       (`awsKMSclient`): the `URLSearchParams` shape, read as KM + Sclient.
#       #150's measured false positive keeps it out.
# Per token: 3 x 5 x 6 x 5 = 450 cells; (a) is 4 x 6 = 24 and (b) is 4, so 422
# positive and 28 negative. The counts are asserted, so a generator that drops a
# dimension fails here rather than passing on fewer cases.
MTOKS=$(grep -v '^#' "$HOOKS/route-table.tsv" | cut -f1 \
  | grep -oE '\(\^\|\[/_\.-\]\)(\([a-z|]+\)|[a-z]+)(\||$)' \
  | sed -E 's/^\(\^\|\[\/_\.-\]\)//; s/\|$//; s/[()]//g' | tr '|' '\n' \
  | awk 'length($0) >= 2 && length($0) <= 4' | sort -u)
n=$((n+1))
_missing=""
for _need in rls mfa totp jwt rbac kms hsm; do
  case " $(printf '%s ' $MTOKS)" in *" $_need "*) ;; *) _missing="$_missing $_need" ;; esac
done
if [ -n "$_missing" ]; then echo "FAIL: matrix: the table-derived acronym set lacks:$_missing (got: $(printf '%s ' $MTOKS))" > "$WORK/res.$n"
else echo PASS > "$WORK/res.$n"; fi
: > "$WORK/mpos.txt"; : > "$WORK/mneg.txt"
for _t in $MTOKS; do
  _T=$(printf '%s' "$_t" | tr 'a-z' 'A-Z'); _C="$(printf '%s' "${_t:0:1}" | tr 'a-z' 'A-Z')${_t:1}"
  for _case in U C L; do
    case "$_case" in U) _tok="$_T" ;; C) _tok="$_C" ;; L) _tok="$_t" ;; esac
    for _p in "" aws Aws AWS 2; do
      for _s in "" Client client 2 v2 API; do
        for _x in "" - _ . /; do
          _name=""
          [ -n "$_p" ] && _name="$_p$_x"
          _name="$_name$_tok"
          [ -n "$_s" ] && _name="$_name$_x$_s"
          _glued=0; [ -n "$_p" ] && [ -z "$_x" ] && _glued=1
          if [ "$_case" = L ] && [ "$_glued" = 1 ]; then echo "src/$_name.ts" >> "$WORK/mneg.txt"
          elif [ "$_case" = U ] && [ "$_glued" = 1 ] && [ "$_s" = client ]; then echo "src/$_name.ts" >> "$WORK/mneg.txt"
          else echo "src/$_name.ts" >> "$WORK/mpos.txt"; fi
        done
      done
    done
  done
done
_ntok=$(printf '%s\n' $MTOKS | grep -c .)
n=$((n+1))
# CELLS, not distinct paths: with no prefix and no suffix the five separators all
# spell the same path (`src/KMS.ts`), so 15 cells per token (3 casings x 5
# separators) collapse to 3 paths.
# The count asserts the generator walked every cell.
_np=$(grep -c . "$WORK/mpos.txt"); _nn=$(grep -c . "$WORK/mneg.txt")
if [ "$_np" -eq $((_ntok * 422)) ] && [ "$_nn" -eq $((_ntok * 28)) ]; then echo PASS > "$WORK/res.$n"
else echo "FAIL: matrix: generated $_np positive / $_nn negative cells for $_ntok tokens, want $((_ntok * 422)) / $((_ntok * 28))" > "$WORK/res.$n"; fi
# One router call per side. Positives: the route is AUTH and EVERY path is in
# `matched` (which lists exactly the files that derived the winning route).
# Negatives: nothing derives AUTH, so the route stays STANDARD FEATURE.
n=$((n+1)); (
  out=$(ROUTE_TABLE_LOCAL="$WORK/empty.local.tsv" bash "$SCRIPT" --stdin < "$WORK/mpos.txt" 2>/dev/null)
  printf '%s' "$out" | grep -o '"src/[^"]*"' | tr -d '"' | sort -u > "$WORK/mpos.got"
  miss=$(sort -u "$WORK/mpos.txt" | comm -23 - "$WORK/mpos.got" | head -8 | tr '\n' ' ')
  case $out in
    '{"route":"AUTH/SECURITY","requires":{"rigor":"full","codex":true}'*)
      if [ -z "$miss" ]; then echo PASS; else echo "FAIL: matrix positives that did not derive AUTH (first 8): $miss"; fi ;;
    *) echo "FAIL: matrix positives: route is not AUTH (out=$(printf '%s' "$out" | cut -c1-160))" ;;
  esac > "$WORK/res.$n" ) &
n=$((n+1)); (
  out=$(ROUTE_TABLE_LOCAL="$WORK/empty.local.tsv" bash "$SCRIPT" --stdin < "$WORK/mneg.txt" 2>/dev/null)
  case $out in
    '{"route":"STANDARD FEATURE","requires":{"rigor":"standard","codex":false}'*) echo PASS ;;
    *) echo "FAIL: matrix near-misses derived $(printf '%s' "$out" | cut -c1-60) for: $(printf '%s' "$out" | grep -o '"src/[^"]*"' | head -8 | tr '\n' ' ')" ;;
  esac > "$WORK/res.$n" ) &
# Alembic, generated the same way: every revision under alembic/versions/ at any
# depth is SCHEMA, and the alembic config beside it is not.
: > "$WORK/apos.txt"
# Directory and file names are kept free of every other row's vocabulary
# (no ledger/, custody, api/), so the batch's answer is the alembic row's alone.
for _d in "" backend/ backend/admin-back/ services/db/; do
  for _f in 001_init.py 20260413_01_add_erc3643_columns.py; do
    echo "${_d}alembic/versions/$_f" >> "$WORK/apos.txt"
  done
done
n=$((n+1)); (
  out=$(ROUTE_TABLE_LOCAL="$WORK/empty.local.tsv" bash "$SCRIPT" --stdin < "$WORK/apos.txt" 2>/dev/null)
  got=$(printf '%s' "$out" | grep -o 'alembic/versions/[^"]*"' | grep -c .)
  case $out in
    '{"route":"SCHEMA/MIGRATION","requires":{"rigor":"full","codex":false}'*)
      if [ "$got" -eq 8 ]; then echo PASS; else echo "FAIL: alembic matrix: $got of 8 revisions derived SCHEMA"; fi ;;
    *) echo "FAIL: alembic matrix: route is not SCHEMA (out=$(printf '%s' "$out" | cut -c1-120))" ;;
  esac > "$WORK/res.$n" ) &

# ── 2. Near-miss controls: the words inside other words stay where they were ──
check "NM KeyboardShortcut.tsx stays UI"        0 "$U" none false - "components/KeyboardShortcut.tsx"
check "NM monkey.ts stays standard"             0 "$S" standard false - "src/monkey.ts"
check "NM keyboard/ stays standard"             0 "$S" standard false - "src/keyboard/layout.ts"
check "NM monkeys/ is not keys/"                0 "$S" standard false - "src/monkeys/zoo.ts"
check "NM useKeyDown.ts"                        0 "$S" standard false - "src/hooks/useKeyDown.ts"
check "NM Designer.tsx is not signer"           0 "$U" none false - "src/components/Designer.tsx"
check "NM assigner.ts is not signer"            0 "$S" standard false - "src/lib/assigner.ts"
check "NM vaultline.css is not vault"           0 "$U" none false - "src/styles/vaultline.css"
check "NM taskdefaults.ts is not task-def"      0 "$S" standard false - "src/lib/taskdefaults.ts"
check "NM alembic.ini is not a migration"       0 "$S" standard false - "backend/admin-back/alembic.ini"
check "NM alembic/env.py is not a migration"    0 "$S" standard false - "backend/admin-back/alembic/env.py"
check "NM key-rotation doc stays a doc"         0 "TYPO/DOC" none false - "docs/security/key-rotation.md"
# THE UNION NEEDS BOTH FORMS. Splitting can also BREAK a token: `fireBlocks`
# becomes `fire-Blocks`, which the fireblocks row no longer matches. Only the
# original form catches it, so a router matching the hump form alone fails here.
check "union: fireBlocksClient needs the original form" 0 "$A" full true - "src/lib/fireBlocksClient.ts"
# The hump form must not turn camelCase near-misses into hits.
check "NM MonkeyPatch.ts"                       0 "$S" standard false - "src/lib/MonkeyPatch.ts"
check "NM KeyboardLayout.tsx"                   0 "$U" none false - "src/components/KeyboardLayout.tsx"
check "NM UiDesigner.tsx is not signer"         0 "$U" none false - "src/components/UiDesigner.tsx"
check "NM VaultlineBanner.tsx is not vault"     0 "$U" none false - "src/components/VaultlineBanner.tsx"
check "NM TaskDefaults.ts is not task-def"      0 "$S" standard false - "src/lib/TaskDefaults.ts"
check "NM keypadLayout.ts is not keypair"       0 "$S" standard false - "src/lib/keypadLayout.ts"
check "NM a .keynote-ish name is not .key"      0 "$S" standard false - "slides/talk.keynote.json"
check "NM a project path with no key word"     0 "$S" standard false - "backend/admin-back/utils/erc3643_driver.py"

# ── 3. The fork-local extension (#541 part 2) ────────────────────────────────
# LMZ's worked example, the one patterns/hooks-guardrails.md documents.
cat > "$WORK/lmz.local.tsv" <<'EOF'
# liquid-manzana: custodial T-REX driver and the contract key scripts (#541)
(^|/)utils/erc3643_driver\.py$	AUTH/SECURITY	full	true

(^|/)contracts/scripts/	AUTH/SECURITY	full	true
(^|/)paymaster/	MONEY	full	true
EOF
check "ext: erc3643_driver.py -> AUTH"          0 "$A" full true "$WORK/lmz.local.tsv" "backend/admin-back/utils/erc3643_driver.py"
check "ext: contracts/scripts/** -> AUTH"       0 "$A" full true "$WORK/lmz.local.tsv" "frontend/apps/admin/contracts/scripts/deploy.ts"
check "ext: MONEY row -> standard full codex"   0 "$S" full true "$WORK/lmz.local.tsv" "backend/paymaster/app/purchase.py"
# Beside a doc, so the route is visible. An unmapped MONEY row ranks 0, and on
# its own the reported route falls back to the initial STANDARD FEATURE, which
# hid the missing mapping (CI's battery left that mutant alive). Next to a .md
# file, rank 1 wins and the report reads TYPO/DOC with full + codex.
check "ext: MONEY row beside a doc stays STANDARD" 0 "$S" full true "$WORK/lmz.local.tsv" "backend/paymaster/app/purchase.py" "docs/notes.md"
check "ext: an unlisted path is untouched"     0 "$S" standard false "$WORK/lmz.local.tsv" "backend/admin-back/utils/strings.py"
check "ext: a canon UI path is untouched"       0 "$U" none false "$WORK/lmz.local.tsv" "components/KeyboardShortcut.tsx"
# Last row with no trailing newline, CRLF line ends, and a pattern starting with '-'.
printf '(^|/)lib/[^/]*driver\\.py$\tAUTH/SECURITY\tfull\ttrue' > "$WORK/nonl.local.tsv"
check "ext: last row without a newline applies" 0 "$A" full true "$WORK/nonl.local.tsv" "backend/lib/erc20_driver.py"
printf '# crlf\r\n(^|/)bridge/\tAUTH/SECURITY\tfull\ttrue\r\n' > "$WORK/crlf.local.tsv"
check "ext: a CRLF file applies"                0 "$A" full true "$WORK/crlf.local.tsv" "services/bridge/relay.ts"
printf -- '-vendor-sig\\.\tAUTH/SECURITY\tfull\ttrue\n' > "$WORK/dash.local.tsv"
check "ext: a pattern starting with - applies"  0 "$A" full true "$WORK/dash.local.tsv" "lib/acme-vendor-sig.ts"
# ...and one that also carries a GNU escape (\w), so #577's matcher sends it to grep:
# there a leading '-' must be a pattern (grep -e), not an option.
printf -- '-acme-\\w+-zork\\.\tAUTH/SECURITY\tfull\ttrue\n' > "$WORK/dashgnu.local.tsv"
check "ext: a leading-dash GNU-escape pattern applies" 0 "$A" full true "$WORK/dashgnu.local.tsv" "lib/x-acme-vendor-zork.ts"
# A local row may escalate to standard, which still lifts a UI file's rigor.
printf '(^|/)widgets/\tSTANDARD FEATURE\tstandard\tfalse\n' > "$WORK/std.local.tsv"
check "ext: a standard row lifts UI rigor"      0 "$U" standard false "$WORK/std.local.tsv" "src/widgets/Clock.tsx"
# The DEFAULT location: .claude/route-table.local.tsv, beside the hooks directory.
mkdir -p "$WORK/fork/.claude/hooks"
cp "$SCRIPT" "$HOOKS/route-table.tsv" "$WORK/fork/.claude/hooks/"
cp "$WORK/lmz.local.tsv" "$WORK/fork/.claude/route-table.local.tsv"
FORK_SCRIPT="$WORK/fork/.claude/hooks/route-from-diff.sh"
n=$((n+1)); (
  out=$(printf 'backend/admin-back/utils/erc3643_driver.py\n' | env -u ROUTE_TABLE_LOCAL bash "$FORK_SCRIPT" --stdin 2>/dev/null)
  case $out in *'"route":"AUTH/SECURITY"'*'"codex":true'*) echo PASS ;;
    *) echo "FAIL: ext: the default .claude/route-table.local.tsv is read (out=$out)" ;; esac > "$WORK/res.$n" ) &

# ── 4. A malformed extension fails CLOSED: exit 2, no derivation printed ─────
bad() { # bad <name> <file-content-as-printf-format>
  local f="$WORK/bad.$((n+1)).local.tsv"
  printf "$2" > "$f"
  check "malformed: $1" 2 - - - "$f" "backend/admin-back/utils/strings.py"
}
bad "three fields"                     '(^|/)x/\tAUTH/SECURITY\tfull\n'
bad "five fields"                      '(^|/)x/\tAUTH/SECURITY\tfull\ttrue\textra\n'
bad "space-separated, not TAB"         '(^|/)x/ AUTH/SECURITY full true\n'
bad "empty pattern"                    '\tAUTH/SECURITY\tfull\ttrue\n'
bad "unknown route"                    '(^|/)x/\tAUTH\tfull\ttrue\n'
# The route cases carry a VALID rigor, so the route check is the only refusal.
bad "TYPO/DOC route weakens"           '(^|/)x/\tTYPO/DOC\tstandard\tfalse\n'
bad "MONEY-SCOPE narrows money"        '(^|/)x/\tMONEY-SCOPE\tfull\tfalse\n'
bad "rigor none is below the floor"    '(^|/)x/\tUI FEATURE\tnone\tfalse\n'
bad "rigor light is below the floor"   '(^|/)x/\tSTANDARD FEATURE\tlight\tfalse\n'
# STANDARD rows, so the route-contract check cannot refuse them first.
bad "unknown rigor"                    '(^|/)x/\tSTANDARD FEATURE\tmax\tfalse\n'
bad "codex flag not true/false"        '(^|/)x/\tSTANDARD FEATURE\tfull\tTrue\n'
bad "regex that does not compile"      '(^|/x/\tAUTH/SECURITY\tfull\ttrue\n'
# A route carries its canon contract (/codex-review of #562, the refuted High).
bad "AUTH row below full"              '(^|/)x/\tAUTH/SECURITY\tstandard\ttrue\n'
bad "AUTH row without codex"           '(^|/)x/\tAUTH/SECURITY\tfull\tfalse\n'
bad "MONEY row without codex"          '(^|/)x/\tMONEY\tfull\tfalse\n'
bad "SCHEMA row below full"            '(^|/)x/\tSCHEMA/MIGRATION\tstandard\tfalse\n'
# A backreference is refused even though grep compiles it. printf turns the
# doubled backslash into one, so the file holds the two bytes \1.
bad "a backreference"                  '(a)\\1\tAUTH/SECURITY\tfull\ttrue\n'
bad "a good row then a bad one"       '(^|/)x/\tAUTH/SECURITY\tfull\ttrue\n(^|/)y/\tAUTH/SECURITY\tfull\n'
check "malformed: ROUTE_TABLE_LOCAL names a missing file" 2 - - - "$WORK/no-such.local.tsv" "src/a.ts"
mkdir -p "$WORK/dir.local.tsv"
check "malformed: the extension is a directory"           2 - - - "$WORK/dir.local.tsv" "src/a.ts"
# A symlinked extension is refused. Git Bash `ln -s` makes a COPY unless native
# symlinks are enabled, so the case runs only when a real link was made. If it
# could not be made, the case is reported as NOT RUN, which is never a pass. CI's
# Linux job makes real links.
printf '(^|/)x/\tAUTH/SECURITY\tfull\ttrue\n' > "$WORK/target.local.tsv"
n=$((n+1))
if ln -s "$WORK/target.local.tsv" "$WORK/link.local.tsv" 2>/dev/null && [ -L "$WORK/link.local.tsv" ]; then
  ( out=$(printf 'src/x/a.ts\n' | ROUTE_TABLE_LOCAL="$WORK/link.local.tsv" bash "$SCRIPT" --stdin 2>/dev/null); rc=$?
    if [ "$rc" -eq 2 ] && [ -z "$out" ]; then echo PASS; else echo "FAIL: malformed: a symlinked extension is refused (rc=$rc out=$out)"; fi > "$WORK/res.$n" ) &
else
  echo "NOTRUN: malformed: a symlinked extension is refused (no real symlink on this machine)" > "$WORK/res.$n"
fi
# A DANGLING symlink at the DEFAULT location is refused too (/codex-review round 2).
# `-e` follows the link and is false, so a reader testing `-e` alone took it as
# "no extension" and dropped every fork row at exit 0.
mkdir -p "$WORK/fork2/.claude/hooks"
cp "$SCRIPT" "$HOOKS/route-table.tsv" "$WORK/fork2/.claude/hooks/"
n=$((n+1))
if ln -s "$WORK/fork2/no-such-target.tsv" "$WORK/fork2/.claude/route-table.local.tsv" 2>/dev/null && [ -L "$WORK/fork2/.claude/route-table.local.tsv" ]; then
  ( out=$(printf 'src/a.ts\n' | env -u ROUTE_TABLE_LOCAL bash "$WORK/fork2/.claude/hooks/route-from-diff.sh" --stdin 2>/dev/null); rc=$?
    if [ "$rc" -eq 2 ] && [ -z "$out" ]; then echo PASS; else echo "FAIL: malformed: a dangling default symlink is refused (rc=$rc out=$out)"; fi > "$WORK/res.$n" ) &
else
  echo "NOTRUN: malformed: a dangling default symlink is refused (no real symlink on this machine)" > "$WORK/res.$n"
fi
# A row's fields reach the diagnostic with control bytes stripped, so a row
# cannot write a terminal escape sequence into stderr.
printf '(^|/)x/\tAU\033[31mTH\tfull\ttrue\n' > "$WORK/esc.local.tsv"
n=$((n+1)); (
  err=$(printf 'src/a.ts\n' | ROUTE_TABLE_LOCAL="$WORK/esc.local.tsv" bash "$SCRIPT" --stdin 2>&1 >/dev/null); rc=$?
  esc=$(printf '\033')
  case $err in
    *"$esc"*) echo "FAIL: malformed: a control byte reached the diagnostic" ;;
    *"unknown route 'AU[31mTH'"*) echo PASS ;;
    *) echo "FAIL: malformed: escape-stripped refusal not found (rc=$rc stderr=$err)" ;;
  esac > "$WORK/res.$n" ) &
# The refusal names the file and the line, so a fork can find the row.
printf '# ok\n(^|/)x/\tAUTH/SECURITY\tfull\ttrue\n(^|/)y/\tAUTH\tfull\ttrue\n' > "$WORK/msg.local.tsv"
n=$((n+1)); (
  err=$(printf 'src/a.ts\n' | ROUTE_TABLE_LOCAL="$WORK/msg.local.tsv" bash "$SCRIPT" --stdin 2>&1 >/dev/null)
  case $err in *"msg.local.tsv line 3"*"unknown route 'AUTH'"*) echo PASS ;;
    *) echo "FAIL: malformed: the refusal names file and line (stderr=$err)" ;; esac > "$WORK/res.$n" ) &
# A five-field row is refused for its SHAPE, before any token is read.
printf '(^|/)x/\tAUTH/SECURITY\tfull\ttrue\textra\n' > "$WORK/five.local.tsv"
n=$((n+1)); (
  err=$(printf 'src/a.ts\n' | ROUTE_TABLE_LOCAL="$WORK/five.local.tsv" bash "$SCRIPT" --stdin 2>&1 >/dev/null)
  case $err in *"want 4 TAB-separated fields"*"got 5"*) echo PASS ;;
    *) echo "FAIL: malformed: a five-field row is refused for its shape (stderr=$err)" ;; esac > "$WORK/res.$n" ) &

# ── 5. The canon table: its own last row survives a missing newline ──────────
# Found while writing the extension reader: the table loop dropped a last row
# that had no newline, silently.
printf '(^|/)zz/\tAUTH/SECURITY\tfull\ttrue' > "$WORK/nonl.table.tsv"
n=$((n+1)); (
  out=$(printf 'src/zz/a.ts\n' | ROUTE_TABLE="$WORK/nonl.table.tsv" ROUTE_TABLE_LOCAL="$WORK/empty.local.tsv" bash "$SCRIPT" --stdin 2>/dev/null)
  case $out in *'"route":"AUTH/SECURITY"'*) echo PASS ;;
    *) echo "FAIL: canon table: last row without a newline is dropped (out=$out)" ;; esac > "$WORK/res.$n" ) &

# The MONEY SCOPE test reads the hump form too, so a scope written for
# `billing/` admits `acmeBilling/` (-> `acme-Billing/`) the way the rows do.
printf '(^|[/_.-])billing/\tMONEY-SCOPE\tnone\tfalse\ncharge\tMONEY\tfull\ttrue\n' > "$WORK/scope.table.tsv"
n=$((n+1)); (
  out=$(printf 'src/acmeBilling/charge.ts\n' | ROUTE_TABLE="$WORK/scope.table.tsv" ROUTE_TABLE_LOCAL="$WORK/empty.local.tsv" bash "$SCRIPT" --stdin 2>/dev/null)
  case $out in *'"rigor":"full","codex":true'*) echo PASS ;;
    *) echo "FAIL: money scope: a camelCase scope directory is in scope (out=$out)" ;; esac > "$WORK/res.$n" ) &

# ── 6. Canon never ships the extension file, or a vend would overwrite it ────
n=$((n+1))
if git -C "$HOOKS" ls-files --error-unmatch ../route-table.local.tsv >/dev/null 2>&1; then
  echo "FAIL: canon tracks .claude/route-table.local.tsv; a vend would overwrite every fork's rows" > "$WORK/res.$n"
else
  echo PASS > "$WORK/res.$n"
fi

wait
pass=0; fail=0; notrun=0; i=1
while [ "$i" -le "$n" ]; do
  if [ -s "$WORK/res.$i" ]; then
    r=$(cat "$WORK/res.$i")
    case "$r" in
      PASS) pass=$((pass+1)) ;;
      # NOT RUN is tolerated only where symlinks may be unavailable (Windows
      # shells). Anywhere else it is a failure, so a Linux job cannot skip it.
      NOTRUN:*)
        case "$(uname -s)" in
          MINGW*|MSYS*|CYGWIN*) notrun=$((notrun+1)); echo "$r" ;;
          *) fail=$((fail+1)); echo "FAIL (not run off Windows): ${r#NOTRUN: }" ;;
        esac ;;
      *) fail=$((fail+1)); echo "$r" ;;
    esac
  else
    fail=$((fail+1)); echo "FAIL: case $i wrote no result"
  fi
  i=$((i+1))
done
[ "$notrun" -eq 0 ] || echo "route-keys: $notrun case(s) NOT RUN on this machine (see above); they are neither passes nor failures"
echo "route-keys tests: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
