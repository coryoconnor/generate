--!strict

local Generate = require "../core"
local Types = require "./types"

local function merge(base: Types.Fields, over: Types.Fields?): Types.Fields
	local result = table.clone(base)
	for name, value in over or {} do
		result[name] = value
	end
	return result
end

local function digests(inputs: { Types.Made }): { string }
	local result: { string } = {}
	for _, made in inputs do
		for _, file in made.files do
			table.insert(result, file.artifact.digest)
		end
	end
	return result
end

local function view(work: Types.Work, step: Types.Step, inputs: { Types.Made }): Types.View
	local basis = Generate.fingerprint { uses = step.uses, content = work.workflow.content, inputs = digests(inputs) }
	local ask = merge(step.ask, if work.order.ask then work.order.ask[step.id] else nil)
	local approval: Types.Decided? = nil
	local again: { [string]: number }, gone: { [number]: boolean } = {}, {}
	for _, event in work.events do
		if event.type ~= "decided" or event.step ~= step.id then continue end
		local number = event.number
		if event.action == "change" then ask = merge(ask, event.ask) end
		if event.action == "again" then again[event.key] = (again[event.key] or 0) + 1 end
		if number and (event.action == "drop" or event.action == "approve") then
			gone[number] = event.action == "drop"
			if event.action == "drop" and approval and approval.number == number then approval = nil end
		end
		if event.basis ~= basis then continue end
		if event.action == "approve" then
			approval = event
		elseif event.action == "again" or event.action == "change" then
			approval = nil
		end
	end
	local key = Generate.fingerprint { basis = basis, ask = ask }
	local candidates: { Types.Made }, dropped: { Types.Made } = {}, {}
	local latest: Types.Made?, chosen: Types.Made? = nil, nil
	local tried, problem: string? = 0, nil
	for _, event in work.events do
		if event.type ~= "made" or event.step ~= step.id then continue end
		if event.key == key then
			tried += 1
			problem = event.problem or problem
		end
		if event.basis ~= basis or event.problem then continue end
		table.insert(if gone[event.number] then dropped else candidates, event)
		if gone[event.number] then continue end
		if event.key == key then latest = event end
		if approval and event.number == approval.number then chosen = event end
	end
	local missing = math.max(0, step.tries * (1 + (again[key] or 0)) - tried)
	if chosen == nil and step.review == nil and missing == 0 then chosen = latest end
	local status: Types.Status = "review"
	if chosen then
		status = "done"
	elseif missing > 0 then
		status = "make"
	elseif #candidates == 0 then
		status = "stuck"
	end
	return {
		step = step,
		status = status,
		key = key,
		basis = basis,
		ask = ask,
		inputs = inputs,
		candidates = candidates,
		dropped = dropped,
		chosen = chosen,
		approval = approval,
		problem = problem,
		tried = tried,
		missing = missing,
	}
end

local function views(work: Types.Work): { Types.View }
	local steps = work.workflow.steps
	local found: { [string]: Types.View } = {}
	local byId: { [string]: Types.Step } = {}
	for _, step in steps do
		byId[step.id] = step
	end
	local function viewOf(step: Types.Step): Types.View
		local known = found[step.id]
		if known then return known end
		local inputs: { Types.Made } = {}
		for _, source in step.from do
			local chosen = viewOf(byId[source]).chosen
			if step.judges == nil then
				for _, judge in steps do
					if judge.judges == source and viewOf(judge).chosen == nil then chosen = nil end
				end
			end
			if chosen then table.insert(inputs, chosen) end
		end
		local seen = view(work, step, inputs)
		if #inputs < #step.from then
			seen.status, seen.chosen, seen.approval, seen.candidates = "blocked", nil, nil, {}
		end
		found[step.id] = seen
		return seen
	end
	local result: { Types.View } = {}
	for index, step in steps do
		result[index] = viewOf(step)
	end
	return result
end

local function stopped(work: Types.Work): boolean
	local last = false
	for _, event in work.events do
		if event.type == "decided" and event.action ~= "drop" then last = event.action == "stop" end
	end
	return last
end

return { views = views, stopped = stopped }
