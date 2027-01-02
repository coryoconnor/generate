--!strict

local fs = require "@std/fs"
local json = require "@std/json"
local process = require "@std/process"
local Test = require "./harness"

local describe, it, expect = Test.describe, Test.it, Test.expect

local FIXTURES = "tests/fixtures/compute"
local UNSET = "import os, subprocess, sys; [os.environ.pop(name, 0) for name in ('COMFY_HOME', 'COMFY_PYTHON', 'OneDrive')]; "
	.. "sys.exit(subprocess.run([sys.executable, *sys.argv[1:]]).returncode)"

describe("readiness and film", function()
	it("says what a tool lacks without running it, and refuses a film it cannot make", function()
		local root = "build/ready-spec"
		if fs.exists(root) then fs.removeDirectory(root, { recursive = true }) end
		fs.createDirectory(root .. "/in", { makeParents = true })
		local services: { [string]: { [string]: unknown } } = {
			desktop = { blender = "no-such-blender", python = { paint = "python" }, environment = { COMFY_HOME = "" } },
			me = { connector = "hand" },
			modal = { volume = "models" },
		}
		local jobs: { [string]: { [string]: unknown } } = {
			paint = { service = "desktop" },
			film = { service = "desktop" },
			finish = { service = "modal" },
			sound = { service = "me" },
		}
		local function save()
			local settings = { cap = { dollars_a_month = 0 }, services = services, jobs = jobs }
			fs.writeStringToFile(root .. "/settings.json", json.serialize(settings))
		end
		save()
		local function says(kind: string, more: { string }, words: { string })
			local arguments = { "python", "compute/run.py", kind, "--settings", root .. "/settings.json" }
			table.move(more, 1, #more, #arguments + 1, arguments)
			local ran = process.run(arguments)
			expect(ran.ok):toBe(false)
			for _, word in words do
				expect(ran.stderr):toContain(word)
			end
		end
		says("paint", { "--ready" }, { "set COMFY_HOME" })
		says("film", { "--ready" }, { "no program no-such-blender" })
		says("finish", { "--ready" }, { "no `ledger`", "no `size`" })
		says("sound", { "--ready" }, { "not used by hand", "no `inbox`" })
		says("film", {}, { "IN=OUT" })
		services.desktop.environment = {
			COMFY_HOME = root .. "/comfy",
			COMFY_PYTHON = "python",
			COMFY_ARGUMENTS = "--vram-headroom 4",
		}
		services.desktop.python = { paint = "python", sound = "python" }
		jobs.sound.service = "desktop"
		jobs.paint.models = { image = "flux[dev].bin", text = "text.bin", pixels = "gone.bin", family = "flux3" }
		jobs.sound.models = { short = "short.bin", long = "long.bin", text = "text.bin" }
		local built = { "diffusion_models/flux[dev].bin", "text_encoders/text.bin", "checkpoints/short.bin" }
		assert(process.run({ "python", "-B", FIXTURES .. "/comfyui.py", root .. "/comfy", table.unpack(built) }).ok)
		save()
		says("paint", { "--ready" }, { "paint cannot run on desktop: ComfyUI has no model gone.bin", "models" })
		local sound = { "python", "compute/run.py", "sound", "--settings", root .. "/settings.json", "--ready" }
		expect(process.run(sound).ok):toBe(true)
		jobs.paint.models = nil
		save()
		says("paint", { "--ready" }, { "name no `image` model", "name no `family` model" })
		fs.writeStringToFile(root .. "/in/house.glb", fs.readFileToString "tests/fixtures/mesh/house.glb")
		local bad: { [string]: number | string } = { seconds = 0, width = 101, rate = 7, start = "a" }
		for field, value in bad do
			local item: { [string]: string | number } = { name = "house", model = "house.glb" }
			item[field] = value
			fs.writeStringToFile(root .. "/in/request.json", json.serialize { items = { item } })
			says("film", { `{root}/in={root}/out` }, { field == "width" and "each side is even" or `\`{field}\`` })
		end
	end)

	it("finds ComfyUI, and is ready only when it could make the picture", function()
		local root = "build/comfy-spec"
		if fs.exists(root) then fs.removeDirectory(root, { recursive = true }) end
		local home = root .. "/Downloads/ComfyUI_windows_portable/ComfyUI"
		local built = { "diffusion_models/a.safetensors", "text_encoders/b.bin", "other/vae/c.bin" }
		assert(process.run({ "python", "-B", FIXTURES .. "/comfyui.py", home, table.unpack(built) }).ok)
		local function model(tensors: string, size: number)
			local text = string.pack("<s8", tensors) .. string.rep("x", size)
			fs.writeStringToFile(home .. "/models/diffusion_models/a.safetensors", text)
		end
		local environment: { [string]: string? } = { COMFY_PYTHON = "python", COMFY_PORT = "8199" }
		local source = { page = "the publisher's page", licence = "free for all", files = { ["c.bin"] = 2.5e9 } }
		local models = { image = "a.safetensors", text = "b.bin", pixels = "c.bin", family = "flux3" }
		local function asks(ok: boolean, ...: string)
			local desktop = { python = { paint = "python" }, environment = environment }
			local paint = { service = "desktop", models = models, sources = { source } }
			fs.writeStringToFile(
				root .. "/settings.json",
				json.serialize {
					cap = { dollars_a_month = 0 },
					services = { desktop = desktop },
					jobs = { paint = paint },
				}
			)
			local ran = process.run(
				{ "python", "-c", UNSET, "compute/run.py", "paint", "--settings", root .. "/settings.json", "--ready" },
				{ env = { HOME = root, USERPROFILE = root } }
			)
			for _, words in { ... } do
				expect(ran.stdout .. ran.stderr):toContain(words)
			end
			expect(ran.ok):toBe(ok)
		end
		local tensors = '{"__metadata__":{"format":"pt"},"w":{"dtype":"U8","shape":[9],"data_offsets":[0,9]}}'
		model(tensors, 8)
		asks(
			false,
			"a.safetensors is empty or not all there",
			"no model c.bin; it goes in",
			"get c.bin (2.5 GB) from the pub"
		)
		asks(false, "free for all")
		model(tensors, 9)
		fs.writeStringToFile(home .. "/extra_model_paths.yaml", "models/other")
		asks(true, "paint is ready on desktop")
		fs.writeStringToFile(home .. "/models/text_encoders/b.bin", "")
		asks(false, "b.bin is empty")
		fs.writeStringToFile(home .. "/models/text_encoders/b.bin", "model")
		fs.createDirectory(home .. "/models/text_encoders/Deep")
		fs.writeStringToFile(home .. "/models/text_encoders/Deep/d.bin", "model")
		fs.writeStringToFile(home .. "/models/text_encoders/e.gguf", "model")
		models.text = "deep/d.bin"
		asks(false, 'ComfyUI calls a model "Deep', "write it that way")
		models.text = "e.gguf"
		asks(false, "no model e.gguf")
		models.text, models.family = "b.bin", "flux9"
		asks(false, "does not know the model family flux9")
		fs.removeDirectory(home .. "/stand_in-1.0.dist-info", { recursive = true })
		asks(false, "has no stand-in, which ComfyUI needs")
		local same = "import os, sys; sys.path.insert(0, 'compute'); import comfyui; "
			.. "print(os.path.isabs(comfyui.settled({**os.environ, 'COMFY_PYTHON': 'python'})['COMFY_PYTHON']))"
		expect(process.run({ "python", "-B", "-c", same }).stdout):toContain "True"
		environment.COMFY_HOME = root
		asks(false, "which is not ComfyUI")
		environment.COMFY_HOME, environment.COMFY_PYTHON = nil, nil
		fs.createDirectory(root .. "/Downloads/ComfyUI_windows_portable/python_embeded")
		fs.writeStringToFile(root .. "/Downloads/ComfyUI_windows_portable/python_embeded/python.exe", "")
		asks(false, "python_embeded")
	end)

	it("names a file that is not there, or cannot be read, without a traceback", function()
		local root = "build/plain-spec"
		if fs.exists(root) then fs.removeDirectory(root, { recursive = true }) end
		fs.createDirectory(root, { makeParents = true })
		fs.writeStringToFile(root .. "/broken.json", "{")
		local function refuses(words: string, ...: string)
			local ran = process.run { "python", "compute/run.py", "paint", ... }
			expect(ran.ok):toBe(false)
			expect(ran.stderr):toContain(words)
			expect(string.find(ran.stderr, "Traceback", 1, true)):toBe(nil)
		end
		refuses("there is no", "--settings", root .. "/none.json")
		refuses("is not valid JSON", "--settings", root .. "/broken.json")
		fs.writeStringToFile(root .. "/broken.json", "{}")
		refuses("has no `cap`", "--settings", root .. "/broken.json")
		fs.writeStringToFile(root .. "/broken.json", '{"cap":[],"services":{"den":[]},"jobs":{"paint":[]}}')
		refuses("name no service for paint", "--settings", root .. "/broken.json", "--ready")
		refuses("compute.md shows one", `{root}/in={root}/out`)
		fs.createDirectory(root .. "/in")
		local wrong: { [string]: string } =
			{ ["[]"] = "not a JSON object", ['{"items":[1]}'] = "a list of JSON objects" }
		for text, words in wrong do
			fs.writeStringToFile(root .. "/in/request.json", text)
			refuses(words, `{root}/in={root}/out`)
		end
		fs.writeStringToFile(root .. "/in/request.json", '\239\187\191{"items":[{"name":"a","prompt":" "}]}')
		refuses("the prompt is empty", `{root}/in={root}/out`)
	end)
end)

return nil
