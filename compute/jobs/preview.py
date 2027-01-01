import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import bpy
from job import Clock, folders, inside
from stage import Stage


def main():
    source, target, request = folders()
    clock = Clock(target)
    for item in request["items"]:
        studio, pixels = item.get("studio", False), item.get("pixels", 768)
        stage = Stage(source, target, item, studio, pixels, pixels)
        for turn in item.get("turns", [0, 45, 90, 180] if studio else [35]):
            stage.look(turn)
            stage.scene.render.filepath = str(inside(target, f"{item['name']}_{turn}.png"))
            bpy.ops.render.render(write_still=True)
        clock.mark(item["name"])


main()
