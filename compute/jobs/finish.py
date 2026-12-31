import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import bpy
import numpy as np
from bake import bake
from job import Clock, folders, inside
from meshes import load, only, place, points, reduce, triangles, unwrap


def main():
    source, target, request = folders()
    clock = Clock(target)
    for item in request["items"]:
        bpy.ops.wm.read_factory_settings(use_empty=True)
        full = load(inside(source, item["full"]))
        turned = points(full.data) * (-1, -1, 1)
        low_corner, high_corner = turned.min(0), turned.max(0)
        extent = high_corner - low_corner
        scale = item["metres"] / (extent[2] if item.get("measure") == "height" else extent.max())
        middle = (low_corner + high_corner) / 2
        place(full.data, low_corner, middle, scale)
        if item.get("low"):
            low = load(inside(source, item["low"]))
            place(low.data, low_corner, middle, scale)
        else:
            low = reduce(full, item["faces"])
        low.name = low.data.name = item["name"]
        unwrap(low)
        bake(full, low, float(extent.max() * scale), item.get("pixels", 1024), item.get("metal", True),
             item.get("reach", 0.03))
        only(low)
        bpy.ops.export_scene.gltf(filepath=str(inside(target, item["name"] + ".glb")), export_format="GLB",
                                  use_selection=True, export_apply=True, export_yup=True)
        size = np.ptp(points(low.data), axis=0).round(3).tolist()
        print("finished", item["name"], "triangles", triangles(low.data), "metres", size, flush=True)
        clock.mark(item["name"])


main()
