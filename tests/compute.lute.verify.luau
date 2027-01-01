--!strict

local fs = require "@std/fs"
local json = require "@std/json"
local process = require "@std/process"
local Test = require "./harness"

local describe, it, expect = Test.describe, Test.it, Test.expect

local FIXTURES = "tests/fixtures/compute"
local ROOT = "build/compute-spec"
local MODELS = { image = "picture-model" }
local CRATE: { [string]: json.Value } = { name = "crate", prompt = "a crate", seed = 7, width = 512, height = 512 }

type Options = { cap: number?, billed: string?, request: json.Value?, busy: string? }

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

	it("keeps the whole request in the record of each job", function()
		local root = start "record"
		expect(run(root, "desktop", {}).ok):toBe(true)
		local record = read(root .. "/desktop/receipt.json")
		local digest = process.run {
			"python",
			"-c",
			"import hashlib, sys; print(hashlib.sha256(open(sys.argv[1], 'rb').read()).hexdigest(), end='')",
			root .. "/desktop/made.txt",
		}
		expect(string.find(record, '"made.txt": "' .. digest.stdout .. '"', 1, true) ~= nil):toBe(true)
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

	it("tries again when the service is busy", function()
		local root = start "busy"
		fs.writeStringToFile(root .. "/busy", "")
		local result = run(root, "modal", { busy = root .. "/busy" })
		expect(result.ok):toBe(true)
		expect(string.find(result.stdout, "trying again", 1, true) ~= nil):toBe(true)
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

return nil
