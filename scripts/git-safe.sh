#!/usr/bin/env bash
# git-safe.sh — the routine git verbs that take variable arguments, in allow-listable shapes.
#
# Usage: bash scripts/git-safe.sh log    [opts] [rev...] [-- path...]
#        bash scripts/git-safe.sh show   [opts] [rev | rev:path ...] [-- path...]
#        bash scripts/git-safe.sh add    [-A|--all|-u|--update] [--] path...
#        bash scripts/git-safe.sh commit [-a] [-q] -m <message> [-m <message>...]
#
# WHY (LCX 2.0t, fix-only check 4 High). `Bash(git log:*)`, `Bash(git show:*)`,
# `Bash(git add:*)`, `Bash(git commit:*)` ran any arguments with no prompt and, in
# auto mode, before the classifier. Denies that name a bad flag lost to every new
# spelling: git takes abbreviations (`--outp`), and Bash joins quoted pieces
# (`--o''utput=/path` reaches git as `--output=/path`), so a deny matched against
# the command TEXT never sees the word git gets. This script sees the real argv,
# after the shell has joined it, and passes git ONLY arguments on an allowlist:
#   - log/show: listed options only (no --output, no --ext-diff, no -c), a rev is
#     plain rev characters, and git always runs with --no-ext-diff --no-textconv
#     so a configured diff helper never executes;
#   - add: no --pathspec-from-file (it prints the file it reads in its errors), no
#     -f (it would stage an ignored secret), no glob or pathspec magic;
#   - commit: messages from -m only — no -F/-t (read a file into a commit), no
#     -n/--no-verify (skip the hooks that are a gate);
#   - a path or rev:path whose file name is a secret's name is refused.
# Everything else (checkout, stash, reset, branch -D, push) is NOT here: it prompts.
#
# Exit: git's exit code · 1 refused · 2 bad usage.
set -u
die() { echo "git-safe: REFUSED: $1" >&2; exit 1; }
usage() { sed -n '4,7p' "$0" | sed 's/^# //' >&2; exit 2; }

secret_name() { # path → refuse a secret's file name
  local b=${1##*/}
  case $b in .env|.env.*|.envrc|.envrc.*|*.pem|*.key|id_rsa*|id_ed25519*|id_ecdsa*|.netrc|.npmrc|.pypirc|.git-credentials|credentials*|*.p12|*.pfx)
    die "'$b' is a secret's file name" ;; esac
}
plain_path() { # a repo path: no option, no glob, no pathspec magic, no control characters
  [[ $1 =~ ^[A-Za-z0-9._@+/][A-Za-z0-9._@+/,=-]*$ ]] || die "'$1' is not a plain repo path (no globs, no pathspec magic, no spaces)"
  secret_name "$1"
}

[ $# -ge 1 ] || usage
SUB=$1; shift
ARGS=()
case $SUB in
  log|show)
    DASHDASH=0
    while [ $# -gt 0 ]; do
      a=$1
      if [ "$DASHDASH" = 1 ]; then plain_path "$a"; ARGS+=("$a"); shift; continue; fi
      case $a in
        --) DASHDASH=1; ARGS+=(--) ;;
        --oneline|--stat|--shortstat|--numstat|--name-only|--name-status|--no-patch|-s|-p|--patch|--graph|--decorate|--no-decorate|--first-parent|--reverse|--merges|--no-merges|--all|--no-color|--abbrev-commit|--no-abbrev-commit|--date=iso|--date=short|--date=relative)
          ARGS+=("$a") ;;
        -[1-9]|-[1-9][0-9]|-[1-9][0-9][0-9]) ARGS+=("$a") ;;
        -n) [ $# -ge 2 ] && [[ $2 =~ ^[1-9][0-9]{0,3}$ ]] || usage; ARGS+=(-n "$2"); shift ;;
        --format=*|--pretty=*|--since=*|--until=*|--author=*|--grep=*)
          [[ $a =~ ^[^[:cntrl:]]*$ ]] || die "an option value carries a control character"; ARGS+=("$a") ;;
        -*) die "option '$a' is not on git-safe's $SUB list" ;;
        *)
          if [ "$SUB" = show ] && [[ $a == *:* ]]; then
            [[ ${a%%:*} =~ ^[A-Za-z0-9._/@{}^~+-]*$ ]] && [[ ${a%%:*} != -* ]] || die "'$a' is not a plain rev:path"
            plain_path "${a#*:}"
          else
            [[ $a =~ ^[A-Za-z0-9_@{}^~+/][A-Za-z0-9._/@{}^~+-]*$ ]] || die "'$a' is not a plain rev"
          fi
          ARGS+=("$a") ;;
      esac
      shift
    done
    exec git --no-pager "$SUB" --no-ext-diff --no-textconv "${ARGS[@]}"
    ;;
  add)
    OPTS=() PATHS=()
    while [ $# -gt 0 ]; do
      case $1 in
        -A|--all|-u|--update) OPTS+=("$1") ;;
        --) ;;
        -*) die "option '$1' is not on git-safe's add list (no -f, no --pathspec-from-file)" ;;
        *) plain_path "$1"; PATHS+=("$1") ;;
      esac
      shift
    done
    [ ${#OPTS[@]} -gt 0 ] || [ ${#PATHS[@]} -gt 0 ] || usage
    exec git add "${OPTS[@]}" -- "${PATHS[@]}"
    ;;
  commit)
    HASMSG=0
    while [ $# -gt 0 ]; do
      case $1 in
        -a|-q) ARGS+=("$1") ;;
        -m) [ $# -ge 2 ] && [ -n "$2" ] || usage; ARGS+=(-m "$2"); HASMSG=1; shift ;;
        *) die "'$1' is not on git-safe's commit list (messages come from -m; no -F, -t, -n or --no-verify)" ;;
      esac
      shift
    done
    [ "$HASMSG" = 1 ] || usage
    exec git commit "${ARGS[@]}"
    ;;
  *) usage ;;
esac
