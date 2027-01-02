import json
import os
import pathlib
import subprocess
import sys
import threading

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

    alive = path.with_name("alive")
    alive.parent.mkdir(parents=True)
    alive.write_text("")
    os.utime(alive, (1, 1))
    threading.Timer(0.3, alive.touch).start()
    woken = serve.quiet(alive, 1)
    os.utime(alive, (1, 1))
    print(f"{woken} after a sleep, {serve.quiet(alive, 0)} when gone", end="")
    raise SystemExit
if sys.argv[3] == "opening":
    import contextlib

    import sessions

    @contextlib.contextmanager
    def opened():
        budget.stopping.set()
        yield "open"
        print("closed, ", end="")

    try:
        sessions.Sessions().call("one", opened, TimeoutError, ())
    except SystemExit as stopped:
        print(stopped, end="")
    raise SystemExit
if sys.argv[3] == "offline":
    bills = iter([3, ConnectionError("no network"), 4])

    def bill():
        if isinstance(answer := next(bills), Exception):
            raise answer
        return answer

    print(f"{budget.insisted(bill, 0)}, then {budget.insisted(bill, 0)}", end="")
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
