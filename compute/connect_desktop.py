import glob
import json
import os
import pathlib
import shutil
import subprocess
import tempfile
import time

import budget
from common import receipt, request_for

JOBS = pathlib.Path(__file__).resolve().parent / "jobs"

COMFY, TRELLIS = ("COMFY_HOME", "COMFY_PYTHON"), ("TRELLIS_HOME", "TRELLIS_WEIGHTS")
NEEDS = {"flux": COMFY, "stable-audio": COMFY, "trellis": TRELLIS}
MODELS = {"flux": (["image"], ["text"], ["pixels"], ["family"]), "stable-audio": (["text"], ["short", "long"])}
ELSEWHERE = ("--base-directory", "--extra-model-paths-config")


def unfound(work, environment):
    home, models = pathlib.Path(environment["COMFY_HOME"]), work.job.get("models", {})
    elsewhere = (home / "extra_model_paths.yaml").exists() or any(
        option in environment.get("COMFY_ARGUMENTS", "") for option in ELSEWHERE)
    for roles in MODELS[work.tool]:
        names = [models[role] for role in roles if models.get(role)]
        if not names:
            yield f"the settings name no `{roles[0]}` model for {work.kind}"
        elif roles != ["family"] and not elsewhere and not any(
                path.is_file() for name in names for path in (home / "models").glob(f"*/{glob.escape(name)}")):
            yield f"ComfyUI has no model {' or '.join(names)}"


def missing(work):
    place, needs = work.place, NEEDS.get(work.tool, ())
    environment = {**os.environ, **place.get("environment", {})}
    program = work.command(JOBS, place.get("blender"), place.get("python", {}).get(work.kind))[0]
    turn = place.get("turn", [])[:1] if work.job.get("waits", True) else []
    started = os.environ if os.name == "nt" else environment
    programs = [(name, started) for name in [program, *turn] if name]
    if needs == COMFY and environment.get("COMFY_PYTHON"):
        programs.append((environment["COMFY_PYTHON"], environment))
    lacks = [f"set {name}" for name in needs if not environment.get(name)]
    if not program:
        lacks.append(f"the settings name no program for {work.kind}")
    lacks += [f"there is no program {name}" for name, where in programs if not shutil.which(name, path=where.get("PATH"))]
    lacks += [f"{name} names no folder" for name in needs
              if name.endswith("_HOME") and environment.get(name) and not pathlib.Path(environment[name]).is_dir()]
    return lacks or (list(unfound(work, environment)) if needs == COMFY else [])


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
    environment = {**os.environ, **place.get("environment", {})}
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
