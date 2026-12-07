#!/usr/bin/env python3
"""Temporary probe server for the alwaysdata reverse proxy (deploy plan, Task 8).

GET returns the request line, the TCP peer and every header as JSON; POST reads the whole body
(Content-Length or chunked) and returns its size. Binds 127.0.0.1 only.
Usage: echo_headers.py <port>
"""
import json
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def _reply(self, payload):
        body = json.dumps(payload).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _headers(self):
        return [[k.lower(), v] for k, v in self.headers.items()]

    def do_GET(self):
        self._reply({"path": self.path, "peer": self.client_address[0], "headers": self._headers()})

    def do_POST(self):
        received = 0
        if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
            while True:
                size = int(self.rfile.readline().strip().split(b";")[0], 16)
                if size == 0:
                    self.rfile.readline()
                    break
                received += len(self.rfile.read(size))
                self.rfile.readline()
        else:
            remaining = int(self.headers.get("Content-Length", "0"))
            while remaining > 0:
                chunk = self.rfile.read(min(remaining, 1 << 16))
                if not chunk:
                    break
                received += len(chunk)
                remaining -= len(chunk)
        self._reply({"received": received, "peer": self.client_address[0], "headers": self._headers()})

    def log_message(self, fmt, *args):
        sys.stderr.write("%s\n" % (fmt % args))


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8300
    ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
