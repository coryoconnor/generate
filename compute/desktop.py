import json
import os
import pathlib
import subprocess
import time

from common import IN_BLENDER, RUNS, receipt, request_for

HERE = pathlib.Path(__file__).resolve().parent


def run(kind, job, service, pairs):
    script = str(HERE / "jobs" / f"{RUNS.get(kind, kind)}.py")
    command = [service["blender"], "-b", "--factory-startup", "--python-exit-code", "1", "-P", script, "--"] \
        if kind in IN_BLENDER else [service["python"][kind], script]
    turn = [part.replace("{job}", kind) for part in service.get("turn", [])] if job.get("waits", True) else []
    environment = {**os.environ, **service.get("environment", {})}
    for source, target in pairs:
        began = time.time()
        target.mkdir(parents=True, exist_ok=True)
        (target / "times.json").unlink(missing_ok=True)
        filled = target / "job"
        filled.mkdir(exist_ok=True)
        request = request_for(kind, job, source)
        for path in source.rglob("*"):
            if path.is_file():
                copy = filled / path.relative_to(source)
                copy.parent.mkdir(parents=True, exist_ok=True)
                copy.write_bytes(path.read_bytes())
        (filled / "request.json").write_text(json.dumps(request), encoding="utf-8")
        done = subprocess.run([*turn, *command, str(filled), str(target)], env=environment,
                              cwd=service.get("turn_folder"))
        if done.returncode:
            raise SystemExit(f"{kind} failed on this computer with exit {done.returncode}; its message is above")
        times = target / "times.json"
        worked = sum(json.loads(times.read_text(encoding="utf-8")).values()) if times.exists() else time.time() - began
        receipt(source, target, "desktop", kind, request, began, 0.0, worked_seconds=round(worked, 1))
