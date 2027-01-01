import datetime
import json
import os
import pathlib
import time
import uuid


class OverCap(SystemExit):
    pass


def month(now=None):
    return (now or datetime.datetime.now(datetime.timezone.utc)).strftime("%Y-%m")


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
        self.path.parent.mkdir(parents=True, exist_ok=True)

    def _locked(self, action):
        guard, until = self.path.with_name(self.path.name + ".lock"), time.monotonic() + 30
        while True:
            try:
                handle = os.open(guard, os.O_CREAT | os.O_EXCL)
                break
            except (FileExistsError, PermissionError):
                if time.monotonic() > until:
                    raise SystemExit(f"{guard} is held; if no job is starting, delete it")
                time.sleep(0.05)
        try:
            return action()
        finally:
            os.close(handle)
            guard.unlink()

    def _append(self, record):
        with self.path.open("a", encoding="utf-8") as out:
            out.write(json.dumps(record) + "\n")

    def spent(self, service, billed):
        lines = self.path.read_text(encoding="utf-8").splitlines() if self.path.exists() else []
        jobs = {}
        for record in map(json.loads, filter(None, lines)):
            jobs.setdefault(record["id"], {}).update(record)
        mine, others = 0.0, 0.0
        for job in jobs.values():
            if job["month"] == month():
                if job.get("service", service) == service:
                    mine += job["dollars"]
                else:
                    others += job["dollars"]
        return max(mine, billed) + others

    def reserve(self, kind, service, dollars, billed):
        def action():
            used = self.spent(service, billed)
            if used + dollars > self.cap:
                raise OverCap(f"refused: {kind} could cost ${dollars:.2f}; ${used:.2f} of this month's "
                              f"${self.cap:.2f} is used or held")
            ticket = uuid.uuid4().hex
            self._append({"id": ticket, "month": month(), "kind": kind, "service": service,
                          "dollars": round(dollars, 6), "held": True})
            return ticket

        return self._locked(action)

    def settle(self, ticket, dollars):
        self._locked(lambda: self._append({"id": ticket, "dollars": round(dollars, 6), "held": False}))
