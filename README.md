# blind-council

[![tests](https://github.com/jorgeados/blind-council/actions/workflows/ci.yml/badge.svg)](https://github.com/jorgeados/blind-council/actions/workflows/ci.yml)

Blind review of agent output by models from three labs. Codex (OpenAI), Gemini (Google) and a fresh Claude
(Anthropic) each judge the same document without being told who wrote it or that other models review it too.
Each seat runs read-only, with your plugins and tool servers turned off. The agent that called them then
compares the answers claim by claim, checks the disputed claims itself and rules.

It runs as an agent skill in Claude Code, Codex and Cursor, and as a plain shell script.

## Demo

[examples/seeded-error/artifact.md](examples/seeded-error/artifact.md) is a made-up design note with three
planted errors: a wrong sum, a page count that follows from it, and the claim that POST requests are idempotent.

```bash
skills/blind-council/scripts/council.sh --artifact examples/seeded-error/artifact.md --outdir /tmp/review-demo
```

The result block from a real run (trimmed). The recording also set `COUNCIL_CODEX_MODEL=gpt-6-astra`:

```
===== COUNCIL RESULT =====
mode: review
outdir: <outdir>
  codex (OpenAI): OK model=gpt-6-astra effort=high time=16s
  gemini (Google): OK model=gemini-4-carbon effort=high time=81s
  claude (Anthropic): UNAVAILABLE: claude CLI is not signed in; run claude, then type /login (...)
files: codex a.*, gemini b.*, claude c.*
seated: 2 / 3 (codex, gemini)
```

Each seat that answered found all three planted errors and listed no false error. Part of the matrix and the
ruling:

| Claim or finding | Codex (OpenAI) | Gemini (Google) | Claude (Anthropic) | Agreement |
|---|---|---|---|---|
| Error: the daily total is 16,000, not 12,800 | supports | supports | not seated | **consensus**, two outside labs (OpenAI, Google) |
| Error: POST is not idempotent by definition | supports | supports | not seated | **consensus**, two outside labs (OpenAI, Google) |
| Missing: how a finished file is told apart from a partial one | supports | supports | not seated | **consensus**, two outside labs (OpenAI, Google) |
| Missing: which invoice states are exported, and what happens to late changes | silent | supports | not seated | **unique** (Google) |

Ruling: the three planted errors are overturned, each found by both seats and checked by hand; integer cents,
the shadow week and the 03:00 UTC check are upheld. Of the 15 rows, 10 reached consensus and 5 came from one
seat only.

This recording has two of the three seats. Claude wrote the note, so both seats that answered are outside
labs, and the missing seat is the one from the author's lab: the Claude CLI's sign-in had expired on the
recording machine. The full run, with the prompt, both answers and the whole matrix, is in
[examples/seeded-error/run/](examples/seeded-error/run/).

## Why blind review

Models favour their own text. LLM judges can recognise their own generations and rate them higher
([Panickssery, Bowman and Feng, 2024](https://arxiv.org/abs/2404.13076)). A reviewer from the author's lab is
therefore the weakest one, and a reviewer told that "the assistant" wrote the text may grade it as an
assistant's answer.

A long session talks itself into things, and a fresh context has not seen that reasoning. A prompt that asks
to "find the problems" produces problems whether or not they exist. So every seat gets the same neutral
prompt, which asks for a verdict and accepts "SOUND".

A model from another lab was trained on other data and tends to make other mistakes. When it reaches the same
conclusion alone, the agreement is evidence; when it disagrees, the disagreement shows where to look. Models
from different labs still converge on open-ended prompts ([Jiang et al., 2025](https://arxiv.org/abs/2510.22954)),
so agreement narrows the blind spots and does not remove them.

## How it works

1. **Blind.** The calling agent writes the work to a file with no author, no sign that other reviewers exist,
   and no request for a particular verdict. `lint_blinding.sh` checks that file before anything is sent and
   stops the run (exit code 3) on lab names, first person, words that reveal a council, and verdict pressure.
2. **Dispatch.** `council.sh` sends one identical prompt to every seat in parallel. Each seat starts in an empty
   folder with a neutral name, and the output files are named `a`, `b` and `c`.
3. **Fixed answer format.** Every seat answers with `VERDICT`, `CONFIDENCE`, `Errors`, `Missing`,
   `Disagreements`, `Would change` and `Strongest part`. "SOUND" with no errors is a valid answer.
4. **Matrix.** The calling agent builds one row per claim and one column per seat, and labels each row
   consensus, supported by one outside lab, contested or unique. The seat from the author's lab counts least.
5. **Ruling.** The calling agent checks contested claims itself, then states what was upheld, overturned and
   left unresolved, and what changed.

There are two modes. In `review` mode (the default) the seats judge the de-attributed answer. In `independent`
mode they see only the question, and the calling agent writes down its own conclusions before any seat runs,
so no seat's answer shapes the rows. With `--repo`, the codex and claude seats can also read the current git
repository, read-only. [SKILL.md](skills/blind-council/SKILL.md) holds the full method.

## Isolation by seat

| Seat | How it runs | Reads | Writes | Runs commands | Network | Turned off |
|---|---|---|---|---|---|---|
| `codex` | `codex exec -s read-only` in an empty folder, or the repository root with `--repo` | Any file your user can read | Nothing; the sandbox blocks writes | Yes, inside the read-only sandbox | Its connection to OpenAI. Live web search stays off unless your Codex config turns it on. Codex's default is cached web search (an index OpenAI keeps), so the seat can search it unless your config turns it off | Plugins, ChatGPT apps, every enabled MCP server (by name), image generation, hooks, the notify command, exec-policy rules, the skills list, the global AGENTS.md, non-core environment variables, session history |
| `gemini` | `gemini_seat.py`: one HTTPS request to the Gemini API | Only the prompt | Nothing | No; the request declares no tools | Google's API only; no redirects are followed | Every model tool (the request names none) |
| `claude` | `claude -p --tools ""`, or `--tools "Read,Grep,Glob"` with `--repo` | Nothing, or the repository with `--repo` | Nothing | No | Its connection to Anthropic | CLAUDE.md files, memory, skills, plugins, hooks, MCP servers, custom agents, settings files, slash commands, session history |

A seat that cannot be isolated reports `UNAVAILABLE` and does not run. The flags, and the probes behind each
claim, are in [references/setup.md](skills/blind-council/references/setup.md).

## Quick start

You need bash, python3 and perl, plus each seat you want: the Codex CLI signed in, the Claude Code CLI signed
in, and a `GEMINI_API_KEY` from Google AI Studio in your environment. `--seats` leaves out any seat you do not
have.

Clone the repository, then link (or copy) the skill folder where your agent looks for skills:

```bash
cd blind-council
ln -s "$PWD/skills/blind-council" ~/.claude/skills/blind-council   # Claude Code
ln -s "$PWD/skills/blind-council" ~/.codex/skills/blind-council    # Codex
ln -s "$PWD/skills/blind-council" ~/.cursor/skills/blind-council   # Cursor
```

Create the skills folder first if it does not exist (`mkdir -p ~/.claude/skills`). To use it as a command
without an agent, link the script onto your PATH; it finds its helper scripts through the link:

```bash
ln -s "$PWD/skills/blind-council/scripts/council.sh" ~/.local/bin/blind-council
blind-council --artifact examples/seeded-error/artifact.md --outdir /tmp/review-demo
```

In Claude Code, say "convene the council" or "blind review this". In Codex or Cursor, ask for the
blind-council skill; the agent runs `council.sh` as one long shell command and needs network access for it.

Run the offline tests with `tests/run.sh`. They use stub CLIs and a local stub of the Gemini API, so they make
no network call and need no sign-in.

## Results

No evaluation has been run. The example above is the only recorded result, and two seats on one document say
little. [eval/README.md](eval/README.md) specifies a seeded-error evaluation that would show whether the
council finds more real errors than its best single seat, and at what cost in false findings.

## Limits

- **Blinding is a checklist plus a word check.** Neither can hide writing style, and models can recognise their
  own lab's text. Weighing the author's-lab seat least reduces this problem and does not remove it.
- **The judge is usually from the author's lab.** In Claude Code, the agent that wrote the work also builds the
  matrix and rules on it. Checking contested claims by hand helps; the bias remains.
- **Agreement is evidence and decides nothing.** Models from different labs share many training sources and
  can be wrong together.
- **Cost and time.** A run makes up to three calls to large models at high effort, under your own plans and
  API billing. In the example the codex seat took 16 seconds and the gemini seat 81; long documents take minutes.
- **The codex seat can read any file your user can read.** Its sandbox blocks writes only. A prompt injection
  inside a reviewed document could pull a local secret into the request sent to OpenAI. Do not review
  untrusted text on a machine that holds secrets you would not send to OpenAI.
- **Neutral names hide less than they seem.** A codex seat that lists the disk or runs `ps` can still find the
  output folder or the other seats' processes. The names keep what it finds uninformative.
- **With `--repo`, the gemini seat sees only the prompt.** Paste the code the claims depend on into the
  document, so that all three seats share that evidence.
- **The real seats have run on macOS only,** with codex-cli 0.164.0. The gemini seat's automated tests use a
  local stub server; against Google's API it has answered once, in the example above. The claude seat has not
  answered in a run of this version: its isolation was probed in October 2026 on claude 2.1.284, its flags
  were checked against claude 2.1.330, and the recording machine's sign-in had expired. CI runs shellcheck and
  the offline tests on Ubuntu and macOS. On Windows, only WSL (Windows Subsystem for Linux) can work, and it
  is untested.
- **Each seat runs under your own account** and that provider's terms.
- **CLIs change.** After an upgrade, rerun the isolation checks in setup.md.

## Prior art

- [karpathy/llm-council](https://github.com/karpathy/llm-council): a local web app that sends a question to
  several models through OpenRouter, has each model rank the others' anonymised answers, and has a chairman
  model write the final answer.
- [blueman82/ai-counsel](https://github.com/blueman82/ai-counsel): an MCP server in which models debate over
  several rounds toward a consensus.
- [yogirk/agent-council](https://github.com/yogirk/agent-council): a skill that convenes Claude Code, Codex
  and the Gemini CLI for staged discussion, peer review and synthesis.
- [DantesPeak85/the-council](https://github.com/DantesPeak85/the-council): an advisory board for Claude Code
  that gets second opinions from Codex and Gemini.
- [mylukin/agent-council](https://github.com/mylukin/agent-council): a CLI that asks Claude, Codex and Gemini
  for a consensus decision.
- [AltimateAI/claude-consensus](https://github.com/AltimateAI/claude-consensus): a Claude Code plugin for
  multi-model code review and plan review.
- [Perplexity's Model Council](https://www.perplexity.ai/hub/blog/introducing-model-council) (February 2026):
  sends a question to three models and has a separate model combine their answers.

What this repository adds: blinding of the environment as well as the text (neutral folder and file names, no
council words in the prompt, a word check before sending), per-seat isolation that refuses to run a seat it
cannot fence off, a claim-level matrix that weighs the author's lab least, and conclusions written down before
dispatch in independent mode.

## How it was built

The author designed it, directed each change and decided what to keep. Claude Code wrote most of the code and
documentation. The isolation claims rest on dated probes, recorded in setup.md. [CHANGELOG.md](CHANGELOG.md)
gives the history.

## Related

[agent-skills](https://github.com/jorgeados/agent-skills) holds ten more skills by the same author. Two of
them call this council: product-loop (an outside read of the demand case, a design bake-off with blind
judges, and a fallback plan review) and idea-tournament (an optional cross-check of the top three ideas).

## License

MIT. See [LICENSE](LICENSE).
