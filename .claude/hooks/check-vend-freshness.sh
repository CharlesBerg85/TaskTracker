#!/usr/bin/env bash
# Consumer-side vend freshness (#391) — "am I behind canon, and on WHAT?"
#
# WHY THIS EXISTS. `claude-md/VENDED.tsv` is an INTEGRITY manifest, not a
# distribution path. Its CI check asserts one property — a changed artifact
# carries a changed version — which is a statement about canon's own hygiene and
# says nothing about any consumer. Canon holds no registry of its forks, and the
# only pull trigger is `workflows/canonical-sync-procedure.md`, whose stated
# cadence is "periodically (quarterly is a reasonable cadence)".
#
# So on 2026-09-17 the review posture changed in canon and reached nobody: forks
# kept routing to the reviewer the change had just banned, with their CLAUDE.md
# and their resolver in direct contradiction. A policy that exists only upstream
# is not in force anywhere. Staleness has to be a DETECTED condition, not a
# remembered chore — the same move `gbrain-sync-automation.md` Rule 3 and
# `canon-read-path.md` Rule 3 already make for the clone.
#
# THE CHECK BELONGS ON THE FORK SIDE. Canon does not know who forked it and
# should not have to; the fork knows where canon is. No registry, no push.
#
# ── DIRECTION IS THE WHOLE PROBLEM (#353) ────────────────────────────────────
# sha(fork) != sha(canon) is SYMMETRIC. It is the identical signal whether the
# fork is three versions stale or carries five guards canon lacks. That is not
# academic: on 2026-08-24 a whole-file vend into liquid-manzana silently reverted
# five hardening guards, with no conflict and no warning (#192, still open). A
# list that reports every difference identically WILL be read as a copy list.
#
# So this never prints a bare "differs". Every row resolves to a direction:
#
#   CURRENT   sha(local) == canon's current hash.
#   BEHIND    sha(local) == a hash canon PUBLISHED EARLIER for this path, read
#             out of VENDED.tsv's own git history. Provably stale, and it can
#             name the version you are on. Safe to pull.
#   DIVERGED  matches no hash canon ever published -> the fork changed it.
#             DECLARED in .claude/vend-deviations.tsv (the #353 shape) -> shown,
#             and NOT listed for pull.
#             UNDECLARED -> stop and ask. Never "just pull".
#   MISSING   the artifact is not present in the fork at all.
#
# WHAT "CANON" IS HERE (#936). With a git clone, canon is one COMMIT: the clone's
# refs/remotes/origin/main, read from git objects (the manifest and every earlier
# revision of it). Never the clone's working tree or its HEAD: a checkout that is
# behind, ahead or dirty does not change the answer. When this project's
# .claude/vend-record.tsv names a canon commit the clone cannot see or place, the
# clone is behind the vend, and an unmatched row reads
#   DIFFERS-CLONE-BEHIND-VEND   direction NOT determined; fetch the clone.
# and never DIVERGED-UNDECLARED: the checker is behind, not the fork.
#
# HISTORY NEEDS A CLONE. Reading past hashes means reading VENDED.tsv's git
# history, which `gh api` can only do at one call per revision. With a clone
# (canon-read-path.md Rule 1, the documented fast path) direction is exact.
# Without one this reports DIFFERS-UNKNOWN-DIRECTION and SAYS SO, rather than
# guessing a direction it did not measure. An instrument that cannot tell stale
# from hardened must not pick one.
#
# ADVISORY, and it never reports green for a check it could not run. Unreachable
# canon is exit 3 with an explicit reason — an absence of evidence is not
# evidence of green (admin-merge-gate's empty-check-list rule, OBS-128).
#
# Exit: 0 all current · 1 BEHIND/MISSING/undetermined (pull, or go measure)
#       2 an UNDECLARED divergence (stop and ask) · 3 canon unreachable
#       4 bad arguments or malformed manifest
set -u

ROOT="."
MANIFEST=""
JSON=0
while [ $# -gt 0 ]; do
  case "$1" in
    --root) ROOT="${2:?--root needs a path}"; shift 2 ;;
    --manifest) MANIFEST="${2:?--manifest needs a path}"; shift 2 ;;
    --json) JSON=1; shift ;;
    -h|--help) sed -n '2,/^set -u$/p' "$0" | sed '$d'; exit 0 ;;
    *) echo "check-vend-freshness: unknown argument: $1" >&2; exit 4 ;;
  esac
done
[ -d "$ROOT" ] || { echo "check-vend-freshness: --root is not a directory: $ROOT" >&2; exit 4; }

# The hash contract, byte-identical to scripts/check-vend-manifest.ts:
# sha256 over the content with CR stripped, first 16 hex. A fork on Windows with
# core.autocrlf=true holds CRLF on disk and MUST still compare equal — OBS-239,
# where autocrlf produced three silent no-ops in one session.
if command -v sha256sum >/dev/null 2>&1; then
  _sha() { tr -d '\r' | sha256sum | cut -c1-16; }
elif command -v shasum >/dev/null 2>&1; then
  _sha() { tr -d '\r' | shasum -a 256 | cut -c1-16; }
else
  echo "check-vend-freshness: no sha256sum or shasum on PATH — nothing was compared" >&2
  exit 3
fi

stale_clone=0
vend_ahead=0     # 1: this project vended a canon commit the clone cannot see or place (#936)
CANON_REF=""
TMPD="$(mktemp -d)"
trap 'rm -rf "$TMPD"' EXIT

CLONE="${CODEX_LOCAL_CLONE:-}"
CANON_TSV=""
SRC=""
HAVE_HISTORY=0
if [ -n "$MANIFEST" ] && [ -r "$MANIFEST" ]; then
  CANON_TSV="$MANIFEST"
  SRC="explicit:$MANIFEST"
elif [ -n "$CLONE" ] && git -C "$CLONE" rev-parse --git-dir >/dev/null 2>&1; then
  # CANON IS A COMMIT, NEVER A CHECKOUT (#936). This branch used to read the
  # manifest from the clone's WORKING TREE and the published-hash history from its
  # HEAD. On 2026-12-22 a project vended canon ffe5a1e5 through a clone whose HEAD
  # still sat 29 commits back (vend.sh reads origin/main's objects, so the vend was
  # right), and this check then printed 23 DIVERGED-UNDECLARED rows: every file the
  # fork held at a version published after the clone's HEAD matched "no hash canon
  # ever published". The fork was ahead of the checker's own reference, and the
  # checker called the fork wrong, on the one row that says STOP.
  #
  # So the manifest and the history are read from git OBJECTS at one commit:
  #   - refs/remotes/origin/main, canon as the clone last fetched it. What is
  #     checked out, and any uncommitted edit, no longer matters at all.
  #   - If this project's .claude/vend-record.tsv names the canon commit it was
  #     last vended from and that commit is AHEAD of the clone's origin/main (the
  #     ref is stale but the object is here), that commit is the reference: the
  #     newest canon this clone can prove.
  #   - If the clone does not hold that commit, or cannot place it on the line
  #     of its origin/main, the clone is BEHIND THE VEND. A row that matches no
  #     hash it knows is then reported as direction NOT determined, never as a fork
  #     edit: an instrument that cannot see the commit cannot say who changed what.
  # A clone that cannot prove it is current (no origin/main, an old or missing
  # FETCH_HEAD, a vend it is behind) still keeps the run from exiting 0.
  CANON_REF="$(git -C "$CLONE" rev-parse --verify --quiet 'refs/remotes/origin/main^{commit}' 2>/dev/null || true)"
  REF_NAME="origin/main"
  if [ -z "$CANON_REF" ]; then
    # AN UNRESOLVABLE origin/main IS NOT FRESHNESS (OBS-128): a shallow clone, a
    # fork without the remote-tracking branch. HEAD is the only commit left to
    # read, and nothing read from it is known to be current.
    echo "check-vend-freshness: WARNING — origin/main does not resolve in the clone at $CLONE." >&2
    echo "  Its position relative to canon CANNOT be established, so nothing below is known to be current." >&2
    stale_clone=1
    CANON_REF="$(git -C "$CLONE" rev-parse --verify --quiet 'HEAD^{commit}' 2>/dev/null || true)"
    REF_NAME="HEAD (origin/main does not resolve)"
  fi
  VEND_SHA=""
  if [ -f "$ROOT/.claude/vend-record.tsv" ]; then
    VEND_SHA="$(tr -d '\r' < "$ROOT/.claude/vend-record.tsv" | sed -n 's/^# canon-sha: \([0-9a-f]\{40\}\)$/\1/p' | head -1)"
  fi
  if [ -n "$VEND_SHA" ] && [ -n "$CANON_REF" ]; then
    if ! git -C "$CLONE" cat-file -e "$VEND_SHA^{commit}" 2>/dev/null; then
      echo "check-vend-freshness: WARNING — this project was last vended from canon ${VEND_SHA:0:12}, and the clone at $CLONE does not hold that commit." >&2
      echo "  The clone is BEHIND the vend. Fetch it (git -C \"$CLONE\" fetch origin) and re-run." >&2
      vend_ahead=1; stale_clone=1
    elif git -C "$CLONE" merge-base --is-ancestor "$VEND_SHA" "$CANON_REF" 2>/dev/null; then
      :   # the usual case: the clone's canon is at or past what the project vended
    elif git -C "$CLONE" merge-base --is-ancestor "$CANON_REF" "$VEND_SHA" 2>/dev/null; then
      echo "check-vend-freshness: WARNING — the clone's $REF_NAME (${CANON_REF:0:12}) is BEHIND canon ${VEND_SHA:0:12}, which this project was last vended from." >&2
      echo "  Comparing against the vended commit, the newest canon this clone holds. Fetch the clone to see anything newer." >&2
      CANON_REF="$VEND_SHA"; REF_NAME="the commit this project was vended from"
      stale_clone=1
    else
      echo "check-vend-freshness: WARNING — this project was last vended from canon ${VEND_SHA:0:12}, which is not on the line of the clone's $REF_NAME (${CANON_REF:0:12})." >&2
      echo "  The clone cannot place that vend. Fetch it (git -C \"$CLONE\" fetch origin) and re-run." >&2
      vend_ahead=1; stale_clone=1
    fi
  fi
  if [ -n "$CANON_REF" ]; then
    # ls-tree, then the blob by id: no <rev>:<path> argument for Git Bash to rewrite.
    TSV_OID="$(git -C "$CLONE" ls-tree "$CANON_REF" -- claude-md/VENDED.tsv 2>/dev/null | awk '$2 == "blob" { print $3; exit }')"
    if [ -n "$TSV_OID" ] && git -C "$CLONE" cat-file blob "$TSV_OID" > "$TMPD/VENDED.tsv" 2>/dev/null && [ -s "$TMPD/VENDED.tsv" ]; then
      CANON_TSV="$TMPD/VENDED.tsv"
      SRC="clone:$CLONE@${CANON_REF:0:12} ($REF_NAME)"
      HAVE_HISTORY=1
    fi
  fi
  if [ -n "$CANON_TSV" ]; then
    HEAD_SHA="$(git -C "$CLONE" rev-parse --verify --quiet 'HEAD^{commit}' 2>/dev/null || true)"
    if [ -n "$HEAD_SHA" ] && [ "$HEAD_SHA" != "$CANON_REF" ]; then
      echo "check-vend-freshness: note — the clone's checkout (HEAD ${HEAD_SHA:0:12}) is not what is compared. Canon is read from ${CANON_REF:0:12} ($REF_NAME)." >&2
    fi
    FH="$(git -C "$CLONE" rev-parse --git-path FETCH_HEAD 2>/dev/null)"
    case "$FH" in /*|[A-Za-z]:*) ;; *) FH="$CLONE/$FH" ;; esac
    if [ -f "$FH" ]; then
      # PORTABILITY: GNU `date -r <file>` reads a file's mtime; BSD/macOS `date -r`
      # expects EPOCH SECONDS, so it fails there, falls through to 0, and every
      # clone reads as hundreds of thousands of hours old — a permanent false
      # warning that trains the reader to ignore the real one. `stat` has the same
      # split, so try both spellings and treat "no answer" as unknown, not as 0.
      FH_MTIME="$(stat -c %Y "$FH" 2>/dev/null || stat -f %m "$FH" 2>/dev/null || echo "")"
      if [ -n "$FH_MTIME" ]; then
        FETCH_AGE_H=$(( ( $(date +%s) - FH_MTIME ) / 3600 ))
      else
        FETCH_AGE_H=-1
        echo "check-vend-freshness: WARNING — could not read the clone's FETCH_HEAD mtime, so its fetch age is UNKNOWN." >&2
        stale_clone=1
      fi
      if [ "$FETCH_AGE_H" -gt 48 ] 2>/dev/null; then
        echo "check-vend-freshness: WARNING — the clone last fetched ${FETCH_AGE_H}h ago (>48h, canon-read-path.md Rule 3)." >&2
        echo "  Canon is read from a remote ref that old, so anything published since is not seen. Fetch and re-run." >&2
        stale_clone=1
      fi
    else
      echo "check-vend-freshness: WARNING — no FETCH_HEAD in the clone, so its freshness cannot be established at all." >&2
      stale_clone=1
    fi
  fi
elif [ -n "$CLONE" ] && [ -r "$CLONE/claude-md/VENDED.tsv" ]; then
  # A plain directory copy of canon, not a git clone: its manifest can be read and
  # nothing else. No history, so direction is reported as undetermined below.
  CANON_TSV="$CLONE/claude-md/VENDED.tsv"
  SRC="copy:$CLONE"
elif command -v gh >/dev/null 2>&1; then
  if gh api repos/Lettuce-Labs/lettuce-codex/contents/claude-md/VENDED.tsv --jq .content 2>/dev/null \
      | base64 -d > "$TMPD/VENDED.tsv" 2>/dev/null && [ -s "$TMPD/VENDED.tsv" ]; then
    CANON_TSV="$TMPD/VENDED.tsv"
    SRC="gh-api"
  fi
fi

if [ -z "$CANON_TSV" ]; then
  echo "check-vend-freshness: CANNOT REACH CANON — no readable \$CODEX_LOCAL_CLONE, and gh api did not return the manifest." >&2
  echo "  NOTHING WAS COMPARED. This is not a clean result and must not be read as one." >&2
  echo "  Set CODEX_LOCAL_CLONE (canon-read-path.md Rule 1), or authenticate gh — the repo" >&2
  echo "  is private, so raw.githubusercontent URLs 404 and only the gh api path works (Rule 2)." >&2
  exit 3
fi

TAB="$(printf '\t')"
if ! grep -q "$TAB" "$CANON_TSV"; then
  echo "check-vend-freshness: manifest carries no TAB-separated rows: $CANON_TSV" >&2
  exit 4
fi

HIST="$TMPD/hist.tsv"
: > "$HIST"
if [ "$HAVE_HISTORY" = "1" ]; then
  # EVERY REVISION OF THE MANIFEST UP TO THE REFERENCE COMMIT, in one read. The
  # revisions are named on cat-file's STDIN, where Git Bash rewrites nothing. The
  # old loop ran `git show <rev>:<path>` per revision under MSYS2_ARG_CONV_EXCL,
  # and its first cut used `git -C` with it: the exclusion also stopped the
  # conversion of -C's own argument, git died, the history came back empty, and
  # every STALE artifact fell through to DIVERGED-UNDECLARED. It failed in the safe
  # direction, which is why it would have survived review: the only symptom was
  # that BEHIND never fired, and a run with no BEHIND rows looks exactly like a
  # fork that is up to date.
  #
  # --full-history: a revision reachable only through a merge is still a revision
  # canon published. CR is stripped for the reason `_sha` strips it: a revision
  # committed under core.autocrlf must compare equal to one committed under LF
  # (OBS-239). The batch's own header lines hold no TAB, so the awk drops them.
  git -C "$CLONE" rev-list --full-history "$CANON_REF" -- claude-md/VENDED.tsv 2>/dev/null \
    | awk '{ print $1 ":claude-md/VENDED.tsv" }' \
    | git -C "$CLONE" cat-file --batch 2>/dev/null \
    | tr -d '\r' \
    | awk -F'\t' 'NF>=3 && $1 !~ /^#/ { print $1 "\t" $2 "\t" $3 }' \
    | sort -u > "$HIST"
  # AN EMPTY HISTORY IS NOT A HISTORY. Without this, the failure above is
  # indistinguishable from "canon never published anything before now".
  if [ ! -s "$HIST" ]; then
    echo "check-vend-freshness: WARNING — could not read VENDED.tsv history from $CLONE." >&2
    echo "  Direction was NOT determined, so STALE and HARDENED are indistinguishable below." >&2
    HAVE_HISTORY=0
  fi
fi

DEV="$ROOT/.claude/vend-deviations.tsv"
ROWS="$TMPD/rows.tsv"
: > "$ROWS"
current=0; behind=0; missing=0; dec=0; undec=0; unknown=0; malformed=0; rows_seen=0; behind_vend=0

while IFS= read -r line || [ -n "$line" ]; do
  case "$line" in ''|'#'*) continue ;; esac
  # `cut -s` — WITHOUT IT, A LINE CONTAINING NO TAB IS RETURNED UNCHANGED FOR
  # EVERY FIELD. So a single-field junk line set path=version=hash=<the whole
  # line>, all three were non-empty, the malformed check passed, and a row that
  # declared nothing was compared as though it declared an artifact. -s drops
  # tabless lines instead, which the malformed counter then catches.
  path=$(printf '%s' "$line" | cut -s -f1)
  version=$(printf '%s' "$line" | cut -s -f2)
  hash=$(printf '%s' "$line" | cut -s -f3)
  # A MALFORMED ROW IS NOT A ROW THAT PASSED. `continue` here silently removed an
  # artifact from the comparison and still exited 0 — an artifact that vanished
  # from the manifest would have read as "nothing to report", which is the exact
  # false-green this checker exists to refuse. Count it and fail instead.
  if [ -z "$path" ] || [ -z "$hash" ]; then
    malformed=$((malformed+1))
    printf 'MALFORMED-ROW	%s	-	manifest row is missing a path or a hash — NOT compared
' "${path:-<no path>}" >> "$ROWS"
    continue
  fi

  rows_seen=$((rows_seen+1))
  target="$ROOT/$path"
  if [ ! -f "$target" ]; then
    # A DELETION CAN BE DELIBERATE, AND THE DECLARATION SAYS SO. This check ran
    # BEFORE the deviation file was consulted, so a fork that intentionally dropped
    # a vended artifact and declared it was still told to restore it — the blind
    # copy-list hazard (#192) arriving through the one path the declaration was
    # supposed to cover.
    if [ -f "$DEV" ] && awk -F'	' -v p="$path" 'NF>=2 && $1==p { found=1 } END { exit !found }' "$DEV" 2>/dev/null; then
      why_del="$(awk -F'	' -v p="$path" 'NF>=2 && $1==p { print $2 " " $3; exit }' "$DEV" 2>/dev/null)"
      # A DECLARATION IS ABOUT CONTENT, NOT ABOUT EXISTENCE, AND THE #353 SHAPE
      # CANNOT SAY OTHERWISE. The previous cut read ANY deviation row as "this
      # deletion was deliberate", so a fork that declared a file because it had
      # HARDENED it, and then lost that file, was told nothing: missing=0, exit 0.
      # The declaration suppressed the deletion it never spoke about.
      #
      # So the absence is still reported and still counts as MISSING — the
      # declaration is attached as context, because the operator may well have
      # meant it, and this checker does not get to decide that from a row with no
      # field for it. Stating both facts is the honest answer to a question the
      # format cannot answer.
      missing=$((missing+1))
      printf 'MISSING	%s	%s	not present in this fork — a deviation IS declared for it (%s), but a deviation declares CONTENT, not absence: confirm whether this deletion was intended
' "$path" "$version" "${why_del:-no reason given}" >> "$ROWS"
      continue
    fi
    missing=$((missing+1))
    printf 'MISSING\t%s\t%s\tnot present in this fork\n' "$path" "$version" >> "$ROWS"
    continue
  fi
  actual="$(_sha < "$target")"
  if [ "$actual" = "$hash" ]; then
    current=$((current+1))
    continue
  fi
  # CLASSIFY BEFORE HONOURING THE DECLARATION. The first cut returned on the
  # declaration without ever comparing against history, so a deviation row became
  # a permanent blanket: it hid that path forever, including content that arrived
  # AFTER the declaration was written. A declaration says "I changed this
  # deliberately"; it cannot also mean "never look again".
  #
  # The earlier round's refutation is preserved deliberately: listing a declared
  # path for pull would reintroduce the blind-copy-list hazard (#192). So the
  # declaration still suppresses the PULL RECOMMENDATION — it no longer suppresses
  # the MEASUREMENT.
  declared=""
  if [ -f "$DEV" ] && awk -F'\t' -v p="$path" 'NF>=2 && $1==p { found=1 } END { exit !found }' "$DEV" 2>/dev/null; then
    declared="$(awk -F'\t' -v p="$path" 'NF>=2 && $1==p { print $2 " " $3; exit }' "$DEV" 2>/dev/null)"
    declared="${declared:-no reason given}"
  fi
  was_hist=""
  if [ "$HAVE_HISTORY" = "1" ]; then
    was_hist="$(awk -F'\t' -v p="$path" -v h="$actual" '$1==p && $3==h { print $2; exit }' "$HIST")"
  fi
  if [ -n "$declared" ]; then
    if [ -n "$was_hist" ]; then
      # THE DECLARATION CONTRADICTS THE EVIDENCE. Content matching a hash canon
      # PUBLISHED is not a fork edit — it is staleness wearing a deviation row.
      # That is a finding about the DECLARATION, so it does not exit 0.
      undec=$((undec+1))
      printf 'DECLARED-BUT-STALE\t%s\t%s\tdeclared (%s) yet this content is canon %s — the declaration does not describe this file\n' "$path" "$version" "$declared" "$was_hist" >> "$ROWS"
    else
      dec=$((dec+1))
      printf 'DIVERGED-DECLARED\t%s\t%s\tdeclared: %s\n' "$path" "$version" "$declared" >> "$ROWS"
    fi
    continue
  fi
  if [ "$HAVE_HISTORY" = "1" ]; then
    was="$was_hist"
    if [ -n "$was" ]; then
      behind=$((behind+1))
      printf 'BEHIND\t%s\t%s\tprovably stale: you are on %s, canon is on %s\n' "$path" "$version" "$was" "$version" >> "$ROWS"
      continue
    fi
    if [ "$vend_ahead" = "1" ]; then
      # The clone is behind what this project vended, so "no hash canon ever
      # published" is only "no hash THIS CLONE knows" (#936). Not a fork edit, not
      # staleness: a direction this run could not measure.
      unknown=$((unknown+1)); behind_vend=$((behind_vend+1))
      printf 'DIFFERS-CLONE-BEHIND-VEND\t%s\t%s\tdirection NOT determined: the canon clone does not hold the commit this project was vended from\n' "$path" "$version" >> "$ROWS"
      continue
    fi
    undec=$((undec+1))
    printf 'DIVERGED-UNDECLARED\t%s\t%s\tmatches NO hash canon ever published — do not overwrite blind\n' "$path" "$version" >> "$ROWS"
  else
    unknown=$((unknown+1))
    printf 'DIFFERS-UNKNOWN-DIRECTION\t%s\t%s\tstale-vs-hardened was NOT determined (no clone)\n' "$path" "$version" >> "$ROWS"
  fi
done < "$CANON_TSV"

if [ "$JSON" = "1" ]; then
  printf '{"source":"%s","history":%s,"current":%d,"behind":%d,"missing":%d,"divergedDeclared":%d,"divergedUndeclared":%d,"unknownDirection":%d,"malformed":%d}\n' \
    "$SRC" "$([ "$HAVE_HISTORY" = "1" ] && echo true || echo false)" \
    "$current" "$behind" "$missing" "$dec" "$undec" "$unknown" "$malformed"
else
  if [ "$HAVE_HISTORY" = "1" ]; then hnote="yes"; else hnote="NO — direction undetermined for any differing file"; fi
  echo "check-vend-freshness: canon manifest from $SRC (history: $hnote)"
  if [ -s "$ROWS" ]; then
    awk -F'\t' '{ printf "  %-26s %-44s %s\n", $1, $2, $4 }' "$ROWS"
  fi
  echo "  ---"
  echo "  current=$current behind=$behind missing=$missing diverged-declared=$dec diverged-undeclared=$undec unknown-direction=$unknown malformed=$malformed"
  if [ "$behind" -gt 0 ] || [ "$missing" -gt 0 ]; then
    echo "  -> PULL the BEHIND/MISSING rows. A BEHIND row matches a hash canon published earlier, so it is provably stale." >&2
  fi
  if [ "$undec" -gt 0 ]; then
    echo "  -> STOP on DIVERGED-UNDECLARED. A whole-file vend there reverts fork hardening silently (#192/#353)." >&2
    echo "     Diff, never copy. Then declare it in .claude/vend-deviations.tsv so it stops reading as staleness." >&2
  fi
  if [ "$behind_vend" -gt 0 ]; then
    echo "  -> $behind_vend row(s) could not be given a direction because the canon clone is BEHIND the commit this project vended." >&2
    echo "     They are NOT known to be fork edits. Fetch the clone (git -C \"\$CODEX_LOCAL_CLONE\" fetch origin) and re-run BEFORE acting on any of them." >&2
  fi
  if [ "$unknown" -gt "$behind_vend" ]; then
    echo "  -> Direction was NOT measured for those rows. Set CODEX_LOCAL_CLONE and re-run BEFORE pulling anything." >&2
  fi
fi

if [ "$rows_seen" -eq 0 ]; then
  echo "  -> NO ARTIFACT ROWS WERE COMPARED. The manifest parsed but declared nothing, so" >&2
  echo "     every counter above is zero because nothing RAN, not because everything is" >&2
  echo "     current. An absence of rows is an absence of evidence (OBS-128)." >&2
fi
if [ "$malformed" -gt 0 ]; then
  echo "  -> A manifest row was MALFORMED and therefore NOT COMPARED. That artifact has no result," >&2
  echo "     which is not the same as having a clean one. Fix the manifest and re-run." >&2
fi
if [ "$undec" -gt 0 ]; then exit 2; fi
if [ "$malformed" -gt 0 ] || [ "$rows_seen" -eq 0 ]; then exit 4; fi
# A DECLARATION IS ONLY MEANINGFUL AGAINST HISTORY. Without it, DECLARED-BUT-STALE
# cannot be distinguished from DIVERGED-DECLARED — so `dec` rows were accepted on
# the operator's word alone and the run still exited 0. That is the declaration
# suppressing the measurement again, one level further out.
if [ "$dec" -gt 0 ] && [ "$HAVE_HISTORY" != "1" ]; then
  echo "  -> $dec declared deviation(s) were accepted WITHOUT history, so none was checked against" >&2
  echo "     what canon actually published. A declaration that cannot be tested is a claim, not a result." >&2
  exit 1
fi
# A result measured against a stale clone is not a clean result, whatever it says.
if [ "$stale_clone" -gt 0 ]; then
  echo "  -> The canon clone was STALE, so nothing above was compared against canon as it is now." >&2
  exit 1
fi
if [ "$behind" -gt 0 ] || [ "$missing" -gt 0 ] || [ "$unknown" -gt 0 ]; then exit 1; fi
exit 0
