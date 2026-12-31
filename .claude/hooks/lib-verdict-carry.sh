#!/bin/bash
# lib-verdict-carry.sh 1.3 — when does a review verdict still cover a branch whose
# head moved because the base was merged in? Sourced, never run. Shared by
# admin-merge-gate.sh (no_delta_carry, the merge-time stale-verdict guard) and
# pr-create-gate.sh (covers(), the PR-open check), so the two gates cannot drift
# apart on what "the same change" means (#800 PR A; adopted from the
# liquid-referrals pilot, branch claude/merge-queue-harness-38c56d, [MQ-1] PR A).
#
# THE KEY IS THE PR'S OWN DIFF (merge-base...HEAD), NEVER THE HEAD SHA. A clean
# pull of the base moves the head; it does not move what was reviewed.
#
# THREE FUNCTIONS, each `<git-dir> <reviewed> <head> <base-ref>`; <base-ref> is a
# full ref or sha of the base branch tip (origin/main, refs/remotes/origin/main).
# Each returns 0 only on PROOF; every failure to decide (an unreadable ref, a git
# error, an empty diff) is a non-zero "no carry". A caller that cannot load this
# file therefore cannot carry: a missing function is rc 127, never 0.
#
#   vc_rules_unmoved      what the head picked up from the base changed none of the
#                         gate's routing rules (#664, Charles 2026-11-11).
#   vc_pure_merge_update  head = reviewed + ONLY merges of base commits that
#                         `git merge-tree` reproduces exactly: no hand-resolved
#                         conflict, no evil merge, no extra commit, no rebase.
#   vc_clean_merge        "clean-merge" (UC3, Charles 2026-12-10): both of the
#                         above hold, and file by file the PR's own diff is either
#                         byte-identical at reviewed and at head, or the file is a
#                         RECORDS-ONLY file (vc_docs_path) whose own diff, with zero
#                         context and no line numbers, is identical.
#   vc_carry              THE WHOLE DECISION, in order (the merge gate's no_delta_carry
#                         rules, moved here so the PR-open gate runs the SAME code,
#                         conductor ruling 2026-12-11: the two gates never disagree):
#                         rules unmoved, then byte-identical own diff, then a pure
#                         merge update with the same patch-id, then clean-merge.
#                         Sets VC_RULE (the rule that carried) or VC_WHY/VC_WHY_KIND.
#   vc_derived_carry      "derived" (1.3, #863): the head moved by base merges AND by
#                         commits that touch only files the project declares
#                         RE-DERIVABLE; every other file carries as above, and each
#                         declared file whose own lines changed is exactly what the
#                         BASE's re-derive command makes of the base's tree and
#                         the head's declared inputs.
#
# WHY THE CLEAN-MERGE RULE EXISTS. The byte rule and the patch-id rule both hash
# the diff's 3 context lines. Close-outs append rows to the same union docs
# (DECISIONS.md, HANDOFF.md, the observations log, §14 records), so when the base
# appends next to the PR's own rows, the PR's context lines change while its own
# +/- lines do not, and no such branch ever carried: every clean pull of main cost
# a re-review and, under the PR slot, the PR's place in line. For records that
# context is other PRs' rows, already reviewed on main. For CODE it is not: a base
# change beside reviewed code can change what that code does, so code files still
# need byte identity (or the merge gate's patch-id rule).
#
# THE RECORDS-ONLY FOLDERS (Charles, 2026-12-10, decision 7 on #800). Canon's
# default is the three folders below. A project adds its own entries, one per
# line, in `.claude/records-only.local.tsv` (`#` starts a comment). An entry ending
# in / is a directory prefix; any other entry is that exact path only. The local
# file is read FROM THE BASE REF the caller passes, never from the working tree or
# the PR's head: a PR that adds `src/` to its own list would otherwise carry its
# own code. It is also a routing-rule path (VC_RULE_PATHS): a base change to it
# between the review and the head is a rule move, so nothing carries across it.
# An entry that names the harness (.claude/, .github/), climbs (..), is absolute,
# or is a bare "/" is ignored: those are never records.
VC_DOCS_GLOBS=(docs/orchestration/ docs/phases/ docs/audits/)
VC_DOCS_LOCAL_FILE=.claude/records-only.local.tsv
VC_DOCS_LOCAL=()
VC_RULE_PATHS=(.claude/hooks/route-from-diff.sh .claude/hooks/route-table.tsv
  .claude/route-table.local.tsv .claude/hooks/hands-on.tsv .claude/hands-on.local.tsv
  .claude/records-only.local.tsv .claude/derived-carry.local.tsv)
VC_WHY=''
VERDICT_CARRY_LIB_LOADED=1
# 1.3 (#909): every rule here is git's view of the local object graph (ancestry,
# merge-base, merge-tree, the trees it diffs). A replace ref, a graft or an inherited
# GIT_REPLACE_REF_BASE / GIT_GRAFT_FILE could rewrite that view and carry a verdict
# onto content it never covered, so none is honoured, whoever sourced this lib.
unset GIT_REPLACE_REF_BASE
export GIT_NO_REPLACE_OBJECTS=1 GIT_GRAFT_FILE=/nonexistent/lettuce-no-grafts

# vc_load_local <git-dir> <base-ref> — fill VC_DOCS_LOCAL from the base's copy of
# the local file. No file is no extension (rc 0). An unreadable base is rc 1.
vc_load_local() {
  local d="$1" base="$2" body l
  VC_DOCS_LOCAL=()
  git -C "$d" cat-file -e "${base}^{commit}" 2>/dev/null || return 1
  # 1.2 (#908): both `<base>:<path>` reads are excluded from MSYS argument
  # conversion. Git Bash rewrites an argument shaped `a/b:c/d` as a Windows path
  # list (measured on Git for Windows 2.55: `refs/remotes/origin/x:.claude/y` does
  # not resolve without the exclusion, a bare sha does). Today's one caller passes
  # the merge point, a sha; the header allows a full ref, and with one the first
  # read would fail and the project's own list would read as ABSENT.
  MSYS2_ARG_CONV_EXCL="${base}:" git -C "$d" cat-file -e "${base}:$VC_DOCS_LOCAL_FILE" 2>/dev/null || return 0
  body=$(MSYS2_ARG_CONV_EXCL="${base}:" git -C "$d" show "${base}:$VC_DOCS_LOCAL_FILE" 2>/dev/null) || return 1
  while IFS= read -r l; do
    l=${l%%#*}; l=${l%$'\r'}
    l="${l#"${l%%[![:space:]]*}"}"; l="${l%"${l##*[![:space:]]}"}"
    [ -n "$l" ] || continue
    # Never records: the harness and anything the hooks execute, matched without
    # case (a Windows checkout reads .Claude/ as .claude/), climbing, absolute,
    # wildcard-led, and the root's own instruction files.
    case $(printf '%s' "$l" | tr 'A-Z' 'a-z') in
      /*|*..*|'*'*|./*|.claude|.claude/*|.github|.github/*|.git|.git/*|scripts|scripts/*) continue ;;
      claude.md|agents.md|doctrine.md|.gitattributes|.gitignore) continue ;;
    esac
    VC_DOCS_LOCAL+=("$l")
  done <<< "$body"
  return 0
}

# vc_docs_path <path> — 0 when <path> is a records-only path (canon's folders, or
# an entry of the base's local file loaded by vc_load_local) AND ends in .md: the
# record folders also hold files that are not inert prose (a docs/phases/**/00NN-apply.sql
# routes as SCHEMA/MIGRATION at rigor full), and those need byte identity like
# code (the pilot's #348 review, adopted from [MQ-1] PR B #349).
vc_docs_path() {
  local g
  case $1 in *.md) ;; *) return 1 ;; esac
  for g in "${VC_DOCS_GLOBS[@]}" ${VC_DOCS_LOCAL[@]+"${VC_DOCS_LOCAL[@]}"}; do
    case $g in
      */) case $1 in "$g"*) return 0 ;; esac ;;
      *) [ "$1" = "$g" ] && return 0 ;;
    esac
  done
  return 1
}

vc_rules_unmoved() {
  local d="$1" reviewed="$2" head="$3" base="$4" mo mn ch
  mo=$(git -C "$d" merge-base "$base" "$reviewed" 2>/dev/null) && [ -n "$mo" ] || return 1
  mn=$(git -C "$d" merge-base "$base" "$head" 2>/dev/null) && [ -n "$mn" ] || return 1
  [ "$mo" = "$mn" ] && return 0
  ch=$(git -C "$d" diff --name-only --no-renames --no-ext-diff --ignore-submodules=none "$mo" "$mn" -- "${VC_RULE_PATHS[@]}" 2>/dev/null) || return 1
  [ -z "$ch" ]
}

vc_pure_merge_update() {
  local d="$1" reviewed="$2" head="$3" base="$4" extra merges m tree
  git -C "$d" merge-base --is-ancestor "$reviewed" "$head" 2>/dev/null || return 1
  extra=$(git -C "$d" rev-list --no-merges "$reviewed..$head" "^$base" -- 2>/dev/null) || return 1
  [ -z "$extra" ] || return 1
  merges=$(git -C "$d" rev-list --merges "$reviewed..$head" "^$base" -- 2>/dev/null) || return 1
  [ -n "$merges" ] || return 1
  for m in $merges; do
    git -C "$d" rev-parse -q --verify "${m}^3" >/dev/null 2>&1 && return 1
    git -C "$d" merge-base --is-ancestor "${m}^2" "$base" 2>/dev/null || return 1
    tree=$(git -C "$d" merge-tree --write-tree "${m}^1" "${m}^2" 2>/dev/null) || return 1
    [ -n "$tree" ] && [ "$tree" = "$(git -C "$d" rev-parse "${m}^{tree}" 2>/dev/null)" ] || return 1
  done
}

# _vc_own <d> <range> <fmt...> -- <file> — the file's diff over <range> (A...B for
# a PR's own change, A..B for two fixed commits) + "x", so an empty diff and a
# failed one never compare equal by being two empty strings.
_vc_own() {
  local d="$1" r="$2" f
  shift 2
  f="${*: -1}"; set -- "${@:1:$(($# - 2))}"
  git -C "$d" diff "$@" "$r" -- ":(literal)$f" 2>/dev/null || return 1
  echo x
}
# vc_file_carries <d> <range-a> <range-b> <file> — 0 when <file>'s change is "the
# same" over the two ranges: byte-identical at -U3, or, for a records-only file
# (vc_docs_path, with the list the caller loaded) only, the same under _vc_norm at
# -U0. The per-file test of vc_clean_merge, split out (#800 PR F, as in the
# liquid-referrals pilot's lib) so the merge queue's Review verdict check
# (templates/merge-queue/review-verdict.sh) applies exactly the gate's test when a
# newer group base picked up one of the PR's own files. Sets VC_WHY on refusal.
vc_file_carries() {
  local d="$1" ra="$2" rb="$3" f="$4" a b
  local full=(-U3 --no-renames --no-color --no-ext-diff --no-textconv --ignore-submodules=none --submodule=short)
  local zero=(-U0 --no-renames --no-color --no-ext-diff --no-textconv --ignore-submodules=none --submodule=short --full-index --binary)
  a=$(_vc_own "$d" "$ra" "${full[@]}" -- "$f") || { VC_WHY="$f: its diff could not be read"; return 1; }
  b=$(_vc_own "$d" "$rb" "${full[@]}" -- "$f") || { VC_WHY="$f: its diff could not be read"; return 1; }
  [ "$a" = "$b" ] && return 0
  vc_docs_path "$f" || { VC_WHY="$f is not a records-only file and its own diff changed (only files under ${VC_DOCS_GLOBS[*]} ${VC_DOCS_LOCAL[*]+${VC_DOCS_LOCAL[*]}} carry across a context change)"; return 1; }
  a=$(_vc_own "$d" "$ra" "${zero[@]}" -- "$f") || { VC_WHY="$f: its diff could not be read"; return 1; }
  b=$(_vc_own "$d" "$rb" "${zero[@]}" -- "$f") || { VC_WHY="$f: its diff could not be read"; return 1; }
  [ "$(printf '%s\n' "$a" | _vc_norm)" = "$(printf '%s\n' "$b" | _vc_norm)" ] \
    || { VC_WHY="$f: the PR's own lines changed, not only their surroundings"; return 1; }
}
# _vc_norm — the union-separator rule, and nothing wider (adopted from the
# liquid-referrals pilot's final version, [MQ-1] PR B #349). Drop `index` lines
# and each hunk header's line NUMBERS (the base's rows above move them). Inside
# each hunk, blank "+"/"-" lines at the hunk's two EDGES are dropped, and the
# hunk's old/new line COUNTS are kept minus those edge blanks; every interior
# line, blank or not, is kept verbatim and in order. Why: the PR's block in a
# merge=union record starts or ends with a blank separator line; when the base
# appends a section beside it, the head's own diff either absorbs that separator
# or moves it to the block's other edge, while the PR's text is the same
# (measured on liquid-referrals, 30 days to 2026-12-10: of 46 clean main merges
# no other rule carried, this carries 20 instead of 2). A blank line added,
# removed or moved INSIDE the PR's text, or any non-blank line added or removed,
# still normalises differently. The first version (dropping every blank line and
# every hunk's counts) let distinct diffs compare equal (the pilot's #348 review).
# Applied to RECORDS files only (the caller gates on vc_docs_path).
_vc_norm() {
  awk '
    function cnt(r,   k) { k = index(r, ","); return k ? substr(r, k + 1) : 1 }
    function flush(   s, e, i, lp, lm) {
      if (!inh) return
      s = 1; e = n; lp = 0; lm = 0
      while (s <= e && (L[s] == "+" || L[s] == "-")) { if (L[s] == "+") lp++; else lm++; s++ }
      while (e >= s && (L[e] == "+" || L[e] == "-")) { if (L[e] == "+") lp++; else lm++; e-- }
      printf "@@ -%d +%d\n", oc - lm, nc - lp
      for (i = s; i <= e; i++) print L[i]
      n = 0; inh = 0
    }
    /^index / { next }
    /^@@ / { flush(); oc = cnt($2); nc = cnt($3); inh = 1; next }
    { if (inh) L[++n] = $0; else print }
    END { flush() }'
}

vc_clean_merge() {
  local d="$1" reviewed="$2" head="$3" base="$4" files f
  VC_WHY=''
  git -C "$d" cat-file -e "${reviewed}^{commit}" 2>/dev/null && git -C "$d" cat-file -e "${head}^{commit}" 2>/dev/null \
    && git -C "$d" cat-file -e "${base}^{commit}" 2>/dev/null || { VC_WHY="a commit is not fetched locally"; return 1; }
  vc_rules_unmoved "$d" "$reviewed" "$head" "$base" \
    || { VC_WHY="what the head picked up from the base changes the gate's routing rules, or that could not be checked"; return 1; }
  vc_pure_merge_update "$d" "$reviewed" "$head" "$base" \
    || { VC_WHY="the head is not the reviewed commit plus clean merges of the base (a new commit, a hand-resolved conflict, a rebase or an amend)"; return 1; }
  # The list in force is the one at the merge point the head absorbed, not the
  # base TIP (review of #800 PR A): vc_rules_unmoved proved the file did not move
  # between the reviewed and the head merge points, and a later tip change was
  # never part of what this head merged, so it must not widen the carry.
  local mpt
  mpt=$(git -C "$d" merge-base "$base" "$head" 2>/dev/null) && [ -n "$mpt" ] \
    || { VC_WHY="the merge point of the head and the base could not be found"; return 1; }
  vc_load_local "$d" "$mpt" || { VC_WHY="$VC_DOCS_LOCAL_FILE could not be read at the merge point"; return 1; }
  files=$( { git -C "$d" -c core.quotepath=off diff --name-only --no-renames --ignore-submodules=none "$base...$reviewed" -- || echo '"ERR'
             git -C "$d" -c core.quotepath=off diff --name-only --no-renames --ignore-submodules=none "$base...$head" -- || echo '"ERR'; } 2>/dev/null | sort -u)
  case $'\n'"$files" in *$'\n"'*) VC_WHY="the changed paths could not be listed, or one is a path git had to quote"; return 1 ;; esac
  [ -n "$files" ] || { VC_WHY="the PR's own diff is empty"; return 1; }
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    vc_file_carries "$d" "$base...$reviewed" "$base...$head" "$f" || return 1
  done <<EOF
$files
EOF
}

# ── RE-DERIVABLE FILES (1.3, #863) ────────────────────────────────────────────
# A migration freeze (liquid-referrals' supabase/apply/frozen.tsv) hashes every
# migration numbered below the PR's own, so each lower migration that merges makes
# every open migration PR freeze again. That re-freeze is a new commit that changes
# the PR's own line of a file that is not records-only, so no rule above carried
# it, and each such PR paid a full review round for a mechanical change.
#
# A project declares such a file in .claude/derived-carry.local.tsv, one row each:
#     <path><TAB><re-derive command><TAB><inputs>
# (# starts a comment; the path is exact, no globs; the harness, .github/,
# scripts/, climbing and absolute paths are never derived; <inputs> is the
# space-separated list of files and folders the command READS AS DATA, and it may
# be empty). The verdict carries
# across the change ONLY when ALL of these hold, and anything unreadable is a no:
#   - the routing rules did not move (the list itself is one of them, so a base
#     change to it between the review and the head carries nothing);
#   - the reviewed commit is an ancestor of the head, and everything between them
#     (outside the base) is a merge of base commits, no octopus, whose tree is what
#     git merge-tree makes of its parents except in declared files, or a non-merge
#     commit that touches declared files only;
#   - every changed file that is NOT declared carries by vc_file_carries (byte
#     identity, or the records-only rule), exactly as clean-merge requires;
#   - each declared file whose own diff changed is byte for byte what the command
#     makes of THE MERGE POINT'S TREE with the row's inputs taken from the head
#     (below). If its bytes do not come out of that, nothing carries (a review
#     round, as before).
# The list is read at the merge point the head absorbed, never from the PR. The
# command runs with no git directory (a plain tree), under a 300 s timeout; its
# exit status must be 0.
#
# THE TREE IT RUNS ON IS THE BASE'S; THE HEAD GIVES DATA ONLY (codex r3 on this PR,
# a verified High: the first cut ran the command on a copy of the HEAD with the
# tooling set back, so code the command reached indirectly, `npm run x` reading
# package.json or a script sourcing a helper, was the PR's, and it ran before the
# gate decided anything, on the machine of whoever merges). The scratch tree is the
# merge point's, whole. Only the row's <inputs> are then replaced by the head's
# copy, and after that EVERY declared file is set back to the merge point's copy
# (or removed), so one declared file can never vouch for another. So every byte
# that RUNS is the base's unless the base's own row names code as an input, which
# is the base's choice, read at the merge point and a routing rule. To keep that
# choice honest: an input is never the harness, .github/ or scripts/; no word of
# the command names an input or anything above or under one (the command knows
# where its data is; it is not handed it); and at the head an input holds ordinary
# files only (no symlink, no submodule). A row with no inputs derives from the base
# alone, so it carries nothing the base does not already hold.
#
# THE ENVIRONMENT IS EMPTY (same round). The command starts from `env -i`: PATH,
# a HOME and temp folder inside the scratch directory, LC_ALL=C, the Windows
# system variables a native program needs to start, and the three GIT_ guards.
# No token, key or credential variable of the caller reaches it. This is not an OS
# sandbox: the disk and the network are as open as they are to any base script. It
# does not need to be one, because nothing the PR wrote runs.
#
# THE COMMAND IS PLAIN WORDS, NEVER SHELL (codex r1 on this PR). It is run as an
# argument list, with no shell reading it, so the words this lib sees are exactly
# the words that run: there is no quoting, `;`, `&&`, `cd`, redirection, `$(…)` or
# `VAR=` for a path to hide behind. A word is letters, digits and `_ . / -` only,
# and is either a flag (starts with `-`, and then holds no `.` or `/`: a flag names
# no path) or a plain word that is not absolute, does not climb and holds no `//`
# or `/./`. A row whose command or inputs are anything else is not a derived row
# (a review round, as before).
#
# WHERE IT WRITES, AND WHAT IS COMPARED (codex r1). No path this lib removes or
# writes in the scratch copy may pass through anything the head's tree holds as
# other than a folder, or through a symlink in the scratch copy (it would aim `rm`
# and the copy outside the scratch directory), and the head's entry for the derived
# file must be an ordinary file with the merge point's mode (100644 when the merge
# point has none): equal bytes under a symlink entry, or with the executable bit
# turned on, are not what the command made.
VC_DERIVED_FILE=.claude/derived-carry.local.tsv
VC_DERIVED_PATHS=(); VC_DERIVED_CMDS=(); VC_DERIVED_INPUTS=()
# _vc_plain_command <command> — 0 when it is plain words as above.
_vc_plain_command() {
  local w ws
  case $1 in *[!A-Za-z0-9_./\ -]*) return 1 ;; esac
  read -r -a ws <<< "$1"
  [ "${#ws[@]}" -gt 0 ] || return 1
  for w in "${ws[@]}"; do
    case $w in
      -*[./]*) return 1 ;;
      -*) ;;
      /*|*..*) return 1 ;;
      *//*|*/./*) return 1 ;;
    esac
  done
  case ${ws[0]} in -*) return 1 ;; esac
  return 0
}
# _vc_plain_inputs <inputs> — 0 when every word is a repository path the head may
# give as data: plain characters, canonical (no leading ./, no //, no . or ..
# part), not absolute, not a flag, and never the harness, .github/, .git or scripts/.
# An empty list is plain (the row then derives from the base alone).
_vc_plain_inputs() {
  local w ws lw
  case $1 in *[!A-Za-z0-9_./\ -]*) return 1 ;; esac
  read -r -a ws <<< "$1"
  for w in ${ws[@]+"${ws[@]}"}; do
    w=${w%/}
    case $w in ''|-*|/*|.|./*|*/.|*..*|*//*|*/./*) return 1 ;; esac
    lw=$(printf '%s' "$w" | tr 'A-Z' 'a-z')
    case $lw in .claude|.claude/*|.github|.github/*|.git|.git/*|scripts|scripts/*) return 1 ;; esac
  done
  return 0
}
# _vc_under_dirs <git-dir> <rev> <scratch> <path> — 0 when every folder above <path>
# is a folder (or absent) in <rev>'s tree, and none is a symlink in <scratch>.
_vc_under_dirs() {
  local q="$4" pre='' line
  while case $q in */*) true ;; *) false ;; esac; do
    pre="$pre${pre:+/}${q%%/*}"; q=${q#*/}
    [ -L "$3/$pre" ] && return 1
    line=$(git -C "$1" ls-tree "$2" -- "$pre" 2>/dev/null) || return 1
    [ -n "$line" ] || continue
    case $line in '040000 tree '*) ;; *) return 1 ;; esac
  done
  return 0
}
# vc_load_derived <git-dir> <rev> — fill the two arrays from <rev>'s list. No file is
# an empty list (rc 0); an unreadable rev or list is rc 1.
vc_load_derived() {
  local d="$1" rev="$2" body l p c lp ins
  VC_DERIVED_PATHS=(); VC_DERIVED_CMDS=(); VC_DERIVED_INPUTS=()
  git -C "$d" cat-file -e "${rev}^{commit}" 2>/dev/null || return 1
  MSYS2_ARG_CONV_EXCL="${rev}:" git -C "$d" cat-file -e "${rev}:$VC_DERIVED_FILE" 2>/dev/null || return 0
  body=$(MSYS2_ARG_CONV_EXCL="${rev}:" git -C "$d" show "${rev}:$VC_DERIVED_FILE" 2>/dev/null) || return 1
  while IFS= read -r l; do
    l=${l%$'\r'}
    case $l in ''|'#'*) continue ;; esac
    case $l in *$'\t'*) ;; *) continue ;; esac
    p=${l%%$'\t'*}; c=${l#*$'\t'}; ins=''
    case $c in *$'\t'*) ins=${c#*$'\t'}; c=${c%%$'\t'*} ;; esac
    c="${c#"${c%%[![:space:]]*}"}"
    [ -n "$p" ] && [ -n "$c" ] || continue
    _vc_plain_command "$c" || continue
    _vc_plain_inputs "$ins" || continue
    lp=$(printf '%s' "$p" | tr 'A-Z' 'a-z')
    case $lp in
      /*|*..*|*'*'*|*'?'*|*'['*|./*|*/|.claude|.claude/*|.github|.github/*|.git|.git/*|scripts|scripts/*) continue ;;
      claude.md|agents.md|doctrine.md|.gitattributes|.gitignore) continue ;;
    esac
    VC_DERIVED_PATHS+=("$p"); VC_DERIVED_CMDS+=("$c"); VC_DERIVED_INPUTS+=("$ins")
  done <<< "$body"
  return 0
}
# vc_derived_index <path> -> the row's index on stdout; rc 1 when not declared.
vc_derived_index() {
  local i
  for i in "${!VC_DERIVED_PATHS[@]}"; do [ "${VC_DERIVED_PATHS[$i]}" = "$1" ] && { echo "$i"; return 0; }; done
  return 1
}
# _vc_only_derived <names…> — 0 when every non-empty name is declared.
_vc_only_derived() {
  local n
  for n in "$@"; do [ -z "$n" ] && continue; vc_derived_index "$n" >/dev/null || return 1; done
  return 0
}
# _vc_rederive <git-dir> <head> <mpt> <path> <command> [<inputs>] — 0 when <command>,
# run on a scratch copy of <mpt>'s tree with <inputs> taken from <head> and every
# declared file set back to <mpt>, leaves <path> holding exactly <head>'s blob.
# Sets VC_WHY on a refusal.
# The copy is made with read-tree + checkout-index into a private index, never
# `git archive` (a tree's own export-ignore would drop files from it).
_vc_rederive() {
  local d="$1" head="$2" mpt="$3" p="$4" cmd="$5" ins="${6-}" t x want got tok rc toks hl ml inl in q lines envv
  _vc_plain_command "$cmd" || { VC_WHY="$p: the re-derive command is not plain words"; return 1; }
  _vc_plain_inputs "$ins" || { VC_WHY="$p: the row's inputs are not plain repository paths outside the harness"; return 1; }
  want=$(MSYS2_ARG_CONV_EXCL="$head:" git -C "$d" rev-parse -q --verify "$head:$p" 2>/dev/null) || { VC_WHY="$p: the head has no such file (a derived file must exist at the head)"; return 1; }
  # The head's ENTRY, not only its bytes: an ordinary file, with the merge point's mode.
  hl=$(git -C "$d" ls-tree "$head" -- "$p" 2>/dev/null) || { VC_WHY="$p: the head's entry could not be read"; return 1; }
  ml=$(git -C "$d" ls-tree "$mpt" -- "$p" 2>/dev/null) || { VC_WHY="$p: the merge point's entry could not be read"; return 1; }
  [ -n "$ml" ] || ml='100644 blob'
  case ${ml%% *} in 100644|100755) ;; *) VC_WHY="$p: the merge point does not hold it as an ordinary file"; return 1 ;; esac
  [ "${hl%% *}" = "${ml%% *}" ] && [ "$hl" = "${hl%% *} blob $want"$'\t'"$p" ] \
    || { VC_WHY="$p: the head holds it with mode ${hl%% *}, not the ${ml%% *} file the base's command makes (a symlink, or a changed mode)"; return 1; }
  # No word of the command names an input, or anything above or under one: an input
  # is data the base's code reads, never a thing the command line runs. Compared in
  # lower case (a file system that folds case would open MIGRATIONS/x as migrations/x).
  read -r -a toks <<< "$cmd"
  read -r -a inl <<< "$ins"
  for tok in ${toks[@]+"${toks[@]}"}; do
    while case $tok in ./*) true ;; *) false ;; esac; do tok=${tok#./}; done
    while case $tok in */) true ;; *) false ;; esac; do tok=${tok%/}; done
    case $tok in ''|.|-*) continue ;; esac
    tok=$(printf '%s' "$tok" | tr 'A-Z' 'a-z')
    for in in ${inl[@]+"${inl[@]}"}; do
      in=$(printf '%s' "${in%/}" | tr 'A-Z' 'a-z')
      case "$tok/" in "$in/"*) VC_WHY="$p: the command names $tok, which is the input $in or sits under it (an input is data, never a word of the command)"; return 1 ;; esac
      case "$in/" in "$tok/"*) VC_WHY="$p: the command names $tok, which holds the input $in (an input is data, never a word of the command)"; return 1 ;; esac
    done
  done
  t=$(mktemp -d 2>/dev/null) && [ -d "$t" ] || { VC_WHY="$p: mktemp failed"; return 1; }
  x="$t/x"; mkdir "$x" "$t/home" "$t/tmp" || { rm -rf "$t"; VC_WHY="$p: mktemp failed"; return 1; }
  # _vc_out <rev> <idx> [<path>] — write <rev>'s files (all, or those under <path>) into $x.
  _vc_out() {
    GIT_INDEX_FILE="$2" git -C "$d" read-tree "$1" 2>/dev/null || return 1
    if [ -z "${3:-}" ]; then
      GIT_INDEX_FILE="$2" git -C "$d" -c core.autocrlf=false -c core.eol=lf checkout-index -a -f --prefix="$x/" 2>/dev/null
    else
      GIT_INDEX_FILE="$2" git -C "$d" ls-files -z --full-name -- ":(literal)$3" 2>/dev/null \
        | GIT_INDEX_FILE="$2" git -C "$d" -c core.autocrlf=false -c core.eol=lf checkout-index -z --stdin -f --prefix="$x/" 2>/dev/null
    fi
  }
  # THE BASE'S TREE, WHOLE: every byte that runs is the merge point's.
  _vc_out "$mpt" "$t/mpt.idx" || { rm -rf "$t"; VC_WHY="$p: the merge point's tree could not be copied out"; return 1; }
  # The inputs, and only the inputs, are the head's: ordinary files, nothing else.
  for in in ${inl[@]+"${inl[@]}"}; do
    in=${in%/}
    _vc_under_dirs "$d" "$head" "$x" "$in" \
      || { rm -rf "$t"; VC_WHY="$p: the input $in sits under something that is not a folder (a symlink above it would aim the copy outside the scratch directory)"; return 1; }
    rm -rf "${x:?}/$in"
    lines=$(git -C "$d" ls-tree -r "$head" -- "$in" 2>/dev/null) || { rm -rf "$t"; VC_WHY="$p: the head's input $in could not be listed"; return 1; }
    [ -n "$lines" ] || continue
    if printf '%s\n' "$lines" | grep -qvE '^(100644|100755) blob '; then
      rm -rf "$t"; VC_WHY="$p: the head holds the input $in as, or with, something that is not an ordinary file (a symlink or a submodule)"; return 1
    fi
    _vc_out "$head" "$t/head.idx" "$in" || { rm -rf "$t"; VC_WHY="$p: the head's input $in could not be copied out"; return 1; }
  done
  # EVERY declared file is the merge point's again (or gone): the one being derived,
  # so its head bytes cannot vouch for themselves, and the others, so they cannot
  # vouch for it.
  for q in ${VC_DERIVED_PATHS[@]+"${VC_DERIVED_PATHS[@]}"} "$p"; do
    _vc_under_dirs "$d" "$head" "$x" "$q" \
      || { rm -rf "$t"; VC_WHY="$p: $q sits under something that is not a folder (a symlink above it would aim the copy outside the scratch directory)"; return 1; }
    rm -rf "${x:?}/$q"
    if MSYS2_ARG_CONV_EXCL="$mpt:" git -C "$d" cat-file -e "$mpt:$q" 2>/dev/null; then
      _vc_out "$mpt" "$t/mpt.idx" "$q" || { rm -rf "$t"; VC_WHY="$p: the merge point's $q could not be copied out"; return 1; }
    fi
  done
  # AN EMPTY ENVIRONMENT: none of the caller's variables (tokens, keys) reaches the
  # command. No git directory is reachable from the copy (the ceiling is its
  # parent), and no replace ref or graft could matter if one were.
  envv=(PATH="$PATH" HOME="$t/home" TMPDIR="$t/tmp" TMP="$t/tmp" TEMP="$t/tmp" LC_ALL=C
    GIT_CEILING_DIRECTORIES="$t" GIT_NO_REPLACE_OBJECTS=1 GIT_GRAFT_FILE=/nonexistent/lettuce-no-grafts)
  [ -z "${SYSTEMROOT:-}" ] || envv+=(SYSTEMROOT="$SYSTEMROOT")
  [ -z "${WINDIR:-}" ] || envv+=(WINDIR="$WINDIR")
  [ -z "${COMSPEC:-}" ] || envv+=(COMSPEC="$COMSPEC")
  [ -z "${PATHEXT:-}" ] || envv+=(PATHEXT="$PATHEXT")
  ( cd "$x" || exit 97
    exec env -i "${envv[@]}" timeout 300 "${toks[@]}" </dev/null >/dev/null 2>&1 ); rc=$?
  if [ "$rc" -ne 0 ]; then rm -rf "$t"; VC_WHY="$p: the base's re-derive command exited $rc"; return 1; fi
  got=''
  _vc_under_dirs "$d" "$head" "$x" "$p" && [ -f "$x/$p" ] && [ ! -L "$x/$p" ] && got=$(git -C "$d" hash-object --no-filters -- "$x/$p" 2>/dev/null)
  rm -rf "$t"
  [ -n "$got" ] && [ "$got" = "$want" ] \
    || { VC_WHY="$p: the base's re-derive command does not reproduce the head's bytes (the PR's own lines differ from what the base derives)"; return 1; }
}
# vc_derived_carry <git-dir> <reviewed> <head> <base-ref> — the rule above. rc 0 only
# on proof; VC_DERIVED_APPLIES=1 when a declared file is in the PR's diff (so a caller
# reports this rule's VC_WHY, not a generic one).
vc_derived_carry() {
  local d="$1" reviewed="$2" head="$3" base="$4" mpt files f m tree c i ch
  VC_DERIVED_APPLIES=0; VC_WHY=''
  mpt=$(git -C "$d" merge-base "$base" "$head" 2>/dev/null) && [ -n "$mpt" ] || { VC_WHY="the merge point of the head and the base could not be found"; return 1; }
  vc_load_derived "$d" "$mpt" || { VC_WHY="$VC_DERIVED_FILE could not be read at the merge point"; return 1; }
  [ "${#VC_DERIVED_PATHS[@]}" -gt 0 ] || { VC_WHY="no re-derivable file is declared ($VC_DERIVED_FILE)"; return 1; }
  files=$( { git -C "$d" -c core.quotepath=off diff --name-only --no-renames --ignore-submodules=none "$base...$reviewed" -- || echo '"ERR'
             git -C "$d" -c core.quotepath=off diff --name-only --no-renames --ignore-submodules=none "$base...$head" -- || echo '"ERR'; } 2>/dev/null | sort -u)
  case $'\n'"$files" in *$'\n"'*) VC_WHY="the changed paths could not be listed, or one is a path git had to quote"; return 1 ;; esac
  [ -n "$files" ] || { VC_WHY="the PR's own diff is empty"; return 1; }
  while IFS= read -r f; do [ -n "$f" ] && vc_derived_index "$f" >/dev/null && VC_DERIVED_APPLIES=1; done <<EOF
$files
EOF
  [ "$VC_DERIVED_APPLIES" = 1 ] || { VC_WHY="the PR changes no declared re-derivable file"; return 1; }
  vc_rules_unmoved "$d" "$reviewed" "$head" "$base" \
    || { VC_WHY="what the head picked up from the base changes the gate's routing rules (or the derived list), or that could not be checked"; return 1; }
  git -C "$d" merge-base --is-ancestor "$reviewed" "$head" 2>/dev/null \
    || { VC_WHY="the reviewed commit is not an ancestor of the head (a rebase or an amend)"; return 1; }
  # Every commit after the review: a base merge that git reproduces outside the
  # declared files, or a commit that touches declared files only.
  c=$(git -C "$d" rev-list "$reviewed..$head" "^$base" -- 2>/dev/null) || { VC_WHY="the commits after the review could not be listed"; return 1; }
  [ -n "$c" ] || { VC_WHY="nothing moved after the review"; return 1; }
  for m in $c; do
    if git -C "$d" rev-parse -q --verify "${m}^2" >/dev/null 2>&1; then
      git -C "$d" rev-parse -q --verify "${m}^3" >/dev/null 2>&1 && { VC_WHY="${m:0:12} is an octopus merge"; return 1; }
      git -C "$d" merge-base --is-ancestor "${m}^2" "$base" 2>/dev/null || { VC_WHY="${m:0:12} merges something that is not the base"; return 1; }
      tree=$(git -C "$d" merge-tree --write-tree --no-messages "${m}^1" "${m}^2" 2>/dev/null | head -n 1)
      printf '%s' "$tree" | grep -Eq '^([0-9a-f]{40}|[0-9a-f]{64})$' || { VC_WHY="${m:0:12}: git merge-tree gave no tree"; return 1; }
      ch=$(git -C "$d" -c core.quotepath=off diff --name-only --no-renames --ignore-submodules=none "$tree" "$m" -- 2>/dev/null) || { VC_WHY="${m:0:12}: its tree could not be compared"; return 1; }
      case $'\n'"$ch" in *$'\n"'*) VC_WHY="${m:0:12}: a path git had to quote"; return 1 ;; esac
      # shellcheck disable=SC2086
      ( set -f; IFS=$'\n'; _vc_only_derived $ch ) || { VC_WHY="${m:0:12} is a base merge that changes more than git's own merge outside the declared files (a hand-resolved conflict or an evil merge)"; return 1; }
    else
      ch=$(git -C "$d" -c core.quotepath=off diff-tree --root --no-commit-id --name-only -r --no-renames "$m" -- 2>/dev/null) || { VC_WHY="${m:0:12}: its change could not be listed"; return 1; }
      case $'\n'"$ch" in *$'\n"'*) VC_WHY="${m:0:12}: a path git had to quote"; return 1 ;; esac
      [ -n "$ch" ] || { VC_WHY="${m:0:12} is an empty commit"; return 1; }
      ( set -f; IFS=$'\n'; _vc_only_derived $ch ) || { VC_WHY="${m:0:12} changes a file that is not declared re-derivable: a new commit needs a review"; return 1; }
    fi
  done
  vc_load_local "$d" "$mpt" || { VC_WHY="$VC_DOCS_LOCAL_FILE could not be read at the merge point"; return 1; }
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    if i=$(vc_derived_index "$f"); then
      vc_file_carries "$d" "$base...$reviewed" "$base...$head" "$f" 2>/dev/null && continue
      _vc_rederive "$d" "$head" "$mpt" "$f" "${VC_DERIVED_CMDS[$i]}" "${VC_DERIVED_INPUTS[$i]}" || return 1
    else
      vc_file_carries "$d" "$base...$reviewed" "$base...$head" "$f" || return 1
    fi
  done <<EOF
$files
EOF
  VC_WHY=''
}

# _vc_hunk_texts — the text after the second @@ of every hunk header, one per line,
# in order, each ending in `|`: $(...) strips trailing newlines, so without the
# sentinel a trailing EMPTY header text would vanish and two different sequences
# could compare equal (codex, #436). Moved from admin-merge-gate.sh
# hunk_header_texts, unchanged (1.0, conductor ruling 2026-12-11).
_vc_hunk_texts() {
  local l
  while IFS= read -r l; do
    case "$l" in "@@ "*) l="${l#@@ }"; printf '%s|\n' "${l#*@@}" ;; esac
  done
}
# vc_patch_id <git-dir> <old diff> <new diff> — 0 when both have equal, well-formed
# patch-ids and the same hunk-header texts. Moved from admin-merge-gate.sh
# nd_patch_id, unchanged. A patch-id is 40 (sha1) or 64 (sha256) hex; anything
# else, empty included, is not evidence of anything.
vc_patch_id() {
  local d="$1" old_pid new_pid
  old_pid=$(printf '%s\n' "$2" | git -C "$d" patch-id --verbatim 2>/dev/null) || return 1
  new_pid=$(printf '%s\n' "$3" | git -C "$d" patch-id --verbatim 2>/dev/null) || return 1
  old_pid="${old_pid%% *}"; new_pid="${new_pid%% *}"
  case "$old_pid" in *[!0-9a-f]*|'') return 1 ;; esac
  [ "${#old_pid}" -eq 40 ] || [ "${#old_pid}" -eq 64 ] || return 1
  [ "$old_pid" = "$new_pid" ] || return 1
  [ "$(printf '%s\n' "$2" | _vc_hunk_texts)" = "$(printf '%s\n' "$3" | _vc_hunk_texts)" ]
}

# vc_carry <git-dir> <reviewed> <head> <base-ref> — THE carry decision. The merge
# gate's no_delta_carry and the PR-open gate's covers() both call it, so they can
# never disagree on whether a review of <reviewed> covers <head> (conductor ruling
# 2026-12-11, closing the #766/UC3 gap: the opener used to carry a CODE file whose
# context moved in a hand-resolved base merge, which the merge gate refused).
# The rules, in order, exactly as admin-merge-gate.sh 1.26 ran them:
#   0. the routing rules did not move (vc_rules_unmoved), or nothing carries;
#   1. byte-identical: the own diffs (base...reviewed, base...head) are equal bytes;
#   2. patch-id: head is a pure merge update of reviewed AND the patch-ids and
#      hunk-header texts are equal (a clean shift of line numbers);
#   3. clean-merge: vc_clean_merge (records-only files may change context);
#   4. derived: vc_derived_carry (1.3, #863), tried wherever 2 or 3 refuses; its
#      own refusal is reported only when the PR changes a declared file.
# THE DIFF FORMAT IS PINNED (-U3 --no-renames --no-color --no-ext-diff --no-textconv
# --ignore-submodules=none --submodule=short): config cannot widen what matches.
# EMPTY NEVER CARRIES. Sets VC_RULE on a carry; on a refusal VC_WHY and VC_WHY_KIND
# (rules | io | pure | diff), so a caller can word its own message.
vc_carry() {
  local d="$1" reviewed="$2" head="$3" base="$4" old new orc nrc
  local fmt=(-U3 --no-renames --no-color --no-ext-diff --no-textconv --ignore-submodules=none --submodule=short)
  VC_RULE=''; VC_WHY=''; VC_WHY_KIND=io; VC_DERIVED_APPLIES=0
  [ -n "$reviewed" ] && [ -n "$head" ] && [ -n "$base" ] || { VC_WHY="nothing to compare"; return 1; }
  git -C "$d" cat-file -e "${reviewed}^{commit}" 2>/dev/null && git -C "$d" cat-file -e "${head}^{commit}" 2>/dev/null \
    && git -C "$d" cat-file -e "${base}^{commit}" 2>/dev/null || { VC_WHY="a commit is not fetched locally"; return 1; }
  if ! vc_rules_unmoved "$d" "$reviewed" "$head" "$base"; then
    VC_WHY_KIND=rules; VC_WHY="what the head picked up from the base changes the gate's routing rules, or that could not be checked"; return 1
  fi
  old=$(git -C "$d" diff "${fmt[@]}" "$base...$reviewed" 2>/dev/null); orc=$?
  new=$(git -C "$d" diff "${fmt[@]}" "$base...$head" 2>/dev/null); nrc=$?
  [ "$orc" -eq 0 ] && [ "$nrc" -eq 0 ] || { VC_WHY="an own diff could not be read"; return 1; }
  [ -n "$old" ] && [ -n "$new" ] || { VC_WHY="an own diff is empty (empty never carries)"; return 1; }
  if [ "$old" = "$new" ]; then VC_RULE=byte-identical; return 0; fi
  VC_WHY_KIND=pure
  if ! vc_pure_merge_update "$d" "$reviewed" "$head" "$base"; then
    _vc_try_derived "$d" "$reviewed" "$head" "$base" && return 0
    [ "${VC_DERIVED_APPLIES:-0}" = 1 ] && { VC_WHY_KIND=diff; return 1; }
    VC_WHY="the own diff changed and the head is not the reviewed commit plus clean merges of the base"; return 1
  fi
  if vc_patch_id "$d" "$old" "$new"; then VC_RULE=patch-id; return 0; fi
  VC_WHY_KIND=diff
  if vc_clean_merge "$d" "$reviewed" "$head" "$base"; then VC_RULE="clean-merge (docs)"; return 0; fi
  local why="$VC_WHY"
  _vc_try_derived "$d" "$reviewed" "$head" "$base" && return 0
  [ "${VC_DERIVED_APPLIES:-0}" = 1 ] || VC_WHY="$why"
  return 1
}
# _vc_try_derived — rule 4 for vc_carry: sets VC_RULE on a carry.
_vc_try_derived() {
  if vc_derived_carry "$@"; then VC_RULE="derived (re-derived at the base)"; return 0; fi
  return 1
}
