--!strict

local fs = require "@std/fs"
local json = require "@std/json"
local process = require "@std/process"
local Compute = require "../src/compute"
local Generate = require "../src/core"
local sha256 = require "../tools/lib/sha256"

local ROOT = "build/compute-example"
local WORKER = "tests/fixtures/compute/worker.py"
local STAND_IN = "tests/fixtures/mesh/house.glb"

local function write(path: string, bytes: string)
	local folder = assert(string.match(path, "^(.*)/"), path)
	if not fs.exists(folder) then fs.createDirectory(folder, { makeParents = true }) end
	fs.writeStringToFile(path, bytes)
end

local host: Compute.Host = {
	run = function(arguments: { string }): Compute.Ran
		local ran = process.run(arguments)
		return { ok = ran.ok, stdout = ran.stdout, stderr = ran.stderr }
	end,
	write = write,
	read = function(path: string): string return fs.readFileToString(path) end,
	digest = sha256,
	decode = json.deserialize,
}

local settings = {
	cap = { dollars_a_month = 30 },
	services = { desktop = { python = { paint = "python", shape = "python" }, turn = { "python", WORKER } } },
	jobs = { paint = { service = "desktop" }, shape = { service = "desktop" } },
}
write(ROOT .. "/settings.json", json.serialize(settings))

local config: Compute.Config = {
	command = { "python", "compute/run.py" },
	settings = ROOT .. "/settings.json",
	scratch = ROOT .. "/scratch",
	host = host,
}
local paint: Compute.Job = {
	kind = "paint",
	items = { { name = "bucket", prompt = "a wooden bucket", seed = 7, width = 512, height = 512, copies = STAND_IN } },
	outputs = { { file = "bucket.glb", artifactId = "bucket.picture.v1", locator = ROOT .. "/kept/picture.glb" } },
	rights = {
		source = { state = "known", value = "generated:compute" },
		license = { state = "known", value = "the terms you accepted for each model" },
		owner = { state = "known", value = "studio" },
	},
}
local painted = Compute.run(config, paint)
assert(painted.ok, if painted.ok then "" else painted.reason)
local picture = painted.made[1]

local function shape(triangles: number): Compute.Result
	return Compute.run(config, {
		kind = "shape",
		items = { { name = "bucket", image = "bucket.png", copies = STAND_IN } },
		inputs = { { file = "bucket.png", bytes = picture.bytes, artifactId = picture.artifact.id } },
		outputs = {
			{
				file = "bucket.glb",
				artifactId = "bucket.model.v1",
				locator = ROOT .. "/kept/bucket.glb",
				budget = { triangles = triangles },
			},
		},
		rights = paint.rights,
	})
end

local over = shape(10)
assert(not over.ok and over.stage == "budget", "a model over its budget is refused")
local shaped = shape(100)
assert(shaped.ok, if shaped.ok then "" else shaped.reason)
local model = shaped.made[1]

local contract: Generate.ProvenanceContract =
	{ requireParentLineage = true, requiredRightsFacts = { "source", "license", "owner" } }
local known = { [picture.artifact.id] = picture.derivation, [model.artifact.id] = model.derivation }
assert(#Generate.provenanceFaults(model.derivation, contract, known, model.artifact.id) == 0, "the history is complete")
local parent = model.derivation.parents[1]
assert(parent.artifactDigest == picture.artifact.digest, "the model leads back to its picture")
print(
	`compute job example: {model.artifact.id} <- {parent.artifactId} on {shaped.service}; an over-budget model refused`
)
