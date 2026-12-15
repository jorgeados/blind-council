#!/usr/bin/env python3
"""Gemini seat: one blind review through Google's Gemini API.

The seat reads the prompt from a file and sends it in the body of a generateContent
request (POST <base>/models/<model>:generateContent). The key comes from GEMINI_API_KEY
and travels in the x-goog-api-key header. It never goes into a URL, a command line or a
log. The request declares no tools, so the model cannot read files, run commands or
fetch pages.

council.sh runs it as:
    python3 -I gemini_seat.py --prompt-file P --out A --status-file S --timeout N [--prompt-only]
It writes the answer to A and one status line to S, in the form every seat uses:
    OK model=<the model that answered> effort=<level> time=<seconds>s
    UNAVAILABLE: <why, and the fix>    a setup problem that only the user can fix
    FAILED: <why>                      a broken or timed-out call; a rerun may help
Progress goes to stdout, which council.sh appends to the seat's log.

To list the Gemini models your key can call:
    python3 gemini_seat.py --list-models

Environment:
    GEMINI_API_KEY             your key from Google AI Studio (required)
    COUNCIL_GEMINI_MODEL       first model to try (default gemini-4-carbon)
    COUNCIL_GEMINI_FALLBACK    tried only when the API does not know the first model
                               (default gemini-3.8-flash; set it empty for no fallback)
    COUNCIL_GEMINI_EFFORT      thinking level: minimal, low, medium, high or xhigh, or
                               "default" to send none and keep the model's own (default high)
    COUNCIL_GEMINI_MAX_TOKENS  output budget per request chain, thinking included (default 65536)
    COUNCIL_GEMINI_BASE_URL    API root (default https://generativelanguage.googleapis.com/v1beta);
                               plain http is accepted only for a loopback address, as in the tests

Python standard library only.
"""
import argparse
import json
import os
import re
import socket
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

DEFAULT_BASE = "https://generativelanguage.googleapis.com/v1beta"
DEFAULT_MODEL = "gemini-4-carbon"
DEFAULT_FALLBACK = "gemini-3.8-flash"
DEFAULT_MAX_TOKENS = 65536
LEVELS = ("minimal", "low", "medium", "high", "xhigh")
MAX_HOPS = 8   # continuation requests in one chain
MODEL_NAME = re.compile(r"^gemini-[a-z0-9][a-z0-9.-]*$")
LOOPBACK = ("127.0.0.1", "localhost", "::1")
FREE_TIER_HINT = ("if the key's project has no billing, set COUNCIL_GEMINI_MODEL to a model with a "
                  "free tier, such as gemini-3.8-flash")


class Unavailable(Exception):
    """A setup problem that only the user can fix."""


class Failed(Exception):
    """A broken or timed-out call."""


class ModelNotFound(Exception):
    """The API does not know this model."""


class NoRedirect(urllib.request.HTTPRedirectHandler):
    """A redirect would carry the key header to another URL, so the seat follows none."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


OPENER = urllib.request.build_opener(NoRedirect)


def say(text):
    sys.stdout.write(text + "\n")
    sys.stdout.flush()


def connection():
    """Returns (key, base URL). The key may be empty."""
    key = os.environ.get("GEMINI_API_KEY", "").strip()
    base = (os.environ.get("COUNCIL_GEMINI_BASE_URL") or DEFAULT_BASE).strip().rstrip("/")
    parts = urllib.parse.urlsplit(base)
    secure = parts.scheme == "https" and bool(parts.hostname)
    local = parts.scheme == "http" and parts.hostname in LOOPBACK
    if not (secure or local):
        raise Unavailable("COUNCIL_GEMINI_BASE_URL must be an https URL; plain http is allowed only "
                          "for a loopback address")
    return key, base


def review_settings():
    """Returns (effort, output budget, models to try in order)."""
    effort = (os.environ.get("COUNCIL_GEMINI_EFFORT") or "high").strip().lower()
    if effort not in LEVELS + ("default",):
        raise Unavailable("COUNCIL_GEMINI_EFFORT must be one of %s, or default" % ", ".join(LEVELS))
    budget = (os.environ.get("COUNCIL_GEMINI_MAX_TOKENS") or str(DEFAULT_MAX_TOKENS)).strip()
    if not budget.isdigit() or int(budget) < 1:
        raise Unavailable("COUNCIL_GEMINI_MAX_TOKENS must be a positive whole number")
    first = (os.environ.get("COUNCIL_GEMINI_MODEL") or DEFAULT_MODEL).strip()
    fallback = os.environ.get("COUNCIL_GEMINI_FALLBACK", DEFAULT_FALLBACK).strip()
    models = []
    for name in (first, fallback):
        name = name.split("/")[-1]   # accept "models/gemini-..." too
        if not name or name in models:
            continue
        # This is the Google seat: a model name from another lab would put that lab's
        # answer under Google's name.
        if not MODEL_NAME.match(name):
            say("model %s is not a Gemini model name (gemini-...); skipping it" % name)
            continue
        models.append(name)
    if not models:
        raise Unavailable("no Gemini model to try: set COUNCIL_GEMINI_MODEL to a name that starts "
                          "with gemini-")
    return effort, int(budget), models


def read_json(raw):
    try:
        value = json.loads(raw.decode("utf-8", "replace"))
    except ValueError:
        return {"error": {"message": raw.decode("utf-8", "replace")[:300]}}
    return value if isinstance(value, dict) else {}


def send(request, timeout):
    """Returns (HTTP status, JSON body)."""
    try:
        with OPENER.open(request, timeout=timeout) as response:
            return response.status, read_json(response.read())
    except urllib.error.HTTPError as err:
        return err.code, read_json(err.read())
    except (socket.timeout, TimeoutError):
        raise Failed("timed out waiting for the Gemini API")
    except urllib.error.URLError as err:
        if isinstance(err.reason, (socket.timeout, TimeoutError)):
            raise Failed("timed out waiting for the Gemini API")
        raise Failed("cannot reach the Gemini API: %s" % err.reason)


def describe(code, payload, key):
    """One line about an API error, with the key masked in case the API ever echoed it."""
    err = payload.get("error") if isinstance(payload.get("error"), dict) else {}
    status = str(err.get("status") or "")
    message = " ".join(str(err.get("message") or "").split())[:300]
    text = "HTTP %s%s%s" % (code, " " + status if status else "", ": " + message if message else "")
    return text.replace(key, "[key]") if key else text


def raise_for(code, payload, model, key):
    """Maps an API error to the seat's statuses by HTTP code and error fields, never by
    searching the message text."""
    err = payload.get("error") if isinstance(payload.get("error"), dict) else {}
    reasons = {str(d.get("reason")) for d in err.get("details") or [] if isinstance(d, dict)}
    text = describe(code, payload, key)
    if code == 404:
        raise ModelNotFound(text)
    if code == 401 or "API_KEY_INVALID" in reasons:
        raise Unavailable("the Gemini API rejected the key in GEMINI_API_KEY (%s)" % text)
    if code == 402:
        raise Unavailable("the Gemini API asks for payment: the key's project has no prepaid credit "
                          "left (%s); add credit in Google AI Studio" % text)
    if code == 403:
        raise Unavailable("the Gemini API refused the key's project (%s); check the project in Google "
                          "AI Studio; %s" % (text, FREE_TIER_HINT))
    if code == 429:
        raise Unavailable("Gemini API usage limit reached for %s (%s); %s" % (model, text, FREE_TIER_HINT))
    if 300 <= code < 400:
        raise Failed("the Gemini API answered with a redirect (%s), which the seat does not follow" % text)
    if 400 <= code < 500:
        raise Unavailable("the Gemini API refused the request for %s (%s)" % (model, text))
    raise Failed("the Gemini API returned %s" % text)


def remaining(deadline):
    if deadline is None:
        return None
    left = deadline - time.monotonic()
    if left <= 0:
        raise Failed("timed out waiting for the Gemini API")
    return left


def answer_of(payload):
    """Returns (answer text, finish reason, continuation token) of the first candidate."""
    candidates = payload.get("candidates") or []
    if not candidates or not isinstance(candidates[0], dict):
        blocked = (payload.get("promptFeedback") or {}).get("blockReason")
        return "", ("PROMPT_BLOCKED: %s" % blocked) if blocked else "NO_CANDIDATES", None
    first = candidates[0]
    parts = (first.get("content") or {}).get("parts") or []
    # Thought summaries come back only when asked for; skip them anyway.
    text = "".join(str(p.get("text") or "") for p in parts if isinstance(p, dict) and not p.get("thought"))
    return text, str(first.get("finishReason") or ""), first.get("continuationToken")


def ask(base, key, model, prompt, effort, budget, deadline):
    """Sends one request chain and returns (answer, finish reason, model that answered).

    When a request stops at the per-request output limit, the API returns finish reason
    CONTINUATION and a token; the next request repeats the same contents with that token.
    """
    url = "%s/models/%s:generateContent" % (base, urllib.parse.quote(model, safe=".-"))
    config = {"maxOutputTokens": budget}
    if effort != "default":
        config["thinkingConfig"] = {"thinkingLevel": effort.upper()}
    body = {"contents": [{"role": "user", "parts": [{"text": prompt}]}], "generationConfig": config}
    text, finish, answered_by = "", "", model
    for hop in range(1, MAX_HOPS + 1):
        request = urllib.request.Request(url, data=json.dumps(body).encode("utf-8"), method="POST")
        request.add_header("x-goog-api-key", key)
        request.add_header("Content-Type", "application/json")
        code, payload = send(request, remaining(deadline))
        if code != 200:
            raise_for(code, payload, model, key)
        piece, finish, token = answer_of(payload)
        text += piece
        answered_by = str(payload.get("modelVersion") or answered_by).split("/")[-1]
        usage = payload.get("usageMetadata") or {}
        say("request %d: finish %s, thinking tokens %s, answer tokens %s" % (
            hop, finish or "none", usage.get("thoughtsTokenCount", 0), usage.get("candidatesTokenCount", 0)))
        if finish != "CONTINUATION" or not token:
            break
        body["continuationToken"] = token
    return text, finish, answered_by


def review(args):
    """Runs the seat and returns its status line."""
    started = time.monotonic()
    deadline = started + args.timeout if args.timeout else None
    key, base = connection()
    if not key:
        raise Unavailable("GEMINI_API_KEY is not set; create a key in Google AI Studio and export it "
                          "in the shell that starts the council")
    effort, budget, models = review_settings()
    with open(args.prompt_file, "rb") as handle:
        prompt = handle.read().decode("utf-8", "replace")
    say("setup: Gemini API generateContent, no tools, no file access; effort %s; output budget %d "
        "tokens; models to try: %s" % (effort, budget, " ".join(models)))
    missing = []
    for model in models:
        say("model: %s" % model)
        try:
            text, finish, answered = ask(base, key, model, prompt, effort, budget, deadline)
            if not text.strip() and finish in ("MAX_TOKENS", "CONTINUATION"):
                # Thinking used the whole budget before any answer: retry once with twice the budget.
                say("no answer within the output budget of %d tokens; retrying once with %d" % (budget, 2 * budget))
                text, finish, answered = ask(base, key, model, prompt, effort, 2 * budget, deadline)
        except ModelNotFound as err:
            say("model %s was not found: %s" % (model, err))
            missing.append(model)
            continue
        if not answered.startswith("gemini-"):
            raise Failed("the API answered with model %s, which is not a Gemini model; the seat "
                         "discards that answer" % answered)
        if not text.strip():
            if finish.startswith("PROMPT_BLOCKED"):
                raise Failed("the Gemini API blocked the prompt (%s)" % finish)
            raise Failed("%s returned no answer (finish reason %s); raise COUNCIL_GEMINI_MAX_TOKENS or "
                         "lower COUNCIL_GEMINI_EFFORT" % (answered, finish or "none"))
        with open(args.out, "w", encoding="utf-8") as handle:
            handle.write(text.rstrip("\n") + "\n")
        say("--------")
        say(text.rstrip("\n"))
        say("--------")
        note = "" if finish in ("STOP", "") else " finish=%s" % finish
        return "OK%s model=%s effort=%s time=%ds%s" % (
            " (prompt only)" if args.prompt_only else "", answered, effort,
            int(time.monotonic() - started), note)
    raise Unavailable("the Gemini API does not know %s. List the models your key can call with "
                      "gemini_seat.py --list-models (in the scripts folder), then set COUNCIL_GEMINI_MODEL"
                      % " or ".join(missing))


def list_models():
    try:
        key, base = connection()
    except Unavailable as err:
        print(err, file=sys.stderr)
        return 2
    if not key:
        print("GEMINI_API_KEY is not set", file=sys.stderr)
        return 2
    names, page = set(), ""
    while True:
        query = {"pageSize": 1000}
        if page:
            query["pageToken"] = page
        request = urllib.request.Request("%s/models?%s" % (base, urllib.parse.urlencode(query)))
        request.add_header("x-goog-api-key", key)
        try:
            code, payload = send(request, 30)
        except Failed as err:
            print(err, file=sys.stderr)
            return 1
        if code != 200:
            print("the Gemini API returned %s" % describe(code, payload, key), file=sys.stderr)
            return 1
        for model in payload.get("models") or []:
            name = str(model.get("name") or "").split("/")[-1]
            if MODEL_NAME.match(name) and "generateContent" in (model.get("supportedGenerationMethods") or []):
                names.add(name + ("  (thinking)" if model.get("thinking") else ""))
        page = payload.get("nextPageToken") or ""
        if not page:
            break
    print("\n".join(sorted(names)) if names else "the key can call no Gemini model through generateContent")
    return 0


def main():
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    parser = argparse.ArgumentParser(description="Gemini seat for blind-council (see the module docstring).")
    parser.add_argument("--prompt-file", help="the shared prompt")
    parser.add_argument("--out", help="where the answer goes")
    parser.add_argument("--status-file", help="where the one-line status goes")
    parser.add_argument("--timeout", type=int, default=0, help="seconds for the whole seat (0: no limit)")
    parser.add_argument("--prompt-only", action="store_true",
                        help="mark the status: the seat saw the prompt only, never the repository")
    parser.add_argument("--list-models", action="store_true", help="list the Gemini models your key can call")
    args = parser.parse_args()
    if args.list_models:
        return list_models()
    if not (args.prompt_file and args.out and args.status_file):
        parser.error("--prompt-file, --out and --status-file are required")
    try:
        line = review(args)
    except Unavailable as err:
        line = "UNAVAILABLE: %s" % err
    except Failed as err:
        line = "FAILED: %s" % err
    except Exception as err:   # a bug in this seat must still leave a status line
        line = "FAILED: the Gemini seat stopped on %s: %s" % (type(err).__name__, err)
    key = os.environ.get("GEMINI_API_KEY", "").strip()
    if key:
        line = line.replace(key, "[key]")
    with open(args.status_file, "w", encoding="utf-8") as handle:
        handle.write(line + "\n")
    say("result: %s" % line.split(":")[0].split(" ")[0])
    return 0 if line.startswith("OK") else 3


if __name__ == "__main__":
    sys.exit(main())
