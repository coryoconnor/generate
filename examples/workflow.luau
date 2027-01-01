--!strict

local Generate = require "../src/core"
local Store = require "../src/store"
local Workflow = require "../src/workflow"
local sha256 = require "../tools/lib/sha256"

local files: { [string]: string }, shelf: { [string]: string } = {}, {}
local made = 0

local function maker(call: Workflow.Call): Workflow.Reply
	local parents: { Generate.ParentRef } = {}
	for index, input in call.inputs do
		parents[index] = { artifactId = input.artifact.id, artifactDigest = input.artifact.digest }
	end
	local results: { { Workflow.File } } = {}
	for index, option in call.options do
		made += 1
		local id, bytes = `{call.id}.{call.step.id}.{option.number}`, `{call.words}, seed {option.seed}, {call.step.id}`
		local artifact: Generate.Artifact = {
			id = id,
			digest = sha256(bytes),
			digestAlgorithm = "sha256",
			mediaType = "text/plain",
			locator = `{call.folder}/{call.step.id}-{option.number}.txt`,
			metadata = {},
		}
		files[artifact.locator or ""] = bytes
		local derivation = Generate.derivation {
			artifactId = id,
			artifactDigest = artifact.digest,
			origin = if #parents > 0 then "derived" else "original",
			parents = parents,
		}
		results[index] = { { artifact = artifact, derivation = derivation } }
	end
	return { ok = true, made = results, seconds = 1, costMicros = 0 }
end

local place: Store.Place = {
	put = function(name: string, bytes: string) shelf[name] = bytes end,
	get = function(name: string): string? return shelf[name] end,
	remove = function(name: string) shelf[name] = nil end,
}
local config: Workflow.Config = {
	folder = "made/barrel",
	makers = { paint = { run = maker }, shape = { run = maker } },
	store = { digest = sha256, places = { shelf = place } },
	exists = function(path: string): boolean return files[path] ~= nil end,
	remove = function(path: string) files[path] = nil end,
	read = function(path: string): string return files[path] or error(path .. " is missing", 0) end,
	write = function(path: string, bytes: string) files[path] = bytes end,
	digest = sha256,
	now = function(): number return os.time() * 1e6 end,
	save = function(work: Workflow.Work) files["made/barrel/work.json"] = Workflow.encode(work) end,
}
local order: Workflow.Order = { id = "barrel", words = "a small oak barrel", seed = 7 }

local function begin(value: unknown): Workflow.Progress
	local workflow, invalid = Workflow.read("prop", value)
	assert(workflow, invalid)
	local work, refused = Workflow.open(workflow, order)
	return Workflow.advance(config, assert(work, refused))
end

local quick = begin { steps = { { id = "paint", uses = "paint" }, { id = "shape", uses = "shape" } } }
assert(quick.state == "done" and made == 2, "a quick workflow does not stop")

local directed = begin {
	steps = {
		{ id = "paint", uses = "paint", tries = 4, review = "director" },
		{ id = "shape", uses = "shape", keep = { "shelf" } },
	},
}
assert(directed.state == "waiting" and made == 6, "a directed workflow waits before the costly step")
local picked, refused =
	Workflow.decide(config, directed.work, { step = "paint", action = "approve", number = 2, actor = "director" })
local finished = Workflow.advance(config, assert(picked, refused))
assert(finished.state == "done" and made == 7, "only the step after the choice was made")
assert(next(shelf) ~= nil, "the original is on the shelf")
print "workflow example: one order, straight through, then with a director who picked the second of four"
