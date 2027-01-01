#!/usr/bin/env bash
# records.sh 1.1 — per-PR record files (#862). One file per PR, so no two queued PRs
# append to the same file.
#
# WHY THIS EXISTS. Every PR's close-out prep used to APPEND to the same few files
# (DECISIONS.md, HANDOFF.md, _observations-log.md, reserved-numbers.md). Once one PR
# merged, every other open PR that touched them was DIRTY: GitHub's merge ignores
# `merge=union` (#770; .gitattributes drivers run only in a local git), so the merge
# queue ejected it and it needed a local merge, a new freeze and a new review round.
# Liquid Referrals, 2026-12-15: Harry's #371 lost three cycles, one each to #365,
# #369 and #372. A PR now writes each record as a NEW file:
#
#   docs/orchestration/records/<kind>/<branch-slug>.md   kind = decisions | handoff | observations | index
#   docs/orchestration/records/reserved/<NUMBER>.md      one file per reserved number
#
# INDEX ROWS (1.1, liquid-referrals 2026-12-20). docs/README.md is the doc tree's
# index, and every PR that added a doc appended its row to the same table, so two
# queued PRs conflicted there as they did on DECISIONS.md. A PR now writes its new
# rows to records/index/<branch-slug>.md (the same table columns, rows only), and
# `cat index` is the whole index: docs/README.md's table, then every PR's rows.
# docs/README.md is NOT frozen (it holds the folder map too, which still changes),
# so nothing refuses a row appended there: it only costs that PR a conflict.
#
# A record is a REGULAR FILE (1.1): a symlink under records/ is skipped by every
# reader, in the tree and at a commit, so a link cannot pull another file's bytes
# (or one outside the repository) into the rollup.
#
# The slug is the branch name lowercased with anything outside [a-z0-9._-] turned into
# '-' (close-out.js closeoutSlug and closeout-inputs.sh slugify, the same rule), because
# the PR number does not exist yet at prep time. Two PRs that reserve the same number
# both add the same path with different bytes (each names its branch), so they still
# conflict add/add — a REAL collision, and it should stop the second PR.
#
# The old shared files are FROZEN HISTORY: each carries the line
#   <!-- lettuce:frozen-history #862 -->
# and `frozen-check` refuses any change to a file whose base copy carries it. Readers
# read the frozen file plus the records folder: `cat <kind>` prints both, in order.
#
# Usage:
#   records.sh path <kind> <branch>              the record path for a branch (or a number, for reserved)
#   records.sh cat <kind> [--rev <rev>] [--root <dir>]
#       the frozen file (if any), then every record of that kind, ordered by the first
#       YYYY-MM-DD in each file (then by name). --rev reads a commit instead of the tree.
#   records.sh list <kind> [--rev <rev>] [--root <dir>]   the record paths `cat` would read, one per line
#   records.sh reserve <NUMBER> [note…]          create records/reserved/<NUMBER>.md (refuses if it exists)
#   records.sh frozen-check <base> [<head>]      exit 1 when <head> (default HEAD) changes a frozen file
#                                                exit 3 when a candidate cannot be read (never a pass)
#   records.sh --version
#
# Exit codes: 0 ok · 1 frozen-check found a change to frozen history, or reserve found
# the number taken · 2 usage · 3 git failed (fails CLOSED: a check that could not read
# the diff is not a pass).
set -u
# #909: no git read in this process honours a replacement ref (refs/replace/,
# `git replace --graft`), a grafts file, or an inherited GIT_REPLACE_REF_BASE or
# GIT_GRAFT_FILE. Each rewrites the LOCAL object graph, so a substituted tree or a
# rewired parent could change what this script decides about a commit (the guard
# admin-merge-gate.sh 1.32 carries, #868). Exported, so every child git inherits it.
unset GIT_REPLACE_REF_BASE
export GIT_NO_REPLACE_OBJECTS=1 GIT_GRAFT_FILE=/nonexistent/lettuce-no-grafts
RECORDS_VERSION="1.1"
FROZEN_MARK='<!-- lettuce:frozen-history #862 -->'
REC_DIR="docs/orchestration/records"

usage() { sed -n '27,39p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

legacy_paths() {   # legacy_paths <kind> -> the frozen files of that kind, repo-relative
  case "$1" in
    decisions)    echo "docs/orchestration/DECISIONS.md" ;;
    handoff)      echo "docs/orchestration/HANDOFF.md" ;;
    observations) echo "docs/orchestration/_observations-log.md" ;;
    reserved)     echo "reserved-numbers.md"; echo "docs/orchestration/reserved-numbers.md" ;;
    index)        echo "docs/README.md" ;;
    *) return 1 ;;
  esac
}
kind_ok() { case "$1" in decisions|handoff|observations|reserved|index) return 0 ;; esac; return 1; }
slugify() { printf '%s' "$1" | tr 'A-Z' 'a-z' | sed 's/[^a-z0-9._-]/-/g'; }

# A reserved number is a path component: [A-Za-z0-9._-] only, never . or .. or a leading -.
number_ok() { case "$1" in ''|.|..|-*|*[!A-Za-z0-9._-]*) return 1 ;; esac; return 0; }

ROOT=""
root() { [ -n "$ROOT" ] || ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || ROOT="."; printf '%s' "$ROOT"; }

# list_records <kind> <rev|""> -> record paths (repo-relative), unordered
list_records() {
  local kind="$1" rev="$2"
  if [ -n "$rev" ]; then
    # Regular blobs only (100644/100755): a symlink (120000) is not a record.
    git -C "$(root)" -c core.quotepath=false ls-tree -r --full-tree "$rev" -- "$REC_DIR/$kind/" 2>/dev/null \
      | awk -F'\t' '$1 ~ /^100(644|755) blob / { print $2 }' | grep -E '\.md$' | grep -v '/README\.md$'
  else
    local d; d="$(root)/$REC_DIR/$kind"
    [ -d "$d" ] || return 0
    local f; for f in "$d"/*.md; do [ -f "$f" ] && [ ! -L "$f" ] || continue; case "$f" in */README.md) continue ;; esac; printf '%s\n' "$REC_DIR/$kind/${f##*/}"; done
  fi
}
read_path() {   # read_path <rev|""> <path> -> bytes on stdout; 1 when absent
  # #908: Git Bash rewrites a `<rev>:<path>` argument that looks like a path list, and
  # the read fails; MSYS2_ARG_CONV_EXCL keeps it verbatim (admin-merge-gate t_show).
  if [ -n "$1" ]; then MSYS2_ARG_CONV_EXCL="$1:" git -C "$(root)" cat-file -e "$1:$2" 2>/dev/null || return 1; MSYS2_ARG_CONV_EXCL="$1:" git -C "$(root)" show "$1:$2"
  else [ -f "$(root)/$2" ] && [ ! -L "$(root)/$2" ] || return 1; cat "$(root)/$2"; fi
}
# ordered <kind> <rev> -> record paths, by the first YYYY-MM-DD in each file, then by name
ordered() {
  local kind="$1" rev="$2" p d
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    d=$(read_path "$rev" "$p" | grep -oE '[0-9]{4}-[0-9]{2}-[0-9]{2}' | head -n 1)
    printf '%s\t%s\n' "${d:-0000-00-00}" "$p"
  done < <(list_records "$kind" "$rev") | LC_ALL=C sort -t "$(printf '\t')" -k1,1 -k2,2 | cut -f2-
}

cmd="${1:-}"; [ $# -gt 0 ] && shift
case "$cmd" in
  --version) echo "records.sh $RECORDS_VERSION"; exit 0 ;;
  path)
    [ $# -eq 2 ] && kind_ok "$1" || usage
    if [ "$1" = reserved ]; then number_ok "$2" || { echo "records.sh: '$2' is not a valid reserved number ([A-Za-z0-9._-])" >&2; exit 2; }; echo "$REC_DIR/reserved/$2.md"
    else s=$(slugify "$2"); [ -n "$s" ] || usage; echo "$REC_DIR/$1/$s.md"; fi
    exit 0 ;;
  cat|list)
    kind="${1:-}"; kind_ok "$kind" || usage; shift
    rev=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --rev) rev="${2:-}"; [ -n "$rev" ] || usage; shift 2 ;;
        --root) ROOT="${2:-}"; [ -n "$ROOT" ] || usage; shift 2 ;;
        *) usage ;;
      esac
    done
    if [ -n "$rev" ] && ! git -C "$(root)" rev-parse -q --verify "$rev^{commit}" >/dev/null 2>&1; then
      echo "records.sh: $rev is not a commit" >&2; exit 3
    fi
    if [ "$cmd" = list ]; then ordered "$kind" "$rev"; exit 0; fi
    first=1
    while IFS= read -r lp; do
      if out=$(read_path "$rev" "$lp"); then [ $first = 1 ] || printf '\n'; printf '%s\n' "$out"; first=0; fi
    done < <(legacy_paths "$kind")
    while IFS= read -r p; do
      [ -n "$p" ] || continue
      [ $first = 1 ] || printf '\n'; read_path "$rev" "$p"; first=0
    done < <(ordered "$kind" "$rev")
    exit 0 ;;
  reserve)
    [ $# -ge 1 ] || usage
    n="$1"; shift
    number_ok "$n" || { echo "records.sh: '$n' is not a valid reserved number ([A-Za-z0-9._-], not . or .., no leading -)" >&2; exit 2; }
    # A number the FROZEN history already reserves is taken too (codex cxr-ed4ff33b): the
    # per-number file does not exist for it, so noclobber alone would hand it out again
    # and the two would merge clean. A whole-token match: 42 does not take 420 or 4.2.
    nre=$(printf '%s' "$n" | sed 's/\./\\./g')
    while IFS= read -r lp; do
      lf="$(root)/$lp"; [ -f "$lf" ] || continue
      if grep -Eq "(^|[^A-Za-z0-9._-])${nre}([^A-Za-z0-9._-]|\$)" "$lf"; then
        echo "records.sh: $n is already reserved in the frozen history ($lp). Pick another number." >&2; exit 1
      fi
    done < <(legacy_paths reserved)
    br=$(git -C "$(root)" rev-parse --abbrev-ref HEAD 2>/dev/null) || br="(unknown branch)"
    f="$(root)/$REC_DIR/reserved/$n.md"
    mkdir -p "${f%/*}" || exit 3
    # noclobber: an existing reservation is refused, never overwritten. The branch name
    # in the body makes two branches' files differ, so the same number reserved on two
    # branches conflicts add/add at merge instead of merging clean.
    if ! ( set -C; { printf '# Reserved: %s\n\n**Branch:** %s\n**Reserved:** %s\n' "$n" "$br" "$(date -u +%Y-%m-%d)"
                     [ $# -gt 0 ] && printf '\n%s\n' "$*"; } > "$f" ) 2>/dev/null; then
      echo "records.sh: $n is already reserved ($REC_DIR/reserved/$n.md exists). Pick another number." >&2; exit 1
    fi
    echo "$REC_DIR/reserved/$n.md"; exit 0 ;;
  frozen-check)
    [ $# -ge 1 ] && [ $# -le 2 ] || usage
    base="$1"; head="${2:-HEAD}"
    g() { git -C "$(root)" "$@"; }
    g rev-parse -q --verify "$base^{commit}" >/dev/null 2>&1 || { echo "records.sh frozen-check: base $base is not a commit — UNVERIFIED, not a pass" >&2; exit 3; }
    g rev-parse -q --verify "$head^{commit}" >/dev/null 2>&1 || { echo "records.sh frozen-check: head $head is not a commit — UNVERIFIED, not a pass" >&2; exit 3; }
    mb=$(g merge-base "$base" "$head" 2>/dev/null) || { echo "records.sh frozen-check: no merge base of $base and $head — UNVERIFIED, not a pass" >&2; exit 3; }
    tmp=$(mktemp 2>/dev/null) || tmp="${TMPDIR:-/tmp}/records-frozen.$$"
    if ! g -c core.quotepath=false diff -z --no-renames --name-only "$mb" "$head" > "$tmp" 2>/dev/null; then
      rm -f "$tmp"; echo "records.sh frozen-check: git diff $mb $head failed — UNVERIFIED, not a pass" >&2; exit 3
    fi
    bad=""
    # A file is frozen when the merge base's copy OR the base tip's copy carries the
    # marker: a branch cut before the freeze cannot thaw a file the base has frozen.
    # The marker counts only as a WHOLE LINE (a CR before the newline allowed), as
    # the frozen files carry it. A file that merely QUOTES it, CHANGELOG.md's #862
    # entry or VENDED.tsv's note, is not frozen: matching it anywhere refused every
    # PR that touched either file (#867).
    # 1.1 (#862 follow-up 1): "absent" must be an ANSWER, never a read error. `cat-file
    # -e` is 1 for both, so an unreadable candidate read as absent and the check passed
    # (fail open). ls-tree lists nothing for a missing path and errors on a bad read;
    # an error, or a blob that cannot be shown, is exit 3 (UNVERIFIED).
    unread=""
    while IFS= read -r -d '' p; do
      for r in "$mb" "$base"; do
        if ! e=$(g ls-tree --full-tree "$r" -- "$p" 2>/dev/null); then unread="$unread$p@$r"$'\n'; break; fi
        case "$e" in '100644 blob '*|'100755 blob '*) ;; *) continue ;; esac
        if ! body=$(MSYS2_ARG_CONV_EXCL="$r:" g show "$r:$p" 2>/dev/null); then unread="$unread$p@$r"$'\n'; break; fi
        if printf '%s\n' "$body" | tr -d '\r' | grep -qxF -- "$FROZEN_MARK"; then
          bad="$bad$p"$'\n'; break
        fi
      done
    done < "$tmp"
    rm -f "$tmp"
    if [ -n "$unread" ]; then
      { echo "records.sh frozen-check: a candidate could not be read — UNVERIFIED, not a pass:"; printf '%s' "$unread" | sed 's/^/  /'; } >&2
      exit 3
    fi
    if [ -n "$bad" ]; then
      {
        echo "BLOCKED (#862): this branch changes frozen record history:"
        printf '%s' "$bad" | sed 's/^/  /'
        echo "These files are read-only. Write a NEW record file instead:"
        echo "  docs/orchestration/records/<decisions|handoff|observations|index>/<branch-slug>.md"
        echo "  (bash .claude/hooks/records.sh path <kind> <branch>), or for a number:"
        echo "  bash .claude/hooks/records.sh reserve <NUMBER> [note]"
        echo "Revert the change to the frozen file(s): git checkout $mb -- <file>"
      } >&2
      exit 1
    fi
    exit 0 ;;
  *) usage ;;
esac
