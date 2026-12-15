# Example run: the nightly invoice export note

This folder holds one real run on [../artifact.md](../artifact.md), a made-up design note with three planted
errors. It was recorded in December 2026 with:

```bash
COUNCIL_CODEX_MODEL=gpt-6-astra COUNCIL_TIMEOUT=300 \
  skills/blind-council/scripts/council.sh --artifact examples/seeded-error/artifact.md --outdir <outdir>
```

Two seats answered: codex (OpenAI) in 16 seconds and gemini (Google) in 81 seconds. The claude seat reported
`UNAVAILABLE`, because the Claude CLI's sign-in had expired on the recording machine. The note was written by
Claude for this example, so Anthropic is the author's lab, and both seats that answered are outside labs. The
seat from the author's lab is the one that is missing.

| File | What it is |
|---|---|
| `result.txt` | The `COUNCIL RESULT` block the script printed, with the output folder replaced by `<outdir>` |
| `prompt.txt` | The exact prompt the seats received |
| `a.md`, `a.status` | The codex seat's answer and status line |
| `b.md`, `b.status` | The gemini seat's answer and status line |
| `c.status` | The claude seat's status line (no answer) |

The seat logs (`a.log`, `b.log`, `c.log`) are left out, because a log can hold details of the machine that ran
it, such as the names of local MCP servers.

## The planted errors

1. "1,200 x 8 + 400 x 16 = 12,800 invoices." The sum is 9,600 + 6,400 = 16,000.
2. "A full day takes 13 database queries." At 1,000 invoices a page, 16,000 invoices take 16 pages.
3. "POST requests are idempotent." HTTP does not define POST as idempotent (RFC 9110, section 9.2.2). A
   retried `POST /exports` can create a second export unless the endpoint is built to prevent it.

## Matrix

The host (the agent that called the script) built this matrix from `a.md` and `b.md`.

| Claim or finding | Codex (OpenAI) | Gemini (Google) | Claude (Anthropic) | Agreement |
|---|---|---|---|---|
| Error: the daily total is 16,000, not 12,800 | supports | supports | not seated | **consensus**, two outside labs (OpenAI, Google) |
| Error: 16,000 invoices take 16 queries, not 13 | supports | supports | not seated | **consensus**, two outside labs (OpenAI, Google) |
| Error: POST is not idempotent by definition | supports | supports | not seated | **consensus**, two outside labs (OpenAI, Google) |
| Missing: which day a 02:00 UTC run exports, and in which time zone | supports | supports | not seated | **consensus**, two outside labs (OpenAI, Google) |
| Missing: how pagination stays consistent while invoices change | supports | supports | not seated | **consensus**, two outside labs (OpenAI, Google) |
| Missing: how a finished file is told apart from a partial one | supports | supports | not seated | **consensus**, two outside labs (OpenAI, Google) |
| Disagreement: equal row counts are too weak a test for the switch to the new files | supports | supports | not seated | **consensus**, two outside labs (OpenAI, Google) |
| Missing: which invoice states are exported, and what happens to late changes | silent | supports | not seated | **unique** (Google) |
| Missing: whether finance's tools accept the new columns, and how currencies without two decimal places are written | silent | supports | not seated | **unique** (Google) |
| Disagreement: alert when the last retry fails, not only at 03:00 UTC | silent | supports | not seated | **unique** (Google) |
| Strongest part: amounts kept in integer cents | supports | supports | not seated | **consensus**, two outside labs (OpenAI, Google) |
| Strongest part: the shadow week before the switch | supports | supports | not seated | **consensus**, two outside labs (OpenAI, Google) |
| Strongest part: the 03:00 UTC check | supports | supports, as a backstop | not seated | **consensus**, two outside labs (OpenAI, Google) |
| Strongest part: the bounded retries | supports | silent | not seated | **unique** (OpenAI) |
| Strongest part: one file per day, named by date | supports | silent | not seated | **unique** (OpenAI) |

Ten rows reached consensus: two outside labs took the same side and no seat took the other. Five rows came
from one seat only, three from the gemini seat and two from the codex seat. No row is contested.

## Ruling

- **Upheld:** amounts kept in integer cents, the shadow week and a 03:00 UTC check, each named by both seats.
  The nightly schedule, one file per day and the bounded retries are upheld by the host's own reading; the
  codex seat named the last two.
- **Overturned:** all three planted errors, each found by both seats and checked by hand. The total is 16,000
  invoices. The export takes 16 page queries, or 17 when the loop stops at the first empty page. POST is not
  idempotent by definition, so the retry needs its own guard against duplicates, for example a request keyed
  by the export date.
- **Also accepted:** the four gaps both seats raised (the export window, consistent pagination, a way to tell a
  finished file from a partial one, and a field-level shadow comparison). Two more came from the gemini seat
  alone and were judged by their arguments: the note does not say which invoice states are exported or what
  happens to late changes, and an alert when the last retry fails would arrive well before the 03:00 UTC
  check, which stays as a backstop.
- **Unresolved:** whether finance's tools need a header row or a date column, and how amounts in currencies
  without two decimal places are written. Only the gemini seat raised these, and the note does not hold the
  facts to settle them. They are questions for the finance team.
- **Net change:** corrected figures, an explicit retry contract, a defined export window and set of invoice
  states, a completion marker before the 03:00 check, an alert on the last failed retry, and a shadow
  comparison by invoice ID and field.

Score for this run: each seat found 3 of 3 planted errors and listed no false error. One run on one document
says little about the rate in general; [../../../eval/README.md](../../../eval/README.md) describes the
evaluation that would.
