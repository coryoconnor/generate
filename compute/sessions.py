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


class Sessions:
    def __init__(self):
        self.guard, self.locks, self.calls, self.running = threading.Lock(), {}, {}, []

    def call(self, name, opened, busy, waits):
        with self.guard:
            lock = self.locks.setdefault(name, threading.Lock())
        with lock:
            pause(0)
            if name not in self.calls:
                running, call = begun(opened, busy, waits)
                if stopping.is_set():
                    running.__exit__(None, None, None)
                    pause(0)
                self.running.append(running)
                self.calls[name] = call
            return self.calls[name]

    def drop(self, name, call):
        with self.locks[name]:
            if self.calls.get(name) is call:
                del self.calls[name]

    def close(self):
        while self.running:
            try:
                self.running.pop().__exit__(None, None, None)
            except Exception as error:
                print(f"a session could not be closed: {error}", file=sys.stderr, flush=True)


shared = None


@contextlib.contextmanager
def started(work, opened, busy, waits):
    if shared:
        name = json.dumps([work.service, work.tool, work.job["size"]], sort_keys=True)
        call = shared.call(name, opened, busy, waits)
        yield call, lambda: shared.drop(name, call)
        return
    running, call = begun(opened, busy, waits)
    with contextlib.ExitStack() as stack:
        stack.push(running)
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
