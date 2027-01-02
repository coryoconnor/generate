import argparse
import importlib.util
import os
import pathlib
import re
import sys

from common import loaded, request_for
from tools import KINDS, chosen


def settings_from(path):
    path = pathlib.Path(path).resolve()
    value = loaded(path)
    for part in ("cap", "services", "jobs"):
        if value.get(part) == []:
            value[part] = {}
        if not isinstance(value.get(part), dict):
            raise SystemExit(f"{path} has no `{part}`")
        value[part] = {name: {} if fields == [] else fields for name, fields in value[part].items()}
    local = path.with_name("local.json")
    if local.exists():
        private = loaded(local)
        private.pop("store", None)
        for name, fields in private.items():
            value["services"].setdefault(name, {}).update(fields)
    return value


def folder(text):
    if os.name == "nt":
        text = re.sub(r"^/([a-zA-Z])(?=/|$)", r"\1:", text)
    return pathlib.Path(text).resolve()


def prepared(arguments):
    parser = argparse.ArgumentParser(prog="run.py")
    parser.add_argument("kind", choices=KINDS)
    parser.add_argument("--settings", default=pathlib.Path(__file__).with_name("quick.json"))
    parser.add_argument("--content")
    parser.add_argument("--ready", action="store_true", help="say what is missing, and run nothing")
    parser.add_argument("--shared", action="store_true", help="one of many; wait for a place on the service")
    parser.add_argument("folders", nargs="*", metavar="IN=OUT")
    given = parser.parse_intermixed_args(arguments)
    settings = settings_from(given.settings)
    work = chosen(settings, given.kind, given.content, given.shared)
    pairs = [tuple(map(folder, pair.split("=", 1))) for pair in given.folders]
    if any(len(pair) != 2 for pair in pairs):
        parser.error("give each job as IN=OUT")
    if not pairs and not given.ready:
        parser.error("give each job as IN=OUT")
    for source, _ in pairs:
        request_for(given.kind, work.job, source)
    connector = work.place.get("connector", work.service)
    if not re.fullmatch(r"[a-z_]+", connector) or not importlib.util.find_spec(f"connect_{connector}"):
        raise SystemExit(f"{connector}: no such connector")
    module = importlib.import_module(f"connect_{connector}")
    if given.ready:
        if lacks := module.missing(work) if hasattr(module, "missing") else []:
            raise SystemExit(f"{given.kind} cannot run on {work.service}: " + "\n  ".join(lacks))
        print(f"{given.kind} is ready on {work.service}")
        return None, work, pairs
    return module, work, pairs


def main():
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8")
    module, work, pairs = prepared(sys.argv[1:])
    if module:
        module.run(work, pairs)


if __name__ == "__main__":
    sys.exit(main())
