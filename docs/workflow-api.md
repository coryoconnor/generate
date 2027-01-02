# Workflow and store API reference

The [guide](workflows.md) explains how the steps, reviews and places work together.

## Workflow

`require "@generate/src/workflow"` runs the steps of a [workflow](workflows.md), stops for reviews and makes again only what changed. It calls injected makers and knows no tool.

- `Workflow.read(name, value)` checks a workflow from decoded settings and returns it, or `nil, reason`.
- `Workflow.open(workflow, order)` starts a `Work` from `{ id, words, seed?, metres?, ask?, rights?, briefFingerprint?, mark? }`, or returns `nil, reason`.
- `Workflow.advance(config, work)` runs makers until the work is `done`, `stopped`, `waiting` (with `step`, `who` and `reason`) or `failed`. It calls `config.save` after every event. Go on from the `work` it returns. `who` is `maker` when a maker waits for a person.
- `Workflow.adopt(work, workflow)` gives open work other steps and keeps its history.
- `Workflow.decide(config, work, decision)` records `approve`, `again`, `change`, `drop` or `stop`, saves, and returns the new work or `nil, reason`. An approval first checks the files that it covers. A decision says `actor`, and can say `context` (`shared` unless given), `blind`, `certainty` and `note`.
- `Workflow.views(work)` lists each step with its `status` (`blocked`, `make`, `review`, `stuck` or `done`), `candidates`, `chosen` and current `ask`.
- `Workflow.items(work)` lists each version made with its `standing` and the `places` that keep it. The [labels](workflows.md#what-is-left-and-what-goes) are explained in the guide.
- `Workflow.arrivals(config, work)` lists each kept original, and the newest history in each place, as `{ place, name, since, arrival, problem? }`.
- `Workflow.tidy(config, work, { apply, originals })` returns the new work and a list of `{ path, place?, why, bytes, problem? }`, or `nil`, an empty list and the reason. It changes nothing unless `apply` is true. An entry with a `problem` stays.
- `Workflow.stopped(work)` is true after a `stop` that no later decision took back.
- `Workflow.encode(work)` and `Workflow.decode(value)` write and check the saved record. A changed history is refused.
- `Workflow.receipt(work, brief, run)` builds a `Generate.Receipt` from finished work, and raises unless the work was opened with that brief. The first file of the last step that judges nothing takes the semantic ID of the brief.
- `Workflow.brief(workflow, value, id, words, digest)` turns decoded settings into `{ brief, criteria, rights }`, or returns `nil, reason`. The digest of `criteria` is the rubric fingerprint.
- `Workflow.recipe(config, blender)` is a maker for [Blender recipes](api.md) and `Workflow.resize(config, image)` for `Image.deliver`. `config` is the `Workflow.Config` that they join.
- `Workflow.compute(config)` returns a maker for every [compute job](compute.md), from a `Compute.Config`.

A `Maker` has `run(call)`. Its optional `fields` are the setting names it knows. Its optional `ready(content)` returns what is missing or `nil`, and is asked once, before anything is made. With `single`, it is asked for one version at a time, so each paid one is saved. `run` returns one list of files for each of `call.options`, already written to their locators, and can name unusable ones in `problems`. `Workflow.advance` checks each file against its digest. `config.tell` hears about progress.

Public types ([src/workflow/init.luau](../src/workflow/init.luau)): `Workflow.Action`, `Workflow.Briefed`, `Workflow.Call`, `Workflow.Config`, `Workflow.Decision`, `Workflow.Event`, `Workflow.Fields`, `Workflow.File`, `Workflow.Input`, `Workflow.Item`, `Workflow.Made`, `Workflow.Maker`, `Workflow.Option`, `Workflow.Order`, `Workflow.Original`, `Workflow.Progress`, `Workflow.Removal`, `Workflow.Reply`, `Workflow.Standing`, `Workflow.Status`, `Workflow.Step`, `Workflow.View`, `Workflow.Work`, `Workflow.Workflow`.

## Store

`require "@generate/src/store"` keeps files in named places, each under a label and the start of its SHA-256.

- `Store.keep(store, bytes, label, extension, places)` writes the file to every place that lacks it, reads each copy back, and returns `{ ok, name, digest }` or `{ ok = false, place, reason }`. It never writes over a file.
- `Store.fetch(store, name, digest, places)` returns the first copy whose bytes match the digest.
- `Store.remove(store, name, digest, place, preview?)` removes one file if its bytes match the digest, and returns `nil` or the reason it stays. A last argument of `true` only checks.
- `Store.arrival(store, name, bytes, place)` asks a place whether it has the file: `arrived`, `waiting` or `unknown`. It is `here` when the place has no `arrived(name, bytes)` of its own.
- `Store.folder(root, host)` is a place on this computer. The host can add `free(path)`, the bytes left or `nil`, and `arrived(path, bytes)`.

Public types ([src/store/init.luau](../src/store/init.luau)): `Store.Arrival`, `Store.Confirmed`, `Store.Fetched`, `Store.Folder`, `Store.Kept`, `Store.Place`, `Store.Store`.
