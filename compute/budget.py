import contextlib
import datetime
import json
import os
import pathlib
import random
import time
import uuid

from marks import Mark, remove, running


NOTICED = 300


class OverCap(SystemExit):
    pass


def month():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m")


def hourly(size, rates):
    gpu = rates[size["rate"]] if size.get("gpu") else 0.0
    return gpu + size["cores"] * rates["cpu_hour_cost"] + size["memory_gib"] * rates["mem_gib_hour_cost"]


def worst(size, calls, rates):
    return calls * (size["minutes"] * 60 + size.get("start_minutes", 10) * 60) / 3600 * hourly(size, rates)


class Ledger:
    def __init__(self, path, cap):
        if not isinstance(cap, (int, float)) or isinstance(cap, bool) or not 0 <= cap < float("inf"):
            raise SystemExit("the monthly cap must be a number of dollars")
        self.path, self.cap = pathlib.Path(path), float(cap)
        self.marks, self.mine = self.path.with_name(self.path.name + ".running"), {}
        self.marks.mkdir(parents=True, exist_ok=True)

    def _locked(self, action):
        guard, until, holder = self.path.with_name(self.path.name + ".lock"), time.monotonic() + 30, None
        while True:
            try:
                handle = os.open(guard, os.O_CREAT | os.O_EXCL)
                break
            except (FileExistsError, PermissionError):
                with contextlib.suppress(OSError):
                    if (now := guard.stat().st_mtime_ns) != holder:
                        until, holder = time.monotonic() + 30, now
                if time.monotonic() > until:
                    raise SystemExit(f"{guard} is held; if no job is starting, delete it")
                time.sleep(random.uniform(0.01, 0.05))
        try:
            return action()
        finally:
            os.close(handle)
            remove(guard)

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
        mine, others = 0.0, 0.0
        for ticket, job in self._jobs().items():
            if job["month"] == month() and ticket not in without:
                if job.get("service", service) == service:
                    mine += job["dollars"]
                else:
                    others += job["dollars"]
        return max(mine, billed) + others

    def _full(self, going, kind, service, places, most, of_kind):
        here = [job for job in going.values() if job.get("service", service) == service]
        alike = [job for job in here if job["kind"] == kind]
        return any(limit and jobs and sum(job.get("places", 1) for job in jobs) + places > limit
                   for jobs, limit in ((here, most), (alike, of_kind)))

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
            going = {} if most is None else {ticket: job for ticket, job in self._jobs().items()
                                             if job.get("held") and running(self.marks / ticket)}
            if self._full(going, kind, service, places, most, of_kind):
                return None
            used = self.spent(service, billed)
            if used + dollars > self.cap:
                if going and self.spent(service, billed, going) + dollars <= self.cap:
                    return None
                raise OverCap(f"refused: {kind} could cost ${dollars:.2f}; ${used:.2f} of this month's "
                              f"${self.cap:.2f} is used or held")
            ticket = uuid.uuid4().hex
            self.mine[ticket] = Mark(self.marks / ticket)
            self._append({"id": ticket, "month": month(), "kind": kind, "service": service,
                          "dollars": round(dollars, 6), "places": places, "held": True,
                          "began": round(time.time()), "hour": round(hour, 6)})
            return ticket

        size = 0
        while not (ticket := self._locked(action)):
            until = time.monotonic() + 20
            while self.path.stat().st_size == size and time.monotonic() < until:
                time.sleep(random.uniform(0.2, 0.6))
        return ticket

    def settle(self, ticket, dollars):
        self._locked(lambda: self._append({"id": ticket, "dollars": round(dollars, 6), "held": False}))
        if mark := self.mine.pop(ticket, None):
            mark.release()
