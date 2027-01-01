--!strict

local Generate = require "../../src/core"
local Workflow = require "../../src/workflow"
local sha256 = require "./sha256"

export type Studio = {
	config: Workflow.Config,
	files: { [string]: string },
	vault: { [string]: string },
	calls: { string },
	saved: { Workflow.Work },
	reply: { [string]: Workflow.Reply },
}

local function studio(): Studio
	local files: { [string]: string }, vault: { [string]: string } = {}, {}
	local calls: { string }, saved: { Workflow.Work } = {}, {}
	local reply: { [string]: Workflow.Reply } = {}
	local clock = 0
	local function maker(call: Workflow.Call): Workflow.Reply
		local planned = reply[call.step.id]
		if planned then return planned end
		table.insert(calls, `{call.step.id} x{#call.options}`)
		local parents: { Generate.ParentRef }, read = {}, ""
		for _, input in call.inputs do
			table.insert(parents, { artifactId = input.artifact.id, artifactDigest = input.artifact.digest })
			read ..= input.bytes
		end
		local made: { { Workflow.File } } = {}
		for index, option in call.options do
			local bytes = `{call.words}|{Generate.canonical(call.ask)}|{option.seed}|{read}`
			local id, locator =
				`{call.id}.{call.step.id}.{option.number}`, `{call.folder}/{call.step.id}-{option.number}.txt`
			files[locator] = bytes
			local artifact: Generate.Artifact = {
				id = id,
				digest = sha256(bytes),
				digestAlgorithm = "sha256",
				mediaType = "text/plain",
				locator = locator,
				metadata = {},
			}
			local derivation = Generate.derivation {
				artifactId = id,
				artifactDigest = artifact.digest,
				origin = if #parents > 0 then "derived" else "original",
				parents = parents,
				invocation = {
					tool = "any-tool",
					toolVersion = "1",
					parametersFingerprint = Generate.fingerprint(call.ask),
					deterministic = true,
				},
			}
			made[index] = { { artifact = artifact, derivation = derivation } }
		end
		return { ok = true, made = made, seconds = 2, costMicros = 30000 * #call.options }
	end
	local config: Workflow.Config = {
		folder = "made",
		makers = {
			draw = { run = maker },
			model = { run = maker, fields = { faces = true, prompt = true } },
			picture = { run = maker },
		},
		store = {
			digest = sha256,
			places = {
				vault = {
					put = function(name: string, bytes: string) vault[name] = bytes end,
					get = function(name: string): string? return vault[name] end,
					remove = function(name: string) vault[name] = nil end,
				},
			},
		},
		exists = function(path: string): boolean return files[path] ~= nil end,
		read = function(path: string): string return files[path] or error(path .. " is missing", 0) end,
		write = function(path: string, bytes: string) files[path] = bytes end,
		remove = function(path: string) files[path] = nil end,
		digest = sha256,
		now = function(): number
			clock += 1
			return clock
		end,
		save = function(work: Workflow.Work) table.insert(saved, work) end,
	}
	return { config = config, files = files, vault = vault, calls = calls, saved = saved, reply = reply }
end

return studio
