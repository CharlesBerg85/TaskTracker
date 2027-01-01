#!/usr/bin/env bash
# build-rules-digest.sh — generate RULES.digest.md, the SMALL, STRUCTURED subset
# of the rule corpus that actually gets injected into agents (RA-02, issue #100;
# foundation slice of the #98 re-absorption epic).
#
# Why (rule-reabsorption-design.md §2): the ~5,000-line human corpus is written
# for a human reconstructing what happened — a real, different job. It cannot be
# re-injected at every delivery point: it won't stay live in a long session, and
# re-reading it into an already-full context ACCELERATES the drift it's meant to
# fix. The digest is small enough to re-inject repeatedly, stable enough between
# changes to be prompt-cache friendly, and — critically — STRUCTURED so a script
# can check compliance against it, which prose never can.
#
# GENERATED, never hand-written. Sources of truth (named in the digest header):
#   .claude/hooks/route-table.tsv        → route table (shared with RA-01; NEVER duplicated)
#   .claude/route-table.local.tsv        → a fork's own rows, when present (#806)
#   DOCTRINE.md §6                      → stop-and-ask trip-wires (flat list)
#   DOCTRINE.md §2/§2.5, §13 + solo-dev  → review budget + hard invariants
#   docs/orchestration/_observations-log.md → 5 most-recent UNRESOLVED observations
#
# Guarantees (issue #100 acceptance criteria):
#   - Output ≤ MAX_LINES (default 80). Fails LOUDLY if it would exceed — never
#     truncates silently.
#   - Content-hash guard: regenerates only when a source file changes, so
#     repeated injection stays cache-identical.
#   - Byte-identical on re-run with unchanged sources (no timestamps; the only
#     volatile-looking token, source-hash, is derived from source content).
#   - Unresolved-observation selection is DERIVED from the log, not hand-curated.
#
# Usage:
#   build-rules-digest.sh            regenerate if sources changed (else no-op)
#   build-rules-digest.sh --force    always regenerate
#   build-rules-digest.sh --check    exit 3 if the committed digest is stale vs
#                                    ANY source (route-table/DOCTRINE/obs-log);
#                                    never writes. For local + close-out use.
#   build-rules-digest.sh --check-rules  exit 3 if only the RULE CONTENT (route
#                                    table + §6 trip-wires) is stale — EXCLUDES
#                                    the volatile obs-log, so a close-out's
#                                    observation append never trips it. This is
#                                    the CI freshness gate (OBS-118); a repo-wide
#                                    --check there would red-fail every fan-out
#                                    lane spawned after the first close-out.
#   build-rules-digest.sh --stdout   write the digest to stdout, touch no file
# Exit:
#   0  digest fresh / written        2  usage or missing-source error
#   3  --check[-rules]: stale (regen) 4  would exceed MAX_LINES (source bug)
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="${DIGEST_REPO:-$(cd "$SCRIPT_DIR/../.." && pwd)}"

ROUTE_TABLE="${ROUTE_TABLE:-$SCRIPT_DIR/route-table.tsv}"
# A FORK'S OWN ROUTE ROWS (#806 prerequisite 1). route-from-diff.sh has read
# `.claude/route-table.local.tsv` since #541, but this generator read only the
# vended table, so ConsumerSurge appended its rows to route-table.tsv itself and
# every vend had to carry that edit as a deviation. The extension is resolved the
# way the router resolves it: beside the hooks directory, ROUTE_TABLE_LOCAL
# overrides, an override naming a missing file is an error, and a missing DEFAULT
# just means the fork has no rows of its own. Absent, the digest is byte-identical
# to what it was before this change (canon carries no extension).
if [ -n "${ROUTE_TABLE_LOCAL:-}" ]; then _local_explicit=1; else _local_explicit=0; fi
LOCAL_TABLE="${ROUTE_TABLE_LOCAL:-$SCRIPT_DIR/../route-table.local.tsv}"
# Whether DOCTRINE_FILE came from the CALLER matters below. An explicit override
# that points nowhere must fail LOUD, not be silently redirected to whatever
# CLAUDE.md's include names — masking a misconfiguration is exactly the class
# this change exists to remove.
if [ -n "${DOCTRINE_FILE:-}" ]; then _doctrine_explicit=1; else _doctrine_explicit=0; fi
DOCTRINE_FILE="${DOCTRINE_FILE:-$REPO/DOCTRINE.md}"
if [ -n "${OBS_LOG:-}" ]; then _obs_explicit=1; else _obs_explicit=0; fi
OBS_LOG="${OBS_LOG:-$REPO/docs/orchestration/_observations-log.md}"
# PER-PR RECORDS (#862): the frozen log plus every records/observations/*.md, oldest first
# (records.sh's order), so "most recent" is still the end. An explicit OBS_LOG (the test
# seam) reads that file alone, as before.
OBS_RECS=()
if [ "$_obs_explicit" = 0 ] && [ -f "$SCRIPT_DIR/records.sh" ]; then
  while IFS= read -r _p; do [ -n "$_p" ] && [ -f "$REPO/$_p" ] && OBS_RECS+=("$REPO/$_p"); done \
    < <(bash "$SCRIPT_DIR/records.sh" list observations --root "$REPO" 2>/dev/null)
fi
DIGEST_OUT="${DIGEST_OUT:-$REPO/RULES.digest.md}"
MAX_LINES="${MAX_LINES:-80}"

# A FEATURE-MODE FORK HAS NO ROOT DOCTRINE.md, AND THAT IS THE DESIGN — not a
# broken install. claude-md/template-feature-mode.md @-includes the doctrine
# from the canon clone (`@{{CODEX_LOCAL_CLONE}}/DOCTRINE.md`, line 54), so it is
# read from there and never copied down. Defaulting to "$REPO/DOCTRINE.md"
# therefore looked somewhere that, by design, never exists downstream: this
# script exited 2 in such a fork, in all five modes, so it could never
# regenerate its digest and kept injecting a stale one at every agent spawn as
# authoritative (#142).
#
# SCOPE, stated rather than implied: this resolves the FEATURE-MODE case only.
# claude-md/template-discovery-mode.md carries NO `@` include at all, so a
# discovery-mode fork still exits 2 here — loudly, with the remedy line below
# naming DOCTRINE_FILE. Giving that template an include (or vending the
# doctrine) is a separate change; claiming this fixed "every fork" would be
# false, and review caught exactly that overclaim in the first cut.
#
# The feature-mode fork already declares the path we need. Read it from
# CLAUDE.md rather than inventing a second place to configure the same fact —
# but ONLY when the caller did not set DOCTRINE_FILE themselves.
if [ "$_doctrine_explicit" = 0 ] && [ ! -f "$DOCTRINE_FILE" ] && [ -f "$REPO/CLAUDE.md" ]; then
  _inc="$(sed -n 's|^@[[:space:]]*\(.*/DOCTRINE\.md\)[[:space:]]*$|\1|p' "$REPO/CLAUDE.md" | head -1)"
  # `~/` needs HOME, and HOME can be unset — this script runs `set -u`, so an
  # unguarded ${HOME} would abort the generator with "HOME: unbound variable"
  # instead of falling through to the loud, remedy-bearing die below.
  case "$_inc" in
    "~/"*) [ -n "${HOME:-}" ] && _inc="$HOME/${_inc#\~/}" ;;
  esac
  # ANCHOR A RELATIVE INCLUDE TO $REPO, NOT TO THE CALLER'S CWD. The sed above
  # requires a slash but not a LEADING one, so `@canon/DOCTRINE.md` is accepted —
  # and resolving that against the process CWD makes one fork answer three
  # different ways for one command: the real trip-wires from one directory, a
  # DECOY's from another, exit 2 from the fork's own root. Which doctrine gets
  # injected into every agent must be a property of the FORK, never of the shell
  # that happened to invoke the hook. That silent-wrong-doctrine class is the one
  # this change exists to remove, so importing it here would be self-defeating.
  case "$_inc" in
    ""|/*|~*) ;;
    # A Windows absolute path is already anchored, in either slash style. This
    # arm used to read [A-Za-z]:[/\]*, which matches NEITHER: inside a bash
    # bracket expression the backslash escapes the ']', so the class never
    # closes and the pattern is effectively literal. 'C:/x/DOCTRINE.md' then
    # fell through to the relative arm, got $REPO prefixed, and a Windows fork
    # whose include names its clone by drive path died exit 2 with the doctrine
    # sitting there readable (found in liquid-referrals' fork copy, #806). The
    # backslash is QUOTED below so no reader of this line has to reason about
    # bracket escapes again; test 13c pins both forms.
    [A-Za-z]:/*|[A-Za-z]:'\'*) ;;
    *) _inc="$REPO/$_inc" ;;
  esac
  [ -n "$_inc" ] && [ -f "$_inc" ] && DOCTRINE_FILE="$_inc"
  unset _inc
fi
# THE CANON CLONE, LAST (#821; upstreamed from liquid-referrals, #716 part 1). A
# fork whose CLAUDE.md include did not resolve (the template writes the include
# with the machine's clone path, and a second developer's machine keeps the clone
# somewhere else, #517) still has one place the doctrine certainly is: the canon
# clone its sessions already read, $CODEX_LOCAL_CLONE. It is tried LAST and only
# when nothing nearer resolved: the fork's own root file and its own include both
# win, and an explicit DOCTRINE_FILE is never redirected. With the clone unset, or
# holding no DOCTRINE.md, the "not found" refusal below is unchanged (exit 2): a
# GitHub runner has no clone, and the test suite's declared skip relies on it.
if [ "$_doctrine_explicit" = 0 ] && [ ! -f "$DOCTRINE_FILE" ] && [ -n "${CODEX_LOCAL_CLONE:-}" ] \
   && [ -f "$CODEX_LOCAL_CLONE/DOCTRINE.md" ] && [ -r "$CODEX_LOCAL_CLONE/DOCTRINE.md" ]; then
  DOCTRINE_FILE="$CODEX_LOCAL_CLONE/DOCTRINE.md"
fi
unset _doctrine_explicit

die() { printf 'build-rules-digest: %s\n' "$1" >&2; exit "${2:-2}"; }

mode="${1:-}"
case "$mode" in
  ''|--force|--check|--check-rules|--stdout) ;;
  *) die "usage: build-rules-digest.sh [--force|--check|--check-rules|--stdout]" 2 ;;
esac

for f in "$ROUTE_TABLE" "$OBS_LOG"; do
  [ -f "$f" ] || die "source not found: $f" 2
  # readable too: an unreadable table reads as zero rows, and a routeless digest
  # written with exit 0 is the silent corruption liquid-referrals measured (#806).
  [ -r "$f" ] || die "source not readable: $f" 2
done
# Named separately so the remedy is in the message: this is the one source a
# fork legitimately does not hold, and "source not found" alone sent operators
# looking for a file that was never supposed to be there (#142).
[ -f "$DOCTRINE_FILE" ] || die "DOCTRINE.md not found at $DOCTRINE_FILE.
  A fork does not carry one — it reads the canon clone's. Either add the
  @<canon-clone>/DOCTRINE.md include to CLAUDE.md (the install procedure
  already writes it), set CODEX_LOCAL_CLONE to a canon clone, or set
  DOCTRINE_FILE=<canon-clone>/DOCTRINE.md." 2

# Fail LOUD on a corrupted route-table gate field, SYMMETRIC with route-from-diff.sh
# (#131). The digest embeds these rows and every re-absorbing agent trusts them, so
# a bad codex/rigor token must STOP the build (exit 2) — never silently render
# codex=no, the exact "canon believing itself enforced" propagation #131 is about.
# CR-stripped first so a CRLF checkout is normalized, not rejected.
while IFS=$'\t' read -r _rx _rt _rg _cx; do
  case "$_rx" in ''|'#'*) continue;; esac
  # `none` is a valid rigor (#324). THIS LIST IS A SECOND COPY of the vocabulary
  # route-from-diff.sh validates, and the two MUST move together: this one is
  # reached first in CI, so a token the router accepts and this rejects aborts the
  # digest build with an error naming a table that is, in fact, correct.
  case "$_rg" in none|light|standard|full) ;; *) die "malformed route table: pattern '$_rx' has bad rigor '$_rg' in $ROUTE_TABLE" 2;; esac
  case "$_cx" in true|false) ;; *) die "malformed route table: pattern '$_rx' has bad codex flag '$_cx' in $ROUTE_TABLE (normalize the table to LF — a CRLF checkout corrupts the trailing field)" 2;; esac
done < <(tr -d '\r' < "$ROUTE_TABLE")

# The extension, validated BEFORE anything renders. Same rules as the router's
# existence checks: a symlink (dangling or not) is refused, an explicit override
# that names nothing is an error, and the gate tokens must parse. The router stays
# the authority on the escalate-only rules; this generator only summarizes, but it
# must never render a row the router would refuse as though it were in force.
ROUTE_TABLES=("$ROUTE_TABLE")
if [ "$_local_explicit" = 1 ] && [ ! -e "$LOCAL_TABLE" ] && [ ! -L "$LOCAL_TABLE" ]; then
  die "route table extension not found: $LOCAL_TABLE (ROUTE_TABLE_LOCAL names it)" 2
fi
if [ -e "$LOCAL_TABLE" ] || [ -L "$LOCAL_TABLE" ]; then
  [ ! -L "$LOCAL_TABLE" ] || die "route table extension is a symlink, which is refused: $LOCAL_TABLE" 2
  { [ -f "$LOCAL_TABLE" ] && [ -r "$LOCAL_TABLE" ]; } || die "route table extension is not a readable file: $LOCAL_TABLE" 2
  while IFS= read -r _line; do
    case "$_line" in ''|'#'*) continue;; esac
    case "$_line" in *[![:space:]]*) ;; *) continue;; esac
    IFS=$'\t' read -r _rx _rt _rg _cx _extra <<<"$_line"
    [ -n "$_rx" ] && [ -n "$_rt" ] && [ -z "${_extra:-}" ] || die "malformed route table extension: $LOCAL_TABLE: expected 4 tab-separated fields: $_line" 2
    case "$_rg" in none|light|standard|full) ;; *) die "malformed route table extension: pattern '$_rx' has bad rigor '$_rg' in $LOCAL_TABLE" 2;; esac
    case "$_cx" in true|false) ;; *) die "malformed route table extension: pattern '$_rx' has bad codex flag '$_cx' in $LOCAL_TABLE" 2;; esac
  done < <(tr -d '\r' < "$LOCAL_TABLE")
  ROUTE_TABLES+=("$LOCAL_TABLE")
fi
unset _local_explicit _line _extra

# ── portable content hash of the ordered source stream ─────────────────────
# Stable => the digest is byte-identical between runs with unchanged sources,
# and the guard can tell "sources changed" from "nothing to do".
hash_stream() {
  if command -v shasum >/dev/null 2>&1; then shasum -a 256 | cut -c1-16
  elif command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -c1-16
  else cksum | tr ' ' '_'; fi
}
# tr -d '\r' so the freshness hash is stable across LF/CRLF checkouts — a Windows
# working copy must not read "STALE" (or ship a CR-corrupted digest) purely from
# line endings (#131). On canon's LF sources this is a no-op, so the committed hash
# is unchanged.
SRC_HASH="$(cat "${ROUTE_TABLES[@]}" "$DOCTRINE_FILE" "$OBS_LOG" ${OBS_RECS[@]+"${OBS_RECS[@]}"} | tr -d '\r' | hash_stream)"

# ── section builders (each writes plain lines to stdout) ───────────────────

# Route table: grouped by (route,rigor,codex) in first-appearance order, patterns
# listed verbatim from the tsv. Generated FROM the shared data file — the digest
# never re-encodes the mapping, it summarizes it.
build_routes() {
  awk -F'\t' '
    { sub(/\r$/, "") }   # CR-strip a CRLF checkout before field use, so the
                         # embedded digest never ships codex=no from "true\r" (#131)
    /^#/ || /^[ \t]*$/ { next }
    {
      key=$2 "\t" $3 "\t" $4
      if (!(key in seen)) { seen[key]=1; order[++n]=key; route[key]=$2; rig[key]=$3; cx[key]=$4 }
      pat[key]=pat[key] " " $1
    }
    END {
      for (i=1;i<=n;i++){ k=order[i]; c=(cx[k]=="true")?"yes":"no";
        print "ROUTE=" route[k] " rigor=" rig[k] " codex=" c " patterns:" pat[k] }
    }
  ' "${ROUTE_TABLES[@]}"
  echo "# union: multi-route diff -> strictest route + max rigor + codex-if-any; no match -> STANDARD FEATURE (never TYPO/DOC)"
}

# Trip-wires: first column of the DOCTRINE §6 "Universal Stop-and-Ask" table.
build_tripwires() {
  awk '
    /^## / { if (inl) exit; if ($0 ~ /Universal Stop-and-Ask/) inl=1; next }
    inl && /^\|/ {
      if ($0 ~ /Trip-wire/) next
      if ($0 ~ /^\|[-: |]*\|[-: |]*$/) next
      split($0, a, "|"); cell=a[2]
      gsub(/^[ \t]+|[ \t]+$/, "", cell)
      if (cell != "") print "- " cell
    }
  ' "$DOCTRINE_FILE"
}

# Unresolved observations: walk the append-only log newest-first (newest is at
# the BOTTOM) and take the first 5 that are UNRESOLVED, applying RA-08's canonical
# convention VERBATIM (patterns/continuous-audit-discipline.md, now on main):
#   - Each observation carries a `**ID:** OBS-N` anchor (OBS-N unique in the log).
#   - It is resolved iff a later line `RESOLVED: OBS-N` references it (append-only;
#     never an edit). Legacy entries with no **ID:** are grandfathered out.
#   - Fence-aware: a RESOLVED:/##/**ID:** line inside a ``` fenced example is
#     documentation, not data.
# Using the unique OBS-N anchor (not the observation header) is deliberate — an
# earlier header-substring scheme collapsed to date-only matching, so one marker
# wrongly resolved every same-date observation (RA-02 round-1 MUST_FIX). OBS-N has
# no such collision.
build_observations() {
  awk '
    /^(```|~~~)/ { infence = !infence; next }
    infence { next }
    /^RESOLVED:[[:space:]]+OBS-[0-9]+/ {
      if (match($0, /OBS-[0-9]+/)) resolved[substr($0, RSTART, RLENGTH)] = 1
      next
    }
    /^## / {
      o++; oid[o]=""
      raw=$0; sub(/^## /,"",raw)
      nseg=split(raw, seg, / — /)
      date=seg[1]; gsub(/[ \t]+$/,"",date)
      subj=(nseg>=2 ? seg[2] : ""); gsub(/^[ \t]+|[ \t]+$/,"",subj)
      rest=""; for(i=3;i<=nseg;i++) rest=rest (rest=="" ? "" : " — ") seg[i]
      gsub(/^[^A-Za-z0-9]+/,"",rest)        # drop leading emoji/category glyphs
      otext[o]="- " date " | " subj (rest=="" ? "" : " | " rest)
      next
    }
    /^\*\*ID:\*\*[[:space:]]*OBS-[0-9]+/ {
      if (o > 0 && match($0, /OBS-[0-9]+/)) oid[o]=substr($0, RSTART, RLENGTH)
      next
    }
    END {
      c=0
      for (i=o; i>=1 && c<5; i--) {
        if (oid[i]=="" || (oid[i] in resolved)) continue   # unidentified or resolved
        print otext[i]; c++
      }
    }
  ' "$OBS_LOG" ${OBS_RECS[@]+"${OBS_RECS[@]}"}
}

# ── rule-content hash (the CI freshness gate; OBS-118) ─────────────────────
# The CI gate must catch a route-table.tsv / DOCTRINE-§6 change shipped WITHOUT
# regenerating the digest — but it must NOT trip on the volatile observations
# section, which every close-out appends to. A repo-wide `--check` in CI would
# red-fail every fan-out lane spawned after the first close-out (its tree carries
# the appended obs-log + the not-yet-regenerated digest) and halt the run. So the
# gate hashes only the RENDERED rule content: routes + §6 trip-wires. Stable
# against obs-log changes AND against DOCTRINE edits outside §6 (build_tripwires
# extracts only §6), so it flags exactly when the injected rules actually drift.
# The hardcoded review-budget/hard-invariants ride --force like SRC_HASH does — a
# change to them is a script edit, caught in review, not a source-file drift.
RULES_HASH="$( { build_routes; build_tripwires; } | hash_stream )"
#
# review-budget used to open with `max_parallel_lanes=3`: a display string for the
# orchestration lane cap that no hook or code ever enforced (#119's own evidence),
# filed under a REVIEW heading. #119 then cut the concurrent-count ceiling outright,
# but the bare key=value survived and read as a binding cap, and an HQ session took
# it as a limit on concurrent child sessions (2026-09-26). The line now says the
# opposite, in words. The advisory wave cap (~3-4 lanes, a compute throttle on
# Phase-0 fan-out) lives in patterns/solo-dev-mode.md §"Degradation control", not here.

# ── assemble the digest body deterministically ─────────────────────────────
LOCAL_LABEL=""
[ "${#ROUTE_TABLES[@]}" -gt 1 ] && LOCAL_LABEL=" + .claude/route-table.local.tsv"
build_digest() {
  cat <<EOF
<!-- RULES.digest.md — GENERATED by .claude/hooks/build-rules-digest.sh. DO NOT EDIT BY HAND. -->
<!-- The machine-checkable subset injected into agents at every delivery point (epic #98 / RA-02 #100). -->
<!-- The ~5,000-line human corpus is NOT injected — it stays for reconstruction. Regenerate: bash .claude/hooks/build-rules-digest.sh -->
<!-- sources: .claude/hooks/route-table.tsv${LOCAL_LABEL} · DOCTRINE.md §2/§6/§13 · patterns/solo-dev-mode.md · docs/orchestration/_observations-log.md -->
<!-- source-hash: $SRC_HASH (regenerates only when a source changes → stable, prompt-cache friendly) -->
<!-- rules-hash: $RULES_HASH (CI freshness gate — route table + §6 trip-wires only; obs-log + hardcoded blocks excluded, so close-out obs appends never trip it — OBS-118) -->

# RULES.digest

## route-table  (changed-path pattern -> required rigor + gates; DERIVED from the diff, never a typed label)
$(build_routes)

## stop-and-ask  (trip-wires — pause for an explicit developer "yes"; source: DOCTRINE.md §6)
$(build_tripwires)

## review-budget  (source: patterns/solo-dev-mode.md · DOCTRINE.md §13)
concurrent_reviews=uncapped by design (#119 scope cut, Charlie 2026-08-04); no key here caps concurrent sessions or lanes (the advisory ~3-4 lane wave cap lives in patterns/solo-dev-mode.md §Degradation control)
default_rigor=derived-from-diff (standard baseline; full on AUTH/SECURITY/SCHEMA per route-table)
escalation_cap_rounds=3

## hard-invariants  (source: DOCTRINE.md §2 / §2.5)
- never force-push to main/master/production/release/* (absolute; no override possible)
- never git push --force / --force-with-lease: the AGENT never runs it, under any approval; approval lets the DEVELOPER run it out-of-band on a non-shared branch (#137)
- never git push --no-verify / --no-gpg-sign / -c commit.gpgsign=false
- never commit secrets: .env* / *.pem / *.key / API keys
- never git add -A / git add . in a shared working tree — stage explicit paths only
- never git push without explicit developer approval (a solo-dev declaration = blanket push auth for that session)

## unresolved-observations  (5 most recent; source: docs/orchestration/_observations-log.md)
$(build_observations)
EOF
}

BODY="$(build_digest)"
LINES="$(printf '%s\n' "$BODY" | wc -l | tr -d ' ')"

# ── line-count guard: fail LOUDLY, never truncate ──────────────────────────
if [ "$LINES" -gt "$MAX_LINES" ]; then
  die "digest is $LINES lines, exceeds the $MAX_LINES-line ceiling. The correct fix is to CUT content, not raise the ceiling (issue #100). Not writing." 4
fi

# ── content-hash guard / mode dispatch ─────────────────────────────────────
digest_is_fresh() {
  [ -f "$DIGEST_OUT" ] || return 1
  grep -qF "source-hash: $SRC_HASH " "$DIGEST_OUT" 2>/dev/null
}
# The rule-content gate (OBS-118): fresh iff the committed digest carries the
# CURRENT rules-hash — i.e. routes + §6 trip-wires are up to date, regardless of
# obs-log churn. A pre-rules-hash digest (older format, no line) reads as STALE,
# which correctly forces a one-time regen on adoption.
#
# AND THE BODY IS WHAT THE SOURCES RENDER (#907; Liquid Manzana codex
# cxr-05370dc457c030da741e). The hash line alone proved only that the SOURCES had
# not moved: a digest whose route rows or trip-wire text were edited by hand, with
# the hash line left as it was, read as fresh, and agents load that body as their
# rules. So the two rules sections of the committed file (from "## route-table" up
# to "## review-budget") are compared with what this run renders, CR aside. The
# observations section and the header stay outside the comparison, so a close-out's
# obs-log append still never trips the gate (OBS-118).
rules_section() { tr -d '\r' | awk '/^## route-table/ { p = 1 } /^## review-budget/ { p = 0 } p'; }
RULES_WHY=''
rules_are_fresh() {
  RULES_WHY=''
  [ -f "$DIGEST_OUT" ] || { RULES_WHY=missing; return 1; }
  grep -qF "rules-hash: $RULES_HASH " "$DIGEST_OUT" 2>/dev/null || { RULES_WHY=stale; return 1; }
  [ "$(rules_section < "$DIGEST_OUT")" = "$(printf '%s\n' "$BODY" | rules_section)" ] || { RULES_WHY=edited; return 1; }
}

case "$mode" in
  --stdout)
    printf '%s\n' "$BODY"
    ;;
  --check)
    if digest_is_fresh; then
      printf 'build-rules-digest: fresh (%s lines, hash %s)\n' "$LINES" "$SRC_HASH"
    else
      die "STALE — sources changed since $DIGEST_OUT was generated; run: bash .claude/hooks/build-rules-digest.sh" 3
    fi
    ;;
  --check-rules)
    if rules_are_fresh; then
      printf 'build-rules-digest: rule-content fresh (rules-hash %s)\n' "$RULES_HASH"
    elif [ "$RULES_WHY" = edited ]; then
      die "EDITED rule-content — $DIGEST_OUT carries the current rules-hash, but its route-table or stop-and-ask section is not what the sources render: the file was changed by hand (#907). It is generated; run: bash .claude/hooks/build-rules-digest.sh --force" 3
    else
      die "STALE rule-content — route-table.tsv or DOCTRINE §6 changed since $DIGEST_OUT was generated; run: bash .claude/hooks/build-rules-digest.sh" 3
    fi
    ;;
  ''|--force)
    if [ "$mode" != "--force" ] && digest_is_fresh; then
      printf 'build-rules-digest: up to date (%s lines, hash %s)\n' "$LINES" "$SRC_HASH"
    else
      printf '%s\n' "$BODY" > "$DIGEST_OUT" || die "cannot write $DIGEST_OUT" 2
      printf 'build-rules-digest: wrote %s (%s lines, hash %s)\n' "$DIGEST_OUT" "$LINES" "$SRC_HASH"
    fi
    ;;
esac
