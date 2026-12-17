#!/usr/bin/env bash
# blind-council: run a blind council of command-line model seats in parallel.
#   codex   OpenAI     `codex exec` in a read-only sandbox, ephemeral, with every plugin,
#                      ChatGPT app, MCP server, hook, exec-policy rule and the skills list turned
#                      off; its shell sees only the core environment variables
#   gemini  Google     Google's Gemini API through gemini_seat.py, with the user's own
#                      GEMINI_API_KEY: the prompt travels in the request body, the key in a
#                      header, and the request declares no tools, so the seat reads no file
#   claude  Anthropic  headless `claude -p`: fresh context, nothing loaded from the user's
#                      setup, no write, shell or web tools (Read, Grep, Glob only with --repo)
# Every seat gets the identical prompt (prompt.txt) and streams its output live into its log
# in the outdir. The seats' files there have neutral one-letter names (a = codex, b = gemini,
# c = claude), so the names alone do not tell a seat that finds the folder which other
# models are running. Portable to macOS bash 3.2: no arrays, no coreutils `timeout`.
set -uo pipefail

# Follow symlinks to the script file itself, so that a link to council.sh in a bin folder
# still finds the helper scripts that sit beside the real file.
src="$0"
while [ -L "$src" ]; do
  dir="$(cd -P "$(dirname -- "$src")" && pwd)"
  src="$(readlink -- "$src")"
  case "$src" in /*) ;; *) src="$dir/$src" ;; esac
done
SCRIPT_DIR="$(cd -P "$(dirname -- "$src")" && pwd)"
ALL_SEATS="codex gemini claude"
# Each seat writes <letter>.md (its answer), <letter>.status (one line) and <letter>.log.
file_of() { case "$1" in codex) echo a ;; gemini) echo b ;; claude) echo c ;; esac; }

CODEX_MODEL="${COUNCIL_CODEX_MODEL:-}"        # empty: no -m, so Codex uses ~/.codex/config.toml
CODEX_EFFORT="${COUNCIL_CODEX_EFFORT:-high}"  # "config": keep the effort set in config.toml
CLAUDE_MODEL="${COUNCIL_CLAUDE_MODEL:-opus}"
CLAUDE_EFFORT="${COUNCIL_CLAUDE_EFFORT:-high}"
TIMEOUT="${COUNCIL_TIMEOUT:-600}"

MODE="review"; ARTIFACT=""; QUESTION=""; REPO=0; OUTDIR=""; SEATS_ARG="$(echo $ALL_SEATS | tr ' ' ',')"
LINT=1; LINT_ALLOW=""

usage() {
  cat <<'USAGE'
Usage: council.sh --artifact <file> [options]
       council.sh --mode independent --question <text|file> [options]

  --mode review|independent   review (default): the seats judge the artifact.
                              independent: the seats answer --question cold and see nothing else,
                              so put every option or brief they must weigh into the question.
  --artifact <file>           the blinded document under review (review mode only)
  --question <text|file>      the original question. Required in independent mode; in review mode
                              it is shown above the document. An existing file path is read as the question.
  --seats <list>              comma list from codex,gemini,claude (default: all three)
  --repo                      codex and claude may read the git repository you are in (read-only) and
                              run from its root; gemini sees only the prompt. Without it, every seat
                              runs in an empty temporary directory.
  --outdir <dir>              where the answers, statuses and live logs go (default: a new temporary
                              directory). Files: a.* for codex, b.* for gemini, c.* for claude.
  --lint-allow <list>         words or categories the blinding check accepts, comma separated
                              (categories: attribution, first-person, council, pressure)
  --no-lint                   skip the blinding check of --artifact and --question
  -h, --help

Exit: 0 at least one seat answered, 1 no seat answered, 2 usage error,
      3 the blinding check found words that could break the blinding (nothing was sent).

Env: COUNCIL_CODEX_MODEL (default: the Codex config model), COUNCIL_CODEX_EFFORT (default: high;
     "config" keeps config.toml's effort),
     GEMINI_API_KEY (required by the gemini seat), COUNCIL_GEMINI_MODEL (default: gemini-4-carbon),
     COUNCIL_GEMINI_FALLBACK (default: gemini-3.8-flash, tried only when the API does not know the
     first model; empty: none), COUNCIL_GEMINI_EFFORT (default: high), COUNCIL_GEMINI_MAX_TOKENS
     (default: 65536), COUNCIL_GEMINI_BASE_URL (default: Google's v1beta API root),
     COUNCIL_CLAUDE_MODEL (default: opus), COUNCIL_CLAUDE_EFFORT (default: high),
     COUNCIL_TIMEOUT (seconds per seat, default 600)
USAGE
}

die() { echo "ERROR: $*" >&2; exit 2; }
need_value() { [ "$2" -ge 2 ] || die "$1 needs a value"; }
lc() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
abs_path() { ( cd "$(dirname -- "$1")" && printf '%s/%s' "$(pwd -P)" "$(basename -- "$1")" ); }

while [ $# -gt 0 ]; do
  case "$1" in
    --mode)     need_value "$1" $#; MODE="$2"; shift 2 ;;
    --artifact) need_value "$1" $#; ARTIFACT="$2"; shift 2 ;;
    --question) need_value "$1" $#; QUESTION="$2"; shift 2 ;;
    --outdir)   need_value "$1" $#; OUTDIR="$2"; shift 2 ;;
    --seats)    need_value "$1" $#; SEATS_ARG="$2"; shift 2 ;;
    --repo)     REPO=1; shift ;;
    --no-lint)  LINT=0; shift ;;
    --lint-allow) need_value "$1" $#; LINT_ALLOW="$2"; shift 2 ;;
    -h|--help)  usage; exit 0 ;;
    *) echo "ERROR: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "$TIMEOUT" in ''|*[!0-9]*|0) die "COUNCIL_TIMEOUT must be a positive whole number of seconds" ;; esac
case "$MODE" in
  review)
    [ -n "$ARTIFACT" ] && [ -f "$ARTIFACT" ] && [ -r "$ARTIFACT" ] \
      || die "review mode needs --artifact <readable file>"
    [ -s "$ARTIFACT" ] || die "--artifact $ARTIFACT is empty" ;;
  independent)
    [ -n "$QUESTION" ] || die "independent mode needs --question <text|file>"
    [ -z "$ARTIFACT" ] || die "independent mode sends only --question; put the material the seats must weigh into the question file, and drop --artifact" ;;
  *) die "--mode must be review or independent" ;;
esac
# A --question value that names no file is sent as text, so a mistyped path would
# become the question. Refuse a value shaped like a path when no file is there.
if [ -n "$QUESTION" ]; then
  if [ -f "$QUESTION" ]; then
    [ -r "$QUESTION" ] || die "--question file $QUESTION is not readable"
    [ -s "$QUESTION" ] || die "--question file $QUESTION is empty"
  else
    case "$QUESTION" in
      *[[:space:]]*) ;;   # text with spaces is a question, not a path
      */*|*.md|*.txt) die "--question $QUESTION looks like a file path, but no file is there" ;;
    esac
  fi
fi

# ---- seats -------------------------------------------------------------------
SEATS=""
set -f
for s in $(printf '%s' "$SEATS_ARG" | tr ',' ' '); do
  s="$(printf '%s' "$s" | tr '[:upper:]' '[:lower:]')"
  case " $ALL_SEATS " in *" $s "*) ;; *) die "unknown seat '$s' (seats: $(echo $ALL_SEATS | sed 's/ /, /g'))" ;; esac
  case " $SEATS " in *" $s "*) ;; *) SEATS="${SEATS:+$SEATS }$s" ;; esac
done
set +f
[ -n "$SEATS" ] || die "--seats named no seat"
ALL_COUNT=$(set -- $ALL_SEATS; echo $#)   # the report counts against every seat, requested or not

# ---- blinding check ----------------------------------------------------------
# Every seat receives --artifact and --question. Before anything is written or sent, check
# them for words that reveal who wrote the text, reveal that several models review it, or
# push toward a verdict. The host fixes the text, or accepts words on purpose.
if [ "$LINT" -eq 1 ]; then
  set --
  [ -z "$ARTIFACT" ] || set -- "$ARTIFACT"
  if [ -n "$QUESTION" ] && [ -f "$QUESTION" ]; then set -- "$QUESTION" "$@"; fi
  if [ -n "$QUESTION" ] && [ ! -f "$QUESTION" ]; then   # question text: the check reads it on stdin
    findings="$(printf '%s\n' "$QUESTION" \
      | "$SCRIPT_DIR/lint_blinding.sh" --allow "$LINT_ALLOW" --label "--question" -- - "$@" 2>&1)"; lint_rc=$?
  else
    findings="$("$SCRIPT_DIR/lint_blinding.sh" --allow "$LINT_ALLOW" -- "$@" 2>&1)"; lint_rc=$?
  fi
  case "$lint_rc" in
    0) ;;
    1) printf '%s\n' "$findings" >&2
       echo "ERROR: the blinding check stopped the run, and nothing was sent. Reword the input (see \"Preparing the artifact\" in SKILL.md), or accept words that must stay with --lint-allow <word or category,...>, or skip the check with --no-lint." >&2
       exit 3 ;;
    *) die "the blinding check could not run (${findings:-lint_blinding.sh missing beside council.sh}); pass --no-lint to skip it" ;;
  esac
fi

PY_OK=0   # the claude seat streams through a small python filter when python3 works
# -I (isolated mode) keeps the current directory off Python's module path, so a json.py
# in a repository under review can never replace the standard json module.
python3 -I -c 'import json, sys; sys.stdout.reconfigure(encoding="utf-8")' >/dev/null 2>&1 && PY_OK=1

# ---- where the seats run -----------------------------------------------------
# Every seat sees its working directory's path, so that path must not hint at an author
# or a council. The empty seat folder is the only entry of a private parent folder, so a
# seat that lists the folder above its own finds nothing else there.
REPO_ROOT=""
if [ "$REPO" -eq 1 ]; then
  # Outside git there is no repository root, and falling back to the current folder could
  # hand the seats a whole home or Documents folder. Refuse instead.
  REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" && [ -n "$REPO_ROOT" ] \
    || die "with --repo, run council.sh from inside the git repository (cd into it first)"
  REPO_ROOT="$(cd "$REPO_ROOT" && pwd -P)"
  # Every seat can read the repository, so an input file kept there could be found, and in
  # independent mode the host's conclusions beside it. Compare in lower case: macOS matches
  # paths in any case, and pwd -P keeps the case typed.
  for f in "$ARTIFACT" "$QUESTION"; do
    [ -n "$f" ] && [ -f "$f" ] || continue
    case "$(lc "$(abs_path "$f")")" in
      "$(lc "$REPO_ROOT")"/*)
        die "$f is inside the repository, which every seat can read with --repo. Write the input file, and in independent mode your conclusions, outside $REPO_ROOT (next to --outdir), under neutral names." ;;
    esac
  done
fi
base="${TMPDIR:-/tmp}"
case "$base" in
  *[Cc]laude*|*[Cc]odex*|*[Gg]emini*|*[Cc]ouncil*|*[Aa]nthropic*|*[Oo]pen[Aa][Ii]*) base=/tmp ;;
esac
PRIVATE_DIR="$(mktemp -d "${base%/}/tmp.XXXXXX")" || { echo "ERROR: cannot create a temporary directory" >&2; exit 1; }
EMPTY_CWD="$PRIVATE_DIR/review"
CODEX_REAL_HOME="${CODEX_HOME:-$HOME/.codex}"
CODEX_SEAT_HOME=""   # set by make_codex_home when the codex seat needs a home of its own
cleanup() {
  rmdir "$EMPTY_CWD" "$PRIVATE_DIR" 2>/dev/null
  if [ -n "$CODEX_SEAT_HOME" ]; then
    # Codex writes a refreshed sign-in through the link. If a version replaces the link with a file
    # instead, put that file back, or the user's own Codex would be left with an expired sign-in.
    if [ -f "$CODEX_SEAT_HOME/auth.json" ] && [ ! -L "$CODEX_SEAT_HOME/auth.json" ]; then
      mv -f "$CODEX_SEAT_HOME/auth.json" "$CODEX_REAL_HOME/auth.json"
    fi
    rm -rf "$CODEX_SEAT_HOME"   # links and Codex's own new files; rm does not follow the links
  fi
  return 0
}
trap cleanup EXIT
mkdir "$EMPTY_CWD" || exit 1
# With --repo, codex and claude run from the repository root. The gemini seat reads no file,
# so it always starts in the empty folder.
if [ "$REPO" -eq 1 ]; then SEAT_CWD="$REPO_ROOT"; else SEAT_CWD="$EMPTY_CWD"; fi

# Ctrl-C reaches each seat's watchdog directly, which stops its seat. The script keeps
# waiting, then reports every seat, so an answer that finished before Ctrl-C is kept.
trap 'echo "interrupted: stopping the seats, then reporting what finished" >&2' INT
# TERM or HUP sent to this script alone reaches no seat. So stop the seats before exiting:
# every process under each seat, its watchdog included, gets TERM.
PIDS=""
descendants() { local p c; for p in "$@"; do for c in $(pgrep -P "$p" 2>/dev/null); do echo "$c"; descendants "$c"; done; done; }
stop_seats() { local all; all="$(descendants $PIDS)"; kill -TERM $PIDS $all 2>/dev/null; return 0; }
trap 'stop_seats; exit 143' TERM
trap 'stop_seats; exit 129' HUP

OUT_CREATED=0
if [ -z "$OUTDIR" ]; then
  OUTDIR="$(mktemp -d "${TMPDIR:-/tmp}/out.XXXXXX")" || exit 1; OUT_CREATED=1
elif [ ! -d "$OUTDIR" ]; then
  mkdir -p "$OUTDIR" || exit 1; OUT_CREATED=1
fi
OUTDIR="$(cd "$OUTDIR" && pwd -P)"
if [ "$REPO" -eq 1 ]; then
  # Compare in lower case: macOS matches paths in any case, and pwd -P keeps the case typed.
  case "$(lc "$OUTDIR/")" in
    "$(lc "$SEAT_CWD")"/*)
      [ "$OUT_CREATED" -eq 1 ] && rmdir "$OUTDIR" 2>/dev/null
      die "--outdir $OUTDIR is inside the repository, so with --repo each seat could read the other seats' logs. Pick a directory outside $SEAT_CWD." ;;
  esac
fi
# Never overwrite a file this script did not write. A marker file records that the outdir
# holds this script's output; after that, reruns may overwrite its files. macOS matches
# names in any case, so a.md would also overwrite a file named A.md there: that check runs
# on every run, marker or not. The marker's name and text say nothing about a council.
MARKER="$OUTDIR/.review-output"
OUT_FILES="prompt.txt"; for s in $ALL_SEATS; do b="$(file_of "$s")"; OUT_FILES="$OUT_FILES $b.md $b.log $b.status"; done
same_name_any_case() {   # prints the entries of OUTDIR that match $1 in any case
  find "$OUTDIR" -mindepth 1 -maxdepth 1 -iname "$1" -print 2>/dev/null | sed 's|.*/||'
}
for f in $OUT_FILES; do
  if [ ! -e "$MARKER" ] && [ -e "$OUTDIR/$f" ]; then
    found="$(same_name_any_case "$f" | head -1)"
    die "--outdir $OUTDIR already holds ${found:-$f}, which this run would overwrite. Use an empty directory."
  fi
  other="$(same_name_any_case "$f" | grep -vFx -- "$f" | head -1)"
  [ -z "$other" ] || die "--outdir $OUTDIR holds $other, which $f would overwrite on a disk that ignores case. Use another directory."
done
[ -e "$MARKER" ] || echo "Output of a review run. A rerun with this folder replaces prompt.txt and the a, b and c files." > "$MARKER" || exit 1
# One run owns its outdir: clear the files an earlier run left, so nothing stale is read as
# fresh. The check above guarantees that every name removed here is this script's own file.
for s in $ALL_SEATS; do b="$(file_of "$s")"; rm -f "$OUTDIR/$b.md" "$OUTDIR/$b.status" "$OUTDIR/$b.log"; done
for s in $SEATS; do : > "$OUTDIR/$(file_of "$s").log"; done

# ---- the shared prompt (identical for every seat) ----------------------------
PROMPT="$OUTDIR/prompt.txt"
CONTRACT='Respond in exactly this structure, and nothing else:

VERDICT: SOUND | SOUND_WITH_GAPS | FLAWED
CONFIDENCE: high | medium | low

## Errors
Specific and falsifiable. Quote the claim, state why it is wrong. Write "None" if there are none.

## Missing
What a careful reviewer would expect and did not find.

## Disagreements
Where you would reach a different conclusion, with your reasoning.

## Would change
The smallest set of edits that would make this correct.

## Strongest part
What holds up.'
REPO_LINE="The repository this material refers to is at $REPO_ROOT. You may read its files to check claims. Do not modify anything."
# With --repo, claude -p reads "@<path>" in a prompt as a request to attach that repository
# file. So text such as @dataclass or an e-mail address would add repository files to its input
# unannounced. It leaves an escaped \@ alone, so such a prompt escapes every at sign and says so
# in one line. All seats still get the same bytes. (codex attaches nothing for an @.)
ESCAPE_LINE="Every at sign in this prompt has a backslash before it. Read each such backslash and at sign as a plain at sign."

emit_file() { cat -- "$1"; [ -n "$(tail -c 1 -- "$1")" ] && echo; return 0; }
emit_question() { if [ -f "$QUESTION" ]; then emit_file "$QUESTION"; else printf '%s\n' "$QUESTION"; fi; }
repo_lines() {   # $1 = 1 when the prompt escapes its at signs
  [ "$REPO" -eq 1 ] || return 0
  echo; echo "$REPO_LINE"
  [ "$1" -eq 1 ] && echo "$ESCAPE_LINE"
  return 0
}

build_prompt() {   # $1 = 1 when the prompt escapes its at signs
  if [ "$MODE" = "review" ]; then
    echo "You are reviewing a document on its merits."
    echo
    echo "Judge it honestly. If it is sound, say so plainly: \"SOUND\" with no errors is a"
    echo "legitimate and expected verdict. Do not invent problems to appear thorough."
    repo_lines "$1"
    echo
    echo "$CONTRACT"
    if [ -n "$QUESTION" ]; then
      echo
      echo "=============== QUESTION THE DOCUMENT ANSWERS ==============="
      emit_question
      echo "======================= END QUESTION ======================="
    fi
    echo
    echo "=============== DOCUMENT UNDER REVIEW ==============="
    emit_file "$ARTIFACT"
    echo "===================== END DOCUMENT ====================="
  else
    echo "Answer the following question directly and completely, from your own analysis."
    echo "Be concrete and decisive. State your reasoning."
    repo_lines "$1"
    echo
    echo "=============== QUESTION ==============="
    emit_question
    echo "==================== END ===================="
  fi
}
build_prompt 0 > "$PROMPT" || { echo "ERROR: cannot write $PROMPT" >&2; exit 1; }
# LC_ALL=C: sed works on bytes, so text that is not valid UTF-8 passes through unchanged. An at
# sign is one byte that never occurs inside a UTF-8 multibyte character.
if [ "$REPO" -eq 1 ] && LC_ALL=C grep -q '@' "$PROMPT"; then
  build_prompt 1 | LC_ALL=C sed 's/@/\\@/g' > "$PROMPT" || { echo "ERROR: cannot write $PROMPT" >&2; exit 1; }
fi

# ---- watchdog ----------------------------------------------------------------
# run_limited <seconds> <command...>: run the command in its own process group and cap
# its run time. On timeout, TERM the whole group and every descendant of the command,
# KILL them 5 s later, and exit 124. INT, TERM or HUP sent to the watchdog (Ctrl-C) stop
# them the same way. The group kill matters: the codex npm wrapper forwards only INT,
# TERM and HUP to its native binary, so killing the wrapper alone leaves codex running.
# The descendant kill matters too: codex starts each shell command in a process group of
# its own, which a group kill misses. The descendants are read from ps before any signal.
run_limited() {
  perl -e '
    use strict; use POSIX ":sys_wait_h";
    my $secs = shift @ARGV;
    my $pid = fork();
    die "watchdog: fork failed: $!\n" unless defined $pid;
    if ($pid == 0) {
      setpgrp(0, 0);
      exec { $ARGV[0] } @ARGV;
      print STDERR "cannot run $ARGV[0]: $!\n";
      POSIX::_exit(127);
    }
    setpgrp($pid, $pid);
    my ($status, $done, $timed_out) = (0, 0, 0);
    my $reap = sub {
      if (!$done && waitpid($pid, $_[0]) == $pid) { $status = $?; $done = 1; }
      return $done;
    };
    my $tree = sub {
      my (%kids, @all);
      for (`ps -A -o pid= -o ppid=`) { my ($p, $pp) = split " "; push @{ $kids{$pp} }, $p if defined $pp; }
      my @todo = ($pid);
      while (@todo) { my $p = shift @todo; for my $c (@{ $kids{$p} || [] }) { push @all, $c; push @todo, $c; } }
      return @all;
    };
    my $stop = sub {
      my @desc = $tree->();
      kill "TERM", -$pid, @desc;
      for (1 .. 50) { $reap->(WNOHANG); last unless kill 0, -$pid, @desc; select(undef, undef, undef, 0.1); }
      kill "KILL", -$pid, @desc;
    };
    $SIG{ALRM} = sub { $timed_out = 1; $stop->(); };
    $SIG{$_} = sub { $stop->(); $reap->(0); exit 130; } for qw(INT TERM HUP);
    alarm $secs;
    $reap->(0) until $done || $timed_out;
    alarm 0;
    $reap->(0) until $done;
    exit 124 if $timed_out;
    exit(($status & 127) ? 128 + ($status & 127) : $status >> 8);
  ' "$@"
}

size_of() { wc -c < "$1" | tr -d ' '; }
log_since() { tail -c +"$(( $2 + 1 ))" "$1" 2>/dev/null; }   # log_since <file> <byte offset>
elapsed() { echo $(( $(date +%s) - $1 )); }

# ---- codex seat --------------------------------------------------------------
# The read-only sandbox covers only Codex's own shell and patch tools. Plugins, ChatGPT
# apps, MCP servers, image generation, hooks and the notify command all run outside it,
# so the seat turns every one of them off, and --ignore-rules drops exec-policy rules that
# could let a command run unsandboxed. The sandbox hides no environment variable, so the
# seat's shell inherits only the core ones (PATH, HOME and the like): no API key or token
# from this session, and no CLAUDECODE variable telling the seat that Claude started it.
# If Codex can see this skill, for example through a skills folder shared with another agent,
# the skills list would include this council's own description. So the list is left out of
# the seat's instructions: otherwise the seat learns that a council exists.
CODEX_SEAT_FLAGS="--disable plugins --disable apps --disable image_generation --disable hooks"

# Codex adds the AGENTS.md (or AGENTS.override.md) of its home folder to every session, and no flag
# or setting turns that off. The seat would then read the user's personal instructions, which can name
# the author, ask for another answer format or hold private details. So when the home holds such a
# file, the seat runs with a temporary home: a link to every other entry of the real one.
codex_home_has_instructions() { [ -s "$CODEX_REAL_HOME/AGENTS.md" ] || [ -s "$CODEX_REAL_HOME/AGENTS.override.md" ]; }
make_codex_home() {
  local entry name
  codex_home_has_instructions || return 0
  # A sign-in kept in the system keyring belongs to the path of the real home. Without an auth.json
  # or an API key the seat could not sign in from another home, so it keeps the real one and says so.
  [ -f "$CODEX_REAL_HOME/auth.json" ] || [ -n "${CODEX_API_KEY:-}" ] || return 0
  CODEX_REAL_HOME="$(cd "$CODEX_REAL_HOME" && pwd -P)"
  CODEX_SEAT_HOME="$(mktemp -d "${base%/}/tmp.XXXXXX")" || { echo "ERROR: cannot create a temporary directory" >&2; exit 1; }
  for entry in "$CODEX_REAL_HOME"/* "$CODEX_REAL_HOME"/.[!.]*; do
    [ -e "$entry" ] || continue
    name="${entry##*/}"
    case "$(lc "$name")" in agents.md|agents.override.md) continue ;; esac
    ln -s "$entry" "$CODEX_SEAT_HOME/$name" || { echo "ERROR: cannot link $name into the codex seat's home" >&2; exit 1; }
  done
}

# Prints the name of each MCP server Codex would start for the seat, one per line.
codex_mcp_servers() {
  if [ "$PY_OK" -eq 1 ]; then
    ( cd "$SEAT_CWD" && codex mcp list --json $CODEX_SEAT_FLAGS 2>/dev/null ) \
      | python3 -I -c 'import json, sys
for server in json.load(sys.stdin):
    if isinstance(server, dict) and server.get("enabled") and server.get("name"):
        print(server["name"])' 2>/dev/null && return 0
  fi
  sed -n 's/^\[mcp_servers\.\([^].]*\)\][[:space:]]*$/\1/p' "${CODEX_HOME:-$HOME/.codex}/config.toml" 2>/dev/null
  return 0
}

# Sorts a codex error line into signin, limit or model, or prints nothing. Codex prints API
# errors as JSON after "ERROR:", so the HTTP status and the error code are read from those
# fields first. Other lines are matched on whole phrases, never on a bare number.
codex_error_kind() {
  local status code
  status="$(printf '%s\n' "$1" | sed -n 's/.*"status":[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -1)"
  code="$(printf '%s\n' "$1" | sed -n 's/.*"code":[[:space:]]*"\([A-Za-z_]*\)".*/\1/p' | head -1)"
  case "$status/$code" in
    401/*|*/invalid_api_key|*/token_expired) echo signin; return ;;
    429/*|*/rate_limit_exceeded|*/usage_limit_reached|*/insufficient_quota) echo limit; return ;;
    */model_not_found) echo model; return ;;
  esac
  if grep -Eiq 'not logged in|codex login|unauthorized' <<<"$1"; then echo signin
  elif grep -Eiq 'usage limit|rate limit|quota exceeded' <<<"$1"; then echo limit
  elif grep -Eiq 'model is not supported|newer version of codex|unknown model' <<<"$1"; then echo model
  fi
}

run_codex() {
  local out="$OUTDIR/a.md" log="$OUTDIR/a.log" status="$OUTDIR/a.status"
  local t0 m attempts off rc=1 seg used eff errl="" name mcp_off="" home_note="" read_note=""
  if ! command -v codex >/dev/null 2>&1; then
    echo "UNAVAILABLE: codex CLI not found on PATH" > "$status"; return
  fi
  t0=$(date +%s)
  if [ -n "$CODEX_SEAT_HOME" ]; then
    export CODEX_HOME="$CODEX_SEAT_HOME"; home_note="; global AGENTS.md left out"
  elif codex_home_has_instructions; then
    home_note="; global AGENTS.md read, because the sign-in is not in auth.json"; read_note=" (read the global AGENTS.md)"
  fi
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    case "$name" in
      *[!A-Za-z0-9_-]*)   # a -c override cannot name it, and a server left on runs unsandboxed
        echo "UNAVAILABLE: the Codex MCP server \"$name\" cannot be turned off for the seat; give it a name of letters, digits, - and _ in ~/.codex/config.toml" > "$status"; return ;;
    esac
    mcp_off="$mcp_off $name"
  done <<EOF
$(codex_mcp_servers)
EOF
  echo "setup: plugins, apps, image generation, hooks, notify, exec-policy rules and the skills list off; shell environment: core variables only; MCP servers off:${mcp_off:- none}$home_note" >> "$log"
  # Without COUNCIL_CODEX_MODEL there is one attempt on the config model. With it,
  # a rejected override falls back to the config model, so no model name is pinned.
  attempts="config"
  if [ -n "$CODEX_MODEL" ] && [ "$CODEX_MODEL" != "config" ]; then attempts="$CODEX_MODEL config"; fi
  for m in $attempts; do
    rm -f "$out"
    off=$(size_of "$log")
    set -- exec -s read-only --skip-git-repo-check --ephemeral --ignore-rules $CODEX_SEAT_FLAGS \
      -c skills.include_instructions=false -c 'notify=[]' -c 'shell_environment_policy.inherit="core"' \
      -C "$SEAT_CWD" -o "$out"
    for name in $mcp_off; do set -- "$@" -c "mcp_servers.$name.enabled=false"; done
    [ "$m" = "config" ] || set -- "$@" -m "$m"
    [ "$CODEX_EFFORT" = "config" ] || set -- "$@" -c "model_reasoning_effort=\"$CODEX_EFFORT\""
    ( cd "$SEAT_CWD" && run_limited "$TIMEOUT" codex "$@" - < "$PROMPT" >> "$log" 2>&1 )
    rc=$?
    seg="$(log_since "$log" "$off")"
    if [ "$rc" -eq 0 ] && [ -s "$out" ]; then
      used="$(printf '%s\n' "$seg" | sed -n 's/^model: //p' | head -1)"
      eff="$(printf '%s\n' "$seg" | sed -n 's/^reasoning effort: //p' | head -1)"
      echo "OK model=${used:-unknown} effort=${eff:-unknown} time=$(elapsed "$t0")s$read_note" > "$status"; return
    fi
    rm -f "$out"
    if [ "$rc" -eq 124 ]; then
      echo "FAILED: timed out after ${TIMEOUT}s (raise COUNCIL_TIMEOUT or lower COUNCIL_CODEX_EFFORT); see a.log" > "$status"; return
    fi
    if [ "$rc" -eq 130 ]; then echo "FAILED: interrupted; see a.log" > "$status"; return; fi
    errl="$(printf '%s\n' "$seg" | grep -E '^(ERROR|Error|error)' | head -1 | cut -c1-300)"
    case "$(codex_error_kind "$errl")" in
      signin) echo "UNAVAILABLE: codex is not signed in; run: codex login" > "$status"; return ;;
      limit)  echo "UNAVAILABLE: codex usage limit reached: $errl" > "$status"; return ;;
      model)
        if [ "$m" != "config" ]; then
          printf '\n=== model %s was rejected; retrying with the Codex config model ===\n' "$m" >> "$log"
          continue
        fi
        echo "UNAVAILABLE: codex rejected the model in ~/.codex/config.toml; set COUNCIL_CODEX_MODEL to a model your account can use: $errl" > "$status"; return ;;
    esac
    break
  done
  echo "FAILED: exit $rc${errl:+: $errl}; see a.log" > "$status"
}

# ---- gemini seat -------------------------------------------------------------
# Google's Gemini models through Google's Gemini API, with the user's own key
# (GEMINI_API_KEY). gemini_seat.py reads the prompt from prompt.txt and sends it in the
# request body; the key travels in a header, never on a command line or in a URL. The
# request declares no tools, so the seat cannot read files: with --repo it judges the
# prompt only, and its status says so.
run_gemini() {
  local out="$OUTDIR/b.md" log="$OUTDIR/b.log" status="$OUTDIR/b.status" ptimeout rc
  if [ "$PY_OK" -ne 1 ]; then
    echo "UNAVAILABLE: the gemini seat needs python3 3.7 or later, and no working python3 was found" > "$status"; return
  fi
  ptimeout=$(( TIMEOUT > 30 ? TIMEOUT - 15 : TIMEOUT ))   # the seat reports its own timeout first
  set -- -I "$SCRIPT_DIR/gemini_seat.py" --prompt-file "$PROMPT" --out "$out" --status-file "$status" \
    --timeout "$ptimeout"
  if [ "$REPO" -eq 1 ]; then set -- "$@" --prompt-only; fi
  ( cd "$EMPTY_CWD" && run_limited "$TIMEOUT" python3 "$@" < /dev/null >> "$log" 2>&1 )
  rc=$?
  if [ "$rc" -eq 124 ]; then
    rm -f "$out"; echo "FAILED: timed out after ${TIMEOUT}s (raise COUNCIL_TIMEOUT); see b.log" > "$status"; return
  fi
  if [ "$rc" -eq 130 ]; then rm -f "$out"; echo "FAILED: interrupted; see b.log" > "$status"; return; fi
  [ -s "$status" ] || echo "FAILED: exit $rc; see b.log" > "$status"
}

# ---- claude seat -------------------------------------------------------------
# Reads `claude -p --output-format stream-json` events: streams the answer text into the
# log as it arrives, notes tool calls, and writes the final answer to the file in argv[1].
CLAUDE_STREAM_FILTER='
import json, sys
sys.stdout.reconfigure(encoding="utf-8", errors="replace")
out_path = sys.argv[1]
def say(text):
    sys.stdout.write(text)
    sys.stdout.flush()
answer = None
ok = False
error_code = ""
for raw in sys.stdin.buffer:
    line = raw.decode("utf-8", "replace").strip()
    if not line:
        continue
    try:
        event = json.loads(line)
    except ValueError:
        say(line + "\n")
        continue
    if not isinstance(event, dict):
        continue
    kind = event.get("type")
    if kind == "system" and event.get("subtype") == "init":
        tools = event.get("tools") or []
        say("model: %s\ntools: %s\n--------\n" % (event.get("model"), ", ".join(tools) or "none"))
    elif kind == "stream_event":
        inner = event.get("event") or {}
        delta = inner.get("delta") or {}
        if inner.get("type") == "content_block_delta" and delta.get("type") == "text_delta":
            say(delta.get("text") or "")
    elif kind == "assistant":
        if event.get("error"):
            error_code = str(event.get("error"))
        for block in (event.get("message") or {}).get("content") or []:
            if isinstance(block, dict) and block.get("type") == "tool_use":
                say("\n[tool] %s %s\n" % (block.get("name"), json.dumps(block.get("input"))[:200]))
    elif kind == "result":
        answer = event.get("result") or ""
        ok = event.get("subtype") == "success" and not event.get("is_error") and bool(answer.strip())
        say("\n--------\nresult: %s\n" % ("ok" if ok else "error"))
        if not ok:
            say("error: %s: %s\n" % (error_code or event.get("subtype") or "unknown", answer.strip()[:300]))
if ok:
    with open(out_path, "w", encoding="utf-8") as handle:
        handle.write(answer.rstrip("\n") + "\n")
    sys.exit(0)
if answer is None:
    say("error: the claude CLI produced no result event\n")
sys.exit(3)
'

# Sorts the claude seat's errors into signin, limit or model, or prints nothing. The stream
# filter above writes "error: <code>: <message>", where <code> is the CLI's own error field,
# and the CLI writes tags such as [claude-code:unrecognized_model] to stderr. Phrases are
# matched only as a fallback, for the text output used without python3.
claude_error_kind() {   # $1 = the seat's log
  local lines
  lines="$(grep -E '^(error: |\[claude-code:|Error)' "$1")"
  if grep -Eq '^error: authentication_failed:' <<<"$lines" \
     || grep -Eiq 'not logged in|run /login|invalid api key' <<<"$lines"; then echo signin
  elif grep -Eq '^error: (rate_limit|billing_error):' <<<"$lines" \
     || grep -Eiq 'usage limit|rate limit' <<<"$lines"; then echo limit
  elif grep -Eq '^\[claude-code:unrecognized_model\]|^error: invalid_request: (.*[^a-z_])?model([^a-z_]|$)' <<<"$lines"; then echo model
  fi
}

run_claude() {
  local out="$OUTDIR/c.md" log="$OUTDIR/c.log" status="$OUTDIR/c.status"
  local t0 rc tools used errl
  if ! command -v claude >/dev/null 2>&1; then
    echo "UNAVAILABLE: claude CLI not found on PATH" > "$status"; return
  fi
  t0=$(date +%s)
  tools=""; [ "$REPO" -eq 1 ] && tools="Read,Grep,Glob"
  # Fresh context, nothing from the user's setup, no tool that can change anything:
  # --safe-mode skips CLAUDE.md, memory, skills, plugins, hooks and MCP servers;
  # --setting-sources "" skips settings files; --restricted keeps file reads inside the
  # working directory; --tools allows nothing, or only Read, Grep and Glob with --repo.
  # The calling session's effort variables are dropped so they cannot override --effort.
  set -- -p --model "$CLAUDE_MODEL" --tools "$tools" --safe-mode --restricted --setting-sources "" \
    --strict-mcp-config --disable-slash-commands --permission-mode dontAsk --no-session-persistence
  [ -n "$CLAUDE_EFFORT" ] && set -- "$@" --effort "$CLAUDE_EFFORT"
  rm -f "$out"
  if [ "$PY_OK" -eq 1 ]; then
    ( cd "$SEAT_CWD" && run_limited "$TIMEOUT" env -u CLAUDE_EFFORT -u CLAUDE_CODE_EFFORT_LEVEL \
        claude "$@" --output-format stream-json --verbose --include-partial-messages < "$PROMPT" 2>> "$log" ) \
      | python3 -I -u -c "$CLAUDE_STREAM_FILTER" "$out" >> "$log"
    rc=${PIPESTATUS[0]}
  else   # no working python3: the answer arrives in one piece at the end
    ( cd "$SEAT_CWD" && run_limited "$TIMEOUT" env -u CLAUDE_EFFORT -u CLAUDE_CODE_EFFORT_LEVEL \
        claude "$@" --output-format text < "$PROMPT" 2>> "$log" ) \
      | tee -a "$log" > "$out"
    rc=${PIPESTATUS[0]}
  fi
  if [ "$rc" -eq 0 ] && [ -s "$out" ]; then
    used="$(sed -n 's/^model: //p' "$log" | head -1)"
    echo "OK model=${used:-$CLAUDE_MODEL} effort=${CLAUDE_EFFORT:-default} time=$(elapsed "$t0")s" > "$status"; return
  fi
  rm -f "$out"
  if [ "$rc" -eq 124 ]; then
    echo "FAILED: timed out after ${TIMEOUT}s; see c.log" > "$status"; return
  fi
  if [ "$rc" -eq 130 ]; then echo "FAILED: interrupted; see c.log" > "$status"; return; fi
  errl="$(grep -E '^error: ' "$log" | head -1 | cut -c1-200)"
  [ -n "$errl" ] || errl="$(grep -E '^(\[claude-code:|Error)' "$log" | head -1 | cut -c1-200)"
  case "$(claude_error_kind "$log")" in
    signin) echo "UNAVAILABLE: claude CLI is not signed in; run claude, then type /login${errl:+ ($errl)}" > "$status" ;;
    limit)  echo "UNAVAILABLE: claude usage limit reached: $errl" > "$status" ;;
    model)  echo "UNAVAILABLE: model '$CLAUDE_MODEL' was rejected; set COUNCIL_CLAUDE_MODEL to opus, sonnet or a full model name: $errl" > "$status" ;;
    *)      echo "FAILED: exit $rc${errl:+: $errl}; see c.log" > "$status" ;;
  esac
}

# ---- dispatch in parallel ----------------------------------------------------
{
  echo "convening council: mode=$MODE seats=$(echo $SEATS | tr ' ' ',') timeout=${TIMEOUT}s"
  echo "outdir: $OUTDIR"
  echo "seat root: $SEAT_CWD$([ "$REPO" -eq 1 ] && echo ' (the repository; seats may read it)')"
  echo "watch live:"
  for s in $SEATS; do echo "  tail -F \"$OUTDIR/$(file_of "$s").log\"   # $s"; done
} >&2
case " $SEATS " in *" codex "*) make_codex_home ;; esac
for s in $SEATS; do "run_$s" & PIDS="$PIDS $!"; done
for p in $PIDS; do   # a wait cut short by Ctrl-C returns above 128; wait again for that seat
  while :; do
    wait "$p" 2>/dev/null; rc=$?
    if [ "$rc" -le 128 ] || ! kill -0 "$p" 2>/dev/null; then break; fi
  done
done

# ---- report ------------------------------------------------------------------
lab_of() { case "$1" in codex) echo OpenAI ;; gemini) echo Google ;; claude) echo Anthropic ;; esac; }
SEATED=0; SEATED_NAMES=""
echo
echo "===== COUNCIL RESULT ====="
echo "mode: $MODE"
echo "outdir: $OUTDIR"
for s in $ALL_SEATS; do
  case " $SEATS " in
    *" $s "*) ;;
    *) echo "  $s ($(lab_of "$s")): SKIPPED (not in --seats)"; continue ;;
  esac
  b="$(file_of "$s")"
  st="$(head -1 "$OUTDIR/$b.status" 2>/dev/null)"
  [ -n "$st" ] || st="FAILED: the seat wrote no status; see $b.log"
  echo "  $s ($(lab_of "$s")): $st"
  case "$st" in OK*) SEATED=$((SEATED + 1)); SEATED_NAMES="${SEATED_NAMES:+$SEATED_NAMES, }$s" ;; esac
done
FILES=""; for s in $SEATS; do FILES="${FILES:+$FILES, }$s $(file_of "$s").*"; done
echo "files: $FILES"
echo "seated: $SEATED / $ALL_COUNT${SEATED_NAMES:+ ($SEATED_NAMES)}"
if [ "$SEATED" -eq 0 ]; then
  echo "ERROR: no seat answered; do not present this as a review." >&2
  exit 1
fi
if [ "$SEATED" -eq 1 ]; then
  echo "note: one seat answered. Report it as a second opinion, never as a consensus."
  echo "note: if a model from $(lab_of "$SEATED_NAMES") wrote the work, this answer is a fresh-context self-check, not a cross-lab review."
fi
exit 0
