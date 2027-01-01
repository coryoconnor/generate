import contextlib
import os
import pathlib
import subprocess
import sys
from unittest.mock import MagicMock

Image = MagicMock()
enable_output = contextlib.nullcontext
RATES = {"gpu_hour_cost_small": 1.0, "cpu_hour_cost": 0.1, "mem_gib_hour_cost": 0.01}


def is_local():
    return True


class exception:
    class ResourceExhaustedError(Exception):
        pass

    class NotFoundError(Exception):
        pass


class Volume:
    @staticmethod
    def from_name(name, create_if_missing=False):
        volume = Volume()
        volume.root = pathlib.Path(os.environ.get("FAKE_VOLUMES", "build"), name)
        return volume

    def read_only(self):
        return self

    def batch_upload(self):
        return contextlib.nullcontext(self)

    def put_file(self, path, name):
        kept = self.root / name.lstrip("/")
        if kept.exists():
            raise FileExistsError(name)
        kept.parent.mkdir(parents=True, exist_ok=True)
        kept.write_bytes(pathlib.Path(path).read_bytes())

    def read_file(self, name):
        if not (self.root / name).exists():
            raise exception.NotFoundError(name)
        yield (self.root / name).read_bytes()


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
                def swapped(command, **options):
                    return original([sys.executable, os.environ["FAKE_WORKER"], *command], **options)

                subprocess.run = swapped
                try:
                    return function(given, files)
                finally:
                    subprocess.run = original

            function.remote = remote
            return function

        return wrap
