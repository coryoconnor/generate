import pathlib
import shutil
import sys

HERE, more = pathlib.Path(__file__).resolve().parent, []
PARTS = {
    "requirements.txt": "stand-in>=1\nalembic\n\n#non essential dependencies:\nno-such-thing\n",
    "stand_in-1.0.dist-info/METADATA": "Metadata-Version: 2.1\nName: stand-in\nVersion: 1.0\n",
    "nodes.py": "TYPES = ['stable_diffusion', 'flux3']\n",
    "comfy/options.py": "def enable_args_parsing():\n    pass\n",
    "comfy/cli_args.py": "import types\n\nargs = types.SimpleNamespace(extra_model_paths_config=None)\n",
    "utils/extra_config.py": "import pathlib\n\nimport folder_paths\n\n\ndef load_extra_path_config(path):\n"
                             "    folder_paths.more.append(pathlib.Path(path).read_text())\n",
}


def get_folder_paths(folder):
    return [str(pathlib.Path(base, folder)) for base in [HERE / "models", *more]]


def get_full_path(folder, name):
    paths = [pathlib.Path(place, name) for place in get_folder_paths(folder)]
    return next((str(path) for path in paths if path.is_file()), None)


def get_filename_list(folder):
    return [str(path.relative_to(place)) for place in get_folder_paths(folder)
            for path in pathlib.Path(place).rglob("*") if path.is_file() and path.suffix != ".gguf"]


def build(home, models):
    for name, text in [*PARTS.items(), *((f"models/{model}", "model") for model in models)]:
        (home / name).parent.mkdir(parents=True, exist_ok=True)
        (home / name).write_text(text, encoding="utf-8")
    shutil.copyfile(HERE / "main.py", home / "main.py")
    shutil.copyfile(__file__, home / "folder_paths.py")


if __name__ == "__main__":
    build(pathlib.Path(sys.argv[1]), sys.argv[2:])
