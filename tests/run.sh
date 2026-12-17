#!/usr/bin/env bash
# Offline tests for blind-council. They run the real council.sh, gemini_seat.py and
# lint_blinding.sh against stand-ins: stub codex and claude commands in tests/fake-bin,
# and a local stand-in for the Gemini API (tests/stub_gemini.py). No network, no keys,
# no real model call. Needs bash, python3 3.7 or later, perl and git.
#
# Usage: tests/run.sh        Exit: 0 when every check passes, 1 otherwise.
set -u

HERE="$(cd "$(dirname "$0")" && pwd -P)"
ROOT="$(dirname "$HERE")"
SCRIPTS="$ROOT/skills/blind-council/scripts"
COUNCIL="$SCRIPTS/council.sh"
LINT="$SCRIPTS/lint_blinding.sh"
SEAT="$SCRIPTS/gemini_seat.py"
FAKE_BIN="$HERE/fake-bin"
SYS_PATH="/usr/bin:/bin:/usr/sbin:/sbin"

REAL_PY="$(command -v python3 || true)"
[ -n "$REAL_PY" ] || { echo "the tests need python3"; exit 1; }
for tool in perl git; do command -v "$tool" >/dev/null || { echo "the tests need $tool"; exit 1; }; done

W="$(mktemp -d "${TMPDIR:-/tmp}/bc-tests.XXXXXX")" || exit 1
W="$(cd "$W" && pwd -P)"
SERVER_PID=""
cleanup() {
  if [ -n "$SERVER_PID" ]; then kill "$SERVER_PID" 2>/dev/null; wait "$SERVER_PID" 2>/dev/null; fi
  rm -rf "$W"
}
trap cleanup EXIT
mkdir -p "$W/home" "$W/tmp" "$W/codex-home" "$W/inputs"

# ---- the Gemini API stand-in -------------------------------------------------
KEY="fake-test-key-$$"
GLOG="$W/gemini-requests.jsonl"
: > "$GLOG"
STUB_GEMINI_KEY="$KEY" STUB_GEMINI_LOG="$GLOG" "$REAL_PY" -I "$HERE/stub_gemini.py" "$W/port" &
SERVER_PID=$!
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do [ -s "$W/port" ] && break; sleep 0.25; done
[ -s "$W/port" ] || { echo "the Gemini API stand-in did not start"; exit 1; }
BASE="http://127.0.0.1:$(cat "$W/port")/v1beta"

# ---- check helpers -------------------------------------------------------------
PASS=0; FAIL=0; GROUP=""; GROUP_FAIL=0
group() { finish_group; GROUP="$1"; GROUP_FAIL=0; }
finish_group() { [ -z "$GROUP" ] || { [ "$GROUP_FAIL" -eq 0 ] && echo "ok    $GROUP" || echo "FAIL  $GROUP"; }; }
check() {   # check <what> <command...>: the check passes when the command succeeds
  local what="$1"; shift
  if "$@"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); GROUP_FAIL=$((GROUP_FAIL + 1)); echo "      failed: $what"; fi
}
has() { [ -f "$1" ] && grep -qF -- "$2" "$1"; }          # has <file> <text>
lacks() { [ ! -f "$1" ] || ! grep -qF -- "$2" "$1"; }    # lacks <file> <text>
has_line() { [ -f "$1" ] && grep -qxF -- "$2" "$1"; }    # has_line <file> <whole line>
follows() {   # follows <file> <line> <next line>: <next line> comes right after <line>
  [ -f "$1" ] && awk -v a="$2" -v b="$3" 'seen && $0 == b { found = 1 } { seen = ($0 == a) } END { exit !found }' "$1"
}
equal() { [ "$1" = "$2" ]; }
same_file() { [ -f "$1" ] && [ -f "$2" ] && cmp -s "$1" "$2"; }
absent() { [ ! -e "$1" ]; }
gone() {   # gone <pid>: the process has ended (a zombie counts), within 5 seconds
  local state
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    state="$(ps -o stat= -p "$1" 2>/dev/null | tr -d ' ')"
    case "$state" in ''|Z*) return 0 ;; esac
    sleep 0.25
  done
  return 1
}
status_of() { head -1 "$OUT/$1.status" 2>/dev/null; }   # status_of <letter>
result_line() { grep "^  $1 (" "$C/stdout" | head -1; }   # result_line <seat>
starts() { case "$1" in "$2"*) return 0 ;; esac; return 1; }   # starts <text> <prefix>
contains() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }   # contains <text> <part>

# ---- running the scripts in a clean environment -----------------------------------
N=0
new_case() {   # a fresh folder for one run: $C, with stub logs in $LOGS and the outdir $OUT
  N=$((N + 1)); C="$W/case$N"; LOGS="$C/logs"; OUT="$C/out"; mkdir -p "$LOGS"; E=""
}
cenv() {   # cenv [VAR=value...] command...: a clean environment, the stubs first on PATH
  set -- env -i HOME="$W/home" PATH="$FAKE_BIN:$SYS_PATH" TMPDIR="$W/tmp" LANG=C LC_ALL=C \
    STUB_LOG_DIR="$LOGS" STUB_REAL_PYTHON3="$REAL_PY" CODEX_HOME="$W/codex-home" \
    GEMINI_API_KEY="$KEY" COUNCIL_GEMINI_BASE_URL="$BASE" COUNCIL_GEMINI_MODEL=gemini-test-ok \
    "$@"
  if [ "${CENV_EXEC:-0}" = 1 ]; then exec "$@"; fi   # CENV_EXEC=1: replace this shell
  "$@"
}
council() {   # council <council.sh arguments>: extra VAR=value words from $E; sets RC
  # shellcheck disable=SC2086
  cenv $E bash "$COUNCIL" "$@" > "$C/stdout" 2> "$C/stderr"
  RC=$?
}
mark() { MARK="$(wc -l < "$GLOG" | tr -d ' ')"; }
requests() {   # one summary line per Gemini API request since the last mark
  tail -n +"$((MARK + 1))" "$GLOG" | "$REAL_PY" -I -c '
import hashlib, json, sys
for raw in sys.stdin:
    e = json.loads(raw)
    body = e.get("body") or {}
    config = body.get("generationConfig") or {}
    text = "".join(p.get("text") or "" for c in body.get("contents") or [] for p in c.get("parts") or [])
    print("%s %s max=%s think=%s token=%s key_ok=%s key_in_url=%s tools=%s sha=%s" % (
        e["method"], e["path"], config.get("maxOutputTokens", "-"),
        (config.get("thinkingConfig") or {}).get("thinkingLevel", "-"), body.get("continuationToken", "-"),
        e["key_ok"], e["key_in_url"], "tools" in body,
        hashlib.sha256(text.encode("utf-8")).hexdigest()[:16] if text else "-"))
'
}
sha16() { "$REAL_PY" -I -c 'import hashlib, sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest()[:16])' "$1"; }
count_lines() { if [ -f "$1" ]; then grep -c -- "$2" "$1"; else echo 0; fi; }

# ---- inputs ------------------------------------------------------------------------
CANARY="CANARY-7f3a19"
ART="$W/inputs/artifact.md"
cat > "$ART" <<EOF
# Capacity note

The service handles 1,000 requests a week, so it needs capacity for 12,000 requests a year.
Reference code: $CANARY.
EOF
printf 'Is the yearly total right?\n' > "$W/inputs/question.md"
printf '# Helper\n\nThe class uses @dataclass and mails ops@example.com on failure.\n' > "$W/inputs/at.md"
printf 'Claude wrote this plan. I scored the options.\nAsk the council and poke holes in it.\n' > "$W/inputs/tells.md"
: > "$W/inputs/empty.md"

# =====================================================================================
group "usage errors exit 2 and send nothing"
new_case; council; check "no arguments" equal "$RC" 2
new_case; council --mode bogus --artifact "$ART"; check "bad mode" equal "$RC" 2
new_case; council --artifact "$ART" --seats nope; check "unknown seat" equal "$RC" 2
check "unknown seat message" has "$C/stderr" "unknown seat 'nope'"
new_case; council --mode independent --question "$W/inputs/question.md" --artifact "$ART"
check "independent mode refuses --artifact" equal "$RC" 2
new_case; council --artifact "$ART" --question missing/question.md
check "a --question that looks like a missing file" equal "$RC" 2
new_case; council --artifact "$W/inputs/empty.md"; check "empty artifact" equal "$RC" 2
new_case; E="COUNCIL_TIMEOUT=0"; council --artifact "$ART"; check "zero timeout" equal "$RC" 2
check "no seat ran" absent "$LOGS/codex.argv"

# =====================================================================================
group "three seats answer the same prompt"
new_case; E="CLAUDE_EFFORT=max CLAUDE_CODE_EFFORT_LEVEL=max"; mark
council --artifact "$ART" --outdir "$OUT"
check "exit 0" equal "$RC" 0
check "codex result" starts "$(result_line codex)" "  codex (OpenAI): OK model=stub-codex-config effort=high"
check "gemini result" starts "$(result_line gemini)" "  gemini (Google): OK model=gemini-test-ok-001 effort=high"
check "claude result" starts "$(result_line claude)" "  claude (Anthropic): OK model=stub-claude-1 effort=high"
check "files line" has_line "$C/stdout" "files: codex a.*, gemini b.*, claude c.*"
check "seated line" has_line "$C/stdout" "seated: 3 / 3 (codex, gemini, claude)"
check "status file matches the report" equal "$(status_of a)" "$(result_line codex | sed 's/^  codex (OpenAI): //')"
check "codex answer" has "$OUT/a.md" "VERDICT: FLAWED"
check "gemini answer" has "$OUT/b.md" "VERDICT: SOUND"
check "gemini answer has no thought text" lacks "$OUT/b.md" "thought summary"
check "claude answer" has "$OUT/c.md" "VERDICT: SOUND_WITH_GAPS"
check "codex got prompt.txt on stdin" same_file "$OUT/prompt.txt" "$LOGS/codex.stdin"
check "claude got prompt.txt on stdin" same_file "$OUT/prompt.txt" "$LOGS/claude.stdin"
REQ="$(requests)"
check "gemini sent one request" equal "$(printf '%s\n' "$REQ" | grep -c .)" 1
check "gemini sent prompt.txt" contains "$REQ" "sha=$(sha16 "$OUT/prompt.txt")"
check "gemini key only in the header" contains "$REQ" "key_ok=True key_in_url=False"
check "gemini request declares no tools" contains "$REQ" "tools=False"
check "gemini default budget and thinking level" contains "$REQ" "max=65536 think=HIGH"
check "the prompt holds the document" has "$OUT/prompt.txt" "$CANARY"
check "no prompt on codex's command line" lacks "$LOGS/codex.argv" "$CANARY"
check "no prompt on claude's command line" lacks "$LOGS/claude.argv" "$CANARY"
check "no prompt on a python3 command line" lacks "$LOGS/python3.argv" "$CANARY"
check "the key is in no output file" equal "$(grep -rlF "$KEY" "$OUT" | wc -l | tr -d ' ')" 0
check "no model or council name among the outdir files" \
  equal "$(find "$OUT" \( -iname '*codex*' -o -iname '*gemini*' -o -iname '*claude*' -o -iname '*council*' \) | wc -l | tr -d ' ')" 0
check "marker present" has "$OUT/.review-output" "review run"
check "marker text is neutral" lacks "$OUT/.review-output" "council"
check "the prompt's own wording passes the blinding check" bash "$LINT" "$OUT/prompt.txt"
check "the review prompt carries the answer format" has "$OUT/prompt.txt" "VERDICT: SOUND | SOUND_WITH_GAPS | FLAWED"
check "the prompt does not raise authorship" lacks "$OUT/prompt.txt" "who wrote"

# =====================================================================================
group "codex seat isolation"
A="$LOGS/codex.argv"
check "read-only sandbox" follows "$A" "-s" "read-only"
for flag in exec --skip-git-repo-check --ephemeral --ignore-rules skills.include_instructions=false \
  'notify=[]' 'shell_environment_policy.inherit="core"' 'model_reasoning_effort="high"' -; do
  check "codex argument $flag" has_line "$A" "$flag"
done
for feature in plugins apps image_generation hooks; do check "codex --disable $feature" follows "$A" "--disable" "$feature"; done
check "answer goes to a.md" follows "$A" "-o" "$OUT/a.md"
check "no -m by default" lacks "$A" "-m"
SEAT_DIR="$(sed -n 's/^seat root: //p' "$C/stderr")"
check "codex works in the seat folder" follows "$A" "-C" "$SEAT_DIR"
check "codex ran in the seat folder" equal "$(cat "$LOGS/codex.cwd")" "$SEAT_DIR"
check "claude ran in the seat folder" equal "$(cat "$LOGS/claude.cwd")" "$SEAT_DIR"
check "the seat folder is named review" equal "$(basename "$SEAT_DIR")" "review"
check "the seat folder path names no lab or council" equal "$(printf '%s' "$SEAT_DIR" | grep -ciE 'claude|codex|gemini|council|anthropic|openai')" 0
check "the seat folder is removed afterwards" absent "$SEAT_DIR"
check "codex log starts with setup" starts "$(head -1 "$OUT/a.log")" "setup: plugins, apps"

new_case; E='STUB_CODEX_MCP=[{"name":"srv-one","enabled":true},{"name":"srv-off","enabled":false}]'
council --artifact "$ART" --outdir "$OUT" --seats codex
check "an enabled MCP server is turned off" has_line "$LOGS/codex.argv" "mcp_servers.srv-one.enabled=false"
check "a disabled MCP server is left alone" lacks "$LOGS/codex.argv" "srv-off"
check "the log names the servers turned off" has "$OUT/a.log" "MCP servers off: srv-one"

new_case; E='STUB_CODEX_MCP=[{"name":"bad.name","enabled":true}]'
council --artifact "$ART" --outdir "$OUT" --seats codex
check "an MCP server that cannot be turned off stops the seat" starts "$(status_of a)" "UNAVAILABLE: the Codex MCP server \"bad.name\" cannot be turned off"
check "codex exec never ran" absent "$LOGS/codex.argv"

new_case; E="COUNCIL_CODEX_EFFORT=config COUNCIL_CODEX_MODEL=stub-model-x"
council --artifact "$ART" --outdir "$OUT" --seats codex
check "COUNCIL_CODEX_MODEL passes -m" follows "$LOGS/codex.argv" "-m" "stub-model-x"
check "effort config passes no effort" lacks "$LOGS/codex.argv" "model_reasoning_effort"

printf '[mcp_servers.from-toml]\ncommand = "x"\n' > "$W/codex-home/config.toml"
new_case; E="STUB_PYTHON_BROKEN=1"
council --artifact "$ART" --outdir "$OUT" --seats codex
check "without python3 the MCP names come from config.toml" has_line "$LOGS/codex.argv" "mcp_servers.from-toml.enabled=false"
rm -f "$W/codex-home/config.toml"

# The user's global AGENTS.md must not reach the seat, and the sign-in must survive a token refresh.
new_case; E=""
council --artifact "$ART" --outdir "$OUT" --seats codex
check "a home without AGENTS.md is used as it is" has_line "$LOGS/codex.env" "CODEX_HOME=$W/codex-home"
check "and the status has no note" lacks "$OUT/a.status" "AGENTS.md"
for name in AGENTS.md AGENTS.override.md; do
  for how in write replace; do
    HOME2="$W/codex-home-$name-$how"; mkdir -p "$HOME2/rules"
    echo "Personal instructions $CANARY" > "$HOME2/$name"; echo "signed-in" > "$HOME2/auth.json"; echo 'model = "x"' > "$HOME2/config.toml"
    : > "$HOME2/.env"
    new_case; E="CODEX_HOME=$HOME2 STUB_CODEX_REFRESH=$how"
    council --artifact "$ART" --outdir "$OUT" --seats codex
    SEAT_HOME="$(sed -n 's/^CODEX_HOME=//p' "$LOGS/codex.env")"
    check "$name ($how): the seat answers" starts "$(status_of a)" "OK model="
    check "$name ($how): the seat has another home" equal "$([ "$SEAT_HOME" != "$HOME2" ] && echo yes)" yes
    check "$name ($how): the instructions are not in it" lacks "$LOGS/codex.home" "AGENTS"
    check "$name ($how): the other entries are" equal "$(tr '\n' ' ' < "$LOGS/codex.home")" ".env auth.json config.toml rules "
    check "$name ($how): the seat is signed in" has_line "$LOGS/codex.auth" "signed-in"
    check "$name ($how): the log says so" has "$OUT/a.log" "global AGENTS.md left out"
    check "$name ($how): a refreshed sign-in reaches the real home" has_line "$HOME2/auth.json" "refreshed"
    check "$name ($how): the real instructions are untouched" has "$HOME2/$name" "$CANARY"
    check "$name ($how): the temporary home is removed" absent "$SEAT_HOME"
    check "$name ($how): its path names no lab or council" equal "$(printf '%s' "$SEAT_HOME" | grep -ciE 'claude|codex|gemini|council|anthropic|openai')" 0
  done
done
rm -f "$HOME2/auth.json"
new_case; E="CODEX_HOME=$HOME2"
council --artifact "$ART" --outdir "$OUT" --seats codex
check "without auth.json the seat keeps the real home" has_line "$LOGS/codex.env" "CODEX_HOME=$HOME2"
check "and the status line says that it read AGENTS.md" contains "$(status_of a)" "(read the global AGENTS.md)"

# =====================================================================================
group "claude seat isolation"
new_case; E="CLAUDE_EFFORT=max CLAUDE_CODE_EFFORT_LEVEL=max"
council --artifact "$ART" --outdir "$OUT" --seats claude
A="$LOGS/claude.argv"
check "no tools" follows "$A" "--tools" ""
check "no settings files" follows "$A" "--setting-sources" ""
check "model opus" follows "$A" "--model" "opus"
check "effort high" follows "$A" "--effort" "high"
check "permission mode dontAsk" follows "$A" "--permission-mode" "dontAsk"
check "stream-json output" follows "$A" "--output-format" "stream-json"
for flag in -p --safe-mode --restricted --strict-mcp-config --disable-slash-commands --no-session-persistence; do
  check "claude argument $flag" has_line "$A" "$flag"
done
check "the host's CLAUDE_EFFORT is dropped" lacks "$LOGS/claude.env" "CLAUDE_EFFORT="
check "the host's CLAUDE_CODE_EFFORT_LEVEL is dropped" lacks "$LOGS/claude.env" "CLAUDE_CODE_EFFORT_LEVEL="
check "claude log shows the model" has_line "$OUT/c.log" "model: stub-claude-1"
check "claude log shows no tools" has_line "$OUT/c.log" "tools: none"

# =====================================================================================
group "missing, failed and skipped seats"
new_case; mkdir -p "$C/bin"; ln -s "$FAKE_BIN/claude" "$C/bin/claude"; ln -s "$FAKE_BIN/python3" "$C/bin/python3"
E="PATH=$C/bin:$SYS_PATH"
council --artifact "$ART" --outdir "$OUT"
check "a missing CLI still exits 0" equal "$RC" 0
check "codex not on PATH" equal "$(result_line codex)" "  codex (OpenAI): UNAVAILABLE: codex CLI not found on PATH"
check "two seats answered" has_line "$C/stdout" "seated: 2 / 3 (gemini, claude)"

new_case; E="STUB_CODEX=signin STUB_CLAUDE=signin GEMINI_API_KEY="
council --artifact "$ART" --outdir "$OUT"
check "no seat answered: exit 1" equal "$RC" 1
check "seated 0" has_line "$C/stdout" "seated: 0 / 3"
check "no-seat warning" has "$C/stderr" "no seat answered"
check "gemini without a key" starts "$(status_of b)" "UNAVAILABLE: GEMINI_API_KEY is not set"

new_case; council --artifact "$ART" --outdir "$OUT" --seats CLAUDE,claude
check "one seat: exit 0" equal "$RC" 0
check "codex skipped" equal "$(result_line codex)" "  codex (OpenAI): SKIPPED (not in --seats)"
check "gemini skipped" equal "$(result_line gemini)" "  gemini (Google): SKIPPED (not in --seats)"
check "seated 1" has_line "$C/stdout" "seated: 1 / 3 (claude)"
check "one-seat note" has "$C/stdout" "Report it as a second opinion, never as a consensus"
check "a skipped seat leaves no files" absent "$OUT/a.log"
check "files line lists the asked seat" has_line "$C/stdout" "files: claude c.*"

# =====================================================================================
group "codex errors are sorted by field"
new_case; E="STUB_CODEX=signin"; council --artifact "$ART" --outdir "$OUT" --seats codex
check "signed out" equal "$(status_of a)" "UNAVAILABLE: codex is not signed in; run: codex login"
new_case; E="STUB_CODEX=limit"; council --artifact "$ART" --outdir "$OUT" --seats codex
check "usage limit from status 429" starts "$(status_of a)" "UNAVAILABLE: codex usage limit reached"
new_case; E="STUB_CODEX=number"; council --artifact "$ART" --outdir "$OUT" --seats codex
check "401 and 429 inside other numbers are no sign-in or limit error" starts "$(status_of a)" "FAILED: exit 1: ERROR: stream disconnected"
new_case; E="STUB_CODEX=reject-override COUNCIL_CODEX_MODEL=stub-gone"
council --artifact "$ART" --outdir "$OUT" --seats codex
check "a rejected override falls back to the config model" starts "$(status_of a)" "OK model=stub-codex-config"
check "two codex calls" equal "$(count_lines "$LOGS/codex.argv" '^--- call$')" 2
check "the log says why" has "$OUT/a.log" "model stub-gone was rejected; retrying with the Codex config model"
new_case; E="STUB_CODEX=reject-all"; council --artifact "$ART" --outdir "$OUT" --seats codex
check "a rejected config model is a setup problem" starts "$(status_of a)" "UNAVAILABLE: codex rejected the model in ~/.codex/config.toml"

# =====================================================================================
group "claude errors are sorted by field"
new_case; E="STUB_CLAUDE=signin"; council --artifact "$ART" --outdir "$OUT" --seats claude
check "signed out" starts "$(status_of c)" "UNAVAILABLE: claude CLI is not signed in; run claude, then type /login (error: authentication_failed"
new_case; E="STUB_CLAUDE=limit"; council --artifact "$ART" --outdir "$OUT" --seats claude
check "usage limit" starts "$(status_of c)" "UNAVAILABLE: claude usage limit reached"
new_case; E="STUB_CLAUDE=badmodel COUNCIL_CLAUDE_MODEL=stub-gone"; council --artifact "$ART" --outdir "$OUT" --seats claude
check "rejected model" starts "$(status_of c)" "UNAVAILABLE: model 'stub-gone' was rejected"
new_case; E="STUB_PYTHON_BROKEN=1"; council --artifact "$ART" --outdir "$OUT" --seats claude,gemini
check "without python3 claude answers as text" starts "$(status_of c)" "OK model=opus"
check "the text answer is saved" has "$OUT/c.md" "VERDICT: SOUND_WITH_GAPS"
check "without python3 the gemini seat is unavailable" starts "$(status_of b)" "UNAVAILABLE: the gemini seat needs python3"

# =====================================================================================
group "timeouts and stopping"
new_case; E="STUB_CODEX=hang STUB_CLAUDE=hang COUNCIL_TIMEOUT=2"
council --artifact "$ART" --outdir "$OUT" --seats codex,claude
check "codex timed out" starts "$(status_of a)" "FAILED: timed out after 2s"
check "claude timed out" starts "$(status_of c)" "FAILED: timed out after 2s"
check "a command codex started in its own process group is stopped too" gone "$(cat "$LOGS/codex-grandchild.pid")"

new_case; E=""
# The subshell execs env, and env execs bash, so $! is the PID of council.sh itself.
( CENV_EXEC=1 cenv STUB_CODEX=hang STUB_CLAUDE=hang COUNCIL_TIMEOUT=60 bash "$COUNCIL" --artifact "$ART" \
    --outdir "$OUT" --seats codex,claude ) > "$C/stdout" 2> "$C/stderr" &
BG=$!
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do [ -s "$LOGS/codex-grandchild.pid" ] && break; sleep 0.25; done
kill -TERM "$BG"; wait "$BG" 2>/dev/null; RC=$?
check "TERM to the script exits 143" equal "$RC" 143
check "TERM stops the seats" gone "$(cat "$LOGS/codex-grandchild.pid")"

new_case; E="COUNCIL_GEMINI_MODEL=gemini-test-slow COUNCIL_TIMEOUT=2"
council --artifact "$ART" --outdir "$OUT" --seats gemini
check "a slow Gemini API call times out" contains "$(status_of b)" "timed out"
check "and fails" starts "$(status_of b)" "FAILED"

# =====================================================================================
group "overwrite guard"
new_case; mkdir -p "$OUT"; echo "keep me" > "$OUT/a.md"
council --artifact "$ART" --outdir "$OUT"
check "a file it did not write: exit 2" equal "$RC" 2
check "the message names it" has "$C/stderr" "already holds a.md"
check "the file is untouched" has_line "$OUT/a.md" "keep me"

new_case; mkdir -p "$OUT"; echo "x" > "$OUT/.review-output"; echo "stale" > "$OUT/a.md"; echo "stale" > "$OUT/b.md"
council --artifact "$ART" --outdir "$OUT" --seats codex
check "with the marker a rerun may overwrite" equal "$RC" 0
check "the stale answer is replaced" lacks "$OUT/a.md" "stale"
check "a stale file of a seat not asked for is removed" absent "$OUT/b.md"

new_case; mkdir -p "$OUT"; echo "x" > "$OUT/.review-output"; echo "theirs" > "$OUT/PROMPT.TXT"
council --artifact "$ART" --outdir "$OUT"
check "a name that differs only in case: exit 2" equal "$RC" 2
check "the message names it" has "$C/stderr" "holds PROMPT.TXT"

new_case; mkdir -p "$OUT"; echo "notes" > "$OUT/notes.md"
council --artifact "$ART" --outdir "$OUT" --seats codex
check "unrelated files are fine" equal "$RC" 0

new_case; E="TMPDIR=$W/claude-tmp"; mkdir -p "$W/claude-tmp"
council --artifact "$ART" --outdir "$OUT" --seats codex
check "a TMPDIR that names a lab is not used for the seat folder" lacks "$LOGS/codex.cwd" "claude-tmp"

# =====================================================================================
group "--repo"
REPO="$W/repo"; mkdir -p "$REPO/src" "$W/norepo"
git -C "$REPO" init -q; printf 'x = 1\n' > "$REPO/src/app.py"
REPO="$(cd "$REPO" && pwd -P)"
new_case; ( cd "$W/norepo" && council --artifact "$ART" --outdir "$OUT" --repo; exit "$RC" ); RC=$?
check "outside a git repository: exit 2" equal "$RC" 2
check "the message says why" has "$C/stderr" "run council.sh from inside the git repository"
new_case; ( cd "$REPO" && council --artifact "$ART" --outdir "$REPO/out" --repo; exit "$RC" ); RC=$?
check "an outdir inside the repository: exit 2" equal "$RC" 2
check "and it is not left behind" absent "$REPO/out"
new_case; cp "$ART" "$REPO/notes.md"; ( cd "$REPO" && council --artifact "$REPO/notes.md" --outdir "$OUT" --repo; exit "$RC" ); RC=$?
check "an artifact inside the repository: exit 2" equal "$RC" 2
rm -f "$REPO/notes.md"
new_case; ( cd "$REPO/src" && council --artifact "$W/inputs/at.md" --outdir "$OUT" --repo; exit "$RC" ); RC=$?
check "a good --repo run: exit 0" equal "$RC" 0
check "codex works from the repository root" follows "$LOGS/codex.argv" "-C" "$REPO"
check "claude runs from the repository root" equal "$(cat "$LOGS/claude.cwd")" "$REPO"
check "claude may read, grep and glob" follows "$LOGS/claude.argv" "--tools" "Read,Grep,Glob"
check "gemini says it judged the prompt only" starts "$(status_of b)" "OK (prompt only) model=gemini-test-ok-001"
check "the prompt names the repository" has "$OUT/prompt.txt" "The repository this material refers to is at $REPO."
check "every @ is escaped" has "$OUT/prompt.txt" '\@dataclass'
check "no bare @ is left" equal "$(grep -c '[^\\]@' "$OUT/prompt.txt")" 0
check "the prompt explains the escape" has "$OUT/prompt.txt" "Every at sign in this prompt has a backslash before it."
new_case; council --artifact "$W/inputs/at.md" --outdir "$OUT" --seats codex
check "without --repo the @ stays as it is" has "$OUT/prompt.txt" "uses @dataclass and mails ops@example.com"

# =====================================================================================
group "modes and questions"
new_case; council --mode independent --question "$W/inputs/question.md" --outdir "$OUT" --seats codex
check "independent mode: exit 0" equal "$RC" 0
check "independent prompt asks for an answer" has "$OUT/prompt.txt" "Answer the following question directly and completely"
check "independent prompt has no review format" lacks "$OUT/prompt.txt" "VERDICT:"
check "independent prompt holds the question" has "$OUT/prompt.txt" "Is the yearly total right?"
check "the independent wording passes the blinding check" bash "$LINT" "$OUT/prompt.txt"
new_case; council --artifact "$ART" --question "Is the yearly total right?" --outdir "$OUT" --seats codex
check "review mode shows the question above the document" has "$OUT/prompt.txt" "QUESTION THE DOCUMENT ANSWERS"

# =====================================================================================
group "blinding check"
new_case; council --artifact "$W/inputs/tells.md" --outdir "$OUT"
check "tells in the artifact: exit 3" equal "$RC" 3
check "attribution found" has "$C/stderr" 'tells.md:1: attribution: "Claude"'
check "first person found" has "$C/stderr" 'tells.md:1: first-person: "I"'
check "council found" has "$C/stderr" 'tells.md:2: council: "council"'
check "verdict pressure found" has "$C/stderr" 'tells.md:2: pressure: "poke holes"'
check "nothing written" absent "$OUT"
check "nothing sent" absent "$LOGS/codex.argv"
new_case; council --artifact "$W/inputs/tells.md" --outdir "$OUT" --seats codex --lint-allow Claude,first-person,council,pressure
check "--lint-allow accepts words and categories" equal "$RC" 0
new_case; council --artifact "$W/inputs/tells.md" --outdir "$OUT" --seats codex --lint-allow Claude
check "--lint-allow accepts only what it names" equal "$RC" 3
new_case; council --artifact "$W/inputs/tells.md" --outdir "$OUT" --seats codex --no-lint
check "--no-lint skips the check" equal "$RC" 0
new_case; council --mode independent --question "Should I ask the council?" --outdir "$OUT" --seats codex
check "a question given as text is checked too" equal "$RC" 3
check "and named --question" has "$C/stderr" '--question:1: first-person: "I"'

check "standalone: a clean file exits 0" bash "$LINT" "$ART"
bash "$LINT" "$W/inputs/tells.md" > "$W/lint.out"; RC=$?
check "standalone: findings exit 1" equal "$RC" 1
check "standalone: one line per finding" equal "$(grep -c . "$W/lint.out")" 4
printf 'As an AI language model, my view: be brutal and find all the bugs. Other models agree. GPT-5 too.\n' \
  | bash "$LINT" --label text - > "$W/lint.out"
for found in 'text:1: attribution: "As an AI"' 'text:1: first-person: "my"' 'text:1: pressure: "be brutal"' \
  'text:1: pressure: "find all the bugs"' 'text:1: council: "Other models"' 'text:1: attribution: "GPT-5"'; do
  check "standalone finds $found" has "$W/lint.out" "$found"
done
bash "$LINT" "$W/inputs/missing.md" 2> /dev/null; RC=$?
check "standalone: a missing file exits 2" equal "$RC" 2
printf 'Type II errors are rare. The team reviewed it.\n' | bash "$LINT" -; RC=$?
check "standalone: no false finding on ordinary text" equal "$RC" 0

# =====================================================================================
group "gemini seat"
gem() {   # gem [VAR=value...]: one gemini-only run; sets ST to its status and REQ to its requests
  new_case; E="$*"; mark
  council --artifact "$ART" --outdir "$OUT" --seats gemini
  ST="$(status_of b)"; REQ="$(requests)"
}
gem; check "answer" starts "$ST" "OK model=gemini-test-ok-001 effort=high time="
check "log has setup, model and request lines" has "$OUT/b.log" "request 1: finish STOP"
gem GEMINI_API_KEY=; check "no key" starts "$ST" "UNAVAILABLE: GEMINI_API_KEY is not set"
check "no key: no request" equal "$REQ" ""
gem GEMINI_API_KEY=wrong-key; check "wrong key" starts "$ST" "UNAVAILABLE: the Gemini API rejected the key in GEMINI_API_KEY"
check "the wrong key is not echoed" lacks "$OUT/b.status" "wrong-key"
gem COUNCIL_GEMINI_MODEL=gemini-test-quota; check "429" starts "$ST" "UNAVAILABLE: Gemini API usage limit reached for gemini-test-quota"
check "429 suggests a free-tier model" contains "$ST" "free tier"
gem COUNCIL_GEMINI_MODEL=gemini-test-credit; check "402" contains "$ST" "no prepaid credit"
gem COUNCIL_GEMINI_MODEL=gemini-test-denied; check "403" starts "$ST" "UNAVAILABLE: the Gemini API refused the key's project"
gem COUNCIL_GEMINI_MODEL=gemini-test-badrequest; check "another 4xx" starts "$ST" "UNAVAILABLE: the Gemini API refused the request"
gem COUNCIL_GEMINI_MODEL=gemini-test-down; check "5xx" starts "$ST" "FAILED: the Gemini API returned HTTP 503"
gem COUNCIL_GEMINI_MODEL=gemini-test-redirect; check "a redirect is not followed" starts "$ST" "FAILED: the Gemini API answered with a redirect"
check "only one request reached the server" equal "$(printf '%s\n' "$REQ" | grep -c .)" 1
gem COUNCIL_GEMINI_MODEL=gemini-test-continue; check "continuation: answer" starts "$ST" "OK model=gemini-test-ok-001"
check "continuation: second request carries the token" contains "$REQ" "token=hop-2"
check "continuation: two requests" equal "$(printf '%s\n' "$REQ" | grep -c .)" 2
gem COUNCIL_GEMINI_MODEL=gemini-test-thinking-limit; check "budget used up: retried" starts "$ST" "OK model=gemini-test-ok-001"
check "the retry doubles the budget" contains "$REQ" "max=131072"
gem COUNCIL_GEMINI_MODEL=gemini-test-always-empty; check "still no answer" starts "$ST" "FAILED: gemini-test-ok-001 returned no answer (finish reason MAX_TOKENS)"
gem COUNCIL_GEMINI_MODEL=gemini-test-truncated; check "cut-off answer is kept and marked" contains "$ST" "finish=MAX_TOKENS"
gem COUNCIL_GEMINI_MODEL=gemini-test-blocked; check "blocked prompt" starts "$ST" "FAILED: the Gemini API blocked the prompt (PROMPT_BLOCKED: SAFETY)"
gem COUNCIL_GEMINI_MODEL=gemini-test-wrong-lab; check "an answer from another lab's model is refused" starts "$ST" "FAILED: the API answered with model gpt-test-model, which is not a Gemini model"
check "and not saved" absent "$OUT/b.md"
gem COUNCIL_GEMINI_MODEL=gemini-test-missing COUNCIL_GEMINI_FALLBACK=gemini-test-ok
check "unknown model: the fallback answers" starts "$ST" "OK model=gemini-test-ok-001"
check "unknown model: tried first" contains "$REQ" "/v1beta/models/gemini-test-missing:generateContent"
gem COUNCIL_GEMINI_MODEL=gemini-test-missing COUNCIL_GEMINI_FALLBACK=
check "unknown model, no fallback" starts "$ST" "UNAVAILABLE: the Gemini API does not know gemini-test-missing"
gem COUNCIL_GEMINI_MODEL=gpt-test COUNCIL_GEMINI_FALLBACK=
check "a model name from another lab is never sent" starts "$ST" "UNAVAILABLE: no Gemini model to try"
check "and no request is made" equal "$REQ" ""
gem COUNCIL_GEMINI_EFFORT=low COUNCIL_GEMINI_MAX_TOKENS=1000; check "effort and budget are sent" contains "$REQ" "max=1000 think=LOW"
gem COUNCIL_GEMINI_EFFORT=default; check "effort default sends no thinking level" contains "$REQ" "think=-"
gem COUNCIL_GEMINI_EFFORT=bogus; check "a bad effort" starts "$ST" "UNAVAILABLE: COUNCIL_GEMINI_EFFORT must be one of"
gem COUNCIL_GEMINI_MAX_TOKENS=abc; check "a bad budget" starts "$ST" "UNAVAILABLE: COUNCIL_GEMINI_MAX_TOKENS must be a positive whole number"
gem COUNCIL_GEMINI_BASE_URL=http://example.com/v1beta; check "plain http to another host is refused" starts "$ST" "UNAVAILABLE: COUNCIL_GEMINI_BASE_URL must be an https URL"

new_case; MARK=0
cenv STUB_LOG_DIR="$LOGS" "$REAL_PY" -I "$SEAT" --list-models > "$C/stdout" 2> "$C/stderr"; RC=$?
check "--list-models exits 0" equal "$RC" 0
check "--list-models lists Gemini models" has_line "$C/stdout" "gemini-test-ok  (thinking)"
check "--list-models reads every page" has_line "$C/stdout" "gemini-test-page2"
check "--list-models skips models without generateContent" lacks "$C/stdout" "embedding"
check "--list-models skips other model families" lacks "$C/stdout" "gemma"
check "no request ever put the key in the URL" equal "$(grep -c '"key_in_url": true' "$GLOG")" 0

# =====================================================================================
group "council.sh through a symlink"
new_case; mkdir -p "$C/bin"; ln -s "$COUNCIL" "$C/bin/council"
cenv bash "$C/bin/council" --artifact "$ART" --outdir "$OUT" --seats gemini > "$C/stdout" 2> "$C/stderr"; RC=$?
check "a linked council.sh finds its helper scripts" equal "$RC" 0
check "and the gemini seat answers" starts "$(status_of b)" "OK model=gemini-test-ok-001"

finish_group
echo
echo "$PASS checks passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
