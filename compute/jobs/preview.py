import math
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import bpy
from job import Clock, folders, inside
from mathutils import Vector


def add(scene, name, data):
    thing = bpy.data.objects.new(name, data)
    scene.collection.objects.link(thing)
    return thing


def main():
    source, target, request = folders()
    clock = Clock(target)
    for item in request["items"]:
        bpy.ops.wm.read_factory_settings(use_empty=True)
        scene = bpy.context.scene
        bpy.ops.import_scene.gltf(filepath=str(inside(source, item["model"])))
        corners = [thing.matrix_world @ Vector(corner) for thing in scene.objects if thing.type == "MESH"
                   for corner in thing.bound_box]
        low, high = (Vector(pick(corner[axis] for corner in corners) for axis in range(3)) for pick in (min, max))
        middle, size = (low + high) / 2, max(high - low)
        try:
            scene.render.engine = "BLENDER_EEVEE_NEXT"
        except TypeError:
            scene.render.engine = "BLENDER_EEVEE"
        scene.render.resolution_x = scene.render.resolution_y = item.get("pixels", 768)
        scene.world = bpy.data.worlds.new("World")
        scene.world.use_nodes = True
        sky = next(node for node in scene.world.node_tree.nodes if node.type == "BACKGROUND")
        sky.inputs[0].default_value = (0.32, 0.32, 0.34, 1)
        sun = add(scene, "Sun", bpy.data.lights.new("Sun", "SUN"))
        sun.data.energy, sun.rotation_euler = 3, (0.8, 0.2, math.pi + 0.6)
        camera = add(scene, "Camera", bpy.data.cameras.new("Camera"))
        camera.data.type, camera.data.ortho_scale = "ORTHO", size * 1.5
        scene.camera = camera
        for turn in item.get("turns", [35]):
            angle = math.radians(turn)
            camera.location = middle + Vector((math.sin(angle) * 4, math.cos(angle) * 4, 1.6)) * size
            camera.rotation_euler = (middle - camera.location).to_track_quat("-Z", "Y").to_euler()
            scene.render.filepath = str(inside(target, f"{item['name']}_{turn}.png"))
            bpy.ops.render.render(write_still=True)
        clock.mark(item["name"])


main()
