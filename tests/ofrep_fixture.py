"""Serve one deterministic OFREP response for the MetaTrader smoke test."""

import argparse
import json
from http.server import BaseHTTPRequestHandler, HTTPServer


class OfrepFixture(BaseHTTPRequestHandler):
    def do_POST(self):
        if self.path != "/ofrep/v1/evaluate/flags":
            self.send_error(404)
            return
        if self.headers.get("Authorization") != "Bearer smoke-test-key":
            self.send_error(401)
            return

        body = self.rfile.read(int(self.headers["Content-Length"]))
        expected = {
            "context": {
                "account": 9007199254740993,
                "magicNumber": -17,
                "instrument": "caf\u00e9",
            }
        }
        try:
            request = json.loads(body.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            self.send_error(400)
            return
        if request != expected or self.headers.get_content_type() != "application/json":
            self.send_error(400)
            return

        response = json.dumps(
            {"flags": [{"key": "label", "value": "caf\u00e9", "reason": "STATIC"}]},
            ensure_ascii=False,
        ).encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(response)))
        self.end_headers()
        self.wfile.write(response)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=8765)
    args = parser.parse_args()
    with HTTPServer(("127.0.0.1", args.port), OfrepFixture) as server:
        server.serve_forever()
