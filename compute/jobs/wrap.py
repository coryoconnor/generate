import bmesh
import bpy
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree
from meshes import corners, looks, only, points, triangles
from skin import skin

SPECK = 96


def tree_of(mesh):
    return BVHTree.FromPolygons(points(mesh).tolist(), corners(mesh).tolist())


def normals(mesh):
    values = np.empty(len(mesh.vertices) * 3, np.float32)
    mesh.vertex_normals.foreach_get("vector", values)
    return values.reshape(-1, 3)


def pieces(shape):
    left = set(shape.faces)
    while left:
        piece, edge_of = [], [left.pop()]
        while edge_of:
            face = edge_of.pop()
            piece.append(face)
            near = {other for edge in face.edges if len(edge.link_faces) == 2 for other in edge.link_faces} & left
            left -= near
            edge_of += near
        yield piece


def snapped(mesh, wall, step, seen):
    spots, ways = points(mesh), normals(mesh)
    above, below = (1.2, 1.2) if seen else (1.5, 2.0)
    moved = spots.copy()
    for index, (spot, way) in enumerate(zip(spots.tolist(), map(Vector, ways.tolist()))):
        hit, facing, _, _ = wall.ray_cast(Vector(spot) + way * step * above, -way, step * (above + below))
        if hit is None or facing.dot(way) <= 0.2:
            hit, facing, _, _ = wall.find_nearest(spot, step * 2)
            if hit is None or facing.dot(way) <= 0:
                continue
        moved[index] = hit
    if not seen:
        return moved
    edges = np.empty(len(mesh.edges) * 2, np.int32)
    mesh.edges.foreach_get("vertices", edges)
    one, two = edges.reshape(-1, 2).T
    count, shift = np.bincount(edges, minlength=len(spots)), ((moved - spots) * ways).sum(axis=1)
    for _ in range(3):
        total = np.bincount(one, shift[two], len(spots)) + np.bincount(two, shift[one], len(spots))
        usual = total / np.maximum(count, 1)
        shift = np.where(np.abs(shift - usual) > step * 0.35, usual, shift)
    return spots + ways * shift[:, None]


def wrap(full, faces, seen):
    spots, quads, step = skin(points(full.data), corners(full.data), seen)
    mesh = bpy.data.meshes.new("wrap")
    mesh.from_pydata(spots.tolist(), [], quads.tolist())
    thing = bpy.data.objects.new("wrap", mesh)
    bpy.context.scene.collection.objects.link(thing)
    shape = bmesh.new()
    shape.from_mesh(mesh)
    specks = [face for piece in pieces(shape) if len(piece) < SPECK for face in piece]
    bmesh.ops.delete(shape, geom=specks, context="FACES")
    shape.to_mesh(mesh)
    shape.free()
    if not mesh.polygons:
        raise SystemExit(f"{full.name}: nothing is left to wrap")
    mesh.vertices.foreach_set("co", snapped(mesh, tree_of(full.data), step, seen).ravel())
    mesh.update()
    only(thing)
    for kind in ("TRIANGULATE", "DECIMATE"):
        change = thing.modifiers.new(kind, kind)
        if kind == "DECIMATE":
            change.use_collapse_triangulate, change.ratio = True, min(1.0, faces * 0.999 / triangles(mesh))
        bpy.ops.object.modifier_apply(modifier=change.name)
    if triangles(thing.data) > faces:
        raise SystemExit(f"{full.name} breaks below {triangles(thing.data)} triangles; allow more than {faces}"
                         + ("" if seen else ", or ask for `wrap-seen`, which leaves the underside out"))
    return thing


def outward(thing):
    votes = np.zeros(len(thing.data.polygons), int)
    for face, front, _ in looks(thing.data, 120000):
        votes[face] += 1 if front else -1
    shape = bmesh.new()
    shape.from_mesh(thing.data)
    for piece in list(pieces(shape)):
        if sum(votes[face.index] for face in piece) < 0:
            for face in piece:
                face.normal_flip()
    shape.to_mesh(thing.data)
    shape.free()
    thing.data.update()


def missing(full, low, size):
    wall, far = tree_of(low.data), 0.0
    for _, _, spot in looks(full.data, 120000):
        near, facing, _, gap = wall.find_nearest(spot)
        if (spot - near).dot(facing) > 0:
            far = max(far, gap)
    return round(far / size, 4)


def cage(full, low, size, seen):
    spots, order, chance = points(low.data), corners(low.data), np.random.default_rng(2)
    sides = spots[order]
    area = np.linalg.norm(np.cross(sides[:, 1] - sides[:, 0], sides[:, 2] - sides[:, 0]), axis=1)
    chosen = sides[chance.choice(len(order), 20000, p=area / area.sum())]
    wall = tree_of(full.data)
    tests = (chosen * chance.dirichlet([1, 1, 1], 20000)[..., None]).sum(axis=1)
    gaps = [wall.find_nearest(spot)[3] for spot in tests.tolist()]
    reach = float(np.clip(np.percentile(gaps, 99.5) * 1.5, 0.002 * size, (0.008 if seen else 0.015) * size))
    own, ways, out = tree_of(low.data), normals(low.data), np.full(len(spots), reach)
    for index, (spot, way) in enumerate(zip(spots.tolist(), map(Vector, ways.tolist()))):
        free = own.ray_cast(Vector(spot) + way * size * 1e-4, way, reach * 2.5)[3]
        if free is not None:
            out[index] = max(free * 0.45, size * 2e-4)
    thing = low.copy()
    thing.data = low.data.copy()
    thing.name, thing.hide_render = "cage", True
    bpy.context.scene.collection.objects.link(thing)
    thing.data.vertices.foreach_set("co", (spots + ways * out[:, None]).ravel())
    thing.data.update()
    return thing, reach * 2.2 if seen else 0
