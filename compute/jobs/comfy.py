import contextlib
import json
import os
import pathlib
import shlex
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

from job import required


def ask(path, data=None):
    port = os.environ.get("COMFY_PORT", "8199")
    request = urllib.request.Request(f"http://127.0.0.1:{port}{path}", headers={"Content-Type": "application/json"},
                                     data=json.dumps(data).encode() if data else None)
    return json.load(urllib.request.urlopen(request, timeout=60))


def ready():
    try:
        return bool(ask("/system_stats"))
    except OSError:
        return False


def said(log):
    text = log.read_text(errors="replace")
    crash = text.rfind("fatal exception")
    return text[-2000:] if crash < 0 else text[max(0, crash - 200):crash + 300]


@contextlib.contextmanager
def serving(clock, *more):
    comfy, port = required("COMFY_HOME"), os.environ.get("COMFY_PORT", "8199")
    if ready():
        raise SystemExit(f"something already answers on port {port}")
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as scratch:
        ins, outs, log = (pathlib.Path(scratch, name) for name in ("in", "out", "server.log"))
        ins.mkdir()
        outs.mkdir()
        command = [required("COMFY_PYTHON"), "main.py", "--port", port, "--listen", "127.0.0.1",
                   "--disable-all-custom-nodes", "--input-directory", str(ins), "--output-directory", str(outs),
                   *more, *shlex.split(os.environ.get("COMFY_ARGUMENTS", ""))]

        def render(nodes):
            graph = {key: {"class_type": kind, "inputs": inputs} for key, (kind, inputs) in nodes.items()}
            try:
                ticket = ask("/prompt", {"prompt": graph})["prompt_id"]
            except urllib.error.HTTPError as error:
                raise SystemExit("ComfyUI refused the request: " + error.read().decode(errors="replace")[:1500])
            while ticket not in (done := ask("/history/" + ticket)):
                time.sleep(0.5)
            if done[ticket]["status"]["status_str"] != "success":
                raise SystemExit("ComfyUI failed: " + json.dumps(done[ticket]["status"])[-1500:])
            saved = done[ticket]["outputs"]["s"]
            made = (saved.get("images") or saved["audio"])[0]
            return outs / made.get("subfolder", "") / made["filename"]

        with log.open("w") as sink, subprocess.Popen(command, cwd=comfy, stdout=sink, stderr=sink) as server:
            try:
                until = time.monotonic() + 180
                while server.poll() is None and not ready() and time.monotonic() < until:
                    time.sleep(0.5)
                if server.poll() is not None or not ready():
                    raise SystemExit("ComfyUI did not start:\n" + said(log))
                clock.mark("start")
                try:
                    yield ins, render
                except OSError:
                    if ready():
                        raise
                    raise SystemExit("ComfyUI stopped:\n" + said(log))
            finally:
                server.terminate()
                server.wait()
                sys.stdout.write(log.read_text(errors="replace")[-3000:])
