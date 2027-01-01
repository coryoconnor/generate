--!strict

local Generate = require "../src/core"

type Record = {
	kind: string,
	service: string,
	generate: string,
	parameters: string,
	read: { [string]: string },
	made: { [string]: string },
}

type Rights = { source: Generate.RightsFact, license: Generate.RightsFact, owner: Generate.RightsFact }

local function digest(letter: string): string return string.rep(letter, 64) end

local records: { Record } = {
	{
		kind = "paint",
		service = "desktop",
		generate = "0.23.2",
		parameters = digest "1",
		read = {},
		made = { ["bucket.png"] = digest "a" },
	},
	{
		kind = "shape",
		service = "modal",
		generate = "0.23.2",
		parameters = digest "2",
		read = { ["bucket.png"] = digest "a" },
		made = { ["bucket_full.glb"] = digest "b" },
	},
	{
		kind = "finish",
		service = "desktop",
		generate = "0.23.2",
		parameters = digest "3",
		read = { ["full.glb"] = digest "b" },
		made = { ["bucket.glb"] = digest "c" },
	},
}

local function lineage(jobs: { Record }, rights: Rights): { [string]: Generate.Derivation }
	local owner: { [string]: string }, found: { [string]: Generate.Derivation } = {}, {}
	for index, job in jobs do
		local parents: { Generate.ParentRef } = {}
		for name, read in job.read do
			local from = owner[read]
			if from == nil then error(("%s read %s, which no earlier job made"):format(job.kind, name), 2) end
			table.insert(parents, { artifactId = from, artifactDigest = read })
		end
		for name, made in job.made do
			local id = ("%d.%s/%s"):format(index, job.kind, name)
			owner[made] = id
			found[id] = Generate.derivation {
				artifactId = id,
				artifactDigest = made,
				origin = if #parents == 0 then "original" else "derived",
				parents = parents,
				rights = { source = rights.source, license = rights.license, owner = rights.owner },
				invocation = {
					tool = "compute/" .. job.kind,
					toolVersion = job.generate,
					parametersFingerprint = job.parameters,
					deterministic = false,
				},
			}
		end
	end
	return found
end

local rights: Rights = {
	source = { state = "known", value = "generated:compute" },
	license = { state = "known", value = "the terms you accepted for each model" },
	owner = { state = "known", value = "studio" },
}
local found = lineage(records, rights)
local finished = found["3.finish/bucket.glb"]
local contract: Generate.ProvenanceContract =
	{ requireParentLineage = true, requiredRightsFacts = { "source", "license", "owner" } }
assert(#Generate.provenanceFaults(finished, contract, found, finished.artifactId) == 0, "the history is complete")

local steps, at = {}, finished
while true do
	table.insert(steps, at.artifactId)
	local parent = at.parents[1]
	if parent == nil or parent.artifactId == nil then break end
	at = found[parent.artifactId]
end
assert(#steps == 3, "the finished model leads back to its picture")

local broken = pcall(lineage, { records[1], records[3] }, rights)
assert(not broken, "a missing step is refused")

print("compute lineage example: " .. table.concat(steps, " <- "))
