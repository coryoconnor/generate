import math
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import bpy
import numpy as np
from bake import node
from job import Clock, folders, inside
from meshes import load, only, points, report


def smooth(value):
    value = np.clip(value, 0, 1)
    return value * value * (3 - 2 * value)


def store(mesh, values):
    mesh.vertices.foreach_set("co", values.ravel())
    mesh.update()


def scale(mesh, width=1.0, height=1.0):
    values = points(mesh)
    low, high = values.min(0), values.max(0)
    middle = (low[0] + high[0]) / 2
    values[:, 0] = middle + (values[:, 0] - middle) * width
    values[:, 2] = low[2] + (values[:, 2] - low[2]) * height
    store(mesh, values)


def collapse(mesh, amount=0.75, start=0.3, spread=0.25):
    values = points(mesh)
    low, high = values.min(0), values.max(0)
    sag = smooth(((high[1] - values[:, 1]) / (high[1] - low[1]) - start) / (1 - start))
    middle = (low[0] + high[0]) / 2
    values[:, 2] = low[2] + (values[:, 2] - low[2]) * (1 - amount * sag)
    values[:, 0] = middle + (values[:, 0] - middle) * (1 + spread * sag)
    store(mesh, values)


def bend(mesh, at=0.3, degrees=30.0):
    values = points(mesh)
    low, high = values.min(0), values.max(0)
    joint, middle, turn = low[2] + at * (high[2] - low[2]), (low[1] + high[1]) / 2, math.radians(degrees)
    below = values[:, 2] < joint
    along, up = values[below, 1] - middle, values[below, 2] - joint
    values[below, 1] = middle + along * math.cos(turn) - up * math.sin(turn)
    values[below, 2] = joint + along * math.sin(turn) + up * math.cos(turn)
    values[:, 2] -= values[:, 2].min()
    store(mesh, values)


def cut(mesh, keep=0.55, radius=0.0):
    values = points(mesh)
    low, high = values.min(0), values.max(0)
    middle, reach = (low + high) / 2, max(high[:2] - low[:2]) / 2
    away = np.hypot(values[:, 0] - middle[0], values[:, 1] - middle[1]) >= radius * reach
    for kind in (mesh.polygons, mesh.edges):
        kind.foreach_set("select", [False] * len(kind))
    mesh.vertices.foreach_set("select", (values[:, 2] < high[2] - keep * (high[2] - low[2])) & away)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.delete(type="VERT")
    bpy.ops.object.mode_set(mode="OBJECT")
    if not len(mesh.vertices):
        raise SystemExit("the cut leaves nothing")
    values = points(mesh)
    low, high = values.min(0), values.max(0)
    store(mesh, values - ((low[0] + high[0]) / 2, (low[1] + high[1]) / 2, low[2]))


def rgb(text):
    return np.array([int(text.lstrip("#")[index:index + 2], 16) / 255 for index in (0, 2, 4)])


def recolor(colour, pale, to, grey=0.35, edge=None):
    bright = colour.max(1)
    vivid = (bright - colour.min(1)) / np.maximum(bright, 1e-4)
    hit = (bright > pale) & (vivid < grey)
    near = (bright > pale * 0.7) & (bright <= pale) & (vivid < grey + 0.15)
    if hit.any():
        light = (bright[hit] / bright[hit].mean())[:, None]
        colour[hit] = np.clip(rgb(to) * (0.75 + 0.25 * light), 0, 1)
    if edge:
        share = ((bright[near] - pale * 0.7) / (pale * 0.3))[:, None]
        colour[near] = colour[near] * (1 - share) + rgb(edge) * share


def tint(colour, by):
    colour *= by


def painted(mesh, change, options):
    for material in mesh.materials:
        links = node(material.node_tree, "BSDF_PRINCIPLED").inputs["Base Color"].links
        if not links or links[0].from_node.type != "TEX_IMAGE":
            raise SystemExit(f"{material.name} has no colour picture to change")
        image = links[0].from_node.image
        values = np.array(image.pixels[:]).reshape(-1, 4)
        colour = values[:, :3].copy()
        change(colour, **options)
        values[:, :3] = colour
        image.pixels.foreach_set(values.ravel().astype(np.float32))
        image.update()
        image.pack()


SHAPES = {"scale": scale, "collapse": collapse, "bend": bend, "cut": cut}
COLOURS = {"recolor": recolor, "tint": tint}


def main():
    source, target, request = folders()
    clock = Clock(target)
    for item in request["items"]:
        bpy.ops.wm.read_factory_settings(use_empty=True)
        thing = load(inside(source, item["model"]))
        for step in item["steps"]:
            options = dict(step)
            name = options.pop("do")
            if name in SHAPES:
                SHAPES[name](thing.data, **options)
            elif name in COLOURS:
                painted(thing.data, COLOURS[name], options)
            else:
                raise SystemExit(f"{name}: no such step")
        only(thing)
        bpy.ops.export_scene.gltf(filepath=str(inside(target, item["name"] + ".glb")), export_format="GLB",
                                  use_selection=True)
        report(target, item["name"], [thing])
        clock.mark(item["name"])


main()
