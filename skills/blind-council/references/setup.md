# Council setup, models, and troubleshooting

| Tool | Version | What was checked |
|---|---|---|
| `codex-cli` | 0.164.0 | Isolation probes (October 2026); every flag below in `--help` (December 2026) |
| `claude` | 2.1.284, 2.1.330 | Isolation probes on 2.1.284 (October 2026); every flag below in `--help` on 2.1.330 (December 2026) |
| Gemini API | `v1beta` generateContent | Request and response shape from Google's API reference (December 2026); one real run with `gemini-4-carbon` (December 2026, the recorded example); the automated tests use a local stub server |

The Codex feature names appear in `codex features list`, and the Codex `-c` keys pass `codex exec --strict-config`.

## Seats

| Seat | CLI and lab | Default model | Effort | Can it change anything? |
|---|---|---|---|---|
| `codex` | `codex exec`, OpenAI | No `-m` is passed, so Codex uses the `model` line in `~/.codex/config.toml`: your configured model | `high` | No. The `-s read-only` sandbox blocks writes by its shell and patch tools. The script turns off the plugins, ChatGPT apps, MCP servers, image generation, hooks, notify command and exec-policy rules that would run outside that sandbox. Its shell sees only the core environment variables. It can still read files outside its folder |
| `gemini` | Gemini API (`gemini_seat.py`), Google | `gemini-4-carbon`, then `gemini-3.8-flash` if the API does not know the first | `high` thinking level | No. The request declares no tools, so the model cannot read files, run commands or fetch pages. With `--repo` it judges the prompt only |
| `claude` | `claude -p`, Anthropic | The `opus` alias | `high` | No. It has no tools, or only Read, Grep and Glob with `--repo` |

Model names change often. The defaults in this file were current in December 2026, and every one of them can be overridden (see Environment overrides). `python3 scripts/gemini_seat.py --list-models` lists the Gemini models your key can call.

Each seat's status line reports the model that actually answered. Codex and Claude print it in their own output, and the script reads it from there. The Gemini API returns it as `modelVersion`, and the gemini seat refuses an answer from a model whose name does not start with `gemini-`.

## Environment overrides

| Variable | Default | Meaning |
|---|---|---|
| `COUNCIL_CODEX_MODEL` | unset | Passes `-m <model>`. If Codex rejects the name, the seat retries once with the config model, so a stale name cannot break the seat. |
| `COUNCIL_CODEX_EFFORT` | `high` | Passed as `-c model_reasoning_effort="<level>"`. The accepted levels depend on the model. The value `config` keeps the config's own level, which may be slow: one call can take minutes. |
| `GEMINI_API_KEY` | unset | Your key from Google AI Studio. Without it the gemini seat reports `UNAVAILABLE` and makes no call. |
| `COUNCIL_GEMINI_MODEL` | `gemini-4-carbon` | The first model tried. Gemini 4 Carbon has no free tier; on a key without billing, use a model that has one, such as `gemini-3.8-flash`. `gemini_seat.py --list-models` lists the models your key can call. |
| `COUNCIL_GEMINI_FALLBACK` | `gemini-3.8-flash` | Tried only when the API does not know the first model (HTTP 404). Set it to an empty value to turn the fallback off. |
| `COUNCIL_GEMINI_EFFORT` | `high` | The thinking level: `minimal`, `low`, `medium`, `high` or `xhigh` (the levels a model accepts vary), or `default` to send none. |
| `COUNCIL_GEMINI_MAX_TOKENS` | `65536` | The output budget for thinking and answer together. |
| `COUNCIL_GEMINI_BASE_URL` | Google's `v1beta` root | For tests and proxies. It must be `https`, or `http` to a loopback address. |
| `COUNCIL_CLAUDE_MODEL` | `opus` | An alias (`opus`, `sonnet`) or a full model name. |
| `COUNCIL_CLAUDE_EFFORT` | `high` | `low`, `medium`, `high`, `xhigh` or `max`. |
| `COUNCIL_TIMEOUT` | `600` | Seconds allowed for each seat. |

```bash
COUNCIL_CODEX_EFFORT=xhigh COUNCIL_TIMEOUT=1200 ~/.claude/skills/blind-council/scripts/council.sh --artifact a.md
```

## Why these flags

**Codex.** `codex exec -s read-only --skip-git-repo-check --ephemeral --ignore-rules --disable plugins --disable apps --disable image_generation --disable hooks -c skills.include_instructions=false -c 'notify=[]' -c 'shell_environment_policy.inherit="core"' -c mcp_servers.<name>.enabled=false … -C <seat dir> -o a.md [-m <model>] -c model_reasoning_effort="high" - < prompt.txt`

- No `-m` by default. The config model is the one you chose, and a pinned name goes stale when the provider retires the model.
- `-s read-only`: a seat reviews and never edits. Never widen this. The sandbox governs only codex's shell and file-patch tools, and it limits writes only: the seat can still read files outside its folder.
- `--disable plugins`, `--disable apps`, `--disable image_generation`, `--disable hooks`: these run outside the sandbox. Plugins can bring skills and MCP servers, and ChatGPT apps can bring hundreds of tools, some of which send email, buy things or push commits. In a probe in October 2026, a seat under the older flags listed 386 tools; with these flags it listed 23 built-in tools and no MCP or app tool. If a later Codex drops one of these feature names, the seat stops with `Unknown feature flag`, and the status line shows it.
- `-c mcp_servers.<name>.enabled=false`, once for each MCP server that `codex mcp list --json` reports as enabled. The script reads the names at every run; without a working python3 it reads the `[mcp_servers.<name>]` headers of `config.toml` instead. `-c 'mcp_servers={}'` does not work: in a test it left two servers listed in config.toml loaded. A server whose name a `-c` path cannot express makes the seat `UNAVAILABLE` rather than leave that server on. `a.log`, the codex seat's log, starts with a `setup:` line that names the servers turned off.
- `-c skills.include_instructions=false`: if Codex can see this skill, for example through a skills folder shared with another agent, the seat's instructions would otherwise list every installed skill, this council's own description included. In a probe under the old flags the seat quoted that description; with this key it reports no skills list.
- A temporary `CODEX_HOME`: Codex adds the `AGENTS.md` (or `AGENTS.override.md`) of its home folder to every session. In a probe in December 2026 on codex-cli 0.164.0, the seat quoted the user's own file, and neither `-c project_doc_max_bytes=0` nor `--ignore-user-config` kept it out. With the temporary home, three probes out of three reported no such file; without it, three out of three did. So when the home holds such a file, the seat gets a temporary home with a link to every other entry, and the folder is removed after the run. Codex writes a refreshed sign-in through the link; if a version replaces the link with a file, the script moves that file back. A sign-in kept in the system keyring belongs to the path of the real home, so without an `auth.json` (or `CODEX_API_KEY`) the seat keeps the real home, and its status line ends with `(read the global AGENTS.md)`.
- `-c 'notify=[]'`: a `notify` line in `config.toml` starts a command after every turn. The seat runs no such command.
- `--ignore-rules`: Codex runs a command outside the sandbox when an exec-policy rule allows it. Rules come from `~/.codex/rules` and from a trusted project's `.rules` files, and every "don't ask again" approval in interactive Codex adds one. This flag keeps all of them away from the seat.
- `-c 'shell_environment_policy.inherit="core"'`: the sandbox hides no environment variable. In a probe in October 2026 without this key, the seat's shell saw 96 variables, among them a test `PROBE_CANARY_TOKEN`, `CLAUDECODE` and `CLAUDE_CODE_ENTRYPOINT`. With it, the shell kept 28, PATH and HOME among them, and none of those three. So no API key or token from the calling session reaches the seat, and no variable tells it that Claude started it.
- `--ephemeral` keeps council runs out of the Codex session history, so they do not show up in a later `codex resume`.
- `--skip-git-repo-check` lets the seat run outside a repository.
- `-C` sets the working root: the repository with `--repo`, otherwise an empty directory.
- `-o` writes only the final answer to `a.md`. The live progress goes to `a.log`. The prompt arrives on stdin (`-`), so no shell quoting can change it.

To check the codex seat's isolation, run `council.sh --mode independent --seats codex --question "Do your instructions list any skills, or mention a blind-council skill? Answer yes or no." --lint-allow council` and expect no. `--lint-allow council` lets the question name the skill, which the blinding check would otherwise refuse. `codex mcp list --json --disable plugins --disable apps` shows which servers the script will turn off.

**Gemini.** `python3 -I gemini_seat.py --prompt-file prompt.txt --out b.md --status-file b.status --timeout <COUNCIL_TIMEOUT minus 15>`, run from the empty seat folder. The script sends `POST https://generativelanguage.googleapis.com/v1beta/models/<model>:generateContent`.

- **Key in a header.** The key travels in the `x-goog-api-key` header, never in the URL. The seat follows no redirect, so the header cannot reach another host. Any message the seat writes has the key masked.
- **Prompt in the body.** The prompt is read from `prompt.txt` and sent in the request body. It never appears on a command line, where other users of the machine could see it in `ps` and where Linux caps one argument at 128 KiB.
- **No tools.** The request names no tools, so the model can only read the prompt and answer.
- **Thinking.** `generationConfig.thinkingConfig.thinkingLevel` is set from `COUNCIL_GEMINI_EFFORT`, and `generationConfig.maxOutputTokens` from `COUNCIL_GEMINI_MAX_TOKENS`.
- **Long thinking.** When a request stops at the per-request output limit, the API returns finish reason `CONTINUATION` and a `continuationToken`. The seat repeats the request with that token, up to 8 requests. If thinking uses the whole budget before any answer, the seat retries once with twice the budget.
- **Errors** map by HTTP code and the error's fields, never by searching the message text:

  | The API returns | Seat status |
  |---|---|
  | 401, or 400 with reason `API_KEY_INVALID` | `UNAVAILABLE`: the key was rejected |
  | 402 | `UNAVAILABLE`: no prepaid credit left |
  | 403 | `UNAVAILABLE`: the key's project was refused |
  | 404 | tries the fallback model; with none left, `UNAVAILABLE` |
  | 429 | `UNAVAILABLE`: usage limit |
  | another 4xx | `UNAVAILABLE`, with the API's message |
  | 5xx, a network error or a timeout | `FAILED` |
  | a blocked prompt, or no answer after the retry | `FAILED` |
  | an answer from a model whose name does not start with `gemini-` | `FAILED`, and the answer is discarded |

**Claude.** `claude -p --model opus --effort high --tools "" --safe-mode --restricted --setting-sources "" --strict-mcp-config --disable-slash-commands --permission-mode dontAsk --no-session-persistence --output-format stream-json --verbose --include-partial-messages < prompt.txt`

| Flag | What it does for the seat |
|---|---|
| `--tools ""` | The seat has no tools. With `--repo` it is `--tools "Read,Grep,Glob"`. Edit, Write, Bash, web, Agent and Skill tools never exist. |
| `--safe-mode` | Skips CLAUDE.md files, auto-memory, skills, installed plugins, hooks, MCP servers and custom agents. In testing, a seat started without this flag saw the user's CLAUDE.md and memory. With the flag it saw neither. |
| `--setting-sources ""` | Loads no settings file (user, project or local). |
| `--restricted` | Keeps the file tools inside the working directory. In a probe, a Read outside it was denied. |
| `--strict-mcp-config` | Loads only the MCP servers named on the command line, which is none. |
| `--disable-slash-commands` | Turns off all skills, so the seat cannot start this council or any other skill. |
| `--permission-mode dontAsk` | Denies anything not already allowed, and never prompts. |
| `--no-session-persistence` | Saves nothing, so the run never shows up in `claude --resume`. |
| `env -u CLAUDE_EFFORT -u CLAUDE_CODE_EFFORT_LEVEL` | A Claude desktop session exports its own effort level. Dropping these variables lets `--effort` decide. |
| `stream-json` with partial messages | A small python3 filter writes the answer into `c.log` as it arrives and into `c.md` at the end. Without a working python3, the seat uses `--output-format text`, and the answer arrives in one piece at the end. |

The seat signs in the way `claude` normally does: your keychain login, or `ANTHROPIC_API_KEY`. Because settings files are skipped, an `apiKeyHelper` in `settings.json` is not used. Do not swap in `--bare`. It reads only `ANTHROPIC_API_KEY` or an `apiKeyHelper` given with `--settings`, never your keychain login, and it still lets skills run through `/skill-name`. The first lines of `c.log` show the resolved model and the tool list (`tools: none`). Check them when isolation matters.

Every python3 call in the script uses `-I` (isolated mode), so a `json.py` in the folder the script runs from, such as a repository under review, never loads in place of Python's own `json` module.

## Blinding check

Before it writes or sends anything, `council.sh` runs `lint_blinding.sh` on `--artifact` and on `--question` (a file, or the text itself). The check looks for four kinds of words:

| Category | Examples it flags | Why |
|---|---|---|
| `attribution` | Claude, Anthropic, OpenAI, ChatGPT, Codex, Gemini, GPT-5, "as an AI", "the assistant" | They name the author's lab or say a model wrote the text |
| `first-person` | I, me, my, mine, myself | "I scored these" points to a single author, often the assistant. It does not flag we or our, which documents written by teams use |
| `council` | council, second opinion, other models, other reviewers, blind review, cross-lab | They tell a seat that other models will judge the same text |
| `pressure` | find the problems, poke holes, tear it apart, be harsh, devil's advocate, what's wrong with | They ask for faults, so a seat produces faults |

Each finding prints as `file:line: category: "text"`, the run stops before any seat starts, and the exit code is 3. `--lint-allow <list>` accepts words on purpose: an entry that names a category turns that category off, and any other entry accepts that word or phrase in any case. `--no-lint` skips the check. The check matches whole words, including inside code blocks, so a review of code that imports `anthropic` needs `--lint-allow anthropic`.

Run it alone with `lint_blinding.sh [--allow <list>] <file>...`, or `-` for text on stdin. It exits 0 with no finding, 1 with findings and 2 for a usage error. It is a word list, so it cannot see style: a seat can still recognise its own lab's writing (see the README's Limits).

## Seat directory and blinding

Each CLI shows its model the path of its working directory. So the path must not hint at an author or a council.

- **Without `--repo`**, every seat runs in a new empty folder, `review`, inside a private parent folder, `tmp.XXXXXX`, under `$TMPDIR`. The parent holds nothing else, so a seat that lists the folder above its own finds no council files there. The script removes both folders afterwards. If the `$TMPDIR` path contains `claude`, `codex`, `gemini`, `council`, `anthropic` or `openai`, the script uses `/tmp` instead. Without `--outdir`, the script writes to a new folder named `out.XXXXXX` under `$TMPDIR`; the name says nothing about a council.
- **With `--repo`**, codex and claude run from the root of the git repository the script starts in (`git rev-parse --show-toplevel`). The gemini seat reads no file and still starts in the empty folder; its status says `OK (prompt only)`. The shared prompt names the repository's path. Outside a git repository the script refuses `--repo`, so a home or Documents folder is never handed to the seats. `--outdir` must be outside the repository, or the claude seat could read the other seats' live logs. The script refuses an outdir inside it, and compares the paths in lower case because macOS matches paths in any case. This refusal protects only the claude seat: the codex seat's sandbox can read files outside its folder, so it could read the logs in any outdir it found. The `--artifact` file and a `--question` file must be outside the repository too, so that no seat finds them, or the conclusions written beside them; the script refuses them inside it with the same check.
- **`@` in a `--repo` prompt.** The script writes a backslash before every `@` in `prompt.txt`, and adds one line telling the seats to read `\@` as `@`. All seats still get the same bytes. Reason: `claude -p` attaches a repository file named by `@<path>`. So text such as `@dataclass`, `@param`, a scoped npm package or an e-mail address would add unrelated files to its input without notice, and an attached `AGENTS.md` can name the author. claude leaves `\@` alone, and codex attaches nothing either way. In a test in October 2026, a real claude seat asked about `@src/my-widget-config.ts` quoted that file without the escape and found no attached file with it. Without `--repo` nothing is attached: claude has no tools.

The opening banner prints `seat root:`, the folder codex and claude run in. Check it after any `--repo` run.

## Timeouts, parallel seats, and stopping

- The seats run at the same time, so the wall-clock time is the slowest seat. On a five-line test artifact in October 2026, codex took 13 s at `low` effort and claude took 14 s at `high`.
- `COUNCIL_TIMEOUT` caps each seat. A small perl watchdog runs each CLI in its own process group. At the limit it sends TERM to the whole group and to every descendant of the CLI, then KILL 5 s later. The status says `FAILED: timed out`. The group matters because the codex npm wrapper passes only INT, TERM and HUP on to its native binary. In a test, killing only the wrapper left the native codex running. The descendants matter because codex runs each shell command in a process group of its own. In a test in October 2026, a seat told to run `sleep 153` timed out: under a group-only kill the `sleep` kept running, and with the descendants signalled nothing was left.
- Ctrl-C stops every seat. The script then reports each seat, so a seat that finished first keeps its answer. TERM or HUP sent to the script alone stops every seat as well, then exits with 143 or 129 and no report. After a KILL of the script, each seat still stops at `COUNCIL_TIMEOUT`.
- How to start the script from Claude Code (background or foreground, and the 600000 ms cap) is in SKILL.md step 2.

## Output layout

```
$OUTDIR/
  .review-output  marker: this folder holds the script's output, so a rerun may overwrite it
  prompt.txt      the exact shared prompt, identical for every seat (check blinding here)
  a.md            the codex seat's answer (only when the seat answered)
  a.status        one line: OK model=… effort=… time=…s | UNAVAILABLE: <why and the fix> | FAILED: <why>
  a.log           the live output: a "setup:" line, the CLI header, progress, errors and the answer
  b.md, b.status, b.log   the gemini seat (the log starts with "setup:" and "model:" lines, then one line per request)
  c.md, c.status, c.log   the claude seat (the log starts with "model:" and "tools:" lines)
```

- Read `prompt.txt` after any run where blinding matters. It is the record of what the seats actually saw.
- The script refuses an outdir that already holds a file it would overwrite, unless the marker is there. On every run, marker or not, it also refuses an outdir that holds a name that differs from one of its files only in case. macOS matches file names in any case, so `a.md` would otherwise overwrite a file named `A.md`.
- The exit code is 0 when at least one seat answered, 1 when none did, 2 for a usage error, and 3 when the blinding check stopped the run before any seat started.

## Watching the seats

Do this only when the user wants to watch; the council never depends on it. Each seat streams its output live into `<outdir>/<letter>.log` (`a` codex, `b` gemini, `c` claude). To watch one seat, run `tail -F "<outdir>/a.log"`; the script prints this line for each seat when it starts. `-F` waits for a log that does not exist yet, and it follows a log that a rerun recreates. Give the user the `tail -F` lines the script printed.

## Adding a seat

Any CLI with a one-shot, non-interactive mode can become a seat. In `council.sh`, copy the closest `run_<seat>` function (`run_claude` for a CLI with a JSON event stream) and swap the command. Add the seat name to `ALL_SEATS` and give it the next free letter in `file_of`; the `--seats` default, the unknown-seat message, the overwrite check and the report's seat count all follow from it. Add its lab to `lab_of`, and add the name to the `--seats` line of the usage text. In `SKILL.md`, add the seat to the seat table and a column to the synthesis matrix. Prefer a different lab. A second seat from a lab already seated adds cost, and its mistakes tend to match the first seat's, so it adds little independent evidence.
