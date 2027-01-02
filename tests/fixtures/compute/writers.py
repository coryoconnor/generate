import json
import os
import pathlib
import subprocess
import sys
import threading
import time

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[3] / "compute"))
import budget

path, writers = pathlib.Path(sys.argv[1]).resolve(), int(sys.argv[2])
if sys.argv[3] == "cut":
    code = ("import sys, budget; budget.Ledger(sys.argv[1], 5).reserve('paint', 'rival', 4, lambda: 0, hour=2); "
            "print('held', flush=True); sys.stdin.read()")
    other = subprocess.Popen([sys.executable, "-B", "-c", code, str(path)], cwd=str(pathlib.Path(budget.__file__).parent),
                             stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    other.stdout.readline()
    ledger, said = budget.Ledger(path, 5), "not refused"
    try:
        ledger.reserve("paint", "rival", 4, lambda: 0)
    except budget.OverCap:
        said = "refused"
    other.kill()
    other.wait()
    ledger.reserve("paint", "rival", 4, lambda: 0)
    print(f"{said} while it runs, ${ledger.spent('rival', 0) - 4:.2f} after it is gone, then there is room", end="")
    raise SystemExit
if sys.argv[3] == "billed":
    ledger, held = budget.Ledger(path, 50), 0
    try:
        for _ in range(9):
            held += bool(ledger.reserve("paint", "rival", 5, lambda: 45))
    except budget.OverCap:
        pass
    print(f"{held} held beside the bill", end="")
    raise SystemExit
if sys.argv[3] == "abandoned":
    guard = path.with_name(path.name + ".lock")
    ledger = budget.Ledger(path, 50)
    guard.write_text("")
    os.utime(guard, (1, 1))
    print("went on" if ledger.reserve("paint", "rival", 5, lambda: 0) else "", end="")
    raise SystemExit
if sys.argv[3] == "stopped":
    ledger = budget.Ledger(path, 50)
    ledger.reserve("paint", "rival", 5, lambda: 0, most=1)
    threading.Timer(0.5, budget.stopping.set).start()
    try:
        ledger.reserve("paint", "rival", 5, lambda: 0, most=1)
    except SystemExit as stopped:
        print(stopped, end="")
    raise SystemExit
if sys.argv[3] == "woken":
    import serve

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
    raise SystemExit
if sys.argv[3] == "opening":
    import contextlib

    import sessions

    @contextlib.contextmanager
    def opened(name):
        if name == "two":
            budget.stopping.set()
        yield name
        print(f"{name} closed, ", end="")

    held = sessions.Sessions()
    held.call("one", lambda: opened("one"), TimeoutError, ())
    try:
        held.call("two", lambda: opened("two"), TimeoutError, ())
    except SystemExit as stopped:
        print(f"{stopped}, ", end="")
    held.close()
    raise SystemExit
if sys.argv[3] == "offline":
    bills, budget.AGAIN = iter([0, ConnectionError("no network"), 0]), 1

    def bill():
        if isinstance(answer := next(bills), Exception):
            raise answer
        return answer

    ledger = budget.Ledger(path, 50)
    first = ledger.reserve("paint", "rival", 5, lambda: 0, most=1)
    threading.Timer(0.3, ledger.settle, (first, 1)).start()
    print("held" if ledger.reserve("paint", "rival", 5, bill, most=1) else "", end="")
    raise SystemExit
if sys.argv[3] == "freed":
    ledger, other, looks = budget.Ledger(path, 50), budget.Ledger(path, 50), []
    first, full = other.reserve("paint", "rival", 5, lambda: 0, most=1), ledger._full

    def looked(*given):
        looks.append(full(*given))
        if len(looks) == 2:
            other.settle(first, 1)
            other.settle(second[0], 1)
        return looks[-1]

    ledger._full, second, began = looked, [], time.monotonic()
    threading.Timer(0.3, lambda: second.append(other.reserve("shape", "rival", 5, lambda: 0))).start()
    ledger.reserve("paint", "rival", 5, lambda: 0, most=1)
    print("at once" if time.monotonic() - began < 10 else "late", end="")
    raise SystemExit
rounds = int(sys.argv[3])
if len(sys.argv) > 4:
    ledger = budget.Ledger(path, 100)
    for _ in range(rounds):
        ledger.settle(ledger.reserve("paint", "rival", 1, lambda: 0, most=7), 0.1)
    raise SystemExit
started = [subprocess.Popen([sys.executable, "-B", *sys.argv, "one"]) for _ in range(writers)]
if any(process.wait() for process in started):
    raise SystemExit("a writer failed")
records = [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines()]
now, top = 0, 0
for record in records:
    now += 1 if record["held"] else -1
    top = max(top, now)
settled = [record["dollars"] for record in records if not record["held"]]
marks = len(list(path.with_name(path.name + ".running").iterdir()))
print(f"{len({record['id'] for record in records})} jobs, {len(settled)} settled, ${sum(settled):.2f}, "
      f"{'never' if top <= 7 else top} over 7, {marks} marks", end="")
