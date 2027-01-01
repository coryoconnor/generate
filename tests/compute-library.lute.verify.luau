--!strict

local fs = require "@std/fs"
local json = require "@std/json"
local Briefs = require "./fixtures/briefs"
local Compute = require "../src/compute"
local Generate = require "../src/core"
local Package = require "../pkg"
local Test = require "./harness"
local host = require "./fixtures/compute/host"
local sha256 = require "./fixtures/sha256"

local describe, it, expect = Test.describe, Test.it, Test.expect
local expectShape = Briefs.expectShape
local FIXTURES = "tests/fixtures/compute"
local HOUSE = "tests/fixtures/mesh/house.glb"

type World = { config: Compute.Config, root: string, runs: { { string } } }

local function world(name: string, service: string, cap: number?): World
	local root = "build/compute-library-spec/" .. name
	if fs.exists(root) then fs.removeDirectory(root, { recursive = true }) end
	fs.createDirectory(root, { makeParents = true })
	local size = { gpu = "small", rate = "gpu_hour_cost_small", cores = 1, memory_gib = 1, minutes = 60 }
	local jobs: { [string]: json.Value } = {}
	for _, kind in { "paint", "shape", "sound" } do
		local models = { image = kind .. "-model", long = "long-model", short = "short-model", text = "words" }
		jobs[kind] = { service = service, models = models, size = size }
	end
	local settings = {
		cap = { dollars_a_month = cap or 5 },
		services = {
			desktop = {
				python = { paint = "python", shape = "python", sound = "python" },
				turn = { "python", FIXTURES .. "/worker.py" },
			},
			me = { connector = "hand", inbox = root .. "/inbox" },
			modal = { volume = "models", ledger = root .. "/ledger.jsonl", idle_seconds = 0 },
		},
		jobs = jobs,
		content = {
			concept = { paint = { tool = "midjourney", service = "me", models = { image = "Midjourney" } } },
			prop = { shape = { ask = { seed = 11 }, levels = { near = { faces = 8000 }, far = { faces = 900 } } } },
		},
	}
	fs.writeStringToFile(root .. "/settings.json", json.serialize(settings))
	local real = host {
		PYTHONPATH = FIXTURES,
		PYTHONDONTWRITEBYTECODE = "1",
		FAKE_WORKER = FIXTURES .. "/worker.py",
		FAKE_BILLED = "0",
	}
	local runs: { { string } } = {}
	local counted = table.clone(real)
	counted.run = function(arguments: { string }): Compute.Ran
		table.insert(runs, arguments)
		return real.run(arguments)
	end
	local config: Compute.Config = {
		command = { "python", "compute/run.py" },
		settings = root .. "/settings.json",
		private = root .. "/local.json",
		scratch = root .. "/scratch",
		host = counted,
	}
	return { config = config, root = root, runs = runs }
end

local function paint(at: World, name: string, change: ((Compute.Job) -> ())?): Compute.Job
	local job: Compute.Job = {
		kind = "paint",
		items = { { name = name, prompt = "a crate", seed = 7, width = 512, height = 512, copies = HOUSE } },
		outputs = { { file = name .. ".glb", artifactId = name .. ".v1", locator = `{at.root}/kept/{name}.glb` } },
	}
	if change then change(job) end
	return job
end

describe("compute library", function()
	it("reads back a finished job when asked to, until its settings change", function()
		local at = world("reuse", "desktop")
		at.config.reuse = true
		for _ = 1, 2 do
			assert(Compute.run(at.config, paint(at, "crate")).ok, "the job failed")
		end
		expect(#at.runs):toBe(1)
		fs.writeStringToFile(at.root .. "/local.json", json.serialize { desktop = { blender = "another" } })
		assert(Compute.run(at.config, paint(at, "crate")).ok, "the job failed")
		expect(#at.runs):toBe(2)
	end)

	it("returns a measured artifact and a derivation from either service, by one setting", function()
		for _, service in { "desktop", "modal" } do
			local at = world("either-" .. service, service)
			local result = Compute.run(at.config, paint(at, "crate"))
			assert(result.ok, if result.ok then "" else result.reason)
			local kept = fs.readFileToString(at.root .. "/kept/crate.glb")
			expect(kept):toBe(fs.readFileToString(HOUSE))
			expectShape(result.made[1], {
				artifact = { mediaType = "model/gltf-binary", digest = sha256(kept), metadata = { triangles = "40" } },
				derivation = {
					origin = "original",
					invocation = {
						tool = "generate-compute/paint",
						provider = service,
						model = "paint-model",
						seed = "7",
					},
				},
			})
			expect(result.undeclared):toEqual { "command.txt", "made.txt" }
		end
	end)

	it("runs from a copy that holds only the packaged files", function()
		local at = world("packaged", "desktop")
		local copy = at.root .. "/installed"
		for _, pattern in Package.package.files do
			local folder = string.match(pattern, "^(%w+)/%*%*$")
			local file = string.match(pattern, "^/([%w%.]+)$")
			if folder == "compute" then
				for _, entry in fs.listDirectory "compute" do
					if entry.type == "file" then
						at.config.host.write(
							`{copy}/compute/{entry.name}`,
							fs.readFileToString("compute/" .. entry.name)
						)
					end
				end
			elseif file then
				at.config.host.write(`{copy}/{file}`, fs.readFileToString(file))
			end
		end
		at.config.command = { "python", copy .. "/compute/run.py" }
		local result = Compute.run(at.config, paint(at, "crate"))
		assert(result.ok, if result.ok then "" else result.reason)
		expectShape(result.made[1].derivation, { invocation = { toolVersion = Package.package.version } })
	end)

	it("joins each job to the one before it, so a model leads back to its words", function()
		local at = world("chain", "desktop")
		local first = Compute.run(at.config, paint(at, "crate"))
		assert(first.ok, "the first job failed")
		local picture = first.made[1]
		local second = Compute.run(at.config, {
			kind = "shape",
			items = { { name = "crate", image = "crate.png", copies = HOUSE } },
			inputs = { { file = "crate.png", bytes = picture.bytes, artifactId = picture.artifact.id } },
			outputs = { { file = "crate.glb", artifactId = "crate.shape", locator = at.root .. "/kept/shape.glb" } },
		})
		assert(second.ok, "the second job failed")
		local model = second.made[1].derivation
		expectShape(model, { origin = "derived", parents = { { artifactId = "crate.v1" } } })
		local contract: Generate.ProvenanceContract = { requireParentLineage = true, requiredRightsFacts = {} }
		local known = { [picture.artifact.id] = picture.derivation, [model.artifactId] = model }
		expect(#Generate.provenanceFaults(model, contract, known, model.artifactId)):toBe(0)
	end)

	it("records the seed and the model of each item in a batch", function()
		local at = world("batch", "desktop")
		local job: Compute.Job = { kind = "sound", items = {}, outputs = {} }
		for index, model in { "long", "short" } do
			local name = model .. "-wave"
			local item: Compute.Item =
				{ name = name, prompt = "a wave", seed = 6 + index, seconds = 5, model = model, copies = HOUSE }
			table.insert(job.items, item)
			table.insert(
				job.outputs,
				{ file = name .. ".glb", artifactId = name, locator = `{at.root}/kept/{name}.glb` }
			)
		end
		local result = Compute.run(at.config, job)
		assert(result.ok, if result.ok then "" else result.reason)
		expectShape(result.made[1].derivation, { invocation = { seed = "7", model = "long-model" } })
		expectShape(result.made[2].derivation, { invocation = { seed = "8", model = "short-model" } })
	end)

	it("waits for a person's picture, then records the tool and what it is for", function()
		local at = world("person", "desktop")
		local job = paint(at, "hut", function(job)
			job.content = "concept"
			job.outputs[1].file = "hut.png"
		end)
		local first = Compute.run(at.config, job)
		expectShape(first, { ok = false, stage = "wait" })
		for _, entry in fs.listDirectory(at.root .. "/inbox") do
			local picture = string.gsub(entry.name, "%.txt$", ".png")
			fs.writeStringToFile(`{at.root}/inbox/{picture}`, "\137PNG\r\n\26\npicture")
		end
		local second = Compute.run(at.config, job)
		assert(second.ok, if second.ok then "" else second.reason)
		expectShape(second.made[1].derivation, {
			invocation = { provider = "me", model = "Midjourney", seed = "7" },
			environment = { tool = "midjourney", content = "concept", computer = "by hand" },
		})
	end)

	it("makes every level the settings ask for and records the numbers they gave", function()
		local at = world("levels", "desktop")
		local job: Compute.Job = {
			kind = "shape",
			content = "prop",
			items = { { name = "crate", image = "crate.png", copies = HOUSE } },
			inputs = { { file = "crate.png", bytes = "picture" } },
			outputs = {
				{ file = "crate-near.glb", artifactId = "near", locator = at.root .. "/kept/near.glb" },
				{ file = "crate-far.glb", artifactId = "far", locator = at.root .. "/kept/far.glb" },
			},
		}
		local result = Compute.run(at.config, job)
		assert(result.ok, if result.ok then "" else result.reason)
		expectShape(result.made[2].derivation, { invocation = { seed = "11" }, environment = { content = "prop" } })
		local before = assert(result.made[1].derivation.invocation).parametersFingerprint
		local settings = at.root .. "/settings.json"
		fs.writeStringToFile(settings, (string.gsub(fs.readFileToString(settings), "8000", "7000")))
		local again = Compute.run(at.config, job)
		assert(again.ok, "the second run failed")
		expect(assert(again.made[1].derivation.invocation).parametersFingerprint ~= before):toBe(true)
	end)

	it("refuses a wrong request before it runs anything", function()
		local at = world("request", "desktop")
		local function refused(change: (Compute.Job) -> (), why: string)
			local result = Compute.run(at.config, paint(at, "crate", change))
			assert(not result.ok, "the request was accepted")
			expect(result.stage):toBe "request"
			expect(result.reason):toContain(why)
		end
		refused(function(job) job.items = {} end, "no items")
		refused(function(job) job.content = "--x" end, "`content` is a name")
		refused(function(job) job.outputs = {} end, "no outputs")
		refused(function(job) job.outputs[1].file = "../crate.glb" end, "relative path")
		refused(function(job) job.outputs[1].file = "crate.xyz" end, "media type")
		refused(function(job) job.inputs = { { file = "C:/a.png", bytes = "x" } } end, "relative path")
		refused(function(job) job.items[1].token = "x" end, "secret-shaped")
		expect(#at.runs):toBe(0)
	end)

	it("keeps nothing that is over its budget, missing or changed", function()
		local at = world("result", "desktop")
		local function refusedAt(stage: string, change: (Compute.Job) -> ())
			expectShape(Compute.run(at.config, paint(at, "crate", change)), { ok = false, stage = stage })
			expect(fs.exists(at.root .. "/kept")):toBe(false)
		end
		refusedAt("budget", function(job) job.outputs[1].budget = { triangles = 10 } end)
		refusedAt("reply", function(job) job.outputs[1].file = "other.glb" end)
		local write = at.config.host.write
		at.config.host.write = function(path: string, bytes: string)
			write(path, bytes .. if string.find(path, "%.png$") then "x" else "")
		end
		refusedAt("reply", function(job) job.inputs = { { file = "seen.png", bytes = "picture" } } end)
		local read = at.config.host.read
		at.config.host.read = function(path: string): string
			return read(path) .. if string.find(path, "%.glb$") then "x" else ""
		end
		refusedAt("reply", function() end)
	end)

	it("says why a job did not run, and never takes an old record for a new one", function()
		local at = world("failed", "modal", 2)
		expect(Compute.run(at.config, paint(at, "crate")).ok):toBe(true)
		local script = at.config.command
		at.config.command = { "python", "-c", "raise SystemExit('stopped')" }
		local stopped = Compute.run(at.config, paint(at, "crate"))
		expectShape(stopped, { ok = false, stage = "run", reason = "stopped" })
		at.config.command = script
		local poor = world("poor", "modal", 1)
		local refused = Compute.run(poor.config, paint(poor, "crate"))
		assert(not refused.ok, "the cap was passed")
		expect(refused.reason):toContain "refused: paint could cost"
	end)

	it("runs several jobs at once and reports each by itself", function()
		local at = world("several", "modal")
		local broken = paint(at, "broken", function(job) job.items[1].fail = true end)
		local results = Compute.runAll(at.config, { paint(at, "crate"), broken })
		expect(#at.runs):toBe(1)
		expectShape(results, { { ok = true }, { ok = false, stage = "run" } })
		local twice = Compute.runAll(at.config, { paint(at, "crate"), paint(at, "crate") })
		expectShape(twice, { { ok = false, stage = "request" }, { ok = false, stage = "request" } })
		expect(#at.runs):toBe(1)
	end)
end)

return nil
