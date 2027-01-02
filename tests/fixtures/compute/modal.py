import contextlib
import os
import pathlib
import subprocess
import sys
import time
from unittest.mock import MagicMock

import sessions

Image = MagicMock()
time.sleep = sessions.pause = lambda _: None
enable_output = contextlib.nullcontext
RATES = {"gpu_hour_cost_small": 1.0, "cpu_hour_cost": 0.1, "mem_gib_hour_cost": 0.01}


def is_local():
    return True


class exception:
    class ResourceExhaustedError(Exception):
        pass


class Volume:
    @staticmethod
    def from_name(name, create_if_missing=False):
        return Volume()

    def read_only(self):
        return self


class Busy(contextlib.nullcontext):
    def __enter__(self):
        raise exception.ResourceExhaustedError("too many starts")


class Workspace:
    @staticmethod
    def from_context():
        busy = os.environ.get("FAKE_RUSH")
        if busy and pathlib.Path(busy).exists():
            pathlib.Path(busy).unlink()
            raise exception.ResourceExhaustedError("too many questions")
        workspace = MagicMock()
        workspace.billing.rates.return_value = RATES
        workspace.billing.summary.return_value.metered_cost = os.environ.get("FAKE_BILLED", "0")
        return workspace


class App:
    def __init__(self, _):
        pass

    def run(self):
        busy = os.environ.get("FAKE_BUSY")
        if busy and pathlib.Path(busy).exists():
            pathlib.Path(busy).unlink()
            return Busy()
        return contextlib.nullcontext()

    def function(self, **_):
        def wrap(function):
            original = subprocess.run

            def remote(given, files):
                full = pathlib.Path(os.environ.get("FAKE_FULL") or "no-such-file")
                if full.exists() and (left := int(full.read_text())):
                    full.write_text(str(left - 1))
                    raise exception.ResourceExhaustedError("no more computers")

                def swapped(command, **options):
                    return original([sys.executable, os.environ["FAKE_WORKER"], *command], **options)

                subprocess.run = swapped
                try:
                    answer = function(given, files)
                    if stray := os.environ.get("FAKE_STRAY"):
                        answer["files"][stray] = b"stray"
                    return answer
                finally:
                    subprocess.run = original

            function.remote = remote
            return function

        return wrap
