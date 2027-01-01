#!/usr/bin/env bash
# route-from-diff.sh — derive a PR's route + required gates from the CHANGED
# FILE PATHS, never from a typed label (RA-01, issue #98/#99).
#
# Why: every route-keyed obligation today depends on a label an agent types, and
# a drifting/motivated agent mislabels (OBS-064: a UI-labelled PR shipped a
# service-role API route and never tripped the AUTH stop-and-ask; OBS-078/083:
# a migration was visible in the label yet the /codex gate still missed it). A
# label is self-reported; a diff is not. This script is the enforcement surface
# RA-03 (merge gate) and RA-06 (pre-merge re-absorption) both consume.
#
# Pure function: reads paths, writes JSON to stdout, no side effects.
#
# Usage:
#   route-from-diff.sh <base>..<head>     # classify a git range (real use)
#   route-from-diff.sh --stdin            # classify newline-separated paths on
#                                         #   stdin (offline; how tests drive it)
# Output (stdout, single line JSON):
#   {"route":"AUTH/SECURITY","requires":{"rigor":"full","codex":true},
#    "auth_critical":true,"auth_critical_files":["apps/x/middleware.ts"],
#    "matched":["apps/x/app/api/pay/route.ts"]}
# auth_critical (1.5, LCX 1.9y, #638 §2) is a CLASS, not a route: true when any
# changed file matches an AUTH-CRITICAL declaration row (section 3c). `matched`
# stays the LAST field, so a consumer that reads it with a greedy pattern still
# reads only it.
# Exit:
#   0  resolved
#   3  cannot resolve — empty diff / git error / no changed files / a git-quoted
#      path that cannot be decoded (#180). NEVER silently returns TYPO/DOC or a
#      default route on an unresolvable input. In the UNDECODABLE-PATH case ONLY,
#      stdout still carries a fail-CLOSED payload (AUTH/SECURITY, full, codex,
#      `"unresolved":true`) so a consumer that swallows the exit code enforces the
#      maximum rather than nothing — see die_unresolvable_path below for why.
#   2  usage error, a malformed route table, or a ROUTE_DIFF_FILE that cannot be
#      read or is not a git diff (1.7, #677). No JSON: "cannot derive", and every
#      consumer fails closed (the AUTH-CRITICAL security review is owed).
set -u
# #909: no git read in this process honours a replacement ref (refs/replace/,
# `git replace --graft`), a grafts file, or an inherited GIT_REPLACE_REF_BASE or
# GIT_GRAFT_FILE. Each rewrites the LOCAL object graph, so a substituted tree or a
# rewired parent could change what this script decides about a commit (the guard
# admin-merge-gate.sh 1.32 carries, #868). Exported, so every child git inherits it.
unset GIT_REPLACE_REF_BASE
export GIT_NO_REPLACE_OBJECTS=1 GIT_GRAFT_FILE=/nonexistent/lettuce-no-grafts

# BYTE-ORIENTED MATCHING, NOT LOCALE-ORIENTED — a security property (round-1
# cross-model finding). Every rule in route-table.tsv is matched with `grep -qiE`,
# and under a UTF-8 locale grep refuses to match ASCII anchors against a string
# containing an INVALID UTF-8 byte sequence. A path is a byte string, not text,
# and an agent controls filenames — so one invalid byte silently downgraded every
# anchored rule, which is to say every SECURITY rule. Measured on this file
# before the fix, same input, only the locale changed:
#   LC_ALL=C           "db/schema\303(.sql"      -> SCHEMA/MIGRATION  full
#   LC_ALL=en_US.UTF-8 "db/schema\303(.sql"      -> STANDARD FEATURE  standard
#   LC_ALL=C           "src/\303(/auth/token.ts" -> AUTH/SECURITY full codex=true
#   LC_ALL=en_US.UTF-8 "src/\303(/auth/token.ts" -> STANDARD FEATURE  codex=false
#   LC_ALL=en_US.UTF-8 "src/\303(/.env"          -> STANDARD FEATURE  codex=false
# It did not reproduce on the developing machine because LANG and LC_ALL were
# both unset there; CI images normally set C.UTF-8, which DOES reproduce. An
# enforcement surface whose verdict depends on the caller's environment is not
# an enforcement surface, so the locale is pinned here rather than assumed.
# Same class as #131 and #180: a byte-level artifact resolving a security
# requirement to "not required", silently, at exit 0.
export LC_ALL=C

# The directory by parameter expansion, not `$(cd "$(dirname …)" && pwd)`: those
# are two forks, and on Windows each one costs real time (#555). The table path
# only has to open, so a relative directory is enough.
case "${BASH_SOURCE[0]}" in
  */*) SCRIPT_DIR="${BASH_SOURCE[0]%/*}"; SCRIPT_DIR="${SCRIPT_DIR:-/}" ;;
  *)   SCRIPT_DIR=. ;;
esac
TABLE="${ROUTE_TABLE:-$SCRIPT_DIR/route-table.tsv}"

# Control bytes are stripped from EVERY message: they can come from a table row,
# a ROUTE_TABLE_LOCAL path or a changed-file name, and must not be able to write
# terminal escape sequences into stderr (/codex-review rounds 2-3 of #562).
die() { printf 'route-from-diff: %s\n' "$(printf '%s' "$1" | tr -d '\000-\037\177')" >&2; exit "${2:-2}"; }

# FAIL LOUD **AND** FAIL CLOSED — for the ONE case where an exit code alone is
# not enough (round-1 cross-model finding).
#
# A path that cannot be decoded gets exit 3, which is right for a direct caller.
# It is NOT enough for `admin-merge-gate.sh` §4b, which reads this script as
#     DERIVED_JSON=$(… | bash "$ROUTER" --stdin 2>/dev/null || echo "")
# and then guards on `[ -n "$DERIVED_RIGOR" ]` and `[ "$DERIVED_CODEX" = "true" ]`.
# The `|| echo ""` swallows the exit code, so an exit-3-with-no-stdout arrives as
# EMPTY JSON, both guards go false, and the rigor floor AND the mandatory codex
# check are silently skipped. Reproduced against the gate's own expression:
#   "api/handl\303\251r.ts"  -> rigor=full codex=true   both guards RUN
#   "api/bad\zescape.ts"     -> rigor=<empty>           both guards SKIPPED
#
# That would make this PR's fail-loud branch WORSE at the gate than the bug it
# replaced: before, an undecodable path exited 0 with a weak requirement, so the
# gate at least demanded `standard`. Refusing must not buy less enforcement than
# degrading did.
#
# So the refusal prints the STRICTEST requirement to stdout before exiting 3. A
# caller that honours the exit code sees the exit code; a caller that swallows it
# gets the maximum instead of nothing.
#
# ⚠️ THE GUARANTEE HAS A CARVE-OUT, AND IT IS NAMED HERE RATHER THAN IMPLIED
# (round-2 review). It reaches `admin-merge-gate.sh`, which swallows the exit
# code. It does NOT reach the two Node consumers: `review-adversarial.js` and
# `codex-review.js` call this script through `execFileSync`, which THROWS on a
# non-zero exit, so the payload sits unread on `e.stdout` and their catch falls
# back to the caller-passed label — the fakeable self-report RA-01 exists to
# eliminate. Making this exit 0 would fix them and break the fail-LOUD contract
# #180 and #131 asked for, so the fix belongs in the consumers, not here. Tracked
# as #257. Until it lands, this comment is the honest scope of the guarantee. `"unresolved":true` and the empty
# `matched` mark the payload as a fail-closed placeholder rather than a
# derivation, and the stderr line names the offending token either way.
#
# The other exit-3 cases (empty diff, git failure) deliberately do NOT do this:
# there is no file to over-classify, and inventing a full+codex requirement for
# an empty diff would be noise, not safety.
die_unresolvable_path() {
  printf '{"route":"AUTH/SECURITY","requires":{"rigor":"full","codex":true},"matched":[],"unresolved":true}\n'
  die "unresolvable path — git-quoted form could not be decoded: $1" 3
}
[ -f "$TABLE" ] || die "route table not found: $TABLE" 2

# ── 0. Matching without a process per test (#555, #421) ─────────────────────
# Every rule used to run as `printf '%s' "$m" | grep -qiE "$rx"`: a pipe and a
# grep for every file × every table row (61 rows), plus a `$(…)` subshell per
# rank lookup. On Linux a fork is cheap, so nobody noticed. On Windows Git Bash
# a fork costs tens to hundreds of milliseconds, and MEASURED on this repo a
# 6-file range took 53 s and a 19-file range was still running after minutes.
# Callers kill it at 60 s, and close-out then saw "route could NOT be derived".
# That was the "hang" in #555: no blocking read in range mode, only the fork bill.
#
# So rules match in-process with bash's own `[[ =~ ]]`. Under LC_ALL=C (pinned
# above) that is the same POSIX ERE as `grep -E`, byte-oriented, and
# `nocasematch` is `-i`. It is switched on ONLY around the test: left on, it
# would also fold `case` patterns, and unquote_path's `case "$c" in a)` would
# start decoding `\A` as a bell.
#
# THE ONE PLACE THE TWO DIALECTS DIFFER is GNU's backslash extensions: the
# letter ones (`\b`, `\w`, `\s`, `\B`, `\W`, `\S`), back-references (`\1`), and
# the four non-letter ones (`\<`, `\>`, `\``, `\'`). The canonical table uses none,
# but a FORK's table may. A rule containing a backslash followed by any of those
# keeps the old grep path, so it means exactly what it meant before. (`\+`, `\|`,
# `\?` and the like are not on the list: in an ERE both engines read them as the
# literal character. The first cut listed `\<` here and missed it in the pattern:
# codex r1 on #577.) route-from-diff.test.sh pins both matchers to the same answer over
# every row and a path corpus (the parity case).
#
# An invalid regex is a no-match in both (grep exits 2; `=~` returns 2), so the
# change does not alter what a malformed row does.
# RX-MATCH-START (route-from-diff.test.sh slices these two functions for the parity case)
rx_match() {   # rx_match <ERE> <subject> — 0 when the subject matches, case-insensitively
  case "$1" in
    *\\[A-Za-z0-9\<\>\`\']*) printf '%s' "$2" | grep -qiE -e "$1"; return ;;
  esac
  local rc
  shopt -s nocasematch
  [[ $2 =~ $1 ]]; rc=$?
  shopt -u nocasematch
  return "$rc"
}
rx_match_cs() {   # the same, case-SENSITIVE (the old `grep -qE` site)
  case "$1" in
    *\\[A-Za-z0-9\<\>\`\']*) printf '%s' "$2" | grep -qE -e "$1"; return ;;
  esac
  [[ $2 =~ $1 ]]
}
# RX-MATCH-END

# ── 1. Collect the changed file list ───────────────────────────────────────
# (No mapfile — must run on macOS bash 3.2 as well as CI's bash 4+.)
#
# UNQUOTING git's C-STYLE PATH FORM (#180). With `core.quotepath` at its default
# (true) git emits any path holding a non-ASCII byte, a control char, a `"` or a
# `\` as a double-quoted, octal-escaped string: `"db/sch\303\251ma.sql"`. The
# leading `"` defeats every `^`-anchored pattern and the trailing `"` every
# `$`-anchored one — and the anchored rules ARE the security rows (`^api/`,
# `\.sql$`, `(^|/)auth/`, `(^|/)middleware…$`). Measured before this fix:
#   db/schema.sql                 -> SCHEMA/MIGRATION full
#   "db/sch\303\251ma.sql"        -> STANDARD FEATURE  standard   (exit 0)
#   api/handler.ts                -> AUTH/SECURITY    full codex=true
#   "api/handl\303\251r.ts"       -> STANDARD FEATURE  standard codex=false
# i.e. the mandatory /codex gate silently switched off by one accented byte, at
# exit 0, with `matched` echoing the filename back so the output LOOKS classified.
# Same class as #131 — a security requirement resolving to "not required" on a
# byte-level parsing artifact, in the silent direction.
#
# Decodes the full escape vocabulary git emits: \\ \" \a \b \f \n \r \t \v and
# 3-digit octal \NNN in the range \000-\377.
#
# An earlier draft of this comment claimed "octal can never decode to `/`, so
# decoding cannot invent a path separator". That is true of GIT (which escapes
# only bytes >= 0x80 and control characters) and FALSE of this function, because
# the `--stdin` contract accepts lists from callers this repo does not control
# and `\057` is a well-formed escape: `"api\057handler.ts"` decodes to
# `api/handler.ts`. Caught by the cross-model pass. The decode is CORRECT — that
# is what the bytes say — and the observed effect is escalation, not downgrade;
# the defect was a comment asserting a safety property the code does not have,
# which is the failure class this whole PR is about.
#
# `\400` and above are REFUSED rather than decoded. They are not byte escapes at
# all (a byte tops out at \377), and bash printf silently yields NOTHING for
# them — measured: `"db/a\400b.sql"` decoded to `db/ab.sql` at exit 0, a path
# QUIETLY DIFFERENT from its input, which is the one outcome a classifier must
# never produce. Also a cross-model finding.
#
# It returns 1 — never a guess — when the token is NOT decodable: an opening
# quote with no closing one, a trailing lone backslash, an unknown escape, `\000`
# (no NUL in a POSIX path), or a decode that yields an embedded newline/CR (which
# would break both the line-based --stdin contract and `grep`'s line anchoring,
# so a "successful" decode there would silently mis-anchor). The caller turns
# that into exit 3. #131's precedent is the rule: a security gate fails LOUD, it
# does not default to "not required" on a parse artifact.
unquote_path() {
  local s="$1" out="" n i c oct byte
  case "$s" in
    '"'*'"') ;;                             # quoted → decode below
    '"'*)    return 1 ;;                    # opens a quote it never closes
    *)       printf '%s' "$s"; return 0 ;;  # unquoted → verbatim
  esac
  # LENGTH CAP before the character loop. The decoder walks one character at a
  # time with string slicing, which is quadratic in bash, and the `--stdin`
  # contract is caller-controlled — a 50 KB "path" was still running after a
  # minute in the cross-model pass. PATH_MAX is 4096 on Linux and 1024 on macOS,
  # so nothing git can hand us is anywhere near this bound; a token that exceeds
  # it is not a path and is refused rather than chewed on.
  [ "${#s}" -le 8192 ] || return 1
  n=${#s}; s="${s:1:$((n-2))}"; n=${#s}; i=0
  while [ "$i" -lt "$n" ]; do
    c="${s:$i:1}"
    if [ "$c" != '\' ]; then out="$out$c"; i=$((i+1)); continue; fi
    i=$((i+1)); [ "$i" -lt "$n" ] || return 1    # trailing lone backslash
    c="${s:$i:1}"; i=$((i+1))
    case "$c" in
      '\'|'"') out="$out$c" ;;
      a) out="$out"$'\a' ;;  b) out="$out"$'\b' ;;  f) out="$out"$'\f' ;;
      n) out="$out"$'\n' ;;  r) out="$out"$'\r' ;;  t) out="$out"$'\t' ;;
      v) out="$out"$'\v' ;;
      [0-7])
        oct="$c${s:$i:2}"
        # \000 is refused (no NUL in a POSIX path); \400+ is refused because a
        # byte stops at \377 and bash printf yields an EMPTY string for it,
        # silently deleting the character instead of failing.
        case "$oct" in [0-3][0-7][0-7]) ;; *) return 1 ;; esac
        case "$oct" in 000) return 1 ;; esac
        i=$((i+2))
        printf -v byte '\'"$oct"              # bash 3.2-safe octal → raw byte
        out="$out$byte"
        ;;
      *) return 1 ;;
    esac
  done
  [ -n "$out" ] || return 1
  case "$out" in *$'\n'*|*$'\r'*) return 1 ;; esac
  printf '%s' "$out"
}

# FILES holds the path as it will be REPORTED; MATCHFORM holds the copy the rules
# are matched against. They differ by leading/trailing whitespace, and that is a
# security fix, not tidiness (round-2 review, CONFIRMED against real git).
#
# A trailing space defeats every `$`-anchored rule and a leading one every `^`
# rule — the same evasion #180 closes for quotes, except **git emits these
# UNQUOTED**, so it is reachable through the production git-range path and not
# only through `--stdin`. Measured on this branch:
#   apps/web/middleware.ts     -> AUTH/SECURITY    full  codex=true
#   "apps/web/middleware.ts "  -> STANDARD FEATURE standard codex=false   (exit 0)
#   db/schema.sql              -> SCHEMA/MIGRATION full
#   "db/schema.sql "           -> STANDARD FEATURE standard               (exit 0)
#   " api/handler.ts"          -> STANDARD FEATURE (misses ^api/)
# and `"db/schema.sql\011"` reaches the same place through the new decoder.
#
# TRIM, do not REFUSE. `foo.sql ` is a legal filename, so refusing it would
# hard-fail a legitimate diff and turn the gate permanently red — the trade this
# file rejects elsewhere. `matched` still reports the path exactly as it arrived,
# so the output never claims a file the caller did not send.
#
# ⚠️ AN EARLIER DRAFT OF THIS PARAGRAPH CLAIMED TRIMMING "can only ESCALATE,
# which is the safe direction". That is FALSE, and review proved it with one
# input: `README.md ` derives TYPO/DOC/light here and STANDARD FEATURE/standard
# on origin/main. The trimmed form feeds the docs-precedence branch too, and
# that branch SHORT-CIRCUITS the table.
#
# What trimming actually does is classify the path AS THE NAME IT REALLY IS, in
# both directions — and both are correct. `db/schema.sql ` is SQL; `README.md `
# is markdown. The pre-fix STANDARD FEATURE was not a stricter reading of that
# file, it was the anchor failing, which is the same bug in the direction that
# happened to cost tokens instead of coverage. **It opens no new door:** docs
# precedence is extension-only by design, and `evil.md ` and `evil.md` classify
# identically, so a path an agent controls gains nothing it did not already
# have. Both directions are pinned as cases, because a claim this comment got
# wrong once should not be re-derivable from the code alone.
# HUMPFORM: a CAPITAL LETTER IS A WORD BOUNDARY (#541, /codex-review of #562).
# Matching is case-insensitive, so `[/_.-]`-bounded rows cannot see a camelCase
# seam: `WalletSigner.tsx`, `KmsClient.ts` and `VaultClient.tsx` missed the
# signer/kms/vault rows and routed UI / STANDARD. Each path is therefore also
# matched in a form with `-` inserted wherever a lower-case letter or digit is
# followed by a capital: `WalletSigner` -> `Wallet-Signer`. A row fires if it
# matches EITHER form, so this can only ADD matches, never remove one.
# Measured on 7,822 tracked paths from nine checkouts against every canon row:
# 0 changed derivations, so it adds coverage without moving an existing answer.
# Lower-case near-misses (`designer.tsx`, `vaultline.css`, `taskdefaults.ts`) have
# no seam and are unchanged. Pure bash, no spawn per path; under LC_ALL=C the
# ranges below are ASCII.
#
# BOTH camelCase SEAMS, not one (/codex-review round 2 of #562). Round 1 split only
# lower->Upper, so an ACRONYM followed by a word, `KMSClient` / `HSMProvider`,
# stayed whole and still missed the kms/hsm row: the fix for the instance left
# the class open (OBS-255, again). The rule is now the standard camelCase
# tokenisation: a seam before a capital that follows a lower-case letter or
# digit (`walletSigner`), AND before the LAST capital of a run when a lower-case
# letter follows it (`KMSClient` -> `KMS-Client`, `JWTToken` -> `JWT-Token`).
# `MFASettings` -> `MFA-Settings` still matches mfa. Measured: the second seam
# changed 0 further derivations over the 7,822-path corpus.
#
# CONCATENATED ACRONYMS HAVE NO SEAM AT ALL (/codex-review rounds 3-4 of #562).
# `AWSKMSClient`, `AWSRLSClient`, `GCPHSM2Provider`: two acronyms side by side
# are one uppercase run, and no camelCase rule can find the border inside it.
# Rounds 3 and 4 each found one more spelling of this. The fix is to name the
# tokens: every SECURITY ACRONYM the table uses (ACRONYMS, derived from the
# rows after they load, never hand-listed) gets a seam on both sides wherever
# it sits in the acronym part of an uppercase run: `AWS-KMS-2Client`.
#
# "The acronym part" follows the same camelCase rule as the hump pass. When a
# run is followed by a lower-case WORD (two or more lower-case letters), its
# last capital starts that word, so `URLSearchParams` is `URL`+`Search` and
# `RLS` is never a token. That case is one of the 22 measured false positives
# behind #150, pinned in route-from-diff.test.sh. A single lower-case letter
# followed by a digit is a version marker, not a word: `KMSv2` keeps `KMS`.
#
# AMBIGUOUS BY CONSTRUCTION, and resolved the same way every time. An
# upper-case acronym glued to a lower-case word after a prefix
# (`awsKMSclient`) has the `URLSearch` shape and does not seam. A capitalised
# word that starts with an acronym's letters (`Hsmith`) reads like `Hsm`+`ith`
# and does match, because acronym rows are bounded on the LEFT only (the
# canon convention for rls/mfa/totp/jwt/rbac, now kms/hsm too). Each choice is
# pinned in route-keys.test.sh's generated matrix.
ACRONYMS=()
seam_form() {   # sets _SEAM; pure bash, no spawn
  local s="$1" out="" i=0 n b e run j U hit c1 c2
  _SEAM="$s"
  [ "${#ACRONYMS[@]}" -gt 0 ] || return 0
  case "$s" in *[A-Z][A-Z]*) ;; *) return 0 ;; esac
  n=${#s}
  while [ "$i" -lt "$n" ]; do
    case "${s:$i:1}" in
      [A-Z]) ;;
      *) out="$out${s:$i:1}"; i=$((i+1)); continue ;;
    esac
    b=$i; while [ "$b" -lt "$n" ] && case "${s:$b:1}" in [A-Z]) true ;; *) false ;; esac; do b=$((b+1)); done
    e=$b
    c1="${s:$b:1}"; c2="${s:$((b+1)):1}"
    case "$c1" in [a-z]) case "$c2" in [a-z]) e=$((b-1)) ;; esac ;; esac
    run="${s:$i:$((e-i))}"; j=0
    while [ "$j" -lt "${#run}" ]; do
      hit=""
      for U in "${ACRONYMS[@]}"; do
        if [ "${run:$j:${#U}}" = "$U" ]; then hit="$U"; break; fi
      done
      if [ -n "$hit" ]; then out="$out-$hit-"; j=$((j+${#hit}))
      else out="$out${run:$j:1}"; j=$((j+1)); fi
    done
    out="$out${s:$e:$((b-e))}"; i=$b
  done
  _SEAM="$out"
}
hump_form() {   # sets _HUMP; pure bash, no spawn
  local s="$1" out="" prev="" c next i n
  _HUMP="$s"
  case "$s" in *[A-Z]*) ;; *) return 0 ;; esac
  n=${#s}; i=0
  while [ "$i" -lt "$n" ]; do
    c="${s:$i:1}"; next="${s:$((i+1)):1}"
    case "$prev$c" in
      [a-z0-9][A-Z]) out="$out-" ;;
      [A-Z][A-Z]) case "$next" in [a-z]) out="$out-" ;; esac ;;
    esac
    out="$out$c"; prev="$c"; i=$((i+1))
  done
  _HUMP="$out"
}
FILES=()
MATCHFORM=()
HUMPFORM=()
# One line of the path list. Lines that are empty or whitespace-only are skipped,
# as the `grep -v '^[[:space:]]*$'` that used to front this did (#555 removed the
# grep: it was the process that blocked on an open, silent stdin).
add_one() { local line="$1" unq
  [[ $line =~ ^[[:space:]]*$ ]] && return 0
  line="${line%$'\r'}"   # tolerate a CRLF-delimited path list (#131 defence in depth)
  case "$line" in '') return 0;; esac
  # #180: normalize BEFORE matching, and refuse rather than degrade. Only a
  # QUOTED token needs the decoder; unquote_path prints any other one verbatim,
  # so skipping its `$(…)` there saves a fork per file and changes nothing (#555).
  case "$line" in
    '"'*) if ! unq=$(unquote_path "$line"); then die_unresolvable_path "$line"; fi ;;
    *)    unq="$line" ;;
  esac
  FILES+=("$unq")
  # TRIM ON BYTES, NOT ON THE SPACE CLASS. The first cut used `[[:space:]]`,
  # which under LC_ALL=C is ASCII-only — so a trailing NBSP walked straight back
  # through the hole the trim exists to close. Measured on that cut:
  #   db/schema.sql<U+00A0>          -> STANDARD FEATURE standard   (exit 0)
  #   apps/web/middleware.ts<U+00A0> -> STANDARD FEATURE codex=false (exit 0)
  # against SCHEMA/full and AUTH/full+codex for the ASCII-space spellings the
  # same cut DID handle. Fixing the space and leaving every other byte is the
  # instance-not-class mistake this file has now made four times (OBS-191).
  #
  # `[[:graph:]]` under LC_ALL=C is exactly 0x21-0x7E, so "not graph" covers
  # space, every control byte, AND every byte >= 0x80 — one class instead of an
  # enumeration. Verified on bash 3.2: `abc<NBSP>` trims to `abc`.
  trimmed="${unq#"${unq%%[[:graph:]]*}"}"
  trimmed="${trimmed%"${trimmed##*[[:graph:]]}"}"
  MATCHFORM+=("$trimmed")
  # HUMPFORM is filled after the tables load (section 3b): the acronym seams need
  # the token list the rows define.
}
mode="${1:-}"
if [ "$mode" = "--stdin" ]; then
  # #555: `--stdin` HUNG on Windows, twice, in close-out runs. The read was a
  # plain `grep` on stdin, and a stdin that is open but never written (a
  # terminal, or a parent that never closes its end of the pipe) blocks it
  # forever. A caller's 60 s kill then left nothing but "could not be derived".
  # Two named refusals instead:
  #   · stdin is a TERMINAL: nobody piped a list in. Refused at once, exit 2.
  #   · no line arrives within ROUTE_FROM_DIFF_STDIN_TIMEOUT seconds (default
  #     30; per line, so a long list that keeps flowing is never cut off).
  #     Refused, exit 3, the "cannot resolve" code, so no caller reads it as a
  #     route. A CLOSED stdin is not this case: it is EOF, an empty list, and
  #     the "no changed files" refusal below.
  [ -t 0 ] && die "--stdin: standard input is a terminal, so no path list was piped in (git diff --name-only <range> | route-from-diff.sh --stdin)" 2
  _wait="${ROUTE_FROM_DIFF_STDIN_TIMEOUT:-30}"
  case "$_wait" in ''|*[!0-9]*|0) die "ROUTE_FROM_DIFF_STDIN_TIMEOUT must be a whole number of seconds above 0; got '$_wait'" 2 ;; esac
  while :; do
    line=""
    IFS= read -r -t "$_wait" line; _rc=$?
    if [ "$_rc" -gt 128 ]; then
      die "--stdin: no input for ${_wait}s — stdin is open but nothing was written to it (#555). Pipe the path list and close the pipe." 3
    fi
    [ -n "$line" ] && add_one "$line"
    [ "$_rc" -eq 0 ] || break   # EOF (an unterminated last line was taken above)
  done
elif [ -n "$mode" ]; then
  # THE RANGE IS AGENT-SUPPLIED, SO IT IS NOT ALLOWED TO BE AN OPTION.
  # `review-adversarial.js` and `codex-review.js` pass `target.slice(6)` straight
  # through, so whatever follows `range:` in a review invocation lands here as
  # git's first positional argument. Without this guard a leading `-` is consumed
  # as a git OPTION, and `git diff --output=<path>` truncates and writes an
  # arbitrary file — from a hook that is supposed to be a pure read-only
  # function. Round-2 review, on a line this change rewrote.
  #
  # ⚠️ THIS GUARD PROTECTS THIS SCRIPT'S OWN `git` CALL, AND THAT IS THE WHOLE
  # OF WHAT IT PROTECTS. Round 3 proved the class is wider: both Node consumers
  # SWALLOW this exit 2 (`try { … } catch { derived = null }`) and then run
  # `git diff --name-only` with the SAME value themselves, so the sentinel file
  # was still destroyed end-to-end. A matching guard was added to those two
  # executors and round 4 proved IT bypassable — it normalized the target
  # differently from the code it guarded (`RANGE:--output=<path>` passed the
  # guard and still truncated the file), and `codex-review.js` interpolates the
  # target into a SHELL STRING, where a single leading-character check is the
  # wrong shape entirely. That guard was REVERTED rather than iterated a fifth
  # time; the consumer-side problem is #264, which needs an allowlist on the
  # target's shape, not a blacklist on its first byte.
  #
  # So: this refusal is real and tested, and it is NOT a fix for the caller.
  # Saying so here is the point — a guard whose comment claims more than it
  # does is the #176 class inside the fix for it.
  #
  # `--` is not the fix here: `git diff -- <x>` makes <x> a PATHSPEC, which
  # silently changes what is being classified. Refusing is the only reading that
  # keeps the argument meaning what the caller intended.
  case "$mode" in
    -*) die "range must not begin with '-' (refusing to let '$mode' be read as a git option)" 2 ;;
  esac
  # treat $1 as a git range; capture git's own failure explicitly.
  # `-c core.quotepath=false` stops git quoting non-ASCII paths in the first
  # place (#180) — belt to unquote_path's braces. It is NOT sufficient on its
  # own: git still quotes paths containing `"`, `\` or control bytes, and the
  # --stdin contract accepts lists from callers canon does not control, so the
  # parser stays the durable line of defence (exactly as it is for CR after #131).
  # `--no-renames` (1.8, #806 part 3): with rename detection on (git's default,
  # or diff.renames in config) --name-only names only a rename's NEW path, so a
  # migration moved to docs/ classified as a docs change. Every moved file is a
  # delete plus an add here, so both of its paths are classified (the merge gate's
  # #479 rule).
  if ! raw=$(git -c core.quotepath=false diff --no-renames --name-only "$mode" 2>/dev/null); then
    die "git diff failed for range '$mode' — cannot resolve route" 3
  fi
  while IFS= read -r line; do add_one "$line"; done <<< "$raw"
else
  die "usage: route-from-diff.sh <base>..<head> | --stdin" 2
fi
[ "${#FILES[@]}" -gt 0 ] || die "no changed files — cannot resolve route" 3

# ── 2. Rank helpers ────────────────────────────────────────────────────────
# DISTINCT ranks — no ties (round-2 MUST_FIX: UI FEATURE and STANDARD FEATURE
# shared rank 2, so a component + plain-.ts diff reported either route by git's
# alphabetical file order, silently dropping UI's design-review obligation on
# the common "server action + component" PR). UI outranks STANDARD (it adds the
# UX/design-review hat); order-independence is now structural.
# The ranks are returned in a variable (`_rank`), never printed for a `$(…)` to
# capture: a command substitution is a fork, and this runs once per match (#555).
route_rank() { case "$1" in
  "AUTH/SECURITY") _rank=5;; "SCHEMA/MIGRATION") _rank=4;; "UI FEATURE") _rank=3;;
  "STANDARD FEATURE") _rank=2;; "TYPO/DOC") _rank=1;; *) _rank=0;;
esac; }
# RIGOR RANKS, AND WHY `none` IS 1 RATHER THAN 0 (#324). `none` is a REAL level —
# "no heavyweight review runs here" — and it must outrank the UNKNOWN bucket, which
# stays 0. Collapsing them would make a corrupted token compare EQUAL to a
# deliberate `none`, so a table typo would read as a deliberate exemption. The
# floor comparison in admin-merge-gate.sh §4b is `claimed < derived`, so an
# unknown-vs-none tie there is the difference between refusing a merge and
# exempting it. Keep the two distinct.
#
# `light` is retained though NO canonical row emits it any more: #324 moved
# TYPO/DOC and UI FEATURE to `none`. A FORK's table may still carry `light`, and
# admin-merge-gate parses `rigor:` out of posted verdict blocks that pre-date this
# change. Dropping the token would silently demote both to the unknown bucket.
rigor_rank() { case "$1" in full) _rank=4;; standard) _rank=3;; light) _rank=2;; none) _rank=1;; *) _rank=0;; esac; }

# ── 3. Classify every file against the table ───────────────────────────────
# Load table rows once (skip comments/blank).
declare -a RX RT RG CX MONEYROW
# MONEY SCOPE (#349). Regexes declared by `MONEY-SCOPE` rows. EMPTY BY DEFAULT,
# and empty means "the money vocabulary applies everywhere" — i.e. exactly the
# behaviour before #349. Narrowing is opt-in, so no fork silently loses money
# enforcement by upgrading.
# ASSIGNED, not merely declared: under `set -u`, `declare -a X` leaves X UNSET, so
# `${#X[@]}` raises "unbound variable" on bash 3.2 and 4.x. That error does not
# abort the loop — it makes the scope test fail and EVERY money row gets skipped,
# so `lib/payments/settle.ts` derives rigor `none`. Silent total loss of money
# enforcement from a declaration style. `=()` assigns a real empty array.
MONEY_SCOPE=()
AC_RX=()
# Strip CR at the SOURCE so a CRLF checkout of the table cannot corrupt its
# TRAILING field — the `codex` boolean — into "true\r", which never equals
# "true" and silently derives codex:false, disabling the mandatory AUTH/SECURITY
# /codex gate on every Windows checkout (#131). `tr` up front cleans every field,
# not just a post-hoc patch on one. Process substitution (not a pipe) keeps the
# loop in THIS shell so the arrays persist (bash 3.2-safe).
#
# #555: the stripping happens in-process, field by field, instead of in a `tr`
# behind a process substitution (two forks). Same effect: every CR in every
# field is removed before any field is read.
# `|| [ -n "$rx" ]` keeps a LAST row that has no trailing newline. Without it,
# `read` returns non-zero on that row and the loop drops it silently (#541,
# found while adding the extension reader below, which has the same guard).
while IFS=$'\t' read -r rx rt rg cx || [ -n "$rx" ]; do
  rx="${rx//$'\r'/}"; rt="${rt//$'\r'/}"; rg="${rg//$'\r'/}"; cx="${cx//$'\r'/}"
  case "$rx" in ''|'#'*) continue;; esac
  # Fail LOUD on a corrupted gate field. A security requirement must never
  # default to "not required" on a parse error (#131) — after CR-stripping, a
  # value that is still not one of the known tokens is real corruption, so stop
  # rather than under-enforce silently.
  case "$rg" in none|light|standard|full) ;; *) die "malformed route table: pattern '$rx' has bad rigor '$rg' in $TABLE" 2;; esac
  case "$cx" in true|false) ;; *) die "malformed route table: pattern '$rx' has bad codex flag '$cx' in $TABLE (normalize the table to LF — a CRLF checkout corrupts the trailing field)" 2;; esac
  # MONEY-SCOPE rows are DECLARATIONS, not classifications (#349). They say WHERE
  # the money vocabulary is allowed to fire. Validated above like every other row
  # so the file stays uniform and a typo still stops the build; their rigor/codex
  # columns are ignored and are written `none`/`false` by convention.
  if [ "$rt" = "MONEY-SCOPE" ]; then MONEY_SCOPE+=("$rx"); continue; fi
  # AUTH-CRITICAL rows are DECLARATIONS too (1.5, #638 §2): they classify
  # nothing, so the route a file derives is unchanged, and they mark the files
  # that owe ONE deep security review on the final head (section 3c).
  if [ "$rt" = "AUTH-CRITICAL" ]; then AC_RX+=("$rx"); continue; fi
  # MONEY rows carry route=MONEY in the table and classify as STANDARD FEATURE —
  # the header has always said "MONEY is not a 7th route". Before #349 they were
  # written as STANDARD FEATURE directly, which made them INDISTINGUISHABLE from
  # the enforcement-tier rows that share all three columns. Scoping needs to tell
  # them apart, so the distinction moves into the data instead of living in a
  # comment.
  _money=0
  if [ "$rt" = "MONEY" ]; then _money=1; rt="STANDARD FEATURE"; fi
  RX+=("$rx"); RT+=("$rt"); RG+=("$rg"); CX+=("$cx"); MONEYROW+=("$_money")
done < "$TABLE"

# ── ROUTE-TABLE EXTENSION (#541) ─ a fork's own rows, kept out of canon's file ──
# A fork's project-specific paths (LMZ's `utils/erc3643_driver.py`, its
# `contracts/scripts/` key scripts, the `^supporting/.*/api/` row that caught LMZ
# #230) used to live as edits to route-table.tsv, and a re-vend overwrote them.
# That is the #192 lesson. They now go in `.claude/route-table.local.tsv`. Canon
# never ships that file, so a vend never touches it. It is read AFTER the canon
# table and its rows join the same strictest-wins union.
#
# It sits beside the hooks directory, not inside it, so a whole-directory copy of
# .claude/hooks/ cannot carry or clobber it. It is resolved from SCRIPT_DIR, the
# same tree the canon table comes from. In a Desktop worktree session hooks run
# from the main checkout, so table and extension always come from one checkout.
# ROUTE_TABLE_LOCAL overrides the path, as ROUTE_TABLE does for the table. An
# override that names a missing file is an error. A missing DEFAULT file just
# means the fork has no rows of its own.
#
# ESCALATE-ONLY. A local row can add strictness and nothing else:
#   - no TYPO/DOC row, and no rigor below `standard`. A file that matches no row
#     falls to STANDARD/standard, so a local `\.ts$  UI FEATURE  none` row would
#     LOWER every unmatched .ts file from standard to none.
#   - no MONEY-SCOPE row. Scope NARROWS the money rows.
#   - a route carries its canon contract: AUTH/SECURITY and MONEY rows are
#     full + true, SCHEMA/MIGRATION rows are full.
#   - no backreference in the pattern, and the file is not a symlink.
# Narrowing canon is still possible, as an edit to route-table.tsv recorded as a
# vend deviation. That keeps every weakening in the one file a re-vend diffs.
#
# FAIL CLOSED. A malformed row is exit 2 with no JSON, the same answer as a
# malformed canon row. In admin-merge-gate.sh that is "cannot derive": §4b
# BLOCKS the merge, the trip-wire scan counts every file as a hit, and the codex
# effort floor goes to xhigh. per-pr-reviewer.sh grants no rigor:none exemption.
# The Node executors (codex-review.js, review-adversarial.js) still fall back to
# the caller's label on any non-zero exit, which is the #257 carve-out described
# at die_unresolvable_path. The gate is what makes this closed, and it blocks.
# Skipping the row would be the silent version. "Malformed" means the wrong
# field count, an unknown or weakening token, or a regex grep cannot compile.
# grep exits 2 on a bad regex, and the match loop below would read that as
# "no match".
LOCAL_TABLE="${ROUTE_TABLE_LOCAL:-$SCRIPT_DIR/../route-table.local.tsv}"
# `-L` is tested alongside `-e` everywhere here because `-e` follows a link: a
# DANGLING symlink is `! -e`, so testing `-e` alone read it as "no extension" and
# silently dropped every fork row (/codex-review round 2 of #562).
if [ -n "${ROUTE_TABLE_LOCAL:-}" ] && [ ! -e "$LOCAL_TABLE" ] && [ ! -L "$LOCAL_TABLE" ]; then
  die "route table extension not found: $LOCAL_TABLE (ROUTE_TABLE_LOCAL names it)" 2
fi
if [ -e "$LOCAL_TABLE" ] || [ -L "$LOCAL_TABLE" ]; then
  # Not a symlink, dangling or not: `-f` follows one, and a committed link could
  # point the router at any file on the machine that runs it.
  [ ! -L "$LOCAL_TABLE" ] || die "route table extension is a symlink, which is refused: $LOCAL_TABLE" 2
  { [ -f "$LOCAL_TABLE" ] && [ -r "$LOCAL_TABLE" ]; } || die "route table extension is not a readable file: $LOCAL_TABLE" 2
  # The message echoes fields from the file; die() strips their control bytes.
  _bad() { die "malformed route table extension: $LOCAL_TABLE line $_ln: $1" 2; }
  _ln=0
  while IFS= read -r _line || [ -n "$_line" ]; do
    _ln=$((_ln+1))
    _line="${_line%$'\r'}"
    case "${_line//[[:space:]]/}" in ''|'#'*) continue;; esac
    _tabs="${_line//[!$'\t']/}"
    [ "${#_tabs}" -eq 3 ] || _bad "want 4 TAB-separated fields (<regex> <route> <rigor> <codex>), got $(( ${#_tabs} + 1 ))"
    IFS=$'\t' read -r rx rt rg cx <<<"$_line"
    case "$rt" in
      "AUTH/SECURITY"|"SCHEMA/MIGRATION"|"UI FEATURE"|"STANDARD FEATURE"|MONEY|AUTH-CRITICAL) ;;
      "TYPO/DOC"|MONEY-SCOPE) _bad "route '$rt' can only weaken a derivation; a local row may only add strictness" ;;
      *) _bad "unknown route '$rt'" ;;
    esac
    case "$rg" in
      standard|full) ;;
      none|light) _bad "rigor '$rg' is below the catch-all floor (standard); a local row may only add strictness" ;;
      *) _bad "bad rigor '$rg'" ;;
    esac
    case "$cx" in true|false) ;; *) _bad "bad codex flag '$cx'" ;; esac
    # A ROUTE CARRIES ITS CANON CONTRACT. AUTH/SECURITY and MONEY are full + codex
    # everywhere in canon, and SCHEMA/MIGRATION is full. A local
    # `AUTH/SECURITY standard false` row weakened nothing (a file matching no row
    # is standard already) but it LOOKED like an AUTH rule while owing less than
    # one (/codex-review of #562, refuted as High, kept as a footgun). Refused.
    case "$rt" in
      "AUTH/SECURITY"|MONEY|AUTH-CRITICAL)
        { [ "$rg" = full ] && [ "$cx" = true ]; } || _bad "route '$rt' must be 'full' + 'true', as every canon $rt row is; got '$rg' + '$cx'" ;;
      "SCHEMA/MIGRATION")
        [ "$rg" = full ] || _bad "route '$rt' must be 'full', as every canon $rt row is; got '$rg'" ;;
    esac
    printf 'x' | grep -qiE -e "$rx" 2>/dev/null
    [ $? -le 1 ] || _bad "pattern '$rx' is not a valid extended regex"
    # NO BACKREFERENCES. They are the one ERE feature whose matching cost is not
    # linear (GNU grep falls back from its DFA), and every changed path is run
    # through every row. A path-classifying row never needs one.
    case "$rx" in *\\[1-9]*) _bad "pattern '$rx' uses a backreference (\\1-\\9), which routing never needs" ;; esac
    # A local AUTH-CRITICAL row only ADDS files that owe the security review.
    if [ "$rt" = "AUTH-CRITICAL" ]; then AC_RX+=("$rx"); continue; fi
    _money=0
    if [ "$rt" = "MONEY" ]; then _money=1; rt="STANDARD FEATURE"; fi
    RX+=("$rx"); RT+=("$rt"); RG+=("$rg"); CX+=("$cx"); MONEYROW+=("$_money")
  done < "$LOCAL_TABLE"
fi

# ── 3b. Derive the acronyms, build the match forms, match each row ONCE ──────
#
# ACRONYMS, DERIVED FROM THE ROWS (see seam_form). A row token is an acronym when
# it is 2-4 lower-case letters standing right after the boundary group
# `(^|[/_.-])`, bare (`(^|[/_.-])rls`) or as an alternative in a group
# (`(^|[/_.-])(mfa|totp|jwt)`), and ended by `|` or the end of the pattern. On
# canon's table that is rls mfa totp jwt rbac kms hsm. It is never a hand list,
# so a new acronym row, canon or fork-local, is tokenised the day it is added.
# Longer runs (`signers?`, `task[-_]?def…`) are words, and the hump pass
# handles them.
_acr_re='\(\^\|\[/_\.-\]\)(\(([a-z|]+)\)|([a-z]+))(\||$)'
for _rx in "${RX[@]}"; do
  _rest="$_rx"
  while [[ $_rest =~ $_acr_re ]]; do
    # Group 2 is the `(a|b)` form's alternatives, group 3 the bare token; one of
    # them is empty. Group 4 is the `|`-or-end terminator.
    _alts="${BASH_REMATCH[2]}${BASH_REMATCH[3]}"
    _rest="${_rest#*"${BASH_REMATCH[0]}"}"
    _old_ifs="$IFS"; IFS='|'
    for _a in $_alts; do
      IFS="$_old_ifs"
      case "${#_a}" in 2|3|4) ;; *) continue ;; esac
      _U=$(printf '%s' "$_a" | tr 'a-z' 'A-Z')
      case " ${ACRONYMS[*]-} " in *" $_U "*) ;; *) ACRONYMS+=("$_U") ;; esac
    done
    IFS="$_old_ifs"
  done
done

# THE MATCH FORMS. Per file: the trimmed path, and the seamed + humped form.
# A row fires if it matches EITHER, so the second form can only add matches.
HUMPFORM=()
for _m in "${MATCHFORM[@]}"; do
  seam_form "$_m"; hump_form "$_SEAM"; HUMPFORM+=("$_HUMP")
done

# NO PROCESS PER TEST, AND THE SAME ANSWERS (#562 then #555). #562 replaced the
# per-file `printf | grep` with ONE grep per row over every file at once (the
# per-file form was rows x files processes, ~30 s per call on Windows). #555 goes
# the rest of the way: the rows match IN-PROCESS with rx_match (section 0), so a
# classification forks nothing per row either. At the ~0.6 s per fork measured on
# a loaded Windows box, one grep per row (~65 of them) was still ~40 s, close to
# the 60 s callers kill at. The answer is unchanged: the same rows, in the same
# order, against the same two forms per file (the trimmed form and the humped
# form); a row hits a file if it matches EITHER. route-from-diff.test.sh pins the
# old per-file answers and the parity of rx_match with `grep -E`; route-keys.test.sh
# pins the two-form behaviour #562 added.
HITS=(); INSCOPE=(); DOCF=(); EXEMPTF=(); ACF=()
_k=0
while [ "$_k" -lt "${#MATCHFORM[@]}" ]; do
  _mf="${MATCHFORM[$_k]}"; _hf="${HUMPFORM[$_k]}"
  for _i in "${!RX[@]}"; do
    if rx_match "${RX[$_i]}" "$_mf" || rx_match "${RX[$_i]}" "$_hf"; then HITS[$_k]="${HITS[$_k]-} $_i"; fi
  done
  for _sc in "${MONEY_SCOPE[@]-}"; do
    [ -n "$_sc" ] || continue
    if rx_match "$_sc" "$_mf" || rx_match "$_sc" "$_hf"; then INSCOPE[$_k]=1; break; fi
  done
  for _ac in "${AC_RX[@]-}"; do
    [ -n "$_ac" ] || continue
    if rx_match "$_ac" "$_mf" || rx_match "$_ac" "$_hf"; then ACF[$_k]=1; break; fi
  done
  # Docs precedence and its exemption read the trimmed form alone, as #562's did.
  if rx_match '(\.mdx?$)|((^|/)LICENSE([.-]|$))' "$_mf"; then DOCF[$_k]=1; fi
  if rx_match_cs '(^|/)\.claude/(skills|agents)/' "$_mf"; then EXEMPTF[$_k]=1; fi
  _k=$((_k+1))
done
# Ranks per row, computed once, so the per-file loop forks nothing. The case
# arms mirror route_rank / rigor_rank exactly. A `$(…)` per row would cost a
# fork each, which is most of a second per hundred rows on Windows.
RRK=(); GRK=()
for _i in "${!RX[@]}"; do
  case "${RT[$_i]}" in
    "AUTH/SECURITY") RRK[$_i]=5;; "SCHEMA/MIGRATION") RRK[$_i]=4;; "UI FEATURE") RRK[$_i]=3;;
    "STANDARD FEATURE") RRK[$_i]=2;; "TYPO/DOC") RRK[$_i]=1;; *) RRK[$_i]=0;;
  esac
  case "${RG[$_i]}" in
    full) GRK[$_i]=4;; standard) GRK[$_i]=3;; light) GRK[$_i]=2;; none) GRK[$_i]=1;; *) GRK[$_i]=0;;
  esac
done
# rigor_rank returns in _rank (no `$(…)` fork, #555), so read it from there.
rigor_rank standard; STD_RRIG=$_rank

best_route="STANDARD FEATURE"; best_rrank=0   # start below TYPO so first real match wins
# THE INITIAL VALUE IS THE DOCS-ONLY ANSWER, NOT JUST A SEED (#324). The
# docs-precedence branch below sets a per-file rigor but deliberately never raises
# the global max, so on an all-docs diff NOTHING writes best_rigor and this
# initialiser IS the emitted value. It read `light` for as long as TYPO/DOC did;
# moving the table rows to `none` without moving this line would have left every
# .md-only diff reporting `light` from here while the table said otherwise.
best_rigor="none"; rigor_rank none; best_rrig=$_rank
codex="false"
declare -a matched_for_best=()
declare -a std_default_files=()

fidx=-1
for f in "${FILES[@]}"; do
  fidx=$((fidx+1))
  # `m` is what the RULES see; `f` is what `matched` reports. See MATCHFORM above.
  # The rows this file matched (either form), in row order, from section 3b.
  # Docs precedence below reads the trimmed form alone (DOCF / EXEMPTF).
  file_hits="${HITS[$fidx]-}"
  file_route=""; file_rigor=""; frank=-1
  # DOCS PRECEDENCE (per file): a documentation file is TYPO/DOC regardless of
  # what words appear in its path — a doc under docs/api/ is documentation, not
  # an API route. So it must NOT inherit AUTH/codex from a substring like `api`.
  # Without this, `docs/api/overview.md` over-classified as AUTH (round-1 NOTE).
  # Precedence applies only to UNAMBIGUOUS documentation — prose doc
  # extensions (.md/.mdx) and LICENSE. NOT the docs/ path segment or .txt
  # (round-3 NOTE): a code file can live under a docs/ package
  # (docs/app/api/login.ts is a real server route — verified: it derives
  # AUTH/SECURITY even under docs/) or carry .txt, and an
  # agent controls the path — so those must NOT lower the gate to light/
  # no-codex. Those still classify as TYPO/DOC on their OWN (via the table's
  # normal path), just without overriding a risky match on the same file.
  #
  # That last sentence was FALSE for five months. The table loop below opened
  # with `[ "${RT[$i]}" = "TYPO/DOC" ] && continue   # doc rows handled above`,
  # which skipped every TYPO/DOC row — so `(^|/)docs/` and `\.txt$` were dead
  # rows and a docs-only .html or .txt diff derived STANDARD FEATURE. Measured
  # before the fix: docs/guide.html -> standard, docs/notes.txt -> standard,
  # while README.md -> light via the precedence branch above. Every close-out PR
  # in this repo touches docs/manual/index.html, so every one was reviewed at
  # 3 dimensions/full effort instead of 2/low — roughly double, indefinitely.
  #
  # The `continue` is removed, which is a RESTORATION rather than a change of
  # semantics: those two patterns now participate in the normal rank union, so
  # they classify as TYPO/DOC only when nothing stricter matches the same file.
  # The security property the paragraph above protects is untouched —
  # docs/app/api/login.ts still escalates, because AUTH outranks TYPO/DOC.
  # That example is VERIFIED, not asserted, and it is deliberately NOT
  # docs/src/api/route.ts: #130 narrowed the api rule to SERVER-anchored roots,
  # so a client-style src/api/ path matches no risky row and derives TYPO/DOC.
  # An earlier draft of this very paragraph cited it as "a real server route" —
  # a comment asserting exactly the property that was broken, which is the
  # failure class this fix exists to close. Both paths are pinned as cases.
  is_doc=""
  # `(\.mdx?$)|((^|/)LICENSE([.-]|$))`, case-insensitive, matched in section 3b.
  if [ "${DOCF[$fidx]-}" = 1 ]; then is_doc=1; fi
  # ── ENFORCEMENT-TIER EXEMPTION (#390) ───────────────────────────────────────
  # Docs precedence rests on a premise: "a documentation file is documentation."
  # Under .claude/skills/ and .claude/agents/ that premise is FALSE. A SKILL.md is
  # not prose about a skill, it IS the skill — the instructions the agent loads and
  # executes. lane-implementer.md IS the lane's contract. They carry a doc
  # EXTENSION by convention and are executable policy by nature.
  #
  # So before this line, every one of them derived TYPO/DOC / rigor `none`: a PR
  # rewriting what /deep-review does, or what an implementation lane is contracted
  # to do, owed NO review at all. The enforcement-tier rows below could not reach
  # them either — docs precedence returns before the table loop runs, which is why
  # a row alone does not fix this and `.claude/hooks/README.md` still derives
  # `none` today.
  #
  # SCOPED TO THOSE TWO DIRECTORIES, ON A MEASUREMENT, not to .claude/ entire.
  # Over the last 300 commits on main, newly escalated commits:
  #     (^|/)\.claude/                     6 commits, and it sweeps in
  #                                        .claude/workflows/README.md, which is
  #                                        genuine prose about the workflows
  #     (^|/)\.claude/(skills|agents)/     4 commits, zero genuine docs
  # The narrow form is both CHEAPER and MORE ACCURATE, so there is no trade to
  # make here. docs precedence keeps doing its job everywhere else, including the
  # case it was written for (docs/api/overview.md must not inherit AUTH from the
  # word `api`) and including README.md inside the enforcement tier.
  #
  # THE RULE, so a future directory is derivable rather than guessed: exempt a
  # path whose .md files are LOADED AND EXECUTED AS INSTRUCTIONS. Prose about the
  # machinery stays documentation. This is a semantic test, not a list of
  # exceptions — the enumeration shape #250 option 2 was rejected for.
  # `(^|/)\.claude/(skills|agents)/`, case-SENSITIVE, matched in section 3b.
  if [ -n "$is_doc" ] && [ "${EXEMPTF[$fidx]-}" = 1 ]; then is_doc=""; fi
  if [ -n "$is_doc" ]; then
    file_route="TYPO/DOC"; frank=1; file_rigor="none"
    # `none` never raises the global max; docs contribute no codex.
  else
  for i in $file_hits; do
    {
      # ── MONEY SCOPE (#349) ──────────────────────────────────────────────────
      # A money row fires only where money code actually lives, IF the project
      # said where that is. With no MONEY-SCOPE declared this branch is inert and
      # behaviour is identical to before.
      #
      # WHY SCOPING AND NOT ANCHORING, because the issue title says "unanchored"
      # and the obvious fix does not work. MEASURED: `(^|/)wallet` still matches
      # `frontend/apps/marketplace/src/redux/wallet/index.ts`, because the
      # offender is a path SEGMENT literally named `wallet/`. Anchoring the four
      # bare words leaves the reported symptom exactly in place while making the
      # issue read as fixed — and it simultaneously worsens the OTHER direction,
      # since tighter spellings miss more real money paths (liquid-manzana's
      # payment service is called `paymaster`, which `(^|/)payment` never matched,
      # so a purchase-atomicity fix with no compensating transaction routed
      # `standard` + codex:false).
      #
      # The two failure directions trade against each other under ANY substring
      # scheme — loosen and a frontend slice pays for full+codex forever, tighten
      # and a payment service routes as ordinary work, invisibly. That is the
      # signal the MECHANISM is wrong rather than the vocabulary, so the fix is
      # not a spelling. A project states where its money lives; canon stops
      # guessing.
      # In scope = any MONEY-SCOPE pattern matched either form (section 3b).
      if [ "${MONEYROW[$i]}" = "1" ] && [ "${#MONEY_SCOPE[@]}" -gt 0 ]; then
        [ "${INSCOPE[$fidx]-}" = 1 ] || continue
      fi
      r="${RT[$i]}"; rr="${RRK[$i]}"
      [ "${CX[$i]}" = "true" ] && codex="true"
      # within a single file, keep its strictest matched route for reporting
      if [ "$rr" -gt "$frank" ]; then frank="$rr"; file_route="$r"; file_rigor="${RG[$i]}"; fi
      # rigor unions globally regardless of which route "wins"
      if [ "${GRK[$i]}" -gt "$best_rrig" ]; then best_rigor="${RG[$i]}"; best_rrig="${GRK[$i]}"; fi
    }
  done
  fi
  if [ -z "$file_route" ]; then
    # matched no row → STANDARD FEATURE (the safe default; NEVER TYPO/DOC)
    file_route="STANDARD FEATURE"; frank=2
    std_default_files+=("$f")
    # THE CATCH-ALL FLOOR, VIA rigor_rank RATHER THAN A LITERAL (#324). This read
    # `-lt 2 … best_rrig=2`, where 2 was `standard`'s rank under the pre-#324
    # numbering. Inserting `none` at the bottom shifted standard to 3, and a bare
    # literal here would have pinned the floor to `light` while still CALLING it
    # standard — a file matching no row (27% of them, per #324's measurement)
    # would have derived a rigor below the one this branch exists to guarantee.
    # Asking rigor_rank keeps the floor tied to the vocabulary it floors.
    # STD_RRIG is `$(rigor_rank standard)`, computed once in section 3b.
    if [ "$best_rrig" -lt "$STD_RRIG" ]; then
      best_rigor="standard"; best_rrig="$STD_RRIG"
    fi
  fi
  # promote the reported route to the strictest seen across files
  if [ "$frank" -gt "$best_rrank" ]; then
    best_rrank="$frank"; best_route="$file_route"; matched_for_best=("$f")
  elif [ "$frank" -eq "$best_rrank" ] && [ "$file_route" = "$best_route" ]; then
    matched_for_best+=("$f")
  fi
done

# ── 3c. AUTH-CRITICAL (1.5, LCX 1.9y, #638 §2) ─────────────────────────────────
# The narrow class that owes ONE deep security review on the PR's final head:
# session/token handling, the auth gate/proxy/middleware, RBAC/permission logic,
# crypto/hashing/secrets handling, and RLS / SECURITY DEFINER. Charles: "no 25
# xhigh runs for a renamed field", so it is NOT the AUTH/SECURITY route (which
# also covers login pages, .env and key files) and it never changes a route.
# A file is auth-critical when it matches an AUTH-CRITICAL row (table, or a
# fork's local table) AND none of these, which stay on their normal routes:
#   · documentation (the same docs precedence as section 3, skills/agents exempt)
#   · tests, mocks, fixtures, stories
#   · styling and assets: stylesheets and images
#   · locale/message CATALOGUES: a data file (.json .yaml .po .properties …)
#     under locales/, i18n/, messages/ or translations/
# NO EXEMPTION DROPS CODE THAT CAN CARRY AUTH LOGIC (1.6, codex r7 on #660). The
# first cuts exempted UI components unless a name or directory list said
# otherwise, and every list was short of a real case: src/crypto/Settings.tsx,
# src/secrets/Editor.tsx and src/policy/Editor.tsx left the class. So a component
# file (.tsx .jsx .vue .svelte) that matches an AUTH-CRITICAL row is critical,
# .html (inline script) is not "styling", and a messages/ directory exempts only
# its catalogue files (messages/verify-signature.ts is code). The cost is a
# security review on some screens (AuthenticationHeader.tsx, SignaturePad.tsx);
# the class fails closed, as the rest of the gate does.
# RLS / SECURITY DEFINER is a CONTENT property, so the path rows cannot see it in
# a migration named 20261023_add_fn.sql. With ROUTE_DIFF_FILE naming the PR's
# unified diff, a .sql file is marked when ANY line of its hunks (added, removed,
# context, or the hunk header) says SECURITY DEFINER/INVOKER, ROW LEVEL SECURITY,
# CREATE/ALTER/DROP POLICY, SET search_path, or a policy predicate (USING ( or
# WITH CHECK (). Added lines only (the first cut) missed a changed predicate
# under an unchanged CREATE POLICY line (codex r2 on #643, verified High).
# RESIDUAL, stated: an edit deep inside a long SECURITY DEFINER body, more than
# the diff's 3 context lines from any marker, is not seen here. Such a file is
# SCHEMA/MIGRATION anyway (a trip-wire, reviewed at xhigh), and a migration the
# merge applies is a hands-on class. A ROUTE_DIFF_FILE
# that cannot be read is exit 2: a consumer reads that as "cannot derive", and
# every consumer of this class fails closed (the security review is owed).
AC_NONCRIT='(^|/)(__tests__|__mocks__|tests?|specs?|fixtures?|e2e|cypress|playwright|stories|storybook)/|[._-](test|spec|stories)\.[a-z0-9]+$|(^|/)test_[^/]*\.py$|\.(css|scss|sass|less|styl|svg|png|jpe?g|gif|webp|ico)$|(^|/)(locales?|i18n|messages|translations)/([^/]+/)*[^/]+\.(json|ya?ml|po|pot|properties|xliff|xlf|arb|strings|resx)$'
ac_files=()
fidx=-1
for f in "${FILES[@]}"; do
  fidx=$((fidx+1))
  [ "${ACF[$fidx]-}" = 1 ] || continue
  if [ "${DOCF[$fidx]-}" = 1 ] && [ "${EXEMPTF[$fidx]-}" != 1 ]; then continue; fi
  rx_match "$AC_NONCRIT" "${MATCHFORM[$fidx]}" && continue
  ac_files+=("$f")
done
if [ -n "${ROUTE_DIFF_FILE:-}" ]; then
  { [ -f "$ROUTE_DIFF_FILE" ] && [ -r "$ROUTE_DIFF_FILE" ]; } || die "ROUTE_DIFF_FILE is not a readable file: $ROUTE_DIFF_FILE" 2
  _acc=$(awk '
    # BOTH sides of every file (codex r3 on #643, verified High): a deleted file
    # is "+++ /dev/null", and a rename away from .sql has a new name the .sql test
    # does not match, so its removed policy lines were attributed to neither. The
    # old path comes from "--- a/", the new from "+++ b/"; a file is .sql when
    # either is, and a hit marks every real side.
    # A GIT-QUOTED header ("a/db/pol\303\255cy.sql": a tab, a quote, a backslash
    # or a non-ASCII byte in the path) is unquoted here, and one that still holds
    # an escape counts as SQL whatever its suffix reads: the content markers still
    # decide, and an undecodable name never clears a file (codex r5 on #643).
    # HEADERS COUNT ONLY IN A FILE HEADER (1.7, #677, verified High on LMZ #775).
    # Inside a hunk every line starts with "+", "-", a space or "@@", so removing
    # the SQL comment "-- a/x.txt" is the hunk line "--- a/x.txt", and adding
    # "++ b/x.txt" is "+++ b/x.txt". Read as headers they renamed the file to a
    # non-.sql path, the policy lines below were never scanned, and the owed
    # security pass was skipped. So a "---" or "+++" line is a header only between
    # a "diff --git" line and the first "@@" after it. A "diff --git" at column 0
    # can only come from git, never from hunk content.
    # Every "diff --git" RESETS the per-file state: a rename-only or mode-only file
    # has no headers, and it must not inherit the previous file name or flags.
    # NOT A GIT DIFF, NO VERDICT: any non-empty line before the first "diff --git"
    # (a plain "diff -u", a colourised diff, a stray sha), or no "diff --git" line
    # at all, exits 3 here and 2 from the router: "cannot derive", which every
    # consumer reads as "the security review is owed".
    function hdr(x) { if (x ~ /^"/) { sub(/^"/, "", x); sub(/"[ \t]*$/, "", x); if (x ~ /\\/) esc = 1 }
                      sub(/\t.*$/, "", x); return x }
    /^diff --git / { seen = 1; inh = 1; esc = 0; o = ""; n = ""; sq = 0; next }
    !seen && $0 !~ /^\r?$/ { bad = 1; exit }
    /^@@/ { inh = 0 }
    inh && /^--- / { o = substr($0, 5); o = hdr(o); sub(/^a\//, "", o); next }
    inh && /^\+\+\+ / { n = substr($0, 5); n = hdr(n); sub(/^b\//, "", n)
                 if (n == "/dev/null") n = ""; if (o == "/dev/null") o = ""
                 sq = (esc || tolower(o) ~ /\.sql$/ || tolower(n) ~ /\.sql$/); next }
    /^(\+|-|[ ]|@@)/ { l = tolower($0)
            if (sq && l ~ /security[ \t]+(definer|invoker)|row[ \t]+level[ \t]+security|(create|alter|drop)[ \t]+policy|set[ \t]+search_path|using[ \t]*\(|with[ \t]+check[ \t]*\(/) {
              if (o != "") hit[o] = 1
              if (n != "") hit[n] = 1 } }
    END { if (bad || !seen) exit 3; for (k in hit) print k }' "$ROUTE_DIFF_FILE")
  case $? in
    0) ;;
    3) die "ROUTE_DIFF_FILE is not a git diff (a line before the first \"diff --git\", or none at all), so the RLS / SECURITY DEFINER content cannot be ruled out: $ROUTE_DIFF_FILE" 2 ;;
    *) die "ROUTE_DIFF_FILE could not be scanned: $ROUTE_DIFF_FILE" 2 ;;
  esac
  while IFS= read -r _l; do
    [ -n "$_l" ] || continue
    case " ${ac_files[*]-} " in *" $_l "*) ;; *) ac_files+=("$_l") ;; esac
  done <<< "$_acc"
fi
auth_critical=false
[ "${#ac_files[@]}" -gt 0 ] && auth_critical=true

# STANDARD-by-default files are the evidence when STANDARD FEATURE is the winner.
if [ "$best_route" = "STANDARD FEATURE" ] && [ "${#matched_for_best[@]}" -eq 0 ]; then
  matched_for_best=("${std_default_files[@]}")
fi

# ── 4. Emit JSON ───────────────────────────────────────────────────────────
# THE OUTPUT MUST BE PARSEABLE JSON, and that is a GATE property, not a cosmetic
# one. `admin-merge-gate.sh` §4b reads this with
#     DERIVED_RIGOR=$(… | jq -r '.requires.rigor // empty' 2>/dev/null)
#     DERIVED_CODEX=$(… | jq -r '.requires.codex // false' 2>/dev/null)
# and then guards on `[ -n "$DERIVED_RIGOR" ]` / `[ "$DERIVED_CODEX" = "true" ]`.
# When jq cannot parse the document BOTH variables come back empty, both guards
# go false, and the gate's derive-and-compare — the rigor floor AND the mandatory
# codex check — is SILENTLY SKIPPED while every surface still reports success.
#
# Escaping only `\` and `"` was not enough. A raw control byte inside a path is
# illegal inside a JSON string, so ONE changed file named with a TAB disarms the
# comparison for the whole PR — and a branch author chooses filenames. Measured:
#   printf 'db/a\tb.sql\n' | route-from-diff.sh --stdin   ->  jq: parse error
# That route pre-dates #180 (a raw tab arrives straight off `--stdin`); #180's
# decoder adds a second one, since `"db/a\011b.sql"` now decodes to the same
# byte. Both close here, at the emitter, because valid-JSON-out is this script's
# contract and the consumers are not this script's to patch.
#
# The five named escapes cover everything git can hand us; the \u00XX loop is the
# catch-all for the rest and is GUARDED by a `case` test, so the common path
# never enters it. Backslash doubling runs FIRST — otherwise the escapes this
# function inserts would themselves be re-escaped.
json_esc() {
  local s="$1" out="" n i c
  s=${s//\\/\\\\}; s=${s//\"/\\\"}
  s=${s//$'\b'/\\b}; s=${s//$'\f'/\\f}; s=${s//$'\n'/\\n}
  s=${s//$'\r'/\\r}; s=${s//$'\t'/\\t}
  case "$s" in
    *[[:cntrl:]]*)
      n=${#s}; i=0
      while [ "$i" -lt "$n" ]; do
        c="${s:$i:1}"; i=$((i+1))
        case "$c" in [[:cntrl:]]) printf -v c '\\u%04x' "'$c" ;; esac
        out="$out$c"
      done
      s="$out" ;;
  esac
  _esc="$s"   # returned in a variable, not printed: no `$(…)` fork per path (#555)
}
json_arr() { local out="" p; for p in "$@"; do
  json_esc "$p"; out="$out,\"$_esc\""; done; _arr="[${out#,}]"; }

# The empty-array guard: under `set -u`, bash before 4.4 calls `"${a[@]}"` of an
# empty array unbound. It used to run inside a `$(…)`, where that error died in
# the subshell; in-process it would end the script.
_ac_arr='[]'
if [ "${#ac_files[@]}" -gt 0 ]; then json_arr "${ac_files[@]}"; _ac_arr=$_arr; fi
_arr='[]'
[ "${#matched_for_best[@]}" -gt 0 ] && json_arr "${matched_for_best[@]}"

# >>> VEND-CLASS-TRUSTED-BEGIN (byte-identical in admin-merge-gate.sh, per-pr-reviewer.sh, route-from-diff.sh and closeout-inputs.sh; vend-class.test.sh pins it)
# THE VEND CLASSIFIER NEVER COMES FROM A TREE THE PR CONTROLS (Vend 8.0 hotfix,
# Referrals codex cxr-e55f1911f24dc9137e19, Critical). Each caller used to source
# lib-vend-class.sh from ITS OWN directory, and that directory can be the PR's
# tree (a session root on the PR branch, a copy of the gate run from a checkout of
# it). A PR could then define vend_class() to return 0, and the class waives the
# review that would have read that very change. So the classifier is canon's
# lib-vend-class.sh at the canon clone's refs/remotes/origin/main: the SAME commit
# the class already demands as its anchor (vend_class refuses a record whose
# canon-sha is not that tip), held in a clone the project's PRs cannot write.
# The base ref's blob was the other candidate and is weaker: a project owns its
# base, can declare a deviation over the lib, and on a FIRST vend has none at all.
# The lib runs in a child bash (--noprofile --norc, BASH_ENV and ENV cleared), so
# no function the caller merely defined can stand in for one it calls, and its
# globals never reach the caller. (An EXPORTED function still reaches the child.
# That is the stated residual: whoever controls the caller's directory controls
# the caller itself, so the trust root is the directory the hooks run from, the
# session root on merged main, which the self-tamper trip-wire guards.) Only an affirmative answer counts: the child's
# status line must read exactly 0, anchored at the very commit the lib was read
# from, with a count in canonical form ([1-9][0-9]*: never 0, 00, 01, 0x1, +1 or
# blank, #855).
# Anything else (no clone, no lib at origin/main, an unreadable blob, a lib that
# does not load, a malformed answer) is NOT a vend, and VEND_WHY says which.
#
# THE CLONE ITSELF IS AUTHENTICATED AND FRESH (#849, LMZ codex cxr-f0b563bc50f1ca4a77ae).
# Both the classifier and the anchor come from the clone, so a clone that is not
# canon (a fork, a project's own clone) or is BEHIND canon (an anchor canon has
# since moved past still reads as "the tip") would decide the class. The lib
# cannot check this for itself: it is read FROM the clone. So before the lib is
# read, canon_clone_ok demands:
#   - the clone's origin is canon on github.com, as git will actually fetch it
#     (`git remote get-url`, after any insteadOf rewrite): https, ssh:// or scp
#     form of Lettuce-Labs/lettuce-codex, credentials and a .git suffix aside;
#   - its origin/main is FRESH: canon_clone_ok fetches main from that origin
#     (bounded), and then, fetched or not, FETCH_HEAD must be younger than
#     CANON_FRESH_SECS (10 minutes) and record "branch 'main' of" that same canon
#     URL at the very commit origin/main resolves to (the #671 rule drain_queue
#     uses: a recent fetch of some other branch, or repository, proves nothing).
# Offline, a clone fetched in the last 10 minutes still classifies; one older is
# NOT a vend, and the review stays owed (fail closed). CANON_TIP is the commit.
#   canon_clone_ok <clone> -> 0 (CANON_TIP) | 1 (CANON_WHY)
# The two policy values, one name each. Assigned here unconditionally, so an
# inherited environment variable of the same name changes nothing.
#   CANON_ORIGIN       canon's <owner>/<repo> on github.com, matched EXACTLY (case
#                      included) in each URL form git writes;
#   CANON_FRESH_SECS   the oldest FETCH_HEAD that still proves origin/main current,
#                      in seconds: an age of CANON_FRESH_SECS or more is stale. A
#                      FETCH_HEAD dated more than 60 s in the FUTURE proves nothing.
CANON_ORIGIN=Lettuce-Labs/lettuce-codex
CANON_FRESH_SECS=600
# canon__url <url>: 0 only for canon on github.com. ANCHORED, NEVER STRIPPED (codex
# cxr-1ab17d0f1c2c2c7d8418, Critical): the first cut deleted everything up to the
# first '@' ANYWHERE, so https://attacker.example/@github.com/<canon> read as canon
# while git fetched it from attacker.example. Now user-info is matched only where a
# URL can hold it, straight after the scheme (or at the start of the scp form), from
# a SAFE character set only ([A-Za-z0-9._-]: no '/', '@', ':', '\', space, and no
# '%': git percent-DECODES user-info before it splits off the host, so
# ssh://attacker.example%2F@github.com/<canon> connects to attacker.example, codex
# fix-only cxr-913e31051412483ff1b1, Critical; vend-class.test.sh K8b asks git itself).
# The host must then be github.com exactly (no port), and what follows must be
# CANON_ORIGIN exactly. The two forms are parsed the way git parses them:
#   URL  scheme://[user[:password]@]host/path   user-info ends at the first '/'
#   scp  [user@]host:path                       git splits at the FIRST ':', so a
#        user part holding ':' names another host (attacker.example:x@github.com:…,
#        codex fix-only cxr-1df7df186c4f7e96d593, Critical): no password here.
canon__url() {
  local u="$1" ch='[A-Za-z0-9._-]' re
  u=${u%/}; u=${u%.git}
  re="^(https|ssh)://(${ch}+(:${ch}*)?@)?github\.com/(.+)$"
  if [[ $u =~ $re ]]; then [ "${BASH_REMATCH[4]}" = "$CANON_ORIGIN" ]; return; fi
  re="^(${ch}+@)?github\.com:(.+)$"
  if [[ $u =~ $re ]]; then [ "${BASH_REMATCH[2]}" = "$CANON_ORIGIN" ]; return; fi
  return 1
}
# canon__age <file> -> its age in whole seconds (GNU stat, else BSD stat), or nothing
canon__age() {
  local m n
  m=$(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null) || return 1
  n=$(date +%s 2>/dev/null) || return 1
  case $m$n in ''|*[!0-9]*) return 1 ;; esac
  printf '%s' "$((n - m))"
}
canon_clone_ok() {
  local _c="${1:-}" _u _t _fh _l _s _r _a _ok='' _p="branch 'main' of "
  CANON_TIP=''; CANON_WHY=''
  [ -n "$_c" ] || { CANON_WHY="no canon clone is set (CODEX_LOCAL_CLONE)"; return 1; }
  git -C "$_c" rev-parse -q --git-dir >/dev/null 2>&1 || { CANON_WHY="the canon clone at $_c is not a git repository"; return 1; }
  _u=$(git -C "$_c" remote get-url origin 2>/dev/null | tr -d '\r')
  canon__url "$_u" || { CANON_WHY="the canon clone's origin is not $CANON_ORIGIN on github.com, so it cannot vouch for canon"; return 1; }
  _t=''; command -v timeout >/dev/null 2>&1 && _t='timeout 30'
  GIT_TERMINAL_PROMPT=0 $_t git -C "$_c" fetch -q --no-tags origin '+refs/heads/main:refs/remotes/origin/main' >/dev/null 2>&1 || :
  CANON_TIP=$(git -C "$_c" rev-parse -q --verify 'refs/remotes/origin/main^{commit}' 2>/dev/null | tr -d '\r')
  printf '%s' "$CANON_TIP" | grep -Eq '^([0-9a-f]{40}|[0-9a-f]{64})$' \
    || { CANON_TIP=''; CANON_WHY="the canon clone has no origin/main (git -C <clone> fetch origin)"; return 1; }
  _fh=$(git -C "$_c" rev-parse --path-format=absolute --git-path FETCH_HEAD 2>/dev/null | tr -d '\r')
  _a=''; [ -n "$_fh" ] && [ -f "$_fh" ] && _a=$(canon__age "$_fh")
  if [ -z "$_a" ] || [ "$_a" -ge "$CANON_FRESH_SECS" ] || [ "$_a" -lt -60 ]; then
    CANON_TIP=''; CANON_WHY="the canon clone's origin/main was not fetched in the last $CANON_FRESH_SECS seconds and could not be fetched now, so it may be behind canon (git -C <clone> fetch origin)"; return 1
  fi
  while IFS= read -r _l || [ -n "$_l" ]; do
    _l=${_l%$'\r'}; _s=${_l%%$'\t'*}; _r=${_l#*$'\t'}; _r=${_r#*$'\t'}
    [ "$_s" = "$CANON_TIP" ] || continue
    case $_r in "$_p"*) canon__url "${_r#"$_p"}" && { _ok=1; break; } ;; esac
  done < "$_fh"
  [ -n "$_ok" ] || { CANON_WHY="the canon clone's last fetch (FETCH_HEAD) did not fetch canon's main at ${CANON_TIP:0:12}, so its origin/main is not proven current (git -C <clone> fetch origin)"; CANON_TIP=''; return 1; }
  return 0
}
#   vend_class_trusted <project> <base> <head> <canon-clone> [<paths-file>]
vend_class_trusted() {
  VEND_WHY=''; VEND_CANON_SHA=''; VEND_N=0
  [ -n "${4:-}" ] || { VEND_WHY="no canon clone is set (CODEX_LOCAL_CLONE), so no trusted classifier exists and nothing anchors the blobs"; return 1; }
  canon_clone_ok "$4" || { VEND_WHY="$CANON_WHY: not class vend"; return 1; }
  vend_class_trusted_at "$CANON_TIP" "$@"
}
# vend_class_trusted_at <tip> <project> <base> <head> <canon-view> [<paths-file>]:
# the loader, at a tip the CALLER has already authenticated (canon_clone_ok).
# vend_class_trusted is the only entry for a live clone; close-out's vend_fact
# calls this directly, on its as-of-merge view of a clone it authenticated first.
vend_class_trusted_at() {
  local _m _c="${5:-}" _e _o _d _b _out _rc _sha _n
  VEND_WHY=''; VEND_CANON_SHA=''; VEND_N=0
  [ -n "$_c" ] || { VEND_WHY="no canon clone is set (CODEX_LOCAL_CLONE), so no trusted classifier exists and nothing anchors the blobs"; return 1; }
  # ONE COMMIT, read once (final codex, ref-race): the lib is loaded from this
  # commit, and the class must be anchored at this same commit. A fetch landing
  # between the two reads would otherwise pair one commit's classifier with
  # another's anchor; now it is refused.
  _m=$(git -C "$_c" rev-parse -q --verify 'refs/remotes/origin/main^{commit}' 2>/dev/null | tr -d '\r')
  printf '%s' "$_m" | grep -Eq '^([0-9a-f]{40}|[0-9a-f]{64})$' \
    || { VEND_WHY="the canon clone has no origin/main, so no trusted classifier exists (git -C <clone> fetch origin)"; return 1; }
  [ "$_m" = "$1" ] || { VEND_WHY="the canon clone's origin/main moved after it was authenticated (${1:0:12} -> ${_m:0:12}): retry"; return 1; }
  shift
  _e=$(git -C "$_c" ls-tree --full-tree "$_m" -- .claude/hooks/lib-vend-class.sh 2>/dev/null | tr -d '\r')
  case $_e in
    '100644 blob '*|'100755 blob '*) ;;
    *) VEND_WHY="the canon clone's origin/main holds no .claude/hooks/lib-vend-class.sh, so no trusted classifier exists (git -C <clone> fetch origin)"; return 1 ;;
  esac
  _o=${_e#* blob }; _o=${_o%%$'\t'*}
  case $_o in ''|*[!0-9a-f]*) VEND_WHY="the canon clone listed an unreadable blob id for lib-vend-class.sh"; return 1 ;; esac
  [ "${#_o}" = 40 ] || [ "${#_o}" = 64 ] || { VEND_WHY="the canon clone listed an unreadable blob id for lib-vend-class.sh"; return 1; }
  _d=$(mktemp -d 2>/dev/null) && [ -d "$_d" ] || { VEND_WHY="mktemp failed, so the trusted classifier could not be staged"; return 1; }
  if ! git -C "$_c" cat-file blob "$_o" > "$_d/lib-vend-class.sh" 2>/dev/null || [ ! -s "$_d/lib-vend-class.sh" ]; then
    rm -rf "$_d"; VEND_WHY="canon's lib-vend-class.sh (blob $_o) could not be read from the canon clone"; return 1
  fi
  _b=${BASH:-}; [ -n "$_b" ] && [ -x "$_b" ] || _b=bash
  _out=$(BASH_ENV='' ENV='' "$_b" --noprofile --norc -c '
    if ! . "$1" 2>/dev/null || [ "${VEND_CLASS_LIB_LOADED:-}" != 1 ] || ! declare -F vend_class >/dev/null 2>&1; then
      printf "x\n\n0\ncanon'"'"'s lib-vend-class.sh did not load\nEND"; exit 0
    fi
    shift; vend_class "$@"; r=$?
    printf "%s\n%s\n%s\n%s\nEND" "$r" "${VEND_CANON_SHA:-}" "${VEND_N:-0}" "${VEND_WHY:-}"' \
    vend-class-trusted "$_d/lib-vend-class.sh" "$1" "$2" "$3" "$_c" ${5:+"$5"} 2>/dev/null)
  rm -rf "$_d"
  # The answer ends in an END line: $(…) strips trailing newlines, so without it an
  # empty VEND_WHY would cost the answer its last separator.
  case $_out in *$'\n'*$'\n'*$'\n'*$'\nEND') _out=${_out%$'\nEND'} ;; *) VEND_WHY="the trusted classifier gave no readable answer"; return 1 ;; esac
  _rc=${_out%%$'\n'*}; _out=${_out#*$'\n'}
  _sha=${_out%%$'\n'*}; _out=${_out#*$'\n'}
  _n=${_out%%$'\n'*}; VEND_WHY=$(printf '%s' "${_out#*$'\n'}" | tr -d '\000-\037\177')
  if [ "$_rc" = 0 ] && [ "$_sha" = "$_m" ] && case $_n in ''|*[!0-9]*|0*) false ;; *) true ;; esac; then
    VEND_CANON_SHA=$_sha; VEND_N=$_n; VEND_WHY=''; return 0
  fi
  if [ "$_rc" = 0 ] && [ "$_sha" != "$_m" ]; then
    VEND_WHY="the classifier was loaded from canon $_m but anchored the class at ${_sha:-nothing}: the canon clone moved during the check (retry)"
  fi
  [ -n "$VEND_WHY" ] || VEND_WHY="the trusted classifier did not affirm the class"
  return 1
}
# <<< VEND-CLASS-TRUSTED-END

# ── 5. THE VEND CLASS (1.8, #806 part 3) — a git range only ─────────────────
# A change whose every file is canon's blob at a canon-main commit (scripts/
# vend.sh's PR) owes no review: the same bytes were reviewed in canon. PATHS ALONE
# NEVER QUALIFY, so `--stdin` never reports it; a range does, when the canon clone
# ($CODEX_LOCAL_CLONE) is set and lib-vend-class.sh says so on blob ids. Then the
# answer is rigor none, codex false and "class":"vend"; the route and the
# auth_critical class are still the paths' own, reported honestly. Any failure to
# decide leaves the answer above unchanged. The merge gate and per-pr-reviewer.sh
# decide the class themselves for a PR; this is the same rule for a range.
_vend=''
# The classifier is canon's, from the canon clone (vend_class_trusted above), never
# $SCRIPT_DIR/lib-vend-class.sh: that can be the PR's own tree (Vend 8.0 hotfix).
if [ "$mode" != "--stdin" ] && [ -n "${CODEX_LOCAL_CLONE:-}" ]; then
  _vb=''; _vh=''
  case "$mode" in
    *...*) _vh="${mode#*...}"; _vh="${_vh:-HEAD}"; _vb=$(git merge-base "${mode%%...*}" "$_vh" 2>/dev/null) || _vb='' ;;
    *..*)  _vb="${mode%%..*}"; _vh="${mode#*..}"; _vb="${_vb:-HEAD}"; _vh="${_vh:-HEAD}" ;;
  esac
  if [ -n "$_vb" ] \
     && vend_class_trusted . "$_vb" "$_vh" "$CODEX_LOCAL_CLONE"; then
    _vend=1
  fi
fi
if [ -n "$_vend" ]; then
  printf '{"route":"%s","requires":{"rigor":"none","codex":false},"class":"vend","auth_critical":%s,"auth_critical_files":%s,"matched":%s}\n' \
    "$best_route" "$auth_critical" "$_ac_arr" "$_arr"
  exit 0
fi
printf '{"route":"%s","requires":{"rigor":"%s","codex":%s},"auth_critical":%s,"auth_critical_files":%s,"matched":%s}\n' \
  "$best_route" "$best_rigor" "$codex" "$auth_critical" "$_ac_arr" "$_arr"
