---
name: blind-council
description: Convene a blind council of models from three labs, OpenAI through the Codex CLI, Google through the Gemini API with the user's own key, and Anthropic through a fresh headless Claude CLI, on the current answer or question. Use when the user says "blind council", "model council", "convene the council", "ask the council", "get a second opinion", "what do Codex and Gemini think", "what do Codex, Gemini and Claude think", "blind review this", "cross-check this with other models", or before committing to a high-stakes claim, plan, or architecture decision.
---

# Blind Council

Send the work to models from different labs, each through its own command-line tool or API, without telling them who wrote it. Each one judges it alone. Then compare their answers claim by claim, check the disputed claims yourself, and rule.

| Seat | How it runs | Lab | What it adds |
|---|---|---|---|
| `codex` | `codex exec` | OpenAI | A model from another lab, with other training data and other blind spots |
| `gemini` | Gemini API, through `scripts/gemini_seat.py` | Google | A model from a third lab. Needs `GEMINI_API_KEY`. The request declares no tools, so the seat reads no file: with `--repo` it judges the prompt only |
| `claude` | `claude -p`, headless | Anthropic | A fresh context. It never saw this conversation, so it does not share what the session talked itself into. It shares Claude's training, so it does not remove Claude's own blind spots |

**Hosts.** This file also loads in Codex and Cursor when the skill folder is installed in their skills folders. The *host* is the agent running this skill. In Claude Code, start the script as step 2 says. In Codex or Cursor, run `council.sh` as one long-running shell command with network access. The *author's lab* is the lab of the model that wrote the work under review, whatever the host is. After an OpenAI model wrote the work, the codex seat is the same-lab seat and the claude seat is an outside lab.

**Why this helps.** Two runs of the same model in the same context tend to repeat the same mistakes, so asking twice adds much less than it seems. A model from another lab was trained differently and tends to make different mistakes. When it reaches the same conclusion on its own, that conclusion is better supported. When it disagrees, the disagreement usually points at a real weak spot. The fresh claude seat differs from the session only in context: it catches what this conversation talked itself into, and it shares the mistakes Claude makes everywhere.

**Why blind.** A seat that knows it is reviewing an AI's answer, that other models review the same text, or which verdict is wanted, starts to act out a reviewer's role. Its answer then moves toward what it expects, and its mistakes line up with the session's again. The comparison only means something when the seats do not know these things.

## The two modes

Pick the mode on purpose. They answer different questions.

| Mode | The seats see | It answers |
|---|---|---|
| **`review`** (default) | The de-attributed answer | "Is this right?" |
| **`independent`** | Only the original question, never your answer | "What is the right answer?" |

`review` is cheaper and catches errors. `independent` gives stronger evidence: when a model that never saw your answer reaches it anyway, the two answers converge on their own. When it reaches something else entirely, your framing may have been the problem. `review` mode cannot detect that, because your framing is part of what the seats read.

Use `independent` when the shape of the answer is in question (strategy, architecture, scoring, prioritization). Use `review` when the shape is settled and you want it checked for errors.

## Running it

The script is `scripts/council.sh` in this skill's folder. In Claude Code that is usually `~/.claude/skills/blind-council/scripts/council.sh`.

```bash
scripts/council.sh --artifact <file> [--question <text|file>] [--seats codex,gemini,claude] [--repo] [--outdir <dir>]
scripts/council.sh --mode independent --question <text|file> [--seats codex,gemini,claude] [--repo] [--outdir <dir>]
```

1. **Prepare the input** (see Preparing the artifact) and write it to a file. In `review` mode that file is the artifact; `--question` is optional and shows the seats the question the artifact answers. In `independent` mode the seats see only `--question`, and the script refuses `--artifact`: put everything they must weigh into the question (a brief, the options to choose among), and leave out your own answer, ranking or scores. Then write down your own answer before any seat runs: its main conclusions, one per line, in a file beside the question file. If you have not answered yet, answer now. These lines become the rows of the matrix, so no seat's answer can shape them. Keep every file you write here next to the outdir of step 2, under neutral names such as `question.md` and `notes.md`. With `--repo` that place must be outside the repository: a seat that reads the repository would find the files there, and the script refuses an input file inside it.
   With `--repo`, list the secret-shaped files in the repository: `find <repo> -name .git -prune -o \( -name '.env*' -o -name '*.pem' -o -name '*.key' -o -iname '*secret*' -o -iname '*credential*' \) -print`. If any exist, name them to the user and wait for a yes. Without a yes, drop `--repo` and paste the code the claims depend on into the artifact.
   If you convene the council on your own initiative, when neither the user nor a skill the user started asked for it, first tell the user in one line what will go to OpenAI, Google and a fresh Claude (with `--repo`, the whole repository), and wait for a yes. The step is done when the input file is blinded and redacted, your conclusions are on file (`independent` mode), and with `--repo` both files sit outside the repository and no secret-shaped file is exposed without the user's yes.
2. **Start the script** with an explicit `--outdir`: a new folder in the session scratchpad, or in the calling pipeline's run folder, outside the repository. When the user names only some models ("what do Codex and Gemini think"), pass exactly those seats with `--seats`. With `--repo`, `cd` into the repository in the same command. In a main Claude Code session, use the Bash tool's `run_in_background: true`, because a slow seat can outlast a foreground call's 600000 ms cap. In a subagent or a Workflow step, a background task is stopped when you return your answer. There, run the script in the foreground with `COUNCIL_TIMEOUT=540` and a 600000 ms Bash timeout, or keep your turn open until the task's exit notice arrives (for example with the Monitor tool). The script first runs the blinding check (see Preparing the artifact), then prints a `tail -F` line for each seat and runs every seat in parallel and read-only. If the user wants to watch the seats live, follow **Watching the seats** in [references/setup.md](references/setup.md) once the script has started; the council never depends on it.
3. **Read the `COUNCIL RESULT` block** when the run ends. It has one line per seat, `<seat> (<lab>): <status>`, then a `files:` line, then `seated: N / 3`. The outdir names each seat's files with one letter, so that a seat that finds the folder does not learn which other models run: `a` is codex, `b` is gemini and `c` is claude. A seat that ran saves the same status, beginning `OK`, `UNAVAILABLE` or `FAILED`, in `<outdir>/<letter>.status` (for example `a.status`); scripts should read that file. A seat left out of `--seats` shows `SKIPPED` and has no file. Read `<outdir>/<letter>.md` for every `OK` seat. If `seated` is 0, stop: show the user each status line with its fix, and do not synthesize. `UNAVAILABLE` is a setup problem only the user can fix: relay the fix and do not retry. `FAILED` is a broken or timed-out call: report it, and offer one rerun of that seat alone (`--seats <seat>`, a new outdir). The step is done when you hold every seated answer and can name each missing seat and why it is missing.
4. **Synthesize** (see Synthesis). The step is done when every claim and finding has a row and every seat, seated or not, has a column.
5. **Judge** (see Judging). The step is done when Upheld, Overturned, Unresolved and Net change are each stated.

Exit codes: 0 when at least one seat answered, 1 when none did, 2 for a usage error, and 3 when the blinding check stopped the run before any seat started. A missing seat never fails the run. A rejected `COUNCIL_CODEX_MODEL` override falls back to the Codex config model by itself, and a Gemini model the API does not know falls back to `COUNCIL_GEMINI_FALLBACK`. `--seats` picks a subset; `--seats codex,claude` leaves out the gemini seat when no key is set. `--repo` lets the codex and claude seats read the repository, read-only, and refuses to run outside a git repository. The gemini seat never reads files: under `--repo` its status says `OK (prompt only)`, so paste the code the claims depend on into the artifact, and all three seats share that evidence. With `--repo` the prompt also puts a backslash before every `@`, so claude attaches no repository file that the text happens to name; a seat that quotes `\@` is quoting that escape. Models, flags, environment overrides and troubleshooting: **[references/setup.md](references/setup.md)**.

### Preparing the artifact

Before dispatch, write the artifact to a file and **blind it**. Every seat, the claude seat included, receives the same `prompt.txt`.

1. **Remove attribution.** No "Claude", no "Anthropic", no "the assistant". Turn first person into neutral third person: "I scored these" becomes "These were scored". The seats should see a document with no author.
2. **Remove any sign that a council exists.** Never mention other models, other seats, second opinions, or that answers will be compared. A seat that knows it is one of several starts to hedge toward a middle it imagines the others hold.
3. **Remove verdict pressure.** Never write "find the problems with this" or "poke holes". Such a request produces findings whether or not they exist. Ask for a judgment, and say plainly that "this is sound" is an acceptable answer.
4. **Keep every real caveat.** A stated limitation ("scored from descriptions, not full bodies") is part of the claim and must stay. If you remove it, a seat may "discover" a limitation the author already declared.
5. **Redact secrets.** Remove credentials, keys, customer data and anything under a confidentiality agreement. Note what you removed; the report says so.

The script checks the artifact and the question before it sends anything (`scripts/lint_blinding.sh`). If it finds a lab or model name, first person (I, me, my), a word that reveals other reviewers (council, second opinion, other models) or verdict pressure (find the problems, poke holes), it sends nothing, lists each finding as `file:line: category: "text"` and exits with code 3. Reword the text. When a word must stay, for example "Claude" in a review of a Claude integration, pass `--lint-allow Claude`; a category name (`attribution`, `first-person`, `council`, `pressure`) accepts the whole category, and `--no-lint` skips the check. The check sees words only. It cannot see writing style.

Rule of thumb: remove anything that shows *who* wrote the text or *what answer is wanted*, and keep everything that states *what is claimed*. Blind a `--question` the same way. `--repo` gives up some blinding in exchange for evidence: a repository can name its author itself, for example in a CLAUDE.md file or in Co-Authored-By lines in the git log.

### The response contract

In `review` mode every seat gets this contract, so the synthesis can follow fixed rules. In `independent` mode the prompt asks only for a direct, reasoned answer.

```
VERDICT: SOUND | SOUND_WITH_GAPS | FLAWED
CONFIDENCE: high | medium | low

## Errors
Specific and falsifiable. Quote the claim, state why it is wrong. "None" is a valid answer.

## Missing
What a careful reviewer would expect and did not find.

## Disagreements
Where you would reach a different conclusion, and the reasoning.

## Would change
The smallest set of edits that would make this correct.

## Strongest part
What holds up.
```

Keep `## Strongest part`. A reviewer asked only for faults returns only faults. Asking it to name what works makes it read the whole argument, and it lets a real "this is sound" verdict show its reasons.

## Synthesis

Build the comparison claim by claim. A summary of each seat in turn would hide the one thing that matters most here: where seats that worked alone agreed.

Build a claim-level matrix: one row per claim or finding, one column per seat. A seat's *answer* is its `<letter>.md`; its *verdict line* is the `VERDICT:` line at the top of a review-mode answer. Each cell is `supports`, `disputes`, `silent` (the seat answered but did not address the row) or `not seated` (the seat gave no answer in this run, so every cell in its column says so).

- In `review` mode, a seat supports a row only when its answer addresses that claim: it names it under `## Strongest part` or endorses it elsewhere. A seat that raises an error or a missing item supports that finding's row. A seat disputes a claim it lists under `## Errors` or `## Disagreements`. The verdict line alone supports no row: a `SOUND` answer that never mentions a claim gets `silent`.
- In `independent` mode, the rows are the conclusions you wrote down in step 1, which no seat saw, plus any conclusion a seat reached that you did not. A seat supports a row when its answer reaches the same conclusion on its own, and disputes it when it reaches a different one.

An **outside lab** is any lab other than the author's lab. When a person wrote the work, every seat is an outside lab. This example assumes Claude wrote the work, so Anthropic is the author's lab:

| Claim | Codex (OpenAI) | Gemini (Google) | Claude (Anthropic) | Agreement |
|---|---|---|---|---|
| The cache cuts p95 latency by half | supports | supports | supports | **consensus**, two outside labs (OpenAI, Google) |
| Claim 3 (O(n log n)) is wrong | supports | silent | supports | **supported by one outside lab** (OpenAI); self-check agrees |
| Retries are safe because the endpoint is idempotent | disputes: cites the POST handler | supports | supports | **contested**, 2 to 1 |
| Missing: no rollback plan | silent | supports | silent | **unique** (Google) |

What counts as agreement:

- **Consensus**: seats from two or more outside labs take the same side, and no seat takes the other side. This is the strongest signal available here; treat the claim as likely correct. Name the labs. When only one outside-lab seat answered, consensus is not possible: the best available is "supported by one outside lab".
- **Supported by one outside lab**: one outside-lab seat and the author's-lab seat take the same side, and no seat takes the other side. Write "self-check agrees". This is one outside opinion plus a same-lab check, and it is not a consensus.
- **Contested**: at least one seat on each side. This is where your own judgment is needed, and the split itself is the finding. Note a 2-to-1 majority, but do not treat it as a ruling: check the claim yourself.
- **Unique**: exactly one seat takes a side, and the others are silent. This is the weakest signal and the one most likely to be a hallucination or a seat's pet topic. It is also where new insight shows up. Judge it by its argument; the number of seats that raised it does not matter here.

**Weigh the seat from the author's lab least.** When Claude wrote the work, which is the usual case in Claude Code, the claude seat's agreement is the weakest evidence in the matrix: models recognise and favour their own output ([Panickssery, Bowman & Feng, 2024](https://arxiv.org/abs/2404.13076), measured on GPT-4 and Llama 2), and Anthropic's Claude Code team reports the same habit in Claude ([claude.dev](https://claude.dev/blog/a-harness-for-every-task-dynamic-workflows-in-claude-code/)). Self-preference does not explain its dissent, so check a claim it disputes first: either the session talked itself into the claim, or the artifact leaves out context the session had. When the work came from elsewhere (the user, a web page), the claude seat is a full outside seat. The same rule holds for every seat: after an OpenAI model wrote the work, weigh the codex seat least.

**Full agreement is weaker than it looks.** Models from different labs also converge: on open-ended prompts, models from different companies gave strikingly similar answers ([Artificial Hivemind, Jiang et al., NeurIPS 2025](https://arxiv.org/abs/2510.22954)). Agreement across three labs narrows the blind spots and does not remove them. It is weakest on open-ended questions (strategy, naming, ideas), where that convergence was measured.

Report the matrix before your ruling, so the reasoning can be checked. Say how many seats were seated and which, and name every seat left out of `--seats` as not seated.

## Judging

You are the final judge. Two failure modes are possible, and they are not equally likely:

**Sycophantic collapse** is the common one: folding to any criticism because it came from outside, and rewriting a correct answer to satisfy a confused reviewer. Being disagreed with is no evidence of being wrong. A criticism wins only when it is *substantiated*: it names a specific claim and gives a reason that survives checking.

**Defensive dismissal** is rarer and does more damage when it happens: waving away real findings as "the model misunderstood". If a seat misunderstood, ask why. Ambiguity in the artifact is itself a finding about the artifact.

What separates the two is checking: **check contested claims yourself before ruling.** If Codex says a file does not do what you claimed, read the file. The seats propose; you verify, and you cannot hand that step to anyone else. Where you cannot verify within the turn, rule provisionally and say so.

Then state the ruling plainly:

- **Upheld**: what survived, and whether it survived by consensus or by your own check.
- **Overturned**: what you got wrong, corrected directly, without a preamble about the correction.
- **Unresolved**: open questions, escalated to the user with your recommendation attached.
- **Net change**: what is different about your answer now. If nothing changed, say so. A council that confirms the work is a useful result, and inventing changes to look responsive defeats its purpose.

## Boundaries

- **The council advises and never decides.** No seat's answer is applied automatically. Consensus is evidence; it decides nothing. Several models can be confidently wrong together, most easily where the training data holds a popular misconception.
- **Never let seats see each other's answers** in one round. Their independence is what makes agreement mean something. For an adversarial second round, hand back only the contested claims, never the full answers, and never with their source.
- **Never run it on trivia.** A run costs minutes and model calls; the bar is "a wrong answer here would be expensive."
- **Never send secrets.** These CLIs and the API are separate products under separate terms, and the artifact leaves this session: the codex, gemini and claude seats send it to OpenAI, Google and Anthropic. Redact before dispatch (Preparing the artifact, item 5), and say what you redacted. With `--repo` the seats read files themselves, untracked `.env` and key files included, so redaction does not cover what they read; the check in step 1 covers them. The codex seat's sandbox blocks writes and does not block reads: it can read files outside its folder too. Its shell sees only the core environment variables (PATH, HOME and the like), so no API key or token in this session's environment reaches it.
- **Report a missing seat.** If a seat is down, the synthesis says so. A result from one seat is a second opinion; do not call it a consensus. A result from the author's-lab seat alone is a fresh-context self-check, and it is not a cross-lab review.
