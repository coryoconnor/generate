import json
import pathlib
import sys
import time

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[3] / "compute"))
from marks import alone

source, target = map(pathlib.Path, sys.argv[-2:])
request = json.loads((source / "request.json").read_text(encoding="utf-8"))
if any((folder / "refuse-to-run").exists() for folder in target.parents) or request.get("fail") or any(item.get("fail") for item in request["items"]):
    raise SystemExit("the job failed")


def note(item, word):
    def write():
        with log.open("a", encoding="utf-8") as out:
            out.write(f"{word} {item['name']}\n")

    if item.get("log"):
        log = pathlib.Path(item["log"])
        alone(log.with_suffix(".lock"), log.with_suffix(".clearing"), write)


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
