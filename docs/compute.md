# Compute jobs

`compute/run.py` runs one kind of art job on this computer or on a rented one. The caller names the kind. The settings file names the service, so no caller changes when a job moves.

| Kind | Makes | Needs |
| --- | --- | --- |
| `paint` | A PNG from a prompt and optional reference pictures | ComfyUI and a FLUX model |
| `shape` | A detailed GLB, and a small one when `faces` is set, from one picture | TRELLIS.2 |
| `finish` | A game-size GLB with baked color, roughness, metalness and normal pictures | Blender 4.5 |
| `preview` | Eevee pictures of a GLB | Blender 4.5 |

```console
python compute/run.py paint --settings settings.json jobs/crate=made/crate
```

Each `IN=OUT` pair is one job. `IN` holds `request.json` and the files it names. `OUT` receives the results, `times.json` and `receipt.json`, which records the service, seconds, dollars and models. `seconds` includes waiting; `worked_seconds` on this computer does not. Items inside one request share one model load. Separate pairs run at the same time on a rented service.

## Requests

`request.json` holds `items`. Each item has a `name`, and:

- `paint`: `prompt`, `seed`, `width`, `height`, optional `references` and `steps` (16).
- `shape`: `image`, optional `seed` (42), `presimplify` (2,000,000), `full_faces` (200,000) and `faces`.
- `finish`: `full`, `metres`, then `faces` or `low`. Optional `measure` (`height`, else the longest side), `pixels` (1024), `metal` (true) and `reach` (0.03).
- `preview`: `model`, optional `turns` in degrees (`[35]`) and `pixels` (768).

Give `finish` the detailed GLB and `faces`. It removes surfaces that nobody can see from outside before it reduces the mesh, so hidden inner walls do not break through. A wall seen through an opening stays, and can still break through when `faces` is low: a vented lantern broke at 3,000 and held at 8,000. Look at a `preview` before you accept a model. It refuses when the mesh cannot reach `faces`. Use `low` only for a mesh reduced elsewhere.

## Settings

```json
{
  "cap": { "dollars_a_month": 30 },
  "services": {
    "desktop": { "python": { "paint": "python", "shape": "python" }, "blender": "blender" },
    "modal": { "volume": "generate-models", "ledger": "~/compute-ledger.jsonl" }
  },
  "jobs": {
    "finish": { "service": "desktop", "waits": false, "size": { "cores": 8, "memory_gib": 16, "minutes": 10, "at_once": 5 } }
  }
}
```

- `jobs.<kind>.service` is the one setting that moves a job.
- `jobs.<kind>.models` names model files: `image`, `text`, `pixels` and `family` for `paint`.
- `jobs.<kind>.size` applies to a rented computer: `gpu`, its price name `rate`, `cores`, `memory_gib`, `minutes`, `start_minutes` (10) and `at_once`.
- `services.desktop.turn` is a command prefix that waits for a shared graphics card. `{job}` becomes the kind. A job with `"waits": false` skips it. `turn_folder` is where it runs.
- `services.desktop.environment` sets `COMFY_HOME`, `COMFY_PYTHON`, `TRELLIS_HOME` and `TRELLIS_WEIGHTS`.
- A `local.json` beside the settings file adds private fields to a service, such as paths. Keep it out of version control.

## Spending

Before a rented job starts, its worst cost is added to the larger of the ledger and the month's metered cost that Modal reports. A total above the cap refuses the job and starts nothing. The first use of a kind also builds its computer image. That build is metered by Modal and counted afterwards, not reserved. Keep a spending limit in the Modal account too.

Modal keeps its key in its own configuration file. Install `modal` in the Python that runs `compute/run.py`, sign in with `modal token new`, and put the model files in the volume under `paint/` and `shape/`.

The consumer owns prompts, model licenses, budgets and acceptance.
