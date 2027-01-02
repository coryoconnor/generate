import contextlib
import os
import pathlib
import sys
import threading
import time

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[3] / "compute"))
import budget
import serve
import sessions

path = pathlib.Path(sys.argv[1]).resolve()


def woken():
    folder, asked = path.parent / "runner", []
    folder.mkdir(parents=True)
    alive, serve.SECOND_LOOK, serve.one = folder / "alive", 1, asked.append
    alive.write_text("")
    (folder / "1.ask").write_text("[]")
    os.utime(alive, (1, 1))
    threading.Timer(0.3, alive.touch).start()
    threading.Timer(2, (folder / "stop").touch).start()
    serve.serve(folder, [])
    (folder / "stop").unlink()
    os.utime(alive, (1, 1))
    serve.serve(folder, [])
    alive.unlink()
    try:
        serve.main(folder)
    except FileNotFoundError:
        print(f"{len(asked)} job after a sleep, then over, {budget.stopping.is_set()}", end="")


def late():
    closed = []

    def serving(folder, going):
        def add():
            while not budget.stopping.is_set():
                time.sleep(0.01)
            time.sleep(0.3)
            sessions.shared.running.append((contextlib.closing(held), "late"))

        held = type("Held", (), {"close": lambda self: closed.append(1)})()
        going.append(threading.Thread(target=add))
        going[0].start()
        raise KeyboardInterrupt

    serve.serve = serving
    serve.main(path.parent)
    print(f"{len(closed)} closed", end="")


def opening():
    @contextlib.contextmanager
    def opened(name):
        if name == "two":
            budget.stopping.set()
        yield name
        print(f"{name} closed, ", end="")

    held = sessions.Sessions()
    held.call("one", lambda: opened("one"), TimeoutError, (), "a session")
    try:
        held.call("two", lambda: opened("two"), TimeoutError, (), "a session")
    except SystemExit as stopped:
        print(f"{stopped}, ", end="")
    held.close()


def told():
    errors, budget.AGAIN = iter(range(9)), 0.01

    def bill():
        if (number := next(errors)) < 8:
            raise ConnectionError(f"request {number}\nfailed")

    budget.insisted(bill, budget.AGAIN)


def closing():
    held = sessions.Sessions()
    for name in ("one", "two", "three"):
        one = type("Held", (), {"close": lambda self, name=name: closed(name)})()
        held.running.append((contextlib.closing(one), f"session {name}"))
    held.close()


def alone():
    @contextlib.contextmanager
    def opened():
        yield "open"
        raise ConnectionError("no network")

    work = type("Work", (), {"tool": "shape", "service": "rival"})()
    try:
        with sessions.started(work, opened, TimeoutError, (), "its page shows"):
            pass
    except SystemExit as stopped:
        print(stopped, end="")


def closed(name):
    if name == "three":
        raise ConnectionError("no network")
    print(f"{name} closed", end=", ")


{"told": told, "alone": alone, "closing": closing, "woken": woken, "late": late, "opening": opening}[sys.argv[2]]()
