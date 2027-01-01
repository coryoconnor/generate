--!strict

local fs = require "@std/fs"
local json = require "@std/json"
local Generate = require "../src/core"
local Image = require "../src/image"
local Roblox = require "../src/roblox"
local Test = require "./harness"
local Workflow = require "../src/workflow"
local sha256 = require "./fixtures/sha256"

local describe, it, expect = Test.describe, Test.it, Test.expect
local HOUSE = fs.readFileToString "tests/fixtures/mesh/house.glb"
local WALL = { name = "Wall", shape = "block", size = { 4, 3, 3 }, position = { 0, 0, 1.5 }, color = { 0.8, 0.8, 0.7 } }

type World = { config: Workflow.Config, files: { [string]: string } }

local function world(): World
	local files: { [string]: string } = {}
	local clock = 0
	local config: Workflow.Config = {
		folder = "made/house",
		makers = {},
		read = function(path: string): string return files[path] or error(path .. " is missing", 0) end,
		write = function(path: string, bytes: string) files[path] = bytes end,
		digest = sha256,
		now = function(): number
			clock += 1e6
			return clock
		end,
		save = function() end,
	}
	return { config = config, files = files }
end

local function blender(at: World, stderr: string?): Workflow.Maker
	return Workflow.recipe(at.config, {
		binary = "blender",
		scratch = "scratch",
		host = {
			run = function(arguments: { string })
				if arguments[2] == "--version" then return { ok = true, stdout = "Blender 4.5.10\n", stderr = "" } end
				if stderr then return { ok = false, stdout = "", stderr = stderr } end
				at.files[arguments[#arguments]] = HOUSE
				return { ok = true, stdout = "generate-blender: exported", stderr = "" }
			end,
			write = at.config.write,
			read = at.config.read,
			digest = sha256,
			decode = json.deserialize,
		},
	})
end

local function begin(at: World, steps: { { [string]: unknown } }, briefed: Workflow.Briefed?): Workflow.Progress
	local workflow, invalid = Workflow.read("prop", { steps = steps })
	assert(workflow, invalid)
	local work, refused = Workflow.open(workflow, {
		id = "house",
		words = "a small house",
		rights = if briefed then briefed.rights else nil,
		briefFingerprint = if briefed then Generate.briefFingerprint(briefed.brief) else nil,
	})
	return Workflow.advance(at.config, assert(work, refused))
end

local function build(more: { [string]: unknown }?): { [string]: unknown }
	local ask: { [string]: unknown } = { parts = { WALL }, triangles = 100 }
	for key, value in more or {} do
		ask[key] = value
	end
	return { id = "build", uses = "recipe", review = "director", ask = ask }
end

local function failsWith(progress: Workflow.Progress, words: string)
	assert(progress.state == "failed" and string.find(progress.reason, words, 1, true), json.serialize(progress.state))
end

describe("ready-made makers", function()
	it("builds a recipe in Blender, and passes on what Blender said when it fails", function()
		local at = world()
		at.config.makers.recipe = blender(at)
		local progress = begin(at, { build() })
		assert(progress.state == "waiting", "it did not wait for the director")
		local made = Workflow.views(progress.work)[1].candidates[1]
		expect(made.files[1].artifact.metadata.triangles):toBe "40"
		failsWith(begin(at, { build { triangles = 10 } }), "over the budget")
		failsWith(begin(at, { build { size = { 2, 2 } } }), "three numbers above 0")
		failsWith(begin(at, { build { size = { "1", "1", "1" } } }), "three numbers above 0")
		failsWith(begin(at, { build { size = { 1, 1, 1 } } }), "over the size")
		failsWith(begin(at, { build { parts = { { name = "Wall", shape = "ball" } } } }), "unknown shape")
		failsWith(begin(at, { build { parts = { { name = "Wall", shape = "block", wide = 2 } } } }), "no setting wide")
		at.config.makers.recipe = blender(at, "Traceback\nAttributeError: no nodes\n")
		failsWith(begin(at, { build() }), "AttributeError: no nodes")
	end)

	it("asks an image provider, then sizes the picture, and records what each came from", function()
		local at = world()
		local asked: { Image.ProviderRequest } = {}
		at.config.makers.picture = Workflow.picture(at.config, {
			generate = function(request: Image.ProviderRequest): Image.ProviderReply
				table.insert(asked, request)
				local function pixel(x: number, y: number): Image.Rgba return { r = x * 7, g = y * 7, b = 9, a = 255 } end
				return {
					bytes = Image.png.encodeRgba(32, 32, pixel),
					mediaType = Image.provider.MEDIA_TYPE,
					provider = request.provider,
					model = request.model,
					costMicros = 900,
				}
			end,
			digest = sha256,
			bounds = { minShortSide = 16, maxLongSide = 64 },
			tool = "stand-in",
			toolVersion = "1",
		})
		at.config.makers.resize = Workflow.resize(at.config, { codec = Image.png, digest = sha256 })
		local ask = { provider = "images", model = "still", width = 32, height = 32, prompt = "{words}, at dusk" }
		local progress = begin(at, {
			{ id = "draw", uses = "picture", ask = ask },
			{ id = "icon", uses = "resize", ask = { width = 16, height = 16 } },
		})
		assert(progress.state == "done", if progress.state == "failed" then progress.reason else progress.state)
		expect(asked[1].prompt):toBe "a small house, at dusk"
		local views = Workflow.views(progress.work)
		local drawn, icon = assert(views[1].chosen), assert(views[2].chosen)
		expect(drawn.costMicros):toBe(900)
		expect(icon.files[1].derivation.parents[1].artifactDigest):toBe(drawn.files[1].artifact.digest)
		local small = Image.png.decode(at.files["made/house/icon-1.png"])
		assert(small.ok, "the icon did not decode")
		expect({ small.image.width, small.image.height }):toEqual { 16, 16 }
	end)

	it("keeps each paid picture when the provider stops half way, and asks again only for the rest", function()
		local at = world()
		local calls = 0
		at.config.makers.picture = Workflow.picture(at.config, {
			generate = function(request: Image.ProviderRequest): Image.ProviderReply
				calls += 1
				if calls == 2 then error("503", 0) end
				local function pixel(x: number, y: number): Image.Rgba return { r = x, g = y, b = calls, a = 255 } end
				return {
					bytes = if calls == 3 then "not a picture" else Image.png.encodeRgba(32, 32, pixel),
					mediaType = Image.provider.MEDIA_TYPE,
					provider = request.provider,
					model = request.model,
					costMicros = 900,
				}
			end,
			digest = sha256,
			bounds = { minShortSide = 16, maxLongSide = 64 },
			tool = "stand-in",
			toolVersion = "1",
		})
		local ask = { provider = "images", model = "still", width = 32, height = 32 }
		local stopped = begin(at, { { id = "draw", uses = "picture", tries = 3, review = "director", ask = ask } })
		failsWith(stopped, "503")
		expect(#stopped.work.events):toBe(1)
		local finished = Workflow.advance(at.config, stopped.work)
		expect(finished.state):toBe "waiting"
		expect(calls):toBe(4)
		local cost = 0
		for _, event in finished.work.events do
			if event.type == "made" then
				cost += event.costMicros
			end
		end
		expect(cost):toBe(2700)
		expect(#Workflow.views(finished.work)[1].candidates):toBe(2)
	end)

	it("asks every later tool whether it is there before the first step runs", function()
		local at = world()
		local maker = blender(at)
		at.config.makers.recipe = maker
		at.config.makers.film = {
			run = maker.run,
			ready = function(): string? return "there is no program blender" end,
		}
		failsWith(begin(at, { build(), { id = "film", uses = "film" } }), "no program blender")
		expect(next(at.files)):toBe(nil)
	end)
end)

describe("briefs", function()
	local BRIEF = {
		kind = "rigid-mesh",
		rubric = "blockout",
		criteria = "It reads as a house.",
		views = { "build" },
		target = "roblox",
		requiredRights = { "source" },
		rights = { source = { state = "known", value = "generated:blender" } },
	}

	local function read(change: { [string]: unknown }): (Workflow.Briefed?, string)
		local workflow, invalid = Workflow.read("prop", { steps = { build() } })
		local value: { [string]: unknown } = table.clone(BRIEF)
		for key, item in change do
			value[key] = item
		end
		return Workflow.brief(assert(workflow, invalid), value, "house", "a small house", sha256)
	end

	it("refuses a brief that could never be delivered", function()
		local changes: { [string]: { [string]: unknown } } = {
			["unknown field"] = { rubrik = "x" },
			["unknown kind"] = { kind = "spaceship" },
			["criteria is not text"] = { criteria = 4 },
			["required or optional"] = { independence = "maybe" },
			["is not source"] = { requiredRights = { "luck" } },
			["requires the right license"] = { requiredRights = { "license" } },
			["wants the view front"] = { views = { "front" } },
		}
		for words, change in changes do
			local briefed, problem = read(change)
			expect(briefed):toBe(nil)
			expect(problem):toContain(words)
		end
		local open = assert(Workflow.read("prop", { steps = { { id = "build", uses = "recipe" } } }))
		local briefed, problem = Workflow.brief(open, BRIEF, "house", "a small house", sha256)
		expect(briefed):toBe(nil)
		expect(problem):toContain "needs a review of build"
	end)

	it("turns an independent approval into a manifest that Roblox delivery takes", function()
		local at = world()
		at.config.makers.recipe = blender(at)
		local briefed = assert(read {})
		local progress = begin(at, { build() }, briefed)
		local function approve(context: "independent" | "shared"): Generate.Receipt
			local decision: Workflow.Decision =
				{ step = "build", action = "approve", number = 1, actor = "director", context = context }
			local decided = assert(Workflow.decide(at.config, progress.work, decision))
			local finished = Workflow.advance(at.config, decided)
			return Workflow.receipt(finished.work, briefed.brief, { host = "test", environment = {} })
		end
		expect(approve("shared").status ~= "accepted"):toBe(true)
		local receipt = approve "independent"
		expect(receipt.status):toBe "accepted"
		local entry = Generate.manifest(receipt, { "house.build.1" }).entries[1]
		expect(entry.semanticId):toBe "house"
		local records: { [string]: Roblox.DeliveryRecord } = {}
		local creator: Roblox.DeliveryCreator = { kind = "group", id = "1000001" }
		local result = Roblox.delivery.upload({
			creator = creator,
			store = {
				read = function(key) return records[key] end,
				create = function(key, record)
					records[key] = record
					return true
				end,
				write = function(key, record) records[key] = record end,
			},
			sha256 = sha256,
			json = {
				encode = function(value: unknown): string return Generate.orderedJson.value(value) end,
				decode = json.deserialize,
			},
			headers = function() return { ["x-api-key"] = "example-key" } end,
			send = function(request)
				local body: { [string]: unknown } = { path = "operations/0a1b-2c3d" }
				if string.find(request.url, "operations/", 1, true) then
					body = { done = true, response = { assetId = "70001" } }
				elseif request.method ~= "POST" then
					body = {
						assetId = "70001",
						revisionId = "1",
						assetType = "Model",
						creationContext = { creator = { groupId = creator.id } },
						moderationResult = { moderationState = "Approved" },
					}
				end
				return { status = 200, body = Generate.orderedJson.value(body) }
			end,
			now = function() return 0 end,
			wait = function() end,
			polls = 1,
			interval = 1,
		}, {
			label = entry.locator or "",
			bytes = at.files[entry.locator or ""],
			name = "house",
			format = "glb",
			assetType = "Model",
			review = { by = "director", verdict = "complies", shows = "a small house", sha256 = entry.digest },
			provenance = {
				artifactId = entry.artifactId,
				semanticId = entry.semanticId,
				sha256 = entry.digest,
				derivationFingerprint = entry.derivationFingerprint or "",
			},
		})
		assert(result.verdict == "approved", json.serialize(result.verdict))
	end)
end)

return nil
