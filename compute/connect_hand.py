import contextlib
import glob
import hashlib
import json
import math
import pathlib
import time

from common import receipt, request_for


def midjourney(item, flags):
    across, down = item["width"], item["height"]
    part = math.gcd(across, down)
    words = [*item["prompt"].split(), f"--ar {across // part}:{down // part}", f"--seed {item['seed']}", flags]
    return " ".join(filter(None, words))


ASKS = {"midjourney": midjourney}


def ask(work, source, item, inbox):
    words = ASKS[work.tool](item, work.job.get("flags", ""))
    pictures = [source / name for name in item.get("references", [])]
    mark = hashlib.sha256(json.dumps([words, *(hashlib.sha256(path.read_bytes()).hexdigest() for path in pictures)])
                          .encode()).hexdigest()[:8]
    wanted = inbox / f"{item['name']}-{mark}.png"
    if wanted.is_file():
        if wanted.read_bytes()[:8] != b"\x89PNG\r\n\x1a\n":
            raise SystemExit(f"{wanted} is not a PNG; save it again as one")
        return wanted, None
    lines = [f"Give this to {work.tool}:", "", words, ""]
    for index, path in enumerate(pictures, 1):
        copy = inbox / f"{item['name']}-{mark}-reference-{index}{path.suffix}"
        copy.write_bytes(path.read_bytes())
        lines += [f"Add this picture: {copy.name}", ""]
    sheet = wanted.with_suffix(".txt")
    sheet.write_text("\n".join([*lines, f"Save the one you choose here as: {wanted.name}", ""]), encoding="utf-8")
    return wanted, sheet.name


def missing(work):
    return [*([] if work.tool in ASKS else [f"{work.tool} is not used by hand"]),
            *([] if work.place.get("inbox") else ["the service has no `inbox`"])]


def run(work, pairs):
    if work.tool not in ASKS:
        raise SystemExit(f"{work.tool} is not used by hand; give it a service that runs it")
    inbox, left = pathlib.Path(work.place["inbox"]).expanduser().resolve(), []
    inbox.mkdir(parents=True, exist_ok=True)
    for source, target in pairs:
        began, request = time.time(), request_for(work.kind, work.job, source)
        asked = [(item, *ask(work, source, item, inbox)) for item in request["items"]]
        target.mkdir(parents=True, exist_ok=True)
        if waiting := [sheet for _, _, sheet in asked if sheet]:
            said = f"waiting for you in {inbox}: {', '.join(waiting)}"
            (target / "receipt.json").write_text(json.dumps({"waiting": said}) + "\n", encoding="utf-8")
            left.append(said)
            continue
        for item, wanted, _ in asked:
            (target / f"{item['name']}.png").write_bytes(wanted.read_bytes())
        receipt(work, source, target, request, began, 0.0, computer="by hand")
        for _, wanted, _ in asked:
            for ours in (wanted.with_suffix(".txt"), *inbox.glob(f"{glob.escape(wanted.stem)}-reference-*")):
                with contextlib.suppress(OSError):
                    ours.unlink()
    if left:
        raise SystemExit("\n".join(left))
