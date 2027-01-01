--!strict

local Compute = require "../compute"
local Types = require "./types"
local Validation = require "../core/validation"

local FILES: { [string]: { string } } = {
	paint = { "{name}.png" },
	shape = { "{name}_full.glb" },
	finish = { "{name}.glb" },
	reshape = { "{name}.glb" },
	solid = { "{name}.obj" },
	film = { "{name}.mp4" },
	sound = { "{name}.flac" },
}
local READS: { [string]: string } = {
	shape = "image",
	finish = "full",
	reshape = "model",
	preview = "model",
	film = "model",
	solid = "model",
	sound = "audio",
}
local FIELDS: { [string]: { [string]: boolean } } = {
	paint = Validation.words "prompt seed width height steps",
	shape = Validation.words "seed presimplify full_faces pixels detail lossless",
	finish = Validation.words "metres faces measure pixels metal reach",
	reshape = Validation.words "steps",
	preview = Validation.words "turns pixels studio raw",
	film = Validation.words "seconds rate width height start degrees raw",
	solid = Validation.words "voxel close thin",
	sound = Validation.words "prompt seed model seconds steps vary",
}
local EVERY: { [string]: boolean } = { paint = true, preview = true, script = true, python = true }
local WORDS: { [string]: boolean } = { paint = true, sound = true }
local SEEDED: { [string]: boolean } = { paint = true, shape = true, sound = true }

local function fill(template: string, values: { [string]: string }): string
	return (string.gsub(template, "{(%w+)}", function(name: string): string return values[name] or `\{{name}}` end))
end

local function turnsOf(call: Types.Call): { unknown }
	local turns = call.ask.turns
	if type(turns) == "table" then
		local result: { unknown } = {}
		for _, turn in turns do
			table.insert(result, turn)
		end
		return result
	end
	return if call.ask.studio == true then { 0, 45, 90, 180 } else { 35 }
end

local function filesOf(kind: string, call: Types.Call): { string }
	if #call.step.files > 0 then return call.step.files end
	if kind ~= "preview" then return FILES[kind] or {} end
	local result: { string } = {}
	for index, turn in turnsOf(call) do
		result[index] = `\{name}_{tostring(turn)}.png`
	end
	return result
end

local function itemOf(kind: string, call: Types.Call, name: string, seed: number, first: Types.Input?): Compute.Item
	local item: Compute.Item = table.clone(call.ask)
	item.name, item.words = name, nil
	if WORDS[kind] then
		local prompt = if type(call.ask.prompt) == "string" then call.ask.prompt else "{words}"
		item.prompt = fill(prompt, { words = call.words })
	end
	if kind == "preview" and #call.step.files == 0 then item.turns = turnsOf(call) end
	if SEEDED[kind] then item.seed = seed end
	if kind == "finish" and item.metres == nil then item.metres = call.metres end
	local field = READS[kind]
	if field and first then item[field] = first.file end
	if kind == "paint" and #call.inputs > 0 then
		local references: { string } = {}
		for index, input in call.inputs do
			references[index] = input.file
		end
		item.references = references
	end
	if (kind == "script" or kind == "python") and type(item.arguments) == "table" then
		local filled: { string } = {}
		for _, argument in item.arguments do
			local values = { name = name, words = call.words, input = if first then first.file else "" }
			table.insert(filled, fill(tostring(argument), values))
		end
		item.arguments = filled
	end
	return item
end

local function runner(config: Compute.Config, kind: Compute.Kind): (call: Types.Call) -> Types.Reply
	return function(call: Types.Call): Types.Reply
		local function refuse(reason: string): Types.Reply return { ok = false, waiting = false, reason = reason } end
		local templates = filesOf(kind, call)
		if #templates == 0 then return refuse(`{call.step.id} names no files to expect`) end
		local used = if EVERY[kind] then call.inputs else { call.inputs[1] }
		local shown = if kind == "preview" and #used > 1 then used else { used[1] }
		local items: { Compute.Item }, outputs: { Compute.Output }, owner: { number } = {}, {}, {}
		local each = #templates * math.max(1, #shown)
		for index, option in call.options do
			local count = 0
			for turn = 1, math.max(1, #shown) do
				local name = `{call.step.id}-{option.number}` .. if turn > 1 then `-{turn}` else ""
				table.insert(items, itemOf(kind, call, name, option.seed, shown[turn]))
				for _, template in templates do
					count += 1
					local file = fill(template, { name = name })
					local artifactId = `{call.id}.{call.step.id}.{option.number}` .. if each > 1 then `.{count}` else ""
					table.insert(
						outputs,
						{ file = file, artifactId = artifactId, locator = `{call.folder}/{file}`, optional = true }
					)
					owner[#outputs] = index
				end
			end
		end
		local inputs: { Compute.Input } = {}
		for index, input in used do
			inputs[index] = { file = input.file, bytes = input.bytes, artifactId = input.artifact.id }
		end
		if (kind == "script" or kind == "python") and type(call.ask.script) == "string" then
			table.insert(inputs, { file = call.ask.script, bytes = config.host.read(call.ask.script) })
		end
		local result = Compute.run(config, {
			kind = kind,
			content = call.content,
			items = items,
			inputs = inputs,
			outputs = outputs,
			attempt = call.options[1].number,
			rights = call.rights,
		})
		if not result.ok then return { ok = false, waiting = result.stage == "wait", reason = result.reason } end
		local made: { { Types.File } }, problems: { [number]: string } = {}, {}
		for index in call.options do
			made[index] = {}
		end
		local done: { [string]: Types.File } = {}
		for _, file in result.made do
			done[file.file] = { artifact = file.artifact, derivation = file.derivation }
		end
		for order, output in outputs do
			local index, file = owner[order], done[output.file]
			if file then
				table.insert(made[index], file)
			else
				problems[index] = `{output.file}: {result.unusable[output.file] or "it was not made"}`
			end
		end
		for index in problems do
			made[index] = {}
		end
		return {
			ok = true,
			made = made,
			problems = problems,
			seconds = result.seconds,
			costMicros = result.costMicros,
		}
	end
end

local function makers(config: Compute.Config): { [string]: Types.Maker }
	local reusing = table.clone(config)
	reusing.reuse = true
	local result: { [string]: Types.Maker } = {}
	for _, kind in Compute.KINDS do
		result[kind] = {
			run = runner(reusing, kind),
			fields = FIELDS[kind],
			ready = function(content: string?): string? return Compute.ready(config, kind, content) end,
		}
	end
	return result
end

return { makers = makers }
