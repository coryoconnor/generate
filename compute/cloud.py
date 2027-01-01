import concurrent.futures
import contextlib
import json
import os
import time

import budget
from common import receipt, request_for


@contextlib.contextmanager
def started(app, busy, waits=(5, 15, 30, 60)):
    for wait in (*waits, None):
        running = app.run()
        try:
            running.__enter__()
            break
        except busy:
            if wait is None:
                raise
            print(f"the service is busy; trying again in {wait} s", flush=True)
            time.sleep(wait)
    with contextlib.ExitStack() as stack:
        stack.push(running)
        yield


def run(kind, job, service, pairs, cap, ledger_path):
    size = job["size"]
    os.environ["COMPUTE_PLAN"] = json.dumps({"volume": service["volume"], "sizes": {kind: size}})
    import modal
    import rented

    billing = modal.Workspace.from_context().billing
    rates = {name: float(value) for name, value in dict(billing.rates()).items()}
    ledger = budget.Ledger(ledger_path, cap)
    ticket = ledger.reserve(kind, budget.worst(size, len(pairs), rates), float(billing.summary().metered_cost))
    price, asked, dollars, failed = budget.hourly(size, rates), time.time(), 0.0, []

    def send(pair):
        source, target = pair
        files = {path.relative_to(source).as_posix(): path.read_bytes() for path in source.rglob("*") if path.is_file()}
        request = request_for(kind, job, source)
        files["request.json"] = json.dumps(request).encode()
        answer = getattr(rented, kind).remote(files)
        target.mkdir(parents=True, exist_ok=True)
        for name, data in answer["files"].items():
            path = (target / name).resolve()
            if target.resolve() not in path.parents:
                raise SystemExit(f"{name}: outside the output folder")
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        (target / "log.txt").write_text(answer["log"], encoding="utf-8")
        paid = answer["ended"] - answer["started"] + service.get("idle_seconds", 5)
        receipt(source, target, "modal", kind, request, asked, paid / 3600 * price, paid_seconds=round(paid, 1),
                waited_seconds=round(answer["began"] - asked, 1), computer=size.get("gpu") or "processor")
        return paid / 3600 * price

    ready = False
    try:
        with modal.enable_output(), started(rented.app, modal.exception.ResourceExhaustedError):
            ready = True
            print(f"ready after {time.time() - asked:.0f} s", flush=True)
            with concurrent.futures.ThreadPoolExecutor(len(pairs)) as pool:
                for future in concurrent.futures.as_completed([pool.submit(send, pair) for pair in pairs]):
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
