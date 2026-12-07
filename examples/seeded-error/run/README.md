# Example run: the nightly invoice export note

This folder holds one real run on [../artifact.md](../artifact.md), a made-up design note with three planted
errors. It was recorded in December 2026 with:

```bash
COUNCIL_CODEX_MODEL=gpt-6-astra COUNCIL_TIMEOUT=540 \
  skills/blind-council/scripts/council.sh --artifact examples/seeded-error/artifact.md --seats codex,claude --outdir <outdir>
```

Only one seat answered. The gemini seat was left out with `--seats`, because no Gemini API key was available
when the example was recorded. The claude seat reported `UNAVAILABLE`, because the Claude CLI's sign-in had
expired on that machine. So this run shows the output format and one outside opinion. It is not a three-lab
result.

| File | What it is |
|---|---|
| `result.txt` | The `COUNCIL RESULT` block the script printed, with the output folder replaced by `<outdir>` |
| `prompt.txt` | The exact prompt the seats received |
| `a.md`, `a.status` | The codex seat's answer and status line |
| `c.status` | The claude seat's status line (no answer) |

The seat logs (`a.log`, `c.log`) are left out, because a log can hold details of the machine that ran it,
such as the names of local MCP servers.

## The planted errors

1. "1,200 x 8 + 400 x 16 = 12,800 invoices." The sum is 9,600 + 6,400 = 16,000.
2. "A full day takes 13 database queries." At 1,000 invoices a page, 16,000 invoices take 16 pages.
3. "POST requests are idempotent." HTTP does not define POST as idempotent (RFC 9110, section 9.2.2). A
   retried `POST /exports` can create a second export unless the endpoint is built to prevent it.

The note was written by Claude for this example, so Anthropic is the author's lab, and the codex seat
(OpenAI) is an outside lab.

## Matrix

| Claim or finding | Codex (OpenAI) | Gemini (Google) | Claude (Anthropic) | Agreement |
|---|---|---|---|---|
| Error: the daily total is 16,000, not 12,800 | supports | not seated | not seated | one seat (OpenAI) |
| Error: 16,000 invoices take 16 queries, not 13 | supports | not seated | not seated | one seat (OpenAI) |
| Error: POST is not idempotent by definition | supports | not seated | not seated | one seat (OpenAI) |
| Missing: which day a 02:00 UTC run exports, and in which time zone | supports | not seated | not seated | one seat (OpenAI) |
| Missing: how pagination stays consistent while invoices change | supports | not seated | not seated | one seat (OpenAI) |
| Missing: how a finished file is told apart from a partial one | supports | not seated | not seated | one seat (OpenAI) |
| Disagreement: equal row counts are too weak a test for the switch to the new files | supports | not seated | not seated | one seat (OpenAI) |
| Strongest part: integer cents, bounded retries, the 03:00 alert and the shadow week | supports | not seated | not seated | one seat (OpenAI) |

With one seat, no row can reach consensus. Every row rests on one outside lab plus the host's own check.

## Ruling

- **Upheld:** the schedule, the file format, amounts kept in integer cents, the bounded retries, the 03:00 UTC
  alert and the shadow week. Upheld by the host's own reading; the codex seat named the same parts.
- **Overturned:** all three planted errors, each checked by hand. The total is 16,000 invoices, the export
  takes 16 page queries, and the retry design needs its own guard against duplicates, for example an
  idempotency key per export date.
- **Also accepted:** the four gaps the seat raised (export window, consistent pagination, a completion marker,
  and a field-level shadow comparison). None was planted, and each is a real gap in the note.
- **Unresolved:** none.
- **Net change:** corrected figures, an explicit retry contract, a defined export window, a completion marker
  before the 03:00 check, and a shadow comparison by invoice ID and field.

Score for this run: the codex seat found 3 of 3 planted errors and listed no false error, in 18 seconds.
One run on one document says little about the rate in general; [../../../eval/README.md](../../../eval/README.md)
describes the evaluation that would.
