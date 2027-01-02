import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import bpy
from bake import bake
from job import Clock, folders, inside
from meshes import backs, load, only, place, points, reduce, report, unwrap
from wrap import cage, missing, outward, wrap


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
        method, more, size = item.get("method", "cut"), {}, float(extent.max() * scale)
        seen = method == "wrap-seen"
        if method != "cut":
            low = wrap(full, item["faces"], seen)
        elif item.get("low"):
            low = load(inside(source, item["low"]))
            place(low.data, low_corner, middle, scale)
        else:
            low = reduce(full, item["faces"])
        low.name = low.data.name = item["name"]
        unwrap(low)
        if method != "cut":
            outward(low)
            more["missing"] = missing(full, low, size)
            if more["missing"] > item.get("missing", 0.03):
                raise SystemExit(f"{item['name']}: a part that stands out {more['missing']:.1%} of the model's size is gone; "
                                 "it is too thin or small for this method, so use `cut`, or raise `missing` to accept it")
        inward = backs(low.data)
        if inward > item.get("backs", 0.02):
            other = "allow more `faces`" if seen or method == "wrap" else \
                "turn the faces of `low`" if item.get("low") else "ask for `wrap`"
            raise SystemExit(f"{item['name']}: {inward:.1%} of what you see is the back of a face; "
                             f"{other}, or raise `backs` if both sides are drawn")
        bake(full, low, size, item.get("pixels", 1024), item.get("metal", True),
             0.03 if item.get("reach") is None else item["reach"],
             None if method == "cut" else cage(full, low, size, seen))
        only(low)
        bpy.ops.export_scene.gltf(filepath=str(inside(target, item["name"] + ".glb")), export_format="GLB",
                                  use_selection=True, export_apply=True, export_yup=True)
        report(target, item["name"], [low], method=method, backs=inward, **more, **({"left_out": "underside"} if seen else {}))
        clock.mark(item["name"])


main()
