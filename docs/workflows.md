# Workflows

A workflow is a list of steps that turns words into an asset. It can run straight through, or stop for a person at any step. Both use the same engine, and your settings say which.

The layers are separate, so each can change alone:

| Layer | Decides | Where you set it |
| --- | --- | --- |
| Order | What you want: the words, the size, the seed | Each request |
| Workflow | Which steps, where to stop, who reviews, what to keep | `workflows` in the settings |
| Maker | How one step is done: a [compute job](compute.md), or any function you supply | `makers`, or the settings of the compute job |
| Store | Where originals are kept | `store` in the settings |

The workflow knows no tool, and the store knows no workflow. You can use either alone.

## One command

```console
lute run compute/make.luau new prop barrel "a small oak barrel" metres=0.9
```

With no `--settings`, this uses [`compute/quick.json`](../compute/quick.json): one picture, one model, one game-size GLB, all on this computer, with no stops. It needs the [tools of those jobs](compute.md): ComfyUI with its models, TRELLIS.2 and Blender. [Your first picture](first-picture.md) covers ComfyUI, and makes a picture alone. Set `TRELLIS_HOME` and `TRELLIS_WEIGHTS`, or copy the file and put a `local.json` beside it. From an installed package, use its path under `.lpm/`.

The work is saved in `made/<id>` after every result, so you can close everything and go on later. A job that finished just before a crash is picked up, not made again. Later commands remember the settings file. `show` lists each version and its file. Run the command with no words to see the rest: `approve`, `again`, `change`, `drop`, `stop`, `adopt` and `run`.

## Many at once

```console
lute run compute/make.luau batch props.json --settings settings.json
```

```json
{ "orders": [
  { "workflow": "prop", "id": "barrel", "words": "a small oak barrel", "metres": 0.9 },
  { "workflow": "prop", "id": "stool", "words": "a three-legged stool", "seed": 7, "ask": { "finish": { "faces": 3000 } } }
] }
```

- Every order goes to its next step as soon as its own last one is done. None waits for another, and they can use different workflows. Each [service](compute.md#settings) limits how many jobs run together.
- A mistake in the file is refused before anything starts. After that, an order that fails or waits leaves the others alone. Run the same command again to go on: finished jobs are not made or paid for again. An order whose words or numbers in the file changed is refused; use `change`, or a new ID.
- Orders that wait for a review are listed together at the end, with their versions. They are also in `made/props.batch.json`. To answer together, add `"action"` to those orders in that file, with `"number"` or `"ask"` where the [decision](#what-a-review-can-do) needs one, and pass it back with `--answers made/props.batch.json --by NAME`. An answer counts once: it is skipped when its work has moved on. A run without `--answers` stops before it writes over answers in that file.
- The end also gives the time and cost of each order, and why any failed. The cost is for what was made; the [ledger](compute.md#spending) also has the jobs that failed.
- While a batch runs, it says when a service whose connector is [`TOGETHER`](compute.md), such as Modal, is busy or cannot give its bill. After the report it names any rented session that could not be closed, and how to check it, because that may keep costing money. A single job says so too, and its files are kept.
- After a crash, orders can still be marked as busy. When no command and no job from it is still running, add `--unlock`.

## Directed work

```json
"store": {
  "drive": { "connector": "folder", "folder": "~/synced/masters" },
  "shelf": { "connector": "folder", "folder": "~/masters" }
},
"workflows": {
  "prop": {
    "content": "prop",
    "steps": [
      { "id": "paint", "uses": "paint", "tries": 4, "review": "director", "ask": { "prompt": "{words}, one whole object, plain background" } },
      { "id": "shape", "uses": "shape", "keep": ["drive", "shelf"] },
      { "id": "finish", "uses": "finish", "ask": { "faces": 8000, "method": "wrap" } },
      { "id": "look", "uses": "preview", "judges": "finish", "review": "director" }
    ]
  }
}
```

This paints four pictures and waits. After the director picks one, it makes the model, keeps the original in two places, cuts the game version, takes pictures of it, and waits again.

- `uses` names the maker. The compute jobs are `paint`, `shape`, `finish` and the others.
- `from` lists the earlier steps whose files this step reads. It is the step before when left out. Use `[]` for none.
- `tries` is how many to make at once. More than one needs a `review` to choose.
- `review` names who must approve. Only that name can. Put reviews before the steps that cost the most.
- `judges` is for a step that only shows another step's result, such as pictures of a model. Approving it approves the model. No later step uses the model before that.
- `keep` lists the places in `store` that receive the chosen files.
- `files` names the files to expect, with `{name}` for the version. Set it for `script`, `python` and a `finish` with [levels](compute.md#settings).
- `ask` holds the numbers and words of the step. The order can change them, and so can a review. They win over the settings of the job. `{words}` in a `prompt` becomes the words of the order. `words` replaces those words for one step.

An unknown field is refused, so a slip in `review` cannot skip a person. Every maker, place and setting is checked before the first step runs. So are the programs, folders and ComfyUI models that the unmade steps need, and the sign-in of a rented service.

Besides the [compute jobs](compute.md), the command has two makers of its own. `recipe` builds simple shapes in Blender from `parts` ([fields](../src/blender/init.luau)), within `triangles` and an optional `size`. `resize` makes a PNG of `width` by `height` from the step before.

## Approved for delivery

Roblox delivery takes only work that a brief asked for and a reviewer accepted. Name a brief after the workflow:

```json
"briefs": {
  "prop": {
    "kind": "rigid-mesh", "target": "roblox", "views": ["look"],
    "rubric": "prop", "criteria": "One whole object. It matches the picture, and nothing is torn or floats.",
    "requiredRights": ["source"], "rights": { "source": { "state": "known", "value": "generated:our-pipeline" } }
  }
}
```

The command prints `criteria` at each pause. Finished work then has `receipt.json`, the whole history, and `manifest.json`, which [Roblox delivery](native-codegen.md) takes. The last step needs a review. The reviewer must not be the maker, unless the brief says `"independence": "optional"`: add `--independent` to an approval only when that is true, and `--blind` when they did not know who made it. `style`, `description`, `constraints`, `semanticId` (the ID of the work) and `blindness` are optional. `views` names reviewed steps. The brief is fixed when the work begins. Both files are removed as soon as anything about the work changes, and written again when it is finished and approved.

## What a review can do

| Decision | Effect |
| --- | --- |
| `approve` | Go on from this version. It can be an older one. |
| `again` | Make more with the same numbers and new seeds |
| `change` | Change a number or the words of a step, and make it again |
| `drop` | Set a version aside, such as an agent that removes broken ones first. Approving it takes it back. Only the one who approved a version can drop it. |
| `stop` | End here. A later approval, `again` or `change` goes on. |

A decision can name any step that was reached, so going back is the same as deciding. Each version records exactly what it was made from. A change makes anew only what depends on it. Going back to an earlier choice uses what it already made, and costs nothing. An approval stands for the exact files it was given for, and lapses when they are made anew. Approving checks that those files are unchanged since they were made. To keep a version that you edited by hand, bring it in with a maker of your own.

A version that cannot be used, such as an unreadable model, is set aside and the others stay. When none is left, the work asks for `again` or `change`.

Work that is open keeps the steps it began with. `adopt` gives it the steps that the settings have now, and keeps what it made. A later change to the settings of a job applies to the next version that is made.

Generate never decides. It waits, and your own workflow shows the versions and brings back the answer. The name given with a decision is a record, not a lock.

A `preview` step takes its angles from `turns` in the step. Without them it makes one, or four with `"studio": true`. Angles in `jobs` or `content` do not count here.

## Keeping originals

A kept file has a name that a person can read and the start of its SHA-256, such as `prop/crate-3f9a2c71/shape-1-65b0cd492310.glb`. The mark after the ID belongs to one piece of work, so two with the same ID share nothing, and nothing is written over. A copied work folder does share its originals, so start new work instead. The record has the whole digest. Every copy is read back and checked. When the work is done, its history goes beside the files. In a host of your own, read large files in one piece with `fs.readIntoBuffer`, as `compute/files.luau` does, because `fs.readFileToString` takes minutes on a synced drive. The store opens only the paths it builds. It never lists them, and removes one only through `tidy --originals`. If a working file is lost, the next step that needs it fetches the kept one. When one copy is damaged, another is used.

A `folder` place is a folder on this computer. Its path differs on each one, so put it in `local.json` beside the settings, as `{ "store": { "shelf": { "folder": "D:/masters" } } }`, and let the shared settings give only the name and the connector. Create it once: a folder that is missing, such as a drive that is not connected, is an error and is never made again. So is a full one. The work stops there and goes on with `run`, without making anything again. A place with too little room is refused before anything is written. It can be one that a service such as Google Drive syncs. The check reads the local copy, so it does not prove that the upload finished. [Confirm that separately](#whether-an-original-arrived). Such a folder also passes on deletions, so name a second place outside it. A rented computer is never a place: it holds only the models that its jobs read. Another kind of place is a `Store.Place` of your own, from Luau.

### Whether an original arrived

`arrivals` lists the originals of all work that have not reached their place, and for how long. `arrivals <id>` does so for one. Work never waits for an upload, so ask later. It gives one of these answers:

| Answer | Meaning |
| --- | --- |
| `arrived` | The place confirms it, with a checksum of the same bytes |
| `still waiting` | It is only on this computer so far |
| `can't tell` | Nothing shows that it arrived, or the kept file is missing or damaged |
| `saved on this computer` | The place has no way to confirm more than that |

Add `"confirm": "google-drive"` to a `folder` place that Google Drive for desktop syncs on Windows, and to no other folder: a copy of a file takes the notes along. It compares the file with the checksum that Drive notes beside it once the upload is done. Google does not document those notes, so anything that does not fit gives `can't tell`. So does every other system. Until such a place says `arrived`, `tidy` counts nothing there as a good copy, and an older history stays beside the new one.

## What is left, and what goes

`files <id>` gives each file one label, worked out from the history and never stored:

| Label | Meaning | `tidy` |
| --- | --- | --- |
| `used` | It is a finished result, or a result came from it | Keeps every result. Removes the working copy of an earlier step only after it reads the original back, and its place [confirms it](#whether-an-original-arrived) where it can. |
| `waiting` | A decision or a step is still to come | Refuses to run |
| `spare` | A good version that is not in use, also one from before a change of numbers | Removes |
| `replaced` | Made from an earlier choice, or by a step that `adopt` took away | Removes |
| `dropped` | Someone set it aside | Removes |
| `unusable` | Part of a version that failed its checks | Removes |
| `abandoned` | Its work was stopped before it was finished | Removes |
| `removed` | Already gone; the history still describes it | |
| `unknown` | Generate did not make it | Never touches |

- `tidy <id>` only lists. `--yes` removes what it listed. Work that is still going must finish or be stopped first.
- Originals in the store stay unless you add `--originals`, and then only those that nothing uses go.
- A file that changed since it was made stays, and so does a copy whose original is missing or damaged. Work also never writes over a file that you edited: it stops and names the file.
- `list` shows all the work, its size and how long it has been quiet. It marks unfinished work as perhaps abandoned after 30 days. It never stops or removes anything: a person does that with `stop`, then `tidy`.
- Working copies in `scratch` go by themselves when a step finishes. They stay after a failure, so that `run` does not pay again. A file that failed its checks is only there, so look at it before you go on.
- The history is never removed. Each place has one copy of it, which replaces the one before. A removed version is made again if a later decision needs it, and that can cost money.

## Interface art

Generate covers the picture files that an interface uses, such as icons, symbols and decorative art: making, measuring, review records and delivery. The consumer builds the interface: layout, panels, text, colors, motion, and the fit to each screen and language. Generate does not lay out screens.

These are the defaults. A consumer can choose another method for any piece.

| Piece | Default | How to make it today |
| --- | --- | --- |
| Shapes and simple symbols | Draw them with code | Supply the script for a `python` or `script` job, or a maker of your own |
| Icon of an item that has a 3D model | Render that model | Supply the Blender script for a `script` job. A `preview` is for checking a model, and always has a background. |
| Painted decoration | Use an image model | The `paint` job, or an [image provider](api.md#image-providers) that you connect |
| Words | Real text, never part of a picture, except in a logo | The consumer's interface code |

No job makes finished icons. `resize` brings a PNG from any of these to its final size. It reads 8-bit RGB or RGBA only, so save a palette, greyscale or 16-bit PNG as one of those first.

The [agent that operates Generate](architecture.md) writes the drawing code and the interface code. Image models only paint pictures. One can also paint a rough picture of a screen to explore a look, but that picture is not shipped as the interface.

Judge the art in the real interface, at its real sizes and on the target devices. Make each of those a view in the brief, with a capture of the interface as evidence in the [packet](terms.md). In a workflow run [from Luau](#from-luau), a maker of your own can take the captures in a step that `judges` the art, and the view is the ID of that step. Each capture must list the judged art in its derivation's `parents`, or `Workflow.receipt` raises an error. Models are weaker at judging whether a screen works, so the decision belongs to the consumer's reviewer.

## From Luau

[`Workflow`](workflow-api.md#workflow) is the engine without the command. Ready-made makers cover Blender recipes and resizing. Supply one for another tool, such as an image provider, Studio or a video model. A maker that needs a person answers `waiting`. The [example](../examples/workflow.luau) runs both ways from one order.

Give the order the `briefFingerprint` of the brief when you open the work, so that each review judges its rubric. `Workflow.receipt` then turns finished work into the [receipt](terms.md) of a brief, with one stage and review for each step, so `Generate.manifest` and Roblox delivery work as usual. Work that nobody approved gives a `produced` receipt, which cannot be delivered. Approve the last step to accept it. The brief decides whether a reviewer must be independent and blind, and each decision must say so.
