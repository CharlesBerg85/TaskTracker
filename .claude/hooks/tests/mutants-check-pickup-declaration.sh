#!/usr/bin/env bash
# Mutation battery for check-pickup-declaration.sh. Each mutation must turn the
# fixture suite RED; an ALIVE line is a decision no case pins.
set -u
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)" || exit 1
SP=$(mktemp -d); trap 'rm -rf "$SP"' EXIT
H=.claude/hooks/check-pickup-declaration.sh
SUITE=.claude/hooks/tests/test-check-pickup-declaration.sh
ORIG="$SP/pickup-hook.orig"
cp "$H" "$ORIG"
dead=0; alive=0; missed=0

if ! bash "$SUITE" >/dev/null 2>&1; then
  echo "FAIL: the suite is RED before any mutation — the battery certifies nothing"
  exit 1
fi

mut() {
  local name="$1" old="$2" new="$3"
  OLD="$old" NEW="$new" SRC="$ORIG" DST="$H" node -e '
    const fs=require("fs");
    const s=fs.readFileSync(process.env.SRC,"utf8");
    const n=s.split(process.env.OLD).length-1;
    if(n!==1){process.exit(3);}
    const out=s.split(process.env.OLD).join(process.env.NEW);
    if(out===s){process.exit(4);}
    fs.writeFileSync(process.env.DST,out);
  '
  local rc=$?
  if [ $rc -ne 0 ]; then
    echo "  MISS  $name  (anchor matched 0 or >1, or was a no-op)"
    missed=$((missed+1)); cp "$ORIG" "$H"; return
  fi
  if bash "$SUITE" >/dev/null 2>&1; then
    echo "  ALIVE $name  — the suite stayed GREEN; this decision is pinned by no case"
    alive=$((alive+1))
  else
    dead=$((dead+1))
  fi
  cp "$ORIG" "$H"
}

mut "fire on EVERY path (drop the scope exclusions)" \
  '  *)                                                exit 0 ;;  # unknown = quiet' \
  '  *) ;;'
mut "never observe (fast path always exits)" \
  'if marker_is_current; then' \
  'if true; then'
mut "accept a STALE declaration" \
  '  grep -q "$TODAY" "$MARKER" 2>/dev/null || return 1' \
  '  true'
mut "accept a marker naming NO ROUTE (the wire between the two halves)" \
  '  LC_ALL=C grep -Eqi "$ROUTES" "$MARKER" 2>/dev/null || return 1' \
  '  true'
mut "drop the file_path NAMING in the report" \
  '  file: $FP' \
  '  file: <redacted>'
mut "ENFORCE flag ignored (never blocks)" \
  'if [ "${PICKUP_GATE_ENFORCE:-0}" = "1" ]; then' \
  'if false; then'
mut "ENFORCE always on (blocks in shadow mode)" \
  'if [ "${PICKUP_GATE_ENFORCE:-0}" = "1" ]; then' \
  'if true; then'
mut "stop at the FIRST file_path occurrence (the sibling key-vs-value bypass)" \
  '    *) continue ;;                     # a VALUE, not a key — keep walking' \
  '    *) break ;;'
mut "treat a docs path as in-scope (drop the md exclusion)" \
  '  */docs/*|docs/*|*.md|*.mdx)                       exit 0 ;;  # docs + every record' \
  '  */nothing-matches-this/*)                         exit 0 ;;'

echo "----------------------------------------"
echo "check-pickup-declaration mutants: $dead dead, $alive alive, $missed stale-anchor"
cmp -s "$ORIG" "$H" && echo "hook restored to original" || echo "*** HOOK NOT RESTORED ***"
[ "$alive" -eq 0 ] && [ "$missed" -eq 0 ]
