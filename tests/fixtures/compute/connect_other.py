import contextlib
import pathlib
import subprocess
import sys
import tempfile
import time

import cloud

RATES = {"gpu_hour_cost_small": 2.0, "cpu_hour_cost": 0.1, "mem_gib_hour_cost": 0.01}


def call(command, files):
    with tempfile.TemporaryDirectory() as scratch:
        source, target, began = pathlib.Path(scratch, "in"), pathlib.Path(scratch, "out"), time.time()
        source.mkdir()
        for name, data in files.items():
            (source / name).write_bytes(data)
        worker = str(pathlib.Path(__file__).with_name("worker.py"))
        subprocess.run([sys.executable, worker, *command, str(source), str(target)], check=True)
        made = {path.name: path.read_bytes() for path in target.iterdir()}
    return {"files": made, "log": "", "began": began, "started": began, "ended": time.time()}


def run(work, pairs):
    cloud.run(work, pairs, lambda: (RATES, 0.0), lambda: contextlib.nullcontext(call), TimeoutError)
