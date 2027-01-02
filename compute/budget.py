import datetime
import json
import pathlib
import random
import threading
import time
import uuid

from marks import Mark, alone, remove, running

NOTICED, AGAIN, stopping = 300, 20, threading.Event()


class OverCap(SystemExit):
    pass


def month():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m")


def hourly(size, rates):
    gpu = rates[size["rate"]] if size.get("gpu") else 0.0
    return gpu + size["cores"] * rates["cpu_hour_cost"] + size["memory_gib"] * rates["mem_gib_hour_cost"]


def worst(size, calls, rates):
    return calls * (size["minutes"] * 60 + size.get("start_minutes", 10) * 60) / 3600 * hourly(size, rates)


def pause(seconds):
    if stopping.wait(seconds):
        raise SystemExit("stopped before it started")


def tell(kind, text, said={}):
    if time.monotonic() - said.get(kind, -60) >= 60:
        said[kind] = time.monotonic()
        print("waiting: " + " ".join(text.split())[:300], flush=True)


def insisted(ask, wait, patience=3600):
    until = time.monotonic() + patience
    while True:
        try:
            return ask()
        except Exception as error:
            if time.monotonic() > until:
                raise
            tell("bill", f"the bill cannot be read, so new jobs try again for up to an hour: {error}")
            pause(wait)


class Ledger:
    def __init__(self, path, cap):
        if not isinstance(cap, (int, float)) or isinstance(cap, bool) or not 0 <= cap < float("inf"):
            raise SystemExit("the monthly cap must be a number of dollars")
        self.path, self.cap = pathlib.Path(path), float(cap)
        self.marks, self.mine = self.path.with_name(self.path.name + ".running"), {}
        self.marks.mkdir(parents=True, exist_ok=True)

    def _locked(self, action):
        return alone(self.path.with_name(self.path.name + ".lock"), self.marks / "clearing", action)

    def _append(self, record):
        with self.path.open("a", encoding="utf-8") as out:
            out.write(json.dumps(record) + "\n")

    def _jobs(self):
        lines = self.path.read_text(encoding="utf-8").splitlines() if self.path.exists() else []
        jobs = {}
        for record in map(json.loads, filter(None, lines)):
            jobs.setdefault(record["id"], {}).update(record)
        return jobs

    def spent(self, service, billed, without=()):
        mine, held, others = 0.0, 0.0, 0.0
        for ticket, job in self._jobs().items():
            if job["month"] == month() and ticket not in without:
                if job.get("service", service) != service:
                    others += job["dollars"]
                elif job.get("held"):
                    held += job["dollars"]
                else:
                    mine += job["dollars"]
        return max(mine, billed) + held + others

    def _full(self, going, kind, service, places, most, of_kind):
        here = [job for job in going.values() if job.get("service", service) == service]
        alike = [job for job in here if job["kind"] == kind]
        return any(limit and jobs and sum(job.get("places", 1) for job in jobs) + places > limit
                   for jobs, limit in ((here, most), (alike, of_kind)))

    def _going(self):
        return {ticket: job for ticket, job in self._jobs().items()
                if job.get("held") and running(self.marks / ticket)}

    def _recover(self):
        for ticket, job in self._jobs().items():
            mark = self.marks / ticket
            if job.get("held") and job.get("hour") and mark.exists() and not running(mark):
                lasted = mark.stat().st_mtime - job["began"] + NOTICED
                self._append({"id": ticket, "held": False, "cut_off": True,
                              "dollars": round(min(job["dollars"], lasted / 3600 * job["hour"]), 6)})
                remove(mark)

    def reserve(self, kind, service, dollars, billed, places=1, most=None, of_kind=None, hour=0.0):
        def action():
            nonlocal size
            size = self.path.stat().st_size if self.path.exists() else 0
            self._recover()
            going = {} if most is None else self._going()
            if self._full(going, kind, service, places, most, of_kind):
                return None
            used = self.spent(service, bill)
            if used + dollars > self.cap:
                if going and self.spent(service, bill, going) + dollars <= self.cap:
                    return None
                raise OverCap(f"refused: {kind} could cost ${dollars:.2f}; ${used:.2f} of this month's "
                              f"${self.cap:.2f} is used or held")
            ticket = uuid.uuid4().hex
            self.mine[ticket] = Mark(self.marks / ticket)
            self._append({"id": ticket, "month": month(), "kind": kind, "service": service,
                          "dollars": round(dollars, 6), "places": places, "held": True,
                          "began": round(time.time()), "hour": round(hour, 6)})
            return ticket

        def looks_full():
            try:
                return self._full(self._going(), kind, service, places, most, of_kind)
            except (OSError, ValueError):
                return True

        size, bill = 0, billed()
        pause(0)
        while not (ticket := self._locked(action)):
            until = time.monotonic() + AGAIN
            while time.monotonic() < until:
                seen, size = size, self.path.stat().st_size
                if size != seen and not looks_full():
                    break
                pause(random.uniform(0.2, 0.6))
            bill = insisted(billed, AGAIN)
        return ticket

    def settle(self, ticket, dollars):
        self._locked(lambda: self._append({"id": ticket, "dollars": round(dollars, 6), "held": False}))
        if mark := self.mine.pop(ticket, None):
            mark.release()
