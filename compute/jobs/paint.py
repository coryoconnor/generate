import shutil

from comfy import serving
from job import Clock, folders, inside


def graph(item, models, names):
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
        "s": ("SaveImage", {"images": ["d", 0], "filename_prefix": "picture"}),
    }
    if names:
        multi = {"positive": ["p", 0], "negative": ["n", 0], "vae": ["v", 0], "resolution": "resize",
                 "resolution.megapixels": 1.0}
        for index, name in enumerate(names):
            nodes[f"r{index}"] = ("LoadImage", {"image": name})
            multi[f"images.image{index}"] = [f"r{index}", 0]
        nodes["e"] = ("ReferenceMultiLatent", multi)
        nodes["k"][1].update(positive=["e", 0], negative=["e", 1])
    return nodes


def main():
    source, target, request = folders()
    clock = Clock(target)
    with serving(clock) as (ins, render):
        for index, item in enumerate(request["items"]):
            names = []
            for order, path in enumerate(inside(source, name) for name in item.get("references", [])):
                names.append(f"{index}_{order}{path.suffix}")
                shutil.copyfile(path, ins / names[-1])
            shutil.copyfile(render(graph(item, request["models"], names)), inside(target, item["name"] + ".png"))
            clock.mark(item["name"])


if __name__ == "__main__":
    main()
