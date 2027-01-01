import json
import os
import pathlib
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

from job import Clock, folders, inside, required

PORT = 8199


def graph(item, models, names, prefix):
    steps, size = item.get("steps", 16), {"width": item["width"], "height": item["height"]}
    nodes = {
        "u": ("UNETLoader", {"unet_name": models["image"], "weight_dtype": "default"}),
        "c": ("CLIPLoader", {"clip_name": models["text"], "type": models["family"], "device": "default"}),
        "v": ("VAELoader", {"vae_name": models["pixels"]}),
        "p": ("CLIPTextEncode", {"clip": ["c", 0], "text": item["prompt"]}),
        "n": ("CLIPTextEncode", {"clip": ["c", 0], "text": ""}),
        "m": ("ModelSamplingFlux", {"model": ["u", 0], "max_shift": 2.77259, "base_shift": 2.77259,
                                    "width": 1024, "height": 1024}),
        "l": ("EmptyFlux2LatentImage", {**size, "batch_size": 1}),
        "k": ("KSampler", {"model": ["m", 0], "positive": ["p", 0], "negative": ["n", 0], "latent_image": ["l", 0],
                           "seed": item["seed"], "steps": steps, "cfg": 1.0, "sampler_name": "euler",
                           "scheduler": "simple", "denoise": 1.0}),
        "d": ("VAEDecode", {"samples": ["k", 0], "vae": ["v", 0]}),
        "s": ("SaveImage", {"images": ["d", 0], "filename_prefix": prefix}),
    }
    if names:
        multi = {"positive": ["p", 0], "negative": ["n", 0], "vae": ["v", 0], "resolution": "resize",
                 "resolution.megapixels": 1.0}
        for index, name in enumerate(names):
            nodes[f"r{index}"] = ("LoadImage", {"image": name})
            multi[f"images.image{index}"] = [f"r{index}", 0]
        nodes["e"] = ("ReferenceMultiLatent", multi)
        nodes["k"][1].update(positive=["e", 0], negative=["e", 1])
    return {key: {"class_type": kind, "inputs": inputs} for key, (kind, inputs) in nodes.items()}


def ask(path, data=None):
    request = urllib.request.Request(f"http://127.0.0.1:{PORT}{path}", headers={"Content-Type": "application/json"},
                                     data=json.dumps(data).encode() if data else None)
    return json.load(urllib.request.urlopen(request, timeout=60))


def ready():
    try:
        return bool(ask("/system_stats"))
    except OSError:
        return False


def picture(item, index, models, source, target, ins, outs):
    names = []
    for order, path in enumerate(inside(source, name) for name in item.get("references", [])):
        names.append(f"{index}_{order}{path.suffix}")
        shutil.copyfile(path, ins / names[-1])
    try:
        ticket = ask("/prompt", {"prompt": graph(item, models, names, f"p{index}")})["prompt_id"]
    except urllib.error.HTTPError as error:
        raise SystemExit("ComfyUI refused the picture: " + error.read().decode(errors="replace")[:1500])
    while ticket not in (done := ask("/history/" + ticket)):
        time.sleep(0.5)
    if done[ticket]["status"]["status_str"] != "success":
        raise SystemExit("ComfyUI failed: " + json.dumps(done[ticket]["status"])[-1500:])
    made = done[ticket]["outputs"]["s"]["images"][0]
    shutil.copyfile(outs / made.get("subfolder", "") / made["filename"], inside(target, item["name"] + ".png"))


def main():
    source, target, request = folders()
    clock, comfy = Clock(target), required("COMFY_HOME")
    if ready():
        raise SystemExit(f"something already answers on port {PORT}")
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as scratch:
        ins, outs, log = (pathlib.Path(scratch, name) for name in ("in", "out", "server.log"))
        ins.mkdir()
        outs.mkdir()
        command = [required("COMFY_PYTHON"), "main.py", "--port", str(PORT), "--listen", "127.0.0.1",
                   "--disable-all-custom-nodes", "--input-directory", str(ins), "--output-directory", str(outs),
                   *shlex.split(os.environ.get("COMFY_ARGUMENTS", ""))]
        with log.open("w") as sink, subprocess.Popen(command, cwd=comfy, stdout=sink, stderr=sink) as server:
            try:
                until = time.monotonic() + 180
                while server.poll() is None and not ready() and time.monotonic() < until:
                    time.sleep(0.5)
                if server.poll() is not None or not ready():
                    raise SystemExit("ComfyUI did not start:\n" + log.read_text(errors="replace")[-2000:])
                clock.mark("start")
                for index, item in enumerate(request["items"]):
                    picture(item, index, request["models"], source, target, ins, outs)
                    clock.mark(item["name"])
            finally:
                server.terminate()
                server.wait()
                sys.stdout.write(log.read_text(errors="replace")[-3000:])


if __name__ == "__main__":
    main()
