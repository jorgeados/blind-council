# Seeded-error evaluation

Status: specified, not run. Nothing in this folder has been measured.

The question: does the council find more real errors than its best single seat, and how many false findings
does it add?

## Cases

- 18 short documents of 200 to 400 words, written for this evaluation: design notes, short analyses,
  code-review summaries, incident write-ups and small calculations.
- 15 documents carry 1 to 3 planted errors each, about 30 in total. 3 documents carry none; they measure false
  alarms.
- The planted errors are spread over five kinds: arithmetic, a wrong technical fact (such as HTTP method
  semantics), a conclusion that does not follow, a units or off-by-one error, and a misquoted source.
- Every document passes `lint_blinding.sh` unchanged: no first person, no lab names.
- Each document has an answer key, `cases/NN.key.md`, written before any run and never sent to a seat. It
  lists each planted error with the quoted claim and why it is wrong.

[examples/seeded-error/](../examples/seeded-error/) is one case of this kind.

## Runs

- One three-seat run per case: `council.sh --artifact cases/NN.md --outdir runs/NN-1`. The seats never see
  each other's answers, so one run gives every seat's answer alone and the input for the council.
- The calling agent then builds the matrix and the ruling from that run, following SKILL.md, without the key.
- Each case runs twice, on different days, to measure how much a seat's answer changes between runs.
- Record each seat's model, effort and time from its status line, and the cost of the Gemini calls.

## Scoring

- **Detected by a seat:** the seat's answer names or quotes the planted claim under `Errors` or
  `Disagreements`, with a reason that matches the key. A mention only under `Missing` does not count.
- **Detected by the council:** the ruling lists the planted error under Overturned.
- **False finding:** an item under `Errors` (or, for the council, under Overturned) that the grader judges
  correct as written.
- **Extra valid finding:** a real problem that the key does not list. Count these separately; they are not
  false findings.
- **Control cases:** a `SOUND` verdict is correct, and every item under `Errors` is a false alarm.
- **Grading:** one grader with the key, who sees the answers relabeled in random order and does not know which
  seat wrote which. A second grader scores a random third of the cases, and both report how often they agree.

## Report

| Measure | codex | gemini | claude | any seat | council |
|---|---|---|---|---|---|
| Planted errors detected / planted | | | | | |
| False findings per case | | | | | |
| False alarms on the control cases | | | | | |
| Extra valid findings | | | | | |
| Median time per run | | | | | |

"Any seat" is the union: an error any seat found. It is the most the council can reach. A council score well
below it means the ruling drops real findings.

Compare the council with the best single seat on the same errors with McNemar's test, a paired test on the
errors that one found and the other missed. With about 30 planted errors, only a difference of several errors
can be told apart from chance, so treat the result as a pilot. Publish the numbers whatever they show,
including no difference.

## Cost

An estimate, not measured: 5 to 20 USD of model calls in total, plus a few hours of writing cases and grading.
