import json
import os
import pathlib
import shutil
import subprocess
import tempfile
import time

import budget
import comfyui
from common import receipt, request_for

JOBS = pathlib.Path(__file__).resolve().parent / "jobs"

NEEDS = ("TRELLIS_HOME", "TRELLIS_WEIGHTS")


def environment_for(work):
    given = {**os.environ, **(work.place.get("environment") or {})}
    return comfyui.settled(given) if work.tool in comfyui.ROLES else given


def missing(work):
    place, needs = work.place, NEEDS if work.tool == "trellis" else ()
    environment = environment_for(work)
    program = work.command(JOBS, place.get("blender"), place.get("python", {}).get(work.kind))[0]
    turn = place.get("turn", [])[:1] if work.job.get("waits", True) else []
    path = (os.environ if os.name == "nt" else environment).get("PATH")
    lacks = [f"set {name}" for name in needs if not environment.get(name)]
    if not program:
        lacks.append(f"the settings name no program for {work.kind}")
    lacks += [f"there is no program {name}" for name in [program, *turn] if name and not shutil.which(name, path=path)]
    lacks += [f"{name} names no folder" for name in needs
              if name.endswith("_HOME") and environment.get(name) and not pathlib.Path(environment[name]).is_dir()]
    return lacks + (comfyui.missing(work, environment) if work.tool in comfyui.ROLES else [])


def run(work, pairs):
    most = work.at_once(1)
    if not most:
        return make(work, pairs)
    places = budget.Ledger(pathlib.Path(tempfile.gettempdir(), f"generate-{work.service}-places.jsonl"), 0)
    ticket = places.reserve(work.kind, work.service, 0, lambda: 0, most=most)
    try:
        make(work, pairs)
    finally:
        places.settle(ticket, 0)


def make(work, pairs):
    place, kind = work.place, work.kind
    command = work.command(JOBS, place.get("blender"), place.get("python", {}).get(kind))
    if not command[0]:
        raise SystemExit(f"{work.service}: the settings name no program for {kind}")
    turn = [part.replace("{job}", kind) for part in place.get("turn", [])] if work.job.get("waits", True) else []
    environment = environment_for(work)
    for source, target in pairs:
        began = time.time()
        target.mkdir(parents=True, exist_ok=True)
        (target / "times.json").unlink(missing_ok=True)
        filled = target / "job"
        filled.mkdir(exist_ok=True)
        request = request_for(kind, work.job, source)
        for path in source.rglob("*"):
            if path.is_file():
                copy = filled / path.relative_to(source)
                copy.parent.mkdir(parents=True, exist_ok=True)
                copy.write_bytes(path.read_bytes())
        (filled / "request.json").write_text(json.dumps(request), encoding="utf-8")
        done = subprocess.run([*turn, *command, str(filled), str(target)], env=environment,
                              cwd=place.get("turn_folder"))
        if done.returncode:
            raise SystemExit(f"{kind} failed on this computer with exit {done.returncode}; its message is above")
        times = target / "times.json"
        worked = sum(json.loads(times.read_text(encoding="utf-8")).values()) if times.exists() else time.time() - began
        receipt(work, source, target, request, began, 0.0, worked_seconds=round(worked, 1))
