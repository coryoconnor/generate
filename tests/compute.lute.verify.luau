--!strict

local fs = require "@std/fs"
local json = require "@std/json"
local process = require "@std/process"
local Test = require "./harness"
local sha256 = require "./fixtures/sha256"

local describe, it, expect = Test.describe, Test.it, Test.expect

local FIXTURES = "tests/fixtures/compute"
local ROOT = "build/compute-spec"
local MODELS = { image = "picture-model" }
local CRATE: { [string]: json.Value } = { name = "crate", prompt = "a crate", seed = 7, width = 512, height = 512 }

type Options = { cap: number?, billed: string?, request: json.Value?, busy: string?, rush: string?, stray: string? }

local function start(name: string): string
	local root = ROOT .. "/" .. name
	if fs.exists(root) then fs.removeDirectory(root, { recursive = true }) end
	fs.createDirectory(root .. "/in", { makeParents = true })
	return root
end

local function run(root: string, service: string, options: Options)
	local request: json.Value = options.request or { items = { CRATE } }
	fs.writeStringToFile(root .. "/in/request.json", json.serialize(request))
	local settings = {
		cap = { dollars_a_month = options.cap or 5 },
		services = {
			desktop = { python = { paint = "python" }, turn = { "python", FIXTURES .. "/worker.py", "turn-{job}" } },
			modal = { volume = "models", ledger = root .. "/ledger.jsonl", idle_seconds = 0 },
		},
		jobs = {
			paint = {
				service = service,
				models = MODELS,
				size = { gpu = "small", rate = "gpu_hour_cost_small", cores = 1, memory_gib = 1, minutes = 60 },
			},
		},
	}
	fs.writeStringToFile(root .. "/settings.json", json.serialize(settings))
	return process.run({
		"python",
		"compute/run.py",
		"paint",
		"--settings",
		root .. "/settings.json",
		("%s/in=%s/%s"):format(root, root, service),
	}, {
		env = {
			PYTHONPATH = FIXTURES,
			PYTHONDONTWRITEBYTECODE = "1",
			FAKE_WORKER = FIXTURES .. "/worker.py",
			FAKE_BILLED = options.billed or "0",
			FAKE_BUSY = options.busy or "",
			FAKE_RUSH = options.rush or "",
			FAKE_STRAY = options.stray or "",
		},
	})
end

local function read(path: string): string return fs.readFileToString(path) end

describe("compute", function()
	it("makes the same thing on either service when one setting changes", function()
		local root = start "same"
		for _, service in { "desktop", "modal" } do
			local result = run(root, service, {})
			expect(result.stderr):toBe ""
			expect(result.ok):toBe(true)
		end
		local made = read(root .. "/desktop/made.txt")
		expect(string.find(made, "picture-model", 1, true) ~= nil):toBe(true)
		expect(read(root .. "/modal/made.txt")):toBe(made)
	end)

	it("takes a turn before a desktop job", function()
		local root = start "turn"
		expect(run(root, "desktop", {}).ok):toBe(true)
		expect(string.sub(read(root .. "/desktop/command.txt"), 1, 10)):toBe "turn-paint"
	end)

	it("refuses a rented job that could pass the cap, and starts nothing", function()
		local root = start "cap"
		local result = run(root, "modal", { cap = 1 })
		expect(result.ok):toBe(false)
		expect(string.find(result.stderr, "refused: paint could cost", 1, true) ~= nil):toBe(true)
		expect(fs.exists(root .. "/modal")):toBe(false)
		expect(fs.exists(root .. "/ledger.jsonl")):toBe(false)
	end)

	it("counts what the service has already billed against the cap", function()
		local root = start "billed"
		expect(run(root, "modal", { billed = "3" }).ok):toBe(true)
		expect(run(root, "modal", { billed = "4.5" }).ok):toBe(false)
	end)

	it("releases what it held when a rented job fails", function()
		local root = start "failed"
		local failed = run(root, "modal", { cap = 2, request = { items = { CRATE }, fail = true } })
		expect(failed.ok):toBe(false)
		expect(string.find(failed.stderr, "the job failed", 1, true) ~= nil):toBe(true)
		expect(run(root, "modal", { cap = 2 }).ok):toBe(true)
	end)

	it("refuses a returned file that would land outside the output folder", function()
		local root = start "stray"
		local result = run(root, "modal", { stray = "../stray.txt" })
		expect(result.ok):toBe(false)
		expect(result.stderr):toContain "outside the output folder"
		expect(fs.exists(root .. "/stray.txt")):toBe(false)
	end)

	it("adds the private fields of a service from the file beside the settings", function()
		local root = start "private"
		local turn = { "python", FIXTURES .. "/worker.py", "from-local" }
		fs.writeStringToFile(root .. "/local.json", json.serialize { desktop = { turn = turn } })
		expect(run(root, "desktop", {}).ok):toBe(true)
		expect(read(root .. "/desktop/command.txt")):toContain "from-local"
	end)

	it("keeps the whole request in the record of each job", function()
		local root = start "record"
		expect(run(root, "desktop", {}).ok):toBe(true)
		local record = read(root .. "/desktop/receipt.json")
		local digest = sha256(read(root .. "/desktop/made.txt"))
		expect(string.find(record, '"made.txt": "' .. digest .. '"', 1, true) ~= nil):toBe(true)
		for _, wanted in { '"prompt": "a crate"', '"seed": 7', '"image": "picture-model"', '"service": "desktop"' } do
			expect(string.find(record, wanted, 1, true) ~= nil):toBe(true)
		end
	end)

	it("says what is wrong with a request before it waits or spends", function()
		local root = start "wrong"
		local function refused(change: { [string]: json.Value }, why: string)
			local item: { [string]: json.Value } = {}
			for _, fields in { CRATE, change } do
				for key, value in fields do
					item[key] = value
				end
			end
			local result = run(root, "modal", { request = { items = { item } } })
			expect(result.ok):toBe(false)
			expect(string.find(result.stderr, why, 1, true) ~= nil):toBe(true)
			expect(fs.exists(root .. "/modal")):toBe(false)
		end
		refused({ prompt = " " }, "the prompt is empty")
		refused({ width = 500 }, "each side is a multiple of 16")
		refused({ references = { "../settings.json" } }, "no such file in the job folder")
		refused({ name = "a/b" }, "each item needs its own `name`")
	end)

	it("says what is wrong with a sound before it waits or spends", function()
		local root = start "wrong-sound"
		fs.writeStringToFile(root .. "/in/tune.ogg", "tune")
		local models = { long = "long-model", text = "words-model" }
		local job = { service = "desktop", models = models }
		fs.writeStringToFile(
			root .. "/settings.json",
			json.serialize { cap = {}, services = { desktop = {} }, jobs = { sound = job } }
		)
		local function refused(change: { [string]: json.Value }, why: string)
			local item: { [string]: json.Value } = { name = "rain", prompt = "rain", seed = 1 }
			for key, value in change do
				item[key] = value
			end
			fs.writeStringToFile(root .. "/in/request.json", json.serialize { items = { item } })
			local pair = ("%s/in=%s/out"):format(root, root)
			local command = { "python", "-B", "compute/run.py", "sound", "--settings", root .. "/settings.json", pair }
			local result = process.run(command)
			expect(result.ok):toBe(false)
			expect(result.stderr):toContain(why)
			expect(fs.exists(root .. "/out")):toBe(false)
		end
		refused({ seconds = 5 }, "give `model`, `long` or `short`")
		refused({ model = "short", seconds = 5 }, "the settings name no `short` model")
		refused({ model = "long" }, "give `seconds`")
		refused({ model = "long", seconds = 1001 }, "give `seconds`")
		refused({ model = "long", audio = "tune.ogg" }, "give `vary`")
		refused({ model = "long", audio = "gone.ogg", vary = 0.5 }, "no such file in the job folder")
	end)

	it("drives ComfyUI for pictures and sounds, one model at a time", function()
		local root = start "comfy"
		local free = "import socket; s = socket.socket(); s.bind(('127.0.0.1', 0)); print(s.getsockname()[1], end='')"
		local port = process.run({ "python", "-c", free }).stdout
		fs.writeStringToFile(root .. "/in/tune.ogg", "tune")
		local function job(kind: string, models: json.Value, items: { json.Value })
			fs.writeStringToFile(root .. "/in/request.json", json.serialize { models = models, items = items })
			return process.run({ "python", "-B", `compute/jobs/{kind}.py`, root .. "/in", root .. "/out" }, {
				env = { COMFY_HOME = FIXTURES, COMFY_PYTHON = "python", COMFY_PORT = port },
			})
		end
		local function made(kind: string, models: json.Value, items: { json.Value }, suffix: string)
			local result = job(kind, models, items)
			expect(result.stderr):toBe ""
			return function(name: string, wanted: { string })
				local text = read(`{root}/out/{name}.{suffix}`)
				for _, part in wanted do
					expect(text):toContain(part)
				end
			end
		end
		local sound = made("sound", { long = "long-model", short = "short-model", text = "words" }, {
			{ name = "click", prompt = "a click", seed = 1, seconds = 2, model = "short" },
			{ name = "calm", prompt = "calm", seed = 2, seconds = 60, model = "long" },
			{ name = "again", prompt = "calm", seed = 3, audio = "tune.ogg", vary = 0.65, model = "long" },
		}, "flac")
		sound("calm", { '"order": "1"', '"ckpt_name": "long-model"', '"seconds": 60', '"denoise": 1.0', '"steps": 8' })
		sound("again", { '"order": "2"', '"audio": "again.ogg"', '"denoise": 0.65', '"class_type": "VAEEncodeAudio"' })
		sound("click", { '"order": "3"', '"ckpt_name": "short-model"', '"seconds": 2' })
		local crash = { name = "bad", prompt = "crash", seed = 1, seconds = 2, model = "short" }
		local stopped = job("sound", { short = "short-model", text = "words" }, { crash })
		expect(stopped.ok):toBe(false)
		expect(stopped.stderr):toContain "ComfyUI stopped:"
		expect(stopped.stderr):toContain "fatal exception: stand-in"
		local picture = made("paint", { image = "picture", text = "words", pixels = "pixels", family = "flux3" }, {
			{ name = "crate", prompt = "a crate", seed = 7, width = 512, height = 512, references = { "tune.ogg" } },
		}, "png")
		picture("crate", { '"unet_name": "picture"', '"images.image0"', '"image": "0_0.ogg"', '"steps": 16' })
	end)

	it("runs a plain Python script on this computer with its own arguments", function()
		local root = start "python"
		fs.writeStringToFile(
			root .. "/in/draw.py",
			"import json, pathlib, sys\npathlib.Path(sys.argv[2], 'made', 'seen.json').write_text(json.dumps(sys.argv[1:]))\n"
		)
		local item =
			{ name = "draw", script = "draw.py", folders = { "made" }, arguments = { "--into", "{root}", "--big" } }
		fs.writeStringToFile(root .. "/in/request.json", json.serialize { items = { item } })
		local job = { service = "desktop" }
		fs.writeStringToFile(
			root .. "/settings.json",
			json.serialize {
				cap = {},
				services = { desktop = { python = { python = "python" } } },
				jobs = { python = job },
			}
		)
		local pair = ("%s/in=%s/out"):format(root, root)
		local result =
			process.run { "python", "-B", "compute/run.py", "python", "--settings", root .. "/settings.json", pair }
		expect(result.stderr):toBe ""
		local seen = read(root .. "/out/made/seen.json")
		expect(string.find(seen, '^%["%-%-into", ".*/out/job", "%-%-big"%]$') ~= nil):toBe(true)
		expect(read(root .. "/out/receipt.json")):toContain '"made/seen.json"'
	end)

	local function chosen(root: string, kind: string, content: string, settings: string, items: string)
		local filled = string.gsub(settings, "ROOT", root)
		fs.writeStringToFile(root .. "/in/request.json", `\{"items": [{items}]}`)
		fs.writeStringToFile(root .. "/settings.json", filled)
		local pair = ("%s/in=%s/out"):format(root, root)
		local command = { "python", "-B", "compute/run.py", kind, "--content", content }
		for _, word in { "--settings", root .. "/settings.json", pair } do
			table.insert(command, word)
		end
		return process.run(command, { env = { PYTHONPATH = FIXTURES } })
	end

	it("picks the tool, the place and the numbers by what the thing is for", function()
		local root = start "content"
		fs.writeStringToFile(root .. "/in/full.glb", "full")
		local settings = [[{
			"cap": { "dollars_a_month": 5 },
			"services": {
				"attic": { "connector": "desktop", "blender": "python", "turn": ["python", "WORKER"] },
				"rival": { "connector": "other", "ledger": "ROOT/ledger.jsonl", "idle_seconds": 0 }
			},
			"jobs": { "finish": { "service": "attic", "ask": { "pixels": 64, "metal": false } } },
			"content": {
				"prop": { "finish": {
					"ask": { "faces": 9000 },
					"levels": { "near": { "pixels": 2048 }, "far": { "faces": 500 } }
				} },
				"rented": { "finish": { "service": "rival", "size": {
					"gpu": "small", "rate": "gpu_hour_cost_small", "cores": 1, "memory_gib": 1, "minutes": 60
				} } },
				"odd": { "paint": { "tool": "blender" } },
				"typo": { "finnish": {} }
			}
		}]]
		settings = string.gsub(settings, "WORKER", FIXTURES .. "/worker.py")
		local crate = '{"name": "crate", "full": "full.glb", "metres": 1, "metal": true, "faces": 7}'
		local result = chosen(root, "finish", "prop", settings, crate)
		expect(result.stderr):toBe ""
		local record = read(root .. "/out/receipt.json")
		for _, wanted in { '"service": "attic"', '"tool": "blender"', '"content": "prop"' } do
			expect(record):toContain(wanted)
		end
		local flat = string.gsub(record, "%s+", " ")
		expect(flat):toContain '"pixels": 2048, "metal": true, "faces": 7, "name": "crate-near"'
		expect(flat):toContain '"pixels": 64, "metal": true, "faces": 500, "name": "crate-far"'
		local rented = chosen(root, "finish", "rented", settings, crate)
		expect(rented.stderr):toBe ""
		expect(read(root .. "/out/receipt.json")):toContain '"service": "rival"'
		expect(read(root .. "/ledger.jsonl")):toContain '"service": "rival"'
		expect(chosen(root, "finish", "toy", settings, crate).stderr):toContain "the settings name no such content"
		expect(chosen(root, "paint", "odd", settings, crate).stderr):toContain "blender does not do paint"
		expect(chosen(root, "finish", "typo", settings, crate).stderr):toContain "finnish is not a kind of job"
	end)

	it("says what is wrong with a model's quality before it waits or spends", function()
		local root = start "quality"
		fs.writeStringToFile(root .. "/in/crate.png", "picture")
		local settings = [[{
			"cap": {},
			"services": { "desktop": { "python": { "shape": "python" }, "turn": ["python", "WORKER"] } },
			"jobs": { "shape": { "service": "desktop" } },
			"content": { "film": { "shape": { "ask": { "detail": 1536, "pixels": 4096 } } } }
		}]]
		settings = string.gsub(settings, "WORKER", FIXTURES .. "/worker.py")
		local function made(more: string)
			return chosen(root, "shape", "film", settings, `\{"name": "crate", "image": "crate.png"{more}}`).stderr
		end
		expect(made ', "detail": 2048'):toContain "`detail` is 1024 or 1536"
		expect(made ', "pixels": 3000'):toContain "`pixels` is 1024, 2048 or 4096"
		expect(fs.exists(root .. "/out")):toBe(false)
		expect(made ""):toBe ""
	end)

	it("counts every rented service against one cap", function()
		local root = start "shared"
		local lines =
			{ '{"id": "a", "month": "%s", "kind": "paint", "service": "rival", "dollars": 3.5, "held": false}\n' }
		local month = process.run {
			"python",
			"-c",
			"import datetime as d; print(d.datetime.now(d.timezone.utc).strftime('%Y-%m'), end='')",
		}
		fs.writeStringToFile(root .. "/ledger.jsonl", (string.format(lines[1], month.stdout)))
		expect(run(root, "modal", { billed = "0.1" }).ok):toBe(true)
		expect(run(root, "modal", { billed = "0.5" }).ok):toBe(false)
	end)

	it("hands a picture to a person and takes in the one they save", function()
		local root = start "hand"
		fs.writeStringToFile(root .. "/in/old.png", "old")
		local settings = [[{
			"cap": {},
			"services": { "me": { "connector": "hand", "inbox": "ROOT/inbox" } },
			"jobs": { "paint": { "service": "me", "models": { "image": "flux-model" } } },
			"content": { "concept": { "paint": { "tool": "midjourney", "service": "me", "flags": "--style raw" } } }
		}]]
		local function ask(prompt: string)
			local item = json.serialize {
				name = "hut",
				prompt = prompt,
				seed = 7,
				width = 1536,
				height = 1024,
				references = { "old.png" },
			}
			return chosen(root, "paint", "concept", settings, item)
		end
		local function sheet(): string
			for _, entry in fs.listDirectory(root .. "/inbox") do
				local name = string.match(entry.name, "^(hut%-%x+)%.txt$")
				if name then return name end
			end
			error "no sheet"
		end
		local waiting = ask "a  hut\nby the sea"
		expect(waiting.ok):toBe(false)
		expect(waiting.stderr):toContain "waiting for you in"
		local name = sheet()
		local words = read(`{root}/inbox/{name}.txt`)
		expect(words):toContain "a hut by the sea --ar 3:2 --seed 7 --style raw"
		expect(words):toContain(name .. ".png")
		expect(read(`{root}/inbox/{name}-reference-1.png`)):toBe "old"
		fs.writeStringToFile(`{root}/inbox/{name}.png`, "a web page")
		expect(ask("a  hut\nby the sea").stderr):toContain "is not a PNG"
		fs.writeStringToFile(`{root}/inbox/{name}.png`, "\137PNG\r\n\26\npicture")
		expect(ask("a hut by the sea").stderr):toBe ""
		expect(read(root .. "/out/hut.png")):toContain "picture"
		local record = read(root .. "/out/receipt.json")
		expect(record):toContain '"tool": "midjourney"'
		expect(string.find(record, "flux-model", 1, true)):toBe(nil)
		expect(fs.exists(`{root}/inbox/{name}.txt`)):toBe(false)
		expect(fs.exists(`{root}/inbox/{name}-reference-1.png`)):toBe(false)
		expect(fs.exists(`{root}/inbox/{name}.png`)):toBe(true)
		expect(ask("another hut").ok):toBe(false)
	end)

	it("tries again when the service is busy", function()
		local root = start "busy"
		fs.writeStringToFile(root .. "/busy", "")
		fs.writeStringToFile(root .. "/rush", "")
		local once: { Options } = { { busy = root .. "/busy" }, { rush = root .. "/rush" } }
		for _, options in once do
			local result = run(root, "modal", options)
			expect(result.stderr):toBe ""
			expect(result.stdout):toContain "trying again"
		end
	end)

	it("runs a project's own script and brings back only what it wrote", function()
		local root = start "script"
		fs.writeStringToFile(root .. "/in/kept.txt", "kept")
		fs.writeStringToFile(
			root .. "/in/own.py",
			"import pathlib, sys\npathlib.Path(sys.argv[2], 'made', 'new.txt').write_text('new')\n"
		)
		local item = { name = "own", script = "own.py", folders = { "made" }, arguments = { "{root}" } }
		fs.writeStringToFile(root .. "/in/request.json", json.serialize { items = { item } })
		local result = process.run {
			"python",
			"-B",
			"compute/jobs/script.py",
			"--",
			root .. "/in",
			root .. "/out",
		}
		expect(result.stderr):toBe ""
		expect(read(root .. "/out/made/new.txt")):toBe "new"
		expect(fs.exists(root .. "/out/kept.txt")):toBe(false)
	end)
end)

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
		for _, file in { "unet/flux[dev].bin", "clip/text.bin", "checkpoints/short.bin" } do
			local folder = assert(string.match(file, "^(%w+)/"))
			fs.createDirectory(`{root}/comfy/models/{folder}`, { makeParents = true })
			fs.writeStringToFile(`{root}/comfy/models/{file}`, "model")
		end
		save()
		says("paint", { "--ready" }, { "paint cannot run on desktop: ComfyUI has no model gone.bin" })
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
end)

return nil
