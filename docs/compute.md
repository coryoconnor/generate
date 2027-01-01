# Compute jobs

Call these jobs through [`Compute.run`](api.md#compute), which checks each result and returns its artifact and derivation. The [example](../examples/compute-job.luau) has a host for Lute.

`compute/run.py` is the runner that it starts. It runs one kind of art job on this computer or on a rented one. The caller names the kind. The settings file names the service, so no caller changes when a job moves.

| Kind | Makes | Needs |
| --- | --- | --- |
| `paint` | A PNG from a prompt and optional reference pictures | ComfyUI and a FLUX model |
| `shape` | A detailed GLB, and a small one when `faces` is set, from one picture | TRELLIS.2 |
| `finish` | A game-size GLB with baked color, roughness, metalness and normal pictures | Blender 4.5 |
| `reshape` | A GLB scaled, bent, cut, collapsed or recolored, with its texture kept | Blender 4.5 |
| `preview` | Eevee pictures of a GLB or FBX, and its size and triangles | Blender 4.5 |
| `solid` | A closed OBJ from a leaky GLB, for sculpting over | Python with NumPy, SciPy and scikit-image |
| `script` | Whatever your own Blender script writes | Blender 4.5 |
| `python` | Whatever your own Python script writes | Python with NumPy, SciPy, Pillow and OpenCV |
| `sound` | A FLAC from a prompt, or a variation of an audio file | ComfyUI and Stable Audio 3 |

```console
python compute/run.py paint --settings settings.json jobs/crate=made/crate
```

Each `IN=OUT` pair is one job. `IN` holds `request.json` and the files it names. `OUT` receives the results, `times.json` and `receipt.json`, which records the service, seconds, dollars, models, Generate version, the whole request, and the SHA-256 of every file it `read` and `made`. `seconds` includes waiting; `worked_seconds` on this computer does not. Items inside one request share one model load. Separate pairs run at the same time on a rented service.

## Requests

`request.json` holds `items`. A mistake in one is refused before the job waits or spends. Each item has a `name` of letters, digits, `_` or `-`, and:

- `paint`: `prompt`, `seed`, `width`, `height`, optional `references` and `steps` (16).
- `shape`: `image`, optional `seed` (42), `presimplify` (2,000,000), `full_faces` (200,000) and `faces`.
- `finish`: `full`, `metres`, then `faces` or `low`. Optional `measure` (`height`, else the longest side), `pixels` (1024), `metal` (true) and `reach` (0.03).
- `reshape`: `model` and `steps`, each with `do`: `scale` (`width`, `height`), `collapse` (`amount`, `start`, `spread`), `bend` (`at`, `degrees`), `cut` (`keep`, `radius`), `recolor` (`pale`, `to`, `grey`, `edge`) or `tint` (`by`, three factors). They run in order.
- `preview`: `model`, optional `turns` in degrees from its front (`[35]`) and `pixels` (768). `studio` adds a ground and a camera lens, and turns through `[0, 45, 90, 180]`. Set `raw` for a model that `finish` has not placed, whose front is the other way.
- `solid`: `model`, optional `voxel` (0.0025), `close` (1) and `thin` (5): voxels to close, and half the thinnest part to keep.
- `script` and `python`: `script`, optional `arguments` and `folders` to create first. `{root}` in an argument becomes the job folder.
- `sound`: `prompt`, `seed`, `model` (`long` or `short`) and `seconds`, optional `steps` (8). Give `audio` and `vary`, above 0 and at most 1, in place of `seconds` to remake that much of a file. The FLAC is not trimmed or leveled. Items that share a model load it once.

`script` and `python` keep private work private: put your script and the files it reads in `IN`, laid out as in your repository. It runs on a copy, and only the files it writes come back. Nothing about it belongs in this repository. A `script` reads its arguments after `--`, as Blender passes them; a `python` script reads them from `sys.argv[1:]`. Put each font and other file it opens in `IN`, because a rented computer has none of yours.

`finish`, `reshape` and `preview` write `<name>.json` with the triangles and the low corner, high corner and size in metres, so two services can be compared.

Give `finish` the detailed GLB and `faces`. It removes surfaces that nobody can see from outside before it reduces the mesh, so hidden inner walls do not break through. A wall seen through an opening stays, and can still break through when `faces` is low: a vented lantern broke at 3,000 and held at 8,000. Look at a `preview` before you accept a model. It refuses when the mesh cannot reach `faces`. Use `low` only for a mesh reduced elsewhere.

## CuMesh on your own computer

TRELLIS.2 needs CuMesh. At commit `12289e1`, its hole filling can start from an unset value and pull a model into long spikes. The rented image is built with the fix. For `shape` on your own computer, change `__device__` to `__host__ __device__` in `src/dtypes.cuh`, on both the declaration and the definition of `Vec3f::Vec3f()`. Then build and install it again.

## Settings

```json
{
  "cap": { "dollars_a_month": 30 },
  "services": {
    "desktop": { "python": { "paint": "python", "shape": "python", "solid": "python", "sound": "python", "python": "python" }, "blender": "blender" },
    "modal": { "volume": "generate-models", "ledger": "~/compute-ledger.jsonl" }
  },
  "jobs": {
    "finish": { "service": "desktop", "waits": false, "size": { "cores": 8, "memory_gib": 16, "minutes": 10, "at_once": 5 } }
  }
}
```

- `jobs.<kind>.service` is the one setting that moves a job.
- `jobs.<kind>.models` names model files: `image`, `text`, `pixels` and `family` for `paint`. `mesh` for `shape` only names the model in the record. `long`, `short` and `text` for `sound`.
- `jobs.<kind>.size` applies to a rented computer: `gpu`, its price name `rate`, `cores`, `memory_gib`, `minutes`, `start_minutes` (10) and `at_once`.
- `services.desktop.turn` is a command prefix that waits for a shared graphics card. `{job}` becomes the kind. A job with `"waits": false` skips it. `turn_folder` is where it runs.
- `services.desktop.environment` sets `COMFY_HOME`, `COMFY_PYTHON`, `TRELLIS_HOME` and `TRELLIS_WEIGHTS`. `COMFY_ARGUMENTS` adds options to ComfyUI, such as `--vram-headroom 4 --disable-pinned-memory` to leave memory to other programs. If ComfyUI stops with an access violation while it loads a model, add `--disable-dynamic-vram`, and use `--reserve-vram 4` in place of `--vram-headroom 4`. `COMFY_PORT` moves it from port 8199.
- A `local.json` beside the settings file adds private fields to a service, such as paths. Keep it out of version control.

## Spending

Before a rented job starts, its worst cost is added to the larger of the ledger and the month's metered cost that Modal reports. A total above the cap refuses the job and starts nothing. The first use of a kind also builds its computer image. That build is metered by Modal and counted afterwards, not reserved. Keep a spending limit in the Modal account too.

Modal keeps its key in its own configuration file. Install `modal` in the Python that runs `compute/run.py`, sign in with `modal token new`, and put the model files in the volume under `paint/`, `shape/` and `sound/`. `paint/` and `sound/` keep the folder names of ComfyUI, such as `sound/checkpoints/` and `sound/text_encoders/`.

The consumer owns prompts, model licenses, budgets and acceptance.
