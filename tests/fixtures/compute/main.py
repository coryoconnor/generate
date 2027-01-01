import http.server
import json
import os
import pathlib
import sys

given = dict(zip(sys.argv[1:], sys.argv[2:]))
outs, done = pathlib.Path(given["--output-directory"]), {}


class Comfy(http.server.BaseHTTPRequestHandler):
    def reply(self, value):
        self.send_response(200)
        self.end_headers()
        self.wfile.write(json.dumps(value).encode())

    def do_GET(self):
        self.reply({"system": True} if self.path == "/system_stats" else done)

    def do_POST(self):
        nodes = json.loads(self.rfile.read(int(self.headers["Content-Length"])))["prompt"]
        if nodes["p"]["inputs"]["text"] == "crash":
            print("fatal exception: stand-in", "x" * 3000, flush=True)
            os._exit(1)
        ticket, file = str(len(done) + 1), f"{len(done) + 1}.bin"
        (outs / file).write_text(json.dumps({"order": ticket, "nodes": nodes}, sort_keys=True), encoding="utf-8")
        kind = "audio" if nodes["s"]["class_type"] == "SaveAudio" else "images"
        done[ticket] = {"status": {"status_str": "success"}, "outputs": {"s": {kind: [{"filename": file}]}}}
        self.reply({"prompt_id": ticket})


http.server.ThreadingHTTPServer(("127.0.0.1", int(given["--port"])), Comfy).serve_forever()
