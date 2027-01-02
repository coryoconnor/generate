import json
import math
import pathlib
import sys

import bmesh
import bpy
import numpy as np
from mathutils import Matrix

root, mode = pathlib.Path(sys.argv[sys.argv.index("--") + 1]), sys.argv[-1]


def painted():
    image = bpy.data.images.new("paint", 2, 1)
    image.pixels = [1, 0, 0, 1, 0, 0, 1, 1]
    image.pack()
    material = bpy.data.materials.new("paint")
    material.use_nodes = True
    nodes = material.node_tree.nodes
    picture = nodes.new("ShaderNodeTexImage")
    picture.image, picture.interpolation = image, "Closest"
    shader = next(each for each in nodes if each.type == "BSDF_PRINCIPLED")
    material.node_tree.links.new(picture.outputs["Color"], shader.inputs["Base Color"])
    return material


def save(name, build):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    mesh, shape = bpy.data.meshes.new(name), bmesh.new()
    sheet = shape.loops.layers.uv.new("UV")
    hidden = build(shape)
    for face in shape.faces:
        for loop in face.loops:
            loop[sheet].uv = (0.75 if hidden(face) else 0.25, 0.5)
    shape.to_mesh(mesh)
    thing = bpy.data.objects.new(name, mesh)
    mesh.materials.append(painted())
    bpy.context.scene.collection.objects.link(thing)
    bpy.ops.export_scene.gltf(filepath=str(root / f"{name}.glb"), export_format="GLB")


def shell(shape):
    for radius in (1.0, 0.94):
        made = bmesh.ops.create_uvsphere(shape, u_segments=128, v_segments=96, radius=radius)
        if radius < 1:
            bmesh.ops.reverse_faces(shape, faces=list({face for spot in made["verts"] for face in spot.link_faces}))
    return lambda face: face.calc_center_median().length < 0.97


def cover(shape):
    for width in (1.0, 0.9):
        made = bmesh.ops.create_cube(shape, size=2, matrix=Matrix.Diagonal((width, width, width, 1)))
        faces = list({face for spot in made["verts"] for face in spot.link_faces})
        bmesh.ops.delete(shape, geom=[face for face in faces if face.normal.z < -0.5], context="FACES")
        if width < 1:
            bmesh.ops.reverse_faces(shape, faces=[face for face in faces if face.is_valid])
    bmesh.ops.bridge_loops(shape, edges=[edge for edge in shape.edges if len(edge.link_faces) == 1])
    return lambda face: max(map(abs, face.calc_center_median())) < 0.92


def beads(shape):
    for index in range(27):
        place = (index % 3, index // 3 % 3, index // 9)
        bmesh.ops.create_uvsphere(shape, u_segments=12, v_segments=8, radius=0.3, matrix=Matrix.Translation(place))
    return lambda face: False


def sheet(shape):
    bmesh.ops.create_grid(shape, x_segments=4, y_segments=4, size=1, matrix=Matrix.Rotation(math.pi / 2, 4, "X"))
    return lambda face: False


def antenna(shape):
    bmesh.ops.create_cube(shape, size=0.4)
    thin = Matrix.Diagonal((0.006, 0.006, 1.6, 1))
    bmesh.ops.create_cube(shape, size=1, matrix=Matrix.Translation((0, 0, 1)) @ thin)
    return lambda face: False


def measure(path):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=str(path))
    thing = next(each for each in bpy.context.scene.objects if each.type == "MESH")
    nodes = thing.active_material.node_tree.nodes
    picture = next(each for each in nodes if each.type == "BSDF_PRINCIPLED").inputs["Base Color"].links[0].from_node
    pixels = np.array(picture.image.pixels[:]).reshape(-1, 4)
    shape = bmesh.new()
    shape.from_mesh(thing.data)
    bmesh.ops.remove_doubles(shape, verts=shape.verts, dist=1e-6)
    return {"volume": round(shape.calc_volume(signed=True), 4), "hidden": int((pixels[:, 2] > 0.3).sum()),
            "open": sum(len(edge.link_faces) != 2 for edge in shape.edges)}


if mode == "make":
    for build in (shell, cover, beads, sheet, antenna):
        save(build.__name__, build)
else:
    (root / mode).with_suffix(".measured.json").write_text(json.dumps(measure(root / mode)), encoding="utf-8")
