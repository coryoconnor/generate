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

local function held(work: Types.Work, made: Types.Made): (boolean, { string })
	local here = true
	local places: { string } = {}
	for _, event in work.events do
		if event.type ~= "kept" and event.type ~= "cleared" then continue end
		if event.step ~= made.step or event.number ~= made.number then continue end
		local place = event.place
		if event.type == "kept" and place and not table.find(places, place) then table.insert(places, place) end
		if event.type == "cleared" then
			local at = if place then table.find(places, place) else nil
			if at then table.remove(places, at) end
			here = here and place ~= nil
		end
	end
	return here, places
end

local function lost(work: Types.Work, made: Types.Made): boolean
	local here, places = held(work, made)
	return not here and #places == 0
end

local function view(work: Types.Work, step: Types.Step, inputs: { Types.Made }): Types.View
	local basis = Generate.fingerprint { uses = step.uses, content = work.workflow.content, inputs = digests(inputs) }
	local ask = merge(step.ask, if work.order.ask then work.order.ask[step.id] else nil)
	local approval: Types.Decided? = nil
	local again: { [string]: number }, aside: { [number]: boolean } = {}, {}
	for _, event in work.events do
		if event.type ~= "decided" or event.step ~= step.id then continue end
		local number = event.number
		if event.action == "change" then ask = merge(ask, event.ask) end
		if event.action == "again" then again[event.key] = (again[event.key] or 0) + 1 end
		if number and (event.action == "drop" or event.action == "approve") then
			aside[number] = event.action == "drop"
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
	local cleared, left, ready = 0, 0, 0
	for _, event in work.events do
		if event.type ~= "made" or event.step ~= step.id then continue end
		local missing = lost(work, event)
		if event.key == key then
			tried += 1
			problem = event.problem or problem
			if missing and not event.problem then
				cleared += 1
			else
				left += 1
			end
		end
		if event.basis ~= basis or event.problem or missing then continue end
		table.insert(if aside[event.number] then dropped else candidates, event)
		if aside[event.number] then continue end
		if event.key == key then
			latest = event
			ready += 1
		end
		if approval and event.number == approval.number then chosen = event end
	end
	local missing = math.max(0, step.tries * (1 + (again[key] or 0)) - tried)
	if missing == 0 and ready == 0 and cleared > 0 then missing = math.max(0, step.tries - left) end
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

local function complete(work: Types.Work): boolean
	for _, each in views(work) do
		if each.status ~= "done" then return false end
	end
	return true
end

return { views = views, complete = complete, stopped = stopped, held = held, lost = lost }
