import json
import pathlib
import sys

source, target = map(pathlib.Path, sys.argv[-2:])
request = json.loads((source / "request.json").read_text(encoding="utf-8"))
if request.get("fail"):
    raise SystemExit("the job failed")
target.mkdir(parents=True, exist_ok=True)
(target / "made.txt").write_text(json.dumps([request["items"], request["models"]], sort_keys=True), encoding="utf-8")
(target / "command.txt").write_text("\n".join(sys.argv[1:-2]), encoding="utf-8")
