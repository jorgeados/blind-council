#!/usr/bin/env python3
"""Stand-in for the Gemini API in the offline tests.

Serves POST /v1beta/models/<model>:generateContent and GET /v1beta/models on 127.0.0.1.
The model name in the path picks the behaviour (see answer_for; gemini-test-redirect answers
with a redirect to gemini-test-ok, which the seat must not follow). Every request is
appended to the JSON-lines file named by STUB_GEMINI_LOG. The key itself is never
logged: the log records only whether the x-goog-api-key header matched STUB_GEMINI_KEY,
and whether any key was sent in the URL.

Usage: stub_gemini.py <port file>   (the server writes the port it listens on there)
"""
import json
import os
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

KEY = os.environ["STUB_GEMINI_KEY"]
LOG = os.environ["STUB_GEMINI_LOG"]
ANSWER = """VERDICT: SOUND
CONFIDENCE: high

## Errors
None

## Missing
None

## Disagreements
None

## Would change
Nothing.

## Strongest part
The arithmetic in the sizing section."""
LOCK = threading.Lock()
FIRST_CONTENTS = {}


def error(code, status, message, reason=None):
    err = {"code": code, "message": message, "status": status}
    if reason:
        err["details"] = [{"@type": "type.googleapis.com/google.rpc.ErrorInfo", "reason": reason,
                           "domain": "googleapis.com"}]
    return code, {"error": err}


def reply(text, finish="STOP", version="gemini-test-ok-001", token=None):
    parts = [{"text": "(thought summary that must not reach the answer)", "thought": True}]
    if text:
        parts.append({"text": text})
    candidate = {"content": {"role": "model", "parts": parts}, "finishReason": finish, "index": 0}
    if token:
        candidate["continuationToken"] = token
    return 200, {"candidates": [candidate], "modelVersion": version, "responseId": "stub",
                 "usageMetadata": {"promptTokenCount": 10, "candidatesTokenCount": len(text.split()),
                                   "thoughtsTokenCount": 7}}


def answer_for(model, body):
    config = body.get("generationConfig") or {}
    if model == "gemini-test-ok":
        return reply(ANSWER)
    if model == "gemini-test-quota":
        return error(429, "RESOURCE_EXHAUSTED", "Quota exceeded for metric: generate_content_requests, limit: 0")
    if model == "gemini-test-credit":
        return error(402, "", "Your prepayment credits are depleted.")
    if model == "gemini-test-denied":
        return error(403, "PERMISSION_DENIED", "Your project has been denied access.")
    if model == "gemini-test-badrequest":
        return error(400, "INVALID_ARGUMENT", "Thinking level is not supported for this model.")
    if model == "gemini-test-down":
        return error(503, "UNAVAILABLE", "The model is overloaded. Please try again later.")
    if model == "gemini-test-continue":
        token = body.get("continuationToken")
        if not token:
            FIRST_CONTENTS[model] = body.get("contents")
            return reply("", finish="CONTINUATION", token="hop-2")
        if token != "hop-2" or body.get("contents") != FIRST_CONTENTS.get(model):
            return error(400, "INVALID_ARGUMENT", "continuation does not repeat the first request")
        return reply(ANSWER)
    if model == "gemini-test-thinking-limit":
        if int(config.get("maxOutputTokens") or 0) <= 65536:
            return reply("", finish="MAX_TOKENS")
        return reply(ANSWER)
    if model == "gemini-test-always-empty":
        return reply("", finish="MAX_TOKENS")
    if model == "gemini-test-truncated":
        return reply("VERDICT: SOUND\nCONFIDENCE: low\n\n## Errors\nNone, but the answer stops here", finish="MAX_TOKENS")
    if model == "gemini-test-blocked":
        return 200, {"promptFeedback": {"blockReason": "SAFETY"}, "modelVersion": "gemini-test-blocked"}
    if model == "gemini-test-wrong-lab":
        return reply(ANSWER, version="gpt-test-model")
    if model == "gemini-test-slow":
        time.sleep(10)
        return reply(ANSWER)
    return error(404, "NOT_FOUND", "models/%s is not found for API version v1beta, or is not supported "
                                   "for generateContent." % model)


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def record(self, entry):
        with LOCK, open(LOG, "a", encoding="utf-8") as handle:
            handle.write(json.dumps(entry) + "\n")

    def send_json(self, code, payload):
        data = json.dumps(payload).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def check(self, body):
        url = urlsplit(self.path)
        query = parse_qs(url.query)
        entry = {"method": self.command, "path": url.path, "query": sorted(query),
                 "key_ok": self.headers.get("x-goog-api-key") == KEY,
                 "key_in_url": "key" in query, "body": body}
        self.record(entry)
        if entry["key_in_url"]:
            return error(400, "INVALID_ARGUMENT", "the stub refuses a key in the URL")
        if not entry["key_ok"]:
            return error(400, "INVALID_ARGUMENT", "API key not valid. Please pass a valid API key.",
                         reason="API_KEY_INVALID")
        return None

    def do_GET(self):
        refused = self.check(None)
        if refused:
            return self.send_json(*refused)
        url = urlsplit(self.path)
        if url.path != "/v1beta/models":
            return self.send_json(*error(404, "NOT_FOUND", "no such path"))
        if parse_qs(url.query).get("pageToken") == ["page-2"]:
            return self.send_json(200, {"models": [
                {"name": "models/gemini-test-page2", "supportedGenerationMethods": ["generateContent"]}]})
        return self.send_json(200, {"nextPageToken": "page-2", "models": [
            {"name": "models/gemini-test-ok", "supportedGenerationMethods": ["generateContent"], "thinking": True},
            {"name": "models/gemini-test-embedding", "supportedGenerationMethods": ["embedContent"]},
            {"name": "models/gemma-test", "supportedGenerationMethods": ["generateContent"]}]})

    def do_POST(self):
        length = int(self.headers.get("Content-Length") or 0)
        try:
            body = json.loads(self.rfile.read(length).decode("utf-8"))
        except ValueError:
            body = None
        refused = self.check(body)
        if refused:
            return self.send_json(*refused)
        path = urlsplit(self.path).path
        prefix, suffix = "/v1beta/models/", ":generateContent"
        if not (path.startswith(prefix) and path.endswith(suffix)) or not isinstance(body, dict):
            return self.send_json(*error(400, "INVALID_ARGUMENT", "bad path or body"))
        model = path[len(prefix):-len(suffix)]
        if model == "gemini-test-redirect":
            self.send_response(307)
            self.send_header("Location", prefix + "gemini-test-ok" + suffix)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return None
        return self.send_json(*answer_for(model, body))


def main():
    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    server.daemon_threads = True
    with open(sys.argv[1] + ".tmp", "w") as handle:
        handle.write(str(server.server_address[1]))
    os.rename(sys.argv[1] + ".tmp", sys.argv[1])
    server.serve_forever()


if __name__ == "__main__":
    main()
