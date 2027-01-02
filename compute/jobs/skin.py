import numpy as np

CELLS, PAD, BATCH = 320, 5, 200000


def ball(radius):
    side = np.arange(-radius, radius + 1)
    spots = np.stack(np.meshgrid(side, side, side, indexing="ij"), axis=-1).reshape(-1, 3)
    return spots[(spots**2).sum(axis=1) <= radius * radius]


def grown(grid, radius):
    out = grid.copy()
    for spot in ball(radius):
        to = tuple(slice(max(0, by), side + min(0, by)) for by, side in zip(spot, grid.shape))
        out[to] |= grid[tuple(slice(max(0, -by), side - max(0, by)) for by, side in zip(spot, grid.shape))]
    return out


def shrunk(grid, radius):
    return ~grown(~grid, radius)


def filled(points, faces, shape):
    grid, corners = np.zeros(shape, bool), points[faces]
    longest = np.linalg.norm(corners - np.roll(corners, 1, axis=1), axis=2).max(axis=1)
    steps = np.maximum(1, np.ceil(longest / 0.6)).astype(int)
    for count in np.unique(steps):
        i, j = np.meshgrid(np.arange(count + 1), np.arange(count + 1))
        keep = i + j <= count
        weights = np.stack([count - i[keep] - j[keep], i[keep], j[keep]], axis=1) / count
        group = corners[steps == count]
        room = max(1, BATCH * 20 // len(weights))
        for start in range(0, len(group), room):
            spots = np.einsum("wk,tkc->twc", weights, group[start : start + room]).reshape(-1, 3)
            grid[tuple(np.round(spots).astype(int).T)] = True
    return grid


def flooded(free):
    reached, count = np.zeros(free.shape, bool), -1
    reached[0, 0, 0] = True
    while count != (count := int(reached.sum())):
        for axis in range(3):
            for way in (1, -1):
                space, wet = (np.moveaxis(grid, axis, 0)[::way] for grid in (free, reached))
                for index in range(1, len(wet)):
                    wet[index] |= wet[index - 1] & space[index]
    return reached


def seen_from_above(wall, looks=200, enough=3):
    seen, index = np.zeros(wall.shape, np.uint8), np.arange(looks) + 0.5
    down, turn = 1 - 2 * index / looks, np.pi * (1 + 5**0.5) * index
    across = np.sqrt(1 - down * down)
    ways = np.stack([across * np.cos(turn), across * np.sin(turn), down], axis=1)
    for way in ways[down < 0.05]:
        axis = int(np.argmax(np.abs(way)))
        back = -1 if way[axis] < 0 else 1
        layers, counts = (np.moveaxis(grid, axis, 0)[::back] for grid in (wall, seen))
        slope, at = np.delete(way, axis) / abs(way[axis]), [0, 0]
        light = np.ones(layers.shape[1:], bool)
        for depth in range(len(layers)):
            for side in (0, 1):
                to = int(round(slope[side] * depth))
                if by := to - at[side]:
                    light = np.roll(light, by, side)
                    np.moveaxis(light, side, 0)[slice(0, 1) if by > 0 else slice(-1, None)] = True
                    at[side] = to
            light &= ~layers[depth]
            counts[depth] += light
    return seen >= enough


def softened(grid, spread=0.8, reach=3):
    weights = np.exp(-0.5 * (np.arange(-reach, reach + 1) / spread) ** 2)
    values = grid.astype(np.float32)
    for axis in range(3):
        whole = np.moveaxis(values, axis, 0)
        out = np.zeros_like(whole)
        for by, weight in zip(range(-reach, reach + 1), weights / weights.sum()):
            out[max(0, by) : len(whole) + min(0, by)] += weight * whole[max(0, -by) : len(whole) - max(0, by)]
        values = np.moveaxis(out, 0, axis)
    return values


def surface(field):
    solid, corners = field > 0, [(a, b, c) for a in (0, 1) for b in (0, 1) for c in (0, 1)]

    def at(grid, corner):
        return grid[tuple(slice(by, side - 1 + by) for by, side in zip(corner, grid.shape))]

    count = sum(at(solid, corner).astype(np.int8) for corner in corners)
    active = (count > 0) & (count < 8)
    number = np.full(active.shape, -1, np.int64)
    number[active] = np.arange(active.sum())
    total, crossings = np.zeros((active.sum(), 3)), np.zeros(active.sum())
    for corner in corners:
        for axis in range(3):
            if corner[axis]:
                continue
            other = tuple(1 if side == axis else by for side, by in enumerate(corner))
            near, far = at(field, corner)[active], at(field, other)[active]
            crossed = (near > 0) != (far > 0)
            spots = np.tile(np.array(corner, float), (int(crossed.sum()), 1))
            spots[:, axis] = near[crossed] / (near[crossed] - far[crossed])
            total[crossed] += spots
            crossings[crossed] += 1
    faces = []
    for axis in range(3):
        one, two = (axis + 1) % 3, (axis + 2) % 3
        first, second = [slice(1, -1)] * 3, [slice(1, -1)] * 3
        first[axis], second[axis] = slice(0, -1), slice(1, None)
        edges = np.argwhere(solid[tuple(first)] != solid[tuple(second)])
        edges[:, [one, two]] += 1
        ring = []
        for left, up in ((1, 1), (0, 1), (0, 0), (1, 0)):
            cell = edges.copy()
            cell[:, one] -= left
            cell[:, two] -= up
            ring.append(number[tuple(cell.T)])
        ring, leaves = np.stack(ring, axis=1), solid[tuple(edges.T)]
        ring[~leaves] = ring[~leaves][:, ::-1]
        faces.append(ring)
    return total / crossings[:, None] + np.argwhere(active), np.concatenate(faces)


def skin(points, faces, above):
    low, step = points.min(axis=0), float(np.ptp(points, axis=0).max()) / CELLS
    shape = tuple(np.ceil(np.ptp(points, axis=0) / step).astype(int) + 2 * PAD + 1)
    wall = filled((points - low) / step + PAD, faces, shape)
    thick = grown(wall, 1)
    solid = ~(grown(seen_from_above(thick) if above else flooded(~thick), 1) & ~wall)
    if above:
        solid = shrunk(grown(solid, 3), 3)
        solid = grown(shrunk(solid, 3), 3)
    corners, quads = surface(softened(solid) - 0.5)
    return (corners - PAD) * step + low, quads, step
