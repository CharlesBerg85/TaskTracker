#!/usr/bin/env bash
# review-chunks.sh — cut ONE review diff into chunks under a size cap, with a
# manifest that proves the chunks cover all of it (#690, LCX 2.0i).
#
# WHY. A fixed-by sweep must review the WHOLE range <A merge>^1..M (codex r1 on
# #672: a path-scoped review lost content moved after #A). Eight LMZ ranges are
# over codex's ~1 MB input cap (#135 -> #333 is 13.9 MB), so no canon path could
# review them, and `@declare solo-dev` stayed refused on LMZ. This script does
# not narrow the range. It cuts the range's diff into consecutive pieces, and
# says exactly which lines of which file each piece holds, so a reader can check
# that nothing was skipped and nothing was counted twice.
#
# THE MODEL. W is the range's whole diff, built ONCE with fixed flags (below).
# Its lines are 1..T. A chunk is a run of consecutive lines of W, so the chunks
# TILE 1..T: chunk 1 starts at line 1, each next chunk starts one line after the
# last one ended, and the last ends at T. Concatenated in order, the chunks ARE
# W, byte for byte, and this script checks that (the sha of the concatenation
# is W's sha) before it prints a manifest. A file's section of W (from its
# `diff --git` header to the line before the next header) goes into one chunk
# whole when it fits; a section bigger than the cap is split at line boundaries
# and the manifest shows it in several chunks, each holding different lines.
#
# 1.1 (#757, the Referrals 2026-12-23 field report): W IS UTF-8 TEXT, ALWAYS.
# Codex refuses a prompt that is not valid UTF-8, and --text (which must stay:
# see the flags below) prints a real binary's raw bytes, so no PR that changed a
# picture could get a verdict. W is now git's --text diff put through ONE filter:
#   · A file section whose diff holds a NUL byte or a byte sequence that is not
#     valid UTF-8 is NOT TEXT. Its hunks are replaced by one line,
#       Binary files a/<path> and b/<path> differ (blobs <old>..<new>; ...)
#     under its `diff --git`, mode and `index` lines. It counts toward the cap
#     by that line, not by its bytes.
#   · The decision reads the CONTENT git printed, nothing else: no attribute
#     (--text is still on, so `*.sql -diff`, `binary`, a textconv or an external
#     driver change nothing), no file name, no config. Every other section is
#     printed byte for byte as before.
#   · FAIL CLOSED: a section that is not text is only ever skipped when its
#     path also has a picture, font, audio, video or PDF extension (BINEXT).
#     Anywhere else (`auth.ts` with a NUL planted in a comment, a UTF-16 .sql,
#     a Latin-1 source file) the range is REFUSED, exit 5, naming the path: a
#     name alone never hides a file, and content alone never hides source.
# `diff <range>` prints W: codex-review.js feeds codex from it, and takes its
# byte count for the cap, so the bytes sized are the bytes reviewed.
#
# Usage:
#   review-chunks.sh plan <range> <cap-bytes>
#   review-chunks.sh emit <range> <cap-bytes> <k> <out-file>
#   review-chunks.sh diff <range>
# <range> is pinned to whole commit ids: <sha>^1..<sha>, <sha>..<sha> or
# <sha>...<sha> (40 or 64 lowercase hex). A branch name could move between two
# lanes' runs of this script, and two runs must cut the same W.
#
# plan prints the manifest (TSV, one record per line):
#   manifest  1
#   range     <range>
#   cap       <cap>
#   whole     <lines T>  <bytes>  <sha256>
#   path      <i>  <first line>  <last line>  <name>     one per file, in W's order
#   chunk     <k>  <first line>  <last line>  <bytes>  <sha256>
#   end       <paths>  <chunks>
# emit re-plans (the cut is deterministic), writes chunk <k> to <out-file>, and
# prints that chunk's `chunk` record and the `whole` record, so the caller can
# check both against the manifest it was given.
#
# Exit: 0 ok · 2 usage · 3 git failed, empty diff, or an internal check failed
# (byte counts or the concatenation sha disagree) · 4 the range cannot be
# chunked: a single LINE over the cap, or a path name this manifest cannot carry
# (a control character, or a name git quotes in the diff header) · 5 a file
# whose diff is not UTF-8 text sits at a path that is not a known binary type
# (1.1). Every non-zero exit prints no manifest and no diff: the caller has
# nothing to review and must not pass.
set -u
export LC_ALL=C

die() { echo "review-chunks: $2" >&2; exit "$1"; }

# THE DIFF FLAGS. Every one of them is load-bearing, and codex-review.js builds
# the independent byte count from the SAME list (CX_GIT_DIFF_FLAGS, which is
# #689's DIFF_HARD plus the last three below; a review-chunks.test.sh case
# compares the two, so they cannot drift):
#   --text --no-textconv --no-ext-diff  no attribute or driver turns content into
#                                       "Binary files differ" or rewrites it (#689)
#   --ignore-submodules=none --submodule=short  a gitlink change is shown, whatever
#                                       diff.ignoreSubmodules says
#   --no-renames                        a rename is a delete AND an add, so both
#                                       paths are listed and both contents reviewed
#   --no-color --no-relative --src-prefix=a/ --dst-prefix=b/
#                                       no escapes, no cwd-relative narrowing, and
#                                       the header shape this script parses
HARD=(--text --no-renames --no-color --no-textconv --no-ext-diff --ignore-submodules=none --submodule=short --no-relative --src-prefix=a/ --dst-prefix=b/)

sha_of() {
  local s
  if command -v sha256sum >/dev/null 2>&1; then s=$(sha256sum "$1" | cut -d' ' -f1)
  elif command -v shasum >/dev/null 2>&1; then s=$(shasum -a 256 "$1" | cut -d' ' -f1)
  fi
  # No hash tool, or one that printed something else: refuse loudly, never a
  # manifest with an empty sha (codex r2 advisory on 2.0i).
  [[ ${s:-} =~ ^[0-9a-f]{64}$ ]] || die 3 "no working sha256sum or shasum -a 256"
  printf '%s\n' "$s"
}

mode="${1:-}"
case $mode in
  plan) [ $# -eq 3 ] || die 2 "usage: plan <range> <cap-bytes>" ;;
  emit) [ $# -eq 5 ] || die 2 "usage: emit <range> <cap-bytes> <k> <out-file>" ;;
  diff) [ $# -eq 2 ] || die 2 "usage: diff <range>" ;;
  *) die 2 "usage: review-chunks.sh plan|emit|diff ..." ;;
esac
# diff has no cap of its own: the whole of W is one piece, and every check a
# plan makes on W (names, sections, byte and line counts) is made on it too.
RANGE=$2 CAP=${3:-999999999}
H='[0-9a-f]{40}([0-9a-f]{24})?'
[[ $RANGE =~ ^$H(\^1)?\.\.\.?$H$ ]] || die 2 "range must be <sha>[^1]..<sha> or <sha>...<sha> with whole lowercase ids, got '$RANGE'"
[[ $CAP =~ ^[1-9][0-9]{0,8}$ ]] || die 2 "cap must be a positive integer, got '$CAP'"
if [ "$mode" = emit ]; then
  K=$4 OUT=$5
  [[ $K =~ ^[1-9][0-9]{0,5}$ ]] || die 2 "k must be a positive integer, got '$K'"
  [ -n "$OUT" ] || die 2 "out-file is empty"
fi

TOP=$(git rev-parse --show-toplevel 2>/dev/null) || die 3 "not in a git work tree"
cd "$TOP" || die 3 "cannot cd to $TOP"
T=$(mktemp -d 2>/dev/null) && [ -n "$T" ] && [ -d "$T" ] || die 3 "mktemp failed"
trap 'rm -rf "$T"' EXIT

W="$T/w" N="$T/n" RAW="$T/raw" Z="$T/z"
git -c core.quotepath=false diff "${HARD[@]}" "$RANGE" > "$RAW" || die 3 "git diff $RANGE failed"
[ -s "$RAW" ] || die 3 "the diff of $RANGE is empty"

# THE TEXT FILTER (1.1, #757): RAW -> W. See the 1.1 note at the top.
# A NUL cannot ride an awk line in every awk, so RAW's NULs become \001 first; a
# section holding either byte is not text, and a section that is text holds
# neither, so its lines are printed exactly as git wrote them.
# nontext(): a NUL (now \001), or a byte >= 0x80 left over once every well-formed
# UTF-8 sequence is replaced by a plain letter (RFC 3629's table: no overlong
# form, no surrogate, nothing past U+10FFFF). Replaced, not deleted: deleting
# one could join its neighbours into a sequence that was never there.
# A content line always starts with ' ', '+', '-' or '\', so a line that starts
# `diff --git ` or `@@` is git's own. The header's path is checked against git's
# name list by the cut below, which refuses a header it cannot match (exit 4)
# before any refusal here is reported.
BINEXT='png|jpg|jpeg|gif|webp|avif|bmp|ico|icns|tif|tiff|heic|pdf|woff|woff2|ttf|otf|eot|mp3|mp4|m4a|mov|webm|wav|ogg'
tr '\000' '\001' < "$RAW" > "$Z" || die 3 "tr failed"
awk -v BINMODE=3 -v binext="$BINEXT" -v E="$T/nottext" '
  function nontext(s) {
    if (s !~ /[\001\200-\377]/) return 0
    if (index(s, "\001")) return 1
    gsub(/[\302-\337][\200-\277]/, "X", s)
    gsub(/\340[\240-\277][\200-\277]/, "X", s)
    gsub(/[\341-\354\356\357][\200-\277][\200-\277]/, "X", s)
    gsub(/\355[\200-\237][\200-\277]/, "X", s)
    gsub(/\360[\220-\277][\200-\277][\200-\277]/, "X", s)
    gsub(/[\361-\363][\200-\277][\200-\277][\200-\277]/, "X", s)
    gsub(/\364[\200-\217][\200-\277][\200-\277]/, "X", s)
    return s ~ /[\200-\377]/
  }
  FNR == 1 { f++ }
  f == 1 {
    if (substr($0, 1, 11) == "diff --git ") { p++; hdr[p] = $0 }
    if (!nt[p] && nontext($0)) nt[p] = 1
    next
  }
  FNR == 1 {
    for (i = 1; i <= p; i++) if (nt[i] && (nontext(hdr[i]) || tolower(hdr[i]) !~ ("\\.(" binext ")$"))) print hdr[i] > E
  }
  {
    if (substr($0, 1, 11) == "diff --git ") {
      q++; shown = 0; idx = "?"
      n = substr($0, 14, (length($0) - 16) / 2)
      src = "a/" n; dst = "b/" n
      print; next
    }
    if (!nt[q]) { print; next }
    if (shown) next
    if (substr($0, 1, 2) == "@@") {
      print "Binary files " src " and " dst " differ (blobs " idx "; this content is not UTF-8 text, so it is not shown and was NOT reviewed)"
      shown = 1; next
    }
    if (substr($0, 1, 6) == "index ") { split($0, a, " "); idx = a[2] }
    if (substr($0, 1, 13) == "new file mode") src = "/dev/null"
    if (substr($0, 1, 17) == "deleted file mode") dst = "/dev/null"
    if (substr($0, 1, 4) == "--- " || substr($0, 1, 4) == "+++ ") next
    print
  }
' "$Z" "$Z" > "$W" || die 3 "the text filter failed"
[ -s "$W" ] || die 3 "the diff of $RANGE is empty"
git -c core.quotepath=false diff --name-only -z --no-renames --no-ext-diff --no-relative --ignore-submodules=none "$RANGE" > "$N" \
  || die 3 "git diff --name-only $RANGE failed"

# Names: NUL-separated from git. One that holds a newline, a tab or any other
# control character cannot ride a TSV line, so the range is refused, not mangled.
NN=$(tr -cd '\000' < "$N" | wc -c | tr -d ' ')
tr '\000' '\n' < "$N" > "$T/names"
[ "$(wc -l < "$T/names" | tr -d ' ')" = "$NN" ] || die 4 "a path name holds a newline"
if grep -q '[[:cntrl:]]' "$T/names"; then die 4 "a path name holds a control character"; fi
[ "$NN" -gt 0 ] || die 3 "no changed paths in $RANGE"

# One awk over (names, W, W). Pass 1 (W) sizes each file's section; pass 2 (W)
# cuts the chunks. A section header must read exactly `diff --git a/<n> b/<n>`
# for the next name in order: git quotes a name holding `"` or a backslash, and
# a header that does not match its name is a section this manifest would label
# wrong, so it is refused (exit 4).
# BINMODE=3: Git for Windows' gawk reads files in TEXT mode and drops the CR of
# every CRLF, so a CRLF line measured one byte short (measured, gawk 5.4:
# `a\r\nb\n` counted 4 bytes, 5 with BINMODE=3). Other awks ignore the variable.
# Whatever an awk does, the byte and line counts are checked against wc below
# and a disagreement refuses the range (exit 3), never cuts by a wrong size.
awk -v BINMODE=3 -v cap="$CAP" -v NN="$NN" '
  FNR == 1 { f++ }
  f == 1 { name[++nn] = $0; next }
  f == 2 {
    if (substr($0, 1, 11) == "diff --git ") {
      p++
      if (p > nn || $0 != "diff --git a/" name[p] " b/" name[p]) { print "BADHEADER\t" p; bad = 1; exit }
      start[p] = FNR
    } else if (FNR == 1) { print "NOHEADER"; bad = 1; exit }
    sec[p] += length($0) + 1
    T = FNR
    next
  }
  f == 3 {
    L = length($0) + 1
    if (L > cap) { print "LINEOVER\t" FNR "\t" L; bad = 1; exit }
    if (FNR == start[q + 1]) {
      q++
      if (cb > 0 && cb + sec[q] > cap) close_chunk(FNR - 1)
    }
    if (cb > 0 && cb + L > cap) close_chunk(FNR - 1)
    if (cb == 0) cs = FNR
    cb += L; bytes += L
    next
  }
  function close_chunk(e) { k++; cS[k] = cs; cE[k] = e; cB[k] = cb; cb = 0 }
  END {
    if (bad) exit 4
    if (p != NN) { print "COUNT\t" p "\t" NN; exit 4 }
    if (cb > 0) close_chunk(T)
    print "W\t" T "\t" bytes
    for (i = 1; i <= p; i++) print "P\t" i "\t" start[i] "\t" (i < p ? start[i + 1] - 1 : T) "\t" name[i]
    for (i = 1; i <= k; i++) print "C\t" i "\t" cS[i] "\t" cE[i] "\t" cB[i]
  }
' "$T/names" "$W" "$W" > "$T/cut"
rc=$?
if [ $rc -ne 0 ] || grep -qE '^(BADHEADER|NOHEADER|LINEOVER|COUNT)' "$T/cut"; then
  case $(head -1 "$T/cut") in
    LINEOVER*) die 4 "one line of the diff is over the cap ($(head -1 "$T/cut" | cut -f2-))" ;;
    BADHEADER*|NOHEADER*) die 4 "a diff header does not name its path plainly (a quoted name?): section $(head -1 "$T/cut" | cut -f2)" ;;
    COUNT*) die 4 "the diff has $(head -1 "$T/cut" | cut -f2) sections for $NN names" ;;
  esac
  die 3 "the cut failed (awk exit $rc)"
fi
# 1.1: every header now matches its name, so the filter's refusals name real paths.
if [ -s "$T/nottext" ]; then
  die 5 "not UTF-8 text (a NUL byte or an invalid byte sequence) at a path that is not a picture, font, audio, video or PDF type, so its content would go unreviewed: $(sed 's/^diff --git a\/.* b\//b\//' "$T/nottext" | tr '\n' ' '). If it is text, save it as UTF-8 with no NUL byte. If it is a real binary, this review cannot clear the change: the owner decides."
fi

WL=$(awk -F'\t' '$1 == "W" { print $2 }' "$T/cut")
WB=$(awk -F'\t' '$1 == "W" { print $3 }' "$T/cut")
# awk's byte count must agree with the file's: a locale that counted characters,
# or a diff not ending in a newline, would cut by the wrong sizes.
[ "$WB" = "$(wc -c < "$W" | tr -d ' ')" ] || die 3 "byte count disagrees: awk $WB, file $(wc -c < "$W" | tr -d ' ')"
[ "$WL" = "$(wc -l < "$W" | tr -d ' ')" ] || die 3 "line count disagrees: awk $WL, file $(wc -l < "$W" | tr -d ' ')"
WS=$(sha_of "$W") || exit 3   # sha_of dies in a subshell: carry its exit out

# Every chunk extracted, measured and hashed; then the concatenation must be W.
: > "$T/cat"
CHUNKS=''
while IFS=$'\t' read -r tag k s e b; do
  [ "$tag" = C ] || continue
  # tail | head, not `sed -n`: Git for Windows' sed also drops the CR of a CRLF
  # (measured: a chunk with two CRLF lines came out two bytes short).
  tail -n +"$s" "$W" | head -n "$((e - s + 1))" > "$T/c$k"
  [ "$(wc -c < "$T/c$k" | tr -d ' ')" = "$b" ] || die 3 "chunk $k measures $(wc -c < "$T/c$k" | tr -d ' ') bytes, planned $b"
  [ "$b" -le "$CAP" ] || die 3 "chunk $k is $b bytes, over the cap $CAP"
  cat "$T/c$k" >> "$T/cat"
  cs=$(sha_of "$T/c$k") || exit 3
  CHUNKS="$CHUNKS$k	$s	$e	$b	$cs
"
done < "$T/cut"
CS=$(sha_of "$T/cat") || exit 3
[ "$CS" = "$WS" ] || die 3 "the chunks do not concatenate to the whole diff"

if [ "$mode" = diff ]; then
  cat "$W" || die 3 "cannot print the diff"
  exit 0
fi

if [ "$mode" = plan ]; then
  printf 'manifest\t1\nrange\t%s\ncap\t%s\nwhole\t%s\t%s\t%s\n' "$RANGE" "$CAP" "$WL" "$WB" "$WS"
  awk -F'\t' '$1 == "P" { print "path\t" $2 "\t" $3 "\t" $4 "\t" $5 }' "$T/cut"
  printf '%s' "$CHUNKS" | awk '{ print "chunk\t" $0 }'
  printf 'end\t%s\t%s\n' "$NN" "$(printf '%s' "$CHUNKS" | grep -c .)"
  exit 0
fi

# emit
[ -f "$T/c$K" ] || die 3 "there is no chunk $K (the plan has $(printf '%s' "$CHUNKS" | grep -c .))"
cp "$T/c$K" "$OUT" || die 3 "cannot write $OUT"
printf 'whole\t%s\t%s\t%s\n' "$WL" "$WB" "$WS"
printf '%s' "$CHUNKS" | awk -F'\t' -v k="$K" '$1 == k { print "chunk\t" $0 }'
