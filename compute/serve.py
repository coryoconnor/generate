import collections
import contextlib
import json
import pathlib
import subprocess
import sys
import threading
import time
import traceback

import budget
import run
import sessions

QUIET, SECOND_LOOK, unsaid = 600, 5, threading.Event()
programs = collections.defaultdict(lambda: threading.Semaphore(50))


def answer(arguments):
    try:
        module, work, pairs = run.prepared(arguments)
        if getattr(module, "TOGETHER", False):
            module.run(work, pairs)
            return True, "", ""
        with programs[work.service]:
            budget.pause(0)
            done = subprocess.run([sys.executable, str(pathlib.Path(run.__file__)), *arguments], capture_output=True)
        return done.returncode == 0, done.stdout.decode(errors="replace"), done.stderr.decode(errors="replace")
    except SystemExit as stopped:
        return False, "", str(stopped)
    except Exception:
        return False, "", traceback.format_exc()


def one(path):
    try:
        ok, stdout, stderr = answer(json.loads(path.read_text(encoding="utf-8")))
        half = path.with_suffix(".half")
        half.write_text(json.dumps({"ok": ok, "stdout": stdout, "stderr": stderr}), encoding="utf-8")
        half.replace(path.with_suffix(".done"))
    except OSError as error:
        print(f"an answer could not be saved: {error}", file=sys.stderr, flush=True)
        unsaid.set()


def quiet(alive):
    def stale():
        return time.time() - alive.stat().st_mtime > QUIET

    return stale() and (time.sleep(SECOND_LOOK) or stale())


def serve(folder, going):
    seen, alive = set(), folder / "alive"
    while not quiet(alive) and not (folder / "stop").exists() and not unsaid.is_set():
        for path in set(folder.glob("*.ask")) - seen:
            seen.add(path)
            going.append(threading.Thread(target=one, args=(path,)))
            going[-1].start()
        time.sleep(0.1)


def main(folder):
    going = []
    sessions.shared = sessions.Sessions()
    try:
        serve(folder, going)
        budget.stopping.set()
        for thread in going:
            thread.join()
    except KeyboardInterrupt:
        pass
    finally:
        budget.stopping.set()
        sessions.shared.close()
        for thread in going:
            with contextlib.suppress(KeyboardInterrupt):
                thread.join()
        sessions.shared.close()


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8")
    place = pathlib.Path(sys.argv[1])
    with (place / "said").open("a", encoding="utf-8", buffering=1) as said, contextlib.redirect_stdout(said):
        main(place)
