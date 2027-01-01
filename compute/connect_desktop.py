import json
import os
import pathlib
import subprocess
import time

from common import receipt, request_for

JOBS = pathlib.Path(__file__).resolve().parent / "jobs"


def run(work, pairs):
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
