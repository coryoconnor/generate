import json
import pathlib
import sys

source, target = map(pathlib.Path, sys.argv[-2:])
request = json.loads((source / "request.json").read_text(encoding="utf-8"))
if any((folder / "refuse-to-run").exists() for folder in target.parents) or request.get("fail") or any(item.get("fail") for item in request["items"]):
    raise SystemExit("the job failed")
target.mkdir(parents=True, exist_ok=True)
(target / "made.txt").write_text(json.dumps([request["items"], request["models"]], sort_keys=True), encoding="utf-8")
(target / "command.txt").write_text("\n".join(sys.argv[1:-2]), encoding="utf-8")
for item in request["items"]:
    if item.get("copies"):
        (target / f"{item['name']}.glb").write_bytes(pathlib.Path(item["copies"]).read_bytes())
