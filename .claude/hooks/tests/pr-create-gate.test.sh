#!/usr/bin/env bash
# pr-create-gate.sh (LCX 2.0k, #420) — no pull request opens before the codex
# review ran. Deterministic and offline: a throwaway git repo per case group, a
# fake `gh` that answers only `gh alias list`, and a stub declaration.sh in a
# COPY of the hooks for the owner override (never the live hooks, #491).
#
# Usage: bash .claude/hooks/tests/pr-create-gate.test.sh   (exit 0 = all pass)
set -u
HOOKS_DIR="${PRCREATE_HOOKS_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
PASS=0; FAIL=0
JQ=$(command -v jq 2>/dev/null) || JQ=""
if [ -z "$JQ" ]; then echo "FAIL [prcreate] this suite needs jq"; echo "prcreate tests: 0 passed, 1 failed"; exit 1; fi
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
# Windows: commands under test reach jq and the hook untranslated, and the
# hook's cwd is a native path (what the harness sends).
export MSYS2_ARG_CONV_EXCL='*'
native() { cygpath -m "$1" 2>/dev/null || printf '%s' "$1"; }
mkdir -p "$TMP/shim"
cat > "$TMP/shim/gh" <<'SHIM'
#!/bin/bash
[ "$1 $2" = "alias list" ] || { echo "fake gh: unmodelled call: $*" >&2; exit 1; }
[ -f "${GH_ALIASES:-/nonexistent}" ] || exit 1
cat "$GH_ALIASES"
SHIM
chmod +x "$TMP/shim/gh"; export PATH="$TMP/shim:$PATH"
if [ "$(command -v gh)" != "$TMP/shim/gh" ]; then echo "FAIL [prcreate] the fake gh does not resolve first"; echo "prcreate tests: 0 passed, 1 failed"; exit 1; fi
export HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/xdg" LETTUCE_STATE_DIR="$TMP/state"; mkdir -p "$HOME"
unset CLAUDE_CODE_SESSION_ID

ok()  { PASS=$((PASS+1)); }
bad() { FAIL=$((FAIL+1)); echo "FAIL [prcreate] $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | head -6 | sed 's/^/       | /'; }
HOOK="$HOOKS_DIR/pr-create-gate.sh"
# hook <want-exit> <command> <ere-on-stderr|-> <label>   (cwd: $R)
hook() {
  local err got
  err=$("$JQ" -nc --arg c "$2" --arg d "$(native "$R")" '{session_id:"7c7c7c7c-0000-0000-0000-000000000001",cwd:$d,tool_name:"Bash",tool_input:{command:$c}}' \
        | bash "$HOOK" 2>&1 >/dev/null); got=$?
  if [ "$got" -eq "$1" ] && { [ "$3" = - ] || printf '%s' "$err" | grep -Eq -- "$3"; }; then ok
  else bad "$4 — want exit $1${3:+ + /$3/}, got $got" "$err"; fi
}
gc() { git -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
# repo — a fresh repo: main (with the router at its base) and a branch feat
# that changes src/app.js. R is its path; BASE, HEAD1 the two commits.
repo() {
  R="$TMP/r$RANDOM$RANDOM"; mkdir -p "$R/.claude/hooks"; cd "$R" || exit 1
  git init -q -b main; git config core.autocrlf false
  cp "$HOOKS_DIR/route-from-diff.sh" "$HOOKS_DIR/route-table.tsv" .claude/hooks/
  mkdir -p src docs; printf 'base\n' > src/app.js; printf 'doc\n' > docs/a.md
  git add -A; gc commit -qm base; BASE=$(git rev-parse HEAD)
  git update-ref refs/remotes/origin/main "$BASE"
  git checkout -qb feat; printf 'base\nfeature\n' > src/app.js; git add -A; gc commit -qm feat
  HEAD1=$(git rev-parse HEAD)
  mkdir -p .git/lettuce
  cd "$TMP" || exit 1
}
# save <sha> <run> <mode> <from> <full-run> <resolves> [critical high verdict digest] — a 1.9 block, saved
# ${11} (LMZ F10): the codex field, default true.
save() {
  printf '<!-- CODEX-VERDICT v1\nroute: STANDARD FEATURE\ncodex: %s\ncritical: %s\nhigh: %s\nverifiers: 0\neffort: high\nsecurity_review: none\nexecutor: codex-review.js 1.9\nrun: %s\nmode: %s\nreviewed-from: %s\nfull-run: %s\nresolves: %s\nfindings-digest: %s\ntargetSHA: %s\nverdict: %s\n-->\n' \
    "${11:-true}" "${7:-0}" "${8:-0}" "$2" "$3" "$4" "$5" "$6" "${10:-d1d1d1d1d1d1d1d1d1d1}" "$1" "${9:-PASS}" > "$R/.git/lettuce/codex-verdict-$1-$2.txt"
}

# ════ 1. which commands open a PR ═════════════════════════════════════════════
repo
for c in 'gh pr create --base main --title x' 'gh pr new' 'git status && gh pr create -B main' \
         'echo "$(gh pr create)"' 'x=`gh pr create`' 'bash -c "gh pr create --fill"' "sh -lc 'gh pr create'" \
         'eval gh pr create' 'gh api repos/o/r/pulls -f title=x -f head=feat -f base=main' \
         'gh api -X POST /repos/o/r/pulls --input b.json' 'gh api --method=post repos/o/r/pulls' \
         'gh api graphql -f query="mutation{createPullRequest(input:{}){x}}"' \
         'curl -X POST https://api.github.com/repos/o/r/pulls -d @b' 'FOO=1 env BAR=2 gh pr create' \
         'command gh pr create' 'timeout 60 gh pr create' 'gh.exe pr create' '/usr/bin/gh pr create' \
         '${GH:-gh} pr create' 'hub pull-request -m x' 'gh -R o/r pr create' 'gh pr -R o/r create' \
         $'cat <<EOF\nx\nEOF\ngh pr create' 'true; gh pr create' 'gh pr create & wait'; do
  hook 2 "$c" "would open a pull request before the codex review ran" "REFUSE (no verdict): $c"
done
for c in 'gh pr view 5' 'gh pr list --search create' 'gh api repos/o/r/pulls' 'gh api repos/o/r/pulls/5' \
         'git commit -m "then gh pr create later"' \
         'gh issue create -t x' 'gh repo create x' \
         'echo gh pr create' "printf '%s' 'gh pr create'" '# gh pr create' 'gh pr merge 5 --squash' \
         'gh api -X POST repos/o/r/pulls/5/comments -f body=x' 'curl https://api.github.com/repos/o/r/pulls'; do
  hook 0 "$c" - "ALLOW (not a PR create): $c"
done
# LMZ F11 (/codex-review r2 on #859, a verified High): an UNQUOTED heredoc body runs
# its $(...) and backticks, so they are commands; a quoted or escaped one stays data.
for c in $'cat <<EOF\n$(gh pr create --fill)\nEOF' $'cat <<EOF\n`gh pr create`\nEOF' \
         $'cat <<-EOF\n\tx $(gh pr create) y\n\tEOF' $'cat <<EOF\n$(echo ")"; gh pr create)\nEOF' \
         $'cat <<EOF\n$(case a in a) gh pr create;; esac)\nEOF' $'cat <<EOF\ndon\x27t $(gh pr create)\nEOF' \
         $'git commit -F - <<EOF\nmsg\nEOF\ncat <<X\n$(gh pr new)\nX' $'cat <<EOF\n$(cat <<IN\n$(gh pr create)\nIN\n)\nEOF' \
         $'cat <<A <<B\nfirst\nA\n$(gh pr create)\nB' $'cat <<EO\\\nF\n$(gh pr create --fill)\nEOF' \
         $'cat <<\\\nEOF\n$(gh pr create)\nEOF'; do
  hook 2 "$c" "would open a pull request before the codex review ran" "REFUSE (F11, unquoted heredoc substitution): $c"
done
for c in $'git commit -F - <<EOF\nfix: $(date) build\nEOF'; do
  hook 0 "$c" - "ALLOW (F11: a harmless substitution): $c"
done
_many=$'cat <<EOF\n'; for _i in $(seq 1 33); do _many="$_many\$(date) "; done; _many="$_many"$'\nEOF'
hook 2 "$_many" "would open a pull request before the codex review ran" "REFUSE (F11): more substitutions in one heredoc than the hook reads"
# LMZ #709 (/codex-review r4 on #859, a verified High; lettuce-codex#709): bash 5.3
# runs `${ cmd; }` and `${| cmd; }` (a `${` then a space, tab, newline or `|`), at
# top level, in double quotes and in an unquoted heredoc. A substitution nested in a
# ${…} parameter expansion or a $((…)) runs too. All were allowed before this fix.
for c in 'x=${ gh pr create --fill; }' 'x=${| gh pr create --fill; }' $'x=${\tgh pr create; }' \
         $'x=${\ngh pr create --fill\n}' 'echo "${ gh pr create --fill; }"' \
         $'cat <<EOF\n${ gh pr create --fill; }\nEOF' $'cat <<EOF\n${| gh pr create; }\nEOF' \
         'echo ${x:-$(gh pr create --fill)}' 'echo ${x:-`gh pr create`}' 'echo ${x:-${ gh pr create; }}' \
         'echo $(( $(gh pr create --fill | wc -l) ))' 'echo "$(( $(gh pr create | wc -l) ))"'; do
  hook 2 "$c" "would open a pull request before the codex review ran" "REFUSE (#709, bash 5.3 funsub or a nested substitution): $c"
done
for c in 'echo ${x} ${x:-y} ${#x} ${x%%.*} "${x:-y}" ${x/a/b}' \
         'echo $(( 1 + 2 ))' 'x=${ date; }; echo "$x"' 'gh pr view ${ echo 5; }' 'echo ${x:-$(date)}'; do
  hook 0 "$c" - "ALLOW (#709: plain parameter expansion, a harmless funsub): $c"
done
# LMZ #709 round 6 (Charles: "fix it here and then do round 6"): FAIL-CLOSED ON ANY
# MENTION, superseding opener parsing. Round 5 split an opener with a backslash-
# newline (`$\` + newline + `(gh pr create)`), the third spelling in three rounds.
# Every heredoc body (quoted delimiter or not: `bash <<'EOF'` runs one) and the text
# after a `<<<` is normalized (backslash-newline joined, backslashes and quotes
# dropped) and refused when it names a PR create. KNOWN COST: a body that only
# MENTIONS one is refused too; pass such text with --body-file <file>.
# New cases (each allowed by the pre-rule file):
for c in $'cat <<EOF\n$\\\n(gh pr create --fill)\nEOF' $'cat <<EOF\ng\\h pr create\nEOF' \
         $'bash <<\x27EOF\x27\ngh pr -R o/r create --fill\nEOF' $'sh <<"EOF"\ngh pr --repo o/r create\nEOF' \
         "cat <<<'gh pr create --fill'" "bash <<<'gh pr -R o/r create'" \
         $'cat <<EOF\n$\\\n{ gh pr create; }\nEOF' $'cat <<EOF\n$\\\n(gh api repos/o/r/pulls -f head=x)\nEOF' \
         $'sh <<\x27EOF\x27\ng${x}h pr -R o/r create\nEOF' $'cat <<EOF\n$\\\n(gh api graphql -f query=createPullRequest)\nEOF' \
         $'cat <<EOF\n$\\\n(g${x}h pr -R o/r create)\nEOF' $'cat <<EOF\n$\\\n(g$(true)h pr create)\nEOF'; do
  hook 2 "$c" "would open a pull request before the codex review ran" "REFUSE (#709 r6, a body that names a PR create): $c"
done
# Flipped by the rule (were ALLOW as data; now refused, the documented cost):
for c in $'git commit -F - <<EOF\ngh pr create\nEOF' $'git commit -F - <<-\x27EOF\x27\n\tgh pr create\n\tEOF' \
         $'cat <<\x27EOF\x27\n$(gh pr create)\nEOF' $'cat <<"EOF"\n`gh pr create`\nEOF' $'cat <<E\\OF\n$(gh pr create)\nEOF' \
         $'cat <<EOF\n\\$(gh pr create)\nEOF' $'cat <<\x27EOF\x27\n${ gh pr create --fill; }\nEOF' $'cat <<EOF\n\\${ gh pr create; }\nEOF'; do
  hook 2 "$c" "would open a pull request before the codex review ran" "REFUSE (#709 r6 cost, a body that only mentions a PR create): $c"
done
# Ordinary bodies with no PR-create mention stay allowed (whole words only:
# github, highlight and created are not gh or create).
for c in $'cat <<\x27EOF\x27\nhello world\nEOF' $'git commit -F - <<EOF\nfix: tidy the docs\nEOF' "cat <<<'plain text'" \
         $'cat <<EOF\nthe github highlight: the pr was created\nEOF' $'gh pr comment 5 --body-file - <<EOF\nsee gh pr view 5\nEOF'; do
  hook 0 "$c" - "ALLOW (#709 r6: a body that names no PR create): $c"
done
# LMZ #709 round 7 (Charles: "Fix here"; lettuce-codex#709/#710): every backslash-
# newline is JOINED before any parsing, as bash joins it before it reads operators.
# r6 (cxr-71dffc7a93554634e557): `cat <\` + newline + `<EOF` is a heredoc the parser
# never registered. Each REFUSE case below is allowed by the pre-join file.
for c in $'cat <\\\n<EOF\ndon\x27t $(gh pr create --fill)\nEOF' $'cat <<\\\n<\x27gh pr create --fill\x27' \
         $'cat <\\\n<-EOF\n\tdon\x27t $(gh pr create)\n\tEOF' $'cat <\\\n<EO\\\nF\ndon\x27t $(gh pr create)\nEOF' \
         $'cat <\\\n<EOF\ndon\x27t gh pr -R o/r create\nEOF' $'sh <\\\n<<\x27gh pr -R o/r create\x27'; do
  hook 2 "$c" "would open a pull request before the codex review ran" "REFUSE (#709 r7, a split operator joined first): $c"
done
# A split command name at top level, and a comment that ends in a backslash (bash
# does not join a comment, so gh runs on the next line: ambiguous, refused).
for c in $'g\\\nh pr create --fill' $'# note \\\ngh pr -R o/r create'; do
  hook 2 "$c" "would open a pull request before the codex review ran" "REFUSE (#709 r7, split name / comment continuation): $c"
done
# Ordinary multi-line commands with continuations stay allowed.
for c in $'docker compose \\\n  up -d content emails' $'git log \\\n  --oneline -5' $'gh pr view 5 \\\n  --json title' \
         $'# a note \\\nls -la'; do
  hook 0 "$c" - "ALLOW (#709 r7: an ordinary backslash continuation): $c"
done
# codex on the 2.0k full round: splices, case, expansion, interpreters, files, clients.
for c in "g'h' pr create" 'g\h pr create' 'GH.EXE PR CREATE' 'gh PR Create' 'x=; gh pr c${x}reate' \
         'p=pulls; gh api repos/o/r/$p -f title=x' '$(printf gh) pr create' 'echo $(echo gh) pr create | xargs' \
         $'bash <<\'EOF\'\ngh pr create\nEOF' "printf '%s\\n' 'gh pr create' | bash" 'pwsh -EncodedCommand ZwBoAA==' \
         'gh api graphql --input mutation.json' 'gh api graphql -f query=@mutation.graphql' 'gh api graphql -F query=@m.graphql' \
         'curl -d@body.json https://api.github.com/repos/o/r/pulls' 'curl -Ftitle=x https://api.github.com/repos/o/r/pulls' \
         'http POST https://api.github.com/repos/o/r/pulls title=x' 'http https://api.github.com/repos/o/r/pulls title=x head=feat base=main' \
         'gh api -X $M repos/o/r/pulls'; do
  hook 2 "$c" "would open a pull request before the codex review ran" "REFUSE (2.0k bypass class): $c"
done
# the fix-only check on 08881ca: a directory change by wrapper, a cut-off action,
# an expanded GraphQL query, a request config, opaque stdin
for c in 'env -C ../other gh pr create' 'env --chdir=../other gh pr create' 'gh pr "$(printf create)"' \
         'gh "$(printf pr)" create' 'Q=$(cat m.graphql); gh api graphql -f query="$Q"' 'gh api graphql -F query="$(cat m.graphql)"' \
         'curl -K pr.cfg' 'curl --config=pr.cfg' 'base64 -d payload | bash' 'cat x | sh'; do
  hook 2 "$c" "would open a pull request before the codex review ran" "REFUSE (fix-only 08881ca class): $c"
done
# the fix-only check on c2e2447: quoted pair words after a substitution, globs,
# HTTPie's implicit POST (raw body, piped stdin)
for c in '$(printf gh) "pr" "create"' 'gh pr cr{e,}ate' 'gh pr creat?' \
         $'http --raw \'{"title":"x"}\' https://api.github.com/repos/o/r/pulls' \
         'printf x | http https://api.github.com/repos/o/r/pulls' 'xh https://api.github.com/repos/o/r/pulls'; do
  hook 2 "$c" "would open a pull request before the codex review ran" "REFUSE (fix-only c2e2447 class): $c"
done
hook 0 'http GET https://api.github.com/repos/o/r/pulls' - "ALLOW: an explicit HTTPie GET of the pulls list"
for c in 'gh --version' 'gh pr' 'gh pr --help' $'bash <<\'EOF\'\necho hi\nEOF' 'curl -k https://example.com'; do
  hook 0 "$c" - "ALLOW (no PR, nothing opaque): $c"
done
for c in 'bash scripts/test.sh' 'python3 tools/x.py' 'node -e "console.log(1)"'; do
  hook 0 "$c" - "ALLOW (an interpreter or client with no PR words, or a GET): $c"
done
# A gh alias that expands to pr create is one; an unknown subcommand with an
# unreadable alias list counts as one (fail closed); a harmless alias does not.
printf 'pc: pr create --fill\nco: pr checkout\npw: pr   Create\n' > "$TMP/aliases"; export GH_ALIASES="$TMP/aliases"
hook 2 'gh pc' 'gh pc \(an alias that opens a PR\)' "REFUSE: an alias that expands to pr create"
hook 0 'gh co 5' - "ALLOW: an alias that does not"
hook 2 'gh pw' 'an alias that opens a PR' "REFUSE: an alias with spacing and case variation (codex 2.0k advisory)"
# Fix-only check 10: the alias name was built into a sed program, so a crafted
# subcommand ran code inside the hook. The name is now a literal prefix.
rm -f "$TMP/pwned"
hook 0 "gh 'x//p;e touch $TMP/pwned;#'" - "ALLOW, and run nothing: an alias name that is a sed program"
[ ! -e "$TMP/pwned" ] && ok || bad "an alias name ran code inside the hook (sed e command)"
hook 0 "gh 'p.'" - "ALLOW: an alias name with a regex metacharacter matches only itself (not pc:)"
unset GH_ALIASES
hook 2 'gh pc' 'an alias that opens a PR' "REFUSE: an unknown subcommand whose alias list cannot be read"

# ════ 2. the saved verdict ════════════════════════════════════════════════════
PC='gh pr create --base main --title x'
repo
hook 2 "$PC" 'no saved CLEAN codex verdict covers' "REFUSE: nothing saved"
save "$HEAD1" cxr-00000000000000a1 full "$BASE" none 0
hook 0 "$PC" 'codex verdict on file: run cxr-00000000000000a1 \(full\) PASS' "ALLOW: a clean full round saved for the head"
repo; save "$HEAD1" cxr-00000000000000a1 full "$BASE" none 0 0 1 BLOCK
hook 2 "$PC" 'no saved CLEAN codex verdict covers the head' "REFUSE: only a BLOCK saved"
repo; save "$HEAD1" cxr-00000000000000a1 full "$BASE" none 0 0 0 PASS
sed -i 's/^codex: true/codex: false/' "$R"/.git/lettuce/*.txt
hook 2 "$PC" 'no saved CLEAN' "REFUSE: a block that says codex did not run"
repo; save "$HEAD1" cxr-00000000000000a1 full "$BASE" none 0 0 0 PASS
sed -i 's/^targetSHA: .*/targetSHA: abc123/' "$R"/.git/lettuce/*.txt
hook 2 "$PC" 'no saved' "REFUSE: a short targetSHA is no commit id"
# The base moved on in another file and was merged in: the saved review of the
# pre-merge head covers the merged head (its own diff is byte-identical).
repo; save "$HEAD1" cxr-00000000000000a1 full "$BASE" none 0
cd "$R"; git checkout -q main; printf 'more\n' > docs/b.md; git add -A; gc commit -qm moved; git update-ref refs/remotes/origin/main HEAD
git checkout -q feat; gc merge -q --no-edit main; cd "$TMP"
hook 0 "$PC" 'covers [0-9a-f]{12}' "ALLOW: a saved review of the pre-merge head carries across a clean base merge"
# A new commit after the review is not covered.
cd "$R"; printf 'base\nfeature\nmore\n' > src/app.js; gc commit -qam more; cd "$TMP"
hook 2 "$PC" 'no saved CLEAN codex verdict covers the head' "REFUSE: a commit after the reviewed head is not covered"
# THE CLEAN-MERGE RULE ([MQ-1] PR A, lib-verdict-carry.sh). The base edits a CONTEXT
# line of the PR's own hunk and is merged in cleanly: the own diff is no longer
# byte-identical. In a docs/orchestration/ file that is still covered; in a code
# file it is not. ctxcase <file> <want> <label>
ctxcase() {
  local f="$1" want="$2" label="$3" rv
  repo; cd "$R"; git checkout -q main; mkdir -p "$(dirname "$f")"
  awk 'BEGIN{for(i=1;i<=20;i++)print "L"i}' > "$f"; git add -A; gc commit -qm seed; git update-ref refs/remotes/origin/main HEAD
  git checkout -q feat; gc merge -q --no-edit main
  awk '{if($0=="L15")$0="PR"}1' "$f" > f.tmp && mv f.tmp "$f"; gc commit -qam pr; rv=$(git rev-parse HEAD)
  git checkout -q main; awk '{if($0=="L13")$0="L13-from-main"}1' "$f" > f.tmp && mv f.tmp "$f"; gc commit -qam ctx
  git update-ref refs/remotes/origin/main HEAD; git checkout -q feat; gc merge -q --no-edit main
  [ "$(git rev-parse HEAD^2)" = "$(git rev-parse main)" ] || bad "ctxcase fixture: the head is not a clean merge of main ($label)"
  cd "$TMP"; save "$rv" cxr-00000000000000c1 full "$BASE" none 0
  if [ "$want" = 0 ]; then hook 0 "$PC" 'covers [0-9a-f]{12}' "$label"
  else hook 2 "$PC" 'no saved CLEAN codex verdict covers the head' "$label"; fi
}
ctxcase docs/orchestration/D.md 0 "ALLOW: a docs file whose context changed in a clean base merge is covered (clean-merge rule)"
# UC3, conductor ruling 2026-12-11: the opener runs the merge gate's own rule
# (lib-verdict-carry.sh vc_carry), so a CODE file whose context moved in a clean
# base merge is NOT covered here either. 1.3 carried it (#766, prslot_same_change)
# and the merge gate refused it, so a PR could open on a review the merge would
# reject. verdict-carry.test.sh §16 proves the two gates agree shape by shape.
ctxcase src/c.js 2 "REFUSE (UC3): a CODE file whose context moved in a clean base merge is not covered, as at merge time"
# FIX-ONLY: chained to a saved full round on its reviewed-from.
repo; save "$HEAD1" cxr-00000000000000a1 full "$BASE" none 0 0 1 BLOCK
cd "$R"; printf 'base\nfixed\n' > src/app.js; gc commit -qam fix; H2=$(git rev-parse HEAD); cd "$TMP"
save "$H2" cxr-00000000000000f1 fix-only "$HEAD1" cxr-00000000000000a1 1
hook 0 "$PC" 'full round cxr-00000000000000a1 .* \+ a clean fix-only check' "ALLOW: full round (BLOCK) + a clean fix-only check chained to it"
# 1.7 (#868): codex-review.js 2.6's fix-only check after a base merge stamps
# merged-base. It counts only when that commit is on the PR's base and does not hold
# the full-round head (fix-only check 2 on #868, a verified High).
# save26 <merged-base> <same args as save>: the 2.6 shape, one line before targetSHA.
save26() { local mb=$1; shift; save "$@"; sed -i "s/^targetSHA: /merged-base: $mb\\ntargetSHA: /" "$R/.git/lettuce/codex-verdict-$1-$2.txt"; }
rm -f "$R"/.git/lettuce/*f1.txt
save26 "$BASE" "$H2" cxr-00000000000000f1 fix-only "$HEAD1" cxr-00000000000000a1 1
grep -qx "merged-base: $BASE" "$R/.git/lettuce/codex-verdict-$H2-cxr-00000000000000f1.txt" && ok || bad "save26 wrote no merged-base line"
hook 0 "$PC" 'full round cxr-00000000000000a1 .* \+ a clean fix-only check' "ALLOW (#868): a 2.6 fix-only check whose merged base is on the PR's base"
save26 "$HEAD1" "$H2" cxr-00000000000000f1 fix-only "$HEAD1" cxr-00000000000000a1 1
hook 2 "$PC" 'merged-base [0-9a-f]{12} is not on' "REFUSE (#868): a 2.6 fix-only check whose merged base is the PR's own commit"
# (the full round on #868's merged head, a verified High) The ancestry is the REAL
# graph: a side commit grafted under the base by a replacement ref, or by a grafts
# file, is still not on it; a shallow clone is refused.
cd "$R"; XS=$(gc commit-tree "$BASE^{tree}" -m side); git replace --graft "$BASE" "$XS" 2>/dev/null
git merge-base --is-ancestor "$XS" refs/remotes/origin/main && ! git merge-base --is-ancestor "$HEAD1" "$XS" && ok || bad "graft fixture: the replacement does not put the side commit under origin/main for plain git"
cd "$TMP"; rm -f "$R"/.git/lettuce/*f1.txt
save26 "$XS" "$H2" cxr-00000000000000f1 fix-only "$HEAD1" cxr-00000000000000a1 1
hook 2 "$PC" 'merged-base [0-9a-f]{12} is not on' "REFUSE (#868 r7): a side commit grafted under the base by a replacement ref is not on it"
cd "$R"; git replace -d "$BASE" >/dev/null 2>&1; printf '%s %s\n' "$BASE" "$XS" > .git/info/grafts; cd "$TMP"
hook 2 "$PC" 'merged-base [0-9a-f]{12} is not on' "REFUSE (#868 r7): ...nor by a grafts file"
rm -f "$R/.git/info/grafts" "$R"/.git/lettuce/*f1.txt
save26 "$BASE" "$H2" cxr-00000000000000f1 fix-only "$HEAD1" cxr-00000000000000a1 1
printf '%s\n' "$BASE" > "$R/.git/shallow"
hook 2 "$PC" 'merged-base [0-9a-f]{12} is not on' "REFUSE (#868 r7): a shallow clone cannot show the merged base does not hold the full-round head"
rm -f "$R/.git/shallow"
rm -f "$R"/.git/lettuce/*f1.txt
save26 "$BASE" "$H2" cxr-00000000000000f1 full "$HEAD1" none 0
hook 2 "$PC" 'no saved CLEAN' "REFUSE (#868): the 2.6 shape is a fix-only check's only; a full block with merged-base counts for nothing"
rm -f "$R"/.git/lettuce/*f1.txt
save "$H2" cxr-00000000000000f1 fix-only "$HEAD1" cxr-00000000000000a1 1
rm -f "$R"/.git/lettuce/*a1.txt
hook 2 "$PC" 'fix-only, no saved full round' "REFUSE: a fix-only check whose full round is not saved"
save "$HEAD1" cxr-00000000000000a1 full "$BASE" none 0 0 1 BLOCK e0e0e0e0e0e0e0e0e0e0
hook 2 "$PC" 'fix-only, no saved full round' "REFUSE: a fix-only check whose findings-digest is not the full round's (#420, codex 2.0k)"
save "$HEAD1" cxr-00000000000000a1 full "$BASE" none 0 1 1 BLOCK
hook 2 "$PC" 'no saved CLEAN' "REFUSE: a fix-only check that resolves fewer findings than the full round confirmed"
save "$HEAD1" cxr-00000000000000a1 full "$BASE" none 0 0 1 BLOCK
save "$H2" cxr-00000000000000f1 fix-only "$H2" cxr-00000000000000a1 1
hook 2 "$PC" 'no saved CLEAN' "REFUSE: a fix-only check not anchored at the full round's head"
# LMZ F10 (/codex-review r1 on #859, a verified High): a full round in which codex
# did NOT run confirmed nothing (critical 0, high 0, the digest of no findings), so
# a clean fix-only check resolving 0 matched it on every count. It anchors nothing.
rm -f "$R"/.git/lettuce/*.txt
save "$HEAD1" cxr-00000000000000a1 full "$BASE" none 0 0 0 BLOCK d1d1d1d1d1d1d1d1d1d1 false
save "$H2" cxr-00000000000000f1 fix-only "$HEAD1" cxr-00000000000000a1 0
hook 2 "$PC" 'fix-only, no saved full round with codex: true' "REFUSE (F10): a codex:false full round + a trivial commit + a clean fix-only check"
save "$HEAD1" cxr-00000000000000a1 full "$BASE" none 0 0 0 BLOCK d1d1d1d1d1d1d1d1d1d1 true
hook 0 "$PC" 'full round cxr-00000000000000a1 .* \+ a clean fix-only check' "ALLOW (F10 control): the same chain once the full round's codex ran"
# The head named by --head is the one checked.
repo; save "$HEAD1" cxr-00000000000000a1 full "$BASE" none 0
cd "$R"; git checkout -qb other main; cd "$TMP"
hook 0 "gh pr create --base main --head feat" 'covers [0-9a-f]{12}' "ALLOW: --head names the reviewed branch"
hook 2 "gh pr create --base main" 'no saved CLEAN|share no|covers' "REFUSE: the current branch has no review"
# EACH PR command's own head (the fix-only check on 3597667, a verified High):
# two creates on one line are two PRs, and both heads are checked; an earlier
# command's head= never stands in for a later create's.
cd "$R"; git checkout -q -b unrev main; printf 'base\nunreviewed\n' > src/app.js; gc commit -qam unrev; cd "$TMP"
TWO='gh pr create --base main --head unrev --title a; gh pr create --base main --head feat --title b'
hook 2 "$TWO" 'no saved CLEAN codex verdict covers' "REFUSE: two creates, the unreviewed head first"
hook 2 'gh pr create --base main --head feat --title b; gh pr create --base main --head unrev --title a' 'no saved CLEAN codex verdict covers' "REFUSE: two creates, the unreviewed head last"
hook 0 'gh pr create --base main --head feat --title a && gh pr create --base main --head feat --title b' 'covers' "ALLOW: two creates, both on the reviewed head"
hook 2 'gh api repos/o/r/pulls/5 -f head=feat; gh pr create --base main' 'no saved CLEAN codex verdict covers' "REFUSE: an earlier gh api head= does not set the later create's head"
hook 2 'gh pr create --base main --head feat --title a; gh pc' 'no saved CLEAN codex verdict covers' "REFUSE: a create with a reviewed head, then a hit with no head (checked at the current branch)"
# The mutant: the single global check (only the last command's head) comes back.
# The two-creates case above must catch it, so the mutant must let it through.
MUT="$TMP/mut-hooks"; cp -R "$HOOKS_DIR" "$MUT"
sed 's/for ((_ti = 0; /for ((_ti = ${#PC_THEAD[@]} - 1; /' "$HOOKS_DIR/pr-create-gate.sh" > "$MUT/pr-create-gate.sh"
if cmp -s "$HOOKS_DIR/pr-create-gate.sh" "$MUT/pr-create-gate.sh"; then bad "MUTANT (last-head-only): the mutation did not apply"
else
  HOOK0=$HOOK; HOOK="$MUT/pr-create-gate.sh"
  hook 0 "$TWO" - "MUTANT (last-head-only) lets the unreviewed first create through, so the REFUSE above catches it"
  HOOK=$HOOK0
fi
# Line continuations are joined the way bash joins them (fix-only check 6, a
# verified High): `g\<newline>h` runs gh, and the screen read it as `g h`.
# The current branch is `unrev`, which has no verdict.
SPLICE=$'g\\\nh pr create --base main --title a'
hook 2 "$SPLICE" 'no saved CLEAN codex verdict covers' "REFUSE: gh spliced by a line continuation (g\\<nl>h)"
hook 2 $'gh pr \\\ncreate --base main --title a' 'no saved CLEAN codex verdict covers' "REFUSE: a continuation before create (gh pr \\<nl>create)"
hook 2 $'gh \\\npr create --base main --title a' 'no saved CLEAN codex verdict covers' "REFUSE: a continuation before pr (gh \\<nl>pr create)"
hook 2 $'echo x\\\\\ngh pr create --base main --title a' 'no saved CLEAN codex verdict covers' "REFUSE: an escaped backslash keeps its newline a separator (x\\\\<nl>gh is two commands)"
hook 0 $'gh pr create \\\n  --base main --head feat \\\n  --title a' 'covers' "ALLOW: a multi-line create on the reviewed head (control)"
# The mutant: the screen reads the unjoined command again. The splice must slip.
# Since #709 round 7 the whole command is joined first too, so the mutant also
# keeps the raw command there (J*) branch); with both joins gone the splice slips.
sed -e 's/printf .%s. "\$PC_J"/printf "%s" "$CMD"/' -e 's/J\*) CMD=\${_bsnl#J} ;;/J*) ;;/' "$HOOKS_DIR/pr-create-gate.sh" > "$MUT/pr-create-gate.sh"
if cmp -s "$HOOKS_DIR/pr-create-gate.sh" "$MUT/pr-create-gate.sh"; then bad "MUTANT (no-join): the mutation did not apply"
else
  HOOK0=$HOOK; HOOK="$MUT/pr-create-gate.sh"
  hook 0 "$SPLICE" - "MUTANT (no-join) lets the spliced gh through, so the REFUSE above catches it"
  HOOK=$HOOK0
fi
# #735: python/node/perl/ruby inline code is not shell. It is opaque, like a
# script file: allowed when the line names no PR command, refused when it does.
# The stdin refusal says why, and how to run the same read without it.
P735='python -I -c "import os; os.system('"'"'gh pr create --fill'"'"')"'
L735='python -c "import subprocess; subprocess.run(['"'"'g'"'"'+'"'"'h'"'"','"'"'pr'"'"','"'"'create'"'"'])"'
hook 2 "$P735" 'an interpreter running code this hook cannot read' "REFUSE (#735): python -c naming the PR command in its code"
hook 2 "$L735" 'an interpreter running code this hook cannot read' "REFUSE (#735): python -c building the PR command as a list"
hook 0 'python -c "import json,sys; print(json.load(open(sys.argv[1])))" journal.json' - "ALLOW (#735): read-only python -c with a path argument"
hook 0 'git checkout pr-new-x && python tool.py' - "ALLOW (#735): a branch named pr-new-… beside a script is not a PR pair"
hook 2 'cat x | python' 'Not opening a PR\? This interpreter reads its code from stdin' "REFUSE (#735): stdin, with the truthful hint"
hook 2 'gh pr create --base main --title a' 'BLOCKED' "control: a real create carries no stdin hint"
_e=$("$JQ" -nc --arg c 'gh pr create --base main --title a' --arg d "$(native "$R")" '{session_id:"5e5e5e5e-0000-0000-0000-000000000001",cwd:$d,tool_name:"Bash",tool_input:{command:$c}}' | bash "$HOOK" 2>&1 >/dev/null)
case $_e in *'Not opening a PR'*) bad "the stdin hint printed for a real gh pr create" "$_e" ;; *) ok ;; esac
mut735() { # mut735 <label> <from> <to> <command> — the mutant must ALLOW what the original refuses
  local t; t=$(cat "$HOOKS_DIR/pr-create-gate.sh")
  [ "${t/"$2"/}" != "$t" ] || { bad "MUTANT ($1): anchor missing"; return; }
  printf '%s\n' "${t/"$2"/"$3"}" > "$MUT/pr-create-gate.sh"
  HOOK0=$HOOK; HOOK="$MUT/pr-create-gate.sh"
  hook 0 "$4" - "MUTANT ($1) lets it through, so the REFUSE above catches it"
  HOOK=$HOOK0
}
mut735 'python -c scanned as shell' 'python*|py|node|perl|ruby) PC_INTERP=1 ;;' 'python*|py|node|perl|ruby) [ $((k + 1)) -lt "$n" ] && pc_scan "${O[$((k + 1))]}" "$((PC_DEPTH + 1))" ;;' "$P735"
mut735 'no comma-joined pair' '[[ $1 =~ (^|[^a-z0-9_-])pr[[:space:]]*,[[:space:],]*(create|new)([^a-z0-9_-]|$) ]] && return 0' ':' "$L735"
# GraphQL from a file, hidden (fix-only check 7, a verified High): an expanded
# option in gh api graphql, and an alias onto api graphql with --input/-f.
XQ='opt=--input; gh api graphql $opt mutation.json'
hook 2 "$XQ" 'gh api graphql with an argument this hook cannot read' "REFUSE: an expanded option in gh api graphql"
hook 2 'gh api graphql "$opt" mutation.json' 'gh api graphql with an argument this hook cannot read' "REFUSE: a quoted expansion that is not a flag's value"
hook 2 'gh api graphql -H $h -f query=x' 'gh api graphql with an argument this hook cannot read' "REFUSE: an unquoted expansion as a header value (it can split into flags)"
hook 0 "gh api graphql -f query='{ viewer { login } }'" - "ALLOW: a plain GraphQL read query (control)"
hook 0 "gh api graphql -H \"Authorization: bearer \$T\" -f query='{ viewer { login } }'" - "ALLOW: a quoted expansion as a header value (control)"
printf 'gq: api graphql --input mutation.json\ngv: api graphql\nco: pr checkout\n' > "$TMP/aliases2"; export GH_ALIASES="$TMP/aliases2"
hook 2 'gh gq' 'an alias that opens a PR' "REFUSE: an alias onto api graphql --input"
hook 2 'gh gv --input m.json' 'an alias that opens a PR' "REFUSE: an alias onto api graphql, --input appended at the call"
hook 2 'gh gv -F query=@m.graphql' 'an alias that opens a PR' "REFUSE: an alias onto api graphql, -F appended at the call"
hook 0 'gh gv' - "ALLOW: an alias onto api graphql with no input or field (control)"
hook 0 'gh co 5' - "ALLOW: a harmless alias still allowed (control)"
# Mutants: drop each new rule; its REFUSE above must then pass the command.
sed 's/elif \[ "\$gq" = 1 \] && \[ "\$xp" = 1 \]/elif false/' "$HOOKS_DIR/pr-create-gate.sh" > "$MUT/pr-create-gate.sh"
if cmp -s "$HOOKS_DIR/pr-create-gate.sh" "$MUT/pr-create-gate.sh"; then bad "MUTANT (no-graphql-expansion): the mutation did not apply"
else
  HOOK0=$HOOK; HOOK="$MUT/pr-create-gate.sh"
  hook 0 "$XQ" - "MUTANT (no-graphql-expansion) lets the expanded option through, so the REFUSE above catches it"
  HOOK=$HOOK0
fi
sed 's/in api. .\*graphql\*)/in NO-SUCH-ALIAS)/' "$HOOKS_DIR/pr-create-gate.sh" > "$MUT/pr-create-gate.sh"
if cmp -s "$HOOKS_DIR/pr-create-gate.sh" "$MUT/pr-create-gate.sh"; then bad "MUTANT (no-graphql-alias): the mutation did not apply"
else
  HOOK0=$HOOK; HOOK="$MUT/pr-create-gate.sh"
  hook 0 'gh gq' - "MUTANT (no-graphql-alias) lets the alias through, so the REFUSE above catches it"
  HOOK=$HOOK0
fi
unset GH_ALIASES
# An attached head or base is read as gh reads it (fix-only check 8, a
# verified High): -Hunrev, -H=unrev, -dHunrev, --field=head=, -fhead=. The
# current branch is the reviewed feat; the named head is the unreviewed unrev.
cd "$R"; git checkout -q feat; git remote add origin https://github.com/o/r.git; cd "$TMP"
hook 2 'gh pr create --base main -Hunrev --title a' 'no saved CLEAN codex verdict covers' "REFUSE: an attached -H<head>"
hook 2 'gh pr create --base main -H=unrev --title a' 'no saved CLEAN codex verdict covers' "REFUSE: an attached -H=<head>"
hook 2 'gh pr create -dHunrev --base main --title a' 'no saved CLEAN codex verdict covers' "REFUSE: -H at the end of a boolean cluster (-dH<head>)"
hook 2 'gh pr create -d -H unrev -Bmain --title a' 'no saved CLEAN codex verdict covers' "REFUSE: a separate -H with an attached -B<base>"
hook 2 'gh api repos/o/r/pulls --field=head=unrev -f base=main -f title=a' 'no saved CLEAN codex verdict covers' "REFUSE: gh api --field=head=<head>"
hook 2 'gh api repos/o/r/pulls -fhead=unrev -fbase=main -ftitle=a' 'no saved CLEAN codex verdict covers' "REFUSE: gh api -fhead=<head>"
hook 2 'gh api repos/o/r/pulls -iFhead=unrev -F base=main' 'no saved CLEAN codex verdict covers' "REFUSE: gh api -F<field> at the end of a cluster (-iFhead=)"
# The whole class (the /hardhat audit after check 8): quoted spellings, every
# field flag spelling, and the base gh takes when none is named.
hook 2 "gh pr create --base main -H 'unrev' --title a" 'no saved CLEAN codex verdict covers' "REFUSE: a quoted detached -H value"
hook 2 'gh pr create --base main "-Hunrev" --title a' 'no saved CLEAN codex verdict covers' "REFUSE: a quoted attached -H<head>"
hook 2 'gh pr create --base main --head="unrev" --title a' 'no saved CLEAN codex verdict covers' "REFUSE: --head=\"<head>\""
hook 2 'gh api repos/o/r/pulls -F=head=unrev -f base=main' 'no saved CLEAN codex verdict covers' "REFUSE: gh api -F=head=<head>"
hook 2 'gh api repos/o/r/pulls -F head=unrev -f base=main' 'no saved CLEAN codex verdict covers' "REFUSE: gh api -F head=<head>"
hook 2 'gh api repos/o/r/pulls --raw-field head=unrev -f base=main' 'no saved CLEAN codex verdict covers' "REFUSE: gh api --raw-field head=<head>"
hook 2 'gh api repos/o/r/pulls --raw-field=head=unrev -f base=main' 'no saved CLEAN codex verdict covers' "REFUSE: gh api --raw-field=head=<head>"
hook 2 'gh api -XPOST repos/o/r/pulls -F head=unrev' 'no saved CLEAN codex verdict covers' "REFUSE: gh api -XPOST with -F head=<head>"
cd "$R"; git config branch.feat.gh-merge-base nosuch; cd "$TMP"
hook 2 'gh pr create --title a' "base 'origin/nosuch' does not resolve" "REFUSE: no --base reads the branch's gh-merge-base, as gh does"
hook 0 'gh pr create --base main --title a' 'covers' "ALLOW: an explicit --base wins over gh-merge-base (control)"
sed 's/PC_BASE=\$(G config --get "branch.\$BR.gh-merge-base" 2>\/dev\/null) || PC_BASE=../PC_BASE=/' "$HOOKS_DIR/pr-create-gate.sh" > "$MUT/pr-create-gate.sh"
if cmp -s "$HOOKS_DIR/pr-create-gate.sh" "$MUT/pr-create-gate.sh"; then bad "MUTANT (no-gh-merge-base): the mutation did not apply"
else
  HOOK0=$HOOK; HOOK="$MUT/pr-create-gate.sh"
  hook 0 'gh pr create --title a' - "MUTANT (no-gh-merge-base) reads main instead, so the REFUSE above catches it"
  HOOK=$HOOK0
fi
cd "$R"; git config --unset branch.feat.gh-merge-base; cd "$TMP"
hook 0 'gh pr create -Bmain -Hfeat -b "a body" -t a' 'covers' "ALLOW: attached -B/-H on the reviewed head; -b is the body, not the base (control)"
hook 0 'gh api repos/o/r/pulls -fhead=feat -fbase=main -ftitle=a' 'covers' "ALLOW: gh api -fhead= on the reviewed head (control)"
# Mutants: drop each attached-form reader; its REFUSE above must then pass.
sed 's/pc_cluster "\$v" dfwe || continue/continue/' "$HOOKS_DIR/pr-create-gate.sh" > "$MUT/pr-create-gate.sh"
if cmp -s "$HOOKS_DIR/pr-create-gate.sh" "$MUT/pr-create-gate.sh"; then bad "MUTANT (no-attached-head): the mutation did not apply"
else
  HOOK0=$HOOK; HOOK="$MUT/pr-create-gate.sh"
  hook 0 'gh pr create --base main -Hunrev --title a' - "MUTANT (no-attached-head) lets -Hunrev through, so the REFUSE above catches it"
  HOOK=$HOOK0
fi
sed 's/f|F) fields=1; pc_field "\$PC_CV" ;;/f|F) fields=1 ;;/' "$HOOKS_DIR/pr-create-gate.sh" > "$MUT/pr-create-gate.sh"
if cmp -s "$HOOKS_DIR/pr-create-gate.sh" "$MUT/pr-create-gate.sh"; then bad "MUTANT (no-attached-field): the mutation did not apply"
else
  HOOK0=$HOOK; HOOK="$MUT/pr-create-gate.sh"
  hook 0 'gh api repos/o/r/pulls -fhead=unrev -fbase=main -ftitle=a' - "MUTANT (no-attached-field) lets -fhead=unrev through, so the REFUSE above catches it"
  HOOK=$HOOK0
fi
# The worktree's common dir holds the saved block too.
repo; cd "$R"; WT="$TMP/wt$RANDOM"; git checkout -q main; git worktree add -q "$(native "$WT")" feat; cd "$TMP"
save "$HEAD1" cxr-00000000000000a1 full "$BASE" none 0
R0=$R; R=$WT; hook 0 "$PC" 'covers [0-9a-f]{12}' "ALLOW: a block saved in the main checkout's .git/lettuce, from a worktree"; R=$R0
# codex-review.js 2.5 (#717): THE RUN SAVES ITS OWN BLOCK. The executor's own save
# command (CODEX-VERDICT-SAVE-PURE), run in a linked worktree, writes a file this
# gate accepts, with no hand write. Node-gated: the builder is JavaScript.
NODE=""; for _c in node node.exe; do command -v "$_c" >/dev/null 2>&1 && "$_c" -e '' >/dev/null 2>&1 && { NODE=$_c; break; }; done
CXJS="$HOOKS_DIR/../workflows/codex-review.js"
if [ -n "$NODE" ] && [ -f "$CXJS" ]; then
  repo; cd "$R"; WT="$TMP/wt$RANDOM"; git checkout -q main; git worktree add -q "$(native "$WT")" feat; cd "$TMP"
  SVJ="$TMP/save-slice.cjs"
  awk '/CODEX-VERDICT-SAVE-PURE-START/{f=1;next} /CODEX-VERDICT-SAVE-PURE-END/{f=0} f' "$CXJS" > "$SVJ"
  cat >> "$SVJ" <<'SVEOF'
const [sha, base] = process.argv.slice(2)
// A real block's route label. (A label that spells a merge command makes the merge
// gate refuse the save, which fails safe; see cxPrintfBArg.) Shell metacharacters in
// it are escaped, so the line holds none: `;` and `$(` here must not trip a hook.
const block = '<!-- CODEX-VERDICT v1\nroute: STANDARD FEATURE; $(x) `y`\ncodex: true\ncritical: 0\nhigh: 0\nverifiers: 0\neffort: high\n' +
  'security_review: none\nexecutor: codex-review.js 2.5\nrun: cxr-00000000000000e1\nmode: full\nreviewed-from: ' + base +
  '\nfull-run: none\nresolves: 0\nfindings-digest: d1d1d1d1d1d1d1d1d1d1\ntargetSHA: ' + sha + '\nverdict: PASS\n-->'
process.stdout.write(cxVerdictSaveCmd(block, sha) || 'exit 9')
SVEOF
  # native(): this suite sets MSYS2_ARG_CONV_EXCL='*', so a Windows node or jq given a
  # /tmp or /c/ path gets it raw and cannot open it.
  "$NODE" "$(native "$SVJ")" "$HEAD1" "$BASE" > "$TMP/save.cmd"
  # GATE-CLEAN: the SAVE lane runs this command through the Bash tool, so EVERY
  # PreToolUse Bash hook canon registers sees it first. Its first live run (this
  # PR's own review) was refused by admin-merge-gate.sh's #809 screen, which read
  # its `trap` string. Each registered hook must allow it.
  SVJSON=$("$JQ" -nc --rawfile c "$(native "$TMP/save.cmd")" --arg d "$(native "$WT")" '{session_id:"7c7c7c7c-0000-0000-0000-000000000002",cwd:$d,tool_name:"Bash",tool_input:{command:$c}}')
  SVHOOKS=$("$JQ" -r '.hooks.PreToolUse[] | select(.matcher | test("(^|\\|)Bash(\\||$)")) | .hooks[].command' "$(native "$HOOKS_DIR/settings-fragment.json")" | tr -d '\r')
  [ -n "$SVHOOKS" ] && ok || bad "#717 gate-clean: no PreToolUse Bash hooks read from settings-fragment.json (the check below would check nothing)"
  while IFS= read -r _h; do
    [ -n "$_h" ] || continue
    _s=$(printf '%s' "$_h" | sed -E 's#.*/\.claude/hooks/([^ ]+).*#\1#'); _a=$(printf '%s' "$_h" | sed -E 's#.*/\.claude/hooks/[^ ]+ ?##')
    # shellcheck disable=SC2086
    _e=$(printf '%s' "$SVJSON" | bash "$HOOKS_DIR/$_s" $_a 2>&1 >/dev/null); _r=$?
    [ "$_r" -eq 0 ] && ok || bad "#717 gate-clean: the registered hook $_s refuses the executor's save command (exit $_r)" "$_e"
  done <<< "$SVHOOKS"
  SVOUT=$(cd "$WT" && bash "$TMP/save.cmd" 2>&1); SVRC=$?
  WGD=$(cd "$WT" && git rev-parse --absolute-git-dir)
  if [ "$SVRC" -eq 0 ] && printf '%s' "$SVOUT" | grep -q "^SAVED [0-9]* .*/lettuce/codex-verdict-${HEAD1:0:12}\.txt$" \
     && [ -f "$WGD/lettuce/codex-verdict-${HEAD1:0:12}.txt" ]; then ok
  else bad "#717: the executor's save command did not write the worktree's own git dir (rc $SVRC)" "$SVOUT"; fi
  [ -z "$(ls -A "$R/.git/lettuce")" ] && ok || bad "#717: the worktree save also wrote the main checkout's .git/lettuce"
  R0=$R; R=$WT; hook 0 "$PC" 'covers [0-9a-f]{12}' "ALLOW (#717): the block codex-review.js saved itself, in the worktree's own git dir"; R=$R0
  # Trust is unchanged, not raised: the same file edited by hand to a forged shape is skipped as before.
  sed -i 's/^verdict: PASS/note: hand\nverdict: PASS/' "$WGD/lettuce/codex-verdict-${HEAD1:0:12}.txt"
  R0=$R; R=$WT; hook 2 "$PC" 'well-formed saved blocks: 0' "REFUSE (#717): a hand edit to the executor's saved file is not the executor's shape"; R=$R0
else
  echo "note: no node interpreter — the #717 executor-save case is skipped"
fi

# WHICH REPOSITORY, WHICH HEAD (codex on the 2.0k full round)
repo; save "$HEAD1" cxr-00000000000000a1 full "$BASE" none 0
cd "$R"; git remote add origin https://github.com/acme/widget.git; cd "$TMP"
hook 0 "gh pr create -R acme/widget --base main" 'covers' "ALLOW: -R naming this checkout's origin"
hook 2 "gh pr create -R acme/other --base main" "not this checkout's origin" "REFUSE: -R naming another repository"
hook 2 "gh pr create --base main -Racme/other" "not this checkout's origin" "REFUSE: an attached -R<repo> after the action (read since fix-only check 8)"
hook 2 "gh pr create --base main --repo=acme/other" "not this checkout's origin" "REFUSE: --repo=<repo> after the action"
hook 2 "gh pr --repo=acme/other create --base main" "not this checkout's origin" "REFUSE: --repo=<repo> between pr and create (the /hardhat audit)"
hook 2 "gh pr -Racme/other create --base main" "not this checkout's origin" "REFUSE: an attached -R<repo> between pr and create (the /hardhat audit)"
hook 2 "gh pr -R=acme/other create --base main" "not this checkout's origin" "REFUSE: -R=<repo> between pr and create"
hook 2 "gh --repo=acme/other pr create --base main" "not this checkout's origin" "REFUSE: --repo=<repo> before pr"
hook 2 "gh -Racme/other pr create --base main" "not this checkout's origin" "REFUSE: an attached -R<repo> before pr"
hook 2 "export GH_REPO=acme/other; gh pr create --base main" "not this checkout's origin" "REFUSE: GH_REPO exported earlier on the line (probe)"
hook 0 "gh pr --repo=acme/widget create --base main" 'covers' "ALLOW: --repo= naming this origin, between pr and create (control)"
sed 's/^          --repo=\*) PC_REPOS="\$PC_REPOS \${v#\*=}" ;;$/          --repo=*) ;;/' "$HOOKS_DIR/pr-create-gate.sh" > "$MUT/pr-create-gate.sh"
if cmp -s "$HOOKS_DIR/pr-create-gate.sh" "$MUT/pr-create-gate.sh"; then bad "MUTANT (no-pr-repo-eq): the mutation did not apply"
else
  HOOK0=$HOOK; HOOK="$MUT/pr-create-gate.sh"
  hook 0 "gh pr --repo=acme/other create --base main" - "MUTANT (no-pr-repo-eq) lets --repo= between pr and create through, so the REFUSE above catches it"
  HOOK=$HOOK0
fi
hook 2 "GH_REPO=acme/other gh pr create --base main" "not this checkout's origin" "REFUSE: GH_REPO naming another repository"
hook 2 "gh api repos/acme/other/pulls -f head=feat -f base=main" "not this checkout's origin" "REFUSE: an api endpoint in another repository"
hook 2 "cd ../other && gh pr create --base main" 'changes directory' "REFUSE: a cd before the PR create"
# Fix-only check 9 + /hardhat (2026-11-14): every plain way to move gh to another checkout
# on the same line — PowerShell's directory verbs and git's own repository variables.
for c in 'Push-Location ../other; gh pr create --base main' 'pop-location; gh pr create --base main' \
         'SET-LOCATION ../other; gh pr create --base main' 'builtin cd ../other; gh pr create --base main' \
         '(cd ../other && gh pr create --base main)' '{ cd ../other; gh pr create --base main; }' \
         'GIT_DIR=../other/.git gh pr create --base main' 'GIT_WORK_TREE=../other gh pr create --base main' \
         'export GIT_DIR=../other/.git; gh pr create --base main' 'env GIT_DIR=../other/.git gh pr create --base main' \
         'GIT_DIR=../other/.git; gh pr create --base main'; do
  hook 2 "$c" 'changes directory|another checkout' "REFUSE (directory/repository change): $c"
done
hook 0 "GIT_TRACE=1 gh pr create --base main" - "ALLOW control: an unrelated GIT_ variable is not a repository change"
# Fix-only check 10 + /hardhat: a substitution inside a gh command is its own
# command but does not end gh's arguments; env -S runs its string as words.
for c in 'gh pr create --title "$(printf x)" -R acme/other --base main' \
         'gh pr create --title $(printf x) -R acme/other --base main' \
         'gh pr create --title "`printf x`" -R acme/other --base main' \
         'gh pr create --title $((1+1)) -R acme/other --base main' \
         'gh pr create --body "$(cat b.md; echo)" --repo acme/other --base main' \
         'env -S "gh pr create -R acme/other --base main"' \
         "env -S'gh pr create -R acme/other' --base main" \
         'env --split-string="gh pr create -R acme/other --base main"' \
         'env -i -S "gh pr create" -R acme/other --base main'; do
  hook 2 "$c" "not this checkout's origin" "REFUSE (a repository after a substitution / in env -S): $c"
done
hook 2 'gh pr create --title "$(printf x)" --head mallory:feat --base main' "another owner's branch" "REFUSE: a fork head after a substitution"
hook 0 'gh pr create --title "$(git log -1 --format=%s)" --body "$(cat b.md)" --base main' 'covers' "ALLOW control: substitutions in title and body, this repository"
sed 's/function pop(   j) { fs(); nw = SN\[sp\];/function pop(   j) { fs(); nw = 0;/' "$HOOKS_DIR/pr-create-gate.sh" > "$MUT/pr-create-gate.sh"
if cmp -s "$HOOKS_DIR/pr-create-gate.sh" "$MUT/pr-create-gate.sh"; then bad "MUTANT (no-resume): the mutation did not apply"
else
  HOOK0=$HOOK; HOOK="$MUT/pr-create-gate.sh"
  hook 0 'gh pr create --title "$(printf x)" -R acme/other --base main' - "MUTANT (no-resume) drops gh's words around a substitution, so the REFUSE above catches it"
  HOOK=$HOOK0
fi
sed 's/if \[ "\$wr" = env \]; then/if false; then/' "$HOOKS_DIR/pr-create-gate.sh" > "$MUT/pr-create-gate.sh"
if cmp -s "$HOOKS_DIR/pr-create-gate.sh" "$MUT/pr-create-gate.sh"; then bad "MUTANT (no-env-S): the mutation did not apply"
else
  HOOK0=$HOOK; HOOK="$MUT/pr-create-gate.sh"
  hook 0 'env -S "gh pr create -R acme/other --base main"' - "MUTANT (no-env-S) lets env -S through, so the REFUSE above catches it"
  HOOK=$HOOK0
fi
sed 's/|push-location|pop-location) PC_CD=1/) PC_CD=1/' "$HOOKS_DIR/pr-create-gate.sh" > "$MUT/pr-create-gate.sh"
if cmp -s "$HOOKS_DIR/pr-create-gate.sh" "$MUT/pr-create-gate.sh"; then bad "MUTANT (no-push-location): the mutation did not apply"
else
  HOOK0=$HOOK; HOOK="$MUT/pr-create-gate.sh"
  hook 0 "Push-Location ../other; gh pr create --base main" - "MUTANT (no-push-location) lets Push-Location through, so the REFUSE above catches it"
  HOOK=$HOOK0
fi
sed 's/GIT_DIR|GIT_WORK_TREE) PC_CD=1 ;; //' "$HOOKS_DIR/pr-create-gate.sh" > "$MUT/pr-create-gate.sh"
if cmp -s "$HOOKS_DIR/pr-create-gate.sh" "$MUT/pr-create-gate.sh"; then bad "MUTANT (no-git-dir): the mutation did not apply"
else
  HOOK0=$HOOK; HOOK="$MUT/pr-create-gate.sh"
  hook 0 "GIT_DIR=../other/.git gh pr create --base main" - "MUTANT (no-git-dir) lets GIT_DIR through, so the REFUSE above catches it"
  HOOK=$HOOK0
fi
hook 2 "gh pr create --base main --head mallory:feat" "another owner's branch" "REFUSE: a fork head (owner:branch)"
hook 0 "gh pr create --base main --head acme:feat" 'covers' "ALLOW: owner:branch naming this origin's owner"
hook 0 "gh pr create -R github.com/acme/widget --base main" 'covers' "ALLOW: HOST/owner/repo naming this origin"
hook 2 "gh pr create -R evil.example/acme/widget --base main" "not this checkout's origin" "REFUSE: the same owner/repo on another host (c2e2447)"
hook 2 "curl -d @b https://api.github.com/repos/acme/other/pulls" "not this checkout's origin" "REFUSE: an HTTP client's URL names another repository (c2e2447)"
hook 2 'GH_REPO=$(cat r) gh pr create --base main' "not this checkout's origin" "REFUSE: a GH_REPO an expansion supplies (c2e2447)"
# The branch GitHub has: a remote-tracking copy ahead of the reviewed local head.
cd "$R"; git update-ref refs/remotes/origin/feat "$BASE"; cd "$TMP"
hook 2 "$PC" 'no saved CLEAN codex verdict covers the head' "REFUSE: the remote branch the PR opens at is not the reviewed head"
# Forged layouts are skipped (codex 2.0k): an extra field, prose in the file, no executor.
repo; save "$HEAD1" cxr-00000000000000a1 full "$BASE" none 0
sed -i 's/^verdict: PASS/note: x\nverdict: PASS/' "$R"/.git/lettuce/*.txt
hook 2 "$PC" 'well-formed saved blocks: 0' "REFUSE: a saved block with an extra field is not the executor's shape"
repo; save "$HEAD1" cxr-00000000000000a1 full "$BASE" none 0
sed -i 's/^executor: .*/executor: hand-typed/' "$R"/.git/lettuce/*.txt
hook 2 "$PC" 'well-formed saved blocks: 0' "REFUSE: a saved block without codex-review.js's executor line"
repo; save "$HEAD1" cxr-00000000000000a1 full "$BASE" none 0
printf 'trust me\n' >> "$R"/.git/lettuce/codex-verdict-"$HEAD1"-cxr-00000000000000a1.txt
hook 2 "$PC" 'well-formed saved blocks: 0' "REFUSE: prose after the block"
repo; save "$HEAD1" cxr-00000000000000a1 full "$BASE" none 0
sed -i 's/^critical: 0$/critical: /' "$R"/.git/lettuce/*.txt
hook 2 "$PC" 'well-formed saved blocks: 0' "REFUSE: an empty critical count is malformed, never an aborted hook (c2e2447)"
repo; save "$HEAD1" cxr-00000000000000a1 full "$BASE" none 0 0 0 PASS
save "$HEAD1" cxr-00000000000000f1 fix-only "$HEAD1" cxr-00000000000000a1 0
rm -f "$R"/.git/lettuce/*a1.txt; save "$HEAD1" cxr-00000000000000a1 full "$BASE" none 0 0 1 BLOCK
hook 2 "$PC" 'empty range' "REFUSE: an empty-range fix-only check (codex 2.0k advisory)"
# 1.10 (#942): fld reads a field in bash now. A value is ONE word on a line that
# is exactly `<field>: <word>`: a second word, or a field name that is only the
# tail of the line's name, is not that field.
repo; save "$HEAD1" cxr-00000000000000b1 full "$BASE" none 0 0 0 'PASS x'
hook 2 "$PC" 'no saved CLEAN codex verdict covers' "REFUSE (#942): 'verdict: PASS x' is two words, not a PASS"
repo; save "$HEAD1" cxr-00000000000000b2 full "$BASE" none 0 '0 1' 0 PASS
hook 2 "$PC" 'well-formed saved blocks: 0' "REFUSE (#942): 'critical: 0 1' is no count, so the block is malformed"
repo; save "$HEAD1" cxr-00000000000000b3 full "$BASE" none 0 0 0 PASS
hook 0 "$PC" 'codex verdict on file' "ALLOW (#942): control, the same block with one-word fields counts"

# ════ 3. the exemption and the override ═══════════════════════════════════════
repo; cd "$R"; git checkout -q main; git checkout -qb docsonly; printf 'more doc\n' >> docs/a.md; gc commit -qam doc; cd "$TMP"
hook 0 "$PC" 'no codex verdict owed: .* rigor none' "ALLOW: a docs-only diff owes no review (#324)"
repo; cd "$R"; printf '#!/bin/bash\necho %s\n' "'{\"route\":\"TYPO/DOC\",\"requires\":{\"rigor\":\"none\"},\"auth_critical\":false}'" > .claude/hooks/route-from-diff.sh; gc commit -qam "router says none"; cd "$TMP"
hook 2 "$PC" 'would open a pull request' "REFUSE: the exemption runs the merge-base's router, never the branch's own (which says none)"
repo; cd "$R"; git checkout -q main; git checkout -qb wtdocs; printf 'x\n' >> docs/a.md; gc commit -qam doc; printf 'y\n' > src/app.js; cd "$TMP"
hook 0 "$PC" 'rigor none' "ALLOW: a docs-only branch with an uncommitted code edit is judged by its commits (what the PR opens)"
# 1.10 (#853): AN EMPTY CHANGE. A back-merge after a promotion (the default
# branch merged into the test branch that is already inside it) has commits and
# no diff. It owes no review only when EVERY commit it brings has the
# merge-base's tree: nothing was added, and nothing was thrown away either.
# empty_repo <kind> — branch pg at BASE (origin/pg), main moves, branch bm from pg:
#   promoted  main gains an empty commit (the promotion's shape); bm merges main
#   ours      main gains a code change; bm merges it with -s ours (the tree stays
#             pg's, so the diff is empty, and main's change is silently discarded)
#   revert    bm changes a file and changes it back (two commits, no net diff)
#   none      bm is pg: no commit at all
PCE='gh pr create --base pg --title x'
empty_repo() {
  repo; cd "$R" || exit 1
  git checkout -q main; git branch pg; git update-ref refs/remotes/origin/pg "$BASE"
  case $1 in
    promoted) gc commit -q --allow-empty -m promotion ;;
    ours)     printf 'hotfix\n' > src/app.js; gc commit -qam hotfix ;;
  esac
  git update-ref refs/remotes/origin/main HEAD
  git checkout -q -b bm pg
  case $1 in
    promoted) gc merge -q --no-ff --no-edit main >/dev/null 2>&1 ;;
    ours)     gc merge -q -s ours --no-edit main >/dev/null 2>&1 ;;
    revert)   printf 'x\n' > src/app.js; gc commit -qam change; printf 'base\n' > src/app.js; gc commit -qam back ;;
  esac
  EH=$(git rev-parse HEAD); cd "$TMP" || exit 1
}
empty_repo promoted
[ -z "$(git -C "$(native "$R")" diff --name-only "$BASE" "$EH")" ] && [ "$EH" != "$BASE" ] && ok || bad "fixture (#853): the back-merge must have commits and an empty diff, or the cases below prove nothing"
hook 0 "$PCE" 'no codex verdict owed: .*brings no change' "ALLOW (#853): a back-merge whose every commit has the base's tree owes no review"
empty_repo ours
[ -z "$(git -C "$(native "$R")" diff --name-only "$BASE" "$EH")" ] && ok || bad "fixture (#853): the ours-merge must also have an empty diff"
hook 2 "$PCE" 'no saved CLEAN codex verdict covers' "REFUSE (#853): an empty diff that DISCARDS a commit (merge -s ours) is not exempt"
empty_repo revert
hook 2 "$PCE" 'no saved CLEAN codex verdict covers' "REFUSE (#853): a change and its revert are two commits to review, not an empty change"
empty_repo none
hook 2 "$PCE" 'no saved CLEAN codex verdict covers' "REFUSE (#853): a head that brings no commit at all is not exempt (unchanged)"
empty_repo promoted; printf '%s\n' "$BASE" > "$R/.git/shallow"
[ "$(git -C "$(native "$R")" rev-parse --is-shallow-repository)" = true ] && ok || bad "fixture (#853): the clone must read as shallow"
hook 2 "$PCE" 'no saved CLEAN codex verdict covers' "REFUSE (#853): in a shallow clone the commit list may be cut short, so nothing is exempt as empty"
rm -f "$R/.git/shallow"
# Mutants: each must ALLOW what the original refuses.
if declare -F mut735 >/dev/null 2>&1; then
  empty_repo ours
  mut735 'empty: the commits'"'"' trees are not compared' '[ "$(printf '"'"'%s\n'"'"' "$ts" | sort -u)" = "$mt" ]' 'true' "$PCE"
  empty_repo promoted; printf '%s\n' "$BASE" > "$R/.git/shallow"
  mut735 'empty: a shallow clone is trusted' '[ "$(G rev-parse --is-shallow-repository 2>/dev/null)" = false ] || return 1   # pc_empty' ':' "$PCE"
  rm -f "$R/.git/shallow"
else bad "mut735 is not defined before the #853 mutants"; fi
# 1.8 (#940): the vend class, as far as it can be shown with no canon repository
# (vend-class.test.sh section 5b opens a real vend and refuses its near misses; a
# fork cannot build those). A head that changes .claude/vend-record.tsv is put to
# the trusted classifier, and anything short of an affirmative answer leaves the
# review owed and says why. An ordinary head is never called a failed vend.
repo; cd "$R"; printf '# canon-sha: %s\nsrc/app.js\t0123456789abcdef\t0123456789ab\n' "$BASE" > .claude/vend-record.tsv; git add -A; gc commit -qm "a vend-shaped head"; cd "$TMP"
CODEX_LOCAL_CLONE='' hook 2 "$PC" 'is NOT class vend, so its review is owed: CODEX_LOCAL_CLONE is not set' "REFUSE (#940): a head that changes its vend record, with no canon clone, owes its review and says why"
CODEX_LOCAL_CLONE="$(native "$R")" hook 2 "$PC" 'is NOT class vend, so its review is owed: .*origin is not Lettuce-Labs/lettuce-codex' "REFUSE (#940): a clone that is not canon cannot make a head class vend"
CODEX_LOCAL_CLONE="$TMP/no-such-clone" hook 2 "$PC" 'is NOT class vend, so its review is owed: .*is not a git repository' "REFUSE (#940): a canon clone that does not exist cannot make a head class vend"
save "$(cd "$R" && git rev-parse HEAD)" cxr-0000000000000940 full "$BASE" none 0
CODEX_LOCAL_CLONE='' hook 0 "$PC" 'codex verdict on file' "ALLOW (#940): a head that is not class vend still opens on its saved clean verdict"
repo
_e=$("$JQ" -nc --arg c "$PC" --arg d "$(native "$R")" '{session_id:"7c7c7c7c-0000-0000-0000-000000000001",cwd:$d,tool_name:"Bash",tool_input:{command:$c}}' | CODEX_LOCAL_CLONE="$TMP/no-such-clone" bash "$HOOK" 2>&1 >/dev/null)
printf '%s' "$_e" | grep -q 'no saved CLEAN codex verdict' && ! printf '%s' "$_e" | grep -q 'NOT class vend' && ok \
  || bad "REFUSE (#940): an ordinary head (its vend record unchanged) is refused for its verdict and never called a failed vend" "$_e"
OV="$TMP/hooks-ov"; rm -rf "$OV"; mkdir -p "$OV"; cp -r "$HOOKS_DIR/." "$OV/"
printf '#!/bin/bash\nprintf "declared=yes\\nsource=%%s\\nmode=solo-dev\\n" "${STUB_SRC:-own}"\n' > "$OV/declaration.sh"
repo; HOOK="$OV/pr-create-gate.sh"
STUB_SRC=own hook 0 "$PC" 'OWNER OVERRIDE \(#420\)' "ALLOW: the owner's own declaration overrides"
export STUB_SRC=inherited; hook 2 "$PC" 'would open a pull request' "REFUSE: an inherited declaration is not the owner"; unset STUB_SRC
printf '#!/bin/bash\nprintf "declared=yes source=own\\n"\n' > "$OV/declaration.sh"
hook 2 "$PC" 'would open a pull request' "REFUSE: declared=yes must be a line of its own"
HOOK="$HOOKS_DIR/pr-create-gate.sh"; rm -rf "$OV"
# Degraded: no library -> refuse what the raw screen arms on, allow the rest (#181).
DG="$TMP/hooks-dg"; rm -rf "$DG"; mkdir -p "$DG"; cp "$HOOKS_DIR/pr-create-gate.sh" "$DG/"
HOOK="$DG/pr-create-gate.sh"
hook 2 "$PC" 'guard degraded' "REFUSE (degraded): a create when the library is missing"
hook 0 'git status' - "ALLOW (degraded): a command the screen does not arm on"
HOOK="$HOOKS_DIR/pr-create-gate.sh"; rm -rf "$DG"

# ════ 4. registered = executable (codex on the 2.0k full round, a verified Critical)
# settings-fragment.json EXECUTES each hook by path, with no bash in front. A hook
# committed 100644 exits 126 on Linux/macOS before its traps install, and the
# harness reads any status but 2 as ALLOW. Windows does not honour the bit, so the
# check reads git's recorded mode, never the filesystem.
HN=$(native "$HOOKS_DIR")
if git -C "$HN" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  REG=$(grep -oE '\.claude/hooks/[A-Za-z0-9_.-]+\.sh' "$HOOKS_DIR/settings-fragment.json" | sort -u)
  [ -n "$REG" ] && ok || bad "no hook paths found in settings-fragment.json: the mode check below would check nothing"
  for h in $REG; do
    m=$(git -C "$HN" ls-files -s -- "${h#.claude/hooks/}" | awk '{ print $1 }')
    if [ "$m" = 100755 ]; then ok; else bad "$h is registered for direct execution but git records mode '${m:-untracked}', not 100755 (git update-index --chmod=+x)"; fi
  done
else
  echo "note: $HOOKS_DIR is not a git checkout (a mutant copy) — the mode check is skipped"
fi

echo "prcreate tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
