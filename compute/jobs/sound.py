import shutil

from comfy import serving
from job import Clock, folders, inside


def graph(item, models, heard):
    nodes = {
        "m": ("CheckpointLoaderSimple", {"ckpt_name": models[item["model"]]}),
        "c": ("CLIPLoader", {"clip_name": models["text"], "type": "stable_audio", "device": "default"}),
        "p": ("CLIPTextEncode", {"clip": ["c", 0], "text": item["prompt"]}),
        "n": ("CLIPTextEncode", {"clip": ["c", 0], "text": ""}),
        "k": ("KSampler", {"model": ["m", 0], "positive": ["p", 0], "negative": ["n", 0], "latent_image": ["l", 0],
                           "seed": item["seed"], "steps": item.get("steps", 8), "cfg": 1.0, "sampler_name": "lcm",
                           "scheduler": "simple", "denoise": item["vary"] if heard else 1.0}),
        "d": ("VAEDecodeAudio", {"samples": ["k", 0], "vae": ["m", 2]}),
        "s": ("SaveAudio", {"audio": ["d", 0], "filename_prefix": "sound"}),
    }
    if heard:
        nodes["a"] = ("LoadAudio", {"audio": heard})
        nodes["l"] = ("VAEEncodeAudio", {"audio": ["a", 0], "vae": ["m", 2]})
    else:
        nodes["l"] = ("EmptyLatentAudio", {"seconds": item["seconds"], "batch_size": 1})
    return nodes


def main():
    source, target, request = folders()
    clock = Clock(target)
    with serving(clock, "--disable-dynamic-vram") as (ins, render):
        for item in sorted(request["items"], key=lambda item: item["model"]):
            heard = None
            if item.get("audio"):
                path = inside(source, item["audio"])
                heard = item["name"] + path.suffix
                shutil.copyfile(path, ins / heard)
            shutil.copyfile(render(graph(item, request["models"], heard)), inside(target, item["name"] + ".flac"))
            clock.mark(item["name"])


if __name__ == "__main__":
    main()
