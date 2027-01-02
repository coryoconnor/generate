import json
import math

import bmesh
import bpy
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree


def meshes():
    return [thing for thing in bpy.context.scene.objects if thing.type == "MESH"]


def only(thing):
    for other in bpy.context.scene.objects:
        other.select_set(False)
    bpy.context.view_layer.objects.active = thing
    thing.select_set(True)


def load(path):
    before = set(bpy.context.scene.objects)
    bpy.ops.import_scene.gltf(filepath=str(path))
    thing = next(other for other in meshes() if other not in before)
    only(thing)
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    return thing


def points(mesh):
    values = np.empty(len(mesh.vertices) * 3)
    mesh.vertices.foreach_get("co", values)
    return values.reshape(-1, 3)


def triangles(mesh):
    return sum(len(face.vertices) - 2 for face in mesh.polygons)


def corners(mesh):
    mesh.calc_loop_triangles()
    values = np.empty(len(mesh.loop_triangles) * 3, np.int32)
    mesh.loop_triangles.foreach_get("vertices", values)
    return values.reshape(-1, 3)


def looks(mesh, count):
    shape = bmesh.new()
    shape.from_mesh(mesh)
    tree, chance = BVHTree.FromBMesh(shape), np.random.default_rng(1)
    shape.free()
    spots = points(mesh)
    low, extent = spots.min(0), np.ptp(spots, axis=0)
    ways = chance.normal(size=(count, 3))
    ways /= np.linalg.norm(ways, axis=1)[:, None]
    starts = low + chance.random((count, 3)) * extent - ways * extent.max() * 3
    for start, way in zip(starts.tolist(), map(Vector, ways.tolist())):
        spot, facing, face, _ = tree.ray_cast(start, way)
        if face is not None:
            yield face, facing.dot(way) < 0, spot


def backs(mesh):
    fronts = [front for _, front, _ in looks(mesh, 20000)]
    return round(1 - sum(fronts) / max(1, len(fronts)), 4)


def report(target, name, things, **more):
    spots = np.concatenate([points(thing.data) @ np.array(thing.matrix_world)[:3, :3].T
                              + np.array(thing.matrix_world)[:3, 3] for thing in things])
    low, high = spots.min(0), spots.max(0)
    record = {"triangles": sum(triangles(thing.data) for thing in things), "low": low.round(4).tolist(),
              "high": high.round(4).tolist(), "size": (high - low).round(4).tolist(), **more}
    (target / f"{name}.json").write_text(json.dumps(record) + "\n", encoding="utf-8")
    print(name, json.dumps(record), flush=True)
    return low, high


def place(mesh, low, middle, scale):
    values = points(mesh) * (-1, -1, 1)
    values = (values - (middle[0], middle[1], low[2])) * scale
    mesh.vertices.foreach_set("co", values.ravel())
    mesh.update()


def directions(count):
    for index in range(count):
        height, turn = 1 - (2 * index + 1) / count, index * 2.399963
        across = math.sqrt(1 - height * height)
        yield Vector((across * math.cos(turn), across * math.sin(turn), height))


def drop_hidden(shape, size):
    tree, rays, seen = BVHTree.FromBMesh(shape), list(directions(48)), set()
    for face in shape.faces:
        start = face.calc_center_median() + face.normal * size * 2e-4
        outward = sorted((ray for ray in rays if ray.dot(face.normal) > 0.05), key=face.normal.dot, reverse=True)
        if any(tree.ray_cast(start, ray)[0] is None for ray in outward):
            seen.add(face)
    for _ in range(2):
        seen |= {near for face in seen for edge in face.edges for near in edge.link_faces}
    bmesh.ops.delete(shape, geom=[face for face in shape.faces if face not in seen], context="FACES")


def reduce(full, faces):
    thing = full.copy()
    thing.data = full.data.copy()
    bpy.context.scene.collection.objects.link(thing)
    while thing.data.uv_layers:
        thing.data.uv_layers.remove(thing.data.uv_layers[0])
    only(thing)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.customdata_custom_splitnormals_clear()
    bpy.ops.object.mode_set(mode="OBJECT")
    size, shape = float(np.ptp(points(thing.data), axis=0).max()), bmesh.new()
    shape.from_mesh(thing.data)
    bmesh.ops.remove_doubles(shape, verts=shape.verts, dist=size * 1e-5)
    bmesh.ops.triangulate(shape, faces=shape.faces)
    drop_hidden(shape, size)
    if not shape.faces:
        raise SystemExit("no face of the model can be seen from outside")
    bmesh.ops.split_edges(shape, edges=[edge for edge in shape.edges if len(edge.link_faces) > 2])
    shape.to_mesh(thing.data)
    shape.free()
    change = thing.modifiers.new("reduce", "DECIMATE")
    change.decimate_type, change.use_collapse_triangulate = "COLLAPSE", True
    change.ratio = min(1.0, faces / triangles(thing.data))
    bpy.ops.object.modifier_apply(modifier=change.name)
    if triangles(thing.data) > faces * 1.1:
        raise SystemExit(f"{full.name} breaks below {triangles(thing.data)} triangles; allow more than {faces}")
    return thing


def unwrap(thing):
    while thing.data.uv_layers:
        thing.data.uv_layers.remove(thing.data.uv_layers[0])
    thing.data.uv_layers.new(name="UV")
    only(thing)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.delete_loose()
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.normals_make_consistent(inside=False)
    bpy.ops.mesh.customdata_custom_splitnormals_clear()
    bpy.ops.uv.smart_project(angle_limit=1.15, island_margin=0.004, scale_to_bounds=True)
    bpy.ops.object.mode_set(mode="OBJECT")
    thing.data.polygons.foreach_set("use_smooth", [True] * len(thing.data.polygons))
