import math
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import bpy
from bake import node
from job import Clock, folders, inside
from mathutils import Vector
from meshes import meshes, report


def add(scene, name, data):
    thing = bpy.data.objects.new(name, data)
    scene.collection.objects.link(thing)
    return thing


def ground(middle, height, size):
    bpy.ops.mesh.primitive_plane_add(size=size, location=(middle.x, middle.y, height))
    material = bpy.data.materials.new("Ground")
    material.use_nodes = True
    shader = node(material.node_tree, "BSDF_PRINCIPLED")
    shader.inputs["Base Color"].default_value = (0.25, 0.25, 0.26, 1)
    shader.inputs["Roughness"].default_value = 1.0
    shader.inputs["Specular IOR Level"].default_value = 0.0
    bpy.context.active_object.data.materials.append(material)


def main():
    source, target, request = folders()
    clock = Clock(target)
    for item in request["items"]:
        bpy.ops.wm.read_factory_settings(use_empty=True)
        scene, model = bpy.context.scene, inside(source, item["model"])
        studio, front = item.get("studio", False), 180 if item.get("raw") else 0
        bring = bpy.ops.import_scene.fbx if model.suffix.lower() == ".fbx" else bpy.ops.import_scene.gltf
        bring(filepath=str(model))
        bpy.context.view_layer.update()
        if not meshes():
            raise SystemExit(f"{item['model']}: no mesh")
        low, high = map(Vector, report(target, item["name"], meshes()))
        middle, size, radius = (low + high) / 2, max(high - low), (high - low).length / 2
        try:
            scene.render.engine = "BLENDER_EEVEE_NEXT"
        except TypeError:
            scene.render.engine = "BLENDER_EEVEE"
        scene.render.resolution_x = scene.render.resolution_y = item.get("pixels", 768)
        scene.world = bpy.data.worlds.new("World")
        scene.world.use_nodes = True
        sky = node(scene.world.node_tree, "BACKGROUND")
        sky.inputs[0].default_value = (0.32, 0.32, 0.34, 1)
        sun = add(scene, "Sun", bpy.data.lights.new("Sun", "SUN"))
        sun.data.energy, sun.rotation_euler = 3, (0.8, 0.2, math.radians(front + 180) + 0.6)
        camera = add(scene, "Camera", bpy.data.cameras.new("Camera"))
        scene.camera = camera
        if studio:
            ground(middle, low.z, radius * 400)
            sky.inputs[1].default_value = 0.6
            sun.rotation_euler = (math.radians(50), 0, math.radians(front + 215))
            camera.data.lens = 50
        else:
            camera.data.type, camera.data.ortho_scale = "ORTHO", size * 1.5
        for turn in item.get("turns", [0, 45, 90, 180] if studio else [35]):
            angle = math.radians(front - turn if front else turn)
            if studio:
                away = Vector((math.sin(angle), math.cos(angle), 0.35)).normalized()
                camera.location = middle + away * radius / math.tan(camera.data.angle / 2) * 1.15
            else:
                camera.location = middle + Vector((math.sin(angle) * 4, math.cos(angle) * 4, 1.6)) * size
            camera.rotation_euler = (middle - camera.location).to_track_quat("-Z", "Y").to_euler()
            scene.render.filepath = str(inside(target, f"{item['name']}_{turn}.png"))
            bpy.ops.render.render(write_still=True)
        clock.mark(item["name"])


main()
