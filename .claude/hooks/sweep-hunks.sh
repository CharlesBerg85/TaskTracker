#!/usr/bin/env bash
# sweep-hunks.sh — #A's own diff hunks, and how each own commit's coordinates
# map forward to M, for a fixed-by sweep's attribution (#721, LCX 2.0v).
#
# NOT A HOOK. codex-review.js 2.2's HUNKS lane runs it (like review-chunks.sh)
# and the executor's pure code (parseSweepHunks, ownRangesAtM, isOwnHunk) reads
# what it prints. It decides nothing itself.
#
# WHY HUNKS, NOT BLAME. #696 attributed a finding by `git blame` at M. Blame
# sees only the lines that still exist at M, and a deletion leaves none: if #A
# deleted a check, the line the finding is reported on (the one the deletion
# exposed) was written by an older commit, and three review rounds each found a
# variant of that hole. A diff hunk records the deletion's POSITION as well as
# the lines added, so #A's own change set is read from #A's own diffs instead.
#
# Usage: sweep-hunks.sh [--count] <M> <C>...
#   M and every C are WHOLE commit ids (40 or 64 lowercase hex); anything else
#   is refused. Each C is one of #A's (or the named fix's) own commits.
#
# For each C it prints, in order:
#   commit<TAB><C>
#   own<TAB><header line>   the hunk headers of `git diff C^1 C` (--no-renames):
#                           C's own change, in C's coordinates
#   map<TAB><header line>   the hunk headers of `git diff -M C M`, limited to the
#                           paths C touched plus the new name of any of them that
#                           git reports RENAMED between C and M: how a line of C
#                           moved by the time of M. Renames only: there is no -C,
#                           so a copy, or code moved into another file, is not
#                           followed (a residual in patterns/ludicrous-mode.md)
#   end<TAB><C>
# and finally `done<TAB><number of commits>`.
#
# --count (the independent count, #721 r1): the SAME two diffs, same flags and
# pathspec, as `--numstat`, summed. Per C one line
#   count<TAB><C><TAB><ownAdds><TAB><ownDels><TAB><mapAdds><TAB><mapDels>
# then `done<TAB><n>`. A second conduit runs it, and the executor checks that
# the hunk headers' counts add up to it: a lane that dropped or shrank a section
# cannot make the totals agree. A binary row (`-`) is refused (exit 3).
#
# A header line is one of: `diff --git ...` (a section starts), `--- <old>`,
# `+++ <new>`, `@@ -<os>,<oc> +<ns>,<nc> @@` (the counts always written out,
# the function-context tail dropped), `deleted file mode ...`,
# `new file mode ...`, `rename from <p>`, `rename to <p>`. No content line is
# printed. Content is told apart from headers by COUNTING each hunk's lines
# (a deleted content line `-- x` prints as `--- x`, so a grep would read it as
# a header); a hunk whose lines do not add up to its counts fails the run.
#
# Exit: 0 ok · 2 usage · 3 git failed (an unknown commit, a root commit, any
# git error) or the diff could not be parsed · 4 a path this output cannot
# carry: a name git had to quote, or one holding a control character. Every
# non-zero exit means the caller has no attribution and must count every
# finding toward #A (fail closed). The output on a non-zero exit is not usable.
#
# No xargs: a fork's gate counts it as an interpreter. THIS FILE IS WRITTEN WITH
# THE FILE TOOL (bash-tool-eats-backslashes).
set -u
export LC_ALL=C

die() { echo "sweep-hunks: $2" >&2; exit "$1"; }

COUNT=0
if [ "${1:-}" = --count ]; then COUNT=1; shift; fi
[ $# -ge 2 ] || die 2 "usage: sweep-hunks.sh [--count] <M> <C>..."
H='^[0-9a-f]{40}([0-9a-f]{24})?$'
M=$1; shift
[[ $M =~ $H ]] || die 2 "M must be a whole lowercase commit id, got '$M'"
SEEN=' '
for C in "$@"; do
  [[ $C =~ $H ]] || die 2 "each commit must be a whole lowercase id, got '$C'"
  case $SEEN in *" $C "*) die 2 "commit $C is named twice" ;; esac
  SEEN="$SEEN$C "
done

TOP=$(git rev-parse --show-toplevel 2>/dev/null) || die 3 "not in a git work tree"
cd "$TOP" || die 3 "cannot cd to $TOP"
T=$(mktemp -d 2>/dev/null) && [ -n "$T" ] && [ -d "$T" ] || die 3 "mktemp failed"
trap 'rm -rf "$T"' EXIT

git rev-parse -q --verify "$M^{commit}" >/dev/null || die 3 "M $M is not a commit here"

# The flags fix the diff's TEXT: no attribute, driver, colour, config prefix,
# cwd narrowing, submodule format or inter-hunk merging can change what the
# headers say. -U0: a hunk is exactly the changed lines.
FLAGS=(-U0 --no-color --no-ext-diff --no-textconv --text --no-relative --src-prefix=a/ --dst-prefix=b/
       --inter-hunk-context=0 --ignore-submodules=none --submodule=short)

# headers <prefix> <diff file> — the header lines of one diff, prefixed. A
# small state machine: `diff --git` opens a section; until its first @@ every
# line is an extended header; inside a hunk the lines are counted against the
# hunk's own counts (oc '-' lines, nc '+' lines, plus any `\ No newline` mark).
# Exit 4 on a quoted path; exit 3 on anything it cannot account for.
headers() {
  awk -v BINMODE=3 -v pfx="$1" '
    function bad(c, m) { print m > "/dev/stderr"; rc = c; exit c }
    function quoted(s) { return substr(s, 1, 1) == "\"" }
    state == "hunk" {
      c = substr($0, 1, 1)
      if (c == "-" && mi > 0) { mi--; if (mi == 0 && pl == 0) state = "body"; next }
      if (c == "+" && pl > 0) { pl--; if (mi == 0 && pl == 0) state = "body"; next }
      if (c == "\\") next
      bad(3, "a hunk ended early at line " NR)
    }
    substr($0, 1, 11) == "diff --git " {
      if (quoted(substr($0, 12))) bad(4, "a quoted path in: " $0)
      print pfx "\t" $0; state = "head"; next
    }
    state == "body" && substr($0, 1, 1) == "\\" { next }
    substr($0, 1, 3) == "@@ " {
      if (state != "head" && state != "body") bad(3, "a hunk outside a file section at line " NR)
      if (!match($0, /^@@ -[0-9]+(,[0-9]+)? \+[0-9]+(,[0-9]+)? @@/)) bad(3, "an unreadable hunk header at line " NR)
      h = substr($0, 4, RLENGTH - 6)
      split(h, sides, " ")
      o = substr(sides[1], 2); n = substr(sides[2], 2)
      if (index(o, ",") == 0) o = o ",1"
      if (index(n, ",") == 0) n = n ",1"
      split(o, oa, ","); split(n, na, ",")
      print pfx "\t@@ -" oa[1] "," oa[2] " +" na[1] "," na[2] " @@"
      mi = oa[2] + 0; pl = na[2] + 0
      state = (mi > 0 || pl > 0) ? "hunk" : "body"
      next
    }
    state == "head" {
      if (substr($0, 1, 4) == "--- " || substr($0, 1, 4) == "+++ ") {
        if (quoted(substr($0, 5))) bad(4, "a quoted path in: " $0)
        print pfx "\t" $0; next
      }
      if (substr($0, 1, 12) == "rename from " || substr($0, 1, 10) == "rename to ") {
        p = substr($0, 1, 12) == "rename from " ? substr($0, 13) : substr($0, 11)
        if (quoted(p)) bad(4, "a quoted path in: " $0)
        print pfx "\t" $0; next
      }
      if (substr($0, 1, 18) == "deleted file mode " || substr($0, 1, 14) == "new file mode ") { print pfx "\t" $0; next }
      # index, similarity, dissimilarity, old/new mode, copy lines: not needed.
      next
    }
    { bad(3, "an unexpected line " NR " outside any hunk") }
    END { if (rc) exit rc; if (state == "hunk") { print "the last hunk is short" > "/dev/stderr"; exit 3 } }
  ' "$2"
}

# numsum <numstat -z file> <prefix> <from> <to> <--no-renames|-M> — the summed
# `adds<TAB>dels` of one --numstat -z answer. A binary row (`-`) is counted from
# that path's own --text patch, its hunk headers summed after headers() has
# checked every content line against them. Exit 3 on anything unreadable.
NFLAGS=(--no-color --no-ext-diff --no-textconv --text --no-relative --src-prefix=a/ --dst-prefix=b/ --ignore-submodules=none --submodule=short)
numsum() {
  local f="$1" pfx="$2" from="$3" to="$4" ren="$5" rec a d p old new pa pd
  local sa=0 sd=0
  exec 3< "$f"
  while IFS= read -r -d '' rec <&3; do
    a=${rec%%$'\t'*}; rec=${rec#*$'\t'}; d=${rec%%$'\t'*}; p=${rec#*$'\t'}
    if [ -z "$p" ]; then
      IFS= read -r -d '' old <&3 || { echo "sweep-hunks: a short numstat rename record" >&2; return 3; }
      IFS= read -r -d '' new <&3 || { echo "sweep-hunks: a short numstat rename record" >&2; return 3; }
      set -- "$old" "$new"
    else
      set -- "$p"
    fi
    if [ "$a" = - ] && [ "$d" = - ]; then
      git --literal-pathspecs -c core.quotepath=false diff "${FLAGS[@]}" "$ren" "$from" "$to" -- "$@" > "$T/bp" || { echo "sweep-hunks: git diff of a binary path failed" >&2; return 3; }
      headers "$pfx" "$T/bp" > "$T/bh" || return $?
      pa=$(awk -F'\t' '$2 ~ /^@@ / { split($2, x, /[ ,+-]+/); a += x[5] } END { print a + 0 }' "$T/bh")
      pd=$(awk -F'\t' '$2 ~ /^@@ / { split($2, x, /[ ,+-]+/); d += x[3] } END { print d + 0 }' "$T/bh")
      a=$pa; d=$pd
    fi
    [[ $a =~ ^[0-9]+$ && $d =~ ^[0-9]+$ ]] || { echo "sweep-hunks: an unreadable numstat row" >&2; return 3; }
    sa=$((sa + a)); sd=$((sd + d))
  done
  exec 3<&-
  printf '%s\t%s\n' "$sa" "$sd"
}

N=0
for C in "$@"; do
  git rev-parse -q --verify "$C^{commit}" >/dev/null || die 3 "$C is not a commit here"
  git rev-parse -q --verify "$C^1^{commit}" >/dev/null || die 3 "$C has no parent: its own change cannot be read"

  # #A's own paths at C (both sides of any rename: --no-renames).
  git -c core.quotepath=false diff -z --name-only --no-renames --no-ext-diff --ignore-submodules=none --no-relative "$C^1" "$C" > "$T/own0" \
    || die 3 "git diff --name-only $C^1 $C failed"
  tr '\000' '\n' < "$T/own0" > "$T/own"
  [ "$(tr -cd '\000' < "$T/own0" | wc -c | tr -d ' ')" = "$(wc -l < "$T/own" | tr -d ' ')" ] || die 4 "a path name of $C holds a newline"
  if grep -q '[[:cntrl:]]' "$T/own"; then die 4 "a path name of $C holds a control character"; fi

  # The new names of own paths that were RENAMED between C and M. -M only, no
  # -C: a copy record (only a config could produce one) is read past, never
  # followed, and code moved into another file is not followed either.
  git -c core.quotepath=false diff -z --name-status -M --no-ext-diff --ignore-submodules=none --no-relative "$C" "$M" > "$T/st0" \
    || die 3 "git diff --name-status $C $M failed"
  cp "$T/own" "$T/spec"
  while IFS= read -r -d '' st; do
    case $st in
      R*)
        IFS= read -r -d '' old || die 3 "a short rename record"
        IFS= read -r -d '' new || die 3 "a short rename record"
        case $new in *[[:cntrl:]]*) die 4 "a renamed path holds a control character" ;; esac
        if grep -Fxq -- "$old" "$T/own"; then printf '%s\n' "$new" >> "$T/spec"; fi ;;
      C*)
        IFS= read -r -d '' _o || die 3 "a short copy record"
        IFS= read -r -d '' _n || die 3 "a short copy record" ;;
      *) IFS= read -r -d '' _p || die 3 "a short status record" ;;
    esac
  done < "$T/st0"

  SPEC=()
  while IFS= read -r p; do [ -n "$p" ] && SPEC+=("$p"); done < "$T/spec"

  if [ "$COUNT" = 1 ]; then
    # The same two diffs as below, as --numstat (same pathspec; NFLAGS is FLAGS
    # without -U0, which would turn the patch back on), summed. numstat prints a
    # binary file as `-` even under --text, while the hunk headers read it as
    # text; such a row is counted from that one path's --text patch instead,
    # every content line checked against its hunk's counts (headers). Any other
    # unreadable row refuses (exit 3).
    git -c core.quotepath=false diff "${NFLAGS[@]}" -z --numstat --no-renames "$C^1" "$C" > "$T/on" || die 3 "git diff --numstat $C^1 $C failed"
    : > "$T/mn"
    if [ ${#SPEC[@]} -gt 0 ]; then
      git --literal-pathspecs -c core.quotepath=false diff "${NFLAGS[@]}" -z --numstat -M "$C" "$M" -- "${SPEC[@]}" > "$T/mn" || die 3 "git diff --numstat -M $C $M failed"
    fi
    OS=$(numsum "$T/on" own "$C^1" "$C" --no-renames) || exit $?
    MS=$(numsum "$T/mn" map "$C" "$M" -M) || exit $?
    printf 'count\t%s\t%s\t%s\n' "$C" "$OS" "$MS"
    N=$((N + 1))
    continue
  fi

  printf 'commit\t%s\n' "$C"
  git -c core.quotepath=false diff "${FLAGS[@]}" --no-renames "$C^1" "$C" > "$T/od" || die 3 "git diff $C^1 $C failed"
  headers own "$T/od" > "$T/oh" || exit $?
  cat "$T/oh"
  if [ ${#SPEC[@]} -gt 0 ]; then
    git --literal-pathspecs -c core.quotepath=false diff "${FLAGS[@]}" -M "$C" "$M" -- "${SPEC[@]}" > "$T/md" || die 3 "git diff -M $C $M failed"
    headers map "$T/md" > "$T/mh" || exit $?
    cat "$T/mh"
  fi
  printf 'end\t%s\n' "$C"
  N=$((N + 1))
done
printf 'done\t%s\n' "$N"
