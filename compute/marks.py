import contextlib
import os
import threading
import time

if os.name == "nt":
    import msvcrt
else:
    import fcntl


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
