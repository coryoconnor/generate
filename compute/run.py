import argparse
import json
import pathlib
import sys

import desktop
from common import request_for

KINDS = ("paint", "shape", "finish", "preview")


def settings_from(path):
    path = pathlib.Path(path).resolve()
    value = json.loads(path.read_text(encoding="utf-8"))
    local = path.with_name("local.json")
    if local.exists():
        for name, fields in json.loads(local.read_text(encoding="utf-8")).items():
            value["services"].setdefault(name, {}).update(fields)
    return value


def main():
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8")
    parser = argparse.ArgumentParser(prog="run.py")
    parser.add_argument("kind", choices=KINDS)
    parser.add_argument("--settings", required=True)
    parser.add_argument("folders", nargs="+", metavar="IN=OUT")
    given = parser.parse_args()
    settings = settings_from(given.settings)
    job = settings["jobs"][given.kind]
    pairs = [tuple(pathlib.Path(part).resolve() for part in folder.split("=", 1)) for folder in given.folders]
    for source, _ in pairs:
        request_for(job, source)
    service = settings["services"][job["service"]]
    if job["service"] == "desktop":
        desktop.run(given.kind, job, service, pairs)
    elif job["service"] == "modal":
        import cloud

        cloud.run(given.kind, job, service, pairs, settings["cap"]["dollars_a_month"],
                  pathlib.Path(service["ledger"]).expanduser())
    else:
        raise SystemExit(f"{job['service']}: no such service")


if __name__ == "__main__":
    sys.exit(main())
