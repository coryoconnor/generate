import concurrent.futures
import contextlib
import json
import pathlib
import time

import budget
from common import receipt, request_for


def patiently(action, busy, waits=(5, 15, 30, 60)):
    for wait in waits:
        try:
            return action()
        except busy:
            print(f"the service is busy; trying again in {wait} s", flush=True)
            time.sleep(wait)
    return action()


@contextlib.contextmanager
def started(opened, busy):
    def begin():
        running = opened()
        return running, running.__enter__()

    running, call = patiently(begin, busy)
    with contextlib.ExitStack() as stack:
        stack.push(running)
        yield call


def run(work, pairs, prices, opened, busy):
    rates, billed = patiently(prices, busy)
    size, command = work.job["size"], work.command("/jobs")
    ledger = budget.Ledger(pathlib.Path(work.place["ledger"]).expanduser(), work.cap["dollars_a_month"])
    ticket = ledger.reserve(work.kind, work.service, budget.worst(size, len(pairs), rates), billed)
    price, asked, dollars, failed = budget.hourly(size, rates), time.time(), 0.0, []

    def send(call, pair):
        source, target = pair
        files = {path.relative_to(source).as_posix(): path.read_bytes() for path in source.rglob("*") if path.is_file()}
        request = request_for(work.kind, work.job, source)
        files["request.json"] = json.dumps(request).encode()
        answer = call(command, files)
        target.mkdir(parents=True, exist_ok=True)
        for name, data in answer["files"].items():
            path = (target / name).resolve()
            if target.resolve() not in path.parents:
                raise SystemExit(f"{name}: outside the output folder")
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        (target / "log.txt").write_text(answer["log"], encoding="utf-8")
        paid = answer["ended"] - answer["started"] + work.place.get("idle_seconds", 5)
        receipt(work, source, target, request, asked, paid / 3600 * price, paid_seconds=round(paid, 1),
                waited_seconds=round(answer["began"] - asked, 1), computer=size.get("gpu") or "processor")
        return paid / 3600 * price

    ready = False
    try:
        with started(opened, busy) as call:
            ready = True
            print(f"ready after {time.time() - asked:.0f} s", flush=True)
            with concurrent.futures.ThreadPoolExecutor(len(pairs)) as pool:
                for future in concurrent.futures.as_completed([pool.submit(send, call, pair) for pair in pairs]):
                    try:
                        dollars += future.result()
                    except Exception as error:
                        failed.append(str(error))
                        dollars += (time.time() - asked) / 3600 * price
        ready = False
    finally:
        if not ready:
            ledger.settle(ticket, dollars)
    if failed:
        raise SystemExit("\n".join(failed))
