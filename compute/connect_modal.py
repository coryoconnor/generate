import contextlib
import json
import os

import cloud


def run(work, pairs):
    os.environ["COMPUTE_PLAN"] = json.dumps({"volume": work.place["volume"], "tool": work.tool,
                                             "size": work.job["size"]})
    import modal
    import rented

    @contextlib.contextmanager
    def opened():
        with modal.enable_output(), rented.app.run():
            yield rented.work.remote

    def prices():
        billing = modal.Workspace.from_context().billing
        rates = {name: float(value) for name, value in dict(billing.rates()).items()}
        return rates, float(billing.summary().metered_cost)

    cloud.run(work, pairs, prices, opened, modal.exception.ResourceExhaustedError)
