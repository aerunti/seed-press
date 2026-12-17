#!/usr/bin/env python3
"""Tiny HTTP webhook receiver for tests: appends one JSON line per POST."""
import http.server, json, sys, threading

port = int(sys.argv[1])
out = sys.argv[2]

class Handler(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        n = int(self.headers.get("Content-Length", "0"))
        body = self.rfile.read(n).decode("utf-8", "replace")
        rec = {
            "path": self.path,
            "event": self.headers.get("X-SeedPress-Event", ""),
            "signature": self.headers.get("X-SeedPress-Signature", ""),
            "body": body,
        }
        with open(out, "a", encoding="utf-8") as fh:
            fh.write(json.dumps(rec) + "\n")
        ans = b"ok"
        if self.path == "/moderation":
            action = "spam" if "SPAM" in body else "pending"
            ans = json.dumps({"action": action}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json" if self.path == "/moderation" else "text/plain")
        self.send_header("Content-Length", str(len(ans)))
        self.end_headers()
        self.wfile.write(ans)
    def log_message(self, fmt, *args):
        pass

http.server.ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
