import contextlib
import os
import pathlib
import subprocess
import sys
import tempfile
import time

import cloud

TOGETHER = True

RATES = {"gpu_hour_cost_small": 2.0, "cpu_hour_cost": 0.1, "mem_gib_hour_cost": 0.01}


def call(command, files):
    with tempfile.TemporaryDirectory() as scratch:
        source, target, began = pathlib.Path(scratch, "in"), pathlib.Path(scratch, "out"), time.time()
        source.mkdir()
        for name, data in files.items():
            (source / name).parent.mkdir(parents=True, exist_ok=True)
            (source / name).write_bytes(data)
        worker = str(pathlib.Path(__file__).with_name("worker.py"))
        ran = subprocess.run([sys.executable, worker, *command, str(source), str(target)], capture_output=True, text=True)
        if ran.returncode:
            raise RuntimeError(ran.stderr)
        made = {path.name: path.read_bytes() for path in target.iterdir()}
    return {"files": made, "log": "", "began": began, "started": began, "ended": time.time()}


def odd(place, answer):
    first = pathlib.Path(place.get("first") or "no-such-file")
    if first.exists():
        word = first.read_text()
        first.unlink()
        if word == "die":
            os._exit(3)
        answer["files"]["../stray.txt"] = b"stray"
    return answer


def run(work, pairs):
    @contextlib.contextmanager
    def opened():
        full = pathlib.Path(work.place.get("full") or "no-such-file")
        if full.exists():
            full.unlink()
            raise TimeoutError("no more computers")
        if work.place.get("opens"):
            with open(work.place["opens"], "a", encoding="utf-8") as opens:
                opens.write("open\n")
        yield lambda command, files: odd(work.place, call(command, files))
        if work.place.get("sticks"):
            raise ConnectionError("no network")

    cloud.run(work, pairs, lambda: (RATES, 0.0), opened, TimeoutError, "the rival page shows")
