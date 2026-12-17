# Changelog

Dates are months. Until the public release the project lived in a private skills folder, so the entries before
2026-12 summarize that history.

## 2026-12: after the public release

- The codex seat no longer reads your global `AGENTS.md`. Codex adds that file to every session and has no
  switch against it, so the seat now runs with a temporary Codex home that links to everything else.
- README: the codex seat's row now says that Codex's cached web search is on by default.

## 2026-12: public release

- The gemini seat calls Google's Gemini API with your own `GEMINI_API_KEY` (`gemini_seat.py`, Python standard
  library only). The key travels in a request header and the prompt in the request body; the request declares
  no tools. An answer from a model whose name does not start with `gemini-` is discarded.
- A blinding check (`lint_blinding.sh`) runs before any seat starts. It stops the run on lab names, first
  person, words that reveal a council, and verdict pressure. `--lint-allow` and `--no-lint` override it.
- Output files have neutral one-letter names (`a`, `b`, `c`) and a neutral marker file, so a seat that finds
  the output folder learns nothing about the other seats.
- The prompt no longer tells seats not to speculate about the author, because that line itself raised the
  question.
- Seat errors are classified from the CLIs' error codes and fields, no longer by searching message text.
- A model name the provider rejects gives `UNAVAILABLE` with the fix. No seat falls back to another lab's model.
- Offline tests with stub CLIs (`tests/run.sh`) and a CI workflow for macOS and Ubuntu.
- Details specific to one machine were removed from the documentation.

## 2026-11

- Google had closed the Gemini CLI's Google sign-in for individual accounts on 18 June 2026
  ([Google's notice](https://developers.google.com/gemini-code-assist/docs/deprecations/code-assist-individuals)),
  so the gemini seat moved to Google's Antigravity CLI. That version was never released:
  [Google's Antigravity FAQ](https://antigravity.google/docs/faq) says that Antigravity credentials may not
  be used inside third-party software, and it points third-party coding agents to a Gemini API key. The
  Gemini API seat above replaced it.

## 2026-10

- Added the claude seat: a fresh headless Claude with no tools, no settings files, no memory and no MCP servers.
- Hardened the codex seat: plugins, apps, hooks and image generation off, every enabled MCP server turned off by
  name, exec-policy rules ignored, the skills list hidden, and only core environment variables passed to its
  shell.
- A perl watchdog stops each seat's whole process tree at the timeout.
- `@` is escaped in `--repo` prompts, so the claude seat attaches no repository file by accident.

## 2026-08

- First version: a Claude Code skill that sends a de-attributed answer to the Codex CLI and the Gemini CLI in
  parallel and compares their verdicts claim by claim. The Gemini CLI seat could not sign in at first.
