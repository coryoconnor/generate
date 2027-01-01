--!strict

local Brief = require "./workflow/brief"
local ComputeMakers = require "./workflow/compute"
local Generate = require "./core"
local Json = require "./core/ordered-json"
local Read = require "./workflow/read"
local Record = require "./workflow/record"
local Secret = require "./core/secret"
local State = require "./workflow/state"
local Store = require "./store"
local Tools = require "./workflow/tools"
local Types = require "./workflow/types"

export type Action = Types.Action
export type Briefed = Types.Briefed
export type Call = Types.Call
export type Config = Types.Config
export type Decision = Types.Decision
export type Event = Types.Event
export type Fields = Types.Fields
export type File = Types.File
export type Input = Types.Input
export type Made = Types.Made
export type Maker = Types.Maker
export type Option = Types.Option
export type Order = Types.Order
export type Progress = Types.Progress
export type Reply = Types.Reply
export type Status = Types.Status
export type Step = Types.Step
export type View = Types.View
export type Work = Types.Work
export type Workflow = Types.Workflow

local function read(name: string, value: unknown): (Types.Workflow?, string)
	local valid, result = pcall(Read.workflow, name, value)
	if valid then return result, "" end
	return nil, tostring(result)
end

local function brief(
	workflow: Types.Workflow,
	value: unknown,
	id: string,
	words: string,
	digest: (bytes: string) -> string
): (Types.Briefed?, string)
	local valid, result = pcall(Brief.read, workflow, value, id, words, digest)
	if valid then return result, "" end
	return nil, tostring(result)
end

local function decode(value: unknown): (Types.Work?, string)
	local valid, result = pcall(Read.work, value)
	if valid then return result, "" end
	return nil, tostring(result)
end

local function encode(work: Types.Work): string
	return Json.value {
		schemaVersion = work.schemaVersion,
		workflow = work.workflow,
		order = work.order,
		events = work.events,
		fingerprint = Generate.fingerprint(work),
	} .. "\n"
end

local function fits(workflow: Types.Workflow, order: Types.Order): string?
	for name in order.ask or {} do
		local known = false
		for _, step in workflow.steps do
			known = known or step.id == name
		end
		if not known then return `{workflow.name} has no step {name}` end
	end
	return nil
end

local function open(workflow: Types.Workflow, draft: Types.Order): (Types.Work?, string)
	local valid, order = pcall(function(): Types.Order
		Secret.validate(draft, "the order")
		return Read.order(draft)
	end)
	if not valid then return nil, tostring(order) end
	local problem = fits(workflow, order)
	if problem then return nil, problem end
	return { schemaVersion = 1, workflow = workflow, order = order, events = {} }, ""
end

local function adopt(work: Types.Work, workflow: Types.Workflow): (Types.Work?, string)
	local problem = fits(workflow, work.order)
	if problem then return nil, problem end
	return { schemaVersion = work.schemaVersion, workflow = workflow, order = work.order, events = work.events }, ""
end

local function with(work: Types.Work, event: Types.Event): Types.Work
	local events = table.clone(work.events)
	table.insert(events, Read.event(event, "the event"))
	return { schemaVersion = work.schemaVersion, workflow = work.workflow, order = work.order, events = events }
end

local function unknownField(config: Types.Config, step: Types.Step, ask: Types.Fields): string?
	local maker = config.makers[step.uses]
	if maker == nil then return `nothing here can {step.uses}` end
	for field in ask do
		if maker.fields and field ~= "words" and not maker.fields[field] then
			return `{step.uses} has no setting {field}`
		end
	end
	return nil
end

local function unready(config: Types.Config, work: Types.Work): (string, string?)
	for _, step in work.workflow.steps do
		local asked = if work.order.ask then work.order.ask[step.id] else nil
		local problem: string? = unknownField(config, step, step.ask)
		if problem == nil then problem = unknownField(config, step, asked or {}) end
		for _, place in step.keep do
			if config.store == nil then
				problem = "this step keeps its files, but no store is set up"
			elseif config.store.places[place] == nil then
				problem = `the settings name no place {place}`
			end
		end
		if problem then return step.id, problem end
	end
	return "", nil
end

local function lacking(config: Types.Config, work: Types.Work): (string, string?)
	local asked: { [string]: boolean } = {}
	for _, view in State.views(work) do
		local step = view.step
		local maker = config.makers[step.uses]
		local unmade = view.status == "make" or (view.status == "blocked" and #view.candidates == 0)
		if asked[step.uses] or not unmade or maker.ready == nil then continue end
		asked[step.uses] = true
		local problem = maker.ready(work.workflow.content)
		if problem then return step.id, problem end
	end
	return "", nil
end

local function extension(path: string): string return string.match(path, "%.(%w+)$") or "bin" end

local function basename(file: Types.File): string
	return string.match(file.artifact.locator or "", "([^/\\]+)$") or file.artifact.id
end

local function bytesOf(config: Types.Config, work: Types.Work, made: Types.Made, order: number): string
	local file = made.files[order]
	local artifact = file.artifact
	local locator = artifact.locator or ""
	local problem = `{locator} cannot be read`
	for _, path in { locator, `{config.folder}/{basename(file)}` } do
		local found, bytes = pcall(config.read, path)
		if found and config.digest(bytes) == artifact.digest then return bytes end
		if found then problem = `{path} changed after it was made` end
	end
	local said = ""
	for _, event in work.events do
		if event.type ~= "kept" or event.step ~= made.step or event.number ~= made.number then continue end
		if config.store == nil then continue end
		local fetched = Store.fetch(config.store, event.names[order], artifact.digest, { event.place })
		if fetched.ok then
			config.write(locator, fetched.bytes)
			return fetched.bytes
		end
		said ..= "; " .. fetched.reason
	end
	error(problem .. said, 0)
end

local function viewOf(work: Types.Work, id: string): Types.View?
	for _, view in State.views(work) do
		if view.step.id == id then return view end
	end
	return nil
end

local function decide(config: Types.Config, work: Types.Work, decision: Types.Decision): (Types.Work?, string)
	local view = viewOf(work, decision.step)
	if view == nil then return nil, `{work.workflow.name} has no step {decision.step}` end
	local step, action, actor = view.step, decision.action, decision.actor
	if actor == "" then return nil, "say who decided" end
	if action ~= "stop" and action ~= "change" and view.status == "blocked" then
		return nil, `{step.id} has not been reached`
	end
	if action == "approve" or action == "drop" then
		local found: Types.Made? = nil
		for _, list in { view.candidates, if action == "approve" then view.dropped else {} } do
			for _, candidate in list do
				if candidate.number == decision.number then found = candidate end
			end
		end
		if found == nil then return nil, `{step.id} has no current number {decision.number or "(none given)"}` end
		local approval = view.approval
		if action == "drop" and approval and approval.number == found.number and approval.actor ~= actor then
			return nil, `{approval.actor} approved that one, so only they can drop it`
		end
		if action == "approve" and step.review and actor ~= step.review then
			return nil, `{step.id} waits for {step.review}, not {actor}`
		end
		if action == "approve" then
			local intact, problem = pcall(function()
				local looked = { found }
				if step.judges then table.insert(looked, view.inputs[1]) end
				for _, made in looked do
					for order in made.files do
						bytesOf(config, work, made, order)
					end
				end
			end)
			if not intact then return nil, tostring(problem) end
		end
	end
	local ask = decision.ask or {}
	if action == "change" then
		if next(ask) == nil then return nil, "say what to change" end
		local unknown = unknownField(config, step, ask)
		if unknown then return nil, unknown end
	end
	local clean, secret = pcall(Secret.validate, ask, "the change")
	if not clean then return nil, tostring(secret) end
	local event: Types.Decided = {
		type = "decided",
		at = config.now(),
		step = step.id,
		key = view.key,
		basis = view.basis,
		action = action,
		actor = actor,
		number = decision.number,
		ask = ask,
		note = if decision.note == "" then nil else decision.note,
		context = decision.context or "shared",
		blind = decision.blind == true,
		certainty = decision.certainty or "medium",
	}
	local recorded, result = pcall(with, work, event)
	if not recorded then return nil, tostring(result) end
	config.save(result)
	return result, ""
end

local function unkept(work: Types.Work, view: Types.View): (Types.Made?, string)
	local chosen = view.chosen
	if chosen == nil then return nil, "" end
	for _, place in view.step.keep do
		local already = false
		for _, event in work.events do
			if event.type == "kept" and event.step == chosen.step and event.number == chosen.number then
				already = already or event.place == place
			end
		end
		if not already then return chosen, place end
	end
	return nil, ""
end

local function keepOne(config: Types.Config, bytes: string, label: string, ending: string, place: string): string
	local store = config.store
	if store == nil then error("no store is set up", 0) end
	local kept = Store.keep(store, bytes, label, ending, { place })
	if not kept.ok then error(`{kept.place}: {kept.reason}`, 0) end
	return kept.name
end

local function keep(config: Types.Config, work: Types.Work, made: Types.Made, place: string): { string }
	local names: { string } = {}
	for order, file in made.files do
		local bytes, name = bytesOf(config, work, made, order), basename(file)
		local label = `{work.workflow.name}/{work.order.id}/{string.match(name, "^(.*)%.%w+$") or name}`
		names[order] = keepOne(config, bytes, label, extension(name), place)
	end
	return names
end

local function keepHistory(config: Types.Config, work: Types.Work)
	local done: { [string]: boolean } = {}
	for _, step in work.workflow.steps do
		for _, place in step.keep do
			if done[place] then continue end
			done[place] = true
			keepOne(config, encode(work), `{work.workflow.name}/{work.order.id}/history`, "json", place)
		end
	end
end

local function call(config: Types.Config, work: Types.Work, view: Types.View): Types.Call
	local step, number = view.step, 0
	for _, event in work.events do
		if event.type == "made" and event.step == step.id then number = math.max(number, event.number) end
	end
	local options: { Types.Option } = {}
	local first = if type(view.ask.seed) == "number" then view.ask.seed else work.order.seed or 1
	local count = if config.makers[step.uses].single then math.min(1, view.missing) else view.missing
	for index = 1, count do
		options[index] = { number = number + index, seed = first + view.tried + index - 1 }
	end
	local inputs: { Types.Input } = {}
	for _, made in view.inputs do
		for order, file in made.files do
			local bytes = bytesOf(config, work, made, order)
			table.insert(inputs, { step = made.step, file = basename(file), bytes = bytes, artifact = file.artifact })
		end
	end
	return {
		id = work.order.id,
		step = step,
		content = work.workflow.content,
		ask = view.ask,
		words = if type(view.ask.words) == "string" then view.ask.words else work.order.words,
		metres = work.order.metres,
		rights = work.order.rights,
		options = options,
		inputs = inputs,
		folder = config.folder,
	}
end

local function problemWith(config: Types.Config, asked: Types.Call, reply: Types.Reply): string?
	if not reply.ok then return reply.reason end
	local made, problems = reply.made, reply.problems or {}
	if #made ~= #asked.options then return `it made {#made} of the {#asked.options} that were asked for` end
	for index, files in made do
		if #files == 0 and problems[index] == nil then return "it made nothing" end
		for _, file in files do
			local artifact, derivation = file.artifact, file.derivation
			if derivation.artifactDigest ~= artifact.digest or derivation.artifactId ~= artifact.id then
				return `{artifact.id} has another file's history`
			end
			local found, bytes = pcall(config.read, artifact.locator or "")
			if not found or config.digest(bytes) ~= artifact.digest then return `{artifact.id} is not where it says` end
		end
	end
	return nil
end

local function advance(config: Types.Config, given: Types.Work): Types.Progress
	local work = given
	local function record(event: Types.Event)
		work = with(work, event)
		config.save(work)
	end
	local function tell(step: string, text: string)
		if config.tell then config.tell(step, text) end
	end
	local function failed(step: string, reason: unknown): Types.Progress
		return { state = "failed", work = work, step = step, reason = tostring(reason) }
	end
	local function waiting(step: string, who: string, reason: string): Types.Progress
		return { state = "waiting", work = work, step = step, who = who, reason = reason }
	end
	local wrong, why = unready(config, work)
	if why then return failed(wrong, why) end
	local looked = false
	local function make(view: Types.View): Types.Progress?
		local step = view.step
		local ready, asked = pcall(call, config, work, view)
		if not ready then return failed(step.id, asked) end
		local at = config.now()
		tell(step.id, `making {#asked.options}`)
		local ran, reply = pcall(config.makers[step.uses].run, asked)
		if not ran then return failed(step.id, reply) end
		if not reply.ok and reply.waiting then return waiting(step.id, "maker", reply.reason) end
		local problem = problemWith(config, asked, reply)
		if problem or not reply.ok then return failed(step.id, problem) end
		for index, option in asked.options do
			local unusable = if reply.problems then reply.problems[index] else nil
			record {
				type = "made",
				at = at,
				step = step.id,
				key = view.key,
				basis = view.basis,
				number = option.number,
				seed = option.seed,
				files = reply.made[index],
				ask = view.ask,
				seconds = math.round(reply.seconds * 1000) / 1000,
				costMicros = math.round(reply.costMicros / #asked.options),
				problem = unusable,
			}
			if unusable then tell(step.id, `number {option.number} is unusable: {unusable}`) end
		end
		tell(step.id, `made in {math.round(reply.seconds)} s`)
		return nil
	end
	while true do
		if State.stopped(work) then return { state = "stopped", work = work } end
		local byStatus: { [string]: Types.View } = {}
		local kept = false
		for _, view in State.views(work) do
			byStatus[view.status] = byStatus[view.status] or view
			local made, place = unkept(work, view)
			if made and not kept then
				local done, names = pcall(keep, config, work, made, place)
				if not done then return failed(view.step.id, names) end
				record {
					type = "kept",
					at = config.now(),
					step = made.step,
					number = made.number,
					place = place,
					names = names,
				}
				kept = true
			end
		end
		if kept then continue end
		local toMake, toReview, stuck = byStatus.make, byStatus.review, byStatus.stuck
		if toMake and not looked then
			looked = true
			local step, lacks = lacking(config, work)
			if lacks then return failed(step, lacks) end
		end
		if toMake then
			local ended = make(toMake)
			if ended then return ended end
		elseif toReview then
			local step = toReview.step
			local who = step.review or "anyone"
			return waiting(step.id, who, `{step.id} waits for {who}`)
		elseif stuck then
			local step = stuck.step
			local why = stuck.problem or "every version was set aside"
			return failed(step.id, `{why}; use again or change on {step.judges or step.id}`)
		else
			local done, problem = pcall(keepHistory, config, work)
			if not done then return failed(work.workflow.steps[#work.workflow.steps].id, problem) end
			return { state = "done", work = work }
		end
	end
end

return table.freeze {
	read = read,
	open = open,
	adopt = adopt,
	advance = advance,
	decide = decide,
	views = State.views,
	encode = encode,
	decode = decode,
	brief = brief,
	receipt = Record.receipt,
	compute = ComputeMakers.makers,
	recipe = Tools.recipe,
	picture = Tools.picture,
	resize = Tools.resize,
}
