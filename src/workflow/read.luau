--!strict

local Generate = require "../core"
local GenerateTypes = require "../core/types"
local Types = require "./types"
local Validation = require "../core/validation"

local STEP = Validation.words "id uses from tries review judges keep files ask"
local WORKFLOW = Validation.words "content steps"

local function need(ok: boolean, reason: string)
	if not ok then error(reason, 0) end
end

local function object(value: unknown, label: string): { [string]: unknown }
	local found = Validation.object(value)
	if found == nil then error(`{label} is not an object`, 0) end
	return found
end

local function text(value: unknown, label: string): string
	if type(value) ~= "string" or value == "" then error(`{label} is not text`, 0) end
	return value
end

local function maybe(value: unknown, label: string): string? return if value == nil then nil else text(value, label) end

local function number(value: unknown, label: string): number
	if type(value) ~= "number" then error(`{label} is not a number`, 0) end
	return value
end

local function list<T>(value: unknown, label: string, each: (unknown, string) -> T): { T }
	local result: { T } = {}
	if value == nil then return result end
	if type(value) ~= "table" then error(`{label} is not a list`, 0) end
	for index, item in value do
		need(index == #result + 1, `{label} is not a list`)
		table.insert(result, each(item, `{label} {#result + 1}`))
	end
	return result
end

local function plain(value: unknown, label: string): unknown
	if type(value) == "number" then
		need(value == value and math.abs(value) ~= math.huge, `{label} is not a finite number`)
		return tonumber(string.format("%.14g", value))
	end
	if type(value) ~= "table" then return value end
	local result: { [unknown]: unknown } = {}
	for key, item in value do
		if type(key) == "string" or type(key) == "number" then result[key] = plain(item, label) end
	end
	return result
end

local function ask(value: unknown, label: string): Types.Fields
	local fields = object(plain(value or {}, label), label)
	for _, word in { "words", "prompt" } do
		if fields[word] ~= nil then text(fields[word], `{label} {word}`) end
	end
	return fields
end

local function strings(value: unknown, label: string): { [string]: string }
	local result: { [string]: string } = {}
	for name, item in object(value or {}, label) do
		need(type(item) == "string", `{label} {name} is not text`)
		result[name] = tostring(item)
	end
	return result
end

local function name(value: unknown, label: string): string
	local found = text(value, label)
	need(string.find(found, "^%w[%w_-]*$") ~= nil, `{label} is a name of letters, digits, _ or -`)
	return found
end

local function only(fields: { [string]: unknown }, known: { [string]: boolean }, label: string)
	for field in fields do
		need(known[field] == true, `{label} has an unknown field {field}`)
	end
end

local function workflow(label: string, value: unknown): Types.Workflow
	local fields = object(value, label)
	only(fields, WORKFLOW, label)
	local seen: { [string]: Types.Step }, spelled: { [string]: boolean } = {}, {}
	local last: string? = nil
	local steps = list(fields.steps, `{label} steps`, function(item: unknown, place: string): Types.Step
		local raw = object(item, place)
		only(raw, STEP, place)
		local id = name(raw.id, `{place} id`)
		need(not spelled[string.lower(id)], `{label} has two steps named {id}`)
		local judges = maybe(raw.judges, `{id} judges`)
		local before = judges or last
		local from = if raw.from ~= nil then list(raw.from, `{id} from`, name) elseif before then { before } else {}
		for index, source in from do
			need(seen[source] ~= nil, `{id} comes from {source}, which is not an earlier step`)
			need(table.find(from, source) == index, `{id} comes from {source} twice`)
		end
		local tries = if raw.tries == nil then 1 else number(raw.tries, `{id} tries`)
		need(tries >= 1 and tries % 1 == 0, `{id} tries is not a whole number above 0`)
		if judges then
			need(#from == 1 and from[1] == judges, `{id} judges {judges}, so it comes from that step alone`)
			need(seen[judges].judges == nil, `{id} judges {judges}, which only shows another step`)
		end
		local step: Types.Step = {
			id = id,
			uses = text(raw.uses, `{id} uses`),
			from = from,
			tries = tries,
			review = maybe(raw.review, `{id} review`),
			judges = judges,
			keep = list(raw.keep, `{id} keep`, text),
			files = list(raw.files, `{id} files`, text),
			ask = ask(raw.ask, `{id} ask`),
		}
		need(tries == 1 or step.review ~= nil, `{id} makes {tries}, so it needs a review to choose one`)
		need(judges == nil or step.review ~= nil, `{id} judges {judges or ""}, so it needs a review`)
		seen[id], spelled[string.lower(id)] = step, true
		if judges == nil then last = id end
		return step
	end)
	need(#steps > 0 and steps[1].judges == nil, `{label} has no steps`)
	return { name = name(label, "workflow name"), content = maybe(fields.content, `{label} content`), steps = steps }
end

local function rights(value: unknown): GenerateTypes.RightsFactsDraft?
	if value == nil then return nil end
	local fields = object(value, "rights")
	local function fact(key: string): Generate.RightsFact?
		if fields[key] == nil then return nil end
		local raw = object(fields[key], key)
		need(raw.state == "known" or raw.state == "unknown", `{key} is neither known nor unknown`)
		return { state = if raw.state == "known" then "known" else "unknown", value = maybe(raw.value, key) }
	end
	return {
		source = fact "source",
		license = fact "license",
		owner = fact "owner",
		consent = fact "consent",
		notes = list(fields.notes, "rights notes", text),
	}
end

local function order(value: unknown): Types.Order
	local fields = object(value, "order")
	local asks: { [string]: Types.Fields } = {}
	for step, given in object(fields.ask or {}, "order ask") do
		asks[step] = ask(given, `order ask {step}`)
	end
	local metres = fields.metres
	if metres ~= nil then need(number(metres, "metres") > 0, "metres is not above 0") end
	return {
		id = name(fields.id, "order id"),
		words = text(fields.words, "order words"),
		seed = if fields.seed == nil then nil else number(fields.seed, "seed"),
		metres = if metres == nil then nil else number(metres, "metres"),
		ask = asks,
		rights = rights(fields.rights),
		briefFingerprint = maybe(fields.briefFingerprint, "order briefFingerprint"),
		mark = if fields.mark == nil then nil else name(fields.mark, "order mark"),
	}
end

local function invocation(value: unknown): Generate.Invocation?
	if value == nil then return nil end
	local raw = object(value, "invocation")
	return {
		tool = text(raw.tool, "tool"),
		toolVersion = text(raw.toolVersion, "toolVersion"),
		provider = maybe(raw.provider, "provider"),
		model = if raw.model == "" then "" else maybe(raw.model, "model"),
		seed = maybe(raw.seed, "seed"),
		parametersFingerprint = text(raw.parametersFingerprint, "parametersFingerprint"),
		deterministic = raw.deterministic == true,
		costMicros = if raw.costMicros == nil then nil else number(raw.costMicros, "costMicros"),
	}
end

local function parent(value: unknown): Generate.ParentRef
	local raw = strings(value, "parent")
	return {
		artifactId = raw.artifactId,
		artifactDigest = raw.artifactDigest,
		receiptId = raw.receiptId,
		receiptFingerprint = raw.receiptFingerprint,
		jobId = raw.jobId,
		briefFingerprint = raw.briefFingerprint,
	}
end

local DISPOSITIONS: { [string]: Generate.CandidateDisposition } = {
	active = "active",
	rejected = "rejected",
	parked = "parked",
	superseded = "superseded",
	approved = "approved",
}

local function file(value: unknown, label: string): Types.File
	local pair = object(value, label)
	local kept, made = object(pair.artifact, "artifact"), object(pair.derivation, "derivation")
	local origin: Generate.DerivationOrigin = "original"
	if made.origin == "derived" then
		origin = "derived"
	elseif made.origin == "imported" then
		origin = "imported"
	end
	local artifact: Generate.Artifact = {
		id = text(kept.id, "artifact id"),
		digest = text(kept.digest, "artifact digest"),
		digestAlgorithm = "sha256",
		mediaType = text(kept.mediaType, "mediaType"),
		byteCount = if kept.byteCount == nil then nil else number(kept.byteCount, "byteCount"),
		locator = maybe(kept.locator, "locator"),
		semanticId = maybe(kept.semanticId, "semanticId"),
		metadata = strings(kept.metadata, "metadata"),
	}
	local disposition = DISPOSITIONS[text(made.disposition, "disposition")]
	if disposition == nil then error("disposition is unknown", 0) end
	local derivation = Generate.derivation {
		artifactId = text(made.artifactId, "derivation artifactId"),
		artifactDigest = text(made.artifactDigest, "derivation artifactDigest"),
		disposition = disposition,
		origin = origin,
		invocation = invocation(made.invocation),
		parents = list(made.parents, "parents", parent),
		inputDigests = list(made.inputDigests, "inputDigests", text),
		referenceDigests = list(made.referenceDigests, "referenceDigests", text),
		environment = strings(made.environment, "environment"),
		attempt = number(made.attempt, "attempt"),
		rights = rights(made.rights),
	}
	need(derivation.fingerprint == made.fingerprint, `the record of {artifact.id} was changed`)
	return { artifact = artifact, derivation = derivation }
end

local ACTIONS: { [string]: Types.Action } =
	{ approve = "approve", again = "again", change = "change", drop = "drop", stop = "stop" }
local CERTAINTY: { [string]: Generate.Certainty } = { high = "high", medium = "medium", low = "low" }

local function event(value: unknown, label: string): Types.Event
	local raw = object(value, label)
	local at = number(raw.at, `{label} at`)
	if raw.type == "logged" then
		return {
			type = "logged",
			at = at,
			place = text(raw.place, label),
			name = text(raw.name, label),
			digest = text(raw.digest, label),
		}
	end
	local step = text(raw.step, `{label} step`)
	if raw.type == "cleared" then
		return {
			type = "cleared",
			at = at,
			step = step,
			number = number(raw.number, label),
			place = maybe(raw.place, label),
		}
	end
	if raw.type == "kept" then
		return {
			type = "kept",
			at = at,
			step = step,
			number = number(raw.number, label),
			place = text(raw.place, label),
			names = list(raw.names, label, text),
		}
	end
	local key, basis = text(raw.key, `{label} key`), text(raw.basis, `{label} basis`)
	if raw.type == "made" then
		return {
			type = "made",
			at = at,
			step = step,
			key = key,
			basis = basis,
			number = number(raw.number, label),
			seed = number(raw.seed, label),
			files = list(raw.files, label, file),
			ask = ask(raw.ask, label),
			problem = maybe(raw.problem, label),
			seconds = number(raw.seconds, label),
			costMicros = number(raw.costMicros, label),
		}
	end
	local action = ACTIONS[text(raw.action, `{label} action`)]
	local certainty = CERTAINTY[text(raw.certainty, `{label} certainty`)]
	if raw.type ~= "decided" or action == nil or certainty == nil then error(`{label} is not an event`, 0) end
	return {
		type = "decided",
		at = at,
		step = step,
		key = key,
		basis = basis,
		action = action,
		actor = text(raw.actor, `{label} actor`),
		number = if raw.number == nil then nil else number(raw.number, label),
		ask = ask(raw.ask, `{label} ask`),
		note = maybe(raw.note, `{label} note`),
		context = if raw.context == "independent" then "independent" else "shared",
		blind = raw.blind == true,
		certainty = certainty,
	}
end

local function work(value: unknown): Types.Work
	local fields = object(value, "work")
	need(fields.schemaVersion == 1, "this work was written by another version")
	local named = object(fields.workflow, "workflow")
	local found: Types.Work = {
		schemaVersion = 1,
		workflow = workflow(name(named.name, "workflow name"), { content = named.content, steps = named.steps }),
		order = order(fields.order),
		events = list(fields.events, "event", event),
	}
	need(fields.fingerprint == Generate.fingerprint(found), "this work was changed outside the workflow")
	return found
end

return {
	workflow = workflow,
	order = order,
	work = work,
	event = event,
	ask = ask,
	object = object,
	text = text,
	maybe = maybe,
	list = list,
	rights = rights,
}
