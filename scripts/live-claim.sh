#!/usr/bin/env bash
# live-claim.sh 1.0 — hold the project's LIVE-ENVIRONMENT lock around a change no
# merge queue can see: AWS console or CLI changes, live-database migrations, ECS
# service updates (LMZ OBS-90; patterns/conductor-mesh.md §10 "Live claims").
#
# Independent of the merge mode (#800, Charles decision 2, 2026-12-10): it works
# under mode=off, mode=queue and the deprecated mode=slot alike. The ledger is the
# same issue and the same lines as before (`CLAIM live:<label>`, `RELEASE
# live:<label> uat=…`), so old ledgers still replay: the slot issue in mode=slot,
# or the issue named by `issue=<N>` in .claude/merge-mode.conf otherwise.
#
# USAGE
#   bash scripts/live-claim.sh claim <label> [--fix]
#       before the first mutating step; refused while another live claim (or, in
#       mode=slot, a PR) holds the lock, and after a uat=red release unless --fix.
#   bash scripts/live-claim.sh release <label> --uat green|red|none [--run ID]
#       after the change's verify step. uat=red freezes live claims for everyone
#       until a green release. In mode=queue it does NOT stop GitHub merging the
#       next PR: a human pauses the merge queue by hand (§10 "A red deploy").
#   Common flags: --by "<conductor title>", --human <name>, --note "<text>".
#
# This is the front door; the ledger code is scripts/pr-slot.sh `live`, which
# still answers that old spelling with a deprecation line. Retiring pr-slot.sh
# means moving that code here first.
#
# EXIT 0 done · 1 refused · 2 usage · 3 environment (gh, network, git).
set -u
HERE=$(cd -P -- "$(dirname -- "$0")" && pwd -P)
case ${1:-} in
  claim|release) ;;
  -h|--help|help|'') sed -n '2,/^set -u$/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
  *) echo "live-claim: unknown command '$1' (claim | release)" >&2; exit 2 ;;
esac
SUB=$1; shift
LABEL=${1:-}; shift || true
case $LABEL in ''|-*) echo "live-claim: $SUB needs a <label> (letters, digits, . _ / -)" >&2; exit 2 ;; esac
[ -r "$HERE/pr-slot.sh" ] || { echo "live-claim: $HERE/pr-slot.sh is missing (vend it alongside this script)" >&2; exit 3; }
LIVE_CLAIM_FRONT_DOOR=1 exec bash "$HERE/pr-slot.sh" live "$SUB" "$LABEL" "$@"
