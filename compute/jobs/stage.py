import math
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import bpy
from bake import node
from job import inside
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


def curves(action):
    if hasattr(action, "fcurves"):
        return list(action.fcurves)
    return [curve for layer in action.layers for strip in layer.strips for bag in strip.channelbags
            for curve in bag.fcurves]


def retime(factor):
    for action in bpy.data.actions:
        for curve in curves(action):
            for point in curve.keyframe_points:
                for spot in (point.co, point.handle_left, point.handle_right):
                    spot.x *= factor
            curve.update()


def swept(scene, frames):
    low, high = Vector((math.inf,) * 3), Vector((-math.inf,) * 3)
    for frame in sorted({round(index * (frames - 1) / 48) for index in range(49)}):
        scene.frame_set(frame)
        graph = bpy.context.evaluated_depsgraph_get()
        for thing in meshes():
            shown = thing.evaluated_get(graph)
            for corner in shown.bound_box:
                spot = shown.matrix_world @ Vector(corner)
                low, high = Vector(map(min, low, spot)), Vector(map(max, high, spot))
    scene.frame_set(0)
    return low, high


class Stage:
    def __init__(self, source, target, item, studio, width, height, rate=24, frames=1):
        bpy.ops.wm.read_factory_settings(use_empty=True)
        self.scene, self.studio, model = bpy.context.scene, studio, inside(source, item["model"])
        scene, render = self.scene, self.scene.render
        render.fps, self.front = rate, 180 if item.get("raw") else 0
        bring = bpy.ops.import_scene.fbx if model.suffix.lower() == ".fbx" else bpy.ops.import_scene.gltf
        bring(filepath=str(model))
        own = render.fps / render.fps_base
        if own != rate:
            retime(rate / own)
            render.fps, render.fps_base = rate, 1
        bpy.context.view_layer.update()
        if not meshes():
            raise SystemExit(f"{item['model']}: no mesh")
        low, high = map(Vector, report(target, item["name"], meshes()))
        if frames > 1 and bpy.data.actions:
            low, high = swept(scene, frames)
        self.middle, self.size, self.radius = (low + high) / 2, max(high - low), (high - low).length / 2
        try:
            render.engine = "BLENDER_EEVEE_NEXT"
        except TypeError:
            render.engine = "BLENDER_EEVEE"
        render.resolution_x, render.resolution_y = width, height
        scene.world = bpy.data.worlds.new("World")
        scene.world.use_nodes = True
        sky = node(scene.world.node_tree, "BACKGROUND")
        sky.inputs[0].default_value = (0.32, 0.32, 0.34, 1)
        sun = add(scene, "Sun", bpy.data.lights.new("Sun", "SUN"))
        sun.data.energy, sun.rotation_euler = 3, (0.8, 0.2, math.radians(self.front + 180) + 0.6)
        self.camera = scene.camera = add(scene, "Camera", bpy.data.cameras.new("Camera"))
        if studio:
            ground(self.middle, low.z, self.radius * 400)
            sky.inputs[1].default_value = 0.6
            sun.rotation_euler = (math.radians(50), 0, math.radians(self.front + 215))
            self.camera.data.lens = 50
        else:
            self.camera.data.type, self.camera.data.ortho_scale = "ORTHO", self.size * 1.5

    def look(self, turn):
        angle, camera = math.radians(self.front - turn if self.front else turn), self.camera
        if self.studio:
            render = self.scene.render
            narrow = min(1, render.resolution_y / render.resolution_x, render.resolution_x / render.resolution_y)
            away = Vector((math.sin(angle), math.cos(angle), 0.35)).normalized()
            camera.location = self.middle + away * self.radius / (math.tan(camera.data.angle / 2) * narrow) * 1.15
        else:
            camera.location = self.middle + Vector((math.sin(angle) * 4, math.cos(angle) * 4, 1.6)) * self.size
        away = (self.middle - camera.location).length
        camera.data.clip_start, camera.data.clip_end = away / 100, away * 100
        camera.rotation_euler = (self.middle - camera.location).to_track_quat("-Z", "Y").to_euler()
