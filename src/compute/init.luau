--!strict

local Budget = require "./mesh/budget"
local Generate = require "./core"
local GenerateTypes = require "./core/types"
local Glb = require "./mesh/glb"
local Json = require "./core/ordered-json"
local Secret = require "./core/secret"
local Validation = require "./core/validation"

export type Kind =
	"paint"
	| "shape"
	| "finish"
	| "reshape"
	| "preview"
	| "film"
	| "solid"
	| "script"
	| "sound"
	| "python"
export type Item = { [string]: unknown }
export type Ran = { ok: boolean, stdout: string, stderr: string }
export type Host = {
	run: (arguments: { string }) -> Ran,
	write: (path: string, bytes: string) -> (),
	read: (path: string) -> string,
	digest: (bytes: string) -> string,
	decode: Glb.Decode,
}
export type Config = {
	command: { string },
	settings: string,
	scratch: string,
	host: Host,
	reuse: boolean?,
	private: string?,
}
export type Input = { file: string, bytes: string, artifactId: string? }
export type Output = {
	file: string,
	artifactId: string,
	locator: string,
	semanticId: string?,
	mediaType: string?,
	budget: Budget.Budget?,
	optional: boolean?,
}
export type Job = {
	kind: Kind,
	content: string?,
	items: { Item },
	inputs: { Input }?,
	outputs: { Output },
	attempt: number?,
	rights: GenerateTypes.RightsFactsDraft?,
}
export type Made = {
	file: string,
	bytes: string,
	reading: Glb.Reading?,
	artifact: Generate.Artifact,
	derivation: Generate.Derivation,
}
export type Stage = "request" | "wait" | "run" | "reply" | "measure" | "budget" | "record"
export type Result =
	{
		ok: true,
		made: { Made },
		undeclared: { string },
		unusable: { [string]: string },
		service: string,
		seconds: number,
		costMicros: number,
	}
	| { ok: false, stage: Stage, reason: string }
type Prepared = { job: Job, folder: string, read: { [string]: string } }
type Receipt = {
	service: string,
	tool: string?,
	asked: string?,
	items: { Item },
	version: string,
	seconds: number,
	costMicros: number,
	models: { [string]: string },
	computer: string?,
	made: { [string]: string },
}

local KINDS: { Kind } = {
	"paint",
	"shape",
	"finish",
	"reshape",
	"preview",
	"film",
	"solid",
	"script",
	"sound",
	"python",
}
local GLB = "model/gltf-binary"
local MEDIA_TYPES: { [string]: string } = {
	png = "image/png",
	jpg = "image/jpeg",
	glb = GLB,
	obj = "model/obj",
	json = "application/json",
	mp4 = "video/mp4",
	flac = "audio/flac",
	ogg = "audio/ogg",
	mp3 = "audio/mpeg",
	wav = "audio/wav",
}

local function failure(stage: Stage, reason: string): Result return { ok = false, stage = stage, reason = reason } end

local function inside(file: string): boolean
	if file == "" or string.find(file, '[\\:=%c"]') or string.sub(file, 1, 1) == "/" then return false end
	for part in string.gmatch(file .. "/", "([^/]*)/") do
		if part == "" or part == "." or part == ".." then return false end
	end
	return true
end

local function mediaType(output: Output): string?
	return output.mediaType or MEDIA_TYPES[string.lower(string.match(output.file, "%.(%w+)$") or "")]
end

local function itemOf(items: { Item }, file: string): Item?
	if #items == 1 then return items[1] end
	for _, item in items do
		if type(item.name) ~= "string" then continue end
		local rest = if string.sub(file, 1, #item.name) == item.name then string.sub(file, #item.name + 1) else ""
		if string.find(rest, "^%.%w+$") or string.find(rest, "^_.*%.%w+$") then return item end
	end
	return nil
end

local function validate(job: Job): string?
	if not table.find(KINDS, job.kind) then return `{job.kind} is not a kind of job` end
	if job.content and not string.find(job.content, "^%w[%w_-]*$") then
		return "`content` is a name of letters, digits, _ or -"
	end
	if #job.items == 0 then return "the request has no items" end
	if #job.outputs == 0 then return "the request names no outputs" end
	local clean, secret = pcall(Secret.validate, job.items, "the compute request")
	if not clean then return tostring(secret) end
	local files: { [string]: boolean } = { ["request.json"] = true }
	for _, input in job.inputs or {} do
		if not inside(input.file) or files[input.file] then return `input {input.file} needs its own relative path` end
		if input.bytes == "" then return `input {input.file} carries no bytes` end
		files[input.file] = true
	end
	local made: { [string]: boolean }, ids: { [string]: boolean } = {}, {}
	for _, output in job.outputs do
		local file = output.file
		if not inside(file) or made[file] then return `output {file} needs its own relative path` end
		if output.artifactId == "" or ids[output.artifactId] then return `output {file} needs its own artifact ID` end
		if output.locator == "" then return `output {file} needs a locator` end
		local kind = mediaType(output)
		if kind == nil then return `output {file} needs a media type` end
		if output.budget and kind ~= GLB then return `output {file} has a budget, but only a GLB is measured` end
		made[file], ids[output.artifactId] = true, true
	end
	return nil
end

local function prepare(config: Config, job: Job): Prepared
	local host = config.host
	local read: { [string]: string }, ids: { string } = {}, {}
	for _, input in job.inputs or {} do
		read[input.file] = host.digest(input.bytes)
	end
	for index, output in job.outputs do
		ids[index] = output.artifactId
	end
	local settings = ""
	if config.reuse then
		local found, more = false, ""
		if config.private then
			found, more = pcall(host.read, config.private)
		end
		settings = host.digest(host.read(config.settings) .. if found then more else "")
	end
	local key = Generate.fingerprint {
		settings = settings,
		kind = job.kind,
		content = job.content or "",
		items = job.items,
		read = read,
		outputs = ids,
		attempt = job.attempt or 1,
	}
	return { job = job, folder = `{config.scratch}/{job.kind}-{key}`, read = read }
end

local function texts(value: unknown): { [string]: string }
	local result: { [string]: string } = {}
	for key, child in Validation.object(value) or {} do
		if type(child) == "string" then result[key] = child end
	end
	return result
end

local function receiptOf(config: Config, prepared: Prepared): (Receipt?, string, Stage?)
	local found, text = pcall(config.host.read, prepared.folder .. "/out/receipt.json")
	local decoded, value = pcall(config.host.decode, if found then text else "")
	local record = if decoded then Validation.object(value) else nil
	if record == nil then return nil, "the job left no record", nil end
	local waiting = record.waiting
	if type(waiting) == "string" then return nil, waiting, "wait" end
	local service, version, seconds, dollars = record.service, record.generate, record.seconds, record.dollars
	if
		type(service) ~= "string"
		or type(version) ~= "string"
		or type(seconds) ~= "number"
		or type(dollars) ~= "number"
	then
		return nil, "the record lacks its service, version, seconds or dollars", nil
	end
	if record.kind ~= prepared.job.kind then return nil, "the record is for another kind of job", nil end
	local read = texts(record.read)
	for file, digest in prepared.read do
		if read[file] ~= digest then return nil, `the job did not read the {file} it was given`, nil end
	end
	for file in read do
		if prepared.read[file] == nil then return nil, `the job read {file}, which it was not given`, nil end
	end
	local items: { Item } = {}
	if type(record.items) == "table" then
		for _, item in record.items do
			local fields: Item = Validation.object(item) or {}
			table.insert(items, fields)
		end
	end
	return {
		service = service,
		asked = if type(record.asked) == "string" then record.asked else nil,
		items = items,
		tool = if type(record.tool) == "string" then record.tool else nil,
		version = version,
		seconds = seconds,
		costMicros = math.round(dollars * 1e6),
		models = texts(record.models),
		computer = if type(record.computer) == "string" then record.computer else nil,
		made = texts(record.made),
	},
		"",
		nil
end

local function collect(config: Config, prepared: Prepared): Result
	local job, host = prepared.job, config.host
	local receipt, invalid, stage = receiptOf(config, prepared)
	if receipt == nil then return failure(stage or "reply", invalid) end
	local parents: { Generate.ParentRef }, inputDigests: { string } = {}, {}
	for _, input in job.inputs or {} do
		local digest = prepared.read[input.file]
		table.insert(inputDigests, digest)
		if input.artifactId then table.insert(parents, { artifactId = input.artifactId, artifactDigest = digest }) end
	end
	local environment: { [string]: string } = { computer = receipt.computer or "this computer" }
	if receipt.tool then environment.tool = receipt.tool end
	if job.content then environment.content = job.content end
	for role, model in receipt.models do
		environment["model." .. role] = model
	end
	local parameters = Generate.fingerprint {
		kind = job.kind,
		items = job.items,
		asked = receipt.asked or "",
		models = receipt.models,
		read = prepared.read,
	}
	local made: { Made }, unusable: { [string]: string } = {}, {}
	for _, output in job.outputs do
		local item: Item = itemOf(receipt.items, output.file) or {}
		local seed = item.seed
		local own = if type(item.model) == "string" then receipt.models[item.model] else nil
		local claimed = receipt.made[output.file]
		if claimed == nil then return failure("reply", `the job did not make {output.file}`) end
		local found, bytes = pcall(host.read, `{prepared.folder}/out/{output.file}`)
		if not found then return failure("reply", `{output.file} cannot be read`) end
		local digest = host.digest(bytes)
		if digest ~= claimed then return failure("reply", `{output.file} changed after the job recorded it`) end
		local media = mediaType(output) or ""
		local reading: Glb.Reading? = nil
		local metadata: { [string]: string } = {}
		if media == GLB then
			local measured = Glb.read(bytes, host.decode)
			if not measured.ok and output.optional then
				unusable[output.file] = measured.reason
				receipt.made[output.file] = nil
				continue
			end
			if not measured.ok then return failure("measure", `{output.file}: {measured.reason}`) end
			local over = if output.budget then Budget.exceeded(measured.reading, output.budget) else nil
			if over and output.optional then
				unusable[output.file] = over
				receipt.made[output.file] = nil
				continue
			end
			if over then return failure("budget", `{output.file}: {over}`) end
			reading = measured.reading
			metadata = Budget.metadata(measured.reading)
		end
		local draft: Generate.DerivationDraft = {
			artifactId = output.artifactId,
			artifactDigest = digest,
			origin = if #parents > 0 then "derived" else "original",
			parents = parents,
			inputDigests = inputDigests,
			invocation = {
				tool = "generate-compute/" .. job.kind,
				toolVersion = receipt.version,
				provider = receipt.service,
				model = own or receipt.models.image or receipt.models.mesh,
				seed = if seed ~= nil then tostring(seed) else nil,
				parametersFingerprint = parameters,
				deterministic = false,
				costMicros = if #job.outputs == 1 then receipt.costMicros else nil,
			},
			environment = environment,
			attempt = job.attempt,
			rights = job.rights,
		}
		local recorded, derivation = pcall(Generate.derivation, draft)
		if not recorded then return failure("record", tostring(derivation)) end
		local artifact: Generate.Artifact = {
			id = output.artifactId,
			digest = digest,
			digestAlgorithm = "sha256",
			mediaType = media,
			byteCount = #bytes,
			locator = output.locator,
			semanticId = output.semanticId,
			metadata = metadata,
		}
		table.insert(
			made,
			{ file = output.file, bytes = bytes, reading = reading, artifact = artifact, derivation = derivation }
		)
		receipt.made[output.file] = nil
	end
	for _, done in made do
		host.write(done.artifact.locator or "", done.bytes)
	end
	local undeclared: { string } = {}
	for file in receipt.made do
		table.insert(undeclared, file)
	end
	table.sort(undeclared)
	return {
		ok = true,
		made = made,
		undeclared = undeclared,
		unusable = unusable,
		service = receipt.service,
		seconds = receipt.seconds,
		costMicros = receipt.costMicros,
	}
end

local function commandFor(config: Config, kind: Kind, content: string?): { string }
	local arguments = table.clone(config.command)
	for _, word in { kind, "--settings", config.settings } do
		table.insert(arguments, word)
	end
	if content then
		table.insert(arguments, "--content")
		table.insert(arguments, content)
	end
	return arguments
end

local function said(ran: Ran, most: number): string
	local words = string.gsub(if ran.stderr ~= "" then ran.stderr else ran.stdout, "%s+$", "")
	return if words == "" then "the job failed without a message" else string.sub(words, -most)
end

local function ready(config: Config, kind: Kind, content: string?): string?
	local arguments = commandFor(config, kind, content)
	table.insert(arguments, "--ready")
	local called, ran = pcall(config.host.run, arguments)
	if not called then return `{config.command[1]} does not start: {ran}` end
	return if ran.ok then nil else said(ran, 3000)
end

local function runAll(config: Config, jobs: { Job }): { Result }
	local problems: { [number]: string } = {}
	local ids: { [string]: boolean } = {}
	for index, job in jobs do
		problems[index] = validate(job)
		if job.kind ~= jobs[1].kind or job.content ~= jobs[1].content then
			problems[index] = "jobs that run together share one kind and content"
		end
		for _, output in job.outputs do
			if ids[output.artifactId] then problems[index] = problems[index] or `{output.artifactId} is made twice` end
			ids[output.artifactId] = true
		end
	end
	local results: { Result } = {}
	if #jobs == 0 or next(problems) ~= nil then
		for index in jobs do
			results[index] = failure("request", problems[index] or "another job in this batch was refused")
		end
		return results
	end
	local host = config.host
	local arguments = commandFor(config, jobs[1].kind, jobs[1].content)
	local waiting: { [number]: Prepared } = {}
	for index, job in jobs do
		local ready = prepare(config, job)
		if config.reuse then
			local before = collect(config, ready)
			if before.ok or before.stage == "measure" or before.stage == "budget" then
				results[index] = before
				continue
			end
		end
		for _, input in job.inputs or {} do
			host.write(`{ready.folder}/in/{input.file}`, input.bytes)
		end
		host.write(ready.folder .. "/in/request.json", Json.value { items = job.items })
		host.write(ready.folder .. "/out/receipt.json", "")
		table.insert(arguments, `{ready.folder}/in={ready.folder}/out`)
		waiting[index] = ready
	end
	if next(waiting) == nil then return results end
	local ran = host.run(arguments)
	for index, ready in waiting do
		local result = collect(config, ready)
		if not ran.ok and not result.ok and result.stage == "reply" then result = failure("run", said(ran, 600)) end
		results[index] = result
	end
	return results
end

local function run(config: Config, job: Job): Result return runAll(config, { job })[1] end

table.freeze(KINDS)

return table.freeze { KINDS = KINDS, validate = validate, ready = ready, run = run, runAll = runAll }
