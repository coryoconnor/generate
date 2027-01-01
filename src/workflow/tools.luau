--!strict

local Blender = require "../blender"
local Generate = require "../core"
local Image = require "../image"
local Types = require "./types"
local Validation = require "../core/validation"

type One = { file: Types.File?, problem: string?, retry: boolean? }
type Make = (option: Types.Option, artifactId: string, locator: string) -> One

local function text(value: unknown, otherwise: string): string
	return if type(value) == "string" then value else otherwise
end

local function refuse(reason: string): Types.Reply return { ok = false, waiting = false, reason = reason } end

local function one(config: Types.Config, call: Types.Call, ending: string, make: Make): Types.Reply
	local began, option = config.now(), call.options[1]
	local name = `{call.step.id}-{option.number}.{ending}`
	local result = make(option, `{call.id}.{call.step.id}.{option.number}`, `{call.folder}/{name}`)
	local problem = if result.file then nil else result.problem or "it made nothing"
	if problem and result.retry then return refuse(problem) end
	return {
		ok = true,
		made = { if result.file then { result.file } else {} },
		problems = if problem then { problem } else {},
		seconds = (config.now() - began) / 1e6,
		costMicros = 0,
	}
end

local function numbers(value: unknown): { number }
	local result: { number } = {}
	if type(value) ~= "table" then return result end
	for _, item in value do
		table.insert(result, if type(item) == "number" then item else math.nan)
	end
	return result
end

local SHAPES: { [string]: Blender.Shape } = { block = "block", cylinder = "cylinder", wedge = "wedge" }
local PART = Validation.words "name shape size position rotation color sides bevel roughness"

local function partOf(value: unknown): (Blender.Part?, string)
	local raw = Validation.object(value)
	if raw == nil then return nil, "each part is an object" end
	local name = text(raw.name, "")
	for field in raw do
		if not PART[field] then return nil, `{name} has no setting {field}` end
	end
	local shape = SHAPES[text(raw.shape, "")]
	if shape == nil then return nil, `{name} has an unknown shape` end
	for _, field in { "sides", "bevel", "roughness" } do
		if raw[field] ~= nil and type(raw[field]) ~= "number" then return nil, `{name} {field} is not a number` end
	end
	return {
		name = name,
		shape = shape,
		size = numbers(raw.size),
		position = numbers(raw.position),
		rotation = if raw.rotation == nil then nil else numbers(raw.rotation),
		color = numbers(raw.color),
		sides = if type(raw.sides) == "number" then raw.sides else nil,
		bevel = if type(raw.bevel) == "number" then raw.bevel else nil,
		roughness = if type(raw.roughness) == "number" then raw.roughness else nil,
	},
		""
end

local function recipe(config: Types.Config, blender: Blender.Config): Types.Maker
	local function run(call: Types.Call): Types.Reply
		local parts: { Blender.Part } = {}
		local given = call.ask.parts
		if type(given) ~= "table" then return refuse "give `parts`, the list of shapes to build" end
		for _, value in given do
			local part, problem = partOf(value)
			if part == nil then return refuse(problem) end
			table.insert(parts, part)
		end
		local invalid = Blender.validate { parts = parts }
		if invalid then return refuse(invalid) end
		local triangles = call.ask.triangles
		if type(triangles) ~= "number" then return refuse "give `triangles`, the most that the model may have" end
		local size = if call.ask.size == nil then nil else numbers(call.ask.size)
		if size then
			local sound = #size == 3
			for _, side in size do
				sound = sound and side > 0 and side < math.huge
			end
			if not sound then return refuse "`size` is three numbers above 0" end
		end
		return one(config, call, "glb", function(option: Types.Option, id: string, locator: string): One
			local result = Blender.run(blender, {
				artifactId = id,
				locator = locator,
				recipe = { parts = parts },
				budget = { triangles = triangles, size = size },
				attempt = option.number,
				rights = call.rights,
			})
			if not result.ok then return { problem = result.reason, retry = result.stage == "tool" } end
			return { file = { artifact = result.artifact, derivation = result.derivation } }
		end)
	end
	return {
		run = run,
		single = true,
		fields = Validation.words "parts triangles size",
		ready = function(): string?
			local called, ran = pcall(blender.host.run, { blender.binary, "--version" })
			return if called and ran.ok then nil else `Blender does not start at {blender.binary}`
		end,
	}
end

local function resize(config: Types.Config, image: Image.DeliverConfig): Types.Maker
	local function run(call: Types.Call): Types.Reply
		local width, height, input = call.ask.width, call.ask.height, call.inputs[1]
		if type(width) ~= "number" or type(height) ~= "number" then return refuse "give `width` and `height`" end
		if input == nil then return refuse "it needs a picture from an earlier step" end
		return one(config, call, "png", function(option: Types.Option, id: string, locator: string): One
			local result = Image.deliver.run(image, input.bytes, width, height)
			if not result.ok then return { problem = result.reason } end
			config.write(locator, result.bytes)
			local artifact: Generate.Artifact = {
				id = id,
				digest = result.sha256.post,
				digestAlgorithm = "sha256",
				mediaType = Image.provider.MEDIA_TYPE,
				byteCount = #result.bytes,
				locator = locator,
				metadata = { width = tostring(width), height = tostring(height) },
			}
			local derivation = Generate.derivation {
				artifactId = id,
				artifactDigest = artifact.digest,
				origin = "derived",
				parents = { { artifactId = input.artifact.id, artifactDigest = input.artifact.digest } },
				inputDigests = { result.sha256.pre },
				invocation = {
					tool = "generate-image/deliver",
					toolVersion = "1",
					parametersFingerprint = Generate.fingerprint(result.parameters),
					deterministic = true,
				},
				attempt = option.number,
				rights = call.rights,
			}
			return { file = { artifact = artifact, derivation = derivation } }
		end)
	end
	return { run = run, single = true, fields = Validation.words "width height" }
end

return { recipe = recipe, resize = resize }
