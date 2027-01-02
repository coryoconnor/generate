import json
import os
import pathlib
import shlex
import shutil
import subprocess

PROBE = pathlib.Path(__file__).resolve().parent / "probe.py"
PAGE = "https://github.com/Comfy-Org/ComfyUI/blob/master/docs/installation.md"
FOLDERS = {"image": "diffusion_models", "text": "text_encoders", "pixels": "vae", "short": "checkpoints", "long": "checkpoints"}
ROLES = {"flux": (["image"], ["text"], ["pixels"], ["family"]), "stable-audio": (["text"], ["short", "long"])}
BUNDLE = "ComfyUI_windows_portable"


def holds(folder):
    return (folder / "main.py").is_file() and (folder / "folder_paths.py").is_file()


def usual():
    home, synced = pathlib.Path.home(), os.environ.get("OneDrive")
    own = [folder / name for folder in [home, *([pathlib.Path(synced)] if synced else [])]
           for name in ("", "Documents", "Downloads", "Desktop")]
    for base in [*own, pathlib.Path(home.anchor)]:
        for inside in ("ComfyUI", f"{BUNDLE}/ComfyUI", f"{BUNDLE}_nvidia/{BUNDLE}/ComfyUI"):
            yield base / inside


def python_of(home):
    own = [home / name / program for name in (".venv", "venv") for program in ("Scripts/python.exe", "bin/python")]
    return next((path for path in [*own, home.parent / "python_embeded/python.exe"] if path.is_file()), None)


def settled(environment):
    given = dict(environment)
    if "COMFY_HOME" not in given and (home := next(filter(holds, usual()), None)):
        given["COMFY_HOME"] = str(home)
    if given.get("COMFY_HOME") and "COMFY_PYTHON" not in given:
        if python := python_of(pathlib.Path(given["COMFY_HOME"]).resolve()):
            given["COMFY_PYTHON"] = str(python)
    if program := shutil.which(given.get("COMFY_PYTHON") or "", path=given.get("PATH")):
        given["COMFY_PYTHON"] = os.path.abspath(program)
    return given


def unset(environment):
    home, python = environment.get("COMFY_HOME"), environment.get("COMFY_PYTHON")
    if not home:
        yield f"ComfyUI is not in a usual place; get it from {PAGE} (2 GB or more), or set COMFY_HOME to the folder that holds its main.py"
    elif not holds(pathlib.Path(home)):
        yield f"COMFY_HOME is {home}, which is not ComfyUI; it is the folder that holds main.py"
    if home and not python:
        yield "set COMFY_PYTHON to the Python that has ComfyUI's packages"
    elif python and not shutil.which(python, path=environment.get("PATH")):
        yield f"there is no program {python}"


def asked(work, environment, wanted):
    home = pathlib.Path(environment["COMFY_HOME"]).resolve()
    command = [environment["COMFY_PYTHON"], str(PROBE), str(home),
               json.dumps(wanted), work.job["models"].get("family", ""),
               *shlex.split(environment.get("COMFY_ARGUMENTS", ""))]
    try:
        done = subprocess.run(command, env={**environment, "PYTHONDONTWRITEBYTECODE": "1"}, cwd=home,
                              capture_output=True, encoding="utf-8", errors="replace", timeout=180)
    except OSError as error:
        return {"problem": f"{command[0]} does not start: {error}"}
    except subprocess.TimeoutExpired:
        return {"problem": f"ComfyUI in {home} did not say in 3 minutes where its models are"}
    if done.returncode:
        why = (done.stderr.strip().splitlines() or ["it gave no message"])[-1]
        return {"problem": f"ComfyUI in {home} does not answer: {why}"}
    return json.loads(done.stdout.strip().splitlines()[-1])


def sources(work, short):
    for source in work.job.get("sources", []):
        if files := [f"{name} ({size / 1e9:.1f} GB)" for name, size in source["files"].items() if name in short]:
            yield f"get {', '.join(files)} from {source['page']}; {source['licence']}"


def unfound(work, environment, wanted):
    answer = asked(work, environment, [[FOLDERS[role], name] for names in wanted for role, name in names])
    if problem := answer.get("problem"):
        yield problem
    if lacks := answer.get("lacks"):
        yield (f"{environment['COMFY_PYTHON']} has no {', '.join(lacks)}, which ComfyUI needs; "
               f"install its requirements.txt there, or set COMFY_PYTHON to the Python that has them")
    found, short = answer.get("found", {}), set()
    for names in wanted:
        states = [found[name] for _, name in names if name in found]
        if not states or any(state["state"] == "whole" for state in states):
            continue
        if called := next((state["called"] for state in states if state["state"] == "misnamed"), None):
            yield f"ComfyUI calls a model {json.dumps(called)}; write it that way in the settings"
            continue
        short.update(name for _, name in names)
        if broken := next((state for state in states if state["state"] == "broken"), None):
            yield f"{broken['path']} is empty or not all there; download it again"
        else:
            yield f"ComfyUI has no model {' or '.join(name for _, name in names)}; it goes in {states[0]['place']}"
    yield from sources(work, short)


def missing(work, environment):
    models, lacks, wanted = work.job.get("models", {}), list(unset(environment)), []
    for roles in ROLES[work.tool]:
        names = [(role, models[role]) for role in roles if models.get(role)]
        if not names:
            lacks.append(f"the settings name no `{roles[0]}` model for {work.kind}")
        elif roles != ["family"]:
            wanted.append(names)
    if not environment.get("COMFY_HOME"):
        lacks += sources(work, models.values())
    return lacks or list(unfound(work, environment, wanted))
