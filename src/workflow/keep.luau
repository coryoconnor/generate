--!strict

local Generate = require "../core"
local Json = require "../core/ordered-json"
local Read = require "./read"
local State = require "./state"
local Store = require "../store"
local Types = require "./types"

local function encode(work: Types.Work): string
	return Json.value {
		schemaVersion = work.schemaVersion,
		workflow = work.workflow,
		order = work.order,
		events = work.events,
		fingerprint = Generate.fingerprint(work),
	} .. "\n"
end

local function with(work: Types.Work, event: Types.Event): Types.Work
	local events = table.clone(work.events)
	table.insert(events, Read.event(event, "the event"))
	return { schemaVersion = work.schemaVersion, workflow = work.workflow, order = work.order, events = events }
end

local function extension(path: string): string return string.match(path, "%.(%w+)$") or "bin" end

local function basename(file: Types.File): string
	return string.match(file.artifact.locator or "", "([^/\\]+)$") or file.artifact.id
end

local function pathOf(config: Types.Config, file: Types.File): string
	local locator = file.artifact.locator or ""
	local inside = string.sub(locator, 1, #config.folder + 1) == config.folder .. "/"
	return if inside then locator else `{config.folder}/{basename(file)}`
end

local function bytesOf(config: Types.Config, work: Types.Work, made: Types.Made, order: number): string
	local file = made.files[order]
	local artifact = file.artifact
	local own = pathOf(config, file)
	for _, path in { own, artifact.locator or own } do
		if not config.exists(path) then continue end
		local bytes = config.read(path)
		if config.digest(bytes) == artifact.digest then return bytes end
		error(`{path} changed after it was made; put it back as it was, or move it away`, 0)
	end
	local said = ""
	local _, places = State.held(work, made)
	for _, event in work.events do
		if event.type ~= "kept" or event.step ~= made.step or event.number ~= made.number then continue end
		if not table.find(places, event.place) then continue end
		if config.store == nil then continue end
		local fetched = Store.fetch(config.store, event.names[order], artifact.digest, { event.place })
		if fetched.ok then
			config.write(own, fetched.bytes)
			return fetched.bytes
		end
		said ..= "; " .. fetched.reason
	end
	error(`{own} is missing{said}`, 0)
end

local function labelOf(work: Types.Work, name: string): string
	local mark = work.order.mark
	return `{work.workflow.name}/{work.order.id}{if mark then "-" .. mark else ""}/{name}`
end

local function unkept(work: Types.Work, view: Types.View): (Types.Made?, string)
	local chosen = view.chosen
	if chosen == nil then return nil, "" end
	local _, places = State.held(work, chosen)
	for _, place in view.step.keep do
		if not table.find(places, place) then return chosen, place end
	end
	return nil, ""
end

local function keepOne(
	config: Types.Config,
	bytes: string,
	label: string,
	ending: string,
	place: string
): (string, string)
	local store = config.store
	if store == nil then error("no store is set up", 0) end
	local kept = Store.keep(store, bytes, label, ending, { place })
	if not kept.ok then error(`{kept.place}: {kept.reason}`, 0) end
	return kept.name, kept.digest
end

local function keep(config: Types.Config, work: Types.Work, made: Types.Made, place: string): { string }
	local names: { string } = {}
	for order, file in made.files do
		local bytes, name = bytesOf(config, work, made, order), basename(file)
		local label = labelOf(work, string.match(name, "^(.*)%.%w+$") or name)
		names[order] = keepOne(config, bytes, label, extension(name), place)
	end
	return names
end

local function changed(work: Types.Work, place: string): boolean
	local result = true
	for _, event in work.events do
		if event.type ~= "logged" then
			result = true
		elseif event.place == place then
			result = false
		end
	end
	return result
end

local function known(config: Types.Config, places: { string }): { string }
	local result: { string } = {}
	for _, place in places do
		if config.store and config.store.places[place] then table.insert(result, place) end
	end
	return result
end

local function notArrived(store: Store.Store, name: string, bytes: string, place: string): string?
	local arrival = Store.arrival(store, name, bytes, place)
	if arrival == "waiting" then return `{name} is still waiting to reach {place}` end
	return if arrival == "unknown" then `nothing shows that {name} reached {place}` else nil
end

local function latest(work: Types.Work, place: string): Types.Logged?
	local found: Types.Logged? = nil
	for _, event in work.events do
		if event.type == "logged" and event.place == place then found = event end
	end
	return found
end

local function replaceHistory(config: Types.Config, work: Types.Work, place: string)
	local store, last = config.store, latest(work, place)
	if store == nil or last == nil then return end
	local older: { [string]: string } = {}
	for _, event in work.events do
		if event.type == "logged" and event.place == place and event.name ~= last.name then
			older[event.name] = event.digest
		end
	end
	if next(older) == nil then return end
	local fetched = Store.fetch(store, last.name, last.digest, { place })
	if not fetched.ok or notArrived(store, last.name, fetched.bytes, place) then return end
	for name, digest in older do
		Store.remove(store, name, digest, place)
	end
end

local function history(config: Types.Config, given: Types.Work): Types.Work
	local work = given
	local places: { string } = {}
	for _, event in given.events do
		if event.type == "kept" and not table.find(places, event.place) then table.insert(places, event.place) end
	end
	for _, place in known(config, places) do
		if changed(work, place) then
			local name, digest = keepOne(config, encode(work), labelOf(work, "history"), "json", place)
			work = with(work, { type = "logged", at = config.now(), place = place, name = name, digest = digest })
			config.save(work)
		end
		replaceHistory(config, work, place)
	end
	return work
end

local function items(work: Types.Work): { Types.Item }
	local over = State.stopped(work) and not State.complete(work)
	local result: { Types.Item } = {}
	local function add(made: Types.Made, view: Types.View?)
		local _, places = State.held(work, made)
		local standing: Types.Standing = "replaced"
		if State.lost(work, made) then
			standing = "removed"
		elseif over then
			standing = "abandoned"
		elseif made.problem then
			standing = "unusable"
		elseif view and view.chosen == made then
			standing = "used"
		elseif view and table.find(view.dropped, made) then
			standing = "dropped"
		elseif view and view.status == "blocked" then
			standing = "waiting"
		elseif view and table.find(view.candidates, made) then
			standing = if view.chosen then "spare" else "waiting"
		end
		table.insert(result, { made = made, standing = standing, places = places })
	end
	local current: { [string]: boolean } = {}
	for _, view in State.views(work) do
		current[view.step.id] = true
		for _, event in work.events do
			if event.type == "made" and event.step == view.step.id and #event.files > 0 then add(event, view) end
		end
	end
	for _, event in work.events do
		if event.type == "made" and not current[event.step] and #event.files > 0 then add(event, nil) end
	end
	return result
end

local function arrivals(config: Types.Config, work: Types.Work): { Types.Original }
	local result: { Types.Original } = {}
	local store = config.store
	local function add(place: string, name: string, digest: string, since: number)
		local original: Types.Original = { place = place, name = name, since = since, arrival = "unknown" }
		table.insert(result, original)
		if store == nil or store.places[place] == nil then
			original.problem = `the settings name no place {place}`
			return
		end
		local fetched = Store.fetch(store, name, digest, { place })
		if fetched.ok then
			original.arrival = Store.arrival(store, name, fetched.bytes, place)
		else
			original.problem = fetched.reason
		end
	end
	local made: { [string]: Types.Made } = {}
	for _, event in work.events do
		if event.type == "made" then made[`{event.step}:{event.number}`] = event end
		if event.type ~= "kept" then continue end
		local from = made[`{event.step}:{event.number}`]
		local _, places = State.held(work, from)
		if not table.find(places, event.place) then continue end
		for order, name in event.names do
			add(event.place, name, from.files[order].artifact.digest, event.at)
		end
	end
	for _, event in work.events do
		if event.type ~= "logged" or latest(work, event.place) ~= event then continue end
		add(event.place, event.name, event.digest, event.at)
	end
	return result
end

local function results(work: Types.Work): { [string]: boolean }
	local found: { [string]: boolean } = {}
	for _, view in State.views(work) do
		if view.step.judges then continue end
		found[view.step.id] = true
		for _, input in view.inputs do
			found[input.step] = nil
		end
	end
	return found
end

local function tidy(
	config: Types.Config,
	given: Types.Work,
	options: { apply: boolean, originals: boolean }
): (Types.Work?, { Types.Removal }, string)
	if not State.stopped(given) and not State.complete(given) then
		return nil, {}, "it is still going; finish it or stop it first"
	end
	local work, found, final = given, items(given), results(given)
	local removals: { Types.Removal } = {}
	local function originals(made: Types.Made, places: { string }): { Types.Kept }
		local result: { Types.Kept } = {}
		for _, event in given.events do
			if event.type ~= "kept" or event.step ~= made.step or event.number ~= made.number then continue end
			if table.find(places, event.place) then table.insert(result, event) end
		end
		return result
	end
	local needed: { [string]: "result" | "used" } = {}
	for _, item in found do
		if item.standing ~= "used" then continue end
		for _, file in item.made.files do
			local path = pathOf(config, file)
			needed[path] = if final[item.made.step] or needed[path] == "result" then "result" else "used"
		end
		for _, event in originals(item.made, item.places) do
			for _, name in event.names do
				needed[`{event.place}:{name}`] = "used"
			end
		end
	end
	local function attempt(removal: Types.Removal, act: (preview: boolean) -> string?): boolean
		local done, problem = pcall(act, not options.apply)
		removal.problem = if done then problem else tostring(problem)
		table.insert(removals, removal)
		return removal.problem == nil
	end
	local function clear(made: Types.Made, place: string?)
		work =
			with(work, { type = "cleared", at = config.now(), step = made.step, number = made.number, place = place })
		config.save(work)
	end
	local function fromHere(made: Types.Made, why: string, used: boolean, kept: { Types.Kept }): boolean
		local clean = true
		for order, file in made.files do
			local artifact = file.artifact
			local path = pathOf(config, file)
			local need = needed[path]
			if need == "result" or (need and not used) then continue end
			if not config.exists(path) then
				clean = clean and not config.exists(artifact.locator or path)
				continue
			end
			local removal: Types.Removal = { path = path, why = why, bytes = artifact.byteCount or 0 }
			local gone = attempt(removal, function(preview: boolean): string?
				local bytes = config.read(path)
				removal.bytes = #bytes
				if config.digest(bytes) ~= artifact.digest then return "left alone: it changed after it was made" end
				for _, event in kept do
					if config.store == nil then return "left alone: no store is set up" end
					local original = Store.fetch(config.store, event.names[order], artifact.digest, { event.place })
					if not original.ok then return `left alone: {original.reason}` end
					local problem = notArrived(config.store, event.names[order], original.bytes, event.place)
					if problem then return `left alone: {problem}` end
				end
				if not preview then config.remove(path) end
				return nil
			end)
			clean = clean and gone
		end
		return clean
	end
	local function fromPlace(made: Types.Made, why: string, event: Types.Kept): boolean
		local clean = true
		for order, name in event.names do
			local artifact = made.files[order].artifact
			if needed[`{event.place}:{name}`] then continue end
			local removal: Types.Removal =
				{ path = name, place = event.place, why = why, bytes = artifact.byteCount or 0 }
			local gone = attempt(removal, function(preview: boolean): string?
				local store = config.store
				if store == nil then return "left alone: no store is set up" end
				return Store.remove(store, name, artifact.digest, event.place, preview)
			end)
			clean = clean and gone
		end
		return clean
	end
	for _, item in found do
		local made, standing = item.made, item.standing
		if standing == "removed" then continue end
		local places = known(config, item.places)
		local kept = originals(made, places)
		if standing == "used" then
			if #kept > 0 then
				fromHere(made, `a copy; the original is in {table.concat(places, " and ")}`, true, kept)
			end
			continue
		end
		local clean = fromHere(made, standing, false, if options.originals then {} else kept)
		if clean and options.apply and State.held(work, made) then clear(made, nil) end
		if not options.originals then continue end
		for _, event in kept do
			if fromPlace(made, standing, event) and options.apply then clear(made, event.place) end
		end
	end
	return work, removals, ""
end

return {
	encode = encode,
	with = with,
	basename = basename,
	bytesOf = bytesOf,
	unkept = unkept,
	keep = keep,
	history = history,
	items = items,
	arrivals = arrivals,
	tidy = tidy,
}
