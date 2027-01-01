import json
import struct

import numpy as np
from job import Clock, folders, inside
from scipy import ndimage
from skimage import measure

TYPES = {5121: np.uint8, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}


def triangles(path):
    data = path.read_bytes()
    length = struct.unpack_from("<I", data, 12)[0]
    document, blob = json.loads(data[20 : 20 + length]), data[20 + length + 8 :]

    def read(index):
        accessor = document["accessors"][index]
        view = document["bufferViews"][accessor["bufferView"]]
        kind, width = TYPES[accessor["componentType"]], {"SCALAR": 1, "VEC3": 3}[accessor["type"]]
        tight = kind().itemsize * width
        if view.get("byteStride", tight) != tight:
            raise SystemExit(f"{path.name}: its points are interleaved")
        start = view.get("byteOffset", 0) + accessor.get("byteOffset", 0)
        return np.frombuffer(blob, kind, accessor["count"] * width, start).reshape(-1, width)

    parts = [read(part["attributes"]["POSITION"])[read(part["indices"]).ravel()].reshape(-1, 3, 3)
             for mesh in document["meshes"] for part in mesh["primitives"]]
    return np.concatenate(parts).astype(np.float64)


def surface(faces, voxel):
    longest = np.linalg.norm(faces - np.roll(faces, 1, axis=1), axis=2).max(axis=1)
    steps = np.maximum(1, np.ceil(longest / (voxel * 0.6))).astype(int)
    for count in np.unique(steps):
        i, j = np.meshgrid(np.arange(count + 1), np.arange(count + 1))
        keep = i + j <= count
        weights = np.stack([count - i[keep] - j[keep], i[keep], j[keep]], axis=1) / count
        yield np.einsum("wk,tkc->twc", weights, faces[steps == count]).reshape(-1, 3)


def solid(faces, voxel, close, thin):
    pad = close + thin + 4
    low = faces.reshape(-1, 3).min(axis=0) - pad * voxel
    shape = np.ceil((faces.reshape(-1, 3).max(axis=0) - low) / voxel).astype(int) + pad
    grid, cross = np.zeros(shape, bool), ndimage.generate_binary_structure(3, 1)
    for points in surface(faces, voxel):
        grid[tuple(((points - low) / voxel).astype(int).T)] = True
    if close:
        grid = ndimage.binary_dilation(grid, cross, close)
    grid = ndimage.binary_fill_holes(grid)
    if close:
        grid = ndimage.binary_erosion(grid, cross, close)
    if thin:
        grid = ndimage.binary_opening(grid, cross, thin)
    parts, count = ndimage.label(grid)
    if not count:
        raise SystemExit("nothing is left: the model is thinner than `thin` allows")
    grid = parts == 1 + int(np.argmax(ndimage.sum_labels(grid, parts, range(1, count + 1))))
    corners, skin, _, _ = measure.marching_cubes(ndimage.gaussian_filter(grid.astype(np.float32), 0.8), 0.5)
    return corners * voxel + low + voxel / 2, skin[:, ::-1] + 1


def main():
    source, target, request = folders()
    clock = Clock(target)
    for item in request["items"]:
        corners, skin = solid(triangles(inside(source, item["model"])), item.get("voxel", 1 / 400),
                              item.get("close", 1), item.get("thin", 5))
        with inside(target, item["name"] + ".obj").open("w", newline="\n") as out:
            out.writelines(f"v {x:.5f} {y:.5f} {z:.5f}\n" for x, y, z in corners)
            out.writelines(f"f {a} {b} {c}\n" for a, b, c in skin)
        print(item["name"], "triangles", len(skin), flush=True)
        clock.mark(item["name"])


if __name__ == "__main__":
    main()
