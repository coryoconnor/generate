import hashlib
import json
import pathlib
import re
import time

FILES = {"paint": "references", "shape": "image", "finish": "full", "reshape": "model", "preview": "model",
         "film": "model", "solid": "model", "script": "script", "sound": "audio", "python": "script"}


def unheard(item, models):
    missing = [name for name in (item.get("model"), "text") if not models.get(name)]
    if item.get("model") not in ("long", "short"):
        return "give `model`, `long` or `short`"
    if missing:
        return f"the settings name no `{missing[0]}` model for sound"
    if item.get("audio"):
        return None if 0 < item.get("vary", 0) <= 1 else "give `vary`, above 0 and at most 1"
    return None if 1 <= item.get("seconds", 0) <= 1000 else "give `seconds`, from 1 to 1000"


def unshaped(item):
    if item.get("detail", 1024) not in (1024, 1536):
        return "`detail` is 1024 or 1536"
    return None if item.get("pixels", 2048) in (1024, 2048, 4096) else "`pixels` is 1024, 2048 or 4096"


def unfinished(item):
    if item.get("method", "cut") not in ("cut", "wrap", "wrap-seen"):
        return "`method` is cut, wrap or wrap-seen"
    for name in ("backs", "missing"):
        share = item.get(name, 0)
        if isinstance(share, bool) or not isinstance(share, (int, float)) or not 0 <= share <= 1:
            return f"`{name}` is from 0 to 1"
    if item.get("method", "cut") != "cut" and (item.get("low") or item.get("reach")):
        return f"`{item['method']}` makes its own low model and distances; " \
               "leave out `low` and `reach`, and set a `reach` from the settings to null"
    return None if item.get("metres", 0) > 0 and (item.get("faces") or item.get("low")) else \
        "give `metres`, and `faces` or `low`"


def unfilmed(item):
    if not 0 < item.get("seconds", 6) <= 120:
        return "`seconds` is above 0 and at most 120"
    sides = [item.get("width", 1920), item.get("height", 1080)]
    if not all(isinstance(side, int) and 64 <= side <= 4096 and side % 2 == 0 for side in sides):
        return f"{sides[0]}x{sides[1]}: each side is even, from 64 to 4096"
    if not all(isinstance(item.get(name, 0), (int, float)) for name in ("start", "degrees")):
        return "`start` and `degrees` are numbers"
    rate = item.get("rate", 30)
    return None if isinstance(rate, int) and rate in (24, 25, 30, 50, 60) else "`rate` is 24, 25, 30, 50 or 60"


def wrong(kind, item, source, models):
    named = item.get(FILES[kind], [])
    for name in [*(named if isinstance(named, list) else [named]), *filter(None, [item.get("low")])]:
        path = (source / name).resolve()
        if source.resolve() not in path.parents or not path.is_file():
            return f"no such file in the job folder: {name}"
    if kind not in ("paint", "sound"):
        if not named:
            return f"give `{FILES[kind]}`"
        if kind == "shape":
            return unshaped(item)
        if kind == "film":
            return unfilmed(item)
        if kind == "finish":
            return unfinished(item)
        return "give `steps`" if kind == "reshape" and not item.get("steps") else None
    if not str(item.get("prompt", "")).strip():
        return "the prompt is empty"
    if not isinstance(item.get("seed"), int):
        return "give `seed`, a whole number"
    if kind == "sound":
        return unheard(item, models)
    if len(named) > 10:
        return f"{len(named)} reference pictures; the most is 10"
    sides = [item.get("width"), item.get("height")]
    if not all(isinstance(side, int) and side >= 256 and side % 16 == 0 for side in sides):
        return f"{sides[0]}x{sides[1]}: each side is a multiple of 16, 256 or more"
    return None


def filled(items, job):
    levels = job.get("levels") or {None: {}}
    return [{**job.get("ask", {}), **item, **fields, **({"name": f"{item.get('name', '')}-{level}"} if level else {})}
            for item in items for level, fields in levels.items()]


def loaded(path, hint=""):
    if not path.is_file():
        raise SystemExit(f"there is no {path}{hint}")
    try:
        value = json.loads(path.read_text(encoding="utf-8-sig"))
    except ValueError as error:
        raise SystemExit(f"{path} is not valid JSON: {error}")
    if not isinstance(value, dict):
        raise SystemExit(f"{path} is not a JSON object")
    return value


def request_for(kind, job, source):
    source = pathlib.Path(source)
    request = loaded(source / "request.json", "; docs/compute.md shows one")
    given = request.get("items") or []
    given = [item or {} for item in given] if isinstance(given, list) else [None]
    if not all(isinstance(item, dict) for item in given):
        raise SystemExit(f"{source}: `items` is a list of JSON objects")
    items, names = filled(given, job), set()
    models = {**job.get("models", {}), **request.get("models", {})}
    if not items:
        raise SystemExit(f"{source}: the request has no items")
    for item in items:
        name = str(item.get("name", ""))
        if not re.fullmatch(r"[\w-]+", name) or name in names:
            raise SystemExit(f"{source}: each item needs its own `name` of letters, digits, _ or -")
        names.add(name)
        if problem := wrong(kind, item, source, models):
            raise SystemExit(f"{source}: {name}: {problem}")
    return {**request, "items": items, "models": models}


def digests(root, paths):
    return {path.relative_to(root).as_posix(): hashlib.sha256(path.read_bytes()).hexdigest() for path in sorted(paths)}


def version():
    text = (pathlib.Path(__file__).resolve().parents[1] / "CHANGELOG.md").read_text(encoding="utf-8")
    return re.search(r"^## (\d+\.\d+\.\d+)$", text, re.M)[1]


def receipt(work, source, target, request, began, dollars, **more):
    seconds, inputs = time.time() - began, [path for path in source.rglob("*") if path.is_file()]
    made = [path for path in target.rglob("*") if path.is_file() and path.stat().st_mtime >= began - 2
            and target / "job" not in path.parents and path.name not in ("receipt.json", "times.json", "log.txt")]
    record = {"service": work.service, "kind": work.kind, "tool": work.tool, "content": work.content,
              "seconds": round(seconds, 1), "dollars": round(dollars, 4),
              "generate": version(), "models": request["models"], "items": request["items"],
              "asked": hashlib.sha256(json.dumps(request["items"], sort_keys=True).encode()).hexdigest(),
              "read": digests(source, [path for path in inputs if path.name != "request.json"]),
              "made": digests(target, made), **more}
    (target / "receipt.json").write_text(json.dumps(record, indent=2) + "\n", encoding="utf-8")
    print(f"{work.kind} on {work.service}: {seconds:.0f} s, ${dollars:.3f} -> {target}", flush=True)
