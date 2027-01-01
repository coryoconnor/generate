import pathlib
import runpy
import shutil
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
from job import Clock, folders, inside


IN_BLENDER = "--" in sys.argv


def written(root):
    return {path: path.stat().st_mtime_ns for path in root.rglob("*")
            if path.is_file() and "__pycache__" not in path.parts}


def run(source, item):
    script, known, paths = inside(source, item["script"]), set(sys.modules), list(sys.path)
    sys.argv = [*([sys.argv[0], "--"] if IN_BLENDER else [str(script)]),
                *(str(value).replace("{root}", source.as_posix()) for value in item.get("arguments", []))]
    sys.path.insert(0, str(script.parent))
    try:
        runpy.run_path(str(script), run_name="__main__")
    except SystemExit as stop:
        if stop.code:
            raise
    finally:
        sys.path[:] = paths
        for name in set(sys.modules) - known:
            where = getattr(sys.modules[name], "__file__", None)
            if where and source in pathlib.Path(where).resolve().parents:
                del sys.modules[name]


def main():
    source, target, request = folders()
    clock, before = Clock(target), written(source)
    for item in request["items"]:
        for folder in item.get("folders", []):
            inside(source, folder).mkdir(parents=True, exist_ok=True)
        run(source, item)
        clock.mark(item["name"])
    made = [path for path, when in written(source).items() if before.get(path) != when]
    if not made:
        raise SystemExit("the script wrote no file under {root}")
    for path in made:
        copy = inside(target, path.relative_to(source))
        copy.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(path, copy)
        print("made", path.relative_to(source).as_posix(), flush=True)


main()
