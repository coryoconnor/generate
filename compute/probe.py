import importlib.metadata
import json
import os
import pathlib
import sys

OPTIONAL = ("comfyui-workflow-templates", "comfyui-embedded-docs", "alembic", "SQLAlchemy", "blake3", "simpleeval")


def needs(home):
    text = pathlib.Path(home, "requirements.txt").read_text(encoding="utf-8")
    for line in text.split("#non essential")[0].splitlines():
        name = line.split("#")[0].strip()
        for mark in "=<>~![ ":
            name = name.split(mark)[0]
        if name and ";" not in line and name not in OPTIONAL:
            yield name


def absent(name):
    try:
        return not importlib.metadata.version(name)
    except importlib.metadata.PackageNotFoundError:
        return True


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


def plain(name):
    return name.replace("\\", "/").lower()


def look(folder_paths, folder, name):
    listed, places = folder_paths.get_filename_list(folder), folder_paths.get_folder_paths(folder)
    place = next((place for place in places if os.path.basename(place) == folder), places[0])
    if name not in listed:
        called = next((other for other in listed if plain(other) == plain(name)), None)
        return {"state": "misnamed" if called else "missing", "called": called, "place": place}
    path = folder_paths.get_full_path(folder, name)
    return {"state": "whole" if whole(pathlib.Path(path)) else "broken", "path": path}


def main():
    home, wanted, family = sys.argv[1], json.loads(sys.argv[2]), sys.argv[3]
    sys.path[:] = [home, *(path for path in sys.path if path != os.path.dirname(os.path.abspath(__file__)))]
    if lacks := [name for name in needs(home) if absent(name)]:
        return {"lacks": lacks}
    nodes = pathlib.Path(home, "nodes.py").read_text(encoding="utf-8").replace("'", '"')
    if family and '"stable_diffusion"' in nodes and f'"{family}"' not in nodes:
        return {"problem": f"ComfyUI in {home} does not know the model family {family}; update ComfyUI"}
    sys.argv = ["main.py", *sys.argv[4:]]
    import comfy.options
    comfy.options.enable_args_parsing()
    import folder_paths
    from comfy.cli_args import args
    from utils.extra_config import load_extra_path_config

    usual = os.path.join(home, "extra_model_paths.yaml")
    given = [path for paths in args.extra_model_paths_config or [] for path in paths]
    for path in [usual, *given] if os.path.isfile(usual) else given:
        load_extra_path_config(path)
    return {"found": {name: look(folder_paths, folder, name) for folder, name in wanted}}


print("\n" + json.dumps(main()))
