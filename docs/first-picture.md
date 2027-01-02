# Your first picture

Generate can make a picture from words on your own computer. It uses [ComfyUI](https://github.com/Comfy-Org/ComfyUI), a free program that runs picture models. You need all of this only for pictures made on this computer. Without it, the rest of Generate works the same.

## What you need

| What | Where | Size |
| --- | --- | --- |
| Git and Rokit | [Git](https://git-scm.com/downloads), [Rokit](https://github.com/rojo-rbx/rokit#installation) | Small |
| Python 3.10 or newer, as `python` | [python.org](https://www.python.org/downloads/) | Small |
| ComfyUI | [Its installation guide](https://github.com/Comfy-Org/ComfyUI/blob/master/docs/installation.md). On Windows with an NVIDIA card, take the file named `ComfyUI_windows_portable_nvidia.7z`. | 2 GB |
| The three files of a picture model | [FLUX.2 klein](https://huggingface.co/Comfy-Org/Flux-2-Klein-4B/tree/main/split_files): `flux-2-klein-4b`, `qwen_3_4b_fp4_flux2` and `flux2-vae` | 11.9 GB |

It has been tried on Windows with an NVIDIA card that has 24 GB of memory, where making pictures added up to 14 GB to what was in use. Smaller cards, Linux and Mac have not been tried.

Read the model's license before you download it, because using it means that you accept it. FLUX.2 klein needs no account, and its Apache 2.0 license allows commercial use. It is a quick start, not the best model there is: [another one](#change-a-part) may follow your words better.

## Get ready

1. Open a terminal and run these commands, with the address of this repository in the first:

   ```console
   git clone <address> generate
   cd generate
   rokit install
   ```

2. Unpack ComfyUI in your home, Documents, Downloads or Desktop folder, in OneDrive or not. Generate looks for it there.
3. Ask what is still missing. This makes no picture and downloads nothing:

   ```console
   python compute/run.py paint --ready
   ```

Each line of the answer names one thing, and says where to get it or which folder it goes in. Run it again after each step, until it says `paint is ready on desktop`. It also finds a download that stopped halfway.

## Make it

```console
lute run compute/make.luau new picture barrel "a small oak barrel, plain light background"
```

The last lines name the picture, `made/barrel/paint-1.png`. The first took about a minute on that computer, mostly to start ComfyUI and load the model.

If it stops, it says why. Put that right, then go on with `lute run compute/make.luau run barrel`. For another picture, use another name in place of `barrel`.

## Change a part

Each part is a setting. Copy [`compute/quick.json`](../compute/quick.json), change the copy, and add `--settings my.json` to either command.

- **Another place for ComfyUI.** Set `COMFY_HOME` to the folder that holds its `main.py`. Generate uses the Python inside or beside that folder. Set `COMFY_PYTHON` if yours is elsewhere. Both can also go in the [settings](compute.md#settings). The ComfyUI desktop app keeps its parts in separate folders, so Generate does not find it.
- **Another model.** Change the file names under `models`, and its `family`, which is the type that ComfyUI's CLIP loader calls it. Set `steps` under paint's `ask` to what the model's page says. It has to be a FLUX model that loads as three files. `sources` holds only what `--ready` says about where to get them.
- **Better pictures.** [FLUX.3 klein](https://huggingface.co/black-forest-labs/flux-3-image-klein-comfy) followed the words better in one small trial, five pictures with each model, and took about three times as long for each picture. Its files are 20.3 GB: `flux3-image-klein-bf16.safetensors`, `qwen3vl_4b_bf16.safetensors` and the same `flux2-vae.safetensors`. Set `family` to `flux3`, and `steps` under paint's `ask` to 16. Its publisher advises long, detailed descriptions. It needs an account at Hugging Face. Its FLUX Kommunity License allows commercial use of the pictures only if you and your affiliates earn less than $5M a year. You must then also filter or review the pictures, and say that AI made them where the law asks for it.
- **Another program, or a person.** [Compute jobs](compute.md#connectors) explains how to paint by hand or through your own connector, and [workflows](workflows.md) how to use any function of yours.

To go from a picture to a 3D model, see [workflows](workflows.md#one-command).
