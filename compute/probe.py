import importlib.util
import json
import os
import pathlib
import sys

NEEDS = ("torch", "numpy", "yaml", "aiohttp", "safetensors", "transformers", "PIL", "einops", "psutil", "scipy", "tqdm")


def whole(path):
    size = path.stat().st_size
    if path.suffix != ".safetensors":
        return size > 0
    with path.open("rb") as file:
        length = int.from_bytes(file.read(8), "little")
        if size < 8 + length or not length:
            return False
        tensors = json.loads(file.read(length))
    ends = [one["data_offsets"][1] for name, one in tensors.items() if name != "__metadata__"]
    return size >= 8 + length + max(ends, default=0)


def main():
    home, wanted = sys.argv[1], json.loads(sys.argv[2])
    sys.path[0] = home
    if lacks := [name for name in NEEDS if not importlib.util.find_spec(name)]:
        return {"lacks": lacks}
    sys.argv = ["main.py", *sys.argv[3:]]
    import comfy.options
    comfy.options.enable_args_parsing()
    import folder_paths
    from comfy.cli_args import args
    from utils.extra_config import load_extra_path_config

    usual = os.path.join(home, "extra_model_paths.yaml")
    given = [path for paths in args.extra_model_paths_config or [] for path in paths]
    for path in [usual, *given] if os.path.isfile(usual) else given:
        load_extra_path_config(path)
    found = {}
    for folder, name in wanted:
        path = folder_paths.get_full_path(folder, name)
        places = folder_paths.get_folder_paths(folder)
        found[name] = {"state": "missing" if not path else "whole" if whole(pathlib.Path(path)) else "broken", "path": path,
                       "place": next((place for place in places if os.path.basename(place) == folder), places[0])}
    return {"found": found}


print("\n" + json.dumps(main()))
