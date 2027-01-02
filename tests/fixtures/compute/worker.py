import json
import pathlib
import sys
import time

source, target = map(pathlib.Path, sys.argv[-2:])
request = json.loads((source / "request.json").read_text(encoding="utf-8"))
if any((folder / "refuse-to-run").exists() for folder in target.parents) or request.get("fail") or any(item.get("fail") for item in request["items"]):
    raise SystemExit("the job failed")


def note(item, word):
    if item.get("log"):
        with open(item["log"], "a", encoding="utf-8") as log:
            log.write(f"{word} {item['name']}\n")


for item in request["items"]:
    note(item, "start")
    if item.get("needs") and not pathlib.Path(item["needs"]).exists():
        raise SystemExit(f"{item['needs']} is not there")
    until = time.monotonic() + 60
    while item.get("until") and not pathlib.Path(item["until"]).exists():
        if time.monotonic() > until:
            raise SystemExit("nobody else went on")
        time.sleep(0.02)
    time.sleep(item.get("linger", 0))
target.mkdir(parents=True, exist_ok=True)
(target / "made.txt").write_text(json.dumps([request["items"], request["models"]], sort_keys=True), encoding="utf-8")
(target / "command.txt").write_text("\n".join(sys.argv[1:-2]), encoding="utf-8")
for item in request["items"]:
    if item.get("copies"):
        (target / f"{item['name']}.glb").write_bytes(pathlib.Path(item["copies"]).read_bytes())
    if item.get("leaves"):
        pathlib.Path(item["leaves"]).write_text("here", encoding="utf-8")
    note(item, "end")
