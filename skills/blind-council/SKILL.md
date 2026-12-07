---
name: blind-council
description: Convene a blind council of models from three labs, OpenAI through the Codex CLI, Google through the Gemini API with the user's own key, and Anthropic through a fresh headless Claude CLI, on the current answer or question. Use when the user says "blind council", "model council", "convene the council", "ask the council", "get a second opinion", "what do Codex and Gemini think", "what do Codex, Gemini and Claude think", "blind review this", "cross-check this with other models", or before committing to a high-stakes claim, plan, or architecture decision.
---

# Blind Council

Hand the work to frontier models from different labs, each through its own command-line tool, blind, and let them judge it without knowing who wrote it. Then compare what came back, and adjudicate.

| Seat | CLI | Lab | What it adds |
|---|---|---|---|
| `codex` | `codex exec` | OpenAI | A different lab: different training data, different blind spots |
| `gemini` | Gemini API, through `scripts/gemini_seat.py` | Google | A second different lab. Needs `GEMINI_API_KEY`. The request declares no tools, so the seat reads no file: with `--repo` it judges the prompt only |
| `claude` | `claude -p`, headless | Anthropic | A fresh context. It never saw this conversation, so it does not share the session's anchoring. It shares Claude's training, so it does not decorrelate Claude's own blind spots |

**Hosts.** This file also loads in Codex and Cursor when the skill folder is installed in their skills folders. The *host* is the agent running this skill. In Claude Code, start the script as step 2 says. In Codex or Cursor, run `council.sh` as one long-running shell command with network access. The *author's lab* is the lab of the model that wrote the work under review, whatever the host: after an OpenAI model wrote the work, the codex seat is the same-lab seat and the claude seat is an outside lab.

The value is **decorrelated error**, not extra opinions. Two instances of the same model in the same context share the same blind spots, the same training-data gaps, and the same stylistic reflexes — asking twice tells you much less. A different lab's model fails differently, so where it *independently* lands on the same conclusion, that conclusion is better supported; where it diverges, you have found a real seam rather than a mood swing. The fresh Claude fails differently only from *this conversation*: it catches what the session talked itself into, not what Claude gets wrong everywhere.

That only holds if the council is **blind**. The moment a seat knows it is reviewing an AI's answer, or that a council exists, or which verdict is wanted, it starts performing the role instead of doing the work — and its error becomes correlated with yours after all. Blinding is not politeness. It is the entire mechanism.

## The two modes

Pick deliberately; they answer different questions.

| Mode | Council sees | Answers |
|---|---|---|
| **`review`** (default) | The de-attributed answer | "Is this right?" |
| **`independent`** | Only the original question — never your answer | "What's the right answer?" |

`review` is cheaper and catches errors. `independent` is strictly stronger evidence: when a model that never saw your answer reaches it anyway, that is convergence. When it reaches something else entirely, your framing may have been the problem — a failure `review` mode structurally cannot detect, because your framing is baked into what you handed over.

Use `independent` when the *shape* of the answer is what's in question (strategy, architecture, scoring, prioritization). Use `review` when the answer's shape is settled and you want it checked for errors.

## Running it

```bash
~/.claude/skills/blind-council/scripts/council.sh --artifact <file> [--question <text|file>] [--seats codex,gemini,claude] [--repo] [--outdir <dir>]
~/.claude/skills/blind-council/scripts/council.sh --mode independent --question <text|file> [--seats codex,gemini,claude] [--repo] [--outdir <dir>]
```

1. **Prepare the input** (see Preparing the artifact) and write it to a file. In `review` mode that is the artifact; `--question` is optional and shows the seats the question the artifact answers. In `independent` mode the seats see only `--question`, and the script refuses `--artifact`: put everything they must weigh into the question (a brief, the options to choose among), and leave out your own answer, ranking or scores. Then pin down your own answer before any seat runs: write its main conclusions, one per line, to a file beside the question file. If you have not answered yet, answer now. These lines become the matrix rows, so no seat's answer can shape them. Keep every file you write here next to the outdir of step 2, under neutral names such as `question.md` and `notes.md`. With `--repo` that place must be outside the repository: a seat that reads the repository would find the files there, and the script refuses an input file inside it.
   With `--repo`, list the secret-shaped files on disk in the repository: `find <repo> -name .git -prune -o \( -name '.env*' -o -name '*.pem' -o -name '*.key' -o -iname '*secret*' -o -iname '*credential*' \) -print`. If any exist, name them to the user and wait for a yes. Without a yes, drop `--repo` and paste the code the claims depend on into the artifact.
   If you convene the council on your own initiative, when neither the user nor a skill the user started asked for it, first tell the user in one line what will go to OpenAI, Google and a fresh Claude (with `--repo`, the whole repository), and wait for a yes. The step is done when the input file is blinded and redacted, your conclusions are on file (`independent` mode), and with `--repo` both files sit outside the repository and no secret-shaped file is exposed without the user's yes.
2. **Start the script** with an explicit `--outdir`: a new folder in the session scratchpad, or in the calling pipeline's run folder, outside the repository. When the user names only some models ("what do Codex and Gemini think"), pass exactly those seats with `--seats`. With `--repo`, `cd` into the repository in the same command. In a main Claude Code session, use the Bash tool's `run_in_background: true`: a slow seat can outlast a foreground call's 600000 ms cap. In a subagent or a Workflow step, a background task is stopped when you return your answer. There, run the script in the foreground with `COUNCIL_TIMEOUT=540` and a 600000 ms Bash timeout, or keep your turn open until the task's exit notice arrives (for example with the Monitor tool). The script prints a `tail -F` line for each seat, then runs every seat in parallel and read-only. If the user wants to watch the seats live, follow **Watching the seats** in [references/setup.md](references/setup.md) once the script has started; the council never depends on it.
3. **Read the `COUNCIL RESULT` block** when the run ends. It has one line per seat, `<seat> (<lab>): <status>`, then a `files:` line, then `seated: N / 3`. The outdir names each seat's files with one letter, so that a seat that finds the folder does not learn which other models run: `a` is codex, `b` is gemini and `c` is claude. A seat that ran saves the same status, beginning `OK`, `UNAVAILABLE` or `FAILED`, in `<outdir>/<letter>.status` (for example `a.status`); scripts should read that file. A seat left out of `--seats` shows `SKIPPED` and has no file. Read `<outdir>/<letter>.md` for every `OK` seat. If `seated` is 0, stop: show the user each status line with its fix, and do not synthesize. `UNAVAILABLE` is a setup problem only the user can fix: relay the fix and do not retry. `FAILED` is a broken or timed-out call: report it, and offer one rerun of that seat alone (`--seats <seat>`, a new outdir). The step is done when you hold every seated answer and can name each missing seat and why it is missing.
4. **Synthesize** (see Synthesis). The step is done when every claim and finding has a row and every seat, seated or not, has a column.
5. **Judge** (see Judging). The step is done when Upheld, Overturned, Unresolved and Net change are each stated.

A missing seat never fails the run, but a run where no seat answered exits 1, and a run the blinding check stopped exits 3 before any seat starts. A rejected `COUNCIL_CODEX_MODEL` override falls back to the Codex config model by itself, and a Gemini model the API does not know falls back to `COUNCIL_GEMINI_FALLBACK`. `--seats` picks a subset; `--seats codex,claude` skips the gemini seat when no key is set. `--repo` lets the codex and claude seats read the repository, read-only, and refuses to run outside a git repository. The gemini seat never reads files: its status then says `OK (prompt only)`, so paste the code the claims depend on into the artifact, and all three seats share that evidence. With `--repo` the prompt also puts a backslash before every `@`, so claude attaches no repository file that the text happens to name; a seat that quotes `\@` is quoting that escape. Models, flags, env overrides and troubleshooting: **[references/setup.md](references/setup.md)**.

### Preparing the artifact

Before dispatch, write the artifact to a file and **blind it**. Every seat, the claude seat included, receives the same `prompt.txt`.

1. **Strip attribution.** No "Claude", no "Anthropic", no "the assistant". Convert first person to neutral third: "I scored these" → "These were scored". The council reviews *a document*, not a chatbot's homework.
2. **Strip the tell that a council exists.** Never mention other models, other seats, second opinions, or that verdicts will be compared. A seat that knows it is one of several starts hedging toward a middle it imagines the others occupy.
3. **Strip verdict pressure.** Never write "find the problems with this" or "poke holes". That guarantees findings, including invented ones. Ask for a judgment, and say plainly that "this is sound" is an acceptable answer.
4. **Keep every substantive caveat.** A stated limitation ("scored from descriptions, not full bodies") is part of the claim and must survive — removing it invites the council to "discover" a limitation the author already declared.
5. **Redact secrets.** Remove credentials, keys, customer data and anything under NDA. Note what you removed; the report says so.

The script checks the artifact and the question before it sends anything (`scripts/lint_blinding.sh`). If it finds a lab or model name, first person (I, me, my), a word that reveals other reviewers (council, second opinion, other models) or verdict pressure (find the problems, poke holes), it sends nothing, lists each finding as `file:line: category: "text"` and exits with code 3. Reword the text. When a word must stay, for example "Claude" in a review of a Claude integration, pass `--lint-allow Claude`; a category name (`attribution`, `first-person`, `council`, `pressure`) accepts the whole category, and `--no-lint` skips the check. The check sees words only. It cannot see writing style.

Rule of thumb: strip anything that signals *who* wrote it or *what answer is wanted*; keep everything that carries *what is being claimed*. Blind a `--question` the same way. `--repo` trades some blinding for grounding: a repository can name its author itself, for example in a CLAUDE.md file or in Co-Authored-By lines in the git log.

### The response contract

In `review` mode every seat gets this contract, so synthesis is mechanical rather than interpretive. In `independent` mode the prompt asks only for a direct, reasoned answer.

```
VERDICT: SOUND | SOUND_WITH_GAPS | FLAWED
CONFIDENCE: high | medium | low

## Errors
Specific and falsifiable — quote the claim, state why it's wrong. "None" is a valid answer.

## Missing
What a careful reviewer would expect and didn't find.

## Disagreements
Where you'd reach a different conclusion, and the reasoning.

## Would change
The smallest set of edits that would make this correct.

## Strongest part
What holds up. (Forces engagement with the whole, not just fault-finding.)
```

`## Strongest part` is load-bearing. A reviewer asked only for faults produces only faults; requiring it to name what works forces it to actually read the argument, and makes a genuine "this is sound" verdict legible instead of looking like a non-answer.

## Synthesis

Do **not** summarize each seat in turn — that produces one blurb per seat and no insight, and it hides the only thing that matters: where independent processes agreed.

Build a claim-level matrix: one row per claim or finding, one column per seat. A seat's *answer* is its `<letter>.md`; its *verdict line* is the `VERDICT:` line at the top of a review-mode answer. Each cell is `supports`, `disputes`, `—` (the seat answered but did not address the row) or `not seated` (the seat gave no answer in this run, so every cell in its column says so).

- In `review` mode, a seat supports a row only when its answer addresses that claim: it names it under `## Strongest part` or endorses it elsewhere. A seat that raises an error or a missing item supports that finding's row. A seat disputes a claim it lists under `## Errors` or `## Disagreements`. The verdict line alone supports no row: a `SOUND` answer that never mentions a claim gets `—`.
- In `independent` mode, the rows are the conclusions you wrote down in step 1, which no seat saw, plus any conclusion a seat reached that you did not. A seat supports a row when its answer reaches the same conclusion on its own, and disputes it when it reaches a different one.

An **outside lab** is any lab other than the author's lab. When a person wrote the work, every seat is outside. This example assumes Claude wrote the work, so Anthropic is the author's lab:

| Claim | Codex (OpenAI) | Gemini (Google) | Claude (Anthropic) | Agreement |
|---|---|---|---|---|
| The cache cuts p95 latency by half | supports | supports | supports | **consensus**, two outside labs (OpenAI, Google) |
| Claim 3 (O(n log n)) is wrong | supports | — | supports | **supported by one outside lab** (OpenAI); self-check agrees |
| Retries are safe because the endpoint is idempotent | disputes: cites the POST handler | supports | supports | **contested**, 2 to 1 |
| Missing: no rollback plan | — | supports | — | **unique** (Google) |

What counts as agreement:

- **Consensus**: seats from two or more outside labs take the same side, and no seat takes the other side. This is the strongest signal available here; treat the claim as likely correct. Name the labs. When only one outside-lab seat answered, consensus is not possible: the best available is "supported by one outside lab".
- **Supported by one outside lab**: one outside-lab seat and the author's-lab seat take the same side, and no seat takes the other side. Write "self-check agrees". This is one outside opinion plus a same-lab check, not a consensus.
- **Contested**: at least one seat on each side. This is where your judgment is actually required; the split itself is the finding. A 2-to-1 majority is worth noting, never a ruling: check the claim yourself.
- **Unique**: exactly one seat takes a side, and the others are silent. Weakest signal, and the one most likely to be a hallucination or a hobby-horse — but also where genuinely novel insight shows up. Judge on the argument, never on the fact that only one raised it.

**Weigh least the seat from the author's lab.** When Claude wrote the work, which is the usual case in Claude Code, the claude seat's agreement is the weakest evidence in the matrix: models recognise and favour their own output ([Panickssery, Bowman & Feng, 2024](https://arxiv.org/abs/2404.13076), measured on GPT-4 and Llama 2), and Anthropic's Claude Code team reports the same habit in Claude ([claude.dev](https://claude.dev/blog/a-harness-for-every-task-dynamic-workflows-in-claude-code/)). Self-preference does not explain its dissent, so check that claim first: either the session talked itself into the claim, or the artifact leaves out context the session had. When the work came from elsewhere (the user, a web page), the claude seat is a full outside seat. The same rule holds for every seat: after an OpenAI model wrote the work, weigh the codex seat least.

**Full agreement is weaker than it looks.** Models from different labs also converge: on open-ended prompts, models from different companies gave strikingly similar answers ([Artificial Hivemind, Jiang et al., NeurIPS 2025](https://arxiv.org/abs/2510.22954)). Even three-lab agreement narrows blind spots without removing them, and it is weakest on open-ended questions (strategy, naming, ideas), where that convergence was measured.

Report the matrix before your ruling, so the reasoning is auditable. Say how many seats were seated and which, and name every seat left out of `--seats` as not seated.

## Judging

You are the final judge. Two failure modes, and they are not symmetric:

**Sycophantic collapse** is the common one — folding to any criticism because it came from outside, and rewriting a correct answer to appease a confused reviewer. Being disagreed with is not evidence of being wrong. A criticism wins only when it is *substantiated*: it identifies a specific claim and gives a reason that survives checking.

**Defensive dismissal** is rarer but worse when it happens — dispatching real findings as "the model misunderstood". If a seat misunderstood, ask why: ambiguity in the artifact is itself a finding about the artifact.

The discipline that separates them: **check contested claims yourself before ruling.** If Codex says a file doesn't do what you claimed, read the file. The council supplies hypotheses; verification is yours and is not delegable. Where you cannot verify within the turn, rule provisionally and say so.

Then state the ruling plainly:

- **Upheld** — what survived, and whether it survived by consensus or by your verification.
- **Overturned** — what you got wrong, corrected directly. No throat-clearing about the correction.
- **Unresolved** — genuine open questions, escalated to the user with a recommendation attached, not a blank choice.
- **Net change** — what is actually different about your answer now. If nothing changed, say that: a council that confirms is a useful result, and manufacturing changes to look responsive defeats the point.

## Boundaries

- **The council advises; it never decides.** No seat's answer auto-applies, and consensus is evidence, not authority. Several models can be confidently wrong together, most easily on anything where the training data has a popular misconception.
- **Never let seats see each other's answers** in a single round. That is what makes agreement meaningful. (For a genuinely adversarial second round, hand back only the *contested claims* — never the full answers, and never attributed.)
- **Never run it on trivia.** Convening costs minutes and tokens; the bar is "a wrong answer here would be expensive."
- **Never send secrets.** These CLIs are separate products under separate terms, and the artifact leaves this session: the codex, gemini and claude seats send it to OpenAI, Google and Anthropic. Redact before dispatch (Preparing the artifact, item 5), and say what you redacted. With `--repo` the seats read files themselves, untracked `.env` and key files included, so redaction does not cover what they read; step 1's check covers them. The codex seat's sandbox blocks writes, not reads: it can read files outside its folder too. Its shell sees only the core environment variables (PATH, HOME and the like), so no API key or token in this session's environment reaches it.
- **A missing seat is reported, not hidden.** If a seat is down, the synthesis says so. A one-seat result is a second opinion, never a consensus. A result from the author's-lab seat alone is a fresh-context self-check, not a cross-lab review.
