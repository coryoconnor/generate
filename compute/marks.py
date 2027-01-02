import contextlib
import os
import random
import threading
import time

if os.name == "nt":
    import msvcrt
else:
    import fcntl

ABANDONED = 30


def claim(path, flags=0):
    handle = os.open(path, os.O_RDWR | flags)
    try:
        if os.name == "nt":
            msvcrt.locking(handle, msvcrt.LK_NBLCK, 1)
        else:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        os.close(handle)
        return None
    return handle


def running(path):
    try:
        handle = claim(path)
    except OSError:
        return path.exists()
    if handle is None:
        return True
    os.close(handle)
    return False


def remove(path):
    for _ in range(100):
        try:
            return path.unlink(missing_ok=True)
        except PermissionError:
            time.sleep(0.02)


def clear(guard, seen, clearing):
    if handle := claim(clearing, os.O_CREAT):
        try:
            time.sleep(1)
            if guard.stat().st_mtime_ns == seen:
                remove(guard)
        finally:
            os.close(handle)


def alone(guard, clearing, action):
    until, holder = time.monotonic() + ABANDONED + 5, None
    while True:
        try:
            handle = os.open(guard, os.O_CREAT | os.O_EXCL)
            break
        except (FileExistsError, PermissionError):
            with contextlib.suppress(OSError):
                if (now := guard.stat().st_mtime_ns) != holder:
                    until, holder = time.monotonic() + ABANDONED + 5, now
                if time.time_ns() - now > ABANDONED * 10**9:
                    clear(guard, now, clearing)
            if time.monotonic() > until:
                raise SystemExit(f"{guard} is held; if no job is starting, delete it")
            time.sleep(random.uniform(0.01, 0.05))
    try:
        return action()
    finally:
        os.close(handle)
        remove(guard)


class Mark:
    def __init__(self, path):
        self.path, self.handle, self.over = path, claim(path, os.O_CREAT), threading.Event()
        threading.Thread(target=self._show, daemon=True).start()

    def _show(self):
        while not self.over.wait(20):
            with contextlib.suppress(OSError):
                os.utime(self.path)

    def release(self):
        self.over.set()
        os.close(self.handle)
        remove(self.path)
