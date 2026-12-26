"""Small demo service. Reports which version answered and can fail on purpose."""
import json
import os
import random
import signal
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

VERSION = os.getenv("APP_VERSION", "blue")
ERROR_RATE = float(os.getenv("ERROR_RATE", "0"))  # 0.0 to 1.0, used in failure tests
PORT = int(os.getenv("PORT", "8080"))

_lock = threading.Lock()
_requests = {200: 0, 500: 0}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def _send(self, code, body, content_type="application/json"):
        data = body.encode()
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/healthz":
            return self._send(200, '{"status":"ok"}')
        if self.path == "/metrics":
            with _lock:
                counts = dict(_requests)
            lines = ["# TYPE demo_requests_total counter"]
            lines += [
                f'demo_requests_total{{version="{VERSION}",code="{c}"}} {n}'
                for c, n in counts.items()
            ]
            return self._send(200, "\n".join(lines) + "\n", "text/plain; version=0.0.4")

        code = 500 if random.random() < ERROR_RATE else 200
        with _lock:
            _requests[code] += 1
        self._send(code, json.dumps({"version": VERSION, "time": time.time()}))

    def log_message(self, *args):
        pass


def main():
    server = ThreadingHTTPServer(("0.0.0.0", PORT), Handler)
    # Stop cleanly when Kubernetes ends the pod, so requests are not cut off.
    signal.signal(
        signal.SIGTERM, lambda *_: threading.Thread(target=server.shutdown).start()
    )
    print(f"demo {VERSION} listening on {PORT}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
