import json
import os
import pathlib
import subprocess
import tempfile
import time

import modal

from images import modelling, painting, scripting, shaping, solving, sounding

STARTED = time.time()
PLAN = json.loads(os.environ.get("COMPUTE_PLAN", "{}"))

app = modal.App("generate-compute")
models = modal.Volume.from_name(PLAN.get("volume", "generate-models"), create_if_missing=True)


def options(kind, image):
    size = PLAN.get("sizes", {}).get(kind) or {"cores": 1, "memory_gib": 1, "minutes": 1}
    return dict(image=image, gpu=size.get("gpu"), cpu=(size["cores"], size["cores"]), retries=0, scaledown_window=2,
                memory=(size["memory_gib"] * 1024,) * 2, timeout=int(size["minutes"] * 60),
                startup_timeout=int(size.get("start_minutes", 10) * 60), max_containers=size.get("at_once", 1),
                volumes={"/models": models.read_only()}, single_use_containers=True)


def job(kind, image):
    wanted = not modal.is_local() or kind in PLAN.get("sizes", {})
    return app.function(**options(kind, image)) if wanted else lambda function: function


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


def blender(script):
    return ["blender", "-b", "--factory-startup", "--python-exit-code", "1", "-P", f"/jobs/{script}", "--"]


@job("paint", painting)
def paint(files):
    return work(["python", "/jobs/paint.py"], files)


@job("sound", sounding)
def sound(files):
    return work(["python", "/jobs/sound.py"], files)


@job("shape", shaping)
def shape(files):
    return work(["python", "/jobs/shape.py"], files)


@job("finish", modelling)
def finish(files):
    return work(blender("finish.py"), files)


@job("preview", modelling)
def preview(files):
    return work(blender("preview.py"), files)


@job("reshape", modelling)
def reshape(files):
    return work(blender("reshape.py"), files)


@job("script", modelling)
def script(files):
    return work(blender("script.py"), files)


@job("python", scripting)
def python(files):
    return work(["python", "/jobs/script.py"], files)


@job("solid", solving)
def solid(files):
    return work(["python", "/jobs/solid.py"], files)
