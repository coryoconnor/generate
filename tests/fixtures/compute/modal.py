import contextlib
import os
import subprocess
import sys
from unittest.mock import MagicMock

Image, Volume = MagicMock(), MagicMock()
enable_output = contextlib.nullcontext
RATES = {"gpu_hour_cost_small": 1.0, "cpu_hour_cost": 0.1, "mem_gib_hour_cost": 0.01}


def is_local():
    return True


class Workspace:
    @staticmethod
    def from_context():
        workspace = MagicMock()
        workspace.billing.rates.return_value = RATES
        workspace.billing.summary.return_value.metered_cost = os.environ.get("FAKE_BILLED", "0")
        return workspace


class App:
    def __init__(self, _):
        pass

    def run(self):
        return contextlib.nullcontext()

    def function(self, **_):
        def wrap(function):
            original = subprocess.run

            def remote(files):
                def swapped(command, **options):
                    return original([sys.executable, os.environ["FAKE_WORKER"], *command], **options)

                subprocess.run = swapped
                try:
                    return function(files)
                finally:
                    subprocess.run = original

            function.remote = remote
            return function

        return wrap
