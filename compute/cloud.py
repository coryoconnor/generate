import concurrent.futures
import contextlib
import json
import pathlib
import threading
import time

import budget
from common import receipt, request_for


AN_HOUR = (5, 15, 30, *[60] * 60)


def patiently(action, busy, waits=(5, 15, 30, 60)):
    for wait in waits:
        try:
            return action()
        except busy:
            print(f"the service is busy; trying again in {wait} s", flush=True)
            time.sleep(wait)
    return action()


def begun(opened, busy, waits):
    def begin():
        running = opened()
        return running, running.__enter__()

    return patiently(begin, busy, waits)


class Sessions:
    def __init__(self):
        self.guard, self.calls, self.running = threading.Lock(), {}, []

    def call(self, name, opened, busy, waits):
        with self.guard:
            if name not in self.calls:
                running, self.calls[name] = begun(opened, busy, waits)
                self.running.append(running)
            return self.calls[name]

    def drop(self, name, call):
        with self.guard:
            if self.calls.get(name) is call:
                del self.calls[name]

    def close(self):
        while self.running:
            self.running.pop().__exit__(None, None, None)


sessions = None


@contextlib.contextmanager
def started(work, opened, busy, waits):
    if sessions:
        name = json.dumps([work.service, work.tool, work.job["size"]], sort_keys=True)
        call = sessions.call(name, opened, busy, waits)
        yield call, lambda: sessions.drop(name, call)
        return
    running, call = begun(opened, busy, waits)
    with contextlib.ExitStack() as stack:
        stack.push(running)
        yield call, lambda: None


def together(work, jobs):
    return min(jobs, work.job["size"].get("at_once", 1), work.at_once(10) or jobs)


def widest(work, jobs):
    most = work.at_once(10)
    return min(most, work.job["size"].get("at_once", most)) if sessions else together(work, jobs)


def run(work, pairs, prices, opened, busy):
    most = work.at_once(10)
    waits = AN_HOUR if most else (5, 15, 30, 60)
    rates, billed = patiently(prices, busy, waits)
    size, command = work.job["size"], work.command("/jobs")
    ledger = budget.Ledger(pathlib.Path(work.place["ledger"]).expanduser(), work.cap["dollars_a_month"])
    ticket = ledger.reserve(work.kind, work.service, budget.worst(size, len(pairs), rates), billed,
                            together(work, len(pairs)), most, size.get("at_once"),
                            budget.hourly(size, rates) * len(pairs))
    price, asked, dollars, failed = budget.hourly(size, rates), time.time(), 0.0, []

    def send(call, pair):
        source, target = pair
        files = {path.relative_to(source).as_posix(): path.read_bytes() for path in source.rglob("*") if path.is_file()}
        request = request_for(work.kind, work.job, source)
        files["request.json"] = json.dumps(request).encode()
        answer = patiently(lambda: call(command, files), busy, waits) if most else call(command, files)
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
        with started(work, opened, busy, waits) as (call, drop):
            ready = True
            print(f"ready after {time.time() - asked:.0f} s", flush=True)
            with concurrent.futures.ThreadPoolExecutor(len(pairs)) as pool:
                for future in concurrent.futures.as_completed([pool.submit(send, call, pair) for pair in pairs]):
                    try:
                        dollars += future.result()
                    except Exception as error:
                        failed.append(str(error))
                        drop()
                        dollars += (time.time() - asked) / 3600 * price
        ready = False
    finally:
        if not ready:
            ledger.settle(ticket, dollars)
    if failed:
        raise SystemExit("\n".join(failed))
