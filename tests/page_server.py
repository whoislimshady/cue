"""Serves the test page on this Mac only, and remembers what happened on it."""
import http.server
import json
import threading
from pathlib import Path

state = b"{}"
lock = threading.Lock()


class Page(http.server.BaseHTTPRequestHandler):
    def reply(self, body, kind):
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/state":
            self.reply(state, "application/json")
        else:
            self.reply(Path(__file__).with_name("page.html").read_bytes(), "text/html; charset=utf-8")

    def do_POST(self):
        global state
        new = self.rfile.read(min(int(self.headers.get("Content-Length", 0)), 10000))
        # Quick changes can arrive in the wrong order. The newest one counts.
        with lock:
            if json.loads(new).get("at", 0) >= json.loads(state).get("at", 0):
                state = new
        self.reply(b"", "text/plain")

    def log_message(self, *_):
        pass


http.server.ThreadingHTTPServer(("127.0.0.1", 8931), Page).serve_forever()
