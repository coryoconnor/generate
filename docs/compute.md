# Compute jobs

A [workflow](workflows.md) runs these jobs one after another. Call one alone through [`Compute.run`](api.md#compute), which checks each result and returns its artifact and derivation. The [example](../examples/compute-job.luau) has a host for Lute.

`compute/run.py` is the runner that it starts. Three things about a job are separate, so changing one leaves the others alone:

- **Content** is what the result is for, such as a marketing picture, a concept, a character pose or a prop. You name these in the settings.
- **Tool** is the program that makes it, such as FLUX or Midjourney.
- **Service** is the place where the tool runs: this computer, a rented one, or a person's hands.

The caller names a kind of job and its content. The settings file chooses the tool, the service and the numbers, so no caller changes when those do.

For icons and other interface pictures, first choose [how to make each piece](workflows.md#interface-art).

| Kind | Makes | Tool |
| --- | --- | --- |
| `paint` | A PNG from a prompt and optional reference pictures | `flux` (ComfyUI and a FLUX model), or `midjourney` by hand |
| `shape` | A detailed GLB, and a small one when `faces` is set, from one picture | `trellis` (TRELLIS.2) |
| `solid` | A closed OBJ from a leaky GLB, for sculpting over | `scikit-image`, with NumPy and SciPy |
| `finish` | A game-size GLB with baked color, roughness, metalness and normal pictures | `blender` (4.5) |
| `reshape` | A GLB scaled, bent, cut, collapsed or recolored, with its texture kept | `blender` |
| `preview` | Eevee pictures of a GLB or FBX, and its size and triangles | `blender` |
| `film` | An MP4 of a GLB or FBX on a ground, with the camera moving around it | `blender` |
| `script` | Whatever your own Blender script writes | `blender` |
| `python` | Whatever your own Python script writes | `python`, with NumPy, SciPy, Pillow and OpenCV |
| `sound` | A FLAC from a prompt, or a variation of an audio file | `stable-audio` (ComfyUI and Stable Audio 3) |

```console
python compute/run.py paint jobs/crate=made/crate
```

This needs `jobs/crate/request.json`, such as:

```json
{ "items": [{ "name": "crate", "prompt": "a wooden crate, plain light background", "seed": 7 }] }
```

Without `--settings`, it uses [`compute/quick.json`](../compute/quick.json). Add `--content` for a content that your settings name. [Your first picture](first-picture.md) covers what `paint` needs.

Each `IN=OUT` pair is one job. `IN` holds `request.json` and the files it names. `OUT` receives the results, `times.json` and `receipt.json`, which records the content, tool, service, seconds, dollars, models, Generate version, the whole request, and the SHA-256 of every file it `read` and `made`. `seconds` includes waiting; `worked_seconds` on this computer does not. Items inside one request share one model load. Separate pairs run at the same time on a rented service.

## Requests

`request.json` holds `items`. A mistake in one is refused before the job waits or spends. Each item has a `name` of letters, digits, `_` or `-`, and:

- `paint`: `prompt`, `seed`, `width`, `height`, optional `references` and `steps` (16).
- `shape`: `image`, optional `seed` (42), `presimplify` (2,000,000), `full_faces` (200,000), `pixels` (1024, 2048 or 4096; 2048), `detail` (1024 or 1536; 1024), `lossless` (false, which keeps its textures as WebP) and `faces`.
- `finish`: `full`, `metres`, then `faces` or `low`. Optional `measure` (`height`, else the longest side), `pixels` (1024), `metal` (true), `method` (`cut`, `wrap` or `wrap-seen`; `cut`), `backs` (0.02) and, for `cut` only, `reach` (0.03). The two `wrap` methods also take `missing` (0.03).
- `reshape`: `model` and `steps`, each with `do`: `scale` (`width`, `height`), `collapse` (`amount`, `start`, `spread`), `bend` (`at`, `degrees`), `cut` (`keep`, `radius`), `recolor` (`pale`, `to`, `grey`, `edge`) or `tint` (`by`, three factors). They run in order.
- `preview`: `model`, optional `turns` in degrees from its front (`[35]`) and `pixels` (768). `studio` adds a ground and a camera lens, and turns through `[0, 45, 90, 180]`. Set `raw` for a model that `finish` has not placed, whose front is the other way.
- `film`: `model`, optional `seconds` (6, at most 120), `rate` (30), `width` and `height` (1920 by 1080, at most 4096), `start` (35) and `degrees` (360, or 0 for a still camera) of the camera, and `raw` as for `preview`. An animated model plays, and the picture is wide enough for all of its movement. It has no sound. It films a model and does not invent a scene; a tool that does needs a [maker of your own](workflows.md#from-luau).
- `solid`: `model`, optional `voxel` (0.0025), `close` (1) and `thin` (5): voxels to close, and half the thinnest part to keep.
- `script` and `python`: `script`, optional `arguments` and `folders` to create first. `{root}` in an argument becomes the job folder.
- `sound`: `prompt`, `seed`, `model` (`long` or `short`) and `seconds`, optional `steps` (8). Give `audio` and `vary`, above 0 and at most 1, in place of `seconds` to remake that much of a file. The FLAC is not trimmed or leveled. Items that share a model load it once.

`script` and `python` keep private work private: put your script and the files it reads in `IN`, laid out as in your repository. It runs on a copy, and only the files it writes come back. Nothing about it belongs in this repository. A `script` reads its arguments after `--`, as Blender passes them; a `python` script reads them from `sys.argv[1:]`. Put each font and other file it opens in `IN`, because a rented computer has none of yours.

`finish`, `reshape`, `preview` and `film` write `<name>.json` with the triangles and the low corner, high corner and size in metres, so two services can be compared. `finish` adds its `method`, and `left_out` when it left something out. `backs` is the share of what is seen from outside that is the back of a face. `missing` is how far the lost part that stands out most stood out, as a share of the size.

Give `finish` the detailed GLB and `faces`. `wrap` suits a model from `shape`, whose walls are double: it draws one closed skin around the model, moves it onto the outer wall and turns it to face out. `wrap-seen` is for loose things packed in a container, when `wrap` cannot reach `faces`. It closes what is never seen from level or above, so the underside is left out; it is never chosen for you. Both set their distances from the size of the model. `wrap-seen` loses a part thinner than about 2% of the longest side, and both lose a small loose piece. `finish` refuses when what is lost stood out further than `missing`; use `cut` for such a model, or raise `missing` to accept it. A single sheet can fall apart and is refused. `cut` removes surfaces that nobody can see from outside before it reduces the mesh, so hidden inner walls do not break through. A wall seen through an opening stays, and can still break through when `faces` is low: a vented lantern broke at 3,000 and held at 8,000. Look at a `preview` before you accept a model. `finish` refuses when the mesh cannot reach `faces`, and when `backs` is passed, because an engine that hides the backs of faces shows holes there. Raise `backs` only for a model whose faces are drawn from both sides. Use `low` only for a mesh reduced elsewhere.

## CuMesh on your own computer

TRELLIS.2 needs CuMesh. At commit `12289e1`, its hole filling can start from an unset value and pull a model into long spikes. The rented image is built with the fix. For `shape` on your own computer, change `__device__` to `__host__ __device__` in `src/dtypes.cuh`, on both the declaration and the definition of `Vec3f::Vec3f()`. Then build and install it again.

## Settings

```json
{
  "cap": { "dollars_a_month": 30 },
  "services": {
    "desktop": { "python": { "paint": "python", "shape": "python", "solid": "python", "sound": "python", "python": "python" }, "blender": "blender" },
    "modal": { "volume": "generate-models", "ledger": "~/compute-ledger.jsonl" },
    "me": { "connector": "hand", "inbox": "~/pictures-to-make" }
  },
  "jobs": {
    "paint": { "service": "desktop", "models": { "image": "flux-2-klein-4b.safetensors", "text": "qwen_3_4b_fp4_flux2.safetensors", "pixels": "flux2-vae.safetensors", "family": "flux2" }, "ask": { "steps": 4 } },
    "shape": { "service": "desktop" },
    "finish": { "service": "modal", "size": { "cores": 8, "memory_gib": 16, "minutes": 10, "at_once": 5 } }
  },
  "content": {
    "concept": { "paint": { "tool": "midjourney", "service": "me", "flags": "--style raw", "models": { "image": "Midjourney" } } },
    "pose": { "paint": { "ask": { "width": 1024, "height": 1536 } } },
    "prop": {
      "shape": { "ask": { "full_faces": 200000 } },
      "finish": { "ask": { "pixels": 1024, "method": "wrap" }, "levels": { "near": { "faces": 8000 }, "mid": { "faces": 3000 }, "far": { "faces": 800, "pixels": 512 } } }
    }
  }
}
```

- `jobs.<kind>` is how that kind of job is done when nothing else is said. `content.<name>.<kind>` changes any part of it for one content. A kind that a content leaves out is done the usual way. A content that names another `tool` starts afresh, because the usual models and numbers belong to the usual tool.
- `ask` holds the numbers and words that every item starts from. An item that gives its own wins.
- `levels` makes each item once per level, as `<name>-<level>`, and that level's numbers win over the item's. In the example, one detailed `crate` becomes `crate-near`, `crate-mid` and `crate-far`. Each level is made from the detailed model, not from the level before it. Name every output that you want in `job.outputs`.
- `service` moves a job. `services.<name>.connector` says how to reach it, and is its name when left out.
- `models` names model files: `image`, `text`, `pixels` and `family` for `paint`. `mesh` for `shape` only names the model in the record. `long`, `short` and `text` for `sound`. `sources` beside it says where to get them, for `--ready`: a `page`, a `licence`, and the size in bytes of each of its `files`.
- `size` applies to a rented computer: `gpu`, its price name `rate`, `cores`, `memory_gib`, `minutes`, `start_minutes` (10) and `at_once`.
- `services.<name>.at_once` is the most jobs that run on that service together, of every kind and from every command on this computer. Jobs over it wait. `size.at_once` then also limits its own kind across commands. Without it, each command has only the `at_once` of its kind, and no limit on this computer. A [batch](workflows.md#many-at-once) uses 10 for a rented service and 1 for this computer when it is left out. Set it a little above what your account runs at once, because the service keeps the rest in line.
- `services.desktop.turn` is a command prefix that waits for a shared graphics card. `{job}` becomes the kind. A job with `"waits": false` skips it. `turn_folder` is where it runs.
- `services.desktop.environment` sets `COMFY_HOME`, `COMFY_PYTHON`, `TRELLIS_HOME` and `TRELLIS_WEIGHTS`. Without the first two, ComfyUI is looked for in [its usual places](first-picture.md#get-ready). An empty `COMFY_HOME` turns that off. `COMFY_ARGUMENTS` adds options to ComfyUI, such as `--vram-headroom 4 --disable-pinned-memory` to leave memory to other programs. If ComfyUI stops with an access violation while it loads a model, add `--disable-dynamic-vram`, and use `--reserve-vram 4` in place of `--vram-headroom 4`. `COMFY_PORT` moves it from port 8199.
- A `local.json` beside the settings file adds private fields to a service, such as paths, and under `store` to a [place](workflows.md#keeping-originals). Keep it out of version control.

### Keep a master, then cut it down

`shape` makes the master: the most detailed model you will have. A film renders it as it is, and `finish` cuts every game version from it, so nothing is lost twice. Keep the master in a [store](workflows.md#keeping-originals), and give `finish` its `artifactId` so that each game version leads back to it. This content keeps one for film:

```json
"prop": {
  "shape": { "ask": { "detail": 1536, "presimplify": 8000000, "full_faces": 1000000, "pixels": 4096, "lossless": true } },
  "finish": { "ask": { "faces": 8000, "pixels": 1024, "method": "wrap" } }
}
```

A finer master has more small gaps to keep closed, so it needs more triangles when it is cut: a planked crate tore at 5,000 and held at 8,000. Its master was 66 MB, against 8 MB with the usual numbers.

Roblox takes at most 20,000 triangles in one mesh. It makes simpler versions of a mesh for distance by itself when `RenderFidelity` is `Automatic`, so one game version is usually enough. Use `levels` for an engine that needs each one made, or for a separate close-up.

## Connectors

| Connector | Runs a job | Settings |
| --- | --- | --- |
| `desktop` | On this computer | `python`, `blender`, `turn`, `turn_folder`, `environment` |
| `modal` | On computers rented from Modal | `volume`, `ledger`, `idle_seconds` billed after a job (5) |
| `hand` | By a person, for a tool that programs may not use | `inbox` |

A connector is one file, `compute/connect_<name>.py`, with `run(work, pairs)`, and optional `missing(work)`, which lists what has to be installed or set first. `run.py <kind> --ready` prints that list, or that the kind is ready, and makes nothing. For ComfyUI it asks ComfyUI's own Python for its packages and model folders. One for another rental service gives `cloud.run` a way to ask its prices and what it has billed this month, and a way to open it and send one command with its files. It can add `look`, which says where a computer that could not be closed still shows, such as `its own account page shows`. `make` shows that warning. A program that calls `Compute` itself finds it in the command's `stdout`, on a line that starts with `at the end: `. Set `TOGETHER = True` in the file when one process can run many of its jobs at once. A [batch](workflows.md#many-at-once) then opens each rented setup once for all of its jobs. Such a connector raises `RuntimeError` only when the job itself failed, because any other error makes the next job open the setup again. That matters on Modal, which soon refuses to open more. The error that it names as busy must mean that nothing was started, because the command is then sent again. The cap, the ledger, parallel jobs and records are shared. A connector of your own can sit in any folder on `PYTHONPATH`.

`hand` exists for Midjourney, whose rules forbid automation. The first run writes a text file for each item in `inbox`, with the prompt to paste, and copies of its reference pictures. The result has the stage `wait`. If you change or stop the work instead, delete those files yourself. Make the picture, save it under the PNG name in that text file, and run the same job again to take it in. A changed prompt or reference asks for a new picture.

## Spending

Before a rented job starts, its worst cost is added to the worst cost of every running job, and to the larger of the finished jobs in the ledger and the month's metered cost that the service reports. Give every rented service the same `ledger`, so that they share one cap. A total above the cap refuses the job and starts nothing. With `at_once` on the service, or in a batch, a job that would fit once running jobs give back what they did not use waits for them instead. It is refused only when it cannot fit. Such a job also waits up to an hour, not two minutes, when the service refuses for a rate or account limit. The first use of a kind also builds its computer image. That build is metered by Modal and counted afterwards, not reserved. Keep a spending limit in the Modal account too. A job that was cut off, such as by a crash, is counted up to five minutes after its last sign of life, once the next job starts. A connector must therefore stop its computers when the command that rented them is gone, as Modal does.

Modal keeps its key in its own configuration file. Install `modal` in the Python that runs `compute/run.py`, sign in with `modal token new`, and put the model files in the volume under `paint/`, `shape/` and `sound/`. `paint/` and `sound/` keep the folder names of ComfyUI, such as `sound/checkpoints/` and `sound/text_encoders/`.

The consumer owns prompts, model licenses, budgets and acceptance.
