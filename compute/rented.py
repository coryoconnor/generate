import json
import os
import pathlib
import subprocess
import tempfile
import time

import modal

from images import IMAGES

STARTED = time.time()
PLAN = json.loads(os.environ.get("COMPUTE_PLAN", "{}"))

app = modal.App("generate-compute")
models = modal.Volume.from_name(PLAN.get("volume", "generate-models"), create_if_missing=True)


def options():
    size = PLAN.get("size") or {"cores": 1, "memory_gib": 1, "minutes": 1}
    return dict(image=IMAGES[PLAN.get("tool", "python")], gpu=size.get("gpu"), cpu=(size["cores"], size["cores"]),
                memory=(size["memory_gib"] * 1024,) * 2, timeout=int(size["minutes"] * 60), retries=0,
                startup_timeout=int(size.get("start_minutes", 10) * 60), max_containers=size.get("at_once", 1),
                volumes={"/models": models.read_only()}, single_use_containers=True, scaledown_window=2)


@app.function(**options())
def work(command, files):
    began = time.time()
    with tempfile.TemporaryDirectory() as scratch:
        source, target = pathlib.Path(scratch, "in"), pathlib.Path(scratch, "out")
        for name, data in files.items():
            path = source / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        run = subprocess.run([*command, str(source), str(target)], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        log = run.stdout.decode(errors="replace")
        if run.returncode:
            raise RuntimeError(f"exit {run.returncode}\n{log[-6000:]}")
        made = {path.relative_to(target).as_posix(): path.read_bytes() for path in target.rglob("*") if path.is_file()}
    return {"files": made, "log": log[-20000:], "began": began, "ended": time.time(), "started": STARTED}
