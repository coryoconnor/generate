import json
import pathlib
import subprocess
import sys
import threading
import time
import traceback

import cloud
import run

QUIET, PROGRAMS = 600, threading.Semaphore(50)


def answer(arguments):
    try:
        module, work, pairs = run.prepared(arguments)
        if getattr(module, "TOGETHER", False):
            module.run(work, pairs)
            return True, "", ""
        with PROGRAMS:
            done = subprocess.run([sys.executable, str(pathlib.Path(run.__file__)), *arguments], capture_output=True)
        return done.returncode == 0, done.stdout.decode(errors="replace"), done.stderr.decode(errors="replace")
    except SystemExit as stopped:
        return False, "", str(stopped)
    except Exception:
        return False, "", traceback.format_exc()


def one(path):
    ok, stdout, stderr = answer(json.loads(path.read_text(encoding="utf-8")))
    half = path.with_suffix(".half")
    half.write_text(json.dumps({"ok": ok, "stdout": stdout, "stderr": stderr}), encoding="utf-8")
    half.replace(path.with_suffix(".done"))


def serve(folder):
    going, seen, alive = [], set(), folder / "alive"
    while time.time() - alive.stat().st_mtime < QUIET and not (folder / "stop").exists():
        for path in set(folder.glob("*.ask")) - seen:
            seen.add(path)
            going.append(threading.Thread(target=one, args=(path,)))
            going[-1].start()
        time.sleep(0.1)
    for thread in going:
        thread.join()


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8")
    cloud.sessions = cloud.Sessions()
    try:
        serve(pathlib.Path(sys.argv[1]))
    finally:
        cloud.sessions.close()
