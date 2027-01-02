# Architecture

The [package index](../README.md#generate) maps each import to its [public contract](api.md). Consumers own art direction, authored briefs, credentials, rights policy and final acceptance.

A coding agent on a current frontier model normally operates Generate. The library does not need one: any code can call its API.

- `src/core` binds records without providers, filesystems, engines or scene frameworks. `tools/check-boundary.luau` enforces that separation.
- `src/audio` and `src/mesh` read bytes without a filesystem or process. Audio checks Ogg checksums and declared lengths. It neither generates audio nor decodes compressed samples.
- `src/image` separates pixel codecs and deterministic processing from the injected provider.
- `src/blender` owns the modelling script and validates recipes. An injected host runs Blender. `src/compute` checks a job and binds its results to records. An injected host starts the runner in `compute/`, which holds the Python workers and the service settings. `src/studio` supplies calls and readback scripts for an agent to run.
- `src/workflow` is an optional layer above these. It runs injected makers in order, waits for decisions and derives what is current from an append-only history. Its engine imports only core and the store. Separate adapters turn `src/compute`, `src/blender` and `src/image` into makers. `src/store` keeps bytes in injected places. `compute/make.luau` supplies both with effects, and `compute/batch.luau` advances many pieces of work side by side in it, and sends their jobs to one `compute/serve.py`. The ledger in `compute/budget.py` alone decides when a job may start.
- `src/roblox` handles engine destinations, project inputs, journals, delivery, readback, permissions and audits.

Canonical `gen-fp2` fingerprints bind records; SHA-256 digests bind artifact bytes. Neither establishes truth, rights or authority.

Receipts retain execution, compensation and checkpoint data without an executor implementation in core. A manifest is data selected from an unchanged accepted receipt. Consumers retain originals and verify their own runtime acceptance. [The API](api.md) owns public contracts.
