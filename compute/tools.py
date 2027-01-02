import dataclasses

KINDS = ("paint", "shape", "finish", "reshape", "preview", "film", "solid", "script", "sound", "python")
TOOLS = {
    "flux": {"paint": "paint.py"},
    "midjourney": {"paint": None},
    "trellis": {"shape": "shape.py"},
    "blender": {"finish": "finish.py", "reshape": "reshape.py", "preview": "preview.py", "film": "film.py",
                "script": "script.py"},
    "scikit-image": {"solid": "solid.py"},
    "stable-audio": {"sound": "sound.py"},
    "python": {"python": "script.py"},
}


@dataclasses.dataclass
class Work:
    kind: str
    content: str | None
    tool: str
    service: str
    place: dict
    job: dict
    cap: dict
    shared: bool = False

    def at_once(self, usual):
        most = self.place.get("at_once", usual if self.shared else None)
        if most is not None and (isinstance(most, bool) or not isinstance(most, int) or most < 1):
            raise SystemExit(f"{self.service}: `at_once` is a whole number, 1 or more")
        return most

    def command(self, folder, blender="blender", python="python"):
        script = TOOLS[self.tool][self.kind]
        if not script:
            raise SystemExit(f"{self.tool} has no program to start; give it a service whose connector is `hand`")
        if self.tool == "blender":
            return [blender, "-b", "--factory-startup", "--python-exit-code", "1", "-P", f"{folder}/{script}", "--"]
        return [python, f"{folder}/{script}"]


def usual(kind):
    return next(name for name, makes in TOOLS.items() if kind in makes)


def chosen(settings, kind, content=None, shared=False):
    job = settings["jobs"].get(kind, {})
    tool = job.get("tool") or usual(kind)
    if content:
        stages = settings.get("content", {}).get(content)
        if stages is None:
            raise SystemExit(f"{content}: the settings name no such content")
        if strange := sorted(set(stages) - set(KINDS)):
            raise SystemExit(f"{content}: {strange[0]} is not a kind of job")
        own = stages.get(kind, {})
        wanted = own.get("tool") or tool
        kept = job if wanted == tool else {}
        job, tool = {**kept, **own, "ask": {**kept.get("ask", {}), **own.get("ask", {})}}, wanted
    if kind not in TOOLS.get(tool, {}):
        raise SystemExit(f"{tool} does not do {kind}")
    service = job.get("service")
    if service not in settings["services"]:
        raise SystemExit(f"{service}: no such service" if service else f"the settings name no service for {kind}")
    return Work(kind, content, tool, service, settings["services"][service], job, settings["cap"], shared)
