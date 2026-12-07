#!/usr/bin/env python3
"""Fake Ollama for the gate test: answers like Ollama (and like whisper-server on /inference and /health)
on every route and appends one line per
request to a log: "<METHOD> <path> auth=<Authorization header or None>".
Usage: fake_ollama.py <port> <log file>"""
import http.server
import json
import sys

PORT, LOG = int(sys.argv[1]), sys.argv[2]


class Handler(http.server.BaseHTTPRequestHandler):
    def _reply(self):
        length = int(self.headers.get("content-length") or 0)
        self.rfile.read(length)
        with open(LOG, "a", encoding="utf-8") as f:
            f.write(f"{self.command} {self.path} auth={self.headers.get('authorization')}\n")
        if self.path == "/api/tags":
            payload = {"models": [{"name": "qwen3.5:27b"}]}
        elif self.path == "/inference":
            payload = {"text": " ok"}
        elif self.path == "/health":
            payload = {"status": "ok"}
        else:
            payload = {"message": {"role": "assistant", "content": "ok"}, "done": True}
        body = json.dumps(payload).encode()
        self.send_response(200)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    do_GET = do_POST = do_DELETE = _reply

    def log_message(self, *args):
        pass


http.server.HTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
