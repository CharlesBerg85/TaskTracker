#!/usr/bin/env bash
# lib-vend-class.sh 1.3 — is this change a canon VEND, byte for byte? (#806 part 3)
#
# A vend PR (scripts/vend.sh in lettuce-codex) copies canon's files into a project
# unchanged. The same bytes were reviewed in canon, so the vend PR is class `vend`:
# no codex review, and the merge gate accepts it (the design Charles approved on
# 2026-12-10). This file decides that class. It is sourced, never run.
#
#   vend_class <project> <base> <head> <canon-clone> [<extra-paths-file>]
#     <project>      the project's git directory
#     <base>         the commit the change is judged against: the MERGE BASE of
#                    the PR's base branch and its head (what GitHub diffs)
#     <head>         the PR head
#     <canon-clone>  a clone of lettuce-codex ($CODEX_LOCAL_CLONE) whose
#                    refs/remotes/origin/main is canon main. THIS LIB DOES NOT
#                    CHECK THAT, AND CANNOT (1.1, #849): the gate reads this very
#                    file FROM that clone, so a forged clone forges the lib too.
#                    The callers' loader (vend_class_trusted, the
#                    VEND-CLASS-TRUSTED block) proves it BEFORE reading the lib:
#                    origin is Lettuce-Labs/lettuce-codex, and origin/main is
#                    fresh (fetched, or a FETCH_HEAD under 10 minutes old that
#                    records canon's main at that commit). Call vend_class
#                    directly only in tests, never to decide a class.
#     <extra-paths>  optional: one path per line, the changed files as GitHub
#                    lists them (both sides of every rename). Each must qualify
#                    too, so a list git and GitHub disagree on can only fail.
#   Returns 0 ONLY when every check below holds; VEND_CANON_SHA is then the canon
#   commit and VEND_N the number of changed paths. Anything else returns 1 with
#   VEND_WHY saying which check failed. Never an error exit: a caller that cannot
#   classify falls back to the ordinary review, which is the safe direction.
#
# WHAT "CANON-ANCHORED" MEANS. Paths alone never qualify (a project can put any
# bytes at a vended path). The anchor is the head's .claude/vend-record.tsv, whose
# `# canon-sha: <40 hex>` line names the canon commit V this vend came from:
#   - V is in the canon clone and is an ancestor of canon's origin/main. Projects
#     take canon from main only, so a commit on a side branch anchors nothing.
#   - V is canon main's TIP in the clone, not merely on main: an older main commit
#     stays on main even after canon reverted what it shipped (codex fix-only).
#   - THE HEAD IS THE WHOLE VEND, not only its changes (codex fix-only, HIGH): every
#     vended path at V is canon's blob with a true row, every retired path is gone
#     with no row, and CLAUDE.md's block is the template's, except where the base
#     declares a deviation. A partial vend is reviewed.
#   - V is never OLDER than what the base already received: the base record's
#     own canon-sha, and the canon sha of every base row for a changed path, are
#     ancestors of V. An old main commit would otherwise restore an old merge
#     gate as "canon's blob", unreviewed.
#   - Every changed path is one of:
#       a path canon's claude-md/VENDED.tsv lists at V, whose blob id AND mode at
#         the head equal canon's at V (blob ids, never hashes or paths);
#       a path canon's claude-md/RETIRED.tsv lists at V, deleted at the head;
#       CLAUDE.md, where only the text between the canon:begin/end markers
#         changed, and that text is the template's block at V;
#       .prettierignore, where only the managed block changed (or the file is
#         new and is the block alone), and the block is the list of canon's
#         vended paths at V (1.3, #860; vend__prettierignore);
#       .claude/vend-record.tsv itself, checked next.
#   - THE CLASS IS NEVER WIDER THAN WHAT vend.sh PRODUCES (codex r1): every
#     vended or retired path it changes held, at the base, what vend.sh replaces
#     without --adopt (vend__base_ok): undrifted, not a declared deviation, and
#     not a file the project deleted while its record row stands. A vend that
#     needed --adopt is a human's call, and it is reviewed.
#   - The record at the head is well formed (path, 16-hex hash, 12-hex canon sha;
#     one row per path; one canon-sha line), and every row it ADDS or CHANGES is
#     true: the path is vended at V, the hash is VENDED.tsv's at V, the head's
#     blob is canon's at V, and the row's canon sha is an ancestor of V. A row it
#     DROPS is for a path canon no longer vends at V.
# A path with a byte outside [A-Za-z0-9._/@+-] is refused outright: vended paths
# have none, and a quoted or split path is a different path.
#
# WHAT IT DOES NOT DECIDE. CI still runs (the merge gate checks it), and the
# commits must be in the clones given (callers fetch them). It reads git objects
# only: never a working tree.
VEND_CLASS_LIB_LOADED=1

vend__fail() { VEND_WHY=$(printf '%s' "$1" | tr -d '\000-\037\177'); return 1; }

# vend__entry <tree-file> <path> -> "<mode> <type> <oid>" or nothing
vend__entry() { awk -F'\t' -v p="$2" '$2 == p { print $1; exit }' "$1"; }

# vend__cat <repo> <tree-file> <path> > out ; fails when absent or not a blob
vend__cat() {
  local e
  e=$(vend__entry "$2" "$3")
  [ -n "$e" ] || return 1
  set -- "$1" $e
  [ "$3" = blob ] || return 1
  git -C "$1" cat-file blob "$4"
}

# vend__safe <path>: vended paths are plain; anything else is refused.
vend__safe() {
  case $1 in
    ''|*[!A-Za-z0-9._/@+-]*) return 1 ;;
  esac
  return 0
}

# vend__blob_is_canon <path>: the head's entry IS canon's entry at V (type, mode, oid).
vend__blob_is_canon() {
  local ce he
  ce=$(vend__entry "$VC_T/c.tree" "$1"); he=$(vend__entry "$VC_T/h.tree" "$1")
  [ -n "$ce" ] && [ -n "$he" ] || return 1
  set -- $ce $he
  [ "$2" = blob ] && [ "$5" = blob ] && [ "$1" = "$4" ] && [ "$3" = "$6" ]
}

# BYTES, NOT TEXT (1.3). Two helpers for the byte-for-byte comparisons below. Git
# Bash's sed and grep drop a CR from what they read, so `sed -n A,Bp` handed a
# CRLF block over as LF, and `sed -n Np | grep $'\r$'` answered by accident: on
# Windows a lone CR inside a block could pass as canon's text. head, tail and tr
# pass every byte on every platform.
# vend__ends_cr <file> <n>: line n ends in CR.
vend__ends_cr() { [ "$(head -n "$2" "$1" | tail -n 1 | tail -c 2 | tr -cd '\r' | wc -c | tr -d ' ')" = 1 ]; }
# vend__lines <file> <first> <last>: lines first..last, every byte kept.
vend__lines() { [ "$3" -ge "$2" ] || return 0; head -n "$3" "$1" | tail -n +"$2"; }

# vend__block_lines <file> -> "<begin line> <end line> <template>" or nothing
vend__block_lines() {
  local n b e tm
  n=$(grep -cE '<!-- canon:(begin|end)' "$1")
  [ "$n" = 2 ] || return 1
  b=$(grep -nE '^<!-- canon:begin template=[a-z0-9-]+ -->'$'\r''?$' "$1" | cut -d: -f1)
  e=$(grep -nE '^<!-- canon:end -->'$'\r''?$' "$1" | cut -d: -f1)
  [ -n "$b" ] && [ -n "$e" ] && [ "$b" -lt "$e" ] || return 1
  tm=$(sed -n "${b}p" "$1" | tr -d '\r' | sed -n 's/^<!-- canon:begin template=\([a-z0-9-]*\) -->$/\1/p')
  [ -n "$tm" ] || return 1
  printf '%s %s %s\n' "$b" "$e" "$tm"
}

# vend__claude_md: only the canon block changed, and it is the template's at V.
vend__claude_md() {
  local me he mb mx mt hb hx ht tb tx
  me=$(vend__entry "$VC_T/m.tree" CLAUDE.md); he=$(vend__entry "$VC_T/h.tree" CLAUDE.md)
  [ -n "$me" ] && [ -n "$he" ] || { vend__fail "CLAUDE.md is added or deleted, not a canon-block change"; return 1; }
  [ "${me%% *}" = "${he%% *}" ] || { vend__fail "CLAUDE.md's mode changed"; return 1; }
  vend__cat "$VC_P" "$VC_T/m.tree" CLAUDE.md > "$VC_T/m.claude" && vend__cat "$VC_P" "$VC_T/h.tree" CLAUDE.md > "$VC_T/h.claude" \
    || { vend__fail "CLAUDE.md could not be read"; return 1; }
  set -- $(vend__block_lines "$VC_T/m.claude"); mb=${1:-}; mx=${2:-}; mt=${3:-}
  set -- $(vend__block_lines "$VC_T/h.claude"); hb=${1:-}; hx=${2:-}; ht=${3:-}
  [ -n "$mb" ] && [ -n "$hb" ] || { vend__fail "CLAUDE.md lacks exactly one balanced, declared canon block on one side"; return 1; }
  [ "$mt" = "$ht" ] || { vend__fail "CLAUDE.md's canon block changed its template"; return 1; }
  head -n "$mb" "$VC_T/m.claude" > "$VC_T/m.pre"; head -n "$hb" "$VC_T/h.claude" > "$VC_T/h.pre"
  tail -n +"$mx" "$VC_T/m.claude" > "$VC_T/m.post"; tail -n +"$hx" "$VC_T/h.claude" > "$VC_T/h.post"
  cmp -s "$VC_T/m.pre" "$VC_T/h.pre" && cmp -s "$VC_T/m.post" "$VC_T/h.post" \
    || { vend__fail "CLAUDE.md changed outside its canon block"; return 1; }
  vend__cat "$VC_C" "$VC_T/c.tree" "claude-md/template-$ht.md" > "$VC_T/tmpl" \
    || { vend__fail "canon at $VC_V has no claude-md/template-$ht.md"; return 1; }
  set -- $(vend__block_lines "$VC_T/tmpl"); tb=${1:-}; tx=${2:-}
  [ -n "$tb" ] || { vend__fail "canon's template-$ht.md at $VC_V has no single balanced block"; return 1; }
  # BYTE FOR BYTE what vend.sh writes (codex fix-only advisory): the template's
  # lines, CR-stripped, then given the project's line ending (CRLF when its begin
  # marker ends in CR). Deleting every CR from both sides let a lone CR inside the
  # block, which a Markdown reader may take as a line break, pass as canon's.
  if vend__ends_cr "$VC_T/h.claude" "$hb"; then
    sed -n "$((tb + 1)),$((tx - 1))p" "$VC_T/tmpl" | tr -d '\r' | sed 's/$/\r/' > "$VC_T/t.mid"
  else
    sed -n "$((tb + 1)),$((tx - 1))p" "$VC_T/tmpl" | tr -d '\r' > "$VC_T/t.mid"
  fi
  vend__lines "$VC_T/h.claude" "$((hb + 1))" "$((hx - 1))" > "$VC_T/h.mid"
  [ "$((tx - tb))" -gt 1 ] || : > "$VC_T/t.mid"
  [ "$((hx - hb))" -gt 1 ] || : > "$VC_T/h.mid"
  cmp -s "$VC_T/t.mid" "$VC_T/h.mid" || { vend__fail "CLAUDE.md's canon block is not canon's template-$ht.md block at $VC_V"; return 1; }
}

# vend__pi_lines <file> -> "<begin line> <end line>" of .prettierignore's managed
# block, or nothing. Exactly one begin and one end marker, each alone on its line in
# the exact form (a CR before the newline aside), begin first, and no other line
# that starts like a marker.
VEND_PI_BEGIN='# >>> lettuce-codex vended (managed by vend.sh - do not edit) >>>'
VEND_PI_END='# <<< lettuce-codex vended <<<'
vend__pi_lines() {
  local n b e
  n=$(tr -d '\r' < "$1" | grep -cE '^# (>>>|<<<) lettuce-codex vended')
  [ "$n" = 2 ] || return 1
  b=$(tr -d '\r' < "$1" | grep -nFx -- "$VEND_PI_BEGIN" | cut -d: -f1)
  e=$(tr -d '\r' < "$1" | grep -nFx -- "$VEND_PI_END" | cut -d: -f1)
  case $b in ''|*[!0-9]*) return 1 ;; esac
  case $e in ''|*[!0-9]*) return 1 ;; esac
  [ "$b" -lt "$e" ] || return 1
  printf '%s %s\n' "$b" "$e"
}

# vend__prettierignore: .prettierignore changed, and ONLY its managed block did
# (1.3, #860). scripts/vend.sh keeps one block there listing every vended path, so
# a project's prettier never rewrites a vended file into an undeclared deviation.
# The class allows exactly what vend.sh writes, and nothing else in the file:
#   - the head holds a plain file with exactly one block, and the block is, byte
#     for byte, the two markers around `/<path>` for every path canon's VENDED.tsv
#     lists at V, in the manifest's order, every line ending as the begin marker
#     does (LF, or CRLF);
#   - every byte before the block and after it is the base's. Where the base had
#     no block the block was APPENDED: nothing follows it, and what precedes it is
#     the base's file (given a final newline if it had none). Where the base had
#     no file, the head's file is the block alone.
# A deleted .prettierignore, a line outside the block, or a block listing anything
# but canon's paths is a project change, and it is reviewed.
vend__prettierignore() {
  local me he hb hx mb mx
  me=$(vend__entry "$VC_T/m.tree" .prettierignore); he=$(vend__entry "$VC_T/h.tree" .prettierignore)
  [ -n "$he" ] || { vend__fail ".prettierignore is deleted, which a vend never does"; return 1; }
  case $he in '100644 blob '*|'100755 blob '*) ;; *) vend__fail ".prettierignore at the head is not a plain file"; return 1 ;; esac
  vend__cat "$VC_P" "$VC_T/h.tree" .prettierignore > "$VC_T/h.pi" || { vend__fail ".prettierignore could not be read at the head"; return 1; }
  set -- $(vend__pi_lines "$VC_T/h.pi"); hb=${1:-}; hx=${2:-}
  [ -n "$hb" ] && [ -n "$hx" ] || { vend__fail ".prettierignore at the head lacks exactly one balanced managed block"; return 1; }
  # The block vend.sh writes at V, with the head's own line ending.
  { printf '%s\n' "$VEND_PI_BEGIN"; cut -f1 "$VC_T/vended" | sed 's|^|/|'; printf '%s\n' "$VEND_PI_END"; } > "$VC_T/pi.want"
  if vend__ends_cr "$VC_T/h.pi" "$hb"; then
    sed 's/$/\r/' "$VC_T/pi.want" > "$VC_T/pi.want2" && mv "$VC_T/pi.want2" "$VC_T/pi.want"
  fi
  vend__lines "$VC_T/h.pi" "$hb" "$hx" > "$VC_T/h.pimid"
  cmp -s "$VC_T/pi.want" "$VC_T/h.pimid" \
    || { vend__fail ".prettierignore's managed block is not the list of canon's vended paths at $VC_V (or a line of it does not end as its begin marker does)"; return 1; }
  head -n "$((hb - 1))" "$VC_T/h.pi" > "$VC_T/h.pipre"; tail -n +"$((hx + 1))" "$VC_T/h.pi" > "$VC_T/h.pipost"
  if [ -z "$me" ]; then
    [ ! -s "$VC_T/h.pipre" ] && [ ! -s "$VC_T/h.pipost" ] \
      || { vend__fail ".prettierignore is new and holds more than the managed block"; return 1; }
    return 0
  fi
  case $me in '100644 blob '*|'100755 blob '*) ;; *) vend__fail ".prettierignore at the base is not a plain file"; return 1 ;; esac
  [ "${me%% *}" = "${he%% *}" ] || { vend__fail ".prettierignore's mode changed"; return 1; }
  vend__cat "$VC_P" "$VC_T/m.tree" .prettierignore > "$VC_T/m.pi" || { vend__fail ".prettierignore could not be read at the base"; return 1; }
  if [ "$(tr -d '\r' < "$VC_T/m.pi" | grep -cE '^# (>>>|<<<) lettuce-codex vended')" = 0 ]; then
    # Appended: nothing after the block; before it, the base's file, plus one line
    # ending when the base's last line had none.
    [ ! -s "$VC_T/h.pipost" ] || { vend__fail ".prettierignore gained text after its new managed block"; return 1; }
    cmp -s "$VC_T/m.pi" "$VC_T/h.pipre" && return 0
    if [ -s "$VC_T/m.pi" ] && [ -n "$(tail -c 1 "$VC_T/m.pi")" ]; then
      { cat "$VC_T/m.pi"; printf '\n'; } > "$VC_T/m.pilf"; { cat "$VC_T/m.pi"; printf '\r\n'; } > "$VC_T/m.picrlf"
      cmp -s "$VC_T/m.pilf" "$VC_T/h.pipre" && return 0
      cmp -s "$VC_T/m.picrlf" "$VC_T/h.pipre" && return 0
    fi
    vend__fail ".prettierignore changed outside its managed block"; return 1
  fi
  set -- $(vend__pi_lines "$VC_T/m.pi"); mb=${1:-}; mx=${2:-}
  [ -n "$mb" ] && [ -n "$mx" ] || { vend__fail ".prettierignore at the base holds marker lines that are not one balanced managed block (scripts/vend.sh refuses that)"; return 1; }
  head -n "$((mb - 1))" "$VC_T/m.pi" > "$VC_T/m.pipre"; tail -n +"$((mx + 1))" "$VC_T/m.pi" > "$VC_T/m.pipost"
  cmp -s "$VC_T/m.pipre" "$VC_T/h.pipre" && cmp -s "$VC_T/m.pipost" "$VC_T/h.pipost" \
    || { vend__fail ".prettierignore changed outside its managed block"; return 1; }
  return 0
}

# vend__h16 <repo> <oid>: the manifest hash (sha256 over the CR-stripped bytes, 16 hex).
vend__h16() {
  if command -v sha256sum >/dev/null 2>&1; then git -C "$1" cat-file blob "$2" | tr -d '\r' | sha256sum | cut -c1-16
  else git -C "$1" cat-file blob "$2" | tr -d '\r' | shasum -a 256 | cut -c1-16; fi
}

# vend__base_ok <path>: the BASE held what scripts/vend.sh would replace without
# --adopt (codex r1 on #806 part 3, HIGH: the class accepted overwrites vend.sh
# refuses as DRIFT). The class may never be wider than what vend.sh produces:
#   - a path the base's .claude/vend-deviations.tsv lists is never touched;
#   - absent at the base: an ADD, unless the base record lists it (the project
#     DELETED it, and restoring it is an --adopt, a human's call: review);
#   - present: its hash is the base record row's, or canon's at V, or (no row
#     yet) a hash canon published for that path up to V. The project's own
#     claude-md/VENDED.tsv copy is NOT trusted here, unlike vend.sh's bootstrap,
#     so a vend that leaned on it is reviewed.
vend__base_ok() {
  local e rh bh
  grep -Fxq -- "$1" "$VC_T/deviations" && { vend__fail "$1 is a declared deviation in the base's .claude/vend-deviations.tsv, which a vend never touches"; return 1; }
  e=$(vend__entry "$VC_T/m.tree" "$1")
  rh=$(awk -F'\t' -v p="$1" '$1 == p { print $2; exit }' "$VC_T/m.rows")
  if [ -z "$e" ]; then
    [ -z "$rh" ] || { vend__fail "$1 was deleted in the project while the base record lists it; restoring it is an --adopt, which is reviewed"; return 1; }
    return 0
  fi
  set -- "$1" $e
  [ "$3" = blob ] || { vend__fail "the base holds a $3 at $1, not a file"; return 1; }
  bh=$(vend__h16 "$VC_P" "$4")
  [ -n "$bh" ] || { vend__fail "the base's $1 could not be hashed"; return 1; }
  if [ -n "$rh" ]; then
    [ "$bh" = "$rh" ] && return 0
  elif awk -F'\t' -v p="$1" -v h="$bh" '$1 == p && $2 == h { f = 1 } END { exit !f }' "$VC_T/published"; then
    return 0
  fi
  awk -F'\t' -v p="$1" -v h="$bh" '$1 == p && $2 == h { f = 1 } END { exit !f }' "$VC_T/vended" && return 0
  vend__fail "the base's $1 had DRIFTED (hash $bh matches neither its record row nor what canon published), so this change overwrites a project edit: scripts/vend.sh refuses that, and the class does too"
  return 1
}

# vend__rows <record-file> -> "path\thash\tsha12" data rows, CR stripped.
vend__rows() { tr -d '\r' < "$1" | awk -F'\t' '!/^#/ && !/^[[:space:]]*$/'; }

vend_class() {
  local rc
  VEND_WHY=''; VEND_CANON_SHA=''; VEND_N=0
  # 1.2 (#909): every read below is git's view of the local object graph. A replace
  # ref, a graft or an inherited GIT_REPLACE_REF_BASE / GIT_GRAFT_FILE could hand it a
  # substituted tree, so none is honoured. Set here, not left to the caller: the lib is
  # sourced, and a caller that forgot the guard would otherwise lend it the forged view.
  unset GIT_REPLACE_REF_BASE
  export GIT_NO_REPLACE_OBJECTS=1 GIT_GRAFT_FILE=/nonexistent/lettuce-no-grafts
  VC_T=$(mktemp -d 2>/dev/null) && [ -d "$VC_T" ] || { vend__fail "mktemp failed"; return 1; }
  vend__check "$@"; rc=$?
  rm -rf "$VC_T"
  return $rc
}

vend__check() {
  VC_P=$1; VC_C=${4:-}
  local M=$2 H=$3 X=${5:-} main p e n=0 hp hh hs s
  [ -n "$VC_C" ] || { vend__fail "no canon clone is set (CODEX_LOCAL_CLONE), so nothing anchors the blobs"; return 1; }
  git -C "$VC_C" rev-parse -q --git-dir >/dev/null 2>&1 || { vend__fail "the canon clone at $VC_C is not a git repository"; return 1; }
  # A shallow clone's history stops at its cut: "is an ancestor" and first-parent walks
  # answer from a graph that is missing commits (#909, as #868 refuses it). Either side
  # shallow, or unreadable, is no class.
  [ "$(git -C "$VC_P" rev-parse --is-shallow-repository 2>/dev/null)" = false ] \
    || { vend__fail "the project clone is shallow (or its depth could not be read): git fetch --unshallow"; return 1; }
  [ "$(git -C "$VC_C" rev-parse --is-shallow-repository 2>/dev/null)" = false ] \
    || { vend__fail "the canon clone is shallow (or its depth could not be read): git -C <clone> fetch --unshallow"; return 1; }
  M=$(git -C "$VC_P" rev-parse -q --verify "$M^{commit}" 2>/dev/null) || { vend__fail "the base commit is not in the project clone"; return 1; }
  H=$(git -C "$VC_P" rev-parse -q --verify "$H^{commit}" 2>/dev/null) || { vend__fail "the head commit is not in the project clone"; return 1; }
  git -C "$VC_P" ls-tree -r --full-tree "$M" > "$VC_T/m.tree" 2>/dev/null \
    && git -C "$VC_P" ls-tree -r --full-tree "$H" > "$VC_T/h.tree" 2>/dev/null \
    || { vend__fail "the project trees could not be listed"; return 1; }

  # ── the anchor: the head's record names V, and V is on canon main ──────────
  vend__cat "$VC_P" "$VC_T/h.tree" .claude/vend-record.tsv > "$VC_T/h.rec" 2>/dev/null \
    || { vend__fail "the head has no .claude/vend-record.tsv, so no canon commit anchors it"; return 1; }
  vend__cat "$VC_P" "$VC_T/m.tree" .claude/vend-record.tsv > "$VC_T/m.rec" 2>/dev/null || : > "$VC_T/m.rec"
  VC_V=$(tr -d '\r' < "$VC_T/h.rec" | sed -n 's/^# canon-sha: \([0-9a-f]\{40\}\)$/\1/p')
  [ -n "$VC_V" ] && [ "$(printf '%s\n' "$VC_V" | wc -l | tr -d ' ')" = 1 ] \
    || { vend__fail "the head's vend record has no single '# canon-sha: <40 hex>' line"; return 1; }
  git -C "$VC_C" cat-file -e "$VC_V^{commit}" 2>/dev/null \
    || { vend__fail "canon commit $VC_V is not in the canon clone at $VC_C (fetch it: git -C <clone> fetch origin)"; return 1; }
  main=$(git -C "$VC_C" rev-parse -q --verify "refs/remotes/origin/main^{commit}" 2>/dev/null) \
    || { vend__fail "the canon clone has no origin/main"; return 1; }
  git -C "$VC_C" merge-base --is-ancestor "$VC_V" "$main" 2>/dev/null \
    || { vend__fail "canon commit $VC_V is not on canon main (projects take canon from main only)"; return 1; }
  # THE TIP, NOT ANY MAIN COMMIT (codex fix-only, refuted to MEDIUM): an older
  # main commit stays "on main" even after canon reverted what it shipped, so a
  # vend anchored there would carry the reverted bytes unreviewed. vend.sh vends
  # the clone's origin/main and runs the gate with that same clone, so an honest
  # vend is at the tip; a vend judged after canon moved on is reviewed (or re-vended).
  [ "$VC_V" = "$main" ] \
    || { vend__fail "canon commit $VC_V is not canon main's tip in the clone ($main): only a vend of the current canon skips review (re-vend, or fetch the clone if it is behind)"; return 1; }
  git -C "$VC_C" ls-tree -r --full-tree "$VC_V" > "$VC_T/c.tree" 2>/dev/null || { vend__fail "canon's tree at $VC_V could not be listed"; return 1; }
  vend__cat "$VC_C" "$VC_T/c.tree" claude-md/VENDED.tsv 2>/dev/null | tr -d '\r' \
    | awk -F'\t' '!/^#/ && !/^!/ && NF == 3 && $1 != "" && $3 ~ /^[0-9a-f]{16}$/ { print $1 "\t" $3 }' > "$VC_T/vended"
  [ -s "$VC_T/vended" ] || { vend__fail "canon at $VC_V has no readable claude-md/VENDED.tsv"; return 1; }
  vend__cat "$VC_C" "$VC_T/c.tree" claude-md/RETIRED.tsv 2>/dev/null | tr -d '\r' \
    | awk -F'\t' '!/^#/ && NF == 3 && $1 != "" { print $1 }' > "$VC_T/retired"
  # Everything canon PUBLISHED per path up to V (every revision of VENDED.tsv and
  # RETIRED.tsv; cat-file --batch reads <commit>:<path> from stdin, so Git Bash
  # never rewrites it), and the base's declared deviations.
  git -C "$VC_C" rev-list --full-history "$VC_V" -- claude-md/VENDED.tsv claude-md/RETIRED.tsv 2>/dev/null \
    | awk '{ print $1 ":claude-md/VENDED.tsv"; print $1 ":claude-md/RETIRED.tsv" }' \
    | git -C "$VC_C" cat-file --batch 2>/dev/null | tr -d '\r' \
    | awk -F'\t' 'NF == 3 && $1 !~ /^[#!]/ && $3 ~ /^[0-9a-f]{16}$/ { print $1 "\t" $3 }' | sort -u > "$VC_T/published"
  vend__cat "$VC_P" "$VC_T/m.tree" .claude/vend-deviations.tsv 2>/dev/null | tr -d '\r' \
    | awk -F'\t' '!/^#/ && !/^[[:space:]]*$/ { print $1 }' > "$VC_T/deviations"

  # ── NEVER BACKWARDS: V is no older than what the base already received ─────
  # Any commit on canon main is canon, but an OLD one is not the project's
  # current canon: anchoring at it would restore an older merge gate, unreviewed.
  # So the base record's own anchor, and the canon commit of every base row the
  # change touches (checked per path below), must be ancestors of V.
  vend__rows "$VC_T/h.rec" > "$VC_T/h.rows"
  vend__rows "$VC_T/m.rec" > "$VC_T/m.rows"
  s=$(tr -d '\r' < "$VC_T/m.rec" | sed -n 's/^# canon-sha: \([0-9a-f]\{40\}\)$/\1/p')
  if [ -n "$s" ]; then
    [ "$(printf '%s\n' "$s" | wc -l | tr -d ' ')" = 1 ] && git -C "$VC_C" merge-base --is-ancestor "$s" "$VC_V" 2>/dev/null \
      || { vend__fail "canon $VC_V is older than (or beside) canon $s, which the base already records: a vend never moves a project backwards"; return 1; }
  fi
  n=$(awk -F'\t' 'NF != 3 || $1 == "" || $2 !~ /^[0-9a-f]{16}$/ || $3 !~ /^[0-9a-f]{12}$/ || seen[$1]++ { print NR; exit }' "$VC_T/h.rows")
  [ -z "$n" ] || { vend__fail "the head's vend record has a malformed or duplicate row (data row $n)"; return 1; }
  while IFS="$(printf '\t')" read -r hp hh hs; do
    vend__safe "$hp" || { vend__fail "the vend record names a path with unusual characters"; return 1; }
    grep -Fxq -- "$(printf '%s\t%s\t%s' "$hp" "$hh" "$hs")" "$VC_T/m.rows" && continue
    awk -F'\t' -v p="$hp" -v h="$hh" '$1 == p && $2 == h { f = 1 } END { exit !f }' "$VC_T/vended" \
      || { vend__fail "the vend record's row for $hp does not carry canon's VENDED.tsv hash at $VC_V"; return 1; }
    vend__blob_is_canon "$hp" || { vend__fail "the vend record's row for $hp changed, but the head's $hp is not canon's blob at $VC_V"; return 1; }
    s=$(git -C "$VC_C" rev-parse -q --verify "$hs^{commit}" 2>/dev/null) && git -C "$VC_C" merge-base --is-ancestor "$s" "$VC_V" 2>/dev/null \
      || { vend__fail "the vend record's row for $hp names canon $hs, which is not an ancestor of $VC_V"; return 1; }
  done < "$VC_T/h.rows"
  cut -f1 "$VC_T/h.rows" > "$VC_T/h.paths"
  while IFS="$(printf '\t')" read -r hp hh hs; do
    grep -Fxq -- "$hp" "$VC_T/h.paths" && continue
    cut -f1 "$VC_T/vended" | grep -Fxq -- "$hp" \
      && { vend__fail "the vend record dropped its row for $hp, which canon still vends at $VC_V"; return 1; }
  done < "$VC_T/m.rows"

  # ── THE WHOLE VEND, NOT ONLY ITS CHANGES (codex fix-only, HIGH) ────────────
  # Checking only the changed paths let a hand-made "vend" move the anchor to V
  # and bring ONE file to V while its companions (and its own record row) stayed
  # behind: bytes and a combination vend.sh never produces. The head must be the
  # COMPLETE state a vend at V leaves: every vended path canon's blob, with a true
  # row; every retired path gone, with no row; CLAUDE.md's block the template's.
  # Only a path the base declares a deviation is exempt, as in vend.sh.
  while IFS="$(printf '\t')" read -r p e; do
    [ -n "$p" ] || continue
    grep -Fxq -- "$p" "$VC_T/deviations" && continue
    vend__safe "$p" || { vend__fail "canon's VENDED.tsv at $VC_V names a path with unusual characters"; return 1; }
    vend__blob_is_canon "$p" || { vend__fail "a vend at $VC_V leaves $p as canon's blob, and the head does not hold it: a partial vend"; return 1; }
    hs=$(awk -F'\t' -v p="$p" -v h="$e" '$1 == p && $2 == h { print $3; exit }' "$VC_T/h.rows")
    [ -n "$hs" ] || { vend__fail "the head's vend record has no row for $p at canon's VENDED.tsv hash for $VC_V: a partial vend"; return 1; }
    s=$(git -C "$VC_C" rev-parse -q --verify "$hs^{commit}" 2>/dev/null) && git -C "$VC_C" merge-base --is-ancestor "$s" "$VC_V" 2>/dev/null \
      || { vend__fail "the head's row for $p names canon $hs, which is not an ancestor of $VC_V"; return 1; }
  done < "$VC_T/vended"
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    grep -Fxq -- "$p" "$VC_T/deviations" && continue
    [ -z "$(vend__entry "$VC_T/h.tree" "$p")" ] || { vend__fail "$p is retired in canon at $VC_V, but the head still holds it"; return 1; }
    ! cut -f1 "$VC_T/h.rows" | grep -Fxq -- "$p" || { vend__fail "$p is retired in canon at $VC_V, but the head's vend record still lists it"; return 1; }
  done < "$VC_T/retired"
  vend__claude_md || return 1

  # ── the changed paths: git's list, and the caller's (GitHub's) ─────────────
  git -C "$VC_P" diff --no-renames --no-ext-diff --ignore-submodules=none --name-only -z "$M" "$H" > "$VC_T/changed.z" 2>/dev/null \
    || { vend__fail "the change could not be listed (git diff)"; return 1; }
  [ "$(tr -cd '\n' < "$VC_T/changed.z" | wc -c | tr -d ' ')" = 0 ] || { vend__fail "a changed path holds a newline"; return 1; }
  tr '\0' '\n' < "$VC_T/changed.z" > "$VC_T/changed"
  if [ -n "$X" ]; then
    [ -r "$X" ] || { vend__fail "the caller's path list could not be read"; return 1; }
    tr -d '\r' < "$X" >> "$VC_T/changed"
  fi
  sed '/^$/d' "$VC_T/changed" | sort -u > "$VC_T/paths"
  [ -s "$VC_T/paths" ] || { vend__fail "the change has no changed files"; return 1; }
  n=0
  while IFS= read -r p; do
    n=$((n + 1))
    vend__safe "$p" || { vend__fail "a changed path has a byte outside [A-Za-z0-9._/@+-]"; return 1; }
    case $p in
      .claude/vend-record.tsv) continue ;;
      CLAUDE.md) vend__claude_md || return 1; continue ;;
      .prettierignore) vend__prettierignore || return 1; continue ;;
    esac
    if cut -f1 "$VC_T/vended" | grep -Fxq -- "$p"; then
      vend__blob_is_canon "$p" || { vend__fail "$p is not canon's blob (and mode) at $VC_V"; return 1; }
      vend__base_ok "$p" || return 1
      hs=$(awk -F'\t' -v p="$p" '$1 == p { print $3; exit }' "$VC_T/m.rows")
      if [ -n "$hs" ]; then
        s=$(git -C "$VC_C" rev-parse -q --verify "$hs^{commit}" 2>/dev/null) && git -C "$VC_C" merge-base --is-ancestor "$s" "$VC_V" 2>/dev/null \
          || { vend__fail "$p: the base received it from canon $hs, which is not an ancestor of $VC_V (a vend never moves a file backwards)"; return 1; }
      fi
    elif grep -Fxq -- "$p" "$VC_T/retired"; then
      e=$(vend__entry "$VC_T/h.tree" "$p")
      [ -z "$e" ] || { vend__fail "$p is retired in canon at $VC_V, but the head still holds it"; return 1; }
      vend__base_ok "$p" || return 1
    else
      vend__fail "$p is not a path canon vends or retires at $VC_V"; return 1
    fi
  done < "$VC_T/paths"
  VEND_CANON_SHA=$VC_V; VEND_N=$n
  return 0
}
