import json
import os
import pathlib
import sys
import time


def folders():
    argv = sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else sys.argv[1:]
    source, target = (pathlib.Path(value).resolve() for value in argv[:2])
    target.mkdir(parents=True, exist_ok=True)
    return source, target, json.loads((source / "request.json").read_text(encoding="utf-8"))


def required(name):
    value = os.environ.get(name)
    if not value:
        raise SystemExit(f"set {name}")
    return value


def inside(root, name):
    path = (root / name).resolve()
    if root != path and root not in path.parents:
        raise SystemExit(f"{name}: outside the job folder")
    return path


class Clock:
    def __init__(self, target):
        self.path, self.steps, self.last = target / "times.json", {}, time.monotonic()

    def mark(self, step):
        now = time.monotonic()
        self.steps[step] = round(self.steps.get(step, 0) + now - self.last, 2)
        self.last = now
        self.path.write_text(json.dumps(self.steps, indent=2) + "\n", encoding="utf-8")
        print(f"[{step}] {self.steps[step]} s", flush=True)
