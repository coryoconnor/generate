import argparse
import importlib
import importlib.util
import re
import sys

from run import folder, settings_from


def main():
    parser = argparse.ArgumentParser(prog="keep.py")
    parser.add_argument("verb", choices=("put", "get"))
    parser.add_argument("--settings", required=True)
    parser.add_argument("place")
    parser.add_argument("name")
    parser.add_argument("file")
    given = parser.parse_args()
    place = settings_from(given.settings).get("store", {}).get(given.place)
    if place is None:
        raise SystemExit(f"{given.place}: the settings name no such place to keep files")
    if ".." in given.name or not re.fullmatch(r"(\w[\w.-]*/)*\w[\w.-]*", given.name):
        raise SystemExit(f"{given.name} is not a file name to keep")
    connector = place.get("connector", given.place)
    if not re.fullmatch(r"[a-z_]+", connector) or not importlib.util.find_spec(f"keep_{connector}"):
        raise SystemExit(f"{connector}: no such connector")
    path, keeper = folder(given.file), importlib.import_module(f"keep_{connector}")
    if given.verb == "put":
        keeper.put(place, given.name, path)
        print("kept")
    else:
        print("fetched" if keeper.get(place, given.name, path) else "absent")


if __name__ == "__main__":
    sys.exit(main())
