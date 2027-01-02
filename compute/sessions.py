import contextlib
import json
import sys
import threading
import time

from budget import pause, stopping, tell

AN_HOUR = (5, 15, 30, *[60] * 60)


def patiently(action, busy, waits=(5, 15, 30, 60)):
    for wait in waits:
        try:
            return action()
        except busy:
            tell("busy", f"the service is busy; trying again in {wait} s")
            pause(wait)
    return action()


def begun(opened, busy, waits):
    def begin():
        running = opened()
        return running, running.__enter__()

    return patiently(begin, busy, waits)


def shut(running, about, *given):
    try:
        running.__exit__(*given or (None, None, None))
    except Exception as error:
        why = " ".join(str(error).split())[:200]
        return f"{about} could not be closed and may still cost money ({why})"


def warn(problem):
    if problem:
        print("at the end: " + problem, flush=True)


class Sessions:
    def __init__(self):
        self.guard, self.locks, self.calls, self.running = threading.Lock(), {}, {}, []

    def call(self, name, opened, busy, waits, about):
        with self.guard:
            lock = self.locks.setdefault(name, threading.Lock())
        with lock:
            pause(0)
            if name not in self.calls:
                running, call = begun(opened, busy, waits)
                if stopping.is_set():
                    warn(shut(running, about))
                    pause(0)
                self.running.append((running, about))
                self.calls[name] = call
            return self.calls[name]

    def drop(self, name, call):
        with self.locks[name]:
            if self.calls.get(name) is call:
                del self.calls[name]

    def close(self):
        while self.running:
            warn(shut(*self.running.pop()))


shared = None


@contextlib.contextmanager
def started(work, opened, busy, waits, look):
    about = f"the rented session for {work.tool} on {work.service}, which {look},"
    if shared:
        name = json.dumps([work.service, work.tool, work.job["size"]], sort_keys=True)
        call = shared.call(name, opened, busy, waits, about)
        yield call, lambda: shared.drop(name, call)
        return
    running, call = begun(opened, busy, waits)

    def leave(*given):
        if problem := shut(running, about, *given):
            if given[0] is None:
                raise SystemExit(problem)
            print(problem, file=sys.stderr, flush=True)

    with contextlib.ExitStack() as stack:
        stack.push(leave)
        yield call, lambda: None


class Quote:
    def __init__(self, prices, busy, waits):
        self.ask, self.lock, self.at = lambda: patiently(prices, busy, waits), threading.Lock(), 0.0
        self.rates, self.billed = None, None

    def now(self):
        with self.lock:
            if self.rates is None or time.monotonic() - self.at > 60:
                (self.rates, self.billed), self.at = self.ask(), time.monotonic()
            return self.rates, self.billed


quotes = {}
