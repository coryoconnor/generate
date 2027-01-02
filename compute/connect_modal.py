import contextlib
import importlib
import importlib.util
import json
import os
import pathlib
import sys
import threading

import cloud
import sessions

TOGETHER, LOADING = True, threading.Lock()


def missing(work):
    keys = pathlib.Path(os.environ.get("MODAL_CONFIG_PATH", "~/.modal.toml")).expanduser()
    lacks = [f"the service has no `{name}`" for name in ("volume", "ledger") if name not in work.place]
    if "size" not in work.job:
        lacks.append("the job has no `size`")
    if not importlib.util.find_spec("modal"):
        lacks.append("this Python has no `modal` package")
    if not keys.is_file() and not os.environ.get("MODAL_TOKEN_ID"):
        lacks.append("Modal is not signed in on this computer")
    return lacks


def run(work, pairs):
    import modal

    @contextlib.contextmanager
    def opened():
        size = {**work.job["size"], "at_once": cloud.widest(work, len(pairs))}
        with LOADING:
            os.environ["COMPUTE_PLAN"] = json.dumps({"volume": work.place["volume"], "tool": work.tool, "size": size})
            sys.modules.pop("rented", None)
            rented = importlib.import_module("rented")
        with contextlib.nullcontext() if sessions.shared else modal.enable_output(), rented.app.run():
            yield rented.work.remote

    def prices():
        billing = modal.Workspace.from_context().billing
        rates = {name: float(value) for name, value in dict(billing.rates()).items()}
        return rates, float(billing.summary().metered_cost)

    look = "`modal app list` shows as generate-compute and `modal app stop` ends"
    cloud.run(work, pairs, prices, opened, modal.exception.ResourceExhaustedError, look)
